import Combine
import CoreLocation
import Foundation
import WatchKit
import HealthKit
import CoreMotion
import WatchConnectivity
import UserNotifications

@MainActor
final class WatchWorkoutManager: NSObject, ObservableObject {
    struct PendingSetConfirmation: Identifiable {
        let id = UUID()
        var exercise: BojiWatchExerciseItem
        /// 这一组在手机上对应的 setID，必须在识别当时锁定。
        /// 之前每次确认时才去取「第一个未完成组」，连续两组会自动指向同一个 setID，
        /// 第二组被手机当成重复事件丢掉——自动记组最大的那个坑。
        let setID: UUID
        var reps: Int
        var weight: Double
        var family: BojiMotionFamily
        let confidence: Double
        let imuWindow: [BojiSenseMotionSample]
        var usedDetectedReps: Bool = false
        /// true 表示给出了参考识别次数（如自动分组档或中等把握度），界面提示可转表冠快速核对。
        var isTentativeReps: Bool = false
        /// BUILD188 #10：这个动作是不是「自动计次」档。
        var countsReps: Bool = true
        /// 识别原始结果（确认 / 取消时一起发给手机，用来统计手表数得准不准、调整档位）。
        var detectedReps: Int? = nil
        var repConfidence: Double? = nil
        var tempoSecondsPerRep: Double? = nil
        var activeSeconds: Double? = nil
        var proposedReps: Int = 0
        var tier: BojiSenseTier = .autoSet
        /// v17 P2-02：在动作识别完成瞬间锁定的「上一组结束 → 本组完成」总间隔秒数，防止延迟点确认把等待时间算进休息。
        var interSetIntervalSeconds: Int? = nil
        /// BOJI Q1.0：末段掉速比例、近力竭标记、节律一致性与个人模板命中状态。
        var velocityLossRatio: Double? = nil
        var isNearFailure: Bool = false
        var repConsistencyScore: Double? = nil
        var usedPersonalTemplate: Bool = false
        /// BOJI Q2.0：完整无损 50Hz 波形、空白模板自由识别候选（Top-3）与动作原型 Embedding。
        var losslessWindow: [BojiSenseMotionSample] = []
        var isFreeform: Bool = false
        var freeformCandidates: [BojiQ2Candidate] = []
        var predictedCanonicalClass: BojiQ2CanonicalClass? = nil
        var selectedCanonicalClass: BojiQ2CanonicalClass? = nil
        var predictionEmbedding: [Float]? = nil
    }

    enum TryOutPhase: Equatable {
        case idle
        case countdown(Int)
        case active
        case finished
    }

    private struct WristState: Codable {
        var draft: BojiWatchWorkoutResult?
        var pending: [BojiWatchWorkoutResult] = []
        var latest: BojiWatchWorkoutResult?
        var pausedAt: Date?
        var pausedSeconds = 0.0
        var restDeadline: Date?
        var restPausedRemaining: Int?
        var restTotal = 0
        var remoteSets: [BojiWatchSetEvent] = []
        var partialSides: [UUID: BojiWatchSetTarget] = [:]
        var currentExerciseID: UUID?
        var timedSetStart: Date?
        var recentTemplates: [UUID] = []
        var stoppedPhoneBlock: UUID?
        var recordedPauses: [BojiWatchPauseInterval]?
        var timedSetDistanceKM: Double?
        /// 发件箱：已经发给 iPhone、还没收到回执的关键事件（组完成 / 开练 / 结束）。
        /// 收到回执前每隔几秒重发一次；iPhone 处理失败时会回执原因，手表当场提示。可选：旧存档没有这个键。
        var outbox: [OutboxItem]? = nil
    }

    /// 发件箱里的一条：事件本身、已重发次数、首次发送时间。
    private struct OutboxItem: Codable {
        var event: BojiWatchSetEvent
        var attempts: Int = 0
        var sentAt: Date = Date()
    }

    /// 需要 iPhone 回执的事件种类。休息 / 跳过这类瞬时状态事件不进发件箱：迟到的重发会把手机端刚起的休息冲掉。
    private static let ackRequiredKinds: Set<BojiWatchSetEvent.Kind> = [
        .confirmedSet, .adjustedSet, .workoutStartedOnWatch, .workoutEndedOnWatch
    ]

    @Published private(set) var phonePlan: BojiWatchPlanPayload?
    @Published private(set) var wristWorkout: BojiWatchWorkoutResult?
    @Published private(set) var lastWorkout: BojiWatchWorkoutResult?
    @Published private(set) var workoutSyncLabel: String?
    @Published private(set) var startingWorkout = false
    @Published private(set) var isFinalizing = false
    @Published private(set) var heartHistory: [Int] = []
    @Published private(set) var sides: BojiWatchSetTarget?
    @Published private(set) var editingRightSide = false
    @Published private(set) var timedSetStartedAt: Date?
    @Published private(set) var stoppedPhoneBlockID: UUID?
    @Published private(set) var isRestPaused = false
    @Published private(set) var locationDenied = false
    @Published private(set) var locationStatusMessage: String?
    @Published private(set) var localStepsToday: Int?
    @Published private(set) var localTodayHourlySteps: [Double] = []
    @Published private(set) var localYesterdayHourlySteps: [Double] = []
    @Published private(set) var localSleepMinutes: Int?
    @Published private(set) var localHealthUpdatedAt: Date?
    @Published private(set) var localHealthDateKey: String?
    @Published private(set) var isLoadingLocalHealth = false
    private var restPausedRemainingSeconds = 0
    private var timedSetDistanceKM: Double?
    private var wrist = WristState()
    private var inFlightWorkoutIDs: Set<UUID> = []
    private let routeLocationManager = CLLocationManager()
    private var routePoints: [BojiWatchRoutePoint] = []
    private var gpsDistanceKM = 0.0
    private var routeNeedsNewAnchor = true
    private var lastRoutePersistence = Date.distantPast

    var canRetryLastWorkout: Bool {
        guard let id = lastWorkout?.id else { return false }
        return wrist.pending.contains { $0.id == id }
    }

    var canResumePhoneMonitor: Bool {
        guard let blockID = phonePlan?.activeBlock?.id else { return false }
        return stoppedPhoneBlockID == blockID && wristWorkout == nil
    }

    var hasWorkout: Bool {
        if wristWorkout != nil { return true }
        if let blockID = plan?.activeBlock?.id { return stoppedPhoneBlockID != blockID && !isFinalizing }
        if alreadyEndedCardio(plan?.workoutSessionID) { return false }
        // BUILD213 #1：手表上刚结束并保存的这一场，手机的新计划到达之前不能被旧计划里的「进行中」重新打开。
        if predatesFinish(plan) { return false }
        guard !planFinished, !isFinalizing, watchEndedSessionKey == nil || watchEndedSessionKey != (plan?.sessionKey ?? plan?.dateKey) else { return false }
        return isSessionActive || isSessionPaused || (!planIsStale && plan?.sessionActive == true && !predatesDiscard(plan))
    }

    /// 当前训练对应的手机端场次 ID：手表从今日计划开练时使用原 sessionID，从训练包开练时使用草稿 id（与手机 startLiveWatchWorkout 一致）。
    private var activeLiveSessionID: UUID? {
        if let draft = wristWorkout {
            return draft.run == nil ? (draft.sessionID ?? draft.id) : nil
        }
        return plan?.workoutSessionID
    }

    /// BUILD199：手表自己发起的这一场在手机上的场次 id（今日计划 = 原场次 id；训练包 / 有氧 / 跑步 = 草稿 id），
    /// 和手机 startLiveWatchWorkout 建场次用的是同一个。手机结束 / 舍弃的匹配都用它——
    /// 原来用 activeLiveSessionID，它对有氧固定返回 nil，手机舍弃或结束有氧时手表永远认不出是同一场。
    private var wristPhoneSessionID: UUID? { wristWorkout.map { $0.sessionID ?? $0.id } }

    /// 当前会话是否应实时向 iPhone 同步组完成 / 休息 / 暂停事件（涵盖手机开练、手表今日计划开练、手表训练包开练）。
    private var shouldSyncLiveEventsToPhone: Bool {
        wristWorkout == nil || wristWorkout?.run == nil
    }

    var todayPlan: BojiWatchPlanPayload? {
        guard let phonePlan, Self.isTodayKey(phonePlan.dateKey) else { return nil }
        return phonePlan
    }

    var availableTemplates: [BojiWatchTemplate] {
        let templates = phonePlan?.templates ?? []
        let recent = wrist.recentTemplates.compactMap { id in templates.first(where: { $0.id == id }) }
        return recent + templates.filter { item in !recent.contains(where: { $0.id == item.id }) }
    }

    // 手表已结束的独立有氧可能仍有旧的手机占位计划在传输中。
    // 按结果 UUID 匹配，不比较两端格式不同的 sessionKey。
    private func alreadyEndedCardio(_ id: UUID?) -> Bool {
        guard let id else { return false }
        if let lastWorkout, lastWorkout.run != nil, lastWorkout.endedAt != nil, lastWorkout.id == id { return true }
        return wrist.pending.contains { $0.run != nil && $0.id == id && $0.endedAt != nil }
    }

    var canStartToday: Bool {
        guard let plan = todayPlan, plan.detailsPending != true, plan.sessionFinished != true, plan.sessionEnded != true,
              plan.exercises.contains(where: { $0.completedSets < $0.targetSets }) else { return false }
        if alreadyEndedCardio(plan.workoutSessionID) { return false }
        // BUILD199：这份计划生成于它的场次被舍弃之前（新计划还没到）：先不提供开始 / 继续。
        if predatesDiscard(plan) { return false }
        if let id = plan.workoutSessionID, wrist.latest?.sessionID == id, wrist.latest?.endedAt != nil, plan.sessionActive != true {
            return false
        }
        return !wrist.pending.contains { $0.run == nil && $0.sessionID != nil && $0.sessionID == plan.workoutSessionID }
    }

    var nextTarget: BojiWatchSetTarget? {
        guard let exercise = currentExercise,
              let id = nextUnconsumedSetID(for: exercise) ?? exercise.nextSetID else { return nil }
        return wrist.partialSides[id] ?? exercise.setTargets?.first { $0.id == id }
    }

    /// iPhone 当前是否允许记录训练。手机下发 writesAllowed == false（会员状态没生效）时手表不再发起新的训练，
    /// 免得在手表上记了半天、手机一条都没收。
    var phoneWritesAllowed: Bool { phonePlan?.writesAllowed != false }

    /// 当前这一组的重量（左右分侧时是正在做的那一侧）。
    private var currentWeightValue: Double {
        if let target = sides, target.isSplit {
            return (editingRightSide ? target.rightWeight : target.leftWeight) ?? currentExercise?.targetWeight ?? 0
        }
        return currentExercise?.targetWeight ?? 0
    }

    /// 「不填重量不能保存」。计时组、有氧、自重动作不需要重量；其余动作必须填过重量才保存：
    /// 重量大于 0，或者用户明确确认过「重量填 0」。和 iPhone 端「重量必填，自重填 0」是同一条规则。
    var needsWeightEntry: Bool {
        guard let exercise = currentExercise else { return false }
        return weightNeedsEntry(currentWeightValue, exercise: exercise)
    }

    private func weightNeedsEntry(_ weight: Double, exercise: BojiWatchExerciseItem) -> Bool {
        guard exercise.isCardio != true, exercise.isBodyweight != true, exercise.durationSeconds == nil else { return false }
        // 0 只有用户明确点过「重量填 0」才算填了。表冠在 0 上往下转不算——
        // 那样也会记下一次「调过重量」，在 0 上往下转一下就能绕过必填。
        return weight <= 0 && !zeroWeightConfirmed.contains(exercise.id)
    }

    /// 用户在手表上确认了当前这一组的重量（包括明确确认成 0）。之后这一组才能保存。
    func confirmWeightEntry() {
        guard let exercise = currentExercise,
              let setID = nextUnconsumedSetID(for: exercise) ?? exercise.nextSetID else { return }
        let value = currentWeightValue
        if var target = sides, target.isSplit {
            if editingRightSide { target.rightWeight = value } else { target.leftWeight = value }
            updateSides(target)
        }
        var entry = crownOverrides[setID] ?? (weight: nil, reps: nil)
        entry.weight = value
        crownOverrides[setID] = entry
        if value <= 0 { zeroWeightConfirmed.insert(exercise.id) }
        persistWristState()
        weightEntryRevision &+= 1
        WKInterfaceDevice.current().play(.click)
    }

    /// 给用户看一句提示（8 秒后自动消失，也可以手动关掉）。原来这些情况都是悄悄 return。
    private func showWristNotice(_ text: String, haptic: WKHapticType = .failure) {
        wristNoticeTask?.cancel()
        wristNotice = text
        WKInterfaceDevice.current().play(haptic)
        wristNoticeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard let self, !Task.isCancelled else { return }
            if self.wristNotice == text { self.wristNotice = nil }
        }
    }

    func dismissWristNotice() {
        wristNoticeTask?.cancel()
        wristNoticeTask = nil
        wristNotice = nil
    }

    @Published private(set) var plan: BojiWatchPlanPayload?
    @Published private(set) var selectedIndex = 0
    @Published private(set) var isSessionActive = false
    @Published private(set) var isSessionPaused = false
    @Published private(set) var heartRateBPM: Int = 0
    @Published private(set) var distanceKM: Double = 0
    @Published private(set) var elapsedSeconds: Int = 0
    @Published private(set) var activeEnergyKcal: Double = 0
    @Published private(set) var restTotalSeconds: Int = 0
    @Published private(set) var restPreAlertSeconds: Int = 29
    @Published private(set) var planIsStale = false
    @Published private(set) var detectorPhase: WatchMotionDetectorOutput.Phase = .idle
    @Published private(set) var periodicityScore: Double = 0
    @Published private(set) var activeSeconds: TimeInterval = 0
    @Published private(set) var liveDetectedReps: Int = 0
    @Published private(set) var restRemainingSeconds: Int = 0
    @Published private(set) var pendingConfirm: PendingSetConfirmation?
    /// 已经识别出来、但用户还没确认的组。必须手动逐组处理，不能替用户写入。
    private var pendingQueue: [PendingSetConfirmation] = []
    /// 排队中的组数，用于界面提示「还有 N 组等你确认」。
    @Published private(set) var queuedConfirmationCount: Int = 0
    @Published private(set) var statusMessage: String = "等待手机同步今日训练"
    @Published private(set) var sessionErrorMessage: String?
    /// 要马上让用户看到的一句话：iPhone 的回执说这一组 / 这场训练没记上，或者本地没过校验（比如还没填重量）。
    /// 之前这些情况都是悄悄 return，用户看到的只有「点了没反应」。
    @Published private(set) var wristNotice: String?
    /// 重量填写状态变了（填了 / 确认成 0），让界面重新判断「这一组能不能保存」。
    @Published private(set) var weightEntryRevision = 0
    @Published private(set) var tryOutPhase: TryOutPhase = .idle
    @Published private(set) var tryOutLiveReps: Int = 0
    @Published private(set) var tryOutExerciseName: String = ""
    @Published private(set) var readyForNextSetHint = false
    /// 手机已经结束并保存了本次训练。为 true 时手表不再显示记组界面。
    @Published private(set) var planFinished = false

    private let healthStore = HKHealthStore()
    private var workoutSession: HKWorkoutSession?
    private var workoutBuilder: HKLiveWorkoutBuilder?
    private var liveHeartRateQuery: HKAnchoredObjectQuery?
    private let motionManager = CMMotionManager()
    private let motionQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "com.bojiclub.watch.motion50hz"
        q.maxConcurrentOperationCount = 1
        q.qualityOfService = .userInteractive
        return q
    }()
    private let imuLock = NSLock()
    private var detector: WatchSetMotionDetector?
    private var classifier = BojiMotionFamilyClassifier()
    private var restTimerTask: Task<Void, Never>?
    private var elapsedTimerTask: Task<Void, Never>?
    private var tryOutTask: Task<Void, Never>?
    /// 仅记录「体验一下」自己创建的训练会话，用于安全丢弃，避免误伤正式训练。
    private var tryOutOwnedSession: HKWorkoutSession?
    private var tryOutDetector: WatchSetMotionDetector?
    private var tryOutMessageID: UUID?
    private var tryOutTargetReps = 10
    private var tryOutFamily: BojiMotionFamily = .pushPress
    private var tryOutStartedAt: Date?
    private var tryOutSamples: [BojiSenseMotionSample] = []
    private var lastTryOutEmitAt = Date.distantPast
    private var lastSetCompletedAt: Date?
    private var peakHeartRateDuringSet: Int = 0
    private var pendingOutbound: [[String: Any]] = []
    nonisolated(unsafe) private var _lastUIMetricsDate = Date.distantPast
    /// 已在腕上识别但还没被手机确认的 setID。用来保证连续两组不会抢同一个 setID。
    private var locallyConsumedSetIDs: Set<UUID> = []
    /// 当前识别器是按哪个动作 / 识别模式建的。计划同步很频繁，
    /// 不能每次同步都重建识别器，否则做组做到一半状态被清空，自动记组永远出不来。
    private var detectorFamily: BojiMotionFamily?
    private var detectorFallback = false
    /// BUILD188 #10 + BOJI Q1.0 v2：当前识别器用的计次参数、动作运动学上下文与端侧分段验证模型。
    private var detectorParameters: BojiRepCounterParameters = .standard
    private var detectorKinematicContext: BojiExerciseKinematicContext?
    private let segmenter = BojiSetSegmenter()
    private var isStartingSession = false
    private var pendingAbandonTask: Task<Void, Never>?
    /// 手表最近一次「继续训练」的时间。生成得更早的手机计划不知道这次继续，不拿它再暂停一次。
    private var lastLocalResumeAt = Date.distantPast
    /// 启动时是否已经确认过「系统里有没有没结束的体能会话」。
    private var launchSessionSettled = false
    private var wristNoticeTask: Task<Void, Never>?
    /// 发件箱重发的定时器。
    private var replayTask: Task<Void, Never>?
    /// 用户在手表上明确把某个动作的重量确认成 0（自重 / 无额外负重）。同一动作后面的组不再重复要求填重量。
    private var zeroWeightConfirmed: Set<UUID> = []
    /// BUILD213 #1：手表上结束并保存过的场次 id → 结束时间。
    private var finishMarks: [UUID: Date] = [:]
    /// BUILD199：已舍弃的场次（场次 id → 舍弃时间）。手机舍弃、手表舍弃都记在这里，持久化，保留 2 天。
    private var discardMarks: [UUID: Date] = [:]
    /// BUILD199：已执行过的控制指令（sendMessage 与 transferUserInfo 会各到一份），按 id 去重。
    private var handledControlIDs: [UUID] = []
    private static let discardMarksKey = "boji.watch.discardMarks.v1"

    // MARK: BUILD170：一场训练里的多段健康记录
    // 手表系统不允许在同一条运动记录里把「力量训练」换成「跑步」这类不同类型（只有铁人三项可以），
    // 所以切到有氧时先把上一段存进健康，再用对应类型开新的一段。几段共用一个 group id 写进元数据，
    // 手机读健康时按它把这几段合成同一场显示。
    static let segmentGroupMetadataKey = "BojiSegmentGroup"
    static let segmentIndexMetadataKey = "BojiSegmentIndex"
    private var segmentGroupID = UUID()
    private var segmentIndex = 0
    private var segmentStartedAt = Date()
    private var currentSegmentKey: String?
    private var segmentSwitchTask: Task<Void, Never>?
    /// 之前几段累计的活动消耗；当前一段的读数加上它才是整场的消耗。
    private var energyOffsetKcal: Double = 0
    /// 手表这场记录是因为手机开了一段有氧 / 跑步才启动的（手机没有在进行力量训练）。
    private var sessionStartedForBlock = false
    /// BUILD188 #12 C5：被手机暂停的那一段。只有手机暂停的，手机继续时才自动继续（用户在手表上自己暂停的不动）。
    private var pausedByPhoneBlockID: UUID?
    /// 被手机力量会话暂停的状态标记。
    private var pausedByPhoneStrength = false
    /// 真实时钟计时基线（防止手表息屏/挂起后 Task.sleep 漂移）。
    private var sessionWallStartAt: Date?
    private var sessionPausedAt: Date?
    private var sessionPausedAccumulated: TimeInterval = 0
    /// 手机端发起 3-2-1 训前倒计时时，手表端同步显示的倒计时与 GO 提示。
    @Published private(set) var remoteCountdownSeconds: Int? = nil
    @Published private(set) var remoteCountdownGo: Bool = false
    /// BOJI Q2.0：空白模板自由开练模式（无需预设动作列表，做完自动识别动作与次数）。
    @Published private(set) var isFreeformMode: Bool = false
    private let q2SessionPrior = BojiQ2SessionPrior()
    /// 手表端本地快捷开关覆盖值，立即生效并双向同步给手机。
    @Published private(set) var localAutoDetectOverride: Bool? = nil
    private var remoteCountdownTask: Task<Void, Never>?

    var isAutoDetectEnabled: Bool {
        localAutoDetectOverride ?? (plan?.autoDetectEnabled ?? true)
    }

    func toggleAutoDetect() {
        let next = !isAutoDetectEnabled
        localAutoDetectOverride = next
        WKInterfaceDevice.current().play(.click)
        if next {
            rebuildDetector()
            start50HzIMU()
        } else {
            motionManager.stopDeviceMotionUpdates()
            WatchHardwareActivityGuard.shared.stop()
            detectorPhase = .idle
            liveDetectedReps = 0
            periodicityScore = 0
            activeSeconds = 0
            pendingConfirm = nil
            pendingQueue.removeAll()
            queuedConfirmationCount = 0
        }
        if WCSession.isSupported(), WCSession.default.activationState == .activated {
            let payload: [String: Any] = ["boji_watch_auto_detect": next]
            if WCSession.default.isReachable {
                WCSession.default.sendMessage(payload, replyHandler: nil) { _ in
                    if WCSession.default.activationState == .activated {
                        WCSession.default.transferUserInfo(payload)
                    }
                }
            } else {
                WCSession.default.transferUserInfo(payload)
            }
        }
    }
    /// 不可达时 updateApplicationContext 节流时间。
    private var lastContextTelemetryAt: Date = .distantPast
    private var lastContextActiveState: Bool? = nil
    /// 在手表上手动点选了某个有氧动作。
    private var manualCardioExerciseID: UUID?
    /// 自动开启健康会话的节流，避免每次计划同步都重新申请权限。
    private var lastAutoStartAttemptAt = Date.distantPast

    var currentExercise: BojiWatchExerciseItem? {
        let list = plan?.exercises ?? []
        // 手机正在计时的有氧段不在当天计划里（计划外单独跑步）：手表上临时显示这一段。
        if let block = plan?.activeBlock, !list.contains(where: { $0.id == block.id }) {
            return Self.blockItem(block)
        }
        guard !list.isEmpty else { return nil }
        let idx = min(max(0, selectedIndex), list.count - 1)
        return list[idx]
    }

    private static func blockItem(_ block: BojiWatchActiveBlock) -> BojiWatchExerciseItem {
        BojiWatchExerciseItem(
            id: block.id, name: block.name, muscle: "有氧", isCardio: true,
            targetSets: 1, completedSets: 0, nextSetID: nil, remainingSetIDs: [],
            nextSetIndex: 1, targetWeight: 0, targetReps: 0, durationSeconds: nil, restSeconds: 0,
            motionFamily: BojiMotionFamily.infer(exerciseName: block.name, muscle: "有氧", isCardio: true)
        )
    }

    /// 当前这一段健康记录应该按哪个有氧动作记；返回 nil 表示按力量训练记。
    /// 只在有氧真的开始时才切过去：手机开着全屏有氧 / 跑步、在手表上手动选了有氧，或者今天的计划本来就只有有氧。
    /// 不因为「下一个动作是有氧」就提前切，免得休息时或直接结束训练时多出一段几秒钟的跑步记录。
    private var segmentCardioExercise: BojiWatchExerciseItem? {
        guard let current = currentExercise, current.isCardio else { return nil }
        if plan?.activeBlock != nil { return current }
        if let manual = manualCardioExerciseID, manual == current.id { return current }
        let list = plan?.exercises ?? []
        if !list.isEmpty, list.allSatisfy(\.isCardio) { return current }
        return nil
    }

    private func desiredConfiguration() -> HKWorkoutConfiguration {
        let config = HKWorkoutConfiguration()
        guard let cardio = segmentCardioExercise else {
            config.activityType = .traditionalStrengthTraining
            config.locationType = .indoor
            return config
        }
        let exName = cardio.name.lowercased()
        // 手表独立开练按传输标识配置。来自旧计划或手机的临时动作才需要按名称推断。
        let machine = wristWorkout?.run?.indoorMachine ?? BojiCardioMachineKind.infer(from: exName)
        switch machine {
        case .treadmill: config.activityType = .running
        case .inclineWalker: config.activityType = .walking
        case .stairClimber: config.activityType = .stairClimbing
        case .cycling: config.activityType = .cycling
        case .elliptical: config.activityType = .elliptical
        case .rowing: config.activityType = .rowing
        case .skiErg: config.activityType = .crossCountrySkiing
        case .jumpRope: config.activityType = .jumpRope
        case .swimming: config.activityType = .swimming
        case .general:
            if exName.contains("快走") || exName.contains("健走") || exName.contains("步行") {
                config.activityType = .walking
            } else if exName.contains("操") || exName.contains("舞") || exName.contains("dance") {
                config.activityType = .dance
            } else {
                config.activityType = .mixedCardio
            }
        }
        let outdoorBlock = plan?.activeBlock.map { $0.id == cardio.id && $0.outdoor } ?? false
        let outdoor = wristWorkout?.run.map { $0 == .outdoor } ?? (outdoorBlock || exName.contains("户外"))
        config.locationType = outdoor ? .outdoor : .indoor
        if config.activityType == .swimming {
            if config.locationType == .outdoor {
                config.swimmingLocationType = .openWater
            } else {
                config.swimmingLocationType = .pool
                config.lapLength = HKQuantity(unit: .meter(), doubleValue: 25)
            }
        }
        return config
    }

    /// 不使用无关的步行距离填充跳绳、椭圆机等项目。
    private nonisolated static func distanceType(for activity: HKWorkoutActivityType) -> HKQuantityType? {
        switch activity {
        case .walking, .running: return HKQuantityType.quantityType(forIdentifier: .distanceWalkingRunning)
        case .cycling: return HKQuantityType.quantityType(forIdentifier: .distanceCycling)
        case .swimming: return HKQuantityType.quantityType(forIdentifier: .distanceSwimming)
        default: return nil
        }
    }

    private static func segmentKey(_ config: HKWorkoutConfiguration) -> String {
        "\(config.activityType.rawValue)-\(config.locationType.rawValue)"
    }

    /// BUILD178e：App 入口与「从 iPhone 拉起训练」的系统回调共用这一个实例。
    static let shared = WatchWorkoutManager()
    /// 手机拉起训练时带来的配置；还没收到手机计划时用它开第一段。
    private var remoteStartConfiguration: HKWorkoutConfiguration?
    /// BUILD178i：被手机拉起后，先按手机给的类型开记录；在收到这之后的新计划之前不按旧缓存切段。
    private var remoteStartedAt: Date?
    /// 标记当前会话是由 iPhone `startWatchApp` 远程拉起的，确保收到有氧块同步后能正确绑定 sessionStartedForBlock 并在手机结束时自动收尾。
    private var startedFromRemote = false
    /// BUILD178i：这一场手表记录是在手机「训练进行中」时开的（手机那场的身份）。
    /// 之后手机变成「没有在练」而且不是正常结束 → 说明手机放弃 / 删除了这场，手表丢弃记录。
    private var phoneSessionKeyWhileRecording: String?
    /// BUILD178i：用户在手表上主动结束的那一场；同一场不再自动重新开始。
    private var watchEndedSessionKey: String?
    /// BUILD178i：表冠调过的重量 / 次数（按组 id 记），手机同步计划时不被覆盖。
    private var crownOverrides: [UUID: (weight: Double?, reps: Int?)] = [:]
    /// v13 #3：同动作刚做完一组后保留当前重量（仅当下一正式组无独立预设重量时补位）。
    private var lastExerciseWeight: [UUID: Double] = [:]
    /// v17 P1-01：仅记录用户主动调整过的正式组重量/次数及其原计划基准值；
    /// 下一正式组只有原计划基准相同时才沿用调整值，不覆盖金字塔等独立计划目标。
    private var userAdjustedCarry: [UUID: (weight: Double?, reps: Int?, baseWeight: Double, baseReps: Int)] = [:]
    private var lastSetFinishedAtByExercise: [UUID: Date] = [:]
    /// v13 #2：墙钟组间休息截止时刻与同步防抖状态（息屏/垂腕不漂移，支持双端跳过与顺延对齐）。
    private var restEndsAt: Date?
    private var lastAppliedRestUpdatedAt: Date = .distantPast
    private var localRestStartedAt: Date = .distantPast
    /// 防止休息自然结束或主动跳过后被手机迟到的旧快照复活重开。
    private var lastCompletedRestDeadline: Date?
    private var lastRestCompletedAt: Date = .distantPast
    /// BUILD216 #2：本地点击「跳过」的时间戳，用于拦截在途的手机旧休息快照回弹。
    private var localRestSkippedAt: Date = .distantPast
    private var restDidPreAlert = false
    private var restLastCountdownTick: Int = -1
    private var restExtensionsUsed = 0
    private var restPeakHR: Int = 0
    private var watchRestAlertTask: Task<Void, Never>?
    private let watchRestNotificationIDs = ["boji.watch.rest.pre", "boji.watch.rest.done"]
    /// BUILD178i：用户在手表上手动选的动作和时间；计划同步时 15 分钟内保持在这个动作上。
    private var manualSelection: (id: UUID, at: Date)?

    /// 手机点「开始训练」后由系统回调：手表直接进入训练与心率监测。已经在运行同一场就忽略。
    func startFromPhone(_ configuration: HKWorkoutConfiguration) {
        cancelRemoteCountdown()
        // BUILD178i：正在「体验一下」时也要让位给真正的训练（原来直接忽略）。
        if tryOutPhase != .idle || tryOutOwnedSession != nil { endTryOut(sendCancel: true) }
        // 若残留的是已结束/已停止的旧体能会话句柄，先清掉再启动新会话，避免误拦。
        if let existing = workoutSession, existing.state == .ended || existing.state == .stopped {
            workoutSession = nil
            workoutBuilder = nil
            currentSegmentKey = nil
            isSessionActive = false
        }
        guard workoutSession == nil, wristWorkout == nil, !isFinalizing, !isSessionPaused else { return }
        if canResumePhoneMonitor, configuration.activityType != .traditionalStrengthTraining { return }
        remoteStartConfiguration = configuration
        remoteStartedAt = Date()
        startedFromRemote = true
        // 若手机当前并没有在进行力量会话且拉起的是有氧类型，先标为块会话，防止手机结束有氧后手表会话永不结束。
        if configuration.activityType != .traditionalStrengthTraining, plan?.sessionActive != true {
            sessionStartedForBlock = true
        }
        watchEndedSessionKey = nil
        planFinished = false
        lastAutoStartAttemptAt = Date()
        statusMessage = "手机已开始训练"
        startWatchSession()
    }

    override init() {
        super.init()
        routeLocationManager.delegate = self
        routeLocationManager.desiredAccuracy = kCLLocationAccuracyBest
        routeLocationManager.distanceFilter = 8
        routeLocationManager.activityType = .fitness
        loadPendingOutbound()
        loadDiscardMarks()
        restoreWristState()
        restPreAlertSeconds = Self.storedRestPreAlertSeconds
        var restored = false
        let cached = cachedPhonePlan()
        if WCSession.isSupported() {
            let session = WCSession.default
            session.delegate = self
            session.activate()
            if let data = session.receivedApplicationContext["boji_watch_plan"] as? Data,
               let decoded = try? JSONDecoder().decode(BojiWatchPlanPayload.self, from: data) {
                phonePlan = cached
                applyPlan(decoded.resolvingUpdate(over: cached) ?? cached ?? decoded)
                restored = true
            }
            if let restData = session.receivedApplicationContext["boji_watch_rest"] as? Data,
               let restState = try? JSONDecoder().decode(BojiWatchRestState.self, from: restData) {
                applyPhoneRestState(restState)
            }
        }
        if !restored { loadCachedPlan() }
        if let draft = wristWorkout { restoreWristDraft(draft) }
        // BUILD178i：App 被系统结束后重新打开，立刻把还在进行的训练接回来（原来要等用户点「开始」）。
        Task { @MainActor [weak self] in await self?.recoverActiveSessionIfNeeded() }
    }

    /// 系统里还有一场没结束的运动会话 → 接回来。`WKApplicationDelegate.handleActiveWorkoutRecovery` 也走这里。
    func recoverActiveSessionIfNeeded() async {
        guard workoutSession == nil, !isStartingSession,
              let recovered = try? await healthStore.recoverActiveWorkoutSession(), workoutSession == nil else {
            settleLaunchSession()
            return
        }
        if wristWorkout == nil, let recent = lastWorkout, recent.healthState == "unconfirmed",
           let started = recovered.startDate, let deadline = recent.endedAt,
           started >= recent.startedAt.addingTimeInterval(-5), started <= deadline {
            attachRecovered(recovered)
            isFinalizing = true
            stopWatchSession(at: deadline, syncIdentifier: recent.id, run: recent.run, route: recent.route ?? []) { [weak self] state, id in
                guard let self else { return }
                self.finishWristArchive(id: recent.id, state: state, healthID: id)
                self.isFinalizing = false
                self.persistWristState()
                self.flushWorkoutArchives()
            }
            settleLaunchSession()
            return
        }
        attachRecovered(recovered)
        settleLaunchSession()
    }

    /// 启动时的会话状态确认完了。缓存里的手机计划如果写着「手机已经结束这场」，这时才跟着收尾
    /// （会话已经接回来，健康数据能正常写入；启动初期收到的那份先压着不处理）。
    private func settleLaunchSession() {
        guard !launchSessionSettled else { return }
        launchSessionSettled = true
        // BUILD199：启动期间收到过舍弃指令（当时会话还没接回来，只记了标记）：现在丢弃。
        if let draft = wristWorkout, isDiscarded(wristPhoneSessionID, startedAt: draft.startedAt) {
            discardWristWorkout(notifyPhone: false)
            return
        }
        guard wristWorkout != nil, let payload = phonePlan else { return }
        applyPhonePlanToWristWorkout(payload)
    }

    private func attachRecovered(_ recovered: HKWorkoutSession) {
        recovered.delegate = self
        workoutSession = recovered
        let builder = recovered.associatedWorkoutBuilder()
        if builder.dataSource == nil {
            builder.dataSource = makeLiveDataSource(for: recovered.workoutConfiguration)
        } else if let hrType = HKQuantityType.quantityType(forIdentifier: .heartRate) {
            builder.dataSource?.enableCollection(for: hrType, predicate: nil)
        }
        workoutBuilder = builder
        workoutBuilder?.delegate = self
        if wristWorkout != nil { startMirroringIfAvailable(recovered) }
        isSessionPaused = wristWorkout != nil && wrist.pausedAt != nil || recovered.state == .paused
        if isSessionPaused, recovered.state == .running { recovered.pause() }
        isSessionActive = !isSessionPaused
        // 恢复的是上一次 App 被系统结束前那一段：沿用当时保存的分段编号，后面切段仍归同一场。
        restoreSegmentState()
        currentSegmentKey = Self.segmentKey(recovered.workoutConfiguration)
        segmentStartedAt = recovered.startDate ?? Date()
        sessionWallStartAt = recovered.startDate ?? Date()
        sessionPausedAt = isSessionPaused ? Date() : nil
        sessionPausedAccumulated = 0
        sessionErrorMessage = nil
        if let hrType = HKQuantityType.quantityType(forIdentifier: .heartRate),
           let bpm = builder.statistics(for: hrType)?.mostRecentQuantity()?.doubleValue(for: HKUnit.count().unitDivided(by: .minute())),
           bpm > 0 {
            heartRateBPM = Int(bpm.rounded())
        }
        if let distType = Self.distanceType(for: recovered.workoutConfiguration.activityType),
           let meters = builder.statistics(for: distType)?.sumQuantity()?.doubleValue(for: .meter()),
           meters > 0 {
            distanceKM = meters / 1000.0
        }
        if let energyType = HKQuantityType.quantityType(forIdentifier: .activeEnergyBurned),
           let kcal = builder.statistics(for: energyType)?.sumQuantity()?.doubleValue(for: .kilocalorie()),
           kcal > 0 {
            activeEnergyKcal = energyOffsetKcal + kcal
        }
        startLiveHeartRateQuery(from: segmentStartedAt)
        startElapsedTicker()
        statusMessage = "已恢复未结束的训练会话"
        if recovered.workoutConfiguration.activityType == .traditionalStrengthTraining, !isSessionPaused {
            rebuildDetector()
            start50HzIMU()
        }
        if let draft = wristWorkout {
            sessionWallStartAt = draft.startedAt
            sessionPausedAt = wrist.pausedAt ?? (isSessionPaused ? sessionPausedAt : nil)
            if isSessionPaused { wrist.pausedAt = sessionPausedAt }
            sessionPausedAccumulated = wrist.pausedSeconds
            if draft.run == .outdoor && !isSessionPaused { startRouteCapture() }
        }
        switchSegmentIfNeeded()
    }

    func toggleWorkoutSession() {
        if isSessionPaused { resumeWatchSession() }
        else if hasWorkout { pauseWatchSession() }
        else { enableWorkoutSensors() }
    }

    func resumePhoneMonitor() {
        guard canResumePhoneMonitor, let phonePlan else { return }
        stoppedPhoneBlockID = nil
        watchEndedSessionKey = nil
        persistWristState()
        applyPlan(phonePlan)
        if workoutSession == nil, !isSessionPaused { startWatchSession() }
    }

    func pauseWatchSession(syncToPhone: Bool = true, updateHealth: Bool = true, at date: Date = Date()) {
        guard hasWorkout, !isSessionPaused else { return }
        if updateHealth { workoutSession?.pause() }
        motionManager.stopDeviceMotionUpdates()
        sessionPausedAt = date
        isSessionActive = false
        isSessionPaused = true
        if wristWorkout != nil {
            routeLocationManager.stopUpdatingLocation()
            routeNeedsNewAnchor = true
            wrist.pausedAt = date
            if isRestPaused, restPausedRemainingSeconds > 0 {
                wrist.restPausedRemaining = restPausedRemainingSeconds
                wrist.restTotal = max(restTotalSeconds, restPausedRemainingSeconds)
            } else {
                wrist.restPausedRemaining = nil
                wrist.restTotal = restEndsAt.map { max(0, Int(ceil($0.timeIntervalSince(date)))) } ?? 0
            }
            wrist.restDeadline = nil
        }
        cancelRestCountdown()
        persistWristState()
        statusMessage = "训练已暂停（可随时继续）"
        pushTelemetryToPhone(forceContext: true)
        if syncToPhone { sendPhonePauseEvent(.workoutPaused, at: date) }
        if updateHealth { WKInterfaceDevice.current().play(.click) }
    }

    func resumeWatchSession(syncToPhone: Bool = true, updateHealth: Bool = true, at date: Date = Date()) {
        guard isSessionPaused else { return }
        lastLocalResumeAt = date
        if let pausedAt = sessionPausedAt {
            if wristWorkout != nil, date > pausedAt {
                wrist.recordedPauses = (wrist.recordedPauses ?? []) + [BojiWatchPauseInterval(start: pausedAt, end: date)]
            }
            let duration = max(0, date.timeIntervalSince(pausedAt))
            timedSetStartedAt = timedSetStartedAt?.addingTimeInterval(duration)
            sessionPausedAccumulated += duration
        }
        sessionPausedAt = nil
        isSessionPaused = false
        if wristWorkout != nil {
            wrist.pausedAt = nil
            wrist.pausedSeconds = sessionPausedAccumulated
            if let pausedRem = wrist.restPausedRemaining, pausedRem > 0 {
                isRestPaused = true
                restPausedRemainingSeconds = pausedRem
                restRemainingSeconds = pausedRem
                restTotalSeconds = max(wrist.restTotal, pausedRem)
                restEndsAt = nil
            } else if wrist.restTotal > 0, restEndsAt == nil {
                startRestCountdown(seconds: wrist.restTotal)
            }
            persistWristState()
        }
        if let session = workoutSession, session.state != .ended, session.state != .stopped {
            if updateHealth { session.resume() }
            isSessionActive = true
            if segmentCardioExercise == nil { start50HzIMU() }
            if wristWorkout?.run == .outdoor { startRouteCapture() }
        } else {
            workoutSession = nil
            workoutBuilder = nil
            currentSegmentKey = nil
            startElapsedTicker()
            startWatchSession()
        }
        if syncToPhone { sendPhonePauseEvent(.workoutResumed, at: date) }
        pushTelemetryToPhone(forceContext: true)
        if updateHealth { WKInterfaceDevice.current().play(.start) }
    }

    private func sendPhonePauseEvent(_ kind: BojiWatchSetEvent.Kind, at date: Date) {
        // A pause of a phone-managed cardio block is controlled by its iPhone timer.
        guard shouldSyncLiveEventsToPhone, let plan, plan.activeBlock == nil else { return }
        let event = BojiWatchSetEvent(kind: kind, dateKey: plan.dateKey, exerciseID: currentExercise?.id ?? UUID(),
            setID: UUID(), reps: 0, weight: 0, durationSeconds: nil, confidence: 1,
            detectedFamily: .nonExerciseRest, createdAt: date, workoutSessionID: activeLiveSessionID, ownerID: plan.ownerID)
        sendEventToPhone(event, imuSamples: [])
    }

    /// notifyPhone == false：这场训练是手机先结束 / 保存的（手表只是跟着收尾），不再给手机发结束事件。
    @discardableResult
    func finishWorkoutSession(notifyPhone: Bool = true) -> Bool {
        guard !isFinalizing else { return false }
        if wristWorkout == nil, let block = plan?.activeBlock {
            stoppedPhoneBlockID = block.id
            persistWristState()
            let stopEvent = BojiWatchSetEvent(
                kind: .workoutEndedOnWatch,
                dateKey: plan?.dateKey ?? Self.todayKey(),
                exerciseID: block.id,
                setID: UUID(),
                reps: 0,
                weight: 0,
                durationSeconds: nil,
                confidence: 1,
                detectedFamily: .nonExerciseRest,
                createdAt: Date(),
                workoutSessionID: plan?.workoutSessionID,
                ownerID: plan?.ownerID
            )
            sendEventToPhone(stopEvent, imuSamples: [])
            stopWatchSession()
            return true
        }

        let end = Date()
        let usesPhoneSession = wristWorkout == nil
        // BUILD213 #1：结束前先记下这一场在手机上的场次 id，后面 wristWorkout / plan 会被清掉。
        let endedLiveID = wristPhoneSessionID ?? plan?.workoutSessionID
        guard var result = wristWorkout ?? plan.map({ payload in
            let resolvedTitle: String = {
                if let block = payload.activeBlock { return block.name }
                if !payload.exercises.isEmpty && payload.exercises.allSatisfy(\.isCardio) {
                    return payload.exercises.first?.name ?? "有氧训练"
                }
                return "力量训练"
            }()
            return BojiWatchWorkoutResult(ownerID: payload.ownerID, dateKey: payload.dateKey, sessionID: payload.workoutSessionID,
                title: resolvedTitle, run: nil, startedAt: sessionWallStartAt ?? end, exercises: payload.exercises,
                completed: [])
        }) else { return false }
        if usesPhoneSession {
            result.completed = wrist.remoteSets.filter { $0.dateKey == result.dateKey && $0.workoutSessionID == result.sessionID }
        }
        result.endedAt = end
        if wristWorkout != nil {
            var pauses = wrist.recordedPauses ?? []
            if let started = sessionPausedAt, end > started { pauses.append(BojiWatchPauseInterval(start: started, end: end)) }
            result.pauseIntervals = pauses
        }
        let finishClock = sessionPausedAt ?? end
        let duration = max(0, finishClock.timeIntervalSince(result.startedAt) - sessionPausedAccumulated)
        result.elapsedSeconds = max(elapsedSeconds, Int(duration.rounded(.down)))
        result.distanceKM = distanceKM
        let fullRoute = result.run == .outdoor ? routePoints : []
        if !fullRoute.isEmpty {
            let last = fullRoute.count - 1
            let count = min(240, fullRoute.count)
            result.route = (0..<count).map { index in fullRoute[index * last / max(1, count - 1)] }
        }
        result.energyKcal = activeEnergyKcal
        if let type = HKObjectType.quantityType(forIdentifier: .heartRate),
           let average = workoutBuilder?.statistics(for: type)?.averageQuantity() {
            result.averageHeartRate = Int(average.doubleValue(for: HKUnit.count().unitDivided(by: .minute())).rounded())
        }
        result.exercises = plan?.exercises ?? result.exercises
        // Preserve a side the user explicitly completed even if they end before doing the other side.
        for index in result.exercises.indices {
            let item = result.exercises[index]
            let remaining = item.remainingSetIDs ?? item.nextSetID.map { [$0] } ?? []
            for id in remaining {
                guard let side = wrist.partialSides[id], side.isSplit,
                      side.leftCompleted == true || side.rightCompleted == true else { continue }
                let left = side.leftCompleted == true
                let right = side.rightCompleted == true
                result.completed.append(BojiWatchSetEvent(kind: .confirmedSet, dateKey: result.dateKey,
                    exerciseID: item.id, setID: id,
                    reps: max(left ? side.leftReps ?? 0 : 0, right ? side.rightReps ?? 0 : 0),
                    weight: max(left ? side.leftWeight ?? 0 : 0, right ? side.rightWeight ?? 0 : 0),
                    durationSeconds: nil, confidence: 1, detectedFamily: item.motionFamily,
                    restTotalSeconds: 0, workoutSessionID: result.sessionID, actualTarget: side, ownerID: result.ownerID))
                result.exercises[index].completedSets += 1
            }
        }
        result.healthState = workoutBuilder == nil ? "unavailable" : "saving"
        let hasLog = result.hasRecordedActivity
        if hasLog {
            guard archiveWorkout(result) else {
                sessionErrorMessage = "这次训练仍保留在手表，请重试保存"
                return false
            }
        }
        watchEndedSessionKey = plan?.sessionKey ?? plan?.dateKey
        if let endedLiveID { noteFinish(endedLiveID, at: end) }
        phoneSessionKeyWhileRecording = nil
        lastWorkout = result
        workoutSyncLabel = hasLog ? "待同步至 iPhone" : (result.run == nil ? "本次未登记训练组" : "本次有氧未产生记录")
        isFinalizing = true
        let finalizedID = result.id
        let finalizedWorkoutID = result.sessionID
        let finalizedDateKey = result.dateKey
        // 无论手机是否锁屏或本次是否有新增组，立即通过 transferUserInfo/sendMessage 通知手机结束训练与灵动岛。
        let endEvent = BojiWatchSetEvent(
            kind: .workoutEndedOnWatch,
            dateKey: finalizedDateKey,
            exerciseID: result.exercises.first?.id ?? UUID(),
            setID: UUID(),
            reps: 0,
            weight: 0,
            durationSeconds: nil,
            confidence: 1,
            detectedFamily: .nonExerciseRest,
            createdAt: end,
            workoutSessionID: finalizedWorkoutID ?? finalizedID,
            ownerID: result.ownerID,
            // 跑步也要让手机知道这场结束了（否则手机上的跑步占位会一直显示「训练中」）；
            // hasLog 告诉手机会不会有整场结果回来。
            watchRunEnded: result.run != nil,
            watchResultWillFollow: hasLog
        )
        // 手机已经自己结束并保存了这场训练时不再发结束事件，否则手机会再弹一次完成页。
        if notifyPhone { sendEventToPhone(endEvent, imuSamples: []) }
        stopWatchSession(syncIdentifier: result.id, run: result.run, route: fullRoute, discard: !hasLog) { [weak self] state, healthID in
            guard let self else { return }
            self.finishWristArchive(id: finalizedID, state: state, healthID: healthID)
            if usesPhoneSession { self.wrist.remoteSets.removeAll { $0.workoutSessionID == finalizedWorkoutID && $0.dateKey == finalizedDateKey } }
            self.isFinalizing = false
            self.persistWristState()
            self.flushWorkoutArchives()
            if let phonePlan = self.phonePlan { self.applyPlan(phonePlan) }
        }
        routeLocationManager.stopUpdatingLocation()
        routePoints.removeAll()
        gpsDistanceKM = 0
        locationDenied = false
        locationStatusMessage = nil
        wristWorkout = nil
        sides = nil
        timedSetStartedAt = nil
        pendingConfirm = nil
        pendingQueue.removeAll()
        queuedConfirmationCount = 0
        locallyConsumedSetIDs.removeAll()
        lastExerciseWeight.removeAll()
        userAdjustedCarry.removeAll()
        lastSetFinishedAtByExercise.removeAll()
        zeroWeightConfirmed.removeAll()
        workoutSyncLabel = hasLog ? "待同步至 iPhone" : (result.run == nil ? "本次未登记训练组" : "本次有氧未产生记录")
        if usesPhoneSession { planFinished = true }
        else { plan = phonePlan }
        return true
    }

    /// BUILD178i：手机放弃 / 删除了这场训练 → 手表结束会话，不写入健康（不留一条几小时的空训练）。
    private func abandonWatchSession() {
        pendingAbandonTask?.cancel()
        pendingAbandonTask = nil
        stopLiveHeartRateQuery()
        motionManager.stopDeviceMotionUpdates()
        WatchHardwareActivityGuard.shared.stop()
        isFreeformMode = false
        cancelRestCountdown()
        segmentSwitchTask?.cancel()
        segmentSwitchTask = nil
        workoutSession?.end()
        workoutBuilder?.discardWorkout()
        workoutSession = nil
        workoutBuilder = nil
        currentSegmentKey = nil
        sessionStartedForBlock = false
        startedFromRemote = false
        manualCardioExerciseID = nil
        energyOffsetKcal = 0
        segmentIndex = 0
        UserDefaults.standard.removeObject(forKey: "boji.watch.segmentState.v1")
        stopElapsedTicker()
        // BUILD199：计时基线一起清掉，否则下一场会接着上一场的开始时间和暂停累计算用时。
        sessionWallStartAt = nil
        sessionPausedAt = nil
        sessionPausedAccumulated = 0
        pausedByPhoneStrength = false
        pausedByPhoneBlockID = nil
        elapsedSeconds = 0
        activeEnergyKcal = 0
        heartRateBPM = 0
        distanceKM = 0
        isSessionActive = false
        isSessionPaused = false
        pushTelemetryToPhone(forceContext: true)
        detectorPhase = .idle
        pendingConfirm = nil
        pendingQueue.removeAll()
        queuedConfirmationCount = 0
        crownOverrides.removeAll()
        zeroWeightConfirmed.removeAll()
        lastExerciseWeight.removeAll()
        userAdjustedCarry.removeAll()
        lastSetFinishedAtByExercise.removeAll()
        statusMessage = "手机已放弃本次训练，手表没有写入健康"
        WKInterfaceDevice.current().play(.directionDown)
    }

    func selectNextExercise() {
        guard let count = plan?.exercises.count, count > 0 else { return }
        selectedIndex = (selectedIndex + 1) % count
        timedSetStartedAt = nil
        noteManualSelection()
        refreshEditingTarget()
        persistWristState()
        rebuildDetector()
        switchSegmentIfNeeded()
    }

    func selectExercise(at index: Int) {
        guard let count = plan?.exercises.count, index >= 0, index < count else { return }
        selectedIndex = index
        timedSetStartedAt = nil
        noteManualSelection()
        refreshEditingTarget()
        persistWristState()
        rebuildDetector()
        switchSegmentIfNeeded()
        WKInterfaceDevice.current().play(.click)
    }

    private func noteManualSelection() {
        guard let list = plan?.exercises, list.indices.contains(selectedIndex) else { return }
        let item = list[selectedIndex]
        manualCardioExerciseID = item.isCardio ? item.id : nil
        manualSelection = (item.id, Date())
    }

    func chooseSide(_ right: Bool) {
        guard let target = nextTarget, target.isSplit else { return }
        editingRightSide = right
        sides = target
    }

    func adjustCurrentWeight(steps: Int) {
        guard steps != 0, let exercise = currentExercise, exercise.isBodyweight != true else { return }
        let count = abs(steps)
        let direction = steps > 0 ? 1.0 : -1.0
        for _ in 0..<count {
            let current: Double
            if let target = sides, target.isSplit {
                current = (editingRightSide ? target.rightWeight : target.leftWeight) ?? 0
            } else if let payload = plan, payload.exercises.indices.contains(selectedIndex) {
                current = payload.exercises[selectedIndex].targetWeight
            } else {
                return
            }
            if exercise.isLbsUnit {
                let currentLbs = exercise.displayWeight(fromKilograms: current)
                let stepLbs: Double
                if direction > 0 {
                    stepLbs = currentLbs < 20 ? 2.5 : 5.0
                } else {
                    stepLbs = currentLbs <= 20 ? 2.5 : 5.0
                }
                let nextLbs = max(0, min(1100, ((currentLbs + direction * stepLbs) * 2).rounded() / 2))
                setCurrentWeightKilograms(exercise.kilograms(fromDisplayWeight: nextLbs))
                // BUILD216 #1：用户主动从 >0 向下调到 0，直接视为明确选择 0 重量，不再锁回「—」。
                if current > 0 && nextLbs <= 0 {
                    zeroWeightConfirmed.insert(exercise.id)
                    weightEntryRevision &+= 1
                }
            } else {
                let step: Double
                if direction > 0 {
                    step = current < 10 ? 1.0 : 2.5
                } else {
                    step = current <= 10 ? 1.0 : 2.5
                }
                let nextKg = adjustedWeight(current, delta: direction * step)
                adjustCurrentWeight(delta: direction * step)
                if current > 0 && nextKg <= 0 {
                    zeroWeightConfirmed.insert(exercise.id)
                    weightEntryRevision &+= 1
                }
            }
        }
    }

    func adjustCurrentWeight(delta: Double) {
        guard currentExercise?.isBodyweight != true else { return }
        if var target = sides, target.isSplit {
            if editingRightSide { target.rightWeight = adjustedWeight(target.rightWeight ?? 0, delta: delta) }
            else { target.leftWeight = adjustedWeight(target.leftWeight ?? 0, delta: delta) }
            updateSides(target)
        } else if var payload = plan, payload.exercises.indices.contains(selectedIndex) {
            let weight = adjustedWeight(payload.exercises[selectedIndex].targetWeight, delta: delta)
            payload.exercises[selectedIndex].targetWeight = weight
            plan = payload
            rememberCrown(for: payload.exercises[selectedIndex], weight: weight, reps: nil)
        }
    }

    private func setCurrentWeightKilograms(_ kg: Double) {
        let clamped = max(0, min(500, (kg * 100).rounded() / 100))
        if var target = sides, target.isSplit {
            if editingRightSide { target.rightWeight = clamped }
            else { target.leftWeight = clamped }
            updateSides(target)
        } else if var payload = plan, payload.exercises.indices.contains(selectedIndex) {
            payload.exercises[selectedIndex].targetWeight = clamped
            plan = payload
            rememberCrown(for: payload.exercises[selectedIndex], weight: clamped, reps: nil)
        }
    }

    private func adjustedWeight(_ weight: Double, delta: Double) -> Double {
        max(0, min(500, ((weight + delta) * 10).rounded() / 10))
    }

    func adjustCurrentReps(delta: Int) {
        if var target = sides, target.isSplit {
            if editingRightSide { target.rightReps = max(1, min(200, (target.rightReps ?? 1) + delta)) }
            else { target.leftReps = max(1, min(200, (target.leftReps ?? 1) + delta)) }
            updateSides(target)
        } else if var payload = plan, payload.exercises.indices.contains(selectedIndex) {
            guard payload.exercises[selectedIndex].durationSeconds == nil else { return }
            payload.exercises[selectedIndex].targetReps = max(1, min(200, payload.exercises[selectedIndex].targetReps + delta))
            plan = payload
            rememberCrown(for: payload.exercises[selectedIndex], weight: nil, reps: payload.exercises[selectedIndex].targetReps)
        }
    }

    private func updateSides(_ target: BojiWatchSetTarget) {
        sides = target
        wrist.partialSides[target.id] = target
        persistWristState()
    }

    private func updateTarget(_ exercise: inout BojiWatchExerciseItem) {
        guard let setID = exercise.nextSetID,
              let target = exercise.setTargets?.first(where: { $0.id == setID }) else { return }
        let isWarmup = target.kind == "warmup"
        let carry = !isWarmup ? userAdjustedCarry[exercise.id] : nil
        // P1-01：只有当下一正式组的原计划目标与用户调整前的基准一致（或原计划重量为空 0）时，才沿用用户主动调整值；
        // 金字塔等每组独立计划目标逐组保留，不被上一组实绩覆写。
        let carriedW: Double? = {
            if let carry, let w = carry.weight,
               (target.weight <= 0 || abs(target.weight - carry.baseWeight) < 0.01) {
                return w
            }
            if !isWarmup, target.weight <= 0, let fallback = lastExerciseWeight[exercise.id], fallback > 0 {
                return fallback
            }
            return nil
        }()
        let carriedR: Int? = {
            guard target.durationSeconds == nil, !target.isSplit,
                  let carry, let r = carry.reps,
                  target.reps == carry.baseReps,
                  (target.weight <= 0 || abs(target.weight - carry.baseWeight) < 0.01) else { return nil }
            return r
        }()
        exercise.targetWeight = crownOverrides[setID]?.weight ?? carriedW ?? target.weight
        exercise.targetReps = crownOverrides[setID]?.reps ?? carriedR ?? target.reps
        exercise.durationSeconds = target.durationSeconds
    }

    private func refreshEditingTarget() {
        let target = nextTarget
        if sides?.id != target?.id {
            sides = target?.isSplit == true ? target : nil
            editingRightSide = target?.leftCompleted == true && target?.rightCompleted != true
        }
    }

    /// 表冠调整按「这个动作接下来要做的组」记下；该组做完或计划里不再有它时自动作废。
    private func rememberCrown(for exercise: BojiWatchExerciseItem, weight: Double?, reps: Int?) {
        guard let setID = nextUnconsumedSetID(for: exercise) ?? exercise.nextSetID else { return }
        var entry = crownOverrides[setID] ?? (nil, nil)
        if let weight { entry.weight = weight }
        if let reps { entry.reps = reps }
        crownOverrides[setID] = entry
    }

    /// 计划同步后把表冠调过的值放回去（原来手机每同步一次，手表上调的重量次数就被冲掉）。
    private func reapplyCrownOverrides(to payload: inout BojiWatchPlanPayload) {
        let live = Set(payload.exercises.flatMap { $0.remainingSetIDs ?? ($0.nextSetID.map { [$0] } ?? []) })
        crownOverrides = crownOverrides.filter { live.contains($0.key) }
        for index in payload.exercises.indices {
            let ex = payload.exercises[index]
            if ex.setTargets != nil {
                updateTarget(&payload.exercises[index])
                continue
            }
            if let setID = nextUnconsumedSetID(for: ex) ?? ex.nextSetID,
               let entry = crownOverrides[setID] {
                if let weight = entry.weight { payload.exercises[index].targetWeight = weight }
                if let reps = entry.reps { payload.exercises[index].targetReps = reps }
            } else if payload.exercises[index].targetWeight <= 0,
                      let carried = lastExerciseWeight[ex.id], carried > 0 {
                payload.exercises[index].targetWeight = carried
            }
        }
    }

    /// 取这个动作下一个还没被腕上消费的组。连续两组不会拿到同一个 setID。
    private func nextUnconsumedSetID(for exercise: BojiWatchExerciseItem) -> UUID? {
        let remaining = exercise.remainingSetIDs ?? (exercise.nextSetID.map { [$0] } ?? [])
        return remaining.first { !locallyConsumedSetIDs.contains($0) }
    }

    private func advanceLocalSetProgress(exerciseID: UUID, consumedSetID: UUID, confirmedWeight: Double, confirmedReps: Int = 0) {
        guard var currentPlan = plan, let idx = currentPlan.exercises.firstIndex(where: { $0.id == exerciseID }) else { return }
        var item = currentPlan.exercises[idx]
        let consumedTarget = item.setTargets?.first(where: { $0.id == consumedSetID })
        let consumedKind = consumedTarget?.kind
        let crown = crownOverrides.removeValue(forKey: consumedSetID)
        let baseWeight = consumedTarget?.weight ?? item.targetWeight
        let baseReps = consumedTarget?.reps ?? item.targetReps
        let effectiveWeight = crown?.weight ?? (confirmedWeight > 0 ? confirmedWeight : item.targetWeight)
        let effectiveReps = crown?.reps ?? (confirmedReps > 0 ? confirmedReps : item.targetReps)
        if consumedKind != "warmup" {
            if effectiveWeight > 0 {
                lastExerciseWeight[exerciseID] = effectiveWeight
            }
            let adjustedWeight: Double? = {
                if let w = crown?.weight, w > 0 { return w }
                if abs(effectiveWeight - baseWeight) >= 0.01, effectiveWeight > 0 { return effectiveWeight }
                return nil
            }()
            let adjustedReps: Int? = {
                guard item.durationSeconds == nil, consumedTarget?.isSplit != true else { return nil }
                if let r = crown?.reps, r > 0 { return r }
                if effectiveReps > 0 && effectiveReps != baseReps { return effectiveReps }
                return nil
            }()
            if adjustedWeight != nil || adjustedReps != nil {
                userAdjustedCarry[exerciseID] = (
                    weight: adjustedWeight,
                    reps: adjustedReps,
                    baseWeight: baseWeight,
                    baseReps: baseReps
                )
            } else {
                // 用户按本组原计划完成时，若本组基准与旧 carry 不一致则清掉旧 carry，避免干扰后续独立目标。
                if let prevCarry = userAdjustedCarry[exerciseID],
                   abs(prevCarry.baseWeight - baseWeight) >= 0.01 || prevCarry.baseReps != baseReps {
                    userAdjustedCarry.removeValue(forKey: exerciseID)
                }
            }
            if item.setTargets == nil {
                if let w = adjustedWeight { item.targetWeight = w }
                if let r = adjustedReps { item.targetReps = r }
            }
        }
        item.completedSets = min(item.targetSets, item.completedSets + 1)
        if var remaining = item.remainingSetIDs {
            remaining.removeAll { $0 == consumedSetID }
            item.remainingSetIDs = remaining
            item.nextSetID = remaining.first
        } else {
            item.nextSetID = nil
        }
        item.nextSetIndex = min(item.targetSets, item.completedSets + 1)
        updateTarget(&item)
        currentPlan.exercises[idx] = item
        plan = currentPlan
        if item.completedSets >= item.targetSets {
            if manualSelection?.id == exerciseID { manualSelection = nil }
            let total = currentPlan.exercises.count
            if total > 1 {
                let nextOrder = Array((idx + 1)..<total) + Array(0..<idx)
                if let nextIdx = nextOrder.first(where: { currentPlan.exercises[$0].completedSets < currentPlan.exercises[$0].targetSets }) {
                    selectedIndex = nextIdx
                    rebuildDetector()
                    switchSegmentIfNeeded()
                }
            }
        }
        refreshEditingTarget()
    }

    private func ensureWatchSessionForActiveSet() {
        pendingAbandonTask?.cancel()
        pendingAbandonTask = nil
        guard wristWorkout == nil else { return }
        guard !planFinished, !planIsStale, !isSessionActive, !isSessionPaused, !isStartingSession else { return }
        let currentKey = plan?.sessionKey ?? plan?.dateKey
        if let endedKey = watchEndedSessionKey, endedKey == currentKey { return }
        let sessionDead = workoutSession == nil
            || workoutSession?.state == .ended
            || workoutSession?.state == .stopped
        guard sessionDead else { return }
        if workoutSession != nil {
            workoutSession = nil
            workoutBuilder = nil
            currentSegmentKey = nil
        }
        lastAutoStartAttemptAt = Date()
        startWatchSession()
    }

    func triggerManualSetCompletion() {
        guard !isFinalizing else { return }
        // 下面每一种「做不了」都告诉用户原因，不再悄悄 return。
        guard !isSessionPaused else {
            showWristNotice("训练已暂停，先继续训练再记组")
            return
        }
        guard let ex = currentExercise, let setID = nextUnconsumedSetID(for: ex) else {
            showWristNotice("当前没有可以完成的组")
            return
        }
        guard !needsWeightEntry else {
            showWristNotice(ex.allowsZeroWeight ? "请先调整重量，或点「\(ex.zeroWeightActionTitle)」" : "请先转表冠填重量")
            return
        }

        var sideResult = sides.flatMap { $0.id == setID ? $0 : nil }
        if var target = sideResult, target.id == setID, target.isSplit {
            if editingRightSide { target.rightCompleted = true }
            else { target.leftCompleted = true }
            if target.leftCompleted != true || target.rightCompleted != true {
                editingRightSide = target.rightCompleted != true
                // 单侧动作两边一般同重：这一侧填过的重量自动带给还没填的另一侧，不用再填一遍（之后仍可单独调）。
                if editingRightSide, target.rightWeight == nil, let left = target.leftWeight {
                    target.rightWeight = left
                } else if !editingRightSide, target.leftWeight == nil, let right = target.rightWeight {
                    target.leftWeight = right
                }
                updateSides(target)
                WKInterfaceDevice.current().play(.click)
                return
            }
            sideResult = target
        }
        var duration: Int?
        if ex.durationSeconds != nil || ex.isCardio {
            guard let started = timedSetStartedAt else {
                timedSetStartedAt = Date()
                timedSetDistanceKM = ex.isCardio ? distanceKM : nil
                persistWristState()
                return
            }
            duration = max(1, min(21_600, Int(Date().timeIntervalSince(started).rounded())))
        }
        ensureWatchSessionForActiveSet()
        let isLastSet = plan?.exercises.allSatisfy { item in
            item.completedSets + (item.id == ex.id ? 1 : 0) >= item.targetSets
        } == true
        let restSec = isLastSet ? 0 : ex.restSeconds
        let restDeadline = restSec > 0 ? Date().addingTimeInterval(TimeInterval(restSec)) : nil
        let now = Date()
        // v17 P2-02：统一 restSecondsActual 口径为「上一组完成 → 本组完成」总间隔秒数（含本组做组时间），
        // 仅以上一组真实完成时间（lastSetFinishedAtByExercise / lastSetCompletedAt）为起点，不混用 +30s 或暂停休息的 localRestStartedAt。
        let previousSetFinishedAt = max(
            lastSetFinishedAtByExercise[ex.id] ?? .distantPast,
            lastSetCompletedAt ?? .distantPast
        )
        let interSetInterval: Int? = {
            guard previousSetFinishedAt > .distantPast else { return nil }
            let elapsed = Int(now.timeIntervalSince(previousSetFinishedAt).rounded())
            return (10...3600).contains(elapsed) ? elapsed : nil
        }()
        let event = BojiWatchSetEvent(
            kind: .confirmedSet, dateKey: plan?.dateKey ?? "", exerciseID: ex.id, setID: setID,
            reps: duration == nil ? (sideResult.map { max($0.leftReps ?? 0, $0.rightReps ?? 0) } ?? ex.targetReps) : 0,
            weight: sideResult.map { max($0.leftWeight ?? 0, $0.rightWeight ?? 0) } ?? ex.targetWeight,
            durationSeconds: duration, confidence: 1, detectedFamily: ex.motionFamily,
            restSecondsActual: interSetInterval,
            activeSeconds: duration.map(Double.init),
            restEndsAt: restDeadline, restTotalSeconds: restSec,
            workoutSessionID: activeLiveSessionID, actualTarget: sideResult,
            distanceKM: ex.isCardio ? max(0, distanceKM - (timedSetDistanceKM ?? 0)) : nil,
            ownerID: plan?.ownerID,
            workoutStartedAt: wristWorkout?.startedAt
        )
        let manualRolling = (!ex.isCardio && duration == nil) ? (detector?.snapshotRollingWindow(seconds: 35.0) ?? []) : []
        if registerCompletedSet(event, samples: detector?.snapshotRecentWindow() ?? []),
           !manualRolling.isEmpty,
           (plan?.flywheelUploadEnabled == true || WatchQ2ProCollector.shared.isActive),
           let cls = BojiQ2Taxonomy.canonicalClass(forExerciseName: ex.name, bodyPart: ex.muscle, isCardio: ex.isCardio) {
            let dur = max(1.0, (manualRolling.last?.t ?? 0) - (manualRolling.first?.t ?? 0))
            let rec = WatchQ2ProCollector.shared.buildCaptureRecord(
                samples: manualRolling,
                collectorSource: .userManualFnRecovery,
                canonicalClass: cls.rawValue,
                libraryID: ex.libraryID,
                exerciseName: ex.name,
                equipment: BojiExerciseEquipmentKind.infer(exerciseName: ex.name, isBodyweight: ex.isBodyweight == true).rawValue,
                weightKg: event.weight > 0 ? event.weight : nil,
                trueReps: max(1, event.reps),
                predictedClass: nil,
                predictedReps: nil,
                repConfidence: nil,
                durationSec: dur,
                avgHR: heartRateBPM > 0 ? heartRateBPM : nil,
                peakHR: peakHeartRateDuringSet > 0 ? peakHeartRateDuringSet : nil
            )
            WatchQ2ProCollector.shared.enqueueCaptureRecord(rec)
        }
    }

    /// Keep a durable group receipt before advancing the UI or starting the rest timer.
    @discardableResult
    private func registerCompletedSet(_ event: BojiWatchSetEvent, samples: [BojiSenseMotionSample]) -> Bool {
        var checkpoint = wrist
        if var draft = wristWorkout {
            guard !draft.completed.contains(where: { $0.setID == event.setID }) else { return false }
            draft.completed.append(event)
            checkpoint.draft = draft
        } else {
            checkpoint.remoteSets.removeAll { $0.setID == event.setID }
            checkpoint.remoteSets.append(event)
        }
        checkpoint.partialSides.removeValue(forKey: event.setID)
        checkpoint.timedSetStart = nil
        checkpoint.timedSetDistanceKM = nil
        if wristWorkout != nil {
            checkpoint.restDeadline = event.restEndsAt
            checkpoint.restPausedRemaining = nil
            checkpoint.restTotal = event.restTotalSeconds ?? 0
        }
        guard writeWristState(checkpoint) else {
            sessionErrorMessage = "本组尚未保存，请释放手表存储空间后重试。"
            return false
        }
        wrist = checkpoint
        wristWorkout = checkpoint.draft
        timedSetStartedAt = nil
        timedSetDistanceKM = nil
        lastSetFinishedAtByExercise[event.exerciseID] = event.createdAt
        lastSetCompletedAt = event.createdAt
        locallyConsumedSetIDs.insert(event.setID)
        advanceLocalSetProgress(exerciseID: event.exerciseID, consumedSetID: event.setID, confirmedWeight: event.weight, confirmedReps: event.reps)
        if shouldSyncLiveEventsToPhone { sendEventToPhone(event, imuSamples: samples) }
        if isSessionActive && !isSessionPaused && segmentCardioExercise == nil { rebuildDetector() }
        if let deadline = event.restEndsAt {
            startRestCountdown(deadline: deadline, totalSeconds: event.restTotalSeconds ?? 0, syncToPhone: false)
        }
        persistWristState()
        WKInterfaceDevice.current().play(.success)
        return true
    }

    func dismissSessionError() { sessionErrorMessage = nil }

    func confirmPendingSet() {
        guard let item = pendingConfirm else { return }
        // 不填重量不能保存：识别出来的这一组还没重量时先让用户填，确认卡保留。
        guard !weightNeedsEntry(item.weight, exercise: item.exercise) else {
            showWristNotice("这一组还没填重量，填好再确认")
            return
        }
        ensureWatchSessionForActiveSet()
        let setID = item.setID
        let isLastSet = plan?.exercises.allSatisfy { exercise in
            exercise.completedSets + (exercise.id == item.exercise.id ? 1 : 0) >= exercise.targetSets
        } == true
        let restSec = isLastSet ? 0 : item.exercise.restSeconds
        let restDeadline = restSec > 0 ? Date().addingTimeInterval(TimeInterval(restSec)) : nil
        // v17 P2-02：优先使用识别瞬间锁定的组间总间隔，避免用户延迟点确认时把等待时间计入休息。
        let interSetInterval: Int? = {
            if let frozen = item.interSetIntervalSeconds, (10...3600).contains(frozen) { return frozen }
            let prevEnd = max(lastSetFinishedAtByExercise[item.exercise.id] ?? .distantPast, lastSetCompletedAt ?? .distantPast)
            guard prevEnd > .distantPast else { return nil }
            let elapsed = Int(Date().timeIntervalSince(prevEnd).rounded())
            return (10...3600).contains(elapsed) ? elapsed : nil
        }()
        let chosenClass = item.selectedCanonicalClass
            ?? item.predictedCanonicalClass
            ?? BojiQ2Taxonomy.canonicalClass(forExerciseName: item.exercise.name, bodyPart: item.exercise.muscle, isCardio: item.exercise.isCardio)
        let event = BojiWatchSetEvent(
            kind: item.reps == item.proposedReps ? .confirmedSet : .adjustedSet,
            dateKey: plan?.dateKey ?? "",
            exerciseID: item.exercise.id,
            setID: setID,
            reps: item.reps,
            weight: item.weight,
            durationSeconds: item.exercise.durationSeconds,
            confidence: item.confidence,
            detectedFamily: item.family,
            detectedReps: item.detectedReps,
            repConfidence: item.repConfidence,
            tempoSecondsPerRep: item.tempoSecondsPerRep,
            restSecondsActual: interSetInterval,
            proposedReps: item.proposedReps,
            senseTier: item.tier,
            activeSeconds: item.activeSeconds,
            restEndsAt: restDeadline,
            restTotalSeconds: restSec,
            workoutSessionID: activeLiveSessionID,
            ownerID: plan?.ownerID,
            workoutStartedAt: wristWorkout?.startedAt,
            velocityLossRatio: item.velocityLossRatio,
            isNearFailure: item.isNearFailure ? true : nil,
            repConsistencyScore: item.repConsistencyScore,
            modelTag: BojiQ2CoreModelRunner.shared.isQ2NeuralActive ? "BOJI Q2.0" : BojiQ1ModelIdentity.shortTitle,
            usedPersonalTemplate: item.usedPersonalTemplate ? true : nil,
            freeformExerciseName: item.isFreeform ? item.exercise.name : nil,
            freeformCanonicalClass: item.isFreeform ? chosenClass?.rawValue : nil
        )
        guard registerCompletedSet(event, samples: item.imuWindow) else { return }
        if let chosenClass {
            q2SessionPrior.recordConfirmed(canonicalClass: chosenClass, exerciseName: item.exercise.name)
            if let emb = item.predictionEmbedding, !emb.isEmpty {
                BojiQ2PrototypeMemory.shared.update(canonicalClass: chosenClass, exerciseName: item.exercise.name, vector: emb)
            }
        }
        // BOJI Q2.0 无损 50Hz 飞轮样本回流（用户已授权开启「帮助改进手表识别」时执行）
        if (plan?.flywheelUploadEnabled == true || WatchQ2ProCollector.shared.isActive),
           let cls = chosenClass, !item.losslessWindow.isEmpty {
            let switchedExercise = item.isFreeform && item.predictedCanonicalClass != nil && item.predictedCanonicalClass != chosenClass
            let src: BojiQ2CaptureRecord.CollectorSource = switchedExercise
                ? .userCorrectedExercise
                : (item.reps != item.proposedReps ? .userCorrectedReps : .userConfirmed)
            let dur = max(1.0, (item.losslessWindow.last?.t ?? 0) - (item.losslessWindow.first?.t ?? 0))
            let rec = WatchQ2ProCollector.shared.buildCaptureRecord(
                samples: item.losslessWindow,
                collectorSource: src,
                canonicalClass: cls.rawValue,
                libraryID: item.exercise.libraryID,
                exerciseName: item.exercise.name,
                equipment: BojiExerciseEquipmentKind.infer(exerciseName: item.exercise.name, isBodyweight: item.exercise.isBodyweight == true).rawValue,
                weightKg: item.weight > 0 ? item.weight : nil,
                trueReps: max(1, item.reps),
                predictedClass: item.predictedCanonicalClass?.rawValue,
                predictedReps: item.detectedReps,
                repConfidence: item.repConfidence,
                durationSec: dur,
                avgHR: heartRateBPM > 0 ? heartRateBPM : nil,
                peakHR: peakHeartRateDuringSet > 0 ? peakHeartRateDuringSet : nil
            )
            WatchQ2ProCollector.shared.enqueueCaptureRecord(rec)
        }
        // BOJI Q1.0 端侧闭环学习：确认或微调次数后立即更新本动作个人发力指纹，下一组即刻生效。
        let exKey = BojiSenseExerciseKey.make(libraryID: item.exercise.libraryID, name: item.exercise.name)
        let prevTemplate = resolvedQ1Template(for: item.exercise)
        if let learned = BojiQ1PersonalTemplateExtractor.extract(
            from: item.imuWindow,
            confirmedReps: item.reps,
            detectedReps: item.detectedReps,
            exerciseKey: exKey,
            exerciseName: item.exercise.name,
            existing: prevTemplate
        ) {
            BojiQ1PersonalTemplateStore.shared.upsert(learned)
            // 立即热刷新内存中的检测器，确保 0 秒休息、跳过休息或提前开练下一组时第 2 组即刻应用刚学到的个人指纹。
            rebuildDetector()
            if item.reps != item.proposedReps {
                showWristNotice("\(BojiQ1ModelIdentity.shortTitle) 已记住你的节奏，下组更准")
            } else if prevTemplate?.familiarity != .locked && learned.familiarity == .locked {
                showWristNotice("\(BojiQ1ModelIdentity.shortTitle) 已锁定本动作专属指纹")
            }
        }
        pendingConfirm = nil
        queuedConfirmationCount = pendingQueue.count
        showNextPendingIfAny()
    }

    func rejectPendingSet() {
        guard let item = pendingConfirm else { return }
        let setID = item.setID
        pendingConfirm = nil
        locallyConsumedSetIDs.remove(setID)
        let event = BojiWatchSetEvent(
            kind: .rejectedSet,
            dateKey: plan?.dateKey ?? "",
            exerciseID: item.exercise.id,
            setID: setID,
            reps: item.reps,
            weight: item.weight,
            durationSeconds: nil,
            confidence: 0,
            detectedFamily: .nonExerciseRest,
            detectedReps: item.detectedReps,
            repConfidence: item.repConfidence,
            tempoSecondsPerRep: item.tempoSecondsPerRep,
            proposedReps: item.proposedReps,
            senseTier: item.tier,
            activeSeconds: item.activeSeconds
        )
        sendEventToPhone(event, imuSamples: item.imuWindow)
        // BOJI Q2.0：用户点「忽略/不是一组」→ 立刻打标为最珍贵的真实误报负样本（Hard Negative）回流训练集
        if (plan?.flywheelUploadEnabled == true || WatchQ2ProCollector.shared.isActive), !item.losslessWindow.isEmpty {
            let negCls: BojiQ2CanonicalClass = WatchHardwareActivityGuard.shared.isWalkingBlocked ? .negWalking : .negRandomFidget
            let dur = max(1.0, (item.losslessWindow.last?.t ?? 0) - (item.losslessWindow.first?.t ?? 0))
            let rec = WatchQ2ProCollector.shared.buildCaptureRecord(
                samples: item.losslessWindow,
                collectorSource: .userRejectedFP,
                canonicalClass: negCls.rawValue,
                libraryID: nil,
                exerciseName: "误报拦截(\(item.exercise.name))",
                equipment: nil,
                weightKg: nil,
                trueReps: 0,
                predictedClass: item.predictedCanonicalClass?.rawValue,
                predictedReps: item.detectedReps,
                repConfidence: item.repConfidence,
                durationSec: dur,
                avgHR: heartRateBPM > 0 ? heartRateBPM : nil,
                peakHR: peakHeartRateDuringSet > 0 ? peakHeartRateDuringSet : nil
            )
            WatchQ2ProCollector.shared.enqueueCaptureRecord(rec)
        }
        WKInterfaceDevice.current().play(.failure)
        queuedConfirmationCount = pendingQueue.count
        showNextPendingIfAny()
    }

    /// BOJI Q2.0：在空白模板确认卡上从 Top-3 或全量 28 类动作中一键切换正确动作。
    func selectPendingFreeformCandidate(_ candidate: BojiQ2Candidate) {
        guard var item = pendingConfirm else { return }
        var ex = item.exercise
        ex.name = candidate.exerciseName
        ex.muscle = candidate.canonicalClass.muscleGroup
        ex.motionFamily = candidate.canonicalClass.motionFamily
        ex.isBodyweight = candidate.canonicalClass.isBodyweightDefault
        item.exercise = ex
        item.selectedCanonicalClass = candidate.canonicalClass
        item.family = candidate.canonicalClass.motionFamily
        pendingConfirm = item
        WKInterfaceDevice.current().play(.click)
    }

    /// BOJI Q2.0：开启空白模板自由开练模式（无需提前选动作，直接做组由手表自动识别动作和次数）。
    func startFreeformWorkout() {
        isFreeformMode = true
        q2SessionPrior.reset()
        watchEndedSessionKey = nil
        planFinished = false
        statusMessage = "自由开练：直接做组，自动识别动作"
        startWatchSession()
        rebuildDetector()
        start50HzIMU()
    }

    func adjustPendingReps(delta: Int) {
        guard var item = pendingConfirm else { return }
        item.reps = max(1, item.reps + delta)
        pendingConfirm = item
        WKInterfaceDevice.current().play(.click)
    }

    /// 待确认的那一组是不是还没填重量。
    var pendingNeedsWeightEntry: Bool {
        guard let item = pendingConfirm else { return false }
        return weightNeedsEntry(item.weight, exercise: item.exercise)
    }

    /// 在确认卡上转表冠 / 点加减调这一组的重量。步长和当前组页完全一致：kg 先 1 后 2.5，lbs 先 2.5 后 5，
    /// lbs 的落点直接算成 kg 存下来（不经过 0.1kg 取整，否则会显示成 2.4 / 4.9 磅）。
    func adjustPendingWeight(steps: Int) {
        guard var item = pendingConfirm, steps != 0, item.exercise.isBodyweight != true else { return }
        let exercise = item.exercise
        let direction = steps > 0 ? 1.0 : -1.0
        var weight = item.weight
        for _ in 0..<abs(steps) {
            if exercise.isLbsUnit {
                let currentLbs = exercise.displayWeight(fromKilograms: weight)
                let stepLbs = (direction > 0 ? currentLbs < 20 : currentLbs <= 20) ? 2.5 : 5.0
                let nextLbs = max(0, min(1100, ((currentLbs + direction * stepLbs) * 2).rounded() / 2))
                weight = exercise.kilograms(fromDisplayWeight: nextLbs)
            } else {
                let step = (direction > 0 ? weight < 10 : weight <= 10) ? 1.0 : 2.5
                weight = adjustedWeight(weight, delta: direction * step)
            }
        }
        let previousWeight = item.weight
        item.weight = weight
        if previousWeight > 0 && weight <= 0 {
            zeroWeightConfirmed.insert(item.exercise.id)
        }
        pendingConfirm = item
        WKInterfaceDevice.current().play(.click)
    }

    /// 在确认卡上确认这一组的重量就是 0（自重 / 无额外负重）。
    func confirmPendingWeightEntry() {
        guard let item = pendingConfirm else { return }
        if item.weight <= 0 { zeroWeightConfirmed.insert(item.exercise.id) }
        // 重新赋值一次让界面刷新「还需不需要填重量」。
        pendingConfirm = item
        WKInterfaceDevice.current().play(.click)
    }

    func skipRest() {
        // BUILD216 #2：跳过前先记录被跳过的截止时刻与当前时间戳，防复活守卫立刻生效，
        // 拦截手机端仍在途的旧 restState / plan 快照，杜绝「闪一下又回到组间休息页」。
        let skippedDeadline = restEndsAt
        let now = Date()
        if let skippedDeadline {
            lastCompletedRestDeadline = skippedDeadline
        }
        lastRestCompletedAt = now
        localRestSkippedAt = now
        lastAppliedRestUpdatedAt = max(lastAppliedRestUpdatedAt, now)
        cancelRestCountdown()
        persistWristState()
        rebuildDetector()
        start50HzIMU()
        WKInterfaceDevice.current().play(.click)
        let event = BojiWatchSetEvent(
            kind: .skippedRest,
            dateKey: plan?.dateKey ?? "",
            exerciseID: currentExercise?.id ?? UUID(),
            setID: currentExercise?.nextSetID ?? UUID(),
            reps: 0,
            weight: 0,
            durationSeconds: nil,
            confidence: 1,
            detectedFamily: currentExercise?.motionFamily ?? .nonExerciseRest,
            workoutSessionID: plan?.workoutSessionID,
            ownerID: plan?.ownerID
        )
        sendEventToPhone(event, imuSamples: [])
    }

    /// v17 P1-02：独立暂停/继续组间休息倒计时（不影响整场训练计时与心率），持久化到本地草稿并双向同步至 iPhone 与灵动岛。
    func toggleRestPause() {
        if isRestPaused {
            let resumeSec = max(1, restPausedRemainingSeconds)
            isRestPaused = false
            restPausedRemainingSeconds = 0
            let deadline = Date().addingTimeInterval(TimeInterval(resumeSec))
            WKInterfaceDevice.current().play(.start)
            startRestCountdown(deadline: deadline, totalSeconds: max(restTotalSeconds, resumeSec), syncToPhone: true, resetAlertFlags: false)
            persistWristState()
        } else if restRemainingSeconds > 0 {
            let remaining = restEndsAt.map { max(1, Int($0.timeIntervalSinceNow.rounded(.up))) } ?? restRemainingSeconds
            restTimerTask?.cancel()
            restTimerTask = nil
            watchRestAlertTask?.cancel()
            watchRestAlertTask = nil
            motionManager.stopDeviceMotionUpdates()
            restEndsAt = nil
            restPausedRemainingSeconds = remaining
            restRemainingSeconds = remaining
            restTotalSeconds = max(restTotalSeconds, remaining)
            isRestPaused = true
            let now = Date()
            localRestStartedAt = now
            lastAppliedRestUpdatedAt = max(lastAppliedRestUpdatedAt, now)
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: watchRestNotificationIDs)
            persistWristState()
            sendRestPausedEventToPhone(remainingSeconds: remaining, totalSeconds: restTotalSeconds)
            WKInterfaceDevice.current().play(.click)
        }
    }

    private func sendRestPausedEventToPhone(remainingSeconds: Int, totalSeconds: Int) {
        let event = BojiWatchSetEvent(
            kind: .restUpdated,
            dateKey: plan?.dateKey ?? Self.todayKey(),
            exerciseID: currentExercise?.id ?? UUID(),
            setID: currentExercise?.nextSetID ?? UUID(),
            reps: 0,
            weight: 0,
            durationSeconds: nil,
            confidence: 1,
            detectedFamily: currentExercise?.motionFamily ?? .nonExerciseRest,
            restEndsAt: nil,
            restTotalSeconds: max(totalSeconds, remainingSeconds),
            workoutSessionID: plan?.workoutSessionID,
            ownerID: plan?.ownerID,
            restPausedRemainingSeconds: remainingSeconds
        )
        sendEventToPhone(event, imuSamples: [])
    }

    /// v13 #2：手表端快捷延长时间（如 +30s），实时同步给手机与灵动岛（含休息暂停态持久化与同步）。
    func extendRest(by deltaSeconds: Int) {
        if isRestPaused {
            let nextRemaining = max(1, min(3600, restPausedRemainingSeconds + deltaSeconds))
            restPausedRemainingSeconds = nextRemaining
            restRemainingSeconds = nextRemaining
            restTotalSeconds = max(restTotalSeconds + deltaSeconds, nextRemaining)
            let now = Date()
            localRestStartedAt = now
            lastAppliedRestUpdatedAt = max(lastAppliedRestUpdatedAt, now)
            persistWristState()
            sendRestPausedEventToPhone(remainingSeconds: nextRemaining, totalSeconds: restTotalSeconds)
            WKInterfaceDevice.current().play(.directionUp)
            return
        }
        let base = (restEndsAt.map { max(Date(), $0) }) ?? Date()
        let nextDeadline = min(base.addingTimeInterval(TimeInterval(deltaSeconds)), Date().addingTimeInterval(3600))
        let nextTotal = max(restTotalSeconds + deltaSeconds, Int(nextDeadline.timeIntervalSinceNow.rounded(.up)))
        WKInterfaceDevice.current().play(.directionUp)
        startRestCountdown(deadline: nextDeadline, totalSeconds: nextTotal, syncToPhone: true, resetAlertFlags: false)
        persistWristState()
    }

    // MARK: - Try out

    func handleTryOutMessage(_ message: BojiWatchTryOutMessage) {
        switch message.stage {
        case .request:
            beginTryOut(message)
        case .cancelled:
            endTryOut(sendCancel: false)
        default:
            break
        }
    }

    private func beginTryOut(_ message: BojiWatchTryOutMessage) {
        tryOutTask?.cancel()
        tryOutMessageID = message.id
        tryOutTargetReps = message.targetReps
        tryOutFamily = message.family
        tryOutExerciseName = message.exerciseName
        tryOutLiveReps = 0
        tryOutSamples = []
        tryOutPhase = .countdown(3)
        tryOutStartedAt = Date()
        lastTryOutEmitAt = .distantPast

        tryOutTask = Task { @MainActor [weak self] in
            guard let self else { return }
            for value in [3, 2, 1] {
                self.tryOutPhase = .countdown(value)
                self.emitTryOut(
                    BojiWatchTryOutMessage(
                        id: message.id,
                        stage: .countdown,
                        exerciseName: message.exerciseName,
                        family: message.family,
                        targetReps: message.targetReps,
                        countdownValue: value
                    )
                )
                WKInterfaceDevice.current().play(.click)
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
            }
            WKInterfaceDevice.current().play(.start)
            self.tryOutPhase = .active
            // 倒计时结束后立即通知 iPhone 切换至实时计次舞台，避免满 2 次锁定期间停留在「1」倒计时页
            self.emitTryOut(
                BojiWatchTryOutMessage(
                    id: message.id,
                    stage: .active,
                    exerciseName: message.exerciseName,
                    family: message.family,
                    targetReps: message.targetReps,
                    detectedReps: 0
                )
            )
            self.startTryOutMotion(family: message.family)

            // 60s 超时或达到目标+3
            let deadline = Date().addingTimeInterval(60)
            while !Task.isCancelled, Date() < deadline, self.tryOutPhase == .active {
                try? await Task.sleep(for: .milliseconds(400))
                if self.tryOutLiveReps >= message.targetReps + 3 {
                    self.finishTryOut(success: true)
                    return
                }
            }
            if self.tryOutPhase == .active {
                if self.tryOutLiveReps >= 2 {
                    self.finishTryOut(success: true)
                } else {
                    self.finishTryOut(success: false, reason: "motion_not_detected")
                }
            }
        }
    }

    private nonisolated static func makeQ1Sample(from motion: CMDeviceMotion, isRightWrist: Bool, crownOnLeft: Bool = false) -> BojiSenseMotionSample {
        let norm = BojiQ2AnatomicalNormalizer.normalize(
            ux: motion.userAcceleration.x,
            uy: motion.userAcceleration.y,
            uz: motion.userAcceleration.z,
            gx: motion.rotationRate.x,
            gy: motion.rotationRate.y,
            gz: motion.rotationRate.z,
            gravX: motion.gravity.x,
            gravY: motion.gravity.y,
            gravZ: motion.gravity.z,
            isRightWrist: isRightWrist,
            crownOnLeft: crownOnLeft
        )
        let q = motion.attitude.quaternion
        let w = BojiQ1MotionTransform.rotateToWorld(
            ux: motion.userAcceleration.x,
            uy: motion.userAcceleration.y,
            uz: motion.userAcceleration.z,
            qx: q.x, qy: q.y, qz: q.z, qw: q.w
        )
        return BojiSenseMotionSample(
            t: motion.timestamp,
            ax: norm.u.0 + norm.g.0,
            ay: norm.u.1 + norm.g.1,
            az: norm.u.2 + norm.g.2,
            gx: norm.r.0,
            gy: norm.r.1,
            gz: norm.r.2,
            ux: norm.u.0,
            uy: norm.u.1,
            uz: norm.u.2,
            gvx: norm.g.0, gvy: norm.g.1, gvz: norm.g.2,
            wx: w.wx, wy: w.wy, wz: w.wz
        )
    }

    private func resolvedQ1Template(for exercise: BojiWatchExerciseItem?) -> BojiQ1PersonalTemplate? {
        guard let exercise else { return nil }
        let local = BojiQ1PersonalTemplateStore.shared.template(libraryID: exercise.libraryID, exerciseName: exercise.name)
        let synced = exercise.q1Template
        switch (local, synced) {
        case let (l?, s?): return l.updatedAt >= s.updatedAt ? l : s
        case let (l?, nil): return l
        case let (nil, s?): return s
        case (nil, nil): return nil
        }
    }

    private func startTryOutMotion(family: BojiMotionFamily) {
        let tpl = BojiQ1PersonalTemplateStore.shared.template(libraryID: nil, exerciseName: tryOutExerciseName)
        let tryOutCtx = BojiExerciseKinematicContext.infer(
            exerciseName: tryOutExerciseName,
            muscle: "",
            targetWeightKg: 0,
            targetReps: tryOutTargetReps,
            expectedFamily: family
        )
        tryOutDetector = WatchSetMotionDetector(
            expectedFamily: family,
            sampleRateHz: 50,
            minActiveSeconds: 3,
            stopStillnessSeconds: 2.0,
            genericFallbackEnabled: true,
            classifier: classifier,
            segmenter: segmenter,
            personalTemplate: tpl,
            kinematicContext: tryOutCtx
        )
        ensureTryOutWorkoutSession()
        guard motionManager.isDeviceMotionAvailable else {
            finishTryOut(success: false, reason: "permission")
            return
        }
        let isRightWrist = WKInterfaceDevice.current().wristLocation == .right
        motionManager.deviceMotionUpdateInterval = 1.0 / 50.0
        motionManager.startDeviceMotionUpdates(to: motionQueue) { [weak self] motion, _ in
            guard let self, let motion else { return }
            let sample = Self.makeQ1Sample(from: motion, isRightWrist: isRightWrist)
            self.imuLock.lock()
            self.tryOutSamples.append(sample)
            if self.tryOutSamples.count > 2000 {
                self.tryOutSamples.removeFirst(self.tryOutSamples.count - 2000)
            }
            let output = self.tryOutDetector?.ingest(sample)
            let reps = output?.detectedReps
            let completed = output?.phase == .setCompleted
            let shouldEstimate = self.tryOutSamples.count % 25 == 0
            let liveCount: Int = {
                if let reps, reps >= 2 { return reps }
                if let detLive = output?.liveDetectedReps, detLive >= 2 { return detLive }
                guard shouldEstimate, self.tryOutSamples.count >= 100 else { return -1 }
                let liveRes = BojiRepCounter(personalTemplate: tpl, kinematicContext: tryOutCtx)
                    .countReps(samples: self.tryOutSamples, sampleRateHz: 50, anchorEnd: false)
                return (liveRes.reps >= 2 && liveRes.confidence >= 0.48) ? liveRes.reps : -1
            }()
            self.imuLock.unlock()

            Task { @MainActor [weak self] in
                guard let self, self.tryOutPhase == .active, let id = self.tryOutMessageID else { return }
                if liveCount >= 2, liveCount != self.tryOutLiveReps {
                    self.tryOutLiveReps = liveCount
                    let now = Date()
                    if now.timeIntervalSince(self.lastTryOutEmitAt) >= 1.0 {
                        self.lastTryOutEmitAt = now
                        self.emitTryOut(
                            BojiWatchTryOutMessage(
                                id: id,
                                stage: .active,
                                exerciseName: self.tryOutExerciseName,
                                family: family,
                                targetReps: self.tryOutTargetReps,
                                detectedReps: liveCount
                            )
                        )
                    }
                }
                if completed {
                    self.tryOutLiveReps = max(self.tryOutLiveReps, reps ?? self.tryOutLiveReps)
                    self.finishTryOut(success: true)
                }
            }
        }
    }

    private func finishTryOut(success: Bool, reason: String? = nil) {
        guard let id = tryOutMessageID else { return }
        let duration = Int(Date().timeIntervalSince(tryOutStartedAt ?? Date()))
        motionManager.stopDeviceMotionUpdates()
        discardTryOutWorkout()
        imuLock.lock()
        let detectorWindow = tryOutDetector?.snapshotLastCompletedSet(maxSamples: 300) ?? []
        let rawSamples = tryOutSamples
        tryOutDetector = nil
        imuLock.unlock()
        tryOutPhase = .finished

        if success {
            // 使用检测器截出的纯做组时间区间裁剪 50Hz 原始样本，剔除拿器材前的静止与结束后 2 秒停稳尾段
            let evalSamples: [BojiSenseMotionSample] = {
                if let firstT = detectorWindow.first?.t, let lastT = detectorWindow.last?.t, lastT - firstT >= 1.5 {
                    let sliced = rawSamples.filter { $0.t >= firstT && $0.t <= lastT }
                    if sliced.count >= 75 { return sliced }
                }
                return rawSamples
            }()
            let exKey = BojiSenseExerciseKey.make(libraryID: nil, name: tryOutExerciseName)
            let existingTpl = BojiQ1PersonalTemplateStore.shared.template(forKey: exKey)
            let tryOutCtx = BojiExerciseKinematicContext.infer(
                exerciseName: tryOutExerciseName,
                muscle: "",
                targetWeightKg: 0,
                targetReps: tryOutTargetReps,
                expectedFamily: tryOutFamily
            )
            let result = BojiRepCounter(personalTemplate: existingTpl, kinematicContext: tryOutCtx)
                .countReps(samples: evalSamples, sampleRateHz: 50)
            let reps = max(tryOutLiveReps, result.reps)
            let learnedTpl = BojiQ1PersonalTemplateExtractor.extract(
                from: evalSamples,
                confirmedReps: max(1, reps > 0 ? reps : tryOutTargetReps),
                detectedReps: reps > 0 ? reps : nil,
                exerciseKey: exKey,
                exerciseName: tryOutExerciseName,
                existing: existingTpl
            )
            if let learnedTpl {
                BojiQ1PersonalTemplateStore.shared.upsert(learnedTpl)
            }
            emitTryOut(
                BojiWatchTryOutMessage(
                    id: id,
                    stage: .result,
                    exerciseName: tryOutExerciseName,
                    family: tryOutFamily,
                    targetReps: tryOutTargetReps,
                    detectedReps: reps > 0 ? reps : nil,
                    durationSeconds: duration,
                    confidence: result.confidence,
                    learnedTemplate: learnedTpl
                )
            )
            WKInterfaceDevice.current().play(.success)
        } else {
            emitTryOut(
                BojiWatchTryOutMessage(
                    id: id,
                    stage: .failed,
                    exerciseName: tryOutExerciseName,
                    family: tryOutFamily,
                    targetReps: tryOutTargetReps,
                    failureReason: reason ?? "motion_not_detected"
                )
            )
            WKInterfaceDevice.current().play(.failure)
        }
        tryOutTask?.cancel()
        tryOutTask = nil
        tryOutMessageID = nil
        restoreMainIMUIfNeeded()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            self?.tryOutPhase = .idle
        }
    }

    private func endTryOut(sendCancel: Bool) {
        tryOutTask?.cancel()
        motionManager.stopDeviceMotionUpdates()
        discardTryOutWorkout()
        if sendCancel, let id = tryOutMessageID {
            emitTryOut(
                BojiWatchTryOutMessage(
                    id: id,
                    stage: .cancelled,
                    exerciseName: tryOutExerciseName,
                    family: .pushPress,
                    targetReps: tryOutTargetReps
                )
            )
        }
        tryOutPhase = .idle
        tryOutMessageID = nil
        restoreMainIMUIfNeeded()
    }

    private func emitTryOut(_ message: BojiWatchTryOutMessage) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        guard let data = try? JSONEncoder().encode(message) else { return }
        let dict = ["boji_watch_tryout": data]
        if WCSession.default.isReachable {
            WCSession.default.sendMessage(dict, replyHandler: nil, errorHandler: nil)
        } else {
            WCSession.default.transferUserInfo(dict)
        }
    }

    private func ensureTryOutWorkoutSession() {
        guard workoutSession == nil else { return }
        let config = HKWorkoutConfiguration()
        config.activityType = .functionalStrengthTraining
        config.locationType = .indoor
        do {
            let session = try HKWorkoutSession(healthStore: healthStore, configuration: config)
            let builder = session.associatedWorkoutBuilder()
            builder.dataSource = HKLiveWorkoutDataSource(healthStore: healthStore, workoutConfiguration: config)
            session.delegate = self
            builder.delegate = self
            workoutSession = session
            workoutBuilder = builder
            tryOutOwnedSession = session
            let start = Date()
            session.startActivity(with: start)
            builder.beginCollection(withStart: start) { _, _ in }
        } catch {
            statusMessage = "请在手表授予健康运动权限"
        }
    }

    private func discardTryOutWorkout() {
        // 只丢弃「体验一下」自己创建的那个会话；正式训练（哪怕正暂停）一律不碰。
        guard let owned = tryOutOwnedSession, workoutSession === owned else { return }
        workoutSession?.end()
        workoutBuilder?.discardWorkout()
        workoutSession = nil
        workoutBuilder = nil
        tryOutOwnedSession = nil
        isSessionActive = false
        isSessionPaused = false
    }

    // MARK: - HKWorkoutSession + 50Hz IMU

    private func startWatchSession() {
        guard !isStartingSession, !isFinalizing else { return }
        isStartingSession = true
        startingWorkout = true
        let wristID = wristWorkout?.id
        Task { @MainActor in
            defer { self.isStartingSession = false; self.startingWorkout = false }
            var readTypes: Set<HKObjectType> = []
            if let hr = HKObjectType.quantityType(forIdentifier: .heartRate) { readTypes.insert(hr) }
            if let dist = HKObjectType.quantityType(forIdentifier: .distanceWalkingRunning) { readTypes.insert(dist) }
            if let cyc = HKObjectType.quantityType(forIdentifier: .distanceCycling) { readTypes.insert(cyc) }
            if let active = HKObjectType.quantityType(forIdentifier: .activeEnergyBurned) { readTypes.insert(active) }
            // BUILD178i：写入体能训练、活动能量与距离；心率由系统光学传感器采集，只需读取授权，
            // 与手机端 HealthData 权限集合保持一致，避免远程拉起时因额外「写入心率」弹窗阻塞心率读取。
            var shareTypes: Set<HKSampleType> = [HKObjectType.workoutType()]
            for id in [HKQuantityTypeIdentifier.activeEnergyBurned, .distanceWalkingRunning, .distanceCycling] {
                if let type = HKObjectType.quantityType(forIdentifier: id) { shareTypes.insert(type) }
            }
            if (remoteStartConfiguration ?? desiredConfiguration()).activityType == .swimming {
                for id in [HKQuantityTypeIdentifier.distanceSwimming, .swimmingStrokeCount] {
                    if let type = HKObjectType.quantityType(forIdentifier: id) {
                        readTypes.insert(type)
                        shareTypes.insert(type)
                    }
                }
            }
            readTypes.insert(HKObjectType.workoutType())
            if wristWorkout?.run == .outdoor {
                let route = HKSeriesType.workoutRoute()
                shareTypes.insert(route)
                readTypes.insert(route)
            }
            try? await healthStore.requestAuthorization(toShare: shareTypes, read: readTypes)
            guard wristID == wristWorkout?.id, !isFinalizing, !isSessionPaused else { return }

            if let recovered = try? await healthStore.recoverActiveWorkoutSession(),
               recovered.state != .ended, recovered.state != .stopped {
                attachRecovered(recovered)
            } else {
                beginWatchWorkoutPipeline()
            }
            if wristWorkout?.run == .outdoor { startRouteCapture() }
            if wristWorkout == nil, workoutSession != nil, !sessionStartedForBlock,
               let currentPlan = plan, currentPlan.sessionActive == true {
                phoneSessionKeyWhileRecording = currentPlan.sessionKey ?? currentPlan.dateKey
            }
            // 若在等待健康授权期间已收到最新计划（如切换成了有氧），立即对齐体能会话类型。
            switchSegmentIfNeeded()
        }
    }

    /// 一场训练的第一段。
    private func beginWatchWorkoutPipeline() {
        segmentGroupID = UUID()
        segmentIndex = 0
        energyOffsetKcal = 0
        saveSegmentState()
        // 已经有手机计划：按计划里的动作决定力量 / 有氧类型；还没收到计划（刚被手机拉起）：用手机给的类型。
        // BUILD178i：被手机拉起时以手机给的类型为准。原来手表启动时会先读出缓存的旧计划，plan 几乎从来不是空的，
        // 手机传来的「跑步 / 单车」就被忽略、一律记成力量训练。
        let configuration = remoteStartConfiguration ?? desiredConfiguration()
        remoteStartConfiguration = nil
        startSegment(configuration)
    }

    private func makeLiveDataSource(for config: HKWorkoutConfiguration) -> HKLiveWorkoutDataSource {
        let dataSource = HKLiveWorkoutDataSource(healthStore: healthStore, workoutConfiguration: config)
        if let hrType = HKQuantityType.quantityType(forIdentifier: .heartRate) {
            dataSource.enableCollection(for: hrType, predicate: nil)
        }
        return dataSource
    }

    private nonisolated func ingestHeartRateSamples(_ samples: [HKSample]?) {
        guard let latest = (samples as? [HKQuantitySample])?.max(by: { $0.endDate < $1.endDate }) else { return }
        let bpm = Int(latest.quantity.doubleValue(for: HKUnit.count().unitDivided(by: .minute())).rounded())
        guard bpm > 0 else { return }
        Task { @MainActor [weak self] in
            guard let self, self.workoutSession != nil else { return }
            if self.heartRateBPM != bpm {
                self.heartRateBPM = bpm
                self.pushTelemetryToPhone()
            }
        }
    }

    private func startLiveHeartRateQuery(from start: Date) {
        stopLiveHeartRateQuery()
        guard let hrType = HKQuantityType.quantityType(forIdentifier: .heartRate) else { return }
        let predicate = HKQuery.predicateForSamples(withStart: start.addingTimeInterval(-30), end: nil, options: .strictStartDate)
        let query = HKAnchoredObjectQuery(type: hrType, predicate: predicate, anchor: nil, limit: HKObjectQueryNoLimit) { [weak self] _, samples, _, _, _ in
            self?.ingestHeartRateSamples(samples)
        }
        query.updateHandler = { [weak self] _, samples, _, _, _ in
            self?.ingestHeartRateSamples(samples)
        }
        liveHeartRateQuery = query
        healthStore.execute(query)
    }

    private func stopLiveHeartRateQuery() {
        if let query = liveHeartRateQuery {
            healthStore.stop(query)
            liveHeartRateQuery = nil
        }
    }

    /// 监测进行中但长时间未读到心率时，主动补一次健康授权并重启心率查询。
    func recheckHeartRateAuthorization() {
        Task { @MainActor in
            var readTypes: Set<HKObjectType> = [HKObjectType.workoutType()]
            for id in [HKQuantityTypeIdentifier.heartRate, .activeEnergyBurned, .distanceWalkingRunning, .distanceCycling, .distanceSwimming, .swimmingStrokeCount] {
                if let type = HKObjectType.quantityType(forIdentifier: id) { readTypes.insert(type) }
            }
            var shareTypes: Set<HKSampleType> = [HKObjectType.workoutType()]
            for id in [HKQuantityTypeIdentifier.activeEnergyBurned, .distanceWalkingRunning, .distanceCycling, .distanceSwimming, .swimmingStrokeCount] {
                if let type = HKObjectType.quantityType(forIdentifier: id) { shareTypes.insert(type) }
            }
            try? await healthStore.requestAuthorization(toShare: shareTypes, read: readTypes)
            if let builder = workoutBuilder, let hrType = HKQuantityType.quantityType(forIdentifier: .heartRate) {
                builder.dataSource?.enableCollection(for: hrType, predicate: nil)
                if let bpm = builder.statistics(for: hrType)?.mostRecentQuantity()?.doubleValue(for: HKUnit.count().unitDivided(by: .minute())),
                   bpm > 0 {
                    heartRateBPM = Int(bpm.rounded())
                    pushTelemetryToPhone()
                }
            }
            if workoutSession != nil {
                startLiveHeartRateQuery(from: segmentStartedAt)
            }
        }
    }

    /// 用给定类型开一段健康记录（第一段或切段后的新一段）。
    private func startSegment(_ rawConfig: HKWorkoutConfiguration) {
        let config = rawConfig.copy() as? HKWorkoutConfiguration ?? rawConfig
        // watchOS 硬性要求：游泳类型必须指定 swimmingLocationType（泳池还须指定泳道长度），否则 HKWorkoutSession 会直接抛参数异常。
        if config.activityType == .swimming {
            if config.swimmingLocationType == .unknown {
                config.swimmingLocationType = config.locationType == .outdoor ? .openWater : .pool
            }
            if config.swimmingLocationType == .pool && config.lapLength == nil {
                config.lapLength = HKQuantity(unit: .meter(), doubleValue: 25)
            }
        }
        let isCardio = config.activityType != .traditionalStrengthTraining
        do {
            let session = try HKWorkoutSession(healthStore: healthStore, configuration: config)
            let builder = session.associatedWorkoutBuilder()
            builder.dataSource = makeLiveDataSource(for: config)
            session.delegate = self
            builder.delegate = self
            self.workoutSession = session
            self.workoutBuilder = builder
            let start = Date()
            session.prepare()
            session.startActivity(with: start)
            builder.beginCollection(withStart: start) { _, _ in }
            if wristWorkout != nil { startMirroringIfAvailable(session) }
            currentSegmentKey = Self.segmentKey(config)
            segmentStartedAt = start
            startLiveHeartRateQuery(from: start)
            if sessionWallStartAt == nil {
                sessionWallStartAt = start
                sessionPausedAt = nil
                sessionPausedAccumulated = 0
            }
            sessionErrorMessage = nil
            isSessionActive = true
            isSessionPaused = false
            startElapsedTicker()
            statusMessage = isCardio ? "手表有氧心率与距离监测中" : "50Hz 自动感应运行中"
            if !isCardio {
                rebuildDetector()
                start50HzIMU()
            } else {
                motionManager.stopDeviceMotionUpdates()
                detectorPhase = .idle
                periodicityScore = 0
                activeSeconds = 0
            }
        } catch {
            workoutSession = nil
            workoutBuilder = nil
            isSessionActive = false
            isSessionPaused = false
            currentSegmentKey = nil
            let hkError = error as? HKError
            let isAuthError = hkError?.code == .errorAuthorizationDenied || hkError?.code == .errorAuthorizationNotDetermined
            sessionErrorMessage = isAuthError ? "请在手表「设置→健康」开启心率与体能训练权限" : "手表体能会话启动失败，请重试"
            statusMessage = isAuthError ? "请在手表授予健康运动权限" : "体能会话暂未启动"
        }
    }

    private var segmentMetadata: [String: Any] {
        let isIndoor = currentSegmentKey?.hasSuffix("-\(HKWorkoutSessionLocationType.outdoor.rawValue)") != true
        return [
            Self.segmentGroupMetadataKey: segmentGroupID.uuidString,
            Self.segmentIndexMetadataKey: NSNumber(value: segmentIndex),
            HKMetadataKeyWorkoutBrandName: "薄肌俱乐部",
            HKMetadataKeyIndoorWorkout: NSNumber(value: isIndoor)
        ]
    }

    /// 当前动作需要的运动类型和这一段不一样时切段。切换中或「体验一下」进行中不切，结束后会再检查一次。
    private func switchSegmentIfNeeded() {
        guard workoutSession != nil, workoutBuilder != nil, !isStartingSession,
              segmentSwitchTask == nil, !isFinalizing, tryOutPhase == .idle, tryOutOwnedSession == nil else { return }
        // 刚被手机拉起、还没收到拉起之后的新计划：先别按旧缓存切类型。
        if let launched = remoteStartedAt, (plan?.updatedAt ?? .distantPast) < launched { return }
        let config = desiredConfiguration()
        guard Self.segmentKey(config) != currentSegmentKey else { return }
        segmentSwitchTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.switchSegment(to: config)
            guard !Task.isCancelled else { return }
            self.segmentSwitchTask = nil
            // 切换期间手机又换了动作：按最新的再对一次。
            self.switchSegmentIfNeeded()
        }
    }

    private func switchSegment(to config: HKWorkoutConfiguration) async {
        guard let oldSession = workoutSession, let oldBuilder = workoutBuilder else { return }
        let carriedEnergy = activeEnergyKcal
        let oldMetadata = segmentMetadata
        let now = Date()
        let tooShort = now.timeIntervalSince(segmentStartedAt) < 45
        // 先摘掉引用：旧一段收尾时的回调一律不再改界面状态。
        workoutSession = nil
        workoutBuilder = nil
        motionManager.stopDeviceMotionUpdates()
        statusMessage = "正在切换记录类型…"
        oldSession.end()
        if tooShort {
            // 不到 45 秒的一段多半是误切，丢掉，不在健康里留一条几秒钟的记录；能量偏移也回退到本段开始前，不把丢弃段的热量算进总消耗。
            oldBuilder.discardWorkout()
            activeEnergyKcal = energyOffsetKcal
        } else {
            // Wait for HealthKit to close the old segment before saving it.
            for _ in 0..<30 where oldSession.state != .ended && oldSession.state != .stopped {
                try? await Task.sleep(for: .milliseconds(100))
                if Task.isCancelled { break }
            }
            try? await oldBuilder.addMetadata(oldMetadata)
            try? await oldBuilder.endCollection(at: now)
            _ = try? await oldBuilder.finishWorkout()
            guard !Task.isCancelled else { return }
            segmentIndex += 1
            energyOffsetKcal = carriedEnergy
        }
        saveSegmentState()
        // 系统同一时间只允许一个运动会话：等旧的那段真正结束。
        for _ in 0..<30 where oldSession.state != .ended && oldSession.state != .stopped {
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { return }
        }
        guard !Task.isCancelled, !isFinalizing, hasWorkout else { return }
        let shouldRemainPaused = isSessionPaused
        distanceKM = 0
        startSegment(config)
        if shouldRemainPaused, workoutSession != nil {
            workoutSession?.pause()
            motionManager.stopDeviceMotionUpdates()
            isSessionActive = false
            isSessionPaused = true
            statusMessage = "训练已暂停（可随时继续）"
        } else if workoutSession != nil {
            WKInterfaceDevice.current().play(.directionUp)
        }
    }

    private func saveSegmentState() {
        UserDefaults.standard.set([
            "group": segmentGroupID.uuidString,
            "index": segmentIndex,
            "energy": energyOffsetKcal,
            "day": Self.todayKey()
        ] as [String: Any], forKey: "boji.watch.segmentState.v1")
    }

    private func restoreSegmentState() {
        guard let saved = UserDefaults.standard.dictionary(forKey: "boji.watch.segmentState.v1"),
              saved["day"] as? String == Self.todayKey(),
              let raw = saved["group"] as? String, let group = UUID(uuidString: raw) else {
            segmentGroupID = UUID(); segmentIndex = 0; energyOffsetKcal = 0
            return
        }
        segmentGroupID = group
        segmentIndex = saved["index"] as? Int ?? 0
        energyOffsetKcal = saved["energy"] as? Double ?? 0
    }

    private static func todayKey() -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }

    private func stopWatchSession(at requestedEnd: Date? = nil, syncIdentifier: UUID? = nil, run: BojiWatchRunKind? = nil,
                                  route: [BojiWatchRoutePoint] = [], discard: Bool = false, completion: ((String, UUID?) -> Void)? = nil) {
        pendingAbandonTask?.cancel()
        pendingAbandonTask = nil
        stopLiveHeartRateQuery()
        motionManager.stopDeviceMotionUpdates()
        WatchHardwareActivityGuard.shared.stop()
        isFreeformMode = false
        cancelRestCountdown()
        segmentSwitchTask?.cancel()
        segmentSwitchTask = nil
        let session = workoutSession
        let endedAt = requestedEnd ?? Date()
        session?.end()
        let builder = workoutBuilder
        var metadata = segmentMetadata
        if let syncIdentifier {
            if let run {
                let category = run.indoorMachine == nil ? "run" : "workout"
                metadata[HKMetadataKeySyncIdentifier] = "com.bojiclub.app.\(category).\(syncIdentifier.uuidString.lowercased())"
            } else {
                metadata[HKMetadataKeySyncIdentifier] = "boji-watch-\(syncIdentifier.uuidString)-\(segmentIndex)"
            }
            metadata[HKMetadataKeySyncVersion] = 1
        }
        // 已经有前面的段、最后这一段又不到 45 秒（比如刚切过去就结束了）：丢掉这一小段。
        let dropTail = segmentIndex > 0 && endedAt.timeIntervalSince(segmentStartedAt) < 45
        workoutSession = nil
        workoutBuilder = nil
        tryOutOwnedSession = nil
        currentSegmentKey = nil
        sessionStartedForBlock = false
        startedFromRemote = false
        manualCardioExerciseID = nil
        energyOffsetKcal = 0
        segmentIndex = 0
        UserDefaults.standard.removeObject(forKey: "boji.watch.segmentState.v1")
        stopElapsedTicker()
        sessionWallStartAt = nil
        sessionPausedAt = nil
        sessionPausedAccumulated = 0
        pausedByPhoneStrength = false
        pausedByPhoneBlockID = nil
        elapsedSeconds = 0
        activeEnergyKcal = 0
        heartRateBPM = 0
        peakHeartRateDuringSet = 0
        distanceKM = 0
        isSessionActive = false
        isSessionPaused = false
        detectorPhase = .idle
        liveDetectedReps = 0
        statusMessage = "本场训练已结束"
        pushTelemetryToPhone(forceContext: true)
        Task { @MainActor in
            guard let builder else { completion?("unavailable", nil); return }
            if discard || dropTail {
                builder.discardWorkout()
                completion?(discard ? "unavailable" : "discarded", nil)
                return
            }
            if let session {
                for _ in 0..<30 where session.state != .ended && session.state != .stopped {
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
            try? await builder.addMetadata(metadata)
            do {
                try await builder.endCollection(at: endedAt)
                if let workout = try await builder.finishWorkout() {
                    if route.count >= 2, healthStore.authorizationStatus(for: HKSeriesType.workoutRoute()) == .sharingAuthorized {
                        let routeBuilder = HKWorkoutRouteBuilder(healthStore: healthStore, device: .local())
                        let locations = route.map {
                            CLLocation(coordinate: CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude),
                                       altitude: $0.altitude, horizontalAccuracy: 30, verticalAccuracy: -1, timestamp: $0.timestamp)
                        }
                        do {
                            try await routeBuilder.insertRouteData(locations)
                            _ = try await routeBuilder.finishRoute(with: workout, metadata: nil)
                        } catch {
                            // The workout is saved, and its route remains available in the app's result.
                        }
                    }
                    completion?("saved", workout.uuid)
                } else {
                    completion?("unconfirmed", nil)
                }
            } catch {
                completion?("failed", nil)
            }
        }
    }

    private func resolvedKinematicContext(for exercise: BojiWatchExerciseItem?) -> BojiExerciseKinematicContext {
        let family = exercise?.motionFamily ?? .pushPress
        return BojiExerciseKinematicContext.infer(
            exerciseName: exercise?.name ?? "",
            muscle: exercise?.muscle ?? "",
            targetWeightKg: exercise?.targetWeight ?? 0,
            targetReps: exercise?.targetReps ?? 0,
            isBodyweight: exercise?.isBodyweight == true,
            expectedFamily: family
        )
    }

    private func rebuildDetector() {
        let family = currentExercise?.motionFamily ?? .pushPress
        let parameters = currentExercise?.repCounterParameters ?? .standard
        let template = resolvedQ1Template(for: currentExercise)
        let kinematicContext = resolvedKinematicContext(for: currentExercise)
        let newDetector = WatchSetMotionDetector(
            expectedFamily: family,
            sampleRateHz: 50.0,
            genericFallbackEnabled: plan?.genericFallbackEnabled == true,
            classifier: classifier,
            repCounterParameters: parameters,
            segmenter: segmenter,
            personalTemplate: template,
            kinematicContext: kinematicContext
        )
        imuLock.lock()
        detector = newDetector
        imuLock.unlock()
        detectorFamily = family
        detectorFallback = plan?.genericFallbackEnabled == true
        detectorParameters = parameters
        detectorKinematicContext = kinematicContext
        detectorPhase = .idle
        liveDetectedReps = 0
        periodicityScore = 0
        activeSeconds = 0
    }

    private func restoreMotionRate(hz: Double) {
        guard motionManager.isDeviceMotionActive else { return }
        motionManager.deviceMotionUpdateInterval = 1.0 / hz
    }

    private func start50HzIMU(allowDuringRest: Bool = false) {
        // 关掉「自动识别组数」或暂停 / 独立有氧时不开 50Hz 自动识别；
        // 组间休息满 15 秒后可允许 allowDuringRest 静默监听早开组，防止提前开始下一组被完全漏记。
        guard motionManager.isDeviceMotionAvailable,
              isAutoDetectEnabled,
              allowDuringRest || (restEndsAt == nil && restRemainingSeconds == 0),
              !isRestPaused,
              !isSessionPaused,
              segmentCardioExercise == nil else { return }
        let isRightWrist = WKInterfaceDevice.current().wristLocation == .right
        let crownOnLeft = WKInterfaceDevice.current().crownOrientation == .left
        WatchHardwareActivityGuard.shared.startIfNeeded()
        motionManager.deviceMotionUpdateInterval = 1.0 / 50.0
        motionManager.startDeviceMotionUpdates(to: motionQueue) { [weak self] motion, _ in
            guard let self, let motion else { return }
            let sample = Self.makeQ1Sample(from: motion, isRightWrist: isRightWrist, crownOnLeft: crownOnLeft)
            let now = Date()
            let walkingBlocked = WatchHardwareActivityGuard.shared.isWalkingBlocked
            self.imuLock.lock()
            self.detector?.externalWalkingBlocked = walkingBlocked
            let output = self.detector?.ingest(sample)
            let recentWindow = (output?.phase == .setCompleted) ? (self.detector?.snapshotLastCompletedSet(maxSamples: 300) ?? []) : []
            let losslessWindow = (output?.phase == .setCompleted) ? (self.detector?.snapshotLosslessCompletedSet() ?? []) : []
            let shouldRefreshUI: Bool
            if let output, output.phase == .setCompleted || now.timeIntervalSince(self._lastUIMetricsDate) >= 0.25 {
                self._lastUIMetricsDate = now
                shouldRefreshUI = true
            } else {
                shouldRefreshUI = false
            }
            self.imuLock.unlock()
            guard let output, shouldRefreshUI else { return }

            Task { @MainActor [weak self] in
                guard let self,
                      self.isSessionActive,
                      self.isAutoDetectEnabled,
                      !self.isSessionPaused,
                      !self.isRestPaused,
                      self.pendingConfirm == nil else { return }

                // 组间休息中检测到真实规律做组（连续发力 >= 5.0s + 强周期 >= 0.62 + 已计数 >= 2 次，且排除有氧摆臂与无剩余组动作）：
                // 检测器从第 0 秒即在缓存整段波形，多确认 1 秒不会漏记次数，同时拦截休息走动接水误提前结束。
                if self.restEndsAt != nil || self.restRemainingSeconds > 0 {
                    let startedEarly = (output.phase == .activeSet
                                        && output.activeDurationSeconds >= 5.0
                                        && output.periodicityConfidence >= 0.62
                                        && (output.liveDetectedReps ?? 0) >= 2
                                        && output.predictedFamily != .cardioRhythm)
                        || (output.phase == .setCompleted
                            && output.activeDurationSeconds >= 3.5
                            && output.periodicityConfidence >= 0.58
                            && (output.detectedReps ?? 0) >= 3
                            && output.predictedFamily != .cardioRhythm)
                    guard startedEarly,
                          let ex = self.currentExercise,
                          !ex.isCardio,
                          ex.resolvedSenseTier == .autoCount || ex.resolvedSenseTier == .autoSet,
                          self.nextUnconsumedSetID(for: ex) != nil else { return }
                    self.endRestForEarlyNextSet()
                }

                self.detectorPhase = output.phase
                self.periodicityScore = output.periodicityConfidence
                self.activeSeconds = output.activeDurationSeconds
                if output.phase == .activeSet || output.phase == .cooldownCheck {
                    self.liveDetectedReps = output.liveDetectedReps ?? 0
                } else {
                    self.liveDetectedReps = 0
                }
                if output.phase == .activeSet {
                    self.peakHeartRateDuringSet = max(self.peakHeartRateDuringSet, self.heartRateBPM)
                }

                // 有氧动作不靠手腕动作记组。
                if output.phase == .setCompleted {
                    if let ex = self.currentExercise, !ex.isCardio,
                       let setID = self.nextUnconsumedSetID(for: ex) {
                        self.onAutoDetectedSet(exercise: ex, setID: setID, output: output, window: recentWindow, losslessWindow: losslessWindow)
                    } else if self.currentExercise == nil && (self.isFreeformMode || (self.plan?.sessionActive == true && (self.plan?.exercises.isEmpty ?? true))) {
                        self.onFreeformAutoDetectedSet(output: output, window: recentWindow, losslessWindow: losslessWindow)
                    }
                }
            }
        }
    }

    /// 组间休息期间检测到提前开练下一组：静默结束倒计时并保留正在采集中的检测器，同时通知手机端结束休息。
    private func endRestForEarlyNextSet() {
        let skippedDeadline = restEndsAt
        let now = Date()
        if let skippedDeadline {
            lastCompletedRestDeadline = skippedDeadline
        }
        lastRestCompletedAt = now
        localRestSkippedAt = now
        lastAppliedRestUpdatedAt = max(lastAppliedRestUpdatedAt, now)
        cancelRestCountdown(clearNotification: true, preserveLiveDetector: true)
        persistWristState()
        statusMessage = "已检测到下一组开始，自动结束休息"
        WKInterfaceDevice.current().play(.start)
        let event = BojiWatchSetEvent(
            kind: .skippedRest,
            dateKey: plan?.dateKey ?? "",
            exerciseID: currentExercise?.id ?? UUID(),
            setID: currentExercise?.nextSetID ?? UUID(),
            reps: 0,
            weight: 0,
            durationSeconds: nil,
            confidence: 1,
            detectedFamily: currentExercise?.motionFamily ?? .nonExerciseRest,
            workoutSessionID: plan?.workoutSessionID,
            ownerID: plan?.ownerID
        )
        sendEventToPhone(event, imuSamples: [])
    }

    private func onAutoDetectedSet(
        exercise: BojiWatchExerciseItem,
        setID: UUID,
        output: WatchMotionDetectorOutput,
        window: [BojiSenseMotionSample],
        losslessWindow: [BojiSenseMotionSample] = []
    ) {
        // 严格防误报：休息中/暂停/走路中/已有待确认组直接拒绝；宁可漏报、绝不因看手机/拿水杯/走路晃手而误报。
        guard isAutoDetectEnabled,
              !WatchHardwareActivityGuard.shared.isWalkingBlocked,
              restEndsAt == nil,
              restRemainingSeconds == 0,
              !isRestPaused,
              !isSessionPaused,
              pendingConfirm == nil else { return }
        let tier = exercise.resolvedSenseTier
        guard tier == .autoCount || tier == .autoSet,
              exercise.setTargets?.first(where: { $0.id == setID })?.durationSeconds == nil,
              exercise.setTargets?.first(where: { $0.id == setID })?.isSplit != true,
              exercise.setTargets != nil || exercise.durationSeconds == nil else { return }

        // BOJI Q2.0 整组多窗二次核验：若已部署 Q2 真机模型且整组判定为 6 类日常干扰，直接静默拦截。
        let fullSamples = losslessWindow.isEmpty ? window : losslessWindow
        let q2Pred = BojiQ2CoreModelRunner.shared.classifyCompletedSet(
            samples: fullSamples,
            fallbackSegmenter: segmenter,
            sessionPrior: q2SessionPrior
        )
        if q2Pred.usedQ2NeuralModel && q2Pred.isNegativeNoise {
            return
        }

        // 计算去重力线性加速度 + 旋转角速度的联合有效能量，兼顾大重量短组与平滑绳索器械，同时过滤静止微动。
        let combinedEnergy: Double = {
            guard window.count >= 20 else { return 0 }
            let linRMS = sqrt(window.map { pow($0.dynamicAccelMagnitude, 2) }.reduce(0, +) / Double(window.count))
            let gyroRMS = sqrt(window.map { pow($0.gyroMagnitude, 2) }.reduce(0, +) / Double(window.count))
            return linRMS + gyroRMS * 0.28
        }()
        // 统一门控：与 BOJI Q2.0 生物力学 + 满 2 次锁定 + 自相似度策略对齐，杜绝走路/喝水/调器械误弹卡。
        let reps = output.detectedReps ?? 0
        let repConf = output.repConfidence ?? 0
        let strongCountedSet = output.activeDurationSeconds >= 3.0
            && output.periodicityConfidence >= 0.52
            && ((reps >= 3 && repConf >= 0.48) || (reps == 2 && repConf >= 0.65 && output.activeDurationSeconds >= 3.2))
            && combinedEnergy >= 0.12
        let strongSustainedSet = tier == .autoSet
            && output.activeDurationSeconds >= 6.5
            && output.periodicityConfidence >= 0.58
            && reps >= 2
            && repConf >= 0.46
            && combinedEnergy >= 0.12
        guard strongCountedSet || strongSustainedSet else { return }
        WKInterfaceDevice.current().play(.notification)

        let countsReps = (tier == .autoCount || tier == .autoSet)
        let rawDetected = output.detectedReps
        let rawConf = output.repConfidence ?? 0
        // 真实计次优先：只要手腕检测到明确周期且次数在合理区间 (1...60)、置信度 ≥ 0.45，即呈现实际识别到的次数；
        // 高置信（autoCount 且 ≥ 0.65）标绿，参考识别（autoSet 或 0.45~0.65）提示可旋表冠微调；仅真正数不出时才兜底计划次数。
        let hasUsableDetected = (1...60).contains(rawDetected ?? 0) && rawConf >= 0.45
        let isTentative = hasUsableDetected && (tier != .autoCount || rawConf < 0.65)
        var exercise = exercise
        exercise.nextSetID = setID
        updateTarget(&exercise)
        let determinedReps = hasUsableDetected ? (rawDetected ?? exercise.targetReps) : exercise.targetReps

        let actualRest: Int? = lastSetCompletedAt.map { max(0, Int(Date().timeIntervalSince($0))) }
        lastSetCompletedAt = Date()
        peakHeartRateDuringSet = max(peakHeartRateDuringSet, heartRateBPM)

        let plannedCanonical = BojiQ2Taxonomy.canonicalClass(forExerciseName: exercise.name, bodyPart: exercise.muscle, isCardio: exercise.isCardio)
        let pending = PendingSetConfirmation(
            exercise: exercise,
            setID: setID,
            reps: determinedReps,
            weight: exercise.targetWeight,
            family: output.predictedFamily,
            confidence: output.periodicityConfidence,
            imuWindow: window,
            usedDetectedReps: hasUsableDetected,
            isTentativeReps: isTentative,
            countsReps: countsReps,
            detectedReps: output.detectedReps,
            repConfidence: output.repConfidence,
            tempoSecondsPerRep: output.tempoSecondsPerRep,
            activeSeconds: output.activeDurationSeconds,
            proposedReps: determinedReps,
            tier: tier,
            interSetIntervalSeconds: actualRest,
            velocityLossRatio: output.velocityLossRatio,
            isNearFailure: output.isNearFailure,
            repConsistencyScore: output.repConsistencyScore,
            usedPersonalTemplate: output.usedPersonalTemplate,
            losslessWindow: fullSamples,
            isFreeform: false,
            freeformCandidates: q2Pred.candidates,
            predictedCanonicalClass: q2Pred.candidates.first?.canonicalClass ?? plannedCanonical,
            selectedCanonicalClass: plannedCanonical,
            predictionEmbedding: q2Pred.embedding
        )
        // 必须由用户手动确认才写入记录。当前没有待确认的时候就顶上来，
        // 已经有一组待确认时排队等它处理完——直接覆盖会把前一组悄悄吞掉。
        if pendingConfirm == nil {
            pendingConfirm = pending
        } else {
            pendingQueue.append(pending)
            if pendingQueue.count > 6 { pendingQueue.removeFirst(pendingQueue.count - 6) }
        }
        queuedConfirmationCount = pendingQueue.count
        // 先占住这个 setID，下一组识别时就会拿到下一个未完成组。
        locallyConsumedSetIDs.insert(setID)

        let autoEvent = BojiWatchSetEvent(
            kind: .autoDetectedSet,
            dateKey: plan?.dateKey ?? "",
            exerciseID: exercise.id,
            setID: setID,
            reps: determinedReps,
            weight: exercise.targetWeight,
            durationSeconds: exercise.durationSeconds,
            confidence: output.periodicityConfidence,
            detectedFamily: output.predictedFamily,
            // 自动分组档的次数只当「旁听」数据交给手机（手机按档位决定显不显示），用来统计这个动作能不能升级成自动计次。
            detectedReps: output.detectedReps,
            repConfidence: output.repConfidence,
            tempoSecondsPerRep: output.tempoSecondsPerRep,
            restSecondsActual: actualRest,
            proposedReps: determinedReps,
            senseTier: tier,
            activeSeconds: output.activeDurationSeconds,
            velocityLossRatio: output.velocityLossRatio,
            isNearFailure: output.isNearFailure ? true : nil,
            repConsistencyScore: output.repConsistencyScore,
            modelTag: output.modelTag,
            usedPersonalTemplate: output.usedPersonalTemplate ? true : nil
        )
        sendEventToPhone(autoEvent, imuSamples: window)
    }

    /// BOJI Q2.0：空白模板自由开练整组识别（无需预设任何动作，整组多窗推理 Top-3 + 场次上下文先验 + 专属物理计次）。
    private func onFreeformAutoDetectedSet(
        output: WatchMotionDetectorOutput,
        window: [BojiSenseMotionSample],
        losslessWindow: [BojiSenseMotionSample]
    ) {
        guard isAutoDetectEnabled,
              !WatchHardwareActivityGuard.shared.isWalkingBlocked,
              restEndsAt == nil,
              restRemainingSeconds == 0,
              !isRestPaused,
              !isSessionPaused,
              pendingConfirm == nil else { return }
        let fullSamples = losslessWindow.isEmpty ? window : losslessWindow
        guard fullSamples.count >= 150 else { return }
        let q2Pred = BojiQ2CoreModelRunner.shared.classifyCompletedSet(
            samples: fullSamples,
            fallbackSegmenter: segmenter,
            sessionPrior: q2SessionPrior
        )
        guard !q2Pred.isNegativeNoise, let top1 = q2Pred.candidates.first else { return }

        // 按识别出的具体原型用专属生物力学通道重算一次精确次数
        let ctx = BojiExerciseKinematicContext(
            exerciseName: top1.exerciseName,
            archetype: top1.canonicalClass.kinematicArchetype,
            equipment: BojiExerciseEquipmentKind.infer(exerciseName: top1.exerciseName, isBodyweight: top1.canonicalClass.isBodyweightDefault),
            targetWeightKg: 0,
            targetReps: 10,
            expectedFamily: top1.canonicalClass.motionFamily
        )
        let exactCount = BojiRepCounter(kinematicContext: ctx).countReps(samples: fullSamples, sampleRateHz: 50.0, anchorEnd: true)
        let reps = max(exactCount.reps, output.detectedReps ?? 0)
        let conf = max(exactCount.confidence, output.repConfidence ?? 0)
        guard reps >= 3 && conf >= 0.48 && output.activeDurationSeconds >= 3.2 else { return }

        WKInterfaceDevice.current().play(.notification)
        let setID = UUID()
        let exID = UUID()
        let syntheticEx = BojiWatchExerciseItem(
            id: exID,
            name: top1.exerciseName,
            muscle: top1.canonicalClass.muscleGroup,
            isCardio: false,
            targetSets: 4,
            completedSets: 0,
            nextSetID: setID,
            remainingSetIDs: [setID],
            nextSetIndex: 1,
            targetWeight: 0,
            targetReps: reps,
            durationSeconds: nil,
            restSeconds: plan?.restSecondsDefault ?? 90,
            motionFamily: top1.canonicalClass.motionFamily,
            isBodyweight: top1.canonicalClass.isBodyweightDefault
        )
        let actualRest: Int? = lastSetCompletedAt.map { max(0, Int(Date().timeIntervalSince($0))) }
        lastSetCompletedAt = Date()
        peakHeartRateDuringSet = max(peakHeartRateDuringSet, heartRateBPM)

        let pending = PendingSetConfirmation(
            exercise: syntheticEx,
            setID: setID,
            reps: reps,
            weight: 0,
            family: top1.canonicalClass.motionFamily,
            confidence: max(top1.confidence, conf),
            imuWindow: window,
            usedDetectedReps: true,
            isTentativeReps: top1.confidence < 0.72 || conf < 0.65,
            countsReps: true,
            detectedReps: reps,
            repConfidence: conf,
            tempoSecondsPerRep: exactCount.tempoSecondsPerRep ?? output.tempoSecondsPerRep,
            activeSeconds: output.activeDurationSeconds,
            proposedReps: reps,
            tier: .autoCount,
            interSetIntervalSeconds: actualRest,
            velocityLossRatio: exactCount.velocityLossRatio ?? output.velocityLossRatio,
            isNearFailure: exactCount.isNearFailure || output.isNearFailure,
            repConsistencyScore: exactCount.consistencyScore,
            usedPersonalTemplate: false,
            losslessWindow: fullSamples,
            isFreeform: true,
            freeformCandidates: q2Pred.candidates,
            predictedCanonicalClass: top1.canonicalClass,
            selectedCanonicalClass: top1.canonicalClass,
            predictionEmbedding: q2Pred.embedding
        )
        pendingConfirm = pending
        queuedConfirmationCount = pendingQueue.count

        // BUILD221：同步给 iPhone 耳机语音教练，空白模板自由识别也能即时语音播报动作名与次数
        let freeformAutoEvent = BojiWatchSetEvent(
            kind: .autoDetectedSet,
            dateKey: plan?.dateKey ?? "",
            exerciseID: exID,
            setID: setID,
            reps: reps,
            weight: 0,
            durationSeconds: nil,
            confidence: max(top1.confidence, conf),
            detectedFamily: top1.canonicalClass.motionFamily,
            detectedReps: reps,
            repConfidence: conf,
            tempoSecondsPerRep: exactCount.tempoSecondsPerRep ?? output.tempoSecondsPerRep,
            restSecondsActual: actualRest,
            proposedReps: reps,
            senseTier: .autoCount,
            activeSeconds: output.activeDurationSeconds,
            velocityLossRatio: exactCount.velocityLossRatio ?? output.velocityLossRatio,
            isNearFailure: (exactCount.isNearFailure || output.isNearFailure) ? true : nil,
            repConsistencyScore: exactCount.consistencyScore,
            modelTag: "boji_q2_freeform",
            usedPersonalTemplate: nil,
            freeformExerciseName: top1.exerciseName,
            freeformCanonicalClass: top1.canonicalClass.rawValue
        )
        sendEventToPhone(freeformAutoEvent, imuSamples: [])
    }

    /// 上一组处理完（确认或误触）后，把排队等着的下一组顶上来。
    private func showNextPendingIfAny() {
        guard pendingConfirm == nil, !pendingQueue.isEmpty else { return }
        pendingConfirm = pendingQueue.removeFirst()
        queuedConfirmationCount = pendingQueue.count
        WKInterfaceDevice.current().play(.notification)
    }

    // MARK: - v13 #2 & #5：墙钟组间休息计时 + 强触感序列 + 无会话通知兜底

    private func cancelRestCountdown(clearNotification: Bool = true, preserveLiveDetector: Bool = false) {
        restTimerTask?.cancel()
        restTimerTask = nil
        watchRestAlertTask?.cancel()
        watchRestAlertTask = nil
        restEndsAt = nil
        restRemainingSeconds = 0
        isRestPaused = false
        restPausedRemainingSeconds = 0
        wrist.restDeadline = nil
        wrist.restPausedRemaining = nil
        wrist.restTotal = 0
        readyForNextSetHint = false
        restDidPreAlert = false
        restLastCountdownTick = -1
        if clearNotification {
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: watchRestNotificationIDs)
        }
        if !preserveLiveDetector,
           isSessionActive, !isSessionPaused, segmentCardioExercise == nil, isAutoDetectEnabled, !motionManager.isDeviceMotionActive {
            rebuildDetector()
            start50HzIMU()
        }
    }

    private func playStrongPreAlertHaptic() {
        watchRestAlertTask?.cancel()
        watchRestAlertTask = Task { @MainActor in
            WKInterfaceDevice.current().play(.directionUp)
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            WKInterfaceDevice.current().play(.notification)
        }
    }

    private func playCountdownTickHaptic() {
        WKInterfaceDevice.current().play(.start)
    }

    private func playStrongRestEndHaptic() {
        watchRestAlertTask?.cancel()
        watchRestAlertTask = Task { @MainActor in
            WKInterfaceDevice.current().play(.notification)
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            WKInterfaceDevice.current().play(.retry)
            try? await Task.sleep(for: .milliseconds(420))
            guard !Task.isCancelled else { return }
            WKInterfaceDevice.current().play(.success)
        }
    }

    private func playHeartRateRecoveredHaptic() {
        watchRestAlertTask?.cancel()
        watchRestAlertTask = Task { @MainActor in
            WKInterfaceDevice.current().play(.directionUp)
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            WKInterfaceDevice.current().play(.success)
        }
    }

    private func scheduleWatchLocalRestFallbackIfNeeded(deadline: Date, leadSeconds: Int) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: watchRestNotificationIDs)
        // 仅在手表尚未启动 HKWorkoutSession（后台可能挂起）时排程本地强提醒兜底，避免双响。
        guard workoutSession == nil else { return }
        let rem = deadline.timeIntervalSinceNow
        guard rem > 2 else { return }
        Task {
            let settings = await center.notificationSettings()
            guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
            let preFire = rem - Double(leadSeconds)
            if preFire > 1.5 {
                let pre = UNMutableNotificationContent()
                pre.title = "还剩 \(leadSeconds) 秒"
                pre.body = "准备下一组"
                pre.sound = .default
                pre.interruptionLevel = .active
                let req = UNNotificationRequest(
                    identifier: "boji.watch.rest.pre",
                    content: pre,
                    trigger: UNTimeIntervalNotificationTrigger(timeInterval: preFire, repeats: false)
                )
                try? await center.add(req)
            }
            let done = UNMutableNotificationContent()
            done.title = "组间休息结束"
            done.body = "开始下一组"
            done.sound = .default
            done.interruptionLevel = .active
            let req = UNNotificationRequest(
                identifier: "boji.watch.rest.done",
                content: done,
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: rem, repeats: false)
            )
            try? await center.add(req)
        }
    }

    private func startRestCountdown(seconds: Int) {
        guard seconds > 0 else { cancelRestCountdown(); return }
        startRestCountdown(deadline: Date().addingTimeInterval(TimeInterval(seconds)), totalSeconds: seconds, syncToPhone: true)
    }

    private func startRestCountdown(deadline: Date, totalSeconds: Int, syncToPhone: Bool, resetAlertFlags: Bool = true, fromPhone: Bool = false) {
        restTimerTask?.cancel()
        restTimerTask = nil
        isRestPaused = false
        restPausedRemainingSeconds = 0
        let initialRemaining = Int(deadline.timeIntervalSinceNow.rounded(.up))
        guard initialRemaining > 0 else {
            cancelRestCountdown()
            return
        }
        if !fromPhone {
            let now = Date()
            localRestStartedAt = now
            lastAppliedRestUpdatedAt = max(lastAppliedRestUpdatedAt, now)
        }
        lastCompletedRestDeadline = nil
        // 休息期间直接暂停自动识别，防止看手机/喝水/活动手腕误触发「已识别完成 X 次」。
        motionManager.stopDeviceMotionUpdates()
        detectorPhase = .idle
        liveDetectedReps = 0
        periodicityScore = 0
        activeSeconds = 0
        restEndsAt = deadline
        let effectiveTotal = max(totalSeconds, initialRemaining)
        restTotalSeconds = effectiveTotal
        restRemainingSeconds = initialRemaining
        let configured = configuredRestPreAlertSeconds
        let preLead = min(configured, max(5, effectiveTotal / 2))
        restPreAlertSeconds = preLead
        restoreMotionRate(hz: 50)
        if resetAlertFlags {
            readyForNextSetHint = false
            restDidPreAlert = initialRemaining <= preLead
            restLastCountdownTick = -1
            restExtensionsUsed = 0
            restPeakHR = max(peakHeartRateDuringSet, heartRateBPM)
            peakHeartRateDuringSet = 0
        } else if initialRemaining > preLead {
            restDidPreAlert = false
            restLastCountdownTick = -1
        }
        scheduleWatchLocalRestFallbackIfNeeded(deadline: deadline, leadSeconds: preLead)
        if syncToPhone {
            let event = BojiWatchSetEvent(
                kind: .restUpdated,
                dateKey: plan?.dateKey ?? Self.todayKey(),
                exerciseID: currentExercise?.id ?? UUID(),
                setID: currentExercise?.nextSetID ?? UUID(),
                reps: 0,
                weight: 0,
                durationSeconds: nil,
                confidence: 1,
                detectedFamily: currentExercise?.motionFamily ?? .nonExerciseRest,
                restEndsAt: deadline,
                restTotalSeconds: effectiveTotal,
                workoutSessionID: plan?.workoutSessionID,
                ownerID: plan?.ownerID
            )
            sendEventToPhone(event, imuSamples: [])
        }

        restTimerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled, let self, let targetEnd = self.restEndsAt {
                let remaining = max(0, Int(targetEnd.timeIntervalSinceNow.rounded(.up)))
                if remaining != self.restRemainingSeconds {
                    self.restRemainingSeconds = remaining
                }

                let elapsedRest = max(0, self.restTotalSeconds - remaining)
                // 组间休息前 15 秒彻底静默（过滤放器械/喝水/看表干扰），15 秒后仅当当前动作仍有剩余未完成组时开启早开组监听。
                if elapsedRest >= 15,
                   remaining >= 5,
                   self.isAutoDetectEnabled,
                   self.isSessionActive,
                   !self.isSessionPaused,
                   !self.isRestPaused,
                   self.segmentCardioExercise == nil,
                   self.pendingConfirm == nil,
                   let ex = self.currentExercise,
                   !ex.isCardio,
                   ex.resolvedSenseTier == .autoCount || ex.resolvedSenseTier == .autoSet,
                   self.nextUnconsumedSetID(for: ex) != nil,
                   !self.motionManager.isDeviceMotionActive {
                    self.rebuildDetector()
                    self.start50HzIMU(allowDuringRest: true)
                }

                if !self.readyForNextSetHint,
                   elapsedRest >= 40,
                   self.restPeakHR > 0,
                   self.heartRateBPM > 0,
                   Double(self.heartRateBPM) <= Double(self.restPeakHR) * 0.85 {
                    self.readyForNextSetHint = true
                    self.playHeartRateRecoveredHaptic()
                    self.statusMessage = "心率已回落，可以开始下一组"
                }

                if !self.restDidPreAlert, remaining > 0, remaining <= self.restPreAlertSeconds {
                    self.restDidPreAlert = true
                    self.playStrongPreAlertHaptic()
                    self.statusMessage = "还剩 \(remaining) 秒"
                }

                if remaining <= 10 {
                    self.restoreMotionRate(hz: 50)
                }
                if (1...3).contains(remaining), self.restLastCountdownTick != remaining {
                    self.restLastCountdownTick = remaining
                    self.playCountdownTickHaptic()
                }
                if remaining == 0 {
                    // 休息到点必须干净结束，绝不在 0 秒强制自动重启倒计时（避免与手机端状态来回互推形成死循环）。
                    let finishedAt = Date()
                    self.lastCompletedRestDeadline = targetEnd
                    self.lastRestCompletedAt = finishedAt
                    self.lastAppliedRestUpdatedAt = max(self.lastAppliedRestUpdatedAt, finishedAt)
                    self.restEndsAt = nil
                    self.wrist.restDeadline = nil
                    self.wrist.restPausedRemaining = nil
                    self.wrist.restTotal = 0
                    self.persistWristState()
                    self.playStrongRestEndHaptic()
                    // 若用户刚在最后 1~3 秒内已开始动作，保留现场检测器避免丢失起手次数；否则干净重置。
                    let alreadyMoving: Bool = {
                        self.imuLock.lock()
                        defer { self.imuLock.unlock() }
                        return self.detector?.phase == .activeSet
                    }()
                    if !alreadyMoving {
                        self.rebuildDetector()
                    }
                    if !self.motionManager.isDeviceMotionActive {
                        self.start50HzIMU()
                    }
                    if self.heartRateBPM >= 130, self.restPeakHR > 0,
                       Double(self.heartRateBPM) > Double(self.restPeakHR) * 0.85 {
                        self.statusMessage = "休息结束，心率仍高可手动加歇"
                    } else {
                        self.statusMessage = "休息结束，开始下一组"
                    }
                    UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: self.watchRestNotificationIDs)
                    break
                }
                try? await Task.sleep(for: .milliseconds(remaining <= 5 ? 250 : 500))
            }
        }
    }

    private func applyPlan(_ update: BojiWatchPlanPayload) {
        guard let incoming = update.resolvingUpdate(over: phonePlan) else { return }
        BojiQ1PersonalTemplateStore.shared.bind(owner: incoming.ownerID)
        mergeDiscardMarks(incoming.discardedSessions)
        let previous = plan
        phonePlan = incoming
        cachePlan(incoming)
        if incoming.sessionActive == true { cancelRemoteCountdown() }
        if wristWorkout != nil {
            // 手表自己发起的训练：这一场归手表管，不走下面「手机端会话决策」那一套。
            applyPhonePlanToWristWorkout(incoming)
            return
        }
        guard !isFinalizing else { return }
        // BUILD219 关键修复：iPhone 刚通过 startWatchApp 远程拉起手表（startedFromRemote && 15 秒内），
        // 随后新场次计划到达时，手表本地缓存的 previous 仍是上一场（甚至可能是刚被舍弃的旧场次）；
        // 此时必须优先识别 freshlyStartedForIncoming 并直接承接刚开启的新心率会话，绝不能被旧场次舍弃或切场次逻辑误杀。
        let sameSession = previous?.workoutSessionID == incoming.workoutSessionID
            && previous?.ownerID == incoming.ownerID && previous?.dateKey == incoming.dateKey
        let freshlyStartedForIncoming = startedFromRemote
            && (remoteStartedAt.map { Date().timeIntervalSince($0) < 15 } ?? false)
            && (previous?.ownerID == nil || previous?.ownerID == incoming.ownerID)
            && (incoming.sessionActive == true || incoming.activeBlock != nil)
        // BUILD199：手机舍弃了手表正在记录的这一场（手机发起的训练）：立刻放弃，不等 4 秒防抖，也不写入健康。
        if !freshlyStartedForIncoming, workoutSession != nil, !sessionStartedForBlock, phoneSessionKeyWhileRecording != nil,
           let recordingID = previous?.workoutSessionID, isDiscarded(recordingID, startedAt: sessionWallStartAt) {
            phoneSessionKeyWhileRecording = nil
            abandonWatchSession()
        }
        if !sameSession {
            // 新场次允许立即自动开启心率，不受上一场的冷却计时器阻塞。
            if !freshlyStartedForIncoming {
                lastAutoStartAttemptAt = .distantPast
            }
            if let previous, (workoutSession != nil || segmentSwitchTask != nil),
               !freshlyStartedForIncoming,
               (previous.activeBlock?.id != incoming.activeBlock?.id || previous.activeBlock == nil) {
                if previous.ownerID != incoming.ownerID { abandonWatchSession() }
                else { stopWatchSession() }
            }
        }
        if !sameSession || previous?.activeBlock?.id != incoming.activeBlock?.id {
            cancelRestCountdown()
            lastAppliedRestUpdatedAt = .distantPast
            timedSetStartedAt = nil
        }
        if !sameSession {
            pendingConfirm = nil
            pendingQueue.removeAll()
            queuedConfirmationCount = 0
            manualSelection = nil
            locallyConsumedSetIDs.removeAll()
            crownOverrides.removeAll()
            zeroWeightConfirmed.removeAll()
        }
        if let stopped = stoppedPhoneBlockID, incoming.activeBlock?.id != stopped {
            stoppedPhoneBlockID = nil
            persistWristState()
        }
        var payload = incoming
        let completed = wrist.remoteSets.filter {
            $0.dateKey == payload.dateKey && $0.workoutSessionID == payload.workoutSessionID
                && ($0.ownerID == nil || $0.ownerID == payload.ownerID)
        }
        Self.mergeRecordedSets(completed, into: &payload.exercises)
        reapplyCrownOverrides(to: &payload)
        self.plan = payload
        let hasIncomplete = payload.exercises.contains { $0.completedSets < $0.targetSets }
        let finished = payload.sessionFinished == true

        // 只保留还真实存在的组，避免本地消费记录无限增长；同时清掉手机端已经完成的过期待确认弹窗。
        let remainingIDs = Set(payload.exercises.flatMap { $0.remainingSetIDs ?? [] })
        locallyConsumedSetIDs.formIntersection(remainingIDs)
        let authoritativeSets = payload.exercises.allSatisfy { $0.remainingSetIDs != nil }
        if authoritativeSets || !remainingIDs.isEmpty {
            pendingQueue.removeAll { !remainingIDs.contains($0.setID) }
            queuedConfirmationCount = pendingQueue.count
            if let currentPending = pendingConfirm, !remainingIDs.contains(currentPending.setID) {
                pendingConfirm = nil
                showNextPendingIfAny()
            }
        }

        if finished {
            let wasCardioOnly = sessionStartedForBlock
            // 手机已经结束并保存 → 手表必须立刻退出记组界面，
            // 并把自己的健康会话收尾（把心率、消耗写进健康），否则会停在记录组数。
            planFinished = true
            phoneSessionKeyWhileRecording = nil
            crownOverrides.removeAll()
            zeroWeightConfirmed.removeAll()
            lastExerciseWeight.removeAll()
            userAdjustedCarry.removeAll()
            lastSetFinishedAtByExercise.removeAll()
            if wasCardioOnly {
                stopWatchSession()
            } else if workoutSession != nil {
                capturePhoneFinish(payload, saved: true)
            } else if let current = lastWorkout, current.sessionID == payload.workoutSessionID,
                      current.dateKey == payload.dateKey, current.phoneSavePending == true {
                lastWorkout?.phoneSavePending = false
                workoutSyncLabel = "已在 iPhone 保存"
                persistWristState()
            }
            cancelRestCountdown()
            pendingConfirm = nil
            pendingQueue.removeAll()
            queuedConfirmationCount = 0
            detectorPhase = .idle
            periodicityScore = 0
            activeSeconds = 0
            statusMessage = "手机已结束本次训练"
        } else {
            planFinished = false
            // 手动选的有氧做完了，就不再固定在它上面。
            if let manual = manualCardioExerciseID,
               payload.exercises.first(where: { $0.id == manual }).map({ $0.completedSets >= $0.targetSets }) ?? true {
                manualCardioExerciseID = nil
            }
            if let block = payload.activeBlock, let blockIndex = payload.exercises.firstIndex(where: { $0.id == block.id }) {
                // 手机正在计时这段有氧：手表跟着停在它上面。
                self.selectedIndex = blockIndex
            } else if let manual = manualCardioExerciseID, let manualIndex = payload.exercises.firstIndex(where: { $0.id == manual }) {
                self.selectedIndex = manualIndex
            } else if let picked = manualSelection, Date().timeIntervalSince(picked.at) < 15 * 60,
                      let pickedIndex = payload.exercises.firstIndex(where: { $0.id == picked.id && $0.completedSets < $0.targetSets }) {
                // BUILD178i：用户在手表上自己选了动作，15 分钟内不被计划同步拉回「第一个没做完的」。
                self.selectedIndex = pickedIndex
            } else if let firstIncomplete = payload.exercises.firstIndex(where: { $0.completedSets < $0.targetSets }) {
                self.selectedIndex = firstIncomplete
            } else if !payload.exercises.isEmpty {
                selectedIndex = min(max(0, selectedIndex), payload.exercises.count - 1)
            }
            if workoutSession == nil {
                statusMessage = payload.activeBlock.map { "手机已开始\($0.name)" }
                    ?? (payload.exercises.isEmpty ? "今日暂无训练计划" : "已同步 \(payload.exercises.count) 个动作")
            }
        }

        if previous?.autoDetectEnabled != payload.autoDetectEnabled || localAutoDetectOverride == payload.autoDetectEnabled {
            localAutoDetectOverride = nil
        }
        // 训练中切换「自动识别组数」开关：立即开 / 停采样（休息中保持暂停不采样）。
        if isSessionActive, !isSessionPaused, tryOutOwnedSession == nil, segmentCardioExercise == nil {
            if isAutoDetectEnabled, !motionManager.isDeviceMotionActive { start50HzIMU() }
            else if !isAutoDetectEnabled, motionManager.isDeviceMotionActive { motionManager.stopDeviceMotionUpdates() }
        }
        planIsStale = !Self.isTodayKey(payload.dateKey)
        if let launched = remoteStartedAt, payload.updatedAt >= launched { remoteStartedAt = nil }
        refreshEditingTarget()
        updateDetectorIfNeeded()

        // 手机正在进行训练（无论大计划详情是否在传、或刚开空白自由训练）→ 立刻自动开启心率与腕上感知。
        // BUILD170：手机开了一段有氧 / 跑步（哪怕不在力量训练里）也自动开心率。
        let blockRunning = payload.activeBlock.map { $0.id != stoppedPhoneBlockID } ?? false
        let phoneKey = payload.sessionKey ?? payload.dateKey
        let queuedFinish = wrist.pending.contains { $0.run == nil && $0.sessionID != nil && $0.sessionID == payload.workoutSessionID }
        if queuedFinish || alreadyEndedCardio(payload.workoutSessionID) { watchEndedSessionKey = phoneKey }
        if payload.sessionActive == true || blockRunning {
            pendingAbandonTask?.cancel()
            pendingAbandonTask = nil
        }
        if payload.sessionActive == true, workoutSession != nil { phoneSessionKeyWhileRecording = phoneKey }
        // BUILD178i：手机那场「练着练着不在练了」，而且不是点了结束保存：
        //  · 手机点了结束、停在完成页（sessionEnded）→ 手表正常收尾写入健康；
        //  · 若动作列表已清空，立即放弃；否则防抖 4 秒确认手机确实放弃（避免单次瞬态同步包误杀进行中的心率会话）。
        if !finished, workoutSession != nil, !sessionStartedForBlock, phoneSessionKeyWhileRecording != nil,
           payload.sessionActive != true, payload.activeBlock == nil,
           (!planIsStale || payload.sessionEnded == true) {
            if payload.sessionEnded == true {
                pendingAbandonTask?.cancel()
                pendingAbandonTask = nil
                phoneSessionKeyWhileRecording = nil
                capturePhoneFinish(payload, saved: false)
                statusMessage = "手机已结束训练"
                return
            } else if payload.exercises.isEmpty {
                pendingAbandonTask?.cancel()
                pendingAbandonTask = nil
                phoneSessionKeyWhileRecording = nil
                abandonWatchSession()
                return
            } else if pendingAbandonTask == nil {
                let recordedKey = phoneSessionKeyWhileRecording
                pendingAbandonTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(4))
                    guard let self, !Task.isCancelled else { return }
                    self.pendingAbandonTask = nil
                    guard self.workoutSession != nil, !self.sessionStartedForBlock,
                          self.phoneSessionKeyWhileRecording == recordedKey,
                          self.plan?.sessionActive != true,
                          self.plan?.sessionEnded != true,
                          self.plan?.sessionFinished != true,
                          self.plan?.activeBlock == nil else { return }
                    self.phoneSessionKeyWhileRecording = nil
                    self.abandonWatchSession()
                }
            }
        }
        let strengthRunning = !planIsStale && payload.sessionActive == true && payload.activeBlock == nil
            && (hasIncomplete || payload.exercises.isEmpty || payload.detailsPending == true)
            && watchEndedSessionKey != phoneKey
        if !finished, segmentSwitchTask == nil, !isStartingSession,
           (workoutSession == nil || workoutSession?.state == .ended || workoutSession?.state == .stopped),
           (strengthRunning || blockRunning),
           payload.sessionPaused != true, payload.activeBlock?.paused != true,
           !predatesDiscard(payload), !predatesFinish(payload),
           Date().timeIntervalSince(lastAutoStartAttemptAt) > 4 {
            if workoutSession != nil {
                workoutSession = nil
                workoutBuilder = nil
                currentSegmentKey = nil
            }
            lastAutoStartAttemptAt = Date()
            sessionStartedForBlock = payload.sessionActive != true
            if payload.sessionActive == true { phoneSessionKeyWhileRecording = phoneKey }
            startWatchSession()
        } else if !finished, sessionStartedForBlock || pausedByPhoneBlockID != nil,
                  payload.activeBlock == nil, payload.sessionActive != true {
            // 只为这段有氧开的记录：有氧结束、手机也没有在练力量 → 收尾。
            stopWatchSession()
            statusMessage = "有氧已结束"
        } else {
            if payload.sessionActive == true {
                sessionStartedForBlock = false
            } else if startedFromRemote, payload.activeBlock != nil, workoutSession != nil {
                sessionStartedForBlock = true
            }
            switchSegmentIfNeeded()
            syncPhoneBlockPause(payload.activeBlock)
            syncPhoneStrengthPause(payload.sessionPaused, updatedAt: payload.updatedAt)
        }
        // v13 #2：无论是否刚自动开启会话，每次计划同步后始终对齐手机休息状态。
        if !finished {
            if let restState = payload.restState {
                applyPhoneRestState(restState)
            } else {
                syncPhoneRestDeadline(payload.restEndsAt)
            }
        }
    }

    /// 手表自己发起的训练（今日训练 / 训练包 / 跑步）进行时，手机下发的计划怎么处理。
    /// 这一场归手表管，所以手机端那套「换场次 / 放弃 / 自动开会话」的决策一律不跑，只做三件事：
    /// 手机保存或结束了这场就跟着收尾；手机上改过的动作和组目标并进来；跟随手机的暂停。
    /// 休息状态不从这里同步——手机改休息时走的是单独的 boji_watch_rest 通道，那条通道本来就在工作。
    private func applyPhonePlanToWristWorkout(_ payload: BojiWatchPlanPayload) {
        guard !isFinalizing else { return }
        let sessionID = wristPhoneSessionID
        // BUILD199：手机已经舍弃 / 删除了这一场：手表丢弃（不写入健康、不回传结果）。
        // 刚启动、系统里那场体能会话还没接回来时先不动，settleLaunchSession 之后会再走一遍这里。
        if let draft = wristWorkout, isDiscarded(sessionID, startedAt: draft.startedAt) {
            if launchSessionSettled { discardWristWorkout(notifyPhone: false) }
            return
        }
        let sameSession = sessionID != nil && payload.workoutSessionID == sessionID
        // 手机已经保存 / 结束这场：手表跟着收尾，整场结果照常回传，给手机上已经入账的组兜底。
        if sameSession, payload.sessionFinished == true || payload.sessionEnded == true {
            // 刚启动、还没确认系统里那场体能会话之前不收尾：会话还没接回来就归档，健康数据会记成「不可用」，
            // 随后接回来的会话就成了没有界面的僵尸会话。等 recoverActiveSessionIfNeeded 跑完再补做。
            if launchSessionSettled { finishWorkoutSession(notifyPhone: false) }
            return
        }
        // 手机现在活动的是另一场，或者手机上还没有当前场次：这份计划跟手表这一场无关，不动。
        // （原来把「没有当前场次」也当成相关，会把当天别的动作并进手表这一场。）
        guard sameSession else { return }
        if wristWorkout?.run == nil { mergePhonePlanIntoWristWorkout(payload) }
        syncPhoneStrengthPause(payload.sessionPaused, updatedAt: payload.updatedAt)
    }

    /// 把手机下发的动作定义并进手表自己发起的这一场：名字、组数、每组目标、休息时长以手机为准，
    /// 已完成的组取两端的并集，手表上已经做完的进度不会被冲掉。
    private func mergePhonePlanIntoWristWorkout(_ payload: BojiWatchPlanPayload) {
        // detailsPending 是可选值：正常的计划包不带这个键（nil），只有超大计划的预览包才是 true。
        guard var local = plan, payload.detailsPending != true else { return }
        let selectedID = local.exercises.indices.contains(selectedIndex) ? local.exercises[selectedIndex].id : nil
        var merged: [BojiWatchExerciseItem] = []
        for localItem in local.exercises {
            if let phoneItem = payload.exercises.first(where: { $0.id == localItem.id }) {
                merged.append(Self.mergedExercise(local: localItem, phone: phoneItem))
            } else {
                // 手机上删掉了这个动作，但手表上记了组：先留着，整场结果回传时手机会把它补回来。
                merged.append(localItem)
            }
        }
        for phoneItem in payload.exercises where !local.exercises.contains(where: { $0.id == phoneItem.id }) {
            merged.append(phoneItem)
        }
        guard merged != local.exercises else { return }
        local.exercises = merged
        reapplyCrownOverrides(to: &local)
        if let selectedID, let index = local.exercises.firstIndex(where: { $0.id == selectedID }) { selectedIndex = index }
        plan = local
        let remainingIDs = Set(local.exercises.flatMap { $0.remainingSetIDs ?? [] })
        locallyConsumedSetIDs.formIntersection(remainingIDs)
        refreshEditingTarget()
        updateDetectorIfNeeded()
        persistWristState()
    }

    private static func mergedExercise(local: BojiWatchExerciseItem, phone: BojiWatchExerciseItem) -> BojiWatchExerciseItem {
        var item = phone
        let localSetIDs = Set((local.setTargets ?? []).map(\.id))
        let localRemaining = Set(local.remainingSetIDs ?? (local.nextSetID.map { [$0] } ?? []))
        let phoneRemaining = phone.remainingSetIDs ?? (phone.nextSetID.map { [$0] } ?? [])
        // 手机这边还没做完、手表上已经做完的组，从剩余里去掉。
        let remaining = phoneRemaining.filter { !(localSetIDs.contains($0) && !localRemaining.contains($0)) }
        // 两端各自完成了不同的组时，完成数要用「目标组数 − 剩余组数」反推才自洽；
        // 只取两端最大值会出现「组都做完了、完成数却没到目标」，页面永远到不了「完成」。
        let byRemaining = phone.targetSets - remaining.count
        item.completedSets = min(phone.targetSets, max(0, byRemaining, phone.completedSets, local.completedSets))
        if phone.remainingSetIDs != nil || local.remainingSetIDs != nil {
            item.remainingSetIDs = remaining
            item.nextSetID = remaining.first
            item.nextSetIndex = min(phone.targetSets, item.completedSets + 1)
        }
        return item
    }

    private func capturePhoneFinish(_ payload: BojiWatchPlanPayload, saved: Bool) {
        let summary = BojiWatchWorkoutResult(ownerID: payload.ownerID, dateKey: payload.dateKey,
            sessionID: payload.workoutSessionID, title: "训练摘要", run: nil,
            startedAt: sessionWallStartAt ?? Date(), endedAt: Date(), elapsedSeconds: elapsedSeconds,
            distanceKM: distanceKM, energyKcal: activeEnergyKcal, healthState: workoutBuilder == nil ? "unavailable" : "saving",
            exercises: payload.exercises, phoneSavePending: !saved)
        lastWorkout = summary
        workoutSyncLabel = saved ? "已在 iPhone 保存" : "待在 iPhone 确认"
        stopWatchSession(syncIdentifier: summary.id) { [weak self] state, healthID in
            self?.finishWristArchive(id: summary.id, state: state, healthID: healthID)
            self?.persistWristState()
        }
    }

    private func syncPhoneStrengthPause(_ paused: Bool?, updatedAt: Date) {
        guard plan?.activeBlock == nil, !planIsStale, plan?.sessionActive == true else {
            pausedByPhoneStrength = false
            return
        }
        if paused == true {
            if !isSessionPaused {
                // 这份计划生成在手表最近一次「继续」之前：它还不知道那次继续，不能拿它把刚继续的训练再暂停一次。
                // （比较的是两台设备的时钟；Apple Watch 的时间由配对的 iPhone 同步，偏差可以忽略。
                //   万一偏了也只是多暂停 / 少暂停一下，手机处理完 .workoutResumed 后的下一份计划就会纠正。）
                guard updatedAt >= lastLocalResumeAt else { return }
                pauseWatchSession(syncToPhone: false)
                pausedByPhoneStrength = true
                statusMessage = "手机已暂停本次训练"
            }
        } else if paused == false, isSessionPaused, pausedByPhoneStrength {
            pausedByPhoneStrength = false
            resumeWatchSession(syncToPhone: false)
        }
    }

    /// v13 #2 & v17 P1-02：接收手机端独立通道或计划包中的完整休息状态（支持精准取消、独立暂停同步、增减时间与墙钟秒级对齐）。
    private func applyPhoneRestState(_ state: BojiWatchRestState) {
        let sameBoundSession = wristWorkout == nil
            || (shouldSyncLiveEventsToPhone && state.workoutSessionID == activeLiveSessionID)
        guard sameBoundSession,
              state.workoutSessionID == nil || state.workoutSessionID == activeLiveSessionID else { return }
        guard pendingConfirm == nil else { return }
        guard state.updatedAt >= lastAppliedRestUpdatedAt else { return }
        if let paused = state.pausedRemaining, paused > 0 {
            // BUILD216 #2：刚在手表跳过休息时，忽略手机端在途的旧暂停快照回弹。
            if Date().timeIntervalSince(localRestSkippedAt) < 3.5,
               state.updatedAt <= localRestSkippedAt.addingTimeInterval(1.5) {
                return
            }
            let rem = max(1, min(3600, Int(paused.rounded(.up))))
            lastAppliedRestUpdatedAt = state.updatedAt
            restTimerTask?.cancel()
            restTimerTask = nil
            watchRestAlertTask?.cancel()
            watchRestAlertTask = nil
            restEndsAt = nil
            isRestPaused = true
            restPausedRemainingSeconds = rem
            restRemainingSeconds = rem
            restTotalSeconds = max(state.totalSeconds, rem)
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: watchRestNotificationIDs)
            persistWristState()
            return
        }
        guard state.isActive, let deadline = state.endsAt, deadline.timeIntervalSinceNow > 1.5 else {
            // 防回旋镖：手表刚本地启动/暂停休息的 4 秒内，忽略手机端常规计划快照携带的 isActive=false（显式取消/灵动岛跳过除外）。
            if restEndsAt != nil || restRemainingSeconds > 0 || isRestPaused {
                let explicitCancel = state.source == "phone_cancel" || state.source == "live_activity"
                if !explicitCancel && Date().timeIntervalSince(localRestStartedAt) < 4.0 {
                    return
                }
                lastAppliedRestUpdatedAt = state.updatedAt
                cancelRestCountdown()
                persistWristState()
            } else {
                lastAppliedRestUpdatedAt = state.updatedAt
            }
            return
        }
        // 防复活：若手机迟到包仍携带刚才已自然结束或手腕主动跳过的那一段休息截止时间，或时间戳早于结束/跳过时刻，直接忽略。
        if let completed = lastCompletedRestDeadline,
           abs(deadline.timeIntervalSince(completed)) <= 5.0 {
            lastAppliedRestUpdatedAt = max(lastAppliedRestUpdatedAt, state.updatedAt)
            return
        }
        if state.updatedAt <= lastRestCompletedAt {
            return
        }
        if Date().timeIntervalSince(localRestSkippedAt) < 3.5,
           state.updatedAt <= localRestSkippedAt.addingTimeInterval(1.5) {
            return
        }
        lastAppliedRestUpdatedAt = state.updatedAt
        let remaining = max(1, Int(deadline.timeIntervalSinceNow.rounded(.up)))
        let targetTotal = max(state.totalSeconds, remaining)
        if !isRestPaused, let currentEnd = restEndsAt, abs(currentEnd.timeIntervalSince(deadline)) <= 1.5 {
            if targetTotal > restTotalSeconds { restTotalSeconds = targetTotal }
            return
        }
        let isFreshStart = restEndsAt == nil && !isRestPaused
        startRestCountdown(deadline: deadline, totalSeconds: targetTotal, syncToPhone: false, resetAlertFlags: isFreshStart, fromPhone: true)
        persistWristState()
    }

    private func syncPhoneRestDeadline(_ deadline: Date?) {
        guard pendingConfirm == nil else { return }
        guard let deadline, deadline.timeIntervalSinceNow > 1.5 else {
            return
        }
        if let completed = lastCompletedRestDeadline,
           abs(deadline.timeIntervalSince(completed)) <= 5.0 {
            return
        }
        if Date().timeIntervalSince(localRestSkippedAt) < 3.5 {
            return
        }
        let remaining = Int(deadline.timeIntervalSinceNow.rounded(.up))
        if let currentEnd = restEndsAt, abs(currentEnd.timeIntervalSince(deadline)) <= 1.5 { return }
        startRestCountdown(deadline: deadline, totalSeconds: max(restTotalSeconds, remaining), syncToPhone: false, resetAlertFlags: restEndsAt == nil, fromPhone: true)
    }

    /// BUILD188 #12 C5：手机上暂停 / 继续了这段有氧或跑步，手表的健康记录跟着暂停 / 继续。
    private func syncPhoneBlockPause(_ block: BojiWatchActiveBlock?) {
        guard let block, block.id != stoppedPhoneBlockID else {
            pausedByPhoneBlockID = nil
            return
        }
        if block.paused == true {
            if !isSessionPaused {
                pauseWatchSession(syncToPhone: false)
                pausedByPhoneBlockID = block.id
                statusMessage = "手机已暂停\(block.name)"
            }
        } else if isSessionPaused, pausedByPhoneBlockID == block.id {
            pausedByPhoneBlockID = nil
            resumeWatchSession(syncToPhone: false)
        }
    }

    /// 只有当前动作、运动学上下文或识别模式真的变了才重建识别器；做组中若只是同动作微调负重目标不打断当前组。
    private func updateDetectorIfNeeded() {
        let family = currentExercise?.motionFamily ?? .pushPress
        let fallback = plan?.genericFallbackEnabled == true
        let parameters = currentExercise?.repCounterParameters ?? .standard
        let kinematicContext = resolvedKinematicContext(for: currentExercise)
        let inActiveSet = detectorPhase == .activeSet || detectorPhase == .cooldownCheck
        if detector == nil || family != detectorFamily || fallback != detectorFallback || parameters != detectorParameters {
            rebuildDetector()
        } else if kinematicContext != detectorKinematicContext {
            let exerciseChanged = kinematicContext.exerciseName != detectorKinematicContext?.exerciseName
                || kinematicContext.archetype != detectorKinematicContext?.archetype
            if !inActiveSet || exerciseChanged {
                rebuildDetector()
            }
        }
    }

    func requestTodayPlan(refreshHealth: Bool = false) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated,
              WCSession.default.isReachable else { return }
        WCSession.default.sendMessage(["boji_watch_home_request": true, "boji_watch_refresh_health": refreshHealth],
                                      replyHandler: nil, errorHandler: nil)
    }

    func startToday() {
        guard canStartToday, let todayPlan else { return }
        if todayPlan.sessionActive == true {
            applyPlan(todayPlan)
            if workoutSession == nil { startWatchSession() }
            return
        }
        startWristWorkout(title: "今日训练", exercises: todayPlan.exercises, sessionID: todayPlan.workoutSessionID)
    }

    func startTemplate(_ template: BojiWatchTemplate) {
        var exercises = template.exercises
        for index in exercises.indices {
            exercises[index].id = UUID()
            if var targets = exercises[index].setTargets {
                for targetIndex in targets.indices { targets[targetIndex].id = UUID() }
                exercises[index].setTargets = targets
                exercises[index].remainingSetIDs = targets.map(\.id)
                exercises[index].nextSetID = targets.first?.id
            }
        }
        startWristWorkout(title: template.name, exercises: exercises, sessionID: nil)
        if wristWorkout?.title == template.name {
            wrist.recentTemplates.removeAll { $0 == template.id }
            wrist.recentTemplates.insert(template.id, at: 0)
            if wrist.recentTemplates.count > 20 { wrist.recentTemplates.removeLast() }
            persistWristState()
        }
    }

    func startCardio(_ kind: BojiWatchRunKind) {
        startWristWorkout(title: kind.title, exercises: [], sessionID: nil, run: kind)
    }

    private func startWristWorkout(title: String, exercises: [BojiWatchExerciseItem], sessionID: UUID?, run: BojiWatchRunKind? = nil) {
        // 开始不了就说原因。原来是一个 guard 全部悄悄 return，倒计时走完直接退回首页，看起来就是「点了没反应」。
        guard !isFinalizing, !isStartingSession else {
            showWristNotice("上一场训练还在收尾，稍等一下再开始")
            return
        }
        guard !hasWorkout else {
            showWristNotice("已经有一场训练在进行，先结束它再开始新的")
            return
        }
        guard run != nil || exercises.contains(where: { $0.completedSets < $0.targetSets }) else {
            showWristNotice("这份计划里没有待做的组")
            return
        }
        guard phoneWritesAllowed else {
            showWristNotice("iPhone 当前不能记录训练，请先在 iPhone 上处理会员状态")
            return
        }
        zeroWeightConfirmed.removeAll()
        let now = Date()
        let result = BojiWatchWorkoutResult(ownerID: phonePlan?.ownerID, dateKey: Self.dateKey(now),
            sessionID: sessionID, title: title, run: run, startedAt: now, exercises: exercises)
        wrist.pausedAt = nil
        wrist.pausedSeconds = 0
        wrist.recordedPauses = []
        wrist.restDeadline = nil
        wrist.restPausedRemaining = nil
        wrist.restTotal = 0
        wrist.currentExerciseID = nil
        wrist.timedSetStart = nil
        wrist.timedSetDistanceKM = nil
        remoteStartConfiguration = nil
        lastWorkout = nil
        workoutSyncLabel = nil
        watchEndedSessionKey = nil
        locationDenied = false
        locationStatusMessage = nil
        crownOverrides.removeAll()
        lastExerciseWeight.removeAll()
        userAdjustedCarry.removeAll()
        lastSetFinishedAtByExercise.removeAll()
        locallyConsumedSetIDs.removeAll()
        heartHistory.removeAll()
        timedSetStartedAt = nil
        restoreWristDraft(result)
        persistWristState()
        // 无论是今日计划、手表训练包还是跑步/有氧，手表开练后都实时广播给手机，让手机同步进入训练页。
        sendLiveStartToPhone(result)
        if run == nil {
            let effectiveSessionID = sessionID ?? result.id
            let startEvent = BojiWatchSetEvent(
                kind: .workoutStartedOnWatch,
                dateKey: result.dateKey,
                exerciseID: exercises.first?.id ?? UUID(),
                setID: UUID(),
                reps: 0,
                weight: 0,
                durationSeconds: nil,
                confidence: 1,
                detectedFamily: .nonExerciseRest,
                createdAt: now,
                workoutSessionID: effectiveSessionID,
                ownerID: result.ownerID,
                workoutStartedAt: now
            )
            sendEventToPhone(startEvent, imuSamples: [])
        }
        startWatchSession()
    }

    private func sendLiveStartToPhone(_ draft: BojiWatchWorkoutResult) {
        guard WCSession.isSupported(), let data = try? JSONEncoder().encode(draft) else { return }
        let payload: [String: Any] = ["boji_watch_live_start": data]
        guard WCSession.default.activationState == .activated else {
            enqueuePendingRaw(payload)
            return
        }
        // 始终通过 transferUserInfo 保底 FIFO 投递，确保后续组完成事件之前手机一定建好场次；
        // 可达时同步走带回执的 sendMessage 实现即时拉起手机训练页。
        let alreadyQueued = WCSession.default.outstandingUserInfoTransfers.contains {
            ($0.userInfo["boji_watch_live_start"] as? Data) == data
        }
        if !alreadyQueued {
            WCSession.default.transferUserInfo(payload)
        }
        if WCSession.default.isReachable {
            WCSession.default.sendMessage(payload, replyHandler: { _ in }, errorHandler: { _ in })
        }
    }

    private static func mergeRecordedSets(_ events: [BojiWatchSetEvent], into exercises: inout [BojiWatchExerciseItem]) {
        let byExercise = Dictionary(grouping: events, by: \.exerciseID)
        for index in exercises.indices {
            let item = exercises[index]
            guard let events = byExercise[item.id],
                  let ids = item.remainingSetIDs ?? item.nextSetID.map({ [$0] }) else { continue }
            let recorded = Set(events.map(\.setID))
            let remaining = ids.filter { !recorded.contains($0) }
            exercises[index].completedSets = min(item.targetSets, item.completedSets + ids.count - remaining.count)
            exercises[index].remainingSetIDs = remaining
            exercises[index].nextSetID = remaining.first
            exercises[index].nextSetIndex = min(item.targetSets, exercises[index].completedSets + 1)
        }
    }

    private func restoreWristDraft(_ saved: BojiWatchWorkoutResult) {
        var draft = saved
        Self.mergeRecordedSets(draft.completed, into: &draft.exercises)
        // 重启后表冠调过的值不在了：用这场已经记下的组把「上一次的重量」补回来。
        // 否则计划里没写重量的动作，重启后每组都要重新填一次。
        // 热身组和实时记录时一样不算：否则只记过热身组的动作，重启后正式组会被热身重量自动填上，
        // 不问用户就能保存——「不填重量不能保存」就在这里被绕过了。
        let warmupSetIDs = Set(draft.exercises.flatMap { ($0.setTargets ?? []).filter { $0.kind == "warmup" }.map(\.id) })
        for event in draft.completed where event.weight > 0 && !warmupSetIDs.contains(event.setID) {
            lastExerciseWeight[event.exerciseID] = event.weight
        }
        for index in draft.exercises.indices {
            updateTarget(&draft.exercises[index])
        }
        wristWorkout = draft
        let run = draft.run.map { BojiWatchActiveBlock(id: draft.id, name: $0.title, outdoor: $0 == .outdoor, startedAt: draft.startedAt) }
        plan = BojiWatchPlanPayload(dateKey: draft.dateKey, updatedAt: draft.startedAt,
            autoDetectEnabled: phonePlan?.autoDetectEnabled ?? true,
            genericFallbackEnabled: phonePlan?.genericFallbackEnabled ?? false,
            restSecondsDefault: phonePlan?.restSecondsDefault ?? 60,
            fiveDayLearnedDays: phonePlan?.fiveDayLearnedDays ?? 0,
            exercises: draft.exercises, sessionActive: true, activeBlock: run,
            sessionKey: draft.id.uuidString, ownerID: draft.ownerID,
            workoutSessionID: draft.run == nil ? (draft.sessionID ?? draft.id) : draft.sessionID)
        if let selected = wrist.currentExerciseID, let index = draft.exercises.firstIndex(where: { $0.id == selected }) {
            if draft.exercises[index].completedSets < draft.exercises[index].targetSets { selectedIndex = index }
            else { selectedIndex = draft.exercises.firstIndex(where: { $0.completedSets < $0.targetSets }) ?? index }
        } else {
            selectedIndex = draft.exercises.firstIndex(where: { $0.completedSets < $0.targetSets }) ?? 0
        }
        planFinished = false
        planIsStale = false
        sessionWallStartAt = draft.startedAt
        sessionPausedAt = wrist.pausedAt
        sessionPausedAccumulated = wrist.pausedSeconds
        isSessionPaused = wrist.pausedAt != nil
        timedSetStartedAt = wrist.timedSetStart
        timedSetDistanceKM = wrist.timedSetDistanceKM
        elapsedSeconds = max(0, Int((wrist.pausedAt ?? Date()).timeIntervalSince(draft.startedAt) - wrist.pausedSeconds))
        routePoints = draft.route ?? []
        gpsDistanceKM = routePoints.last?.distanceKM ?? 0
        distanceKM = max(draft.distanceKM, gpsDistanceKM)
        routeNeedsNewAnchor = true
        refreshEditingTarget()
        startElapsedTicker()
        if !isSessionPaused {
            if let pausedRem = wrist.restPausedRemaining, pausedRem > 0 {
                isRestPaused = true
                restPausedRemainingSeconds = pausedRem
                restRemainingSeconds = pausedRem
                restTotalSeconds = max(wrist.restTotal, pausedRem)
                restEndsAt = nil
            } else if let deadline = wrist.restDeadline, deadline > Date() {
                startRestCountdown(deadline: deadline, totalSeconds: wrist.restTotal, syncToPhone: false)
            }
        }
    }

    func enableWorkoutSensors() {
        guard !isSessionPaused, !isSessionActive else { return }
        startWatchSession()
    }

    /// 抬腕切回前台或刚进入训练界面时，如果手机端正在进行训练但手表心率会话尚未拉起，自动补开监测，无需手动左滑点「开启监测」。
    func ensureSensorsRunningIfNeeded() {
        guard !isSessionActive, !isSessionPaused, !isStartingSession, !isFinalizing, segmentSwitchTask == nil else { return }
        if wristWorkout != nil {
            if workoutSession == nil || workoutSession?.state == .ended || workoutSession?.state == .stopped {
                workoutSession = nil
                workoutBuilder = nil
                currentSegmentKey = nil
                startWatchSession()
            }
            return
        }
        guard let payload = plan, !planFinished, !planIsStale else { return }
        let blockRunning = payload.activeBlock.map { $0.id != stoppedPhoneBlockID && $0.paused != true } ?? false
        let phoneKey = payload.sessionKey ?? payload.dateKey
        let strengthRunning = payload.sessionActive == true && payload.sessionPaused != true && payload.activeBlock == nil
            && watchEndedSessionKey != phoneKey
        guard (strengthRunning || blockRunning), !predatesDiscard(payload), !predatesFinish(payload) else { return }
        guard Date().timeIntervalSince(lastAutoStartAttemptAt) > 3 else { return }
        if let existing = workoutSession, existing.state == .ended || existing.state == .stopped {
            workoutSession = nil
            workoutBuilder = nil
            currentSegmentKey = nil
        }
        guard workoutSession == nil else { return }
        lastAutoStartAttemptAt = Date()
        sessionStartedForBlock = payload.sessionActive != true
        if payload.sessionActive == true { phoneSessionKeyWhileRecording = phoneKey }
        startWatchSession()
    }

    private var wristStateURL: URL {
        planCacheURL.deletingLastPathComponent().appendingPathComponent("wrist-training.json")
    }

    private func restoreWristState() {
        guard let data = try? Data(contentsOf: wristStateURL),
              let saved = try? JSONDecoder().decode(WristState.self, from: data) else { return }
        wrist = saved
        stoppedPhoneBlockID = saved.stoppedPhoneBlock
        wristWorkout = saved.draft
        lastWorkout = saved.latest
        if lastWorkout?.healthState == "saving" { lastWorkout?.healthState = "unconfirmed" }
        if let latest = saved.latest {
            if latest.phoneSavePending == true {
                workoutSyncLabel = "待在 iPhone 确认"
            } else if !latest.hasRecordedActivity {
                workoutSyncLabel = latest.run == nil ? "本次未登记训练组" : "本次有氧未产生记录"
            } else {
                workoutSyncLabel = wrist.pending.contains(where: { $0.id == latest.id }) ? "待同步至 iPhone" : "已同步至 iPhone"
            }
        }
    }

    @discardableResult
    private func writeWristState(_ state: WristState) -> Bool {
        do {
            let data = try JSONEncoder().encode(state)
            try FileManager.default.createDirectory(at: wristStateURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: wristStateURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private func persistWristState() {
        if let plan, wristWorkout != nil {
            wristWorkout?.exercises = plan.exercises
            wristWorkout?.distanceKM = distanceKM
            if wristWorkout?.run == .outdoor { wristWorkout?.route = routePoints }
            wrist.currentExerciseID = currentExercise?.id
            wrist.timedSetStart = timedSetStartedAt
            wrist.timedSetDistanceKM = timedSetDistanceKM
            if !isSessionPaused && wrist.pausedAt == nil {
                wrist.restDeadline = isRestPaused ? nil : restEndsAt
                wrist.restPausedRemaining = isRestPaused && restPausedRemainingSeconds > 0 ? restPausedRemainingSeconds : nil
                wrist.restTotal = (isRestPaused || restEndsAt != nil) ? restTotalSeconds : 0
            }
        }
        // 收尾期间（这场已经归档、正在写健康）草稿已经清掉了，这时保存不能再把它写回去：
        // 否则 App 恰好在这时被结束，重启后会恢复出一个「进行中」的幽灵训练，和已归档的那一份同时存在。
        wrist.draft = isFinalizing ? nil : wristWorkout
        wrist.stoppedPhoneBlock = stoppedPhoneBlockID
        if let lastWorkout { wrist.latest = lastWorkout }
        if !writeWristState(wrist) { sessionErrorMessage = "无法保存到手表，请检查存储空间" }
    }

    private func archiveWorkout(_ result: BojiWatchWorkoutResult) -> Bool {
        var state = wrist
        state.draft = nil
        state.latest = result
        state.pending.append(result)
        for event in result.completed { state.partialSides.removeValue(forKey: event.setID) }
        state.restDeadline = nil
        state.restPausedRemaining = nil
        state.restTotal = 0
        state.pausedAt = nil
        state.pausedSeconds = 0
        state.currentExerciseID = nil
        state.timedSetStart = nil
        state.timedSetDistanceKM = nil
        state.recordedPauses = nil
        guard writeWristState(state) else { return false }
        wrist = state
        return true
    }

    private func finishWristArchive(id: UUID, state: String, healthID: UUID?) {
        if let index = wrist.pending.firstIndex(where: { $0.id == id }) {
            wrist.pending[index].healthState = state
            wrist.pending[index].healthWorkoutID = healthID
        }
        guard lastWorkout?.id == id else { return }
        lastWorkout?.healthState = state
        lastWorkout?.healthWorkoutID = healthID
    }

    func retryWorkoutSync() {
        if canRetryLastWorkout { workoutSyncLabel = "待同步至 iPhone" }
        inFlightWorkoutIDs.removeAll()
        flushWorkoutArchives()
        requestTodayPlan()
    }

    private func flushWorkoutArchives() {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        let connection = WCSession.default
        for result in wrist.pending where !inFlightWorkoutIDs.contains(result.id) {
            guard let data = try? JSONEncoder().encode(result) else { continue }
            if data.count > 45_000 {
                let file = FileManager.default.temporaryDirectory.appendingPathComponent("boji-workout-\(result.id.uuidString).json")
                if connection.outstandingFileTransfers.contains(where: { $0.file.fileURL == file }) {
                    inFlightWorkoutIDs.insert(result.id)
                } else if (try? data.write(to: file, options: .atomic)) != nil {
                    connection.transferFile(file, metadata: ["boji_watch_workout_file": true, "resultID": result.id.uuidString])
                    inFlightWorkoutIDs.insert(result.id)
                }
                continue
            }
            let payload: [String: Any] = ["boji_watch_workout_result": data]
            let alreadyQueued = connection.outstandingUserInfoTransfers.contains { $0.userInfo["boji_watch_workout_result"] as? Data == data }
            if !alreadyQueued { connection.transferUserInfo(payload) }
            if connection.isReachable { connection.sendMessage(payload, replyHandler: nil, errorHandler: nil) }
            inFlightWorkoutIDs.insert(result.id)
        }
    }

    private func completeWorkoutSync(id: UUID, discarded: Bool = false) {
        guard wrist.pending.contains(where: { $0.id == id }) else { return }
        wrist.pending.removeAll { $0.id == id }
        inFlightWorkoutIDs.remove(id)
        if lastWorkout?.id == id { workoutSyncLabel = discarded ? "iPhone 已舍弃这场训练，未导入" : "已同步至 iPhone" }
        persistWristState()
    }

    private static func dateKey(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private var planCacheURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("watchPlanCache.json")
    }

    private func cachePlan(_ payload: BojiWatchPlanPayload) {
        guard let data = try? JSONEncoder().encode(payload) else { return }
        try? FileManager.default.createDirectory(at: planCacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: planCacheURL, options: [.atomic])
    }

    /// 手机不在身边时，用上次同步的计划顶上，避免手表一片空白。
    private func cachedPhonePlan() -> BojiWatchPlanPayload? {
        guard let data = try? Data(contentsOf: planCacheURL) else { return nil }
        return try? JSONDecoder().decode(BojiWatchPlanPayload.self, from: data)
    }

    private func loadCachedPlan() {
        guard let payload = cachedPhonePlan() else { return }
        guard Self.isTodayKey(payload.dateKey) else {
            phonePlan = payload
            // 隔天的旧计划不直接当今日计划用，只给一句提示，避免练错。
            statusMessage = "今日计划待同步（上次为 \(payload.dateKey)）"
            return
        }
        applyPlan(payload)
        statusMessage = "已载入本地计划 \(payload.exercises.count) 个动作"
    }

    private static func isTodayKey(_ key: String) -> Bool {
        dateKey(Date()) == key
    }

    private static var storedRestPreAlertSeconds: Int {
        let stored = UserDefaults.standard.object(forKey: "training.rest.preAlertSeconds") as? Int ?? 29
        return min(90, max(5, stored))
    }

    /// 手机同步过来的提前提醒秒数优先；没带就用本机默认 29 秒。
    private var configuredRestPreAlertSeconds: Int {
        let value = plan?.restPreAlertSeconds ?? Self.storedRestPreAlertSeconds
        return min(90, max(5, value))
    }

    private func startElapsedTicker() {
        guard elapsedTimerTask == nil else { return }
        if sessionWallStartAt == nil { sessionWallStartAt = Date() }
        elapsedTimerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self else { return }
                if !self.isSessionPaused, (self.isSessionActive || self.wristWorkout != nil), let start = self.sessionWallStartAt {
                    let wall = Date().timeIntervalSince(start) - self.sessionPausedAccumulated
                    self.elapsedSeconds = max(0, Int(wall.rounded(.down)))
                }
            }
        }
    }

    private func stopElapsedTicker() {
        elapsedTimerTask?.cancel()
        elapsedTimerTask = nil
    }

    /// 体验结束后，如果正式训练仍在进行，把 50Hz 感知接回去。
    private func restoreMainIMUIfNeeded() {
        switchSegmentIfNeeded()
        guard workoutSession != nil, !isSessionPaused else { return }
        guard segmentCardioExercise == nil else { return }
        guard !motionManager.isDeviceMotionActive else { return }
        rebuildDetector()
        start50HzIMU()
    }

    /// HK 会话失败或崩溃后彻底复位，保证还能重新开始下一场。
    private func recoverFromFailedSession() {
        stopLiveHeartRateQuery()
        motionManager.stopDeviceMotionUpdates()
        restTimerTask?.cancel()
        restTimerTask = nil
        restRemainingSeconds = 0
        if wristWorkout == nil {
            stopElapsedTicker()
            elapsedSeconds = 0
            isSessionPaused = false
        }
        isSessionActive = false
        routeLocationManager.stopUpdatingLocation()
        routeNeedsNewAnchor = true
        workoutSession?.end()
        workoutSession = nil
        workoutBuilder = nil
        tryOutOwnedSession = nil
        segmentSwitchTask?.cancel()
        segmentSwitchTask = nil
        currentSegmentKey = nil
        sessionStartedForBlock = false
        energyOffsetKcal = 0
        detectorPhase = .idle
        periodicityScore = 0
        activeSeconds = 0
        statusMessage = wristWorkout == nil ? "训练会话已重置，可重新开始" : "已保留本次训练"
        if wristWorkout != nil {
            sessionErrorMessage = "健康监测已中断，可在训练控制中重新开启。"
            if wristWorkout?.run == .outdoor, !isSessionPaused { startRouteCapture() }
        }
    }

    private func sendEventToPhone(_ event: BojiWatchSetEvent, imuSamples: [BojiSenseMotionSample]) {
        // 跑步不逐条同步组事件，但「结束」要发：手机靠它把跑步占位场次收尾
        // （尤其是什么都没记录、不会有结果回来的那一场）。
        guard shouldSyncLiveEventsToPhone || event.kind == .workoutEndedOnWatch else { return }
        var event = event
        if event.workoutSessionID == nil { event.workoutSessionID = activeLiveSessionID }
        if event.ownerID == nil { event.ownerID = plan?.ownerID }
        if Self.ackRequiredKinds.contains(event.kind) { addToOutbox(event) }
        guard WCSession.isSupported() else {
            enqueuePending(event: event, imuSamples: imuSamples)
            return
        }
        guard WCSession.default.activationState == .activated else {
            enqueuePending(event: event, imuSamples: imuSamples)
            return
        }
        guard let eventData = try? JSONEncoder().encode(event) else { return }
        let durableDict: [String: Any] = ["boji_watch_event": eventData]
        var fullDict = durableDict
        if !imuSamples.isEmpty, let sampleData = try? JSONEncoder().encode(Array(imuSamples.suffix(250))) {
            fullDict["boji_imu_samples"] = sampleData
        }
        let isCritical = event.kind == .confirmedSet
            || event.kind == .adjustedSet
            || event.kind == .workoutStartedOnWatch
            || event.kind == .workoutEndedOnWatch

        if isCritical {
            if WCSession.default.isReachable {
                // 关键记录始终同时入队轻量 transferUserInfo 保底（防止手表垂腕休眠、蓝牙抖动或 iPhone 后台挂起导致 sendMessage 静默丢包）；
                // 手机端按 event.id 严格幂等去重。同时走带回执的 sendMessage 实现毫秒级实时刷新。
                let alreadyQueued = WCSession.default.outstandingUserInfoTransfers.contains {
                    ($0.userInfo["boji_watch_event"] as? Data) == eventData
                }
                if !alreadyQueued {
                    WCSession.default.transferUserInfo(durableDict)
                }
                WCSession.default.sendMessage(fullDict, replyHandler: { _ in }, errorHandler: { _ in })
            } else {
                let alreadyQueued = WCSession.default.outstandingUserInfoTransfers.contains {
                    ($0.userInfo["boji_watch_event"] as? Data) == eventData
                }
                if !alreadyQueued {
                    WCSession.default.transferUserInfo(fullDict)
                }
            }
            return
        }

        if WCSession.default.isReachable {
            WCSession.default.sendMessage(fullDict, replyHandler: { _ in }) { [weak self] _ in
                Task { @MainActor in
                    // The connection can deactivate between the immediate send and its error callback.
                    if WCSession.default.activationState == .activated {
                        WCSession.default.transferUserInfo(fullDict)
                    } else {
                        self?.enqueuePending(event: event, imuSamples: imuSamples)
                    }
                }
            }
        } else {
            // Watch Connectivity owns the queued transfer after activation.
            WCSession.default.transferUserInfo(fullDict)
        }
    }

    private func enqueuePendingRaw(_ dict: [String: Any]) {
        pendingOutbound.append(dict)
        if pendingOutbound.count > 200 {
            pendingOutbound.removeFirst(pendingOutbound.count - 200)
        }
        savePendingOutbound()
    }

    private func enqueuePending(event: BojiWatchSetEvent, imuSamples: [BojiSenseMotionSample]) {
        guard let eventData = try? JSONEncoder().encode(event) else { return }
        var dict: [String: Any] = ["boji_watch_event": eventData]
        if !imuSamples.isEmpty, let sampleData = try? JSONEncoder().encode(Array(imuSamples.suffix(250))) {
            dict["boji_imu_samples"] = sampleData
        }
        enqueuePendingRaw(dict)
    }

    private func flushPendingOutbound() {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        let batch = pendingOutbound
        pendingOutbound.removeAll()
        savePendingOutbound()
        for dict in batch {
            if WCSession.default.activationState != .activated {
                pendingOutbound.append(dict)
                savePendingOutbound()
            } else if let liveStartData = dict["boji_watch_live_start"] as? Data {
                let payload: [String: Any] = ["boji_watch_live_start": liveStartData]
                WCSession.default.transferUserInfo(payload)
                if WCSession.default.isReachable {
                    WCSession.default.sendMessage(payload, replyHandler: { _ in }, errorHandler: { _ in })
                }
            } else if let controlData = dict[BojiWatchControlCommand.messageKey] as? Data {
                let payload: [String: Any] = [BojiWatchControlCommand.messageKey: controlData]
                WCSession.default.transferUserInfo(payload)
                if WCSession.default.isReachable {
                    WCSession.default.sendMessage(payload, replyHandler: nil, errorHandler: nil)
                }
            } else if WCSession.default.isReachable {
                if let eventData = dict["boji_watch_event"] as? Data {
                    WCSession.default.transferUserInfo(["boji_watch_event": eventData])
                }
                WCSession.default.sendMessage(dict, replyHandler: { _ in }) { _ in
                    if WCSession.default.activationState == .activated {
                        WCSession.default.transferUserInfo(dict)
                    }
                }
            } else {
                WCSession.default.transferUserInfo(dict)
            }
        }
    }

    private var pendingURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("pendingEvents.json")
    }

    private func savePendingOutbound() {
        let payload: [[String: String]] = pendingOutbound.compactMap { dict in
            if let liveStartData = dict["boji_watch_live_start"] as? Data {
                return ["live_start": liveStartData.base64EncodedString()]
            }
            if let controlData = dict[BojiWatchControlCommand.messageKey] as? Data {
                return ["control": controlData.base64EncodedString()]
            }
            guard let eventData = dict["boji_watch_event"] as? Data else { return nil }
            var row = ["event": eventData.base64EncodedString()]
            if let samples = dict["boji_imu_samples"] as? Data {
                row["samples"] = samples.base64EncodedString()
            }
            return row
        }
        if let data = try? JSONEncoder().encode(payload) {
            try? FileManager.default.createDirectory(at: pendingURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: pendingURL, options: [.atomic])
        }
    }

    private func loadPendingOutbound() {
        guard let data = try? Data(contentsOf: pendingURL),
              let rows = try? JSONDecoder().decode([[String: String]].self, from: data) else { return }
        pendingOutbound = rows.compactMap { row in
            if let liveStartB64 = row["live_start"], let liveStartData = Data(base64Encoded: liveStartB64) {
                return ["boji_watch_live_start": liveStartData]
            }
            if let controlB64 = row["control"], let controlData = Data(base64Encoded: controlB64) {
                return [BojiWatchControlCommand.messageKey: controlData]
            }
            guard let eventB64 = row["event"], let eventData = Data(base64Encoded: eventB64) else { return nil }
            var dict: [String: Any] = ["boji_watch_event": eventData]
            if let sampleB64 = row["samples"], let sampleData = Data(base64Encoded: sampleB64) {
                dict["boji_imu_samples"] = sampleData
            }
            return dict
        }
    }

    // MARK: - 发件箱：关键事件等 iPhone 回执，没等到就重发

    /// 关键事件进发件箱：收到 iPhone 回执之前定时重发。只留最近 10 分钟 / 最多 60 条。
    private func addToOutbox(_ event: BojiWatchSetEvent) {
        var items = wrist.outbox ?? []
        guard !items.contains(where: { $0.event.id == event.id }) else { return }
        items.append(OutboxItem(event: event))
        let cutoff = Date().addingTimeInterval(-600)
        items.removeAll { $0.sentAt < cutoff }
        if items.count > 60 { items.removeFirst(items.count - 60) }
        wrist.outbox = items
        persistWristState()
        scheduleEventReplay()
    }

    private func scheduleEventReplay() {
        replayTask?.cancel()
        replayTask = nil
        guard !(wrist.outbox ?? []).isEmpty else { return }
        replayTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard let self, !Task.isCancelled else { return }
            self.replayTask = nil
            self.replayUnackedEvents()
        }
    }

    /// iPhone 没回执的关键事件（组完成 / 开练 / 结束）每 6 秒重发一次，最多 8 次。
    /// 只在可达时用 sendMessage 重发；首次发送时已经排了一份可靠投递，不重复排队。
    private func replayUnackedEvents() {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        var items = wrist.outbox ?? []
        let cutoff = Date().addingTimeInterval(-600)
        items.removeAll { $0.sentAt < cutoff || $0.attempts >= 8 }
        wrist.outbox = items
        guard !items.isEmpty else { persistWristState(); return }
        defer { scheduleEventReplay() }
        guard WCSession.default.isReachable else { return }
        for index in items.indices {
            items[index].attempts += 1
            guard let data = try? JSONEncoder().encode(items[index].event) else { continue }
            WCSession.default.sendMessage(["boji_watch_event": data], replyHandler: { _ in }, errorHandler: { _ in })
        }
        wrist.outbox = items
        persistWristState()
    }

    /// iPhone 对某条事件的回执：进了（从发件箱移除），或被拒绝（移除并把原因给用户看）。
    func handlePhoneAck(id: UUID, ok: Bool, reason: String?) {
        let item = (wrist.outbox ?? []).first { $0.event.id == id }
        var items = wrist.outbox ?? []
        items.removeAll { $0.event.id == id }
        wrist.outbox = items
        persistWristState()
        scheduleEventReplay()
        guard !ok else { return }
        let text: String
        if let item {
            switch item.event.kind {
            case .workoutStartedOnWatch: text = "iPhone 没能开始这场训练"
            case .workoutEndedOnWatch: text = "iPhone 没能结束这场训练"
            default: text = "这一组没有在 iPhone 记入"
            }
        } else {
            // 发件箱里没有这条：是「开练消息」的回执，只在这场训练还在进行时才提示。
            guard wristWorkout?.id == id || wristWorkout?.sessionID == id else { return }
            text = "iPhone 没能开始这场训练"
        }
        showWristNotice(reason.map { "\(text)：\($0)" } ?? "\(text)。训练结束后会随整场结果补传")
    }

    /// 这一场遥测对应的手机端场次：手表自己发起时是草稿的场次 id，否则是手机计划里的场次 id。
    /// 手机用它判断这份心率 / 距离是不是当前这场（手表发起的跑步靠它把手机端跑步界面接回来）。
    private var telemetrySessionID: UUID? {
        if let draft = wristWorkout { return draft.sessionID ?? draft.id }
        return plan?.workoutSessionID
    }

    /// 心率 / 距离 / 消耗 / 用时实时发给手机。
    /// 手表自己发起的训练也要发：手机端智能休息的心率、跑步界面的实时数据只有这一个来源。
    /// 原来这里写死了「只有手机发起的训练才发」，所以在手表上点开始训练时手机永远不显示心率。
    private func pushTelemetryToPhone(forceContext: Bool = false) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        // HKHealthStore.authorizationStatus 仅反映写入授权而非读取授权；有心率或体能训练写权限未被明确拒绝时视作可用。
        let hrAuth: Bool = {
            if heartRateBPM > 0 { return true }
            return healthStore.authorizationStatus(for: HKObjectType.workoutType()) != .sharingDenied
        }()
        let payload: [String: Any] = [
            "boji_watch_hr": heartRateBPM,
            "boji_watch_dist_km": distanceKM,
            "boji_watch_kcal": activeEnergyKcal,
            "boji_watch_elapsed": elapsedSeconds,
            "boji_watch_active": isSessionActive,
            "boji_watch_hr_auth": hrAuth,
            "boji_watch_session": telemetrySessionID?.uuidString ?? "",
            // BUILD199：手机端镜像卡片 / 实时活动要区分「暂停」和「没在记录」，并知道这是不是手表自己发起的那一场。
            "boji_watch_paused": isSessionPaused,
            "boji_watch_wrist": wristWorkout != nil
        ]
        if WCSession.default.isReachable {
            WCSession.default.sendMessage(payload, replyHandler: nil, errorHandler: nil)
        } else {
            // 不可达时走 applicationContext（系统只保留最新一份）。节流从 10 秒缩到 3 秒：
            // 原来 10 秒才更新一次，手机端休息页的心率看着像卡住了。
            let now = Date()
            let stateChanged = lastContextActiveState != isSessionActive
            if forceContext || stateChanged || now.timeIntervalSince(lastContextTelemetryAt) >= 3 {
                lastContextTelemetryAt = now
                lastContextActiveState = isSessionActive
                try? WCSession.default.updateApplicationContext(payload)
            }
        }
    }
}

extension WatchWorkoutManager: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in
            self.flushPendingOutbound()
            self.flushWorkoutArchives()
            self.replayUnackedEvents()
            self.requestTodayPlan()
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in
            if session.isReachable {
                self.flushPendingOutbound()
                self.inFlightWorkoutIDs.removeAll()
                self.flushWorkoutArchives()
                self.replayUnackedEvents()
                self.requestTodayPlan()
            }
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        if let data = applicationContext["boji_watch_plan"] as? Data,
           let payload = try? JSONDecoder().decode(BojiWatchPlanPayload.self, from: data) {
            Task { @MainActor in self.applyPlan(payload) }
        }
        if let data = applicationContext["boji_watch_rest"] as? Data,
           let restState = try? JSONDecoder().decode(BojiWatchRestState.self, from: data) {
            Task { @MainActor in self.applyPhoneRestState(restState) }
        }
    }

    nonisolated func session(_ session: WCSession, didReceive file: WCSessionFile) {
        if file.metadata?["boji_q2_model_file"] as? Bool == true {
            let manifestData = file.metadata?["manifest"] as? Data
            let manifest = manifestData.flatMap { try? JSONDecoder().decode(BojiQ2ModelManifest.self, from: $0) }
                ?? BojiQ2ModelManifest.builtinFallback
            let ok = BojiQ2CoreModelRunner.shared.installAndCompileModel(from: file.fileURL, manifest: manifest)
            Task { @MainActor in
                if ok {
                    self.showWristNotice("BOJI Q 模型已更新至 \(manifest.modelVersion)", haptic: .success)
                    WatchQ2ProCollector.shared.broadcastStatus()
                }
            }
            return
        }
        guard file.metadata?["boji_watch_plan_file"] != nil,
              let data = try? Data(contentsOf: file.fileURL),
              let payload = try? JSONDecoder().decode(BojiWatchPlanPayload.self, from: data) else { return }
        Task { @MainActor in self.applyPlan(payload) }
    }

    nonisolated func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        if fileTransfer.file.metadata?["boji_q2_capture_file"] as? Bool == true {
            if error == nil {
                try? FileManager.default.removeItem(at: fileTransfer.file.fileURL)
            }
            return
        }
        guard let raw = fileTransfer.file.metadata?["resultID"] as? String, let id = UUID(uuidString: raw) else { return }
        try? FileManager.default.removeItem(at: fileTransfer.file.fileURL)
        if error != nil { Task { @MainActor in self.inFlightWorkoutIDs.remove(id) } }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        acceptWorkoutReceipt(userInfo)
        acceptControlCommand(userInfo)
        if let data = userInfo[BojiQ2CollectorControlMessage.messageKey] as? Data,
           let cmd = try? JSONDecoder().decode(BojiQ2CollectorControlMessage.self, from: data) {
            Task { @MainActor in WatchQ2ProCollector.shared.handleControlMessage(cmd) }
        }
    }

    /// BUILD199：iPhone 发来的训练控制指令（舍弃 / 暂停 / 继续 / 结束）。
    private nonisolated func acceptControlCommand(_ payload: [String: Any]) {
        guard let data = payload[BojiWatchControlCommand.messageKey] as? Data,
              let command = try? JSONDecoder().decode(BojiWatchControlCommand.self, from: data) else { return }
        Task { @MainActor in self.handleControlCommand(command) }
    }

    private nonisolated func acceptWorkoutReceipt(_ payload: [String: Any]) {
        // iPhone 对关键事件（组完成 / 开练 / 结束）的回执。
        if let raw = payload["boji_watch_ack_id"] as? String, let id = UUID(uuidString: raw),
           let ok = payload["boji_watch_ack_ok"] as? Bool {
            let reason = payload["boji_watch_ack_reason"] as? String
            Task { @MainActor in self.handlePhoneAck(id: id, ok: ok, reason: reason) }
        } else if let raw = payload["boji_watch_workout_ack"] as? String, let id = UUID(uuidString: raw) {
            // BUILD199：手机已经舍弃了这场训练时也回执成功（带 discarded），手表删掉待同步副本，不再一直「待同步」。
            let discarded = payload["boji_watch_workout_discarded"] as? String == "1"
            Task { @MainActor in self.completeWorkoutSync(id: id, discarded: discarded) }
        } else if let raw = payload["boji_watch_workout_issue_id"] as? String, let id = UUID(uuidString: raw),
                  let issue = payload["boji_watch_workout_issue"] as? String {
            Task { @MainActor in
                guard self.lastWorkout?.id == id, self.canRetryLastWorkout else { return }
                self.workoutSyncLabel = issue
            }
        }
    }

    /// 同步手机发起的 3-2-1 训前倒计时：按手机传来的精确 GO 墙钟时间对齐节拍。
    func startRemoteCountdown(goAt: Date) {
        guard !hasWorkout, !isFinalizing else { return }
        let totalLeft = goAt.timeIntervalSinceNow
        guard totalLeft > 0.15, totalLeft < 10 else { return }
        remoteCountdownTask?.cancel()
        remoteCountdownGo = false
        remoteCountdownTask = Task { @MainActor [weak self] in
            guard let self else { return }
            var lastShown = -1
            while !Task.isCancelled {
                let left = goAt.timeIntervalSinceNow
                if left <= 0 { break }
                let step = min(3, max(1, Int(ceil(left / 0.9))))
                if step != lastShown {
                    lastShown = step
                    self.remoteCountdownSeconds = step
                    WKInterfaceDevice.current().play(.click)
                }
                try? await Task.sleep(for: .milliseconds(60))
            }
            guard !Task.isCancelled else { return }
            self.remoteCountdownSeconds = nil
            self.remoteCountdownGo = true
            WKInterfaceDevice.current().play(.start)
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            self.remoteCountdownGo = false
            self.remoteCountdownTask = nil
        }
    }

    func cancelRemoteCountdown() {
        remoteCountdownTask?.cancel()
        remoteCountdownTask = nil
        if remoteCountdownSeconds != nil { remoteCountdownSeconds = nil }
        if remoteCountdownGo { remoteCountdownGo = false }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        acceptWorkoutReceipt(message)
        acceptControlCommand(message)
        if message["boji_watch_countdown_cancel"] as? Bool == true {
            Task { @MainActor in self.cancelRemoteCountdown() }
        }
        if let goEpoch = message["boji_watch_countdown_go_at"] as? TimeInterval {
            let goAt = Date(timeIntervalSince1970: goEpoch)
            Task { @MainActor in self.startRemoteCountdown(goAt: goAt) }
        }
        if let data = message["boji_watch_plan"] as? Data,
           let payload = try? JSONDecoder().decode(BojiWatchPlanPayload.self, from: data) {
            Task { @MainActor in self.applyPlan(payload) }
        }
        if let data = message["boji_watch_rest"] as? Data,
           let restState = try? JSONDecoder().decode(BojiWatchRestState.self, from: data) {
            Task { @MainActor in self.applyPhoneRestState(restState) }
        }
        if let data = message["boji_watch_tryout"] as? Data,
           let tryOut = try? JSONDecoder().decode(BojiWatchTryOutMessage.self, from: data) {
            Task { @MainActor in self.handleTryOutMessage(tryOut) }
        }
        if let data = message[BojiQ2CollectorControlMessage.messageKey] as? Data,
           let cmd = try? JSONDecoder().decode(BojiQ2CollectorControlMessage.self, from: data) {
            Task { @MainActor in WatchQ2ProCollector.shared.handleControlMessage(cmd) }
        }
    }
}

extension WatchWorkoutManager: HKWorkoutSessionDelegate, HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState, from fromState: HKWorkoutSessionState, date: Date) {
        let sessionID = ObjectIdentifier(workoutSession)
        Task { @MainActor in
            // BUILD170：切段时旧一段的「已结束」回调会晚到，不能把新一段的状态改成未开始。
            guard self.workoutSession.map { ObjectIdentifier($0) } == sessionID else { return }
            switch toState {
            case .running:
                if let pausedAt = self.sessionPausedAt, date < pausedAt { return }
                if self.isSessionPaused { self.resumeWatchSession(updateHealth: false, at: date) }
                self.isSessionActive = true
                self.sessionErrorMessage = nil
            case .paused:
                self.pauseWatchSession(updateHealth: false, at: date)
            case .ended, .stopped:
                self.isSessionActive = false
                self.isSessionPaused = false
                self.stopLiveHeartRateQuery()
                self.motionManager.stopDeviceMotionUpdates()
                if self.wristWorkout == nil { self.stopElapsedTicker() }
                self.routeLocationManager.stopUpdatingLocation()
                self.routeNeedsNewAnchor = true
                self.workoutSession = nil
                self.workoutBuilder = nil
                self.currentSegmentKey = nil
                if self.wristWorkout != nil { self.sessionErrorMessage = "健康监测已中断，可在训练控制中重新开启。" }
            case .notStarted, .prepared:
                break
            @unknown default:
                break
            }
        }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        let sessionID = ObjectIdentifier(workoutSession)
        Task { @MainActor in
            guard self.workoutSession.map { ObjectIdentifier($0) } == sessionID else { return }
            self.recoverFromFailedSession()
        }
    }

    nonisolated func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
        var latestHR: Int?
        var latestDistKM: Double?
        var latestEnergy: Double?
        if let hrType = HKQuantityType.quantityType(forIdentifier: .heartRate),
           let stats = workoutBuilder.statistics(for: hrType),
           let bpm = stats.mostRecentQuantity()?.doubleValue(for: HKUnit.count().unitDivided(by: .minute())),
           bpm > 0 {
            latestHR = Int(bpm.rounded())
        }
        if let distType = Self.distanceType(for: workoutBuilder.workoutConfiguration.activityType),
           collectedTypes.contains(distType),
           let meters = workoutBuilder.statistics(for: distType)?.sumQuantity()?.doubleValue(for: .meter()) {
            latestDistKM = max(0, meters / 1000.0)
        }
        if let energyType = HKQuantityType.quantityType(forIdentifier: .activeEnergyBurned),
           collectedTypes.contains(energyType),
           let stats = workoutBuilder.statistics(for: energyType),
           let kcal = stats.sumQuantity()?.doubleValue(for: .kilocalorie()) {
            latestEnergy = max(0, kcal)
        }
        guard latestHR != nil || latestDistKM != nil || latestEnergy != nil else { return }
        let builderID = ObjectIdentifier(workoutBuilder)
        let updatedHeart = collectedTypes.contains(where: { $0.identifier == HKQuantityTypeIdentifier.heartRate.rawValue })
        Task { @MainActor in
            // 只采用当前这一段的数据；消耗加上前面几段的累计，距离只算当前这一段（有氧页显示的是这段的距离）。
            guard self.workoutBuilder.map { ObjectIdentifier($0) } == builderID else { return }
            if let latestHR {
                self.heartRateBPM = latestHR
                if updatedHeart {
                    self.heartHistory = Array((self.heartHistory + [latestHR]).suffix(14))
                }
            }
            if let latestDistKM {
                self.distanceKM = self.wristWorkout?.run == .outdoor ? max(self.distanceKM, latestDistKM) : latestDistKM
            }
            if let latestEnergy { self.activeEnergyKcal = self.energyOffsetKcal + latestEnergy }
            self.pushTelemetryToPhone()
        }
    }

    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}

    /// BUILD199：iPhone 通过镜像会话发来的控制指令（watchOS 10+）。和 WatchConnectivity 那一路按 id 去重。
    @available(watchOS 10.0, *)
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didReceiveDataFromRemoteWorkoutSession data: [Data]) {
        let commands = data.compactMap { try? JSONDecoder().decode(BojiWatchControlCommand.self, from: $0) }
        guard !commands.isEmpty else { return }
        Task { @MainActor in
            for command in commands { self.handleControlCommand(command) }
        }
    }
}

extension WatchWorkoutManager: CLLocationManagerDelegate {
    private func refreshLocationAuthorizationState() {
        switch routeLocationManager.authorizationStatus {
        case .denied, .restricted:
            locationDenied = true
            locationStatusMessage = "未开启定位权限，户外跑仅计时间与消耗，请在手表设置中开启定位"
        case .authorizedWhenInUse, .authorizedAlways, .notDetermined:
            locationDenied = false
            locationStatusMessage = nil
        @unknown default:
            break
        }
    }

    private func startRouteCapture() {
        refreshLocationAuthorizationState()
        switch routeLocationManager.authorizationStatus {
        case .notDetermined: routeLocationManager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways: routeLocationManager.startUpdatingLocation()
        default: break
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            self.refreshLocationAuthorizationState()
            guard self.wristWorkout?.run == .outdoor, !self.isSessionPaused else { return }
            if self.routeLocationManager.authorizationStatus == .authorizedWhenInUse
                || self.routeLocationManager.authorizationStatus == .authorizedAlways {
                self.routeLocationManager.startUpdatingLocation()
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let points = locations.filter { (0...35).contains($0.horizontalAccuracy) }.map {
            BojiWatchRoutePoint(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude,
                altitude: $0.altitude, timestamp: $0.timestamp, distanceKM: 0)
        }
        Task { @MainActor in self.recordRoutePoints(points) }
    }

    private func recordRoutePoints(_ points: [BojiWatchRoutePoint]) {
        guard let workout = wristWorkout, workout.run == .outdoor, !isSessionPaused, !isFinalizing else { return }
        for var point in points where point.timestamp >= workout.startedAt && point.timestamp.timeIntervalSinceNow > -60 {
            guard CLLocationCoordinate2DIsValid(CLLocationCoordinate2D(latitude: point.latitude, longitude: point.longitude)),
                  point.altitude.isFinite else { continue }
            if let previous = routePoints.last {
                let seconds = point.timestamp.timeIntervalSince(previous.timestamp)
                guard seconds > 0 else { continue }
                if !routeNeedsNewAnchor {
                    let meters = CLLocation(latitude: point.latitude, longitude: point.longitude)
                        .distance(from: CLLocation(latitude: previous.latitude, longitude: previous.longitude))
                    guard meters >= 5, meters / seconds < 13 else { continue }
                    gpsDistanceKM += meters / 1000
                }
            }
            routeNeedsNewAnchor = false
            point.distanceKM = gpsDistanceKM
            point.activeSeconds = max(0, point.timestamp.timeIntervalSince(workout.startedAt) - sessionPausedAccumulated)
            routePoints.append(point)
        }
        distanceKM = max(distanceKM, gpsDistanceKM)
        if Date().timeIntervalSince(lastRoutePersistence) >= 15 {
            lastRoutePersistence = Date()
            persistWristState()
        }
    }
}

// MARK: - v17 Progress Heatmap & Watch-Local HealthKit Overview

extension WatchWorkoutManager {
    struct SetHeatCell: Identifiable {
        let id: String
        let exerciseIndex: Int
        let setIndex: Int
        let isCompleted: Bool
        let isCurrent: Bool
        let intensity: Double
    }

    var isCardioOnlySession: Bool {
        if wristWorkout?.run != nil { return true }
        if plan?.activeBlock != nil && wristWorkout == nil { return true }
        if let exercises = plan?.exercises, !exercises.isEmpty, exercises.allSatisfy(\.isCardio) { return true }
        return false
    }

    var activeSessionTitle: String {
        if let title = wristWorkout?.title, !title.isEmpty { return title }
        if let block = plan?.activeBlock { return block.name }
        return "今日训练"
    }

    var completedExerciseCount: Int {
        (plan?.exercises ?? []).filter { $0.targetSets > 0 && $0.completedSets >= $0.targetSets }.count
    }

    private var currentSessionCompletedEvents: [BojiWatchSetEvent] {
        if let draft = wristWorkout {
            return draft.completed
        }
        guard let plan else { return [] }
        return wrist.remoteSets.filter {
            $0.dateKey == plan.dateKey && $0.workoutSessionID == plan.workoutSessionID
        }
    }

    var totalCompletedReps: Int {
        let events = currentSessionCompletedEvents
        if !events.isEmpty {
            return events.reduce(0) { $0 + max(0, $1.reps) }
        }
        return (plan?.exercises ?? []).reduce(0) { sum, ex in
            guard ex.durationSeconds == nil && !ex.isCardio else { return sum }
            return sum + max(0, ex.completedSets) * max(0, ex.targetReps)
        }
    }

    var setHeatCells: [SetHeatCell] {
        let exercises = plan?.exercises ?? []
        guard !exercises.isEmpty else { return [] }
        let grouped = Dictionary(grouping: currentSessionCompletedEvents, by: \.exerciseID)
            .mapValues { $0.sorted { $0.createdAt < $1.createdAt } }

        var rawVolumes: [(exIdx: Int, setIdx: Int, done: Bool, current: Bool, vol: Double)] = []
        var maxVol = 1.0

        for (exIdx, ex) in exercises.enumerated() {
            let count = max(0, ex.targetSets)
            let exEvents = grouped[ex.id] ?? []
            for s in 0..<count {
                let done = s < ex.completedSets
                let current = exIdx == selectedIndex && s == ex.completedSets && !done
                var vol = 0.0
                if done {
                    let perSideFactor = ex.isPerSideBasis ? 2.0 : 1.0
                    if s < exEvents.count {
                        let ev = exEvents[s]
                        if let side = ev.actualTarget, side.isSplit {
                            let lv = (side.leftCompleted == true ? (side.leftWeight ?? 0) * Double(max(0, side.leftReps ?? 0)) : 0)
                            let rv = (side.rightCompleted == true ? (side.rightWeight ?? 0) * Double(max(0, side.rightReps ?? 0)) : 0)
                            vol = max(1.0, lv + rv)
                        } else {
                            let w = ev.weight > 0 ? ev.weight : 1.0
                            let r = Double(max(1, ev.reps > 0 ? ev.reps : (ev.durationSeconds ?? 1)))
                            vol = w * r * (ev.weight > 0 ? perSideFactor : 1.0)
                        }
                    } else {
                        let w = ex.targetWeight > 0 ? ex.targetWeight : 1.0
                        let r = Double(max(1, ex.targetReps > 0 ? ex.targetReps : (ex.durationSeconds ?? 1)))
                        vol = w * r * (ex.targetWeight > 0 ? perSideFactor : 1.0)
                    }
                    if vol > maxVol { maxVol = vol }
                }
                rawVolumes.append((exIdx, s, done, current, vol))
            }
        }

        return rawVolumes.map { item in
            let intensity = item.done ? max(0.32, min(1.0, item.vol / maxVol)) : 0
            return SetHeatCell(
                id: "\(item.exIdx)-\(item.setIdx)",
                exerciseIndex: item.exIdx,
                setIndex: item.setIdx,
                isCompleted: item.done,
                isCurrent: item.current,
                intensity: intensity
            )
        }
    }

    var effectiveLocalStepsToday: Int? {
        localHealthDateKey == Self.todayKey() ? localStepsToday : nil
    }

    var effectiveLocalTodayHourlySteps: [Double] {
        localHealthDateKey == Self.todayKey() ? localTodayHourlySteps : []
    }

    var effectiveLocalYesterdayHourlySteps: [Double] {
        localHealthDateKey == Self.todayKey() ? localYesterdayHourlySteps : []
    }

    var effectiveLocalSleepMinutes: Int? {
        localHealthDateKey == Self.todayKey() ? localSleepMinutes : nil
    }

    var effectiveLocalHealthUpdatedAt: Date? {
        localHealthDateKey == Self.todayKey() ? localHealthUpdatedAt : nil
    }

    func refreshLocalHealthOverview() {
        let todayKey = Self.todayKey()
        if localHealthDateKey != todayKey {
            localStepsToday = nil
            localTodayHourlySteps = []
            localYesterdayHourlySteps = []
            localSleepMinutes = nil
            localHealthUpdatedAt = nil
            localHealthDateKey = todayKey
        }
        guard HKHealthStore.isHealthDataAvailable(), !isLoadingLocalHealth else { return }
        let requestDateKey = todayKey
        isLoadingLocalHealth = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isLoadingLocalHealth = false }
            var readTypes: Set<HKObjectType> = []
            if let stepsType = HKObjectType.quantityType(forIdentifier: .stepCount) { readTypes.insert(stepsType) }
            if let sleepType = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) { readTypes.insert(sleepType) }
            guard !readTypes.isEmpty else { return }
            _ = try? await self.healthStore.requestAuthorization(toShare: [], read: readTypes)

            async let stepsTask = self.fetchLocalHourlySteps()
            async let sleepTask = self.fetchLocalSleepMinutes()
            let (stepsData, sleepMins) = await (stepsTask, sleepTask)

            // P2-03：跨零点返回的旧日期查询结果不写入新日期缓存。
            guard Self.todayKey() == requestDateKey else { return }
            self.localHealthDateKey = requestDateKey
            if let stepsData {
                self.localStepsToday = stepsData.todayTotal
                self.localTodayHourlySteps = stepsData.todayCumulative
                self.localYesterdayHourlySteps = stepsData.yesterdayCumulative
            } else {
                self.localStepsToday = nil
                self.localTodayHourlySteps = []
                self.localYesterdayHourlySteps = []
            }
            self.localSleepMinutes = sleepMins
            if stepsData?.todayTotal != nil || sleepMins != nil {
                self.localHealthUpdatedAt = Date()
            } else {
                self.localHealthUpdatedAt = nil
            }
        }
    }

    private func fetchLocalHourlySteps() async -> (todayTotal: Int?, todayCumulative: [Double], yesterdayCumulative: [Double])? {
        guard let stepType = HKQuantityType.quantityType(forIdentifier: .stepCount) else { return nil }
        let calendar = Calendar.current
        let now = Date()
        let startOfToday = calendar.startOfDay(for: now)
        guard let startOfYesterday = calendar.date(byAdding: .day, value: -1, to: startOfToday) else { return nil }
        let currentHour = max(0, min(23, calendar.component(.hour, from: now)))
        let predicate = HKQuery.predicateForSamples(withStart: startOfYesterday, end: now, options: .strictStartDate)

        return await withCheckedContinuation { continuation in
            let query = HKStatisticsCollectionQuery(
                quantityType: stepType,
                quantitySamplePredicate: predicate,
                options: .cumulativeSum,
                anchorDate: startOfYesterday,
                intervalComponents: DateComponents(hour: 1)
            )
            query.initialResultsHandler = { _, results, _ in
                guard let results else {
                    continuation.resume(returning: nil)
                    return
                }
                var yesterdayHourly = Array(repeating: 0.0, count: 24)
                var todayHourly = Array(repeating: 0.0, count: currentHour + 1)
                var hasTodaySamples = false
                var hasYesterdaySamples = false
                results.enumerateStatistics(from: startOfYesterday, to: now) { stat, _ in
                    guard let sum = stat.sumQuantity() else { return }
                    let val = sum.doubleValue(for: .count())
                    guard val > 0 else { return }
                    let hour = calendar.component(.hour, from: stat.startDate)
                    if stat.startDate < startOfToday {
                        if (0..<24).contains(hour) {
                            yesterdayHourly[hour] += val
                            hasYesterdaySamples = true
                        }
                    } else if (0...currentHour).contains(hour) {
                        todayHourly[hour] += val
                        hasTodaySamples = true
                    }
                }
                // P2-03：HealthKit 读取未授权或当天无样本时 sumQuantity 全为 nil，不得生成假 0 覆盖 iPhone 步数。
                guard hasTodaySamples || hasYesterdaySamples else {
                    continuation.resume(returning: nil)
                    return
                }
                var yCum: [Double] = []
                if hasYesterdaySamples {
                    var yRun = 0.0
                    for v in yesterdayHourly {
                        yRun += v
                        yCum.append(yRun)
                    }
                }
                var tCum: [Double] = []
                var tRun = 0.0
                if hasTodaySamples {
                    for v in todayHourly {
                        tRun += v
                        tCum.append(tRun)
                    }
                }
                continuation.resume(returning: (hasTodaySamples ? Int(tRun.rounded()) : nil, tCum, yCum))
            }
            self.healthStore.execute(query)
        }
    }

    private func fetchLocalSleepMinutes() async -> Int? {
        guard let sleepType = HKCategoryType.categoryType(forIdentifier: .sleepAnalysis) else { return nil }
        let calendar = Calendar.current
        let now = Date()
        let startOfToday = calendar.startOfDay(for: now)
        guard let windowStart = calendar.date(byAdding: .hour, value: -6, to: startOfToday),
              let windowEnd = calendar.date(byAdding: .hour, value: 14, to: startOfToday) else { return nil }
        let predicate = HKQuery.predicateForSamples(withStart: windowStart, end: min(now, windowEnd), options: [])
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)

        return await withCheckedContinuation { continuation in
            let query = HKSampleQuery(sampleType: sleepType, predicate: predicate, limit: HKObjectQueryNoLimit, sortDescriptors: [sort]) { _, samples, _ in
                guard let categorySamples = samples as? [HKCategorySample] else {
                    continuation.resume(returning: nil)
                    return
                }
                let asleepValues: Set<Int> = [
                    HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue,
                    HKCategoryValueSleepAnalysis.asleepCore.rawValue,
                    HKCategoryValueSleepAnalysis.asleepDeep.rawValue,
                    HKCategoryValueSleepAnalysis.asleepREM.rawValue
                ]
                let intervals = categorySamples
                    .filter { asleepValues.contains($0.value) && $0.endDate > $0.startDate }
                    .map { ($0.startDate, $0.endDate) }
                    .sorted { $0.0 < $1.0 }
                guard !intervals.isEmpty else {
                    continuation.resume(returning: nil)
                    return
                }
                var merged: [(Date, Date)] = []
                for span in intervals {
                    if let last = merged.last, span.0 <= last.1 {
                        merged[merged.count - 1].1 = max(last.1, span.1)
                    } else {
                        merged.append(span)
                    }
                }
                let totalSeconds = merged.reduce(0.0) { $0 + $1.1.timeIntervalSince($1.0) }
                let mins = Int((totalSeconds / 60.0).rounded())
                continuation.resume(returning: mins > 0 ? mins : nil)
            }
            self.healthStore.execute(query)
        }
    }
}

// MARK: - BUILD199：舍弃、双端控制指令与训练镜像

extension WatchWorkoutManager {
    /// 结束确认里的「舍弃本次训练」：结束会话、不写入健康、不回传结果，并通知 iPhone 一起舍弃这一场。
    func discardCurrentWorkout() {
        guard !isFinalizing else { return }
        if wristWorkout != nil {
            discardWristWorkout(notifyPhone: true)
            return
        }
        // 手机发起、手表在记录的那一场：让手机舍弃，手表这边立刻放弃自己的记录。手机计时的有氧段不在这里处理。
        guard let current = plan, current.activeBlock == nil else { return }
        if let sid = current.workoutSessionID {
            noteDiscard(sid, at: Date())
            sendControlToPhone(.discard, sessionID: sid, dateKey: current.dateKey, ownerID: current.ownerID)
        }
        watchEndedSessionKey = current.sessionKey ?? current.dateKey
        phoneSessionKeyWhileRecording = nil
        if workoutSession != nil { abandonWatchSession() }
        wrist.remoteSets.removeAll { $0.dateKey == current.dateKey && $0.workoutSessionID == current.workoutSessionID }
        cancelRestCountdown()
        pendingConfirm = nil
        pendingQueue.removeAll()
        queuedConfirmationCount = 0
        persistWristState()
        statusMessage = "已舍弃本次训练，手表没有写入健康"
        showWristNotice(statusMessage, haptic: .click)
    }

    /// 丢弃手表自己发起的这一场：结束健康会话但不保存，清掉草稿与待发事件。notifyPhone == false 表示是手机先舍弃的。
    func discardWristWorkout(notifyPhone: Bool) {
        guard let draft = wristWorkout, !isFinalizing else { return }
        let phoneSessionID = draft.sessionID ?? draft.id
        let now = Date()
        noteDiscard(phoneSessionID, at: now)
        if phoneSessionID != draft.id { noteDiscard(draft.id, at: now) }
        if notifyPhone {
            sendControlToPhone(.discard, sessionID: phoneSessionID, dateKey: draft.dateKey, ownerID: draft.ownerID)
        }
        let endedKey = plan?.sessionKey ?? plan?.dateKey
        // 这一场还没收到回执的关键事件不再重发；万一已经归档了同一场，也一起删掉。
        wrist.outbox = (wrist.outbox ?? []).filter { $0.event.workoutSessionID != phoneSessionID }
        wrist.pending.removeAll { $0.id == draft.id }
        inFlightWorkoutIDs.remove(draft.id)
        routeLocationManager.stopUpdatingLocation()
        routePoints.removeAll()
        gpsDistanceKM = 0
        routeNeedsNewAnchor = true
        locationDenied = false
        locationStatusMessage = nil
        abandonWatchSession()
        wristWorkout = nil
        wrist.draft = nil
        wrist.pausedAt = nil
        wrist.pausedSeconds = 0
        wrist.recordedPauses = nil
        wrist.restDeadline = nil
        wrist.restPausedRemaining = nil
        wrist.restTotal = 0
        wrist.currentExerciseID = nil
        wrist.timedSetStart = nil
        wrist.timedSetDistanceKM = nil
        for event in draft.completed { wrist.partialSides.removeValue(forKey: event.setID) }
        sides = nil
        timedSetStartedAt = nil
        timedSetDistanceKM = nil
        isRestPaused = false
        restPausedRemainingSeconds = 0
        restRemainingSeconds = 0
        restTotalSeconds = 0
        locallyConsumedSetIDs.removeAll()
        lastExerciseWeight.removeAll()
        userAdjustedCarry.removeAll()
        lastSetFinishedAtByExercise.removeAll()
        remoteStartConfiguration = nil
        watchEndedSessionKey = endedKey
        planFinished = false
        plan = phonePlan
        persistWristState()
        scheduleEventReplay()
        statusMessage = notifyPhone ? "已舍弃本次训练，没有写入健康" : "iPhone 已舍弃本次训练，手表没有写入健康"
        showWristNotice(statusMessage, haptic: .click)
        if let phonePlan { applyPlan(phonePlan) }
    }

    /// 执行一条控制指令。按 id 去重；指令早于这一场的开始时间（上一场留下的）一律不执行。
    func handleControlCommand(_ command: BojiWatchControlCommand) {
        guard !handledControlIDs.contains(command.id) else { return }
        handledControlIDs.append(command.id)
        if handledControlIDs.count > 60 { handledControlIDs.removeFirst(handledControlIDs.count - 60) }
        if command.kind == .discard, let sid = command.sessionID { noteDiscard(sid, at: command.createdAt) }
        let wristID = wristPhoneSessionID
        let phoneLedID = wristWorkout == nil ? plan?.workoutSessionID : nil
        let targetsCurrent = command.sessionID == nil || command.sessionID == wristID || command.sessionID == phoneLedID
        guard targetsCurrent else { return }
        // 允许 2 秒时钟误差；比这一场开始还早的指令属于上一场（今日计划舍弃后再开，场次 id 不变）。
        let startedAt = wristWorkout?.startedAt ?? sessionWallStartAt ?? .distantPast
        guard command.createdAt >= startedAt.addingTimeInterval(-2) else { return }
        // 暂停 / 继续只认 10 分钟内的指令：手表长时间离线后才收到的旧暂停没有意义。
        let fresh = Date().timeIntervalSince(command.createdAt) < 600
        switch command.kind {
        case .discard:
            if wristWorkout != nil {
                // 系统里的体能会话还没接回来时先只记下标记，settleLaunchSession 之后会丢弃。
                if launchSessionSettled { discardWristWorkout(notifyPhone: false) }
            } else if workoutSession != nil, plan?.activeBlock == nil {
                phoneSessionKeyWhileRecording = nil
                abandonWatchSession()
            }
        case .pause:
            // 晚到的重复指令：在它之后用户已经继续过，就不再暂停。
            guard fresh, wristWorkout != nil, hasWorkout, !isSessionPaused, !isFinalizing,
                  command.createdAt > lastLocalResumeAt else { return }
            pauseWatchSession()
        case .resume:
            // 晚到的重复指令：在它之后用户又暂停了，就不再继续。
            guard fresh, wristWorkout != nil, isSessionPaused, !isFinalizing,
                  sessionPausedAt.map({ command.createdAt > $0 }) ?? true else { return }
            resumeWatchSession()
        case .end:
            guard wristWorkout != nil, !isFinalizing else { return }
            finishWorkoutSession(notifyPhone: true)
        }
    }

    /// 发一条控制指令给 iPhone：可达时 sendMessage 即时送达，同时 transferUserInfo 保底；链路没激活就先落盘排队。
    func sendControlToPhone(_ kind: BojiWatchControlCommand.Kind, sessionID: UUID?, dateKey: String, ownerID: Int?) {
        let command = BojiWatchControlCommand(kind: kind, sessionID: sessionID, dateKey: dateKey, ownerID: ownerID)
        guard WCSession.isSupported(), let data = try? JSONEncoder().encode(command) else { return }
        let payload: [String: Any] = [BojiWatchControlCommand.messageKey: data]
        guard WCSession.default.activationState == .activated else {
            enqueuePendingRaw(payload)
            return
        }
        WCSession.default.transferUserInfo(payload)
        if WCSession.default.isReachable {
            WCSession.default.sendMessage(payload, replyHandler: nil, errorHandler: nil)
        }
    }

    /// watchOS 10+：把手表自己发起的训练镜像到 iPhone。系统会在后台拉起 iPhone App 并交给它这场训练，
    /// iPhone 据此显示锁屏 / 灵动岛实时活动（手机 App 没打开也一样）。失败不影响手表记录，WatchConnectivity 照常通知手机。
    func startMirroringIfAvailable(_ session: HKWorkoutSession) {
        if #available(watchOS 10.0, *) {
            Task { @MainActor in
                do { try await session.startMirroringToCompanionDevice() } catch { }
            }
        }
    }

    // MARK: 舍弃标记

    func loadDiscardMarks() {
        guard let raw = UserDefaults.standard.dictionary(forKey: Self.discardMarksKey) else { return }
        let cutoff = Date().addingTimeInterval(-2 * 86_400)
        var marks: [UUID: Date] = [:]
        for (key, value) in raw {
            guard let id = UUID(uuidString: key), let seconds = value as? Double else { continue }
            let at = Date(timeIntervalSince1970: seconds)
            if at > cutoff { marks[id] = at }
        }
        discardMarks = marks
    }

    private func saveDiscardMarks() {
        let cutoff = Date().addingTimeInterval(-2 * 86_400)
        var marks = discardMarks.filter { $0.value > cutoff }
        if marks.count > 40 {
            let kept = marks.sorted { $0.value > $1.value }.prefix(40)
            marks = [:]
            for item in kept { marks[item.key] = item.value }
        }
        discardMarks = marks
        var raw: [String: Double] = [:]
        for (id, at) in marks { raw[id.uuidString] = at.timeIntervalSince1970 }
        UserDefaults.standard.set(raw, forKey: Self.discardMarksKey)
    }

    func noteDiscard(_ id: UUID, at: Date) {
        if let existing = discardMarks[id], existing >= at { return }
        discardMarks[id] = at
        saveDiscardMarks()
    }

    func mergeDiscardMarks(_ marks: [BojiWatchDiscardMark]?) {
        guard let marks, !marks.isEmpty else { return }
        var changed = false
        for mark in marks where (discardMarks[mark.sessionID] ?? .distantPast) < mark.at {
            discardMarks[mark.sessionID] = mark.at
            changed = true
        }
        if changed { saveDiscardMarks() }
    }

    /// 这一场（按它的开始时间）是否已被舍弃。舍弃时间早于开始时间说明是同一个场次 id 上一次的舍弃，不算。
    func isDiscarded(_ id: UUID?, startedAt: Date?) -> Bool {
        guard let id else { return false }
        return BojiWatchDiscardMark.covers(discardedAt: discardMarks[id], startedAt: startedAt)
    }

    /// 这份手机计划是不是在它的场次被舍弃之前生成的。舍弃之后、新计划到达之前，旧计划不能把训练「复活」。
    func predatesDiscard(_ payload: BojiWatchPlanPayload?) -> Bool {
        guard let payload, let id = payload.workoutSessionID, let at = discardMarks[id] else { return false }
        return payload.updatedAt <= at
    }

    /// BUILD213 #1：这份手机计划是不是在手表结束并保存这一场之前生成的（多给 2 秒时钟误差）。
    /// 是的话它里面的「进行中」已经过时，不能把训练界面重新打开。
    func predatesFinish(_ payload: BojiWatchPlanPayload?) -> Bool {
        guard let payload, let id = payload.workoutSessionID, let at = finishMarks[id] else { return false }
        return payload.updatedAt <= at.addingTimeInterval(2)
    }

    private func noteFinish(_ id: UUID, at: Date) {
        finishMarks[id] = at
        if finishMarks.count > 20, let oldest = finishMarks.min(by: { $0.value < $1.value })?.key {
            finishMarks.removeValue(forKey: oldest)
        }
    }

    /// BUILD213 #6：息屏时用系统计时文字显示总用时（息屏也能按秒走）。暂停中或还没开始时返回 nil。
    var elapsedAnchorDate: Date? {
        // 和训练页的用时同一个算法（startElapsedTicker）：墙钟 − 开始时间 − 累计暂停。
        guard let start = sessionWallStartAt, !isSessionPaused, isSessionActive || wristWorkout != nil else { return nil }
        return start.addingTimeInterval(sessionPausedAccumulated)
    }

    /// BUILD213 #6：组间休息的结束时刻（休息暂停时为 nil）。
    var restDeadlineDate: Date? {
        isRestPaused ? nil : restEndsAt
    }
}

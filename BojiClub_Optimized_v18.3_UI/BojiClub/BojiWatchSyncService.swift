import Foundation
import WatchConnectivity
import HealthKit
import UIKit
import UserNotifications
#if canImport(ActivityKit)
import ActivityKit
#endif

extension Notification.Name {
    static let bojiWatchSkippedRest = Notification.Name("boji.watch.skippedRest")
    static let bojiWatchCommittedSet = Notification.Name("boji.watch.committedSet")
    static let bojiWatchUpdatedRest = Notification.Name("boji.watch.updatedRest")
    static let bojiWatchWorkoutDidStart = Notification.Name("boji.watch.workoutDidStart")
    static let bojiWatchWorkoutDidFinish = Notification.Name("boji.watch.workoutDidFinish")
    /// BUILD199：一场训练被舍弃（iPhone 上或手表上点了舍弃）。训练页据此收起。
    static let bojiWatchWorkoutDiscarded = Notification.Name("boji.watch.workoutDiscarded")
}

/// Phase 2：iOS <-> Apple Watch 实时训练同步控制器（WatchConnectivity）。
@MainActor
final class BojiWatchSyncService: NSObject, ObservableObject, WCSessionDelegate {
    @Published var autoDetectEnabled: Bool {
        didSet { UserDefaults.standard.set(autoDetectEnabled, forKey: "boji.sense.watch.autoDetect") }
    }
    @Published var genericFallbackEnabled: Bool {
        didSet { UserDefaults.standard.set(genericFallbackEnabled, forKey: "boji.sense.watch.genericFallback") }
    }
    /// BUILD178e：手机开始训练时自动拉起手表训练，默认开。
    @Published var autoLaunchWatchWorkout: Bool {
        didSet { UserDefaults.standard.set(autoLaunchWatchWorkout, forKey: "boji.sense.watch.autoLaunch") }
    }

    @Published private(set) var isSupported = WCSession.isSupported()
    @Published private(set) var isPaired = false
    @Published private(set) var isWatchAppInstalled = false
    @Published private(set) var isReachable = false
    /// BUILD184 #2：WCSession 激活完成之前 `isPaired` 恒为 false，
    /// 状态点在此之前统一显示「检测中」，避免先闪一下「未配对」再变色。
    @Published private(set) var activationCompleted = false
    @Published private(set) var lastSyncedAt: Date?
    @Published private(set) var lastAutoEvent: BojiWatchSetEvent?
    @Published private(set) var syncedExerciseCount = 0
    @Published private(set) var liveHeartRateBPM: Int = 0
    @Published private(set) var liveDistanceKM: Double = 0
    @Published private(set) var liveActiveEnergyKcal: Double = 0
    @Published private(set) var liveElapsedSeconds: Int = 0
    @Published private(set) var liveTelemetryUpdatedAt: Date?
    /// 最近一次收到手表活跃遥测的时间（不随单段有氧结束重置，避免健康写入查重误判）。
    private(set) var lastWatchActivityAt: Date?
    @Published private(set) var watchSessionRunning = false
    /// BUILD199：手表那一场当前是不是暂停中（旧版手表不带，按 false）。
    @Published private(set) var watchSessionPaused = false
    /// 最近一份实时遥测属于手表上的哪一场（手表自己发起的训练才带；旧版手表不带就是 nil）。
    private(set) var liveWatchSessionID: UUID?
    @Published private(set) var watchHeartRateAuthorized: Bool? = nil
    @Published private(set) var tryOutMessage: BojiWatchTryOutMessage?
    /// BUILD178i：手表上主动结束记录的时间（手机训练还在进行时，训练页可据此提示）。
    @Published private(set) var watchEndedEarlyAt: Date?
    /// BUILD178i：拉起手表训练失败的原因（手表没戴、锁定、不在附近）。
    @Published private(set) var watchLaunchNotice: String?

    private weak var boundStore: AppStore?
    private weak var boundAirPods: BojiAirPodsMotionService?
    private weak var boundFlywheel: BojiIMUFlywheelStore?
    private var resolvedStore: AppStore { boundStore ?? BojiAppModel.shared.store }
    private var resolvedAirPods: BojiAirPodsMotionService { boundAirPods ?? BojiAppModel.shared.airpods }
    private var resolvedFlywheel: BojiIMUFlywheelStore { boundFlywheel ?? BojiAppModel.shared.imuFlywheel }
    private var syncedDateKey = ""
    private var lastSyncedDate: Date?
    private var processedEventIDs: [UUID] = []
    private var processedLiveStartIDs: Set<UUID> = []
    /// BUILD181：去重表按账号隔离，避免 A 账号的记录占用 B 账号的判重窗口、加速最老记录淘汰。
    private var processedEventIDsKey: String {
        "boji.sense.watch.processedEventIDs.\(resolvedStore.editingAccountID ?? 0)"
    }
    private var loadedProcessedOwner: Int?
    private var loadedPendingFromDisk = false
    private var isFlushingUnresolved = false
    private var pendingRetryTask: Task<Void, Never>?
    private var pendingRetryAttempts = 0
    /// 正在补处理的那一批（开练草稿 / 组事件）的 id。这一批里没处理成功、被重新暂存的，不算新到的，不清零重试计数。
    private var flushingIDs: Set<UUID> = []
    /// 暂存事件的重试间隔（秒）。三轮都用完还处理不了的组事件，会给手表回一句「暂时没记上」。
    private static let pendingRetryDelays: [Double] = [1.5, 4.0, 10.0]
    /// 已经提示过「暂时没记上」的组事件，同一个只提示一次。
    private var nackedEventIDs: Set<UUID> = []
    /// 需要 iPhone 回执的事件：组完成 / 调整、开练、结束。手表收不到回执会定时重发。
    private static let ackRequiredKinds: Set<BojiWatchSetEvent.Kind> = [
        .confirmedSet, .adjustedSet, .workoutStartedOnWatch, .workoutEndedOnWatch
    ]
    /// 拉起手表失败后待重试的那一场：开练后 10 分钟内，链路恢复或手机回到前台时再试。
    private var pendingWatchLaunch: (identity: String, date: Date, startedAt: Date)?
    private var lastWatchLaunchAttemptAt = Date.distantPast
    private struct PersistedInboundEvent: Codable {
        let event: BojiWatchSetEvent
        let samples: [BojiSenseMotionSample]
    }
    private var pendingInbound: [(event: BojiWatchSetEvent, samples: [BojiSenseMotionSample])] = []
    private var pendingLiveStarts: [BojiWatchWorkoutResult] = []
    private var pendingInboundURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("watchPendingInbound.json")
    }
    private var pendingLiveStartsURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("watchPendingLiveStarts.json")
    }
    private func legacyPendingInboundURL(owner: Int) -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("watchPendingInbound.\(owner).json")
    }
    /// 手机锁屏/后台收到手表完成训练时暂存结算路由，解锁回到前台立即弹出训练完成页。
    @Published var pendingWatchFinishRoute: (dateKey: String, sessionID: UUID?, ownerID: Int)?
    /// BUILD170：手机上正在计时的有氧 / 跑步段，随计划一起发给手表。
    @Published private(set) var activeBlock: BojiWatchActiveBlock?
    private var activeBlockDateKey: String?
    private var activeBlockForceLaunch = false
    /// BUILD178e：用于「手机开始训练 → 自动拉起手表训练」。
    private let healthStore = HKHealthStore()
    private let launchedKey = "boji.watch.launchedWorkouts"
    /// v13 #2：合并写入 WCSession applicationContext，避免计划包与休息状态互相覆盖。
    private var lastPlanContextData: Data?
    private var pendingLargePlan: (data: Data, dateKey: String)?
    private var lastRestContextData: Data?
    private var lastKnownRestTotalSeconds: Int = 60
    /// v17 P1-02：按场次记录最后应用的休息控制事件时刻，防止 WatchConnectivity 断连重连后队列旧暂停/旧跳过事件倒挂覆盖最新状态。
    private var lastAppliedWatchRestEventAt: (sessionID: UUID?, dateKey: String, at: Date)?
    /// BUILD199：在 iPhone 或手表上被舍弃的场次（场次 id 小写 → 舍弃时间），保留 2 天。
    /// 随计划下发给手表；手表晚到的整场结果 / 组事件 / 开练消息据此丢弃，不会把舍弃的训练又导回来。
    private var discardLedger: [String: Date] = [:]
    private let discardLedgerKey = "boji.watch.discardLedger.v1"
    /// 当天被删除的场次第一次出现在删除列表里的时间（只在内存里，给手表的舍弃标记用一个稳定时间）。
    private var deletedSessionFirstSeen: [String: Date] = [:]
    /// 手表发来的控制指令（舍弃）：按 id 去重；账号还没就绪时先暂存。
    private var handledControlIDs: [UUID] = []
    private var pendingControls: [BojiWatchControlCommand] = []
    private let pendingControlsKey = "boji.watch.pendingControls.v1"

    override init() {
        self.autoDetectEnabled = UserDefaults.standard.object(forKey: "boji.sense.watch.autoDetect") as? Bool ?? true
        self.genericFallbackEnabled = UserDefaults.standard.object(forKey: "boji.sense.watch.genericFallback") as? Bool ?? false
        self.autoLaunchWatchWorkout = UserDefaults.standard.object(forKey: "boji.sense.watch.autoLaunch") as? Bool ?? true
        super.init()
        loadDiscardLedger()
        loadPendingControls()
        // BUILD181：去重表改在 bind(store:) 时按账号加载（init 时还没有账号上下文）。
        if WCSession.isSupported() {
            let session = WCSession.default
            session.delegate = self
            session.activate()
            refreshSessionFlags(session)
        }
    }

    @discardableResult
    func sendTryOutRequest(id: UUID, exerciseName: String, family: BojiMotionFamily, targetReps: Int) -> Bool {
        guard WCSession.isSupported() else { return false }
        let session = WCSession.default
        refreshSessionFlags(session)
        guard session.activationState == .activated, session.isReachable else { return false }
        let message = BojiWatchTryOutMessage(
            id: id,
            stage: .request,
            exerciseName: exerciseName,
            family: family,
            targetReps: targetReps
        )
        guard let data = try? JSONEncoder().encode(message) else { return false }
        session.sendMessage(["boji_watch_tryout": data], replyHandler: nil, errorHandler: nil)
        return true
    }

    func cancelTryOut(id: UUID) {
        guard WCSession.isSupported(), WCSession.default.isReachable else { return }
        let message = BojiWatchTryOutMessage(
            id: id,
            stage: .cancelled,
            exerciseName: "",
            family: .pushPress,
            targetReps: 0
        )
        guard let data = try? JSONEncoder().encode(message) else { return }
        WCSession.default.sendMessage(["boji_watch_tryout": data], replyHandler: nil, errorHandler: nil)
    }

    func bind(store: AppStore, airpods: BojiAirPodsMotionService, flywheel: BojiIMUFlywheelStore) {
        self.boundStore = store
        self.boundAirPods = airpods
        self.boundFlywheel = flywheel
        reloadProcessedEventsIfNeeded()
        flushUnresolvedEvents()
    }

    /// BUILD181：账号切换时重新加载对应账号的去重表，避免串号。
    private func reloadProcessedEventsIfNeeded() {
        let owner = resolvedStore.editingAccountID
        if !loadedPendingFromDisk {
            loadedPendingFromDisk = true
            loadPendingInboundFromDisk(forOwner: owner)
            loadPendingLiveStartsFromDisk()
        } else if let owner, loadedProcessedOwner != owner {
            loadLegacyPendingInboundIfPresent(owner: owner)
        }
        guard loadedProcessedOwner != owner else { return }
        loadedProcessedOwner = owner
        if let raw = UserDefaults.standard.array(forKey: processedEventIDsKey) as? [String] {
            processedEventIDs = raw.compactMap(UUID.init(uuidString:))
        } else {
            processedEventIDs = []
        }
    }

    private func savePendingInboundToDisk() {
        let url = pendingInboundURL
        if pendingInbound.isEmpty {
            try? FileManager.default.removeItem(at: url)
            return
        }
        let rows = pendingInbound.map { PersistedInboundEvent(event: $0.event, samples: $0.samples) }
        if let data = try? JSONEncoder().encode(rows) {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: [.atomic])
        }
    }

    private func loadLegacyPendingInboundIfPresent(owner: Int) {
        let legacyURL = legacyPendingInboundURL(owner: owner)
        guard let data = try? Data(contentsOf: legacyURL),
              let rows = try? JSONDecoder().decode([PersistedInboundEvent].self, from: data) else { return }
        for row in rows where !pendingInbound.contains(where: { $0.event.id == row.event.id }) {
            pendingInbound.append((event: row.event, samples: row.samples))
        }
        try? FileManager.default.removeItem(at: legacyURL)
        savePendingInboundToDisk()
    }

    private func loadPendingInboundFromDisk(forOwner owner: Int?) {
        if let data = try? Data(contentsOf: pendingInboundURL),
           let rows = try? JSONDecoder().decode([PersistedInboundEvent].self, from: data) {
            for row in rows where !pendingInbound.contains(where: { $0.event.id == row.event.id }) {
                pendingInbound.append((event: row.event, samples: row.samples))
            }
        }
        loadLegacyPendingInboundIfPresent(owner: 0)
        if let owner, owner != 0 {
            loadLegacyPendingInboundIfPresent(owner: owner)
        }
    }

    private func savePendingLiveStartsToDisk() {
        let url = pendingLiveStartsURL
        if pendingLiveStarts.isEmpty {
            try? FileManager.default.removeItem(at: url)
            return
        }
        if let data = try? JSONEncoder().encode(pendingLiveStarts) {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: [.atomic])
        }
    }

    private func loadPendingLiveStartsFromDisk() {
        guard let data = try? Data(contentsOf: pendingLiveStartsURL),
              let rows = try? JSONDecoder().decode([BojiWatchWorkoutResult].self, from: data) else { return }
        for row in rows where !pendingLiveStarts.contains(where: { $0.id == row.id }) {
            pendingLiveStarts.append(row)
        }
    }

    private func retainPendingLiveStart(_ draft: BojiWatchWorkoutResult) {
        if !pendingLiveStarts.contains(where: { $0.id == draft.id }) {
            pendingLiveStarts.append(draft)
            if pendingLiveStarts.count > 8 {
                pendingLiveStarts.removeFirst(pendingLiveStarts.count - 8)
            }
            savePendingLiveStartsToDisk()
        }
        if !flushingIDs.contains(draft.id) { pendingRetryAttempts = 0 }
        schedulePendingRetryIfNeeded()
    }

    private func schedulePendingRetryIfNeeded() {
        guard (!pendingInbound.isEmpty || !pendingLiveStarts.isEmpty), pendingRetryTask == nil else { return }
        let delays = Self.pendingRetryDelays
        guard pendingRetryAttempts < delays.count else { return }
        let delay = delays[pendingRetryAttempts]
        pendingRetryAttempts += 1
        pendingRetryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled else { return }
            self.pendingRetryTask = nil
            self.flushUnresolvedEvents()
        }
    }

    /// 数据就绪后补处理暂存的开练草稿与组完成事件。App 激活、账号就绪、云同步完成、计划同步、收到开练消息、绑定 store 时都会调用。
    func flushUnresolvedEvents() {
        guard !isFlushingUnresolved else { return }
        reloadProcessedEventsIfNeeded()
        // BUILD199：账号就绪前收到的手表「舍弃」指令，现在补处理。
        if !pendingControls.isEmpty, resolvedStore.editingAccountID != nil {
            let controls = pendingControls
            pendingControls = []
            savePendingControls()
            for command in controls { handleWatchControl(command) }
        }
        guard !pendingLiveStarts.isEmpty || !pendingInbound.isEmpty else { return }
        let store = resolvedStore
        guard let activeOwner = store.editingAccountID else {
            // 没有登录账号：事件只能留着等登录后再处理，但重试照样要走完；走完还处理不了就告诉手表。
            // 原来这里直接返回，重试永远走不到头，手表会一直干等回执。
            schedulePendingRetryIfNeeded()
            nackStuckSetEvents()
            return
        }
        isFlushingUnresolved = true
        defer { isFlushingUnresolved = false }

        let cutoff = Date().addingTimeInterval(-86_400)
        if !pendingLiveStarts.isEmpty {
            let validStarts = pendingLiveStarts.filter { $0.startedAt >= cutoff }
            let toProcess = validStarts.filter { $0.ownerID == nil || $0.ownerID == activeOwner }
            let remaining = validStarts.filter { $0.ownerID != nil && $0.ownerID != activeOwner }
            pendingLiveStarts = remaining
            savePendingLiveStartsToDisk()
            flushingIDs = Set(toProcess.map { $0.id })
            for draft in toProcess {
                receiveWatchLiveStart(draft)
            }
            flushingIDs = []
        }

        if !pendingInbound.isEmpty {
            let validEvents = pendingInbound.filter { $0.event.createdAt >= cutoff }
            let toProcess = validEvents.filter { $0.event.ownerID == nil || $0.event.ownerID == activeOwner }
            let remaining = validEvents.filter { $0.event.ownerID != nil && $0.event.ownerID != activeOwner }
            pendingInbound = remaining
            savePendingInboundToDisk()
            flushingIDs = Set(toProcess.map { $0.event.id })
            for item in toProcess {
                handleIncomingEvent(item.event, imuSamples: item.samples)
            }
            flushingIDs = []
        }
        nackStuckSetEvents()
    }

    /// 三轮重试（约 15 秒）都用完还处理不了的组事件：告诉手表这一组暂时没记上，别让它一直等回执。
    /// 事件仍留在暂存里，之后账号 / 计划就绪时还会再试；同一个事件只提示一次。
    /// 计数在「排定下一次重试」时就加一，所以还必须等最后一个重试定时器也触发过，否则会提前一轮提示。
    private func nackStuckSetEvents() {
        guard pendingRetryAttempts >= Self.pendingRetryDelays.count, pendingRetryTask == nil else { return }
        for item in pendingInbound
        where (item.event.kind == .confirmedSet || item.event.kind == .adjustedSet)
            && !nackedEventIDs.contains(item.event.id) {
            nackedEventIDs.insert(item.event.id)
            sendEventAck(id: item.event.id, ok: false,
                         reason: "iPhone 暂时没能记入这一组（账号或训练还没准备好），训练结束后会随整场结果补传")
        }
    }

    /// 手机回到前台 / 手表链路恢复时做两件收尾：清掉「已结束但一组都没完成」的空场次；把刚才没拉起成功的那一场再试一次。
    func handleLinkBecameActive() {
        sweepEmptyEndedSessions()
        retryPendingWatchLaunch()
    }

    /// 「已结束、未保存、一组都没完成」的场次：训练页的结束按钮在 0 组时是禁用的，舍弃入口在已结束时又不显示，
    /// 留着就是一个走不出去的训练。结束超过 3 分钟的（给随后就到的整场结果留足时间）自动清掉。
    /// 力量场次只复位、不删除：手表的整场结果可能还在路上（原因见 keepsPlaceholderOnCleanup）。
    func sweepEmptyEndedSessions() {
        let store = resolvedStore
        guard store.editingAccountID != nil else { return }
        let now = Date()
        for offset in [0, -1] {
            guard let date = Calendar.current.date(byAdding: .day, value: offset, to: now) else { continue }
            let day = store.log(for: date)
            for session in day.workoutSessions ?? [] where session.cancelledAt == nil && session.endedAt != nil
                && session.savedAt == nil && now.timeIntervalSince(session.endedAt ?? now) > 180 {
                if store.resolveEmptyEndedSession(session.id, on: date, keepSession: keepsPlaceholderOnCleanup(session.id, day)) {
                    clearFinishRouteIfNeeded(session.id)
                }
            }
        }
    }

    /// 手表结束了一场训练：如果手机上这场一组都没完成，等 45 秒（整场结果一般几秒内就到）再自动清掉。
    /// 力量场次只复位不删除：45 秒过去结果还没到也不代表它不会到，删掉的话晚到的结果就导不进来了。
    /// 跑步占位则直接删掉（原因见 keepsPlaceholderOnCleanup）。
    private func scheduleEmptySessionCleanup(_ sessionID: UUID, on date: Date) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(45))
            guard let self, !Task.isCancelled else { return }
            let store = self.resolvedStore
            let keepSession = self.keepsPlaceholderOnCleanup(sessionID, store.log(for: date))
            if store.resolveEmptyEndedSession(sessionID, on: date, keepSession: keepSession) {
                self.clearFinishRouteIfNeeded(sessionID)
                self.syncPlan(from: store, on: Date())
            }
        }
    }

    /// 按时间触发的空场次清理，这一场是该复位（true）还是该删除（false）。
    /// 力量场次必须复位：手表的整场结果带着场次 id 回来，场次删了结果会被拒；按结果 id 重建的那种又会被云端的删除标记删掉。
    /// 跑步占位可以删：晚到的跑步结果不依赖占位——占位不在时手机按结果自成一场，用的是新 id，碰不到删除标记；
    /// 而只复位的话它会变成一条「没开始」的占位，之后没有任何路径再清它。
    private func keepsPlaceholderOnCleanup(_ sessionID: UUID, _ day: DayLog) -> Bool {
        !day.exercises.contains { $0.workoutSessionID == sessionID && $0.sets.contains { $0.runTrackID != nil } }
    }

    /// 这场已经被清掉了，就不该再弹它的完成页。
    private func clearFinishRouteIfNeeded(_ sessionID: UUID) {
        if pendingWatchFinishRoute?.sessionID == sessionID { pendingWatchFinishRoute = nil }
    }

    /// 清空陈旧实时遥测，避免下一场有氧把上一场残留的 liveActiveEnergyKcal 误当成起点基线。
    func resetLiveTelemetry() {
        liveHeartRateBPM = 0
        liveDistanceKM = 0
        liveActiveEnergyKcal = 0
        liveElapsedSeconds = 0
        liveTelemetryUpdatedAt = nil
        liveWatchSessionID = nil
        watchSessionRunning = false
        watchSessionPaused = false
        watchLaunchNotice = nil
    }

    /// BUILD170：全屏有氧 / 跑步开始计时时传入这一段，结束或放弃时传 nil。会立即同步一次计划。
    func setActiveBlock(_ block: BojiWatchActiveBlock?, store: AppStore?, date: Date, forceLaunchWatch: Bool = false) {
        if block == nil, activeBlock == nil { return }
        if block?.id != activeBlock?.id {
            resetLiveTelemetry()
        }
        let previousBlockDate = activeBlockDateKey
        activeBlock = block
        activeBlockDateKey = block == nil ? nil : ClubDates.key(date)
        activeBlockForceLaunch = block != nil && forceLaunchWatch
        if let store = store ?? boundStore {
            // A block that started yesterday must still deliver its end to the watch.
            syncPlan(from: store, on: date, endingBlock: block == nil && previousBlockDate == ClubDates.key(date))
        }
        if block == nil {
            resetLiveTelemetry()
        }
    }

    func syncPlan(from store: AppStore, on date: Date, endingBlock: Bool = false) {
        self.boundStore = store
        BojiQ1PersonalTemplateStore.shared.bind(owner: store.editingAccountID)
        reloadProcessedEventsIfNeeded()
        flushUnresolvedEvents()
        let dateKey = ClubDates.key(date)
        if !endingBlock, let runningDate = activeBlockDateKey, runningDate != dateKey,
           let activeDate = ClubDates.date(fromKey: runningDate) {
            syncPlan(from: store, on: activeDate)
            return
        }
        let day = store.log(for: date).trainingLog
        // A historic screen can supply an active cardio block, but mere browsing must not replace today's wrist plan.
        let block = activeBlockDateKey == dateKey ? activeBlock : nil
        guard Calendar.current.isDateInToday(date) || block != nil || endingBlock else { return }
        self.lastSyncedDate = date
        self.syncedDateKey = dateKey
        // 手机「结束训练」后必须让手表知道，否则手表会一直停在记录组数界面。
        let savedStrength = day.workoutSavedAt != nil
        let finished = savedStrength && block == nil
        let activeSession = !savedStrength && day.workoutStartedAt != nil && day.workoutEndedAt == nil
        let profile = store.fiveDaySenseProfile
        let defaultRest = UserDefaults.standard.object(forKey: "training.rest.seconds") as? Int ?? 60
        // @AppStorage 默认 true，但没改动过时不会写盘，所以这里用 object 读再兜底 true。
        let smartRestEnabled = UserDefaults.standard.object(forKey: "training.rest.smartEnabled") as? Bool ?? true

        let quality = BojiSenseQualityCenter.shared
        quality.bind(owner: store.editingAccountID)
        let items = watchItems(day.exercises, store: store, date: date, defaultRest: defaultRest,
                              smartRestEnabled: smartRestEnabled, quality: quality)
        syncedExerciseCount = items.count

        let rawDay = store.log(for: date)
        let wristSessionID = rawDay.activeWorkoutSessionID
            ?? (rawDay.workoutSessions?.isEmpty != false ? rawDay.exercises.first?.id : nil)
        let activeSessionObj = rawDay.activeWorkoutSessionID.flatMap { id in
            rawDay.workoutSessions?.first(where: { $0.id == id })
        }
        let sessionPaused = activeSessionObj?.pauseIntervals?.last.map { $0.end == nil } ?? false
        let currentRestEndsAt: Date? = store.editingAccountID.flatMap { owner in
            ClubRestStorage.deadline(owner: owner, date: date, sessionID: rawDay.activeWorkoutSessionID, unfinished: !finished)
        }
        let currentRestPaused: TimeInterval? = store.editingAccountID.flatMap { owner in
            ClubRestStorage.pausedRemaining(owner: owner, date: date, sessionID: rawDay.activeWorkoutSessionID, unfinished: !finished)
        }
        let restActive = !finished && day.workoutEndedAt == nil && currentRestEndsAt.map { $0 > Date() } == true
        let liveRestRem = currentRestEndsAt.map { max(0, Int($0.timeIntervalSinceNow.rounded(.up))) } ?? 0
        let restState = BojiWatchRestState(
            isActive: restActive,
            endsAt: restActive ? currentRestEndsAt : nil,
            startedAt: nil,
            totalSeconds: restActive ? max(liveRestRem, lastKnownRestTotalSeconds) : 0,
            pausedRemaining: (!finished && !restActive) ? currentRestPaused : nil,
            updatedAt: Date(),
            source: "phone",
            workoutSessionID: wristSessionID
        )

        let payload = BojiWatchPlanPayload(
            dateKey: dateKey,
            updatedAt: Date(),
            autoDetectEnabled: autoDetectEnabled,
            genericFallbackEnabled: genericFallbackEnabled,
            restSecondsDefault: defaultRest,
            fiveDayLearnedDays: profile.learnedDays,
            exercises: items,
            restPreAlertSeconds: UserDefaults.standard.object(forKey: "training.rest.preAlertSeconds") as? Int ?? 29,
            sessionFinished: finished,
            sessionActive: activeSession,
            activeBlock: block,
            sessionEnded: block == nil && !savedStrength && day.workoutStartedAt != nil && day.workoutEndedAt != nil,
            sessionKey: day.workoutStartedAt.map { "\(dateKey)/\(rawDay.activeWorkoutSessionID?.uuidString ?? "day")/\(Int($0.timeIntervalSince1970))" },
            sessionPaused: activeSession ? sessionPaused : nil,
            restEndsAt: restActive ? currentRestEndsAt : nil,
            restState: restState,
            ownerID: store.editingAccountID,
            workoutSessionID: wristSessionID,
            templates: watchTemplates(store, date: date, rest: defaultRest, smart: smartRestEnabled, quality: quality),
            healthOverview: watchHealthOverview(owner: store.editingAccountID),
            // 会员状态随计划下发：手表据此提前拦住「手机这边根本记不了」的开练 / 记组，并说明原因。
            writesAllowed: store.memberWritesAllowed,
            // BUILD199：舍弃 / 删除的场次。手表正在记录同一场时会跟着丢弃，并忽略舍弃之前生成的旧计划。
            discardedSessions: discardMarksForWatch(day: rawDay),
            flywheelUploadEnabled: quality.uploadConsent
        )
        // 只有真发出去了才算同步成功，否则界面上的「上次同步」是假的。
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        refreshSessionFlags(session)
        guard session.activationState == .activated,
              session.isPaired,
              session.isWatchAppInstalled,
              let data = try? JSONEncoder().encode(payload) else { return }
        var liveData = data
        if data.count > 45_000 {
            var preview = payload
            preview.templates = nil
            preview.detailsPending = true
            for index in preview.exercises.indices { preview.exercises[index].setTargets = nil }
            guard let compact = try? JSONEncoder().encode(preview) else { return }
            liveData = compact
            sendPlanFile(data, using: session, dateKey: dateKey)
        } else {
            pendingLargePlan = nil
        }
        lastPlanContextData = liveData
        if let restData = try? JSONEncoder().encode(restState) {
            lastRestContextData = restData
        }
        var context: [String: Any] = ["boji_watch_plan": liveData]
        if let restData = lastRestContextData {
            context["boji_watch_rest"] = restData
        }
        if (try? session.updateApplicationContext(context)) != nil { lastSyncedAt = Date() }
        if session.isReachable {
            session.sendMessage(["boji_watch_plan": liveData], replyHandler: nil, errorHandler: nil)
        }
        // 计划先发出去，再拉起手表：手表启动时就能读到今天的动作。
        launchWatchWorkoutIfNeeded(store: store, date: date, day: day, activeSession: activeSession)
    }

    private func sendPlanFile(_ data: Data, using session: WCSession, dateKey: String) {
        if session.outstandingFileTransfers.contains(where: { $0.file.metadata?["boji_watch_plan_file"] != nil }) {
            pendingLargePlan = (data, dateKey)
            return
        }
        let directory = FileManager.default.temporaryDirectory
        let file = directory.appendingPathComponent("boji-watch-plan-\(UUID().uuidString).json")
        do {
            try data.write(to: file, options: .atomic)
            session.transferFile(file, metadata: ["boji_watch_plan_file": dateKey])
        } catch {
            try? FileManager.default.removeItem(at: file)
        }
    }

    private func watchItems(
        _ exercises: [Exercise], store: AppStore, date: Date, defaultRest: Int,
        smartRestEnabled: Bool, quality: BojiSenseQualityCenter,
        includeQ1Templates: Bool = true
    ) -> [BojiWatchExerciseItem] {
        exercises.map { ex in
            let resolution = quality.resolve(ex)
            let uncompleted = ex.sets.filter { !$0.validCompletion }
            let nextIdx = ex.sets.firstIndex(where: { !$0.validCompletion }) ?? max(0, ex.sets.count - 1)
            let nextSet = ex.sets.indices.contains(nextIdx) ? ex.sets[nextIdx] : nil
            let plannedRest = ex.restSeconds ?? defaultRest
            // 手表倒计时和手机按钮用同一个数，不能各算各的。
            let effectiveRest = smartRestEnabled
                ? store.smartRestSuggestion(for: ex, plannedRest: plannedRest)
                : plannedRest
            // v13 #3：解析手表展示重量，避免非自重动作未填计划重量时一律被标成「自重」。
            let resolvedWeight: Double = {
                if let w = nextSet?.effectiveWeight, w > 0 { return w }
                if let prevWorking = ex.sets.last(where: { $0.validCompletion && !$0.isTimedOrCardio && $0.setKind != .warmup && $0.effectiveWeight > 0 }) {
                    return prevWorking.effectiveWeight
                }
                if let prevAny = ex.sets.last(where: { $0.validCompletion && !$0.isTimedOrCardio && $0.effectiveWeight > 0 }) {
                    return prevAny.effectiveWeight
                }
                if let hist = store.lastCompletedSet(matching: ex, before: date), !hist.isTimedOrCardio, hist.effectiveWeight > 0 {
                    return hist.effectiveWeight
                }
                return 0
            }()
            let resolvedReps: Int = {
                if let set = nextSet, set.hasActualEntry, set.effectiveReps > 0 { return set.effectiveReps }
                if let r = nextSet?.reps, r > 0 { return r }
                if let prev = ex.sets.last(where: { $0.validCompletion && !$0.isTimedOrCardio && $0.effectiveReps > 0 }) {
                    return prev.effectiveReps
                }
                return 10
            }()
            let isGenuineBodyweight = ex.loadMode == .bodyweight && !ex.showsWeightInput
            return BojiWatchExerciseItem(
                id: ex.id,
                name: ex.displayName,
                muscle: ex.muscle,
                isCardio: ex.isCardioExercise,
                targetSets: ex.sets.count,
                completedSets: ex.sets.filter(\.validCompletion).count,
                nextSetID: nextSet?.id,
                remainingSetIDs: uncompleted.map(\.id),
                nextSetIndex: nextIdx + 1,
                targetWeight: resolvedWeight,
                targetReps: resolvedReps,
                durationSeconds: nextSet?.durationSeconds,
                restSeconds: effectiveRest,
                motionFamily: BojiMotionFamily.infer(exerciseName: ex.displayName, muscle: ex.muscle, isCardio: ex.isCardioExercise),
                senseTier: resolution.tier,
                repCounterParameters: resolution.parameters,
                q1Template: includeQ1Templates
                    ? BojiQ1PersonalTemplateStore.shared.template(libraryID: ex.libraryID, exerciseName: ex.displayName)
                    : nil,
                isBodyweight: isGenuineBodyweight,
                weightUnitLabel: ex.weightColumnLabel,
                setTargets: ex.sets.map { set in
                    BojiWatchSetTarget(
                        id: set.id, weight: set.id == nextSet?.id ? resolvedWeight : set.effectiveWeight,
                        reps: set.durationSeconds == nil ? max(1, set.effectiveReps) : 0,
                        durationSeconds: set.durationSeconds, kind: set.setKind?.rawValue,
                        leftWeight: set.isSplitSides ? (set.leftWeight ?? set.weight) : nil,
                        leftReps: set.isSplitSides ? (set.leftReps ?? set.reps) : nil,
                        rightWeight: set.isSplitSides ? (set.rightWeight ?? set.weight) : nil,
                        rightReps: set.isSplitSides ? (set.rightReps ?? set.reps) : nil,
                        leftCompleted: set.isSplitSides ? set.leftCompleted : nil,
                        rightCompleted: set.isSplitSides ? set.rightCompleted : nil
                    )
                },
                libraryID: ex.libraryID,
                customID: ex.customExerciseID,
                packID: ex.packID,
                weightUnit: ex.effectiveWeightUnit.rawValue,
                weightBasis: (ex.effectivePerSideLoad || ex.effectiveUnilateral)
                    ? ExerciseWeightBasis.perSide.rawValue
                    : ExerciseWeightBasis.total.rawValue,
                // BUILD213 #2：负重类型带给手表，负重动作在手表上不能直接记 0。
                loadMode: ex.loadMode.rawValue
            )
        }
    }

    private func watchTemplates(_ store: AppStore, date: Date, rest: Int, smart: Bool, quality: BojiSenseQualityCenter) -> [BojiWatchTemplate] {
        guard store.editingAccountID != nil else { return [] }
        var templates: [BojiWatchTemplate] = []
        for pack in store.syncedPlanTemplates() {
            let tag = "pack-" + pack.id.uuidString.lowercased()
            let exercises = BojiPlanPackEngine.exercises(from: BojiPlanPackEngine.movements(from: pack), sessionID: nil, planID: tag)
                .filter { !$0.isCardioExercise }.map { exercise in
                    var item = exercise
                    item.packID = tag
                    return item
                }
            guard !exercises.isEmpty else { continue }
            templates.append(BojiWatchTemplate(id: pack.id, name: pack.draft.title,
                exercises: watchItems(exercises, store: store, date: date, defaultRest: rest, smartRestEnabled: smart, quality: quality, includeQ1Templates: false)))
            if templates.count == 12 { break }
        }
        return templates
    }

    private func watchHealthOverview(owner: Int?) -> BojiWatchHealthOverview? {
        let service = BojiAppModel.shared.health
        let key = ClubDates.key(Date())
        guard owner != nil, service.enabled, let day = service.days[key] else { return nil }
        return BojiWatchHealthOverview(dateKey: key, updatedAt: day.updatedAt,
            steps: day.steps.map { Int($0.value.rounded()) },
            sleepMinutes: day.nightSleep.map { Int(($0.value * 60).rounded()) })
    }

    /// v13 #2：独立高速通道同步组间休息状态（手动开始 / ±时间 / 跳过 / 暂停恢复 / 灵动岛命令 / 心率顺延）。
    func syncRestState(endsAt: Date?, totalSeconds: Int = 0, pausedRemaining: TimeInterval? = nil, source: String = "phone") {
        let now = Date()
        let active = endsAt.map { $0 > now } == true
        let rem = endsAt.map { max(0, Int($0.timeIntervalSince(now).rounded(.up))) } ?? 0
        let resolvedTotal: Int
        if active {
            resolvedTotal = max(rem, totalSeconds > 0 ? totalSeconds : lastKnownRestTotalSeconds)
            lastKnownRestTotalSeconds = resolvedTotal
        } else {
            resolvedTotal = 0
        }
        let state = BojiWatchRestState(
            isActive: active,
            endsAt: active ? endsAt : nil,
            startedAt: active ? now : nil,
            totalSeconds: resolvedTotal,
            pausedRemaining: active ? nil : pausedRemaining,
            updatedAt: now,
            source: source,
            workoutSessionID: lastSyncedDate.flatMap { boundStore?.log(for: $0).activeWorkoutSessionID }
        )
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        refreshSessionFlags(session)
        guard session.activationState == .activated,
              session.isPaired,
              session.isWatchAppInstalled,
              let restData = try? JSONEncoder().encode(state) else { return }
        lastRestContextData = restData
        var context: [String: Any] = ["boji_watch_rest": restData]
        if let planData = lastPlanContextData {
            context["boji_watch_plan"] = planData
        }
        try? session.updateApplicationContext(context)
        if session.isReachable {
            session.sendMessage(["boji_watch_rest": restData], replyHandler: nil, errorHandler: nil)
        }
    }

    private static func cardioActivityType(for rawName: String) -> HKWorkoutActivityType {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        // 爬坡机是室内坡度步行，不再误映射到 .stairClimbing；楼梯机才走 .stairClimbing。
        if name.contains("楼梯") || name.contains("登山机") || (name.contains("登山") && !name.contains("跑")) || name.contains("爬楼") { return .stairClimbing }
        if name.contains("爬坡") || name.contains("快走") || name.contains("健走") || name.contains("步行") { return .walking }
        if name.contains("椭圆") || name.contains("elliptical") { return .elliptical }
        if name.contains("单车") || name.contains("骑行") || name.contains("自行车") || name.contains("bike") || name.contains("cycle") { return .cycling }
        if name.contains("划船") || name.contains("row") { return .rowing }
        if name.contains("滑雪机") || name.contains("skierg") || name.contains("ski erg") || name.contains("ski machine") || (name.contains("滑雪") && !name.contains("滑雪步") && !name.contains("摆举")) { return .crossCountrySkiing }
        if name.contains("跳绳") || name.contains("jumprope") || name.contains("jump rope") || name == "rope" { return .jumpRope }
        if name.contains("泳") || name.contains("swim") { return .swimming }
        if name.contains("跑步") || name.contains("跑台") || name.contains("慢跑") || name.contains("室内跑") || name.contains("户外跑") || name.contains("treadmill") || name.contains("running") || name == "run" {
            return .running
        }
        if name.contains("操") || name.contains("舞") || name.contains("dance") { return .dance }
        return .mixedCardio
    }

    /// BUILD178e：手机这边刚开始训练（或开始了一段有氧）时，用 HealthKit 的 startWatchApp 直接拉起手表训练。
    /// 手表戴在手上、已解锁、在蓝牙范围内时，会自动亮屏进入训练；同一场只拉起一次，手表已经在练会自动忽略。
    private func launchWatchWorkoutIfNeeded(store: AppStore, date: Date, day: DayLog, activeSession: Bool) {
        let block = activeBlockDateKey == ClubDates.key(date) ? activeBlock : nil
        guard (autoLaunchWatchWorkout || (block != nil && activeBlockForceLaunch)),
              HKHealthStore.isHealthDataAvailable(),
              Calendar.current.isDateInToday(date) else { return }
        guard activeSession || block != nil else { return }
        // 只在刚开始的 10 分钟内拉起，避免重开 App 时把已经停掉手表训练的人再拉回去。
        let startedAt = block?.startedAt ?? day.workoutStartedAt ?? Date()
        guard Date().timeIntervalSince(startedAt) < 600 else { return }
        let identity = block.map { "block/" + $0.id.uuidString }
            ?? "session/\(day.activeWorkoutSessionID?.uuidString ?? ClubDates.key(date))/\(Int(startedAt.timeIntervalSince1970))"
        let launched = UserDefaults.standard.stringArray(forKey: launchedKey) ?? []
        if launched.contains(identity) {
            pendingWatchLaunch = nil
            return
        }
        pendingWatchLaunch = (identity, date, startedAt)
        // 失败后至少隔 5 秒再试，不要每次计划同步都去调用系统接口。
        guard Date().timeIntervalSince(lastWatchLaunchAttemptAt) >= 5 else { return }
        lastWatchLaunchAttemptAt = Date()

        let configuration = HKWorkoutConfiguration()
        if let block {
            configuration.activityType = Self.cardioActivityType(for: block.name)
            configuration.locationType = block.outdoor ? .outdoor : .indoor
        } else {
            let allCardio = !day.exercises.isEmpty && day.exercises.allSatisfy(\.isCardioExercise)
            if allCardio, let firstCardio = day.exercises.first(where: { !$0.sets.allSatisfy(\.validCompletion) }) ?? day.exercises.first {
                configuration.activityType = Self.cardioActivityType(for: firstCardio.displayName)
                configuration.locationType = firstCardio.displayName.contains("户外") ? .outdoor : .indoor
            } else {
                configuration.activityType = .traditionalStrengthTraining
                configuration.locationType = .indoor
            }
        }
        if configuration.activityType == .swimming {
            if configuration.locationType == .outdoor {
                configuration.swimmingLocationType = .openWater
            } else {
                configuration.swimmingLocationType = .pool
                configuration.lapLength = HKQuantity(unit: .meter(), doubleValue: 25)
            }
        }
        watchLaunchNotice = nil
        healthStore.startWatchApp(with: configuration) { [weak self] success, error in
            Task { @MainActor in
                guard let self else { return }
                // 成功才记为「已拉起」。原来不管成功失败都先记上，手表那一下没响应，这场训练就再也不会重试。
                guard !success else {
                    self.markWatchLaunched(identity)
                    self.pendingWatchLaunch = nil
                    self.watchLaunchNotice = nil
                    return
                }
                self.watchLaunchNotice = error == nil
                    ? nil
                    : "手表没有自动进入训练（可能没戴、已锁定或不在附近）。连上后会自动重试；也可以抬腕打开薄肌俱乐部。"
            }
        }
    }

    private func markWatchLaunched(_ identity: String) {
        var launched = UserDefaults.standard.stringArray(forKey: launchedKey) ?? []
        guard !launched.contains(identity) else { return }
        launched.append(identity)
        UserDefaults.standard.set(Array(launched.suffix(40)), forKey: launchedKey)
    }

    /// 刚才没拉起成功的那一场再试一次（仍在开练后 10 分钟内）。走一遍完整同步：它会带上最新计划，
    /// 并按同一套条件决定要不要再拉起手表。
    private func retryPendingWatchLaunch() {
        guard let pending = pendingWatchLaunch else { return }
        guard Date().timeIntervalSince(pending.startedAt) < 600 else {
            pendingWatchLaunch = nil
            return
        }
        guard let store = boundStore, Calendar.current.isDateInToday(pending.date) else { return }
        // 跑步 / 有氧段不会开始力量场次（当天的 workoutStartedAt 可能是空的）：只要这一段还在进行就应该重试。
        let blockStillActive = activeBlockDateKey == ClubDates.key(pending.date) && activeBlock != nil
        guard store.log(for: pending.date).trainingLog.workoutStartedAt != nil || blockStillActive else { return }
        syncPlan(from: store, on: pending.date)
    }

    /// 手机开始 3-2-1 训前倒计时时，立即通知手表同步显示 3-2-1 倒计时与触感节拍。
    func sendStartCountdown(goAt: Date, dateKey: String) {
        guard isSupported else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else { return }
        let payload: [String: Any] = [
            "boji_watch_countdown_go_at": goAt.timeIntervalSince1970,
            "boji_watch_countdown_date": dateKey
        ]
        if session.isReachable {
            session.sendMessage(payload, replyHandler: nil, errorHandler: nil)
        }
    }

    /// 手机中途取消 3-2-1 倒计时时，通知手表一并取消。
    func cancelStartCountdown() {
        guard isSupported else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled, session.isReachable else { return }
        session.sendMessage(["boji_watch_countdown_cancel": true], replyHandler: nil, errorHandler: nil)
    }

    /// 处理手表发来的组完成事件（或模拟器本地预览触发的等效事件）。
    func handleIncomingEvent(_ event: BojiWatchSetEvent, imuSamples: [BojiSenseMotionSample] = []) {
        let store = resolvedStore
        let airpods = resolvedAirPods
        let flywheel = resolvedFlywheel
        reloadProcessedEventsIfNeeded()
        if processedEventIDs.contains(event.id) {
            // 重复投递，或手表没等到回执又发了一遍：告诉手表这条已经处理过，别再重发。
            ackEvent(event, ok: true)
            return
        }
        // BUILD199：已舍弃的那一场在舍弃之前产生的事件（迟到 / 重发）：确认收到并丢弃，不再入账。
        if isWatchSessionDiscarded(event.workoutSessionID, startedAt: event.workoutStartedAt ?? event.createdAt) {
            if event.kind == .workoutEndedOnWatch {
                WatchLiveWorkoutCoordinator.shared.watchWorkoutDiscarded(sessionID: event.workoutSessionID)
            }
            ackEvent(event, ok: true)
            return
        }
        // 冷启动或后台唤醒期间账号尚未激活：先落盘暂存，绝不静默丢弃。
        if store.editingAccountID == nil {
            retainUnresolvedEvent(event, imuSamples: imuSamples)
            return
        }
        if let owner = event.ownerID, store.editingAccountID != owner {
            ackEvent(event, ok: false, reason: "iPhone 当前登录的不是这场训练的账号")
            return
        }
        if let id = event.workoutSessionID,
           let date = ClubDates.date(fromKey: event.dateKey) {
            let rawDay = store.log(for: date)
            // 与 syncPlan / WorkoutSessions.initialize 同源：尚未显式建场次的当日计划，其隐式场次 ID 为首个动作 ID。
            let effectiveActiveID = rawDay.activeWorkoutSessionID
                ?? (rawDay.workoutSessions?.isEmpty != false ? rawDay.exercises.first?.id : nil)
            let sessionMatches = (id == effectiveActiveID)
            let isSetEvent = event.kind == .confirmedSet
                || event.kind == .adjustedSet
                || event.kind == .autoDetectedSet
                || event.kind == .rejectedSet
            let setExistsInCurrentTraining = isSetEvent
                && rawDay.trainingLog.exercises.contains(where: { $0.id == event.exerciseID && $0.sets.contains(where: { $0.id == event.setID }) })
            if !sessionMatches && !setExistsInCurrentTraining {
                // A delayed pause or rest change from an earlier workout must not affect the current one.
                if event.kind == .skippedRest || event.kind == .restUpdated
                    || event.kind == .workoutPaused || event.kind == .workoutResumed { return }
                if event.kind == .workoutEndedOnWatch {
                    // 结束的不是手机上的当前场次，没什么可结束的。仍然回执，否则手表会把它当成没送到反复重发。
                    ackEvent(event, ok: true)
                    return
                }
                retainUnresolvedEvent(event, imuSamples: imuSamples)
                return
            }
        }
        // 这几类事件不依赖 DayLog，直接消费，避免因找不到组而被反复暂存。
        if event.kind == .skippedRest || event.kind == .restUpdated || event.kind == .workoutPaused || event.kind == .workoutResumed || event.kind == .workoutEndedOnWatch || event.kind == .workoutStartedOnWatch {
            rememberProcessedEvent(event.id)
            lastAutoEvent = event
            if event.kind == .workoutStartedOnWatch,
               let date = ClubDates.date(fromKey: event.dateKey) {
                store.recordWatchWorkoutStart(at: event.workoutStartedAt ?? event.createdAt, sessionID: event.workoutSessionID, on: date)
                airpods.setWorkoutStandby(true)
                syncPlan(from: store, on: date)
                var startInfo: [String: Any] = ["dateKey": event.dateKey]
                if let sid = event.workoutSessionID ?? store.log(for: date).activeWorkoutSessionID {
                    startInfo["sessionID"] = sid
                }
                NotificationCenter.default.post(name: .bojiWatchWorkoutDidStart, object: nil, userInfo: startInfo)
                // 回执：会员状态没生效、或手机上没能把这场开起来，要告诉手表，不能让它在手表上「看起来开始了」。
                let phoneSessionRunning = store.log(for: date).workoutSessions?.contains(where: {
                    $0.startedAt != nil && $0.endedAt == nil && $0.savedAt == nil && $0.cancelledAt == nil
                }) == true
                if !store.memberWritesAllowed {
                    ackEvent(event, ok: false, reason: "iPhone 当前账号不能记录训练（会员状态未生效）")
                } else if !phoneSessionRunning {
                    ackEvent(event, ok: false, reason: "iPhone 上没能开始这场训练")
                } else {
                    ackEvent(event, ok: true)
                }
            }
            if event.kind == .workoutEndedOnWatch, event.watchRunEnded == true {
                // 手表上发起的跑步结束：不按力量训练那一套收尾（不弹力量完成页，也不去动别的场次）。
                // 手机上没有对应的跑步占位场次时（开练消息没到过）什么都不做，只回执。
                airpods.setWorkoutStandby(false)
                watchEndedEarlyAt = event.createdAt
                // BUILD199：锁屏 / 灵动岛先切到「正在同步结果」，整场结果到了再收尾。
                WatchLiveWorkoutCoordinator.shared.watchWorkoutEnded(sessionID: event.workoutSessionID)
                let date = ClubDates.date(fromKey: event.dateKey) ?? Date()
                if let runID = event.workoutSessionID,
                   store.log(for: date).workoutSessions?.contains(where: { $0.id == runID && $0.cancelledAt == nil }) == true {
                    let finishedSID = store.finishWorkoutFromWatch(sessionID: runID, endedAt: event.createdAt, on: date)
                    if let finishedSID {
                        if event.watchResultWillFollow == true {
                            // 结果马上到：先把占位场次收尾，45 秒后结果还没到再清理。
                            scheduleEmptySessionCleanup(finishedSID, on: date)
                        } else if store.resolveEmptyEndedSession(finishedSID, on: date) {
                            // 这场什么都没记录、不会有结果回来：当场把空占位清掉，不留一个「训练中」。
                            clearFinishRouteIfNeeded(finishedSID)
                        }
                    }
                    if let owner = store.editingAccountID {
                        ClubRestStorage.save(nil, owner: owner, date: date, sessionID: runID)
                        ClubRestStorage.savePaused(nil, owner: owner, date: date, sessionID: runID)
                    }
                    syncPlan(from: store, on: date)
                }
                ackEvent(event, ok: true)
                return
            }
            if event.kind == .workoutEndedOnWatch {
                airpods.setWorkoutStandby(false)
                watchEndedEarlyAt = event.createdAt
                WatchLiveWorkoutCoordinator.shared.watchWorkoutEnded(sessionID: event.workoutSessionID)
                let date = ClubDates.date(fromKey: event.dateKey) ?? Date()
                let finishedSID = store.finishWorkoutFromWatch(sessionID: event.workoutSessionID, endedAt: event.createdAt, on: date)
                // 手表上这场一组都没记就结束了：手机上会留下一个结束不了、也舍弃不了的空场次，稍后自动清掉。
                if let finishedSID { scheduleEmptySessionCleanup(finishedSID, on: date) }
                if let owner = store.editingAccountID {
                    let sid = finishedSID ?? event.workoutSessionID ?? store.log(for: date).activeWorkoutSessionID
                    ClubRestStorage.save(nil, owner: owner, date: date, sessionID: sid)
                    ClubRestStorage.savePaused(nil, owner: owner, date: date, sessionID: sid)
                    pendingWatchFinishRoute = (event.dateKey, sid, owner)
                }
                BojiAppModel.shared.notifications.cancelRestReminder()
                BojiRestAlertEngine.shared.stop()
                TrainingActivityService.shared.end()
                syncPlan(from: store, on: date)
                if let owner = store.editingAccountID {
                    var finishInfo: [String: Any] = ["dateKey": event.dateKey, "ownerID": owner]
                    if let sid = finishedSID ?? event.workoutSessionID ?? store.log(for: date).activeWorkoutSessionID {
                        finishInfo["sessionID"] = sid
                    }
                    NotificationCenter.default.post(name: .bojiWatchWorkoutDidFinish, object: nil, userInfo: finishInfo)
                }
                ackEvent(event, ok: true)
            }
            if event.kind == .skippedRest || event.kind == .restUpdated {
                if let prev = lastAppliedWatchRestEventAt,
                   prev.dateKey == event.dateKey,
                   prev.sessionID == event.workoutSessionID,
                   event.createdAt < prev.at {
                    return
                }
                lastAppliedWatchRestEventAt = (event.workoutSessionID, event.dateKey, event.createdAt)
            }
            if event.kind == .skippedRest {
                if let owner = store.editingAccountID, let date = ClubDates.date(fromKey: event.dateKey) {
                    let sid = store.log(for: date).activeWorkoutSessionID
                    ClubRestStorage.save(nil, owner: owner, date: date, sessionID: sid)
                    ClubRestStorage.savePaused(nil, owner: owner, date: date, sessionID: sid)
                    // BUILD216 #2：收到手表跳过后立即冲刷 applicationContext 里的休息状态与计划快照，
                    // 避免滞留的旧休息上下文回推到手腕导致「闪一下又回到休息页」。
                    syncRestState(endsAt: nil, totalSeconds: 0, pausedRemaining: nil, source: "watch_skip")
                    syncPlan(from: store, on: date)
                }
                BojiAppModel.shared.notifications.cancelRestReminder()
                BojiRestAlertEngine.shared.stop()
                NotificationCenter.default.post(name: .bojiWatchSkippedRest, object: nil, userInfo: ["dateKey": event.dateKey])
                NotificationCenter.default.post(name: .bojiRestDeadlineChangedExternally, object: nil, userInfo: ["source": "watch"])
            }
            if event.kind == .restUpdated {
                if let pausedRem = event.restPausedRemainingSeconds, pausedRem > 0 {
                    let clampedPaused = min(3600, pausedRem)
                    let total = max(clampedPaused, event.restTotalSeconds ?? clampedPaused)
                    if let owner = store.editingAccountID, let date = ClubDates.date(fromKey: event.dateKey) {
                        let sid = store.log(for: date).activeWorkoutSessionID
                        ClubRestStorage.save(nil, owner: owner, date: date, sessionID: sid)
                        ClubRestStorage.savePaused(TimeInterval(clampedPaused), owner: owner, date: date, sessionID: sid)
                        lastKnownRestTotalSeconds = total
                    }
                    BojiAppModel.shared.notifications.cancelRestReminder()
                    BojiRestAlertEngine.shared.stop()
                    let info: [String: Any] = [
                        "dateKey": event.dateKey,
                        "totalSeconds": total,
                        "pausedRemaining": TimeInterval(clampedPaused),
                        "source": "watch"
                    ]
                    NotificationCenter.default.post(name: .bojiWatchUpdatedRest, object: nil, userInfo: info)
                    NotificationCenter.default.post(name: .bojiRestDeadlineChangedExternally, object: nil, userInfo: info)
                } else {
                    let deadline = event.restEndsAt.flatMap { $0 > Date() ? $0 : nil }
                    let total = max(1, event.restTotalSeconds ?? (deadline.map { Int($0.timeIntervalSinceNow.rounded(.up)) } ?? 60))
                    if let owner = store.editingAccountID, let date = ClubDates.date(fromKey: event.dateKey) {
                        let sid = store.log(for: date).activeWorkoutSessionID
                        ClubRestStorage.savePaused(nil, owner: owner, date: date, sessionID: sid)
                        ClubRestStorage.save(deadline, owner: owner, date: date, sessionID: sid)
                        let alertsOn = UserDefaults.standard.object(forKey: "training.rest.alerts") as? Bool ?? true
                        if let deadline, alertsOn {
                            BojiAppModel.shared.notifications.scheduleRestReminder(until: deadline, on: date)
                            BojiAppModel.shared.notifications.scheduleRestPreAlert(until: deadline, plannedSeconds: total, on: date)
                            BojiRestAlertEngine.shared.sync(deadline: deadline, plannedSeconds: total, alertsEnabled: true)
                        } else {
                            BojiAppModel.shared.notifications.cancelRestReminder()
                            BojiRestAlertEngine.shared.stop()
                        }
                        if let deadline { lastKnownRestTotalSeconds = total }
                    }
                    var info: [String: Any] = ["dateKey": event.dateKey, "totalSeconds": total, "source": "watch"]
                    if let deadline { info["deadline"] = deadline }
                    NotificationCenter.default.post(name: .bojiWatchUpdatedRest, object: nil, userInfo: info)
                    NotificationCenter.default.post(name: .bojiRestDeadlineChangedExternally, object: nil, userInfo: info)
                }
            }
            // v28 P1-7：手表暂停/恢复同步到手机端力量训练计时，避免双端计时漂移。
            if (event.kind == .workoutPaused || event.kind == .workoutResumed),
               let date = ClubDates.date(fromKey: event.dateKey) {
                let day = store.log(for: date)
                let session = day.workoutSessions?.first { $0.id == day.activeWorkoutSessionID }
                let lastPause = session?.pauseIntervals?.last
                let lastTransition = lastPause?.end ?? lastPause?.start ?? session?.startedAt
                if lastTransition.map({ event.createdAt >= $0 }) ?? true {
                    _ = store.setWorkoutPaused(event.kind == .workoutPaused, on: date, now: event.createdAt)
                    airpods.setWorkoutStandby(event.kind == .workoutResumed)
                }
            }
            return
        }
        if let freeformName = event.freeformExerciseName,
           !freeformName.isEmpty,
           event.kind == .autoDetectedSet {
            rememberProcessedEvent(event.id)
            lastAutoEvent = event
            airpods.refreshAudioRouteNow()
            airpods.setWorkoutStandby(true)
            BojiVoiceCoach221.shared.announceAutoDetectedSet(
                exerciseName: freeformName,
                canonicalClassRaw: event.freeformCanonicalClass,
                reps: event.detectedReps ?? event.reps,
                durationSeconds: event.durationSeconds
            )
            return
        }
        if let freeformName = event.freeformExerciseName,
           !freeformName.isEmpty,
           (event.kind == .confirmedSet || event.kind == .adjustedSet),
           let date = ClubDates.date(fromKey: event.dateKey),
           store.log(for: date).trainingLog.exercises.first(where: { $0.id == event.exerciseID }) == nil {
            let saved = store.recordFreeformWatchSet(
                exerciseName: freeformName,
                canonicalClass: event.freeformCanonicalClass,
                setID: event.setID,
                weight: event.weight,
                reps: event.reps,
                date: date,
                event: event
            )
            if saved {
                rememberProcessedEvent(event.id)
                ackEvent(event, ok: true)
                let updatedDay = store.log(for: date).trainingLog
                let freeformEx = updatedDay.exercises.first(where: { $0.sets.contains(where: { $0.id == event.setID }) })
                let doneSets = freeformEx?.sets.filter(\.validCompletion).count ?? 1
                let restDefault = UserDefaults.standard.object(forKey: "training.rest.seconds") as? Int ?? 60
                let restSecs = max(0, event.restTotalSeconds ?? restDefault)
                BojiVoiceCoach221.shared.announceSetConfirmed(
                    setID: event.setID,
                    exerciseName: freeformName,
                    completedSetNumber: doneSets,
                    totalSets: 0,
                    restSeconds: restSecs,
                    smartRestReason: nil,
                    isNewPR: false
                )
                syncPlan(from: store, on: date)
                NotificationCenter.default.post(name: .bojiWatchCommittedSet, object: nil, userInfo: ["dateKey": event.dateKey])
            } else {
                ackEvent(event, ok: false, reason: watchWriteFailureReason(store))
            }
            return
        }
        guard let date = ClubDates.date(fromKey: event.dateKey),
              let ex = store.log(for: date).trainingLog.exercises.first(where: { $0.id == event.exerciseID }),
              let set = ex.sets.first(where: { $0.id == event.setID }) else {
            // 后台唤起时计划或手表开练草稿尚未落盘：先暂存，等就绪后补处理。
            // 关键点：不能在确认能处理之前就写进 processedEventIDs，否则这一组永久丢失。
            retainUnresolvedEvent(event, imuSamples: imuSamples)
            return
        }
        // 手表自动判组刚到时先即时刷新一次耳机音频路由，确保锁屏后台期间也能立即通过耳机语音教练播报。
        if event.kind == .autoDetectedSet {
            airpods.refreshAudioRouteNow()
            airpods.setWorkoutStandby(true)
        }
        if event.kind != .confirmedSet && event.kind != .adjustedSet {
            rememberProcessedEvent(event.id)
        }
        lastAutoEvent = event
        // BUILD188 #10：记下这一组识别的结果（识别 / 确认 / 改次数 / 取消），用来统计准确率、个人校准、训练后复核。
        BojiSenseQualityCenter.shared.record(event: event, exercise: ex, plannedReps: set.reps,
                                             owner: store.editingAccountID, samples: imuSamples)

        if let actualInterval = event.restSecondsActual, actualInterval > 0 {
            // 手表给的是「上一组识别完成 → 这一组识别完成」的间隔，里面含做组时间，不能直接当休息。
            // 只有拿到这一组的节拍（秒/次）时才学，减掉做组时间后再按动作存；拿不到就不学，宁可少学也不学错。
            if let tempo = event.tempoSecondsPerRep, tempo > 0, event.reps > 0 {
                let workSeconds = Int((tempo * Double(event.reps)).rounded())
                let restOnly = actualInterval - workSeconds
                if restOnly >= 5 {
                    store.recordRestSecondsActual(restOnly, exerciseName: ex.displayName)
                }
            }
        }

        // 这一组手机上已经记过了（比如重复投递），不必再弹确认或覆盖。
        if !set.shouldApplyWatchResult(event),
           (event.kind == .autoDetectedSet || event.kind == .confirmedSet || event.kind == .adjustedSet) {
            rememberProcessedEvent(event.id)
            airpods.dismissPendingConfirmation(for: event.setID)
            // 这一组手机上已经有了（重复投递 / 手机上先勾了）：回执「已处理」。
            ackEvent(event, ok: true)
            return
        }

        // BUILD221：手表识别到一组时，保留手表原确认交互；耳机端不再弹点头确认门控，改为台湾女声即时语音播报识别结果。
        if event.kind == .autoDetectedSet {
            let spokenReps: Int? = {
                if set.durationSeconds != nil { return nil }
                if let detected = event.detectedReps,
                   (event.repConfidence ?? 0) >= 0.45,
                   (1...60).contains(detected) {
                    return detected
                }
                return event.reps > 0 ? event.reps : nil
            }()
            BojiVoiceCoach221.shared.announceAutoDetectedSet(
                exerciseName: ex.displayName,
                canonicalClassRaw: event.freeformCanonicalClass,
                reps: spokenReps,
                durationSeconds: set.durationSeconds != nil ? (event.durationSeconds ?? set.durationSeconds) : nil
            )
        } else if event.kind == .rejectedSet {
            airpods.dismissPendingConfirmation(for: event.setID)
            flywheel.appendRecord(
                exerciseName: ex.displayName,
                family: .nonExerciseRest,
                labelSource: .falsePositiveNoise,
                reps: 0,
                weight: 0,
                samples: imuSamples,
                detectedReps: event.detectedReps,
                confirmedReps: 0
            )
        } else if event.kind == .confirmedSet || event.kind == .adjustedSet {
            airpods.dismissPendingConfirmation(for: event.setID)
            guard event.reps > 0 || set.durationSeconds != nil else {
                ackEvent(event, ok: false, reason: "次数是 0，这一组没有记入")
                return
            }
            commitConfirmedSet(event: event, in: store, date: date, fallbackSet: set, exerciseName: ex.displayName, samples: imuSamples)
        }
    }

    private func rememberProcessedEvent(_ id: UUID) {
        processedEventIDs.append(id)
        if processedEventIDs.count > 500 {
            processedEventIDs.removeFirst(processedEventIDs.count - 500)
        }
        UserDefaults.standard.set(processedEventIDs.map(\.uuidString), forKey: processedEventIDsKey)
    }

    private func retainUnresolvedEvent(_ event: BojiWatchSetEvent, imuSamples: [BojiSenseMotionSample]) {
        if !pendingInbound.contains(where: { $0.event.id == event.id }) {
            pendingInbound.append((event: event, samples: imuSamples))
            if pendingInbound.count > 40 {
                pendingInbound.removeFirst(pendingInbound.count - 40)
            }
            savePendingInboundToDisk()
            // 这条是这一轮补处理里没成功、被重新暂存的：不算新到的，不清零重试计数。
            // 否则计数永远是 0——「重试三次仍失败」的回执永远发不出去，还会每 1.5 秒空转重试一次。
            if !flushingIDs.contains(event.id) { pendingRetryAttempts = 0 }
        }
        schedulePendingRetryIfNeeded()
    }

    /// 供未配对真机手表时在调试/设置里验证整条“手表识别 -> 8秒点头确认 -> 飞轮采样 -> 休息计时”闭环。
    func simulateWatchAutoDetectedSet(in store: AppStore, date: Date) {
        let day = store.log(for: date).trainingLog
        guard let ex = day.exercises.first(where: { $0.sets.contains(where: { !$0.validCompletion }) }),
              let set = ex.sets.first(where: { !$0.validCompletion }) else { return }
        let family = BojiMotionFamily.infer(exerciseName: ex.displayName, muscle: ex.muscle, isCardio: ex.isCardioExercise)
        let syntheticWave = (0..<120).map { idx in
            let t = Double(idx) / 50.0
            return BojiSenseMotionSample(
                t: t,
                ax: sin(2 * .pi * 0.65 * t) * 0.35,
                ay: sin(2 * .pi * 0.65 * t) * 0.85 - 1.0,
                az: cos(2 * .pi * 0.65 * t) * 0.25,
                gx: cos(2 * .pi * 0.65 * t) * 1.1,
                gy: sin(2 * .pi * 0.65 * t) * 0.5,
                gz: cos(2 * .pi * 0.65 * t) * 0.4
            )
        }
        let event = BojiWatchSetEvent(
            kind: .autoDetectedSet,
            dateKey: ClubDates.key(date),
            exerciseID: ex.id,
            setID: set.id,
            reps: max(1, set.reps),
            weight: set.weight,
            durationSeconds: set.durationSeconds,
            confidence: 0.88,
            detectedFamily: family
        )
        handleIncomingEvent(event, imuSamples: syntheticWave)
    }

    private func commitConfirmedSet(
        event: BojiWatchSetEvent,
        in store: AppStore,
        date: Date,
        fallbackSet: TrainingSet,
        exerciseName: String,
        samples: [BojiSenseMotionSample]
    ) {
        // 重新拉取当下最新组状态，防止覆盖用户在 8 秒确认窗期间在手机端完成的并发编辑。
        let liveSet = store.log(for: date).trainingLog.exercises
            .first(where: { $0.id == event.exerciseID })?.sets
            .first(where: { $0.id == event.setID }) ?? fallbackSet
        guard liveSet.shouldApplyWatchResult(event) else {
            rememberProcessedEvent(event.id)
            ackEvent(event, ok: true)
            return
        }
        var updated = liveSet
        updated.applyWatchResult(event)
        // v17 P2-01：先按手表真实开练时刻对齐场次开始时间，避免首组完成时 autoStart 用当前时刻覆盖。
        if let watchStart = event.workoutStartedAt {
            store.recordWatchWorkoutStart(at: watchStart, sessionID: event.workoutSessionID, on: date)
        }
        guard store.updateSet(updated, exerciseID: event.exerciseID, on: date) else {
            // 没存下来（会员状态没生效 / 本地写入失败等）：必须告诉手表。原来这里直接 return，手表上毫无察觉。
            ackEvent(event, ok: false, reason: watchWriteFailureReason(store))
            return
        }
        rememberProcessedEvent(event.id)
        ackEvent(event, ok: true)

        // BUILD188 #10：确认过的组，动作族按计划里的动作算（这是真值）；识别器猜的动作族只是参考，不能当训练标签。
        let labeledFamily: BojiMotionFamily = {
            guard let ex = store.log(for: date).trainingLog.exercises.first(where: { $0.id == event.exerciseID }) else { return event.detectedFamily }
            return BojiMotionFamily.infer(exerciseName: ex.displayName, muscle: ex.muscle, isCardio: ex.isCardioExercise)
        }()
        resolvedFlywheel.appendRecord(
            exerciseName: exerciseName,
            family: labeledFamily,
            labelSource: .confirmedSet,
            reps: updated.reps,
            weight: updated.weight,
            samples: samples,
            detectedReps: event.detectedReps,
            // BUILD181：计时组会把 updated.reps 归零（业务语义正确），但飞轮样本标签
            // 不该因此恒为 0——用事件里用户确认的原始次数，避免 Create ML 数据集失真。
            confirmedReps: event.reps
        )
        // BOJI Q1.0：把手表确认/微调的真实波形同步沉淀到手机端个人发力指纹库，实现跨场次越练越准。
        if !samples.isEmpty, event.reps > 0 {
            let exModel = store.log(for: date).trainingLog.exercises.first(where: { $0.id == event.exerciseID })
            let exKey = BojiSenseExerciseKey.make(libraryID: exModel?.libraryID, name: exerciseName)
            let prevTpl = BojiQ1PersonalTemplateStore.shared.template(forKey: exKey)
            if let learned = BojiQ1PersonalTemplateExtractor.extract(
                from: samples,
                confirmedReps: event.reps,
                detectedReps: event.detectedReps,
                exerciseKey: exKey,
                exerciseName: exerciseName,
                existing: prevTpl
            ) {
                BojiQ1PersonalTemplateStore.shared.upsert(learned)
                BojiSenseQualityCenter.shared.notifyQ1TemplateChanged()
                if event.kind == .adjustedSet {
                    BojiToastCenter.shared.show("\(BojiQ1ModelIdentity.shortTitle) 已记住你的节奏", detail: "\(exerciseName) 下组更准")
                }
            }
        }
        let currentDay = store.log(for: date).trainingLog
        let savedExercise = currentDay.exercises.first(where: { $0.id == event.exerciseID })
        let smartRestDetail: BojiSmartRest.Suggestion? = {
            let defaultRest = UserDefaults.standard.object(forKey: "training.rest.seconds") as? Int ?? 60
            guard let ex = savedExercise else { return nil }
            let smartEnabled = UserDefaults.standard.object(forKey: "training.rest.smartEnabled") as? Bool ?? true
            let planned = ex.restSeconds ?? defaultRest
            guard smartEnabled, planned > 0 else { return nil }
            let strengthList = currentDay.exercises.filter { !$0.isCardioExercise }
            let nextEx: Exercise? = {
                guard let idx = strengthList.firstIndex(where: { $0.id == ex.id }), idx + 1 < strengthList.count else { return nil }
                return strengthList[idx + 1]
            }()
            return store.smartRestDetail(
                for: ex,
                plannedRest: planned,
                nextExercise: nextEx,
                liveHeartRateBPM: liveHeartRateBPM,
                sessionCompletedSets: currentDay.completedSets
            )
        }()
        let exRest: Int = {
            let defaultRest = UserDefaults.standard.object(forKey: "training.rest.seconds") as? Int ?? 60
            if let smartSecs = smartRestDetail?.seconds { return smartSecs }
            return savedExercise?.restSeconds ?? defaultRest
        }()
        // v13 #2：先按手表回传的精确截止时刻写入存储并排程手机提醒，再调 syncPlan，彻底消除回传空截止时间把手表倒计时冲掉的回旋镖竞态。
        let restTotal = max(0, event.restTotalSeconds ?? exRest)
        let restDeadline: Date? = {
            if let incoming = event.restEndsAt { return incoming > Date() ? incoming : nil }
            guard event.restTotalSeconds == nil, restTotal > 0 else { return nil }
            let legacyDeadline = event.createdAt.addingTimeInterval(TimeInterval(restTotal))
            return legacyDeadline > Date() ? legacyDeadline : nil
        }()
        // BUILD216 #2：若在这条记组事件落库前已收到更新时刻的「跳过休息/改休息」事件，绝不回填旧休息倒计时，防止乱序到达复活休息页。
        let restSuperseded: Bool = {
            guard let prev = lastAppliedWatchRestEventAt,
                  prev.dateKey == event.dateKey,
                  (prev.sessionID == nil || event.workoutSessionID == nil || prev.sessionID == event.workoutSessionID) else {
                return false
            }
            return event.createdAt < prev.at
        }()
        let effectiveRestDeadline = restSuperseded ? nil : restDeadline
        if let owner = store.editingAccountID, let effectiveRestDeadline {
            let sid = store.log(for: date).activeWorkoutSessionID
            lastAppliedWatchRestEventAt = (event.workoutSessionID ?? sid, event.dateKey, event.createdAt)
            ClubRestStorage.save(effectiveRestDeadline, owner: owner, date: date, sessionID: sid)
            lastKnownRestTotalSeconds = restTotal
            let alertsOn = UserDefaults.standard.object(forKey: "training.rest.alerts") as? Bool ?? true
            if alertsOn {
                BojiAppModel.shared.notifications.scheduleRestReminder(until: effectiveRestDeadline, on: date)
                BojiAppModel.shared.notifications.scheduleRestPreAlert(until: effectiveRestDeadline, plannedSeconds: restTotal, on: date)
                BojiRestAlertEngine.shared.sync(deadline: effectiveRestDeadline, plannedSeconds: restTotal, alertsEnabled: true)
            }
        }
        // BUILD221：耳机语音教练确认播报（第几组 + 破纪录/动作完成 + 智能休息时长与心率/掉速原因）
        if let ex = savedExercise, !ex.isCardioExercise {
            let doneCount = ex.sets.filter(\.validCompletion).count
            let totalCount = ex.sets.count
            let isNewPR: Bool = {
                guard updated.effectiveWeight > 0, updated.effectiveReps > 0, updated.setKind != .warmup,
                      let prevSets = store.previousSessionSets(matching: ex, before: date) else { return false }
                let prevMax = prevSets.filter(\.validCompletion).map(\.effectiveWeight).max() ?? 0
                let earlierTodayMax = ex.sets.filter { $0.id != updated.id && $0.validCompletion }.map(\.effectiveWeight).max() ?? 0
                return prevMax > 0 && updated.effectiveWeight > max(prevMax, earlierTodayMax)
            }()
            BojiVoiceCoach221.shared.announceSetConfirmed(
                setID: updated.id,
                exerciseName: ex.displayName,
                completedSetNumber: doneCount,
                totalSets: totalCount,
                restSeconds: effectiveRestDeadline == nil ? 0 : restTotal,
                smartRestReason: smartRestDetail?.shortReason,
                isNewPR: isNewPR
            )
        }
        var commitInfo: [String: Any] = ["dateKey": event.dateKey, "exerciseID": event.exerciseID,
                                         "restSeconds": effectiveRestDeadline == nil ? 0 : restTotal]
        if let effectiveRestDeadline { commitInfo["restEndsAt"] = effectiveRestDeadline }
        NotificationCenter.default.post(
            name: .bojiWatchCommittedSet,
            object: nil,
            userInfo: commitInfo
        )
        if let effectiveRestDeadline {
            NotificationCenter.default.post(
                name: .bojiRestDeadlineChangedExternally,
                object: nil,
                userInfo: ["deadline": effectiveRestDeadline, "totalSeconds": restTotal, "source": "watch"]
            )
        }
        syncPlan(from: store, on: date)
    }

    private func refreshSessionFlags(_ session: WCSession) {
        isPaired = session.isPaired
        isWatchAppInstalled = session.isWatchAppInstalled
        isReachable = session.isReachable
        if session.activationState == .activated { activationCompleted = true }
    }

    // MARK: - WCSessionDelegate

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in
            self.refreshSessionFlags(session)
            if activationState == .activated, let store = self.boundStore {
                self.syncPlan(from: store, on: self.lastSyncedDate ?? Date())
            }
        }
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in
            self.refreshSessionFlags(session)
            if session.activationState == .activated, session.isPaired, session.isWatchAppInstalled, let store = self.boundStore {
                self.syncPlan(from: store, on: self.lastSyncedDate ?? Date())
            }
        }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in
            self.refreshSessionFlags(session)
            // 手表链路恢复：刚才没拉起成功的那一场再试一次。
            if session.isReachable { self.retryPendingWatchLaunch() }
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        decodeIncoming(message)
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        let payload = Self.extractIncoming(message)
        Task { @MainActor in
            await self.applyIncoming(payload)
            replyHandler(["ok": true])
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        decodeIncoming(userInfo)
    }

    /// 手表不可达时走 updateApplicationContext 发遥测，手机必须实现这个回调才收得到。
    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        decodeIncoming(applicationContext)
    }

    nonisolated func session(_ session: WCSession, didReceive file: WCSessionFile) {
        if file.metadata?["boji_q2_capture_file"] as? Bool == true {
            let tempCopy = FileManager.default.temporaryDirectory
                .appendingPathComponent("q2_in_\(UUID().uuidString).json")
            if (try? FileManager.default.copyItem(at: file.fileURL, to: tempCopy)) != nil {
                Task { @MainActor in
                    BojiQ2ModelManager.shared.ingestTransferredWatchFile(url: tempCopy, account: BojiAppModel.shared.account)
                    try? FileManager.default.removeItem(at: tempCopy)
                }
            }
            return
        }
        guard file.metadata?["boji_watch_workout_file"] as? Bool == true,
              let data = try? Data(contentsOf: file.fileURL) else { return }
        decodeIncoming(["boji_watch_workout_result": data])
    }

    nonisolated func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        guard fileTransfer.file.metadata?["boji_watch_plan_file"] != nil else { return }
        try? FileManager.default.removeItem(at: fileTransfer.file.fileURL)
        Task { @MainActor in
            guard let pending = self.pendingLargePlan, WCSession.default.activationState == .activated else { return }
            self.pendingLargePlan = nil
            self.sendPlanFile(pending.data, using: WCSession.default, dateKey: pending.dateKey)
        }
    }

    private func receiveWatchWorkout(_ result: BojiWatchWorkoutResult) {
        let store = boundStore ?? BojiAppModel.shared.store
        guard let owner = result.ownerID ?? store.editingAccountID, owner == store.editingAccountID else {
            sendWorkoutReceipt(id: result.id, issue: "请在 iPhone 登录训练所属账号")
            return
        }
        // BUILD199：这场已经舍弃了（在 iPhone 或手表上）：回执成功并注明已舍弃，手表删掉待同步副本，不再导入。
        if isWatchSessionDiscarded(result.sessionID ?? result.id, startedAt: result.startedAt)
            || isWatchSessionDiscarded(result.id, startedAt: result.startedAt) {
            sendWorkoutReceipt(id: result.id, discarded: true)
            WatchLiveWorkoutCoordinator.shared.watchWorkoutDiscarded(sessionID: result.sessionID ?? result.id)
            return
        }
        // BUILD199：收到整场结果就说明手表这一场已经结束（结束事件可能丢了）：实时状态先收尾，
        // 下面任何一条返回路径（含「已经导入过」）都不会留下一个关不掉的锁屏 / 灵动岛。
        WatchLiveWorkoutCoordinator.shared.watchResultImported(sessionID: result.sessionID ?? result.id)
        guard store.memberWritesAllowed else {
            sendWorkoutReceipt(id: result.id, issue: "iPhone 暂不可保存，记录仍保留在手表")
            return
        }
        guard let date = ClubDates.date(fromKey: result.dateKey),
              let end = result.endedAt, end >= result.startedAt,
              (0...86_400).contains(result.elapsedSeconds),
              result.distanceKM.isFinite, result.energyKcal.isFinite else {
            // 原来这里什么都不回，手表会一直显示「待同步至 iPhone」。
            sendWorkoutReceipt(id: result.id, issue: "这次记录的数据不完整，iPhone 没有导入，记录仍保留在手表")
            return
        }
        if result.run?.indoorMachine != nil {
            if store.watchOwnsHealthWorkout(on: date, sessionID: result.id) {
                sendWorkoutReceipt(id: result.id)
                return
            }
            guard store.importWatchIndoorCardio(result, on: date) else {
                sendWorkoutReceipt(id: result.id, issue: "iPhone 未能保存室内有氧，记录仍保留在手表")
                return
            }
        } else if let run = result.run {
            let mode: BojiRunMode = run == .outdoor ? .outdoor : .treadmill
            let distance = max(0, result.distanceKM)
            let pace = BojiRunMath.paceSecondsPerKM(durationSeconds: result.elapsedSeconds, distanceKM: distance) ?? 0
            let route = (result.route ?? []).filter { $0.timestamp >= result.startedAt && $0.timestamp <= end }
            let points = route.enumerated().map { index, point in
                let previous = index > 0 ? route[index - 1] : point
                let pointTime = point.activeSeconds ?? point.timestamp.timeIntervalSince(result.startedAt)
                let previousTime = previous.activeSeconds ?? previous.timestamp.timeIntervalSince(result.startedAt)
                let interval = pointTime - previousTime
                let speed = interval > 0 ? max(0, point.distanceKM - previous.distanceKM) * 1000 / interval : 0
                return RunTrackPoint(timestamp: pointTime,
                                     latitude: point.latitude, longitude: point.longitude, altitude: point.altitude,
                                     speedMPS: speed, paceSecondsPerKM: speed > 0.3 ? Int((1000 / speed).rounded()) : nil,
                                     heartRate: nil, cadenceSPM: nil, distanceKM: point.distanceKM)
            }
            let containsPause = Int(end.timeIntervalSince(result.startedAt)) - result.elapsedSeconds > 2
            let splitPoints = containsPause && route.contains(where: { $0.activeSeconds == nil }) ? [] : points
            let splits = pace > 0 ? BojiRunMath.computeSplits(from: splitPoints, totalDurationSeconds: result.elapsedSeconds,
                                                             totalDistanceKM: distance) : []
            let record = BojiRunRecord(
                id: result.id, accountID: owner, dateKey: result.dateKey, exerciseID: nil, exerciseName: result.title,
                mode: mode, startedAt: result.startedAt, endedAt: end, durationSeconds: max(1, result.elapsedSeconds),
                pausedSeconds: max(0, Int(end.timeIntervalSince(result.startedAt)) - result.elapsedSeconds),
                distanceKM: distance, calories: result.energyKcal, avgPaceSeconds: pace, bestPaceSeconds: 0,
                avgHeartRate: result.averageHeartRate, maxHeartRate: nil, avgCadenceSPM: nil,
                elevationGainMeters: 0, elevationLossMeters: 0, splits: splits, points: points, source: "watch",
                watchHealthWorkoutID: result.healthWorkoutID)
            guard store.commitCompletedRunRecord(record, on: date),
                  store.log(for: date).exercises.contains(where: { $0.sets.contains(where: { $0.runTrackID == record.id }) }) else {
                sendWorkoutReceipt(id: result.id, issue: "iPhone 未能保存跑步，记录仍保留在手表")
                return
            }
            let tracks = BojiRunTrackStore.shared
            if tracks.accountID != owner { tracks.activate(accountID: owner) }
            guard tracks.importWatchRecord(record) else {
                sendWorkoutReceipt(id: result.id, issue: "iPhone 未能保存跑步详情，可重试同步")
                return
            }
            // 手表发起的跑步：手机端的跑步界面从「实时镜像」切到这次的结果总结。
            BojiRunEngine.shared.finishWatchRun(record)
        } else {
            guard store.importWatchStrengthWorkout(result, on: date) else {
                sendWorkoutReceipt(id: result.id, issue: "请检查 iPhone 场次是否被修改或删除，记录仍保留在手表")
                return
            }
        }
        sendWorkoutReceipt(id: result.id)
        if let owner = store.editingAccountID {
            let sid = result.sessionID ?? result.id
            ClubRestStorage.save(nil, owner: owner, date: date, sessionID: sid)
            ClubRestStorage.savePaused(nil, owner: owner, date: date, sessionID: sid)
        }
        BojiAppModel.shared.notifications.cancelRestReminder()
        BojiRestAlertEngine.shared.stop()
        TrainingActivityService.shared.end()
        syncPlan(from: store, on: Date())
        // 跑步由跑步引擎结算，室内器械使用场次总结。
        guard result.run?.indoorMachine != nil || (result.run == nil && !result.completed.isEmpty) else { return }
        let resolvedSessionID = result.sessionID
            ?? store.log(for: date).workoutSessions?.first(where: { $0.watchImportID == result.id || $0.id == result.id })?.id
            ?? store.log(for: date).activeWorkoutSessionID
            ?? result.id
        pendingWatchFinishRoute = (result.dateKey, resolvedSessionID, owner)
        NotificationCenter.default.post(
            name: .bojiWatchWorkoutDidFinish,
            object: nil,
            userInfo: [
                "dateKey": result.dateKey,
                "sessionID": resolvedSessionID,
                "ownerID": owner,
                "isRun": false
            ]
        )
    }

    private func receiveWatchLiveStart(_ draft: BojiWatchWorkoutResult) {
        let store = resolvedStore
        reloadProcessedEventsIfNeeded()
        // BUILD199：这场已经舍弃（舍弃之后才到的重发）：确认收到，不再建场次。
        if isWatchSessionDiscarded(draft.sessionID ?? draft.id, startedAt: draft.startedAt) {
            sendEventAck(id: draft.id, ok: true)
            return
        }
        if store.editingAccountID == nil {
            // 后台被拉起、账号还没接上：锁屏 / 灵动岛先显示「训练进行中」，同时把账号接上后补建场次。
            WatchLiveWorkoutCoordinator.shared.watchWorkoutStarted(draft)
            retainPendingLiveStart(draft)
            return
        }
        if let owner = draft.ownerID, store.editingAccountID != owner {
            sendEventAck(id: draft.id, ok: false, reason: "iPhone 当前登录的不是这场训练的账号")
            // BUILD199：账号接上前已经先开了锁屏 / 灵动岛：手机不记这一场，就一起收掉。
            WatchLiveWorkoutCoordinator.shared.watchWorkoutDiscarded(sessionID: draft.sessionID ?? draft.id)
            return
        }
        if processedLiveStartIDs.contains(draft.id) {
            // 已经处理过（可靠投递的那一份晚到）：照样回执，别让手表一直等。
            sendEventAck(id: draft.id, ok: true)
            flushUnresolvedEvents()
            return
        }
        guard let date = ClubDates.date(fromKey: draft.dateKey) else {
            sendEventAck(id: draft.id, ok: false, reason: "iPhone 没能开始这场训练")
            return
        }
        // 会员状态没生效：手机上这场记录根本建不了，直接告诉手表。原来这里什么都不说，手表上看起来已经开练了。
        guard store.memberWritesAllowed else {
            sendEventAck(id: draft.id, ok: false, reason: "iPhone 当前账号不能记录训练（会员状态未生效）")
            WatchLiveWorkoutCoordinator.shared.watchWorkoutDiscarded(sessionID: draft.sessionID ?? draft.id)
            return
        }
        // 离线重传时结果可能先到，不要把已归档的场次重新切为当前训练。
        if draft.run?.indoorMachine != nil, store.watchOwnsHealthWorkout(on: date, sessionID: draft.id) {
            sendEventAck(id: draft.id, ok: true)
            return
        }
        let sid = store.startLiveWatchWorkout(draft, on: date)
        guard let sid else {
            sendEventAck(id: draft.id, ok: false, reason: "iPhone 上没能开始这场训练（当天的训练场次或动作数量已达上限）")
            WatchLiveWorkoutCoordinator.shared.watchWorkoutDiscarded(sessionID: draft.sessionID ?? draft.id)
            return
        }
        processedLiveStartIDs.insert(draft.id)
        if processedLiveStartIDs.count > 100 {
            processedLiveStartIDs.removeAll()
            processedLiveStartIDs.insert(draft.id)
        }
        // BUILD199：不依赖界面，立刻开锁屏 / 灵动岛实时活动（App 没打开时也一样）。
        WatchLiveWorkoutCoordinator.shared.watchWorkoutStarted(draft)
        sendEventAck(id: draft.id, ok: true)
        // 场次就绪后立刻冲刷可能先于 boji_watch_live_start 到达的组完成事件。
        flushUnresolvedEvents()
        syncPlan(from: store, on: date)
        // 手表上发起的跑步：手机端进入跑步界面，实时镜像手表的心率 / 距离 / 配速。
        if let run = draft.run, run.indoorMachine == nil {
            BojiRunEngine.shared.adoptWatchRun(
                id: draft.id,
                mode: run == .outdoor ? .outdoor : .treadmill,
                startedAt: draft.startedAt,
                elapsedSeconds: draft.elapsedSeconds,
                exerciseName: draft.title,
                store: store,
                watchSync: self
            )
        }
        var startInfo: [String: Any] = ["dateKey": draft.dateKey, "isRun": draft.run?.indoorMachine == nil && draft.run != nil,
                                        "isIndoorCardio": draft.run?.indoorMachine != nil]
        startInfo["sessionID"] = sid
        NotificationCenter.default.post(name: .bojiWatchWorkoutDidStart, object: nil, userInfo: startInfo)
    }

    /// 手机 App 重启后，手表上发起的跑步还在进行：按当天那条占位记录把手机端的跑步界面接回来。
    private func resumeWatchRun(sessionID: UUID) {
        let engine = BojiRunEngine.shared
        guard !engine.isRunActiveOrPaused, !engine.isWatchDriven else { return }
        let store = resolvedStore
        guard store.editingAccountID != nil else { return }
        let today = Date()
        let day = store.log(for: today)
        guard let exercise = day.exercises.first(where: {
            $0.sets.contains(where: { $0.runTrackID == sessionID && !$0.validCompletion })
        }), let session = day.workoutSessions?.first(where: { $0.id == sessionID && $0.cancelledAt == nil }),
              let startedAt = session.startedAt, session.endedAt == nil else { return }
        let isOutdoor = exercise.sets.contains(where: { $0.runTrackID == sessionID && $0.runMode == BojiRunMode.outdoor.rawValue })
        engine.adoptWatchRun(
            id: sessionID,
            mode: isOutdoor ? .outdoor : .treadmill,
            startedAt: startedAt,
            elapsedSeconds: 0,
            exerciseName: exercise.displayName,
            store: store,
            watchSync: self
        )
    }

    private func sendWorkoutReceipt(id: UUID, issue: String? = nil, discarded: Bool = false) {
        let connection = WCSession.default
        guard connection.activationState == .activated else { return }
        var acknowledgement: [String: String]
        if let issue {
            acknowledgement = ["boji_watch_workout_issue_id": id.uuidString, "boji_watch_workout_issue": issue]
        } else {
            acknowledgement = ["boji_watch_workout_ack": id.uuidString]
            // BUILD199：手表据此显示「iPhone 已舍弃这场训练」，并删掉待同步副本。
            if discarded { acknowledgement["boji_watch_workout_discarded"] = "1" }
        }
        if connection.isReachable {
            connection.sendMessage(acknowledgement, replyHandler: nil) { _ in
                if connection.activationState == .activated { connection.transferUserInfo(acknowledgement) }
            }
        } else {
            connection.transferUserInfo(acknowledgement)
        }
    }

    /// 给手表的事件回执：这条事件 iPhone 记下了，或者没记下及原因。手表收到「没记下」会当场提示用户。
    private func sendEventAck(id: UUID, ok: Bool, reason: String? = nil) {
        let connection = WCSession.default
        guard connection.activationState == .activated else { return }
        var ack: [String: Any] = ["boji_watch_ack_id": id.uuidString, "boji_watch_ack_ok": ok]
        if let reason { ack["boji_watch_ack_reason"] = reason }
        if connection.isReachable {
            connection.sendMessage(ack, replyHandler: nil) { _ in
                if connection.activationState == .activated { connection.transferUserInfo(ack) }
            }
        } else {
            connection.transferUserInfo(ack)
        }
    }

    /// 只给需要回执的事件种类回执（组完成 / 调整、开练、结束）。
    private func ackEvent(_ event: BojiWatchSetEvent, ok: Bool, reason: String? = nil) {
        guard Self.ackRequiredKinds.contains(event.kind) else { return }
        sendEventAck(id: event.id, ok: ok, reason: reason)
    }

    /// 手表记的组在 iPhone 上没存下来时给手表看的原因。会员状态没生效时给一句能看懂的话，而不是会员弹窗那句文案。
    private func watchWriteFailureReason(_ store: AppStore) -> String {
        if !store.memberWritesAllowed { return "iPhone 当前账号不能记录训练（会员状态未生效）" }
        let message = store.message ?? ""
        return message.isEmpty ? "iPhone 没能保存这一组" : message
    }

    private struct DecodedIncomingPayload: Sendable {
        var homeRequest = false
        var wantsHealth = false
        var watchAutoDetect: Bool?
        var liveStart: BojiWatchWorkoutResult?
        var workoutResult: BojiWatchWorkoutResult?
        var telemetry: (hr: Int, dist: Double, kcal: Double, elapsed: Int, active: Bool?, hrAuth: Bool?)?
        /// 这份遥测属于手表上的哪一场（手表自己发起的训练才会带）。
        var watchSessionID: UUID? = nil
        /// BUILD199：遥测里的暂停状态和「这是不是手表自己发起的那一场」（旧版手表不带，nil）。
        var watchPaused: Bool? = nil
        var watchWrist: Bool? = nil
        /// BUILD199：手表发来的控制指令（目前是「舍弃」）。
        var control: BojiWatchControlCommand?
        var tryOut: BojiWatchTryOutMessage?
        var collectorStatus: BojiQ2CollectorStatusMessage?
        var event: BojiWatchSetEvent?
        var samples: [BojiSenseMotionSample] = []
    }

    private nonisolated static func extractIncoming(_ dict: [String: Any]) -> DecodedIncomingPayload {
        var payload = DecodedIncomingPayload()
        if dict["boji_watch_home_request"] as? Bool == true {
            payload.homeRequest = true
            payload.wantsHealth = dict["boji_watch_refresh_health"] as? Bool == true
        }
        if let watchAutoDetect = dict["boji_watch_auto_detect"] as? Bool {
            payload.watchAutoDetect = watchAutoDetect
        }
        if let data = dict["boji_watch_live_start"] as? Data,
           let draft = try? JSONDecoder().decode(BojiWatchWorkoutResult.self, from: data) {
            payload.liveStart = draft
        }
        if let data = dict["boji_watch_workout_result"] as? Data,
           let result = try? JSONDecoder().decode(BojiWatchWorkoutResult.self, from: data) {
            payload.workoutResult = result
        }
        if let hr = dict["boji_watch_hr"] as? Int {
            let dist = dict["boji_watch_dist_km"] as? Double ?? 0
            let kcal = dict["boji_watch_kcal"] as? Double ?? 0
            let elapsed = dict["boji_watch_elapsed"] as? Int ?? 0
            let active = dict["boji_watch_active"] as? Bool
            let hrAuth = dict["boji_watch_hr_auth"] as? Bool
            payload.telemetry = (hr, dist, kcal, elapsed, active, hrAuth)
            payload.watchSessionID = (dict["boji_watch_session"] as? String).flatMap(UUID.init(uuidString:))
            payload.watchPaused = dict["boji_watch_paused"] as? Bool
            payload.watchWrist = dict["boji_watch_wrist"] as? Bool
        }
        if let data = dict[BojiWatchControlCommand.messageKey] as? Data,
           let command = try? JSONDecoder().decode(BojiWatchControlCommand.self, from: data) {
            payload.control = command
        }
        if let tryOutData = dict["boji_watch_tryout"] as? Data,
           let tryOut = try? JSONDecoder().decode(BojiWatchTryOutMessage.self, from: tryOutData) {
            payload.tryOut = tryOut
        }
        if let colData = dict[BojiQ2CollectorStatusMessage.messageKey] as? Data,
           let colStatus = try? JSONDecoder().decode(BojiQ2CollectorStatusMessage.self, from: colData) {
            payload.collectorStatus = colStatus
        }
        if let eventData = dict["boji_watch_event"] as? Data,
           let event = try? JSONDecoder().decode(BojiWatchSetEvent.self, from: eventData) {
            payload.event = event
            payload.samples = (dict["boji_imu_samples"] as? Data)
                .flatMap { try? JSONDecoder().decode([BojiSenseMotionSample].self, from: $0) } ?? []
        }
        return payload
    }

    private func applyIncoming(_ payload: DecodedIncomingPayload) async {
        if payload.homeRequest {
            let store = resolvedStore
            let today = Date()
            if payload.wantsHealth, BojiAppModel.shared.health.enabled {
                await BojiAppModel.shared.health.refresh(today)
            }
            syncPlan(from: store, on: today)
        }
        if let watchAutoDetect = payload.watchAutoDetect {
            if autoDetectEnabled != watchAutoDetect {
                autoDetectEnabled = watchAutoDetect
                syncPlan(from: resolvedStore, on: lastSyncedDate ?? Date())
            }
        }
        if let draft = payload.liveStart {
            receiveWatchLiveStart(draft)
        }
        if let event = payload.event {
            handleIncomingEvent(event, imuSamples: payload.samples)
        }
        if let result = payload.workoutResult {
            receiveWatchWorkout(result)
        }
        if let t = payload.telemetry {
            // 手表遥测约 1Hz；@Published 赋同值也会发 objectWillChange。
            // 保留相等性守卫避免空转重算；但去掉 > 0 限制——BUILD181 起手表端
            // 始终发送全部键（含 0），暂停时要用显式 0 覆盖，否则界面残留陈旧数值。
            if liveHeartRateBPM != t.hr { liveHeartRateBPM = t.hr }
            if liveDistanceKM != t.dist { liveDistanceKM = t.dist }
            if liveActiveEnergyKcal != t.kcal { liveActiveEnergyKcal = t.kcal }
            if liveElapsedSeconds != t.elapsed { liveElapsedSeconds = t.elapsed }
            if let active = t.active, watchSessionRunning != active { watchSessionRunning = active }
            let paused = payload.watchPaused ?? false
            if watchSessionPaused != paused { watchSessionPaused = paused }
            if let hrAuth = t.hrAuth, watchHeartRateAuthorized != hrAuth { watchHeartRateAuthorized = hrAuth }
            if liveWatchSessionID != payload.watchSessionID { liveWatchSessionID = payload.watchSessionID }
            let now = Date()
            liveTelemetryUpdatedAt = now
            if t.active == true || t.hr > 0 { lastWatchActivityAt = now }
            // 手表上发起的跑步还在跑、但手机端的跑步界面不在（App 重启过）：接回来。
            if let sessionID = payload.watchSessionID, t.active == true {
                resumeWatchRun(sessionID: sessionID)
            }
            // BUILD199：手表自己发起的那一场的实时数据送进实时状态中枢（锁屏 / 灵动岛、训练页镜像卡片）。
            WatchLiveWorkoutCoordinator.shared.telemetryUpdated(
                sessionID: payload.watchSessionID, heartRate: t.hr, distanceKM: t.dist, kcal: t.kcal,
                elapsed: t.elapsed, active: t.active, paused: payload.watchPaused, fromWrist: payload.watchWrist)
        }
        if let control = payload.control {
            handleWatchControl(control)
        }
        if let tryOut = payload.tryOut {
            tryOutMessage = tryOut
        }
        if let colStatus = payload.collectorStatus {
            BojiQ2ModelManager.shared.watchCollectorStatus = colStatus
        }
    }

    private nonisolated func decodeIncoming(_ dict: [String: Any]) {
        let payload = Self.extractIncoming(dict)
        Task { @MainActor in
            await self.applyIncoming(payload)
        }
    }
}

// MARK: - BUILD199：舍弃同步与双端控制指令

extension BojiWatchSyncService {
    /// 训练页「舍弃本次训练」之后调用：记下舍弃，通知手表一起丢弃这一场（不写入健康、不回传），并收掉手表这一场的实时状态。
    /// sessionID 必须是舍弃之前的当前场次 id（舍弃后场次会被删除或复位）。
    func notifyWatchDiscarded(sessionID: UUID?, date: Date) {
        let now = Date()
        let coordinator = WatchLiveWorkoutCoordinator.shared
        if let sessionID { markWatchSessionDiscarded(sessionID, at: now) }
        if let live = coordinator.live, sessionID == nil || live.sessionID == sessionID {
            markWatchSessionDiscarded(live.sessionID, at: now)
            markWatchSessionDiscarded(live.draftID, at: now)
        }
        sendWatchControl(.discard, sessionID: sessionID, dateKey: ClubDates.key(date))
        if let sessionID { BojiRunEngine.shared.abandonWatchRun(id: sessionID) }
        coordinator.watchWorkoutDiscarded(sessionID: sessionID)
        resetLiveTelemetry()
        syncPlan(from: resolvedStore, on: date)
    }

    /// 发一条控制指令给手表：可达时 sendMessage 即时送达，同时 transferUserInfo 保底；iOS 17 起再经镜像会话发一份。手表按 id 去重。
    func sendWatchControl(_ kind: BojiWatchControlCommand.Kind, sessionID: UUID?, dateKey: String) {
        let command = BojiWatchControlCommand(kind: kind, sessionID: sessionID, dateKey: dateKey,
                                              ownerID: resolvedStore.editingAccountID)
        guard let data = try? JSONEncoder().encode(command) else { return }
        WatchLiveWorkoutCoordinator.shared.forwardToMirroredSession(data)
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        refreshSessionFlags(session)
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else { return }
        let payload: [String: Any] = [BojiWatchControlCommand.messageKey: data]
        session.transferUserInfo(payload)
        if session.isReachable {
            session.sendMessage(payload, replyHandler: nil, errorHandler: nil)
        }
    }

    func markWatchSessionDiscarded(_ id: UUID, at: Date = Date()) {
        let key = id.uuidString.lowercased()
        if let existing = discardLedger[key], existing >= at { return }
        discardLedger[key] = at
        saveDiscardLedger()
    }

    /// 这一场（按开始时间）是不是已经舍弃。舍弃时间早于开始时间，说明是同一个场次 id 上一次的舍弃（今日计划舍弃后再开）。
    func isWatchSessionDiscarded(_ id: UUID?, startedAt: Date?) -> Bool {
        guard let id else { return false }
        return BojiWatchDiscardMark.covers(discardedAt: discardLedger[id.uuidString.lowercased()], startedAt: startedAt, tolerance: 2)
    }

    /// 下发给手表的舍弃标记：舍弃记录 + 当天被删除的场次（删除的场次不会再用同一个 id 重新开始）。
    func discardMarksForWatch(day: DayLog) -> [BojiWatchDiscardMark] {
        var marks: [BojiWatchDiscardMark] = discardLedger.compactMap { key, at in
            UUID(uuidString: key).map { BojiWatchDiscardMark(sessionID: $0, at: at) }
        }
        let now = Date()
        let coordinator = WatchLiveWorkoutCoordinator.shared
        for raw in (day.deletedWorkoutSessionIDs ?? []).suffix(20) {
            guard let id = UUID(uuidString: raw), !marks.contains(where: { $0.sessionID == id }) else { continue }
            let key = id.uuidString.lowercased()
            let seen = deletedSessionFirstSeen[key] ?? now
            deletedSessionFirstSeen[key] = seen
            marks.append(BojiWatchDiscardMark(sessionID: id, at: seen))
            // 手表正在记录的这一场在手机上被删掉了（比如在计划页删了这次训练）：等同舍弃——记进台账（之后补发的组事件 / 结果直接丢弃），实时活动一起收掉。
            if let live = coordinator.live, live.sessionID == id {
                markWatchSessionDiscarded(id, at: seen)
                markWatchSessionDiscarded(live.draftID, at: seen)
                BojiRunEngine.shared.abandonWatchRun(id: live.draftID)
                coordinator.watchWorkoutDiscarded(sessionID: id)
            }
        }
        return marks.sorted { $0.at > $1.at }.prefix(30).map { $0 }
    }

    /// 手表发来的控制指令。手表目前只会发「舍弃」：在手机上舍弃同一场（有计划的复位成未开始，临时场次删除）。
    func handleWatchControl(_ command: BojiWatchControlCommand) {
        guard !handledControlIDs.contains(command.id) else { return }
        guard command.kind == .discard else {
            rememberControl(command.id)
            return
        }
        let store = resolvedStore
        guard let currentOwner = store.editingAccountID else {
            // 账号还没接上（后台刚被拉起）：先记下舍弃（暂存的开练消息据此丢弃），指令暂存，账号就绪后 flushUnresolvedEvents 会补处理。
            if let sid = command.sessionID { markWatchSessionDiscarded(sid, at: command.createdAt) }
            if !pendingControls.contains(where: { $0.id == command.id }) {
                pendingControls.append(command)
                if pendingControls.count > 20 { pendingControls.removeFirst(pendingControls.count - 20) }
                savePendingControls()
            }
            WatchLiveWorkoutCoordinator.shared.watchWorkoutDiscarded(sessionID: command.sessionID)
            return
        }
        rememberControl(command.id)
        if let owner = command.ownerID, owner != currentOwner { return }
        if let sid = command.sessionID { markWatchSessionDiscarded(sid, at: command.createdAt) }
        WatchLiveWorkoutCoordinator.shared.watchWorkoutDiscarded(sessionID: command.sessionID)
        if let sid = command.sessionID { BojiRunEngine.shared.abandonWatchRun(id: sid) }
        resetLiveTelemetry()
        guard let date = ClubDates.date(fromKey: command.dateKey) else { return }
        let day = store.log(for: date)
        let implicitID = day.workoutSessions?.isEmpty != false ? day.exercises.first?.id : nil
        let target = command.sessionID ?? day.activeWorkoutSessionID ?? implicitID
        let explicitSession = day.workoutSessions?.first(where: { $0.id == target && $0.cancelledAt == nil })
        let isImplicit = target != nil && target == implicitID
        // 只舍弃还没保存的那一场；已经保存的不动（手表的舍弃来晚了）。
        guard let target, (explicitSession.map { $0.savedAt == nil } ?? isImplicit) else {
            syncPlan(from: store, on: date)
            return
        }
        // 只舍弃在这条指令之前就已经开始的那一场。今日计划舍弃后会复位、场次 id 不变：
        // 晚到的重复指令（transferUserInfo 那一份）不能把用户刚在手机上重新开始的同一场又清掉。没开始的也没东西可舍弃。
        let startedAt = explicitSession?.startedAt ?? (isImplicit ? day.workoutStartedAt : nil)
        guard let startedAt, startedAt <= command.createdAt.addingTimeInterval(2) else {
            syncPlan(from: store, on: date)
            return
        }
        let previousActive = day.activeWorkoutSessionID
        let wasActive = previousActive == nil || previousActive == target
        if explicitSession != nil, previousActive != target {
            _ = store.selectWorkoutSession(target, on: date)
        }
        if store.discardActiveWorkout(on: date) {
            BojiAppModel.shared.notifications.cancelRestReminder()
            BojiRestAlertEngine.shared.stop()
            if wasActive { BojiAppModel.shared.airpods.setWorkoutStandby(false) }
            // 舍弃的不是手机当前那一场：把手机原来的当前场次切回来，不打断用户正在做的那一场。
            if !wasActive, let previousActive,
               store.log(for: date).workoutSessions?.contains(where: { $0.id == previousActive && $0.cancelledAt == nil }) == true {
                _ = store.selectWorkoutSession(previousActive, on: date)
            }
            NotificationCenter.default.post(name: .bojiWatchWorkoutDiscarded, object: nil,
                                            userInfo: ["dateKey": command.dateKey, "sessionID": target, "closeTraining": wasActive])
        } else if !wasActive, let previousActive {
            _ = store.selectWorkoutSession(previousActive, on: date)
        }
        syncPlan(from: store, on: date)
    }

    private func rememberControl(_ id: UUID) {
        handledControlIDs.append(id)
        if handledControlIDs.count > 60 { handledControlIDs.removeFirst(handledControlIDs.count - 60) }
    }

    private func loadDiscardLedger() {
        guard let raw = UserDefaults.standard.dictionary(forKey: discardLedgerKey) else { return }
        let cutoff = Date().addingTimeInterval(-2 * 86_400)
        var ledger: [String: Date] = [:]
        for (key, value) in raw {
            guard let seconds = value as? Double else { continue }
            let at = Date(timeIntervalSince1970: seconds)
            if at > cutoff { ledger[key] = at }
        }
        discardLedger = ledger
    }

    private func saveDiscardLedger() {
        let cutoff = Date().addingTimeInterval(-2 * 86_400)
        var ledger = discardLedger.filter { $0.value > cutoff }
        if ledger.count > 60 {
            let kept = ledger.sorted { $0.value > $1.value }.prefix(60)
            ledger = [:]
            for item in kept { ledger[item.key] = item.value }
        }
        discardLedger = ledger
        var raw: [String: Double] = [:]
        for (key, at) in ledger { raw[key] = at.timeIntervalSince1970 }
        UserDefaults.standard.set(raw, forKey: discardLedgerKey)
    }

    private func loadPendingControls() {
        guard let data = UserDefaults.standard.data(forKey: pendingControlsKey),
              let rows = try? JSONDecoder().decode([BojiWatchControlCommand].self, from: data) else { return }
        let cutoff = Date().addingTimeInterval(-86_400)
        pendingControls = rows.filter { $0.createdAt > cutoff }
    }

    private func savePendingControls() {
        if pendingControls.isEmpty {
            UserDefaults.standard.removeObject(forKey: pendingControlsKey)
        } else if let data = try? JSONEncoder().encode(pendingControls) {
            UserDefaults.standard.set(data, forKey: pendingControlsKey)
        }
    }
}

// MARK: - BUILD199：手表训练的实时状态中枢（不依赖任何界面）

/// 手表上发起的训练在 iPhone 上的「实时状态中枢」，在 App 启动最早阶段就装好，不依赖任何页面：
/// - 手表开练（WatchConnectivity 开练消息 / watchOS 10 训练镜像）时，哪怕手机 App 没打开，也立刻开锁屏 / 灵动岛实时活动；
///   系统不允许后台直接开实时活动时：iOS 17.2+ 请服务器用 push-to-start 代开，再不行发一条本地通知。
/// - 手表的心率 / 用时 / 消耗 / 暂停实时送到实时活动和训练页的镜像卡片；手机上点暂停 / 继续 / 结束转发给手表执行。
/// - 后台被拉起、界面还没出现时，先把账号和本机记录接上，让开练草稿和组事件立即入账。
@MainActor
final class WatchLiveWorkoutCoordinator: ObservableObject {
    static let shared = WatchLiveWorkoutCoordinator()

    struct LiveSession: Codable, Equatable {
        /// 手表草稿 id（开练消息 / 整场结果的 id）。
        var draftID: UUID
        /// 手机上的场次 id（今日计划为原场次，其余为草稿 id），和训练页、计划下发用的是同一个。
        var sessionID: UUID
        var dateKey: String
        var title: String
        var runRaw: String?
        var ownerID: Int?
        var startedAt: Date
        var totalSets: Int
        var completedSets: Int
        /// 只来自镜像会话、开练消息还没到的临时记录。
        var provisional: Bool = false

        var run: BojiWatchRunKind? { runRaw.flatMap(BojiWatchRunKind.init(rawValue:)) }
        var machine: BojiCardioMachineKind? { run?.indoorMachine }
        var isIndoorCardio: Bool { machine != nil }
        var isRun: Bool { run != nil && machine == nil }
        var isStrength: Bool { run == nil }
    }

    struct EndedMark: Equatable {
        let sessionID: UUID
        let at: Date
        /// 结束时手表上的用时（结果到达前训练页顶部计时停在这里，不跳回 00:00）。
        let elapsedSeconds: Int
        let isStrength: Bool
    }

    @Published private(set) var live: LiveSession?
    @Published private(set) var heartRateBPM = 0
    @Published private(set) var distanceKM = 0.0
    @Published private(set) var activeEnergyKcal = 0.0
    @Published private(set) var elapsedSeconds = 0
    @Published private(set) var isPaused = false
    @Published private(set) var telemetryUpdatedAt: Date?
    /// 手表刚结束、整场结果还在路上的那一场：训练页显示「正在同步结果」，不显示「开始」。
    @Published private(set) var recentlyEnded: EndedMark?

    private let defaultsKey = "boji.watch.liveSession.v1"
    private let pushToStartTokenKey = "boji.liveActivity.pushToStartToken"
    private let pushToStartUploadedKey = "boji.liveActivity.pushToStartUploaded"
    private var installed = false
    private var lastActivityPush = Date.distantPast
    private var remoteStartRequested: Set<UUID> = []
    private var notified: Set<UUID> = []
    private var bootstrapping = false
    private var observers: [NSObjectProtocol] = []
    private var pauseOverride: (value: Bool, until: Date)?
    private var endCleanupTask: Task<Void, Never>?
    private var pushToStartTask: Task<Void, Never>?
    private let healthStore = HKHealthStore()
    /// iOS 17 的镜像会话和它的代理（存成 Any，避免低版本系统上出现只有 17 才有的类型）。
    private var mirroredSession: Any?
    private var mirroredDelegate: Any?
    private var mirroredGeneration = 0
    /// 已经结束 / 舍弃的手表草稿：迟到的开练消息（可靠投递的那一份）不能把它们重新「开」起来。
    private var closedDraftIDs: [UUID] = []

    private init() {
        if let data = UserDefaults.standard.data(forKey: defaultsKey),
           let saved = try? JSONDecoder().decode(LiveSession.self, from: data),
           !saved.provisional, Date().timeIntervalSince(saved.startedAt) < 8 * 3600 {
            live = saved
        }
    }

    // MARK: 启动

    /// App 启动最早阶段调用（包括系统在后台拉起 App 的时候）。重复调用无副作用。
    func installEarly() {
        guard !installed else { return }
        installed = true
        // 确保 WatchConnectivity 尽早激活：后台被唤醒时要能收到手表的开练消息。
        _ = BojiAppModel.shared.watchSync
        if #available(iOS 17.0, *) { installMirroringHandler() }
        if #available(iOS 17.2, *) { observePushToStartToken() }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.appBecameActive() }
        })
        observers.append(center.addObserver(forName: .bojiWatchCommittedSet, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refreshStrengthActivityIfHeadless() }
        })
        observers.append(center.addObserver(forName: .bojiRestDeadlineChangedExternally, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refreshStrengthActivityIfHeadless() }
        })
        if live != nil { bootstrapHeadlessIfNeeded() }
    }

    /// 界面上账号接上之后调用：上传 push-to-start 令牌、把实时状态和本机记录对一遍。
    func accountDidActivate() {
        Task { @MainActor in await self.uploadPushToStartToken() }
        reconcileWithStore()
        if live != nil { pushActivityUpdate() }
    }

    // MARK: 手表事件

    func watchWorkoutStarted(_ draft: BojiWatchWorkoutResult) {
        guard draft.endedAt == nil, Date().timeIntervalSince(draft.startedAt) < 8 * 3600,
              !closedDraftIDs.contains(draft.id) else { return }
        let sessionID = draft.sessionID ?? draft.id
        if live?.draftID != draft.id || live?.provisional == true {
            let keepTelemetry = live?.provisional == true
            live = LiveSession(draftID: draft.id, sessionID: sessionID, dateKey: draft.dateKey, title: draft.title,
                               runRaw: draft.run?.rawValue, ownerID: draft.ownerID, startedAt: draft.startedAt,
                               totalSets: draft.exercises.reduce(0) { $0 + max(0, $1.targetSets) },
                               completedSets: draft.exercises.reduce(0) { $0 + max(0, $1.completedSets) })
            if !keepTelemetry {
                heartRateBPM = 0
                distanceKM = 0
                activeEnergyKcal = 0
                elapsedSeconds = max(0, draft.elapsedSeconds)
                isPaused = false
                telemetryUpdatedAt = nil
            }
            recentlyEnded = nil
            persist()
        }
        ensureLiveActivity()
        bootstrapHeadlessIfNeeded()
    }

    func telemetryUpdated(sessionID: UUID?, heartRate: Int, distanceKM: Double, kcal: Double, elapsed: Int,
                          active: Bool?, paused: Bool?, fromWrist: Bool?) {
        guard var current = live else { return }
        if current.provisional, let sessionID, fromWrist != false {
            // 镜像先到、开练消息还没到：用遥测里的场次 id 先对上（手表自己发起的训练遥测带的就是草稿 id）。
            current.sessionID = sessionID
            current.draftID = sessionID
            live = current
        }
        if let sessionID, sessionID != current.sessionID, sessionID != current.draftID { return }
        if sessionID == nil, fromWrist == false { return }
        let wasPaused = isPaused
        heartRateBPM = max(0, heartRate)
        self.distanceKM = max(0, distanceKM)
        activeEnergyKcal = max(0, kcal)
        elapsedSeconds = max(0, elapsed)
        var reported = paused ?? (active == false && elapsed > 0)
        if let override = pauseOverride {
            if Date() < override.until { reported = override.value } else { pauseOverride = nil }
        }
        isPaused = reported
        telemetryUpdatedAt = Date()
        if wasPaused != isPaused || Date().timeIntervalSince(lastActivityPush) >= 5 { pushActivityUpdate() }
    }

    /// 手表上点了结束（结束事件到了）：先显示「正在同步结果」，整场结果到了再彻底收尾。
    func watchWorkoutEnded(sessionID: UUID?) {
        guard let current = live, matches(current, sessionID) else { return }
        recentlyEnded = EndedMark(sessionID: current.sessionID, at: Date(),
                                  elapsedSeconds: currentElapsed(at: Date()), isStrength: current.isStrength)
        finish(current, endActivity: true)
        endCleanupTask?.cancel()
        endCleanupTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(60))
            guard let self, !Task.isCancelled else { return }
            self.recentlyEnded = nil
        }
    }

    /// 整场结果已入账。
    func watchResultImported(sessionID: UUID?) {
        if let current = live, matches(current, sessionID) { finish(current, endActivity: true) }
        if let ended = recentlyEnded, sessionID == nil || ended.sessionID == sessionID { recentlyEnded = nil }
    }

    /// 这一场被舍弃（手机或手表上）。
    func watchWorkoutDiscarded(sessionID: UUID?) {
        if let ended = recentlyEnded, sessionID == nil || ended.sessionID == sessionID { recentlyEnded = nil }
        guard let current = live, matches(current, sessionID) else { return }
        finish(current, endActivity: true)
    }

    private func matches(_ current: LiveSession, _ sessionID: UUID?) -> Bool {
        sessionID == nil || sessionID == current.sessionID || sessionID == current.draftID
    }

    private func finish(_ current: LiveSession, endActivity: Bool) {
        removeStartNotification(current.draftID)
        if !current.provisional {
            closedDraftIDs.append(current.draftID)
            if closedDraftIDs.count > 30 { closedDraftIDs.removeFirst(closedDraftIDs.count - 30) }
        }
        live = nil
        persist()
        heartRateBPM = 0
        distanceKM = 0
        activeEnergyKcal = 0
        elapsedSeconds = 0
        isPaused = false
        telemetryUpdatedAt = nil
        pauseOverride = nil
        mirroredSession = nil
        mirroredDelegate = nil
        guard endActivity else { return }
        // 室内有氧 / 跑步（跑步界面还没接管时）的实时活动由这里开的，这里关；力量的由原有流程收尾。
        if current.isIndoorCardio || (current.isRun && !BojiRunEngine.shared.isWatchDriven) {
            TrainingActivityService.shared.endExclusive()
        }
    }

    // MARK: 给界面用

    func isWatchLive(sessionID: UUID?) -> Bool {
        guard let current = live, let sessionID else { return false }
        return current.sessionID == sessionID || current.draftID == sessionID
    }

    func isSyncingResult(sessionID: UUID?) -> Bool {
        guard let sessionID, let ended = recentlyEnded else { return false }
        return ended.sessionID == sessionID
    }

    var isTelemetryFresh: Bool {
        telemetryUpdatedAt.map { Date().timeIntervalSince($0) < 15 } ?? false
    }

    /// 实时用时：以手表最近一次上报为准，两次上报之间按墙钟补齐（最多补 15 秒，断开时不空跑）。
    func currentElapsed(at now: Date) -> Int {
        guard let current = live else { return 0 }
        guard let updated = telemetryUpdatedAt else { return max(0, Int(now.timeIntervalSince(current.startedAt))) }
        if isPaused { return elapsedSeconds }
        return elapsedSeconds + max(0, min(15, Int(now.timeIntervalSince(updated))))
    }

    /// 有氧 / 跑步由手表独占实时活动时，力量快照不要去覆盖它（含刚结束、结果还没到的那一分钟）。
    func claimsExclusiveActivity(sessionID: UUID?) -> Bool {
        guard let sessionID else { return false }
        if let current = live, !current.isStrength, current.sessionID == sessionID || current.draftID == sessionID { return true }
        guard let ended = recentlyEnded, !ended.isStrength else { return false }
        return ended.sessionID == sessionID
    }

    /// 手表刚结束、结果还没到的那一场（有氧 / 跑步）结束时的用时；不是这一场返回 nil。
    func endedElapsed(sessionID: UUID?) -> Int? {
        guard let sessionID, let ended = recentlyEnded, !ended.isStrength, ended.sessionID == sessionID else { return nil }
        return ended.elapsedSeconds
    }

    /// 手机上点暂停 / 继续：转发给手表执行，界面先乐观更新，手表的遥测随后确认。
    func requestPause(_ pause: Bool) {
        guard let current = live else { return }
        BojiAppModel.shared.watchSync.sendWatchControl(pause ? .pause : .resume, sessionID: current.sessionID, dateKey: current.dateKey)
        pauseOverride = (pause, Date().addingTimeInterval(4))
        isPaused = pause
        pushActivityUpdate()
    }

    /// 手机上点结束：手表结束这一场（正常保存），结果随后同步回来。
    func requestEnd() {
        guard let current = live else { return }
        BojiAppModel.shared.watchSync.sendWatchControl(.end, sessionID: current.sessionID, dateKey: current.dateKey)
    }

    /// iOS 17+：控制指令再经镜像会话发一份（比 WatchConnectivity 更可靠，手表按 id 去重）。
    func forwardToMirroredSession(_ data: Data) {
        guard #available(iOS 17.0, *) else { return }
        guard let session = mirroredSession as? HKWorkoutSession else { return }
        Task { _ = try? await session.sendToRemoteWorkoutSession(data: data) }
    }

    // MARK: 实时活动

    /// 按这一场的类型开 / 刷新实时活动；开不出来（后台限制、用户关了实时活动）时走兜底。
    func ensureLiveActivity() {
        guard let current = live else { return }
        pushActivityUpdate()
        if !TrainingActivityService.shared.hasLiveActivity { fallbackWhenActivityUnavailable(current) }
    }

    private func pushActivityUpdate() {
        guard let current = live else { return }
        lastActivityPush = Date()
        let service = TrainingActivityService.shared
        service.prepareHeadless(ownerID: current.ownerID ?? BojiAppModel.shared.store.editingAccountID)
        let elapsed = currentElapsed(at: Date())
        if current.isIndoorCardio {
            service.syncCardio(machine: current.machine?.title ?? current.title, startedAt: current.startedAt,
                               dateKey: current.dateKey, elapsedSeconds: elapsed,
                               distanceKM: distanceKM, calories: Int(activeEnergyKcal.rounded()),
                               heartRateBPM: heartRateBPM, isPaused: isPaused)
        } else if current.isRun {
            // 跑步界面接管后由跑步引擎刷新；接管之前（App 在后台、账号还没就绪）由这里先开起来。
            guard !BojiRunEngine.shared.isWatchDriven else { return }
            service.syncRunning(workoutName: current.title, startedAt: current.startedAt, dateKey: current.dateKey,
                                elapsedSeconds: elapsed, distanceKM: distanceKM,
                                paceLabel: BojiRunMath.paceLabel(secondsPerKM: BojiRunMath.paceSecondsPerKM(durationSeconds: elapsed, distanceKM: distanceKM)),
                                heartRateBPM: heartRateBPM, isPaused: isPaused, autoPaused: false)
        } else {
            refreshStrengthActivity()
        }
    }

    private func refreshStrengthActivityIfHeadless() {
        guard UIApplication.shared.applicationState != .active, live?.isStrength == true else { return }
        refreshStrengthActivity()
    }

    /// 力量：本机记录已就绪时按持久化快照刷新（和训练页同一套）；还没就绪时先按开练消息显示「x/y 组」。
    private func refreshStrengthActivity() {
        let store = BojiAppModel.shared.store
        if let owner = store.editingAccountID,
           let base = ActiveWorkoutRules.snapshot(state: store.state),
           let date = ClubDates.date(fromKey: base.dateKey) {
            let pause = ClubWorkoutPauseStorage.load(owner: owner, date: date, sessionID: base.sessionID)
            let rest = ClubRestStorage.deadline(owner: owner, date: date, sessionID: base.sessionID, unfinished: true)
            let pausedRest = ClubRestStorage.pausedRemaining(owner: owner, date: date, sessionID: base.sessionID, unfinished: true)
            let nextRest = store.plannedRestSecondsForCurrentSet(on: date, liveHeartRateBPM: heartRateBPM)
            if let snapshot = ActiveWorkoutRules.snapshot(state: store.state, pause: pause, restEndsAt: rest) {
                TrainingActivityService.shared.sync(snapshot: snapshot, restPausedRemaining: pausedRest, nextRestSeconds: nextRest)
                return
            }
        }
        guard let current = live, current.isStrength else { return }
        TrainingActivityService.shared.start(workoutName: current.title, totalSets: max(1, current.totalSets),
                                             completedSets: current.completedSets, startedAt: current.startedAt,
                                             dateKey: current.dateKey)
    }

    private func fallbackWhenActivityUnavailable(_ current: LiveSession) {
        // 前台都开不出来，说明用户关了实时活动：不再发通知打扰。
        guard UIApplication.shared.applicationState != .active else { return }
        // 已经请服务器代开过这一场：结果由那次请求决定（失败时它自己会发通知），这里不再重复提醒。
        guard !remoteStartRequested.contains(current.draftID) else { return }
        if #available(iOS 17.2, *), UserDefaults.standard.string(forKey: pushToStartTokenKey) != nil {
            remoteStartRequested.insert(current.draftID)
            Task { @MainActor in
                let started = await self.requestRemoteStart(current)
                if !started { self.postStartNotification(current) }
            }
            return
        }
        postStartNotification(current)
    }

    // MARK: 兜底：本地通知

    private func postStartNotification(_ current: LiveSession) {
        guard !notified.contains(current.draftID), live?.draftID == current.draftID else { return }
        notified.insert(current.draftID)
        let content = UNMutableNotificationContent()
        content.title = "Apple Watch 正在训练"
        content.body = "\(current.title) 已在手表上开始，轻点查看实时数据"
        content.threadIdentifier = "boji.watch.live"
        var info: [String: Any] = ["boji_kind": "training", "boji_date": current.dateKey]
        if let owner = current.ownerID ?? BojiAppModel.shared.store.editingAccountID { info["boji_account"] = owner }
        content.userInfo = info
        let request = UNNotificationRequest(identifier: notificationID(current.draftID), content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { _ in }
    }

    private func notificationID(_ id: UUID) -> String { "boji.watch.live." + id.uuidString }

    private func removeStartNotification(_ id: UUID) {
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: [notificationID(id)])
        center.removePendingNotificationRequests(withIdentifiers: [notificationID(id)])
    }

    // MARK: 前台、后台与账号

    private func appBecameActive() {
        guard let current = live else { return }
        removeStartNotification(current.draftID)
        reconcileWithStore()
        if live != nil { pushActivityUpdate() }
    }

    /// 本机记录里这一场已经结束 / 保存 / 删除了（消息丢了也能收尾）。只在记录已就绪、开练超过 2 分钟后判断。
    private func reconcileWithStore() {
        guard let current = live, !current.provisional else { return }
        // 开练 3 小时以上、本次启动后一直没收到这一场的任何数据：手表那边早已结束（消息丢了），收掉。
        if telemetryUpdatedAt == nil, Date().timeIntervalSince(current.startedAt) > 3 * 3600 {
            finish(current, endActivity: true)
            return
        }
        let store = BojiAppModel.shared.store
        guard store.editingAccountID != nil, let date = ClubDates.date(fromKey: current.dateKey),
              Date().timeIntervalSince(current.startedAt) > 120 else { return }
        let day = store.log(for: date)
        if let session = day.workoutSessions?.first(where: { $0.id == current.sessionID }) {
            if session.cancelledAt != nil || session.savedAt != nil {
                finish(current, endActivity: true)
            }
        } else if (day.deletedWorkoutSessionIDs ?? []).contains(current.sessionID.uuidString.lowercased()) {
            finish(current, endActivity: true)
        }
    }

    /// 后台被手表拉起、界面还没出现：先把账号和本机记录接上（和界面上的账号激活同一套，界面出现后重复调用无副作用），
    /// 让暂存的开练草稿、组事件立即入账。设备锁着时本机记录读不了（完全保护），等解锁后由界面接上。
    func bootstrapHeadlessIfNeeded() {
        let model = BojiAppModel.shared
        let store = model.store
        // 账号已经接上：开练消息 / 组事件会在各自的处理里冲刷暂存，这里不重复（避免在处理开练消息的中途重入）。
        guard store.editingAccountID == nil else { return }
        guard !bootstrapping, UIApplication.shared.isProtectedDataAvailable else { return }
        bootstrapping = true
        Task { @MainActor in
            defer { self.bootstrapping = false }
            let account = model.account
            if account.user == nil, case .checking = account.phase {
                Task { @MainActor in await account.restore() }
                for _ in 0..<40 where account.user == nil {
                    try? await Task.sleep(for: .milliseconds(250))
                }
            }
            guard let user = account.user, store.editingAccountID == nil else {
                model.watchSync.flushUnresolvedEvents()
                return
            }
            let allowed = user.membership?.active == true || account.isPreviewAccount
            TrainingActivityService.shared.activate(user.id)
            model.runTrackStore.activate(accountID: user.id)
            store.activateAccount(user.id, profile: user.profile)
            store.memberWritesAllowed = allowed
            store.memberCloudSyncAllowed = allowed
            model.runTrackStore.memberWritesAllowed = allowed
            model.watchSync.bind(store: store, airpods: model.airpods, flywheel: model.imuFlywheel)
            model.watchSync.syncPlan(from: store, on: Date())
            if self.live != nil { self.pushActivityUpdate() }
            await self.uploadPushToStartToken()
        }
    }

    private static let sharedEncoder = JSONEncoder()

    private func persist() {
        if let live, !live.provisional, let data = try? Self.sharedEncoder.encode(live) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        } else {
            UserDefaults.standard.removeObject(forKey: defaultsKey)
        }
    }

    // MARK: iOS 17：训练镜像

    @available(iOS 17.0, *)
    private func installMirroringHandler() {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        healthStore.workoutSessionMirroringStartHandler = { session in
            Task { @MainActor in WatchLiveWorkoutCoordinator.shared.adoptMirroredSession(session) }
        }
    }

    @available(iOS 17.0, *)
    private func adoptMirroredSession(_ session: HKWorkoutSession) {
        mirroredGeneration += 1
        let generation = mirroredGeneration
        let delegate = BojiMirroredWorkoutDelegate()
        delegate.onStateChange = { [weak self] state in
            Task { @MainActor in self?.mirroredStateChanged(state, generation: generation) }
        }
        session.delegate = delegate
        mirroredSession = session
        mirroredDelegate = delegate
        let config = session.workoutConfiguration
        if live == nil, config.activityType != .traditionalStrengthTraining {
            // 开练消息还没到：先按镜像会话的运动类型开实时活动，消息到了再补全名字和场次。
            // 力量训练要等开练消息（需要组数），一般同时就到。
            let started = session.startDate ?? Date()
            let kind = Self.runKind(for: config)
            let placeholder = UUID()
            live = LiveSession(draftID: placeholder, sessionID: placeholder, dateKey: ClubDates.key(started),
                               title: kind.title, runRaw: kind.rawValue, ownerID: nil, startedAt: started,
                               totalSets: 0, completedSets: 0, provisional: true)
        }
        if live != nil { ensureLiveActivity() }
        bootstrapHeadlessIfNeeded()
    }

    @available(iOS 17.0, *)
    private func mirroredStateChanged(_ state: HKWorkoutSessionState, generation: Int) {
        guard generation == mirroredGeneration, live != nil else { return }
        switch state {
        case .paused:
            if !isPaused { isPaused = true; pushActivityUpdate() }
        case .running:
            if isPaused { isPaused = false; pushActivityUpdate() }
        case .ended, .stopped:
            // 手表切段（力量 ↔ 有氧）也会结束当前这段镜像，随后会镜像新的一段。20 秒后还没有新的一段、手表也没再上报数据，才算结束。
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(20))
                guard let self, generation == self.mirroredGeneration, let current = self.live, !self.isTelemetryFresh else { return }
                self.watchWorkoutEnded(sessionID: current.sessionID)
            }
        default:
            break
        }
    }

    @available(iOS 17.0, *)
    private static func runKind(for config: HKWorkoutConfiguration) -> BojiWatchRunKind {
        switch config.activityType {
        case .running: return config.locationType == .outdoor ? .outdoor : .machine(.treadmill)
        case .walking: return .machine(.inclineWalker)
        case .stairClimbing: return .machine(.stairClimber)
        case .cycling: return .machine(.cycling)
        case .elliptical: return .machine(.elliptical)
        case .rowing: return .machine(.rowing)
        case .crossCountrySkiing: return .machine(.skiErg)
        case .jumpRope: return .machine(.jumpRope)
        case .swimming: return .machine(.swimming)
        default: return .machine(.general)
        }
    }

    // MARK: iOS 17.2：push-to-start（后台开不了实时活动时请服务器代开）

    @available(iOS 17.2, *)
    private func observePushToStartToken() {
        pushToStartTask?.cancel()
        pushToStartTask = Task { @MainActor [weak self] in
            for await data in Activity<TrainingActivityAttributes>.pushToStartTokenUpdates {
                let token = data.map { String(format: "%02x", $0) }.joined()
                UserDefaults.standard.set(token, forKey: "boji.liveActivity.pushToStartToken")
                await self?.uploadPushToStartToken()
            }
        }
    }

    /// 把 push-to-start 令牌登记到服务器（同一账号同一令牌只传一次）。服务器接口见《服务端接口说明》。
    func uploadPushToStartToken() async {
        guard let token = UserDefaults.standard.string(forKey: pushToStartTokenKey) else { return }
        let account = BojiAppModel.shared.account
        guard let owner = account.user?.id, !account.isPreviewAccount else { return }
        let digest = "\(owner)/\(token)"
        guard UserDefaults.standard.string(forKey: pushToStartUploadedKey) != digest else { return }
        let environment = (Bundle.main.object(forInfoDictionaryKey: "BojiAPNSEnvironment") as? String) ?? "production"
        let body: [String: Any] = [
            "device_id": Self.installationID,
            "token": token,
            "environment": environment,
            "attributes_type": "TrainingActivityAttributes"
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return }
        do {
            let response = try await account.cloudRequest(path: "/me/live-activity/push-to-start-token", method: "PUT",
                                                          body: data, expectedUserID: owner)
            if (200..<300).contains(response.statusCode) {
                UserDefaults.standard.set(digest, forKey: pushToStartUploadedKey)
            }
        } catch { }
    }

    /// 请服务器用 push-to-start 开这一场的实时活动。属性和内容与本地开的完全同一份结构（JSON 原样放进 APNs 负载）。
    @available(iOS 17.2, *)
    private func requestRemoteStart(_ current: LiveSession) async -> Bool {
        let account = BojiAppModel.shared.account
        guard let owner = account.user?.id, current.ownerID == nil || current.ownerID == owner,
              !account.isPreviewAccount else { return false }
        let service = TrainingActivityService.shared
        service.prepareHeadless(ownerID: owner)
        let elapsed = currentElapsed(at: Date())
        let state: TrainingActivityAttributes.ContentState
        if current.isIndoorCardio {
            state = service.cardioState(machine: current.machine?.title ?? current.title, elapsedSeconds: elapsed,
                                        distanceKM: distanceKM, calories: Int(activeEnergyKcal.rounded()),
                                        heartRateBPM: heartRateBPM, isPaused: isPaused)
        } else if current.isRun {
            state = service.runningState(workoutName: current.title, elapsedSeconds: elapsed, distanceKM: distanceKM,
                                         paceLabel: BojiRunMath.paceLabel(secondsPerKM: BojiRunMath.paceSecondsPerKM(durationSeconds: elapsed, distanceKM: distanceKM)),
                                         heartRateBPM: heartRateBPM, isPaused: isPaused)
        } else {
            state = service.strengthStartState(workoutName: current.title, totalSets: max(1, current.totalSets),
                                               completedSets: current.completedSets)
        }
        guard let payload = service.remoteStartPayload(workoutName: current.title, startedAt: current.startedAt,
                                                       dateKey: current.dateKey, state: state),
              let attributes = try? JSONSerialization.jsonObject(with: payload.attributes),
              let contentState = try? JSONSerialization.jsonObject(with: payload.contentState) else { return false }
        let environment = (Bundle.main.object(forInfoDictionaryKey: "BojiAPNSEnvironment") as? String) ?? "production"
        let body: [String: Any] = [
            "device_id": Self.installationID,
            "environment": environment,
            "attributes_type": "TrainingActivityAttributes",
            "attributes": attributes,
            "content_state": contentState,
            "alert": ["title": "训练进行中", "body": "\(current.title) 已在 Apple Watch 上开始"],
            "dedupe_key": current.draftID.uuidString.lowercased()
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return false }
        let backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "boji.liveActivity.remoteStart")
        defer { if backgroundTask != .invalid { UIApplication.shared.endBackgroundTask(backgroundTask) } }
        do {
            let response = try await account.cloudRequest(path: "/me/live-activity/start", method: "POST", body: data,
                                                          expectedUserID: owner, deadline: Date().addingTimeInterval(15))
            return (200..<300).contains(response.statusCode)
        } catch {
            return false
        }
    }

    /// 和远程推送登记用同一个安装标识（ClubPushService 也读写这个键）。
    private static var installationID: String {
        if let saved = UserDefaults.standard.string(forKey: "club.push.installation"), UUID(uuidString: saved) != nil { return saved }
        let value = UUID().uuidString.lowercased()
        UserDefaults.standard.set(value, forKey: "club.push.installation")
        return value
    }
}

/// iOS 17：镜像会话的代理。HealthKit 对代理是弱引用，由中枢持有。
@available(iOS 17.0, *)
private final class BojiMirroredWorkoutDelegate: NSObject, HKWorkoutSessionDelegate {
    var onStateChange: ((HKWorkoutSessionState) -> Void)?

    func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
                        from fromState: HKWorkoutSessionState, date: Date) {
        onStateChange?(toState)
    }

    func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {}
}

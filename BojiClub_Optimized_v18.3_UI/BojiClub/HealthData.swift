import Foundation
import HealthKit
import Combine
import CoreLocation

struct HealthSource: Codable, Hashable, Identifiable {
    var id: String
    var name: String
}

struct HealthMetric: Codable {
    var value: Double
    var source: HealthSource
    var availableSources: [HealthSource]?
    var recordedAt: Date? = nil
}

struct DeviceWorkout: Codable, Identifiable {
    var id: String
    var name: String
    var start: Date
    var end: Date
    var minutes: Double
    var calories: Double?
    var source: HealthSource
    var activityKind: String? = nil
    var averageHeartRate: Double? = nil
    var distanceKM: Double? = nil
    var elevationGainMeters: Double? = nil
    /// BUILD170：薄肌手表端把一场训练分成几段（力量 / 有氧各一段）写进健康时的同场编号。
    var segmentGroup: String? = nil
    /// 合并显示时，组成这一场的各段运动名称（例如「力量训练 + 跑步」）。
    var segmentNames: [String]? = nil

    var comparableKind: String? {
        if let activityKind, activityKind != "other" { return activityKind }
        return ["跑步": "running", "步行": "walking", "骑行": "cycling", "游泳": "swimming",
                "力量训练": "strength", "间歇训练": "interval", "瑜伽": "yoga", "徒步": "hiking", "划船": "rowing",
                "滑雪机": "skiing", "椭圆机": "elliptical", "爬楼梯": "stairs", "跳绳": "jumpRope", "舞蹈": "dance",
                "混合有氧": "mixedCardio"][name]
    }
}

struct HealthWeightSample: Codable, Identifiable {
    var id: String
    var externalID: String
    var date: Date
    var kilograms: Double
    var source: HealthSource
}
private struct HealthWeightCache: Codable {
    var anchor: Data? = nil
    var samples: [String: HealthWeightSample] = [:]
    var deleted: [String: [String]] = [:]
}

struct HealthDay: Codable {
    var date: String
    var timeZone: String
    var updatedAt: Date
    var steps: HealthMetric?
    var activeEnergy: HealthMetric?
    var heartRate: HealthMetric?
    var restingHeartRate: HealthMetric?
    var sleep: HealthMetric?
    // Local display only. Cloud analysis retains the existing calendar-day sleep contract.
    var nightSleep: HealthMetric? = nil
    var nightSleepStart: Date? = nil
    var nightSleepEnd: Date? = nil
    var napSleep: HealthMetric? = nil
    var recentBodyMass: HealthMetric? = nil
    var recentBodyFatPercentage: HealthMetric? = nil
    var recentWaistCircumference: HealthMetric? = nil
    // Optional HealthKit measurements stay separate from manually entered logs.
    var bodyMass: HealthMetric?
    var bodyFatPercentage: HealthMetric?
    var leanBodyMass: HealthMetric?
    var height: HealthMetric?
    var bodyMassIndex: HealthMetric?
    var waistCircumference: HealthMetric?
    // Local-only extended Apple Health telemetry & recovery metrics (not sent to cloud schema).
    var hrvSDNN: HealthMetric? = nil
    var vo2Max: HealthMetric? = nil
    var respiratoryRate: HealthMetric? = nil
    var oxygenSaturation: HealthMetric? = nil
    var heartRateRecovery: HealthMetric? = nil
    var basalEnergy: HealthMetric? = nil
    var exerciseMinutes: HealthMetric? = nil
    var distanceKM: HealthMetric? = nil
    var flightsClimbed: HealthMetric? = nil
    var sleepDeepMinutes: Double? = nil
    var sleepCoreMinutes: Double? = nil
    var sleepREMMinutes: Double? = nil
    var workouts: [DeviceWorkout] = []
    var weightSamples: [HealthWeightSample]? = nil
    var deletedWeightSampleIDs: [String]? = nil
    var totalEnergyBurned: Double? {
        guard basalEnergy != nil || activeEnergy != nil else { return nil }
        return (basalEnergy?.value ?? 0) + (activeEnergy?.value ?? 0)
    }
    var hasData: Bool {
        steps != nil || activeEnergy != nil || heartRate != nil || restingHeartRate != nil || sleep != nil || nightSleep != nil ||
        hrvSDNN != nil || vo2Max != nil || respiratoryRate != nil || oxygenSaturation != nil ||
        heartRateRecovery != nil || basalEnergy != nil || exerciseMinutes != nil || distanceKM != nil || flightsClimbed != nil ||
        !(weightSamples ?? []).isEmpty || !(deletedWeightSampleIDs ?? []).isEmpty || bodyMass != nil || bodyFatPercentage != nil || leanBodyMass != nil || height != nil || bodyMassIndex != nil || waistCircumference != nil || !workouts.isEmpty
    }
    var sharingSummary: HealthDay {
        var shared = self
        shared.nightSleep = nil; shared.nightSleepStart = nil; shared.nightSleepEnd = nil; shared.napSleep = nil
        shared.recentBodyMass = nil; shared.recentBodyFatPercentage = nil; shared.recentWaistCircumference = nil
        shared.hrvSDNN = nil; shared.vo2Max = nil; shared.respiratoryRate = nil; shared.oxygenSaturation = nil
        shared.heartRateRecovery = nil; shared.basalEnergy = nil; shared.exerciseMinutes = nil
        shared.distanceKM = nil; shared.flightsClimbed = nil
        shared.sleepDeepMinutes = nil; shared.sleepCoreMinutes = nil; shared.sleepREMMinutes = nil
        shared.steps?.availableSources = nil; shared.activeEnergy?.availableSources = nil
        shared.heartRate?.availableSources = nil; shared.restingHeartRate?.availableSources = nil; shared.sleep?.availableSources = nil
        shared.bodyMass?.availableSources = nil; shared.bodyFatPercentage?.availableSources = nil
        shared.leanBodyMass?.availableSources = nil; shared.height?.availableSources = nil
        shared.bodyMassIndex?.availableSources = nil; shared.waistCircumference?.availableSources = nil
        return shared
    }
    /// 发给云端 AI 的健康汇总：只留服务端校验认得的数值指标，并逐项卡在校验范围内
    /// （一项超范围会让整份日报请求被判无效，服务端兜底时会悄悄把整份健康数据丢掉）。
    /// 手表训练列表暂不发送：没有「同一场训练」的合并信息时，模型会把手表训练和 App 记的组数重复相加。
    var aiSummary: HealthDay {
        var shared = sharingSummary
        shared.workouts = []
        shared.weightSamples = nil
        shared.deletedWeightSampleIDs = nil
        func inRange(_ metric: HealthMetric?, _ range: ClosedRange<Double>) -> HealthMetric? {
            guard let metric, metric.value.isFinite, range.contains(metric.value) else { return nil }
            return metric
        }
        shared.steps = inRange(shared.steps, 0...300_000)
        shared.activeEnergy = inRange(shared.activeEnergy, 0...30_000)
        shared.heartRate = inRange(shared.heartRate, 0...350)
        shared.restingHeartRate = inRange(shared.restingHeartRate, 0...350)
        shared.sleep = inRange(shared.sleep, 0...24)
        shared.bodyMass = inRange(shared.bodyMass, 20...400)
        shared.bodyFatPercentage = inRange(shared.bodyFatPercentage, 0...100)
        shared.leanBodyMass = inRange(shared.leanBodyMass, 1...400)
        shared.height = inRange(shared.height, 50...250)
        shared.bodyMassIndex = inRange(shared.bodyMassIndex, 5...100)
        shared.waistCircumference = inRange(shared.waistCircumference, 20...300)
        return shared
    }
    var hasAIData: Bool {
        steps != nil || activeEnergy != nil || heartRate != nil || restingHeartRate != nil || sleep != nil
            || bodyMass != nil || bodyFatPercentage != nil || leanBodyMass != nil || height != nil
            || bodyMassIndex != nil || waistCircumference != nil
    }
    var sources: [HealthSource] {
        let metrics = [steps, activeEnergy, basalEnergy, heartRate, restingHeartRate, sleep, bodyMass, bodyFatPercentage,
                       leanBodyMass, height, bodyMassIndex, waistCircumference, hrvSDNN, vo2Max, respiratoryRate,
                       oxygenSaturation, heartRateRecovery, exerciseMinutes, distanceKM, flightsClimbed]
        return Array(Set(metrics.compactMap { $0?.source } + workouts.map(\.source))).sorted { $0.name < $1.name }
    }
    static func deduplicated(_ values: [DeviceWorkout], preferred: String) -> [DeviceWorkout] {
        let ordered = values.sorted {
            let l = $0.source.id == preferred ? 0 : $0.source.id == "tcx" ? 2 : 1
            let r = $1.source.id == preferred ? 0 : $1.source.id == "tcx" ? 2 : 1
            return l == r ? $0.id < $1.id : l < r
        }
        var result: [DeviceWorkout] = []
        for workout in ordered {
            let duplicate = result.contains { existing in
                if existing.id == workout.id { return true }
                // Different activities or two entries from one device are not proven duplicates.
                guard existing.source.id != workout.source.id,
                      let kind = existing.comparableKind, kind == workout.comparableKind else { return false }
                let overlap = min(existing.end, workout.end).timeIntervalSince(max(existing.start, workout.start))
                let longest = max(existing.end.timeIntervalSince(existing.start), workout.end.timeIntervalSince(workout.start))
                return longest > 0 && overlap / longest > 0.8
            }
            if !duplicate { result.append(workout) }
        }
        return result.sorted { $0.start < $1.start }
    }
}

struct HealthShareReviewRequest: Identifiable {
    let id = UUID()
    let ownerID: Int
    let date: Date
    let summary: HealthDay
    let expectedSharedHealth: Data?
    let expectedWorkout: Data?
    let expectedSessionID: UUID?
    var allowsLink: Bool { expectedWorkout != nil }

    init(ownerID: Int, date: Date, summary: HealthDay, day: DayLog, allowsLink: Bool) {
        self.ownerID = ownerID; self.date = date; self.summary = summary
        expectedSessionID = day.activeWorkoutSessionID
        expectedSharedHealth = HealthShareConsent.encoded(day.health)
        expectedWorkout = allowsLink && day.trainingLog.completedSets > 0 ? HealthShareConsent.workoutContext(day) : nil
    }
}

enum HealthShareConsent {
    static let disclosure = "核对后把这一份健康汇总与关联的训练保存在这台设备。日报自动同步可以在隐私设置单独开启。"
    static func encoded<T: Encodable>(_ value: T) -> Data? {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return try? encoder.encode(value)
    }
    private struct WorkoutContext: Encodable {
        let exercises: [Exercise]
        let startedAt, endedAt, savedAt: Date?
        let linkedID: String?
        let sessionID: UUID?
    }
    static func workoutContext(_ day: DayLog) -> Data? {
        let selected = day.trainingLog
        return encoded(WorkoutContext(exercises:selected.exercises,startedAt:selected.workoutStartedAt,endedAt:selected.workoutEndedAt,savedAt:selected.workoutSavedAt,linkedID:selected.linkedDeviceWorkoutID,sessionID:day.activeWorkoutSessionID))
    }
    static func initialWorkoutID(_ request: HealthShareReviewRequest, day: DayLog) -> String? {
        guard request.allowsLink else { return nil }
        if let linked = day.linkedDeviceWorkoutID, request.summary.workouts.contains(where: { $0.id == linked }) { return linked }
        let suggestions = WorkoutAssociation.suggestedIDs(for:day,workouts:request.summary.workouts)
        return suggestions.count == 1 ? suggestions.first : nil
    }
    static func issue(_ request: HealthShareReviewRequest, workoutID: String?, current: DayLog, ownerID: Int?, now: Date = Date()) -> String? {
        guard ownerID == request.ownerID else { return "账号已变化，请重新打开健康确认页。" }
        guard !ClubDates.isFuture(request.date,now:now), request.summary.date == ClubDates.key(request.date) else { return "健康数据日期不匹配，请重新读取。" }
        guard request.summary.hasData else { return "这一天没有可分享的健康数据。" }
        guard valid(request.summary) else { return "健康记录内容异常，请刷新后重新核对。" }
        guard let baseline = request.expectedSharedHealth, baseline == encoded(current.health) else { return "已分享的健康记录发生变化，请重新打开确认页。" }
        if request.expectedSessionID != current.activeWorkoutSessionID { return "当前训练已切换，请重新打开核对页。" }
        if let workoutID {
            if current.workoutSessions?.contains(where: { $0.id != current.activeWorkoutSessionID && $0.linkedDeviceWorkoutID == workoutID }) == true {
                return "这条设备记录已关联当天另一次训练，请选择另一条，或先取消原关联。"
            }
            guard let context = request.expectedWorkout, current.trainingLog.completedSets > 0, context == workoutContext(current) else { return "本次训练发生变化，请重新核对后关联。" }
            guard request.summary.workouts.contains(where: { $0.id == workoutID && ClubDates.key($0.start) == request.summary.date }) else { return "所选设备训练不属于这一天，请重新选择。" }
        }
        return nil
    }
    private static func valid(_ summary: HealthDay) -> Bool {
        func number(_ value: Double?) -> Bool { value.map { $0.isFinite && (0...10_000_000).contains($0) } ?? true }
        func bounded(_ metric: HealthMetric?, _ range: ClosedRange<Double>) -> Bool {
            guard let metric else { return true }
            return range.contains(metric.value) && (metric.recordedAt?.timeIntervalSinceReferenceDate.isFinite ?? true)
        }
        guard summary.updatedAt.timeIntervalSinceReferenceDate.isFinite,
              [summary.steps,summary.activeEnergy,summary.heartRate,summary.restingHeartRate,summary.sleep,
               summary.bodyMass,summary.bodyFatPercentage,summary.leanBodyMass,summary.height,
               summary.bodyMassIndex,summary.waistCircumference].allSatisfy({ number($0?.value) }),
              Set(summary.workouts.map(\.id)).count == summary.workouts.count,
              bounded(summary.bodyMass, 20...400), bounded(summary.bodyFatPercentage, 0...100),
              bounded(summary.leanBodyMass, 1...400), bounded(summary.height, 50...250),
              bounded(summary.bodyMassIndex, 5...100), bounded(summary.waistCircumference, 20...300) else { return false }
        return summary.workouts.allSatisfy {
            !$0.id.isEmpty && $0.start.timeIntervalSinceReferenceDate.isFinite && $0.end.timeIntervalSinceReferenceDate.isFinite &&
            $0.end > $0.start && number($0.minutes) && number($0.calories) && number($0.averageHeartRate) && ClubDates.key($0.start) == summary.date
        }
    }
}

private struct HealthLocalState: Codable {
    var enabled = false
    var writeWorkoutsEnabled = false
    var writtenWorkoutSessionIDs: [String] = []
    var preferredSource = ""
    var days: [String: HealthDay] = [:]
    var imported: [DeviceWorkout] = []

    private enum CodingKeys: String, CodingKey {
        case enabled, writeWorkoutsEnabled, writtenWorkoutSessionIDs, preferredSource, days, imported
    }

    init(enabled: Bool = false, writeWorkoutsEnabled: Bool = false, writtenWorkoutSessionIDs: [String] = [],
         preferredSource: String = "", days: [String: HealthDay] = [:], imported: [DeviceWorkout] = []) {
        self.enabled = enabled
        self.writeWorkoutsEnabled = writeWorkoutsEnabled
        self.writtenWorkoutSessionIDs = writtenWorkoutSessionIDs
        self.preferredSource = preferredSource
        self.days = days
        self.imported = imported
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try values.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        writeWorkoutsEnabled = try values.decodeIfPresent(Bool.self, forKey: .writeWorkoutsEnabled) ?? false
        writtenWorkoutSessionIDs = try values.decodeIfPresent([String].self, forKey: .writtenWorkoutSessionIDs) ?? []
        preferredSource = try values.decodeIfPresent(String.self, forKey: .preferredSource) ?? ""
        days = try values.decodeIfPresent([String: HealthDay].self, forKey: .days) ?? [:]
        imported = try values.decodeIfPresent([DeviceWorkout].self, forKey: .imported) ?? []
    }
}

/// 旧版「Apple 健康日报同步」已并入云端 AI 开关：健康汇总随云端 AI 同一个同意一起用于日报和周报。
/// 这里只保留对旧版本地标记的清理（注销账号时调用）。
enum ReportHealthSharing {
    static func key(_ owner: Int) -> String { "health.report-sharing.user-\(owner)" }

    static func erase(owner: Int) {
        UserDefaults.standard.removeObject(forKey: key(owner))
        UserDefaults.standard.removeObject(forKey: key(owner) + ".pending")
    }
}

@MainActor
final class HealthDataService: ObservableObject {

    @Published private(set) var days: [String: HealthDay] = [:] {
        // BUILD178g：给界面层的缓存做失效判断用（不发布）。
        didSet { daysRevision &+= 1 }
    }
    private(set) var daysRevision = 0
    @Published private(set) var busy = false
    @Published private(set) var enabled = false
    @Published private(set) var writeWorkoutsEnabled = false
    @Published private(set) var preferredSource = ""
    /// #2：某天「有步数却完全读不到活动能量」= 大概率是这台手机在「健康 → 数据访问」里没勾选「活动能量」。
    /// HealthKit 不告诉 App 读取权限是否被拒，只能这样推断，用来在界面上给出去开启的提示。
    @Published private(set) var activeEnergyReadable: [String: Bool] = [:]
    func activeEnergyLikelyDenied(on date: Date) -> Bool { activeEnergyReadable[ClubDates.key(date)] == false }
    /// BUILD179 #1：「活动能量 · 未授权」点了没反应。
    /// 根因：老版本升级上来的用户 `enabled` 已经是 true，界面只会跳去身体页，
    /// 新版本新增的读取类型（活动能量 / 静息代谢 / HRV…）从来没有再申请过，系统也就不会弹窗。
    /// 这里先问系统「还有没有没决定过的类型」，有就补弹一次授权；然后强制刷新。
    /// 返回值：刷新后这一天的活动能量是否仍然读不到（true = 需要引导用户去「健康」App 手动打开）。
    @discardableResult
    func repairReadAuthorization(on date: Date = Date()) async -> Bool {
        guard available, accountID != nil, storageAvailable else { return true }
        if !enabled {
            await connect(on: date)
            return activeEnergyLikelyDenied(on: date)
        }
        var needsPrompt = true
        if let status = try? await health.statusForAuthorizationRequest(toShare: [], read: readTypes) {
            needsPrompt = status == .shouldRequest
        }
        if needsPrompt {
            do { try await health.requestAuthorization(toShare: [], read: readTypes) } catch {
                message = "未能完成健康数据授权：\(AppErrorText.message(error))"
            }
        }
        await refresh(date, force: true)
        return activeEnergyLikelyDenied(on: date)
    }
    @Published var message: String?
    private let health = HKHealthStore()
    @Published private(set) var writeWeightsEnabled = false
    private var weightCache = HealthWeightCache()
    private var weightCacheAvailable = true
    private var accountID: Int?
    var currentAccountID: Int? { accountID }
    private var generation = UUID()
    private var imported: [DeviceWorkout] = []
    private var writtenWorkoutSessionIDs = Set<String>()
    private var writeInProgress = Set<String>()
    private var storageAvailable = true
    private var queryCancellations: [UUID: () -> Void] = [:]
    private func cancelQuery(_ id: UUID) { queryCancellations.removeValue(forKey: id)?() }
    private func finishQuery(_ id: UUID) -> Bool {
        if let _ = queryCancellations.removeValue(forKey: id) { return true }
        return false
    }
    private func cancelQueries() {
        let cancellations = Array(queryCancellations.values)
        queryCancellations.removeAll()
        cancellations.forEach { $0() }
    }
    var available: Bool { HKHealthStore.isHealthDataAvailable() }
    func connectionStatus(for date: Date) -> String {
        guard available else { return "此设备不支持 Apple 健康" }
        guard enabled else { return "尚未请求 Apple 健康读取授权" }
        if let day=summary(for:date), day.sources.contains(where:{$0.id != "tcx"}) { return "已读取到所选日期的健康数据" }
        return "已请求读取授权，所选日期暂未读到数据"
    }
    var sources: [HealthSource] {
        let values = days.values.flatMap { day in
            [day.steps, day.activeEnergy, day.heartRate, day.restingHeartRate, day.sleep].flatMap { $0?.availableSources ?? [] } + day.sources
        }
        return Array(Set(values)).filter { $0.id != "tcx" }.sorted { $0.name < $1.name }
    }
    private var file: URL? {
        guard let accountID else { return nil }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("BojiClub/health-user-\(accountID).json")
    }
    func activate(_ id: Int?) {
        guard accountID != id else { return }
        cancelQueries()
        generation = UUID(); accountID = id; days = [:]; imported = []; enabled = false; writeWorkoutsEnabled = false
        weightCache = HealthWeightCache(); weightCacheAvailable = true
        writeWeightsEnabled = id.map { UserDefaults.standard.bool(forKey: "health.write-weight.user-\($0)") } ?? false
        if let weightFile, FileManager.default.fileExists(atPath: weightFile.path) {
            do {
                weightCache = try JSONDecoder().decode(HealthWeightCache.self, from: Data(contentsOf: weightFile))
                migrateProtectionIfNeeded(weightFile)
            } catch { weightCacheAvailable = false; message = "体重同步缓存无法读取，原文件保留。" }
        }
        writtenWorkoutSessionIDs = []; busy = false; preferredSource = ""; message = nil; storageAvailable = true
        guard let file, FileManager.default.fileExists(atPath: file.path) else { return }
        do {
            let saved = try JSONDecoder().decode(HealthLocalState.self, from: Data(contentsOf: file))
            migrateProtectionIfNeeded(file)
            enabled = saved.enabled; writeWorkoutsEnabled = saved.writeWorkoutsEnabled
            writtenWorkoutSessionIDs = Set(saved.writtenWorkoutSessionIDs)
            preferredSource = saved.preferredSource; days = saved.days; imported = saved.imported
        } catch { storageAvailable = false; message = "本机健康记录暂时无法读取，请解锁设备后重启 App。" }
    }
    private func migrateProtectionIfNeeded(_ url: URL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path),
              let current = (try? fm.attributesOfItem(atPath: url.path)[.protectionKey]) as? FileProtectionType,
              current == .complete else { return }
        try? fm.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: url.path)
    }
    @discardableResult
    func eraseAccountData(_ id: Int) -> Bool {
        if accountID == id { cancelQueries(); generation = UUID() }
        let target = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("BojiClub/health-user-\(id).json")
        do { if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) } }
        catch { return false }
        let weights = target.deletingLastPathComponent().appendingPathComponent("health-weights-user-\(id).json")
        do { if FileManager.default.fileExists(atPath: weights.path) { try FileManager.default.removeItem(at: weights) } } catch { return false }
        UserDefaults.standard.removeObject(forKey: "health.write-weight.user-\(id)")
        if accountID == id {
            weightCache = HealthWeightCache(); writeWeightsEnabled = false
            days = [:]; imported = []; enabled = false; writeWorkoutsEnabled = false
            writtenWorkoutSessionIDs = []; busy = false; preferredSource = ""; message = nil
        }
        return true
    }
    private func save() throws {
        guard storageAvailable, let file else { throw HealthImportError.message("本机健康记录不可用，请解锁设备后重试。") }
        let state = HealthLocalState(enabled: enabled, writeWorkoutsEnabled: writeWorkoutsEnabled,
                                     writtenWorkoutSessionIDs: Array(writtenWorkoutSessionIDs).sorted(),
                                     preferredSource: preferredSource, days: days, imported: imported)
        let targetFile = file
        // 异步后台落盘，避免主线程同步 JSON 编码整份健康历史导致掉帧。
        Task.detached(priority: .utility) {
            do {
                try FileManager.default.createDirectory(at: targetFile.deletingLastPathComponent(), withIntermediateDirectories: true)
                var folder = targetFile.deletingLastPathComponent()
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try folder.setResourceValues(values)
                let data = try JSONEncoder().encode(state)
                try data.write(to: targetFile, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            } catch {}
        }
    }
    private var readTypes: Set<HKObjectType> {
        var quantityIdentifiers: [HKQuantityTypeIdentifier] = [
            .stepCount, .activeEnergyBurned, .basalEnergyBurned,
            .appleExerciseTime, .distanceWalkingRunning, .flightsClimbed,
            .heartRate, .restingHeartRate, .heartRateVariabilitySDNN,
            .vo2Max, .respiratoryRate, .oxygenSaturation, .heartRateRecoveryOneMinute,
            .bodyMass, .bodyFatPercentage, .leanBodyMass, .height, .bodyMassIndex, .waistCircumference,
            // BUILD180 身体页：站立时间、步行平均心率、睡眠手腕温度（iOS 16+）、日照时间（iOS 17+）。
            .appleStandTime, .walkingHeartRateAverage, .appleSleepingWristTemperature
        ]
        if #available(iOS 17.0, *) { quantityIdentifiers.append(.timeInDaylight) }
        var types = Set<HKObjectType>(quantityIdentifiers.compactMap { HKObjectType.quantityType(forIdentifier: $0) })
        if let sleepType = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) {
            types.insert(sleepType)
        }
        types.insert(HKObjectType.workoutType())
        // BUILD180：活动圆环（只读，与 Apple Watch 上的三环一致）。
        types.insert(HKObjectType.activitySummaryType())
        return types
    }
    func connect(on date: Date = Date()) async {
        guard available, !busy, accountID != nil, storageAvailable else { message = "此设备暂时无法读取健康数据，请在 iPhone 真机上使用。"; return }
        let ticket = generation
        busy = true; message = nil
        // BUILD181：busy 必须无条件复位。原来授权后 `guard ticket == generation else { return }`
        // 在账号切换时会跳过 busy=false，导致之后所有 connect / 写入都被 guard !busy 永久拒绝，
        // 健康数据再也无法刷新。用 defer 覆盖所有提前返回路径。
        defer {
            if ticket == generation { busy = false }
        }
        do {
            var shareTypes: Set<HKSampleType> = [HKObjectType.workoutType(), HKSeriesType.workoutRoute()]
            if let distType = HKObjectType.quantityType(forIdentifier: .distanceWalkingRunning) {
                shareTypes.insert(distType)
            }
            // BUILD178d：训练消耗（有氧器械估算、力量训练在没有手表实测时的估算）写入「活动能量」。
            // 原来没申请这项写入权限，有氧的消耗样本一直静默写入失败。
            if let energyType = HKObjectType.quantityType(forIdentifier: .activeEnergyBurned) {
                shareTypes.insert(energyType)
            }
            if let massType = HKObjectType.quantityType(forIdentifier: .bodyMass) {
                shareTypes.insert(massType)
            }
            try await health.requestAuthorization(toShare: shareTypes, read: readTypes)
            guard ticket == generation else { return }
            let previousEnabled = enabled
            let previousWrite = writeWorkoutsEnabled
            enabled = true
            writeWorkoutsEnabled = true
            do { try save() } catch {
                enabled = previousEnabled
                writeWorkoutsEnabled = previousWrite
                throw error
            }
            busy = false
            await refresh(date, force: true)
            await backfillRecentDaysIfNeeded(from: date, daysBack: 14)
        } catch {
            guard ticket == generation else { return }
            message = "未能完成健康数据授权：\(AppErrorText.message(error))"; busy = false
        }
    }
    func setWorkoutWritingEnabled(_ enabled: Bool) async {
        guard available, !busy, accountID != nil, storageAvailable else {
            message = "请先连接 Apple 健康，再开启训练写入。"; return
        }
        let ticket = generation
        let previous = writeWorkoutsEnabled
        busy = true; message = nil
        do {
            var shareTypes: Set<HKSampleType> = [HKObjectType.workoutType(), HKSeriesType.workoutRoute()]
            if let distType = HKObjectType.quantityType(forIdentifier: .distanceWalkingRunning) {
                shareTypes.insert(distType)
            }
            // BUILD178d：训练消耗（有氧器械估算、力量训练在没有手表实测时的估算）写入「活动能量」。
            // 原来没申请这项写入权限，有氧的消耗样本一直静默写入失败。
            if let energyType = HKObjectType.quantityType(forIdentifier: .activeEnergyBurned) {
                shareTypes.insert(energyType)
            }
            try await health.requestAuthorization(
                toShare: enabled ? shareTypes : [],
                read: readTypes
            )
            guard ticket == generation else { return }
            if enabled && health.authorizationStatus(for: HKObjectType.workoutType()) != .sharingAuthorized {
                writeWorkoutsEnabled = false
                try save()
                message = "未授予训练写入权限。可在 iOS 健康的应用权限中开启后再试。"
                busy = false
                return
            }
            writeWorkoutsEnabled = enabled
            do { try save() } catch { writeWorkoutsEnabled = previous; throw error }
            message = enabled
                ? "已开启训练写入。训练时没有手表实测消耗时，会写入 App 估算的活动能量（可在设置中关闭）；不写入心率。"
                : "已关闭后续训练写入。此前保存到 Apple 健康的记录不会删除。"
        } catch {
            guard ticket == generation else { return }
            writeWorkoutsEnabled = previous
            message = "训练写入授权未完成：\(AppErrorText.message(error))"
        }
        if ticket == generation { busy = false }
    }

    func writeConfirmedRunWorkout(
        runID: UUID,
        start: Date,
        end: Date,
        distanceKM: Double,
        isOutdoor: Bool,
        pauseIntervals: [WorkoutPauseInterval] = [],
        routeLocations: [CLLocation] = [],
        energyKcal: Double? = nil
    ) async throws -> String {
        guard writeWorkoutsEnabled, available, let currentAccountID = accountID else {
            throw HealthImportError.message("请先在设备与健康设置中连接并开启训练写入。")
        }
        let sessionKey = "com.bojiclub.app.run.\(runID.uuidString.lowercased())"
        if writtenWorkoutSessionIDs.contains(sessionKey) { return "本次跑步路线已写入 Apple 健康。" }
        guard start < end, end <= Date() else {
            throw HealthImportError.message("跑步时间无效，暂不能写入 Apple 健康。")
        }
        let ticket = generation
        guard writeInProgress.insert(sessionKey).inserted else {
            throw HealthImportError.message("正在写入这次跑步，请稍候。")
        }
        defer { writeInProgress.remove(sessionKey) }
        // BUILD188 #12 R3：戴着手表跑步时，手表 App 自己会写一条跑步记录。这里再写一条，健康里就有两条、距离消耗翻倍。
        // 同一时间段已经有本 App（含手表 App）的训练记录：不再新建，只尝试把手机记的 GPS 路线挂到那一条上。
        let syncPredicate = HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeySyncIdentifier, allowedValues: [sessionKey])
        let windowExisting = try await samples(type: HKObjectType.workoutType(), start: start, end: end)
        let syncedExisting = try await samples(type: HKObjectType.workoutType(),
                                               start: start.addingTimeInterval(-86400),
                                               end: end.addingTimeInterval(86400),
                                               metadataPredicate: syncPredicate)
        let bundlePrefix = Bundle.main.bundleIdentifier ?? "com.bojiclub.app"
        if let existing = (syncedExisting + windowExisting).compactMap({ $0 as? HKWorkout }).first(where: {
            $0.metadata?[HKMetadataKeySyncIdentifier] as? String == sessionKey ||
            ($0.sourceRevision.source.bundleIdentifier.hasPrefix(bundlePrefix) &&
             min($0.endDate, end).timeIntervalSince(max($0.startDate, start)) > 60)
        }) {
            var attachedRoute = false
            if isOutdoor, routeLocations.count >= 2,
               health.authorizationStatus(for: HKSeriesType.workoutRoute()) == .sharingAuthorized {
                let routeBuilder = HKWorkoutRouteBuilder(healthStore: health, device: .local())
                do {
                    try await routeBuilder.insertRouteData(routeLocations)
                    attachedRoute = (try? await routeBuilder.finishRoute(with: existing, metadata: nil)) != nil
                } catch {
                    attachedRoute = false
                }
            }
            writtenWorkoutSessionIDs.insert(sessionKey)
            try save()
            return attachedRoute
                ? "手表已记录这次跑步，已把 GPS 路线补到那一条记录上。"
                : "手表已记录这次跑步，Apple 健康里没有重复创建。"
        }
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .running
        configuration.locationType = isOutdoor ? .outdoor : .indoor
        let builder = HKWorkoutBuilder(healthStore: health, configuration: configuration, device: .local())
        do {
            try await builder.addMetadata([
                HKMetadataKeySyncIdentifier: sessionKey,
                HKMetadataKeySyncVersion: 1,
                HKMetadataKeyWorkoutBrandName: "薄肌俱乐部"
            ])
            try await builder.beginCollection(at: start)
            // R4：没有手表记录时，补写这次跑步的活动能量（原来只写了距离，健康里这次跑步的消耗是 0）。
            if let kcal = energyKcal, kcal > 1,
               let energyType = HKQuantityType.quantityType(forIdentifier: .activeEnergyBurned),
               await ensureEnergyWriteAuthorized() {
                let energy = HKQuantitySample(type: energyType, quantity: HKQuantity(unit: .kilocalorie(), doubleValue: kcal),
                                              start: start, end: end,
                                              metadata: ["BojiEstimatedEnergy": true, "BojiEstimateMethod": "run"])
                try? await builder.addSamples([energy])
            }
            if distanceKM > 0.01, let distType = HKQuantityType.quantityType(forIdentifier: .distanceWalkingRunning) {
                let sample = HKQuantitySample(
                    type: distType,
                    quantity: HKQuantity(unit: .meter(), doubleValue: distanceKM * 1000.0),
                    start: start,
                    end: end
                )
                try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                    builder.add([sample]) { ok, error in
                        if let error { cont.resume(throwing: error) }
                        else if ok { cont.resume() }
                        else { cont.resume(throwing: HealthImportError.message("距离样本写入未完成。")) }
                    }
                }
            }
            let events = pauseIntervals
                .sorted(by: { $0.start < $1.start })
                .flatMap { interval -> [HKWorkoutEvent] in
                    guard let stop = interval.end else { return [] }
                    let clampedStart = max(start, interval.start)
                    let clampedEnd = min(end, stop)
                    guard clampedEnd > clampedStart else { return [] }
                    return [HKWorkoutEvent(type: .pause, dateInterval: DateInterval(start: clampedStart, duration: 0), metadata: nil),
                            HKWorkoutEvent(type: .resume, dateInterval: DateInterval(start: clampedEnd, duration: 0), metadata: nil)]
                }
            if !events.isEmpty { try await builder.addWorkoutEvents(events) }
            try await builder.endCollection(at: end)
            let workout = try await builder.finishWorkout()
            if let workout, isOutdoor, routeLocations.count >= 2,
               health.authorizationStatus(for: HKSeriesType.workoutRoute()) == .sharingAuthorized {
                let routeBuilder = HKWorkoutRouteBuilder(healthStore: health, device: .local())
                try await routeBuilder.insertRouteData(routeLocations)
                _ = try? await routeBuilder.finishRoute(with: workout, metadata: nil)
            }
            guard ticket == generation, accountID == currentAccountID else {
                return "跑步记录已写入 Apple 健康。"
            }
            writtenWorkoutSessionIDs.insert(sessionKey)
            try save()
            return isOutdoor && routeLocations.count >= 2
                ? "已将跑步里程与 GPS 路线写入 Apple 健康。"
                : "已将跑步记录写入 Apple 健康。"
        } catch {
            builder.discardWorkout()
            throw error
        }
    }

    /// Only called after the user confirms export on the completed-workout screen.
    /// The sync identifier makes retries idempotent when HealthKit already saved the sample.
    func hasWrittenWorkout(_ sessionID: UUID) -> Bool {
        writtenWorkoutSessionIDs.contains("com.bojiclub.app.workout." + sessionID.uuidString.lowercased())
    }
    static func activityType(for machine: BojiCardioMachineKind) -> HKWorkoutActivityType {
        switch machine {
        case .inclineWalker: return .walking
        case .stairClimber: return .stairClimbing
        case .treadmill: return .running
        case .cycling: return .cycling
        case .elliptical: return .elliptical
        case .rowing: return .rowing
        case .skiErg: return .crossCountrySkiing
        case .jumpRope: return .jumpRope
        case .swimming: return .swimming
        case .general: return .mixedCardio
        }
    }

    /// BUILD178d：老用户开启训练写入时还没有「活动能量」写入权限，写之前补申请一次（系统只对未决定的类型弹窗）。
    func ensureEnergyWriteAuthorized() async -> Bool {
        guard available, let energyType = HKObjectType.quantityType(forIdentifier: .activeEnergyBurned) else { return false }
        if health.authorizationStatus(for: energyType) == .sharingAuthorized { return true }
        if health.authorizationStatus(for: energyType) == .notDetermined {
            try? await health.requestAuthorization(toShare: [energyType], read: readTypes)
        }
        return health.authorizationStatus(for: energyType) == .sharingAuthorized
    }

    /// BUILD178d：这段时间里 Apple 健康已有的、来自其他设备（手表等）的活动能量合计；不含本 App 写入的。
    func measuredActiveEnergy(start: Date, end: Date) async -> Double {
        guard available, end > start else { return 0 }
        let type = HKQuantityType(.activeEnergyBurned)
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: [.strictStartDate])
        let own = Bundle.main.bundleIdentifier ?? "com.bojiclub.app"
        let store = health
        return await withCheckedContinuation { (continuation: CheckedContinuation<Double, Never>) in
            let query = HKStatisticsQuery(quantityType: type, quantitySamplePredicate: predicate, options: [.cumulativeSum, .separateBySource]) { _, stats, _ in
                let total = (stats?.sources ?? []).filter { $0.bundleIdentifier != own }
                    .compactMap { stats?.sumQuantity(for: $0)?.doubleValue(for: .kilocalorie()) }
                    .filter { $0.isFinite && $0 > 0 }
                    .reduce(0, +)
                continuation.resume(returning: total)
            }
            store.execute(query)
        }
    }

    func writeConfirmedWorkout(
        sessionID: UUID,
        start: Date,
        end: Date,
        completedSets: Int,
        expectedOwner: Int? = nil,
        pauseIntervals: [WorkoutPauseInterval] = [],
        activityType: HKWorkoutActivityType = .traditionalStrengthTraining,
        isIndoor: Bool = true,
        totalDistanceKM: Double? = nil,
        totalEnergyKcal: Double? = nil,
        totalFloors: Int? = nil
    ) async throws -> String {
        guard writeWorkoutsEnabled, available, accountID != nil else {
            throw HealthImportError.message("请先在设备与健康设置中连接并开启训练写入。")
        }
        let ticket = generation
        let capturedAccountID = accountID
        guard expectedOwner == nil || capturedAccountID == expectedOwner else { throw CancellationError() }
        func validateOwner() throws {
            guard !Task.isCancelled, ticket == generation, capturedAccountID == accountID, writeWorkoutsEnabled else { throw CancellationError() }
        }
        try validateOwner()
        guard (completedSets > 0 || activityType != .traditionalStrengthTraining), start < end, end <= Date() else {
            throw HealthImportError.message("本次训练缺少有效的开始、结束时间或完成记录，暂不能写入。")
        }
        let sessionKey = "com.bojiclub.app.workout.\(sessionID.uuidString.lowercased())"
        if writtenWorkoutSessionIDs.contains(sessionKey) { return "这次训练已写入 Apple 健康。" }
        guard writeInProgress.insert(sessionKey).inserted else {
            throw HealthImportError.message("正在写入这次训练，请稍候。")
        }
        defer { writeInProgress.remove(sessionKey) }

        let syncPredicate = HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeySyncIdentifier, allowedValues: [sessionKey])
        let windowExisting = try await samples(type: HKObjectType.workoutType(), start: start, end: end)
        let syncedExisting = try await samples(type: HKObjectType.workoutType(),
                                               start: start.addingTimeInterval(-86400),
                                               end: end.addingTimeInterval(86400),
                                               metadataPredicate: syncPredicate)
        try validateOwner()
        let currentBundlePrefix = Bundle.main.bundleIdentifier ?? "com.bojiclub.app"
        let existing = windowExisting + syncedExisting
        if existing.contains(where: {
            $0.metadata?[HKMetadataKeySyncIdentifier] as? String == sessionKey ||
            (($0.sourceRevision.source.bundleIdentifier.hasPrefix(currentBundlePrefix)) &&
             min($0.endDate, end).timeIntervalSince(max($0.startDate, start)) > 60)
        }) {
            writtenWorkoutSessionIDs.insert(sessionKey)
            try save()
            return "这次训练已存在于 Apple 健康，没有重复创建。"
        }

        // 在开始写入前确认「活动能量」写入权限（老用户第一次会弹一次系统授权）。
        let energyAuthorized = (totalEnergyKcal ?? 0) > 1 ? await ensureEnergyWriteAuthorized() : false
        try validateOwner()
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = activityType
        configuration.locationType = isIndoor ? .indoor : .outdoor
        let builder = HKWorkoutBuilder(healthStore: health, configuration: configuration, device: .local())
        try await builder.addMetadata([
            HKMetadataKeySyncIdentifier: sessionKey,
            HKMetadataKeySyncVersion: 1,
            HKMetadataKeyWorkoutBrandName: "薄肌俱乐部",
            HKMetadataKeyIndoorWorkout: isIndoor
        ])
        do { try validateOwner() } catch { builder.discardWorkout(); throw error }
        try await builder.beginCollection(at: start)
        do { try validateOwner() } catch { builder.discardWorkout(); throw error }
        var cardioSamples: [HKSample] = []
        var energyWritten = false
        if let kcal = totalEnergyKcal, kcal > 1,
           let energyType = HKQuantityType.quantityType(forIdentifier: .activeEnergyBurned),
           energyAuthorized {
            // 标明是 App 估算，方便在「健康 → 活动能量 → 数据来源」里分辨。
            let method = activityType == .traditionalStrengthTraining ? "MET" : "machine"
            cardioSamples.append(HKQuantitySample(type: energyType, quantity: HKQuantity(unit: .kilocalorie(), doubleValue: kcal), start: start, end: end,
                                                  metadata: ["BojiEstimatedEnergy": true, "BojiEstimateMethod": method]))
            energyWritten = true
        }
        if let km = totalDistanceKM, km > 0.01 {
            let distID: HKQuantityTypeIdentifier = activityType == .cycling ? .distanceCycling : .distanceWalkingRunning
            if let distType = HKQuantityType.quantityType(forIdentifier: distID) {
                cardioSamples.append(HKQuantitySample(type: distType, quantity: HKQuantity(unit: .meterUnit(with: .kilo), doubleValue: km), start: start, end: end))
            }
        }
        if let fl = totalFloors, fl > 0,
           let flType = HKQuantityType.quantityType(forIdentifier: .flightsClimbed) {
            cardioSamples.append(HKQuantitySample(type: flType, quantity: HKQuantity(unit: .count(), doubleValue: Double(fl)), start: start, end: end))
        }
        if !cardioSamples.isEmpty {
            do { try await builder.addSamples(cardioSamples) } catch { energyWritten = false }
        }
        let events = pauseIntervals
            .sorted(by: { $0.start < $1.start })
            .flatMap { interval -> [HKWorkoutEvent] in
                guard let stop = interval.end else { return [] }
                let clampedStart = max(start, interval.start)
                let clampedEnd = min(end, stop)
                guard clampedEnd > clampedStart else { return [] }
                return [HKWorkoutEvent(type: .pause, dateInterval: DateInterval(start: clampedStart, duration: 0), metadata: nil),
                        HKWorkoutEvent(type: .resume, dateInterval: DateInterval(start: clampedEnd, duration: 0), metadata: nil)]
            }
        if !events.isEmpty { try await builder.addWorkoutEvents(events) }
        try await builder.endCollection(at: end)
        do { try validateOwner() } catch { builder.discardWorkout(); throw error }
        let finishedWorkout: HKWorkout?
        do {
            finishedWorkout = try await builder.finishWorkout()
        } catch {
            builder.discardWorkout()
            throw error
        }
        // R07/DI-021: Continuous account generation / owner verification post-await
        guard ticket == generation, capturedAccountID == accountID else {
            throw HealthImportError.message("账号在写入过程中已切换，已放弃保存旧账号写入收据。")
        }
        writtenWorkoutSessionIDs.insert(sessionKey)
        try save()
        if energyWritten { BojiStrengthEnergy.markWritten(sessionID, owner: capturedAccountID) }
        let energyNote = energyWritten ? "同时写入了估算的活动能量。" : "没有写入消耗（已有手表实测或未开启）。"
        if finishedWorkout == nil {
            return "训练已提交到 Apple 健康。设备锁定时，系统可能暂不返回可读取的训练详情。" + energyNote
        }
        return "训练已写入 Apple 健康。" + energyNote
    }
    func disconnect() {
        if let accountID { WaterHealth218.shared.stop(accountID) }
        cancelQueries()
        let previous = HealthLocalState(enabled: enabled, writeWorkoutsEnabled: writeWorkoutsEnabled,
                                        writtenWorkoutSessionIDs: Array(writtenWorkoutSessionIDs),
                                        preferredSource: preferredSource, days: days, imported: imported)
        generation = UUID(); enabled = false; writeWorkoutsEnabled = false; busy = false
        days = [:]; imported = []; preferredSource = ""
        do {
            try save()
            message = "已停止读取并清除本机设备缓存。系统读取权限可在 Apple 健康中关闭；此前确认保存的云端记录和日报继续保留。"
        } catch {
            enabled = previous.enabled; writeWorkoutsEnabled = previous.writeWorkoutsEnabled
            writtenWorkoutSessionIDs = Set(previous.writtenWorkoutSessionIDs)
            preferredSource = previous.preferredSource; days = previous.days; imported = previous.imported
            message = "本机缓存清除未完成，请重试：\(AppErrorText.message(error))"
        }
    }
    func prefer(_ id: String) {
        let previous = preferredSource; preferredSource = id
        do { try save() } catch { preferredSource = previous; message = "来源设置未保存：\(AppErrorText.message(error))" }
    }
    func summary(for date: Date) -> HealthDay? { days[ClubDates.key(date)] }
    /// 当本地 enabled 尚未同步（如引导页或系统健康 App 里刚开启权限）时，轻量探测是否已可读到数据并自动激活。
    func probeAndRefreshIfAuthorized(_ date: Date = Date()) async {
        guard !enabled, available, accountID != nil, storageAvailable, !busy else { return }
        let start = ClubDates.calendar.startOfDay(for: date)
        guard let end = ClubDates.calendar.date(byAdding: .day, value: 1, to: start) else { return }
        let weekAgo = ClubDates.calendar.date(byAdding: .day, value: -7, to: start) ?? start
        async let probeSteps = optionalQuantity(.stepCount, unit: .count(), start: weekAgo, end: end, cumulative: true, preferred: preferredSource)
        async let probeEnergy = optionalQuantity(.activeEnergyBurned, unit: .kilocalorie(), start: weekAgo, end: end, cumulative: true, preferred: preferredSource)
        async let probeHR = optionalLatestQuantity(.heartRate, unit: HKUnit.count().unitDivided(by: .minute()), start: weekAgo, end: end, preferred: preferredSource)
        let (s, e, h) = await (probeSteps, probeEnergy, probeHR)
        if s != nil || e != nil || h != nil {
            enabled = true
            try? save()
            await refresh(date, force: true)
        }
    }

    func refresh(_ date: Date, force: Bool = false) async {
        if !force, let cached = days[ClubDates.key(date)], Date().timeIntervalSince(cached.updatedAt) < 45,
           cached.steps != nil || cached.activeEnergy != nil || cached.sleep != nil || cached.nightSleep != nil { return }
        let requestedGeneration = generation
        guard enabled, available, accountID != nil, storageAvailable else { return }
        while busy {
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            guard requestedGeneration == generation, enabled else { return }
        }
        guard !Task.isCancelled, requestedGeneration == generation else { return }
        let start = ClubDates.calendar.startOfDay(for: date)
        guard start <= Date(), let end = ClubDates.calendar.date(byAdding: .day, value: 1, to: start) else { return }
        let vitalsLookback = ClubDates.calendar.date(byAdding: .day, value: -7, to: start) ?? start
        let ticket = generation; let preferred = preferredSource
        busy = true; message = nil
        defer { if ticket == generation { busy = false } }

        // 1. 体重增量同步独立容错：绝不因为体重缓存/权限问题阻断步数、活动热量、睡眠和心率
        try? await refreshWeightDelta(ticket: ticket)
        guard ticket == generation, !Task.isCancelled else { return }

        var day = HealthDay(date: ClubDates.key(date), timeZone: TimeZone.current.identifier, updatedAt: Date())
        day.weightSamples = weightCache.samples.values.filter { $0.date >= start && $0.date < end }.sorted { $0.date < $1.date }
        day.deletedWeightSampleIDs = weightCache.deleted[ClubDates.key(date)]

        // 2. 所有 HealthKit 指标按项独立容错并发拉取，单项未授权或无数据时返回 nil，互不拖累
        async let steps = optionalQuantity(.stepCount, unit: .count(), start: start, end: end, cumulative: true, preferred: preferred)
        async let energy = optionalQuantity(.activeEnergyBurned, unit: .kilocalorie(), start: start, end: end, cumulative: true, preferred: preferred)
        async let basal = optionalQuantity(.basalEnergyBurned, unit: .kilocalorie(), start: start, end: end, cumulative: true, preferred: preferred)
        async let exerciseMins = optionalQuantity(.appleExerciseTime, unit: .minute(), start: start, end: end, cumulative: true, preferred: preferred)
        async let distKM = optionalQuantity(.distanceWalkingRunning, unit: .meterUnit(with: .kilo), start: start, end: end, cumulative: true, preferred: preferred)
        async let flights = optionalQuantity(.flightsClimbed, unit: .count(), start: start, end: end, cumulative: true, preferred: preferred)
        async let heartToday = optionalQuantity(.heartRate, unit: HKUnit.count().unitDivided(by: .minute()), start: start, end: end, cumulative: false, preferred: preferred)
        async let heartRecent = optionalLatestQuantity(.heartRate, unit: HKUnit.count().unitDivided(by: .minute()), start: vitalsLookback, end: end, preferred: preferred)
        async let restingToday = optionalQuantity(.restingHeartRate, unit: HKUnit.count().unitDivided(by: .minute()), start: start, end: end, cumulative: false, preferred: preferred)
        async let restingRecent = optionalLatestQuantity(.restingHeartRate, unit: HKUnit.count().unitDivided(by: .minute()), start: vitalsLookback, end: end, preferred: preferred)
        async let hrvToday = optionalQuantity(.heartRateVariabilitySDNN, unit: HKUnit.secondUnit(with: .milli), start: start, end: end, cumulative: false, preferred: preferred)
        async let hrvRecent = optionalLatestQuantity(.heartRateVariabilitySDNN, unit: HKUnit.secondUnit(with: .milli), start: vitalsLookback, end: end, preferred: preferred)
        async let vo2 = optionalLatestQuantity(.vo2Max, unit: HKUnit.literUnit(with: .milli).unitDivided(by: HKUnit.gramUnit(with: .kilo).unitMultiplied(by: .minute())), start: .distantPast, end: end, preferred: preferred)
        async let respToday = optionalQuantity(.respiratoryRate, unit: HKUnit.count().unitDivided(by: .minute()), start: start, end: end, cumulative: false, preferred: preferred)
        async let respRecent = optionalLatestQuantity(.respiratoryRate, unit: HKUnit.count().unitDivided(by: .minute()), start: vitalsLookback, end: end, preferred: preferred)
        async let spo2Today = optionalQuantity(.oxygenSaturation, unit: .percent(), start: start, end: end, cumulative: false, preferred: preferred, percent: true)
        async let spo2Recent = optionalLatestQuantity(.oxygenSaturation, unit: .percent(), start: vitalsLookback, end: end, preferred: preferred, percent: true)
        async let hrRec = optionalLatestQuantity(.heartRateRecoveryOneMinute, unit: HKUnit.count().unitDivided(by: .minute()), start: vitalsLookback, end: end, preferred: preferred)
        async let sleeping: HealthMetric? = try? sleep(start: start, end: end, preferred: preferred)
        async let night: MainSleep? = try? mainSleep(start: start, end: end, preferred: preferred)
        // BUILD196 #1：「最近一次体重」只往前看 30 天。原来从 .distantPast 取，任何 App 很久以前写的一条体重都会被当成今天的。
        let massLookback = ClubDates.calendar.date(byAdding: .day, value: -BodyWeightResolver.healthWindowDays, to: start) ?? start
        async let recentMass = optionalLatestQuantity(.bodyMass, unit: HKUnit.gramUnit(with: .kilo), start: massLookback, end: end, preferred: preferred)
        async let recentFat = optionalLatestQuantity(.bodyFatPercentage, unit: .percent(), start: .distantPast, end: end, preferred: preferred, percent: true)
        async let recentWaist = optionalLatestQuantity(.waistCircumference, unit: .meterUnit(with: .centi), start: .distantPast, end: end, preferred: preferred)
        async let bodyMass = optionalLatestQuantity(.bodyMass, unit: HKUnit.gramUnit(with: .kilo), start: start, end: end, preferred: preferred)
        async let bodyFat = optionalLatestQuantity(.bodyFatPercentage, unit: .percent(), start: start, end: end, preferred: preferred, percent: true)
        async let leanMass = optionalLatestQuantity(.leanBodyMass, unit: HKUnit.gramUnit(with: .kilo), start: .distantPast, end: end, preferred: preferred)
        async let height = optionalLatestQuantity(.height, unit: .meterUnit(with: .centi), start: .distantPast, end: end, preferred: preferred)
        async let bmi = optionalLatestQuantity(.bodyMassIndex, unit: .count(), start: .distantPast, end: end, preferred: preferred)
        async let waist = optionalLatestQuantity(.waistCircumference, unit: .meterUnit(with: .centi), start: start, end: end, preferred: preferred)
        async let workoutSamples: [HKSample] = (try? samples(type: HKObjectType.workoutType(), start: start, end: end, strictStart: false)) ?? []

        day.steps = await steps
        day.activeEnergy = await energy
        let hToday = await heartToday
        let hFallback = await heartRecent
        day.heartRate = hToday ?? hFallback
        let rToday = await restingToday
        let rFallback = await restingRecent
        day.restingHeartRate = rToday ?? rFallback
        day.sleep = await sleeping
        day.basalEnergy = await basal
        day.exerciseMinutes = await exerciseMins
        day.distanceKM = await distKM
        day.flightsClimbed = await flights
        let hrvVal = await hrvToday
        let hrvFallback = await hrvRecent
        day.hrvSDNN = hrvVal ?? hrvFallback
        day.vo2Max = await vo2
        let respVal = await respToday
        let respFallback = await respRecent
        day.respiratoryRate = respVal ?? respFallback
        let spo2Val = await spo2Today
        let spo2Fallback = await spo2Recent
        day.oxygenSaturation = spo2Val ?? spo2Fallback
        day.heartRateRecovery = await hrRec

        if let nightValue = await night {
            day.nightSleep = nightValue.metric
            day.nightSleepStart = nightValue.start
            day.nightSleepEnd = nightValue.end
            day.napSleep = nightValue.nap
            day.sleepDeepMinutes = nightValue.deepMinutes
            day.sleepCoreMinutes = nightValue.coreMinutes
            day.sleepREMMinutes = nightValue.remMinutes
        }

        let rMass = await recentMass
        let rFat = await recentFat
        let rWaist = await recentWaist
        day.recentBodyMass = rMass
        day.recentBodyFatPercentage = rFat
        day.recentWaistCircumference = rWaist
        // BUILD196 #1：当天体重只放当天的样本；「最近一次」留在 recentBodyMass 里，由 BodyWeightResolver 判断能不能用。
        day.bodyMass = await bodyMass
        day.bodyFatPercentage = await bodyFat ?? rFat
        day.leanBodyMass = await leanMass
        day.height = await height
        day.bodyMassIndex = await bmi
        day.waistCircumference = await waist ?? rWaist

        let fetchedSamples = await workoutSamples
        let workouts = fetchedSamples.compactMap { $0 as? HKWorkout }.map { workout -> DeviceWorkout in
            let distStat = workout.statistics(for: HKQuantityType(.distanceWalkingRunning))?.sumQuantity()?.doubleValue(for: .meterUnit(with: .kilo))
            let distTotal = workout.totalDistance?.doubleValue(for: .meterUnit(with: .kilo))
            let resolvedDist = (distTotal ?? distStat).flatMap { ($0.isFinite && $0 > 0) ? $0 : nil }
            return DeviceWorkout(
                id: workout.uuid.uuidString,
                name: Self.workoutName(workout.workoutActivityType),
                start: workout.startDate,
                end: workout.endDate,
                minutes: workout.duration / 60,
                calories: workout.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie()),
                source: Self.source(workout.sourceRevision.source),
                activityKind: Self.workoutKind(workout.workoutActivityType),
                averageHeartRate: workout.statistics(for: HKQuantityType(.heartRate))?.averageQuantity()?.doubleValue(for: HKUnit.count().unitDivided(by: .minute())),
                distanceKM: resolvedDist,
                segmentGroup: workout.metadata?["BojiSegmentGroup"] as? String
            )
        }
        guard ticket == generation, !Task.isCancelled else { return }
        day.workouts = HealthDay.deduplicated(workouts + imported.filter { ClubDates.key($0.start) == day.date }, preferred: preferred)
        // #2 兜底：读不到当天活动能量汇总（常见于该手机上「活动能量」读取权限被单独关掉），
        // 但训练记录里带了消耗时，至少展示训练消耗，并标记来源。
        if day.activeEnergy == nil {
            let workoutKcal = day.workouts.compactMap(\.calories).filter { $0.isFinite && $0 > 0 }.reduce(0, +)
            if workoutKcal > 0 {
                day.activeEnergy = HealthMetric(value: workoutKcal, source: HealthSource(id: "workouts", name: "训练记录合计"))
            }
        }
        // BUILD197-fix：不再因单日「有步数但无活动能量」误判未授权（未戴手表或刚过零点很常见）。
        // 仅当近 7 天内有至少 3 天存在步数且 7 天内完全读不到任何活动能量时，才标记为疑似未授权。
        let recentDays = days.keys.sorted(by: >).prefix(7).compactMap { days[$0] }
        let recent7HasActive = day.activeEnergy != nil || recentDays.contains { $0.activeEnergy != nil }
        let recentStepDays = recentDays.filter { ($0.steps?.value ?? 0) > 0 }.count + ((day.steps?.value ?? 0) > 0 ? 1 : 0)
        activeEnergyReadable[day.date] = recent7HasActive || recentStepDays < 3
        let previous = days[day.date]
        days[day.date] = day
        do {
            try save()
        } catch {
            days[day.date] = previous
            message = "本机健康缓存保存未完成：\(AppErrorText.message(error))"
        }
        if !day.hasData {
            message = "该日暂无可读取数据，可能尚未同步、未记录或未允许读取。请先检查 Apple 健康中的数据权限。"
        }
        if days.count < 10 {
            Task { await self.backfillRecentDaysIfNeeded(from: date, daysBack: 14) }
        }
    }

    // MARK: - 历史分时/分日趋势查询（供记录页亮点详情页使用）

    /// 按小时聚合指定日期的累计量指标（如步数、步行+跑步距离、爬楼），返回 0...23 点数组。
    func hourlySeries(for id: HKQuantityTypeIdentifier, unit: HKUnit, on date: Date) async -> [(hour: Int, value: Double)] {
        guard available, enabled else { return [] }
        let cal = ClubDates.calendar
        let start = cal.startOfDay(for: date)
        guard let end = cal.date(byAdding: .day, value: 1, to: start) else { return [] }
        let type = HKQuantityType(id)
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        let interval = DateComponents(hour: 1)
        return await withCheckedContinuation { continuation in
            let query = HKStatisticsCollectionQuery(
                quantityType: type,
                quantitySamplePredicate: predicate,
                options: .cumulativeSum,
                anchorDate: start,
                intervalComponents: interval
            )
            query.initialResultsHandler = { _, collection, _ in
                var points: [(hour: Int, value: Double)] = []
                collection?.enumerateStatistics(from: start, to: end.addingTimeInterval(-1)) { stats, _ in
                    let hr = cal.component(.hour, from: stats.startDate)
                    let val = stats.sumQuantity()?.doubleValue(for: unit) ?? 0
                    points.append((hour: hr, value: max(0, val.isFinite ? val : 0)))
                }
                continuation.resume(returning: points)
            }
            health.execute(query)
        }
    }

    /// 按天聚合过去 N 天的累计量指标（如步数、步行+跑步距离、爬楼、活动能量）。
    func dailySeries(for id: HKQuantityTypeIdentifier, unit: HKUnit, days count: Int, endingOn endDate: Date = Date()) async -> [(date: Date, value: Double)] {
        guard available, enabled, count > 0 else { return [] }
        let cal = ClubDates.calendar
        let endStart = cal.startOfDay(for: endDate)
        guard let start = cal.date(byAdding: .day, value: -(count - 1), to: endStart),
              let endExclusive = cal.date(byAdding: .day, value: 1, to: endStart) else { return [] }
        let type = HKQuantityType(id)
        let predicate = HKQuery.predicateForSamples(withStart: start, end: endExclusive, options: .strictStartDate)
        let interval = DateComponents(day: 1)
        return await withCheckedContinuation { continuation in
            let query = HKStatisticsCollectionQuery(
                quantityType: type,
                quantitySamplePredicate: predicate,
                options: .cumulativeSum,
                anchorDate: start,
                intervalComponents: interval
            )
            query.initialResultsHandler = { _, collection, _ in
                var points: [(date: Date, value: Double)] = []
                collection?.enumerateStatistics(from: start, to: endStart) { stats, _ in
                    let val = stats.sumQuantity()?.doubleValue(for: unit) ?? 0
                    points.append((date: stats.startDate, value: max(0, val.isFinite ? val : 0)))
                }
                continuation.resume(returning: points)
            }
            health.execute(query)
        }
    }

    /// 读取指定天数内的最大摄氧量（心肺适能）离散样本。
    func vo2MaxHistory(days count: Int, endingOn endDate: Date = Date()) async -> [(date: Date, value: Double)] {
        guard available, enabled, count > 0 else { return [] }
        let cal = ClubDates.calendar
        let endStart = cal.startOfDay(for: endDate)
        guard let start = cal.date(byAdding: .day, value: -count, to: endStart),
              let endExclusive = cal.date(byAdding: .day, value: 1, to: endStart) else { return [] }
        let unit = HKUnit.literUnit(with: .milli).unitDivided(by: HKUnit.gramUnit(with: .kilo).unitMultiplied(by: .minute()))
        guard let fetched = try? await samples(type: HKQuantityType(.vo2Max), start: start, end: endExclusive) else { return [] }
        return fetched.compactMap { s -> (date: Date, value: Double)? in
            guard let qs = s as? HKQuantitySample else { return nil }
            let v = qs.quantity.doubleValue(for: unit)
            guard v.isFinite, v > 5, v < 120 else { return nil }
            return (date: qs.endDate, value: v)
        }.sorted { $0.date < $1.date }
    }

    private var isBackfillingRecentDays = false

    /// 自动回溯填充过去 14 天步数、距离、爬楼、睡眠与活动能量，解决 7 天对比与历史亮点无数据问题。
    func backfillRecentDaysIfNeeded(from anchorDate: Date = Date(), daysBack: Int = 14) async {
        guard enabled, available, accountID != nil, storageAvailable, !isBackfillingRecentDays else { return }
        isBackfillingRecentDays = true
        defer { isBackfillingRecentDays = false }
        let cal = ClubDates.calendar
        let baseStart = cal.startOfDay(for: min(anchorDate, Date()))
        let ticket = generation
        let preferred = preferredSource
        var updatedAny = false
        for offset in 1..<daysBack {
            guard ticket == generation, !Task.isCancelled, enabled else { return }
            guard let d = cal.date(byAdding: .day, value: -offset, to: baseStart),
                  let dEnd = cal.date(byAdding: .day, value: 1, to: d) else { continue }
            let key = ClubDates.key(d)
            if let existing = days[key], existing.steps != nil || existing.distanceKM != nil || existing.sleep != nil { continue }
            async let steps = optionalQuantity(.stepCount, unit: .count(), start: d, end: dEnd, cumulative: true, preferred: preferred)
            async let energy = optionalQuantity(.activeEnergyBurned, unit: .kilocalorie(), start: d, end: dEnd, cumulative: true, preferred: preferred)
            async let basal = optionalQuantity(.basalEnergyBurned, unit: .kilocalorie(), start: d, end: dEnd, cumulative: true, preferred: preferred)
            async let distKM = optionalQuantity(.distanceWalkingRunning, unit: .meterUnit(with: .kilo), start: d, end: dEnd, cumulative: true, preferred: preferred)
            async let flights = optionalQuantity(.flightsClimbed, unit: .count(), start: d, end: dEnd, cumulative: true, preferred: preferred)
            async let sleeping = try? sleep(start: d, end: dEnd, preferred: preferred)
            async let workoutSamples = (try? samples(type: HKObjectType.workoutType(), start: d, end: dEnd)) ?? []
            var day = days[key] ?? HealthDay(date: key, timeZone: TimeZone.current.identifier, updatedAt: Date())
            day.steps = await steps
            day.activeEnergy = await energy
            day.basalEnergy = await basal
            day.distanceKM = await distKM
            day.flightsClimbed = await flights
            day.sleep = await sleeping
            // v28: Backfill HKWorkout records too so past-day strength energy deduplication & training load match synced days.
            let fetchedWorkouts = (await workoutSamples).compactMap { $0 as? HKWorkout }.map { workout -> DeviceWorkout in
                let distStat = workout.statistics(for: HKQuantityType(.distanceWalkingRunning))?.sumQuantity()?.doubleValue(for: .meterUnit(with: .kilo))
                let distTotal = workout.totalDistance?.doubleValue(for: .meterUnit(with: .kilo))
                let resolvedDist = (distTotal ?? distStat).flatMap { ($0.isFinite && $0 > 0) ? $0 : nil }
                return DeviceWorkout(
                    id: workout.uuid.uuidString,
                    name: Self.workoutName(workout.workoutActivityType),
                    start: workout.startDate,
                    end: workout.endDate,
                    minutes: workout.duration / 60,
                    calories: workout.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie()),
                    source: Self.source(workout.sourceRevision.source),
                    activityKind: Self.workoutKind(workout.workoutActivityType),
                    averageHeartRate: workout.statistics(for: HKQuantityType(.heartRate))?.averageQuantity()?.doubleValue(for: HKUnit.count().unitDivided(by: .minute())),
                    distanceKM: resolvedDist,
                    segmentGroup: workout.metadata?["BojiSegmentGroup"] as? String
                )
            }
            let dayImported = imported.filter { ClubDates.key($0.start) == key }
            if !fetchedWorkouts.isEmpty || !dayImported.isEmpty {
                day.workouts = HealthDay.deduplicated(fetchedWorkouts + dayImported, preferred: preferred)
            }
            day.updatedAt = Date()
            if day.hasData {
                days[key] = day
                updatedAny = true
            }
        }
        if updatedAny, ticket == generation {
            try? save()
        }
    }
    func importTCX(_ url: URL) throws -> Date {
        guard accountID != nil, storageAvailable, !busy else { throw HealthImportError.message("请等待当前读取完成后再导入。") }
        let access = url.startAccessingSecurityScopedResource(); defer { if access { url.stopAccessingSecurityScopedResource() } }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size > 0, size <= 5_000_000 else { throw HealthImportError.message("请选择不超过 5 MB 的 TCX 文件。") }
        let inspection = try TCXImport.inspect(Data(contentsOf: url))
        return try importTCX(inspection, expectedAccountID: accountID)
    }
    func inspectTCX(_ url: URL) throws -> TCXInspection {
        guard accountID != nil, storageAvailable, !busy else { throw HealthImportError.message("请等待当前读取完成后再导入。") }
        let access = url.startAccessingSecurityScopedResource(); defer { if access { url.stopAccessingSecurityScopedResource() } }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size > 0, size <= 5_000_000 else { throw HealthImportError.message("请选择不超过 5 MB 的 TCX 文件。") }
        return try TCXImport.inspect(Data(contentsOf: url))
    }
    func importTCX(_ inspection: TCXInspection, expectedAccountID: Int?) throws -> Date {
        guard let owner = expectedAccountID, owner == accountID, storageAvailable, !busy else { throw HealthImportError.message("账号已改变或正在读取，请重新进入后导入。") }
        let workouts = inspection.workouts
        guard workouts.allSatisfy({ $0.end <= Date() && $0.start < $0.end }) else { throw HealthImportError.message("导入预览已失效，请重新选择文件。") }
        var ids = Set(imported.map(\.id)); let new = workouts.filter { ids.insert($0.id).inserted }
        guard !new.isEmpty else { throw HealthImportError.message("这份运动记录已经导入。") }
        guard imported.count + new.count <= 1000 else { throw HealthImportError.message("本机已达到 1000 条导入上限。") }
        let previousDays = days; let previousImported = imported
        imported.append(contentsOf: new)
        for workout in new {
            let key = ClubDates.key(workout.start)
            var day = days[key] ?? HealthDay(date: key, timeZone: TimeZone.current.identifier, updatedAt: Date())
            day.workouts = HealthDay.deduplicated(day.workouts + [workout], preferred: preferredSource)
            day.updatedAt = Date(); days[key] = day
        }
        do { try save() } catch { days = previousDays; imported = previousImported; throw error }
        message = "已导入 \(new.count) 条运动记录，重复时段已合并。文件运动热量不会累加到全天活动能量。"
        return new[0].start
    }
    private static func source(_ source: HKSource) -> HealthSource { HealthSource(id: source.bundleIdentifier, name: source.name) }
    private func optionalQuantity(_ id: HKQuantityTypeIdentifier, unit: HKUnit, start: Date, end: Date,
                                  cumulative: Bool, preferred: String, percent: Bool = false) async -> HealthMetric? {
        guard var metric = try? await quantity(id, unit: unit, start: start, end: end, cumulative: cumulative, preferred: preferred) else { return nil }
        if percent, metric.value <= 1.0 { metric.value *= 100 }
        return metric
    }
    private func optionalLatestQuantity(_ id: HKQuantityTypeIdentifier, unit: HKUnit, start: Date, end: Date,
                                        preferred: String, percent: Bool = false) async -> HealthMetric? {
        try? await latestQuantity(id, unit: unit, start: start, end: end, preferred: preferred, percent: percent)
    }
    private func quantity(_ id: HKQuantityTypeIdentifier, unit: HKUnit, start: Date, end: Date, cumulative: Bool, preferred: String) async throws -> HealthMetric? {
        let type = HKQuantityType(id)
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: [])
        let queryID = UUID()
        return try await withTaskCancellationHandler(operation: {
          try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<HealthMetric?, Error>) in
            guard !Task.isCancelled else { continuation.resume(throwing: CancellationError()); return }
            let options: HKStatisticsOptions = cumulative ? [.cumulativeSum, .separateBySource] : [.discreteAverage, .separateBySource]
            let query = HKStatisticsQuery(quantityType: type, quantitySamplePredicate: predicate, options: options) { _, stats, error in
                let values: [HealthMetric] = (stats?.sources ?? []).compactMap { source in
                    let quantity = cumulative ? stats?.sumQuantity(for: source) : stats?.averageQuantity(for: source)
                    guard let value = quantity?.doubleValue(for: unit), value.isFinite, value >= 0 else { return nil }
                    return HealthMetric(value: value, source: HealthSource(id: source.bundleIdentifier, name: source.name))
                }
                // #2：累计量（步数 / 活动能量…）默认用 HealthKit 按「数据来源优先级」去重后的总量，
                // 和「健康」App 里看到的数字一致。原来取「单个来源里数值最大的那个」：
                // 有的手机上活动能量只来自 Apple Watch、有的来自 iPhone + 第三方 App，
                // 某些来源组合下（例如偏好来源设成只写步数的 App、或每个来源的分来源统计为空）就会拿到 nil，显示「—」。
                let aggregate: HealthMetric? = {
                    guard let total = (cumulative ? stats?.sumQuantity() : stats?.averageQuantity())?.doubleValue(for: unit),
                          total.isFinite, total >= 0 else { return nil }
                    return HealthMetric(value: total, source: HealthSource(id: "aggregate", name: "Apple 健康"))
                }()
                let preferredValue = preferred.isEmpty ? nil : values.first { $0.source.id == preferred }
                let fallback = values.sorted {
                    if cumulative && $0.value != $1.value { return $0.value > $1.value }
                    return $0.source.id < $1.source.id
                }.first
                var chosen = preferredValue ?? (cumulative ? (aggregate ?? fallback) : (fallback ?? aggregate))
                chosen?.availableSources = values.map(\.source)
                let result = chosen
                Task { @MainActor in
                    guard self.finishQuery(queryID) else { return }
                    if let error { continuation.resume(throwing: error) }
                    else { continuation.resume(returning: result) }
                }
            }
            queryCancellations[queryID] = { self.health.stop(query); continuation.resume(throwing: CancellationError()) }
            health.execute(query)
          }
        }, onCancel: { Task { @MainActor in self.cancelQuery(queryID) } })
    }
    private var weightFile: URL? {
        accountID.map { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("BojiClub/health-weights-user-\($0).json") }
    }
    private func refreshWeightDelta(ticket: UUID) async throws {
        guard weightCacheAvailable, let target = weightFile else { throw HealthImportError.message("体重缓存需要恢复，未推进健康同步游标。") }
        var candidate = weightCache
        var anchor: HKQueryAnchor?
        if let data = candidate.anchor { anchor = try NSKeyedUnarchiver.unarchivedObject(ofClass: HKQueryAnchor.self, from: data) }
        for _ in 0..<100 {
            let queryID = UUID()
            let page: ([HKSample], [HKDeletedObject], HKQueryAnchor?) = try await withTaskCancellationHandler(operation: {
                try await withCheckedThrowingContinuation { continuation in
                    let query = HKAnchoredObjectQuery(type: HKQuantityType(.bodyMass), predicate: nil, anchor: anchor, limit: 500) { [weak self] _, samples, deleted, next, error in
                        Task { @MainActor in
                            guard let self, self.finishQuery(queryID) else { return }
                            if let error { continuation.resume(throwing: error) }
                            else { continuation.resume(returning: (samples ?? [], deleted ?? [], next)) }
                        }
                    }
                    queryCancellations[queryID] = { self.health.stop(query); continuation.resume(throwing: CancellationError()) }
                    health.execute(query)
                }
            }, onCancel: { Task { @MainActor in self.cancelQuery(queryID) } })
            guard generation == ticket, !Task.isCancelled else { throw CancellationError() }
            for removed in page.1 {
                let external = removed.uuid.uuidString.lowercased()
                if let sample = candidate.samples.removeValue(forKey: external) {
                    let key = ClubDates.key(sample.date)
                    candidate.deleted[key] = Array(Set((candidate.deleted[key] ?? []) + [external]))
                }
            }
            for object in page.0 {
                guard let sample = object as? HKQuantitySample else { continue }
                let kg = sample.quantity.doubleValue(for: .gramUnit(with: .kilo))
                guard kg.isFinite, (20...400).contains(kg) else { continue }
                let external = sample.uuid.uuidString.lowercased()
                let ownID = sample.metadata?["boji_measurement_id"] as? String
                candidate.samples[external] = HealthWeightSample(id: ownID ?? external, externalID: external, date: sample.endDate, kilograms: kg, source: Self.source(sample.sourceRevision.source))
            }
            anchor = page.2
            if let anchor { candidate.anchor = try NSKeyedArchiver.archivedData(withRootObject: anchor, requiringSecureCoding: true) }
            // Data and anchor commit atomically: an interrupted read never advances only the cursor.
            try JSONEncoder().encode(candidate).write(to: target, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            weightCache = candidate
            if page.0.count + page.1.count < 500 { return }
        }
        throw HealthImportError.message("健康测量较多，已保存同步进度，请再次刷新继续。")
    }
    func setWeightWritingEnabled(_ value: Bool) async {
        guard let owner = accountID, available else { return }
        let ticket = generation
        do {
            // BUILD197：开关同时覆盖体重、体脂率、腰围（原来只申请体重）。
            if value { try await health.requestAuthorization(toShare: Self.bodyShareTypes, read: readTypes) }
            guard generation == ticket else { return }
            writeWeightsEnabled = value; UserDefaults.standard.set(value, forKey: "health.write-weight.user-\(owner)")
        } catch { message = "未能完成体重写入授权：\(AppErrorText.message(error))" }
    }
    func writeWeight(_ entry: BodyWeightEntry) async {
        guard writeWeightsEnabled, let id = entry.id, let kg = entry.measuredKilograms, let date = entry.recordedAt, accountID != nil else { return }
        let ticket = generation
        do {
            let key = "boji-weight-" + id.uuidString.lowercased()
            let predicate = HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeySyncIdentifier, allowedValues: [key])
            let existing = try await samples(type: HKQuantityType(.bodyMass), start: .distantPast, end: .distantFuture, strictStart: false, metadataPredicate: predicate)
            guard generation == ticket, existing.isEmpty else { return }
            let sample = HKQuantitySample(type: HKQuantityType(.bodyMass), quantity: HKQuantity(unit: .gramUnit(with: .kilo), doubleValue: kg), start: date, end: date, metadata: [HKMetadataKeySyncIdentifier: key, HKMetadataKeySyncVersion: 1, "boji_measurement_id": id.uuidString.lowercased()])
            try await health.save(sample)
        } catch { if generation == ticket { message = "本机测量已保存；写入 Apple 健康未完成：\(AppErrorText.message(error))" } }
    }

    // MARK: BUILD197：体脂率 / 腰围写入 Apple 健康

    /// 手动记录的体重、体脂率、腰围共用一个开关；一次保存里带了哪几项就写哪几项。
    nonisolated static var bodyShareTypes: Set<HKSampleType> {
        [HKQuantityType(.bodyMass), HKQuantityType(.bodyFatPercentage), HKQuantityType(.waistCircumference)]
    }

    /// 保存一条身体测量后调用：体重走原来的 `writeWeight`，体脂率、腰围在这里写。
    func writeBodyMeasurements(_ entry: BodyWeightEntry) async {
        await writeWeight(entry)
        guard writeWeightsEnabled, available, accountID != nil, entry.isValid, let id = entry.id else { return }
        let date = entry.recordedAt ?? entry.updatedAt
        if let fat = entry.bodyFatPercentage {
            // Apple 健康的体脂率是 0–1 的比例。
            await writeBodyQuantity(.bodyFatPercentage, unit: .percent(), value: fat / 100, name: "体脂率", keyPrefix: "boji-bodyfat-", entryID: id, date: date)
        }
        if let waist = entry.waistCircumferenceCM {
            await writeBodyQuantity(.waistCircumference, unit: .meterUnit(with: .centi), value: waist, name: "腰围", keyPrefix: "boji-waist-", entryID: id, date: date)
        }
    }

    private func writeBodyQuantity(_ identifier: HKQuantityTypeIdentifier, unit: HKUnit, value: Double, name: String,
                                   keyPrefix: String, entryID: UUID, date: Date) async {
        guard value.isFinite, value > 0 else { return }
        let ticket = generation
        let type = HKQuantityType(identifier)
        do {
            // 早先只开过「体重」写入的用户，没有体脂率 / 腰围的写入授权：第一次用到时补问一次（已授权不会再弹）。
            if health.authorizationStatus(for: type) == .notDetermined {
                try await health.requestAuthorization(toShare: Self.bodyShareTypes, read: readTypes)
            }
            guard generation == ticket else { return }
            guard health.authorizationStatus(for: type) == .sharingAuthorized else {
                message = "本机\(name)已保存；Apple 健康未允许写入\(name)，可在「健康 › 共享 › App」里打开。"
                return
            }
            let key = keyPrefix + entryID.uuidString.lowercased()
            let predicate = HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeySyncIdentifier, allowedValues: [key])
            let existing = try await samples(type: type, start: .distantPast, end: .distantFuture, strictStart: false, metadataPredicate: predicate)
            guard generation == ticket, existing.isEmpty else { return }
            let sample = HKQuantitySample(type: type, quantity: HKQuantity(unit: unit, doubleValue: value), start: date, end: date,
                                          metadata: [HKMetadataKeySyncIdentifier: key, HKMetadataKeySyncVersion: 1, "boji_measurement_id": entryID.uuidString.lowercased()])
            try await health.save(sample)
        } catch { if generation == ticket { message = "本机\(name)已保存；写入 Apple 健康未完成：\(AppErrorText.message(error))" } }
    }

    private func latestQuantity(_ id: HKQuantityTypeIdentifier, unit: HKUnit, start: Date, end: Date,
                                preferred: String, percent: Bool = false) async throws -> HealthMetric? {
        let type = HKQuantityType(id)
        // 按 endDate 降序只拉最近 24 条（而非 .distantPast 全量无上限扫描），既能选出首选来源又杜绝内存/耗时爆炸。
        let sort = [NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)]
        let records = try await samples(type: type, start: start, end: end, limit: 24, sortDescriptors: sort)
        let candidates: [HealthMetric] = records.compactMap { sample in
            guard let quantitySample = sample as? HKQuantitySample else { return nil }
            var value = quantitySample.quantity.doubleValue(for: unit)
            if percent, value >= 0, value <= 1 { value *= 100 }
            guard value.isFinite, value > 0 else { return nil }
            return HealthMetric(value: value, source: Self.source(quantitySample.sourceRevision.source), recordedAt: quantitySample.endDate)
        }
        let preferredCandidates = candidates.filter { $0.source.id == preferred }
        return (preferredCandidates.isEmpty ? candidates : preferredCandidates).max {
            if $0.recordedAt != $1.recordedAt { return ($0.recordedAt ?? .distantPast) < ($1.recordedAt ?? .distantPast) }
            return $0.source.id > $1.source.id
        }
    }
    private func samples(type: HKSampleType, start: Date, end: Date, strictStart: Bool = false,
                         metadataPredicate: NSPredicate? = nil,
                         limit: Int = HKObjectQueryNoLimit,
                         sortDescriptors: [NSSortDescriptor]? = nil) async throws -> [HKSample] {
        let queryID = UUID()
        return try await withTaskCancellationHandler(operation: {
          try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[HKSample], Error>) in
            guard !Task.isCancelled else { continuation.resume(throwing: CancellationError()); return }
            let datePredicate = HKQuery.predicateForSamples(withStart: start, end: end, options: strictStart ? .strictStartDate : [])
            let predicate = metadataPredicate.map { NSCompoundPredicate(andPredicateWithSubpredicates: [datePredicate, $0]) } ?? datePredicate
            let query = HKSampleQuery(sampleType: type, predicate: predicate, limit: limit, sortDescriptors: sortDescriptors) { _, samples, error in
                Task { @MainActor in
                    guard self.finishQuery(queryID) else { return }
                    if let error { continuation.resume(throwing: error) } else { continuation.resume(returning: samples ?? []) }
                }
            }
            queryCancellations[queryID] = { self.health.stop(query); continuation.resume(throwing: CancellationError()) }
            health.execute(query)
          }
        }, onCancel: { Task { @MainActor in self.cancelQuery(queryID) } })
    }
    private struct MainSleep {
        let metric: HealthMetric
        let start: Date
        let end: Date
        let nap: HealthMetric?
        let deepMinutes: Double?
        let coreMinutes: Double?
        let remMinutes: Double?
    }
    private static func stageMinutes(_ samples: [HKCategorySample], stage: HKCategoryValueSleepAnalysis, bounds: DateInterval) -> Double? {
        let intervals = samples
            .filter { $0.value == stage.rawValue }
            .compactMap { sample -> DateInterval? in
                let s = max(sample.startDate, bounds.start)
                let e = min(sample.endDate, bounds.end)
                return e > s ? DateInterval(start: s, end: e) : nil
            }
            .sorted { $0.start < $1.start }
        guard var current = intervals.first else { return nil }
        var total = 0.0
        for item in intervals.dropFirst() {
            if item.start <= current.end {
                current = DateInterval(start: current.start, end: max(current.end, item.end))
            } else {
                total += current.duration
                current = item
            }
        }
        total += current.duration
        return total > 0 ? total / 60.0 : nil
    }
    private func mainSleep(start: Date, end: Date, preferred: String) async throws -> MainSleep? {
        let previous = ClubDates.calendar.date(byAdding: .day, value: -2, to: start) ?? start
        let records = try await samples(type: HKCategoryType(.sleepAnalysis), start: previous, end: min(end, Date()))
        let asleep = Set([HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue, HKCategoryValueSleepAnalysis.asleepCore.rawValue, HKCategoryValueSleepAnalysis.asleepDeep.rawValue, HKCategoryValueSleepAnalysis.asleepREM.rawValue])
        let groups = Dictionary(grouping: records.compactMap { $0 as? HKCategorySample }.filter { asleep.contains($0.value) && $0.endDate <= min(end, Date()) }, by: { $0.sourceRevision.source.bundleIdentifier })
        var options: [MainSleep] = []
        for values in groups.values {
            guard let first = values.first else { continue }
            let episodes = SleepEpisodeRules.episodes(values.map { DateInterval(start: $0.startDate, end: $0.endDate) }).filter { $0.end >= start && $0.end < end }
            guard let main = episodes.max(by: { $0.seconds < $1.seconds }), main.seconds >= 1800 else { continue }
            let source = Self.source(first.sourceRevision.source)
            let other = episodes.filter { $0.start != main.start }.reduce(0) { $0 + $1.seconds }
            let bounds = DateInterval(start: main.start, end: main.end)
            options.append(MainSleep(
                metric: HealthMetric(value: main.seconds / 3600, source: source, recordedAt: main.end),
                start: main.start,
                end: main.end,
                nap: other > 0 ? HealthMetric(value: other / 3600, source: source, recordedAt: episodes.map(\.end).max()) : nil,
                deepMinutes: Self.stageMinutes(values, stage: .asleepDeep, bounds: bounds),
                coreMinutes: Self.stageMinutes(values, stage: .asleepCore, bounds: bounds),
                remMinutes: Self.stageMinutes(values, stage: .asleepREM, bounds: bounds)
            ))
        }
        return options.first { $0.metric.source.id == preferred } ?? options.max { $0.metric.value == $1.metric.value ? $0.metric.source.id > $1.metric.source.id : $0.metric.value < $1.metric.value }
    }
    private func sleep(start: Date, end: Date, preferred: String) async throws -> HealthMetric? {
        let records = try await samples(type: HKCategoryType(.sleepAnalysis), start: start, end: end)
        let asleep = Set([HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue, HKCategoryValueSleepAnalysis.asleepCore.rawValue, HKCategoryValueSleepAnalysis.asleepDeep.rawValue, HKCategoryValueSleepAnalysis.asleepREM.rawValue])
        let groups = Dictionary(grouping: records.compactMap { $0 as? HKCategorySample }.filter { asleep.contains($0.value) }, by: { $0.sourceRevision.source.bundleIdentifier })
        var metrics: [HealthMetric] = []
        for group in groups.values {
            var intervals = group.map { (max($0.startDate, start), min($0.endDate, end)) }.filter { $0.1 > $0.0 }.sorted { $0.0 < $1.0 }
            guard !intervals.isEmpty, let first = group.first else { continue }
            var current = intervals.removeFirst(); var seconds = 0.0
            for interval in intervals {
                if interval.0 <= current.1 { current.1 = max(current.1, interval.1) }
                else { seconds += current.1.timeIntervalSince(current.0); current = interval }
            }
            seconds += current.1.timeIntervalSince(current.0)
            metrics.append(HealthMetric(value: seconds / 3600, source: Self.source(first.sourceRevision.source)))
        }
        var chosen = metrics.first { $0.source.id == preferred } ?? metrics.sorted { $0.value == $1.value ? $0.source.id < $1.source.id : $0.value > $1.value }.first
        chosen?.availableSources = metrics.map(\.source)
        return chosen
    }
    private static func workoutKind(_ type: HKWorkoutActivityType) -> String {
        switch type {
        case .running: return "running"
        case .walking: return "walking"
        case .cycling: return "cycling"
        case .swimming: return "swimming"
        case .traditionalStrengthTraining, .functionalStrengthTraining: return "strength"
        case .highIntensityIntervalTraining: return "interval"
        case .yoga: return "yoga"
        case .hiking: return "hiking"
        case .rowing: return "rowing"
        case .crossCountrySkiing: return "skiing"
        case .elliptical: return "elliptical"
        case .stairClimbing: return "stairs"
        case .jumpRope: return "jumpRope"
        case .dance: return "dance"
        case .mixedCardio: return "mixedCardio"
        default: return "hk-\(type.rawValue)"
        }
    }
    private static func workoutName(_ type: HKWorkoutActivityType) -> String {
        switch type {
        case .running: return "跑步"
        case .walking: return "步行"
        case .cycling: return "骑行"
        case .swimming: return "游泳"
        case .traditionalStrengthTraining, .functionalStrengthTraining: return "力量训练"
        case .highIntensityIntervalTraining: return "间歇训练"
        case .yoga: return "瑜伽"
        case .hiking: return "徒步"
        case .rowing: return "划船"
        case .crossCountrySkiing: return "滑雪机"
        case .elliptical: return "椭圆机"
        case .stairClimbing: return "爬楼梯"
        case .jumpRope: return "跳绳"
        case .dance: return "舞蹈"
        case .mixedCardio: return "混合有氧"
        default: return "设备运动"
        }
    }
}


enum WorkoutAssociation {
    private static let catalogKinds: [String: String] = ["0001": "strength", "0002": "strength", "0003": "strength", "0006": "strength", "0007": "strength", "0009": "strength", "0011": "strength", "0015": "strength", "0017": "strength", "0019": "strength", "0024": "strength", "0025": "strength", "0026": "strength", "0027": "strength", "0030": "strength", "0031": "strength", "0032": "strength", "0033": "strength", "0038": "strength", "0041": "strength", "0042": "strength", "0043": "strength", "0044": "strength", "0047": "strength", "0049": "strength", "0054": "strength", "0060": "strength", "0063": "strength", "0069": "strength", "0070": "strength", "0072": "strength", "0073": "strength", "0074": "strength", "0076": "strength", "0078": "strength", "0080": "strength", "0081": "strength", "0082": "strength", "0084": "strength", "0085": "strength", "0088": "strength", "0091": "strength", "0092": "strength", "0094": "strength", "0095": "strength", "0098": "strength", "0099": "strength", "0104": "strength", "0106": "strength", "0113": "strength", "0114": "strength", "0116": "strength", "0117": "strength", "0118": "strength", "0120": "strength", "0122": "strength", "0123": "strength", "0124": "strength", "0126": "strength", "0129": "strength", "0150": "strength", "0151": "strength", "0154": "strength", "0158": "strength", "0160": "strength", "0162": "strength", "0165": "strength", "0167": "strength", "0168": "strength", "0169": "strength", "0171": "strength", "0173": "strength", "0175": "strength", "0177": "strength", "0178": "strength", "0179": "strength", "0184": "strength", "0185": "strength", "0188": "strength", "0189": "strength", "0190": "strength", "0192": "strength", "0193": "strength", "0194": "strength", "0195": "strength", "0196": "strength", "0200": "strength", "0201": "strength", "0202": "strength", "0203": "strength", "0206": "strength", "0207": "strength", "0208": "strength", "0209": "strength", "0210": "strength", "0212": "strength", "0214": "strength", "0215": "strength", "0216": "strength", "0218": "strength", "0219": "strength", "0220": "strength", "0222": "strength", "0223": "strength", "0225": "strength", "0226": "strength", "0228": "strength", "0230": "strength", "0233": "strength", "0234": "strength", "0235": "strength", "0237": "strength", "0238": "strength", "0241": "strength", "0242": "strength", "0243": "strength", "0245": "strength", "0246": "strength", "0247": "strength", "0251": "strength", "0253": "strength", "0259": "strength", "0260": "strength", "0262": "strength", "0267": "strength", "0271": "strength", "0272": "strength", "0274": "strength", "0276": "strength", "0277": "strength", "0279": "strength", "0282": "strength", "0283": "strength", "0284": "strength", "0285": "strength", "0289": "strength", "0291": "strength", "0292": "strength", "0293": "strength", "0294": "strength", "0297": "strength", "0298": "strength", "0299": "strength", "0300": "strength", "0301": "strength", "0302": "strength", "0303": "strength", "0308": "strength", "0310": "strength", "0313": "strength", "0314": "strength", "0315": "strength", "0319": "strength", "0320": "strength", "0321": "strength", "0323": "strength", "0326": "strength", "0327": "strength", "0329": "strength", "0330": "strength", "0333": "strength", "0334": "strength", "0336": "strength", "0339": "strength", "0340": "strength", "0344": "strength", "0351": "strength", "0355": "strength", "0356": "strength", "0358": "strength", "0359": "strength", "0361": "strength", "0364": "strength", "0369": "strength", "0372": "strength", "0375": "strength", "0377": "strength", "0381": "strength", "0383": "strength", "0384": "strength", "0387": "strength", "0388": "strength", "0389": "strength", "0391": "strength", "0392": "strength", "0396": "strength", "0398": "strength", "0399": "strength", "0400": "strength", "0404": "strength", "0405": "strength", "0407": "strength", "0409": "strength", "0410": "strength", "0411": "strength", "0413": "strength", "0414": "strength", "0417": "strength", "0425": "strength", "0426": "strength", "0427": "strength", "0430": "strength", "0431": "strength", "0437": "strength", "0439": "strength", "0443": "strength", "0446": "strength", "0447": "strength", "0449": "strength", "0451": "strength", "0452": "strength", "0453": "strength", "0454": "strength", "0455": "strength", "0459": "strength", "0464": "strength", "0474": "strength", "0475": "strength", "0476": "strength", "0488": "strength", "0489": "strength", "0490": "strength", "0491": "strength", "0493": "strength", "0495": "strength", "0496": "strength", "0498": "strength", "0499": "strength", "0507": "strength", "0514": "strength", "0519": "strength", "0520": "strength", "0521": "strength", "0522": "strength", "0528": "strength", "0532": "strength", "0533": "strength", "0534": "strength", "0537": "strength", "0540": "strength", "0541": "strength", "0542": "strength", "0546": "strength", "0549": "strength", "0552": "strength", "0553": "strength", "0554": "strength", "0562": "strength", "0570": "strength", "0571": "strength", "0573": "strength", "0575": "strength", "0577": "strength", "0578": "strength", "0579": "strength", "0581": "strength", "0582": "strength", "0583": "strength", "0584": "strength", "0585": "strength", "0586": "strength", "0588": "strength", "0590": "strength", "0592": "strength", "0593": "strength", "0594": "strength", "0595": "strength", "0596": "strength", "0597": "strength", "0598": "strength", "0599": "strength", "0600": "strength", "0601": "strength", "0602": "strength", "0603": "strength", "0604": "strength", "0605": "strength", "0606": "strength", "0607": "strength", "0620": "strength", "0628": "strength", "0634": "strength", "0635": "strength", "0641": "strength", "0650": "strength", "0651": "strength", "0652": "strength", "0659": "strength", "0660": "strength", "0662": "strength", "0663": "strength", "0664": "strength", "0675": "strength", "0677": "strength", "0684": "running", "0685": "running", "0687": "strength", "0688": "strength", "0689": "strength", "0691": "strength", "0696": "strength", "0699": "strength", "0705": "strength", "0710": "strength", "0717": "strength", "0730": "strength", "0735": "strength", "0738": "strength", "0739": "strength", "0740": "strength", "0741": "strength", "0743": "strength", "0744": "strength", "0748": "strength", "0750": "strength", "0751": "strength", "0752": "strength", "0753": "strength", "0755": "strength", "0756": "strength", "0757": "strength", "0761": "strength", "0762": "strength", "0763": "strength", "0764": "strength", "0765": "strength", "0767": "strength", "0768": "strength", "0770": "strength", "0773": "strength", "0774": "strength", "0775": "strength", "0795": "strength", "0805": "strength", "0806": "strength", "0807": "strength", "0808": "strength", "0809": "strength", "0811": "strength", "0812": "strength", "0814": "strength", "0815": "strength", "0818": "strength", "0826": "strength", "0830": "strength", "0832": "strength", "0833": "strength", "0834": "strength", "0841": "strength", "0845": "strength", "0846": "strength", "0856": "strength", "0857": "strength", "0859": "strength", "0860": "strength", "0861": "strength", "0862": "strength", "0863": "strength", "0864": "strength", "0865": "strength", "0866": "strength", "0868": "strength", "0871": "strength", "0872": "strength", "0873": "strength", "0874": "strength", "0968": "strength", "0969": "strength", "0970": "strength", "0971": "strength", "0972": "strength", "0974": "strength", "0975": "strength", "0976": "strength", "0978": "strength", "0979": "strength", "0980": "strength", "0983": "strength", "0984": "strength", "0985": "strength", "0988": "strength", "0989": "strength", "0990": "strength", "0991": "strength", "0993": "strength", "0994": "strength", "0997": "strength", "0998": "strength", "0999": "strength", "1000": "strength", "1001": "strength", "1002": "strength", "1004": "strength", "1005": "strength", "1007": "strength", "1008": "strength", "1009": "strength", "1011": "strength", "1015": "strength", "1016": "strength", "1017": "strength", "1022": "strength", "1253": "strength", "1254": "strength", "1261": "strength", "1265": "strength", "1273": "strength", "1274": "strength", "1275": "strength", "1281": "strength", "1297": "strength", "1298": "strength", "1299": "strength", "1300": "strength", "1302": "strength", "1306": "strength", "1311": "strength", "1313": "strength", "1314": "strength", "1316": "strength", "1317": "strength", "1318": "strength", "1323": "strength", "1326": "strength", "1327": "strength", "1328": "strength", "1329": "strength", "1331": "strength", "1345": "strength", "1347": "strength", "1348": "strength", "1350": "strength", "1351": "strength", "1356": "strength", "1359": "strength", "1360": "strength", "1361": "strength", "1362": "strength", "1372": "strength", "1373": "strength", "1375": "strength", "1376": "strength", "1379": "strength", "1383": "strength", "1384": "strength", "1387": "strength", "1392": "strength", "1393": "strength", "1396": "strength", "1408": "strength", "1409": "strength", "1410": "strength", "1413": "strength", "1415": "strength", "1422": "strength", "1423": "strength", "1425": "strength", "1427": "strength", "1429": "strength", "1431": "strength", "1433": "strength", "1434": "strength", "1435": "strength", "1436": "strength", "1437": "strength", "1451": "strength", "1452": "strength", "1456": "strength", "1458": "strength", "1459": "strength", "1460": "strength", "1468": "strength", "1471": "strength", "1489": "strength", "1490": "strength", "1615": "strength", "1630": "strength", "1631": "strength", "1632": "strength", "1633": "strength", "1634": "strength", "1636": "strength", "1639": "strength", "1641": "strength", "1663": "strength", "1669": "strength", "1674": "strength", "1678": "strength", "1688": "strength", "1700": "strength", "1705": "strength", "1717": "strength", "1719": "strength", "1722": "strength", "1723": "strength", "1724": "strength", "1726": "strength", "1728": "strength", "1729": "strength", "1748": "strength", "1749": "strength", "1751": "strength", "1755": "strength", "1756": "strength", "1757": "strength", "1758": "strength", "1759": "strength", "1760": "strength", "1761": "strength", "1764": "strength", "1771": "strength", "1774": "strength", "2135": "strength", "2137": "strength", "2138": "cycling", "2141": "elliptical", "2142": "skiing", "2144": "strength", "2186": "strength", "2204": "strength", "2285": "strength", "2286": "strength", "2288": "strength", "2300": "strength", "2311": "stairs", "2317": "strength", "2329": "strength", "2333": "strength", "2355": "strength", "2368": "strength", "2398": "strength", "2399": "strength", "2400": "strength", "2429": "strength", "2611": "strength", "2612": "jumpRope", "2616": "strength", "2736": "strength", "2741": "strength", "2796": "strength", "2799": "strength", "2802": "strength", "2803": "strength", "2805": "strength", "2963": "strength", "3006": "strength", "3007": "strength", "3010": "strength", "3011": "strength", "3013": "strength", "3017": "strength", "3021": "strength", "3122": "strength", "3123": "strength", "3124": "strength", "3132": "strength", "3142": "strength", "3144": "strength", "3145": "strength", "3193": "strength", "3195": "strength", "3200": "strength", "3202": "strength", "3211": "strength", "3213": "strength", "3236": "strength", "3237": "strength", "3239": "strength", "3294": "strength", "3470": "strength", "3523": "strength", "3541": "strength", "3544": "strength", "3545": "strength", "3548": "strength", "3561": "strength", "3563": "strength", "3582": "strength", "3635": "strength", "3640": "strength", "3645": "strength", "3656": "running", "3663": "strength", "3666": "walking", "3667": "strength", "3670": "strength", "3679": "strength", "3699": "strength", "3759": "strength", "3769": "strength", "5201": "strength", "boji-basic-bird-dog": "strength", "boji-basic-plank": "strength", "boji-basic-squat": "strength", "boji-basic-wall-sit": "strength", "boji-cardio-cycle": "cycling", "boji-cardio-dance": "dance", "boji-cardio-row": "rowing", "boji-cardio-stairs": "stairs", "boji-cardio-swim-breast": "swimming", "boji-cardio-swim-free": "swimming", "boji-cardio-walk": "walking"]
    static func activityKind(for exercise: Exercise) -> String? {
        guard exercise.customExerciseID == nil else { return nil }
        if let id = exercise.libraryID { return catalogKinds[id] }
        // Legacy strength records without a catalog ID retain the previous matching behavior.
        return exercise.sets.contains { $0.validCompletion && $0.durationSeconds == nil } ? "strength" : nil
    }
    static func expectedKind(for day: DayLog) -> String? {
        let completed = day.trainingLog.exercises.filter { $0.sets.contains(where: \.validCompletion) }
        guard !completed.isEmpty else { return nil }
        let values = completed.compactMap(activityKind)
        let unique = Set(values)
        if unique.count == 1, let single = unique.first { return single }
        // Mixed rep + timed sets in a resistance workout still align best with strength tracking.
        if unique.contains("strength") { return "strength" }
        return values.first
    }
    static func suggestedIDs(for day: DayLog, workouts: [DeviceWorkout]) -> Set<String> {
        let reserved = Set((day.workoutSessions ?? []).filter { $0.id != day.activeWorkoutSessionID }.compactMap(\.linkedDeviceWorkoutID))
        guard let expected = expectedKind(for: day) else { return [] }
        let training = day.trainingLog
        guard let start = training.workoutStartedAt, let end = training.workoutEndedAt ?? Optional(start.addingTimeInterval(3600)),
              end > start, end.timeIntervalSince(start) <= 6 * 3600 else { return [] }
        let ownBundle = Bundle.main.bundleIdentifier
        return Set(workouts.filter { workout in
            guard !reserved.contains(workout.id) else { return false }
            if let ownBundle, workout.source.id == ownBundle { return false }
            // BUILD170：薄肌手表分段记录的任意一段都可以代表这一场（比如力量那段太短被丢弃，只剩跑步段）。
            let kindCompatible = workout.comparableKind == expected
                || (expected == "strength" && ["strength", "interval", nil].contains(workout.comparableKind))
                || workout.segmentGroup != nil
            guard kindCompatible else { return false }
            let overlap = min(end, workout.end).timeIntervalSince(max(start, workout.start))
            let shortest = min(end.timeIntervalSince(start), workout.end.timeIntervalSince(workout.start))
            if shortest > 0 && overlap / shortest >= 0.25 { return true }
            // Match external Watch workouts recorded on the same session within ±2 hours.
            return abs(workout.start.timeIntervalSince(start)) <= 7200 || abs(workout.end.timeIntervalSince(end)) <= 7200
        }.map(\.id))
    }
    static func autoMatchedSummary(for day: DayLog, health: HealthDay?) -> (matched: DeviceWorkout?, standalone: [DeviceWorkout]) {
        guard let workouts = health?.workouts, !workouts.isEmpty else { return (nil, []) }
        if let linkedID = day.linkedDeviceWorkoutID, let explicit = workouts.first(where: { $0.id == linkedID }) {
            return mergingSegments(of: explicit, in: workouts)
        }
        let suggested = suggestedIDs(for: day, workouts: workouts)
        guard let matched = workouts.first(where: { suggested.contains($0.id) }) else { return (nil, workouts) }
        return mergingSegments(of: matched, in: workouts)
    }

    /// BUILD170：手表把同一场训练分段写进健康（力量一段、跑步一段……）。
    /// 匹配到其中一段时，把同一编号的各段合成一条：时间取首尾，时长、消耗、距离相加，平均心率按时长加权；
    /// 其余几段不再算成「额外的手表运动」。保留匹配段的 id，手动关联、去重都不受影响。
    static func mergingSegments(of primary: DeviceWorkout, in workouts: [DeviceWorkout]) -> (matched: DeviceWorkout, standalone: [DeviceWorkout]) {
        guard let group = primary.segmentGroup, !group.isEmpty else {
            return (primary, workouts.filter { $0.id != primary.id })
        }
        let parts = workouts.filter { $0.segmentGroup == group }.sorted { $0.start < $1.start }
        guard parts.count > 1 else { return (primary, workouts.filter { $0.id != primary.id }) }
        var merged = primary
        merged.start = parts.map(\.start).min() ?? primary.start
        merged.end = parts.map(\.end).max() ?? primary.end
        merged.minutes = parts.reduce(0) { $0 + $1.minutes }
        let calories = parts.compactMap(\.calories)
        merged.calories = calories.isEmpty ? nil : calories.reduce(0, +)
        let distances = parts.compactMap(\.distanceKM)
        merged.distanceKM = distances.isEmpty ? nil : distances.reduce(0, +)
        let weighted = parts.compactMap { part in part.averageHeartRate.map { ($0, max(1, part.minutes)) } }
        let weight = weighted.reduce(0) { $0 + $1.1 }
        merged.averageHeartRate = weight > 0 ? weighted.reduce(0) { $0 + $1.0 * $1.1 } / weight : primary.averageHeartRate
        var names: [String] = []
        for part in parts where !names.contains(part.name) { names.append(part.name) }
        merged.segmentNames = names
        merged.name = names.joined(separator: " + ")
        return (merged, workouts.filter { $0.segmentGroup != group })
    }
}

struct SleepEpisode: Equatable {
    var start: Date
    var end: Date
    var seconds: Double
}
enum SleepEpisodeRules {
    static func episodes(_ values: [DateInterval]) -> [SleepEpisode] {
        var union: [DateInterval] = []
        for interval in values.filter({ $0.duration > 0 }).sorted(by: { $0.start < $1.start }) {
            if let last = union.last, interval.start <= last.end {
                union[union.count - 1] = DateInterval(start: last.start, end: max(last.end, interval.end))
            } else { union.append(interval) }
        }
        var result: [SleepEpisode] = []
        for interval in union {
            if let last = result.last, interval.start.timeIntervalSince(last.end) <= 90 * 60 {
                result[result.count - 1].end = interval.end
                result[result.count - 1].seconds += interval.duration
            } else { result.append(SleepEpisode(start: interval.start, end: interval.end, seconds: interval.duration)) }
        }
        return result
    }
}

// MARK: - BUILD180 身体页扩展数据
// 只读、只在本机展示：不写进 HealthDay 缓存、不进 sharingSummary、不上传云端。
// 放在本文件是因为要复用 private 的 `health` / `samples` / `mainSleep`（同文件扩展可访问 private 成员）。
extension HealthDataService {
    /// 新增读取类型里是否还有用户没决定过的（老用户升级后需要补弹一次授权）。
    func b180NeedsReadPrompt() async -> Bool {
        guard enabled, available, accountID != nil, storageAvailable else { return false }
        guard let status = try? await health.statusForAuthorizationRequest(toShare: [], read: readTypes) else { return false }
        return status == .shouldRequest
    }

    /// 身体页「恢复度 / 睡眠 / 活动圆环 / 心肺适能 / 更多指标」所需的全部数据，一次并发拉取。
    /// 每一项独立容错：没授权或没数据就是空数组 / nil，卡片据此自行隐藏。
    func b180Insights(endingOn date: Date) async -> B180BodyInsights {
        var result = B180BodyInsights(date: date)
        guard enabled, available, accountID != nil, storageAvailable else {
            result.loaded = true
            result.unavailable = true
            return result
        }
        let cal = ClubDates.calendar
        let dayStart = cal.startOfDay(for: date)
        guard dayStart <= Date() else {
            // 未来日期：没有任何健康数据，按「已加载、无数据」处理，各卡自行隐藏。
            result.loaded = true
            return result
        }
        let preferred = preferredSource
        let bpm = HKUnit.count().unitDivided(by: .minute())

        async let hrv = b180DailyStats(.heartRateVariabilitySDNN, unit: HKUnit.secondUnit(with: .milli), days: 31, endingOn: dayStart)
        async let rhr = b180DailyStats(.restingHeartRate, unit: bpm, days: 31, endingOn: dayStart)
        async let resp = b180DailyStats(.respiratoryRate, unit: bpm, days: 7, endingOn: dayStart)
        async let spo2 = b180DailyStats(.oxygenSaturation, unit: .percent(), days: 7, endingOn: dayStart, scale: 100)
        async let hrr = b180DailyStats(.heartRateRecoveryOneMinute, unit: bpm, days: 30, endingOn: dayStart)
        async let wrist = b180DailyStats(.appleSleepingWristTemperature, unit: .degreeCelsius(), days: 31, endingOn: dayStart)
        async let stand = b180DailyStats(.appleStandTime, unit: .minute(), days: 7, endingOn: dayStart)
        async let walkHR = b180DailyStats(.walkingHeartRateAverage, unit: bpm, days: 7, endingOn: dayStart)
        async let daylight = bojiDaylightSeries(days: 7, endingOn: dayStart)
        async let vo2 = vo2MaxHistory(days: 365, endingOn: dayStart)
        async let rings = b180ActivitySummaries(days: 7, endingOn: dayStart)
        async let sleepData = b180SleepNights(days: 7, endingOn: dayStart, preferred: preferred)

        result.hrvDaily = await hrv
        result.rhrDaily = await rhr
        result.vo2History = await vo2.map { B180DayValue(date: $0.date, value: $0.value) }
        result.ringsWeek = await rings
        let sleepResult = await sleepData
        result.sleepNights = sleepResult.nights
        result.lastNight = sleepResult.latest
        result.sleepSegments = sleepResult.segments
        result.lastNightHRV = sleepResult.hrv
        var extras: [String: [B180DayValue]] = [:]
        extras[B180ExtraMetric.respiratory.rawValue] = await resp
        extras[B180ExtraMetric.oxygen.rawValue] = await spo2
        extras[B180ExtraMetric.hrRecovery.rawValue] = await hrr
        extras[B180ExtraMetric.wristTemperature.rawValue] = await wrist
        extras[B180ExtraMetric.standTime.rawValue] = await stand
        extras[B180ExtraMetric.walkingHeartRate.rawValue] = await walkHR
        extras[B180ExtraMetric.daylight.rawValue] = await daylight
        result.extras = extras.filter { !$0.value.isEmpty }
        result.loaded = true
        return result
    }

    private func bojiDaylightSeries(days: Int, endingOn end: Date) async -> [B180DayValue] {
        guard #available(iOS 17.0, *) else { return [] }
        return await b180DailyStats(.timeInDaylight, unit: .minute(), days: days, endingOn: end)
    }

    /// 按天聚合（含 endStart 当天）。累计型取总和、离散型取均值——按类型自己的 aggregationStyle 选，
    /// 选错统计选项 HealthKit 会直接抛异常，所以不能写死。
    private func b180DailyStats(_ id: HKQuantityTypeIdentifier, unit: HKUnit, days count: Int,
                                endingOn endStart: Date, scale: Double = 1) async -> [B180DayValue] {
        let cal = ClubDates.calendar
        guard count > 0,
              let start = cal.date(byAdding: .day, value: -(count - 1), to: endStart),
              let endExclusive = cal.date(byAdding: .day, value: 1, to: endStart) else { return [] }
        let type = HKQuantityType(id)
        let cumulative = type.aggregationStyle == .cumulative
        let predicate = HKQuery.predicateForSamples(withStart: start, end: endExclusive, options: [])
        let store = health
        return await withCheckedContinuation { continuation in
            let query = HKStatisticsCollectionQuery(
                quantityType: type,
                quantitySamplePredicate: predicate,
                options: cumulative ? .cumulativeSum : .discreteAverage,
                anchorDate: start,
                intervalComponents: DateComponents(day: 1)
            )
            query.initialResultsHandler = { _, collection, _ in
                var points: [B180DayValue] = []
                collection?.enumerateStatistics(from: start, to: endStart) { stats, _ in
                    let quantity = cumulative ? stats.sumQuantity() : stats.averageQuantity()
                    guard let raw = quantity?.doubleValue(for: unit), raw.isFinite, raw > 0 else { return }
                    points.append(B180DayValue(date: stats.startDate, value: raw * scale))
                }
                continuation.resume(returning: points)
            }
            store.execute(query)
        }
    }

    /// 最近 N 天的活动圆环。没戴手表的用户系统不会生成圆环（或目标全是 0），这种直接丢掉。
    private func b180ActivitySummaries(days count: Int, endingOn endStart: Date) async -> [B180ActivityRings] {
        let cal = ClubDates.calendar
        guard count > 0, let start = cal.date(byAdding: .day, value: -(count - 1), to: endStart) else { return [] }
        var startComponents = cal.dateComponents([.era, .year, .month, .day], from: start)
        startComponents.calendar = cal
        var endComponents = cal.dateComponents([.era, .year, .month, .day], from: endStart)
        endComponents.calendar = cal
        let predicate = HKQuery.predicate(forActivitySummariesBetweenStart: startComponents, end: endComponents)
        let store = health
        return await withCheckedContinuation { continuation in
            let query = HKActivitySummaryQuery(predicate: predicate) { _, summaries, _ in
                let rings: [B180ActivityRings] = (summaries ?? []).compactMap { summary in
                    var components = summary.dateComponents(for: cal)
                    components.calendar = cal
                    guard let day = cal.date(from: components) else { return nil }
                    let usesMoveTime = summary.activityMoveMode == .appleMoveTime
                    let move = usesMoveTime
                        ? summary.appleMoveTime.doubleValue(for: .minute())
                        : summary.activeEnergyBurned.doubleValue(for: .kilocalorie())
                    let moveGoal = usesMoveTime
                        ? summary.appleMoveTimeGoal.doubleValue(for: .minute())
                        : summary.activeEnergyBurnedGoal.doubleValue(for: .kilocalorie())
                    let exercise = summary.appleExerciseTime.doubleValue(for: .minute())
                    let exerciseGoal = summary.exerciseTimeGoal?.doubleValue(for: .minute()) ?? 30
                    let stand = summary.appleStandHours.doubleValue(for: .count())
                    let standGoal = summary.standHoursGoal?.doubleValue(for: .count()) ?? 12
                    guard moveGoal > 0 || move > 0 || exercise > 0 || stand > 0 else { return nil }
                    return B180ActivityRings(date: cal.startOfDay(for: day), move: move, moveGoal: moveGoal,
                                             moveInMinutes: usesMoveTime, exercise: exercise, exerciseGoal: exerciseGoal,
                                             stand: stand, standGoal: standGoal)
                }.sorted { $0.date < $1.date }
                continuation.resume(returning: rings)
            }
            store.execute(query)
        }
    }

    /// 近 N 晚主睡眠（复用首页同一套主睡眠判定），外加最近一晚的分期时间线与睡眠期间 HRV。
    private func b180SleepNights(days count: Int, endingOn endStart: Date, preferred: String) async
        -> (nights: [B180SleepNight], latest: B180SleepNight?, segments: [B180SleepSegment], hrv: Double?) {
        let cal = ClubDates.calendar
        var nights: [B180SleepNight] = []
        var latestMain: MainSleep?
        for offset in stride(from: count - 1, through: 0, by: -1) {
            guard let dayStart = cal.date(byAdding: .day, value: -offset, to: endStart),
                  let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart) else { continue }
            guard let main = try? await mainSleep(start: dayStart, end: dayEnd, preferred: preferred) else { continue }
            nights.append(B180SleepNight(date: dayStart, start: main.start, end: main.end, asleepHours: main.metric.value))
            latestMain = main
        }
        guard let main = latestMain, let latest = nights.last else { return (nights, nil, [], nil) }

        // 分期时间线：只取主睡眠那个来源的样本，按主睡眠区间裁剪。
        let sourceID = main.metric.source.id
        let stageRecords = (try? await samples(type: HKCategoryType(.sleepAnalysis),
                                               start: main.start.addingTimeInterval(-3600),
                                               end: main.end.addingTimeInterval(3600))) ?? []
        let segments: [B180SleepSegment] = stageRecords.compactMap { $0 as? HKCategorySample }
            .filter { $0.sourceRevision.source.bundleIdentifier == sourceID }
            .compactMap { sample -> B180SleepSegment? in
                guard let stage = B180SleepSegment.Stage(sleepValue: sample.value) else { return nil }
                let s = max(sample.startDate, main.start)
                let e = min(sample.endDate, main.end)
                guard e > s else { return nil }
                return B180SleepSegment(stage: stage, start: s, end: e)
            }
            .sorted { $0.start < $1.start }

        // 睡眠期间的 HRV 均值（Apple Watch 夜间测得的最稳定，恢复度用它对比基线）。
        let msUnit = HKUnit.secondUnit(with: .milli)
        let hrvRecords = (try? await samples(type: HKQuantityType(.heartRateVariabilitySDNN), start: main.start, end: main.end)) ?? []
        let hrvValues = hrvRecords.compactMap { ($0 as? HKQuantitySample)?.quantity.doubleValue(for: msUnit) }
            .filter { $0.isFinite && $0 > 0 }
        let nightHRV = hrvValues.isEmpty ? nil : hrvValues.reduce(0, +) / Double(hrvValues.count)
        return (nights, latest, segments, nightHRV)
    }
}


// MARK: - BUILD183 #7 #8：身体页小卡详情页用的按天序列

extension HealthDataService {
    /// 最近 `days` 天（含 `date` 当天）的按天数值。只读取 BUILD180 已经申请过读取权限的类型。
    func b183DailySeries(_ metric: B183BodyMetric, days: Int, endingOn date: Date) async -> [B180DayValue] {
        guard enabled, available, accountID != nil, storageAvailable else { return [] }
        let end = ClubDates.calendar.startOfDay(for: min(date, Date()))
        let bpm = HKUnit.count().unitDivided(by: .minute())
        switch metric {
        case .energy:
            return await b180DailyStats(.activeEnergyBurned, unit: .kilocalorie(), days: days, endingOn: end)
        case .rhr:
            return await b180DailyStats(.restingHeartRate, unit: bpm, days: days, endingOn: end)
        case .hrv:
            return await b180DailyStats(.heartRateVariabilitySDNN, unit: HKUnit.secondUnit(with: .milli), days: days, endingOn: end)
        case .exercise:
            return await b180DailyStats(.appleExerciseTime, unit: .minute(), days: days, endingOn: end)
        case .standTime:
            return await b180DailyStats(.appleStandTime, unit: .minute(), days: days, endingOn: end)
        case .walkingHeartRate:
            return await b180DailyStats(.walkingHeartRateAverage, unit: bpm, days: days, endingOn: end)
        case .daylight:
            return await bojiDaylightSeries(days: days, endingOn: end)
        case .respiratory:
            return await b180DailyStats(.respiratoryRate, unit: bpm, days: days, endingOn: end)
        case .oxygen:
            return await b180DailyStats(.oxygenSaturation, unit: .percent(), days: days, endingOn: end, scale: 100)
        case .hrRecovery:
            return await b180DailyStats(.heartRateRecoveryOneMinute, unit: bpm, days: days, endingOn: end)
        case .wristTemperature:
            return await b180DailyStats(.appleSleepingWristTemperature, unit: .degreeCelsius(), days: days, endingOn: end)
        case .sleep:
            let result = await b180SleepNights(days: days, endingOn: end, preferred: preferredSource)
            return result.nights.map { B180DayValue(date: $0.date, value: $0.asleepHours) }
        case .cardio:
            return await vo2MaxHistory(days: days, endingOn: end).map { B180DayValue(date: $0.date, value: $0.value) }
        }
    }

    /// 能量详情页的静息消耗（按天）。
    func b183BasalSeries(days: Int, endingOn date: Date) async -> [B180DayValue] {
        guard enabled, available, accountID != nil, storageAvailable else { return [] }
        let end = ClubDates.calendar.startOfDay(for: min(date, Date()))
        return await b180DailyStats(.basalEnergyBurned, unit: .kilocalorie(), days: days, endingOn: end)
    }
}

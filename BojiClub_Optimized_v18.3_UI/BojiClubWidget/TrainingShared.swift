import Foundation
import WidgetKit
import AppIntents

struct TrainingWidgetSnapshot: Codable, Equatable {
    var date: String = ""
    var workoutName: String = "今天还没有训练计划"
    var completedSets: Int = 0
    var totalSets: Int = 0
    var calories: Double = 0
    var protein: Double = 0
    var mealCount: Int? = nil
    var updatedAt: Date = .distantPast
    var knownMealCount: Int? = nil
    // 扩展字段（均可选，保持旧缓存 100% 向后兼容）
    var carbs: Double? = nil
    var fat: Double? = nil
    var calorieTarget: Double? = nil
    var proteinTarget: Double? = nil
    var carbsTarget: Double? = nil
    var fatTarget: Double? = nil
    var weeklyTrainedDays: Int? = nil
    var weeklyTargetDays: Int? = nil
    var weeklyFlags: [Bool]? = nil
    var streakDays: Int? = nil
    var exerciseNames: [String]? = nil
    var steps: Int? = nil
    var sleepHours: Double? = nil
    var cardioMinutes: Int? = nil
    var cardioDistanceKM: Double? = nil
    var cardioElevationMeters: Int? = nil
    // 力量口径（不含有氧）。有氧日的主指标改看时长与距离，
    // 否则「30 分钟爬坡」在小组件上只会显示成「0/1 组」，像什么都没做。
    var strengthTotalSets: Int? = nil
    var strengthCompletedSets: Int? = nil
    // BUILD185 #11：新小组件用到的字段（均可选，旧缓存照常解码）。
    /// 本周一到周日每天的训练容量（kg）。
    var weeklyVolumes: [Double]? = nil
    /// 今天前几个动作各自的完成组数 / 总组数（和 exerciseNames 一一对应）。
    var exerciseDone: [Int]? = nil
    var exerciseTotal: [Int]? = nil
    /// 「胸、三头」这样的部位标题。
    var focusTitle: String? = nil
    /// 计划里的休息日。
    var isRestDay: Bool? = nil

    var nutritionSummary: String {
        let recorded = max(0, mealCount ?? 0)
        // Missing count in old snapshots means the legacy nutrition values are known.
        let known = max(0, knownMealCount ?? (recorded > 0 || calories > 0 || protein > 0 ? max(1, recorded) : 0))
        guard known > 0 else { return recorded > 0 ? "饮食已记录  营养待补填" : "尚未记录饮食" }
        let text = "\(calories.formatted(.number.precision(.fractionLength(0)))) kcal  蛋白 \(protein.formatted(.number.precision(.fractionLength(0)))) g"
        let unknown = max(0, recorded - known)
        return unknown > 0 ? text + "  \(unknown)餐待补填" : text
    }

    var progress: Double {
        totalSets > 0 ? min(1, max(0, Double(completedSets) / Double(totalSets))) : 0
    }

    /// 只有力量组。旧快照没有这两个字段时回落到总组数。
    var strengthTotal: Int { strengthTotalSets ?? totalSets }
    var strengthCompleted: Int { strengthCompletedSets ?? completedSets }

    /// 今天只做了有氧：没有力量组，但有有氧时长。
    var isCardioOnlyDay: Bool { strengthTotal == 0 && (cardioMinutes ?? 0) > 0 }

    /// 有氧摘要，形如「30 分钟 · 2.4 km · 爬升 120m」。
    var cardioSummary: String {
        var parts: [String] = []
        if let minutes = cardioMinutes, minutes > 0 { parts.append("\(minutes) 分钟") }
        if let km = cardioDistanceKM, km > 0 {
            parts.append("\(km.formatted(.number.precision(.fractionLength(0...2)))) km")
        }
        if let elev = cardioElevationMeters, elev > 0 { parts.append("爬升 \(elev)m") }
        return parts.joined(separator: "  ")
    }

    /// 力量组的完成进度；纯有氧日按「有氧是否完成」给满格。
    var strengthProgress: Double {
        if strengthTotal > 0 { return min(1, max(0, Double(strengthCompleted) / Double(strengthTotal))) }
        return isCardioOnlyDay ? 1 : 0
    }

    var calorieProgress: Double {
        let target = calorieTarget ?? 2000
        guard target > 0 else { return 0 }
        return min(1, max(0, calories / target))
    }

    var remainingCalories: Int {
        let target = calorieTarget ?? 2000
        return max(0, Int((target - calories).rounded()))
    }
}

struct TrainingWidgetCache: Codable {
    var snapshots: [TrainingWidgetSnapshot]
}

enum TrainingWidgetDates {
    static var calendar: Calendar { Calendar(identifier: .gregorian) }
    private static let keyFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    static func key(_ date: Date) -> String {
        keyFormatter.string(from: date)
    }
    static func date(_ key: String) -> Date? {
        keyFormatter.date(from: key)
    }
}

#if canImport(ActivityKit)
import ActivityKit

struct TrainingActivityAttributes: Codable {
    struct ContentState: Codable, Hashable {
        var workoutName: String
        var completedSets: Int
        var totalSets: Int
        var remainingSeconds: Int
        var restSeconds: Int
        var restEndsAt: Date?
        // Build 111/112：新增字段必须能解码旧 Activity。
        var currentExerciseName: String? = nil
        var currentSetNumber: Int? = nil
        var isPaused: Bool = false
        var pausedElapsedSeconds: Int? = nil
        var restPausedRemaining: Int? = nil
        // Build 112 计时基准：更新时的已用时与更新时间。锁屏计时从这两个值
        // 连续推进，不需要 App 在后台每秒刷新 Activity。
        var elapsedSeconds: Int? = nil
        var updatedAt: Date? = nil
        // 跑步模式扩展字段（保持旧锁屏组件可解码）
        var isRunningMode: Bool? = nil
        var runDistanceKM: Double? = nil
        var runPaceLabel: String? = nil
        var runHeartRate: Int? = nil
        var runAutoPaused: Bool? = nil
        // 锁屏/灵动岛“完成本组”：当前组的稳定标识（exerciseID|setID）与目标文案。旧 Activity 缺省为 nil。
        var currentSetKey: String? = nil
        var currentTargetText: String? = nil
        // BUILD185 #12：三种模式各自一套显示。旧 Activity 没有 mode 时按 isRunningMode 推断。
        var mode: String? = nil
        /// 这一段休息开始的时间（锁屏 / 灵动岛的休息进度环用）。
        var restStartedAt: Date? = nil
        /// 室内有氧：器械名、千卡、心率、距离。
        var cardioMachine: String? = nil
        var cardioCalories: Int? = nil
        var cardioHeartRate: Int? = nil
        var cardioDistanceKM: Double? = nil
        /// 下一段预计组间休息秒数（锁屏/灵动岛点击「完成」时立即乐观进入组间休息倒计时）。
        var nextRestSeconds: Int? = nil

        enum CodingKeys: String, CodingKey {
            case workoutName, completedSets, totalSets, remainingSeconds, restSeconds, restEndsAt
            case currentExerciseName, currentSetNumber, isPaused, pausedElapsedSeconds, restPausedRemaining
            case elapsedSeconds, updatedAt
            case isRunningMode, runDistanceKM, runPaceLabel, runHeartRate, runAutoPaused
            case currentSetKey, currentTargetText
            case mode, restStartedAt, cardioMachine, cardioCalories, cardioHeartRate, cardioDistanceKM
            case nextRestSeconds
        }

        enum Mode: String { case strength, run, cardio }

        var activityMode: Mode {
            if let mode, let value = Mode(rawValue: mode) { return value }
            return isRunningMode == true ? .run : .strength
        }

        init(workoutName: String, completedSets: Int, totalSets: Int,
             remainingSeconds: Int, restSeconds: Int, restEndsAt: Date?,
             currentExerciseName: String? = nil, currentSetNumber: Int? = nil,
             isPaused: Bool = false, pausedElapsedSeconds: Int? = nil,
             restPausedRemaining: Int? = nil, elapsedSeconds: Int? = nil,
             updatedAt: Date? = nil, isRunningMode: Bool? = nil,
             runDistanceKM: Double? = nil, runPaceLabel: String? = nil,
             runHeartRate: Int? = nil, runAutoPaused: Bool? = nil,
             currentSetKey: String? = nil, currentTargetText: String? = nil,
             nextRestSeconds: Int? = nil) {
            self.workoutName = workoutName
            self.completedSets = completedSets
            self.totalSets = totalSets
            self.remainingSeconds = remainingSeconds
            self.restSeconds = restSeconds
            self.restEndsAt = restEndsAt
            self.currentExerciseName = currentExerciseName
            self.currentSetNumber = currentSetNumber
            self.isPaused = isPaused
            self.pausedElapsedSeconds = pausedElapsedSeconds
            self.restPausedRemaining = restPausedRemaining
            self.elapsedSeconds = elapsedSeconds
            self.updatedAt = updatedAt
            self.isRunningMode = isRunningMode
            self.runDistanceKM = runDistanceKM
            self.runPaceLabel = runPaceLabel
            self.runHeartRate = runHeartRate
            self.runAutoPaused = runAutoPaused
            self.currentSetKey = currentSetKey
            self.currentTargetText = currentTargetText
            self.nextRestSeconds = nextRestSeconds
        }

        // AUD-004/FIX-004：旧 Activity 缺少 Build 111/112 新增键时按缺省值解码。
        // 非可选属性声明默认值不会自动成为 Codable 默认值，必须显式兜底。
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            workoutName = try container.decodeIfPresent(String.self, forKey: .workoutName) ?? ""
            completedSets = try container.decodeIfPresent(Int.self, forKey: .completedSets) ?? 0
            totalSets = try container.decodeIfPresent(Int.self, forKey: .totalSets) ?? 0
            remainingSeconds = try container.decodeIfPresent(Int.self, forKey: .remainingSeconds) ?? 0
            restSeconds = try container.decodeIfPresent(Int.self, forKey: .restSeconds) ?? 0
            restEndsAt = try container.decodeIfPresent(Date.self, forKey: .restEndsAt)
            currentExerciseName = try container.decodeIfPresent(String.self, forKey: .currentExerciseName)
            currentSetNumber = try container.decodeIfPresent(Int.self, forKey: .currentSetNumber)
            isPaused = try container.decodeIfPresent(Bool.self, forKey: .isPaused) ?? false
            pausedElapsedSeconds = try container.decodeIfPresent(Int.self, forKey: .pausedElapsedSeconds)
            restPausedRemaining = try container.decodeIfPresent(Int.self, forKey: .restPausedRemaining)
            elapsedSeconds = try container.decodeIfPresent(Int.self, forKey: .elapsedSeconds)
            updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt)
            isRunningMode = try container.decodeIfPresent(Bool.self, forKey: .isRunningMode)
            runDistanceKM = try container.decodeIfPresent(Double.self, forKey: .runDistanceKM)
            runPaceLabel = try container.decodeIfPresent(String.self, forKey: .runPaceLabel)
            runHeartRate = try container.decodeIfPresent(Int.self, forKey: .runHeartRate)
            runAutoPaused = try container.decodeIfPresent(Bool.self, forKey: .runAutoPaused)
            currentSetKey = try container.decodeIfPresent(String.self, forKey: .currentSetKey)
            currentTargetText = try container.decodeIfPresent(String.self, forKey: .currentTargetText)
            mode = try container.decodeIfPresent(String.self, forKey: .mode)
            restStartedAt = try container.decodeIfPresent(Date.self, forKey: .restStartedAt)
            cardioMachine = try container.decodeIfPresent(String.self, forKey: .cardioMachine)
            cardioCalories = try container.decodeIfPresent(Int.self, forKey: .cardioCalories)
            cardioHeartRate = try container.decodeIfPresent(Int.self, forKey: .cardioHeartRate)
            cardioDistanceKM = try container.decodeIfPresent(Double.self, forKey: .cardioDistanceKM)
            nextRestSeconds = try container.decodeIfPresent(Int.self, forKey: .nextRestSeconds)
        }

        /// 正在休息（倒计时还没到）。
        func isResting(at now: Date = Date()) -> Bool {
            guard !isPaused, let end = restEndsAt else { return false }
            return end > now
        }

        /// FIX-005: the system timer counts up from this artificial start, so
        /// elapsed time keeps moving while the App is suspended. Nil for legacy
        /// states that only carry a snapshot.
        var elapsedClockStart: Date? {
            guard !isPaused, let elapsed = elapsedSeconds, let updated = updatedAt else { return nil }
            return updated.addingTimeInterval(-Double(max(0, elapsed)))
        }
    }

    var workoutName: String
    var startedAt: Date
    var accountID: Int? = nil
    var dateKey: String? = nil
}

@available(iOS 16.1, *)
extension TrainingActivityAttributes: ActivityAttributes {}

// MARK: - 锁屏 / 灵动岛 “完成本组”

/// 待处理的组完成请求。Live Activity Intent 在 App 进程里执行：立即乐观更新 Activity（含进入组间休息），
/// 同时写入共享队列并发送 NotificationCenter 通知，由 ClubAIShellView 立即落盘真实记录与休息提醒；
/// 若 App 处于冷启动尚未挂载视图，回到前台时也会由 TrainingIntentQueue.drainEntries() 补处理。
enum TrainingIntentQueue {
    static let suiteName = "group.com.bojiclub.shared"
    private static let pendingKey = "training.liveActivity.pendingSetCompletions"
    private static let pendingTimesKey = "training.liveActivity.pendingSetCompletionTimes"
    static let notification = Notification.Name("bojiLiveActivitySetCompleted")

    /// 组标识格式：`exerciseID|setID`（UUID 字符串）。
    static func setKey(exerciseID: UUID, setID: UUID) -> String {
        "\(exerciseID.uuidString)|\(setID.uuidString)"
    }

    static func enqueueCompletion(_ setKey: String, at date: Date = Date()) {
        guard let defaults = UserDefaults(suiteName: suiteName) else { return }
        var pending = defaults.stringArray(forKey: pendingKey) ?? []
        if !pending.contains(setKey) { pending.append(setKey) }
        defaults.set(pending, forKey: pendingKey)
        var times = defaults.dictionary(forKey: pendingTimesKey) as? [String: Double] ?? [:]
        if times[setKey] == nil {
            times[setKey] = date.timeIntervalSince1970
            defaults.set(times, forKey: pendingTimesKey)
        }
    }

    static func drain() -> [String] {
        drainEntries().map(\.setKey)
    }

    static func drainEntries() -> [(setKey: String, completedAt: Date)] {
        guard let defaults = UserDefaults(suiteName: suiteName) else { return [] }
        let pending = defaults.stringArray(forKey: pendingKey) ?? []
        let times = defaults.dictionary(forKey: pendingTimesKey) as? [String: Double] ?? [:]
        defaults.removeObject(forKey: pendingKey)
        defaults.removeObject(forKey: pendingTimesKey)
        let now = Date()
        return pending.map { key in
            let completedAt = times[key].map(Date.init(timeIntervalSince1970:)) ?? now
            return (setKey: key, completedAt: completedAt)
        }
    }
}

/// 在锁屏或灵动岛直接标注当前组完成（对齐 HEVY 的做法）。
/// 立即乐观更新 Activity（含切入组间休息倒计时）并通知主 App 进程落盘记录、启动真实休息计时与提醒。
@available(iOS 17.0, *)
struct CompleteCurrentSetIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "完成本组"
    static var description = IntentDescription("记录当前训练组已完成")

    @Parameter(title: "组标识")
    var setKey: String

    init() { setKey = "" }
    init(setKey: String) { self.setKey = setKey }

    func perform() async throws -> some IntentResult {
        let now = Date()
        TrainingIntentQueue.enqueueCompletion(setKey, at: now)
        for activity in Activity<TrainingActivityAttributes>.activities {
            var state = activity.content.state
            guard state.currentSetKey == setKey else { continue }
            let nextCompleted = min(state.totalSets, state.completedSets + 1)
            state.completedSets = nextCompleted
            state.currentSetKey = nil
            state.currentTargetText = "已记下"
            let restSec = state.nextRestSeconds ?? 0
            if nextCompleted < state.totalSets, restSec > 0, !state.isPaused {
                let restEnd = now.addingTimeInterval(TimeInterval(restSec))
                state.restStartedAt = now
                state.restEndsAt = restEnd
                state.restSeconds = restSec
                state.restPausedRemaining = nil
                await activity.update(ActivityContent(state: state, staleDate: restEnd))
            } else {
                await activity.update(ActivityContent(state: state, staleDate: nil))
            }
        }
        await MainActor.run { NotificationCenter.default.post(name: TrainingIntentQueue.notification, object: nil) }
        return .result()
    }
}

/// BUILD185 #12：锁屏 / 灵动岛上的「+30 秒」「跳过」。和「完成本组」一样：先乐观更新 Activity，
/// 再把命令写进共享队列并通知 App（Live Activity Intent 在 App 进程里执行），App 负责改真正的休息倒计时和提醒。
enum TrainingRestCommandQueue {
    static let suiteName = "group.com.bojiclub.shared"
    private static let pendingKey = "training.liveActivity.pendingRestCommands"
    static let notification = Notification.Name("bojiLiveActivityRestCommand")

    /// 命令：`extend:30` 或 `skip`。
    static func enqueue(_ command: String) {
        guard let defaults = UserDefaults(suiteName: suiteName) else { return }
        var pending = defaults.stringArray(forKey: pendingKey) ?? []
        pending.append(command)
        defaults.set(pending, forKey: pendingKey)
    }

    static func drain() -> [String] {
        guard let defaults = UserDefaults(suiteName: suiteName) else { return [] }
        let pending = defaults.stringArray(forKey: pendingKey) ?? []
        defaults.removeObject(forKey: pendingKey)
        return pending
    }
}

@available(iOS 17.0, *)
struct ExtendRestIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "休息加 30 秒"
    static var description = IntentDescription("组间休息延长 30 秒")

    func perform() async throws -> some IntentResult {
        TrainingRestCommandQueue.enqueue("extend:30")
        for activity in Activity<TrainingActivityAttributes>.activities {
            var state = activity.content.state
            guard let end = state.restEndsAt, end > Date() else { continue }
            let newEnd = end.addingTimeInterval(30)
            state.restEndsAt = newEnd
            state.restSeconds = max(0, Int(newEnd.timeIntervalSinceNow))
            await activity.update(ActivityContent(state: state, staleDate: newEnd))
        }
        await MainActor.run { NotificationCenter.default.post(name: TrainingRestCommandQueue.notification, object: nil) }
        return .result()
    }
}

@available(iOS 17.0, *)
struct SkipRestIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "跳过休息"
    static var description = IntentDescription("结束这一段组间休息")

    func perform() async throws -> some IntentResult {
        TrainingRestCommandQueue.enqueue("skip")
        for activity in Activity<TrainingActivityAttributes>.activities {
            var state = activity.content.state
            guard state.restEndsAt != nil else { continue }
            state.restEndsAt = nil
            state.restStartedAt = nil
            state.restSeconds = 0
            await activity.update(ActivityContent(state: state, staleDate: nil))
        }
        await MainActor.run { NotificationCenter.default.post(name: TrainingRestCommandQueue.notification, object: nil) }
        return .result()
    }
}

#endif

// MARK: - BUILD170：今日简报（App 写入，小组件读取）

struct BojiReportBrief: Codable, Equatable {
    /// 日报日期 yyyy-MM-dd；空字符串表示还没有日报。
    var date: String
    var headline: String
    var dailyHour: Int
    var updatedAt: Date
}

enum BojiReportBriefStore {
    static let suiteName = "group.com.bojiclub.shared"
    static let key = "boji.report.brief.v1"
    static let widgetKind = "BojiClubDailyBrief"

    static func save(_ brief: BojiReportBrief) {
        guard let defaults = UserDefaults(suiteName: suiteName) else { return }
        let old = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(BojiReportBrief.self, from: $0) }
        var value = brief
        if let old, old.date == brief.date, old.headline == brief.headline, old.dailyHour == brief.dailyHour { value.updatedAt = old.updatedAt }
        guard value != old, let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: key)
        // BUILD185 #11：日报组件并进了「今天」中号，日报写好时刷新它。
        WidgetCenter.shared.reloadTimelines(ofKind: widgetKind)
        WidgetCenter.shared.reloadTimelines(ofKind: "BojiClubTodayTraining")
    }

    static func load() -> BojiReportBrief? {
        UserDefaults(suiteName: suiteName)?.data(forKey: key).flatMap { try? JSONDecoder().decode(BojiReportBrief.self, from: $0) }
    }
}

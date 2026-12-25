import SwiftUI
import PhotosUI
import WidgetKit
import CoreMotion

// MARK: - Theme

enum BojiThemeKind: String, CaseIterable, Codable, Identifiable {
    case minimalLab

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .minimalLab: return "极简黑白"
        }
    }

    var badgeSymbol: String {
        switch self {
        case .minimalLab: return "circle.grid.cross"
        }
    }
}

struct BojiThemePalette: Equatable {
    var kind: BojiThemeKind
    var accent: Color
    var secondary: Color
    var nutrition: Color
    var onAccent: Color
    var stageTop: Color
    var stageBottom: Color
    var badgeSymbol: String
}

enum BojiThemeStorage {
    static let suiteName = "group.com.bojiclub.shared"
    static let kindKey = "boji.theme.kind.v1"
    static let festivalKey = "boji.theme.festival.auto.v1"
    static let birthdayKey = "boji.profile.birthday.v1"
}

enum BojiThemeCatalog {
    static func palette(_ kind: BojiThemeKind) -> BojiThemePalette {
        let nutrition = Color(red: 0.12, green: 0.55, blue: 0.32)
        switch kind {
        case .minimalLab:
            return BojiThemePalette(
                kind: kind,
                accent: BojiColor.textPrimary,
                secondary: nutrition,
                nutrition: nutrition,
                onAccent: .white,
                stageTop: Color.primary.opacity(0.05),
                stageBottom: Color.clear,
                badgeSymbol: kind.badgeSymbol
            )
        }
    }
}

private struct BojiThemePaletteKey: EnvironmentKey {
    static let defaultValue = BojiThemeCatalog.palette(.minimalLab)
}

extension EnvironmentValues {
    var bojiTheme: BojiThemePalette {
        get { self[BojiThemePaletteKey.self] }
        set { self[BojiThemePaletteKey.self] = newValue }
    }
}

@MainActor
final class BojiThemeManager: ObservableObject {
    static let shared = BojiThemeManager()

    @Published private(set) var kind: BojiThemeKind
    @Published var festivalAutoDress: Bool {
        didSet { defaults.set(festivalAutoDress, forKey: BojiThemeStorage.festivalKey) }
    }
    #if DEBUG
    @Published var debugFestival: BojiFestivalKind?
    #endif

    let defaults: UserDefaults
    private let reloadWidgets: Bool
    var palette: BojiThemePalette { BojiThemeCatalog.palette(kind) }

    init(defaults: UserDefaults? = nil, reloadWidgets: Bool = true) {
        let resolved = defaults ?? UserDefaults(suiteName: BojiThemeStorage.suiteName) ?? .standard
        self.defaults = resolved
        self.reloadWidgets = reloadWidgets && defaults == nil
        let storedRaw = resolved.string(forKey: BojiThemeStorage.kindKey)
        self.kind = .minimalLab
        if let storedRaw, storedRaw != BojiThemeKind.minimalLab.rawValue {
            resolved.set(BojiThemeKind.minimalLab.rawValue, forKey: BojiThemeStorage.kindKey)
            if self.reloadWidgets {
                WidgetCenter.shared.reloadAllTimelines()
            }
        }
        if resolved.object(forKey: BojiThemeStorage.festivalKey) == nil {
            self.festivalAutoDress = true
        } else {
            self.festivalAutoDress = resolved.bool(forKey: BojiThemeStorage.festivalKey)
        }
    }

    func setKind(_ kind: BojiThemeKind) {
        self.kind = kind
        defaults.set(kind.rawValue, forKey: BojiThemeStorage.kindKey)
        guard reloadWidgets else { return }
        WidgetCenter.shared.reloadAllTimelines()
    }

    func birthdayDate() -> Date? {
        guard let text = defaults.string(forKey: BojiThemeStorage.birthdayKey), !text.isEmpty else { return nil }
        return ClubDates.date(fromKey: String(text.prefix(10)))
    }

    func setBirthday(_ date: Date?) {
        if let date {
            defaults.set(ClubDates.key(date), forKey: BojiThemeStorage.birthdayKey)
        } else {
            defaults.removeObject(forKey: BojiThemeStorage.birthdayKey)
        }
        objectWillChange.send()
    }

    func festival(on date: Date = Date()) -> BojiFestivalKind? {
        #if DEBUG
        if let debugFestival { return debugFestival }
        #endif
        guard festivalAutoDress else { return nil }
        return BojiFestivalCalendar.match(date, birthday: birthdayDate())
    }
}

// MARK: - Festivals and companion days

enum BojiFestivalKind: String, CaseIterable, Identifiable {
    case spring
    case lantern
    case dragonBoat
    case fitnessDay
    case midAutumn
    case nationalDay
    case winterSolstice
    case newYear
    case birthday

    var id: String { rawValue }

    var greeting: String {
        switch self {
        case .spring: return "春节快乐，今天练得轻快一点也很好"
        case .lantern: return "元宵快乐，灯亮着，人也在"
        case .dragonBoat: return "端午安康，练完记得补水"
        case .fitnessDay: return "全民健身日，今天动一动就很棒"
        case .midAutumn: return "中秋快乐，月亮升起前也可以完成一组"
        case .nationalDay: return "假期也把身体照顾好"
        case .winterSolstice: return "冬至到了，热身做久一点"
        case .newYear: return "新的一年，从今天这一练开始"
        case .birthday: return "生日快乐，今天的训练算一份礼物"
        }
    }

    var wash: Color {
        switch self {
        case .spring, .lantern, .nationalDay: return Color(red: 0.86, green: 0.28, blue: 0.24).opacity(0.22)
        case .dragonBoat: return Color(red: 0.20, green: 0.62, blue: 0.42).opacity(0.22)
        case .fitnessDay: return Color(red: 0.95, green: 0.55, blue: 0.15).opacity(0.24)
        case .midAutumn, .winterSolstice: return Color(red: 0.92, green: 0.72, blue: 0.38).opacity(0.24)
        case .newYear: return Color(red: 0.98, green: 0.86, blue: 0.45).opacity(0.22)
        case .birthday: return Color(red: 0.96, green: 0.45, blue: 0.62).opacity(0.22)
        }
    }
}

struct BojiLunarStamp: Equatable {
    var month: Int
    var day: Int
    var isLeapMonth: Bool
}

enum BojiFestivalCalendar {
    static func lunarStamp(for date: Date, timeZone: TimeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current) -> BojiLunarStamp {
        var calendar = Calendar(identifier: .chinese)
        calendar.timeZone = timeZone
        // `.isLeapMonth` 这个日历分量要 iOS 17；部署目标是 16，旧系统用农历月名里的「闰」字判断。
        if #available(iOS 17, watchOS 10, *) {
            let parts = calendar.dateComponents([.month, .day, .isLeapMonth], from: date)
            return BojiLunarStamp(month: parts.month ?? 0, day: parts.day ?? 0, isLeapMonth: parts.isLeapMonth == true)
        }
        let parts = calendar.dateComponents([.month, .day], from: date)
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = timeZone
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "MMMM"
        let leap = parts.isLeapMonth == true || formatter.string(from: date).hasPrefix("闰")
        return BojiLunarStamp(month: parts.month ?? 0, day: parts.day ?? 0, isLeapMonth: leap)
    }

    /// Lunar windows win over the civil calendar. Leap months never count as the festival month.
    static func kind(lunarMonth: Int, lunarDay: Int, isLeapMonth: Bool, gregorianMonth: Int, gregorianDay: Int, isBirthday: Bool) -> BojiFestivalKind? {
        if !isLeapMonth {
            if lunarMonth == 12, lunarDay >= 29 { return .spring }
            if lunarMonth == 1, (1...3).contains(lunarDay) { return .spring }
            if lunarMonth == 1, lunarDay == 15 { return .lantern }
            if lunarMonth == 5, lunarDay == 5 { return .dragonBoat }
            if lunarMonth == 8, lunarDay == 15 { return .midAutumn }
        }
        if gregorianMonth == 8, gregorianDay == 8 { return .fitnessDay }
        if gregorianMonth == 10, (1...3).contains(gregorianDay) { return .nationalDay }
        if gregorianMonth == 12, (21...22).contains(gregorianDay) { return .winterSolstice }
        if gregorianMonth == 1, gregorianDay == 1 { return .newYear }
        if isBirthday { return .birthday }
        return nil
    }

    static func match(_ date: Date, birthday: Date? = nil, timeZone: TimeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current) -> BojiFestivalKind? {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = timeZone
        let month = gregorian.component(.month, from: date)
        let day = gregorian.component(.day, from: date)
        let lunar = lunarStamp(for: date, timeZone: timeZone)
        let birthdayHit = birthday.map {
            gregorian.component(.month, from: $0) == month && gregorian.component(.day, from: $0) == day
        } ?? false
        return kind(
            lunarMonth: lunar.month,
            lunarDay: lunar.day,
            isLeapMonth: lunar.isLeapMonth,
            gregorianMonth: month,
            gregorianDay: day,
            isBirthday: birthdayHit
        )
    }

    static func firstDate(inYear year: Int, timeZone: TimeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current, where matches: (BojiLunarStamp) -> Bool) -> Date? {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = timeZone
        guard let start = gregorian.date(from: DateComponents(timeZone: timeZone, year: year, month: 1, day: 1, hour: 12)) else { return nil }
        for offset in 0..<380 {
            guard let date = gregorian.date(byAdding: .day, value: offset, to: start) else { continue }
            if matches(lunarStamp(for: date, timeZone: timeZone)) { return date }
        }
        return nil
    }
}

enum BojiCompanionMilestone {
    static let tiers = [1, 7, 30, 100, 365]

    static func unlockedTier(days: Int) -> Int {
        tiers.last(where: { days >= $0 }) ?? 0
    }

    static func inclusiveDays(from start: Date, to now: Date, calendar: Calendar = .current) -> Int {
        let begin = calendar.startOfDay(for: start)
        let end = calendar.startOfDay(for: now)
        guard end >= begin else { return 0 }
        return (calendar.dateComponents([.day], from: begin, to: end).day ?? 0) + 1
    }

    private static let isoFormatter = ISO8601DateFormatter()

    static func startDate(dayKeys: [String], accountCreated: String?) -> Date? {
        var dates = dayKeys.compactMap { ClubDates.date(fromKey: $0) }
        if let accountCreated {
            if let parsed = ClubDates.date(fromKey: String(accountCreated.prefix(10))) {
                dates.append(parsed)
            }
            if let parsed = isoFormatter.date(from: accountCreated) {
                dates.append(parsed)
            }
        }
        return dates.min()
    }

    static func memorialTitle(days: Int) -> String {
        switch unlockedTier(days: days) {
        case 365...: return "一起走过一整年"
        case 100...: return "满 100 天了"
        case 30...: return "满 30 天了"
        case 7...: return "满 7 天了"
        case 1...: return "从这一天开始"
        default: return "还没开始计算"
        }
    }

    static func memorialDetail(days: Int, workouts: Int) -> String {
        let tier = unlockedTier(days: days)
        let base = "你已经在薄肌俱乐部 \(days) 天，留下 \(workouts) 次训练。"
        switch tier {
        case 365...: return base + "一周年坚持，值得被记住。"
        case 100...: return base + "一百天的坚持，值得被看见。"
        case 30...: return base + "一个月的陪伴，节奏已经慢慢变成你的。"
        case 7...: return base + "第一周结束，后面会更顺。"
        default: return base + "今天记下的一组，也算数。"
        }
    }
}

// MARK: - Home and observation copy

struct BojiHomeSceneCopy: Equatable {
    enum Phase: String, Equatable { case before, training, finished }
    var phase: Phase
    var headline: String
    var subline: String
    var legend: String
    var centerText: String
    var outerProgress: Double
    var nutritionProgress: Double

    static func make(
        exercises: [Exercise],
        activeWorkout: Bool,
        confirmed: Bool,
        calories: Double,
        protein: Double,
        calorieTarget: Double,
        proteinTarget: Double,
        sessionMinutes: Int,
        target: NutritionTarget? = nil,
        ledger: BojiEnergyLedger? = nil
    ) -> BojiHomeSceneCopy {
        let total = exercises.reduce(0) { $0 + $1.sets.count }
        let done = exercises.flatMap(\.sets).filter(\.validCompletion).count
        let outer = total > 0 ? Double(done) / Double(total) : 0
        let effectiveCalTarget = ledger?.budget ?? calorieTarget
        let nutrition = effectiveCalTarget > 0 ? min(1, calories / effectiveCalTarget) : 0
        let phase: Phase
        if confirmed && !activeWorkout {
            phase = .finished
        } else if activeWorkout || done > 0 {
            phase = .training
        } else {
            phase = .before
        }
        let remainCal = max(0, Int((effectiveCalTarget - calories).rounded()))
        let remainPro = max(0, Int((proteinTarget - protein).rounded()))
        let eatPercent = Int((nutrition * 100).rounded())
        let legend = "练 \(done)/\(total)  吃 \(eatPercent)%"
        let center = total > 0 && outer >= 0.999 ? "✓" : "\(Int((outer * 100).rounded()))%"
        // 统一使用动态热量账本（SSOT）产出极简副标，保证首页、饮食页、热量详情页数字 100% 一致。
        let nutritionLine: String = {
            if let ledger {
                return ledger.shortStageLine(protein: protein, proteinTarget: proteinTarget)
            }
            let proTail = remainPro > 0 ? "蛋白差 \(remainPro)g" : "蛋白已达标"
            return remainCal > 0 ? "还可吃 \(remainCal) kcal  \(proTail)" : "热量已达标  \(proTail)"
        }()
        let finishedNutrition: String = {
            if let ledger {
                return ledger.shortStageLine(protein: protein, proteinTarget: proteinTarget)
            }
            let proteinOK = proteinTarget <= 0 || protein + 0.5 >= proteinTarget
            let calorieOK = effectiveCalTarget <= 0 || calories <= effectiveCalTarget * 1.05
            if proteinOK && calorieOK { return "热量与蛋白均已达标" }
            if !proteinOK && !calorieOK { return "热量偏高  蛋白差 \(remainPro)g" }
            if !proteinOK { return "蛋白差 \(remainPro)g" }
            return "热量偏高  蛋白已达标"
        }()
        switch phase {
        case .before:
            if exercises.isEmpty {
                return BojiHomeSceneCopy(phase: phase, headline: "今天待安排", subline: "先选择训练包，或加一段有氧", legend: legend, centerText: center, outerProgress: outer, nutritionProgress: nutrition)
            }
            let muscles = uniqueMuscles(exercises)
            let focus = muscles.count == 1 ? muscles[0] : (muscles.prefix(2).joined(separator: "、"))
            // BUILD180 #10：有氧不按「组」描述。纯力量保持原文案。
            let plannedCardio = exercises.filter(\.isCardioExercise)
            let plannedStrength = exercises.filter { !$0.isCardioExercise }
            let beforeHeadline: String
            if plannedCardio.isEmpty {
                beforeHeadline = "今天练\(focus)  \(exercises.count) 个动作 \(total) 组"
            } else if plannedStrength.isEmpty {
                beforeHeadline = "今天有氧  " + plannedCardio.prefix(2).map(\.displayName).joined(separator: "、")
            } else {
                let strengthSets = plannedStrength.reduce(0) { $0 + $1.sets.count }
                beforeHeadline = "今天练\(focus)  \(plannedStrength.count) 个动作 \(strengthSets) 组 + 有氧"
            }
            return BojiHomeSceneCopy(
                phase: phase,
                headline: beforeHeadline,
                subline: nutritionLine,
                legend: legend,
                centerText: center,
                outerProgress: outer,
                nutritionProgress: nutrition
            )
        case .training:
            let pending = exercises.first(where: { $0.sets.contains(where: { !$0.validCompletion }) })
                ?? exercises.first
            let name = pending?.displayName ?? "当前动作"
            let isRunning = pending?.isRunningExercise == true
            let trainingSubline: String = name
            let liveCardio = exercises.filter(\.isCardioExercise)
            let trainingHeadline: String
            if liveCardio.isEmpty {
                trainingHeadline = isRunning ? "跑步中  已完成 \(done)/\(total) 组" : "训练中  已完成 \(done)/\(total) 组"
            } else {
                let liveStrength = exercises.filter { !$0.isCardioExercise }
                let strengthDone = liveStrength.flatMap(\.sets).filter(\.validCompletion).count
                let strengthTotal = liveStrength.reduce(0) { $0 + $1.sets.count }
                let cardioDone = liveCardio.filter { $0.sets.contains(where: \.validCompletion) }.count
                var bits: [String] = []
                if strengthTotal > 0 { bits.append("已完成 \(strengthDone)/\(strengthTotal) 组") }
                bits.append("有氧 \(cardioDone)/\(liveCardio.count) 段")
                let lead = isRunning ? "跑步中  " : (pending?.isCardioExercise == true ? "有氧中  " : "训练中  ")
                trainingHeadline = lead + bits.joined(separator: "  ")
            }
            return BojiHomeSceneCopy(
                phase: phase,
                headline: trainingHeadline,
                subline: trainingSubline,
                legend: legend,
                centerText: center,
                outerProgress: outer,
                nutritionProgress: nutrition
            )
        case .finished:
            let volume = exercises.reduce(0.0) { $0 + $1.totalVolume }
            let cardioOnly = !exercises.isEmpty && exercises.allSatisfy(\.isCardioExercise) && volume < 1
            let headline: String
            if cardioOnly {
                let seconds = exercises.flatMap(\.sets).filter(\.validCompletion).reduce(0) { $0 + ($1.durationSeconds ?? 0) }
                let km = exercises.flatMap(\.sets).filter(\.validCompletion).reduce(0.0) { $0 + ($1.distanceKM ?? 0) }
                let minutes = max(1, seconds / 60)
                if km > 0 {
                    headline = "今日已完训  \(minutes) 分钟 \(km.formatted(.number.precision(.fractionLength(1)))) km"
                } else {
                    headline = "今日已完训  \(minutes) 分钟"
                }
            } else if B180SessionDescriptor.kind(exercises: exercises) == .mixed {
                headline = "今日已完训  " + B180SessionDescriptor.compactSummary(exercises: exercises)
            } else {
                headline = "今日已完训  \(exercises.count) 个动作 \(done) 组"
            }
            return BojiHomeSceneCopy(phase: phase, headline: headline, subline: finishedNutrition, legend: legend, centerText: center, outerProgress: outer, nutritionProgress: nutrition)
        }
    }

    private static func uniqueMuscles(_ exercises: [Exercise]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for muscle in exercises.map(\.muscle) where !muscle.isEmpty && seen.insert(muscle).inserted {
            result.append(muscle)
        }
        return result.isEmpty ? ["今天的安排"] : result
    }
}

enum BojiObservationCopy {
    static func weekdayName(_ weekday: Int) -> String {
        let names = ["", "周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        guard weekday >= 1, weekday < names.count else { return "周一" }
        return names[weekday]
    }

    static func dailySummaryLine(enabled: Bool, hour: Int) -> String {
        let safeHour = min(23, max(0, hour))
        if enabled { return "\((6...10).contains(safeHour) ? "次日" : "当天") \(safeHour):00 自动生成总结" }
        return "手动总结，随时回顾训练与饮食"
    }

    static func weeklySummaryLine(enabled: Bool, hour: Int, weekday: Int) -> String {
        let safeHour = min(23, max(0, hour))
        let day = weekdayName(weekday)
        if enabled { return "每\(day) \(safeHour):00 生成周报" }
        return "周报可以随时自己打开"
    }

    static func statusCapsule(dailyEnabled: Bool, dailyHour: Int, dimensionCount: Int) -> String {
        if dailyEnabled { return "自动总结已开启（每天 \(min(23, max(0, dailyHour))):00）" }
        return "已同步 \(dimensionCount) 项健康与训练维度"
    }

    static func reportLine(dailyEnabled: Bool, dailyHour: Int, reportReady: Bool) -> String {
        if reportReady { return "今日总结已生成" }
        return dailySummaryLine(enabled: dailyEnabled, hour: dailyHour)
    }

    static func hubSubtitle(dailyEnabled: Bool, dailyHour: Int, weeklyEnabled: Bool, weeklyHour: Int, weekday: Int) -> String {
        let daily = dailySummaryLine(enabled: dailyEnabled, hour: dailyHour)
        let weekly = weeklySummaryLine(enabled: weeklyEnabled, hour: weeklyHour, weekday: weekday)
        return "\(daily)。\(weekly)。"
    }
}

struct BojiWeeklyBento: Equatable {
    var trainingDays: Int
    var totalSets: Int
    var warmupSets: Int
    var failureSets: Int
    var dropSets: Int
    var weightDeltaKG: Double?
    var dietHitRate: Double

    static func metrics(dayKeys: [String], days: [String: DayLog], calorieTarget: Double) -> BojiWeeklyBento {
        var trainingDays = 0
        var totalSets = 0
        var warmupSets = 0
        var failureSets = 0
        var dropSets = 0
        var weights: [(String, Double)] = []
        var recorded = 0
        var hits = 0
        for key in dayKeys.sorted() {
            guard let log = days[key] else { continue }
            let sets = log.hasConfirmedTraining ? log.confirmedCompletedSets : log.trainingLog.completedSets
            if sets > 0 {
                trainingDays += 1
                totalSets += sets
                let logged: [TrainingSet] = log.hasConfirmedTraining
                    ? log.confirmedTraining.exercises.flatMap(\.sets)
                    : log.trainingLog.exercises.flatMap(\.sets)
                for set in logged where set.validCompletion {
                    switch set.setKind ?? .working {
                    case .warmup: warmupSets += 1
                    case .failure: failureSets += 1
                    case .dropSet: dropSets += 1
                    case .working: break
                    }
                }
            }
            if let kg = log.weighIn?.measuredKilograms ?? log.bodyWeight?.kilograms, kg > 0 {
                weights.append((key, kg))
            }
            if !log.knownMeals.isEmpty {
                recorded += 1
                if calorieTarget > 0 {
                    let ratio = log.calories / calorieTarget
                    if (0.8...1.2).contains(ratio) { hits += 1 }
                }
            }
        }
        let delta: Double?
        if let first = weights.min(by: { $0.0 < $1.0 })?.1, let last = weights.max(by: { $0.0 < $1.0 })?.1, weights.count >= 2 {
            delta = ((last - first) * 10).rounded() / 10
        } else {
            delta = nil
        }
        let rate = recorded > 0 ? Double(hits) / Double(recorded) : 0
        return BojiWeeklyBento(
            trainingDays: trainingDays, totalSets: totalSets,
            warmupSets: warmupSets, failureSets: failureSets, dropSets: dropSets,
            weightDeltaKG: delta, dietHitRate: rate
        )
    }
}

// MARK: - Cardio timing

struct BojiCardioClock: Codable, Equatable {
    var accumulated: TimeInterval = 0
    var runningSince: Date? = nil
    var isRunning: Bool = false

    func elapsed(at now: Date) -> TimeInterval {
        var total = max(0, accumulated)
        if isRunning, let runningSince {
            total += max(0, now.timeIntervalSince(runningSince))
        }
        return total
    }

    mutating func start(at now: Date) {
        guard !isRunning else { return }
        isRunning = true
        runningSince = now
    }

    mutating func pause(at now: Date) {
        accumulated = elapsed(at: now)
        isRunning = false
        runningSince = nil
    }
}

enum BojiCardioMath {
    static func storageKey(date: Date, exerciseID: UUID) -> String {
        "boji.cardio.clock.\(ClubDates.key(date)).\(exerciseID.uuidString)"
    }

    static func clockLabel(seconds: Int) -> String {
        let safe = max(0, seconds)
        return String(format: "%02d:%02d:%02d", safe / 3600, (safe % 3600) / 60, safe % 60)
    }

    static func paceSecondsPerKM(durationSeconds: Int, distanceKM: Double) -> Double? {
        guard durationSeconds > 0, distanceKM > 0.01 else { return nil }
        return Double(durationSeconds) / distanceKM
    }

    static func paceLabel(durationSeconds: Int, distanceKM: Double) -> String {
        guard let seconds = paceSecondsPerKM(durationSeconds: durationSeconds, distanceKM: distanceKM) else { return "—" }
        let rounded = Int(seconds.rounded())
        return String(format: "%d'%02d\"", rounded / 60, rounded % 60)
    }

    static func matchingWorkout(_ workouts: [DeviceWorkout], exerciseName: String) -> DeviceWorkout? {
        let name = exerciseName
        let tokens: [String]
        if name.contains("爬坡") {
            tokens = ["walking", "running", "爬坡", "步行", "跑"]
        } else if name.contains("楼梯") || name.contains("爬楼") || name.contains("登山机") || (name.contains("登山") && !name.contains("跑")) {
            tokens = ["stairs", "爬", "楼"]
        } else if name.contains("椭圆") {
            tokens = ["elliptical", "椭圆"]
        } else if name.contains("骑") || name.contains("单车") {
            tokens = ["cycling", "骑"]
        } else if name.contains("划船") {
            tokens = ["rowing", "划船"]
        } else if name.contains("滑雪") || name.lowercased().contains("ski") {
            tokens = ["skiing", "滑雪", "mixedCardio", "有氧"]
        } else if name.contains("跳绳") {
            tokens = ["jumpRope", "跳绳"]
        } else if name.contains("泳") {
            tokens = ["swimming", "泳"]
        } else if name.contains("操") || name.contains("舞") {
            tokens = ["dance", "操", "舞", "mixedCardio"]
        } else if name.contains("步行") || name.contains("快走") || name.contains("健走") || name.contains("徒步") {
            tokens = ["walking", "hiking", "步行", "快走", "徒步"]
        } else if name.contains("跑步") || name.contains("跑台") || name.contains("慢跑") || name.contains("室内跑") || name.contains("户外跑") {
            tokens = ["running", "跑"]
        } else {
            tokens = ["mixedCardio", "interval", "skiing", "rowing", "elliptical", "cycling", "walking", "running", "swimming", "stairs", "jumpRope", "dance", "有氧", "间歇"]
        }
        return workouts.first { workout in
            tokens.contains { token in
                (workout.comparableKind ?? "").localizedCaseInsensitiveContains(token) || workout.name.localizedCaseInsensitiveContains(token)
            }
        }
    }
}

// MARK: - Plan packs

enum BojiPlanPackMode: String, Equatable {
    case append
    case replace
}

struct BojiPlanPackBlueprint: Equatable, Identifiable {
    var stableID: UUID
    var name: String
    var muscleTag: String
    var systemPreset: Bool
    var movements: [ManualPlanMovement]
    var id: UUID { stableID }
}

enum BojiPlanPackEngine {
    /// #5：训练包「主要练哪儿」多选。存储格式为「胸·肩·手臂」，兼容旧的单值与 、/,/空格 分隔。
    static func muscleParts(_ tag: String?) -> [String] {
        let raw = (tag ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return [] }
        let seps = CharacterSet(charactersIn: "·・、,，/ ")
        return raw.components(separatedBy: seps).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
    /// 筛选：「臀腿」筛选项同时命中只标了「臀」或「腿」的训练包；「手臂」命中「臂」「二头」「三头」。
    static func packMatches(_ tag: String?, filter: String) -> Bool {
        let parts = muscleParts(tag)
        let haystack = parts.joined()
        switch filter {
        case "臀腿": return haystack.contains("臀") || haystack.contains("腿")
        case "手臂": return haystack.contains("臂") || haystack.contains("二头") || haystack.contains("三头")
        default: return haystack.contains(filter)
        }
    }

    /// v27：面向国内/亚洲健身房主流与热门练法重构的 8 套官方精选常用训练包。
    /// 100% 使用动作库（ExerciseVisibleCatalog，1337 项）真实存在的动作 ID 与名称，
    /// 覆盖经典胸三头、倒三角背二头、综合练腿、女生蜜桃臀腿、立体肩核心、PPL 推日、健身房新手与居家哑铃。
    static func presets() -> [BojiPlanPackBlueprint] {
        let packs = [
            pack("B0B10000-0000-4000-8000-000000000001", "经典练胸含三头", "胸", [
                move("平板杠铃卧推", "胸", id: "0025", reps: 8, count: 4, rest: 150),
                move("上斜哑铃卧推", "胸", id: "0314", reps: 10, count: 4, rest: 120),
                move("蝴蝶机夹胸", "胸", id: "0596", reps: 12, count: 3, rest: 75),
                move("中位绳索夹胸", "胸", id: "0188", reps: 15, count: 3, rest: 60),
                move("绳索下压（绳把）", "手臂", id: "0200", reps: 12, count: 3, rest: 60),
                move("绳索过顶臂屈伸（绳把）", "手臂", id: "0194", reps: 12, count: 3, rest: 60)
            ]),
            pack("B0B10000-0000-4000-8000-000000000002", "倒三角练背含二头", "背", [
                move("宽握高位下拉", "背", id: "0150", reps: 10, count: 4, rest: 120),
                move("杠铃俯身划船", "背", id: "0027", reps: 10, count: 4, rest: 120),
                move("器械坐姿划船", "背", id: "1350", reps: 12, count: 3, rest: 90),
                move("单臂哑铃划船", "背", id: "0292", reps: 12, count: 3, rest: 90),
                move("反向蝴蝶机", "肩", id: "0602", reps: 15, count: 3, rest: 60),
                move("哑铃锤式弯举", "手臂", id: "0313", reps: 12, count: 3, rest: 60)
            ]),
            pack("B0B10000-0000-4000-8000-000000000003", "综合练腿日", "大腿", [
                move("杠铃深蹲", "大腿", id: "0043", reps: 8, count: 4, rest: 150),
                move("45度腿举", "大腿", id: "0739", reps: 12, count: 4, rest: 120),
                move("坐姿腿屈伸", "大腿", id: "0585", reps: 15, count: 3, rest: 60),
                move("坐姿腿弯举", "大腿", id: "0599", reps: 15, count: 3, rest: 60),
                move("杠铃罗马尼亚硬拉", "臀", id: "0085", reps: 10, count: 3, rest: 120),
                move("45度腿举机提踵", "小腿", id: "0738", reps: 15, count: 3, rest: 60)
            ]),
            pack("B0B10000-0000-4000-8000-000000000004", "健身房新手全身", "全身", [
                move("哑铃高脚杯深蹲", "大腿", id: "1760", reps: 12, count: 3, rest: 90),
                move("器械推胸", "胸", id: "0577", reps: 12, count: 3, rest: 90),
                move("宽握高位下拉", "背", id: "0150", reps: 12, count: 3, rest: 90),
                move("器械坐姿划船", "背", id: "1350", reps: 12, count: 3, rest: 90),
                move("哑铃侧平举", "肩", id: "0334", reps: 15, count: 3, rest: 60),
                move("死虫式", "核心", id: "0276", reps: 10, count: 3, rest: 45)
            ]),
            pack("B0B10000-0000-4000-8000-000000000005", "居家一对哑铃", "全身", [
                move("哑铃高脚杯深蹲", "大腿", id: "1760", reps: 12, count: 4, rest: 75),
                move("上斜俯卧撑", "胸", id: "0493", reps: 12, count: 3, rest: 75),
                move("双臂哑铃俯身划船", "背", id: "0293", reps: 12, count: 3, rest: 75),
                move("哑铃罗马尼亚硬拉", "臀", id: "1459", reps: 12, count: 3, rest: 75),
                move("徒手臀桥", "臀", id: "3013", reps: 15, count: 3, rest: 45),
                move("卷腹", "核心", id: "0274", reps: 15, count: 3, rest: 45)
            ]),
            pack("B0B10000-0000-4000-8000-000000000006", "蜜桃臀腿塑形", "臀", [
                move("杠铃臀桥", "臀", id: "1409", reps: 12, count: 4, rest: 90),
                move("哑铃罗马尼亚硬拉", "臀", id: "1459", reps: 12, count: 4, rest: 90),
                move("哑铃保加利亚分腿蹲", "大腿", id: "0410", reps: 10, count: 3, rest: 90),
                move("坐姿髋外展", "臀", id: "0597", reps: 18, count: 4, rest: 60),
                move("绳索站姿后踢腿", "臀", id: "0228", reps: 15, count: 3, rest: 60),
                move("坐姿腿弯举", "大腿", id: "0599", reps: 15, count: 3, rest: 60)
            ]),
            pack("B0B10000-0000-4000-8000-000000000007", "立体练肩含核心", "肩", [
                move("坐姿哑铃肩推", "肩", id: "0405", reps: 10, count: 4, rest: 120),
                move("哑铃侧平举", "肩", id: "0334", reps: 15, count: 4, rest: 60),
                move("单臂绳索侧平举", "肩", id: "0192", reps: 15, count: 3, rest: 60),
                move("反向蝴蝶机", "肩", id: "0602", reps: 15, count: 4, rest: 60),
                move("悬垂直腿举腿", "核心", id: "0475", reps: 12, count: 3, rest: 60),
                move("卷腹", "核心", id: "0274", reps: 18, count: 3, rest: 45)
            ]),
            pack("B0B10000-0000-4000-8000-000000000008", "推日胸肩三头", "胸", [
                move("平板杠铃卧推", "胸", id: "0025", reps: 8, count: 4, rest: 150),
                move("上斜哑铃卧推", "胸", id: "0314", reps: 10, count: 3, rest: 120),
                move("坐姿哑铃肩推", "肩", id: "0405", reps: 10, count: 3, rest: 120),
                move("哑铃侧平举", "肩", id: "0334", reps: 15, count: 4, rest: 60),
                move("蝴蝶机夹胸", "胸", id: "0596", reps: 15, count: 3, rest: 60),
                move("绳索下压（绳把）", "手臂", id: "0200", reps: 12, count: 3, rest: 60)
            ])
        ]
        #if DEBUG
        // 预设里的每个动作都必须在当前可见动作库里、且名字一致；混进库里没有的动作，开发版启动就报错。
        for pack in packs {
            for movement in pack.movements {
                assert(ExerciseVisibleCatalog.entries.contains { $0.id == movement.libraryID && $0.name == movement.name },
                       "官方训练包「\(pack.name)」里的「\(movement.name)」(\(movement.libraryID ?? "无 ID")) 不在动作库里")
            }
        }
        #endif
        return packs
    }

    /// 旧版官方训练包名字（用于无损升级老用户尚未改动的官方预设；用户自己复制改名的不动）。
    static let legacyPresetTitles: Set<String> = [
        "推日 胸肩三头", "拉日 背与二头", "腿日 股四与臀腿后侧", "新手全身 器械与哑铃", "居家 一对哑铃",
        "胸肩三头推", "背与二头拉", "股四与臀腿后侧", "新手全身"
    ]

    /// 旧版预设（无 libraryID 或仍为旧官方标题）需要原地换成新版国内主流动作；用户改过的不动。
    static func presetNeedsUpgrade(_ template: ManualPlanTemplate) -> Bool {
        guard isPreset(template) else { return false }
        let list = Self.movements(from: template)
        if !list.isEmpty && list.allSatisfy({ $0.libraryID == nil && $0.customID == nil }) { return true }
        return legacyPresetTitles.contains(template.draft.title)
    }

    static func isPack(_ template: ManualPlanTemplate) -> Bool {
        template.draft.planPatternLabel?.hasPrefix("boji-pack") == true
    }

    static func isPreset(_ template: ManualPlanTemplate) -> Bool {
        template.draft.planPatternLabel == "boji-pack-preset"
    }

    static func template(from blueprint: BojiPlanPackBlueprint, createdAt: Date = Date(), start: Date = Date()) -> ManualPlanTemplate {
        var draft = ManualPlanDraft()
        draft.title = String(blueprint.name.prefix(80))
        draft.start = ClubDates.key(start)
        draft.duration = 7
        draft.singleDay = true
        draft.planIntent = blueprint.muscleTag
        draft.planPatternLabel = blueprint.systemPreset ? "boji-pack-preset" : "boji-pack"
        draft.days[0].title = draft.title
        draft.days[0].movements = blueprint.movements
        draft.days[0].placeholder = false
        draft.updatedAt = createdAt
        return ManualPlanTemplate(id: blueprint.stableID, createdAt: createdAt, draft: draft, updatedAt: createdAt, deleted: false)
    }

    static func movements(from template: ManualPlanTemplate) -> [ManualPlanMovement] {
        template.draft.days.first(where: { !$0.movements.isEmpty })?.movements ?? []
    }

    static func planDay(from template: ManualPlanTemplate) -> ManualPlanDay {
        var day = ManualPlanDay()
        day.title = template.draft.title
        day.movements = movements(from: template).map { movement in
            var copy = movement
            copy.id = UUID()
            return copy
        }
        day.placeholder = false
        return day
    }

    static func blueprint(named name: String, muscleTag: String, from exercises: [Exercise], systemPreset: Bool = false, stableID: UUID = UUID()) -> BojiPlanPackBlueprint {
        let movements = exercises.prefix(30).compactMap { exercise -> ManualPlanMovement? in
            guard !exercise.sets.isEmpty else { return nil }
            // v13 #12：仅当全部组均为计时组时按「秒」构造，避免混合组导致 individualSets 与 unit 不匹配被 ManualPlanMovement.valid 丢弃。
            let timed = exercise.sets.allSatisfy { $0.durationSeconds != nil }
            let first = exercise.sets[0]
            let individualSets: [AIPlanSet]? = exercise.sets.count > 1 ? exercise.sets.map { set in
                if timed {
                    return AIPlanSet(
                        weight: 0,
                        reps: 0,
                        durationSeconds: max(1, min(RecordLimits.maximumSeconds, set.durationSeconds ?? 30))
                    )
                }
                return AIPlanSet(
                    weight: set.weight > 0 ? set.weight : max(0, first.weight),
                    reps: max(1, min(RecordLimits.maximumReps, set.reps > 0 ? set.reps : max(1, first.reps))),
                    durationSeconds: nil
                )
            } : nil
            return ManualPlanMovement(
                name: String(exercise.name.prefix(100)),
                muscle: exercise.muscle.isEmpty ? (muscleTag.isEmpty ? "综合" : muscleTag) : exercise.muscle,
                query: exercise.libraryQuery,
                libraryID: exercise.libraryID,
                customID: exercise.customExerciseID,
                unit: timed ? "秒" : "次",
                count: min(50, max(1, exercise.sets.count)),
                weight: max(0, first.weight),
                reps: timed ? 1 : min(RecordLimits.maximumReps, max(1, first.reps)),
                seconds: min(RecordLimits.maximumSeconds, max(1, first.durationSeconds ?? 30)),
                restSeconds: exercise.restSeconds,
                individualSets: individualSets
            )
        }
        return BojiPlanPackBlueprint(stableID: stableID, name: String(name.prefix(80)), muscleTag: muscleTag, systemPreset: systemPreset, movements: movements)
    }

    static func exercises(from movements: [ManualPlanMovement], sessionID: UUID?, planID: String? = nil) -> [Exercise] {
        movements.filter(\.valid).map { movement in
            let sets = movement.effectiveSets.map { set in
                TrainingSet(
                    weight: set.weight ?? 0,
                    reps: set.durationSeconds == nil ? set.reps : 0,
                    completed: false,
                    durationSeconds: set.durationSeconds,
                    actualEntered: false
                )
            }
            var exercise = Exercise(
                name: movement.name,
                muscle: movement.muscle,
                sets: sets.isEmpty ? [TrainingSet(actualEntered: false)] : sets,
                libraryID: movement.libraryID,
                planID: planID,
                libraryQuery: movement.query,
                workoutSessionID: sessionID,
                customExerciseID: movement.customID,
                customUnit: movement.customID == nil ? nil : movement.unit,
                restSeconds: movement.restSeconds
            )
            BojiExerciseWeightPreferenceStore.applyDefaults(to: &exercise)
            return exercise
        }
    }

    static func apply(existing: [Exercise], incoming: [Exercise], mode: BojiPlanPackMode, sessionID: UUID?) -> [Exercise] {
        let tagged = incoming.map { exercise -> Exercise in
            var copy = exercise
            copy.workoutSessionID = sessionID
            return copy
        }
        switch mode {
        case .append:
            return existing + tagged
        case .replace:
            // Protect already started or completed exercises from being removed
            let protected = existing.filter { exercise in
                exercise.sets.contains { $0.completed || $0.actualEntered == true }
            }
            if let sessionID {
                let unstartedOthers = existing.filter { current in
                    current.workoutSessionID != sessionID && !protected.contains(where: { $0.id == current.id })
                }
                return protected + unstartedOthers + tagged
            } else {
                return protected + tagged
            }
        }
    }

    static func forkPreset(_ preset: ManualPlanTemplate, title: String? = nil) -> ManualPlanTemplate {
        let movements = movements(from: preset).map { m -> ManualPlanMovement in
            var copy = m
            copy.id = UUID()
            return copy
        }
        let forkedTitle = title ?? "\(preset.draft.title) (我的副本)"
        let bp = BojiPlanPackBlueprint(
            stableID: UUID(),
            name: forkedTitle,
            muscleTag: preset.draft.planIntent ?? "综合",
            systemPreset: false,
            movements: movements
        )
        return template(from: bp)
    }

    static func replacingMovements(_ template: ManualPlanTemplate, movements: [ManualPlanMovement], title: String? = nil, muscleTag: String? = nil) -> ManualPlanTemplate {
        var draft = template.draft
        if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            draft.title = String(title.prefix(80))
        }
        if let muscleTag, !muscleTag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            draft.planIntent = String(muscleTag.prefix(40))
        }
        guard !draft.days.isEmpty else {
            return ManualPlanTemplate(id: template.id, createdAt: template.createdAt, draft: draft, recurrence130: template.recurrence130, updatedAt: Date(), deleted: false)
        }
        draft.days[0].title = draft.title
        draft.days[0].movements = movements
        draft.days[0].placeholder = false
        draft.planPatternLabel = BojiPlanPackEngine.isPreset(template) ? "boji-pack" : (draft.planPatternLabel ?? "boji-pack")
        draft.updatedAt = Date()
        return ManualPlanTemplate(id: template.id, createdAt: template.createdAt, draft: draft, recurrence130: template.recurrence130, updatedAt: Date(), deleted: false)
    }

    private static func pack(_ id: String, _ name: String, _ tag: String, _ movements: [ManualPlanMovement]) -> BojiPlanPackBlueprint {
        BojiPlanPackBlueprint(stableID: UUID(uuidString: id) ?? UUID(), name: name, muscleTag: tag, systemPreset: true, movements: movements)
    }

    private static func move(_ name: String, _ muscle: String, id: String, reps: Int, count: Int, rest: Int, seconds: Int = 30, timed: Bool = false) -> ManualPlanMovement {
        ManualPlanMovement(name: name, muscle: muscle, query: name, libraryID: id, unit: timed ? "秒" : "次", count: count, weight: 0, reps: reps, seconds: seconds, restSeconds: rest)
    }
}

// MARK: - Native matrix stage

struct BojiMatrixPoint: Equatable {
    var x: Double
    var y: Double
    var z: Double
    var sizeScale: Double = 1.0
    var accentBoost: Bool = false
}

enum BojiMatrixPointCloud {
    static func points(for kind: BojiThemeKind, time: TimeInterval) -> [BojiMatrixPoint] {
        switch kind {
        case .minimalLab:
            return fibonacciSphere(count: 150, scaleX: 1, scaleY: 1, scaleZ: 1)
        }
    }

    private static func fibonacciSphere(count: Int, scaleX: Double, scaleY: Double, scaleZ: Double) -> [BojiMatrixPoint] {
        let golden = Double.pi * (3 - sqrt(5))
        return (0..<count).map { index in
            let y = 1 - (Double(index) / Double(max(1, count - 1))) * 2
            let ring = sqrt(max(0, 1 - y * y))
            let theta = golden * Double(index)
            return BojiMatrixPoint(
                x: ring * cos(theta) * scaleX,
                y: y * scaleY,
                z: ring * sin(theta) * scaleZ
            )
        }
    }
}

struct BojiMatrixRipple: Equatable {
    var point: CGPoint
    var time: TimeInterval
}

struct BojiNativeMatrixStageView: View {
    var paused: Bool
    var accent: Color
    var secondary: Color
    var kind: BojiThemeKind = .minimalLab

    @State private var ripples: [BojiMatrixRipple] = []

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: paused)) { timeline in
            let now = timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, size in
                drawMatrix(context: context, size: size, time: paused ? 0.8 : now, ripples: ripples, accent: accent, secondary: secondary, kind: kind)
            }
            .contentShape(Rectangle())
            .gesture(
                SpatialTapGesture()
                    .onEnded { value in
                        ripples.append(BojiMatrixRipple(point: value.location, time: Date().timeIntervalSinceReferenceDate))
                        if ripples.count > 5 { ripples.removeFirst(ripples.count - 5) }
                        BojiHaptics.selection()
                    }
            )
        }
        .accessibilityLabel("训练观察点阵")
        .accessibilityHint("轻点会从手指的位置荡开一圈")
    }

    private func drawMatrix(context: GraphicsContext, size: CGSize, time: TimeInterval, ripples: [BojiMatrixRipple], accent: Color, secondary: Color, kind: BojiThemeKind) {
        let points = BojiMatrixPointCloud.points(for: kind, time: time)
        let cx = size.width * 0.5
        let cy = size.height * 0.50
        let breath = 1 + 0.042 * sin(time * 1.15)
        let radius = min(size.width, size.height) * 0.37 * breath
        let yaw = kind == .minimalLab ? time * 0.52 : sin(time * 0.55) * 0.32
        let pitch = kind == .minimalLab ? (0.42 + sin(time * 0.21) * 0.16) : (0.12 + sin(time * 0.35) * 0.08)
        let cosYaw = cos(yaw)
        let sinYaw = sin(yaw)
        let cosPitch = cos(pitch)
        let sinPitch = sin(pitch)

        for point in points {
            let x1 = point.x * cosYaw + point.z * sinYaw
            let z1 = -point.x * sinYaw + point.z * cosYaw
            let y2 = point.y * cosPitch - z1 * sinPitch
            let z2 = point.y * sinPitch + z1 * cosPitch
            let depth = 2.65 / (2.65 + z2)
            let px = cx + x1 * radius * depth
            let py = cy + y2 * radius * depth * 0.92
            var energy = 0.0
            for ripple in ripples {
                let age = time - ripple.time
                guard age >= 0, age < 1.25 else { continue }
                let dx = px - ripple.point.x
                let dy = py - ripple.point.y
                let distance = sqrt(dx * dx + dy * dy)
                let wave = abs(distance - age * 210)
                if wave < 26 {
                    energy += (1 - wave / 26) * (1 - age / 1.25)
                }
            }
            let dot = (1.5 + depth * 2.5) * point.sizeScale + energy * 4.2
            let alpha = min(1, 0.26 + depth * 0.70 + energy * 0.35)
            let color = energy > 0.18 ? secondary : accent
            let rect = CGRect(x: px - dot / 2, y: py - dot / 2, width: dot, height: dot)
            context.fill(Path(ellipseIn: rect), with: .color(color.opacity(alpha)))
        }
    }
}

// MARK: - Themed mascot hero stage & festival canvas

enum BojiHeroParticleShape: Equatable {
    case circle, paw, heart, bone, star, bubble
}

enum BojiMascotDraw {
    static func drawSymbolPath(in context: inout GraphicsContext, shape: BojiHeroParticleShape, center: CGPoint, size: CGFloat, color: Color, opacity: Double) {
        context.opacity = opacity
        switch shape {
        case .circle:
            let rect = CGRect(x: center.x - size * 0.5, y: center.y - size * 0.5, width: size, height: size)
            context.fill(Path(ellipseIn: rect), with: .color(color))
        case .bubble:
            let rect = CGRect(x: center.x - size * 0.65, y: center.y - size * 0.65, width: size * 1.3, height: size * 1.3)
            context.fill(Path(ellipseIn: rect), with: .color(color.opacity(0.24)))
            context.stroke(Path(ellipseIn: rect), with: .color(color.opacity(0.9)), lineWidth: 1.2)
            let shine = CGRect(x: center.x - size * 0.34, y: center.y - size * 0.36, width: size * 0.26, height: size * 0.26)
            context.fill(Path(ellipseIn: shine), with: .color(.white.opacity(0.85)))
        case .paw:
            let main = CGRect(x: center.x - size * 0.34, y: center.y - size * 0.12, width: size * 0.68, height: size * 0.54)
            context.fill(Path(ellipseIn: main), with: .color(color))
            let toeOffsets: [(CGFloat, CGFloat)] = [(-0.34, -0.32), (-0.11, -0.44), (0.14, -0.44), (0.36, -0.30)]
            for (ox, oy) in toeOffsets {
                let r = size * 0.22
                context.fill(Path(ellipseIn: CGRect(x: center.x + size * ox - r * 0.5, y: center.y + size * oy - r * 0.5, width: r, height: r)), with: .color(color))
            }
        case .heart:
            var path = Path()
            let s = size * 0.58
            path.move(to: CGPoint(x: center.x, y: center.y + s * 0.72))
            path.addCurve(to: CGPoint(x: center.x - s, y: center.y - s * 0.16), control1: CGPoint(x: center.x - s * 0.65, y: center.y + s * 0.42), control2: CGPoint(x: center.x - s, y: center.y + s * 0.08))
            path.addArc(center: CGPoint(x: center.x - s * 0.5, y: center.y - s * 0.22), radius: s * 0.5, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
            path.addArc(center: CGPoint(x: center.x + s * 0.5, y: center.y - s * 0.22), radius: s * 0.5, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
            path.addCurve(to: CGPoint(x: center.x, y: center.y + s * 0.72), control1: CGPoint(x: center.x + s, y: center.y + s * 0.08), control2: CGPoint(x: center.x + s * 0.65, y: center.y + s * 0.42))
            context.fill(path, with: .color(color))
        case .bone:
            context.drawLayer { ctx in
                ctx.translateBy(x: center.x, y: center.y)
                ctx.rotate(by: .degrees(-22))
                let bar = CGRect(x: -size * 0.45, y: -size * 0.14, width: size * 0.90, height: size * 0.28)
                ctx.fill(Path(roundedRect: bar, cornerRadius: size * 0.12), with: .color(color))
                let knob = size * 0.28
                for (kx, ky) in [(-0.46, -0.16), (-0.46, 0.16), (0.46, -0.16), (0.46, 0.16)] {
                    ctx.fill(Path(ellipseIn: CGRect(x: size * kx - knob * 0.5, y: size * ky - knob * 0.5, width: knob, height: knob)), with: .color(color))
                }
            }
        case .star:
            var path = Path()
            let outer = size * 0.64
            let inner = size * 0.28
            for i in 0..<10 {
                let angle = Double(i) * .pi / 5.0 - .pi * 0.5
                let rad = i.isMultiple(of: 2) ? outer : inner
                let pt = CGPoint(x: center.x + cos(angle) * rad, y: center.y + sin(angle) * rad)
                if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
            }
            path.closeSubpath()
            context.fill(path, with: .color(color))
        }
    }
}

struct BojiMascotMiniView: View {
    var kind: BojiThemeKind = .minimalLab
    var size: CGFloat = 40

    var body: some View {
        let sample = BojiThemeCatalog.palette(kind)
        BojiThemeBadge(symbol: sample.badgeSymbol, tint: sample.accent)
            .frame(width: size, height: size)
    }
}

// MARK: - Shared chrome

struct BojiPinnedChrome<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            content()
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ultraThinMaterial)
        .overlay(alignment: .bottom) {
            Rectangle().fill(BojiColor.divider).frame(height: 0.6)
        }
    }
}



struct BojiThemeStageWash: View {
    var palette: BojiThemePalette
    var festival: BojiFestivalKind?

    var body: some View {
        LinearGradient(
            colors: [palette.stageTop, festival?.wash ?? palette.stageBottom, Color.clear],
            startPoint: .top,
            endPoint: .bottom
        )
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct BojiThemeBadge: View {
    var symbol: String
    var tint: Color

    var body: some View {
        Image(systemName: symbol)
            .font(.caption2.weight(.bold))
            .foregroundStyle(tint)
            .frame(width: 22, height: 22)
            .background(tint.opacity(0.16), in: Circle())
            .accessibilityHidden(true)
    }
}

// MARK: - Cardio HUD

extension Notification.Name {
    /// BUILD170：训练中开始一段有氧（全屏）。
    static let bojiCardioBlockStarted = Notification.Name("bojiCardioBlockStarted")
}

struct BojiCardioWorkoutCard: View {
    let exercise: Exercise
    let date: Date
    var save: (TrainingSet, TrainingSet) -> Bool

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var health: HealthDataService
    @EnvironmentObject private var airpods: BojiAirPodsMotionService
    @Environment(\.bojiTheme) private var theme
    @Environment(\.scenePhase) private var scenePhase

    @State private var clock = BojiCardioClock()
    @State private var distanceKM = 0.0
    @State private var heartRate = 0
    @State private var floors = 0
    @State private var editing: CardioField?
    @State private var draftText = ""
    @State private var showFullCockpit = false
    /// BUILD199：这段有氧是手表自己发起、正在由手表记录的那一场时，卡片改成手表的实时镜像。
    @ObservedObject private var watchLive = WatchLiveWorkoutCoordinator.shared
    @ObservedObject private var cardioEngine = BojiCardioEngine.shared
    @State private var confirmWatchEnd = false

    private enum CardioField: String, Identifiable {
        case minutes, distance, heart, floors
        var id: String { rawValue }
        var title: String {
            switch self {
            case .minutes: return "时长（分钟）"
            case .distance: return "距离（公里）"
            case .heart: return "心率"
            case .floors: return "爬楼层数"
            }
        }
    }

    private var target: TrainingSet? { exercise.sets.first }
    private var completedSets: [TrainingSet] { exercise.sets.filter(\.validCompletion) }
    private var isStairs: Bool { BojiCardioMachineKind.infer(from: exercise.displayName) == .stairClimber }
    private var isCompleted: Bool { !completedSets.isEmpty }
    private var isInMixedStrengthSession: Bool {
        store.log(for: date).trainingLog.exercises.contains { !$0.isCardioExercise }
    }
    private var plannedMinutes: Int? {
        guard !isCompleted, let target, let secs = target.durationSeconds, secs >= 60 else { return nil }
        return max(1, secs / 60)
    }

    /// BUILD199：手表上发起的室内有氧正在记录：显示手表的实时数据和暂停 / 结束，不显示「开始」和补录（避免手机再开一个计时器）。
    private var watchOwnsSession: Bool {
        !isCompleted && watchLive.live?.isIndoorCardio == true && watchLive.isWatchLive(sessionID: exercise.workoutSessionID)
    }
    /// 手表刚结束这段有氧，结果还在同步。
    private var watchSyncingResult: Bool {
        !isCompleted && watchLive.isSyncingResult(sessionID: exercise.workoutSessionID)
    }
    /// 手表正在记录这场力量训练（这段有氧是其中一个动作）：在手表上开始 / 完成这一段。
    private var watchLedStrength: Bool {
        !isCompleted && watchLive.live?.isStrength == true && watchLive.isWatchLive(sessionID: exercise.workoutSessionID)
    }

    var body: some View {
        if watchOwnsSession || watchSyncingResult {
            watchMirror
        } else {
            standardBody
        }
    }

    // MARK: BUILD199：手表实时镜像

    private var watchMirror: some View {
        let machine = BojiCardioMachineKind.infer(from: exercise.displayName)
        let displayTitle = machine.displayTitle(forExerciseName: exercise.displayName)
        let fresh = watchLive.isTelemetryFresh
        let status: String = watchSyncingResult ? "手表已结束" : (watchLive.isPaused ? "手表已暂停" : (fresh ? "Apple Watch 正在记录" : "正在连接 Apple Watch…"))
        let statusTint: Color = watchLive.isPaused ? .orange : (fresh || watchSyncingResult ? BojiColor.emerald : BojiColor.textSecondary)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "applewatch")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(BojiColor.emerald)
                    .frame(width: 36, height: 36)
                    .background(BojiColor.subtleSurface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(status)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(statusTint)
                    Text(displayTitle)
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                }
                Spacer(minLength: 6)
                Image(systemName: machine.symbol)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(BojiColor.textSecondary)
            }
            if watchSyncingResult {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("正在从手表同步这段有氧的结果…")
                        .font(.system(size: 14))
                        .foregroundStyle(BojiColor.textSecondary)
                }
            } else {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(BojiCardioMath.clockLabel(seconds: watchLive.currentElapsed(at: context.date)))
                        .font(.system(size: 44, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(watchLive.isPaused ? BojiColor.textSecondary : BojiColor.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                HStack(spacing: 8) {
                    watchStat("心率", watchLive.heartRateBPM > 0 ? "\(watchLive.heartRateBPM)" : "--", "次/分")
                    watchStat("消耗", "\(Int(watchLive.activeEnergyKcal.rounded()))", "千卡")
                    if watchLive.distanceKM > 0.01 {
                        watchStat("距离", String(format: "%.2f", watchLive.distanceKM), "公里")
                    }
                }
                if cardioEngine.ledByWatch(sessionID: exercise.workoutSessionID) {
                    // BUILD213 #4：这一场已经接到有氧页面（坡度 / 速度 / 爬升都在那里），这里只做入口。
                    Button {
                        BojiHaptics.selection()
                        cardioEngine.restoreCockpit()
                    } label: {
                        Label("进行中，打开有氧页面", systemImage: "arrow.up.left.and.arrow.down.right")
                    }
                    .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .regular, fillsWidth: true))
                } else {
                    HStack(spacing: 8) {
                        Button {
                            BojiHaptics.selection()
                            watchLive.requestPause(!watchLive.isPaused)
                        } label: {
                            Label(watchLive.isPaused ? "继续" : "暂停", systemImage: watchLive.isPaused ? "play.fill" : "pause.fill")
                        }
                        .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .regular, fillsWidth: true))
                        Button {
                            confirmWatchEnd = true
                        } label: {
                            Label("结束", systemImage: "stop.fill")
                        }
                        .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .regular, fillsWidth: true))
                    }
                }
                Text("由 Apple Watch 计时和测心率，结束后自动记入这里。")
                    .font(.system(size: 12))
                    .foregroundStyle(BojiColor.textTertiary)
            }
        }
        .alert("结束这段\(displayTitle)？", isPresented: $confirmWatchEnd) {
            Button("结束并保存") { watchLive.requestEnd() }
            Button("继续训练", role: .cancel) {}
        } message: {
            Text("手表会结束记录并把结果同步到 iPhone。")
        }
    }

    private func watchStat(_ title: String, _ value: String, _ unit: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(BojiColor.textSecondary)
            HStack(alignment: .lastTextBaseline, spacing: 3) {
                Text(value)
                    .font(.system(size: 20, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(BojiColor.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(unit)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(BojiColor.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(BojiColor.subtleSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    /// BUILD170：记录组数页里的有氧只是一张「块卡」——不再内嵌第二个计时器。
    /// 计时只在全屏有氧页里进行；这里负责：开始 / 回到全屏、手动补录、从 Apple 健康导入、撤销。
    /// 原来卡片里有「开始计时」，全屏页里又有一套计时，两个时钟各记各的，数据互相覆盖。
    @ViewBuilder private var standardBody: some View {
        let seconds = displaySeconds(at: Date())
        let machine = BojiCardioMachineKind.infer(from: exercise.displayName)
        let displayTitle = machine.displayTitle(forExerciseName: exercise.displayName)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: machine.symbol)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(isCompleted ? BojiColor.emerald : BojiColor.textPrimary)
                    .frame(width: 36, height: 36)
                    .background(BojiColor.subtleSurface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(statusBadgeTitle)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(isCompleted ? BojiColor.emerald : BojiColor.textSecondary)
                    Text(summaryLine(seconds: seconds))
                        .font(.system(size: 15.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(BojiColor.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                Spacer(minLength: 6)
                if isCompleted {
                    Button("撤销") { undoCommit() }
                        .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .small))
                }
            }

            if watchLedStrength {
                // BUILD199：手表正在记录这场训练：这段有氧在手表上开始 / 完成，手机不再另开一个计时器。
                Label("手表正在记录这场训练，请在手表上开始 / 完成这段\(displayTitle)", systemImage: "applewatch")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(BojiColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Button {
                    BojiHaptics.selection()
                    // 有氧开始：记录组数页的组间休息倒计时先收掉，不在有氧进行中响铃。
                    NotificationCenter.default.post(name: .bojiCardioBlockStarted, object: nil)
                    showFullCockpit = true
                } label: {
                    Label(isCompleted ? "再练一段" : "开始\(displayTitle)", systemImage: "play.fill")
                }
                .buttonStyle(BojiCanonicalButtonStyle(kind: isCompleted ? .secondary : .primary, size: .regular, fillsWidth: true))
                .fullScreenCover(isPresented: $showFullCockpit) {
                    BojiCardioSessionSheet(
                        initialMachine: machine,
                        date: date,
                        targetExerciseID: exercise.id,
                        exerciseTitle: machine == .general ? exercise.displayName : nil,
                        initialTargetMinutes: plannedMinutes ?? 0
                    )
                }
            }

            if !isCompleted {
                // 没开全屏也能直接补数字：点格子填，填完点「记入」。
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    metric("时长", seconds > 0 ? "\(max(1, seconds / 60))" : "—", "分钟  点此填") {
                        let initial = seconds > 0 ? max(1, seconds / 60) : (plannedMinutes ?? 20)
                        beginEdit(.minutes, text: "\(initial)")
                    }
                    if isStairs {
                        metric("爬楼", floors > 0 ? "\(floors)" : "—", "层  点此填") {
                            beginEdit(.floors, text: floors > 0 ? "\(floors)" : "")
                        }
                    } else if machine.tracksDistance {
                        metric("距离", distanceKM > 0 ? distanceKM.formatted(.number.precision(.fractionLength(2))) : "—", "公里  点此填") {
                            beginEdit(.distance, text: distanceKM > 0 ? String(format: "%.2f", distanceKM) : "")
                        }
                    } else {
                        metric("平均心率", heartRate > 0 ? "\(heartRate)" : "—", "bpm  点此填") {
                            beginEdit(.heart, text: heartRate > 0 ? "\(heartRate)" : "")
                        }
                    }
                }
                HStack(spacing: 8) {
                    Button {
                        importHealth()
                    } label: {
                        Label("从健康导入", systemImage: "heart.text.square")
                    }
                    .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .small, fillsWidth: true))
                    if seconds > 0 || distanceKM > 0 || floors > 0 {
                        Button("记入这次有氧", action: commit)
                            .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .small, fillsWidth: true))
                    }
                }
            }

        }
        .onAppear(perform: load)
        .bojiOnChange(of: scenePhase) { _, phase in
            if phase == .active { load() }
        }
        .bojiOnChange(of: showFullCockpit) { _, open in
            if !open { load() }
        }
        .alert(editing?.title ?? "修改", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            TextField("数值", text: $draftText)
                .keyboardType(.decimalPad)
            Button("确定") { applyDraft() }
            Button("取消", role: .cancel) { editing = nil }
        }
    }

    private var statusBadgeTitle: String {
        if isCompleted {
            let prefix = isInMixedStrengthSession ? "有氧计时  " : ""
            return completedSets.count > 1 ? "\(prefix)已完成 \(completedSets.count) 段" : "\(prefix)已完成"
        }
        return plannedMinutes.map { "目标 \($0) 分钟" } ?? "有氧"
    }

    private func summaryLine(seconds: Int) -> String {
        let totalDistance: Double = isCompleted
            ? completedSets.compactMap(\.distanceKM).reduce(0, +)
            : distanceKM
        let totalFloors: Int = isCompleted
            ? completedSets.compactMap(\.floors).reduce(0, +)
            : floors
        let avgHR: Int = {
            if isCompleted {
                let hrs = completedSets.compactMap(\.avgHeartRate).filter { $0 > 0 }
                if !hrs.isEmpty { return Int((Double(hrs.reduce(0, +)) / Double(hrs.count)).rounded()) }
            }
            return heartRate
        }()
        var parts: [String] = []
        if seconds > 0 { parts.append(BojiCardioMath.clockLabel(seconds: seconds)) }
        if totalDistance > 0 { parts.append("\(totalDistance.formatted(.number.precision(.fractionLength(2)))) km") }
        if totalFloors > 0 { parts.append("\(totalFloors) 层") }
        if avgHR > 0 { parts.append("\(avgHR) bpm") }
        if parts.isEmpty { return isCompleted ? "已记入" : "点「开始」进入全屏计时，或在下方补录" }
        return parts.joined(separator: "  ")
    }

    private func displaySeconds(at now: Date) -> Int {
        if isCompleted {
            return completedSets.reduce(0) { $0 + ($1.durationSeconds ?? 0) }
        }
        let live = Int(clock.elapsed(at: now).rounded())
        if clock.isRunning || clock.accumulated > 0 { return live }
        return 0
    }

    private func metric(_ title: String, _ value: String, _ unit: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.caption2).foregroundStyle(BojiColor.textSecondary)
                Text(value).font(.title3.weight(.bold).monospacedDigit()).foregroundStyle(BojiColor.textPrimary)
                Text(unit).font(.caption2).foregroundStyle(BojiColor.textTertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(BojiColor.subtleSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.bojiTap)
    }

    private func cardioButton(_ title: String, filled: Bool, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.caption.weight(.bold))
            .frame(maxWidth: .infinity, minHeight: 36)
            .foregroundStyle(filled ? theme.onAccent : BojiColor.textPrimary)
            .background(filled ? theme.accent : BojiColor.inputSurface, in: Capsule())
            .buttonStyle(.bojiTap)
    }

    private func beginEdit(_ field: CardioField, text: String) {
        draftText = text
        editing = field
    }

    private func applyDraft() {
        guard let editing else { return }
        let number = Double(draftText.replacingOccurrences(of: ",", with: ".")) ?? 0
        switch editing {
        case .minutes:
            clock.pause(at: Date())
            clock.accumulated = max(0, number) * 60
            clock.isRunning = false
            clock.runningSince = nil
            persist()
        case .distance:
            distanceKM = min(200, max(0, number))
        case .heart:
            heartRate = min(230, max(0, Int(number.rounded())))
        case .floors:
            floors = min(500, max(0, Int(number.rounded())))
        }
        self.editing = nil
        if isCompleted {
            commit()
        }
    }

    private func load() {
        clock = loadClock()
        if clock.isRunning {
            clock.pause(at: Date())
            persist()
        }
        if let set = target {
            distanceKM = set.distanceKM ?? 0
            heartRate = set.avgHeartRate ?? 0
            floors = set.floors ?? 0
            if set.validCompletion, let sec = set.durationSeconds, sec > 0, !clock.isRunning, clock.accumulated == 0 {
                clock.accumulated = TimeInterval(sec)
            }
        }
    }

    private func loadClock() -> BojiCardioClock {
        let key = BojiCardioMath.storageKey(date: date, exerciseID: exercise.id)
        guard let data = UserDefaults.standard.data(forKey: key),
              let stored = try? JSONDecoder().decode(BojiCardioClock.self, from: data) else { return BojiCardioClock() }
        return stored
    }

    private func persist() {
        let key = BojiCardioMath.storageKey(date: date, exerciseID: exercise.id)
        if let data = try? JSONEncoder().encode(clock) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    private func importHealth() {
        let workouts = health.summary(for: date)?.workouts ?? store.log(for: date).health?.workouts ?? []
        guard let match = BojiCardioMath.matchingWorkout(workouts, exerciseName: exercise.displayName) else {
            BojiToastCenter.shared.show("没有找到对应的有氧记录", detail: "今天的 Apple 健康里还没有", kind: .warning)
            return
        }
        let seconds = max(60, Int((match.minutes * 60).rounded()))
        clock = BojiCardioClock(accumulated: TimeInterval(seconds), runningSince: nil, isRunning: false)
        if let dist = match.distanceKM, dist > 0 { distanceKM = dist }
        if let hr = match.averageHeartRate { heartRate = Int(hr.rounded()) }
        persist()
        if distanceKM > 0 {
            BojiToastCenter.shared.show("已导入 \(match.name)", detail: "\(distanceKM.formatted(.number.precision(.fractionLength(2)))) km  \(max(1, seconds / 60)) 分钟")
        } else {
            BojiToastCenter.shared.show("已导入 \(match.name)", detail: "\(max(1, seconds / 60)) 分钟")
        }
    }

    private func undoCommit() {
        guard let lastCompleted = completedSets.last else { return }
        if completedSets.count > 1 {
            store.removeSet(lastCompleted.id, exerciseID: exercise.id, on: date)
            BojiToastCenter.shared.show("已撤销最近一段有氧记录")
            BojiHaptics.tick()
            return
        }
        var updated = lastCompleted
        updated.completed = false
        if save(lastCompleted, updated) {
            BojiToastCenter.shared.show("已撤销完成，可重新编辑或计时")
            BojiHaptics.tick()
        }
    }

    private func commit() {
        guard let original = target else { return }
        var next = clock
        next.pause(at: Date())
        let liveSeconds = Int(next.elapsed(at: Date()).rounded())
        let fallbackSeconds = original.durationSeconds ?? 0
        let resolvedSeconds = liveSeconds > 0 ? liveSeconds : fallbackSeconds
        guard resolvedSeconds > 0 || distanceKM > 0 || floors > 0 else {
            BojiToastCenter.shared.show("还没有时长", detail: "先填「实际时长」或开始计时", kind: .warning)
            BojiHaptics.warning()
            return
        }
        if liveSeconds == 0 && resolvedSeconds > 0 {
            next.accumulated = TimeInterval(resolvedSeconds)
        }
        clock = next
        persist()
        var updated = original
        updated.durationSeconds = resolvedSeconds > 0 ? resolvedSeconds : nil
        updated.distanceKM = distanceKM > 0 ? distanceKM : nil
        updated.floors = floors > 0 ? floors : nil
        updated.avgHeartRate = heartRate > 0 ? heartRate : nil
        if updated.cardioMachine == nil {
            updated.cardioMachine = BojiCardioMachineKind.infer(from: exercise.displayName).rawValue
        }
        updated.reps = 0
        updated.weight = 0
        updated.actualEntered = true
        updated.completed = true
        if save(original, updated) {
            for extra in exercise.sets.dropFirst() where !extra.validCompletion {
                store.removeSet(extra.id, exerciseID: exercise.id, on: date)
            }
            BojiToastCenter.shared.show("已记入这次有氧")
            BojiHaptics.success()
        }
    }
}

// MARK: - Plan pack sheet

struct BojiPlanPackSheet: View {
    let date: Date
    /// false：由外层负责换页 / 收页（开始训练面板里，点海报后外层直接把这一页换成训前准备）。
    var dismissesItself = true
    /// BUILD187 #2：开练入口里点海报 = 选中这个包，交给外层打开训前准备「预览」；这里不再写入当天。
    /// nil = 「我的」页里的训练包管理（点海报是编辑）。
    var onChoosePack: ((ManualPlanTemplate) -> Void)? = nil
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.bojiTheme) private var theme
    // BUILD197-v13-fix：这一页从 ProductArchitecture 进来时是 push 的，从 PlanHubViews / BojiStudioV3
    // 进来时是 sheet；原来「关闭」无条件显示，push 时和返回箭头重叠。
    @Environment(\.clubPushed132) private var pushed197
    @State private var filterTab = 1 // 0: 我的训练包, 1: 官方精选（首次进入有自建包则自动切到「我的」）
    @State private var initializedTab = false
    @State private var isLoadingPacks = true
    @State private var selectedMuscleTag = "全部"
    @State private var editingPack: ManualPlanTemplate?
    @State private var isCreating = false
    @State private var showSaveDay = false
    @State private var pendingDelete: ManualPlanTemplate?

    private let muscleTags = ["全部", "胸", "背", "臀腿", "肩", "手臂", "核心", "全身"]

    private var allPacks: [ManualPlanTemplate] {
        store.syncedPlanTemplates().filter { BojiPlanPackEngine.isPack($0) }
    }
    private var presetPacks: [ManualPlanTemplate] {
        allPacks.filter { BojiPlanPackEngine.isPreset($0) }
    }
    private var customPacks: [ManualPlanTemplate] {
        allPacks.filter { !BojiPlanPackEngine.isPreset($0) }
    }
    private var displayedPacks: [ManualPlanTemplate] {
        let base = filterTab == 0 ? customPacks : presetPacks
        if selectedMuscleTag == "全部" { return base }
        return base.filter { BojiPlanPackEngine.packMatches($0.draft.planIntent, filter: selectedMuscleTag) }
    }

    // BUILD183 #10：重做成海报网格。点海报 = 加到当天 + 直接打开训前准备（那一页能看全部动作、删改、排序），
    // 不再经过单独的「训练包预览」页；长按 = 编辑 / 复制 / 删除。从「我的」页进来（没有开练回调）时点海报是编辑。
    var body: some View {
        // 不能直接写 NavigationStack：本视图既会以 sheet 形式弹出，也会被「我的」页 push 进已有的导航栈。
        ClubNavigationStack132 {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("训练包")
                            .font(.system(size: 34, weight: .heavy))
                            .foregroundStyle(BojiColor.textPrimary)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 4)

                    Picker("分类", selection: $filterTab) {
                        Text("我的  \(customPacks.count)").tag(0)
                        Text("官方精选  \(presetPacks.count)").tag(1)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 20)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(muscleTags, id: \.self) { tag in
                                let on = selectedMuscleTag == tag
                                Button {
                                    BojiHaptics.selection()
                                    withAnimation(.bojiSnappy) { selectedMuscleTag = tag }
                                } label: {
                                    Text(tag)
                                        .font(.system(size: 13, weight: on ? .semibold : .medium))
                                        .foregroundStyle(on ? BojiColor.invertedInk : BojiColor.textPrimary)
                                        .fixedSize()
                                        .padding(.horizontal, 14)
                                        .frame(height: 34)
                                        .bojiModeGlassChip(selected: on)
                                        .contentShape(Capsule())
                                }
                                .buttonStyle(.bojiTap)
                                .accessibilityAddTraits(on ? .isSelected : [])
                            }
                        }
                        .clubGlassGroup(spacing: 8)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 4)
                    }

                    if isLoadingPacks && allPacks.isEmpty {
                        packLoadingSkeleton
                    } else if displayedPacks.isEmpty {
                        emptyState
                    } else {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], alignment: .leading, spacing: 20) {
                            ForEach(displayedPacks) { pack in
                                posterCell(pack)
                            }
                        }
                        .padding(.horizontal, 20)
                    }

                    if filterTab == 1, store.hasDeletedPresetPlanPacks {
                        Button {
                            BojiHaptics.selection()
                            if store.restoreDeletedPresetPlanPacks() {
                                BojiToastCenter.shared.show("已恢复官方精选训练包")
                            }
                        } label: {
                            Label("恢复已删除的官方精选", systemImage: "arrow.counterclockwise")
                        }
                        .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .regular, fillsWidth: true))
                        .padding(.horizontal, 20)
                        .padding(.top, 2)
                    }

                    if !store.log(for: date).trainingLog.exercises.isEmpty {
                        Button {
                            showSaveDay = true
                        } label: {
                            Label("把\(ClubDates.label(date))的动作存成训练包", systemImage: "square.and.arrow.down")
                        }
                        .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .regular, fillsWidth: true))
                        .padding(.horizontal, 20)
                        .padding(.top, 6)
                    }
                }
                .padding(.bottom, 28)
            }
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if !pushed197 { Button("关闭") { dismiss() } }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        isCreating = true
                    } label: {
                        Label("新建", systemImage: "plus")
                            .font(.subheadline.weight(.semibold))
                    }
                }
            }
            // v13 #12：确保预设训练包在打开时立即就绪并展示加载骨架，首次打开若无自建包自动停在「官方精选」。
            .task {
                if allPacks.isEmpty {
                    isLoadingPacks = true
                }
                await Task.yield()
                store.ensurePresetPlanPacks()
                if !initializedTab {
                    filterTab = customPacks.isEmpty ? 1 : 0
                    initializedTab = true
                }
                isLoadingPacks = false
            }
            .confirmationDialog("删除这个训练包？", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }), titleVisibility: .visible) {
                Button("删除", role: .destructive) {
                    if let pack = pendingDelete { _ = store.deleteSyncedPlanTemplate(pack.id) }
                    pendingDelete = nil
                }
                Button("取消", role: .cancel) { pendingDelete = nil }
            }
            // BUILD196 #11：训练包编辑改为 push。
            .bojiPush(item: $editingPack) { pack in
                BojiPlanPackEditor(template: pack)
            }
            .bojiPush(isPresented: $isCreating) {
                BojiPlanPackEditor(template: nil)
            }
            .sheet(isPresented: $showSaveDay) {
                SavePlanPackSheet(date: date)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Text(filterTab == 0 ? "还没有自建训练包" : "这个部位暂时没有精选")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(BojiColor.textPrimary)
            Text(filterTab == 0 ? "新建一个，或者长按官方精选「复制」一份改成自己的。" : "换个部位看看。")
                .font(.system(size: 13))
                .foregroundStyle(BojiColor.textSecondary)
                .multilineTextAlignment(.center)
            if filterTab == 0 {
                Button("新建训练包") { isCreating = true }
                    .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .regular))
                    .padding(.top, 4)
            } else if store.hasDeletedPresetPlanPacks {
                Button("恢复官方精选训练包") {
                    BojiHaptics.selection()
                    if store.restoreDeletedPresetPlanPacks() {
                        BojiToastCenter.shared.show("已恢复官方精选训练包")
                    }
                }
                .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .regular))
                .padding(.top, 4)
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity)
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(.horizontal, 20)
    }

    private var packLoadingSkeleton: some View {
        VStack(spacing: 14) {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("正在载入训练包…")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(BojiColor.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 16) {
                ForEach(0..<4, id: \.self) { _ in
                    VStack(alignment: .leading, spacing: 8) {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(BojiColor.subtleSurface)
                            .aspectRatio(3.0 / 4.0, contentMode: .fit)
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(BojiColor.subtleSurface)
                            .frame(width: 92, height: 14)
                    }
                }
            }
            .padding(.horizontal, 20)
        }
        .redacted(reason: .placeholder)
    }

    private func posterCell(_ pack: ManualPlanTemplate) -> some View {
        let isPreset = BojiPlanPackEngine.isPreset(pack)
        // v13 #12：移除 LazyVGrid 内的 GeometryReader，彻底杜绝列表首次布局时高度塌陷成空白的问题。
        return BojiPackPosterCard(pack: pack, width: nil) { use(pack) }
        .contextMenu {
            Button { use(pack) } label: { Label(onChoosePack == nil ? "编辑" : (ClubDates.key(date) < ClubDates.key(Date()) ? "预览并补记" : "预览训练包"), systemImage: onChoosePack == nil ? "pencil" : "play.fill") }
            if onChoosePack != nil, !isPreset {
                Button { editingPack = pack } label: { Label("编辑", systemImage: "pencil") }
            }
            Button {
                let forked = BojiPlanPackEngine.forkPreset(pack, title: pack.draft.title + " 副本")
                if store.saveSyncedPlanTemplate(forked) {
                    BojiHaptics.success()
                    editingPack = forked
                }
            } label: { Label("复制一份", systemImage: "plus.square.on.square") }
            // BUILD216 #10：系统自带（官方精选）训练包也提供删除键，删除后不再复活，可随时在底部恢复。
            Button(role: .destructive) { pendingDelete = pack } label: { Label("删除", systemImage: "trash") }
        }
    }

    /// 点海报：开练入口里 = 交给外层打开训前准备预览（BUILD187 #2：不写入当天）；「我的」页里 = 编辑（官方包先复制一份）。
    private func use(_ pack: ManualPlanTemplate) {
        guard let onChoosePack else {
            if BojiPlanPackEngine.isPreset(pack) {
                let forked = BojiPlanPackEngine.forkPreset(pack)
                if store.saveSyncedPlanTemplate(forked) { editingPack = forked }
            } else {
                editingPack = pack
            }
            return
        }
        guard store.requireMemberWrite(.addToPlan, retry: {}) else { return }
        onChoosePack(pack)
        if dismissesItself { dismiss() }
    }
}

// MARK: - Routine preview sheet (单色高质感联动封面 + 真实动作缩略图 + 点击查看动作要领)

struct BojiRoutinePreviewSheet: View {
    let pack: ManualPlanTemplate
    let date: Date
    var onOpenWorkout: (() -> Void)? = nil
    let onEdit: (ManualPlanTemplate) -> Void
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var showConfirmChoice = false
    @State private var showForkAlert = false
    @State private var showDeleteConfirm = false
    @State private var detailExercise: LibraryExercise?
    @State private var loadingMovementID: UUID?
    @State private var detailUnavailableNotice: String?

    private var movements: [ManualPlanMovement] {
        BojiPlanPackEngine.movements(from: pack)
    }
    private var isPreset: Bool {
        BojiPlanPackEngine.isPreset(pack)
    }
    private var totalSets: Int {
        movements.reduce(0) { $0 + $1.count }
    }
    private var estimatedMinutes: Int {
        WorkoutDurationEstimate.minutes(movements: movements, defaultRest: UserDefaults.standard.object(forKey: "training.rest.seconds") as? Int ?? 60)
    }
    private var isToday: Bool {
        ClubDates.calendar.isDateInToday(date)
    }
    private var dayHasExercises: Bool {
        !store.log(for: date).trainingLog.exercises.isEmpty
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    // 联动封面 Hero（带陀螺仪微倾斜与流光）
                    BojiPackCoverArtworkView(
                        packID: pack.id,
                        title: pack.draft.title,
                        muscleTag: pack.draft.planIntent ?? "综合",
                        actionCount: movements.count,
                        compact: false,
                        interactiveTilt: true
                    )
                    .frame(height: 206)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .shadow(color: Color.black.opacity(0.08), radius: 14, y: 6)

                    // 单色精简指标条
                    HStack(spacing: 10) {
                        previewStatPill(icon: "figure.strengthtraining.traditional", value: "\(movements.count)", label: "动作")
                        previewStatPill(icon: "repeat", value: "\(totalSets)", label: "总组数")
                        previewStatPill(icon: "clock", value: "\(estimatedMinutes)m", label: "预估")
                    }

                    if let detailUnavailableNotice {
                        Text(detailUnavailableNotice)
                            .font(.caption)
                            .foregroundStyle(BojiColor.textSecondary)
                            .padding(.horizontal, 4)
                    }

                    // 动作列表（真实动作图 + 点击跳转动作要领）
                    HStack {
                        Text("动作安排")
                            .font(.headline.weight(.bold))
                            .foregroundStyle(BojiColor.textPrimary)
                        Spacer()
                        Text("轻点动作查看要领")
                            .font(.caption)
                            .foregroundStyle(BojiColor.textTertiary)
                    }
                    .padding(.horizontal, 4)

                    VStack(spacing: 10) {
                        ForEach(Array(movements.enumerated()), id: \.element.id) { index, movement in
                            movementRow(index: index + 1, movement: movement)
                        }
                    }
                }
                .padding(16)
                .padding(.bottom, 12)
            }
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle("训练包预览")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button(isPreset ? "复制为自定义训练包" : "编辑动作") {
                            if isPreset {
                                showForkAlert = true
                            } else {
                                onEdit(pack)
                            }
                        }
                        // BUILD216 #10：官方精选训练包同样开放删除入口。
                        Button("删除训练包", role: .destructive) {
                            showDeleteConfirm = true
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.subheadline)
                            .foregroundStyle(BojiColor.textPrimary)
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 10) {
                    if isToday {
                        Button {
                            applyAndStart()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "play.fill")
                                Text("直接开始训练")
                            }
                        }
                        .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .large, fillsWidth: true))
                    }

                    Button {
                        if dayHasExercises {
                            showConfirmChoice = true
                        } else {
                            apply(.append)
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "calendar.badge.plus")
                            Text("安排到 \(ClubDates.label(date))")
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isToday ? BojiColor.textPrimary : BojiColor.invertedInk)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .background(isToday ? BojiColor.subtleSurface : BojiColor.inkPrimary, in: Capsule())
                    }
                    .buttonStyle(.bojiTap)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(.regularMaterial)
            }
            .sheet(item: $detailExercise) { item in
                LibraryExerciseDetailView(item: item, date: nil, added: nil)
            }
            .confirmationDialog("这一天已有动作安排", isPresented: $showConfirmChoice, titleVisibility: .visible) {
                Button("追加到当天（保留现有动作）") { apply(.append) }
                Button("替换当天未开始动作", role: .destructive) { apply(.replace) }
                Button("取消", role: .cancel) {}
            }
            .alert("编辑官方精选训练包", isPresented: $showForkAlert) {
                Button("复制并编辑") {
                    let forked = BojiPlanPackEngine.forkPreset(pack)
                    _ = store.saveSyncedPlanTemplate(forked)
                    onEdit(forked)
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("官方精选受保护，将复制为独立的训练包副本供自由调整。")
            }
            .alert("确认删除该训练包？", isPresented: $showDeleteConfirm) {
                Button("删除", role: .destructive) {
                    _ = store.deleteSyncedPlanTemplate(pack.id)
                    dismiss()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("删除训练包不会影响已经在日程或历史中保存的训练记录。")
            }
        }
    }

    private func previewStatPill(icon: String, value: String, label: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(BojiColor.textSecondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(.system(size: 16, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(BojiColor.textPrimary)
                Text(label)
                    .font(.caption2)
                    .foregroundStyle(BojiColor.textTertiary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: ListMetrics.cardCornerRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(BojiColor.borderHairline, lineWidth: 0.7))
    }

    private func movementRow(index: Int, movement: ManualPlanMovement) -> some View {
        let isLoading = loadingMovementID == movement.id
        return Button {
            openMovementDetail(movement)
        } label: {
            BojiGlassCard(radius: 18, padding: 12) {
                HStack(spacing: 12) {
                    BojiPreviewExerciseThumb(
                        name: movement.name,
                        libraryID: movement.libraryID,
                        libraryQuery: movement.query,
                        customExerciseID: movement.customID,
                        isCardio: movement.isCardioExercise,
                        index: index,
                        size: 50
                    )

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(movement.name)
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(BojiColor.textPrimary)
                                .lineLimit(1)
                            if !movement.muscle.isEmpty {
                                Text(movement.muscle)
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(BojiColor.textSecondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(BojiColor.subtleSurface, in: Capsule())
                            }
                        }

                        Text(targetSummary(movement))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(BojiColor.textSecondary)
                    }

                    Spacer(minLength: 4)

                    if let rest = movement.restSeconds, rest > 0 {
                        Text("休 \(rest)s")
                            .font(.caption2.weight(.medium).monospacedDigit())
                            .foregroundStyle(BojiColor.textTertiary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(BojiColor.subtleSurface, in: Capsule())
                    }

                    if isLoading {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(BojiColor.textTertiary)
                    }
                }
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(BojiRowPressStylePublic())
    }

    private func openMovementDetail(_ movement: ManualPlanMovement) {
        guard movement.customID == nil else {
            detailUnavailableNotice = "「\(movement.name)」为个人自建动作，暂无动作库演示要领。"
            BojiHaptics.tick()
            return
        }
        guard loadingMovementID == nil else { return }
        detailUnavailableNotice = nil
        loadingMovementID = movement.id
        BojiHaptics.light()
        Task {
            defer { loadingMovementID = nil }
            do {
                if let libID = movement.libraryID, !libID.isEmpty {
                    let d = try await ExerciseLibraryAPI.detail(libID)
                    detailExercise = LibraryExercise(
                        id: d.id, name: d.name, bodyPart: d.bodyPart, equipment: d.equipment,
                        target: d.target, muscleGroup: d.muscleGroup, secondaryMuscles: d.secondaryMuscles,
                        imageURL: d.imageURL, gifURL: d.gifURL, trainingTypeZH: d.trainingTypeZH,
                        suggestedRecordingUnit: d.suggestedRecordingUnit, nameZH: d.nameZH, equipmentZH: d.equipmentZH
                    )
                    return
                }
                let query = ExerciseLibraryAPI.preferredQuery(for: movement.query ?? movement.name)
                if let found = try await ExerciseLibraryAPI.verifiedMovement(query) {
                    detailExercise = found
                    return
                }
                let results = try await ExerciseLibraryAPI.resolve(movement.name, limit: 1)
                if let first = results.first {
                    detailExercise = first
                } else {
                    detailUnavailableNotice = "动作库暂未找到「\(movement.name)」的对应要领。"
                }
            } catch {
                detailUnavailableNotice = "动作要领加载失败，请检查网络后重试。"
            }
        }
    }

    private func targetSummary(_ movement: ManualPlanMovement) -> String {
        if movement.unit == "秒" {
            return "\(movement.count) 组  \(movement.seconds) 秒/组"
        }
        if let individual = movement.individualSets, individual.count > 1 {
            let desc = individual.prefix(3).map { set in
                let w = set.weight ?? 0
                return w > 0 ? "\(w.formatted())kg×\(set.reps)" : "\(set.reps)次"
            }.joined(separator: " / ")
            return "\(movement.count) 组  \(desc)\(individual.count > 3 ? "…" : "")"
        }
        let weightStr = movement.weight > 0 ? "\(movement.weight.formatted())kg × " : ""
        return "\(movement.count) 组  \(weightStr)\(movement.reps) 次/组"
    }

    private func apply(_ mode: BojiPlanPackMode) {
        if store.applyPlanPack(pack, on: date, mode: mode) {
            BojiHaptics.success()
            dismiss()
        }
    }

    private func applyAndStart() {
        if store.applyPlanPack(pack, on: date, mode: dayHasExercises ? .append : .replace) {
            BojiHaptics.success()
            onOpenWorkout?()
        }
    }
}

// MARK: - 训练包自动金属排版封面 & 自定义封面存储

@MainActor
final class BojiPackCoverStore: ObservableObject {
    static let shared = BojiPackCoverStore()
    @Published private(set) var revision = UUID()
    private let cache = NSCache<NSUUID, UIImage>()
    private var missingIDs: Set<UUID> = []

    private func url(for id: UUID) -> URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("BojiPackCovers", isDirectory: true)
        return dir.appendingPathComponent("\(id.uuidString.lowercased()).jpg")
    }

    func image(for id: UUID) -> UIImage? {
        if let cached = cache.object(forKey: id as NSUUID) {
            return cached
        }
        if missingIDs.contains(id) {
            return nil
        }
        let path = url(for: id)
        guard let data = try? Data(contentsOf: path), let img = UIImage(data: data) else {
            missingIDs.insert(id)
            return nil
        }
        cache.setObject(img, forKey: id as NSUUID)
        return img
    }

    func save(_ image: UIImage?, for id: UUID) {
        let path = url(for: id)
        if let image, let jpeg = image.jpegData(compressionQuality: 0.82) {
            try? FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? jpeg.write(to: path, options: [.atomic])
            cache.setObject(image, forKey: id as NSUUID)
            missingIDs.remove(id)
        } else {
            try? FileManager.default.removeItem(at: path)
            cache.removeObject(forKey: id as NSUUID)
            missingIDs.insert(id)
        }
        revision = UUID()
    }

    static func englishHeadline(for muscleTag: String) -> (line1: String, line2: String) {
        let tag = muscleTag.trimmingCharacters(in: .whitespacesAndNewlines)
        // #5 多部位训练包：按组合给封面大字，不再只取第一个部位。
        let parts = BojiPlanPackEngine.muscleParts(tag)
        if parts.count >= 2 {
            let joined = parts.joined()
            let push = joined.contains("胸") || joined.contains("肩")
            let pull = joined.contains("背")
            let lower = joined.contains("腿") || joined.contains("臀")
            if lower && !push && !pull { return ("Lower", "Power") }
            if push && pull && !lower { return ("Upper", "Body") }
            if push && !pull && !lower { return ("Upper", "Push") }
            if pull && !push && !lower { return ("Back &", "Pull") }
            return ("Full", "Body")
        }
        if tag.contains("胸") { return ("Upper", "Push") }
        if tag.contains("背") { return ("Back &", "Pull") }
        if tag.contains("肩") { return ("Sculpt", "Shoulders") }
        if tag.contains("臂") || tag.contains("二头") || tag.contains("三头") { return ("Arm", "Flow") }
        if tag.contains("臀") && tag.contains("腿") { return ("Lower", "Power") }
        if tag.contains("腿") { return ("Leg", "Ritual") }
        if tag.contains("臀") { return ("Glute", "Sculpt") }
        if tag.contains("核心") || tag.contains("腹") { return ("Core", "Balance") }
        if tag.contains("全身") { return ("Full", "Body") }
        return ("Daily", "Ritual")
    }

    static func editorialPalette(for muscleTag: String) -> (top: Color, bottom: Color, accent: Color) {
        let tag = muscleTag.trimmingCharacters(in: .whitespacesAndNewlines)
        if tag.contains("胸") { return (Color(red: 0.965, green: 0.955, blue: 0.935), Color(red: 0.915, green: 0.900, blue: 0.875), Color(red: 0.24, green: 0.22, blue: 0.20)) }
        if tag.contains("背") { return (Color(red: 0.945, green: 0.960, blue: 0.952), Color(red: 0.885, green: 0.915, blue: 0.902), Color(red: 0.14, green: 0.30, blue: 0.24)) }
        if tag.contains("腿") || tag.contains("臀") { return (Color(red: 0.960, green: 0.948, blue: 0.935), Color(red: 0.910, green: 0.885, blue: 0.860), Color(red: 0.32, green: 0.22, blue: 0.16)) }
        if tag.contains("肩") || tag.contains("臂") { return (Color(red: 0.950, green: 0.952, blue: 0.968), Color(red: 0.895, green: 0.900, blue: 0.930), Color(red: 0.20, green: 0.22, blue: 0.32)) }
        if tag.contains("核心") { return (Color(red: 0.942, green: 0.958, blue: 0.962), Color(red: 0.885, green: 0.912, blue: 0.922), Color(red: 0.14, green: 0.27, blue: 0.32)) }
        return (Color(red: 0.962, green: 0.956, blue: 0.944), Color(red: 0.915, green: 0.906, blue: 0.890), Color(red: 0.18, green: 0.18, blue: 0.19))
    }
}

@MainActor
final class BojiCoverGyroMotion: ObservableObject {
    static let shared = BojiCoverGyroMotion()
    @Published private(set) var roll: Double = 0
    @Published private(set) var pitch: Double = 0
    private let manager = CMMotionManager()
    private var activeCount = 0

    func retain() {
        activeCount += 1
        guard activeCount == 1, manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        manager.deviceMotionUpdateInterval = 1.0 / 30.0
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let att = motion?.attitude else { return }
            let clampedRoll = max(-0.42, min(0.42, att.roll))
            let clampedPitch = max(-0.42, min(0.42, att.pitch - 0.65))
            self.roll = self.roll * 0.82 + clampedRoll * 0.18
            self.pitch = self.pitch * 0.82 + clampedPitch * 0.18
        }
    }

    func release() {
        activeCount = max(0, activeCount - 1)
        if activeCount == 0, manager.isDeviceMotionActive {
            manager.stopDeviceMotionUpdates()
            roll = 0
            pitch = 0
        }
    }
}

struct BojiPackCoverArtworkView: View {
    let packID: UUID
    let title: String
    let muscleTag: String
    var actionCount: Int? = nil
    var compact: Bool = false
    var previewImage: UIImage? = nil
    var interactiveTilt: Bool = false
    /// BUILD183 #10：海报封面用的肌群组数、时长、是否官方包（可选；不给时按部位标签示意）。
    var muscleSets: [String: Int]? = nil
    var minutes: Int? = nil
    var isPreset = false
    var coverStyle: BojiPackCoverStyle? = nil

    var body: some View {
        if interactiveTilt {
            BojiPackCoverTiltHost(
                packID: packID,
                title: title,
                muscleTag: muscleTag,
                actionCount: actionCount,
                compact: compact,
                previewImage: previewImage,
                muscleSets: muscleSets,
                minutes: minutes,
                isPreset: isPreset,
                coverStyle: coverStyle
            )
        } else {
            BojiPackCoverArtworkContent(
                packID: packID,
                title: title,
                muscleTag: muscleTag,
                actionCount: actionCount,
                compact: compact,
                previewImage: previewImage,
                tiltX: 0,
                tiltY: 0,
                muscleSets: muscleSets,
                minutes: minutes,
                isPreset: isPreset,
                coverStyle: coverStyle
            )
        }
    }
}

private struct BojiPackCoverTiltHost: View {
    let packID: UUID
    let title: String
    let muscleTag: String
    let actionCount: Int?
    let compact: Bool
    let previewImage: UIImage?
    var muscleSets: [String: Int]? = nil
    var minutes: Int? = nil
    var isPreset = false
    var coverStyle: BojiPackCoverStyle? = nil
    @ObservedObject private var gyro = BojiCoverGyroMotion.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let tx = reduceMotion ? 0 : gyro.roll
        let ty = reduceMotion ? 0 : gyro.pitch
        BojiPackCoverArtworkContent(
            packID: packID,
            title: title,
            muscleTag: muscleTag,
            actionCount: actionCount,
            compact: compact,
            previewImage: previewImage,
            tiltX: tx,
            tiltY: ty,
            muscleSets: muscleSets,
            minutes: minutes,
            isPreset: isPreset,
            coverStyle: coverStyle
        )
        // BUILD183 #10：倾斜只在编辑页的大封面上保留，幅度减半。
        .rotation3DEffect(.degrees(tx * 4), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
        .rotation3DEffect(.degrees(-ty * 2.5), axis: (x: 1, y: 0, z: 0), perspective: 0.6)
        .onAppear { gyro.retain() }
        .onDisappear { gyro.release() }
    }
}

private struct BojiPackCoverArtworkContent: View {
    let packID: UUID
    let title: String
    let muscleTag: String
    let actionCount: Int?
    let compact: Bool
    let previewImage: UIImage?
    let tiltX: Double
    let tiltY: Double
    var muscleSets: [String: Int]? = nil
    var minutes: Int? = nil
    var isPreset = false
    var coverStyle: BojiPackCoverStyle? = nil
    @ObservedObject private var coverStore = BojiPackCoverStore.shared

    private var customImage: UIImage? {
        _ = coverStore.revision
        return previewImage ?? coverStore.image(for: packID)
    }

    // BUILD183 #10：默认封面换成「海报」规则（BojiPackPoster183.swift）。原来的渐变 + 珠光流光 + 英文花体去掉。
    // 外框不再固定 3:4：调用方给多大就铺多大（海报按宽度排字，超出部分居中裁掉）。
    var body: some View {
        GeometryReader { geo in
            BojiPackPoster(
                packID: packID,
                title: title,
                muscleTag: muscleTag,
                muscleSets: muscleSets,
                moves: actionCount,
                minutes: minutes,
                isPreset: isPreset,
                photo: customImage,
                style: coverStyle
            )
            .frame(width: max(geo.size.width, geo.size.height * 0.75))
            .offset(x: CGFloat(tiltX * 6), y: CGFloat(tiltY * 4))
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
    }
}

// MARK: - Plan pack editor

struct BojiPlanPackEditor: View {
    let template: ManualPlanTemplate?
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.bojiTheme) private var theme
    @State private var draftID = UUID()
    /// BUILD189 #1：封面风格草稿，保存训练包时一起存。
    @State private var coverStyle: BojiPackCoverStyle = BojiPackCoverStyleStore.defaultStyle
    @State private var title = ""
    @State private var muscleTag = "胸"
    @State private var movements: [ManualPlanMovement] = []
    @State private var showLibraryPicker = false
    @State private var librarySelection: [LibraryExercise] = []
    @State private var errorMessage: String?
    @State private var coverPhotoItem: PhotosPickerItem?
    @State private var pendingCoverImage: UIImage?
    @State private var didClearCover = false
    /// #6：正在「组数与重量」里调整的动作。
    @State private var tuningMovementID: UUID?
    /// #4：名称输入框焦点，用于键盘「完成」/ 回车 / 点空白 / 下滑统一收起。
    @FocusState private var titleFocused: Bool
    /// BUILD178f #2：保存时哪一项没填。原来只在页面最底部用小号红字提示，用户看不到。
    @State private var missingField: BojiPackMissingField?
    @State private var shakeTrigger: CGFloat = 0

    private let muscleSuggestions = ["胸", "背", "肩", "手臂", "腿", "臀", "核心", "全身"]

    /// #5：「主要练哪儿」支持多选；仍存成一个字符串（用「·」连接），旧数据单值完全兼容，
    /// 训练包列表的部位筛选用 contains 判断，多部位训练包在每个所含部位下都能被筛到。
    private var selectedMuscles: [String] { BojiPlanPackEngine.muscleParts(muscleTag) }
    private func toggleMuscle(_ tag: String) {
        var parts = selectedMuscles.filter { $0 != "综合" }
        if tag == "全身" {
            parts = parts == ["全身"] ? [] : ["全身"]
        } else {
            parts.removeAll { $0 == "全身" || $0 == "综合" }
            if let i = parts.firstIndex(of: tag) { parts.remove(at: i) } else { parts.append(tag) }
        }
        // 按固定部位顺序保存，避免「肩·胸」「胸·肩」两种写法。
        let ordered = muscleSuggestions.filter { parts.contains($0) } + parts.filter { !muscleSuggestions.contains($0) }
        muscleTag = ordered.isEmpty ? "综合" : ordered.joined(separator: "、")
    }
    private let restSuggestions = [0, 30, 60, 90, 120, 180]

    // BUILD183 #10：动作一行一个：点数字原地展开组数 / 次数 / 重量 / 休息的胶囊步进器，长按拖动排序、左滑删除。
    @State private var expandedMovementID: UUID?

    private var posterSets: [String: Int] {
        var sets: [String: Int] = [:]
        for movement in movements { sets[movement.muscle, default: 0] += max(1, movement.effectiveSets.count) }
        return sets
    }

    private var posterMinutes: Int {
        WorkoutDurationEstimate.minutes(movements: movements, defaultRest: UserDefaults.standard.object(forKey: "training.rest.seconds") as? Int ?? 60)
    }

    private var hasCustomCover: Bool {
        pendingCoverImage != nil || (!didClearCover && BojiPackCoverStore.shared.image(for: draftID) != nil)
    }

    /// 人形图用的部位名（腿 / 臀 合成「臀腿」）。
    private var bodyPickerSelection: Set<String> {
        var set = Set(selectedMuscles)
        if set.contains("腿") || set.contains("臀") { set.insert("臀腿") }
        return set
    }

    private func toggleBodyPart(_ name: String) {
        titleFocused = false
        if name == "臀腿" {
            let on = selectedMuscles.contains("腿") || selectedMuscles.contains("臀")
            if on {
                if selectedMuscles.contains("腿") { toggleMuscle("腿") }
                if selectedMuscles.contains("臀") { toggleMuscle("臀") }
            } else {
                toggleMuscle("腿"); toggleMuscle("臀")
            }
        } else {
            toggleMuscle(name)
        }
    }

    /// BUILD185 #10：「练哪里」默认收成一行，点开才是人形图。
    @State private var showBodyPicker = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // BUILD185 #10：原来从上到下是大海报 → 人形肌群图 → 动作，动作要滚两屏才看得到。
    // 现在：顶部一行 = 72pt 小封面（实时更新）+ 名字；「练哪里」收成一行胶囊；动作清单紧接在下面；
    // 底部固定一个「+ 加入动作」，永远看得到。页面跟随系统浅色 / 深色（原来写死深墨色）。
    var body: some View {
        ClubNavigationStack132 {
            List {
                headerSection
                    .listRowInsets(EdgeInsets(top: 8, leading: 20, bottom: 8, trailing: 20))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                // BUILD191 #14：「公开到训练包市场」已下线：训练包市场并进了计划广场，分享统一走「分享」按钮。
                focusSection
                    .listRowInsets(EdgeInsets(top: 4, leading: 20, bottom: 12, trailing: 20))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                Section {
                    if movements.isEmpty {
                        Text("还没有动作，点下面的「加入动作」")
                            .font(.system(size: 14))
                            .foregroundStyle(BojiColor.textSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 28)
                            .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .strokeBorder(Color.red.opacity(missingField == .movements ? 0.8 : 0), lineWidth: 1.5)
                            }
                            .modifier(BojiShakeEffect(animatableData: missingField == .movements ? shakeTrigger : 0))
                            .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    } else {
                        ForEach(Array(movements.enumerated()), id: \.element.id) { index, movement in
                            movementRow(index: index, movement: movement)
                                .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))
                                .listRowBackground(Color.clear)
                                .listRowSeparatorTint(BojiColor.divider)
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button(role: .destructive) {
                                        withAnimation { movements.removeAll { $0.id == movement.id } }
                                        BojiHaptics.warning()
                                    } label: { Label("删除", systemImage: "trash") }
                                }
                        }
                        .onMove { from, to in
                            movements.move(fromOffsets: from, toOffset: to)
                            BojiHaptics.selection()
                        }
                    }
                } header: {
                    HStack(alignment: .firstTextBaseline) {
                        Text("动作")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                        if !movements.isEmpty {
                            Text("\(movements.count) 个，约 \(posterMinutes) 分钟")
                                .font(.system(size: 13))
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                        Spacer()
                    }
                    .textCase(nil)
                    .padding(.horizontal, 4)
                    .id(BojiPackMissingField.movements)
                } footer: {
                    if missingField == .movements {
                        BojiInlineFieldError(text: "至少加一个动作")
                    } else if !movements.isEmpty {
                        Text("点数字改组数和重量，按住拖动排序")
                            .font(.system(size: 12))
                            .foregroundStyle(BojiColor.textTertiary)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Color.appBackground.ignoresSafeArea())
            .scrollDismissesKeyboard(.interactively)
            // 其他保存失败（网络 / 存储）放在顶部横幅。
            .safeAreaInset(edge: .top, spacing: 0) {
                if let errorMessage, missingField == nil {
                    BojiInlineFieldError(text: errorMessage, banner: true)
                        .padding(.horizontal, 16).padding(.top, 6)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            // 底部固定的「+ 加入动作」：不管滚到哪都看得到。
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Button {
                    titleFocused = false
                    librarySelection = []
                    showLibraryPicker = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus")
                        Text("加入动作")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .large, fillsWidth: true))
                .padding(.horizontal, 20)
                .padding(.top, 10)
                .padding(.bottom, 8)
                .background(.regularMaterial)
                .accessibilityIdentifier("pack-add-movement")
            }
            .navigationTitle(template == nil ? "训练包制作台" : "编辑训练包")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // BUILD197-v13-fix：原来无条件显示「取消」，这个页面被 push（不是 sheet）进来时，
                // 系统已经有真正的返回箭头，「取消」又做一样的事，左上角两个按钮。
                // 换成 SheetOnlyDismissButton：它会看这个页面是不是被 push 的（clubPushed132），
                // push 进来时自动不显示，只有真的以 sheet 弹出时才显示「取消」。
                ToolbarItem(placement: .cancellationAction) {
                    SheetOnlyDismissButton(title: "取消")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { titleFocused = false; save() }
                        .fontWeight(.semibold)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { titleFocused = false }
                }
            }
            // 金字塔组（每组重量不同）还是用原来的逐组调整页。
            .sheet(item: Binding(get: { tuningMovementID.map { BojiIdentifiedUUID(id: $0) } }, set: { tuningMovementID = $0?.id })) { start in
                BojiPackMovementTuner(movements: $movements, initialID: start.id)
            }
            .fullScreenCover(isPresented: $showLibraryPicker) {
                NavigationStack {
                    ExerciseLibraryView(
                        date: Date(),
                        selectionAction: { libraryItem in
                            BojiHaptics.selection()
                            if let idx = librarySelection.firstIndex(where: { $0.id == libraryItem.id }) {
                                librarySelection.remove(at: idx)
                            } else if movements.count + librarySelection.count < 30 {
                                librarySelection.append(libraryItem)
                            }
                        },
                        selectedIDs: Set(librarySelection.map(\.id)),
                        // BUILD183 #16：用动作库自己的底部托盘提交（原来这里另画了一条底栏）。
                        trayCommit: B183LibraryCommit(title: "添加 \(librarySelection.count) 个") {
                            for item in librarySelection { addFromLibrary(item) }
                            librarySelection = []
                            showLibraryPicker = false
                        },
                        added: {}
                    )
                    .navigationTitle("选择动作")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭") { showLibraryPicker = false }
                        }
                    }
                }
            }
            .bojiOnChange(of: coverPhotoItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let img = UIImage(data: data) {
                        await MainActor.run {
                            pendingCoverImage = img
                            didClearCover = false
                        }
                    }
                }
            }
            .onAppear {
                if let template {
                    draftID = template.id
                    coverStyle = BojiPackCoverStyleStore.shared.style(for: template.id)
                    title = template.draft.title
                    muscleTag = template.draft.planIntent ?? "综合"
                    movements = BojiPlanPackEngine.movements(from: template)
                }
            }
            .clubKeyboardDone()
        }
    }

    // MARK: 顶部：小封面 + 名字

    // MARK: BUILD190 制作台
    // 原来是 72pt 小封面 + 一行小字按钮，换风格要看三张 60pt 小样，改了什么根本看不出来。
    // 现在：顶部三步进度（起名 → 练哪里 → 加动作）；中间一块「切割垫」台面，上面摆一张实时出片的大封面，
    // 右下角两个圆按钮换照片 / 还原；封面下面一排风格胶囊，点一下大封面直接换；再下面是居中的大号名字。
    // 开了「减弱动态效果」时，封面不倾斜、不弹，只做淡入淡出。

    private var headerSection: some View {
        VStack(spacing: 16) {
            workbenchSteps
            ZStack(alignment: .bottomTrailing) {
                BojiPackCoverArtworkView(
                    packID: draftID,
                    title: title.isEmpty ? "训练包" : title,
                    muscleTag: muscleTag,
                    actionCount: movements.isEmpty ? nil : movements.count,
                    compact: true,
                    previewImage: didClearCover ? nil : pendingCoverImage,
                    interactiveTilt: false,
                    muscleSets: posterSets,
                    minutes: movements.isEmpty ? nil : posterMinutes,
                    isPreset: false,
                    coverStyle: coverStyle
                )
                .frame(width: 168, height: 224)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(BojiColor.outline, lineWidth: 0.5))
                .shadow(color: .black.opacity(0.18), radius: 16, y: 10)
                .rotationEffect(.degrees(reduceMotion ? 0 : -2))
                .id(hasCustomCover ? "photo" : coverStyle.rawValue)
                .transition(reduceMotion ? .opacity : .asymmetric(insertion: .scale(scale: 0.9).combined(with: .opacity), removal: .opacity))
                .accessibilityLabel("封面预览")
                coverButtons
                    .offset(x: 14, y: 12)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 4)
            .animation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.7), value: coverStyle)
            .animation(.easeInOut(duration: 0.2), value: hasCustomCover)
            if !hasCustomCover { coverStyleStrip }
            nameField
        }
        .padding(.vertical, 18)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
        .background(BojiWorkbenchMat190())
    }

    /// 三步进度：做完的一步变实心并打勾。
    private var workbenchSteps: some View {
        let done = [
            !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            !selectedMuscles.filter { $0 != "综合" }.isEmpty,
            !movements.isEmpty
        ]
        let names = ["起名", "练哪里", "加动作"]
        return HStack(spacing: 6) {
            ForEach(0..<3, id: \.self) { i in
                HStack(spacing: 5) {
                    ZStack {
                        Circle().fill(done[i] ? BojiColor.inkPrimary : Color.primary.opacity(0.08))
                        if done[i] {
                            Image(systemName: "checkmark")
                                .font(.system(size: 9, weight: .heavy))
                                .foregroundStyle(BojiColor.invertedInk)
                                .transition(.scale.combined(with: .opacity))
                        } else {
                            Text(String(i + 1))
                                .font(.system(size: 10, weight: .bold).monospacedDigit())
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                    }
                    .frame(width: 18, height: 18)
                    Text(names[i])
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(done[i] ? BojiColor.textPrimary : BojiColor.textTertiary)
                }
                if i < 2 {
                    Capsule()
                        .fill(done[i] ? BojiColor.inkPrimary.opacity(0.5) : Color.primary.opacity(0.08))
                        .frame(height: 2)
                        .frame(maxWidth: 28)
                }
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: done)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("已完成 " + String(done.filter { $0 }.count) + " 步，共 3 步")
    }

    /// 大封面右下角：换照片 / 还原默认封面。
    private var coverButtons: some View {
        HStack(spacing: 8) {
            if hasCustomCover {
                Button {
                    pendingCoverImage = nil
                    didClearCover = true
                    BojiHaptics.tick()
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 13, weight: .bold))
                        .frame(width: 36, height: 36)
                        .background(.regularMaterial, in: Circle())
                }
                .buttonStyle(.bojiTap)
                .accessibilityLabel("用默认封面")
            }
            PhotosPicker(selection: $coverPhotoItem, matching: .images) {
                Image(systemName: hasCustomCover ? "photo.on.rectangle" : "camera.fill")
                    .font(.system(size: 13, weight: .bold))
                    .frame(width: 36, height: 36)
                    .background(.regularMaterial, in: Circle())
            }
            .buttonStyle(.bojiTap)
            .accessibilityLabel(hasCustomCover ? "换照片" : "用照片做封面")
        }
        .foregroundStyle(BojiColor.textPrimary)
        .shadow(color: .black.opacity(0.12), radius: 4, y: 2)
    }

    /// 风格选择：BUILD191 #15：每种风格都用当前这个包实时渲染一张小样（原来只有文字胶囊，看不出区别）。
    /// 点一下，上面的大封面马上换。
    private var coverStyleStrip: some View {
        HStack(alignment: .top, spacing: 14) {
            ForEach(BojiPackCoverStyle.allCases) { option in
                let selected = coverStyle == option
                Button {
                    guard !selected else { return }
                    BojiHaptics.selection()
                    coverStyle = option
                } label: {
                    VStack(spacing: 6) {
                        BojiPackPoster(
                            packID: draftID,
                            title: title.isEmpty ? "训练包" : title,
                            muscleTag: muscleTag,
                            muscleSets: posterSets,
                            moves: movements.isEmpty ? nil : movements.count,
                            minutes: movements.isEmpty ? nil : posterMinutes,
                            style: option
                        )
                        .frame(width: 58)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(selected ? BojiColor.textPrimary : BojiColor.outline, lineWidth: selected ? 2 : 0.5)
                        )
                        .scaleEffect(selected ? 1.04 : 1)
                        .shadow(color: .black.opacity(selected ? 0.16 : 0.06), radius: selected ? 8 : 3, y: selected ? 4 : 1)
                        Text(option.title)
                            .font(.system(size: 12, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? BojiColor.textPrimary : BojiColor.textSecondary)
                    }
                }
                .buttonStyle(.bojiTap)
                .accessibilityLabel("封面风格 " + option.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: coverStyle)
    }

    private var nameField: some View {
        VStack(spacing: 6) {
            TextField("", text: $title, prompt: Text("给这个训练包起个名字").foregroundColor(BojiColor.textTertiary))
                .focused($titleFocused)
                .submitLabel(.done)
                .onSubmit { titleFocused = false }
                .multilineTextAlignment(.center)
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(BojiColor.textPrimary)
                .padding(.vertical, 6)
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(missingField == .name ? Color.red.opacity(0.85) : BojiColor.textPrimary.opacity(titleFocused ? 0.4 : 0.12))
                        .frame(height: missingField == .name ? 1.5 : 0.6)
                }
                .modifier(BojiShakeEffect(animatableData: missingField == .name ? shakeTrigger : 0))
                .bojiOnChange(of: title) { _, value in
                    if missingField == .name, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        withAnimation(.bojiSnappy) { missingField = nil; errorMessage = nil }
                    }
                }
                .id(BojiPackMissingField.name)
            if missingField == .name {
                BojiInlineFieldError(text: "先起个名字")
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.horizontal, 8)
    }

    // MARK: 练哪里（BUILD190：一排部位胶囊直接点，人形图收在右边按钮里）

    private var focusSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("练哪里")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                Spacer(minLength: 8)
                Button {
                    titleFocused = false
                    BojiHaptics.tick()
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.28)) { showBodyPicker.toggle() }
                } label: {
                    Label(showBodyPicker ? "收起" : "人形图", systemImage: showBodyPicker ? "chevron.up" : "figure.arms.open")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(BojiColor.textSecondary)
                }
                .buttonStyle(.bojiTap)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(muscleSuggestions, id: \.self) { tag in
                        let on = selectedMuscles.contains(tag)
                        Button {
                            titleFocused = false
                            BojiHaptics.selection()
                            toggleMuscle(tag)
                        } label: {
                            Text(tag)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(on ? BojiColor.actionBlue : BojiColor.textPrimary)
                                .padding(.horizontal, 16)
                                .frame(height: 36)
                                .background(on ? BojiColor.actionBlue.opacity(0.13) : BojiColor.cardSurface, in: Capsule())
                                .overlay(Capsule().strokeBorder(on ? BojiColor.actionBlue.opacity(0.32) : BojiColor.outline, lineWidth: on ? 0.9 : 0.5))
                        }
                        .buttonStyle(.bojiTap)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(.vertical, 2)
            }
            .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: muscleTag)
            if showBodyPicker {
                B182FocusBodyPicker(selected: bodyPickerSelection) { name in toggleBodyPart(name) }
                    .frame(maxWidth: .infinity)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    // MARK: 动作行（点数字原地展开步进器）

    private func movementRow(index: Int, movement: ManualPlanMovement) -> some View {
        let expanded = expandedMovementID == movement.id
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Text("\(index + 1)")
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(BojiColor.textTertiary)
                    .frame(width: 20, alignment: .leading)
                BojiExerciseThumb(exercise: Exercise(name: movement.name, muscle: movement.muscle, sets: [], libraryID: movement.libraryID, libraryQuery: movement.query, customExerciseID: movement.customID), side: 40)
                VStack(alignment: .leading, spacing: 3) {
                    Text(movement.name)
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .lineLimit(1)
                    Button {
                        BojiHaptics.tick()
                        if movement.individualSets != nil {
                            tuningMovementID = movement.id
                        } else {
                            withAnimation(.snappy(duration: 0.28)) { expandedMovementID = expanded ? nil : movement.id }
                        }
                    } label: {
                        Text(BojiPackMovementTuner.summary(movement))
                            .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(expanded ? BojiColor.textPrimary : BojiColor.textSecondary)
                            .lineLimit(1)
                            .padding(.vertical, 2)
                            .overlay(alignment: .bottom) {
                                Rectangle().fill(BojiColor.textPrimary.opacity(0.25)).frame(height: 0.6)
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(movement.individualSets != nil ? "打开逐组调整" : "展开调整组数和重量")
                }
                Spacer(minLength: 6)
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(BojiColor.textTertiary)
                    .accessibilityHidden(true)
            }
            if expanded, let i = movements.firstIndex(where: { $0.id == movement.id }) {
                VStack(spacing: 10) {
                    HStack(spacing: 10) {
                        B183StepperCapsule(title: "组", value: Binding(get: { Double(movements[i].count) }, set: { movements[i].count = Int($0) }), step: 1, range: 1...20, decimals: 0)
                        if movements[i].unit == "秒" {
                            B183StepperCapsule(title: "秒", value: Binding(get: { Double(movements[i].seconds) }, set: { movements[i].seconds = Int($0) }), step: 5, range: 5...600, decimals: 0)
                        } else {
                            B183StepperCapsule(title: "次", value: Binding(get: { Double(movements[i].reps) }, set: { movements[i].reps = Int($0) }), step: 1, range: 1...100, decimals: 0)
                        }
                    }
                    HStack(spacing: 10) {
                        B183StepperCapsule(title: "kg", value: Binding(get: { movements[i].weight }, set: { movements[i].weight = $0 }), step: 2.5, range: 0...500, decimals: 1)
                        B183StepperCapsule(title: "休 秒", value: Binding(get: { Double(movements[i].restSeconds ?? 90) }, set: { movements[i].restSeconds = Int($0) }), step: 15, range: 0...600, decimals: 0)
                    }
                }
                .padding(.leading, 32)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .contextMenu {
            if movement.individualSets != nil {
                Button { tuningMovementID = movement.id } label: { Label("逐组调整", systemImage: "slider.horizontal.3") }
            }
            Button(role: .destructive) {
                movements.removeAll { $0.id == movement.id }
                BojiHaptics.warning()
            } label: { Label("移除这个动作", systemImage: "trash") }
        }
    }

    private func addFromLibrary(_ item: LibraryExercise) {
        let isTimed = item.suggestedRecordingUnit == "秒" || item.trainingTypeZH == "有氧" || item.displayName.contains("支撑")
        let m = ManualPlanMovement(
            name: item.displayName,
            muscle: item.muscleLabel.isEmpty ? "综合" : item.muscleLabel,
            query: item.displayName,
            libraryID: item.id,
            customID: item.customID,
            unit: isTimed ? "秒" : "次",
            count: 3,
            weight: 0,
            reps: isTimed ? 1 : 10,
            seconds: isTimed ? 30 : 30,
            restSeconds: isTimed ? 30 : 90
        )
        movements.append(m)
        if missingField == .movements { missingField = nil }
        BojiHaptics.tick()
    }

    /// 标红缺的那一项、滚动过去、抖一下并震动；名字没填时直接弹出键盘。
    private func flagMissing(_ field: BojiPackMissingField) {
        BojiHaptics.warning()
        withAnimation(.bojiSnappy) {
            missingField = field
            errorMessage = nil
        }
        withAnimation(.linear(duration: 0.42)) { shakeTrigger += 1 }
        if field == .name {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { titleFocused = true }
        }
    }

    private func save() {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            flagMissing(.name)
            return
        }
        guard !movements.isEmpty else {
            flagMissing(.movements)
            return
        }
        missingField = nil
        if let template {
            let updated = BojiPlanPackEngine.replacingMovements(template, movements: movements, title: trimmedTitle, muscleTag: muscleTag)
            if store.saveSyncedPlanTemplate(updated) {
                BojiPackCoverStyleStore.shared.set(coverStyle, for: updated.id)
                if didClearCover {
                    BojiPackCoverStore.shared.save(nil, for: updated.id)
                } else if let pendingCoverImage {
                    BojiPackCoverStore.shared.save(pendingCoverImage, for: updated.id)
                }
                BojiHaptics.success()
                dismiss()
            } else {
                errorMessage = store.takeMessage(fallback: "保存训练包失败，请重试")
            }
        } else {
            let bp = BojiPlanPackBlueprint(
                stableID: draftID,
                name: trimmedTitle,
                muscleTag: muscleTag.isEmpty ? "综合" : muscleTag,
                systemPreset: false,
                movements: movements
            )
            let created = BojiPlanPackEngine.template(from: bp)
            if store.saveSyncedPlanTemplate(created) {
                BojiPackCoverStyleStore.shared.set(coverStyle, for: created.id)
                if let pendingCoverImage, !didClearCover {
                    BojiPackCoverStore.shared.save(pendingCoverImage, for: created.id)
                }
                BojiHaptics.success()
                dismiss()
            } else {
                errorMessage = store.takeMessage(fallback: "新建训练包失败，请重试")
            }
        }
    }
}

// MARK: - Theme settings, memorial, more settings

struct BojiThemeSettingsView: View {
    @Environment(\.bojiTheme) private var palette

    @AppStorage(BojiStageStorage.key) private var stageRaw = ""
    @State private var showCanvasEditor = false
    @State private var canvasPhoto: PhotosPickerItem?
    /// BUILD187 #1：选好的照片先带进全屏编辑页调构图，点「设为壁纸」才写入（原来选完立刻替换了首页）。
    @State private var canvasDraftImage: UIImage?
    private var currentStage: BojiStageMode { BojiStageStorage.resolve(stageRaw) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("首页舞台")
                        .font(.system(size: 30, weight: .heavy))
                        .foregroundStyle(BojiColor.textPrimary)
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(BojiStageMode.allCases) { mode in
                            stageCard(mode)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                }

                Group {
                    if currentStage == .canvas {
                        canvasRow
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                .padding(.horizontal, 20)
                .animation(.snappy(duration: 0.3), value: currentStage)

                Text("首页左右滑只在常驻舞台之间切换；点首页页码点旁的小方格，可以钉住、排序和打开智能切换。")
                    .font(.footnote)
                    .foregroundStyle(BojiColor.textTertiary)
                    .padding(.horizontal, 20)
                    .padding(.top, 4)
            }
            .padding(.bottom, 36)
        }
        .background(Color.appBackground.ignoresSafeArea())
        .navigationTitle("首页舞台")
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: $showCanvasEditor, onDismiss: { canvasDraftImage = nil }) {
            BojiCanvasFullEditor(store: BojiCanvasStore.shared, palette: palette, initialImage: canvasDraftImage) {
                BojiStagePins.ensurePinned(.canvas)
                stageRaw = BojiStageMode.canvas.rawValue
            }
        }
        .bojiOnChange(of: canvasPhoto) { _, item in
            guard let item else { return }
            Task { @MainActor in
                defer { canvasPhoto = nil }
                guard let data = try? await item.loadTransferable(type: Data.self),
                      let image = await ClubImage.preview(data, pixels: 2400) else { return }
                canvasDraftImage = image
                showCanvasEditor = true
            }
        }
    }

    // MARK: 舞台卡（约 108 × 190 的首页上半屏缩略图）

    private func stageCard(_ mode: BojiStageMode) -> some View {
        let on = currentStage == mode
        return Button {
            guard !on else { return }
            BojiHaptics.selection()
            BojiStagePins.ensurePinned(mode)
            withAnimation(.snappy(duration: 0.3)) { stageRaw = mode.rawValue }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                BojiStageThumbnail(mode: mode, palette: palette)
                    .frame(width: 108, height: 190)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(on ? BojiColor.textPrimary : BojiColor.borderHairline, lineWidth: on ? 2 : 0.6)
                    }
                    .overlay(alignment: .topTrailing) {
                        if on {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 20))
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, BojiColor.textPrimary)
                                .padding(7)
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                    .scaleEffect(on ? 1.04 : 1, anchor: .bottom)
                    .shadow(color: .black.opacity(on ? 0.16 : 0.05), radius: on ? 14 : 6, y: on ? 8 : 3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(mode.title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                    Text(mode.subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(BojiColor.textSecondary)
                        .lineLimit(1)
                }
                .frame(width: 108, alignment: .leading)
            }
            .animation(.spring(response: 0.32, dampingFraction: 0.8), value: on)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(mode.title)，\(mode.subtitle)")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: 我的画面：更换照片 / 编辑画面

    private var canvasRow: some View {
        HStack(spacing: 10) {
            PhotosPicker(selection: $canvasPhoto, matching: .images) {
                Label(BojiCanvasStore.shared.hasImage ? "更换照片" : "选一张照片", systemImage: "photo")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .regular, fillsWidth: true))
            Button {
                BojiHaptics.tick()
                canvasDraftImage = nil
                showCanvasEditor = true
            } label: {
                Label("编辑画面", systemImage: "slider.horizontal.3")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .regular, fillsWidth: true))
        }
    }
}

struct BojiCompanionMemorialCard: View {
    var days: Int
    var workouts: Int
    @Environment(\.dismiss) private var dismiss
    @Environment(\.bojiTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    private let tiers = [1, 7, 30, 100, 365]

    private var nextTierNote: String {
        if let next = tiers.first(where: { days < $0 }) {
            let left = max(1, next - days)
            return "再过 \(left) 天解锁 \(next) 天里程碑"
        }
        return "已解锁全部年度里程碑"
    }

    /// 5 档等距轨道上的连续真实进度 [0, 1]（例如第 5 天处在 1→7 段的 4/6 处，而不是整段灰掉）。
    private var continuousTrackProgress: CGFloat {
        guard tiers.count >= 2 else { return 1 }
        if days <= tiers[0] { return 0 }
        if days >= tiers[tiers.count - 1] { return 1 }
        let segments = CGFloat(tiers.count - 1)
        for idx in 0..<(tiers.count - 1) {
            let lo = tiers[idx]
            let hi = tiers[idx + 1]
            if days < hi {
                let frac = CGFloat(days - lo) / CGFloat(max(1, hi - lo))
                return (CGFloat(idx) + frac) / segments
            }
        }
        return 1
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                BojiMascotMiniView(kind: theme.kind, size: 46)
                VStack(alignment: .leading, spacing: 3) {
                    Text(BojiCompanionMilestone.memorialTitle(days: days))
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                    Text("第 \(days) 天  \(nextTierNote)")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(BojiColor.textSecondary)
                }
                Spacer(minLength: 0)
            }

            Text(BojiCompanionMilestone.memorialDetail(days: days, workouts: workouts))
                .font(.subheadline)
                .foregroundStyle(BojiColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            // 5 列严格等宽 + 底层连续进度轨，圆点与连线几何居中对齐
            VStack(spacing: 8) {
                GeometryReader { geo in
                    let count = tiers.count
                    let colW = geo.size.width / CGFloat(count)
                    let startX = colW / 2
                    let trackW = max(0, geo.size.width - colW)
                    let fillW = trackW * (appeared ? continuousTrackProgress : 0)

                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(BojiColor.brandMist)
                            .frame(width: trackW, height: 3)
                            .offset(x: startX)

                        Capsule()
                            .fill(BojiSemantic.success)
                            .frame(width: fillW, height: 3)
                            .offset(x: startX)

                        HStack(spacing: 0) {
                            ForEach(Array(tiers.enumerated()), id: \.offset) { idx, tier in
                                let reached = days >= tier
                                let isNext = !reached && (idx == 0 || days >= tiers[idx - 1])
                                ZStack {
                                    Circle()
                                        .fill(reached ? BojiSemantic.success : BojiColor.cardSurface)
                                        .frame(width: 24, height: 24)
                                        .overlay(
                                            Circle()
                                                .strokeBorder(
                                                    reached ? Color.clear : (isNext ? BojiColor.textPrimary.opacity(0.35) : BojiColor.outline),
                                                    lineWidth: isNext ? 1.5 : 1
                                                )
                                        )
                                    if reached {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundStyle(.white)
                                    } else {
                                        Circle()
                                            .fill(isNext ? BojiColor.textPrimary.opacity(0.65) : BojiColor.textTertiary.opacity(0.35))
                                            .frame(width: 5.5, height: 5.5)
                                    }
                                }
                                .frame(maxWidth: .infinity)
                            }
                        }
                    }
                    .frame(height: 24)
                }
                .frame(height: 24)

                HStack(spacing: 0) {
                    ForEach(Array(tiers.enumerated()), id: \.offset) { idx, tier in
                        let reached = days >= tier
                        let isNext = !reached && (idx == 0 || days >= tiers[idx - 1])
                        Text("\(tier)天")
                            .font(.system(size: 11, weight: (reached || isNext) ? .semibold : .regular).monospacedDigit())
                            .foregroundStyle(reached ? BojiColor.textPrimary : (isNext ? BojiColor.textSecondary : BojiColor.textTertiary))
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 14)
            .bojiDS3Card(radius: BojiDS3.Radius.row)

            Button("好") { dismiss() }
                .buttonStyle(.bojiPrimary)
        }
        .padding(.horizontal, 20)
        .padding(.top, 24)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear {
            if reduceMotion {
                appeared = true
            } else {
                withAnimation(.spring(duration: 0.65, bounce: 0.12).delay(0.08)) {
                    appeared = true
                }
            }
        }
    }
}

/// BUILD178f #7 #8 #9：右上角齿轮进入的「设置」。
/// 原来「我的 → 通知」也进到这一页（叫「更多系统设置」），里面再点「通知与提醒」才是通知——套娃；
/// 会员、同步/缓存、账号在「我的」页已经各有一行，这里又各放了一遍。现在只放「我的」页没有的：
/// 通知、权限、隐私、反馈。
struct BojiMoreSettingsHub: View {
    var onAccount: () -> Void
    var onMeals: () -> Void = {}
    /// BUILD181：重看新手短片。
    @State private var playDayFilm = false

    var body: some View {
        List {
            Section {
                Button {
                    BojiHaptics.tick()
                    playDayFilm = true
                } label: {
                    AppListRow(symbol: "play.rectangle", title: "薄肌的一天", showsChevron: false) {
                        Text("55 秒")
                            .font(.system(size: ListMetrics.trailingFontSize))
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.bojiTapRow)
                .clubSettingsRowChrome()
                .listRowSeparator(.hidden)
            } footer: {
                Text("一分钟看懂怎么排训练、记饮食、收日报周报，以及手表和耳机能帮你做什么。")
            }

            Section {
                settingsLink("通知与提醒", icon: "bell.badge") {
                    NotificationSettingsView()
                }
                .clubSettingsRowDivider()
                settingsLink("权限管理", icon: "lock.shield") {
                    BojiPermissionsView()
                }
                .listRowSeparator(.hidden)
            } footer: {
                Text("权限管理里能看到相机、健康、定位等每一项的状态，并一键跳到系统设置。")
            }

            Section {
                settingsLink("隐私", icon: "hand.raised") {
                    AboutSettings132()
                }
                .clubSettingsRowDivider()
                settingsLink("意见反馈", icon: "bubble.left.and.bubble.right") {
                    MemberFeedbackHub128()
                }
                .listRowSeparator(.hidden)
            } footer: {
                Text("隐私里有隐私政策、用户协议、AI 服务说明、版本与备案信息。")
            }
        }
        .clubSettingsListChrome()
        .listRowSeparator(.hidden)
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .bojiDayFilm(trigger: $playDayFilm)
    }

    private func settingsLink<Dest: View>(_ title: String, icon: String, @ViewBuilder destination: () -> Dest) -> some View {
        NavigationLink {
            destination().clubPushDestination132().toolbar(.hidden, for: .tabBar)
        } label: {
            AppListRow(symbol: icon, title: title, showsChevron: false)
        }
        .clubSettingsRowChrome()
    }
}


// MARK: - #6 训练包「组数与重量」调整页
// 参考截图：左侧动作清单（长按拖动排序、左滑删除）+ 右侧当前动作的大号步进器与常用值胶囊，顶部一键套用常见方案。

struct BojiIdentifiedUUID: Identifiable { let id: UUID }

struct BojiPackMovementTuner: View {
    @Binding var movements: [ManualPlanMovement]
    let initialID: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var selectedID: UUID?
    @State private var weightText = ""
    @FocusState private var weightFocused: Bool
    @State private var appliedAllFeedback = 0

    private struct Preset: Identifiable {
        let id: String; let title: String; let sets: Int; let reps: Int; let rest: Int
        var detail: String { "\(sets) 组 × \(reps) 次  休息 \(BojiPackMovementTuner.restText(rest))" }
    }
    private let presets: [Preset] = [
        Preset(id: "hyp", title: "增肌", sets: 4, reps: 10, rest: 90),
        Preset(id: "hyp-heavy", title: "增肌、大重量", sets: 4, reps: 8, rest: 120),
        Preset(id: "str", title: "力量", sets: 5, reps: 5, rest: 180),
        Preset(id: "new", title: "新手", sets: 3, reps: 12, rest: 90),
        Preset(id: "end", title: "耐力塑形", sets: 3, reps: 15, rest: 45)
    ]
    private let repChoices = [5, 6, 8, 10, 12, 15, 20]
    private let secondChoices = [20, 30, 45, 60, 90]
    private let setChoices = [2, 3, 4, 5, 6]
    private let restChoices = [30, 45, 60, 90, 120, 180]

    static func restText(_ seconds: Int) -> String {
        if seconds < 60 { return "\(seconds) 秒" }
        return seconds % 60 == 0 ? "\(seconds / 60) 分钟" : "\(seconds / 60) 分 \(seconds % 60) 秒"
    }
    static func summary(_ m: ManualPlanMovement) -> String {
        // BUILD185 #8：不再用「·」拼接，也不写「不计时」这种说明。
        let main = m.unit == "秒" ? "\(m.count) 组 × \(m.seconds) 秒" : "\(m.count) 组 × \(m.reps) 次"
        let weight = m.unit == "秒" || m.weight <= 0 ? "" : "  \(m.weight.formatted(.number.precision(.fractionLength(0...2)))) kg"
        let rest = m.restSeconds.map { "  休息 \(restText($0))" } ?? ""
        return main + weight + rest
    }

    private var index: Int? { movements.firstIndex { $0.id == (selectedID ?? initialID) } }

    private func update(_ change: (inout ManualPlanMovement) -> Void) {
        guard let index else { return }
        // 手动改了组数/次数/重量，就不再沿用逐组单独设置的旧数据。
        movements[index].individualSets = nil
        change(&movements[index])
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                presetBar
                Divider().overlay(BojiColor.divider)
                HStack(alignment: .top, spacing: 0) {
                    movementList
                        .frame(width: 128)
                        .background(BojiColor.subtleSurface)
                    ScrollView {
                        if let index { detail(movements[index]) } else {
                            Text("请选择左侧的动作").font(.subheadline).foregroundStyle(BojiColor.textSecondary).padding(.top, 60)
                        }
                    }
                    .scrollDismissesKeyboard(.interactively)
                }
            }
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle("组数与重量")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { commitWeight(); dismiss() }.fontWeight(.semibold)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { commitWeight(); weightFocused = false }
                }
            }
            .clubSuccessFeedback("已套用到全部动作", trigger: appliedAllFeedback)
            .onAppear {
                selectedID = initialID
                syncWeightText()
            }
            .bojiOnChange(of: selectedID) { _, _ in syncWeightText() }
        }
        .presentationDetents([.large])
    }

    // 顶部：一键套用常见方案（作用于当前动作；长按套用到全部）
    private var presetBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Label("一键填入", systemImage: "wand.and.stars")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(BojiColor.textSecondary)
                ForEach(presets) { preset in
                    Button {
                        BojiHaptics.selection()
                        update { $0.unit = "次"; $0.count = preset.sets; $0.reps = preset.reps; $0.restSeconds = preset.rest }
                    } label: {
                        VStack(spacing: 2) {
                            Text(preset.title).font(.subheadline.weight(.semibold)).foregroundStyle(BojiColor.textPrimary)
                            Text(preset.detail).font(.caption2.monospacedDigit()).foregroundStyle(BojiColor.textSecondary)
                        }
                        .padding(.horizontal, 14)
                        .frame(height: 50)
                        .background(BojiColor.cardSurface, in: Capsule())
                    }
                    .buttonStyle(BojiPressableButtonStyle(scale: 0.96))
                    .contextMenu {
                        Button("套用到全部动作") {
                            for i in movements.indices where movements[i].unit == "次" {
                                movements[i].individualSets = nil
                                movements[i].count = preset.sets; movements[i].reps = preset.reps; movements[i].restSeconds = preset.rest
                            }
                            appliedAllFeedback &+= 1
                        }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }

    // 左侧：动作清单，长按拖动排序，左滑删除
    private var movementList: some View {
        List {
            Section {
                ForEach(movements) { m in
                    let on = m.id == (selectedID ?? initialID)
                    Button {
                        commitWeight()
                        BojiHaptics.selection()
                        selectedID = m.id
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(m.name)
                                .font(.system(size: 14, weight: on ? .bold : .medium))
                                .foregroundStyle(BojiColor.textPrimary)
                                .lineLimit(2)
                            Text(m.unit == "秒" ? "\(m.count)×\(m.seconds)s" : "\(m.count)×\(m.reps)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.bojiTap)
                    .listRowBackground(on ? BojiColor.cardSurface : Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 8))
                    .overlay(alignment: .leading) {
                        if on { Capsule().fill(ClubBrand.accent).frame(width: 3, height: 26).offset(x: -12) }
                    }
                }
                .onMove { from, to in
                    movements.move(fromOffsets: from, toOffset: to)
                    BojiHaptics.tick()
                }
                .onDelete { offsets in
                    let removed = offsets.map { movements[$0].id }
                    movements.remove(atOffsets: offsets)
                    if let current = selectedID, removed.contains(current) { selectedID = movements.first?.id }
                    if movements.isEmpty { dismiss() }
                }
            } header: {
                Label("长按拖动排序", systemImage: "hand.draw")
                    .font(.caption2)
                    .foregroundStyle(BojiColor.textTertiary)
                    .textCase(nil)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    // 右侧：当前动作
    @ViewBuilder private func detail(_ m: ManualPlanMovement) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text(m.name).font(.system(size: 22, weight: .bold)).foregroundStyle(BojiColor.textPrimary)
                Text(m.muscle.isEmpty ? "综合" : m.muscle).font(.caption).foregroundStyle(BojiColor.textSecondary)
            }
            Picker("记录方式", selection: Binding(get: { m.unit }, set: { value in update { $0.unit = value } })) {
                Text("按次数").tag("次")
                Text("按计时").tag("秒")
            }
            .pickerStyle(.segmented)

            if m.unit == "秒" {
                field("每组时长") {
                    bigStepper("\(m.seconds) 秒",
                               minus: { update { $0.seconds = max(5, $0.seconds - 5) } },
                               plus: { update { $0.seconds = min(600, $0.seconds + 5) } })
                    chips(secondChoices.map { ("\($0)s", $0 == m.seconds, $0) }) { value in update { $0.seconds = value } }
                }
            } else {
                field("目标次数") {
                    bigStepper("\(m.reps) 次",
                               minus: { update { $0.reps = max(1, $0.reps - 1) } },
                               plus: { update { $0.reps = min(100, $0.reps + 1) } })
                    chips(repChoices.map { ("\($0)", $0 == m.reps, $0) }) { value in update { $0.reps = value } }
                }
            }
            field("做几组") {
                bigStepper("\(m.count) 组",
                           minus: { update { $0.count = max(1, $0.count - 1) } },
                           plus: { update { $0.count = min(50, $0.count + 1) } })
                chips(setChoices.map { ("\($0)", $0 == m.count, $0) }) { value in update { $0.count = value } }
            }
            if m.unit == "次" {
                field("重量") {
                    HStack(spacing: 10) {
                        roundButton("minus") { adjustWeight(-2.5) }
                        HStack(spacing: 4) {
                            TextField("留空", text: $weightText)
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.center)
                                .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                                .focused($weightFocused)
                                .bojiOnChange(of: weightFocused) { _, focused in if !focused { commitWeight() } }
                            Text("kg").font(.subheadline).foregroundStyle(BojiColor.textSecondary)
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 56)
                        .background(BojiColor.subtleSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        roundButton("plus") { adjustWeight(2.5) }
                    }
                    Text("留空也行 —— 训练时再填；自重动作留空即可。")
                        .font(.caption).foregroundStyle(BojiColor.textTertiary)
                }
            }
            field("组间休息") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        chip("不计时", on: m.restSeconds == nil) { update { $0.restSeconds = nil } }
                        ForEach(restChoices, id: \.self) { sec in
                            chip(Self.restText(sec), on: m.restSeconds == sec) { update { $0.restSeconds = sec } }
                        }
                    }
                }
            }
            Button {
                commitWeight()
                guard let index else { return }
                let source = movements[index]
                for i in movements.indices where i != index && movements[i].unit == source.unit {
                    movements[i].individualSets = nil
                    movements[i].count = source.count; movements[i].reps = source.reps
                    movements[i].seconds = source.seconds; movements[i].restSeconds = source.restSeconds
                }
                BojiHaptics.success()
                appliedAllFeedback &+= 1
            } label: {
                Label("组数、次数和休息套用到全部动作", systemImage: "square.on.square")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 46)
            }
            .buttonStyle(BojiButtonStyle(kind: .secondary))
            .disabled(movements.count < 2)
        }
        .padding(16)
    }

    private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(BojiColor.textSecondary)
            content()
        }
    }

    private func bigStepper(_ text: String, minus: @escaping () -> Void, plus: @escaping () -> Void) -> some View {
        HStack(spacing: 0) {
            Button { BojiHaptics.tick(); minus() } label: {
                Image(systemName: "minus").font(.system(size: 18, weight: .bold))
                    .frame(width: 56, height: 56).contentShape(Rectangle())
            }
            Spacer(minLength: 0)
            Text(text)
                .font(.system(size: 24, weight: .bold, design: .rounded).monospacedDigit())
                .contentTransition(.numericText())
            Spacer(minLength: 0)
            Button { BojiHaptics.tick(); plus() } label: {
                Image(systemName: "plus").font(.system(size: 18, weight: .bold))
                    .frame(width: 56, height: 56).contentShape(Rectangle())
            }
        }
        .buttonStyle(.bojiTap)
        .foregroundStyle(BojiColor.textPrimary)
        .background(BojiColor.subtleSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func roundButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button { BojiHaptics.tick(); action() } label: {
            Image(systemName: symbol).font(.system(size: 18, weight: .bold))
                .foregroundStyle(BojiColor.textPrimary)
                .frame(width: 56, height: 56)
                .background(BojiColor.subtleSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.bojiTap)
    }

    private func chips(_ items: [(String, Bool, Int)], select: @escaping (Int) -> Void) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, entry in
                    chip(entry.0, on: entry.1) { select(entry.2) }
                }
            }
        }
    }

    private func chip(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button { BojiHaptics.selection(); action() } label: {
            Text(title)
                .font(.subheadline.weight(on ? .bold : .medium).monospacedDigit())
                .foregroundStyle(on ? BojiColor.invertedInk : BojiColor.textPrimary)
                .padding(.horizontal, 16)
                .frame(minWidth: 48, minHeight: 40)
                .background(on ? BojiColor.inkPrimary : BojiColor.subtleSurface, in: Capsule())
        }
        .buttonStyle(.bojiTap)
    }

    private func syncWeightText() {
        guard let index else { weightText = ""; return }
        let w = movements[index].weight
        weightText = w > 0 ? w.formatted(.number.grouping(.never).precision(.fractionLength(0...2))) : ""
    }

    private func commitWeight() {
        guard let index else { return }
        let text = weightText.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        let value = text.isEmpty ? 0 : (Double(text) ?? movements[index].weight)
        let clean = min(500, max(0, (value * 4).rounded() / 4))
        if clean != movements[index].weight { update { $0.weight = clean } }
    }

    private func adjustWeight(_ delta: Double) {
        commitWeight()
        guard let index else { return }
        let next = min(500, max(0, movements[index].weight + delta))
        update { $0.weight = next }
        syncWeightText()
    }
}


// MARK: - BUILD178f #2：表单必填项提示

enum BojiPackMissingField: Hashable { case name, movements }

/// 必填项没填时的醒目提示：红色图标 + 正文字号，紧贴出错的输入框。
struct BojiInlineFieldError: View {
    let text: String
    var banner: Bool = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.subheadline.weight(.bold))
            Text(text)
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .foregroundStyle(Color.red)
        .padding(.horizontal, 12)
        .padding(.vertical, banner ? 12 : 9)
        .background(Color.red.opacity(banner ? 0.14 : 0.09), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isStaticText)
    }
}

/// 左右抖动三下（animatableData 每 +1 抖一轮）。
struct BojiShakeEffect: GeometryEffect {
    var animatableData: CGFloat
    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 7 * sin(animatableData * .pi * 6), y: 0))
    }
}


// MARK: - BUILD183 #10：训练包编辑页的胶囊步进器

struct B183StepperCapsule: View {
    let title: String
    @Binding var value: Double
    let step: Double
    let range: ClosedRange<Double>
    var decimals = 0

    private var text: String {
        decimals == 0 ? String(Int(value.rounded())) : value.formatted(.number.precision(.fractionLength(0...decimals)))
    }

    var body: some View {
        HStack(spacing: 0) {
            button("minus", enabled: value > range.lowerBound) { value = max(range.lowerBound, value - step) }
            VStack(spacing: 0) {
                Text(text)
                    .font(.system(size: 17, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(BojiColor.textPrimary)
                    .contentTransition(.bojiNumeric(value: value))
                Text(title)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(BojiColor.textSecondary)
            }
            .frame(maxWidth: .infinity)
            button("plus", enabled: value < range.upperBound) { value = min(range.upperBound, value + step) }
        }
        .frame(height: 46)
        .background(Color.primary.opacity(0.06), in: Capsule())
        .animation(.snappy(duration: 0.18), value: value)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(text)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: value = min(range.upperBound, value + step)
            case .decrement: value = max(range.lowerBound, value - step)
            @unknown default: break
            }
        }
    }

    private func button(_ symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button {
            BojiHaptics.selection()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(BojiColor.textPrimary.opacity(enabled ? 0.9 : 0.25))
                .frame(width: 44, height: 46)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}


// MARK: - BUILD190 制作台台面：像一块切割垫，细网格 + 每 4 格一道粗线，颜色很淡，不抢封面。
struct BojiWorkbenchMat190: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        shape
            .fill(BojiColor.cardSurface)
            .overlay {
                Canvas { ctx, size in
                    let step: CGFloat = 14
                    var i = 0
                    var x: CGFloat = step
                    while x < size.width {
                        let strong = i % 4 == 3
                        ctx.fill(Path(CGRect(x: x, y: 0, width: strong ? 0.8 : 0.5, height: size.height)), with: .color(.primary.opacity(strong ? 0.07 : 0.035)))
                        x += step; i += 1
                    }
                    i = 0
                    var y: CGFloat = step
                    while y < size.height {
                        let strong = i % 4 == 3
                        ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: strong ? 0.8 : 0.5)), with: .color(.primary.opacity(strong ? 0.07 : 0.035)))
                        y += step; i += 1
                    }
                }
                .clipShape(shape)
                .allowsHitTesting(false)
            }
            .overlay(shape.strokeBorder(BojiColor.outline, lineWidth: 0.5))
            .accessibilityHidden(true)
    }
}

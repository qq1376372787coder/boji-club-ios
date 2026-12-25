import Foundation

enum EntryValidation {
    static func meal(name: String, nutrition: [Double], componentsValid: Bool) -> String? {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "请先填写这餐吃了什么。" }
        if name.count > 100 { return "食物名称最多 100 个字，请缩短后保存。" }
        if !componentsValid { return "食物明细中有未填或不合理的数值，请核对份量与营养。" }
        if !nutrition.allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= 100000 }) {
            return "营养数值请填写 0—100000 范围内的数字。"
        }
        return nil
    }
    static func reward(recipient: String, phone: String, region: String, address: String) -> [String] {
        var issues: [String] = []
        if recipient.trimmingCharacters(in: .whitespacesAndNewlines).count < 2 { issues.append("收件人姓名至少 2 个字") }
        let normalizedPhone = phone.filter { !$0.isWhitespace }
        if normalizedPhone.range(of: "^1[3-9][0-9]{9}$", options: .regularExpression) == nil { issues.append("中国大陆 11 位手机号") }
        if region.trimmingCharacters(in: .whitespacesAndNewlines).count < 2 { issues.append("省、市、区") }
        if address.trimmingCharacters(in: .whitespacesAndNewlines).count < 5 { issues.append("详细地址至少 5 个字") }
        return issues
    }
}


enum ClubDates {
    static func isFuture(_ date: Date, now: Date = Date()) -> Bool {
        calendar.startOfDay(for: date) > calendar.startOfDay(for: now)
    }

    // BUILD178g：原来每次访问都新建一个 Calendar（全 App 约 310 处调用，很多在 body 和循环里），
    // 现在按当前时区缓存；时区变化（出差、夏令时切换）时自动换新的，语义不变。
    private static let calendarLock = NSLock()
    private static var calendarCache: (zone: String, calendar: Calendar)?
    static var calendar: Calendar {
        let zone = TimeZone.current
        calendarLock.lock(); defer { calendarLock.unlock() }
        if let cached = calendarCache, cached.zone == zone.identifier { return cached.calendar }
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2
        calendarCache = (zone.identifier, calendar)
        return calendar
    }

    private static let formatterCache = ClubDateFormatterCache()
    static func key(_ date: Date) -> String { formatterCache.string(date, format: "yyyy-MM-dd", locale: "en_US_POSIX") }
    static func date(fromKey value: String) -> Date? { formatterCache.date(value) }
    static func label(_ date: Date, format: String = "M月d日") -> String { formatterCache.string(date, format: format, locale: "zh_CN") }

}

struct RunSplitRecord: Identifiable, Codable, Equatable {
    var id: Int { kmIndex }
    var kmIndex: Int
    var durationSeconds: Int
    var distanceKM: Double
    var paceSecondsPerKM: Int
    var elevationDeltaMeters: Double? = nil
    var avgHeartRate: Int? = nil
    var avgCadenceSPM: Int? = nil
}

/// 组类型（对齐竞品的 W / 1 / F / D）。nil 与 `.working` 等同：正式组。旧数据没有该字段，自动视为正式组。
enum TrainingSetKind: String, Codable, CaseIterable, Identifiable {
    case warmup, working, failure, dropSet
    var id: String { rawValue }
    var letter: String {
        switch self {
        case .warmup: "W"
        case .working: "1"
        case .failure: "F"
        case .dropSet: "D"
        }
    }
    var title: String {
        switch self {
        case .warmup: "热身组"
        case .working: "正式组"
        case .failure: "力竭组"
        case .dropSet: "递减组"
        }
    }
    /// 解释文案只描述组的用途，不替用户下训练判断。统计口径见 PRODUCT-DATA-CONTRACT.md。
    var explanation: String {
        switch self {
        case .warmup: "用较轻的重量预热关节和肌肉。热身组不计入训练量、PR 和进阶建议。"
        case .working: "正常的训练组，是统计训练量与个人纪录的主要依据。"
        case .failure: "做到无法再完成一次为止的组，用来逼近力竭。计入训练量。"
        case .dropSet: "做完一组后立刻降低重量继续做，增加该肌群的累积负荷。计入训练量。"
        }
    }
}

extension BojiCardioMachineKind {
    var defaultSpeedKMH: Double {
        switch self {
        case .inclineWalker: return 5.0
        case .treadmill: return 8.0
        case .stairClimber: return 4.2
        case .cycling: return 22.0
        case .elliptical: return 6.5
        case .rowing: return 10.5
        case .skiErg: return 10.0
        case .jumpRope: return 0
        case .swimming: return 1.8
        case .general: return 0
        }
    }

    var defaultInclinePercent: Double {
        switch self {
        case .inclineWalker: return 6.0
        case .treadmill: return 1.0
        case .stairClimber: return 8.0
        case .cycling: return 5.0
        case .elliptical: return 6.0
        case .rowing, .skiErg: return 5.0
        case .jumpRope, .swimming, .general: return 2.0
        }
    }

    var supportsSpeed: Bool { self != .jumpRope && self != .stairClimber && self != .swimming && self != .general }
    var supportsIncline: Bool { self != .jumpRope && self != .swimming && self != .general }
    var usesElevationPrimary: Bool { self == .inclineWalker || self == .stairClimber }
    var usesIntensityPicker: Bool { self == .jumpRope || self == .swimming || self == .general }
    var usesCaloriesPrimary: Bool { self == .jumpRope || self == .general }
    var tracksDistance: Bool { self != .jumpRope && self != .stairClimber && self != .general }
    var secondaryControlLabel: String {
        switch self {
        case .inclineWalker, .treadmill: return "坡度 %"
        case .stairClimber: return "强度档"
        case .cycling, .elliptical: return "阻力档"
        case .rowing, .skiErg: return "阻尼档"
        case .jumpRope, .swimming, .general: return "强度"
        }
    }
    var secondaryUnit: String {
        switch self {
        case .inclineWalker, .treadmill: return "%"
        case .stairClimber, .cycling, .elliptical, .rowing, .skiErg: return "档"
        case .jumpRope, .swimming, .general: return ""
        }
    }
    var maxInclineOrLevel: Double {
        switch self {
        case .inclineWalker: return 30.0
        case .treadmill: return 15.0
        case .stairClimber: return 20.0
        case .cycling, .elliptical: return 20.0
        case .rowing, .skiErg: return 10.0
        case .jumpRope, .swimming, .general: return 3.0
        }
    }
    var minInclineOrLevel: Double {
        switch self {
        case .stairClimber, .cycling, .elliptical, .rowing, .skiErg, .jumpRope, .swimming, .general: return 1.0
        case .inclineWalker, .treadmill: return 0.0
        }
    }
    var maxSpeedKMH: Double {
        switch self {
        case .inclineWalker: return 10.0
        case .treadmill: return 20.0
        case .stairClimber: return 9.0
        case .cycling: return 45.0
        case .elliptical: return 16.0
        case .rowing, .skiErg: return 20.0
        case .jumpRope, .general: return 0
        case .swimming: return 5.0
        }
    }
    var minSpeedKMH: Double {
        switch self {
        case .cycling: return 8.0
        case .rowing, .skiErg: return 4.0
        case .jumpRope, .general: return 0
        case .swimming: return 0.5
        default: return 1.0
        }
    }
    var speedStep: Double {
        switch self {
        case .cycling: return 2.0
        case .rowing, .skiErg: return 1.0
        case .inclineWalker, .treadmill, .elliptical: return 0.5
        case .swimming: return 0.2
        case .stairClimber, .jumpRope, .general: return 0
        }
    }
    var speedFineStep: Double {
        switch self {
        case .cycling: return 1.0
        case .inclineWalker, .treadmill, .elliptical, .rowing, .skiErg, .swimming: return 0.1
        case .stairClimber, .jumpRope, .general: return 0
        }
    }
    var inclineStep: Double { 1.0 }
    var inclineFineStep: Double { secondaryUnit == "%" ? 0.5 : 1.0 }

    var speedPresets: [Double] {
        switch self {
        case .inclineWalker: return [3.5, 4.5, 4.8, 5.5, 6.5]
        case .treadmill: return [5.0, 6.5, 8.0, 10.0, 12.0]
        case .cycling: return [16, 20, 24, 28, 34]
        case .elliptical: return [4.5, 6.0, 7.5, 9.0, 11.0]
        case .rowing, .skiErg: return [8.0, 10.0, 12.0, 14.0, 16.0]
        case .stairClimber, .jumpRope, .swimming, .general: return []
        }
    }
    var inclinePresets: [Double] {
        switch self {
        case .inclineWalker: return [6, 10, 12, 15, 20]
        case .treadmill: return [0, 1, 3, 6, 10]
        case .stairClimber: return [4, 7, 10, 14, 18]
        case .cycling, .elliptical: return [3, 6, 10, 14, 18]
        case .rowing, .skiErg: return [3, 5, 7, 9, 10]
        case .jumpRope, .swimming, .general: return [1, 2, 3]
        }
    }

    func intensityLabel(for level: Double) -> String {
        let rounded = Int(level.rounded())
        if rounded <= 1 { return "轻度" }
        if rounded >= 3 { return "高强度" }
        return "标准"
    }

    static func stairStepsPerMinute(level: Double) -> Double {
        let clamped = max(1.0, min(20.0, level))
        return 16.0 + clamped * 6.0
    }
}

struct CardioIntervalSegment: Identifiable, Codable, Equatable {
    var id = UUID()
    var startSecond: Int
    var endSecond: Int
    var speedKMH: Double
    var inclinePercent: Double
}

struct CardioSessionDetail: Codable, Equatable {
    var machine: BojiCardioMachineKind
    var targetMinutes: Int? = nil
    var elapsedSeconds: Int
    var distanceKM: Double
    var elevationGainMeters: Double
    var floors: Int
    var avgSpeedKMH: Double
    var avgInclinePercent: Double
    var estimatedCalories: Double
    var avgHeartRate: Int? = nil
    var courseName: String? = nil
    var segments: [CardioIntervalSegment] = []
    /// BUILD188 #12 C3：这一段的最高心率、每 30 秒一个点的心率曲线、热量是否来自手表实测。旧记录没有这些键。
    var maxHeartRate: Int? = nil
    var heartRateSeries: [Int]? = nil
    var caloriesMeasuredByWatch: Bool? = nil
    /// 当动作来自计划/动作库且使用通用有氧计时时保留原动作名（旧记录缺省为 nil）。
    var customTitle: String? = nil

    var displayTitle: String {
        let trimmed = customTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? machine.title : trimmed
    }
}

enum WorkoutSessionKind: String, Codable, Equatable {
    case strength
    case indoorCardio
    case outdoorRun
}

enum BojiCardioPhysics {
    /// 按修正 ACSM 净活动代谢方程（扣除 1 MET 静息代谢，与 Apple Health activeEnergyBurned 同口径）计算每秒净活动消耗（kcal/s）。
    static func kcalPerSecond(machine: BojiCardioMachineKind, speedKMH: Double, inclineOrLevel: Double, weightKG: Double) -> Double {
        let w = max(40.0, min(160.0, weightKG > 25 ? weightKG : 68.0))
        switch machine {
        case .inclineWalker, .treadmill:
            let vMpm = max(0.0, speedKMH) * 1000.0 / 60.0
            let grade = max(0.0, inclineOrLevel) / 100.0
            // 6.0–8.0 km/h 平滑插值步行与跑步方程，彻底消除 7.5 km/h 处的阶跃跳变；扣除 3.5 静息 VO2 得净活动消耗。
            let walkNetVO2 = 0.1 * vMpm + 1.8 * vMpm * grade
            let runNetVO2 = 0.2 * vMpm + 0.9 * vMpm * grade
            let netVO2: Double
            if speedKMH <= 6.0 {
                netVO2 = walkNetVO2
            } else if speedKMH >= 8.0 {
                netVO2 = runNetVO2
            } else {
                let t = (speedKMH - 6.0) / 2.0
                netVO2 = walkNetVO2 * (1.0 - t) + runNetVO2 * t
            }
            let kcalPerMin = max(1.0, netVO2 * w / 200.0)
            return kcalPerMin / 60.0
        case .stairClimber:
            // 楼梯机独立踏阶公式：步频 × 标准台阶高 0.20m 得到垂直爬升速率，按 ACSM 垂直做功 + 迈步水平项算净 VO2。
            let spm = BojiCardioMachineKind.stairStepsPerMinute(level: inclineOrLevel)
            let verticalMpm = spm * 0.20
            let netVO2 = 1.8 * verticalMpm + 0.05 * spm
            let kcalPerMin = max(1.5, netVO2 * w / 200.0)
            return kcalPerMin / 60.0
        case .cycling:
            // 参考 Compendium 2024 室内骑行，已扣 1 MET 静息。
            let netMET = max(2.5, min(12.5, 2.2 + speedKMH * 0.14 + inclineOrLevel * 0.28))
            return (netMET * 3.5 * w / 200.0) / 60.0
        case .elliptical:
            let netMET = max(2.8, min(11.5, 2.4 + speedKMH * 0.24 + inclineOrLevel * 0.22))
            return (netMET * 3.5 * w / 200.0) / 60.0
        case .rowing:
            let netMET = max(3.0, min(12.5, 2.6 + speedKMH * 0.28 + inclineOrLevel * 0.26))
            return (netMET * 3.5 * w / 200.0) / 60.0
        case .skiErg:
            // 参考 Compendium 2024 滑雪机（SkiErg，已扣 1 MET 静息）：按速度与阻尼档位估算。
            let netMET = max(3.0, min(12.5, 2.5 + speedKMH * 0.27 + inclineOrLevel * 0.25))
            return (netMET * 3.5 * w / 200.0) / 60.0
        case .jumpRope:
            let level = Int(inclineOrLevel.rounded())
            let netMET: Double = level <= 1 ? 7.0 : (level >= 3 ? 11.0 : 9.0)
            return (netMET * 3.5 * w / 200.0) / 60.0
        case .swimming:
            // 参考 Compendium 2024 泳池游泳（扣 1 MET 静息）：轻松 ~5.5 / 标准 ~7.5 / 高强度 ~9.5。
            let level = Int(inclineOrLevel.rounded())
            let netMET: Double = level <= 1 ? 5.5 : (level >= 3 ? 9.5 : 7.5)
            return (netMET * 3.5 * w / 200.0) / 60.0
        case .general:
            // 自由 / 混合有氧（扣 1 MET 静息）：轻度 ~4.0 / 标准 ~6.0 / 高强度 ~8.5。
            let level = Int(inclineOrLevel.rounded())
            let netMET: Double = level <= 1 ? 4.0 : (level >= 3 ? 8.5 : 6.0)
            return (netMET * 3.5 * w / 200.0) / 60.0
        }
    }

    /// Keytel (2005) 心率净活动消耗校准方程（扣除静息代谢）：当有实时心率且手表尚未输出 activeEnergy 时作为二级校准源。
    static func keytelNetKcalPerSecond(heartRateBPM: Int, weightKG: Double, age: Int, isMale: Bool) -> Double? {
        guard heartRateBPM >= 85, heartRateBPM <= 220 else { return nil }
        let w = max(40.0, min(160.0, weightKG > 25 ? weightKG : 68.0))
        let a = Double(max(18, min(85, age > 0 ? age : 28)))
        let hr = Double(heartRateBPM)
        let grossKcalPerMin: Double
        if isMale {
            grossKcalPerMin = (-55.0969 + 0.6309 * hr + 0.1988 * w + 0.2017 * a) / 4.184
        } else {
            grossKcalPerMin = (-20.4022 + 0.4472 * hr - 0.1263 * w + 0.074 * a) / 4.184
        }
        let restingKcalPerMin = 3.5 * w / 200.0
        let net = max(1.0, min(24.0, grossKcalPerMin - restingKcalPerMin))
        return net / 60.0
    }

    /// 每秒爬升高度（米/秒）：爬坡/跑步机按水平速度 × 坡度比例；楼梯机按档位步频 × 0.20m/级。
    static func elevationMetersPerSecond(machine: BojiCardioMachineKind, speedKMH: Double, inclinePercent: Double) -> Double {
        if machine == .stairClimber {
            let spm = BojiCardioMachineKind.stairStepsPerMinute(level: inclinePercent)
            return (spm * 0.20) / 60.0
        }
        guard machine == .inclineWalker || machine == .treadmill else { return 0 }
        let mps = max(0, speedKMH) * 1000.0 / 3600.0
        return mps * max(0, inclinePercent) / 100.0
    }

    /// 每秒累计距离（公里/秒）。
    static func distanceKMPerSecond(machine: BojiCardioMachineKind, speedKMH: Double) -> Double {
        guard machine.tracksDistance else { return 0 }
        return max(0, speedKMH) / 3600.0
    }
}

struct TrainingSet: Identifiable, Codable, Equatable {
    var id = UUID()
    var weight: Double = 0
    var reps: Int = 10
    var completed = false
    var durationSeconds: Int? = nil
    var distanceKM: Double? = nil
    var floors: Int? = nil
    var cardioCalories: Double? = nil
    var avgHeartRate: Int? = nil
    var avgCadenceSPM: Int? = nil
    var elevationGainMeters: Double? = nil
    var speedKMH: Double? = nil
    var inclinePercent: Double? = nil
    var cardioMachine: String? = nil
    var runMode: String? = nil
    var runTrackID: UUID? = nil
    var runSplits: [RunSplitRecord]? = nil
    // nil keeps already-completed historical records intact. Unfinished targets are not actual input.
    var actualEntered: Bool? = nil
    // 组类型：nil = 正式组。热身组不计入训练量（见 volume）。
    var setKind: TrainingSetKind? = nil
    // v28：单侧 / 单臂 / 单腿支持（全部可选字段，100% 兼容历史存档）。
    var unilateral: Bool? = nil
    var splitSides: Bool? = nil
    var leftWeight: Double? = nil
    var leftReps: Int? = nil
    var leftCompleted: Bool? = nil
    var rightWeight: Double? = nil
    var rightReps: Int? = nil
    var rightCompleted: Bool? = nil
    // v13 #6：训练节奏分析（单组完成时刻、组后实测休息秒数、单组做组秒数，全部可选字段 100% 兼容历史存档）。
    var completedAt: Date? = nil
    var actualRestSeconds: Int? = nil
    var activeWorkSeconds: Int? = nil
    // BOJI Q1.0：端侧模型测得的单次节奏、VBT 末段掉速比例、近力竭标记与节律一致性（可选字段，100% 兼容历史存档）。
    var tempoSecondsPerRep: Double? = nil
    var velocityLossRatio: Double? = nil
    var isNearFailure: Bool? = nil
    var repConsistencyScore: Double? = nil
    func shouldApplyWatchResult(_ event: BojiWatchSetEvent) -> Bool {
        guard validCompletion else { return true }
        guard isSplitSides, let target = event.actualTarget, target.isSplit else { return false }
        return (target.leftCompleted == true && leftCompleted == false)
            || (target.rightCompleted == true && rightCompleted == false)
    }

    mutating func applyWatchResult(_ event: BojiWatchSetEvent) {
        let hadActual = validCompletion
        let keepLeft = hadActual && (leftCompleted ?? completed)
        let keepRight = hadActual && (rightCompleted ?? completed)
        if let target = event.actualTarget, target.isSplit {
            unilateral = true
            splitSides = true
            if !keepLeft {
                leftWeight = target.leftWeight
                leftReps = target.leftReps
            }
            if !keepRight {
                rightWeight = target.rightWeight
                rightReps = target.rightReps
            }
            leftCompleted = keepLeft || target.leftCompleted == true
            rightCompleted = keepRight || target.rightCompleted == true
            weight = max(leftCompleted == true ? leftWeight ?? event.weight : 0,
                         rightCompleted == true ? rightWeight ?? event.weight : 0)
            reps = max(leftCompleted == true ? leftReps ?? event.reps : 0,
                       rightCompleted == true ? rightReps ?? event.reps : 0)
        } else {
            weight = event.weight
            reps = event.durationSeconds == nil ? event.reps : 0
        }
        if let duration = event.durationSeconds { durationSeconds = duration }
        if let distance = event.distanceKM, distance.isFinite, distance > 0 { distanceKM = distance }
        actualEntered = true
        completed = true
        if !hadActual || completedAt == nil { completedAt = event.createdAt }
        if let active = event.activeSeconds, active.isFinite, (1...21_600).contains(active) {
            activeWorkSeconds = Int(active.rounded())
        } else if let tempo = event.tempoSecondsPerRep, tempo > 0, event.reps > 0 {
            activeWorkSeconds = Int((tempo * Double(event.reps)).rounded())
        }
        if let restOnly = Self.resolvedWatchRestSeconds(from: event, activeWorkSeconds: activeWorkSeconds) {
            actualRestSeconds = restOnly
        }
        if let tempo = event.tempoSecondsPerRep, tempo.isFinite, tempo > 0 {
            tempoSecondsPerRep = (tempo * 10).rounded() / 10
        }
        if let vl = event.velocityLossRatio, vl.isFinite, vl >= 0 {
            velocityLossRatio = min(0.95, max(0, (vl * 100).rounded() / 100))
        }
        if let near = event.isNearFailure {
            isNearFailure = near
        }
        if let cons = event.repConsistencyScore, cons.isFinite, cons >= 0 {
            repConsistencyScore = min(1.0, max(0, (cons * 100).rounded() / 100))
        }
    }

    /// v17 P2-02：统一手表端 `restSecondsActual`（上一组完成 → 本组完成总间隔）到纯组间休息秒数的换算口径，
    /// 保证实时入账、整场补传与习惯学习三处写入完全一致。
    static func resolvedWatchRestSeconds(from event: BojiWatchSetEvent, activeWorkSeconds: Int?) -> Int? {
        guard let actualInterval = event.restSecondsActual, actualInterval > 0 else { return nil }
        let work: Int
        if let active = activeWorkSeconds, active > 0 {
            work = active
        } else if let activeSec = event.activeSeconds, activeSec.isFinite, activeSec >= 3 {
            work = Int(activeSec.rounded())
        } else if let tempo = event.tempoSecondsPerRep, tempo > 0, event.reps > 0 {
            work = Int((tempo * Double(event.reps)).rounded())
        } else if let duration = event.durationSeconds, duration > 0 {
            work = duration
        } else {
            work = event.reps > 0 ? event.reps * 3 : 0
        }
        let restOnly = actualInterval - work
        guard restOnly >= 5 else { return nil }
        return min(1800, restOnly)
    }

    var isUnilateralSet: Bool { unilateral == true || splitSides == true }
    var isSplitSides: Bool { splitSides == true && !isTimedOrCardio }
    /// PR / 1RM 统一使用单侧最大重量（不乘 2）。
    var effectiveWeight: Double {
        if isSplitSides { return max(leftWeight ?? weight, rightWeight ?? weight) }
        return weight
    }
    var effectiveReps: Int {
        if isSplitSides { return max(leftReps ?? reps, rightReps ?? reps) }
        return reps
    }
    var hasActualEntry: Bool { actualEntered == true || (completed && actualEntered == nil) }
    var isTimedOrCardio: Bool { durationSeconds != nil || distanceKM != nil || floors != nil || elevationGainMeters != nil || cardioMachine != nil }
    var hasCardioMetrics: Bool { distanceKM != nil || floors != nil || elevationGainMeters != nil || cardioMachine != nil }
    var validCompletion: Bool {
        completed && actualEntered != false && (
            isTimedOrCardio
                ? ((durationSeconds ?? 0) > 0 || (distanceKM ?? 0) > 0 || (floors ?? 0) > 0 || (elevationGainMeters ?? 0) > 0)
                : (isSplitSides ? ((leftReps ?? reps) > 0 || (rightReps ?? reps) > 0) : reps > 0)
        )
    }
    var leftSideVolume: Double {
        guard !isTimedOrCardio, setKind != .warmup, (leftCompleted ?? completed) else { return 0 }
        return (leftWeight ?? weight) * Double(max(0, leftReps ?? reps))
    }
    var rightSideVolume: Double {
        guard !isTimedOrCardio, setKind != .warmup, (rightCompleted ?? completed) else { return 0 }
        return (rightWeight ?? weight) * Double(max(0, rightReps ?? reps))
    }
    var volume: Double {
        guard validCompletion && !isTimedOrCardio && setKind != .warmup else { return 0 }
        if isSplitSides {
            return leftSideVolume + rightSideVolume
        }
        return weight * Double(reps) * (unilateral == true ? 2.0 : 1.0)
    }

    var cardioSummaryLabel: String {
        var parts: [String] = []
        if let sec = durationSeconds, sec > 0 {
            if sec >= 60 {
                let mins = sec / 60
                let rem = sec % 60
                parts.append(rem == 0 ? "\(mins) 分钟" : "\(mins)分\(rem)秒")
            } else {
                parts.append("\(sec) 秒")
            }
        }
        if let elev = elevationGainMeters, elev >= 1 {
            parts.append("爬升 \(Int(elev.rounded()))m")
        }
        if let km = distanceKM, km > 0 {
            parts.append("\(km.formatted(.number.precision(.fractionLength(0...2)))) km")
        }
        if let fl = floors, fl > 0 {
            parts.append("\(fl) 层")
        }
        if let kcal = cardioCalories, kcal >= 1 {
            parts.append("\(Int(kcal.rounded())) kcal")
        }
        return parts.joined(separator: "  ")
    }
}

/// 动作性质。全 App 只有这一个判别位，避免「训练页算有氧、计划页算力量」这种打架。
enum ExerciseKind: String, Codable, CaseIterable {
    case strength
    case cardio
}

/// v11 #13：动作负重输入模式，统一控制记组表重量列、键盘与 PR 统计口径。
enum ExerciseLoadMode: String, Codable, Equatable {
    case weighted
    case bodyweight
    case assisted
    case timed
}

/// 单动作重量展示与输入单位（底层统一按 kg 存档与汇总容量，100% 兼容历史存档与云同步）。
enum ExerciseWeightUnit: String, Codable, Equatable, CaseIterable {
    case kg
    case lbs

    static let kgPerPound: Double = 0.45359237

    var label: String { rawValue }
    var spokenLabel: String { self == .kg ? "千克" : "磅" }
    var defaultStep: Double { self == .kg ? 2.5 : 5.0 }
    var stepOptions: [Double] { self == .kg ? [0.5, 1, 1.25, 2.5, 5] : [2.5, 5, 10, 15, 20] }
    var maximumInput: Double {
        self == .kg ? RecordLimits.maximumWeight : (RecordLimits.maximumWeight / Self.kgPerPound).rounded(.down)
    }

    /// kg → 当前单位显示数值（lbs 自动贴合 0.5 lb 整数刻度，消除 50 lbs → 22.68 kg → 49.99 lbs 浮点误差）。
    func displayValue(fromKilograms kg: Double) -> Double {
        guard kg.isFinite, kg > 0 else { return 0 }
        switch self {
        case .kg:
            return (kg * 100).rounded() / 100
        case .lbs:
            let raw = kg / Self.kgPerPound
            let snappedHalf = (raw * 2.0).rounded() / 2.0
            if abs(raw - snappedHalf) <= 0.06 { return snappedHalf }
            return (raw * 10.0).rounded() / 10.0
        }
    }

    /// 当前单位输入数值 → kg 存档值（保留 2 位小数）。
    func kilograms(fromDisplay value: Double) -> Double {
        guard value.isFinite, value > 0 else { return 0 }
        switch self {
        case .kg:
            return min(RecordLimits.maximumWeight, (value * 100).rounded() / 100)
        case .lbs:
            return min(RecordLimits.maximumWeight, (value * Self.kgPerPound * 100).rounded() / 100)
        }
    }

    func formatDisplay(_ kg: Double) -> String {
        displayValue(fromKilograms: kg).formatted(.number.grouping(.never).precision(.fractionLength(0...2)))
    }

    func formatRawDisplay(_ display: Double) -> String {
        display.formatted(.number.grouping(.never).precision(.fractionLength(0...2)))
    }
}

/// 单动作计重口径：total = 总重；perSide = 单只/每边计重（输入单边重量，容量自动 ×2，回顾展示为 (左+右)）。
enum ExerciseWeightBasis: String, Codable, Equatable {
    case total
    case perSide = "per_side"
}

/// 记住每个动作偏好的单位（kg/lbs）与计重口径（单只×2 / 总重），下次添加同一动作自动带入。
enum BojiExerciseWeightPreferenceStore {
    private static func prefKey(libraryID: String?, customExerciseID: UUID?, name: String) -> String {
        let id = libraryID ?? customExerciseID?.uuidString ?? name.trimmingCharacters(in: .whitespacesAndNewlines)
        return "boji.exercise.weightPref.v1." + id
    }

    static func savedUnit(for exercise: Exercise) -> ExerciseWeightUnit? {
        let key = prefKey(libraryID: exercise.libraryID, customExerciseID: exercise.customExerciseID, name: exercise.displayName) + ".unit"
        guard let raw = UserDefaults.standard.string(forKey: key) else { return nil }
        return ExerciseWeightUnit(rawValue: raw)
    }

    static func savedBasis(for exercise: Exercise) -> ExerciseWeightBasis? {
        let key = prefKey(libraryID: exercise.libraryID, customExerciseID: exercise.customExerciseID, name: exercise.displayName) + ".basis"
        guard let raw = UserDefaults.standard.string(forKey: key) else { return nil }
        return ExerciseWeightBasis(rawValue: raw)
    }

    static func saveUnit(_ unit: ExerciseWeightUnit, for exercise: Exercise) {
        let key = prefKey(libraryID: exercise.libraryID, customExerciseID: exercise.customExerciseID, name: exercise.displayName) + ".unit"
        UserDefaults.standard.set(unit.rawValue, forKey: key)
    }

    static func saveBasis(_ basis: ExerciseWeightBasis, for exercise: Exercise) {
        let key = prefKey(libraryID: exercise.libraryID, customExerciseID: exercise.customExerciseID, name: exercise.displayName) + ".basis"
        UserDefaults.standard.set(basis.rawValue, forKey: key)
    }

    /// 仅对新加入的动作应用用户偏好或双持哑铃默认单只×2，绝不回溯改写历史已记录动作的容量口径。
    static func applyDefaults(to exercise: inout Exercise) {
        guard !exercise.isCardioExercise else { return }
        if exercise.weightUnit == nil, let unit = savedUnit(for: exercise) {
            exercise.weightUnit = unit
        }
        if exercise.isSingleSharedDumbbell {
            if exercise.weightBasis == .perSide {
                exercise.weightBasis = .total
            }
            return
        }
        if exercise.weightBasis == nil {
            if let basis = savedBasis(for: exercise) {
                exercise.weightBasis = basis
            } else if exercise.isUnilateral == nil && exercise.loadMode == .weighted
                        && ExerciseVisibleCatalog.isDualPerSideDumbbell(id: exercise.libraryID, name: exercise.displayName, equipment: exercise.equipment) {
                exercise.weightBasis = .perSide
            }
        }
    }
}

/// 与具体模型无关的分类器。
/// `Exercise`、`AIPlanExercise`、`ManualPlanMovement` 三种结构体各自都能取到
/// 动作名、部位和动作库 ID，但以前每处都自己写一套 `muscle.contains("有氧")`，
/// 结果同一个「爬坡机」在计划页和训练页被当成两种动作。现在只认这里。
enum BojiExerciseClassifier {
    private static let catalogCardioByID: [String: Bool] = Dictionary(
        uniqueKeysWithValues: ExerciseVisibleCatalog.entries.map { ($0.id, $0.isCardio) }
    )
    private static let catalogCardioByName: [String: Bool] = Dictionary(
        ExerciseVisibleCatalog.entries.map { ($0.name, $0.isCardio) },
        uniquingKeysWith: { first, _ in first }
    )
    private static let strictCardioTokens: [String] = [
        "爬坡", "爬坡机", "跑步机", "户外跑", "室内跑", "慢跑", "快走", "健走",
        "爬楼梯", "楼梯机", "登山机", "动感单车", "固定单车", "户外骑行",
        "划船机", "跳绳", "椭圆机", "游泳", "自由泳", "蛙泳",
        "健身操", "原地踏步", "滑雪机", "有氧", "徒步"
    ]

    /// 只按动作身份判定，不掺单组数据。
    static func isCardioIdentity(libraryID: String?, name: String, muscle: String) -> Bool {
        if let id = libraryID, !id.isEmpty {
            if id.hasPrefix("boji-cardio-") { return true }
            if let catalogFlag = catalogCardioByID[id] { return catalogFlag }
        }
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let catalogFlag = catalogCardioByName[title] { return catalogFlag }
        if muscle.contains("有氧") || muscle == "心肺耐力" { return true }
        if title == "跑步" || title == "骑行" || title == "步行" { return true }
        return strictCardioTokens.contains { title.contains($0) }
    }
}

/// BUILD196-fix 问题6(a)：动作的来源标记。nil = 旧数据，沿用 PlanMembership 的只读推断。
enum ExerciseOrigin: String, Codable {
    case plan        // 来自计划：AI / 编排 / 广场套用 / 计划周期展开
    case pack        // 训练包临时加入（仅预览或手动加入当天）
    case adhoc       // 自由挑动作、重复上次
    case imported    // 其他（导入/迁移）
}

struct Exercise: Identifiable, Codable {
    var id = UUID()
    var name: String
    var muscle: String
    var displayName: String { customExerciseID != nil ? name : ExerciseNames.display(name, id: libraryID, query: libraryQuery) }
    var sets: [TrainingSet] = (0..<3).map { _ in TrainingSet() }
    var libraryID: String?
    var equipment: String?
    var imageURL: String?
    var gifURL: String?
    var planID: String? = nil
    var libraryQuery: String?
    var deletedSetIDs: [String]?
    var workoutSessionID: UUID? = nil
    var customExerciseID: UUID? = nil
    var customUnit: String? = nil
    var restSeconds: Int? = nil
    /// 显式记录的动作性质；nil 表示沿用分类器推断（旧数据都是 nil）。
    var kind: ExerciseKind? = nil
    /// BUILD196-fix 问题6(a)：这条动作的来源；nil = 旧数据，走 PlanMembership.legacyIsPlanned 推断，不覆写。
    var origin: ExerciseOrigin? = nil
    /// BUILD196-fix 问题6(a)：训练包标记移到这里，不再把 "pack-xxx" 塞进 planID 的语义。
    var packID: String? = nil
    /// v28：单侧 / 单臂 / 单腿标记（nil = 按 1337 动作库与名称自动识别）。
    var isUnilateral: Bool? = nil
    /// v28：是否展开左右分侧记录（默认 false = 同步单侧 4 组×2 容量）。
    var splitSides: Bool? = nil
    /// v11 #13：自重动作是否开启「记录附加负重（kg）」（nil = 默认隐藏 kg 列，用户可在动作菜单按需开启）。
    var useAddedWeight: Bool? = nil
    /// v18.4：单动作重量输入/展示单位（nil = kg，支持按动作切换 lbs；底层 TrainingSet.weight 仍统一存 kg）。
    var weightUnit: ExerciseWeightUnit? = nil
    /// v18.4：单动作计重口径（nil = 沿用旧口径；perSide = 双持哑铃/每边挂片，输入单边重量，容量 ×2）。
    var weightBasis: ExerciseWeightBasis? = nil

    var effectiveWeightUnit: ExerciseWeightUnit { weightUnit ?? .kg }

    /// 是否属于「双手共握一只哑铃/壶铃」的单件负重动作（如哑铃高脚杯深蹲、哑铃上拉、颈后臂屈伸等），
    /// 这类动作整组只用 1 只哑铃/壶铃，不应按「单只×2」计算或提供切换。
    var isSingleSharedDumbbell: Bool {
        guard !isCardioExercise, !effectiveUnilateral else { return false }
        return ExerciseVisibleCatalog.isSingleSharedDumbbell(id: libraryID, name: displayName, equipment: equipment)
    }

    /// 是否真正有必要提供「按单只/单侧计重（容量 ×2）」切换：
    /// 仅对双持哑铃/壶铃双边动作、真正的单侧负重动作、用户自定义负重动作（或已开启单边计重需关闭）显示；
    /// 杠铃（含杆重不适合每边×2）、固定插销/绳索器械、自重、单哑铃双手共握（如高脚杯深蹲）不再显示多余开关。
    var supportsPerSideToggle: Bool {
        guard !isCardioExercise, loadMode == .weighted, !isSingleSharedDumbbell else { return false }
        if effectivePerSideLoad || effectiveUnilateral { return true }
        if customExerciseID != nil { return true }
        return ExerciseVisibleCatalog.isDualPerSideDumbbell(id: libraryID, name: displayName, equipment: equipment)
    }

    /// 是否真正有必要提供「分左右侧单独记录」开关：
    /// 仅对真正的单侧/单臂/单腿/交替动作（或已开启分侧需要合并）显示，杠铃/固定器械/双边常规动作不再显示。
    var supportsSplitSidesMenu: Bool {
        guard !isCardioExercise, !sets.allSatisfy({ $0.durationSeconds != nil }) else { return false }
        if effectiveSplitSides { return true }
        return effectiveUnilateral
    }

    /// 是否按「单只/单边」计重（涵盖单侧动作与双手各持一只哑铃/双边挂片动作，容量自动 ×2）。
    var effectivePerSideLoad: Bool {
        guard !isCardioExercise else { return false }
        if isSingleSharedDumbbell { return false }
        if let weightBasis { return weightBasis == .perSide }
        return effectiveUnilateral
    }

    /// 单边计重短称：单侧动作叫「单侧」，哑铃/壶铃叫「单只」，杠铃/分动器械叫「每边」。
    var perSideShortLabel: String {
        if effectiveUnilateral { return "单侧" }
        let name = displayName.lowercased()
        let eq = (equipment ?? "").lowercased()
        if name.contains("哑铃") || name.contains("壶铃") || name.contains("侧平举") || name.contains("飞鸟")
            || eq.contains("哑铃") || eq.contains("壶铃") || eq.contains("dumbbell") || eq.contains("kettlebell") {
            return "单只"
        }
        return "每边"
    }

    var loadMode: ExerciseLoadMode {
        let timed = !sets.isEmpty && sets.allSatisfy { $0.durationSeconds != nil }
        return ExerciseVisibleCatalog.loadMode(id: libraryID, name: displayName, equipment: equipment, isTimed: timed)
    }

    var showsWeightInput: Bool {
        switch loadMode {
        case .timed: return false
        case .weighted, .assisted: return true
        case .bodyweight:
            if let useAddedWeight { return useAddedWeight }
            return sets.contains { $0.hasActualEntry && $0.weight > 0 }
        }
    }

    var weightColumnLabel: String {
        let u = effectiveWeightUnit.label
        switch loadMode {
        case .assisted: return "辅助 \(u)"
        case .bodyweight: return effectiveUnilateral ? "单侧附加 \(u)" : "附加 \(u)"
        case .weighted, .timed:
            if effectiveUnilateral { return "单侧 \(u)" }
            if effectivePerSideLoad { return "\(perSideShortLabel) \(u)" }
            return u
        }
    }

    var effectiveUnilateral: Bool {
        guard !isCardioExercise else { return false }
        if let isUnilateral { return isUnilateral }
        if sets.contains(where: \.isUnilateralSet) { return true }
        return ExerciseVisibleCatalog.isUnilateral(id: libraryID, name: displayName)
    }

    var effectiveSplitSides: Bool {
        effectiveUnilateral && (splitSides == true || sets.contains(where: \.isSplitSides))
    }

    /// 动作口径的单组容量（统一为 kg）：分左右侧按左+右实算；显式 weightBasis 优先；旧记录沿用单侧 ×2 规则。
    func setVolume(_ set: TrainingSet) -> Double {
        guard set.validCompletion && !set.isTimedOrCardio && set.setKind != .warmup else { return 0 }
        if set.isSplitSides { return set.volume }
        if isSingleSharedDumbbell {
            return set.weight * Double(set.reps)
        }
        if let weightBasis {
            return set.weight * Double(set.reps) * (weightBasis == .perSide ? 2.0 : 1.0)
        }
        if set.unilateral != nil { return set.volume }
        return set.volume * (effectiveUnilateral ? 2.0 : 1.0)
    }

    /// 供训练总结、历史记录等场景统一展示单组重量与次数（支持 lbs 与 (左50+右50) 双边表达）。
    func formattedSetLine(_ set: TrainingSet) -> String {
        if set.hasCardioMetrics || (set.durationSeconds != nil && !set.cardioSummaryLabel.isEmpty) {
            return set.cardioSummaryLabel.isEmpty ? "\(set.durationSeconds ?? 0) 秒" : set.cardioSummaryLabel
        }
        if let sec = set.durationSeconds { return "\(sec) 秒" }
        let unit = effectiveWeightUnit
        if set.isSplitSides {
            let lw = unit.formatDisplay(set.leftWeight ?? set.weight)
            let rw = unit.formatDisplay(set.rightWeight ?? set.weight)
            let lr = set.leftReps ?? set.reps
            let rr = set.rightReps ?? set.reps
            if (set.leftWeight ?? set.weight) <= 0 && (set.rightWeight ?? set.weight) <= 0 {
                return lr == rr ? "左/右各 \(lr) 次" : "左 \(lr) 次 + 右 \(rr) 次"
            }
            if lr == rr {
                return "(左\(lw)+右\(rw)) \(unit.label) × \(lr)"
            }
            return "(左\(lw)×\(lr) + 右\(rw)×\(rr)) \(unit.label)"
        }
        guard set.weight > 0 else { return "\(set.reps) 次" }
        let w = unit.formatDisplay(set.weight)
        if effectivePerSideLoad || effectiveUnilateral {
            return "(左\(w)+右\(w)) \(unit.label) × \(set.reps)"
        }
        return "\(w) \(unit.label) × \(set.reps)"
    }

    var totalVolume: Double { sets.reduce(0) { $0 + setVolume($1) } }

    /// 分侧记录中左右容量差 > 10% 时返回弱侧提示（供日报/周报/完成页洞察使用）。
    var unilateralImbalance: (weakerSide: String, diffPercent: Int)? {
        let splitDone = sets.filter { $0.validCompletion && $0.isSplitSides && $0.setKind != .warmup }
        guard !splitDone.isEmpty else { return nil }
        let leftTotal = splitDone.reduce(0.0) { $0 + $1.leftSideVolume }
        let rightTotal = splitDone.reduce(0.0) { $0 + $1.rightSideVolume }
        let top = max(leftTotal, rightTotal)
        guard top > 0 else { return nil }
        let pct = Int(((abs(leftTotal - rightTotal) / top) * 100.0).rounded())
        guard pct > 10 else { return nil }
        return (leftTotal < rightTotal ? "左侧" : "右侧", pct)
    }

    /// 「这算有氧还是力量」的唯一判据。
    /// 显式写过就听显式值；没写过才回落到分类器的启发式，
    /// 这样以后再加器械或改名，都不会让同一条记录换个页面就换性质。
    var effectiveKind: ExerciseKind { isCardioExercise ? .cardio : .strength }

    var isCardioExercise: Bool {
        if let kind { return kind == .cardio }
        if BojiExerciseClassifier.isCardioIdentity(libraryID: libraryID, name: displayName, muscle: muscle) { return true }
        // 单组里已经落了距离/爬升/器械，说明这条记录本身就是有氧，不再看名字。
        return sets.contains(where: { $0.hasCardioMetrics || $0.runTrackID != nil || $0.runMode != nil })
    }

    var cardioDurationSeconds: Int? {
        guard isCardioExercise else { return nil }
        let seconds = sets.compactMap(\.durationSeconds).filter { $0 > 0 }.reduce(0, +)
        return seconds > 0 ? seconds : nil
    }

    var isRunningExercise: Bool {
        if libraryID == "boji-cardio-run" || libraryID == "0684" || libraryID == "0685" { return true }
        if sets.contains(where: { $0.runTrackID != nil || $0.runMode != nil }) { return true }
        guard isCardioExercise else { return false }
        let title = displayName
        return title == "跑步" || title.contains("户外跑") || title.contains("慢跑")
    }
    enum CodingKeys: String, CodingKey { case id, name, muscle, sets, libraryID, equipment, imageURL, gifURL, planID, libraryQuery, deletedSetIDs, workoutSessionID, customExerciseID, customUnit, restSeconds, kind, origin, packID, isUnilateral, splitSides, useAddedWeight, weightUnit, weightBasis }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(name, forKey: .name); try c.encode(muscle, forKey: .muscle); try c.encode(sets, forKey: .sets)
        try c.encodeIfPresent(libraryID, forKey: .libraryID); try c.encodeIfPresent(equipment, forKey: .equipment)
        try c.encodeIfPresent(planID, forKey: .planID)
        try c.encodeIfPresent(imageURL, forKey: .imageURL); try c.encodeIfPresent(gifURL, forKey: .gifURL); try c.encodeIfPresent(libraryQuery, forKey: .libraryQuery)
        try c.encodeIfPresent(deletedSetIDs, forKey: .deletedSetIDs); try c.encodeIfPresent(workoutSessionID, forKey: .workoutSessionID)
        try c.encodeIfPresent(customExerciseID, forKey: .customExerciseID); try c.encodeIfPresent(customUnit, forKey: .customUnit)
        // Explicit null resets an override; old clients omit this key entirely.
        try c.encode(restSeconds, forKey: .restSeconds)
        // 新字段：旧版本客户端读到会忽略；旧数据没有这个键时按分类器推断。
        try c.encodeIfPresent(kind, forKey: .kind)
        // BUILD196-fix 问题6(a)：origin/packID 是可选字段，旧客户端解码时会忽略未知键，旧数据读到为 nil。
        try c.encodeIfPresent(origin, forKey: .origin)
        try c.encodeIfPresent(packID, forKey: .packID)
        try c.encodeIfPresent(isUnilateral, forKey: .isUnilateral)
        try c.encodeIfPresent(splitSides, forKey: .splitSides)
        try c.encodeIfPresent(useAddedWeight, forKey: .useAddedWeight)
        try c.encodeIfPresent(weightUnit, forKey: .weightUnit)
        try c.encodeIfPresent(weightBasis, forKey: .weightBasis)
    }
}

struct Meal: Identifiable, Codable {
    var id = UUID()
    var name: String
    var category: String
    var calories: Double
    var protein: Double
    var carbs: Double
    var fat: Double
    var photoFilename: String?
    var photoRemoteID: String? = nil
    var sourceAIJobID: String?
    var estimated: Bool?
    var portion: String? = nil
    var recognitionConfidence: Double? = nil
    var estimateNotes: [String]?
    var components: [FoodComponent]? = nil
    var consumedFraction: Double? = nil
    var nutritionKnown: Bool? = nil
    // Phase 3: provenance/uncertainty survives the draft -> formal record path.
    var requiresReview: Bool? = nil
    var nutritionSources: [String]? = nil
    var placementConflictDates: [String]? = nil
    var placementConfirmedAt: Date? = nil
    /// BUILD178：登记时刻。新建的餐自动带上；旧记录解码为 nil（时间轴退回按餐别估计）。
    var loggedAt: Date? = Date()
    var eatenAt218: Date? = nil
    var eatenMinute218: Int? = nil
    var hasNutrition: Bool { nutritionKnown != false }
}

/// Field-level merge for concurrent meal edits. The editor passes the snapshot
/// it opened with; only fields the user actually changed overwrite the current
/// record. A cloud merge can therefore combine one device's calories with
/// another device's protein instead of letting the whole meal snapshot win.
enum MealNutritionMerge {
    static func merged(edited: Meal, base: Meal?, current: Meal) -> Meal {
        guard let base else { return applyingAll(edited, to: current) }
        var result = current
        if edited.name != base.name { result.name = edited.name }
        if edited.category != base.category { result.category = edited.category }
        if edited.eatenAt218 != base.eatenAt218 || edited.eatenMinute218 != base.eatenMinute218 {
            result.eatenAt218 = edited.eatenAt218
            result.eatenMinute218 = edited.eatenMinute218
        }
        // A known/unknown change must retain that observation's nutrient values.
        let structureChanged = edited.components != base.components || edited.consumedFraction != base.consumedFraction || edited.nutritionKnown != base.nutritionKnown
        let currentStructureChanged = current.components != base.components || current.consumedFraction != base.consumedFraction || current.nutritionKnown != base.nutritionKnown
        let editedNutritionChanged = structureChanged || edited.calories != base.calories || edited.protein != base.protein ||
            edited.carbs != base.carbs || edited.fat != base.fat || edited.nutritionKnown != base.nutritionKnown
        switch nutritionSource(editedStructureChanged: structureChanged,
                               currentStructureChanged: currentStructureChanged,
                               editedNutritionChanged: editedNutritionChanged) {
        case .edited:
            copyNutrition(from: edited, to: &result)
        case .current:
            break
        case .independent:
            if edited.calories != base.calories { result.calories = edited.calories }
            if edited.protein != base.protein { result.protein = edited.protein }
            if edited.carbs != base.carbs { result.carbs = edited.carbs }
            if edited.fat != base.fat { result.fat = edited.fat }
            if edited.nutritionKnown != base.nutritionKnown { result.nutritionKnown = edited.nutritionKnown }
        }
        return result
    }
    enum NutritionSource { case edited, current, independent }
    /// A structural edit makes nutrition one observation. Concurrent nutrition
    /// edits prefer the editor/local observation as a whole; metadata-only edits
    /// keep the current/remote observation. Pure scalar edits remain independent.
    static func nutritionSource(editedStructureChanged: Bool, currentStructureChanged: Bool,
                                editedNutritionChanged: Bool) -> NutritionSource {
        guard editedStructureChanged || currentStructureChanged else { return .independent }
        return editedNutritionChanged ? .edited : .current
    }
    private static func copyNutrition(from meal: Meal, to result: inout Meal) {
        result.calories = meal.calories; result.protein = meal.protein
        result.carbs = meal.carbs; result.fat = meal.fat
        result.components = meal.components; result.consumedFraction = meal.consumedFraction
        result.nutritionKnown = meal.nutritionKnown
    }
    private static func applyingAll(_ edited: Meal, to current: Meal) -> Meal {
        var result = current
        result.name = edited.name
        result.category = edited.category
        result.eatenAt218 = edited.eatenAt218
        result.eatenMinute218 = edited.eatenMinute218
        result.calories = edited.calories
        result.protein = edited.protein
        result.carbs = edited.carbs
        result.fat = edited.fat
        result.components = edited.components
        result.consumedFraction = edited.consumedFraction
        result.nutritionKnown = edited.nutritionKnown
        return result
    }
}

struct WorkoutBaselineSet: Codable, Equatable {
    var id: UUID
    var exerciseID: UUID
    var unit: String
    var targetSeconds: Int?
    var targetReps: Int? = nil
    var targetWeight: Double? = nil
    var targetRestSeconds: Int? = nil
}

struct WorkoutExecutionBaseline: Codable, Equatable {
    var version = 1
    var capturedAt: Date
    var sets: [WorkoutBaselineSet]
    var restSeconds: Int? = nil
}

struct TrainingFeedback: Codable, Equatable {
    var version: Int
    var status: String
    var reason: String
    var evidence: [String]
    var next_step: String
    var supported: Bool { version == 1 && ["green", "yellow", "red", "gray"].contains(status) }
    var presentation: TrainingFeedback { supported ? self : .legacy }
    var title: String {
        if reason == "rest_day" { return "按计划休息" }
        switch status { case "green": return "执行到位"; case "yellow": return "还有提升空间"; case "red": return "优先调整"; default: return "暂不评价" }
    }
    var symbol: String {
        switch status { case "green": return "checkmark.circle"; case "yellow": return "arrow.triangle.2.circlepath"; case "red": return "exclamationmark.triangle"; default: return reason == "rest_day" ? "moon" : "minus.circle" }
    }
    static let legacy = TrainingFeedback(version: 1, status: "gray", reason: "legacy_report",
        evidence: ["这份旧分析没有训练反馈标签，不能按后来修改的记录补判颜色。"],
        next_step: "原报告继续可读；需要新反馈时，按核对后的记录重新生成分析。")
    static let preview = TrainingFeedback(version: 1, status: "gray", reason: "debug_preview",
        evidence: ["这是开发预览，只用于查看日报界面，不评价实际训练。"],
        next_step: "联网账号生成日报后，将按提交的记录展示真实反馈。")
}

struct WorkoutPauseInterval: Codable, Equatable {
    var start: Date
    var end: Date?
}

struct WorkoutSession: Identifiable, Codable {
    var id: UUID
    var startedAt: Date?
    var endedAt: Date?
    var savedAt: Date?
    var linkedDeviceWorkoutID: String?
    var executionBaseline: WorkoutExecutionBaseline? = nil
    var cancelledAt: Date? = nil
    var pauseIntervals: [WorkoutPauseInterval]? = nil
    var sessionKind: WorkoutSessionKind? = nil
    var cardioDetail: CardioSessionDetail? = nil
    var watchImportID: UUID? = nil
    /// BUILD214：事后补记的场次（不是当时实时计时的）。算训练天数、训练量和个人最佳；界面上标「补记」。旧数据为 nil。
    var backfilledAt: Date? = nil
    /// BUILD216：从 Apple 健康导入的外部运动原 ID（骑行、徒步、游泳等）。独立保存以防跨设备或离线时重复展示/重复导入。
    var importedHealthWorkoutID: String? = nil
    /// BUILD219：用户在训练页顶栏左侧自定义的本场训练标题（可选，旧数据为 nil）。
    var customTitle: String? = nil
    func pausedSeconds(through now: Date) -> TimeInterval {
        (pauseIntervals ?? []).reduce(0) { total, interval in
            let begin = max(startedAt ?? interval.start, interval.start)
            let end = min(endedAt ?? now, interval.end ?? now)
            return total + max(0, end.timeIntervalSince(begin))
        }
    }
}


struct DayLog: Codable {
    var diet218: DietDay218? = nil
    var _schedule_version: Int? = nil
    var _body_version: Int? = nil
    var _meal_version: Int? = nil
    var insightEvents: [ClubInsightEvent]? = nil
    var insightFeedback: [ClubInsightFeedback]? = nil
    var goalVersions: [ClubGoalVersion]? = nil
    var planVersions: [ClubPlanVersion]? = nil
    var exercises: [Exercise] = []
    var meals: [Meal] = []
    var health: HealthDay?
    var weeklyReview: WeeklyReview?
    var weeklyReviewHistory: [WeeklyReview]? = nil
    var deletedWeeklyReviewIDs: [String]? = nil
    var workoutSavedAt: Date?
    // Optional additions keep all pre-0.13.18 records decodable.
    var workoutStartedAt: Date?
    var workoutEndedAt: Date?
    var workoutTitle: String? = nil
    var linkedDeviceWorkoutID: String?
    var nutritionTarget: NutritionTarget?
    var bodyWeight: BodyWeightEntry?
    var bodyMeasurements: [BodyWeightEntry]? = nil
    var deletedBodyMeasurementIDs: [String]? = nil
    var workoutSessions: [WorkoutSession]? = nil
    var deletedWorkoutSessionIDs: [String]? = nil
    /// 用户删掉这一天的训练后写入。云同步和周计划不能把已删安排铺回来，直到这一天又新增训练。
    var trainingClearedAt: Date? = nil
    var activeWorkoutSessionID: UUID? = nil
    var planCycle: TrainingCycle? = nil
    var planActions: [PlanLifecycleAction]? = nil
    var mealCompletion: MealCompletion? = nil
    var movedFromDate: String? = nil
    var plannedMoveDestination: String? = nil
    // B1：顺延记录（可选字段，旧数据解码为 nil）。
    var planShifts: [PlanShiftRecord]? = nil
    // D3：阶段报告（挂在结束日期上；旧数据解码为 nil）。
    var phaseReports: [PhaseReport]? = nil
    // Boji Sense：AirPods 有氧跑姿与稳定性报告（可选字段，兼容历史存档）。
    var airpodsPostureReports: [AirPodsRunPostureReport]? = nil
    /// BUILD214：过去某天有安排但没练，用户点了「标为没练」。日历改成灰点「没练」，不再提示待补。旧数据为 nil。
    var missedMarkedAt: Date? = nil
    var withoutReportPrivateHealth: DayLog {
        var copy = self
        copy.health = nil
        copy.linkedDeviceWorkoutID = nil
        if copy.bodyWeight?.source == "healthkit" { copy.bodyWeight = nil }
        copy.bodyMeasurements = copy.bodyMeasurements?.filter { $0.source != "healthkit" }
        if let sessions = copy.workoutSessions {
            copy.workoutSessions = sessions.map { session in
                var value = session
                value.linkedDeviceWorkoutID = nil
                return value
            }
        }
        return copy
    }
    /// 云端 AI 已同意时，保留可以交给 AI 分析的 Apple 健康汇总（见 HealthDay.aiSummary）；
    /// 手表训练关联、HealthKit 体重样本等仍然剥掉。没同意就和 withoutReportPrivateHealth 完全一样。
    func reportLog(includeHealth: Bool) -> DayLog {
        var copy = withoutReportPrivateHealth
        if includeHealth, let summary = health?.aiSummary, summary.hasAIData { copy.health = summary }
        return copy
    }
    var mealsComplete: Bool { !meals.isEmpty && mealCompletion?.signature == MealCompletion.signature(meals) }
    var trainingLog: DayLog {
        // BUILD183 #11：往空白的一天加动作（挑动作 / 套训练包 / 采纳 AI 计划）时不会建场次，
        // 原来这里在「没有场次」时直接返回空——首页「开始训练」看整天有动作，打开训练页却是「还没有动作」。
        // 现在：没有场次 = 整天就是这一场；场次 ID 悬空（删除 / 撤销 / 云合并竞态）时退到最后一个没取消的场次，
        // 只有所有场次都被取消了才返回空（BUILD181 防的「把历史动作重复算进当前场次」只会出现在多场次的日子，这样同样防住）。
        guard let sessions = workoutSessions, !sessions.isEmpty else { return self }
        let alive = sessions.filter { $0.cancelledAt == nil }
        guard let activeSession = alive.first(where: { $0.id == activeWorkoutSessionID }) ?? alive.last else {
            var empty = self
            empty.exercises = []
            empty.workoutSessions = nil
            empty.activeWorkoutSessionID = nil
            return empty
        }
        let active = activeSession.id
        var result = self
        // 还没归到任何场次的动作（刚加进来、尚未同步）也属于当前这一场。
        result.exercises = exercises.filter { $0.workoutSessionID == active || $0.workoutSessionID == nil }
        result.workoutTitle = activeSession.customTitle ?? workoutTitle
        result.workoutSessions = nil; result.activeWorkoutSessionID = nil
        return result
    }
    var hasUnconfirmedTraining: Bool {
        guard let sessions = workoutSessions, !sessions.isEmpty else { return completedSets > 0 && workoutSavedAt == nil }
        return sessions.contains { session in
            session.cancelledAt == nil && session.savedAt == nil && exercises.contains { $0.workoutSessionID == session.id && $0.sets.contains(where: \.validCompletion) }
        }
    }
    var isTrainingConfirmed: Bool { confirmedTraining.hasTraining && !hasUnconfirmedTraining }
    /// 已确认保存的场次。同一天可能有多场：一场已确认、另一场尚未确认时，
    /// 统计与趋势仍应使用已确认场次，不能因为它被整天布尔值隐藏。
    var confirmedWorkoutSessions: [WorkoutSession] {
        (workoutSessions ?? []).filter { $0.savedAt != nil && $0.cancelledAt == nil }
    }
    /// 保存后的执行事实。进行中数据仍用 completedSets/timedSeconds 展示，
    /// 历史汇总、趋势和洞察统一使用 confirmedTraining，避免各页面另写筛选。
    struct ConfirmedTraining {
        let exercises: [Exercise]
        let elapsedSeconds: Int
        var sets: [TrainingSet] { exercises.flatMap(\.sets).filter(\.validCompletion) }
        var completedSets: Int { sets.count }
        var repetitions: Int { sets.filter { $0.durationSeconds == nil }.reduce(0) { $0 + $1.effectiveReps } }
        var volume: Double { exercises.reduce(0) { $0 + $1.totalVolume } }
        var timedSeconds: Int { sets.reduce(0) { $0 + ($1.durationSeconds ?? 0) } }
        var hasTraining: Bool { completedSets > 0 }
    }
    var confirmedTraining: ConfirmedTraining {
        func seconds(_ start: Date?, _ end: Date?) -> Int {
            guard let start, let end, end > start else { return 0 }
            return Int(end.timeIntervalSince(start))
        }
        if let sessions = workoutSessions, !sessions.isEmpty {
            let saved = sessions.filter { $0.savedAt != nil && $0.cancelledAt == nil }
            let ids = Set(saved.map(\.id))
            let exercises = exercises.filter { $0.workoutSessionID.map(ids.contains) ?? false }
            let completedIDs = Set(exercises.filter { $0.sets.contains(where: \.validCompletion) }.compactMap(\.workoutSessionID))
            let elapsed = saved.filter { completedIDs.contains($0.id) }.reduce(0) { $0 + max(0, seconds($1.startedAt, $1.endedAt) - Int($1.pausedSeconds(through: $1.endedAt ?? Date()))) }
            return ConfirmedTraining(exercises: exercises, elapsedSeconds: elapsed)
        }
        guard workoutSavedAt != nil, completedSets > 0 else {
            return ConfirmedTraining(exercises: [], elapsedSeconds: 0)
        }
        return ConfirmedTraining(exercises: exercises, elapsedSeconds: seconds(workoutStartedAt, workoutEndedAt))
    }
    var hasConfirmedTraining: Bool { confirmedTraining.hasTraining }
    var confirmedCompletedSets: Int { confirmedTraining.completedSets }
    var volume: Double { exercises.reduce(0) { $0 + $1.totalVolume } }
    var completedSets: Int { exercises.flatMap(\.sets).filter(\.validCompletion).count }
    var totalSets: Int { exercises.reduce(0) { $0 + $1.sets.count } }
    var timedSeconds: Int { exercises.flatMap(\.sets).filter(\.validCompletion).reduce(0) { $0 + ($1.durationSeconds ?? 0) } }
    var unknownNutritionMeals: Int { meals.filter { !$0.hasNutrition }.count }
    var knownMeals: [Meal] { meals.filter(\.hasNutrition) }
    var calories: Double { knownMeals.reduce(0) { $0 + $1.calories } }
    var protein: Double { knownMeals.reduce(0) { $0 + $1.protein } }
    var carbs: Double { knownMeals.reduce(0) { $0 + $1.carbs } }
    var fat: Double { knownMeals.reduce(0) { $0 + $1.fat } }
}

struct ProfileFactMeta: Codable, Equatable {
    var sourceKind: String
    var confirmedAt: String?
    var revision: Int?
    var known: Bool { ["confirmed", "legacy_recorded"].contains(sourceKind) }
}

struct MemberProfile: Codable, Equatable {
    var nickname = "薄肌新成员"
    var identityVersion: Int?
    var avatarID: String?
    var avatarImage: Data?
    var gender: String?
    var ageGroup: String? = nil
    var equipmentExclusions: [String]? = nil
    var age = 28
    var height: Double = 175
    var weight: Double = 68
    var goal = "增肌"
    var experience = "新手"
    var venue = "健身房"
    var daysPerWeek = 3
    var focus = "全身"
    var equipment: String?
    var equipmentOther: String?
    var sessionMinutes: Int?
    var limitations: String?
    var trainingDays: [Int]?
    var dailyActivity: String?
    var nutritionContext: String?
    var homeTrainingDays: [Int]?
    var planDurationDays: Int? = nil
    // E7：目标体重（目标概念，与资料体重/实测体重不同；nil=未设置）。
    var targetWeightKg: Double? = nil
    /// 选填体脂率（%）。
    var bodyFatPercent: Double? = nil
    /// 兼容早期后端字段的 provenance 映射；新架构下统一以标准字段实值为准，不再锁死生成。
    var factState: [String: ProfileFactMeta]? = nil

    /// 必须与服务端 `/opt/bojiclub-account/public/profile-facts.php` 的 goal 白名单逐字一致：
    /// 增肌塑形 / 减脂瘦身 / 紧致线条 / 提升力量 / 养成运动习惯。
    /// 旧值「力量提升」「体能保持」不在白名单里，提交 AI 任务会被 profile-facts.php:84 判 422，
    /// 再被 index.php 的 Throwable 兜底改写成「账号服务暂时不可用」——用户看到的是一句假的服务故障。
    /// 下面的 normalizedGoal 负责把存量旧值折算成白名单值。
    static let standardGoals = ["增肌塑形", "减脂瘦身", "紧致线条", "提升力量", "养成运动习惯"]
    /// 服务端 experience 白名单是 新手 / 有基础 / 进阶；旧值「有一定基础」「初级」都会被判 422。
    static let standardExperiences = ["新手", "有基础", "进阶"]

    /// 老版本已经把「力量提升」「体能保持」「有一定基础」写进了本地 state 和云端 profiles 表，
    /// 所以归一化必须认旧值，否则升级后的用户只是把 422 换了个地方触发。
    static func normalizedGoal(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if standardGoals.contains(trimmed) { return trimmed }
        if trimmed.contains("增肌") { return "增肌塑形" }
        if trimmed.contains("减脂") || trimmed.contains("瘦") { return "减脂瘦身" }
        if trimmed.contains("紧致") { return "紧致线条" }
        if trimmed.contains("力量") { return "提升力量" }
        if trimmed.contains("习惯") || trimmed.contains("保持") || trimmed.contains("体能") || trimmed.contains("维持") { return "养成运动习惯" }
        return "增肌塑形"
    }

    static func normalizedExperience(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if standardExperiences.contains(trimmed) { return trimmed }
        if trimmed.contains("进阶") || trimmed.contains("资深") || trimmed.contains("高阶") { return "进阶" }
        if trimmed.contains("基础") { return "有基础" }
        if trimmed.contains("初学") || trimmed.contains("零") || trimmed == "初级" { return "新手" }
        return "新手"
    }

    var normalizedGoal: String { Self.normalizedGoal(goal) }
    var normalizedExperience: String { Self.normalizedExperience(experience) }

    var effectiveTrainingDays: [Int] {
        if let days = trainingDays, !days.isEmpty { return days }
        return Array([1, 3, 5, 2, 4, 6, 7].prefix(max(1, min(7, daysPerWeek))))
    }

    var hasCompletedCoreProfile: Bool {
        legacyBasicsValid
        && !goal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && !experience.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && !effectiveTrainingDays.isEmpty
        && (venue != "在家" || !(equipment ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    var canPrepareTrainingPlan: Bool {
        missingPlanFields131.isEmpty
    }

    var v2PlanProfile: [String: JSONValue] {
        var result: [String: JSONValue] = [
            "goal": .string(Self.normalizedGoal(goal)),
            "experience": .string(Self.normalizedExperience(experience)),
            "venue": .string(venue),
            "sessionMinutes": .number(Double(sessionMinutes ?? 45)),
            "age": .number(Double(age)),
            "height": .number(height),
            "weight": .number(weight),
            "ageGroup": .string(age < 18 ? "minor" : "adult"),
            "equipment": .array((equipment ?? "").split(separator: "、").map { .string(String($0)) }),
            "trainingDays": .array(effectiveTrainingDays.map { .number(Double($0)) }),
            "daysPerWeek": .number(Double(effectiveTrainingDays.count))
        ]
        // 可选文本字段：空串不要往上送。服务端把这些当成「覆盖值」校验，
        // 空串既不是合法长度也不是合法内容，会让整次计划生成直接 422
        // （表现就是横幅上那句「资料内容长度不正确」）。没填就不传，让服务端沿用已确认事实。
        func putText(_ key: String, _ raw: String?) {
            guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return }
            result[key] = .string(trimmed)
        }
        putText("focus", focus)
        putText("limitations", limitations)
        putText("equipmentOther", equipmentOther)
        // BUILD178f #6：日常活动量与饮食评估方式原来没传给 AI 计划（服务端 clean_profile_context 会读）。
        putText("dailyActivity", dailyActivity)
        putText("nutritionContext", nutritionContext)
        if let gender, !gender.isEmpty { result["gender"] = .string(gender) }
        if let bodyFatPercent { result["bodyFatPercent"] = .number(bodyFatPercent) }
        if let targetWeightKg { result["targetWeightKg"] = .number(targetWeightKg) }
        if let equipmentExclusions { result["equipmentExclusions"] = .array(equipmentExclusions.map(JSONValue.string)) }
        if let homeTrainingDays { result["homeTrainingDays"] = .array(homeTrainingDays.map { .number(Double($0)) }) }
        return result
    }
    var aiProfile: MemberProfile { var copy = self; copy.identityVersion = nil; copy.avatarID = nil; copy.avatarImage = nil; copy.nickname = "薄肌成员"; return copy }

    func isFactConfirmed(_ field: String) -> Bool {
        if let meta = factState?[field], !meta.known { return false }
        switch field {
        case "age_years", "age_group", "height_cm", "profile_weight_kg":
            return legacyBasicsValid
        case "sex_for_nutrition":
            return ["男", "女"].contains(gender ?? "")
        case "equipment":
            return venue != "在家" || !(equipment ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case "training_days", "days_per_week":
            return !effectiveTrainingDays.isEmpty
        case "session_minutes":
            return (sessionMinutes ?? 45) > 0
        default:
            return true
        }
    }
    private var legacyBasicsValid: Bool {
        (18...100).contains(age) && (50...250).contains(height) && (20...400).contains(weight)
    }
    /// All standard profile body numbers feed nutrition & planning cleanly once valid,
    /// while respecting explicit draft/unconfirmed provenance entries in `factState`.
    var hasConfirmedBasics: Bool {
        legacyBasicsValid && ["age_years", "height_cm", "profile_weight_kg"].allSatisfy {
            factState?[$0]?.known ?? true
        }
    }
}

struct NutritionTarget: Codable, Equatable {
    var caloriesMin: Double
    var caloriesMax: Double
    var proteinMin: Double
    var proteinMax: Double
    var fatMin: Double
    var fatMax: Double
    var meals: Int
    var note: String

    var maintenanceMin: Double? = nil
    var maintenanceMax: Double? = nil
    var strategy: String? = nil
    var calculationVersion: Int? = nil
    var generalGuidanceOnly: Bool? = nil
    var isCustomOverride: Bool? = nil
    var customCarbsGrams: Double? = nil
    var updatedAt: Date? = nil

    struct FormulaBreakdown: Equatable {
        let ready: Bool
        let bmr: Double
        let activityFactor: Double
        let activityLabel: String
        let tdee: Double
        let goalMultiplier: Double
        let goalLabel: String
        let suggestedCalories: Double
        let formulaName: String
        let summaryLines: [String]
    }

    var targetCaloriesMid: Double {
        let mid = (caloriesMin + caloriesMax) / 2
        return mid > 0 ? mid : 2000
    }
    var targetProteinGrams: Double {
        let mid = (proteinMin + proteinMax) / 2
        return mid > 0 ? mid : 120
    }
    var targetFatGrams: Double {
        let mid = (fatMin + fatMax) / 2
        return mid > 0 ? mid : 55
    }
    var targetCarbsGrams: Double {
        if let customCarbsGrams, customCarbsGrams > 0 { return customCarbsGrams }
        return max(60, (targetCaloriesMid - targetProteinGrams * 4 - targetFatGrams * 9) / 4)
    }

    static func breakdown(for profile: MemberProfile) -> FormulaBreakdown {
        guard profile.hasConfirmedBasics else {
            return FormulaBreakdown(
                ready: false,
                bmr: 0,
                activityFactor: 1.2,
                activityLabel: "待补充基础资料",
                tdee: 0,
                goalMultiplier: 1.0,
                goalLabel: profile.normalizedGoal,
                suggestedCalories: 0,
                formulaName: "Mifflin-St Jeor 基础代谢 + 训练活动系数",
                summaryLines: [
                    "补充性别、年龄、身高、体重与健身目标后自动推算每日建议热量",
                    "推算仅作基线参考，随时可手动改为自定义目标"
                ]
            )
        }
        let weight = profile.weight.isFinite ? max(20, min(400, profile.weight)) : 68
        let height = profile.height.isFinite ? max(100, min(250, profile.height)) : 175
        let age = max(18, min(100, profile.age))
        let genderOffset = profile.gender == "女" ? -161.0 : profile.gender == "男" ? 5.0 : -78.0
        // BUILD178f #6：体脂率原来填了也没用。填了就改用 Katch-McArdle（按去脂体重），肌肉多 / 体脂高的人更准。
        let leanMass: Double? = profile.bodyFatPercent.flatMap { (4...60).contains($0) ? weight * (1 - $0 / 100) : nil }
        let bmr = leanMass.map { (370 + 21.6 * $0).rounded() } ?? (10 * weight + 6.25 * height - 5 * Double(age) + genderOffset).rounded()
        let base = profile.dailyActivity == "日常体力活动较多" ? 1.55 : profile.dailyActivity == "经常站立走动" ? 1.4 : 1.2
        let activityLabel = profile.dailyActivity ?? "久坐办公（默认）"
        let activity = min(1.85, base + Double(max(0, min(7, profile.daysPerWeek))) * 0.035)
        let tdee = min(9000, max(1400, (bmr * activity).rounded()))
        let bmi = BodyProfileAssessment.bmi(profile)
        let special = profile.age < 18 || (profile.nutritionContext != nil && profile.nutritionContext != "普通成人")
        let underweight = bmi.map { $0 < 18.5 } ?? false
        let lose = profile.goal.contains("减脂") && !underweight && !special
        let wantsGain = profile.goal.contains("增肌") || profile.goal.contains("力量")
        let gain = wantsGain && (bmi ?? 24) < 24 && !special
        // BUILD170：缺口/盈余用固定 kcal 区间，而不是百分比——体型小的人 -10% 不到 200 kcal，看不到变化；
        // 体型大的人 +5% 也只有一百来 kcal，增肌几乎没有盈余。
        let deficit = min(500, max(300, (tdee * 0.15).rounded()))
        let surplus = min(350, max(200, (tdee * 0.10).rounded()))
        let suggested = max(1250, lose ? tdee - deficit : gain ? tdee + surplus : tdee)
        let mult = tdee > 0 ? (suggested / tdee * 100).rounded() / 100 : 1.0
        let goalText = lose ? "热量缺口 −\(Int(deficit)) kcal" : gain ? "热量盈余 +\(Int(surplus)) kcal" : (wantsGain && !special ? "增肌重组  维持热量" : "维持热量")
        return FormulaBreakdown(
            ready: true,
            bmr: bmr,
            activityFactor: (activity * 100).rounded() / 100,
            activityLabel: "\(activityLabel) + 每周\(profile.daysPerWeek)练",
            tdee: tdee,
            goalMultiplier: mult,
            goalLabel: goalText,
            suggestedCalories: suggested,
            formulaName: leanMass == nil ? "Mifflin-St Jeor 静态代谢 × 活动与周频" : "Katch-McArdle 去脂体重代谢 × 活动与周频",
            summaryLines: [
                leanMass.map { "1. 基础代谢 BMR = 370 + 21.6 × 去脂体重 \($0.formatted(.number.precision(.fractionLength(1))))kg（体重 \(Int(weight.rounded()))kg × (1 − 体脂 \(profile.bodyFatPercent?.formatted(.number.precision(.fractionLength(0...1))) ?? "")%)）≈ \(Int(bmr)) kcal" }
                    ?? "1. 基础代谢 BMR = 10×\(Int(weight.rounded()))kg + 6.25×\(Int(height.rounded()))cm − 5×\(profile.age < 18 ? "\(profile.age)岁（成人公式下限 18）" : "\(age)岁") \(genderOffset >= 0 ? "+\(Int(genderOffset))" : "\(Int(genderOffset))") ≈ \(Int(bmr)) kcal",
                "2. 每日消耗 TDEE = \(Int(bmr)) × \((activity * 100).rounded() / 100) ≈ \(Int(tdee)) kcal",
                "3. 目标：\(goalText) → \(Int(suggested)) kcal（蛋白按 \((lose || wantsGain) && !special ? (gain ? "1.6–2.0" : "1.6–2.2") : "1.2–1.6") g/kg、脂肪按 0.8–1.0 g/kg 分配）"
            ]
        )
    }

    static func estimate(_ profile: MemberProfile) -> NutritionTarget {
        guard profile.hasConfirmedBasics else {
            return NutritionTarget(caloriesMin: 0, caloriesMax: 0, proteinMin: 0, proteinMax: 0,
                fatMin: 0, fatMax: 0, meals: 3,
                note: "还没有确认年龄、身高和资料体重，暂不生成个性化热量与蛋白目标。你可以先记录饮食；补齐并核对资料后再计算，未填写的数值不会用示例数代替。",
                maintenanceMin: nil, maintenanceMax: nil, strategy: "需要核对资料", calculationVersion: 1,
                generalGuidanceOnly: true, updatedAt: Date())
        }
        let weight = profile.weight.isFinite ? max(20, min(400, profile.weight)) : 68
        let calc = breakdown(for: profile)
        let maintenance = calc.tdee
        let bmi = BodyProfileAssessment.bmi(profile)
        let special = profile.age < 18 || (profile.nutritionContext != nil && profile.nutritionContext != "普通成人")
        let underweight = bmi.map { $0 < 18.5 } ?? false
        let lose = profile.goal.contains("减脂") && !underweight && !special
        let wantsGain = profile.goal.contains("增肌") || profile.goal.contains("力量")
        let gain = wantsGain && (bmi ?? 24) < 24 && !special
        // BUILD170：BMI ≥ 24 又选增肌/力量 → 「增肌重组」：维持热量 + 高蛋白，并在说明里讲清原因（原来静默退回维持）。
        let recomposition = wantsGain && !gain && !special && !underweight
        let strategy = special ? "需要个别评估" : lose ? "温和热量缺口" : gain ? "小幅热量盈余" : recomposition ? "增肌重组（维持热量）" : "维持热量与规律训练"
        let calories = calc.suggestedCalories
        let band = max(100, (calories * 0.04).rounded())
        var note = "估算结合身体资料、日常活动和每周训练频率。先观察至少两周的真实记录与体重均值，再决定调整；手表运动热量不直接加回饮食目标。"
        if profile.dailyActivity == nil { note += "目前按主要久坐估算，可在资料页补充日常活动。" }
        if underweight && profile.goal.contains("减脂") { note += "当前 BMI 偏轻，未设置减脂缺口，建议重新确认目标。" }
        if recomposition { note += "当前 BMI 在 24 以上，先不加热量盈余：吃到维持热量、蛋白拉满，力量练起来的同时体脂会慢慢降，比边增重边增肌更划算。" }
        if special { note = "当前情况不适用通用成人减脂或增重算法。保留饮食记录与规律饮食建议，具体目标请结合专业评估。" }
        return NutritionTarget(caloriesMin: max(1200, (calories - band).rounded()), caloriesMax: max(1300, (calories + band).rounded()),
            // 减脂期与重组期蛋白给到 1.6–2.2 g/kg 保肌；增肌期 1.6–2.0；维持 1.2–1.6。
            proteinMin: (weight * ((lose || gain || recomposition) ? 1.6 : 1.2)).rounded(),
            proteinMax: (weight * ((lose || recomposition) ? 2.2 : gain ? 2.0 : 1.6)).rounded(),
            fatMin: (weight*0.8).rounded(), fatMax: (weight*1.0).rounded(),
            meals: 3, note: note, maintenanceMin: (maintenance*0.95).rounded(), maintenanceMax: (maintenance*1.05).rounded(),
            strategy: strategy, calculationVersion: 3, generalGuidanceOnly: special, updatedAt: Date())
    }
}

struct PostDraft: Identifiable, Codable {
    // Legacy records remain decodable; the forum feature has been removed.
    var id = UUID()
    var text: String
    var createdAt = Date()
}

struct CustomExercise: Identifiable, Codable, Equatable {
    var id = UUID()
    var name = ""
    var muscle = ""
    var equipment = ""
    var unit = "次"
    var updatedAt = Date()
    static let muscles = ["胸", "背", "肩", "手臂", "大腿", "臀", "小腿", "核心", "有氧"]
    var normalizedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines).folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "zh_CN")) }
    var valid: Bool { !normalizedName.isEmpty && name.unicodeScalars.count <= 60 && !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) && ["次","秒"].contains(unit) && (muscle.isEmpty || Self.muscles.contains(muscle)) && equipment.unicodeScalars.count <= 60 }
    var bodyPart: String { ["胸":"chest", "背":"back", "肩":"shoulders", "手臂":"upper arms", "大腿":"upper legs", "臀":"glutes", "小腿":"lower legs", "核心":"waist", "有氧":"cardio"][muscle] ?? "" }
    var blankSet: TrainingSet { TrainingSet(reps: unit == "秒" ? 0 : 10, durationSeconds: unit == "秒" ? 30 : nil) }
    func exercise() -> Exercise {
        Exercise(name: name, muscle: muscle.isEmpty ? "未指定" : muscle, sets: (0..<3).map { _ in blankSet }, equipment: equipment.isEmpty ? nil : equipment, customExerciseID: id, customUnit: unit)
    }
}

struct SavedState: Codable {
    var version = 1
    var days: [String: DayLog] = [:]
    var profile = MemberProfile()
    var drafts: [PostDraft] = []
    var importedPlan = ""
    // Optional for compatibility with records saved by version 0.1.
    var appliedAIJobs: [String]?
    var deletedExerciseIDs: [String]?
    var deletedMealIDs: [String]?
    var deletedMediaIDs: [String]?
    var deletedAIJobIDs: [String]?
    var nutritionTarget: NutritionTarget?
    var customExercises: [CustomExercise]? = nil
    var deletedCustomExerciseIDs: [String]? = nil
    // C2：行动状态（可选字段，旧数据解码为 nil）。
    var actionStates: [ClubActionRecord]? = nil
    // E5：自由计划草稿/模板跨设备同步（可选字段，旧数据解码为 nil）。
    var planDrafts: [ManualPlanDraft]? = nil
    var planTemplates: [ManualPlanTemplate]? = nil
    var deletedPlanDraftIDs: [String]? = nil
    var deletedPlanTemplateIDs: [String]? = nil
    // 0.15.0 同步契约标记：>=2 表示本客户端认识 V2 字段（行动状态/草稿模板/目标体重）。
    // 服务端对无标记的旧客户端上传做前向保留；新客户端上传视为权威（删除走软删除标记）。
    var syncSchemaVersion: Int? = 2
}

#if DEBUG
struct ExerciseGuide: Identifiable {
    let id: String
    let name: String
    let muscle: String
    let equipment: String
    let steps: [String]

    // Curated local examples; not represented as an imported GitHub dataset.
    static let samples: [ExerciseGuide] = [
        .init(id: "bench", name: "杠铃卧推", muscle: "胸部", equipment: "杠铃、卧推凳", steps: ["双脚稳定支撑，肩胛收紧。", "选择可控重量，缓慢下放杠铃。", "平稳推起；首次练习请寻求现场指导。"]),
        .init(id: "row", name: "坐姿划船", muscle: "背部", equipment: "划船器械", steps: ["调整坐姿，保持躯干稳定。", "控制手柄拉向身体，避免借力后仰。", "缓慢还原，保持动作范围舒适。"]),
        .init(id: "squat", name: "徒手深蹲", muscle: "腿部", equipment: "自重", steps: ["双脚稳定站立，脚尖自然朝向。", "屈髋屈膝下蹲至可控范围。", "平稳站起，保持呼吸。"]),
        .init(id: "press", name: "哑铃推举", muscle: "肩部", equipment: "哑铃", steps: ["使用可控重量，收紧躯干。", "向上推起，避免过度后仰。", "缓慢下放至舒适位置。"]),
        .init(id: "curl", name: "哑铃弯举", muscle: "手臂", equipment: "哑铃", steps: ["上臂贴近身体。", "屈肘举起哑铃，避免摆动。", "控制速度还原。"]),
        .init(id: "plank", name: "俯卧撑", muscle: "胸部", equipment: "自重", steps: ["双手支撑，保持躯干稳定。", "缓慢屈肘下放。", "推起身体；可按能力采用跪姿。"])
    ]
}



#endif

enum WorkoutEditError: LocalizedError {
    case changed, completed, limit
    var errorDescription: String? {
        switch self {
        case .changed: return "动作已被修改或删除，请重新打开后再更换。"
        case .completed: return "这个动作已全部完成。如需继续训练，请添加新动作，保留已有记录。"
        case .limit: return "保留已完成记录后会超过一天 30 个动作的上限，请先精简未开始的动作。"
        }
    }
}

enum WorkoutEditing {
    // Never rename recorded sets to a different movement or carry over its load.
    static func replacing(_ original: Exercise, with replacement: Exercise, in day: DayLog) throws -> DayLog {

        guard let index = day.exercises.firstIndex(where: { $0.id == original.id }) else { throw WorkoutEditError.changed }
        let current = day.exercises[index]
        let kept = current.sets.filter(\.validCompletion)
        let remaining = current.sets.filter { !$0.validCompletion }.count
        guard remaining > 0 || current.sets.isEmpty else { throw WorkoutEditError.completed }
        guard kept.isEmpty || day.exercises.count < 30 else { throw WorkoutEditError.limit }
        var result = day
        var newExercise = replacement
        newExercise.id = UUID()
        newExercise.workoutSessionID = current.workoutSessionID
        newExercise.planID = current.planID
        newExercise.sets = (0..<max(1, remaining)).map { _ in replacement.customExerciseID != nil ? TrainingSet(reps: replacement.customUnit == "秒" ? 0 : 10, durationSeconds: replacement.customUnit == "秒" ? 30 : nil) : ExerciseMeasurement.blankSet(name: replacement.name, query: replacement.libraryQuery) }
        if kept.isEmpty {
            result.exercises[index] = newExercise
        } else {
            result.exercises[index].sets = kept
            result.exercises[index].deletedSetIDs = Array(Set((current.deletedSetIDs ?? []) + current.sets.filter { !$0.validCompletion }.map { $0.id.uuidString })).sorted()
            result.exercises.insert(newExercise, at: index + 1)
        }
        result.workoutSavedAt = nil
        return result
    }

    static func isProtected(_ day: DayLog) -> Bool {
        day.workoutSavedAt != nil || day.workoutStartedAt != nil || day.exercises.contains { $0.sets.contains(where: \.completed) }
    }
}

enum ExerciseNames {
    static func display(_ name: String, id: String? = nil, query: String? = nil) -> String {
        if let id, let label = byID[id] { return label }
        if let id = byQuery[(query ?? name).lowercased().trimmingCharacters(in: .whitespacesAndNewlines)], let label = byID[id] { return label }
        if name.range(of: "[\\u4E00-\\u9FFF]", options: .regularExpression) != nil { return name }
        return "未匹配动作"
    }

    /// 智能识别「支持的动作」页用：本地动作库全量中文名（运行时统计，不写死竞品数字）。
    static var allLocalizedCatalog: [(id: String, name: String)] {
        byID.map { (id: $0.key, name: $0.value) }.sorted { $0.name < $1.name }
    }

    private static let byID: [String: String] = ["0001": "四分之三仰卧起坐", "0002": "斜凳侧屈", "0003": "仰卧自行车卷腹", "1512": "四足跪姿股四头肌拉伸", "0006": "仰卧交替摸脚跟", "0007": "交替高位下拉", "1368": "脚踝环绕", "3293": "引体向上（射手式）", "3294": "射手俯卧撑", "2355": "臂套悬垂提膝", "2333": "臂套悬垂举腿", "3214": "双臂展开绕环触脚尖", "3204": "直臂过头仰卧起坐", "0009": "助力双杠撑胸", "0011": "助力悬垂提膝", "0010": "双人悬垂举膝下压", "1708": "辅助仰卧小腿拉伸", "1709": "辅助仰卧臀部拉伸", "1710": "辅助仰卧梨状肌拉伸", "0012": "双人仰卧举腿侧推", "0013": "双人仰卧举腿下压", "0014": "双人药球俄罗斯转体", "0015": "助力对握引体向上", "0016": "辅助俯卧大腿后侧拉伸", "1713": "辅助俯卧股四头肌拉伸", "1714": "俯卧辅助股直肌拉伸", "0017": "助力引体向上", "1716": "瑜伽球坐姿辅助拉胸", "1712": "辅助侧卧大腿内侧拉伸", "1758": "辅助仰卧起坐", "1431": "助力反手引体向上", "1432": "助力站姿引体向上（固定器械）", "0018": "毛巾辅助站姿臂屈伸", "0019": "助力双杠臂屈伸", "2364": "助力跪姿宽距胸推（双杠臂屈伸，固定器械）", "3220": "跨步开合跳", "3672": "前后踏步", "1314": "健身球背部挺身", "3297": "后水平", "1405": "站姿胸背拉伸", "1473": "向后跳", "0020": "平衡板", "0968": "弹力带交替弯举", "0969": "弹力带交替两头起", "0970": "弹力带辅助引体向上", "0971": "弹力带辅助健腹轮", "1254": "弹力带卧推", "0980": "弹力带俯身后踢腿", "0972": "弹力带自行车卷腹", "0974": "弹力带窄握下拉", "0975": "弹力带窄距俯卧撑", "0976": "弹力带集中弯举", "3117": "弹力带窄握高位下拉", "3116": "弹力带反握高位下拉", "0977": "弹力带前侧平举", "0978": "弹力带前平举", "1408": "弹力带臀桥", "0979": "弹力带帕洛夫推", "0981": "弹力带折刀卷腹", "0983": "弹力带跪姿单臂下拉", "0985": "弹力带跪姿转体卷腹", "0984": "弹力带仰卧髋内旋", "1002": "弹力带仰卧直腿举腿", "0986": "弹力带单臂高位弯举", "0987": "弹力带单臂单腿分腿蹲", "0988": "弹力带站姿单臂低位划船", "0989": "弹力带单臂转体推胸", "0990": "弹力带坐姿单臂转体划船", "0991": "弹力带穿腿拉", "0992": "弹力带推举起坐", "0993": "弹力带反向飞鸟", "0994": "弹力带反向腕弯举", "0996": "坐姿弹力带髋内旋", "1011": "弹力带坐姿转体", "0997": "弹力带肩推", "1018": "弹力带耸肩", "0998": "弹力带侧向臂屈伸", "0999": "弹力带单腿提踵", "1000": "弹力带单腿抬脚尖", "1001": "弹力带分腿蹲", "1004": "弹力带深蹲", "1003": "弹力带深蹲接划船", "1005": "弹力带站姿卷腹", "1022": "弹力带站姿后束划船", "1007": "弹力带站姿转体卷腹", "1008": "弹力带登台阶", "1009": "弹力带直腿硬拉（臀部）", "1023": "直背弹力带直腿硬拉", "1010": "弹力带直腿硬拉", "1012": "弹力带转体推肩", "1369": "脚踩弹力带双腿提踵", "1013": "弹力带反手下拉", "1014": "弹力带V字两头起", "1015": "弹力带过顶抗旋转推举", "1016": "弹力带腕弯举", "1017": "弹力带Y字举", "0023": "杠铃交替二头弯举", "0024": "杠铃箱式前蹲", "0025": "平板杠铃卧推", "0026": "杠铃箱式深蹲", "1316": "杠铃屈臂上拉", "0027": "杠铃俯身划船", "2407": "臂托板杠铃弯举", "0028": "杠铃高翻推举", "0029": "杠铃前蹲（举重握法）", "0030": "窄握杠铃卧推", "0031": "杠铃弯举", "0032": "杠铃硬拉", "0033": "下斜杠铃卧推", "0034": "下斜杠铃屈臂上拉", "0035": "下斜杠铃窄握碎颅推", "1255": "杠铃下斜上拉", "0036": "杠铃下斜宽距推举", "0037": "下斜杠铃宽握上拉", "0038": "杠铃拖拽弯举", "1370": "杠铃站姿地面提踵", "0039": "杠铃胸前深蹲", "0041": "杠铃前平举", "0040": "杠铃前平举上拉", "0042": "杠铃前蹲", "0043": "杠铃深蹲", "1461": "杠铃全蹲（背面）", "1462": "杠铃全蹲（侧面）", "1545": "杠铃泽奇深蹲", "1409": "杠铃臀桥", "3562": "凳上双腿杠铃臀桥", "0044": "杠铃早安式", "0045": "杠铃断头台卧推", "0046": "杠铃哈克深蹲", "1436": "高杠深蹲", "0047": "上斜杠铃卧推", "1719": "上斜杠铃窄握卧推", "0048": "上斜杠铃反握卧推", "0049": "上斜凳杠铃划船", "0050": "杠铃上斜肩部前平举", "0051": "杠铃杰弗逊深蹲", "0052": "杠铃JM卧推", "0053": "杠铃深蹲跳", "1410": "杠铃侧弓步蹲", "1435": "低杠深蹲", "0054": "杠铃弓步蹲", "1720": "杠铃仰卧颈后臂屈伸", "0055": "杠铃仰卧窄握推举", "0056": "杠铃仰卧窄握臂屈伸", "0057": "杠铃卧姿臂屈伸", "0058": "仰卧杠铃挺髋", "0059": "俯卧杠铃牧师凳弯举", "0061": "仰卧杠铃臂屈伸", "0060": "杠铃仰卧臂屈伸（额前）", "0063": "杠铃窄站距深蹲", "0064": "杠铃单臂俯身划船", "0065": "单臂杠铃地板卧推", "0066": "杠铃单臂侧向硬拉", "0067": "杠铃单臂抓举", "0068": "杠铃单腿深蹲", "0069": "杠铃过顶深蹲", "1411": "俯握杠铃凳上腕弯举", "1412": "仰握杠铃凳上腕弯举", "3017": "潘德雷划船", "1751": "杠铃架上卧推", "0070": "杠铃牧师凳弯举", "0071": "杠铃负重仰卧起坐", "0072": "俯卧上斜杠铃弯举", "0073": "杠铃直臂上拉", "0022": "杠铃仰卧上拉接卧推", "0074": "杠铃架上硬拉", "0075": "杠铃肩后束平举", "0076": "杠铃后束划船", "0078": "杠铃后撤弓步蹲", "0077": "杠铃后撤箭步蹲（变式）", "0079": "杠铃反向腕弯举（变式）", "2187": "反握窄距杠铃卧推", "0080": "反握杠铃弯举", "0118": "反握杠铃俯身划船", "1256": "杠铃反握下斜卧推", "1257": "杠铃反握上斜卧推", "1317": "上斜凳杠铃反握划船", "1721": "杠铃反握仰卧臂屈伸", "0081": "杠铃反握牧师凳弯举", "0082": "杠铃反向腕弯举", "0084": "杠铃滚轮健腹", "0083": "杠铃凳上滚轮健腹", "0085": "杠铃罗马尼亚硬拉", "0086": "杠铃坐姿颈后推举", "0087": "杠铃坐姿布拉德福德推举", "0088": "坐姿杠铃提踵", "1371": "杠铃坐姿提踵", "1718": "坐姿杠铃窄握颈后臂屈伸", "0089": "坐姿杠铃窄握集中弯举", "0090": "坐姿杠铃早安式", "0091": "坐姿杠铃肩推", "0092": "坐姿杠铃颈后臂屈伸", "0094": "杠铃坐姿转体", "0095": "杠铃耸肩", "0096": "杠铃体侧屈（变式）", "0098": "杠铃侧分腿蹲", "0097": "杠铃侧分腿蹲 v. 2", "1756": "杠铃单腿硬拉", "0099": "杠铃分腿蹲", "2799": "杠铃坐姿交替举腿", "2800": "坐姿杠铃交替抬腿", "0100": "杠铃滑雪式摆举", "0101": "杠铃快速深蹲", "2810": "杠铃分腿蹲 v. 2", "0102": "杠铃深蹲（跪姿）", "2798": "杠铃深蹲跳接后撤箭步蹲", "0103": "杠铃站姿健腹轮滚动", "0104": "杠铃背后腕弯举", "0105": "杠铃站姿布拉德福德推举", "1372": "杠铃站姿提踵", "0106": "杠铃窄握弯举", "1456": "窄握站姿杠铃肩推", "2414": "站姿杠铃集中弯举", "0107": "杠铃站姿前平举过头", "0108": "杠铃站姿腿举提踵", "0109": "站姿杠铃过顶臂屈伸", "0110": "站姿杠铃反握弯举", "0111": "杠铃站姿摇摆提踵", "0112": "杠铃站姿转体", "1629": "站姿杠铃宽握弯举", "1457": "杠铃站姿宽握军事推举", "0113": "杠铃宽握弯举", "0114": "杠铃登阶", "0115": "直腿杠铃早安式", "0116": "杠铃直腿硬拉", "0117": "杠铃相扑硬拉", "3305": "杠铃深蹲推举", "0120": "杠铃直立划船", "0119": "杠铃直立划船（变式二）", "0121": "杠铃直立划船（变式三）", "0122": "平板杠铃宽握卧推", "1258": "杠铃宽握反握卧推", "0124": "杠铃宽站距深蹲", "0123": "宽握杠铃直立划船", "0126": "杠铃腕弯举", "0125": "杠铃腕弯举（变式）", "0127": "杠铃泽奇深蹲", "3212": "站立体前屈摸脚尖", "0128": "战绳", "3360": "熊爬", "1259": "辅助抱头拉胸", "0129": "屈膝凳上臂屈伸", "1399": "脚踩地凳上臂屈伸", "0130": "凳上伸髋", "3019": "凳上引体向上", "3639": "仰卧屈膝扭转", "1770": "腿作阻力集中弯举", "0139": "窄握二头引体向上", "0140": "二头肌引体向上", "0137": "自重支撑臂屈伸", "3543": "徒手深蹲跳下", "3544": "上斜侧平板支撑", "1771": "跪姿徒手臂屈伸", "1769": "侧卧自重弯举", "3168": "徒手蹲姿划船", "3167": "毛巾深蹲划船", "1373": "徒手站姿提踵", "3156": "徒手站姿窄距单臂划船", "3158": "徒手站姿窄距划船", "3162": "徒手站姿单臂划船", "3161": "站姿单臂毛巾划船", "3166": "徒手站姿划船", "3165": "站姿毛巾划船", "0138": "倒立支撑", "1374": "跳箱下落单腿站稳", "2466": "桥式登山者（交叉）", "1160": "波比跳", "0870": "仰卧抬臀", "1494": "蝴蝶式内收肌拉伸", "0148": "拉力器交替肩推", "0149": "绳索交替臂屈伸", "3235": "拉力器辅助反向腿弯举", "0150": "宽握高位下拉", "0151": "平板绳索卧推", "1630": "绳索窄握弯举", "1631": "绳索集中弯举", "0152": "膝上绳索集中臂屈伸", "0153": "拉力器交叉高位下拉", "0154": "绳索交叉反向飞鸟", "0155": "拉力器交叉变式", "0868": "绳索弯举", "0157": "拉力器硬拉", "0158": "下斜绳索飞鸟", "1260": "拉力器下斜单臂卧推", "1261": "下斜绳索双臂推胸", "0159": "拉力器下斜坐姿宽距划船", "1632": "绳索拖拽弯举", "0160": "绳索地面坐姿宽握划船", "0161": "拉力器前平举", "0162": "绳索前平举", "0164": "拉力器肩前平举", "0165": "绳索锤式弯举", "1722": "高位绳索过顶臂屈伸（杆把）", "0167": "跪姿绳索高位划船", "0168": "绳索髋内收", "0169": "上斜绳索卧推", "1318": "上斜凳绳索划船", "0171": "上斜绳索飞鸟", "0170": "拉力器上斜飞鸟（健身球上）", "0172": "拉力器上斜下压", "0173": "上斜绳索臂屈伸", "0174": "拉力器柔道翻", "0860": "绳索俯身臂屈伸", "0175": "绳索跪姿卷腹", "3697": "跪姿绳索后束划船", "0176": "跪姿绳索臂屈伸", "2330": "拉力器全幅度高位下拉", "0177": "绳索高位下拉（绳把）", "2616": "V把高位下拉", "0178": "绳索侧平举", "0179": "低位绳索夹胸", "0180": "拉力器低位坐姿划船", "1634": "仰卧绳索弯举", "0182": "仰卧绳索窄握弯举", "0184": "仰卧绳索上拉（绳把）", "0185": "仰卧绳索飞鸟", "0186": "仰卧绳索臂屈伸（变式）", "0188": "中位绳索夹胸", "0189": "绳索单臂俯身划船", "0190": "单臂绳索弯举", "1262": "拉力器单臂下斜胸飞鸟", "1263": "瑜伽球单臂绳索飞鸟", "1264": "瑜伽球上斜单臂绳索飞鸟", "1265": "上斜绳索单臂推胸", "1266": "瑜伽球上斜单臂绳索卧推", "0191": "拉力器单臂侧向俯身平举", "0192": "单臂绳索侧平举", "1633": "绳索单臂牧师凳弯举", "1267": "瑜伽球单臂绳索卧推", "3563": "单臂高位下拉", "1635": "绳索单臂反握牧师凳弯举", "0193": "跪姿绳索单臂高位划船", "1723": "单臂绳索下压", "1636": "双高位绳索弯举", "1637": "瑜伽球绳索过顶弯举", "0194": "绳索过顶臂屈伸（绳把）", "1319": "拉力器掌心旋转划船", "0195": "绳索牧师凳弯举", "1268": "瑜伽球绳索卧推", "0196": "绳索胯下拉", "0198": "拉力器下拉", "0197": "拉力器下拉（专业长杠）", "1638": "绳索下拉弯举", "0201": "直杆绳索下压", "0199": "绳索直臂下压（直杆变式）", "0200": "绳索下压（绳把）", "0202": "绳索后束划船（双拉环）", "0203": "绳索俯身后束划船（绳把）", "0204": "绳索后推", "0205": "拉力器后下拉", "0873": "绳索反向卷腹", "0206": "反握绳索弯举", "2406": "臂托曲杠反握绳索下压", "1413": "绳索单臂反握弯举", "0209": "绳索反握牧师凳弯举", "0210": "绳索反向腕弯举", "0207": "反握绳索下压", "0208": "反握坐姿绳索高位划船", "1320": "拉力器绳索交叉坐姿划船", "1321": "拉力器绳索高位坐姿划船", "1322": "拉力器绳索上斜卧推式划船", "1639": "绳索锤式牧师凳弯举（绳把）", "1724": "高位绳索过顶臂屈伸（绳把）", "1725": "上斜双头绳臂屈伸", "1726": "地板绳索臂屈伸（绳把）", "1640": "单臂绳索锤式牧师凳弯举", "1323": "坐姿绳索划船（绳把）", "0211": "瑜伽球绳索俄罗斯转体", "2144": "坐姿绳索推胸", "0212": "坐姿绳索卷腹", "1641": "坐姿绳索弯举", "0213": "拉力器坐姿高位划船（V把）", "0214": "绳索坐姿交替单臂划船", "1642": "坐姿单臂绳索集中弯举", "1643": "坐姿绳索过顶弯举", "0215": "坐姿绳索反向飞鸟", "0861": "绳索坐姿划船", "0216": "坐姿绳索肩内旋", "2399": "坐姿绳索转体", "0218": "宽握绳索坐姿划船", "0219": "绳索肩推", "0220": "绳索耸肩", "0222": "绳索侧屈", "0221": "波速球绳索侧卷腹", "0223": "绳索侧卷腹", "1717": "绳索深蹲划船", "1644": "蹲姿绳索弯举", "0224": "站姿绳索背后腕弯举", "1375": "站姿绳索提踵", "0225": "高位绳索反向飞鸟", "0226": "站姿绳索卷腹（杆把）", "0874": "站姿绳索卷腹（绳把）", "0227": "拉力器站姿飞鸟", "0228": "绳索站姿后踢腿", "0229": "站姿绳索内侧弯举", "0230": "绳索斜向上提拉", "0231": "站姿单臂绳索下压", "1376": "站姿绳索单腿提踵", "0232": "站姿双头绳下拉", "0233": "站姿绳索后束划船（绳把）", "1727": "站姿单臂反握绳索过顶臂屈伸", "0234": "站姿绳索划船（窄握把）", "0235": "绳索肩外旋", "0236": "拉力器站姿转体划船（V把）", "1269": "拉力器站姿直立交叉夹胸", "0238": "直臂下拉", "0237": "绳索直臂下拉", "0239": "拉力器直背坐姿划船", "0240": "拉力器仰卧反向飞鸟", "2464": "绳索皮划艇划船", "0241": "绳索下压（V把）", "2405": "臂托V把绳索下压", "0242": "绳索收膝反向卷腹", "0243": "绳索水平转体", "0862": "绳索伐木式转体（高位向低位）", "0244": "绳索转体拉背", "1645": "上斜凳双臂绳索弯举", "1728": "绳索双臂俯身臂屈伸", "0245": "反握高位下拉", "1270": "拉力器上胸交叉夹胸", "1324": "拉力器高位划船", "0246": "绳索直立划船", "1325": "拉力器宽握颈后下拉", "0247": "绳索腕弯举", "1407": "屈膝扶墙小腿拉伸", "1377": "靠墙小腿拉伸", "1378": "拉伸带小腿拉伸", "0248": "曲杆杠铃卧姿划船", "2963": "队长椅直腿举腿", "1548": "坐姿伸腿拉伸", "1271": "胸肌与肩前侧拉伸", "0251": "双杠撑胸", "1430": "双杠臂屈伸（综合训练架）", "2462": "直杆双杠臂屈伸", "1272": "健身球胸肌拉伸", "3216": "拍胸俯卧撑", "1326": "反手引体向上", "0253": "窄距对握引体向上", "0257": "膝关节绕环", "1273": "击掌俯卧撑", "0258": "时钟俯卧撑", "1327": "窄握反手引体向上", "0259": "窄距俯卧撑", "2398": "跪姿窄距俯卧撑", "0260": "收膝两头起", "1468": "蟹式转体触脚尖", "0262": "交叉卷腹", "0267": "双手过顶卷腹", "0271": "健身球卷腹", "0272": "健身球直臂卷腹", "0274": "卷腹", "3016": "仰卧屈膝卷腹（变式）", "3769": "交叉后撤弓步蹲", "2331": "健身车椭圆机", "0276": "死虫式", "0277": "下斜卷腹", "0279": "下斜俯卧撑", "0282": "下斜仰卧起坐", "1274": "哑铃支撑深度俯卧撑", "0283": "钻石俯卧撑", "0284": "徒手驴式提踵", "1275": "释手俯卧撑", "0285": "哑铃交替弯举", "2403": "臂托板哑铃交替弯举", "1646": "哑铃交替锤式牧师凳弯举", "1647": "哑铃交替牧师凳弯举", "1648": "哑铃交替坐姿锤式弯举", "0286": "哑铃交替侧推", "1649": "瑜伽球抬腿哑铃交替弯举", "1650": "瑜伽球坐姿哑铃交替弯举", "2137": "阿诺德推举", "0287": "哑铃阿诺德推举（变式）", "0288": "哑铃绕头上拉", "0289": "平板哑铃卧推", "0290": "哑铃坐姿推举", "0291": "哑铃箱式深蹲", "0293": "双臂哑铃俯身划船", "1651": "保龄球式哑铃弓步弯举", "1652": "瑜伽球抬腿哑铃弯举", "1653": "单腿站姿哑铃弯举", "0294": "哑铃弯举", "2401": "哑铃弯举（带臂托）", "1654": "哑铃反握弯举", "1655": "哑铃深蹲弯举", "1656": "波速球V字坐姿哑铃弯举", "1201": "哑铃波比跳", "0295": "哑铃高翻", "1731": "窄距哑铃卧推", "0296": "窄距哑铃卧推（变式）", "0297": "哑铃集中弯举", "3635": "哑铃对侧负重前弓步蹲", "0298": "哑铃交叉锤式弯举", "1657": "哑铃交叉锤式弯举（变式）", "0299": "哑铃古巴推举", "2136": "哑铃古巴推举（变式）", "0300": "哑铃硬拉", "0301": "下斜哑铃卧推", "0302": "下斜哑铃飞鸟", "0303": "下斜哑铃对握卧推", "1276": "哑铃下斜单臂飞鸟", "1617": "下斜单臂哑铃对握卧推", "0305": "哑铃下斜耸肩", "0304": "下斜哑铃耸肩（变式）", "0306": "哑铃下斜三头肌臂屈伸", "0307": "哑铃下斜转体飞鸟", "1437": "哑铃手指弯举", "0308": "平板哑铃飞鸟", "1277": "瑜伽球哑铃飞鸟", "1732": "哑铃前弓步三头肌臂屈伸", "0310": "哑铃前平举", "0309": "哑铃前平举 v. 2", "0311": "哑铃全罐侧平举", "1760": "哑铃高脚杯深蹲", "0313": "哑铃锤式弯举", "1659": "瑜伽球哑铃锤式弯举", "0312": "哑铃锤式弯举（变式）", "2402": "臂托板哑铃锤式弯举", "1664": "哑铃高位弯举", "3545": "上斜哑铃交替卧推", "0314": "上斜哑铃卧推", "0315": "上斜凳哑铃弯举", "0316": "哑铃上斜推胸", "0318": "哑铃上斜弯举", "0317": "上斜哑铃弯举（变式）", "0319": "上斜哑铃飞鸟", "1278": "瑜伽球上斜哑铃飞鸟", "0320": "上斜凳哑铃锤式弯举", "0321": "上斜对握哑铃卧推", "1618": "瑜伽球上斜哑铃对握卧推", "0322": "哑铃上斜内侧二头弯举", "1279": "哑铃上斜单臂飞鸟", "1280": "瑜伽球上斜单臂哑铃飞鸟", "1619": "哑铃上斜单臂锤式卧推", "1620": "瑜伽球上斜单臂哑铃对握卧推", "0323": "上斜侧卧哑铃单臂侧平举", "1281": "上斜哑铃单臂卧推", "1282": "瑜伽球上斜单臂哑铃卧推", "0324": "哑铃上斜对握卧推", "1283": "瑜伽球上斜哑铃卧推", "0325": "哑铃上斜上举", "0326": "上斜凳哑铃反向飞鸟", "0327": "上斜凳哑铃划船", "0328": "哑铃上斜肩上举", "0329": "上斜凳哑铃耸肩", "3542": "哑铃上斜T字平举", "0330": "上斜哑铃臂屈伸", "0331": "哑铃上斜旋转飞鸟", "1733": "哑铃上斜双臂臂屈伸", "3541": "上斜凳哑铃Y字举", "0332": "哑铃十字举", "0333": "哑铃俯身臂屈伸", "1734": "瑜伽球哑铃俯身臂屈伸", "1660": "瑜伽球跪姿哑铃弯举", "0334": "哑铃侧平举", "0335": "哑铃侧转前平举", "0336": "哑铃弓步蹲", "1658": "哑铃弓步蹲接二头弯举", "0337": "哑铃卧姿臂屈伸（横过面部）", "1729": "仰卧哑铃交替臂屈伸", "0338": "哑铃仰卧肘推", "0863": "侧卧哑铃肩外旋", "0339": "俯卧哑铃腿弯举", "0340": "对握哑铃卧推", "2470": "哑铃卧姿地面肩后束平举", "0341": "哑铃卧姿单臂后束平举", "0343": "哑铃卧姿单臂卧推", "0342": "单臂哑铃卧推（变式）", "0344": "仰卧哑铃单臂正握臂屈伸", "0345": "哑铃卧姿单臂俯身侧平举", "0346": "哑铃卧姿单臂旋后臂屈伸", "0347": "侧卧哑铃前臂旋前", "2705": "地板侧卧哑铃前臂旋前", "1284": "瑜伽球仰卧哑铃上拉", "1328": "哑铃俯卧后束划船", "0348": "哑铃卧姿俯身侧平举", "1735": "哑铃卧姿单侧臂屈伸", "0349": "哑铃卧姿旋后弯举", "2706": "地板侧卧哑铃前臂旋后", "1661": "哑铃仰卧二头弯举", "0350": "哑铃仰卧弯举", "0351": "哑铃仰卧臂屈伸", "1662": "哑铃卧姿宽距弯举", "0352": "哑铃对握卧推", "1285": "哑铃单臂卧推飞鸟", "0292": "单臂哑铃划船", "1286": "瑜伽球单臂哑铃飞鸟", "0353": "瑜伽球单臂哑铃集中弯举", "1287": "哑铃单臂下斜胸推", "1288": "瑜伽球单臂哑铃飞鸟（变式）", "1736": "瑜伽球单臂哑铃法式推举", "1663": "哑铃单臂锤式牧师凳弯举", "1621": "瑜伽球单臂哑铃对握卧推", "1289": "哑铃单臂上斜胸推", "0354": "哑铃单臂臂屈伸后踢", "0355": "哑铃单臂侧平举", "0356": "扶撑单臂哑铃侧平举", "1290": "瑜伽球单臂哑铃卧推", "1665": "哑铃单臂俯卧弯举", "1666": "哑铃单臂俯卧锤式弯举", "1291": "瑜伽球单臂哑铃上拉", "0358": "哑铃单臂反向腕弯举", "0359": "支撑哑铃单臂反向飞鸟", "1622": "哑铃单臂反握推举", "1414": "哑铃单臂反握牧师凳弯举", "1667": "哑铃单臂反向蜘蛛弯举", "1668": "瑜伽球坐姿单臂哑铃弯举", "1669": "坐姿哑铃单臂锤式弯举", "1415": "坐姿哑铃单臂中立握腕弯举", "0361": "单臂哑铃肩推", "0360": "哑铃单臂肩推 V. 2", "3888": "单臂哑铃抓举", "1670": "哑铃单臂站姿弯举", "1671": "哑铃单臂站姿锤式弯举", "0362": "哑铃单臂凳上臂屈伸", "0363": "哑铃单臂直立划船", "0364": "哑铃单臂腕弯举", "1672": "哑铃单臂佐特曼牧师凳弯举", "1292": "瑜伽球单腿哑铃飞鸟", "0365": "凳上哑铃中立腕弯举", "0366": "凳上哑铃单臂中立腕弯举", "1441": "凳上哑铃单臂反向腕弯举", "0367": "凳上哑铃单臂腕弯举", "0368": "凳上哑铃反向腕弯举", "0369": "哑铃腕弯举", "1329": "哑铃旋握俯身划船", "1623": "哑铃对握上斜卧推", "0370": "哑铃牧师凳锤式弯举", "0371": "哑铃增强式深蹲", "0372": "哑铃牧师凳弯举", "1673": "瑜伽球哑铃托臂弯举", "1293": "瑜伽球哑铃卧推", "0373": "哑铃旋前握法肱三头肌臂屈伸", "0374": "哑铃俯身上斜弯举", "1674": "俯卧上斜哑铃锤式弯举", "0375": "哑铃上拉", "1294": "瑜伽球哑铃上拉接挺髋", "1295": "瑜伽球哑铃上拉", "1700": "哑铃借力推举", "0376": "哑铃抬举", "2292": "哑铃肩后束平举", "0377": "哑铃后束划船", "0378": "俯身哑铃后束飞鸟", "0380": "哑铃俯身侧平举", "0379": "哑铃俯身侧平举（头部支撑）", "0381": "哑铃后撤弓步蹲", "0382": "哑铃反握二头弯举", "1624": "哑铃反握卧推", "0383": "哑铃俯身反向飞鸟", "1330": "哑铃反握上斜凳单臂划船", "1331": "上斜凳哑铃双臂反握划船", "2327": "反握哑铃俯身划船", "0384": "哑铃反握牧师凳弯举", "1675": "哑铃反向蜘蛛弯举", "0385": "哑铃反向腕弯举", "1459": "哑铃罗马尼亚硬拉", "0386": "哑铃旋体反向飞鸟", "2397": "哑铃斯科特推举", "0387": "坐姿哑铃交替前平举", "1676": "瑜伽球坐姿交替锤式弯举", "0388": "坐姿哑铃交替肩推", "3546": "哑铃坐姿交替肩推", "0389": "坐姿哑铃颈后臂屈伸", "2317": "坐姿哑铃屈臂侧平举", "1730": "哑铃坐姿俯身交替臂屈伸", "1737": "坐姿哑铃俯身臂屈伸", "1677": "哑铃坐姿二头弯举", "0390": "瑜伽球坐姿哑铃弯举", "3547": "坐姿哑铃弯举接推肩", "1379": "哑铃坐姿提踵", "0391": "坐姿哑铃弯举", "0392": "坐姿哑铃前平举", "1678": "坐姿哑铃锤式弯举", "0393": "坐姿哑铃内侧二头弯举", "0394": "坐姿哑铃臂屈伸", "0396": "坐姿哑铃侧平举", "0395": "坐姿哑铃侧平举 v. 2", "0397": "坐姿哑铃中立握腕弯举", "1679": "瑜伽球坐姿抬腿单臂哑铃弯举", "0398": "坐姿哑铃单臂俯身臂屈伸", "0399": "坐姿哑铃前臂旋转", "0400": "坐姿哑铃单腿提踵", "1380": "坐姿哑铃单腿提踵 - 锤式握法", "1381": "坐姿哑铃单腿提踵 - 掌心朝上", "0401": "坐姿哑铃掌心朝上腕弯举", "0402": "坐姿哑铃牧师凳弯举", "0403": "坐姿哑铃反握集中弯举", "1738": "坐姿哑铃反握单臂过顶臂屈伸", "0405": "坐姿哑铃肩推", "0404": "坐姿对握哑铃肩推", "2188": "坐姿双手哑铃颈后臂屈伸", "0406": "哑铃耸肩", "0407": "哑铃侧屈", "0408": "哑铃侧卧单手上举", "3664": "哑铃侧平板支撑反向飞鸟", "3548": "哑铃单臂过顶行走", "0409": "哑铃单腿提踵", "1757": "哑铃单腿硬拉", "2805": "哑铃单腿硬拉（台阶支撑）", "0410": "哑铃保加利亚分腿蹲", "0411": "哑铃单腿深蹲", "0413": "哑铃深蹲", "3560": "站姿交替锤式弯举接推举", "0414": "站姿哑铃交替肩推", "0415": "站姿哑铃交替平举", "1739": "站姿哑铃交替后踢臂屈伸", "2143": "站姿哑铃绕环", "1740": "站姿单臂哑铃俯身臂屈伸", "1741": "站姿双臂哑铃俯身臂屈伸", "0416": "站姿哑铃二头弯举", "0417": "哑铃站姿提踵", "0418": "站姿哑铃集中弯举", "0419": "站姿哑铃前平举过顶", "2321": "站姿哑铃内侧弯举（变式）", "0420": "站姿哑铃臂屈伸", "0421": "站姿哑铃单臂集中弯举", "0422": "站姿哑铃单臂弯举（上斜凳上方）", "1680": "站姿哑铃单臂上斜凳弯举", "0423": "站姿单臂哑铃颈后臂屈伸", "0424": "站姿哑铃单臂掌心向内推举", "0425": "站姿哑铃单臂反握弯举", "0426": "站姿哑铃肩推", "0427": "站姿对握哑铃肩推", "0428": "哑铃站姿牧师弯举", "0429": "哑铃站姿反弯举", "0430": "站姿哑铃颈后臂屈伸", "2293": "哑铃站姿佐特曼牧师弯举", "1684": "哑铃单腿平衡登台阶弯举", "0431": "哑铃登阶", "2796": "哑铃登台阶接弓步蹲", "2812": "哑铃登台阶分腿蹲", "0432": "哑铃直腿硬拉", "0433": "哑铃直臂上拉", "0434": "哑铃直腿硬拉", "2808": "哑铃相扑胯下拉", "2803": "哑铃扶持深蹲", "0436": "哑铃泰特推举", "1742": "哑铃单腿支撑俯身臂屈伸", "1743": "哑铃转腕卧推", "0437": "哑铃直立划船", "1765": "哑铃直立划船（背面）", "0864": "哑铃肩外旋", "5201": "哑铃侍者弯举", "0438": "哑铃W推举", "0439": "佐特曼弯举", "2294": "哑铃佐特曼牧师弯举", "2189": "哑铃坐姿臂屈伸", "1167": "动态扩胸", "3287": "肘撑臂屈伸", "1772": "肘部抬起反向俯卧撑", "0443": "仰卧肘触膝", "3292": "站姿俯身起立", "1332": "瑜伽球交替抬臂", "1333": "瑜伽球直臂背伸", "1334": "瑜伽球抱头背伸", "1335": "瑜伽球离膝背伸", "1336": "瑜伽球转体背伸", "1744": "瑜伽球臂屈伸", "1559": "瑜伽球髋屈肌拉伸", "1338": "抱球背部拉伸", "1339": "健身球背阔肌拉伸", "1341": "瑜伽球金字塔式下背拉伸", "1342": "瑜伽球侧卧背阔肌拉伸", "1382": "瑜伽球靠墙提踵", "3241": "瑜伽球靠墙提踵（脚踝夹球）", "3240": "瑜伽球靠墙提踵（双膝夹球）", "1416": "瑜伽球俯卧单腿转髋", "1417": "瑜伽球单腿斜向腿弯举", "1296": "瑜伽球屈体俯卧撑", "1343": "瑜伽球俯卧后抬腿", "1560": "健身球坐姿大腿后侧拉伸", "1745": "瑜伽球坐姿三头肌拉伸", "1746": "瑜伽球仰卧哑铃臂屈伸", "1747": "瑜伽球EZ杠法式推举", "3010": "曲杠屈臂上拉", "1748": "曲杠仰卧头后臂屈伸", "1344": "曲杆反握俯身划船", "1682": "坐姿EZ杠窄握集中弯举", "1749": "曲杠站姿过顶臂屈伸", "0445": "EZ杠反重力推举", "1627": "EZ杠窄握牧师凳弯举", "0446": "曲杠窄握弯举", "0447": "曲杠弯举", "0448": "下斜EZ杠窄握面部推举", "2186": "下斜曲杠臂屈伸", "0449": "上斜曲杠臂屈伸", "0450": "EZ杠JM卧推", "0451": "反握曲杠弯举", "0452": "曲杠反握牧师凳弯举", "1458": "坐姿曲杠弯举", "0453": "坐姿曲杠颈后臂屈伸", "0454": "曲杠蜘蛛弯举", "1628": "EZ杠蜘蛛弯举", "2404": "臂托板EZ杠弯举", "2432": "EZ杠窄距卧推", "2741": "曲杠宽握弯举", "2133": "农夫行走", "0455": "杠铃手指弯举", "3303": "人体旗帜", "0456": "屈膝举腿仰卧起坐", "0457": "直臂举腿仰卧起坐", "0458": "杠铃地面飞鸟", "0459": "仰卧交替打腿", "1472": "立定跳远", "3470": "徒手前弓步蹲", "3194": "科学怪人深蹲", "2429": "蛙式卷腹", "3301": "蛙式水平支撑", "3296": "前水平", "3295": "动态前水平", "0464": "高位平板支撑转体", "3315": "全十字支撑", "3299": "全水平支撑", "3327": "全水平支撑俯卧撑", "0466": "吉龙达胸骨引体", "3561": "臀桥交替抬腿", "3523": "双脚放凳臀桥", "3193": "臀腿挺身", "0467": "大猩猩引体", "0469": "腹股沟卷腹", "1383": "哈克机提踵", "1384": "哈克机单腿提踵", "3221": "徒手半蹲", "3202": "半仰卧起坐", "1511": "腘绳肌拉伸", "2139": "手摇功率车", "3218": "双手相扣绕环触脚尖", "3215": "双手反扣绕环触脚尖", "3302": "手倒立", "0471": "倒立撑", "1764": "悬垂屈腿抬髋", "0472": "悬垂举腿", "1761": "悬垂侧向提膝", "0473": "悬垂屈体", "0474": "悬垂直腿抬髋", "0475": "悬垂直腿举腿", "0476": "悬垂转体举腿", "3636": "靠墙高抬腿", "0484": "屈膝抬髋", "1418": "仰卧抱膝拉伸", "3234": "海特哑铃飞鸟", "0489": "罗马椅背伸", "0488": "凳上背部挺身", "3289": "双杠不可能臂屈伸", "1471": "毛毛虫爬行", "3698": "毛毛虫爬（变式）", "0490": "上斜窄距俯卧撑", "0491": "上斜凳直腿抬髋", "0492": "上斜俯卧撑深度跳", "0493": "上斜俯卧撑", "3785": "上斜俯卧撑（箱上）", "0494": "上斜反握俯卧撑", "3011": "上斜肩胛俯卧撑", "0495": "上斜凳转体仰卧起坐", "1564": "中级髋屈肌与股四头肌拉伸", "0496": "北欧腿弯举（凳上固定）", "2400": "辅助北欧腿弯举（器械支撑）", "0499": "反向划船", "2300": "屈膝反向划船", "2298": "反向划船（凳上）", "0497": "反向划船（变式）", "0498": "悬挂带反向划船", "1419": "仰卧交叉转体拉伸", "1297": "胸前等长挤压", "0500": "仰卧直腿雨刷", "0501": "开合波比跳", "3224": "开合跳", "0507": "V字两头起", "0508": "Janda仰卧起坐", "2612": "跳绳", "0514": "深蹲跳", "0513": "跳跃深蹲（变式）", "0517": "壶铃进阶风车", "0518": "壶铃交替悬垂高翻", "0520": "壶铃交替肩推", "0519": "壶铃交替地板卧推", "0521": "壶铃交替支撑划船", "0522": "壶铃交替俯身划船", "0523": "壶铃阿诺德推举", "0524": "壶铃屈体推举", "0525": "壶铃悬垂底朝上翻举", "0526": "双壶铃交替悬垂高翻", "0527": "双壶铃挺举", "0528": "双壶铃借力推举", "0529": "双壶铃抓举", "0530": "壶铃双臂风车", "0531": "壶铃单臂地板卧推（加长行程）", "0532": "壶铃绕胯", "0533": "壶铃前蹲", "0534": "壶铃高脚杯深蹲", "0535": "壶铃悬垂翻", "0536": "壶铃箭步蹲胯下传递", "0537": "壶铃单臂翻挺", "1298": "壶铃单臂地板卧推", "0538": "单臂壶铃挺举", "0539": "单臂壶铃侧向推举", "0540": "壶铃单臂借力推举", "0541": "壶铃单臂划船", "0542": "壶铃单臂抓举", "0543": "壶铃海盗式推举", "0544": "壶铃手枪蹲", "0545": "壶铃爆发俯卧撑", "0546": "坐姿壶铃肩推", "1438": "坐姿双壶铃肩推", "0547": "壶铃跷跷板推举", "0548": "壶铃相扑高拉", "0549": "壶铃摆荡", "0550": "壶铃深蹲推举", "0551": "壶铃土耳其起立（深蹲式）", "0552": "双壶铃高翻", "0553": "双壶铃肩推", "1345": "壶铃双臂划船", "0554": "壶铃风车", "0555": "踢腿坐姿收腹", "0558": "摆浪引体上拉", "3640": "触膝卷腹", "1420": "跪姿跳箱深蹲", "1346": "跪姿背阔肌拉伸", "3239": "跪姿平板支撑拍肩", "3211": "跪姿俯卧撑", "3288": "韩式臂屈伸", "3418": "L形引体向上", "3419": "地面L支撑", "0562": "杠铃地雷转体", "3237": "杠铃地雷侧平举", "3300": "前倾俄式挺身", "2271": "拳击左勾拳", "0570": "平凳收膝", "1576": "仰卧抬腿腘绳肌拉伸", "2287": "固定器械交替腿举", "0571": "器械交替窄握划船", "0572": "固定器械辅助引体向上", "0573": "器械背伸", "0574": "杠杆俯身划船", "3200": "T杠划船（V把）", "0575": "器械弯举", "2289": "固定器械小腿推举", "0577": "器械推胸", "0576": "固定器械卧推", "0578": "器械硬拉", "1300": "器械下斜推胸", "1253": "器械驴式提踵", "0579": "器械高位下拉", "0580": "固定器械免握耸肩", "1439": "器械免握耸肩（变式）", "2288": "器械握力训练", "1615": "器械锤式牧师凳弯举", "0581": "器械高位划船", "2286": "器械髋后伸", "2611": "水平腿举机单腿腿举", "1299": "器械上斜推胸", "1479": "器械上斜推胸（变式）", "0582": "跪姿单腿腿弯举", "0583": "器械跪姿转体", "0584": "器械侧平举", "0585": "坐姿腿屈伸", "0586": "俯卧腿弯举", "3195": "器械双腿抬起单腿下放腿弯举", "0587": "固定器械肩推", "0588": "器械窄握坐姿划船", "0589": "杠杆单臂俯身划船", "1356": "器械单臂高位划船", "1347": "器械单臂宽握下拉", "0590": "器械单臂肩推", "0591": "正握器械臂屈伸", "0592": "器械牧师凳弯举", "1614": "器械牧师凳弯举（变式）", "2285": "器械上拉", "2736": "器械反握高位下拉", "1616": "器械反握牧师凳弯举", "1348": "器械反握划船", "0593": "器械反向背伸", "1349": "固定器械反向T杠划船", "2315": "固定器械旋转提踵", "2335": "固定器械坐姿小腿推举", "0594": "器械坐姿提踵", "1452": "器械坐姿卷腹", "0595": "胸垫式器械卷腹", "3760": "器械坐姿卷腹（变式）", "1451": "器械坐姿下压", "0596": "蝴蝶机夹胸", "3759": "器械坐姿早安式", "0597": "坐姿髋外展", "0598": "坐姿髋内收", "0599": "坐姿腿弯举", "0600": "器械举腿卷腹", "0602": "反向蝴蝶机", "0601": "对握反向蝴蝶机", "1350": "器械坐姿划船", "1385": "固定器械腿举机坐姿提踵", "0603": "器械肩推", "0869": "器械肩推（变式二）", "2318": "器械肩推（变式三）", "0604": "器械耸肩", "0605": "器械站姿提踵", "3758": "固定器械站姿胸推", "0606": "T杠划船", "1351": "器械反握杠杆划船", "0607": "器械臂屈伸", "1313": "器械单臂划船", "0609": "绳索伦敦桥划船", "3013": "徒手臀桥", "1352": "俯卧背伸", "3582": "交替弓步跳", "1688": "弓步蹲接转体", "0613": "侧卧股四头肌拉伸", "2312": "卧姿肘触膝", "0620": "凳上仰卧举腿", "0865": "仰卧举腿抬髋", "1301": "固定器械内侧胸推", "0624": "靠墙静蹲交替抬腿", "1353": "药球接球过顶抛", "1302": "药球胸前传球", "1303": "三点支撑药球胸前推抛", "1304": "药球连续胸前推抛", "1305": "药球单次胸前推抛", "1312": "助跑药球胸前推抛", "1701": "药球窄距俯卧撑", "1354": "药球砸地", "1750": "仰卧药球胸前上抛", "0627": "正反握引体向上", "3217": "改良印度俯卧撑", "1421": "前臂支撑俯卧撑（改良式）", "0628": "弹力带怪兽走", "0630": "登山跑", "0631": "单杠双力臂", "1401": "竖杆双力臂", "2328": "瑜伽球窄距俯卧撑", "1403": "颈侧拉伸", "0634": "离心卷腹", "1495": "侧向卷腹（变式）", "0635": "侧卧卷腹", "0636": "奥杆锤式弯举", "0637": "奥杆臂屈伸", "1355": "单臂贴墙划船", "0638": "单臂引体向上", "0639": "单臂臂屈伸", "0640": "药球单臂砸地", "1773": "单臂毛巾划船", "1386": "单腿驴式提踵", "1387": "徒手单腿提踵", "1476": "徒手单腿深蹲", "0641": "负重仰卧起坐", "0642": "外侧踢腿俯卧撑", "0643": "肱三头肌过顶拉伸", "3147": "骨盆后倾练习", "1422": "骨盆后倾接臀桥", "1388": "绳辅助腓骨肌拉伸", "3662": "折刀式接眼镜蛇式俯卧撑", "1306": "爆发俯卧撑", "1687": "后撤步接过顶伸展", "1389": "绳辅助胫骨后肌拉伸", "3119": "徒手蹲坐式深蹲", "3132": "扶持深蹲活动度练习", "0648": "高翻", "3665": "高位平板支撑", "3203": "抱头半程仰卧起坐", "1707": "瑜伽球俯卧转体", "0651": "对握引体向上", "0650": "健身球收膝", "0652": "引体向上", "1689": "徒手推拉俯卧撑", "3638": "前倾加速跑", "1307": "波速球俯卧撑", "0662": "标准俯卧撑", "0653": "波速球俯卧撑（变式）", "0655": "俯卧撑（瑜伽球）", "0656": "瑜伽球俯卧撑（变式）", "0659": "墙壁俯卧撑", "0658": "靠墙俯卧撑（变式）", "0660": "哑铃支撑窄距俯卧撑", "0661": "俯卧撑内侧踢腿", "0663": "药球支撑俯卧撑", "1467": "前臂俯卧撑", "3145": "俯卧撑加肩胛前伸", "0664": "俯卧撑接侧支撑", "3533": "股四头肌训练", "3201": "四分之一仰卧起坐", "3552": "原地快速碎步", "0666": "单臂抬高俯卧撑", "0668": "下斜臀桥", "0669": "肩后侧拉伸", "0670": "后引体向上", "1582": "仰卧拉伸带大腿后侧拉伸", "3236": "弹力带跪姿髋推", "3007": "弹力带腿屈伸", "3123": "坐姿弹力带弯举", "3124": "弹力带坐姿推胸", "3006": "弹力带坐姿髋外展", "3122": "坐姿弹力带肩推", "3144": "弹力带坐姿划船", "0872": "反向卷腹", "0672": "反向双杠臂屈伸", "0673": "反握固定器械高位下拉", "0674": "反握引体向上", "0675": "健身球反向挺身", "1423": "凳上反向背伸", "3663": "反向平板支撑抬腿", "0677": "吊环臂屈伸", "2571": "青蛙式拉伸", "0678": "Rocky引体下拉", "2208": "泡沫轴背部放松", "2204": "滑动支撑前后移", "2205": "滚轮髋部及背阔肌拉伸", "2202": "泡沫轴臀部放松", "2206": "滚轮反向卷腹", "2203": "坐姿滚轮肩部下压后收", "2209": "坐姿单腿滚轮肩部下压后收", "2207": "滚轮侧向背阔肌拉伸", "0680": "爬绳", "0685": "跑步", "0684": "跑步机跑步", "1585": "跑者弓步拉伸", "0687": "俄罗斯转体", "3012": "肩胛臂屈伸", "3021": "肩胛俯卧撑", "0688": "肩胛引体向上", "3219": "剪刀跳", "1390": "坐姿小腿拉伸", "1424": "坐姿臀部拉伸", "0689": "坐姿举腿", "0690": "坐姿下背部拉伸", "2567": "坐姿梨状肌拉伸", "0691": "靠墙坐姿侧卷腹", "1587": "坐姿宽距前屈伸展", "0697": "自辅助反向腿弯举", "1766": "自辅助反向腿弯举", "0696": "自助北欧腿弯举（地面）", "3222": "半蹲跳", "3656": "小步跑", "1763": "与肩同宽正握引体向上", "3699": "高位平板支撑交替拍肩", "0699": "拍肩俯卧撑", "1774": "侧桥抬腿", "0705": "侧桥", "0709": "侧髋（双杠上）", "0710": "侧卧抬腿", "1358": "侧卧背部拉伸", "3667": "侧卧髋内收", "1775": "侧支撑髋内收", "0716": "颈部侧屈拉伸", "0717": "侧卧单臂推起", "0721": "手腕拉伸", "0720": "左右引体", "3213": "左右交替触脚尖", "0725": "单臂俯卧撑", "3645": "单腿臀桥", "0727": "单腿提踵（踩哑铃）", "0730": "滑行盘单腿腿弯举", "1759": "手枪深蹲", "1489": "徒手西西深蹲", "0735": "仰卧起坐", "3679": "双手抱胸仰卧起坐", "3361": "滑冰跳", "2142": "滑雪机", "3671": "滑雪步", "3304": "悬垂翻转", "1425": "单腿45度腿举", "0738": "45度腿举机提踵", "0739": "45度腿举", "1464": "45度腿举（背面）", "1463": "45度腿举（侧面）", "0740": "宽站距45度腿举", "1391": "雪橇机腿举位提踵", "0741": "哈克机窄站距深蹲", "0742": "前倾角度雪橇提踵", "0743": "哈克深蹲机深蹲", "2334": "卧式腿举机提踵", "0744": "卧式蹬腿机深蹲", "1392": "腿举机单腿提踵", "1496": "大锤砸轮胎", "0746": "史密斯机背后耸肩", "0747": "史密斯颈后推举", "0748": "平板史密斯卧推", "0749": "史密斯屈膝早安式", "1359": "史密斯俯身划船", "0750": "史密斯箱式深蹲", "0751": "窄握史密斯卧推", "0752": "史密斯硬拉", "0753": "下斜史密斯卧推", "0754": "史密斯下斜反握卧推", "1433": "史密斯前蹲", "3281": "史密斯全蹲", "0755": "史密斯哈克深蹲", "0756": "史密斯仰卧抬髋", "0757": "上斜史密斯卧推", "0758": "史密斯上斜反握卧推", "0759": "史密斯上斜肩胛前伸", "0760": "史密斯机腿举", "1434": "史密斯低杠深蹲", "1683": "史密斯杠铃弯举", "1625": "史密斯下斜窄距卧推", "1752": "史密斯上斜臂屈伸", "1626": "史密斯机反向下斜窄距卧推", "0761": "史密斯窄握划船", "1360": "史密斯单臂划船", "1393": "史密斯单腿提踵", "0762": "史密斯后束划船", "0763": "史密斯反向提踵", "1394": "史密斯机反向提踵", "1361": "反握史密斯俯身划船", "0764": "平板史密斯反握卧推", "1395": "史密斯机坐姿单腿提踵", "0765": "坐姿史密斯肩推", "1426": "史密斯坐姿腕弯举", "0766": "史密斯机肩推", "0767": "史密斯耸肩", "0768": "史密斯保加利亚分腿蹲", "0769": "史密斯机冲刺弓步", "0770": "史密斯深蹲", "0771": "史密斯站姿背后腕弯举", "0772": "站姿史密斯颈后推举", "0773": "史密斯站姿提踵", "0774": "站姿史密斯肩推", "3142": "史密斯相扑深蹲", "1396": "史密斯抬脚尖", "0775": "史密斯直立划船", "1308": "史密斯机宽握卧推", "1309": "史密斯机宽握下斜卧推", "0776": "抓举拉", "0777": "哑铃交替转体", "1362": "俯卧前臂撑起（斯芬克斯式）", "0778": "蜘蛛爬俯卧撑", "1363": "脊柱伸展", "2329": "坐姿脊柱转体", "2368": "徒手分腿蹲", "0786": "深蹲挺举", "1705": "波速球深蹲", "1685": "深蹲上举过头", "1686": "深蹲上举过头加转体", "2297": "瑞士球卷腹（全范围双手抱头）", "3291": "分腿慢起倒立", "3669": "站姿弓箭手拉背", "0788": "站姿颈后推举", "1490": "台阶提踵", "1397": "站姿自重提踵（变式）", "1398": "站立小腿拉伸", "1599": "拉伸带站姿大腿后侧与小腿拉伸", "0794": "站姿侧屈拉伸", "1364": "站姿骨盆前后倾", "0795": "站姿单腿腿弯举", "0796": "站姿健腹轮", "3223": "星形跳", "2138": "固定单车骑行", "0798": "动感单车走", "3314": "分腿马耳他", "3298": "分腿水平支撑", "1427": "站姿直腿髋外展", "0803": "超人俯卧撑", "0805": "悬挂训练带前伸", "0806": "悬挂训练带俯卧撑", "0807": "悬挂训练带收膝", "0808": "悬挂训练带划船", "0809": "悬挂带分腿蹲", "3433": "俯卧游泳打腿（变式）", "3318": "摆荡360", "1753": "三凳臂屈伸", "2459": "翻轮胎", "0811": "六角杠硬拉", "0814": "双杠臂屈伸", "0812": "凳上臂屈伸（双腿抬高）", "0813": "双凳臂屈伸", "0815": "地面反向臂屈伸", "0816": "徒手三头推伸", "0817": "过头肱三头肌拉伸", "0871": "团身卷腹", "0818": "对握高位下拉", "1466": "转体提髋", "2802": "转体举腿", "2801": "扭转举腿", "3231": "站姿体前屈触脚尖", "1365": "上背部拉伸", "1366": "上犬式伸展", "3420": "地面V字支撑", "0826": "双杠支撑举腿", "2141": "椭圆机", "3655": "行走高抬腿弓步", "1460": "行走弓步蹲", "3666": "跑步机爬坡走", "2311": "楼梯机", "0830": "负重凳上臂屈伸", "2987": "负重窄握引体向上（臂屈伸架）", "3643": "负重哥萨克深蹲", "0832": "负重卷腹", "3670": "负重下斜仰卧起坐", "0833": "负重驴式提踵", "1310": "负重释手俯卧撑", "2135": "负重平板支撑", "0834": "杠铃片前平举", "0866": "负重悬垂抬髋", "0835": "瑜伽球负重背伸", "3641": "负重跪姿摆臂上步", "3644": "负重摆臂箭步蹲", "3286": "负重双力臂", "3312": "单杠负重双力臂", "3290": "负重单臂引体向上", "0840": "瑜伽球过顶负重卷腹", "0841": "负重引体向上", "0844": "负重手臂绕环", "0846": "负重俄罗斯转体", "0845": "悬腿负重俄罗斯转体", "2371": "负重俄罗斯转体（变式）", "0847": "瑜伽球坐姿药球弯举", "0849": "瑜伽球坐姿负重转体", "0850": "瑜伽球负重侧屈", "0851": "负重西斯深蹲", "0852": "负重深蹲", "0853": "站姿负重弯举", "0854": "站姿负重抓握", "3313": "负重直杆臂屈伸", "3642": "负重伸展箭步蹲", "0856": "杠铃片夹胸推", "1754": "负重三凳臂屈伸", "1755": "负重双杠臂屈伸", "1767": "负重高双杠臂屈伸", "0857": "跪姿健腹轮", "3637": "健腹轮跑", "1429": "宽握引体向上", "1367": "宽距后仰引体向上", "1311": "宽距俯卧撑", "2363": "高双杠宽距臂屈伸", "0858": "原地冲刺跑", "1604": "世界上最棒的拉伸", "1428": "手腕环绕", "0859": "卷腕器卷腕", "boji-cardio-walk": "快走", "boji-cardio-cycle": "户外骑行", "boji-cardio-row": "划船机", "boji-cardio-swim-free": "自由泳", "boji-cardio-swim-breast": "蛙泳", "boji-cardio-stairs": "爬楼梯", "boji-cardio-march": "原地踏步", "boji-cardio-dance": "健身操", "boji-cardio-step-jack": "低冲击开合步", "boji-basic-squat": "徒手深蹲", "boji-basic-plank": "前臂平板支撑", "boji-basic-bird-dog": "鸟狗式", "boji-basic-wall-sit": "靠墙静蹲"]
    private static let byQuery: [String: String] = ["pull-up": "0652", "wide grip pull-up": "1429", "chin-up": "1326", "pull up (neutral grip)": "0651", "chin-ups (narrow parallel grip)": "0253", "assisted pull-up": "0017", "assisted parallel close grip pull-up": "0015", "band assisted pull-up": "0970", "weighted pull-up": "0841", "inverted row": "0499", "inverted row bent knees": "2300", "suspended row": "0808", "scapular pull-up": "0688", "barbell bent over row": "0027", "barbell reverse grip bent over row": "0118", "barbell pendlay row": "3017", "barbell rack pull": "0074", "dumbbell bent over row": "0293", "dumbbell one arm bent-over row": "0292", "dumbbell incline row": "0327", "dumbbell incline y-raise": "3541", "cable bar lateral pulldown": "0150", "cable lateral pulldown with v-bar": "2616", "cable underhand pulldown": "0245", "twin handle parallel grip lat pulldown": "0818", "cable one arm pulldown": "3563", "cable straight arm pulldown": "0238", "cable straight arm pulldown (with rope)": "0237", "cable seated row": "0861", "cable seated wide-grip row": "0218", "cable seated one arm alternate row": "0214", "cable one arm bent over row": "0189", "lever front pulldown": "0579", "lever high row": "0581", "lever narrow grip seated row": "0588", "lever seated row": "1350", "lever unilateral row": "1313", "lever t bar row": "0606", "lever bent-over row with v-bar": "3200", "smith bent over row": "1359", "smith reverse grip bent over row": "1361", "kettlebell one arm row": "0541", "kettlebell two arm row": "1345", "resistance band seated straight back row": "3144", "band close-grip pulldown": "0974", "band kneeling one arm pulldown": "0983", "hyperextension": "0489", "lever back extension": "0573", "kneeling lat stretch": "1346", "upper back stretch": "1365", "barbell full squat": "0043", "barbell high bar squat": "1436", "barbell low bar squat": "1435", "barbell front squat": "0042", "barbell bench squat": "0026", "barbell lunge": "0054", "barbell rear lunge": "0078", "barbell single leg split squat": "0099", "barbell step-up": "0114", "dumbbell goblet squat": "1760", "dumbbell squat": "0413", "dumbbell lunge": "0336", "dumbbell rear lunge": "0381", "dumbbell single leg split squat": "0410", "dumbbell step-up": "0431", "kettlebell goblet squat": "0534", "kettlebell front squat": "0533", "split squats": "2368", "forward lunge (male)": "3470", "walking lunge": "1460", "curtsey squat": "3769", "jump squat": "0514", "lunge with jump": "3582", "single leg squat (pistol) male": "1759", "band squat": "1004", "band single leg split squat": "1001", "smith squat": "0770", "smith front squat (clean grip)": "1433", "smith chair squat": "0750", "smith single leg split squat": "0768", "smith sumo squat": "3142", "sled hack squat": "0743", "sled 45в° leg press": "0739", "sled 45в° leg wide press": "0740", "sled 45 degrees one leg press": "1425", "lever leg extension": "0585", "resistance band leg extension": "3007", "lever lying leg curl": "0586", "lever seated leg curl": "0599", "lever kneeling leg curl": "0582", "dumbbell lying femoral": "0339", "glute-ham raise": "3193", "inverse leg curl (bench support)": "0496", "self assisted inverse leg curl (on floor)": "0696", "lever seated hip adduction": "0598", "cable hip adduction": "0168", "side lying hip adduction (male)": "3667", "hamstring stretch": "1511", "lying (side) quads stretch": "0613", "butterfly yoga pose": "1494", "world greatest stretch": "1604", "leg up hamstring stretch": "1576", "crunch floor": "0274", "sit-up v. 2": "0735", "decline sit-up": "0282", "crunch (on stability ball)": "0271", "cross body crunch": "0262", "oblique crunches floor": "0635", "alternate heel touchers": "0006", "air bike": "0003", "reverse crunch": "0872", "tuck crunch": "0871", "jackknife sit-up": "0507", "flutter kicks": "0459", "assisted hanging knee raise": "0011", "hanging straight leg raise": "0475", "hanging oblique knee raise": "1761", "captains chair straight leg raise": "2963", "lying leg raise flat bench": "0620", "lying leg-hip raise": "0865", "seated leg raise": "0689", "dead bug": "0276", "russian twist": "0687", "weighted russian twist": "0846", "weighted russian twist (legs up)": "0845", "weighted crunch": "0832", "weighted front plank": "2135", "front plank with twist": "0464", "shoulder tap": "3699", "kneeling plank tap shoulder (male)": "3239", "side bridge v. 2": "0705", "reverse plank with leg lift": "3663", "wheel rollerout": "0857", "pull-in (on stability ball)": "0650", "suspended reverse crunch": "0807", "suspended abdominal fallout": "0805", "cable kneeling crunch": "0175", "cable twist (up-down)": "0862", "cable standing lift": "0230", "cable twist": "0243", "band horizontal pallof press": "0979", "band standing crunch": "1005", "dumbbell side bend": "0407", "lever seated crunch": "1452", "pelvic tilt": "3147", "inchworm": "1471", "dumbbell standing overhead press": "0426", "dumbbell seated shoulder press": "0405", "dumbbell seated shoulder press (parallel grip)": "0404", "dumbbell standing palms in press": "0427", "dumbbell one arm shoulder press": "0361", "dumbbell arnold press": "2137", "dumbbell push press": "1700", "dumbbell lateral raise": "0334", "dumbbell seated lateral raise": "0396", "dumbbell one arm lateral raise with support": "0356", "dumbbell front raise": "0310", "dumbbell seated front raise": "0392", "dumbbell reverse fly": "0383", "dumbbell incline rear lateral raise": "0326", "dumbbell rear delt row_shoulder": "0377", "dumbbell upright row": "0437", "dumbbell lying external shoulder rotation": "0863", "dumbbell upright shoulder external rotation": "0864", "barbell seated overhead press": "0091", "barbell standing close grip military press": "1456", "barbell wide-grip upright row": "0123", "cable lateral raise": "0178", "cable one arm lateral raise": "0192", "cable front raise": "0162", "cable cross-over revers fly": "0154", "cable rear delt row (with rope)": "0203", "cable standing shoulder external rotation": "0235", "cable upright row": "0246", "lever shoulder press": "0603", "lever lateral raise": "0584", "lever seated reverse fly": "0602", "lever seated reverse fly (parallel grip)": "0601", "smith seated shoulder press": "0765", "smith standing military press": "0774", "band shoulder press": "0997", "band front raise": "0978", "band reverse fly": "0993", "band y-raise": "1017", "kettlebell two arm military press": "0553", "kettlebell seated press": "0546", "rear deltoid stretch": "0669", "neck side stretch": "1403", "barbell curl": "0031", "barbell reverse curl": "0080", "barbell preacher curl": "0070", "ez barbell curl": "0447", "ez barbell reverse grip curl": "0451", "ez barbell spider curl": "0454", "dumbbell biceps curl": "0294", "dumbbell alternate biceps curl": "0285", "dumbbell hammer curl": "0313", "dumbbell cross body hammer curl": "0298", "dumbbell concentration curl": "0297", "dumbbell incline biceps curl": "0315", "dumbbell incline hammer curl": "0320", "dumbbell seated curl": "0391", "dumbbell seated hammer curl": "1678", "dumbbell preacher curl": "0372", "dumbbell zottman curl": "0439", "cable curl": "0868", "cable hammer curl (with rope)": "0165", "cable one arm curl": "0190", "cable preacher curl": "0195", "cable reverse curl": "0206", "lever bicep curl": "0575", "lever preacher curl": "0592", "band alternating biceps curl": "0968", "barbell close-grip bench press": "0030", "barbell lying triceps extension skull crusher": "0060", "barbell seated overhead triceps extension": "0092", "ez barbell seated triceps extension": "0453", "dumbbell lying triceps extension": "0351", "dumbbell standing triceps extension": "0430", "dumbbell seated bench extension": "0389", "dumbbell kickback": "0333", "cable pushdown": "0201", "cable pushdown (with rope attachment)": "0200", "cable triceps pushdown (v-bar)": "0241", "cable reverse-grip pushdown": "0207", "cable one arm tricep pushdown": "1723", "cable overhead triceps extension (rope attachment)": "0194", "lever triceps extension": "0607", "lever seated dip": "1451", "smith close-grip bench press": "0751", "triceps dip": "0814", "assisted triceps dip (kneeling)": "0019", "weighted tricep dips": "1755", "bench dip (knees bent)": "0129", "diamond push-up": "0283", "close-grip push-up (on knees)": "2398", "close-grip push-up": "0259", "barbell wrist curl": "0126", "barbell reverse wrist curl": "0082", "dumbbell over bench wrist curl": "0369", "cable wrist curl": "0247", "wrist rollerer": "0859", "overhead triceps stretch": "0643", "side wrist pull stretch": "0721", "wrist circles": "1428", "barbell deadlift": "0032", "barbell romanian deadlift": "0085", "barbell sumo deadlift": "0117", "barbell straight leg deadlift": "0116", "barbell single leg deadlift": "1756", "barbell good morning": "0044", "barbell glute bridge": "1409", "barbell shrug": "0095", "dumbbell deadlift": "0300", "dumbbell romanian deadlift": "1459", "dumbbell single leg deadlift": "1757", "low glute bridge on floor": "3013", "single leg bridge with outstretched leg": "3645", "glute bridge march": "3561", "glute bridge two legs on bench (male)": "3523", "reverse hyper on flat bench": "1423", "lever reverse hyperextension": "0593", "lever seated hip abduction": "0597", "lever hip extension v. 2": "2286", "cable standing hip extension": "0228", "cable pull through (with rope)": "0196", "resistance band seated hip abduction": "3006", "band bent-over hip extension": "0980", "band hip lift": "1408", "monster walk": "0628", "side hip abduction": "0710", "side bridge hip abduction": "1774", "kettlebell swing": "0549", "trap bar deadlift": "0811", "smith deadlift": "0752", "seated glute stretch": "1424", "seated piriformis stretch": "2567", "rocking frog stretch": "2571", "barbell bench press": "0025", "barbell incline bench press": "0047", "barbell decline bench press": "0033", "dumbbell bench press": "0289", "dumbbell incline bench press": "0314", "dumbbell decline bench press": "0301", "dumbbell lying hammer press": "0340", "dumbbell incline hammer press": "0321", "dumbbell fly": "0308", "dumbbell incline fly": "0319", "dumbbell pullover": "0375", "push-up": "0662", "kneeling push-up (male)": "3211", "push-up (wall)": "0659", "incline push-up": "0493", "decline push-up": "0279", "wide hand push up": "1311", "scapula push-up": "3021", "clap push up": "1273", "suspended push-up": "0806", "chest dip": "0251", "assisted chest dip (kneeling)": "0009", "cable middle fly": "0188", "cable low fly": "0179", "cable decline fly": "0158", "cable incline fly": "0171", "cable seated chest press": "2144", "lever chest press": "0577", "lever incline chest press": "1299", "lever decline chest press": "1300", "lever seated fly": "0596", "smith bench press": "0748", "smith incline bench press": "0757", "smith decline bench press": "0753", "band bench press": "1254", "resistance band seated chest press": "3124", "weighted svend press": "0856", "chest and front of shoulder stretch": "1271", "dynamic chest stretch (male)": "1167", "bodyweight standing calf raise": "1373", "one leg floor calf raise": "1387", "standing calf raise (on a staircase)": "1490", "dumbbell standing calf raise": "0417", "dumbbell single leg calf raise": "0409", "dumbbell seated calf raise": "1379", "barbell standing calf raise": "1372", "lever standing calf raise": "0605", "lever seated calf raise": "0594", "sled 45в° calf press": "0738", "sled one leg calf press on leg press": "1392", "smith standing leg calf raise": "0773", "band single leg calf raise": "0999", "calf stretch with hands against wall": "1377", "seated calf stretch (male)": "1390", "ankle circles": "1368", "run": "0685", "run (equipment)": "0684", "walking on incline treadmill": "3666", "walk elliptical cross trainer": "2141", "stationary bike run v. 3": "2138", "walking on stepmill": "2311", "jump rope": "2612", "burpee": "1160", "mountain climber": "0630", "jack jump (male)": "3224", "skater hops": "3361", "bear crawl": "3360", "battling ropes": "0128", "farmers walk": "2133", "medicine ball overhead slam": "1354", "barbell thruster": "3305", "kettlebell thruster": "0550", "barbell squat": "0043", "barbell row": "0027", "bodyweight lunge": "3470", "lunge": "3470", "knee push up": "3211", "kneeling push up": "3211", "glute bridge": "3013", "bodyweight glute bridge": "3013", "crunch": "0274", "side plank": "0705", "calf raise": "1373", "jumping jack": "3224", "dumbbell curl": "0294", "dumbbell shoulder press": "0426", "dumbbell row": "0293", "one arm dumbbell row": "0292", "incline dumbbell bench press": "0314", "band row": "3144", "band curl": "0968", "band pull apart": "0993", "kettlebell row": "0541", "pull up": "0652", "chin up": "1326", "alternate lateral pulldown": "0007", "assisted standing chin-up": "1431", "back extension on exercise ball": "1314", "band one arm standing low row": "0988", "band one arm twisting seated row": "0990", "barbell bent arm pullover": "1316", "barbell incline row": "0049", "barbell pullover": "0073", "barbell reverse grip incline bench row": "1317", "cable floor seated wide-grip row": "0160", "cable high row (kneeling)": "0167", "cable incline bench row": "1318", "cable lateral pulldown (with rope attachment)": "0177", "cable lying extension pullover (with rope attachment)": "0184", "cable one arm straight back high row (kneeling)": "0193", "cable reverse-grip straight back seated high row": "0208", "cable rope seated row": "1323", "cable shrug": "0220", "cable squat row (with rope attachment)": "1717", "cable standing row (v-bar)": "0234", "close grip chin-up": "1327", "dumbbell incline shrug": "0329", "dumbbell lying rear delt row": "1328", "dumbbell palm rotational bent over row": "1329", "dumbbell reverse grip incline bench two arm row": "1331", "exercise ball lat stretch": "1339", "ez bar lying bent arms pullover": "3010", "hyperextension (on bench)": "0488", "inverted row with straps": "0498", "kettlebell alternating renegade row": "0521", "kettlebell alternating row": "0522", "lever alternating narrow grip seated row": "0571", "lever one arm lateral high row": "1356", "lever one arm lateral wide pulldown": "1347", "lever pullover": "2285", "lever reverse grip lateral pulldown": "2736", "lever reverse grip vertical row": "1348", "lever t-bar reverse grip row": "1351", "lever shrug": "0604", "roller back stretch": "2208", "seated lower back stretch": "0690", "smith narrow row": "0761", "smith one arm row": "1360", "smith shrug": "0767", "sphinx": "1362", "standing lateral stretch": "0794", "upward facing dog": "1366", "archer push up": "3294", "band one arm twisting chest press": "0989", "barbell wide bench press": "0122", "cable bench press": "0151", "cable decline press": "1261", "cable incline bench press": "0169", "cable lying fly": "0185", "cable one arm incline press": "1265", "chest stretch with exercise ball": "1272", "deep push up": "1274", "drop push up": "1275", "dumbbell decline fly": "0302", "dumbbell decline hammer press": "0303", "dumbbell incline alternate press": "3545", "dumbbell incline one arm press": "1281", "incline scapula push up": "3011", "isometric chest squeeze": "1297", "kettlebell alternating press on floor": "0519", "kettlebell one arm floor press": "1298", "medicine ball chest pass": "1302", "plyo push up": "1306", "push-up medicine ball": "0663", "push-up plus": "3145", "shoulder tap push-up": "0699", "smith reverse-grip press": "0764", "band reverse wrist curl": "0994", "band wrist curl": "1016", "barbell standing back wrist curl": "0104", "cable reverse wrist curl": "0210", "dumbbell finger curls": "1437", "dumbbell one arm reverse wrist curl": "0358", "dumbbell one arm seated neutral wrist curl": "1415", "dumbbell one arm wrist curl": "0364", "dumbbell seated one arm rotate": "0399", "finger curls": "0455", "lever gripper hands": "2288", "band close-grip push-up": "0975", "band concentration curl": "0976", "band side triceps extension": "0998", "barbell drag curl": "0038", "barbell incline close grip bench press": "1719", "barbell pin presses": "1751", "barbell prone incline curl": "0072", "barbell reverse preacher curl": "0081", "barbell standing close grip curl": "0106", "barbell standing wide-grip curl": "0113", "bodyweight kneeling triceps extension": "1771", "cable close grip curl": "1630", "cable concentration curl": "1631", "cable drag curl": "1632", "cable high pulley overhead tricep extension": "1722", "cable incline triceps extension": "0173", "cable kickback": "0860", "cable lying bicep curl": "1634", "cable one arm preacher curl": "1633", "cable overhead curl": "1636", "cable reverse one arm curl": "1413", "cable reverse preacher curl": "0209", "cable rope hammer preacher curl": "1639", "cable rope high pulley overhead tricep extension": "1724", "cable rope lying on floor tricep extension": "1726", "cable seated curl": "1641", "cable two arm tricep kickback": "1728", "dumbbell incline triceps extension": "0330", "dumbbell lying alternate extension": "1729", "dumbbell lying one arm pronated triceps extension": "0344", "dumbbell one arm hammer preacher curl": "1663", "dumbbell one arm seated hammer curl": "1669", "dumbbell prone incline hammer curl": "1674", "dumbbell reverse preacher curl": "0384", "dumbbell seated one arm kickback": "0398", "dumbbell standing one arm reverse curl": "0425", "dumbbell waiter biceps curl": "5201", "ez bar lying close grip triceps extension behind head": "1748", "ez bar standing french press": "1749", "ez barbell close-grip curl": "0446", "ez barbell decline triceps extension": "2186", "ez barbell incline triceps extension": "0449", "ez barbell reverse grip preacher curl": "0452", "ez barbell seated curls": "1458", "ez-barbell standing wide grip biceps curl": "2741", "incline close-grip push-up": "0490", "lever hammer grip preacher curl": "1615", "push-up close-grip off dumbbell": "0660", "resistance band seated biceps curl": "3123", "ring dips": "0677", "side push-up": "0717", "triceps dip (bench leg)": "0812", "triceps dips floor": "0815", "weighted bench dip": "0830", "band standing rear delt row": "1022", "barbell front raise": "0041", "barbell rear delt row": "0076", "barbell upright row": "0120", "cable rear delt row (stirrups)": "0202", "cable seated rear lateral raise": "0215", "cable seated shoulder internal rotation": "0216", "cable shoulder press": "0219", "cable standing cross-over high reverse fly": "0225", "cable standing rear delt row (with rope)": "0233", "dumbbell cuban press": "0299", "dumbbell incline one arm lateral raise": "0323", "dumbbell one arm lateral raise": "0355", "dumbbell one arm reverse fly (with support)": "0359", "dumbbell seated alternate front raise": "0387", "dumbbell seated alternate press": "0388", "dumbbell seated bent arm lateral raise": "2317", "dumbbell single arm overhead carry": "3548", "dumbbell standing alternate overhead press": "0414", "kettlebell alternating press": "0520", "kettlebell double push press": "0528", "kettlebell one arm clean and jerk": "0537", "kettlebell one arm push press": "0540", "kettlebell one arm snatch": "0542", "kettlebell two arm clean": "0552", "landmine lateral raise": "3237", "lever one arm shoulder press": "0590", "resistance band seated shoulder press": "3122", "smith rear delt row": "0762", "smith upright row": "0775", "weighted front raise": "0834", "band single leg reverse calf raise": "1000", "barbell seated calf raise": "0088", "cable standing calf raise": "1375", "cable standing one leg calf raise": "1376", "calf push stretch with hands against wall": "1407", "calf stretch with rope": "1378", "donkey calf raise": "0284", "dumbbell seated one leg calf raise": "0400", "hack calf raise": "1383", "hack one leg calf raise": "1384", "lever donkey calf raise": "1253", "smith one leg floor calf raise": "1393", "smith reverse calf raises": "0763", "smith toe raise": "1396", "weighted donkey calf raise": "0833", "all fours squad stretch": "1512", "assisted prone hamstring": "0016", "assisted prone lying quads stretch": "1713", "assisted side lying adductor stretch": "1712", "barbell bench front squat": "0024", "barbell lateral lunge": "1410", "barbell narrow stance squat": "0063", "barbell overhead squat": "0069", "barbell side split squat": "0098", "barbell wide squat": "0124", "chair leg extended stretch": "1548", "dumbbell bench squat": "0291", "dumbbell contralateral forward lunge": "3635", "dumbbell single leg deadlift with stepbox support": "2805", "dumbbell single leg squat": "0411", "dumbbell step-up lunge": "2796", "dumbbell supported squat": "2803", "exercise ball seated hamstring stretch": "1560", "inverse leg curl (on pull-up cable machine)": "2400", "lever lying two-one leg curl": "3195", "potty squat with support": "3132", "reclining big toe pose with rope": "1582", "runners stretch": "1585", "seated wide angle pose sequence": "1587", "single leg platform slide": "0730", "sissy squat": "1489", "sled closer hack squat": "0741", "sled lying squat": "0744", "smith hack squat": "0755", "smith low bar squat": "1434", "squat on bosu ball": "1705", "standing hamstring and calf stretch with strap": "1599", "standing single leg curl": "0795", "suspended split squat": "0809", "assisted lying glutes stretch": "1709", "assisted lying gluteus and piriformis stretch": "1710", "band lying hip internal rotation": "0984", "band pull through": "0991", "band step-up": "1008", "band stiff leg deadlift": "1009", "hug keens to chest": "1418", "iron cross stretch": "1419", "lever deadlift": "0578", "lever horizontal one leg press": "2611", "lever seated good morning": "3759", "pelvic tilt into bridge": "1422", "resistance band hip thrusts on knees (female)": "3236", "reverse hyper extension (on stability ball)": "0675", "roller hip stretch": "2202", "smith hip raise": "0756", "straight leg outer hip abductor": "1427", "3/4 sit-up": "0001", "45° side bend": "0002", "arm slingers hanging bent knee legs": "2355", "arm slingers hanging straight legs": "2333", "assisted sit-up": "1758", "band alternating v-up": "0969", "band assisted wheel rollerout": "0971", "band bicycle crunch": "0972", "band kneeling twisting crunch": "0985", "band lying straight leg raise": "1002", "band seated twist": "1011", "band standing twisting crunch": "1007", "band vertical pallof press": "1015", "barbell rollerout": "0084", "barbell seated twist": "0094", "barbell sitted alternate leg raise": "2799", "bodyweight incline side plank": "3544", "cable reverse crunch": "0873", "cable seated crunch": "0212", "cable seated twist": "2399", "cable side bend": "0222", "cable side crunch": "0223", "cable standing crunch": "0226", "cable standing crunch (with rope attachment)": "0874", "cable tuck reverse crunch": "0242", "cocoons": "0260", "crab twist toe touch": "1468", "crunch (hands overhead)": "0267", "crunch (on stability ball, arms straight)": "0272", "decline crunch": "0277", "elbow-to-knee": "0443", "frog crunch": "2429", "half sit-up (male)": "3202", "hanging leg hip raise": "1764", "hanging straight leg hip raise": "0474", "hanging straight twisting leg hip raise": "0476", "incline leg hip raise (leg straight)": "0491", "incline twisting sit-up": "0495", "kettlebell figure 8": "0532", "kettlebell windmill": "0554", "knee touch crunch": "3640", "landmine 180": "0562", "leg pull in flat bench": "0570", "lever kneeling twist": "0583", "lever seated crunch (chest pad)": "0595", "lever seated leg raise crunch": "0600", "lunge with twist": "1688", "negative crunch": "0634", "otis up": "0641", "posterior step to overhead reach": "1687", "push-up to side plank": "0664", "roller body saw": "2204", "seated side crunch (wall)": "0691", "side-to-side toe touch (male)": "3213", "sit-up with arms on chest": "3679", "spine twist": "2329", "twisted leg raise": "2802", "vertical leg raise (on parallel bars)": "0826", "weighted decline sit-up": "3670", "weighted hanging leg-hip raise": "0866", "astride jumps (male)": "3220", "back and forth step": "3672", "dumbbell burpee": "1201", "high knee against wall": "3636", "jack burpee": "0501", "push to run": "3638", "scissor jumps (male)": "3219", "semi squat jump (male)": "3222", "short stride run": "3656", "ski step": "3671", "star jump (male)": "3223", "walking high knees lunge": "3655", "hands bike": "2139", "ski ergometer": "2142", "quick feet v. 2": "3552", "wind sprints": "0858", "forward jump": "1472", "medicine ball catch and overhead throw": "1353", "one arm slam (with medicine ball)": "0640", "sledge hammer": "1496", "tire flip": "2459", "brisk walking": "boji-cardio-walk", "outdoor cycling": "boji-cardio-cycle", "rowing machine": "boji-cardio-row", "freestyle swimming": "boji-cardio-swim-free", "breaststroke swimming": "boji-cardio-swim-breast", "stair climbing": "boji-cardio-stairs", "marching in place": "boji-cardio-march", "aerobic dance": "boji-cardio-dance", "low impact step jack": "boji-cardio-step-jack", "bodyweight squat": "boji-basic-squat", "forearm plank": "boji-basic-plank", "bird dog": "boji-basic-bird-dog", "wall sit": "boji-basic-wall-sit", "dumbbell decline shrug": "0305", "dumbbell decline triceps extension": "0306", "dumbbell decline twist fly": "0307", "dumbbell full can lateral raise": "0311", "dumbbell incline breeding": "0316", "dumbbell incline curl": "0318", "dumbbell incline inner biceps curl": "0322", "dumbbell incline palm-in press": "0324", "dumbbell incline twisted flyes": "0331", "dumbbell lateral to front raise": "0335", "dumbbell lying extension (across face)": "0337", "dumbbell lying one arm press": "0343", "dumbbell lying one arm rear lateral raise": "0345", "dumbbell lying one arm supinated triceps extension": "0346", "dumbbell lying rear lateral raise": "0348", "dumbbell lying supination": "0349", "dumbbell lying supine curl": "0350", "dumbbell neutral grip bench press": "0352", "dumbbell one arm kickback": "0354", "dumbbell one arm triceps extension (on bench)": "0362", "dumbbell one arm upright row": "0363", "dumbbell over bench neutral wrist curl": "0365", "dumbbell over bench one arm neutral wrist curl": "0366", "dumbbell over bench one arm wrist curl": "0367", "dumbbell over bench revers wrist curl": "0368", "dumbbell peacher hammer curl": "0370", "dumbbell plyo squat": "0371", "dumbbell pronate-grip triceps extension": "0373", "dumbbell prone incline curl": "0374", "dumbbell rear lateral raise (support head)": "0379", "dumbbell rear lateral raise": "0380", "dumbbell revers grip biceps curl": "0382", "dumbbell reverse wrist curl": "0385", "dumbbell rotation reverse fly": "0386", "dumbbell seated inner biceps curl": "0393", "dumbbell seated kickback": "0394", "dumbbell seated neutral wrist curl": "0397", "dumbbell seated palms up wrist curl": "0401", "dumbbell seated preacher curl": "0402", "dumbbell seated revers grip concentration curl": "0403", "dumbbell shrug": "0406", "dumbbell standing biceps curl": "0416", "dumbbell standing concentration curl": "0418", "dumbbell standing front raise above head": "0419", "dumbbell standing kickback": "0420", "dumbbell standing one arm concentration curl": "0421", "dumbbell standing one arm curl (over incline bench)": "0422", "dumbbell standing preacher curl": "0428", "dumbbell standing reverse curl": "0429", "dumbbell stiff leg deadlift": "0432", "dumbbell straight leg deadlift": "0434", "single leg calf raise (on a dumbbell)": "0727", "dumbbell decline one arm fly": "1276", "dumbbell incline one arm fly": "1279", "dumbbell one arm bench fly": "1285", "dumbbell reverse grip incline bench one arm row": "1330", "dumbbell seated one leg calf raise - hammer grip": "1380", "dumbbell seated one leg calf raise - palm up": "1381", "dumbbell one arm reverse preacher curl": "1414", "dumbbell over bench one arm reverse wrist curl": "1441", "dumbbell incline one arm hammer press": "1619", "dumbbell palms in incline bench press": "1623", "dumbbell reverse bench press": "1624", "dumbbell alternate hammer preacher curl": "1646", "dumbbell alternate preacher curl": "1647", "dumbbell alternate seated hammer curl": "1648", "dumbbell biceps curl reverse": "1654", "dumbbell biceps curl squat": "1655", "dumbbell lunge with bicep curl": "1658", "dumbbell lying supine biceps curl": "1661", "dumbbell lying wide curl": "1662", "dumbbell high curl": "1664", "dumbbell one arm prone curl": "1665", "dumbbell one arm prone hammer curl": "1666", "dumbbell one arm reverse spider curl": "1667", "dumbbell one arm standing curl": "1670", "dumbbell one arm standing hammer curl": "1671", "dumbbell one arm zottman preacher curl": "1672", "dumbbell reverse spider curl": "1675", "dumbbell seated bicep curl": "1677", "dumbbell standing one arm curl over incline bench": "1680", "dumbbell step up single leg balance with bicep curl": "1684", "dumbbell seated bent over alternate kickback": "1730", "dumbbell forward lunge triceps extension": "1732", "dumbbell incline two arm extension": "1733", "dumbbell lying single extension": "1735", "dumbbell seated reverse grip one arm overhead tricep extension": "1738", "dumbbell step-up split squat": "2812", "hyght dumbbell fly": "3234", "dumbbell seated alternate shoulder": "3546", "dumbbell side plank with rear fly": "3664", "barbell front raise and pullover": "0040", "barbell guillotine bench press": "0045", "barbell hack squat": "0046", "barbell incline shoulder raise": "0050", "barbell jefferson squat": "0051", "barbell jump squat": "0053", "barbell one arm bent over row": "0064", "barbell one arm side deadlift": "0066", "barbell one leg squat": "0068", "barbell speed squat": "0101", "barbell squat (on knees)": "0102", "barbell standing front raise over head": "0107", "barbell standing leg calf raise": "0108", "barbell standing rocking leg calf raise": "0111", "barbell zercher squat": "0127", "cable alternate shoulder press": "0148", "cable cross-over lateral pulldown": "0153", "cable deadlift": "0157", "cable decline seated wide-grip row": "0159", "cable forward raise": "0161", "cable front shoulder raise": "0164", "cable incline pushdown": "0172", "cable low seated row": "0180", "cable pulldown (pro lat bar)": "0197", "cable pulldown": "0198", "cable rear pulldown": "0205", "cable seated high row (v-bar)": "0213", "cable standing fly": "0227", "cable standing twist row (v-bar)": "0236", "cable straight back seated row": "0239", "cable supine reverse fly": "0240", "cambered bar lying row": "0248", "floor fly (with barbell)": "0458", "lever bent over row": "0574", "lever one arm bent over row": "0589", "squat jerk": "0786", "barbell reverse grip decline bench press": "1256", "barbell reverse grip incline bench press": "1257", "barbell wide reverse grip bench press": "1258", "cable decline one arm press": "1260", "cable one arm decline chest fly": "1262", "cable standing up straight crossovers": "1269", "cable upper chest crossovers": "1270", "cable palm rotational row": "1319", "cable rope crossover seated row": "1320", "cable rope elevated seated row": "1321", "cable rope extension incline bench row": "1322", "cable upper row": "1324", "cable wide grip rear pulldown behind neck": "1325", "barbell floor calf raise": "1370", "kneeling jump squat": "1420", "barbell full zercher squat": "1545", "cable lat pulldown full range of motion": "2330", "barbell squat jump step rear lunge": "2798", "frankenstein squat": "3194", "cable assisted inverse leg curl": "3235", "lever assisted chin-up": "0572", "lever gripless shrug": "0580", "lever military press": "0587", "reverse grip machine lat pulldown": "0673", "lever reverse t-bar row": "1349", "lever seated squat calf raise on leg press machine": "1385", "assisted standing pull-up": "1432", "lever alternate leg press": "2287", "lever rotary calf": "2315", "smith back shrug": "0746", "smith leg press": "0760", "smith shoulder press": "0766", "smith sprint lunge": "0769", "smith wide grip bench press": "1308", "smith wide grip decline bench press": "1309", "smith seated one leg calf raise": "1395", "smith machine reverse decline close grip bench press": "1626", "clock push-up": "0258", "flexion leg sit up (bent knee)": "0456", "flexion leg sit up (straight arm)": "0457", "gironda sternum chin": "0466", "gorilla chin": "0467", "groin crunch": "0469", "hanging leg raise": "0472", "incline push up depth jump": "0492", "incline reverse grip push-up": "0494", "kipping muscle up": "0558", "mixed grip chin-up": "0627", "one arm chin-up": "0638", "outside leg kick push-up": "0642", "push-up inside leg kick": "0661", "raise single arm push-up": "0666", "rear pull-up": "0670", "reverse grip pull-up": "0674", "rocky pull-up pulldown": "0678", "self assisted inverse leg curl": "0697", "side-to-side chin": "0720", "single arm push-up": "0725", "spider crawl push up": "0778", "superman push-up": "0803", "one arm against wall": "1355", "wide grip rear pull-up": "1367", "one leg donkey calf raise": "1386", "chest dip (on dip-pull-up cage)": "1430", "squat to overhead reach": "1685", "squat to overhead reach with twist": "1686", "elbow lift - reverse push-up": "1772", "inverted row on bench": "2298", "chest dip on straight bar": "2462", "scapula dips": "3012", "bench pull-ups": "3019", "bodyweight standing close-grip one arm row": "3156", "bodyweight standing close-grip row": "3158", "bodyweight standing one arm row": "3162", "bodyweight standing row": "3166", "bodyweight squatting row": "3168", "korean dips": "3288", "archer pull up": "3293", "full planche push-up": "3327", "l-pull-up": "3418", "bodyweight drop jump squat": "3543", "pike-to-cobra push-up": "3662", "incline push-up (on box)": "3785", "kettlebell plyo push-up": "0545", "sled forward angled calf raise": "0742", "ez bar reverse grip bent over row": "1344", "sled calf press on leg press": "1391", "assisted wide-grip chest dip (kneeling)": "2364", "weighted sissy squat": "0851", "weighted drop push up": "1310", "weighted close grip chin-up on dip cage": "2987", "weighted one hand pull up": "3290", "weighted straight bar dip": "3313", "dumbbell alternate side press": "0286", "dumbbell around pullover": "0288", "dumbbell bench seated press": "0290", "dumbbell incline raise": "0325", "dumbbell incline shoulder raise": "0328", "dumbbell iron cross": "0332", "dumbbell lying one arm deltoid rear": "0341", "dumbbell raise": "0376", "dumbbell side lying one hand raise": "0408", "dumbbell standing alternate raise": "0415", "dumbbell standing one arm palm in press": "0424", "dumbbell straight arm pullover": "0433", "dumbbell w-press": "0438", "band front lateral raise": "0977", "band one arm single leg split squat": "0987", "band straight leg deadlift": "1010", "band underhand pulldown": "1013", "band shrug": "1018", "dumbbell one arm decline chest press": "1287", "dumbbell one arm incline chest press": "1289", "dumbbell one arm reverse grip press": "1622", "dumbbell standing around world": "2143", "dumbbell rear delt raise": "2292", "dumbbell scott press": "2397", "dumbbell lying on floor rear delt raise": "2470", "dumbbell incline t-raise": "3542", "barbell clean and press": "0028", "barbell decline wide-grip press": "0036", "barbell one arm snatch": "0067", "barbell press sit-up": "0071", "barbell rear delt raise": "0075", "barbell rollerout from bench": "0083", "barbell seated behind head military press": "0086", "barbell seated bradford rocky press": "0087", "barbell skier": "0100", "barbell standing ab rollerout": "0103", "barbell standing bradford press": "0105", "barbell standing twist": "0112", "cable cross-over variation": "0155", "cable judo flip": "0174", "cable one arm lateral bent-over": "0191", "power clean": "0648", "snatch pull": "0776", "standing behind neck press": "0788", "barbell decline pullover": "1255", "barbell standing wide military press": "1457", "dumbbell front raise v. 2": "0309", "dumbbell one arm shoulder press v. 2": "0360", "dumbbell seated lateral raise v. 2": "0395", "stationary bike walk": "0798", "machine inner chest press": "1301", "lever calf press": "2289", "cycle cross trainer": "2331", "lever seated calf press": "2335", "lever standing chest press": "3758", "barbell side split squat v. 2": "0097", "cable incline fly (on stability ball)": "0170", "push-up (on stability ball)": "0655", "stability ball crunch (full range hands behind head)": "2297", "barbell split squat v. 2": "2810", "balance board": "0020", "bottoms-up": "0138", "hanging pike": "0473", "hip raise (bent knee)": "0484", "janda sit-up": "0508", "kick out sit": "0555", "side hip (on parallel bars)": "0709", "butt-ups": "0870", "backward jump": "1473", "side plank hip adduction": "1775", "lying elbow to knee": "2312", "bridge - mountain climber (cross body)": "2466", "quarter sit-up": "3201", "front lever": "3296", "straddle planche": "3298", "full planche": "3299", "lean planche": "3300", "frog planche": "3301", "flag": "3303", "straddle maltese": "3314", "full maltese": "3315", "swing 360": "3318", "l-sit on floor": "3419", "v-sit on floor": "3420", "quads": "3533", "wheel run": "3637", "power point plank": "3665", "kettlebell advanced windmill": "0517", "kettlebell bent press": "0524", "kettlebell double windmill": "0530", "kettlebell hang clean": "0535", "intermediate hip flexor and quad stretch": "1564", "dumbbell tricep kickback with stork stance": "1742", "dumbbell twisting bench press": "1743", "dumbbells seated triceps extension": "2189", "dumbbell standing zottman preacher curl": "2293", "dumbbell zottman preacher curl": "2294", "dumbbell biceps curl (with arm blaster)": "2401", "band fixed back close grip pulldown": "3117", "band fixed back underhand pulldown": "3116", "barbell decline bent arm pullover": "0034", "barbell decline wide-grip pullover": "0037", "barbell pullover to press": "0022", "back lever": "3297", "back pec stretch": "1405", "bodyweight squatting row (with towel)": "3167", "bodyweight standing one arm row (with towel)": "3161", "bodyweight standing row (with towel)": "3165", "elevator": "3292", "front lever reps": "3295", "inverted row v. 2": "0497", "lower back curl": "1352", "muscle up": "0631", "muscle-up (on vertical bar)": "1401", "one arm towel row": "1773", "shoulder grip pull-up": "1763", "side lying floor stretch": "1358", "skin the cat": "3304", "spine stretch": "1363", "standing archer": "3669", "standing pelvic tilt": "1364", "two toe touch (male)": "3231", "cable pushdown (straight arm) v. 2": "0199", "cable thibaudeau kayak row": "2464", "cable twisting pull": "0244", "dumbbell decline shrug v. 2": "0304", "dumbbell reverse grip row (female)": "2327", "kettlebell sumo high pull": "0548", "lever gripless shrug v. 2": "1439", "roller side lat stretch": "2207", "london bridge": "0609", "rope climb": "0680", "exercise ball alternating arm ups": "1332", "exercise ball back extension with arms extended": "1333", "exercise ball back extension with hands behind head": "1334", "exercise ball back extension with knees off ground": "1335", "exercise ball back extension with rotation": "1336", "exercise ball hug": "1338", "exercise ball lower back stretch (pyramid)": "1341", "exercise ball lying side lat stretch": "1342", "exercise ball prone leg raise": "1343", "weighted hyperextension (on stability ball)": "0835", "weighted muscle up": "3286", "weighted muscle up (on bar)": "3312", "half knee bends (male)": "3221", "assisted seated pectoralis major stretch with stability ball": "1716", "behind head chest stretch": "1259", "chest tap push-up (male)": "3216", "isometric wipers": "0500", "modified hindu push-up (male)": "3217", "push and pull bodyweight": "1689", "push-up (wall) v. 2": "0658", "wide-grip chest dip on high parallel bars": "2363", "push up on bosu ball": "1307", "push-up (bosu ball)": "0653", "cable one arm fly on exercise ball": "1263", "cable one arm incline fly on exercise ball": "1264", "cable one arm incline press on exercise ball": "1266", "cable one arm press on exercise ball": "1267", "cable press on exercise ball": "1268", "dumbbell fly on exercise ball": "1277", "dumbbell incline fly on exercise ball": "1278", "dumbbell incline one arm fly on exercise ball": "1280", "dumbbell incline one arm press on exercise ball": "1282", "dumbbell incline press on exercise ball": "1283", "dumbbell lying one arm press v. 2": "0342", "dumbbell lying pullover on exercise ball": "1284", "dumbbell one arm chest fly on exercise ball": "1286", "dumbbell one arm fly on exercise ball": "1288", "dumbbell one arm press on exercise ball": "1290", "dumbbell one arm pullover on exercise ball": "1291", "dumbbell one leg fly on exercise ball": "1292", "dumbbell press on exercise ball": "1293", "dumbbell pullover hip extension on exercise ball": "1294", "dumbbell pullover on exercise ball": "1295", "kettlebell extended range one arm press on floor": "0531", "lever incline chest press v. 2": "1479", "medicine ball chest push from 3 point stance": "1303", "medicine ball chest push multiple response": "1304", "medicine ball chest push single response": "1305", "medicine ball chest push with run release": "1312", "roller seated shoulder flexor depresor retractor": "2203", "roller seated single leg shoulder flexor depresor retractor": "2209", "smith decline reverse-grip press": "0754", "smith incline reverse-grip press": "0758", "smith incline shoulder raises": "0759", "exercise ball pike push up": "1296", "barbell palms down wrist curl over a bench": "1411", "barbell palms up wrist curl over a bench": "1412", "barbell revers wrist curl v. 2": "0079", "barbell wrist curl v. 2": "0125", "modified push up to lower arms": "1421", "cable standing back wrist curl": "0224", "dumbbell lying pronation": "0347", "dumbbell lying pronation on floor": "2705", "dumbbell lying supination on floor": "2706", "kettlebell alternating hang clean": "0518", "smith seated wrist curl": "1426", "smith standing back wrist curl": "0771", "weighted standing hand squeeze": "0854", "assisted lying calves stretch": "1708", "band two legs calf raise - (band under both legs) v. 2": "1369", "box jump down with one leg stabilization": "1374", "circles knee stretch": "0257", "standing calves": "1397", "standing calves calf stretch": "1398", "exercise ball on the wall calf raise": "1382", "exercise ball on the wall calf raise (tennis ball between ankles)": "3241", "exercise ball on the wall calf raise (tennis ball between knees)": "3240", "peroneals stretch": "1388", "posterior tibialis stretch": "1389", "sled lying calf press": "2334", "side push neck stretch": "0716", "band twisting overhead press": "1012", "barbell upright row v. 2": "0119", "barbell upright row v. 3": "0121", "left hook. boxing": "2271", "cable kneeling rear delt row (with rope) (male)": "3697", "dumbbell arnold press v. 2": "0287", "dumbbell cuban press v. 2": "2136", "dumbbell rear fly": "0378", "dumbbell upright row (back pov)": "1765", "ez barbell anti gravity press": "0445", "kettlebell arnold press": "0523", "kettlebell double jerk": "0527", "kettlebell double snatch": "0529", "kettlebell one arm jerk": "0538", "kettlebell one arm military press to the side": "0539", "kettlebell pirate supper legs": "0543", "kettlebell seated two arm military press": "1438", "kettlebell seesaw press": "0547", "lever shoulder press v. 2": "0869", "lever shoulder press v. 3": "2318", "smith behind neck press": "0747", "smith standing behind head military press": "0772", "weighted kneeling step with swing": "3641", "weighted round arm": "0844", "assisted standing triceps extension (with towel)": "0018", "band one arm overhead biceps curl": "0986", "barbell alternate biceps curl": "0023", "barbell biceps curl (with arm blaster)": "2407", "barbell decline close grip to skull press": "0035", "barbell incline reverse-grip press": "0048", "barbell jm bench press": "0052", "barbell lying back of the head tricep extension": "1720", "barbell lying close-grip press": "0055", "barbell lying close-grip triceps extension": "0056", "barbell lying extension": "0057", "barbell lying preacher curl": "0059", "barbell lying triceps extension": "0061", "barbell one arm floor press": "0065", "barbell reverse close-grip bench press": "2187", "barbell reverse grip skullcrusher": "1721", "barbell seated close grip behind neck triceps extension": "1718", "barbell seated close-grip concentration curl": "0089", "barbell standing concentration curl": "2414", "barbell standing overhead triceps extension": "0109", "barbell standing reverse grip curl": "0110", "barbell standing wide grip biceps curl": "1629", "bench dip on floor": "1399", "biceps leg concentration curl": "1770", "biceps narrow pull-ups": "0139", "biceps pull-up": "0140", "body-up": "0137", "bodyweight side lying biceps curl": "1769", "elbow dips": "3287", "handstand": "3302", "handstand push-up": "0471", "impossible dips": "3289", "one arm dip": "0639", "push-up on lower arms": "1467", "reverse dip": "0672", "stalder press": "3291", "three bench dip": "1753", "triceps dip (between benches)": "0813", "triceps press": "0816", "triceps stretch": "0817", "cable alternate triceps extension": "0149", "cable concentration extension (on knee)": "0152", "cable kneeling triceps extension": "0176", "cable lying close-grip curl": "0182", "cable lying triceps extension v. 2": "0186", "cable one arm reverse preacher curl": "1635", "cable overhead curl on exercise ball": "1637", "cable pulldown bicep curl": "1638", "cable rear drive": "0204", "cable reverse grip triceps pushdown (sz-bar) (with arm blaster)": "2406", "cable rope incline tricep extension": "1725", "cable rope one arm hammer preacher curl": "1640", "cable seated one arm concentration curl": "1642", "cable seated overhead curl": "1643", "cable squatting curl": "1644", "cable standing inner curl": "0229", "cable standing one arm triceps extension": "0231", "cable standing pulldown (with rope)": "0232", "cable standing reverse grip one arm overhead tricep extension": "1727", "cable triceps pushdown (v-bar) (with arm blaster)": "2405", "cable two arm curl on incline bench": "1645", "dumbbell alternate biceps curl (with arm blaster)": "2403", "dumbbell alternating bicep curl with leg raised on exercise ball": "1649", "dumbbell alternating seated bicep curl on exercise ball": "1650", "dumbbell bicep curl lunge with bowling motion": "1651", "dumbbell bicep curl on exercise ball with leg raised": "1652", "dumbbell bicep curl with stork stance": "1653", "dumbbell biceps curl v sit on bosu ball": "1656", "dumbbell close grip press": "1731", "dumbbell close-grip press": "0296", "dumbbell cross body hammer curl v. 2": "1657", "dumbbell decline one arm hammer press": "1617", "dumbbell hammer curl on exercise ball": "1659", "dumbbell hammer curl v. 2": "0312", "dumbbell hammer curls (with arm blaster)": "2402", "dumbbell incline curl v. 2": "0317", "dumbbell incline hammer press on exercise ball": "1618", "dumbbell incline one arm hammer press on exercise ball": "1620", "dumbbell kickbacks on exercise ball": "1734", "dumbbell kneeling bicep curl exercise ball": "1660", "dumbbell lying elbow press": "0338", "dumbbell one arm concentration curl (on stability ball)": "0353", "dumbbell one arm french press on exercise ball": "1736", "dumbbell one arm hammer press on exercise ball": "1621", "dumbbell one arm seated bicep curl on exercise ball": "1668", "dumbbell preacher curl over exercise ball": "1673", "dumbbell seated alternate hammer curl on exercise ball": "1676", "dumbbell seated bent over triceps extension": "1737", "dumbbell seated biceps curl (on stability ball)": "0390", "dumbbell seated biceps curl to shoulder press": "3547", "dumbbell seated one arm bicep curl on exercise ball with leg raised": "1679", "dumbbell seated triceps extension": "2188", "dumbbell standing alternate hammer curl and press": "3560", "dumbbell standing alternating tricep kickback": "1739", "dumbbell standing bent over one arm triceps extension": "1740", "dumbbell standing bent over two arm triceps extension": "1741", "dumbbell standing inner biceps curl v. 2": "2321", "dumbbell standing one arm extension": "0423", "dumbbell tate press": "0436", "exercise ball supine triceps extension": "1746", "ez bar french press on exercise ball": "1747", "ez bar seated close grip concentration curl": "1682", "ez barbell close grip preacher curl": "1627", "ez barbell decline close grip face press": "0448", "ez barbell jm bench press": "0450", "ez-bar biceps curl (with arm blaster)": "2404", "ez-bar close-grip bench press": "2432", "kettlebell bottoms up clean from the hang position": "0525", "kettlebell double alternating hang clean": "0526", "lever overhand triceps dip": "0591", "lever preacher curl v. 2": "1614", "lever reverse grip preacher curl": "1616", "medicine ball close grip push up": "1701", "medicine ball supine chest throw": "1750", "weighted seated bicep curl (on stability ball)": "0847", "olympic barbell hammer curl": "0636", "olympic barbell triceps extension": "0637", "smith machine bicep curl": "1683", "smith machine decline close grip bench press": "1625", "smith machine incline tricep extension": "1752", "exercise ball dip": "1744", "exercise ball seated triceps stretch": "1745", "narrow push-up on exercise ball": "2328", "weighted standing curl": "0853", "weighted three bench dips": "1754", "weighted triceps dip on high parallel bars": "1767", "band seated hip internal rotation": "0996", "band squat row": "1003", "band straight back stiff leg deadlift": "1023", "barbell clean-grip front squat": "0029", "barbell front chest squat": "0039", "barbell full squat (back pov)": "1461", "barbell full squat (side pov)": "1462", "barbell glute bridge two legs on bench (male)": "3562", "barbell lying lifting (on hip)": "0058", "barbell rear lunge v. 2": "0077", "barbell seated good morning": "0090", "barbell stiff leg good morning": "0115", "arms apart circular toe touch (male)": "3214", "basic toe touch (male)": "3212", "bench hip extension": "0130", "bent knee lying twist (male)": "3639", "hands clasped circular toe touch (male)": "3218", "hands reversed clasped circular toe touch (male)": "3215", "jump squat v. 2": "0513", "march sit (wall)": "0624", "one leg squat": "1476", "rear decline bridge": "0668", "swimmer kicks v. 2 (male)": "3433", "twist hip lift": "1466", "dumbbell clean": "0295", "dumbbell one arm snatch": "3888", "dumbbell sumo pull through": "2808", "kettlebell lunge pass through": "0536", "kettlebell pistol squat": "0544", "kettlebell turkish get up (squat style)": "0551", "roller hip lat stretch": "2205", "sled 45° leg press (side pov)": "1463", "sled 45в° leg press (back pov)": "1464", "smith bent knee good morning": "0749", "smith full squat": "3281", "exercise ball hip flexor stretch": "1559", "exercise ball one leg prone lower body rotation": "1416", "exercise ball one legged diagonal kick hamstring curl": "1417", "weighted cossack squats (male)": "3643", "weighted lunge with swing": "3644", "weighted squat": "0852", "weighted stretch lunge": "3642", "assisted hanging knee raise with throw down": "0010", "assisted lying leg raise with lateral throw down": "0012", "assisted lying leg raise with throw down": "0013", "assisted prone rectus femoris stretch": "1714", "band jack knife sit-up": "0981", "band push sit-up": "0992", "band v-up": "1014", "barbell side bent v. 2": "0096", "barbell sitted alternate leg raise (female)": "2800", "arms overhead full sit-up (male)": "3204", "curl-up": "3016", "inchworm v. 2": "3698", "oblique crunch v. 2": "1495", "potty squat": "3119", "prisoner half sit-up (male)": "3203", "twisted leg raise (female)": "2801", "cable russian twists (on stability ball)": "0211", "cable side bend crunch (bosu ball)": "0221", "spell caster": "0777", "lever seated crunch v. 2": "3760", "assisted motion russian twist": "0014", "roller reverse crunch": "2206", "prone twist on stability ball": "1707", "weighted overhead crunch (on stability ball)": "0840", "weighted russian twist v. 2": "2371", "weighted seated twist (on stability ball)": "0849", "weighted side bend (on stability ball)": "0850", "standing wheel rollerout": "0796"]
}

// MARK: - BUILD170：一天多场训练的判定（力量 / 有氧 / 跑步互不打架）
extension DayLog {
    /// 当前场次已经开始、还没结束。
    var bojiActiveSessionInProgress: Bool {
        if let activeID = activeWorkoutSessionID,
           let current = workoutSessions?.first(where: { $0.id == activeID && $0.cancelledAt == nil }) {
            return current.startedAt != nil && current.endedAt == nil && current.savedAt == nil
        }
        return workoutStartedAt != nil && workoutEndedAt == nil && workoutSavedAt == nil
    }

    /// 当前场次里还有没做完的计划动作（还没保存、没取消）。
    var bojiActiveSessionHasPendingPlan: Bool {
        guard let activeID = activeWorkoutSessionID,
              let current = workoutSessions?.first(where: { $0.id == activeID && $0.cancelledAt == nil }),
              current.savedAt == nil else { return false }
        return exercises.contains { exercise in
            exercise.workoutSessionID == activeID && !exercise.sets.isEmpty && !exercise.sets.allSatisfy(\.validCompletion)
        }
    }

    /// 只算力量组（有氧/跑步不计入「组」进度）。
    var bojiStrengthSetProgress: (done: Int, total: Int) {
        let strength = exercises.filter { !$0.isCardioExercise }
        let sets = strength.flatMap(\.sets)
        return (sets.filter(\.validCompletion).count, sets.count)
    }
}

// MARK: - BUILD170：营养目标的方向（缺口 / 盈余 / 维持）
//
// 同一句「还可以吃 / 已超」对减脂和增肌是反的：增肌的人真正的问题常常是吃不够。
// 所有界面（记录页、首页、日报周报、我的页）都按方向说话，文案集中在这里。
enum NutritionDirection: String, Codable {
    case deficit, surplus, maintain

    var title: String {
        switch self {
        case .deficit: return "热量缺口"
        case .surplus: return "热量盈余"
        case .maintain: return "维持热量"
        }
    }
    var goalWord: String {
        switch self {
        case .deficit: return "减脂"
        case .surplus: return "增肌"
        case .maintain: return "维持"
        }
    }
}

struct NutritionEnergyStatus: Equatable {
    enum Tone: Equatable { case neutral, good, warn }
    /// 一句主文案，例如「还能吃 620 kcal，仍在缺口区间」。
    let line: String
    /// 相对维持线的差：负数 = 缺口，正数 = 盈余。没有维持线时为 nil。
    let balance: Double?
    let tone: Tone
}

extension NutritionTarget {
    var maintenanceMid: Double? {
        guard let a = maintenanceMin, let b = maintenanceMax, a > 0, b > 0 else { return nil }
        return (a + b) / 2
    }

    var direction: NutritionDirection {
        let s = strategy ?? ""
        if s.contains("缺口") { return .deficit }
        if s.contains("盈余") { return .surplus }
        if let m = maintenanceMid, m > 0 {
            let ratio = targetCaloriesMid / m
            if ratio < 0.96 { return .deficit }
            if ratio > 1.04 { return .surplus }
        }
        return .maintain
    }

    /// 计划的缺口/盈余（目标中值 − 维持中值），用于「减脂 · 缺口 −400」这类标签。
    var plannedBalance: Double? { maintenanceMid.map { (targetCaloriesMid - $0).rounded() } }

    var directionBadge: String {
        guard let planned = plannedBalance, abs(planned) >= 50 else { return direction.title }
        let sign = planned < 0 ? "−" : "+"
        return "\(direction.goalWord)  \(planned < 0 ? "缺口" : "盈余") \(sign)\(Int(abs(planned)))"
    }

    /// 按方向解释「今天吃到现在」意味着什么。白天摄入从 0 往上涨，所以「没到下限」只说还差多少，不说「缺口过大」。
    func energyStatus(intake: Double, dayIsOver: Bool = false) -> NutritionEnergyStatus {
        let low = caloriesMin > 0 ? caloriesMin : targetCaloriesMid * 0.96
        let high = caloriesMax > 0 ? caloriesMax : targetCaloriesMid * 1.04
        let balance = maintenanceMid.map { (intake - $0).rounded() }
        func fmt(_ v: Double) -> String { Int(abs(v).rounded()).formatted() }
        if intake <= 0 {
            return NutritionEnergyStatus(line: "目标 \(fmt(targetCaloriesMid)) kcal  \(directionBadge)", balance: balance, tone: .neutral)
        }
        switch direction {
        case .deficit:
            if intake <= high {
                if dayIsOver && intake < low - 150 {
                    return NutritionEnergyStatus(line: "缺口偏大（\(balance.map { "−" + fmt($0) } ?? "")），容易掉肌肉，明天多吃一点", balance: balance, tone: .warn)
                }
                let left = high - intake
                return NutritionEnergyStatus(line: left >= 30 ? "还能吃 \(fmt(left)) kcal，仍在缺口区间" : "已到今天的缺口目标", balance: balance, tone: .good)
            }
            if let b = balance, b < 0 {
                return NutritionEnergyStatus(line: "缺口变小，今天仍有 −\(fmt(b)) kcal", balance: balance, tone: .warn)
            }
            return NutritionEnergyStatus(line: "今天没有缺口（高于维持 \(balance.map { fmt($0) } ?? fmt(intake - high)) kcal）", balance: balance, tone: .warn)
        case .surplus:
            if intake < low {
                return NutritionEnergyStatus(line: "还差 \(fmt(low - intake)) kcal 进入盈余区间", balance: balance, tone: dayIsOver ? .warn : .neutral)
            }
            if intake <= high {
                return NutritionEnergyStatus(line: "盈余 \(balance.map { "+" + fmt($0) } ?? "") kcal，在区间内", balance: balance, tone: .good)
            }
            return NutritionEnergyStatus(line: "盈余偏多（超出 \(fmt(intake - high)) kcal），脂肪会涨得快", balance: balance, tone: .warn)
        case .maintain:
            if intake < low { return NutritionEnergyStatus(line: "还能吃 \(fmt(high - intake)) kcal", balance: balance, tone: .neutral) }
            if intake <= high { return NutritionEnergyStatus(line: "在维持区间内", balance: balance, tone: .good) }
            return NutritionEnergyStatus(line: "高于维持区间 \(fmt(intake - high)) kcal", balance: balance, tone: .warn)
        }
    }
}

// MARK: - BUILD170：训练日 / 休息日碳水轮换（可选）
extension NutritionTarget {
    static let carbCyclingKey = "boji.nutrition.carbCycling.v1"
    static var carbCyclingEnabled: Bool { UserDefaults.standard.bool(forKey: carbCyclingKey) }

    /// 训练日碳水 +15%，休息日 −15%，热量跟着同样的碳水变化走；蛋白、脂肪不变。
    func carbCycled(trainingDay: Bool) -> NutritionTarget {
        guard generalGuidanceOnly != true, caloriesMin > 0, caloriesMax > 0 else { return self }
        let base = targetCarbsGrams
        let change = (base * 0.15).rounded() * (trainingDay ? 1 : -1)
        let newCarbs = max(60, base + change)
        // v28: Derive calorie shift from the actual clamped carb delta so macros and kcal match.
        let actualDelta = newCarbs - base
        var copy = self
        copy.customCarbsGrams = newCarbs
        copy.caloriesMin = max(1200, caloriesMin + actualDelta * 4)
        copy.caloriesMax = max(copy.caloriesMin + 50, caloriesMax + actualDelta * 4)
        let tag = trainingDay ? "训练日碳水 +15%" : "休息日碳水 −15%"
        copy.note = note.isEmpty ? tag : note + "  " + tag
        return copy
    }
}

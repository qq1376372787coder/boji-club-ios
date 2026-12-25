import Foundation

enum BojiSenseHabitBridge {
    static func fiveDayProfile(from days: [String: DayLog]) -> BojiSenseFiveDayProfile {
        let inputs: [BojiHabitDayInput] = days.map { key, day in
            let training = day.trainingLog
            let exercises = training.exercises.map { ex in
                let validSets = ex.sets.filter(\.validCompletion)
                let repsList = validSets.filter { !$0.isTimedOrCardio }.map(\.reps)
                return BojiHabitDayInput.ExerciseEntry(
                    name: ex.displayName,
                    muscle: ex.muscle,
                    isCardio: ex.isCardioExercise,
                    completedSetCount: validSets.count,
                    repsList: repsList,
                    restSeconds: ex.restSeconds,
                    estimatedSetSeconds: validSets.compactMap(\.durationSeconds).first
                )
            }
            return BojiHabitDayInput(
                dateKey: key,
                startedAt: training.workoutStartedAt,
                endedAt: training.workoutEndedAt,
                exercises: exercises
            )
        }
        return BojiFiveDayHabitProfiler.buildProfile(from: inputs)
    }
}

extension AppStore {
    var fiveDaySenseProfile: BojiSenseFiveDayProfile {
        BojiSenseHabitBridge.fiveDayProfile(from: state.days)
    }
}

// MARK: - 智能休息引擎
//
// 即使不戴 Apple Watch，也结合以下多维信号给出每个组间的个性化休息建议：
// 1. 4 级动作负荷分级（自由重物复合 / 器械复合 / 孤立 / 自重核心）；
// 2. 该动作自己的历史真实休息与用户 +30 / -15 / 跳过 偏好学习；
// 3. 刚完成这组的真实负荷变化（力竭、加重、同重掉次、≤5 次大重量、接近 1RM、高次轻重）；
// 4. 动作衔接与本场累计疲劳（同肌群连练、下一动作负荷级别、已完成总组数）；
// 5. 个人训练目标、经验水平、风格偏好、Apple 健康恢复数据与 Apple Watch 实时心率。

enum BojiSmartRestStyle: String, CaseIterable, Identifiable {
    case strength
    case balanced
    case compact

    static let storageKey = "training.rest.style"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .strength: return "力量优先"
        case .balanced: return "均衡推荐"
        case .compact: return "紧凑高效"
        }
    }

    var subtitle: String {
        switch self {
        case .strength: return "延长大动作恢复，优先保住重量和次数"
        case .balanced: return "兼顾恢复质量与节奏，适合增肌和塑形"
        case .compact: return "压缩小肌群和轻负荷休息，控制训练时长"
        }
    }

    var multiplier: Double {
        switch self {
        case .strength: return 1.14
        case .balanced: return 1.0
        case .compact: return 0.86
        }
    }

    static var current: BojiSmartRestStyle {
        get {
            guard let raw = UserDefaults.standard.string(forKey: storageKey),
                  let style = BojiSmartRestStyle(rawValue: raw) else { return .balanced }
            return style
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: storageKey)
        }
    }
}

enum BojiSmartRest {
    /// 按动作名存最近 N 次「真实组间休息」秒数。
    private static let historyKey = "boji.smartRest.history.v1"
    private static let namesKey = "boji.smartRest.names.v1"
    private static let maxSamplesPerExercise = 12
    private static let minSamplesForMedian = 2

    static let minSeconds = 30
    static let maxSeconds = 300

    enum MovementTier: String, Equatable {
        case heavyCompound
        case machineCompound
        case isolation
        case bodyweightOrCore

        var defaultSeconds: Int {
            switch self {
            case .heavyCompound: return 150
            case .machineCompound: return 105
            case .isolation: return 70
            case .bodyweightOrCore: return 50
            }
        }

        var shortLabel: String {
            switch self {
            case .heavyCompound: return "重负荷复合组"
            case .machineCompound: return "器械复合组"
            case .isolation: return "孤立动作节奏"
            case .bodyweightOrCore: return "自重核心短歇"
            }
        }

        var reasonLabel: String {
            switch self {
            case .heavyCompound: return "自由重物复合基准 2:30"
            case .machineCompound: return "器械复合基准 1:45"
            case .isolation: return "小肌群孤立基准 1:10"
            case .bodyweightOrCore: return "自重核心基准 0:50"
            }
        }
    }

    struct LearnedExercise: Identifiable, Equatable {
        let id: String
        let name: String
        let medianSeconds: Int
        let sampleCount: Int
    }

    private static func normalized(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    static func classify(exerciseName: String, muscle: String, isBodyweight: Bool, isCompoundFallback: Bool) -> MovementTier {
        let name = exerciseName.lowercased()
        let m = muscle.lowercased()

        // 高负荷自重多关节优先归类为重负荷复合动作
        let heavyBodyweightKeywords = ["引体向上", "引体", "双杠臂屈伸", "双杠屈伸", "负重引体", "pull-up", "pull up", "chin-up", "dip"]
        if heavyBodyweightKeywords.contains(where: { name.contains($0) }) {
            return .heavyCompound
        }

        // 核心与腹肌优先归类为自重/核心
        let coreKeywords = ["卷腹", "平板支撑", "悬垂举腿", "举腿", "俄罗斯转体", "死虫", "鸟狗", "健腹轮", "侧桥", "plank", "crunch"]
        if m.contains("核心") || m.contains("腹") || coreKeywords.contains(where: { name.contains($0) }) {
            return .bodyweightOrCore
        }

        // 明确孤立动作关键词（优先拦截，避免「绳索窄握弯举」「反向蝴蝶机」被当成复合动作）
        let isolationKeywords = [
            "弯举", "侧平举", "前平举", "飞鸟", "夹胸", "蝴蝶机", "反向蝴蝶", "臂屈伸", "下压",
            "提踵", "耸肩", "腕弯举", "后束", "面拉", "外旋", "内旋", "伸膝", "腿屈伸", "腿弯举",
            "curl", "lateral raise", "fly", "extension", "pushdown", "calf", "shrug"
        ]
        if isolationKeywords.contains(where: { name.contains($0) }) {
            return .isolation
        }

        // 器械 / 绳索 / 史密斯复合动作
        let machineIndicators = ["器械", "绳索", "史密斯", "固定", "坐姿", "高位下拉", "下拉", "腿举", "倒蹬", "哈克", "machine", "cable", "smith", "pulldown", "leg press"]
        let compoundIndicators = ["卧推", "推胸", "推举", "深蹲", "硬拉", "划船", "下拉", "腿举", "倒蹬", "臀推", "分腿蹲", "箭步蹲", "蹲", "press", "squat", "deadlift", "row"]
        if machineIndicators.contains(where: { name.contains($0) }) && compoundIndicators.contains(where: { name.contains($0) }) {
            return .machineCompound
        }

        // 自由重量重负荷复合主项
        let heavyCompoundKeywords = ["深蹲", "硬拉", "卧推", "推举", "杠铃划船", "俯身划船", "箭步蹲", "分腿蹲", "保加利亚", "臀推", "抓举", "挺举", "squat", "deadlift", "bench press", "overhead press"]
        if heavyCompoundKeywords.contains(where: { name.contains($0) }) {
            return .heavyCompound
        }

        if isBodyweight {
            return .bodyweightOrCore
        }
        return isCompoundFallback ? .machineCompound : .isolation
    }

    private static func primaryMuscleGroup(_ muscle: String) -> String {
        let cleaned = muscle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return "" }
        let groups: [(String, [String])] = [
            ("胸肌", ["胸", "胸大肌", "上胸", "下胸"]),
            ("背部", ["背", "背阔", "上背", "中背", "下背", "斜方"]),
            ("肩部", ["肩", "三角肌", "前束", "中束", "后束"]),
            ("腿部", ["腿", "股四", "腘绳", "大腿", "小腿"]),
            ("臀部", ["臀", "臀大", "臀中"]),
            ("手臂", ["二头", "三头", "肱二", "肱三", "手臂", "前臂"]),
            ("核心", ["核心", "腹", "腰"])
        ]
        for (label, keys) in groups {
            if keys.contains(where: { cleaned.contains($0) }) {
                return label
            }
        }
        return cleaned
    }

    static func samples(for exerciseName: String) -> [Int] {
        let table = UserDefaults.standard.dictionary(forKey: historyKey) as? [String: [Int]] ?? [:]
        return table[normalized(exerciseName)] ?? []
    }

    static func record(seconds: Int, exerciseName: String) {
        // 手表可能在「跳过休息」后立刻报一个很小的值，这类不算有效样本。
        guard seconds >= 15, seconds <= 900 else { return }
        let trimmed = exerciseName.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = normalized(trimmed)
        guard !key.isEmpty else { return }
        var table = UserDefaults.standard.dictionary(forKey: historyKey) as? [String: [Int]] ?? [:]
        var list = table[key] ?? []
        list.append(clamp(seconds))
        if list.count > maxSamplesPerExercise {
            list.removeFirst(list.count - maxSamplesPerExercise)
        }
        table[key] = list
        UserDefaults.standard.set(table, forKey: historyKey)

        var names = UserDefaults.standard.dictionary(forKey: namesKey) as? [String: String] ?? [:]
        names[key] = trimmed
        UserDefaults.standard.set(names, forKey: namesKey)
    }

    /// 用户点击 +30 / -15 主动调整休息时长时，记录其偏好的目标休息时间。
    static func recordAdjustment(exerciseName: String, resultingPlannedSeconds: Int) {
        guard resultingPlannedSeconds >= minSeconds, resultingPlannedSeconds <= maxSeconds else { return }
        record(seconds: resultingPlannedSeconds, exerciseName: exerciseName)
    }

    /// 用户明显提前跳过休息（已歇满 20 秒且仍剩至少 15 秒）时，学习其更短的休息节奏。
    static func recordSkip(exerciseName: String, elapsedSeconds: Int, plannedSeconds: Int) {
        guard elapsedSeconds >= 20, plannedSeconds - elapsedSeconds >= 15 else { return }
        record(seconds: elapsedSeconds, exerciseName: exerciseName)
    }

    /// 该动作自己的历史休息中位数；样本太少就返回 nil，交给动作分级兜底。
    static func learnedMedian(for exerciseName: String) -> Int? {
        let list = samples(for: exerciseName).sorted()
        guard list.count >= minSamplesForMedian else { return nil }
        let mid = list.count / 2
        if list.count % 2 == 0 {
            return Int((Double(list[mid - 1] + list[mid]) / 2).rounded())
        }
        return list[mid]
    }

    static func allLearnedExercises() -> [LearnedExercise] {
        let table = UserDefaults.standard.dictionary(forKey: historyKey) as? [String: [Int]] ?? [:]
        let names = UserDefaults.standard.dictionary(forKey: namesKey) as? [String: String] ?? [:]
        return table.compactMap { key, list -> LearnedExercise? in
            guard !list.isEmpty else { return nil }
            let sorted = list.sorted()
            let mid = sorted.count / 2
            let median = sorted.count % 2 == 0
                ? Int((Double(sorted[mid - 1] + sorted[mid]) / 2).rounded())
                : sorted[mid]
            let displayName = names[key] ?? key
            return LearnedExercise(id: key, name: displayName, medianSeconds: median, sampleCount: sorted.count)
        }
        .sorted {
            if $0.sampleCount != $1.sampleCount { return $0.sampleCount > $1.sampleCount }
            return $0.name < $1.name
        }
    }

    static var totalSampleCount: Int {
        let table = UserDefaults.standard.dictionary(forKey: historyKey) as? [String: [Int]] ?? [:]
        return table.values.reduce(0) { $0 + $1.count }
    }

    static func resetLearned(for key: String) {
        let normalizedKey = normalized(key)
        var table = UserDefaults.standard.dictionary(forKey: historyKey) as? [String: [Int]] ?? [:]
        table.removeValue(forKey: normalizedKey)
        UserDefaults.standard.set(table, forKey: historyKey)

        var names = UserDefaults.standard.dictionary(forKey: namesKey) as? [String: String] ?? [:]
        names.removeValue(forKey: normalizedKey)
        UserDefaults.standard.set(names, forKey: namesKey)
    }

    static func resetAllLearned() {
        UserDefaults.standard.removeObject(forKey: historyKey)
        UserDefaults.standard.removeObject(forKey: namesKey)
    }

    struct Inputs {
        var exerciseName: String
        var exerciseMuscle: String = ""
        var plannedRest: Int
        /// 用户是否对该动作单独设置了自定义休息时长（nil 时走动作负荷分级而非全局默认盖死）。
        var hasExplicitExerciseRest: Bool = false
        /// 刚做完的那一组（没有就是还没开始）。
        var lastSet: TrainingSet?
        /// 刚做完那组之前的一组，用来判断掉力与重量跃升。
        var previousSet: TrainingSet?
        /// 接下来要做的那一组（决定递减组 / 热身组 / 冲力竭的特殊处理）。
        var nextSet: TrainingSet?
        /// 动作最后一组完成后，下一个待练动作是否为复合主项（向后兼容）。
        var nextExerciseIsCompound: Bool? = nil
        /// 下一个待练动作的 4 级负荷分级。
        var nextExerciseTier: MovementTier? = nil
        /// 下一个待练动作的主肌群。
        var nextExerciseMuscle: String? = nil
        var estimatedOneRM: Double?
        var isLastSetOfExercise: Bool
        var isCompound: Bool
        var isBodyweightOrCore: Bool = false
        /// 显式 4 级动作分级；为 nil 时按动作名与肌群自动推断。
        var movementTier: MovementTier? = nil
        /// 用户训练目标（如 增肌 / 减脂 / 提升力量 / 塑形）。
        var goal: String = ""
        /// 用户训练经验（如 新手 / 进阶 / 老手）。
        var experience: String = ""
        /// 本场训练已累计完成的组数。
        var sessionCompletedSets: Int = 0
        /// 当前动作已完成组数。
        var exerciseCompletedSets: Int = 0
        /// 智能休息风格偏好。
        var style: BojiSmartRestStyle = BojiSmartRestStyle.current
        /// Apple Watch 实时心率（未连接或无数据时为 0）。
        var liveHeartRateBPM: Int = 0
        /// 会员年龄（用于 Tanaka 公式估算最大心率）。
        var memberAge: Int = 30
        /// Apple 健康给出的恢复系数（1 = 正常）。
        var recovery: Double = 1
    }

    struct Suggestion: Equatable {
        var seconds: Int
        var reasons: [String]
        /// 在休息面板展示的一行精简依据（使用中文逗号分隔，绝不使用中点符号）。
        var shortReason: String = ""
    }

    /// 计算建议休息秒数，并给出完整依据 + 一行精简摘要（直接展示在休息台）。
    static func suggestion(_ input: Inputs) -> Suggestion {
        var reasons: [String] = []
        let learned = learnedMedian(for: input.exerciseName)
        let sampleCount = samples(for: input.exerciseName).count

        // 接下来是递减组：降重后几乎不休息。
        if input.nextSet?.setKind == .dropSet {
            return Suggestion(
                seconds: 10,
                reasons: ["下一组是递减组，降重后马上接着做"],
                shortReason: "递减组，降重衔接"
            )
        }
        // 刚做完热身组：短歇即可。
        if input.lastSet?.setKind == .warmup {
            return Suggestion(
                seconds: 40,
                reasons: ["热身组，短歇 40 秒进入状态"],
                shortReason: "热身组，短歇起手"
            )
        }

        let tier = input.movementTier ?? classify(
            exerciseName: input.exerciseName,
            muscle: input.exerciseMuscle,
            isBodyweight: input.isBodyweightOrCore,
            isCompoundFallback: input.isCompound
        )
        let movementDefault = tier.defaultSeconds

        // 基数：单动作设定（若有 ≥3 次习惯样本则与之融合）> 个人习惯混合动作分级 > 4 级动作科学基准。
        let base: Int
        let baseTag: String
        if input.hasExplicitExerciseRest && input.plannedRest > 0 {
            if let learned, sampleCount >= 3 {
                base = Int((Double(learned) * 0.55 + Double(input.plannedRest) * 0.45).rounded())
                reasons.append("结合动作基准与你的习惯 \(timeText(base))")
                baseTag = "计划与习惯融合"
            } else {
                base = input.plannedRest
                reasons.append("该动作设定 \(timeText(input.plannedRest))")
                baseTag = "按计划基准"
            }
        } else if let learned, sampleCount >= minSamplesForMedian {
            let weight = sampleCount >= 4 ? 0.72 : 0.55
            base = Int((Double(learned) * weight + Double(movementDefault) * (1.0 - weight)).rounded())
            reasons.append("结合你的习惯与动作基准 \(timeText(base))")
            baseTag = "按你的习惯"
        } else {
            base = movementDefault
            reasons.append(tier.reasonLabel)
            baseTag = tier.shortLabel
        }

        var dynamicTags: [String] = []
        func appendTag(_ tag: String) {
            if !dynamicTags.contains(tag) {
                dynamicTags.append(tag)
            }
        }

        var factor = input.style.multiplier
        if input.style != .balanced {
            reasons.append("\(input.style.title)风格")
        }

        // 目标与经验调节
        let goal = input.goal
        if goal.contains("力量") {
            factor *= 1.10
            reasons.append("力量目标优先恢复 +10%")
        } else if goal.contains("减脂") || goal.contains("燃脂") {
            factor *= 0.92
            reasons.append("减脂目标保持节奏 -8%")
        }
        if input.experience.contains("新手") && tier == .heavyCompound {
            factor *= 1.06
            reasons.append("重负荷动作稳步恢复 +6%")
        }

        var hasFatigueTag = false
        if let last = input.lastSet, !last.isTimedOrCardio {
            let lastWeight = last.effectiveWeight
            let lastReps = last.effectiveReps

            if last.setKind == .failure {
                factor *= 1.24
                reasons.append("刚做了力竭组 +24%")
                appendTag("上组力竭")
                hasFatigueTag = true
            } else if let previous = input.previousSet, !previous.isTimedOrCardio,
                      previous.effectiveReps > 0, lastReps > 0 {
                // 加重与掉次互斥：加重后次数减少属正常进阶，不误报疲劳掉次。
                let weightIncreased = previous.effectiveWeight > 0 && lastWeight > previous.effectiveWeight + 0.01
                if weightIncreased {
                    if lastWeight >= previous.effectiveWeight * 1.05 {
                        factor *= 1.10
                        reasons.append("刚加重 +10%")
                        appendTag("刚加重")
                    }
                } else if abs(lastWeight - previous.effectiveWeight) <= 0.01 {
                    let drop = 1.0 - Double(lastReps) / Double(previous.effectiveReps)
                    let repDelta = previous.effectiveReps - lastReps
                    if drop >= 0.15 && repDelta >= 2 {
                        factor *= 1.18
                        reasons.append("同重量次数回落 \(Int((drop * 100).rounded()))% +18%")
                        appendTag("次数回落")
                        hasFatigueTag = true
                    }
                }
            }

            if lastWeight > 0 && lastReps > 0 && lastReps <= 5 {
                factor *= 1.16
                reasons.append("大重量低次数（≤5次）+16%")
                appendTag("低次大重量")
            } else if let oneRM = input.estimatedOneRM, oneRM > 0, lastWeight >= oneRM * 0.82 {
                factor *= 1.12
                reasons.append("接近高负荷（≥82% 1RM）+12%")
                appendTag("接近高负荷")
            } else if lastReps >= 15 && last.setKind != .failure && tier != .heavyCompound {
                factor *= 0.86
                reasons.append("轻重量高次数节奏 -14%")
                appendTag("高次短歇")
            }
        }

        // 动作内后半程与本场累计疲劳
        if !input.isLastSetOfExercise, input.exerciseCompletedSets >= 3,
           (tier == .heavyCompound || tier == .machineCompound) {
            factor *= 1.06
            reasons.append("该动作第 \(input.exerciseCompletedSets) 组后半程 +6%")
            if !hasFatigueTag {
                appendTag("后半组偏累")
                hasFatigueTag = true
            }
        }
        if input.sessionCompletedSets >= 18 {
            factor *= 1.12
            reasons.append("本场已完成 \(input.sessionCompletedSets) 组 +12%")
            appendTag("本场累计较累")
        } else if input.sessionCompletedSets >= 12 {
            factor *= 1.06
            reasons.append("本场已完成 \(input.sessionCompletedSets) 组 +6%")
        }

        // 下一组 / 下一个动作前瞻（结合肌群衔接与负荷级别）
        if input.nextSet?.setKind == .failure {
            factor *= 1.10
            reasons.append("下一组冲力竭 +10%")
            appendTag("下组冲力竭")
        } else if input.isLastSetOfExercise {
            let currentGroup = primaryMuscleGroup(input.exerciseMuscle)
            let nextGroup = primaryMuscleGroup(input.nextExerciseMuscle ?? "")
            let sameMuscle = !currentGroup.isEmpty && currentGroup == nextGroup
            let resolvedNextTier: MovementTier? = input.nextExerciseTier ?? {
                guard let isComp = input.nextExerciseIsCompound else { return nil }
                return isComp ? .machineCompound : .isolation
            }()

            if sameMuscle {
                factor *= 1.12
                reasons.append("连续训练\(currentGroup) +12%")
                if resolvedNextTier == .heavyCompound {
                    factor *= 1.06
                    reasons.append("下一项为重负荷复合动作 +6%")
                    appendTag("连练\(currentGroup)，下项重负荷")
                } else {
                    appendTag("连练\(currentGroup)")
                }
            } else if let nextTier = resolvedNextTier {
                switch nextTier {
                case .heavyCompound:
                    factor *= 1.12
                    reasons.append("下一个是重负荷复合动作 +12%")
                    appendTag("下项重负荷")
                case .machineCompound:
                    factor *= 1.04
                    reasons.append("下一个是器械复合动作 +4%")
                    appendTag("下项复合动作")
                case .isolation:
                    factor *= 0.90
                    reasons.append("下一个是小肌群孤立动作 -10%")
                    appendTag("换孤立动作")
                case .bodyweightOrCore:
                    factor *= 0.88
                    reasons.append("下一个是自重核心动作 -12%")
                    appendTag("换核心动作")
                }
            } else {
                factor *= 1.03
                reasons.append("准备换下一个动作 +3%")
                appendTag("换下一个动作")
            }
        }

        // Apple Watch 实时心率联动（Tanaka 公式估算 HRmax = 208 - 0.7 × age）
        if input.liveHeartRateBPM > 40 {
            let age = max(18, min(80, input.memberAge))
            let hrMax = max(145.0, 208.0 - 0.7 * Double(age))
            let ratio = Double(input.liveHeartRateBPM) / hrMax
            if ratio >= 0.78 {
                factor *= 1.18
                reasons.append("手表心率 \(input.liveHeartRateBPM) bpm 偏高 +18%")
                appendTag("心率偏高")
            } else if ratio >= 0.70 {
                factor *= 1.08
                reasons.append("手表心率 \(input.liveHeartRateBPM) bpm 恢复中 +8%")
                appendTag("心率恢复中")
            }
        }

        if input.recovery > 1.001 {
            factor *= input.recovery
            reasons.append(recoveryReason ?? "今日恢复偏慢")
            appendTag("今日状态偏累")
        }

        // 叠加上限与下限，按 5 秒取整更直观好记。
        factor = min(max(factor, 0.70), 1.60)
        let rawSeconds = Double(base) * factor
        let rounded5 = Int((rawSeconds / 5.0).rounded()) * 5
        let clamped = clamp(rounded5)

        let shortTags = dynamicTags.isEmpty ? [baseTag] : Array(dynamicTags.prefix(2))
        let summary = shortTags.joined(separator: "，")
        return Suggestion(seconds: clamped, reasons: reasons, shortReason: summary)
    }

    /// 兼容旧调用。
    static func suggestedSeconds(_ input: Inputs) -> Int { suggestion(input).seconds }

    // MARK: 恢复系数（Apple 健康）

    private(set) static var recoveryFactor: Double = 1
    private(set) static var recoveryReason: String?
    private(set) static var hasHealthRecoveryData: Bool = false

    /// 训练页打开时调用：睡眠不足或静息心率高于近两周基线时，整体多歇一点。
    static func updateRecovery(today: HealthDay?, recent: [HealthDay]) {
        var factor = 1.0
        var reasons: [String] = []
        let sleepValue = (today?.nightSleep ?? today?.sleep)?.value
        let rhrValue = today?.restingHeartRate?.value
        hasHealthRecoveryData = (sleepValue != nil && (sleepValue ?? 0) > 0.5) || (rhrValue != nil && (rhrValue ?? 0) > 30)

        if let sleep = sleepValue, sleep > 0.5, sleep < 6 {
            factor *= 1.1
            reasons.append("昨晚只睡了 \(sleep.formatted(.number.precision(.fractionLength(1)))) 小时")
        }
        let baseline = recent.compactMap { $0.restingHeartRate?.value }.filter { $0 > 30 }
        if let rhr = rhrValue, rhr > 30, baseline.count >= 5 {
            let mean = baseline.reduce(0, +) / Double(baseline.count)
            if rhr >= mean + 5 {
                factor *= 1.08
                reasons.append("静息心率比平时高 \(Int((rhr - mean).rounded()))")
            }
        }
        recoveryFactor = min(factor, 1.2)
        recoveryReason = reasons.isEmpty ? nil : reasons.joined(separator: "，") + "，多歇一点"
    }

    // MARK: 手机端真实休息记录

    private static var lastCompletion: [String: Date] = [:]

    /// 手机上完成一组时调用：和同一动作上一组的完成时间相减，扣掉做这一组的时间，得到真实休息。
    static func noteSetCompleted(exerciseID: UUID, exerciseName: String, set: TrainingSet, at now: Date = Date()) {
        let key = exerciseID.uuidString
        defer { lastCompletion[key] = now }
        guard let previous = lastCompletion[key] else { return }
        let gap = now.timeIntervalSince(previous)
        // 做这一组本身花的时间：计时组按秒数，力量组按每次约 3 秒。
        let work = Double(set.durationSeconds ?? max(1, set.reps) * 3)
        let rest = Int((gap - work).rounded())
        guard gap < 900, rest >= 15 else { return }
        record(seconds: rest, exerciseName: exerciseName)
    }

    /// 撤销完成时不要把这次当成样本的起点。
    static func forgetCompletion(exerciseID: UUID) {
        lastCompletion.removeValue(forKey: exerciseID.uuidString)
    }

    static func clamp(_ seconds: Int) -> Int {
        min(maxSeconds, max(minSeconds, seconds))
    }

    /// 二断点格式化，UI 与通知共用一套写法。
    static func timeText(_ seconds: Int) -> String {
        let value = max(0, seconds)
        return String(format: "%d:%02d", value / 60, value % 60)
    }
}

extension AppStore {
    /// 手表回传的真实组间休息落库（按动作维度）。
    func recordRestSecondsActual(_ seconds: Int, exerciseName: String) {
        BojiSmartRest.record(seconds: seconds, exerciseName: exerciseName)
    }

    /// 该动作的历史最佳单组估算 1RM（Epley）。只读近 35 天（默认排除当天，避免刚做完的大重量拉高分母导致不触发高负荷判断）。
    func estimatedOneRM(exerciseName: String, excludingToday: Bool = true) -> Double? {
        let target = exerciseName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !target.isEmpty else { return nil }
        let today = Date()
        var best: Double = 0
        let startOffset = excludingToday ? 1 : 0
        for offset in startOffset..<36 {
            guard let date = ClubDates.calendar.date(byAdding: .day, value: -offset, to: today) else { continue }
            let day = log(for: date).confirmedTraining
            for ex in day.exercises where ex.displayName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == target {
                for set in ex.sets where set.validCompletion && !set.isTimedOrCardio {
                    let w = set.effectiveWeight, r = set.effectiveReps
                    guard w > 0, r > 0, set.setKind != .warmup else { continue }
                    let estimate = w * (1 + Double(min(r, 12)) / 30.0)
                    best = max(best, estimate)
                }
            }
        }
        return best > 0 ? best : nil
    }

    /// 当前该练的那一组（第一个还没完成的组）。
    func nextPendingSet(for exercise: Exercise) -> TrainingSet? {
        exercise.sets.first { !$0.validCompletion }
    }

    private static func isCompoundMovement(_ exercise: Exercise) -> Bool {
        let family = BojiMotionFamily.infer(
            exerciseName: exercise.displayName,
            muscle: exercise.muscle,
            isCardio: exercise.isCardioExercise
        )
        switch family {
        case .pushPress, .horizontalPull, .verticalPull, .lowerHold: return true
        case .armIsolation, .cardioRhythm, .nonExerciseRest: return false
        }
    }

    private static func movementTier(for exercise: Exercise) -> BojiSmartRest.MovementTier {
        let isBodyweight = exercise.loadMode == .bodyweight
        let isCompoundFallback = isCompoundMovement(exercise)
        return BojiSmartRest.classify(
            exerciseName: exercise.displayName,
            muscle: exercise.muscle,
            isBodyweight: isBodyweight,
            isCompoundFallback: isCompoundFallback
        )
    }

    /// 给这个动作的「下一组」算一个建议休息时长。
    func smartRestSuggestion(for exercise: Exercise, plannedRest: Int, nextExercise: Exercise? = nil, liveHeartRateBPM: Int = 0, sessionCompletedSets: Int = 0) -> Int {
        smartRestDetail(for: exercise, plannedRest: plannedRest, nextExercise: nextExercise, liveHeartRateBPM: liveHeartRateBPM, sessionCompletedSets: sessionCompletedSets).seconds
    }

    func smartRestDetail(for exercise: Exercise, plannedRest: Int, nextExercise: Exercise? = nil, liveHeartRateBPM: Int = 0, sessionCompletedSets: Int = 0) -> BojiSmartRest.Suggestion {
        guard !exercise.isCardioExercise else {
            let seconds = BojiSmartRest.clamp(plannedRest > 0 ? plannedRest : 60)
            return BojiSmartRest.Suggestion(seconds: seconds, reasons: ["有氧动作按计划"], shortReason: "有氧按计划")
        }
        let completed = exercise.sets.filter(\.validCompletion)
        let lastCompleted = completed.last
        // 正式组对比前一组时跳过热身组，避免热身轻重量高次到正式大重量低次被误判。
        let previousComparable: TrainingSet? = {
            guard let last = lastCompleted, completed.count >= 2 else { return nil }
            let prior = completed.dropLast()
            if last.setKind != .warmup {
                return prior.last(where: { $0.setKind != .warmup })
            }
            return prior.last
        }()
        let pending = nextPendingSet(for: exercise)
        let tier = Self.movementTier(for: exercise)
        let isCompound = tier == .heavyCompound || tier == .machineCompound
        let isBodyweightOrCore = tier == .bodyweightOrCore
        let isLast = pending == nil
        let nextTier = nextExercise.flatMap { $0.isCardioExercise ? nil : Self.movementTier(for: $0) }
        let nextIsCompound = nextTier.map { $0 == .heavyCompound || $0 == .machineCompound }
        return BojiSmartRest.suggestion(
            BojiSmartRest.Inputs(
                exerciseName: exercise.displayName,
                exerciseMuscle: exercise.muscle,
                plannedRest: plannedRest,
                hasExplicitExerciseRest: exercise.restSeconds != nil,
                lastSet: lastCompleted,
                previousSet: previousComparable,
                nextSet: pending,
                nextExerciseIsCompound: nextIsCompound,
                nextExerciseTier: nextTier,
                nextExerciseMuscle: nextExercise?.muscle,
                estimatedOneRM: estimatedOneRM(exerciseName: exercise.displayName),
                isLastSetOfExercise: isLast,
                isCompound: isCompound,
                isBodyweightOrCore: isBodyweightOrCore,
                movementTier: tier,
                goal: state.profile.goal,
                experience: state.profile.experience,
                sessionCompletedSets: sessionCompletedSets,
                exerciseCompletedSets: completed.count,
                style: BojiSmartRestStyle.current,
                liveHeartRateBPM: liveHeartRateBPM,
                memberAge: state.profile.age > 0 ? state.profile.age : 30,
                recovery: BojiSmartRest.recoveryFactor
            )
        )
    }

    /// 训练页休息台那句极简提示：直接说出这个数字的依据。
    func smartRestExplanation(for exercise: Exercise, plannedRest: Int, nextExercise: Exercise? = nil, liveHeartRateBPM: Int = 0, sessionCompletedSets: Int = 0) -> String {
        let detail = smartRestDetail(for: exercise, plannedRest: plannedRest, nextExercise: nextExercise, liveHeartRateBPM: liveHeartRateBPM, sessionCompletedSets: sessionCompletedSets)
        return detail.shortReason.isEmpty ? detail.reasons.prefix(2).joined(separator: "，") : detail.shortReason
    }
}

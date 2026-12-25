import SwiftUI

// MARK: - 部位摘要（「胸、三头」）
//
// BUILD186：训练页回到 183，184 的周历、AI 细状态行、上周复盘一行、区块标题都不用了，这个文件只留部位摘要：
// 记录组数页顶部卡、桌面小组件都用它。

enum B184DayFocus {
    /// 「胸、三头」：按组数从多到少取前两个部位；全是跑步 / 有氧时直接说「跑步」「有氧」。
    static func title(_ exercises: [Exercise]) -> String {
        guard !exercises.isEmpty else { return "" }
        if exercises.allSatisfy({ $0.isRunningExercise }) { return "跑步" }
        if exercises.allSatisfy({ $0.isCardioExercise }) { return "有氧" }
        var counts: [String: Int] = [:]
        var firstSeen: [String: Int] = [:]
        for (order, ex) in exercises.enumerated() where !ex.isCardioExercise {
            let short = shortMuscle(ex.muscle, name: ex.displayName)
            guard !short.isEmpty else { continue }
            counts[short, default: 0] += max(1, ex.sets.count)
            if firstSeen[short] == nil { firstSeen[short] = order }
        }
        let top = counts.sorted { a, b in
            a.value != b.value ? a.value > b.value : (firstSeen[a.key] ?? 0) < (firstSeen[b.key] ?? 0)
        }.map(\.key)
        if top.isEmpty { return "训练" }
        return top.prefix(2).joined(separator: "、")
    }

    static func shortMuscle(_ rawMuscle: String, name: String) -> String {
        let muscle = rawMuscle.trimmingCharacters(in: .whitespacesAndNewlines)
        let s = (muscle.isEmpty || muscle == "综合" ? name : muscle).lowercased()
        if s.contains("三头") { return "三头" }
        if s.contains("二头") { return "二头" }
        if s.contains("胸") || s.contains("chest") { return "胸" }
        if s.contains("背") || s.contains("back") || s.contains("引体") || s.contains("划船") { return "背" }
        if s.contains("肩") || s.contains("三角") || s.contains("shoulder") { return "肩" }
        if s.contains("腿") || s.contains("臀") || s.contains("深蹲") || s.contains("硬拉") || s.contains("leg") { return "腿" }
        if s.contains("手臂") || s.contains("臂") || s.contains("arm") { return "手臂" }
        if s.contains("腹") || s.contains("核心") || s.contains("core") || s.contains("abs") { return "核心" }
        return muscle.isEmpty ? "" : String(muscle.prefix(2))
    }

    /// 肌群线稿用：部位 → 组数。
    static func muscleSets(_ exercises: [Exercise]) -> [String: Int] {
        var out: [String: Int] = [:]
        for ex in exercises where !ex.isCardioExercise {
            out[ex.muscle, default: 0] += max(1, ex.sets.count)
        }
        return out
    }

    /// 「4 组 × 8 次  60 kg」/「3 组 × 12 次」/「30 分钟」。
    static func target(_ ex: Exercise) -> String {
        let sets = ex.sets
        guard let first = sets.first else { return "" }
        if let seconds = first.durationSeconds, seconds > 0 {
            let minutes = max(1, seconds / 60)
            return sets.count > 1 ? "\(sets.count) 组 × \(minutes) 分钟" : "\(minutes) 分钟"
        }
        var text = "\(sets.count) 组 × \(first.reps) 次"
        if first.weight > 0 {
            text += "  " + first.weight.formatted(.number.precision(.fractionLength(0...1))) + " kg"
        }
        return text
    }

    /// 和训前准备同一套估法：每组 次数 × 3 秒 + 组间休息；计时组按时长；每换一个动作 +60 秒；热身 5 分钟。
    static func estimatedMinutes(_ exercises: [Exercise], defaultRest: Int = 90) -> Int {
        guard !exercises.isEmpty else { return 0 }
        var seconds = 5.0 * 60
        for (index, ex) in exercises.enumerated() {
            let rest = Double(ex.restSeconds ?? defaultRest)
            for (setIndex, set) in ex.sets.enumerated() {
                if let duration = set.durationSeconds, duration > 0 { seconds += Double(duration) }
                else { seconds += Double(max(1, set.reps)) * 3 }
                if setIndex < ex.sets.count - 1 && !ex.isCardioExercise { seconds += rest }
            }
            if index < exercises.count - 1 { seconds += 60 }
        }
        return max(10, Int((seconds / 60).rounded()))
    }

    /// 某天之后的下一个训练日（休息日卡片里的「下次：周四 背 + 二头」）。
    static func nextTrainingDay(after date: Date, state: SavedState, limit: Int = 60) -> (date: Date, title: String)? {
        let calendar = ClubDates.calendar
        let start = calendar.startOfDay(for: date)
        for offset in 1...limit {
            guard let day = calendar.date(byAdding: .day, value: offset, to: start) else { continue }
            let exercises = state.days[ClubDates.key(day)]?.exercises ?? []
            if !exercises.isEmpty, state.days[ClubDates.key(day)]?.plannedMoveDestination == nil {
                return (day, title(exercises))
            }
        }
        return nil
    }

    static func weekdayShort(_ date: Date) -> String {
        let labels = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        let weekday = ClubDates.calendar.component(.weekday, from: date)
        return labels[max(0, min(6, weekday - 1))]
    }
}

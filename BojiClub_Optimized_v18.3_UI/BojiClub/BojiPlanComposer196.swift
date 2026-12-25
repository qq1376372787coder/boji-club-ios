import SwiftUI

// MARK: - BUILD196 #6：编排计划（数据层）
//
// 节奏有两种：按星期 / 循环（练几休几和推拉腿这类分化是同一件事）；每个训练日（Day A、B、C……）练什么：选训练包或自己挑动作。
// 数据层：按星期的走原来的 saveWeeklyPlan130（能每周自动续上）；其余按天展开，走 saveSchedulePlan196。
//
// BUILD197-v13：原来的「三步页」（BojiPlanComposerFlow196 / Content196 / Schedule196）和另一个「新建计划包」页
// （BojiPlanPackCreator197）是同一件事的两套界面，现在合成一个计划制作台 BojiPlanWorkbench197（BojiPlanWorkbench197.swift），
// 这里只保留数据模型（BojiPlanComposerModel196）和 4 周日历小件。

@MainActor
final class BojiPlanComposerModel196: ObservableObject {
    enum Mode: String, CaseIterable, Identifiable {
        // BUILD216 #9：新建计划默认优先展示「练几休几」，其次「每周几练」。
        case loop, weekdays
        var id: String { rawValue }
        var title: String {
            switch self {
            case .loop: return "练几休几"
            case .weekdays: return "每周几练"
            }
        }
        var detail: String {
            switch self {
            case .loop: return "按连续训练与休息天数交替排课，比如连练 3 天休息 1 天"
            case .weekdays: return "固定每周哪几天训练，比如周一、三、五"
            }
        }
        var symbol: String {
            switch self {
            case .loop: return "repeat"
            case .weekdays: return "calendar"
            }
        }
    }

    enum Slot: Equatable, Hashable {
        case train(Int)
        case rest
    }

    enum SplitPreset: String, CaseIterable, Identifiable {
        case ppl, upperLower, fullBody, custom
        var id: String { rawValue }
        var title: String {
            switch self {
            case .ppl: return "推拉腿"
            case .upperLower: return "上下肢"
            case .fullBody: return "全身"
            case .custom: return "自定义"
            }
        }
        var names: [String] {
            switch self {
            case .ppl: return ["推", "拉", "腿"]
            case .upperLower: return ["上肢", "下肢"]
            case .fullBody: return ["全身"]
            case .custom: return ["A", "B"]
            }
        }
        /// 自动填训练包用的关键字。
        var packKeywords: [String] {
            switch self {
            case .ppl: return ["胸", "背", "腿"]
            case .upperLower: return ["胸", "腿"]
            case .fullBody: return ["全身"]
            case .custom: return []
            }
        }
    }

    /// BUILD216 #9：新建计划默认展示「练几休几」。
    @Published var mode: Mode = .loop
    /// 按星期：0 = 周一 … 6 = 周日。
    @Published var weekdays: Set<Int> = [0, 2, 4]
    /// 循环：一轮的顺序（训练日 / 休息）。
    @Published var preset: SplitPreset = .ppl
    @Published var sequence: [Slot] = [.train(0), .train(1), .train(2), .rest]
    /// 每个训练日的内容（Day A、B、C……）。
    @Published var templates: [ManualPlanDay] = []
    @Published var start = ClubDates.calendar.startOfDay(for: Date())
    @Published var weeks = 4
    @Published var repeats = true
    @Published var title = ""
    @Published var finished = false
    /// BUILD197-v13：目标（存进「我的计划包」时写进共享计划）。「新手 / 进阶 / 老手」没人能给自己的计划准确定级，去掉了。
    @Published var goal = "增肌"
    /// 这次编排的稳定编号：封面编号、计划包 id 都用它，保存前后封面不变。
    let coverSeed = UUID().uuidString

    init() {
        syncTemplates()
    }

    static let weekdayNames = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]
    static let letters = ["A", "B", "C", "D", "E", "F"]

    /// 这种节奏需要几种不同的训练日。
    var templateCount: Int {
        switch mode {
        case .weekdays: return max(1, weekdays.count)
        case .loop: return max(1, sequence.compactMap { if case .train(let i) = $0 { return i } else { return nil } }.max().map { $0 + 1 } ?? 1)
        }
    }

    /// 一轮里练几天、休几天（循环模式）。
    var loopTrainCount: Int { sequence.filter { if case .train = $0 { return true } else { return false } }.count }
    var loopRestCount: Int { sequence.count - loopTrainCount }

    /// 一轮的形状（给预览条用）：true = 练，false = 休。
    var rhythm: [Bool] {
        switch mode {
        case .weekdays: return (0..<7).map { weekdays.contains($0) }
        case .loop: return sequence.map { if case .train = $0 { return true } else { return false } }
        }
    }

    var rhythmLabel: String {
        switch mode {
        case .weekdays: return "每周 \(weekdays.count) 练：" + weekdays.sorted().map { Self.weekdayNames[$0] }.joined(separator: "、")
        case .loop: return "练 \(loopTrainCount) 休 \(loopRestCount)"
        }
    }

    /// 练几休几模式：直接设定连练 N 天（1–6）与连休 M 天（1–3），保留已配好的训练日内容。
    func setTrainRest(train: Int, rest: Int) {
        let t = max(1, min(6, train))
        let r = max(1, min(3, rest))
        preset = .custom
        sequence = (0..<t).map { .train($0) } + Array(repeating: .rest, count: r)
        syncTemplates()
    }

    func templateName(_ index: Int) -> String {
        if templates.indices.contains(index), !templates[index].title.trimmingCharacters(in: .whitespaces).isEmpty {
            return templates[index].title
        }
        switch mode {
        case .weekdays:
            let sorted = weekdays.sorted()
            return sorted.indices.contains(index) ? Self.weekdayNames[sorted[index]] : "训练日"
        case .loop:
            return "Day " + (Self.letters.indices.contains(index) ? Self.letters[index] : "\(index + 1)")
        }
    }

    /// 训练日数量变了：多的补空白，少的截掉（已经填好的保留）。
    func syncTemplates() {
        let count = templateCount
        if templates.count < count { templates += Array(repeating: ManualPlanDay(), count: count - templates.count) }
        if templates.count > count { templates = Array(templates.prefix(count)) }
    }

    func applyPreset(_ next: SplitPreset, packs: [ManualPlanTemplate]) {
        preset = next
        let names = next.names
        var seq: [Slot] = names.indices.map { .train($0) }
        seq.append(.rest)
        sequence = seq
        templates = names.enumerated().map { index, name in
            var day = ManualPlanDay()
            let keywords = next.packKeywords
            if keywords.indices.contains(index),
               let found = packs.first(where: { $0.draft.title.contains(keywords[index]) || ($0.draft.planIntent ?? "").contains(keywords[index]) }) {
                day = BojiPlanPackEngine.planDay(from: found)
            }
            day.title = next == .custom ? "" : name
            return day
        }
    }

    /// 展开成按天的安排：从开始日起 weeks×7 天。
    func schedule() -> [ManualPlanDay] {
        let total = max(7, min(84, weeks * 7))
        switch mode {
        case .weekdays:
            let map = weekdayDays()
            return (0..<total).map { offset in
                guard let date = ClubDates.calendar.date(byAdding: .day, value: offset, to: start) else { return ManualPlanDay() }
                return map[WeeklyPlanRules130.index(date)]
            }
        case .loop:
            let cycle = sequence.count
            return (0..<total).map { offset in
                if case .train(let i) = sequence[offset % max(1, cycle)], templates.indices.contains(i) { return templates[i] }
                return ManualPlanDay()
            }
        }
    }

    /// 按星期：7 格（0 = 周一）。
    func weekdayDays() -> [ManualPlanDay] {
        var days = Array(repeating: ManualPlanDay(), count: 7)
        for (index, weekday) in weekdays.sorted().enumerated() where templates.indices.contains(index) {
            days[weekday] = templates[index]
        }
        return days
    }

    /// 还没配动作的训练日（保存前拦一下）。
    var emptyTemplates: [Int] { (0..<templateCount).filter { !templates.indices.contains($0) || templates[$0].movements.isEmpty } }

    var defaultTitle: String {
        switch mode {
        case .weekdays: return "每周 \(weekdays.count) 练"
        case .loop: return "练\(loopTrainCount)休\(loopRestCount)"
        }
    }
}

struct BojiComposerDayRoute196: Identifiable, Hashable {
    let index: Int
    var id: Int { index }
}

// MARK: 共用小件

/// 4 周日历：训练日墨色圆点 + 训练名，休息留白。
struct BojiComposerCalendar196: View {
    let start: Date
    let schedule: [ManualPlanDay]

    var body: some View {
        let lead = WeeklyPlanRules130.index(start)
        let rows = Int(ceil(Double(lead + schedule.count) / 7.0))
        VStack(spacing: 8) {
            HStack(spacing: 4) {
                ForEach(BojiPlanComposerModel196.weekdayNames, id: \.self) { name in
                    Text(String(name.suffix(1)))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(BojiColor.textTertiary)
                        .frame(maxWidth: .infinity)
                }
            }
            ForEach(0..<rows, id: \.self) { row in
                HStack(spacing: 4) {
                    ForEach(0..<7, id: \.self) { col in
                        let offset = row * 7 + col - lead
                        if offset >= 0, offset < schedule.count, let date = ClubDates.calendar.date(byAdding: .day, value: offset, to: start) {
                            let day = schedule[offset]
                            let active = !day.movements.isEmpty
                            VStack(spacing: 3) {
                                Text(ClubDates.label(date, format: "d"))
                                    .font(.system(size: 15, weight: active ? .semibold : .regular, design: .rounded).monospacedDigit())
                                    .foregroundStyle(active ? BojiColor.textPrimary : BojiColor.textTertiary)
                                Circle()
                                    .fill(active ? BojiColor.textPrimary : Color.clear)
                                    .frame(width: 5, height: 5)
                                Text(active ? String((day.title.isEmpty ? "练" : day.title).prefix(2)) : " ")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(BojiColor.textSecondary)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, minHeight: 46)
                        } else {
                            Color.clear.frame(maxWidth: .infinity, minHeight: 46)
                        }
                    }
                }
            }
        }
    }
}

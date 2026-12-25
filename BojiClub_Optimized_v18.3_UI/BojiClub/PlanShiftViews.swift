import SwiftUI

// B1–B3：计划「调整日期／顺延」闭环。
// 选范围 → 预览前后 → 冲突检查（不静默覆盖）→ 用户确认 → 记录版本 → 只改未来安排。
// 已开始／已完成日程永远不进范围；替换仅限明确勾选的、尚未开始的可编辑安排，并留快照可追溯。

// MARK: - 顺延记录（随 DayLog 同步；旧数据无此字段可正常解码）

struct PlanShiftRecord: Codable, Equatable, Identifiable {
    let id: String
    let createdAt: Date
    let shiftDays: Int
    /// 原日期 → 新日期（key 为 yyyy-MM-dd）。
    let moves: [String: String]
    /// 被明确替换的原目标日完整动作快照（date → 动作含逐组参数），可据此恢复。
    var replaced: [String: [AIPlanExercise]] = [:]
    /// 目标日期 → 来源计划周期的 start（保留来源版本依据，跨周时不丢上下文）。
    var sourceCycles: [String: String]? = nil
    /// 本次调整实际涉及的日期范围（生效范围）。
    var effectScope: [String]? = nil
    /// 调整原因：user_shift / coach_schedule_shift 等。
    var reason: String? = nil
    var note: String { "顺延 \(shiftDays) 天  \(moves.count) 个安排" }
}

// MARK: - 校验与执行规则

enum ClubShiftRules {
    /// 可参与顺延的未来安排日：有动作、未开始、无未确认训练。
    /// BUILD214：`includeToday` 时今天尚未开始的安排也能一起往后推（「今天休息，后面往后推」要把今天的也挪走）。
    static func movableDates(state: SavedState, now: Date = Date(), includeToday: Bool = false) -> [Date] {
        state.days.keys.compactMap(ClubDates.date).filter { date in
            guard ClubDates.isFuture(date, now: now)
                    || (includeToday && ClubDates.calendar.isDate(date, inSameDayAs: now)) else { return false }
            let day = state.days[ClubDates.key(date)] ?? DayLog()
            return !day.exercises.isEmpty && !WorkoutEditing.isProtected(day) && !day.hasUnconfirmedTraining
        }.sorted()
    }

    /// 冲突分类：hard=目标日已开始/已完成/有未确认训练（整批拒绝）；soft=目标日有未开始安排（需显式勾选替换）。
    struct Conflicts {
        var hard: [String] = []
        var soft: [String] = []
    }
    static func conflicts(moves: [(String, String)], state: SavedState) -> Conflicts {
        var result = Conflicts()
        let sources = Set(moves.map(\.0))
        for (_, target) in moves {
            let day = state.days[target] ?? DayLog()
            if WorkoutEditing.isProtected(day) || day.hasUnconfirmedTraining {
                result.hard.append("\(target)（已开始或已有未确认训练）")
            } else if !day.exercises.isEmpty && !sources.contains(target) {
                result.soft.append(target)
            }
        }
        return result
    }

    /// 目标日不属于任何现成周期时，以源周期的周界为基准找目标所在的那一周，
    /// 保证新周期仍是合法的七天区间（start..start+6）。
    static func shiftWeekAnchor(sourceCycle: TrainingCycle?, target: String) -> String {
        guard let sourceCycle, let origin = ClubDates.date(fromKey: sourceCycle.start),
              let targetDate = ClubDates.date(fromKey: target) else { return target }
        let delta = ClubDates.calendar.dateComponents([.day], from: origin, to: targetDate).day ?? 0
        let weeks = Int(floor(Double(delta) / 7.0))
        guard let anchor = ClubDates.calendar.date(byAdding: .day, value: weeks * 7, to: origin) else { return target }
        return ClubDates.key(anchor)
    }

    struct DestinationPlan {
        /// 目标日期 → 应归属的周期。
        var cycles: [String: TrainingCycle] = [:]
        /// 目标日期 → 来源周期 start（用于版本追溯）。
        var sourceStarts: [String: String] = [:]
    }
    /// 顺延前为每个目标日确定合法周期：
    /// 1) 目标日已有覆盖它的周期（跨计划顺延）→ 目标所在周期；
    /// 2) 目标仍在源周期七天窗口内 → 源周期；
    /// 3) 否则按源周期周界创建目标所在周的合法七天周期。
    static func destinations(moves: [(String, String)], days: [String: DayLog],
                             cycles: [TrainingCycle]) -> DestinationPlan {
        var plan = DestinationPlan()
        for (source, target) in moves {
            let sourceDay = days[source] ?? DayLog()
            let sourceCycle = sourceDay.planCycle.flatMap { $0.dates.contains(source) ? $0 : nil }
                ?? cycles.first(where: { $0.dates.contains(source) && $0.plannedDates.contains(source) })
                ?? cycles.first(where: { $0.dates.contains(source) })
            if let sourceCycle { plan.sourceStarts[target] = sourceCycle.start }
            if let existing = days[target]?.planCycle, existing.dates.contains(target) {
                plan.cycles[target] = existing
            } else if let existing = cycles.first(where: { $0.dates.contains(target) }) {
                plan.cycles[target] = existing
            } else if let sourceCycle, sourceCycle.dates.contains(target) {
                plan.cycles[target] = sourceCycle
            } else {
                let anchor = shiftWeekAnchor(sourceCycle: sourceCycle, target: target)
                if let cycle = TrainingCycle.week(anchoredAt: anchor,
                                                  sourceJobID: sourceCycle?.sourceJobID,
                                                  explanationVersion: sourceCycle?.explanationVersion) {
                    plan.cycles[target] = cycle
                }
            }
        }
        return plan
    }

    /// 快照指纹：预览后任何相关日期的安排或参数变化（组数/重量/次数/休息）都会使确认失效。
    static func fingerprint(_ days: [String: DayLog]) -> String {
        days.keys.sorted().map { key in
            let exercises = ClubPlanChangeRules.snapshot(days[key]?.exercises ?? [])
            let detail = exercises.map { exercise in
                let sets = exercise.sets.map {
                    "\($0.weight ?? -1)/\($0.reps)/\($0.durationSeconds ?? -1)"
                }.joined(separator: ",")
                return "\(exercise.displayName)#\(exercise.rest_seconds ?? -1)[\(sets)]"
            }.joined(separator: ";")
            return key + "/" + detail
        }.joined(separator: "|")
    }
}

// MARK: - AppStore 执行

// 顺延执行在 AppStore.swift（需要访问持久化事务与私有状态）。

// MARK: - 日历内单日调整

struct PlanMovePreview: Equatable {
    let sourceKey: String
    let targetKey: String
    let sourceExercises: [AIPlanExercise]
    let replacedExercises: [AIPlanExercise]
    let hardConflicts: [String]
    let softConflicts: [String]
    let sourceCycleStart: String?
    let targetCycleStart: String?
    let fingerprint: String
    let dayDelta: Int
    var hasHardConflict: Bool { !hardConflicts.isEmpty }
}

enum PlanMoveStrategy: String, CaseIterable, Identifiable {
    case insertShift
    case swap
    case replace
    var id: String { rawValue }
}

struct PlanMovePlan: Equatable {
    let sourceKey: String
    let targetKey: String
    let strategy: PlanMoveStrategy
    let cascadeAfterSource: Bool
    let moves: [(String, String)]
    let replaceTargets: Set<String>
    let hardConflicts: [String]
    let softConflicts: [String]
    let fingerprint: String
    let dayDelta: Int
    let hasFutureAfterSource: Bool
    let targetHadExercises: Bool

    var hasHardConflict: Bool { !hardConflicts.isEmpty }

    static func == (lhs: PlanMovePlan, rhs: PlanMovePlan) -> Bool {
        lhs.sourceKey == rhs.sourceKey
            && lhs.targetKey == rhs.targetKey
            && lhs.strategy == rhs.strategy
            && lhs.cascadeAfterSource == rhs.cascadeAfterSource
            && lhs.moves.count == rhs.moves.count
            && zip(lhs.moves, rhs.moves).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 }
            && lhs.replaceTargets == rhs.replaceTargets
            && lhs.hardConflicts == rhs.hardConflicts
            && lhs.softConflicts == rhs.softConflicts
            && lhs.fingerprint == rhs.fingerprint
            && lhs.dayDelta == rhs.dayDelta
            && lhs.hasFutureAfterSource == rhs.hasFutureAfterSource
            && lhs.targetHadExercises == rhs.targetHadExercises
    }
}

/// BUILD216：统一规划「换到别的日子 / 提前练后面的课 / 计划板调期」的移动集合。
/// 支持目标日选今天，并在目标日已有未开始安排时支持「插入并顺延平移（含可选连同后续日历整体顺延）」「对调」「替换」。
enum PlanMovePlanner {
    static func build(
        source: String,
        target: String,
        strategy: PlanMoveStrategy,
        cascadeAfterSource: Bool = false,
        state: SavedState,
        now: Date = Date()
    ) -> PlanMovePlan? {
        let calendar = ClubDates.calendar
        let todayKey = ClubDates.key(now)
        guard source != target,
              let sourceDate = ClubDates.date(fromKey: source),
              let targetDate = ClubDates.date(fromKey: target),
              source >= todayKey,
              target >= todayKey else { return nil }

        let sourceDay = state.days[source] ?? DayLog()
        guard !sourceDay.exercises.isEmpty,
              !WorkoutEditing.isProtected(sourceDay),
              !sourceDay.hasUnconfirmedTraining else { return nil }

        let targetDay = state.days[target] ?? DayLog()
        let delta = calendar.dateComponents([.day], from: sourceDate, to: targetDate).day ?? 0
        let targetHadExercises = !targetDay.exercises.isEmpty
        let allMovableDates = ClubShiftRules.movableDates(state: state, now: now, includeToday: true)
        let hasFutureAfterSource = allMovableDates.contains { ClubDates.key($0) > source }

        var moves: [(String, String)] = [(source, target)]
        var replaceTargets: Set<String> = []
        var extraHard: [String] = []

        if WorkoutEditing.isProtected(targetDay) || targetDay.hasUnconfirmedTraining {
            extraHard.append("\(target)（已开始或已有未确认训练）")
        } else if targetHadExercises {
            switch strategy {
            case .replace:
                moves = [(source, target)]
                replaceTargets = [target]
            case .swap:
                moves = [(source, target), (target, source)]
            case .insertShift:
                if target < source {
                    // 往前提前（如 15 号 → 13 号今天）：15→13，区间 [13..<15] 依次顺延 +1 天（13→14, 14→15）。
                    // 若勾选「后面日历也整体顺延」，则 source 之后所有未开始安排一并 +1 天。
                    var cursor = targetDate
                    while cursor < sourceDate {
                        let k = ClubDates.key(cursor)
                        let day = state.days[k] ?? DayLog()
                        if WorkoutEditing.isProtected(day) || day.hasUnconfirmedTraining {
                            extraHard.append("\(k)（已开始或已有未确认训练）")
                        }
                        guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
                        cursor = next
                    }
                    let shiftRangeDates: [Date]
                    if cascadeAfterSource {
                        shiftRangeDates = allMovableDates.filter { d in
                            let k = ClubDates.key(d)
                            return k >= target && k != source
                        }
                    } else {
                        shiftRangeDates = allMovableDates.filter { d in
                            let k = ClubDates.key(d)
                            return k >= target && k < source
                        }
                    }
                    moves = [(source, target)]
                    for d in shiftRangeDates {
                        if let shifted = calendar.date(byAdding: .day, value: 1, to: d) {
                            moves.append((ClubDates.key(d), ClubDates.key(shifted)))
                        }
                    }
                } else {
                    // 往后推到已有安排的日子（如 13 号 → 15 号）：13→15，15 号及后面所有未开始安排整体 +1 天。
                    let shiftRangeDates = allMovableDates.filter { d in
                        let k = ClubDates.key(d)
                        return k >= target && k != source
                    }
                    moves = [(source, target)]
                    for d in shiftRangeDates {
                        if let shifted = calendar.date(byAdding: .day, value: 1, to: d) {
                            moves.append((ClubDates.key(d), ClubDates.key(shifted)))
                        }
                    }
                }
            }
        }

        let conflicts = ClubShiftRules.conflicts(moves: moves, state: state)
        let hard = Array(Set(extraHard + conflicts.hard)).sorted()
        let soft = conflicts.soft.filter { !replaceTargets.contains($0) }

        var involved: [String: DayLog] = [:]
        for (from, to) in moves {
            involved[from] = state.days[from] ?? DayLog()
            involved[to] = state.days[to] ?? DayLog()
        }

        return PlanMovePlan(
            sourceKey: source,
            targetKey: target,
            strategy: strategy,
            cascadeAfterSource: cascadeAfterSource,
            moves: moves,
            replaceTargets: replaceTargets,
            hardConflicts: hard,
            softConflicts: soft,
            fingerprint: ClubShiftRules.fingerprint(involved),
            dayDelta: delta,
            hasFutureAfterSource: hasFutureAfterSource,
            targetHadExercises: targetHadExercises
        )
    }
}

/// BUILD216：改前 / 改后双排日历对比条，供「换到别的日子」与「提前练后面的课」共用。
struct PlanMoveTimelinePreviewCard: View {
    let plan: PlanMovePlan
    let state: SavedState

    private var calendar: Calendar { ClubDates.calendar }

    private var timelineDates: [Date] {
        let allKeys = plan.moves.flatMap { [$0.0, $0.1] }
        let dates = allKeys.compactMap(ClubDates.date(fromKey:))
        let first = dates.min() ?? calendar.startOfDay(for: Date())
        let last = dates.max() ?? first
        let span = min(13, max(5, calendar.dateComponents([.day], from: first, to: last).day ?? 5))
        return (0...span).compactMap { calendar.date(byAdding: .day, value: $0, to: first) }
    }

    private var afterMap: [String: String] {
        var map: [String: String] = [:]
        for (from, to) in plan.moves { map[to] = from }
        return map
    }

    var body: some View {
        let dates = timelineDates
        let after = afterMap
        let sources = Set(plan.moves.map(\.0))
        let targets = Set(plan.moves.map(\.1))
        let extraMoved = max(0, plan.moves.count - dates.filter { sources.contains(ClubDates.key($0)) }.count)

        VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 8) {
                    timelineRow(title: "现在", dates: dates) { key in
                        (label: focus(of: key), highlight: sources.contains(key) || targets.contains(key))
                    }
                    timelineRow(title: "改后", dates: dates) { key in
                        if let from = after[key] { return (label: focus(of: from), highlight: true) }
                        if sources.contains(key) { return (label: "", highlight: true) }
                        return (label: focus(of: key), highlight: false)
                    }
                }
                .padding(.vertical, 2)
            }
            .bojiUnclip()

            if extraMoved > 0 {
                Text("后面还有 \(extraMoved) 次安排会同步顺延 1 天，练过的记录不受影响。")
                    .font(.caption)
                    .foregroundStyle(BojiColor.textTertiary)
            } else {
                Text("仅调整未开始的安排，练过的记录不受影响。")
                    .font(.caption)
                    .foregroundStyle(BojiColor.textTertiary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .bojiDS3Card()
    }

    private func timelineRow(title: String, dates: [Date], cell: @escaping (String) -> (label: String, highlight: Bool)) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(BojiColor.textTertiary)
                .frame(width: 38, alignment: .leading)
                .padding(.top, 18)
            ForEach(dates, id: \.self) { date in
                let key = ClubDates.key(date)
                let value = cell(key)
                let isTarget = key == plan.targetKey
                VStack(spacing: 4) {
                    Text(calendar.isDateInToday(date) ? "今" : ClubDates.label(date, format: "EEEEE"))
                        .font(.system(size: 11))
                        .foregroundStyle(isTarget ? BojiColor.textPrimary : BojiColor.textTertiary)
                    Text("\(calendar.component(.day, from: date))")
                        .font(.system(size: 15, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(BojiColor.textPrimary)
                    Text(value.label.isEmpty ? "休" : value.label)
                        .font(.system(size: 11, weight: value.label.isEmpty ? .regular : .semibold))
                        .foregroundStyle(value.label.isEmpty ? BojiColor.textTertiary : BojiColor.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .frame(width: 44, height: 68)
                .background(
                    RoundedRectangle(cornerRadius: BojiDS3.Radius.small, style: .continuous)
                        .fill(value.highlight ? BojiColor.inkPrimary.opacity(0.08) : Color.clear)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: BojiDS3.Radius.small, style: .continuous)
                        .strokeBorder(isTarget ? BojiColor.inkPrimary.opacity(0.28) : Color.clear, lineWidth: 1)
                )
            }
        }
    }

    private func focus(of key: String) -> String {
        let exercises = state.days[key]?.exercises ?? []
        guard !exercises.isEmpty else { return "" }
        if exercises.allSatisfy(\.isRunningExercise) { return "跑步" }
        if exercises.allSatisfy(\.isCardioExercise) { return "有氧" }
        var seen: [String] = []
        for exercise in exercises where !exercise.isCardioExercise {
            let muscle = exercise.muscle.trimmingCharacters(in: .whitespacesAndNewlines)
            let short = String(muscle.prefix(2))
            if !short.isEmpty, !seen.contains(short) { seen.append(short) }
        }
        return seen.prefix(2).joined(separator: "、").isEmpty ? "训练" : seen.prefix(2).joined(separator: "、")
    }
}

enum PlanMoveRules {
    static func preview(source: String, target: String, state: SavedState, now: Date = Date()) -> PlanMovePreview? {
        let todayKey = ClubDates.key(now)
        guard source != target,
              let sourceDate = ClubDates.date(fromKey: source),
              let targetDate = ClubDates.date(fromKey: target),
              source >= todayKey,
              target >= todayKey else { return nil }
        let sourceDay = state.days[source] ?? DayLog()
        guard !sourceDay.exercises.isEmpty,
              !WorkoutEditing.isProtected(sourceDay),
              !sourceDay.hasUnconfirmedTraining else { return nil }
        let targetDay = state.days[target] ?? DayLog()
        let conflicts = ClubShiftRules.conflicts(moves: [(source, target)], state: state)
        let cycles = TrainingCycle.available(days: state.days, now: now)
        let destinations = ClubShiftRules.destinations(moves: [(source, target)], days: state.days, cycles: cycles)
        var involved = [String: DayLog]()
        involved[source] = sourceDay
        involved[target] = targetDay
        let delta = ClubDates.calendar.dateComponents([.day], from: sourceDate, to: targetDate).day ?? 0
        return PlanMovePreview(
            sourceKey: source, targetKey: target,
            sourceExercises: ClubPlanChangeRules.snapshot(sourceDay.exercises),
            replacedExercises: ClubPlanChangeRules.snapshot(targetDay.exercises),
            hardConflicts: conflicts.hard, softConflicts: conflicts.soft,
            sourceCycleStart: sourceDay.planCycle?.start ?? destinations.sourceStarts[target],
            targetCycleStart: destinations.cycles[target]?.start,
            fingerprint: ClubShiftRules.fingerprint(involved),
            dayDelta: delta)
    }
}

struct PlanMoveSheet: View {
    let sourceDate: Date
    /// BUILD184 #4：从周历拖放进来时目标日已选好。
    var initialTarget: Date? = nil
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.clubPushed132) private var pushed
    @State private var displayedMonth = Date()
    @State private var targetDate: Date?
    @State private var strategy: PlanMoveStrategy = .insertShift
    @State private var cascadeAfterSource = false
    @State private var busy = false
    @State private var error: String?
    @State private var loaded = false

    private var sourceKey: String { ClubDates.key(sourceDate) }
    private var targetKey: String? { targetDate.map(ClubDates.key) }
    private var movePlan: PlanMovePlan? {
        guard let targetKey else { return nil }
        return PlanMovePlanner.build(
            source: sourceKey,
            target: targetKey,
            strategy: strategy,
            cascadeAfterSource: cascadeAfterSource,
            state: store.state
        )
    }
    private var canConfirm: Bool {
        guard let movePlan else { return false }
        return !movePlan.hasHardConflict && movePlan.softConflicts.isEmpty
    }

    /// BUILD214：「12月12日 → 12月15日」这一行的日期写法。
    private func dayLabel(_ date: Date) -> String {
        ClubDates.calendar.isDateInToday(date) ? "今天" : ClubDates.label(date, format: "M月d日")
    }

    var body: some View {
        ClubNavigationStack132 {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("换到哪一天？")
                            .font(.system(size: 28, weight: .bold))
                            .foregroundStyle(BojiColor.textPrimary)
                        Text("\(ClubDates.label(sourceDate, format: "M月d日 EEEE"))，共 \((store.state.days[sourceKey]?.exercises ?? []).count) 个动作。可选今天或之后的日期。")
                            .font(.subheadline)
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                    calendarCard
                    if let movePlan {
                        strategyAndPreviewSection(movePlan)
                    }
                    if let error { FlowError(message: error) }
                    if busy { ClubLoadingCard(title: "正在同步其他设备的改动…", detail: "同步完再换日期，原安排先保留。") }
                }
                .padding(.horizontal, ClubUI.pageInset)
                .padding(.top, 8)
                .padding(.bottom, 24)
                .frame(maxWidth: BojiSize.contentWidth)
                .frame(maxWidth: .infinity)
            }
            .background { ClubBackground() }
            .navigationTitle("换到别的日子").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !pushed {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(busy) }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button(busy ? "正在保存…" : confirmButtonTitle) { execute() }
                    .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .large, fillsWidth: true))
                    .disabled(busy || !canConfirm)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
                    .background {
                        LinearGradient(colors: [Color.appBackground.opacity(0), Color.appBackground], startPoint: .top, endPoint: .center)
                            .ignoresSafeArea()
                    }
            }
            .interactiveDismissDisabled(busy)
            .onAppear {
                guard !loaded else { return }
                loaded = true
                displayedMonth = initialTarget ?? sourceDate
                if let initialTarget { targetDate = initialTarget }
            }
        }
    }

    private var confirmButtonTitle: String {
        guard let targetDate, let movePlan else { return "先选一个日期" }
        let target = dayLabel(targetDate)
        if !movePlan.targetHadExercises { return "换到 \(target)" }
        switch strategy {
        case .insertShift: return "挪到\(target)并顺延原安排"
        case .swap: return "与\(target)对调"
        case .replace: return "替换\(target)的安排"
        }
    }

    private var calendarCard: some View {
        let cells = PlanCalendarRules.monthCells(anchor: displayedMonth)
        let todayKey = ClubDates.key(Date())
        return VStack(spacing: 8) {
            HStack {
                Button { displayedMonth = PlanCalendarRules.shiftMonth(displayedMonth, by: -1) } label: { Image(systemName: "chevron.left") }
                    .buttonStyle(BojiCircleButtonStyle(visualDiameter: 34))
                Spacer()
                Text(PlanCalendarRules.monthLabel(displayedMonth)).bojiFont(.cardTitle)
                Spacer()
                Button { displayedMonth = PlanCalendarRules.shiftMonth(displayedMonth, by: 1) } label: { Image(systemName: "chevron.right") }
                    .buttonStyle(BojiCircleButtonStyle(visualDiameter: 34))
            }
            HStack(spacing: 6) {
                ForEach(["一", "二", "三", "四", "五", "六", "日"], id: \.self) { label in
                    Text(label).font(.caption2).foregroundStyle(BojiColor.textTertiary).frame(maxWidth: .infinity)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 6) {
                ForEach(Array(cells.enumerated()), id: \.offset) { _, date in
                    if let date {
                        let key = ClubDates.key(date)
                        let day = store.state.days[key] ?? DayLog()
                        let isProtectedDay = WorkoutEditing.isProtected(day) || day.hasUnconfirmedTraining
                        let enabled = key >= todayKey && key != sourceKey && !isProtectedDay
                        let isSelected = targetDate.map { ClubDates.calendar.isDate($0, inSameDayAs: date) } == true
                        Button {
                            BojiHaptics.selection()
                            targetDate = date
                            strategy = .insertShift
                            cascadeAfterSource = false
                            error = nil
                        } label: {
                            VStack(spacing: 2) {
                                Text("\(ClubDates.calendar.component(.day, from: date))")
                                    .bojiFont(.label, monospacedDigits: true)
                                    .foregroundStyle(isSelected ? BojiColor.pageBackground : (enabled ? BojiColor.textPrimary : BojiColor.textTertiary))
                                if key == sourceKey {
                                    Text("原日期").font(.caption2)
                                } else if key == todayKey {
                                    Text("今天").font(.caption2)
                                } else if !day.exercises.isEmpty {
                                    Text("有安排").font(.caption2)
                                }
                            }
                            .frame(maxWidth: .infinity, minHeight: 42)
                            .background(isSelected ? BojiColor.textPrimary : BojiColor.cardSurface.opacity(0.7), in: RoundedRectangle(cornerRadius: BojiRadius.inner, style: .continuous))
                        }
                        .buttonStyle(.bojiTap)
                        .disabled(!enabled)
                        .opacity(key == sourceKey ? 0.65 : (enabled ? 1 : 0.45))
                    } else {
                        Color.clear.frame(height: 42)
                    }
                }
            }
        }
        .padding(16)
        .bojiDS3Card()
    }

    @ViewBuilder
    private func strategyAndPreviewSection(_ plan: PlanMovePlan) -> some View {
        let target = ClubDates.date(fromKey: plan.targetKey).map(dayLabel) ?? plan.targetKey
        let source = dayLabel(sourceDate)

        if plan.hasHardConflict {
            VStack(alignment: .leading, spacing: 8) {
                Label("目标区间有已开始或未确认的训练，换一天试试。", systemImage: "exclamationmark.triangle")
                    .font(.subheadline)
                    .foregroundStyle(BojiSemantic.warning)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .bojiDS3Card()
        } else {
            if plan.targetHadExercises {
                VStack(alignment: .leading, spacing: 0) {
                    strategyRow(
                        .insertShift,
                        title: "插入\(target)，原安排顺延平移（推荐）",
                        detail: plan.targetKey < plan.sourceKey
                            ? "把\(source)提前到\(target)，中间安排自动后移 1 天，不覆盖不丢课。"
                            : "把\(source)放到\(target)，\(target)及后续安排整体顺延 1 天。"
                    )
                    if strategy == .insertShift && plan.targetKey < plan.sourceKey && plan.hasFutureAfterSource {
                        Divider().padding(.leading, 44)
                        Toggle(isOn: $cascadeAfterSource) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("后面日历也整体顺延 1 天")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(BojiColor.textPrimary)
                                Text("开启后，\(source)之后的未开始计划也会一起往后平移 1 天。")
                                    .font(.caption)
                                    .foregroundStyle(BojiColor.textSecondary)
                            }
                        }
                        .tint(BojiColor.textPrimary)
                        .padding(.leading, 44)
                        .padding(.trailing, 16)
                        .padding(.vertical, 10)
                    }
                    Divider().padding(.leading, 44)
                    strategyRow(
                        .swap,
                        title: "仅与\(target)对调",
                        detail: "\(source)和\(target)互换内容，其他日期不动。"
                    )
                    Divider().padding(.leading, 44)
                    strategyRow(
                        .replace,
                        title: "替换\(target)的安排",
                        detail: "\(target)原来的安排会被移除，\(source)改为休息。"
                    )
                }
                .bojiDS3Card()
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Text("\(source)的训练")
                        Image(systemName: "arrow.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(BojiColor.textTertiary)
                        Text(target)
                    }
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                    Text("\(source)改为休息。练过的记录不受影响。")
                        .font(.system(size: 13))
                        .foregroundStyle(BojiColor.textSecondary)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .bojiDS3Card()
            }

            PlanMoveTimelinePreviewCard(plan: plan, state: store.state)
        }
    }

    private func strategyRow(_ option: PlanMoveStrategy, title: String, detail: String) -> some View {
        let selected = strategy == option
        return Button {
            BojiHaptics.selection()
            strategy = option
            if option != .insertShift { cascadeAfterSource = false }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22))
                    .foregroundStyle(selected ? BojiColor.textPrimary : BojiColor.textTertiary)
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(BojiColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func execute() {
        guard !busy, let plan = movePlan, canConfirm else { return }
        busy = true; error = nil
        let targetText = targetDate.map(dayLabel) ?? plan.targetKey
        let chosenStrategy = strategy
        let hadConflict = plan.targetHadExercises
        Task {
            defer { busy = false }
            guard let owner = store.editingAccountID else { error = "登录状态已变化，请重新打开。"; return }
            let synchronized = await store.syncForPlanAdoption(ownerID: owner)
            guard owner == store.editingAccountID, !Task.isCancelled else { return }
            guard synchronized else { error = store.takeMessage(fallback: "记录尚未同步完成，请稍后重试；原安排已保留。"); return }
            let reason: String = {
                if !hadConflict { return "calendar_move" }
                switch chosenStrategy {
                case .insertShift: return "calendar_insert_shift"
                case .swap: return "calendar_swap"
                case .replace: return "calendar_move"
                }
            }()
            if store.shiftPlannedSchedule(
                moves: plan.moves,
                shiftDays: max(1, abs(plan.dayDelta)),
                replaceTargets: plan.replaceTargets,
                expectedFingerprint: plan.fingerprint,
                reason: reason,
                allowTodaySource: true
            ) {
                BojiHaptics.success()
                let toast: String = {
                    if !hadConflict { return "已换到 \(targetText)" }
                    switch chosenStrategy {
                    case .insertShift: return "已挪到\(targetText)并顺延原安排"
                    case .swap: return "已与\(targetText)对调"
                    case .replace: return "已替换\(targetText)的安排"
                    }
                }()
                BojiToastCenter.shared.show(toast)
                dismiss()
            } else {
                error = store.takeMessage(fallback: "移动未执行，原安排已保留。")
            }
        }
    }
}

// MARK: - 往后推（BUILD214 重做）
//
// 原来：「调整日期 顺延」大标题 + 两段术语说明 + 起始日期 / 范围 N 天 / 顺延 N 天三个系统步进器，
// 每行「一长串被截断的动作名 → 日期 + 将放置这份安排」，用户看不懂要做什么。
// 现在：只问一件事「推几天」；主体是上下两排日历——上排现在、下排推完以后，每格只写练什么；底部一颗按钮。
// 起点默认是选中的那天（从今天发起时今天的训练也一起推，今天变休息）；后面尚未开始的安排全部往后推。

struct ShiftScheduleView: View, Identifiable {
    let id = UUID()
    /// 从哪天开始往后推；nil = 明天。
    var startDate: Date? = nil
    /// 对话提案预填：固定 (from,to) 对；手动模式为 nil。
    var presetMoves: [(String, String)]? = nil
    /// 调整来源：user_shift / coach_schedule_shift。
    var reason: String = "user_shift"
    @EnvironmentObject private var account: AccountService
    @State private var preparedProposal: ClubProposalSync.PreparedSchedule?
    @State private var preparedFingerprint: String?
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.clubPushed132) private var pushed
    @State private var owner: Int?
    @State private var shiftDays = 1
    @State private var replaceTargets = Set<String>()
    @State private var confirming = false
    @State private var busy = false
    @State private var error: String?

    private var needsServerProposal: Bool { reason == "coach_schedule_shift" && !account.isPreviewAccount }
    private var calendar: Calendar { ClubDates.calendar }
    private var origin: Date {
        let fallback = calendar.date(byAdding: .day, value: 1, to: Date()) ?? Date()
        return calendar.startOfDay(for: max(startDate ?? fallback, calendar.startOfDay(for: Date())))
    }
    private var originIsToday: Bool { calendar.isDateInToday(origin) }
    private var todayKey: String { ClubDates.key(Date()) }

    /// 起点之后 60 天内所有尚未开始的安排，整体往后推 N 天。
    private var moves: [(String, String)] {
        if let presetMoves { return presetMoves }
        guard let horizon = calendar.date(byAdding: .day, value: 60, to: origin) else { return [] }
        return ClubShiftRules.movableDates(state: store.state, includeToday: originIsToday)
            .filter { $0 >= origin && $0 <= horizon }
            .compactMap { source in
                calendar.date(byAdding: .day, value: shiftDays, to: source).map { (ClubDates.key(source), ClubDates.key($0)) }
            }
    }

    private var fingerprint: String {
        var involved: [String: DayLog] = [:]
        for (source, target) in moves {
            involved[source] = store.state.days[source] ?? DayLog()
            involved[target] = store.state.days[target] ?? DayLog()
        }
        return ClubShiftRules.fingerprint(involved)
    }

    private var effectiveShiftDays: Int {
        if let presetMoves {
            let diffs = presetMoves.compactMap { pair -> Int? in
                guard let from = ClubDates.date(fromKey: pair.0), let to = ClubDates.date(fromKey: pair.1) else { return nil }
                return abs(ClubDates.calendar.dateComponents([.day], from: from, to: to).day ?? 0)
            }
            return max(1, diffs.max() ?? 1)
        }
        return shiftDays
    }

    private var conflicts: ClubShiftRules.Conflicts { ClubShiftRules.conflicts(moves: moves, state: store.state) }
    private var movesToday: Bool { moves.contains { $0.0 == todayKey } }

    /// 时间线要画的日子：从起点到最后一个落点，最多两周。
    private var timelineDates: [Date] {
        let first = moves.compactMap { ClubDates.date(fromKey: $0.0) }.min() ?? origin
        let last = moves.compactMap { ClubDates.date(fromKey: $0.1) }.max() ?? origin
        let begin = min(origin, first)
        let span = min(13, max(6, calendar.dateComponents([.day], from: begin, to: last).day ?? 6))
        return (0...span).compactMap { calendar.date(byAdding: .day, value: $0, to: begin) }
    }

    /// 推完以后每一天放的是哪一天原来的安排（nil = 空着 / 原样）。
    private var afterMap: [String: String] {
        var map: [String: String] = [:]
        for (source, target) in moves { map[target] = source }
        return map
    }

    var body: some View {
        ClubNavigationStack132 {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(originIsToday ? "今天休息，后面往后推" : "后面的训练往后推")
                            .font(.system(size: 28, weight: .bold))
                            .foregroundStyle(BojiColor.textPrimary)
                        Text(originIsToday ? "今天改为休息日，之后没开始的训练整体往后挪。练过的不动。"
                                           : "从 \(ClubDates.label(origin, format: "M月d日")) 起，没开始的训练整体往后挪。练过的不动。")
                            .font(.system(size: 14))
                            .foregroundStyle(BojiColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if presetMoves == nil {
                        HStack {
                            Text("往后推")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(BojiColor.textPrimary)
                            Spacer()
                            BojiBackfillStepper(value: "\(shiftDays) 天") {
                                shiftDays = max(1, shiftDays - 1); replaceTargets.removeAll()
                            } plus: {
                                shiftDays = min(7, shiftDays + 1); replaceTargets.removeAll()
                            }
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 60)
                        .bojiDS3Card()
                    }

                    timelineCard

                    if !conflicts.soft.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("这几天原来就有安排")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(BojiColor.textPrimary)
                            ForEach(conflicts.soft, id: \.self) { key in
                                Toggle(isOn: Binding(get: { replaceTargets.contains(key) },
                                                     set: { if $0 { replaceTargets.insert(key) } else { replaceTargets.remove(key) } })) {
                                    Text("\(friendly(key)) 换成推过来的训练")
                                        .font(.system(size: 14))
                                }
                            }
                            Text("不想替换就少推几天。")
                                .font(.system(size: 12)).foregroundStyle(BojiColor.textTertiary)
                        }
                        .padding(16)
                        .bojiDS3Card()
                    }

                    if !conflicts.hard.isEmpty {
                        Label("有一天已经开始练或练完了，推不过去。换个天数试试。", systemImage: "exclamationmark.triangle")
                            .font(.system(size: 13))
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if needsServerProposal, error != nil {
                        Button("重新核对") { Task { await prepareServerProposal() } }
                            .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .regular))
                            .disabled(busy)
                    }
                    if busy { ClubLoadingCard(title: "正在核对最新记录…", detail: "先同步其他设备的改动，再往后推。") }
                    if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                }
                .padding(.horizontal, ClubUI.pageInset)
                .padding(.top, 8)
                .padding(.bottom, 24)
                .frame(maxWidth: BojiSize.contentWidth)
                .frame(maxWidth: .infinity)
            }
            .background { ClubBackground() }
            .navigationTitle("往后推")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !pushed {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(busy) }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button(moves.isEmpty ? "后面没有要推的训练" : "往后推 \(effectiveShiftDays) 天") { confirming = true }
                    .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .large, fillsWidth: true))
                    .disabled(moves.isEmpty || !conflicts.hard.isEmpty || busy
                              || !conflicts.soft.allSatisfy { replaceTargets.contains($0) }
                              || (needsServerProposal && preparedProposal == nil))
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
                    .background {
                        LinearGradient(colors: [Color.appBackground.opacity(0), Color.appBackground], startPoint: .top, endPoint: .center)
                            .ignoresSafeArea()
                    }
            }
            .interactiveDismissDisabled(busy)
            .onAppear { owner = store.editingAccountID }
            .task { if needsServerProposal { await prepareServerProposal() } }
            .bojiOnChange(of: store.editingAccountID) { _, current in if current != owner { dismiss() } }
            .alert("后面 \(moves.count) 次训练都往后推 \(effectiveShiftDays) 天？", isPresented: $confirming) {
                Button("往后推") { execute() }
                Button("再看看", role: .cancel) { }
            } message: {
                if movesToday { Text("今天改为休息日。") }
                else if !replaceTargets.isEmpty { Text("\(replaceTargets.count) 天原来的安排会被换掉。") }
            }
        }
    }

    // MARK: 时间线

    private var timelineCard: some View {
        let dates = timelineDates
        let after = afterMap
        let sources = Set(moves.map(\.0))
        let soft = Set(conflicts.soft)
        let extra = max(0, moves.count - dates.filter { sources.contains(ClubDates.key($0)) }.count)
        return VStack(alignment: .leading, spacing: 12) {
            ScrollView(.horizontal, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 8) {
                    timelineRow(title: "现在", dates: dates, soft: []) { key in
                        (label: focus(of: key), moved: sources.contains(key))
                    }
                    timelineRow(title: "推完以后", dates: dates, soft: soft) { key in
                        if let source = after[key] { return (label: focus(of: source), moved: true) }
                        if sources.contains(key) { return (label: "", moved: true) }
                        return (label: focus(of: key), moved: false)
                    }
                }
                .padding(.vertical, 2)
            }
            .bojiUnclip()
            if let first = moves.first, let date = ClubDates.date(fromKey: first.0) {
                Text(summaryLine(firstSource: date))
                    .font(.system(size: 13))
                    .foregroundStyle(BojiColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("从这天起后面没有还没开始的训练。")
                    .font(.system(size: 13))
                    .foregroundStyle(BojiColor.textSecondary)
            }
            if extra > 0 {
                Text("再往后还有 \(extra) 次训练，也会一起往后推 \(effectiveShiftDays) 天。")
                    .font(.system(size: 12))
                    .foregroundStyle(BojiColor.textTertiary)
            }
        }
        .padding(16)
        .bojiDS3Card()
    }

    private func summaryLine(firstSource: Date) -> String {
        let label = calendar.isDateInToday(firstSource) ? "今天" : ClubDates.label(firstSource, format: "M月d日")
        let target = calendar.date(byAdding: .day, value: effectiveShiftDays, to: firstSource).map { ClubDates.label($0, format: "M月d日") } ?? ""
        return "\(label)的训练挪到 \(target)，\(label)空出来休息。"
    }

    private func timelineRow(title: String, dates: [Date], soft softKeys: Set<String>, cell: @escaping (String) -> (label: String, moved: Bool)) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(BojiColor.textTertiary)
                .frame(width: 48, alignment: .leading)
                .padding(.top, 18)
            ForEach(dates, id: \.self) { date in
                let key = ClubDates.key(date)
                let value = cell(key)
                let soft = softKeys.contains(key)
                VStack(spacing: 4) {
                    Text(calendar.isDateInToday(date) ? "今" : ClubDates.label(date, format: "EEEEE"))
                        .font(.system(size: 11))
                        .foregroundStyle(BojiColor.textTertiary)
                    Text("\(calendar.component(.day, from: date))")
                        .font(.system(size: 15, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(BojiColor.textPrimary)
                    Text(value.label.isEmpty ? "休" : value.label)
                        .font(.system(size: 11, weight: value.label.isEmpty ? .regular : .semibold))
                        .foregroundStyle(value.label.isEmpty ? BojiColor.textTertiary : BojiColor.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .frame(width: 44, height: 70)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(value.moved ? BojiColor.textPrimary.opacity(0.08) : Color.clear)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(soft ? Color.orange.opacity(0.8) : Color.clear, lineWidth: 1.5)
                )
            }
        }
    }

    /// 一天练什么：前两个部位（有氧 / 跑步单独写），没有安排时为空。
    private func focus(of key: String) -> String {
        let exercises = store.state.days[key]?.exercises ?? []
        guard !exercises.isEmpty else { return "" }
        if exercises.allSatisfy(\.isRunningExercise) { return "跑步" }
        if exercises.allSatisfy(\.isCardioExercise) { return "有氧" }
        var seen: [String] = []
        for exercise in exercises where !exercise.isCardioExercise {
            let muscle = exercise.muscle.trimmingCharacters(in: .whitespacesAndNewlines)
            let short = String(muscle.prefix(2))
            if !short.isEmpty, !seen.contains(short) { seen.append(short) }
        }
        return seen.prefix(2).joined(separator: "、").isEmpty ? "训练" : seen.prefix(2).joined(separator: "、")
    }

    private func friendly(_ key: String) -> String {
        ClubDates.date(fromKey: key).map { ClubDates.label($0, format: "M月d日") } ?? key
    }

    private func prepareServerProposal() async {
        guard !busy, let owner = store.editingAccountID else { return }
        busy = true; error = nil; preparedProposal = nil
        defer { busy = false }
        let fp = fingerprint
        guard await store.syncForPlanAdoption(ownerID: owner), owner == store.editingAccountID, !Task.isCancelled else {
            error = "记录尚未同步，请联网后重新核对。"; return
        }
        guard fingerprint == fp else { error = "安排已有变化，请重新核对。"; return }
        var baseline: [String: DayLog] = [:]
        for (from, to) in moves {
            baseline[from] = store.state.days[from] ?? DayLog()
            baseline[to] = store.state.days[to] ?? DayLog()
        }
        do {
            let proposal = try await ClubProposalSync.prepareScheduleMoves(
                moves.map { ClubScheduleMove(from: $0.0, to: $0.1) }, baseline: baseline,
                operationID: UUID().uuidString.lowercased(), account: account)
            guard owner == store.editingAccountID, !Task.isCancelled else { return }
            preparedProposal = proposal; preparedFingerprint = fp
        } catch { self.error = AppErrorText.message(error) }
    }

    private func execute() {
        guard !busy, let owner, owner == store.editingAccountID else { return }
        busy = true; error = nil
        let snapshot = moves
        let span = effectiveShiftDays
        let replace = replaceTargets
        let fp = fingerprint
        let includesToday = movesToday
        Task {
            defer { busy = false }
            if needsServerProposal {
                guard let preparedProposal, preparedFingerprint == fp else {
                    error = "提案尚未核对或安排已有变化，请重新核对。"; return
                }
                let outcome = await ClubProposalSync.confirmScheduleMoves(preparedProposal, account: account)
                guard owner == store.editingAccountID else { return }
                switch outcome {
                case .confirmed:
                    await store.syncNow()
                    guard owner == store.editingAccountID else { return }
                    dismiss()
                case .conflict(let message): error = message
                case .fallback: error = "云端尚未确认，原安排保留。"
                }
                return
            }
            let synchronized = await store.syncForPlanAdoption(ownerID: owner)
            guard owner == store.editingAccountID, !Task.isCancelled else { return }
            guard synchronized else { error = store.takeMessage(fallback: "记录尚未同步完成，请稍后再试；原安排已保留。"); return }
            guard fingerprint == fp else { error = "安排刚刚有变化，请重新看一下。"; return }
            if store.shiftPlannedSchedule(moves: snapshot, shiftDays: span, replaceTargets: replace, expectedFingerprint: fp,
                                          reason: reason, allowTodaySource: includesToday) {
                BojiHaptics.success()
                BojiToastCenter.shared.show(includesToday ? "今天改为休息，后面往后推了 \(span) 天" : "已往后推 \(span) 天")
                dismiss()
            } else {
                error = store.takeMessage(fallback: "没能往后推，安排已保留。")
            }
        }
    }
}

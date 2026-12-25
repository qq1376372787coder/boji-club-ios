import SwiftUI
import UIKit

// 计划页组件（任务书 4.3）：淡蓝灰日程卡＋计划封面卡。
// 日期语义必须分开表达：已完成、当天有安排、未来安排、休息日、无计划。

// MARK: - 日程卡

enum PlanDayState: Equatable {
    case completed          // 已完成
    case todayPending       // 今天有待练
    case futurePlanned      // 未来安排
    case pastMissed         // 过去有安排、未见完成记录
    case restDay            // 计划休息日
    case moved(destination: String)
    /// BUILD196-fix 问题6(a)：只有临时/已记录训练，不属于任何计划。不等于 none（有记录），也不等于 pastMissed（没有「错过」语意）。
    case loggedOnly
    case none               // 无计划
}

/// 计划日历的纯规则：今天居中的 7 天窗口、周一开头的月网格、周/月切换。
enum PlanCalendarRules {
    static func window(centeredOn date: Date) -> [Date] {
        CalendarWindow.dates(centeredOn: date)
    }
    static func monthAnchor(_ date: Date) -> Date {
        let calendar = ClubDates.calendar
        return calendar.date(from: calendar.dateComponents([.year, .month], from: date)) ?? date
    }
    static func shiftWeeks(_ date: Date, by weeks: Int) -> Date {
        ClubDates.calendar.date(byAdding: .day, value: weeks * 7, to: date) ?? date
    }
    static func shiftMonth(_ date: Date, by months: Int) -> Date {
        ClubDates.calendar.date(byAdding: .month, value: months, to: monthAnchor(date)) ?? date
    }
    static func contains(_ window: [Date], _ date: Date) -> Bool {
        window.contains { ClubDates.calendar.isDate($0, inSameDayAs: date) }
    }
    /// 周一开头、补齐前后空位的月网格；nil 表示空位。
    static func monthCells(anchor: Date) -> [Date?] {
        let calendar = ClubDates.calendar
        let start = monthAnchor(anchor)
        guard let range = calendar.range(of: .day, in: .month, for: start) else { return [] }
        let weekday = calendar.component(.weekday, from: start)
        let leading = (weekday - calendar.firstWeekday + 7) % 7
        var cells: [Date?] = Array(repeating: nil, count: leading)
        for day in range {
            cells.append(calendar.date(byAdding: .day, value: day - 1, to: start))
        }
        while cells.count % 7 != 0 { cells.append(nil) }
        return cells
    }
    static func monthLabel(_ anchor: Date) -> String {
        ClubDates.label(anchor, format: "yyyy年M月")
    }
}

/// F10：周条/日期摘要共用同一套日期状态，语义不再各说各话。
enum PlanDayStatus {
    static func resolve(date: Date, state: SavedState) -> PlanDayState {
        let key = ClubDates.key(date)
        let log = state.days[key]
        let isFuture = ClubDates.isFuture(date)
        let isToday = ClubDates.calendar.isDateInToday(date)
        if let log {
            if let destination = log.plannedMoveDestination {
                return .moved(destination: destination)
            }
            // A day can have several sessions. One confirmed session must not be
            // hidden because another same-day session is still unconfirmed.
            // BUILD196-fix 问题6(a)：只用「来自计划」的动作判断未来安排/今天待练/已错过，
            // 临时训练、训练包预览不再被当成计划（见 plan_page.md A.2/A.4）。
            let planned = PlanMembership.plannedExercises(log, dateKey: key)
            if isToday && (log.hasUnconfirmedTraining || (log.trainingLog.workoutSavedAt == nil && !log.trainingLog.exercises.isEmpty)) {
                // v11 #12/#19：无论是否有正式日历计划，今天只要当前活跃场次有未保存的待练/进行中/待确认训练，
                // 日历与摘要卡统一归入 .todayPending（显示「开始训练/继续训练/确认本次训练」），避免新加动作被误判为已完成。
                return .todayPending
            }
            if !planned.isEmpty {
                if log.hasConfirmedTraining || planned.contains(where: { $0.sets.contains(where: \.validCompletion) }) { return .completed }
                if isFuture { return .futurePlanned }
                return isToday ? .todayPending : .pastMissed
            }
            if !log.exercises.isEmpty {
                let hasCompleted = log.hasConfirmedTraining || log.exercises.contains(where: { $0.sets.contains(where: \.validCompletion) })
                if hasCompleted {
                    // 只有真正已练过/已确认保存的自由训练才计入 .loggedOnly。
                    return .loggedOnly
                }
                // 刚从动作库加入、0 组完成的自由动作：按待练展示，不误判成已完成记录。
                if isFuture { return .futurePlanned }
                if isToday { return .todayPending }
                return .loggedOnly
            }
            if let cycle = log.planCycle, cycle.dates.contains(key), !cycle.plannedDates.contains(key) {
                if let sourceID = cycle.sourceJobID, PlanManagementRules.isCancelled(sourceID, days: state.days) {
                    return .none
                }
                if PlanManagementRules.isCancelled("legacy-plan-" + cycle.start, days: state.days) {
                    return .none
                }
                return .restDay
            }
        }
        // v28：兜底识别进行中计划范围内的休息日（兼容旧版 reconcile 误清空 planCycle 或广场计划未打标的历史数据）。
        for dayLog in state.days.values {
            for version in dayLog.planVersions ?? [] {
                guard version.scopeDates.contains(key),
                      !PlanManagementRules.isCancelled(version.id, days: state.days),
                      !state.days.values.contains(where: { ($0.planActions ?? []).contains { $0.planID == version.id && ($0.kind == "archived" || $0.kind == "deleted") } }) else { continue }
                let hasPlanTraining = state.days[key].map { !PlanMembership.plannedExercises($0, dateKey: key).isEmpty } ?? false
                if !hasPlanTraining {
                    return .restDay
                }
            }
        }
        return .none
    }
}

struct PlanWeekCard: View {
    @Binding var selectedDate: Date
    @EnvironmentObject private var store: AppStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.bojiTheme) private var theme
    @State private var localShowingMonth: Bool = {
        #if DEBUG
        return ProcessInfo.processInfo.environment["BOJI_PREVIEW_PLAN_EXPANDED"] == "1"
        #else
        return false
        #endif
    }()
    var monthExpanded: Binding<Bool>? = nil
    private var showingMonth: Bool {
        get { monthExpanded?.wrappedValue ?? localShowingMonth }
        nonmutating set {
            if let monthExpanded { monthExpanded.wrappedValue = newValue }
            else { localShowingMonth = newValue }
        }
    }
    @State private var centerDate = Date()
    @State private var displayedMonth = Date()
    @State private var loaded = false
    /// 翻页方向：决定 push 转场从哪一侧进入。
    @State private var pageForward = true
    @Namespace private var selectionPillNS
    var cycleTitle: String? = nil
    var cycleDetail: String? = nil
    var openPlan: (() -> Void)? = nil
    var embedded: Bool = false

    private var window: [Date] { PlanCalendarRules.window(centeredOn: centerDate) }
    private var animation: Animation? { reduceMotion ? .easeOut(duration: 0.12) : BojiMotion.cardExpand(reduceMotion: false) }

    var body: some View {
        VStack(alignment: .leading, spacing: BojiSpace.tight) {
            VStack(alignment: .leading, spacing: 4) {
                header
                if let subtitle = headerSubtitle {
                    Text(subtitle)
                        .bojiFont(.label).foregroundStyle(BojiColor.textSecondary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
                        .minimumScaleFactor(0.82)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Group {
                if showingMonth { monthGrid } else { weekStrip }
            }
            // BUILD168 P1-2：去掉 subtleSurface 灰底大块，格子直接落在卡片上；翻页内容裁在卡片内。
            .padding(.vertical, 4)
            .clipped()
            .transition(.opacity)

            calendarSummaryFooter

            if shouldOfferReturnToday {
                Button {
                    pageForward = selectedDate < Date()
                    withAnimation(reduceMotion ? .easeOut(duration: 0.12) : .smooth(duration: 0.32)) {
                        selectedDate = Date()
                        centerDate = Date()
                        displayedMonth = Date()
                    }
                } label: {
                    Label("回到今天", systemImage: "arrow.uturn.backward")
                        .font(.caption2.weight(.medium))
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(embedded ? 0 : BojiSpace.cardInset)
        .modifier(OptionalPlanCardChrome(embedded: embedded))
        .onAppear {
            guard !loaded else { return }
            loaded = true
            centerDate = selectedDate
            displayedMonth = selectedDate
        }
        .bojiOnChange(of: selectedDate) { _, date in
            if showingMonth {
                if !ClubDates.calendar.isDate(displayedMonth, equalTo: date, toGranularity: .month) { displayedMonth = date }
            } else if !PlanCalendarRules.contains(window, date) {
                centerDate = date
            }
        }
    }

    private var header: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    headerTitle
                    HStack(spacing: BojiSpace.tightRow) {
                        if let openPlan {
                            Button("查看计划", action: openPlan)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(BojiColor.textPrimary)
                                .lineLimit(1).fixedSize()
                        }
                        Spacer(minLength: 4)
                        headerButtons
                    }
                }
            } else {
                HStack(spacing: BojiSpace.tightRow) {
                    headerTitle
                    Spacer(minLength: 4)
                    if let openPlan {
                        Button("查看计划", action: openPlan)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(BojiColor.textPrimary)
                    }
                    headerButtons
                }
            }
        }
    }

    private var headerSubtitle: String? {
        if let cycleDetail, !cycleDetail.isEmpty { return cycleDetail }
        // 无自定义标题时，大标题本身已直接显示「2026年12月」，不再重复渲染第二行相同月份。
        if cycleTitle == nil { return nil }
        return PlanCalendarRules.monthLabel(showingMonth ? displayedMonth : centerDate)
    }

    private var headerTitle: some View {
        Text(cycleTitle ?? PlanCalendarRules.monthLabel(showingMonth ? displayedMonth : centerDate))
            .bojiFont(.cardTitle).foregroundStyle(BojiColor.textPrimary)
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var shouldOfferReturnToday: Bool {
        let today = Date()
        if !ClubDates.calendar.isDateInToday(selectedDate) { return true }
        if showingMonth {
            return !ClubDates.calendar.isDate(displayedMonth, equalTo: today, toGranularity: .month)
        }
        return !PlanCalendarRules.contains(window, today)
    }

    private var headerButtons: some View {
        HStack(spacing: BojiSpace.tightRow) {
            circleButton("chevron.left") { page(by: -1) }
            circleButton("chevron.right") { page(by: 1) }
            circleButton(showingMonth ? "chevron.up" : "calendar") {
                // 周 ↔ 月切换只做容器淡入淡出，不再让整张卡片做弹簧形变。
                withAnimation(.snappy(duration: 0.26)) {
                    showingMonth.toggle()
                    if showingMonth { displayedMonth = selectedDate }
                }
            }
        }
    }

    // MARK: BUILD168 P1-2：日历重做
    // 原来：容器是 subtleSurface 大灰块、选中是 inkPrimary（浅色下近黑）实心块、今天是灰块 + 描边；
    // 翻页时 withAnimation 同时包 selectedDate / centerDate / displayedMonth，整张卡片一起做弹簧；
    // 月格 id 用序号，翻月时第 n 格被当成同一个视图去插值，数字形变闪烁；每格各自去算状态和取日志。
    // 现在：iOS 日历式圆形选中（强调色实心 + 白字），今天只把数字标成强调色；
    // 翻页 = 整页 push 转场（按方向），左右滑动即可翻页；只有选中圆点用 matchedGeometryEffect 移动；
    // 每页的格子模型一次性算好。

    /// 一格需要的全部数据，按页预先算好；视图只读不算。
    fileprivate struct DayCellModel: Equatable {
        let date: Date
        let day: Int
        let weekday: String
        let state: PlanDayState
        let tag: String
        let isToday: Bool
    }

    private var pageEdge: Edge { pageForward ? .trailing : .leading }
    private var accent: Color { BojiColor.actionBlue }

    private func page(by delta: Int) {
        BojiHaptics.tick()
        pageForward = delta > 0
        withAnimation(reduceMotion ? .easeOut(duration: 0.12) : .smooth(duration: 0.32)) {
            if showingMonth { displayedMonth = PlanCalendarRules.shiftMonth(displayedMonth, by: delta) }
            else { centerDate = PlanCalendarRules.shiftWeeks(centerDate, by: delta) }
        }
    }

    /// 横向轻扫翻页；纵向滚动不受影响（只认水平位移明显大于垂直位移的手势）。
    private var pagingSwipe: some Gesture {
        DragGesture(minimumDistance: 18)
            .onEnded { value in
                let dx = value.translation.width, dy = value.translation.height
                guard abs(dx) > 44, abs(dx) > abs(dy) * 1.4 else { return }
                page(by: dx < 0 ? 1 : -1)
            }
    }

    private func cellModels(_ dates: [Date]) -> [Date: DayCellModel] {
        var result: [Date: DayCellModel] = [:]
        result.reserveCapacity(dates.count)
        for date in dates {
            let state = state(for: date)
            result[date] = DayCellModel(
                date: date,
                day: ClubDates.calendar.component(.day, from: date),
                weekday: weekdayLabel(date),
                state: state,
                tag: primaryFocusLabel(for: date, state: state),
                isToday: ClubDates.calendar.isDateInToday(date))
        }
        return result
    }

    private var weekStrip: some View {
        let dates = window
        let models = cellModels(dates)
        return Group {
            if dynamicTypeSize.isAccessibilitySize {
                // AUD-019：辅助字号改为可横向滚动的日期条，日期与状态不再硬挤 7 列。
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(dates, id: \.self) { date in
                            if let model = models[date] { dayCell(model).frame(minWidth: 62) }
                        }
                    }
                }
            } else {
                HStack(spacing: 2) {
                    ForEach(dates, id: \.self) { date in
                        if let model = models[date] { dayCell(model) }
                    }
                }
                .id("week-" + ClubDates.key(dates.first ?? centerDate))
                .transition(.push(from: pageEdge))
                .contentShape(Rectangle())
                .simultaneousGesture(pagingSwipe)
            }
        }
    }

    private var monthGrid: some View {
        let cells = PlanCalendarRules.monthCells(anchor: displayedMonth)
        let models = cellModels(cells.compactMap { $0 })
        return Group {
            if dynamicTypeSize.isAccessibilitySize {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 8) {
                        ForEach(cells.compactMap { $0 }, id: \.self) { date in
                            if let model = models[date] {
                                VStack(spacing: 4) {
                                    Text(model.weekday)
                                        .font(.caption2).foregroundStyle(BojiColor.textTertiary)
                                    dayCell(model).frame(minWidth: 62)
                                }
                            }
                        }
                    }
                }
            } else {
                VStack(spacing: 6) {
                    HStack(spacing: 2) {
                        ForEach(["一", "二", "三", "四", "五", "六", "日"], id: \.self) { label in
                            Text(label).font(.caption2.weight(.medium)).foregroundStyle(BojiColor.textTertiary)
                                .frame(maxWidth: .infinity)
                        }
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 4) {
                        ForEach(Array(cells.enumerated()), id: \.offset) { index, date in
                            if let date, let model = models[date] {
                                dayCell(model).id(ClubDates.key(date))
                            } else {
                                Color.clear.frame(height: 48).id("pad-\(index)")
                            }
                        }
                    }
                    .id("month-" + ClubDates.key(PlanCalendarRules.monthAnchor(displayedMonth)))
                    .transition(.push(from: pageEdge))
                }
                .contentShape(Rectangle())
                .simultaneousGesture(pagingSwipe)
            }
        }
    }

    private func weekdayLabel(_ date: Date) -> String {
        let weekday = ClubDates.calendar.component(.weekday, from: date)
        let labels = ["日", "一", "二", "三", "四", "五", "六"]
        return labels[max(0, min(6, weekday - 1))]
    }

    private func dayCell(_ model: DayCellModel) -> some View {
        let date = model.date
        let state = model.state
        let isToday = model.isToday
        let isSelected = ClubDates.calendar.isDate(date, inSameDayAs: selectedDate)
        let dotColor = statusDotColor(for: state)
        let circle: CGFloat = showingMonth ? 32 : 36

        return Button {
            guard !isSelected else { return }
            BojiHaptics.selection()
            // 只让选中圆点移动。点的日期本来就在当前页里，不再把窗口重新居中（原来每点一下整条都会跳）。
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.24, extraBounce: 0.04)) {
                selectedDate = date
            }
        } label: {
            VStack(spacing: 3) {
                if !showingMonth {
                    Text(model.weekday)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(isToday ? accent : BojiColor.textTertiary)
                }

                ZStack {
                    if isSelected {
                        selectionDisc(diameter: circle)
                    }
                    Text("\(model.day)")
                        .font(.system(size: showingMonth ? 15 : 17, weight: isSelected || isToday ? .semibold : .regular, design: .rounded).monospacedDigit())
                        .foregroundStyle(isSelected ? Color.white : (isToday ? accent : BojiColor.textPrimary))
                        .contentTransition(.identity)
                }
                .frame(width: circle, height: circle)
                .frame(maxWidth: .infinity)

                // 状态点在数字下方，选中时也保持语义色，不再反白。
                Circle()
                    .fill(dotColor)
                    .frame(width: 5, height: 5)
                    .opacity(dotColor == .clear ? 0 : 1)

                if !showingMonth {
                    Text(model.tag)
                        .font(.system(size: 11, weight: state == .completed ? .semibold : .regular))
                        .foregroundStyle(state == .completed ? BojiColor.emerald : BojiColor.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                        .frame(height: 12)
                }
            }
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(BojiRowPressStylePublic())
        .accessibilityLabel(accessibilityLabel(state, date: date))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private func selectionDisc(diameter: CGFloat) -> some View {
        if #available(iOS 26.0, *) {
            Circle()
                .fill(accent)
                .glassEffect(.regular.tint(accent).interactive(), in: Circle())
                .matchedGeometryEffect(id: "selectedDayPill", in: selectionPillNS)
                .frame(width: diameter, height: diameter)
        } else {
            Circle()
                .fill(accent)
                .shadow(color: accent.opacity(0.28), radius: 6, y: 3)
                .matchedGeometryEffect(id: "selectedDayPill", in: selectionPillNS)
                .frame(width: diameter, height: diameter)
        }
    }

    private func statusDotColor(for state: PlanDayState) -> Color {
        switch state {
        case .completed: return BojiColor.emerald
        case .todayPending, .futurePlanned: return BojiColor.actionBlue
        case .pastMissed: return Color.orange.opacity(0.75)
        case .restDay: return BojiColor.textTertiary.opacity(0.68)
        case .moved: return BojiColor.textSecondary
        // BUILD196-fix 问题6(a)：只是临时训练，用与「计划」不同的淡色，不用绿色/橙色这类计划语义色。
        case .loggedOnly: return BojiColor.textTertiary
        case .none: return .clear
        }
    }

    /// 从当天动作自动提炼 2–3 字主练部位/活动微标（胸/背/肩/腿/手臂/核心/跑步/有氧/休息）
    private func primaryFocusLabel(for date: Date, state: PlanDayState) -> String {
        let log = store.log(for: date)
        // #16：标签只由「这一天的全部动作」决定，不再用 trainingLog（只含当前选中的那一场）。
        // 一天多场 / 新增训练时，活动场次一变，旧逻辑就会把 23 号的「胸·臂」算成「胸·核心」。
        let exercises = log.exercises
        if !exercises.isEmpty {
            if exercises.allSatisfy({ $0.isRunningExercise }) { return "跑步" }
            if exercises.allSatisfy({ $0.isCardioExercise }) { return "有氧" }
            // #16：Dictionary 遍历顺序不固定，组数打平时（如臂 3 组、核心 3 组）每次重绘取到的第二名都可能不同，
            // 点一下别的日期触发重绘，标签就「变了」。改成按组数降序、组数相同按动作出现先后，结果稳定。
            var counts: [String: Int] = [:]
            var firstSeen: [String: Int] = [:]
            for (order, ex) in exercises.enumerated() where !ex.isCardioExercise {
                let short = shortMuscleName(ex.muscle, name: ex.displayName)
                guard !short.isEmpty else { continue }
                // 已完成的日子按实际完成组数统计，未完成按计划组数。
                let done = ex.sets.filter(\.validCompletion).count
                counts[short, default: 0] += state == .completed ? done : max(1, ex.sets.count)
                if firstSeen[short] == nil { firstSeen[short] = order }
            }
            let top = counts.filter { $0.value > 0 }
                .sorted { a, b in a.value != b.value ? a.value > b.value : (firstSeen[a.key] ?? 0) < (firstSeen[b.key] ?? 0) }
                .map(\.key)
            if top.count >= 2 {
                return "\(top[0])、\(top[1])"
            } else if let first = top.first {
                return first
            }
            return state == .completed ? "已练" : "训练"
        }
        switch state {
        case .completed: return "已练"
        case .todayPending: return "待练"
        case .futurePlanned: return "安排"
        case .pastMissed: return "未记"
        case .restDay: return "休息"
        case .moved: return "已移"
        // BUILD196-fix 问题6(a)：这里实际进不到（有动作时上面已用 top 部位文字返回），仅为穷举兼容。
        case .loggedOnly: return "已练"
        case .none: return ClubDates.calendar.isDateInToday(date) ? "今天" : " "
        }
    }

    private func shortMuscleName(_ rawMuscle: String, name: String) -> String {
        // #16：优先按动作自带的部位字段判断，部位为空时才看动作名；原来把部位和名字拼在一起匹配，
        // 「坐姿推胸 · 三头」之类会因为名字里的字被误判。
        let muscle = rawMuscle.trimmingCharacters(in: .whitespacesAndNewlines)
        let s = (muscle.isEmpty || muscle == "综合" ? name : muscle).lowercased()
        if s.contains("胸") || s.contains("chest") { return "胸" }
        if s.contains("背") || s.contains("back") || s.contains("引体") || s.contains("划船") { return "背" }
        if s.contains("肩") || s.contains("三角") || s.contains("shoulder") { return "肩" }
        if s.contains("腿") || s.contains("臀") || s.contains("深蹲") || s.contains("硬拉") || s.contains("leg") { return "腿" }
        if s.contains("二头") || s.contains("三头") || s.contains("手臂") || s.contains("臂") || s.contains("arm") { return "臂" }
        if s.contains("腹") || s.contains("核心") || s.contains("core") || s.contains("abs") { return "核心" }
        if s.contains("跑") || s.contains("run") { return "跑步" }
        if s.contains("有氧") || s.contains("单车") || s.contains("跳绳") || s.contains("cardio") { return "有氧" }
        let trimmed = rawMuscle.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "" : String(trimmed.prefix(2))
    }

    private var calendarSummaryFooter: some View {
        let scopeDates: [Date] = showingMonth
            ? PlanCalendarRules.monthCells(anchor: displayedMonth).compactMap { $0 }
            : window
        let completedCount = scopeDates.filter { state(for: $0) == .completed }.count
        let plannedCount = scopeDates.filter {
            let s = state(for: $0)
            return s == .completed || s == .todayPending || s == .futurePlanned
        }.count
        let scopeName = showingMonth ? "本月" : "本周"
        let selectedLabel = primaryFocusLabel(for: selectedDate, state: state(for: selectedDate)).trimmingCharacters(in: .whitespaces)

        return HStack(spacing: 12) {
            HStack(spacing: 5) {
                Circle().fill(BojiColor.emerald).frame(width: 6, height: 6)
                Text("\(scopeName)已练 \(completedCount) 天")
                    .foregroundStyle(BojiColor.textPrimary)
            }
            if plannedCount > 0 {
                Text(" ").foregroundStyle(BojiColor.textTertiary)
                HStack(spacing: 5) {
                    Circle().fill(BojiColor.actionBlue).frame(width: 6, height: 6)
                    Text("安排 \(plannedCount) 天")
                        .foregroundStyle(BojiColor.textSecondary)
                }
            }
            Spacer()
            if openPlan == nil {
                Text(selectedLabel.isEmpty ? "无安排" : "所选：\(selectedLabel)")
                    .foregroundStyle(BojiColor.textSecondary)
            }
        }
        .font(.caption2.weight(.medium).monospacedDigit())
        .padding(.horizontal, 4)
        .padding(.top, 2)
    }

    private func accessibilityLabel(_ state: PlanDayState, date: Date) -> String {
        let day = ClubDates.label(date, format: "M月d日")
        switch state {
        case .completed: return "\(day)，训练已完成"
        case .todayPending: return "\(day)，今天有待练安排"
        case .futurePlanned: return "\(day)，已有训练安排"
        case .pastMissed: return "\(day)，有安排但没有完成记录"
        case .restDay: return "\(day)，计划休息日"
        case .moved(let destination): return "\(day)，安排已移至 \(destination)"
        // BUILD196-fix 问题6(a)：语意上不是计划，不说「安排」，也不说「错过」。
        case .loggedOnly: return "\(day)，有自由训练记录，不属于计划"
        case .none: return "\(day)，没有安排"
        }
    }

    func state(for date: Date) -> PlanDayState {
        PlanDayStatus.resolve(date: date, state: store.state)
    }

    private func circleButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
        }
        .buttonStyle(BojiCircleButtonStyle(visualDiameter: 36))
        .accessibilityLabel(symbol == "chevron.left" ? "上一页" : symbol == "chevron.right" ? "下一页" : showingMonth ? "收起月历" : "展开月历")
        .accessibilityIdentifier(symbol == "chevron.left" ? "plan-calendar-prev" : symbol == "chevron.right" ? "plan-calendar-next" : "plan-calendar-toggle")
    }
}

// MARK: - 所选日期摘要

private struct ShiftRestRoute: Identifiable {
    let id = UUID()
    let moves: [(String, String)]
}

struct PlanDaySummaryCard: View {
    let date: Date
    let openWorkout: () -> Void
    var onMove: () -> Void = {}
    var onRest: () -> Void = {}
    var onAdvance: () -> Void = {}
    var openPlan: () -> Void = {}
    var selectDate: (Date) -> Void = { _ in }
    var onOpenSummary: (() -> Void)? = nil
    var onAddExtraWorkout: (() -> Void)? = nil
    /// BUILD196 #11：训练包列表由外层（训练页）push 出来；没有外层时退回原来的 sheet。
    var onOpenPacks: (() -> Void)? = nil
    var embedded: Bool = false
    @EnvironmentObject private var store: AppStore
    @Environment(\.bojiTheme) private var theme
    @State private var showPacks = false
    /// BUILD187 #2：选中的训练包先进训前准备预览，开练时才写入。
    @State private var queuedPrepPack: ManualPlanTemplate?
    @State private var closePacksAfterPrep195 = false
    @State private var prepPack: ManualPlanTemplate?
    @State private var openWorkoutAfterPrep = false
    @State private var showSavePack = false
    @State private var packName = ""
    @State private var packTag = "胸"
    @State private var confirmModify = false
    @State private var confirmDelete = false
    /// BUILD188 #2：删除成功后卡片顶部 2 秒的一行说明。只是文字，不能点（原来的「撤销」胶囊整颗可点，容易误触）。
    /// #19：日历下的动作清单可展开全部。
    @State private var showAllExercises = false
    /// BUILD169：「今天休息，后面顺延」的顺延预填。
    @State private var shiftRestRoute: ShiftRestRoute?
    /// BUILD169：「只做一部分」选动作。
    @State private var showPartial = false
    @State private var startAfterPartial = false
    @EnvironmentObject private var notifications: AppNotificationService
    @EnvironmentObject private var watchSync: BojiWatchSyncService

    private var day: DayLog { store.log(for: date) }
    private var state: PlanDayState { PlanDayStatus.resolve(date: date, state: store.state) }
    private var canEditRest: Bool {
        // BUILD196-fix 问题6(a)：「设为休息日」是跳过计划安排，原来只要这天有任何动作（包括临时训练）就能改，
        // 现在只对「来自计划」的安排开放。
        !PlanMembership.plannedExercises(day, dateKey: ClubDates.key(date)).isEmpty && ClubDates.key(date) >= ClubDates.key(Date())
            && !PlanAdoptionRules.isProtected(day) && !day.hasUnconfirmedTraining
    }

    private var hasOngoingOrUnconfirmedWorkout: Bool {
        if day.hasUnconfirmedTraining { return true }
        let training = day.trainingLog
        return training.workoutStartedAt != nil && training.workoutSavedAt == nil && !training.exercises.isEmpty
    }

    private var hasEndedUnconfirmedWorkout: Bool {
        day.hasUnconfirmedTraining && day.trainingLog.workoutEndedAt != nil && day.trainingLog.workoutSavedAt == nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: BojiSpace.general) {
            Text(ClubDates.label(date, format: "M月d日 EEEE") + (ClubDates.calendar.isDateInToday(date) ? "  今天" : ""))
                .bojiFont(.label)
                .foregroundStyle(BojiColor.textSecondary)

            switch state {
            case .moved(let destination):
                Text("安排已移至 " + (ClubDates.date(fromKey: destination).map { ClubDates.label($0, format: "M月d日") } ?? destination))
                    .bojiFont(.body).foregroundStyle(BojiColor.textPrimary)
                if let target = ClubDates.date(fromKey: destination) {
                    Button("查看去向") { selectDate(target) }.buttonStyle(BojiButtonStyle(kind: .secondary))
                }
            case .restDay:
                HStack(spacing: 10) {
                    if theme.kind != .minimalLab {
                        BojiMascotMiniView(kind: theme.kind, size: 32)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("计划休息日").bojiFont(.body)
                        Text("Rest & Recover")
                            .font(BojiEditorialFont.englishScript(size: 18))
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                }
                if hasOngoingOrUnconfirmedWorkout {
                    actionButtons(primary: (hasEndedUnconfirmedWorkout ? "确认本次训练" : "继续训练", openWorkout), secondary: nil)
                } else {
                    actionButtons(primary: ("提前练其他安排", onAdvance), secondary: ("+ 新增训练", openWorkout))
                }
            case .completed:
                exerciseList
                if hasOngoingOrUnconfirmedWorkout {
                    actionButtons(primary: (hasEndedUnconfirmedWorkout ? "确认本次训练" : "继续训练", openWorkout), secondary: nil)
                } else {
                    actionButtons(
                        primary: ("查看训练记录", onOpenSummary ?? openWorkout),
                        secondary: onAddExtraWorkout.map { ("+ 新增训练", $0) }
                    )
                }
            case .todayPending:
                exerciseList
                let primaryTitle = hasEndedUnconfirmedWorkout ? "确认本次训练" : (hasOngoingOrUnconfirmedWorkout ? "继续训练" : "开始训练")
                actionButtons(primary: (primaryTitle, openWorkout), secondary: nil, adjustMenu: !hasOngoingOrUnconfirmedWorkout)
            case .futurePlanned:
                exerciseList
                actionButtons(primary: ("开始训练", openWorkout), secondary: nil, adjustMenu: true)
            case .pastMissed:
                exerciseList
                if hasOngoingOrUnconfirmedWorkout {
                    actionButtons(primary: (hasEndedUnconfirmedWorkout ? "确认本次训练" : "继续训练", openWorkout), secondary: nil)
                }
            // v11 #12/#19：自由训练或训练包在「进行中 / 待确认」时，必须给「继续训练 / 确认本次训练」并隐藏「+ 新增训练」，避免陷入找不到训练又被拦截的死循环。
            case .loggedOnly:
                exerciseList
                let hasCompletedRecord = day.hasConfirmedTraining || completedSetCount > 0
                if hasOngoingOrUnconfirmedWorkout {
                    actionButtons(
                        primary: (hasEndedUnconfirmedWorkout ? "确认本次训练" : "继续训练", openWorkout),
                        secondary: nil
                    )
                } else if hasCompletedRecord {
                    actionButtons(
                        primary: ("查看记录", onOpenSummary ?? openWorkout),
                        secondary: onAddExtraWorkout.map { ("+ 新增训练", $0) }
                    )
                } else {
                    actionButtons(
                        primary: ("开始训练", openWorkout),
                        secondary: nil,
                        adjustMenu: true
                    )
                }
            case .none:
                HStack(spacing: 10) {
                    if theme.kind != .minimalLab {
                        BojiMascotMiniView(kind: theme.kind, size: 32)
                    }
                    Text("这一天没有动作安排").bojiFont(.body).foregroundStyle(BojiColor.textPrimary)
                }
                if ClubDates.key(date) >= ClubDates.key(Date()) {
                    actionButtons(primary: ("开始训练", openPlan), secondary: ("选择训练包", { if let onOpenPacks { onOpenPacks() } else { showPacks = true } }))
                }
            }
        }
        .padding(embedded ? 0 : BojiSpace.cardInset)
        .modifier(OptionalPlanCardChrome(embedded: embedded))
        // BUILD195 #4：训前准备叠在训练包列表上面弹出；预览收完再收列表，列表收完再按需打开训练页。
        .sheet(isPresented: $showPacks, onDismiss: {
            if openWorkoutAfterPrep { openWorkoutAfterPrep = false; openWorkout() }
        }) {
            BojiPlanPackSheet(date: date, dismissesItself: false, onChoosePack: { prepPack = $0 })
                .environment(\.clubEmbeddedNavigation132, false)
                .environment(\.clubPushed132, false)
                .sheet(item: $prepPack, onDismiss: {
                    if closePacksAfterPrep195 { closePacksAfterPrep195 = false; showPacks = false }
                }) { pack in
                    BojiWorkoutPreviewSheet(date: date, pendingPack: pack, onAddedForAnotherDay: {
                        openWorkoutAfterPrep = true
                        closePacksAfterPrep195 = true
                    }) {
                        closePacksAfterPrep195 = true
                        prepPack = nil
                    }
                    .id(pack.id)
                    .environment(\.clubEmbeddedNavigation132, false)
                    .environment(\.clubPushed132, false)
                }
        }
        .bojiResetOnTrainingCover {
            prepPack = nil
            showPacks = false
            openWorkoutAfterPrep = false
            closePacksAfterPrep195 = false
        }
        .sheet(item: $shiftRestRoute) { route in
            NavigationStack { ShiftScheduleView(presetMoves: route.moves) }
        }
        // 收完 sheet 再开训练页，不和退场动画抢呈现位。
        .sheet(isPresented: $showPartial, onDismiss: {
            guard startAfterPartial else { return }
            startAfterPartial = false
            openWorkout()
        }) {
            PartialWorkoutSheet(date: date) {
                startAfterPartial = true
                showPartial = false
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showSavePack) { SavePlanPackSheet(date: date) }
        .confirmationDialog("修改后需要重新确认，今天的日报会提示更新", isPresented: $confirmModify, titleVisibility: .visible) {
            Button("继续修改") { openWorkout() }
            Button("取消", role: .cancel) {}
        }
        // BUILD188 #2：只保留这一次确认，确认后直接删除，不再弹撤销。确认里把后果写清楚。
        .confirmationDialog(isToday ? "删除今天的训练？" : "删除这天的训练？", isPresented: $confirmDelete, titleVisibility: .visible) {
            if liveSessions.count >= 2, let current = day.activeWorkoutSessionID {
                Button("删除当前这场（\(sessionClock(current)) 开始）", role: .destructive) { performDelete(current) }
                Button("删除这天全部训练", role: .destructive) { performDeleteAll() }
            } else {
                Button("删除", role: .destructive) { performDeleteAll() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text(completedSetCount > 0
                 ? "已完成的 \(completedSetCount) 组会从训练量、个人最佳和日报里移除，计划里的动作安排一起删除。删除后不能恢复。"
                 : "这天安排的动作会一起删除。删除后不能恢复。")
        }
        .bojiOnChange(of: ClubDates.key(date)) { _, _ in showAllExercises = false }
    }

    @ViewBuilder private var exerciseList: some View {
        if !day.exercises.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(showAllExercises ? Array(day.exercises) : Array(day.exercises.prefix(5))) { exercise in
                    HStack(spacing: 8) {
                        let actual = exercise.sets.filter(\.validCompletion).count
                        let complete = !exercise.sets.isEmpty && actual == exercise.sets.count
                        Image(systemName: complete ? "checkmark.circle.fill" : actual > 0 ? "circle.lefthalf.filled" : "circle")
                            .foregroundStyle(complete ? theme.accent : BojiColor.textTertiary)
                        Text(exercise.displayName).bojiFont(.body).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Text(ClubDates.isFuture(date) ? "计划 \(exercise.sets.count) 组" : "已登记 \(actual)/\(exercise.sets.count) 组").bojiFont(.label, monospacedDigits: true)
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                }
                if day.exercises.count > 5 {
                    Button {
                        BojiHaptics.tick()
                        withAnimation(.snappy(duration: 0.25)) { showAllExercises.toggle() }
                    } label: {
                        HStack(spacing: 4) {
                            Text(showAllExercises ? "收起" : "展开其余 \(day.exercises.count - 5) 个动作")
                            Image(systemName: showAllExercises ? "chevron.up" : "chevron.down")
                        }
                        .bojiFont(.label)
                        .foregroundStyle(BojiColor.textSecondary)
                        .frame(minHeight: 32)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.bojiTap)
                }
            }
        }
    }

    // MARK: BUILD169：「调整安排」改为按意图分的菜单
    // 原来只能「换日期」，页面还满是「计划周期：… → 未归属」这类术语。用户更常见的是：
    // 改今天的动作、今天休息（后面顺延 / 直接跳过）、换到另一天。
    private var dayWord: String { ClubDates.calendar.isDateInToday(date) ? "今天" : "这天" }

    private var adjustIntentMenu: some View {
        Menu {
            Button { openWorkout() } label: {
                Label("改\(dayWord)的动作或组数", systemImage: "pencil")
            }
            if day.trainingLog.exercises.filter({ !$0.sets.contains(where: \.validCompletion) }).count >= 2 {
                Button { showPartial = true } label: {
                    Label("\(dayWord)只做一部分", systemImage: "checklist")
                }
            }
            if canEditRest {
                Section("\(dayWord)休息") {
                    Button { shiftRestRoute = ShiftRestRoute(moves: restAndShiftMoves) } label: {
                        Label("后面的训练顺延一天", systemImage: "arrow.right.to.line")
                    }
                    .disabled(restAndShiftMoves.isEmpty)
                    Button(action: onRest) {
                        Label("直接跳过这次训练", systemImage: "moon.zzz")
                    }
                }
            }
            Button(action: onMove) {
                Label("把\(dayWord)的训练换到另一天", systemImage: "calendar")
            }
            // BUILD170：原来右侧「⋯」里的操作并进「调整」，同一行不再出现两个都叫“改”的入口。
            if canModifyTraining || hasRecordsOrPlan {
                Section {
                    if canModifyTraining {
                        if liveSessions.count >= 2 {
                            Picker("场次", selection: sessionSelection) {
                                ForEach(liveSessions) { session in
                                    Text(sessionClock(session.id)).tag(session.id)
                                }
                            }
                        }
                        Button { beginModify() } label: { Label(modifyTitle, systemImage: "square.and.pencil") }
                    }
                    if hasRecordsOrPlan {
                        Button { showSavePack = true } label: { Label("存为我的训练包", systemImage: "square.and.arrow.down") }
                    }
                }
            }
            if canDeleteTraining {
                Section {
                    Button(role: .destructive) { confirmDelete = true } label: { Label(deleteTitle, systemImage: "trash") }
                }
            }
        } label: {
            Label("调整", systemImage: "slider.horizontal.3")
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(BojiColor.textPrimary)
                .background(Color.primary.opacity(0.06), in: Capsule())
                .contentShape(Capsule())
        }
        .accessibilityLabel("调整\(dayWord)的训练")
    }

    /// 从这一天起 14 天内可移动的安排，整体往后挪一天（冲突由顺延页按原规则处理）。
    private var restAndShiftMoves: [(String, String)] {
        let calendar = ClubDates.calendar
        let start = calendar.startOfDay(for: date)
        guard let end = calendar.date(byAdding: .day, value: 14, to: start) else { return [] }
        return ClubShiftRules.movableDates(state: store.state)
            .filter { $0 >= start && $0 <= end }
            .sorted()
            .compactMap { source in
                calendar.date(byAdding: .day, value: 1, to: source).map { (ClubDates.key(source), ClubDates.key($0)) }
            }
    }

    private func actionButtons(primary: (String, () -> Void), secondary: (String, () -> Void)?, adjustMenu: Bool = false) -> some View {
        let isWorkoutLaunch = primary.0.contains("开始") || primary.0.contains("继续")
        return HStack(spacing: 8) {
            Button(primary.0, action: primary.1)
                .buttonStyle(ClubActionButtonStyle(kind: .primary, size: .regular, accent: isWorkoutLaunch ? BojiColor.emerald : BojiColor.actionBlue))
                .frame(maxWidth: .infinity)

            if adjustMenu {
                adjustIntentMenu
                    .frame(maxWidth: .infinity)
            }

            if let secondary {
                Button(secondary.0, action: secondary.1)
                    .buttonStyle(ClubActionButtonStyle(kind: .secondary, size: .regular))
                    .frame(maxWidth: .infinity)
            }

            // 有「调整」时三点菜单的内容都已经在「调整」里，不再重复显示。
            if !adjustMenu && (canModifyTraining || hasRecordsOrPlan || canEditRest || canDeleteTraining) {
                Menu {
                    Section {
                        if canModifyTraining {
                            if liveSessions.count >= 2 {
                                Picker("场次", selection: sessionSelection) {
                                    ForEach(liveSessions) { session in
                                        Text(sessionClock(session.id)).tag(session.id)
                                    }
                                }
                            }
                            Button { beginModify() } label: { Label(modifyTitle, systemImage: "pencil") }
                        }
                        if hasRecordsOrPlan {
                            Button { showSavePack = true } label: { Label("存为我的训练包", systemImage: "square.and.arrow.down") }
                        }
                        if canEditRest { Button(action: onRest) { Label("设为休息日", systemImage: "moon.zzz") } }
                    }
                    if canDeleteTraining {
                        Section {
                            Button(role: .destructive) { confirmDelete = true } label: { Label(deleteTitle, systemImage: "trash") }
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 22, weight: .medium))
                        .frame(width: 44, height: 44)
                }
                .accessibilityIdentifier("training-day-more")
                .buttonStyle(ClubActionButtonStyle(kind: .secondary, size: .regular))
            }
        }
    }

    private var isToday: Bool { ClubDates.calendar.isDateInToday(date) }
    private var modifyTitle: String { isToday ? "修改今日训练" : "修改这天训练" }
    private var deleteTitle: String { isToday ? "删除今日训练" : "删除这天训练" }
    private var canModifyTraining: Bool {
        switch state {
        // BUILD196-fix 问题6(a)：resolve() 的 .loggedOnly 分支是新增的，这里补上否则纯自由训练日会因此丢掉「修改」入口。
        case .completed, .todayPending, .pastMissed, .futurePlanned, .loggedOnly: return true
        default: return false
        }
    }
    private var hasRecordsOrPlan: Bool { !day.exercises.isEmpty || !day.trainingLog.exercises.isEmpty }
    private var canDeleteTraining: Bool { hasRecordsOrPlan || !liveSessions.isEmpty }
    private var liveSessions: [WorkoutSession] { (day.workoutSessions ?? []).filter { $0.cancelledAt == nil } }
    private var completedSetCount: Int { day.exercises.flatMap(\.sets).filter(\.validCompletion).count }
    private var sessionSelection: Binding<UUID> {
        Binding(get: { day.activeWorkoutSessionID ?? liveSessions.last?.id ?? UUID() }, set: { _ = store.selectWorkoutSession($0, on: date) })
    }
    private func sessionClock(_ id: UUID) -> String {
        guard let session = liveSessions.first(where: { $0.id == id }) else { return "未开始" }
        guard let time = session.startedAt ?? session.savedAt else { return "未开始" }
        return ClubDates.label(time, format: "HH:mm")
    }
    private func beginModify() {
        switch state {
        case .futurePlanned: onMove()
        case .completed: confirmModify = true
        default: openWorkout()
        }
    }
    private func performDelete(_ id: UUID) {
        if ActiveWorkoutRules.snapshot(state: store.state)?.sessionID == id { TrainingActivityService.shared.end() }
        notifications.cancelRestReminder()
        if store.deleteWorkoutSession(id, on: date) {
            watchSync.syncPlan(from: store, on: date)
            deletionSucceeded("已删除这一场")
        }
    }
    private func performDeleteAll() {
        if ActiveWorkoutRules.snapshot(state: store.state)?.dateKey == ClubDates.key(date) { TrainingActivityService.shared.end() }
        notifications.cancelRestReminder()
        if store.deleteAllTraining(on: date) {
            watchSync.syncPlan(from: store, on: date)
            deletionSucceeded(isToday ? "已删除今天的训练" : "已删除这天的训练")
        }
    }

    private func deletionSucceeded(_ text: String) {
        BojiHaptics.success()
        BojiToastCenter.shared.show(text)
    }
}

private struct OptionalPlanCardChrome: ViewModifier {
    let embedded: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if embedded {
            content
        } else {
            content.clubGlassEffect(in: RoundedRectangle(cornerRadius: BojiRadius.card, style: .continuous))
        }
    }
}


// MARK: - BUILD168 P1-2：原生月历（UICalendarView）
/// 系统月历：自带左右滑动翻月、本地化、动态字体与无障碍，比手写网格流畅得多。
/// 状态用 decorations 打点（最多两个点），选中色走品牌强调色。
struct BojiNativeMonthCalendar: UIViewRepresentable {
    @Binding var selectedDate: Date
    /// 可选日期范围；nil = 不限制。
    var selectableRange: ClosedRange<Date>? = nil
    /// 每天要显示的状态点颜色（最多取前两个）。
    var dots: (Date) -> [UIColor]
    var onSelect: ((Date) -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> UICalendarView {
        let view = UICalendarView()
        let calendar = ClubDates.calendar
        view.calendar = calendar
        view.locale = Locale(identifier: "zh_CN")
        view.fontDesign = .rounded
        view.tintColor = UIColor(BojiColor.actionBlue)
        view.delegate = context.coordinator
        if let range = selectableRange {
            view.availableDateRange = DateInterval(start: range.lowerBound, end: range.upperBound)
        }
        let selection = UICalendarSelectionSingleDate(delegate: context.coordinator)
        selection.selectedDate = calendar.dateComponents([.calendar, .era, .year, .month, .day], from: selectedDate)
        view.selectionBehavior = selection
        view.visibleDateComponents = calendar.dateComponents([.calendar, .era, .year, .month, .day], from: selectedDate)
        view.setContentHuggingPriority(.required, for: .vertical)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateUIView(_ view: UICalendarView, context: Context) {
        context.coordinator.parent = self
        guard let selection = view.selectionBehavior as? UICalendarSelectionSingleDate else { return }
        let calendar = ClubDates.calendar
        let current = selection.selectedDate.flatMap { calendar.date(from: $0) }
        if current.map({ !calendar.isDate($0, inSameDayAs: selectedDate) }) ?? true {
            selection.setSelected(calendar.dateComponents([.calendar, .era, .year, .month, .day], from: selectedDate), animated: true)
            view.setVisibleDateComponents(calendar.dateComponents([.calendar, .era, .year, .month, .day], from: selectedDate), animated: true)
        }
    }

    final class Coordinator: NSObject, UICalendarViewDelegate, UICalendarSelectionSingleDateDelegate {
        var parent: BojiNativeMonthCalendar
        init(parent: BojiNativeMonthCalendar) { self.parent = parent }

        func calendarView(_ calendarView: UICalendarView, decorationFor dateComponents: DateComponents) -> UICalendarView.Decoration? {
            guard let date = ClubDates.calendar.date(from: dateComponents) else { return nil }
            let colors = Array(parent.dots(date).prefix(3))
            guard let first = colors.first else { return nil }
            if colors.count == 1 { return .default(color: first, size: .small) }
            return .customView {
                let stack = UIStackView()
                stack.axis = .horizontal
                stack.spacing = 3
                for color in colors {
                    let dot = UIView()
                    dot.backgroundColor = color
                    dot.layer.cornerRadius = 2.5
                    dot.translatesAutoresizingMaskIntoConstraints = false
                    NSLayoutConstraint.activate([dot.widthAnchor.constraint(equalToConstant: 5), dot.heightAnchor.constraint(equalToConstant: 5)])
                    stack.addArrangedSubview(dot)
                }
                return stack
            }
        }

        func dateSelection(_ selection: UICalendarSelectionSingleDate, canSelectDate dateComponents: DateComponents?) -> Bool {
            guard let dateComponents, let date = ClubDates.calendar.date(from: dateComponents) else { return false }
            return parent.selectableRange.map { $0.contains(ClubDates.calendar.startOfDay(for: date)) } ?? true
        }

        func dateSelection(_ selection: UICalendarSelectionSingleDate, didSelectDate dateComponents: DateComponents?) {
            guard let dateComponents, let date = ClubDates.calendar.date(from: dateComponents) else { return }
            BojiHaptics.selection()
            parent.selectedDate = date
            parent.onSelect?(date)
        }
    }
}


// MARK: - BUILD169：只做一部分
/// 勾选今天要做的动作；没勾选的从这一天移除（计划里其他日子不受影响），然后直接开练。
/// 已经做过组的动作不会出现在这里，也不会被移除。
struct PartialWorkoutSheet: View {
    let date: Date
    let onStart: () -> Void
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var keep: Set<UUID> = []
    @State private var error: String?

    private var candidates: [Exercise] {
        store.log(for: date).trainingLog.exercises.filter { !$0.sets.contains(where: \.validCompletion) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(candidates) { exercise in
                        Button {
                            BojiHaptics.selection()
                            if keep.contains(exercise.id) { keep.remove(exercise.id) } else { keep.insert(exercise.id) }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: keep.contains(exercise.id) ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 22))
                                    .foregroundStyle(keep.contains(exercise.id) ? BojiColor.textPrimary : BojiColor.textTertiary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(exercise.displayName).foregroundStyle(BojiColor.textPrimary)
                                    Text("\(exercise.sets.count) 组  \(exercise.muscle)")
                                        .font(.caption).foregroundStyle(BojiColor.textSecondary)
                                }
                                Spacer()
                            }
                        }
                        .buttonStyle(.bojiTap)
                    }
                } header: {
                    Text("勾选今天要做的动作")
                } footer: {
                    Text("没勾选的动作会从这一天移除，计划里其他日子不受影响。")
                }
                if let error {
                    Section { Text(error).font(.footnote).foregroundStyle(.red) }
                }
            }
            .clubSettingsListChrome()
            .navigationTitle("只做一部分")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) {
                Button("做这 \(keep.count) 个动作") { apply() }
                    .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .large, fillsWidth: true))
                    .disabled(keep.isEmpty)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 8)
            }
            .onAppear { if keep.isEmpty { keep = Set(candidates.map(\.id)) } }
        }
    }

    private func apply() {
        for exercise in candidates where !keep.contains(exercise.id) {
            guard store.removeExercise(exercise.id, on: date) else {
                error = store.takeMessage(fallback: "有动作没能移除，请重试。")
                return
            }
        }
        BojiHaptics.success()
        onStart()
    }
}

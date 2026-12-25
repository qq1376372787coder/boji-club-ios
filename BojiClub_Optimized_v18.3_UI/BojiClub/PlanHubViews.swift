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
    static func selectedMonthDay(_ date: Date, in month: Date) -> Date {
        let calendar = ClubDates.calendar
        let first = monthAnchor(month)
        let count = calendar.range(of: .day, in: .month, for: first)?.count ?? 1
        let day = min(count, calendar.component(.day, from: date))
        return calendar.date(byAdding: .day, value: day - 1, to: first) ?? first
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
struct PlanCalendarIndex {
    private(set) var ended = Set<String>()
    private(set) var activeDates = Set<String>()
    init(days: [String: DayLog]) {
        var excluded = Set<String>()
        var versions: [ClubPlanVersion] = []
        for day in days.values {
            for action in day.planActions ?? [] {
                if action.kind == "ended" { ended.insert(action.planID) }
                if action.kind == "deleted" || action.kind == "archived" { excluded.insert(action.planID) }
            }
            for version in day.planVersions ?? [] {
                excluded.formUnion(version.previousIDs)
                versions.append(version)
            }
        }
        excluded.formUnion(ended)
        for version in versions where !excluded.contains(version.id) {
            activeDates.formUnion(version.scopeDates)
        }
    }
}

struct PlanCalendarDay {
    let status: PlanDayState
    let trained: Bool
    let planned: Bool
    let focus: String

    static func liveExercises(_ day: DayLog) -> [Exercise] {
        guard let sessions = day.workoutSessions, !sessions.isEmpty else { return day.exercises }
        let live = Set(sessions.filter { $0.cancelledAt == nil }.map(\.id))
        guard !live.isEmpty else { return [] }
        return day.exercises.filter { $0.workoutSessionID.map(live.contains) ?? true }
    }

    init(date: Date, state: SavedState, index: PlanCalendarIndex) {
        let key = ClubDates.key(date)
        let log = state.days[key] ?? DayLog()
        let items = Self.liveExercises(log)
        let resolved = PlanDayStatus.resolve(date: date, state: state, index: index)
        status = resolved
        trained = log.hasConfirmedTraining
        planned = items.contains { PlanMembership.isPlanned($0, day: log, dateKey: key) }
            || resolved == .futurePlanned
            || resolved == .todayPending
        focus = PlanWeekCard.primaryFocusLabel(for: date, state: resolved, exercises: items)
    }
}

enum PlanDayStatus {
    static func resolve(date: Date, state: SavedState, index: PlanCalendarIndex? = nil) -> PlanDayState {
        let key = ClubDates.key(date)
        let log = state.days[key]
        let isFuture = ClubDates.isFuture(date)
        let isToday = ClubDates.calendar.isDateInToday(date)
        if let log {
            // BUILD216 #4/#11：先判断当天是否存在真实的训练安排或已记录训练，再判断 .moved，
            // 避免把计划移到明天后，用户今天又自由训练/手表开练时日历和摘要卡仍被 .moved 遮盖。
            let live = PlanCalendarDay.liveExercises(log)
            let planned = live.filter { PlanMembership.isPlanned($0, day: log, dateKey: key) }
            if isToday && (log.hasUnconfirmedTraining || (log.trainingLog.workoutSavedAt == nil && !log.trainingLog.exercises.isEmpty)) {
                return .todayPending
            }
            if !planned.isEmpty {
                if log.hasConfirmedTraining || planned.contains(where: { $0.sets.contains(where: \.validCompletion) }) { return .completed }
                if isFuture { return .futurePlanned }
                return isToday ? .todayPending : .pastMissed
            }
            if !live.isEmpty {
                let hasCompleted = log.hasConfirmedTraining || live.contains(where: { $0.sets.contains(where: \.validCompletion) })
                if hasCompleted {
                    return .loggedOnly
                }
                if isFuture { return .futurePlanned }
                if isToday { return .todayPending }
                return .loggedOnly
            }
            if let destination = log.plannedMoveDestination {
                return .moved(destination: destination)
            }
            if let cycle = log.planCycle, cycle.dates.contains(key), !cycle.plannedDates.contains(key) {
                let lookup = index ?? PlanCalendarIndex(days: state.days)
                if let id = cycle.sourceJobID, lookup.ended.contains(id) { return .none }
                if lookup.ended.contains("legacy-plan-" + cycle.start) { return .none }
                return .restDay
            }
        }
        let lookup = index ?? PlanCalendarIndex(days: state.days)
        return lookup.activeDates.contains(key) ? .restDay : .none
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
    var embedded: Bool = false
    /// 长按日历日期圆球时的快捷动作（由外层训练页按需注入）。
    var onQuickAdvanceToToday: ((Date) -> Void)? = nil
    var onQuickMoveDate: ((Date) -> Void)? = nil
    var onQuickRestDate: ((Date) -> Void)? = nil
    var onQuickAdjustDate: ((Date) -> Void)? = nil

    private var window: [Date] { PlanCalendarRules.window(centeredOn: centerDate) }
    private var animation: Animation? { reduceMotion ? .easeOut(duration: 0.12) : BojiMotion.cardExpand(reduceMotion: false) }

    var body: some View {
        let dates = showingMonth ? PlanCalendarRules.monthCells(anchor: displayedMonth).compactMap { $0 } : window
        let models = cellModels(dates)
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
                if showingMonth { monthGrid(models) } else { weekStrip(models) }
            }
            // BUILD168 P1-2：去掉 subtleSurface 灰底大块，格子直接落在卡片上；翻页内容裁在卡片内。
            .padding(.vertical, 4)
            .clipped()
            .transition(.opacity)

            calendarSummaryFooter(models)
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

    private var returnToday: some View {
        Button {
            BojiHaptics.selection()
            pageForward = selectedDate < Date()
            let today = Date()
            withAnimation(animation) {
                selectedDate = today
                centerDate = today
                displayedMonth = today
            }
        } label: {
            Text("今天")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(shouldOfferReturnToday ? BojiColor.textPrimary : BojiColor.textTertiary)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.bojiTap)
        .disabled(!shouldOfferReturnToday)
        .opacity(shouldOfferReturnToday ? 1 : 0.4)
        .animation(reduceMotion ? nil : BojiDS3.Motion.quick(false), value: shouldOfferReturnToday)
        .accessibilityLabel("回到今天")
        .accessibilityIdentifier("plan-calendar-today")
    }

    @ViewBuilder private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) {
                headerTitle.fixedSize()
                Spacer(minLength: 0)
                returnToday.fixedSize()
                headerButtons.fixedSize()
            }
            VStack(alignment: .leading, spacing: 2) {
                headerTitle
                HStack { returnToday; Spacer(minLength: 0); headerButtons }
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
        Text(cycleTitle ?? monthTitle)
            .bojiFont(.cardTitle).foregroundStyle(BojiColor.textPrimary)
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var monthTitle: String {
        if !showingMonth, let first = window.first, let last = window.last,
           !ClubDates.calendar.isDate(first, equalTo: last, toGranularity: .month) {
            return ClubDates.label(first, format: "M/d") + " – " + ClubDates.label(last, format: "M/d")
        }
        return PlanCalendarRules.monthLabel(showingMonth ? displayedMonth : centerDate)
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
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.26)) {
                    showingMonth.toggle()
                    if showingMonth { displayedMonth = selectedDate } else { centerDate = selectedDate }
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
        let trained: Bool
        let planned: Bool
        let tag: String
        let isToday: Bool
    }

    private var pageEdge: Edge { pageForward ? .trailing : .leading }
    private var accent: Color { BojiColor.actionBlue }

    private func page(by delta: Int) {
        BojiHaptics.tick()
        pageForward = delta > 0
        withAnimation(reduceMotion ? .easeOut(duration: 0.12) : .smooth(duration: 0.32)) {
            if showingMonth {
                let target = PlanCalendarRules.shiftMonth(displayedMonth, by: delta)
                displayedMonth = target
                selectedDate = PlanCalendarRules.selectedMonthDay(selectedDate, in: target)
            } else {
                centerDate = PlanCalendarRules.shiftWeeks(centerDate, by: delta)
                selectedDate = PlanCalendarRules.shiftWeeks(selectedDate, by: delta)
            }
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
            let info = store.calendarDay217(date)
            result[date] = DayCellModel(
                date: date,
                day: ClubDates.calendar.component(.day, from: date),
                weekday: weekdayLabel(date),
                state: info.status,
                trained: info.trained,
                planned: info.planned,
                tag: info.focus,
                isToday: ClubDates.calendar.isDateInToday(date))
        }
        return result
    }

    private func accessibleStrip(_ dates: [Date], models: [Date: DayCellModel]) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(dates, id: \.self) { date in
                        if let model = models[date] {
                            VStack(spacing: 4) {
                                if showingMonth { Text(model.weekday).font(.caption2) }
                                dayCell(model)
                            }
                            .frame(minWidth: 70)
                            .id(ClubDates.key(date))
                        }
                    }
                }
            }
            .bojiOnChange(of: ClubDates.key(selectedDate), initial: true) { _, key in
                proxy.scrollTo(key, anchor: .center)
            }
        }
    }

    private func weekStrip(_ models: [Date: DayCellModel]) -> some View {
        let dates = window
        return Group {
            if dynamicTypeSize.isAccessibilitySize {
                accessibleStrip(dates, models: models)
            } else {
                HStack(spacing: 2) {
                    ForEach(dates, id: \.self) { date in
                        if let model = models[date] { dayCell(model) }
                    }
                }
                .id("week-" + ClubDates.key(dates.first ?? centerDate))
                .transition(reduceMotion ? .identity : .push(from: pageEdge))
                .contentShape(Rectangle())
                .simultaneousGesture(pagingSwipe)
            }
        }
    }

    private func monthGrid(_ models: [Date: DayCellModel]) -> some View {
        let cells = PlanCalendarRules.monthCells(anchor: displayedMonth)
        return Group {
            if dynamicTypeSize.isAccessibilitySize {
                accessibleStrip(cells.compactMap { $0 }, models: models)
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
                    .transition(reduceMotion ? .identity : .push(from: pageEdge))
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
        // BUILD214：已「标为没练」的往期日子用灰点，不再是提示待补的橙点。
        let dotColor = model.trained ? BojiColor.emerald : (state == .pastMissed && store.log(for: date).missedMarkedAt != nil)
            ? BojiColor.textTertiary.opacity(0.68) : statusDotColor(for: state)
        let circle: CGFloat = dynamicTypeSize.isAccessibilitySize ? 64 : (showingMonth ? 32 : 36)

        let cellButton = Button {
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
                        .font(dynamicTypeSize.isAccessibilitySize ? .caption2 : .system(size: 11, weight: isSelected || isToday ? .semibold : .medium))
                        .foregroundStyle(isSelected || isToday ? BojiColor.textPrimary : BojiColor.textTertiary)
                }

                ZStack {
                    if isSelected {
                        selectionDisc(diameter: circle)
                    } else if isToday {
                        Circle()
                            .strokeBorder(BojiColor.inkPrimary.opacity(0.32), lineWidth: 1.2)
                            .frame(width: circle, height: circle)
                    }
                    Text("\(model.day)")
                        .font(dynamicTypeSize.isAccessibilitySize ? .headline.monospacedDigit() : .system(size: showingMonth ? 15 : 17, weight: isSelected || isToday ? .semibold : .regular, design: .rounded).monospacedDigit())
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .foregroundStyle(isSelected ? BojiColor.invertedInk : BojiColor.textPrimary)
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
                        .font(dynamicTypeSize.isAccessibilitySize ? .caption2 : .system(size: 11, weight: model.trained || isSelected ? .semibold : .regular))
                        .foregroundStyle(model.trained ? BojiColor.emerald : (isSelected ? BojiColor.textPrimary : BojiColor.textSecondary))
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                        .frame(minHeight: 12)
                }
            }
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(BojiRowPressStylePublic())
        .accessibilityLabel(accessibilityLabel(state, date: date) + (model.tag.trimmingCharacters(in: .whitespaces).isEmpty ? "" : "，" + model.tag))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("training-date-" + ClubDates.key(date))

        return Group {
            if hasQuickActions(for: model) {
                cellButton.contextMenu { dayCellContextMenu(for: model) }
            } else {
                cellButton
            }
        }
    }

    private func hasQuickActions(for model: DayCellModel) -> Bool {
        guard model.state == .futurePlanned || model.state == .todayPending else { return false }
        let dayLog = store.log(for: model.date)
        let canAdvance = model.state == .futurePlanned && onQuickAdvanceToToday != nil
            && AdvanceRules217.canMove(dayLog) && AdvanceRules217.canReceiveToday(store.state)
        let canRest = onQuickRestDate != nil
            && !PlanMembership.plannedExercises(dayLog, dateKey: ClubDates.key(model.date)).isEmpty
            && !PlanAdoptionRules.isProtected(dayLog)
            && !dayLog.hasUnconfirmedTraining
        return canAdvance || onQuickAdjustDate != nil || onQuickMoveDate != nil || canRest
    }

    @ViewBuilder
    private func dayCellContextMenu(for model: DayCellModel) -> some View {
        let date = model.date
        let state = model.state
        let dayLog = store.log(for: date)
        if state == .futurePlanned || state == .todayPending {
            if state == .futurePlanned,
               let onQuickAdvanceToToday,
               AdvanceRules217.canMove(dayLog) && AdvanceRules217.canReceiveToday(store.state) {
                Button {
                    selectedDate = date
                    onQuickAdvanceToToday(date)
                } label: {
                    Label("提前到今天练", systemImage: "arrow.uturn.left")
                }
            }
            if let onQuickAdjustDate {
                Button {
                    selectedDate = date
                    onQuickAdjustDate(date)
                } label: {
                    Label("调整动作和组数", systemImage: "pencil")
                }
            }
            if let onQuickMoveDate {
                Button {
                    selectedDate = date
                    onQuickMoveDate(date)
                } label: {
                    Label("换到别的日子", systemImage: "calendar")
                }
            }
            if let onQuickRestDate,
               !PlanMembership.plannedExercises(dayLog, dateKey: ClubDates.key(date)).isEmpty,
               !PlanAdoptionRules.isProtected(dayLog),
               !dayLog.hasUnconfirmedTraining {
                Button {
                    selectedDate = date
                    onQuickRestDate(date)
                } label: {
                    Label("改为休息日", systemImage: "moon.zzz")
                }
            }
        }
    }

    @ViewBuilder
    private func selectionDisc(diameter: CGFloat) -> some View {
        Circle()
            .fill(Color.clear)
            .bojiProminentGlass(in: Circle(), interactive: true)
            .matchedGeometryEffect(id: "selectedDayPill", in: selectionPillNS)
            .frame(width: diameter, height: diameter)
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
    nonisolated static func primaryFocusLabel(for date: Date, state: PlanDayState, exercises: [Exercise]) -> String {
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

    nonisolated private static func shortMuscleName(_ rawMuscle: String, name: String) -> String {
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

    private func calendarSummaryFooter(_ models: [Date: DayCellModel]) -> some View {
        let trained = models.values.filter(\.trained).count
        let pendingPlanned = models.values.filter { $0.planned && !$0.trained }.count
        let scope = showingMonth ? ClubDates.label(displayedMonth, format: "M月") : "这 7 天"
        let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
                                                       : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Text(scope)
                .foregroundStyle(BojiColor.textTertiary)
            HStack(spacing: 5) {
                Circle().fill(BojiColor.emerald).frame(width: 6, height: 6)
                Text("已练 \(trained) 天")
                    .foregroundStyle(BojiColor.textPrimary)
                    .contentTransition(.numericText())
            }
            HStack(spacing: 5) {
                Circle().fill(BojiColor.actionBlue).frame(width: 6, height: 6)
                Text("计划 \(pendingPlanned) 天")
                    .foregroundStyle(pendingPlanned > 0 ? BojiColor.textPrimary : BojiColor.textSecondary)
                    .contentTransition(.numericText())
            }
        }
        .font(.caption.weight(.medium).monospacedDigit())
        .foregroundStyle(BojiColor.textSecondary)
        .animation(reduceMotion ? nil : BojiDS3.Motion.quick(false), value: trained)
        .animation(reduceMotion ? nil : BojiDS3.Motion.quick(false), value: pendingPlanned)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("training-calendar-counts")
    }

    private func accessibilityLabel(_ state: PlanDayState, date: Date) -> String {
        let day = ClubDates.label(date, format: "M月d日")
        switch state {
        case .completed: return "\(day)，训练已完成"
        case .todayPending: return "\(day)，今天有待练安排"
        case .futurePlanned: return "\(day)，已有训练安排"
        case .pastMissed: return store.log(for: date).missedMarkedAt != nil ? "\(day)，已标为没练" : "\(day)，有安排还没补记"
        case .restDay: return "\(day)，计划休息日"
        case .moved(let destination): return "\(day)，安排已移至 \(destination)"
        // BUILD196-fix 问题6(a)：语意上不是计划，不说「安排」，也不说「错过」。
        case .loggedOnly: return store.log(for: date).hasConfirmedTraining ? "\(day)，已完成自由训练" : "\(day)，自由训练待记录"
        case .none: return "\(day)，没有安排"
        }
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
    var onAdvanceToToday: () -> Void = {}
    var resumeOvernight: (() -> Void)? = nil
    @Environment(\.dynamicTypeSize) private var summarySize
    @Environment(\.accessibilityReduceMotion) private var summaryReduceMotion
    var openPlan: () -> Void = {}
    var selectDate: (Date) -> Void = { _ in }
    var onOpenSummary: (() -> Void)? = nil
    var onAddExtraWorkout: (() -> Void)? = nil
    /// BUILD196 #11：训练包列表由外层（训练页）push 出来；没有外层时退回原来的 sheet。
    var onOpenPacks: (() -> Void)? = nil
    /// BUILD214：过去的日子补记训练（参数 = 这天已练过、再补一场）。由外层 push 补记页。
    var onBackfill: ((Bool) -> Void)? = nil
    /// BUILD214：「调整动作和组数」打开可直接改组数的调整页（外层托管）。nil 时退回打开训练页。
    var onAdjustDay: (() -> Void)? = nil
    /// BUILD214：「休息，后面往后推一天」由外层 push 往后推页（原来是半屏 sheet）。
    var onShiftFromDay: ((Date) -> Void)? = nil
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
    /// BUILD169：「今天休息，后面顺延」的顺延预填。
    @State private var shiftRestRoute: ShiftRestRoute?
    /// BUILD169：「只做一部分」选动作。
    @State private var showPartial = false
    @State private var startAfterPartial = false
    /// BUILD216：在训练日卡片「调整」菜单中直接打开 Apple 健康其他运动导入页。
    @State private var showHealthImport = false
    @EnvironmentObject private var notifications: AppNotificationService
    @EnvironmentObject private var watchSync: BojiWatchSyncService

    private var day: DayLog { store.log(for: date) }
    private var state: PlanDayState { store.calendarDay217(date).status }
    /// BUILD214：今天之前的日子。这些日子不能「开始训练」，只能补记。
    private var isPast: Bool { ClubDates.key(date) < ClubDates.key(Date()) }
    private func backfill(_ newSession: Bool = false) {
        if let onBackfill { onBackfill(newSession) } else { openWorkout() }
    }
    private func backfillDay() { backfill(false) }
    private func backfillAnotherSession() { backfill(true) }
    private func markMissed() { BojiHaptics.tick(); _ = store.setMissedMark(true, on: date) }
    private func undoMissed() { BojiHaptics.tick(); _ = store.setMissedMark(false, on: date) }
    private func openPackList() { if let onOpenPacks { onOpenPacks() } else { showPacks = true } }
    /// 已练过的日子右边那颗：今天 / 未来是「+ 新增训练」，过去是「补记一场」。
    private var extraSessionAction: (String, () -> Void)? {
        if isPast { return ("补记一场", backfillAnotherSession) }
        return onAddExtraWorkout.map { ("+ 新增训练", $0) }
    }
    private var canEditRest: Bool {
        // BUILD196-fix 问题6(a)：「设为休息日」是跳过计划安排，原来只要这天有任何动作（包括临时训练）就能改，
        // 现在只对「来自计划」的安排开放。
        !PlanMembership.plannedExercises(day, dateKey: ClubDates.key(date)).isEmpty && ClubDates.key(date) >= ClubDates.key(Date())
            && !PlanAdoptionRules.isProtected(day) && !day.hasUnconfirmedTraining
    }

    private var hasOngoingOrUnconfirmedWorkout: Bool {
        if day.hasUnconfirmedTraining || unfinishedSession != nil { return true }
        let training = day.trainingLog
        return training.workoutStartedAt != nil && training.workoutSavedAt == nil && !training.exercises.isEmpty
    }

    private var unfinishedSession: WorkoutSession? {
        let sessions = (day.workoutSessions ?? []).filter { item in
            item.cancelledAt == nil && item.savedAt == nil && day.exercises.contains { exercise in
                exercise.workoutSessionID == item.id && (item.startedAt != nil || exercise.sets.contains(where: \.validCompletion))
            }
        }
        return sessions.first { $0.id == day.activeWorkoutSessionID } ?? sessions.first
    }

    private var hasEndedUnconfirmedWorkout: Bool {
        if let session = unfinishedSession { return session.endedAt != nil }
        return day.hasUnconfirmedTraining && day.trainingLog.workoutEndedAt != nil && day.trainingLog.workoutSavedAt == nil
    }

    private func openCurrentSession() {
        if let session = unfinishedSession, session.id != day.activeWorkoutSessionID {
            guard store.selectWorkoutSession(session.id, on: date) else { return }
        }
        openWorkout()
    }

    var body: some View {
        let entries = PlanCalendarDay.liveExercises(day)
        let totalSets = entries.reduce(0) { $0 + $1.sets.count }
        VStack(alignment: .leading, spacing: BojiSpace.general) {
            HStack(alignment: .center, spacing: 8) {
                Text(ClubDates.label(date, format: "M月d日 EEEE") + (ClubDates.calendar.isDateInToday(date) ? "  今天" : "")
                     + (store.isBackfilledSession(on: date) ? "（补记）" : ""))
                    .accessibilityIdentifier("training-selected-" + ClubDates.key(date))
                    .bojiFont(.label)
                    .foregroundStyle(BojiColor.textSecondary)
                Spacer(minLength: 4)
                if !entries.isEmpty {
                    Button {
                        BojiHaptics.tick()
                        openDayDetailFromList()
                    } label: {
                        HStack(spacing: 3) {
                            Text("\(entries.count) 动作  \(totalSets) 组")
                                .contentTransition(.numericText())
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .font(.caption.weight(.medium).monospacedDigit())
                        .foregroundStyle(BojiColor.textTertiary)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.bojiTap)
                    .accessibilityLabel("查看当天 \(entries.count) 个动作，共 \(totalSets) 组")
                }
            }

            if isToday, let resumeOvernight {
                compactSummary("训练进行中", "上一场训练尚未结束，继续记录原场次。")
                actionButtons(primary: ("继续训练", resumeOvernight), secondary: nil, launch: true, primarySymbol: "play.fill")
            } else {
                dayContent
            }
            if !ClubDates.isFuture(date) { BojiExternalWorkoutRows(date: date) }
        }
        .animation(summaryReduceMotion ? nil : BojiDS3.Motion.quick(false), value: ClubDates.key(date))
        .padding(embedded ? 0 : BojiSpace.cardInset)
        .modifier(OptionalPlanCardChrome(embedded: embedded))
        .sheet(isPresented: $showPacks, onDismiss: {
            if openWorkoutAfterPrep { openWorkoutAfterPrep = false; if isPast { backfillDay() } else { openWorkout() } }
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
        .sheet(item: $shiftRestRoute) { _ in
            ShiftScheduleView(startDate: date)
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
        .sheet(isPresented: $showHealthImport) {
            HealthConnectionsView(date: date)
                .environment(\.clubEmbeddedNavigation132, false)
                .environment(\.clubPushed132, false)
        }
        .confirmationDialog("改完要重新保存，日报会跟着更新。", isPresented: $confirmModify, titleVisibility: .visible) {
            Button("继续编辑") { openWorkout() }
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
                 ? "已完成的 \(completedSetCount) 组也会删掉，不能恢复。"
                 : "这天安排的动作会删掉，不能恢复。")
        }
    }

    @ViewBuilder private var dayContent: some View {
        switch state {
            case .moved(let destination):
                // BUILD216 #11：把原计划移到下一天后，今天仍然保留完整的开练/选训练包入口（不再只剩「查看去向」导致没法训练）。
                HStack(alignment: .center, spacing: 8) {
                    Text("原计划已移至 " + (ClubDates.date(fromKey: destination).map { ClubDates.label($0, format: "M月d日") } ?? destination))
                        .bojiFont(.body)
                        .foregroundStyle(BojiColor.textPrimary)
                    Spacer(minLength: 6)
                    if let target = ClubDates.date(fromKey: destination) {
                        Button {
                            BojiHaptics.selection()
                            selectDate(target)
                        } label: {
                            HStack(spacing: 3) {
                                Text("查看去向")
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(BojiColor.textSecondary)
                        }
                        .buttonStyle(.bojiTap)
                    }
                }
                if hasOngoingOrUnconfirmedWorkout {
                    actionButtons(primary: (hasEndedUnconfirmedWorkout ? "确认本次训练" : "继续训练", openCurrentSession), secondary: nil, launch: true)
                } else if isPast {
                    actionButtons(primary: ("补记训练", backfillDay), secondary: ("用训练包补记", openPackList), quietPrimary: true)
                } else {
                    actionButtons(primary: (isToday ? "开始训练" : "安排训练", openPlan), secondary: ("选择训练包", openPackList), launch: isToday)
                }
            case .restDay:
                restContent
            case .completed:
                exerciseList
                if hasOngoingOrUnconfirmedWorkout {
                    actionButtons(primary: (hasEndedUnconfirmedWorkout ? "确认本次训练" : "继续训练", openCurrentSession), secondary: nil, launch: true)
                } else {
                    actionButtons(
                        primary: ("查看训练记录", onOpenSummary ?? openWorkout),
                        secondary: extraSessionAction
                    )
                }
            case .todayPending:
                exerciseList
                let primaryTitle = hasEndedUnconfirmedWorkout ? "确认本次训练" : (hasOngoingOrUnconfirmedWorkout ? "继续训练" : "开始训练")
                actionButtons(primary: (primaryTitle, openCurrentSession), secondary: nil,
                              adjustMenu: !hasOngoingOrUnconfirmedWorkout, launch: true,
                              primarySymbol: hasEndedUnconfirmedWorkout ? "checkmark.circle.fill" : "play.fill")
            case .futurePlanned:
                exerciseList
                let canAdvance = AdvanceRules217.canMove(day) && AdvanceRules217.canReceiveToday(store.state)
                let advance: (String, () -> Void)? = canAdvance ? ("提前到今天", onAdvanceToToday) : nil
                actionButtons(primary: ("查看安排", openWorkout), secondary: advance, adjustMenu: true,
                              secondarySymbol: "arrow.uturn.left")
            case .pastMissed:
                exerciseList
                if hasOngoingOrUnconfirmedWorkout {
                    actionButtons(primary: (hasEndedUnconfirmedWorkout ? "确认本次训练" : "继续训练", openCurrentSession), secondary: nil, launch: true)
                } else if day.missedMarkedAt != nil {
                    // BUILD214：已标为没练：日历是灰点，仍然可以补记，也可以撤销。
                    Label("已标为没练", systemImage: "moon.zzz")
                        .bojiFont(.label)
                        .foregroundStyle(BojiColor.textTertiary)
                    actionButtons(primary: ("补记这天的训练", backfillDay), secondary: ("撤销", undoMissed), quietPrimary: true)
                } else {
                    // BUILD214：原来过去有安排没练的日子一个按钮都没有；只有临时动作的日子反而是绿色「开始训练」。
                    actionButtons(primary: ("补记这天的训练", backfillDay), secondary: ("标为没练", markMissed), quietPrimary: true)
                }
            // v11 #12/#19：自由训练或训练包在「进行中 / 待确认」时，必须给「继续训练 / 确认本次训练」并隐藏「+ 新增训练」，避免陷入找不到训练又被拦截的死循环。
            case .loggedOnly:
                exerciseList
                let hasCompletedRecord = day.hasConfirmedTraining || completedSetCount > 0
                if hasOngoingOrUnconfirmedWorkout {
                    actionButtons(
                        primary: (hasEndedUnconfirmedWorkout ? "确认本次训练" : "继续训练", openCurrentSession),
                        secondary: nil
                    )
                } else if hasCompletedRecord {
                    actionButtons(
                        primary: ("查看记录", onOpenSummary ?? openWorkout),
                        secondary: extraSessionAction
                    )
                } else if isPast {
                    // BUILD214：过去的日子加了动作但一组没做：原来是绿色「开始训练」，打开是一页没有计时的记录页。
                    actionButtons(primary: ("补记这天的训练", backfillDay), secondary: nil, quietPrimary: true)
                } else {
                    actionButtons(
                        primary: ("开始训练", openWorkout),
                        secondary: nil,
                        adjustMenu: true
                    )
                }
            case .none:
                if isPast {
                    compactSummary("当天无安排", "如果当天练过，可以补记。")
                    backfillButtons
                } else {
                    compactSummary(isToday ? "今天无安排" : "当天无安排",
                                   isToday ? "自由添加动作，或从训练包开始。" : "可为这一天安排训练。")
                    actionButtons(primary: (isToday ? "开始训练" : "安排训练", openPlan),
                                  secondary: ("选择训练包", openPackList), launch: isToday)
                }
        }
    }

    private func compactSummary(_ title: String, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.title3.weight(.semibold)).foregroundStyle(BojiColor.textPrimary)
            Text(note).font(.subheadline).foregroundStyle(BojiColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var backfillButtons: some View {
        actionButtons(primary: ("手动补记", backfillDay), secondary: ("用训练包补记", openPackList), quietPrimary: true)
    }

    @ViewBuilder private var restContent: some View {
        if hasOngoingOrUnconfirmedWorkout {
            compactSummary("计划休息日", "这一天还有一场训练尚未确认。")
            actionButtons(primary: (hasEndedUnconfirmedWorkout ? "确认本次训练" : "继续训练", openCurrentSession), secondary: nil, launch: true)
        } else if isPast {
            compactSummary("计划休息日", "按计划休息，无需操作。")
            backfillButtons
        } else {
            let next = AdvanceRules217.dates(after: date, state: store.state).first
            let action = isToday ? "临时加练" : "安排训练"
            let create = isToday ? openWorkout : openPlan
            let heading = isToday ? "今天休息" : "计划休息日"
            if let next {
                let relative = ClubDates.calendar.isDateInTomorrow(next) ? "明天 " : ""
                let stamp = ClubDates.label(next, format: "M月d日")
                compactSummary(heading, "下一练 \(relative)\(stamp)  \(store.calendarDay217(next).focus)")
                actionButtons(primary: ("查看下次训练", { selectDate(next) }), secondary: (action, create))
            } else {
                compactSummary(heading, "后续暂无训练安排。")
                actionButtons(primary: (action, create), secondary: nil, quietPrimary: true)
            }
        }
    }

    private func openDayDetailFromList() {
        switch state {
        case .completed:
            if hasOngoingOrUnconfirmedWorkout { openCurrentSession() }
            else { (onOpenSummary ?? openWorkout)() }
        case .loggedOnly:
            if hasOngoingOrUnconfirmedWorkout { openCurrentSession() }
            else if day.hasConfirmedTraining || completedSetCount > 0 { (onOpenSummary ?? openWorkout)() }
            else if isPast { backfillDay() }
            else { openWorkout() }
        case .pastMissed:
            if hasOngoingOrUnconfirmedWorkout { openCurrentSession() }
            else { backfillDay() }
        case .todayPending:
            openCurrentSession()
        default:
            openWorkout()
        }
    }

    /// 方案 A：肌群双面热力图仪表 + 部位进度胶囊 + 动作示范缩略图横滑卡带（零冗长纯文字折叠）。
    @ViewBuilder private var exerciseList: some View {
        let entries = PlanCalendarDay.liveExercises(day)
        if !entries.isEmpty {
            let isFutureDay = ClubDates.isFuture(date)
            let totalSets = entries.reduce(0) { $0 + $1.sets.count }
            let doneSets = entries.reduce(0) { $0 + $1.sets.filter(\.validCompletion).count }
            let allComplete = !isFutureDay && totalSets > 0 && doneSets >= totalSets
            let progressRatio = totalSets > 0 ? min(1.0, Double(doneSets) / Double(totalSets)) : 0
            let completedHeat = B180MuscleHeatMap.sets(from: entries)
            let plannedHeat = Self.plannedMuscleSets(from: entries)
            let displayHeat = (!isFutureDay && !completedHeat.isEmpty) ? completedHeat : plannedHeat
            let heatTint: Color = allComplete ? BojiColor.emerald : BojiColor.timerAccent
            let breakdowns = Self.muscleBreakdowns(from: entries)

            VStack(alignment: .leading, spacing: 12) {
                // 上半区：肌群解剖热力图 + 总完成度环形仪表 + 部位胶囊（整块轻点直达训练/记录）
                Button {
                    openDayDetailFromList()
                } label: {
                    Group {
                        if summarySize.isAccessibilitySize {
                            VStack(alignment: .leading, spacing: 12) {
                                summaryHeroMetrics(
                                    isFutureDay: isFutureDay,
                                    doneSets: doneSets,
                                    totalSets: totalSets,
                                    allComplete: allComplete,
                                    progressRatio: progressRatio,
                                    entriesCount: entries.count,
                                    breakdowns: breakdowns
                                )
                            }
                        } else {
                            HStack(alignment: .center, spacing: 14) {
                                if !displayHeat.isEmpty {
                                    B180MuscleHeatMap(sets: displayHeat, tint: heatTint, showsBack: true, animated: false)
                                        .frame(width: 102, height: 84)
                                } else {
                                    ZStack {
                                        Circle()
                                            .stroke(BojiColor.textPrimary.opacity(0.08), lineWidth: 5)
                                        Circle()
                                            .trim(from: 0, to: isFutureDay ? 0.25 : progressRatio)
                                            .stroke(heatTint, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                                            .rotationEffect(.degrees(-90))
                                        Image(systemName: entries.allSatisfy(\.isCardioExercise) ? "figure.run" : "dumbbell.fill")
                                            .font(.system(size: 18, weight: .semibold))
                                            .foregroundStyle(heatTint)
                                    }
                                    .frame(width: 62, height: 62)
                                    .frame(width: 82)
                                }

                                summaryHeroMetrics(
                                    isFutureDay: isFutureDay,
                                    doneSets: doneSets,
                                    totalSets: totalSets,
                                    allComplete: allComplete,
                                    progressRatio: progressRatio,
                                    entriesCount: entries.count,
                                    breakdowns: breakdowns
                                )
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(BojiColor.subtleSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(BojiColor.borderHairline, lineWidth: 0.6)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .buttonStyle(BojiPressableButtonStyle(scale: 0.985))

                // 下半区：动作示范图横滑卡带（按外层卡片边距完整贴边出血，看图认动作，卡片高度恒定紧凑）
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 10) {
                        ForEach(entries) { exercise in
                            exerciseThumbTile(exercise, isFutureDay: isFutureDay)
                        }
                    }
                    .padding(.horizontal, BojiSpace.cardInset)
                    .padding(.vertical, 1)
                }
                .padding(.horizontal, -BojiSpace.cardInset)
            }
        }
    }

    private struct MusclePartProgress: Identifiable {
        let name: String
        let done: Int
        let total: Int
        var id: String { name }
        var isComplete: Bool { total > 0 && done >= total }
    }

    private static func plannedMuscleSets(from exercises: [Exercise]) -> [String: Int] {
        var result: [String: Int] = [:]
        for ex in exercises where !ex.isCardioExercise {
            let count = ex.sets.filter { $0.setKind != .warmup }.count
            let fallback = max(count, ex.sets.count)
            guard fallback > 0 else { continue }
            let key = ex.muscle.isEmpty ? "全身" : ex.muscle
            result[key, default: 0] += fallback
        }
        return result
    }

    private static func muscleBreakdowns(from exercises: [Exercise]) -> [MusclePartProgress] {
        var order: [String] = []
        var totals: [String: (done: Int, total: Int)] = [:]
        for ex in exercises {
            let raw = ex.isCardioExercise ? "有氧" : (ex.muscle.isEmpty ? "综合" : ex.muscle)
            let label = raw.split(whereSeparator: { "、,/ ".contains($0) }).first.map(String.init) ?? raw
            if totals[label] == nil { order.append(label) }
            let d = ex.sets.filter(\.validCompletion).count
            let t = ex.sets.count
            let cur = totals[label] ?? (0, 0)
            totals[label] = (cur.done + d, cur.total + t)
        }
        return order.map { key in
            let v = totals[key] ?? (0, 0)
            return MusclePartProgress(name: key, done: v.done, total: v.total)
        }
        .sorted { $0.total != $1.total ? $0.total > $1.total : $0.name < $1.name }
    }

    @ViewBuilder
    private func summaryHeroMetrics(
        isFutureDay: Bool,
        doneSets: Int,
        totalSets: Int,
        allComplete: Bool,
        progressRatio: Double,
        entriesCount: Int,
        breakdowns: [MusclePartProgress]
    ) -> some View {
        let accent: Color = allComplete ? BojiColor.emerald : BojiColor.timerAccent
        let percent = Int((progressRatio * 100).rounded())

        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center, spacing: 10) {
                if !isFutureDay {
                    ZStack {
                        Circle()
                            .stroke(BojiColor.textPrimary.opacity(0.09), lineWidth: 3.5)
                        Circle()
                            .trim(from: 0, to: progressRatio)
                            .stroke(accent, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        if allComplete {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(BojiColor.emerald)
                        } else {
                            Text("\(percent)%")
                                .font(.system(size: 9.5, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(BojiColor.textPrimary)
                                .minimumScaleFactor(0.75)
                        }
                    }
                    .frame(width: 34, height: 34)
                }

                VStack(alignment: .leading, spacing: 2) {
                    if isFutureDay {
                        HStack(alignment: .firstTextBaseline, spacing: 3) {
                            Text("计划 \(totalSets)")
                                .font(.system(size: 20, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(BojiColor.textPrimary)
                            Text("组")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                        Text("共 \(entriesCount) 个动作，覆盖 \(max(1, breakdowns.count)) 个部位")
                            .font(.caption2)
                            .foregroundStyle(BojiColor.textSecondary)
                            .lineLimit(1)
                    } else {
                        HStack(alignment: .firstTextBaseline, spacing: 2) {
                            Text("\(doneSets)")
                                .font(.system(size: 21, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(allComplete ? BojiColor.emerald : BojiColor.textPrimary)
                                .contentTransition(.numericText())
                            Text("/\(totalSets) 组")
                                .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                        Text(allComplete ? "本场目标已全部达成" : (doneSets > 0 ? "进行中，轻点查看全部动作" : "准备就绪，按肌群依次开练"))
                            .font(.caption2)
                            .foregroundStyle(allComplete ? BojiColor.emerald : BojiColor.textSecondary)
                            .lineLimit(1)
                    }
                }
            }

            if !breakdowns.isEmpty {
                let visibleParts = Array(breakdowns.prefix(3))
                let extraParts = max(0, breakdowns.count - visibleParts.count)
                HStack(spacing: 6) {
                    ForEach(visibleParts) { part in
                        let dotColor: Color = (!isFutureDay && part.isComplete) ? BojiColor.emerald : BojiColor.timerAccent
                        HStack(spacing: 4) {
                            Circle()
                                .fill(dotColor)
                                .frame(width: 5, height: 5)
                            Text(isFutureDay ? "\(part.name) \(part.total)组" : "\(part.name) \(part.done)/\(part.total)")
                                .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(BojiColor.textPrimary)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(BojiColor.cardSurface, in: Capsule())
                        .overlay(Capsule().strokeBorder(BojiColor.borderHairline, lineWidth: 0.5))
                    }
                    if extraParts > 0 {
                        Text("+\(extraParts)")
                            .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(BojiColor.textSecondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 4)
                            .background(BojiColor.cardSurface, in: Capsule())
                            .overlay(Capsule().strokeBorder(BojiColor.borderHairline, lineWidth: 0.5))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func exerciseThumbTile(_ exercise: Exercise, isFutureDay: Bool) -> some View {
        let total = exercise.sets.count
        let actual = exercise.sets.filter(\.validCompletion).count
        let complete = !isFutureDay && total > 0 && actual >= total
        let ratio = total > 0 ? min(1.0, Double(actual) / Double(total)) : 0
        let barColor: Color = complete ? BojiColor.emerald : BojiColor.timerAccent

        return Button {
            openDayDetailFromList()
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .topTrailing) {
                    PlanSummaryExerciseThumb219(exercise: exercise)
                        .frame(width: 108, height: 76)
                        .background(Color.white)
                        .clipped()

                    Group {
                        if complete {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(BojiColor.emerald)
                                .background(Circle().fill(Color.white).padding(1.5))
                        } else if !isFutureDay && actual > 0 {
                            ZStack {
                                Circle().fill(Color.white.opacity(0.92))
                                Circle().stroke(BojiColor.timerAccent.opacity(0.22), lineWidth: 2)
                                Circle()
                                    .trim(from: 0, to: ratio)
                                    .stroke(BojiColor.timerAccent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                                    .rotationEffect(.degrees(-90))
                            }
                            .frame(width: 16, height: 16)
                        }
                    }
                    .padding(6)
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text(exercise.displayName)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .lineLimit(1)

                    HStack(spacing: 5) {
                        GeometryReader { barGeo in
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(BojiColor.textPrimary.opacity(0.08))
                                Capsule()
                                    .fill(barColor)
                                    .frame(width: max(isFutureDay ? 0 : (actual > 0 ? 4 : 0), barGeo.size.width * (isFutureDay ? 0 : ratio)))
                            }
                        }
                        .frame(height: 3.5)

                        Text(isFutureDay ? "\(total)组" : "\(actual)/\(total)")
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(complete ? BojiColor.emerald : BojiColor.textSecondary)
                            .fixedSize()
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 8)
                .frame(width: 108, alignment: .leading)
            }
            .background(BojiColor.subtleSurface)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(complete ? BojiColor.emerald.opacity(0.38) : BojiColor.borderHairline, lineWidth: complete ? 0.9 : 0.6)
            )
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(BojiPressableButtonStyle(scale: 0.96))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(exercise.displayName)，" + (isFutureDay ? "\(total) 组" : "已完成 \(actual) / \(total) 组"))
    }

    // MARK: BUILD169：「调整安排」改为按意图分的菜单
    // 原来只能「换日期」，页面还满是「计划周期：… → 未归属」这类术语。用户更常见的是：
    // 改今天的动作、今天休息（后面顺延 / 直接跳过）、换到另一天。
    private var dayWord: String { ClubDates.calendar.isDateInToday(date) ? "今天" : "这天" }

    private var adjustIntentMenu: some View {
        // BUILD214 #8：菜单只写「会发生什么」。原来「改今天的动作或组数」和「修改今日训练」意思重复，
        // 「今天休息」分组下面挂两个长句，用户分不清。
        Menu {
            Button { if let onAdjustDay { onAdjustDay() } else { openWorkout() } } label: {
                Label("调整动作和组数", systemImage: "pencil")
            }
            if day.trainingLog.exercises.filter({ !$0.sets.contains(where: \.validCompletion) }).count >= 2 {
                Button { showPartial = true } label: {
                    Label("只练其中几个", systemImage: "checklist")
                }
            }
            if canEditRest {
                Section {
                    Button(action: onRest) {
                        Label("改为休息日", systemImage: "moon.zzz")
                    }
                    Button {
                        if let onShiftFromDay { onShiftFromDay(date) } else { shiftRestRoute = ShiftRestRoute(moves: restAndShiftMoves) }
                    } label: {
                        Label("休息，后面往后推一天", systemImage: "arrow.right.to.line")
                    }
                    .disabled(restAndShiftMoves.isEmpty)
                }
            }
            Button(action: onMove) {
                Label("换到别的日子", systemImage: "calendar")
            }
            // BUILD216：今天或未来已有安排时，也允许直接「提前练后面的课」（把后续某天挪到当天并自动顺延原安排或对调）。
            if !isPast, !hasOngoingOrUnconfirmedWorkout, hasFutureAdvanceCandidate,
               (isToday ? AdvanceRules217.canReceiveToday(store.state) : !WorkoutEditing.isProtected(day)) {
                Button(action: onAdvance) {
                    Label(isToday ? "提前到今天" : "调整训练顺序", systemImage: "arrow.uturn.left")
                }
            }
            if !ClubDates.isFuture(date) {
                Button {
                    BojiHaptics.selection()
                    showHealthImport = true
                } label: {
                    Label("从 Apple 健康导入其他运动", systemImage: "figure.outdoor.cycle")
                }
            }
            // BUILD170：原来右侧「⋯」里的操作并进「调整」，同一行不再出现两个都叫“改”的入口。
            // BUILD214：没练完时「调整动作和组数」已经能改，「重新编辑」只在练完以后出现。
            if (canModifyTraining && state == .completed) || hasRecordsOrPlan || liveSessions.count >= 2 {
                Section {
                    if canModifyTraining && liveSessions.count >= 2 {
                        Picker("场次", selection: sessionSelection) {
                            ForEach(liveSessions) { session in
                                Text(sessionClock(session.id)).tag(session.id)
                            }
                        }
                    }
                    if canModifyTraining && state == .completed {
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
            if summarySize >= .xxLarge {
                Label("调整", systemImage: "slider.horizontal.3")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .foregroundStyle(BojiColor.textPrimary)
                    .modifier(DayDockSurface(prominent: false, accent: BojiColor.actionBlue))
                    .contentShape(Capsule())
            } else {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .frame(width: 46, height: 46)
                    .modifier(DayDockCircleSurface())
                    .contentShape(Circle())
            }
        }
        .accessibilityLabel("调整\(dayWord)的训练")
    }

    private var hasFutureAdvanceCandidate: Bool {
        !AdvanceRules217.dates(after: date, state: store.state).isEmpty
    }

    /// 从这一天起 14 天内可移动的安排，整体往后挪一天（冲突由顺延页按原规则处理）。
    private var restAndShiftMoves: [(String, String)] {
        let calendar = ClubDates.calendar
        let start = calendar.startOfDay(for: date)
        guard let end = calendar.date(byAdding: .day, value: 14, to: start) else { return [] }
        // BUILD214 #9：原来可移动日期只算「今天以后」，从今天发起「休息，后面往后推」时今天自己的训练不动，
        // 后面都推了一天、今天的训练却还在原地。
        return ClubShiftRules.movableDates(state: store.state, includeToday: true)
            .filter { $0 >= start && $0 <= end }
            .sorted()
            .compactMap { source in
                calendar.date(byAdding: .day, value: 1, to: source).map { (ClubDates.key(source), ClubDates.key($0)) }
            }
    }

    private func actionButtons(primary: (String, () -> Void), secondary: (String, () -> Void)?,
                               adjustMenu: Bool = false, quietPrimary: Bool = false, launch: Bool = false,
                               primarySymbol: String? = nil, secondarySymbol: String? = nil) -> some View {
        let stacked = summarySize >= .xxLarge
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        let compact = !stacked && secondary != nil && adjustMenu
        return layout {
            Button {
                BojiHaptics.tick()
                primary.1()
            } label: {
                HStack(spacing: 6) {
                    if let primarySymbol {
                        Image(systemName: primarySymbol)
                            .font(.system(size: 13, weight: .bold))
                    }
                    Text(primary.0)
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(stacked ? nil : 1)
                        .minimumScaleFactor(0.82)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, compact ? 12 : 16)
                .frame(maxWidth: .infinity, minHeight: 46)
                .foregroundStyle(quietPrimary ? BojiColor.textPrimary : BojiColor.invertedInk)
                .modifier(DayDockSurface(prominent: !quietPrimary, accent: launch ? BojiColor.emerald : BojiColor.actionBlue))
                .contentShape(Capsule())
            }
            .buttonStyle(.bojiTap)

            if let secondary {
                Button {
                    BojiHaptics.tick()
                    secondary.1()
                } label: {
                    HStack(spacing: 5) {
                        if let secondarySymbol {
                            Image(systemName: secondarySymbol)
                                .font(.system(size: 13, weight: .semibold))
                        }
                        Text(secondary.0)
                            .font(.system(size: 15, weight: .semibold))
                            .lineLimit(stacked ? nil : 1)
                            .minimumScaleFactor(0.8)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.horizontal, compact ? 12 : 16)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .foregroundStyle(BojiColor.textPrimary)
                    .modifier(DayDockSurface(prominent: false, accent: BojiColor.actionBlue))
                    .contentShape(Capsule())
                }
                .buttonStyle(.bojiTap)
            }
            if adjustMenu {
                if stacked {
                    adjustIntentMenu.frame(maxWidth: .infinity)
                } else {
                    adjustIntentMenu
                }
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
                        if canEditRest { Button(action: onRest) { Label("改为休息日", systemImage: "moon.zzz") } }
                    }
                    if canDeleteTraining {
                        Section {
                            Button(role: .destructive) { confirmDelete = true } label: { Label(deleteTitle, systemImage: "trash") }
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .frame(width: 46, height: 46)
                        .modifier(DayDockCircleSurface())
                        .contentShape(Circle())
                }
                .accessibilityLabel("更多操作")
                .accessibilityIdentifier("training-day-more")
            }
        }
        .clubGlassGroup(spacing: 8)
    }

    private var isToday: Bool { ClubDates.calendar.isDateInToday(date) }
    private var modifyTitle: String {
        if state == .completed { return "重新编辑已完成的训练" }
        return isPast ? "补记这天的训练" : "调整动作和组数"
    }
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
        case .futurePlanned: if let onAdjustDay { onAdjustDay() } else { onMove() }
        case .completed: confirmModify = true
        default:
            // BUILD214：过去没开始的日子不进训练页（那里只在今天计时），改走补记。
            if isPast && !hasOngoingOrUnconfirmedWorkout { backfill() } else { openWorkout() }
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

private struct DayDockSurface: ViewModifier {
    let prominent: Bool
    let accent: Color
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    @ViewBuilder func body(content: Content) -> some View {
        if prominent {
            content.bojiProminentGlass(tint: accent, in: Capsule(), interactive: true)
        } else if #available(iOS 26.0, *), !reduceTransparency, contrast != .increased {
            content.glassEffect(.regular.interactive(), in: Capsule())
        } else {
            content
                .background(Color.primary.opacity(0.06), in: Capsule())
                .overlay(Capsule().strokeBorder(BojiColor.outline, lineWidth: 0.5).allowsHitTesting(false))
        }
    }
}

private struct DayDockCircleSurface: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26.0, *), !reduceTransparency, contrast != .increased {
            content.glassEffect(.regular.interactive(), in: Circle())
        } else {
            content
                .background(Color.primary.opacity(0.06), in: Circle())
                .overlay(Circle().strokeBorder(BojiColor.outline, lineWidth: 0.5).allowsHitTesting(false))
        }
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
                    Text("勾选要练的动作")
                } footer: {
                    Text("没勾选的会从这天去掉，其他日子不变。")
                }
                if let error {
                    Section { Text(error).font(.footnote).foregroundStyle(.red) }
                }
            }
            .clubSettingsListChrome()
            .navigationTitle("只练其中几个")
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

/// BUILD219：训练日卡片横滑动作卡的示范缩略图（优先用记录自带图，缺失时按动作 ID / 名称从本机或远端词库补齐）。
private struct PlanSummaryExerciseThumb219: View {
    let exercise: Exercise
    @State private var resolved: String?

    var body: some View {
        BojiThumbImage(
            urlString: ExerciseMediaPolicy.thirdPartyDemoEnabled ? (resolved ?? exercise.imageURL) : nil,
            fallback: exercise.displayName,
            isCardio: exercise.isCardioExercise
        )
        .task(id: "\(exercise.customExerciseID?.uuidString ?? "")|\(exercise.libraryID ?? "")|\(exercise.displayName)") {
            guard exercise.customExerciseID == nil, ExerciseMediaPolicy.thirdPartyDemoEnabled else {
                resolved = nil
                return
            }
            if let existing = exercise.imageURL, !existing.isEmpty {
                resolved = existing
                return
            }
            resolved = nil
            let fetched = await ExerciseMediaRepository.shared.thumbnail(for: exercise)
            guard !Task.isCancelled else { return }
            resolved = fetched
        }
    }
}

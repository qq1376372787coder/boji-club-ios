import SwiftUI

enum ReportLibraryKind: String, CaseIterable, Hashable { case all = "全部", daily = "日报", weekly = "周报", workout = "训练记录", phase = "周期报告" }

enum ReportLibraryEntry: Identifiable {
    case daily(AILocalJob), weekly(WeeklyReview), followup(AILocalJob), phase(PhaseReport)

    @MainActor
    static func collect(ai: AIService, weekly: WeeklyReviewService, store: AppStore) -> [ReportLibraryEntry] {
        let deleted = Set(store.state.deletedAIJobIDs ?? [])
        let daily = ReportHistory.latestPerDay(ReportHistory.visible(ai.jobs, dateKey: nil, deleted: deleted))
        let reviews = WeeklyVersions.visible(days: store.state.days, local: weekly.reviews, deletedJobIDs: deleted)
            .filter { $0.result != nil }
        let followups = ClubAutomaticReports.items(ai.jobs, deleted: deleted).filter { $0.status == "succeeded" }
        var seenWindows = Set<String>()
        let phases = store.phaseReports().filter { seenWindows.insert($0.start + "~" + $0.end).inserted }
        return (daily.map(ReportLibraryEntry.daily) + reviews.map(ReportLibraryEntry.weekly) + followups.map(ReportLibraryEntry.followup) + phases.map(ReportLibraryEntry.phase)).sorted {
            $0.date == $1.date ? ($0.created == $1.created ? $0.id > $1.id : $0.created > $1.created) : $0.date > $1.date
        }
    }
    var id: String {
        switch self { case .daily(let job): return "daily/" + job.id
        case .weekly(let review): return "weekly/" + review.id.uuidString; case .followup(let job): return "followup/" + job.id
        case .phase(let report): return report.id }
    }
    var date: String {
        switch self { case .daily(let job): return job.request.date; case .weekly(let review): return review.date; case .followup(let job): return job.request.date
        case .phase(let report): return report.end }
    }
    var created: Date {
        switch self { case .daily(let job): return job.created; case .weekly(let review): return review.updatedAt; case .followup(let job): return job.created
        case .phase(let report): return report.generatedAt }
    }
    var summary: String {
        switch self { case .daily(let job): return job.result?.summary ?? ""; case .weekly(let review): return review.result?.summary ?? ""; case .followup(let job): return job.result?.coach?.answer ?? ""
        case .phase(let report): return report.summary }
    }
}

struct ReportLibraryView: View {
    var embedded: Bool = false
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var ai: AIService
    @EnvironmentObject private var weekly: WeeklyReviewService
    @EnvironmentObject private var automation: ClubAutomationService
    @EnvironmentObject private var account: AccountService
    @Environment(\.dismiss) private var dismiss
    @State private var kind: ReportLibraryKind
    @State private var filteringDate = false
    @State private var selectedDate = Date()
    @State private var ownerID: Int?
    @State private var phaseBusy = false
    @State private var phaseError: String?
    @State private var phaseSuccessText: String?
    @State private var showDatePicker = false
    @State private var pendingDelete: ReportLibraryEntry?
    @State private var headerRoute: HeaderRoute?

    /// 顶部卡片的跳转目标。顶部区域是列表里的一行，行内不能嵌 NavigationLink（会把整行变成一个链接），
    /// 所以用按钮 + navigationDestination。
    private struct HeaderRoute: Hashable {
        enum Target { case entry(ReportLibraryEntry), daily(String), weekly(String) }
        let id = UUID()
        let target: Target
        static func == (a: HeaderRoute, b: HeaderRoute) -> Bool { a.id == b.id }
        func hash(into hasher: inout Hasher) { hasher.combine(id) }
    }

    @ViewBuilder private func headerDestination(_ route: HeaderRoute) -> some View {
        switch route.target {
        case .entry(let entry): destination(entry)
        case .daily(let key): DailyReportPage(dateKey: key)
        case .weekly(let key): WeeklyReportPage(weekEndingKey: key)
        }
    }

    init(initialKind: ReportLibraryKind = .all, embedded: Bool = false) {
        self.embedded = embedded
        _kind = State(initialValue: initialKind)
    }

    private var primaryTabs: [ReportLibraryKind] {
        [.all, .daily, .weekly, .phase]
    }

    private var allEntries: [ReportLibraryEntry] {
        ReportLibraryEntry.collect(ai: ai, weekly: weekly, store: store)
    }

    private var entries: [ReportLibraryEntry] {
        let key = ClubDates.key(selectedDate)
        return allEntries.filter { entry in
            switch entry {
            case .daily(let job):
                return (kind == .all || kind == .daily) && (!filteringDate || job.request.date == key)
            case .weekly(let review):
                let start = review.cycle?.start ?? ClubDates.key(ClubDates.calendar.date(byAdding: .day, value: -6, to: ClubDates.date(fromKey: review.date) ?? selectedDate) ?? selectedDate)
                return (kind == .all || kind == .weekly) && (!filteringDate || (start <= key && key <= review.date))
            case .followup(let job):
                let weekly = job.result?.coach?.purpose == "weekly"
                let start = weekly ? ClubDates.key(ClubDates.calendar.date(byAdding: .day, value: -6, to: ClubDates.date(fromKey: job.request.date) ?? selectedDate) ?? selectedDate) : job.request.date
                return (kind == .all || kind == (weekly ? .weekly : .workout)) && (!filteringDate || (start <= key && key <= job.request.date))
            case .phase(let report):
                return (kind == .all || kind == .phase) && (!filteringDate || (report.start <= key && key <= report.end))
            }
        }
    }

    private var phaseWindowStats: (startKey: String, endKey: String, coveredDays: Int, workoutDays: Int, mealDays: Int, weightDays: Int) {
        let calendar = ClubDates.calendar
        let end = calendar.startOfDay(for: Date())
        let start = calendar.date(byAdding: .day, value: -(PhaseReportRules.minimumDays - 1), to: end) ?? end
        var covered = 0
        var workouts = 0
        var meals = 0
        var weights = 0
        for offset in 0..<PhaseReportRules.minimumDays {
            guard let d = calendar.date(byAdding: .day, value: offset, to: start) else { continue }
            let log = store.log(for: d)
            let hasWorkout = log.hasConfirmedTraining && log.confirmedCompletedSets > 0
            let hasMeal = !log.meals.isEmpty
            let hasWeight = log.bodyWeight != nil
            if hasWorkout || hasMeal || hasWeight { covered += 1 }
            if hasWorkout { workouts += 1 }
            if hasMeal { meals += 1 }
            if hasWeight { weights += 1 }
        }
        return (ClubDates.key(start), ClubDates.key(end), covered, workouts, meals, weights)
    }

    // BUILD183 #18：重做成「按周的时间线」，少方块、按时间排好。
    // · 按报告「覆盖的时间段」归到周（周一到周日）：日报按当天；周报按它覆盖那一周；28 天回顾挂在它结束的那一周。
    // · 周内：这一周的周报固定第一行（宽行，带 7 天评分小柱），日报按日期倒序，最后是训练记录和 28 天回顾。
    // · 同一周的自动周报（followup）和 WeeklyReview 按时间窗口去重，只留一条（较新的那份）。
    // · 删掉「最新」大卡、「快速生成与更新」三个方块和两周日期条：今天的日报没生成时，本周第一行就是「今晚 22:00 生成 · 现在生成」；
    //   日期条换成右上角的日历按钮（跳到那一周）。左滑分享 / 删除、长按菜单都保留。
    @State private var jumpWeek: String?

    private struct WeekGroup: Identifiable {
        let start: Date
        var weekly: [ReportLibraryEntry] = []
        var daily: [ReportLibraryEntry] = []
        var others: [ReportLibraryEntry] = []
        var phases: [ReportLibraryEntry] = []
        var id: String { ClubDates.key(start) }
        var all: [ReportLibraryEntry] { weekly + daily + others + phases }
    }

    private static func weekStart(_ date: Date) -> Date {
        var calendar = ClubDates.calendar
        calendar.firstWeekday = 2
        return calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
    }

    /// 报告覆盖时间段的最后一天（决定归到哪一周）。
    private func coverageEnd(_ entry: ReportLibraryEntry) -> Date? {
        switch entry {
        case .daily(let job): return ClubDates.date(fromKey: job.request.date)
        case .weekly(let review): return ClubDates.date(fromKey: review.cycle?.end ?? review.date)
        case .followup(let job): return ClubDates.date(fromKey: job.request.date)
        case .phase(let report): return ClubDates.date(fromKey: report.end)
        }
    }

    private func isWeekly(_ entry: ReportLibraryEntry) -> Bool {
        switch entry {
        case .weekly: return true
        case .followup(let job): return job.result?.coach?.purpose == "weekly"
        default: return false
        }
    }

    private var weekGroups: [WeekGroup] {
        var groups: [String: WeekGroup] = [:]
        var seenWeeklyWindows: [String: ReportLibraryEntry] = [:]
        for entry in entries {
            guard let end = coverageEnd(entry) else { continue }
            let start = Self.weekStart(end)
            let key = ClubDates.key(start)
            var group = groups[key] ?? WeekGroup(start: start)
            if isWeekly(entry) {
                // 同一周只留一份周报：WeeklyReview 和自动周报去重，留较新的。
                if let existing = seenWeeklyWindows[key] {
                    if entry.created > existing.created {
                        group.weekly = [entry]
                        seenWeeklyWindows[key] = entry
                    }
                } else {
                    group.weekly = [entry]
                    seenWeeklyWindows[key] = entry
                }
            } else {
                switch entry {
                case .daily: group.daily.append(entry)
                case .phase: group.phases.append(entry)
                default: group.others.append(entry)
                }
            }
            groups[key] = group
        }
        // 本周一定要有一组（今天的日报还没生成时也要有「今晚生成」那一行）。
        let thisWeek = Self.weekStart(Date())
        if kind != .weekly, groups[ClubDates.key(thisWeek)] == nil { groups[ClubDates.key(thisWeek)] = WeekGroup(start: thisWeek) }
        return groups.values
            .map { group in
                var g = group
                g.daily.sort { $0.date == $1.date ? $0.created > $1.created : $0.date > $1.date }
                g.others.sort { $0.created > $1.created }
                return g
            }
            .sorted { $0.start > $1.start }
    }

    private func weekTitle(_ start: Date) -> String {
        let calendar = ClubDates.calendar
        let end = calendar.date(byAdding: .day, value: 6, to: start) ?? start
        let range = ClubDates.label(start, format: "M.d") + "–" + ClubDates.label(end, format: "M.d")
        let thisWeek = Self.weekStart(Date())
        if calendar.isDate(start, inSameDayAs: thisWeek) { return "本周  " + range }
        if let last = calendar.date(byAdding: .day, value: -7, to: thisWeek), calendar.isDate(start, inSameDayAs: last) { return "上周  " + range }
        return range
    }

    var body: some View {
        // BUILD195 #9：全部报告 = 报刊架。开关关掉时回到原来的分组列表。
        if BojiRedesign194.enabled { newsstand } else { legacyBody }
    }

    private var legacyBody: some View {
        ScrollViewReader { proxy in
        List {
            Section {
                HStack(alignment: .firstTextBaseline) {
                    Text("全部报告")
                        .font(.system(size: 28, weight: .heavy))
                        .foregroundStyle(BojiColor.textPrimary)
                    Spacer(minLength: 8)
                    Picker("报告类型", selection: Binding(
                        get: { kind == .daily || kind == .weekly ? kind : .all },
                        set: { value in withAnimation(.bojiSnappy) { kind = value } }
                    )) {
                        Text("全部").tag(ReportLibraryKind.all)
                        Text("日报").tag(ReportLibraryKind.daily)
                        Text("周报").tag(ReportLibraryKind.weekly)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 168)
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                if !ai.routingConsentGranted {
                    FeatureAuthorizationNotice(topic: .cloudAI, detail: "云端 AI 已关闭，日报和周报暂停生成。")
                        .listRowBackground(BojiColor.cardSurface)
                }
                if ai.hasMoreTaskHistory {
                    Text("历史报告正在同步恢复中…")
                        .font(.caption)
                        .foregroundStyle(BojiColor.textSecondary)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
                if allEntries.isEmpty {
                    emptyState
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            }
            ForEach(weekGroups) { group in
                Section {
                    let isThisWeek = ClubDates.calendar.isDate(group.start, inSameDayAs: Self.weekStart(Date()))
                    // 上一周的周报还没生成：这一周第一行就是「周一 xx 生成」。
                    if group.weekly.isEmpty, kind != .daily, isLastWeek(group.start) {
                        pendingWeeklyRow
                    }
                    ForEach(group.weekly) { entry in entryRow(entry, wide: true) }
                    if isThisWeek, kind != .weekly, !hasTodayDaily(group) {
                        pendingDailyRow
                    }
                    ForEach(group.daily) { entry in entryRow(entry, wide: false) }
                    ForEach(group.others) { entry in entryRow(entry, wide: false) }
                    ForEach(group.phases) { entry in entryRow(entry, wide: false) }
                    if isThisWeek, kind == .all { phaseGenerateRow }
                } header: {
                    Text(weekTitle(group.start))
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .foregroundStyle(BojiColor.textSecondary)
                        .textCase(nil)
                }
                .id(group.id)
            }
        }
        .listStyle(.insetGrouped)
        .bojiSectionSpacing(ListMetrics.cardSpacing)
        .bojiMargins(.horizontal, ListMetrics.cardHorizontalMargin)
        .environment(\.defaultMinListRowHeight, 52)
        .scrollContentBackground(.hidden)
        .background(BojiColor.pageBackground.ignoresSafeArea())
        .refreshable {
            _ = await store.syncNow()
            ai.resume()
        }
        .bojiOnChange(of: jumpWeek) { _, key in
            guard let key else { return }
            withAnimation(.smooth(duration: 0.35)) { proxy.scrollTo(key, anchor: .top) }
            jumpWeek = nil
        }
        .bojiDestination(item: $headerRoute) { route in
            headerDestination(route)
        }
        .confirmationDialog("删除这份报告？", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }), titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                if let entry = pendingDelete { delete(entry) }
                pendingDelete = nil
            }
            Button("取消", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("删除后不会再出现在这里，原始训练和饮食记录不受影响。")
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    BojiHaptics.selection()
                    showDatePicker = true
                } label: {
                    Image(systemName: "calendar")
                        .foregroundStyle(BojiColor.textPrimary)
                }
                .accessibilityLabel("跳到某一天")
            }
        }
        .sheet(isPresented: $showDatePicker) {
            NavigationStack {
                VStack(spacing: 0) {
                    DatePicker("选择日期", selection: $selectedDate, in: ...Date(), displayedComponents: .date)
                        .datePickerStyle(.graphical)
                        .padding(.horizontal, ListMetrics.horizontalPadding)
                    Spacer(minLength: 0)
                }
                .navigationTitle("跳到某一天")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { showDatePicker = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("跳过去") {
                            showDatePicker = false
                            let key = ClubDates.key(Self.weekStart(selectedDate))
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { jumpWeek = key }
                        }
                        .fontWeight(.semibold)
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
        .onAppear { if ownerID == nil { ownerID = store.editingAccountID } }
        .bojiOnChange(of: store.editingAccountID) { _, id in if id != ownerID { dismiss() } }
        }
    }

    private func isLastWeek(_ start: Date) -> Bool {
        let calendar = ClubDates.calendar
        guard let last = calendar.date(byAdding: .day, value: -7, to: Self.weekStart(Date())) else { return false }
        return calendar.isDate(start, inSameDayAs: last)
    }

    private func hasTodayDaily(_ group: WeekGroup) -> Bool {
        let key = ClubDates.key(Date())
        return group.daily.contains { $0.date == key }
    }

    // MARK: 一行一份

    private func score(_ entry: ReportLibraryEntry) -> Int? {
        switch entry {
        case .daily(let job), .followup(let job): return job.result?.score.map { max(0, min(100, $0)) }
        case .weekly, .phase: return nil
        }
    }

    private func headline(_ entry: ReportLibraryEntry) -> String {
        let raw = entry.summary
        let first = raw.split(whereSeparator: { "。！？\n".contains($0) }).first.map(String.init) ?? raw
        let trimmed = first.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? label(entry) : trimmed
    }

    private func shortDate(_ key: String) -> String {
        guard let date = ClubDates.date(fromKey: key) else { return key }
        let calendar = ClubDates.calendar
        return "\(calendar.component(.month, from: date))/\(calendar.component(.day, from: date)) 周\(Self.weekdayShort(date))"
    }

    @ViewBuilder
    private func entryRow(_ entry: ReportLibraryEntry, wide: Bool) -> some View {
        NavigationLink {
            destination(entry)
        } label: {
            if wide { weeklyWideRow(entry) } else { timelineRow(entry) }
        }
        .listRowBackground(BojiColor.cardSurface)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if canDelete(entry) {
                Button(role: .destructive) {
                    pendingDelete = entry
                } label: { Label("删除", systemImage: "trash") }
            }
            Button {
                shareText(entry)
            } label: { Label("分享", systemImage: "square.and.arrow.up") }
            .tint(BojiColor.inkPrimary)
        }
        .contextMenu {
            Button {
                UIPasteboard.general.string = plainText(entry)
                BojiHaptics.success()
            } label: { Label("复制文字", systemImage: "doc.on.doc") }
            Button {
                shareText(entry)
            } label: { Label("分享", systemImage: "square.and.arrow.up") }
            if canDelete(entry) {
                Button(role: .destructive) {
                    pendingDelete = entry
                } label: { Label("删除", systemImage: "trash") }
            }
        }
    }

    /// ● 11/25 周三  86  推力日，卧推破纪录
    private func timelineRow(_ entry: ReportLibraryEntry) -> some View {
        let value = score(entry)
        let isPhase: Bool = { if case .phase = entry { return true }; return false }()
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Circle()
                .fill(B183ScoreRing.tint(value))
                .frame(width: 7, height: 7)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
            if isPhase {
                Text(entryTitleFriendly(entry))
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                    .foregroundStyle(BojiColor.textTertiary)
                    .frame(width: 92, alignment: .leading)
                Text("28 天回顾")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
            } else {
                Text(shortDate(entry.date))
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                    .foregroundStyle(BojiColor.textTertiary)
                    .frame(width: 78, alignment: .leading)
                Text(value.map(String.init) ?? "—")
                    .font(.system(size: 17, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(value == nil ? BojiColor.textTertiary : BojiColor.textPrimary)
                    .frame(width: 30, alignment: .leading)
                Text(label(entry) == "日报" ? headline(entry) : label(entry) + "  " + headline(entry))
                    .font(.system(size: 15))
                    .foregroundStyle(BojiColor.textPrimary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if let badge = statusBadge(entry) {
                Text(badge.text)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(badge.color)
            }
        }
        .frame(minHeight: 48)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// 每周第一行固定放这一周的周报：「周报 82」+ 7 天评分小柱 + 两个事实。
    private func weeklyWideRow(_ entry: ReportLibraryEntry) -> some View {
        let start: Date = {
            if case .weekly(let review) = entry, let key = review.cycle?.start, let d = ClubDates.date(fromKey: key) { return d }
            let end = coverageEnd(entry) ?? Date()
            return ClubDates.calendar.date(byAdding: .day, value: -6, to: end) ?? end
        }()
        let days = (0..<7).compactMap { ClubDates.calendar.date(byAdding: .day, value: $0, to: start) }
        let deleted = Set(store.state.deletedAIJobIDs ?? [])
        let scores = days.map { ReportHistory.visible(ai.jobs, dateKey: ClubDates.key($0), deleted: deleted).first?.result?.score }
        let logs = days.map { store.log(for: $0) }
        let trained = logs.filter { $0.hasConfirmedTraining && $0.confirmedCompletedSets > 0 }.count
        let fed = logs.filter(\.mealsComplete).count
        let value = score(entry)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("周报")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(BojiColor.textPrimary)
                if let value {
                    Text("\(value)")
                        .font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(BojiColor.textPrimary)
                }
                Spacer()
                if let badge = statusBadge(entry) {
                    Text(badge.text).font(.system(size: 11, weight: .semibold)).foregroundStyle(badge.color)
                }
            }
            HStack(alignment: .bottom, spacing: 12) {
                B183WeekScoreBars(scores: scores)
                    .frame(width: 84, height: 22)
                Text("练 \(trained) 天  饮食记全 \(fed) 天")
                    .font(.system(size: 13))
                    .foregroundStyle(BojiColor.textSecondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// 今天的日报还没生成：「今晚 22:00 生成 · 现在生成」，点进日报页（可以在那里生成）。
    private var pendingDailyRow: some View {
        Button {
            BojiHaptics.tick()
            headerRoute = HeaderRoute(target: .daily(ClubDates.key(Date())))
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Circle().strokeBorder(BojiColor.textTertiary, lineWidth: 1).frame(width: 7, height: 7)
                Text(shortDate(ClubDates.key(Date())))
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                    .foregroundStyle(BojiColor.textTertiary)
                    .frame(width: 78, alignment: .leading)
                Text("—")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(BojiColor.textTertiary)
                    .frame(width: 30, alignment: .leading)
                Text(pendingDailyHeadline)
                    .font(.system(size: 15))
                    .foregroundStyle(BojiColor.textSecondary)
                Spacer(minLength: 0)
                Text(ai.routingConsentGranted ? "现在生成" : "查看日报")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(BojiColor.cardSurface)
    }

    private var pendingWeeklyRow: some View {
        Button {
            BojiHaptics.tick()
            headerRoute = HeaderRoute(target: .weekly(ClubDates.key(WeeklyReportWindow.previous().end)))
        } label: {
            HStack {
                Text("周报")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(BojiColor.textPrimary)
                Text(readiness.trainingReady ? "还没生成" : "已练 \(readiness.trainingDays)/\(readiness.neededTrainingDays) 天")
                    .font(.system(size: 13))
                    .foregroundStyle(BojiColor.textSecondary)
                Spacer()
                Text(readiness.trainingReady && ai.routingConsentGranted ? "现在生成" : "查看进度")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(BojiColor.cardSurface)
    }

    /// 本周最后一行：近 28 天回顾（覆盖够 7 天才能生成）。
    @ViewBuilder
    private var phaseGenerateRow: some View {
        let stats = phaseWindowStats
        Button {
            BojiHaptics.medium()
            generatePhaseReport()
        } label: {
            HStack(spacing: 10) {
                Text("28 天回顾")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                Text("覆盖 \(stats.coveredDays)/28 天")
                    .font(.system(size: 13).monospacedDigit())
                    .foregroundStyle(BojiColor.textTertiary)
                Spacer()
                if phaseBusy {
                    ProgressView().controlSize(.small)
                } else {
                    Text(stats.coveredDays < 7 ? "还差 \(7 - stats.coveredDays) 天" : "生成 / 更新")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(stats.coveredDays < 7 ? BojiColor.textTertiary : BojiColor.textPrimary)
                }
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(phaseBusy || stats.coveredDays < 7)
        .listRowBackground(BojiColor.cardSurface)
        if let phaseError {
            Text(phaseError).font(.caption).foregroundStyle(.red)
                .listRowBackground(BojiColor.cardSurface)
        } else if let phaseSuccessText {
            Text(phaseSuccessText).font(.caption.weight(.medium)).foregroundStyle(BojiColor.emerald)
                .listRowBackground(BojiColor.cardSurface)
        }
    }

    private static func weekdayShort(_ date: Date) -> String {
        ["日", "一", "二", "三", "四", "五", "六"][max(0, min(6, ClubDates.calendar.component(.weekday, from: date) - 1))]
    }

    static func friendlyDate(_ key: String) -> String {
        guard let date = ClubDates.date(fromKey: key) else { return key }
        let calendar = ClubDates.calendar
        if calendar.isDateInToday(date) { return "今天" }
        if calendar.isDateInYesterday(date) { return "昨天" }
        let m = calendar.component(.month, from: date), d = calendar.component(.day, from: date)
        return "\(m)月\(d)日 周\(weekdayShort(date))"
    }

    private func tint(for entry: ReportLibraryEntry) -> Color {
        switch entry {
        case .daily: return Color(red: 0.95, green: 0.62, blue: 0.18)
        case .weekly: return BojiColor.emerald
        case .followup(let job): return job.result?.coach?.purpose == "weekly" ? BojiColor.emerald : Color(red: 0.35, green: 0.47, blue: 0.95)
        case .phase: return Color(red: 0.55, green: 0.40, blue: 0.85)
        }
    }

    // MARK: - 上下文操作主卡（按当前 Tab 展示最直接的生成与查看入口）

    private var pendingDailyHeadline: String {
        guard ai.routingConsentGranted else { return "今日日报已暂停" }
        if let todayReport { return todayReport.isTerminal ? "今天的日报" : "正在生成…" }
        if automation.settings.dailyEnabled {
            return "今晚 \(String(format: "%02d:00", automation.settings.dailyHour)) 生成"
        }
        return "今天的日报还没生成"
    }

    private var todayReport: AILocalJob? {
        let deleted = Set(store.state.deletedAIJobIDs ?? [])
        return ReportHistory.visible(ai.jobs, dateKey: ClubDates.key(Date()), deleted: deleted).first
    }
    private var weeklyDone: Bool {
        let deleted = Set(store.state.deletedAIJobIDs ?? [])
        let cycle = TrainingCycle.preferred(days: store.state.days)
        return WeeklyVersions.visible(days: store.state.days, local: weekly.reviews, deletedJobIDs: deleted)
            .contains { $0.date == cycle.end && $0.result != nil }
    }
    private var readiness: WeeklyReadiness {
        WeeklyReadiness(cycle: TrainingCycle.preferred(days: store.state.days), days: store.state.days)
    }

    // MARK: - 历史报告列表

    private func canDelete(_ entry: ReportLibraryEntry) -> Bool {
        switch entry {
        case .daily, .followup, .weekly: return true
        case .phase: return false
        }
    }

    private func delete(_ entry: ReportLibraryEntry) {
        let ok: Bool
        switch entry {
        case .daily(let job), .followup(let job): ok = store.archiveAIJob(job.id)
        case .weekly(let review): ok = store.removeWeeklyReview(review)
        case .phase: ok = false
        }
        if ok { BojiHaptics.success() } else { BojiHaptics.warning() }
    }

    private func plainText(_ entry: ReportLibraryEntry) -> String {
        "\(label(entry))  \(Self.friendlyDate(entry.date))\n\(entry.summary)"
    }

    /// 系统分享面板（从当前最上层弹出，iPad 上挂在屏幕中间）。
    private func shareText(_ entry: ReportLibraryEntry) {
        guard let top = BojiFlowPresenter.topController() else { return }
        let controller = UIActivityViewController(activityItems: [plainText(entry) + "\n—— 来自薄肌俱乐部 Club AI"], applicationActivities: nil)
        if let popover = controller.popoverPresentationController {
            popover.sourceView = top.view
            popover.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 1, height: 1)
            popover.permittedArrowDirections = []
        }
        top.present(controller, animated: true)
    }

    private var emptyState: some View {
        BojiGlassCard(radius: 20, padding: 16) {
            EmptyNote(
                title: kind == .phase ? "还没有已归档的 28 天周期报告" : (allEntries.isEmpty ? "你的分析报告会留存在这里" : "当前筛选下暂无报告"),
                detail: kind == .phase
                    ? "点击上方「立即生成 28 天周期报告」，即可根据你最近 4 周的训练、饮食和体重数据生成完整周期趋势分析。"
                    : (allEntries.isEmpty ? "每日自动生成或手动生成的日报、周报和 28 天周期报告都会按时间归档在这里。" : "可以切换顶部分类标签，或关闭右上角日期筛选查看全部历史报告。"),
                symbol: kind == .phase ? "chart.line.uptrend.xyaxis" : "doc.text.magnifyingglass"
            )
            if filteringDate {
                Button("清除日期筛选") {
                    withAnimation(.bojiSnappy) { filteringDate = false }
                }
                .buttonStyle(SecondaryButton())
            }
        }
    }

    @ViewBuilder private func destination(_ entry: ReportLibraryEntry) -> some View {
        switch entry {
        case .daily(let job): AIReportReaderView(jobID: job.id)
        case .weekly(let review): WeeklyReviewHistoryDetail(review: review)
        case .followup(let job): ClubAutomaticReportReader(jobID: job.id)
        case .phase(let report): PhaseReportView(report: report)
        }
    }

    /// 生成中 / 失败 / 记录已更新，用一个小徽标标出来。
    private func statusBadge(_ entry: ReportLibraryEntry) -> (text: String, color: Color)? {
        switch entry {
        case .daily(let job), .followup(let job):
            if !job.isTerminal { return ("生成中", BojiColor.textSecondary) }
            if job.status == "failed" { return ("失败，点开重试", Color.orange) }
            return nil
        case .phase(let report):
            return PhaseReportRules.isStale(report, state: store.state) ? ("可更新", Color.orange) : nil
        case .weekly:
            return nil
        }
    }

    private func entryTitleFriendly(_ entry: ReportLibraryEntry) -> String {
        switch entry {
        case .phase(let report): return "\(report.start.suffix(5)) ~ \(report.end.suffix(5))"
        case .weekly(let review): return review.cycle?.label ?? "截至 \(Self.friendlyDate(review.date))"
        default: return Self.friendlyDate(entry.date)
        }
    }

    private func label(_ entry: ReportLibraryEntry) -> String {
        switch entry {
        case .daily: return "日报"
        case .weekly: return "周报"
        case .followup(let job): return job.result?.coach?.purpose == "weekly" ? "周报" : "训练记录"
        case .phase: return "28天回顾"
        }
    }

    // D3：阶段报告生成。本地规则计算，幂等（同区间同 ID）；数据不足如实说明，不生成空报告。
    private func generatePhaseReport() {
        guard !phaseBusy else { return }
        phaseBusy = true
        phaseError = nil
        phaseSuccessText = nil
        let calendar = ClubDates.calendar
        let end = calendar.startOfDay(for: Date())
        let start = calendar.date(byAdding: .day, value: -(PhaseReportRules.minimumDays - 1), to: end) ?? end
        guard let owner = store.editingAccountID else {
            phaseBusy = false
            phaseError = "登录状态已变化，请重新打开后再生成。"
            return
        }
        let generation = store.stateGeneration
        Task {
            defer { phaseBusy = false }
            do {
                guard store.editingAccountID == owner else {
                    phaseError = "账号已切换，这份阶段报告没有写入；请重新生成。"
                    return
                }
                let report = try PhaseReportRules.make(state: store.state, start: start, end: end)
                if store.savePhaseReport(report, expectedOwner: owner, expectedGeneration: generation) {
                    phaseError = nil
                    phaseSuccessText = "已生成 \(report.start.suffix(5)) ~ \(report.end.suffix(5)) 的 28 天周期报告"
                    BojiHaptics.success()
                } else {
                    phaseError = store.takeMessage(fallback: "阶段报告未能保存，请重试。")
                }
            } catch {
                phaseError = AppErrorText.message(error)
            }
        }
    }
}

// MARK: - 阶段报告阅读页

struct PhaseReportView: View {
    let report: PhaseReport
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var ai: AIService
    @EnvironmentObject private var health: HealthDataService
    @Environment(\.bojiTheme) private var theme
    @State private var reviewJobID: String?
    @State private var reviewError: String?
    @State private var focusedLineID: String?
    @State private var shareDraft: ShareDraft?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                BojiReportHeroCard(
                    badgeText: "28 天回顾",
                    title: "\(report.start) — \(report.end)",
                    subtitle: PhaseReportRules.isStale(report, state: store.state)
                        ? "记录已更新，可以再生成一版回顾。"
                        : "先看这 4 周记下了什么，再决定要不要一段教练短评。",
                    lottieAsset: .aiOrbit
                )

                BojiPhaseVisualDashboard(report: report, healthDays: health.days)

                BojiInteractiveReportSection(
                    sectionID: "phase-summary",
                    title: "阶段总结",
                    symbol: "chart.line.uptrend.xyaxis",
                    text: report.summary,
                    baseSize: 17,
                    focusedLineID: $focusedLineID
                ) { secTitle, quote in
                    prepareShare(headline: quote, sectionTitle: secTitle, sections: [])
                }

                if let plateau = report.plateauNote {
                    BojiInteractiveReportSection(
                        sectionID: "phase-plateau",
                        title: "体重平台期观察",
                        symbol: "scalemass.fill",
                        tint: BojiColor.aiViolet,
                        text: plateau,
                        baseSize: 16,
                        focusedLineID: $focusedLineID
                    )
                }

                phaseAIReview

                BojiInteractiveReportSection(
                    sectionID: "phase-notes",
                    title: "依据与边界",
                    symbol: "checklist",
                    tint: BojiColor.textSecondary,
                    text: (report.notes + (report.hasPreviousPhase ? [] : ["没有完整上一阶段，不提供环比。"])).joined(separator: "\n"),
                    baseSize: 15,
                    focusedLineID: $focusedLineID
                )

                Button {
                    prepareShare(
                        headline: report.summary,
                        sectionTitle: "近 4 周阶段报告",
                        sections: [ReportShareSection(title: "阶段总结", text: report.summary)]
                    )
                } label: {
                    Label("生成图文分享海报", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(SecondaryButton())
            }
            .padding(ClubUI.pageInset)
            .frame(maxWidth: BojiSize.contentWidth)
            .frame(maxWidth: .infinity)
        }
        .background { Color.appBackground.ignoresSafeArea() }
        .navigationTitle("28 天回顾").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    prepareShare(
                        headline: report.summary,
                        sectionTitle: "近 4 周阶段报告",
                        sections: [ReportShareSection(title: "阶段总结", text: report.summary)]
                    )
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel("生成阶段报告分享海报")
            }
        }
        .sheet(item: $shareDraft) { ShareCardPreview(draft: $0) }
    }

    private func prepareShare(headline: String, sectionTitle: String, sections: [ReportShareSection]) {
        guard let owner = store.editingAccountID else { return }
        var stats: [String] = [
            "覆盖 \(report.daysCovered)/\(report.daysTotal) 天",
            "确认完成 \(report.trainingDaysCompleted) 天  \(report.confirmedSets) 组"
        ]
        if let first = report.weightFirstKg, let last = report.weightLastKg {
            stats.append("体重 \(first.formatted(.number.precision(.fractionLength(1)))) → \(last.formatted(.number.precision(.fractionLength(1)))) kg")
        }
        let card = ShareCardView(
            title: "\(report.start.suffix(5))–\(report.end.suffix(5)) 阶段报告",
            headline: headline,
            stats: stats,
            tagline: "把进步交给时间。",
            sections: sections,
            sectionTitle: sectionTitle,
            themeBadge: theme.badgeSymbol,
            themeTint: theme.kind == .minimalLab ? DataPalette134.blue : theme.accent
        )
        shareDraft = ShareDraft(card: card, ownerID: owner)
    }

    /// F10：AI 增强是显式、可追溯、可降级的附加解读。本地阶段报告仍是准据；
    /// 失败或关闭云端分析时不会覆盖、删除或改写本地报告。
    @ViewBuilder private var phaseAIReview: some View {
        ClubCard {
            Text("这 28 天的教练短评").bojiFont(.cardTitle).foregroundStyle(BojiColor.textPrimary)
            Text("用几句话说说这 4 周的变化和下一步")
                .font(.footnote).foregroundStyle(.secondary)
            if !ai.routingConsentGranted {
                FeatureAuthorizationNotice(topic: .cloudAI, detail: "开启云端 AI，可以为这 4 周的记录生成教练短评。")
            }
            if let jobID = reviewJobID, let job = ai.job(jobID) {
                switch job.status {
                case "succeeded":
                    if let answer = job.result?.coach?.answer {
                        Text("AI 增强解读").font(.subheadline.weight(.semibold))
                        BojiBrandMark(size:22)
                        Text(answer).font(.body).lineSpacing(4)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("AI 解读，仅作参考")
                            .font(.caption2).foregroundStyle(BojiColor.textTertiary)
                    }
                case "failed", "rejected", "expired":
                    Text("AI 解读没完成，稍后可以重试")
                        .font(.footnote).foregroundStyle(BojiColor.textSecondary)
                default:
                    HStack(spacing: 8) { ClubActivityMark(size: 16); Text("正在整理可选解读，本地报告仍可阅读。").font(.footnote) }
                }
            }
            if let reviewError { Text(reviewError).font(.footnote).foregroundStyle(.red) }
            Button(reviewJobID == nil ? "生成这 28 天的教练短评" : "再生成一段短评") { requestPhaseAIReview() }
                .buttonStyle(.borderedProminent)
                .disabled(!ai.routingConsentGranted)
        }
    }

    private func requestPhaseAIReview() {
        guard ai.routingConsentGranted else {
            reviewError = "请先在“设置 → 云端分析与隐私”开启云端分析。"; return
        }
        guard let endDate = ClubDates.date(fromKey: report.end) else {
            reviewError = "阶段结束日期无法读取。"; return
        }
        let through = min(endDate, Date())
        let trends = report.trends.prefix(6).map { "\($0.name)：\($0.verdict)" }.joined(separator: "；")
        let question = """
        这是我 \(report.start) 至 \(report.end) 的阶段报告摘要：\(report.summary)。可比趋势：\(trends.isEmpty ? "样本不足" : trends)。请只依据随附近 14 天记录与这段摘要，用不超过三条指出：1）有记录支持的变化；2）仍缺少依据、不能判断的部分；3）下一阶段一个可执行的小行动。不要改写或否定本地阶段报告，不要编造未记录的数据、体脂或恢复评分。
        """
        let conversation = UUID(uuidString: String(report.id.suffix(36))) ?? UUID()
        do {
            let input = try ai.coachInput(question: question, conversation: conversation.uuidString.lowercased(),
                                          history: [], through: through, contextDays: 14, store: store)
            reviewJobID = try ai.submit(input)
            reviewError = nil
        } catch {
            reviewError = AppErrorText.message(error)
        }
    }
}


// MARK: - BUILD195 #9：全部报告（11.27 改成精致原生）
//
// 上面一张「这个月」的热力格：一格一天，颜色深浅 = 那天日报的指数，周报那天一个小点，点哪天打开哪天；
// 下面按周分组：每周一张周报卡（指数 + 结论一句 + 7 天评分小柱），然后是这一周的日报，一行一份（日期 · 指数环 · 结论两行）。
// 长按任意一份可以复制 / 分享 / 删除。

extension ReportLibraryView {
    var newsstand: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("全部报告")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .padding(.horizontal, 20)
                    .padding(.top, 4)
                kindChips
                    .padding(.top, 14)
                if !ai.routingConsentGranted {
                    BojiGlassCard {
                        FeatureAuthorizationNotice(topic: .cloudAI, detail: "云端 AI 已关闭，日报和周报暂停生成。")
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                }
                BojiReportHeatStrip195(
                    mode: kind,
                    earliestDate: earliestEligibleDate,
                    scores: { key in dayScore(key) },
                    hasData: { key in dayHasAnyRecord(key) },
                    weeklyForDay: { key in weeklyEntry(forDayKey: key) },
                    onPickDaily: { key in
                        BojiHaptics.selection()
                        headerRoute = HeaderRoute(target: .daily(key))
                    },
                    onPickWeekly: { entry in
                        BojiHaptics.selection()
                        headerRoute = HeaderRoute(target: .entry(entry))
                    }
                )
                .padding(.horizontal, 16)
                .padding(.top, 16)
                if ai.hasMoreTaskHistory {
                    Text("历史报告正在同步恢复中…").font(.system(size: 13)).foregroundStyle(BojiColor.textSecondary).padding(.horizontal, 20).padding(.top, 8)
                }
                if allEntries.isEmpty {
                    BojiComingSoon189(symbol: "doc.text.magnifyingglass", title: "你的报告会留在这里", detail: "每晚的日报、每周一的周报和 28 天回顾都会按时间归档在这里。")
                        .padding(16)
                } else if kind == .weekly && weekGroups.isEmpty {
                    BojiComingSoon189(symbol: "calendar.badge.clock", title: "还没有生成过周报", detail: "自动生成的周报会在上方日历和这里显示。")
                        .padding(16)
                }
                ForEach(weekGroups) { group in
                    weekSection(group)
                        .padding(.top, 26)
                }
            }
            .padding(.bottom, 40)
        }
        .scrollIndicators(.hidden)
        .background(Color.appBackground.ignoresSafeArea())
        .refreshable {
            _ = await store.syncNow()
            ai.resume()
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .bojiDestination(item: $headerRoute) { route in headerDestination(route) }
        .confirmationDialog("删除这份报告？", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }), titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                if let entry = pendingDelete { delete(entry) }
                pendingDelete = nil
            }
            Button("取消", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("删除后不会再出现在这里，原始训练和饮食记录不受影响。")
        }
        .onAppear { if ownerID == nil { ownerID = store.editingAccountID } }
        .bojiOnChange(of: store.editingAccountID) { _, id in if id != ownerID { dismiss() } }
    }

    private var earliestEligibleDate: Date {
        let cal = ClubDates.calendar
        let today = cal.startOfDay(for: Date())
        if let start = BojiCompanionMilestone.startDate(
            dayKeys: store.derived.earliestDayKey.map { [$0] } ?? [],
            accountCreated: account.user?.createdAt
        ) {
            return min(today, cal.startOfDay(for: start))
        }
        return today
    }

    private func dayHasAnyRecord(_ key: String) -> Bool {
        guard let log = store.state.days[key] else { return false }
        if log.hasConfirmedTraining || log.trainingLog.completedSets > 0 { return true }
        if !log.meals.isEmpty || log.bodyWeight != nil { return true }
        if log.health?.hasData == true { return true }
        return false
    }

    /// 给定某一天的 dateKey，返回覆盖该周的已生成周报（若该周没有周报则返回 nil）。
    private func weeklyEntry(forDayKey key: String) -> ReportLibraryEntry? {
        guard let date = ClubDates.date(fromKey: key) else { return nil }
        let targetWeekStart = Self.weekStart(date)
        return allEntries.first { entry in
            guard isWeekly(entry), let end = coverageEnd(entry) else { return false }
            return ClubDates.calendar.isDate(Self.weekStart(end), inSameDayAs: targetWeekStart)
        }
    }

    private var weeklyEndKeys: Set<String> {
        Set(allEntries.compactMap { entry in
            switch entry {
            case .weekly(let review): return review.cycle?.end ?? review.date
            case .followup(let job) where job.result?.coach?.purpose == "weekly": return job.request.date
            default: return nil
            }
        })
    }

    private func dayScore(_ key: String) -> Int? {
        let deleted = Set(store.state.deletedAIJobIDs ?? [])
        guard let succeeded = ReportHistory.visible(ai.jobs, dateKey: key, deleted: deleted).first(where: { $0.status == "succeeded" }) else {
            return nil
        }
        // v11 #6：只要当天已生成成功日报，即便无分数也统一视为已生成。
        return succeeded.result?.score.map { max(0, min(100, $0)) } ?? 100
    }

    /// 全部 / 日报 / 周报。
    private var kindChips: some View {
        Picker("报告类型", selection: Binding(
            get: { (kind == .daily || kind == .weekly) ? kind : .all },
            set: { next in
                BojiHaptics.selection()
                withAnimation(.bojiSnappy) { kind = next }
            }
        )) {
            ForEach([ReportLibraryKind.all, .daily, .weekly], id: \.self) { value in
                Text(value.rawValue).tag(value)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .padding(.horizontal, 16)
    }

    // MARK: 一周

    @ViewBuilder private func weekSection(_ group: WeekGroup) -> some View {
        let isThisWeek = ClubDates.calendar.isDate(group.start, inSameDayAs: Self.weekStart(Date()))
        let papers = group.daily + group.others
        let showPendingDaily = isThisWeek && kind != .weekly && !hasTodayDaily(group)
        VStack(alignment: .leading, spacing: 10) {
            Text(weekTitle(group.start))
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .foregroundStyle(BojiColor.textSecondary)
                .padding(.horizontal, 20)
            if let weekly = group.weekly.first {
                NavigationLink { destination(weekly) } label: { weeklyCard(weekly, start: group.start) }
                    .buttonStyle(.bojiTap)
                    .contextMenu { menu(weekly) }
                    .padding(.horizontal, 16)
            } else if kind != .daily, isLastWeek(group.start) {
                BojiGlassCard { pendingWeeklyRow }
                    .padding(.horizontal, 16)
            }
            if !papers.isEmpty || showPendingDaily || !group.phases.isEmpty || (isThisWeek && kind == .all) {
                BojiGlassCard {
                    VStack(spacing: 0) {
                        if showPendingDaily {
                            Button {
                                BojiHaptics.tick()
                                headerRoute = HeaderRoute(target: .daily(ClubDates.key(Date())))
                            } label: {
                                BojiReportRow195(date: Date(), score: nil,
                                                 headline: pendingDailyHeadline,
                                                 detail: ai.routingConsentGranted ? "还没有日报  点这里现在生成" : "查看今日记录", badge: nil, pending: true)
                            }
                            .buttonStyle(.plain)
                        }
                        ForEach(Array(papers.enumerated()), id: \.element.id) { index, entry in
                            if index > 0 || showPendingDaily { ClubAIRowDivider() }
                            NavigationLink { destination(entry) } label: {
                                BojiReportRow195(date: ClubDates.date(fromKey: entry.date) ?? Date(), score: score(entry),
                                                 headline: headline(entry), detail: label(entry), badge: statusBadge(entry))
                            }
                            .buttonStyle(.plain)
                            .contextMenu { menu(entry) }
                        }
                        ForEach(group.phases) { entry in
                            if !papers.isEmpty || showPendingDaily { ClubAIRowDivider() }
                            NavigationLink { destination(entry) } label: {
                                BojiReportRow195(date: ClubDates.date(fromKey: entry.date) ?? Date(), score: nil,
                                                 headline: headline(entry), detail: "28 天回顾", badge: nil)
                            }
                            .buttonStyle(.plain)
                        }
                        if isThisWeek, kind == .all {
                            if !papers.isEmpty || showPendingDaily || !group.phases.isEmpty { ClubAIRowDivider() }
                            phaseGenerateRow
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private func weeklyCard(_ entry: ReportLibraryEntry, start: Date) -> some View {
        let days = (0..<7).compactMap { ClubDates.calendar.date(byAdding: .day, value: $0, to: start) }
        let scores = days.map { dayScore(ClubDates.key($0)) }
        let value = score(entry)
        return BojiGlassCard {
            HStack(alignment: .firstTextBaseline) {
                Text("周报")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(BojiColor.textSecondary)
                Spacer()
                if let badge = statusBadge(entry) {
                    Text(badge.text).font(.system(size: 11, weight: .semibold)).foregroundStyle(badge.color)
                }
            }
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(headline(entry))
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                    B183WeekScoreBars(scores: scores)
                        .frame(width: 96, height: 22)
                }
                Spacer(minLength: 0)
                if let value {
                    Text("\(value)")
                        .font(.system(size: 34, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(BojiColor.textPrimary)
                }
            }
        }
    }

    private func menu(_ entry: ReportLibraryEntry) -> some View {
        Group {
            Button {
                UIPasteboard.general.string = plainText(entry)
                BojiHaptics.success()
            } label: { Label("复制文字", systemImage: "doc.on.doc") }
            Button { shareText(entry) } label: { Label("分享", systemImage: "square.and.arrow.up") }
            if canDelete(entry) {
                Button(role: .destructive) { pendingDelete = entry } label: { Label("删除", systemImage: "trash") }
            }
        }
    }
}

/// 一份报告一行：左边日期（大号日 + 小号星期），中间结论两行 + 类型，右边指数环。
struct BojiReportRow195: View {
    let date: Date
    let score: Int?
    let headline: String
    let detail: String
    let badge: (text: String, color: Color)?
    var pending = false

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(spacing: 0) {
                Text(ClubDates.label(date, format: "d"))
                    .font(.system(size: 22, weight: .semibold).monospacedDigit())
                    .foregroundStyle(pending ? BojiColor.textTertiary : BojiColor.textPrimary)
                Text(ClubDates.label(date, format: "EEE"))
                    .font(.system(size: 11))
                    .foregroundStyle(BojiColor.textTertiary)
            }
            .frame(width: 36)
            VStack(alignment: .leading, spacing: 3) {
                Text(headline)
                    .font(.system(size: 15, weight: pending ? .regular : .medium))
                    .foregroundStyle(pending ? BojiColor.textSecondary : BojiColor.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                HStack(spacing: 6) {
                    Text(detail).font(.system(size: 13)).foregroundStyle(BojiColor.textTertiary)
                    if let badge { Text(badge.text).font(.system(size: 11, weight: .semibold)).foregroundStyle(badge.color) }
                }
                .lineLimit(1)
            }
            Spacer(minLength: 0)
            if let score {
                B183ScoreRing(score: score)
                    .frame(width: 36, height: 36)
            } else if pending {
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(BojiColor.textTertiary)
            }
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// 报告月历热力图：
/// · 「全部 / 日报」模式：只允许点击注册日之后「已有日报」或「当天有真实记录/今天」的日期，空白过去日与未注册日灰显不可点；
/// · 「周报」模式：按周高亮，仅已生成周报的整周高亮可点，点击直接打开该周周报，无周报的周不可点击；
/// · 翻月下限锁在注册/首条记录所在月份，不再无限翻到未注册历史。
struct BojiReportHeatStrip195: View {
    let mode: ReportLibraryKind
    let earliestDate: Date
    let scores: (String) -> Int?
    let hasData: (String) -> Bool
    let weeklyForDay: (String) -> ReportLibraryEntry?
    let onPickDaily: (String) -> Void
    let onPickWeekly: (ReportLibraryEntry) -> Void
    @State private var monthOffset = 0

    private var isWeeklyMode: Bool { mode == .weekly }

    private var currentMonthStart: Date {
        let cal = ClubDates.calendar
        return cal.date(from: cal.dateComponents([.year, .month], from: Date())) ?? Date()
    }

    private var earliestMonthStart: Date {
        let cal = ClubDates.calendar
        return cal.date(from: cal.dateComponents([.year, .month], from: earliestDate)) ?? currentMonthStart
    }

    private var minMonthOffset: Int {
        let cal = ClubDates.calendar
        let diff = cal.dateComponents([.month], from: currentMonthStart, to: earliestMonthStart).month ?? 0
        return min(0, diff)
    }

    private var month: Date {
        let cal = ClubDates.calendar
        let clamped = max(minMonthOffset, min(0, monthOffset))
        return cal.date(byAdding: .month, value: clamped, to: currentMonthStart) ?? currentMonthStart
    }

    var body: some View {
        let calendar = ClubDates.calendar
        let days = calendar.range(of: .day, in: .month, for: month)?.count ?? 30
        let lead = (calendar.component(.weekday, from: month) + 5) % 7
        let todayKey = ClubDates.key(Date())
        let earliestKey = ClubDates.key(earliestDate)

        BojiCard(padding: BojiDS3.Space.card) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(ClubDates.label(month, format: "yyyy 年 M 月"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                    Spacer()
                    Button {
                        BojiHaptics.selection()
                        withAnimation(BojiDS3.Motion.quick(false)) {
                            monthOffset = max(minMonthOffset, monthOffset - 1)
                        }
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.footnote.weight(.semibold))
                            .frame(width: 30, height: 28)
                            .contentShape(Rectangle())
                    }
                    .disabled(monthOffset <= minMonthOffset)
                    .opacity(monthOffset <= minMonthOffset ? 0.3 : 1)
                    .accessibilityLabel("上个月")

                    Button {
                        BojiHaptics.selection()
                        withAnimation(BojiDS3.Motion.quick(false)) {
                            monthOffset = min(0, monthOffset + 1)
                        }
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .frame(width: 30, height: 28)
                            .contentShape(Rectangle())
                    }
                    .disabled(monthOffset >= 0)
                    .opacity(monthOffset >= 0 ? 0.3 : 1)
                    .accessibilityLabel("下个月")
                }
                .foregroundStyle(BojiColor.textSecondary)

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: isWeeklyMode ? 2 : 5), count: 7), spacing: 5) {
                    ForEach(["一", "二", "三", "四", "五", "六", "日"], id: \.self) { d in
                        Text(d)
                            .font(.system(size: 11))
                            .foregroundStyle(BojiColor.textTertiary)
                    }
                    ForEach(0..<lead, id: \.self) { _ in Color.clear.frame(height: 30) }
                    ForEach(1...days, id: \.self) { day in
                        let date = calendar.date(byAdding: .day, value: day - 1, to: month) ?? month
                        let key = ClubDates.key(date)
                        let isFuture = key > todayKey
                        let isBeforeRegistration = key < earliestKey
                        let isToday = key == todayKey

                        if isWeeklyMode {
                            let weekly = (isFuture || isBeforeRegistration) ? nil : weeklyForDay(key)
                            let hasWeekReport = weekly != nil
                            Button {
                                guard let weekly else { return }
                                onPickWeekly(weekly)
                            } label: {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(hasWeekReport ? BojiColor.inkPrimary.opacity(0.14) : BojiColor.subtleSurface.opacity(0.65))
                                    Text("\(day)")
                                        .font(.system(size: 11, weight: hasWeekReport ? .semibold : .regular).monospacedDigit())
                                        .foregroundStyle(hasWeekReport ? BojiColor.textPrimary : BojiColor.textTertiary)
                                }
                                .frame(height: 30)
                                .opacity(hasWeekReport ? 1 : 0.42)
                            }
                            .buttonStyle(.plain)
                            .disabled(!hasWeekReport)
                            .accessibilityLabel("\(ClubDates.label(date, format: "M月d日"))\(hasWeekReport ? "，点击查看该周周报" : "，该周无周报")")
                        } else {
                            let value = (isFuture || isBeforeRegistration) ? nil : scores(key)
                            let hasDaily = value != nil
                            let weekly = (isFuture || isBeforeRegistration) ? nil : weeklyForDay(key)
                            let isSunday = calendar.component(.weekday, from: date) == 1
                            let showWeeklyDot = (weekly != nil && mode == .all && isSunday)
                            let canGenerate = !isFuture && !isBeforeRegistration && (isToday || hasData(key))
                            let clickable = hasDaily || canGenerate

                            Button {
                                guard clickable else { return }
                                onPickDaily(key)
                            } label: {
                                ZStack {
                                    // v11 #6：统一使用一种纯粹的翡翠绿表示已生成日报；去掉突兀的黑色描边边框。
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(hasDaily ? BojiSemantic.success : (isToday ? BojiColor.textPrimary.opacity(0.08) : BojiColor.subtleSurface))
                                    Text("\(day)")
                                        .font(.system(size: 11, weight: (hasDaily || isToday) ? .semibold : .regular).monospacedDigit())
                                        .foregroundStyle(
                                            hasDaily
                                                ? Color.white
                                                : (clickable ? BojiColor.textPrimary : BojiColor.textTertiary)
                                        )
                                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    if showWeeklyDot {
                                        Circle()
                                            .fill(hasDaily ? Color.white.opacity(0.9) : BojiColor.textPrimary)
                                            .frame(width: 4, height: 4)
                                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                                            .padding(4)
                                    }
                                    if isToday {
                                        Circle()
                                            .fill(hasDaily ? Color.white.opacity(0.95) : BojiColor.textPrimary)
                                            .frame(width: 3.5, height: 3.5)
                                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                                            .padding(.bottom, 3)
                                    } else if !hasDaily && canGenerate {
                                        Circle()
                                            .fill(BojiColor.textTertiary.opacity(0.55))
                                            .frame(width: 3.5, height: 3.5)
                                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                                            .padding(.bottom, 3)
                                    }
                                }
                                .frame(height: 32)
                                .opacity(clickable ? 1 : 0.34)
                            }
                            .buttonStyle(.plain)
                            .disabled(!clickable)
                            .accessibilityLabel("\(ClubDates.label(date, format: "M月d日"))\(hasDaily ? "，已生成日报" : (canGenerate ? "，有记录可生成日报" : "，无记录"))")
                        }
                    }
                }

                HStack(spacing: 14) {
                    if isWeeklyMode {
                        HStack(spacing: 5) {
                            RoundedRectangle(cornerRadius: 3)
                                .fill(BojiColor.inkPrimary.opacity(0.18))
                                .frame(width: 14, height: 10)
                            Text("高亮周已生成周报，点击任意一天查看")
                                .font(.system(size: 11))
                                .foregroundStyle(BojiColor.textTertiary)
                        }
                    } else {
                        HStack(spacing: 5) {
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(BojiSemantic.success)
                                .frame(width: 10, height: 10)
                            Text("已生成日报")
                                .font(.system(size: 11))
                                .foregroundStyle(BojiColor.textTertiary)
                        }
                        if mode == .all {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(BojiColor.textPrimary)
                                    .frame(width: 5, height: 5)
                                Text("含周报")
                                    .font(.system(size: 11))
                                    .foregroundStyle(BojiColor.textTertiary)
                            }
                        }
                    }
                }
            }
        }
    }
}

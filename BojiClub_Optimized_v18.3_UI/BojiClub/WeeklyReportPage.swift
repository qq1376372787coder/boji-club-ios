import SwiftUI

enum WeeklyReportWindow {
    static func previous(now: Date = Date()) -> (start: Date, end: Date) {
        let today = ClubDates.calendar.startOfDay(for: now)
        let weekday = (ClubDates.calendar.component(.weekday, from: today) + 5) % 7
        let end = ClubDates.calendar.date(byAdding: .day, value: -weekday - 1, to: today) ?? today
        let start = ClubDates.calendar.date(byAdding: .day, value: -6, to: end) ?? end
        return (start, end)
    }

    static func days(in start: Date, end: Date) -> [Date] {
        (0..<7).compactMap { ClubDates.calendar.date(byAdding: .day, value: $0, to: ClubDates.calendar.startOfDay(for: start)) }
            .filter { $0 <= end }
    }
}

struct WeeklyMetricsGrid: View {
    let cycleKeys: [String]
    @EnvironmentObject private var store: AppStore
    var body: some View {
        // v28: Resolve the target effective during that report's week rather than today's target.
        let anchorDate = cycleKeys.last.flatMap { ClubDates.date(fromKey: $0) } ?? Date()
        let target = store.reportNutritionTarget(on: anchorDate)?.targetCaloriesMid ?? NutritionTarget.estimate(store.state.profile).targetCaloriesMid
        let metrics = BojiWeeklyBento.metrics(dayKeys: cycleKeys, days: store.state.days, calorieTarget: target)
        let weight: String = {
            guard let delta = metrics.weightDeltaKG else { return "—" }
            return "\(delta > 0 ? "+" : "")\(delta.formatted(.number.precision(.fractionLength(1))))"
        }()
        VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                BojiBentoMetricCell(title: "训练天数", value: "\(metrics.trainingDays)", unit: "天", highlight: metrics.trainingDays > 0)
                BojiBentoMetricCell(title: "总组数", value: "\(metrics.totalSets)", unit: "组", highlight: metrics.totalSets > 0)
                BojiBentoMetricCell(title: "体重均值变化", value: weight, unit: "kg")
                BojiBentoMetricCell(title: "饮食达标率", value: metrics.dietHitRate > 0 ? "\(Int((metrics.dietHitRate * 100).rounded()))%" : "—", highlight: metrics.dietHitRate >= 0.7)
            }
            let specials = metrics.warmupSets + metrics.failureSets + metrics.dropSets
            if specials > 0 {
                HStack(spacing: 6) {
                    if metrics.warmupSets > 0 {
                        Text("\(TrainingSetKind.warmup.letter) 热身 \(metrics.warmupSets)")
                            .foregroundStyle(TrainingSetKind.warmup.tint)
                    }
                    if metrics.failureSets > 0 {
                        Text("\(TrainingSetKind.failure.letter) 力竭 \(metrics.failureSets)")
                            .foregroundStyle(TrainingSetKind.failure.tint)
                    }
                    if metrics.dropSets > 0 {
                        Text("\(TrainingSetKind.dropSet.letter) 递减 \(metrics.dropSets)")
                            .foregroundStyle(TrainingSetKind.dropSet.tint)
                    }
                }
                .font(.caption2.weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }
        }
    }
}

struct WeeklyReportCard: View {
    let start: Date
    let end: Date
    let stateTitle: String
    let detail: String
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("上周 \(ClubDates.label(start, format: "M/d"))–\(ClubDates.label(end, format: "M/d"))")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("往期")
                    .font(.caption)
                    .foregroundStyle(BojiColor.textSecondary)
            }
            Text(stateTitle)
                .font(.title3.weight(.semibold))
                .lineLimit(2)
            Text(detail)
                .font(.caption)
                .foregroundStyle(BojiColor.textSecondary)
                .lineLimit(2)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 132, alignment: .topLeading)
        .clubGlassEffect(in: RoundedRectangle(cornerRadius: ListMetrics.cardCornerRadius, style: .continuous))
    }
}

struct BojiWeeklySectionsView: View {
    let sections: ClubWeeklyReportSections
    /// 这一周的 7 天（v18.3 给热力条用；v18.4 热力条挪进周刊头，这里保留参数兼容调用处）。
    var days: [Date] = []

    // v18.4：和日报同一套——分节复盘卡（训练 / 营养 / 节奏 / 综合，一次读一节）→ 下周编号步骤卡。
    var body: some View {
        let chapters = BojiReportChapterItem.weekly(sections)
        let actions = (sections.actions ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        VStack(alignment: .leading, spacing: 12) {
            if !chapters.isEmpty {
                BojiReportSectionTitle(title: "这一周", trailing: chapters.count > 1 ? "左右滑动换一节" : nil)
                BojiReportChapterReader(chapters: chapters)
            }
            if !actions.isEmpty {
                BojiReportSectionTitle(title: "下周这样做")
                BojiReportStepsCard(steps: actions.prefix(5).enumerated().map {
                    BojiReportStepsCard.Step(id: $0.offset, when: "", title: $0.element, detail: "")
                })
            }
        }
    }
}

struct WeeklyReportPage: View {
    var weekEndingKey: String
    var jobID: String? = nil
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var ai: AIService
    @EnvironmentObject private var weekly: WeeklyReviewService
    @EnvironmentObject private var automation: ClubAutomationService
    @EnvironmentObject private var account: AccountService
    @Environment(\.bojiTheme) private var theme
    @State private var shareDraft: ShareDraft?
    @State private var error: String?
    @State private var featureAuthorization: OptionalFeatureAuthorization?
    @State private var showList = false
    @State private var activeJobID: String?
    @State private var rollingNavTarget: RollingNavTarget?
    @State private var readModel = BojiReadingProgressModel()

    private struct RollingNavTarget: Identifiable, Hashable {
        let weekEndingKey: String
        let jobID: String
        var id: String { "\(weekEndingKey)/\(jobID)" }
    }

    private var endDate: Date { ClubDates.date(fromKey: weekEndingKey) ?? WeeklyReportWindow.previous().end }
    private var startDate: Date { ClubDates.calendar.date(byAdding: .day, value: -6, to: endDate) ?? endDate }
    private var isPreviousCompletedWeek: Bool {
        ClubDates.key(WeeklyReportWindow.previous().end) == weekEndingKey
    }
    private var hasEnoughWeeklyRecords: Bool {
        let days = WeeklyReportWindow.days(in: startDate, end: endDate).map { store.log(for: $0) }
        let training = days.filter { $0.hasConfirmedTraining && $0.confirmedCompletedSets > 0 }.count
        let meals = days.filter(\.mealsComplete).count
        return training >= 2 || meals >= 3
    }
    private var resolvedJobID: String? {
        if let activeJobID { return activeJobID }
        if let jobID { return jobID }
        // v28: Prefer the newest regenerated weekly job for this weekEndingKey before falling back to deterministic slot ID.
        let deleted = Set(store.state.deletedAIJobIDs ?? [])
        let matching = ai.jobs.filter {
            $0.request.kind == "coach"
            && $0.request.date == weekEndingKey
            && ($0.request.payload["purpose"]?.string == "weekly" || $0.result?.coach?.purpose == "weekly")
            && !deleted.contains($0.id)
            && !["deleted", "discarded", "expired", "rejected"].contains($0.status)
        }.sorted { $0.created > $1.created }
        if let newest = matching.first { return newest.id }
        guard let owner = store.editingAccountID else { return nil }
        return ClubAutomaticReports.jobID(owner: owner, mode: "weekly", key: weekEndingKey)
    }
    private var job: AILocalJob? { resolvedJobID.flatMap { ai.job($0) } }
    private var answer: String? { job?.result?.coach?.answer }
    private var weeklySections: ClubWeeklyReportSections? {
        guard let sections = job?.result?.coach?.weekly_sections, sections.hasStructuredContent else { return nil }
        return sections
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let answer, let job {
                    // v18.4：周刊头（结论引文 + 7 天柱 + 本周四格）→ 分节复盘 → 下周步骤 → 本周干货。
                    BojiWeeklyMasthead(
                        headline: resolvedHeadline(answer),
                        summary: weeklySections?.summary?.trimmingCharacters(in: .whitespacesAndNewlines),
                        start: startDate,
                        end: endDate,
                        created: job.created,
                        readingMinutes: BojiReportArticleText.readingMinutes([answer])
                    )
                    if let weeklySections {
                        BojiWeeklySectionsView(sections: weeklySections, days: WeeklyReportWindow.days(in: startDate, end: endDate))
                    } else {
                        BojiReportSectionTitle(title: "这一周")
                        BojiReportRichText(text: answer, accent: theme.accent)
                            .padding(18)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .bojiDS3Card()
                    }
                    BojiReportSectionTitle(title: "本周数据")
                    // BUILD170：本地算出的干货（对比、体重速度、部位组数）。
                    BojiWeeklyInsightDeck(endDate: endDate)
                    BojiAIJobModelBadge(jobID: job.id)
                    proposals
                } else if job != nil {
                    BojiGlassCard {
                        Text("正在生成…").font(.title3.weight(.semibold))
                        ProgressView()
                        if let id = resolvedJobID { AIJobStatusView(id: id, animated: true) }
                    }
                } else {
                    BojiGlassCard {
                        Text(ai.memberAIAllowed ? (isPreviousCompletedWeek ? "上周周报还没有生成" : "这一周暂未生成周报") : "每周复盘大概是这样")
                            .font(.title3.weight(.semibold))
                        if !ai.memberAIAllowed {
                            Text("示例：这一周练了几天，哪一餐记得最完整，下一周可以松一松的地方。")
                                .font(.caption)
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                        Text(eligibilityLine)
                            .font(.caption)
                            .foregroundStyle(BojiColor.textSecondary)
                        if !ai.routingConsentGranted {
                            FeatureAuthorizationNotice(topic: .cloudAI, detail: "开启云端 AI 后，可以按这一周的记录生成复盘。")
                        }
                        if let error { Text(error).font(.caption) }
                    }
                    // 周报还没生成，本地的数字也先给出来。
                    BojiWeeklyInsightDeck(endDate: endDate)
                }
            }
            .bojiDuoReadableWidth(600)
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 28)
            .bojiReadingProgressSource(space: "weeklyReportScroll")
        }
        .coordinateSpace(name: "weeklyReportScroll")
        .background(GeometryReader { geo in
            Color.clear.onAppear { readModel.viewport = geo.size.height }
                .bojiOnChange(of: geo.size.height) { _, h in readModel.viewport = h }
        })
        .onPreferenceChange(BojiReadingProgressKey.self) { frame in readModel.update(contentFrame: frame) }
        .safeAreaInset(edge: .top, spacing: 0) {
            if answer != nil { BojiReadingProgressBar(model: readModel) }
        }
        .background(Color.appBackground.ignoresSafeArea())
        .modifier(SoftTopScrollEdge())
        .navigationTitle("\(ClubDates.label(startDate, format: "M月d日"))–\(ClubDates.label(endDate, format: "d日")) 周报")
        .navigationBarTitleDisplayMode(answer == nil ? .large : .inline)
        .toolbar {
            if let answer, let job {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { share(answer, job: job) } label: { Image(systemName: "square.and.arrow.up") }
                        .accessibilityLabel("分享周报")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if isPreviousCompletedWeek {
                        Button("生成本周至今") { submit(scope: .rolling) }
                        if hasEnoughWeeklyRecords {
                            Button(answer != nil ? "重新生成上周周报" : "生成上周周报") { submit(scope: .previous) }
                        }
                    } else if answer != nil {
                        Button("重新生成该周周报") { submit(scope: .previous) }
                    }
                    Button("往期周报") { showList = true }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
        .navigationDestination(isPresented: $showList) { WeeklyReportListView() }
        .bojiDestination(item: $rollingNavTarget) { target in
            WeeklyReportPage(weekEndingKey: target.weekEndingKey, jobID: target.jobID)
        }
        .sheet(item: $shareDraft) { ShareCardPreview(draft: $0) }
        .sheet(item: $featureAuthorization) { FeatureAuthorizationSheet(topic: $0) }
        // BUILD182 #11：看过上周周报，首页「周报 +1」角标消失。
        .task(id: answer != nil) {
            if answer != nil { BojiReportDiscovery.mark("weekly.opened.\(weekEndingKey)", owner: store.editingAccountID) }
        }
        .task(id: weekEndingKey) {
            if job == nil, ai.routingConsentGranted {
                await ai.recoverTasks(account: account, weekly: weekly, store: store, targetID: jobID)
            }
        }
    }

    private var eligibilityLine: String {
        if !hasEnoughWeeklyRecords {
            return isPreviousCompletedWeek
                ? "上周记录不足（需 ≥2 天训练或 ≥3 天完整饮食），暂未生成周报。"
                : "这一周记录不足（需 ≥2 天训练或 ≥3 天完整饮食），未生成周报。"
        }
        if isPreviousCompletedWeek {
            let hour = String(format: "%02d:00", automation.settings.weeklyHour)
            return automation.settings.weeklyEnabled
                ? "每周一 \(hour) 后会自动生成，也可在右上角手动触发。"
                : "自动周报已关闭，可在右上角手动触发或在设置中开启。"
        }
        return "该周已满足条件，可在右上角菜单补充生成。"
    }

    @ViewBuilder private var proposals: some View {
        let deleted = Set(store.state.deletedAIJobIDs ?? [])
        let pending = WeeklyVersions.visible(days: store.state.days, local: weekly.reviews, deletedJobIDs: deleted)
            .filter { $0.result != nil && !$0.applied && $0.date == weekEndingKey }
        if let review = pending.first {
            BojiGlassCard(radius: 20, padding: 16) {
                Text("下周调整建议").font(.subheadline.weight(.semibold))
                Text(review.result?.summary ?? "有一份待确认的调整建议。")
                    .font(.caption)
                    .foregroundStyle(BojiColor.textSecondary)
                    .lineLimit(2)
                NavigationLink { WeeklyReviewHistoryDetail(review: review) } label: {
                    Text("查看并采纳")
                        .font(.subheadline.weight(.semibold))
                }
            }
        }
    }

    private enum SubmitScope { case rolling, previous }

    private func submit(scope: SubmitScope) {
        guard ai.memberAIAllowed else {
            EnvelopePresenter.shared.arm(.generateWeekly) { submit(scope: scope) }
            return
        }
        guard ai.routingConsentGranted else { featureAuthorization = .cloudAI; return }
        guard let owner = store.editingAccountID else { return }
        let through: Date
        let reviewScope: ClubReviewScope
        switch scope {
        case .rolling:
            through = Date()
            reviewScope = ClubReviewScope.make(.rolling7, through: through)
        case .previous:
            through = endDate
            reviewScope = ClubReviewScope(kind: .completedCalendarWeek, from: ClubDates.key(startDate), to: ClubDates.key(endDate), timeZone: ClubDates.calendar.timeZone.identifier)
        }
        let id = ClubAutomaticReports.jobID(owner: owner, mode: "weekly", key: reviewScope.to)
        do {
            var input = try ai.coachInput(
                question: "生成截至请求日期这七天的记录成长报告：训练表现、营养分析、恢复与节奏、综合分析（联动本周执行、上周对照与下周安排的整体判断）以及下周行动重点。此前额外七天仅作为上一周对照，缺少可比数据时说明，不合并成两周评价。专业直白、有适度幽默；不代填感受，不把缺记录当未完成。",
                conversation: id, history: [], through: through, contextDays: 14, store: store)
            input.payload["purpose"] = .string("weekly")
            input.payload["review_scope"] = try JSONValue.encode(reviewScope)
            let submitted = try ai.submit(input, forceNew: (scope == .previous && job != nil) || scope == .rolling, submissionID: id)
            if scope == .rolling && reviewScope.to != weekEndingKey {
                rollingNavTarget = RollingNavTarget(weekEndingKey: reviewScope.to, jobID: submitted)
            } else {
                activeJobID = submitted
            }
            error = nil
        } catch { self.error = AppErrorText.message(error) }
    }

    private func share(_ answer: String, job: AILocalJob) {
        guard let owner = store.editingAccountID else { return }
        let shareSections: [ReportShareSection]
        if let sections = weeklySections {
            var built: [ReportShareSection] = []
            if let s = sections.summary?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty { built.append(ReportShareSection(title: "本周结论", text: s)) }
            if let s = sections.training?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty { built.append(ReportShareSection(title: "训练表现", text: s)) }
            if let s = sections.nutrition?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty { built.append(ReportShareSection(title: "营养分析", text: s)) }
            if let s = sections.recovery?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty { built.append(ReportShareSection(title: "恢复与节奏", text: s)) }
            if let s = sections.comprehensive?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty { built.append(ReportShareSection(title: "综合分析", text: s)) }
            shareSections = built.isEmpty ? [ReportShareSection(title: "周报", text: answer)] : built
        } else {
            shareSections = [ReportShareSection(title: "周报", text: answer)]
        }
        let headline = resolvedHeadline(answer)
        let card = ShareCardView(title: weekEndingKey + " 周报", headline: headline, stats: [], tagline: "把进步交给时间。", sections: shareSections, themeBadge: theme.badgeSymbol, themeTint: theme.kind == .minimalLab ? DataPalette134.blue : theme.accent)
        shareDraft = ShareDraft(card: card, ownerID: owner)
        _ = job
    }

    private func resolvedHeadline(_ answer: String) -> String {
        if let raw = weeklySections?.headline?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            return raw
        }
        return firstParagraph(answer)
    }

    private func firstParagraph(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
    }
}

struct WeeklyReportListView: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var ai: AIService
    @EnvironmentObject private var weekly: WeeklyReviewService

    private struct Item: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let destination: Destination
        enum Destination { case coach(String), legacy(WeeklyReview) }
    }

    private var items: [Item] {
        let deleted = Set(store.state.deletedAIJobIDs ?? [])
        let coaches = ClubAutomaticReports.items(ai.jobs, deleted: deleted)
            .filter { $0.result?.coach?.purpose == "weekly" && $0.status == "succeeded" }
            .map { job in
                Item(id: "coach/" + job.id, title: job.request.date + " 周报", subtitle: firstLine(job.result?.coach?.answer ?? ""), destination: .coach(job.id))
            }
        let legacy = WeeklyVersions.visible(days: store.state.days, local: weekly.reviews, deletedJobIDs: deleted)
            .filter { $0.result != nil }
            .map { review in
                Item(id: "legacy/" + review.id.uuidString, title: review.date + " 周报", subtitle: firstLine(review.result?.summary ?? ""), destination: .legacy(review))
            }
        return (coaches + legacy).sorted { $0.title > $1.title }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ClubAISectionHeader(title: "往期周报")
                BojiGlassCard {
                    if items.isEmpty {
                        Text("还没有周报").font(.subheadline).foregroundStyle(BojiColor.textSecondary)
                    }
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { ClubAIRowDivider() }
                        NavigationLink {
                            destination(item)
                        } label: {
                            ClubAINavRow(symbol: "calendar", title: item.title, subtitle: item.subtitle) { EmptyView() }
                        }
                        .buttonStyle(.bojiTap)
                    }
                }
            }
            .padding(16)
        }
        .background(Color.appBackground.ignoresSafeArea())
        .modifier(SoftTopScrollEdge())
        .navigationTitle("往期周报")
        .navigationBarTitleDisplayMode(.large)
    }

    @ViewBuilder private func destination(_ item: Item) -> some View {
        switch item.destination {
        case .coach(let id):
            WeeklyReportPage(weekEndingKey: ai.job(id)?.request.date ?? ClubDates.key(Date()), jobID: id)
        case .legacy(let review):
            WeeklyReviewHistoryDetail(review: review)
        }
    }

    private func firstLine(_ text: String) -> String {
        String(text.split(whereSeparator: \.isNewline).first ?? "")
    }
}

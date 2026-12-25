import SwiftUI
import UIKit

struct BojiObservationHubView: View {
    var initialAnchor: ClubAIAnchor = .top
    var initialDate: Date = Date()

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var ai: AIService
    @EnvironmentObject private var weekly: WeeklyReviewService
    @EnvironmentObject private var automation: ClubAutomationService
    @EnvironmentObject private var account: AccountService
    @EnvironmentObject private var membership: MembershipService
    @EnvironmentObject private var notifications: AppNotificationService
    @EnvironmentObject private var health: HealthDataService
    @EnvironmentObject private var watchSync: BojiWatchSyncService
    @EnvironmentObject private var airpods: BojiAirPodsMotionService
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @Namespace private var reportNS
    @AppStorage("boji.clubai.guide.dismissed.v1") private var guideDismissed = false
    @State private var showGuideInline = false
    /// BUILD170：首次进入实验室自动播放整屏引导；右上角 ? 可随时重看。
    @AppStorage("boji.clubai.intro.v2") private var introSeen = false
    @State private var showIntro = false
    @State private var mealDate: Date?
    @State private var settingsAnchor: ClubAIAnchor = .settings
    @State private var showSettings = false
    @State private var cardError: String?
    @State private var featureAuthorization: OptionalFeatureAuthorization?
    @State private var selectedCardID: String?
    @State private var expandedBriefingSection: String? = "training"
    @State private var openedDailyKey: String?

    private var dailyCards: [DailyReportCardModel] {
        DailyReportCatalog.cards(store: store, ai: ai, automation: automation, membership: membership)
    }
    private var activeDailyCard: DailyReportCardModel? {
        if let selectedCardID, let match = dailyCards.first(where: { $0.id == selectedCardID }) {
            return match
        }
        return dailyCards.first
    }
    private var week: (start: Date, end: Date) { WeeklyReportWindow.previous() }
    private var pendingProposals: [WeeklyReview] {
        let deleted = Set(store.state.deletedAIJobIDs ?? [])
        return WeeklyVersions.visible(days: store.state.days, local: weekly.reviews, deletedJobIDs: deleted)
            .filter { $0.result != nil && !$0.applied }
            .sorted { $0.date > $1.date }
    }

    // BUILD183 #17：首页重做——一行状态 + 紧凑日报卡（168×120）+ 一行周报 + 两张半宽设备卡 + 智能休息卡 +（有才出现的）待确认。
    // 「生成规则与设置」「更多」两块列表收进右上角 ⚙︎；设备的开关列表放进点开后的详情页。不出现 sparkles 和紫色。
    @State private var openedSense: B183SenseRoute?
    @State private var showSmartRestLab = false
    @State private var smartRestLearnedCount = 0
    @State private var smartRestRecoveryLabel = "无手表也能用"
    @AppStorage("training.rest.smartEnabled") private var smartRestEnabled = true
    @AppStorage(BojiSmartRestStyle.storageKey) private var smartRestStyleRaw = BojiSmartRestStyle.balanced.rawValue

    private var currentSmartRestStyle: BojiSmartRestStyle {
        BojiSmartRestStyle(rawValue: smartRestStyleRaw) ?? .balanced
    }

    private func refreshSmartRestSummary() {
        let recentHealth = (1...14).compactMap { offset in
            ClubDates.calendar.date(byAdding: .day, value: -offset, to: Date()).flatMap { health.summary(for: $0) }
        }
        BojiSmartRest.updateRecovery(today: health.summary(for: Date()), recent: recentHealth)
        smartRestLearnedCount = BojiSmartRest.allLearnedExercises().count
        if BojiSmartRest.recoveryFactor > 1.001 {
            smartRestRecoveryLabel = "今日恢复偏慢"
        } else if BojiSmartRest.hasHealthRecoveryData {
            smartRestRecoveryLabel = "今日恢复正常"
        } else {
            smartRestRecoveryLabel = "无手表也能用"
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 22) {
                    statusLine
                        .id("daily-carousel")
                    compactDailyStrip
                    weeklyLine
                    senseRow
                        .id("sense-watch")
                    smartRestRow
                    if let proposal = pendingProposals.first {
                        NavigationLink { WeeklyReviewHistoryDetail(review: proposal) } label: {
                            HStack {
                                Text("待确认  \(pendingProposals.count) 条调整建议")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(BojiColor.textPrimary)
                                Spacer()
                                HStack(spacing: 2) {
                                    Text("查看")
                                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold))
                                }
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(BojiColor.textSecondary)
                            }
                            .padding(16)
                            .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                        }
                        .buttonStyle(.bojiTap)
                    }
                    if let cardError {
                        Text(cardError)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
                .bojiDuoReadableWidth(760)
                .clubPageCardMargin()
                .padding(.top, 10)
                .padding(.bottom, 104)
                .id("rules")
            }
            .background(Color.appBackground.ignoresSafeArea())
            .modifier(SoftTopScrollEdge())
            .navigationTitle("Club AI 实验室")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        BojiHaptics.tick()
                        showIntro = true
                    } label: {
                        Label("报告说明", systemImage: "questionmark.circle")
                    }
                    .accessibilityLabel("报告说明与引导")

                    Button { settingsAnchor = .settings; showSettings = true } label: {
                        Label("生成规则与设置", systemImage: "gearshape")
                    }
                    .accessibilityLabel("生成规则与设置")
                }
            }
            .navigationDestination(isPresented: $showSettings) {
                ClubAIGenerationSettingsView(anchor: settingsAnchor)
            }
            .bojiDestination(item: $openedDailyKey) { key in
                DailyReportPage(dateKey: key)
                    .modifier(ZoomNavigationModifier(id: "daily-\(key)", namespace: reportNS))
            }
            .bojiDestination(item: $openedSense) { route in
                B183SenseDetailPage(route: route)
            }
            .navigationDestination(isPresented: $showSmartRestLab) {
                ClubSmartRestLabView()
            }
            .bojiOnChange(of: showSmartRestLab) { _, showing in
                if !showing { refreshSmartRestSummary() }
            }
            .onAppear {
                if selectedCardID == nil {
                    selectedCardID = dailyCards.first?.id
                }
                refreshSmartRestSummary()
                airpods.startHeadPreview(allowSimulatorFallback: false)
                watchSync.syncPlan(from: store, on: Date())
                if initialAnchor == .settings { settingsAnchor = .settings; showSettings = true }
                if initialAnchor == .sense { DispatchQueue.main.async { proxy.scrollTo("sense-watch", anchor: .top) } }
            }
            .onDisappear { airpods.stopHeadPreviewIfIdle() }
            .task {
                guard !introSeen else { return }
                try? await Task.sleep(for: .milliseconds(350))
                showIntro = true
            }
            .fullScreenCover(isPresented: $showIntro) {
                ClubLabIntroExperience(
                    dailyHour: automation.settings.dailyHour,
                    weeklyHour: automation.settings.weeklyHour,
                    dailyEnabled: automation.settings.dailyEnabled,
                    weeklyEnabled: automation.settings.weeklyEnabled
                ) {
                    introSeen = true
                    guideDismissed = true
                    showIntro = false
                }
            }
            .sheet(item: $featureAuthorization) { FeatureAuthorizationSheet(topic: $0) }
            .sheet(item: mealRoute) { route in
                MealEditorView(date: route.date, initialEntryMode: "photo")
            }
        }
    }

    // MARK: 一行状态

    private var statusLine: some View {
        let today = dailyCards.first
        let text: String = {
            guard let today else { return "今天还没有日报" }
            switch today.state {
            case .done: return "今天的日报已写好"
            case .generating: return "正在写今天的日报…"
            case .scheduled(let hour): return "\(ClubAutomationSettings.label215(hour)) 写日报"
            case .ready: return automation.settings.dailyEnabled ? "\(automation.settings.timeText215) 写日报" : "今天的日报可以生成了"
            case .failed: return "今天的日报没写成，可以重试"
            case .insufficient: return "今天的记录还不够写日报"
            case .consentOff: return "云端分析没开，日报暂停"
            case .membershipRequired: return "会员可以生成日报"
            }
        }()
        return HStack(alignment: .firstTextBaseline) {
            Text(text)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(BojiColor.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 8)
            Button { settingsAnchor = .settings; showSettings = true } label: {
                HStack(spacing: 3) {
                    Text("规则")
                    Image(systemName: "gearshape").font(.system(size: 13, weight: .semibold))
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(BojiColor.textSecondary)
            }
            .buttonStyle(.bojiTap)
        }
        .padding(.horizontal, 4)
    }

    // MARK: 紧凑日报卡

    private var compactDailyStrip: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("日报")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(BojiColor.textPrimary)
                Spacer()
                NavigationLink { ReportLibraryView() } label: {
                    HStack(spacing: 2) {
                        Text("全部")
                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold))
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(BojiColor.textSecondary)
                }
                .buttonStyle(.bojiTap)
            }
            .padding(.horizontal, 4)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    ForEach(dailyCards) { card in
                        B183CompactDailyCard(
                            card: card,
                            score: score(for: card),
                            headline: headline(for: card),
                            onGenerate: { generateDaily(card) },
                            onConsent: { featureAuthorization = .cloudAI }
                        )
                        .frame(width: 168, height: 120)
                        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .onTapGesture {
                            BojiHaptics.tick()
                            openedDailyKey = card.id
                        }
                        .accessibilityAddTraits(.isButton)
                        .clubZoomSource(id: "daily-\(card.id)", in: reportNS)
                    }
                }
                .bojiScrollTargets()
            }
            .bojiAligned()
        }
    }

    private func reportJob(for card: DailyReportCardModel) -> AILocalJob? {
        if case .done(let id) = card.state { return ai.job(id) }
        return nil
    }

    private func score(for card: DailyReportCardModel) -> Int? {
        reportJob(for: card)?.result?.score.map { max(0, min(100, $0)) }
    }

    /// 一句标题：日报的第一句结论（去掉句号），没有就用记录摘要。
    private func headline(for card: DailyReportCardModel) -> String {
        let raw = card.summary ?? card.recordedLine
        let first = raw.split(whereSeparator: { "。！？\n".contains($0) }).first.map(String.init) ?? raw
        return first.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: 一行周报

    private var weeklyLine: some View {
        let endKey = ClubDates.key(week.end)
        let job = BojiReportDiscovery.bestWeeklyJob(for: endKey, ai: ai, store: store)
        let days = WeeklyReportWindow.days(in: week.start, end: week.end)
        let deleted = Set(store.state.deletedAIJobIDs ?? [])
        let dayScores: [Int?] = days.map { day in
            ReportHistory.visible(ai.jobs, dateKey: ClubDates.key(day), deleted: deleted).first?.result?.score
        }
        let logs = days.map { store.log(for: $0) }
        let trained = logs.filter { $0.hasConfirmedTraining && $0.confirmedCompletedSets > 0 }.count
        let fed = logs.filter(\.mealsComplete).count
        let weekScore = job?.status == "succeeded" ? job?.result?.score : nil
        let stateText: String = {
            if let job, job.status == "succeeded" { return "" }
            if let job, !job.isTerminal { return "正在生成…" }
            if let job, ["failed", "expired", "rejected"].contains(job.status) { return "未完成，点开重试" }
            if !weekHasEnoughRecords { return "记录不足，不生成" }
            return "周一 \(String(format: "%02d:00", automation.settings.weeklyHour)) 生成"
        }()
        return NavigationLink {
            WeeklyReportPage(weekEndingKey: endKey)
                .modifier(ZoomNavigationModifier(id: "weekly-\(endKey)", namespace: reportNS))
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("上周  " + ClubDates.label(week.start, format: "M.d") + "–" + ClubDates.label(week.end, format: "M.d"))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                    Spacer()
                    if let weekScore {
                        Text("\(weekScore)")
                            .font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(BojiColor.textPrimary)
                    } else {
                        Text(stateText)
                            .font(.system(size: 13))
                            .foregroundStyle(BojiColor.textTertiary)
                    }
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(BojiColor.textTertiary)
                }
                HStack(alignment: .bottom, spacing: 12) {
                    B183WeekScoreBars(scores: dayScores)
                        .frame(width: 84, height: 22)
                    Text("练 \(trained) 天  饮食记全 \(fed) 天")
                        .font(.system(size: 13))
                        .foregroundStyle(BojiColor.textSecondary)
                    Spacer(minLength: 0)
                }
            }
            .padding(16)
            .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.bojiTap)
        .clubZoomSource(id: "weekly-\(endKey)", in: reportNS)
        .accessibilityIdentifier("weekly-report-card")
    }

    // MARK: 感知

    private var senseRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("感知")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(BojiColor.textPrimary)
                .padding(.horizontal, 4)
            HStack(spacing: 10) {
                Button { BojiHaptics.tick(); openedSense = .watch } label: { B183WatchSenseCard() }
                    .buttonStyle(.bojiTap)
                Button { BojiHaptics.tick(); openedSense = .airpods } label: { B183AirPodsSenseCard() }
                    .buttonStyle(.bojiTap)
            }
        }
    }

    // MARK: 智能休息

    private var smartRestRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("智能休息")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(BojiColor.textPrimary)
                .padding(.horizontal, 4)

            Button {
                BojiHaptics.tick()
                showSmartRestLab = true
            } label: {
                B183SmartRestSenseCard(
                    enabled: smartRestEnabled,
                    style: currentSmartRestStyle,
                    learnedCount: smartRestLearnedCount,
                    recoveryLabel: smartRestRecoveryLabel,
                    recoverySlow: BojiSmartRest.recoveryFactor > 1.001
                )
            }
            .buttonStyle(.bojiTap)
            .accessibilityIdentifier("smart-rest-lab-card")
        }
    }

    private var mealRoute: Binding<ClubDateRoute?> {
        Binding(get: { mealDate.map { ClubDateRoute(date: $0) } }, set: { mealDate = $0?.date })
    }

    private var weekHasEnoughRecords: Bool {
        let logs = WeeklyReportWindow.days(in: week.start, end: week.end).map { store.log(for: $0) }
        return ClubAutomationRules.weeklyHasEnough(logs)
    }

    private func generateDaily(_ card: DailyReportCardModel) {
        guard ai.routingConsentGranted else {
            featureAuthorization = .cloudAI
            return
        }
        guard membership.hasMemberAccess else {
            EnvelopePresenter.shared.arm(.generateReport) { generateDaily(card) }
            return
        }
        cardError = nil
        let log = store.log(for: card.date)
        if case .failed(let id, _) = card.state, let failed = ai.job(id), let after = failed.retryAfter, after > Date() {
            cardError = failed.error ?? "服务暂时繁忙，请稍后再试。"
            return
        }
        do {
            let input = try ai.reportInput(
                date: card.date,
                log: log,
                dietSchedule218: DietSchedule218(store.state.days), nutritionTarget: store.reportNutritionTarget(on: card.date),
                weightHistory: store.manualReportWeightPoints(through: card.date),
                goalContext: ClubAIContext.make(state: store.state, start: card.date, end: card.date),
                recentDays: recentReportDays(store: store, before: card.date),
                tomorrowPlan: tomorrowReportDay(store: store, after: card.date)
            )
            // BUILD170：失败后重新生成一律按最新记录新建任务（原来 retry 旧任务，旧任务还在处理中或被限流时会静默不动）。
            if case .failed = card.state { _ = try ai.submit(input, forceNew: true) }
            else { _ = try ai.submit(input, forceNew: card.isOutdated) }
            BojiHaptics.success()
        } catch {
            cardError = AppErrorText.message(error)
        }
    }
}

// MARK: - BUILD183 #17：紧凑日报卡、7 天评分小柱、设备详情页

/// 日报卡缩到 168×120：评分环 + 一句标题 + 日期；今天没生成的是虚线框「22:00 生成」。
struct B183CompactDailyCard: View {
    let card: DailyReportCardModel
    let score: Int?
    let headline: String
    let onGenerate: () -> Void
    let onConsent: () -> Void

    private var dateText: String {
        ClubDates.calendar.isDateInToday(card.date) ? "今天" : ClubDates.label(card.date, format: "M/d EEE")
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                B183ScoreRing(score: score)
                    .frame(width: 36, height: 36)
                Spacer(minLength: 0)
                Text(dateText)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(BojiColor.textTertiary)
            }
            Spacer(minLength: 0)
            switch card.state {
            case .done:
                Text(headline)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            case .scheduled(let hour):
                Text("\(ClubAutomationSettings.label215(hour)) 生成")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(BojiColor.textSecondary)
            case .generating:
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("正在写…").font(.system(size: 15, weight: .semibold)).foregroundStyle(BojiColor.textSecondary)
                }
            case .ready(let canGenerate):
                action(canGenerate ? "现在生成" : "记录还不够", enabled: canGenerate, onGenerate)
            case .failed:
                action("重试", enabled: true, onGenerate)
            case .insufficient:
                Text("记录还不够")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(BojiColor.textTertiary)
            case .consentOff:
                action("开启云端分析", enabled: true, onConsent)
            case .membershipRequired:
                action("会员生成", enabled: true, onGenerate)
            }
        }
        .padding(14)
        .background {
            if case .done = card.state {
                shape.fill(BojiColor.cardSurface)
            } else {
                shape.strokeBorder(BojiColor.textTertiary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(dateText + "日报，" + (score.map { "\($0) 分，" } ?? "") + headline)
    }

    private func action(_ title: String, enabled: Bool, _ run: @escaping () -> Void) -> some View {
        Button {
            BojiHaptics.tick()
            run()
        } label: {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(enabled ? Color.white : BojiColor.textTertiary)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(enabled ? BojiColor.actionBlue : BojiColor.subtleSurface, in: Capsule())
        }
        .buttonStyle(.bojiTap)
        .disabled(!enabled)
    }
}

/// 评分环：80+ 绿、60–79 黄、其余灰；没有分数是一圈虚线。
struct B183ScoreRing: View {
    let score: Int?

    static func tint(_ score: Int?) -> Color {
        guard let score else { return BojiColor.textTertiary }
        if score >= 80 { return BojiColor.emerald }
        if score >= 60 { return Color(red: 0.93, green: 0.70, blue: 0.20) }
        return BojiColor.textTertiary
    }

    var body: some View {
        ZStack {
            Circle().stroke(BojiColor.textTertiary.opacity(0.2), lineWidth: 3)
            if let score {
                Circle()
                    .trim(from: 0, to: CGFloat(score) / 100)
                    .stroke(Self.tint(score), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(score)")
                    .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(BojiColor.textPrimary)
            } else {
                Text("—").font(.system(size: 13, weight: .semibold)).foregroundStyle(BojiColor.textTertiary)
            }
        }
    }
}

/// 一周 7 天的日报评分小柱（没有日报的那天是一个小点）。
struct B183WeekScoreBars: View {
    let scores: [Int?]

    var body: some View {
        GeometryReader { geo in
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(Array(scores.enumerated()), id: \.offset) { _, score in
                    Capsule()
                        .fill(score.map { B183ScoreRing.tint($0) } ?? BojiColor.textTertiary.opacity(0.3))
                        .frame(height: max(3, geo.size.height * CGFloat(score ?? 0) / 100))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .bottom)
        }
        .accessibilityHidden(true)
    }
}

enum B183SenseRoute: String, Identifiable, Hashable {
    case watch, airpods
    var id: String { rawValue }
}

/// 设备详情页：原来首页上的开关列表、教程、支持的动作、体验一下都放在这里。
struct B183SenseDetailPage: View {
    let route: B183SenseRoute
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var watchSync: BojiWatchSyncService
    @EnvironmentObject private var airpods: BojiAirPodsMotionService

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Group {
                    if route == .watch { B183WatchSenseCard() } else { B183AirPodsSenseCard() }
                }
                .frame(maxWidth: .infinity)
                if route == .watch { watchList } else { airpodsList }
                AppListCard {
                    ClubListNavRow(symbol: "doc.text", title: "关于自动识别") {
                        BojiSenseAboutView()
                    }
                    #if DEBUG || BOJI_TESTFLIGHT
                    AppListHairline()
                    ClubListNavRow(symbol: "waveform.path", title: "动作数据") {
                        BojiSenseFlywheelDataView()
                    }
                    #endif
                }
            }
            .bojiDuoReadableWidth(760)
            .clubPageCardMargin()
            .padding(.top, 10)
            .padding(.bottom, 40)
        }
        .background(Color.appBackground.ignoresSafeArea())
        .navigationTitle(route == .watch ? "Apple Watch" : "AirPods")
        .navigationBarTitleDisplayMode(.inline)
    }

    // BUILD196 #9：Apple Watch 的开关和识别效果只在一个地方（穿戴设备 › Apple Watch），这里只留一行跳过去。
    private var watchList: some View {
        AppListCard {
            ClubListInfoRow(symbol: "applewatch", title: "连接状态",
                            statusText: BojiSenseStatusKit.watchText(watchSync),
                            statusDotColor: BojiSenseStatusKit.watchColor(watchSync))
            AppListHairline()
            ClubListNavRow(symbol: "gearshape", title: "Apple Watch 设置与识别效果") {
                BojiAppleWatchPage196()
            }
        }
    }

    private var airpodsList: some View {
        AppListCard {
            ClubListInfoRow(symbol: "airpodspro", title: "连接状态",
                            statusText: BojiSenseStatusKit.airpodsText(airpods),
                            statusDotColor: BojiSenseStatusKit.airpodsColor(airpods))
            AppListHairline()
            ClubListToggleRow(symbol: "airpodspro", title: "用点头确认", isOn: $airpods.nodConfirmEnabled)
            AppListHairline()
            ClubListToggleRow(symbol: "figure.run", title: "低头提醒", isOn: $airpods.headDownAlertEnabled)
            AppListHairline()
            ClubListToggleRow(symbol: "waveform.path.ecg", title: "跑姿与疲劳提醒", isOn: $airpods.fatigueAlertEnabled)
            AppListHairline()
            ClubListNavRow(symbol: "gearshape", title: "权限与校准",
                           statusText: BojiSenseStatusKit.airpodsMotionText(airpods)) {
                BojiAirPodsSettingsView()
            }
        }
    }
}

/// Club AI 实验室「智能休息」详情页：一体式深色恢复节奏 Hero 舞台、2×3 算法信号矩阵、提醒节奏与可视化个人休息档案。
struct ClubSmartRestLabView: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var ai: AIService
    @EnvironmentObject private var health: HealthDataService
    @EnvironmentObject private var watchSync: BojiWatchSyncService
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @AppStorage("training.rest.smartEnabled") private var smartRestEnabled = true
    @AppStorage(BojiSmartRestStyle.storageKey) private var smartRestStyleRaw = BojiSmartRestStyle.balanced.rawValue
    @AppStorage("training.rest.alerts") private var restAlerts = true
    @AppStorage("training.rest.preAlertSeconds") private var restPreAlertSeconds = 29

    @State private var learnedExercises: [BojiSmartRest.LearnedExercise] = []
    @State private var confirmClearAll = false
    @State private var heroVisible = true

    private var selectedStyle: BojiSmartRestStyle {
        BojiSmartRestStyle(rawValue: smartRestStyleRaw) ?? .balanced
    }

    private let preAlertChoices: [Int] = [15, 20, 29, 45]
    private let stageEmerald = Color(red: 0.36, green: 0.85, blue: 0.55)
    private let stageAmber = Color(red: 0.96, green: 0.72, blue: 0.28)
    private let stageIce = Color(red: 0.706, green: 0.776, blue: 0.878)

    private struct SignalTile: Identifiable {
        let id: String
        let symbol: String
        let title: String
        let value: String
        let dotColor: Color
        let active: Bool
    }

    private var signalTiles: [SignalTile] {
        let watchState = BojiSenseStatusKit.watchState(watchSync)
        let watchOnline = watchState == .ready || watchState == .live
        let healthValue: String = {
            if BojiSmartRest.recoveryFactor > 1.001 { return "今日恢复偏慢" }
            if BojiSmartRest.hasHealthRecoveryData { return "今日恢复正常" }
            return "未同步健康"
        }()
        let healthDot: Color = {
            if BojiSmartRest.recoveryFactor > 1.001 { return stageAmber }
            return BojiSmartRest.hasHealthRecoveryData ? stageEmerald : BojiColor.textTertiary
        }()

        return [
            SignalTile(
                id: "tier",
                symbol: "dumbbell",
                title: "动作负荷分级",
                value: smartRestEnabled ? "4 级负荷基准" : "已暂停",
                dotColor: smartRestEnabled ? stageEmerald : BojiColor.textTertiary,
                active: smartRestEnabled
            ),
            SignalTile(
                id: "fatigue",
                symbol: "arrow.up.right",
                title: "重量与疲劳",
                value: smartRestEnabled ? "力竭加重实时算" : "已暂停",
                dotColor: smartRestEnabled ? stageEmerald : BojiColor.textTertiary,
                active: smartRestEnabled
            ),
            SignalTile(
                id: "habit",
                symbol: "arrow.triangle.2.circlepath",
                title: "个人习惯学习",
                value: learnedExercises.isEmpty ? "自动学习中" : "已学 \(learnedExercises.count) 个动作",
                dotColor: smartRestEnabled ? stageEmerald : BojiColor.textTertiary,
                active: smartRestEnabled
            ),
            SignalTile(
                id: "health",
                symbol: "heart.text.square",
                title: "健康恢复状态",
                value: healthValue,
                dotColor: healthDot,
                active: BojiSmartRest.hasHealthRecoveryData
            ),
            SignalTile(
                id: "watch",
                symbol: "applewatch",
                title: "Watch 心率",
                value: BojiSenseStatusKit.watchText(watchSync),
                dotColor: BojiSenseStatusKit.watchColor(watchSync),
                active: watchOnline
            ),
            SignalTile(
                id: "ai",
                symbol: "doc.text",
                title: "AI 计划联动",
                value: ai.routingConsentGranted ? "计划与日报已联" : "未开云端 AI",
                dotColor: ai.routingConsentGranted ? stageEmerald : BojiColor.textTertiary,
                active: ai.routingConsentGranted
            )
        ]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                restPreviewCard
                signalsEntrySection
                reminderSection
                learnedSection
            }
            .bojiDuoReadableWidth(760)
            .clubPageCardMargin()
            .padding(.top, 12)
            .padding(.bottom, 112)
        }
        .scrollIndicators(.hidden)
        .background(Color.appBackground.ignoresSafeArea())
        .navigationTitle("智能休息")
        .navigationBarTitleDisplayMode(.inline)
        .modifier(SoftTopScrollEdge())
        .onAppear {
            refreshState()
        }
        .alert("清空已学习的休息记录？", isPresented: $confirmClearAll) {
            Button("取消", role: .cancel) {}
            Button("清空", role: .destructive) {
                BojiSmartRest.resetAllLearned()
                learnedExercises = []
                BojiHaptics.tick()
            }
        } message: {
            Text("清空后将重新按动作负荷分级推荐，后续训练中会再次慢慢学习你的习惯。")
        }
    }



    // MARK: v18 ① 预览卡：开关 + 风格 + 各类动作的起始休息时长
    //
    // 原来顶部是一块深色「实验室舞台」：SMART REST ENGINE 等宽英文、24 帧呼吸曲线、追踪光点——都不对应任何数据。
    // 现在只留用户真正关心的：开没开、什么风格、每类动作大概歇多久。
    // 唯一的动画是数据本身：切换风格时，四根条的长度和秒数一起滚动变化。

    private struct RestTierPreview: Identifiable {
        let id: String
        let title: String
        let seconds: Int
    }

    private var restTierPreviews: [RestTierPreview] {
        let tiers: [(String, String, BojiSmartRest.MovementTier)] = [
            ("heavy", "自由重物", .heavyCompound),
            ("machine", "器械复合", .machineCompound),
            ("isolation", "孤立动作", .isolation),
            ("core", "自重核心", .bodyweightOrCore)
        ]
        return tiers.map { item in
            RestTierPreview(
                id: item.0,
                title: item.1,
                seconds: Int((Double(item.2.defaultSeconds) * selectedStyle.multiplier).rounded())
            )
        }
    }

    private var styleBinding: Binding<BojiSmartRestStyle> {
        Binding(
            get: { selectedStyle },
            set: { next in
                BojiHaptics.selection()
                smartRestStyleRaw = next.rawValue
            }
        )
    }

    private var restPreviewCard: some View {
        let recoverySlow = BojiSmartRest.recoveryFactor > 1.001
        let hasRecovery = BojiSmartRest.hasHealthRecoveryData
        return BojiCard(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Toggle(isOn: $smartRestEnabled.animation(BojiDS3.Motion.spring(reduceMotion))) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("智能组间休息")
                            .font(BojiType.headline)
                            .foregroundStyle(BojiColor.textPrimary)
                        Text(smartRestEnabled ? selectedStyle.subtitle : "已关闭，按固定时长倒计时")
                            .font(BojiType.caption)
                            .foregroundStyle(BojiColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(BojiColor.emerald)
                .padding(.horizontal, ListMetrics.horizontalPadding)
                .padding(.vertical, 16)

                Rectangle()
                    .fill(BojiColor.listDivider)
                    .frame(height: ListMetrics.hairline)
                    .padding(.leading, ListMetrics.horizontalPadding)

                VStack(alignment: .leading, spacing: 18) {
                    Picker("休息风格", selection: styleBinding) {
                        ForEach(BojiSmartRestStyle.allCases) { style in
                            Text(style.title).tag(style)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .disabled(!smartRestEnabled)

                    VStack(spacing: 14) {
                        ForEach(restTierPreviews) { tier in
                            restTierRow(tier)
                        }
                    }

                    if smartRestEnabled && (recoverySlow || hasRecovery) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(recoverySlow ? BojiSemantic.warning : BojiSemantic.success)
                                .frame(width: 6, height: 6)
                            Text(recoverySlow ? "今天恢复偏慢，实际会多歇一会儿" : "今天恢复正常，按上面的时长起算")
                                .font(BojiType.caption)
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                        .transition(.opacity)
                    }
                }
                .padding(.horizontal, ListMetrics.horizontalPadding)
                .padding(.vertical, 18)
                .opacity(smartRestEnabled ? 1 : 0.4)
            }
        }
        .animation(BojiDS3.Motion.spring(reduceMotion), value: smartRestStyleRaw)
    }

    private func restTierRow(_ tier: RestTierPreview) -> some View {
        // 条长 = 秒数 / 3 分钟，四类动作之间一眼能比出长短。
        let ratio = min(1.0, max(0.08, Double(tier.seconds) / 180.0))
        return HStack(spacing: 12) {
            Text(tier.title)
                .font(BojiType.secondary)
                .foregroundStyle(BojiColor.textSecondary)
                .frame(width: 66, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.06))
                    Capsule()
                        .fill(BojiColor.textPrimary)
                        .frame(width: geo.size.width * CGFloat(ratio))
                }
            }
            .frame(height: 8)
            Text(BojiSmartRest.timeText(tier.seconds))
                .font(BojiType.inline)
                .foregroundStyle(BojiColor.textPrimary)
                .contentTransition(.numericText())
                .frame(width: 50, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(tier.title)，起始休息 \(BojiSmartRest.timeText(tier.seconds))")
    }

    // MARK: v18 ② 数据来源：6 宫格收成一行，详情放二级页

    private var signalsEntrySection: some View {
        let tiles = signalTiles
        let activeCount = tiles.filter(\.active).count
        return AppListCard {
            NavigationLink {
                signalsDetailPage
            } label: {
                AppListRow(
                    symbol: "point.3.connected.trianglepath.dotted",
                    title: "数据来源",
                    statusText: "\(activeCount)/\(tiles.count) 已接入"
                )
                .padding(.horizontal, ListMetrics.horizontalPadding)
            }
            .buttonStyle(.bojiTap)
        }
    }

    private var signalsDetailPage: some View {
        let tiles = signalTiles
        return ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                AppListCard {
                    ForEach(Array(tiles.enumerated()), id: \.element.id) { index, tile in
                        if index > 0 { AppListHairline() }
                        AppListRow(
                            symbol: tile.symbol,
                            title: tile.title,
                            subtitle: tile.value,
                            showsChevron: false,
                            statusDotColor: tile.dotColor
                        )
                        .padding(.horizontal, ListMetrics.horizontalPadding)
                        .opacity(tile.active ? 1 : 0.55)
                    }
                }
                Text("每组休息 = 动作负荷基准 × 你选的风格，再按刚做完这组的重量和疲劳、你过去的休息习惯和今天的恢复状态微调。")
                    .font(BojiType.caption)
                    .foregroundStyle(BojiColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, ListMetrics.sectionHeaderInset)
            }
            .bojiDuoReadableWidth(760)
            .clubPageCardMargin()
            .padding(.top, 12)
            .padding(.bottom, 112)
        }
        .scrollIndicators(.hidden)
        .background(Color.appBackground.ignoresSafeArea())
        .navigationTitle("数据来源")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: v18 ③ 提醒

    private var preAlertBinding: Binding<Int> {
        Binding(
            get: { preAlertChoices.contains(restPreAlertSeconds) ? restPreAlertSeconds : 29 },
            set: { sec in
                BojiHaptics.selection()
                restPreAlertSeconds = sec
            }
        )
    }

    private var reminderSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("提醒")
            AppListCard {
                ClubListToggleRow(
                    symbol: "bell",
                    title: "休息结束提醒",
                    isOn: $restAlerts.animation(BojiDS3.Motion.quick(reduceMotion))
                )
                if restAlerts {
                    AppListHairline()
                    Menu {
                        Picker("提前准备提示", selection: preAlertBinding) {
                            ForEach(preAlertChoices, id: \.self) { sec in
                                Text("提前 \(sec) 秒").tag(sec)
                            }
                        }
                    } label: {
                        AppListRow(
                            symbol: "timer",
                            title: "提前准备提示",
                            showsChevron: false,
                            statusText: "\(preAlertBinding.wrappedValue) 秒"
                        ) {
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(BojiColor.textTertiary)
                        }
                        .padding(.horizontal, ListMetrics.horizontalPadding)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: v18 ④ 个人休息档案：一行一个动作，长按重置

    private var learnedSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                sectionTitle("学到的休息习惯")
                Spacer()
                if !learnedExercises.isEmpty {
                    Button("全部清空") {
                        confirmClearAll = true
                    }
                    .font(BojiType.caption)
                    .foregroundStyle(BojiColor.textSecondary)
                    .padding(.trailing, 4)
                }
            }
            AppListCard {
                if learnedExercises.isEmpty {
                    ClubListCustomRow {
                        Text("练几次之后，这里会记下每个动作你实际歇多久")
                            .font(BojiType.secondary)
                            .foregroundStyle(BojiColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.vertical, 14)
                    }
                } else {
                    ForEach(Array(learnedExercises.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { AppListHairline() }
                        BojiSwipeActionRow(title: "重置", symbol: "arrow.counterclockwise") {
                            resetLearned(item)
                        } content: {
                            ClubListCustomRow {
                                HStack(alignment: .firstTextBaseline, spacing: 10) {
                                    Text(item.name)
                                        .font(.system(size: 15))
                                        .foregroundStyle(BojiColor.textPrimary)
                                        .lineLimit(1)
                                    Text("\(item.sampleCount) 次")
                                        .font(BojiType.metric(13, .regular))
                                        .foregroundStyle(BojiColor.textTertiary)
                                    Spacer(minLength: 8)
                                    Text(BojiSmartRest.timeText(item.medianSeconds))
                                        .font(BojiType.inline)
                                        .foregroundStyle(BojiColor.textPrimary)
                                }
                                .contentShape(Rectangle())
                            }
                        }
                        .contextMenu {
                            Button(role: .destructive) {
                                resetLearned(item)
                            } label: {
                                Label("重新学习这个动作", systemImage: "arrow.counterclockwise")
                            }
                        }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: ListMetrics.cardCornerRadius, style: .continuous))
            if !learnedExercises.isEmpty {
                Text("左滑某个动作可以单独重新学习")
                    .font(BojiType.caption)
                    .foregroundStyle(BojiColor.textTertiary)
                    .padding(.horizontal, ListMetrics.sectionHeaderInset)
            }
        }
    }

    private func resetLearned(_ item: BojiSmartRest.LearnedExercise) {
        BojiSmartRest.resetLearned(for: item.id)
        withAnimation(.easeInOut(duration: 0.2)) {
            learnedExercises = BojiSmartRest.allLearnedExercises()
        }
        BojiHaptics.tick()
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(BojiColor.textSecondary)
            .padding(.horizontal, ListMetrics.sectionHeaderInset)
    }

    private func refreshState() {
        let recent = (1...14).compactMap { offset in
            ClubDates.calendar.date(byAdding: .day, value: -offset, to: Date()).flatMap { health.summary(for: $0) }
        }
        BojiSmartRest.updateRecovery(today: health.summary(for: Date()), recent: recent)
        learnedExercises = BojiSmartRest.allLearnedExercises()
    }
}

private struct ClubDateRoute: Identifiable {
    let id = UUID()
    let date: Date
}

struct ClubAIGenerationSettingsView: View {
    var anchor: ClubAIAnchor = .settings
    @EnvironmentObject private var automation: ClubAutomationService
    @EnvironmentObject private var ai: AIService
    @EnvironmentObject private var health: HealthDataService
    @EnvironmentObject private var account: AccountService
    @EnvironmentObject private var notifications: AppNotificationService

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    section("日报", id: "daily") {
                        if !ai.routingConsentGranted {
                            ClubListCustomRow {
                                FeatureAuthorizationNotice(topic: .cloudAI, detail: "开启云端 AI 后，日报和周报才会按设置生成。")
                            }
                            AppListHairline()
                        }
                        ClubListToggleRow(symbol: "doc.text", title: "自动生成", isOn: settingBinding(\.dailyEnabled))
                            .disabled(!ai.routingConsentGranted)
                        AppListHairline()
                        ClubListCustomRow {
                            HStack {
                                Text("时间")
                                    .font(.system(size: ListMetrics.titleFontSize))
                                    .foregroundStyle(BojiColor.textPrimary)
                                Spacer()
                                Picker("生成时间", selection: settingBinding(\.dailyChoice215)) {
                                    ForEach(ClubAutomationSettings.choices215, id: \.self) { value in
                                        Text(ClubAutomationSettings.label215(value)).tag(value)
                                    }
                                }
                                .pickerStyle(.menu)
                                .disabled(!ai.routingConsentGranted)
                            }
                            if automation.settings.dayShift215 == 1 {
                                Text("次日按昨天已同步的记录生成，归入昨天。迟到的记录可在日报中重新生成。").font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                    section("周报", id: "weekly") {
                        ClubListToggleRow(symbol: "calendar", title: "自动生成", subtitle: "固定每周一", isOn: settingBinding(\.weeklyEnabled))
                            .disabled(!ai.routingConsentGranted)
                        AppListHairline()
                        ClubListCustomRow {
                            HStack {
                                Text("时间")
                                    .font(.system(size: ListMetrics.titleFontSize))
                                    .foregroundStyle(BojiColor.textPrimary)
                                Spacer()
                                Picker("时间", selection: settingBinding(\.weeklyHour)) {
                                    ForEach(Array(6...12), id: \.self) { value in
                                        Text(String(format: "%02d:00", value)).tag(value)
                                    }
                                }
                                .pickerStyle(.menu)
                                .disabled(!ai.routingConsentGranted)
                            }
                        }
                    }
                    section("数据范围", id: "scope") {
                        ClubListToggleRow(symbol: "dumbbell", title: "训练", isOn: settingBinding(\.includeTrainingAnalysis))
                        AppListHairline()
                        ClubListToggleRow(symbol: "fork.knife", title: "饮食", isOn: settingBinding(\.includeNutritionAnalysis))
                        AppListHairline()
                        ClubListToggleRow(symbol: "applewatch", title: "健康与手表", subtitle: "步数、睡眠、心率会发给 AI 分析", isOn: settingBinding(\.includeHealthRecovery))
                        AppListHairline()
                        ClubListToggleRow(symbol: "slider.horizontal.3", title: "调整建议", isOn: settingBinding(\.includeAdjustmentProposals))
                    }
                    section("通知", id: "notify") {
                        // #10：系统通知被关掉时，日报写好了也收不到——直接在这里告诉用户并给入口。
                        if notifications.authorizationStatus == .denied {
                            ClubListCustomRow {
                                HStack {
                                    Label("系统通知已关闭，报告写好时收不到提醒", systemImage: "bell.slash")
                                        .font(.system(size: 15)).foregroundStyle(Color.orange)
                                    Spacer()
                                    Button("去开启") {
                                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                                    }
                                    .font(.system(size: 15, weight: .semibold))
                                }
                            }
                            AppListHairline()
                        } else if notifications.authorizationStatus == .notDetermined {
                            ClubListCustomRow {
                                HStack {
                                    Text("开启通知，报告写好第一时间提醒")
                                        .font(.system(size: 15)).foregroundStyle(BojiColor.textSecondary)
                                    Spacer()
                                    Button("允许通知") { Task { await notifications.requestAuthorization() } }
                                        .font(.system(size: 15, weight: .semibold))
                                }
                            }
                            AppListHairline()
                        }
                        // BUILD178f #7：完成通知与免打扰统一在「通知与提醒」里设置，这里只显示状态并直达。
                        ClubListNavRow(symbol: "bell.badge", title: "完成通知与免打扰",
                                       statusText: notifyStatusText) {
                            NotificationSettingsView()
                        }
                    }
                    if let quiet = quietWarning {
                        Label(quiet, systemImage: "moon.zzz.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.orange)
                            .padding(.horizontal, ListMetrics.sectionHeaderInset)
                    }
                }
                .padding(.vertical, 16)
            }
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle("生成设置")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                let id: String
                switch anchor {
                case .dailyRule: id = "daily"
                case .weeklyRule: id = "weekly"
                case .scope: id = "scope"
                case .notify: id = "notify"
                default: id = "daily"
                }
                DispatchQueue.main.async { proxy.scrollTo(id, anchor: .top) }
            }
        }
    }

    private var notifyStatusText: String {
        if notifications.authorizationStatus == .denied { return "系统已关闭" }
        switch (notifications.dailyReportEnabled, notifications.weeklyReviewEnabled) {
        case (true, true): return "日报和周报"
        case (true, false): return "仅日报"
        case (false, true): return "仅周报"
        default: return "已关闭"
        }
    }

    private var quietWarning: String? {
        let s = automation.settings
        guard s.quietEnabled else { return nil }
        func inQuiet(_ hour: Int) -> Bool {
            s.quietStart < s.quietEnd ? (s.quietStart..<s.quietEnd).contains(hour) : (hour >= s.quietStart || hour < s.quietEnd)
        }
        if s.dailyEnabled, inQuiet(s.dailyHour) {
            return "\(String(format: "%02d:00", s.dailyHour)) 在免打扰时段（\(String(format: "%02d:00", s.quietStart))–\(String(format: "%02d:00", s.quietEnd))）内：定时日报在设定的整点至该小时结束前生成会照常推送；超时后补写的报告会延至 \(String(format: "%02d:00", s.quietEnd)) 通知。"
        }
        if s.weeklyEnabled, inQuiet(s.weeklyHour) {
            return "周报 \(String(format: "%02d:00", s.weeklyHour)) 在免打扰时段内：周一设定的整点至该小时结束前生成会照常推送，其他时段补写将延至 \(String(format: "%02d:00", s.quietEnd)) 通知。"
        }
        return nil
    }

    private func section<Content: View>(_ title: String, id: String, @ViewBuilder content: @escaping () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ClubAISectionHeader(title: title)
                .padding(.horizontal, ListMetrics.sectionHeaderInset)
            AppListCard { content() }
        }
        .id(id)
    }

    private func settingBinding<T>(_ keyPath: WritableKeyPath<ClubAutomationSettings, T>) -> Binding<T> {
        Binding(get: { automation.settings[keyPath: keyPath] }, set: { newValue in
            guard let owner = account.user?.id else { return }
            var next = automation.settings
            next[keyPath: keyPath] = newValue
            automation.update(next, expectedOwner: owner)
        })
    }
}

// MARK: - BUILD170：Club AI 实验室首访整屏引导

/// 6 幕、可交互、随时可跳过。讲清楚：Club AI 为什么存在、数据从哪来、日报与周报的规则、
/// 训练里的小工具怎么用，以及实验室会为了大家的进步持续发明新功能。
/// 时间读用户设置（不写死 22:00）；「减弱动态效果」打开时只做淡入淡出。
struct ClubLabIntroExperience: View {
    let dailyHour: Int
    let weeklyHour: Int
    let dailyEnabled: Bool
    let weeklyEnabled: Bool
    let onFinish: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var page = 0
    private let pageCount = 6

    var body: some View {
        ZStack {
            BojiColor.pageBackground.ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Text("Club AI 实验室")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(BojiColor.textSecondary)
                    Spacer()
                    if page < pageCount - 1 {
                        Button("跳过") { finish() }
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 12)

                TabView(selection: $page) {
                    ClubLabIntroPage(eyebrow: "Club AI", title: "把你的记录，\n变成下一步。",
                                     detail: "训练、饮食、体重连起来看：进步在哪，卡在哪。") {
                        ClubLabGatherOrb(active: page == 0, reduceMotion: reduceMotion)
                    }.tag(0)
                    ClubLabIntroPage(eyebrow: "数据", title: "记得越全，\n说得越准。",
                                     detail: "只用你确认过的记录和授权过的数据。") {
                        ClubLabSourcesDemo()
                    }.tag(1)
                    ClubLabIntroPage(eyebrow: "日报", title: dailyEnabled ? "\((6...10).contains(dailyHour) ? "次日" : "当天") \(String(format: "%02d:00", dailyHour))，\n一份完整简报。" : "日报，\n想看就生成。",
                                     detail: "今天练了什么、吃得够不够、恢复怎么样，一页看完。") {
                        ClubLabDayTimeline(hour: dailyHour)
                    }.tag(2)
                    ClubLabIntroPage(eyebrow: "周报", title: weeklyEnabled ? "每周一 \(String(format: "%02d:00", weeklyHour))，\n复盘上一周。" : "周报，\n看一周的趋势。",
                                     detail: "附带下周的调整建议，你同意才会改计划。左右滑动试试。") {
                        ClubLabProposalDemo()
                    }.tag(3)
                    ClubLabIntroPage(eyebrow: "训练中", title: "专心练，\n剩下的交给它。",
                                     detail: "智能休息计时、手表自动数次数、AirPods 点头记组。点卡片试试。") {
                        ClubLabToolsDemo()
                    }.tag(4)
                    ClubLabIntroPage(eyebrow: "持续更新", title: "新功能，\n来自你的反馈。",
                                     detail: "遇到问题随时告诉我们。") {
                        ClubLabInventionTimeline()
                    }.tag(5)
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .animation(reduceMotion ? .easeInOut(duration: 0.2) : .snappy(duration: 0.35), value: page)

                VStack(spacing: 16) {
                    HStack(spacing: 6) {
                        ForEach(0..<pageCount, id: \.self) { index in
                            Capsule()
                                .fill(index == page ? BojiColor.inkPrimary : BojiColor.textPrimary.opacity(0.15))
                                .frame(width: index == page ? 18 : 6, height: 6)
                        }
                    }
                    .animation(.snappy(duration: 0.25), value: page)
                    Button {
                        BojiHaptics.tick()
                        if page < pageCount - 1 { page += 1 } else { finish() }
                    } label: {
                        Text(page < pageCount - 1 ? "继续" : "开始使用")
                    }
                    .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .large, fillsWidth: true))
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 20)
            }
        }
    }

    private func finish() {
        BojiHaptics.success()
        onFinish()
    }
}

private struct ClubLabIntroPage<Stage: View>: View {
    let eyebrow: String
    let title: String
    let detail: String
    @ViewBuilder var stage: () -> Stage

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            stage()
                .frame(maxWidth: .infinity)
                .frame(height: 300)
                .padding(.top, 8)
            Spacer(minLength: 12)
            Text(eyebrow)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(BojiColor.textSecondary)
                .padding(.bottom, 8)
            Text(title)
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(BojiColor.textPrimary)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 12)
            Text(detail)
                .font(.system(size: 15))
                .foregroundStyle(BojiColor.textSecondary)
                .lineSpacing(5)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 12)
        }
        .padding(.horizontal, 28)
    }
}

/// 第 1 幕：散落的点慢慢聚成一个球——一条条零散记录，被连成一个整体。
private struct ClubLabGatherOrb: View {
    let active: Bool
    let reduceMotion: Bool
    @State private var start = Date()
    private let seeds: [(Double, Double, Double)] = (0..<90).map { i in
        let a = Double(i) * 2.399963
        return (cos(a) * (0.6 + Double(i % 7) * 0.08), sin(a) * (0.6 + Double(i % 5) * 0.1), Double(i) / 90)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !active || reduceMotion)) { context in
            let elapsed = reduceMotion ? 10 : context.date.timeIntervalSince(start)
            let p = min(1, max(0, elapsed / 2.4))
            let ease = 1 - pow(1 - p, 3)
            Canvas { ctx, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                let r = min(size.width, size.height) * 0.30
                for (i, seed) in seeds.enumerated() {
                    let golden = Double(i) * 2.399963 + elapsed * 0.25
                    let y = 1 - (Double(i) / Double(seeds.count - 1)) * 2
                    let radius = sqrt(max(0, 1 - y * y))
                    let target = CGPoint(x: c.x + CGFloat(cos(golden) * radius) * r, y: c.y + CGFloat(y) * r)
                    let scatter = CGPoint(x: c.x + CGFloat(seed.0) * size.width * 0.55, y: c.y + CGFloat(seed.1) * size.height * 0.55)
                    let x = scatter.x + (target.x - scatter.x) * CGFloat(ease)
                    let yy = scatter.y + (target.y - scatter.y) * CGFloat(ease)
                    let depth = 0.35 + 0.65 * (sin(golden) * 0.5 + 0.5)
                    let dot = CGFloat(2.2 + depth * 2.6)
                    ctx.fill(Path(ellipseIn: CGRect(x: x - dot / 2, y: yy - dot / 2, width: dot, height: dot)),
                             with: .color(BojiColor.inkPrimary.opacity(0.25 + depth * 0.65 * ease + 0.1)))
                }
            }
        }
        .bojiOnChange(of: active) { _, value in if value { start = Date() } }
        .onAppear { start = Date() }
        .accessibilityHidden(true)
    }
}

/// 第 2 幕：点亮数据源，中间的光球随之变亮。
private struct ClubLabSourcesDemo: View {
    @State private var lit: Set<Int> = [0]
    private let sources: [(String, String)] = [("dumbbell.fill", "训练组"), ("fork.knife", "饮食"), ("scalemass.fill", "体重"), ("heart.fill", "健康与手表")]

    var body: some View {
        VStack(spacing: 28) {
            ZStack {
                Circle()
                    .fill(BojiColor.inkPrimary.opacity(0.06 + Double(lit.count) * 0.06))
                    .frame(width: 120 + CGFloat(lit.count) * 16, height: 120 + CGFloat(lit.count) * 16)
                Circle()
                    .fill(BojiColor.inkPrimary.opacity(0.85))
                    .frame(width: 64, height: 64)
                Text("\(lit.count * 25)%")
                    .font(.system(size: 17, weight: .bold).monospacedDigit())
                    .foregroundStyle(BojiColor.invertedInk)
                    .contentTransition(.numericText())
            }
            .animation(.snappy(duration: 0.35), value: lit)
            HStack(spacing: 10) {
                ForEach(Array(sources.enumerated()), id: \.offset) { index, item in
                    let on = lit.contains(index)
                    Button {
                        BojiHaptics.selection()
                        if on { lit.remove(index) } else { lit.insert(index) }
                    } label: {
                        VStack(spacing: 6) {
                            Image(systemName: item.0).font(.system(size: 17, weight: .semibold))
                            Text(item.1).font(.system(size: 13, weight: .medium))
                        }
                        .foregroundStyle(on ? BojiColor.invertedInk : BojiColor.textPrimary)
                        .frame(maxWidth: .infinity, minHeight: 64)
                        .background(on ? BojiColor.inkPrimary : BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .buttonStyle(.bojiTap)
                }
            }
        }
    }
}

/// 第 3 幕：拖动一天的时间轴，看日报什么时候写、什么时候提醒。
private struct ClubLabDayTimeline: View {
    let hour: Int
    @State private var value: Double = 14

    private var state: (String, String) {
        let h = Int(value)
        if h < hour { return ("pencil.and.list.clipboard", "白天：照常记录训练和饮食") }
        if Double(h) < Double(hour) + 0.25 { return ("sparkles", "\(String(format: "%02d:00", hour))：开始根据已同步记录生成日报") }
        return ("bell.badge.fill", "\(String(format: "%02d:15", hour))：写好了，提醒你来看")
    }

    var body: some View {
        VStack(spacing: 26) {
            VStack(spacing: 10) {
                Image(systemName: state.0)
                    .font(.system(size: 40, weight: .semibold))
                    .foregroundStyle(BojiColor.inkPrimary)
                    .contentTransition(.bojiReplace)
                    .frame(height: 50)
                Text(state.1)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
            }
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity)
            .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: ListMetrics.cardCornerRadius, style: .continuous))
            VStack(spacing: 6) {
                Slider(value: $value, in: 6...23.75)
                    .tint(BojiColor.inkPrimary)
                HStack {
                    Text("06:00"); Spacer(); Text(String(format: "%02d:%02d", Int(value), Int((value - floor(value)) * 60))).fontWeight(.semibold); Spacer(); Text("24:00")
                }
                .font(.system(size: 13).monospacedDigit())
                .foregroundStyle(BojiColor.textSecondary)
            }
        }
        .bojiOnChange(of: Int(value * 4)) { _, _ in BojiHaptics.selection() }
    }
}

/// 第 4 幕：周报调整提案——右滑采纳，左滑先不。
private struct ClubLabProposalDemo: View {
    @State private var offset: CGFloat = 0
    @State private var verdict: String?

    var body: some View {
        VStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 10) {
                Text("下周调整提案")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(BojiColor.textSecondary)
                Text("卧推 4×8 做满了两周，下周加到 62.5 kg")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                Text("依据：近 2 周 6 组全部达到目标次数，RPE 平均 7.5")
                    .font(.system(size: 13))
                    .foregroundStyle(BojiColor.textSecondary)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: ListMetrics.cardCornerRadius, style: .continuous))
            .overlay(alignment: .topTrailing) {
                if let verdict {
                    Text(verdict)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(BojiColor.invertedInk)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(verdict == "已采纳" ? BojiColor.emerald : BojiColor.textTertiary, in: Capsule())
                        .padding(12)
                }
            }
            .rotationEffect(.degrees(Double(offset / 30)))
            .offset(x: offset)
            .gesture(
                DragGesture()
                    .onChanged { offset = $0.translation.width }
                    .onEnded { value in
                        if value.translation.width > 90 { verdict = "已采纳"; BojiHaptics.success() }
                        else if value.translation.width < -90 { verdict = "先不改"; BojiHaptics.tick() }
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) { offset = 0 }
                    }
            )
            HStack {
                Label("先不改", systemImage: "arrow.left")
                Spacer()
                Label("采纳", systemImage: "arrow.right")
            }
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(BojiColor.textTertiary)
            .padding(.horizontal, 8)
        }
    }
}

/// 第 5 幕：三个能点的小演示。
private struct ClubLabToolsDemo: View {
    @State private var restRevealed = false
    @State private var reps = 0
    @State private var nod = false

    var body: some View {
        VStack(spacing: 10) {
            toolRow(symbol: "timer", title: "智能休息", detail: restRevealed ? "这一组比上一组掉力 8% → 多休 20 秒" : "轻点看它怎么算") {
                withAnimation(.snappy) { restRevealed.toggle() }
            }
            toolRow(symbol: "applewatch", title: "手表计次", detail: reps == 0 ? "轻点模拟做一次" : "已数到 \(reps) 次") {
                reps = reps >= 12 ? 0 : reps + 1
            }
            toolRow(symbol: "airpodspro", title: "AirPods 点头确认", detail: nod ? "点头 → 这一组已确认" : "轻点模拟点头") {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.5)) { nod.toggle() }
            }
            .rotation3DEffect(.degrees(nod ? 8 : 0), axis: (x: 1, y: 0, z: 0))
        }
    }

    private func toolRow(symbol: String, title: String, detail: String, action: @escaping () -> Void) -> some View {
        Button {
            BojiHaptics.tick()
            action()
        } label: {
            HStack(spacing: 16) {
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(BojiColor.textPrimary)
                    Text(detail).font(.system(size: 13).monospacedDigit()).foregroundStyle(BojiColor.textSecondary)
                        .contentTransition(.numericText())
                }
                Spacer()
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 64)
            .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.bojiTap)
    }
}

/// 第 7 幕：已经发明的功能 + 空着的「下一个」。
private struct ClubLabInventionTimeline: View {
    private let items: [(String, String)] = [
        ("doc.text", "每日简报"), ("calendar", "每周复盘与调整提案"), ("timer", "智能休息"),
        ("applewatch", "手表动作识别"), ("airpodspro", "AirPods 点头确认与跑姿")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(spacing: 14) {
                    Circle().fill(BojiColor.inkPrimary).frame(width: 8, height: 8).frame(width: 24)
                    Image(systemName: item.0).font(.system(size: 15, weight: .semibold)).foregroundStyle(BojiColor.textSecondary)
                    Text(item.1).font(.system(size: 15, weight: .medium)).foregroundStyle(BojiColor.textPrimary)
                    Spacer()
                }
                .frame(height: 44)
            }
            HStack(spacing: 14) {
                Circle().strokeBorder(BojiColor.inkPrimary, style: StrokeStyle(lineWidth: 1.5, dash: [3, 3])).frame(width: 12, height: 12).frame(width: 24)
                Text("下一个，正在实验室里")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                Spacer()
            }
            .frame(height: 52)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: ListMetrics.cardCornerRadius, style: .continuous))
    }
}


// MARK: - #10 日报 / 周报发现引导
// 新用户很难知道有日报、周报：入口只在 Club AI 实验室里。这里集中放所有「让用户发现」的小入口，
// 每个入口都只在发现期出现（还没看过 / 刚生成），用户点过或关掉就不再打扰。

@MainActor
enum BojiReportDiscovery {
    private static func key(_ owner: Int?, _ name: String) -> String { "boji.discover.v1.\(owner ?? 0).\(name)" }
    static func flag(_ name: String, owner: Int?) -> Bool { UserDefaults.standard.bool(forKey: key(owner, name)) }
    static func mark(_ name: String, owner: Int?) { UserDefaults.standard.set(true, forKey: key(owner, name)) }

    /// 已生成过多少份日报（只数成功、未删除的）。
    static func dailyReportCount(ai: AIService, store: AppStore) -> Int {
        ReportHistory.visible(ai.jobs, deleted: Set(store.state.deletedAIJobIDs ?? [])).count
    }
    /// 是否还处在「发现期」：总共生成过不到 3 份日报。
    static func isDiscovering(ai: AIService, store: AppStore) -> Bool { dailyReportCount(ai: ai, store: store) < 3 }

    /// 上周周报（与 WeeklyReportPage 共用同一套按 weekEndingKey 的最新任务解析规则）。
    static func lastWeeklyKey(now: Date = Date()) -> String { ClubDates.key(WeeklyReportWindow.previous(now: now).end) }
    static func weeklyJobs(for weekEndingKey: String, ai: AIService, store: AppStore) -> [AILocalJob] {
        let deleted = Set(store.state.deletedAIJobIDs ?? [])
        var matched = ai.jobs.filter {
            $0.request.kind == "coach"
            && $0.request.date == weekEndingKey
            && ($0.request.payload["purpose"]?.string == "weekly" || $0.result?.coach?.purpose == "weekly")
            && !deleted.contains($0.id)
            && !["deleted", "discarded"].contains($0.status)
        }.sorted { $0.created > $1.created }
        if let owner = store.editingAccountID {
            let autoID = ClubAutomaticReports.jobID(owner: owner, mode: "weekly", key: weekEndingKey)
            if !deleted.contains(autoID),
               !matched.contains(where: { $0.id == autoID }),
               let autoJob = ai.job(autoID),
               !["deleted", "discarded"].contains(autoJob.status) {
                matched.append(autoJob)
                matched.sort { $0.created > $1.created }
            }
        }
        return matched
    }
    static func bestWeeklyJob(for weekEndingKey: String, ai: AIService, store: AppStore) -> AILocalJob? {
        let matched = weeklyJobs(for: weekEndingKey, ai: ai, store: store)
        if let succeeded = matched.first(where: { $0.status == "succeeded" && $0.result?.coach?.answer.isEmpty == false }) {
            return succeeded
        }
        if let inflight = matched.first(where: { !$0.isTerminal }) {
            return inflight
        }
        return matched.first
    }
    static func lastWeeklyJob(ai: AIService, store: AppStore, now: Date = Date()) -> AILocalJob? {
        bestWeeklyJob(for: lastWeeklyKey(now: now), ai: ai, store: store)
    }
    static func lastWeeklyReady(ai: AIService, store: AppStore, now: Date = Date()) -> Bool {
        guard let job = lastWeeklyJob(ai: ai, store: store, now: now) else { return false }
        return job.status == "succeeded" && job.result?.coach?.answer.isEmpty == false
            && !(store.state.deletedAIJobIDs ?? []).contains(job.id)
    }
    /// 周一到周三：本周还算「刚出上周复盘」的时间段。
    static func isEarlyWeek(_ now: Date = Date()) -> Bool {
        let weekday = ClubDates.calendar.component(.weekday, from: now) // 1 = 周日，2 = 周一
        return (2...4).contains(weekday)
    }
    static func hourText(_ hour: Int) -> String { String(format: "%02d:00", hour) }
}

/// ① 训练完成页：告诉用户今晚几点会写好日报；没开自动日报时一键打开；可直接改时间。
struct BojiReportScheduleInline: View {
    @EnvironmentObject private var automation: ClubAutomationService
    @EnvironmentObject private var account: AccountService
    @EnvironmentObject private var ai: AIService
    @EnvironmentObject private var notifications: AppNotificationService

    private func update(_ change: (inout ClubAutomationSettings) -> Void) {
        guard let owner = account.user?.id else { return }
        var next = automation.settings
        change(&next)
        automation.update(next, expectedOwner: owner)
        BojiHaptics.selection()
    }

    private var notificationsOff: Bool {
        notifications.authorizationStatus == .denied || !notifications.dailyReportEnabled
    }

    var body: some View {
        if ai.routingConsentGranted {
            scheduleControls
        } else {
            FeatureAuthorizationNotice(topic: .cloudAI, detail: "开启云端 AI 后，才能按时自动生成日报。")
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
        }
    }

    private var scheduleControls: some View {
        HStack(spacing: 10) {
            Image(systemName: automation.settings.dailyEnabled ? "clock.badge.checkmark" : "clock")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(automation.settings.dailyEnabled ? BojiColor.emerald : BojiColor.textSecondary)
            if automation.settings.dailyEnabled {
                Text(notificationsOff ? "到点自动生成（通知未开）" : "到点自动生成并通知你")
                    .font(.system(size: 13))
                    .foregroundStyle(BojiColor.textSecondary)
                Spacer(minLength: 4)
                Menu {
                    Picker("日报时间", selection: Binding(get: { automation.settings.dailyChoice215 }, set: { h in update { $0.dailyChoice215 = h } })) {
                        ForEach(ClubAutomationSettings.choices215, id: \.self) { Text(ClubAutomationSettings.label215($0)).tag($0) }
                    }
                    Button("关闭自动日报", role: .destructive) { update { $0.dailyEnabled = false } }
                } label: {
                    HStack(spacing: 3) {
                        Text("\(automation.settings.timeText215)")
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .bold))
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(BojiColor.subtleSurface, in: Capsule())
                }
            } else {
                Text("还没开启自动日报")
                    .font(.system(size: 13))
                    .foregroundStyle(BojiColor.textSecondary)
                Spacer(minLength: 4)
                Button {
                    update { $0.dailyEnabled = true }
                    if notifications.authorizationStatus == .notDetermined {
                        Task { await notifications.requestAuthorization() }
                    }
                } label: {
                    Text("开启")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(BojiColor.invertedInk)
                        .padding(.horizontal, 14).padding(.vertical, 5)
                        .bojiProminentGlass(in: Capsule(), interactive: true)
                }
                .buttonStyle(.bojiTap)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

/// BUILD182 #14：训练完成页「今天的日报」——原来是「这场训练会写进今晚日报」跳转卡 + 「到点自动生成并通知你」时间条两个框，
/// 合成一张：左边大号时间做视觉锚点，右边一句话；下面一行「现在就生成 / 改时间 / 自动生成开关」。
struct BojiTonightReportCard: View {
    /// BUILD188 #4：默认不显示「现在就生成」（训练完成页去掉了）；别处要用时传 `showsGenerateNow: true`。
    var showsGenerateNow = false
    var onGenerateNow: () -> Void = {}
    @EnvironmentObject private var automation: ClubAutomationService
    @EnvironmentObject private var account: AccountService
    @EnvironmentObject private var ai: AIService
    @EnvironmentObject private var notifications: AppNotificationService

    private var enabled: Bool { automation.settings.dailyEnabled }
    private var notificationsOff: Bool {
        notifications.authorizationStatus == .denied || !notifications.dailyReportEnabled
    }

    private func update(_ change: (inout ClubAutomationSettings) -> Void) {
        guard let owner = account.user?.id else { return }
        var next = automation.settings
        change(&next)
        automation.update(next, expectedOwner: owner)
        BojiHaptics.selection()
    }

    private var enabledBinding: Binding<Bool> {
        Binding(get: { automation.settings.dailyEnabled }, set: { on in
            update { $0.dailyEnabled = on }
            if on, notifications.authorizationStatus == .notDetermined {
                Task { await notifications.requestAuthorization() }
            }
        })
    }

    var body: some View {
        Group {
            if ai.routingConsentGranted {
                scheduleControls
            } else {
                FeatureAuthorizationNotice(topic: .cloudAI, detail: "开启云端 AI 后，这场训练就可以写进 AI 日报。")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: ListMetrics.cardCornerRadius, style: .continuous))
        .animation(.smooth(duration: 0.25), value: enabled)
    }

    private var scheduleControls: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(enabled ? BojiReportDiscovery.hourText(automation.settings.dailyHour) : "—:—")
                        .font(.system(size: 34, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(enabled ? BojiColor.textPrimary : BojiColor.textTertiary)
                        .contentTransition(.numericText())
                    Text(automation.settings.dayShift215 == 1 ? "次日" : "当天")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(BojiColor.textTertiary)
                }
                .frame(width: 96, alignment: .leading)
                Rectangle().fill(BojiColor.listDivider).frame(width: 0.5, height: 44)
                VStack(alignment: .leading, spacing: 4) {
                    Text(enabled ? "这场训练会写进今天的日报" : "这场训练可以写进今天的日报")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    if enabled && notificationsOff {
                        Button {
                            if notifications.authorizationStatus == .notDetermined {
                                Task { await notifications.requestAuthorization() }
                            } else if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        } label: {
                            Text("通知未开，去开启")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Color.orange)
                        }
                        .buttonStyle(.bojiTap)
                    } else {
                        Text(enabled ? "到点自动生成，并通知你" : "打开自动生成，每天写好日报")
                            .font(.system(size: 13))
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 10) {
                if showsGenerateNow {
                    Button {
                        BojiHaptics.tick()
                        onGenerateNow()
                    } label: {
                        Text("现在就生成")
                    }
                    .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .small))
                }
                if enabled {
                    Menu {
                        Picker("日报时间", selection: Binding(get: { automation.settings.dailyChoice215 }, set: { h in update { $0.dailyChoice215 = h } })) {
                            ForEach(ClubAutomationSettings.choices215, id: \.self) { Text(ClubAutomationSettings.label215($0)).tag($0) }
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Text("改时间")
                            Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .bold))
                        }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(BojiColor.textSecondary)
                    }
                }
                Spacer(minLength: 4)
                Text("自动生成")
                    .font(.system(size: 13))
                    .foregroundStyle(BojiColor.textSecondary)
                Toggle("自动生成日报", isOn: enabledBinding)
                    .labelsHidden()
                    .tint(BojiColor.emerald)
            }
        }
    }
}

/// ③ 训练页顶部（周一到周三）：上周复盘已就绪 / 去生成 / 开启自动周报。
struct BojiWeeklyReadyCard: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var ai: AIService
    @EnvironmentObject private var automation: ClubAutomationService
    @EnvironmentObject private var account: AccountService
    @State private var showWeekly = false
    @State private var dismissedTick = 0

    private var weekKey: String { BojiReportDiscovery.lastWeeklyKey() }
    private var owner: Int? { store.editingAccountID }
    private var ready: Bool { BojiReportDiscovery.lastWeeklyReady(ai: ai, store: store) }
    private var generating: Bool {
        guard let job = BojiReportDiscovery.lastWeeklyJob(ai: ai, store: store) else { return false }
        return !job.isTerminal
    }
    /// 上周至少练了 2 天或记了 3 天饮食，才值得提示「去生成」（和自动周报的门槛一致）。
    private var hasEnoughData: Bool {
        let window = WeeklyReportWindow.previous()
        let days = WeeklyReportWindow.days(in: window.start, end: window.end).map { store.log(for: $0) }
        return ClubAutomationRules.weeklyHasEnough(days)
    }
    private var visible: Bool {
        _ = dismissedTick
        guard BojiReportDiscovery.isEarlyWeek(),
              !BojiReportDiscovery.flag("weekly.card.\(weekKey)", owner: owner) else { return false }
        return ready || generating || hasEnoughData
    }

    var body: some View {
        if visible {
            HStack(spacing: 12) {
                Image(systemName: ready ? "calendar.badge.checkmark" : "calendar")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(ready ? BojiColor.emerald : BojiColor.textPrimary)
                    .frame(width: 40, height: 40)
                    .background(BojiColor.subtleSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(ready ? "上周复盘已就绪" : generating ? "上周复盘生成中…" : "上周复盘可以生成了")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                    Text(ready ? "训练量、饮食达标和下周调整建议" :
                            automation.settings.weeklyEnabled ? "看一整周的趋势和下周建议" : "开启后每周一 \(BojiReportDiscovery.hourText(automation.settings.weeklyHour)) 自动生成")
                        .font(.system(size: 13))
                        .foregroundStyle(BojiColor.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Button {
                    BojiHaptics.tick()
                    if !automation.settings.weeklyEnabled, let id = account.user?.id {
                        var next = automation.settings; next.weeklyEnabled = true
                        automation.update(next, expectedOwner: id)
                    }
                    showWeekly = true
                } label: {
                    Text(ready ? "查看" : generating ? "进度" : "去看看")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(BojiColor.invertedInk)
                        .padding(.horizontal, 14).padding(.vertical, 6)
                        .bojiProminentGlass(in: Capsule(), interactive: true)
                }
                .buttonStyle(.bojiTap)
                Button {
                    BojiHaptics.tick()
                    BojiReportDiscovery.mark("weekly.card.\(weekKey)", owner: owner)
                    withAnimation(.snappy) { dismissedTick &+= 1 }
                } label: {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .bold))
                        .foregroundStyle(BojiColor.textTertiary)
                        .frame(width: 28, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.bojiTap)
                .accessibilityLabel("本周不再提示")
            }
            .padding(14)
            .clubGlassEffect(in: RoundedRectangle(cornerRadius: ListMetrics.cardCornerRadius, style: .continuous))
            .transition(.opacity.combined(with: .move(edge: .top)))
            .sheet(isPresented: $showWeekly, onDismiss: {
                if ready { BojiReportDiscovery.mark("weekly.card.\(weekKey)", owner: owner); dismissedTick &+= 1 }
            }) {
                NavigationStack {
                    WeeklyReportPage(weekEndingKey: weekKey)
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { showWeekly = false } } }
                }
            }
        }
    }
}


/// ⑥ 「我的」页「日报与周报」一行右侧的状态文字（单独订阅自动化设置，「我的」页本身不跟着刷新）。
struct BojiReportScheduleSummaryText: View {
    @EnvironmentObject private var automation: ClubAutomationService
    @EnvironmentObject private var notifications: AppNotificationService
    var body: some View {
        let s = automation.settings
        let text: String = {
            if notifications.authorizationStatus == .denied && (s.dailyEnabled || s.weeklyEnabled) { return "通知未开启" }
            switch (s.dailyEnabled, s.weeklyEnabled) {
            case (true, true): return "\(s.timeText215)  周一"
            case (true, false): return "\(s.timeText215)"
            case (false, true): return "仅周报"
            default: return "未开启"
            }
        }()
        Text(text)
            .font(.system(size: ListMetrics.trailingFontSize))
            .foregroundStyle(text == "通知未开启" ? Color.orange : BojiColor.textSecondary)
            .lineLimit(1)
    }
}

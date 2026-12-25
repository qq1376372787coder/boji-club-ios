import SwiftUI
import PhotosUI
import UIKit

@available(*, deprecated, message: "问卷入口已下线，历史结果仍从往期周报只读打开。")
struct WeeklyReviewHistoryDetail: View {
    let review: WeeklyReview
    @EnvironmentObject private var weekly: WeeklyReviewService
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var health: HealthDataService
    @Environment(\.dismiss) private var dismiss
    @Environment(\.bojiTheme) private var theme
    @AppStorage("report.reading.font-size") private var fontSize = 17
    @State private var ownerID: Int?
    @State private var shareDraft: ShareDraft?
    @State private var selectedTab = "all"
    @State private var focusedLineID: String?

    private static let sectionTabs: [BojiReportSectionTab] = [
        BojiReportSectionTab(id: "all", title: "全部", symbol: "doc.richtext"),
        BojiReportSectionTab(id: "overview", title: "周览", symbol: "sparkles"),
        BojiReportSectionTab(id: "training", title: "训练", symbol: "dumbbell.fill"),
        BojiReportSectionTab(id: "nutrition", title: "营养", symbol: "fork.knife"),
        BojiReportSectionTab(id: "body", title: "体态", symbol: "figure.stand"),
        BojiReportSectionTab(id: "plan", title: "下周", symbol: "calendar.badge.plus")
    ]

    private var current: WeeklyReview? {
        WeeklyVersions.visible(days: store.state.days, local: weekly.reviews,
            deletedJobIDs: Set(store.state.deletedAIJobIDs ?? [])).first { $0.id == review.id }
    }
    private func previousFor(_ cur: WeeklyReview) -> WeeklyReview? {
        weekly.reviews
            .filter { $0.id != cur.id && $0.date < cur.date && !$0.photos.isEmpty && $0.result != nil }
            .sorted { $0.date > $1.date }
            .first
    }
    private var readingSize: CGFloat { CGFloat([15,17,19,21].contains(fontSize) ? fontSize : 17) }

    var body: some View {
        ScrollView {
            if let current, let result = current.result {
                article(current, result: result)
            } else {
                BojiEmptyState("这份周报已移除", systemImage: "doc.text", description: Text("返回报告列表，查看其他分析。"))
                    .padding(.top, 60)
            }
        }
        .background(Color.appBackground.ignoresSafeArea())
        .navigationTitle("周报").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let current, let result = current.result {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { prepareShare(current, result: result) } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel("生成周报分享海报")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("阅读字号", selection: $fontSize) {
                        Text("紧凑").tag(15); Text("标准").tag(17)
                        Text("舒适").tag(19); Text("更大").tag(21)
                    }
                } label: { Image(systemName: "textformat.size") }.accessibilityLabel("调整阅读字号")
            }
        }
        .sheet(item: $shareDraft) { ShareCardPreview(draft: $0) }
        .modifier(SoftTopScrollEdge())
        .onAppear { if ownerID == nil { ownerID = store.editingAccountID } }
        .bojiOnChange(of: store.editingAccountID) { _, id in if id != ownerID { shareDraft = nil; dismiss() } }
    }

    private func article(_ current: WeeklyReview, result: WeeklyResult) -> some View {
        let prev = previousFor(current)
        let cycleLabel = current.cycle?.label ?? "截至 \(current.date) 的七天"
        return LazyVStack(alignment: .leading, spacing: 16, pinnedViews: [.sectionHeaders]) {
            Section {
                EmptyView()
            } header: {
                BojiReportSectionNavBar(tabs: Self.sectionTabs, selection: $selectedTab)
                    .padding(.vertical, 4)
                    .background {
                        ZStack {
                            Rectangle()
                                .fill(.ultraThinMaterial)
                                .mask(
                                    LinearGradient(
                                        stops: [
                                            .init(color: .black, location: 0.0),
                                            .init(color: .black, location: 0.72),
                                            .init(color: .clear, location: 1.0)
                                        ],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                            LinearGradient(
                                stops: [
                                    .init(color: Color.appBackground.opacity(0.84), location: 0.0),
                                    .init(color: Color.appBackground.opacity(0.54), location: 0.72),
                                    .init(color: Color.appBackground.opacity(0.0), location: 1.0)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        }
                        .padding(.horizontal, -16)
                        .padding(.bottom, -8)
                        .allowsHitTesting(false)
                    }
            }

            if selectedTab == "all" || selectedTab == "overview" {
                BojiReportHeroCard(
                    badgeText: "周报",
                    title: "这一周的认真，有迹可循",
                    subtitle: "\(cycleLabel)  保存于 \(current.updatedAt.formatted(date: .abbreviated, time: .shortened))",
                    lottieAsset: .checkPop
                )
            }

            BojiWeeklyReportVisualDashboard(
                review: current,
                previousReview: prev,
                healthDays: health.days,
                sectionFilter: selectedTab
            )

            if selectedTab == "all" || selectedTab == "overview" {
                BojiInteractiveReportSection(
                    sectionID: "weekly-summary",
                    title: "本周结论",
                    symbol: "sparkles",
                    text: result.summary,
                    baseSize: readingSize,
                    focusedLineID: $focusedLineID
                ) { secTitle, quote in
                    prepareSectionShare(current, sectionTitle: secTitle, quote: quote)
                }
            }

            if selectedTab == "all" || selectedTab == "training" {
                BojiInteractiveReportSection(
                    sectionID: "weekly-training",
                    title: "训练执行",
                    symbol: "dumbbell.fill",
                    tint: theme.kind == .minimalLab ? DataPalette134.blue : theme.accent,
                    text: result.training,
                    baseSize: readingSize,
                    focusedLineID: $focusedLineID
                ) { secTitle, quote in
                    prepareSectionShare(current, sectionTitle: secTitle, quote: quote)
                }
            }

            if selectedTab == "all" || selectedTab == "nutrition" {
                BojiInteractiveReportSection(
                    sectionID: "weekly-nutrition",
                    title: "饮食记录",
                    symbol: "fork.knife",
                    tint: theme.nutrition,
                    text: result.nutrition,
                    baseSize: readingSize,
                    focusedLineID: $focusedLineID
                ) { secTitle, quote in
                    prepareSectionShare(current, sectionTitle: secTitle, quote: quote)
                }
            }

            if selectedTab == "all" || selectedTab == "body" {
                BojiInteractiveReportSection(
                    sectionID: "weekly-recovery",
                    title: "身体反馈与恢复",
                    symbol: "bed.double.fill",
                    tint: BojiColor.aiViolet,
                    text: result.recovery,
                    baseSize: readingSize,
                    focusedLineID: $focusedLineID
                ) { secTitle, quote in
                    prepareSectionShare(current, sectionTitle: secTitle, quote: quote)
                }

                BojiInteractiveReportSection(
                    sectionID: "weekly-appearance",
                    title: "照片与体态观察",
                    symbol: "person.2.crop.square.stack",
                    tint: BojiColor.aiGold,
                    text: result.appearance,
                    baseSize: readingSize,
                    focusedLineID: $focusedLineID
                ) { secTitle, quote in
                    prepareSectionShare(current, sectionTitle: secTitle, quote: quote)
                }
            }

            if selectedTab == "all" || selectedTab == "plan" {
                BojiInteractiveReportSection(
                    sectionID: "weekly-reason",
                    title: "接下来怎么做",
                    symbol: "arrow.trianglehead.2.clockwise.rotate.90",
                    text: result.reason,
                    baseSize: readingSize,
                    focusedLineID: $focusedLineID
                ) { secTitle, quote in
                    prepareSectionShare(current, sectionTitle: secTitle, quote: quote)
                }

                if !(result.photoFeedback + result.notes).isEmpty {
                    BojiInteractiveReportSection(
                        sectionID: "weekly-notes",
                        title: "分析依据与需要留意的地方",
                        symbol: "checklist",
                        tint: BojiColor.textSecondary,
                        text: (result.photoFeedback + result.notes).joined(separator: "\n"),
                        baseSize: max(14, readingSize - 1),
                        focusedLineID: $focusedLineID
                    )
                }
            }

            Button { prepareShare(current, result: result) } label: {
                Label("生成图文分享海报", systemImage: "square.and.arrow.up")
            }.buttonStyle(SecondaryButton())
        }.padding(ClubUI.pageInset).frame(maxWidth: ClubUI.contentWidth).frame(maxWidth: .infinity, alignment: .center)
    }

    private func weeklyStatsAndArtwork(_ current: WeeklyReview) -> (stats: [String], artwork: UIImage?) {
        BojiReportArtworkRenderer.weeklyStatsAndArtwork(review: current, state: store.state, theme: theme, includeArtwork: true)
    }

    private func prepareShare(_ current: WeeklyReview, result: WeeklyResult) {
        guard let owner = ownerID, owner == store.editingAccountID else { return }
        let sections = ReportShareContent.sections(summary: result.summary, training: result.training,
            nutrition: result.nutrition, recovery: result.recovery, planReason: result.reason)
        let visual = weeklyStatsAndArtwork(current)
        let card = ShareCardView(
            title: current.date + " 周报",
            headline: result.summary,
            stats: visual.stats,
            tagline: "把进步交给时间。",
            sections: sections,
            artwork: visual.artwork,
            themeBadge: theme.badgeSymbol,
            themeTint: theme.kind == .minimalLab ? DataPalette134.blue : theme.accent
        )
        shareDraft = ShareDraft(card: card, ownerID: owner)
    }

    private func prepareSectionShare(_ current: WeeklyReview, sectionTitle: String, quote: String) {
        guard let owner = ownerID, owner == store.editingAccountID else { return }
        let visual = weeklyStatsAndArtwork(current)
        let card = ShareCardView(
            title: current.date + " 周报",
            headline: quote,
            stats: visual.stats,
            tagline: "把进步交给时间。",
            sections: [],
            sectionTitle: sectionTitle,
            artwork: nil,
            themeBadge: theme.badgeSymbol,
            themeTint: theme.kind == .minimalLab ? DataPalette134.blue : theme.accent
        )
        shareDraft = ShareDraft(card: card, ownerID: owner)
    }
}

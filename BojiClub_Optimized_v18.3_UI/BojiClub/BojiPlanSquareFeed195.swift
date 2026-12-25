import SwiftUI

// MARK: - v21：计划广场全面策展重构（真·iOS 原生常驻搜索框 + 官方精选幻灯片轮播 + 社群热门排行榜 + 最新发布 + 全部社区/官方筛选页）

enum BojiPlanCoverTone195 {
    static let shades: [Color] = [Color(white: 0.11), Color(white: 0.24), Color(white: 0.35), Color(white: 0.45), Color(white: 0.54)]

    static func color(for title: String, index: Int) -> Color {
        shades[max(0, index) % shades.count]
    }
}

struct BojiPlanSquareFeed195: View {
    @ObservedObject var model: BojiPlanSquareModel190
    @Binding var composing: Bool
    @EnvironmentObject private var account: AccountService
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var planVault197 = BojiPlanPackVault197.shared

    @State private var query = ""
    @State private var heroIndex = 0
    @State private var showScanner = false

    private static func byHot(_ a: BojiPlanCard190, _ b: BojiPlanCard190) -> Bool {
        if a.hotScore != b.hotScore { return a.hotScore > b.hotScore }
        if a.followers != b.followers { return a.followers > b.followers }
        return (a.publishedAt ?? "") > (b.publishedAt ?? "")
    }

    private static func byLatest(_ a: BojiPlanCard190, _ b: BojiPlanCard190) -> Bool {
        let pa = a.publishedAt ?? ""
        let pb = b.publishedAt ?? ""
        if pa != pb { return pa > pb }
        return a.id > b.id
    }

    private var officialPlans: [BojiPlanCard190] {
        model.plans.filter(\.official).sorted(by: Self.byHot)
    }

    private var communityPlans: [BojiPlanCard190] {
        model.plans.filter { !$0.official }
    }

    private var communityHotRanking: [BojiPlanCard190] {
        Array(communityPlans.sorted(by: Self.byHot).prefix(5))
    }

    private var communityLatest: [BojiPlanCard190] {
        Array(communityPlans.sorted(by: Self.byLatest).prefix(10))
    }

    private var searched: [BojiPlanCard190] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        return model.plans.filter {
            $0.matches215(q) || $0.title.localizedCaseInsensitiveContains(q)
                || $0.plan.detectedRhythmShort.localizedCaseInsensitiveContains(q)
                || $0.plan.detectedRhythmDetail.localizedCaseInsensitiveContains(q)
                || ($0.splitLabel ?? "").localizedCaseInsensitiveContains(q)
                || $0.goal.localizedCaseInsensitiveContains(q)
                || $0.equipmentLabel.localizedCaseInsensitiveContains(q)
                || $0.author.name.localizedCaseInsensitiveContains(q)
        }.sorted(by: Self.byHot)
    }

    private var hairline: Color { Color(uiColor: .separator) }
    private var hairlineH: CGFloat { 1 / UIScreen.main.scale }

    var body: some View {
        ZStack {
            // v22 #13：底层满屏兜底背景 + 强制满宽 ScrollView，根治推入首帧 .loading 塌缩成 252pt 竖条并裁切标题的 Bug
            Color.appBackground.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    switch model.phase {
                    case .idle, .loading:
                        PlanListPlaceholderRows196()
                            .padding(.horizontal, BojiDS3.Space.page)
                            .padding(.top, 12)
                    case .unavailable:
                        PlanNoticeBlock196(title: "计划广场即将开放", subtitle: "成套的分化计划：练几天、练什么、练几周，一眼看清，一键开始。")
                    case .failed(let message):
                        PlanNoticeBlock196(title: "没加载出来", subtitle: message, actionTitle: "重试") {
                            Task { await model.load(account: account) }
                        }
                    default:
                        plazaBody
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 8)
                .padding(.bottom, 48)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
        }
        .navigationTitle("计划广场")
        .navigationBarTitleDisplayMode(.large)
        // v21 #9：纯正 iOS 原生搜索框，displayMode: .always 进入即常驻，无需下拉！
        .searchable(
            text: $query,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: "搜索计划、节奏（如练2休1）、目标或器械"
        )
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    BojiHaptics.tick()
                    showScanner = true
                } label: {
                    Image(systemName: "qrcode.viewfinder")
                }
                .accessibilityLabel("扫一扫导入计划")

                Menu {
                    Button { composing = true } label: { Label("发布我的计划", systemImage: "square.and.arrow.up") }
                    NavigationLink {
                        BojiMyPlansView190()
                            .clubPushDestination132()
                            .toolbar(.hidden, for: .tabBar)
                    } label: { Label("我发布的计划", systemImage: "tray.full") }
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("发布与管理计划")
            }
        }
        .bojiUniversalScanSheet(isPresented: $showScanner)
    }

    // MARK: 主内容流

    @ViewBuilder
    private var plazaBody: some View {
        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            searchResultsSection
        } else if model.plans.isEmpty {
            PlanNoticeBlock196(
                title: "广场暂时空空的",
                subtitle: "把你的训练计划分享出来，成为第一位创作者。",
                actionTitle: "发布我的计划"
            ) {
                composing = true
            }
        } else {
            // ① 顶部：官方精选计划幻灯片轮播 + 查看全部官方计划
            if !officialPlans.isEmpty {
                officialCarouselSection
            }

            // ② 中部：社群热门计划排行榜（App Store Top Charts 风格）
            communityHotRankingSection

            // ③ 下部：最新发布（展示社区自定义封面 / 模板封面与发布时间）
            if !communityLatest.isEmpty {
                communityLatestSection
            }

            // ④ 底部：查看全部社区计划（含全新设计筛选抽屉）
            allCommunityEntryCard
                .padding(.horizontal, BojiDS3.Space.page)
        }
    }

    // MARK: 搜索结果

    private var searchResultsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(searched.isEmpty ? "没有找到「\(query)」" : "搜索结果")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(BojiColor.textPrimary)
                Spacer()
                if !searched.isEmpty {
                    Text("\(searched.count) 套")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(BojiColor.textTertiary)
                }
            }
            .padding(.horizontal, BojiDS3.Space.page)

            if searched.isEmpty {
                PlanNoticeBlock196(title: "换个关键词试试", subtitle: "可以搜分化（如推拉腿）、目标（增肌/减脂）或器械（哑铃/徒手）。")
            } else {
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                    alignment: .leading,
                    spacing: 12
                ) {
                    ForEach(searched) { card in
                        BojiPlanGridCard197(card: card)
                    }
                }
                .padding(.horizontal, BojiDS3.Space.page)
            }
        }
    }

    // MARK: ① 官方精选计划幻灯片轮播

    private var officialCarouselSection: some View {
        let groups: [[BojiPlanCard190]] = ["入门","增肌","专项","居家"].map { group in officialPlans.filter { $0.category215 == group } }
        let slides: [BojiPlanCard190] = [0,1].flatMap { i in groups.compactMap { $0.indices.contains(i) ? $0[i] : nil } }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("官方精选")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(BojiColor.textPrimary)
                Spacer(minLength: 8)
                NavigationLink {
                    BojiPlanCatalogPage197(scope: .official, allPlans: model.plans)
                        .clubPushDestination132()
                        .toolbar(.hidden, for: .tabBar)
                } label: {
                    HStack(spacing: 3) {
                        Text("查看全部")
                            .font(.footnote.weight(.medium))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(BojiColor.textSecondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, BojiDS3.Space.page)

            TabView(selection: $heroIndex) {
                ForEach(Array(slides.enumerated()), id: \.element.id) { idx, card in
                    NavigationLink { detail(card) } label: {
                        officialHeroSlide(card)
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, BojiDS3.Space.page)
                    .tag(idx)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: 256)

            // 精致胶囊页码指示器
            if slides.count > 1 {
                HStack(spacing: 6) {
                    ForEach(0..<slides.count, id: \.self) { idx in
                        Capsule()
                            .fill(idx == heroIndex ? BojiColor.inkPrimary : BojiColor.textPrimary.opacity(0.18))
                            .frame(width: idx == heroIndex ? 16 : 6, height: 6)
                            .animation(BojiDS3.Motion.quick(reduceMotion), value: heroIndex)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func officialHeroSlide(_ card: BojiPlanCard190) -> some View {
        BojiCard(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                BojiPlanPoster197(card: card, compact: false)
                    .frame(height: 178)
                    .padding(10)

                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(card.title)
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                            .lineLimit(2).minimumScaleFactor(0.82)
                        Text("\(card.plan.span215)  \(card.plan.detectedRhythmShort)  约 \(card.estMinutes) 分  \(card.equipmentLabel)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(BojiColor.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    Text("去看看")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BojiColor.invertedInk)
                        .padding(.horizontal, 12)
                        .frame(height: 28)
                        .bojiProminentGlass(in: Capsule(), interactive: true)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 12)
            }
        }
    }

    // MARK: ② 社群热门计划排行榜（App Store Top Charts 风格）

    private var communityHotRankingSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("社群热门排行")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(BojiColor.textPrimary)
                Spacer(minLength: 8)
                NavigationLink {
                    BojiPlanCatalogPage197(scope: .community, allPlans: model.plans, initialSort: .hot)
                        .clubPushDestination132()
                        .toolbar(.hidden, for: .tabBar)
                } label: {
                    HStack(spacing: 3) {
                        Text("全部榜单")
                            .font(.footnote.weight(.medium))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(BojiColor.textSecondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, BojiDS3.Space.page)

            if communityHotRanking.isEmpty {
                BojiCard(padding: 18) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("社区计划正在征集中")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(BojiColor.textPrimary)
                            Text("把你正在练的分化发布出来，登上第一份热门榜单。")
                                .font(.caption)
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                        Spacer(minLength: 8)
                        Button("去发布") { composing = true }
                            .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .small, fillsWidth: false))
                    }
                }
                .padding(.horizontal, BojiDS3.Space.page)
            } else {
                BojiCard(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(Array(communityHotRanking.enumerated()), id: \.element.id) { idx, card in
                            rankingRow(rank: idx + 1, card: card)
                            if idx < communityHotRanking.count - 1 {
                                Rectangle()
                                    .fill(hairline)
                                    .frame(height: hairlineH)
                                    .padding(.leading, 108)
                            }
                        }
                    }
                }
                .padding(.horizontal, BojiDS3.Space.page)
            }
        }
    }

    private func rankingRow(rank: Int, card: BojiPlanCard190) -> some View {
        let liked = planVault197.isLiked(card: card)
        let likes = planVault197.likeCount(for: card)
        return HStack(spacing: 12) {
            NavigationLink { detail(card) } label: {
                HStack(spacing: 12) {
                    Text(String(format: "%02d", rank))
                        .font(.system(size: 17, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(rank <= 3 ? BojiColor.textPrimary : BojiColor.textTertiary)
                        .frame(width: 24, alignment: .leading)

                    BojiPlanPoster197(card: card, compact: true, mini: true)
                        .frame(width: 56, height: 70)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(card.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                            .lineLimit(1)

                        Text("\(card.author.name)  \(card.plan.detectedRhythmShort)  \(card.goal)")
                            .font(.caption)
                            .foregroundStyle(BojiColor.textSecondary)
                            .lineLimit(1)

                        HStack(spacing: 8) {
                            Text("\(card.plan.span215)  约 \(card.estMinutes) 分")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(BojiColor.textTertiary)
                            if card.followers > 0 {
                                Text("\(card.followers) 人在练")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(BojiColor.textTertiary)
                            }
                        }
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                BojiHaptics.selection()
                planVault197.toggleLike(card: card, account: account)
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: liked ? "heart.fill" : "heart")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(liked ? BojiSemantic.danger : BojiColor.textTertiary)
                    Text("\(likes)")
                        .font(.caption2.weight(.medium).monospacedDigit())
                        .foregroundStyle(BojiColor.textSecondary)
                }
                .frame(width: 34, height: 42)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    // MARK: ③ 最新发布

    private var communityLatestSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("最新发布")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(BojiColor.textPrimary)
                Spacer(minLength: 8)
                NavigationLink {
                    BojiPlanCatalogPage197(scope: .community, allPlans: model.plans, initialSort: .latest)
                        .clubPushDestination132()
                        .toolbar(.hidden, for: .tabBar)
                } label: {
                    HStack(spacing: 3) {
                        Text("查看全部")
                            .font(.footnote.weight(.medium))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(BojiColor.textSecondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, BojiDS3.Space.page)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(communityLatest) { card in
                        BojiPlanGridCard197(card: card, showsFreshTime: true)
                            .frame(width: 172)
                    }
                }
                .padding(.horizontal, BojiDS3.Space.page)
            }
        }
    }

    // MARK: ④ 查看全部社区计划入口卡

    private var allCommunityEntryCard: some View {
        NavigationLink {
            BojiPlanCatalogPage197(scope: .community, allPlans: model.plans, initialSort: .hot)
                .clubPushDestination132()
                .toolbar(.hidden, for: .tabBar)
        } label: {
            BojiCard(padding: BojiDS3.Space.card) {
                HStack(spacing: 12) {
                    Image(systemName: "safari")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .frame(width: 40, height: 40)
                        .background(BojiColor.brandMist, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("查看全部社区计划")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                        Text("按目标、训练节奏与器械自由筛选")
                            .font(.caption)
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(BojiColor.textTertiary)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func detail(_ card: BojiPlanCard190) -> some View {
        BojiPlanDetailView190(card: card)
            .clubPushDestination132()
            .toolbar(.hidden, for: .tabBar)
    }
}

// MARK: - 计划广场通用质感双列卡片（支持 3+1 模板与自定义封面照）

struct BojiPlanGridCard197: View {
    let card: BojiPlanCard190
    var showsFreshTime: Bool = false

    @EnvironmentObject private var account: AccountService
    @ObservedObject private var planVault = BojiPlanPackVault197.shared

    var body: some View {
        let liked = planVault.isLiked(card: card)
        let likes = planVault.likeCount(for: card)
        return VStack(alignment: .leading, spacing: 0) {
            NavigationLink {
                BojiPlanDetailView190(card: card)
                    .clubPushDestination132()
                    .toolbar(.hidden, for: .tabBar)
            } label: {
                VStack(alignment: .leading, spacing: 0) {
                    BojiPlanPoster197(card: card, compact: true)
                        .frame(height: 152)
                        .padding(8)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(card.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                            .lineLimit(1)

                        Text("\(card.plan.detectedRhythmShort)  \(card.plan.span215)  \(card.estMinutes) 分")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(BojiColor.textSecondary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 2)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            HStack(spacing: 4) {
                Text(showsFreshTime ? freshLabel : (card.official ? "薄肌官方" : card.author.name))
                    .font(.caption2)
                    .foregroundStyle(BojiColor.textTertiary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button {
                    BojiHaptics.selection()
                    planVault.toggleLike(card: card, account: account)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: liked ? "heart.fill" : "heart")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(liked ? BojiSemantic.danger : BojiColor.textTertiary)
                        Text("\(likes)")
                            .font(.caption2.weight(.medium).monospacedDigit())
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                    .frame(minHeight: 24)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.top, 4)
            .padding(.bottom, 10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .bojiDS3Card(radius: BojiDS3.Radius.media)
    }

    private static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let isoBasic = ISO8601DateFormatter()

    private var freshLabel: String {
        guard let iso = card.publishedAt, !iso.isEmpty else { return card.author.name }
        guard let date = Self.isoFractional.date(from: iso) ?? Self.isoBasic.date(from: iso) else { return card.author.name }
        let secs = max(0, Int(Date().timeIntervalSince(date)))
        if secs < 3600 { return "\(max(1, secs / 60)) 分钟前" }
        if secs < 86400 { return "\(secs / 3600) 小时前" }
        if secs < 86400 * 7 { return "\(secs / 86400) 天前" }
        return ClubDates.label(date, format: "M月d日")
    }
}

// MARK: - 全部官方计划 / 全部社区计划 二级列表页（App Store 风格快选目标 + 液态玻璃筛选抽屉）

struct BojiPlanCatalogPage197: View {
    enum Scope { case official, community }
    enum SortMode: String, CaseIterable, Identifiable {
        case hot = "最热"
        case latest = "最新"
        var id: String { rawValue }
    }

    let scope: Scope
    let allPlans: [BojiPlanCard190]
    var initialSort: SortMode = .hot

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var query = ""
    @State private var sort: SortMode = .hot
    @State private var goal = ""
    @State private var rhythm = ""
    @State private var group215 = "全部"
    @State private var equipment = ""
    @State private var showFilterSheet = false

    private let homeEquipment: Set<String> = ["哑铃", "壶铃", "弹力带", "单杠", "TRX", "悬挂", "药球", "拉力器"]

    private var activeFilterCount: Int {
        (rhythm.isEmpty ? 0 : 1) + (equipment.isEmpty ? 0 : 1)
    }

    private func matchesRhythm(_ card: BojiPlanCard190, filter: String) -> Bool {
        switch filter {
        case "": return true
        case "weekdays": return !card.plan.isLoop
        case "loop": return card.plan.isLoop
        case "week_2_3": return !card.plan.isLoop && (2...3).contains(card.daysPerWeek)
        case "week_4": return !card.plan.isLoop && card.daysPerWeek == 4
        case "week_5_6": return !card.plan.isLoop && (5...6).contains(card.daysPerWeek)
        case "loop_1_1": return card.plan.isLoop && card.plan.loopTrainCount == 1 && card.plan.loopRestCount == 1
        case "loop_2_1": return card.plan.isLoop && card.plan.loopTrainCount == 2 && card.plan.loopRestCount == 1
        case "loop_3_1": return card.plan.isLoop && card.plan.loopTrainCount == 3 && card.plan.loopRestCount == 1
        default: return true
        }
    }

    private var filteredPlans: [BojiPlanCard190] {
        let base = allPlans.filter { scope == .official ? $0.official : !$0.official }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let list = base.filter { card in
            if scope == .official && group215 != "全部" && card.category215 != group215 { return false }
            if !goal.isEmpty && card.goal != goal { return false }
            if !matchesRhythm(card, filter: rhythm) { return false }
            if equipment == "bodyweight" && !card.equipment.isEmpty { return false }
            if equipment == "home" && !Set(card.equipment).isSubset(of: homeEquipment) { return false }
            if equipment == "gym" && (card.equipment.isEmpty || Set(card.equipment).isSubset(of: homeEquipment)) { return false }
            if !q.isEmpty {
                let hit = card.matches215(q) || card.title.localizedCaseInsensitiveContains(q)
                    || card.plan.detectedRhythmShort.localizedCaseInsensitiveContains(q)
                    || card.plan.detectedRhythmDetail.localizedCaseInsensitiveContains(q)
                    || (card.splitLabel ?? "").localizedCaseInsensitiveContains(q)
                    || card.goal.localizedCaseInsensitiveContains(q)
                    || card.equipmentLabel.localizedCaseInsensitiveContains(q)
                    || card.author.name.localizedCaseInsensitiveContains(q)
                if !hit { return false }
            }
            return true
        }
        return list.sorted { a, b in
            if sort == .latest {
                return (a.publishedAt ?? "") > (b.publishedAt ?? "")
            }
            if a.hotScore != b.hotScore { return a.hotScore > b.hotScore }
            return a.followers > b.followers
        }
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                if scope == .official {
                    Picker("类型", selection: $group215) {
                        ForEach(["全部","入门","增肌","专项","居家"], id: \.self) { Text($0).tag($0) }
                    }.pickerStyle(.segmented)
                }
                // v21 #9：全新设计的单行轻筛选栏（目标快选胶囊 + 单一筛选图标按钮，彻底告别丑陋四连下拉框）
                HStack(spacing: 8) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 7) {
                            goalChip("", title: "全部")
                            ForEach(["增肌", "减脂", "塑形", "力量"], id: \.self) { g in
                                goalChip(g, title: g)
                            }
                        }
                    }

                    Button {
                        BojiHaptics.selection()
                        showFilterSheet = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "line.3.horizontal.decrease")
                                .font(.system(size: 13, weight: .semibold))
                            Text(activeFilterCount > 0 ? "筛选 \(activeFilterCount)" : "筛选")
                                .font(.footnote.weight(.semibold).monospacedDigit())
                        }
                        .foregroundStyle(activeFilterCount > 0 ? BojiColor.invertedInk : BojiColor.textPrimary)
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                        .background(
                            activeFilterCount > 0 ? BojiColor.inkPrimary : BojiColor.cardSurface,
                            in: Capsule()
                        )
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, BojiDS3.Space.page)

                if scope == .community {
                    HStack {
                        Text("共 \(filteredPlans.count) 套计划")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(BojiColor.textTertiary)
                        Spacer()
                        HStack(spacing: 4) {
                            ForEach(SortMode.allCases) { mode in
                                let on = sort == mode
                                Button {
                                    BojiHaptics.selection()
                                    withAnimation(BojiDS3.Motion.quick(reduceMotion)) { sort = mode }
                                } label: {
                                    Text(mode.rawValue)
                                        .font(.caption.weight(on ? .semibold : .medium))
                                        .foregroundStyle(on ? BojiColor.textPrimary : BojiColor.textTertiary)
                                        .padding(.horizontal, 10)
                                        .frame(height: 26)
                                        .background(on ? BojiColor.cardSurface : Color.clear, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(2)
                        .background(BojiColor.brandMist, in: Capsule())
                    }
                    .padding(.horizontal, BojiDS3.Space.page)
                }

                if filteredPlans.isEmpty {
                    PlanNoticeBlock196(
                        title: "没有符合条件的计划",
                        subtitle: "试试放宽筛选条件或换个关键词。",
                        actionTitle: (goal.isEmpty && activeFilterCount == 0) ? nil : "清除筛选"
                    ) {
                        goal = ""; rhythm = ""; equipment = ""
                    }
                } else {
                    LazyVGrid(
                        columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                        alignment: .leading,
                        spacing: 12
                    ) {
                        ForEach(filteredPlans) { card in
                            BojiPlanGridCard197(card: card, showsFreshTime: sort == .latest)
                        }
                    }
                    .padding(.horizontal, BojiDS3.Space.page)
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 44)
        }
        .background(Color.appBackground.ignoresSafeArea())
        .navigationTitle(scope == .official ? "全部官方计划" : "全部社区计划")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(
            text: $query,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: "搜索计划、节奏（如练2休1）或器械"
        )
        .sheet(isPresented: $showFilterSheet) {
            BojiPlanFilterSheet197(goal: $goal, rhythm: $rhythm, equipment: $equipment)
        }
        .onAppear { sort = initialSort }
    }

    private func goalChip(_ value: String, title: String) -> some View {
        let on = goal == value
        return Button {
            BojiHaptics.selection()
            withAnimation(BojiDS3.Motion.quick(reduceMotion)) { goal = value }
        } label: {
            Text(title)
                .font(.footnote.weight(on ? .semibold : .medium))
                .foregroundStyle(on ? BojiColor.actionBlue : BojiColor.textPrimary)
                .padding(.horizontal, 13)
                .frame(height: 34)
                .background(on ? BojiColor.actionBlue.opacity(0.13) : BojiColor.cardSurface, in: Capsule())
                .overlay(Capsule().strokeBorder(on ? BojiColor.actionBlue.opacity(0.32) : BojiColor.borderHairline, lineWidth: on ? 0.9 : 0.5))
        }
        .buttonStyle(.plain)
    }
}

/// v28：半屏原生高级筛选抽屉（目标 / 训练节奏（每周几练 & 练几休几） / 适用器械，一键重置）。
struct BojiPlanFilterSheet197: View {
    @Binding var goal: String
    @Binding var rhythm: String
    @Binding var equipment: String
    @Environment(\.dismiss) private var dismiss

    private let goalOptions: [(String, String)] = [("", "全部"), ("增肌", "增肌"), ("减脂", "减脂"), ("塑形", "塑形"), ("力量", "力量")]
    private let rhythmOptions: [(String, String)] = [
        ("", "全部"),
        ("week_2_3", "每周 2–3 练"),
        ("week_4", "每周 4 练"),
        ("week_5_6", "每周 5–6 练"),
        ("loop_1_1", "练 1 休 1"),
        ("loop_2_1", "练 2 休 1"),
        ("loop_3_1", "练 3 休 1"),
        ("loop", "全部练几休几")
    ]
    private let equipOptions: [(String, String)] = [("", "全部"), ("bodyweight", "徒手"), ("home", "在家能练"), ("gym", "健身房")]

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    filterGroup(title: "训练目标") {
                        chipWrap(items: goalOptions, selection: $goal)
                    }

                    filterGroup(title: "训练节奏") {
                        chipWrap(items: rhythmOptions, selection: $rhythm)
                    }

                    filterGroup(title: "适用器械") {
                        chipWrap(items: equipOptions, selection: $equipment)
                    }
                }
                .padding(.horizontal, BojiDS3.Space.page)
                .padding(.top, 12)
                .padding(.bottom, 100)
            }
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle("筛选计划")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("重置") {
                        BojiHaptics.tick()
                        goal = ""; rhythm = ""; equipment = ""
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }.fontWeight(.semibold)
                }
            }
            .safeAreaInset(edge: .bottom) {
                BojiBottomBar(title: "查看筛选结果", enabled: true) { EmptyView() } action: {
                    dismiss()
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func filterGroup<Content: View>(title: String, @ViewBuilder content: @escaping () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            BojiSectionLabel(title: title)
            BojiCard(padding: BojiDS3.Space.card) {
                content()
            }
        }
    }

    private func chipWrap(items: [(String, String)], selection: Binding<String>) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 8)], spacing: 8) {
            ForEach(items, id: \.0) { item in
                let on = selection.wrappedValue == item.0
                Button {
                    BojiHaptics.selection()
                    selection.wrappedValue = item.0
                } label: {
                    Text(item.1)
                        .font(.footnote.weight(on ? .semibold : .medium))
                        .foregroundStyle(on ? BojiColor.actionBlue : BojiColor.textPrimary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 36)
                        .background(on ? BojiColor.actionBlue.opacity(0.13) : BojiColor.brandMist, in: Capsule())
                        .overlay(Capsule().strokeBorder(on ? BojiColor.actionBlue.opacity(0.32) : Color.clear, lineWidth: 0.8))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

private extension BojiPlanCard190 {
    var category215: String {
        if title.contains("居家") || equipment.isEmpty { return "居家" }
        if title.contains("入门") || title.contains("轻量") || title.contains("小白") { return "入门" }
        if ["上胸","肩部","背部","臀","腿部","倒三角"].contains(where: { title.contains($0) }) { return "专项" }
        return "增肌"
    }
    func matches215(_ query: String) -> Bool {
        func key(_ text: String) -> String {
            var v = text.lowercased().filter { !$0.isWhitespace }
            for (a,b) in [("一","1"),("二","2"),("两","2"),("三","3"),("四","4"),("五","5"),("六","6"),("焚诀","焚决"),("谭成毅","谭成义"),("pamela","帕梅拉"),("ppl","推拉腿"),("凯圣旺","凯圣王")] {
                v = v.replacingOccurrences(of: a, with: b)
            }
            return v
        }
        let body = key([title,category215,plan.detectedRhythmShort,plan.notes,plan.packs.map(\.title).joined(separator:" ")].joined(separator:" "))
        return query.split(whereSeparator: { $0.isWhitespace }).allSatisfy { body.contains(key(String($0))) }
    }
}

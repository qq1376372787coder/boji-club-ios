import SwiftUI
import StoreKit
import RevenueCat
import RevenueCatUI

struct MembershipView: View {
    let isMandatory: Bool
    init(isMandatory: Bool = false) { self.isMandatory = isMandatory }
    #if DEBUG
    private var screenshotPreview = false
    init(screenshotPreview: Bool) { self.isMandatory = false; self.screenshotPreview = screenshotPreview }
    #endif
    private var isPricePreview: Bool {
        #if DEBUG
        return screenshotPreview
        #else
        return false
        #endif
    }
    @Environment(\.clubPushed132) private var pushed132
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var membership: MembershipService
    @State private var showingPurchaseDiagnostics = false
    @State private var showingPaywall = false
    @State private var showingCustomerCenter = false
    @State private var showingOfferCodeRedemption = false
    @State private var legalDocument: LegalDocument?
    @State private var selectedPlan: MembershipPlan = .annual
    @State private var previewNotice = false
    @State private var confirmingUpgrade = false
    @State private var proDragOffset: CGSize = .zero
    // BUILD180：沉浸式头图的滚动位置（静止基线 + 相对位移）与动效开关。
    @State private var b180ScrollBase: CGFloat?
    @State private var b180AppearedAt = Date.distantFuture
    @State private var b180ScrollOffset: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    #if DEBUG
    @State private var showingPricePreview = false
    #endif

    /// 头图高度；滚过头图后导航栏才显示标题和背景。
    private let b180HeroHeight: CGFloat = 360
    private var b180PastHero: Bool { b180ScrollOffset < -(b180HeroHeight - 140) }
    private var b180PurchaseEnabled: Bool {
        isPricePreview || (membership.canUseStore && membership.package(for: .annual) != nil)
    }

    var body: some View {
        if pushed132 {
            membershipScrollBody
        } else {
            NavigationStack {
                membershipScrollBody
            }
        }
    }

    private var membershipScrollBody: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                // BUILD180：黑色舞台 + 品牌视频的沉浸式头图（下拉拉伸、上滑视差、标题淡出）。
                B180ProHeroStage(
                    headline: "解锁薄肌俱乐部全部功能",
                    subline: "拍照记餐、手表记组、每天日报、AI 排课",
                    scrollOffset: b180ScrollOffset,
                    height: b180HeroHeight
                )
                .background {
                    GeometryReader { proxy in
                        Color.clear.preference(key: B180ProScrollOffsetKey.self,
                                               value: proxy.frame(in: .named("b180ProScroll")).minY)
                    }
                }

                VStack(alignment: .leading, spacing: 18) {
                    // BUILD170：价格就是卖点——第一屏就是大号价格；购买按钮固定在底部，任何位置都能直接订阅。
                    // BUILD180：价格做成会员卡，压在头图渐隐处；随手机倾斜有高光。
                    B180ProMemberCard(
                        price: displayPrice(for: .annual),
                        isPriceLoaded: isPriceLoaded,
                        dailyPriceText: dailyPriceText,
                        priceAnchorText: priceAnchorText
                    )
                    .padding(.top, -28)

                    if let message = membership.offeringsError, !isPricePreview {
                        Text(message).font(.caption).foregroundStyle(BojiColor.textSecondary)
                        Button("重新加载会员价格") { membership.loadOfferings() }
                            .buttonStyle(SecondaryButton())
                    }

                    if membership.isTestStore && !isPricePreview {
                        Label("当前为测试环境购买，不会真实扣款。", systemImage: "testtube.2")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(BojiColor.textSecondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(BojiColor.inputSurface, in: Capsule())
                    }

                    // 只有已经是会员时才展示状态；未开通的用户看到的是干净的购买页。
                    if !isPricePreview, membership.storeMembershipActive || membership.serverMembershipActive {
                        statusCard
                    }

                    // BUILD180：权益改成横滑玻璃卡片（每张一段小演示），需要整屏宽度。
                    proPerksRow
                        .padding(.horizontal, -18)
                        .padding(.vertical, 4)

                    proFAQ

                    actionsFooterRow

                    if let message = membership.notice ?? membership.reconciliationError, !message.isEmpty, !isPricePreview {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(BojiColor.textSecondary)
                            .accessibilityLabel(message)
                    }

                    legalFooter

                    if isPricePreview {
                        Text("开发预览：展示拟定年度价格 ¥8 / 年，实际价格以商店订阅弹窗为准。")
                            .font(.caption2)
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 14)
            }
        }
            .coordinateSpace(name: "b180ProScroll")
            .onPreferenceChange(B180ProScrollOffsetKey.self) { raw in
                // 页面出现后 0.6 秒内的读数都当作静止位置（布局还在稳定，用户也来不及滑动）；
                // 之后只在变化超过 0.5pt 时更新，避免每帧重算整页。
                if b180ScrollBase == nil || Date() < b180AppearedAt.addingTimeInterval(0.6) { b180ScrollBase = raw }
                let next = max(-600, min(400, (raw - (b180ScrollBase ?? raw)).rounded()))
                if abs(next - b180ScrollOffset) >= 0.5 { b180ScrollOffset = next }
            }
            .onAppear { b180AppearedAt = Date() }
            // 头图在导航栏下面：没滚过头图时导航栏透明、按钮用浅色；滚过后恢复系统样式并显示标题。
            .toolbarBackground(b180PastHero ? .visible : .hidden, for: .navigationBar)
            .toolbarColorScheme(b180PastHero ? nil : .dark, for: .navigationBar)
            .background(Color.appBackground.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) {
                if isPricePreview || !membership.storeMembershipActive {
                    stickyPurchaseBar
                }
            }
            .navigationTitle(b180PastHero ? "BojiClub Pro" : "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !isMandatory && !pushed132 {
                    ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                }
                #if DEBUG
                if !isPricePreview {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("价格预览") { showingPricePreview = true }
                    }
                }
                #endif
            }
            #if DEBUG
            .sheet(isPresented: $showingPricePreview) { MembershipView(screenshotPreview: true) }
            #endif
            .sheet(isPresented: $showingPurchaseDiagnostics) {
                MembershipPurchaseDiagnosticsView()
            }
            .sheet(isPresented: $showingPaywall) {
                if let offering = membership.currentOffering {
                    ClubRevenueCatPaywall(offering: offering, appUserID: membership.appUserID ?? "")
                }
            }
            .sheet(isPresented: $showingCustomerCenter, onDismiss: { membership.refresh(force: true) }) {
                ClubCustomerCenterView(appUserID: membership.appUserID ?? "")
            }
            .offerCodeRedemption(isPresented: $showingOfferCodeRedemption) { result in
                if case .success = result {
                    membership.restorePurchases()
                }
            }
            .sheet(item: $legalDocument) { LegalDocumentView(document: $0) }
            .bojiOnChange(of: membership.appUserID) { _, _ in
                showingPaywall = false; showingCustomerCenter = false; showingOfferCodeRedemption = false; confirmingUpgrade = false
            }
            .alert("会员价格页面预览", isPresented: $previewNotice) {
                Button("知道了", role: .cancel) { }
            } message: { Text("这是开发预览，不会扣款或开通会员。正式上线前请在 App Store Connect 与 RevenueCat 将年度方案价格调至 ¥8 / 年。") }
            .task { if !isPricePreview { membership.refresh(force: true) } }
    }

    private func proCalligraphyFont(size: CGFloat, bold: Bool = false) -> Font {
        let _ = bold
        return BojiEditorialFont.chineseHandwritten(size: size)
    }

    // MARK: BUILD169：订阅页重做
    // 原来只有一张米色「手札」卡 + 四个小图标 + 价格卡，看不出 App 到底能帮你做什么。
    // 现在：品牌头图 → 四屏功能故事（每屏一个真实能力的小样）→ 会员包含 → 价格与订阅。

    private var isPriceLoaded: Bool {
        let price = displayPrice(for: .annual)
        return price != "加载中" && price != "暂未加载"
    }

    /// 年费换算成每天或每月多少钱，例如「每天约 ¥0.02」（低价外币避免出现「$0.00」）。
    private var dailyPriceText: String? {
        #if DEBUG
        if isPricePreview { return "每天约 ¥0.02" }
        #endif
        guard let product = membership.package(for: .annual)?.storeProduct else { return nil }
        return MembershipService.annualPriceBreakdown(
            price: product.price as Decimal,
            formatter: product.priceFormatter,
            dailyPrefix: "每天约 ",
            monthlyPrefix: "每月约 "
        )
    }

    /// 只有价格真的很低时才拿生活里的东西做比较，避免价格调整后文案失真。
    private var priceAnchorText: String? {
        #if DEBUG
        if isPricePreview { return "一整年，不到一杯奶茶钱" }
        #endif
        guard let product = membership.package(for: .annual)?.storeProduct,
              product.currencyCode == "CNY", (product.price as Decimal) <= 12 else { return nil }
        return "一整年，不到一杯奶茶钱"
    }

    private var proEnvelopeHeroCard: some View {
        let livePrice = displayPrice(for: .annual)
        return VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 8) {
                BojiBrandMark(size: 26)
                Text("BOJI CLUB")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .tracking(2.4)
                    .foregroundStyle(BojiColor.textSecondary)
                Text("Pro")
                    .font(BojiEditorialFont.englishScript(size: 22))
                    .foregroundStyle(BojiColor.textPrimary)
            }
            // #23：标题直接讲价格优势，不再用空泛的比喻文案。
            Text(isPriceLoaded ? "全部功能，一整年只要 \(livePrice)" : "解锁全部功能")
                .font(.system(size: 28, weight: .bold, design: .serif))
                .foregroundStyle(BojiColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            // 价格：第一屏最大的字。
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(livePrice)
                        .font(.system(size: isPriceLoaded ? 64 : 34, weight: .bold, design: .serif).monospacedDigit())
                        .foregroundStyle(BojiColor.textPrimary)
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                    if isPriceLoaded {
                        Text("/ 年")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                }
                HStack(spacing: 8) {
                    if let dailyPriceText {
                        Text(dailyPriceText)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(BojiColor.actionBlue)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(BojiColor.actionBlue.opacity(0.12), in: Capsule())
                    }
                    if let priceAnchorText {
                        Text(priceAnchorText)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: ListMetrics.cardCornerRadius, style: .continuous))


            if let message = membership.offeringsError, !isPricePreview {
                Text(message).font(.caption).foregroundStyle(BojiColor.textSecondary)
                Button("重新加载会员价格") { membership.loadOfferings() }
                    .buttonStyle(SecondaryButton())
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 6)
    }

    /// 固定在底部的购买栏：价格 + 主按钮 + 续订说明，任何时候都看得到。
    private var stickyPurchaseBar: some View {
        VStack(spacing: 8) {
            Button {
                BojiHaptics.latch()
                if isPricePreview { previewNotice = true }
                else { membership.purchase(.annual) }
            } label: {
                let live = displayPrice(for: .annual)
            let stickyLabel = (isPriceLoaded && !purchaseButtonTitle.contains(live)) ? "\(purchaseButtonTitle)  \(live) / 年" : purchaseButtonTitle
            Text(stickyLabel)
            }
            .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .large, fillsWidth: true))
            // BUILD180：主按钮上每 3.6 秒掠过一道流光；只在页面可见、前台、未开「减弱动态效果」且可购买时运行。
            .overlay {
                // BUILD182 #13：流光降到每 6 秒一次、亮度减半。
                B180SheenSweep(active: b180PurchaseEnabled && !reduceMotion && scenePhase == .active, period: 6, peak: 0.16)
                    .clipShape(Capsule())
            }
            .disabled(!isPricePreview && (!membership.canUseStore || membership.package(for: .annual) == nil))
            Text(isPricePreview ? "前 3 天免费试用，之后 ¥8 / 年自动续订，随时可在系统设置中取消。" : membership.annualRenewalDisclosure)
                .font(.system(size: 11))
                .foregroundStyle(BojiColor.textTertiary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
        }
        .padding(.horizontal, 18)
        .padding(.top, 12)
        .padding(.bottom, 6)
        .background {
            // BUILD180：底栏改为半透明材质，上沿一条发丝线，内容从下面透过去。
            Rectangle().fill(.ultraThinMaterial)
                .overlay(alignment: .top) { Rectangle().fill(BojiColor.listDivider).frame(height: 0.5) }
                .ignoresSafeArea(edges: .bottom)
        }
    }

    private var proFAQ: some View {
        // #23：常见问题默认收起，需要时再展开。
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 0) {
                faqRow("可以随时取消吗？", "可以。在系统「设置 → Apple 账号 → 订阅」里关掉自动续订，到期前仍可正常使用。")
                Divider().padding(.leading, 16)
                faqRow("换手机了怎么办？", "用同一个 Apple 账号登录，点下面的「恢复已有购买」即可。")
                Divider().padding(.leading, 16)
                faqRow("我的数据归谁？", "归你。无广告、无排行，可以随时导出或删除。")
            }
            .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: ListMetrics.cardCornerRadius, style: .continuous))
            .padding(.top, 8)
        } label: {
            Text("常见问题：取消、换机、数据")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(BojiColor.textSecondary)
        }
        .tint(BojiColor.textSecondary)
        .padding(.horizontal, 4)
    }

    private func faqRow(_ q: String, _ a: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(q).font(.system(size: 15, weight: .semibold)).foregroundStyle(BojiColor.textPrimary)
            Text(a).font(.system(size: 13)).foregroundStyle(BojiColor.textSecondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var proPerksRow: some View {
        // #23：原来是 262pt 高的自动轮播 + 6 行权益清单，页面很长。改成一屏可见的 2×2 场景卡。
        // BUILD180：2×2 场景卡改成横滑玻璃卡片，每张一段 SwiftUI 自绘的小演示（拍照→营养、手表数次数、日报写出、AI 排课）。
        B180ProPerkCarousel()
    }

    @ViewBuilder private var statusCard: some View {
        switch membership.state {
        case .active(let expiration):
            BojiGlassCard {
                Label("BojiClub Pro 已生效", systemImage: "checkmark.seal.fill")
                    .font(.headline)
                    .foregroundStyle(BojiColor.emerald)
                if let expiration {
                    Text("有效至 \(expiration.formatted(date: .abbreviated, time: .omitted))")
                        .font(.subheadline)
                    if let entitlement = membership.customerInfo?.entitlements.all[membership.entitlementID], !entitlement.willRenew {
                        Text("已关闭自动续订；到期前仍可正常使用全部权益。")
                            .font(.caption)
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                } else {
                    Text(membership.storeMembershipActive ? "长期会员权益有效" : "当前账号会员权益已开启")
                        .font(.subheadline)
                }
                if !membership.serverMembershipActive {
                    Text(membership.reconciliationError ?? "正在同步会员状态，请稍候。")
                        .font(.caption).foregroundStyle(BojiColor.textSecondary)
                    Button("重新查询状态") { membership.refreshMembershipStatus() }
                        .buttonStyle(SecondaryButton()).disabled(membership.isBusy)
                }
            }
        case .loading:
            ClubLoadingCard(title: "正在连接会员服务…", detail: "核对当前账号权益与订阅价格。")
        case .purchasing:
            ClubLoadingCard(title: "正在确认订阅…", detail: "请在系统购买窗口中完成确认。")
        case .unavailable(let message), .failed(let message):
            BojiGlassCard {
                Text(message).font(.subheadline)
                Button("重新连接") { membership.refreshMembershipStatus() }.buttonStyle(SecondaryButton())
            }
        case .inactive:
            if membership.serverMembershipActive {
                BojiGlassCard {
                    Label("俱乐部账号会员已生效", systemImage: "checkmark.seal.fill")
                        .font(.headline).foregroundStyle(BojiColor.emerald)
                    Text("当前账号已具备完整 Pro 权益。")
                        .font(.caption).foregroundStyle(BojiColor.textSecondary)
                }
            }
        }
    }

    private var annualProOfferCard: some View {
        let livePrice = displayPrice(for: .annual)
        return BojiGlassCard(radius: 22, padding: 18) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("年度会员")
                            .font(.system(size: 17, weight: .bold))
                        Text(annualDailySubtitle)
                            .font(.caption)
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                    Spacer()
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text(livePrice)
                            .font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit())
                        if livePrice != "加载中" && livePrice != "暂未加载" {
                            Text("/ 年")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                    }
                }

                Text(isPricePreview ? "前 3 天免费试用，之后 ¥8 / 年自动续订，随时可在系统设置中取消。" : membership.annualRenewalDisclosure)
                    .font(.caption)
                    .foregroundStyle(BojiColor.textSecondary)

                Button {
                    BojiHaptics.latch()
                    if isPricePreview { previewNotice = true }
                    else { membership.purchase(.annual) }
                } label: {
                    Text(purchaseButtonTitle)
                }
                .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .large, fillsWidth: true))
                .disabled(!isPricePreview && (!membership.canUseStore || membership.package(for: .annual) == nil))

                if let message = membership.offeringsError, !isPricePreview {
                    Text(message).font(.caption).foregroundStyle(BojiColor.textSecondary)
                    Button("重新加载会员价格") { membership.loadOfferings() }
                        .buttonStyle(SecondaryButton())
                }
            }
        }
    }

    private var annualDailySubtitle: String {
        #if DEBUG
        if isPricePreview {
            return "解锁全部训练、饮食与 AI 日报权益"
        }
        #endif
        if let product = membership.package(for: .annual)?.storeProduct,
           let breakdown = MembershipService.annualPriceBreakdown(
            price: product.price as Decimal,
            formatter: product.priceFormatter,
            dailyPrefix: "折合每日约 ",
            monthlyPrefix: "折合每月约 "
           ) {
            return "\(breakdown)，解锁全部权益"
        }
        return "解锁全部训练、饮食与 AI 日报权益"
    }

    private var purchaseButtonTitle: String {
        #if DEBUG
        if isPricePreview { return "免费试用 3 天" }
        #endif
        return membership.annualPurchaseTitle
    }

    private func displayPrice(for plan: MembershipPlan) -> String {
        #if DEBUG
        if isPricePreview {
            return "¥8"
        }
        #endif
        if let live = membership.price(for: .annual), !live.isEmpty {
            return live
        }
        return membership.loadingOfferings ? "加载中" : "暂未加载"
    }

    private var actionsFooterRow: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                Button("恢复已有购买") { membership.restorePurchases() }
                    .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .small, fillsWidth: true))
                    .disabled(!membership.canUseStore)

                Button("管理订阅") { showingCustomerCenter = true }
                    .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .small, fillsWidth: true))
                    .disabled(!membership.canUseStore)
            }

            HStack(spacing: 12) {
                Button("兑换优惠码") { showingOfferCodeRedemption = true }
                    .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .small, fillsWidth: true))
                    .disabled(!membership.canUseStore)

                if membership.supportsPurchaseDiagnostics {
                    Button("购买诊断") { showingPurchaseDiagnostics = true }
                        .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .small, fillsWidth: true))
                        .disabled(membership.isBusy)
                }
            }
        }
    }

    private var legalFooter: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("年度订阅自动续费，实际价格与扣款货币以 Apple 确认弹窗为准；可随时在系统「设置 → Apple 账号 → 订阅」取消。")
                .font(.caption).foregroundStyle(BojiColor.textSecondary)
            HStack(spacing: 18) {
                Button("隐私政策") { legalDocument = .privacy }
                Button("使用条款") { legalDocument = .terms }
                Button("购买与退款") { legalDocument = .purchase }
            }.font(.caption.weight(.medium))
        }
    }
}

private struct MembershipPlanOption: View {
    let plan: MembershipPlan
    let price: String
    let selected: Bool
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var unit: String {
        switch plan { case .monthly: return "/ 月"; case .annual: return "/ 年"; case .lifetime: return "一次付费" }
    }
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    Text(plan.title).bojiFont(.cardTitle)
                    Text(plan.detail).font(.footnote).opacity(0.75)
                }
                Spacer(minLength: 6)
                VStack(alignment: .trailing, spacing: 4) {
                    Text(price).bojiFont(.cardTitle, monospacedDigits: true)
                    Text(unit).font(.caption).opacity(0.75)
                }
            }
            .foregroundStyle(selected ? BojiColor.pageBackground : BojiColor.textPrimary)
            .padding(BojiSpace.workoutCardInset).frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? BojiColor.textPrimary : BojiColor.textPrimary.opacity(0.035), in: RoundedRectangle(cornerRadius: BojiRadius.inner))
            .overlay { RoundedRectangle(cornerRadius: BojiRadius.inner).stroke(selected ? BojiColor.textPrimary : BojiColor.outline, lineWidth: 1) }
        }
        .buttonStyle(ClubMotionButton())
        .accessibilityLabel("\(plan.title)，\(price)，\(plan.detail)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: selected)
    }
}

/// Use the actual current Offering; RevenueCat provides its native default UI if
/// a custom paywall has not yet been published on this Offering.
private struct ClubRevenueCatPaywall: View {
    let offering: Offering
    let appUserID: String
    @EnvironmentObject private var membership: MembershipService
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        PaywallView(offering: offering, displayCloseButton: true)
            .onPurchaseInitiated { package, resume in
                Task { @MainActor in
                    resume(shouldProceed: membership.beginPaywallPurchase(package, expectedUserID: appUserID))
                }
            }
            .onRestoreInitiated { resume in
                Task { @MainActor in
                    resume(shouldProceed: membership.beginCustomerCenterRestore(expectedUserID: appUserID))
                }
            }
            .onPurchaseCompleted { info in
                membership.finishExternalStoreOperation(info, error: nil, expectedUserID: appUserID, isPurchase: true)
                if membership.storeMembershipActive { dismiss() }
            }
            .onRestoreCompleted { info in
                membership.finishExternalStoreOperation(info, error: nil, expectedUserID: appUserID, isPurchase: false)
                if membership.storeMembershipActive { dismiss() }
            }
            .onPurchaseCancelled {
                membership.finishExternalStoreOperation(nil, error: nil, expectedUserID: appUserID)
            }
            .onPurchaseFailure { error in
                membership.finishExternalStoreOperation(nil, error: error, expectedUserID: appUserID)
            }
            .onRestoreFailure { error in
                membership.finishExternalStoreOperation(nil, error: error, expectedUserID: appUserID)
            }
            .onDisappear {
                membership.cancelExternalStoreOperationIfNeeded(expectedUserID: appUserID)
            }
            .interactiveDismissDisabled(membership.isBusy)
    }
}

private struct ClubCustomerCenterView: View {
    let appUserID: String
    @EnvironmentObject private var membership: MembershipService
    var body: some View {
        CustomerCenterView()
            .onCustomerCenterRestoreInitiated { resume in
                resume(shouldProceed: membership.beginCustomerCenterRestore(expectedUserID: appUserID))
            }
            .onCustomerCenterRestoreCompleted { info in
                membership.finishExternalStoreOperation(info, error: nil, expectedUserID: appUserID)
            }
            .onCustomerCenterRestoreFailed { error in
                membership.finishExternalStoreOperation(nil, error: error, expectedUserID: appUserID)
            }
            .onDisappear {
                membership.cancelExternalStoreOperationIfNeeded(expectedUserID: appUserID)
            }
            .interactiveDismissDisabled(membership.isBusy)
    }
}

private struct MembershipPurchaseDiagnosticsView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var membership: MembershipService
    var body: some View {
        ClubNavigationStack132 {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("读取会员方案和 Apple 商品资料，不会发起购买。检查结果仅显示在本机，可自行分享给开发者。")
                        .font(.subheadline).foregroundStyle(.secondary)
                    if membership.checkingPurchaseServices { ProgressView("正在检查…") }
                    Text(membership.purchaseDiagnostics)
                        .font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("重新检查") { membership.checkPurchaseServices() }
                        .buttonStyle(SecondaryButton())
                        .disabled(membership.checkingPurchaseServices || membership.isBusy)
                    ShareLink(item: membership.purchaseDiagnostics) { Label("分享检查结果", systemImage: "square.and.arrow.up") }
                        .disabled(membership.checkingPurchaseServices)
                }.padding(ClubUI.pageInset)
            }
            .background { ClubBackground() }
            .navigationTitle("购买服务检查").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
            .task { membership.checkPurchaseServices() }
        }
    }
}

enum MemberFeature: String, Identifiable {
    case welcome, startWorkout, addWorkout, editPlan, generatePlan, addToPlan
    case logMeal, logBody, generateReport, generateWeekly, askCoach, saveRun
    var id: String { rawValue }
    var lead: String {
        switch self {
        // 短句、动词开头、不用伪文学腔（原来的「手札／妥帖／落款／敬启」
        // 是典型 AI 腔，读起来像在模仿文采，反而把话说远了）。
        case .welcome: return "一封邀请，写给认真练的人"
        case .startWorkout: return "拆开它，开始今天的第一组"
        case .addWorkout, .editPlan: return "先收下这封信，再安排训练"
        case .generatePlan: return "拆开它，把接下来一周排好"
        case .addToPlan: return "收下这封信，把动作加进今天"
        case .logMeal: return "每一餐，都值得记下来"
        case .logBody: return "细微的变化，也值得记下"
        case .generateReport, .generateWeekly: return "今天的这一页，等你打开"
        case .askCoach: return "一封信，打开你的训练空间"
        case .saveRun: return "这一程，值得留个记录"
        }
    }
}

@MainActor
final class EnvelopePresenter: ObservableObject {
    static let shared = EnvelopePresenter()
    @Published var feature: MemberFeature?
    private var pending: (() -> Void)?
    private var dismissingForResume = false

    /// 门禁拦截：若用户已具备会员权限则直接执行 action；否则立即弹出下半屏火漆信封，开通后自动续接 action。
    func requireAccess(_ feature: MemberFeature, hasAccess: Bool, action: @escaping () -> Void) {
        if hasAccess {
            action()
        } else {
            arm(feature, retry: action)
        }
    }

    func arm(_ feature: MemberFeature, retry: @escaping () -> Void = {}) {
        pending = retry
        // 若当前已有其他子 Sheet / FullScreenCover 处于展示态，先自动收起该弹层再弹出信封，彻底杜绝 SwiftUI Sheet 冲突吞弹窗。
        if let root = Self.topRootViewController(),
           let presented = root.presentedViewController,
           !presented.isBeingDismissed,
           self.feature == nil {
            presented.dismiss(animated: true) { [weak self] in
                Task { @MainActor in
                    self?.feature = feature
                }
            }
            return
        }
        if self.feature != feature {
            self.feature = feature
        }
    }

    private static func topRootViewController() -> UIViewController? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)?
            .rootViewController
    }

    func resume() {
        let action = pending
        pending = nil
        dismissingForResume = true
        feature = nil
        DispatchQueue.main.async { [weak self] in
            self?.dismissingForResume = false
            action?()
        }
    }

    func noteDismissed() {
        if dismissingForResume { return }
        pending = nil
    }
}

/// 拟物信封顶部封口盖：从左右两个上角向中心下压的三角盖。
private struct EnvelopeTopFlapShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.58))
        p.closeSubpath()
        return p
    }
}

/// 左侧折片：真实信封背面的左侧梯形，从左上角斜向中心。
private struct EnvelopeLeftPocketShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.52))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

/// 右侧折片：与左侧对称。
private struct EnvelopeRightPocketShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.52))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

/// 底部折片：从下边两角向中心的浅 V。
private struct EnvelopeBottomPocketShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.44))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

/// 3D 浮雕火漆印章组件
private struct BojiWaxSealBadge: View {
    var broken: Bool
    var pulse: Bool

    var body: some View {
        ZStack {
            // 外圈火漆融化边缘
            WaxBlobShape()
                .fill(
                    RadialGradient(
                        colors: [
                            Color(red: 0.78, green: 0.20, blue: 0.18),
                            Color(red: 0.54, green: 0.10, blue: 0.10),
                            Color(red: 0.38, green: 0.06, blue: 0.07)
                        ],
                        center: .topLeading,
                        startRadius: 6,
                        endRadius: 58
                    )
                )
                .frame(width: 66, height: 66)
                .shadow(color: Color.black.opacity(0.28), radius: 8, x: 0, y: 5)

            // 内圈鎏金压印凹槽
            Circle()
                .stroke(
                    LinearGradient(
                        colors: [
                            Color(red: 0.94, green: 0.82, blue: 0.54),
                            Color(red: 0.72, green: 0.54, blue: 0.28)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.6
                )
                .frame(width: 52, height: 52)

            BojiBrandMark(size: 26, style: .onDark)
                .shadow(color: Color.black.opacity(0.35), radius: 2, x: 0, y: 1)
        }
        .scaleEffect(broken ? 1.18 : (pulse ? 1.04 : 1.0))
        .opacity(broken ? 0.0 : 1.0)
    }
}

/// BUILD170：火漆不是正圆——边缘有一圈融化后不规则的起伏。
private struct WaxBlobShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let r = min(rect.width, rect.height) / 2
        let steps = 72
        for i in 0...steps {
            let a = Double(i) / Double(steps) * .pi * 2
            let wobble = 1 + 0.045 * sin(a * 7 + 0.6) + 0.03 * sin(a * 11 + 1.9) + 0.02 * sin(a * 3)
            let pt = CGPoint(x: c.x + CGFloat(cos(a) * wobble) * r * 0.95, y: c.y + CGFloat(sin(a) * wobble) * r * 0.95)
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        p.closeSubpath()
        return p
    }
}

/// 纸纹：确定性的细噪点 + 几条极淡的纤维，不引入图片资源。
private struct EnvelopePaperGrain: View {
    var seed: UInt64 = 1
    var body: some View {
        Canvas { ctx, size in
            var state = seed &* 6364136223846793005 &+ 1442695040888963407
            func next() -> Double {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                return Double(state >> 33) / Double(1 << 31)
            }
            let count = Int(size.width * size.height / 90)
            for _ in 0..<count {
                let x = next() * size.width, y = next() * size.height
                let d = 0.6 + next() * 0.9
                ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: d, height: d)), with: .color(.black.opacity(0.025 + next() * 0.03)))
            }
            for _ in 0..<Int(size.width / 18) {
                var path = Path()
                let x = next() * size.width, y = next() * size.height
                path.move(to: CGPoint(x: x, y: y))
                path.addQuadCurve(to: CGPoint(x: x + 14 + next() * 20, y: y + next() * 6 - 3), control: CGPoint(x: x + 8, y: y + next() * 8 - 4))
                ctx.stroke(path, with: .color(.black.opacity(0.03)), lineWidth: 0.5)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 信笺横线。
private struct LetterRuledLines: View {
    let spacing: CGFloat
    let color: Color
    var body: some View {
        Canvas { ctx, size in
            var y = spacing
            while y < size.height {
                var path = Path()
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: size.width, y: y))
                ctx.stroke(path, with: .color(color), lineWidth: 0.7)
                y += spacing
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 落款旁的圆形邮戳：双圈 + 俱乐部名 + 日期。
private struct LetterPostmark: View {
    let date: Date
    let ink: Color
    var body: some View {
        ZStack {
            Circle().stroke(ink.opacity(0.75), lineWidth: 1.4)
            Circle().inset(by: 5).stroke(ink.opacity(0.55), style: StrokeStyle(lineWidth: 0.8, dash: [2, 2]))
            VStack(spacing: 1) {
                Text("BOJI CLUB")
                    .font(.system(size: 7.5, weight: .bold, design: .serif))
                    .tracking(0.8)
                Text(ClubDates.label(date, format: "yyyy.MM.dd"))
                    .font(.system(size: 8, weight: .semibold, design: .monospaced))
                Text("会员来信")
                    .font(.system(size: 7.5, weight: .semibold))
            }
            .foregroundStyle(ink.opacity(0.85))
        }
        .accessibilityHidden(true)
    }
}

// MARK: - BUILD178f #13：信封订阅页重做
// 原来未拆封是「三角形拼起来的卡片」，拆开后是一张白底横线纸，既不像信封也没有氛围。
// 现在：夜里台灯下的一封航空信（红蓝斜纹边框 + 邮票 + 邮戳 + 手写收件人）→ 轻触后翻到背面 →
// 火漆裂成两半、碎屑掉落 → 封口掀开、暖光从信封口溢出、金色微尘飘起 → 信纸抽出并展开 →
// 正文逐字写出（保留逐字震动）→ 落款处「盖」上一枚火漆章。撒花和信封不搭，用光和微尘代替。

/// 邮票的齿孔边：矩形四周挖出一圈半圆。
private struct StampPerforatedShape: Shape {
    var radius: CGFloat = 2.6
    var spacing: CGFloat = 7.5
    func path(in rect: CGRect) -> Path {
        var holes = Path()
        func row(from a: CGPoint, to b: CGPoint) {
            let length = hypot(b.x - a.x, b.y - a.y)
            let count = max(2, Int(length / spacing))
            for i in 0...count {
                let t = CGFloat(i) / CGFloat(count)
                let c = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
                holes.addEllipse(in: CGRect(x: c.x - radius, y: c.y - radius, width: radius * 2, height: radius * 2))
            }
        }
        row(from: CGPoint(x: rect.minX, y: rect.minY), to: CGPoint(x: rect.maxX, y: rect.minY))
        row(from: CGPoint(x: rect.minX, y: rect.maxY), to: CGPoint(x: rect.maxX, y: rect.maxY))
        row(from: CGPoint(x: rect.minX, y: rect.minY), to: CGPoint(x: rect.minX, y: rect.maxY))
        row(from: CGPoint(x: rect.maxX, y: rect.minY), to: CGPoint(x: rect.maxX, y: rect.maxY))
        return Path(rect).bojiSubtracting(holes)
    }
}

/// 邮戳旁的波浪注销线。
private struct PostmarkWavesShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        for line in 0..<4 {
            let y0 = rect.minY + rect.height * (CGFloat(line) + 0.5) / 4
            p.move(to: CGPoint(x: rect.minX, y: y0))
            var x = rect.minX
            while x <= rect.maxX {
                p.addLine(to: CGPoint(x: x, y: y0 + sin((x - rect.minX) / rect.width * .pi * 5) * 2.6))
                x += 2
            }
        }
        return p
    }
}

/// 航空信的红蓝斜纹边框。
private struct AirmailBorder: View {
    var band: CGFloat = 8
    var body: some View {
        Canvas { ctx, size in
            var ring = Path(CGRect(origin: .zero, size: size))
            ring.addRect(CGRect(x: band, y: band, width: size.width - band * 2, height: size.height - band * 2))
            ctx.clip(to: ring, style: FillStyle(eoFill: true))
            let step: CGFloat = 11
            var i = 0
            var x: CGFloat = -size.height
            while x < size.width + size.height {
                var stripe = Path()
                stripe.move(to: CGPoint(x: x, y: 0))
                stripe.addLine(to: CGPoint(x: x + step * 0.62, y: 0))
                stripe.addLine(to: CGPoint(x: x + step * 0.62 + size.height, y: size.height))
                stripe.addLine(to: CGPoint(x: x + size.height, y: size.height))
                stripe.closeSubpath()
                let color = i % 2 == 0 ? Color(red: 0.78, green: 0.20, blue: 0.20) : Color(red: 0.16, green: 0.30, blue: 0.62)
                ctx.fill(stripe, with: .color(color.opacity(0.85)))
                x += step
                i += 1
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 火漆左右两半的裂缝（锯齿）。
private struct WaxCrackHalf: Shape {
    let left: Bool
    func path(in rect: CGRect) -> Path {
        let pts: [CGFloat] = [0.50, 0.44, 0.56, 0.47, 0.55, 0.45, 0.53, 0.50]
        var p = Path()
        let edge = left ? rect.minX - 4 : rect.maxX + 4
        p.move(to: CGPoint(x: edge, y: rect.minY - 4))
        for (i, f) in pts.enumerated() {
            p.addLine(to: CGPoint(x: rect.minX + rect.width * f, y: rect.minY + rect.height * CGFloat(i) / CGFloat(pts.count - 1)))
        }
        p.addLine(to: CGPoint(x: edge, y: rect.maxY + 4))
        p.closeSubpath()
        return p
    }
}

/// 会裂开的火漆印：裂成左右两半向下掉，并崩出几粒碎屑。
private struct BojiCrackingWaxSeal: View {
    var broken: Bool
    var pulse: Bool
    private let crumbs: [(x: CGFloat, y: CGFloat, r: CGFloat)] = [(-30, 52, 3), (24, 60, 2.4), (-12, 70, 2), (36, 44, 2.8), (6, 78, 1.8), (-40, 30, 2.2), (44, 72, 1.6)]

    var body: some View {
        ZStack {
            ForEach(Array(crumbs.enumerated()), id: \.offset) { _, c in
                Circle()
                    .fill(Color(red: 0.55, green: 0.10, blue: 0.10))
                    .frame(width: c.r * 2, height: c.r * 2)
                    .offset(x: broken ? c.x : 0, y: broken ? c.y : 0)
                    .opacity(broken ? 1 : 0)
                    .animation(.easeOut(duration: 0.9), value: broken)
            }
            BojiWaxSealBadge(broken: false, pulse: pulse && !broken)
                .mask(WaxCrackHalf(left: true).frame(width: 66, height: 66))
                .rotationEffect(.degrees(broken ? -28 : 0), anchor: .bottomLeading)
                .offset(x: broken ? -22 : 0, y: broken ? 46 : 0)
                .opacity(broken ? 0 : 1)
            BojiWaxSealBadge(broken: false, pulse: pulse && !broken)
                .mask(WaxCrackHalf(left: false).frame(width: 66, height: 66))
                .rotationEffect(.degrees(broken ? 24 : 0), anchor: .bottomTrailing)
                .offset(x: broken ? 24 : 0, y: broken ? 52 : 0)
                .opacity(broken ? 0 : 1)
        }
        .animation(.easeIn(duration: 0.55), value: broken)
        .accessibilityHidden(true)
    }
}

/// 从信封口飘起的金色微尘：慢慢上升、左右摆、一闪一闪。
private struct EnvelopeGoldDust: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let start: Date
    var density: Int = 70
    private struct Mote { let x: Double, speed: Double, sway: Double, phase: Double, size: Double, delay: Double }
    private let motes: [Mote]

    /// BUILD179 #2：原来每次父视图重算（拆信每个阶段、逐字写出时每 60ms 一次）都会重新随机一组微尘，
    /// 所有光点瞬间换位置——看起来就是「一闪一闪、不丝滑」。改为固定种子，粒子位置在整个过程中连续。
    private struct SeededGenerator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
    }

    init(start: Date, density: Int = 70) {
        self.start = start
        self.density = density
        var generator = SeededGenerator(state: 0xB0B1_C1AB)
        motes = (0..<70).map { _ in
            Mote(x: Double.random(in: 0.18...0.82, using: &generator),
                 speed: Double.random(in: 0.06...0.16, using: &generator),
                 sway: Double.random(in: 6...22, using: &generator),
                 phase: Double.random(in: 0...6.28, using: &generator),
                 size: Double.random(in: 1.4...3.6, using: &generator),
                 delay: Double.random(in: 0...1.8, using: &generator))
        }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: scenePhase != .active || reduceMotion)) { context in
            let t = context.date.timeIntervalSince(start)
            Canvas { ctx, size in
                guard t > 0 else { return }
                for m in motes.prefix(density) {
                    let time = t - m.delay
                    guard time > 0 else { continue }
                    let life = 5.5
                    let local = time.truncatingRemainder(dividingBy: life)
                    let rise = local * m.speed * size.height
                    let y = size.height * 0.52 - rise
                    let x = m.x * size.width + sin(local * 1.3 + m.phase) * m.sway
                    let twinkle = 0.45 + 0.55 * abs(sin(local * 3 + m.phase))
                    let fade = min(1, local / 0.6) * max(0, 1 - local / life)
                    let r = m.size
                    ctx.opacity = twinkle * fade
                    ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                             with: .color(Color(red: 1.0, green: 0.86, blue: 0.52)))
                    ctx.opacity = twinkle * fade * 0.35
                    ctx.fill(Path(ellipseIn: CGRect(x: x - r * 3, y: y - r * 3, width: r * 6, height: r * 6)),
                             with: .color(Color(red: 1.0, green: 0.78, blue: 0.40)))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct MembershipEnvelopeSheet: View {
    let feature: MemberFeature
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @EnvironmentObject private var membership: MembershipService

    private enum Phase: Int, Comparable {
        case sealed, flipped, sealBroken, flapOpen, letterOut, opened
        static func < (a: Phase, b: Phase) -> Bool { a.rawValue < b.rawValue }
    }
    @State private var phase: Phase = .sealed
    @State private var flapBehind = false
    @State private var unfolded = false
    @State private var typed = 0
    @State private var stamped = false
    @State private var sealPulse = false
    @State private var glow = false
    @State private var dustStart = Date.distantFuture
    @State private var floatUp = false
    /// BUILD179 #2：iOS 26 上非全高的弹层会悬浮、离屏幕底部留一条缝，露出下面浅色页面 → 「信封卡片下方有白边」。
    /// 统一用全高弹层，深色书桌铺满整屏。
    private static let sealedDetent: PresentationDetent = .large
    @State private var detent: PresentationDetent = MembershipEnvelopeSheet.sealedDetent
    @State private var legalDocument: LegalDocument?
    @State private var showFullMembership = false
    @State private var showingOfferCodeRedemption = false
    @State private var showingPurchaseDiagnostics = false
    private let typeHaptic = UIImpactFeedbackGenerator(style: .soft)

    private var envelopeStatusMessage: String? {
        if let notice = membership.notice, !notice.isEmpty { return notice }
        if let reconciliation = membership.reconciliationError, !reconciliation.isEmpty { return reconciliation }
        if let offerings = membership.offeringsError, !offerings.isEmpty { return offerings }
        if case let .failed(reason) = membership.state, !reason.isEmpty { return reason }
        if case let .unavailable(reason) = membership.state, !reason.isEmpty { return reason }
        return nil
    }

    private var largeType: Bool { typeSize >= .accessibility1 }

    // 色板：夜里的书桌 + 台灯暖光；纸是暖米色，墨水是深棕，火漆是酒红。
    private let deskTop = Color(red: 0.17, green: 0.13, blue: 0.11)
    private let deskBottom = Color(red: 0.07, green: 0.055, blue: 0.05)
    private let paper = Color(red: 0.975, green: 0.952, blue: 0.905)
    private let paperShade = Color(red: 0.93, green: 0.90, blue: 0.84)
    private let ink = Color(red: 0.24, green: 0.17, blue: 0.12)
    private let cream = Color(red: 0.98, green: 0.94, blue: 0.86)
    private let wax = Color(red: 0.62, green: 0.12, blue: 0.13)

    private var lines: [String] {
        ["致 正在变好的你，", feature.lead + "。", "拍一张照，就记下一餐；", "做完一组，它替你记着；", "每天晚上，替你写好今天。", "我们一起，慢慢变好。"]
    }
    private var totalChars: Int { lines.reduce(0) { $0 + $1.count } }

    private func handwritingFont(size: CGFloat) -> Font {
        .custom("ZCOOLKuaiLe-Regular", size: size, relativeTo: .body)
    }

    var body: some View {
        ZStack {
            desk
            if phase == .opened || largeType {
                letterStage
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            } else {
                envelopeStage
                    .transition(.opacity)
            }
            if !reduceMotion {
                EnvelopeGoldDust(start: dustStart, density: phase == .opened ? 34 : 70)
                    .ignoresSafeArea()
            }
        }
        .presentationDetents([.large], selection: $detent)
        .presentationDragIndicator(.hidden)
        .bojiSheetRadius(30)
        // 不用 preferredColorScheme：它是窗口级偏好，弹层关掉后会把深色残留到别的页面。
        .environment(\.colorScheme, .dark)
        .bojiSheetBackground(deskBottom)
        .sheet(item: $legalDocument) { LegalDocumentView(document: $0) }
        .sheet(isPresented: $showFullMembership) {
            NavigationStack {
                MembershipView()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭") { showFullMembership = false }
                        }
                    }
            }
        }
        .sheet(isPresented: $showingPurchaseDiagnostics) {
            MembershipPurchaseDiagnosticsView()
        }
        .offerCodeRedemption(isPresented: $showingOfferCodeRedemption) { result in
            if case .success = result {
                membership.restorePurchases()
            }
        }
        .onAppear {
            typeHaptic.prepare()
            if largeType {
                phase = .opened; unfolded = true; typed = totalChars; stamped = true; detent = .large
            } else if !reduceMotion {
                withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true)) { sealPulse = true }
                withAnimation(.easeInOut(duration: 2.4).repeatForever(autoreverses: true)) { floatUp = true }
            }
        }
        .bojiOnChange(of: detent) { _, newValue in
            // 往上拉弹层也算「拆信」（上划手势会先被系统用来拉高弹层）。
            guard phase == .sealed, !largeType else { return }
            if newValue != MembershipEnvelopeSheet.sealedDetent { open() }
        }
    }

    // MARK: 书桌与台灯

    private var desk: some View {
        ZStack {
            LinearGradient(colors: [deskTop, deskBottom], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Color(red: 1.0, green: 0.72, blue: 0.38).opacity(0.30), .clear],
                           center: UnitPoint(x: 0.5, y: 0.12), startRadius: 10, endRadius: 360)
            EnvelopePaperGrain(seed: 77).opacity(0.5)
        }
        .ignoresSafeArea()
    }

    private var handle: some View {
        Capsule().fill(cream.opacity(0.3)).frame(width: 38, height: 4.5).padding(.top, 10)
    }

    // MARK: 未拆封：信封正面 → 翻面 → 火漆裂开 → 封口掀开 → 信纸抽出

    private var envelopeStage: some View {
        VStack(spacing: 16) {
            handle
            Spacer(minLength: 0)
            Text(feature.lead)
                .font(handwritingFont(size: 19))
                .foregroundStyle(cream)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .padding(.horizontal, 28)
                .opacity(phase >= .flapOpen ? 0 : 1)

            Button(action: open) {
                ZStack {
                    envelopeBack
                        .rotation3DEffect(.degrees(phase >= .flipped ? 0 : -180), axis: (x: 0, y: 1, z: 0), perspective: 0.55)
                        .opacity(phase >= .flipped ? 1 : 0)
                    envelopeFront
                        .rotation3DEffect(.degrees(phase >= .flipped ? 180 : 0), axis: (x: 0, y: 1, z: 0), perspective: 0.55)
                        .opacity(phase >= .flipped ? 0 : 1)
                }
                .frame(width: 312, height: 204)
                .offset(y: floatUp && phase == .sealed ? -4 : 0)
                .shadow(color: .black.opacity(0.45), radius: 22, x: 0, y: 16)
            }
            .buttonStyle(.bojiTap)
            .accessibilityLabel("拆开这封会员来信")
            .padding(.top, 34)

            Text(phase == .sealed ? "轻触信封，拆开这封信" : " ")
                .font(handwritingFont(size: 14))
                .foregroundStyle(cream.opacity(0.6))
                .padding(.top, 6)
            Spacer(minLength: 0)
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .simultaneousGesture(DragGesture(minimumDistance: 18).onEnded { value in
            if value.translation.height < -32 { open() }
        })
    }

    /// 正面：航空信边框 + 手写收件人 + 邮票 + 邮戳。
    private var envelopeFront: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(LinearGradient(colors: [paper, paperShade], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay { EnvelopePaperGrain(seed: 5).clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous)) }
            AirmailBorder().clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))

            // 邮票
            ZStack {
                StampPerforatedShape().fill(Color(red: 0.99, green: 0.97, blue: 0.93))
                RoundedRectangle(cornerRadius: 2)
                    .fill(LinearGradient(colors: [Color(red: 0.16, green: 0.33, blue: 0.30), Color(red: 0.09, green: 0.20, blue: 0.19)], startPoint: .top, endPoint: .bottom))
                    .padding(5)
                VStack(spacing: 2) {
                    BojiBrandMark(size: 20, style: .onDark)
                    Text("MEMBER").font(.system(size: 6.5, weight: .heavy, design: .serif)).tracking(1).foregroundStyle(cream)
                    Text("壹年").font(.system(size: 8, weight: .bold, design: .serif)).foregroundStyle(Color(red: 0.95, green: 0.82, blue: 0.52))
                }
            }
            .frame(width: 52, height: 64)
            .rotationEffect(.degrees(3))
            .shadow(color: .black.opacity(0.18), radius: 1.5, x: 0.5, y: 1)
            .position(x: 312 - 44, y: 50)

            PostmarkWavesShape()
                .stroke(ink.opacity(0.42), lineWidth: 1.1)
                .frame(width: 86, height: 28)
                .position(x: 312 - 104, y: 50)
            LetterPostmark(date: Date(), ink: ink)
                .frame(width: 54, height: 54)
                .rotationEffect(.degrees(-14))
                .opacity(0.8)
                .position(x: 312 - 74, y: 70)

            VStack(alignment: .leading, spacing: 6) {
                Text("致").font(handwritingFont(size: 13)).foregroundStyle(ink.opacity(0.6))
                Text("正在变好的你").font(handwritingFont(size: 25)).foregroundStyle(ink)
                Rectangle().fill(ink.opacity(0.22)).frame(width: 156, height: 0.8)
                Text("薄肌俱乐部　寄").font(handwritingFont(size: 12)).foregroundStyle(ink.opacity(0.6))
            }
            .position(x: 118, y: 132)

            Text("PAR AVION  会员来信")
                .font(.system(size: 8, weight: .bold, design: .serif))
                .tracking(1.4)
                .foregroundStyle(Color(red: 0.16, green: 0.30, blue: 0.62).opacity(0.8))
                .position(x: 86, y: 30)
        }
        .frame(width: 312, height: 204)
    }

    /// 背面：三片折袋 + 封口盖 + 火漆。信纸藏在袋身后面，拆开后向上抽出。
    private var envelopeBack: some View {
        ZStack {
            // 信纸（在袋身之后）
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(paper)
                .overlay(alignment: .top) {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("致 正在变好的你，").font(handwritingFont(size: 14)).foregroundStyle(ink)
                        ForEach(0..<3, id: \.self) { _ in Rectangle().fill(ink.opacity(0.12)).frame(height: 0.8) }
                    }
                    .padding(16)
                }
                .frame(width: 282, height: 190)
                .offset(y: phase >= .letterOut ? -132 : 0)
                .zIndex(1)

            // 封口盖：未掀开时盖在最上层，掀开后翻到信纸后面
            EnvelopeTopFlapShape()
                .fill(LinearGradient(colors: [paperShade, paper], startPoint: .top, endPoint: .bottom))
                .overlay { EnvelopePaperGrain(seed: 9).clipShape(EnvelopeTopFlapShape()) }
                .overlay { EnvelopeTopFlapShape().stroke(ink.opacity(0.14), lineWidth: 0.8) }
                .frame(width: 312, height: 204)
                .rotation3DEffect(.degrees(phase >= .flapOpen ? -172 : 0), axis: (x: 1, y: 0, z: 0), anchor: .top, perspective: 0.5)
                .zIndex(flapBehind ? 0 : 4)

            // 袋身与三片折袋
            ZStack {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(paper)
                    .overlay { EnvelopePaperGrain(seed: 3).clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous)) }
                EnvelopeLeftPocketShape().fill(paperShade)
                EnvelopeRightPocketShape().fill(paperShade)
                EnvelopeBottomPocketShape().fill(Color(red: 0.95, green: 0.925, blue: 0.87))
                EnvelopeLeftPocketShape().stroke(ink.opacity(0.10), lineWidth: 0.8)
                EnvelopeRightPocketShape().stroke(ink.opacity(0.10), lineWidth: 0.8)
                EnvelopeBottomPocketShape().stroke(ink.opacity(0.12), lineWidth: 0.8)
                // 拆开后信封口透出的暖光
                Ellipse()
                    .fill(RadialGradient(colors: [Color(red: 1, green: 0.93, blue: 0.72).opacity(0.95), Color(red: 1, green: 0.75, blue: 0.4).opacity(0)], center: .center, startRadius: 2, endRadius: 150))
                    .frame(width: 300, height: 90)
                    .offset(y: -102)
                    // BUILD179 #2：去掉 plusLighter 叠加（压在米色信纸上会直接过曝成一片白，像闪了一下），
                    // 起始尺寸也不再从 0.4 猛放大，改为柔和地亮起。
                    .opacity(glow ? 0.8 : 0)
                    .scaleEffect(glow ? 1.05 : 0.85)
                    .blur(radius: 6)
            }
            .frame(width: 312, height: 204)
            .zIndex(2)

            BojiCrackingWaxSeal(broken: phase >= .sealBroken, pulse: sealPulse)
                .scaleEffect(0.86)
                .offset(y: 16)
                .zIndex(5)
        }
        .frame(width: 312, height: 204)
    }

    // MARK: 已拆开：信纸 + 逐字写出 + 盖章落款 + 开通栏

    private var letterStage: some View {
        VStack(spacing: 0) {
            handle.padding(.bottom, 4)
            ScrollView(showsIndicators: false) {
                VStack(spacing: 18) {
                    letterPaper
                        .rotationEffect(.degrees(-0.8))
                        .scaleEffect(x: 1, y: unfolded || reduceMotion ? 1 : 0.34, anchor: .top)
                        .rotation3DEffect(.degrees(unfolded || reduceMotion ? 0 : 62), axis: (x: 1, y: 0, z: 0), anchor: .top, perspective: 0.6)
                        .padding(.top, 10)

                    VStack(alignment: .leading, spacing: 10) {
                        Text([membership.annualRenewalDisclosure, membership.annualDailyPriceText].compactMap { $0 }.joined(separator: "\n"))
                            .font(.system(size: 13))
                            .lineSpacing(3)
                            .foregroundStyle(cream.opacity(0.72))
                        Button {
                            BojiHaptics.tick()
                            showFullMembership = true
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "doc.text.magnifyingglass").font(.system(size: 13, weight: .semibold))
                                Text("查看完整会员权益与全部价格方案").font(.system(size: 13, weight: .semibold))
                                Spacer()
                                Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold))
                            }
                            .foregroundStyle(cream)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 11)
                            .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(cream.opacity(0.18), lineWidth: 0.7))
                        }
                        .buttonStyle(.bojiTap)
                    }
                    .opacity(typed >= totalChars || reduceMotion ? 1 : 0)
                    .animation(.easeOut(duration: 0.4), value: typed >= totalChars)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 16)
            }

            VStack(spacing: 10) {
                if let statusMessage = envelopeStatusMessage {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.circle.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(BojiColor.warningAmber)
                                .padding(.top, 1)
                            Text(statusMessage)
                                .font(.system(size: 13))
                                .foregroundStyle(cream)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if membership.package(for: .annual) == nil || membership.supportsPurchaseDiagnostics {
                            HStack(spacing: 16) {
                                if membership.package(for: .annual) == nil {
                                    Button("重新加载价格") {
                                        BojiHaptics.tick()
                                        membership.refresh(force: true)
                                    }
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(BojiColor.warningAmber)
                                }
                                if membership.supportsPurchaseDiagnostics {
                                    Button("查看购买诊断") {
                                        BojiHaptics.tick()
                                        showingPurchaseDiagnostics = true
                                    }
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(cream.opacity(0.85))
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(cream.opacity(0.22), lineWidth: 0.7))
                }

                Button(action: purchase) {
                    ZStack {
                        if membership.isBusy {
                            ProgressView().tint(ink)
                        } else {
                            Text(membership.annualPurchaseTitle)
                                .font(.system(size: 17, weight: .semibold))
                                .tracking(0.6)
                                .foregroundStyle(ink)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 54)
                    // BUILD179 #2：大红渐变按钮和书桌、信纸都不搭。改成和信纸同一块米白纸面 + 一圈香槟金细边，
                    // 墨色文字；光从台灯方向打下来，只留一点暖色投影。
                    .background(LinearGradient(colors: [Color(red: 0.99, green: 0.96, blue: 0.90), Color(red: 0.93, green: 0.87, blue: 0.76)], startPoint: .top, endPoint: .bottom), in: Capsule())
                    .overlay(Capsule().strokeBorder(Color(red: 0.86, green: 0.71, blue: 0.45).opacity(0.9), lineWidth: 1))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.55), lineWidth: 0.6).padding(2))
                    .shadow(color: Color(red: 1.0, green: 0.78, blue: 0.45).opacity(0.22), radius: 14, y: 6)
                }
                .buttonStyle(.bojiTap)
                .disabled(!membership.canUseStore || membership.package(for: .annual) == nil || membership.isBusy)
                .opacity((!membership.canUseStore || membership.package(for: .annual) == nil) ? 0.5 : 1)

                VStack(spacing: 8) {
                    HStack(spacing: 18) {
                        Button("恢复已有购买") { membership.restorePurchases() }
                        Button("兑换优惠码") { showingOfferCodeRedemption = true }
                            .disabled(!membership.canUseStore)
                        Button("先收起信封") { dismiss() }
                    }
                    HStack(spacing: 18) {
                        Button("使用条款") { legalDocument = .terms }
                        Button("隐私政策") { legalDocument = .privacy }
                    }
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(cream.opacity(0.6))
            }
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, 14)
            .background {
                LinearGradient(colors: [deskBottom.opacity(0), deskBottom], startPoint: .top, endPoint: .center)
                    .ignoresSafeArea(edges: .bottom)
            }
        }
    }

    private var letterPaper: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("BOJI CLUB  会员来信")
                    .font(.system(size: 11, weight: .bold, design: .serif))
                    .tracking(2)
                    .foregroundStyle(ink.opacity(0.5))
                Spacer()
                Text(ClubDates.label(Date(), format: "yyyy.MM.dd"))
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(ink.opacity(0.45))
            }
            .padding(.bottom, 10)

            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                typedLine(index, line, size: index == 0 ? 23 : 18)
            }

            HStack(alignment: .center, spacing: 12) {
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("—— 薄肌俱乐部").font(handwritingFont(size: 16)).foregroundStyle(ink.opacity(0.8))
                    Text(ClubDates.label(Date(), format: "yyyy年M月d日")).font(handwritingFont(size: 12.5)).foregroundStyle(ink.opacity(0.5))
                }
                .opacity(typed >= totalChars || reduceMotion ? 1 : 0)
                // 最后「啪」地盖上一枚火漆章。
                BojiWaxSealBadge(broken: false, pulse: false)
                    .scaleEffect(stamped ? 0.62 : 1.6)
                    .opacity(stamped ? 1 : 0)
                    .rotationEffect(.degrees(-10))
                    .frame(width: 48, height: 48)
                    .animation(.spring(response: 0.32, dampingFraction: 0.5), value: stamped)
            }
            .frame(height: 70)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 20)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(LinearGradient(colors: [paper, Color(red: 0.96, green: 0.93, blue: 0.87)], startPoint: .top, endPoint: .bottom))
                LetterRuledLines(spacing: 44, color: Color(red: 0.55, green: 0.42, blue: 0.30).opacity(0.16))
                    .padding(.top, 48)
                EnvelopePaperGrain(seed: 21)
                // 三折信纸的两道折痕
                GeometryReader { geo in
                    ForEach([1.0 / 3.0, 2.0 / 3.0], id: \.self) { f in
                        LinearGradient(colors: [.black.opacity(0.07), .white.opacity(0.5), .clear], startPoint: .top, endPoint: .bottom)
                            .frame(height: 5)
                            .offset(y: geo.size.height * f - 2)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        }
        .shadow(color: .black.opacity(0.45), radius: 18, x: 0, y: 12)
    }

    /// 一行信：逐字写出，正在写的位置有一个闪动的笔尖。版面先按全文占好，写的时候不跳行。
    private func typedLine(_ index: Int, _ text: String, size: CGFloat) -> some View {
        let start = lines.prefix(index).reduce(0) { $0 + $1.count }
        let visible = max(0, min(text.count, typed - start))
        let writing = visible > 0 && visible < text.count
        return ZStack(alignment: .bottomLeading) {
            Text(text).font(handwritingFont(size: size)).opacity(0)
            HStack(spacing: 1) {
                Text(String(text.prefix(visible))).font(handwritingFont(size: size)).foregroundStyle(ink)
                if writing {
                    Capsule().fill(ink.opacity(0.7)).frame(width: 1.6, height: size * 0.9)
                }
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, minHeight: 44, maxHeight: 44, alignment: .bottomLeading)
        .padding(.bottom, 0)
    }

    // MARK: 拆信编排

    private func open() {
        guard phase == .sealed else { return }
        if reduceMotion {
            BojiHaptics.latch()
            phase = .opened; unfolded = true; typed = totalChars; stamped = true
            return
        }
        Task { @MainActor in
            BojiHaptics.tick()
            withAnimation(.spring(response: 0.55, dampingFraction: 0.82)) { phase = .flipped }
            try? await Task.sleep(for: .milliseconds(560))
            BojiHaptics.heavyDrop()
            withAnimation(.easeIn(duration: 0.3)) { phase = .sealBroken }
            try? await Task.sleep(for: .milliseconds(320))
            BojiHaptics.tick()
            withAnimation(.spring(response: 0.5, dampingFraction: 0.86)) { phase = .flapOpen }
            withAnimation(.easeInOut(duration: 0.9)) { glow = true }
            dustStart = Date()
            try? await Task.sleep(for: .milliseconds(240))
            flapBehind = true
            try? await Task.sleep(for: .milliseconds(200))
            withAnimation(.spring(response: 0.6, dampingFraction: 0.84)) { phase = .letterOut }
            try? await Task.sleep(for: .milliseconds(380))
            // 暖光先退，再切到信纸页，避免两层同时消失 / 出现造成的闪烁。
            withAnimation(.easeOut(duration: 0.28)) { glow = false }
            try? await Task.sleep(for: .milliseconds(180))
            BojiHaptics.success()
            withAnimation(.smooth(duration: 0.5)) {
                phase = .opened
            }
            try? await Task.sleep(for: .milliseconds(220))
            withAnimation(.spring(response: 0.7, dampingFraction: 0.78)) { unfolded = true }
            try? await Task.sleep(for: .milliseconds(560))
            await typeLetter()
        }
    }

    /// 逐字写出，每个字一下轻震；标点处停一停，像真的在写。
    private func typeLetter() async {
        let all = lines.joined()
        var index = 0
        for character in all {
            index += 1
            typed = index
            if !"，。；、 ".contains(character) {
                typeHaptic.impactOccurred(intensity: 0.42)
                typeHaptic.prepare()
            }
            let pause: UInt64 = "，。；".contains(character) ? 220 : 58
            try? await Task.sleep(nanoseconds: pause * 1_000_000)
            if Task.isCancelled { typed = totalChars; break }
        }
        try? await Task.sleep(for: .milliseconds(260))
        stamped = true
        BojiHaptics.heavyDrop()
    }

    private func purchase() {
        BojiHaptics.latch()
        membership.purchase(.annual)
    }
}


// MARK: - BUILD169：订阅页功能故事

/// 四屏可左右滑动的功能小样。不放截图（会过期），用和 App 内同一套组件画出「这个能力长什么样」。
private struct ProFeatureStory: View {
    @State private var page = 0
    private let titles = [
        ("拍一餐，自动识别", "抠出食物、估算热量与三大营养素，你只需要核对。"),
        ("戴上手表，自动记组", "Apple Watch 识别一组做完了，点一下确认就记入。"),
        ("AI 排好你的一周", "按目标、场地和恢复节奏排课，随时改。"),
        ("每天一页，看见变化", "每天自动写好日报，周一给出下周的微调建议。")
    ]

    var body: some View {
        VStack(spacing: 10) {
            TabView(selection: $page) {
                ForEach(0..<4, id: \.self) { index in
                    VStack(alignment: .leading, spacing: 12) {
                        illustration(index)
                            .frame(maxWidth: .infinity)
                            .frame(height: 170)
                            .background(BojiColor.subtleSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                        Text(titles[index].0)
                            .font(.headline)
                            .foregroundStyle(BojiColor.textPrimary)
                        Text(titles[index].1)
                            .font(.subheadline)
                            .foregroundStyle(BojiColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 2)
                    .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: 262)

            HStack(spacing: 6) {
                ForEach(0..<4, id: \.self) { index in
                    Capsule()
                        .fill(index == page ? BojiColor.textPrimary : BojiColor.textTertiary.opacity(0.35))
                        .frame(width: index == page ? 18 : 6, height: 6)
                }
            }
            .animation(.snappy(duration: 0.25), value: page)
        }
        .task {
            // 自动轮播，用户手动滑过之后也继续按 4 秒节奏。
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled else { return }
                withAnimation(.smooth(duration: 0.5)) { page = (page + 1) % 4 }
            }
        }
    }

    @ViewBuilder
    private func illustration(_ index: Int) -> some View {
        switch index {
        case 0:
            ZStack {
                Image("BojiCutApple").resizable().scaledToFit().frame(height: 82)
                    .rotationEffect(.degrees(-8)).offset(x: -46, y: 6)
                Image("BojiCutBottle").resizable().scaledToFit().frame(height: 110)
                    .rotationEffect(.degrees(6)).offset(x: 36, y: -4)
                HStack(spacing: 6) {
                    macroChip("486", "kcal", .orange)
                    macroChip("32", "蛋白", .green)
                    macroChip("51", "碳水", .yellow)
                }
                .offset(y: 62)
            }
            .shadow(color: .black.opacity(0.12), radius: 10, y: 6)
        case 1:
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .fill(Color.black)
                .frame(width: 118, height: 140)
                .overlay {
                    VStack(spacing: 6) {
                        Label("识别到 10 次", systemImage: "checkmark.circle.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.green)
                        Text("杠铃卧推").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                        Text("60 kg").font(.system(size: 22, weight: .bold, design: .rounded)).foregroundStyle(.white)
                        Capsule().fill(.green).frame(width: 70, height: 22)
                            .overlay(Text("确认").font(.system(size: 11, weight: .bold)).foregroundStyle(.black))
                    }
                }
                .shadow(color: .black.opacity(0.25), radius: 12, y: 8)
        case 2:
            HStack(spacing: 6) {
                ForEach(Array(["一", "二", "三", "四", "五", "六", "日"].enumerated()), id: \.offset) { i, day in
                    VStack(spacing: 6) {
                        Text(day).font(.system(size: 11)).foregroundStyle(BojiColor.textTertiary)
                        Circle()
                            .fill([0, 2, 4].contains(i) ? BojiColor.textPrimary : Color.primary.opacity(0.06))
                            .frame(width: 30, height: 30)
                            .overlay(Text("\(i + 24)").font(.system(size: 13, weight: .semibold, design: .rounded))
                                .foregroundStyle([0, 2, 4].contains(i) ? BojiColor.invertedInk : BojiColor.textPrimary))
                        Text([0: "推", 2: "拉", 4: "腿"][i] ?? "休").font(.system(size: 11, weight: .medium))
                            .foregroundStyle([0, 2, 4].contains(i) ? BojiColor.textPrimary : BojiColor.textTertiary)
                    }
                }
            }
        default:
            VStack(alignment: .leading, spacing: 8) {
                Text("今日总结").font(.system(size: 13, weight: .bold)).foregroundStyle(BojiColor.textPrimary)
                ForEach(["训练  18 组  卧推进步 2.5 kg", "饮食  蛋白质达标 92%", "恢复  睡眠 7.4 小时"], id: \.self) { line in
                    HStack(spacing: 6) {
                        Circle().fill(BojiColor.emerald).frame(width: 5, height: 5)
                        Text(line).font(.system(size: 13)).foregroundStyle(BojiColor.textSecondary)
                    }
                }
            }
            .padding(16)
            .frame(width: 230, alignment: .leading)
            .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: .black.opacity(0.08), radius: 10, y: 6)
        }
    }

    private func macroChip(_ value: String, _ unit: String, _ tint: Color) -> some View {
        HStack(spacing: 2) {
            Text(value).font(.system(size: 13, weight: .bold, design: .rounded))
            Text(unit).font(.system(size: 11))
        }
        .foregroundStyle(BojiColor.textPrimary)
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(tint.opacity(0.5), lineWidth: 1))
    }
}

/// #23：会员能做什么，按使用场景讲（练 / 吃 / 看 / 排），每格一句话，一屏看完。
private struct ProScenarioGrid: View {
    private let items: [(icon: String, scene: String, title: String, detail: String)] = [
        ("figure.strengthtraining.traditional", "练的时候", "手表自动数次数", "智能休息倒计时，AirPods 点头记组"),
        ("camera.fill", "吃饭的时候", "拍一张就记好", "热量和三大营养素自动估算"),
        ("doc.text.fill", "每天晚上", "日报自动写好", "周一再送一份上周复盘"),
        ("sparkles", "不知道练什么", "AI 排好一周", "按目标和恢复随时微调")
    ]
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("会员可以")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(BojiColor.textSecondary)
                .padding(.horizontal, 4)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(items, id: \.title) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Image(systemName: item.icon)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(BojiColor.invertedInk)
                                .frame(width: 26, height: 26)
                                .background(BojiColor.inkPrimary, in: Circle())
                            Text(item.scene)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(BojiColor.textTertiary)
                        }
                        Text(item.title)
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(BojiColor.textPrimary)
                        Text(item.detail)
                            .font(.caption)
                            .foregroundStyle(BojiColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, minHeight: 118, alignment: .topLeading)
                    .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                }
            }
            Text("无广告，无排行，数据始终属于你")
                .font(.caption2)
                .foregroundStyle(BojiColor.textTertiary)
                .padding(.horizontal, 4)
        }
    }
}

/// 会员包含：只列确实需要会员的能力（与 MemberFeature 门禁一致）。
private struct ProIncludedList: View {
    private let items: [(icon: String, text: String)] = [
        ("dumbbell", "开始训练、记录每一组与有氧"),
        ("camera.viewfinder", "拍照 / 语音记一餐，自动估算营养"),
        ("sparkles", "AI 生成训练计划，按周微调"),
        ("doc.text", "每日日报与每周周报"),
        ("bubble.left.and.text.bubble.right", "随时问 Club AI 教练"),
        ("figure.run", "户外跑步轨迹与配速记录")
    ]
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("会员包含").font(.headline).foregroundStyle(BojiColor.textPrimary)
            ForEach(items, id: \.text) { item in
                HStack(spacing: 12) {
                    Image(systemName: item.icon)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .frame(width: 30, height: 30)
                        .background(Color.primary.opacity(0.06), in: Circle())
                    Text(item.text).font(.subheadline).foregroundStyle(BojiColor.textPrimary)
                    Spacer()
                }
            }
            Text("无广告、无排行，数据始终属于你。")
                .font(.caption)
                .foregroundStyle(BojiColor.textTertiary)
        }
        .padding(16)
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: ListMetrics.cardCornerRadius, style: .continuous))
    }
}

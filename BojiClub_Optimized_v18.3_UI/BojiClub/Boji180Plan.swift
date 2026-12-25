import SwiftUI
import UIKit

// BUILD180 · Plan：首页 Club AI 条、开始训练面板、AI 计划向导用到的视图与组件。
// 设计约束（用户反馈）：不用紫色/渐变圆标、不用黑底白字当选中态、不用大方块大图标。
// 选中态统一为「主题色淡底 + 勾选」，图标统一 SF Symbols 分层渲染，玻璃统一走系统材质。

// MARK: - 通用表面

/// L1 滚动内容卡统一表面：与 BojiCardSurface 完全同源（实色 cardSurface、无脏阴影、深色 6% 细描边），
/// 玻璃材质只留给 L2 悬浮交互控件（B180ControlSurface / BojiControlGlass），保证全 App 视觉统一与 120Hz 高刷顺滑。
struct B180CardSurface<S: InsettableShape>: ViewModifier {
    let shape: S
    var interactive: Bool = true
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var colorScheme

    @ViewBuilder func body(content: Content) -> some View {
        content
            .background(BojiColor.cardSurface, in: shape)
            .overlay {
                if contrast == .increased {
                    shape.strokeBorder(BojiColor.outline, lineWidth: 1).allowsHitTesting(false)
                } else if colorScheme == .dark {
                    shape.strokeBorder(Color.white.opacity(0.06), lineWidth: 0.5).allowsHitTesting(false)
                }
            }
    }
}

/// 小控件表面（胶囊、圆形按钮）：iOS 26 用透明系统玻璃，低版本用系统控件填充色。
struct B180ControlSurface<S: InsettableShape>: ViewModifier {
    let shape: S
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26.0, *), !reduceTransparency, contrast != .increased {
            content.glassEffect(.clear.interactive(), in: shape)
        } else {
            content
                .background(Color(uiColor: .tertiarySystemFill), in: shape)
                .overlay {
                    shape.strokeBorder(BojiColor.outline, lineWidth: 0.5)
                        .allowsHitTesting(false)
                }
        }
    }
}

extension View {
    func b180Card<S: InsettableShape>(_ shape: S, interactive: Bool = true) -> some View {
        modifier(B180CardSurface(shape: shape, interactive: interactive))
    }

    func b180Control<S: InsettableShape>(_ shape: S) -> some View {
        modifier(B180ControlSurface(shape: shape))
    }

    /// 出现时依次淡入上移；开了「减弱动态效果」时直接显示。
    func b180StaggerIn(_ index: Int, shown: Bool) -> some View {
        modifier(B180StaggerInModifier(index: index, shown: shown))
    }

    /// iOS 18 起：卡片作为下一页「放大转场」的起点。
    @ViewBuilder func b180ZoomSource(_ id: String, in namespace: Namespace.ID) -> some View {
        if #available(iOS 18.0, *) {
            self.matchedTransitionSource(id: id, in: namespace)
        } else {
            self
        }
    }

    /// iOS 18 起：页面从对应卡片放大出来；低版本保持系统默认的从底部弹出。
    @ViewBuilder func b180ZoomTransition(_ id: String, in namespace: Namespace.ID) -> some View {
        if #available(iOS 18.0, *) {
            self.navigationTransition(.zoom(sourceID: id, in: namespace))
        } else {
            self
        }
    }

    @ViewBuilder func b180Matched(_ id: String?, in namespace: Namespace.ID?) -> some View {
        if let id, let namespace {
            self.matchedGeometryEffect(id: id, in: namespace)
        } else {
            self
        }
    }
}

struct B180StaggerInModifier: ViewModifier {
    let index: Int
    let shown: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let visible = shown || reduceMotion
        return content
            .opacity(visible ? 1 : 0)
            .offset(y: visible ? 0 : 14)
            .animation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.86).delay(0.045 * Double(index)), value: shown)
    }
}

// MARK: - A. 首页 Club AI 条

/// BUILD180 #3：首页底部「Club AI 实验室 + 拍一餐」。
/// 去掉紫色渐变圆标和墨色胶囊：左边一条系统玻璃胶囊（单色 sparkles + 标题 + 一行真实状态），
/// 右边一枚独立的玻璃圆形相机按钮。iOS 26 上两块玻璃放在同一个 GlassEffectContainer 里，按压时会融合变形。
struct B180HomeClubAIBar: View {
    let subtitle: String
    /// BUILD182 #11：点按不再直接进实验室，而是原地展开成快捷卡片（由首页画在最上层）。
    let onOpen: () -> Void
    let onCamera: () -> Void
    /// 长按菜单「进入 Club AI 实验室」：老用户的习惯不丢。
    var onOpenLab: () -> Void = {}

    @Environment(\.bojiTheme) private var theme
    @State private var sparkleBounce = 0
    @State private var cameraBounce = 0
    /// 长按已经直接进了实验室：松手时不要再把快捷卡片展开。
    @State private var longPressFired = false

    var body: some View {
        HStack(spacing: 10) {
            Button {
                if longPressFired { longPressFired = false; return }
                BojiHaptics.tick()
                sparkleBounce += 1
                onOpen()
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 17, weight: .semibold))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(theme.accent)
                        .bojiBounce(sparkleBounce)
                        .frame(width: 22)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Club AI 实验室")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                            .lineLimit(1)
                        // 固定一行：洞察文字到达 / 刷新时高度不变，也不做动画。
                        Text(subtitle)
                            .font(.system(size: 13))
                            .foregroundStyle(BojiColor.textSecondary)
                            .lineLimit(1)
                            .transaction { $0.animation = nil }
                    }
                    Spacer(minLength: 4)
                    // BUILD183 #19：角标放进胶囊里面、替换右边的箭头。原来是挂在胶囊玻璃外面的 overlay，
                    // 和右边相机按钮同在一个 GlassEffectContainer 里，玻璃融合时被盖到下面、又伸进两个按钮之间的缝，被相机按钮挡住。
                    B180ClubAIBadge(showsChevronWhenEmpty: true)
                        .allowsHitTesting(false)
                }
                .padding(.leading, 14)
                .padding(.trailing, 12)
                .frame(maxWidth: .infinity, minHeight: 50)
                .contentShape(Capsule())
                .b180Control(Capsule())
            }
            .buttonStyle(.bojiTap)
            // BUILD182 #11：长按直接进实验室（老用户的习惯）。只在按住 0.5 秒后触发，不影响轻点。
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 0.5).onEnded { _ in
                    longPressFired = true
                    BojiHaptics.latch()
                    onOpenLab()
                    // 万一系统没有在松手时回调按钮（手指滑出按钮范围），过一会儿自己复位。
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { longPressFired = false }
                }
            )
            .accessibilityAction(named: "进入 Club AI 实验室") { onOpenLab() }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Club AI 实验室")
            .accessibilityValue(subtitle)
            .accessibilityHint("轻点打开快捷卡片")
            .accessibilityIdentifier("home_observation_hub")

            Button {
                BojiHaptics.tick()
                cameraBounce += 1
                onCamera()
            } label: {
                Image(systemName: "camera.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(BojiColor.textPrimary)
                    .bojiBounce(cameraBounce)
                    .frame(width: 50, height: 50)
                    .contentShape(Circle())
                    .b180Control(Circle())
            }
            .buttonStyle(.bojiTap)
            .accessibilityLabel("拍一餐")
            .accessibilityIdentifier("home_quick_camera")
        }
        .clubGlassGroup(spacing: 10)
    }
}

// MARK: - A2. BUILD182 #11：Club AI 角标 + 快捷卡片

/// 首页 Club AI 胶囊的状态：今天的日报有没有看过、上周周报、待确认的建议。
@MainActor
enum B180ClubAIStatus {
    static func todayKey() -> String { ClubDates.key(Date()) }

    static func todayDailyReady(store: AppStore, ai: AIService) -> Bool {
        let deleted = Set(store.state.deletedAIJobIDs ?? [])
        return ReportHistory.visible(ai.jobs, dateKey: todayKey(), deleted: deleted).first?.status == "succeeded"
    }

    static func dailyUnread(store: AppStore, ai: AIService) -> Bool {
        todayDailyReady(store: store, ai: ai)
            && !BojiReportDiscovery.flag("daily.opened.\(todayKey())", owner: store.editingAccountID)
    }

    static func weeklyUnread(store: AppStore, ai: AIService) -> Bool {
        let key = BojiReportDiscovery.lastWeeklyKey()
        return BojiReportDiscovery.isEarlyWeek() && BojiReportDiscovery.lastWeeklyReady(ai: ai, store: store)
            && !BojiReportDiscovery.flag("weekly.opened.\(key)", owner: store.editingAccountID)
    }

    /// 待确认：最近 7 天日报里还没采纳的「饮食目标微调建议」+ 实验室里还没采纳的周计划建议。
    static func pendingProposals(store: AppStore, ai: AIService, weekly: WeeklyReviewService) -> Int {
        let deleted = Set(store.state.deletedAIJobIDs ?? [])
        let calendar = ClubDates.calendar
        let today = calendar.startOfDay(for: Date())
        var nutrition = 0
        for back in 0..<7 {
            guard let day = calendar.date(byAdding: .day, value: -back, to: today) else { continue }
            if let job = ReportHistory.visible(ai.jobs, dateKey: ClubDates.key(day), deleted: deleted).first,
               job.status == "succeeded", job.result?.nutrition_proposal != nil,
               !store.hasAppliedAIJob("nutrition-prop-" + job.id) {
                nutrition += 1
                break   // 只算最新的一条（旧的建议已经被新的取代）
            }
        }
        let plans = WeeklyVersions.visible(days: store.state.days, local: weekly.reviews, deletedJobIDs: deleted)
            .filter { $0.result != nil && !$0.applied }
            .count
        return nutrition + plans
    }

    /// 只显示一个，优先级：日报 +1 > 周报 +1 > 待确认 N。
    static func badge(store: AppStore, ai: AIService, weekly: WeeklyReviewService) -> String? {
        if dailyUnread(store: store, ai: ai) { return "日报 +1" }
        if weeklyUnread(store: store, ai: ai) { return "周报 +1" }
        let pending = pendingProposals(store: store, ai: ai, weekly: weekly)
        return pending > 0 ? "待确认 \(pending)" : nil
    }

    static func markDailyOpened(store: AppStore) {
        let owner = store.editingAccountID
        BojiReportDiscovery.mark("daily.opened.\(todayKey())", owner: owner)
        BojiReportDiscovery.mark("first.daily.opened", owner: owner)
    }

    static func markWeeklyOpened(store: AppStore) {
        BojiReportDiscovery.mark("weekly.opened.\(BojiReportDiscovery.lastWeeklyKey())", owner: store.editingAccountID)
    }
}

/// 胶囊右上角的小角标。自己订阅 AI / 周报服务，首页 body 不跟着重算。
struct B180ClubAIBadge: View {
    /// BUILD183 #19：放在胶囊里面时，没有角标就显示原来的箭头（宽度不跳）。
    var showsChevronWhenEmpty = false
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var ai: AIService
    @EnvironmentObject private var weekly: WeeklyReviewService

    var body: some View {
        let text = B180ClubAIStatus.badge(store: store, ai: ai, weekly: weekly)
        ZStack(alignment: .trailing) {
            if let text {
                Text(text)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 8)
                    .frame(height: 20)
                    .background(Color.red, in: Capsule())
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
                    .accessibilityLabel(text)
            } else if showsChevronWhenEmpty {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(BojiColor.textTertiary)
                    .accessibilityHidden(true)
                    .transition(.opacity)
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: text)
    }
}

/// 点 Club AI 胶囊后原地长出来的快捷卡片：日报、周报两个大格 + 全部报告 / 自动生成日报 / 待确认建议 / 进入实验室。
struct B180ClubAIQuickCard: View {
    /// BUILD183 #2：卡片最多能有多高（胶囊顶边到顶栏底边之间）。超出时卡片内部滚动，不再往上顶到顶栏后面。
    var maxHeight: CGFloat = .infinity
    let onClose: () -> Void
    let onOpenToday: () -> Void
    let onOpenWeekly: () -> Void
    let onOpenReports: () -> Void
    let onOpenLab: () -> Void

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var ai: AIService
    @EnvironmentObject private var weekly: WeeklyReviewService
    @EnvironmentObject private var automation: ClubAutomationService
    @EnvironmentObject private var account: AccountService
    @Environment(\.bojiTheme) private var theme

    private var dailyStatus: String {
        if B180ClubAIStatus.todayDailyReady(store: store, ai: ai) {
            return B180ClubAIStatus.dailyUnread(store: store, ai: ai) ? "已写好，还没看" : "已写好"
        }
        if !ai.routingConsentGranted { return "云端 AI 已关闭，日报已暂停" }
        return automation.settings.dailyEnabled ? "今晚 \(BojiReportDiscovery.hourText(automation.settings.dailyHour)) 写好" : "自动日报已关闭"
    }

    private var weeklyStatus: String {
        if BojiReportDiscovery.lastWeeklyReady(ai: ai, store: store) {
            return B180ClubAIStatus.weeklyUnread(store: store, ai: ai) ? "周报写好了，还没看" : "周报写好了"
        }
        if !ai.routingConsentGranted { return "云端 AI 已关闭，周报已暂停" }
        return automation.settings.weeklyEnabled ? "周一 \(BojiReportDiscovery.hourText(automation.settings.weeklyHour)) 写好" : "自动周报已关闭"
    }

    private var autoDaily: Binding<Bool> {
        Binding(get: { automation.settings.dailyEnabled }, set: { on in
            guard let owner = account.user?.id else { return }
            var next = automation.settings
            next.dailyEnabled = on
            automation.update(next, expectedOwner: owner)
            BojiHaptics.selection()
        })
    }

    // BUILD185 #6：两个格子不再只写「已写好」「上周复盘已就绪」——格子里直接放日报 / 周报的第一句总结（2 行以内）
    // 和两三个小数字。日报：组数、摄入、蛋白；周报：训练天数、容量。还没写好时：一行「今晚 22:00 写好」+ 今天已有的数字。

    private var todayJob: AILocalJob? {
        let deleted = Set(store.state.deletedAIJobIDs ?? [])
        return ReportHistory.visible(ai.jobs, dateKey: B180ClubAIStatus.todayKey(), deleted: deleted).first
    }

    private var dailyStats: [(String, String)] {
        let log = store.log(for: Date())
        return [
            ("\(log.trainingLog.completedSets)", "组"),
            (log.calories > 0 ? "\(Int(log.calories.rounded()))" : "—", "千卡"),
            (log.protein > 0 ? "\(Int(log.protein.rounded()))" : "—", "g 蛋白")
        ]
    }

    private var dailyLine: String {
        if B180ClubAIStatus.todayDailyReady(store: store, ai: ai), let result = todayJob?.result {
            let text = (result.summary ?? result.headline ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { return Self.firstSentence(text) }
        }
        return dailyStatus
    }

    /// 上周（周一到周日）练了几天、总容量以及 7 天出勤点阵。
    private var lastWeekStats: (days: Int, volume: Double, dots: [Bool]) {
        let window = WeeklyReportWindow.previous(now: Date())
        var count = 0
        var volume = 0.0
        var dots: [Bool] = []
        var cursor = ClubDates.calendar.startOfDay(for: window.start)
        while cursor <= window.end {
            let log = store.log(for: cursor)
            let trained = log.hasConfirmedTraining
            dots.append(trained)
            if trained { count += 1; volume += log.confirmedTraining.volume }
            guard let next = ClubDates.calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
        }
        while dots.count < 7 { dots.append(false) }
        return (count, volume, Array(dots.prefix(7)))
    }

    private var weeklyStats: [(String, String)] {
        let stats = lastWeekStats
        let volume = stats.volume >= 1000 ? String(format: "%.1f", stats.volume / 1000) : "\(Int(stats.volume.rounded()))"
        return [("\(stats.days)", "天"), (stats.volume > 0 ? volume : "—", stats.volume >= 1000 ? "吨" : "kg")]
    }

    private var weeklyLine: String {
        if BojiReportDiscovery.lastWeeklyReady(ai: ai, store: store),
           let answer = BojiReportDiscovery.lastWeeklyJob(ai: ai, store: store)?.result?.coach?.answer {
            let plain = answer.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "#", with: "")
            let first = Self.firstSentence(plain)
            if !first.isEmpty { return first }
        }
        return weeklyStatus
    }

    private static func firstSentence(_ text: String) -> String {
        let cut = text.split(whereSeparator: { "。！？\n".contains($0) }).first.map(String.init) ?? text
        return cut.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var content: some View {
        let pending = B180ClubAIStatus.pendingProposals(store: store, ai: ai, weekly: weekly)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                BojiBrandMark(size: 18)
                Text("Club AI 实验室")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                Spacer()
                // BUILD183 #2：「进入实验室」从下面的行里拿到标题右侧，卡片少一行。
                Button {
                    BojiHaptics.tick()
                    onOpenLab()
                } label: {
                    HStack(spacing: 2) {
                        Text("实验室")
                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold))
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(BojiColor.textSecondary)
                    .frame(height: 30)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.bojiTap)
                .accessibilityLabel("进入实验室")
                Button {
                    BojiHaptics.tick()
                    onClose()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(BojiColor.textSecondary)
                        .frame(width: 30, height: 30)
                        .background(Color.primary.opacity(0.06), in: Circle())
                }
                .buttonStyle(.bojiTap)
                .accessibilityLabel("收起")
            }
            HStack(spacing: 10) {
                dailyCompactTile()
                weeklyCompactTile()
            }
            VStack(spacing: 0) {
                row(title: "全部报告", symbol: "tray.full", trailing: nil, action: onOpenReports)
                // 云端 AI 没开时整行不显示：上面的日报格子已经写着「云端 AI 已关闭，日报已暂停」，
                // 这里不再塞一个按钮（原来 54pt 的按钮放进 40pt 的行里，会盖住分隔线）。
                if ai.routingConsentGranted {
                    divider
                    HStack(spacing: 12) {
                        Image(systemName: "clock.badge.checkmark")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(BojiColor.textPrimary)
                            .frame(width: 22)
                        Text("自动生成日报")
                            .font(.system(size: 15))
                            .foregroundStyle(BojiColor.textPrimary)
                        Spacer(minLength: 6)
                        Toggle("自动生成日报", isOn: autoDaily)
                            .labelsHidden()
                            .tint(BojiColor.emerald)
                    }
                    .frame(height: 40)
                }
                if pending > 0 {
                    divider
                    row(title: "待确认建议", symbol: "checkmark.seal", trailing: "\(pending)", action: onOpenLab)
                }
            }
            .padding(.horizontal, 12)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .padding(14)
    }

    var body: some View {
        // 正常约 290pt；放不下时内部滚动（ViewThatFits 先试不滚动的版本）。
        ViewThatFits(in: .vertical) {
            content
                .fixedSize(horizontal: false, vertical: true)
            ScrollView(showsIndicators: false) { content }
                .frame(maxHeight: max(160, maxHeight))
        }
        .b180Card(RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: false)
        .shadow(color: .black.opacity(0.16), radius: 28, y: 12)
        // 底部一个指向胶囊的小三角：看得出是从胶囊长出来的。
        .overlay(alignment: .bottom) {
            B183PointerTriangle()
                .fill(.regularMaterial)
                .frame(width: 18, height: 8)
                .offset(y: 8)
                .accessibilityHidden(true)
        }
    }

    private var divider: some View {
        Rectangle().fill(BojiColor.listDivider).frame(height: 0.5).padding(.leading, 34)
    }

    private func dailyCompactTile() -> some View {
        let ready = B180ClubAIStatus.todayDailyReady(store: store, ai: ai)
        let unread = B180ClubAIStatus.dailyUnread(store: store, ai: ai)
        let log = store.log(for: Date())
        let calGoal = max(1200, (store.reportNutritionTarget(on: Date()) ?? NutritionTarget.estimate(store.state.profile)).targetCaloriesMid)
        let calProgress = min(1.0, max(0.0, log.calories / calGoal))
        return Button {
            BojiHaptics.tick()
            B180ClubAIStatus.markDailyOpened(store: store)
            onOpenToday()
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 5) {
                    Text("今日日报")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                    Spacer(minLength: 2)
                    if unread {
                        Circle().fill(Color.red).frame(width: 7, height: 7)
                    } else if !ready && ai.routingConsentGranted && automation.settings.dailyEnabled {
                        Text(BojiReportDiscovery.hourText(automation.settings.dailyHour))
                            .font(.system(size: 11, weight: .semibold).monospacedDigit())
                            .foregroundStyle(BojiColor.emerald)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(BojiColor.emerald.opacity(0.12), in: Capsule())
                    }
                }
                if ready {
                    Text(dailyLine)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(BojiColor.textPrimary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text("\(log.trainingLog.completedSets) 组  \(log.calories > 0 ? "\(Int(log.calories.rounded()))" : "—") 千卡")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(BojiColor.textSecondary)
                        .lineLimit(1)
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        HStack(alignment: .firstTextBaseline, spacing: 1) {
                            Text("\(log.trainingLog.completedSets)")
                                .font(.system(size: 17, weight: .semibold, design: .rounded).monospacedDigit())
                                .foregroundStyle(BojiColor.textPrimary)
                            Text("组")
                                .font(.system(size: 11))
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                        HStack(alignment: .firstTextBaseline, spacing: 1) {
                            Text(log.calories > 0 ? "\(Int(log.calories.rounded()))" : "—")
                                .font(.system(size: 17, weight: .semibold, design: .rounded).monospacedDigit())
                                .foregroundStyle(BojiColor.textPrimary)
                            Text("卡")
                                .font(.system(size: 11))
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    Capsule()
                        .fill(Color.primary.opacity(0.08))
                        .frame(height: 4)
                        .overlay(alignment: .leading) {
                            if calProgress > 0 {
                                Capsule()
                                    .fill(BojiColor.emerald)
                                    .scaleEffect(x: max(0.06, calProgress), y: 1, anchor: .leading)
                            }
                        }
                    Text(log.protein > 0 ? "蛋白 \(Int(log.protein.rounded()))g" : dailyStatus)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(BojiColor.textSecondary)
                        .lineLimit(1)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 88, alignment: .topLeading)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.bojiTap)
        .accessibilityElement(children: .combine)
    }

    private func weeklyCompactTile() -> some View {
        let ready = BojiReportDiscovery.lastWeeklyReady(ai: ai, store: store)
        let unread = B180ClubAIStatus.weeklyUnread(store: store, ai: ai)
        let stats = lastWeekStats
        let volumeText = stats.volume >= 1000
            ? String(format: "%.1f 吨", stats.volume / 1000)
            : (stats.volume > 0 ? "\(Int(stats.volume.rounded())) kg" : "暂无容量")
        return Button {
            BojiHaptics.tick()
            B180ClubAIStatus.markWeeklyOpened(store: store)
            onOpenWeekly()
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 5) {
                    Text("上周周报")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                    Spacer(minLength: 2)
                    if unread {
                        Circle().fill(Color.red).frame(width: 7, height: 7)
                    }
                }
                HStack(spacing: 5) {
                    ForEach(Array(stats.dots.enumerated()), id: \.offset) { _, trained in
                        Circle()
                            .fill(trained ? BojiColor.emerald : Color.primary.opacity(0.12))
                            .frame(width: 8, height: 8)
                    }
                }
                .padding(.vertical, 2)
                Text("\(stats.days) 天  \(volumeText)")
                    .font(.system(size: 15, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(BojiColor.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text(ready ? (unread ? "已生成，点开复盘" : "已复盘，点击回看") : (!ai.routingConsentGranted ? "云端 AI 已关闭，周报已暂停" : (automation.settings.weeklyEnabled ? "周一自动生成" : "自动周报已关")))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(ready && unread ? BojiColor.emerald : BojiColor.textSecondary)
                    .lineLimit(1)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 88, alignment: .topLeading)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.bojiTap)
        .accessibilityElement(children: .combine)
    }

    private func row(title: String, symbol: String, trailing: String?, action: @escaping () -> Void) -> some View {
        Button {
            BojiHaptics.tick()
            action()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(BojiColor.textPrimary)
                    .frame(width: 22)
                Text(title)
                    .font(.system(size: 15))
                    .foregroundStyle(BojiColor.textPrimary)
                Spacer(minLength: 6)
                if let trailing {
                    Text(trailing)
                        .font(.system(size: 13, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .frame(height: 18)
                        .background(Color.red, in: Capsule())
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(BojiColor.textTertiary)
            }
            .frame(height: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.bojiTap)
    }
}

/// BUILD183 #2：快捷卡片底部指向胶囊的小三角。
struct B183PointerTriangle: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

// MARK: - B. 开始训练面板

/// 训练节奏：本周练了几次、上一场练了什么、可以复练的上一场力量训练。全部来自本机真实记录。
struct B180TrainingRhythm {
    var weekCount = 0
    var lastDate: Date?
    var lastLabel = ""
    var daysAgo: Int?
    /// 最近一场「有力量动作」的训练（只取力量动作；纯有氧那天跳过，有氧走「有氧 / 跑步」入口）。
    var repeatExercises: [Exercise] = []
    var repeatLabel = ""
    var repeatDaysAgo: Int?
    var repeatMinutes = 0
    /// BUILD183 #4：最近 3 场力量训练（新到旧）。
    var recent: [RecentSession] = []

    struct RecentSession: Identifiable {
        let date: Date
        let label: String
        let exercises: [Exercise]
        let minutes: Int
        var id: Date { date }
    }

    var hasRepeat: Bool { !repeatExercises.isEmpty }

    /// 例：「本周已练 2 次 · 上次 胸 + 手臂，3 天前」。没有任何记录时返回 nil（只显示日期）。
    var summaryText: String? {
        guard weekCount > 0 || lastDate != nil else { return nil }
        var parts: [String] = [weekCount > 0 ? "本周已练 \(weekCount) 次" : "本周还没练"]
        if lastDate != nil, !lastLabel.isEmpty {
            parts.append("上次 \(lastLabel)，\(Self.agoText(daysAgo, date: lastDate))")
        }
        return parts.joined(separator: "  ")
    }

    static func agoText(_ days: Int?, date: Date?) -> String {
        guard let days else { return "" }
        switch days {
        case ...0: return "今天"
        case 1: return "昨天"
        case 2: return "前天"
        case 3...30: return "\(days) 天前"
        default: return date.map { ClubDates.label($0, format: "M月d日") } ?? "\(days) 天前"
        }
    }

    /// 按组数取前两个部位，例如「胸 + 手臂」；纯有氧显示「有氧」。
    static func label(for exercises: [Exercise]) -> String {
        var weights: [String: Int] = [:]
        var order: [String] = []
        for exercise in exercises {
            let raw = exercise.isCardioExercise ? "有氧" : exercise.muscle.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = raw.isEmpty ? "综合" : raw
            if weights[key] == nil { order.append(key) }
            weights[key, default: 0] += max(1, exercise.sets.count)
        }
        let sorted = order.sorted { (weights[$0] ?? 0) > (weights[$1] ?? 0) }
        return sorted.prefix(2).joined(separator: " + ")
    }

    @MainActor
    static func make(store: AppStore, date: Date) -> B180TrainingRhythm {
        var result = B180TrainingRhythm()
        let calendar = ClubDates.calendar
        let anchor = calendar.startOfDay(for: date)
        let anchorKey = ClubDates.key(date)
        let trained = store.derived.trainedDayKeys

        if let week = calendar.dateInterval(of: .weekOfYear, for: date) {
            for offset in 0..<7 {
                guard let day = calendar.date(byAdding: .day, value: offset, to: week.start), day < week.end else { continue }
                if trained.contains(ClubDates.key(day)) { result.weekCount += 1 }
            }
        }

        // 只往前找：日期键是 yyyy-MM-dd，字符串比较即时间先后。最多看最近 60 个训练日。
        let previous = trained.filter { $0 < anchorKey }.sorted(by: >).prefix(60)
        for key in previous {
            guard let log = store.state.days[key], let day = ClubDates.date(fromKey: key) else { continue }
            let exercises = log.trainingLog.exercises.filter { !$0.sets.isEmpty }
            guard !exercises.isEmpty else { continue }
            let ago = calendar.dateComponents([.day], from: calendar.startOfDay(for: day), to: anchor).day
            if result.lastDate == nil {
                result.lastDate = day
                result.lastLabel = label(for: exercises)
                result.daysAgo = ago
            }
            let strength = exercises.filter { !$0.isCardioExercise }
            if !strength.isEmpty {
                let picked = Array(strength.prefix(30))
                let blueprint = BojiPlanPackEngine.blueprint(named: "再练一次", muscleTag: "", from: picked)
                let rest = UserDefaults.standard.object(forKey: "training.rest.seconds") as? Int ?? 60
                let minutes = WorkoutDurationEstimate.minutes(movements: blueprint.movements, defaultRest: rest)
                if result.repeatExercises.isEmpty {
                    result.repeatExercises = picked
                    result.repeatLabel = label(for: strength)
                    result.repeatDaysAgo = ago
                    result.repeatMinutes = minutes
                }
                // BUILD183 #4：「最近练过」最近 3 场力量训练，每场都能「再练一次」。
                result.recent.append(RecentSession(date: day, label: label(for: strength), exercises: picked, minutes: minutes))
                if result.recent.count >= 3 { break }
            }
        }
        return result
    }
}

/// 「再练一次上次那场」：上一场力量训练的部位、动作数、预计时长和动作缩略图。整张卡可点。
struct B180RepeatLastCard: View {
    let rhythm: B180TrainingRhythm
    let action: () -> Void
    @Environment(\.bojiTheme) private var theme
    @State private var bounce = 0

    var body: some View {
        Button {
            BojiHaptics.tick()
            bounce += 1
            action()
        } label: {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 13, weight: .semibold))
                        .bojiBounce(bounce)
                    Text("再练一次")
                        .font(.system(size: 13, weight: .semibold))
                    Spacer(minLength: 8)
                    Text(B180TrainingRhythm.agoText(rhythm.repeatDaysAgo, date: nil))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(BojiColor.textTertiary)
                }
                .foregroundStyle(BojiColor.textSecondary)

                VStack(alignment: .leading, spacing: 4) {
                    Text(rhythm.repeatLabel.isEmpty ? "上一场训练" : rhythm.repeatLabel)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .lineLimit(1)
                    Text("\(rhythm.repeatExercises.count) 个动作  约 \(rhythm.repeatMinutes) 分钟  沿用上次的重量和次数")
                        .font(.system(size: 13))
                        .foregroundStyle(BojiColor.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }

                HStack(spacing: 12) {
                    thumbnails
                    Spacer(minLength: 8)
                    HStack(spacing: 6) {
                        Image(systemName: "play.fill").font(.system(size: 13, weight: .bold))
                        Text("开练").font(.system(size: 15, weight: .semibold))
                    }
                    .foregroundStyle(theme.onAccent)
                    .padding(.horizontal, 16)
                    .frame(height: 38)
                    .background(theme.accent, in: Capsule())
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(alignment: .topTrailing) {
                // 一点主题色的柔光，让这张卡有温度，但不是色块。
                RadialGradient(colors: [theme.accent.opacity(0.10), .clear], center: .topTrailing, startRadius: 4, endRadius: 220)
                    .allowsHitTesting(false)
            }
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .b180Card(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.bojiTap)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("再练一次：\(rhythm.repeatLabel)，\(rhythm.repeatExercises.count) 个动作，约 \(rhythm.repeatMinutes) 分钟")
        .accessibilityIdentifier("create-repeatLast")
    }

    private var thumbnails: some View {
        let shown = Array(rhythm.repeatExercises.prefix(5))
        let extra = rhythm.repeatExercises.count - shown.count
        return HStack(spacing: -8) {
            ForEach(Array(shown.enumerated()), id: \.element.id) { index, exercise in
                BojiPreviewExerciseThumb(exercise: exercise, index: index, size: 38)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(BojiColor.cardSurface, lineWidth: 2)
                    }
                    .zIndex(Double(shown.count - index))
            }
            if extra > 0 {
                Text("+\(extra)")
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(BojiColor.textSecondary)
                    .frame(width: 38, height: 38)
                    .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(BojiColor.cardSurface, lineWidth: 2)
                    }
            }
        }
        .accessibilityHidden(true)
    }
}

/// 「自由力量 / 有氧跑步」入口卡：同款玻璃卡，分层图标 + 一点同色柔光，不再一黑一白。
struct B180StartModeCard: View {
    let title: String
    let subtitle: String
    let symbol: String
    let tint: Color
    let identifier: String
    let action: () -> Void
    @State private var bounce = 0

    var body: some View {
        Button {
            BojiHaptics.tick()
            bounce += 1
            action()
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                Image(systemName: symbol)
                    .font(.system(size: 22, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(tint)
                    .bojiBounce(bounce)
                    .frame(height: 30, alignment: .leading)
                    .accessibilityHidden(true)
                Spacer(minLength: 18)
                Text(title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 13))
                    .foregroundStyle(BojiColor.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 3)
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 132, alignment: .topLeading)
            .background(alignment: .topLeading) {
                RadialGradient(colors: [tint.opacity(0.13), .clear], center: .topLeading, startRadius: 2, endRadius: 150)
                    .allowsHitTesting(false)
            }
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .b180Card(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.bojiTap)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title)，\(subtitle)")
        .accessibilityIdentifier(identifier)
    }
}

/// 训练包封面卡（横向滑动用）。封面复用训练包自己的封面（含自定义照片），下方一行动作数与时长。
struct B180PackCoverCard: View {
    let pack: ManualPlanTemplate
    let action: () -> Void

    private var movements: [ManualPlanMovement] { BojiPlanPackEngine.movements(from: pack) }
    private var minutes: Int {
        WorkoutDurationEstimate.minutes(movements: movements, defaultRest: UserDefaults.standard.object(forKey: "training.rest.seconds") as? Int ?? 60)
    }

    var body: some View {
        Button {
            BojiHaptics.tick()
            action()
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                BojiPackCoverArtworkView(
                    packID: pack.id,
                    title: pack.draft.title,
                    muscleTag: pack.draft.planIntent ?? "",
                    compact: true
                )
                .frame(height: 128)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                Text("\(movements.count) 个动作  约 \(minutes) 分钟")
                    .font(.system(size: 13, weight: .medium).monospacedDigit())
                    .foregroundStyle(BojiColor.textSecondary)
                    .lineLimit(1)
                    .padding(.horizontal, 4)
            }
            .frame(width: 208)
            .contentShape(Rectangle())
        }
        .buttonStyle(.bojiTap)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("训练包 \(pack.draft.title)，\(movements.count) 个动作，约 \(minutes) 分钟")
    }
}

/// 横向列表最后一张：「全部训练包」。
struct B180AllPacksCard: View {
    let count: Int
    let action: () -> Void

    var body: some View {
        Button {
            BojiHaptics.tick()
            action()
        } label: {
            VStack(spacing: 10) {
                Image(systemName: "square.stack.3d.up")
                    .font(.system(size: 22, weight: .medium))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(BojiColor.textSecondary)
                Text("全部训练包")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                Text(count > 0 ? "共 \(count) 个  可新建" : "精选与自建")
                    .font(.system(size: 13))
                    .foregroundStyle(BojiColor.textTertiary)
            }
            // BUILD182 #8：和竖版训练包封面卡一样高。
            .frame(width: 132, height: 208)
            .b180Card(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.bojiTap)
        .accessibilityLabel("全部训练包")
    }
}

/// 设置页样式的一行：单色图标 + 标题 + 说明 + chevron。用于「编排长期课表」这类低频入口。
struct B180SettingsStyleRow: View {
    let symbol: String
    let title: String
    let subtitle: String
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button {
            BojiHaptics.tick()
            action()
        } label: {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .regular))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(BojiColor.textPrimary)
                    .frame(width: 26)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 17))
                        .foregroundStyle(BojiColor.textPrimary)
                    Text(subtitle)
                        .font(.system(size: 13))
                        .foregroundStyle(BojiColor.textSecondary)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(BojiColor.textTertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(.bojiTapRow)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
    }
}

/// 分组列表容器：白卡 + 发丝线，行之间用 `B180ChoiceDivider`。
struct B180ListGroup<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 0) { content() }
            .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(BojiColor.outline, lineWidth: 0.5)
                    .allowsHitTesting(false)
            }
    }
}

struct B180ChoiceDivider: View {
    var inset: CGFloat = 56
    var body: some View {
        Divider()
            .overlay(BojiColor.divider)
            .padding(.leading, inset)
    }
}

/// 分区小标题（「立刻开练」「训练包」…），右侧可放一个次要按钮。
struct B180SectionHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(BojiColor.textSecondary)
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.horizontal, 4)
    }
}

extension B180SectionHeader where Trailing == EmptyView {
    init(title: String) {
        self.init(title: title) { EmptyView() }
    }
}

// MARK: - C. AI 计划向导组件

/// iOS 设置式的选项行：单色图标 + 标题 + 说明 + 右侧勾选。
/// 选中：整行主题色淡底（同组内用 matchedGeometryEffect 滑过去）+ 勾选图标替换动画 + 图标轻弹。
struct B180ChoiceRow<Accessory: View>: View {
    let symbol: String?
    let title: String
    var detail: String = ""
    let selected: Bool
    var multiSelect: Bool = false
    var highlightID: String? = nil
    var namespace: Namespace.ID? = nil
    let action: () -> Void
    @ViewBuilder var accessory: () -> Accessory

    @Environment(\.bojiTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            BojiHaptics.selection()
            withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.84)) { action() }
        } label: {
            HStack(spacing: 14) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 17, weight: .medium))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(selected ? theme.accent : BojiColor.textSecondary)
                        .bojiBounce(selected)
                        .frame(width: 26)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 17, weight: selected ? .semibold : .regular))
                        .foregroundStyle(BojiColor.textPrimary)
                    if !detail.isEmpty {
                        Text(detail)
                            .font(.system(size: 13))
                            .foregroundStyle(BojiColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                accessory()
                Image(systemName: checkSymbol)
                    .font(.system(size: 22, weight: .regular))
                    .foregroundStyle(selected ? theme.accent : BojiColor.textTertiary.opacity(0.55))
                    .contentTransition(.bojiReplace)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(theme.accent.opacity(0.08))
                        .padding(4)
                        .b180Matched(highlightID, in: namespace)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.bojiTapRow)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var checkSymbol: String {
        if multiSelect { return selected ? "checkmark.square.fill" : "square" }
        return selected ? "checkmark.circle.fill" : "circle"
    }
}

extension B180ChoiceRow where Accessory == EmptyView {
    init(symbol: String?, title: String, detail: String = "", selected: Bool, multiSelect: Bool = false,
         highlightID: String? = nil, namespace: Namespace.ID? = nil, action: @escaping () -> Void) {
        self.init(symbol: symbol, title: title, detail: detail, selected: selected, multiSelect: multiSelect,
                  highlightID: highlightID, namespace: namespace, action: action, accessory: { EmptyView() })
    }
}

/// 一周七天的小玻璃胶囊。选中：主题色淡底 + 主题色描边与文字，带轻微弹跳；不再用黑底白字。
struct B180WeekdayCapsules: View {
    let isOn: (Int) -> Bool
    let toggle: (Int) -> Void
    @Environment(\.bojiTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let labels: [(Int, String)] = [(1, "一"), (2, "二"), (3, "三"), (4, "四"), (5, "五"), (6, "六"), (7, "日")]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Self.labels, id: \.0) { day, text in
                let on = isOn(day)
                Button {
                    BojiHaptics.selection()
                    withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.62)) { toggle(day) }
                } label: {
                    Text(text)
                        .font(.system(size: 15, weight: on ? .semibold : .regular))
                        .foregroundStyle(on ? theme.accent : BojiColor.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background {
                            if on {
                                Capsule().fill(theme.accent.opacity(0.14))
                                    .overlay { Capsule().strokeBorder(theme.accent.opacity(0.55), lineWidth: 1.2) }
                            }
                        }
                        .b180Control(Capsule())
                        .scaleEffect(on ? 1 : 0.94)
                        .contentShape(Capsule())
                }
                .buttonStyle(.bojiTap)
                .accessibilityLabel("周\(text)")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

/// 可多选的小标签（重点部位等）。选中：主题色淡底 + 描边 + 小勾。
struct B180Chip: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    @Environment(\.bojiTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            BojiHaptics.selection()
            withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.7)) { action() }
        } label: {
            HStack(spacing: 4) {
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .transition(.scale.combined(with: .opacity))
                }
                Text(title)
                    .font(.system(size: 15, weight: selected ? .semibold : .regular))
            }
            .foregroundStyle(selected ? theme.accent : BojiColor.textPrimary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background {
                Capsule().fill(selected ? theme.accent.opacity(0.12) : Color(uiColor: .tertiarySystemFill))
            }
            .overlay {
                Capsule().strokeBorder(selected ? theme.accent.opacity(0.5) : Color.clear, lineWidth: 1)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.bojiTap)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// 练几休几的小节奏条：实心是训练日，浅色是休息日。
struct B180CycleBars: View {
    let train: Int
    let rest: Int
    let highlighted: Bool
    @Environment(\.bojiTheme) private var theme

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<(train + rest), id: \.self) { index in
                Capsule()
                    .fill(index < train ? (highlighted ? theme.accent : BojiColor.textSecondary.opacity(0.7)) : BojiColor.textTertiary.opacity(0.22))
                    .frame(width: 9, height: 6)
            }
        }
        .accessibilityHidden(true)
    }
}

/// 训练经验的三格刻度。
struct B180LevelBars: View {
    let level: Int
    let highlighted: Bool
    @Environment(\.bojiTheme) private var theme

    var body: some View {
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(0..<3, id: \.self) { bar in
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(bar <= level ? (highlighted ? theme.accent : BojiColor.textSecondary.opacity(0.7)) : BojiColor.textTertiary.opacity(0.22))
                    .frame(width: 5, height: CGFloat(8 + bar * 5))
            }
        }
        .frame(width: 24, height: 20, alignment: .bottom)
        .accessibilityHidden(true)
    }
}

/// 向导顶部：一根细进度线 + 步数 + 实时总结句。
struct B180WizardHeader: View {
    let step: Int
    let lastStep: Int
    let summary: String
    let onSkipToReview: (() -> Void)?
    /// 旧参数：逐步「盖章」的票据。v18 起不再显示（字号不一、被截断，信息和确认页重复）。
    var stamps: [String] = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // v18：分段细进度条（每一问一段）+ 左边「1 / 3」右边「跳到确认」，其它一概不放。
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 4) {
                ForEach(0...max(0, lastStep), id: \.self) { index in
                    Capsule()
                        .fill(index <= step ? BojiColor.textPrimary : Color.primary.opacity(0.10))
                        .frame(height: 3)
                }
            }
            .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.85), value: step)

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(step + 1) / \(lastStep + 1)")
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(BojiColor.textTertiary)
                    .contentTransition(.numericText())
                if !summary.isEmpty {
                    Text(summary)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(BojiColor.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if let onSkipToReview, step < lastStep {
                    Button("跳到确认") {
                        BojiHaptics.tick()
                        onSkipToReview()
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(BojiColor.textSecondary)
                    .buttonStyle(.bojiTap)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }
}


// MARK: - BUILD182 #8：开始训练面板 —— 「今日推荐」主卡 + 三个次级入口 + 训练包封面卡

/// BUILD183 #4：「今天推荐练什么」（B182TodayPick / B182TodayPickCard）已删除——开始训练面板不再替用户做推荐。


/// 训练包封面卡（竖版 3:4）：部位名用 New York Heavy 排满卡宽，下面是这个包练到的肌群线稿，最下一行 SF Mono 写动作数 · 时长。
/// 官方精选包左上角一枚小 B 标。每张卡长得不一样，但是同一套规则。
struct B182PackCover: View {
    let pack: ManualPlanTemplate
    let action: () -> Void
    @Environment(\.bojiTheme) private var theme

    private var movements: [ManualPlanMovement] { BojiPlanPackEngine.movements(from: pack) }
    private var minutes: Int {
        WorkoutDurationEstimate.minutes(movements: movements, defaultRest: UserDefaults.standard.object(forKey: "training.rest.seconds") as? Int ?? 60)
    }
    private var muscleSets: [String: Int] {
        var out: [String: Int] = [:]
        for mv in movements { out[mv.muscle, default: 0] += max(1, mv.effectiveSets.count) }
        return out
    }
    private var headline: String {
        let tag = (pack.draft.planIntent ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !tag.isEmpty, tag.count <= 4 { return tag }
        let ranked = B180HeatMuscle.ranked(muscleSets).prefix(2).map(\.muscle.rawValue)
        return ranked.isEmpty ? String(pack.draft.title.prefix(4)) : ranked.joined()
    }

    var body: some View {
        Button {
            BojiHaptics.tick()
            action()
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top) {
                    if BojiPlanPackEngine.isPreset(pack) {
                        BojiBrandMark(size: 16)
                    }
                    Spacer(minLength: 0)
                }
                .frame(height: 16)
                Text(headline)
                    .font(.system(size: 34, weight: .heavy))
                    .foregroundStyle(BojiColor.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Text(pack.draft.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(BojiColor.textSecondary)
                    .lineLimit(1)
                B180MuscleHeatMap(sets: muscleSets, tint: theme.accent, showsBack: true)
                    .frame(maxWidth: .infinity)
                    .frame(height: 96)
                    .padding(.vertical, 4)
                Spacer(minLength: 0)
                Text("\(movements.count) 个动作  约 \(minutes) 分钟")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(BojiColor.textTertiary)
                    .lineLimit(1)
            }
            .padding(14)
            .frame(width: 156, height: 208, alignment: .topLeading)
            .b180Card(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.bojiTap)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("训练包 \(pack.draft.title)，\(movements.count) 个动作，约 \(minutes) 分钟")
    }
}


// MARK: - BUILD182 #17：AI 计划向导 —— 每一步用一个能直接操作的图形来回答

/// 第 1 问：目标大卡。线稿人形上亮起「练成什么样」的部位；选中的卡放大并亮起，其它变暗。
struct B182GoalCard: View {
    let title: String
    let hint: String
    let muscles: [String: Int]
    let selected: Bool
    let dimmed: Bool
    let action: () -> Void
    @Environment(\.bojiTheme) private var theme

    var body: some View {
        Button {
            BojiHaptics.selection()
            action()
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                B180MuscleHeatMap(sets: muscles, tint: theme.accent, showsBack: false, animated: false)
                    .frame(maxWidth: .infinity)
                    .frame(height: 104)
                Text(title)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(BojiColor.textPrimary)
                Text(hint)
                    .font(.system(size: 13))
                    .foregroundStyle(BojiColor.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 196, alignment: .topLeading)
            .b180Card(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(selected ? theme.accent : Color.clear, lineWidth: 2)
            }
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(theme.accent)
                        .padding(10)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .scaleEffect(selected ? 1.04 : 1)
            .opacity(dimmed ? 0.55 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.bojiTap)
        .animation(.spring(response: 0.36, dampingFraction: 0.75), value: selected)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// 每个目标「练成什么样」亮起的部位（只是示意）。
    static func muscles(for goal: String) -> [String: Int] {
        switch goal {
        case "增肌塑形": return ["胸": 4, "背": 4, "肩": 3, "手臂": 3, "大腿": 3]
        case "减脂瘦身": return ["胸": 2, "背": 2, "肩": 2, "手臂": 2, "核心": 2, "大腿": 2, "臀": 2, "小腿": 2]
        case "紧致线条": return ["核心": 4, "臀": 3, "大腿": 3, "手臂": 2]
        case "提升力量": return ["背": 4, "大腿": 4, "臀": 3, "胸": 3]
        default: return ["核心": 2, "大腿": 2]
        }
    }
}

/// 第 2 问：七个圆形的周条。点一下 = 健身房（实心），再点 = 在家（半填充），再点 = 休息。
struct B182WeekStrip: View {
    /// 0 = 休息，1 = 健身房，2 = 在家
    let state: (Int) -> Int
    let onTap: (Int) -> Void
    @Environment(\.bojiTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let labels: [(Int, String)] = [(1, "一"), (2, "二"), (3, "三"), (4, "四"), (5, "五"), (6, "六"), (7, "日")]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Self.labels, id: \.0) { day, text in
                let s = state(day)
                Button {
                    BojiHaptics.selection()
                    withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.62)) { onTap(day) }
                } label: {
                    VStack(spacing: 6) {
                        ZStack {
                            Circle().strokeBorder(s == 0 ? BojiColor.textTertiary.opacity(0.35) : theme.accent, lineWidth: 1.5)
                            if s == 1 {
                                Circle().fill(theme.accent).padding(3)
                            } else if s == 2 {
                                // 在家：下半圆填色。
                                Circle().fill(theme.accent.opacity(0.85)).padding(3)
                                    .mask(VStack(spacing: 0) { Color.clear; Color.black })
                            }
                            Image(systemName: s == 1 ? "dumbbell.fill" : s == 2 ? "house.fill" : "moon.zzz")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(s == 1 ? theme.onAccent : s == 2 ? BojiColor.textPrimary : BojiColor.textTertiary)
                        }
                        .frame(width: 40, height: 40)
                        .scaleEffect(s == 0 ? 0.92 : 1)
                        Text(text)
                            .font(.system(size: 13, weight: s == 0 ? .regular : .semibold))
                            .foregroundStyle(s == 0 ? BojiColor.textTertiary : BojiColor.textPrimary)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("周\(text)")
                .accessibilityValue(s == 1 ? "健身房" : s == 2 ? "在家" : "休息")
            }
        }
    }
}

/// 第 3 问：「在家」时下面展开器械贴纸，点亮 = 我有。和「我的 › 体格资料」里的器械是同一份数据（顿号分隔）。
struct B182EquipmentStickers: View {
    @Binding var equipment: String?
    @Environment(\.bojiTheme) private var theme

    static let cutouts: [String: String] = ["哑铃": "BojiCutDumbbell", "壶铃": "BojiCutKettlebell"]

    static let choices: [(String, String)] = [
        ("徒手", "figure.strengthtraining.functional"), ("哑铃", "dumbbell.fill"), ("弹力带", "lasso"),
        ("壶铃", "scalemass.fill"), ("引体向上杆", "figure.climbing"), ("瑜伽垫", "rectangle.roundedbottom"),
        ("小杠铃", "figure.strengthtraining.traditional"), ("卧推凳", "bed.double.fill"), ("有氧器械", "figure.run.treadmill")
    ]

    var body: some View {
        let selected = Set((equipment ?? "").split(separator: "、").map(String.init))
        VStack(alignment: .leading, spacing: 10) {
            Text("家里有什么（点亮 = 我有）")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(BojiColor.textSecondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 10)], spacing: 10) {
                ForEach(Self.choices, id: \.0) { item in
                    let on = selected.contains(item.0)
                    Button {
                        BojiHaptics.selection()
                        var next = selected
                        if on { next.remove(item.0) } else { next.insert(item.0) }
                        if next.isEmpty { next = ["徒手"] }
                        equipment = Self.choices.map(\.0).filter { next.contains($0) }.joined(separator: "、")
                    } label: {
                        VStack(spacing: 6) {
                            Group {
                                // 哑铃、壶铃用 App 里现成的抠图贴纸素材；其它器械用单色符号。
                                if let asset = Self.cutouts[item.0] {
                                    Image(asset)
                                        .resizable()
                                        .scaledToFit()
                                        .saturation(on ? 1 : 0)
                                        .opacity(on ? 1 : 0.45)
                                } else {
                                    Image(systemName: item.1)
                                        .font(.system(size: 22, weight: .medium))
                                        .foregroundStyle(on ? theme.accent : BojiColor.textTertiary)
                                }
                            }
                            .frame(height: 30)
                            Text(item.0)
                                .font(.system(size: 13, weight: on ? .semibold : .regular))
                                .foregroundStyle(on ? BojiColor.textPrimary : BojiColor.textSecondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity, minHeight: 78)
                        .background(on ? theme.accent.opacity(0.10) : Color.primary.opacity(0.03),
                                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(on ? theme.accent.opacity(0.6) : BojiColor.outline.opacity(0.4),
                                              style: StrokeStyle(lineWidth: 1, dash: on ? [] : [4, 3]))
                        }
                        .rotationEffect(.degrees(on ? 0 : -1.5))
                    }
                    .buttonStyle(.bojiTap)
                    .accessibilityLabel(item.0)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
    }
}

/// 第 5 问：可以点的人形肌群图（正面 / 背面），点哪亮哪，多选；不选就是全身均衡。
struct B182FocusBodyPicker: View {
    /// 选中的部位（向导里的部位名：胸 / 背 / 肩 / 臀腿 / 手臂 / 核心）。
    let selected: Set<String>
    let onToggle: (String) -> Void
    @Environment(\.bojiTheme) private var theme

    private static func option(for muscle: B180HeatMuscle) -> String {
        switch muscle {
        case .chest: return "胸"
        case .back: return "背"
        case .shoulders: return "肩"
        case .arms: return "手臂"
        case .core: return "核心"
        case .glutes, .thighs, .calves: return "臀腿"
        }
    }

    var body: some View {
        HStack(spacing: 18) {
            figure(.front, title: "正面")
            figure(.back, title: "背面")
        }
        .frame(height: 280)
    }

    private func figure(_ side: B180AnatomySide, title: String) -> some View {
        VStack(spacing: 6) {
            ZStack {
                B180AnatomyShape(elements: B180AnatomyGeometry.silhouette)
                    .fill(BojiColor.textTertiary.opacity(0.12))
                ForEach(B180AnatomyGeometry.visibleMuscles(on: side), id: \.self) { muscle in
                    let name = Self.option(for: muscle)
                    let on = selected.contains(name)
                    let shape = B180AnatomyShape(elements: B180AnatomyGeometry.elements(for: muscle, side: side))
                    shape
                        .fill(on ? theme.accent : BojiColor.textTertiary.opacity(0.28))
                        .contentShape(shape)
                        .onTapGesture {
                            BojiHaptics.selection()
                            onToggle(name)
                        }
                        .accessibilityElement()
                        .accessibilityLabel(name)
                        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                        .accessibilityAction { onToggle(name) }
                }
            }
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: selected)
            Text(title)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(BojiColor.textTertiary)
        }
        .frame(maxWidth: .infinity)
    }
}

/// 第 6 问：横向日期条（往后 21 天），今天 / 明天 / 下周一是快捷胶囊。
struct B182DateStrip: View {
    @Binding var date: Date
    let earliest: Date
    @Environment(\.bojiTheme) private var theme

    private var days: [Date] {
        let start = ClubDates.calendar.startOfDay(for: earliest)
        return (0..<21).compactMap { ClubDates.calendar.date(byAdding: .day, value: $0, to: start) }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(days, id: \.self) { day in
                        let on = ClubDates.key(day) == ClubDates.key(date)
                        Button {
                            BojiHaptics.selection()
                            date = day
                        } label: {
                            VStack(spacing: 4) {
                                Text(ClubDates.label(day, format: "EEE").replacingOccurrences(of: "周", with: ""))
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(on ? theme.onAccent.opacity(0.8) : BojiColor.textTertiary)
                                Text("\(ClubDates.calendar.component(.day, from: day))")
                                    .font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(on ? theme.onAccent : BojiColor.textPrimary)
                                Text(ClubDates.label(day, format: "M月"))
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(on ? theme.onAccent.opacity(0.7) : BojiColor.textTertiary)
                            }
                            .frame(width: 52, height: 78)
                            .background(on ? theme.accent : Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                        .buttonStyle(.bojiTap)
                        .id(ClubDates.key(day))
                    }
                }
                .padding(.horizontal, 2)
            }
            .onAppear { proxy.scrollTo(ClubDates.key(date), anchor: .center) }
            .bojiOnChange(of: ClubDates.key(date)) { _, key in
                withAnimation(.smooth(duration: 0.3)) { proxy.scrollTo(key, anchor: .center) }
            }
        }
    }
}

/// 最后一步的「计划封面」：像训练包封面卡那样排版，下面是 4 周 × 7 天的迷你格子（每格一个色块表示练 / 在家练 / 休息）。
/// 生成中也用同一张格子：从第一周开始一格一格填色。
struct B182PlanGridPreview: View {
    /// 每天的类型：0 休息，1 健身房，2 在家；长度 = 天数（最多 28）。
    let pattern: [Int]
    /// 生成中：只亮前 `filled` 格（nil = 全亮）。
    var filled: Int? = nil
    /// v18：第一格对应的日期。给了就在格子上方标出星期几（原来从周三开始排却不标，和「周一 / 三 / 五」对不上）。
    var startDate: Date? = nil
    @Environment(\.bojiTheme) private var theme

    private func weekdayLabel(_ offset: Int) -> String {
        guard let startDate,
              let day = ClubDates.calendar.date(byAdding: .day, value: offset, to: startDate) else { return "" }
        return ClubDates.label(day, format: "EEE").replacingOccurrences(of: "周", with: "")
    }

    var body: some View {
        let weeks = max(1, Int(ceil(Double(pattern.count) / 7)))
        VStack(spacing: 6) {
            if startDate != nil {
                HStack(spacing: 6) {
                    Color.clear.frame(width: 34, height: 1)
                    ForEach(0..<7, id: \.self) { d in
                        Text(weekdayLabel(d))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(BojiColor.textTertiary)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            ForEach(0..<weeks, id: \.self) { w in
                HStack(spacing: 6) {
                    Text("第\(w + 1)周")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(BojiColor.textTertiary)
                        .frame(width: 34, alignment: .leading)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    ForEach(0..<7, id: \.self) { d in
                        let index = w * 7 + d
                        let kind = index < pattern.count ? pattern[index] : -1
                        let lit = filled.map { index < $0 } ?? true
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(color(kind, lit: lit))
                            .frame(height: 22)
                            .overlay {
                                if kind == 2, lit {
                                    Image(systemName: "house.fill").font(.system(size: 8)).foregroundStyle(.white.opacity(0.9))
                                }
                            }
                    }
                }
            }
        }
        .animation(.easeOut(duration: 0.25), value: filled)
        .accessibilityHidden(true)
    }

    private func color(_ kind: Int, lit: Bool) -> Color {
        guard kind >= 0 else { return .clear }
        guard lit else { return Color.primary.opacity(0.05) }
        switch kind {
        case 1: return theme.accent
        case 2: return theme.accent.opacity(0.55)
        default: return Color.primary.opacity(0.08)
        }
    }
}


/// BUILD182：英文大写眉题日期（SF Mono 小字用），如 `TUE · NOV 24`、`TUESDAY · NOV 24`。
enum B182Eyebrow {
    // BUILD185 #4：不再用英文大写眉题（TUE · NOV 24），统一成「11月24日 周二」。
    private static let shortFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日 EEE"
        return f
    }()
    private static let longFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日 EEEE"
        return f
    }()

    static func date(_ date: Date, long: Bool = false) -> String {
        let f = long ? longFormatter : shortFormatter
        f.timeZone = ClubDates.calendar.timeZone
        return f.string(from: date)
    }
}


/// 第 2 问「练 X 休 Y」：一圈循环环形图，练的天是主题色实心段，休的天是浅灰段，中间写「练 X 休 Y」。
struct B182CycleRing: View {
    let train: Int
    let rest: Int
    @Environment(\.bojiTheme) private var theme

    var body: some View {
        let total = max(1, train + rest)
        let gap = 0.012
        ZStack {
            ForEach(0..<total, id: \.self) { i in
                let from = Double(i) / Double(total) + gap
                let to = Double(i + 1) / Double(total) - gap
                Circle()
                    .trim(from: from, to: max(from + 0.001, to))
                    .stroke(i < train ? theme.accent : Color.primary.opacity(0.10),
                            style: StrokeStyle(lineWidth: 14, lineCap: .butt))
                    .rotationEffect(.degrees(-90))
            }
            VStack(spacing: 0) {
                Text("练 \(train)")
                    .font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
                Text("休 \(rest)")
                    .font(.system(size: 15, weight: .medium).monospacedDigit())
                    .foregroundStyle(BojiColor.textSecondary)
            }
            .contentTransition(.numericText())
        }
        .frame(width: 120, height: 120)
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: train)
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: rest)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("练 \(train) 天，休 \(rest) 天，循环")
    }
}

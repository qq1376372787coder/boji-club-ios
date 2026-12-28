import SwiftUI
import UIKit

// 全局设计 Token。页面禁止零散定义近似值；首轮参数来自 2026-10-16 实施任务书，
// 后续以原生截图校正时只改这里。

// MARK: - 颜色

extension Color {
    /// 全局页面背景。浅色固定 #F5F5F6（R 245 / G 245 / B 246），深色保留改版前的
    /// `systemGroupedBackground` 解析值，深色外观逐像素不变。
    ///
    /// 这里必须写分量化。等价写法里有两个会踩坑的：
    /// - `Color(white: 0.96)`：0.96 × 255 = 244.8，取整正好是 245/245/245，也就是 `#F5F5F5`，
    ///   蓝通道永远差 1，看起来就是「改了没生效」；
    /// - `0xF5F5F5` 这类整型色值：同理，写死了就再也补不上那 1。
    ///
    /// 全项目页面底色只允许引用本属性（或其别名 `BojiColor.pageBackground`），
    /// 窗口底色另在 `BojiClubApp` 的 `ZStack` 首层铺同一个值。
    static let appBackground = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor.systemGroupedBackground.resolvedColor(with: traits)
            : UIColor(red: 245 / 255, green: 245 / 255, blue: 246 / 255, alpha: 1)
    })
}

enum BojiColor {
    /// 语义色随系统深浅外观动态解析；禁止在页面里再硬编码近似色。
    private static func adaptive(_ light: UIColor, _ dark: UIColor) -> Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : light
        })
    }
    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> UIColor {
        UIColor(red: r / 255, green: g / 255, blue: b / 255, alpha: 1)
    }

    /// 使用 Apple 原生系统分组背景灰与卡片层次（与 iOS 设置页 100% 一致，自动适配深浅色模式）
    /// 页面级灰色背景统一走 `Color.appBackground`：浅色 #F5F5F6，深色与改版前完全一致。
    static let pageBackground = Color.appBackground
    /// BUILD221：苹果原生全宽铺开式画布底色（浅色纯白 #FFFFFF / 深色 OLED 纯黑 #000000）。
    static let editorialCanvas = Color(uiColor: .systemBackground)
    static let editorialHairline = adaptive(UIColor.black.withAlphaComponent(0.075), UIColor.white.withAlphaComponent(0.13))
    static let cardSurface = Color(uiColor: .secondarySystemGroupedBackground)
    static let inputSurface = Color(uiColor: .tertiarySystemGroupedBackground)
    static let subtleSurface = Color(uiColor: .tertiarySystemGroupedBackground)
    static let zeroValueInk = adaptive(rgb(194, 197, 204), rgb(82, 86, 94))
    static let actionBlue = Color(uiColor: .systemBlue)
    static let actionRed = Color(uiColor: .systemRed)
    /// 中性极简高亮表面（日历、周历、选中浅底）。与首页黑白灰液态玻璃统一。
    static let brandMist = adaptive(rgb(238, 240, 244), rgb(34, 37, 42))
    static let calendarSurface = subtleSurface
    /// 高对比前景色：浅色近黑，暗色近白。
    static let mistAccent = textPrimary
    static let brandContent = adaptive(rgb(25, 26, 30), rgb(245, 246, 248))
    static let mistSurface = brandMist
    static let textPrimary = adaptive(rgb(25, 26, 30), rgb(245, 246, 248))
    static let textSecondary = adaptive(rgb(108, 110, 118), rgb(169, 173, 181))
    static let textTertiary = adaptive(rgb(142, 145, 154), rgb(133, 138, 147))
    static let divider = adaptive(UIColor.black.withAlphaComponent(0.045), UIColor.white.withAlphaComponent(0.10))
    static let outline = adaptive(UIColor.black.withAlphaComponent(0.055), UIColor.white.withAlphaComponent(0.14))
    static let coverSand = adaptive(rgb(201, 184, 164), rgb(107, 95, 82))
    /// 品牌 Logo 钢雾蓝计时强调色（取色自 AppIcon 原色相 215°：浅色 #4B6D9B 对比度 5.3:1，深色 #8FAED6 对比度 8.9:1）。
    static let timerAccent = adaptive(rgb(75, 109, 155), rgb(143, 174, 214))
    /// 品牌 Logo 浅冰雾蓝（原图像素 #879CBA / #B8CCE6），用于计时进度底光与呼吸光晕。
    static let timerAccentSoft = adaptive(rgb(135, 156, 186), rgb(184, 204, 230))
    /// 暖琥珀提示色（专用于异常警告、连续打卡徽章与审核等待，与蓝色计时体系解耦）。
    static let warningAmber = adaptive(rgb(184, 122, 16), rgb(242, 184, 75))
    static let brandAccent = ClubBrand.accent
    static let accentBrand = ClubBrand.accent
    static let aiViolet = adaptive(rgb(138, 121, 200), rgb(185, 167, 240))
    static let aiGold = adaptive(rgb(222, 193, 138), rgb(232, 211, 166))
    /// 沉浸式渐变用的饱和色组：靛蓝 → 紫 → 品红 → 琥珀。
    /// 与上面的 aiViolet / aiGold 不同，这里是**高饱和**版本，专门用于渐变背景，
    /// 保证白字压在上面仍能达标（下面每个都标注了对白实测对比度）。
    /// 浅色下对白：aiIndigo 7.25:1 · aiVioletDeep 5.31:1 · aiMagenta 4.87:1 · aiEmber 4.91:1
    static let aiIndigo = adaptive(rgb(61, 71, 196), rgb(47, 55, 160))
    static let aiVioletDeep = adaptive(rgb(123, 79, 216), rgb(95, 59, 171))
    static let aiMagenta = adaptive(rgb(194, 55, 155), rgb(155, 42, 121))
    static let aiEmber = adaptive(rgb(194, 73, 42), rgb(156, 55, 31))
    static let emeraldAccent = adaptive(rgb(16, 163, 108), rgb(52, 211, 153))
    static let emerald = emeraldAccent
    /// v13 #10：智能组间休息实时心率跳动红心语义色。
    static let heartPulse = adaptive(rgb(235, 68, 84), rgb(255, 92, 108))
    /// v11 #21：PR 个人纪录庆祝金徽与星芒色阶。
    static let prGoldLight = adaptive(rgb(245, 194, 61), rgb(250, 208, 92))
    static let prGoldDeep = adaptive(rgb(214, 140, 28), rgb(224, 156, 46))
    static let prGoldSoft = adaptive(rgb(252, 224, 128), rgb(252, 228, 148))
    static let prOnAccent = Color.white
    static let inkPrimary = textPrimary
    static let invertedInk = adaptive(.white, rgb(14, 15, 18))
    static let borderHairline = outline
    /// 设置列表行分隔线：浅色 #C6C6C8，深色沿用原有的 10% 白，深色外观不变。
    static let listDivider = adaptive(
        UIColor(red: 198 / 255, green: 198 / 255, blue: 200 / 255, alpha: 1),
        UIColor.white.withAlphaComponent(0.10))
    static let chipSurface = subtleSurface
    /// 营养素三色：全 App 唯一来源（饮食卡、餐食行、详情图表、日报都引用这里，不再各写一套）。
    /// 蛋白 = 砖红、碳水 = 麦金、脂肪 = 雾蓝；与状态色（成功绿 / 警示橙）刻意错开。
    static let macroProtein = adaptive(rgb(224, 96, 72), rgb(246, 124, 104))
    static let macroCarbs = adaptive(rgb(214, 152, 40), rgb(246, 190, 80))
    static let macroFat = adaptive(rgb(84, 120, 210), rgb(128, 156, 246))
    /// 饮水语义色：浅色清透海蓝、暗色明朗冰蓝，替代原生刺眼 `.blue`。
    static let water = adaptive(rgb(30, 144, 224), rgb(90, 194, 248))
    /// 薄肌俱乐部 AppIcon / Logo 官方四阶冷灰蓝品牌色（与 BojiLogoAssembly 100% 同步）。
    static let logoCap = adaptive(rgb(66, 72, 82), rgb(219, 227, 240))
    static let logoRibbon = adaptive(rgb(121, 148, 184), rgb(115, 156, 204))
    static let logoBowl = adaptive(rgb(180, 198, 224), rgb(148, 179, 219))
    static let logoStem = adaptive(rgb(212, 216, 223), rgb(117, 128, 145))

    // 训练质量评价色：必须配文字，不单独表意。
    static let qualityGood = adaptive(rgb(198, 232, 206), rgb(45, 74, 52))
    static let qualityFair = adaptive(rgb(250, 232, 186), rgb(82, 66, 32))
    static let qualityPoor = adaptive(rgb(246, 206, 206), rgb(82, 45, 45))
}

// MARK: - 尺寸（全部 pt）

/// 设置 / 列表式卡片页的唯一规格来源。所有数值只在这里定义，页面里不再硬编码。
enum ListMetrics {
    /// 行高。带副标题的行可以到 `rowHeightWithSubtitle`，但不能更高。
    static let rowHeight: CGFloat = 52
    static let rowHeightWithSubtitle: CGFloat = 64
    /// 行内左右留白。原生 List 里通过 `.listRowInsets` 给，自绘卡片里由 `AppListCard` 给。
    static let horizontalPadding: CGFloat = 22
    /// SF Symbol 字号与固定图标列宽（图标列固定，标题才能对齐）。
    static let iconSize: CGFloat = 18
    static let iconColumnWidth: CGFloat = 24
    /// 图标列与标题之间的间距。
    static let iconTitleSpacing: CGFloat = 16
    static let titleFontSize: CGFloat = 15.5
    static let subtitleFontSize: CGFloat = 13
    static let chevronSize: CGFloat = 14
    /// 行内右侧状态文字（「需处理」「未安装」这类）。
    static let trailingFontSize: CGFloat = 15
    /// 分隔线从行首缩进到文字起点，按卡片左边缘起算。
    static let dividerLeadingInset: CGFloat = 64
    /// 分隔线右侧离卡片边缘的距离。裸线没有字形内缩，按 17 直接画。
    static let dividerTrailingInset: CGFloat = 17
    /// 箭头离卡片右边缘的距离。箭头是字形，自身约有 2pt 侧边距，
    /// 所以布局给 18，实测落在 20。
    static let chevronTrailingInset: CGFloat = 18
    /// 原生 `List` 行的尾部留白。系统同时用它决定箭头位置与分隔线右端，
    /// 只有一个旋钮，取 18 让两者分别落在 20 / 17 附近。
    static let rowTrailingInset: CGFloat = 18
    /// 发丝线：1px，不随屏幕缩放变粗。
    static let hairline: CGFloat = 1 / UIScreen.main.scale
    /// 卡片圆角。以「我的」页原生 insetGrouped 分组卡片为准（iOS 26 实测约 27），
    /// 所有自绘卡片统一引用它，子页面不再各写 12 / 20 / 22 / 24。
    /// 样式沿用 `.continuous`，与「我的」页系统卡片一致。
    static let cardCornerRadius: CGFloat = 27
    static let cardHorizontalMargin: CGFloat = 21
    /// 卡片之间的间距。
    static let cardSpacing: CGFloat = 32
    /// 卡片内边距。沿用改版前的 16，不随行高变化。
    static let cardPadding: CGFloat = 16
    /// 自绘设置页（`ScrollView` + `AppListCard`）的首尾纵向留白。
    /// 这一档以前散落在各页面里手写 12 / 14 / 16，看起来就是「有的页面顶得更靠上」。
    static let pageVerticalInset: CGFloat = 16
    /// 卡片上方分区小标题的左留白。
    /// 标题文字要和卡片里的文字左对齐，而 `ClubAISectionHeader` 自带 4pt 内缩，
    /// 所以这里给 22 - 4；再加上页面统一的 21 外边距，文字起点正好落在 43。
    static let sectionHeaderInset: CGFloat = horizontalPadding - 4
    /// 大卡片（`BojiGlassCard`）的圆角。与 `cardCornerRadius` 同一值，
    /// 保留别名是为了不让 20 处 `radius: ListMetrics.glassCardRadius` 调用点全部改写。
    static let glassCardRadius: CGFloat = cardCornerRadius
}

enum BojiSpace {
    static let pageInset: CGFloat = 16
    static let sectionSpacing: CGFloat = 18
    static let cardInset: CGFloat = 16
    static let workoutCardInset: CGFloat = 14
    static let tight: CGFloat = 6
    static let tightRow: CGFloat = 8
    static let general: CGFloat = 12
    static let showcase: CGFloat = 24
}

enum BojiRadius {
    /// 卡片级圆角，统一到 `ListMetrics.cardCornerRadius`（「我的」页原生卡片实测值）。
    static let card: CGFloat = ListMetrics.cardCornerRadius
    static let cover: CGFloat = 32
    static let image: CGFloat = 22
    /// 内嵌容器统一圆角：吞并此前散落的 12/14/15/18/20。
    static let inner: CGFloat = 16
    static let input = inner
    static let capsule: CGFloat = 999
}

enum BojiSize {
    static let primaryButtonHeight: CGFloat = 52
    static let imageButtonHeight: CGFloat = 54
    static let circleControlVisual: CGFloat = 42
    static let minimumTap: CGFloat = 44
    static let contentWidth: CGFloat = 680
}

// MARK: - 字体

/// v18 字体体系：页面里只用这 6 档。数字一律 SF Rounded + 等宽数字，衬线体只留给分享海报。
/// 34 页面主数据 · 22 卡片主数据 · 17 正文 / 行内数字 · 15 次要 · 13 说明 · 11 单位与标签。
enum BojiType {
    /// 数字专用：SF Rounded + 等宽数字（切换时不跳宽度）。
    static func metric(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .rounded).monospacedDigit()
    }
    static let hero = metric(34, .bold)
    static let card = metric(22)
    static let inline = metric(17)
    static let small = metric(15)

    static let title = Font.system(size: 22, weight: .bold)
    static let headline = Font.system(size: 17, weight: .semibold)
    static let body = Font.system(size: 17)
    static let secondary = Font.system(size: 15)
    static let caption = Font.system(size: 13)
    static let unit = Font.system(size: 13, weight: .medium)
    static let label = Font.system(size: 11, weight: .medium)
}


/// 字号角色。默认值即 .large（标准）动态字号下的点数，经 @ScaledMetric 随动态字号缩放。
enum BojiFontRole {
    case pageTitle      // 30 / SemiBold
    case cardTitle      // 20 / SemiBold
    case exerciseName   // 18 / SemiBold
    case body           // 16 / Regular
    case secondary      // 14 / Regular
    case label          // 13 / Medium
    case bodyMetric     // 40 / SemiBold
    case timer          // 28 / SemiBold
    case setNumber      // 17 / Medium

    var size: CGFloat {
        switch self {
        case .pageTitle: 30
        case .cardTitle: 20
        case .exerciseName: 18
        case .body: 16
        case .secondary: 14
        case .label: 13
        case .bodyMetric: 40
        case .timer: 28
        case .setNumber: 17
        }
    }

    var weight: Font.Weight {
        switch self {
        case .pageTitle, .cardTitle, .exerciseName, .bodyMetric, .timer: .semibold
        case .label, .setNumber: .medium
        case .body, .secondary: .regular
        }
    }

    /// 计数与时间场景置真，重量、次数、日期等宽数字。
    var prefersMonospacedDigits: Bool {
        switch self {
        case .bodyMetric, .timer, .setNumber: true
        default: false
        }
    }

    var textStyle: Font.TextStyle {
        switch self {
        case .pageTitle, .bodyMetric: .largeTitle
        case .cardTitle: .title3
        case .exerciseName: .headline
        case .body, .setNumber: .body
        case .secondary: .subheadline
        case .label: .footnote
        case .timer: .title
        }
    }
}

private struct BojiFontModifier: ViewModifier {
    let role: BojiFontRole
    var monospacedDigits: Bool?
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1
    func body(content: Content) -> some View {
        let usesRounded = (role == .bodyMetric || role == .timer || role == .setNumber)
        let font: Font = {
            if role == .bodyMetric || role == .timer {
                return Font.system(size: role.size * scale, weight: role.weight, design: .rounded)
            } else if usesRounded {
                return Font.system(role.textStyle, design: .rounded, weight: role.weight)
            } else {
                return Font.system(role.textStyle, weight: role.weight)
            }
        }()
        content.font((monospacedDigits ?? role.prefersMonospacedDigits) ? font.monospacedDigit() : font)
    }
}

extension View {
    func bojiFont(_ role: BojiFontRole, monospacedDigits: Bool? = nil) -> some View {
        modifier(BojiFontModifier(role: role, monospacedDigits: monospacedDigits))
    }
}

// MARK: - 三种可复用表面

/// Content surfaces remain opaque and readable beneath native floating controls.
struct BojiCardSurface: ViewModifier {
    var padding: CGFloat = BojiSpace.cardInset
    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .clubGlassEffect(in: RoundedRectangle(cornerRadius: BojiRadius.card, style: .continuous))
    }
}

/// 浮起控件：近白底、0.5–1pt 细边缘、黑色 6% / 模糊 10 / y=3、顶部白色高光。
struct BojiRaisedSurface: ViewModifier {
    var cornerRadius: CGFloat = BojiRadius.input
    func body(content: Content) -> some View {
        content
            .background(
                LinearGradient(colors: [BojiColor.cardSurface, BojiColor.cardSurface.opacity(0.92)], startPoint: .top, endPoint: .bottom),
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(BojiColor.outline, lineWidth: 0.5)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .top) {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(BojiColor.cardSurface.opacity(0.65))
                    .frame(height: 1)
                    .allowsHitTesting(false)
            }
            .shadow(color: .black.opacity(0.06), radius: 10, x: 0, y: 3)
    }
}

/// 内嵌输入区：#F0F0F5 底色、14–16pt 圆角，靠底色表达内嵌，不加重模糊。
struct BojiInsetSurface: ViewModifier {
    var cornerRadius: CGFloat = BojiRadius.input
    var background: Color = BojiColor.inputSurface
    func body(content: Content) -> some View {
        content
            .background(background, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

extension View {
    func bojiCard(padding: CGFloat = BojiSpace.cardInset) -> some View {
        modifier(BojiCardSurface(padding: padding))
    }
    func bojiRaised(cornerRadius: CGFloat = BojiRadius.input) -> some View {
        modifier(BojiRaisedSurface(cornerRadius: cornerRadius))
    }
    func bojiInset(cornerRadius: CGFloat = BojiRadius.input, background: Color = BojiColor.inputSurface) -> some View {
        modifier(BojiInsetSurface(cornerRadius: cornerRadius, background: background))
    }
}

// MARK: - 按钮体系

enum BojiButtonKind {
    /// 主要提交：黑底白字胶囊（保存、采用计划、购买）。一个操作区域最多一个。
    case primary
    /// 展示卡主要按钮：白底黑字胶囊，最小 54pt（图片卡上的训练、饮食入口）。
    case displayPrimary
    /// 次按钮：浅底黑字，轻边缘。
    case secondary
    /// 危险操作：浅红底红字（确认框、菜单内用红字）。
    case destructive
}

/// Native content controls. Floating controls use clubNativeGlassButton instead.
struct BojiButtonStyle: PrimitiveButtonStyle {
    let kind: BojiButtonKind
    var accent: Color? = nil

    @ViewBuilder func makeBody(configuration: Configuration) -> some View {
        switch kind {
        case .primary:
            Button(role: configuration.role, action: configuration.trigger) {
                configuration.label
            }
            .buttonStyle(ClubActionButtonStyle(kind: .primary, size: .large, accent: accent))
        case .displayPrimary:
            Button(role: configuration.role, action: {
                BojiHaptics.light()
                configuration.trigger()
            }) {
                configuration.label
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .foregroundStyle(BojiColor.textPrimary)
                    .bojiControlGlass(in: Capsule(), interactive: true)
            }
            .buttonStyle(.plain)
        case .secondary:
            Button(role: configuration.role, action: configuration.trigger) {
                configuration.label
            }
            .buttonStyle(ClubActionButtonStyle(kind: .secondary))
        case .destructive:
            Button(role: configuration.role ?? .destructive, action: configuration.trigger) {
                configuration.label
            }
            .buttonStyle(ClubActionButtonStyle(kind: .destructive))
        }
    }
}

/// Native compact content action. Keep a 44pt hit target without adding glass to every row.
struct BojiCircleButtonStyle: PrimitiveButtonStyle {
    var visualDiameter: CGFloat = BojiSize.circleControlVisual
    func makeBody(configuration: Configuration) -> some View {
        Button(role: configuration.role, action: {
            // 圆形紧凑控件（步进、翻页）：之前完全没有触感。
            BojiHaptics.tick()
            configuration.trigger()
        }) {
            configuration.label
                .font(.body.weight(.medium))
                .frame(minWidth: BojiSize.minimumTap, minHeight: BojiSize.minimumTap)
                .contentShape(Circle())
        }
        .buttonStyle(.borderless)
        .bojiCircleBorder()
        .tint(ClubBrand.accent)
    }
}

// MARK: - 动效

enum BojiMotion {
    static let pressDuration: Double = 0.15
    static let stateChange: Double = 0.20
    /// 卡片展开弹簧：response≈0.30、dampingFraction≈0.88。
    static func cardExpand(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.88)
    }
    static func stateChangeAnimation(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .easeInOut(duration: stateChange)
    }
    /// 交互式拖拽、手势跟随弹簧（图表游标、滑块）
    static func interactiveSpring(reduceMotion: Bool = false) -> Animation? {
        reduceMotion ? nil : .interactiveSpring(response: 0.28, dampingFraction: 0.86, blendDuration: 0.1)
    }
    /// 活泼反弹（数字跳动、点赞、完成勋章）
    static func bouncySpring(reduceMotion: Bool = false) -> Animation? {
        reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.75)
    }
    /// 平滑过渡弹簧（分段选择、卡片切换）
    static func smoothSpring(reduceMotion: Bool = false) -> Animation? {
        reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.88)
    }
}

/// 克制的高级钛银/单色实验室标题（去除彩虹渐变与常驻动画，与全 App 黑白灰液态玻璃统一）。
struct BojiShiftingTitle: View {
    let text: String

    var body: some View {
        Text(text)
            .foregroundStyle(BojiColor.textPrimary)
    }
}

// MARK: - 分级触感引擎 (L1~L4 物理触觉)

enum BojiHaptics {
    private static let softGen: UIImpactFeedbackGenerator = {
        let g = UIImpactFeedbackGenerator(style: .soft); g.prepare(); return g
    }()
    private static let lightGen: UIImpactFeedbackGenerator = {
        let g = UIImpactFeedbackGenerator(style: .light); g.prepare(); return g
    }()
    private static let mediumGen: UIImpactFeedbackGenerator = {
        let g = UIImpactFeedbackGenerator(style: .medium); g.prepare(); return g
    }()
    private static let rigidGen: UIImpactFeedbackGenerator = {
        let g = UIImpactFeedbackGenerator(style: .rigid); g.prepare(); return g
    }()
    private static let heavyGen: UIImpactFeedbackGenerator = {
        let g = UIImpactFeedbackGenerator(style: .heavy); g.prepare(); return g
    }()
    private static let selectionGen: UISelectionFeedbackGenerator = {
        let g = UISelectionFeedbackGenerator(); g.prepare(); return g
    }()
    private static let notificationGen: UINotificationFeedbackGenerator = {
        let g = UINotificationFeedbackGenerator(); g.prepare(); return g
    }()

    // MARK: BUILD180 触感强度与去重
    /// 用户在「通知」设置里选的触感强度：0 关 / 1 标准 / 2 强。默认标准。
    static let strengthKey = "boji.haptics.strength"
    static var strength: Int {
        let d = UserDefaults.standard
        return d.object(forKey: strengthKey) == nil ? 1 : d.integer(forKey: strengthKey)
    }
    private static var multiplier: CGFloat { strength >= 2 ? 1.25 : 1.0 }
    /// 最近一次真正震动的时间：按钮样式按下时震一次、动作里又调一次 tick() 时，
    /// 70ms 内的第二次直接丢掉，避免一次点击「哒哒」连震两下。
    private(set) static var lastFire: CFTimeInterval = 0
    private static let gate: CFTimeInterval = 0.07

    /// 带去重的单次冲击。`force` 用于多段式震动的后续脉冲（本来就要连着震）。
    private static func fire(_ gen: UIImpactFeedbackGenerator, _ intensity: CGFloat, force: Bool = false) {
        guard strength > 0 else { return }
        let now = CACurrentMediaTime()
        if !force, now - lastFire < gate { return }
        lastFire = now
        gen.impactOccurred(intensity: min(1.0, intensity * multiplier))
        gen.prepare()
    }
    private static func notify(_ type: UINotificationFeedbackGenerator.FeedbackType, force: Bool = false) {
        guard strength > 0 else { return }
        let now = CACurrentMediaTime()
        if !force, now - lastFire < gate { return }
        lastFire = now
        notificationGen.notificationOccurred(type)
        notificationGen.prepare()
    }

    /// 两段式物理按键：第一段下压微阻尼 (Touch Down)
    static func pressDown() {
        fire(softGen, 0.55)
    }
    /// 两段式物理按键：第二段释放机械锁止 (Touch Up)
    static func pressRelease() {
        fire(rigidGen, 0.8)
    }
    /// L1: 普通点按 (Tick) - 按钮、行、步进器、日历切日期。
    /// BUILD180：原来 light 0.62 太弱（用户反馈「像没震」），改成 medium 0.8 的清脆一下。
    static func tick() {
        fire(mediumGen, 0.8)
    }
    /// L2: 机械双脉冲卡扣 (Latch) - 完成一组打勾、展开快调舱、开启计时器
    static func latch() {
        fire(rigidGen, 0.95, force: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.055) {
            fire(softGen, 0.55, force: true)
        }
    }
    /// L3: 渐强双脉冲跃迁 (HeavyDrop) - 动作全组完成、整堂训练保存、AI 分析完成
    static func heavyDrop() {
        fire(mediumGen, 0.75, force: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.075) {
            fire(heavyGen, 1.0, force: true)
        }
    }
    /// L4: 阶梯式庆典爆发 (Milestone) - 突破历史 PR、完成整场训练收官、徽章解锁
    static func milestone() {
        fire(lightGen, 0.7, force: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
            fire(mediumGen, 0.9, force: true)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.13) {
            notify(.success, force: true)
        }
    }
    /// 饮水落杯双节拍触感：普通记水「清脆轻落 + 85ms 柔和余波」；刚好达标时升级为三连庆祝震动。
    static func waterDrop(reachedGoal: Bool = false) {
        if reachedGoal {
            fire(mediumGen, 0.78, force: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.065) {
                fire(lightGen, 0.85, force: true)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.135) {
                notify(.success, force: true)
            }
        } else {
            fire(mediumGen, 0.78, force: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.085) {
                fire(softGen, 0.62, force: true)
            }
        }
    }

    // 常用别名映射
    /// 分段控件、开关、选项切换。BUILD180：原来用系统 selectionChanged（最弱的一档），
    /// 改成 rigid 0.65 的短促一下；连续拖动时由 70ms 去重闸门限流，不会一路嗡嗡响。
    static func selection() {
        fire(rigidGen, 0.65)
    }
    /// 连续刻度（图表拖动读数、滚轮）：保留系统最轻的「咔哒」，并且同样走去重。
    static func scrub() {
        guard strength > 0 else { return }
        let now = CACurrentMediaTime()
        if now - lastFire < 0.045 { return }
        lastFire = now
        selectionGen.selectionChanged()
        selectionGen.prepare()
    }
    static func light() { tick() }
    static func medium() { latch() }
    static func heavy() { heavyDrop() }
    static func success() { milestone() }
    static func warning() {
        notify(.warning)
    }
    static func error() {
        notify(.error)
    }
}

// MARK: - BUILD180 通用点按样式：按下轻压一下 + 松手清脆一下 + 轻微缩放

/// 替代 `.buttonStyle(.bojiTap)`：外观和 .plain 一样不加任何底色/着色，
/// 只多了按压回弹和两段式触感。动作里已经调过 BojiHaptics 的，松手那一下会被自动跳过。
struct BojiTapButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.97
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed && isEnabled && !reduceMotion ? scale : 1)
            .opacity(configuration.isPressed && isEnabled ? 0.88 : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.7), value: configuration.isPressed)
            .bojiPressHaptics(configuration.isPressed, enabled: isEnabled)
    }
}

/// 两段式按压触感：按下轻压一下；松手时如果动作里没有自己震（70ms 内无震动），补一下清脆的。
/// 所有自定义 ButtonStyle 统一挂这个，取代各自零散的 `.sensoryFeedback(.selection…)`（太弱、也不受强度设置控制）。
struct BojiPressHapticsModifier: ViewModifier {
    let isPressed: Bool
    let enabled: Bool
    @State private var pressedAt: CFTimeInterval = 0

    func body(content: Content) -> some View {
        content.bojiOnChange(of: isPressed) { _, pressed in
            guard enabled else { return }
            if pressed {
                pressedAt = CACurrentMediaTime()
                BojiHaptics.pressDown()
            } else {
                let releasedAt = CACurrentMediaTime()
                // 长按后松手多半是取消 / 拖走，不补震。
                guard pressedAt > 0, releasedAt - pressedAt < 0.6 else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                    if BojiHaptics.lastFire < releasedAt { BojiHaptics.pressRelease() }
                }
            }
        }
    }
}

extension View {
    func bojiPressHaptics(_ isPressed: Bool, enabled: Bool = true) -> some View {
        modifier(BojiPressHapticsModifier(isPressed: isPressed, enabled: enabled))
    }
    /// BUILD182 #15：已停用。挂在 NavigationLink / Link 上的 simultaneousGesture(TapGesture) 在 iOS 18+ 会抢先完成，
    /// 系统的跳转不再触发（表现为「点了有震动但没反应」）。保留空实现只为兼容旧调用点，请勿再使用。
    @available(*, deprecated, message: "会吞掉 NavigationLink 的点按；导航触感请用 .sensoryFeedback(trigger: path)")
    func bojiTapHaptic() -> some View { self }
}

extension ButtonStyle where Self == BojiTapButtonStyle {
    /// `.buttonStyle(.bojiTap)`：带触感与回弹的 plain 样式。
    static var bojiTap: BojiTapButtonStyle { BojiTapButtonStyle() }
    /// 列表行、整行卡片用：缩放更小，避免整行明显「缩一下」。
    static var bojiTapRow: BojiTapButtonStyle { BojiTapButtonStyle(scale: 0.99) }
}

// MARK: - 流体弹簧物理规范

extension Animation {
    /// 微交互弹簧：按钮按下回弹、打勾框选中、卡片轻点反馈 (0.24s / 0.72)
    static var bojiSnappy: Animation {
        .spring(response: 0.24, dampingFraction: 0.72)
    }
    /// 标准弹簧动效规范
    static var bojiSpring: Animation {
        .spring(response: 0.36, dampingFraction: 0.82)
    }
    /// 页面展开流体弹簧：动作卡片展开、日历周/月切换、Sheet 弹性吸附 (0.36s / 0.82)
    static var bojiFluid: Animation {
        .spring(response: 0.36, dampingFraction: 0.82)
    }
    /// 重物下坠阻尼：大重量确认、训练完成总结卡片掉落 (0.45s / 0.68)
    static var bojiHeavy: Animation {
        .spring(response: 0.45, dampingFraction: 0.68)
    }
}

extension Optional where Wrapped == Animation {
    static var bojiSpring: Animation? {
        .spring(response: 0.36, dampingFraction: 0.82)
    }
    static var bojiSnappy: Animation? {
        .spring(response: 0.24, dampingFraction: 0.72)
    }
    static var bojiFluid: Animation? {
        .spring(response: 0.36, dampingFraction: 0.82)
    }
}

// MARK: - 触感与微缩回弹按键样式

struct BojiPressableButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.96
    var haptic: () -> Void = { BojiHaptics.tick() }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? scale : 1.0)
            .animation(reduceMotion ? nil : .bojiSnappy, value: configuration.isPressed)
            .bojiOnChange(of: configuration.isPressed) { _, isPressed in
                if isPressed { haptic() }
            }
    }
}

// MARK: - iOS 17/18 视觉空间深度与双层磨砂阴影

struct BojiDeepShadowModifier: ViewModifier {
    var cornerRadius: CGFloat = BojiRadius.card
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var colorScheme
    func body(content: Content) -> some View {
        content
            .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay {
                if contrast == .increased {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .stroke(BojiColor.outline, lineWidth: 1)
                        .allowsHitTesting(false)
                } else {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .stroke(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.04), lineWidth: 0.5)
                        .allowsHitTesting(false)
                }
            }
    }
}

struct BojiSpecularBorderModifier: ViewModifier {
    var cornerRadius: CGFloat = BojiRadius.card
    func body(content: Content) -> some View {
        content.overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(
                    LinearGradient(
                        stops: [
                            .init(color: Color.white.opacity(0.16), location: 0),
                            .init(color: Color.white.opacity(0.03), location: 0.4),
                            .init(color: Color.black.opacity(0.12), location: 1)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.5
                )
                .allowsHitTesting(false)
        }
    }
}

extension View {
    func bojiElevated(cornerRadius: CGFloat = BojiRadius.card) -> some View {
        modifier(BojiDeepShadowModifier(cornerRadius: cornerRadius))
    }
    func bojiSpecularBorder(cornerRadius: CGFloat = BojiRadius.card) -> some View {
        modifier(BojiSpecularBorderModifier(cornerRadius: cornerRadius))
    }
}

// MARK: - 「One Boji」全应用统一页面顶栏、胶囊工具与状态横幅

struct BojiPageHeader<Trailing: View>: View {
    let eyebrow: String
    let title: String
    let subtitle: String?
    private let trailing: Trailing

    init(eyebrow: String, title: String, subtitle: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.eyebrow = eyebrow
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                // BUILD169：英文眉标用花体（每屏只出现这一处），中文眉标保持等宽小字。
                if !eyebrow.isEmpty {
                    if eyebrow.unicodeScalars.contains(where: { $0.isASCII && CharacterSet.letters.contains($0) }) {
                        Text(eyebrow)
                            .font(BojiEditorialFont.englishScript(size: 24))
                            .foregroundStyle(BojiColor.textSecondary)
                            .padding(.bottom, -4)
                    } else {
                        Text(eyebrow)
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .tracking(1.6)
                            .foregroundStyle(BojiColor.brandAccent)
                    }
                }
                Text(title)
                    .bojiFont(.pageTitle)
                    .foregroundStyle(BojiColor.textPrimary)
                    .lineLimit(2)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .bojiFont(.secondary)
                        .foregroundStyle(BojiColor.textSecondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 2)
    }
}

extension BojiPageHeader where Trailing == EmptyView {
    init(eyebrow: String, title: String, subtitle: String? = nil) {
        self.init(eyebrow: eyebrow, title: title, subtitle: subtitle) { EmptyView() }
    }
}

struct BojiToolbarCapsuleButton: View {
    var title: String? = nil
    let systemImage: String
    var badgeColor: Color? = nil
    let action: () -> Void

    var body: some View {
        Button {
            BojiHaptics.tick()
            action()
        } label: {
            if let title, !title.isEmpty {
                Label(title, systemImage: systemImage)
            } else {
                Image(systemName: systemImage)
            }
        }
    }
}

struct BojiStatusBanner: View {
    let icon: String
    let title: String
    var detail: String? = nil
    var tint: Color = BojiColor.warningAmber
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(tint)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 13))
                        .foregroundStyle(BojiColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 6)
            if let actionTitle, let action {
                Button {
                    BojiHaptics.tick()
                    action()
                } label: {
                    Text(actionTitle)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .bojiLiquidGlass(in: Capsule(), interactive: true)
                }
                .buttonStyle(.bojiTap)
            }
        }
        .padding(.horizontal, BojiSpace.workoutCardInset)
        .padding(.vertical, 10)
        // v18.3：磨砂 + 高光描边 + 阴影 → 系统液态玻璃（和全局提示条同一种表面）。
        .bojiLiquidGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(.horizontal, BojiSpace.pageInset)
        .padding(.vertical, 4)
    }
}

struct BojiSectionHeader: View {
    let title: String
    var symbol: String? = nil
    var trailingText: String? = nil

    var body: some View {
        HStack(spacing: 6) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(BojiColor.brandAccent)
            }
            Text(title)
                .font(.caption.weight(.bold))
                .tracking(0.6)
                .foregroundStyle(BojiColor.textSecondary)
            Spacer()
            if let trailingText {
                Text(trailingText)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(BojiColor.textTertiary)
            }
        }
        .padding(.horizontal, 4)
    }
}

// MARK: - 液体蔓延完成打勾控件 (Liquid Checkbox)

struct LiquidCheckbox: View {
    let isCompleted: Bool
    var isLastSet: Bool = false
    let onToggle: () -> Void
    @State private var waveScale: CGFloat = 1.0
    @State private var rippleScale: CGFloat = 0.85
    @State private var rippleOpacity: Double = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            if !isCompleted {
                if isLastSet {
                    BojiHaptics.heavyDrop()
                } else {
                    BojiHaptics.latch()
                }
                if !reduceMotion {
                    waveScale = 0.82
                    rippleScale = 0.85
                    rippleOpacity = 0.65
                    withAnimation(.bojiSnappy) {
                        waveScale = 1.0
                    }
                    withAnimation(.easeOut(duration: 0.45)) {
                        rippleScale = 1.75
                        rippleOpacity = 0.0
                    }
                }
            } else {
                BojiHaptics.tick()
            }
            onToggle()
        } label: {
            ZStack {
                Circle()
                    .stroke(BojiColor.emeraldAccent, lineWidth: 2)
                    .frame(width: 28, height: 28)
                    .scaleEffect(rippleScale)
                    .opacity(rippleOpacity)

                Circle()
                    .stroke(isCompleted ? BojiColor.emeraldAccent : BojiColor.textTertiary.opacity(0.55), lineWidth: 2)
                    .frame(width: 28, height: 28)

                if isCompleted {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [BojiColor.emeraldAccent, BojiColor.emeraldAccent.opacity(0.82)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 28, height: 28)
                        .scaleEffect(waveScale)
                        .shadow(color: BojiColor.emeraldAccent.opacity(0.32), radius: 6, x: 0, y: 2)

                    Image(systemName: "checkmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Color.white)
                        .bojiBounce(isCompleted, layered: true)
                }
            }
            .frame(width: BojiSize.minimumTap, height: BojiSize.minimumTap)
            .contentShape(Circle())
        }
        .buttonStyle(.bojiTap)
    }
}

// MARK: - 组间休息流体光晕进度环 (Breathing Pulse Halo 2.0)

struct BreathingPulseHalo: View {
    let remaining: Int
    var total: Int = 60
    @State private var breath = false

    private var fraction: CGFloat {
        guard total > 0 else { return remaining > 0 ? 1 : 0 }
        return CGFloat(min(1, max(0, Double(remaining) / Double(total))))
    }
    private var isUrgent: Bool { remaining > 0 && remaining <= 3 }
    private var ringColor: Color { isUrgent ? Color.red : BojiColor.timerAccent }

    var body: some View {
        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            ringColor.opacity(breath ? 0.30 : 0.08),
                            Color.clear
                        ],
                        center: .center,
                        startRadius: 6,
                        endRadius: 28
                    )
                )
                .frame(width: 52, height: 52)
                .scaleEffect(breath ? 1.14 : 0.94)
                .animation(
                    isUrgent
                        ? .easeInOut(duration: 0.42).repeatForever(autoreverses: true)
                        : .easeInOut(duration: 1.6).repeatForever(autoreverses: true),
                    value: breath
                )

            Circle()
                .stroke(ringColor.opacity(0.18), lineWidth: 3.5)
                .frame(width: 36, height: 36)

            Circle()
                .trim(from: 0, to: fraction)
                .stroke(
                    ringColor,
                    style: StrokeStyle(lineWidth: 3.5, lineCap: .round)
                )
                .frame(width: 36, height: 36)
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.85), value: remaining)

            Image(systemName: isUrgent ? "flame.fill" : (remaining == 0 ? "checkmark" : "timer"))
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(ringColor)
                .bojiBounce(isUrgent)
        }
        .frame(width: 40, height: 40)
        .onAppear { breath = true }
        .bojiOnChange(of: remaining) { _, sec in
            if sec > 0 && sec <= 3 {
                BojiHaptics.tick()
            } else if sec == 0 {
                BojiHaptics.heavyDrop()
            }
        }
    }
}

// MARK: - 单手盲操智能磁吸步进胶囊 (Smart Weight Stepper)

struct SmartWeightStepper: View {
    let currentWeight: Double
    let onAdjust: (Double) -> Void

    private let steps: [Double] = [-5, -2.5, 2.5, 5]

    var body: some View {
        HStack(spacing: 8) {
            ForEach(steps, id: \.self) { step in
                Button {
                    BojiHaptics.tick()
                    onAdjust(step)
                } label: {
                    Text(step > 0 ? "+\(step.formatted())" : "\(step.formatted())")
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .foregroundStyle(step > 0 ? BojiColor.textPrimary : BojiColor.textSecondary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(BojiColor.inputSurface, in: Capsule())
                        .overlay {
                            Capsule().stroke(BojiColor.outline, lineWidth: 0.5)
                        }
                }
                .buttonStyle(BojiPressableButtonStyle(scale: 0.92))
            }
        }
    }
}

// MARK: - 原生流体翻牌计数器 (Rolling Numeric Counter 2.0)

struct RollingNumericCounter: View {
    let targetValue: Double
    var unit: String = ""
    var precision: Int = 0
    @State private var displayValue: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(displayValue.formatted(.number.precision(.fractionLength(precision))))
                .bojiFont(.bodyMetric, monospacedDigits: true)
                .foregroundStyle(BojiColor.textPrimary)
                .contentTransition(.bojiNumeric(value: displayValue))
            if !unit.isEmpty {
                Text(unit)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(BojiColor.textSecondary)
            }
        }
        .onAppear {
            if reduceMotion {
                displayValue = targetValue
            } else {
                withAnimation(.bojiFluid) {
                    displayValue = targetValue
                }
            }
        }
        .bojiOnChange(of: targetValue) { _, newValue in
            if reduceMotion {
                displayValue = newValue
            } else {
                withAnimation(.bojiSnappy) {
                    displayValue = newValue
                }
            }
        }
    }
}

// MARK: - AI 照片激光流光扫描线 (Laser Scan Beam Animation)

struct LaserScanBeamOverlay: View {
    let isScanning: Bool
    @State private var scanOffset: CGFloat = -120

    var body: some View {
        GeometryReader { geo in
            if isScanning {
                Rectangle()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.clear,
                                BojiColor.aiGold.opacity(0.6),
                                BojiColor.aiGold,
                                BojiColor.aiGold.opacity(0.6),
                                Color.clear
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(height: 6)
                    .shadow(color: BojiColor.aiGold.opacity(0.8), radius: 8, x: 0, y: 0)
                    .offset(y: scanOffset)
                    .onAppear {
                        scanOffset = -10
                        withAnimation(.easeInOut(duration: 1.5).repeatForever(autoreverses: true)) {
                            scanOffset = geo.size.height + 10
                        }
                    }
            }
        }
        .allowsHitTesting(false)
    }
}


// MARK: - 全局事件驱动灵动教练胶囊 (Event-Driven Proactive Coach Island)

extension ClubInsightKind {
    var accentColor: Color {
        switch self {
        case .training, .workout: return BojiColor.emerald
        case .nutrition: return BojiColor.aiGold
        case .body: return BojiColor.aiViolet
        case .plan: return BojiColor.brandAccent
        default: return BojiColor.textSecondary
        }
    }
    var symbol: String {
        switch self {
        case .training, .workout: return "dumbbell.fill"
        case .nutrition: return "fork.knife"
        case .body: return "scalemass.fill"
        case .plan: return "calendar"
        default: return "sparkles"
        }
    }
    var label: String {
        switch self {
        case .training: return "训练"
        case .workout: return "训练"
        case .nutrition: return "饮食"
        case .body: return "身体"
        case .plan: return "计划"
        default: return "跟进"
        }
    }
}

private struct ProactivePulseBanner: Equatable {
    let id: String
    let title: String
    let subtitle: String
    let buttonTitle: String
    let section: String
    let accent: Color
}

/// 日报横幅三态：可生成 / 生成中 / 已生成。
private enum DailyBannerPhase {
    case idle, generating, done

    static func resolve(_ job: AILocalJob?) -> DailyBannerPhase {
        guard let job else { return .idle }
        if !job.isTerminal { return .generating }
        return job.status == "succeeded" ? .done : .idle
    }
}


// MARK: - 业务现场原位伴随洞察条 (In-Situ Contextual Insight Strip)

struct ClubContextualInsightStrip: View {
    let date: Date
    let kinds: [ClubInsightKind]
    @EnvironmentObject private var store: AppStore
    @State private var showShift = false
    @State private var dismissedEventID: String?

    private var matchingEvent: ClubInsightEvent? {
        let todayMatches = ClubInsightLedger.current(in: store.state, date: date)
            .filter { kinds.contains($0.kind) && ClubInsightPriorityRules.isActionable($0) }
        if let first = todayMatches.first { return first }
        for offset in 1...3 {
            guard let prior = ClubDates.calendar.date(byAdding: .day, value: -offset, to: date) else { continue }
            let priorMatches = ClubInsightLedger.current(in: store.state, date: prior)
                .filter { kinds.contains($0.kind) && ClubInsightPriorityRules.isActionable($0) }
            if let first = priorMatches.first { return first }
        }
        return nil
    }

    var body: some View {
        if let event = matchingEvent, dismissedEventID != event.id {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    ZStack {
                        Circle()
                            .fill(event.kind.accentColor.opacity(0.15))
                            .frame(width: 30, height: 30)
                        Image(systemName: event.kind.symbol)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(event.kind.accentColor)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text("跟进  \(event.kind.label)")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(event.kind.accentColor)
                            Spacer()
                            Button {
                                BojiHaptics.tick()
                                withAnimation(.bojiSnappy) { dismissedEventID = event.id }
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(BojiColor.textTertiary)
                                    .frame(width: 22, height: 22)
                            }
                            .buttonStyle(.bojiTap)
                        }
                        Text(event.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                        Text(event.detail)
                            .font(.caption)
                            .foregroundStyle(BojiColor.textSecondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                HStack(spacing: 8) {
                    if event.action?.type == "schedule_shift" {
                        Button {
                            BojiHaptics.latch()
                            showShift = true
                        } label: {
                            Label("一键预览顺延", systemImage: "calendar.badge.clock")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, BojiSpace.general)
                                .padding(.vertical, BojiSpace.tight)
                                .background(BojiColor.textPrimary, in: Capsule())
                                .foregroundStyle(BojiColor.pageBackground)
                        }
                        .buttonStyle(.bojiTap)
                    }

                    Spacer()
                }
            }
            .padding(BojiSpace.workoutCardInset)
            .background(
                LinearGradient(
                    colors: [event.kind.accentColor.opacity(0.09), BojiColor.cardSurface],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: RoundedRectangle(cornerRadius: BojiRadius.inner, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: BojiRadius.inner, style: .continuous)
                    .stroke(event.kind.accentColor.opacity(0.32), lineWidth: 0.8)
            }
            .sheet(isPresented: $showShift) {
                ShiftScheduleView()
            }
        }
    }
}

// MARK: - 训练现场原位伴随气泡 (Workout In-situ Insight Cue)

struct WorkoutContextualInsightBar: View {
    let date: Date
    @EnvironmentObject private var store: AppStore

    var body: some View {
        let events = ClubInsightLedger.current(in: store.state, date: date)
            .filter { [ClubInsightKind.training, .workout].contains($0.kind) && ClubInsightPriorityRules.isActionable($0) }
        if let event = events.first {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(event.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .lineLimit(1)
                    Text(event.detail)
                        .font(.caption2)
                        .foregroundStyle(BojiColor.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
            }
            .padding(10)
            .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: BojiRadius.inner, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: BojiRadius.inner, style: .continuous)
                    .stroke(BojiColor.outline, lineWidth: 0.5)
            }
        }
    }
}

// MARK: - iPhone Duo 折叠屏与大宽屏自适应容器（保持视图身份与状态不丢失）

struct BojiDuoReadableWidthModifier: ViewModifier {
    var maxWidth: CGFloat = 740
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: horizontalSizeClass == .regular ? maxWidth : .infinity, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
    }
}

extension View {
    /// 在 iPhone Duo 内屏（regular 宽度）与分屏下限制单栏最大阅读/交互宽度并居中，折叠回外屏时自动恢复全宽，不重建视图树。
    func bojiDuoReadableWidth(_ maxWidth: CGFloat = 740) -> some View {
        modifier(BojiDuoReadableWidthModifier(maxWidth: maxWidth))
    }
}

// MARK: - 全宽主操作统一规格（问题 8：按钮样式不统一）

/// 全宽主操作（保存、下一步、进入、完成录音…）的统一规格。
///
/// 现状：同一层级的按钮被手写成三种高度（50 / 52 / 54）、两种圆角（18 与胶囊）、
/// 两种字号（.subheadline 与 16pt），并散落在二十余处自绘实现里，所以看起来「不像一家人」。
/// 新代码与本次改动一律取这里的值；后续再把其余手写点逐个换过来。
enum ClubActionMetrics {
    /// 页面级主操作：保存、下一步、进入薄肌俱乐部。
    static let primaryHeight: CGFloat = 52   // BUILD169：与 BojiCanonicalButtonStyle 大号一致
    /// 与输入控件同排的紧凑主操作：语音说餐 / 完成录音。
    static let compactHeight: CGFloat = 48
    /// 主操作文字字重与字号。
    static var labelFont: Font { .system(size: 17, weight: .bold) }
    /// 主操作底色（单色曜石黑，深色模式自动切白）。不可用时只降透明度，形状与文字位置保持不变。
    static func fill(enabled: Bool) -> Color {
        enabled ? BojiColor.inkPrimary : BojiColor.inkPrimary.opacity(0.32)
    }
    /// 主操作文字色（随主题自动反色）。
    static var ink: Color { BojiColor.invertedInk }
}

/// 自绘外观按钮的统一按压反馈。
///
/// `.buttonStyle(.bojiTap)` 完全没有按下态：手指按上去没有任何缩放、变暗或震动，
/// 这正是「很多按钮缺少震动触感、没质感」的直接来源之一。
/// 本样式只补按压反馈与可选触感，背景仍由调用方自绘，不改动既有配色与布局。
struct ClubPillButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.985
    var pressedOpacity: Double = 0.88
    /// 传 nil 表示由调用方在自己的 action 里发出语义化触感（例如只有真正保存成功才 success）。
    var haptic: (() -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed && enabled ? pressedOpacity : 1)
            .scaleEffect(configuration.isPressed && enabled && !reduceMotion ? scale : 1)
            .animation(reduceMotion ? nil : .snappy(duration: 0.16), value: configuration.isPressed)
            .bojiOnChange(of: configuration.isPressed) { _, pressed in
                guard pressed, enabled, let haptic else { return }
                haptic()
            }
    }
}

// MARK: - v18：半屏表单（「保存时再填名字 / 选封面」这类收尾步骤用）

extension View {
    /// 系统 sheet + 半屏 / 全屏两档 + 拖动条。内容自己带 NavigationStack 和底部按钮。
    func bojiFormSheet<Sheet: View>(
        isPresented: Binding<Bool>,
        detent: Binding<PresentationDetent>,
        @ViewBuilder content: @escaping () -> Sheet
    ) -> some View {
        sheet(isPresented: isPresented) {
            content()
                .presentationDetents([.medium, .large], selection: detent)
                .presentationDragIndicator(.visible)
                .bojiSheetBackground(Color.appBackground)
        }
    }
}

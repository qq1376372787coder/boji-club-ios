import SwiftUI
import UIKit

// MARK: - BUILD196 #15 #16：设计体系 v3
//
// 一句话：玻璃只给浮在内容上的控件，内容用实色卡；字号、圆角、颜色都只有几档。
// 表面三层：
//   L0 页面  Color.appBackground
//   L1 内容  BojiCard（实色 secondarySystemGrouped，圆角 27 = 系统分组列表，无阴影；深色 6% 白内描边）
//   L2 控件  bojiControlGlass（iOS 26 系统液态玻璃；更早系统用 ultraThinMaterial + 高光描边）
// 圆角：10 / 16 / 22 / 27（内容卡，= 系统分组列表）/ 30。
// 版式（来自参考截图）：状态页 BojiStatusHero + BojiStatusRow、设置分组、全屏付费墙、底部提示条 BojiToast。

enum BojiDS3 {
    /// 圆角 5 档，全部 .continuous；按钮、标签一律胶囊。
    /// 内容卡跟系统分组列表（「我的」页、设置页）同一个圆角，自绘卡片和系统列表放在一起才看不出两套。
    enum Radius {
        static let small: CGFloat = 10                          // 标签、色块、小缩略图
        static let row: CGFloat = 16                            // 行、内嵌块
        static let media: CGFloat = 22                          // 图片、封面缩略
        static let card: CGFloat = ListMetrics.cardCornerRadius // 内容卡（= 系统分组列表，27）
        static let cover: CGFloat = 30                          // 大封面、全屏卡
    }

    /// 间距：4 的倍数。
    enum Space {
        static let page: CGFloat = 20
        static let card: CGFloat = 16
        static let gap: CGFloat = 12
        static let section: CGFloat = 32
    }

    /// 动效统一曲线。
    enum Motion {
        static func spring(_ reduce: Bool) -> Animation { reduce ? .easeInOut(duration: 0.2) : .spring(duration: 0.45, bounce: 0.15) }
        static func quick(_ reduce: Bool) -> Animation { reduce ? .easeInOut(duration: 0.15) : .spring(duration: 0.32, bounce: 0.12) }
    }
}

/// 语义色：只表示状态，不做装饰。
enum BojiSemantic {
    static let success = Color(uiColor: .systemGreen)
    static let warning = Color(uiColor: .systemOrange)
    static let danger = Color(uiColor: .systemRed)
    /// 倒计时 / 舞台的深色底（和 BojiCountdownCeremony 同一个颜色）。
    static let stageInk = Color(red: 0.055, green: 0.063, blue: 0.075)
    /// 深色小票纸面。
    static let paperDark = Color(red: 0.13, green: 0.14, blue: 0.16)
}

// MARK: L1 内容卡

struct BojiDS3CardSurface: ViewModifier {
    var radius: CGFloat = BojiDS3.Radius.card
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(BojiColor.cardSurface, in: shape)
            .overlay {
                if contrast == .increased {
                    shape.strokeBorder(BojiColor.outline, lineWidth: 1).allowsHitTesting(false)
                } else if scheme == .dark {
                    shape.strokeBorder(Color.white.opacity(0.06), lineWidth: 0.5).allowsHitTesting(false)
                }
            }
    }
}

extension View {
    /// v3 内容卡表面（L1）。
    /// 注意：和 DesignTokens 里带内边距的 `bojiCard(padding:)` 是两套卡片，所以这里单独叫 bojiDS3Card。
    func bojiDS3Card(radius: CGFloat = BojiDS3.Radius.card) -> some View { modifier(BojiDS3CardSurface(radius: radius)) }

    /// v3 控件玻璃（L2）：浮在内容上的胶囊、圆钮、提示条。
    func bojiControlGlass<S: Shape>(in shape: S, interactive: Bool = false) -> some View {
        modifier(BojiControlGlass(shape: shape, interactive: interactive))
    }

    /// iOS 26 原生曜石黑液态玻璃主表面（深色模式自动切为霜白玻璃 + 黑字，彻底告别彩色与平涂死黑）。
    /// 所有传入的彩色 tint 默认收敛为高级单色曜石黑液态玻璃，保持全 App 极简黑白灰克制品味。
    func bojiProminentGlass<S: Shape>(tint: Color? = nil, in shape: S, interactive: Bool = true) -> some View {
        modifier(BojiProminentGlass(tint: tint, shape: shape, interactive: interactive))
    }
}

struct BojiProminentGlass<S: Shape>: ViewModifier {
    var tint: Color? = nil
    let shape: S
    var interactive: Bool = true
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var colorScheme

    private var obsidianGlassTint: Color {
        if colorScheme == .dark {
            return Color.white.opacity(0.90)
        }
        return Color(red: 0.08, green: 0.085, blue: 0.10).opacity(0.84)
    }

    @ViewBuilder func body(content: Content) -> some View {
        let resolvedTint = obsidianGlassTint
        if #available(iOS 26.0, *), !reduceTransparency, contrast != .increased {
            if interactive {
                content.glassEffect(.regular.tint(resolvedTint).interactive(), in: shape)
            } else {
                content.glassEffect(.regular.tint(resolvedTint), in: shape)
            }
        } else {
            content
                .background(resolvedTint, in: shape)
                .overlay {
                    shape.stroke(Color.white.opacity(colorScheme == .dark ? 0.28 : 0.18), lineWidth: 0.7)
                        .allowsHitTesting(false)
                }
        }
    }
}

struct BojiControlGlass<S: Shape>: ViewModifier {
    let shape: S
    var interactive: Bool = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme

    @ViewBuilder func body(content: Content) -> some View {
        if reduceTransparency || contrast == .increased {
            content.background(BojiColor.cardSurface, in: shape)
                .overlay { shape.stroke(BojiColor.outline, lineWidth: 1).allowsHitTesting(false) }
        } else if #available(iOS 26.0, *) {
            if interactive { content.glassEffect(.regular.interactive(), in: shape) }
            else { content.glassEffect(.regular, in: shape) }
        } else {
            content.background(.ultraThinMaterial, in: shape)
                .overlay { shape.stroke(Color.white.opacity(scheme == .dark ? 0.12 : 0.55), lineWidth: 0.5).allowsHitTesting(false) }
                .shadow(color: .black.opacity(scheme == .dark ? 0.24 : 0.06), radius: 8, y: 3)
        }
    }
}

/// BUILD221：记录页与训练主画布的无框全幅编辑环境开关（默认 false，不影响设置页与二级卡片页）。
private struct BojiEditorialSurfaceKey: EnvironmentKey {
    static let defaultValue: Bool = false
}

extension EnvironmentValues {
    var bojiEditorialSurface: Bool {
        get { self[BojiEditorialSurfaceKey.self] }
        set { self[BojiEditorialSurfaceKey.self] = newValue }
    }
}

/// 一张内容卡（可带标题行；在全幅编辑画布下自动脱去圆角白盒外壳，直接铺展在纯画布上）。
struct BojiCard<Content: View>: View {
    var title: String? = nil
    var padding: CGFloat = BojiDS3.Space.card
    @ViewBuilder var content: () -> Content
    @Environment(\.bojiEditorialSurface) private var editorialSurface

    var body: some View {
        if editorialSurface {
            VStack(alignment: .leading, spacing: 14) {
                if let title {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(BojiColor.textPrimary)
                }
                content()
            }
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.clubCardContentInset, 0)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                if let title {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(BojiColor.textPrimary)
                }
                content()
            }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .bojiDS3Card()
            .environment(\.clubCardContentInset, padding)
        }
    }
}

/// 分组小节标题（灰色，13pt），放在卡片上方。
struct BojiSectionLabel: View {
    let title: String
    var body: some View {
        Text(title)
            .font(.footnote.weight(.medium))
            .foregroundStyle(BojiColor.textSecondary)
            .padding(.horizontal, 4)
            .padding(.bottom, -4)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: 记录页统一卡片头（整宽主卡 / 半宽小卡两档）

/// 记录页整宽卡片统一头部：固定 18pt 宽语义色小图标 + 15pt Semibold 主标题 + 可选 11pt 副标题 + 右侧操作槽。
struct BojiRecordCardHeader<Trailing: View>: View {
    let title: String
    let symbol: String
    var tint: Color = BojiColor.textPrimary
    var subtitle: String? = nil
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: subtitle == nil ? .center : .top, spacing: 8) {
            HStack(alignment: subtitle == nil ? .center : .firstTextBaseline, spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(tint)
                    .frame(width: 18, alignment: .center)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .lineLimit(1)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(BojiColor.textTertiary)
                            .lineLimit(1)
                            .contentTransition(.numericText())
                    }
                }
            }
            Spacer(minLength: 8)
            trailing()
        }
    }
}

extension BojiRecordCardHeader where Trailing == EmptyView {
    init(title: String, symbol: String, tint: Color = BojiColor.textPrimary, subtitle: String? = nil) {
        self.init(title: title, symbol: symbol, tint: tint, subtitle: subtitle, trailing: { EmptyView() })
    }
}

/// 记录页半宽小卡统一头部（身体页 Bento 指标小卡等）：12pt 语义色图标 + 13pt Semibold 灰字标题 + 10pt 箭头。
struct BojiCompactCardHeader: View {
    let title: String
    let symbol: String
    var tint: Color = BojiColor.textSecondary
    var showsChevron: Bool = true

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(tint)
                .frame(width: 14, alignment: .center)
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(BojiColor.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Spacer(minLength: 2)
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(BojiColor.textTertiary)
                    .accessibilityHidden(true)
            }
        }
    }
}

// MARK: 状态行（参考截图 iCloud 页「资源服务器 ✓」）

struct BojiStatusRow: View {
    enum Mark: Equatable { case ok, warning, pending, off, text(String) }
    let title: String
    var subtitle: String? = nil
    var state: Mark = .ok
    var showsDivider = true

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body)
                    .foregroundStyle(BojiColor.textPrimary)
                if let subtitle {
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(BojiColor.textSecondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .frame(minHeight: 52)
        .overlay(alignment: .bottom) {
            if showsDivider { Rectangle().fill(Color(uiColor: .separator)).frame(height: 1 / UIScreen.main.scale) }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var trailing: some View {
        switch state {
        case .ok:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 22))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, BojiSemantic.success)
        case .warning:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 22))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, BojiSemantic.warning)
        case .pending:
            Image(systemName: "circle.dashed")
                .font(.system(size: 22))
                .foregroundStyle(BojiColor.textTertiary)
        case .off:
            Image(systemName: "circle")
                .font(.system(size: 22))
                .foregroundStyle(BojiColor.textTertiary)
        case .text(let value):
            Text(value)
                .font(.body.monospacedDigit())
                .foregroundStyle(BojiColor.textSecondary)
        }
    }
}

// MARK: 状态页头（参考截图 iCloud 同步页）

struct BojiStatusHero<Art: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var art: () -> Art

    var body: some View {
        VStack(spacing: 14) {
            art()
                .frame(height: 150)
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)
            Text(title)
                .font(.title.weight(.semibold))
                .foregroundStyle(BojiColor.textPrimary)
                .multilineTextAlignment(.center)
            if let subtitle {
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(BojiColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 12)
        .padding(.bottom, 8)
        .padding(.horizontal, 24)
    }
}

/// 状态页头用的图标阵列：中间一个大图标，周围几个圆形小图标（同截图里云 + 设备的排法）。
struct BojiOrbitArt: View {
    let center: String
    var satellites: [String] = []
    var tint: Color = BojiColor.actionBlue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    var body: some View {
        ZStack {
            ForEach(Array(satellites.enumerated()), id: \.offset) { index, symbol in
                satelliteView(index: index, symbol: symbol)
            }
            Image(systemName: center)
                .font(.system(size: 64, weight: .regular))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(tint)
        }
        .onAppear { appeared = true }
    }

    private func satelliteView(index: Int, symbol: String) -> some View {
        let count = Double(max(1, satellites.count))
        let angle = (Double(index) / count) * .pi * 2.0 - .pi / 2.0
        let dx: CGFloat = CGFloat(cos(angle)) * 96
        let dy: CGFloat = CGFloat(sin(angle)) * 56
        let isShown = appeared || reduceMotion
        let anim: Animation? = reduceMotion ? nil : .spring(duration: 0.6, bounce: 0.25).delay(0.05 * Double(index))

        return Image(systemName: symbol)
            .font(.system(size: 22, weight: .regular))
            .foregroundStyle(BojiColor.textSecondary)
            .frame(width: 50, height: 50)
            .bojiControlGlass(in: Circle())
            .offset(x: dx, y: dy)
            .scaleEffect(isShown ? 1.0 : 0.6)
            .opacity(isShown ? 1.0 : 0.0)
            .animation(anim, value: appeared)
    }
}

// MARK: 大数字

struct BojiBigNumber: View {
    let value: String
    var unit: String = ""
    var size: CGFloat = 34
    var muted = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(value)
                .font(.system(size: size, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(muted ? BojiColor.textTertiary : BojiColor.textPrimary)
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if !unit.isEmpty {
                Text(unit)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(BojiColor.textSecondary)
            }
        }
    }
}

// MARK: 按钮（3 种）

/// 主按钮：iOS 26 原生曜石黑液态玻璃胶囊（深色模式自动反转为霜白玻璃 + 黑字），高 54。
struct BojiPrimaryButtonStyle: ButtonStyle {
    var fillsWidth = true
    var accent: Color? = nil
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .lineLimit(1)
            .padding(.horizontal, 24)
            .frame(maxWidth: fillsWidth ? .infinity : nil, minHeight: 54)
            .foregroundStyle(BojiColor.invertedInk)
            .bojiProminentGlass(tint: accent, in: Capsule(), interactive: true)
            .contentShape(Capsule())
            .opacity(enabled ? (configuration.isPressed ? 0.88 : 1) : 0.38)
            .scaleEffect(configuration.isPressed && enabled && !reduceMotion ? 0.98 : 1)
            .animation(reduceMotion ? nil : .spring(duration: 0.25, bounce: 0.2), value: configuration.isPressed)
            .bojiPressHaptics(configuration.isPressed, enabled: enabled)
    }
}

/// 次按钮：玻璃胶囊（参考截图「立即同步」）。
struct BojiGlassButtonStyle: ButtonStyle {
    var fillsWidth = false
    var height: CGFloat = 48
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.medium))
            .lineLimit(1)
            .padding(.horizontal, 22)
            .frame(maxWidth: fillsWidth ? .infinity : nil, minHeight: height)
            .foregroundStyle(BojiColor.textPrimary)
            .bojiControlGlass(in: Capsule(), interactive: true)
            .contentShape(Capsule())
            .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.35)
    }
}

/// 圆形玻璃按钮（返回 / 更多 / 关闭）。
struct BojiGlassCircleButton: View {
    let symbol: String
    var size: CGFloat = 44
    let action: () -> Void

    var body: some View {
        Button {
            BojiHaptics.tick()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(BojiColor.textPrimary)
                .frame(width: size, height: size)
                .bojiControlGlass(in: Circle(), interactive: true)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }
}

/// iOS 26 原生液态玻璃胶囊分段选择器（纯透明外轨 + 滑动曜石黑玻璃选中胶囊）。
/// 在无障碍超大字体下自动切换为原生态胶囊 Menu，避免截断或换行。
struct BojiGlassSegmentedBar<Selection: Hashable>: View {
    struct Option: Identifiable {
        let value: Selection
        let title: String
        var id: Selection { value }
    }

    @Binding var selection: Selection
    let options: [Option]
    var height: CGFloat = 40

    @Namespace private var glassSegmentNS
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(selection: Binding<Selection>, options: [(Selection, String)], height: CGFloat = 40) {
        self._selection = selection
        self.options = options.map { Option(value: $0.0, title: $0.1) }
        self.height = height
    }

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            Menu {
                ForEach(options) { item in
                    Button {
                        select(item.value)
                    } label: {
                        if item.value == selection {
                            Label(item.title, systemImage: "checkmark")
                        } else {
                            Text(item.title)
                        }
                    }
                }
            } label: {
                HStack {
                    Text(options.first(where: { $0.value == selection })?.title ?? "")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                    Spacer(minLength: 6)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BojiColor.textSecondary)
                }
                .padding(.horizontal, 14)
                .frame(minHeight: height)
                .bojiControlGlass(in: Capsule(), interactive: true)
            }
        } else {
            HStack(spacing: 3) {
                ForEach(options) { item in
                    let active = item.value == selection
                    Button {
                        select(item.value)
                    } label: {
                        Text(item.title)
                            .font(.subheadline.weight(active ? .semibold : .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.78)
                            .foregroundStyle(active ? BojiColor.invertedInk : BojiColor.textSecondary)
                            .frame(maxWidth: .infinity)
                            .frame(height: max(32, height - 6))
                            .padding(.horizontal, 8)
                            .background {
                                if active {
                                    Capsule()
                                        .fill(Color.clear)
                                        .bojiProminentGlass(in: Capsule(), interactive: true)
                                        .matchedGeometryEffect(id: "boji-glass-segment-pill", in: glassSegmentNS)
                                }
                            }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }
            .padding(3)
            .frame(minHeight: height)
            .bojiControlGlass(in: Capsule(), interactive: false)
            .animation(reduceMotion ? nil : .spring(duration: 0.34, bounce: 0.16), value: selection)
        }
    }

    private func select(_ value: Selection) {
        guard selection != value else { return }
        BojiHaptics.selection()
        if reduceMotion {
            selection = value
        } else {
            withAnimation(.spring(duration: 0.34, bounce: 0.16)) {
                selection = value
            }
        }
    }
}

extension BojiGlassSegmentedBar where Selection == String {
    init(selection: Binding<String>, titles: [String], height: CGFloat = 40) {
        self.init(selection: selection, options: titles.map { ($0, $0) }, height: height)
    }
}

extension ButtonStyle where Self == BojiPrimaryButtonStyle {
    static var bojiPrimary: BojiPrimaryButtonStyle { BojiPrimaryButtonStyle() }
}

extension ButtonStyle where Self == BojiGlassButtonStyle {
    static var bojiGlass: BojiGlassButtonStyle { BojiGlassButtonStyle() }
}

/// 底部玻璃操作栏：一个主按钮（可带左侧玻璃圆钮）。挂在 safeAreaInset(edge: .bottom)。
struct BojiBottomBar<Leading: View>: View {
    let title: String
    var symbol: String? = nil
    var enabled = true
    @ViewBuilder var leading: () -> Leading
    let action: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            leading()
            Button {
                BojiHaptics.light()
                action()
            } label: {
                HStack(spacing: 8) {
                    if let symbol { Image(systemName: symbol) }
                    Text(title)
                }
            }
            .buttonStyle(.bojiPrimary)
            .disabled(!enabled)
        }
        .padding(.horizontal, BojiDS3.Space.page)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background {
            LinearGradient(colors: [Color.appBackground.opacity(0), Color.appBackground.opacity(0.92)], startPoint: .top, endPoint: .center)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
    }
}

extension BojiBottomBar where Leading == EmptyView {
    init(title: String, symbol: String? = nil, enabled: Bool = true, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.enabled = enabled
        self.leading = { EmptyView() }
        self.action = action
    }
}

// MARK: 提示条（v18.3：全 App 唯一的提示样式 = 系统液态玻璃胶囊）
//
// 原来：左右只留 16pt、几乎铺满屏宽的长条 + 实心彩色圆图标；各页面还各自画了白块 / 灰胶囊 / 磨砂加阴影的提示。
// 现在：宽度跟着文字走（最宽 360，居中），图标是着色的 SF Symbol；默认出现在顶部灵动岛下方，
// 不再挡住底部按钮；连续两条一样的提示只刷新内容、不重播动画。

@MainActor
final class BojiToastCenter: ObservableObject {
    static let shared = BojiToastCenter()

    struct Toast: Identifiable, Equatable {
        enum Kind: Equatable { case success, info, warning, record }
        var id = UUID()
        let kind: Kind
        let title: String
        var detail: String? = nil
        var actionTitle: String? = nil
        static func == (a: Toast, b: Toast) -> Bool {
            a.id == b.id && a.title == b.title && a.detail == b.detail && a.actionTitle == b.actionTitle && a.kind == b.kind
        }
    }

    @Published private(set) var current: Toast?
    @Published var edge: VerticalEdge = .top
    private var action: (() -> Void)?
    private var dismissTask: Task<Void, Never>?

    func show(_ title: String, detail: String? = nil, kind: Toast.Kind = .success, edge: VerticalEdge = .top,
              duration: Double = 2.4, actionTitle: String? = nil, action: (() -> Void)? = nil) {
        BojiToastWindow.shared.install()
        BojiToastWindow.shared.setVisible(true)
        dismissTask?.cancel()
        self.action = action
        if let current, self.edge == edge {
            // 已经有一条在显示：原地换内容（同一个 id，不再飞出飞入一次）。
            withAnimation(.snappy(duration: 0.25)) {
                self.current = Toast(id: current.id, kind: kind, title: title, detail: detail, actionTitle: actionTitle)
            }
        } else {
            self.edge = edge
            withAnimation(.spring(duration: 0.45, bounce: 0.2)) {
                current = Toast(kind: kind, title: title, detail: detail, actionTitle: actionTitle)
            }
        }
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            self?.dismiss()
        }
    }

    func performAction() {
        let run = action
        dismiss()
        run?()
    }

    func dismiss() {
        dismissTask?.cancel()
        action = nil
        withAnimation(.spring(duration: 0.35, bounce: 0.1)) { current = nil }
        // 退场动画放完再把透明窗口藏起来：没有提示时它不在窗口栈里，不影响状态栏样式和无障碍焦点。
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            if self?.current == nil {
                BojiToastWindow.shared.interactiveRect = .zero
                BojiToastWindow.shared.setVisible(false)
            }
        }
    }
}

/// 液态玻璃表面（提示条、状态条共用）：iOS 26 系统玻璃；更早系统 / 降低透明度时用系统材质 + 细描边，不加阴影。
struct BojiLiquidGlassSurface<S: Shape>: ViewModifier {
    let shape: S
    var interactive = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme

    @ViewBuilder func body(content: Content) -> some View {
        if reduceTransparency || contrast == .increased {
            content
                .background(BojiColor.cardSurface, in: shape)
                .overlay { shape.stroke(BojiColor.outline, lineWidth: 1).allowsHitTesting(false) }
        } else if #available(iOS 26.0, *) {
            if interactive { content.glassEffect(.regular.interactive(), in: shape) }
            else { content.glassEffect(.regular, in: shape) }
        } else {
            content
                .background(.regularMaterial, in: shape)
                .overlay { shape.stroke(Color.white.opacity(scheme == .dark ? 0.14 : 0.5), lineWidth: 0.5).allowsHitTesting(false) }
        }
    }
}

extension View {
    func bojiLiquidGlass<S: Shape>(in shape: S, interactive: Bool = false) -> some View {
        modifier(BojiLiquidGlassSurface(shape: shape, interactive: interactive))
    }
}

struct BojiToastView: View {
    let toast: BojiToastCenter.Toast
    var onAction: () -> Void = {}

    private var icon: (String, Color) {
        switch toast.kind {
        case .success: return ("checkmark.circle.fill", BojiSemantic.success)
        case .info: return ("info.circle.fill", BojiColor.textSecondary)
        case .warning: return ("exclamationmark.circle.fill", BojiSemantic.warning)
        case .record: return ("checkmark.circle.fill", BojiColor.textPrimary)
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon.0)
                .font(.system(size: 17, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(icon.1)
                .contentTransition(.bojiReplace)
                .fixedSize()
            VStack(alignment: .leading, spacing: 1) {
                Text(toast.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if let detail = toast.detail {
                    Text(detail)
                        .font(.system(size: 13))
                        .foregroundStyle(BojiColor.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .frame(minWidth: 0, alignment: .leading)
            if let actionTitle = toast.actionTitle {
                Button(action: onAction) {
                    Text(actionTitle)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .bojiLiquidGlass(in: Capsule(), interactive: true)
                }
                .buttonStyle(.plain)
                .fixedSize()
                .layoutPriority(2)
                .padding(.leading, 4)
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, toast.actionTitle == nil ? 18 : 8)
        .padding(.vertical, toast.detail == nil ? 11 : 8)
        .frame(minHeight: 44)
        .bojiLiquidGlass(in: Capsule())
        .frame(maxWidth: 380)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 16)
        .accessibilityElement(children: toast.actionTitle == nil ? .combine : .contain)
    }
}

/// 根视图挂一次。v18.3：提示条改到一个单独的透明窗口里画（BojiToastWindow），
/// 这样在半屏 / 全屏弹窗里触发的提示也浮在弹窗上面——原来挂在根视图上，弹窗一盖就看不见了。
struct BojiToastHost: ViewModifier {
    func body(content: Content) -> some View {
        content.onAppear { BojiToastWindow.shared.install() }
    }
}

/// 提示条那一层：只画提示条，并把它的位置报给窗口（只有这块区域接收触摸）。
struct BojiToastLayer: View {
    @ObservedObject private var center = BojiToastCenter.shared

    var body: some View {
        Color.clear
            .overlay(alignment: center.edge == .top ? .top : .bottom) {
                if let toast = center.current {
                    BojiToastView(toast: toast) { center.performAction() }
                        .padding(center.edge == .top ? .top : .bottom, center.edge == .top ? 4 : 96)
                        .background(GeometryReader { geo in
                            Color.clear
                                .onAppear { BojiToastWindow.shared.interactiveRect = geo.frame(in: .global) }
                                .bojiOnChange(of: geo.frame(in: .global)) { _, rect in BojiToastWindow.shared.interactiveRect = rect }
                        })
                        .transition(.move(edge: center.edge == .top ? .top : .bottom)
                            .combined(with: .scale(scale: 0.9, anchor: center.edge == .top ? .top : .bottom))
                            .combined(with: .opacity))
                        .gesture(DragGesture(minimumDistance: 8).onEnded { value in
                            if (center.edge == .top && value.translation.height < 0) || (center.edge == .bottom && value.translation.height > 0) {
                                center.dismiss()
                            }
                        })
                        .onAppear { UIAccessibility.post(notification: .announcement, argument: toast.title) }
                        .onDisappear {
                            if center.current == nil { BojiToastWindow.shared.interactiveRect = .zero }
                        }
                }
            }
    }
}

/// 透明的提示条窗口：盖在所有弹窗上面，除了提示条本身那一块，触摸全部穿透给下面的 App。
@MainActor
final class BojiToastWindow {
    static let shared = BojiToastWindow()
    private var window: BojiToastPassthroughWindow?
    var interactiveRect: CGRect = .zero {
        didSet { window?.interactiveRect = interactiveRect }
    }

    func install() {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive })
            ?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        if let window, window.windowScene === scene { return }
        window?.isHidden = true
        let host = UIHostingController(rootView: BojiToastLayer())
        host.view.backgroundColor = .clear
        let overlay = BojiToastPassthroughWindow(windowScene: scene)
        overlay.windowLevel = .alert + 3
        overlay.backgroundColor = .clear
        overlay.interactiveRect = interactiveRect
        overlay.rootViewController = host
        overlay.isHidden = BojiToastCenter.shared.current == nil
        window = overlay
    }

    func setVisible(_ visible: Bool) {
        guard let window, window.isHidden == visible else { return }
        window.isHidden = !visible
    }
}

final class BojiToastPassthroughWindow: UIWindow {
    var interactiveRect: CGRect = .zero
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !interactiveRect.isEmpty, interactiveRect.insetBy(dx: -8, dy: -8).contains(point) else { return nil }
        return super.hitTest(point, with: event)
    }
}

extension View {
    func bojiToastHost() -> some View { modifier(BojiToastHost()) }
}

/// Short choices use independent buttons, with an option list for larger text sizes.
struct BojiPlanChoiceBar<Value: Hashable>: View {
    @Environment(\.dynamicTypeSize) private var dynamicType
    @Binding var selection: Value
    let options: [(Value, String)]

    init(selection: Binding<Value>, options: [(Value, String)]) {
        _selection = selection
        self.options = options
    }

    var body: some View {
        if dynamicType.isAccessibilitySize {
            VStack(spacing: 0) {
                ForEach(options, id: \.0) { option in
                    Button { select(option.0) } label: {
                        HStack {
                            Text(option.1)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 8)
                            if selection == option.0 {
                                Image(systemName: "checkmark.circle.fill")
                                    .accessibilityHidden(true)
                            }
                        }
                        .padding(.horizontal, 15)
                        .padding(.vertical, 13)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selection == option.0 ? .isSelected : [])
                }
            }
            .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 16))
        } else {
            // v18：原来是一排黑底胶囊，每个选项都像一个主按钮，页面一重就全是黑块。
            // 改成系统分段控件的样子：浅灰轨道 + 一块会滑动的白色选中片，选中态靠「浮起」而不是「涂黑」。
            HStack(spacing: 0) {
                ForEach(options, id: \.0) { option in
                    let on = selection == option.0
                    Button { select(option.0) } label: {
                        Text(option.1)
                            .font(.system(size: 15, weight: on ? .semibold : .medium))
                            .minimumScaleFactor(0.8)
                            .lineLimit(1)
                            .padding(.horizontal, 6)
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .foregroundStyle(on ? BojiColor.textPrimary : BojiColor.textSecondary)
                            .background {
                                if on {
                                    Capsule()
                                        .fill(Self.thumbColor)
                                        .shadow(color: .black.opacity(0.08), radius: 3, y: 1)
                                        .matchedGeometryEffect(id: "boji-choice-thumb", in: thumbSpace)
                                }
                            }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(3)
            .background(Color.primary.opacity(0.06), in: Capsule())
            .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86), value: selection)
        }
    }

    @Namespace private var thumbSpace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 选中片：浅色纯白，深色用系统分段控件同款的 systemGray4。
    private static var thumbColor: Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor.systemGray4 : UIColor.white
        })
    }

    private func select(_ value: Value) {
        guard selection != value else { return }
        BojiHaptics.selection()
        selection = value
    }
}

extension BojiPlanChoiceBar where Value == String {
    init(selection: Binding<String>, titles: [String]) {
        self.init(selection: selection, options: titles.map { ($0, $0) })
    }
}

struct BojiPlanDayField: View {
    let title: String
    @Binding var date: Date
    let earliest: Date
    @State private var showingCalendar = false

    var body: some View {
        Button { showingCalendar = true } label: {
            HStack(spacing: 7) {
                Image(systemName: "calendar")
                Text(title)
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .foregroundStyle(BojiColor.textPrimary)
            .background(BojiColor.cardSurface, in: Capsule())
            .overlay(Capsule().strokeBorder(BojiColor.listDivider, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("开始日期")
        .accessibilityValue(ClubDates.label(date, format: "yyyy年M月d日"))
        .sheet(isPresented: $showingCalendar) {
            NavigationStack {
                ScrollView {
                    DatePicker("开始日期", selection: $date, in: earliest..., displayedComponents: .date)
                        .datePickerStyle(.graphical)
                        .tint(BojiColor.inkPrimary)
                        .padding(16)
                }
                .background(Color.appBackground)
                .navigationTitle("开始日期")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { showingCalendar = false }
                    }
                }
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }
}


// MARK: - v18.5：默认封面三套（计划封面 / 训练包封面共用）
//
// v18.4 的「巨数 / 拼块 / 节拍」底色和撞色是同一套，三张摆在一起看不出区别。现在三套是三种完全不同的材质：
//   · 巨数（number）：保留。低饱和底色 + 强调色几何形 + 右下角出血的大数字，瑞士海报感。
//   · 质感（glass）：iOS 质感。低饱和同色相渐变 + 右上一圈细圆环 + 排版（小字 / 大标题 / 发丝线 / 数据 / 一周 7 段细线），不放框、不放图标。
//   · 小票（receipt）：木质台面上压着一张热敏小票：锯齿边、等宽字、虚线分隔、逐行明细、TOTAL、条形码。
//     台面是程序画的木纹（橡木 / 枫木 / 胡桃三种，按编号取）。
// 右上角固定一枚类型标识：计划封面「计划包」、训练包封面「训练包」，三套各有和材质相配的样子；小尺寸时缩成「计划 / 训练」两个字。

enum BojiTypeCoverLayout: Equatable {
    case number
    case glass
    case receipt
}

/// 封面属于哪一类内容——决定右上角的标识。
enum BojiCoverKind: Equatable {
    case plan
    case pack

    var label: String { self == .plan ? "计划包" : "训练包" }
    var short: String { self == .plan ? "计划" : "训练" }
    var symbol: String { self == .plan ? "calendar" : "dumbbell.fill" }
}

/// 小票上的一行明细。
struct BojiCoverLine: Equatable {
    let label: String
    let value: String
}

struct BojiTypeCoverTone: Equatable {
    let ground: Color
    let ink: Color
    let muted: Color
    var accent: Color = Color(red: 0.96, green: 0.42, blue: 0.18)
    var accent2: Color = Color(red: 0.93, green: 0.88, blue: 0.78)

    /// v18.6：全部压到低饱和——底色、强调色都是「灰过一遍」的颜色，几张放一起不打架。
    static let all: [BojiTypeCoverTone] = [
        // 墨黑 · 陶土 / 米白
        BojiTypeCoverTone(ground: Color(red: 0.125, green: 0.125, blue: 0.135), ink: Color(red: 0.95, green: 0.94, blue: 0.91), muted: Color.white.opacity(0.42),
                          accent: Color(red: 0.72, green: 0.52, blue: 0.42), accent2: Color(red: 0.84, green: 0.80, blue: 0.72)),
        // 雾灰 · 石板蓝 / 灰粉
        BojiTypeCoverTone(ground: Color(red: 0.885, green: 0.882, blue: 0.875), ink: Color(red: 0.16, green: 0.16, blue: 0.18), muted: Color.black.opacity(0.36),
                          accent: Color(red: 0.52, green: 0.58, blue: 0.66), accent2: Color(red: 0.78, green: 0.64, blue: 0.60)),
        // 苔绿 · 沙 / 雾粉
        BojiTypeCoverTone(ground: Color(red: 0.330, green: 0.380, blue: 0.345), ink: Color(red: 0.94, green: 0.93, blue: 0.89), muted: Color.white.opacity(0.42),
                          accent: Color(red: 0.78, green: 0.73, blue: 0.60), accent2: Color(red: 0.80, green: 0.70, blue: 0.67)),
        // 陶红 · 深灰蓝 / 燕麦
        BojiTypeCoverTone(ground: Color(red: 0.600, green: 0.420, blue: 0.370), ink: Color(red: 0.97, green: 0.94, blue: 0.90), muted: Color.white.opacity(0.45),
                          accent: Color(red: 0.32, green: 0.34, blue: 0.40), accent2: Color(red: 0.86, green: 0.79, blue: 0.70)),
        // 燕麦 · 灰绿 / 灰陶
        BojiTypeCoverTone(ground: Color(red: 0.905, green: 0.875, blue: 0.820), ink: Color(red: 0.20, green: 0.18, blue: 0.15), muted: Color.black.opacity(0.34),
                          accent: Color(red: 0.48, green: 0.55, blue: 0.48), accent2: Color(red: 0.76, green: 0.60, blue: 0.53)),
        // 灰蓝 · 灰杏 / 雾青
        BojiTypeCoverTone(ground: Color(red: 0.235, green: 0.270, blue: 0.320), ink: Color(red: 0.93, green: 0.94, blue: 0.95), muted: Color.white.opacity(0.42),
                          accent: Color(red: 0.78, green: 0.66, blue: 0.60), accent2: Color(red: 0.62, green: 0.70, blue: 0.76))
    ]

    /// 质感封面的双色渐变：同一色相的浅 → 深，饱和度都压在很低（雾蓝 / 鼠尾草 / 陶土 / 燕麦 / 灰紫 / 石墨）。
    static let glassPairs: [(Color, Color)] = [
        (Color(red: 0.44, green: 0.45, blue: 0.47), Color(red: 0.20, green: 0.20, blue: 0.22)),   // 石墨
        (Color(red: 0.78, green: 0.81, blue: 0.85), Color(red: 0.52, green: 0.57, blue: 0.64)),   // 雾蓝
        (Color(red: 0.78, green: 0.82, blue: 0.77), Color(red: 0.50, green: 0.56, blue: 0.51)),   // 鼠尾草
        (Color(red: 0.86, green: 0.78, blue: 0.73), Color(red: 0.63, green: 0.52, blue: 0.47)),   // 陶土
        (Color(red: 0.88, green: 0.85, blue: 0.79), Color(red: 0.67, green: 0.62, blue: 0.54)),   // 燕麦
        (Color(red: 0.79, green: 0.78, blue: 0.84), Color(red: 0.54, green: 0.53, blue: 0.62))    // 灰紫
    ]

    var glass: (Color, Color) {
        let index = Self.all.firstIndex(of: self) ?? 0
        return Self.glassPairs[index % Self.glassPairs.count]
    }

    static func tone(seed: String) -> BojiTypeCoverTone {
        var h: UInt64 = 0xcbf29ce484222325
        for byte in seed.utf8 { h ^= UInt64(byte); h = h &* 0x100000001b3 }
        return all[Int(h % UInt64(all.count))]
    }

    /// 训练包按部位家族取色，让同一类训练日在列表里一眼认得出。
    static func tone(for family: BojiPackFamily) -> BojiTypeCoverTone {
        switch family {
        case .push: return all[3]
        case .pull: return all[5]
        case .legs: return all[4]
        case .core: return all[0]
        case .cardio: return all[2]
        }
    }
}

/// 封面上的几何形：0 整圆、1 半圆（平边朝下）、2 四分之一圆（圆心在左下角）。
struct BojiCoverShape: Shape {
    var kind: Int

    func path(in rect: CGRect) -> Path {
        var p = Path()
        switch kind % 3 {
        case 1:
            let r = min(rect.width / 2, rect.height)
            let c = CGPoint(x: rect.midX, y: rect.maxY)
            p.move(to: CGPoint(x: c.x - r, y: c.y))
            p.addArc(center: c, radius: r, startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
            p.closeSubpath()
        case 2:
            let r = min(rect.width, rect.height)
            let c = CGPoint(x: rect.minX, y: rect.maxY)
            p.move(to: c)
            p.addArc(center: c, radius: r, startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
            p.closeSubpath()
        default:
            p.addEllipse(in: rect)
        }
        return p
    }
}

/// 小票外形：上下两条锯齿边（撕纸口）。
struct BojiReceiptShape: Shape {
    var tooth: CGFloat = 5

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let t = max(2, tooth)
        let count = max(4, Int(rect.width / (t * 2)))
        let step = rect.width / CGFloat(count)
        p.move(to: CGPoint(x: rect.minX, y: rect.minY + t))
        for i in 0..<count {
            let x0 = rect.minX + CGFloat(i) * step
            p.addLine(to: CGPoint(x: x0 + step / 2, y: rect.minY))
            p.addLine(to: CGPoint(x: x0 + step, y: rect.minY + t))
        }
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - t))
        for i in 0..<count {
            let x0 = rect.maxX - CGFloat(i) * step
            p.addLine(to: CGPoint(x: x0 - step / 2, y: rect.maxY))
            p.addLine(to: CGPoint(x: x0 - step, y: rect.maxY - t))
        }
        p.closeSubpath()
        return p
    }
}

/// 右上角的类型标识（计划包 / 训练包），按封面材质换外观。照片封面也用它。
struct BojiCoverKindBadge: View {
    enum Look {
        case ink(ground: Color, ink: Color)
        case glass
        case kraft
        case photo
    }

    let kind: BojiCoverKind
    let look: Look
    /// 封面宽度：小于 92 时缩成两个字、不带图标。
    let coverWidth: CGFloat

    private var tiny: Bool { coverWidth < 92 }

    var body: some View {
        let size: CGFloat = tiny ? max(7, coverWidth * 0.1) : max(9, min(12, coverWidth * 0.052))
        HStack(spacing: size * 0.3) {
            if !tiny {
                Image(systemName: kind.symbol)
                    .font(.system(size: size * 0.82, weight: .bold))
            }
            Text(tiny ? kind.short : kind.label)
                .font(.system(size: size, weight: .heavy))
                .tracking(size * 0.04)
        }
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, size * (tiny ? 0.45 : 0.65))
        .padding(.vertical, size * (tiny ? 0.18 : 0.3))
        .modifier(BojiCoverKindBadgeSurface(look: look, radius: size * 0.5))
        .accessibilityHidden(true)
    }
}

private struct BojiCoverKindBadgeSurface: ViewModifier {
    let look: BojiCoverKindBadge.Look
    let radius: CGFloat

    func body(content: Content) -> some View {
        switch look {
        case .ink(let ground, let ink):
            content
                .foregroundStyle(ground)
                .background(ink, in: Capsule())
        case .glass:
            content
                .foregroundStyle(Color.white)
                .background(Color.white.opacity(0.22), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.55), lineWidth: 0.6))
        case .kraft:
            content
                .foregroundStyle(Color(red: 0.33, green: 0.20, blue: 0.11))
                .background(Color(red: 0.96, green: 0.91, blue: 0.79), in: RoundedRectangle(cornerRadius: radius * 0.45, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: radius * 0.45, style: .continuous).strokeBorder(Color(red: 0.55, green: 0.38, blue: 0.22).opacity(0.5), lineWidth: 0.6))
                .rotationEffect(.degrees(3))
                .shadow(color: .black.opacity(0.25), radius: 1.5, y: 1)
        case .photo:
            content
                .foregroundStyle(Color.white)
                .background(Color.black.opacity(0.38), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.45), lineWidth: 0.6))
        }
    }
}

struct BojiTypeCover: View {
    let title: String
    /// 顶部一行小字（如「4 周 · 增肌」）。
    var kicker: String = ""
    /// 数字排版的大数字（如「3」）与它后面的单位（如「练/周」）。
    var bigNumber: String = ""
    var unit: String = ""
    /// 一周 7 天是否训练；为空时不画节奏。
    var days: [Bool] = []
    /// 一周 7 天每天的部位字（推 / 拉 / 腿…），休息 = nil。小票上用。
    var dayGlyphs: [String?] = []
    /// BUILD216 #8：是否为「练几休几」循环计划。为 true 时封面按循环节拍展示，不硬写「每周 X 练」或周一到周日。
    var isLoop: Bool = false
    /// 小票上的明细行。
    var lines: [BojiCoverLine] = []
    /// 质感封面「App 图标」里的 SF Symbol。
    var symbol: String = "figure.strengthtraining.traditional"
    var badge: String? = nil
    var kind: BojiCoverKind? = nil
    var layout: BojiTypeCoverLayout = .number
    var tone: BojiTypeCoverTone = BojiTypeCoverTone.all[0]
    var cornerRadius: CGFloat = BojiDS3.Radius.media
    /// 计划 / 训练包自己的稳定编号：同一类内容的两份封面构图也不一样。
    var seed: String = ""

    var body: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            let h = max(1, geo.size.height)
            let tiny = w < 92
            ZStack(alignment: .topLeading) {
                switch layout {
                case .number:
                    tone.ground
                    numberArt(w: w, h: h, tiny: tiny)
                    BojiPaperGrainLayer()
                        .opacity(0.7)
                        .frame(width: w, height: h)
                case .glass:
                    glassArt(w: w, h: h, tiny: tiny)
                case .receipt:
                    receiptArt(w: w, h: h, tiny: tiny)
                }
                if let kind {
                    kindBadge(kind, w: w)
                        .padding(tiny ? max(4, w * 0.06) : max(10, min(w, h) * 0.07))
                        .frame(width: w, height: h, alignment: .topTrailing)
                }
            }
            .frame(width: w, height: h)
            .clipped()
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((kind.map { $0.label + "封面：" } ?? "封面：") + cleanTitle)
    }

    private var cleanTitle: String {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? "训练计划" : t
    }

    /// 构图种子：只看编号和内容（周期、数字、节奏），不看名字——边打字边改名时封面不乱跳。
    private var variant: UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        let bits = days.map { $0 ? "1" : "0" }.joined()
        for byte in (seed + "|" + kicker + "|" + bigNumber + "|" + unit + "|" + bits).utf8 { h ^= UInt64(byte); h = h &* 0x100000001b3 }
        return h
    }

    private func pick(_ salt: UInt64, _ n: Int) -> Int {
        guard n > 1 else { return 0 }
        let x = (variant ^ (salt &* 0x9E3779B97F4A7C15)) &* 0xBF58476D1CE4E5B9
        return Int((x >> 29) % UInt64(n))
    }

    private var trainingDays: Int { days.filter { $0 }.count }

    @ViewBuilder
    private func kindBadge(_ kind: BojiCoverKind, w: CGFloat) -> some View {
        switch layout {
        case .number: BojiCoverKindBadge(kind: kind, look: .ink(ground: tone.ground, ink: tone.ink), coverWidth: w)
        case .glass: BojiCoverKindBadge(kind: kind, look: .glass, coverWidth: w)
        case .receipt: BojiCoverKindBadge(kind: kind, look: .kraft, coverWidth: w)
        }
    }

    // MARK: 小件

    /// 右上角类型标识（计划包 / 训练包）大约占多宽（含它离边的距离），左上小字要给它让出来。
    private func kindReserve(w: CGFloat, h: CGFloat) -> CGFloat {
        guard kind != nil else { return 0 }
        let size = max(9, min(12, w * 0.052))
        return size * 5.6 + max(10, min(w, h) * 0.07) + 6
    }

    /// 左上一行：精选 / 官方小标 + 小字。右侧留给类型标识。
    /// v18.12：原来只把宽度限成 56%，列表里的小封面（约 108pt 宽）上，标识照样压在「官方 8 周 三分化」「约 37 分钟」上面。
    /// 现在按标识实际宽度让位：放不下就不放小字（这些信息封面下面那行已经写了），精选 / 官方小标放得下才放。
    @ViewBuilder
    private func kickerRow(w: CGFloat, h: CGFloat, pad: CGFloat, color: Color) -> some View {
        let avail = w - pad - kindReserve(w: w, h: h)
        let showKicker = !kicker.isEmpty && (kind == nil || avail >= 70)
        let showBadge = (badge?.isEmpty == false) && (kind == nil || avail >= 28)
        HStack(alignment: .center, spacing: 6) {
            if showBadge, let badge {
                Text(badge)
                    .font(.system(size: max(8, min(10, w * 0.046)), weight: .heavy))
                    .foregroundStyle(color)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .overlay(Capsule().strokeBorder(color, lineWidth: 0.8))
                    .fixedSize()
            }
            if showKicker {
                Text(kicker)
                    .font(.system(size: max(9, min(12, w * 0.055)), weight: .bold))
                    .tracking(0.6)
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        }
        .frame(width: max(0, kind == nil ? w - pad * 2 : avail), alignment: .leading)
        .frame(height: max(14, min(20, w * 0.075)), alignment: .leading)
    }

    /// 巨数旁边的小标签：数字 + 单位写在一起（原来只写「个动作」「练/周」，和大数字分开看就不知道说的是什么）。
    private var unitPillText: String {
        guard !unit.isEmpty else { return "" }
        let isNumber = !bigNumber.isEmpty && bigNumber.allSatisfy(\.isNumber)
        return isNumber ? "\(bigNumber) \(unit)" : unit
    }

    private func dotRow(dot: CGFloat) -> some View {
        let count = isLoop ? max(1, min(days.count, 8)) : 7
        return HStack(spacing: max(2, dot * 0.5)) {
            ForEach(0..<count, id: \.self) { i in
                let on = days.indices.contains(i) && days[i]
                Circle()
                    .fill(on ? tone.ink : tone.muted.opacity(0.5))
                    .frame(width: on ? dot : dot * 0.45, height: on ? dot : dot * 0.45)
                    .frame(width: dot, height: dot)
            }
        }
    }

    // MARK: 巨数：巨数出血 + 强调色几何形

    private func numberArt(w: CGFloat, h: CGFloat, tiny: Bool) -> some View {
        let pad = tiny ? max(6, w * 0.09) : max(12, min(w, h) * 0.085)
        let digits = max(1, bigNumber.count)
        let numSize = min(h * 0.8, w * (digits <= 1 ? 0.98 : (digits == 2 ? 0.7 : 0.5)))
        let shapeD = w * 0.78
        let kindShape = pick(1, 3)
        let corner = pick(2, 2)
        return ZStack(alignment: .topLeading) {
            BojiCoverShape(kind: kindShape)
                .fill(tone.accent)
                .frame(width: shapeD, height: shapeD)
                .rotationEffect(.degrees(kindShape == 0 ? 0 : (corner == 0 ? 0 : 90)))
                .position(x: corner == 0 ? w * 0.80 : w * 0.22, y: h * 0.22)
            // 第二强调色：一枚小圆点压在几何形边上，像海报上的定位标记。
            Circle()
                .fill(tone.accent2)
                .frame(width: w * 0.12, height: w * 0.12)
                .position(x: corner == 0 ? w * 0.48 : w * 0.54, y: h * 0.42)
            Text(bigNumber.isEmpty ? "—" : bigNumber)
                .font(.system(size: numSize, weight: .black).monospacedDigit())
                .tracking(-numSize * 0.07)
                .foregroundStyle(tone.ink)
                .lineLimit(1)
                .fixedSize()
                .frame(width: w, height: h, alignment: .bottomTrailing)
                // v18.12：出血收小一点（0.30 → 0.16），小封面上也认得出是几，不再只剩半个色块。
                .offset(x: numSize * 0.06, y: numSize * 0.16)
            if !tiny {
                VStack(alignment: .leading, spacing: 0) {
                    kickerRow(w: w, h: h, pad: pad, color: tone.muted)
                    Text(cleanTitle)
                        .font(.system(size: max(13, min(24, w * 0.115)), weight: .heavy))
                        .tracking(-0.3)
                        .foregroundStyle(tone.ink)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: w * 0.74, alignment: .leading)
                        .padding(.top, max(4, h * 0.02))
                    if !unitPillText.isEmpty {
                        Text(unitPillText)
                            .font(.system(size: max(9, min(12, w * 0.056)), weight: .heavy))
                            .foregroundStyle(tone.ground)
                            .lineLimit(1)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(tone.ink, in: Capsule())
                            .padding(.top, max(5, h * 0.025))
                    }
                    if !days.isEmpty {
                        dotRow(dot: max(4, min(8, w * 0.038)))
                            .padding(.top, max(5, h * 0.025))
                    }
                    Spacer(minLength: 0)
                }
                .padding(pad)
                .frame(width: w, height: h, alignment: .topLeading)
            }
        }
        .frame(width: w, height: h)
    }

    // MARK: 质感：iOS 渐变 + App 图标 + 细圆环 + 磨砂玻璃面板

    /// 圆环进度：循环计划 = 循环训练日 / 循环总天数；周计划 = 每周练几天 / 7；训练包 = 动作数 / 10。
    private var ringProgress: Double {
        if !days.isEmpty {
            let denom = isLoop ? max(1, days.count) : 7
            return Double(trainingDays) / Double(denom)
        }
        if let n = Int(bigNumber) { return min(1, Double(n) / 10) }
        return 0.62
    }

    private func glassArt(w: CGFloat, h: CGFloat, tiny: Bool) -> some View {
        // v18.7：去掉玻璃面板和图标方块，只留低饱和渐变 + 右上细圆环 + 排版。
        // 读法参考 iOS 大标题：左上一行小字（字距放开）→ 画面下部一个大标题（紧字距）→ 一根短发丝线 → 一行数据 → 一周/循环节拍细线。
        let pair = tone.glass
        let pad = tiny ? max(6, w * 0.09) : max(14, min(w, h) * 0.09)
        let titleSize = tiny ? max(10, w * 0.17) : max(16, min(30, w * 0.13))
        let meta: String = {
            if !days.isEmpty {
                if isLoop, let rhythm = lines.first(where: { $0.label == "节奏" })?.value, !rhythm.isEmpty {
                    let span = lines.first(where: { $0.label == "周期" })?.value ?? ""
                    return span.isEmpty ? rhythm : "\(rhythm)  \(span)"
                }
                return "每周 \(trainingDays) 练"
            }
            // 训练包：动作数 + 时长写在一行；部位只放在左上小字里，避免和右上角标识挤在一起。
            let count = bigNumber.isEmpty ? "" : (unit.isEmpty ? bigNumber : "\(bigNumber) \(unit)")
            let time = lines.first { $0.label == "时长" }?.value ?? ""
            return [count, time].filter { !$0.isEmpty }.joined(separator: "  ")
        }()
        return ZStack(alignment: .topLeading) {
            LinearGradient(colors: [pair.0, pair.1], startPoint: .top, endPoint: .bottom)
            // 一层很淡的斜向顶光，让渐变有一点「玻璃」的通透感
            LinearGradient(colors: [Color.white.opacity(0.16), Color.white.opacity(0)], startPoint: .topLeading, endPoint: .center)

            if !tiny {
                // 细圆环：发丝粗细、半透明白、不发光；计划 = 每周练几天 / 7，训练包 = 动作数 / 10。
                let ringD = w * 0.40
                let ringW = max(2, w * 0.022)
                ZStack {
                    Circle().stroke(Color.white.opacity(0.14), lineWidth: ringW)
                    Circle()
                        .trim(from: 0, to: max(0.04, ringProgress))
                        .stroke(Color.white.opacity(0.62), style: StrokeStyle(lineWidth: ringW, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .frame(width: ringD, height: ringD)
                .position(x: w - pad - ringD / 2, y: pad + w * 0.15 + ringD / 2)
                .accessibilityHidden(true)
            }

            VStack(alignment: .leading, spacing: 0) {
                if !tiny {
                    kickerRow(w: w, h: h, pad: pad, color: Color.white.opacity(0.75))
                }
                Spacer(minLength: 0)
                Text(cleanTitle)
                    .font(.system(size: titleSize, weight: .semibold))
                    .tracking(-titleSize * 0.03)
                    .lineSpacing(-titleSize * 0.08)
                    .foregroundStyle(Color.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                    .fixedSize(horizontal: false, vertical: true)
                if !tiny {
                    Rectangle()
                        .fill(Color.white.opacity(0.45))
                        .frame(width: w * 0.12, height: max(0.5, w * 0.004))
                        .padding(.top, max(8, h * 0.035))
                    HStack(alignment: .firstTextBaseline) {
                        if !meta.isEmpty {
                            Text(meta)
                                .font(.system(size: max(10, min(13, w * 0.058)), weight: .regular).monospacedDigit())
                                .foregroundStyle(Color.white.opacity(0.8))
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.top, max(6, h * 0.025))
                    if !days.isEmpty {
                        let barCount = isLoop ? max(1, min(days.count, 8)) : 7
                        HStack(spacing: max(3, w * 0.018)) {
                            ForEach(0..<barCount, id: \.self) { i in
                                let on = days.indices.contains(i) && days[i]
                                Capsule()
                                    .fill(Color.white.opacity(on ? 0.78 : 0.2))
                                    .frame(height: max(1.5, w * 0.009))
                            }
                        }
                        .padding(.top, max(6, h * 0.025))
                    }
                }
            }
            .padding(pad)
            .frame(width: w, height: h, alignment: .topLeading)
        }
        .frame(width: w, height: h)
    }

    // MARK: 小票：木纹台面 + 热敏小票

    private static let woods: [(light: (Double, Double, Double), dark: (Double, Double, Double))] = [
        ((0.78, 0.58, 0.38), (0.62, 0.43, 0.26)),   // 橡木
        ((0.90, 0.76, 0.56), (0.78, 0.62, 0.42)),   // 枫木
        ((0.47, 0.32, 0.22), (0.33, 0.21, 0.14))    // 胡桃
    ]

    private func woodColor(_ c: (Double, Double, Double), _ k: Double = 1) -> Color {
        Color(red: c.0 * k, green: c.1 * k, blue: c.2 * k)
    }

    private func woodArt(w: CGFloat, h: CGFloat) -> some View {
        let wood = Self.woods[pick(30, Self.woods.count)]
        let phase = Double(pick(31, 100)) / 100.0 * .pi * 2.0
        let knotXFrac = CGFloat(0.15 + 0.7 * Double(pick(32, 10)) / 10.0)
        let knotYFrac = CGFloat(0.70 + 0.2 * Double(pick(33, 10)) / 10.0)
        let lightColor = woodColor(wood.light)
        let darkColor = woodColor(wood.dark)
        let grainColor = woodColor(wood.dark, 0.72)
        let knotColor = woodColor(wood.dark, 0.60)
        return Canvas { ctx, size in
            drawWoodSurface(
                ctx: &ctx,
                size: size,
                lightColor: lightColor,
                darkColor: darkColor,
                grainColor: grainColor,
                knotColor: knotColor,
                phase: phase,
                knotXFrac: knotXFrac,
                knotYFrac: knotYFrac
            )
        }
        .frame(width: w, height: h)
    }

    private func drawWoodSurface(
        ctx: inout GraphicsContext,
        size: CGSize,
        lightColor: Color,
        darkColor: Color,
        grainColor: Color,
        knotColor: Color,
        phase: Double,
        knotXFrac: CGFloat,
        knotYFrac: CGFloat
    ) {
        let rect = CGRect(origin: .zero, size: size)
        let bgGrad = Gradient(colors: [lightColor, darkColor])
        ctx.fill(Path(rect), with: .linearGradient(bgGrad, startPoint: .zero, endPoint: CGPoint(x: size.width, y: size.height)))

        // 木纹：一组横向缓慢起伏的细线，深浅不一
        let spacing: CGFloat = max(2.2, size.height / 70.0)
        let maxY: CGFloat = size.height + spacing * 2.0
        let widthDouble = max(1.0, Double(size.width))
        var y: CGFloat = -spacing * 2.0
        var index = 0
        while y < maxY {
            let idxD = Double(index)
            let amp: CGFloat = size.height * 0.012 * CGFloat(1.0 + sin(idxD * 0.7 + phase))
            var line = Path()
            let steps = 24
            for s in 0...steps {
                let x: CGFloat = size.width * CGFloat(s) / CGFloat(steps)
                let xD = Double(x)
                let wave1 = sin((xD / widthDouble) * .pi * 2.2 + phase + idxD * 0.13)
                let wave2 = sin(xD * 0.09 + idxD)
                let yy: CGFloat = y + amp * CGFloat(wave1) + CGFloat(wave2) * 0.6
                if s == 0 {
                    line.move(to: CGPoint(x: x, y: yy))
                } else {
                    line.addLine(to: CGPoint(x: x, y: yy))
                }
            }
            let rawN = sin(idxD * 12.9898 + phase) * 43758.5453
            let r = rawN - rawN.rounded(.down)
            let alpha = 0.10 + r * 0.30
            let lineW: CGFloat = CGFloat(0.5 + r * 1.1)
            ctx.stroke(line, with: .color(grainColor.opacity(alpha)), lineWidth: lineW)
            y += spacing * CGFloat(0.7 + r * 0.8)
            index += 1
        }

        // 一个树结
        let kx: CGFloat = size.width * knotXFrac
        let ky: CGFloat = size.height * knotYFrac
        for ring in 0..<5 {
            let rw: CGFloat = size.width * (0.05 + CGFloat(ring) * 0.025)
            let rh: CGFloat = rw * 0.38
            let ellipse = CGRect(x: kx - rw, y: ky - rh, width: rw * 2.0, height: rh * 2.0)
            let ringAlpha = 0.35 - Double(ring) * 0.05
            ctx.stroke(Path(ellipseIn: ellipse), with: .color(knotColor.opacity(ringAlpha)), lineWidth: 0.9)
        }

        // 边缘压暗一点，像打了光
        let vignette = Gradient(colors: [Color.clear, Color.black.opacity(0.22)])
        let center = CGPoint(x: size.width * 0.45, y: size.height * 0.35)
        ctx.fill(
            Path(rect),
            with: .radialGradient(vignette, center: center, startRadius: size.width * 0.2, endRadius: size.width * 0.95)
        )
    }

    private static let paper = Color(red: 0.985, green: 0.975, blue: 0.948)
    private static let thermalInk = Color(red: 0.16, green: 0.14, blue: 0.12)

    private var receiptNumber: String { String(format: "%04d", 1 + pick(40, 9998)) }

    private func dashed(_ u: CGFloat) -> some View {
        Line()
            .stroke(Self.thermalInk.opacity(0.45), style: StrokeStyle(lineWidth: max(0.6, u * 0.09), dash: [u * 0.35, u * 0.3]))
            .frame(height: 1)
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            var p = Path()
            p.move(to: CGPoint(x: rect.minX, y: rect.midY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            return p
        }
    }

    private func barcode(_ u: CGFloat) -> some View {
        let bars: [CGFloat] = (0..<34).map { CGFloat(1 + pick(UInt64(60 + $0), 3)) }
        return Canvas { ctx, size in
            let total = bars.reduce(0, +) * 1.6
            let unitW = size.width / total
            var x: CGFloat = 0
            for (i, b) in bars.enumerated() {
                let bw = b * unitW
                if i % 2 == 0 { ctx.fill(Path(CGRect(x: x, y: 0, width: bw, height: size.height)), with: .color(Self.thermalInk)) }
                x += bw * 1.6
            }
        }
        .frame(height: u * 1.7)
    }

    /// 小票正文（普通尺寸）。
    private func receiptDetails(u: CGFloat) -> some View {
        let mono: (CGFloat, Font.Weight) -> Font = { .system(size: $0, weight: $1, design: .monospaced) }
        let ink = Self.thermalInk
        return VStack(alignment: .leading, spacing: u * 0.42) {
            VStack(spacing: u * 0.15) {
                Text("BOJI CLUB")
                    .font(mono(u * 1.15, .heavy))
                    .tracking(u * 0.18)
                Text((kind == .plan ? "PLAN" : "PACK") + "  No." + receiptNumber)
                    .font(mono(u * 0.6, .medium))
                    .foregroundStyle(ink.opacity(0.6))
            }
            .frame(maxWidth: .infinity)
            dashed(u)
            Text(cleanTitle)
                .font(.system(size: u * 1.3, weight: .heavy))
                .lineLimit(2)
                .minimumScaleFactor(0.7)
            if !kicker.isEmpty {
                Text(kicker)
                    .font(mono(u * 0.66, .medium))
                    .foregroundStyle(ink.opacity(0.62))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            dashed(u)
            ForEach(Array(lines.prefix(4).enumerated()), id: \.offset) { _, line in
                HStack(spacing: u * 0.3) {
                    Text(line.label)
                        .font(mono(u * 0.72, .regular))
                        .foregroundStyle(ink.opacity(0.72))
                    Spacer(minLength: u * 0.3)
                    Text(line.value)
                        .font(mono(u * 0.72, .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
            }
            if !days.isEmpty {
                let slotCount = isLoop ? max(1, min(days.count, 7)) : 7
                HStack(spacing: u * 0.22) {
                    ForEach(0..<slotCount, id: \.self) { i in
                        let on = days.indices.contains(i) && days[i]
                        let glyph = dayGlyphs.indices.contains(i) ? (dayGlyphs[i] ?? "") : ""
                        VStack(spacing: u * 0.15) {
                            Text(isLoop ? "D\(i + 1)" : ["一", "二", "三", "四", "五", "六", "日"][i])
                                .font(.system(size: u * 0.55, weight: .medium))
                                .foregroundStyle(ink.opacity(0.55))
                            ZStack {
                                RoundedRectangle(cornerRadius: u * 0.15, style: .continuous)
                                    .fill(on ? ink : Color.clear)
                                RoundedRectangle(cornerRadius: u * 0.15, style: .continuous)
                                    .strokeBorder(ink.opacity(on ? 0 : 0.35), lineWidth: max(0.5, u * 0.08))
                                if on {
                                    Text(glyph.isEmpty ? "练" : glyph)
                                        .font(.system(size: u * 0.62, weight: .heavy))
                                        .foregroundStyle(Self.paper)
                                }
                            }
                            .frame(height: u * 1.15)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .padding(.top, u * 0.1)
            }
            dashed(u)
            if !bigNumber.isEmpty {
                HStack(alignment: .firstTextBaseline) {
                    Text("TOTAL")
                        .font(mono(u * 0.85, .heavy))
                    Spacer(minLength: u * 0.3)
                    Text(bigNumber)
                        .font(mono(u * 1.5, .heavy))
                    Text(unit)
                        .font(.system(size: u * 0.66, weight: .semibold))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            barcode(u)
            Text("练完再来  THANK YOU")
                .font(mono(u * 0.55, .medium))
                .foregroundStyle(ink.opacity(0.55))
                .frame(maxWidth: .infinity)
        }
        .foregroundStyle(ink)
        .padding(.horizontal, u * 1.05)
        .padding(.top, u * 1.3)
        .padding(.bottom, u * 1.2)
    }

    private func receiptArt(w: CGFloat, h: CGFloat, tiny: Bool) -> some View {
        let rw = w * (tiny ? 0.72 : 0.76)
        let rh = h * (tiny ? 0.78 : 0.84)
        let u = rw / 15
        let tilt = Double(pick(41, 7)) - 3
        let mono: (CGFloat, Font.Weight) -> Font = { .system(size: $0, weight: $1, design: .monospaced) }
        let ink = Self.thermalInk
        return ZStack(alignment: .topLeading) {
            woodArt(w: w, h: h)
            ZStack(alignment: .top) {
                LinearGradient(colors: [Self.paper, Color(red: 0.955, green: 0.94, blue: 0.905)], startPoint: .top, endPoint: .bottom)
                if tiny {
                    VStack(spacing: u * 0.7) {
                        Text("BOJI")
                            .font(mono(u * 2.0, .heavy))
                            .foregroundStyle(ink)
                        ForEach(0..<3, id: \.self) { i in
                            Capsule().fill(ink.opacity(0.28)).frame(width: rw * (i == 1 ? 0.5 : 0.7), height: u * 0.6)
                        }
                        Spacer(minLength: 0)
                        barcode(u * 1.3)
                    }
                    .padding(.horizontal, u * 1.4)
                    .padding(.vertical, u * 2.0)
                } else {
                    receiptDetails(u: u)
                }
            }
            .frame(width: rw, height: rh)
            .clipShape(BojiReceiptShape(tooth: max(2, u * 0.42)))
            .shadow(color: .black.opacity(0.32), radius: u * 0.7, x: u * 0.15, y: u * 0.45)
            .rotationEffect(.degrees(tilt))
            .position(x: w / 2, y: h * (tiny ? 0.52 : 0.535))
        }
        .frame(width: w, height: h)
    }
}


// MARK: - v18：左滑露出操作按钮的行（自绘卡片里用；原生 List 用系统 swipeActions）

/// 用法：`BojiSwipeActionRow(title: "重置", symbol: "arrow.counterclockwise") { … } content: { 行内容 }`。
/// 只有横向拖动占优时才跟手，上下滚动不受影响；左滑过半吸住露出按钮，滑到底直接执行。
struct BojiSwipeActionRow<Content: View>: View {
    let title: String
    let symbol: String
    var tint: Color = BojiSemantic.danger
    let action: () -> Void
    @ViewBuilder var content: () -> Content

    @State private var offset: CGFloat = 0
    @State private var settled: CGFloat = 0
    @State private var tracking = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var reveal: CGFloat { 84 }

    var body: some View {
        ZStack(alignment: .trailing) {
            Button {
                fire()
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: symbol)
                        .font(.system(size: 15, weight: .semibold))
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(.white)
                .frame(width: max(reveal, -offset))
                .frame(maxHeight: .infinity)
                .background(tint)
            }
            .buttonStyle(.plain)
            .opacity(offset < -1 ? 1 : 0)
            .accessibilityHidden(true)

            content()
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(BojiColor.cardSurface)
                .offset(x: offset)
                .overlay {
                    // 打开状态下点一下行本身 = 收起。
                    if settled < 0 {
                        Color.clear
                            .contentShape(Rectangle())
                            .offset(x: offset)
                            .onTapGesture { close() }
                    }
                }
        }
        .clipped()
        .simultaneousGesture(
            DragGesture(minimumDistance: 14, coordinateSpace: .local)
                .onChanged { value in
                    if !tracking {
                        guard abs(value.translation.width) > abs(value.translation.height) * 1.4 else { return }
                        tracking = true
                    }
                    let next = settled + value.translation.width
                    offset = min(0, next < -reveal * 2 ? -reveal * 2 + (next + reveal * 2) * 0.2 : next)
                }
                .onEnded { value in
                    defer { tracking = false }
                    guard tracking else { return }
                    let projected = settled + value.predictedEndTranslation.width
                    if projected < -reveal * 2.6 {
                        fire()
                    } else {
                        let target: CGFloat = projected < -reveal / 2 ? -reveal : 0
                        if target != settled { BojiHaptics.selection() }
                        withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.32, dampingFraction: 0.86)) {
                            offset = target
                        }
                        settled = target
                    }
                }
        )
        .accessibilityAction(named: title) { action() }
    }

    private func close() {
        withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.3, dampingFraction: 0.9)) { offset = 0 }
        settled = 0
    }

    private func fire() {
        BojiHaptics.tick()
        close()
        action()
    }
}

// MARK: - 薄肌标志性品牌视觉底座：全屏冷灰蓝动态马赛克光阵 × iOS 原生液态玻璃

/// 薄肌全 App 共享的动态像素光阵主题。
enum BojiMosaicMode: Hashable {
    case brandB
    case strength
    case cardio
    case packs
    case ai
    case heartbeat
    case countdown(Int)
    case celebration
}

/// 铺满页面或嵌于卡片的薄肌品牌四阶冷灰蓝动态马赛克光阵：
/// - 统一 30fps `Canvas` 渲染，自动响应 `reduceMotion`、`scenePhase` 与 `paused`；
/// - 支持全屏沉浸舞台（开始训练 / 选有氧 / 倒计时）与紧凑卡片舞台（AI 报告生成剧场 / 空状态）。
struct BojiBrandMosaicStage: View {
    let mode: BojiMosaicMode
    var appeared: Bool = true
    var paused: Bool = false
    var forceDark: Bool = false
    var transparentBase: Bool = false
    var compact: Bool = false
    var focalYFraction: Double = 0.245

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase

    private var isDark: Bool { forceDark || colorScheme == .dark }
    private var isPaused: Bool { reduceMotion || paused || scenePhase != .active }

    var body: some View {
        let dark = isDark
        let base = dark ? Color.appBackground : Color(uiColor: .systemBackground)

        ZStack {
            if !transparentBase {
                base
            }

            // 底层冷灰蓝画廊氛围光晕
            RadialGradient(
                colors: mode == .celebration
                    ? [
                        BojiColor.prGoldLight.opacity(dark ? 0.24 : 0.18),
                        BojiColor.logoRibbon.opacity(dark ? 0.14 : 0.10),
                        Color.clear
                    ]
                    : [
                        BojiColor.logoRibbon.opacity(dark ? (compact ? 0.20 : 0.24) : (compact ? 0.12 : 0.16)),
                        BojiColor.logoBowl.opacity(dark ? 0.12 : 0.08),
                        Color.clear
                    ],
                center: UnitPoint(x: 0.5, y: compact ? 0.45 : focalYFraction),
                startRadius: compact ? 8 : 16,
                endRadius: compact ? 220 : 420
            )
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: mode)

            TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: isPaused)) { context in
                mosaicCanvas(time: isPaused ? 1.6 : context.date.timeIntervalSinceReferenceDate)
            }
            .id(mode)
            .transition(.opacity)
            .opacity(appeared || reduceMotion ? 1.0 : 0.0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.45), value: appeared)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.28), value: mode)

            if !compact && !transparentBase {
                // 上顶安全区与底缘柔光过渡，保证顶栏与玻璃控件通透不杂乱
                LinearGradient(
                    stops: [
                        .init(color: base.opacity(dark ? 0.62 : 0.72), location: 0.0),
                        .init(color: Color.clear, location: 0.14),
                        .init(color: Color.clear, location: 0.52),
                        .init(color: base.opacity(dark ? 0.24 : 0.26), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func mosaicCanvas(time: TimeInterval) -> some View {
        let dark = isDark
        let cap = mode == .celebration ? BojiColor.prGoldDeep : BojiColor.logoCap
        let ribbon = mode == .celebration ? BojiColor.prGoldLight : BojiColor.logoRibbon
        let bowl = BojiColor.logoBowl
        let stem = BojiColor.logoStem
        let activeMode = mode
        let isCompact = compact
        let focalY = isCompact ? 0.46 : focalYFraction

        return Canvas { context, size in
            guard size.width > 0, size.height > 0 else { return }
            let tile: CGFloat = isCompact ? 11 : 14
            let gap: CGFloat = isCompact ? 5 : 6
            let pitch = tile + gap
            let cols = max(isCompact ? 11 : 15, Int(ceil(size.width / pitch)) + 1)
            let rows = max(isCompact ? 7 : 24, Int(ceil(size.height / pitch)) + 1)
            let gridW = CGFloat(cols) * tile + CGFloat(cols - 1) * gap
            let gridH = CGFloat(rows) * tile + CGFloat(rows - 1) * gap
            let originX = (size.width - gridW) / 2
            let originY = (size.height - gridH) / 2

            let focalRow = Double(rows) * focalY
            let focalCol = Double(cols - 1) * 0.5
            let corner: CGFloat = isCompact ? 2.5 : 3.5
            let inset: CGFloat = isCompact ? 2.5 : 3.5

            // 按 5 个色阶分桶合并为 5 次 Path 绘制（替代逐格 500+ 次 context.fill），CPU/GPU 消耗降低约 10 倍。
            var pathCap = Path()
            var pathRibbon = Path()
            var pathBowl = Path()
            var pathStem = Path()
            var pathGlint = Path()

            for r in 0..<rows {
                let yNorm = Double(r) / Double(max(1, rows - 1))
                let verticalGate: Double = {
                    if isCompact { return 0.90 }
                    if case .countdown = activeMode { return 0.92 }
                    if yNorm < 0.06 { return yNorm / 0.06 * 0.45 }
                    if yNorm > 0.50 { return max(0.46, 1.0 - (yNorm - 0.50) * 0.85) }
                    return 1.0
                }()
                let yPos = originY + CGFloat(r) * pitch

                for c in 0..<cols {
                    let level = Self.cellIntensity(
                        mode: activeMode,
                        col: c, row: r,
                        cols: cols, rows: rows,
                        focalCol: focalCol, focalRow: focalRow,
                        t: time
                    ) * verticalGate
                    if level <= 0.11 { continue }

                    let rect = CGRect(
                        x: originX + CGFloat(c) * pitch,
                        y: yPos,
                        width: tile,
                        height: tile
                    )
                    if level > 0.86 {
                        pathCap.addRoundedRect(in: rect, cornerSize: CGSize(width: corner, height: corner), style: .continuous)
                        if level > 0.90 {
                            let inner = rect.insetBy(dx: inset, dy: inset)
                            pathGlint.addRoundedRect(in: inner, cornerSize: CGSize(width: 1.5, height: 1.5), style: .continuous)
                        }
                    } else if level > 0.58 {
                        pathRibbon.addRoundedRect(in: rect, cornerSize: CGSize(width: corner, height: corner), style: .continuous)
                    } else if level > 0.30 {
                        pathBowl.addRoundedRect(in: rect, cornerSize: CGSize(width: corner, height: corner), style: .continuous)
                    } else {
                        pathStem.addRoundedRect(in: rect, cornerSize: CGSize(width: corner, height: corner), style: .continuous)
                    }
                }
            }

            if !pathStem.isEmpty { context.fill(pathStem, with: .color(stem.opacity(dark ? 0.24 : 0.34))) }
            if !pathBowl.isEmpty { context.fill(pathBowl, with: .color(bowl.opacity(dark ? 0.64 : 0.66))) }
            if !pathRibbon.isEmpty { context.fill(pathRibbon, with: .color(ribbon.opacity(dark ? 0.86 : 0.82))) }
            if !pathCap.isEmpty { context.fill(pathCap, with: .color(cap.opacity(dark ? 0.96 : 0.92))) }
            if !pathGlint.isEmpty { context.fill(pathGlint, with: .color(Color.white.opacity(dark ? 0.34 : 0.42))) }
        }
    }

    private static func cellIntensity(mode: BojiMosaicMode, col: Int, row: Int, cols: Int, rows: Int,
                                      focalCol: Double, focalRow: Double, t: TimeInterval) -> Double {
        let dx = Double(col) - focalCol
        let dy = Double(row) - focalRow
        let dist = hypot(dx, dy)

        let ambient = (0.5 + 0.5 * sin(Double(col) * 0.24 + Double(row) * 0.16 - t * 1.45)) * 0.28
            + (0.5 + 0.5 * cos(Double(col) * 0.15 - Double(row) * 0.22 + t * 0.95)) * 0.14

        switch mode {
        case .brandB:
            let bx = Int(round(dx)) + 3
            let by = Int(round(dy)) + 4
            let isB: Bool = {
                guard (0...6).contains(bx), (0...8).contains(by) else { return false }
                if bx == 0 || bx == 1 { return true }
                if by == 0 || by == 4 || by == 8 { return bx <= 5 }
                if by == 1 || by == 2 || by == 3 { return bx == 5 || bx == 6 }
                if by == 5 || by == 6 || by == 7 { return bx == 5 || bx == 6 }
                return false
            }()
            let aurora = 0.5 + 0.5 * sin((dx * 0.38 + dy * 0.32) - t * 2.6)
            if isB { return aurora > 0.35 ? 0.96 : 0.72 }
            let halo = max(0.0, 1.0 - dist / 14.0) * (0.32 + 0.45 * aurora)
            return max(ambient, halo)

        case .strength:
            let pulse = 0.5 + 0.5 * sin(t * 2.5)
            let ax = abs(dx)
            let ay = abs(dy)
            let isInnerPlate = (ax >= 3.4 && ax <= 5.6) && ay <= 3.6
            let isOuterPlate = (ax > 5.6 && ax <= 7.2) && ay <= 2.4
            let isBar = ay <= 0.75 && ax <= 8.4
            if isInnerPlate {
                return (dy < 0 && pulse > 0.5) || (dy >= 0 && pulse <= 0.5) ? 0.96 : 0.80
            }
            if isOuterPlate { return 0.62 + 0.32 * pulse }
            if isBar { return 0.52 + 0.22 * (1.0 - ax / 8.5) }
            let shock = 0.5 + 0.5 * sin(dist * 0.65 - t * 3.1)
            let ripple = shock * max(0.18, 1.0 - dist / 22.0) * 0.64
            return max(ambient, ripple)

        case .cardio:
            let laneWave = 0.5 + 0.5 * sin(Double(col) * 0.42 - t * 4.8 + abs(dy) * 0.48)
            let coreBelt = max(0.0, 1.0 - abs(dy) / 6.2)
            let head1 = (t * 9.5).truncatingRemainder(dividingBy: Double(cols + 8)) - 4.0
            let head2 = (t * 9.5 + Double(cols + 8) * 0.5).truncatingRemainder(dividingBy: Double(cols + 8)) - 4.0
            let t1 = head1 - Double(col)
            let t2 = head2 - Double(col)
            var energy = max(ambient, laneWave * coreBelt * 0.82)
            if t1 >= 0 && t1 < 5.5 && abs(dy + 1.2) <= 1.7 {
                energy = max(energy, t1 < 1.5 ? 0.96 : (t1 < 3.2 ? 0.74 : 0.44))
            }
            if t2 >= 0 && t2 < 5.0 && abs(dy - 1.8) <= 1.6 {
                energy = max(energy, t2 < 1.4 ? 0.94 : (t2 < 3.0 ? 0.68 : 0.40))
            }
            return energy

        case .packs:
            let activeBlock = Int((t * 1.15).truncatingRemainder(dividingBy: 3.0))
            let pillar: Int? = {
                if dx >= -6.6 && dx <= -3.4 && dy >= -2.5 && dy <= 3.5 { return 0 }
                if dx >= -1.6 && dx <= 1.6 && dy >= -3.8 && dy <= 3.5 { return 1 }
                if dx >= 3.4 && dx <= 6.6 && dy >= -2.0 && dy <= 3.5 { return 2 }
                return nil
            }()
            if let p = pillar {
                let sweep = 0.5 + 0.5 * sin(dy * 0.7 - t * 3.2)
                if p == activeBlock { return sweep > 0.45 ? 0.96 : 0.76 }
                return 0.42 + 0.16 * sweep
            }
            let cascade = (0.5 + 0.5 * sin(Double(row) * 0.35 - t * 2.4 + abs(dx) * 0.25)) * 0.48
            return max(ambient, cascade * max(0.22, 1.0 - dist / 24.0))

        case .ai:
            let ring = 0.5 + 0.5 * sin(dist * 0.78 - t * 3.0)
            let shimmer = 0.5 + 0.5 * cos((dx * 0.32 - dy * 0.28) + t * 2.1)
            let fade = max(0.24, 1.0 - dist / 22.0)
            if dist < 1.6 { return 0.96 }
            var orbGlow = 0.0
            for k in 0..<3 {
                let angle = t * 1.35 + Double(k) * (2.0 * .pi / 3.0)
                let ox = cos(angle) * 5.2
                let oy = sin(angle) * 3.4
                let od = hypot(dx - ox, dy - oy)
                if od < 1.6 { orbGlow = max(orbGlow, 0.95 - od * 0.22) }
            }
            return max(ambient, max(orbGlow, (ring * 0.78 + shimmer * 0.22) * fade))

        case .heartbeat:
            let span = Double(cols)
            let sweep = (t * 7.2).truncatingRemainder(dividingBy: span)
            let trail = (sweep - Double(col) + span).truncatingRemainder(dividingBy: span)
            let offsetRow: Double = {
                if trail < 1.3 { return -3.6 }
                if trail < 2.6 { return 2.2 }
                if trail < 4.4 { return -1.1 }
                if trail > span - 1.6 { return 0.8 }
                return 0.0
            }()
            let vDiff = abs(dy - offsetRow)
            if vDiff < 0.85 {
                if trail < 1.6 { return 0.96 }
                return trail < 6.0 ? 0.74 : 0.44
            }
            if vDiff < 1.9 && trail < 4.2 { return 0.38 }
            let beatGlow = (0.5 + 0.5 * sin(dist * 0.5 - t * 3.6)) * max(0.16, 1.0 - dist / 20.0) * 0.42
            return max(ambient, beatGlow)

        case .countdown(let beat):
            // 倒计时 3 → 2 → 1 → GO：每一拍能量叠加，波速加快并在 GO 时向整屏释放星耀脉冲
            let intensityBoost = 0.42 + Double(max(0, min(4, beat))) * 0.14
            let speed = 3.2 + Double(max(0, min(4, beat))) * 0.85
            let ring = 0.5 + 0.5 * sin(dist * 0.72 - t * speed)
            let rays = 0.5 + 0.5 * cos(atan2(dy, dx) * 6.0 + t * 1.6)
            let envelope = max(0.18, 1.0 - dist / 26.0)
            let energy = (ring * 0.72 + rays * 0.28) * envelope * intensityBoost
            if beat >= 4 && dist < 8.5 {
                return max(energy, 0.78 + 0.18 * ring)
            }
            return max(ambient * 0.75, energy)

        case .celebration:
            // PR 破纪录：金蓝双色星芒辐射礼花
            let wave = 0.5 + 0.5 * sin(dist * 0.85 - t * 3.8)
            let star = 0.5 + 0.5 * cos(atan2(dy, dx) * 8.0 - t * 2.2)
            let fade = max(0.20, 1.0 - dist / 18.0)
            return max(ambient * 0.6, (wave * 0.65 + star * 0.35) * fade * 1.05)
        }
    }
}

/// iOS 原生液态玻璃大卡表面（全 App 统一）：
/// iOS 26 采用原生 `.glassEffect(.regular.tint(...))` 折射底层动态光阵；iOS 16–18 采用原生 `.regularMaterial` 磨砂玻璃与柔光发丝边。
struct BojiNativeGlassCardChrome: ViewModifier {
    var radius: CGFloat = BojiDS3.Radius.cover
    var lightTint: Double = 0.42
    var darkTint: Double = 0.24
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var colorScheme

    @ViewBuilder
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if reduceTransparency || contrast == .increased {
            content
                .background(BojiColor.cardSurface, in: shape)
                .overlay(
                    shape.strokeBorder(BojiColor.outline, lineWidth: 1)
                        .allowsHitTesting(false)
                )
        } else if #available(iOS 26.0, *) {
            content
                .glassEffect(
                    .regular.tint(colorScheme == .dark ? Color.black.opacity(darkTint) : Color.white.opacity(lightTint)),
                    in: shape
                )
        } else {
            content
                .background(.regularMaterial, in: shape)
                .overlay(
                    shape.strokeBorder(
                        Color.white.opacity(colorScheme == .dark ? 0.16 : 0.72),
                        lineWidth: 0.75
                    )
                    .allowsHitTesting(false)
                )
                .shadow(
                    color: Color.black.opacity(colorScheme == .dark ? 0.26 : 0.08),
                    radius: 10,
                    x: 0,
                    y: 5
                )
        }
    }
}

/// iOS 原生液态玻璃模式/筛选胶囊修饰器（选中态为曜石黑/霜白液态玻璃，未选中为透明液态玻璃）。
struct BojiModeGlassChipChrome: ViewModifier {
    let selected: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if selected {
            content.bojiProminentGlass(in: Capsule(), interactive: true)
        } else {
            content.bojiControlGlass(in: Capsule(), interactive: true)
        }
    }
}

/// iOS 原生液态玻璃圆角瓷砖选择修饰器（用于目标/预设卡片，如 AI 计划目标卡）。
struct BojiPlanTileGlassChrome: ViewModifier {
    let selected: Bool
    var radius: CGFloat = BojiDS3.Radius.row

    @ViewBuilder
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if selected {
            content.bojiProminentGlass(in: shape, interactive: true)
        } else {
            content.bojiControlGlass(in: shape, interactive: true)
        }
    }
}

extension View {
    func bojiNativeGlassCard(radius: CGFloat = BojiDS3.Radius.cover, lightTint: Double = 0.42, darkTint: Double = 0.24) -> some View {
        modifier(BojiNativeGlassCardChrome(radius: radius, lightTint: lightTint, darkTint: darkTint))
    }

    func bojiModeGlassChip(selected: Bool) -> some View {
        modifier(BojiModeGlassChipChrome(selected: selected))
    }
}

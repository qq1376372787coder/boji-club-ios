import SwiftUI

// MARK: - BUILD219：全 App 统一的顶部渐隐毛玻璃页头（彻底消除硬切线与实心底）

/// 顶部渐隐雾化毛玻璃衬托：内容滚过顶栏后柔和虚化透出，底部自然羽化透明，无生硬 0.5pt 横线。
struct BojiProgressiveTopFade: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .black, location: 0.0),
                            .init(color: .black, location: 0.60),
                            .init(color: .black.opacity(0.68), location: 0.82),
                            .init(color: .clear, location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            LinearGradient(
                stops: [
                    .init(color: Color.appBackground.opacity(colorScheme == .dark ? 0.84 : 0.82), location: 0.0),
                    .init(color: Color.appBackground.opacity(colorScheme == .dark ? 0.56 : 0.52), location: 0.52),
                    .init(color: Color.appBackground.opacity(colorScheme == .dark ? 0.18 : 0.14), location: 0.82),
                    .init(color: Color.appBackground.opacity(0.0), location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .ignoresSafeArea(edges: .top)
        .allowsHitTesting(false)
    }
}

/// 真正通透的多层渐进毛玻璃（用于训练记录组数页顶部导航栏与底部悬浮操作台）：
/// 不再叠高不透明实色底漆，而是用多层系统材质渐进羽化 + 极轻雾化，让卡片滑过顶栏与底栏时真实透出并柔和虚化。
struct BojiProgressiveEdgeBlur: View {
    enum Edge { case top, bottom }

    let edge: Edge
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let start: UnitPoint = edge == .top ? .top : .bottom
        let end: UnitPoint = edge == .top ? .bottom : .top
        let tintPeak: Double = colorScheme == .dark ? 0.32 : 0.24
        let tintMid: Double = colorScheme == .dark ? 0.12 : 0.08

        ZStack {
            // 第一层：宽范围极轻毛玻璃，让靠近边缘的卡片开始柔和起雾
            Rectangle()
                .fill(.ultraThinMaterial)
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .black, location: 0.0),
                            .init(color: .black.opacity(0.92), location: 0.42),
                            .init(color: .black.opacity(0.45), location: 0.74),
                            .init(color: .clear, location: 1.0)
                        ],
                        startPoint: start,
                        endPoint: end
                    )
                )

            // 第二层：贴近屏幕边缘加深模糊度，形成原生 Variable Blur 的递进层次
            Rectangle()
                .fill(.thinMaterial)
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .black.opacity(0.88), location: 0.0),
                            .init(color: .black.opacity(0.42), location: 0.38),
                            .init(color: .clear, location: 0.72)
                        ],
                        startPoint: start,
                        endPoint: end
                    )
                )

            // 第三层：仅在最外沿补极淡底色雾气以保证状态栏时间与图标清晰，绝不糊成实心块
            LinearGradient(
                stops: [
                    .init(color: Color.appBackground.opacity(tintPeak), location: 0.0),
                    .init(color: Color.appBackground.opacity(tintMid), location: 0.44),
                    .init(color: Color.appBackground.opacity(0.0), location: 0.85)
                ],
                startPoint: start,
                endPoint: end
            )
        }
        .allowsHitTesting(false)
    }
}

/// 底部渐隐雾化毛玻璃衬托：防止饮食时间轴图片与卡片滚到悬浮记餐胶囊和 Tab Bar 后面时互相透叠杂乱。
struct BojiProgressiveBottomFade: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: .black.opacity(0.65), location: 0.34),
                            .init(color: .black, location: 0.68),
                            .init(color: .black, location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            LinearGradient(
                stops: [
                    .init(color: Color.appBackground.opacity(0.0), location: 0.0),
                    .init(color: Color.appBackground.opacity(colorScheme == .dark ? 0.38 : 0.32), location: 0.36),
                    .init(color: Color.appBackground.opacity(colorScheme == .dark ? 0.82 : 0.80), location: 0.72),
                    .init(color: Color.appBackground.opacity(colorScheme == .dark ? 0.96 : 0.94), location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .ignoresSafeArea(edges: .bottom)
        .allowsHitTesting(false)
    }
}

struct BojiTabHeader<Trailing: View>: View {
    static var contentTopInset: CGFloat { 68 }

    let title: String
    var scrolled: Bool = false
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(title)
                .font(.system(size: 28, weight: .bold))
                .foregroundStyle(BojiColor.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 18)
        .frame(maxWidth: .infinity)
        .background {
            BojiProgressiveTopFade()
                .padding(.bottom, -10)
        }
    }
}

/// 顶部右边的 36pt 液态玻璃圆形图标按钮（训练页「+」、我的页「设置」保持完全一致的 iOS 26 质感）。
struct BojiTabHeaderIcon: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(BojiColor.textPrimary)
            .frame(width: 36, height: 36)
            .bojiLiquidGlass(in: Circle(), interactive: true)
            .contentShape(Circle())
    }
}

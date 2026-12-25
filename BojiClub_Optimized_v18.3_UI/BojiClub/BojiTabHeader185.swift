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

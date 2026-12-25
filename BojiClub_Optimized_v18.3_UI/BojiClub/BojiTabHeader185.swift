import SwiftUI

// MARK: - BUILD185 #15：三个 Tab 页统一的顶部
//
// 原来记录页是自己画的顶部（标题和右边按钮在同一行、固定不收起），训练页、我的页用系统大标题，
// 滚动时收成小标题——三个 Tab 来回切，顶部高度和按钮位置都不一样。
// 现在统一成记录页的样子：左边 28pt 粗体标题，右边 36pt 圆形按钮；上边距、高度和记录页一致；
// 固定在页面顶部不收起，内容在它下面滚动；滚过 8pt 时换成材质背景，下沿出现一条发丝线。

struct BojiTabHeader<Trailing: View>: View {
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
        // 和记录页对齐：上 10 + 6，标题下面记录页有 8pt 的短横线位置，这里用下边距补齐，内容起点一致。
        .padding(.top, 16)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity)
        // 没滚动时和页面同色；往上滚超过 8pt 后换成材质背景（内容从下面透过来一点），下沿一条发丝线。
        .background {
            ZStack {
                Color.appBackground
                Rectangle().fill(.bar).opacity(scrolled ? 1 : 0)
            }
            .ignoresSafeArea(edges: .top)
            .animation(.easeOut(duration: 0.2), value: scrolled)
        }
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(BojiColor.divider)
                .frame(height: 0.5)
                .opacity(scrolled ? 1 : 0)
                .animation(.easeOut(duration: 0.2), value: scrolled)
        }
    }
}

/// 顶部右边的 36pt 圆形图标按钮（训练页「+」、我的页「设置」共用这一种样子）。
struct BojiTabHeaderIcon: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(BojiColor.textPrimary)
            .frame(width: 36, height: 36)
            .background(BojiColor.subtleSurface, in: Circle())
            .contentShape(Circle())
    }
}

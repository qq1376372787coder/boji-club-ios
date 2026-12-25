import SwiftUI
import UIKit

// MARK: - BUILD195 #12：设计体系 v2（代码部分）
//
// 规矩写在 docs/BojiDesignSystem.md；这里是代码里能直接用的 token 和二级页骨架。
// 新代码只用这里的圆角 / 字号 / 动效；颜色用 DesignTokens 里的墨色系 + 主题强调色 + BojiMaterial194 的材质色。
// scripts/lint_design_tokens.py 会按这里的档位检查新增代码。

enum BojiDS {
    /// 圆角 4 档。
    enum Radius {
        // BUILD196 v3：圆角改成 10 / 16 / 22 / 30（见 BojiDesignSystem196.swift 的 BojiDS3.Radius）。
        static let small: CGFloat = 10    // 胶囊里的小块、色块、标签
        static let medium: CGFloat = 16   // 行、内嵌卡片
        static let card: CGFloat = 22     // 卡片
        static let sheet: CGFloat = 30    // 大封面、弹出页
    }

    /// 字号 7 档。
    enum Size {
        static let caption: CGFloat = 11
        static let footnote: CGFloat = 13
        static let body: CGFloat = 15
        static let headline: CGFloat = 17
        static let title: CGFloat = 22
        static let largeTitle: CGFloat = 28
        static let display: CGFloat = 34
    }

    /// 动效 3 层：静息不动；手指操作时跟手；事件只播一次。普通页面只用前两层，事件层留给舞台页。
    enum Motion {
        /// 跟手（拖、按）。
        static func follow(_ reduce: Bool) -> Animation? { reduce ? nil : .spring(response: 0.3, dampingFraction: 0.75) }
        /// 状态切换（展开、翻面、换页）。
        static func change(_ reduce: Bool) -> Animation? { reduce ? nil : .spring(response: 0.45, dampingFraction: 0.82) }
        /// 事件（通关、落钩、开门）：只播一次，配触感和声音。
        static func event(_ reduce: Bool) -> Animation? { reduce ? .easeInOut(duration: 0.2) : .spring(response: 0.55, dampingFraction: 0.6) }
    }
}

/// 二级页统一骨架（精致原生）：顶部一行大标题（可带一句说明），下面是统一的玻璃卡片。
/// 用法：`BojiPageScaffold195(title: "通知", subtitle: "…") { BojiGlassCard { … } }`
struct BojiPageScaffold195<Header: View, Content: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var header: () -> Header
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .center, spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title)
                            .font(.system(size: BojiDS.Size.largeTitle, weight: .bold))
                            .foregroundStyle(BojiColor.textPrimary)
                        if let subtitle {
                            Text(subtitle)
                                .font(.system(size: BojiDS.Size.footnote))
                                .foregroundStyle(BojiColor.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 0)
                    header()
                }
                .padding(.horizontal, 4)
                content()
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 40)
        }
        .scrollIndicators(.hidden)
        .background(Color.appBackground.ignoresSafeArea())
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
    }
}

extension BojiPageScaffold195 where Header == EmptyView {
    init(title: String, subtitle: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.header = { EmptyView() }
        self.content = content
    }
}

/// BUILD195：新页面用到的材质 / 部位色（低饱和）。新代码要用颜色就在这里加一个有名字的，不在页面里写死。
enum BojiPalette195 {
    /// 部位色：推 / 蛋白质
    static let coral = Color(red: 0.80, green: 0.47, blue: 0.40)
    /// 部位色：拉
    static let slate = Color(red: 0.38, green: 0.50, blue: 0.66)
    /// 部位色：腿 / 碳水
    static let sand = Color(red: 0.78, green: 0.64, blue: 0.40)
    /// 部位色：核心
    static let sage = Color(red: 0.44, green: 0.58, blue: 0.49)
    /// 部位色：有氧
    static let mist = Color(red: 0.52, green: 0.60, blue: 0.68)
    /// 完成勾
    static let pine = Color(red: 0.25, green: 0.45, blue: 0.35)
}

// BUILD196-fix: 问题3/4 新增语义色 token（超标色、轨道色），供 BojiDietCards196.swift 的
// 行状态文字/进度条、BojiEnergyGauge196 半环使用；深色模式走 adaptive，不单独在页面里写死色值。
extension BojiPalette195 {
    /// 超标：暖琥珀偏红，深色提亮。文字与进度条/环的超出部分用它。
    static let over = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.96, green: 0.58, blue: 0.40, alpha: 1)
            : UIColor(red: 0.80, green: 0.36, blue: 0.20, alpha: 1)
    })
    /// 进度条/环的轨道底色：深色要比浅色更“实”，否则在深色卡片背景上几乎看不见。
    static let track = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor.white.withAlphaComponent(0.14)
                                            : UIColor.black.withAlphaComponent(0.07)
    })
}

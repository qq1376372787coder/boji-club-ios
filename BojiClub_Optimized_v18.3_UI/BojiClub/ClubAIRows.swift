import SwiftUI

enum ClubAIAnchor: String, Hashable {
    case top, sense, settings, dailyRule, weeklyRule, scope, notify
}

struct ClubAISectionHeader: View {
    let title: String
    var body: some View {
        Text(title)
            .font(.system(size: ListMetrics.subtitleFontSize, weight: .semibold))
            .foregroundStyle(BojiColor.textSecondary)
            .padding(.horizontal, 4)
            .padding(.top, 2)
    }
}

/// 精致紧凑矢量行图标。列宽固定，标题才能跨行对齐。
struct ClubAIIconTile: View {
    let symbol: String
    var tint: Color = BojiColor.textPrimary
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: ListMetrics.iconSize, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: ListMetrics.iconColumnWidth, height: ListMetrics.iconColumnWidth, alignment: .center)
    }
}

struct ClubAIToggleRow: View {
    let symbol: String
    let title: String
    var subtitle: String? = nil
    @Binding var isOn: Bool
    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(alignment: .center, spacing: ListMetrics.iconTitleSpacing) {
                ClubAIIconTile(symbol: symbol)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: ListMetrics.titleFontSize, weight: .regular))
                        .foregroundStyle(BojiColor.textPrimary)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: ListMetrics.subtitleFontSize, weight: .regular))
                            .foregroundStyle(BojiColor.textSecondary)
                            .lineLimit(1)
                    }
                }
            }
        }
        .tint(BojiColor.emerald)
        .frame(minHeight: subtitle?.isEmpty == false ? ListMetrics.rowHeightWithSubtitle : ListMetrics.rowHeight)
        .bojiOnChange(of: isOn) { _, _ in BojiHaptics.selection() }
    }
}

/// #11：带「?」说明、可按设备状态禁用的开关行（训前准备页用）。
/// - available == false 时开关显示为关闭且不可打开，副标题直接告诉用户缺什么；
///   用户原本的偏好不被改写，设备接好后自动恢复为原来的开 / 关。
/// - 点标题右侧的「?」弹出一段简短说明。
struct ClubAIGatedToggleRow: View {
    let symbol: String
    let title: String
    var subtitle: String? = nil
    @Binding var isOn: Bool
    var available: Bool = true
    var unavailableHint: String? = nil
    let helpTitle: String
    let helpText: String
    @State private var showingHelp = false

    private var effective: Binding<Bool> {
        Binding(get: { available && isOn }, set: { value in
            guard available else { BojiHaptics.warning(); return }
            isOn = value
        })
    }

    var body: some View {
        HStack(alignment: .center, spacing: ListMetrics.iconTitleSpacing) {
            ClubAIIconTile(symbol: symbol)
                .opacity(available ? 1 : 0.45)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(title)
                        .font(.system(size: ListMetrics.titleFontSize, weight: .regular))
                        .foregroundStyle(available ? BojiColor.textPrimary : BojiColor.textTertiary)
                    Button { showingHelp = true } label: {
                        Image(systemName: "questionmark.circle")
                            .font(.system(size: 15, weight: .regular))
                            .foregroundStyle(BojiColor.textTertiary)
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.bojiTap)
                    .accessibilityLabel("什么是\(title)")
                }
                let line = available ? subtitle : (unavailableHint ?? subtitle)
                if let line, !line.isEmpty {
                    Text(line)
                        .font(.system(size: ListMetrics.subtitleFontSize, weight: .regular))
                        .foregroundStyle(available ? BojiColor.textSecondary : Color.orange)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 8)
            Toggle(title, isOn: effective)
                .labelsHidden()
                .tint(BojiColor.emerald)
                .disabled(!available)
        }
        .frame(minHeight: ListMetrics.rowHeightWithSubtitle)
        .bojiOnChange(of: isOn) { _, _ in BojiHaptics.selection() }
        .alert(helpTitle, isPresented: $showingHelp) {
            Button("知道了", role: .cancel) {}
        } message: { Text(helpText) }
    }
}

struct ClubAINavRow<Trailing: View>: View {
    let symbol: String
    let title: String
    var subtitle: String? = nil
    var showsChevron = true
    var shiftingTitle = false
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        // 统一委托给 AppListRow：图标 18pt / 列宽 24 / 间距 16 / 标题 17pt / chevron 14pt /
        // 行高 52（带副标题 64）。这里保留旧参数名，避免 33 处调用点全部改一遍。
        AppListRow(symbol: symbol, title: title, subtitle: subtitle,
                   showsChevron: showsChevron, trailing: trailing)
    }
}


struct ClubAIRowDivider: View {
    var body: some View {
        // 发丝线 + 从文字起点缩进，统一走 AppListHairline。
        AppListHairline()
    }
}

struct ClubAICaption: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 13, weight: .regular))
            .foregroundStyle(BojiColor.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct SoftTopScrollEdge: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            content
        }
    }
}

struct ZoomNavigationModifier: ViewModifier {
    let id: String
    let namespace: Namespace.ID
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.navigationTransition(.zoom(sourceID: id, in: namespace))
        } else {
            content
        }
    }
}

extension View {
    @ViewBuilder func clubZoomSource(id: String, in namespace: Namespace.ID) -> some View {
        if #available(iOS 18.0, *) {
            matchedTransitionSource(id: id, in: namespace)
        } else {
            self
        }
    }
}

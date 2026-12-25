import SwiftUI

struct ClubIconButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(minWidth: ClubUI.minimumTap, minHeight: ClubUI.minimumTap)
            .contentShape(Rectangle())
            .opacity(enabled ? (configuration.isPressed ? 0.72 : 1) : 0.42)
            .scaleEffect(configuration.isPressed && enabled && !reduceMotion ? 0.96 : 1)
            .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: configuration.isPressed)
            .bojiPressHaptics(configuration.isPressed, enabled: enabled)
    }
}

struct ClubLogoutButton: View {
    @EnvironmentObject private var account: AccountService
    @EnvironmentObject private var store: AppStore
    @State private var confirming = false
    @State private var loggingOut = false
    @State private var confirmingAccountID: Int?
    @State private var dialogSyncLabel = ""
    var body: some View {
        Button(loggingOut ? "正在退出…" : "退出登录", role: .destructive) {
            guard let id = account.user?.id else { return }
            dialogSyncLabel = store.syncStatus.label
            confirmingAccountID = id; confirming = true
        }
            .buttonStyle(DestructiveButton()).disabled(loggingOut)
            .onReceive(store.syncStatusMonitor.$status.removeDuplicates()) { status in
                if confirming { dialogSyncLabel = status.label }
            }
            .confirmationDialog("退出当前账号？", isPresented: $confirming, titleVisibility: .visible) {
                Button("退出登录", role: .destructive) {
                    guard !loggingOut, confirmingAccountID != nil, confirmingAccountID == account.user?.id else { return }
                    loggingOut = true
                    Task { await account.logout(); loggingOut = false }
                }
                Button("继续使用", role: .cancel) { }
            } message: {
                Text("当前同步状态：\(dialogSyncLabel.isEmpty ? store.syncStatus.label : dialogSyncLabel)。记录会保留在本机，重新登录同一账号后可以继续同步；退出登录不会注销账号。")
            }
            .bojiOnChange(of: account.user?.id) { _, _ in confirming = false; confirmingAccountID = nil }
    }
}

enum ClubButtonKind: Equatable { case primary, secondary, row, destructive }

struct ClubActionButtonStyle: PrimitiveButtonStyle {
    @Environment(\.clubManagementSurface132) private var management
    var kind: ClubButtonKind = .secondary
    var size: ControlSize = .regular
    var accent: Color? = nil
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.bojiTheme) private var theme
    private func fireHaptic() {
        switch kind {
        case .primary: BojiHaptics.light()
        case .destructive: BojiHaptics.warning()
        case .secondary, .row: BojiHaptics.tick()
        }
    }
    @ViewBuilder func makeBody(configuration: Configuration) -> some View {
        if management {
            Button(role: configuration.role, action: {
                fireHaptic()
                configuration.trigger()
            }) { configuration.label }
                .buttonStyle(.borderless)
                .foregroundStyle(kind == .destructive || configuration.role == .destructive ? Color.red : Color.primary)
        } else if kind == .row {
            Button(role: configuration.role, action: {
                fireHaptic()
                configuration.trigger()
            }) {
                configuration.label.frame(maxWidth: .infinity, minHeight: ClubUI.minimumTap, alignment: .leading)
                    .contentShape(Rectangle())
            }
                .buttonStyle(.bojiTap)
        } else {
            // BUILD169：主 / 次 / 危险按钮统一成同一套胶囊（BojiCanonicalButtonStyle）：
            // 原来主按钮走系统 borderedProminent（系统蓝，高度随 controlSize 变），
            // 而引导页、计划预览等又各自手画黑色胶囊（50 / 54 高），一个 App 里两种主色、九种高度。
            let destructive = kind == .destructive || configuration.role == .destructive
            Button(role: configuration.role, action: {
                fireHaptic()
                configuration.trigger()
            }) {
                configuration.label
            }
            .buttonStyle(BojiCanonicalButtonStyle(
                kind: kind == .primary ? .primary : (destructive ? .destructive : .secondary),
                size: size,
                fillsWidth: kind == .primary || size == .large,
                accent: accent
            ))
        }
    }
}

/// 全 App 统一的 iOS 26 原生液态玻璃按钮外观：
/// - 主按钮：iOS 26 原生曜石黑液态玻璃胶囊（深色模式自动反转为霜白玻璃 + 黑字）
/// - 次按钮：iOS 26 原生纯透液态玻璃胶囊
/// - 危险按钮：红字 + 轻红胶囊
struct BojiCanonicalButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, destructive }
    var kind: Kind = .primary
    var size: ControlSize = .regular
    var fillsWidth = false
    var accent: Color? = nil

    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func height(_ size: ControlSize) -> CGFloat {
        switch size {
        case .large, .extraLarge: return 54
        case .small, .mini: return 36
        default: return 44
        }
    }

    private var fontSize: CGFloat {
        switch size {
        case .large, .extraLarge: return 17
        case .small, .mini: return 13
        default: return 15
        }
    }

    private var ink: Color {
        switch kind {
        case .primary: return BojiColor.invertedInk
        case .secondary: return BojiColor.textPrimary
        case .destructive: return .red
        }
    }

    func makeBody(configuration: Configuration) -> some View {
        let small = size == .small || size == .mini
        configuration.label
            .font(.system(size: fontSize, weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .padding(.horizontal, small ? 14 : 20)
            .frame(maxWidth: fillsWidth ? .infinity : nil, minHeight: Self.height(size))
            .foregroundStyle(ink)
            .modifier(BojiCanonicalButtonSurface(kind: kind, accent: accent ?? BojiColor.actionBlue, pressed: configuration.isPressed))
            .contentShape(Capsule())
            .opacity(enabled ? (configuration.isPressed ? 0.88 : 1) : 0.4)
            .scaleEffect(configuration.isPressed && enabled && !reduceMotion ? 0.97 : 1)
            .animation(reduceMotion ? nil : .snappy(duration: 0.16), value: configuration.isPressed)
            .bojiPressHaptics(configuration.isPressed, enabled: enabled)
    }
}

private struct BojiCanonicalButtonSurface: ViewModifier {
    let kind: BojiCanonicalButtonStyle.Kind
    let accent: Color
    let pressed: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    @ViewBuilder func body(content: Content) -> some View {
        switch kind {
        case .primary:
            content.bojiProminentGlass(tint: accent, in: Capsule(), interactive: true)
        case .destructive:
            content.background(Color.red.opacity(pressed ? 0.16 : 0.10), in: Capsule())
        case .secondary:
            if #available(iOS 26.0, *), !reduceTransparency, contrast != .increased {
                content.glassEffect(.regular.interactive(), in: Capsule())
            } else {
                content.background(Color.primary.opacity(pressed ? 0.10 : 0.06), in: Capsule())
            }
        }
    }
}

struct DestructiveButton: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button(role: configuration.role ?? .destructive, action: configuration.trigger) {
            configuration.label
        }
        .buttonStyle(ClubActionButtonStyle(kind: .destructive, size: .large))
    }
}

struct SecondaryButton: PrimitiveButtonStyle {
    var size: ControlSize = .large
    func makeBody(configuration: Configuration) -> some View {
        Button(role: configuration.role, action: configuration.trigger) {
            configuration.label
        }
        .buttonStyle(ClubActionButtonStyle(kind: .secondary, size: size))
    }
}

struct ClubSelectionButtonStyle: PrimitiveButtonStyle {
    let selected: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @ViewBuilder func makeBody(configuration: Configuration) -> some View {
        if #available(iOS 26.0, *), !reduceTransparency, contrast != .increased {
            if selected { native(configuration).buttonStyle(.glassProminent) }
            else { native(configuration).buttonStyle(.glass) }
        } else {
            if selected { native(configuration).buttonStyle(.borderedProminent) }
            else { native(configuration).buttonStyle(.bordered) }
        }
    }
    private func native(_ configuration: Configuration) -> some View {
        Button(role: configuration.role, action: {
            // 选中态切换（难度、容量、筛选）：之前这一档没有触感。
            BojiHaptics.tick()
            configuration.trigger()
        }) {
            configuration.label
        }
            .buttonBorderShape(.capsule).controlSize(.regular)
            .tint(ClubBrand.accent).frame(minHeight: 44)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct ClubOptionRow: View {
    let title: String
    var detail: String? = nil
    let selected: Bool
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.subheadline.weight(.semibold))
                    if let detail { Text(detail).font(.footnote).opacity(selected ? 1 : 0.72) }
                }
                Spacer(minLength: 8)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3).opacity(selected ? 1 : 0.35)
            }.frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
                .padding(BojiSpace.general)
                .foregroundStyle(selected ? ClubBrand.onAccent : .primary)
                .background(selected ? ClubBrand.accent : BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: ClubUI.controlRadius))
                .contentShape(Rectangle())
                .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: selected)
        }.buttonStyle(ClubMotionButton())
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct ClubRouteRow: View {
    let title: String
    let symbol: String
    var detail: String? = nil
    let action: () -> Void
    var body: some View {
        BojiEntryRow(title: title, symbol: symbol, detail: detail, action: action)
    }
}


@MainActor
struct ClubCalorieProgressView: View {
    let log: DayLog
    let target: NutritionTarget
    var isFuture = false
    var showsProteinReference = true
    private var progress: RecordedCalorieProgress {
        RecordedCalorieProgress(recorded: log.calories, upperBound: target.caloriesMax,
                                knownMeals: log.knownMeals.count, unknownMeals: log.unknownNutritionMeals)
    }
    private var tint: Color { progress.exceedsUpperBound ? .orange : .primary }
    private var status: String {
        if !progress.hasKnownIntake { return "还没有可统计的餐食" }
        if progress.exceedsUpperBound {
            return "已记录热量超出参考上限 \(progress.excess.formatted(.number.precision(.fractionLength(0)))) kcal"
        }
        if log.calories >= target.caloriesMin { return "已记录热量在参考范围内" }
        return "已记录占参考上限 \(progress.fraction.formatted(.percent.precision(.fractionLength(0))))"
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("每日热量参考 \(target.caloriesMin.formatted(.number.precision(.fractionLength(0))))–\(target.caloriesMax.formatted(.number.precision(.fractionLength(0)))) kcal")
                .font(.subheadline).foregroundStyle(.secondary)
            if !isFuture, progress.hasValidTarget {
                ProgressView(value: progress.fraction, total: 1).tint(tint)
                    .accessibilityLabel("已记录热量与每日参考上限")
                    .accessibilityValue(status)
                Text(status).font(.footnote).foregroundStyle(tint)
                Text(progress.isIncomplete ? "进度未包含 \(log.unknownNutritionMeals) 餐营养未知的记录。" : "仅按已记录餐食计算，不代表全天实际摄入。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if showsProteinReference {
                Text("蛋白质参考 \(target.proteinMin.formatted(.number.precision(.fractionLength(0))))–\(target.proteinMax.formatted(.number.precision(.fractionLength(0)))) g")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}


import SwiftUI
import HealthKit
import UniformTypeIdentifiers
import UserNotifications

// MARK: - BUILD179 / v17：清新系统级硬件与权限引导三件套（Apple Health / 通知 / Apple Watch）

/// iOS 26 原生曜石黑液态玻璃主按钮（深色模式自动反转为霜白玻璃 + 黑字）。
struct BojiAiryPrimaryButtonStyle: ButtonStyle {
    var tint: Color? = nil
    var height: CGFloat = 52
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(BojiColor.invertedInk)
            .frame(maxWidth: .infinity, minHeight: height)
            .bojiProminentGlass(tint: tint, in: Capsule(), interactive: true)
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed && enabled && !reduceMotion ? 0.975 : 1)
            .opacity(enabled ? (configuration.isPressed ? 0.88 : 1) : 0.42)
            .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.72), value: configuration.isPressed)
            .bojiPressHaptics(configuration.isPressed, enabled: enabled)
    }
}

/// 精致的 iPhone 灵动岛真机边框示意图（供健康设置与 Apple Watch 安装引导共用）。
private struct BojiIPhoneMockupFrame<Content: View>: View {
    var darkScreen: Bool = false
    @ViewBuilder var screen: () -> Content

    var body: some View {
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 40, style: .continuous)
                .fill(darkScreen ? Color(red: 0.08, green: 0.09, blue: 0.11) : Color.white)
                .overlay {
                    screen()
                        .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
                        .padding(6)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 40, style: .continuous)
                        .strokeBorder(Color(white: 0.14), lineWidth: 6.5)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 41.5, style: .continuous)
                        .strokeBorder(Color(white: 0.72).opacity(0.65), lineWidth: 1.5)
                }

            // 顶部状态栏与灵动岛
            HStack {
                Text("9:41")
                    .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(darkScreen ? Color.white.opacity(0.9) : Color.black.opacity(0.85))
                Spacer()
                Capsule()
                    .fill(Color.black)
                    .frame(width: 68, height: 19)
                Spacer()
                HStack(spacing: 3.5) {
                    Image(systemName: "cellularbars")
                    Image(systemName: "wifi")
                    Image(systemName: "battery.100")
                }
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(darkScreen ? Color.white.opacity(0.9) : Color.black.opacity(0.85))
            }
            .padding(.horizontal, 22)
            .padding(.top, 14)
        }
        .shadow(color: Color.black.opacity(0.08), radius: 18, y: 10)
    }
}

/// 统一的 Apple Health 白底红心图标卡。
struct BojiAppleHealthAppIcon: View {
    var size: CGFloat = 62

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(Color.white)
                .shadow(color: Color.black.opacity(0.08), radius: 14, y: 6)
            Image(systemName: "heart.fill")
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(
                    LinearGradient(
                        colors: [Color(red: 1.0, green: 0.29, blue: 0.49), Color(red: 0.96, green: 0.16, blue: 0.34)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .offset(x: size * 0.14, y: -size * 0.14)
        }
        .frame(width: size, height: size)
    }
}

/// 1. Apple 健康读取权限引导半屏 Sheet（带真机示意图 + 自动回检）。
/// HealthKit 出于隐私不告诉 App「读取」是否被拒，引导用户前往「健康」App 打开后切回自动同步。
struct BojiHealthAccessGuideSheet: View {
    var metricName: String = "健康数据"
    @EnvironmentObject private var health: HealthDataService
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var checking = false
    @State private var stillDenied = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button {
                    BojiHaptics.tick()
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .frame(width: 36, height: 36)
                        .bojiControlGlass(in: Circle(), interactive: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭")
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)

            ScrollView(showsIndicators: false) {
                VStack(spacing: 22) {
                    VStack(spacing: 10) {
                        Text("在健康 App 中管理你的健康详情")
                            .font(.system(size: 22, weight: .bold))
                            .tracking(-0.4)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(BojiColor.textPrimary)

                        Text("更新「\(metricName)」权限后返回薄肌俱乐部，我们将自动同步。")
                            .font(.subheadline)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(BojiColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)

                    // iPhone 真机示意图：中间悬浮 Apple 健康图标与路径提示
                    BojiIPhoneMockupFrame(darkScreen: false) {
                        VStack(spacing: 14) {
                            Spacer(minLength: 36)
                            ZStack {
                                Circle()
                                    .fill(Color(red: 0.94, green: 0.96, blue: 0.99))
                                    .frame(width: 104, height: 104)
                                BojiAppleHealthAppIcon(size: 56)
                            }
                            VStack(spacing: 4) {
                                Text("共享 → App → 薄肌俱乐部")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Color(white: 0.2))
                                Text("打开全部读取项即可同步")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Color(white: 0.5))
                            }
                            Spacer(minLength: 16)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color(red: 0.97, green: 0.98, blue: 1.0))
                    }
                    .frame(width: 236, height: 248)
                    .padding(.top, 4)

                    if stillDenied {
                        Label("暂未读到新增数据，打开权限后切回这里会自动刷新。", systemImage: "info.circle")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(BojiColor.actionBlue)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 16)
                            .transition(.opacity)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 16)
            }

            VStack(spacing: 10) {
                Button {
                    BojiHaptics.tick()
                    BojiSystemLinks.openHealthApp()
                } label: {
                    Text("前往健康设置")
                }
                .buttonStyle(BojiAiryPrimaryButtonStyle())

                Button {
                    BojiHaptics.tick()
                    Task { await recheck() }
                } label: {
                    HStack(spacing: 8) {
                        if checking { ProgressView().controlSize(.small) }
                        Text(checking ? "正在重新读取…" : "我已打开，重新同步")
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(BojiColor.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 42)
                }
                .buttonStyle(.plain)
                .disabled(checking)
            }
            .padding(.horizontal, 22)
            .padding(.top, 10)
            .padding(.bottom, 16)
        }
        .background(BojiColor.pageBackground.ignoresSafeArea())
        .presentationDetents([.fraction(0.76), .large])
        .bojiSheetRadius(32)
        .bojiOnChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await recheck() } }
        }
    }

    private func recheck() async {
        guard !checking else { return }
        checking = true
        let denied = await health.repairReadAuthorization(on: Date())
        checking = false
        withAnimation(.snappy) { stillDenied = denied }
        if !denied {
            BojiHaptics.success()
            dismiss()
        }
    }
}

/// 2. Apple Health 连接与数据确认引导页（悬浮玻璃能力胶囊 + 授权后详情回显与缺项闭环）。
struct BojiHealthConnectSheet: View {
    @EnvironmentObject private var health: HealthDataService
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showHealthGuide = false
    @State private var connecting = false

    private var todaySummary: HealthDay? {
        health.summary(for: Date()) ?? store.log(for: Date()).health
    }

    private var profile: MemberProfile { store.state.profile }

    private var missingAnyHealthDetail: Bool {
        let s = todaySummary
        return s?.height == nil || s?.bodyMass == nil || (s?.nightSleep ?? s?.sleep) == nil
    }

    private let capabilityPills: [(icon: String, label: String)] = [
        ("bed.double.fill", "睡眠与恢复"),
        ("chart.bar.fill", "训练负荷与能量"),
        ("figure.walk", "日常步数与距离"),
        ("heart.fill", "静息心率变化")
    ]

    var body: some View {
        ZStack {
            // 纯净中性浅灰白画布（告别蓝色底，与全 App 黑白灰液态玻璃体系一致）
            BojiColor.pageBackground.ignoresSafeArea()

            VStack(spacing: 0) {
                HStack {
                    Button {
                        BojiHaptics.tick()
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                            .frame(width: 36, height: 36)
                            .bojiControlGlass(in: Circle(), interactive: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("关闭")
                    Spacer()
                }
                .padding(.horizontal, 20)
                .padding(.top, 16)

                if health.enabled {
                    connectedConfirmationView
                        .transition(.opacity.combined(with: .move(edge: .trailing)))
                } else {
                    connectStageView
                        .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.86), value: health.enabled)
        }
        .sheet(isPresented: $showHealthGuide) {
            BojiHealthAccessGuideSheet(metricName: "健康详情")
        }
    }

    private var connectStageView: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 16)

            BojiAppleHealthAppIcon(size: 66)
                .padding(.bottom, 22)

            VStack(spacing: 10) {
                Text("连接 Apple 健康")
                    .font(.system(size: 28, weight: .bold))
                    .tracking(-0.5)
                    .foregroundStyle(BojiColor.textPrimary)
                Text("自动同步体征与恢复状态，让训练节奏与复盘更贴合你。")
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(BojiColor.textSecondary)
                    .padding(.horizontal, 34)
            }

            Spacer(minLength: 24)

            // 虚线轨道 + 4 枚悬浮磨砂玻璃数据胶囊
            ZStack {
                Circle()
                    .stroke(
                        BojiColor.textPrimary.opacity(0.12),
                        style: StrokeStyle(lineWidth: 1, dash: [5, 6])
                    )
                    .frame(width: 248, height: 248)
                    .offset(y: 44)
                    .mask(
                        LinearGradient(
                            colors: [.white, .white, .clear],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                VStack(spacing: 11) {
                    ForEach(Array(capabilityPills.enumerated()), id: \.offset) { idx, item in
                        HStack(spacing: 9) {
                            Image(systemName: item.icon)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(idx == 3 ? Color.pink : BojiColor.textPrimary)
                            Text(item.label)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(BojiColor.textPrimary)
                        }
                        .padding(.horizontal, 18)
                        .frame(height: 40)
                        .bojiControlGlass(in: Capsule(), interactive: false)
                    }
                }
            }
            .frame(height: 224)

            Spacer(minLength: 24)

            VStack(spacing: 12) {
                Text("未经你的同意，我们不会分享或披露你的任何数据。")
                    .font(.caption)
                    .foregroundStyle(BojiColor.textTertiary)
                    .multilineTextAlignment(.center)

                Button {
                    BojiHaptics.selection()
                    guard !connecting else { return }
                    connecting = true
                    Task {
                        await health.connect(on: Date())
                        if let h = health.summary(for: Date()) {
                            _ = store.saveHealthIfChanged(h, on: Date())
                        }
                        connecting = false
                    }
                } label: {
                    HStack(spacing: 8) {
                        if connecting || health.busy {
                            ProgressView().controlSize(.small).tint(BojiColor.invertedInk)
                        }
                        Text(connecting || health.busy ? "正在连接…" : "连接")
                    }
                }
                .buttonStyle(BojiAiryPrimaryButtonStyle())
                .disabled(connecting || health.busy || !health.available)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 18)
        }
    }

    private var connectedConfirmationView: some View {
        VStack(spacing: 0) {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 22) {
                    VStack(spacing: 8) {
                        Text("请确认你的 Apple 健康详情")
                            .font(.system(size: 28, weight: .bold))
                            .tracking(-0.5)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(BojiColor.textPrimary)
                        Text("已连接并自动同步，数据可在健康 App 中随时管理。")
                            .font(.subheadline)
                            .foregroundStyle(BojiColor.textSecondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.top, 12)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("健康详情")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(BojiColor.textSecondary)
                            .padding(.horizontal, 6)

                        VStack(spacing: 0) {
                            detailRow("性别", value: (profile.gender ?? "").isEmpty ? "—" : (profile.gender ?? "—"))
                            detailDivider
                            // 以用户填写的身高体重为准，仅在未填时回退 Apple 健康读数。
                            detailRow("身高", value: profile.height > 100 ? "\(Int(profile.height.rounded())) 厘米" : (todaySummary?.height.map { "\(Int($0.value.rounded())) 厘米" } ?? "—"))
                            detailDivider
                            detailRow("体重", value: profile.weight > 20 ? String(format: "%.1f 千克", profile.weight) : (todaySummary?.bodyMass.map { String(format: "%.1f 千克", $0.value) } ?? "—"))
                            detailDivider
                            detailRow("昨晚睡眠", value: (todaySummary?.nightSleep ?? todaySummary?.sleep).map { String(format: "%.1f 小时", $0.value) } ?? "—")
                            detailDivider
                            detailRow("静息心率", value: todaySummary?.restingHeartRate.map { "\(Int($0.value.rounded())) 次/分" } ?? "—")
                        }
                        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .strokeBorder(BojiColor.outline.opacity(0.45), lineWidth: 0.5)
                        }

                        if missingAnyHealthDetail {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "info.circle.fill")
                                    .font(.system(size: 15))
                                    .foregroundStyle(BojiColor.textTertiary)
                                    .padding(.top, 1)
                                Text("部分健康数据暂无记录。你可以在 Apple 健康应用中更新权限或补充数据。")
                                    .font(.footnote)
                                    .foregroundStyle(BojiColor.textTertiary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.horizontal, 6)
                            .padding(.top, 4)
                        }
                    }
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 20)
            }

            VStack(spacing: 10) {
                Button {
                    BojiHaptics.tick()
                    showHealthGuide = true
                } label: {
                    Text("更新健康权限")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(BojiColor.cardSurface, in: Capsule())
                        .overlay { Capsule().strokeBorder(BojiColor.outline.opacity(0.6), lineWidth: 0.6) }
                }
                .buttonStyle(.bojiTap)

                Button {
                    BojiHaptics.success()
                    dismiss()
                } label: {
                    Text("确认")
                }
                .buttonStyle(BojiAiryPrimaryButtonStyle())
            }
            .padding(.horizontal, 22)
            .padding(.top, 8)
            .padding(.bottom, 18)
        }
    }

    private func detailRow(_ title: String, value: String) -> some View {
        HStack {
            Text(title)
                .font(.body)
                .foregroundStyle(BojiColor.textPrimary)
            Spacer()
            Text(value)
                .font(.body.monospacedDigit())
                .foregroundStyle(BojiColor.textSecondary)
        }
        .padding(.horizontal, 18)
        .frame(minHeight: 50)
    }

    private var detailDivider: some View {
        Rectangle()
            .fill(BojiColor.outline.opacity(0.5))
            .frame(height: 0.5)
            .padding(.leading, 18)
    }
}

/// 3. 通知与训练提醒精致引导页（逼真 iOS 通知横幅预览 + 直接选择每日训练提醒时间）。
struct BojiNotificationGuideSheet: View {
    @EnvironmentObject private var notifications: AppNotificationService
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var requesting = false

    private var authorized: Bool {
        [.authorized, .provisional, .ephemeral].contains(notifications.authorizationStatus)
    }

    private var denied: Bool {
        notifications.authorizationStatus == .denied
    }

    private var reminderTimeBinding: Binding<Date> {
        Binding(
            get: {
                Calendar.current.date(
                    bySettingHour: notifications.trainingReminderHour,
                    minute: notifications.trainingReminderMinute,
                    second: 0,
                    of: Date()
                ) ?? Date()
            },
            set: { newDate in
                let comps = Calendar.current.dateComponents([.hour, .minute], from: newDate)
                notifications.trainingReminderHour = comps.hour ?? 19
                notifications.trainingReminderMinute = comps.minute ?? 30
                notifications.trainingRemindersEnabled = true
            }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button {
                    BojiHaptics.tick()
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .frame(width: 36, height: 36)
                        .bojiControlGlass(in: Circle(), interactive: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭")
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)

            ScrollView(showsIndicators: false) {
                VStack(spacing: 26) {
                    VStack(spacing: 10) {
                        Text("设置通知和训练提醒")
                            .font(.system(size: 27, weight: .bold))
                            .tracking(-0.5)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(BojiColor.textPrimary)
                        Text("提前预告今天的训练安排，练完准时收到日报与复盘。")
                            .font(.subheadline)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(BojiColor.textSecondary)
                            .padding(.horizontal, 12)
                    }
                    .padding(.top, 14)

                    // 逼真 iOS 通知横幅预演
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .fill(BojiColor.textPrimary.opacity(0.05))
                            .frame(width: 240, height: 96)
                            .offset(y: -26)

                        HStack(spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(BojiColor.actionBlue.opacity(0.14))
                                BojiBrandMark(size: 22)
                            }
                            .frame(width: 40, height: 40)

                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text("薄肌俱乐部")
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(BojiColor.textPrimary)
                                    Spacer()
                                    Text("2 分钟前")
                                        .font(.system(size: 13))
                                        .foregroundStyle(BojiColor.textTertiary)
                                }
                                Text("今天的训练已准备就绪")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(BojiColor.textPrimary)
                                Text("上斜哑铃卧推  哑铃肩推  哑铃侧平举")
                                    .font(.system(size: 13))
                                    .foregroundStyle(BojiColor.textSecondary)
                                    .lineLimit(1)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 13)
                        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .strokeBorder(BojiColor.outline.opacity(0.5), lineWidth: 0.6)
                        }
                        .shadow(color: Color.black.opacity(0.07), radius: 18, y: 8)
                    }
                    .padding(.top, 26)

                    // 原生时间设置卡
                    VStack(alignment: .leading, spacing: 8) {
                        Text("训练提醒")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(BojiColor.textSecondary)
                            .padding(.horizontal, 6)

                        HStack {
                            Text("设置时间")
                                .font(.body)
                                .foregroundStyle(BojiColor.textPrimary)
                            Spacer()
                            DatePicker("", selection: reminderTimeBinding, displayedComponents: .hourAndMinute)
                                .labelsHidden()
                                .tint(BojiColor.actionBlue)
                        }
                        .padding(.horizontal, 18)
                        .frame(minHeight: 56)
                        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .strokeBorder(BojiColor.outline.opacity(0.45), lineWidth: 0.5)
                        }
                    }
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 20)
            }

            VStack(spacing: 10) {
                Button {
                    BojiHaptics.selection()
                    if denied {
                        BojiSystemLinks.openAppSettings()
                    } else if authorized {
                        notifications.trainingRemindersEnabled = true
                        BojiHaptics.success()
                        dismiss()
                    } else {
                        guard !requesting else { return }
                        requesting = true
                        Task {
                            notifications.trainingRemindersEnabled = true
                            await notifications.requestAuthorization()
                            requesting = false
                            dismiss()
                        }
                    }
                } label: {
                    HStack(spacing: 8) {
                        if requesting { ProgressView().controlSize(.small).tint(.white) }
                        Text(denied ? "前往系统设置开启" : (authorized ? "保存提醒时间" : "开启通知"))
                    }
                }
                .buttonStyle(BojiAiryPrimaryButtonStyle())
                .disabled(requesting)

                Button {
                    BojiHaptics.tick()
                    dismiss()
                } label: {
                    Text("稍后再说")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(BojiColor.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: 38)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 22)
            .padding(.top, 8)
            .padding(.bottom, 16)
        }
        .background(BojiColor.pageBackground.ignoresSafeArea())
    }
}

/// 4. Apple Watch 安装与排障精致引导页（带灵动岛 iPhone 实机示意 + 4 条蓝色 SF Symbols 排障）。
struct BojiWatchInstallGuideSheet: View {
    @Environment(\.dismiss) private var dismiss

    private let troubleshootItems: [(symbol: String, text: String)] = [
        ("battery.50percent", "确保你的手表至少有 50% 的电量并已接入电源。"),
        ("applewatch", "确保你的手表运行 watchOS 10.0 或更高版本。"),
        ("wifi", "确保 Wi-Fi 和蓝牙已启用并连接。"),
        ("arrow.triangle.2.circlepath", "如果问题仍然存在，请重启你的手表和 iPhone。")
    ]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button {
                    BojiHaptics.tick()
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .frame(width: 36, height: 36)
                        .bojiControlGlass(in: Circle(), interactive: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭")
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(spacing: 10) {
                        Text("在你的 Apple Watch 上\n安装薄肌俱乐部")
                            .font(.system(size: 25, weight: .bold))
                            .tracking(-0.4)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(BojiColor.textPrimary)
                        Text("在你的 iPhone 上打开「Watch」应用，向下滚动找到「薄肌俱乐部」，轻点右侧的「安装」。")
                            .font(.subheadline)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(BojiColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 8)
                    .padding(.top, 6)

                    // iPhone Watch 应用界面真机示意图
                    ZStack {
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .fill(BojiColor.subtleSurface.opacity(0.9))
                        BojiIPhoneMockupFrame(darkScreen: true) {
                            VStack(alignment: .leading, spacing: 10) {
                                Spacer(minLength: 42)
                                Text("可用的应用程序")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(Color.white.opacity(0.55))
                                    .padding(.leading, 14)

                                HStack(spacing: 10) {
                                    ZStack {
                                        Circle()
                                            .fill(Color.white.opacity(0.12))
                                        BojiBrandMark(size: 16, style: .onDark)
                                    }
                                    .frame(width: 28, height: 28)

                                    Text("薄肌俱乐部")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(Color.white)

                                    Spacer()

                                    Text("安装")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(Color.orange)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4)
                                        .overlay {
                                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                                .strokeBorder(Color.orange.opacity(0.85), lineWidth: 1)
                                        }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .padding(.horizontal, 10)

                                Spacer(minLength: 8)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(Color(red: 0.08, green: 0.09, blue: 0.11))
                        }
                        .frame(width: 244, height: 174)
                        .offset(y: 12)
                    }
                    .frame(height: 186)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))

                    VStack(alignment: .leading, spacing: 16) {
                        Text("故障排除提示")
                            .font(.headline)
                            .foregroundStyle(BojiColor.textPrimary)

                        ForEach(Array(troubleshootItems.enumerated()), id: \.offset) { _, item in
                            HStack(alignment: .center, spacing: 16) {
                                Image(systemName: item.symbol)
                                    .font(.system(size: 22, weight: .medium))
                                    .foregroundStyle(BojiColor.actionBlue)
                                    .frame(width: 30, alignment: .center)
                                Text(item.text)
                                    .font(.subheadline)
                                    .foregroundStyle(BojiColor.textPrimary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(.horizontal, 4)
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 18)
            }

            VStack(spacing: 8) {
                Button {
                    BojiHaptics.tick()
                    BojiSystemLinks.openWatchApp()
                } label: {
                    Text("打开「Watch」应用")
                }
                .buttonStyle(BojiAiryPrimaryButtonStyle())
            }
            .padding(.horizontal, 22)
            .padding(.top, 10)
            .padding(.bottom, 16)
        }
        .background(BojiColor.pageBackground.ignoresSafeArea())
        .presentationDetents([.large])
        .bojiSheetRadius(32)
    }
}

// MARK: - #15 日报章节导航（数据模型）

struct BojiReportBookmark: Identifiable, Equatable {
    let id: String
    let title: String
}

// BUILD180：右侧书签条 BojiReportBookmarkRail 已删除，改为日报顶部吸顶章节标签栏（Boji180Report.swift）。

/// 日报章节标题去掉英文眉标后的统一锚点 ID。
enum BojiReportAnchor {
    static let cover = "report-anchor-cover"
    static let findings = "report-anchor-findings"
    static let review = "report-anchor-review"
    static let tomorrow = "report-anchor-tomorrow"
    static let evidence = "report-anchor-evidence"
    static let data = "report-anchor-data"
}

// MARK: - #17 身体页：环形仪表与区间刻度

/// 3/4 圆环仪表：用于静息心率、HRV、运动时长。值为空时显示「—」并只画轨道。
struct BojiMetricRingGauge: View {
    let title: String
    let value: Double?
    let unit: String
    let range: ClosedRange<Double>
    let tint: Color
    var caption: String? = nil

    private var fraction: Double {
        guard let value, range.upperBound > range.lowerBound else { return 0 }
        return min(1, max(0, (value - range.lowerBound) / (range.upperBound - range.lowerBound)))
    }

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle()
                    .trim(from: 0, to: 0.75)
                    .stroke(BojiColor.textTertiary.opacity(0.16), style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(135))
                Circle()
                    .trim(from: 0, to: 0.75 * fraction)
                    .stroke(LinearGradient(colors: [tint.opacity(0.55), tint], startPoint: .leading, endPoint: .trailing),
                            style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(135))
                    .animation(.smooth(duration: 0.6), value: fraction)
                VStack(spacing: 0) {
                    Text(value.map { "\(Int($0.rounded()))" } ?? "—")
                        .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(value == nil ? BojiColor.zeroValueInk : BojiColor.textPrimary)
                        .contentTransition(.numericText())
                    Text(unit)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(BojiColor.textTertiary)
                }
            }
            .frame(width: 76, height: 76)
            VStack(spacing: 2) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                if let caption {
                    Text(caption)
                        .font(.caption2)
                        .foregroundStyle(BojiColor.textTertiary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// 一条细刻度尺 + 当前值的圆点，用来一眼看出体脂率 / BMI 落在哪个区间。
struct BojiRangeMarker: View {
    let value: Double?
    let range: ClosedRange<Double>
    /// 刻度上的分段（颜色从左到右）。
    var zones: [Color] = [BojiColor.actionBlue.opacity(0.45), BojiColor.emerald.opacity(0.7), Color.orange.opacity(0.6), Color.red.opacity(0.55)]

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            ZStack(alignment: .leading) {
                HStack(spacing: 2) {
                    ForEach(Array(zones.enumerated()), id: \.offset) { _, color in
                        Capsule().fill(color).frame(height: 4)
                    }
                }
                if let value {
                    let t = min(1, max(0, (value - range.lowerBound) / max(0.0001, range.upperBound - range.lowerBound)))
                    Circle()
                        .fill(BojiColor.inkPrimary)
                        .frame(width: 10, height: 10)
                        .overlay(Circle().stroke(BojiColor.cardSurface, lineWidth: 2))
                        .offset(x: max(0, min(width - 10, width * t - 5)))
                        .animation(.easeOut(duration: 0.28), value: value)
                }
            }
            .frame(height: 10)
        }
        .frame(height: 10)
        .accessibilityHidden(true)
    }
}

// BUILD180 #9：系统拖放（onDrag / onDrop）排序已换成 B180ReorderableStack（长按直接拖，其它卡片实时让位），见 Boji180Training.swift。

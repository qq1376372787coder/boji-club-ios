import SwiftUI

// MARK: - AirPods 权限 / 校准 / 点头摇头自检子页

/// 权限与校准：与 Club AI 主页同族（无灰白双边卡片 + 共享行组件 + 实时点头/摇头自检测试）。
struct BojiAirPodsSettingsView: View {
    @EnvironmentObject private var airpods: BojiAirPodsMotionService
    @AppStorage("boji.sense.airpods.headDownSensitivity") private var sensitivity = 1
    @AppStorage("boji.sense.airpods.treadmillSkipHeadDown") private var treadmillSkipHeadDown = true
    @State private var selfTestFeedback: String?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var heroVisible = false
    /// 头图只在「真的在收姿态帧 + 页面可见 + App 在前台 + 没开减弱动效」时逐帧刷新。
    /// 旧实现无条件 30fps 常驻，哪怕耳机没连、页面在后台，也一直在重绘整张头图。
    private var heroAnimating: Bool {
        heroVisible && scenePhase == .active && !reduceMotion && airpods.isStreamingHeadMotion
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                statusCard
                airpodsEmeraldHeroCard
                gestureSelfTestCard
                headMotionCard
                reminderCard
            }
            // 整页统一 21：列表卡片不再自己垫边距，玻璃大卡片也落在同一条线上。
            .padding(.vertical, 16)
            .clubPageCardMargin()
        }
        .background(Color.appBackground.ignoresSafeArea())
        .navigationTitle("AirPods")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { airpods.startHeadPreview(allowSimulatorFallback: true) }
        .onDisappear { airpods.stopHeadPreviewIfIdle() }
    }

    // MARK: 卡片 (严格对标 IMG_2517.PNG：顶部运动与健身状态 + 翡翠绿上彩下白一体头图卡 + 实时头部动作黑胶囊按钮)

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            AppListCard {
                HStack(spacing: ListMetrics.iconTitleSpacing) {
                    Image(systemName: "figure.run")
                        .font(.system(size: ListMetrics.iconSize, weight: .medium))
                        .foregroundStyle(BojiColor.textPrimary)
                        .frame(width: ListMetrics.iconColumnWidth)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("运动与健身")
                            .font(.system(size: ListMetrics.titleFontSize))
                            .foregroundStyle(BojiColor.textPrimary)
                        Text(needsMotionPermission ? "需开启权限" : "已启用")
                            .font(.system(size: ListMetrics.subtitleFontSize))
                            .foregroundStyle(BojiColor.textSecondary)
                    }

                    Spacer()

                    if !needsMotionPermission {
                        Image(systemName: "checkmark")
                            .font(.system(size: ListMetrics.chevronSize, weight: .semibold))
                            .foregroundStyle(BojiColor.emerald)
                    } else {
                        BojiStatusDot(text: statusLabel, color: BojiColor.actionRed)
                    }
                }
                .frame(minHeight: ListMetrics.rowHeight)
                .padding(.leading, ListMetrics.horizontalPadding)
                .padding(.trailing, ListMetrics.horizontalPadding)

                if needsMotionPermission {
                    AppListHairline()
                    HStack {
                        Button {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        } label: {
                            ClubInlineActionLabel(title: "去系统设置开启「运动与健身」权限", symbol: "gearshape")
                        }
                        .buttonStyle(.bojiTap)
                        Spacer()
                    }
                    .padding(.horizontal, ListMetrics.horizontalPadding)
                    .padding(.vertical, 12)
                }
            }

            Text("点头确认一组，跑步低头时提醒")
                .font(.footnote)
                .foregroundStyle(BojiColor.textSecondary)
                .padding(.horizontal, 6)
        }
    }

    private var airpodsEmeraldHeroCard: some View {
        VStack(spacing: 0) {
            // 20fps 足够表达「在跟动作」，比 30fps 省三分之一的重绘；不在收帧时直接停住。
            TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: !heroAnimating)) { context in
                let t = heroAnimating ? context.date.timeIntervalSinceReferenceDate : 0
                let pitchTilt = max(-18, min(18, airpods.currentPitchDeg * 0.65))
                let yawTilt = max(-22, min(22, airpods.currentYawDeg * 0.65))
                ZStack {
                    LinearGradient(
                        colors: [
                            Color(red: 0.05, green: 0.07, blue: 0.11),
                            Color(red: 0.09, green: 0.13, blue: 0.20)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )

                    RadialGradient(
                        colors: [Color(red: 0.24, green: 0.56, blue: 0.96).opacity(0.28), Color.clear],
                        center: UnitPoint(x: 0.5 + sin(t * 0.7) * 0.12, y: 0.48),
                        startRadius: 10,
                        endRadius: 140
                    )

                    ForEach(0..<3, id: \.self) { ring in
                        let progress = (t * 0.42 + Double(ring) / 3.0).truncatingRemainder(dividingBy: 1.0)
                        Circle()
                            .stroke(Color.white.opacity((1.0 - progress) * 0.26), lineWidth: 1.2)
                            .frame(width: 66 + CGFloat(progress) * 140, height: 66 + CGFloat(progress) * 140)
                    }

                    VStack(spacing: 8) {
                        Image(systemName: "airpodspro")
                            .font(.system(size: 54, weight: .medium))
                            .foregroundStyle(
                                LinearGradient(
                                    colors: [.white, Color.white.opacity(0.72)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .shadow(color: Color(red: 0.32, green: 0.68, blue: 1.0).opacity(0.45), radius: 16, y: 4)
                            .rotation3DEffect(.degrees(yawTilt), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
                            .rotation3DEffect(.degrees(pitchTilt), axis: (x: 1, y: 0, z: 0), perspective: 0.5)

                        Text(heroStageBadge)
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .tracking(1.2)
                            .foregroundStyle(Color.white.opacity(0.82))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Color.white.opacity(0.12), in: Capsule())
                    }
                }
                .frame(height: 176)
                .clipped()
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("AirPods 空间姿态感知")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(BojiColor.textPrimary)

                Text(airpods.hasConfirmedNonMotionHeadphone
                     ? "当前已连接普通耳机，不支持头部姿态传感器。佩戴 AirPods Pro / Max / 第 3 代或第 4 代后，将自动开启点头确认与跑姿监测。"
                     : "佩戴支持头部追踪的 AirPods（Pro / Max / 3 代 / 4 代），力量训练完一组轻点头即可记组（低头看表不误触），跑步前 25 秒自动学习抬头基线。")
                    .font(.subheadline)
                    .foregroundStyle(BojiColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .lineSpacing(3)
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(BojiColor.cardSurface)
        }
        .clipShape(RoundedRectangle(cornerRadius: ListMetrics.cardCornerRadius, style: .continuous))
        .modifier(BojiDeepShadowModifier())
        .clubViewportVisibility($heroVisible)
    }

    private var heroStageBadge: String {
        if airpods.isStreamingHeadMotion { return "空间姿态实时追踪中" }
        if airpods.isMotionHeadphoneConnected { return "支持头部追踪，已就绪" }
        if airpods.isHeadphoneRouteActive && airpods.hasConfirmedNonMotionHeadphone { return "普通耳机，不支持头部追踪" }
        return "等待 AIRPODS 接入"
    }

    private var headMotionCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("实时头部姿态与基准")
                .font(.headline.weight(.bold))
                .foregroundStyle(BojiColor.textPrimary)
                .padding(.horizontal, 4)

            BojiGlassCard(radius: 22, padding: 18) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 10) {
                        Image(systemName: "airpodspro")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(BojiColor.textSecondary)
                        Text("跑步前 25 秒自动学习平视基线，也可随时手动校零。")
                            .font(.subheadline)
                            .foregroundStyle(BojiColor.textSecondary)
                        Spacer(minLength: 0)
                        BojiStatusDot(
                            text: statusLabel,
                            color: airpods.isStreamingHeadMotion
                                ? BojiColor.emerald
                                : (airpods.hasConfirmedNonMotionHeadphone ? .orange : BojiColor.textTertiary)
                        )
                    }

                    HStack(spacing: 12) {
                        Button {
                            BojiHaptics.selection()
                            airpods.startHeadPreview(allowSimulatorFallback: true)
                            airpods.calibrateNeutralBaseline()
                            selfTestFeedback = "正在采样 1.4 秒头部基准，请自然平视前方…"
                        } label: {
                            Text(airpods.calibration.isCalibrated ? "重新校零" : "平视校零")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(BojiColor.invertedInk)
                                .padding(.horizontal, 18)
                                .padding(.vertical, 10)
                                .background(BojiColor.inkPrimary, in: Capsule())
                        }
                        .buttonStyle(.bojiTap)

                        Spacer()

                        // 角度已不再是 @Published（逐帧发布会拖垮整条视图链）。
                        // 这三个数字自己按 4Hz 读取当前值即可，不惊动任何 ObservableObject。
                        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                            HStack(spacing: 12) {
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text("俯仰")
                                        .font(.caption2)
                                        .foregroundStyle(BojiColor.textTertiary)
                                    angleValue(airpods.currentPitchDeg)
                                }
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text("侧倾")
                                        .font(.caption2)
                                        .foregroundStyle(BojiColor.textTertiary)
                                    angleValue(airpods.currentRollDeg)
                                }
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text("偏航")
                                        .font(.caption2)
                                        .foregroundStyle(BojiColor.textTertiary)
                                    angleValue(airpods.currentYawDeg)
                                }
                            }
                        }
                    }

                    if airpods.calibration.isCalibrated {
                        Text(String(format: "已手动校准平视零点（俯仰 %.1f°，侧倾 %.1f°）", airpods.calibration.neutralPitchDeg, airpods.calibration.neutralRollDeg))
                            .font(.caption)
                            .foregroundStyle(BojiColor.textTertiary)
                    }
                }
            }
        }
    }

    private var gestureSelfTestCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            AppListCard {
                ClubListToggleRow(symbol: "airpodspro", title: "用 AirPods 点头确认", isOn: $airpods.nodConfirmEnabled)
                AppListHairline()
                if airpods.pendingConfirmation != nil {
                    BojiSenseSetConfirmationBanner(airpods: airpods)
                } else {
                    ClubListActionRow(symbol: "checkmark.seal", title: "发起一次点头/摇头测试",
                                      statusText: airpods.hasConfirmedNonMotionHeadphone ? "需空间音频耳机" : "开始测试",
                                      showsChevron: true) {
                        BojiHaptics.medium()
                        selfTestFeedback = airpods.hasConfirmedNonMotionHeadphone
                            ? "当前耳机不支持头部追踪，请佩戴 AirPods Pro / Max / 3 / 4 后再试"
                            : "测试已启动：自然轻点一次头确认，或左右摇头取消"
                        airpods.presentSetConfirmation(
                            title: "AirPods 动作自检：卧推 60kg × 10",
                            subtitle: "自然轻点一次头确认，或左右摇头取消",
                            sourceBadge: "耳机自检",
                            onConfirm: {
                                BojiHaptics.success()
                                selfTestFeedback = "自检通过：已成功识别「点头确认」！"
                            },
                            onReject: {
                                BojiHaptics.warning()
                                selfTestFeedback = "自检通过：已成功识别「摇头取消」！"
                            }
                        )
                    }
                }

                if let status = airpods.lastGestureStatus ?? selfTestFeedback {
                    AppListHairline()
                    HStack(spacing: 8) {
                        Image(systemName: "waveform")
                            .font(.system(size: ListMetrics.subtitleFontSize, weight: .semibold))
                            .foregroundStyle(BojiColor.emerald)
                        Text(status)
                            .font(.system(size: ListMetrics.subtitleFontSize))
                            .foregroundStyle(BojiColor.textPrimary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, ListMetrics.horizontalPadding)
                    .padding(.vertical, 12)
                }
            }

            Text("自然轻点头记下这一组，摇头去表上改；低头看表超过 0.85 秒不会误触")
                .font(.footnote)
                .foregroundStyle(BojiColor.textSecondary)
                .padding(.horizontal, 6)
        }
    }

    private var reminderCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            ClubAISectionHeader(title: "跑步姿态提醒设置")
                .padding(.horizontal, ListMetrics.sectionHeaderInset)
            AppListCard {
                ClubListCustomRow {
                    HStack {
                        Text("低头提醒灵敏度")
                            .font(.system(size: ListMetrics.titleFontSize))
                            .foregroundStyle(BojiColor.textPrimary)
                        Spacer()
                        Picker("低头提醒灵敏度", selection: $sensitivity) {
                            Text("敏感").tag(0)
                            Text("标准").tag(1)
                            Text("宽松").tag(2)
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                    }
                }
                AppListHairline()
                ClubListToggleRow(symbol: "figure.run.treadmill", title: "跑步机上不提醒低头", isOn: $treadmillSkipHeadDown)
                AppListHairline()
                ClubAICaption(text: "在跑步机上看手机或仪表盘属于正常视线，开启后室内跑不触发低头语音提醒。")
                    .padding(.horizontal, ListMetrics.horizontalPadding)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: 数据

    private func angleValue(_ value: Double) -> some View {
        Text(String(format: "%.1f°", value))
            .font(.subheadline)
            .monospacedDigit()
            .foregroundStyle(BojiColor.textSecondary)
    }

    private var needsMotionPermission: Bool {
        airpods.authorizationDenied || airpods.linkState == .unauthorized
    }

    /// 姿态检测状态。与「耳机是否连上」分开：耳机连着但没做姿态检测时不再报「等待连接」。
    private var statusLabel: String {
        BojiSenseStatusKit.airpodsMotionText(airpods)
    }
}

// MARK: - 关于

/// 关于自动识别：三段说明，Club AI 卡片。
struct BojiSenseAboutView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                aboutSection(
                    title: "BOJI Q1.0 能做什么",
                    text: "戴上 Apple Watch 训练时，端侧动作识别模型 \(BojiQ1ModelIdentity.shortTitle) 通过四元数重力对齐坐标系、个人发力指纹自学习与 VBT 末段掉速分析自动判组与计次（弯举、推肩、高位下拉、坐姿划船、侧平举、前平举、绳索下压支持高精度自动计次；卧推、深蹲等给出参考次数并在你确认或微调后自动校准个人指纹；组间休息 15 秒后提前开练也能无缝承接）。腿举、平板支撑等手腕静止类动作如实标为手动记录，避免误报。戴着支持头部追踪的 AirPods（AirPods Pro / Max / 3 代 / 4 代），可用自然轻点头确认、摇头取消（低头看表不误触）；跑步时前 25 秒自动学习抬头基线并监测低头与步频衰减。"
                )
                aboutSection(
                    title: "数据怎么用",
                    text: "识别与样本只在你的 iPhone / Apple Watch 本机处理。默认不会上传原始传感器轨迹。你可在「动作数据」里自行导出给开发者。"
                )
                aboutSection(
                    title: "它不会做什么",
                    text: "不会未经确认直接篡改你的训练记录。若你摇头取消，这一组不会写入训练记录；10 秒确认窗口随时可轻点修改次数与重量，超时也不会自动记入。"
                )
            }
            .padding(.vertical, 16)
            .clubPageCardMargin()
        }
        .background(Color.appBackground.ignoresSafeArea())
        .navigationTitle("关于自动识别")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func aboutSection(title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ClubAISectionHeader(title: title)
                .padding(.horizontal, ListMetrics.sectionHeaderInset)
            BojiGlassCard {
                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(BojiColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - iPhone 端 Apple Watch 配对与使用教程页（对标大厂穿戴引导体验）

struct BojiAppleWatchGuideView: View {
    @EnvironmentObject private var watchSync: BojiWatchSyncService
    @EnvironmentObject private var health: HealthDataService
    @EnvironmentObject private var store: AppStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var heroVisible = false
    @State private var showWatchInstallGuide = false
    @State private var showHealthConnectGuide = false
    /// 教程页头图同理：离开页面 / 进后台 / 开了减弱动效就停帧。
    private var guideAnimating: Bool { heroVisible && scenePhase == .active && !reduceMotion }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                VStack(spacing: 0) {
                    TimelineView(.animation(minimumInterval: 1.0 / 15.0, paused: !guideAnimating)) { context in
                        let t = guideAnimating ? context.date.timeIntervalSinceReferenceDate : 0
                        let pulse = 0.88 + 0.14 * sin(t * 2.2)
                        ZStack {
                            LinearGradient(
                                colors: [
                                    Color(red: 0.06, green: 0.08, blue: 0.12),
                                    Color(red: 0.10, green: 0.16, blue: 0.20)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                            Circle()
                                .fill(BojiColor.emerald.opacity(0.20))
                                .frame(width: 112, height: 112)
                                .scaleEffect(pulse)
                                .blur(radius: 18)
                                .offset(x: -50)

                            HStack(spacing: 20) {
                                Image(systemName: "applewatch.radiowaves.left.and.right")
                                    .font(.system(size: 48, weight: .medium))
                                    .foregroundStyle(BojiColor.emerald)
                                    .scaleEffect(0.96 + 0.04 * sin(t * 2.2))

                                HStack(spacing: 5) {
                                    ForEach(0..<3, id: \.self) { idx in
                                        let wave = (sin(t * 3.6 - Double(idx) * 0.9) + 1) * 0.5
                                        Circle()
                                            .fill(BojiColor.emerald.opacity(0.30 + wave * 0.70))
                                            .frame(width: 5.5, height: 5.5)
                                    }
                                }

                                Image(systemName: "iphone.gen3")
                                    .font(.system(size: 44, weight: .light))
                                    .foregroundStyle(Color.white.opacity(0.90))
                            }
                        }
                        .frame(height: 164)
                        .clipped()
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Apple Watch 腕上健身搭档")
                            .font(.system(size: 22, weight: .bold))
                            .foregroundStyle(BojiColor.textPrimary)
                        Text("手机放柜子里也能练，回来自动同步")
                            .font(.subheadline)
                            .foregroundStyle(BojiColor.textSecondary)
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(BojiColor.cardSurface)
                }
                .clipShape(RoundedRectangle(cornerRadius: ListMetrics.cardCornerRadius, style: .continuous))
                .modifier(BojiDeepShadowModifier())
                .clubViewportVisibility($heroVisible)

                VStack(alignment: .leading, spacing: 8) {
                    ClubAISectionHeader(title: "连接状态自检（3 步）")
                        .padding(.horizontal, ListMetrics.sectionHeaderInset)
                    AppListCard {
                        checkRow(
                            step: "1",
                            title: "配对 Apple Watch",
                            detail: watchSync.isPaired ? "已检测到配对的 Apple Watch" : "请先在系统「Watch」App 配对你的手表",
                            ok: watchSync.isPaired
                        )
                        AppListHairline()
                        checkRow(
                            step: "2",
                            title: "安装薄肌俱乐部 Watch 端",
                            detail: watchSync.isWatchAppInstalled ? "手表端已安装并可接收训练计划" : "打开 iPhone「Watch」App，下滑安装 BOJI CLUB",
                            ok: watchSync.isWatchAppInstalled
                        )
                        // BUILD178f #10：一键打开 iPhone 上的「Watch」App（配对、安装手表端都在那里）。
                        if !watchSync.isPaired || !watchSync.isWatchAppInstalled {
                            AppListHairline()
                            Button {
                                BojiHaptics.tick()
                                showWatchInstallGuide = true
                            } label: {
                                Label(watchSync.isPaired ? "查看手表安装指南" : "查看手表配对与安装指南", systemImage: "applewatch")
                            }
                            .buttonStyle(BojiAiryPrimaryButtonStyle(height: 46))
                            .padding(.horizontal, ListMetrics.horizontalPadding)
                            .padding(.vertical, 12)
                        }
                        AppListHairline()
                        checkRow(
                            step: "3",
                            title: "开启 Apple 健康权限",
                            detail: health.enabled ? "已开启心率与体能训练读写权限" : "需要授权以同步手表心率、距离与热量",
                            ok: health.enabled
                        )
                        if !health.enabled {
                            AppListHairline()
                            Button {
                                BojiHaptics.tick()
                                showHealthConnectGuide = true
                            } label: {
                                Text("开启 Apple 健康授权")
                            }
                            .buttonStyle(BojiAiryPrimaryButtonStyle(height: 46))
                            .padding(.horizontal, ListMetrics.horizontalPadding)
                            .padding(.vertical, 12)
                        }
                    }
                }

                // BUILD196 #9：「自动识别组数」开关、立即同步、体验一下都在 Apple Watch 页里，教程页只讲怎么用。
                VStack(alignment: .leading, spacing: 8) {
                    ClubAISectionHeader(title: "上手指南")
                        .padding(.horizontal, ListMetrics.sectionHeaderInset)
                    AppListCard {
                        guideStep(symbol: "arrow.left.arrow.right", title: "三页左右滑屏操作", detail: "中间记组，左滑控制，右滑换动作")
                        AppListHairline()
                        guideStep(symbol: "digitalcrown.arrow.clockwise", title: "旋转表冠调重量与次数", detail: "轻点手表上的「kg」或「次」卡片，旋转数码表冠即可单手快速微调。")
                        AppListHairline()
                        guideStep(symbol: "airpodspro", title: "搭配 AirPods 解放双手", detail: "点头一次确认记组，摇头一次取消")
                        AppListHairline()
                        guideStep(symbol: "lock.shield", title: "离线储物柜模式", detail: "手机不在身边也能记，回来自动补上")
                    }
                }
            }
            .padding(.vertical, 16)
            .clubPageCardMargin()
            .padding(.bottom, 28)
        }
        .background(Color.appBackground.ignoresSafeArea())
        .navigationTitle("使用教程")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showWatchInstallGuide) { BojiWatchInstallGuideSheet() }
        .sheet(isPresented: $showHealthConnectGuide) { BojiHealthConnectSheet() }
        .onAppear {
            watchSync.syncPlan(from: store, on: Date())
        }
    }

    private func checkRow(step: String, title: String, detail: String, ok: Bool) -> some View {
        HStack(spacing: ListMetrics.iconTitleSpacing) {
            ZStack {
                Circle()
                    .fill(ok ? BojiColor.emerald.opacity(0.15) : BojiColor.subtleSurface)
                    .frame(width: ListMetrics.iconColumnWidth, height: ListMetrics.iconColumnWidth)
                if ok {
                    Image(systemName: "checkmark")
                        .font(.system(size: ListMetrics.subtitleFontSize, weight: .bold))
                        .foregroundStyle(BojiColor.emerald)
                } else {
                    Text(step)
                        .font(.system(size: ListMetrics.subtitleFontSize, weight: .bold).monospacedDigit())
                        .foregroundStyle(BojiColor.textSecondary)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: ListMetrics.titleFontSize))
                    .foregroundStyle(BojiColor.textPrimary)
                Text(detail)
                    .font(.system(size: ListMetrics.subtitleFontSize))
                    .foregroundStyle(BojiColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
        }
        .frame(minHeight: ListMetrics.rowHeightWithSubtitle)
        .padding(.leading, ListMetrics.horizontalPadding)
        .padding(.trailing, ListMetrics.horizontalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func guideStep(symbol: String, title: String, detail: String) -> some View {
        HStack(alignment: .center, spacing: ListMetrics.iconTitleSpacing) {
            Image(systemName: symbol)
                .font(.system(size: ListMetrics.iconSize, weight: .medium))
                .foregroundStyle(BojiColor.textPrimary)
                .frame(width: ListMetrics.iconColumnWidth)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: ListMetrics.titleFontSize))
                    .foregroundStyle(BojiColor.textPrimary)
                Text(detail)
                    .font(.system(size: ListMetrics.subtitleFontSize))
                    .foregroundStyle(BojiColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: ListMetrics.rowHeightWithSubtitle)
        .padding(.leading, ListMetrics.horizontalPadding)
        .padding(.trailing, ListMetrics.horizontalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - 「穿戴设备」二级页（从「我的」页进入，收拢 Apple Watch 与 AirPods 两个入口）

/// 一级页只保留一个「穿戴设备」行；配对、权限校准与自检都放在这里。
/// 与「我的」页共用 `ClubAINavRow`，图标列、标题字号、状态点、chevron 完全同规格。
struct BojiWearablesHubView: View {
    @EnvironmentObject private var watchSync: BojiWatchSyncService
    @EnvironmentObject private var airpods: BojiAirPodsMotionService

    // BUILD196 #8 #9：穿戴设备只是目录，两行：Apple Watch / AirPods。
    // 「识别实测」并进 Apple Watch 页（同一套识别，原来拆成两个入口像两个功能）。
    // 分隔线和「我的」页一样自绘 1/scale 细线（原来漏关系统分隔线，3x 屏上是 1pt 深灰线）。
    var body: some View {
        List {
            Section {
                NavigationLink {
                    BojiAppleWatchPage196()
                        .clubPushDestination132()
                        .toolbar(.hidden, for: .tabBar)
                } label: {
                    ClubAINavRow(symbol: "applewatch", title: "Apple Watch", showsChevron: false) {
                        BojiWatchStatusDot()
                    }
                }
                .clubSettingsRowChrome()
                .clubSettingsRowDivider()

                NavigationLink {
                    BojiAirPodsSettingsView()
                        .clubPushDestination132()
                        .toolbar(.hidden, for: .tabBar)
                } label: {
                    ClubAINavRow(symbol: "airpodspro", title: "AirPods 姿态检测", showsChevron: false) {
                        BojiStatusDot(
                            text: BojiSenseStatusKit.airpodsText(airpods),
                            color: BojiSenseStatusKit.airpodsColor(airpods)
                        )
                    }
                }
                .clubSettingsRowChrome()
                .listRowSeparator(.hidden)
            } footer: {
                Text("手表：\(BojiQ1ModelIdentity.displayTitle)、个人发力指纹、自动识别与配对教程都在 Apple Watch 里；耳机：点头确认和跑姿提醒在 AirPods 里。")
            }
        }
        .clubSettingsListChrome()
        .listRowSeparator(.hidden)
        .modifier(SoftTopScrollEdge())
        .navigationTitle("穿戴设备")
        .navigationBarTitleDisplayMode(.inline)
    }
}

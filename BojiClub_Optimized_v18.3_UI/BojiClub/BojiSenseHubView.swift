import SwiftUI

// MARK: - AirPods 与耳机语音教练设置页（与「我的」页 100% 同规格：0.33pt 极细分隔线、纯单色图标、统一行高与呼吸感）

struct BojiAirPodsSettingsView: View {
    @EnvironmentObject private var airpods: BojiAirPodsMotionService
    @ObservedObject private var voiceCoach = BojiVoiceCoach221.shared
    @AppStorage("boji.sense.airpods.headDownSensitivity") private var sensitivity = 1
    @AppStorage("boji.sense.airpods.treadmillSkipHeadDown") private var treadmillSkipHeadDown = true

    private var needsMotionPermission: Bool {
        airpods.authorizationDenied || airpods.linkState == .unauthorized
    }

    private var connectionSubtitle: String {
        if airpods.isMotionHeadphoneConnected || airpods.isStreamingHeadMotion {
            return "已就绪，支持语音教练与跑姿追踪"
        }
        if airpods.isHeadphoneConnected {
            return "语音教练已就绪，仅耳机内播报"
        }
        return "连接任意 AirPods 或蓝牙耳机即可使用语音教练"
    }

    var body: some View {
        List {
            // MARK: 连接状态
            Section {
                AppListRow(
                    symbol: "airpodspro",
                    title: "耳机连接",
                    subtitle: connectionSubtitle,
                    showsChevron: false
                ) {
                    BojiStatusDot(
                        text: BojiSenseStatusKit.airpodsText(airpods),
                        color: BojiSenseStatusKit.airpodsColor(airpods)
                    )
                }
                .clubSettingsRowChrome()
                .listRowSeparator(.hidden)
            }

            // MARK: 力量训练语音教练（支持所有耳机，自动压低音乐音量，绝不手机外放）
            Section {
                airpodsToggleRow(
                    symbol: "waveform",
                    title: "耳机语音播报",
                    subtitle: "仅连接耳机时播报，自动压低音乐音量",
                    isOn: $voiceCoach.voiceCoachEnabled
                )
                .clubSettingsRowChrome()
                .clubSettingsRowDivider()

                if voiceCoach.voiceCoachEnabled {
                    airpodsToggleRow(
                        symbol: "applewatch.radiowaves.left.and.right",
                        title: "自动识别播报",
                        subtitle: "识别动作、记组确认与新纪录实时播报",
                        isOn: $voiceCoach.announceAutoDetect
                    )
                    .clubSettingsRowChrome()
                    .clubSettingsRowDivider()

                    airpodsToggleRow(
                        symbol: "timer",
                        title: "智能休息提醒",
                        subtitle: "同步休息提前量、结束与心率回落语音",
                        isOn: $voiceCoach.announceRestTimer
                    )
                    .clubSettingsRowChrome()
                    .clubSettingsRowDivider()

                    HStack(spacing: ListMetrics.iconTitleSpacing) {
                        Image(systemName: "text.bubble")
                            .font(.system(size: ListMetrics.iconSize, weight: .medium))
                            .foregroundStyle(BojiColor.textPrimary)
                            .frame(width: ListMetrics.iconColumnWidth, height: ListMetrics.iconColumnWidth)
                        Text("播报风格")
                            .font(.system(size: ListMetrics.titleFontSize, weight: .regular))
                            .foregroundStyle(BojiColor.textPrimary)
                        Spacer(minLength: 8)
                        Picker("播报风格", selection: $voiceCoach.conciseMode) {
                            Text("标准").tag(false)
                            Text("极简").tag(true)
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .tint(BojiColor.textSecondary)
                    }
                    .frame(minHeight: ListMetrics.rowHeight)
                    .clubSettingsRowChrome()
                    .clubSettingsRowDivider()
                }

                Button {
                    BojiHaptics.selection()
                    if voiceCoach.isSpeaking {
                        voiceCoach.stopAll()
                    } else {
                        voiceCoach.playPreviewSample()
                    }
                } label: {
                    AppListRow(
                        symbol: voiceCoach.isSpeaking ? "speaker.wave.3.fill" : "play.circle",
                        title: "试听语音教练",
                        subtitle: "台湾温柔女声  支持所有耳机",
                        showsChevron: false,
                        statusText: voiceCoach.isSpeaking ? "播报中" : "试听"
                    )
                }
                .buttonStyle(.plain)
                .clubSettingsRowChrome()
                .listRowSeparator(.hidden)
            } header: {
                Text("力量训练语音教练")
                    .font(.footnote)
                    .foregroundStyle(BojiColor.textSecondary)
                    .textCase(nil)
            } footer: {
                Text("仅在佩戴耳机时播报，手机外放绝不出声。拔下耳机后自动切回常规提示音与系统通知。")
                    .font(.footnote)
                    .foregroundStyle(BojiColor.textTertiary)
            }

            // MARK: 跑步姿态（需要支持空间音频头部追踪的 AirPods）
            Section {
                if needsMotionPermission {
                    Button {
                        BojiHaptics.tick()
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        AppListRow(
                            symbol: "figure.run",
                            title: "开启运动与健身权限",
                            subtitle: "用于跑步低头与疲劳姿态监测",
                            showsChevron: true,
                            statusText: "去开启"
                        )
                    }
                    .buttonStyle(.plain)
                    .clubSettingsRowChrome()
                    .clubSettingsRowDivider()
                }

                airpodsToggleRow(
                    symbol: "figure.run",
                    title: "低头提醒",
                    isOn: $airpods.headDownAlertEnabled
                )
                .clubSettingsRowChrome()
                .clubSettingsRowDivider()

                if airpods.headDownAlertEnabled {
                    HStack(spacing: ListMetrics.iconTitleSpacing) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: ListMetrics.iconSize, weight: .medium))
                            .foregroundStyle(BojiColor.textPrimary)
                            .frame(width: ListMetrics.iconColumnWidth, height: ListMetrics.iconColumnWidth)
                        Text("提醒灵敏度")
                            .font(.system(size: ListMetrics.titleFontSize, weight: .regular))
                            .foregroundStyle(BojiColor.textPrimary)
                        Spacer(minLength: 8)
                        Picker("提醒灵敏度", selection: $sensitivity) {
                            Text("敏感").tag(0)
                            Text("标准").tag(1)
                            Text("宽松").tag(2)
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .tint(BojiColor.textSecondary)
                    }
                    .frame(minHeight: ListMetrics.rowHeight)
                    .clubSettingsRowChrome()
                    .clubSettingsRowDivider()

                    airpodsToggleRow(
                        symbol: "figure.run.treadmill",
                        title: "跑步机上不提醒",
                        subtitle: "室内看仪表盘时不触发语音提醒",
                        isOn: $treadmillSkipHeadDown
                    )
                    .clubSettingsRowChrome()
                    .clubSettingsRowDivider()
                }

                airpodsToggleRow(
                    symbol: "waveform.path.ecg",
                    title: "跑姿与疲劳提醒",
                    isOn: $airpods.fatigueAlertEnabled
                )
                .clubSettingsRowChrome()
                .clubSettingsRowDivider()

                Button {
                    BojiHaptics.selection()
                    airpods.startHeadPreview(allowSimulatorFallback: true)
                    airpods.calibrateNeutralBaseline()
                    BojiToastCenter.shared.show("正在校准平视基准", detail: "请自然平视前方约 1.5 秒")
                } label: {
                    AppListRow(
                        symbol: "scope",
                        title: "校准平视基准",
                        showsChevron: false,
                        statusText: airpods.calibration.isCalibrated ? "已校准" : "自动"
                    )
                }
                .buttonStyle(.plain)
                .clubSettingsRowChrome()
                .listRowSeparator(.hidden)
            } header: {
                Text("跑步姿态")
                    .font(.footnote)
                    .foregroundStyle(BojiColor.textSecondary)
                    .textCase(nil)
            } footer: {
                Text("跑步姿态监测需要支持头部追踪的 AirPods（Pro / Max / 3 / 4），开跑时会自动学习平视基准。")
                    .font(.footnote)
                    .foregroundStyle(BojiColor.textTertiary)
            }
        }
        .clubSettingsListChrome()
        .listRowSeparator(.hidden)
        .navigationTitle("AirPods")
        .navigationBarTitleDisplayMode(.inline)
        .modifier(SoftTopScrollEdge())
        .onAppear { airpods.refreshAudioRouteNow() }
        .onDisappear {
            voiceCoach.stopAll()
            airpods.stopHeadPreviewIfIdle()
        }
    }

    private func airpodsToggleRow(symbol: String, title: String, subtitle: String? = nil, isOn: Binding<Bool>) -> some View {
        let hasSubtitle = !(subtitle ?? "").isEmpty
        return Toggle(isOn: isOn) {
            HStack(alignment: .center, spacing: ListMetrics.iconTitleSpacing) {
                Image(systemName: symbol)
                    .font(.system(size: ListMetrics.iconSize, weight: .medium))
                    .foregroundStyle(BojiColor.textPrimary)
                    .frame(width: ListMetrics.iconColumnWidth, height: ListMetrics.iconColumnWidth, alignment: .center)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: ListMetrics.titleFontSize, weight: .regular))
                        .foregroundStyle(BojiColor.textPrimary)
                        .lineLimit(1)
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
        .padding(.vertical, hasSubtitle ? 9 : 4)
        .frame(minHeight: hasSubtitle ? ListMetrics.rowHeightWithSubtitle : ListMetrics.rowHeight)
    }
}

// MARK: - Apple Watch 简洁使用指南（0.33pt 细分隔线，与「我的」页同族）

struct BojiAppleWatchGuideView: View {
    @State private var showWatchInstallGuide = false

    var body: some View {
        List {
            Section {
                guideRow(symbol: "arrow.left.arrow.right", title: "左右滑屏切换", detail: "中间记组，左滑控制，右滑切动作")
                    .clubSettingsRowDivider()
                guideRow(symbol: "digitalcrown.arrow.clockwise", title: "表冠微调数值", detail: "轻点重量或次数后旋转数码表冠")
                    .clubSettingsRowDivider()
                guideRow(symbol: "airpodspro", title: "搭配耳机语音播报", detail: "自动识别动作、确认记组与休息倒计时全程语音提醒")
                    .clubSettingsRowDivider()
                guideRow(symbol: "lock.shield", title: "离线储物柜模式", detail: "手机不在身边也能记录，回来自动同步")
                    .listRowSeparator(.hidden)
            } header: {
                Text("腕上操作")
                    .font(.footnote)
                    .foregroundStyle(BojiColor.textSecondary)
                    .textCase(nil)
            }

            Section {
                Button {
                    BojiHaptics.tick()
                    showWatchInstallGuide = true
                } label: {
                    AppListRow(
                        symbol: "applewatch.and.arrow.forward",
                        title: "安装与连接排障指南",
                        showsChevron: true
                    )
                }
                .buttonStyle(.plain)
                .clubSettingsRowChrome()
                .listRowSeparator(.hidden)
            } header: {
                Text("安装与连接")
                    .font(.footnote)
                    .foregroundStyle(BojiColor.textSecondary)
                    .textCase(nil)
            }
        }
        .clubSettingsListChrome()
        .listRowSeparator(.hidden)
        .navigationTitle("使用指南")
        .navigationBarTitleDisplayMode(.inline)
        .modifier(SoftTopScrollEdge())
        .sheet(isPresented: $showWatchInstallGuide) { BojiWatchInstallGuideSheet() }
    }

    private func guideRow(symbol: String, title: String, detail: String) -> some View {
        AppListRow(symbol: symbol, title: title, subtitle: detail, showsChevron: false)
            .padding(.vertical, 6)
            .clubSettingsRowChrome()
    }
}

// MARK: - 「穿戴设备」目录页（从「我的」进入，直达唯一 Apple Watch / AirPods 页）

struct BojiWearablesHubView: View {
    @EnvironmentObject private var watchSync: BojiWatchSyncService
    @EnvironmentObject private var airpods: BojiAirPodsMotionService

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
                    ClubAINavRow(symbol: "airpodspro", title: "AirPods", showsChevron: false) {
                        BojiStatusDot(
                            text: BojiSenseStatusKit.airpodsText(airpods),
                            color: BojiSenseStatusKit.airpodsColor(airpods)
                        )
                    }
                }
                .clubSettingsRowChrome()
                .listRowSeparator(.hidden)
            } footer: {
                Text("在这里统一管理 Apple Watch 自动识别与耳机语音教练及跑姿提醒。")
                    .font(.footnote)
                    .foregroundStyle(BojiColor.textTertiary)
            }
        }
        .clubSettingsListChrome()
        .listRowSeparator(.hidden)
        .modifier(SoftTopScrollEdge())
        .navigationTitle("穿戴设备")
        .navigationBarTitleDisplayMode(.inline)
    }
}

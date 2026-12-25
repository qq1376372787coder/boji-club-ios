import SwiftUI

// MARK: - AirPods 唯一设置页（原生 iOS InsetGrouped，合并全部开关与测试）

struct BojiAirPodsSettingsView: View {
    @EnvironmentObject private var airpods: BojiAirPodsMotionService
    @AppStorage("boji.sense.airpods.headDownSensitivity") private var sensitivity = 1
    @AppStorage("boji.sense.airpods.treadmillSkipHeadDown") private var treadmillSkipHeadDown = true
    @State private var selfTestFeedback: String?

    private var needsMotionPermission: Bool {
        airpods.authorizationDenied || airpods.linkState == .unauthorized
    }

    private var connectionSubtitle: String? {
        if airpods.isStreamingHeadMotion { return nil }
        if airpods.hasConfirmedNonMotionHeadphone { return "当前耳机不支持头部追踪，请佩戴 AirPods Pro / Max / 3 / 4" }
        if airpods.linkState == .unsupported { return "这台 iPhone 不支持耳机头部追踪" }
        if airpods.isMotionHeadphoneConnected { return "已就绪，训练时自动开启" }
        return "佩戴支持头部追踪的 AirPods 后可用"
    }

    var body: some View {
        List {
            // MARK: 连接状态（权限已开启时静默，不占额外卡片）
            Section {
                HStack(spacing: ListMetrics.iconTitleSpacing) {
                    Image(systemName: "airpodspro")
                        .font(.system(size: ListMetrics.iconSize, weight: .medium))
                        .foregroundStyle(BojiColor.textPrimary)
                        .frame(width: ListMetrics.iconColumnWidth)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("AirPods")
                            .font(.system(size: ListMetrics.titleFontSize, weight: .medium))
                            .foregroundStyle(BojiColor.textPrimary)
                        if let subtitle = connectionSubtitle {
                            Text(subtitle)
                                .font(.system(size: ListMetrics.subtitleFontSize))
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                    }
                    Spacer(minLength: 8)
                    BojiStatusDot(
                        text: BojiSenseStatusKit.airpodsText(airpods),
                        color: BojiSenseStatusKit.airpodsColor(airpods)
                    )
                }
                .frame(minHeight: connectionSubtitle == nil ? ListMetrics.rowHeight : ListMetrics.rowHeightWithSubtitle)
                .clubSettingsRowChrome()

                if needsMotionPermission {
                    Button {
                        BojiHaptics.tick()
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        HStack(spacing: ListMetrics.iconTitleSpacing) {
                            Image(systemName: "figure.run")
                                .font(.system(size: ListMetrics.iconSize, weight: .medium))
                                .foregroundStyle(.orange)
                                .frame(width: ListMetrics.iconColumnWidth)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("开启「运动与健身」权限")
                                    .font(.system(size: ListMetrics.titleFontSize))
                                    .foregroundStyle(BojiColor.textPrimary)
                                Text("用于识别点头手势与跑步姿态")
                                    .font(.system(size: ListMetrics.subtitleFontSize))
                                    .foregroundStyle(BojiColor.textSecondary)
                            }
                            Spacer(minLength: 8)
                            Text("去开启")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(BojiColor.timerAccent)
                            BojiDisclosureChevron()
                        }
                        .frame(minHeight: ListMetrics.rowHeightWithSubtitle)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .clubSettingsRowChrome()
                }
            }

            // MARK: 力量训练（点头确认记组 + 一键自检）
            Section {
                Toggle(isOn: $airpods.nodConfirmEnabled) {
                    HStack(spacing: ListMetrics.iconTitleSpacing) {
                        Image(systemName: "airpodspro")
                            .font(.system(size: ListMetrics.iconSize, weight: .medium))
                            .foregroundStyle(BojiColor.textPrimary)
                            .frame(width: ListMetrics.iconColumnWidth)
                        Text("点头确认记组")
                            .font(.system(size: ListMetrics.titleFontSize))
                            .foregroundStyle(BojiColor.textPrimary)
                    }
                }
                .tint(BojiColor.emerald)
                .clubSettingsRowChrome()

                if airpods.pendingConfirmation != nil {
                    BojiSenseSetConfirmationBanner(airpods: airpods)
                        .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                        .listRowBackground(BojiColor.cardSurface)
                } else {
                    Button {
                        BojiHaptics.medium()
                        if airpods.hasConfirmedNonMotionHeadphone {
                            selfTestFeedback = "当前耳机不支持头部追踪，请佩戴 AirPods Pro / Max / 3 / 4 后再试"
                        } else {
                            selfTestFeedback = "测试已开始：轻点一次头确认，或左右摇头取消"
                        }
                        airpods.presentSetConfirmation(
                            title: "手势测试：卧推 60kg × 10",
                            subtitle: "轻点一次头确认，左右摇头取消",
                            sourceBadge: "耳机测试",
                            onConfirm: {
                                BojiHaptics.success()
                                selfTestFeedback = "测试通过：已识别点头确认"
                            },
                            onReject: {
                                BojiHaptics.warning()
                                selfTestFeedback = "测试通过：已识别摇头取消"
                            }
                        )
                    } label: {
                        HStack(spacing: ListMetrics.iconTitleSpacing) {
                            Image(systemName: "checkmark.seal")
                                .font(.system(size: ListMetrics.iconSize, weight: .medium))
                                .foregroundStyle(BojiColor.textPrimary)
                                .frame(width: ListMetrics.iconColumnWidth)
                            Text("测试点头与摇头")
                                .font(.system(size: ListMetrics.titleFontSize))
                                .foregroundStyle(BojiColor.textPrimary)
                            Spacer(minLength: 8)
                            Text(airpods.hasConfirmedNonMotionHeadphone ? "不支持" : "开始测试")
                                .font(.system(size: ListMetrics.statusFontSize))
                                .foregroundStyle(BojiColor.timerAccent)
                            BojiDisclosureChevron()
                        }
                        .frame(minHeight: ListMetrics.rowHeight)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .clubSettingsRowChrome()
                }

                if let status = airpods.lastGestureStatus ?? selfTestFeedback {
                    HStack(spacing: 8) {
                        Image(systemName: "waveform")
                            .font(.system(size: ListMetrics.subtitleFontSize, weight: .semibold))
                            .foregroundStyle(BojiColor.emerald)
                        Text(status)
                            .font(.system(size: ListMetrics.subtitleFontSize))
                            .foregroundStyle(BojiColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 4)
                    .clubSettingsRowChrome()
                }
            } header: {
                Text("力量训练")
            } footer: {
                Text("做完一组后轻点头确认记组，摇头取消，低头看表不会误触。")
            }

            // MARK: 跑步姿态（低头提醒与子项渐进展开 + 疲劳提醒 + 平视校准）
            Section {
                Toggle(isOn: $airpods.headDownAlertEnabled) {
                    HStack(spacing: ListMetrics.iconTitleSpacing) {
                        Image(systemName: "figure.run")
                            .font(.system(size: ListMetrics.iconSize, weight: .medium))
                            .foregroundStyle(BojiColor.textPrimary)
                            .frame(width: ListMetrics.iconColumnWidth)
                        Text("低头提醒")
                            .font(.system(size: ListMetrics.titleFontSize))
                            .foregroundStyle(BojiColor.textPrimary)
                    }
                }
                .tint(BojiColor.emerald)
                .clubSettingsRowChrome()

                if airpods.headDownAlertEnabled {
                    HStack(spacing: ListMetrics.iconTitleSpacing) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: ListMetrics.iconSize, weight: .medium))
                            .foregroundStyle(BojiColor.textPrimary)
                            .frame(width: ListMetrics.iconColumnWidth)
                        Text("提醒灵敏度")
                            .font(.system(size: ListMetrics.titleFontSize))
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

                    Toggle(isOn: $treadmillSkipHeadDown) {
                        HStack(spacing: ListMetrics.iconTitleSpacing) {
                            Image(systemName: "figure.run.treadmill")
                                .font(.system(size: ListMetrics.iconSize, weight: .medium))
                                .foregroundStyle(BojiColor.textPrimary)
                                .frame(width: ListMetrics.iconColumnWidth)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("跑步机上不提醒")
                                    .font(.system(size: ListMetrics.titleFontSize))
                                    .foregroundStyle(BojiColor.textPrimary)
                                Text("室内跑步看仪表盘时不触发语音提醒")
                                    .font(.system(size: ListMetrics.subtitleFontSize))
                                    .foregroundStyle(BojiColor.textSecondary)
                            }
                        }
                    }
                    .tint(BojiColor.emerald)
                    .clubSettingsRowChrome()
                }

                Toggle(isOn: $airpods.fatigueAlertEnabled) {
                    HStack(spacing: ListMetrics.iconTitleSpacing) {
                        Image(systemName: "waveform.path.ecg")
                            .font(.system(size: ListMetrics.iconSize, weight: .medium))
                            .foregroundStyle(BojiColor.textPrimary)
                            .frame(width: ListMetrics.iconColumnWidth)
                        Text("跑姿与疲劳提醒")
                            .font(.system(size: ListMetrics.titleFontSize))
                            .foregroundStyle(BojiColor.textPrimary)
                    }
                }
                .tint(BojiColor.emerald)
                .clubSettingsRowChrome()

                Button {
                    BojiHaptics.selection()
                    airpods.startHeadPreview(allowSimulatorFallback: true)
                    airpods.calibrateNeutralBaseline()
                    BojiToastCenter.shared.show("正在校准平视基准", detail: "请自然平视前方约 1.5 秒")
                } label: {
                    HStack(spacing: ListMetrics.iconTitleSpacing) {
                        Image(systemName: "scope")
                            .font(.system(size: ListMetrics.iconSize, weight: .medium))
                            .foregroundStyle(BojiColor.textPrimary)
                            .frame(width: ListMetrics.iconColumnWidth)
                        Text("校准平视基准")
                            .font(.system(size: ListMetrics.titleFontSize))
                            .foregroundStyle(BojiColor.textPrimary)
                        Spacer(minLength: 8)
                        Text(airpods.calibration.isCalibrated ? "已校准" : "自动")
                            .font(.system(size: ListMetrics.statusFontSize))
                            .foregroundStyle(BojiColor.textTertiary)
                    }
                    .frame(minHeight: ListMetrics.rowHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .clubSettingsRowChrome()
            } header: {
                Text("跑步姿态")
            } footer: {
                Text("跑步开始时会自动学习你的平视基准，也可随时手动校准。")
            }
        }
        .clubSettingsListChrome()
        .navigationTitle("AirPods")
        .navigationBarTitleDisplayMode(.inline)
        .modifier(SoftTopScrollEdge())
        .onAppear { airpods.startHeadPreview(allowSimulatorFallback: true) }
        .onDisappear { airpods.stopHeadPreviewIfIdle() }
    }
}

// MARK: - Apple Watch 简洁使用指南（不含重复的状态自检与大动画图）

struct BojiAppleWatchGuideView: View {
    @State private var showWatchInstallGuide = false

    var body: some View {
        List {
            Section {
                guideRow(symbol: "arrow.left.arrow.right", title: "左右滑屏切换", detail: "中间记组，左滑控制，右滑切动作")
                guideRow(symbol: "digitalcrown.arrow.clockwise", title: "表冠微调数值", detail: "轻点重量或次数后，旋转数码表冠即可单手调整")
                guideRow(symbol: "airpodspro", title: "搭配 AirPods 点头确认", detail: "做完一组轻点头记入，摇头取消")
                guideRow(symbol: "lock.shield", title: "离线储物柜模式", detail: "手机放柜子里也能照常记录，回来后自动同步")
            } header: {
                Text("腕上操作")
            }

            Section {
                Button {
                    BojiHaptics.tick()
                    showWatchInstallGuide = true
                } label: {
                    HStack(spacing: ListMetrics.iconTitleSpacing) {
                        Image(systemName: "applewatch.and.arrow.forward")
                            .font(.system(size: ListMetrics.iconSize, weight: .medium))
                            .foregroundStyle(BojiColor.textPrimary)
                            .frame(width: ListMetrics.iconColumnWidth)
                        Text("安装与连接排障指南")
                            .font(.system(size: ListMetrics.titleFontSize))
                            .foregroundStyle(BojiColor.textPrimary)
                        Spacer(minLength: 8)
                        BojiDisclosureChevron()
                    }
                    .frame(minHeight: ListMetrics.rowHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .clubSettingsRowChrome()
            } header: {
                Text("安装与连接")
            }
        }
        .clubSettingsListChrome()
        .navigationTitle("使用指南")
        .navigationBarTitleDisplayMode(.inline)
        .modifier(SoftTopScrollEdge())
        .sheet(isPresented: $showWatchInstallGuide) { BojiWatchInstallGuideSheet() }
    }

    private func guideRow(symbol: String, title: String, detail: String) -> some View {
        HStack(alignment: .center, spacing: ListMetrics.iconTitleSpacing) {
            Image(systemName: symbol)
                .font(.system(size: ListMetrics.iconSize, weight: .medium))
                .foregroundStyle(BojiColor.textPrimary)
                .frame(width: ListMetrics.iconColumnWidth)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: ListMetrics.titleFontSize, weight: .medium))
                    .foregroundStyle(BojiColor.textPrimary)
                Text(detail)
                    .font(.system(size: ListMetrics.subtitleFontSize))
                    .foregroundStyle(BojiColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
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
                Text("在这里统一管理 Apple Watch 自动识别与 AirPods 手势及跑姿提醒。")
            }
        }
        .clubSettingsListChrome()
        .listRowSeparator(.hidden)
        .modifier(SoftTopScrollEdge())
        .navigationTitle("穿戴设备")
        .navigationBarTitleDisplayMode(.inline)
    }
}

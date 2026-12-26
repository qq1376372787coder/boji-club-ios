import SwiftUI

// MARK: - AirPods 唯一设置页（与「我的」页 100% 同规格：0.33pt 极细分隔线、纯单色图标、统一行高与呼吸感）

struct BojiAirPodsSettingsView: View {
    @EnvironmentObject private var airpods: BojiAirPodsMotionService
    @AppStorage("boji.sense.airpods.headDownSensitivity") private var sensitivity = 1
    @AppStorage("boji.sense.airpods.treadmillSkipHeadDown") private var treadmillSkipHeadDown = true
    @State private var selfTestFeedback: String?

    private var needsMotionPermission: Bool {
        airpods.authorizationDenied || airpods.linkState == .unauthorized
    }

    private var gestureFeedbackText: String? {
        airpods.lastGestureStatus ?? selfTestFeedback
    }

    private var connectionSubtitle: String? {
        if airpods.isStreamingHeadMotion { return nil }
        if airpods.hasConfirmedNonMotionHeadphone { return "当前耳机不支持头部追踪" }
        if airpods.linkState == .unsupported { return "这台 iPhone 不支持头部追踪" }
        if airpods.isMotionHeadphoneConnected { return "已就绪，训练时自动开启" }
        return "佩戴支持头部追踪的 AirPods 可用"
    }

    var body: some View {
        List {
            // MARK: 连接状态（权限已开启时静默，不占额外卡片）
            Section {
                AppListRow(
                    symbol: "airpodspro",
                    title: "AirPods",
                    subtitle: connectionSubtitle,
                    showsChevron: false
                ) {
                    BojiStatusDot(
                        text: BojiSenseStatusKit.airpodsText(airpods),
                        color: BojiSenseStatusKit.airpodsColor(airpods)
                    )
                }
                .clubSettingsRowChrome()
                .modifier(ConditionalSettingsRowDivider(shows: needsMotionPermission))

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
                            subtitle: "用于识别点头手势与跑步姿态",
                            showsChevron: true,
                            statusText: "去开启"
                        )
                    }
                    .buttonStyle(.plain)
                    .clubSettingsRowChrome()
                    .listRowSeparator(.hidden)
                }
            }

            // MARK: 力量训练（点头确认记组 + 一键自检）
            Section {
                airpodsToggleRow(
                    symbol: "airpodspro",
                    title: "点头确认记组",
                    isOn: $airpods.nodConfirmEnabled
                )
                .clubSettingsRowChrome()
                .clubSettingsRowDivider()

                if airpods.pendingConfirmation != nil {
                    BojiSenseSetConfirmationBanner(airpods: airpods)
                        .listRowInsets(EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14))
                        .listRowBackground(BojiColor.cardSurface)
                        .modifier(ConditionalSettingsRowDivider(shows: gestureFeedbackText != nil))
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
                        AppListRow(
                            symbol: "checkmark.seal",
                            title: "测试点头与摇头",
                            showsChevron: true,
                            statusText: airpods.hasConfirmedNonMotionHeadphone ? "不支持" : "开始测试"
                        )
                    }
                    .buttonStyle(.plain)
                    .clubSettingsRowChrome()
                    .modifier(ConditionalSettingsRowDivider(shows: gestureFeedbackText != nil))
                }

                if let status = gestureFeedbackText {
                    HStack(spacing: ListMetrics.iconTitleSpacing) {
                        Image(systemName: "waveform")
                            .font(.system(size: ListMetrics.iconSize, weight: .medium))
                            .foregroundStyle(BojiColor.emerald)
                            .frame(width: ListMetrics.iconColumnWidth, height: ListMetrics.iconColumnWidth)
                        Text(status)
                            .font(.system(size: ListMetrics.subtitleFontSize))
                            .foregroundStyle(BojiColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 10)
                    .clubSettingsRowChrome()
                    .listRowSeparator(.hidden)
                }
            } header: {
                Text("力量训练")
                    .font(.footnote)
                    .foregroundStyle(BojiColor.textSecondary)
                    .textCase(nil)
            } footer: {
                Text("做完一组后轻点头确认记组，摇头取消，低头看表不会误触。")
                    .font(.footnote)
                    .foregroundStyle(BojiColor.textTertiary)
            }

            // MARK: 跑步姿态（低头提醒与子项渐进展开 + 疲劳提醒 + 平视校准）
            Section {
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
                Text("跑步开始时会自动学习你的平视基准，也可随时手动校准。")
                    .font(.footnote)
                    .foregroundStyle(BojiColor.textTertiary)
            }
        }
        .clubSettingsListChrome()
        .listRowSeparator(.hidden)
        .navigationTitle("AirPods")
        .navigationBarTitleDisplayMode(.inline)
        .modifier(SoftTopScrollEdge())
        .onAppear { airpods.startHeadPreview(allowSimulatorFallback: true) }
        .onDisappear { airpods.stopHeadPreviewIfIdle() }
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
                guideRow(symbol: "airpodspro", title: "搭配 AirPods 点头确认", detail: "做完一组轻点头记入，摇头取消")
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
                Text("在这里统一管理 Apple Watch 自动识别与 AirPods 手势及跑姿提醒。")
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

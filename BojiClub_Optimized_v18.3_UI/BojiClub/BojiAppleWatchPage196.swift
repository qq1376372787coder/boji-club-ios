import SwiftUI

// MARK: - Apple Watch 唯一设置页（与「我的」页 100% 同规格：0.33pt 极细分隔线、纯单色图标、统一行高与呼吸感）

struct BojiAppleWatchPage196: View {
    @EnvironmentObject private var watchSync: BojiWatchSyncService
    @EnvironmentObject private var health: HealthDataService
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var account: AccountService
    @ObservedObject private var quality = BojiSenseQualityCenter.shared
    @ObservedObject private var q2Manager = BojiQ2ModelManager.shared
    @AppStorage("boji.q2.collector.unlocked") private var q2CollectorUnlocked = false

    @State private var showWatchInstallGuide = false
    @State private var showHealthConnectGuide = false
    @State private var versionTapCount = 0
    @State private var lastVersionTapAt = Date.distantPast

    private var watchReady: Bool { BojiSenseStatusKit.watchUsable(watchSync) }
    private var needsWatchInstall: Bool { !watchSync.isPaired || !watchSync.isWatchAppInstalled }
    private var needsHealth: Bool { !health.enabled }
    private var hasSetupFollowUp: Bool { needsWatchInstall || needsHealth }
    private var showDebugRow: Bool {
        #if DEBUG || BOJI_TESTFLIGHT
        true
        #else
        false
        #endif
    }
    private var hasRowsAfterConsent: Bool { quality.uploadConsent || showDebugRow || q2CollectorUnlocked }
    private var hasUploadNote: Bool { quality.lastUploadNote != nil }

    private var q1Templates: [BojiQ1PersonalTemplate] {
        _ = quality.q1TemplateRevision
        return BojiQ1PersonalTemplateStore.shared.allTemplates()
    }

    private var learnedExerciseCount: Int {
        let keys = Set(q1Templates.map(\.exerciseKey)).union(quality.allStats.map(\.key))
        return keys.count
    }

    var body: some View {
        List {
            // MARK: 1. 连接状态与待办引导
            Section {
                AppListRow(
                    symbol: "applewatch",
                    title: "Apple Watch",
                    subtitle: watchReady ? "手机不在身边也能在腕上记录" : nil,
                    showsChevron: false
                ) {
                    BojiWatchStatusDot()
                }
                .clubSettingsRowChrome()
                .modifier(ConditionalSettingsRowDivider(shows: hasSetupFollowUp))

                if needsWatchInstall {
                    Button {
                        BojiHaptics.tick()
                        showWatchInstallGuide = true
                    } label: {
                        AppListRow(
                            symbol: "arrow.down.app",
                            title: watchSync.isPaired ? "安装 Watch 端" : "配对与安装",
                            subtitle: "在 Watch 应用里下滑找到薄肌俱乐部",
                            showsChevron: true,
                            statusText: "指南"
                        )
                    }
                    .buttonStyle(.plain)
                    .clubSettingsRowChrome()
                    .modifier(ConditionalSettingsRowDivider(shows: needsHealth))
                }

                if needsHealth {
                    Button {
                        BojiHaptics.tick()
                        showHealthConnectGuide = true
                    } label: {
                        AppListRow(
                            symbol: "heart",
                            title: "Apple 健康权限",
                            subtitle: "同步手表心率与训练消耗",
                            showsChevron: true,
                            statusText: "去开启"
                        )
                    }
                    .buttonStyle(.plain)
                    .clubSettingsRowChrome()
                    .listRowSeparator(.hidden)
                }
            }

            // MARK: 2. BOJI Q1.0 自动识别
            Section {
                watchToggleRow(
                    symbol: "waveform.path.ecg",
                    title: "自动识别组数",
                    subtitle: "做完一组停稳后震动提示确认",
                    isOn: $watchSync.autoDetectEnabled
                )
                .bojiOnChange(of: watchSync.autoDetectEnabled) { _, _ in
                    watchSync.syncPlan(from: store, on: Date())
                }
                .clubSettingsRowChrome()
                .clubSettingsRowDivider()

                watchToggleRow(
                    symbol: "applewatch.and.arrow.forward",
                    title: "开练时自动启动手表",
                    subtitle: "手机开练时手表同步进入记录页",
                    isOn: $watchSync.autoLaunchWatchWorkout
                )
                .clubSettingsRowChrome()
                .clubSettingsRowDivider()

                #if DEBUG || BOJI_TESTFLIGHT
                watchToggleRow(
                    symbol: "wrench.and.screwdriver",
                    title: "通用识别（开发版）",
                    isOn: $watchSync.genericFallbackEnabled
                )
                .bojiOnChange(of: watchSync.genericFallbackEnabled) { _, _ in
                    watchSync.syncPlan(from: store, on: Date())
                }
                .clubSettingsRowChrome()
                .clubSettingsRowDivider()
                #endif

                ClubSettingsLink(
                    symbol: "scope",
                    title: "校准我的动作",
                    subtitle: "做一组动作记住你的节奏"
                ) {
                    Text("10 秒")
                        .font(.system(size: ListMetrics.trailingFontSize))
                        .foregroundStyle(BojiColor.textSecondary)
                } destination: {
                    BojiSenseTryOutView()
                }
                .clubSettingsRowDivider()

                Button {
                    BojiHaptics.success()
                    watchSync.syncPlan(from: store, on: Date())
                    BojiToastCenter.shared.show("已同步到手表", detail: "\(watchSync.syncedExerciseCount) 个动作")
                } label: {
                    AppListRow(
                        symbol: "arrow.triangle.2.circlepath",
                        title: "同步今日训练到手表",
                        showsChevron: false,
                        statusText: "\(watchSync.syncedExerciseCount) 个动作"
                    )
                }
                .buttonStyle(.plain)
                .clubSettingsRowChrome()
                .listRowSeparator(.hidden)
            } header: {
                Text("\(BojiQ1ModelIdentity.shortTitle) 自动识别")
                    .font(.footnote)
                    .foregroundStyle(BojiColor.textSecondary)
                    .textCase(nil)
                    .onTapGesture { handleVersionSecretTap() }
            } footer: {
                Text("动作识别在手表与手机本地完成，每次确认组数都会逐步记住你的节奏。")
                    .font(.footnote)
                    .foregroundStyle(BojiColor.textTertiary)
            }

            // MARK: 3. 支持范围与已学习动作
            Section {
                ClubSettingsLink(symbol: "list.bullet.rectangle.portrait", title: "支持的动作") {
                    Text("查看范围")
                        .font(.system(size: ListMetrics.trailingFontSize))
                        .foregroundStyle(BojiColor.textSecondary)
                } destination: {
                    BojiSenseSupportedExercisesView()
                }
                .modifier(ConditionalSettingsRowDivider(shows: learnedExerciseCount > 0))

                if learnedExerciseCount > 0 {
                    ClubSettingsLink(symbol: "chart.bar.xaxis", title: "已学习的动作") {
                        Text("\(learnedExerciseCount) 个")
                            .font(.system(size: ListMetrics.trailingFontSize).monospacedDigit())
                            .foregroundStyle(BojiColor.textSecondary)
                    } destination: {
                        BojiSenseAccuracyView()
                    }
                    .listRowSeparator(.hidden)
                }
            }

            // MARK: 4. 使用指南与改进
            Section {
                ClubSettingsLink(symbol: "book.pages", title: "使用指南") {
                    BojiAppleWatchGuideView()
                }
                .clubSettingsRowDivider()

                watchToggleRow(
                    symbol: "hand.raised",
                    title: "帮助改进手表识别",
                    isOn: $quality.uploadConsent
                )
                .bojiOnChange(of: quality.uploadConsent) { _, on in
                    if on { Task { await quality.uploadIfNeeded(account: account, force: true) } }
                }
                .clubSettingsRowChrome()
                .modifier(ConditionalSettingsRowDivider(shows: hasRowsAfterConsent))

                if quality.uploadConsent {
                    watchToggleRow(
                        symbol: "waveform",
                        title: "附带 6 秒手腕动作数据",
                        subtitle: "帮助持续优化计次准确度",
                        isOn: $quality.includeSamples
                    )
                    .clubSettingsRowChrome()
                    .modifier(ConditionalSettingsRowDivider(shows: hasUploadNote || showDebugRow))

                    if let note = quality.lastUploadNote {
                        AppListRow(
                            symbol: "icloud.and.arrow.up",
                            title: "上次上传",
                            showsChevron: false,
                            statusText: note
                        )
                        .clubSettingsRowChrome()
                        .modifier(ConditionalSettingsRowDivider(shows: showDebugRow))
                    }
                }

                if q2CollectorUnlocked {
                    ClubSettingsLink(
                        symbol: "record.circle",
                        title: "BOJI Q2.0 采集工作室",
                        subtitle: "无损 50Hz 真机采集与 OTA 模型"
                    ) {
                        Text("\(q2Manager.totalPositiveSets) 组")
                            .font(.system(size: ListMetrics.trailingFontSize).monospacedDigit())
                            .foregroundStyle(BojiColor.timerAccent)
                    } destination: {
                        BojiQ2CollectorStudioView()
                    }
                    .modifier(ConditionalSettingsRowDivider(shows: showDebugRow))
                }

                #if DEBUG || BOJI_TESTFLIGHT
                ClubSettingsLink(symbol: "waveform.path", title: "动作原始数据（开发）") {
                    BojiSenseFlywheelDataView()
                }
                .listRowSeparator(.hidden)
                #endif
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("开启「帮助改进手表识别」后，仅上传你确认过的匿名动作计数，用于优化 \(BojiQ1ModelIdentity.shortTitle) 模型，随时可关闭。")
                        .font(.footnote)
                        .foregroundStyle(BojiColor.textTertiary)
                    Text("识别引擎版本：\(BojiQ1ModelIdentity.shortTitle)（\(q2Manager.installedModelVersion)）")
                        .font(.caption2)
                        .foregroundStyle(BojiColor.textTertiary.opacity(0.8))
                        .onTapGesture { handleVersionSecretTap() }
                }
            }
        }
        .clubSettingsListChrome()
        .listRowSeparator(.hidden)
        .navigationTitle("Apple Watch")
        .navigationBarTitleDisplayMode(.inline)
        .modifier(SoftTopScrollEdge())
        .sheet(isPresented: $showWatchInstallGuide) { BojiWatchInstallGuideSheet() }
        .sheet(isPresented: $showHealthConnectGuide) { BojiHealthConnectSheet() }
        .onAppear {
            quality.bind(owner: store.editingAccountID)
            watchSync.syncPlan(from: store, on: Date())
        }
        .task {
            await quality.refreshRulesIfNeeded(account: account)
            await q2Manager.refreshManifestAndSyncModel(account: account)
        }
    }

    /// 连续点击版本号 5 次解锁隐藏的 BOJI Q2.0 真机采集工作室（普通用户不可见）。
    private func handleVersionSecretTap() {
        let now = Date()
        if now.timeIntervalSince(lastVersionTapAt) > 2.5 {
            versionTapCount = 1
        } else {
            versionTapCount += 1
        }
        lastVersionTapAt = now
        if versionTapCount >= 5 {
            versionTapCount = 0
            q2CollectorUnlocked = true
            BojiHaptics.success()
            BojiToastCenter.shared.show("已解锁 BOJI Q2.0 采集工作室", detail: "请在下方进入真机采集与 OTA 管理")
        }
    }

    private func watchToggleRow(symbol: String, title: String, subtitle: String? = nil, isOn: Binding<Bool>) -> some View {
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

/// 按条件决定是否画 0.33pt 极细分隔线（末行不画，非末行与「我的」页保持完全一致）。
struct ConditionalSettingsRowDivider: ViewModifier {
    let shows: Bool
    func body(content: Content) -> some View {
        if shows {
            content.clubSettingsRowDivider()
        } else {
            content.listRowSeparator(.hidden)
        }
    }
}

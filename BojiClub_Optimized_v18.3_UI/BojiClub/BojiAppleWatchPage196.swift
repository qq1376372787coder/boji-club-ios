import SwiftUI

// MARK: - Apple Watch 唯一设置页（原生 iOS InsetGrouped，去重去套娃）

struct BojiAppleWatchPage196: View {
    @EnvironmentObject private var watchSync: BojiWatchSyncService
    @EnvironmentObject private var health: HealthDataService
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var account: AccountService
    @ObservedObject private var quality = BojiSenseQualityCenter.shared

    @State private var showWatchInstallGuide = false
    @State private var showHealthConnectGuide = false

    private var watchState: BojiSenseStatusKit.WatchState { BojiSenseStatusKit.watchState(watchSync) }
    private var watchReady: Bool { BojiSenseStatusKit.watchUsable(watchSync) }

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
            // MARK: 连接状态与待办引导（已完成的项静默收起，不堆砌）
            Section {
                HStack(spacing: ListMetrics.iconTitleSpacing) {
                    Image(systemName: "applewatch")
                        .font(.system(size: ListMetrics.iconSize, weight: .medium))
                        .foregroundStyle(BojiColor.textPrimary)
                        .frame(width: ListMetrics.iconColumnWidth)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("Apple Watch")
                                .font(.system(size: ListMetrics.titleFontSize, weight: .medium))
                                .foregroundStyle(BojiColor.textPrimary)
                            Text(BojiQ1ModelIdentity.shortTitle)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(BojiColor.timerAccent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(BojiColor.timerAccent.opacity(0.12), in: Capsule())
                        }
                        if watchReady {
                            Text("手机不在身边也能在腕上记录")
                                .font(.system(size: ListMetrics.subtitleFontSize))
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                    }
                    Spacer(minLength: 8)
                    BojiWatchStatusDot()
                }
                .frame(minHeight: watchReady ? ListMetrics.rowHeightWithSubtitle : ListMetrics.rowHeight)
                .clubSettingsRowChrome()

                if !watchSync.isPaired || !watchSync.isWatchAppInstalled {
                    Button {
                        BojiHaptics.tick()
                        showWatchInstallGuide = true
                    } label: {
                        HStack(spacing: ListMetrics.iconTitleSpacing) {
                            Image(systemName: "arrow.down.app")
                                .font(.system(size: ListMetrics.iconSize, weight: .medium))
                                .foregroundStyle(.orange)
                                .frame(width: ListMetrics.iconColumnWidth)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(watchSync.isPaired ? "安装 Watch 端应用" : "配对并安装 Watch 端")
                                    .font(.system(size: ListMetrics.titleFontSize))
                                    .foregroundStyle(BojiColor.textPrimary)
                                Text("在 iPhone「Watch」应用里下滑找到薄肌俱乐部安装")
                                    .font(.system(size: ListMetrics.subtitleFontSize))
                                    .foregroundStyle(BojiColor.textSecondary)
                            }
                            Spacer(minLength: 8)
                            Text("安装指南")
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

                if !health.enabled {
                    Button {
                        BojiHaptics.tick()
                        showHealthConnectGuide = true
                    } label: {
                        HStack(spacing: ListMetrics.iconTitleSpacing) {
                            Image(systemName: "heart.fill")
                                .font(.system(size: ListMetrics.iconSize, weight: .medium))
                                .foregroundStyle(BojiColor.heartPulse)
                                .frame(width: ListMetrics.iconColumnWidth)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("开启 Apple 健康权限")
                                    .font(.system(size: ListMetrics.titleFontSize))
                                    .foregroundStyle(BojiColor.textPrimary)
                                Text("同步手表心率与训练消耗")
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

            // MARK: BOJI Q1.0 自动识别
            Section {
                Toggle(isOn: $watchSync.autoDetectEnabled) {
                    HStack(spacing: ListMetrics.iconTitleSpacing) {
                        Image(systemName: "waveform.path.ecg")
                            .font(.system(size: ListMetrics.iconSize, weight: .medium))
                            .foregroundStyle(BojiColor.textPrimary)
                            .frame(width: ListMetrics.iconColumnWidth)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("自动识别组数")
                                .font(.system(size: ListMetrics.titleFontSize))
                                .foregroundStyle(BojiColor.textPrimary)
                            Text("做完一组停稳后，手表震动提示确认")
                                .font(.system(size: ListMetrics.subtitleFontSize))
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                    }
                }
                .tint(BojiColor.emerald)
                .bojiOnChange(of: watchSync.autoDetectEnabled) { _, _ in
                    watchSync.syncPlan(from: store, on: Date())
                }
                .clubSettingsRowChrome()

                Toggle(isOn: $watchSync.autoLaunchWatchWorkout) {
                    HStack(spacing: ListMetrics.iconTitleSpacing) {
                        Image(systemName: "applewatch.and.arrow.forward")
                            .font(.system(size: ListMetrics.iconSize, weight: .medium))
                            .foregroundStyle(BojiColor.textPrimary)
                            .frame(width: ListMetrics.iconColumnWidth)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("开练时自动启动手表")
                                .font(.system(size: ListMetrics.titleFontSize))
                                .foregroundStyle(BojiColor.textPrimary)
                            Text("手机开始训练后，手表同步进入记录页")
                                .font(.system(size: ListMetrics.subtitleFontSize))
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                    }
                }
                .tint(BojiColor.emerald)
                .clubSettingsRowChrome()

                #if DEBUG || BOJI_TESTFLIGHT
                Toggle(isOn: $watchSync.genericFallbackEnabled) {
                    HStack(spacing: ListMetrics.iconTitleSpacing) {
                        Image(systemName: "wrench.and.screwdriver")
                            .font(.system(size: ListMetrics.iconSize, weight: .medium))
                            .foregroundStyle(BojiColor.textPrimary)
                            .frame(width: ListMetrics.iconColumnWidth)
                        Text("通用识别（开发版）")
                            .font(.system(size: ListMetrics.titleFontSize))
                            .foregroundStyle(BojiColor.textPrimary)
                    }
                }
                .tint(BojiColor.emerald)
                .bojiOnChange(of: watchSync.genericFallbackEnabled) { _, _ in
                    watchSync.syncPlan(from: store, on: Date())
                }
                .clubSettingsRowChrome()
                #endif

                ClubSettingsLink(
                    symbol: "scope",
                    title: "校准我的动作",
                    subtitle: "做一组常用动作，让识别更贴合你的发力节奏"
                ) {
                    Text("10 秒")
                        .font(.system(size: ListMetrics.statusFontSize))
                        .foregroundStyle(BojiColor.textTertiary)
                } destination: {
                    BojiSenseTryOutView()
                }

                Button {
                    BojiHaptics.success()
                    watchSync.syncPlan(from: store, on: Date())
                    BojiToastCenter.shared.show("已同步到手表", detail: "\(watchSync.syncedExerciseCount) 个动作")
                } label: {
                    HStack(spacing: ListMetrics.iconTitleSpacing) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: ListMetrics.iconSize, weight: .medium))
                            .foregroundStyle(BojiColor.textPrimary)
                            .frame(width: ListMetrics.iconColumnWidth)
                        Text("同步今日训练到手表")
                            .font(.system(size: ListMetrics.titleFontSize))
                            .foregroundStyle(BojiColor.textPrimary)
                        Spacer(minLength: 8)
                        Text("\(watchSync.syncedExerciseCount) 个动作")
                            .font(.system(size: ListMetrics.statusFontSize).monospacedDigit())
                            .foregroundStyle(BojiColor.textTertiary)
                    }
                    .frame(minHeight: ListMetrics.rowHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .clubSettingsRowChrome()
            } header: {
                Text("\(BojiQ1ModelIdentity.shortTitle) 自动识别")
            } footer: {
                Text("动作识别在手表与手机本地完成，每次确认组数都会逐步记住你的节奏。")
            }

            // MARK: 支持范围与已学习动作（无记录时不铺空占位块）
            Section {
                ClubSettingsLink(symbol: "list.bullet.rectangle.portrait", title: "支持的动作") {
                    Text("查看范围")
                        .font(.system(size: ListMetrics.statusFontSize))
                        .foregroundStyle(BojiColor.textTertiary)
                } destination: {
                    BojiSenseSupportedExercisesView()
                }

                if learnedExerciseCount > 0 {
                    ClubSettingsLink(symbol: "chart.bar.xaxis", title: "已学习的动作") {
                        Text("\(learnedExerciseCount) 个")
                            .font(.system(size: ListMetrics.statusFontSize).monospacedDigit())
                            .foregroundStyle(BojiColor.textTertiary)
                    } destination: {
                        BojiSenseAccuracyView()
                    }
                }
            }

            // MARK: 帮助与改进
            Section {
                ClubSettingsLink(symbol: "book.pages", title: "使用指南") {
                    BojiAppleWatchGuideView()
                }

                Toggle(isOn: $quality.uploadConsent) {
                    HStack(spacing: ListMetrics.iconTitleSpacing) {
                        Image(systemName: "hand.raised")
                            .font(.system(size: ListMetrics.iconSize, weight: .medium))
                            .foregroundStyle(BojiColor.textPrimary)
                            .frame(width: ListMetrics.iconColumnWidth)
                        Text("帮助改进手表识别")
                            .font(.system(size: ListMetrics.titleFontSize))
                            .foregroundStyle(BojiColor.textPrimary)
                    }
                }
                .tint(BojiColor.emerald)
                .bojiOnChange(of: quality.uploadConsent) { _, on in
                    if on { Task { await quality.uploadIfNeeded(account: account, force: true) } }
                }
                .clubSettingsRowChrome()

                if quality.uploadConsent {
                    Toggle(isOn: $quality.includeSamples) {
                        HStack(spacing: ListMetrics.iconTitleSpacing) {
                            Image(systemName: "waveform")
                                .font(.system(size: ListMetrics.iconSize, weight: .medium))
                                .foregroundStyle(BojiColor.textPrimary)
                                .frame(width: ListMetrics.iconColumnWidth)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("附带 6 秒手腕动作数据")
                                    .font(.system(size: ListMetrics.titleFontSize))
                                    .foregroundStyle(BojiColor.textPrimary)
                                Text("帮助持续优化计次准确度")
                                    .font(.system(size: ListMetrics.subtitleFontSize))
                                    .foregroundStyle(BojiColor.textSecondary)
                            }
                        }
                    }
                    .tint(BojiColor.emerald)
                    .clubSettingsRowChrome()

                    if let note = quality.lastUploadNote {
                        HStack(spacing: ListMetrics.iconTitleSpacing) {
                            Image(systemName: "icloud.and.arrow.up")
                                .font(.system(size: ListMetrics.iconSize, weight: .medium))
                                .foregroundStyle(BojiColor.textPrimary)
                                .frame(width: ListMetrics.iconColumnWidth)
                            Text("上次上传")
                                .font(.system(size: ListMetrics.titleFontSize))
                                .foregroundStyle(BojiColor.textPrimary)
                            Spacer(minLength: 8)
                            Text(note)
                                .font(.system(size: ListMetrics.statusFontSize))
                                .foregroundStyle(BojiColor.textTertiary)
                        }
                        .frame(minHeight: ListMetrics.rowHeight)
                        .clubSettingsRowChrome()
                    }
                }

                #if DEBUG || BOJI_TESTFLIGHT
                ClubSettingsLink(symbol: "waveform.path", title: "动作原始数据（开发）") {
                    BojiSenseFlywheelDataView()
                }
                #endif
            } footer: {
                Text("开启「帮助改进手表识别」后，仅上传你确认过的匿名动作计数，用于优化 \(BojiQ1ModelIdentity.shortTitle) 模型，随时可关闭。")
            }
        }
        .clubSettingsListChrome()
        .navigationTitle("Apple Watch")
        .navigationBarTitleDisplayMode(.inline)
        .modifier(SoftTopScrollEdge())
        .sheet(isPresented: $showWatchInstallGuide) { BojiWatchInstallGuideSheet() }
        .sheet(isPresented: $showHealthConnectGuide) { BojiHealthConnectSheet() }
        .onAppear {
            quality.bind(owner: store.editingAccountID)
            watchSync.syncPlan(from: store, on: Date())
        }
        .task { await quality.refreshRulesIfNeeded(account: account) }
    }
}

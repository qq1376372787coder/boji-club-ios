import SwiftUI

// MARK: - BUILD196 #9：Apple Watch 只有一个页面
//
// 原来同一套功能散在三处：穿戴设备 › Apple Watch（教程）、穿戴设备 › 识别实测、Club AI 实验室 › Apple Watch；
// 「自动识别组数」开关有两个，「帮助改进」开关也有两个（绑的是同一个值），名单还各写一份。
// 现在穿戴设备页只是目录（Apple Watch / AirPods 两行），这里是 Apple Watch 唯一的功能页：
//   状态区（同截图 iCloud 页：图 + 一句话 + 三条自检状态行）
//   训练时：自动识别组数 / 手机开练时手表自动进入 / 立即同步
//   识别效果：每个自动计次动作一行（档位 + 准确率 / 还差几组），点进去看个人校准
//   帮助改进：唯一的上传开关
//   了解更多：支持的动作 / 使用教程 / 体验一下
//
// 自动识别的完整链路（代码里各段的位置）：
//   ① 开训时 BojiWatchSyncService.syncPlan 把动作、目标、每个动作的识别档位发给手表
//      （档位：服务端规则 > 个人校准 > 内置 sense_tiers；有氧永远不靠手腕记组）
//   ② 手表 50Hz 采集（WatchWorkoutManager.start50HzIMU），关掉开关就不采
//   ③ BojiSenseEngine 按「周期性 + 能量」分段；BojiRepCounter 计次
//   ④ 防误报：动作持续 ≥ 4 秒且节奏规律，或数到 ≥ 3 次（onAutoDetectedSet）
//   ⑤ 手表轻震弹确认，用户确认才写入；结果回到手机的 BojiSenseQualityCenter 做准确率和个人校准
//   ⑥ 用户同意后上传，服务端评测达标（≥30 组、≥10 人、±1 次 ≥ 90%）再下发新规则回到 ①

struct BojiAppleWatchPage196: View {
    @EnvironmentObject private var watchSync: BojiWatchSyncService
    @EnvironmentObject private var health: HealthDataService
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var account: AccountService
    @ObservedObject private var quality = BojiSenseQualityCenter.shared
    @State private var confirmReset: BojiSenseExerciseStats?
    @State private var confirmResetTemplate: BojiQ1PersonalTemplate?
    @State private var showWatchInstallGuide = false
    @State private var showHealthConnectGuide = false
    @AppStorage(BojiExternalWorkouts.autoImportEnabledKey) private var autoImportExternalWorkouts = false

    private var connected: Bool { watchSync.isPaired && watchSync.isWatchAppInstalled }

    private var q1Templates: [BojiQ1PersonalTemplate] {
        _ = quality.q1TemplateRevision
        return BojiQ1PersonalTemplateStore.shared.allTemplates()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                BojiStatusHero(title: connected ? "Apple Watch 已就绪" : "连上 Apple Watch",
                               subtitle: connected ? "搭载 \(BojiQ1ModelIdentity.displayTitle)，手机放柜子里也能在腕上精准记组。" : "配对手表并安装薄肌俱乐部 Watch 端，开启 \(BojiQ1ModelIdentity.shortTitle) 自动识别。") {
                    BojiOrbitArt(center: "applewatch", satellites: ["iphone", "heart.fill", "figure.strengthtraining.traditional", "airpodspro"], tint: BojiColor.textPrimary)
                }
                VStack(spacing: 0) {
                    BojiStatusRow(title: "配对 Apple Watch", subtitle: watchSync.isPaired ? nil : "在 iPhone「Watch」App 里配对", state: watchSync.isPaired ? .ok : .warning)
                    BojiStatusRow(title: "安装 Watch 端", subtitle: watchSync.isWatchAppInstalled ? nil : "「Watch」App 里下滑找到 BOJI CLUB 安装", state: watchSync.isWatchAppInstalled ? .ok : .warning)
                    BojiStatusRow(title: "Apple 健康权限", subtitle: health.enabled ? nil : "同步手表的心率、热量", state: health.enabled ? .ok : .warning, showsDivider: false)
                }
                .padding(.horizontal, 16)
                .bojiDS3Card()

                if !watchSync.isPaired || !watchSync.isWatchAppInstalled || !health.enabled {
                    HStack(spacing: 10) {
                        if !watchSync.isPaired || !watchSync.isWatchAppInstalled {
                            Button { BojiHaptics.tick(); showWatchInstallGuide = true } label: { Text("安装 Watch 指南") }
                                .buttonStyle(BojiAiryPrimaryButtonStyle(height: 46))
                        }
                        if !health.enabled {
                            Button { BojiHaptics.tick(); showHealthConnectGuide = true } label: { Text("连接健康权限") }
                                .buttonStyle(BojiGlassButtonStyle(fillsWidth: true, height: 46))
                        }
                    }
                    .padding(.top, -12)
                }

                bojiQ1ModelSection
                bojiQ1PersonalTemplatesSection

                section("训练时") {
                    ClubListToggleRow(symbol: "waveform.path.ecg", title: "\(BojiQ1ModelIdentity.shortTitle) 自动识别组数",
                                      subtitle: "做完一组停稳后，手表轻震提示确认与掉速评估", isOn: $watchSync.autoDetectEnabled)
                        .bojiOnChange(of: watchSync.autoDetectEnabled) { _, _ in watchSync.syncPlan(from: store, on: Date()) }
                    AppListHairline()
                    ClubListToggleRow(symbol: "applewatch.and.arrow.forward", title: "手机开练时自动启动手表",
                                      subtitle: "开始训练后，手表同步进入记录页", isOn: $watchSync.autoLaunchWatchWorkout)
                    #if DEBUG || BOJI_TESTFLIGHT
                    AppListHairline()
                    ClubListToggleRow(symbol: "waveform.path.ecg", title: "通用识别  开发者版", isOn: $watchSync.genericFallbackEnabled)
                        .bojiOnChange(of: watchSync.genericFallbackEnabled) { _, _ in watchSync.syncPlan(from: store, on: Date()) }
                    #endif
                    AppListHairline()
                    ClubListActionRow(symbol: "arrow.triangle.2.circlepath", title: "立即同步今天的训练",
                                      statusText: "\(watchSync.syncedExerciseCount) 个动作", showsChevron: false) {
                        BojiHaptics.success()
                        watchSync.syncPlan(from: store, on: Date())
                        BojiToastCenter.shared.show("已同步到手表", detail: "\(watchSync.syncedExerciseCount) 个动作")
                    }
                    AppListHairline()
                    ClubListNavRow(
                        symbol: "figure.outdoor.cycle",
                        title: "导入 Apple 健康其他运动",
                        statusText: autoImportExternalWorkouts ? "自动计入已开" : "骑行、徒步等"
                    ) {
                        HealthConnectionsView(date: Date(), embeddedInNavigation: true)
                            .clubPushDestination132()
                            .toolbar(.hidden, for: .tabBar)
                    }
                }

                section("识别效果", badge: "自动计次 测试中", footer: "每组都要你确认才会记下。达标规则：至少 \(BojiSenseFieldTest195.minSets) 组、10 个人、次数 ±1 以内 ≥ 90% 才去掉「测试中」；低于 70% 降成只分组。") {
                    let targets = BojiSenseFieldTest195.targets
                    let allEmpty = targets.allSatisfy { BojiSenseFieldTest195.merged(quality.allStats, target: $0) == nil }
                    if allEmpty {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                            ForEach(targets) { target in
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Text(target.name)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(BojiColor.textPrimary)
                                            .lineLimit(1)
                                        Spacer(minLength: 4)
                                        Text("0/\(BojiSenseFieldTest195.minSets)")
                                            .font(.caption2.weight(.semibold).monospacedDigit())
                                            .foregroundStyle(BojiColor.textTertiary)
                                    }
                                    Capsule()
                                        .fill(BojiColor.subtleSurface)
                                        .frame(height: 4)
                                }
                                .padding(10)
                                .background(BojiColor.subtleSurface.opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                        }
                        .padding(.horizontal, ListMetrics.horizontalPadding)
                        .padding(.vertical, 12)
                    } else {
                        ForEach(Array(targets.enumerated()), id: \.element.id) { index, target in
                            accuracyRow(target)
                            if index < targets.count - 1 { AppListHairline() }
                        }
                    }
                    AppListHairline()
                    ClubListNavRow(symbol: "chart.bar.xaxis", title: "所有动作的识别记录", statusText: "\(quality.allStats.count) 个") {
                        BojiSenseAccuracyView()
                    }
                }

                section("帮助改进", footer: "上传你确认过的组：动作、手表数的次数、你确认的次数。不含姓名、手机号、照片和位置，随时可以关。") {
                    ClubListToggleRow(symbol: "hand.raised", title: "帮助改进手表识别", isOn: $quality.uploadConsent)
                        .bojiOnChange(of: quality.uploadConsent) { _, on in
                            if on { Task { await quality.uploadIfNeeded(account: account, force: true) } }
                        }
                    if quality.uploadConsent {
                        AppListHairline()
                        ClubListToggleRow(symbol: "waveform", title: "附带 6 秒手腕数据", subtitle: "评测计次、训练识别模型要用", isOn: $quality.includeSamples)
                        if let note = quality.lastUploadNote {
                            AppListHairline()
                            ClubListInfoRow(symbol: "icloud.and.arrow.up", title: "上次上传", statusText: note)
                        }
                    }
                }

                section("了解更多") {
                    ClubListNavRow(symbol: "list.bullet.rectangle.portrait", title: "支持的动作与分级", statusText: "三档分级") {
                        BojiSenseSupportedExercisesView()
                    }
                    AppListHairline()
                    ClubListActionRow(symbol: "applewatch.and.arrow.forward", title: "手表安装与连接指南", statusText: "排障") {
                        showWatchInstallGuide = true
                    }
                    AppListHairline()
                    ClubListNavRow(symbol: "book.pages", title: "使用教程") {
                        BojiAppleWatchGuideView()
                    }
                    AppListHairline()
                    ClubListNavRow(symbol: "scope", title: "10 秒校准动作指纹", statusText: BojiQ1ModelIdentity.shortTitle) {
                        BojiSenseTryOutView()
                    }
                }
            }
            .padding(.horizontal, BojiDS3.Space.page)
            .padding(.top, 8)
            .padding(.bottom, 40)
        }
        .environment(\.clubPageProvidesCardMargin, true)
        .scrollIndicators(.hidden)
        .background(Color.appBackground.ignoresSafeArea())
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
        .confirmationDialog("重新校准这个动作？", isPresented: Binding(get: { confirmReset != nil }, set: { if !$0 { confirmReset = nil } }), titleVisibility: .visible) {
            Button("重新校准") {
                if let key = confirmReset?.key { quality.resetPersonal(key: key) }
                confirmReset = nil
            }
            Button("取消", role: .cancel) { confirmReset = nil }
        } message: {
            Text("之前的记录与 \(BojiQ1ModelIdentity.shortTitle) 发力指纹都会重置，下次做组重新学习。")
        }
        .confirmationDialog("清除这个动作的发力指纹？", isPresented: Binding(get: { confirmResetTemplate != nil }, set: { if !$0 { confirmResetTemplate = nil } }), titleVisibility: .visible) {
            Button("清除并重新学习", role: .destructive) {
                if let key = confirmResetTemplate?.exerciseKey {
                    quality.resetQ1Template(key: key)
                    watchSync.syncPlan(from: store, on: Date())
                }
                confirmResetTemplate = nil
            }
            Button("取消", role: .cancel) { confirmResetTemplate = nil }
        } message: {
            Text("清除后，\(BojiQ1ModelIdentity.shortTitle) 将回退到通用生物力学先验，下一次确认组会自动重新记录你的发力节奏。")
        }
    }

    // MARK: - BOJI Q1.0 模型引擎状态卡与个人发力指纹

    private var bojiQ1ModelSection: some View {
        let templates = q1Templates
        let lockedCount = templates.filter { $0.familiarity == .locked }.count
        let ruleVersionText = quality.remoteRules.map { "规则 v\($0.version)" } ?? "内置基准"
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                BojiSectionLabel(title: "动作识别模型")
                Text(BojiQ1ModelIdentity.shortTitle)
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .foregroundStyle(BojiColor.timerAccent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(BojiColor.timerAccent.opacity(0.14), in: Capsule())
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(BojiColor.timerAccent.opacity(0.14))
                            .frame(width: 42, height: 42)
                        Image(systemName: "waveform.path.ecg")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(BojiColor.timerAccent)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(BojiQ1ModelIdentity.displayTitle)
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(BojiColor.textPrimary)
                            Circle()
                                .fill(BojiSemantic.success)
                                .frame(width: 6, height: 6)
                            Text("端侧离线")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(BojiSemantic.success)
                        }
                        Text(BojiQ1ModelIdentity.capabilitiesSummary)
                            .font(.caption)
                            .foregroundStyle(BojiColor.textSecondary)
                            .lineLimit(2)
                    }
                }

                HStack(spacing: 8) {
                    q1MetricTile(title: "模型版本", value: "Q1.0", footnote: ruleVersionText)
                    q1MetricTile(title: "个人指纹", value: "\(templates.count) 个", footnote: lockedCount > 0 ? "\(lockedCount) 个专属锁定" : "练完自动学习")
                    q1MetricTile(title: "动作覆盖", value: "\(BojiQ1ModelIdentity.archetypeCount) 原型", footnote: "50Hz 零延迟")
                }

                NavigationLink {
                    BojiSenseTryOutView()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "scope")
                            .font(.subheadline.weight(.semibold))
                        Text("10 秒教 \(BojiQ1ModelIdentity.shortTitle) 认识你的发力习惯")
                            .font(.subheadline.weight(.semibold))
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(BojiColor.timerAccent)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .background(BojiColor.timerAccent.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.bojiTap)
            }
            .padding(16)
            .bojiDS3Card()
            Text("所有 50Hz 传感器推理与发力指纹均在手表和手机本地完成。每当你确认或微调次数，\(BojiQ1ModelIdentity.shortTitle) 会自动吸收你的重力朝向与发力节律，后续组数越练越准，并把末段掉速信号同步给 Club AI 日报。")
                .font(.footnote)
                .foregroundStyle(BojiColor.textTertiary)
                .padding(.horizontal, 4)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func q1MetricTile(title: String, value: String, footnote: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption2.weight(.medium))
                .foregroundStyle(BojiColor.textTertiary)
            Text(value)
                .font(.subheadline.weight(.bold).monospacedDigit())
                .foregroundStyle(BojiColor.textPrimary)
                .lineLimit(1)
            Text(footnote)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(BojiColor.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(BojiColor.subtleSurface.opacity(0.7), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    @ViewBuilder
    private var bojiQ1PersonalTemplatesSection: some View {
        let templates = q1Templates
        if !templates.isEmpty {
            section("已学习的个人动作指纹", badge: "\(templates.count) 个", footer: "长按任意动作可清除发力指纹并重新学习。每次确认 3 组后即可锁定专属指纹。") {
                let shown = Array(templates.prefix(6))
                ForEach(Array(shown.enumerated()), id: \.element.id) { idx, tpl in
                    q1TemplateRow(tpl)
                    if idx < shown.count - 1 { AppListHairline() }
                }
            }
        }
    }

    private func q1TemplateRow(_ tpl: BojiQ1PersonalTemplate) -> some View {
        let tint: Color = tpl.familiarity == .locked ? BojiColor.timerAccent : BojiColor.textSecondary
        return HStack(alignment: .center, spacing: ListMetrics.iconTitleSpacing) {
            ZStack {
                Circle()
                    .stroke(BojiColor.subtleSurface, lineWidth: 2.5)
                Circle()
                    .trim(from: 0, to: tpl.familiarityProgress)
                    .stroke(tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 22, height: 22)

            VStack(alignment: .leading, spacing: 3) {
                Text(tpl.exerciseName)
                    .font(.body)
                    .foregroundStyle(BojiColor.textPrimary)
                    .lineLimit(1)
                Text(String(format: "已学 %d 组  均 %.1fs/次", tpl.sampleCount, tpl.medianCycleSeconds))
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(BojiColor.textTertiary)
            }
            Spacer(minLength: 8)
            Text(tpl.familiarity.title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(tint)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(tint.opacity(0.12), in: Capsule())
        }
        .padding(.horizontal, ListMetrics.horizontalPadding)
        .frame(minHeight: 58)
        .contentShape(Rectangle())
        .contextMenu {
            Button("清除并重新学习", role: .destructive) {
                confirmResetTemplate = tpl
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func section<Content: View>(_ title: String, badge: String? = nil, footer: String? = nil, @ViewBuilder content: @escaping () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                BojiSectionLabel(title: title)
                if let badge {
                    Text(badge)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(BojiColor.textSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(BojiColor.subtleSurface, in: Capsule())
                }
                Spacer(minLength: 0)
            }
            AppListCard { content() }
            if let footer {
                Text(footer)
                    .font(.footnote)
                    .foregroundStyle(BojiColor.textTertiary)
                    .padding(.horizontal, 4)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func accuracyRow(_ target: BojiSenseFieldTest195.Target) -> some View {
        let stats = BojiSenseFieldTest195.merged(quality.allStats, target: target)
        let verdict = BojiSenseFieldTest195.verdict(stats)
        let testing = BojiSenseFieldTest195.inTesting(target)
        let (label, color): (String, Color) = {
            switch verdict {
            case .collecting(let left): return ("还差 \(left) 组", BojiColor.textSecondary)
            case .passing: return ("本机达标", BojiSemantic.success)
            case .failing: return ("准确率不够", BojiSemantic.warning)
            case .demote: return ("建议只分组", BojiSemantic.danger)
            }
        }()
        let progress = min(1.0, Double(stats?.counted ?? 0) / Double(max(1, BojiSenseFieldTest195.minSets)))
        return HStack(alignment: .center, spacing: ListMetrics.iconTitleSpacing) {
            ZStack {
                Circle()
                    .stroke(BojiColor.subtleSurface, lineWidth: 2.5)
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(target.name)
                        .font(.body)
                        .foregroundStyle(BojiColor.textPrimary)
                    if !testing {
                        Text("已达标")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(BojiSemantic.success)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(BojiSemantic.success.opacity(0.12), in: Capsule())
                    }
                }
                Text(stats.map { s in
                    "\(s.counted) 组可评测  ±1 以内 " + (s.within1Rate.map { "\(Int(($0 * 100).rounded()))%" } ?? "—")
                } ?? "还没有数据")
                .font(.footnote.monospacedDigit())
                .foregroundStyle(BojiColor.textTertiary)
            }
            Spacer(minLength: 8)
            Text(label)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(color)
        }
        .padding(.horizontal, ListMetrics.horizontalPadding)
        .frame(minHeight: 64)
        .contentShape(Rectangle())
        .contextMenu {
            if let stats { Button("重新校准") { confirmReset = stats } }
        }
        .accessibilityElement(children: .combine)
    }
}

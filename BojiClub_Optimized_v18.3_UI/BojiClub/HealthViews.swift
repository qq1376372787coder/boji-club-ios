import SwiftUI
import UniformTypeIdentifiers


struct HealthMetricsView: View {
    let summary: HealthDay
    private var measurements: [HealthMeasurementRow] {
        [
            HealthMeasurementRow(title: "Apple 健康体重", metric: summary.bodyMass, unit: "kg"),
            HealthMeasurementRow(title: "体脂率", metric: summary.bodyFatPercentage, unit: "%"),
            HealthMeasurementRow(title: "去脂体重", metric: summary.leanBodyMass, unit: "kg"),
            HealthMeasurementRow(title: "身高", metric: summary.height, unit: "cm"),
            HealthMeasurementRow(title: "BMI（健康记录）", metric: summary.bodyMassIndex, unit: ""),
            HealthMeasurementRow(title: "腰围", metric: summary.waistCircumference, unit: "cm")
        ].filter { $0.metric != nil }
    }
    private func value(_ metric: HealthMetric?, decimals: Int = 0) -> String {
        metric.map { $0.value.formatted(.number.precision(.fractionLength(decimals))) } ?? "—"
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Metric(title: "步数", value: value(summary.steps), unit: "步")
                Metric(title: "活动能量", value: value(summary.activeEnergy), unit: "kcal")
                Metric(title: "睡眠", value: value(summary.nightSleep ?? summary.sleep, decimals: 1), unit: "小时")
            }
            HStack(spacing: 8) {
                Metric(title: "步行+跑步", value: value(summary.distanceKM, decimals: 2), unit: "km")
                Metric(title: "静息心率", value: value(summary.restingHeartRate), unit: "bpm")
                Metric(title: "运动记录", value: "\(summary.workouts.count)", unit: "条")
            }
            if !measurements.isEmpty {
                Divider()
                ForEach(measurements) { item in
                    HStack(alignment: .firstTextBaseline) {
                        Text(item.title).font(.subheadline)
                        Spacer(minLength: 8)
                        if let metric = item.metric {
                            Text(metric.value.formatted(.number.precision(.fractionLength(1))) + (item.unit.isEmpty ? "" : " \(item.unit)"))
                                .font(.subheadline.monospacedDigit().weight(.medium))
                        }
                    }
                }
            }
        }
    }
}

private struct HealthMeasurementRow: Identifiable {
    let title: String
    let metric: HealthMetric?
    let unit: String
    var id: String { title }
}

// MARK: - BUILD219 DS3 重构：「健康同步」页（极简三段式卡片 + 近 7 天外部运动直出 + 规则/手环/按日期轻半屏）

struct HealthConnectionsView: View {
    @State var date: Date
    var embeddedInNavigation: Bool = false
    @EnvironmentObject private var health: HealthDataService
    @EnvironmentObject private var account: AccountService
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var importing = false
    @State private var importPreview: TCXInspection?
    @State private var confirmDisconnect = false
    @State private var showHealthConnectGuide = false
    @State private var showAutoImportRules = false
    @State private var showThirdPartyGuide = false
    @State private var showDateLookup = false
    @State private var scanningRecent = false
    @State private var error: String?
    @State private var owner: Int?

    @AppStorage(BojiExternalWorkouts.autoImportEnabledKey) private var autoImportEnabled = false
    @AppStorage(BojiExternalWorkouts.autoImportKindsKey) private var autoImportKindsRaw = BojiExternalWorkouts.defaultAutoImportKindsCSV
    @AppStorage(BojiExternalWorkouts.autoImportMinMinutesKey) private var autoImportMinMinutes = BojiExternalWorkouts.defaultAutoImportMinMinutes

    private struct RecentWorkoutItem: Identifiable {
        let day: Date
        let workout: DeviceWorkout
        let imported: Bool
        var id: String { "\(ClubDates.key(day))|\(workout.id)" }
    }

    private var todayStart: Date { ClubDates.calendar.startOfDay(for: Date()) }
    private var anchorDayStart: Date {
        let start = ClubDates.calendar.startOfDay(for: date)
        return start > todayStart ? todayStart : start
    }
    private var selectedAutoKinds: Set<String> { BojiExternalWorkouts.selectedAutoImportKinds(raw: autoImportKindsRaw) }
    private var todaySummary: HealthDay? { health.summary(for: todayStart) ?? store.log(for: todayStart).health }

    /// 扫描范围：最近 7 天；若用户从更早的历史日期入口进入，把该日期置顶一并纳入。
    private var recentDays: [Date] {
        var list: [Date] = (0..<7).compactMap { offset in
            ClubDates.calendar.date(byAdding: .day, value: -offset, to: todayStart)
        }
        if !list.contains(where: { ClubDates.calendar.isDate($0, inSameDayAs: anchorDayStart) }) {
            list.insert(anchorDayStart, at: 0)
        }
        return list
    }

    private var recentExternalWorkouts: [RecentWorkoutItem] {
        let ownPrefix = Bundle.main.bundleIdentifier ?? "com.bojiclub"
        var seen = Set<String>()
        var result: [RecentWorkoutItem] = []
        for day in recentDays {
            let dayLog = store.log(for: day)
            let hasAppStrength = dayLog.hasConfirmedTraining
                || dayLog.exercises.contains { !$0.isCardioExercise && $0.sets.contains(where: \.validCompletion) }
            let summary = health.summary(for: day) ?? dayLog.health
            let workouts = (summary?.workouts ?? []).filter { w in
                guard w.segmentGroup == nil, w.minutes >= 1 else { return false }
                let isOwn = w.source.id.hasPrefix(ownPrefix) || w.source.id.lowercased().contains("bojiclub")
                if isOwn { return false }
                let kind = w.comparableKind ?? w.name
                if kind == "strength" && hasAppStrength { return false }
                return true
            }
            for workout in workouts where seen.insert(workout.id).inserted {
                let imported = store.isExternalHealthWorkoutImported(workout.id, on: day)
                result.append(RecentWorkoutItem(day: day, workout: workout, imported: imported))
            }
        }
        return result.sorted { lhs, rhs in
            if lhs.day != rhs.day { return lhs.day > rhs.day }
            return lhs.workout.start > rhs.workout.start
        }
    }

    /// 批量「全部计入」默认跳过日常步行与重复力量，单条仍可按需点行内「计入」。
    private var batchImportTargets: [RecentWorkoutItem] {
        recentExternalWorkouts.filter { item in
            guard !item.imported && !ClubDates.isFuture(item.day) else { return false }
            let kind = BojiExternalWorkouts.normalizedKind(for: item.workout)
            return kind != "walking" && kind != "strength"
        }
    }

    /// 顶部状态卡的一行真实快照，替代原来占半屏且满是「—」的 6 行体征列表。
    private var statusSnapshotLine: String {
        guard health.enabled else { return "开启后自动同步体征与手表运动" }
        var parts: [String] = []
        if let steps = todaySummary?.steps, steps.value >= 1 {
            parts.append("今日 \(Int(steps.value.rounded())) 步")
        }
        if let hr = todaySummary?.restingHeartRate, hr.value >= 25 {
            parts.append("静息心率 \(Int(hr.value.rounded())) bpm")
        } else if let sleep = todaySummary?.nightSleep ?? todaySummary?.sleep, sleep.value >= 0.5 {
            parts.append(String(format: "睡眠 %.1f 小时", sleep.value))
        }
        if parts.isEmpty {
            return "双向同步正常，练完自动写回"
        }
        return parts.joined(separator: "，")
    }

    private func relativeDayLabel(_ day: Date) -> String {
        if ClubDates.calendar.isDate(day, inSameDayAs: todayStart) { return "今天" }
        if let yesterday = ClubDates.calendar.date(byAdding: .day, value: -1, to: todayStart),
           ClubDates.calendar.isDate(day, inSameDayAs: yesterday) {
            return "昨天"
        }
        return ClubDates.label(day, format: "M月d日")
    }

    private func refreshDay(_ targetDate: Date, force: Bool) async {
        guard health.enabled else { return }
        if !health.writeWorkoutsEnabled {
            await health.setWorkoutWritingEnabled(true)
        }
        await health.refresh(targetDate, force: force)
        if let h = health.summary(for: targetDate), h.hasData {
            _ = store.saveHealthIfChanged(h, on: targetDate)
        }
    }

    private func refreshRecent(force: Bool) async {
        guard health.enabled else { return }
        scanningRecent = true
        defer { scanningRecent = false }
        let days = recentDays
        // 普通进页：刷新今天 + 昨天（或入口指定日），更早 2–6 天若本地已有健康摘要则直接复用；下拉刷新时全量重扫 7 天。
        for (index, day) in days.enumerated() {
            if Task.isCancelled { break }
            if !force && index >= 2 && store.log(for: day).health != nil { continue }
            await refreshDay(day, force: force || index == 0)
        }
    }

    private func autoImportAcrossRecentDays() -> Int {
        var total = 0
        for day in recentDays where !ClubDates.isFuture(day) {
            total += store.autoImportEligibleHealthWorkouts(on: day)
        }
        return total
    }

    private func importSingle(_ item: RecentWorkoutItem) {
        BojiHaptics.selection()
        if store.importExternalHealthWorkout(item.workout, on: item.day, isAuto: false) {
            BojiHaptics.success()
            BojiToastCenter.shared.show(
                "已计入「\(item.workout.name)」",
                detail: "\(relativeDayLabel(item.day))  \(BojiExternalWorkouts.summary(item.workout))"
            )
        }
    }

    private func importAllRecent() {
        let targets = batchImportTargets
        guard !targets.isEmpty else { return }
        BojiHaptics.selection()
        if !store.memberWritesAllowed {
            _ = store.importExternalHealthWorkout(targets[0].workout, on: targets[0].day, isAuto: false)
            return
        }
        var importedCount = 0
        for item in targets {
            if store.importExternalHealthWorkout(item.workout, on: item.day, isAuto: false) {
                importedCount += 1
            }
        }
        if importedCount > 0 {
            BojiHaptics.success()
            BojiToastCenter.shared.show("已计入 \(importedCount) 项运动")
        }
    }

    @ViewBuilder
    var body: some View {
        if embeddedInNavigation {
            pageContent
                .tint(BojiColor.inkPrimary)
        } else {
            NavigationStack {
                pageContent
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { DismissButton() }
                    ToolbarItem(placement: .topBarTrailing) { moreMenuButton }
                    }
                    .environment(\.clubEmbeddedNavigation132, false)
                    .environment(\.clubPushed132, false)
                    .clubKeyboardDone()
            }
            .tint(BojiColor.inkPrimary)
        }
    }

    private var moreMenuButton: some View {
        Menu {
            if health.enabled {
                Button {
                    BojiHaptics.tick()
                    Task { await refreshRecent(force: true) }
                } label: {
                    Label("立即刷新数据", systemImage: "arrow.clockwise")
                }
                .disabled(health.busy || scanningRecent)
            }
            Button {
                BojiHaptics.tick()
                showHealthConnectGuide = true
            } label: {
                Label("权限与健康详情", systemImage: "heart.text.square")
            }
            Button {
                BojiHaptics.tick()
                importing = true
            } label: {
                Label("导入户外轨迹 (.TCX)", systemImage: "map")
            }
            .disabled(health.busy)
            if health.enabled || !health.days.isEmpty {
                Divider()
                Button(role: .destructive) {
                    confirmDisconnect = true
                } label: {
                    Label("重置本机健康缓存", systemImage: "trash")
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(BojiColor.textPrimary)
                .accessibilityLabel("更多选项")
        }
    }

    private var pageContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if !health.enabled {
                    disconnectedHeroContent
                } else {
                    connectedStatusCard
                    otherWorkoutRuleSection
                    recentWorkoutsSection
                }

                if let error {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundStyle(BojiSemantic.danger)
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(BojiSemantic.danger)
                        Spacer(minLength: 8)
                        Button {
                            self.error = nil
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(BojiColor.textTertiary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(BojiDS3.Space.card)
                    .bojiDS3Card()
                }
            }
            .padding(.horizontal, BojiDS3.Space.page)
            .padding(.top, 12)
            .padding(.bottom, 40)
            .animation(BojiDS3.Motion.spring(reduceMotion), value: health.enabled)
        }
        .environment(\.clubPageProvidesCardMargin, true)
        .scrollIndicators(.hidden)
        .background(Color.appBackground.ignoresSafeArea())
        .refreshable {
            await refreshRecent(force: true)
        }
        .navigationTitle("健康同步")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if embeddedInNavigation {
                ToolbarItem(placement: .navigationBarTrailing) { moreMenuButton }
            }
        }
        .task(id: "\(ClubDates.key(anchorDayStart))-\(health.enabled)") {
            guard health.enabled else { return }
            await refreshRecent(force: false)
        }
        .onAppear { if owner == nil { owner = store.editingAccountID } }
        .bojiOnChange(of: store.editingAccountID) { _, id in
            if owner == nil { owner = id }
            else if id != owner { dismiss() }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [UTType(filenameExtension: "tcx") ?? .xml, .xml], allowsMultipleSelection: false) { result in
            do {
                guard let url = try result.get().first else { return }
                importPreview = try health.inspectTCX(url); error = nil
            } catch { self.error = AppErrorText.message(error) }
        }
        .confirmationDialog("停止读取并清除本机缓存？", isPresented: $confirmDisconnect, titleVisibility: .visible) {
            Button("停止并清除", role: .destructive) { health.disconnect() }
        } message: {
            Text("仅清除本机健康缓存并断开同步；已计入的训练记录不受影响。")
        }
        .sheet(item: $importPreview) { inspection in
            TCXPreviewView(inspection: inspection) {
                let importedDate = try health.importTCX(inspection, expectedAccountID: owner)
                date = importedDate
                importPreview = nil
                BojiHaptics.success()
                BojiToastCenter.shared.show("已导入轨迹记录", detail: ClubDates.label(importedDate, format: "M月d日"))
            }
        }
        .sheet(isPresented: $showHealthConnectGuide) {
            BojiHealthConnectSheet()
        }
        .sheet(isPresented: $showAutoImportRules) {
            HealthAutoImportRuleSheet(
                minMinutes: $autoImportMinMinutes,
                kindsRaw: $autoImportKindsRaw
            ) {
                let count = autoImportAcrossRecentDays()
                if count > 0 {
                    BojiHaptics.success()
                    BojiToastCenter.shared.show("已按新规则计入 \(count) 项运动")
                }
            }
        }
        .sheet(isPresented: $showThirdPartyGuide) {
            HealthThirdPartyGuideSheet()
        }
        .sheet(isPresented: $showDateLookup) {
            HealthDateLookupSheet(initialDate: anchorDayStart)
        }
    }

    // MARK: 未授权单屏引导态

    private var disconnectedHeroContent: some View {
        VStack(spacing: 24) {
            VStack(spacing: 12) {
                BojiAppleHealthAppIcon(size: 66)
                    .padding(.bottom, 4)
                Text("连接 Apple 健康")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .multilineTextAlignment(.center)
                Text("同步步数、睡眠与心率，也可将手表或其他 App 记的运动一键算进薄肌。")
                    .font(.subheadline)
                    .foregroundStyle(BojiColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 16)
            .padding(.horizontal, 12)

            VStack(spacing: 0) {
                BojiStatusRow(title: "自动同步日常体征", subtitle: "步数、睡眠、静息心率与活动能量", state: .off)
                BojiStatusRow(title: "计入其他 App 运动", subtitle: "骑行、游泳、徒步、滑雪机等不重复算消耗", state: .off)
                BojiStatusRow(title: "支持多品牌手环", subtitle: "华为、小米、佳明写入 Apple 健康即可同步", state: .off, showsDivider: false)
            }
            .padding(.horizontal, BojiDS3.Space.card)
            .bojiDS3Card()

            VStack(spacing: 12) {
                Button {
                    BojiHaptics.selection()
                    showHealthConnectGuide = true
                } label: {
                    Text("开启 Apple 健康授权")
                }
                .buttonStyle(BojiAiryPrimaryButtonStyle())
                .disabled(!health.available)

                Button {
                    BojiHaptics.tick()
                    showThirdPartyGuide = true
                } label: {
                    Text("华为 / 小米 / 佳明手环怎么接入？")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(BojiColor.textSecondary)
                }
                .buttonStyle(.plain)
                .padding(.top, 2)
            }
        }
    }

    // MARK: 1. 顶部连接状态卡

    private var connectedStatusCard: some View {
        VStack(spacing: 0) {
            Button {
                BojiHaptics.tick()
                showHealthConnectGuide = true
            } label: {
                HStack(spacing: 12) {
                    BojiAppleHealthAppIcon(size: 36)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Apple 健康")
                            .font(.headline)
                            .foregroundStyle(BojiColor.textPrimary)
                            .lineLimit(1)
                        Text(statusSnapshotLine)
                            .font(.footnote)
                            .monospacedDigit()
                            .foregroundStyle(BojiColor.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    Spacer(minLength: 8)
                    if health.busy || scanningRecent {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        BojiStatusDot(text: "已同步", color: BojiColor.emerald)
                    }
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(BojiColor.textTertiary)
                }
                .padding(.leading, BojiDS3.Space.card)
                .padding(.trailing, ListMetrics.chevronTrailingInset)
                .padding(.vertical, 16)
                .contentShape(Rectangle())
            }
            .buttonStyle(.bojiTap)

            AppListHairline()

            ClubListActionRow(
                symbol: "applewatch",
                title: "其他品牌手环接入",
                statusText: "华为、小米、佳明",
                showsChevron: true
            ) {
                showThirdPartyGuide = true
            }
        }
        .bojiDS3Card()
    }

    // MARK: 2. 其他运动自动同步卡

    private var otherWorkoutRuleSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            BojiSectionLabel(title: "其他运动")
            VStack(spacing: 0) {
                ClubListToggleRow(
                    symbol: "arrow.triangle.2.circlepath",
                    title: "自动计入其他运动",
                    subtitle: "手表「体能训练」的骑行、游泳、徒步等自动记入",
                    isOn: $autoImportEnabled
                )
                .bojiOnChange(of: autoImportEnabled) { _, on in
                    if on {
                        let count = autoImportAcrossRecentDays()
                        if count > 0 {
                            BojiHaptics.success()
                            BojiToastCenter.shared.show("已自动计入 \(count) 项近期运动")
                        }
                    }
                }

                if autoImportEnabled {
                    AppListHairline()
                    ClubListActionRow(
                        symbol: "slider.horizontal.3",
                        title: "同步规则",
                        statusText: "≥ \(autoImportMinMinutes) 分钟，\(selectedAutoKinds.count) 类",
                        showsChevron: true
                    ) {
                        showAutoImportRules = true
                    }
                    .transition(.opacity)
                }
            }
            .bojiDS3Card()
            .animation(BojiDS3.Motion.quick(reduceMotion), value: autoImportEnabled)
        }
    }

    // MARK: 3. 近 7 天可计入运动卡

    private var recentWorkoutsSection: some View {
        let items = recentExternalWorkouts
        let pendingCount = batchImportTargets.count
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center) {
                Text("近期可计入")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(BojiColor.textSecondary)
                    .padding(.leading, 4)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Button {
                    BojiHaptics.tick()
                    showDateLookup = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "calendar")
                            .font(.system(size: 11, weight: .semibold))
                        Text("按日期查找")
                            .font(.footnote.weight(.medium))
                    }
                    .foregroundStyle(BojiColor.textSecondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(BojiColor.cardSurface, in: Capsule())
                    .overlay {
                        Capsule()
                            .strokeBorder(BojiColor.outline.opacity(0.45), lineWidth: 0.5)
                            .allowsHitTesting(false)
                    }
                }
                .buttonStyle(.bojiTap)
            }

            VStack(spacing: 0) {
                if items.isEmpty {
                    HStack(spacing: 12) {
                        Group {
                            if scanningRecent {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "figure.mixed.cardio")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(BojiColor.textTertiary)
                            }
                        }
                        .frame(width: 36, height: 36)
                        .background(BojiColor.subtleSurface, in: Circle())

                        VStack(alignment: .leading, spacing: 2) {
                            Text(scanningRecent ? "正在读取近 7 天运动…" : "近 7 天暂无其他 App 运动")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(BojiColor.textPrimary)
                            Text("下拉刷新，或点右上角「按日期查找」查看更早记录")
                                .font(.caption)
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(BojiDS3.Space.card)
                } else {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        recentWorkoutRow(item)
                        if index < items.count - 1 {
                            AppListHairline()
                        }
                    }

                    if pendingCount >= 2 {
                        AppListHairline()
                        Button {
                            importAllRecent()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "checkmark.circle")
                                    .font(.subheadline.weight(.semibold))
                                Text("全部计入（\(pendingCount) 项）")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .foregroundStyle(BojiColor.textPrimary)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.bojiTap)
                    }
                }
            }
            .bojiDS3Card()
        }
    }

    private func recentWorkoutRow(_ item: RecentWorkoutItem) -> some View {
        HStack(spacing: 12) {
            Image(systemName: BojiExternalWorkouts.symbol(item.workout))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(item.imported ? BojiSemantic.success : BojiColor.textSecondary)
                .frame(width: 36, height: 36)
                .background(
                    (item.imported ? BojiSemantic.success.opacity(0.12) : BojiColor.subtleSurface),
                    in: Circle()
                )

            VStack(alignment: .leading, spacing: 2) {
                Text(item.workout.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .lineLimit(1)
                Text("\(relativeDayLabel(item.day)) \(item.workout.start.formatted(date: .omitted, time: .shortened))  \(BojiExternalWorkouts.summary(item.workout))")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(BojiColor.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
            }

            Spacer(minLength: 8)

            if item.imported {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption.weight(.semibold))
                    Text("已计入")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(BojiSemantic.success)
            } else if !ClubDates.isFuture(item.day) {
                Button {
                    importSingle(item)
                } label: {
                    Text("计入")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(BojiColor.invertedInk)
                        .padding(.horizontal, 14)
                        .frame(height: 30)
                        .background(BojiColor.inkPrimary, in: Capsule())
                }
                .buttonStyle(.bojiTap)
            }
        }
        .padding(.horizontal, BojiDS3.Space.card)
        .padding(.vertical, 12)
    }
}

// MARK: - 同步规则半屏弹窗（时长分段 + 运动类型胶囊网格）

private struct HealthAutoImportRuleSheet: View {
    @Binding var minMinutes: Int
    @Binding var kindsRaw: String
    var onChanged: () -> Void
    @Environment(\.dismiss) private var dismiss

    private let minuteOptions: [(Int, String)] = [(5, "5分"), (10, "10分"), (15, "15分"), (20, "20分"), (30, "30分")]
    private var selected: Set<String> { BojiExternalWorkouts.selectedAutoImportKinds(raw: kindsRaw) }

    private func toggle(_ code: String) {
        var set = selected
        if set.contains(code) { set.remove(code) } else { set.insert(code) }
        kindsRaw = set.sorted().joined(separator: ",")
        BojiHaptics.selection()
        onChanged()
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 10) {
                        BojiSectionLabel(title: "最短有效时长")
                        BojiGlassSegmentedBar(selection: $minMinutes, options: minuteOptions, height: 42)
                            .bojiOnChange(of: minMinutes) { _, _ in onChanged() }
                        Text("低于 \(minMinutes) 分钟的零散记录不会自动计入。")
                            .font(.caption)
                            .foregroundStyle(BojiColor.textSecondary)
                            .padding(.horizontal, 4)
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .center) {
                            Text("自动计入的运动类型")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(BojiColor.textSecondary)
                                .padding(.leading, 4)
                                .accessibilityAddTraits(.isHeader)
                            Spacer()
                            Text("已选 \(selected.count) 项")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(BojiColor.textSecondary)
                        }

                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                            ForEach(BojiExternalWorkouts.selectableKinds) { option in
                                let picked = selected.contains(option.code)
                                Button {
                                    toggle(option.code)
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: option.symbol)
                                            .font(.system(size: 13, weight: .semibold))
                                            .frame(width: 18)
                                        Text(option.title)
                                            .font(.footnote.weight(.medium))
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.8)
                                        Spacer(minLength: 4)
                                        if picked {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 11, weight: .bold))
                                        }
                                    }
                                    .foregroundStyle(picked ? BojiColor.invertedInk : BojiColor.textPrimary)
                                    .padding(.horizontal, 12)
                                    .frame(height: 44)
                                    .background(
                                        picked ? BojiColor.inkPrimary : BojiColor.cardSurface,
                                        in: RoundedRectangle(cornerRadius: BojiDS3.Radius.row, style: .continuous)
                                    )
                                }
                                .buttonStyle(.bojiTap)
                            }
                        }

                        Text("默认不勾选步行，避免日常散步误打卡；自动计入不会覆盖当天力量计划。")
                            .font(.caption)
                            .foregroundStyle(BojiColor.textSecondary)
                            .padding(.horizontal, 4)
                    }
                }
                .padding(.horizontal, BojiDS3.Space.page)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle("自动计入规则")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

// MARK: - 其他品牌手环接入指引（华为 / 小米 / 佳明 3 步半屏卡）

private struct HealthThirdPartyGuideSheet: View {
    private enum Brand: String, CaseIterable, Hashable {
        case huawei, xiaomi, garmin
        var label: String {
            switch self {
            case .huawei: return "华为"
            case .xiaomi: return "小米"
            case .garmin: return "佳明"
            }
        }
        var appName: String {
            switch self {
            case .huawei: return "华为运动健康"
            case .xiaomi: return "小米运动健康"
            case .garmin: return "Garmin Connect"
            }
        }
        var steps: [(String, String)] {
            switch self {
            case .huawei:
                return [
                    ("打开「华为运动健康」", "底部切换到「我的」页面"),
                    ("进入数据共享设置", "隐私管理 → 数据共享与授权"),
                    ("开启「Apple 健康」", "打开全部开关，回到薄肌下拉刷新")
                ]
            case .xiaomi:
                return [
                    ("打开「小米运动健康」", "底部切换到「我的」页面"),
                    ("进入第三方数据", "点击「第三方数据」→「Apple 健康」"),
                    ("开启数据同步", "允许写入步数、睡眠与运动，回到薄肌下拉刷新")
                ]
            case .garmin:
                return [
                    ("打开「Garmin Connect」", "底部进入「更多」→「设置」"),
                    ("进入连接的应用", "选择「已连接的应用」→「Apple 健康」"),
                    ("开启健康写入", "打开同步开关，回到薄肌下拉刷新")
                ]
            }
        }
    }

    @State private var brand: Brand = .huawei
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    BojiGlassSegmentedBar(
                        selection: $brand,
                        options: Brand.allCases.map { ($0, $0.label) },
                        height: 42
                    )

                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(brand.steps.enumerated()), id: \.offset) { index, step in
                            HStack(alignment: .top, spacing: 12) {
                                Text("\(index + 1)")
                                    .font(.footnote.weight(.bold).monospacedDigit())
                                    .foregroundStyle(BojiColor.invertedInk)
                                    .frame(width: 24, height: 24)
                                    .background(BojiColor.inkPrimary, in: Circle())
                                    .padding(.top, 1)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(step.0)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(BojiColor.textPrimary)
                                    Text(step.1)
                                        .font(.footnote)
                                        .foregroundStyle(BojiColor.textSecondary)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, BojiDS3.Space.card)
                            .padding(.vertical, 14)

                            if index < brand.steps.count - 1 {
                                ClubHairlineBar(leading: 52, trailing: BojiDS3.Space.card)
                            }
                        }
                    }
                    .bojiDS3Card()

                    Text("通过 Apple 健康中转后，\(brand.appName) 的步数、睡眠、心率与运动记录会自动同步到薄肌。腕上实时记组目前仅支持 Apple Watch。")
                        .font(.caption)
                        .foregroundStyle(BojiColor.textSecondary)
                        .padding(.horizontal, 4)
                }
                .padding(.horizontal, BojiDS3.Space.page)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle("其他品牌手环接入")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

// MARK: - 按任意历史日期查找并计入运动

private struct HealthDateLookupSheet: View {
    @State private var lookupDate: Date
    @EnvironmentObject private var health: HealthDataService
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    init(initialDate: Date) {
        let today = ClubDates.calendar.startOfDay(for: Date())
        let clamped = min(today, ClubDates.calendar.startOfDay(for: initialDate))
        _lookupDate = State(initialValue: clamped)
    }

    private var todayStart: Date { ClubDates.calendar.startOfDay(for: Date()) }
    private var daySummary: HealthDay? { health.summary(for: lookupDate) ?? store.log(for: lookupDate).health }
    private var externalWorkouts: [DeviceWorkout] {
        let ownPrefix = Bundle.main.bundleIdentifier ?? "com.bojiclub"
        let dayLog = store.log(for: lookupDate)
        let hasAppStrength = dayLog.hasConfirmedTraining
            || dayLog.exercises.contains { !$0.isCardioExercise && $0.sets.contains(where: \.validCompletion) }
        return (daySummary?.workouts ?? []).filter { w in
            guard w.segmentGroup == nil, w.minutes >= 1 else { return false }
            let isOwn = w.source.id.hasPrefix(ownPrefix) || w.source.id.lowercased().contains("bojiclub")
            if isOwn { return false }
            let kind = w.comparableKind ?? w.name
            if kind == "strength" && hasAppStrength { return false }
            return true
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack {
                        Label("选择日期", systemImage: "calendar")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(BojiColor.textPrimary)
                        Spacer()
                        DatePicker("选择日期", selection: $lookupDate, in: ...todayStart, displayedComponents: .date)
                            .labelsHidden()
                            .tint(BojiColor.inkPrimary)
                    }
                    .padding(.horizontal, BojiDS3.Space.card)
                    .padding(.vertical, 12)
                    .bojiDS3Card()

                    VStack(alignment: .leading, spacing: 8) {
                        BojiSectionLabel(title: "\(ClubDates.label(lookupDate, format: "M月d日")) 运动记录")
                        VStack(spacing: 0) {
                            if externalWorkouts.isEmpty {
                                HStack(spacing: 12) {
                                    Group {
                                        if health.busy {
                                            ProgressView().controlSize(.small)
                                        } else {
                                            Image(systemName: "figure.mixed.cardio")
                                                .font(.system(size: 15, weight: .semibold))
                                                .foregroundStyle(BojiColor.textTertiary)
                                        }
                                    }
                                    .frame(width: 36, height: 36)
                                    .background(BojiColor.subtleSurface, in: Circle())
                                    Text(health.busy ? "正在读取该日记录…" : "这一天在 Apple 健康里没有其他运动记录")
                                        .font(.footnote)
                                        .foregroundStyle(BojiColor.textSecondary)
                                    Spacer(minLength: 0)
                                }
                                .padding(BojiDS3.Space.card)
                            } else {
                                ForEach(Array(externalWorkouts.enumerated()), id: \.element.id) { index, workout in
                                    let imported = store.isExternalHealthWorkoutImported(workout.id, on: lookupDate)
                                    HStack(spacing: 12) {
                                        Image(systemName: BojiExternalWorkouts.symbol(workout))
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundStyle(imported ? BojiSemantic.success : BojiColor.textSecondary)
                                            .frame(width: 36, height: 36)
                                            .background(imported ? BojiSemantic.success.opacity(0.12) : BojiColor.subtleSurface, in: Circle())
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(workout.name)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(BojiColor.textPrimary)
                                            Text("\(workout.start.formatted(date: .omitted, time: .shortened))  \(BojiExternalWorkouts.summary(workout))")
                                                .font(.caption)
                                                .monospacedDigit()
                                                .foregroundStyle(BojiColor.textSecondary)
                                        }
                                        Spacer(minLength: 8)
                                        if imported {
                                            HStack(spacing: 4) {
                                                Image(systemName: "checkmark.circle.fill")
                                                Text("已计入")
                                            }
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(BojiSemantic.success)
                                        } else {
                                            Button {
                                                BojiHaptics.selection()
                                                if store.importExternalHealthWorkout(workout, on: lookupDate, isAuto: false) {
                                                    BojiHaptics.success()
                                                    BojiToastCenter.shared.show("已将「\(workout.name)」计入\(ClubDates.label(lookupDate, format: "M月d日"))运动")
                                                }
                                            } label: {
                                                Text("计入")
                                                    .font(.footnote.weight(.semibold))
                                                    .foregroundStyle(BojiColor.invertedInk)
                                                    .padding(.horizontal, 14)
                                                    .frame(height: 30)
                                                    .background(BojiColor.inkPrimary, in: Capsule())
                                            }
                                            .buttonStyle(.bojiTap)
                                        }
                                    }
                                    .padding(.horizontal, BojiDS3.Space.card)
                                    .padding(.vertical, 12)

                                    if index < externalWorkouts.count - 1 {
                                        AppListHairline()
                                    }
                                }
                            }
                        }
                        .bojiDS3Card()
                    }
                }
                .padding(.horizontal, BojiDS3.Space.page)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle("按日期查找")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .task(id: ClubDates.key(lookupDate)) {
                guard health.enabled else { return }
                await health.refresh(lookupDate, force: true)
                if let h = health.summary(for: lookupDate), h.hasData {
                    _ = store.saveHealthIfChanged(h, on: lookupDate)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

struct WorkoutHealthLinkCard: View {
    let date: Date
    var allowsManage = true
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var health: HealthDataService
    @State private var showConnections = false
    @State private var shareReview: HealthShareReviewRequest?
    private var day: DayLog { store.log(for: date).trainingLog }
    private var linked: DeviceWorkout? {
        guard let all = day.health?.workouts, let primary = all.first(where: { $0.id == day.linkedDeviceWorkoutID }) else { return nil }
        // BUILD170：手表分段记录（力量 + 有氧）合成一条显示。
        return WorkoutAssociation.mergingSegments(of: primary, in: all).matched
    }
    private var candidateSummary: HealthDay? {
        if let local = health.summary(for: date), !local.workouts.isEmpty { return local }
        return day.health
    }

    var body: some View {
        Section("本次训练与手表记录") {
            if let linked {
                Text("已关联：\(linked.name)").font(.subheadline.weight(.semibold))
                Text("\(linked.start.formatted(date: .omitted, time: .shortened))–\(linked.end.formatted(date: .omitted, time: .shortened))  \(linked.source.name)")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Metric(title: "设备训练时长", value: linked.minutes.formatted(.number.precision(.fractionLength(0))), unit: "分钟")
                    Metric(title: "本次平均心率", value: linked.averageHeartRate.map { $0.formatted(.number.precision(.fractionLength(0))) } ?? "—", unit: "次 / 分")
                    Metric(title: "设备估算消耗", value: linked.calories.map { $0.formatted(.number.precision(.fractionLength(0))) } ?? "—", unit: "kcal")
                }
                Button("取消关联", role: .destructive) { store.linkDeviceWorkout(nil, on: date) }.buttonStyle(DestructiveButton())
            } else {
                Text("App 保留动作、重量和组数；手表补充同一次训练的时长、心率和消耗。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if candidateSummary?.workouts.isEmpty == false {
                Button(linked == nil ? "核对并关联设备训练" : "更换关联") {
                    guard let owner = store.editingAccountID, let summary = candidateSummary else { return }
                    shareReview = HealthShareReviewRequest(ownerID: owner, date: date, summary: summary, day: store.log(for: date), allowsLink: true)
                }
                .buttonStyle(SecondaryButton())
            }
        }
        .sheet(isPresented: $showConnections) { HealthConnectionsView(date: date) }
        .sheet(item: $shareReview) { request in HealthShareReviewView(request: request) }
    }
}

struct HealthShareReviewView: View {
    let request: HealthShareReviewRequest
    var onSaved: (() -> Void)? = nil
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var selectedID: String?
    @State private var initialized = false
    @State private var shareOnly = false
    @State private var submitting = false
    @State private var error: String?
    private var day: DayLog { store.log(for: request.date) }
    private var workouts: [DeviceWorkout] { request.summary.workouts }
    private var suggestions: Set<String> { WorkoutAssociation.suggestedIDs(for: day, workouts: workouts) }
    private var reservedIDs: Set<String> { Set((day.workoutSessions ?? []).filter { $0.id != day.activeWorkoutSessionID }.compactMap(\.linkedDeviceWorkoutID)) }
    private var selected: DeviceWorkout? { workouts.first { $0.id == selectedID } }
    private var linkingID: String? { request.allowsLink && !shareOnly ? selectedID : nil }
    private var issue: String? { HealthShareConsent.issue(request, workoutID: linkingID, current: day, ownerID: store.editingAccountID) }
    private var needsSelection: Bool { request.allowsLink && !shareOnly && selected == nil }

    var body: some View {
        let validationIssue = issue
        return ClubNavigationStack132 {
            List {
                Section {
                    Text("\(ClubDates.label(request.date))  \(request.allowsLink ? "核对并关联本机训练" : "核对并保存到本机")")
                        .bojiFont(.exerciseName)
                        .foregroundStyle(BojiColor.textPrimary)
                    HealthMetricsView(summary: request.summary)
                }
                if request.allowsLink {
                    Section("选择同一次设备训练") {
                        ForEach(workouts) { workout in
                            Button { selectedID = workout.id; shareOnly = false; error = nil } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(workout.name).font(.body.weight(.medium))
                                        Text("\(workout.start.formatted(date: .abbreviated, time: .shortened))–\(workout.end.formatted(date: .abbreviated, time: .shortened))")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if !shareOnly && selectedID == workout.id { Image(systemName: "checkmark.circle.fill") }
                                }
                            }
                            .buttonStyle(ClubMotionButton())
                            .disabled(reservedIDs.contains(workout.id))
                        }
                        Button { shareOnly = true; error = nil } label: {
                            HStack { Text("只保存在本机，不新增关联"); Spacer(); if shareOnly { Image(systemName: "checkmark.circle.fill") } }
                        }
                        .buttonStyle(ClubMotionButton())
                    }
                }
                if let validationIssue {
                    Section { Text(validationIssue).font(.caption).foregroundStyle(.red) }
                }
                if let error {
                    Section { Text(error).font(.caption).foregroundStyle(.red) }
                }
            }
            .clubListSurface()
            .navigationTitle(request.allowsLink ? "核对健康与训练" : "核对健康数据")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(submitting) } }
            .safeAreaInset(edge: .bottom) {
                Button {
                    guard !submitting, !needsSelection, issue == nil else { return }
                    submitting = true
                    if store.saveHealthAndLink(request, workoutID: linkingID) { onSaved?(); dismiss() }
                    else { error = store.takeMessage(fallback: "保存失败，请重试。"); submitting = false }
                } label: {
                    Text(linkingID == nil ? "确认保存" : "确认并关联这次训练")
                }
                .buttonStyle(PrimaryButton())
                .disabled(submitting || needsSelection || validationIssue != nil)
                .padding(.horizontal, ClubUI.pageInset)
                .padding(.vertical, 12)
                .background(.regularMaterial)
            }
            .onAppear {
                guard store.editingAccountID == request.ownerID else { dismiss(); return }
                guard !initialized else { return }; initialized = true
                selectedID = HealthShareConsent.initialWorkoutID(request, day: day)
                shareOnly = !request.allowsLink || workouts.isEmpty
            }
            .bojiOnChange(of: store.editingAccountID) { _, id in if id != request.ownerID { dismiss() } }
        }
    }
}


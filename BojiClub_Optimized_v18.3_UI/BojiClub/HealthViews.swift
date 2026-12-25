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

// MARK: - 精简原生化后的「穿戴状态与户外轨迹导入」页（移除繁杂的品牌教程墙、BundleID 选择器与逐日分享弹窗）

struct HealthConnectionsView: View {
    @State var date: Date
    @EnvironmentObject private var health: HealthDataService
    @EnvironmentObject private var account: AccountService
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var importing = false
    @State private var importPreview: TCXInspection?
    @State private var shareReview: HealthShareReviewRequest?
    @State private var confirmDisconnect = false
    @State private var showHealthConnectGuide = false
    @State private var error: String?
    @State private var owner: Int?

    private var summary: HealthDay? { health.summary(for: date) ?? store.log(for: date).health }

    var body: some View {
        ClubNavigationStack132 {
            List {
                // 1. Apple 健康连接与自动同步状态（连接即自动开启步数/睡眠读取与训练自动写回）
                Section {
                    HStack(spacing: 12) {
                        Image(systemName: health.enabled ? "checkmark.seal.fill" : "heart.text.square.fill")
                            .font(.title2)
                            .foregroundStyle(health.enabled ? BojiColor.emerald : .red)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(health.enabled ? "Apple 健康已连接（自动读写同步）" : "尚未连接 Apple 健康")
                                .font(.subheadline.weight(.semibold))
                            Text(health.connectionStatus(for: date))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(health.enabled ? "刷新" : "授权连接") {
                            BojiHaptics.tick()
                            if !health.enabled {
                                showHealthConnectGuide = true
                                return
                            }
                            let requestedDate = date
                            Task {
                                if !health.writeWorkoutsEnabled {
                                    await health.setWorkoutWritingEnabled(true)
                                }
                                await health.refresh(requestedDate, force: true)
                                if let h = health.summary(for: requestedDate) {
                                    _ = store.saveHealth(h, on: requestedDate)
                                }
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.borderedProminent)
                        .tint(BojiColor.actionBlue)
                        .controlSize(.small)
                        .disabled(health.busy || !health.available)
                    }
                    Button {
                        BojiHaptics.tick()
                        showHealthConnectGuide = true
                    } label: {
                        Label("查看健康详情与权限指引", systemImage: "heart.text.square")
                            .font(.subheadline)
                            .foregroundStyle(BojiColor.actionBlue)
                    }
                    DisclosureGroup("华为 / 小米 / 佳明手表手环怎么同步？") {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("薄肌俱乐部会自动读取 Apple 健康里的全部数据来源。只要将手环或手表的数据写入 Apple 健康，步数、心率、睡眠、体重与运动记录即可同步进来：")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("• 华为运动健康：我的 → 隐私管理 → 数据共享与授权 → 开启「Apple 健康」")
                                Text("• 小米运动健康：我的 → 第三方数据 → 开启「Apple 健康」")
                                Text("• 佳明 Connect：更多 → 设置 → 连接的应用 → 开启「Apple 健康」")
                            }
                            .font(.caption)
                            .foregroundStyle(.primary)
                            Text("提示：开启后回到本页点「刷新」即可读取；训练时的腕上实时心率与自动记组目前仅支持 Apple Watch。")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                    .font(.subheadline)
                } header: {
                    Text("Apple 健康连接")
                } footer: {
                    Text("读取步数、睡眠、心率及经 Apple 健康同步的穿戴设备数据，练完写回 Apple 健康")
                }

                // 2. 今日已读取体征快览
                if let summary, summary.hasData {
                    Section("今日已同步体征（\(ClubDates.label(date, format: "M月d日"))）") {
                        LabeledContent("步数", value: summary.steps.map { "\(Int($0.value.rounded())) 步" } ?? "—")
                        LabeledContent("活动能量", value: summary.activeEnergy.map { "\(Int($0.value.rounded())) kcal" } ?? "—")
                        LabeledContent("睡眠", value: (summary.nightSleep ?? summary.sleep).map { String(format: "%.1f 小时", $0.value) } ?? "—")
                        LabeledContent("步行 + 跑步距离", value: summary.distanceKM.map { String(format: "%.2f km", $0.value) } ?? "—")
                        LabeledContent("爬楼层数", value: summary.flightsClimbed.map { "\(Int($0.value.rounded())) 层" } ?? "—")
                        LabeledContent("静息心率", value: summary.restingHeartRate.map { "\(Int($0.value.rounded())) bpm" } ?? "—")
                    }
                }

                // 3. 户外运动文件 (TCX) 导入与手表训练关联
                Section {
                    Button {
                        BojiHaptics.tick()
                        importing = true
                    } label: {
                        Label("导入户外运动轨迹文件 (.TCX)", systemImage: "map.fill")
                    }
                    .disabled(health.busy)

                    if let summary, !summary.workouts.isEmpty {
                        ForEach(summary.workouts) { workout in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(workout.name).font(.subheadline.weight(.medium))
                                    Text("\(workout.start.formatted(date: .omitted, time: .shortened))  \(Int(workout.minutes.rounded())) 分钟")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if let calories = workout.calories {
                                    Text("\(Int(calories.rounded())) kcal")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                } header: {
                    Text("运动轨迹与手表训练")
                }

                // 4. 缓存管理
                if health.enabled || !health.days.isEmpty {
                    Section {
                        Button("重置本机健康缓存", role: .destructive) {
                            confirmDisconnect = true
                        }
                    }
                }

                if let error {
                    Section {
                        Text(error).font(.caption).foregroundStyle(.red)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background { ClubBackground() }
            .navigationTitle("健康与穿戴同步")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { DismissButton() } }
            .task(id: ClubDates.key(date)) { await health.refresh(date, force: true) }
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
            } message: { Text("如需停止日报健康同步并清除云端摘要，请在隐私设置关闭该选项。") }
            .sheet(item: $importPreview) { inspection in
                TCXPreviewView(inspection: inspection) {
                    date = try health.importTCX(inspection, expectedAccountID: owner)
                    importPreview = nil
                }
            }
            .sheet(item: $shareReview) { request in
                HealthShareReviewView(request: request)
            }
            .sheet(isPresented: $showHealthConnectGuide) {
                BojiHealthConnectSheet()
            }
        }
        .tint(.primary)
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


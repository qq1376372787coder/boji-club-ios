import SwiftUI

/// BOJI Q2.0 开发者/种子真机数据采集工作室（仅通过「设置 → Apple Watch」连点版本号 5 次解锁，普通用户不可见）。
struct BojiQ2CollectorStudioView: View {
    @EnvironmentObject private var account: AccountService
    @EnvironmentObject private var watchSync: BojiWatchSyncService
    @ObservedObject private var manager = BojiQ2ModelManager.shared
    @AppStorage("boji.q2.collector.unlocked") private var collectorUnlocked = true

    @State private var selectedClass: BojiQ2CanonicalClass = .chestFlatPress
    @State private var customExerciseName: String = BojiQ2CanonicalClass.chestFlatPress.defaultExerciseName
    @State private var equipmentText: String = "杠铃"
    @State private var weightText: String = "40"
    @State private var repsCount: Int = 10
    @State private var burstMinutes: Int = 3
    @State private var exportedURL: URL? = nil
    @State private var showShareSheet = false

    private static let muscleGroups = ["胸部", "背部", "肩部", "手臂", "下肢与核心"]

    private var watchModeText: String {
        guard let st = manager.watchCollectorStatus, st.isActive else { return "待机" }
        switch st.mode {
        case "continuous_set": return "正在采组（\(st.activeExerciseName ?? "")）"
        case "continuous_idle": return "连续采录中（组间自动切负样本）"
        case "negative_burst": return "负样本连录（\(st.activeExerciseName ?? "")）"
        default: return "采录中"
        }
    }

    var body: some View {
        List {
            // MARK: 1. 模型版本与手表状态
            Section {
                HStack {
                    Text("iPhone 端模型")
                    Spacer()
                    Text(manager.installedModelVersion)
                        .foregroundStyle(BojiColor.timerAccent)
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                }
                HStack {
                    Text("手表端模型")
                    Spacer()
                    Text(manager.watchCollectorStatus?.installedModelVersion ?? (watchSync.isReachable ? "已联机，点击刷新" : "手表未联机"))
                        .foregroundStyle(BojiColor.textSecondary)
                        .font(.subheadline.monospacedDigit())
                }
                HStack {
                    Text("手表采录状态")
                    Spacer()
                    Text(watchModeText)
                        .font(.subheadline)
                        .foregroundStyle(manager.watchCollectorStatus?.isActive == true ? BojiColor.emerald : BojiColor.textSecondary)
                }
                Button {
                    BojiHaptics.selection()
                    manager.sendCollectorCommand(BojiQ2CollectorControlMessage(action: .pingStatus))
                    Task { await manager.refreshManifestAndSyncModel(account: account, force: true) }
                } label: {
                    HStack {
                        Label("检查并 OTA 热更新模型", systemImage: "arrow.triangle.2.circlepath")
                        Spacer()
                        if manager.isSyncingModel { ProgressView() }
                    }
                }
                if let note = manager.lastModelSyncNote {
                    Text(note).font(.caption).foregroundStyle(BojiColor.textSecondary)
                }
            } header: {
                Text("BOJI Q2.0 底座与 OTA 模型")
            }

            // MARK: 2. 整场连续采录（正样本 + 组间自动切负样本）
            Section {
                Picker("目标标准原型（28 类）", selection: $selectedClass) {
                    ForEach(BojiQ2Taxonomy.positiveClasses) { cls in
                        Text("\(cls.muscleGroup)  \(cls.displayName)").tag(cls)
                    }
                }
                .bojiOnChange(of: selectedClass) { _, next in
                    customExerciseName = next.defaultExerciseName
                }

                TextField("具体动作名（轮换器械变式）", text: $customExerciseName)
                HStack {
                    Text("器械")
                    Spacer()
                    TextField("杠铃/哑铃/绳索/固定器械", text: $equipmentText)
                        .multilineTextAlignment(.trailing)
                        .foregroundStyle(BojiColor.textSecondary)
                }
                HStack {
                    Text("重量 (kg)")
                    Spacer()
                    TextField("0 表示自重", text: $weightText)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 90)
                }
                Stepper("本组真实次数：\(repsCount) 次", value: $repsCount, in: 1...50)

                if manager.watchCollectorStatus?.isActive != true {
                    Button {
                        BojiHaptics.success()
                        manager.sendCollectorCommand(BojiQ2CollectorControlMessage(action: .startContinuous))
                    } label: {
                        Label("在手表开启整场连续采录", systemImage: "record.circle.fill")
                            .foregroundStyle(BojiColor.timerAccent)
                            .font(.body.weight(.semibold))
                    }
                } else if manager.watchCollectorStatus?.mode == "continuous_set" {
                    Button {
                        BojiHaptics.success()
                        manager.sendCollectorCommand(BojiQ2CollectorControlMessage(
                            action: .markSetEnd,
                            canonicalClass: selectedClass.rawValue,
                            exerciseName: customExerciseName,
                            equipment: equipmentText,
                            weightKg: Double(weightText) ?? 0,
                            trueReps: repsCount
                        ))
                    } label: {
                        Label("结束并保存本组（\(repsCount) 次）", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(BojiColor.emerald)
                            .font(.body.weight(.semibold))
                    }
                } else {
                    Button {
                        BojiHaptics.selection()
                        manager.sendCollectorCommand(BojiQ2CollectorControlMessage(
                            action: .markSetStart,
                            canonicalClass: selectedClass.rawValue,
                            exerciseName: customExerciseName,
                            equipment: equipmentText,
                            weightKg: Double(weightText) ?? 0
                        ))
                    } label: {
                        Label("开始采这一组（2 秒倒计时）", systemImage: "play.circle.fill")
                            .foregroundStyle(BojiColor.emerald)
                            .font(.body.weight(.semibold))
                    }
                }

                if manager.watchCollectorStatus?.isActive == true {
                    Button(role: .destructive) {
                        BojiHaptics.tick()
                        manager.sendCollectorCommand(BojiQ2CollectorControlMessage(action: .stopCollector))
                    } label: {
                        Label("停止手表采录", systemImage: "stop.circle")
                    }
                }
            } header: {
                Text("模式 A：整场连续采录（推荐）")
            } footer: {
                Text("开启后可直接在手表点「开始采下一组 / 结束本组」，两组之间走路、喝水、调插销、玩手机将自动切片保存为无损 50Hz 真实负样本。")
            }

            // MARK: 3. 6 类专项负样本一键连录
            Section {
                Stepper("单次连录时长：\(burstMinutes) 分钟", value: $burstMinutes, in: 1...15)
                ForEach(BojiQ2Taxonomy.negativeClasses) { neg in
                    let done = manager.countsByClass[neg.rawValue] ?? 0
                    Button {
                        BojiHaptics.selection()
                        manager.sendCollectorCommand(BojiQ2CollectorControlMessage(
                            action: .startNegativeBurst,
                            canonicalClass: neg.rawValue,
                            exerciseName: neg.displayName,
                            burstDurationSec: burstMinutes * 60
                        ))
                        BojiToastCenter.shared.show("手表已开始录制：\(neg.displayName)", detail: "每 5 秒自动无损切片")
                    } label: {
                        HStack {
                            Text(neg.displayName).foregroundStyle(BojiColor.textPrimary)
                            Spacer()
                            Text("\(done) / \(neg.targetGoalCount) 段")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(done >= neg.targetGoalCount ? BojiColor.emerald : BojiColor.textSecondary)
                        }
                    }
                }
            } header: {
                Text("模式 B：6 类健身房干扰负样本连录")
            }

            // MARK: 4. 采集数据同步与进度统计
            Section {
                HStack {
                    Text("已收无损 50Hz 正样本")
                    Spacer()
                    Text("\(manager.totalPositiveSets) 组").monospacedDigit().foregroundStyle(BojiColor.textPrimary)
                }
                HStack {
                    Text("已收真实负样本")
                    Spacer()
                    Text(String(format: "%d 段（%.1f 分钟）", manager.totalNegativeClips, manager.totalNegativeMinutes))
                        .monospacedDigit()
                        .foregroundStyle(BojiColor.textPrimary)
                }
                HStack {
                    Text("待上传云端数据湖")
                    Spacer()
                    Text("\(manager.pendingUploadCount) 条")
                        .monospacedDigit()
                        .foregroundStyle(manager.pendingUploadCount > 0 ? Color.orange : BojiColor.emerald)
                }

                Button {
                    BojiHaptics.selection()
                    Task {
                        let count = await manager.uploadPendingCaptures(account: account, force: true)
                        if count > 0 {
                            BojiToastCenter.shared.show("已上传 \(count) 条 50Hz 样本至云端")
                        }
                    }
                } label: {
                    HStack {
                        Label("立即上传待同步样本", systemImage: "icloud.and.arrow.up")
                        Spacer()
                        if manager.isUploadingCaptures { ProgressView() }
                    }
                }
                .disabled(manager.isUploadingCaptures || manager.pendingUploadCount == 0)

                Button {
                    if let url = manager.exportLocalDatasetJSONL() {
                        exportedURL = url
                        showShareSheet = true
                    } else {
                        BojiToastCenter.shared.show("本地暂无可导出的 50Hz 样本")
                    }
                } label: {
                    Label("本地导出 JSONL 训练集（离线可用）", systemImage: "square.and.arrow.up")
                }

                if let note = manager.lastUploadNote {
                    Text(note).font(.caption).foregroundStyle(BojiColor.textSecondary)
                }
            } header: {
                Text("云端数据湖同步")
            }

            // MARK: 5. 28 类标准原型分肌群采集进度
            ForEach(Self.muscleGroups, id: \.self) { group in
                let classes = BojiQ2Taxonomy.positiveClasses.filter { $0.muscleGroup == group }
                Section(group) {
                    ForEach(classes) { cls in
                        let done = manager.countsByClass[cls.rawValue] ?? 0
                        let ratio = min(1.0, Double(done) / Double(max(1, cls.targetGoalCount)))
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(cls.displayName)
                                    .font(.subheadline.weight(.medium))
                                Spacer()
                                Text("\(done) / \(cls.targetGoalCount) 组")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(done >= cls.targetGoalCount ? BojiColor.emerald : BojiColor.textSecondary)
                            }
                            ProgressView(value: ratio)
                                .tint(done >= cls.targetGoalCount ? BojiColor.emerald : BojiColor.timerAccent)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }

            Section {
                Button(role: .destructive) {
                    collectorUnlocked = false
                    BojiToastCenter.shared.show("已隐藏 BOJI Q2.0 采集工作室")
                } label: {
                    Text("重新隐藏开发者采集入口")
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("BOJI Q2.0 采集工作室")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            manager.sendCollectorCommand(BojiQ2CollectorControlMessage(action: .pingStatus))
        }
        .sheet(isPresented: $showShareSheet) {
            if let exportedURL {
                ShareSheet(items: [exportedURL])
            }
        }
    }
}

import SwiftUI
import Foundation

// MARK: - 1. 5 天习惯学习卡：智能识别页与 Club AI 页共用同一实现

/// 「学到了什么」的唯一实现。
///
/// 智能识别页与 Club AI 页共用同一份字段、同一份「学到没有」判定，
/// 避免同一份画像在两个页面显示成不同的东西。
struct BojiHabitLearningCard: View {
    let profile: BojiSenseFiveDayProfile
    /// 紧凑模式：Club AI 页空间有限，省略环形进度与 5 段进度条。
    var compact: Bool = false
    /// 可选入口：跳到「手表、耳机和健康」设置。
    var onOpenSensorSettings: (() -> Void)? = nil

    @State private var isExpanded = false

    init(
        profile: BojiSenseFiveDayProfile,
        compact: Bool = false,
        onOpenSensorSettings: (() -> Void)? = nil
    ) {
        self.profile = profile
        self.compact = compact
        self.onOpenSensorSettings = onOpenSensorSettings
    }

    private var learnedCount: Int {
        rows.filter(\.learned).count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            headerRow

            if !compact {
                Rectangle().fill(BojiColor.divider).frame(height: 0.5)
                progressStrip
            }

            Rectangle().fill(BojiColor.divider).frame(height: 0.5)

            Button {
                BojiHaptics.selection()
                withAnimation(.bojiSnappy) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 12) {
                    Text("学到了什么")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                    Spacer(minLength: 8)
                    if learnedCount > 0 {
                        Text("\(learnedCount)/\(rows.count)")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BojiColor.textTertiary)
                }
                .frame(minHeight: 34)
                .contentShape(Rectangle())
            }
            .buttonStyle(.bojiTap)

            if isExpanded {
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { _, row in
                        Rectangle().fill(BojiColor.divider).frame(height: 0.5)
                        habitRow(row)
                            .padding(.vertical, 6)
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if let onOpenSensorSettings {
                Rectangle().fill(BojiColor.divider).frame(height: 0.5)
                Button {
                    BojiHaptics.light()
                    onOpenSensorSettings()
                } label: {
                    ClubAINavRow(symbol: "applewatch", title: "手表、耳机和健康", subtitle: nil) {
                        EmptyView()
                    }
                }
                .buttonStyle(.bojiTap)
            }
        }
    }

    // MARK: - 原创《个人训练基因图谱（5D Training DNA）》头部与 5 维光谱矩阵（彻底告别 Msats 大圆环+7半圆球抄袭感）

    private var headerRow: some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(BojiColor.inkPrimary)
                    .frame(width: 48, height: 48)
                Image(systemName: "waveform.path.ecg.rectangle")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(BojiColor.invertedInk)
            }

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text("训练基因图谱")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .tracking(0.8)
                        .foregroundStyle(BojiColor.emerald)
                    Spacer()
                    Text("\(profile.learnedDays)/5 天采样")
                        .font(.system(size: 11, weight: .bold).monospacedDigit())
                        .foregroundStyle(profile.isReady ? BojiColor.emerald : BojiColor.textSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            (profile.isReady ? BojiColor.emerald : Color.primary).opacity(0.10),
                            in: Capsule()
                        )
                }

                Text(profile.isReady ? "已建立你的个人动作与节奏基线" : "正在建立你的 5 维训练基因图谱")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(BojiColor.textPrimary)

                Text(profile.isReady
                     ? "Apple Watch 与 AirPods 动作感应已按你的个人动作幅度、发力节奏与组间歇自动校准。"
                     : "每次完成一组训练，系统会自动采集发力节奏、组间歇与常用动作特征，满 5 天完成建模。")
                    .font(.system(size: 13))
                    .foregroundStyle(BojiColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - 5 维训练基因光谱矩阵（发力节奏 / 组间恢复 / 肌群偏好 / 容量密度 / 时段规律）

    private var progressStrip: some View {
        let dimensions: [(title: String, valueText: String, progress: Double, ready: Bool, tint: Color)] = [
            (
                "动作偏好",
                profile.learnedTopExercises ? (profile.topExercises.first ?? "已锁定") : "采集中",
                profile.learnedTopExercises ? 1.0 : Double(max(1, profile.learnedDays)) / 5.0,
                profile.learnedTopExercises,
                BojiColor.inkPrimary
            ),
            (
                "主攻肌群",
                profile.learnedDominantMuscle ? (profile.dominantMuscle ?? "均衡") : "采集中",
                profile.learnedDominantMuscle ? min(1.0, max(0.45, profile.dominantMuscleRatio)) : 0.35,
                profile.learnedDominantMuscle,
                BojiColor.emerald
            ),
            (
                "发力节奏",
                profile.learnedTempo ? profile.tempoSummary : "采集中",
                profile.learnedTempo ? 0.88 : 0.40,
                profile.learnedTempo,
                BojiColor.actionBlue
            ),
            (
                "组间恢复",
                profile.learnedRestSeconds ? restText : "采集中",
                profile.learnedRestSeconds ? 0.92 : 0.30,
                profile.learnedRestSeconds,
                Color.orange
            ),
            (
                "黄金时段",
                profile.learnedPreferredWindow ? profile.preferredWindow : "采集中",
                profile.learnedPreferredWindow ? 0.95 : 0.38,
                profile.learnedPreferredWindow,
                Color(red: 0.44, green: 0.38, blue: 0.88)
            )
        ]

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("5 维动作特征光谱")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(BojiColor.textPrimary)
                Spacer()
                Text("已提取 \(learnedCount)/\(rows.count) 项特征")
                    .font(.system(size: 13, weight: .medium).monospacedDigit())
                    .foregroundStyle(BojiColor.textSecondary)
            }

            VStack(spacing: 8) {
                ForEach(Array(dimensions.enumerated()), id: \.offset) { _, dim in
                    HStack(spacing: 10) {
                        Text(dim.title)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(BojiColor.textSecondary)
                            .frame(width: 56, alignment: .leading)

                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(BojiColor.inputSurface)
                                Capsule()
                                    .fill(dim.tint.opacity(dim.ready ? 0.88 : 0.35))
                                    .frame(width: max(12, geo.size.width * dim.progress))
                            }
                        }
                        .frame(height: 7)

                        Text(dim.valueText)
                            .font(.system(size: 13, weight: .semibold).monospacedDigit())
                            .foregroundStyle(dim.ready ? BojiColor.textPrimary : BojiColor.textTertiary)
                            .lineLimit(1)
                            .frame(width: 84, alignment: .trailing)
                    }
                }
            }
            .padding(12)
            .background(BojiColor.subtleSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    /// 7 项固定字段。是否「已学到」一律取 BojiSenseFiveDayProfile 的统一口径，不看中文哨兵。
    private var rows: [BojiHabitLearningRow] {
        [
            BojiHabitLearningRow(
                id: "top",
                icon: "dumbbell.fill",
                title: "常练动作",
                learned: profile.learnedTopExercises,
                value: profile.topExercises.joined(separator: "、"),
                placeholder: "练几组后自动汇总"
            ),
            BojiHabitLearningRow(
                id: "muscle",
                icon: "figure.strengthtraining.traditional",
                title: "常练部位",
                learned: profile.learnedDominantMuscle,
                value: profile.dominantMuscle.map { "\($0) \(Int((profile.dominantMuscleRatio * 100).rounded()))%" } ?? "",
                placeholder: "等待更多记录"
            ),
            BojiHabitLearningRow(
                id: "tempo",
                icon: "speedometer",
                title: "动作节奏",
                learned: profile.learnedTempo,
                value: profile.tempoSummary,
                placeholder: "再练几组后写入"
            ),
            BojiHabitLearningRow(
                id: "rest",
                icon: "timer",
                title: "组间休息",
                learned: profile.learnedRestSeconds,
                value: restText,
                placeholder: "等待更多记录"
            ),
            BojiHabitLearningRow(
                id: "reps",
                icon: "number",
                title: "每组次数",
                learned: profile.learnedRepRange,
                value: profile.repRangeSummary,
                placeholder: "等待更多记录"
            ),
            BojiHabitLearningRow(
                id: "window",
                icon: "clock",
                title: "训练时段",
                learned: profile.learnedPreferredWindow,
                value: profile.preferredWindow,
                placeholder: "等待更多记录"
            ),
            BojiHabitLearningRow(
                id: "scale",
                icon: "chart.bar.fill",
                title: "每次训练",
                learned: profile.learnedSessionScale,
                value: profile.sessionScaleSummary,
                placeholder: "等待更多记录"
            )
        ]
    }

    /// 组间休息的真实格式（m:ss）。没有实测值时这一行显示「学习中」，不会显示这个数字。
    private var restText: String {
        "平均 \(profile.medianRestSeconds / 60):\(String(format: "%02d", profile.medianRestSeconds % 60))"
    }

    private func habitRow(_ row: BojiHabitLearningRow) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: row.icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(row.learned ? BojiColor.textPrimary : BojiColor.textTertiary)
                .frame(width: 24, height: 24)
            Text(row.title)
                .font(.subheadline)
                .foregroundStyle(BojiColor.textPrimary)
            Spacer(minLength: 8)
            if row.learned {
                Text(row.value)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(BojiColor.textPrimary)
                    .multilineTextAlignment(.trailing)
                    .lineLimit(2)
            } else {
                Text(row.placeholder)
                    .font(.caption)
                    .foregroundStyle(BojiColor.textTertiary)
                    .multilineTextAlignment(.trailing)
                    .lineLimit(1)
            }
        }
        .frame(minHeight: 38)
    }
}

/// 「学到了什么」的一行：图标 + 标题 + 已学到的值（或学习中状态 + 占位文案）。
private struct BojiHabitLearningRow: Identifiable {
    let id: String
    let icon: String
    let title: String
    /// 是否已有实测结论（来自 BojiSenseFiveDayProfile 的统一口径）。
    let learned: Bool
    let value: String
    let placeholder: String
}

// MARK: - 2. Club AI：5 天训练画像卡片（复用统一的学习卡）

struct BojiFiveDayHabitsCard: View {
    let profile: BojiSenseFiveDayProfile
    var onOpenSensorSettings: (() -> Void)? = nil

    var body: some View {
        BojiGlassCard(padding: 12) {
            BojiHabitLearningCard(
                profile: profile,
                compact: true,
                onOpenSensorSettings: onOpenSensorSettings
            )
        }
    }
}

// MARK: - 3. WorkoutView：10 秒自动记组确认横幅 + AirPods 有氧跑姿追踪卡

struct BojiSenseSetConfirmationBanner: View {
    @ObservedObject var airpods: BojiAirPodsMotionService

    var body: some View {
        if let pending = airpods.pendingConfirmation {
            TimelineView(.periodic(from: .now, by: 0.2)) { context in
                let total = max(1.0, pending.expiresAt.timeIntervalSince(pending.openedAt))
                let remExact = max(0.0, pending.expiresAt.timeIntervalSince(context.date))
                let remaining = Int(ceil(remExact))
                let progress = max(0.0, min(1.0, remExact / total))
                BojiGlassCard(radius: 22, padding: 14) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Text(pending.sourceBadge)
                                .font(.system(size: 11, weight: .bold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .foregroundStyle(BojiColor.invertedInk)
                                .background(ClubBrand.accent, in: Capsule())
                            Text(pending.title)
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(BojiColor.textPrimary)
                                .lineLimit(1)
                            Spacer()
                            Text(remaining > 0 ? "\(remaining)s" : "已超时")
                                .font(.system(size: 13, weight: .bold).monospacedDigit())
                                .foregroundStyle(remaining > 0 ? ClubBrand.accent : BojiColor.textTertiary)
                        }

                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(BojiColor.inputSurface)
                                Capsule()
                                    .fill(remaining > 0 ? BojiColor.emerald : BojiColor.textTertiary.opacity(0.4))
                                    .frame(width: max(0, geo.size.width * progress))
                            }
                        }
                        .frame(height: 4)

                        Text(pending.subtitle)
                            .font(.system(size: 13))
                            .foregroundStyle(BojiColor.textSecondary)

                        if let hint = airpods.lastGestureStatus {
                            let isWarning = airpods.pendingConfirmationExpired || !airpods.canDetectHeadGestures
                            Label(hint, systemImage: isWarning ? "exclamationmark.circle" : "airpodspro")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(isWarning ? BojiColor.textSecondary : BojiColor.emerald)
                        }

                        HStack(spacing: 8) {
                            Button {
                                airpods.confirmPendingNow()
                            } label: {
                                Text("立即确认完成")
                                    .font(.system(size: 13, weight: .bold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 9)
                                    .foregroundStyle(BojiColor.invertedInk)
                                    .background(BojiColor.inkPrimary, in: Capsule())
                            }
                            .buttonStyle(.bojiTap)

                            Button {
                                airpods.rejectPendingNow()
                            } label: {
                                Text("修改数值")
                                    .font(.system(size: 13, weight: .semibold))
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 9)
                                    .foregroundStyle(BojiColor.textPrimary)
                                    .background(BojiColor.cardSurface, in: Capsule())
                            }
                            .buttonStyle(.bojiTap)
                        }
                    }
                }
            }
        }
    }
}

struct BojiAirPodsRunPostureLiveCard: View {
    let exercise: Exercise
    let date: Date
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var airpods: BojiAirPodsMotionService
    @State private var savedBadgeText: String?

    private var isMonitoringThisExercise: Bool {
        airpods.activeRunExerciseID == exercise.id
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "airpodspro")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(isMonitoringThisExercise ? ClubBrand.accent : BojiColor.textSecondary)
                Text("耳机低头与步频")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                Spacer()
                if isMonitoringThisExercise {
                    Text(airpods.liveStabilityScore >= 70 ? "姿态稳定  \(airpods.liveCadenceSPM) 步/分" : "留意抬头  \(airpods.liveCadenceSPM) 步/分")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(BojiColor.emerald)
                }
            }

            if isMonitoringThisExercise {
                if let cue = airpods.lastCueText {
                    Text("最近提醒：\(cue)")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                } else {
                    Text("正在留意低头和步频。")
                        .font(.caption2)
                        .foregroundStyle(BojiColor.textSecondary)
                }
                Button {
                    if let report = airpods.stopAndFinalizeRunReport() {
                        _ = store.saveAirPodsPostureReport(report, on: date)
                        savedBadgeText = "已归档跑姿报告（稳态 \(report.stabilityScore) 分）"
                    }
                } label: {
                    Text("结束这次耳机提醒")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .foregroundStyle(BojiColor.invertedInk)
                        .background(BojiColor.inkPrimary, in: Capsule())
                }
                .buttonStyle(.bojiTap)
            } else {
                Button {
                    savedBadgeText = nil
                    airpods.startRunningMonitor(exerciseID: exercise.id, exerciseName: exercise.displayName)
                } label: {
                    Label("开启低头与步频提醒", systemImage: "airpodspro")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .foregroundStyle(BojiColor.textPrimary)
                        .background(BojiColor.inputSurface, in: Capsule())
                }
                .buttonStyle(.bojiTap)
            }

            if let savedBadgeText {
                Text(savedBadgeText)
                    .font(.caption2)
                    .foregroundStyle(BojiColor.emerald)
            }
        }
        .padding(10)
        .background(BojiColor.inputSurface.opacity(0.65), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

// MARK: - 4. BojiRecordsDashboard：已归档的 AirPods 跑姿点阵分析卡

struct BojiRunPostureReportCard: View {
    let report: AirPodsRunPostureReport

    var body: some View {
        BojiGlassCard(radius: 20, padding: 14) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "airpodspro")
                        .foregroundStyle(ClubBrand.accent)
                    Text("\(report.exerciseName) AirPods 跑姿报告")
                        .font(.subheadline.weight(.bold))
                }
                Spacer()
                Text("稳态 \(report.stabilityScore) 分")
                    .font(.caption.weight(.black).monospacedDigit())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .foregroundStyle(BojiColor.invertedInk)
                    .background(report.stabilityScore >= 80 ? BojiColor.emerald : .orange, in: Capsule())
            }

            HStack(spacing: 10) {
                statPill(label: "低头占比", value: "\(Int((report.headDownRatio * 100).rounded()))%")
                statPill(label: "均值步频", value: report.averageCadenceSPM > 0 ? "\(report.averageCadenceSPM)" : "--")
                statPill(label: "晃动峰值", value: String(format: "%.1f°", report.swayPeakDeg))
                statPill(label: "疲劳拐点", value: report.fatigueOnsetMinute.map { "第 \($0) 分钟" } ?? "全程稳定")
            }

            if !report.pitchSamples.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("头部俯仰偏移点阵走势（相对平视基准）")
                        .font(.caption2)
                        .foregroundStyle(BojiColor.textTertiary)
                    HStack(alignment: .center, spacing: 4) {
                        ForEach(Array(report.pitchSamples.enumerated()), id: \.offset) { _, delta in
                            let clamped = max(-25.0, min(15.0, delta))
                            let height = max(6.0, 26.0 - (clamped + 25.0) * 0.5)
                            RoundedRectangle(cornerRadius: 2)
                                .fill(delta <= -15 ? Color.orange : ClubBrand.accent)
                                .frame(maxWidth: .infinity)
                                .frame(height: height)
                        }
                    }
                    .frame(height: 28)
                }
            }
        }
    }

    private func statPill(label: String, value: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.caption.weight(.bold).monospacedDigit())
                .foregroundStyle(BojiColor.textPrimary)
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(BojiColor.textTertiary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

#if DEBUG
struct BojiDeveloperDebugView: View {
    @EnvironmentObject private var flywheel: BojiIMUFlywheelStore
    @State private var notice: String?

    var body: some View {
        ScrollView {
            BojiGlassCard {
                Text("动作样本").font(.headline)
                Text("这里只给调试版本使用。正式安装的用户不会看到这一页。")
                    .font(.caption)
                    .foregroundStyle(BojiColor.textSecondary)
                Toggle("在这台手机上保留动作样本", isOn: $flywheel.collectionEnabled)
                Button("导出训练集") {
                    if let url = flywheel.exportCreateMLDataset() {
                        notice = "已导出 \(url.lastPathComponent)"
                    } else {
                        notice = "还没有可以导出的样本"
                    }
                }
                .buttonStyle(BojiButtonStyle(kind: .secondary))
                if let notice { Text(notice).font(.caption) }
            }
            .padding(16)
        }
        .background(Color.appBackground.ignoresSafeArea())
        .navigationTitle("开发者调试")
        .navigationBarTitleDisplayMode(.inline)
    }
}
#endif

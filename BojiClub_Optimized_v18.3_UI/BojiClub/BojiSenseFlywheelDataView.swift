import SwiftUI

/// 动作数据：本机采集开关 + 导出（用户主动触发，不上传）。
struct BojiSenseFlywheelDataView: View {
    @EnvironmentObject private var flywheel: BojiIMUFlywheelStore
    @State private var shareURL: URL?
    @State private var confirmClear = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                collectionCard
                storageCard
                if !flywheel.records.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        ClubAISectionHeader(title: "最近记录")
                        BojiGlassCard {
                            VStack(spacing: 0) {
                                ForEach(recentRecords.indices, id: \.self) { index in
                                    recordRow(recentRecords[index])
                                    if index < recentRecords.count - 1 {
                                        ClubAIRowDivider()
                                    }
                                }
                            }
                        }
                    }
                }
                exportCard
            }
            .padding(16)
        }
        .background(Color.appBackground.ignoresSafeArea())
        .navigationTitle("动作数据")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("清除本机全部动作样本？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清除全部", role: .destructive) {
                flywheel.clearAll()
                shareURL = nil
                BojiToastCenter.shared.show("已清空")
            }
            Button("取消", role: .cancel) {}
        }
    }

    // MARK: 卡片

    private var collectionCard: some View {
        BojiGlassCard {
            ClubAIToggleRow(symbol: "externaldrive", title: "保留动作样本在这台手机上", isOn: $flywheel.collectionEnabled)
            ClubAICaption(text: "只保存在这台手机上，不会上传。开启后，确认过的组会留下一段传感器样本，方便以后校准识别。")
        }
    }

    private var storageCard: some View {
        BojiGlassCard {
            ClubAINavRow(symbol: "internaldrive", title: "已保存", showsChevron: false) {
                Text(flywheel.formattedSizeLabel)
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(BojiColor.textSecondary)
            }
            ClubAIRowDivider()
            ClubAINavRow(symbol: "chart.bar.fill", title: "容量", showsChevron: false) {
                Text("\(flywheel.records.count) / 120")
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(BojiColor.textSecondary)
            }
        }
    }

    private var exportCard: some View {
        BojiGlassCard {
            Button {
                BojiHaptics.tick()
                if let url = flywheel.exportJSONPackage() {
                    shareURL = url
                    BojiToastCenter.shared.show("已生成导出包")
                } else {
                    BojiToastCenter.shared.show("当前没有可导出的样本", kind: .info)
                }
            } label: {
                ClubAINavRow(symbol: "square.and.arrow.up", title: "导出给开发者", showsChevron: false) { EmptyView() }
            }
            .buttonStyle(.bojiTap)

            if let shareURL {
                ClubAIRowDivider()
                ShareLink(item: shareURL) {
                    ClubAINavRow(symbol: "square.and.arrow.up.on.square", title: "分享导出文件", showsChevron: false) { EmptyView() }
                }
                .buttonStyle(.bojiTap)
            }

            ClubAIRowDivider()
            Button(role: .destructive) {
                confirmClear = true
            } label: {
                HStack(spacing: 12) {
                    ClubAIIconTile(symbol: "trash")
                    Text("清除全部")
                        .font(.subheadline.weight(.semibold))
                    Spacer(minLength: 8)
                }
                .frame(minHeight: 44)
            }
            .buttonStyle(.bojiTap)

            ClubAICaption(text: "导出内容是数值运动样本，不含账号或位置信息。请只在你主动分享时发送。")
        }
    }

    // MARK: 数据

    private var recentRecords: [BojiIMUFlywheelRecord] {
        Array(flywheel.records.prefix(20))
    }

    private func recordRow(_ record: BojiIMUFlywheelRecord) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ClubAIIconTile(symbol: "waveform.path")
            VStack(alignment: .leading, spacing: 4) {
                Text(record.exerciseName)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(BojiColor.textPrimary)
                Text(recordDetail(record))
                    .font(.caption2)
                    .foregroundStyle(BojiColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    private func recordDetail(_ record: BojiIMUFlywheelRecord) -> String {
        let detected = record.detectedReps.map { "识别 \($0)" } ?? "识别 —"
        let confirmed = record.confirmedReps.map { "确认 \($0)" } ?? "确认 \(record.reps)"
        let time = record.recordedAt.formatted(date: .abbreviated, time: .shortened)
        return "\(time)  \(detected)  \(confirmed)  \(record.family.shortBadge)"
    }
}

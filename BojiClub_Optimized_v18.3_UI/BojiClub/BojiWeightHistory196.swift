import SwiftUI

// MARK: - BUILD196 #1：体重记录（每一条从哪来、什么时候，能删）

struct BojiWeightHistoryPage196: View {
    @EnvironmentObject private var store: AppStore
    @State private var pendingDelete: BodyWeightPoint?

    private var points: [BodyWeightPoint] {
        Array(BodyWeightHistory.points(days: store.state.days, through: Date(), limit: 400).reversed())
    }

    private func entry(for point: BodyWeightPoint) -> BodyWeightEntry? {
        guard let key = point.dayKey else { return nil }
        return store.state.days[key]?.weightMeasurements.first {
            ($0.id ?? BodyMeasurementIdentity.legacy($0, date: key)).uuidString == point.measurementID
        }
    }

    var body: some View {
        List {
            if points.isEmpty {
                Section {
                    VStack(spacing: 8) {
                        Image(systemName: "scalemass")
                            .font(.system(size: 34, weight: .regular))
                            .foregroundStyle(BojiColor.textTertiary)
                        Text("还没有体重记录")
                            .font(.headline)
                        Text("在身体页点「记体重」，或打开 Apple 健康同步。")
                            .font(.footnote)
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 28)
                }
            } else {
                Section {
                    ForEach(points) { point in
                        row(point)
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) { pendingDelete = point } label: { Label("删除", systemImage: "trash") }
                            }
                    }
                } footer: {
                    Text("只显示计入体重的记录。来自 Apple 健康、和近期实测差距过大的样本不会出现在这里。")
                }
            }
        }
        .clubSettingsListChrome()
        .listRowSeparator(.hidden)
        .navigationTitle("体重记录")
        .navigationBarTitleDisplayMode(.large)
        .confirmationDialog("删除这条体重？", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }), titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                if let point = pendingDelete, let key = point.dayKey, let date = ClubDates.date(fromKey: key),
                   let row = entry(for: point) {
                    let id = row.id ?? BodyMeasurementIdentity.legacy(row, date: key)
                    if store.saveBodyMeasurements(kilograms: nil, bodyFatPercentage: nil, waistCircumferenceCM: nil, on: date, measurementID: id) {
                        BojiHaptics.success()
                    }
                }
                pendingDelete = nil
            }
            Button("取消", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("报告里已经用过的数据不受影响。")
        }
    }

    private func row(_ point: BodyWeightPoint) -> some View {
        let source = entry(for: point)?.source == "healthkit" ? "Apple 健康" : "手动记录"
        return HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Text(ClubDates.label(point.date, format: "M月d日 EEE"))
                    .font(.body)
                    .foregroundStyle(BojiColor.textPrimary)
                Text(ClubDates.label(point.date, format: "HH:mm") + "  " + source)
                    .font(.footnote)
                    .foregroundStyle(BojiColor.textSecondary)
            }
            Spacer()
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(String(format: "%.1f", point.kilograms))
                    .font(.system(.title3, design: .rounded).weight(.semibold).monospacedDigit())
                Text("kg")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(BojiColor.textSecondary)
            }
        }
        .frame(minHeight: 52)
        .clubSettingsRowDivider()
    }
}

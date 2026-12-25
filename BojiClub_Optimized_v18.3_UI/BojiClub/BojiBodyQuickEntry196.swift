import SwiftUI

// MARK: - BUILD196：体脂率 / 腰围各自独立的半屏快速录入
//
// 问题 E：原来「体脂率」「腰围」共用一个 Bool 状态，点哪个都是进同一个全屏详情页，
// 还要再点一次「登记 / 修改」才能看到输入框，录入一次要 5 次点击。
// 现在：三个指标各自独立入口，点哪个就直接弹出对应的半屏录入 sheet，自动聚焦数字输入框，
// 保存成功即关闭。体重继续走原有的 BodyWeightEntrySheet（2 步），这里只新增体脂率 / 腰围。

/// 「体重与体成分」里可独立录入的三个指标。BMI 为推算值，不在这里。
enum BodyMetric: String, Identifiable, CaseIterable {
    case weight
    case bodyFat
    case waist

    var id: String { rawValue }

    var title: String {
        switch self {
        case .weight: return "体重"
        case .bodyFat: return "体脂率"
        case .waist: return "腰围"
        }
    }

    var unit: String {
        switch self {
        case .weight: return "kg"
        case .bodyFat: return "%"
        case .waist: return "cm"
        }
    }

    /// 与 `AppStore.saveBodyMeasurements` 的硬校验范围保持一致（体脂率下限见该函数内注释，BUILD196 收紧为 2）。
    var range: ClosedRange<Double> {
        switch self {
        case .weight: return 20...400
        case .bodyFat: return 2...70
        case .waist: return 30...300
        }
    }

    /// UI 软提示范围：超出不阻止保存，只提示「数值少见，请确认」。
    var softRange: ClosedRange<Double> {
        switch self {
        case .weight: return 35...180
        case .bodyFat: return 3...60
        case .waist: return 40...200
        }
    }

    var emptyHint: String {
        switch self {
        case .weight: return "晨起空腹称重最可比"
        case .bodyFat: return "用同一台体脂秤、同一时间段测量"
        case .waist: return "肚脐位置水平量一圈，自然呼气后读数"
        }
    }

    var defaultSeed: Double {
        switch self {
        case .weight: return 65
        case .bodyFat: return 20
        case .waist: return 80
        }
    }
}

/// 体脂率 / 腰围的半屏快速录入 sheet。体重仍用 `BodyWeightEntrySheet`。
struct BodyMetricQuickEntrySheet: View {
    let metric: BodyMetric
    @State var date: Date
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var health: HealthDataService
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var text: String = ""
    @State private var error: String?

    init(metric: BodyMetric, date: Date) {
        self.metric = metric
        _date = State(initialValue: date)
    }

    private var last: (value: Double, date: Date)? { store.lastBodyMetric(metric, through: date) }
    private var series: [Double] { store.bodyMetricSeries(metric, through: date, limit: 30) }
    private var parsed: Double? { Double(text.replacingOccurrences(of: ",", with: ".")) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if let last {
                    Text("上次 \(last.value.formatted(.number.precision(.fractionLength(1)))) \(metric.unit)  \(ClubDates.label(last.date, format: "M月d日"))")
                        .font(.caption)
                        .foregroundStyle(BojiColor.textSecondary)
                } else {
                    Text(metric.emptyHint)
                        .font(.caption)
                        .foregroundStyle(BojiColor.textTertiary)
                }

                HStack(spacing: 18) {
                    stepButton("minus") { adjust(-0.1) }
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        TextField("0.0", text: $text)
                            .keyboardType(.decimalPad)
                            .focused($focused)
                            .multilineTextAlignment(.center)
                            .font(.system(size: 48, weight: .bold, design: .rounded).monospacedDigit())
                            .frame(minWidth: 120)
                        Text(metric.unit)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                    stepButton("plus") { adjust(0.1) }
                }
                .padding(.vertical, 4)

                DatePicker("日期", selection: $date, in: ...Date(), displayedComponents: .date)
                    .padding(.horizontal, 20)

                if series.count >= 2 {
                    BojiSparkline(points: series, tint: metric == .waist ? BojiColor.emerald : BojiColor.actionBlue)
                        .frame(height: 56)
                        .padding(.horizontal, 20)
                }

                if let v = parsed, !metric.softRange.contains(v) {
                    Text("数值比较少见，请确认")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                if let error {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 20)
                }

                Spacer(minLength: 0)

                Button("保存") { save() }
                    .buttonStyle(PrimaryButton())
                    .disabled(parsed == nil)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 16)
            }
            .padding(.top, 12)
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle("记录\(metric.title)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .onAppear {
                let seed = store.metricValue(metric, on: date) ?? last?.value
                text = seed.map { $0.formatted(.number.precision(.fractionLength(1))) } ?? ""
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { focused = true }
            }
        }
        .presentationDetents([.height(420), .large])
        .presentationDragIndicator(.visible)
    }

    private func adjust(_ delta: Double) {
        let base = parsed ?? last?.value ?? metric.defaultSeed
        let next = min(max(base + delta, metric.range.lowerBound), metric.range.upperBound)
        text = next.formatted(.number.precision(.fractionLength(1)))
        BojiHaptics.tick()
    }

    private func save() {
        error = nil
        guard let v = parsed else { return }
        let ok = store.saveBodyMeasurements(
            kilograms: metric == .weight ? v : nil,
            bodyFatPercentage: metric == .bodyFat ? v : nil,
            waistCircumferenceCM: metric == .waist ? v : nil,
            on: date
        )
        if ok {
            // BUILD197：已开启「写入 Apple 健康」时，体重 / 体脂率 / 腰围都写入；是否成功由 health.message 提示，这里不暗示已同步。
            let saved: BodyWeightEntry?
            switch metric {
            case .weight: saved = store.log(for: date).bodyWeight
            case .bodyFat: saved = store.log(for: date).bodyFatEntry
            case .waist: saved = store.log(for: date).waistEntry
            }
            if let saved { Task { await health.writeBodyMeasurements(saved) } }
            BojiHaptics.success()
            dismiss()
        } else {
            error = store.message ?? "数值无效，请检查后重试。"
        }
    }

    private func stepButton(_ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.title3.weight(.bold))
                .frame(width: 44, height: 44)
                .background(BojiColor.subtleSurface, in: Circle())
        }
        .buttonStyle(.bojiTap)
    }
}

// MARK: - AppStore 读取辅助（体脂率 / 腰围快速录入用）

extension AppStore {
    /// 指定日期当天某个指标的值（体重取带 kg 的测量，体脂/腰围各取当天最后一条）。
    func metricValue(_ metric: BodyMetric, on date: Date) -> Double? {
        let day = log(for: date)
        switch metric {
        case .weight: return day.weighIn?.measuredKilograms
        case .bodyFat: return day.bodyFatEntry?.bodyFatPercentage
        case .waist: return day.waistEntry?.waistCircumferenceCM
        }
    }

    /// 截止某日期的近 `limit` 条某指标数值，按日期升序，供迷你趋势图使用。
    func bodyMetricSeries(_ metric: BodyMetric, through date: Date, limit: Int = 30) -> [Double] {
        let end = ClubDates.key(date)
        let values = state.days.keys
            .filter { $0 <= end }
            .sorted()
            .compactMap { key -> Double? in
                guard let day = state.days[key] else { return nil }
                switch metric {
                case .weight: return day.weighIn?.measuredKilograms
                case .bodyFat: return day.bodyFatEntry?.bodyFatPercentage
                case .waist: return day.waistEntry?.waistCircumferenceCM
                }
            }
        return Array(values.suffix(max(0, limit)))
    }

    /// 截止某日期，某指标最近一次有效记录的值与日期。
    func lastBodyMetric(_ metric: BodyMetric, through date: Date) -> (value: Double, date: Date)? {
        let end = ClubDates.key(date)
        for key in state.days.keys.filter({ $0 <= end }).sorted(by: >) {
            guard let day = state.days[key], let d = ClubDates.date(fromKey: key) else { continue }
            let value: Double?
            switch metric {
            case .weight: value = day.weighIn?.measuredKilograms
            case .bodyFat: value = day.bodyFatEntry?.bodyFatPercentage
            case .waist: value = day.waistEntry?.waistCircumferenceCM
            }
            if let value { return (value, d) }
        }
        return nil
    }
}

import SwiftUI
import Charts

// MARK: - BUILD183 #6 #7 #8：身体页的指标小卡 + 通用指标详情页
//
// 原来「更多指标」是一张大卡，里面 7 个小格只能翻面看说明；「能量消耗与心率恢复」整张卡不能点。
// 现在每个指标都是一张独立的半宽小卡（有数据才出现），能单独拖动、隐藏，点开进同一个详情页：
// 顶部大数字 + 周 / 月 / 半年切换 + 可以拖动查看的图表 + 平均 / 最高 / 最低 +「这是什么」+ 数据来源。

enum B183BodyMetric: String, CaseIterable, Identifiable {
    case energy, rhr, hrv, exercise, standTime, walkingHeartRate, daylight, respiratory, oxygen, hrRecovery, wristTemperature
    /// 睡眠、心肺适能有自己的方卡（B180BodyTile），点开也进这个通用详情页，长相一致。
    case sleep, cardio

    var id: String { rawValue }

    /// 用 B183MetricTile 画的半宽小卡（能量是整宽卡；睡眠 / 心肺适能用原来的方卡）。
    static var tileMetrics: [B183BodyMetric] { allCases.filter { ![.energy, .sleep, .cardio].contains($0) } }

    /// 只认 B183MetricTile 画的那几张小卡。
    static func tile(cardID: String) -> B183BodyMetric? {
        guard let metric = B183BodyMetric(cardID: cardID), tileMetrics.contains(metric) else { return nil }
        return metric
    }

    var extra: B180ExtraMetric? {
        switch self {
        case .standTime: return .standTime
        case .walkingHeartRate: return .walkingHeartRate
        case .daylight: return .daylight
        case .respiratory: return .respiratory
        case .oxygen: return .oxygen
        case .hrRecovery: return .hrRecovery
        case .wristTemperature: return .wristTemperature
        case .energy, .rhr, .hrv, .exercise, .sleep, .cardio: return nil
        }
    }

    /// 记录页布局里的卡片 ID。能量沿用老的 body_vitals（老用户排过的位置不变）。
    var cardID: String {
        switch self {
        case .energy: return "body_vitals"
        case .rhr: return "body_rhr"
        case .hrv: return "body_hrv"
        case .exercise: return "body_exercise"
        case .sleep: return "body_sleep"
        case .cardio: return "body_cardio"
        default: return "body_x_" + rawValue
        }
    }

    init?(cardID: String) {
        guard let match = Self.allCases.first(where: { $0.cardID == cardID }) else { return nil }
        self = match
    }

    var title: String {
        switch self {
        case .energy: return "能量账本"
        case .rhr: return "静息心率"
        case .hrv: return "心率变异性"
        case .exercise: return "运动时长"
        case .sleep: return "睡眠"
        case .cardio: return "心肺适能"
        default: return extra?.title ?? ""
        }
    }

    var symbol: String {
        switch self {
        case .energy: return "flame.fill"
        case .rhr: return "heart.fill"
        case .hrv: return "waveform.path.ecg"
        case .exercise: return "figure.run"
        case .sleep: return "bed.double.fill"
        case .cardio: return "heart.circle"
        default: return extra?.symbol ?? "circle"
        }
    }

    var unit: String {
        switch self {
        case .energy: return "kcal"
        case .rhr: return "次/分"
        case .hrv: return "ms"
        case .exercise: return "分钟"
        case .sleep: return "小时"
        case .cardio: return "ml/kg/min"
        default: return extra?.unit ?? ""
        }
    }

    var tint: Color {
        switch self {
        case .energy: return Color.orange
        case .rhr: return Color(red: 0.95, green: 0.30, blue: 0.36)
        case .hrv: return BojiColor.aiVioletDeep
        case .exercise: return BojiColor.emerald
        case .sleep: return DataPalette134.blue
        case .cardio: return Color(red: 0.95, green: 0.30, blue: 0.36)
        default: return extra?.tint ?? BojiColor.textSecondary
        }
    }

    var explanation: String {
        switch self {
        case .energy: return "实际吃了多少、身体用了多少。总消耗 = 静息 + 活动，吃得比它少是缺口，多是盈余。"
        case .rhr: return "安静时的心率。比平时高 5 次以上，今天练轻点。"
        case .hrv: return "心跳间隔的波动，越高恢复越好。只和自己比。"
        case .exercise: return "心率到快走以上的分钟数，建议每天 30 分钟"
        case .sleep: return "真正睡着的时长。成年人建议 7–9 小时。"
        case .cardio: return "最大摄氧量，越高心肺越好。手表户外走跑时估算。"
        default: return extra?.explanation ?? ""
        }
    }

    /// 累计型（按天求和，用柱状图）。
    var cumulative: Bool { [.energy, .exercise, .standTime, .daylight, .sleep].contains(self) }
    /// 和个人基线比较（画出平时范围的色带）。
    var showsBaseline: Bool { [.rhr, .hrv, .walkingHeartRate, .respiratory, .hrRecovery].contains(self) }
    /// 每日目标线。
    var dailyGoal: Double? {
        switch self {
        case .exercise: return 30
        case .sleep: return 7
        default: return nil
        }
    }

    /// 时间范围：睡眠按晚逐个读，半年太慢，最长 3 个月。
    var ranges: [(days: Int, title: String)] {
        self == .sleep ? [(7, "周"), (30, "月"), (90, "三个月")] : [(7, "周"), (30, "月"), (180, "半年")]
    }

    func format(_ value: Double) -> String {
        switch self {
        case .energy, .rhr, .hrv, .exercise: return String(format: "%.0f", value)
        case .sleep, .cardio: return String(format: "%.1f", value)
        default: return extra?.format(value) ?? String(format: "%.0f", value)
        }
    }
}

// MARK: 小卡

/// 半宽指标小卡：图标 + 标题 + 箭头 → 30pt New York 大数字 + 单位 → 7 天迷你柱 + 一个状态词。
struct B183MetricTile: View {
    let metric: B183BodyMetric
    let date: Date
    let onOpen: () -> Void
    @EnvironmentObject private var health: HealthDataService
    @ObservedObject private var store = B180BodyInsightsStore.shared

    struct Reading {
        let value: String
        let points: [Double]
        let caption: String
    }

    /// 这张小卡现在显示什么；没有数据返回 nil（小卡整张不出现）。
    @MainActor
    static func reading(_ metric: B183BodyMetric, date: Date, insights: B180BodyInsights?, health: HealthDataService) -> Reading? {
        let cal = ClubDates.calendar
        switch metric {
        case .energy, .sleep, .cardio:
            return nil
        case .rhr, .hrv:
            guard let insights else { return nil }
            let series = metric == .rhr ? insights.rhrDaily : insights.hrvDaily
            let upto = series.filter { $0.date <= cal.startOfDay(for: date) }
            guard let last = upto.last else { return nil }
            let base = upto.dropLast().suffix(30).map(\.value)
            var caption = cal.isDate(last.date, inSameDayAs: date) ? "今天" : ClubDates.label(last.date)
            if base.count >= 7 {
                let mean = base.reduce(0, +) / Double(base.count)
                let diff = last.value - mean
                if abs(diff) < (metric == .rhr ? 2 : 4) {
                    caption = "和平时一样"
                } else if metric == .rhr {
                    caption = diff > 0 ? "比平时高 \(Int(diff.rounded()))" : "比平时低 \(Int((-diff).rounded()))"
                } else {
                    caption = diff > 0 ? "比平时高 \(Int(diff.rounded()))" : "比平时低 \(Int((-diff).rounded()))"
                }
            }
            return Reading(value: metric.format(last.value), points: upto.suffix(7).map(\.value), caption: caption)
        case .exercise:
            var points: [Double] = []
            for back in (0..<7).reversed() {
                guard let day = cal.date(byAdding: .day, value: -back, to: cal.startOfDay(for: date)) else { continue }
                points.append(health.summary(for: day)?.exerciseMinutes?.value ?? 0)
            }
            guard let today = health.summary(for: date)?.exerciseMinutes?.value, today > 0 || points.contains(where: { $0 > 0 }) else { return nil }
            let caption = today >= 30 ? "已达标" : "目标 30 分钟"
            return Reading(value: metric.format(today), points: points, caption: caption)
        default:
            guard let insights, let extra = metric.extra,
                  let tile = B180MoreMetricsCard.tiles(insights).first(where: { $0.metric == extra }) else { return nil }
            return Reading(value: tile.value, points: tile.points, caption: tile.caption)
        }
    }

    // v18：半宽方卡 → 健康 App「摘要」式整行：彩色图标 + 名称 / 状态，大数字 + 单位，右边一条 7 天小趋势。
    var body: some View {
        let reading = Self.reading(metric, date: date, insights: store.insights(for: date), health: health)
        BojiHealthSummaryRow198(
            title: metric.title,
            symbol: metric.symbol,
            tint: metric.tint,
            caption: reading?.caption ?? "",
            action: {
                BojiHaptics.tick()
                onOpen()
            }
        ) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(reading?.value ?? "—")
                    .font(BojiType.metric(28))
                    .foregroundStyle(BojiColor.textPrimary)
                Text(metric.unit)
                    .font(BojiType.unit)
                    .foregroundStyle(BojiColor.textSecondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        } trailing: {
            if metric.cumulative {
                B183MiniBars(values: reading?.points ?? [], tint: metric.tint)
                    .frame(width: 76, height: 30)
            } else {
                BojiSparkline198(values: reading?.points ?? [], tint: metric.tint)
                    .frame(width: 76, height: 30)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(metric.title) \(reading?.value ?? "无数据") \(metric.unit)，\(reading?.caption ?? "")")
        .accessibilityHint("轻点查看详情")
    }
}

// MARK: v18 健康摘要行

/// 健康 App「摘要」页同款的一行：
/// 第一行：彩色图标 + 彩色名称 …… 状态 / 时间 + 箭头；第二行：大数字（左）…… 小图（右）。
struct BojiHealthSummaryRow198<Value: View, Trailing: View>: View {
    let title: String
    let symbol: String
    let tint: Color
    var caption: String = ""
    let action: () -> Void
    @ViewBuilder var value: () -> Value
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: symbol)
                        .font(.system(size: 15, weight: .semibold))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(tint)
                        .frame(width: 20)
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(tint)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    if !caption.isEmpty {
                        Text(caption)
                            .font(.system(size: 13))
                            .foregroundStyle(BojiColor.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(BojiColor.textTertiary)
                }
                HStack(alignment: .bottom, spacing: 12) {
                    value()
                    Spacer(minLength: 8)
                    trailing()
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .bojiDS3Card()
            .contentShape(RoundedRectangle(cornerRadius: BojiDS3.Radius.card, style: .continuous))
        }
        .buttonStyle(.bojiTap)
    }
}

/// 7 天小折线：最后一个点（今天）实心圆点，其余是一条细线；不足 2 个点时不画。
struct BojiSparkline198: View {
    let values: [Double]
    let tint: Color

    var body: some View {
        GeometryReader { geo in
            let shown = Array(values.suffix(7))
            if shown.count >= 2 {
                let low = shown.min() ?? 0
                let high = max(shown.max() ?? 1, low + 0.0001)
                let w = geo.size.width, h = geo.size.height
                let step = w / CGFloat(max(1, shown.count - 1))
                let point: (Int) -> CGPoint = { i in
                    CGPoint(x: CGFloat(i) * step,
                            y: 3 + (h - 6) * (1 - CGFloat((shown[i] - low) / (high - low))))
                }
                ZStack {
                    Path { p in
                        p.move(to: point(0))
                        for i in 1..<shown.count { p.addLine(to: point(i)) }
                    }
                    .stroke(tint.opacity(0.55), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                    Circle()
                        .fill(tint)
                        .frame(width: 6, height: 6)
                        .position(point(shown.count - 1))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// 7 天迷你柱：最后一根（今天）实色，其余半透明（配角微图保持静稳，数据变化时轻盈过渡）。
struct B183MiniBars: View {
    let values: [Double]
    let tint: Color

    var body: some View {
        GeometryReader { geo in
            let shown = Array(values.suffix(7))
            let low = min(0, shown.min() ?? 0)
            let high = max(shown.max() ?? 1, low + 0.0001)
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(Array(shown.enumerated()), id: \.offset) { index, value in
                    Capsule()
                        .fill(tint.opacity(index == shown.count - 1 ? 1 : 0.35))
                        .frame(height: max(2, geo.size.height * CGFloat((value - low) / (high - low))))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .bottomLeading)
        }
        .accessibilityHidden(true)
    }
}

// MARK: 通用详情页

struct B183MetricDetailRoute: Identifiable, Hashable {
    let metric: B183BodyMetric
    var id: String { metric.rawValue }
}

/// 详情页底部的一条附加入口（例如睡眠的「分期与时间线」原来那一页）。
struct B183MetricDetailLink {
    let title: String
    let action: () -> Void
}

struct B183MetricDetailPage: View {
    let metric: B183BodyMetric
    let date: Date
    var extraLink: B183MetricDetailLink? = nil
    @EnvironmentObject private var health: HealthDataService
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var range = 30
    @State private var points: [B180DayValue] = []
    @State private var basal: [B180DayValue] = []
    @State private var loading = true
    @State private var selectedDate: Date?


    private struct EnergyDay: Identifiable {
        let date: Date
        let basal: Double
        let active: Double
        let intake: Double
        var id: Date { date }
        var burned: Double { basal + active }
    }

    private var energyDays: [EnergyDay] {
        let cal = ClubDates.calendar
        let end = cal.startOfDay(for: min(date, Date()))
        let activeMap = Dictionary(points.map { (cal.startOfDay(for: $0.date), $0.value) }, uniquingKeysWith: { a, _ in a })
        let basalMap = Dictionary(basal.map { (cal.startOfDay(for: $0.date), $0.value) }, uniquingKeysWith: { a, _ in a })
        return (0..<range).reversed().compactMap { back in
            guard let day = cal.date(byAdding: .day, value: -back, to: end) else { return nil }
            let b = basalMap[day] ?? 0, a = activeMap[day] ?? 0
            let intake = store.log(for: day).calories
            guard b + a > 0 || intake > 0 else { return nil }
            return EnergyDay(date: day, basal: b, active: a, intake: intake)
        }
    }

    var body: some View {
        ClubNavigationStack132 {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    Picker("时间范围", selection: $range) {
                        ForEach(metric.ranges, id: \.days) { item in Text(item.title).tag(item.days) }
                    }
                    .pickerStyle(.segmented)
                    chartCard
                    if metric == .energy { BojiEnergyLedgerInsights189(date: date) }
                    statsRow
                    explainCard
                    if let extraLink {
                        Button {
                            BojiHaptics.tick()
                            dismiss()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { extraLink.action() }
                        } label: {
                            HStack {
                                Text(extraLink.title)
                                Spacer()
                                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold))
                            }
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                            .padding(16)
                            .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                        }
                        .buttonStyle(.bojiTap)
                    }
                    Text("数据来自 Apple 健康" + (metric == .energy ? "；摄入来自你在薄肌记的饮食" : ""))
                        .font(.system(size: 13))
                        .foregroundStyle(BojiColor.textTertiary)
                }
                .padding(20)
            }
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle(metric.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { SheetOnlyDismissButton() } }
            .task(id: range) { await load() }
            .bojiOnChange(of: range) { _, _ in BojiHaptics.selection(); selectedDate = nil }
        }
    }

    private func load() async {
        loading = true
        async let main = health.b183DailySeries(metric, days: range, endingOn: date)
        if metric == .energy {
            async let b = health.b183BasalSeries(days: range, endingOn: date)
            let (m, bv) = await (main, b)
            points = m
            basal = bv
        } else {
            points = await main
        }
        loading = false
    }

    // MARK: 顶部大数字

    private var energyTargetLedger: BojiEnergyLedger {
        let target = store.reportNutritionTarget(on: date) ?? NutritionTarget.estimate(store.state.profile)
        return BojiEnergyLedgerEngine.ledger(store: store, health: health, target: target, date: date)
    }

    private var header: some View {
        let cal = ClubDates.calendar
        let shownDate: Date?
        let value: String
        let energyLedger: BojiEnergyLedger? = metric == .energy ? energyTargetLedger : nil
        if metric == .energy {
            let days = energyDays
            let day = selectedDate.flatMap { s in days.first { cal.isDate($0.date, inSameDayAs: s) } } ?? days.last
            shownDate = day?.date
            value = day.map { metric.format($0.burned) } ?? (energyLedger.map { metric.format($0.fullDayBurn) } ?? "—")
        } else {
            let point = selectedDate.flatMap { s in points.first { cal.isDate($0.date, inSameDayAs: s) } } ?? points.last
            shownDate = point?.date
            value = point.map { metric.format($0.value) } ?? "—"
        }
        return VStack(alignment: .leading, spacing: 4) {
            Text(shownDate.map { ClubDates.label($0, format: "M月d日 EEEE") } ?? (loading ? "读取中…" : "这段时间没有数据"))
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundStyle(BojiColor.textTertiary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value)
                    .font(.system(size: 48, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(BojiColor.textPrimary)
                    .contentTransition(.numericText())
                Text(metric == .energy ? "kcal 总消耗" : metric.unit)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(BojiColor.textSecondary)
            }
            if metric == .energy {
                HStack(spacing: 10) {
                    if let l = energyLedger {
                        let dirText = l.direction == .deficit ? "减脂" : (l.direction == .surplus ? "增肌" : "维持")
                        Text("目标预算 \(Int(l.budget.rounded())) kcal  \(dirText)")
                            .font(.system(size: 13, weight: .semibold).monospacedDigit())
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                    if let day = (selectedDate.flatMap { s in energyDays.first { cal.isDate($0.date, inSameDayAs: s) } } ?? energyDays.last), day.intake > 0 {
                        if let l = energyLedger, cal.isDateInToday(day.date) {
                            let rem = Int(l.remaining.rounded())
                            let statusText: String = {
                                if abs(rem) <= 40 { return "已达今日目标" }
                                if rem < -40 { return "超出预算 \(abs(rem)) kcal" }
                                return l.direction == .deficit ? "还可摄入 \(rem) kcal" : "距目标还差 \(rem) kcal"
                            }()
                            let statusColor: Color = {
                                if abs(rem) <= 40 { return BojiColor.emerald }
                                if rem < -40 { return Color.orange }
                                return l.direction == .deficit ? BojiColor.emerald : Color.orange
                            }()
                            Text(statusText)
                                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                                .foregroundStyle(statusColor)
                        } else {
                            let net = day.intake - day.burned
                            let dir = energyLedger?.direction ?? .maintain
                            let alignedGood: Bool = {
                                switch dir {
                                case .deficit: return net <= 0
                                case .surplus: return net >= 0
                                case .maintain: return abs(net) <= 100
                                }
                            }()
                            Text(net <= 0 ? "相对消耗 −\(Int((-net).rounded())) kcal" : "相对消耗 +\(Int(net.rounded())) kcal")
                                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                                .foregroundStyle(alignedGood ? BojiColor.emerald : Color.orange)
                        }
                    }
                }
            }
        }
        .animation(.snappy(duration: 0.2), value: selectedDate)
    }

    // MARK: 图表

    @ViewBuilder
    private var chartCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            if loading {
                ProgressView().frame(maxWidth: .infinity, minHeight: 220)
            } else if metric == .energy ? energyDays.isEmpty : points.isEmpty {
                Text("这段时间 Apple 健康里没有\(metric.title)的数据。")
                    .font(.system(size: 15))
                    .foregroundStyle(BojiColor.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 220)
            } else if metric == .energy {
                energyChart
                HStack(spacing: 14) {
                    legend(BojiColor.textTertiary.opacity(0.5), "静息")
                    legend(Color.orange, "活动")
                    legend(BojiColor.emerald, "摄入")
                }
            } else {
                valueChart
            }
        }
        .padding(16)
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var energyChart: some View {
        let budget = energyTargetLedger.budget
        return Chart {
            ForEach(energyDays) { day in
                BarMark(x: .value("日期", day.date, unit: .day), y: .value("千卡", day.basal))
                    .foregroundStyle(BojiColor.textTertiary.opacity(0.45))
                BarMark(x: .value("日期", day.date, unit: .day), y: .value("千卡", day.active))
                    .foregroundStyle(Color.orange)
            }
            if budget > 0 {
                RuleMark(y: .value("能量目标", budget))
                    .foregroundStyle(BojiColor.textSecondary.opacity(0.65))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .annotation(position: .top, alignment: .trailing) {
                        Text("目标 \(Int(budget.rounded()))")
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .foregroundStyle(BojiColor.textSecondary)
                    }
            }
            ForEach(energyDays.filter { $0.intake > 0 }) { day in
                LineMark(x: .value("日期", day.date, unit: .day), y: .value("摄入", day.intake), series: .value("系列", "摄入"))
                    .foregroundStyle(BojiColor.emerald)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                PointMark(x: .value("日期", day.date, unit: .day), y: .value("摄入", day.intake))
                    .foregroundStyle(BojiColor.emerald)
                    .symbolSize(range <= 7 ? 30 : 10)
            }
            if let selectedDate {
                RuleMark(x: .value("选中", selectedDate, unit: .day))
                    .foregroundStyle(BojiColor.textTertiary.opacity(0.5))
            }
        }
        .bojiChartSelection(value: $selectedDate)
        .frame(height: 220)
    }

    private var valueChart: some View {
        let values = points.map(\.value)
        let mean = values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
        let sd = values.count > 1 ? sqrt(values.map { pow($0 - mean, 2) }.reduce(0, +) / Double(values.count - 1)) : 0
        return Chart {
            if metric.showsBaseline, values.count >= 5, let first = points.first?.date, let last = points.last?.date {
                // 平时范围：均值 ± 1 个标准差。
                RectangleMark(
                    xStart: .value("开始", first, unit: .day),
                    xEnd: .value("结束", last, unit: .day),
                    yStart: .value("下限", mean - sd),
                    yEnd: .value("上限", mean + sd)
                )
                .foregroundStyle(metric.tint.opacity(0.10))
                RuleMark(y: .value("平均", mean))
                    .foregroundStyle(metric.tint.opacity(0.5))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
            }
            if let goal = metric.dailyGoal {
                RuleMark(y: .value("目标", goal))
                    .foregroundStyle(BojiColor.textTertiary)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .annotation(position: .top, alignment: .trailing) {
                        Text("目标 \(Int(goal))").font(.system(size: 11)).foregroundStyle(BojiColor.textTertiary)
                    }
            }
            ForEach(points) { point in
                if metric.cumulative {
                    BarMark(x: .value("日期", point.date, unit: .day), y: .value(metric.title, point.value))
                        .foregroundStyle(metric.tint.gradient)
                        .cornerRadius(3)
                } else {
                    LineMark(x: .value("日期", point.date, unit: .day), y: .value(metric.title, point.value))
                        .foregroundStyle(metric.tint)
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                    PointMark(x: .value("日期", point.date, unit: .day), y: .value(metric.title, point.value))
                        .foregroundStyle(metric.tint)
                        .symbolSize(range <= 7 ? 36 : (range <= 30 ? 14 : 6))
                }
            }
            if let selectedDate {
                RuleMark(x: .value("选中", selectedDate, unit: .day))
                    .foregroundStyle(BojiColor.textTertiary.opacity(0.5))
            }
        }
        .chartYScale(domain: .automatic(includesZero: metric.cumulative))
        .bojiChartSelection(value: $selectedDate)
        .frame(height: 220)
    }

    private func legend(_ color: Color, _ title: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(title).font(.system(size: 13)).foregroundStyle(BojiColor.textSecondary)
        }
    }

    // MARK: 平均 / 最高 / 最低

    @ViewBuilder
    private var statsRow: some View {
        if metric == .energy {
            let days = energyDays
            let burned = days.filter { $0.burned > 0 }.map(\.burned)
            let intake = days.filter { $0.intake > 0 }.map(\.intake)
            let both = days.filter { $0.burned > 0 && $0.intake > 0 }
            let gap = both.isEmpty ? nil : both.map { $0.intake - $0.burned }.reduce(0, +) / Double(both.count)
            HStack(spacing: 10) {
                stat("日均消耗", burned.isEmpty ? "—" : metric.format(burned.reduce(0, +) / Double(burned.count)))
                stat("日均摄入", intake.isEmpty ? "—" : metric.format(intake.reduce(0, +) / Double(intake.count)))
                stat("日均差值", gap.map { ($0 > 0 ? "+" : "") + metric.format($0) } ?? "—")
            }
        } else {
            let values = points.map(\.value)
            HStack(spacing: 10) {
                stat("平均", values.isEmpty ? "—" : metric.format(values.reduce(0, +) / Double(values.count)))
                stat("最高", values.max().map(metric.format) ?? "—")
                stat("最低", values.min().map(metric.format) ?? "—")
            }
        }
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(BojiColor.textTertiary)
            Text(value)
                .font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(BojiColor.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var explainCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("这是什么")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(BojiColor.textSecondary)
            Text(metric.explanation)
                .font(.system(size: 15))
                .foregroundStyle(BojiColor.textPrimary)
                .lineSpacing(6)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

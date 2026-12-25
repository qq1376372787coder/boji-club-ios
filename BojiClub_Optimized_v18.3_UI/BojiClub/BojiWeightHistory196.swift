import SwiftUI
import Charts

// MARK: - BUILD219：Apple 健康级专业体重记录二级页（7 日条 + 周/月/6个月/年交互折线 + 趋势解读 + BMI 圆环 + 液态玻璃底栏）

struct BojiWeightHistoryPage196: View {
    var initialDate: Date = Date()
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var health: HealthDataService
    @State private var selectedDate: Date
    @State private var rangeKind: WeightRange219 = .month
    @State private var scrubbedDate: Date?
    @State private var showLogToday = false
    @State private var showBackfill = false
    @State private var showTargetEditor = false
    @State private var showAllHistory = false
    @State private var pendingDelete: BodyWeightPoint?

    init(initialDate: Date = Date()) {
        self.initialDate = initialDate
        self._selectedDate = State(initialValue: initialDate)
    }

    private enum WeightRange219: String, CaseIterable, Identifiable {
        case week = "周"
        case month = "月"
        case sixMonths = "6个月"
        case year = "年"
        var id: String { rawValue }
        var days: Int {
            switch self {
            case .week: return 7
            case .month: return 30
            case .sixMonths: return 180
            case .year: return 365
            }
        }
    }

    /// 全部有效历史体重（升序，用于画图与算趋势）。
    private var allPointsAscending: [BodyWeightPoint] {
        BodyWeightHistory.points(days: store.state.days, through: Date(), limit: 500)
    }

    private var allPointsDescending: [BodyWeightPoint] {
        Array(allPointsAscending.reversed())
    }

    /// 折线图截止锚点：只要选中日期在最近 `rangeKind.days` 天内，始终展示到今天，避免点击本周周一时把今天刚记的体重截掉。
    private var chartAnchorDay: Date {
        let cal = ClubDates.calendar
        let todayStart = cal.startOfDay(for: Date())
        let selStart = cal.startOfDay(for: selectedDate)
        let daysAgo = cal.dateComponents([.day], from: selStart, to: todayStart).day ?? 0
        return (daysAgo >= 0 && daysAgo < rangeKind.days) ? todayStart : selStart
    }

    private var rangeStart: Date {
        let cal = ClubDates.calendar
        return cal.date(byAdding: .day, value: -(rangeKind.days - 1), to: chartAnchorDay) ?? chartAnchorDay
    }

    private var rangeEnd: Date {
        let cal = ClubDates.calendar
        return cal.date(byAdding: .day, value: 1, to: chartAnchorDay) ?? chartAnchorDay
    }

    private var rangePoints: [BodyWeightPoint] {
        let start = rangeStart
        let end = rangeEnd
        // 按天取最后一条实测，折线更干净
        var byDay: [String: BodyWeightPoint] = [:]
        for p in allPointsAscending where p.date >= start && p.date < end {
            let k = p.dayKey ?? ClubDates.key(p.date)
            byDay[k] = p
        }
        return byDay.values.sorted { $0.date < $1.date }
    }

    private var latestWeightKG: Double? {
        allPointsAscending.last?.kilograms ?? (store.state.profile.weight > 0 ? store.state.profile.weight : nil)
    }

    private func entry(for point: BodyWeightPoint) -> BodyWeightEntry? {
        guard let key = point.dayKey else { return nil }
        return store.state.days[key]?.weightMeasurements.first {
            ($0.id ?? BodyMeasurementIdentity.legacy($0, date: key)).uuidString == point.measurementID
        }
    }

    private var activePoint: BodyWeightPoint? {
        guard let scrubbed = scrubbedDate, !rangePoints.isEmpty else { return nil }
        return rangePoints.min { abs($0.date.timeIntervalSince(scrubbed)) < abs($1.date.timeIntervalSince(scrubbed)) }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    weekQuickStrip

                    Picker("时间范围", selection: $rangeKind) {
                        ForEach(WeightRange219.allCases) { kind in
                            Text(kind.rawValue).tag(kind)
                        }
                    }
                    .pickerStyle(.segmented)
                    .bojiOnChange(of: rangeKind) { _, _ in
                        BojiHaptics.selection()
                        scrubbedDate = nil
                    }

                    weightChartCard
                    trendSummaryCard
                    bmiAndTargetCard
                    historySection

                    Color.clear.frame(height: 112).accessibilityHidden(true)
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
            }
            .modifier(SoftTopScrollEdge())

            BojiProgressiveBottomFade()
                .frame(height: 116)

            bottomActionDock
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
        }
        .background(Color.appBackground.ignoresSafeArea())
        .navigationTitle("体重记录")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showLogToday) {
            BodyWeightEntrySheet(date: Date())
                .presentationDetents([.medium])
        }
        .sheet(isPresented: $showBackfill) {
            WeightBackfillSheet219(initialDate: selectedDate)
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showTargetEditor) {
            WeightTargetGoalSheet219(
                initialTarget: store.state.profile.targetWeightKg ?? latestWeightKG ?? 65.0,
                currentWeight: latestWeightKG
            )
            .presentationDetents([.medium])
        }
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

    // MARK: - 1. 顶部 7 日圆形日期条

    private var weekQuickStrip: some View {
        let week = BojiWorkoutRecordCollector219.mondayWeek(containing: selectedDate)
        let cal = ClubDates.calendar
        let weekdays = ["一", "二", "三", "四", "五", "六", "日"]
        let loggedKeys = Set(allPointsAscending.compactMap { $0.dayKey ?? ClubDates.key($0.date) })

        return HStack(spacing: 4) {
            ForEach(Array(week.enumerated()), id: \.offset) { idx, day in
                let key = ClubDates.key(day)
                let isSel = cal.isDate(day, inSameDayAs: selectedDate)
                let isFuture = ClubDates.isFuture(day)
                let hasRecord = loggedKeys.contains(key)
                Button {
                    guard !isFuture else { return }
                    BojiHaptics.selection()
                    selectedDate = day
                    scrubbedDate = hasRecord ? day : nil
                } label: {
                    VStack(spacing: 5) {
                        Text(weekdays[idx % 7])
                            .font(.system(size: 11, weight: isSel ? .bold : .medium))
                            .foregroundStyle(isSel ? BojiColor.timerAccent : BojiColor.textTertiary)
                        ZStack {
                            Circle()
                                .fill(isSel ? BojiColor.timerAccent.opacity(0.14) : Color.clear)
                            Circle()
                                .stroke(isSel ? BojiColor.timerAccent : Color.primary.opacity(0.10), lineWidth: isSel ? 1.8 : 1.0)
                            Text("\(cal.component(.day, from: day))")
                                .font(.system(size: 13.5, weight: isSel ? .bold : .semibold, design: .rounded).monospacedDigit())
                                .foregroundStyle(isSel ? BojiColor.timerAccent : BojiColor.textPrimary)
                        }
                        .frame(width: 34, height: 34)
                        .opacity(isFuture ? 0.34 : 1.0)
                        Circle()
                            .fill(hasRecord && !isFuture ? BojiColor.timerAccent : Color.clear)
                            .frame(width: 4.5, height: 4.5)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isFuture)
            }
        }
    }

    // MARK: - 2. Apple 健康级主折线图卡

    private var weightChartCard: some View {
        let pts = rangePoints
        let avgKG: Double? = pts.isEmpty ? nil : (pts.reduce(0.0) { $0 + $1.kilograms } / Double(pts.count))
        let shownKG = activePoint?.kilograms ?? avgKG ?? latestWeightKG
        let rangeLabel = "\(ClubDates.label(rangeStart, format: "M月d日")) – \(ClubDates.label(chartAnchorDay, format: "M月d日"))"
        let delta: Double? = pts.count >= 2 ? (pts.last!.kilograms - pts.first!.kilograms) : nil
        let targetKG = store.state.profile.targetWeightKg

        let yBounds: ClosedRange<Double> = {
            var values = pts.map(\.kilograms)
            if let t = targetKG, !values.isEmpty {
                let minV = values.min() ?? t
                let maxV = values.max() ?? t
                if abs(t - minV) < 12 && abs(t - maxV) < 12 { values.append(t) }
            }
            guard let lo = values.min(), let hi = values.max() else {
                let center = latestWeightKG ?? 65.0
                return (center - 1.0)...(center + 1.0)
            }
            let span = max(1.0, hi - lo)
            let pad = max(0.5, span * 0.25)
            return ((lo - pad) * 2).rounded(.down) / 2 ... ((hi + pad) * 2).rounded(.up) / 2
        }()

        return BojiCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(activePoint != nil ? ClubDates.label(activePoint!.date, format: "yyyy年M月d日 EEE") : (pts.count >= 2 ? "区间均值" : "最新体重"))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(BojiColor.textSecondary)
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(shownKG.map { String(format: "%.1f", $0) } ?? "—")
                                .font(.system(size: 38, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(shownKG == nil ? BojiColor.zeroValueInk : BojiColor.textPrimary)
                                .contentTransition(.numericText())
                            Text("kg")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                        Text(rangeLabel)
                            .font(.caption)
                            .foregroundStyle(BojiColor.textTertiary)
                    }
                    Spacer()
                    if let delta, activePoint == nil {
                        let sign = delta > 0 ? "+" : ""
                        let favorable = isDeltaFavorable(delta)
                        Text("\(sign)\(String(format: "%.1f", delta)) kg")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(favorable ? BojiColor.emerald : BojiColor.timerAccent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background((favorable ? BojiColor.emerald : BojiColor.timerAccent).opacity(0.12), in: Capsule())
                    }
                }

                if pts.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "chart.xyaxis.line")
                            .font(.system(size: 26, weight: .light))
                            .foregroundStyle(BojiColor.textTertiary)
                        Text("当前区间暂无体重记录，点下方「记体重」开始记录")
                            .font(.caption)
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 168)
                } else {
                    Chart {
                        if let t = targetKG, yBounds.contains(t) {
                            RuleMark(y: .value("目标", t))
                                .foregroundStyle(BojiColor.emerald.opacity(0.55))
                                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                                .annotation(position: .top, alignment: .leading) {
                                    Text("目标 \(String(format: "%.1f", t)) kg")
                                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                        .foregroundStyle(BojiColor.emerald)
                                }
                        }
                        if pts.count >= 2 {
                            ForEach(pts) { p in
                                AreaMark(
                                    x: .value("日期", p.date),
                                    yStart: .value("基线", yBounds.lowerBound),
                                    yEnd: .value("体重", p.kilograms)
                                )
                                .interpolationMethod(.catmullRom)
                                .foregroundStyle(
                                    LinearGradient(
                                        colors: [BojiColor.timerAccent.opacity(0.22), BojiColor.timerAccent.opacity(0.01)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                LineMark(
                                    x: .value("日期", p.date),
                                    y: .value("体重", p.kilograms)
                                )
                                .interpolationMethod(.catmullRom)
                                .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                                .foregroundStyle(BojiColor.timerAccent)
                            }
                        }
                        ForEach(pts) { p in
                            let isActive = activePoint?.id == p.id
                            PointMark(
                                x: .value("日期", p.date),
                                y: .value("体重", p.kilograms)
                            )
                            .symbolSize(isActive ? 72 : (pts.count <= 12 ? 34 : 18))
                            .foregroundStyle(isActive ? BojiColor.timerAccent : BojiColor.timerAccent)
                        }
                    }
                    .chartXScale(domain: rangeStart...rangeEnd)
                    .chartYScale(domain: yBounds)
                    .chartYAxis {
                        AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                            AxisGridLine().foregroundStyle(BojiColor.divider)
                            AxisValueLabel().font(.system(size: 11)).foregroundStyle(BojiColor.textTertiary)
                        }
                    }
                    .chartXAxis {
                        AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                            AxisValueLabel(format: rangeKind == .year ? .dateTime.month(.defaultDigits) : .dateTime.month(.defaultDigits).day())
                                .font(.system(size: 11))
                                .foregroundStyle(BojiColor.textTertiary)
                        }
                    }
                    .bojiChartSelection(value: $scrubbedDate)
                    .frame(height: 184)
                    .bojiOnChange(of: scrubbedDate) { old, new in if new != nil && old == nil { BojiHaptics.tick() } }
                }
            }
        }
    }

    // MARK: - 3. 每周变化趋势解读卡

    private var trendSummaryCard: some View {
        let pts = rangePoints.count >= 2 ? rangePoints : Array(allPointsAscending.suffix(14))
        let spanDays: Int = {
            guard let first = pts.first?.date, let last = pts.last?.date, pts.count >= 2 else { return 0 }
            return max(0, ClubDates.calendar.dateComponents([.day], from: first, to: last).day ?? 0)
        }()

        return BojiCard {
            VStack(alignment: .leading, spacing: 8) {
                BojiRecordCardHeader(title: "趋势", symbol: "chart.line.uptrend.xyaxis", tint: BojiColor.timerAccent)
                if pts.count >= 2, spanDays >= 3, let first = pts.first, let last = pts.last {
                    let weeklyRate = (last.kilograms - first.kilograms) / Double(spanDays) * 7.0
                    let sign = weeklyRate > 0.02 ? "+" : ""
                    let rateText = abs(weeklyRate) < 0.05 ? "基本平稳" : "平均每周 \(sign)\(String(format: "%.2f", weeklyRate)) kg"
                    Text(rateText)
                        .font(.system(size: 17, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(BojiColor.textPrimary)
                    Text(trendHint(weeklyRate: weeklyRate))
                        .font(.footnote)
                        .foregroundStyle(BojiColor.textSecondary)
                } else {
                    Text("再多记几天（隔 3 天以上），就能算出每周的变化趋势。")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(BojiColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: - 4. BMI 圆环与目标进度卡

    private var bmiAndTargetCard: some View {
        let heightCM = store.state.profile.height
        let weightKG = latestWeightKG
        let bmi: Double? = {
            guard heightCM > 80, let w = weightKG, w > 10 else { return nil }
            let m = heightCM / 100.0
            return w / (m * m)
        }()
        let bmiInfo: (label: String, tint: Color, fill: Double) = {
            guard let b = bmi else { return ("待完善身高体重", BojiColor.textTertiary, 0) }
            let fill = min(1.0, max(0.08, (b - 14.0) / 18.0))
            if b < 18.5 { return ("偏瘦 < 18.5", BojiColor.timerAccent, fill) }
            if b < 24.0 { return ("正常 18.5–23.9", BojiColor.emerald, fill) }
            if b < 28.0 { return ("偏重 24.0–27.9", Color.orange, fill) }
            return ("肥胖 ≥ 28.0", BojiSemantic.danger, fill)
        }()

        return BojiCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 16) {
                    ZStack {
                        Circle()
                            .stroke(Color.primary.opacity(0.08), lineWidth: 7)
                        Circle()
                            .trim(from: 0, to: bmiInfo.fill)
                            .stroke(bmiInfo.tint, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    .frame(width: 56, height: 56)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(heightCM > 80 ? "BMI   身高 \(Int(heightCM.rounded())) cm" : "BMI")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(BojiColor.textSecondary)
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(bmi.map { String(format: "%.1f", $0) } ?? "—")
                                .font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(BojiColor.textPrimary)
                            Text(bmiInfo.label)
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(bmiInfo.tint)
                        }
                    }
                    Spacer(minLength: 0)
                }

                if let targetKG = store.state.profile.targetWeightKg, let cur = weightKG {
                    Divider().overlay(BojiColor.divider)
                    let diff = cur - targetKG
                    let reached = abs(diff) <= 0.3
                    HStack {
                        Text("目标体重 \(String(format: "%.1f", targetKG)) kg")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(BojiColor.textSecondary)
                        Spacer()
                        Text(reached ? "已达成目标" : (diff > 0 ? "还需减 \(String(format: "%.1f", diff)) kg" : "还需增 \(String(format: "%.1f", abs(diff))) kg"))
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(reached ? BojiColor.emerald : BojiColor.timerAccent)
                    }
                }
            }
        }
    }

    // MARK: - 5. 体重明细列表

    private var historySection: some View {
        let all = allPointsDescending
        let shown = showAllHistory ? all : Array(all.prefix(12))

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("记录明细")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(BojiColor.textPrimary)
                Spacer()
                if all.count > 12 {
                    Button(showAllHistory ? "收起" : "查看全部 \(all.count) 条") {
                        BojiHaptics.selection()
                        withAnimation(.snappy(duration: 0.25)) { showAllHistory.toggle() }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(BojiColor.timerAccent)
                }
            }
            .padding(.horizontal, 2)

            if all.isEmpty {
                BojiCard {
                    VStack(spacing: 8) {
                        Image(systemName: "scalemass")
                            .font(.system(size: 30, weight: .regular))
                            .foregroundStyle(BojiColor.textTertiary)
                        Text("还没有体重记录")
                            .font(.headline)
                        Text("点下方「记体重」，或开启 Apple 健康同步。")
                            .font(.footnote)
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 20)
                }
            } else {
                BojiCard(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { idx, point in
                            if idx > 0 {
                                Rectangle()
                                    .fill(BojiColor.listDivider)
                                    .frame(height: ListMetrics.hairline)
                                    .padding(.leading, 16)
                            }
                            historyRow(point)
                        }
                    }
                }
                Text("只显示计入体重的记录。来自 Apple 健康、和近期实测差距过大的样本不会出现在这里。")
                    .font(.caption)
                    .foregroundStyle(BojiColor.textTertiary)
                    .padding(.horizontal, 4)
            }
        }
    }

    private func historyRow(_ point: BodyWeightPoint) -> some View {
        let source = entry(for: point)?.source == "healthkit" ? "Apple 健康" : "手动记录"
        return HStack(alignment: .center, spacing: 12) {
            Circle()
                .fill(BojiColor.timerAccent.opacity(0.65))
                .frame(width: 7, height: 7)
            VStack(alignment: .leading, spacing: 2) {
                Text(ClubDates.label(point.date, format: "M月d日 EEE"))
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(BojiColor.textPrimary)
                Text("\(ClubDates.label(point.date, format: "HH:mm"))   \(source)")
                    .font(.caption)
                    .foregroundStyle(BojiColor.textSecondary)
            }
            Spacer()
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(String(format: "%.1f", point.kilograms))
                    .font(.system(size: 18, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(BojiColor.textPrimary)
                Text("kg")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(BojiColor.textSecondary)
            }
            Button {
                BojiHaptics.tick()
                pendingDelete = point
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(BojiColor.textTertiary)
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("删除该条体重")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    // MARK: - 6. 底部液态玻璃悬浮操作台

    private var bottomActionDock: some View {
        HStack(spacing: 10) {
            Button {
                BojiHaptics.selection()
                showLogToday = true
            } label: {
                Label("记体重", systemImage: "scalemass")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .bojiLiquidGlass(in: Capsule(), interactive: true)
            }
            .buttonStyle(.bojiTap)

            Button {
                BojiHaptics.selection()
                showBackfill = true
            } label: {
                Label("补记", systemImage: "pencil")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .bojiLiquidGlass(in: Capsule(), interactive: true)
            }
            .buttonStyle(.bojiTap)

            Button {
                BojiHaptics.selection()
                showTargetEditor = true
            } label: {
                Label("目标", systemImage: "flag")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(BojiColor.timerAccent)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .bojiLiquidGlass(in: Capsule(), interactive: true)
            }
            .buttonStyle(.bojiTap)
        }
        .clubGlassGroup(spacing: 10)
    }

    private func isDeltaFavorable(_ delta: Double) -> Bool {
        let goal = store.state.profile.normalizedGoal
        if goal.contains("减脂") || goal.contains("减重") { return delta <= 0 }
        if goal.contains("增肌") || goal.contains("增重") { return delta >= 0 }
        return abs(delta) <= 0.5
    }

    private func trendHint(weeklyRate: Double) -> String {
        let goal = store.state.profile.normalizedGoal
        if abs(weeklyRate) < 0.05 { return "体重非常稳定，保持当前饮食与训练节奏。" }
        if goal.contains("减脂") || goal.contains("减重") {
            if weeklyRate < -0.9 { return "下降速度偏快，注意保证蛋白质摄入与恢复。" }
            if weeklyRate < 0 { return "符合健康减脂节奏（建议每周 -0.3 至 -0.7 kg）。" }
            return "近期略有回升，可核对热量预算与钠水波动。"
        }
        if goal.contains("增肌") || goal.contains("增重") {
            if weeklyRate > 0.6 { return "增长偏快，留意体脂变化并适当控糖。" }
            if weeklyRate > 0 { return "符合稳步增肌节奏（建议每周 +0.15 至 +0.4 kg）。" }
            return "近期偏轻，想稳步增肌可适当补足碳水与蛋白。"
        }
        return "结合近期饮食摄入与训练负荷一起观察更准确。"
    }
}

/// 体重补记日期选择 + 称重刻度尺弹层。
private struct WeightBackfillSheet219: View {
    let initialDate: Date
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var chosenDate: Date
    @State private var weightKG: Double = 65.0

    init(initialDate: Date) {
        self.initialDate = initialDate
        self._chosenDate = State(initialValue: initialDate)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                DatePicker("补记日期", selection: $chosenDate, in: ...Date(), displayedComponents: .date)
                    .datePickerStyle(.compact)
                    .padding(.horizontal, 20)
                    .padding(.top, 8)

                BojiHapticRuler(value: $weightKG, range: 35...180, step: 0.1, unit: "kg")
                    .padding(.horizontal, 16)

                Spacer(minLength: 8)
            }
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle("补记体重")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        if store.saveBodyMeasurements(kilograms: weightKG, bodyFatPercentage: nil, waistCircumferenceCM: nil, on: chosenDate) {
                            BojiHaptics.success()
                            dismiss()
                        }
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear {
                weightKG = store.effectiveWeightKilograms(for: chosenDate) ?? (store.state.profile.weight > 0 ? store.state.profile.weight : 65.0)
            }
        }
    }
}

/// 目标体重设置弹层。
private struct WeightTargetGoalSheet219: View {
    let initialTarget: Double
    let currentWeight: Double?
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var targetKG: Double

    init(initialTarget: Double, currentWeight: Double?) {
        self.initialTarget = initialTarget
        self.currentWeight = currentWeight
        self._targetKG = State(initialValue: min(180, max(35, initialTarget)))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Text("设定目标体重后，体重曲线将自动显示目标基准线与剩余距离。")
                    .font(.footnote)
                    .foregroundStyle(BojiColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                    .padding(.top, 8)

                if let cur = currentWeight {
                    let diff = targetKG - cur
                    let absDiff = abs(diff)
                    Text(absDiff < 0.15 ? "与当前体重（\(String(format: "%.1f", cur)) kg）持平" : (diff < 0 ? "较当前减 \(String(format: "%.1f", absDiff)) kg" : "较当前增 \(String(format: "%.1f", absDiff)) kg"))
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(BojiColor.timerAccent)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(BojiColor.timerAccentSoft.opacity(0.16), in: Capsule())
                }

                BojiHapticRuler(value: $targetKG, range: 35...180, step: 0.1, unit: "kg")
                    .padding(.horizontal, 16)

                if store.state.profile.targetWeightKg != nil {
                    Button("清除目标体重", role: .destructive) {
                        var next = store.state.profile
                        next.targetWeightKg = nil
                        if store.saveProfile(next) {
                            BojiHaptics.selection()
                            dismiss()
                        }
                    }
                    .font(.footnote.weight(.medium))
                }

                Spacer(minLength: 8)
            }
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle("目标体重")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        var next = store.state.profile
                        next.targetWeightKg = (targetKG * 10).rounded() / 10
                        if store.saveProfile(next) {
                            BojiHaptics.success()
                            dismiss()
                        }
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }
}

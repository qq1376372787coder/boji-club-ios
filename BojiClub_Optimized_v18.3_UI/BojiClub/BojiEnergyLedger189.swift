import SwiftUI

// MARK: - BUILD189 #3：能量账本
//
// 饮食页「今天的热量」= 往前看的预算（今天还能吃多少）；身体页「能量账本」= 往回看（实际吃了多少、身体用了多少）。
// 两边用同一套数：静息（全天推算）+ 活动（平时；今天超出平时的部分按比例加回）± 目标 = 预算。

/// 设置：今天活动超出平时的那部分，加回预算多少。手表的活动消耗普遍偏高，减脂默认只加一半。
enum BojiEnergyAddBack: Int, CaseIterable, Identifiable {
    case auto = -1
    case off = 0
    case half = 50
    case full = 100

    static let key = "boji.energy.addBack.v1"

    var id: Int { rawValue }

    static var current: BojiEnergyAddBack {
        let raw = UserDefaults.standard.object(forKey: key) as? Int ?? -1
        return BojiEnergyAddBack(rawValue: raw) ?? .auto
    }

    var title: String {
        switch self {
        case .auto: return "自动"
        case .off: return "不加"
        case .half: return "一半"
        case .full: return "全部"
        }
    }

    var caption: String {
        switch self {
        case .auto: return "减脂时加回超出平时那部分的一半，维持和增肌全部加回"
        case .off: return "预算不随今天的活动变化"
        case .half: return "今天比平时多动的消耗，加回一半"
        case .full: return "今天比平时多动的消耗，全部加回"
        }
    }

    func ratio(for direction: NutritionDirection) -> Double {
        switch self {
        case .auto: return direction == .deficit ? 0.5 : 1.0
        case .off: return 0
        case .half: return 0.5
        case .full: return 1.0
        }
    }
}

/// 1 kg 体重约 7,700 千卡（放在文件级，非 MainActor 的计算属性也能用）
let bojiKcalPerKg189 = 7700.0

struct BojiEnergyLedger: Equatable {
    /// 全天静息（近 7 个完整日平均，没有就用公式基础代谢）
    let resting: Double
    let restingFromHealth: Bool
    /// 平时活动（近 14 天中位数，没有就用公式活动系数那部分）
    let usualActive: Double
    let usualFromHealth: Bool
    /// 今天到现在的实际活动
    let todayActive: Double
    /// 今天超出平时、加回预算的部分
    let addedBack: Double
    /// 目标：负 = 少吃，正 = 多吃
    let goalOffset: Double
    let budget: Double
    let intake: Double
    /// 到现在身体已经用掉的（今天静息到此刻 + 今天活动）
    let burnedSoFar: Double
    /// 用户手动设了热量目标时，预算以它为底
    let customTarget: Double?
    let direction: NutritionDirection

    var countedActive: Double { usualActive + addedBack }
    var remaining: Double { budget - intake }
    var netSoFar: Double { intake - burnedSoFar }
    var fullDayBurn: Double { resting + max(usualActive, todayActive) }

    /// 与动态预算严格对齐的视觉达标区间（±4%），供首页底部刻度条使用，避免静态区间与动态预算打架。
    var rangeBounds: (low: Double, high: Double) {
        let half = max(40, (budget * 0.04).rounded())
        return (max(800, budget - half), budget + half)
    }

    /// 首页底部「饮食」列极简状态（与饮食主卡、热量详情页 100% 同源）。
    var shortHomeCaption: String {
        guard intake > 0 else { return "待记录" }
        let rem = Int(remaining.rounded())
        if rem > 40 {
            return direction == .surplus ? "还需 \(rem)" : "还可吃 \(rem)"
        }
        if rem >= -40 {
            return "已达标"
        }
        return "超出 \(abs(rem))"
    }

    /// 首页舞台极简副标（砍掉冗长小作文，与饮食主卡数字分毫不差）。
    func shortStageLine(protein: Double, proteinTarget: Double) -> String {
        let remainPro = max(0, Int((proteinTarget - protein).rounded()))
        let proPart = remainPro > 0 ? "蛋白差 \(remainPro)g" : "蛋白已达标"
        let rem = Int(remaining.rounded())
        let calPart: String
        if intake <= 0 {
            calPart = "预算 \(Int(budget.rounded())) kcal"
        } else if rem > 40 {
            calPart = direction == .surplus ? "还需 \(rem) kcal" : "还可吃 \(rem) kcal"
        } else if rem >= -40 {
            calPart = "热量已达标"
        } else {
            calPart = "热量超出 \(abs(rem)) kcal"
        }
        return "\(calPart)  \(proPart)"
    }
}

struct BojiMaintenanceEstimate: Equatable {
    let kcal: Double
    let formulaKcal: Double?
    let loggedDays: Int
    let weighIns: Int
}

struct BojiPeriodLedger: Equatable {
    let days: Int
    let countedDays: Int
    let avgIntake: Double
    let avgBurn: Double
    let weightChange: Double?
    var weightSpanDays: Int? = nil

    var avgNet: Double { avgIntake - avgBurn }

    var verdict: String {
        let net = Int(abs(avgNet).rounded()).formatted()
        var s = avgNet <= 0 ? "这 \(days) 天平均每天少吃 \(net) 千卡" : "这 \(days) 天平均每天多吃 \(net) 千卡"
        guard let wc = weightChange else { return s + "，再称几次体重就能对一对方向。" }
        let w = String(format: "%.1f", abs(wc))
        s += abs(wc) < 0.05 ? "，体重基本没变" : (wc < 0 ? "，体重降了 \(w) kg" : "，体重涨了 \(w) kg")
        let span = max(1, weightSpanDays ?? countedDays)
        let expected = avgNet * Double(span) / bojiKcalPerKg189
        let matches = (abs(expected) < 0.3 && abs(wc) < 0.6) || ((expected < 0) == (wc < 0))
        return s + (matches ? "，对得上。" : "，对不太上：可能有漏记，或是水分波动。")
    }
}

@MainActor
enum BojiEnergyLedgerEngine {
    static let kcalPerKg = bojiKcalPerKg189

    private struct WeightPoint { let x: Double; let w: Double }

    private static func healthDay(_ date: Date, store: AppStore, health: HealthDataService) -> HealthDay? {
        health.days[ClubDates.key(date)] ?? store.log(for: date).health
    }

    private static func median(_ values: [Double]) -> Double {
        let s = values.sorted()
        guard !s.isEmpty else { return 0 }
        let m = s.count / 2
        return s.count % 2 == 0 ? (s[m - 1] + s[m]) / 2 : s[m]
    }

    static func ledger(store: AppStore, health: HealthDataService, target: NutritionTarget, date: Date = Date()) -> BojiEnergyLedger {
        let cal = ClubDates.calendar
        let day = cal.startOfDay(for: date)
        let formula = NutritionTarget.breakdown(for: store.state.profile)
        let maintenance = target.maintenanceMid ?? (formula.ready ? formula.tdee : target.targetCaloriesMid)

        // 1. 全天静息：过去 7 个完整日的平均（今天还没过完，不用今天的半天数）
        let fullDayFloor = formula.ready ? formula.bmr * 0.6 : 800
        var basals: [Double] = []
        for back in 1...7 {
            guard let d = cal.date(byAdding: .day, value: -back, to: day),
                  let b = healthDay(d, store: store, health: health)?.basalEnergy?.value,
                  b >= fullDayFloor else { continue }
            basals.append(b)
        }
        let restingFromHealth = basals.count >= 3
        let resting: Double = restingFromHealth
            ? (basals.reduce(0, +) / Double(basals.count)).rounded()
            : (formula.ready ? formula.bmr : (maintenance / 1.3).rounded())

        // 2. 平时活动：过去 14 天每天活动消耗的中位数。
        // 关键校准：未佩戴 Apple Watch 时，仅靠手机揣兜计步写入 Apple 健康的 activeEnergy 通常只有 100–200 kcal，
        // 远低于成年人真实日常活动 + 食物热效应（至少约静息代谢的 20% 且 ≥ 260 kcal）。
        // 若直接拿残缺的手机活动值当「预计全天消耗」，会出现“减脂预算 2220 反而高于预计消耗 1843”的自相矛盾。
        // 因此健康活动数据必须同时满足天数充足且不低于生理合理下限，否则自动回退到与营养预算同源的维持热量活动部分。
        var actives: [Double] = []
        for back in 1...14 {
            guard let d = cal.date(byAdding: .day, value: -back, to: day) else { continue }
            if let a = store.dayActiveEnergy(on: d, health: healthDay(d, store: store, health: health)).totalKcal, a > 0 {
                actives.append(a)
            }
        }
        let healthMedianActive = median(actives).rounded()
        let plausibleActiveFloor = max(260.0, (resting * 0.20).rounded())
        let usualFromHealth = actives.count >= 5 && healthMedianActive >= plausibleActiveFloor
        let formulaActive = max(
            plausibleActiveFloor,
            (maintenance > resting ? (maintenance - resting) : (formula.ready ? max(0, formula.tdee - formula.bmr) : 0)).rounded()
        )
        let usual: Double = usualFromHealth ? healthMedianActive : formulaActive

        let todayHealth = healthDay(day, store: store, health: health)
        let todayActive = (store.dayActiveEnergy(on: day, health: todayHealth).totalKcal ?? 0).rounded()

        // 3. 多动可以多吃；少动不扣（长期偏差交给「实测维持热量」校正）
        let direction = target.direction
        let ratio = BojiEnergyAddBack.current.ratio(for: direction)
        let addedBack = (max(0, todayActive - usual) * ratio).rounded()

        // v28: Only treat explicit user overrides as pinned custom targets; generalGuidanceOnly falls back to resting+usual when HealthKit exists.
        let custom = target.isCustomOverride == true && target.generalGuidanceOnly != true
        let base: Double
        let goalOffset: Double
        if custom {
            base = target.targetCaloriesMid
            goalOffset = (target.plannedBalance ?? (target.targetCaloriesMid - maintenance)).rounded()
        } else if usualFromHealth {
            goalOffset = target.generalGuidanceOnly == true ? 0 : (target.plannedBalance ?? (target.targetCaloriesMid - maintenance)).rounded()
            base = resting + usual + goalOffset
        } else {
            // 无手表 / 健康活动数据残缺时：以公式维持热量（静息 + 公式活动 = maintenance）与饮食目标保持 100% 同源，
            // 保证「预计全天消耗 ± 目标缺口/盈余 = 今日预算」，绝不再出现减脂预算高于全天消耗的矛盾。
            base = target.targetCaloriesMid > 0 ? target.targetCaloriesMid : (resting + usual)
            goalOffset = (base - resting - usual).rounded()
        }
        let budget = max(1200, (base + addedBack).rounded())

        let intake = store.log(for: day).calories
        let basalSoFar: Double
        if let b = todayHealth?.basalEnergy?.value, b > 0 {
            basalSoFar = b
        } else if cal.isDateInToday(day) {
            let nextDay = cal.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86_400)
            let dayLength = max(3600, nextDay.timeIntervalSince(day))
            let elapsed = Date().timeIntervalSince(day) / dayLength
            basalSoFar = resting * min(1, max(0, elapsed))
        } else {
            basalSoFar = resting
        }

        return BojiEnergyLedger(
            resting: resting,
            restingFromHealth: restingFromHealth,
            usualActive: usual,
            usualFromHealth: usualFromHealth,
            todayActive: todayActive,
            addedBack: addedBack,
            goalOffset: goalOffset,
            budget: budget,
            intake: intake,
            burnedSoFar: (basalSoFar + todayActive).rounded(),
            customTarget: custom ? target.targetCaloriesMid : nil,
            direction: direction
        )
    }

    /// 实测维持热量：最近 21 天的摄入 − 体重趋势 × 7700。14 天里记满 10 天饮食、称 3 次以上体重才给。
    static func measuredMaintenance(store: AppStore, health: HealthDataService, endingOn date: Date = Date()) -> BojiMaintenanceEstimate? {
        let cal = ClubDates.calendar
        let end = cal.startOfDay(for: date)
        var intakes: [Double] = []
        var logged14 = 0
        var weights: [WeightPoint] = []
        for back in 1...21 {
            guard let d = cal.date(byAdding: .day, value: -back, to: end) else { continue }
            let log = store.log(for: d)
            if log.calories > 300 {
                intakes.append(log.calories)
                if back <= 14 { logged14 += 1 }
            }
            if let w = BodyWeightResolver.kilograms(log: log, health: healthDay(d, store: store, health: health), on: d, reference: BodyWeightResolver.cachedReference), w > 20 {
                weights.append(WeightPoint(x: Double(-back), w: w))
            }
        }
        guard logged14 >= 10, weights.count >= 3, !intakes.isEmpty else { return nil }
        let xs = weights.map { $0.x }
        guard let lo = xs.min(), let hi = xs.max(), hi - lo >= 7 else { return nil }
        let n = Double(weights.count)
        let mx = xs.reduce(0, +) / n
        let mw = weights.reduce(0) { $0 + $1.w } / n
        let sxx = weights.reduce(0) { $0 + ($1.x - mx) * ($1.x - mx) }
        guard sxx > 0 else { return nil }
        let slope = weights.reduce(0) { $0 + ($1.x - mx) * ($1.w - mw) } / sxx // kg / 天
        let avgIntake = intakes.reduce(0, +) / Double(intakes.count)
        let kcal = ((avgIntake - slope * kcalPerKg) / 10).rounded() * 10
        guard (1200...6000).contains(kcal) else { return nil }
        let formula = NutritionTarget.breakdown(for: store.state.profile)
        return BojiMaintenanceEstimate(kcal: kcal, formulaKcal: formula.ready ? formula.tdee : nil, loggedDays: intakes.count, weighIns: weights.count)
    }

    /// N 天的日均收支（只算过完的日子），和这段时间的体重变化放在一起。
    static func period(store: AppStore, health: HealthDataService, days n: Int, endingOn date: Date = Date()) -> BojiPeriodLedger? {
        let cal = ClubDates.calendar
        let end = cal.startOfDay(for: date)
        let formula = NutritionTarget.breakdown(for: store.state.profile)
        var intakeSum = 0.0, burnSum = 0.0, counted = 0
        var firstW: (Int, Double)?
        var lastW: (Int, Double)?
        for back in 1...max(1, n) {
            guard let d = cal.date(byAdding: .day, value: -back, to: end) else { continue }
            let log = store.log(for: d)
            let hd = healthDay(d, store: store, health: health)
            if let w = BodyWeightResolver.kilograms(log: log, health: hd, on: d, reference: BodyWeightResolver.cachedReference), w > 20 {
                if lastW == nil { lastW = (back, w) }
                firstW = (back, w)
            }
            guard log.calories > 300 else { continue }
            let healthBasal = hd?.basalEnergy?.value
            let rawActive = store.dayActiveEnergy(on: d, health: hd).totalKcal ?? 0
            guard healthBasal != nil || rawActive > 0 else { continue }
            let basal = healthBasal ?? (formula.ready ? formula.bmr : 0)
            let floorActive = max(260.0, (basal * 0.20).rounded())
            let active: Double = {
                if rawActive >= floorActive || !formula.ready {
                    return rawActive
                }
                // 无手表仅靠手机计步时，单日活动常只有 100–200 kcal；回退到公式活动消耗，避免 14 天账本把正常减脂误判为盈余。
                return max(rawActive, max(floorActive, (formula.tdee - basal).rounded()))
            }()
            guard basal + active > 0 else { continue }
            intakeSum += log.calories
            burnSum += basal + active
            counted += 1
        }
        guard counted >= 3 else { return nil }
        var change: Double?
        var spanDays: Int?
        if let f = firstW, let l = lastW, f.0 != l.0 {
            change = l.1 - f.1
            spanDays = abs(f.0 - l.0)
        }
        return BojiPeriodLedger(days: n, countedDays: counted, avgIntake: intakeSum / Double(counted), avgBurn: burnSum / Double(counted), weightChange: change, weightSpanDays: spanDays)
    }
}

private func bojiKcal(_ v: Double) -> String { Int(abs(v).rounded()).formatted() }

// MARK: 饮食页「今天的热量」卡

struct BojiEnergyBudgetCard189: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var health: HealthDataService
    let target: NutritionTarget
    let date: Date
    var action: () -> Void = {}
    /// BUILD195 #7：标题右边的目标胶囊（点了就是「调整目标」）。nil 时不显示。
    var onGoal: (() -> Void)? = nil
    @State private var showInfo = false

    var body: some View {
        if BojiRedesign194.enabled { simpleBody } else { fullBody }
    }

    /// BUILD196-fix 问题4：重排布局——半环表盘（剩余额度为主数字）、已吃/预算/消耗三列、
    /// 早/午/晚/加餐堆叠条；目标胶囊去描边改纯文字；圆角/内边距和「今天吃得怎么样」(BojiDiet195.swift) 对齐。
    /// 旧版一根细条 + 虚线竖线 (BojiEnergyBudgetBar189) 移到 fullBody，不在这里用。
    private var simpleBody: some View {
        let l = BojiEnergyLedgerEngine.ledger(store: store, health: health, target: target, date: date)
        let isToday = ClubDates.calendar.isDateInToday(date)
        let over = l.remaining < 0
        let verb = over ? "超出预算" : (l.direction == .surplus ? "还要吃" : "还能吃")
        // BUILD196-fix 问题4：早/午/晚/加餐堆叠条的数据源，Meal.category 是 String，
        // 真实取值见 DailyExperience.swift 的 MealCategorySuggestion.categories。
        let knownMeals = store.log(for: date).knownMeals
        let mealSegments: [(String, Double)] = MealCategorySuggestion.categories.map { cat in
            (cat, knownMeals.filter { $0.category == cat }.reduce(0) { $0 + $1.calories })
        }
        let scale = max(1, l.budget, l.intake)
        let ratio = l.budget > 0 ? min(1, max(0, l.intake / l.budget)) : 0
        return BojiGlassCard(radius: ListMetrics.cardCornerRadius, padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 6) {
                    Text(isToday ? "今天的热量" : "这天的热量")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(BojiColor.textSecondary)
                        .accessibilityHidden(true)
                    Spacer(minLength: 4)
                    if let onGoal {
                        Button {
                            BojiHaptics.tick()
                            onGoal()
                        } label: {
                            HStack(spacing: 3) {
                                Text(goalBadge(l))
                                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                            }
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(BojiColor.textSecondary)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.bojiTap)
                        .accessibilityLabel("营养目标：\(goalBadge(l))，调整目标")
                    }
                }

                // BUILD197-fix：左大数 + 右 64pt 精致细环，彻底替代 180pt 臃肿大表盘
                HStack(alignment: .center, spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verb)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(BojiColor.textSecondary)
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(bojiKcal(abs(l.remaining)))
                                .font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(over ? BojiPalette195.over : BojiColor.textPrimary)
                                .contentTransition(.numericText())
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                            Text("千卡")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                        Button {
                            BojiHaptics.tick()
                            showInfo = true
                        } label: {
                            HStack(spacing: 10) {
                                Label(bojiKcal(l.intake), systemImage: "fork.knife")
                                Label(bojiKcal(l.budget), systemImage: "target")
                                Label(bojiKcal(l.fullDayBurn), systemImage: "flame")
                                Image(systemName: "info.circle")
                                    .font(.system(size: 11))
                            }
                            .labelStyle(.titleAndIcon)
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .foregroundStyle(BojiColor.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer(minLength: 4)
                    ZStack {
                        Circle()
                            .stroke(BojiPalette195.track, lineWidth: 6)
                        Circle()
                            .trim(from: 0, to: ratio)
                            .stroke(over ? BojiPalette195.over : BojiColor.emerald, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Text("\(Int((ratio * 100).rounded()))%")
                            .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(over ? BojiPalette195.over : BojiColor.textPrimary)
                    }
                    .frame(width: 62, height: 62)
                }

                BojiMealSplitBar196(segments: mealSegments, scale: scale)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { action() }
        .accessibilityElement(children: .contain)
        .sheet(isPresented: $showInfo) {
            BojiEnergyInfoSheet189(detail: formulaDetail(l))
                .presentationDetents([.height(480)])
        }
    }

    /// 已吃 / 预算 / 消耗 三列里的一列：数字在上、标签在下，三列等宽。
    private func energyStatColumn(_ title: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(BojiColor.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(BojiColor.textSecondary)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var fullBody: some View {
        let l = BojiEnergyLedgerEngine.ledger(store: store, health: health, target: target, date: date)
        let isToday = ClubDates.calendar.isDateInToday(date)
        // BUILD191 #3：整行主卡。左边大数字（还能吃 / 还要吃），右边一个「吃了 / 预算」环，下面一根预算条；
        // 公式收成一行小字（全文点 ⓘ 看），底部说明只在今天显示、一行写完。每一行都限制行数，高度稳定。
        BojiGlassCard(radius: 20, padding: 14) {
            VStack(alignment: .leading, spacing: 12) {
                header(l, isToday: isToday)
                HStack(alignment: .center, spacing: 14) {
                    headline(l)
                    Spacer(minLength: 0)
                    ring(l)
                }
                BojiEnergyBudgetBar189(intake: l.intake, budget: l.budget, burn: l.fullDayBurn)
                    .frame(height: 9)
                formulaRow(l)
                if isToday {
                    Text(footer(l, isToday: isToday))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(BojiColor.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { action() }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .sheet(isPresented: $showInfo) {
            BojiEnergyInfoSheet189(detail: formulaDetail(l))
                .presentationDetents([.height(380)])
        }
    }

    /// 吃了 / 预算 的环：超出预算变橙色。
    private func ring(_ l: BojiEnergyLedger) -> some View {
        let ratio = l.budget > 0 ? min(1, max(0, l.intake / l.budget)) : 0
        let over = l.intake > l.budget && l.budget > 0
        return ZStack {
            Circle().stroke(BojiColor.inputSurface, lineWidth: 8)
            Circle()
                .trim(from: 0, to: ratio)
                .stroke(over ? Color.orange : BojiColor.emerald, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.snappy(duration: 0.4), value: ratio)
            VStack(spacing: 0) {
                Text(bojiKcal(l.intake))
                    .font(.system(size: 15, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(BojiColor.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text("/ \(bojiKcal(l.budget))")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(BojiColor.textTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .padding(.horizontal, 10)
        }
        .frame(width: 72, height: 72)
        .accessibilityLabel("吃了 \(bojiKcal(l.intake)) 千卡，预算 \(bojiKcal(l.budget)) 千卡")
    }

    /// ⓘ 里看的完整说明（静息 / 活动的数据来源）。
    private func formulaDetail(_ l: BojiEnergyLedger) -> String {
        let restNote = l.restingFromHealth ? "静息按近 7 天全天平均" : "静息按公式推算"
        let activeNote = l.addedBack > 0
            ? "活动含今天多动的 \(bojiKcal(l.addedBack))（来自手表）"
            : (l.usualFromHealth ? "活动按你平时的量，多动了会加进来" : "活动按公式活动系数")
        return "\(formulaLine(l))\n\(restNote)；\(activeNote)。\n\(footer(l, isToday: ClubDates.calendar.isDateInToday(date)))"
    }

    private func header(_ l: BojiEnergyLedger, isToday: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "flame")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(BojiColor.emerald)
            Text(isToday ? "今天的热量" : "这天的热量")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(BojiColor.textSecondary)
            Button {
                showInfo = true
            } label: {
                Image(systemName: "info.circle")
                    .font(.system(size: 13))
                    .foregroundStyle(BojiColor.textTertiary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("预算和账本是什么关系")
            Spacer(minLength: 4)
            Text(goalBadge(l))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(BojiColor.textSecondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(BojiColor.inputSurface, in: Capsule())
        }
    }

    private func goalBadge(_ l: BojiEnergyLedger) -> String {
        // BUILD196-fix 问题4：卡片上的目标胶囊从「减脂 每天少吃 500」缩短成「减脂 −500」，
        // 去描边胶囊后文案也跟着短，长句留给 header()（旧 fullBody，未改）里的胶囊背景展示。
        let big = abs(l.goalOffset) >= 50
        switch l.direction {
        case .deficit: return big ? "减脂 −\(bojiKcal(l.goalOffset))" : "减脂"
        case .surplus: return big ? "增肌 +\(bojiKcal(l.goalOffset))" : "增肌"
        case .maintain: return "维持"
        }
    }

    private func headline(_ l: BojiEnergyLedger) -> some View {
        let over = l.remaining < 0
        // BUILD191 #3：「吃了 / 预算」挪到右边的环里，这里只留大数字 + 一行说明，不再挤成多行。
        return VStack(alignment: .leading, spacing: 2) {
            Text(over ? "超出预算" : (l.direction == .surplus ? "还要吃" : "还能吃"))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(BojiColor.textSecondary)
                .lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(bojiKcal(l.remaining))
                    .font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(over ? Color.orange : BojiColor.textPrimary)
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text("千卡")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(BojiColor.textSecondary)
            }
        }
    }

    private func formulaLine(_ l: BojiEnergyLedger) -> String {
        if let custom = l.customTarget {
            return "你的目标 \(bojiKcal(custom))" + (l.addedBack > 0 ? " + 多动 \(bojiKcal(l.addedBack))" : "") + " = 预算 \(bojiKcal(l.budget))"
        }
        let goal = l.goalOffset <= -1 ? " − 少吃 \(bojiKcal(l.goalOffset))" : (l.goalOffset >= 1 ? " + 多吃 \(bojiKcal(l.goalOffset))" : "")
        return "静息 \(bojiKcal(l.resting)) + 活动 \(bojiKcal(l.countedActive))" + goal + " = 预算 \(bojiKcal(l.budget))"
    }

    /// BUILD191 #3：公式只占一行小字，数据来源说明收进 ⓘ。
    private func formulaRow(_ l: BojiEnergyLedger) -> some View {
        Text(formulaLine(l))
            .font(.system(size: 13, weight: .semibold).monospacedDigit())
            .foregroundStyle(BojiColor.textSecondary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }

    private func footer(_ l: BojiEnergyLedger, isToday: Bool) -> String {
        let net = l.netSoFar
        let sign = net < 0 ? "−" : "+"
        return isToday
            ? "到现在：吃了 \(bojiKcal(l.intake))，身体已经用掉 \(bojiKcal(l.burnedSoFar))，此刻 \(sign)\(bojiKcal(net))"
            : "这天：吃了 \(bojiKcal(l.intake))，身体用掉 \(bojiKcal(l.burnedSoFar))，收支 \(sign)\(bojiKcal(net))"
    }
}

/// 一根条：绿色是吃了的，竖线是今天的预算，虚线延伸到全天总消耗。
struct BojiEnergyBudgetBar189: View {
    let intake: Double
    let budget: Double
    let burn: Double

    private static func pos(_ v: Double, _ scale: Double, _ width: CGFloat) -> CGFloat {
        CGFloat(min(1, max(0, v / scale))) * width
    }

    var body: some View {
        GeometryReader { geo in
            let scale = max(1, max(budget, burn, intake) * 1.06)
            let w = geo.size.width
            let h = geo.size.height
            ZStack(alignment: .leading) {
                Capsule().fill(BojiColor.inputSurface)
                if intake > 0 {
                    Capsule()
                        .fill(intake > budget ? Color.orange : BojiColor.emerald)
                        .frame(width: max(8, Self.pos(intake, scale, w)))
                }
                Path { p in
                    p.move(to: CGPoint(x: Self.pos(min(budget, burn), scale, w), y: h / 2))
                    p.addLine(to: CGPoint(x: Self.pos(max(budget, burn), scale, w), y: h / 2))
                }
                .stroke(BojiColor.textTertiary, style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                Rectangle()
                    .fill(BojiColor.textPrimary)
                    .frame(width: 2, height: h + 6)
                    .offset(x: Self.pos(budget, scale, w) - 1)
            }
        }
        .accessibilityHidden(true)
    }
}

struct BojiEnergyInfoSheet189: View {
    /// BUILD191 #3：卡片上收起来的公式全文和数据来源，放在这里看。
    var detail: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("预算和账本")
                .font(.headline)
            if let detail, !detail.isEmpty {
                Text(detail)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(BojiColor.textPrimary)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(BojiColor.inputSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .fixedSize(horizontal: false, vertical: true)
            }
            row("fork.knife", "饮食页 = 往前看的预算", "今天还能吃多少，帮你决定下一顿吃什么。")
            row("book.closed", "身体页 = 往回看的账本", "实际吃了多少、身体用了多少，和体重变化对不对得上。")
            Text("静息 = 躺着也会消耗的；活动 = 走路、站立、训练加起来；总消耗 = 静息 + 活动。减脂期手表的运动消耗普遍偏高，默认仅把「超出平时」部分的 50% 加回今日预算。")
                .font(.caption)
                .foregroundStyle(BojiColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            BojiEnergyAddBackSetting189()
            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(BojiColor.emerald)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(BojiColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: 营养目标页「活动消耗加回预算」

struct BojiEnergyAddBackSetting189: View {
    @AppStorage(BojiEnergyAddBack.key) private var raw: Int = -1

    var body: some View {
        BojiGlassCard {
            VStack(alignment: .leading, spacing: 8) {
                Text("活动消耗加回预算")
                    .font(.subheadline.weight(.semibold))
                Picker("活动消耗加回预算", selection: $raw) {
                    ForEach(BojiEnergyAddBack.allCases) { option in
                        Text(option.title).tag(option.rawValue)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Text((BojiEnergyAddBack(rawValue: raw) ?? .auto).caption + "。手表的活动消耗普遍偏高。")
                    .font(.caption)
                    .foregroundStyle(BojiColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: 能量详情页：14 天收支 vs 体重 + 实测维持热量

struct BojiEnergyLedgerInsights189: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var health: HealthDataService
    let date: Date

    var body: some View {
        let period = BojiEnergyLedgerEngine.period(store: store, health: health, days: 14, endingOn: date)
        let estimate = BojiEnergyLedgerEngine.measuredMaintenance(store: store, health: health, endingOn: date)
        VStack(alignment: .leading, spacing: 10) {
            Text("能量账本")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(BojiColor.textPrimary)
            Text("实际吃了多少、身体用了多少")
                .font(.caption)
                .foregroundStyle(BojiColor.textSecondary)
            Text(period?.verdict ?? "记满 3 天饮食后，这里会把每天的收支和体重变化放在一起看。")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(BojiColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            if let estimate {
                Text("按你最近 21 天的记录，你的维持热量约 \(bojiKcal(estimate.kcal)) 千卡" + (estimate.formulaKcal.map { "（公式算的是 \(bojiKcal($0))）" } ?? ""))
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(BojiColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("根据 \(estimate.loggedDays) 天饮食、\(estimate.weighIns) 次体重反推。和公式差得多时，可以在营养目标里按它调整。")
                    .font(.caption)
                    .foregroundStyle(BojiColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("实测维持热量：14 天里有 10 天记了饮食、称过 3 次以上体重后显示，比公式和手表都准。")
                    .font(.caption)
                    .foregroundStyle(BojiColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

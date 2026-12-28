import SwiftUI
import UIKit

// MARK: - BUILD197-v20：饮食页双卡重设计（Apple Weather / Health × Claude 极简横纵对偶美学）
//
// 方案 2B（分立双卡，可自由拖拽排序，视觉语言彻底拉开横纵反差）：
// 1. 「今日热量」（BojiEnergyCard197）：
//    - 克制杂志眉标 + 右上角原生 Menu 目标切换胶囊（支持一键秒切 5 大目标或进入自定义预算）；
//    - 40pt 大号余量主角（3:1 字号对比）+ 右侧极简双行等宽对账（已吃 / 预算）；
//    - Apple 天气级精密刻度细轨（内置 25%/50%/75% 微点刻度 + 垂直预算基准线 + 悬浮白瓷高光游标珠），随餐次丝滑弹性滑动。
// 2. 「营养素」（BojiNutritionPlate197）：
//    - 彻底砍掉冗余供能横条、粗长条与半圆环，回归单一白瓷表面 + 原生 0.5pt 十字发丝三等分格；
//    - 蛋白质 | 碳水 | 脂肪 三列独立可按压，每列展示克制标签、22pt 等宽克数、4pt 极细呼吸微轨与差额提示，0/55/110ms 错峰生长。
// 3. 完整保留 BojiMealClock197 与 BojiNutritionPlate197.tone(_:) 公开接口，100% 兼容时间轴与单测。

private func bojiKcal197(_ value: Double) -> String { Int(abs(value).rounded()).formatted() }

// MARK: - 餐食时间（供时间轴复用）

enum BojiMealClock197 {
    struct Placed: Equatable {
        let id: UUID
        let category: String
        let kcal: Double
        let minutes: Int
        /// true = 没有可信的登记时刻，时间是按餐别估的。
        let estimated: Bool
    }

    static func category(_ raw: String) -> String {
        let text = raw.trimmingCharacters(in: .whitespaces)
        if text.contains("早") { return "早餐" }
        if text.contains("午") || text.contains("中") { return "午餐" }
        if text.contains("晚") && !text.contains("夜宵") { return "晚餐" }
        return "加餐"
    }

    /// 登记时刻落在这个范围内才信它；否则当补记处理，按餐别估计。
    static func window(_ category: String) -> ClosedRange<Int> {
        switch category {
        case "早餐": return (4 * 60)...(11 * 60)
        case "午餐": return (10 * 60 + 30)...(15 * 60 + 30)
        case "晚餐": return (16 * 60 + 30)...(23 * 60 + 59)
        default: return 0...(24 * 60 - 1)
        }
    }

    static func estimate(_ category: String, order: Int) -> Int {
        let order = min(15, max(0, order))
        switch category {
        case "早餐": return 8 * 60 + order * 20
        case "午餐": return 12 * 60 + order * 20
        case "晚餐": return 18 * 60 + 30 + order * 20
        default: return [10 * 60 + 30, 15 * 60 + 30, 21 * 60, 22 * 60][min(order, 3)]
        }
    }

    static func minuteOfDay(_ date: Date) -> Int {
        let c = ClubDates.calendar.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    /// 这一天每一餐落在几点几分，按时间从早到晚排好。
    static func place(_ meals: [Meal], on date: Date, now: Date = Date()) -> [Placed] {
        let cal = ClubDates.calendar
        let isToday = cal.isDate(date, inSameDayAs: now)
        let nowMinutes = minuteOfDay(now)
        var estimatedCount: [String: Int] = [:]
        var out: [Placed] = []
        for meal in meals {
            let cat = category(meal.category)
            var minutes = 0
            var estimated = true
            if let actual = meal.eatenMinute218, (0..<1440).contains(actual) {
                minutes = actual
                estimated = false
            } else if let at = meal.loggedAt, cal.isDate(at, inSameDayAs: date) {
                let m = minuteOfDay(at)
                if window(cat).contains(m) { minutes = m; estimated = false }
            }
            if estimated {
                let order = estimatedCount[cat, default: 0]
                estimatedCount[cat] = order + 1
                minutes = estimate(cat, order: order)
                if isToday { minutes = min(minutes, nowMinutes) }
            }
            out.append(Placed(id: meal.id, category: cat, kcal: meal.calories, minutes: minutes, estimated: estimated))
        }
        return out.enumerated()
            .sorted { $0.element.minutes != $1.element.minutes ? $0.element.minutes < $1.element.minutes : $0.offset < $1.offset }
            .map(\.element)
    }
}

/// 保留旧版余额曲线的纯计算接口。虚线预测从不参与已吃热量和实际餐次。
struct BojiBalanceModel197 {
    struct Step { let category: String; let level: Double }
    let intake: Double
    let remaining: Double
    let steps: [Step]
    let ghosts: [Step]
    let nowMinutes: Int?
    let startMinutes: Int

    static func make(meals: [Meal], budget: Double, date: Date, now: Date = Date()) -> Self {
        let placed = BojiMealClock197.place(meals, on: date, now: now)
        let minute = ClubDates.calendar.isDate(date, inSameDayAs: now) ? BojiMealClock197.minuteOfDay(now) : nil
        var intake = 0.0
        let steps = placed.map { p -> Step in
            intake += p.kcal
            return Step(category: p.category, level: budget - intake)
        }
        let remaining = budget - intake
        var ghosts: [Step] = []
        if let minute, remaining > 0 {
            let future = ["早餐","午餐","晚餐"].filter { category in
                !placed.contains { $0.category == category } && BojiMealClock197.estimate(category, order: 0) > minute
            }
            ghosts = future.enumerated().map { i, category in
                Step(category: category, level: remaining * Double(future.count - i - 1) / Double(future.count))
            }
        }
        return Self(intake: intake, remaining: remaining, steps: steps, ghosts: ghosts,
                    nowMinutes: minute, startMinutes: max(0, min(360, (placed.first?.minutes ?? 390) - 30)))
    }
}

// MARK: - 饮食页克制高定色板（低饱和自然原色，深浅自适应）

private enum BojiDietLuminousPalette {
    static func adaptive(_ light: (Double, Double, Double), _ dark: (Double, Double, Double)) -> Color {
        Color(uiColor: UIColor { traits in
            let c = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: c.0 / 255, green: c.1 / 255, blue: c.2 / 255, alpha: 1)
        })
    }

    static let calorieStart = adaptive((238, 146, 54), (252, 168, 78))
    static let calorieEnd   = adaptive((224, 96, 56),  (248, 114, 78))
    static let over         = adaptive((220, 62, 62),  (252, 92, 92))

    // v18：营养素颜色只认 DesignTokens 一套（原来这里是蛋白蓝、脂肪粉，和餐食行、详情页的红 / 蓝正好相反）。
    static let protein = BojiColor.macroProtein
    static let carbs   = BojiColor.macroCarbs
    static let fat     = BojiColor.macroFat

    static let track = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor.white.withAlphaComponent(0.10)
            : UIColor.black.withAlphaComponent(0.055)
    })

    static let tickDot = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor.white.withAlphaComponent(0.22)
            : UIColor.black.withAlphaComponent(0.14)
    })
}

private struct BojiDietCellPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Color.primary.opacity(configuration.isPressed ? 0.045 : 0))
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

// MARK: - v18：卡片外壳（单独显示时是一张卡；合并进「今日营养」时只留内边距）

struct BojiDietCardShell198<Content: View>: View {
    var embedded: Bool
    var padding: CGFloat
    @ViewBuilder var content: () -> Content
    @Environment(\.bojiEditorialSurface) private var editorialSurface

    var body: some View {
        if editorialSurface {
            VStack(alignment: .leading, spacing: 12) { content() }
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else if embedded {
            VStack(alignment: .leading, spacing: 12) { content() }
                .padding(padding)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            BojiCard(padding: padding) { content() }
        }
    }
}

// MARK: - 1. 热量主卡（Apple 天气级精密游标轨道 + 40pt 大字主角）

struct BojiEnergyCard197: View {
    private static let revealKey = "records.diet.energy"

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var health: HealthDataService
    let target: NutritionTarget
    let date: Date
    var action: () -> Void
    var onGoal: (() -> Void)?
    /// v18：合并进「今日营养」卡时为 true（不画自己的卡片底）。
    var embedded: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.bojiPageRevealToken) private var revealToken
    @State private var appeared: Bool

    init(
        target: NutritionTarget,
        date: Date,
        action: @escaping () -> Void = {},
        onGoal: (() -> Void)? = nil,
        embedded: Bool = false
    ) {
        self.target = target
        self.date = date
        self.action = action
        self.onGoal = onGoal
        self.embedded = embedded
        _appeared = State(initialValue: BojiRecordsRevealSession.shared.hasRevealed(Self.revealKey))
    }

    private func triggerEnergyReveal(replay: Bool) {
        guard !appeared else { return }
        if reduceMotion || revealToken < 0 {
            appeared = true
            return
        }
        guard revealToken > 0 else { return }
        if BojiRecordsRevealSession.shared.hasRevealed(Self.revealKey) {
            appeared = true
            return
        }
        BojiRecordsRevealSession.shared.markRevealed(Self.revealKey)
        withAnimation(.easeOut(duration: 0.38)) { appeared = true }
    }

    private static let mealOrder = ["早餐", "午餐", "晚餐", "加餐"]
    private static let mealShort = ["早餐": "早", "午餐": "午", "晚餐": "晚", "加餐": "加"]

    var body: some View {
        let l = BojiEnergyLedgerEngine.ledger(store: store, health: health, target: target, date: date)
        let isToday = ClubDates.calendar.isDateInToday(date)
        let over = l.remaining < -40
        let onTarget = abs(l.remaining) <= 40 && l.intake > 0
        let ratio = l.budget > 0 ? l.intake / l.budget : 0
        let pct = Int((ratio * 100).rounded())
        // 未超支时整条轨道代表预算（100% 落在右端基准线）；超支时自动向右延展，游标珠越过基准线直观示警
        let barScale = over ? max(l.intake * 1.04, l.budget, 1) : max(l.budget, 1)

        let statusCaption: String = {
            if l.intake <= 0 { return isToday ? "待记录" : "未记录" }
            if over { return "已超出预算" }
            if onTarget { return "已达标" }
            return l.direction == .surplus ? "距盈余目标还差" : (isToday ? "还可摄入" : "当日结余")
        }()

        BojiDietCardShell198(embedded: embedded, padding: 18) {
            VStack(alignment: .leading, spacing: 15) {
                // 顶栏：统一 BojiRecordCardHeader（语义色小图标 + 15pt 主标题）+ 原生 Menu 快速切换目标胶囊
                BojiRecordCardHeader(
                    title: isToday ? "今日热量" : "当日热量",
                    symbol: "flame.fill",
                    tint: over ? BojiDietLuminousPalette.over : Color.orange
                ) {
                    goalMenuCapsule(l, isToday: isToday)
                }

                // 核心数字舞台：40pt 饱满主数字 vs 右侧双行等宽对账
                HStack(alignment: .lastTextBaseline, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(onTarget ? "已达标" : bojiKcal197(l.remaining))
                                .font(.system(size: 40, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(over ? BojiDietLuminousPalette.over : (onTarget ? BojiSemantic.success : BojiColor.textPrimary))
                                .contentTransition(.numericText())
                                .lineLimit(1)
                                .minimumScaleFactor(0.68)

                            if !onTarget {
                                Text("kcal")
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(BojiColor.textSecondary)
                            }
                        }

                        Text(statusCaption)
                            .font(.system(size: 13, weight: .regular))
                            .foregroundStyle(over ? BojiDietLuminousPalette.over : BojiColor.textSecondary)
                    }

                    Spacer(minLength: 8)
                }

                // 灵魂图形：Apple 天气式精密细轨 + 预算基准线 + 悬浮白瓷游标珠
                VStack(alignment: .leading, spacing: 8) {
                    porcelainThumbTrack(intake: l.intake, budget: l.budget, scale: barScale, over: over, onTarget: onTarget)
                        .frame(height: 18)

                    // v18：右侧「已吃 / 预算」两行对账 + 底下「午 960」逐餐小字，合成一行：已吃 · 预算，右边百分比。
                    HStack(spacing: 6) {
                        Text("已吃 \(bojiKcal197(l.intake))   预算 \(bojiKcal197(l.budget))")
                            .font(.system(size: 13).monospacedDigit())
                            .foregroundStyle(BojiColor.textSecondary)
                            .lineLimit(1)
                        Spacer(minLength: 6)
                        if l.intake > 0 {
                            Text("\(pct)%")
                                .font(.system(size: 13, weight: .medium).monospacedDigit())
                                .foregroundStyle(over ? BojiDietLuminousPalette.over : BojiColor.textTertiary)
                                .contentTransition(.numericText())
                        }
                    }
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { action() }
        .onAppear { triggerEnergyReveal(replay: false) }
        .bojiOnChange(of: revealToken) { _, _ in triggerEnergyReveal(replay: true) }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func goalMenuCapsule(_ l: BojiEnergyLedger, isToday: Bool) -> some View {
        let label = HStack(spacing: 4) {
            Text(goalLabel(l))
            Image(systemName: "chevron.down")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(BojiColor.textTertiary)
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(BojiColor.textPrimary)
        .padding(.horizontal, 10)
        .padding(.vertical, 4.5)
        .background(Color.primary.opacity(0.045), in: Capsule())
        .overlay {
            Capsule().strokeBorder(BojiColor.outline.opacity(0.75), lineWidth: 0.5)
        }

        if isToday {
            Menu {
                ForEach(MemberProfile.standardGoals, id: \.self) { item in
                    Button {
                        guard store.state.profile.normalizedGoal != item else { return }
                        var next = store.state.profile
                        next.goal = item
                        BojiHaptics.selection()
                        withAnimation(.snappy(duration: 0.28)) {
                            _ = store.saveProfile(next)
                        }
                    } label: {
                        if store.state.profile.normalizedGoal == item {
                            Label(item, systemImage: "checkmark")
                        } else {
                            Text(item)
                        }
                    }
                }
                if let onGoal {
                    Divider()
                    Button {
                        BojiHaptics.tick()
                        onGoal()
                    } label: {
                        Label("自定义热量与营养目标…", systemImage: "slider.horizontal.3")
                    }
                }
            } label: {
                label
            }
            .buttonStyle(.plain)
        } else if let onGoal {
            Button {
                BojiHaptics.tick()
                onGoal()
            } label: {
                label
            }
            .buttonStyle(.plain)
        } else {
            label
        }
    }

    private func porcelainThumbTrack(intake: Double, budget: Double, scale: Double, over: Bool, onTarget: Bool) -> some View {
        let isShown = appeared || reduceMotion || revealToken < 0
        let rawProgress = min(max(intake / max(1, scale), 0), 1)
        let progress = isShown ? rawProgress : 0

        return GeometryReader { geo in
            let w = max(16, geo.size.width)
            let thumbSize: CGFloat = 13
            let budgetRatio = min(max(budget / max(1, scale), 0), 1)
            let budgetX = min(max(thumbSize / 2, w * CGFloat(budgetRatio)), w - 1)
            let fillWidth = intake > 0 && progress > 0 ? max(thumbSize, w * CGFloat(progress)) : 0
            let thumbCenterX = intake > 0 && progress > 0
                ? min(max(thumbSize / 2, fillWidth - thumbSize / 2), w - thumbSize / 2)
                : thumbSize / 2

            let activeGradient: LinearGradient = {
                if over {
                    return LinearGradient(colors: [BojiDietLuminousPalette.calorieStart, BojiDietLuminousPalette.over], startPoint: .leading, endPoint: .trailing)
                }
                if onTarget {
                    return LinearGradient(colors: [BojiSemantic.success.opacity(0.82), BojiSemantic.success], startPoint: .leading, endPoint: .trailing)
                }
                return LinearGradient(colors: [BojiDietLuminousPalette.calorieStart, BojiDietLuminousPalette.calorieEnd], startPoint: .leading, endPoint: .trailing)
            }()

            let ringColor: Color = {
                if intake <= 0 { return BojiColor.textTertiary.opacity(0.45) }
                if over { return BojiDietLuminousPalette.over }
                if onTarget { return BojiSemantic.success }
                return BojiDietLuminousPalette.calorieEnd
            }()

            ZStack(alignment: .leading) {
                // 底轨 + 25% / 50% / 75% 精密微刻度点
                Capsule()
                    .fill(BojiDietLuminousPalette.track)
                    .frame(height: 6)

                // 渐变进度填充（仅响应真实数据变化 rawProgress，避免切页/重排时重播加载动画）
                Capsule()
                    .fill(activeGradient)
                    .frame(width: fillWidth, height: 6)
                    .opacity(fillWidth > 0 ? 1 : 0)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.32), value: rawProgress)

                // 垂直预算基准线
                Capsule()
                    .fill(BojiColor.textPrimary.opacity(over ? 0.68 : 0.36))
                    .frame(width: 1.5, height: 14)
                    .offset(x: budgetX - 0.75)

                // 悬浮白瓷高光游标珠
                Circle()
                    .fill(Color.white)
                    .frame(width: thumbSize, height: thumbSize)
                    .overlay {
                        Circle()
                            .strokeBorder(ringColor, lineWidth: 2.2)
                    }
                    .shadow(color: Color.black.opacity(0.15), radius: 3, x: 0, y: 1.5)
                    .offset(x: thumbCenterX - thumbSize / 2)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.32), value: rawProgress)
            }
            .frame(maxHeight: .infinity)
        }
        .accessibilityHidden(true)
    }

    private func mealSegments(from meals: [Meal]) -> [(name: String, kcal: Double)] {
        var buckets: [String: Double] = [:]
        for meal in meals {
            let cat = BojiMealClock197.category(meal.category)
            buckets[cat, default: 0] += meal.calories
        }
        return Self.mealOrder.map { ($0, buckets[$0] ?? 0) }
    }

    private func goalLabel(_ l: BojiEnergyLedger) -> String {
        switch l.direction {
        case .deficit: return "减脂"
        case .surplus: return "增肌"
        case .maintain: return "维持"
        }
    }
}

// MARK: - 2. 营养素主卡（白瓷单一表面 + 0.5pt 原生发丝三等分表盘 + 4pt 呼吸微轨）

struct BojiNutritionPlate197: View {
    enum Nutrient: CaseIterable { case protein, carbs, fat }
    private static let revealKey = "records.diet.macros"

    let protein: Double
    let carbs: Double
    let fat: Double
    let target: NutritionTarget
    let mealsCount: Int
    var averaged: Bool
    var isToday: Bool
    var calories: Double?
    var calorieGoal: Double?
    var onTap: (Nutrient) -> Void
    /// v18：合并进「今日营养」卡时为 true（不画卡片底、不重复标题行）。
    var embedded: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.bojiPageRevealToken) private var revealToken
    @State private var railShown: [Bool]

    init(
        protein: Double,
        carbs: Double,
        fat: Double,
        target: NutritionTarget,
        mealsCount: Int,
        averaged: Bool = false,
        isToday: Bool = true,
        calories: Double? = nil,
        calorieGoal: Double? = nil,
        embedded: Bool = false,
        onTap: @escaping (Nutrient) -> Void = { _ in }
    ) {
        self.embedded = embedded
        self.protein = protein
        self.carbs = carbs
        self.fat = fat
        self.target = target
        self.mealsCount = mealsCount
        self.averaged = averaged
        self.isToday = isToday
        self.calories = calories
        self.calorieGoal = calorieGoal
        self.onTap = onTap
        let done = BojiRecordsRevealSession.shared.hasRevealed(Self.revealKey)
        _railShown = State(initialValue: [done, done, done])
    }

    private func triggerMacroReveal(replay: Bool) {
        guard !railShown.allSatisfy({ $0 }) else { return }
        if reduceMotion || revealToken < 0 {
            railShown = [true, true, true]
            return
        }
        guard revealToken > 0 else { return }
        if BojiRecordsRevealSession.shared.hasRevealed(Self.revealKey) {
            railShown = [true, true, true]
            return
        }
        BojiRecordsRevealSession.shared.markRevealed(Self.revealKey)
        for i in 0..<3 {
            withAnimation(.easeOut(duration: 0.36).delay(Double(i) * 0.03)) {
                railShown[i] = true
            }
        }
    }

    private var hairline: Color { BojiColor.listDivider }
    private var hairlineHeight: CGFloat { 1 / UIScreen.main.scale }

    static func tone(_ n: Nutrient) -> Color {
        switch n {
        case .protein: return BojiDietLuminousPalette.protein
        case .carbs: return BojiDietLuminousPalette.carbs
        case .fat: return BojiDietLuminousPalette.fat
        }
    }

    private func name(_ n: Nutrient) -> String {
        switch n { case .protein: return "蛋白质"; case .carbs: return "碳水"; case .fat: return "脂肪" }
    }

    private func actual(_ n: Nutrient) -> Double {
        switch n { case .protein: return protein; case .carbs: return carbs; case .fat: return fat }
    }

    private func goal(_ n: Nutrient) -> Double {
        switch n {
        case .protein: return max(1, target.targetProteinGrams)
        case .carbs: return max(1, target.targetCarbsGrams)
        case .fat: return max(1, target.targetFatGrams)
        }
    }

    private func ratio(_ n: Nutrient) -> Double { actual(n) / goal(n) }
    private func status(_ n: Nutrient) -> BojiMacroStatus196 { .init(ratio: ratio(n)) }

    var body: some View {
        BojiDietCardShell198(embedded: embedded, padding: 0) {
            VStack(spacing: 0) {
                if !embedded {
                    // 统一 BojiRecordCardHeader（与记录页所有卡片完全同款字号、字重与图标槽位）
                    BojiRecordCardHeader(
                        title: averaged ? "日均营养素" : "营养素",
                        symbol: "chart.pie.fill",
                        tint: BojiColor.macroProtein
                    ) {
                        Text(mealsCount > 0 ? (averaged ? "近 \(mealsCount) 天日均" : "已记 \(mealsCount) 餐") : "未记录")
                            .font(.system(size: 13).monospacedDigit())
                            .foregroundStyle(BojiColor.textTertiary)
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 14)
                    .padding(.bottom, 11)

                    Rectangle()
                        .fill(hairline)
                        .frame(height: hairlineHeight)
                }

                // 三列等分竖向发丝表盘（零灰框套娃，与热量卡形成横纵韵律对比）
                HStack(spacing: 0) {
                    ForEach(Array(Nutrient.allCases.enumerated()), id: \.element) { idx, nutrient in
                        macroDialColumn(nutrient, index: idx)

                        if idx < Nutrient.allCases.count - 1 {
                            Rectangle()
                                .fill(hairline)
                                .frame(width: hairlineHeight)
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: embedded ? 0 : BojiDS3.Radius.card, style: .continuous))
        .accessibilityElement(children: .contain)
        .onAppear { triggerMacroReveal(replay: false) }
        .bojiOnChange(of: revealToken) { _, _ in triggerMacroReveal(replay: true) }
    }

    private func macroDialColumn(_ n: Nutrient, index: Int) -> some View {
        let act = actual(n)
        let tgt = goal(n)
        let r = ratio(n)
        let clamped = min(max(r, 0), 1)
        let st = status(n)
        let tint = Self.tone(n)
        let isOver = mealsCount > 0 && st == .over
        let isOK = mealsCount > 0 && (st == .ok || abs(tgt - act) <= 3)
        let barColor = isOver ? BojiDietLuminousPalette.over : tint
        let shown = (railShown.indices.contains(index) && railShown[index]) || reduceMotion || revealToken < 0
        // v28: Compute diff from rounded display integers so "140/160g" always matches "还差 20g".
        let diff = Int(tgt.rounded()) - Int(act.rounded())

        let caption: (text: String, color: Color) = {
            if mealsCount <= 0 { return ("—", BojiColor.textTertiary) }
            if isOK { return ("已达标", BojiSemantic.success) }
            if diff < 0 { return ("超出 \(abs(diff))g", BojiDietLuminousPalette.over) }
            return ("还差 \(diff)g", BojiColor.textSecondary)
        }()

        return Button {
            BojiHaptics.selection()
            onTap(n)
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 4) {
                    Text(name(n))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(BojiColor.textSecondary)
                        .lineLimit(1)

                    Spacer(minLength: 2)

                    if isOK || isOver {
                        Circle()
                            .fill(isOver ? BojiDietLuminousPalette.over : BojiSemantic.success)
                            .frame(width: 6, height: 6)
                    }
                }

                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(bojiGrams196(act))
                        .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(mealsCount == 0 ? BojiColor.textTertiary : BojiColor.textPrimary)
                        .contentTransition(.numericText())
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)

                    Text("/\(bojiGrams196(tgt))g")
                        .font(.system(size: 11.5, weight: .regular).monospacedDigit())
                        .foregroundStyle(BojiColor.textTertiary)
                        .lineLimit(1)
                }

                GeometryReader { geo in
                    let w = geo.size.width
                    let fillWidth = (shown && clamped > 0 && w > 0) ? max(5, w * CGFloat(clamped)) : 0
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(BojiDietLuminousPalette.track)
                        Capsule()
                            .fill(barColor)
                            .frame(width: fillWidth)
                            .opacity(fillWidth > 0 ? 1 : 0)
                    }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.32), value: clamped)
                .frame(height: 4.5)
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 15)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(BojiDietCellPressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name(n))，已吃 \(bojiGrams196(act)) 克，目标 \(bojiGrams196(tgt)) 克，\(caption.text)")
        .accessibilityAddTraits(.isButton)
    }
}

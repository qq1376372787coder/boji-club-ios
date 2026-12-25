import SwiftUI

// MARK: - 共享视觉组件：液态水波 & 24 小时进食表盘

/// 平滑液态水波路径（用于饮水正方形卡底景 & 饮水详情液态水球）。
struct BojiLiquidWaveShape: Shape {
    var fillRatio: Double
    var phase: Double

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(fillRatio, phase) }
        set {
            fillRatio = newValue.first
            phase = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        guard rect.width > 0, rect.height > 0, fillRatio > 0.002 else { return Path() }
        let clamped = min(1.0, max(0.0, fillRatio))
        // 顶部留轻微呼吸空间，即使 100% 仍保留柔和液面波动感
        let surfaceY = rect.height * (1.0 - (0.10 + clamped * 0.84))
        let amplitude = min(5.5, max(2.2, rect.height * 0.032)) * (clamped >= 0.99 ? 0.65 : 1.0)
        var path = Path()
        path.move(to: CGPoint(x: 0, y: rect.height))
        path.addLine(to: CGPoint(x: 0, y: surfaceY))
        let steps = max(16, Int(rect.width / 8))
        for i in 0...steps {
            let x = CGFloat(i) / CGFloat(steps) * rect.width
            let progress = Double(i) / Double(steps)
            let y = surfaceY + CGFloat(sin(progress * .pi * 2.0 + phase)) * amplitude
            path.addLine(to: CGPoint(x: x, y: y))
        }
        path.addLine(to: CGPoint(x: rect.width, y: rect.height))
        path.closeSubpath()
        return path
    }
}

/// 24 小时进食/空腹环形表盘（00:00 在正上方，顺时针 24 小时，支持跨夜双段弧 + 当前时刻亮光点）。
struct Boji24HourDialRing: View {
    let slot: EatingSlot218?
    let paused: Bool
    let now: Date?
    let accent: Color
    var lineWidth: CGFloat = 7
    var centerTitle: String
    var centerSubtitle: String? = nil
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let radius = max(1, (side - lineWidth) / 2.0)

            ZStack {
                // 24h 底环（未启用时用柔和虚线）
                if slot != nil {
                    Circle()
                        .stroke(
                            BojiColor.textPrimary.opacity(scheme == .dark ? 0.14 : 0.09),
                            lineWidth: lineWidth
                        )
                } else {
                    Circle()
                        .stroke(
                            BojiColor.textPrimary.opacity(scheme == .dark ? 0.18 : 0.12),
                            style: StrokeStyle(lineWidth: max(2, lineWidth - 3), lineCap: .round, dash: [4, 5])
                        )
                }

                // 0 / 6 / 12 / 18 极简刻度点
                ForEach(0..<4, id: \.self) { idx in
                    let angle = Double(idx) * (.pi / 2.0) - (.pi / 2.0)
                    Circle()
                        .fill(BojiColor.textTertiary.opacity(scheme == .dark ? 0.45 : 0.35))
                        .frame(width: 2.5, height: 2.5)
                        .offset(
                            x: CGFloat(cos(angle)) * (radius - lineWidth * 0.85),
                            y: CGFloat(sin(angle)) * (radius - lineWidth * 0.85)
                        )
                }

                // 进食窗口高亮弧段
                if let slot, slot.valid {
                    let startFrac = Double(slot.start) / 1440.0
                    let endFrac = Double(slot.end) / 1440.0
                    let arcTint = paused ? BojiSemantic.warning.opacity(0.55) : accent

                    if endFrac > startFrac {
                        Circle()
                            .trim(from: startFrac, to: endFrac)
                            .stroke(
                                LinearGradient(colors: [arcTint.opacity(0.70), arcTint], startPoint: .topLeading, endPoint: .bottomTrailing),
                                style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                            )
                            .rotationEffect(.degrees(-90))
                    } else {
                        Circle()
                            .trim(from: startFrac, to: 1.0)
                            .stroke(arcTint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Circle()
                            .trim(from: 0.0, to: endFrac)
                            .stroke(arcTint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                }

                // 当前时刻亮光点
                if let now, slot != nil, !paused {
                    let minute = Double(DietClock218.minute(now))
                    let angle = (minute / 1440.0) * .pi * 2.0 - (.pi / 2.0)
                    let dotX = CGFloat(cos(angle)) * radius
                    let dotY = CGFloat(sin(angle)) * radius
                    Circle()
                        .fill(BojiColor.cardSurface)
                        .frame(width: lineWidth + 3.5, height: lineWidth + 3.5)
                        .overlay(
                            Circle()
                                .fill(accent)
                                .frame(width: max(4, lineWidth - 1), height: max(4, lineWidth - 1))
                        )
                        .shadow(color: accent.opacity(0.45), radius: 3, x: 0, y: 0)
                        .offset(x: dotX, y: dotY)
                }

                // 中心文字
                VStack(spacing: 1) {
                    Text(centerTitle)
                        .font(.system(size: side >= 84 ? 17 : 15, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(BojiColor.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                    if let centerSubtitle, !centerSubtitle.isEmpty {
                        Text(centerSubtitle)
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .foregroundStyle(BojiColor.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                }
                .padding(.horizontal, lineWidth + 4)
            }
            .frame(width: side, height: side)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

// MARK: - 饮食页独立卡片入口：饮水卡（可独立排序）/ 饮食计划卡（可独立排序）/ 周月趋势卡 / 兼容包装

private enum DietSheet218: String, Identifiable {
    case waterDay, waterSettings, planSettings, history
    var id: String { rawValue }
}

private struct DietSheetHost218: ViewModifier {
    let date: Date
    let owner: Int
    @Binding var sheet: DietSheet218?
    @EnvironmentObject private var store: AppStore

    func body(content: Content) -> some View {
        content
            .sheet(item: $sheet) { page in
                NavigationStack {
                    Group {
                        switch page {
                        case .waterDay:
                            WaterDay218(owner: owner, date: date)
                        case .waterSettings:
                            WaterSettings218(owner: owner, days: store.state.days)
                        case .planSettings:
                            DietPlanSettings218(owner: owner, days: store.state.days)
                        case .history:
                            DietHistory218(owner: owner, date: date)
                        }
                    }
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(page == .planSettings || page == .waterSettings ? "取消" : "关闭") { sheet = nil }
                        }
                    }
                }
                .environmentObject(store)
                .environment(\.clubEmbeddedNavigation132, false)
                .environment(\.clubPushed132, false)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }
            .bojiOnChange(of: store.editingAccountID) { _, id in
                if owner != id { sheet = nil }
            }
    }
}

/// 独立「今日饮水」卡片（记录-饮食页可独立拖拽排序、显隐，与饮食计划卡解耦）。
struct DietWaterCard218: View {
    let date: Date
    let owner: Int
    var schedule: DietSchedule218? = nil
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var waterHealth = WaterHealth218.shared
    @State private var sheet: DietSheet218?
    @State private var displayDay = ClubDates.key(Date())

    private var isToday: Bool {
        displayDay == ClubDates.key(date) && ClubDates.calendar.isDateInToday(date)
    }

    var body: some View {
        let resolved = schedule ?? DietSchedule218(store.state.days)
        let plan = resolved.plan(date)
        let data = store.log(for: date).diet218 ?? DietDay218()

        Group {
            if plan.showWater {
                BojiWaterSquareCard(
                    date: date,
                    owner: owner,
                    isToday: isToday,
                    plan: plan,
                    data: data,
                    external: waterHealth.amount(date, id: owner),
                    onOpenDetail: { sheet = .waterDay },
                    onOpenSettings: { sheet = .waterSettings }
                )
            } else {
                Button {
                    BojiHaptics.selection()
                    restoreWaterCard()
                } label: {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 6) {
                            Image(systemName: "drop.fill")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(BojiColor.timerAccent)
                            Text("饮水")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(BojiColor.textPrimary)
                            Spacer(minLength: 4)
                        }
                        Spacer(minLength: 4)
                        Text("饮水卡片已关闭")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(BojiColor.textSecondary)
                        Text("轻点恢复今日饮水记录")
                            .font(.system(size: 11))
                            .foregroundStyle(BojiColor.textTertiary)
                        Spacer(minLength: 4)
                        Text("恢复显示")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(BojiColor.timerAccent)
                            .frame(maxWidth: .infinity, minHeight: 34)
                            .background(BojiColor.timerAccent.opacity(0.12), in: Capsule())
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, minHeight: 176, maxHeight: 184, alignment: .topLeading)
                    .bojiDS3Card()
                }
                .buttonStyle(.bojiTap)
            }
        }
        .modifier(DietSheetHost218(date: date, owner: owner, sheet: $sheet))
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            displayDay = ClubDates.key(Date())
        }
    }

    private func restoreWaterCard() {
        let today = ClubDates.key(Date())
        let latest = store.state.days
            .filter { $0.key <= today && $0.value.diet218?.plan != nil }
            .max { $0.key < $1.key }?.value.diet218?.plan
        var draft = (latest?.valid == true ? latest : nil) ?? DietPlan218()
        draft.showWater = true
        if store.saveDietPlan218(draft, owner: owner, original: latest?.revision, day: today) {
            BojiHaptics.success()
        }
    }
}

/// 独立「饮食计划」卡片（记录-饮食页可独立拖拽排序、显隐，与饮水卡解耦）。
struct DietPlanCard218: View {
    let date: Date
    let owner: Int
    var schedule: DietSchedule218? = nil
    @EnvironmentObject private var store: AppStore
    @State private var sheet: DietSheet218?
    @State private var displayDay = ClubDates.key(Date())

    private var isToday: Bool {
        displayDay == ClubDates.key(date) && ClubDates.calendar.isDateInToday(date)
    }

    var body: some View {
        let resolved = schedule ?? DietSchedule218(store.state.days)
        let plan = resolved.plan(date)
        let activeSlot = resolved.slot(date)

        BojiDietPlanSquareCard(
            date: date,
            isToday: isToday,
            plan: plan,
            slot: activeSlot,
            schedule: resolved,
            onOpenPlan: { sheet = isToday ? .planSettings : .history }
        )
        .modifier(DietSheetHost218(date: date, owner: owner, sheet: $sheet))
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            displayDay = ClubDates.key(Date())
        }
    }
}

/// 周 / 月视图聚合「饮水与计划趋势」卡片。
struct DietTrendCard218: View {
    let date: Date
    let owner: Int
    let range: BojiTimeScope.DateRange
    var schedule: DietSchedule218? = nil
    @EnvironmentObject private var store: AppStore
    @State private var sheet: DietSheet218?

    var body: some View {
        let resolved = schedule ?? DietSchedule218(store.state.days)
        VStack(alignment: .leading, spacing: 14) {
            BojiRecordCardHeader(
                title: "饮水与计划趋势",
                symbol: "drop.fill",
                tint: BojiColor.timerAccent
            ) {
                HStack(spacing: 6) {
                    Button {
                        BojiHaptics.tick()
                        sheet = .history
                    } label: {
                        Image(systemName: "chart.bar")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(BojiColor.textSecondary)
                            .frame(width: 34, height: 34)
                            .background(BojiColor.subtleSurface, in: Circle())
                    }
                    .buttonStyle(.bojiTap)
                    .accessibilityLabel("饮水趋势和计划历史")

                    Button {
                        BojiHaptics.tick()
                        sheet = .waterSettings
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(BojiColor.textSecondary)
                            .frame(width: 34, height: 34)
                            .background(BojiColor.subtleSurface, in: Circle())
                    }
                    .buttonStyle(.bojiTap)
                    .accessibilityLabel("饮水设置")
                }
            }
            DietTrend218(dates: range.dates, schedule: resolved)
        }
        .padding(18)
        .bojiDS3Card()
        .modifier(DietSheetHost218(date: date, owner: owner, sheet: $sheet))
    }
}

/// 兼容组合视图（保留旧调用方如测试路由页直接渲染双卡或趋势）。
struct DietPanel218: View {
    let date: Date
    let owner: Int
    let range: BojiTimeScope.DateRange?
    @EnvironmentObject private var store: AppStore

    var body: some View {
        let schedule = DietSchedule218(store.state.days)
        if let range {
            DietTrendCard218(date: date, owner: owner, range: range, schedule: schedule)
        } else {
            HStack(spacing: 10) {
                DietWaterCard218(date: date, owner: owner, schedule: schedule)
                DietPlanCard218(date: date, owner: owner, schedule: schedule)
            }
        }
    }
}

// MARK: - 左正方形卡：饮水（动态液态水位 + 一键记水 + 快捷切杯量菜单）

private struct BojiWaterSquareCard: View {
    let date: Date
    let owner: Int
    let isToday: Bool
    let plan: DietPlan218
    let data: DietDay218
    let external: Int
    let onOpenDetail: () -> Void
    let onOpenSettings: () -> Void

    @EnvironmentObject private var store: AppStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lastTap = Date.distantPast
    @State private var wavePhase: Double = 0
    @State private var recentLoggedMl: Int? = nil
    @State private var recentGoalHit = false
    @State private var buttonPulse = false
    @State private var feedbackTask: Task<Void, Never>?

    private static let quickCups: [(ml: Int, title: String, symbol: String)] = [
        (150, "一小口 150 ml", "drop"),
        (250, "标准杯 250 ml", "drop.fill"),
        (350, "大水杯 350 ml", "drop.circle"),
        (500, "运动瓶 500 ml", "drop.circle.fill")
    ]

    var body: some View {
        let goal = plan.goal
        let reached = goal > 0 && data.total >= goal
        let accent = (recentGoalHit || reached) ? BojiColor.emerald : BojiColor.timerAccent
        let ratio = goal > 0
            ? min(1.0, max(0.0, Double(data.total) / Double(goal)))
            : min(1.0, max(0.0, Double(data.total) / 2000.0))
        let pct = goal > 0 ? Int((min(1.0, Double(data.total) / Double(goal)) * 100).rounded()) : 0
        let cardShape = RoundedRectangle(cornerRadius: 27, style: .continuous)

        ZStack(alignment: .bottom) {
            // 动态液态水位背景（随今日饮水进度平滑涨落）
            if data.total > 0 {
                BojiLiquidWaveShape(fillRatio: ratio, phase: wavePhase)
                    .fill(
                        LinearGradient(
                            colors: [
                                accent.opacity(scheme == .dark ? 0.24 : 0.14),
                                accent.opacity(scheme == .dark ? 0.10 : 0.05)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .animation(reduceMotion ? nil : .spring(response: 0.65, dampingFraction: 0.78), value: ratio)
                    .allowsHitTesting(false)
            }

            VStack(alignment: .leading, spacing: 0) {
                // 顶部：水滴标题 + 达标百分比（点击整片空白进饮水明细）
                Button {
                    BojiHaptics.tick()
                    onOpenDetail()
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Image(systemName: "drop.fill")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(accent)
                            Text("饮水")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(BojiColor.textPrimary)
                            Spacer(minLength: 4)
                            if reached {
                                HStack(spacing: 2) {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 11, weight: .bold))
                                    Text("达标")
                                        .font(.system(size: 11, weight: .semibold))
                                }
                                .foregroundStyle(BojiColor.emerald)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(BojiColor.emerald.opacity(scheme == .dark ? 0.20 : 0.13), in: Capsule())
                            } else if goal > 0 {
                                Text("\(pct)%")
                                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(BojiColor.textSecondary)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(BojiColor.subtleSurface, in: Capsule())
                            } else if data.live.count > 0 {
                                Text("\(data.live.count) 杯")
                                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(BojiColor.textSecondary)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(BojiColor.subtleSurface, in: Capsule())
                            }
                        }

                        Spacer(minLength: 4)

                        // 中央大数字
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(alignment: .firstTextBaseline, spacing: 3) {
                                Text("\(data.total)")
                                    .font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(BojiColor.textPrimary)
                                    .contentTransition(.numericText())
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                                Text("ml")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(BojiColor.textSecondary)
                            }
                            if external > 0 {
                                Text("健康 +\(external) ml")
                                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                                    .foregroundStyle(BojiColor.textTertiary)
                                    .lineLimit(1)
                            } else if goal > 0 {
                                Text(reached ? "目标 \(goal) ml 已达成" : "目标 \(goal) ml")
                                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                                    .foregroundStyle(BojiColor.textSecondary)
                                    .lineLimit(1)
                            } else {
                                Text("轻点查看明细与目标")
                                    .font(.system(size: 11))
                                    .foregroundStyle(BojiColor.textTertiary)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("water-details218")

                Spacer(minLength: 10)

                // 底部：一键记水液态玻璃胶囊 + 切换杯量菜单
                HStack(spacing: 6) {
                    if !ClubDates.isFuture(date) {
                        Button {
                            guard isToday, ClubDates.calendar.isDateInToday(date) else {
                                BojiHaptics.tick()
                                onOpenDetail()
                                return
                            }
                            logCup(ml: plan.cup, rememberDefault: false)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: recentLoggedMl != nil ? "checkmark" : (isToday ? "plus" : "drop.fill"))
                                    .font(.system(size: 11, weight: .bold))
                                if let ml = recentLoggedMl {
                                    Text(recentGoalHit ? "已达标" : "+\(ml)")
                                        .font(.system(size: 13, weight: .bold).monospacedDigit())
                                        .contentTransition(.numericText())
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                } else {
                                    Text(isToday ? "\(plan.cup) ml" : "补记")
                                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                                        .contentTransition(.numericText())
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                }
                            }
                            .foregroundStyle(reached ? BojiColor.emerald : BojiColor.timerAccent)
                            .frame(maxWidth: .infinity, minHeight: 34)
                            .background((reached ? BojiColor.emerald : BojiColor.timerAccentSoft).opacity(scheme == .dark ? 0.20 : 0.13), in: Capsule())
                            .overlay(
                                Capsule()
                                    .strokeBorder((reached ? BojiColor.emerald : BojiColor.timerAccent).opacity(0.24), lineWidth: 0.7)
                                    .allowsHitTesting(false)
                            )
                            .scaleEffect(buttonPulse ? 1.05 : 1.0)
                        }
                        .buttonStyle(.bojiTap)
                        .accessibilityIdentifier("water-add218")
                    }

                    Menu {
                        if isToday && !ClubDates.isFuture(date) {
                            Section("快速记一杯（并设为默认）") {
                                ForEach(Self.quickCups, id: \.ml) { item in
                                    Button {
                                        logCup(ml: item.ml, rememberDefault: true)
                                    } label: {
                                        if plan.cup == item.ml {
                                            Label(item.title + "（当前）", systemImage: "checkmark")
                                        } else {
                                            Label(item.title, systemImage: item.symbol)
                                        }
                                    }
                                }
                            }
                            Divider()
                        }
                        Button {
                            BojiHaptics.tick()
                            onOpenDetail()
                        } label: {
                            Label("今日饮水明细", systemImage: "list.bullet.rectangle")
                        }
                        Button {
                            BojiHaptics.tick()
                            onOpenSettings()
                        } label: {
                            Label("饮水目标与设置", systemImage: "slider.horizontal.3")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(BojiColor.textSecondary)
                            .frame(width: 34, height: 34)
                            .background(BojiColor.subtleSurface, in: Circle())
                    }
                    .accessibilityLabel("切换杯量与饮水设置")
                }
            }
            .padding(14)
        }
        .frame(maxWidth: .infinity, minHeight: 176, maxHeight: 184)
        .background(BojiColor.cardSurface, in: cardShape)
        .clipShape(cardShape)
        .overlay(
            cardShape
                .strokeBorder(
                    reached ? BojiColor.emerald.opacity(0.28) : BojiColor.outline.opacity(scheme == .dark ? 0.45 : 0.35),
                    lineWidth: 0.7
                )
                .allowsHitTesting(false)
        )
        .onDisappear {
            feedbackTask?.cancel()
            feedbackTask = nil
        }
    }

    private func logCup(ml: Int, rememberDefault: Bool) {
        let now = Date()
        guard abs(now.timeIntervalSince(lastTap)) > 0.38 else { return }
        lastTap = now
        let previousTotal = data.total
        let cup = Water218(ml: ml, time: now)
        guard store.recordWater218(cup, on: date, owner: owner) else {
            BojiToastCenter.shared.show(store.message ?? "记录饮水失败，请重试", kind: .warning)
            return
        }
        if rememberDefault && ml != plan.cup {
            _ = store.updateDefaultWaterCup218(ml, owner: owner)
        }
        let newTotal = store.log(for: date).diet218?.total ?? (previousTotal + ml)
        let justReached = plan.goal > 0 && previousTotal < plan.goal && newTotal >= plan.goal
        BojiHaptics.waterDrop(reachedGoal: justReached)

        feedbackTask?.cancel()
        withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.58)) {
            recentLoggedMl = ml
            recentGoalHit = justReached
            buttonPulse = !reduceMotion
        }
        if !reduceMotion {
            withAnimation(.easeInOut(duration: 0.9)) {
                wavePhase += .pi * 1.4
            }
        }
        feedbackTask = Task { @MainActor in
            if !reduceMotion {
                try? await Task.sleep(for: .milliseconds(210))
                guard !Task.isCancelled else { return }
                withAnimation(.spring(response: 0.30, dampingFraction: 0.72)) {
                    buttonPulse = false
                }
            }
            try? await Task.sleep(for: .milliseconds(850))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
                recentLoggedMl = nil
                recentGoalHit = false
            }
        }

        let targetText = plan.goal > 0 ? "今日 \(newTotal) / \(plan.goal) ml" : "今日共 \(newTotal) ml"
        let day = date
        let accountOwner = owner
        BojiToastCenter.shared.show(
            justReached ? "饮水达标！+\(ml) ml" : "已记饮水 +\(ml) ml",
            detail: rememberDefault && ml != plan.cup ? "\(targetText)，默认已切至 \(ml) ml" : targetText,
            kind: .success,
            duration: 3.0,
            actionTitle: "撤销",
            action: { [weak store] in
                Task { @MainActor in
                    guard let store else { return }
                    var removed = cup
                    removed.deleted = true
                    if store.recordWater218(removed, on: day, owner: accountOwner, replacing: cup) {
                        BojiHaptics.selection()
                    }
                }
            }
        )
    }
}

// MARK: - 右正方形卡：饮食计划（24 小时直观表盘环）

private struct BojiDietPlanSquareCard: View {
    let date: Date
    let isToday: Bool
    let plan: DietPlan218
    let slot: EatingSlot218?
    let schedule: DietSchedule218
    let onOpenPlan: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let cardShape = RoundedRectangle(cornerRadius: 27, style: .continuous)

        Button {
            BojiHaptics.tick()
            onOpenPlan()
        } label: {
            Group {
                if let slot, isToday {
                    let intervals = schedule.intervals(from: date, through: 2)
                    TimelineView(.periodic(from: Date(), by: 60)) { context in
                        let prog = DietClock218.windowProgress(intervals, now: context.date)
                        let tint = prog.isInside ? BojiColor.macroProtein : BojiColor.aiViolet
                        cardBody(
                            statusText: prog.stateLabel,
                            statusTint: tint,
                            dialSlot: slot,
                            dialPaused: false,
                            dialNow: context.date,
                            dialTitle: slot.ratioTag ?? "计划",
                            dialSubtitle: shortCountdown(prog.remainingMinutes),
                            footerText: slot.label,
                            showCTA: false
                        )
                    }
                } else if let slot {
                    cardBody(
                        statusText: "当日",
                        statusTint: BojiColor.textSecondary,
                        dialSlot: slot,
                        dialPaused: false,
                        dialNow: nil,
                        dialTitle: slot.ratioTag ?? "计划",
                        dialSubtitle: "\(slot.durationMinutes / 60)h 窗",
                        footerText: slot.label,
                        showCTA: false
                    )
                } else if plan.enabled && plan.paused {
                    cardBody(
                        statusText: "已暂停",
                        statusTint: BojiSemantic.warning,
                        dialSlot: plan.normal,
                        dialPaused: true,
                        dialNow: nil,
                        dialTitle: plan.normal.ratioTag ?? "暂停",
                        dialSubtitle: "已暂停",
                        footerText: "点击恢复窗口",
                        showCTA: false
                    )
                } else {
                    cardBody(
                        statusText: "自由",
                        statusTint: BojiColor.timerAccent,
                        dialSlot: nil,
                        dialPaused: false,
                        dialNow: nil,
                        dialTitle: "自由",
                        dialSubtitle: "不限时段",
                        footerText: isToday ? "开启计划" : "自由饮食",
                        showCTA: isToday
                    )
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 176, maxHeight: 184)
            .background(BojiColor.cardSurface, in: cardShape)
            .clipShape(cardShape)
            .overlay(
                cardShape
                    .strokeBorder(BojiColor.outline.opacity(scheme == .dark ? 0.45 : 0.35), lineWidth: 0.7)
                    .allowsHitTesting(false)
            )
            .contentShape(cardShape)
        }
        .buttonStyle(.bojiTap)
        .accessibilityIdentifier("diet-window218")
    }

    private func cardBody(
        statusText: String,
        statusTint: Color,
        dialSlot: EatingSlot218?,
        dialPaused: Bool,
        dialNow: Date?,
        dialTitle: String,
        dialSubtitle: String?,
        footerText: String,
        showCTA: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                Image(systemName: "timer")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(statusTint)
                Text("饮食计划")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 4)
                Text(statusText)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(statusTint)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(statusTint.opacity(scheme == .dark ? 0.18 : 0.12), in: Capsule())
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            HStack {
                Spacer(minLength: 0)
                Boji24HourDialRing(
                    slot: dialSlot,
                    paused: dialPaused,
                    now: dialNow,
                    accent: statusTint,
                    lineWidth: 7,
                    centerTitle: dialTitle,
                    centerSubtitle: dialSubtitle
                )
                .frame(width: 78, height: 78)
                Spacer(minLength: 0)
            }

            Spacer(minLength: 6)

            if showCTA {
                HStack(spacing: 4) {
                    Text(footerText)
                        .font(.system(size: 13, weight: .semibold))
                    Image(systemName: "arrow.right")
                        .font(.system(size: 11, weight: .bold))
                }
                .foregroundStyle(BojiColor.timerAccent)
                .frame(maxWidth: .infinity, minHeight: 34)
                .background(BojiColor.timerAccent.opacity(scheme == .dark ? 0.20 : 0.11), in: Capsule())
                .overlay(Capsule().strokeBorder(BojiColor.timerAccent.opacity(0.32), lineWidth: 0.7))
            } else {
                HStack(spacing: 4) {
                    Text(footerText)
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .foregroundStyle(dialPaused ? BojiSemantic.warning : BojiColor.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                    Spacer(minLength: 2)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(BojiColor.textTertiary)
                }
                .frame(minHeight: 34)
            }
        }
    }

    private func shortCountdown(_ minutes: Int) -> String {
        guard minutes > 0 else { return "" }
        let h = minutes / 60
        let m = minutes % 60
        if h > 0 && m > 0 { return "剩\(h)h\(m)m" }
        if h > 0 { return "剩\(h)小时" }
        return "剩\(m)分"
    }
}

// MARK: - 专属「饮水」详情与一键记水中心（点击左卡进入）

struct WaterDay218: View {
    let owner: Int
    let date: Date
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var health = WaterHealth218.shared
    @State private var editing: Water218?
    @State private var showCustomForm = false
    @State private var amount = ""
    @State private var time = Date()
    @State private var error: String?
    @State private var pending: Water218?
    @State private var recentUndo: Water218?
    @State private var wavePhase: Double = 0
    @State private var initialized = false
    @State private var lastSave = Date.distantPast
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var data: DietDay218 { store.log(for: date).diet218 ?? DietDay218() }
    private var plan: DietPlan218 { DietSchedule218(store.state.days).plan(date) }
    private var isToday: Bool { ClubDates.calendar.isDateInToday(date) && !ClubDates.isFuture(date) }

    private static let cupOptions: [(ml: Int, name: String, fill: Double)] = [
        (150, "一小口", 0.30),
        (250, "标准杯", 0.52),
        (350, "大水杯", 0.74),
        (500, "运动瓶", 0.94)
    ]

    var body: some View {
        let external = health.amount(date, id: owner)
        let goal = plan.goal
        let reached = goal > 0 && data.total >= goal
        let accent = reached ? BojiColor.emerald : BojiColor.timerAccent
        let progress = goal > 0
            ? min(1.0, max(0.0, Double(data.total) / Double(goal)))
            : min(1.0, max(0.0, Double(data.total) / 2000.0))

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // 1. 液态水球总览卡（Boji 液态玻璃风格）
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 18) {
                        ZStack {
                            Circle()
                                .fill(accent.opacity(scheme == .dark ? 0.14 : 0.08))
                            BojiLiquidWaveShape(fillRatio: data.total > 0 ? progress : 0, phase: wavePhase)
                                .fill(
                                    LinearGradient(
                                        colors: [
                                            accent.opacity(scheme == .dark ? 0.46 : 0.34),
                                            accent.opacity(scheme == .dark ? 0.20 : 0.14)
                                        ],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                .clipShape(Circle())
                                .animation(reduceMotion ? nil : .spring(response: 0.65, dampingFraction: 0.78), value: progress)
                            Circle()
                                .strokeBorder(accent.opacity(0.32), lineWidth: 1.5)
                            Circle()
                                .fill(BojiColor.cardSurface.opacity(scheme == .dark ? 0.56 : 0.78))
                                .frame(width: 58, height: 58)
                                .allowsHitTesting(false)
                            VStack(spacing: 2) {
                                Image(systemName: reached ? "checkmark" : "drop.fill")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(accent)
                                Text(goal > 0 ? "\(Int((progress * 100).rounded()))%" : "\(data.live.count) 杯")
                                    .font(.system(size: 17, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(BojiColor.textPrimary)
                                    .contentTransition(.numericText())
                            }
                        }
                        .frame(width: 92, height: 92)

                        VStack(alignment: .leading, spacing: 6) {
                            Text(isToday ? "今日已饮水" : ClubDates.label(date) + "饮水")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(BojiColor.textSecondary)
                            HStack(alignment: .firstTextBaseline, spacing: 4) {
                                Text("\(data.total)")
                                    .font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(BojiColor.textPrimary)
                                    .contentTransition(.numericText())
                                Text("ml")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(BojiColor.textSecondary)
                            }
                            if goal > 0 {
                                let remaining = max(0, goal - data.total)
                                let cupsLeft = max(1, Int(ceil(Double(remaining) / Double(max(1, plan.cup)))))
                                Text(reached ? "已达成每日目标 \(goal) ml" : "距目标还差 \(remaining) ml（约 \(cupsLeft) 杯）")
                                    .font(.system(size: 13).monospacedDigit())
                                    .foregroundStyle(reached ? BojiColor.emerald : BojiColor.textSecondary)
                            } else {
                                Text("已记 \(data.live.count) 杯，点右上角可设每日目标")
                                    .font(.system(size: 13))
                                    .foregroundStyle(BojiColor.textSecondary)
                            }
                        }
                        Spacer(minLength: 0)
                    }

                    if external > 0 {
                        HStack(spacing: 8) {
                            Image(systemName: "heart.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(BojiColor.heartPulse)
                            Text("Apple 健康其他来源：\(external) ml（单列参考，不重复计入）")
                                .font(.system(size: 13).monospacedDigit())
                                .foregroundStyle(BojiColor.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(BojiColor.inputSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                }
                .padding(18)
                .bojiDS3Card()

                // 2. 一键即记水杯格（点一下直接入账，不再多点确认！）
                if !ClubDates.isFuture(date) {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Text(editing == nil ? "点一下立刻记一杯" : "修改这一杯")
                                .font(.system(size: 17, weight: .bold))
                                .foregroundStyle(BojiColor.textPrimary)
                            Spacer()
                            if editing != nil {
                                Button("取消修改") {
                                    BojiHaptics.selection()
                                    reset()
                                }
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(BojiColor.textSecondary)
                            } else {
                                Button {
                                    BojiHaptics.selection()
                                    withAnimation(.bojiSnappy) { showCustomForm.toggle() }
                                } label: {
                                    Text(showCustomForm ? "收起自定义" : "自定义 / 改时间")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(BojiColor.timerAccent)
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        if editing == nil {
                            HStack(spacing: 8) {
                                ForEach(Self.cupOptions, id: \.ml) { item in
                                    Button {
                                        quickCommit(ml: item.ml)
                                    } label: {
                                        VStack(spacing: 6) {
                                            // 直观水位比例小水杯
                                            ZStack(alignment: .bottom) {
                                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                    .fill(BojiColor.timerAccent.opacity(scheme == .dark ? 0.12 : 0.08))
                                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                    .fill(
                                                        LinearGradient(
                                                            colors: [BojiColor.timerAccent.opacity(0.65), BojiColor.timerAccent.opacity(0.35)],
                                                            startPoint: .top,
                                                            endPoint: .bottom
                                                        )
                                                    )
                                                    .frame(height: 28 * item.fill)
                                            }
                                            .frame(width: 24, height: 28)
                                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                    .strokeBorder(BojiColor.timerAccent.opacity(0.35), lineWidth: 1)
                                            )

                                            Text("\(item.ml)")
                                                .font(.system(size: 15, weight: .bold, design: .rounded).monospacedDigit())
                                                .foregroundStyle(BojiColor.textPrimary)
                                            Text(item.name)
                                                .font(.system(size: 11, weight: .medium))
                                                .foregroundStyle(BojiColor.textSecondary)
                                        }
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 12)
                                        .bojiControlGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous), interactive: true)
                                    }
                                    .buttonStyle(.bojiTap)
                                }
                            }
                            .clubGlassGroup(spacing: 8)
                        }

                        if let undoEntry = recentUndo, data.live.contains(undoEntry), editing == nil {
                            HStack(spacing: 8) {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 13))
                                    .foregroundStyle(BojiColor.emerald)
                                Text("已记入 +\(undoEntry.ml) ml")
                                    .font(.system(size: 13, weight: .medium).monospacedDigit())
                                    .foregroundStyle(BojiColor.textSecondary)
                                Spacer()
                                Button {
                                    var removed = undoEntry
                                    removed.deleted = true
                                    if store.recordWater218(removed, on: date, owner: owner, replacing: undoEntry) {
                                        recentUndo = nil
                                        BojiHaptics.selection()
                                    }
                                } label: {
                                    Text("撤销")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(BojiColor.timerAccent)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 4)
                                        .background(BojiColor.timerAccent.opacity(0.12), in: Capsule())
                                }
                                .buttonStyle(.bojiTap)
                            }
                            .transition(.opacity)
                        }

                        if editing != nil || showCustomForm {
                            VStack(alignment: .leading, spacing: 12) {
                                HStack(spacing: 10) {
                                    HStack(spacing: 6) {
                                        TextField("自定义水量", text: $amount)
                                            .keyboardType(.numberPad)
                                            .font(.system(size: 17, weight: .semibold).monospacedDigit())
                                            .accessibilityIdentifier("water-ml218")
                                        Text("ml")
                                            .font(.system(size: 15, weight: .medium))
                                            .foregroundStyle(BojiColor.textTertiary)
                                    }
                                    .padding(.horizontal, 14)
                                    .frame(height: 46)
                                    .background(BojiColor.inputSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                                    DatePicker("饮水时间", selection: $time, displayedComponents: .hourAndMinute)
                                        .labelsHidden()
                                        .frame(height: 46)
                                }

                                if let error {
                                    Text(error)
                                        .font(.system(size: 13))
                                        .foregroundStyle(BojiSemantic.danger)
                                }

                                Button {
                                    commit()
                                } label: {
                                    Text(editing != nil ? "保存修改" : "记入 " + ClubDates.label(date))
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(BojiColor.invertedInk)
                                        .frame(maxWidth: .infinity, minHeight: 46)
                                        .background(BojiColor.textPrimary, in: Capsule())
                                }
                                .buttonStyle(.bojiTap)
                                .accessibilityIdentifier("water-confirm218")
                            }
                            .transition(.opacity)
                        }
                    }
                    .padding(18)
                    .bojiDS3Card()
                }

                // 3. 当日饮水明细
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("饮水记录")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(BojiColor.textPrimary)
                        Spacer()
                        Text("\(data.live.count) 次")
                            .font(.system(size: 13, weight: .medium).monospacedDigit())
                            .foregroundStyle(BojiColor.textTertiary)
                    }

                    if data.live.isEmpty {
                        HStack(spacing: 10) {
                            Image(systemName: "drop")
                                .font(.system(size: 15))
                                .foregroundStyle(BojiColor.textTertiary)
                            Text("当天还没有饮水记录，点上方水杯即可记入")
                                .font(.system(size: 15))
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                        .padding(.vertical, 8)
                    } else {
                        let sorted = data.live.sorted { $0.time > $1.time }
                        VStack(spacing: 0) {
                            ForEach(Array(sorted.enumerated()), id: \.element.id) { index, cup in
                                HStack(spacing: 12) {
                                    Circle()
                                        .fill(BojiColor.timerAccent)
                                        .frame(width: 7, height: 7)
                                    Button {
                                        BojiHaptics.selection()
                                        withAnimation(.bojiSnappy) {
                                            editing = cup
                                            showCustomForm = true
                                            amount = String(cup.ml)
                                            var cal = ClubDates.calendar
                                            cal.timeZone = TimeZone(identifier: cup.zone) ?? .current
                                            time = DietClock218.time(DietClock218.minute(cup.time, calendar: cal), on: date) ?? date
                                            error = nil
                                        }
                                    } label: {
                                        HStack(spacing: 8) {
                                            Text(localLabel(cup))
                                                .font(.system(size: 15, weight: .medium).monospacedDigit())
                                                .foregroundStyle(BojiColor.textSecondary)
                                            Text("\(cup.ml) ml")
                                                .font(.system(size: 15, weight: .semibold).monospacedDigit())
                                                .foregroundStyle(BojiColor.textPrimary)
                                            if let label = cup.sourceLabel, !label.isEmpty {
                                                Text(label)
                                                    .font(.system(size: 11.5, weight: .medium))
                                                    .foregroundStyle(BojiColor.timerAccent)
                                                    .lineLimit(1)
                                                    .padding(.horizontal, 8)
                                                    .padding(.vertical, 3)
                                                    .background(BojiColor.timerAccentSoft.opacity(0.16), in: Capsule())
                                            }
                                            Image(systemName: "pencil")
                                                .font(.system(size: 11, weight: .semibold))
                                                .foregroundStyle(BojiColor.textTertiary)
                                        }
                                        .frame(minHeight: 44)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)

                                    Spacer()

                                    Button(role: .destructive) {
                                        BojiHaptics.tick()
                                        pending = cup
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.system(size: 13, weight: .medium))
                                            .foregroundStyle(BojiColor.textTertiary)
                                            .frame(width: 38, height: 38)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("删除这杯水")
                                }
                                if index < sorted.count - 1 {
                                    Rectangle()
                                        .fill(BojiColor.listDivider)
                                        .frame(height: ListMetrics.hairline)
                                        .padding(.leading, 19)
                                }
                            }
                        }
                    }
                }
                .padding(18)
                .bojiDS3Card()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 16)
        }
        .background(BojiColor.pageBackground.ignoresSafeArea())
        .navigationTitle(ClubDates.label(date) + " 饮水")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                NavigationLink {
                    DietHistory218(owner: owner, date: date)
                } label: {
                    Image(systemName: "chart.bar")
                        .font(.system(size: 15, weight: .medium))
                }
                .accessibilityLabel("饮水历史趋势")

                NavigationLink {
                    WaterSettings218(owner: owner, days: store.state.days)
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 15, weight: .medium))
                }
                .accessibilityLabel("饮水目标与设置")
            }
        }
        .onAppear {
            if !initialized {
                initialized = true
                reset()
                health.refresh(store)
            }
        }
        .alert("删除这一杯？", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), presenting: pending) { cup in
            Button("删除", role: .destructive) {
                var removed = cup
                removed.deleted = true
                if store.recordWater218(removed, on: date, owner: owner, replacing: cup) {
                    if editing?.id == cup.id { reset() }
                    BojiHaptics.selection()
                } else {
                    error = store.message
                }
                pending = nil
            }
            Button("取消", role: .cancel) { pending = nil }
        }
    }

    private func quickCommit(ml: Int) {
        guard abs(lastSave.timeIntervalSinceNow) > 0.35 else { return }
        let at: Date
        if isToday {
            at = Date()
        } else {
            at = DietClock218.time(720, on: date) ?? date
        }
        guard at <= Date() else {
            error = "不能记录将来的时间。"
            return
        }
        let previousTotal = data.total
        let entry = Water218(ml: ml, time: at)
        if store.recordWater218(entry, on: date, owner: owner) {
            lastSave = Date()
            error = nil
            withAnimation(.bojiSnappy) { recentUndo = entry }
            let newTotal = store.log(for: date).diet218?.total ?? (previousTotal + ml)
            let justReached = plan.goal > 0 && previousTotal < plan.goal && newTotal >= plan.goal
            BojiHaptics.waterDrop(reachedGoal: justReached)
            if !reduceMotion {
                withAnimation(.easeInOut(duration: 0.9)) { wavePhase += .pi * 1.4 }
            }
        } else {
            error = store.message ?? "未保存，请重试。"
        }
    }

    private func localLabel(_ cup: Water218) -> String {
        var cal = ClubDates.calendar
        cal.timeZone = TimeZone(identifier: cup.zone) ?? .current
        return DietClock218.label(DietClock218.minute(cup.time, calendar: cal))
    }

    private func reset() {
        editing = nil
        error = nil
        amount = String(plan.cup)
        time = ClubDates.calendar.isDateInToday(date) ? Date() : (DietClock218.time(720, on: date) ?? date)
    }

    private func commit() {
        guard abs(lastSave.timeIntervalSinceNow) > 0.45 else { return }
        guard let ml = Int(amount), (1...9999).contains(ml),
              let at = DietClock218.time(DietClock218.minute(time), on: date),
              DietClock218.minute(at) == DietClock218.minute(time), at <= Date() else {
            error = "请填写 1–9999 ml，并选择当天已过去的时间。"
            return
        }
        let previousTotal = data.total
        var entry = editing ?? Water218(ml: ml, time: at)
        entry.ml = ml
        entry.time = at
        entry.zone = TimeZone.current.identifier
        if store.recordWater218(entry, on: date, owner: owner, replacing: editing) {
            lastSave = Date()
            let wasEditing = editing != nil
            withAnimation(.bojiSnappy) {
                if !wasEditing { recentUndo = entry }
                showCustomForm = false
            }
            reset()
            let newTotal = store.log(for: date).diet218?.total ?? (previousTotal + ml)
            let justReached = !wasEditing && plan.goal > 0 && previousTotal < plan.goal && newTotal >= plan.goal
            BojiHaptics.waterDrop(reachedGoal: justReached)
            if !reduceMotion {
                withAnimation(.easeInOut(duration: 0.9)) { wavePhase += .pi * 1.4 }
            }
        } else {
            error = store.message ?? "未保存，请重试。"
        }
    }
}

// MARK: - 趋势图与历史记录（周/月视图 & 历史入口）

private struct DietTrend218: View {
    let dates: [Date]
    let schedule: DietSchedule218
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let past = dates.filter { !ClubDates.isFuture($0) }
        let rows: [(date: Date, ml: Int, goal: Int)] = past.map { day in
            let ml = schedule.days[ClubDates.key(day)]?.diet218?.total ?? 0
            let goal = schedule.plan(day).goal
            return (day, ml, goal)
        }
        let logged = rows.filter { $0.ml > 0 }
        let avg = logged.isEmpty ? 0 : logged.reduce(0) { $0 + $1.ml } / logged.count
        let reachedDays = rows.filter { $0.goal > 0 && $0.ml >= $0.goal }.count
        let referenceGoal = rows.last(where: { $0.goal > 0 })?.goal ?? 0
        let ceiling = max(1, max(rows.map(\.ml).max() ?? 0, referenceGoal))

        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(logged.isEmpty ? "暂无饮水记录" : "日均 \(avg) ml")
                    .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(BojiColor.textPrimary)
                Spacer()
                if referenceGoal > 0 && reachedDays > 0 {
                    Text("达标 \(reachedDays) 天")
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(BojiColor.emerald)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(BojiColor.emerald.opacity(scheme == .dark ? 0.18 : 0.12), in: Capsule())
                }
            }
            Text("已记录 \(logged.count) / \(past.count) 天，仅按有记录日期计算")
                .font(.system(size: 13))
                .foregroundStyle(BojiColor.textSecondary)

            if !past.isEmpty && past.count <= 31 {
                ZStack(alignment: .bottom) {
                    if referenceGoal > 0 {
                        let yRatio = min(1, Double(referenceGoal) / Double(ceiling))
                        GeometryReader { geo in
                            Path { path in
                                let y = geo.size.height - CGFloat(yRatio) * 76
                                path.move(to: CGPoint(x: 0, y: y))
                                path.addLine(to: CGPoint(x: geo.size.width, y: y))
                            }
                            .stroke(BojiColor.textTertiary.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        }
                        .allowsHitTesting(false)
                    }

                    HStack(alignment: .bottom, spacing: past.count > 10 ? 3 : 8) {
                        ForEach(rows.indices, id: \.self) { i in
                            let row = rows[i]
                            let met = row.goal > 0 && row.ml >= row.goal
                            let barTint: Color = row.ml == 0
                                ? BojiColor.textPrimary.opacity(scheme == .dark ? 0.12 : 0.08)
                                : (met ? BojiColor.emerald : BojiColor.timerAccent)
                            Capsule()
                                .fill(barTint)
                                .frame(maxWidth: .infinity)
                                .frame(height: row.ml == 0 ? 4 : max(8, CGFloat(row.ml) / CGFloat(ceiling) * 76))
                                .accessibilityLabel(ClubDates.label(row.date) + (row.ml == 0 ? "未记录" : "\(row.ml)毫升"))
                        }
                    }
                }
                .frame(height: 80, alignment: .bottom)

                if let first = past.first, let last = past.last {
                    HStack {
                        Text(ClubDates.label(first))
                        Spacer()
                        if referenceGoal > 0 {
                            Text("虚线 目标 \(referenceGoal) ml")
                        }
                        Spacer()
                        Text(ClubDates.label(last))
                    }
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(BojiColor.textTertiary)
                }
            }
        }
    }
}

struct DietHistory218: View {
    let owner: Int
    let date: Date
    @State private var period = 7
    @EnvironmentObject private var store: AppStore

    private var dates: [Date] {
        let end = ClubDates.calendar.startOfDay(for: min(date, Date()))
        return (1...period).compactMap { ClubDates.calendar.date(byAdding: .day, value: $0 - period, to: end) }
    }

    var body: some View {
        let schedule = DietSchedule218(store.state.days)
        let days = dates
        let reversedDays = Array(days.reversed())

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                BojiGlassSegmentedBar(selection: $period, options: [(7, "近 7 天"), (30, "近 30 天")])

                DietTrend218(dates: days, schedule: schedule)
                    .padding(18)
                    .bojiDS3Card()

                VStack(alignment: .leading, spacing: 10) {
                    Text("每日饮水与计划")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(BojiColor.textPrimary)

                    VStack(spacing: 0) {
                        ForEach(Array(reversedDays.enumerated()), id: \.element) { index, day in
                            let total = schedule.days[ClubDates.key(day)]?.diet218?.total ?? 0
                            let p = schedule.plan(day)
                            let slot = schedule.slot(day)
                            let met = p.goal > 0 && total >= p.goal
                            NavigationLink {
                                WaterDay218(owner: owner, date: day)
                            } label: {
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(ClubDates.label(day))
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundStyle(BojiColor.textPrimary)
                                        Text(slot.map { "\($0.planTitle)  \($0.label)" } ?? (p.paused ? "计划已暂停" : "自由饮食"))
                                            .font(.system(size: 13))
                                            .foregroundStyle(BojiColor.textSecondary)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 8)
                                    HStack(spacing: 5) {
                                        if met {
                                            Image(systemName: "checkmark.circle.fill")
                                                .font(.system(size: 13))
                                                .foregroundStyle(BojiColor.emerald)
                                        }
                                        Text(total > 0 ? "\(total) ml" : "未记录")
                                            .font(.system(size: 15, weight: .semibold).monospacedDigit())
                                            .foregroundStyle(total > 0 ? BojiColor.textPrimary : BojiColor.textTertiary)
                                        if p.goal > 0 {
                                            Text("/ \(p.goal)")
                                                .font(.system(size: 13).monospacedDigit())
                                                .foregroundStyle(BojiColor.textTertiary)
                                        }
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundStyle(BojiColor.textTertiary)
                                    }
                                }
                                .padding(.vertical, 12)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if index < reversedDays.count - 1 {
                                Rectangle()
                                    .fill(BojiColor.listDivider)
                                    .frame(height: ListMetrics.hairline)
                            }
                        }
                    }
                }
                .padding(18)
                .bojiDS3Card()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 16)
        }
        .background(BojiColor.pageBackground.ignoresSafeArea())
        .navigationTitle("饮水与计划历史")
    }
}

// MARK: - BUILD219：拍照 / 文字 / 语音记餐确认页共用的「同时计入今日饮水」原生联动组件

struct MealHydrationLinkRow219: View {
    let estimate: MealBeverageHydration219.Estimate
    let hasRecentManualWater: Bool
    @Binding var isEnabled: Bool
    @Binding var customML: Int?
    var isToday: Bool = true
    var compact: Bool = false
    var onLogWaterOnly: (() -> Void)? = nil

    @Environment(\.colorScheme) private var scheme

    private var dayWord: String { isToday ? "今日" : "当日" }

    private var activeML: Int {
        max(10, min(5000, customML ?? estimate.effectiveML))
    }

    private var subtitleText: String {
        if hasRecentManualWater && !isEnabled {
            return "刚刚已记录过饮水，如需再计请开启"
        }
        return estimate.breakdownText
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "drop.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(isEnabled ? BojiColor.timerAccent : BojiColor.textTertiary)
                    .frame(width: 28, height: 28)
                    .background(
                        (isEnabled ? BojiColor.timerAccentSoft : BojiColor.textPrimary)
                            .opacity(scheme == .dark ? 0.20 : 0.12),
                        in: Circle()
                    )

                VStack(alignment: .leading, spacing: 2) {
                    Text("同时计入\(dayWord)饮水")
                        .font(.system(size: compact ? 14 : 15, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                    Text(subtitleText)
                        .font(.system(size: 11.5))
                        .foregroundStyle(BojiColor.textSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                Menu {
                    Section("调整计入饮水量（当前 \(activeML) ml）") {
                        Button("增加 50 ml（\(min(5000, activeML + 50)) ml）") {
                            BojiHaptics.selection()
                            customML = min(5000, activeML + 50)
                            isEnabled = true
                        }
                        if activeML > 50 {
                            Button("减少 50 ml（\(max(10, activeML - 50)) ml）") {
                                BojiHaptics.selection()
                                customML = max(10, activeML - 50)
                                isEnabled = true
                            }
                        }
                    }
                    Section("常用杯量") {
                        ForEach([150, 250, 300, 350, 450, 500], id: \.self) { val in
                            Button {
                                BojiHaptics.selection()
                                customML = val
                                isEnabled = true
                            } label: {
                                if activeML == val {
                                    Label("\(val) ml", systemImage: "checkmark")
                                } else {
                                    Text("\(val) ml")
                                }
                            }
                        }
                    }
                    if customML != nil {
                        Divider()
                        Button("恢复折算建议值（\(estimate.effectiveML) ml）") {
                            BojiHaptics.selection()
                            customML = nil
                        }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Text("+\(activeML) ml")
                            .font(.system(size: 12.5, weight: .semibold, design: .rounded).monospacedDigit())
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 9, weight: .bold))
                            .opacity(0.65)
                    }
                    .foregroundStyle(isEnabled ? BojiColor.timerAccent : BojiColor.textSecondary)
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(
                        isEnabled
                            ? BojiColor.timerAccentSoft.opacity(scheme == .dark ? 0.22 : 0.16)
                            : BojiColor.subtleSurface,
                        in: Capsule()
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(isEnabled ? BojiColor.timerAccent.opacity(0.42) : Color.clear, lineWidth: 1)
                    )
                }
                .accessibilityLabel("调整计入饮水量，当前 \(activeML) 毫升")

                Toggle("同时计入\(dayWord)饮水", isOn: $isEnabled)
                    .labelsHidden()
                    .fixedSize()
            }

            if estimate.isPureWaterOnly, let onLogWaterOnly {
                Button {
                    BojiHaptics.selection()
                    onLogWaterOnly()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "drop.circle.fill")
                            .font(.system(size: 14, weight: .semibold))
                        Text("仅记入\(dayWord)饮水 +\(activeML) ml（不占餐食时间轴）")
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    .foregroundStyle(BojiColor.timerAccent)
                    .frame(maxWidth: .infinity)
                    .frame(height: 38)
                    .background(BojiColor.timerAccentSoft.opacity(scheme == .dark ? 0.20 : 0.14), in: Capsule())
                    .overlay(Capsule().strokeBorder(BojiColor.timerAccent.opacity(0.38), lineWidth: 1))
                }
                .buttonStyle(.bojiTap)
            }
        }
        .padding(compact ? 12 : 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: compact ? 18 : 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: compact ? 18 : 22, style: .continuous)
                .strokeBorder(BojiColor.outline, lineWidth: 0.5)
        )
    }
}

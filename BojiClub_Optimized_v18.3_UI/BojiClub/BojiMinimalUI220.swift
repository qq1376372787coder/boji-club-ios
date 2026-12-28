import SwiftUI
import UIKit

// MARK: - BUILD220：极简苹果原生美学组件层（首页三联原生滑出面板 + 聚焦记录页精要卡片）

enum BojiHomePanelKind: Int, CaseIterable, Identifiable, Hashable {
    case training = 0
    case diet = 1
    case brief = 2

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .training: return "开始训练"
        case .diet: return "饮食记录"
        case .brief: return "今日简报"
        }
    }

    var symbol: String {
        switch self {
        case .training: return "dumbbell.fill"
        case .diet: return "fork.knife"
        case .brief: return "sparkles"
        }
    }
}

/// 首页底部三联可横滑原生液态玻璃面板组：
/// 横滑无缝切换「开始训练 / 饮食记录 / 今日简报与状态」，轻点或上滑面板展开对应原生半屏抽屉，右侧主钮一键直达。
struct BojiHomeQuickDeck220: View {
    @Binding var selectedPanel: BojiHomePanelKind
    let activeWorkout: ActiveWorkoutSnapshot?
    let isTodayCompleted: Bool
    let trainingTitle: String
    let trainingMeta: String
    let trainingProgress: Double
    let hasPlannedExercises: Bool
    let ledger: BojiEnergyLedger
    let protein: Double
    let carbs: Double
    let fat: Double
    let nutritionTarget: NutritionTarget
    let weightKG: Double?
    let sleepHours: Double?
    let stepsCount: Int?
    let latestAIInsight: String?
    let onStartTraining: () -> Void
    let onOpenTrainingTab: () -> Void
    let onQuickMeal: (String) -> Void
    let onOpenTodayReport: () -> Void
    let onOpenLastWeekly: () -> Void
    let onOpenDrawer: (BojiHomePanelKind) -> Void

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var ai: AIService
    @EnvironmentObject private var weekly: WeeklyReviewService
    @EnvironmentObject private var health: HealthDataService
    @ObservedObject private var bodyInsightsStore = B180BodyInsightsStore.shared
    @Environment(\.bojiTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scrollPanelID: BojiHomePanelKind? = .training

    private var dailyUnread: Bool {
        B180ClubAIStatus.dailyUnread(store: store, ai: ai)
    }

    private var weeklyUnread: Bool {
        B180ClubAIStatus.weeklyUnread(store: store, ai: ai)
    }

    private var recoveryScore: Int? {
        guard health.enabled, let ins = bodyInsightsStore.insights(for: Date()) else { return nil }
        return B180Recovery.compute(ins).score
    }

    var body: some View {
        VStack(spacing: 8) {
            deckPager
            pagerDots
        }
        .onAppear {
            scrollPanelID = selectedPanel
        }
        .bojiOnChange(of: scrollPanelID) { _, next in
            guard let next, next != selectedPanel else { return }
            selectedPanel = next
            BojiHaptics.selection()
        }
        .bojiOnChange(of: selectedPanel) { _, next in
            guard scrollPanelID != next else { return }
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.30)) {
                scrollPanelID = next
            }
        }
    }

    @ViewBuilder
    private var deckPager: some View {
        if #available(iOS 17.0, *) {
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    ForEach(BojiHomePanelKind.allCases) { kind in
                        panelCard(kind)
                            .containerRelativeFrame(.horizontal)
                            .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                                content
                                    .scaleEffect(1 - abs(phase.value) * 0.04)
                                    .opacity(1 - abs(phase.value) * 0.22)
                            }
                            .id(kind)
                    }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, 18, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $scrollPanelID)
            .scrollIndicators(.hidden)
            .bojiUnclip()
            .frame(height: 98)
        } else {
            TabView(selection: $selectedPanel) {
                ForEach(BojiHomePanelKind.allCases) { kind in
                    panelCard(kind)
                        .padding(.horizontal, 16)
                        .tag(kind)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: 98)
        }
    }

    private var pagerDots: some View {
        HStack(spacing: 6) {
            ForEach(BojiHomePanelKind.allCases) { kind in
                let active = selectedPanel == kind
                Button {
                    BojiHaptics.selection()
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.28)) {
                        selectedPanel = kind
                        scrollPanelID = kind
                    }
                } label: {
                    Capsule(style: .continuous)
                        .fill(active ? BojiColor.textPrimary.opacity(0.75) : BojiColor.textTertiary.opacity(0.32))
                        .frame(width: active ? 16 : 5, height: 5)
                        .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: active)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(kind.title)
            }
        }
        .frame(height: 10)
    }

    @ViewBuilder
    private func panelCard(_ kind: BojiHomePanelKind) -> some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        Group {
            switch kind {
            case .training:
                trainingPanelContent
            case .diet:
                dietPanelContent
            case .brief:
                briefPanelContent
            }
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
        .frame(height: 92)
        .overlay(alignment: .top) {
            Capsule(style: .continuous)
                .fill(BojiColor.textTertiary.opacity(0.28))
                .frame(width: 28, height: 3)
                .padding(.top, 5)
                .allowsHitTesting(false)
        }
        .contentShape(shape)
        .clubFloatingGlass(in: shape)
        .onTapGesture {
            BojiHaptics.tick()
            onOpenDrawer(kind)
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 22)
                .onEnded { value in
                    let dy = value.translation.height
                    let dx = value.translation.width
                    if dy < -28 && abs(dy) > abs(dx) * 1.4 {
                        BojiHaptics.tick()
                        onOpenDrawer(kind)
                    }
                }
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home_deck_panel_\(kind.rawValue)")
    }

    // MARK: 面板 1：开始训练

    private var trainingPanelContent: some View {
        let isActive = activeWorkout != nil
        let badgeTint: Color = isActive ? BojiColor.emerald : (isTodayCompleted ? BojiColor.emerald : (hasPlannedExercises ? theme.accent : BojiColor.textSecondary))
        let eyebrow: String = isActive ? "训练进行中" : (isTodayCompleted ? "今日已完成" : (hasPlannedExercises ? "今日训练" : "自由训练"))
        let ctaLabel: String = isActive ? "继续" : (isTodayCompleted ? "查看" : (hasPlannedExercises ? "开始" : "开练"))
        let ctaAccent: Color? = isActive ? BojiColor.emerald : nil

        return HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(badgeTint.opacity(0.14))
                    .frame(width: 42, height: 42)
                Image(systemName: isActive ? "bolt.fill" : (isTodayCompleted ? "checkmark" : "dumbbell.fill"))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(badgeTint)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(eyebrow)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(badgeTint)
                    if trainingProgress > 0 && trainingProgress < 1 {
                        Text("\(Int((trainingProgress * 100).rounded()))%")
                            .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(BojiColor.textTertiary)
                    }
                }
                Text(trainingTitle)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .lineLimit(1)
                Text(trainingMeta)
                    .font(.system(size: 12))
                    .foregroundStyle(BojiColor.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                BojiHaptics.tick()
                if isActive || (hasPlannedExercises && !isTodayCompleted) {
                    onStartTraining()
                } else if isTodayCompleted {
                    onOpenTrainingTab()
                } else {
                    onOpenDrawer(.training)
                }
            } label: {
                Text(ctaLabel)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(ctaAccent != nil ? Color.white : BojiColor.invertedInk)
                    .padding(.horizontal, 16)
                    .frame(height: 38)
                    .background {
                        if let ctaAccent {
                            Capsule(style: .continuous).fill(ctaAccent)
                        } else {
                            Capsule(style: .continuous).fill(BojiColor.inkPrimary)
                        }
                    }
            }
            .buttonStyle(.bojiTap)
            .accessibilityIdentifier("home_deck_training_cta")
        }
    }

    // MARK: 面板 2：饮食记录

    private var dietPanelContent: some View {
        let budget = max(1.0, ledger.budget)
        let ratio = min(1.0, max(0.0, ledger.intake / budget))
        let hasIntake = ledger.intake > 0
        let intakeText = hasIntake
            ? Int(ledger.intake.rounded()).formatted(.number.grouping(.automatic))
            : "0"
        let budgetText = Int(budget.rounded()).formatted(.number.grouping(.automatic))

        return HStack(spacing: 12) {
            ZStack {
                Circle()
                    .stroke(BojiColor.outline.opacity(0.45), lineWidth: 3.5)
                    .frame(width: 42, height: 42)
                Circle()
                    .trim(from: 0, to: ratio)
                    .stroke(theme.nutrition, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 42, height: 42)
                Image(systemName: "flame.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(hasIntake ? theme.nutrition : BojiColor.textTertiary)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(hasIntake ? ledger.shortHomeCaption : "今日饮食")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(hasIntake ? theme.nutrition : BojiColor.textSecondary)
                    .lineLimit(1)

                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(intakeText)
                        .font(.system(size: 18, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(hasIntake ? BojiColor.textPrimary : BojiColor.zeroValueInk)
                    Text("/ \(budgetText) kcal")
                        .font(.system(size: 11.5, weight: .medium, design: .rounded).monospacedDigit())
                        .foregroundStyle(BojiColor.textTertiary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }

                dietMicroBar
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 8) {
                Button {
                    BojiHaptics.tick()
                    onQuickMeal("照片")
                } label: {
                    Image(systemName: "camera.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .frame(width: 38, height: 38)
                        .bojiControlGlass(in: Circle(), interactive: true)
                }
                .buttonStyle(.bojiTap)
                .accessibilityLabel("拍照记餐")
                .accessibilityIdentifier("home_quick_camera")

                Button {
                    BojiHaptics.tick()
                    onQuickMeal("语音")
                } label: {
                    Image(systemName: "mic.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .frame(width: 38, height: 38)
                        .bojiControlGlass(in: Circle(), interactive: true)
                }
                .buttonStyle(.bojiTap)
                .accessibilityLabel("语音记餐")
            }
        }
    }

    private var dietMicroBar: some View {
        let p = max(0, protein / max(1, nutritionTarget.targetProteinGrams))
        let c = max(0, carbs / max(1, nutritionTarget.targetCarbsGrams))
        let f = max(0, fat / max(1, nutritionTarget.targetFatGrams))
        return HStack(spacing: 4) {
            macroPillTrack(ratio: p, tint: BojiColor.macroProtein)
            macroPillTrack(ratio: c, tint: BojiColor.macroCarbs)
            macroPillTrack(ratio: f, tint: BojiColor.macroFat)
        }
        .frame(height: 4)
        .frame(maxWidth: 132)
    }

    private func macroPillTrack(ratio: Double, tint: Color) -> some View {
        GeometryReader { geo in
            let clamped = min(1.0, max(0.0, ratio))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08))
                if clamped > 0 {
                    Capsule()
                        .fill(tint)
                        .frame(width: max(4, geo.size.width * CGFloat(clamped)))
                }
            }
        }
    }

    // MARK: 面板 3：今日简报与身体状态（智能双态）

    private var briefPanelContent: some View {
        let hasUnread = dailyUnread || weeklyUnread
        let pendingCount = B180ClubAIStatus.pendingProposals(store: store, ai: ai, weekly: weekly)
        let badgeColor: Color = hasUnread ? BojiColor.actionBlue : B180BodyPalette.recoveryTint(recoveryScore)

        return HStack(spacing: 12) {
            ZStack(alignment: .topTrailing) {
                ZStack {
                    Circle()
                        .fill(badgeColor.opacity(0.14))
                        .frame(width: 42, height: 42)
                    if !hasUnread, let score = recoveryScore {
                        Text("\(score)")
                            .font(.system(size: 15, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(badgeColor)
                    } else {
                        Image(systemName: hasUnread ? "sparkles" : "heart.text.square.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(badgeColor)
                    }
                }
                if hasUnread || pendingCount > 0 {
                    Circle()
                        .fill(Color.red)
                        .frame(width: 8, height: 8)
                        .offset(x: 1, y: -1)
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(hasUnread ? "Club AI 简报" : "今日状态")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(hasUnread ? BojiColor.actionBlue : badgeColor)
                    .lineLimit(1)

                Text(briefHeadline)
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .lineLimit(1)

                Text(briefMetaLine)
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(BojiColor.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if hasUnread {
                Button {
                    BojiHaptics.tick()
                    if dailyUnread {
                        onOpenTodayReport()
                    } else {
                        onOpenLastWeekly()
                    }
                } label: {
                    Text("阅读")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 14)
                        .frame(height: 36)
                        .background(BojiColor.actionBlue, in: Capsule())
                }
                .buttonStyle(.bojiTap)
            } else {
                Image(systemName: "chevron.up")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(BojiColor.textSecondary)
                    .frame(width: 34, height: 34)
                    .bojiControlGlass(in: Circle(), interactive: true)
            }
        }
    }

    private var briefHeadline: String {
        if dailyUnread { return "今日日报已生成" }
        if weeklyUnread { return "上周周报已就绪" }
        if let score = recoveryScore {
            if score >= 75 { return "恢复饱满 \(score)%" }
            if score >= 50 { return "恢复平稳 \(score)%" }
            return "偏疲劳 \(score)%，建议轻练"
        }
        if let insight = latestAIInsight, !insight.isEmpty { return insight }
        if let weight = weightKG {
            return "当前体重 " + String(format: "%.1f kg", weight)
        }
        return "查看今日简报与身体状态"
    }

    private var briefMetaLine: String {
        if dailyUnread || weeklyUnread {
            if let insight = latestAIInsight, !insight.isEmpty { return insight }
            return "轻点阅读完整训练与饮食复盘"
        }
        var parts: [String] = []
        if let weight = weightKG {
            parts.append("体重 " + String(format: "%.1fkg", weight))
        }
        if let sleep = sleepHours, sleep > 0 {
            parts.append("睡眠 " + String(format: "%.1fh", sleep))
        }
        if let steps = stepsCount, steps > 0 {
            parts.append("步数 " + steps.formatted(.number.grouping(.automatic)))
        }
        if parts.isEmpty { return "轻点或上滑查看日报与设备状态" }
        return parts.joined(separator: "  ")
    }
}

// MARK: - 首页三联滑出抽屉 1：开始训练半屏面板

struct BojiHomeTrainingDrawer220: View {
    let activeWorkout: ActiveWorkoutSnapshot?
    let exercises: [Exercise]
    let isTodayCompleted: Bool
    let onStart: () -> Void
    let onOpenPlanPacks: () -> Void
    let onOpenCardio: () -> Void
    let onOpenTrainingTab: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !exercises.isEmpty {
                        exercisesCard
                    } else {
                        emptyPlanCard
                    }

                    quickActionsGrid
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle("今日训练")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("训练日历") {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                            onOpenTrainingTab()
                        }
                    }
                    .font(.subheadline.weight(.medium))
                }
            }
        }
    }

    private var exercisesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(activeWorkout != nil ? "正在进行的训练" : (isTodayCompleted ? "今日已完成训练" : "今日安排"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(BojiColor.textSecondary)
                Spacer()
                Text("\(exercises.count) 动作")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(BojiColor.textTertiary)
            }

            VStack(spacing: 0) {
                ForEach(Array(exercises.prefix(6).enumerated()), id: \.element.id) { idx, ex in
                    let done = ex.sets.filter(\.validCompletion).count
                    HStack(spacing: 10) {
                        Image(systemName: done >= ex.sets.count && !ex.sets.isEmpty ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(done >= ex.sets.count && !ex.sets.isEmpty ? BojiColor.emerald : BojiColor.textTertiary)
                        Text(ex.displayName)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(BojiColor.textPrimary)
                            .lineLimit(1)
                        Spacer()
                        Text("\(done)/\(ex.sets.count) 组")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                    .padding(.vertical, 10)
                    if idx < min(5, exercises.count - 1) {
                        Divider().overlay(BojiColor.divider)
                    }
                }
            }

            if exercises.count > 6 {
                Text("还有 \(exercises.count - 6) 个动作")
                    .font(.caption)
                    .foregroundStyle(BojiColor.textTertiary)
            }

            Button {
                BojiHaptics.tick()
                dismiss()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.20) {
                    if isTodayCompleted && activeWorkout == nil {
                        onOpenTrainingTab()
                    } else {
                        onStart()
                    }
                }
            } label: {
                Text(activeWorkout != nil ? "继续训练" : (isTodayCompleted ? "查看训练记录" : "开始训练"))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(activeWorkout != nil ? Color.white : BojiColor.invertedInk)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(activeWorkout != nil ? BojiColor.emerald : BojiColor.inkPrimary, in: Capsule())
            }
            .buttonStyle(.bojiTap)
            .padding(.top, 4)
        }
        .padding(16)
        .bojiDS3Card()
    }

    private var emptyPlanCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("今天还没有安排训练")
                .font(.headline.weight(.semibold))
                .foregroundStyle(BojiColor.textPrimary)
            Text("可以直接自由开练，或者从训练包里挑一套一键开始。")
                .font(.subheadline)
                .foregroundStyle(BojiColor.textSecondary)
            Button {
                BojiHaptics.tick()
                dismiss()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.20) {
                    onStart()
                }
            } label: {
                Text("开始自由训练")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(BojiColor.invertedInk)
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .background(BojiColor.inkPrimary, in: Capsule())
            }
            .buttonStyle(.bojiTap)
            .padding(.top, 4)
        }
        .padding(16)
        .bojiDS3Card()
    }

    private var quickActionsGrid: some View {
        HStack(spacing: 10) {
            drawerQuickTile(symbol: "square.stack.3d.up.fill", title: "训练包", tint: BojiColor.actionBlue) {
                dismiss()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.20) {
                    onOpenPlanPacks()
                }
            }
            drawerQuickTile(symbol: "figure.run", title: "跑步与有氧", tint: BojiColor.emerald) {
                dismiss()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.20) {
                    onOpenCardio()
                }
            }
        }
    }

    private func drawerQuickTile(symbol: String, title: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button {
            BojiHaptics.tick()
            action()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(BojiColor.textTertiary)
            }
            .padding(.horizontal, 14)
            .frame(height: 52)
            .bojiDS3Card()
        }
        .buttonStyle(.bojiTap)
    }
}

// MARK: - 首页三联滑出抽屉 2：饮食记录半屏面板

struct BojiHomeDietDrawer220: View {
    let ledger: BojiEnergyLedger
    let nutritionTarget: NutritionTarget
    let onQuickMeal: (String) -> Void
    let onOpenDietTab: () -> Void

    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    private var todayLog: DayLog { store.log(for: Date()) }

    var body: some View {
        let schedule = DietSchedule218(store.state.days)
        let plan = schedule.plan(Date())
        let waterData = todayLog.diet218 ?? DietDay218()

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    macroSummaryCard
                    quickMealButtons
                    if let owner = store.editingAccountID {
                        quickWaterStrip(owner: owner, plan: plan, data: waterData)
                    }
                    if !todayLog.meals.isEmpty {
                        todayMealsList
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle("今日饮食")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完整记录") {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                            onOpenDietTab()
                        }
                    }
                    .font(.subheadline.weight(.medium))
                }
            }
        }
    }

    private var macroSummaryCard: some View {
        HStack(spacing: 0) {
            macroCell(title: "热量", value: "\(Int(ledger.intake.rounded()))", goal: "\(Int(ledger.budget.rounded()))", unit: "kcal", tint: BojiColor.textPrimary)
            macroCell(title: "蛋白", value: "\(Int(todayLog.protein.rounded()))", goal: "\(Int(nutritionTarget.targetProteinGrams.rounded()))", unit: "g", tint: BojiColor.macroProtein)
            macroCell(title: "碳水", value: "\(Int(todayLog.carbs.rounded()))", goal: "\(Int(nutritionTarget.targetCarbsGrams.rounded()))", unit: "g", tint: BojiColor.macroCarbs)
            macroCell(title: "脂肪", value: "\(Int(todayLog.fat.rounded()))", goal: "\(Int(nutritionTarget.targetFatGrams.rounded()))", unit: "g", tint: BojiColor.macroFat)
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 10)
        .bojiDS3Card()
    }

    private func macroCell(title: String, value: String, goal: String, unit: String, tint: Color) -> some View {
        VStack(spacing: 4) {
            Text(title)
                .font(.caption2.weight(.medium))
                .foregroundStyle(BojiColor.textSecondary)
            Text(value)
                .font(.system(size: 18, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text("/ \(goal) \(unit)")
                .font(.system(size: 10.5).monospacedDigit())
                .foregroundStyle(BojiColor.textTertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity)
    }

    private var quickMealButtons: some View {
        HStack(spacing: 10) {
            mealActionPill(symbol: "camera.fill", title: "拍照记餐", mode: "照片")
            mealActionPill(symbol: "mic.fill", title: "语音记餐", mode: "语音")
            mealActionPill(symbol: "square.and.pencil", title: "文字记餐", mode: "文字")
        }
    }

    private func mealActionPill(symbol: String, title: String, mode: String) -> some View {
        Button {
            BojiHaptics.tick()
            dismiss()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                onQuickMeal(mode)
            }
        } label: {
            VStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(BojiColor.textPrimary)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 64)
            .bojiDS3Card()
        }
        .buttonStyle(.bojiTap)
    }

    private func quickWaterStrip(owner: Int, plan: DietPlan218, data: DietDay218) -> some View {
        let reached = plan.goal > 0 && data.total >= plan.goal
        let accent = reached ? BojiColor.emerald : BojiColor.timerAccent
        return HStack(spacing: 12) {
            Image(systemName: "drop.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(accent)
            VStack(alignment: .leading, spacing: 2) {
                Text("今日饮水")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(BojiColor.textSecondary)
                Text(plan.goal > 0 ? "\(data.total) / \(plan.goal) ml" : "\(data.total) ml")
                    .font(.subheadline.weight(.bold).monospacedDigit())
                    .foregroundStyle(BojiColor.textPrimary)
                    .contentTransition(.numericText())
            }
            Spacer()
            Button {
                let cup = Water218(ml: plan.cup, time: Date())
                if store.recordWater218(cup, on: Date(), owner: owner) {
                    let nextTotal = store.log(for: Date()).diet218?.total ?? (data.total + plan.cup)
                    BojiHaptics.waterDrop(reachedGoal: plan.goal > 0 && data.total < plan.goal && nextTotal >= plan.goal)
                    BojiToastCenter.shared.show("已记饮水 +\(plan.cup) ml", detail: "今日共 \(nextTotal) ml", kind: .success)
                }
            } label: {
                Text("+\(plan.cup) ml")
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(accent)
                    .padding(.horizontal, 14)
                    .frame(height: 36)
                    .background(accent.opacity(0.14), in: Capsule())
            }
            .buttonStyle(.bojiTap)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .bojiDS3Card()
    }

    private var todayMealsList: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("今日已记 \(todayLog.meals.count) 餐")
                .font(.caption.weight(.semibold))
                .foregroundStyle(BojiColor.textSecondary)
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                ForEach(Array(todayLog.meals.enumerated()), id: \.element.id) { idx, meal in
                    HStack(spacing: 12) {
                        if let fileURL = store.photoFile(for: meal) {
                            BojiAsyncMealThumbView(fileURL: fileURL, size: 42, cornerRadius: 10)
                                .frame(width: 42, height: 42)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        } else {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(BojiColor.subtleSurface)
                                .frame(width: 42, height: 42)
                                .overlay {
                                    Image(systemName: "fork.knife")
                                        .font(.system(size: 14))
                                        .foregroundStyle(BojiColor.textTertiary)
                                }
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(meal.name)
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(BojiColor.textPrimary)
                                .lineLimit(1)
                            Text(meal.category)
                                .font(.caption)
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                        Spacer()
                        Text(meal.hasNutrition ? "\(Int(meal.calories.rounded())) kcal" : "估测中")
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .foregroundStyle(meal.hasNutrition ? BojiColor.textPrimary : BojiColor.textTertiary)
                    }
                    .padding(.vertical, 10)
                    .padding(.horizontal, 14)

                    if idx < todayLog.meals.count - 1 {
                        Divider().overlay(BojiColor.divider).padding(.leading, 68)
                    }
                }
            }
            .bojiDS3Card()
        }
    }
}

// MARK: - 首页三联滑出抽屉 3：今日简报与身体状态半屏面板

struct BojiHomeBriefDrawer220: View {
    let weightKG: Double?
    let sleepHours: Double?
    let stepsCount: Int?
    let activeKcal: Int?
    let onOpenTodayReport: () -> Void
    let onOpenLastWeekly: () -> Void
    let onOpenReports: () -> Void
    let onOpenLab: () -> Void
    let onOpenBodyEntry: () -> Void
    let onOpenBodyRecords: () -> Void
    let onOpenSense: () -> Void

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var ai: AIService
    @EnvironmentObject private var health: HealthDataService
    @ObservedObject private var bodyInsightsStore = B180BodyInsightsStore.shared
    @Environment(\.dismiss) private var dismiss

    private var recoveryScore: Int? {
        guard health.enabled, let ins = bodyInsightsStore.insights(for: Date()) else { return nil }
        return B180Recovery.compute(ins).score
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    reportsCard
                    bodySnapshotCard
                    deviceStatusCard
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle("今日简报与状态")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    private var reportsCard: some View {
        let dailyReady = B180ClubAIStatus.todayDailyReady(store: store, ai: ai)
        let dailyUnread = B180ClubAIStatus.dailyUnread(store: store, ai: ai)
        let weeklyUnread = B180ClubAIStatus.weeklyUnread(store: store, ai: ai)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                reportButton(
                    symbol: "sun.max.fill",
                    title: "今日日报",
                    subtitle: dailyReady ? "已生成" : "随时可看",
                    unread: dailyUnread,
                    tint: BojiColor.actionBlue
                ) {
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { onOpenTodayReport() }
                }

                reportButton(
                    symbol: "calendar.badge.clock",
                    title: "上周周报",
                    subtitle: weeklyUnread ? "新周报" : "阶段复盘",
                    unread: weeklyUnread,
                    tint: BojiColor.emerald
                ) {
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { onOpenLastWeekly() }
                }
            }

            HStack(spacing: 10) {
                compactLinkButton(symbol: "doc.text", title: "全部报告") {
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { onOpenReports() }
                }
                compactLinkButton(symbol: "sparkles", title: "Club AI 实验室") {
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { onOpenLab() }
                }
            }
        }
    }

    private func reportButton(symbol: String, title: String, subtitle: String, unread: Bool, tint: Color, action: @escaping () -> Void) -> some View {
        Button {
            BojiHaptics.tick()
            action()
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: symbol)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(tint)
                    Spacer()
                    if unread {
                        Circle().fill(Color.red).frame(width: 7, height: 7)
                    } else {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(BojiColor.textTertiary)
                    }
                }
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(BojiColor.textSecondary)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .bojiDS3Card()
        }
        .buttonStyle(.bojiTap)
    }

    private func compactLinkButton(symbol: String, title: String, action: @escaping () -> Void) -> some View {
        Button {
            BojiHaptics.tick()
            action()
        } label: {
            HStack(spacing: 7) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(BojiColor.textSecondary)
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(BojiColor.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(BojiColor.textTertiary)
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
            .bojiDS3Card()
        }
        .buttonStyle(.bojiTap)
    }

    private var bodySnapshotCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("今日身体状态")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(BojiColor.textSecondary)
                Spacer()
                Button("身体记录") {
                    BojiHaptics.tick()
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { onOpenBodyRecords() }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(BojiColor.actionBlue)
            }
            .padding(.horizontal, 4)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                statTile(
                    symbol: "bolt.heart.fill",
                    title: "恢复度",
                    value: recoveryScore.map { "\($0)%" } ?? "—",
                    tint: B180BodyPalette.recoveryTint(recoveryScore)
                ) {
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { onOpenBodyRecords() }
                }
                statTile(
                    symbol: "scalemass.fill",
                    title: "体重（轻点记录）",
                    value: weightKG.map { String(format: "%.1f kg", $0) } ?? "—",
                    tint: BojiColor.actionBlue
                ) {
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { onOpenBodyEntry() }
                }
                statTile(
                    symbol: "bed.double.fill",
                    title: "昨夜睡眠",
                    value: sleepHours.map { String(format: "%.1f h", $0) } ?? "—",
                    tint: BojiColor.timerAccent
                ) {
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { onOpenBodyRecords() }
                }
                statTile(
                    symbol: "flame.fill",
                    title: activeKcal != nil ? "活动消耗" : "今日步数",
                    value: activeKcal.map { "\($0) kcal" } ?? (stepsCount.map { $0.formatted(.number.grouping(.automatic)) } ?? "—"),
                    tint: Color.orange
                ) {
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { onOpenBodyRecords() }
                }
            }
        }
    }

    private func statTile(symbol: String, title: String, value: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button {
            BojiHaptics.tick()
            action()
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: symbol)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(tint)
                    Text(title)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(BojiColor.textSecondary)
                        .lineLimit(1)
                }
                Text(value)
                    .font(.system(size: 19, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(value == "—" ? BojiColor.zeroValueInk : BojiColor.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .bojiDS3Card()
        }
        .buttonStyle(.bojiTap)
    }

    private var deviceStatusCard: some View {
        Button {
            BojiHaptics.tick()
            dismiss()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { onOpenSense() }
        } label: {
            HStack(spacing: 12) {
                BojiMinimalDeviceStatusDots220()
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(BojiColor.textTertiary)
            }
            .font(.caption)
            .padding(.horizontal, 14)
            .frame(height: 48)
            .bojiDS3Card()
        }
        .buttonStyle(.bojiTap)
    }
}

/// 独立叶节点设备状态点，避免高频姿态发布拖慢上层页面。
struct BojiMinimalDeviceStatusDots220: View {
    @EnvironmentObject private var watchSync: BojiWatchSyncService
    @EnvironmentObject private var airpods: BojiAirPodsMotionService

    var body: some View {
        HStack(spacing: 14) {
            BojiWatchStatusDot(prefix: "Watch ")
            BojiStatusDot(
                text: "AirPods " + BojiSenseStatusKit.airpodsText(airpods),
                color: BojiSenseStatusKit.airpodsColor(airpods)
            )
        }
    }
}

// MARK: - 记录 → 饮食：未启用轻断食计划时的整宽极简饮水卡

struct BojiCompactWaterCard220: View {
    let date: Date
    let owner: Int
    let schedule: DietSchedule218

    @EnvironmentObject private var store: AppStore
    @ObservedObject private var waterHealth = WaterHealth218.shared
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var activeSheet: WaterCompactSheet?
    @State private var lastTap = Date.distantPast
    @State private var wavePhase: Double = 0
    @State private var recentLoggedMl: Int? = nil

    private enum WaterCompactSheet: String, Identifiable {
        case waterDay, waterSettings, planSettings
        var id: String { rawValue }
    }

    private static let quickCups: [Int] = [150, 250, 350, 500]

    var body: some View {
        let plan = schedule.plan(date)
        let data = store.log(for: date).diet218 ?? DietDay218()
        let external = waterHealth.amount(date, id: owner)
        let isToday = ClubDates.calendar.isDateInToday(date)
        let goal = plan.goal
        let reached = goal > 0 && data.total >= goal
        let accent = reached ? BojiColor.emerald : BojiColor.timerAccent
        let ratio = goal > 0
            ? min(1.0, max(0.0, Double(data.total) / Double(goal)))
            : min(1.0, max(0.0, Double(data.total) / 2000.0))
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)

        Group {
            if !plan.showWater {
                Button {
                    BojiHaptics.selection()
                    restoreWaterCard()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "drop.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(BojiColor.timerAccent)
                        Text("饮水记录已关闭")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(BojiColor.textSecondary)
                        Spacer()
                        Text("恢复显示")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(BojiColor.timerAccent)
                            .padding(.horizontal, 11)
                            .frame(height: 28)
                            .background(BojiColor.timerAccent.opacity(0.12), in: Capsule())
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 54)
                    .bojiDS3Card()
                }
                .buttonStyle(.bojiTap)
            } else {
                ZStack(alignment: .bottom) {
                    if data.total > 0 {
                        BojiLiquidWaveShape(fillRatio: ratio, phase: wavePhase)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        accent.opacity(scheme == .dark ? 0.20 : 0.12),
                                        accent.opacity(scheme == .dark ? 0.08 : 0.04)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .animation(reduceMotion ? nil : .spring(response: 0.65, dampingFraction: 0.8), value: ratio)
                            .allowsHitTesting(false)
                    }

                    HStack(spacing: 12) {
                        Button {
                            BojiHaptics.tick()
                            activeSheet = .waterDay
                        } label: {
                            HStack(spacing: 12) {
                                ZStack {
                                    Circle()
                                        .fill(accent.opacity(0.14))
                                        .frame(width: 40, height: 40)
                                    Image(systemName: "drop.fill")
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundStyle(accent)
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text("今日饮水")
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(BojiColor.textSecondary)
                                        if reached {
                                            Text("已达标")
                                                .font(.system(size: 10.5, weight: .semibold))
                                                .foregroundStyle(BojiColor.emerald)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(BojiColor.emerald.opacity(0.14), in: Capsule())
                                        }
                                    }
                                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                                        Text("\(data.total)")
                                            .font(.system(size: 24, weight: .bold, design: .rounded).monospacedDigit())
                                            .foregroundStyle(BojiColor.textPrimary)
                                            .contentTransition(.numericText())
                                        Text(goal > 0 ? "/ \(goal) ml" : "ml")
                                            .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                                            .foregroundStyle(BojiColor.textSecondary)
                                        if external > 0 {
                                            Text("含健康 \(external)")
                                                .font(.system(size: 11))
                                                .foregroundStyle(BojiColor.textTertiary)
                                        }
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if !ClubDates.isFuture(date) {
                            Button {
                                guard isToday else {
                                    BojiHaptics.tick()
                                    activeSheet = .waterDay
                                    return
                                }
                                logCup(ml: plan.cup, plan: plan, data: data, rememberDefault: false)
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: recentLoggedMl != nil ? "checkmark" : "plus")
                                        .font(.system(size: 11, weight: .bold))
                                    Text(recentLoggedMl.map { "+\($0)" } ?? (isToday ? "\(plan.cup) ml" : "补记"))
                                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                                        .contentTransition(.numericText())
                                }
                                .foregroundStyle(accent)
                                .padding(.horizontal, 13)
                                .frame(height: 36)
                                .background(accent.opacity(scheme == .dark ? 0.22 : 0.13), in: Capsule())
                            }
                            .buttonStyle(.bojiTap)
                            .accessibilityIdentifier("water-add218")
                        }

                        Menu {
                            if isToday {
                                Section("快速记一杯") {
                                    ForEach(Self.quickCups, id: \.self) { ml in
                                        Button {
                                            logCup(ml: ml, plan: plan, data: data, rememberDefault: true)
                                        } label: {
                                            Label("\(ml) ml", systemImage: plan.cup == ml ? "checkmark" : "drop")
                                        }
                                    }
                                }
                                Divider()
                            }
                            Button { activeSheet = .waterDay } label: { Label("饮水明细", systemImage: "list.bullet.rectangle") }
                            Button { activeSheet = .waterSettings } label: { Label("饮水目标设置", systemImage: "slider.horizontal.3") }
                            Divider()
                            Button { activeSheet = .planSettings } label: { Label("开启饮食与轻断食计划", systemImage: "timer") }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(BojiColor.textSecondary)
                                .frame(width: 34, height: 34)
                                .background(BojiColor.subtleSurface, in: Circle())
                        }
                        .accessibilityLabel("饮水与饮食计划设置")
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                }
                .background(BojiColor.cardSurface, in: shape)
                .clipShape(shape)
                .overlay(
                    shape.strokeBorder(BojiColor.outline.opacity(scheme == .dark ? 0.42 : 0.32), lineWidth: 0.6)
                        .allowsHitTesting(false)
                )
            }
        }
        .sheet(item: $activeSheet) { page in
            NavigationStack {
                Group {
                    switch page {
                    case .waterDay:
                        WaterDay218(owner: owner, date: date)
                    case .waterSettings:
                        WaterSettings218(owner: owner, days: store.state.days)
                    case .planSettings:
                        DietPlanSettings218(owner: owner, days: store.state.days)
                    }
                }
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("关闭") { activeSheet = nil }
                    }
                }
            }
            .environmentObject(store)
            .environment(\.clubEmbeddedNavigation132, false)
            .environment(\.clubPushed132, false)
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
    }

    private func logCup(ml: Int, plan: DietPlan218, data: DietDay218, rememberDefault: Bool) {
        let now = Date()
        guard abs(now.timeIntervalSince(lastTap)) > 0.35 else { return }
        lastTap = now
        let cup = Water218(ml: ml, time: now)
        guard store.recordWater218(cup, on: date, owner: owner) else { return }
        if rememberDefault && ml != plan.cup {
            _ = store.updateDefaultWaterCup218(ml, owner: owner)
        }
        let nextTotal = store.log(for: date).diet218?.total ?? (data.total + ml)
        let justReached = plan.goal > 0 && data.total < plan.goal && nextTotal >= plan.goal
        BojiHaptics.waterDrop(reachedGoal: justReached)
        withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.65)) {
            recentLoggedMl = ml
            wavePhase += .pi * 1.2
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(900))
            withAnimation(.easeOut(duration: 0.2)) { recentLoggedMl = nil }
        }
        let day = date
        let accountOwner = owner
        BojiToastCenter.shared.show(
            justReached ? "饮水达标！+\(ml) ml" : "已记饮水 +\(ml) ml",
            detail: plan.goal > 0 ? "今日 \(nextTotal) / \(plan.goal) ml" : "今日共 \(nextTotal) ml",
            kind: .success,
            duration: 3.0,
            actionTitle: "撤销",
            action: { [weak store] in
                Task { @MainActor in
                    guard let store else { return }
                    var removed = cup
                    removed.deleted = true
                    _ = store.recordWater218(removed, on: day, owner: accountOwner, replacing: cup)
                }
            }
        )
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

// MARK: - 记录 → 身体：黄金卡 3「身体恢复与健康精要」+ 二级「全部健康指标」页

struct BojiBodyRecoverySummaryCard220: View {
    let date: Date
    let onSelectMetric: (B183BodyMetric) -> Void
    let onOpenSteps: () -> Void
    let onOpenAllMetrics: () -> Void
    let onConnectHealth: () -> Void

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var health: HealthDataService
    @ObservedObject private var insightsStore = B180BodyInsightsStore.shared

    private var insights: B180BodyInsights? { insightsStore.insights(for: date) }
    private var recovery: B180Recovery? { insights.map(B180Recovery.compute) }
    private var healthDay: HealthDay? { health.summary(for: date) ?? store.log(for: date).health }

    var body: some View {
        BojiCard {
            VStack(alignment: .leading, spacing: 14) {
                headerSection
                if health.enabled {
                    metricsGrid
                    Divider().overlay(BojiColor.divider)
                    allMetricsRow
                } else {
                    connectHealthBanner
                }
            }
        }
    }

    private var headerSection: some View {
        let score = recovery?.score
        let tint = B180BodyPalette.recoveryTint(score)
        let verdict: String = {
            if !health.enabled { return "连接 Apple 健康后自动评估" }
            if let s = score {
                if s >= 75 { return "恢复饱满，适合正常训练强度" }
                if s >= 50 { return "状态平稳，按计划推进" }
                return "疲劳累积，建议降低强度或休息"
            }
            if case .needsNights(let n) = recovery?.state {
                return "再佩戴睡眠 \(n) 晚建立个人恢复基线"
            }
            return "基于睡眠、静息心率与 HRV 的日常状态"
        }()

        return HStack(alignment: .center, spacing: 12) {
            BojiRecordCardHeader(
                title: "恢复与健康",
                symbol: "bolt.heart.fill",
                tint: tint,
                subtitle: verdict
            ) {
                if let s = score {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text("\(s)")
                            .font(.system(size: 24, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(tint)
                        Text("%")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(tint.opacity(0.8))
                    }
                }
            }
        }
    }

    private var metricsGrid: some View {
        let sleepVal: String = {
            if let h = recovery?.sleepHours, h > 0 { return String(format: "%.1f h", h) }
            if let h = (healthDay?.nightSleep ?? healthDay?.sleep)?.value, h > 0 { return String(format: "%.1f h", h) }
            return "—"
        }()

        let activeVal: String = {
            if let e = store.dayActiveEnergy(on: date, health: healthDay).totalKcal, e > 0 {
                return "\(Int(e.rounded())) kcal"
            }
            return "—"
        }()

        let rhrReading = B183MetricTile.reading(.rhr, date: date, insights: insights, health: health)
        // Swift 6.2 下扁平可选链 a?.metric?.value 会解包成非可选 Double，
        // 后面再 .map 会报 "value of type 'Double' has no member 'map'"，
        // 这里改成先把指标对象取出来，再读它的 .value。
        let rhrVal: String = {
            if let r = rhrReading { return "\(r.value) bpm" }
            if let m = healthDay?.restingHeartRate { return "\(Int(m.value.rounded())) bpm" }
            if let m = healthDay?.steps { return "\(Int(m.value.rounded()).formatted(.number.grouping(.automatic))) 步" }
            return "—"
        }()
        let showingStepsFallback = rhrReading == nil && healthDay?.restingHeartRate?.value == nil && (healthDay?.steps?.value ?? 0) > 0

        let hrvReading = B183MetricTile.reading(.hrv, date: date, insights: insights, health: health)
        let exerciseReading = B183MetricTile.reading(.exercise, date: date, insights: insights, health: health)
        let fourthIsExercise = hrvReading == nil && exerciseReading != nil
        let fourthVal = hrvReading.map { "\($0.value) ms" }
            ?? exerciseReading.map { "\($0.value) 分钟" }
            ?? "—"

        return LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            metricCell(title: "睡眠", symbol: "bed.double.fill", value: sleepVal, tint: B183BodyMetric.sleep.tint) {
                onSelectMetric(.sleep)
            }
            metricCell(title: "活动能量", symbol: "flame.fill", value: activeVal, tint: B183BodyMetric.energy.tint) {
                onSelectMetric(.energy)
            }
            metricCell(
                title: showingStepsFallback ? "步数" : "静息心率",
                symbol: showingStepsFallback ? "figure.walk" : "heart.fill",
                value: rhrVal,
                tint: showingStepsFallback ? BojiColor.emerald : B183BodyMetric.rhr.tint
            ) {
                if showingStepsFallback {
                    onOpenSteps()
                } else {
                    onSelectMetric(.rhr)
                }
            }
            metricCell(
                title: fourthIsExercise ? "运动时长" : "心率变异性",
                symbol: fourthIsExercise ? "figure.run" : "waveform.path.ecg",
                value: fourthVal,
                tint: fourthIsExercise ? B183BodyMetric.exercise.tint : B183BodyMetric.hrv.tint
            ) {
                onSelectMetric(fourthIsExercise ? .exercise : .hrv)
            }
        }
    }

    private func metricCell(title: String, symbol: String, value: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button {
            BojiHaptics.tick()
            action()
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: symbol)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(tint)
                    Text(title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(BojiColor.textSecondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(BojiColor.textTertiary)
                }
                Text(value)
                    .font(.system(size: 18, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(value == "—" ? BojiColor.zeroValueInk : BojiColor.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(BojiColor.subtleSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.bojiTap)
    }

    private var allMetricsRow: some View {
        Button {
            BojiHaptics.tick()
            onOpenAllMetrics()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "heart.text.square")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(BojiColor.textSecondary)
                Text("全部健康指标")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(BojiColor.textPrimary)
                Spacer()
                Text("睡眠 活动环 心肺与更多")
                    .font(.caption)
                    .foregroundStyle(BojiColor.textTertiary)
                    .lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(BojiColor.textTertiary)
            }
            .frame(height: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(.bojiTap)
        .accessibilityIdentifier("body_open_all_health_metrics")
    }

    private var connectHealthBanner: some View {
        HStack(spacing: 12) {
            Text("开启 Apple 健康后，可自动同步恢复度、睡眠、心率与活动数据。")
                .font(.caption)
                .foregroundStyle(BojiColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button("去连接") {
                BojiHaptics.tick()
                onConnectHealth()
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(Color.white)
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(BojiColor.actionBlue, in: Capsule())
            .buttonStyle(.bojiTap)
        }
    }
}

/// 二级页：全部 Apple 健康指标（收拢全部 12+ 项细粒度健康指标，让记录主屏保持克制清爽）。
struct BojiAllHealthMetricsPage220: View {
    let date: Date

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var health: HealthDataService
    @ObservedObject private var insightsStore = B180BodyInsightsStore.shared
    @State private var metricRoute: B183MetricDetailRoute?
    @State private var healthDetailKind: BojiHealthMetricDetailKind?
    @State private var showConnections = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                B180RecoveryCard(date: date, standaloneInSheet: true)

                if B180BodyCards.hasContent("body_rings", date: date, healthEnabled: health.enabled, health: health) {
                    B180ActivityRingsCard(date: date)
                }

                if B180BodyCards.hasContent("body_sleep", date: date, healthEnabled: health.enabled, health: health) {
                    B180BodyTile(
                        id: "body_sleep",
                        date: date,
                        onOpenSleep: { BojiHaptics.tick(); metricRoute = B183MetricDetailRoute(metric: .sleep) },
                        onOpenCardio: { BojiHaptics.tick(); metricRoute = B183MetricDetailRoute(metric: .cardio) }
                    )
                }

                if B180BodyCards.hasContent("body_cardio", date: date, healthEnabled: health.enabled, health: health) {
                    B180BodyTile(
                        id: "body_cardio",
                        date: date,
                        onOpenSleep: { BojiHaptics.tick(); metricRoute = B183MetricDetailRoute(metric: .sleep) },
                        onOpenCardio: { BojiHaptics.tick(); metricRoute = B183MetricDetailRoute(metric: .cardio) }
                    )
                }

                ForEach(B183BodyMetric.tileMetrics) { metric in
                    if B180BodyCards.hasContent(metric.cardID, date: date, healthEnabled: health.enabled, health: health) {
                        B183MetricTile(metric: metric, date: date) {
                            metricRoute = B183MetricDetailRoute(metric: metric)
                        }
                    }
                }

                if health.enabled {
                    dailyMovementHighlightsCard
                }

                Button {
                    BojiHaptics.tick()
                    showConnections = true
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "heart.circle.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(Color(red: 0.95, green: 0.30, blue: 0.36))
                        Text("Apple 健康数据权限与同步")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(BojiColor.textPrimary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(BojiColor.textTertiary)
                    }
                    .padding(16)
                    .bojiDS3Card()
                }
                .buttonStyle(.bojiTap)
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 32)
        }
        .background(Color.appBackground.ignoresSafeArea())
        .navigationTitle("全部健康指标")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: ClubDates.key(date)) {
            if health.enabled {
                await insightsStore.load(health: health, date: date)
            }
        }
        .bojiDestination(item: $metricRoute) { route in
            B183MetricDetailPage(
                metric: route.metric,
                date: date,
                extraLink: route.metric == .sleep
                    ? B183MetricDetailLink(title: "睡眠分期与时间线") { healthDetailKind = .sleep }
                    : (route.metric == .cardio ? B183MetricDetailLink(title: "心肺适能分级与历史") { healthDetailKind = .vo2Max } : nil)
            )
            .clubPushDestination132()
            .toolbar(.hidden, for: .tabBar)
        }
        .bojiDestination(item: $healthDetailKind) { kind in
            Group {
                if kind == .vo2Max {
                    BojiVO2MaxDetailSheet(anchorDate: date)
                } else {
                    BojiHealthMetricDetailSheet(kind: kind, anchorDate: date)
                }
            }
            .clubPushDestination132()
            .toolbar(.hidden, for: .tabBar)
        }
        .navigationDestination(isPresented: $showConnections) {
            HealthConnectionsView(date: date, embeddedInNavigation: true)
                .clubPushDestination132()
                .toolbar(.hidden, for: .tabBar)
        }
    }

    private var dailyMovementHighlightsCard: some View {
        let dayHealth = health.summary(for: date) ?? store.log(for: date).health
        let stepsStr: String = {
            guard let m = dayHealth?.steps else { return "—" }
            return "\(Int(m.value.rounded()).formatted(.number.grouping(.automatic))) 步"
        }()
        let distStr: String = {
            guard let m = dayHealth?.distanceKM else { return "—" }
            return String(format: "%.2f 公里", m.value)
        }()
        let flightsStr: String = {
            guard let m = dayHealth?.flightsClimbed else { return "—" }
            return "\(Int(m.value.rounded())) 层"
        }()

        return BojiCard {
            VStack(alignment: .leading, spacing: 0) {
                BojiRecordCardHeader(title: "日常活动", symbol: "figure.walk", tint: BojiColor.emerald)
                    .padding(.bottom, 10)

                movementRow(title: "步数", value: stepsStr, symbol: "figure.walk", tint: BojiColor.emerald) {
                    healthDetailKind = .steps
                }
                Divider().overlay(BojiColor.divider)
                movementRow(title: "步行与跑步距离", value: distStr, symbol: "map", tint: BojiColor.actionBlue) {
                    healthDetailKind = .distance
                }
                Divider().overlay(BojiColor.divider)
                movementRow(title: "已爬楼层", value: flightsStr, symbol: "stairs", tint: Color.orange) {
                    healthDetailKind = .flights
                }
            }
        }
    }

    private func movementRow(title: String, value: String, symbol: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button {
            BojiHaptics.tick()
            action()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 24)
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(BojiColor.textPrimary)
                Spacer()
                Text(value)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(value == "—" ? BojiColor.zeroValueInk : BojiColor.textSecondary)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(BojiColor.textTertiary)
            }
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.bojiTap)
    }
}

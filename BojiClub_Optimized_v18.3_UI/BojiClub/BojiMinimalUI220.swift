import SwiftUI
import UIKit
import CoreLocation

// MARK: - BUILD222：苹果原生液态玻璃交互与编辑美学组件层
// 1) 首页底部单张原生液态玻璃卡（收起态三栏精要 + 曜石黑开始训练 + 记一餐双键；1:1 跟手上滑展开老版本一屏全览）
// 2) 训练页「实时天气氛围微光与动效 + 全开 31 天圆形徽章日历 + 当日动作清单 + 底部悬浮 4 键液态玻璃栏」
// 3) 记录页「无框全幅铺开式」纯白 / 纯黑画布精要组件

// MARK: - 独立 120Hz 物理形变控制器（纯净苹果阻尼弹簧，零多余光圈特效）

@MainActor
final class BojiHomeDeckPhysics220: ObservableObject {
    /// 0 = 156pt 单张悬浮液态玻璃卡，1 = 77% 展开原生液态玻璃今日全览；支持橡皮筋微过冲 [-0.08 ... 1.06]
    @Published var progress: CGFloat = 0
    @Published var isExpanded: Bool = false
    @Published var isDragging: Bool = false

    private var dragStartProgress: CGFloat = 0
    private var crossedLatch: Bool = false

    func beginDrag() {
        isDragging = true
        dragStartProgress = isExpanded ? 1 : 0
        crossedLatch = isExpanded
        BojiHaptics.tick()
    }

    func updateDrag(translationY: CGFloat, travel: CGFloat) {
        guard travel > 10 else { return }
        let raw = dragStartProgress - (translationY / travel)
        let rubber: CGFloat
        if raw < 0 {
            rubber = raw * 0.20
        } else if raw > 1 {
            rubber = 1 + (raw - 1) * 0.16
        } else {
            rubber = raw
        }
        progress = max(-0.08, min(1.06, rubber))

        let threshold: CGFloat = dragStartProgress > 0.5 ? 0.72 : 0.26
        let nowOver = progress >= threshold
        if nowOver != crossedLatch {
            crossedLatch = nowOver
            BojiHaptics.latch()
        }
    }

    func endDrag(predictedTranslationY: CGFloat, travel: CGFloat, reduceMotion: Bool) {
        let predicted = dragStartProgress - (predictedTranslationY / max(10, travel))
        let shouldExpand = dragStartProgress > 0.5 ? (predicted > 0.68) : (predicted > 0.24)
        isDragging = false
        if shouldExpand {
            expand(reduceMotion: reduceMotion)
        } else {
            collapse(reduceMotion: reduceMotion)
        }
    }

    func expand(reduceMotion: Bool) {
        isExpanded = true
        isDragging = false
        BojiHaptics.selection()
        if reduceMotion {
            progress = 1
        } else {
            withAnimation(.spring(response: 0.42, dampingFraction: 0.84)) {
                progress = 1
            }
        }
    }

    func collapse(reduceMotion: Bool) {
        isExpanded = false
        isDragging = false
        BojiHaptics.tick()
        if reduceMotion {
            progress = 0
        } else {
            withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
                progress = 0
            }
        }
    }
}

// MARK: - 首页底部单张原生液态玻璃卡宿主（1B 极简双键 + 上滑 1:1 展开老版本今日全览）

struct BojiHomeMorphDeckHost220: View {
    @ObservedObject var physics: BojiHomeDeckPhysics220
    let screenHeight: CGFloat
    let maxWidth: CGFloat
    let compact: Bool
    let activeWorkout: ActiveWorkoutSnapshot?
    let exercises: [Exercise]
    let isTodayCompleted: Bool
    let trainingSetsDone: Int
    let trainingSetsTotal: Int
    let trainingValue: String
    let trainingUnit: String
    let trainingCaption: String
    let hasPlannedExercises: Bool
    let ledger: BojiEnergyLedger
    let protein: Double
    let carbs: Double
    let fat: Double
    let nutritionTarget: NutritionTarget
    let weightKG: Double?
    let weightDeltaCaption: String
    let todayHealth: HealthDay?
    let sleepHours: Double?
    let stepsCount: Int?
    let activeKcal: Int?
    let latestAIInsight: String?
    let onStartTraining: () -> Void
    let onOpenPlanPacks: () -> Void
    let onOpenCardio: () -> Void
    let onOpenTrainingTab: () -> Void
    let onQuickMeal: (String) -> Void
    let onOpenDietTab: () -> Void
    let onOpenTodayReport: () -> Void
    let onOpenLastWeekly: () -> Void
    let onOpenReports: () -> Void
    let onOpenLab: () -> Void
    let onOpenBodyEntry: () -> Void
    let onOpenBodyRecords: () -> Void
    let onOpenSense: () -> Void
    let onDockTopChanged: (CGFloat) -> Void

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var ai: AIService
    @EnvironmentObject private var weekly: WeeklyReviewService
    @EnvironmentObject private var health: HealthDataService
    @ObservedObject private var homeTiles = BojiHomeTilesStore.shared
    @ObservedObject private var bodyInsightsStore = B180BodyInsightsStore.shared
    @Environment(\.bojiTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var verticalDragLocked: Bool = false
    @State private var showTilesEditor: Bool = false

    private let collapsedHeight: CGFloat = 156
    private var expandedHeight: CGFloat {
        max(480, min(670, screenHeight * 0.77))
    }
    private var travelDistance: CGFloat {
        max(220, expandedHeight - collapsedHeight)
    }

    private var dailyUnread: Bool {
        B180ClubAIStatus.dailyUnread(store: store, ai: ai)
    }

    private var weeklyUnread: Bool {
        B180ClubAIStatus.weeklyUnread(store: store, ai: ai)
    }

    private var phaseTitle: String {
        if activeWorkout != nil { return "训练进行中" }
        if isTodayCompleted { return "今日已完成" }
        return "今天"
    }

    private var todayDateLabel: String {
        let weekday = ClubDates.calendar.component(.weekday, from: Date())
        let names = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        return "\(ClubDates.label(Date(), format: "M月d日")) \(names[max(0, min(6, weekday - 1))])"
    }

    var body: some View {
        let p = max(0, min(1.06, physics.progress))
        let showingMorph = p > 0.02 || physics.isDragging || physics.isExpanded

        ZStack(alignment: .bottom) {
            // 顶部柔和虚化遮罩：保留顶部舞台呼吸感，轻点任意处平滑缩回单张卡
            if p > 0.01 {
                ZStack {
                    Rectangle()
                        .fill(.ultraThinMaterial)
                        .opacity(min(0.64, Double(p) * 0.68))
                    Color.black
                        .opacity(min(0.20, Double(p) * 0.22))
                }
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {
                    physics.collapse(reduceMotion: reduceMotion)
                }
                .accessibilityLabel("收起面板")
            }

            // 收起态单张卡常驻 ZStack：上滑拖动期间绝不卸载，保证 1:1 垂直拖拽手势全程不断裂
            collapsedSingleCard
                .frame(maxWidth: maxWidth)
                .padding(.horizontal, 16)
                .padding(.bottom, compact ? 10 : 14)
                .opacity(showingMorph ? 0 : 1)
                .allowsHitTesting(!physics.isExpanded)
                .accessibilityHidden(showingMorph)
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { value in
                    if !showingMorph {
                        onDockTopChanged(value)
                    }
                }
                .zIndex(1)

            if showingMorph {
                morphingSheet(progress: p)
                    .frame(maxWidth: maxWidth)
                    .allowsHitTesting(physics.isExpanded)
                    .zIndex(2)
            }
        }
        .bojiOnChange(of: physics.isExpanded) { _, _ in
            verticalDragLocked = false
        }
        .sheet(isPresented: $showTilesEditor) {
            BojiHomeTilesEditorSheet(tilesStore: homeTiles)
        }
    }

    // MARK: 收起态：单张原生悬浮液态玻璃卡（三栏精要 + 曜石黑开始训练 + 记一餐双键）

    private var collapsedSingleCard: some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        return VStack(spacing: 0) {
            Button {
                physics.expand(reduceMotion: reduceMotion)
            } label: {
                HStack(spacing: 5) {
                    Capsule(style: .continuous)
                        .fill(BojiColor.textTertiary.opacity(0.34))
                        .frame(width: 32, height: 3.5)
                    Image(systemName: "chevron.compact.up")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(BojiColor.textTertiary.opacity(0.68))
                }
                .frame(maxWidth: .infinity)
                .frame(height: 22)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("home-dock-toggle")
            .accessibilityLabel("展开今日详细数据")
            .padding(.top, 4)

            threeColumnSummaryRow(inExpanded: false)
                .padding(.top, 2)

            Spacer(minLength: 6)

            dockActionRow(inExpanded: false)
                .padding(.horizontal, 14)
                .padding(.bottom, 10)
        }
        .frame(maxWidth: .infinity)
        .frame(height: collapsedHeight)
        .background {
            Color.clear
                .contentShape(shape)
                .onTapGesture {
                    physics.expand(reduceMotion: reduceMotion)
                }
        }
        .contentShape(shape)
        .clubFloatingGlass(in: shape)
        .simultaneousGesture(
            DragGesture(minimumDistance: 8, coordinateSpace: .global)
                .onChanged { value in
                    if !verticalDragLocked {
                        let dx = abs(value.translation.width)
                        let dy = abs(value.translation.height)
                        guard max(dx, dy) >= 8 else { return }
                        if dy >= dx * 0.85, value.translation.height < 0 {
                            verticalDragLocked = true
                            physics.beginDrag()
                        } else {
                            return
                        }
                    }
                    if verticalDragLocked {
                        physics.updateDrag(translationY: value.translation.height, travel: travelDistance)
                    }
                }
                .onEnded { value in
                    guard verticalDragLocked else { return }
                    verticalDragLocked = false
                    physics.endDrag(
                        predictedTranslationY: value.predictedEndTranslation.height,
                        travel: travelDistance,
                        reduceMotion: reduceMotion
                    )
                }
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home_deck_single_card")
    }

    // MARK: 展开态：1:1 原地生长为原生液态玻璃今日全览（复刻老版本一屏全览精髓）

    private func morphingSheet(progress p: CGFloat) -> some View {
        let clampedP = max(0, min(1, p))
        let rawHeight = collapsedHeight + (expandedHeight - collapsedHeight) * max(-0.08, p)
        let horizontalInset = 16 * max(0, 1 - min(1, p * 1.45))
        let topRadius = 28 + 6 * clampedP
        let bottomRadius = 28 * max(0, 1 - min(1, p * 1.6))
        let bottomMargin = (compact ? 10.0 : 14.0) * max(0, 1 - min(1, p * 1.6))
        let contentAlpha = max(0, min(1, (p - 0.14) / 0.48))
        let contentLift = (1 - clampedP) * 20
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: topRadius,
            bottomLeadingRadius: bottomRadius,
            bottomTrailingRadius: bottomRadius,
            topTrailingRadius: topRadius,
            style: .continuous
        )

        return ZStack(alignment: .top) {
            ZStack {
                Color.clear
                    .clubFloatingGlass(in: shape)
                shape
                    .fill(BojiColor.editorialCanvas.opacity(scheme == .dark ? 0.82 * clampedP : 0.88 * clampedP))
            }
            .clipShape(shape)
            .ignoresSafeArea(edges: clampedP > 0.75 ? .bottom : [])

            VStack(spacing: 0) {
                expandedHeader(contentAlpha: contentAlpha)
                    .contentShape(Rectangle())
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 6, coordinateSpace: .global)
                            .onChanged { value in
                                if !physics.isDragging { physics.beginDrag() }
                                physics.updateDrag(translationY: value.translation.height, travel: travelDistance)
                            }
                            .onEnded { value in
                                physics.endDrag(
                                    predictedTranslationY: value.predictedEndTranslation.height,
                                    travel: travelDistance,
                                    reduceMotion: reduceMotion
                                )
                            }
                    )

                if contentAlpha > 0.02 {
                    ScrollView(showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 18) {
                            expandedHealthTilesSection
                            Rectangle().fill(BojiColor.editorialHairline).frame(height: 0.5)
                            expandedNutritionSection
                            Rectangle().fill(BojiColor.editorialHairline).frame(height: 0.5)
                            expandedTrainingSection
                            Rectangle().fill(BojiColor.editorialHairline).frame(height: 0.5)
                            expandedClubAIAndDevicesSection
                        }
                        .padding(.horizontal, 18)
                        .padding(.top, 14)
                        .padding(.bottom, 18)
                    }
                    .opacity(contentAlpha)
                    .offset(y: contentLift)

                    // 底部吸底极简双键：与收起态完全一致，随时一键开练或记餐
                    dockActionRow(inExpanded: true)
                        .padding(.horizontal, 18)
                        .padding(.top, 10)
                        .padding(.bottom, 14)
                        .background {
                            LinearGradient(
                                stops: [
                                    .init(color: BojiColor.editorialCanvas.opacity(0.0), location: 0.0),
                                    .init(color: BojiColor.editorialCanvas.opacity(0.76), location: 0.45),
                                    .init(color: BojiColor.editorialCanvas.opacity(0.95), location: 1.0)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                            .ignoresSafeArea(edges: .bottom)
                            .allowsHitTesting(false)
                        }
                        .opacity(contentAlpha)
                }
            }
            .clipShape(shape)
        }
        .frame(maxWidth: .infinity)
        .frame(height: max(collapsedHeight * 0.9, rawHeight), alignment: .top)
        .padding(.horizontal, horizontalInset)
        .padding(.bottom, bottomMargin)
        .shadow(color: .black.opacity(scheme == .dark ? 0.42 : 0.14), radius: 28, y: -4)
    }

    private func expandedHeader(contentAlpha: CGFloat) -> some View {
        VStack(spacing: 8) {
            Capsule(style: .continuous)
                .fill(BojiColor.textTertiary.opacity(0.36))
                .frame(width: 38, height: 4.5)
                .padding(.top, 10)

            HStack(alignment: .center, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(phaseTitle)
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(BojiColor.textPrimary)
                    Text(todayDateLabel)
                        .font(.subheadline)
                        .foregroundStyle(BojiColor.textSecondary)
                }
                Spacer(minLength: 4)
                Button {
                    physics.collapse(reduceMotion: reduceMotion)
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(BojiColor.textSecondary)
                        .frame(width: 32, height: 32)
                        .bojiControlGlass(in: Circle(), interactive: true)
                }
                .buttonStyle(.bojiTap)
                .accessibilityLabel("收起面板")
            }
            .padding(.horizontal, 18)
            .opacity(max(0.35, contentAlpha))

            threeColumnSummaryRow(inExpanded: true)
                .padding(.horizontal, 4)
                .padding(.bottom, 8)

            Rectangle()
                .fill(BojiColor.editorialHairline)
                .frame(height: 0.5)
                .padding(.horizontal, 18)
                .opacity(contentAlpha)
        }
    }

    // MARK: 共享模块 1：经典三栏微数据带（训练 / 饮食 / 体重）

    private func threeColumnSummaryRow(inExpanded: Bool) -> some View {
        let calorieText = ledger.intake > 0
            ? Int(ledger.intake.rounded()).formatted(.number.grouping(.automatic))
            : "—"
        let weightText = weightKG.map { String(format: "%.1f", $0) } ?? "—"
        let bounds = ledger.rangeBounds

        return HStack(alignment: .top, spacing: 0) {
            summaryColumn(
                label: "训练",
                value: trainingValue,
                unit: trainingUnit,
                caption: trainingCaption,
                action: {
                    if inExpanded { physics.collapse(reduceMotion: reduceMotion) }
                    onOpenTrainingTab()
                }
            ) {
                BojiSegmentStrip(done: trainingSetsDone, total: trainingSetsTotal, tint: theme.accent)
            }

            Rectangle()
                .fill(BojiColor.editorialHairline)
                .frame(width: 0.5, height: 42)
                .padding(.top, 8)

            summaryColumn(
                label: "饮食",
                value: calorieText,
                unit: ledger.intake > 0 ? "kcal" : "",
                caption: ledger.shortHomeCaption,
                action: {
                    if inExpanded { physics.collapse(reduceMotion: reduceMotion) }
                    onOpenDietTab()
                }
            ) {
                BojiRangeScale(
                    value: ledger.intake,
                    low: bounds.low,
                    high: bounds.high,
                    tint: theme.nutrition
                )
            }

            Rectangle()
                .fill(BojiColor.editorialHairline)
                .frame(width: 0.5, height: 42)
                .padding(.top, 8)

            summaryColumn(
                label: "体重",
                value: weightText,
                unit: weightKG == nil ? "" : "kg",
                caption: weightDeltaCaption,
                action: {
                    if inExpanded { physics.collapse(reduceMotion: reduceMotion) }
                    onOpenBodyEntry()
                }
            ) {
                Color.clear
            }
        }
        .padding(.horizontal, 6)
    }

    private func summaryColumn<Visual: View>(
        label: String,
        value: String,
        unit: String,
        caption: String,
        action: @escaping () -> Void,
        @ViewBuilder visual: () -> Visual
    ) -> some View {
        Button {
            BojiHaptics.tick()
            action()
        } label: {
            VStack(alignment: .center, spacing: 2) {
                Text(label)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(BojiColor.textSecondary)
                    .lineLimit(1)
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(value)
                        .font(.system(size: 19, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(value == "—" ? BojiColor.zeroValueInk : BojiColor.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.74)
                    if !unit.isEmpty {
                        Text(unit)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(BojiColor.textTertiary)
                            .lineLimit(1)
                    }
                }
                visual()
                    .frame(height: 7)
                Text(caption)
                    .font(.system(size: 10.5))
                    .foregroundStyle(BojiColor.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.horizontal, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.bojiTap)
        .accessibilityElement(children: .combine)
    }

    // MARK: 共享模块 2：1B 极简双键操作栏（曜石黑开始训练 + 透明玻璃记一餐，长按展开更多记餐与喝水）

    private func dockActionRow(inExpanded: Bool) -> some View {
        let isActive = activeWorkout != nil
        let primaryLabel: String = isActive
            ? "继续训练"
            : (isTodayCompleted ? "查看训练" : (hasPlannedExercises ? "开始训练" : "自由开练"))
        let primaryIcon: String = isTodayCompleted
            ? "doc.text"
            : (hasPlannedExercises ? "play.fill" : "bolt.fill")

        return HStack(spacing: 8) {
            Button {
                BojiHaptics.tick()
                if inExpanded { physics.collapse(reduceMotion: reduceMotion) }
                if isTodayCompleted && activeWorkout == nil {
                    onOpenTrainingTab()
                } else {
                    onStartTraining()
                }
            } label: {
                HStack(spacing: 6) {
                    if isActive {
                        Circle()
                            .fill(BojiColor.emerald)
                            .frame(width: 7, height: 7)
                    } else {
                        Image(systemName: primaryIcon)
                            .font(.system(size: 13.5, weight: .semibold))
                    }
                    Text(primaryLabel)
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.86)
                }
                .foregroundStyle(BojiColor.invertedInk)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .bojiProminentGlass(in: Capsule(), interactive: true)
            }
            .buttonStyle(.bojiTap)
            .accessibilityIdentifier("home_deck_training_cta")

            Button {
                BojiHaptics.tick()
                triggerQuickMeal("照片", fromExpanded: inExpanded)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "camera.fill")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("记一餐")
                        .font(.system(size: 14.5, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(BojiColor.textPrimary)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 16)
                .frame(height: 44)
                .bojiControlGlass(in: Capsule(), interactive: true)
            }
            .buttonStyle(.bojiTap)
            .contextMenu {
                Button {
                    triggerQuickMeal("照片", fromExpanded: inExpanded)
                } label: {
                    Label("拍照记餐", systemImage: "camera.fill")
                }
                Button {
                    triggerQuickMeal("语音", fromExpanded: inExpanded)
                } label: {
                    Label("语音记餐", systemImage: "mic.fill")
                }
                Button {
                    triggerQuickMeal("文字", fromExpanded: inExpanded)
                } label: {
                    Label("文字记餐", systemImage: "square.and.pencil")
                }
                if store.editingAccountID != nil {
                    Divider()
                    Button {
                        logDefaultWaterCup()
                    } label: {
                        let cup = DietSchedule218(store.state.days).plan(Date()).cup
                        Label("快捷饮水 +\(cup) ml", systemImage: "drop.fill")
                    }
                }
            }
            .accessibilityLabel("记一餐，长按切换语音或文字记餐")
            .accessibilityIdentifier("home_quick_camera")
        }
        .clubGlassGroup(spacing: 8)
    }

    private func triggerQuickMeal(_ mode: String, fromExpanded: Bool) {
        if fromExpanded {
            physics.collapse(reduceMotion: reduceMotion)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
                onQuickMeal(mode)
            }
        } else {
            onQuickMeal(mode)
        }
    }

    private func logDefaultWaterCup() {
        guard let owner = store.editingAccountID else { return }
        let schedule = DietSchedule218(store.state.days)
        let plan = schedule.plan(Date())
        let prevTotal = store.log(for: Date()).diet218?.total ?? 0
        let cup = Water218(ml: plan.cup, time: Date())
        if store.recordWater218(cup, on: Date(), owner: owner) {
            let nextTotal = store.log(for: Date()).diet218?.total ?? (prevTotal + plan.cup)
            BojiHaptics.waterDrop(reachedGoal: plan.goal > 0 && prevTotal < plan.goal && nextTotal >= plan.goal)
            BojiToastCenter.shared.show("已记饮水 +\(plan.cup) ml", detail: "今日共 \(nextTotal) ml", kind: .success)
        }
    }

    // MARK: 展开态模块 1：老版本自定义 4 格健康微指标条（可点、可拖曳互换、长按替换）

    private var expandedHealthTilesSection: some View {
        HStack(spacing: 6) {
            ForEach(Array(homeTiles.tiles.enumerated()), id: \.element.id) { index, tile in
                Button {
                    BojiHaptics.tick()
                    handleTileTap(tile)
                } label: {
                    homeHealthTile(
                        icon: tile.icon,
                        label: tile.title,
                        value: tileValue(for: tile),
                        tint: tile.tint
                    )
                }
                .buttonStyle(.bojiTap)
                .draggable(tile.rawValue)
                .dropDestination(for: String.self) { items, _ in
                    guard let draggedRaw = items.first,
                          let dragged = BojiHomeTileKind(rawValue: draggedRaw),
                          dragged != tile else { return false }
                    BojiHaptics.selection()
                    withAnimation(.snappy) {
                        homeTiles.swap(dragged, with: tile)
                    }
                    return true
                }
                .contextMenu {
                    Menu("替换为其他指标") {
                        ForEach(BojiHomeTileKind.allCases) { candidate in
                            if candidate != tile {
                                Button {
                                    BojiHaptics.selection()
                                    withAnimation(.snappy) {
                                        homeTiles.replace(slot: index, with: candidate)
                                    }
                                } label: {
                                    Label(candidate.title, systemImage: candidate.icon)
                                }
                            }
                        }
                    }
                    Button {
                        BojiHaptics.tick()
                        showTilesEditor = true
                    } label: {
                        Label("自定义首页卡片", systemImage: "slider.horizontal.3")
                    }
                    Button(role: .destructive) {
                        BojiHaptics.selection()
                        withAnimation(.snappy) {
                            homeTiles.reset()
                        }
                    } label: {
                        Label("恢复默认指标", systemImage: "arrow.counterclockwise")
                    }
                }
            }
        }
        .accessibilityIdentifier("home_apple_health_strip")
    }

    private func homeHealthTile(icon: String, label: String, value: String, tint: Color) -> some View {
        let isEmpty = value == "—" || value == "未连接"
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(tint)
                Text(label)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(BojiColor.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            Text(value)
                .font(.system(size: 13.5, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(isEmpty ? BojiColor.zeroValueInk : BojiColor.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.74)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .bojiControlGlass(in: RoundedRectangle(cornerRadius: 15, style: .continuous), interactive: true)
    }

    private func tileValue(for tile: BojiHomeTileKind) -> String {
        switch tile {
        case .steps:
            if !health.enabled { return "未连接" }
            if let s = stepsCount, s > 0 { return s.formatted(.number.grouping(.automatic)) }
            return "—"
        case .activeEnergy:
            if let kcal = activeKcal, kcal > 0 { return "\(kcal)kcal" }
            return health.enabled ? "—" : "未连接"
        case .sleep:
            if !health.enabled { return "未连接" }
            if let h = sleepHours, h > 0 { return String(format: "%.1fh", h) }
            return "—"
        case .distance:
            if !health.enabled { return "未连接" }
            if let dist = todayHealth?.distanceKM?.value, dist > 0 {
                return String(format: "%.1fkm", dist)
            }
            return "—"
        case .heartRate:
            if !health.enabled { return "未连接" }
            if let rhr = todayHealth?.restingHeartRate?.value ?? bodyInsightsStore.insights(for: Date())?.rhrDaily.last?.value, rhr > 0 {
                return "\(Int(rhr.rounded()))bpm"
            }
            if let hr = todayHealth?.workouts.first?.averageHeartRate, hr > 0 {
                return "\(Int(hr.rounded()))bpm"
            }
            return "—"
        case .protein:
            return protein > 0 ? "\(Int(protein.rounded()))g" : "—"
        case .remainingKcal:
            let rem = max(0, Int(ledger.remaining.rounded()))
            return "\(rem)"
        case .weight:
            return weightKG.map { String(format: "%.1fkg", $0) } ?? "—"
        }
    }

    private func handleTileTap(_ tile: BojiHomeTileKind) {
        switch tile {
        case .steps, .activeEnergy, .sleep, .distance, .heartRate:
            if health.enabled {
                physics.collapse(reduceMotion: reduceMotion)
                onOpenBodyRecords()
            } else {
                Task { await health.connect(on: Date()) }
            }
        case .protein, .remainingKcal:
            physics.collapse(reduceMotion: reduceMotion)
            onOpenDietTab()
        case .weight:
            physics.collapse(reduceMotion: reduceMotion)
            onOpenBodyEntry()
        }
    }

    // MARK: 展开态模块 2：今日营养拆解 + 饮水快记 + 三模快记

    private var expandedNutritionSection: some View {
        let todayLog = store.log(for: Date())
        let schedule = DietSchedule218(store.state.days)
        let plan = schedule.plan(Date())
        let waterData = todayLog.diet218 ?? DietDay218()
        let reachedWater = plan.goal > 0 && waterData.total >= plan.goal
        let waterAccent = reachedWater ? BojiColor.emerald : BojiColor.timerAccent

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("今日营养拆解")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                Spacer()
                Button {
                    BojiHaptics.tick()
                    physics.collapse(reduceMotion: reduceMotion)
                    onOpenDietTab()
                } label: {
                    HStack(spacing: 3) {
                        Text("完整饮食")
                            .font(.caption.weight(.medium))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9.5, weight: .bold))
                    }
                    .foregroundStyle(BojiColor.textSecondary)
                }
                .buttonStyle(.bojiTap)
            }

            VStack(spacing: 8) {
                macroProgressBar(title: "蛋白", value: protein, target: nutritionTarget.targetProteinGrams, tint: BojiColor.macroProtein)
                macroProgressBar(title: "碳水", value: carbs, target: nutritionTarget.targetCarbsGrams, tint: BojiColor.macroCarbs)
                macroProgressBar(title: "脂肪", value: fat, target: nutritionTarget.targetFatGrams, tint: BojiColor.macroFat)
            }

            if store.editingAccountID != nil {
                HStack(spacing: 10) {
                    Image(systemName: "drop.fill")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(waterAccent)
                    Text("今日饮水")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(BojiColor.textSecondary)
                    Text(plan.goal > 0 ? "\(waterData.total) / \(plan.goal) ml" : "\(waterData.total) ml")
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .foregroundStyle(BojiColor.textPrimary)
                        .contentTransition(.numericText())
                    Spacer(minLength: 4)
                    Button {
                        logDefaultWaterCup()
                    } label: {
                        Text("+\(plan.cup) ml")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(waterAccent)
                            .padding(.horizontal, 12)
                            .frame(height: 30)
                            .bojiControlGlass(in: Capsule(), interactive: true)
                    }
                    .buttonStyle(.bojiTap)
                }
            }

            // 吸底栏已有「📷 记一餐」，此处仅放互补的语音与文字快记，零重复按钮
            HStack(spacing: 8) {
                compactMealShortcut(symbol: "mic.fill", title: "语音记餐", mode: "语音")
                compactMealShortcut(symbol: "square.and.pencil", title: "文字记餐", mode: "文字")
            }
            .clubGlassGroup(spacing: 8)

            if !todayLog.meals.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(todayLog.meals.prefix(3).enumerated()), id: \.element.id) { idx, meal in
                        Button {
                            BojiHaptics.tick()
                            physics.collapse(reduceMotion: reduceMotion)
                            onOpenDietTab()
                        } label: {
                            HStack(spacing: 10) {
                                if let fileURL = store.photoFile(for: meal) {
                                    BojiAsyncMealThumbView(fileURL: fileURL, size: 32, cornerRadius: 8)
                                        .frame(width: 32, height: 32)
                                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                } else {
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(Color.primary.opacity(0.06))
                                        .frame(width: 32, height: 32)
                                        .overlay {
                                            Image(systemName: "fork.knife")
                                                .font(.system(size: 11.5))
                                                .foregroundStyle(BojiColor.textTertiary)
                                        }
                                }
                                Text(meal.name)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(BojiColor.textPrimary)
                                    .lineLimit(1)
                                Spacer(minLength: 6)
                                Text(meal.hasNutrition ? "\(Int(meal.calories.rounded())) kcal" : "估测中")
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(meal.hasNutrition ? BojiColor.textSecondary : BojiColor.textTertiary)
                            }
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if idx < min(2, todayLog.meals.count - 1) {
                            Rectangle().fill(BojiColor.editorialHairline).frame(height: 0.5).padding(.leading, 42)
                        }
                    }
                }
            }
        }
    }

    private func macroProgressBar(title: String, value: Double, target: Double, tint: Color) -> some View {
        let ratio = target > 0 ? min(1.0, max(0.0, value / target)) : 0
        return HStack(spacing: 10) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(BojiColor.textSecondary)
                .frame(width: 28, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    if ratio > 0 {
                        Capsule()
                            .fill(tint)
                            .frame(width: max(5, geo.size.width * CGFloat(ratio)))
                    }
                }
            }
            .frame(height: 5.5)
            Text("\(Int(value.rounded()))/\(Int(target.rounded()))g")
                .font(.caption.monospacedDigit())
                .foregroundStyle(BojiColor.textSecondary)
                .frame(width: 72, alignment: .trailing)
        }
    }

    private func compactMealShortcut(symbol: String, title: String, mode: String) -> some View {
        Button {
            BojiHaptics.tick()
            triggerQuickMeal(mode, fromExpanded: true)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 12.5, weight: .semibold))
                Text(title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(BojiColor.textPrimary)
            .frame(maxWidth: .infinity)
            .frame(height: 38)
            .bojiControlGlass(in: Capsule(), interactive: true)
        }
        .buttonStyle(.bojiTap)
    }

    // MARK: 展开态模块 3：今日训练动作预览 + 训练包 / 跑步快捷入口

    private var expandedTrainingSection: some View {
        let previewRows = Array(exercises.prefix(4))
        let nextActiveIdx = exercises.firstIndex { $0.sets.contains { !$0.validCompletion } }

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("今日训练安排")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                Spacer()
                Button {
                    BojiHaptics.tick()
                    physics.collapse(reduceMotion: reduceMotion)
                    onOpenTrainingTab()
                } label: {
                    HStack(spacing: 3) {
                        Text(exercises.isEmpty ? "去训练页" : "全部 \(exercises.count) 动作")
                            .font(.caption.weight(.medium))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9.5, weight: .bold))
                    }
                    .foregroundStyle(BojiColor.textSecondary)
                }
                .buttonStyle(.bojiTap)
            }

            if !previewRows.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(previewRows.enumerated()), id: \.element.id) { idx, ex in
                        let done = ex.sets.filter(\.validCompletion).count
                        let total = ex.sets.count
                        let finished = total > 0 && done >= total
                        let isCurrent = nextActiveIdx == idx
                        let prevFinished = idx > 0 && {
                            let prev = previewRows[idx - 1]
                            return !prev.sets.isEmpty && prev.sets.allSatisfy(\.validCompletion)
                        }()
                        let isLastShown = idx == previewRows.count - 1 && exercises.count <= previewRows.count

                        Button {
                            BojiHaptics.tick()
                            physics.collapse(reduceMotion: reduceMotion)
                            onOpenTrainingTab()
                        } label: {
                            HStack(alignment: .center, spacing: 12) {
                                BojiTimelineNodeRail222(
                                    isFirst: idx == 0,
                                    isLast: isLastShown,
                                    isCompleted: finished,
                                    isCurrent: isCurrent,
                                    prevCompleted: prevFinished
                                )
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(ex.displayName)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(BojiColor.textPrimary)
                                        .lineLimit(1)
                                    Text(BojiTrainingEditorialHero220.exerciseDoseLine(ex))
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(BojiColor.textSecondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 6)
                                Text(done > 0 ? "\(done)/\(total)" : "\(total) 组")
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(finished ? BojiColor.emerald : BojiColor.textSecondary)
                            }
                            .frame(minHeight: 46)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            HStack(spacing: 8) {
                morphGlassTile(symbol: "square.stack.3d.up", title: "常用训练包", subtitle: "套用模板开练") {
                    physics.collapse(reduceMotion: reduceMotion)
                    onOpenPlanPacks()
                }
                morphGlassTile(symbol: "figure.run", title: "跑步与有氧", subtitle: "户外跑与器械") {
                    physics.collapse(reduceMotion: reduceMotion)
                    onOpenCardio()
                }
            }
            .clubGlassGroup(spacing: 8)
        }
    }

    // MARK: 展开态模块 4：Club AI 简报入口 + 穿戴设备连接状态

    private var expandedClubAIAndDevicesSection: some View {
        let hasUnread = dailyUnread || weeklyUnread
        let pendingCount = B180ClubAIStatus.pendingProposals(store: store, ai: ai, weekly: weekly)
        let aiSubtitle: String = {
            if dailyUnread { return "今日日报已生成，点击阅读" }
            if weeklyUnread { return "上周周报已就绪，点击查看" }
            if let insight = latestAIInsight, !insight.isEmpty { return insight }
            return "日报 周报与智能识别分析"
        }()

        return VStack(spacing: 0) {
            Button {
                BojiHaptics.tick()
                physics.collapse(reduceMotion: reduceMotion)
                if dailyUnread {
                    onOpenTodayReport()
                } else if weeklyUnread {
                    onOpenLastWeekly()
                } else {
                    onOpenLab()
                }
            } label: {
                HStack(spacing: 12) {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                            .frame(width: 28, height: 28)
                        if hasUnread || pendingCount > 0 {
                            Circle()
                                .fill(Color.red)
                                .frame(width: 7, height: 7)
                                .offset(x: 1, y: -1)
                        }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Club AI 实验室")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                        Text(aiSubtitle)
                            .font(.caption)
                            .foregroundStyle(BojiColor.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(BojiColor.textTertiary)
                }
                .frame(minHeight: 50)
                .contentShape(Rectangle())
            }
            .buttonStyle(.bojiTap)
            .accessibilityIdentifier("home_observation_hub")

            Rectangle().fill(BojiColor.editorialHairline).frame(height: 0.5)

            Button {
                BojiHaptics.tick()
                physics.collapse(reduceMotion: reduceMotion)
                onOpenSense()
            } label: {
                HStack(spacing: 12) {
                    BojiMinimalDeviceStatusDots220()
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(BojiColor.textTertiary)
                }
                .font(.caption)
                .frame(height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.bojiTap)
            .accessibilityLabel("设备状态，点击进入智能识别")

            Rectangle().fill(BojiColor.editorialHairline).frame(height: 0.5)

            Button {
                BojiHaptics.tick()
                physics.collapse(reduceMotion: reduceMotion)
                onOpenReports()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "doc.text")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(BojiColor.textSecondary)
                    Text("全部历史报告")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(BojiColor.textPrimary)
                    Spacer()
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

    private func morphGlassTile(symbol: String, title: String, subtitle: String, action: @escaping () -> Void) -> some View {
        Button {
            BojiHaptics.tick()
            action()
        } label: {
            HStack(spacing: 9) {
                Image(systemName: symbol)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(BojiColor.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .bojiControlGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous), interactive: true)
        }
        .buttonStyle(.bojiTap)
    }
}

/// 极简纵向节拍时间轴节点轨道（方案 C 核心，首页展开态与训练页共用统一美学语法）。
struct BojiTimelineNodeRail222: View {
    let isFirst: Bool
    let isLast: Bool
    let isCompleted: Bool
    let isCurrent: Bool
    let prevCompleted: Bool

    var body: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(isFirst ? Color.clear : (prevCompleted ? BojiColor.emerald.opacity(0.60) : BojiColor.editorialHairline))
                .frame(width: 1.5)
                .frame(maxHeight: .infinity)

            ZStack {
                if isCompleted {
                    Circle()
                        .fill(BojiColor.emerald)
                        .frame(width: 13, height: 13)
                    Image(systemName: "checkmark")
                        .font(.system(size: 7.5, weight: .bold))
                        .foregroundStyle(Color.white)
                } else if isCurrent {
                    Circle()
                        .fill(BojiColor.editorialCanvas)
                        .frame(width: 13, height: 13)
                    Circle()
                        .strokeBorder(BojiColor.timerAccent, lineWidth: 2)
                        .frame(width: 13, height: 13)
                    Circle()
                        .fill(BojiColor.timerAccent)
                        .frame(width: 5, height: 5)
                } else {
                    Circle()
                        .fill(BojiColor.editorialCanvas)
                        .frame(width: 10, height: 10)
                    Circle()
                        .strokeBorder(BojiColor.textTertiary.opacity(0.45), lineWidth: 1.5)
                        .frame(width: 10, height: 10)
                }
            }
            .frame(width: 18, height: 18)

            Rectangle()
                .fill(isLast ? Color.clear : (isCompleted ? BojiColor.emerald.opacity(0.60) : BojiColor.editorialHairline))
                .frame(width: 1.5)
                .frame(maxHeight: .infinity)
        }
        .frame(width: 18)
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

// MARK: - 训练页天气氛围服务（基于已有定位权限 + Open-Meteo 免费实时温湿度 + 30 分钟本地缓存 + 昼夜天光无感兜底）

struct BojiTrainingWeatherSnapshot222: Codable, Equatable, Sendable {
    let temperatureC: Double
    let apparentTemperatureC: Double
    let humidityPercent: Int
    let weatherCode: Int
    let isDay: Bool
    let fetchedAt: Date

    var symbolName: String {
        switch weatherCode {
        case 0, 1: return isDay ? "sun.max" : "moon.stars"
        case 2: return isDay ? "cloud.sun" : "cloud.moon"
        case 3: return "cloud"
        case 45, 48: return "cloud.fog"
        case 51...67, 80...82: return "cloud.rain"
        case 71...77, 85, 86: return "cloud.snow"
        case 95...99: return "cloud.bolt.rain"
        default: return isDay ? "cloud.sun" : "moon.stars"
        }
    }

    var trainingCue: String {
        switch weatherCode {
        case 51...67, 80...82, 95...99: return "宜室内练"
        case 71...77, 85, 86: return "防寒热身"
        default:
            if temperatureC >= 29 || apparentTemperatureC >= 31 { return "注意补水" }
            if humidityPercent >= 78 { return "湿热补水" }
            if temperatureC <= 8 { return "充分热身" }
            if humidityPercent <= 32 { return "干燥补水" }
            return isDay ? "体感舒适" : "夜练清凉"
        }
    }

    var compactReadout: String {
        "\(Int(temperatureC.rounded()))°  湿度 \(humidityPercent)%  \(trainingCue)"
    }

    func glowColors() -> (primary: Color, secondary: Color) {
        let hour = Calendar.current.component(.hour, from: Date())
        switch weatherCode {
        case 51...67, 80...82, 95...99:
            // 雨天：清冽雨雾青蓝（绝不灰暗脏污）
            return (Color(red: 0.34, green: 0.56, blue: 0.72), Color(red: 0.50, green: 0.66, blue: 0.80))
        case 71...77, 85, 86:
            // 雪天：冰霜珍珠蓝白
            return (Color(red: 0.54, green: 0.74, blue: 0.92), Color(red: 0.74, green: 0.86, blue: 0.96))
        case 3, 45, 48:
            // 多云阴雾：干净雾银灰蓝
            return (Color(red: 0.55, green: 0.65, blue: 0.76), Color(red: 0.72, green: 0.78, blue: 0.86))
        default:
            if temperatureC >= 29 {
                // 酷热晴天：暖琥珀微光
                return (Color(red: 0.94, green: 0.67, blue: 0.42), Color(red: 0.96, green: 0.80, blue: 0.54))
            }
            if !isDay {
                // 夜晚晴空：静谧月光银靛
                return (Color(red: 0.36, green: 0.45, blue: 0.74), Color(red: 0.56, green: 0.64, blue: 0.86))
            }
            if (16...19).contains(hour) {
                // 晴朗日落：晚霞暖杏珊瑚
                return (Color(red: 0.94, green: 0.62, blue: 0.48), Color(red: 0.74, green: 0.58, blue: 0.84))
            }
            if (5...9).contains(hour) {
                // 清晨晴空：晨曦杏桃微光
                return (Color(red: 0.94, green: 0.74, blue: 0.54), Color(red: 0.62, green: 0.78, blue: 0.92))
            }
            // 白天晴朗：晴空柔蓝配一丝暖阳金
            return (Color(red: 0.44, green: 0.68, blue: 0.92), Color(red: 0.92, green: 0.78, blue: 0.54))
        }
    }

    var skyKind: BojiTrainingSkyKind222 {
        let hour = Calendar.current.component(.hour, from: Date())
        switch weatherCode {
        case 95...99:
            return .rain(heavy: true, thunder: true)
        case 63, 65, 67, 81, 82:
            return .rain(heavy: true, thunder: false)
        case 51...62, 66, 80:
            return .rain(heavy: false, thunder: false)
        case 71...77, 85, 86:
            return .snow
        case 3, 45, 48:
            return .cloudyFog(isDay: isDay)
        case 2:
            return .partlyCloudy(isDay: isDay)
        default:
            if !isDay { return .clearNight }
            if temperatureC >= 29 { return .clearDay(hot: true) }
            if (5...8).contains(hour) || (17...19).contains(hour) { return .sunriseSunset }
            return .clearDay(hot: false)
        }
    }
}

/// 顶部天象动态场景分类（Apple Weather 克制高级微动效）。
enum BojiTrainingSkyKind222: Hashable, Equatable, Sendable {
    case clearDay(hot: Bool)
    case sunriseSunset
    case partlyCloudy(isDay: Bool)
    case cloudyFog(isDay: Bool)
    case rain(heavy: Bool, thunder: Bool)
    case snow
    case clearNight

    var frameInterval: TimeInterval {
        switch self {
        case .rain: return 1.0 / 45.0
        default: return 1.0 / 24.0
        }
    }
}

private struct BojiOpenMeteoResponse222: Decodable, Sendable {
    struct Current: Decodable, Sendable {
        let temperature_2m: Double
        let relative_humidity_2m: Double
        let apparent_temperature: Double?
        let weather_code: Int
        let is_day: Int?
    }
    let current: Current
}

@MainActor
final class BojiTrainingWeatherService222: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = BojiTrainingWeatherService222()

    @Published private(set) var snapshot: BojiTrainingWeatherSnapshot222?
    @Published private(set) var authStatus: CLAuthorizationStatus = .notDetermined
    @Published private(set) var isRefreshing: Bool = false

    private let manager = CLLocationManager()
    private let cacheKey = "boji.training.weather.snapshot.v1"
    private let cacheTTL: TimeInterval = 30 * 60
    private var fetchTask: Task<Void, Never>?
    private var fetchSerial: UInt64 = 0

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        authStatus = manager.authorizationStatus
        if let data = UserDefaults.standard.data(forKey: cacheKey),
           let cached = try? JSONDecoder().decode(BojiTrainingWeatherSnapshot222.self, from: data),
           Date().timeIntervalSince(cached.fetchedAt) < 6 * 3600 {
            snapshot = cached
        }
    }

    var isAuthorized: Bool {
        authStatus == .authorizedWhenInUse || authStatus == .authorizedAlways
    }

    var canPromptLocation: Bool {
        authStatus == .notDetermined
    }

    /// 静默刷新：仅当用户已授予定位权限且缓存过期时获取实时天气，绝不主动弹权限框打扰。
    func refreshIfAuthorized(force: Bool = false) {
        authStatus = manager.authorizationStatus
        guard isAuthorized else { return }
        if !force, let snap = snapshot, Date().timeIntervalSince(snap.fetchedAt) < cacheTTL {
            return
        }
        if let recent = manager.location, abs(recent.timestamp.timeIntervalSinceNow) < 3600 {
            fetchWeather(lat: recent.coordinate.latitude, lon: recent.coordinate.longitude)
        } else {
            isRefreshing = true
            manager.requestLocation()
        }
    }

    /// 用户主动轻点角落微字时才请求「使用 App 期间定位」权限并加载当地天气。
    func requestLocationAndRefresh() {
        authStatus = manager.authorizationStatus
        if isAuthorized {
            refreshIfAuthorized(force: true)
        } else if authStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        }
    }

    /// 当地实时天气光晕色；未授予定位或离线时无缝兜底为昼夜自然天光。
    func currentGlowColors(hour: Int = Calendar.current.component(.hour, from: Date())) -> (primary: Color, secondary: Color) {
        if let snapshot {
            return snapshot.glowColors()
        }
        switch hour {
        case 5..<10:
            return (Color(red: 0.94, green: 0.74, blue: 0.56), Color(red: 0.64, green: 0.78, blue: 0.92))
        case 10..<16:
            return (Color(red: 0.46, green: 0.68, blue: 0.90), Color(red: 0.74, green: 0.84, blue: 0.94))
        case 16..<20:
            return (Color(red: 0.94, green: 0.64, blue: 0.48), Color(red: 0.74, green: 0.60, blue: 0.84))
        default:
            return (Color(red: 0.36, green: 0.46, blue: 0.74), Color(red: 0.56, green: 0.64, blue: 0.86))
        }
    }

    /// 当地实时天象场景；未授予定位时无缝回落到当前时段的晴空 / 晨暮 / 静夜星辰。
    func currentSkyKind(hour: Int = Calendar.current.component(.hour, from: Date())) -> BojiTrainingSkyKind222 {
        if let snapshot {
            return snapshot.skyKind
        }
        switch hour {
        case 5..<9, 17..<20:
            return .sunriseSunset
        case 9..<17:
            return .clearDay(hot: false)
        default:
            return .clearNight
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.authStatus = status
            if self.isAuthorized {
                self.refreshIfAuthorized(force: true)
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        let lat = loc.coordinate.latitude
        let lon = loc.coordinate.longitude
        Task { @MainActor [weak self] in
            self?.fetchWeather(lat: lat, lon: lon)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor [weak self] in
            guard let self, self.fetchTask == nil else { return }
            self.isRefreshing = false
        }
    }

    private func fetchWeather(lat: Double, lon: Double) {
        fetchTask?.cancel()
        fetchSerial &+= 1
        let token = fetchSerial
        isRefreshing = true
        let posix = Locale(identifier: "en_US_POSIX")
        let latStr = String(format: "%.3f", locale: posix, lat)
        let lonStr = String(format: "%.3f", locale: posix, lon)
        guard let url = URL(string: "https://api.open-meteo.com/v1/forecast?latitude=\(latStr)&longitude=\(lonStr)&current=temperature_2m,relative_humidity_2m,apparent_temperature,weather_code,is_day&timezone=auto") else {
            isRefreshing = false
            return
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        fetchTask = Task { [weak self] in
            defer {
                if let self, self.fetchSerial == token {
                    self.isRefreshing = false
                    self.fetchTask = nil
                }
            }
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  !Task.isCancelled,
                  let http = response as? HTTPURLResponse,
                  (200...299).contains(http.statusCode),
                  let decoded = try? JSONDecoder().decode(BojiOpenMeteoResponse222.self, from: data) else {
                return
            }
            let c = decoded.current
            let snap = BojiTrainingWeatherSnapshot222(
                temperatureC: c.temperature_2m,
                apparentTemperatureC: c.apparent_temperature ?? c.temperature_2m,
                humidityPercent: max(0, min(100, Int(c.relative_humidity_2m.rounded()))),
                weatherCode: c.weather_code,
                isDay: (c.is_day ?? 1) != 0,
                fetchedAt: Date()
            )
            guard let self, self.fetchSerial == token else { return }
            self.snapshot = snap
            if let encoded = try? JSONEncoder().encode(snap) {
                UserDefaults.standard.set(encoded, forKey: self.cacheKey)
            }
        }
    }
}

// MARK: - 训练页顶部动态天气氛围微光层（Apple Weather 克制高级风：实时天光 + 晴阳/晚霞/浮云/雨丝/飘雪/星尘 Canvas）

struct BojiTrainingTopAtmosphere222: View {
    var isActive: Bool = true

    @ObservedObject private var weather = BojiTrainingWeatherService222.shared
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var circadianHour: Int = Calendar.current.component(.hour, from: Date())

    var body: some View {
        let palette = weather.currentGlowColors(hour: circadianHour)
        let skyKind = weather.currentSkyKind(hour: circadianHour)
        let primaryPeak = scheme == .dark ? 0.20 : 0.25
        let secondaryPeak = scheme == .dark ? 0.11 : 0.14
        let paused = !isActive || scenePhase != .active || reduceMotion

        ZStack(alignment: .top) {
            ZStack(alignment: .top) {
                LinearGradient(
                    stops: [
                        .init(color: palette.primary.opacity(primaryPeak), location: 0.0),
                        .init(color: palette.secondary.opacity(secondaryPeak), location: 0.46),
                        .init(color: BojiColor.editorialCanvas.opacity(0.0), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                RadialGradient(
                    colors: [
                        palette.primary.opacity(primaryPeak * 0.86),
                        Color.clear
                    ],
                    center: UnitPoint(x: 0.66, y: 0.08),
                    startRadius: 12,
                    endRadius: 240
                )
            }
            .animation(.easeInOut(duration: 0.9), value: weather.snapshot)
            .animation(.easeInOut(duration: 0.9), value: circadianHour)

            ZStack {
                BojiTrainingWeatherEffectsCanvas222(
                    kind: skyKind,
                    isDark: scheme == .dark,
                    paused: paused
                )
                .id(skyKind)
                .transition(.opacity)
            }
            .animation(.easeInOut(duration: 0.7), value: skyKind)
        }
        .frame(height: 300)
        .ignoresSafeArea(edges: .top)
        .allowsHitTesting(false)
        .onAppear {
            circadianHour = Calendar.current.component(.hour, from: Date())
            weather.refreshIfAuthorized()
        }
        .bojiOnChange(of: scenePhase) { _, phase in
            if phase == .active {
                circadianHour = Calendar.current.component(.hour, from: Date())
                weather.refreshIfAuthorized()
            }
        }
    }
}

private struct BojiSkyParticleSeed222: Sendable {
    let x: Double
    let y: Double
    let speed: Double
    let scale: Double
    let phase: Double
    let depth: Double

    static func make(count: Int, salt: UInt64) -> [BojiSkyParticleSeed222] {
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15 ^ salt
        func nextUnit() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            let top = (state >> 11) & 0x001F_FFFF_FFFF_FFFF
            return Double(top) / Double(0x0020_0000_0000_0000)
        }
        var items: [BojiSkyParticleSeed222] = []
        items.reserveCapacity(count)
        for _ in 0..<count {
            let x = nextUnit()
            let y = nextUnit()
            let depth = 0.28 + nextUnit() * 0.72
            let speed = 0.65 + depth * 0.70
            let scale = 0.60 + depth * 0.65
            let phase = nextUnit() * .pi * 2.0
            items.append(BojiSkyParticleSeed222(x: x, y: y, speed: speed, scale: scale, phase: phase, depth: depth))
        }
        return items
    }
}

/// 顶部天象微动效 Metal Canvas（克制苹果天气风格，全垂直羽化消融，零视图树重算，切页/后台/减动效自动暂停）。
private struct BojiTrainingWeatherEffectsCanvas222: View {
    let kind: BojiTrainingSkyKind222
    let isDark: Bool
    let paused: Bool

    @State private var epoch = Date()

    private static let rainSeeds = BojiSkyParticleSeed222.make(count: 42, salt: 0xA101)
    private static let snowSeeds = BojiSkyParticleSeed222.make(count: 26, salt: 0xB202)
    private static let starSeeds = BojiSkyParticleSeed222.make(count: 18, salt: 0xC303)
    private static let cloudSeeds = BojiSkyParticleSeed222.make(count: 7, salt: 0xD404)
    private static let bokehSeeds = BojiSkyParticleSeed222.make(count: 6, salt: 0xE505)

    var body: some View {
        TimelineView(.animation(minimumInterval: kind.frameInterval, paused: paused)) { timeline in
            let elapsed = max(0.0, timeline.date.timeIntervalSince(epoch))
            Canvas { context, size in
                guard size.width > 10, size.height > 10 else { return }
                switch kind {
                case .clearDay(let hot):
                    drawClearDay(context: &context, size: size, t: elapsed, hot: hot, intensity: 1.0)
                case .sunriseSunset:
                    drawSunriseSunset(context: &context, size: size, t: elapsed)
                case .partlyCloudy(let isDay):
                    if isDay {
                        drawClearDay(context: &context, size: size, t: elapsed, hot: false, intensity: 0.65)
                    } else {
                        drawClearNight(context: &context, size: size, t: elapsed, includeMoon: true)
                    }
                    drawCloudLayer(context: &context, size: size, t: elapsed, count: 4, isDay: isDay, dense: false)
                case .cloudyFog(let isDay):
                    drawCloudLayer(context: &context, size: size, t: elapsed, count: 6, isDay: isDay, dense: true)
                case .rain(let heavy, let thunder):
                    drawCloudLayer(context: &context, size: size, t: elapsed, count: 3, isDay: true, dense: false)
                    drawRain(context: &context, size: size, t: elapsed, heavy: heavy, thunder: thunder)
                case .snow:
                    drawCloudLayer(context: &context, size: size, t: elapsed, count: 3, isDay: true, dense: false)
                    drawSnow(context: &context, size: size, t: elapsed)
                case .clearNight:
                    drawClearNight(context: &context, size: size, t: elapsed, includeMoon: true)
                }
            }
            .mask {
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0.0),
                        .init(color: .black.opacity(0.92), location: 0.48),
                        .init(color: .black.opacity(0.32), location: 0.78),
                        .init(color: .clear, location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
    }

    // 1. 晴天白天：右上暖阳体积光 + 3 道极淡斜射光束 + 慢漂柔光斑
    private func drawClearDay(context: inout GraphicsContext, size: CGSize, t: Double, hot: Bool, intensity: Double) {
        let sunX = size.width * 0.80
        let sunY: CGFloat = 22
        let sunOrigin = CGPoint(x: sunX, y: sunY)
        let pulse = 1.0 + 0.07 * sin(t * 0.55)
        let sunTint = hot
            ? Color(red: 1.0, green: 0.78, blue: 0.42)
            : Color(red: 1.0, green: 0.90, blue: 0.66)

        // 暖阳内核柔晕
        let coreRadius = CGFloat(135.0 * pulse)
        let coreRect = CGRect(x: sunX - coreRadius, y: sunY - coreRadius, width: coreRadius * 2, height: coreRadius * 2)
        let coreAlpha = (isDark ? 0.14 : 0.24) * intensity
        let coreGrad = Gradient(colors: [
            Color.white.opacity(coreAlpha * 0.95),
            sunTint.opacity(coreAlpha * 0.65),
            sunTint.opacity(0.0)
        ])
        context.fill(
            Path(ellipseIn: coreRect),
            with: .radialGradient(coreGrad, center: sunOrigin, startRadius: 0, endRadius: coreRadius)
        )

        // 3 道斜射日光束（极轻呼吸，不抢眼）
        let rayAngles: [Double] = [2.08, 2.34, 2.60]
        let rayPeriods: [Double] = [0.42, 0.31, 0.25]
        let raySpreads: [Double] = [0.11, 0.14, 0.10]
        let rayLength = size.height * 0.92

        for idx in 0..<rayAngles.count {
            let drift = sin(t * rayPeriods[idx] + Double(idx) * 1.7)
            let angle = rayAngles[idx] + drift * 0.035
            let halfSpread = raySpreads[idx]
            let breathe = 0.72 + 0.28 * sin(t * rayPeriods[idx] * 1.3 + Double(idx) * 2.1)
            let rayAlpha = (isDark ? 0.075 : 0.125) * breathe * intensity

            let nearDist: CGFloat = 14
            let a1 = angle - halfSpread
            let a2 = angle + halfSpread
            let p1 = CGPoint(x: sunX + CGFloat(cos(a1)) * nearDist, y: sunY + CGFloat(sin(a1)) * nearDist)
            let p2 = CGPoint(x: sunX + CGFloat(cos(a2)) * nearDist, y: sunY + CGFloat(sin(a2)) * nearDist)
            let p3 = CGPoint(x: sunX + CGFloat(cos(a2)) * rayLength, y: sunY + CGFloat(sin(a2)) * rayLength)
            let p4 = CGPoint(x: sunX + CGFloat(cos(a1)) * rayLength, y: sunY + CGFloat(sin(a1)) * rayLength)

            var rayPath = Path()
            rayPath.move(to: p1)
            rayPath.addLine(to: p2)
            rayPath.addLine(to: p3)
            rayPath.addLine(to: p4)
            rayPath.closeSubpath()

            let rayEnd = CGPoint(x: sunX + CGFloat(cos(angle)) * rayLength, y: sunY + CGFloat(sin(angle)) * rayLength)
            let rayGrad = Gradient(colors: [
                sunTint.opacity(rayAlpha),
                sunTint.opacity(rayAlpha * 0.35),
                sunTint.opacity(0.0)
            ])
            context.fill(rayPath, with: .linearGradient(rayGrad, startPoint: sunOrigin, endPoint: rayEnd))
        }

        // 极轻慢漂日光光斑（Lens Bokeh）
        for seed in Self.bokehSeeds {
            let progress = (seed.x + t * 0.012 * seed.speed).truncatingRemainder(dividingBy: 1.0)
            let bx = sunX - CGFloat(progress) * size.width * 0.62
            let by = sunY + CGFloat(progress) * size.height * 0.64 + CGFloat(sin(t * 0.4 + seed.phase) * 6.0)
            let br = CGFloat(14.0 + seed.scale * 16.0)
            let edgeFade = sin(progress * .pi)
            let alpha = (isDark ? 0.07 : 0.13) * edgeFade * intensity
            let rect = CGRect(x: bx - br, y: by - br, width: br * 2, height: br * 2)
            let grad = Gradient(colors: [
                Color.white.opacity(alpha),
                sunTint.opacity(alpha * 0.5),
                Color.clear
            ])
            context.fill(
                Path(ellipseIn: rect),
                with: .radialGradient(grad, center: CGPoint(x: bx, y: by), startRadius: 0, endRadius: br)
            )
        }
    }

    // 2. 晨曦 / 傍晚晚霞：低角度暖阳柔晕 + 极缓流动霞光云带
    private func drawSunriseSunset(context: inout GraphicsContext, size: CGSize, t: Double) {
        let sunX = size.width * 0.74
        let sunY: CGFloat = 46
        let pulse = 1.0 + 0.06 * sin(t * 0.45)
        let r = CGFloat(140.0 * pulse)
        let peach = Color(red: 1.0, green: 0.74, blue: 0.54)
        let rose = Color(red: 0.90, green: 0.58, blue: 0.74)

        let haloRect = CGRect(x: sunX - r, y: sunY - r, width: r * 2, height: r * 2)
        let haloAlpha = isDark ? 0.14 : 0.22
        context.fill(
            Path(ellipseIn: haloRect),
            with: .radialGradient(
                Gradient(colors: [peach.opacity(haloAlpha), rose.opacity(haloAlpha * 0.35), Color.clear]),
                center: CGPoint(x: sunX, y: sunY),
                startRadius: 0,
                endRadius: r
            )
        )

        // 3 条高空慢流晚霞轻带
        let bandY: [CGFloat] = [54, 108, 152]
        for idx in 0..<bandY.count {
            let shift = CGFloat(sin(t * (0.16 + Double(idx) * 0.04) + Double(idx) * 1.9) * 32.0)
            let cx = size.width * (0.28 + CGFloat(idx) * 0.22) + shift
            let cy = bandY[idx]
            let rx = size.width * (0.34 + CGFloat(idx) * 0.05)
            let ry: CGFloat = 24 + CGFloat(idx) * 4
            let rect = CGRect(x: cx - rx, y: cy - ry, width: rx * 2, height: ry * 2)
            let bandColor = idx % 2 == 0 ? peach : rose
            let alpha = isDark ? 0.08 : 0.11
            context.fill(
                Path(ellipseIn: rect),
                with: .radialGradient(
                    Gradient(colors: [bandColor.opacity(alpha), Color.clear]),
                    center: CGPoint(x: cx, y: cy),
                    startRadius: 0,
                    endRadius: rx
                )
            )
        }
    }

    // 3. 多云 / 阴雾：丝绒高空薄云极缓横向漂移
    private func drawCloudLayer(context: inout GraphicsContext, size: CGSize, t: Double, count: Int, isDay: Bool, dense: Bool) {
        let totalW = Double(size.width) + 280.0
        let activeCount = min(count, Self.cloudSeeds.count)
        let baseLight = isDay
            ? Color(red: 0.42, green: 0.54, blue: 0.68)
            : Color(red: 0.36, green: 0.44, blue: 0.66)
        let puffColor = isDark ? Color.white : (dense ? baseLight : Color.white)

        for idx in 0..<activeCount {
            let seed = Self.cloudSeeds[idx]
            let travel = (seed.x * totalW + t * (5.5 + seed.speed * 4.5)).truncatingRemainder(dividingBy: totalW)
            let cx = CGFloat(travel - 140.0)
            let cy = CGFloat(24.0 + seed.y * 126.0)
            let rx = CGFloat((dense ? 105.0 : 88.0) * seed.scale)
            let ry = CGFloat((dense ? 34.0 : 28.0) * seed.scale)
            let alpha = (isDark ? (dense ? 0.095 : 0.065) : (dense ? 0.115 : 0.24)) * seed.depth

            let rect = CGRect(x: cx - rx, y: cy - ry, width: rx * 2, height: ry * 2)
            context.fill(
                Path(ellipseIn: rect),
                with: .radialGradient(
                    Gradient(colors: [puffColor.opacity(alpha), puffColor.opacity(alpha * 0.35), Color.clear]),
                    center: CGPoint(x: cx, y: cy),
                    startRadius: 0,
                    endRadius: rx
                )
            )

            // 二次小云瓣增加真实层次
            let subX = cx + rx * 0.38
            let subY = cy - ry * 0.22
            let subRx = rx * 0.62
            let subRy = ry * 0.72
            let subRect = CGRect(x: subX - subRx, y: subY - subRy, width: subRx * 2, height: subRy * 2)
            context.fill(
                Path(ellipseIn: subRect),
                with: .radialGradient(
                    Gradient(colors: [puffColor.opacity(alpha * 0.75), Color.clear]),
                    center: CGPoint(x: subX, y: subY),
                    startRadius: 0,
                    endRadius: subRx
                )
            )
        }
    }

    // 4. 下雨 / 阵雨 / 雷雨：多景深渐隐细长微斜雨丝 + 偶尔柔白远景天光闪电
    private func drawRain(context: inout GraphicsContext, size: CGSize, t: Double, heavy: Bool, thunder: Bool) {
        let dropCount = heavy ? 40 : 24
        let fallSpan = Double(size.height) + 70.0
        let streakColor = isDark
            ? Color(red: 0.78, green: 0.89, blue: 0.99)
            : Color(red: 0.24, green: 0.45, blue: 0.64)

        let spanX = Double(size.width) + 60.0
        for idx in 0..<min(dropCount, Self.rainSeeds.count) {
            let seed = Self.rainSeeds[idx]
            let velocity = (heavy ? 215.0 : 165.0) * seed.speed
            let yPos = (seed.y * fallSpan + t * velocity).truncatingRemainder(dividingBy: fallSpan) - 35.0
            let driftX = yPos * 0.16
            let rawX = seed.x * spanX - driftX
            let modX = rawX.truncatingRemainder(dividingBy: spanX)
            let wrappedX = (modX < 0 ? modX + spanX : modX) - 20.0

            let length = CGFloat((heavy ? 22.0 : 16.0) + seed.depth * 14.0)
            let lineWidth = CGFloat(0.65 + seed.depth * 0.65)
            let alpha = (isDark ? 0.16 : 0.15) + seed.depth * (isDark ? 0.18 : 0.15)

            let head = CGPoint(x: CGFloat(wrappedX), y: CGFloat(yPos))
            let tail = CGPoint(x: head.x + length * 0.16, y: head.y - length)

            var path = Path()
            path.move(to: tail)
            path.addLine(to: head)

            let grad = Gradient(colors: [streakColor.opacity(0.0), streakColor.opacity(alpha)])
            context.stroke(
                path,
                with: .linearGradient(grad, startPoint: tail, endPoint: head),
                style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
            )
        }

        // 雷雨偶发极轻柔云间闪光（周期约 11 秒，温和双闪不刺眼）
        if thunder {
            let cycle = t.truncatingRemainder(dividingBy: 11.4)
            var flash: Double = 0.0
            if cycle > 3.2 && cycle < 3.42 {
                flash = sin(((cycle - 3.2) / 0.22) * .pi)
            } else if cycle > 3.50 && cycle < 3.68 {
                flash = sin(((cycle - 3.50) / 0.18) * .pi) * 0.65
            }
            if flash > 0.01 {
                let fx = size.width * 0.34
                let fy: CGFloat = 28
                let fr = size.width * 0.65
                let rect = CGRect(x: fx - fr, y: fy - fr, width: fr * 2, height: fr * 2)
                let peak = (isDark ? 0.20 : 0.15) * flash
                context.fill(
                    Path(ellipseIn: rect),
                    with: .radialGradient(
                        Gradient(colors: [Color.white.opacity(peak), Color.clear]),
                        center: CGPoint(x: fx, y: fy),
                        startRadius: 0,
                        endRadius: fr
                    )
                )
            }
        }
    }

    // 5. 下雪：景深错落、正弦摇曳轻柔微雪
    private func drawSnow(context: inout GraphicsContext, size: CGSize, t: Double) {
        let fallSpan = Double(size.height) + 30.0
        let coreColor = Color.white
        let rimColor = isDark
            ? Color(red: 0.78, green: 0.88, blue: 0.99)
            : Color(red: 0.44, green: 0.66, blue: 0.88)

        for seed in Self.snowSeeds {
            let velocity = 20.0 + seed.speed * 22.0
            let yPos = (seed.y * fallSpan + t * velocity).truncatingRemainder(dividingBy: fallSpan) - 12.0
            let sway = sin(t * (0.7 + seed.depth * 0.6) + seed.phase) * (8.0 + seed.depth * 10.0)
            let xPos = seed.x * Double(size.width) + sway
            let radius = CGFloat(1.6 + seed.scale * 2.2)
            let alpha = (isDark ? 0.26 : 0.34) + seed.depth * (isDark ? 0.42 : 0.34)

            let center = CGPoint(x: CGFloat(xPos), y: CGFloat(yPos))
            let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
            let grad = Gradient(colors: [
                coreColor.opacity(alpha),
                rimColor.opacity(alpha * 0.48),
                Color.clear
            ])
            context.fill(
                Path(ellipseIn: rect),
                with: .radialGradient(grad, center: center, startRadius: 0, endRadius: radius)
            )
        }
    }

    // 6. 晴朗夜晚：右上柔白月晕 + 18 颗极细微慢呼吸星尘
    private func drawClearNight(context: inout GraphicsContext, size: CGSize, t: Double, includeMoon: Bool) {
        if includeMoon {
            let moonX = size.width * 0.80
            let moonY: CGFloat = 28
            let pulse = 1.0 + 0.05 * sin(t * 0.4)
            let haloR = CGFloat(115.0 * pulse)
            let haloRect = CGRect(x: moonX - haloR, y: moonY - haloR, width: haloR * 2, height: haloR * 2)
            let moonTint = Color(red: 0.76, green: 0.84, blue: 1.0)
            let haloAlpha = isDark ? 0.16 : 0.22
            context.fill(
                Path(ellipseIn: haloRect),
                with: .radialGradient(
                    Gradient(colors: [Color.white.opacity(haloAlpha), moonTint.opacity(haloAlpha * 0.45), Color.clear]),
                    center: CGPoint(x: moonX, y: moonY),
                    startRadius: 0,
                    endRadius: haloR
                )
            )
        }

        let starColor = isDark
            ? Color(red: 0.90, green: 0.94, blue: 1.0)
            : Color(red: 0.30, green: 0.40, blue: 0.68)

        for (idx, seed) in Self.starSeeds.enumerated() {
            let sx = CGFloat(0.06 + seed.x * 0.88) * size.width
            let sy = CGFloat(16.0 + seed.y * 155.0)
            let twinkle = 0.42 + 0.58 * (0.5 + 0.5 * sin(t * (0.85 + seed.speed * 0.7) + seed.phase))
            let radius = CGFloat(0.85 + seed.scale * 0.95)
            let alpha = (isDark ? 0.58 : 0.34) * seed.depth * twinkle

            let dotRect = CGRect(x: sx - radius, y: sy - radius, width: radius * 2, height: radius * 2)
            context.fill(Path(ellipseIn: dotRect), with: .color(starColor.opacity(alpha)))

            // 最亮的 3 颗星配极纤细十字星芒
            if idx < 3 {
                let arm = radius * 3.4
                var cross = Path()
                cross.move(to: CGPoint(x: sx - arm, y: sy))
                cross.addLine(to: CGPoint(x: sx + arm, y: sy))
                cross.move(to: CGPoint(x: sx, y: sy - arm))
                cross.addLine(to: CGPoint(x: sx, y: sy + arm))
                context.stroke(cross, with: .color(starColor.opacity(alpha * 0.55)), lineWidth: 0.6)
            }
        }
    }
}

/// 角落极小浅色天气微字条（11pt 淡字悬浮于顶部天气氛围中，展示与训练相关的温度、湿度与体感建议）。
struct BojiTrainingWeatherWhisper222: View {
    @ObservedObject private var weather = BojiTrainingWeatherService222.shared
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let ink = BojiColor.textPrimary.opacity(scheme == .dark ? 0.44 : 0.38)
        Group {
            if let snap = weather.snapshot {
                Button {
                    BojiHaptics.tick()
                    weather.refreshIfAuthorized(force: true)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: snap.symbolName)
                            .font(.system(size: 10.5, weight: .medium))
                        Text(snap.compactReadout)
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                    }
                    .foregroundStyle(ink)
                    .opacity(weather.isRefreshing ? 0.48 : 1.0)
                    .animation(.easeInOut(duration: 0.2), value: weather.isRefreshing)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("当地天气 \(snap.compactReadout)，轻点刷新")
            } else if weather.canPromptLocation {
                Button {
                    BojiHaptics.tick()
                    weather.requestLocationAndRefresh()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "location")
                            .font(.system(size: 10, weight: .medium))
                        Text("开启定位参考当地温湿度")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(ink)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("开启定位参考当地温湿度")
            }
        }
        .onAppear {
            weather.refreshIfAuthorized()
        }
    }
}

// MARK: - 训练页方向二上半区：图 1 同款微浮雕圆环日历（默认整月 31 天，支持轻点折回周历与横滑翻月）

struct BojiTrainingMedallionCalendar222: View {
    @Binding var selectedDate: Date
    var onQuickAdvanceToToday: ((Date) -> Void)? = nil
    var onQuickMoveDate: ((Date) -> Void)? = nil
    var onQuickRestDate: ((Date) -> Void)? = nil
    var onQuickAdjustDate: ((Date) -> Void)? = nil

    @EnvironmentObject private var store: AppStore
    @ObservedObject private var weather = BojiTrainingWeatherService222.shared
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showingMonth: Bool = true
    @State private var displayedMonth: Date = Date()
    @State private var centerDate: Date = Date()
    @State private var pageForward: Bool = true
    @State private var loaded: Bool = false

    private struct MedallionDayModel: Equatable {
        let date: Date
        let day: Int
        let state: PlanDayState
        let trained: Bool
        let completedSets: Int
        let totalSets: Int
        let cardioMinutes: Int
        let tag: String
        let isToday: Bool
        let missedExcused: Bool

        var ringProgress: Double {
            if totalSets > 0 && completedSets > 0 {
                return max(0.22, min(1.0, Double(completedSets) / Double(totalSets)))
            }
            if trained { return 1.0 }
            return 0
        }

        var microCaption: String {
            if completedSets > 0 {
                return "\(completedSets)组"
            }
            if trained && cardioMinutes > 0 {
                return "\(cardioMinutes)分"
            }
            if trained {
                return tag.isEmpty ? "已练" : tag
            }
            if state == .todayPending || state == .futurePlanned {
                return tag
            }
            return ""
        }
    }

    private var window: [Date] { PlanCalendarRules.window(centeredOn: centerDate) }
    private var pageEdge: Edge { pageForward ? .trailing : .leading }

    private var monthHeaderTitle: String {
        let target = showingMonth ? displayedMonth : centerDate
        let y = ClubDates.calendar.component(.year, from: target)
        let m = ClubDates.calendar.component(.month, from: target)
        return "\(y)年 \(m)月"
    }

    private var shouldOfferReturnToday: Bool {
        let today = Date()
        if !ClubDates.calendar.isDateInToday(selectedDate) { return true }
        if showingMonth {
            return !ClubDates.calendar.isDate(displayedMonth, equalTo: today, toGranularity: .month)
        }
        return !PlanCalendarRules.contains(window, today)
    }

    var body: some View {
        let cells = showingMonth ? PlanCalendarRules.monthCells(anchor: displayedMonth) : window.map { Optional($0) }
        let dates = cells.compactMap { $0 }
        let models = buildModels(for: dates)
        let trainedCount = models.values.filter { $0.trained || $0.completedSets > 0 }.count
        let totalDoneSets = models.values.reduce(0) { $0 + $1.completedSets }
        let summaryText: String = {
            if trainedCount == 0 {
                return showingMonth ? "本月尚未开始训练" : "本周尚未开始训练"
            }
            let prefix = showingMonth ? "本月已练" : "本周已练"
            if totalDoneSets > 0 {
                return "\(prefix) \(trainedCount) 天  共 \(totalDoneSets) 组"
            }
            return "\(prefix) \(trainedCount) 天"
        }()

        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                if weather.snapshot != nil || weather.canPromptLocation {
                    HStack {
                        Spacer(minLength: 0)
                        BojiTrainingWeatherWhisper222()
                    }
                }
                calendarHeader(summary: summaryText)
            }

            VStack(spacing: 10) {
                HStack(spacing: 4) {
                    ForEach(["一", "二", "三", "四", "五", "六", "日"], id: \.self) { label in
                        Text(label)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(BojiColor.textTertiary)
                            .frame(maxWidth: .infinity)
                    }
                }

                if showingMonth {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 8) {
                        ForEach(Array(cells.enumerated()), id: \.offset) { idx, maybeDate in
                            if let date = maybeDate, let model = models[date] {
                                medallionCell(model)
                                    .id(ClubDates.key(date))
                            } else {
                                Color.clear
                                    .frame(height: 56)
                                    .id("empty-\(idx)")
                            }
                        }
                    }
                    .id("medallion-month-" + ClubDates.key(PlanCalendarRules.monthAnchor(displayedMonth)))
                    .transition(reduceMotion ? .identity : .push(from: pageEdge))
                } else {
                    HStack(spacing: 4) {
                        ForEach(dates, id: \.self) { date in
                            if let model = models[date] {
                                medallionCell(model)
                                    .id(ClubDates.key(date))
                            }
                        }
                    }
                    .id("medallion-week-" + ClubDates.key(dates.first ?? centerDate))
                    .transition(reduceMotion ? .identity : .push(from: pageEdge))
                }
            }
            .contentShape(Rectangle())
            .simultaneousGesture(
                DragGesture(minimumDistance: 20)
                    .onEnded { value in
                        let dx = value.translation.width
                        let dy = value.translation.height
                        guard abs(dx) > 44, abs(dx) > abs(dy) * 1.4 else { return }
                        page(by: dx < 0 ? 1 : -1)
                    }
            )
            .clipped()

            // 图 1 同款极简三色图例
            HStack(spacing: 16) {
                legendDot(color: BojiColor.emerald, label: "已练")
                legendDot(color: BojiColor.timerAccent, label: "计划")
                legendDot(color: Color.orange.opacity(0.75), label: "待补记")
                Spacer()
            }
            .padding(.top, 2)
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            displayedMonth = selectedDate
            centerDate = selectedDate
        }
        .bojiOnChange(of: selectedDate) { _, next in
            if showingMonth {
                if !ClubDates.calendar.isDate(displayedMonth, equalTo: next, toGranularity: .month) {
                    displayedMonth = next
                }
            } else if !PlanCalendarRules.contains(window, next) {
                centerDate = next
            }
        }
    }

    private func calendarHeader(summary: String) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Button {
                BojiHaptics.selection()
                withAnimation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.86)) {
                    showingMonth.toggle()
                    if showingMonth { displayedMonth = selectedDate } else { centerDate = selectedDate }
                }
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Text(monthHeaderTitle)
                            .font(.system(size: 22, weight: .bold))
                            .tracking(-0.4)
                            .foregroundStyle(BojiColor.textPrimary)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(BojiColor.textTertiary)
                            .rotationEffect(.degrees(showingMonth ? 180 : 0))
                    }
                    Text(summary)
                        .font(.system(size: 13, weight: .medium).monospacedDigit())
                        .foregroundStyle(BojiColor.textSecondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.bojiTap)
            .accessibilityLabel(showingMonth ? "收起为周历" : "展开整月日历")
            .accessibilityIdentifier("plan-calendar-toggle")

            Spacer(minLength: 4)

            if shouldOfferReturnToday {
                Button {
                    BojiHaptics.selection()
                    pageForward = selectedDate < Date()
                    let today = Date()
                    withAnimation(reduceMotion ? nil : .smooth(duration: 0.30)) {
                        selectedDate = today
                        displayedMonth = today
                        centerDate = today
                    }
                } label: {
                    Text("今天")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                        .bojiControlGlass(in: Capsule(), interactive: true)
                }
                .buttonStyle(.bojiTap)
                .accessibilityLabel("回到今天")
                .accessibilityIdentifier("plan-calendar-today")
            }

            HStack(spacing: 8) {
                navGlassCircle("chevron.left", label: showingMonth ? "上个月" : "上一周") {
                    page(by: -1)
                }
                navGlassCircle("chevron.right", label: showingMonth ? "下个月" : "下一周") {
                    page(by: 1)
                }
            }
        }
    }

    private func navGlassCircle(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button {
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(BojiColor.textPrimary)
                .frame(width: 34, height: 34)
                .bojiControlGlass(in: Circle(), interactive: true)
        }
        .buttonStyle(.bojiTap)
        .accessibilityLabel(label)
    }

    private func legendDot(color: Color, label: String) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(BojiColor.textSecondary)
        }
    }

    private func medallionCell(_ model: MedallionDayModel) -> some View {
        let isSelected = ClubDates.calendar.isDate(model.date, inSameDayAs: selectedDate)
        let isPlanned = model.state == .todayPending || model.state == .futurePlanned
        let isMissed = model.state == .pastMissed && !model.missedExcused
        let hasProgressRing = model.ringProgress > 0
        let coinFill: Color = scheme == .dark ? Color(white: 0.13) : Color.white
        let coinBorder: Color = scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.055)
        let coinDiameter: CGFloat = 39

        let button = Button {
            guard !isSelected else { return }
            BojiHaptics.selection()
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.24)) {
                selectedDate = model.date
            }
        } label: {
            VStack(spacing: 4) {
                ZStack {
                    // 选中态柔和外光晕（复刻图 1 日期 25 的清透光环）
                    if isSelected {
                        Circle()
                            .stroke(BojiColor.timerAccent.opacity(scheme == .dark ? 0.45 : 0.28), lineWidth: 5)
                            .blur(radius: 3.5)
                            .frame(width: coinDiameter + 6, height: coinDiameter + 6)
                    }

                    // 独立微浮雕圆形日历币底面
                    Circle()
                        .fill(coinFill)
                        .frame(width: coinDiameter, height: coinDiameter)
                        .shadow(
                            color: Color.black.opacity(scheme == .dark ? 0.28 : 0.055),
                            radius: isSelected ? 6 : 3.5,
                            y: 1.5
                        )
                        .overlay {
                            Circle()
                                .strokeBorder(coinBorder, lineWidth: 0.8)
                        }

                    // 进度圆环 / 状态圆环（直接贴合日历币外圈）
                    if hasProgressRing {
                        Circle()
                            .trim(from: 0, to: model.ringProgress)
                            .stroke(
                                BojiColor.emerald,
                                style: StrokeStyle(lineWidth: 2.8, lineCap: .round)
                            )
                            .rotationEffect(.degrees(-90))
                            .frame(width: coinDiameter, height: coinDiameter)
                    } else if isMissed {
                        Circle()
                            .strokeBorder(Color.orange.opacity(0.68), lineWidth: 2.2)
                            .frame(width: coinDiameter, height: coinDiameter)
                    } else if isPlanned && !isSelected {
                        Circle()
                            .strokeBorder(BojiColor.timerAccent.opacity(0.55), lineWidth: 2.0)
                            .frame(width: coinDiameter, height: coinDiameter)
                    }

                    // 选中高亮环：已有绿/橙进度环时改为外扩一圈细蓝环，避免与状态环重叠打架
                    if isSelected {
                        if hasProgressRing || isMissed {
                            Circle()
                                .strokeBorder(BojiColor.timerAccent.opacity(scheme == .dark ? 0.68 : 0.52), lineWidth: 1.6)
                                .frame(width: coinDiameter + 6, height: coinDiameter + 6)
                        } else {
                            Circle()
                                .strokeBorder(BojiColor.timerAccent, lineWidth: 2.2)
                                .frame(width: coinDiameter, height: coinDiameter)
                        }
                    }

                    Text("\(model.day)")
                        .font(.system(
                            size: 14.5,
                            weight: (isSelected || model.isToday || hasProgressRing) ? .semibold : .medium,
                            design: .rounded
                        ).monospacedDigit())
                        .foregroundStyle(
                            isSelected || model.isToday
                                ? BojiColor.timerAccent
                                : (hasProgressRing || isPlanned ? BojiColor.textPrimary : BojiColor.textSecondary.opacity(0.78))
                        )
                }
                .frame(width: coinDiameter + 8, height: coinDiameter + 8)

                Text(model.microCaption)
                    .font(.system(size: 10, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(hasProgressRing ? BojiColor.textSecondary : BojiColor.textTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .frame(height: 12)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(ClubDates.label(model.date, format: "M月d日") + (model.microCaption.isEmpty ? "" : "，\(model.microCaption)"))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("training-date-" + ClubDates.key(model.date))

        return Group {
            if model.state == .futurePlanned || model.state == .todayPending {
                button.contextMenu { medallionContextMenu(for: model) }
            } else {
                button
            }
        }
    }

    @ViewBuilder
    private func medallionContextMenu(for model: MedallionDayModel) -> some View {
        let dayLog = store.log(for: model.date)
        if model.state == .futurePlanned,
           let onQuickAdvanceToToday,
           AdvanceRules217.canMove(dayLog) && AdvanceRules217.canReceiveToday(store.state) {
            Button {
                selectedDate = model.date
                onQuickAdvanceToToday(model.date)
            } label: { Label("提前到今天练", systemImage: "arrow.uturn.left") }
        }
        if let onQuickAdjustDate {
            Button {
                selectedDate = model.date
                onQuickAdjustDate(model.date)
            } label: { Label("调整动作与组数", systemImage: "pencil") }
        }
        if let onQuickMoveDate {
            Button {
                selectedDate = model.date
                onQuickMoveDate(model.date)
            } label: { Label("换到别的日子", systemImage: "calendar") }
        }
        if let onQuickRestDate,
           !PlanMembership.plannedExercises(dayLog, dateKey: ClubDates.key(model.date)).isEmpty,
           !PlanAdoptionRules.isProtected(dayLog),
           !dayLog.hasUnconfirmedTraining {
            Button {
                selectedDate = model.date
                onQuickRestDate(model.date)
            } label: { Label("改为休息日", systemImage: "moon.zzz") }
        }
    }

    private func page(by delta: Int) {
        BojiHaptics.tick()
        pageForward = delta > 0
        withAnimation(reduceMotion ? .easeOut(duration: 0.14) : .smooth(duration: 0.30)) {
            if showingMonth {
                let target = PlanCalendarRules.shiftMonth(displayedMonth, by: delta)
                displayedMonth = target
                selectedDate = PlanCalendarRules.selectedMonthDay(selectedDate, in: target)
            } else {
                centerDate = PlanCalendarRules.shiftWeeks(centerDate, by: delta)
                selectedDate = PlanCalendarRules.shiftWeeks(selectedDate, by: delta)
            }
        }
    }

    private func buildModels(for dates: [Date]) -> [Date: MedallionDayModel] {
        var result: [Date: MedallionDayModel] = [:]
        result.reserveCapacity(dates.count)
        for date in dates {
            let info = store.calendarDay217(date)
            let dayLog = store.log(for: date)
            let live = PlanCalendarDay.liveExercises(dayLog)
            let strength = live.filter { !$0.isCardioExercise }
            let totalSets = strength.reduce(0) { $0 + $1.sets.count }
            let doneSets = strength.reduce(0) { $0 + $1.sets.filter(\.validCompletion).count }
            let cardioSecs = live.filter(\.isCardioExercise)
                .flatMap(\.sets)
                .filter(\.validCompletion)
                .compactMap(\.durationSeconds)
                .reduce(0, +)
            result[date] = MedallionDayModel(
                date: date,
                day: ClubDates.calendar.component(.day, from: date),
                state: info.status,
                trained: info.trained || doneSets > 0 || cardioSecs > 0,
                completedSets: doneSets,
                totalSets: totalSets,
                cardioMinutes: cardioSecs > 0 ? max(1, cardioSecs / 60) : 0,
                tag: info.focus.trimmingCharacters(in: .whitespacesAndNewlines),
                isToday: ClubDates.calendar.isDateInToday(date),
                missedExcused: dayLog.missedMarkedAt != nil
            )
        }
        return result
    }
}

// MARK: - 训练页下半区：选中日期的训练内容（替代原图「最近记录」，直接呈现当日动作、计划进度或休息日）

struct BojiTrainingDayContent222: View {
    let date: Date
    let openWorkout: () -> Void
    let onAdjustDay: () -> Void
    let onOpenSummary: () -> Void
    let onMove: () -> Void
    let onRest: () -> Void
    let onAdvanceToToday: () -> Void
    let onBackfill: (Bool) -> Void
    let onOpenCardio: () -> Void
    let onAddExtraWorkout: (() -> Void)?
    let resumeOvernight: (() -> Void)?
    let selectDate: (Date) -> Void

    @EnvironmentObject private var store: AppStore
    @State private var showAllExercises = false

    private var day: DayLog { store.log(for: date) }
    private var dayState: PlanDayState { store.calendarDay217(date).status }
    private var isToday: Bool { ClubDates.calendar.isDateInToday(date) }
    private var isPast: Bool { ClubDates.key(date) < ClubDates.key(Date()) }
    private var entries: [Exercise] { PlanCalendarDay.liveExercises(day) }

    private var unfinishedSession: WorkoutSession? {
        let sessions = (day.workoutSessions ?? []).filter { item in
            item.cancelledAt == nil && item.savedAt == nil && day.exercises.contains { ex in
                ex.workoutSessionID == item.id && (item.startedAt != nil || ex.sets.contains(where: \.validCompletion))
            }
        }
        return sessions.first { $0.id == day.activeWorkoutSessionID } ?? sessions.first
    }

    private var hasOngoingWorkout: Bool {
        if day.hasUnconfirmedTraining || unfinishedSession != nil { return true }
        let t = day.trainingLog
        return t.workoutStartedAt != nil && t.workoutSavedAt == nil && !t.exercises.isEmpty
    }

    private var isCompletedDay: Bool {
        !entries.isEmpty && !hasOngoingWorkout && (
            dayState == .completed || (dayState == .loggedOnly && (day.hasConfirmedTraining || entries.contains { $0.sets.contains(where: \.validCompletion) }))
        )
    }

    private var canEditRest: Bool {
        !PlanMembership.plannedExercises(day, dateKey: ClubDates.key(date)).isEmpty
            && ClubDates.key(date) >= ClubDates.key(Date())
            && !PlanAdoptionRules.isProtected(day)
            && !day.hasUnconfirmedTraining
    }

    private var dateHeading: String {
        let wk = ClubDates.label(date, format: "EEEE")
        let md = ClubDates.label(date, format: "M月d日")
        return "\(wk)  \(md)"
    }

    private var statusTag: (text: String, color: Color)? {
        if (isToday && resumeOvernight != nil) || hasOngoingWorkout {
            return ("进行中", BojiColor.emerald)
        }
        if isCompletedDay { return ("已完成", BojiColor.emerald) }
        if !entries.isEmpty {
            let focus = PlanWeekCard.primaryFocusLabel(for: date, state: dayState, exercises: entries)
            if !focus.isEmpty, focus != "训练", focus != "已练", focus != "待练", focus != "今天", focus != "安排" {
                return (focus, BojiColor.timerAccent)
            }
            return (isToday ? "今日计划" : "已安排", BojiColor.timerAccent)
        }
        if dayState == .restDay { return ("休息日", BojiColor.textSecondary) }
        if isToday { return ("今天", BojiColor.timerAccent) }
        return nil
    }

    private var summarySubtitle: String {
        let totalSets = entries.reduce(0) { $0 + $1.sets.count }
        let doneSets = entries.reduce(0) { $0 + $1.sets.filter(\.validCompletion).count }
        let estMin = max(15, totalSets * 3)
        if isToday, resumeOvernight != nil {
            return "上一场训练尚未结束，点下方「继续训练」回到原场次"
        }
        if !entries.isEmpty {
            if isCompletedDay {
                return "已完成 \(entries.count) 个动作  共 \(doneSets) 组"
            }
            if doneSets > 0 {
                return "已记 \(doneSets)/\(totalSets) 组  共 \(entries.count) 个动作"
            }
            return "\(entries.count) 个动作  \(totalSets) 组  预计约 \(estMin) 分钟"
        }
        if dayState == .restDay {
            return "今天安排为恢复休息日，让肌群充分修复"
        }
        if isPast {
            return "这天没有训练记录"
        }
        return isToday ? "今天还没有训练安排，随时可以自由开练或选训练包" : "这天暂无训练安排"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(dateHeading)
                            .font(.system(size: 19, weight: .bold))
                            .foregroundStyle(BojiColor.textPrimary)
                        if let tag = statusTag {
                            Text(tag.text)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(tag.color)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(tag.color.opacity(0.12), in: Capsule())
                        }
                    }
                    Text(summarySubtitle)
                        .font(.subheadline)
                        .foregroundStyle(BojiColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 6)
                dayOverflowMenu
            }

            if case .moved(let destination) = dayState, let targetDate = ClubDates.date(fromKey: destination) {
                Button {
                    BojiHaptics.selection()
                    selectDate(targetDate)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.right.circle.fill")
                            .foregroundStyle(BojiColor.timerAccent)
                        Text("原计划已移至 \(ClubDates.label(targetDate, format: "M月d日"))，点此查看")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(BojiColor.textPrimary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(BojiColor.textTertiary)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 44)
                    .bojiControlGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous), interactive: true)
                }
                .buttonStyle(.bojiTap)
            }

            if !entries.isEmpty {
                exerciseRowsList
            }

            if !ClubDates.isFuture(date) {
                BojiExternalWorkoutRows(date: date, asCard: false)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .bojiOnChange(of: ClubDates.key(date)) { _, _ in
            showAllExercises = false
        }
    }

    private var exerciseRowsList: some View {
        let shown = showAllExercises ? entries : Array(entries.prefix(6))
        let nextActiveIdx = entries.firstIndex { $0.sets.contains { !$0.validCompletion } }

        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(shown.enumerated()), id: \.element.id) { idx, ex in
                let done = ex.sets.filter(\.validCompletion).count
                let total = ex.sets.count
                let completed = total > 0 && done >= total
                let isCurrent = nextActiveIdx == idx
                let prevCompleted = idx > 0 && {
                    let prev = shown[idx - 1]
                    return !prev.sets.isEmpty && prev.sets.allSatisfy(\.validCompletion)
                }()
                let isLastShown = idx == shown.count - 1 && (showAllExercises || entries.count <= 6)

                Button {
                    BojiHaptics.tick()
                    if isToday, let resumeOvernight {
                        resumeOvernight()
                    } else if hasOngoingWorkout {
                        if let s = unfinishedSession, s.id != day.activeWorkoutSessionID {
                            _ = store.selectWorkoutSession(s.id, on: date)
                        }
                        openWorkout()
                    } else if isPast {
                        onBackfill(false)
                    } else if isCompletedDay {
                        onOpenSummary()
                    } else {
                        onAdjustDay()
                    }
                } label: {
                    HStack(alignment: .center, spacing: 14) {
                        BojiTimelineNodeRail222(
                            isFirst: idx == 0,
                            isLast: isLastShown,
                            isCompleted: completed,
                            isCurrent: isCurrent,
                            prevCompleted: prevCompleted
                        )

                        VStack(alignment: .leading, spacing: 2) {
                            Text(ex.displayName)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(BojiColor.textPrimary)
                                .lineLimit(1)
                            Text(BojiTrainingEditorialHero220.exerciseDoseLine(ex))
                                .font(.system(size: 13).monospacedDigit())
                                .foregroundStyle(BojiColor.textSecondary)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 8)

                        HStack(spacing: 6) {
                            Text(done > 0 ? "\(done)/\(total) 组" : "\(total) 组")
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                .foregroundStyle(completed ? BojiColor.emerald : BojiColor.textSecondary)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(BojiColor.textTertiary.opacity(0.75))
                        }
                    }
                    .frame(minHeight: 56)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if idx < shown.count - 1 {
                    Rectangle()
                        .fill(BojiColor.editorialHairline)
                        .frame(height: 0.5)
                        .padding(.leading, 32)
                }
            }

            if entries.count > 6 {
                Button {
                    BojiHaptics.selection()
                    withAnimation(.snappy(duration: 0.24)) { showAllExercises.toggle() }
                } label: {
                    HStack(spacing: 5) {
                        Text(showAllExercises ? "收起部分动作" : "展开其余 \(entries.count - 6) 个动作")
                        Image(systemName: showAllExercises ? "chevron.up" : "chevron.down")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(BojiColor.timerAccent)
                    .padding(.leading, 32)
                    .padding(.top, 12)
                }
                .buttonStyle(.bojiTap)
            }
        }
    }

    private var dayOverflowMenu: some View {
        Menu {
            if !entries.isEmpty && !isPast {
                Button { onAdjustDay() } label: { Label("调整动作与组数", systemImage: "slider.horizontal.3") }
                Button { onMove() } label: { Label("换到别的日子", systemImage: "calendar") }
                if canEditRest {
                    Button { onRest() } label: { Label("改为休息日", systemImage: "moon.zzz") }
                }
            }
            if dayState == .futurePlanned,
               AdvanceRules217.canMove(day),
               AdvanceRules217.canReceiveToday(store.state) {
                Button { onAdvanceToToday() } label: { Label("提前到今天练", systemImage: "arrow.uturn.left") }
            }
            if !isPast, let onAddExtraWorkout, !entries.isEmpty {
                Button { onAddExtraWorkout() } label: { Label("再新增一场训练", systemImage: "plus.circle") }
            }
            if isPast {
                Button { onBackfill(!entries.isEmpty) } label: { Label(entries.isEmpty ? "补记训练" : "补记一场", systemImage: "clock.arrow.circlepath") }
            }
            Button { onOpenCardio() } label: { Label("跑步与有氧", systemImage: "figure.run") }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(BojiColor.textPrimary)
                .frame(width: 34, height: 34)
                .bojiControlGlass(in: Circle(), interactive: true)
        }
        .accessibilityLabel("更多训练选项")
    }
}

// MARK: - 训练页底部悬浮 4 键原生液态玻璃栏（排法 A：黑色液态玻璃主钮 + 计划 + 训练包 + 智能新增圆钮）

struct BojiTrainingFloatingDock222: View {
    let date: Date
    let openWorkout: () -> Void
    let openPlanCreation: () -> Void
    let onOpenMyPlans: () -> Void
    let onOpenPacks: () -> Void
    let onOpenSummary: () -> Void
    let onAddExtraWorkout: (() -> Void)?
    let onBackfill: (Bool) -> Void
    let onAdjustDay: () -> Void
    let resumeOvernight: (() -> Void)?

    @EnvironmentObject private var store: AppStore

    private var day: DayLog { store.log(for: date) }
    private var dayState: PlanDayState { store.calendarDay217(date).status }
    private var isToday: Bool { ClubDates.calendar.isDateInToday(date) }
    private var isPast: Bool { ClubDates.key(date) < ClubDates.key(Date()) }
    private var entries: [Exercise] { PlanCalendarDay.liveExercises(day) }

    private var unfinishedSession: WorkoutSession? {
        let sessions = (day.workoutSessions ?? []).filter { item in
            item.cancelledAt == nil && item.savedAt == nil && day.exercises.contains { ex in
                ex.workoutSessionID == item.id && (item.startedAt != nil || ex.sets.contains(where: \.validCompletion))
            }
        }
        return sessions.first { $0.id == day.activeWorkoutSessionID } ?? sessions.first
    }

    private var hasOngoingWorkout: Bool {
        if day.hasUnconfirmedTraining || unfinishedSession != nil { return true }
        let t = day.trainingLog
        return t.workoutStartedAt != nil && t.workoutSavedAt == nil && !t.exercises.isEmpty
    }

    private var hasEndedUnconfirmed: Bool {
        if let s = unfinishedSession { return s.endedAt != nil }
        return day.hasUnconfirmedTraining && day.trainingLog.workoutEndedAt != nil && day.trainingLog.workoutSavedAt == nil
    }

    private var isResume: Bool { (isToday && resumeOvernight != nil) || hasOngoingWorkout }

    private var isCompletedDay: Bool {
        !entries.isEmpty && !hasOngoingWorkout && (
            dayState == .completed || (dayState == .loggedOnly && (day.hasConfirmedTraining || entries.contains { $0.sets.contains(where: \.validCompletion) }))
        )
    }

    private var primaryTitle: String {
        if hasEndedUnconfirmed { return "确认训练" }
        if isResume { return "继续训练" }
        if isCompletedDay { return "查看总结" }
        if isPast { return "补记这天" }
        if entries.isEmpty { return isToday ? "开始训练" : "安排训练" }
        return (dayState == .futurePlanned || ClubDates.isFuture(date)) ? "查看安排" : "开始训练"
    }

    private var addActionAccessibilityLabel: String {
        if isResume { return "继续当前训练" }
        if isPast { return isCompletedDay ? "再补记一场训练" : "补记这天训练" }
        if isCompletedDay { return "再新增一场训练" }
        if !entries.isEmpty { return "调整或添加动作" }
        return "新增训练"
    }

    var body: some View {
        HStack(spacing: 7) {
            // 1. 主按钮：曜石黑原生液态玻璃胶囊（深色模式自动霜白玻璃）
            Button {
                BojiHaptics.tick()
                triggerPrimary()
            } label: {
                HStack(spacing: 6) {
                    if isResume {
                        Circle()
                            .fill(BojiColor.emerald)
                            .frame(width: 7, height: 7)
                    } else {
                        Image(systemName: primarySymbol)
                            .font(.system(size: 13.5, weight: .semibold))
                    }
                    Text(primaryTitle)
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.84)
                }
                .foregroundStyle(BojiColor.invertedInk)
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .bojiProminentGlass(in: Capsule(), interactive: true)
            }
            .buttonStyle(.bojiTap)
            .layoutPriority(0.8)
            .accessibilityIdentifier("training-primary-cta")

            // 2-4. 右侧三枚透明原生液态玻璃操作组：计划 / 训练包 / 智能新增(+)
            HStack(spacing: 7) {
                Button {
                    BojiHaptics.tick()
                    onOpenMyPlans()
                } label: {
                    Text("计划")
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 13)
                        .frame(height: 46)
                        .bojiControlGlass(in: Capsule(), interactive: true)
                }
                .buttonStyle(.bojiTap)
                .layoutPriority(1)
                .accessibilityIdentifier("training-dock-plans")

                Button {
                    BojiHaptics.tick()
                    onOpenPacks()
                } label: {
                    Text("训练包")
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 13)
                        .frame(height: 46)
                        .bojiControlGlass(in: Capsule(), interactive: true)
                }
                .buttonStyle(.bojiTap)
                .layoutPriority(1)
                .accessibilityIdentifier("training-dock-packs")

                Button {
                    BojiHaptics.tick()
                    triggerAddWorkout()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .frame(width: 46, height: 46)
                        .bojiControlGlass(in: Circle(), interactive: true)
                }
                .buttonStyle(.bojiTap)
                .layoutPriority(1)
                .accessibilityLabel(addActionAccessibilityLabel)
                .accessibilityIdentifier("training-dock-add")
            }
            .clubGlassGroup(spacing: 7)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 10)
        .frame(maxWidth: ClubUI.contentWidth)
        .frame(maxWidth: .infinity)
        .background {
            LinearGradient(
                stops: [
                    .init(color: BojiColor.editorialCanvas.opacity(0.0), location: 0.0),
                    .init(color: BojiColor.editorialCanvas.opacity(0.28), location: 0.42),
                    .init(color: BojiColor.editorialCanvas.opacity(0.66), location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea(edges: .bottom)
            .allowsHitTesting(false)
        }
    }

    private var primarySymbol: String {
        if hasEndedUnconfirmed { return "checkmark.circle.fill" }
        if isCompletedDay { return "doc.text" }
        if isPast { return "plus" }
        if entries.isEmpty { return "bolt.fill" }
        return (dayState == .futurePlanned || ClubDates.isFuture(date)) ? "calendar" : "play.fill"
    }

    private func triggerPrimary() {
        if isToday, let resumeOvernight {
            resumeOvernight()
        } else if hasOngoingWorkout {
            if let s = unfinishedSession, s.id != day.activeWorkoutSessionID {
                _ = store.selectWorkoutSession(s.id, on: date)
            }
            openWorkout()
        } else if isCompletedDay {
            onOpenSummary()
        } else if isPast {
            onBackfill(false)
        } else if entries.isEmpty {
            openPlanCreation()
        } else if dayState == .futurePlanned || ClubDates.isFuture(date) {
            onAdjustDay()
        } else {
            openWorkout()
        }
    }

    private func triggerAddWorkout() {
        if isToday, let resumeOvernight {
            resumeOvernight()
        } else if hasOngoingWorkout {
            if let s = unfinishedSession, s.id != day.activeWorkoutSessionID {
                _ = store.selectWorkoutSession(s.id, on: date)
            }
            openWorkout()
        } else if isPast {
            onBackfill(isCompletedDay)
        } else if isCompletedDay, let onAddExtraWorkout {
            onAddExtraWorkout()
        } else if !entries.isEmpty {
            onAdjustDay()
        } else {
            openPlanCreation()
        }
    }
}

/// 兼容保留动作负荷短文案计算工具（供首页展开态训练时间轴与训练页列表共用）。
enum BojiTrainingEditorialHero220 {
    static func exerciseDoseLine(_ ex: Exercise) -> String {
        let ref = ex.sets.first(where: { !$0.validCompletion }) ?? ex.sets.first
        if let sec = ref?.durationSeconds, sec > 0 {
            return ex.isCardioExercise ? "\(max(1, sec / 60)) 分钟有氧" : "\(sec) 秒每组"
        }
        let unit = ex.effectiveWeightUnit
        let weight = ref?.effectiveWeight ?? 0
        let reps = ref?.effectiveReps ?? 10
        if weight > 0 {
            return "\(unit.formatDisplay(weight)) \(unit.label) × \(reps) 次"
        }
        if !ex.muscle.isEmpty {
            return "\(ex.muscle)  \(reps) 次每组"
        }
        return "\(reps) 次每组"
    }
}

// MARK: - 记录页全幅编辑分隔线

struct BojiEditorialDivider220: View {
    var verticalPadding: CGFloat = 14
    var body: some View {
        Rectangle()
            .fill(BojiColor.editorialHairline)
            .frame(height: 0.5)
            .padding(.vertical, verticalPadding)
    }
}

// MARK: - 记录 → 饮食：全幅铺开式通透饮水与饮食节奏带（告别笨重方卡）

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
        case waterDay, waterSettings, planSettings, history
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
        let activeSlot = schedule.slot(date)

        VStack(alignment: .leading, spacing: 14) {
            if !plan.showWater {
                Button {
                    BojiHaptics.selection()
                    restoreWaterCard()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "drop.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(BojiColor.timerAccent)
                        Text("饮水记录已隐藏")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(BojiColor.textSecondary)
                        Spacer()
                        Text("恢复显示")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(BojiColor.timerAccent)
                            .padding(.horizontal, 12)
                            .frame(height: 30)
                            .background(BojiColor.timerAccent.opacity(0.12), in: Capsule())
                    }
                    .frame(height: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.bojiTap)
            } else {
                // 全幅铺开式饮水主带（无圆角盒子，轻盈液态进度条 + 右侧快记胶囊）
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .center, spacing: 10) {
                        Button {
                            BojiHaptics.tick()
                            activeSheet = .waterDay
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Image(systemName: "drop.fill")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(accent)
                                    Text("今日饮水")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(BojiColor.textPrimary)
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
                                        .font(.system(size: 32, weight: .bold, design: .rounded).monospacedDigit())
                                        .foregroundStyle(data.total > 0 ? BojiColor.textPrimary : BojiColor.zeroValueInk)
                                        .contentTransition(.numericText())
                                    Text(goal > 0 ? "/ \(goal) ml" : "ml")
                                        .font(.subheadline.weight(.medium).monospacedDigit())
                                        .foregroundStyle(BojiColor.textSecondary)
                                    if external > 0 {
                                        Text("含健康 \(external)")
                                            .font(.caption)
                                            .foregroundStyle(BojiColor.textTertiary)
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
                                        .font(.system(size: 13.5, weight: .semibold).monospacedDigit())
                                        .contentTransition(.numericText())
                                }
                                .foregroundStyle(accent)
                                .padding(.horizontal, 14)
                                .frame(height: 36)
                                .bojiControlGlass(in: Capsule(), interactive: true)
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
                            Button { activeSheet = .planSettings } label: {
                                Label(activeSlot != nil ? "管理饮食与轻断食计划" : "开启饮食与轻断食计划", systemImage: "timer")
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(BojiColor.textSecondary)
                                .frame(width: 34, height: 34)
                                .bojiControlGlass(in: Circle(), interactive: true)
                        }
                        .accessibilityLabel("饮水与饮食计划设置")
                    }

                    // 极简全幅液态水位细轨
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(BojiColor.subtleSurface)
                            if ratio > 0 {
                                Capsule()
                                    .fill(LinearGradient(colors: [accent.opacity(0.68), accent], startPoint: .leading, endPoint: .trailing))
                                    .frame(width: max(8, geo.size.width * CGFloat(ratio)))
                                    .animation(reduceMotion ? nil : .spring(response: 0.55, dampingFraction: 0.8), value: ratio)
                            }
                        }
                    }
                    .frame(height: 6)
                }
            }

            // 若开启了轻断食/饮食计划，紧贴下方以极简一行铺开展示，不画方卡
            if activeSlot != nil || plan.paused {
                Rectangle().fill(BojiColor.editorialHairline).frame(height: 0.5)
                dietPlanInlineStrip(plan: plan, slot: activeSlot, isToday: isToday)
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
                    case .history:
                        DietHistory218(owner: owner, date: date)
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

    @ViewBuilder
    private func dietPlanInlineStrip(plan: DietPlan218, slot: EatingSlot218?, isToday: Bool) -> some View {
        Button {
            BojiHaptics.tick()
            activeSheet = isToday ? .planSettings : .history
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "timer")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(plan.paused ? BojiColor.warningAmber : BojiColor.aiViolet)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(plan.paused ? "饮食计划已暂停" : "饮食节奏 \(slot?.ratioTag ?? "")")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                    if let slot {
                        Text("进食窗口 \(DietClock218.label(slot.start)) – \(DietClock218.label(slot.end))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(BojiColor.textTertiary)
            }
            .frame(minHeight: 42)
            .contentShape(Rectangle())
        }
        .buttonStyle(.bojiTap)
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

// MARK: - 记录 → 身体：全幅无框「恢复与健康」苹果健康风列表 + 二级「全部健康指标」页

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
        VStack(alignment: .leading, spacing: 14) {
            headerSection
            if health.enabled {
                metricsEditorialRows
                Rectangle().fill(BojiColor.editorialHairline).frame(height: 0.5)
                allMetricsRow
            } else {
                connectHealthBanner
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

        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: "bolt.heart.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(tint)
                    Text("恢复与健康")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                }
                Text(verdict)
                    .font(.caption)
                    .foregroundStyle(BojiColor.textSecondary)
            }
            Spacer()
            if let s = score {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text("\(s)")
                        .font(.system(size: 38, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(tint)
                    Text("%")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(tint.opacity(0.8))
                }
            }
        }
    }

    private var metricsEditorialRows: some View {
        let sleepVal: String = {
            if let h = recovery?.sleepHours, h > 0 { return String(format: "%.1f 小时", h) }
            if let h = (healthDay?.nightSleep ?? healthDay?.sleep)?.value, h > 0 { return String(format: "%.1f 小时", h) }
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
            if let r = rhrReading { return "\(r.value) 次/分" }
            if let m = healthDay?.restingHeartRate { return "\(Int(m.value.rounded())) 次/分" }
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

        return VStack(spacing: 0) {
            metricRow(title: "睡眠", symbol: "bed.double.fill", value: sleepVal, tint: B183BodyMetric.sleep.tint) {
                onSelectMetric(.sleep)
            }
            Rectangle().fill(BojiColor.editorialHairline).frame(height: 0.5).padding(.leading, 34)
            metricRow(title: "活动能量", symbol: "flame.fill", value: activeVal, tint: B183BodyMetric.energy.tint) {
                onSelectMetric(.energy)
            }
            Rectangle().fill(BojiColor.editorialHairline).frame(height: 0.5).padding(.leading, 34)
            metricRow(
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
            Rectangle().fill(BojiColor.editorialHairline).frame(height: 0.5).padding(.leading, 34)
            metricRow(
                title: fourthIsExercise ? "运动时长" : "心率变异性",
                symbol: fourthIsExercise ? "figure.run" : "waveform.path.ecg",
                value: fourthVal,
                tint: fourthIsExercise ? B183BodyMetric.exercise.tint : B183BodyMetric.hrv.tint
            ) {
                onSelectMetric(fourthIsExercise ? .exercise : .hrv)
            }
        }
    }

    private func metricRow(title: String, symbol: String, value: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button {
            BojiHaptics.tick()
            action()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 22)
                Text(title)
                    .font(.system(size: 15.5, weight: .medium))
                    .foregroundStyle(BojiColor.textPrimary)
                Spacer()
                Text(value)
                    .font(.system(size: 16, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(value == "—" ? BojiColor.zeroValueInk : BojiColor.textPrimary)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(BojiColor.textTertiary)
            }
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var allMetricsRow: some View {
        Button {
            BojiHaptics.tick()
            onOpenAllMetrics()
        } label: {
            HStack(spacing: 8) {
                Text("全部健康指标")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(BojiColor.timerAccent)
                Spacer()
                Text("睡眠 活动环 步数与更多")
                    .font(.caption)
                    .foregroundStyle(BojiColor.textTertiary)
                    .lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(BojiColor.textTertiary)
            }
            .frame(height: 44)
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
            .foregroundStyle(BojiColor.invertedInk)
            .padding(.horizontal, 14)
            .frame(height: 32)
            .bojiProminentGlass(in: Capsule(), interactive: true)
            .buttonStyle(.bojiTap)
        }
        .padding(.vertical, 6)
    }
}

/// 二级页：全部 Apple 健康指标（纯画布无框编辑风格，完整收拢全部 15 项健康信号）。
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
            LazyVStack(alignment: .leading, spacing: 14) {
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
                    BojiEditorialDivider220(verticalPadding: 6)
                    dailyMovementHighlightsCard
                }

                BojiEditorialDivider220(verticalPadding: 6)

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
                    .frame(height: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.bojiTap)
            }
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, 32)
        }
        .background(BojiColor.editorialCanvas.ignoresSafeArea())
        .environment(\.bojiEditorialSurface, true)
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

        return VStack(alignment: .leading, spacing: 0) {
            BojiRecordCardHeader(title: "日常活动", symbol: "figure.walk", tint: BojiColor.emerald)
                .padding(.bottom, 10)

            movementRow(title: "步数", value: stepsStr, symbol: "figure.walk", tint: BojiColor.emerald) {
                healthDetailKind = .steps
            }
            Rectangle().fill(BojiColor.editorialHairline).frame(height: 0.5).padding(.leading, 34)
            movementRow(title: "步行与跑步距离", value: distStr, symbol: "map", tint: BojiColor.actionBlue) {
                healthDetailKind = .distance
            }
            Rectangle().fill(BojiColor.editorialHairline).frame(height: 0.5).padding(.leading, 34)
            movementRow(title: "已爬楼层", value: flightsStr, symbol: "stairs", tint: Color.orange) {
                healthDetailKind = .flights
            }
        }
    }

    private func movementRow(title: String, value: String, symbol: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button {
            BojiHaptics.tick()
            action()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 22)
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
            .frame(height: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.bojiTap)
    }
}

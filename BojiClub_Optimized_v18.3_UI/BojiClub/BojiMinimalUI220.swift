import SwiftUI
import UIKit
import CoreLocation

// MARK: - BUILD224：苹果原生液态玻璃交互与编辑美学组件层
// 1) 首页底部贴底单张抽屉（Club AI 实验室横条 + 小黑圆形拍照钮 + 展开止于饮水 + 无框四列健康带）
// 2) 训练页「Apple Weather 天幕 + 固定单屏日历 + 丰富空日/短日排版 + 横线下完整 ⋯ 菜单 + 单一 + 原位滑出半屏液态玻璃启动卡」
// 3) 记录页「无框全幅铺开式」纯白 / 纯黑画布精要组件

// MARK: - 独立 120Hz 物理形变控制器（纯净苹果阻尼弹簧，零多余光圈特效）

@MainActor
final class BojiHomeDeckPhysics220: ObservableObject {
    /// 0 = 154pt 贴底原生液态玻璃抽屉，1 = 展开至今日饮水的紧凑全览；支持橡皮筋微过冲 [-0.08 ... 1.06]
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
            withAnimation(.spring(response: 0.40, dampingFraction: 0.85)) {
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
            withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                progress = 0
            }
        }
    }
}

// MARK: - 首页底部贴底原生液态玻璃抽屉（连 Tab 栏 + Club AI 横条 + 小黑圆形拍照钮 + 展开止于今日饮水）

struct BojiHomeMorphDeckHost220: View {
    @ObservedObject var physics: BojiHomeDeckPhysics220
    let screenHeight: CGFloat
    let maxWidth: CGFloat
    let compact: Bool
    let activeWorkout: ActiveWorkoutSnapshot?
    let isTodayCompleted: Bool
    let trainingSetsDone: Int
    let trainingSetsTotal: Int
    let trainingValue: String
    let trainingUnit: String
    let trainingCaption: String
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
    let clubAISubtitle: String
    let onOpenTrainingTab: () -> Void
    let onQuickMeal: (String) -> Void
    let onOpenDietTab: () -> Void
    let onOpenBodyEntry: () -> Void
    let onOpenBodyRecords: () -> Void
    let onOpenClubAILab: () -> Void
    let onOpenTodayReport: () -> Void
    let onOpenLastWeekly: () -> Void
    let onOpenReports: () -> Void
    let onDockTopChanged: (CGFloat) -> Void

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var ai: AIService
    @EnvironmentObject private var health: HealthDataService
    @ObservedObject private var homeTiles = BojiHomeTilesStore.shared
    @ObservedObject private var bodyInsightsStore = B180BodyInsightsStore.shared
    @Environment(\.bojiTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var verticalDragLocked: Bool = false
    @State private var showTilesEditor: Bool = false

    private let collapsedHeight: CGFloat = 160
    private var expandedHeight: CGFloat {
        min(screenHeight * 0.75, 464)
    }
    private var travelDistance: CGFloat {
        max(180, expandedHeight - collapsedHeight)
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

    private var dockShape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: 30,
            bottomLeadingRadius: 0,
            bottomTrailingRadius: 0,
            topTrailingRadius: 30,
            style: .continuous
        )
    }

    var body: some View {
        let p = max(0, min(1.06, physics.progress))
        let showingMorph = p > 0.02 || physics.isDragging || physics.isExpanded

        ZStack(alignment: .bottom) {
            if p > 0.01 {
                ZStack {
                    Rectangle()
                        .fill(.ultraThinMaterial)
                        .opacity(min(0.56, Double(p) * 0.60))
                    Color.black
                        .opacity(min(0.16, Double(p) * 0.18))
                }
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {
                    physics.collapse(reduceMotion: reduceMotion)
                }
                .accessibilityLabel("收起面板")
            }

            collapsedGroundedDock
                .frame(maxWidth: maxWidth)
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

    // MARK: 收起态：贴底连 Tab 栏单张抽屉（三栏精要 + Club AI 实验室横条 + 小黑圆形拍照钮）

    private var collapsedGroundedDock: some View {
        let shape = dockShape
        return VStack(spacing: 0) {
            Button {
                physics.expand(reduceMotion: reduceMotion)
            } label: {
                HStack(spacing: 5) {
                    Capsule(style: .continuous)
                        .fill(BojiColor.textTertiary.opacity(0.34))
                        .frame(width: 34, height: 3.5)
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
            .padding(.top, 5)

            threeColumnSummaryRow(inExpanded: false)
                .padding(.top, 2)

            Spacer(minLength: 6)

            clubAIAndCameraRow(inExpanded: false)
                .padding(.horizontal, 16)
                .padding(.bottom, compact ? 10 : 12)
        }
        .frame(maxWidth: .infinity)
        .frame(height: collapsedHeight)
        .background {
            ZStack {
                Color.clear
                    .clubFloatingGlass(in: shape)
                Color.clear
                    .contentShape(shape)
                    .onTapGesture {
                        physics.expand(reduceMotion: reduceMotion)
                    }
            }
            .ignoresSafeArea(edges: .bottom)
        }
        .shadow(color: .black.opacity(scheme == .dark ? 0.28 : 0.06), radius: 14, y: -3)
        .contentShape(shape)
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

    // MARK: 展开态：1:1 原地贴底生长，止于「今日饮水」

    private func morphingSheet(progress p: CGFloat) -> some View {
        let clampedP = max(0, min(1, p))
        let rawHeight = collapsedHeight + (expandedHeight - collapsedHeight) * max(-0.08, p)
        let contentAlpha = max(0, min(1, (p - 0.14) / 0.48))
        let contentLift = (1 - clampedP) * 18
        let shape = dockShape

        return ZStack(alignment: .top) {
            ZStack {
                Color.clear
                    .clubFloatingGlass(in: shape)
                shape
                    .fill(BojiColor.editorialCanvas.opacity(scheme == .dark ? 0.80 * clampedP : 0.86 * clampedP))
            }
            .clipShape(shape)
            .ignoresSafeArea(edges: .bottom)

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
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 14) {
                            expandedBorderlessHealthStrip
                            Rectangle().fill(BojiColor.editorialHairline).frame(height: 0.5)
                            expandedNutritionAndWaterSection
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 12)
                        .padding(.bottom, 12)
                    }
                    .bojiScrollBounce()
                    .opacity(contentAlpha)
                    .offset(y: contentLift)

                    clubAIAndCameraRow(inExpanded: true)
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        .padding(.bottom, compact ? 10 : 12)
                        .opacity(contentAlpha)
                }
            }
            .clipShape(shape)
        }
        .frame(maxWidth: .infinity)
        .frame(height: max(collapsedHeight * 0.9, rawHeight), alignment: .top)
        .shadow(color: .black.opacity(scheme == .dark ? 0.36 : 0.10), radius: 22, y: -4)
    }

    private func expandedHeader(contentAlpha: CGFloat) -> some View {
        VStack(spacing: 6) {
            Capsule(style: .continuous)
                .fill(BojiColor.textTertiary.opacity(0.36))
                .frame(width: 36, height: 4)
                .padding(.top, 8)

            HStack(alignment: .center, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(phaseTitle)
                        .font(.system(size: 18, weight: .bold))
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
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(BojiColor.textSecondary)
                        .frame(width: 30, height: 30)
                        .bojiControlGlass(in: Circle(), interactive: true)
                }
                .buttonStyle(.bojiTap)
                .accessibilityLabel("收起面板")
            }
            .padding(.horizontal, 20)
            .opacity(max(0.35, contentAlpha))

            threeColumnSummaryRow(inExpanded: true)
                .padding(.horizontal, 6)
                .padding(.bottom, 6)

            Rectangle()
                .fill(BojiColor.editorialHairline)
                .frame(height: 0.5)
                .padding(.horizontal, 20)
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
                .frame(width: 0.5, height: 40)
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
                .frame(width: 0.5, height: 40)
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
        .padding(.horizontal, 8)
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

    // MARK: 共享模块 2：经典 Club AI 实验室液态玻璃横条 + 右侧曜石黑圆形拍照按钮

    private func clubAIAndCameraRow(inExpanded: Bool) -> some View {
        HStack(spacing: 10) {
            Button {
                BojiHaptics.tick()
                if inExpanded { physics.collapse(reduceMotion: reduceMotion) }
                if dailyUnread {
                    onOpenTodayReport()
                } else if weeklyUnread {
                    onOpenLastWeekly()
                } else {
                    onOpenClubAILab()
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 16, weight: .semibold))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(theme.accent)
                        .frame(width: 22)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 1) {
                        Text("Club AI 实验室")
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                            .lineLimit(1)
                        Text(clubAISubtitle)
                            .font(.system(size: 12))
                            .foregroundStyle(BojiColor.textSecondary)
                            .lineLimit(1)
                            .transaction { $0.animation = nil }
                    }

                    Spacer(minLength: 4)

                    B180ClubAIBadge(showsChevronWhenEmpty: true)
                        .allowsHitTesting(false)
                }
                .padding(.leading, 14)
                .padding(.trailing, 12)
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .contentShape(Capsule())
                .bojiControlGlass(in: Capsule(), interactive: true)
            }
            .buttonStyle(.bojiTap)
            .contextMenu {
                Button {
                    if inExpanded { physics.collapse(reduceMotion: reduceMotion) }
                    onOpenClubAILab()
                } label: {
                    Label("进入 Club AI 实验室", systemImage: "sparkles")
                }
                Button {
                    if inExpanded { physics.collapse(reduceMotion: reduceMotion) }
                    onOpenTodayReport()
                } label: {
                    Label("查看今日日报", systemImage: "sun.max")
                }
                Button {
                    if inExpanded { physics.collapse(reduceMotion: reduceMotion) }
                    onOpenLastWeekly()
                } label: {
                    Label("查看上周周报", systemImage: "calendar.badge.clock")
                }
                Button {
                    if inExpanded { physics.collapse(reduceMotion: reduceMotion) }
                    onOpenReports()
                } label: {
                    Label("全部历史报告", systemImage: "doc.text")
                }
            }
            .accessibilityLabel("Club AI 实验室，\(clubAISubtitle)")
            .accessibilityIdentifier("home_observation_hub")

            // 右侧小黑曜石液态玻璃圆形拍照按钮（深色模式自动反白霜透玻璃）
            Button {
                BojiHaptics.tick()
                triggerQuickMeal("照片", fromExpanded: inExpanded)
            } label: {
                Image(systemName: "camera.fill")
                    .font(.system(size: 16.5, weight: .semibold))
                    .foregroundStyle(BojiColor.invertedInk)
                    .frame(width: 46, height: 46)
                    .contentShape(Circle())
                    .bojiProminentGlass(in: Circle(), interactive: true)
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
            .accessibilityLabel("拍照记餐，长按切换语音或文字记餐")
            .accessibilityIdentifier("home_quick_camera")
        }
        .clubGlassGroup(spacing: 10)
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

    // MARK: 展开态模块 1：无框四列等宽苹果健康指标带（保留点击、拖拽与长按替换）

    private var expandedBorderlessHealthStrip: some View {
        HStack(alignment: .center, spacing: 0) {
            ForEach(Array(homeTiles.tiles.enumerated()), id: \.element.id) { index, tile in
                if index > 0 {
                    Rectangle()
                        .fill(BojiColor.editorialHairline)
                        .frame(width: 0.5, height: 28)
                }

                Button {
                    BojiHaptics.tick()
                    handleTileTap(tile)
                } label: {
                    borderlessHealthColumn(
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
        .padding(.vertical, 2)
        .accessibilityIdentifier("home_apple_health_strip")
    }

    private func borderlessHealthColumn(icon: String, label: String, value: String, tint: Color) -> some View {
        let isEmpty = value == "—" || value == "未连接"
        return VStack(alignment: .center, spacing: 4) {
            HStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(tint)
                Text(label)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(BojiColor.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.76)
            }
            Text(value)
                .font(.system(size: 15, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(isEmpty ? BojiColor.zeroValueInk : BojiColor.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.horizontal, 4)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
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

    // MARK: 展开态模块 2：今日营养拆解 + 今日饮水（止步于此，干净纯粹）

    private var expandedNutritionAndWaterSection: some View {
        let todayLog = store.log(for: Date())
        let schedule = DietSchedule218(store.state.days)
        let plan = schedule.plan(Date())
        let waterData = todayLog.diet218 ?? DietDay218()
        let reachedWater = plan.goal > 0 && waterData.total >= plan.goal
        let waterAccent = reachedWater ? BojiColor.emerald : BojiColor.timerAccent

        return VStack(alignment: .leading, spacing: 12) {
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
                Rectangle().fill(BojiColor.editorialHairline).frame(height: 0.5)
                    .padding(.vertical, 2)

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
}

/// 极简纵向节拍时间轴节点轨道（训练页列表使用）。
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
                        .frame(width: 12, height: 12)
                    Image(systemName: "checkmark")
                        .font(.system(size: 7, weight: .bold))
                        .foregroundStyle(Color.white)
                } else if isCurrent {
                    Circle()
                        .fill(BojiColor.editorialCanvas)
                        .frame(width: 12, height: 12)
                    Circle()
                        .strokeBorder(BojiColor.timerAccent, lineWidth: 2)
                        .frame(width: 12, height: 12)
                    Circle()
                        .fill(BojiColor.timerAccent)
                        .frame(width: 4.5, height: 4.5)
                } else {
                    Circle()
                        .fill(BojiColor.editorialCanvas)
                        .frame(width: 9, height: 9)
                    Circle()
                        .strokeBorder(BojiColor.textTertiary.opacity(0.45), lineWidth: 1.5)
                        .frame(width: 9, height: 9)
                }
            }
            .frame(width: 16, height: 16)

            Rectangle()
                .fill(isLast ? Color.clear : (isCompleted ? BojiColor.emerald.opacity(0.60) : BojiColor.editorialHairline))
                .frame(width: 1.5)
                .frame(maxHeight: .infinity)
        }
        .frame(width: 16)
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

// MARK: - 训练页天气氛围服务（基于已有定位权限 + Open-Meteo 免费实时温湿度 + 30 分钟本地缓存 + 昼夜天光兜底）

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

    func glowColors(hour: Int = Calendar.current.component(.hour, from: Date())) -> (primary: Color, secondary: Color) {
        switch weatherCode {
        case 51...67, 80...82, 95...99:
            // 雨天：深邃清冽雨云青蓝，清晰托出银白雨丝
            return (Color(red: 0.22, green: 0.42, blue: 0.58), Color(red: 0.40, green: 0.57, blue: 0.72))
        case 71...77, 85, 86:
            // 雪天：冬日清澈冰蓝天幕，清晰托出晶莹白雪
            return (Color(red: 0.30, green: 0.58, blue: 0.86), Color(red: 0.60, green: 0.79, blue: 0.96))
        case 3, 45, 48:
            // 阴天雾霭：干净银灰晴蓝，托出立体浮云层次
            return (Color(red: 0.38, green: 0.53, blue: 0.68), Color(red: 0.60, green: 0.71, blue: 0.82))
        case 2:
            if !isDay {
                return (Color(red: 0.20, green: 0.28, blue: 0.58), Color(red: 0.40, green: 0.50, blue: 0.76))
            }
            return (Color(red: 0.28, green: 0.58, blue: 0.90), Color(red: 0.56, green: 0.76, blue: 0.95))
        default:
            if !isDay {
                // 晴朗夜晚：深邃月夜靛蓝天幕，托出弯月与繁星
                return (Color(red: 0.16, green: 0.25, blue: 0.58), Color(red: 0.36, green: 0.46, blue: 0.76))
            }
            if temperatureC >= 29 {
                // 酷热晴空：蔚蓝天顶过渡暖阳琥珀
                return (Color(red: 0.26, green: 0.58, blue: 0.92), Color(red: 0.98, green: 0.64, blue: 0.30))
            }
            if (17...19).contains(hour) {
                // 晴朗晚霞：淡靛天顶融珊瑚橘霞
                return (Color(red: 0.44, green: 0.48, blue: 0.82), Color(red: 0.98, green: 0.54, blue: 0.36))
            }
            if (5...8).contains(hour) {
                // 清晨日出：晨空晴蓝配暖金桃霞
                return (Color(red: 0.32, green: 0.58, blue: 0.88), Color(red: 0.98, green: 0.68, blue: 0.42))
            }
            // 晴天白天：Apple Weather 同款清澈天空蔚蓝，稳托暖阳与日光柱
            return (Color(red: 0.18, green: 0.56, blue: 0.94), Color(red: 0.48, green: 0.77, blue: 0.98))
        }
    }

    func skyKind(hour: Int = Calendar.current.component(.hour, from: Date())) -> BojiTrainingSkyKind222 {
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

/// 顶部天象动态场景分类（Apple Weather 高辨识度质感微动效）。
enum BojiTrainingSkyKind222: Equatable, Hashable, Sendable {
    case clearDay(hot: Bool)
    case sunriseSunset
    case partlyCloudy(isDay: Bool)
    case cloudyFog(isDay: Bool)
    case rain(heavy: Bool, thunder: Bool)
    case snow
    case clearNight

    var frameInterval: TimeInterval {
        switch self {
        case .rain: return 1.0 / 50.0
        case .snow: return 1.0 / 30.0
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
            return snapshot.glowColors(hour: hour)
        }
        switch hour {
        case 5..<9:
            return (Color(red: 0.32, green: 0.58, blue: 0.88), Color(red: 0.98, green: 0.68, blue: 0.42))
        case 9..<17:
            return (Color(red: 0.18, green: 0.56, blue: 0.94), Color(red: 0.48, green: 0.77, blue: 0.98))
        case 17..<20:
            return (Color(red: 0.44, green: 0.48, blue: 0.82), Color(red: 0.98, green: 0.54, blue: 0.36))
        default:
            return (Color(red: 0.16, green: 0.25, blue: 0.58), Color(red: 0.36, green: 0.46, blue: 0.76))
        }
    }

    /// 当地实时天象场景；未授予定位时无缝回落到当前时段的晴空 / 晨暮 / 静夜星辰。
    func currentSkyKind(hour: Int = Calendar.current.component(.hour, from: Date())) -> BojiTrainingSkyKind222 {
        if let snapshot {
            return snapshot.skyKind(hour: hour)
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

// MARK: - 训练页顶部 Apple Weather 级高辨识天幕（真实天空反差底色 + 立体云团/日光柱/银白雨丝/飘雪/弯月繁星）

struct BojiTrainingTopAtmosphere222: View {
    var isActive: Bool = true

    @ObservedObject private var weather = BojiTrainingWeatherService222.shared
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var circadianHour: Int = Calendar.current.component(.hour, from: Date())

    private func skyPeaks(for kind: BojiTrainingSkyKind222, isDark: Bool) -> (top: Double, mid: Double) {
        switch kind {
        case .rain:
            return isDark ? (0.44, 0.24) : (0.54, 0.32)
        case .clearNight:
            return isDark ? (0.46, 0.24) : (0.52, 0.30)
        case .snow:
            return isDark ? (0.38, 0.20) : (0.48, 0.28)
        case .cloudyFog:
            return isDark ? (0.38, 0.20) : (0.46, 0.26)
        case .sunriseSunset:
            return isDark ? (0.42, 0.24) : (0.50, 0.32)
        case .clearDay, .partlyCloudy:
            return isDark ? (0.40, 0.22) : (0.50, 0.30)
        }
    }

    var body: some View {
        let palette = weather.currentGlowColors(hour: circadianHour)
        let skyKind = weather.currentSkyKind(hour: circadianHour)
        let peaks = skyPeaks(for: skyKind, isDark: scheme == .dark)
        let paused = !isActive || scenePhase != .active || reduceMotion

        ZStack(alignment: .top) {
            ZStack(alignment: .top) {
                LinearGradient(
                    stops: [
                        .init(color: palette.primary.opacity(peaks.top), location: 0.0),
                        .init(color: palette.secondary.opacity(peaks.mid), location: 0.36),
                        .init(color: palette.secondary.opacity(peaks.mid * 0.32), location: 0.68),
                        .init(color: BojiColor.editorialCanvas.opacity(0.0), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                RadialGradient(
                    colors: [
                        palette.primary.opacity(peaks.top * 0.72),
                        Color.clear
                    ],
                    center: UnitPoint(x: 0.80, y: 0.14),
                    startRadius: 10,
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
        .frame(height: 320)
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
            let depth = 0.30 + nextUnit() * 0.70
            let speed = 0.68 + depth * 0.68
            let scale = 0.62 + depth * 0.68
            let phase = nextUnit() * .pi * 2.0
            items.append(BojiSkyParticleSeed222(x: x, y: y, speed: speed, scale: scale, phase: phase, depth: depth))
        }
        return items
    }
}

/// 顶部天象微动效 Metal Canvas（Apple Weather 真实立体感，全垂直羽化消融，切页/后台/减动效自动暂停）。
private struct BojiTrainingWeatherEffectsCanvas222: View {
    let kind: BojiTrainingSkyKind222
    let isDark: Bool
    let paused: Bool

    @State private var epoch = Date()

    private static let rainSeeds = BojiSkyParticleSeed222.make(count: 72, salt: 0xA101)
    private static let snowSeeds = BojiSkyParticleSeed222.make(count: 42, salt: 0xB202)
    private static let starSeeds = BojiSkyParticleSeed222.make(count: 28, salt: 0xC303)
    private static let cloudSeeds = BojiSkyParticleSeed222.make(count: 8, salt: 0xD404)
    private static let bokehSeeds = BojiSkyParticleSeed222.make(count: 7, salt: 0xE505)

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
                        drawClearDay(context: &context, size: size, t: elapsed, hot: false, intensity: 0.72)
                    } else {
                        drawClearNight(context: &context, size: size, t: elapsed, includeMoon: true)
                    }
                    drawSculptedClouds(context: &context, size: size, t: elapsed, count: 4, isDay: isDay, storm: false)
                case .cloudyFog(let isDay):
                    drawSculptedClouds(context: &context, size: size, t: elapsed, count: 7, isDay: isDay, storm: false)
                case .rain(let heavy, let thunder):
                    drawSculptedClouds(context: &context, size: size, t: elapsed, count: 4, isDay: true, storm: true)
                    drawRain(context: &context, size: size, t: elapsed, heavy: heavy, thunder: thunder)
                case .snow:
                    drawSculptedClouds(context: &context, size: size, t: elapsed, count: 3, isDay: true, storm: false)
                    drawSnow(context: &context, size: size, t: elapsed)
                case .clearNight:
                    drawClearNight(context: &context, size: size, t: elapsed, includeMoon: true)
                }
            }
            .mask {
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0.0),
                        .init(color: .black.opacity(0.95), location: 0.46),
                        .init(color: .black.opacity(0.42), location: 0.74),
                        .init(color: .clear, location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
    }

    // 1. 晴天白天：清澈蔚蓝天空 + 右上可见太阳光球 + 4 道清晰斜射日光柱 + 柔光斑
    private func drawClearDay(context: inout GraphicsContext, size: CGSize, t: Double, hot: Bool, intensity: Double) {
        let sunX = size.width * 0.84
        let sunY: CGFloat = 68
        let sunOrigin = CGPoint(x: sunX, y: sunY)
        let pulse = 1.0 + 0.08 * sin(t * 0.65)
        let warmGold = hot
            ? Color(red: 1.0, green: 0.72, blue: 0.30)
            : Color(red: 1.0, green: 0.89, blue: 0.56)

        // 外层大范围太阳大气晕
        let outerR = CGFloat(155.0 * pulse)
        let outerRect = CGRect(x: sunX - outerR, y: sunY - outerR, width: outerR * 2, height: outerR * 2)
        let outerAlpha = (isDark ? 0.28 : 0.44) * intensity
        let outerGrad = Gradient(colors: [
            Color.white.opacity(outerAlpha),
            warmGold.opacity(outerAlpha * 0.72),
            warmGold.opacity(0.0)
        ])
        context.fill(
            Path(ellipseIn: outerRect),
            with: .radialGradient(outerGrad, center: sunOrigin, startRadius: 0, endRadius: outerR)
        )

        // 太阳实核微光圆球（肉眼清晰可见一轮晴阳）
        let discR = CGFloat(30.0 * (1.0 + 0.04 * sin(t * 0.9)))
        let discRect = CGRect(x: sunX - discR, y: sunY - discR, width: discR * 2, height: discR * 2)
        let discAlpha = (isDark ? 0.52 : 0.76) * intensity
        let discGrad = Gradient(colors: [
            Color.white.opacity(discAlpha),
            warmGold.opacity(discAlpha * 0.78),
            warmGold.opacity(0.0)
        ])
        context.fill(
            Path(ellipseIn: discRect),
            with: .radialGradient(discGrad, center: sunOrigin, startRadius: 0, endRadius: discR)
        )

        // 4 道清晰斜射太阳光柱（God Rays）
        let rayAngles: [Double] = [1.96, 2.20, 2.46, 2.72]
        let rayPeriods: [Double] = [0.46, 0.34, 0.28, 0.40]
        let raySpreads: [Double] = [0.095, 0.125, 0.105, 0.085]
        let rayLength = size.height * 0.96

        for idx in 0..<rayAngles.count {
            let drift = sin(t * rayPeriods[idx] + Double(idx) * 1.55)
            let angle = rayAngles[idx] + drift * 0.04
            let halfSpread = raySpreads[idx]
            let breathe = 0.70 + 0.30 * sin(t * rayPeriods[idx] * 1.35 + Double(idx) * 2.0)
            let rayAlpha = (isDark ? 0.18 : 0.30) * breathe * intensity

            let nearDist: CGFloat = 18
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
                Color.white.opacity(rayAlpha),
                warmGold.opacity(rayAlpha * 0.55),
                warmGold.opacity(0.0)
            ])
            context.fill(rayPath, with: .linearGradient(rayGrad, startPoint: sunOrigin, endPoint: rayEnd))
        }

        // 7 枚沿日光轴线缓漂的通透镜头光斑
        for seed in Self.bokehSeeds {
            let progress = (seed.x + t * 0.015 * seed.speed).truncatingRemainder(dividingBy: 1.0)
            let bx = sunX - CGFloat(progress) * size.width * 0.70
            let by = sunY + CGFloat(progress) * size.height * 0.56 + CGFloat(sin(t * 0.45 + seed.phase) * 7.0)
            let br = CGFloat(14.0 + seed.scale * 18.0)
            let edgeFade = sin(progress * .pi)
            let alpha = (isDark ? 0.16 : 0.28) * edgeFade * intensity
            let rect = CGRect(x: bx - br, y: by - br, width: br * 2, height: br * 2)
            let grad = Gradient(colors: [
                Color.white.opacity(alpha),
                warmGold.opacity(alpha * 0.55),
                Color.clear
            ])
            context.fill(
                Path(ellipseIn: rect),
                with: .radialGradient(grad, center: CGPoint(x: bx, y: by), startRadius: 0, endRadius: br)
            )
        }
    }

    // 2. 晨曦 / 傍晚晚霞：低角度暖金落日 + 3 条流动珊瑚紫霞光带 + 2 道斜霞光
    private func drawSunriseSunset(context: inout GraphicsContext, size: CGSize, t: Double) {
        let sunX = size.width * 0.78
        let sunY: CGFloat = 76
        let sunPt = CGPoint(x: sunX, y: sunY)
        let pulse = 1.0 + 0.07 * sin(t * 0.50)
        let r = CGFloat(145.0 * pulse)
        let amber = Color(red: 1.0, green: 0.72, blue: 0.40)
        let coral = Color(red: 0.98, green: 0.48, blue: 0.46)
        let rose = Color(red: 0.86, green: 0.50, blue: 0.78)

        let haloRect = CGRect(x: sunX - r, y: sunY - r, width: r * 2, height: r * 2)
        let haloAlpha = isDark ? 0.30 : 0.48
        context.fill(
            Path(ellipseIn: haloRect),
            with: .radialGradient(
                Gradient(colors: [Color.white.opacity(haloAlpha * 0.9), amber.opacity(haloAlpha * 0.75), coral.opacity(haloAlpha * 0.32), Color.clear]),
                center: sunPt,
                startRadius: 0,
                endRadius: r
            )
        )

        // 3 条高空缓慢流动的晚霞云带
        let bandY: [CGFloat] = [60, 114, 162]
        for idx in 0..<bandY.count {
            let shift = CGFloat(sin(t * (0.18 + Double(idx) * 0.04) + Double(idx) * 1.9) * 38.0)
            let cx = size.width * (0.24 + CGFloat(idx) * 0.24) + shift
            let cy = bandY[idx]
            let rx = size.width * (0.38 + CGFloat(idx) * 0.06)
            let ry: CGFloat = 26 + CGFloat(idx) * 5
            let rect = CGRect(x: cx - rx, y: cy - ry, width: rx * 2, height: ry * 2)
            let bandColor = idx == 0 ? amber : (idx == 1 ? coral : rose)
            let alpha = isDark ? 0.18 : 0.28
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

    // 3. 立体蓬松云团（亮白受光顶 + 柔蓝灰云底阴影，3 层视差缓漂，一眼看出多云/阴天/雨云）
    private func drawSculptedClouds(context: inout GraphicsContext, size: CGSize, t: Double, count: Int, isDay: Bool, storm: Bool) {
        let totalW = Double(size.width) + 320.0
        let activeCount = min(count, Self.cloudSeeds.count)
        let shadowColor = storm
            ? Color(red: 0.16, green: 0.28, blue: 0.40)
            : (isDay ? Color(red: 0.28, green: 0.44, blue: 0.62) : Color(red: 0.12, green: 0.18, blue: 0.36))
        let highlightColor = storm
            ? Color(red: 0.76, green: 0.84, blue: 0.92)
            : (isDay ? Color.white : Color(red: 0.72, green: 0.80, blue: 0.94))

        for idx in 0..<activeCount {
            let seed = Self.cloudSeeds[idx]
            let driftSpeed = (storm ? 11.0 : 7.0) + seed.speed * 6.5
            let travel = (seed.x * totalW + t * driftSpeed).truncatingRemainder(dividingBy: totalW)
            let cx = CGFloat(travel - 160.0)
            let cy = CGFloat(34.0 + seed.y * 124.0)
            let rx = CGFloat((storm ? 110.0 : 96.0) * seed.scale)
            let ry = CGFloat((storm ? 34.0 : 30.0) * seed.scale)

            // 云底冷灰蓝体积阴影
            let shAlpha = (isDark ? (storm ? 0.26 : 0.14) : (storm ? 0.30 : 0.20)) * seed.depth
            let shCenter = CGPoint(x: cx + rx * 0.06, y: cy + ry * 0.34)
            let shRect = CGRect(x: shCenter.x - rx * 0.96, y: shCenter.y - ry * 0.85, width: rx * 1.92, height: ry * 1.70)
            context.fill(
                Path(ellipseIn: shRect),
                with: .radialGradient(
                    Gradient(colors: [shadowColor.opacity(shAlpha), Color.clear]),
                    center: shCenter,
                    startRadius: 0,
                    endRadius: rx * 0.96
                )
            )

            // 3 朵叠加亮白蓬松云瓣，立体感强
            let hiAlpha = (isDark ? (storm ? 0.22 : 0.24) : (storm ? 0.42 : 0.68)) * seed.depth
            let lobes: [(dx: CGFloat, dy: CGFloat, sx: CGFloat, sy: CGFloat)] = [
                (0.0, 0.0, 1.0, 1.0),
                (-0.42, 0.14, 0.68, 0.78),
                (0.40, -0.14, 0.72, 0.82)
            ]
            for lobe in lobes {
                let lx = cx + rx * lobe.dx
                let ly = cy + ry * lobe.dy
                let lrx = rx * lobe.sx
                let lry = ry * lobe.sy
                let rect = CGRect(x: lx - lrx, y: ly - lry, width: lrx * 2, height: lry * 2)
                context.fill(
                    Path(ellipseIn: rect),
                    with: .radialGradient(
                        Gradient(colors: [highlightColor.opacity(hiAlpha), highlightColor.opacity(hiAlpha * 0.40), Color.clear]),
                        center: CGPoint(x: lx, y: ly),
                        startRadius: 0,
                        endRadius: lrx
                    )
                )
            }
        }
    }

    // 4. 下雨 / 阵雨 / 雷雨：高辨识度多景深银水光雨丝 + 云层内真实雷光双闪
    private func drawRain(context: inout GraphicsContext, size: CGSize, t: Double, heavy: Bool, thunder: Bool) {
        let dropCount = heavy ? 70 : 48
        let fallSpan = Double(size.height) + 80.0
        let streakTip = isDark
            ? Color(red: 0.88, green: 0.95, blue: 1.0)
            : Color(red: 0.96, green: 0.99, blue: 1.0)
        let streakMid = isDark
            ? Color(red: 0.56, green: 0.76, blue: 0.92)
            : Color(red: 0.16, green: 0.36, blue: 0.56)

        let spanX = Double(size.width) + 70.0
        for idx in 0..<min(dropCount, Self.rainSeeds.count) {
            let seed = Self.rainSeeds[idx]
            let velocity = (heavy ? 265.0 : 210.0) * seed.speed
            let yPos = (seed.y * fallSpan + t * velocity).truncatingRemainder(dividingBy: fallSpan) - 40.0
            let driftX = yPos * 0.18
            let rawX = seed.x * spanX - driftX
            let modX = rawX.truncatingRemainder(dividingBy: spanX)
            let wrappedX = (modX < 0 ? modX + spanX : modX) - 25.0

            let length = CGFloat((heavy ? 24.0 : 18.0) + seed.depth * 18.0)
            let lineWidth = CGFloat(0.85 + seed.depth * 0.85)
            let alpha = (isDark ? 0.26 : 0.28) + seed.depth * (isDark ? 0.34 : 0.36)

            let head = CGPoint(x: CGFloat(wrappedX), y: CGFloat(yPos))
            let tail = CGPoint(x: head.x + length * 0.18, y: head.y - length)

            var path = Path()
            path.move(to: tail)
            path.addLine(to: head)

            let grad = Gradient(colors: [
                streakMid.opacity(0.0),
                streakMid.opacity(alpha * 0.78),
                streakTip.opacity(alpha)
            ])
            context.stroke(
                path,
                with: .linearGradient(grad, startPoint: tail, endPoint: head),
                style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
            )
        }

        // 雷雨云间双闪雷光（约 9 秒周期，清晰但不刺眼）
        if thunder {
            let cycle = t.truncatingRemainder(dividingBy: 9.2)
            var flash: Double = 0.0
            if cycle > 2.6 && cycle < 2.82 {
                flash = sin(((cycle - 2.6) / 0.22) * .pi)
            } else if cycle > 2.90 && cycle < 3.08 {
                flash = sin(((cycle - 2.90) / 0.18) * .pi) * 0.72
            }
            if flash > 0.01 {
                let fx = size.width * 0.36
                let fy: CGFloat = 48
                let fr = size.width * 0.72
                let rect = CGRect(x: fx - fr, y: fy - fr, width: fr * 2, height: fr * 2)
                let peak = (isDark ? 0.36 : 0.34) * flash
                context.fill(
                    Path(ellipseIn: rect),
                    with: .radialGradient(
                        Gradient(colors: [Color.white.opacity(peak), Color(red: 0.78, green: 0.88, blue: 1.0).opacity(peak * 0.45), Color.clear]),
                        center: CGPoint(x: fx, y: fy),
                        startRadius: 0,
                        endRadius: fr
                    )
                )
            }
        }
    }

    // 5. 下雪：冬日冰蓝天幕前 42 片晶莹飘雪（近景大柔边 + 远景细雪）
    private func drawSnow(context: inout GraphicsContext, size: CGSize, t: Double) {
        let fallSpan = Double(size.height) + 34.0
        let rimColor = Color(red: 0.72, green: 0.88, blue: 1.0)

        for seed in Self.snowSeeds {
            let velocity = 24.0 + seed.speed * 28.0
            let yPos = (seed.y * fallSpan + t * velocity).truncatingRemainder(dividingBy: fallSpan) - 16.0
            let sway = sin(t * (0.75 + seed.depth * 0.65) + seed.phase) * (10.0 + seed.depth * 12.0)
            let xPos = seed.x * Double(size.width) + sway
            let radius = CGFloat(2.0 + seed.scale * 2.6)
            let alpha = (isDark ? 0.44 : 0.56) + seed.depth * (isDark ? 0.46 : 0.38)

            let center = CGPoint(x: CGFloat(xPos), y: CGFloat(yPos))
            let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
            let grad = Gradient(colors: [
                Color.white.opacity(alpha),
                rimColor.opacity(alpha * 0.55),
                Color.clear
            ])
            context.fill(
                Path(ellipseIn: rect),
                with: .radialGradient(grad, center: center, startRadius: 0, endRadius: radius)
            )
        }
    }

    // 6. 晴朗夜晚：深邃夜空 + 右上清晰微光弯月 + 28 颗明灭繁星 + 偶发极淡流星
    private func drawClearNight(context: inout GraphicsContext, size: CGSize, t: Double, includeMoon: Bool) {
        if includeMoon {
            let moonX = size.width * 0.83
            let moonY: CGFloat = 68
            let moonCenter = CGPoint(x: moonX, y: moonY)
            let pulse = 1.0 + 0.06 * sin(t * 0.45)
            let haloR = CGFloat(105.0 * pulse)
            let haloRect = CGRect(x: moonX - haloR, y: moonY - haloR, width: haloR * 2, height: haloR * 2)
            let moonTint = Color(red: 0.82, green: 0.89, blue: 1.0)
            let haloAlpha = isDark ? 0.28 : 0.36
            context.fill(
                Path(ellipseIn: haloRect),
                with: .radialGradient(
                    Gradient(colors: [Color.white.opacity(haloAlpha), moonTint.opacity(haloAlpha * 0.50), Color.clear]),
                    center: moonCenter,
                    startRadius: 0,
                    endRadius: haloR
                )
            )

            // 清晰柔光月牙主体（drawLayer + destinationOut 真正透明镂空，绝不留色差圆斑）
            let moonR: CGFloat = 15
            let discRect = CGRect(x: moonX - moonR, y: moonY - moonR, width: moonR * 2, height: moonR * 2)
            let shadowOffset = CGPoint(x: moonX + 6.5, y: moonY - 4.5)
            let cutR: CGFloat = 13.5
            let cutRect = CGRect(x: shadowOffset.x - cutR, y: shadowOffset.y - cutR, width: cutR * 2, height: cutR * 2)
            let moonAlpha = isDark ? 0.86 : 0.90
            context.drawLayer { layer in
                layer.fill(Path(ellipseIn: discRect), with: .color(Color.white.opacity(moonAlpha)))
                layer.blendMode = .destinationOut
                layer.fill(Path(ellipseIn: cutRect), with: .color(Color.black))
            }
        }

        let starColor = Color(red: 0.96, green: 0.98, blue: 1.0)
        for (idx, seed) in Self.starSeeds.enumerated() {
            let sx = CGFloat(0.05 + seed.x * 0.90) * size.width
            let sy = CGFloat(18.0 + seed.y * 168.0)
            let twinkle = 0.38 + 0.62 * (0.5 + 0.5 * sin(t * (1.0 + seed.speed * 0.85) + seed.phase))
            let radius = CGFloat(1.0 + seed.scale * 1.15)
            let alpha = (isDark ? 0.84 : 0.72) * seed.depth * twinkle

            let dotRect = CGRect(x: sx - radius, y: sy - radius, width: radius * 2, height: radius * 2)
            context.fill(Path(ellipseIn: dotRect), with: .color(starColor.opacity(alpha)))

            if idx < 5 {
                let arm = radius * 3.8
                var cross = Path()
                cross.move(to: CGPoint(x: sx - arm, y: sy))
                cross.addLine(to: CGPoint(x: sx + arm, y: sy))
                cross.move(to: CGPoint(x: sx, y: sy - arm))
                cross.addLine(to: CGPoint(x: sx, y: sy + arm))
                context.stroke(cross, with: .color(starColor.opacity(alpha * 0.65)), lineWidth: 0.7)
            }
        }

        // 偶发极淡流星（每 14 秒滑过 0.65 秒）
        let meteorCycle = t.truncatingRemainder(dividingBy: 14.0)
        if meteorCycle > 6.0 && meteorCycle < 6.65 {
            let mProg = (meteorCycle - 6.0) / 0.65
            let fade = sin(mProg * .pi)
            let startX = size.width * 0.68 - CGFloat(mProg) * size.width * 0.42
            let startY: CGFloat = 34 + CGFloat(mProg) * 84
            let head = CGPoint(x: startX, y: startY)
            let tail = CGPoint(x: startX + 46, y: startY - 22)
            var mPath = Path()
            mPath.move(to: tail)
            mPath.addLine(to: head)
            let mGrad = Gradient(colors: [Color.white.opacity(0.0), Color.white.opacity(0.75 * fade)])
            context.stroke(mPath, with: .linearGradient(mGrad, startPoint: tail, endPoint: head), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
        }
    }
}

/// 角落极小浅色天气微字条（11pt 淡字悬浮于顶部天气氛围中，展示与训练相关的温度、湿度与体感建议）。
struct BojiTrainingWeatherWhisper222: View {
    @ObservedObject private var weather = BojiTrainingWeatherService222.shared
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let ink = BojiColor.textPrimary.opacity(scheme == .dark ? 0.56 : 0.50)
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
                .padding(.bottom, 4)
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
                .padding(.bottom, 4)
                .accessibilityLabel("开启定位参考当地温湿度")
            }
        }
        .onAppear {
            weather.refreshIfAuthorized()
        }
    }
}

// MARK: - 训练页固定单屏上半区：紧致圆形徽章日历（顶部动态显示选中日「XX月XX日 星期X」+ 纯净三色图例）

struct BojiTrainingMedallionCalendar222: View {
    @Binding var selectedDate: Date
    @Binding var showingMonth: Bool
    var onQuickAdvanceToToday: ((Date) -> Void)? = nil
    var onQuickMoveDate: ((Date) -> Void)? = nil
    var onQuickRestDate: ((Date) -> Void)? = nil
    var onQuickAdjustDate: ((Date) -> Void)? = nil
    var resumeOvernight: (() -> Void)? = nil

    @EnvironmentObject private var store: AppStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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

    private var selectedDateHeaderTitle: String {
        let cal = ClubDates.calendar
        let selYear = cal.component(.year, from: selectedDate)
        let curYear = cal.component(.year, from: Date())
        let wk = ClubDates.label(selectedDate, format: "EEEE")
        if selYear != curYear {
            return "\(selYear)年\(ClubDates.label(selectedDate, format: "M月d日")) \(wk)"
        }
        return "\(ClubDates.label(selectedDate, format: "M月d日")) \(wk)"
    }

    private var selectedDayStatusTag: (text: String, color: Color)? {
        let day = store.log(for: selectedDate)
        let state = store.calendarDay217(selectedDate).status
        let isToday = ClubDates.calendar.isDateInToday(selectedDate)
        let entries = PlanCalendarDay.liveExercises(day)
        let hasOngoing = (isToday && resumeOvernight != nil) || day.hasUnconfirmedTraining || {
            let t = day.trainingLog
            return t.workoutStartedAt != nil && t.workoutSavedAt == nil && !t.exercises.isEmpty
        }()
        if hasOngoing { return ("进行中", BojiColor.emerald) }
        let isCompleted = !entries.isEmpty && (state == .completed || (state == .loggedOnly && (day.hasConfirmedTraining || entries.contains { $0.sets.contains(where: \.validCompletion) })))
        if isCompleted { return ("已完成", BojiColor.emerald) }
        if !entries.isEmpty {
            let focus = PlanWeekCard.primaryFocusLabel(for: selectedDate, state: state, exercises: entries)
            if !focus.isEmpty, focus != "训练", focus != "已练", focus != "待练", focus != "今天", focus != "安排" {
                return (focus, BojiColor.timerAccent)
            }
            return (isToday ? "今日计划" : "已安排", BojiColor.timerAccent)
        }
        if state == .restDay { return ("休息日", BojiColor.textSecondary) }
        if isToday { return ("今天", BojiColor.timerAccent) }
        return nil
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

        VStack(alignment: .leading, spacing: 8) {
            calendarHeader(summary: summaryText)

            VStack(spacing: 6) {
                HStack(spacing: 3) {
                    ForEach(["一", "二", "三", "四", "五", "六", "日"], id: \.self) { label in
                        Text(label)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(BojiColor.textTertiary)
                            .frame(maxWidth: .infinity)
                    }
                }

                if showingMonth {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 7), spacing: 3) {
                        ForEach(Array(cells.enumerated()), id: \.offset) { idx, maybeDate in
                            if let date = maybeDate, let model = models[date] {
                                medallionCell(model)
                                    .id(ClubDates.key(date))
                            } else {
                                Color.clear
                                    .frame(height: 49)
                                    .id("empty-\(idx)")
                            }
                        }
                    }
                    .id("medallion-month-" + ClubDates.key(PlanCalendarRules.monthAnchor(displayedMonth)))
                    .transition(reduceMotion ? .identity : .push(from: pageEdge))
                } else {
                    HStack(spacing: 3) {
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

            // 纯净三色图例（当天操作 ⋯ 已下移至分隔横线下方）
            HStack(spacing: 14) {
                legendDot(color: BojiColor.emerald, label: "已练")
                legendDot(color: BojiColor.timerAccent, label: "计划")
                legendDot(color: Color.orange.opacity(0.75), label: "待补记")
                Spacer(minLength: 0)
            }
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
        .bojiOnChange(of: showingMonth) { _, expanded in
            if expanded {
                displayedMonth = selectedDate
            } else {
                centerDate = selectedDate
            }
        }
    }

    private func calendarHeader(summary: String) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Button {
                BojiHaptics.selection()
                withAnimation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.86)) {
                    showingMonth.toggle()
                }
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Text(selectedDateHeaderTitle)
                            .font(.system(size: 19.5, weight: .bold))
                            .tracking(-0.3)
                            .foregroundStyle(BojiColor.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(BojiColor.textTertiary)
                            .rotationEffect(.degrees(showingMonth ? 180 : 0))
                    }
                    HStack(spacing: 6) {
                        Text(summary)
                            .font(.system(size: 12, weight: .medium).monospacedDigit())
                            .foregroundStyle(BojiColor.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.84)
                        if let tag = selectedDayStatusTag {
                            Text(tag.text)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(tag.color)
                                .fixedSize(horizontal: true, vertical: false)
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 1.5)
                                .background(tag.color.opacity(0.13), in: Capsule())
                        }
                    }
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
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .bojiControlGlass(in: Capsule(), interactive: true)
                }
                .buttonStyle(.bojiTap)
                .accessibilityLabel("回到今天")
                .accessibilityIdentifier("plan-calendar-today")
            }

            HStack(spacing: 6) {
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
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(BojiColor.textPrimary)
                .frame(width: 30, height: 30)
                .bojiControlGlass(in: Circle(), interactive: true)
        }
        .buttonStyle(.bojiTap)
        .accessibilityLabel(label)
    }

    private func legendDot(color: Color, label: String) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 6.5, height: 6.5)
            Text(label)
                .font(.system(size: 11.5, weight: .medium))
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
        let coinDiameter: CGFloat = 33

        let button = Button {
            guard !isSelected else { return }
            BojiHaptics.selection()
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.24)) {
                selectedDate = model.date
            }
        } label: {
            VStack(spacing: 1.5) {
                ZStack {
                    if isSelected {
                        Circle()
                            .stroke(BojiColor.timerAccent.opacity(scheme == .dark ? 0.45 : 0.28), lineWidth: 4.5)
                            .blur(radius: 3)
                            .frame(width: coinDiameter + 5, height: coinDiameter + 5)
                    }

                    Circle()
                        .fill(coinFill)
                        .frame(width: coinDiameter, height: coinDiameter)
                        .shadow(
                            color: Color.black.opacity(scheme == .dark ? 0.28 : 0.055),
                            radius: isSelected ? 5 : 3,
                            y: 1.2
                        )
                        .overlay {
                            Circle()
                                .strokeBorder(coinBorder, lineWidth: 0.8)
                        }

                    if hasProgressRing {
                        Circle()
                            .trim(from: 0, to: model.ringProgress)
                            .stroke(
                                BojiColor.emerald,
                                style: StrokeStyle(lineWidth: 2.5, lineCap: .round)
                            )
                            .rotationEffect(.degrees(-90))
                            .frame(width: coinDiameter, height: coinDiameter)
                    } else if isMissed {
                        Circle()
                            .strokeBorder(Color.orange.opacity(0.68), lineWidth: 2.0)
                            .frame(width: coinDiameter, height: coinDiameter)
                    } else if isPlanned && !isSelected {
                        Circle()
                            .strokeBorder(BojiColor.timerAccent.opacity(0.55), lineWidth: 1.8)
                            .frame(width: coinDiameter, height: coinDiameter)
                    }

                    if isSelected {
                        if hasProgressRing || isMissed {
                            Circle()
                                .strokeBorder(BojiColor.timerAccent.opacity(scheme == .dark ? 0.68 : 0.52), lineWidth: 1.5)
                                .frame(width: coinDiameter + 5, height: coinDiameter + 5)
                        } else {
                            Circle()
                                .strokeBorder(BojiColor.timerAccent, lineWidth: 2.0)
                                .frame(width: coinDiameter, height: coinDiameter)
                        }
                    }

                    Text("\(model.day)")
                        .font(.system(
                            size: 13,
                            weight: (isSelected || model.isToday || hasProgressRing) ? .semibold : .medium,
                            design: .rounded
                        ).monospacedDigit())
                        .foregroundStyle(
                            isSelected || model.isToday
                                ? BojiColor.timerAccent
                                : (hasProgressRing || isPlanned ? BojiColor.textPrimary : BojiColor.textSecondary.opacity(0.78))
                        )
                }
                .frame(width: coinDiameter + 5, height: coinDiameter + 5)

                Text(model.microCaption)
                    .font(.system(size: 9.5, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(hasProgressRing ? BojiColor.textSecondary : BojiColor.textTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .frame(height: 9.5)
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

// MARK: - 训练页固定单屏下半区：横线下完整 ⋯ 菜单 + 丰满空日/短日排版 + 4A 展开折周历

struct BojiTrainingDayContent222: View {
    let date: Date
    @Binding var isCalendarMonthExpanded: Bool
    let openWorkout: () -> Void
    let onAdjustDay: () -> Void
    let onOpenSummary: () -> Void
    let onMove: () -> Void
    let onRest: () -> Void
    let onShiftFromDay: () -> Void
    let onAdvanceToToday: (Date) -> Void
    let onBackfill: (Bool) -> Void
    let onOpenCardio: () -> Void
    let onPartialWorkout: () -> Void
    let onSaveAsPack: () -> Void
    let onImportHealth: () -> Void
    let onModifyCompleted: () -> Void
    let onRequestDelete: () -> Void
    let onAddExtraWorkout: (() -> Void)?
    let resumeOvernight: (() -> Void)?
    let selectDate: (Date) -> Void

    @EnvironmentObject private var store: AppStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var day: DayLog { store.log(for: date) }
    private var dayState: PlanDayState { store.calendarDay217(date).status }
    private var isToday: Bool { ClubDates.calendar.isDateInToday(date) }
    private var isPast: Bool { ClubDates.key(date) < ClubDates.key(Date()) }
    private var entries: [Exercise] { PlanCalendarDay.liveExercises(day) }
    private var liveSessions: [WorkoutSession] { (day.workoutSessions ?? []).filter { $0.cancelledAt == nil } }

    private var unfinishedSession: WorkoutSession? {
        let sessions = liveSessions.filter { item in
            item.savedAt == nil && day.exercises.contains { ex in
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
            && !hasOngoingWorkout
    }

    private var hasShiftableFollowingDays: Bool {
        let cal = ClubDates.calendar
        let start = cal.startOfDay(for: date)
        guard let end = cal.date(byAdding: .day, value: 14, to: start) else { return false }
        return ClubShiftRules.movableDates(state: store.state, includeToday: true)
            .contains { $0 >= start && $0 <= end }
    }

    private var canPartialSelect: Bool {
        !isPast && !isCompletedDay && !hasOngoingWorkout && day.trainingLog.exercises.filter { !$0.sets.contains(where: \.validCompletion) }.count >= 2
    }

    private var canDeleteTraining: Bool {
        !day.exercises.isEmpty || !day.trainingLog.exercises.isEmpty || !liveSessions.isEmpty
    }

    private var hasRecordsOrPlan: Bool {
        !day.exercises.isEmpty || !day.trainingLog.exercises.isEmpty
    }

    private var sessionSelection: Binding<UUID> {
        Binding(
            get: { day.activeWorkoutSessionID ?? liveSessions.last?.id ?? UUID() },
            set: { _ = store.selectWorkoutSession($0, on: date) }
        )
    }

    private func sessionClock(_ id: UUID) -> String {
        guard let session = liveSessions.first(where: { $0.id == id }),
              let time = session.startedAt ?? session.savedAt else { return "未开始" }
        return ClubDates.label(time, format: "HH:mm")
    }

    /// 自动寻找所选日期之后最近一天已排好的训练（供休息日 / 空日 / 短练日承接节律）。
    private var nextUpcomingPlannedDay: (date: Date, focus: String, count: Int)? {
        let cal = ClubDates.calendar
        let base = cal.startOfDay(for: max(Date(), date))
        for offset in 1...14 {
            guard let candidate = cal.date(byAdding: .day, value: offset, to: base) else { continue }
            let info = store.calendarDay217(candidate)
            let cLog = store.log(for: candidate)
            let cEntries = PlanCalendarDay.liveExercises(cLog)
            if !cEntries.isEmpty, info.status == .futurePlanned || info.status == .todayPending {
                let focus = PlanWeekCard.primaryFocusLabel(for: candidate, state: info.status, exercises: cEntries)
                let label = focus.isEmpty ? (cEntries.first?.displayName ?? "训练计划") : focus
                return (candidate, label, cEntries.count)
            }
        }
        return nil
    }

    /// 所选日期所在自然周的出勤统计（真实数据）。
    private var weekRhythmStats: (trained: Int, target: Int, totalSets: Int) {
        let cal = ClubDates.calendar
        let target = max(1, store.state.profile.daysPerWeek)
        let startOfAnchor = cal.startOfDay(for: date)
        let weekdayIdx = (cal.component(.weekday, from: startOfAnchor) + 5) % 7
        let monday = cal.date(byAdding: .day, value: -weekdayIdx, to: startOfAnchor) ?? startOfAnchor
        var trained = 0
        var sets = 0
        for offset in 0..<7 {
            guard let d = cal.date(byAdding: .day, value: offset, to: monday) else { continue }
            let log = store.log(for: d)
            let doneSets = PlanCalendarDay.liveExercises(log).flatMap(\.sets).filter(\.validCompletion).count
            sets += doneSets
            if log.hasConfirmedTraining || doneSets > 0 { trained += 1 }
        }
        return (trained, target, sets)
    }

    private var summarySubtitle: String {
        let totalSets = entries.reduce(0) { $0 + $1.sets.count }
        let doneSets = entries.reduce(0) { $0 + $1.sets.filter(\.validCompletion).count }
        let estMin = max(15, totalSets * 3)
        if isToday, resumeOvernight != nil {
            return "上一场训练尚未结束，点右下 + 回到原场次"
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
            return "计划休息日"
        }
        if isPast {
            return "往期未记录"
        }
        return isToday ? "今日暂无安排" : "暂无训练安排"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // 横线下方第一行：当日摘要 + 展开整月（周历态） + 放大顺手的 32×32pt 完整 ⋯ 菜单
            HStack(alignment: .center, spacing: 8) {
                Text(summarySubtitle)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(BojiColor.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.84)

                Spacer(minLength: 4)

                if !isCalendarMonthExpanded {
                    Button {
                        BojiHaptics.selection()
                        withAnimation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.86)) {
                            isCalendarMonthExpanded = true
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Text("展开整月")
                                .font(.caption.weight(.semibold))
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9.5, weight: .bold))
                        }
                        .foregroundStyle(BojiColor.timerAccent)
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .bojiControlGlass(in: Capsule(), interactive: true)
                    }
                    .buttonStyle(.bojiTap)
                }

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
                            .font(.caption.weight(.medium))
                            .foregroundStyle(BojiColor.textPrimary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(BojiColor.textTertiary)
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 36)
                    .bojiControlGlass(in: RoundedRectangle(cornerRadius: 14, style: .continuous), interactive: true)
                }
                .buttonStyle(.bojiTap)
            }

            if entries.isEmpty {
                emptyOrRestDaySection
            } else if entries.count <= 2 && isCalendarMonthExpanded {
                shortDayRichSection
            } else if isCalendarMonthExpanded {
                compactFixedExercisePreview
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        exerciseRows(items: entries, showAll: true, spacious: false)
                        if !ClubDates.isFuture(date) {
                            BojiExternalWorkoutRows(date: date, asCard: false)
                                .padding(.top, 8)
                        }
                    }
                    .padding(.bottom, 64)
                }
                .bojiScrollBounce()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: 完整当日 ⋯ 菜单（位于横线下方右侧 32×32pt 圆形液态玻璃钮，补齐全部 7 项实用操作）

    private var dayOverflowMenu: some View {
        Menu {
            // 1. 调整与场次（进行中时保护排期不被误删改）
            if !entries.isEmpty && !isPast && !hasOngoingWorkout {
                Button { onAdjustDay() } label: { Label("调整动作与组数", systemImage: "pencil") }
                if canPartialSelect {
                    Button { onPartialWorkout() } label: { Label("只练其中几个", systemImage: "checklist") }
                }
            }
            if isCompletedDay {
                Button { onModifyCompleted() } label: { Label("重新编辑已完成训练", systemImage: "square.and.pencil") }
            }
            if liveSessions.count >= 2 {
                Picker("切换当天场次", selection: sessionSelection) {
                    ForEach(liveSessions) { session in
                        Text("\(sessionClock(session.id)) 场次").tag(session.id)
                    }
                }
            }

            // 2. 排期与休息（进行中时隐藏换日期与改休息日）
            if !entries.isEmpty && !isPast && !hasOngoingWorkout {
                Section {
                    Button { onMove() } label: { Label("换到别的日子", systemImage: "calendar") }
                    if canEditRest {
                        Button { onRest() } label: { Label("改为休息日", systemImage: "moon.zzz") }
                        if hasShiftableFollowingDays {
                            Button { onShiftFromDay() } label: { Label("休息，后面往后推一天", systemImage: "arrow.right.to.line") }
                        }
                    }
                }
            }
            if dayState == .futurePlanned,
               AdvanceRules217.canMove(day),
               AdvanceRules217.canReceiveToday(store.state) {
                Button { onAdvanceToToday(date) } label: { Label("提前到今天练", systemImage: "arrow.uturn.left") }
            }

            // 3. 复用、补记与导入
            Section {
                if hasRecordsOrPlan {
                    Button { onSaveAsPack() } label: { Label("存为我的训练包", systemImage: "square.and.arrow.down") }
                }
                if !isPast, let onAddExtraWorkout, !entries.isEmpty {
                    Button { onAddExtraWorkout() } label: { Label("再新增一场训练", systemImage: "plus.circle") }
                }
                if isPast {
                    Button { onBackfill(isCompletedDay) } label: { Label(isCompletedDay ? "再补记一场" : "补记这天训练", systemImage: "clock.arrow.circlepath") }
                }
                Button { onOpenCardio() } label: { Label("跑步与有氧", systemImage: "figure.run") }
                if !ClubDates.isFuture(date) {
                    Button { onImportHealth() } label: { Label("从 Apple 健康导入其他运动", systemImage: "figure.outdoor.cycle") }
                }
            }

            // 4. 危险操作：删除今日 / 这天训练
            if canDeleteTraining {
                Section {
                    Button(role: .destructive) {
                        onRequestDelete()
                    } label: {
                        Label(isToday ? "删除今日训练" : "删除这天训练", systemImage: "trash")
                    }
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(BojiColor.textPrimary)
                .frame(width: 32, height: 32)
                .bojiControlGlass(in: Circle(), interactive: true)
        }
        .accessibilityLabel("更多当天训练操作")
        .accessibilityIdentifier("training-day-more")
    }

    // MARK: 排版 A：空日 / 休息日丰满无框节律面板（告别空洞大白板）

    private var emptyOrRestDaySection: some View {
        let iconName: String = dayState == .restDay ? "moon.stars.fill" : (isPast ? "clock.arrow.circlepath" : "figure.mind.and.body")
        let iconTint: Color = dayState == .restDay ? Color(red: 0.42, green: 0.48, blue: 0.86) : BojiColor.timerAccent
        let headline: String = dayState == .restDay
            ? "主动恢复日"
            : (isPast ? "这天未记录训练" : (isToday ? "今天留白，随时开练" : "这天暂无训练安排"))
        let detail: String = dayState == .restDay
            ? "让肌群与神经系统充分修复，保持良好睡眠与蛋白摄入"
            : (isPast ? "点右下角 + 可补记力量、有氧或导入健康运动" : "点右下角 + 自由挑动作、选训练包或开始跑步有氧")
        let rhythm = weekRhythmStats

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                ZStack {
                    Circle()
                        .fill(iconTint.opacity(0.12))
                        .frame(width: 38, height: 38)
                    Image(systemName: iconName)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(iconTint)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(headline)
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(BojiColor.textSecondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 2)

            if !isPast, let next = nextUpcomingPlannedDay {
                Rectangle().fill(BojiColor.editorialHairline).frame(height: 0.5)

                let canAdvance = isToday && AdvanceRules217.canMove(store.log(for: next.date)) && AdvanceRules217.canReceiveToday(store.state)
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("下一练  \(ClubDates.label(next.date, format: "M月d日 EEEE"))")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(BojiColor.textSecondary)
                        Text("\(next.focus)  \(next.count) 个动作")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    Button {
                        BojiHaptics.selection()
                        if canAdvance {
                            onAdvanceToToday(next.date)
                        } else {
                            selectDate(next.date)
                        }
                    } label: {
                        Text(canAdvance ? "提前今天" : "查看")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(BojiColor.timerAccent)
                            .padding(.horizontal, 11)
                            .frame(height: 28)
                            .bojiControlGlass(in: Capsule(), interactive: true)
                    }
                    .buttonStyle(.bojiTap)
                }
                .padding(.trailing, 62)
            } else {
                Rectangle().fill(BojiColor.editorialHairline).frame(height: 0.5)

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("本周训练节律")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(BojiColor.textSecondary)
                        Spacer()
                        Text("已练 \(rhythm.trained) / \(rhythm.target) 天" + (rhythm.totalSets > 0 ? "  \(rhythm.totalSets) 组" : ""))
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(BojiColor.textPrimary)
                    }
                    GeometryReader { g in
                        let ratio = min(1.0, Double(rhythm.trained) / Double(max(1, rhythm.target)))
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.primary.opacity(0.08))
                            if ratio > 0 {
                                Capsule()
                                    .fill(rhythm.trained >= rhythm.target ? BojiColor.emerald : BojiColor.timerAccent)
                                    .frame(width: max(6, g.size.width * CGFloat(ratio)))
                            }
                        }
                    }
                    .frame(height: 5)
                }
                .padding(.trailing, 62)
            }

            if !ClubDates.isFuture(date) {
                BojiExternalWorkoutRows(date: date, asCard: false)
            }
        }
        .padding(.bottom, 62)
        .clipped()
    }

    // MARK: 排版 B：1–2 个动作短练日（根据剩余高度自适应舒展 / 紧致行高，绝不硬截断，并保留健康导入运动）

    private var shortDayRichSection: some View {
        let rhythm = weekRhythmStats
        return GeometryReader { geo in
            let usable = max(60, geo.size.height - 62)
            let spaciousRowsHeight = CGFloat(entries.count) * 54
            let compactRowsHeight = CGFloat(entries.count) * 41
            let useSpacious = usable >= spaciousRowsHeight + 38
            let showFooter = usable >= (useSpacious ? spaciousRowsHeight : compactRowsHeight) + 32

            VStack(alignment: .leading, spacing: 0) {
                exerciseRows(items: entries, showAll: true, spacious: useSpacious)

                if !ClubDates.isFuture(date) {
                    BojiExternalWorkoutRows(date: date, asCard: false)
                        .padding(.top, 4)
                }

                if showFooter {
                    Rectangle()
                        .fill(BojiColor.editorialHairline)
                        .frame(height: 0.5)
                        .padding(.top, 6)

                    HStack(spacing: 10) {
                        if !isPast, let next = nextUpcomingPlannedDay {
                            Text("下一练 \(ClubDates.label(next.date, format: "M月d日")) \(next.focus)")
                                .font(.caption)
                                .foregroundStyle(BojiColor.textSecondary)
                                .lineLimit(1)
                        } else {
                            Text("本周已练 \(rhythm.trained)/\(rhythm.target) 天")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                        Spacer(minLength: 4)
                    }
                    .padding(.top, 8)
                    .padding(.trailing, 64)
                }
            }
            .padding(.bottom, 62)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipped()
        }
    }

    // MARK: 排版 C：3+ 动作固定单屏自适应预览（4A 展开全部即折周历）

    private var compactFixedExercisePreview: some View {
        GeometryReader { geo in
            let usableHeight = max(44, geo.size.height - 56)
            let rowUnit: CGFloat = 41
            let fitAllCount = max(1, Int(floor(usableHeight / rowUnit)))
            let limit: Int = entries.count <= fitAllCount
                ? entries.count
                : max(1, min(4, Int(floor(max(rowUnit, usableHeight - 28) / rowUnit))))
            let shown = Array(entries.prefix(limit))

            VStack(alignment: .leading, spacing: 0) {
                exerciseRows(items: shown, showAll: entries.count <= limit, spacious: false)

                if entries.count > limit {
                    Button {
                        BojiHaptics.selection()
                        withAnimation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.86)) {
                            isCalendarMonthExpanded = false
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text("展开全部 \(entries.count) 个动作")
                                .font(.system(size: 13, weight: .semibold))
                            Image(systemName: "chevron.up")
                                .font(.system(size: 10, weight: .bold))
                        }
                        .foregroundStyle(BojiColor.timerAccent)
                        .padding(.leading, 28)
                        .padding(.top, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.bojiTap)
                    .accessibilityIdentifier("training-expand-all-exercises")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .clipped()
    }

    @ViewBuilder
    private func exerciseRows(items: [Exercise], showAll: Bool, spacious: Bool) -> some View {
        let nextActiveIdx = entries.firstIndex { $0.sets.contains { !$0.validCompletion } }
        ForEach(Array(items.enumerated()), id: \.element.id) { idx, ex in
            let done = ex.sets.filter(\.validCompletion).count
            let total = ex.sets.count
            let completed = total > 0 && done >= total
            let isCurrent = nextActiveIdx == idx
            let prevCompleted = idx > 0 && {
                let prev = items[idx - 1]
                return !prev.sets.isEmpty && prev.sets.allSatisfy(\.validCompletion)
            }()
            let isLastShown = idx == items.count - 1 && showAll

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
                HStack(alignment: .center, spacing: 12) {
                    BojiTimelineNodeRail222(
                        isFirst: idx == 0,
                        isLast: isLastShown,
                        isCompleted: completed,
                        isCurrent: isCurrent,
                        prevCompleted: prevCompleted
                    )

                    VStack(alignment: .leading, spacing: spacious ? 3 : 1) {
                        HStack(spacing: 6) {
                            Text(ex.displayName)
                                .font(.system(size: spacious ? 15.5 : 14.5, weight: .semibold))
                                .foregroundStyle(BojiColor.textPrimary)
                                .lineLimit(1)
                            if spacious, !ex.muscle.isEmpty {
                                Text(ex.muscle)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(BojiColor.textSecondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(Color.primary.opacity(0.06), in: Capsule())
                            }
                        }
                        Text(BojiTrainingEditorialHero220.exerciseDoseLine(ex))
                            .font(.system(size: spacious ? 12.5 : 11.5).monospacedDigit())
                            .foregroundStyle(BojiColor.textSecondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 6)

                    HStack(spacing: 5) {
                        Text(done > 0 ? "\(done)/\(total) 组" : "\(total) 组")
                            .font(.system(size: 13, weight: .semibold).monospacedDigit())
                            .foregroundStyle(completed ? BojiColor.emerald : BojiColor.textSecondary)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(BojiColor.textTertiary.opacity(0.75))
                    }
                }
                .frame(minHeight: spacious ? 54 : 40)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if idx < items.count - 1 {
                Rectangle()
                    .fill(BojiColor.editorialHairline)
                    .frame(height: 0.5)
                    .padding(.leading, 28)
            }
        }
    }
}

// MARK: - 训练页唯一右下角「+」液态玻璃按钮 & 原位滑出半屏启动卡（Apple 原生形变交互）

struct BojiTrainingLaunchMorphHost224: View {
    let date: Date
    @Binding var isPresented: Bool
    let openWorkout: () -> Void
    let onOpenFreeLibrary: () -> Void
    let onOpenCardio: () -> Void
    let onOpenPacks: () -> Void
    let onOpenMyPlans: () -> Void
    let onOpenSummary: () -> Void
    let onBackfill: (Bool) -> Void
    let onAddExtraWorkout: (() -> Void)?
    let onImportHealth: () -> Void
    let resumeOvernight: (() -> Void)?

    @EnvironmentObject private var store: AppStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var launchMorphNS
    @State private var dragOffsetY: CGFloat = 0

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

    private var cardDateTitle: String {
        if isToday { return "今天  \(ClubDates.label(date, format: "M月d日"))" }
        return ClubDates.label(date, format: "M月d日 EEEE")
    }

    private var plannedSummaryLine: String {
        let totalSets = entries.reduce(0) { $0 + $1.sets.count }
        let estMin = max(15, totalSets * 3)
        let focus = PlanWeekCard.primaryFocusLabel(for: date, state: dayState, exercises: entries)
        let prefix = (!focus.isEmpty && focus != "训练") ? "\(focus)  " : ""
        return "\(prefix)\(entries.count) 个动作  \(totalSets) 组  约 \(estMin) 分钟"
    }

    private func closeCard(then action: (() -> Void)? = nil) {
        withAnimation(reduceMotion ? .easeOut(duration: 0.16) : .spring(response: 0.36, dampingFraction: 0.86)) {
            isPresented = false
            dragOffsetY = 0
        }
        if let action {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
                action()
            }
        }
    }

    var body: some View {
        GeometryReader { hostGeo in
            let maxCardHeight = max(280, hostGeo.size.height * 0.74)
            ZStack(alignment: .bottomTrailing) {
                // 柔雾遮罩：轻点卡片上方空白处立刻缩回右下角 + 圆钮
                if isPresented {
                    ZStack {
                        Rectangle()
                            .fill(.ultraThinMaterial)
                            .opacity(0.62)
                        Color.black.opacity(0.18)
                    }
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture {
                        BojiHaptics.tick()
                        closeCard()
                    }
                    .transition(.opacity)
                    .accessibilityLabel("关闭启动面板")
                }

                if isPresented {
                    halfScreenLaunchCard(maxCardHeight: maxCardHeight)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 10)
                        .offset(y: max(-14, dragOffsetY))
                        .gesture(
                            DragGesture(minimumDistance: 8)
                                .onChanged { value in
                                    let dy = value.translation.height
                                    dragOffsetY = dy > 0 ? dy : dy * 0.16
                                }
                                .onEnded { value in
                                    if value.predictedEndTranslation.height > 90 || dragOffsetY > 75 {
                                        BojiHaptics.tick()
                                        closeCard()
                                    } else {
                                        withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                                            dragOffsetY = 0
                                        }
                                    }
                                }
                        )
                        .frame(maxWidth: .infinity, alignment: .center)
                        .transition(.opacity)
                        .zIndex(2)
                } else {
                    // 唯一底部按钮：右下角 52×52pt 曜石黑液态玻璃 + 圆钮（进行中时带呼吸绿点）
                    Button {
                        BojiHaptics.selection()
                        withAnimation(reduceMotion ? .easeOut(duration: 0.18) : .spring(response: 0.42, dampingFraction: 0.84)) {
                            isPresented = true
                        }
                    } label: {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: "plus")
                                .font(.system(size: 21, weight: .semibold))
                                .foregroundStyle(BojiColor.invertedInk)
                                .frame(width: 52, height: 52)
                                .bojiProminentGlass(in: Circle(), interactive: true)
                                .matchedGeometryEffect(id: "training-plus-morph", in: launchMorphNS)

                            if isResume {
                                Circle()
                                    .fill(BojiColor.emerald)
                                    .frame(width: 10, height: 10)
                                    .overlay(Circle().stroke(BojiColor.editorialCanvas, lineWidth: 2))
                                    .offset(x: -2, y: 2)
                            }
                        }
                    }
                    .buttonStyle(.bojiTap)
                    .transition(.opacity)
                    .padding(.trailing, 18)
                    .padding(.bottom, 12)
                    .accessibilityLabel(isResume ? "继续或新增训练" : (isPast ? "补记这天训练" : "开始或新增训练"))
                    .accessibilityIdentifier("training-primary-cta")
                    .zIndex(1)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        }
    }

    private func halfScreenLaunchCard(maxCardHeight: CGFloat) -> some View {
        let cardShape = RoundedRectangle(cornerRadius: 32, style: .continuous)
        return VStack(alignment: .leading, spacing: 14) {
            // 顶部拖动手柄 + 日期标题 + 关闭圆钮（固定在卡顶，随时可下拉收起）
            VStack(spacing: 8) {
                Capsule(style: .continuous)
                    .fill(BojiColor.textTertiary.opacity(0.36))
                    .frame(width: 36, height: 4)
                    .padding(.top, 10)

                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(isPast ? "补记训练" : (isResume ? "训练进行中" : "开始训练"))
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(BojiColor.textPrimary)
                        Text(cardDateTitle)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                    Spacer()
                    Button {
                        BojiHaptics.tick()
                        closeCard()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(BojiColor.textSecondary)
                            .frame(width: 30, height: 30)
                            .bojiControlGlass(in: Circle(), interactive: true)
                    }
                    .buttonStyle(.bojiTap)
                    .accessibilityLabel("关闭")
                }
            }

            // 常规屏直接自然撑开，超大字体 / 小屏自动切换为内部可滚不越界
            ViewThatFits(in: .vertical) {
                launchCardBodyContent
                ScrollView(.vertical, showsIndicators: false) {
                    launchCardBodyContent
                }
                .bojiScrollBounce()
                .frame(maxHeight: max(180, maxCardHeight - 96))
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 18)
        .frame(maxWidth: min(ClubUI.contentWidth, 460))
        .background {
            ZStack {
                Color.clear
                    .clubFloatingGlass(in: cardShape)
                cardShape
                    .fill(BojiColor.editorialCanvas.opacity(scheme == .dark ? 0.84 : 0.90))
            }
            .matchedGeometryEffect(id: "training-plus-morph", in: launchMorphNS)
        }
        .clipShape(cardShape)
        .shadow(color: .black.opacity(scheme == .dark ? 0.45 : 0.16), radius: 28, y: 8)
    }

    private var launchCardBodyContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            // 首行情景主操作（今日有计划 / 进行中 / 已完成 / 过去补记）
            launchHeroBlock

            // 2×2 原生液态玻璃快启宫格
            launchOptionsGrid

            if !ClubDates.isFuture(date) {
                Rectangle().fill(BojiColor.editorialHairline).frame(height: 0.5)
                Button {
                    BojiHaptics.tick()
                    closeCard { onImportHealth() }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "figure.outdoor.cycle")
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(BojiColor.emerald)
                        Text("从 Apple 健康导入其他运动")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(BojiColor.textPrimary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(BojiColor.textTertiary)
                    }
                    .frame(height: 36)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.bojiTap)
            }
        }
    }

    @ViewBuilder
    private var launchHeroBlock: some View {
        if hasEndedUnconfirmed || isResume {
            Button {
                BojiHaptics.tick()
                closeCard {
                    if isToday, let resumeOvernight {
                        resumeOvernight()
                    } else {
                        if let s = unfinishedSession, s.id != day.activeWorkoutSessionID {
                            _ = store.selectWorkoutSession(s.id, on: date)
                        }
                        openWorkout()
                    }
                }
            } label: {
                HStack(spacing: 10) {
                    Circle()
                        .fill(BojiColor.emerald)
                        .frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(hasEndedUnconfirmed ? "确认并保存训练" : "继续当前训练")
                            .font(.system(size: 16, weight: .semibold))
                        Text(plannedSummaryLine)
                            .font(.caption)
                            .opacity(0.76)
                    }
                    Spacer()
                    Image(systemName: "arrow.right")
                        .font(.system(size: 14, weight: .bold))
                }
                .foregroundStyle(BojiColor.invertedInk)
                .padding(.horizontal, 18)
                .frame(height: 58)
                .frame(maxWidth: .infinity)
                .bojiProminentGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: true)
            }
            .buttonStyle(.bojiTap)
        } else if isToday && !entries.isEmpty && !isCompletedDay {
            Button {
                BojiHaptics.tick()
                closeCard { openWorkout() }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 15, weight: .bold))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("开始今日训练")
                            .font(.system(size: 16, weight: .semibold))
                        Text(plannedSummaryLine)
                            .font(.caption)
                            .opacity(0.76)
                            .lineLimit(1)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .bold))
                        .opacity(0.8)
                }
                .foregroundStyle(BojiColor.invertedInk)
                .padding(.horizontal, 18)
                .frame(height: 58)
                .frame(maxWidth: .infinity)
                .bojiProminentGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: true)
            }
            .buttonStyle(.bojiTap)
        } else if isCompletedDay && !isPast {
            HStack(spacing: 10) {
                Button {
                    BojiHaptics.tick()
                    closeCard { onAddExtraWorkout?() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus")
                            .font(.system(size: 13.5, weight: .bold))
                        Text("再新增一场")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    .foregroundStyle(BojiColor.invertedInk)
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .bojiProminentGlass(in: Capsule(), interactive: true)
                }
                .buttonStyle(.bojiTap)

                Button {
                    BojiHaptics.tick()
                    closeCard { onOpenSummary() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "doc.text")
                            .font(.system(size: 13, weight: .semibold))
                        Text("看总结")
                            .font(.system(size: 14.5, weight: .semibold))
                    }
                    .foregroundStyle(BojiColor.textPrimary)
                    .padding(.horizontal, 16)
                    .frame(height: 46)
                    .bojiControlGlass(in: Capsule(), interactive: true)
                }
                .buttonStyle(.bojiTap)
            }
        } else if isPast {
            Button {
                BojiHaptics.tick()
                closeCard { onBackfill(isCompletedDay) }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 15, weight: .semibold))
                    Text(isCompletedDay ? "再补记一场力量训练" : "补记这天力量训练")
                        .font(.system(size: 15.5, weight: .semibold))
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12.5, weight: .bold))
                }
                .foregroundStyle(BojiColor.invertedInk)
                .padding(.horizontal, 18)
                .frame(height: 50)
                .frame(maxWidth: .infinity)
                .bojiProminentGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous), interactive: true)
            }
            .buttonStyle(.bojiTap)
        }
    }

    @ViewBuilder
    private var launchOptionsGrid: some View {
        if isPast {
            HStack(spacing: 10) {
                launchTile(symbol: "figure.run", title: "补记跑步与有氧", subtitle: "户外跑与室内器械", tint: BojiColor.emerald) {
                    closeCard { onOpenCardio() }
                }
                launchTile(symbol: "square.stack.3d.up", title: "套用训练包补记", subtitle: "选择常用模板", tint: BojiColor.timerAccent) {
                    closeCard { onOpenPacks() }
                }
            }
        } else {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    launchTile(symbol: "dumbbell.fill", title: "自由力量训练", subtitle: "从动作库挑动作", tint: BojiColor.textPrimary) {
                        closeCard { onOpenFreeLibrary() }
                    }
                    launchTile(symbol: "figure.run", title: "跑步与有氧", subtitle: "户外跑与器械", tint: BojiColor.emerald) {
                        closeCard { onOpenCardio() }
                    }
                }
                HStack(spacing: 10) {
                    launchTile(symbol: "square.stack.3d.up", title: "常用训练包", subtitle: "套用精选或自建", tint: BojiColor.timerAccent) {
                        closeCard { onOpenPacks() }
                    }
                    launchTile(symbol: "calendar.badge.plus", title: "制定周期计划", subtitle: "AI 生成与周计划板", tint: BojiColor.aiViolet) {
                        closeCard { onOpenMyPlans() }
                    }
                }
            }
        }
    }

    private func launchTile(symbol: String, title: String, subtitle: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button {
            BojiHaptics.tick()
            action()
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(BojiColor.textSecondary)
                        .lineLimit(1)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .bojiControlGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: true)
        }
        .buttonStyle(.bojiTap)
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
        let rhrVal: String = {
            if let r = rhrReading { return "\(r.value) 次/分" }
            if let v = healthDay?.restingHeartRate?.value { return "\(Int(v.rounded())) 次/分" }
            if let v = healthDay?.steps?.value { return "\(Int(v.rounded()).formatted(.number.grouping(.automatic))) 步" }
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
            guard let v = dayHealth?.steps?.value else { return "—" }
            return "\(Int(v.rounded()).formatted(.number.grouping(.automatic))) 步"
        }()
        let distStr: String = {
            guard let v = dayHealth?.distanceKM?.value else { return "—" }
            return String(format: "%.2f 公里", v)
        }()
        let flightsStr: String = {
            guard let v = dayHealth?.flightsClimbed?.value else { return "—" }
            return "\(Int(v.rounded())) 层"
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

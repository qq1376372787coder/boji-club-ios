import SwiftUI
import UIKit

// MARK: - BUILD222：苹果原生液态玻璃交互与编辑美学组件层
// 1) 首页底部三联「2D 轴锁跟手横滑 + 1:1 液态玻璃展开 + 原生玻璃分段栏」面板
// 2) 训练页「极简纵向节拍时间轴 + 顶部完成环 + 底部悬浮曜石黑液态玻璃主操作栏」（方案 C）
// 3) 记录页「无框全幅铺开式」纯白 / 纯黑画布精要组件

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

    var shortTitle: String {
        switch self {
        case .training: return "训练"
        case .diet: return "饮食"
        case .brief: return "简报"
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

// MARK: - 独立 120Hz 物理形变控制器（纯净苹果阻尼弹簧，零多余光圈特效）

@MainActor
final class BojiHomeDeckPhysics220: ObservableObject {
    /// 0 = 92pt 悬浮玻璃卡，1 = 75% 展开原生液态玻璃面板；支持橡皮筋微过冲 [-0.08 ... 1.06]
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

// MARK: - 首页底部原生三联可形变液态玻璃面板宿主（收起态 + 展开态双态丝滑横滑 + 全原生液态玻璃）

struct BojiHomeMorphDeckHost220: View {
    @Binding var selectedPanel: BojiHomePanelKind
    @ObservedObject var physics: BojiHomeDeckPhysics220
    let screenHeight: CGFloat
    let maxWidth: CGFloat
    let compact: Bool
    let activeWorkout: ActiveWorkoutSnapshot?
    let exercises: [Exercise]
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

    private enum DragAxis { case horizontal, vertical }

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var ai: AIService
    @EnvironmentObject private var weekly: WeeklyReviewService
    @EnvironmentObject private var health: HealthDataService
    @ObservedObject private var bodyInsightsStore = B180BodyInsightsStore.shared
    @Environment(\.bojiTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var deckSegmentNS
    @State private var horizontalDragOffset: CGFloat = 0
    @State private var lockedAxis: DragAxis? = nil

    private let collapsedHeight: CGFloat = 92
    private var expandedHeight: CGFloat {
        max(440, min(640, screenHeight * 0.74))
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

    private var recoveryScore: Int? {
        guard health.enabled, let ins = bodyInsightsStore.insights(for: Date()) else { return nil }
        return B180Recovery.compute(ins).score
    }

    var body: some View {
        let p = max(0, min(1.06, physics.progress))
        let showingMorph = p > 0.02 || physics.isDragging || physics.isExpanded

        ZStack(alignment: .bottom) {
            // 顶部柔和虚化遮罩：保留顶部 25% 舞台视觉呼吸，轻点任意处平滑缩回小卡片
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

            // 收起态常驻 ZStack：上滑拖动期间绝不卸载，保证 1:1 垂直拖拽手势从起点到松手全程不断裂
            collapsedDeck
                .frame(maxWidth: maxWidth)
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
            horizontalDragOffset = 0
            lockedAxis = nil
        }
        .bojiOnChange(of: selectedPanel) { _, _ in
            BojiHaptics.selection()
        }
    }

    // MARK: 收起态：统一 2D 轴锁三联原生液态玻璃轮播（横滑 1:1 切卡，上滑 1:1 展开，零冲突）

    private var collapsedDeck: some View {
        VStack(spacing: 8) {
            collapsedCarousel
            pagerDots
        }
    }

    private var collapsedCarousel: some View {
        GeometryReader { geo in
            let viewportW = max(240, geo.size.width)
            let sideInset: CGFloat = 18
            let spacing: CGFloat = 12
            let cardW = max(200, viewportW - sideInset * 2)
            let step = cardW + spacing
            let baseOffset = -CGFloat(selectedPanel.rawValue) * step + horizontalDragOffset

            HStack(spacing: spacing) {
                ForEach(BojiHomePanelKind.allCases) { kind in
                    let centerDelta = abs((CGFloat(kind.rawValue) * step + baseOffset) / max(1, step))
                    let clampedDelta = min(1, centerDelta)
                    collapsedPanelCard(kind)
                        .frame(width: cardW)
                        .scaleEffect(1 - clampedDelta * 0.035)
                        .opacity(1 - clampedDelta * 0.20)
                }
            }
            .padding(.horizontal, sideInset)
            .offset(x: baseOffset)
            .frame(width: viewportW, height: 98, alignment: .leading)
            .contentShape(Rectangle())
            .simultaneousGesture(
                DragGesture(minimumDistance: 8, coordinateSpace: .global)
                    .onChanged { value in
                        if lockedAxis == nil {
                            let dx = abs(value.translation.width)
                            let dy = abs(value.translation.height)
                            guard max(dx, dy) >= 8 else { return }
                            if dx >= dy * 0.9 {
                                lockedAxis = .horizontal
                            } else if value.translation.height < 0 {
                                lockedAxis = .vertical
                                horizontalDragOffset = 0
                                physics.beginDrag()
                            } else {
                                return
                            }
                        }
                        switch lockedAxis {
                        case .horizontal:
                            let raw = value.translation.width
                            let atLeftEdge = selectedPanel == .training && raw > 0
                            let atRightEdge = selectedPanel == .brief && raw < 0
                            horizontalDragOffset = (atLeftEdge || atRightEdge) ? raw * 0.26 : raw
                        case .vertical:
                            physics.updateDrag(translationY: value.translation.height, travel: travelDistance)
                        case nil:
                            break
                        }
                    }
                    .onEnded { value in
                        let axis = lockedAxis
                        lockedAxis = nil
                        switch axis {
                        case .horizontal:
                            let predicted = value.predictedEndTranslation.width
                            let threshold = step * 0.26
                            var nextIdx = selectedPanel.rawValue
                            if predicted < -threshold && nextIdx < BojiHomePanelKind.allCases.count - 1 {
                                nextIdx += 1
                            } else if predicted > threshold && nextIdx > 0 {
                                nextIdx -= 1
                            }
                            let target = BojiHomePanelKind(rawValue: nextIdx) ?? selectedPanel
                            withAnimation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.84)) {
                                selectedPanel = target
                                horizontalDragOffset = 0
                            }
                        case .vertical:
                            physics.endDrag(
                                predictedTranslationY: value.predictedEndTranslation.height,
                                travel: travelDistance,
                                reduceMotion: reduceMotion
                            )
                        case nil:
                            break
                        }
                    }
            )
        }
        .frame(height: 98)
        .bojiUnclip()
    }

    private var pagerDots: some View {
        HStack(spacing: 6) {
            ForEach(BojiHomePanelKind.allCases) { kind in
                let active = selectedPanel == kind
                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.84)) {
                        selectedPanel = kind
                        horizontalDragOffset = 0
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

    private func collapsedPanelCard(_ kind: BojiHomePanelKind) -> some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        return Group {
            switch kind {
            case .training:
                trainingCollapsedContent
            case .diet:
                dietCollapsedContent
            case .brief:
                briefCollapsedContent
            }
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
        .frame(height: collapsedHeight)
        .overlay(alignment: .top) {
            Capsule(style: .continuous)
                .fill(BojiColor.textTertiary.opacity(0.30))
                .frame(width: 28, height: 3)
                .padding(.top, 5)
                .allowsHitTesting(false)
        }
        .contentShape(shape)
        .clubFloatingGlass(in: shape)
        .onTapGesture {
            selectedPanel = kind
            physics.expand(reduceMotion: reduceMotion)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home_deck_panel_\(kind.rawValue)")
    }

    // MARK: 展开态：纯净 1:1 液态玻璃舞台（原生玻璃分段栏 + 支持任意处左右滑切页 + 顶栏下拉缩回）

    private func morphingSheet(progress p: CGFloat) -> some View {
        let clampedP = max(0, min(1, p))
        let rawHeight = collapsedHeight + (expandedHeight - collapsedHeight) * max(-0.08, p)
        let horizontalInset = 18 * max(0, 1 - min(1, p * 1.45))
        let topRadius = 26 + 8 * clampedP
        let bottomRadius = 26 * max(0, 1 - min(1, p * 1.6))
        let bottomMargin = (compact ? 28.0 : 32.0) * max(0, 1 - min(1, p * 1.6))
        let contentAlpha = max(0, min(1, (p - 0.16) / 0.50))
        let contentLift = (1 - clampedP) * 22
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: topRadius,
            bottomLeadingRadius: bottomRadius,
            bottomTrailingRadius: bottomRadius,
            topTrailingRadius: topRadius,
            style: .continuous
        )

        return ZStack(alignment: .top) {
            // 纯净液态玻璃底衬（零光圈、零波纹特效）
            ZStack {
                Color.clear
                    .clubFloatingGlass(in: shape)
                shape
                    .fill(BojiColor.editorialCanvas.opacity(scheme == .dark ? 0.80 * clampedP : 0.86 * clampedP))
            }
            .clipShape(shape)
            .ignoresSafeArea(edges: clampedP > 0.75 ? .bottom : [])

            VStack(spacing: 0) {
                morphHeader(contentAlpha: contentAlpha)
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
                    // 展开态原生横向分页：内容区左右滑动直接丝滑切换 训练 / 饮食 / 简报，并与顶部玻璃分段胶囊双向联动
                    TabView(selection: $selectedPanel) {
                        ScrollView(showsIndicators: false) {
                            expandedTrainingBody
                                .padding(.horizontal, 20)
                                .padding(.top, 8)
                                .padding(.bottom, 26)
                        }
                        .tag(BojiHomePanelKind.training)

                        ScrollView(showsIndicators: false) {
                            expandedDietBody
                                .padding(.horizontal, 20)
                                .padding(.top, 8)
                                .padding(.bottom, 26)
                        }
                        .tag(BojiHomePanelKind.diet)

                        ScrollView(showsIndicators: false) {
                            expandedBriefBody
                                .padding(.horizontal, 20)
                                .padding(.top, 8)
                                .padding(.bottom, 26)
                        }
                        .tag(BojiHomePanelKind.brief)
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    .opacity(contentAlpha)
                    .offset(y: contentLift)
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

    private func morphHeader(contentAlpha: CGFloat) -> some View {
        VStack(spacing: 10) {
            Capsule(style: .continuous)
                .fill(BojiColor.textTertiary.opacity(0.36))
                .frame(width: 38, height: 4.5)
                .padding(.top, 10)

            HStack(spacing: 10) {
                // iOS 26 原生液态玻璃分段胶囊（纯透玻璃外轨 + 滑动曜石黑玻璃选中胶囊）
                HStack(spacing: 3) {
                    ForEach(BojiHomePanelKind.allCases) { kind in
                        let active = selectedPanel == kind
                        Button {
                            guard selectedPanel != kind else { return }
                            withAnimation(reduceMotion ? nil : .spring(duration: 0.34, bounce: 0.16)) {
                                selectedPanel = kind
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: kind.symbol)
                                    .font(.system(size: 11, weight: .semibold))
                                Text(kind.shortTitle)
                                    .font(.system(size: 13.5, weight: active ? .semibold : .medium))
                            }
                            .foregroundStyle(active ? BojiColor.invertedInk : BojiColor.textSecondary)
                            .padding(.horizontal, 13)
                            .frame(height: 32)
                            .background {
                                if active {
                                    Capsule(style: .continuous)
                                        .fill(Color.clear)
                                        .bojiProminentGlass(in: Capsule(), interactive: true)
                                        .matchedGeometryEffect(id: "home-deck-glass-segment", in: deckSegmentNS)
                                }
                            }
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(active ? .isSelected : [])
                    }
                }
                .padding(3)
                .bojiControlGlass(in: Capsule(), interactive: false)
                .animation(reduceMotion ? nil : .spring(duration: 0.34, bounce: 0.16), value: selectedPanel)

                Spacer(minLength: 4)

                Button {
                    physics.collapse(reduceMotion: reduceMotion)
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(BojiColor.textSecondary)
                        .frame(width: 34, height: 34)
                        .bojiControlGlass(in: Circle(), interactive: true)
                }
                .buttonStyle(.bojiTap)
                .accessibilityLabel("收起面板")
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 8)
            .opacity(max(0.35, contentAlpha))
        }
    }

    // MARK: 收起态 3 张卡片内容

    private var trainingCollapsedContent: some View {
        let isActive = activeWorkout != nil
        let badgeTint: Color = isActive ? BojiColor.emerald : (isTodayCompleted ? BojiColor.emerald : (hasPlannedExercises ? theme.accent : BojiColor.textSecondary))
        let eyebrow: String = isActive ? "训练进行中" : (isTodayCompleted ? "今日已完成" : (hasPlannedExercises ? "今日训练" : "自由训练"))
        let ctaLabel: String = isActive ? "继续" : (isTodayCompleted ? "查看" : (hasPlannedExercises ? "开始" : "开练"))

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
                    selectedPanel = .training
                    physics.expand(reduceMotion: reduceMotion)
                }
            } label: {
                HStack(spacing: 5) {
                    if isActive {
                        Circle()
                            .fill(BojiColor.emerald)
                            .frame(width: 6, height: 6)
                    }
                    Text(ctaLabel)
                        .font(.system(size: 14, weight: .semibold))
                }
                .foregroundStyle(BojiColor.invertedInk)
                .padding(.horizontal, 16)
                .frame(height: 38)
                .bojiProminentGlass(in: Capsule(), interactive: true)
            }
            .buttonStyle(.bojiTap)
            .accessibilityIdentifier("home_deck_training_cta")
        }
    }

    private var dietCollapsedContent: some View {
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

    private var briefCollapsedContent: some View {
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
                        .foregroundStyle(BojiColor.invertedInk)
                        .padding(.horizontal, 15)
                        .frame(height: 36)
                        .bojiProminentGlass(in: Capsule(), interactive: true)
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
        if parts.isEmpty { return "上滑展开日报、状态与设备连接" }
        return parts.joined(separator: "  ")
    }

    // MARK: 展开态内容 1：开始训练（极简时间轴预览 + 曜石黑液态玻璃主钮 + 双列原生玻璃快捷块）

    private var expandedTrainingBody: some View {
        let isActive = activeWorkout != nil
        let previewRows = Array(exercises.prefix(4))
        let nextActiveIdx = exercises.firstIndex { $0.sets.contains { !$0.validCompletion } }

        return VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(isActive ? "训练进行中" : (isTodayCompleted ? "今日已完成" : (hasPlannedExercises ? "今日安排" : "自由训练")))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(isActive || isTodayCompleted ? BojiColor.emerald : BojiColor.timerAccent)
                    Text(trainingTitle)
                        .font(.system(size: 25, weight: .bold))
                        .tracking(-0.3)
                        .foregroundStyle(BojiColor.textPrimary)
                        .lineLimit(1)
                    Text(trainingMeta)
                        .font(.subheadline)
                        .foregroundStyle(BojiColor.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Button {
                    BojiHaptics.tick()
                    physics.collapse(reduceMotion: reduceMotion)
                    onOpenTrainingTab()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "calendar")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text("日历")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(BojiColor.textPrimary)
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                    .bojiControlGlass(in: Capsule(), interactive: true)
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
                                    .font(.system(size: 15.5, weight: .semibold))
                                    .foregroundStyle(BojiColor.textPrimary)
                                    .lineLimit(1)
                                Text(BojiTrainingEditorialHero220.exerciseDoseLine(ex))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(BojiColor.textSecondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 6)
                            Text(done > 0 ? "\(done)/\(total)" : "\(total) 组")
                                .font(.subheadline.weight(.medium).monospacedDigit())
                                .foregroundStyle(finished ? BojiColor.emerald : BojiColor.textSecondary)
                        }
                        .frame(minHeight: 50)
                    }

                    if exercises.count > previewRows.count {
                        Button {
                            BojiHaptics.tick()
                            physics.collapse(reduceMotion: reduceMotion)
                            onOpenTrainingTab()
                        } label: {
                            HStack(spacing: 6) {
                                Text("查看全部 \(exercises.count) 个动作")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(BojiColor.timerAccent)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(BojiColor.timerAccent)
                            }
                            .padding(.leading, 30)
                            .padding(.top, 8)
                        }
                        .buttonStyle(.bojiTap)
                    }
                }
            }

            Button {
                physics.collapse(reduceMotion: reduceMotion)
                if isTodayCompleted && activeWorkout == nil {
                    onOpenTrainingTab()
                } else {
                    onStartTraining()
                }
            } label: {
                HStack(spacing: 8) {
                    if isActive {
                        Circle()
                            .fill(BojiColor.emerald)
                            .frame(width: 7, height: 7)
                    } else {
                        Image(systemName: isTodayCompleted ? "doc.text.magnifyingglass" : (exercises.isEmpty ? "bolt.fill" : "play.fill"))
                            .font(.system(size: 14, weight: .semibold))
                    }
                    Text(isActive ? "继续训练" : (isTodayCompleted ? "查看训练记录" : (exercises.isEmpty ? "开始自由训练" : "开始训练")))
                }
            }
            .buttonStyle(.bojiPrimary)

            HStack(spacing: 10) {
                morphGlassTile(symbol: "square.stack.3d.up", title: "常用训练包", subtitle: "套用模板开练") {
                    physics.collapse(reduceMotion: reduceMotion)
                    onOpenPlanPacks()
                }
                morphGlassTile(symbol: "figure.run", title: "跑步与有氧", subtitle: "户外跑与器械") {
                    physics.collapse(reduceMotion: reduceMotion)
                    onOpenCardio()
                }
            }
        }
    }

    // MARK: 展开态内容 2：饮食记录（等宽大数字 + 宏量微进度轨 + 全原生液态玻璃快记）

    private var expandedDietBody: some View {
        let todayLog = store.log(for: Date())
        let schedule = DietSchedule218(store.state.days)
        let plan = schedule.plan(Date())
        let waterData = todayLog.diet218 ?? DietDay218()
        let reachedWater = plan.goal > 0 && waterData.total >= plan.goal
        let waterAccent = reachedWater ? BojiColor.emerald : BojiColor.timerAccent
        let calorieRatio = min(1.0, max(0.0, ledger.intake / max(1.0, ledger.budget)))

        return VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(ledger.shortHomeCaption)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.nutrition)
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(Int(ledger.intake.rounded()).formatted(.number.grouping(.automatic)))
                            .font(.system(size: 36, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(ledger.intake > 0 ? BojiColor.textPrimary : BojiColor.zeroValueInk)
                        Text("/ \(Int(ledger.budget.rounded()).formatted(.number.grouping(.automatic))) kcal")
                            .font(.subheadline.weight(.medium).monospacedDigit())
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                }
                Spacer(minLength: 6)
                Button {
                    BojiHaptics.tick()
                    physics.collapse(reduceMotion: reduceMotion)
                    onOpenDietTab()
                } label: {
                    Text("完整记录")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .padding(.horizontal, 12)
                        .frame(height: 32)
                        .bojiControlGlass(in: Capsule(), interactive: true)
                }
                .buttonStyle(.bojiTap)
            }

            // 热量进度细轨
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    if calorieRatio > 0 {
                        Capsule()
                            .fill(theme.nutrition)
                            .frame(width: max(6, geo.size.width * CGFloat(calorieRatio)))
                    }
                }
            }
            .frame(height: 5)

            HStack(spacing: 14) {
                macroInlineStat(label: "蛋白", actual: Int(todayLog.protein.rounded()), goal: Int(nutritionTarget.targetProteinGrams.rounded()), tint: BojiColor.macroProtein)
                macroInlineStat(label: "碳水", actual: Int(todayLog.carbs.rounded()), goal: Int(nutritionTarget.targetCarbsGrams.rounded()), tint: BojiColor.macroCarbs)
                macroInlineStat(label: "脂肪", actual: Int(todayLog.fat.rounded()), goal: Int(nutritionTarget.targetFatGrams.rounded()), tint: BojiColor.macroFat)
            }

            HStack(spacing: 10) {
                quickMealPill(symbol: "camera.fill", title: "拍照记餐", mode: "照片")
                quickMealPill(symbol: "mic.fill", title: "语音记餐", mode: "语音")
                quickMealPill(symbol: "square.and.pencil", title: "文字记餐", mode: "文字")
            }

            if let owner = store.editingAccountID {
                Rectangle().fill(BojiColor.editorialHairline).frame(height: 0.5)
                HStack(spacing: 12) {
                    Image(systemName: "drop.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(waterAccent)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("今日饮水")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(BojiColor.textSecondary)
                        Text(plan.goal > 0 ? "\(waterData.total) / \(plan.goal) ml" : "\(waterData.total) ml")
                            .font(.system(size: 16, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(BojiColor.textPrimary)
                            .contentTransition(.numericText())
                    }
                    Spacer()
                    Button {
                        let cup = Water218(ml: plan.cup, time: Date())
                        if store.recordWater218(cup, on: Date(), owner: owner) {
                            let nextTotal = store.log(for: Date()).diet218?.total ?? (waterData.total + plan.cup)
                            BojiHaptics.waterDrop(reachedGoal: plan.goal > 0 && waterData.total < plan.goal && nextTotal >= plan.goal)
                            BojiToastCenter.shared.show("已记饮水 +\(plan.cup) ml", detail: "今日共 \(nextTotal) ml", kind: .success)
                        }
                    } label: {
                        Text("+\(plan.cup) ml")
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .foregroundStyle(waterAccent)
                            .padding(.horizontal, 14)
                            .frame(height: 36)
                            .bojiControlGlass(in: Capsule(), interactive: true)
                    }
                    .buttonStyle(.bojiTap)
                }
            }

            if !todayLog.meals.isEmpty {
                Rectangle().fill(BojiColor.editorialHairline).frame(height: 0.5)
                VStack(spacing: 0) {
                    ForEach(Array(todayLog.meals.prefix(4).enumerated()), id: \.element.id) { idx, meal in
                        HStack(spacing: 12) {
                            if let fileURL = store.photoFile(for: meal) {
                                BojiAsyncMealThumbView(fileURL: fileURL, size: 38, cornerRadius: 10)
                                    .frame(width: 38, height: 38)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            } else {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Color.primary.opacity(0.06))
                                    .frame(width: 38, height: 38)
                                    .overlay {
                                        Image(systemName: "fork.knife")
                                            .font(.system(size: 12.5))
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
                        .padding(.vertical, 8)
                        if idx < min(3, todayLog.meals.count - 1) {
                            Rectangle().fill(BojiColor.editorialHairline).frame(height: 0.5).padding(.leading, 50)
                        }
                    }
                }
            }
        }
    }

    private func macroInlineStat(label: String, actual: Int, goal: Int, tint: Color) -> some View {
        let ratio = min(1.0, max(0.0, Double(actual) / Double(max(1, goal))))
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Circle().fill(tint).frame(width: 6, height: 6)
                Text(label)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(BojiColor.textSecondary)
            }
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text("\(actual)")
                    .font(.system(size: 18, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(BojiColor.textPrimary)
                Text("/ \(goal)g")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(BojiColor.textTertiary)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    if ratio > 0 {
                        Capsule()
                            .fill(tint)
                            .frame(width: max(4, geo.size.width * CGFloat(ratio)))
                    }
                }
            }
            .frame(height: 3.5)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func quickMealPill(symbol: String, title: String, mode: String) -> some View {
        Button {
            BojiHaptics.tick()
            physics.collapse(reduceMotion: reduceMotion)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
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
            .bojiControlGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous), interactive: true)
        }
        .buttonStyle(.bojiTap)
    }

    // MARK: 展开态内容 3：今日简报与身体状态（Apple Health 紧凑信息层级，一屏尽览）

    private var expandedBriefBody: some View {
        let dailyReady = B180ClubAIStatus.todayDailyReady(store: store, ai: ai)
        let weightStr = weightKG.map { String(format: "%.1f", $0) } ?? "—"
        let sleepStr = sleepHours.flatMap { $0 > 0 ? String(format: "%.1f", $0) : nil } ?? "—"
        let stepsStr = stepsCount.flatMap { $0 > 0 ? $0.formatted(.number.grouping(.automatic)) : nil } ?? "—"

        return VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Club AI 简报")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BojiColor.timerAccent)
                    Text(briefHeadline)
                        .font(.system(size: 24, weight: .bold))
                        .tracking(-0.3)
                        .foregroundStyle(BojiColor.textPrimary)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                Button {
                    BojiHaptics.tick()
                    physics.collapse(reduceMotion: reduceMotion)
                    onOpenBodyRecords()
                } label: {
                    Text("身体数据")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .padding(.horizontal, 12)
                        .frame(height: 32)
                        .bojiControlGlass(in: Capsule(), interactive: true)
                }
                .buttonStyle(.bojiTap)
            }

            HStack(spacing: 10) {
                briefReportPill(symbol: "sun.max.fill", title: "今日日报", subtitle: dailyReady ? "已生成" : "随时可看", unread: dailyUnread, tint: BojiColor.actionBlue) {
                    physics.collapse(reduceMotion: reduceMotion)
                    onOpenTodayReport()
                }
                briefReportPill(symbol: "calendar.badge.clock", title: "上周周报", subtitle: weeklyUnread ? "新周报" : "阶段复盘", unread: weeklyUnread, tint: BojiColor.emerald) {
                    physics.collapse(reduceMotion: reduceMotion)
                    onOpenLastWeekly()
                }
            }

            Rectangle().fill(BojiColor.editorialHairline).frame(height: 0.5)

            // 横向三栏 Apple Health 体征带（替代原本 3 条冗长列表行）
            HStack(spacing: 0) {
                briefVitalColumn(title: "体重", value: weightStr, unit: weightStr == "—" ? "" : "kg") {
                    physics.collapse(reduceMotion: reduceMotion)
                    onOpenBodyEntry()
                }
                Rectangle().fill(BojiColor.editorialHairline).frame(width: 0.5, height: 32)
                briefVitalColumn(title: "睡眠", value: sleepStr, unit: sleepStr == "—" ? "" : "h") {
                    physics.collapse(reduceMotion: reduceMotion)
                    onOpenBodyRecords()
                }
                Rectangle().fill(BojiColor.editorialHairline).frame(width: 0.5, height: 32)
                briefVitalColumn(title: "步数", value: stepsStr, unit: "") {
                    physics.collapse(reduceMotion: reduceMotion)
                    onOpenBodyRecords()
                }
            }
            .padding(.vertical, 2)

            Rectangle().fill(BojiColor.editorialHairline).frame(height: 0.5)

            // 底部极简双出口：穿戴设备状态 + 全部历史报告
            VStack(spacing: 0) {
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
                    .frame(height: 46)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.bojiTap)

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
                        Text("全部历史报告与实验室")
                            .font(.system(size: 14.5, weight: .medium))
                            .foregroundStyle(BojiColor.textPrimary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(BojiColor.textTertiary)
                    }
                    .frame(height: 46)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.bojiTap)
            }
        }
    }

    private func briefVitalColumn(title: String, value: String, unit: String, action: @escaping () -> Void) -> some View {
        Button {
            BojiHaptics.tick()
            action()
        } label: {
            VStack(alignment: .center, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(value)
                        .font(.system(size: 20, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(value == "—" ? BojiColor.zeroValueInk : BojiColor.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    if !unit.isEmpty {
                        Text(unit)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                }
                Text(title)
                    .font(.caption)
                    .foregroundStyle(BojiColor.textTertiary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.bojiTap)
    }

    private func briefReportPill(symbol: String, title: String, subtitle: String, unread: Bool, tint: Color, action: @escaping () -> Void) -> some View {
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
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(BojiColor.textTertiary)
                    }
                }
                Text(title)
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(BojiColor.textSecondary)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .bojiControlGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous), interactive: true)
        }
        .buttonStyle(.bojiTap)
    }

    private func morphGlassTile(symbol: String, title: String, subtitle: String, action: @escaping () -> Void) -> some View {
        Button {
            BojiHaptics.tick()
            action()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(BojiColor.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity)
            .frame(height: 54)
            .bojiControlGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous), interactive: true)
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

// MARK: - 训练页方案 C：极简纵向节拍时间轴 + 顶部完成环 + 底部悬浮曜石黑液态玻璃主操作栏

struct BojiTrainingEditorialHero220: View {
    let date: Date
    let openWorkout: () -> Void
    let openPlan: () -> Void
    let onOpenPacks: () -> Void
    let onOpenCardio: () -> Void
    let onOpenSummary: () -> Void
    let onAddExtraWorkout: (() -> Void)?
    let onMove: () -> Void
    let onRest: () -> Void
    let onAdvanceToToday: () -> Void
    let onBackfill: (Bool) -> Void
    let onAdjustDay: () -> Void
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

    private var totalSets: Int { entries.reduce(0) { $0 + $1.sets.count } }
    private var completedSets: Int { entries.reduce(0) { $0 + $1.sets.filter(\.validCompletion).count } }
    private var estimatedMinutes: Int { max(15, totalSets * 3) }

    private var completionRatio: Double {
        guard totalSets > 0 else { return 0 }
        return min(1.0, max(0.0, Double(completedSets) / Double(totalSets)))
    }

    private var eyebrowMeta: (text: String, color: Color) {
        if (isToday && resumeOvernight != nil) || hasOngoingWorkout {
            return ("训练进行中", BojiColor.emerald)
        }
        if !entries.isEmpty {
            if dayState == .completed || (totalSets > 0 && completedSets >= totalSets) {
                return ("已完成", BojiColor.emerald)
            }
            if isPast { return ("往期记录", BojiColor.textSecondary) }
            return (isToday ? "今日计划" : "计划安排", BojiColor.timerAccent)
        }
        switch dayState {
        case .restDay: return ("恢复日", BojiColor.textSecondary)
        case .moved: return ("已调整", BojiColor.textSecondary)
        default: return (isPast ? "历史日期" : "自由训练", BojiColor.textSecondary)
        }
    }

    private var focusTitle: String {
        if isToday && resumeOvernight != nil { return "训练进行中" }
        if !entries.isEmpty {
            let focus = PlanWeekCard.primaryFocusLabel(for: date, state: dayState, exercises: entries)
            if !focus.isEmpty, focus != "训练", focus != "已练", focus != "待练", focus != "今天", focus != "安排" {
                return "\(focus)训练"
            }
            return isToday ? "今日训练" : ClubDates.label(date, format: "M月d日训练")
        }
        switch dayState {
        case .restDay: return "恢复休息日"
        case .moved: return "计划已调整"
        default: return isToday ? "今天练什么" : (isPast ? "当天无记录" : "暂无安排")
        }
    }

    private var dateCaption: String {
        ClubDates.label(date, format: "M月d日 EEEE") + (isToday ? "  今天" : "")
    }

    private var canEditRest: Bool {
        !PlanMembership.plannedExercises(day, dateKey: ClubDates.key(date)).isEmpty
            && ClubDates.key(date) >= ClubDates.key(Date())
            && !PlanAdoptionRules.isProtected(day)
            && !day.hasUnconfirmedTraining
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            editorialFocusHeader

            if isToday, let resumeOvernight {
                ongoingBanner(action: resumeOvernight)
            } else if !entries.isEmpty {
                metricsSummaryStrip
                exerciseTimelineList
            } else {
                emptyHeroBody
            }

            if !ClubDates.isFuture(date) {
                BojiExternalWorkoutRows(date: date, asCard: false)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .bojiOnChange(of: ClubDates.key(date)) { _, _ in
            showAllExercises = false
        }
    }

    // MARK: 顶部大标题 + 方案 C 完成环 + 原生玻璃更多圆钮

    private var editorialFocusHeader: some View {
        let eyebrow = eyebrowMeta
        return HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    if eyebrow.color == BojiColor.emerald {
                        Circle().fill(BojiColor.emerald).frame(width: 6, height: 6)
                    }
                    Text(eyebrow.text)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(eyebrow.color)
                }
                Text(focusTitle)
                    .font(.system(size: 31, weight: .bold))
                    .tracking(-0.5)
                    .foregroundStyle(BojiColor.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(dateCaption)
                    .font(.subheadline)
                    .foregroundStyle(BojiColor.textSecondary)
            }

            Spacer(minLength: 8)

            HStack(spacing: 10) {
                topCompletionRing
                dayOverflowMenu
            }
        }
    }

    private var topCompletionRing: some View {
        let finished = totalSets > 0 && completedSets >= totalSets
        let hasProgress = completedSets > 0
        let ringColor: Color = (finished || hasProgress) ? BojiColor.emerald : BojiColor.timerAccent

        return ZStack {
            Circle()
                .stroke(BojiColor.textTertiary.opacity(0.16), lineWidth: 3.5)

            if !entries.isEmpty {
                Circle()
                    .trim(from: 0, to: max(hasProgress ? 0.04 : 0, completionRatio))
                    .stroke(ringColor, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.spring(response: 0.45, dampingFraction: 0.85), value: completionRatio)

                if finished {
                    Image(systemName: "checkmark")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(BojiColor.emerald)
                } else if hasProgress {
                    Text("\(completedSets)/\(totalSets)")
                        .font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(BojiColor.textPrimary)
                        .minimumScaleFactor(0.75)
                } else {
                    VStack(spacing: -1) {
                        Text("\(estimatedMinutes)")
                            .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(BojiColor.textPrimary)
                        Text("分")
                            .font(.system(size: 8.5, weight: .medium))
                            .foregroundStyle(BojiColor.textTertiary)
                    }
                }
            } else {
                Image(systemName: dayState == .restDay ? "moon.stars" : "dumbbell")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(BojiColor.textTertiary)
            }
        }
        .frame(width: 48, height: 48)
        .accessibilityHidden(true)
    }

    // MARK: Apple Health 风格三栏数据摘要带

    private var metricsSummaryStrip: some View {
        HStack(spacing: 0) {
            metricSummaryColumn(value: "\(entries.count)", label: "动作")
            Rectangle().fill(BojiColor.editorialHairline).frame(width: 0.5, height: 26)
            metricSummaryColumn(
                value: completedSets > 0 ? "\(completedSets)/\(totalSets)" : "\(totalSets)",
                label: completedSets > 0 ? "完成组数" : "计划组数"
            )
            Rectangle().fill(BojiColor.editorialHairline).frame(width: 0.5, height: 26)
            metricSummaryColumn(value: "\(estimatedMinutes)", label: "预计分钟")
        }
        .padding(.vertical, 12)
        .overlay(alignment: .top) {
            Rectangle().fill(BojiColor.editorialHairline).frame(height: 0.5)
        }
        .overlay(alignment: .bottom) {
            Rectangle().fill(BojiColor.editorialHairline).frame(height: 0.5)
        }
    }

    private func metricSummaryColumn(value: String, label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 21, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(BojiColor.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(BojiColor.textTertiary)
        }
        .frame(maxWidth: .infinity)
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
            Button { onOpenPacks() } label: { Label("从训练包选择", systemImage: "square.stack.3d.up") }
            Button { onOpenCardio() } label: { Label("跑步与有氧", systemImage: "figure.run") }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(BojiColor.textSecondary)
                .frame(width: 36, height: 36)
                .bojiControlGlass(in: Circle(), interactive: true)
        }
        .accessibilityLabel("更多训练选项")
    }

    private func ongoingBanner(action: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Circle().fill(BojiColor.emerald).frame(width: 8, height: 8)
            Text("上一场训练尚未结束，轻点下方继续记录原场次。")
                .font(.subheadline)
                .foregroundStyle(BojiColor.textSecondary)
        }
        .padding(.vertical, 12)
    }

    // MARK: 方案 C 核心：极简纵向节拍时间轴动作流

    private var exerciseTimelineList: some View {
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
                    if isPast {
                        onBackfill(false)
                    } else if dayState == .completed && !hasOngoingWorkout {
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

                        VStack(alignment: .leading, spacing: 3) {
                            Text(ex.displayName)
                                .font(.system(size: 16.5, weight: .semibold))
                                .foregroundStyle(BojiColor.textPrimary)
                                .lineLimit(1)
                            Text(Self.exerciseDoseLine(ex))
                                .font(.system(size: 13).monospacedDigit())
                                .foregroundStyle(BojiColor.textSecondary)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 8)

                        HStack(spacing: 8) {
                            if done > 0 && !completed && total > 0 {
                                Capsule()
                                    .fill(Color.primary.opacity(0.08))
                                    .frame(width: 28, height: 3.5)
                                    .overlay(alignment: .leading) {
                                        Capsule()
                                            .fill(BojiColor.emerald)
                                            .frame(width: max(4, 28 * CGFloat(done) / CGFloat(total)))
                                    }
                            }
                            Text(done > 0 ? "\(done)/\(total)" : "\(total) 组")
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                .foregroundStyle(completed ? BojiColor.emerald : BojiColor.textSecondary)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(BojiColor.textTertiary.opacity(0.75))
                        }
                    }
                    .frame(minHeight: 62)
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
                    .padding(.top, 14)
                }
                .buttonStyle(.bojiTap)
            }
        }
    }

    // MARK: 空白 / 休息日：留白通透的双列原生液态玻璃快捷磁贴

    private var emptyHeroBody: some View {
        VStack(alignment: .leading, spacing: 16) {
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
                    .padding(.vertical, 10)
                }
                .buttonStyle(.bojiTap)
                Rectangle().fill(BojiColor.editorialHairline).frame(height: 0.5)
            } else if dayState == .restDay {
                Text("今天安排为恢复休息日，让肌群充分修复，随时也可以自由开练。")
                    .font(.subheadline)
                    .foregroundStyle(BojiColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if !isPast {
                Text("还没有预设动作，点下方主按钮直接自由开练，或从常用模板快速开始。")
                    .font(.subheadline)
                    .foregroundStyle(BojiColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if isPast {
                HStack(spacing: 12) {
                    emptyGlassTile(symbol: "clock.arrow.circlepath", title: "补记当天训练", subtitle: "补充记录力量或有氧") {
                        onBackfill(false)
                    }
                    emptyGlassTile(symbol: "square.stack.3d.up", title: "用训练包补记", subtitle: "套用模板快速填入") {
                        onOpenPacks()
                    }
                }
            } else {
                HStack(spacing: 12) {
                    emptyGlassTile(symbol: "square.stack.3d.up", title: "常用训练包", subtitle: "胸背腿与自建模板") {
                        onOpenPacks()
                    }
                    emptyGlassTile(symbol: "figure.run", title: "跑步与有氧", subtitle: "户外跑与有氧器械") {
                        onOpenCardio()
                    }
                }
            }
        }
    }

    private func emptyGlassTile(symbol: String, title: String, subtitle: String, action: @escaping () -> Void) -> some View {
        Button {
            BojiHaptics.tick()
            action()
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: symbol)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(BojiColor.textTertiary)
                }
                Spacer(minLength: 4)
                Text(title)
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(BojiColor.textSecondary)
                    .lineLimit(1)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 98)
            .bojiControlGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: true)
        }
        .buttonStyle(.bojiTap)
    }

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

// MARK: - 训练页底部固定悬浮曜石黑原生液态玻璃主操作栏

struct BojiTrainingStickyCTA220: View {
    let date: Date
    let openWorkout: () -> Void
    let openPlan: () -> Void
    let onOpenSummary: () -> Void
    let onAddExtraWorkout: (() -> Void)?
    let onBackfill: (Bool) -> Void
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

    var body: some View {
        let isResume = (isToday && resumeOvernight != nil) || hasOngoingWorkout
        let isCompleted = !entries.isEmpty && !hasOngoingWorkout && (dayState == .completed || (dayState == .loggedOnly && (day.hasConfirmedTraining || entries.contains { $0.sets.contains(where: \.validCompletion) })))

        HStack(spacing: 10) {
            Button {
                if isToday, let resumeOvernight {
                    resumeOvernight()
                } else if hasOngoingWorkout {
                    if let s = unfinishedSession, s.id != day.activeWorkoutSessionID {
                        _ = store.selectWorkoutSession(s.id, on: date)
                    }
                    openWorkout()
                } else if isCompleted {
                    onOpenSummary()
                } else if isPast {
                    onBackfill(false)
                } else if entries.isEmpty {
                    openPlan()
                } else {
                    openWorkout()
                }
            } label: {
                HStack(spacing: 8) {
                    if isResume {
                        Circle()
                            .fill(BojiColor.emerald)
                            .frame(width: 7, height: 7)
                    } else {
                        Image(systemName: ctaSymbol(isResume: isResume, isCompleted: isCompleted))
                            .font(.system(size: 15, weight: .semibold))
                    }
                    Text(ctaTitle(isResume: isResume, isCompleted: isCompleted))
                }
            }
            .buttonStyle(.bojiPrimary)
            .accessibilityIdentifier("training-primary-cta")

            if isCompleted, let onAddExtraWorkout, !isPast {
                Button {
                    BojiHaptics.tick()
                    onAddExtraWorkout()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .frame(width: 54, height: 54)
                        .bojiControlGlass(in: Circle(), interactive: true)
                }
                .buttonStyle(.bojiTap)
                .accessibilityLabel("再加一场训练")
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .frame(maxWidth: ClubUI.contentWidth)
        .frame(maxWidth: .infinity)
        .background {
            LinearGradient(
                colors: [
                    BojiColor.editorialCanvas.opacity(0),
                    BojiColor.editorialCanvas.opacity(0.86),
                    BojiColor.editorialCanvas
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .allowsHitTesting(false)
        }
    }

    private func ctaTitle(isResume: Bool, isCompleted: Bool) -> String {
        if hasEndedUnconfirmed { return "确认本次训练" }
        if isResume { return "继续训练" }
        if isCompleted { return "查看本次总结" }
        if isPast { return "补记这天的训练" }
        if entries.isEmpty { return isToday ? "开始自由训练" : "安排这天训练" }
        return dayState == .futurePlanned ? "查看训练安排" : "开始训练"
    }

    private func ctaSymbol(isResume: Bool, isCompleted: Bool) -> String {
        if hasEndedUnconfirmed { return "checkmark.circle.fill" }
        if isResume { return "play.fill" }
        if isCompleted { return "doc.text.magnifyingglass" }
        if isPast { return "clock.arrow.circlepath" }
        if entries.isEmpty { return "bolt.fill" }
        return dayState == .futurePlanned ? "calendar" : "play.fill"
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

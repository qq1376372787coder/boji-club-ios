import SwiftUI
import UIKit
import AVFoundation
import CoreImage

/// 主界面。组件只用系统控件和系统玻璃，配色黑白灰。颜色只出现在悬浮器物上。
enum BojiStudioTab: Hashable {
    case home, training, records, me
}

enum StudioPush: Hashable {
    case clubAI(ClubAIAnchor)
    case daily(String)
    case weekly(String)
    /// BUILD182 #11：全部报告。
    case reports
}

/// 一次性的推栈请求；每次请求都是新的 id，便于重复触发同一个目标。
struct StudioPushRequest: Identifiable {
    let id = UUID()
    let route: StudioPush
}

/// 固定不收起底部 Tab 栏：四个页面始终保持完整 Tab 栏可见，切换更顺手。
private struct TabBarMinimize: ViewModifier {
    let tab: BojiStudioTab
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.tabBarMinimizeBehavior(.never)
        } else {
            content
        }
    }
}

struct BojiStudioRoot: View {
    @Binding var selectedDate: Date
    var calendarExpanded: Binding<Bool>
    var trainingScrollAnchor: Binding<String?>
    @Binding var recordsCategory: String
    @Binding var tab: BojiStudioTab
    var activeWorkout: ActiveWorkoutSnapshot?
    var onStartToday: () -> Void
    var onOpenWorkout: () -> Void
    var onResumeWorkout: () -> Void
    var onRecordMeal: (String, Date?) -> Void
    var onOpenBody: () -> Void
    var pendingPush: StudioPushRequest? = nil
    var workoutNamespace: Namespace.ID? = nil

    @EnvironmentObject private var store: AppStore
    @State private var homePath = NavigationPath()
    @State private var showAccount = false
    @State private var showSettings = false
    /// v18.4：记录页当前选中的日期，供「记录 → 饮食」（含 iOS 26 底部 Tab 附件位）记餐时自动带入。
    @State private var recordsDate = Date()

    var body: some View {
        Group {
            if #available(iOS 18.0, *) {
                modernTabs
            } else {
                legacyTabs
            }
        }
        .tint(BojiColor.inkPrimary)
        .bojiOnChange(of: tab) { _, _ in
            BojiHaptics.selection()
        }
        .onAppear {
            if UserDefaults.standard.bool(forKey: "boji.openTrainingOnce") {
                UserDefaults.standard.set(false, forKey: "boji.openTrainingOnce")
                tab = .training
            }
        }
        .bojiOnChange(of: pendingPush?.id) { _, _ in
            guard let request = pendingPush else { return }
            withAnimation(.snappy) { tab = .home }
            homePath.append(request.route)
        }
        .modifier(TabBarMinimize(tab: tab))
        .modifier(BojiTrainingCapsuleHost(
            active: activeWorkout,
            isTrainingPresented: store.trainingInterfacePresented,
            onOpen: {
                BojiHaptics.tick()
                onResumeWorkout()
            },
            namespace: workoutNamespace,
            showsMealBar: tab == .records && recordsCategory == "饮食" && BojiRedesign194.enabled,
            mealDate: recordsDate,
            onRecordMeal: { mode in onRecordMeal(mode, recordsDate) }
        ))
        .sheet(isPresented: $showAccount) { AccountSettings132() }
        .sheet(isPresented: $showSettings) {
            NavigationStack {
                BojiProfileAndGoalsView()
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { showSettings = false } } }
            }
        }
    }

    // MARK: - 四个 Tab 的内容（主页 / 训练 / 记录 / 我的）

    private var homeStack: some View {
        NavigationStack(path: $homePath) {
            BojiStudioHome(
                activeWorkout: activeWorkout,
                isHomeActive: tab == .home && homePath.isEmpty && !showAccount && !showSettings,
                onStart: {
                    if activeWorkout != nil { onResumeWorkout() }
                    else { onStartToday() }
                },
                onOpenRecords: { recordsCategory = "饮食"; tab = .records },
                onOpenBodyRecords: { recordsCategory = "身体"; tab = .records },
                onOpenTrainingRecords: { recordsCategory = "训练"; tab = .records },
                onOpenMe: { tab = .me },
                onDaily: { homePath.append(StudioPush.clubAI(.top)) },
                onOpenSense: { homePath.append(StudioPush.clubAI(.sense)) },
                onOpenTodayReport: { homePath.append(StudioPush.daily(ClubDates.key(Date()))) },
                onOpenLastWeekly: { homePath.append(StudioPush.weekly(ClubDates.key(WeeklyReportWindow.previous().end))) },
                onOpenReports: { homePath.append(StudioPush.reports) },
                onQuickMeal: { mode in onRecordMeal(mode, Date()) },
                onOpenBody: onOpenBody,
                onOpenTraining: {
                    selectedDate = Date()
                    trainingScrollAnchor.wrappedValue = nil
                    withAnimation(.snappy) { tab = .training }
                }
            )
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: StudioPush.self) { route in
                switch route {
                case .clubAI(let anchor): BojiObservationHubView(initialAnchor: anchor, initialDate: Date())
                case .daily(let key): DailyReportPage(dateKey: key)
                case .weekly(let key): WeeklyReportPage(weekEndingKey: key)
                case .reports: ReportLibraryView().clubPushDestination132()
                }
            }
        }
    }

    private var trainingStack: some View {
        NavigationStack {
            ClubPlanHub(
                selectedDate: $selectedDate,
                openWorkout: onOpenWorkout,
                overnightResume: activeWorkout.flatMap { $0.dateKey == ClubDates.key(Date()) ? nil : onResumeWorkout },
                embeddedInShell: true,
                scrollAnchor: trainingScrollAnchor,
                calendarExpanded: calendarExpanded
            )
        }
    }

    private var recordsStack: some View {
        NavigationStack {
            BojiStudioRecords(
                category: $recordsCategory,
                onRecordMeal: { mode in onRecordMeal(mode, recordsDate) },
                onOpenBody: onOpenBody,
                onStartTraining: { tab = .training },
                onSelectedDateChange: { recordsDate = $0 }
            )
        }
    }

    private var meTab: some View {
        BojiStudioMe(
            onMeals: { recordsCategory = "饮食"; tab = .records },
            onAccount: { showAccount = true },
            onSettings: { showSettings = true }
        )
    }

    @available(iOS 18.0, *)
    private var modernTabs: some View {
        TabView(selection: $tab) {
            Tab("主页", systemImage: "house", value: BojiStudioTab.home) { homeStack }
            Tab("训练", systemImage: "figure.strengthtraining.traditional", value: BojiStudioTab.training) { trainingStack }
            Tab("记录", systemImage: "list.bullet", value: BojiStudioTab.records) { recordsStack }
            Tab("我的", systemImage: "person", value: BojiStudioTab.me) { meTab }
        }
    }

    private var legacyTabs: some View {
        TabView(selection: $tab) {
            homeStack
                .tabItem { Label("主页", systemImage: "house") }
                .tag(BojiStudioTab.home)
            trainingStack
                .tabItem { Label("训练", systemImage: "figure.strengthtraining.traditional") }
                .tag(BojiStudioTab.training)
            recordsStack
                .tabItem { Label("记录", systemImage: "list.bullet") }
                .tag(BojiStudioTab.records)
            meTab
                .tabItem { Label("我的", systemImage: "person") }
                .tag(BojiStudioTab.me)
        }
    }
}

// MARK: - 训练中悬浮迷你胶囊导航条

private struct BojiTrainingCapsuleHost: ViewModifier {
    let active: ActiveWorkoutSnapshot?
    let isTrainingPresented: Bool
    let onOpen: () -> Void
    var namespace: Namespace.ID? = nil
    /// v18：饮食页的「按住说话记一餐」也放进这个附件位（优先级最低：训练 / 跑步 / 有氧胶囊在时让位给它们）。
    var showsMealBar: Bool = false
    var mealDate: Date = Date()
    var onRecordMeal: (String) -> Void = { _ in }
    @EnvironmentObject private var store: AppStore
    @AppStorage("training.capsule.hiddenSessionID") private var hiddenSessionID = ""
    /// #20：户外/室内跑步收起驾驶舱后，和力量训练一样在底部 Tab 栏上方显示胶囊，不再是顶部横幅。
    /// 只订阅 phase / cockpitMinimized 两个低频字段，避免每秒的跑步数据带着整个 Tab 重算。
    @State private var runCapsuleVisible = false
    @State private var cardioCapsuleVisible = false
    @State private var showAccessoryWaterSheet = false

    private func refreshRunCapsule() {
        // @Published 在 willSet 时发事件，放到下一轮读才是新值。
        DispatchQueue.main.async {
            let engine = BojiRunEngine.shared
            runCapsuleVisible = engine.cockpitMinimized && engine.isRunActive
        }
    }

    private func refreshCardioCapsule() {
        DispatchQueue.main.async {
            let engine = BojiCardioEngine.shared
            cardioCapsuleVisible = engine.cockpitMinimized && engine.isSessionActive
        }
    }

    private var showsRunCapsule: Bool { runCapsuleVisible && visibleSnapshot == nil && !isTrainingPresented }
    private var showsCardioCapsule: Bool { cardioCapsuleVisible && !showsRunCapsule && visibleSnapshot == nil && !isTrainingPresented }

    private var showsMealAccessory: Bool {
        showsMealBar && visibleSnapshot == nil && !showsRunCapsule && !showsCardioCapsule
    }

    private var mealAccessory: some View {
        BojiMealCapsule195(
            inAccessory: true,
            date: mealDate,
            onText: { onRecordMeal("文字") },
            onCamera: { onRecordMeal("照片") },
            onVoice: { text in onRecordMeal(text.isEmpty ? "语音" : "语音:" + text) },
            onOpenWater: { showAccessoryWaterSheet = true }
        )
        .environmentObject(store)
    }

    private var visibleSnapshot: ActiveWorkoutSnapshot? {
        guard !isTrainingPresented, let active, hiddenSessionID != active.sessionID.uuidString else { return nil }
        return active
    }

    private func hide(_ snapshot: ActiveWorkoutSnapshot) {
        hiddenSessionID = snapshot.sessionID.uuidString
    }

    func body(content: Content) -> some View {
        hosted(content)
            .onReceive(BojiRunEngine.shared.$phase) { _ in refreshRunCapsule() }
            .onReceive(BojiRunEngine.shared.$cockpitMinimized) { _ in refreshRunCapsule() }
            .onReceive(BojiCardioEngine.shared.$phase) { _ in refreshCardioCapsule() }
            .onReceive(BojiCardioEngine.shared.$cockpitMinimized) { _ in refreshCardioCapsule() }
            .sheet(isPresented: $showAccessoryWaterSheet) {
                if let owner = store.editingAccountID {
                    NavigationStack {
                        WaterDay218(owner: owner, date: mealDate)
                            .navigationBarTitleDisplayMode(.inline)
                            .toolbar {
                                ToolbarItem(placement: .cancellationAction) {
                                    Button("关闭") { showAccessoryWaterSheet = false }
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
    }

    @ViewBuilder
    private func hosted(_ content: Content) -> some View {
        // BUILD182 #5：原来是 if / else if / else 三个分支，三棵不同的视图树——训练页一收起、跑步胶囊一出现，
        // 整个 TabView 就被销毁重建：底部 Tab 栏消失一下再出来，首页的状态（底部面板、量好的布局）全部重置、上半屏弹一下。
        // iOS 26.1+ 用 isEnabled 控制显隐，宿主始终是同一棵树；26.0 没有这个重载，只能保留原写法。
        if #available(iOS 26.1, *) {
            content
                .environment(\.bojiMealBarInAccessory, showsMealAccessory)
                .tabViewBottomAccessory(isEnabled: visibleSnapshot != nil || showsRunCapsule || showsCardioCapsule || showsMealAccessory) {
                    if visibleSnapshot == nil && !showsRunCapsule && !showsCardioCapsule {
                        mealAccessory
                    } else {
                        BojiBottomAccessoryContent(training: visibleSnapshot, showsRun: showsRunCapsule, showsCardio: showsCardioCapsule, onOpen: onOpen, onHide: hide, namespace: namespace)
                    }
                }
        } else if #available(iOS 26.0, *) {
            if let snapshot = visibleSnapshot {
                content.tabViewBottomAccessory {
                    BojiFloatingTrainingCapsule(active: snapshot, onOpenTraining: onOpen, onHide: { hide(snapshot) })
                        .workoutZoomSource(namespace: namespace)
                }
            } else if showsRunCapsule {
                content.tabViewBottomAccessory { BojiRunFloatingCapsule() }
            } else if showsCardioCapsule {
                content.tabViewBottomAccessory { BojiCardioFloatingCapsule() }
            } else if showsMealAccessory {
                content
                    .environment(\.bojiMealBarInAccessory, true)
                    .tabViewBottomAccessory { mealAccessory }
            } else {
                content
            }
        } else {
            content.overlay(alignment: .bottom) {
                if let snapshot = visibleSnapshot {
                    BojiFloatingTrainingCapsule(active: snapshot, onOpenTraining: onOpen, onHide: { hide(snapshot) })
                        .background(.regularMaterial, in: Capsule())
                        .padding(.bottom, 58)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .workoutZoomSource(namespace: namespace)
                } else if showsRunCapsule {
                    BojiRunFloatingCapsule()
                        .background(.regularMaterial, in: Capsule())
                        .padding(.bottom, 58)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if showsCardioCapsule {
                    BojiCardioFloatingCapsule()
                        .background(.regularMaterial, in: Capsule())
                        .padding(.bottom, 58)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
    }
}

/// BUILD182 #5：底部胶囊的内容（训练 / 跑步 / 室内有氧三选一）。宿主始终挂着，只换里面的内容。
@available(iOS 26.0, *)
private struct BojiBottomAccessoryContent: View {
    let training: ActiveWorkoutSnapshot?
    let showsRun: Bool
    let showsCardio: Bool
    let onOpen: () -> Void
    let onHide: (ActiveWorkoutSnapshot) -> Void
    var namespace: Namespace.ID? = nil

    var body: some View {
        if let training {
            BojiFloatingTrainingCapsule(active: training, onOpenTraining: onOpen, onHide: { onHide(training) })
                .workoutZoomSource(namespace: namespace)
        } else if showsRun {
            BojiRunFloatingCapsule()
        } else if showsCardio {
            BojiCardioFloatingCapsule()
        }
    }
}

private extension View {
    @ViewBuilder func workoutZoomSource(namespace: Namespace.ID?) -> some View {
        if #available(iOS 18.0, *), let namespace {
            matchedTransitionSource(id: "workout", in: namespace)
        } else {
            self
        }
    }
}

struct BojiFloatingTrainingCapsule: View {
    let active: ActiveWorkoutSnapshot
    let onOpenTraining: () -> Void
    var onHide: (() -> Void)? = nil

    var body: some View {
        Group {
            if #available(iOS 26.0, *) {
                TrainingAccessoryCapsule(active: active, onOpenTraining: onOpenTraining)
            } else {
                expandedCapsule
            }
        }
        .padding(.horizontal, 16)
        .simultaneousGesture(
            DragGesture(minimumDistance: 24).onEnded { value in
                guard let onHide, value.translation.width < -60, abs(value.translation.height) < 40 else { return }
                BojiHaptics.tick()
                withAnimation(.easeInOut(duration: 0.25)) { onHide() }
            }
        )
    }

    private var expandedCapsule: some View {
        HStack(spacing: 10) {
            Button(action: onOpenTraining) {
                HStack(spacing: 10) {
                    Image(systemName: active.restEndsAt != nil && active.restEndsAt! > Date() ? "timer" : "figure.strengthtraining.traditional")
                        .font(.subheadline.weight(.semibold))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(active.currentExerciseName ?? active.workoutName)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        if active.totalSets > 0 {
                            let setInfo = "第 \(active.currentSetNumber ?? (active.completedSets + 1))/\(active.totalSets) 组"
                            let targetInfo = active.currentTargetText.map { "  \($0)" } ?? ""
                            Text(setInfo + targetInfo)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 8)
                    restOrElapsed
                }
            }
            .buttonStyle(.bojiTap)
            completeButton
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private var restOrElapsed: some View {
        Group {
            if let restEnd = active.restEndsAt, restEnd > Date() {
                Text(timerInterval: Date()...restEnd, countsDown: true)
                    .font(.caption.monospacedDigit())
            }
        }
    }

    private var completeButton: some View {
        Button {
            guard let key = active.currentSetKey, !key.isEmpty else {
                onOpenTraining()
                return
            }
            BojiHaptics.success()
            NotificationCenter.default.post(name: .bojiCompleteCurrentSet, object: nil, userInfo: ["setKey": key])
        } label: {
            Label("完成本组", systemImage: "checkmark")
                .font(.caption.weight(.semibold))
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
        .bojiFeedback(.success, trigger: active.completedSets)
    }
}

/// #20：跑步收起后的底部胶囊，样式与力量训练胶囊一致：左侧图标 + 名称/实时数据，右侧主按钮。
/// 自己订阅跑步引擎，每秒刷新只影响这一小块。
struct BojiRunFloatingCapsule: View {
    @ObservedObject private var engine = BojiRunEngine.shared

    var body: some View {
        HStack(spacing: 10) {
            Button { restore() } label: {
                HStack(spacing: 10) {
                    Image(systemName: "figure.run")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(BojiColor.emerald)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(engine.phase.isPausedPhase ? "跑步已暂停" : "跑步进行中")
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text("\(BojiRunMath.clockLabel(seconds: engine.elapsedSeconds))  \(engine.distanceKM.formatted(.number.precision(.fractionLength(2)))) km")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                }
            }
            .buttonStyle(.bojiTap)
            Button { restore() } label: {
                Text("回到跑步").font(.caption.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .contentShape(Rectangle())
    }

    private func restore() {
        BojiHaptics.tick()
        engine.restoreCockpit()
    }
}

private extension BojiRunEngine.RunPhase {
    var isPausedPhase: Bool { if case .paused = self { return true }; return false }
}

/// 室内有氧收起后的底部悬浮胶囊，点击即可一键回到仪表盘。
struct BojiCardioFloatingCapsule: View {
    @ObservedObject private var engine = BojiCardioEngine.shared

    var body: some View {
        HStack(spacing: 10) {
            Button { restore() } label: {
                HStack(spacing: 10) {
                    Image(systemName: engine.machine.symbol)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.orange)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(engine.isPaused ? "\(engine.displayTitle)已暂停" : "\(engine.displayTitle)进行中")
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text("\(BojiCardioMath.clockLabel(seconds: engine.elapsedSeconds))  \(Int(engine.displayCalories.rounded())) 千卡")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                }
            }
            .buttonStyle(.bojiTap)
            Button { restore() } label: {
                Text("回到有氧").font(.caption.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .contentShape(Rectangle())
    }

    private func restore() {
        BojiHaptics.tick()
        engine.restoreCockpit()
    }
}

@available(iOS 26.0, *)
private struct TrainingAccessoryCapsule: View {
    let active: ActiveWorkoutSnapshot
    let onOpenTraining: () -> Void
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement

    var body: some View {
        if placement == .inline {
            HStack(spacing: 8) {
                Image(systemName: "timer").font(.caption.weight(.semibold))
                if let restEnd = active.restEndsAt, restEnd > Date() {
                    Text(timerInterval: Date()...restEnd, countsDown: true).font(.caption.monospacedDigit())
                }
                Button {
                    guard let key = active.currentSetKey, !key.isEmpty else {
                        onOpenTraining()
                        return
                    }
                    BojiHaptics.success()
                    NotificationCenter.default.post(name: .bojiCompleteCurrentSet, object: nil, userInfo: ["setKey": key])
                } label: {
                    Image(systemName: "checkmark")
                }
                .bojiFeedback(.success, trigger: active.completedSets)
            }
            .contentShape(Rectangle())
            .onTapGesture { onOpenTraining() }
        } else {
            HStack(spacing: 10) {
                Button(action: onOpenTraining) {
                    HStack(spacing: 10) {
                        Image(systemName: "figure.strengthtraining.traditional")
                        VStack(alignment: .leading, spacing: 1) {
                            Text(active.currentExerciseName ?? active.workoutName).lineLimit(1).font(.subheadline.weight(.semibold))
                            if active.totalSets > 0 {
                                let setInfo = "第 \(active.currentSetNumber ?? (active.completedSets + 1))/\(active.totalSets) 组"
                                let targetInfo = active.currentTargetText.map { "  \($0)" } ?? ""
                                Text(setInfo + targetInfo)
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 8)
                        if let restEnd = active.restEndsAt, restEnd > Date() {
                            Text(timerInterval: Date()...restEnd, countsDown: true).font(.caption.monospacedDigit())
                        }
                    }
                }
                .buttonStyle(.bojiTap)
                Button {
                    guard let key = active.currentSetKey, !key.isEmpty else {
                        onOpenTraining()
                        return
                    }
                    BojiHaptics.success()
                    NotificationCenter.default.post(name: .bojiCompleteCurrentSet, object: nil, userInfo: ["setKey": key])
                } label: {
                    Text("完成本组").font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .bojiFeedback(.success, trigger: active.completedSets)
            }
        }
    }
}

struct BojiStudioHome: View {
    var activeWorkout: ActiveWorkoutSnapshot?
    /// 修复问题 16：仅当用户位于主页 Tab 且未推入二级页时驱动 30fps 视频渲染，切换至训练/记录/我的 Tab 时自动休眠，彻底释放主线程帧率
    var isHomeActive: Bool = true
    var onStart: () -> Void
    var onOpenRecords: () -> Void
    var onOpenBodyRecords: () -> Void = {}
    /// v18.11：纪录柜的奖牌 → 记录页「训练」。
    var onOpenTrainingRecords: () -> Void = {}
    var onOpenMe: () -> Void
    var onDaily: () -> Void
    var onOpenSense: () -> Void = {}
    var onOpenTodayReport: () -> Void = {}
    var onOpenLastWeekly: () -> Void = {}
    /// BUILD182 #11：快捷卡片「全部报告」。
    var onOpenReports: () -> Void = {}
    var onQuickMeal: (String) -> Void = { _ in }
    var onOpenBody: () -> Void = {}
    var onOpenTraining: () -> Void = {}

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var ai: AIService
    @EnvironmentObject private var health: HealthDataService
    @EnvironmentObject private var automation: ClubAutomationService
    @EnvironmentObject private var themeManager: BojiThemeManager
    @EnvironmentObject private var account: AccountService
    // 手表 / 耳机只在 `HomeDeviceStatusDots` 这一小块里订阅：
    // 耳机收帧时会以 25–50Hz 发布，首页整体跟着重算会把所有页面的滚动一起拖慢。
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.bojiTheme) private var theme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var showPlanPacks = false
    @State private var homePrepPack: ManualPlanTemplate? = nil
    @State private var showCardioChoices = false
    @State private var showRunLaunch = false
    @State private var showCompanion = false
    @ObservedObject private var homeTiles = BojiHomeTilesStore.shared
    @State private var showHomeTilesEditor = false
    @State private var showHealthAccessGuide = false
    /// BUILD181 #1：首页舞台（上半屏放什么）和主题（配色 / 吉祥物）分开存。
    @AppStorage(BojiStageStorage.key) private var stageRaw = ""
    /// v18.3：常驻舞台（左右滑的那几页）与智能切换。
    @AppStorage(BojiStagePins.key) private var stagePinsRaw = ""
    @AppStorage(BojiStagePins.smartKey) private var stageSmart = false
    @State private var showStageGallery = false
    @State private var showStageName = false
    @State private var stageNameTask: Task<Void, Never>?

    private var rawDayLog: DayLog { store.log(for: Date()) }
    private var trainingLog: DayLog { rawDayLog.trainingLog }
    private var log: DayLog { rawDayLog }
    private var profile: MemberProfile { store.state.profile }
    private var todayHealth: HealthDay? { health.summary(for: Date()) ?? log.health }
    private var nutritionTarget: NutritionTarget {
        store.reportNutritionTarget(on: Date()) ?? NutritionTarget.estimate(profile)
    }

    private var greetingName: String {
        let name = profile.nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty || name == "薄肌新成员" { return "薄肌成员" }
        return name
    }

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        let hello: String
        switch hour {
        case 5..<11: hello = "早上好"
        case 11..<14: hello = "中午好"
        case 14..<18: hello = "下午好"
        default: hello = "晚上好"
        }
        return "\(hello)，\(greetingName)"
    }

    private var dateLine: String {
        let weekday = ClubDates.calendar.component(.weekday, from: Date())
        let names = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        return "\(ClubDates.label(Date())) \(names[max(0, min(6, weekday - 1))])"
    }

    /// #10 ②：首页小胶囊按优先级只显示一条：
    /// 今日简报已写好（第一份会特别说明）→ 上周复盘已就绪（周一到周三，没看过）→ 发现期提示今晚几点写 / 去开启。
    // BUILD182 #11：首页面板左上角的日报提示胶囊（homeReportChip）已删除，改成 Club AI 胶囊右上角的角标（B180ClubAIStatus）。

    private var homeTrainingSegments: (done: Int, total: Int) {
        let p = trainingLog.bojiStrengthSetProgress
        let cardio = trainingLog.exercises.filter(\.isCardioExercise)
        let cardioDone = cardio.filter { $0.sets.contains(where: \.validCompletion) }.count
        return (p.done + cardioDone, p.total + cardio.count)
    }

    private var homeTrainingValue: String {
        let p = trainingLog.bojiStrengthSetProgress
        if p.total > 0 { return "\(p.done)/\(p.total)" }
        let seg = homeTrainingSegments
        return seg.total > 0 ? "\(seg.done)/\(seg.total)" : "—"
    }

    private var homeTrainingUnit: String {
        if trainingLog.bojiStrengthSetProgress.total > 0 { return "组" }
        return homeTrainingSegments.total > 0 ? "段" : ""
    }

    private var isTodayPlannedRestDay: Bool {
        guard trainingLog.exercises.isEmpty else { return false }
        let todayKey = ClubDates.key(Date())
        guard let cycle = rawDayLog.planCycle, cycle.dates.contains(todayKey) else { return false }
        return !cycle.plannedDates.contains(todayKey)
    }

    private var homeTrainingCaption: String {
        let cardio = trainingLog.exercises.filter(\.isCardioExercise)
        if trainingLog.exercises.isEmpty {
            return isTodayPlannedRestDay ? "今天休息" : "待安排"
        }
        if !cardio.isEmpty, trainingLog.bojiStrengthSetProgress.total > 0 {
            return "有氧 \(cardio.filter { $0.sets.contains(where: \.validCompletion) }.count)/\(cardio.count)"
        }
        let seg = homeTrainingSegments
        if seg.done >= seg.total { return "已完成" }
        if activeWorkout != nil || seg.done > 0 {
            if let nextName = trainingLog.exercises.first(where: { $0.sets.contains(where: { !$0.validCompletion }) })?.displayName,
               !nextName.isEmpty {
                return nextName
            }
        }
        return "\(trainingLog.exercises.count) 个动作"
    }

    /// 全站统一当日热量账本（与饮食页主卡、热量详情页 100% 同源，彻底消灭数据打架）。
    private var todayEnergyLedger: BojiEnergyLedger {
        BojiEnergyLedgerEngine.ledger(store: store, health: health, target: nutritionTarget, date: Date())
    }

    /// 饮食一句话：严格读取动态热量账本，与饮食页主卡、热量详情页完全一致。
    private var homeDietCaption: String {
        todayEnergyLedger.shortHomeCaption
    }

    private var homeWeightCaption: String {
        guard let now = weightKilograms else { return "待记录" }
        let calendar = ClubDates.calendar
        let today = calendar.startOfDay(for: Date())
        for back in 6...13 {
            guard let day = calendar.date(byAdding: .day, value: -back, to: today),
                  let kg = store.log(for: day).weighIn?.measuredKilograms, kg > 0 else { continue }
            let delta = now - kg
            if abs(delta) < 0.05 { return "持平" }
            return (delta > 0 ? "+" : "−") + String(format: "%.1f kg", abs(delta))
        }
        return "今天"
    }

    private func homeColumn<Visual: View>(label: String, value: String, unit: String, caption: String, action: @escaping () -> Void, @ViewBuilder visual: () -> Visual) -> some View {
        Button {
            BojiHaptics.tick()
            action()
        } label: {
            VStack(alignment: .center, spacing: 5) {
                Text(label)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(value)
                        .font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(value == "—" ? BojiColor.textTertiary : BojiColor.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    if !unit.isEmpty {
                        Text(unit)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(BojiColor.textTertiary)
                    }
                }
                visual()
                    .frame(height: 9)
                Text(caption)
                    .font(.system(size: 12))
                    .foregroundStyle(BojiColor.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.horizontal, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.bojiTap)
        .accessibilityElement(children: .combine)
    }

    private var homeColumnDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.10))
            .frame(width: 0.5, height: 58)
            .padding(.top, 4)
    }

    private var homeTrainingProgress: Double {
        let p = trainingLog.bojiStrengthSetProgress
        if p.total > 0 { return Double(p.done) / Double(p.total) }
        let cardio = trainingLog.exercises.filter(\.isCardioExercise)
        guard !cardio.isEmpty else { return 0 }
        return Double(cardio.filter { $0.sets.contains(where: \.validCompletion) }.count) / Double(cardio.count)
    }

    private var homeTrainingDetail: String {
        let p = trainingLog.bojiStrengthSetProgress
        let cardio = trainingLog.exercises.filter(\.isCardioExercise)
        let cardioDone = cardio.filter { $0.sets.contains(where: \.validCompletion) }.count
        var parts: [String] = []
        if p.total > 0 { parts.append("\(p.done) / \(p.total) 组") }
        if !cardio.isEmpty { parts.append("有氧 \(cardioDone)/\(cardio.count)") }
        return parts.isEmpty ? "还没安排训练" : parts.joined(separator: "  ")
    }

    private func homeProgressRow(label: String, detail: String, progress: Double, tint: Color, action: @escaping () -> Void) -> some View {
        Button {
            BojiHaptics.tick()
            action()
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    Text(label)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                    Spacer(minLength: 8)
                    Text(detail)
                        .font(.system(size: 13, weight: .medium).monospacedDigit())
                        .foregroundStyle(BojiColor.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.08))
                        Capsule().fill(tint).frame(width: max(progress > 0 ? 6 : 0, geo.size.width * min(1, max(0, progress))))
                    }
                }
                .frame(height: 6)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.bojiTap)
        .accessibilityLabel("\(label)：\(detail)")
    }

    private var sceneCopy: BojiHomeSceneCopy {
        let ledger = todayEnergyLedger
        return BojiHomeSceneCopy.make(
            exercises: trainingLog.exercises,
            activeWorkout: activeWorkout != nil,
            confirmed: rawDayLog.isTrainingConfirmed,
            calories: ledger.intake,
            protein: rawDayLog.protein,
            calorieTarget: ledger.budget,
            proteinTarget: nutritionTarget.targetProteinGrams,
            sessionMinutes: profile.sessionMinutes ?? max(25, trainingLog.exercises.count * 12),
            target: nutritionTarget,
            ledger: ledger
        )
    }

    private var companionDays: Int {
        // BUILD178g：最早日期取自记录库的缓存，不再每次复制全部日期键。
        let start = BojiCompanionMilestone.startDate(dayKeys: store.derived.earliestDayKey.map { [$0] } ?? [], accountCreated: account.user?.createdAt) ?? Date()
        return max(1, BojiCompanionMilestone.inclusiveDays(from: start, to: Date()))
    }

    private var companionWorkouts: Int { store.derived.trainedDayKeys.count }

    private var weightKilograms: Double? {
        store.effectiveWeightKilograms(for: Date())
    }

    /// BUILD219 方案 A：Club AI 实验室只讲 AI 专属报告/复盘状态，不再复读上方已显示的训练次数和体重。
    private var homeAIDynamicStatus: String {
        let deleted = Set(store.state.deletedAIJobIDs ?? [])
        let todayKey = ClubDates.key(Date())
        let hasTodayReport = ai.jobs.contains {
            $0.request.kind == "report" && $0.request.date == todayKey && $0.status == "succeeded" && !deleted.contains($0.id)
        }
        if hasTodayReport {
            return "今日日报已生成，轻点查看"
        }
        let now = Date()
        let hasRecentWeekly = ai.jobs.contains {
            $0.request.kind == "weekly"
                && $0.status == "succeeded"
                && !deleted.contains($0.id)
                && now.timeIntervalSince($0.created) < 7 * 86400
        }
        let hasTodayActivity = rawDayLog.isTrainingConfirmed || rawDayLog.trainingLog.completedSets > 0 || !rawDayLog.meals.isEmpty
        if hasTodayActivity && automation.settings.dailyEnabled && ai.routingConsentGranted && ai.memberAIAllowed {
            return "今晚 \(automation.settings.timeText215) 自动为你复盘"
        }
        if hasRecentWeekly {
            return "本周周报已就绪，轻点查看复盘"
        }
        return "日报、周报与智能恢复洞察"
    }

    private var currentWeekWorkoutCount: Int {
        let calendar = ClubDates.calendar
        guard let weekInterval = calendar.dateInterval(of: .weekOfYear, for: Date()) else { return 0 }
        // BUILD178g：只查本周 7 天的日期键，不再解析并遍历全部历史。
        let trained = store.derived.trainedDayKeys
        var count = 0
        for offset in 0..<7 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: weekInterval.start), day <= weekInterval.end else { continue }
            if trained.contains(ClubDates.key(day)) { count += 1 }
        }
        return count
    }

    private var stageMode: BojiStageMode {
        let mode = BojiStageStorage.resolve(stageRaw, theme: theme.kind)
        let pins = BojiStagePins.decode(stagePinsRaw)
        return pins.contains(mode) ? mode : (pins.first ?? .vinyl)
    }

    /// 舞台需要的今天数据。舞台自己不订阅 store，首页算好传进去。
    private var stageSnapshot: BojiHomeStageSnapshot {
        var snap = BojiHomeStageSnapshot()
        let seg = homeTrainingSegments
        snap.setsDone = seg.done
        snap.setsTotal = seg.total
        snap.exerciseCount = trainingLog.exercises.count
        var focus: [String] = []
        for exercise in trainingLog.exercises where !exercise.isCardioExercise {
            let muscle = exercise.muscle.trimmingCharacters(in: .whitespacesAndNewlines)
            if !muscle.isEmpty, !focus.contains(muscle) { focus.append(muscle) }
        }
        snap.focus = focus.prefix(2).joined(separator: " / ")
        snap.inWorkout = activeWorkout != nil
        snap.finished = isTodayCompleted
        snap.meals = rawDayLog.meals.map {
            BojiStageMeal(id: $0.id, category: $0.category, calories: $0.calories, photo: store.photoFile(for: $0))
        }
        snap.calories = rawDayLog.calories
        snap.calorieTarget = todayEnergyLedger.budget
        snap.protein = rawDayLog.protein
        snap.proteinTarget = nutritionTarget.targetProteinGrams
        snap.weightKG = weightKilograms
        snap.weightDeltaLabel = homeWeightCaption
        let rec = muscleRecoveryProfile
        snap.recoveryHours = rec.hours
        snap.muscleRecoveryPercent = rec.percents
        let insights = B180BodyInsightsStore.shared.insights(for: Date())
        if let insights {
            snap.bodyRecoveryScore = B180Recovery.compute(insights).score
            snap.hrvMS = insights.lastNightHRV ?? insights.hrvDaily.last?.value
        }
        snap.sleepHours = insights?.lastNight?.asleepHours
            ?? todayHealth?.nightSleep?.value
            ?? todayHealth?.sleep?.value
        snap.restingHR = (insights?.rhrDaily.last?.value ?? todayHealth?.restingHeartRate?.value)
            .map { Int($0.rounded()) }
        snap.steps = todayHealth?.steps.map { Int($0.value.rounded()) }

        // 近 14 天体重趋势点
        let calendar = ClubDates.calendar
        let today = calendar.startOfDay(for: Date())
        var weights: [Double] = []
        for back in stride(from: 13, through: 0, by: -1) {
            guard let d = calendar.date(byAdding: .day, value: -back, to: today) else { continue }
            if let kg = store.log(for: d).weighIn?.measuredKilograms, kg > 0 {
                weights.append(kg)
            }
        }
        if weights.isEmpty, let w = weightKilograms { weights = [w] }
        snap.recentWeights = weights

        // 本周周一到周日出勤与训练容量
        let weekdayIdx = (calendar.component(.weekday, from: Date()) + 5) % 7
        snap.todayWeekdayIndex = weekdayIdx
        let monday = calendar.date(byAdding: .day, value: -weekdayIdx, to: today) ?? today
        var flags: [Bool] = []
        var weekVol = 0.0
        for offset in 0..<7 {
            guard let d = calendar.date(byAdding: .day, value: offset, to: monday) else {
                flags.append(false)
                continue
            }
            let dLog = store.log(for: d)
            let trained = dLog.hasConfirmedTraining || dLog.trainingLog.completedSets > 0
            flags.append(trained)
            let confirmedVol = dLog.confirmedTraining.volume
            weekVol += confirmedVol > 0 ? confirmedVol : dLog.volume
        }
        snap.weekFlags = flags
        snap.weekTrainedDays = flags.filter { $0 }.count
        snap.weekTargetDays = max(1, profile.daysPerWeek)
        snap.weekVolumeKG = weekVol
        // v18.11 纪录柜：按记录版本缓存，记录没变就直接取。
        snap.lockers = BojiLockerRecords.cached(store: store)

        // Club AI 最新日报与电台播报稿
        let latestReport = ai.jobs
            .filter { $0.request.kind == "report" && $0.status == "succeeded" && !(store.state.deletedAIJobIDs ?? []).contains($0.id) }
            .max { $0.request.date == $1.request.date ? $0.created < $1.created : $0.request.date < $1.request.date }
        let briefHeadline = latestReport?.result?.summary ?? BojiReportBriefStore.load()?.headline ?? ""
        snap.aiHeadline = briefHeadline.trimmingCharacters(in: .whitespacesAndNewlines)
        snap.aiSummary = "\(sceneCopy.headline)。\(sceneCopy.subline)"
        var scriptParts: [String] = ["欢迎收听薄肌身体电台。"]
        if let score = snap.bodyRecoveryScore {
            scriptParts.append("今天身体恢复评分 \(score) 分。")
        } else if let sleep = snap.sleepHours {
            scriptParts.append("昨晚睡眠 \(String(format: "%.1f", sleep)) 小时。")
        }
        if snap.setsTotal > 0 {
            scriptParts.append(snap.finished ? "今天训练已完成 \(snap.setsDone) 组。" : "今天计划 \(snap.focus.isEmpty ? "训练" : snap.focus)，目前完成 \(snap.setsDone) 组，共 \(snap.setsTotal) 组。")
        } else {
            scriptParts.append("今天没有训练安排，本周已完成 \(snap.weekTrainedDays) 次训练。")
        }
        let remainKcal = Int((snap.calorieTarget - snap.calories).rounded())
        if remainKcal >= 0 {
            scriptParts.append("热量还有约 \(remainKcal) 千卡余量，蛋白已摄入 \(Int(snap.protein.rounded())) 克。")
        } else {
            scriptParts.append("今天热量超出预算 \(abs(remainKcal)) 千卡。")
        }
        if !snap.aiHeadline.isEmpty {
            scriptParts.append(snap.aiHeadline)
        }
        snap.aiBroadcastScript = scriptParts.joined(separator: " ")
        return snap
    }

    /// 最近 7 天每块肌肉的真实恢复度：结合力量有效组数、协同肌群 35% 负荷、有氧/跑步下肢疲劳以及时间衰减。
    private var muscleRecoveryProfile: (hours: [B180HeatMuscle: Double], percents: [B180HeatMuscle: Double]) {
        let calendar = ClubDates.calendar
        let now = Date()
        let today = calendar.startOfDay(for: now)
        var hoursMap: [B180HeatMuscle: Double] = [:]
        var residualFatigue: [B180HeatMuscle: Double] = [:]

        let bigMuscles: Set<B180HeatMuscle> = [.thighs, .glutes, .back, .chest]
        let synergists: [B180HeatMuscle: [B180HeatMuscle]] = [
            .chest: [.shoulders, .arms],
            .back: [.arms],
            .thighs: [.glutes, .core],
            .glutes: [.thighs]
        ]

        for back in 0...6 {
            guard let day = calendar.date(byAdding: .day, value: -back, to: today) else { continue }
            let log = store.log(for: day)
            let at = log.workoutEndedAt ?? log.workoutSavedAt ?? (back == 0 ? now : (calendar.date(byAdding: .hour, value: 19, to: day) ?? day))
            let elapsedHours = max(0.0, now.timeIntervalSince(at) / 3600.0)

            // 1. 力量训练有效组数（含协同肌群 35% 负荷）
            let strengthWorked = B180HeatMuscle.normalize(B180MuscleHeatMap.sets(from: log.exercises))
            var dayLoad: [B180HeatMuscle: Double] = [:]
            for (muscle, sets) in strengthWorked where sets > 0 {
                dayLoad[muscle, default: 0] += Double(sets)
                for syn in synergists[muscle] ?? [] {
                    dayLoad[syn, default: 0] += Double(sets) * 0.35
                }
            }

            // 2. 有氧 / 跑步下肢疲劳折算（满 15 分钟或距离 >= 2km 或爬升 >= 60m）
            let cardioSets = log.exercises.filter(\.isCardioExercise).flatMap(\.sets).filter(\.validCompletion)
            let cardioMinutes = Double(cardioSets.compactMap(\.durationSeconds).reduce(0, +)) / 60.0
            let cardioDist = cardioSets.compactMap(\.distanceKM).reduce(0, +)
            let cardioElev = cardioSets.compactMap(\.elevationGainMeters).reduce(0, +)
            if cardioMinutes >= 15 || cardioDist >= 2.0 || cardioElev >= 60 {
                let legEffort = min(8.0, max(2.0, cardioMinutes / 8.0 + cardioElev / 120.0))
                dayLoad[.thighs, default: 0] += legEffort * 0.85
                dayLoad[.calves, default: 0] += legEffort * 0.75
                dayLoad[.glutes, default: 0] += legEffort * 0.55
            }

            guard !dayLoad.isEmpty else { continue }
            for (muscle, loadSets) in dayLoad {
                if hoursMap[muscle] == nil {
                    hoursMap[muscle] = elapsedHours
                }
                let isBig = bigMuscles.contains(muscle)
                let neededHours = isBig
                    ? min(72.0, 36.0 + loadSets * 3.0)
                    : min(48.0, 22.0 + loadSets * 2.4)
                let remaining = max(0.0, 1.0 - elapsedHours / max(12.0, neededHours))
                // 多天累积疲劳上限 1.0
                residualFatigue[muscle] = min(1.0, (residualFatigue[muscle] ?? 0.0) + remaining)
            }
        }

        var percents: [B180HeatMuscle: Double] = [:]
        for muscle in hoursMap.keys {
            let fatigue = residualFatigue[muscle] ?? 0.0
            percents[muscle] = max(0.0, min(1.0, 1.0 - fatigue))
        }
        return (hoursMap, percents)
    }

    /// BUILD185 #7：回到首页 / 面板收起后，把期间量到的新位置用上。
    /// BUILD191 #11：不再带动画，也不再用「pending 里存的那个值」——那常常是面板收回途中的过渡值。
    /// 统一交给 scheduleHeroGeometrySettle：等位置静止后用最后一次量到的值。
    private func applyPendingHeroGeometry() {
        guard pendingHeaderBottom != nil || titleProbe.latestDockTop != nil else { return }
        scheduleHeroGeometrySettle()
    }

    /// BUILD191 #11 + v27：舞台几何只在「静止且面板收起」时更新一次，拖动及回弹期间零重算。
    private func scheduleHeroGeometrySettle() {
        heroTitleDebounce?.cancel()
        heroTitleDebounce = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, isHomeActive, !dockExpanded, titleProbe.dragBaseHeight == nil, dockSpring.value < 1 else { return }
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                if let header = pendingHeaderBottom { heroHeaderBottom = header }
                if let latestDock = titleProbe.latestDockTop, abs(latestDock - dockTop) > 1 {
                    dockTop = latestDock
                    BojiHomeGeometryCache.store(.dockTop, latestDock)
                }
            }
            pendingHeaderBottom = nil
        }
    }

    /// 点页码点换舞台：滚到那一页（翻页完成后的事交给 onChange(visibleStage)）。
    private func selectStage(_ mode: BojiStageMode) {
        guard mode != (visibleStage ?? stageMode) else { return }
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.42)) { stageSlot = .real(mode) }
    }

    // MARK: BUILD184 #1：循环滑动

    /// BUILD188 #9：首页舞台「对齐后再出现」。
    /// 原因：分页第一次布局时偏移是 0，也就是停在最左边的替身页（主题舞台′），进度读成「主题舞台」，
    /// 铺满全屏的主题舞台背景画在正中、黑胶氛围光被挪开一屏；随后分页才滚回黑胶 → 黑胶卡叠在主题舞台背景上，
    /// 分页里的缩放 / 横移和背景层又按两套来源各算各的 → 唱片和唱机错位。
    /// 现在：没对齐之前不采信分页上报的位置和进度，强制停在保存的那一页，对齐后整个舞台（含背景层）一起淡入。
    private func armStagePager() {
        guard !stagePagerReady else { return }
        stageArmTask?.cancel()
        stageArmTask = Task { @MainActor in
            for attempt in 0..<3 {
                // 等分页完成第一次布局，再把它摆到保存的舞台。
                try? await Task.sleep(for: .milliseconds(attempt == 0 ? 60 : 80))
                guard !Task.isCancelled else { return }
                let mode = visibleStage ?? stageMode
                var plain = Transaction(); plain.disablesAnimations = true
                withTransaction(plain) {
                    visibleStage = mode
                    stageSlot = .real(mode)
                }
                stageProgress.value = mode.pageIndex
            }
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { stagePagerReady = true }
        }
    }

    /// 分页位置变了：真页 → 同步 `visibleStage`（翻页完成的事交给 onChange(visibleStage)）；替身页 → 等停稳再跳。
    private func stageSlotChanged(_ slot: BojiLoopSlot<BojiStageMode>?) {
        guard let slot else { return }
        // BUILD188 #9：还没对齐时分页上报的位置（多半是偏移 0 的前替身页）一律不采信，拉回保存的那一页。
        guard stagePagerReady else {
            let mode = visibleStage ?? stageMode
            if slot != .real(mode) {
                var plain = Transaction(); plain.disablesAnimations = true
                withTransaction(plain) { stageSlot = .real(mode) }
            }
            return
        }
        if slot.isGhost {
            scheduleStageLoopSettle()
        } else if visibleStage != slot.page {
            visibleStage = slot.page
        }
    }

    private func scheduleStageLoopSettle() {
        if #available(iOS 18.0, *) {
            // 拖动 / 减速中不跳，等 onScrollPhaseChange 报 idle。
            if stageScrollIdle { settleStageLoop() }
        } else {
            // iOS 17 没有滚动阶段：scrollPosition 变到替身页后稍等，确认还停在替身页再跳。
            stageLoopTask?.cancel()
            stageLoopTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(380))
                guard !Task.isCancelled else { return }
                settleStageLoop()
            }
        }
    }

    /// 停稳在替身页：不带动画地瞬间跳到真正那一页（画面完全一样，用户察觉不到）。
    private func settleStageLoop() {
        guard let slot = stageSlot, slot.isGhost else { return }
        var plain = Transaction(); plain.disablesAnimations = true
        withTransaction(plain) { stageSlot = slot.resolved }
    }

    /// 分页停在新的一页：保存选择、震一下、短暂显示舞台名。
    private func stagePageSettled(_ mode: BojiStageMode) {
        if #unavailable(iOS 18.0) {
            // BUILD184 #1：走环形最近的那一边（跨过首尾时不倒着扫过中间几页）。
            let target = BojiLoopPaging.nearestProgress(to: mode.pageIndex, from: stageProgress.value, count: BojiStageMode.loopCount)
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) { stageProgress.value = target }
        }
        guard mode != stageMode else { return }
        BojiHaptics.selection()
        stageRaw = mode.rawValue
        completeCoach(.stage)
        stageNameTask?.cancel()
        withAnimation(.snappy(duration: 0.22)) { showStageName = true }
        stageNameTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.4))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.3)) { showStageName = false }
        }
    }

    // MARK: BUILD182 #2：新手手势指引

    /// 轻点任意位置：这次先收起（不算完成，下次进首页还会再提示一次）。
    private func dismissCoach() {
        guard coachStep != nil else { return }
        withAnimation(.easeOut(duration: 0.25)) { coachStep = nil }
    }

    private func completeCoach(_ step: BojiCoachStep) {
        let owner = store.editingAccountID
        guard !BojiCoachRules.done(step, owner: owner) else { return }
        BojiCoachRules.complete(step, owner: owner)
        if coachStep == step { withAnimation(.easeOut(duration: 0.25)) { coachStep = nil } }
    }

    /// 第一次进首页：依次提示「左右滑换舞台」「上滑看全部数据」。等短片、弹层都收起来再出现；
    /// 用户真的做了这个手势就立刻消失；6 秒没操作就淡出，下次进首页最多再提示 1 次。
    @MainActor
    private func runCoachIfNeeded() async {
        let owner = store.editingAccountID
        guard owner != nil, isHomeActive, !UIAccessibility.isVoiceOverRunning else { return }
        let pending = [BojiCoachStep.stage, .dock].filter { !BojiCoachRules.done($0, owner: owner) }
        guard !pending.isEmpty, BojiCoachRules.sessions(owner: owner) < 2 else { return }
        try? await Task.sleep(for: .milliseconds(1200))
        // 新手短片、首页弹出的 sheet 还在时先等着（最多等 90 秒）。
        var waited = 0
        while !BojiCoachRules.nothingPresented || !isHomeActive {
            guard !Task.isCancelled, waited < 450 else { return }
            try? await Task.sleep(for: .milliseconds(200))
            waited += 1
        }
        guard !Task.isCancelled else { return }
        BojiCoachRules.noteSession(owner: owner)
        for step in pending where !BojiCoachRules.done(step, owner: owner) {
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.3)) { coachStep = step }
            try? await Task.sleep(for: .milliseconds(500))
            nudge(step)
            var elapsed = 0
            while coachStep == step, elapsed < 30 {
                try? await Task.sleep(for: .milliseconds(200))
                if Task.isCancelled { coachStep = nil; return }
                elapsed += 1
            }
            if coachStep == step { withAnimation(.easeOut(duration: 0.35)) { coachStep = nil } }
            try? await Task.sleep(for: .milliseconds(450))
        }
        if BojiCoachRules.sessions(owner: owner) >= 2 {
            // 两次都没理会：之后不再打扰。
            BojiCoachRules.complete(.stage, owner: owner)
            BojiCoachRules.complete(.dock, owner: owner)
        }
    }

    /// 让用户看到「这里是可以拖的」：舞台往左探一下再弹回，底部面板往上抬一下再落回。
    @MainActor
    private func nudge(_ step: BojiCoachStep) {
        guard !reduceMotion else { return }
        switch step {
        case .stage:
            withAnimation(.spring(response: 0.42, dampingFraction: 0.62)) { stageNudge = -22 }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(360))
                withAnimation(.spring(response: 0.5, dampingFraction: 0.55)) { stageNudge = 0 }
            }
        case .dock:
            guard !dockExpanded else { return }
            dockSpring.animate(to: 26, response: 0.38, dampingRatio: 0.7)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(380))
                if !dockExpanded { dockSpring.animate(to: 0, response: 0.46, dampingRatio: 0.62) }
            }
        case .recordsDrag:
            return
        }
    }

    private var latestAIInsight: String? {
        // BUILD219：过滤已下线模块词，以及「最近 7 天已确认 X 次训练」这类和上方数据重复的机械流水账，
        // 只在服务端返回真正有价值的洞察标题时展示，否则走清晰有用的 Club AI 报告/复盘状态。
        let noisyKeywords = ["赛季", "成长季", "俱乐部", "已确认", "最近 7 天", "最近7天", "次训练"]
        if let insight = ai.homeInsight?.title, !insight.isEmpty,
           !noisyKeywords.contains(where: { insight.contains($0) }) {
            return insight
        }
        let deleted = Set(store.state.deletedAIJobIDs ?? [])
        let todayKey = ClubDates.key(Date())
        if let todayReport = ai.jobs.last(where: { $0.request.kind == "report" && $0.request.date == todayKey && $0.status == "succeeded" && !deleted.contains($0.id) }) {
            if let title = todayReport.result?.title, !title.isEmpty,
               !noisyKeywords.contains(where: { title.contains($0) }) {
                return title
            }
        }
        return nil
    }

    private var isTodayCompleted: Bool {
        let activeHasUnstartedPlan = trainingLog.workoutSavedAt == nil && !trainingLog.exercises.isEmpty
        return activeWorkout == nil && rawDayLog.isTrainingConfirmed && !activeHasUnstartedPlan
    }

    private var startTitle: String {
        if activeWorkout != nil { return "继续训练" }
        if isTodayCompleted { return "查看训练" }
        if trainingLog.exercises.isEmpty { return "查看训练" }
        return "开始训练"
    }

    private var calorieText: String {
        guard log.calories > 0 else { return "—" }
        return Int(log.calories.rounded()).formatted(.number.grouping(.automatic))
    }

    private var stepsCompactText: String {
        if let s = todayHealth?.steps?.value, s > 0 {
            return Int(s.rounded()).formatted(.number.grouping(.automatic))
        }
        return health.enabled ? "—" : "未授权"
    }

    private var activeEnergyCompactText: String {
        // BUILD178d：含没有手表实测的 App 力量训练估算。
        if let e = store.dayActiveEnergy(on: Date(), health: todayHealth).totalKcal, e > 0 {
            return "\(Int(e.rounded()))"
        }
        // BUILD197-fix：已开启 Apple 健康授权后首页不再误标「未授权」，暂无活动能量样本时显示「—」。
        if !health.enabled { return "未授权" }
        return "—"
    }

    private var sleepCompactText: String {
        if let sl = (todayHealth?.nightSleep ?? todayHealth?.sleep)?.value, sl > 0 {
            return String(format: "%.1fh", sl)
        }
        return "—"
    }

    private var distanceOrHRCompactText: String {
        if let dist = todayHealth?.distanceKM?.value, dist > 0 {
            return String(format: "%.1fkm", dist)
        }
        if let rhr = todayHealth?.restingHeartRate?.value, rhr > 0 {
            return "\(Int(rhr.rounded()))bpm"
        }
        if let matched = matchedWatchWorkout, let hr = matched.averageHeartRate {
            return "\(Int(hr.rounded()))bpm"
        }
        return "—"
    }

    /// v27：刻意用 @State 而非 @StateObject 持有 BojiSpringDriver——
    /// @StateObject 会让 BojiStudioHome 订阅 objectWillChange，拖动和弹簧每帧触发 120Hz 整页 body 重算；
    /// 改为 @State 后仅叶节点 BojiDockExpandReader（@ObservedObject）逐帧刷新，首页本体拖动期零重算！
    @State private var dockSpring = BojiSpringDriver(initialValue: 0, response: 0.36, dampingRatio: 0.86)
    @State private var dockExpanded: Bool = false
    /// BUILD168 P1-3：hero 可用空白区（屏幕坐标），用于摆放舞台。
    /// BUILD188 #9：先用上次量到的值（按屏幕尺寸存），启动第一帧就按真实位置布局，不再先用估算值画一帧再跳。
    @State private var heroHeaderBottom: CGFloat = BojiHomeGeometryCache.value(.headerBottom)
    /// BUILD191 #11 + v27：拖动中所有高频几何都写进引用探针，绝不触发首页 120Hz 重算。
    @State private var titleProbe = BojiHeroTitleProbe191()
    /// BUILD185 #7：首页不在前台 / 面板展开时量到的新位置先存着，回到首页、面板收起后再用上。
    @State private var pendingHeaderBottom: CGFloat?
    @State private var heroTitleDebounce: Task<Void, Never>?
    /// BUILD182 #2：分页舞台当前停在哪一页（nil = 还没初始化）、连续的滑动进度、首帧前先隐藏（避免先闪第一页再跳过去）。
    @State private var visibleStage: BojiStageMode?
    /// BUILD184 #1：分页实际停在哪个位置（含首尾替身页）。`visibleStage` 只跟着真页走。
    @State private var stageSlot: BojiLoopSlot<BojiStageMode>?
    @State private var stageScrollIdle = true
    @State private var stageLoopTask: Task<Void, Never>?
    @State private var stageProgress = BojiStageProgress()
    @State private var stagePagerReady = false
    @State private var stageNudge: CGFloat = 0
    @State private var coachStep: BojiCoachStep?
    @State private var dockTop: CGFloat = BojiHomeGeometryCache.value(.dockTop)
    @State private var stageArmTask: Task<Void, Never>?
    /// BUILD182 #3：编辑「我的画面」。
    @State private var showCanvasEditor = false
    @State private var canvasEditorAspect: CGFloat = 0.46
    /// BUILD187 #1：占位卡里选好的照片（还没写入），带进全屏编辑页。
    @State private var canvasDraftImage: UIImage?
    @State private var canvasEditorGuide = BojiCanvasLayoutGuide()
    /// BUILD182 #11：Club AI 快捷卡片。
    @State private var clubAIExpanded = false
    /// BUILD182 #3：「我的画面」自动可读性——按照片顶部亮度切换顶栏文字的深浅。
    @ObservedObject private var canvasStore = BojiCanvasStore.shared
    @State private var clubAIBarFrame: CGRect = .zero

    // v18.9-fix：首页 body 原来是一条 400 行的视图链（布局 + 面板手势 + 14 个 onChange / sheet），
    // Xcode 类型检查超时。拆成：布局（homeLayout）→ 面板（homeDock）→ 生命周期监听（homeStageObservers / homeLifecycleObservers）
    // → 弹窗（homeSheets），每块单独类型检查；闭包里的逻辑挪进普通方法。行为不变。
    var body: some View {
        homeSheets(homeLifecycleObservers(homeStageObservers(homeLayout)))
    }

    private var homeLayout: some View {
        GeometryReader { safeGeo in
            let compact = safeGeo.size.height < 640
            let hasExercisesToday = !trainingLog.exercises.isEmpty
            let maxExpandHeight: CGFloat = hasExercisesToday ? (compact ? 226 : 244) : (compact ? 190 : 208)
            let dockShape = UnevenRoundedRectangle(
                topLeadingRadius: 30,
                bottomLeadingRadius: 0,
                bottomTrailingRadius: 0,
                topTrailingRadius: 30,
                style: .continuous
            )
            let topSafe = safeGeo.safeAreaInsets.top
            let fullWidth = safeGeo.size.width
            let isRegularWidth = horizontalSizeClass == .regular || fullWidth >= 560
            // 素材是 544×870 的竖幅，只有按屏宽反推高度才可能横向铺满；
            // 旧写法先拿屏高乘 0.62 反推宽度，iPhone 15 上只剩约 294pt，两侧各空 49pt。
            // 宽度一律 屏宽 × 1.01（左右各溢出 1pt，等于横向铺满），高度严格按素材比例算，不设上限截断。
            // 高度一旦被截断，填充方式就得改成 aspectFill 去裁边，等于把 544 宽的素材再放大，
            // 画面必然发虚；保持纯比例 + aspectFit 才是原素材的像素一比一。
            // BUILD170：恢复 build135 的正确摆法——宽 = 屏宽 × 1.01（左右各溢出 1pt），
            // 高严格按素材比例 544:870 算，顶部留 20pt（小屏 12pt），整幅贯穿到底部状态坞后面。
            // BUILD168/169 改成「按顶栏到标题的空白缩小 + 上提 24pt」后，器物整体变小、位置偏上，和原设计不符。
            let stageWidth = fullWidth * BojiHeroLayout.stageWidthMultiplier
            let stageHeight = stageWidth / BojiHeroLayout.videoAspect
            let stageOriginX = (fullWidth - stageWidth) * 0.5
            let stageOriginY: CGFloat = compact ? 12.0 : BojiHeroLayout.stageTopBleed
            let dockMaxWidth: CGFloat = isRegularWidth ? 680 : .infinity

            ZStack(alignment: .top) {
                heroStageLayer(
                    fullWidth: fullWidth,
                    topSafe: topSafe,
                    stageWidth: stageWidth,
                    stageHeight: stageHeight,
                    stageOriginX: stageOriginX,
                    stageOriginY: stageOriginY,
                    // BUILD183 #12：「我的画面」铺满整页（含状态栏、底部面板、Tab 栏后面）。
                    screenHeight: safeGeo.size.height + safeGeo.safeAreaInsets.top + safeGeo.safeAreaInsets.bottom
                )

                VStack(alignment: .center, spacing: 0) {
                    homeHeaderRow(maxWidth: dockMaxWidth)

                    Spacer(minLength: 10)

                    homeDock(compact: compact, maxExpandHeight: maxExpandHeight, dockShape: dockShape, dockMaxWidth: dockMaxWidth)
                }
                .frame(width: fullWidth, height: safeGeo.size.height, alignment: .top)

                homeForegroundLayers(fullWidth: fullWidth, topSafe: topSafe, stageOriginY: stageOriginY, stageHeight: stageHeight,
                                     screenHeight: safeGeo.size.height + safeGeo.safeAreaInsets.top + safeGeo.safeAreaInsets.bottom)
                clubAIQuickLayer
            }
            .frame(width: fullWidth, height: safeGeo.size.height, alignment: .top)
        }
        .background(Color.appBackground.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }

    private func homeHeaderRow(maxWidth: CGFloat) -> some View {
        headerBar
            .frame(maxWidth: maxWidth)
            .modifier(BojiOptionalColorScheme(scheme: canvasHeaderScheme))
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { value in
                headerBottomChanged(value)
            }
    }

    private func headerBottomChanged(_ value: CGFloat) {
        // BUILD182 #5：只在首页可见时接受新值（转场中、二级页压在上面时量到的是过渡值）。
        guard abs(value - heroHeaderBottom) > 1 else { pendingHeaderBottom = nil; return }
        guard isHomeActive || heroHeaderBottom == 0 else { pendingHeaderBottom = value; return }
        heroHeaderBottom = value
        pendingHeaderBottom = nil
        BojiHomeGeometryCache.store(.headerBottom, value)
    }

    private var dockPhaseTitle: String {
        switch sceneCopy.phase {
        case .training: return "训练进行中"
        case .finished: return "今天的结果"
        case .before: return "今天"
        }
    }

    private func homeDock(compact: Bool, maxExpandHeight: CGFloat, dockShape: UnevenRoundedRectangle, dockMaxWidth: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: compact ? 9 : 11) {
            Button {
                toggleDock(maxExpandHeight: maxExpandHeight)
            } label: {
                HStack(spacing: 6) {
                    Spacer()
                    Capsule()
                        .fill(Color.primary.opacity(0.24))
                        .frame(width: 36, height: 4.5)
                    Image(systemName: dockExpanded ? "chevron.compact.down" : "chevron.compact.up")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(height: 22)
                .contentShape(Rectangle())
            }
            .buttonStyle(.bojiTap)
            .accessibilityIdentifier("home-dock-toggle")
            .accessibilityLabel(dockExpanded ? "收起今日详细数据" : "展开今日详细数据")
            .padding(.top, -6)
            .padding(.bottom, -2)

            homeDockSummary

            // v27：将 4 张健康小卡并入 BojiDockExpandReader 随手势连续平滑拉出，
            // 彻底消除松手瞬间 if dockExpanded 硬切挂载造成的布局跳变与掉帧。
            BojiDockExpandReader(spring: dockSpring, maxExpandHeight: maxExpandHeight) {
                expandedDockDetails
            }

            // BUILD180 #3：去掉紫色渐变 AI 圆标和墨色「拍一餐」胶囊（用户反馈：AI 味、不如改之前）。
            // 改为系统玻璃胶囊（单色 sparkles + 标题 + 一行真实状态）+ 独立的玻璃圆形相机按钮，见 Boji180Plan.swift。
            // 两个 accessibilityIdentifier（home_observation_hub / home_quick_camera）和点击动作保持不变。
            B180HomeClubAIBar(
                subtitle: latestAIInsight ?? homeAIDynamicStatus,
                onOpen: {
                    if titleProbe.clubAIBarFrame.width > 0 {
                        clubAIBarFrame = titleProbe.clubAIBarFrame
                    }
                    // BUILD182 #11：原地展开成快捷卡片（画在首页最上层，不推动面板）。
                    withAnimation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.82)) { clubAIExpanded.toggle() }
                },
                onCamera: { onQuickMeal("photo") },
                onOpenLab: { onDaily() }
            )
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                guard isHomeActive, frame.width > 0 else { return }
                titleProbe.clubAIBarFrame = frame
                if clubAIExpanded, frame != clubAIBarFrame { clubAIBarFrame = frame }
            }
            .padding(.vertical, 2)

            if activeWorkout != nil {
                Button("继续训练", action: onStart)
                    .buttonStyle(BojiButtonStyle(kind: .primary, accent: BojiColor.emerald))
            } else if !trainingLog.exercises.isEmpty && !isTodayCompleted {
                Button("开始训练", action: onStart)
                    .buttonStyle(BojiButtonStyle(kind: .primary, accent: BojiColor.emerald))
            } else {
                Button("查看训练", action: onOpenTraining)
                    .buttonStyle(BojiButtonStyle(kind: .primary))
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, compact ? 16 : 20)
        .frame(maxWidth: dockMaxWidth)
        .contentShape(dockShape)
        .background {
            Color.clear
                .clubFloatingGlass(in: dockShape)
                .ignoresSafeArea(edges: .bottom)
        }
        .highPriorityGesture(
            DragGesture(minimumDistance: 6, coordinateSpace: .global)
                .onChanged { value in dockDragChanged(value, maxExpandHeight: maxExpandHeight) }
                .onEnded { value in dockDragEnded(value, maxExpandHeight: maxExpandHeight) }
        )
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { value in
            dockTopChanged(value)
        }
    }

    /// 方案 A：今日训练焦点（收进抽屉眉题，优先展示计划休息日 / 自定义场次标题，其次部位方向，不重复下方组数）。
    private var homeDockFocusLabel: String? {
        if isTodayPlannedRestDay { return "计划休息日" }
        let exercises = trainingLog.exercises
        guard !exercises.isEmpty else { return nil }
        let targetSessionID = activeWorkout?.sessionID ?? rawDayLog.activeWorkoutSessionID
        if let sid = targetSessionID,
           let custom = rawDayLog.workoutSessions?.first(where: { $0.id == sid && $0.cancelledAt == nil })?.customTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
           !custom.isEmpty {
            return custom
        }
        if targetSessionID == nil,
           let custom = rawDayLog.workoutSessions?.last(where: { $0.cancelledAt == nil })?.customTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
           !custom.isEmpty {
            return custom
        }
        if let dayTitle = rawDayLog.workoutTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !dayTitle.isEmpty {
            return dayTitle
        }
        let strength = exercises.filter { !$0.isCardioExercise }
        if strength.isEmpty {
            return exercises.first?.displayName ?? "有氧训练"
        }
        var seen: [String] = []
        for ex in strength {
            let raw = ex.muscle.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !raw.isEmpty else { continue }
            for token in raw.split(whereSeparator: { "、,/ ".contains($0) }).map(String.init) where !token.isEmpty {
                if !seen.contains(token) { seen.append(token) }
            }
        }
        if seen.isEmpty { return "力量训练" }
        if seen.count == 1 { return seen[0] }
        return "\(seen[0])与\(seen[1])"
    }

    /// 方案 A：抽屉眉题右侧只补充三栏未展开的「蛋白缺口 / 达标」，零热量数字重复。
    private var homeDockProteinHint: (text: String, reached: Bool)? {
        let targetPro = Int(nutritionTarget.targetProteinGrams.rounded())
        guard targetPro > 0 else { return nil }
        let remainPro = max(0, targetPro - Int(rawDayLog.protein.rounded()))
        if remainPro == 0 && rawDayLog.protein > 0 {
            return ("蛋白已达标", true)
        }
        return ("蛋白还差 \(remainPro)g", false)
    }

    // BUILD170（二改）+ BUILD219 方案 A：顶部眉题承接「今日焦点 + 蛋白差」，三栏专注精准进度数字，零重复。
    private var homeDockSummary: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(dockPhaseTitle)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                if let focus = homeDockFocusLabel {
                    Rectangle()
                        .fill(BojiColor.divider)
                        .frame(width: 1, height: 11)
                    Text(focus)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                if let proteinHint = homeDockProteinHint {
                    Text(proteinHint.text)
                        .font(.system(size: 12, weight: proteinHint.reached ? .semibold : .medium).monospacedDigit())
                        .foregroundStyle(proteinHint.reached ? BojiColor.emerald : BojiColor.textSecondary)
                        .lineLimit(1)
                }
            }
            HStack(alignment: .top, spacing: 0) {
                homeColumn(label: "训练", value: homeTrainingValue, unit: homeTrainingUnit, caption: homeTrainingCaption, action: onOpenTraining) {
                    BojiSegmentStrip(done: homeTrainingSegments.done, total: homeTrainingSegments.total, tint: theme.accent)
                }
                homeColumnDivider
                homeColumn(label: "饮食", value: calorieText, unit: log.calories > 0 ? "kcal" : "", caption: homeDietCaption, action: onOpenRecords) {
                    let bounds = todayEnergyLedger.rangeBounds
                    BojiRangeScale(
                        value: rawDayLog.calories,
                        low: bounds.low,
                        high: bounds.high,
                        tint: theme.nutrition
                    )
                }
                homeColumnDivider
                homeColumn(label: "体重", value: weightKilograms.map { String(format: "%.1f", $0) } ?? "—", unit: weightKilograms == nil ? "" : "kg", caption: homeWeightCaption, action: onOpenBody) {
                    EmptyView()
                }
            }
        }
    }

    private func dockDragChanged(_ value: DragGesture.Value, maxExpandHeight: CGFloat) {
        if titleProbe.dragAxisLockedVertical == nil {
            let dy = abs(value.translation.height)
            let dx = abs(value.translation.width)
            guard max(dx, dy) >= 6 else { return }
            titleProbe.dragAxisLockedVertical = dy >= dx * 0.75
        }
        guard titleProbe.dragAxisLockedVertical == true else { return }
        if titleProbe.dragBaseHeight == nil {
            titleProbe.dragBaseHeight = dockSpring.value
        }
        let base = titleProbe.dragBaseHeight ?? 0
        let raw = base - value.translation.height
        let clamped: CGFloat
        if raw < 0 {
            clamped = raw * 0.14
        } else if raw > maxExpandHeight {
            clamped = maxExpandHeight + (raw - maxExpandHeight) * 0.18
        } else {
            clamped = raw
        }
        dockSpring.jump(to: max(0, clamped))
    }

    private func dockDragEnded(_ value: DragGesture.Value, maxExpandHeight: CGFloat) {
        let wasVertical = titleProbe.dragAxisLockedVertical == true
        titleProbe.dragAxisLockedVertical = nil
        titleProbe.dragBaseHeight = nil
        guard wasVertical else { return }
        let current = dockSpring.value
        let predicted = current - value.predictedEndTranslation.height * 0.35
        let shouldExpand = dockExpanded
            ? (predicted > maxExpandHeight * 0.62)
            : (predicted > maxExpandHeight * 0.26)
        if dockExpanded != shouldExpand {
            dockExpanded = shouldExpand
        }
        if shouldExpand { completeCoach(.dock) }
        let target: CGFloat = shouldExpand ? maxExpandHeight : 0
        let velocity = -value.velocity.height
        BojiHaptics.tick()
        if reduceMotion {
            dockSpring.jump(to: target)
        } else {
            dockSpring.animate(to: target, velocity: velocity, response: 0.36, dampingRatio: 0.86)
        }
        if !shouldExpand { scheduleHeroGeometrySettle() }
    }

    private func dockTopChanged(_ value: CGFloat) {
        // v27：拖动和展开期间绝不每帧写 @State dockTop 与 UserDefaults，仅在面板收起静止时同步一次。
        titleProbe.latestDockTop = value
        guard isHomeActive, !dockExpanded, titleProbe.dragBaseHeight == nil, dockSpring.value < 1 else { return }
        if abs(value - dockTop) > 1 {
            dockTop = value
            BojiHomeGeometryCache.store(.dockTop, value)
        }
    }

    // MARK: 首页生命周期

    private func homeStageObservers<Content: View>(_ content: Content) -> some View {
        content
            // BUILD182 #2：分页舞台的初始页 / 外部（主题设置页）改了舞台时同步过来。
            .onAppear { homeAppeared() }
            .bojiOnChange(of: visibleStage) { _, mode in
                if let mode { stagePageSettled(mode) }
            }
            .bojiOnChange(of: stageSlot) { _, slot in stageSlotChanged(slot) }
            .bojiOnChange(of: scenePhase) { _, phase in scenePhaseChanged(phase) }
            .bojiOnChange(of: stagePinsRaw) { _, _ in stagePinsChanged() }
            .bojiOnChange(of: stageRaw) { _, _ in stageRawChanged() }
    }

    private func homeLifecycleObservers<Content: View>(_ content: Content) -> some View {
        content
            .bojiOnChange(of: store.editingAccountID) { _, owner in
                BojiCanvasStore.shared.load(owner: owner)
            }
            .task(id: isHomeActive) { await runCoachIfNeeded() }
            .bojiOnChange(of: isHomeActive) { _, active in
                if !active, clubAIExpanded { clubAIExpanded = false }
                if active { applyPendingHeroGeometry() }
            }
            .bojiOnChange(of: dockExpanded) { _, expanded in
                if !expanded { applyPendingHeroGeometry() }
            }
            // 健康数据只在 .task(id:) 里刷新一次。
            // 原来 onAppear 与 task(id:) 各自刷新 + 写盘一遍，切回首页时会同时触发两次
            // 全局状态变更与两次同步落盘，正好压在转场动画上，是「切 tab 卡一下」的直接来源。
            .task(id: scenePhase == .active) { await refreshHomeHealth() }
    }

    private func homeAppeared() {
        BojiStagePins.migrateIfNeeded(currentRaw: stageRaw)
        if let syncedPins = UserDefaults.standard.string(forKey: BojiStagePins.key), syncedPins != stagePinsRaw {
            stagePinsRaw = syncedPins
        }
        // v18.4：已下线舞台（radio / board / scale / battery）的旧存档换成接替它的舞台。
        if let migrated = BojiStageStorage.legacy(stageRaw), migrated.rawValue != stageRaw { stageRaw = migrated.rawValue }
        if visibleStage == nil {
            let currentPins = BojiStagePins.decode(stagePinsRaw)
            let resolvedInitial: BojiStageMode = {
                let m = BojiStageStorage.resolve(stageRaw, theme: theme.kind)
                return currentPins.contains(m) ? m : (currentPins.first ?? .vinyl)
            }()
            var initialMode = resolvedInitial
            // v18.3：智能切换——冷启动时按情境挑一个常驻舞台。
            if stageSmart, let pick = BojiStagePins.smartPick(stageSnapshot), pick != initialMode {
                stageRaw = pick.rawValue
                initialMode = pick
            }
            visibleStage = initialMode
            stageSlot = .real(initialMode)
            stageProgress.value = initialMode.pageIndex
        }
        BojiCanvasStore.shared.load(owner: store.editingAccountID)
        BojiCanvasStore.shared.setAccent(theme.accent)
        armStagePager()
    }

    private func scenePhaseChanged(_ phase: ScenePhase) {
        // v18.3：智能切换只在「离开 30 分钟以上再回来」时生效，用户正在操作时绝不自动换。
        if phase == .background {
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: BojiStagePins.leftAtKey)
        } else if phase == .active, stageSmart {
            let leftAt = UserDefaults.standard.double(forKey: BojiStagePins.leftAtKey)
            guard leftAt > 0, Date().timeIntervalSince1970 - leftAt > 30 * 60 else { return }
            UserDefaults.standard.set(0, forKey: BojiStagePins.leftAtKey)
            if let pick = BojiStagePins.smartPick(stageSnapshot), pick != stageMode { stageRaw = pick.rawValue }
        }
    }

    private func stagePinsChanged() {
        // 常驻变了：页码重排，当前舞台不在常驻里就回到第一页；不带动画地对齐分页。
        let mode = stageMode
        if stageRaw != mode.rawValue { stageRaw = mode.rawValue }
        var plain = Transaction(); plain.disablesAnimations = true
        withTransaction(plain) {
            visibleStage = mode
            stageSlot = .real(mode)
        }
        stageProgress.value = mode.pageIndex
    }

    private func stageRawChanged() {
        BojiStagePins.ensurePinned(BojiStageStorage.resolve(stageRaw))
        if let fresh = UserDefaults.standard.string(forKey: BojiStagePins.key), fresh != stagePinsRaw { stagePinsRaw = fresh }
        let mode = stageMode
        guard visibleStage != mode else { return }
        var plain = Transaction(); plain.disablesAnimations = true
        withTransaction(plain) {
            visibleStage = mode
            stageSlot = .real(mode)
        }
        stageProgress.value = mode.pageIndex
    }

    private func refreshHomeHealth() async {
        guard scenePhase == .active else { return }
        if health.enabled {
            let missing = health.summary(for: Date())?.hasData != true
            await health.refresh(Date(), force: missing)
        } else {
            await health.probeAndRefreshIfAuthorized(Date())
        }
        if let h = health.summary(for: Date()), h.hasData {
            _ = store.saveHealthIfChanged(h, on: Date())
        }
    }

    // MARK: 首页弹窗

    private func homeSheets<Content: View>(_ content: Content) -> some View {
        content
            .sheet(isPresented: $showStageGallery) {
                BojiStageGallerySheet(palette: theme) { mode in
                    stageRaw = mode.rawValue
                }
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }
            // BUILD187 #1：「我的画面」改成全屏编辑（照着锁屏壁纸），点「设为壁纸」才保存。
            .fullScreenCover(isPresented: $showCanvasEditor, onDismiss: { canvasDraftImage = nil }) {
                BojiCanvasFullEditor(store: BojiCanvasStore.shared, palette: theme, initialImage: canvasDraftImage)
            }
            .sheet(isPresented: $showPlanPacks) {
                BojiPlanPackSheet(date: Date(), dismissesItself: false, onChoosePack: { pack in
                    homePrepPack = pack
                })
                .environment(\.clubEmbeddedNavigation132, false)
                .environment(\.clubPushed132, false)
                .sheet(item: $homePrepPack) { pack in
                    BojiWorkoutPreviewSheet(date: Date(), pendingPack: pack, onAddedForAnotherDay: {
                        homePrepPack = nil
                        showPlanPacks = false
                    }) {
                        homePrepPack = nil
                        showPlanPacks = false
                    }
                    .id(pack.id)
                    .environment(\.clubEmbeddedNavigation132, false)
                    .environment(\.clubPushed132, false)
                }
            }
            .sheet(isPresented: $showCardioChoices) {
                homeCardioSheet
            }
            .sheet(isPresented: $showRunLaunch) {
                BojiRunLaunchSheet(targetDate: Date())
            }
            .sheet(isPresented: $showCompanion) {
                BojiCompanionMemorialCard(days: companionDays, workouts: companionWorkouts)
                    .presentationDetents([.height(340), .medium])
                    .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showHomeTilesEditor) {
                BojiHomeTilesEditorSheet(tilesStore: homeTiles)
            }
            .sheet(isPresented: $showHealthAccessGuide) {
                BojiHealthAccessGuideSheet(metricName: "活动能量")
            }
    }

    private func homeTileValue(for tile: BojiHomeTileKind) -> String {
        switch tile {
        case .steps:
            return stepsCompactText
        case .activeEnergy:
            return activeEnergyCompactText
        case .sleep:
            return sleepCompactText
        case .distance:
            if let dist = todayHealth?.distanceKM?.value, dist > 0 {
                return String(format: "%.1fkm", dist)
            }
            return "—"
        case .heartRate:
            if let rhr = todayHealth?.restingHeartRate?.value, rhr > 0 {
                return "\(Int(rhr.rounded()))bpm"
            }
            if let matched = matchedWatchWorkout, let hr = matched.averageHeartRate {
                return "\(Int(hr.rounded()))bpm"
            }
            return "—"
        case .protein:
            return log.protein > 0 ? "\(Int(log.protein.rounded()))g" : "—"
        case .remainingKcal:
            let rem = max(0, Int(todayEnergyLedger.remaining.rounded()))
            return "\(rem)"
        case .weight:
            return weightKilograms.map { String(format: "%.1fkg", $0) } ?? "—"
        }
    }

    private func handleHomeTileTap(_ tile: BojiHomeTileKind) {
        switch tile {
        case .steps, .activeEnergy, .sleep, .distance, .heartRate:
            // BUILD179 #1：显示「未授权」的格子，点了要真的去修权限，而不是跳去身体页（原来看起来就是「点了没反应」）。
            if homeTileValue(for: tile) == "未授权" {
                Task {
                    let stillDenied = await health.repairReadAuthorization(on: Date())
                    if !health.enabled || (tile == .activeEnergy && stillDenied) {
                        showHealthAccessGuide = true
                    }
                }
            } else if health.enabled {
                onOpenBodyRecords()
            } else {
                Task { await health.connect(on: Date()) }
            }
        case .protein, .remainingKcal:
            onOpenRecords()
        case .weight:
            onOpenBody()
        }
    }

    private func compactHealthPill(icon: String, label: String, value: String, tint: Color = .secondary) -> some View {
        let isEmpty = value == "—" || value == "未授权"
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(tint)
                Text(label)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(BojiColor.textSecondary)
                    .lineLimit(1)
            }
            Text(value)
                .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(isEmpty ? BojiColor.zeroValueInk : BojiColor.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(BojiColor.cardSurface.opacity(0.85), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var homeCardioSheet: some View {
        AddCardioSheet(date: Date(), onRunSelected: {
            showRunLaunch = true
        }, onAdded: {
            // 保存完有氧留在首页。原来这里调 onStart()，人会被踢到训练登记页，
            // 用户看到的就是「关掉完成页又进了记录组数那一页」。
        })
    }

    private func toggleDock(maxExpandHeight: CGFloat) {
        BojiHaptics.tick()
        dockExpanded.toggle()
        if dockExpanded { completeCoach(.dock) }
        let target: CGFloat = dockExpanded ? maxExpandHeight : 0
        if reduceMotion {
            dockSpring.jump(to: target)
        } else {
            dockSpring.animate(to: target, response: 0.36, dampingRatio: 0.86)
        }
    }

    @ViewBuilder
    private var expandedDockDetails: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ForEach(Array(homeTiles.tiles.enumerated()), id: \.element.id) { index, tile in
                    Button {
                        BojiHaptics.tick()
                        handleHomeTileTap(tile)
                    } label: {
                        compactHealthPill(
                            icon: tile.icon,
                            label: tile.title,
                            value: homeTileValue(for: tile),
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
                            showHomeTilesEditor = true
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

            VStack(alignment: .leading, spacing: 5) {
                Text("今日营养拆解")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                macroBar(title: "蛋白", value: log.protein, target: nutritionTarget.targetProteinGrams, tint: BojiColor.macroProtein)
                macroBar(title: "碳水", value: log.carbs, target: nutritionTarget.targetCarbsGrams, tint: BojiColor.macroCarbs)
                macroBar(title: "脂肪", value: log.fat, target: nutritionTarget.targetFatGrams, tint: BojiColor.macroFat)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

            homeDeviceRow

            if !trainingLog.exercises.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(trainingLog.exercises.prefix(6)) { ex in
                            let done = ex.sets.filter(\.validCompletion).count
                            HStack(spacing: 6) {
                                Text(ex.displayName)
                                    .font(.caption.weight(.medium))
                                    .lineLimit(1)
                                Text("\(done)/\(ex.sets.count)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }
                }
            }
        }
    }

    private var matchedWatchWorkout: DeviceWorkout? {
        let workouts = todayHealth?.workouts ?? []
        if let linked = log.linkedDeviceWorkoutID, let match = workouts.first(where: { $0.id == linked }) {
            return WorkoutAssociation.mergingSegments(of: match, in: workouts).matched
        }
        return workouts.first.map { WorkoutAssociation.mergingSegments(of: $0, in: workouts).matched }
    }

    private func macroBar(title: String, value: Double, target: Double, tint: Color) -> some View {
        let ratio = target > 0 ? min(1, max(0, value / target)) : 0
        return HStack(spacing: 8) {
            Text(title)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .frame(width: 28, alignment: .leading)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule().fill(tint)
                        .frame(width: max(ratio > 0 ? 4 : 0, g.size.width * ratio))
                }
            }
            .frame(height: 6)
            Text("\(Int(value.rounded()))/\(Int(target.rounded()))g")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 68, alignment: .trailing)
        }
    }

    private var homeDeviceRow: some View {
        Button {
            BojiHaptics.tick()
            onOpenSense()
        } label: {
            HStack(spacing: 16) {
                HomeDeviceStatusDots()
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(BojiColor.textTertiary)
            }
            .font(.caption)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(BojiColor.subtleSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.bojiTap)
        .accessibilityLabel("设备状态，点击进入智能识别")
    }

    private func healthBadge(icon: String, label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 10))
                Text(label).font(.system(size: 10))
            }
            .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.weight(.semibold).monospacedDigit())
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background(BojiColor.subtleSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    @ViewBuilder
    private func heroStageLayer(
        fullWidth: CGFloat,
        topSafe: CGFloat,
        stageWidth: CGFloat,
        stageHeight: CGFloat,
        stageOriginX: CGFloat,
        stageOriginY: CGFloat,
        screenHeight: CGFloat
    ) -> some View {
        // 首页自己弹出的 sheet 也属于「不在前台可视」，
        // 原来只判断账户页与设置页，弹层打开时 hero 仍在 30fps 渲染模糊与 3D 旋转。
        let anyOverlayPresented = showPlanPacks || showCardioChoices || showRunLaunch || showCompanion || showHomeTilesEditor || showCanvasEditor || showStageGallery
        // BUILD181 #1：舞台可用区域 = 顶栏下沿到标题上沿之间（还没量到时按素材比例估一个）。
        let shown = visibleStage ?? stageMode
        let geometry = stageGeometry(topSafe: topSafe, stageOriginY: stageOriginY, stageHeight: stageHeight)
        let freeTop = geometry.freeTop
        let freeHeight = geometry.freeHeight
        let stageSize = CGSize(width: fullWidth, height: freeHeight)
        // BUILD187 #4：左右滑动的范围往下延伸到底部面板上沿。原来分页只到标题上方 10pt，
        // 「今天练什么」那一段（标题本身不接收触摸）手指落下去下面什么都没有，滑不动。舞台内容仍画在原位置。
        let dockEdge = dockTop > 0 ? dockTop : screenHeight * 0.6
        let swipeExtra = max(0, dockEdge - (freeTop + freeHeight) - 6)
        let stageLive = isHomeActive && !anyOverlayPresented && scenePhase == .active
        let snapshot = stageSnapshot
        let canvasIndex = BojiStageMode.canvas.pageIndex
        // BUILD183 #12：照片铺满整个屏幕；构图中心放在舞台区的视觉中心（见 BojiCanvasGeometry 的 focusAnchorY）。
        let canvasRegion = CGSize(width: fullWidth, height: screenHeight)
        let canvasFocusY = (freeTop + freeHeight * 0.5) / max(1, screenHeight)
        let canvasGuide = BojiCanvasLayoutGuide(
            focusY: canvasFocusY,
            headerBottom: (heroHeaderBottom > 0 ? heroHeaderBottom : topSafe + 64) / max(1, screenHeight),
            titleTop: (freeTop + freeHeight) / max(1, screenHeight),
            dockTop: (dockTop > 0 ? dockTop : screenHeight * 0.6) / max(1, screenHeight),
            aspect: max(0.35, min(1, fullWidth / max(1, screenHeight)))
        )
        ZStack(alignment: .topLeading) {
            BojiThemeStageWash(palette: theme, festival: themeManager.festival())
                .frame(width: fullWidth, height: stageHeight + topSafe + 80)
                .ignoresSafeArea()

            // BUILD185 #7：黑胶背后的专辑封面氛围光，和「我的画面」一样是铺满全屏的背景层，跟着分页左右移。
            if isHomeActive, shown.ringDistance(to: .vinyl) <= 1 {
                let vinylLayout = BojiVinylLayout(size: stageSize)
                let discCenterX = vinylLayout.center.x
                let discCenterY = freeTop + vinylLayout.center.y
                let fadeBottom = dockTop > 0 ? dockTop : screenHeight * 0.62
                BojiStagePagedLayer(progress: stageProgress, pageIndex: BojiStageMode.vinyl.pageIndex, width: fullWidth) {
                    BojiVinylAmbienceLayer(size: stageSize)
                        .position(x: discCenterX, y: discCenterY)
                        .frame(width: fullWidth, height: screenHeight, alignment: .topLeading)
                        .clipped()
                        .mask {
                            LinearGradient(stops: [
                                .init(color: .black, location: 0),
                                .init(color: .black, location: max(0, (fadeBottom - 140) / max(1, screenHeight))),
                                .init(color: .clear, location: min(1, (fadeBottom + 10) / max(1, screenHeight)))
                            ], startPoint: .top, endPoint: .bottom)
                        }
                }
                // 坐标按整屏算（freeTop / dockTop 都是全局坐标），所以这一层从屏幕顶开始画。
                .ignoresSafeArea()
                .opacity(stagePagerReady ? 1 : 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }

            if shown.ringDistance(to: .canvas) <= 1 {
                BojiStagePagedLayer(progress: stageProgress, pageIndex: canvasIndex, width: fullWidth) {
                    BojiCanvasBackdrop(store: BojiCanvasStore.shared, region: canvasRegion, focusAnchorY: canvasFocusY, active: stageLive && shown == .canvas)
                }
                .opacity(stagePagerReady ? 1 : 0)
                .allowsHitTesting(false)
            }

            // BUILD182 #2：舞台切换采用系统分页 ScrollView——拖动时舞台跟着手指走，松手按速度翻页或回弹。
            Group {
                if #available(iOS 17.0, *) {
                    ScrollViewReader { pagerProxy in
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 0) {
                            // BUILD184 #1：首尾各一张替身页（[我的画面′] 黑胶 … 我的画面 [黑胶′]），停稳后瞬间跳回真页。
                            ForEach(BojiLoopPaging.slots(BojiStagePins.decode(stagePinsRaw)), id: \.self) { slot in
                                let mode = slot.page
                                stagePage(
                                    mode,
                                    snapshot: snapshot,
                                    size: stageSize,
                                    active: stageLive && !slot.isGhost && mode == shown,
                                    canvasGuide: canvasGuide
                                )
                                .allowsHitTesting(!slot.isGhost)
                                .accessibilityHidden(slot.isGhost)
                                .frame(width: stageSize.width, height: stageSize.height)
                                .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                                    content
                                        .scaleEffect(1 - abs(phase.value) * (stagePagerReady ? 0.08 : 0))
                                        .opacity(1 - abs(phase.value) * (stagePagerReady ? 0.45 : 0))
                                        .offset(x: phase.value * (stagePagerReady ? -36 : 0))
                                }
                                // BUILD187 #4：标题那一段是空白的滑动区：只接左右滑，不放任何内容（缩放锚点仍是舞台中心）。
                                .frame(width: stageSize.width, height: stageSize.height + swipeExtra, alignment: .top)
                                .contentShape(Rectangle())
                                .id(slot)
                            }
                        }
                        .bojiScrollTargets()
                    }
                    .scrollTargetBehavior(.paging)
                    .scrollPosition(id: $stageSlot)
                    .scrollIndicators(.hidden)
                    .bojiUnclip()
                    .modifier(BojiStageProgressReader(progress: stageProgress, loopCount: BojiStageMode.loopCount, armed: stagePagerReady))
                    .modifier(BojiLoopSettleReader { idle in
                        stageScrollIdle = idle
                        if idle { settleStageLoop() }
                    })
                    // 首次出现时 scrollPosition 的初值在布局前设置可能不生效（iOS 17.0），这里再滚一次到保存的舞台。
                    .onAppear { pagerProxy.scrollTo(BojiLoopSlot.real(visibleStage ?? stageMode)) }
                    }
                } else {
                    TabView(selection: Binding(
                        get: { stageSlot ?? .real(visibleStage ?? stageMode) },
                        set: { stageSlot = $0 }
                    )) {
                        ForEach(BojiLoopPaging.slots(BojiStagePins.decode(stagePinsRaw)), id: \.self) { slot in
                            stagePage(slot.page, snapshot: snapshot, size: stageSize,
                                      active: stageLive && !slot.isGhost && slot.page == shown, canvasGuide: canvasGuide)
                                .frame(width: stageSize.width, height: stageSize.height)
                                .frame(width: stageSize.width, height: stageSize.height + swipeExtra, alignment: .top)
                                .allowsHitTesting(!slot.isGhost)
                                .accessibilityHidden(slot.isGhost)
                                .tag(slot)
                        }
                    }.tabViewStyle(.page(indexDisplayMode: .never))
                }
            }
            .frame(width: fullWidth, height: freeHeight + swipeExtra)
            .offset(x: stageNudge)
            .opacity(stagePagerReady ? 1 : 0)
            .position(x: fullWidth / 2, y: freeTop + (freeHeight + swipeExtra) / 2)

            BojiStageModeIndicator(mode: shown, progress: stageProgress, showName: showStageName, onSelect: { selectStage($0) },
                                   onOpenGallery: { showStageGallery = true })
                .position(x: fullWidth / 2, y: freeTop - 10)
                .opacity(stagePagerReady ? 1 : 0)
        }
        .frame(width: fullWidth, alignment: .top)
        .ignoresSafeArea(edges: [.top, .bottom])
        .coordinateSpace(name: "boji.hero")
        // BUILD187 #1：把首页真实的结构位置交给壁纸编辑页（「首页舞台」进去的编辑页也按它画）。
        .onAppear { BojiCanvasStore.shared.layoutGuide = canvasGuide }
        .bojiOnChange(of: canvasGuide) { _, value in BojiCanvasStore.shared.layoutGuide = value }
    }

    /// 停在「我的画面」、有照片且开了自动可读性时：照片顶部亮 → 深色字，暗 → 浅色字。
    private var canvasHeaderScheme: ColorScheme? {
        guard (visibleStage ?? stageMode) == .canvas, canvasStore.hasImage, canvasStore.settings.autoContrast else { return nil }
        return canvasStore.topIsBright ? .light : .dark
    }

    /// BUILD182 #11：Club AI 快捷卡片层。卡片底边对齐胶囊底边、向上长出来；点卡片外收起。
    @ViewBuilder
    private var clubAIQuickLayer: some View {
        if clubAIExpanded, clubAIBarFrame.width > 0 {
            ZStack(alignment: .topLeading) {
                Color.black.opacity(0.12)
                    .contentShape(Rectangle())
                    .onTapGesture { closeClubAI() }
                    .transition(.opacity)
                // BUILD183 #2：卡片底边停在胶囊上方 12pt（小三角指着胶囊），最高只到顶栏下方 12pt，
                // 原来卡片盖住胶囊往上长，内容多时顶部被问候语 / 头像那一栏压住。
                let cardBottom = clubAIBarFrame.minY - 12
                let topLimit = (heroHeaderBottom > 0 ? heroHeaderBottom : 110) + 12
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    B180ClubAIQuickCard(
                        maxHeight: max(160, cardBottom - topLimit),
                        onClose: { closeClubAI() },
                        onOpenToday: { closeClubAI(); onOpenTodayReport() },
                        onOpenWeekly: { closeClubAI(); onOpenLastWeekly() },
                        onOpenReports: { closeClubAI(); onOpenReports() },
                        onOpenLab: { closeClubAI(); onDaily() }
                    )
                }
                .frame(width: clubAIBarFrame.width, height: max(0, cardBottom), alignment: .bottom)
                .offset(x: clubAIBarFrame.minX)
                .transition(.scale(scale: 0.7, anchor: .bottom).combined(with: .opacity))
            }
            .ignoresSafeArea()
            .gesture(DragGesture(minimumDistance: 20).onEnded { value in
                if value.translation.height > 60 { closeClubAI() }
            })
        }
    }

    private func closeClubAI() {
        withAnimation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.86)) { clubAIExpanded = false }
    }

    /// BUILD182 #2 #3：首页最上层——「我的画面」景深主体（压在顶栏上）和新手手势指引。都不接收点按。
    @ViewBuilder
    private func homeForegroundLayers(fullWidth: CGFloat, topSafe: CGFloat, stageOriginY: CGFloat, stageHeight: CGFloat, screenHeight: CGFloat) -> some View {
        // BUILD182 #3：「我的画面」景深——抠出的主体画在顶栏上面（压住问候语），跟着分页进度一起滑。
        let geometry = stageGeometry(topSafe: topSafe, stageOriginY: stageOriginY, stageHeight: stageHeight)
        if (visibleStage ?? stageMode).ringDistance(to: .canvas) <= 1 {
            Color.clear
                .overlay(alignment: .topLeading) {
                    // BUILD183 #12：和背景用同一个整屏区域、同一个构图中心；主体只压在问候语上，过了标题就渐隐。
                    BojiCanvasSubjectLayer(
                        store: BojiCanvasStore.shared,
                        progress: stageProgress,
                        region: CGSize(width: fullWidth, height: screenHeight),
                        focusAnchorY: (geometry.freeTop + geometry.freeHeight * 0.5) / max(1, screenHeight),
                        fadeStartY: geometry.freeTop + geometry.freeHeight * 0.70,
                        fadeEndY: geometry.freeTop + geometry.freeHeight + 24,
                        active: isHomeActive && scenePhase == .active && (visibleStage ?? stageMode) == .canvas
                    )
                }
                .ignoresSafeArea()
                .opacity(stagePagerReady ? 1 : 0)
                .allowsHitTesting(false)
        }

        // BUILD182 #2：新手手势指引（每个账号各一次）。
        if let step = coachStep {
            Color.clear
                .overlay(alignment: .topLeading) {
                    BojiCoachMarkView(step: step)
                        .background { BojiAnyTapObserver { dismissCoach() } }
                        .position(
                            x: fullWidth / 2,
                            y: step == .stage
                                ? geometry.freeTop + geometry.freeHeight * 0.66
                                : (dockTop > 0 ? dockTop - 58 : geometry.freeTop + geometry.freeHeight + 40)
                        )
                }
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .transition(.opacity)
        }
    }

    /// 舞台区的位置：顶栏下沿到底部抽屉上沿之间（方案 A 移除了中间大字后，把完整空间还给黑胶/照片舞台）。
    private func stageGeometry(topSafe: CGFloat, stageOriginY: CGFloat, stageHeight: CGFloat) -> (freeTop: CGFloat, freeHeight: CGFloat) {
        let freeTop = (heroHeaderBottom > 0 ? heroHeaderBottom : topSafe + 64) + 20
        let measuredBottom = dockTop > 0 ? dockTop - 12 : stageOriginY + stageHeight * 0.64
        return (freeTop, max(160, measuredBottom - freeTop))
    }

    /// 分页里的一页。「我的画面」这一页是挂件 / 占位卡，其余为对应互动舞台。
    @ViewBuilder
    private func stagePage(
        _ mode: BojiStageMode,
        snapshot: BojiHomeStageSnapshot,
        size: CGSize,
        active: Bool,
        canvasGuide: BojiCanvasLayoutGuide
    ) -> some View {
        switch mode {
        case .canvas:
            BojiCanvasStagePage(
                store: BojiCanvasStore.shared,
                snapshot: snapshot,
                palette: theme,
                size: size,
                guide: canvasGuide,
                onOpenTraining: onOpenTraining,
                onEdit: {
                    // BUILD183 #12：编辑预览按整屏比例画，叠首页结构示意，所见即所得。
                    canvasEditorAspect = canvasGuide.aspect
                    canvasEditorGuide = canvasGuide
                    BojiCanvasStore.shared.layoutGuide = canvasGuide
                    canvasDraftImage = nil
                    showCanvasEditor = true
                },
                onPicked: { image in
                    BojiCanvasStore.shared.layoutGuide = canvasGuide
                    canvasDraftImage = image
                    showCanvasEditor = true
                }
            )
        case .vinyl, .locker, .recovery, .fridge:
            BojiHomeStageContent(
                mode: mode,
                snapshot: snapshot,
                palette: theme,
                size: size,
                active: active,
                onOpenTraining: onOpenTraining,
                onOpenRecords: onOpenRecords,
                onOpenBody: onOpenBody,
                onOpenBodyRecords: onOpenBodyRecords,
                onOpenTrainingRecords: onOpenTrainingRecords,
                onOpenTodayReport: onOpenTodayReport,
                onSaveWeight: { kg in
                    _ = store.saveBodyWeight(kg, on: Date())
                },
                onPlanPacks: { showPlanPacks = true },
                onQuickMeal: { onQuickMeal("photo") }
            )
        }
    }

    // 修复问题 5：移除首页右上角头像旁边的彩色 AI 圆圈按钮（底部状态坞已包含 Club AI 实验室入口）
    private var headerBar: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(greeting)
                    .font(.system(size: 17, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
                HStack(spacing: 6) {
                    Text(dateLine)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Button {
                        showCompanion = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: theme.badgeSymbol)
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(theme.accent)
                            Text("第 \(companionDays) 天")
                                .font(.caption2.weight(.semibold))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(theme.accent.opacity(0.16), in: Capsule())
                    }
                    .buttonStyle(.bojiTap)
                    .fixedSize(horizontal: true, vertical: false)
                    .accessibilityLabel("陪伴第 \(companionDays) 天")
                }
                if let festival = themeManager.festival() {
                    Text(festival.greeting)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: 6)
            HStack(spacing: 10) {
                Button(action: onOpenRecords) {
                    HStack(spacing: 2) {
                        Text("看数据")
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .font(.system(size: 13, weight: .medium))
                    .padding(.horizontal, 11)
                    .frame(minHeight: 32)
                    .fixedSize(horizontal: true, vertical: false)
                }
                .clubNativeGlassButton()

                Button(action: onOpenMe) {
                    ClubAvatarView(profile: profile, size: 34)
                }
                .buttonStyle(.bojiTap)
                .accessibilityLabel("我的")
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
    }

    private func stat(_ value: String, _ title: String) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.system(size: 17, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(.primary)
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

private enum BojiHeroLayout {
    /// 画面比例固定 544:870。BUILD170 起可以换成 3 倍重渲染的 1632×2610（handoff/hero3d_hd/），比例完全相同，
    /// 这里和 BojiHeroTracks.json（归一化坐标）都不用改。
    static let videoAspect: CGFloat = 544.0 / 870.0
    static let loopDuration: Double = 6.0
    static let stageWidthMultiplier: CGFloat = 1.01
    static let stageTopBleed: CGFloat = 20
    /// 物体包围盒在画面中的纵向位置（由 BojiHeroTracks.json 的轨迹 + 半径算出：最高的餐盘顶约 5.5%，最低的壶铃底约 91%）。
    static let contentTop: CGFloat = 0.055
    static let contentSpan: CGFloat = 0.855
    /// 最多缩到原尺寸的 68%，再小物体就看不清了。
    static let minimumScale: CGFloat = 0.68
    /// BUILD168 P2-1：true = 用 Assets 里的单件透明图原生合成（清晰、可控）；false = 回到原来的 HEVC 透明视频。
    /// 重新导出高清视频（1206×1929 HEVC with Alpha）后可以改回 false 对比。
    static let useComposedStage = false   // BUILD169：按反馈改回视频
    /// BUILD169：舞台整体再往上提一点（素材顶部本身有透明留白，提上去不会碰到顶栏的字）。
    static let lift: CGFloat = 24

    struct Fit { let width: CGFloat; let height: CGFloat; let originY: CGFloat }

    /// 把物体包围盒放进 [availableTop, availableBottom]（屏幕坐标，含安全区）并垂直居中。
    /// 还没量到布局（0）时退回原来的贴顶摆法。
    static func fittedStage(fullWidth: CGFloat, naturalHeight: CGFloat, availableTop: CGFloat, availableBottom: CGFloat, fallbackOriginY: CGFloat) -> Fit {
        let naturalWidth = naturalHeight * videoAspect
        guard availableTop > 0, availableBottom > availableTop + 120 else {
            return Fit(width: naturalWidth, height: naturalHeight, originY: fallbackOriginY - lift)
        }
        let room = availableBottom - availableTop
        let height = min(naturalHeight, max(naturalHeight * minimumScale, room / contentSpan))
        let width = height * videoAspect
        let contentHeight = height * contentSpan
        let originY = availableTop + (room - contentHeight) * 0.5 - height * contentTop - lift
        return Fit(width: width, height: height, originY: originY)
    }
}

struct BojiStudioRecords: View {
    @Binding var category: String
    var onRecordMeal: (String) -> Void
    var onOpenBody: () -> Void
    /// v18：记录页训练空状态的「去训练」。
    var onStartTraining: (() -> Void)? = nil
    var onSelectedDateChange: ((Date) -> Void)? = nil

    var body: some View {
        BojiRecordsDashboard(
            category: $category,
            onRecordMeal: onRecordMeal,
            onOpenBody: onOpenBody,
            onStartTraining: onStartTraining,
            onSelectedDateChange: onSelectedDateChange
        )
    }
}

/// 设备状态点：只这一小块订阅手表 / 耳机服务。
///
/// 耳机姿态服务在收帧时会发布（25–50Hz），手表遥测约 1Hz。之前首页和「我的」页
/// 用 `@EnvironmentObject` 直接订阅它们，每次发布都会让整页 body 重算——而这两个
/// 页面常驻 TabView 里，等于所有页面的滚动都要陪着一起重算。改成叶子订阅后，
/// 发布再频繁也只重算这一个状态点。
private struct HomeDeviceStatusDots: View {
    @EnvironmentObject private var watchSync: BojiWatchSyncService
    @EnvironmentObject private var airpods: BojiAirPodsMotionService
    var body: some View {
        HStack(spacing: 16) {
            BojiWatchStatusDot(prefix: "Apple Watch  ")
            BojiStatusDot(
                text: "AirPods  " + BojiSenseStatusKit.airpodsText(airpods),
                color: BojiSenseStatusKit.airpodsColor(airpods)
            )
        }
    }
}

/// 「我的」页的穿戴设备摘要：同样只在这一小块订阅。
private struct WearableSummaryDot: View {
    @EnvironmentObject private var watchSync: BojiWatchSyncService
    @EnvironmentObject private var airpods: BojiAirPodsMotionService

    /// BUILD179 #14：原来把两台设备合成「均已连接 / 1/2 已连接 / 待连接」，
    /// 而且手表必须「App 正在前台可通信」才算连上——手表明明配好了，耳机没戴，整行还是「待连接」。
    /// 现在分别说清楚每台设备的状态：手表配对并装好 App 就算已连接；耳机看音频路由。
    /// BUILD184 #2：统一走 `BojiSenseStatusKit.watchState`，和首页、实验室设备卡一致。
    private var watchPart: (text: String, ok: Bool, needsAction: Bool)? {
        switch BojiSenseStatusKit.watchState(watchSync) {
        case .unsupported: return nil
        case .checking: return ("手表检测中", false, false)
        case .unpaired: return ("手表未配对", false, false)
        case .appNotInstalled: return ("手表未装 App", false, true)
        case .ready: return ("手表已就绪", true, false)
        case .live: return ("手表实时连接", true, false)
        }
    }

    private var airpodsPart: (text: String, ok: Bool, needsAction: Bool) {
        if airpods.authorizationDenied || airpods.linkState == .unauthorized { return ("耳机需权限", false, true) }
        if airpods.isMotionHeadphoneConnected || airpods.isStreamingHeadMotion { return ("耳机已连接", true, false) }
        if airpods.isHeadphoneRouteActive && airpods.hasConfirmedNonMotionHeadphone { return ("普通耳机", false, false) }
        if airpods.isHeadphoneRouteActive { return ("耳机已连接", true, false) }
        return ("耳机未连接", false, false)
    }

    private var summary: (text: String, color: Color) {
        let parts = [watchPart, airpodsPart].compactMap { $0 }
        let text: String
        if parts.allSatisfy({ $0.ok }) {
            text = parts.count == 2 ? "手表、耳机均已连接" : (parts.first?.text ?? "已连接")
        } else if parts.allSatisfy({ !$0.ok && !$0.needsAction }) {
            text = "未连接设备"
        } else {
            text = parts.map({ $0.text }).joined(separator: "  ")
        }
        let color: Color
        // BUILD184 #2：手表「未装 App」是橙色；红色只留给耳机权限这类必须去处理的情况。
        if airpodsPart.needsAction { color = BojiColor.actionRed }
        else if parts.contains(where: { $0.needsAction }) { color = .orange }
        else if parts.allSatisfy({ $0.ok }) { color = BojiColor.emerald }
        else if parts.contains(where: { $0.ok }) { color = .orange }
        else { color = BojiColor.textTertiary }
        return (text, color)
    }

    var body: some View {
        BojiStatusDot(text: summary.text, color: summary.color)
    }
}

private enum BojiQuickStatKind: String, Identifiable {
    case height, goal
    var id: String { rawValue }
    var title: String {
        switch self {
        case .height: return "修改身高"
        case .goal: return "修改健身目标"
        }
    }
}

// MARK: - 「我的」页面（修复问题 14 & 15：去掉左上角皇冠按钮，重构为大厂健身 App（Keep / Strava / Apple Fitness）清晰的 3 层信息架构）

struct BojiStudioMe: View {
    var onMeals: () -> Void
    var onAccount: () -> Void
    var onSettings: () -> Void
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var account: AccountService
    @EnvironmentObject private var membership: MembershipService
    @EnvironmentObject private var health: HealthDataService
    // 手表 / 耳机只在 `WearableSummaryDot` 这一小块里订阅（这个 Tab 常驻 TabView，
    // 在这里订阅会让耳机每一帧姿态都带着整页重算）。

    @State private var showIdentityEditor = false
    @State private var showWeightSheet = false
    @AppStorage(BojiExternalWorkouts.autoImportEnabledKey) private var autoImportExternalWorkouts = false
    @State private var showMembership = false
    @State private var mePath: [MeRoute] = []
    /// BUILD194：入口（墙上的奖牌架 / 更衣柜）放大成整页。
    @Namespace private var meZoom194
    @State private var statEditorKind: BojiQuickStatKind?
    @State private var calorieTargetFocus: DietTargetFocus?

    private var profile: MemberProfile { store.state.profile }
    private var displayName: String {
        let trimmed = profile.nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        return (trimmed.isEmpty || trimmed == "薄肌新成员") ? "薄肌成员" : trimmed
    }

    private var companionDays: Int {
        let start = BojiCompanionMilestone.startDate(dayKeys: store.derived.earliestDayKey.map { [$0] } ?? [], accountCreated: account.user?.createdAt) ?? Date()
        return max(1, BojiCompanionMilestone.inclusiveDays(from: start, to: Date()))
    }

    private var nutritionTarget: NutritionTarget {
        store.reportNutritionTarget(on: Date()) ?? NutritionTarget.estimate(profile)
    }

    var body: some View {
        NavigationStack(path: $mePath) {
            // BUILD216 #12：头像与昵称点击直接编辑、身高回归数据栏可点编辑，右上角只保留一枚极简圆形「设置」按钮。
            ZStack(alignment: .top) {
                meTopBar
                    .zIndex(1)
                meListContent
            }
            .background(Color.appBackground.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: MeRoute.self) { route in
                meDestination(for: route)
            }
            .sheet(isPresented: $showIdentityEditor) {
                MemberIdentityEditor()
            }
            .sheet(item: $statEditorKind) { kind in
                BojiQuickProfileStatSheet(kind: kind)
            }
            .sheet(item: $calorieTargetFocus) { focus in
                BojiDietTargetModal(focus: focus)
            }
            .sheet(isPresented: $showWeightSheet) {
                BodyWeightEntrySheet(date: Date())
            }
            // BUILD196 #11：会员页是全屏付费墙（沉浸式头图 + 底部购买栏），不再是半屏弹窗。
            .fullScreenCover(isPresented: $showMembership) {
                MembershipView()
            }
        }
        .tint(BojiColor.inkPrimary)
        // BUILD182 #15：进 / 出二级页给一次选中触感（原来靠行上的点按手势，那个手势会吞掉跳转）。
        .bojiFeedback(.selection, trigger: mePath.count)
    }

    private var meTopBar: some View {
        BojiMeTopBar {
            NavigationLink {
                BojiMoreSettingsHub(onAccount: onAccount, onMeals: onMeals)
                    .clubPushDestination132()
                    .toolbar(.hidden, for: .tabBar)
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(BojiColor.textPrimary)
                    .frame(width: 40, height: 40)
                    .bojiControlGlass(in: Circle(), interactive: true)
                    .contentShape(Circle())
            }
            .buttonStyle(.bojiTap)
            .accessibilityLabel("设置")
        }
    }

    private var meListContent: some View {
        List {
            // 1. 身份区（方案 A）：不放卡片，直接放在页面底色上，居中排版，零分割线。
            //    头像 88 → 昵称 24（点按编辑头像与昵称）→ 训练目标玻璃胶囊 → 三项数据（身高 / 体重 / 今日预算，均可直接点按编辑）。
            meIdentitySection

            // 2. AI 实验室与训练档案（原生 List 分组，无顶部小字）
            Section {
                meClubAIRow
                // #10 ⑥：日报 / 周报的时间与通知一个入口直达（原来要进实验室再找「生成设置」）。
                meLink(.reportSettings, symbol: "doc.text", title: "日报与周报") {
                    BojiReportScheduleSummaryText()
                }
                .clubSettingsRowDivider()
                trainingPreferencesRow
            }

            // 3. 穿戴设备与健康数据
            Section {
                meLink(.wearables, symbol: "applewatch", title: "穿戴设备") {
                    WearableSummaryDot()
                }
                .clubSettingsRowDivider()
                healthRow
            }

            // 4. 偏好与账户管理（通知已统一收归右上角「设置」，避免重复入口）
            Section {
                meLink(.theme, symbol: "rectangle.stack", title: "首页舞台")
                    .clubSettingsRowDivider()
                meLink(.sync, symbol: "icloud", title: "同步") {
                    CloudSyncStatusView(monitor: store.syncStatusMonitor) { status in
                        Text(status.label)
                            .font(.system(size: ListMetrics.trailingFontSize))
                            .foregroundStyle(BojiColor.textSecondary)
                            .lineLimit(1)
                    }
                }
                .clubSettingsRowDivider()
                membershipRow
            }

            Section {
                accountRow
            }
        }
        .clubSettingsListChrome()
        // 系统分隔线粗细由 iOS 决定（3x 屏约 1pt / 3px），代码改不动，
        // 所以整页关掉系统线，改由每一行自己铺 `ListRowHairline`。
        .listRowSeparator(.hidden)
        // 给浮动胶囊让出 56pt：safeAreaInset 只改滚动内容的起点，内容仍然能滚到胶囊下面（iOS 16 起可用）。
        .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: BojiMeTopBar<EmptyView>.height) }
        .bojiMargins(.top, 4)
    }

    private var meIdentitySection: some View {
        Section {
            VStack(spacing: 0) {
                Button {
                    BojiHaptics.tick()
                    showIdentityEditor = true
                } label: {
                    VStack(spacing: 0) {
                        ClubAvatarView(profile: profile, size: 88, ringOpacity: 0.06, ringWidth: 0.5)
                            .shadow(color: .black.opacity(0.08), radius: 11, y: 8)

                        Text(displayName)
                            .font(.system(size: 24, weight: .semibold))
                            .tracking(-0.3)
                            .foregroundStyle(BojiColor.textPrimary)
                            .lineLimit(1)
                            .padding(.top, 14)
                    }
                    .padding(.horizontal, 24)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.bojiTap)
                .accessibilityElement(children: .combine)
                .accessibilityHint("编辑头像与昵称")
                .accessibilityIdentifier("me_identity_edit_button")

                meGoalMenu
                meHeroStatsRow
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 2)
            .padding(.bottom, 8)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        }
    }

    private var meGoalMenu: some View {
        let currentGoal = profile.normalizedGoal
        let shortDirection = goalDirectionShortLabel
        return Menu {
            ForEach(MemberProfile.standardGoals, id: \.self) { item in
                Button {
                    quickSwitchGoal(item)
                } label: {
                    if currentGoal == item {
                        Label(item, systemImage: "checkmark")
                    } else {
                        Text(item)
                    }
                }
            }
            Divider()
            Button {
                BojiHaptics.tick()
                statEditorKind = .goal
            } label: {
                Label("目标说明与设置…", systemImage: "slider.horizontal.3")
            }
        } label: {
            HStack(spacing: 5) {
                Text(currentGoal)
                    .foregroundStyle(BojiColor.textPrimary)
                Rectangle()
                    .fill(BojiColor.outline)
                    .frame(width: 1, height: 10)
                Text(shortDirection)
                    .foregroundStyle(BojiColor.textSecondary)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(BojiColor.textTertiary)
                    .padding(.leading, 1)
            }
            .font(.system(size: 13, weight: .medium))
            .contentTransition(.numericText())
            .lineLimit(1)
            .padding(.horizontal, 13)
            .frame(height: 30)
            .bojiControlGlass(in: Capsule(), interactive: true)
            .contentShape(Capsule())
        }
        .padding(.top, 12)
        .accessibilityLabel("训练目标：\(currentGoal)，\(shortDirection)")
        .accessibilityIdentifier("me_stat_goal")
    }

    private var meHeroStatsRow: some View {
        let heightCm = profile.height
        let currentW = store.effectiveWeightKilograms() ?? profile.weight
        let todayBudget = BojiEnergyLedgerEngine.ledger(store: store, health: health, target: nutritionTarget, date: Date()).budget
        return HStack(alignment: .top, spacing: 0) {
            meHeroStat(
                value: heightCm > 0 ? "\(Int(heightCm.rounded()))" : "—",
                unit: "cm",
                label: "身高"
            ) {
                statEditorKind = .height
            }
            .accessibilityLabel(heightCm > 0 ? "身高 \(Int(heightCm.rounded())) 厘米" : "身高未填写")
            .accessibilityHint("轻点修改身高")
            .accessibilityIdentifier("me_stat_height")

            meHeroStat(
                value: currentW > 0 ? String(format: "%.1f", currentW) : "—",
                unit: "kg",
                label: "体重"
            ) {
                showWeightSheet = true
            }
            .accessibilityIdentifier("me_stat_weight")

            meHeroStat(
                value: Int(todayBudget.rounded()).formatted(),
                unit: "kcal",
                label: "今日预算"
            ) {
                calorieTargetFocus = .calories
            }
            .accessibilityIdentifier("me_stat_budget")
        }
        .padding(.horizontal, 8)
        .padding(.top, 20)
    }

    private var meClubAIRow: some View {
        BojiMeListRow {
            mePath.append(MeRoute.clubAI)
        } label: {
            // 和其他行同一套尺寸（图标 18 / 列宽 24 / 间距 16 / 标题 17 / 行高 52），
            // 只是标题右上角挂一枚 AI 角标。
            HStack(alignment: .center, spacing: ListMetrics.iconTitleSpacing) {
                Image(systemName: "sparkles")
                    .font(.system(size: ListMetrics.iconSize, weight: .medium))
                    .foregroundStyle(BojiColor.textPrimary)
                    .frame(width: ListMetrics.iconColumnWidth, height: ListMetrics.iconColumnWidth)
                    .accessibilityHidden(true)
                HStack(alignment: .top, spacing: 3) {
                    Text("Club AI 实验室")
                        .font(.system(size: ListMetrics.titleFontSize, weight: .regular))
                        .foregroundStyle(BojiColor.textPrimary)
                        .lineLimit(1)
                    MeAIBadge()
                        .offset(y: -5)
                }
                Spacer(minLength: 8)
                BojiDisclosureChevron()
            }
            .frame(minHeight: ListMetrics.rowHeight)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Club AI 实验室")
        }
        // 跳转触感仍由 mePath 变化统一给（见 body 末尾 bojiFeedback）。
        .clubSettingsRowChrome()
        .clubSettingsRowDivider()
    }

    @ViewBuilder
    private func meDestination(for route: MeRoute) -> some View {
        switch route {
        case .clubAI:
            BojiObservationHubView()
                .clubPushDestination132()
                .toolbar(.hidden, for: .tabBar)
        case .planPack:
            BojiPlanPackSheet(date: Date())
                .clubPushDestination132()
                .toolbar(.hidden, for: .tabBar)
        case .reports:
            ReportLibraryView()
                .clubPushDestination132()
                .toolbar(.hidden, for: .tabBar)
        case .reportSettings:
            ClubAIGenerationSettingsView(anchor: .settings)
                .clubPushDestination132()
                .toolbar(.hidden, for: .tabBar)
        case .wearables:
            BojiWearablesHubView()
                .clubPushDestination132()
                .toolbar(.hidden, for: .tabBar)
        case .health:
            HealthConnectionsView(date: Date(), embeddedInNavigation: true)
                .clubPushDestination132()
                .toolbar(.hidden, for: .tabBar)
        case .theme:
            BojiThemeSettingsView()
                .clubPushDestination132()
                .toolbar(.hidden, for: .tabBar)
        case .preferences:
            // BUILD178f #7：「通知」直接进通知页，不再先进「更多设置」再点一次「通知与提醒」。
            NotificationSettingsView()
                .clubPushDestination132()
                .toolbar(.hidden, for: .tabBar)
        case .sync:
            CloudStorageUsageView()
                .clubPushDestination132()
                .toolbar(.hidden, for: .tabBar)
        }
    }

    // MARK: - 「我的」页行与路由
    //
    // 行统一走 `ClubAINavRow`（18pt 图标 / 24pt 图标列 / 17pt 标题，见 `ListMetrics`）。
    // BUILD212e：所有列表行都是 `BojiMeListRow`，按下统一整行铺 6% 墨色（和 iOS 设置页一样），内容不缩放；
    // 跳转行画 `BojiDisclosureChevron`（和系统 chevron 同款），动作行（会员、账户、健康刷新）不画。
    // 缩放 + 变淡的 `.bojiTap` 只留给独立控件：顶栏胶囊、目标胶囊、三项数据、头像。
    // 导航统一走值路由，`navigationDestination` 在 List 上声明一次。

    private enum MeRoute: Hashable {
        case clubAI, planPack, reports, reportSettings, wearables, health, theme, preferences, sync
        // BUILD196（用户反馈）：成长季整个下线，不再有 .growthSeason 路由；俱乐部的 .club 也已删除。
    }

    private func meLink(_ route: MeRoute, symbol: String, title: String) -> some View {
        meLink(route, symbol: symbol, title: title) { EmptyView() }
    }

    private func meLink<Trailing: View>(
        _ route: MeRoute,
        symbol: String,
        title: String,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) -> some View {
        // BUILD212e：不再用 NavigationLink —— 它在 List 里的按下效果是系统深灰，改不了颜色；
        // 换成统一行按钮 + 值路由，按下效果和动作行一致，跳转行为不变（同一个 navigationDestination）。
        BojiMeListRow {
            mePath.append(route)
        } label: {
            ClubAINavRow(symbol: symbol, title: title, showsChevron: true, trailing: trailing)
        }
        // 行高与留白统一走 ListMetrics：去掉 List 默认的内边距，行才是真正的 52pt；
        // 分隔线从文字起点（64）开始，不延伸到卡片边缘。
        .clubSettingsRowChrome()
    }

    /// BUILD216：点击「健康同步」直接进入「健康与运动同步」页，随时查看 Apple 健康运动、一键计入当日训练或配置自动计入。
    private var healthRow: some View {
        BojiMeListRow {
            mePath.append(MeRoute.health)
        } label: {
            ClubAINavRow(symbol: "heart.text.square", title: "健康同步", showsChevron: true) {
                if health.enabled {
                    BojiStatusDot(text: autoImportExternalWorkouts ? "自动计入已开" : "已连接", color: BojiColor.emerald)
                } else {
                    Text("开启授权")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(BojiColor.invertedInk)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .bojiProminentGlass(in: Capsule(), interactive: true)
                }
            }
        }
        .clubSettingsRowChrome()
        .accessibilityHint("进入健康与外部运动导入设置")
    }

    private var membershipRow: some View {
        BojiMeListRow {
            BojiHaptics.tick()
            showMembership = true
        } label: {
            ClubAINavRow(symbol: "seal", title: "订阅", showsChevron: false) {
                Text(membership.hasMemberAccess ? "已开通" : "了解权益")
                    .font(.system(size: ListMetrics.trailingFontSize))
                    .foregroundStyle(BojiColor.textSecondary)
                    .lineLimit(1)
            }
        }
        .clubSettingsRowChrome()
    }

    private var accountRow: some View {
        BojiMeListRow {
            BojiHaptics.tick()
            onAccount()
        } label: {
            ClubAINavRow(symbol: "person.badge.shield.checkmark", title: "账户", showsChevron: false) {
                Text(account.user != nil ? displayName : "未登录")
                    .font(.system(size: ListMetrics.trailingFontSize))
                    .foregroundStyle(BojiColor.textSecondary)
                    .lineLimit(1)
            }
        }
        .clubSettingsRowChrome()
    }

    private var goalDirectionShortLabel: String {
        switch nutritionTarget.direction {
        case .deficit: return "减脂缺口"
        case .surplus: return "增肌盈余"
        case .maintain: return "维持平衡"
        }
    }

    private func quickSwitchGoal(_ newGoal: String) {
        guard profile.normalizedGoal != newGoal else { return }
        var next = store.state.profile
        next.goal = newGoal
        BojiHaptics.selection()
        let ok = withAnimation(.snappy(duration: 0.28)) {
            store.saveProfile(next)
        }
        if ok {
            Task {
                try? await account.saveOnboarding(profile: next, planMode: account.user?.planMode ?? "generate_plan")
            }
        }
    }

    private var trainingPreferencesRow: some View {
        BojiMeListRow {
            BojiHaptics.tick()
            onSettings()
        } label: {
            ClubAINavRow(symbol: "slider.horizontal.3", title: "训练偏好", showsChevron: true) {
                EmptyView()
            }
        }
        .clubSettingsRowChrome()
    }

    /// 方案 A 身份区的数据格：数字 20pt SF Rounded 等宽 + 单位 11pt 浅灰，标签 11.5pt 在下；整格居中。
    /// 有 action 的格子可点（体重 → 称重、预算 → 热量目标），没有的只展示。
    @ViewBuilder
    private func meHeroStat(value: String, unit: String, label: String, action: (() -> Void)? = nil) -> some View {
        let content = VStack(spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value)
                    .font(.system(size: 20, weight: .semibold, design: .rounded).monospacedDigit())
                    .tracking(-0.2)
                    .foregroundStyle(BojiColor.textPrimary)
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(unit)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(BojiColor.textTertiary)
                    .lineLimit(1)
            }
            Text(label)
                .font(.system(size: 11.5))
                .foregroundStyle(BojiColor.textSecondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)

        if let action {
            Button {
                BojiHaptics.tick()
                action()
            } label: {
                content
            }
            .buttonStyle(.bojiTap)
        } else {
            content
        }
    }

    private func meQuickMetricTile(label: String, value: String, unit: String) -> some View {
        // 格子总高就是 52：内容自然高约 35，靠 minHeight 撑到 52，
        // 不再额外加垂直内边距（那会撑到 66）。字号一律不动。
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(BojiColor.textSecondary)
                .lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.system(size: 16, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(BojiColor.textPrimary)
                    .lineLimit(1)
                    // 2×2 后每块宽度足够，靠压缩字号兜底只会让四块肉眼不一致，所以让数值优先占位、单位先让步
                    .layoutPriority(1)
                if !unit.isEmpty {
                    Text(unit)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(BojiColor.textTertiary)
                        .lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: ListMetrics.rowHeight, alignment: .leading)
        .padding(.horizontal, 12)
        // 白色 List 行上再铺 #F2F2F7 等于一块没有边界的灰斑，换成分组卡片底色并补一圈描边才看得出是张可点的卡
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        }
    }
}

/// 方案 A：「我的」页顶栏。只有右上角的玻璃胶囊，没有底色、材质和发丝线——滚动时不会出现一条栏。
/// 状态栏下沿一道 20pt 的淡出，只为了让滚上去的文字不和时间、电量叠在一起；不挡点按。
private struct BojiMeTopBar<Trailing: View>: View {
    static var height: CGFloat { 56 }
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            trailing()
        }
        .frame(height: 40)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background {
            BojiProgressiveTopFade()
                .padding(.bottom, -10)
        }
    }
}

/// 「我的」页列表行：按下时整行（含左右留白、贴合卡片圆角）铺一层 6% 墨色，松手 0.18s 淡出；
/// 内容本身不缩放、不变淡。高亮画在 `listRowBackground` 上，所以首行 / 末行的圆角由系统裁好。
private struct BojiMeListRow<Label: View>: View {
    let action: () -> Void
    @ViewBuilder var label: () -> Label
    @State private var pressed = false

    var body: some View {
        Button(action: action) {
            label()
        }
        .buttonStyle(BojiMeRowPressStyle(pressed: $pressed))
        .listRowBackground(
            BojiColor.cardSurface
                .overlay(Color.primary.opacity(pressed ? 0.06 : 0))
        )
    }
}

private struct BojiMeRowPressStyle: ButtonStyle {
    @Binding var pressed: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .bojiOnChange(of: configuration.isPressed) { _, now in
                // 按下立刻变灰，松手淡出——和系统列表行一样。
                if now { pressed = true }
                else { withAnimation(.easeOut(duration: 0.18)) { pressed = false } }
            }
    }
}

private struct BojiMeSurfaceCellStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Color.primary.opacity(configuration.isPressed ? 0.045 : 0))
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

private struct BojiQuickProfileStatSheet: View {
    let kind: BojiQuickStatKind
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var account: AccountService
    @Environment(\.dismiss) private var dismiss

    @State private var heightCM: Double = 174.0
    @State private var goal: String = "塑形"
    @State private var saving = false
    @State private var errorMessage: String?

    private var hairline: Color { Color(uiColor: .separator) }
    private var hairlineHeight: CGFloat { 1 / UIScreen.main.scale }

    private func goalCaption(_ g: String) -> String {
        switch g {
        case "增肌塑形": return "适度热量盈余，优先提升肌肉量"
        case "减脂瘦身": return "温和热量缺口，减脂同时保留肌肉"
        case "紧致线条": return "均衡摄入与力量训练，塑造紧致体态"
        case "提升力量": return "充足能量与蛋白，支持大重量突破"
        case "养成运动习惯": return "维持热量平衡，建立规律训练节奏"
        default: return "自动匹配每日热量与蛋白预算"
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    switch kind {
                    case .height:
                        BojiCard(padding: BojiDS3.Space.card) {
                            VStack(spacing: 12) {
                                BojiHapticRuler(value: $heightCM, range: 140...220, step: 1, unit: "cm")
                                Text("保存后将同步刷新基础代谢与 BMI。")
                                    .font(.footnote)
                                    .foregroundStyle(BojiColor.textSecondary)
                            }
                        }
                    case .goal:
                        BojiSectionLabel(title: "选择训练与体格方向")
                        BojiCard(padding: 0) {
                            VStack(spacing: 0) {
                                let goals = MemberProfile.standardGoals
                                ForEach(Array(goals.enumerated()), id: \.element) { idx, g in
                                    let on = goal == g
                                    Button {
                                        BojiHaptics.selection()
                                        goal = g
                                    } label: {
                                        HStack(spacing: 12) {
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(g)
                                                    .font(.body.weight(on ? .semibold : .regular))
                                                    .foregroundStyle(BojiColor.textPrimary)
                                                Text(goalCaption(g))
                                                    .font(.footnote)
                                                    .foregroundStyle(BojiColor.textSecondary)
                                                    .lineLimit(1)
                                            }
                                            Spacer(minLength: 8)
                                            if on {
                                                Image(systemName: "checkmark.circle.fill")
                                                    .font(.system(size: 21))
                                                    .foregroundStyle(BojiColor.inkPrimary)
                                            } else {
                                                Image(systemName: "circle")
                                                    .font(.system(size: 21))
                                                    .foregroundStyle(BojiColor.textTertiary.opacity(0.45))
                                            }
                                        }
                                        .padding(.horizontal, 16)
                                        .padding(.vertical, 13)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)

                                    if idx < goals.count - 1 {
                                        Rectangle()
                                            .fill(hairline)
                                            .frame(height: hairlineHeight)
                                            .padding(.leading, 16)
                                    }
                                }
                            }
                        }
                        Text("修改目标后，饮食页、身体页与首页的每日能量预算将同步刷新。")
                            .font(.footnote)
                            .foregroundStyle(BojiColor.textSecondary)
                            .padding(.horizontal, 4)
                    }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(BojiSemantic.danger)
                            .padding(.horizontal, 4)
                    }
                }
                .padding(.horizontal, BojiDS3.Space.page)
                .padding(.top, 12)
                .padding(.bottom, 20)
            }
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle(kind.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                BojiBottomBar(title: saving ? "正在保存…" : "保存并生效", enabled: !saving) {
                    save()
                }
            }
            .onAppear {
                let p = store.state.profile
                heightCM = p.height > 80 ? p.height : 174.0
                goal = p.normalizedGoal
            }
        }
        .presentationDetents(kind == .goal ? [.fraction(0.76), .large] : [.medium])
        .presentationDragIndicator(.visible)
        .bojiSheetBackground(Color.appBackground)
    }

    private func save() {
        saving = true
        errorMessage = nil
        var next = store.state.profile
        switch kind {
        case .height:
            next.height = heightCM.rounded()
        case .goal:
            next.goal = goal
        }
        let ok = store.saveProfile(next)
        if ok {
            BojiHaptics.success()
            saving = false
            dismiss()
            Task {
                try? await account.saveOnboarding(profile: next, planMode: account.user?.planMode ?? "generate_plan")
            }
        } else {
            saving = false
            errorMessage = store.message ?? "未能保存，请稍后重试。"
        }
    }
}

// MARK: - 首页四格健康与目标指标自定义存储与编辑弹层

enum BojiHomeTileKind: String, CaseIterable, Identifiable, Codable {
    case steps
    case activeEnergy
    case sleep
    case distance
    case heartRate
    case protein
    case remainingKcal
    case weight

    var id: String { rawValue }

    var title: String {
        switch self {
        case .steps: return "步数"
        case .activeEnergy: return "活动热量"
        case .sleep: return "睡眠"
        case .distance: return "距离"
        case .heartRate: return "心率"
        case .protein: return "蛋白质"
        case .remainingKcal: return "剩余热量"
        case .weight: return "体重"
        }
    }

    var icon: String {
        switch self {
        case .steps: return "figure.walk"
        case .activeEnergy: return "flame.fill"
        case .sleep: return "moon.fill"
        case .distance: return "figure.run"
        case .heartRate: return "heart.fill"
        case .protein: return "leaf.fill"
        case .remainingKcal: return "fork.knife"
        case .weight: return "scalemass.fill"
        }
    }

    var tint: Color {
        switch self {
        case .steps, .activeEnergy: return Color.orange
        case .sleep: return Color(red: 0.34, green: 0.38, blue: 0.88)
        case .distance, .protein: return BojiColor.emerald
        case .heartRate: return Color(red: 0.92, green: 0.28, blue: 0.38)
        case .remainingKcal: return Color(red: 0.28, green: 0.56, blue: 0.88)
        case .weight: return BojiColor.textPrimary
        }
    }
}

@MainActor
final class BojiHomeTilesStore: ObservableObject {
    static let shared = BojiHomeTilesStore()
    static let defaultTiles: [BojiHomeTileKind] = [.steps, .activeEnergy, .sleep, .distance]
    private let storageKey = "boji.home.customTiles.v1"

    @Published var tiles: [BojiHomeTileKind]

    private init() {
        if let raw = UserDefaults.standard.stringArray(forKey: storageKey) {
            let parsed = raw.compactMap(BojiHomeTileKind.init(rawValue:))
            if parsed.count == 4 {
                self.tiles = parsed
                return
            }
        }
        self.tiles = Self.defaultTiles
    }

    func replace(slot index: Int, with kind: BojiHomeTileKind) {
        guard tiles.indices.contains(index) else { return }
        if let existing = tiles.firstIndex(of: kind) {
            tiles.swapAt(index, existing)
        } else {
            tiles[index] = kind
        }
        persist()
    }

    func swap(_ a: BojiHomeTileKind, with b: BojiHomeTileKind) {
        guard let i = tiles.firstIndex(of: a), let j = tiles.firstIndex(of: b), i != j else { return }
        tiles.swapAt(i, j)
        persist()
    }

    func move(from source: IndexSet, to destination: Int) {
        tiles.move(fromOffsets: source, toOffset: destination)
        persist()
    }

    func reset() {
        tiles = Self.defaultTiles
        persist()
    }

    private func persist() {
        UserDefaults.standard.set(tiles.map(\.rawValue), forKey: storageKey)
    }
}

private struct BojiHomeTilesEditorSheet: View {
    @ObservedObject var tilesStore: BojiHomeTilesStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(Array(tilesStore.tiles.enumerated()), id: \.element.id) { idx, tile in
                        HStack(spacing: 12) {
                            Image(systemName: tile.icon)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(tile.tint)
                                .frame(width: 24)
                            Text(tile.title)
                                .font(.body)
                            Spacer()
                            Menu {
                                ForEach(BojiHomeTileKind.allCases) { candidate in
                                    Button {
                                        BojiHaptics.selection()
                                        tilesStore.replace(slot: idx, with: candidate)
                                    } label: {
                                        HStack {
                                            Text(candidate.title)
                                            if candidate == tile {
                                                Image(systemName: "checkmark")
                                            }
                                        }
                                    }
                                }
                            } label: {
                                Text("替换")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(BojiColor.textSecondary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(BojiColor.subtleSurface, in: Capsule())
                            }
                        }
                    }
                    .onMove { source, destination in
                        BojiHaptics.selection()
                        tilesStore.move(from: source, to: destination)
                    }
                } header: {
                    Text("已展示的 4 项指标（可拖动排序）")
                } footer: {
                    Text("在首页也可以直接长按任意指标卡片，快速替换或拖拽交换位置。")
                }

                Section {
                    Button("恢复默认 4 项指标", role: .destructive) {
                        BojiHaptics.selection()
                        tilesStore.reset()
                    }
                }
            }
            .listStyle(.insetGrouped)
            .environment(\.editMode, .constant(.active))
            .navigationTitle("自定义首页卡片")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - 底部坞展开高度的逐帧读取器

/// 只把「底部坞展开高度」这一个逐帧变化的值隔离在一个很小的视图里。
/// `BojiSpringDriver` 每帧都会发出新的 `value`，如果谁在首页 body 里直接读它，
/// 整个首页（hero 视频、时间轴、各 sheet）都会跟着每帧重算，拖动立刻掉帧。
private struct BojiDockExpandReader<Content: View>: View {
    @ObservedObject var spring: BojiSpringDriver
    let maxExpandHeight: CGFloat
    @ViewBuilder var content: Content

    var body: some View {
        let h = max(0, spring.value)
        if h > 0.5 {
            content
                .padding(.top, 2)
                .padding(.bottom, 2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(height: h, alignment: .top)
                .opacity(min(1, Double(h / max(1, maxExpandHeight * 0.38))))
                .clipped()
        }
    }
}

/// BUILD170：「我的」列表里 Club AI 实验室的 AI 角标，和首页卡片下方那枚同一个样式。
private struct MeAIBadge: View {
    var body: some View {
        Text("AI")
            .font(.system(size: 9, weight: .bold, design: .rounded))
            .foregroundStyle(BojiColor.textSecondary)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(BojiColor.cardSurface, in: Capsule())
            .overlay {
                Capsule().stroke(BojiColor.outline, lineWidth: 0.6)
            }
    }
}

/// BUILD170：训练分段胶囊——一组一格，做完的填满。组数太多时合并成最多 20 格。
struct BojiSegmentStrip: View {
    let done: Int
    let total: Int
    let tint: Color

    var body: some View {
        let cells = max(1, min(20, total))
        let filled = total > 0 ? Int((Double(done) / Double(total) * Double(cells)).rounded(.down)) : 0
        HStack(spacing: 2) {
            ForEach(0..<cells, id: \.self) { index in
                Capsule()
                    .fill(total > 0 && index < filled ? tint : Color.primary.opacity(0.10))
            }
        }
        .frame(height: 5)
        .animation(.snappy, value: filled)
        .accessibilityHidden(true)
    }
}

/// BUILD170：饮食刻度条——浅色带是目标区间，圆点是今天吃到哪。
struct BojiRangeScale: View {
    let value: Double
    let low: Double
    let high: Double
    let tint: Color

    var body: some View {
        GeometryReader { geo in
            let scaleMax = max(1, max(high, value) * 1.18)
            let x: (Double) -> CGFloat = { CGFloat(min(1, max(0, $0 / scaleMax))) * geo.size.width }
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08)).frame(height: 3)
                if low > 0, high > low {
                    Capsule()
                        .fill(tint.opacity(0.35))
                        .frame(width: max(4, x(high) - x(low)), height: 5)
                        .offset(x: x(low))
                }
                if value > 0 {
                    Circle()
                        .fill(tint)
                        .overlay(Circle().stroke(BojiColor.cardSurface, lineWidth: 1.5))
                        .frame(width: 9, height: 9)
                        .offset(x: x(value) - 4.5)
                }
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: 9)
        .accessibilityHidden(true)
    }
}

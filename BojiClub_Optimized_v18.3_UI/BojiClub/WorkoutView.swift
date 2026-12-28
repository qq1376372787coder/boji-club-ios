import SwiftUI
import UIKit

/// 底部操作栏「完成本组」的一次性请求：指定要完成的那一组，由所属的动作卡消费。
struct WorkoutCompleteRequest: Equatable {
    let id = UUID()
    let exerciseID: UUID
    let setID: UUID
}

struct WorkoutView: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var notifications: AppNotificationService
    // #9：手表心率 / 健康数据会频繁发布，用 @EnvironmentObject 会让整页（全部动作卡）跟着重算，滑动掉帧。
    // 改为不订阅的引用；需要实时显示心率的地方用下面的小视图单独订阅。
    @Environment(\.bojiBackgroundServices) private var services
    private var watchSyncRef: BojiWatchSyncService? { services.watchSync }
    @State private var liveHeartRate = 0
    @Environment(\.scenePhase) private var scenePhase
    /// BUILD169：休息开始时的心率（≈ 这一组结束时的峰值），用来判断心率是否已回落。
    @State private var restStartHeartRate = 0
    @State private var heartRateRecoveredNotified = false
    @AppStorage("training.rest.seconds") private var restSeconds = 60
    @AppStorage("training.rest.alerts") private var restAlerts = true
    @AppStorage("training.rest.smartEnabled") private var smartRestEnabled = true
    @AppStorage("training.rest.preAlertSeconds") private var restPreAlertSeconds = 29
    /// v13 #1：记录组数页屏幕常亮开关（默认关闭），仅在训练进行中且处于前台时生效。
    @AppStorage("training.keepScreenAwake") private var keepScreenAwake = false
    @State private var didDisableIdleTimer = false
    /// v13 #2：区分「来自手表/灵动岛的被动刷新」与「手机端主动操作」，避免把刚收到的同步再回弹给手表。
    @State private var suppressWatchRestPush = false
    /// v13 #6：追踪当前这段休息的开始时刻与锚定组，用于落盘每组实测休息时长。
    @State private var restStartedAt: Date? = nil
    @State private var restAnchor: (exerciseID: UUID, setID: UUID)? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismissWorkout
    @ObservedObject private var pauseService = WorkoutPauseService.shared
    @Binding var selectedDate: Date
    var focused = true
    var initialRestEnd: Date? = nil
    var restChanged: ((Date?) -> Void)? = nil
    var onWorkoutFinished: ((WorkoutCompletionSnapshot) -> Void)? = nil
    var collapseSymbol: String = "chevron.left"
    var onCollapse: (() -> Void)? = nil
    @State private var expandedExerciseIDs: Set<UUID> = []
    /// 动作库里勾选的动作，点“添加”时一次性加入。
    @State private var librarySelection: [LibraryExercise] = []
    @State private var showPlan = false
    @State private var showMyPlans = false
    @State private var showAdvance = false
    @State private var showLibrary = false
    @State private var showAddCardio = false
    @State private var showRunLaunch = false
    @State private var showWorkoutPackPicker = false
    @State private var keyboardVisible = false
    /// BUILD182 #7：键盘收起后，列表底部先保留一段等高的空白再平滑缩回。
    /// 否则键盘一收，滚动区域突然变高、内容被夹回到底部，整页往下「掉」一下。
    @State private var keyboardReserve: CGFloat = 0
    @State private var keyboardReserveTask: Task<Void, Never>?
    @State private var showSavePack = false
    @State private var showReorder = false
    /// 拖拽排序的落点卡片。只用于高亮「放到这里」，离开目标或松手就清空，
    /// 不记录被拖起的动作：`draggable` 没有结束回调，存下来就会留下永远半透明的卡片。
    @State private var dropTargetExerciseID: UUID?
    @State private var packName = ""
    @State private var packTag = "胸"
    @State private var restEnd: Date?
    @State private var restPausedRemaining: TimeInterval?
    @State private var restOwnerID: Int?
    @State private var restDateKey = ""
    @State private var shareDraft: ShareDraft?
    @State private var saveFeedback = 0
    @State private var planFeedback = 0
    @State private var completion: WorkoutCompletionSnapshot?
    @State private var confirmFinish = false
    @State private var confirmDiscard = false
    @State private var finishReviewOwner: Int?
    @State private var finishReviewSession: UUID?
    @State private var finishReviewDurationMinutes: Int? = nil
    /// v27：点击「结束」打开确认页的瞬间冻结结束时刻，确保确认页与完成页用时精确到秒完全一致。
    @State private var finishReviewEndedAt: Date?
    @State private var restFeedback = 0
    @State private var actionError: String?
    @State private var completeRequest: WorkoutCompleteRequest?
    @StateObject private var restSnapX = BojiSpringDriver(initialValue: 0, response: 0.36, dampingRatio: 0.76)

    // MARK: BUILD186：自带键盘 + 休息台
    /// 组表格子和底部键盘共用的输入状态。这一页不再弹系统键盘。
    @StateObject private var keypad = WorkoutKeypadModel()
    @AppStorage("training.keypad.weightStep") private var keypadWeightStep = 2.5
    /// 列表底部给操作台留的空白：变高立即生效，变矮延后再平滑收回（收回太快，滚在底部时整页会往下掉一下）。
    @State private var consoleReserve: CGFloat = 0
    @State private var consoleReserveTask: Task<Void, Never>?
    /// 这一段休息一共多少秒（休息台的进度环用；±15 / +30 时跟着改）。
    @State private var restPlannedSeconds = 60
    /// 本次智能组间休息的一行依据、心率顺延次数与是否手动点过 +30/-15。
    @State private var activeRestReason: String? = nil
    @State private var restHeartAutoExtendCount = 0
    @State private var restManuallyAdjusted = false
    /// 上次训练同动作的各组（「上次」列、提示值、「同上次」）。
    @State private var lastTimeSets: [UUID: [TrainingSet]] = [:]
    /// BUILD219：左负一页（音乐） / 主页（记录组数） / 右负一页（本场实时仪表盘）
    @State private var activePage: WorkoutPage219 = .sets
    @State private var scrolledPage: WorkoutPage219? = nil
    @State private var pagerReady = false
    @State private var showTitleEditor = false
    @State private var titleDraft = ""
    @State private var jumpToExerciseID: UUID? = nil

    /// 已与训练包预览合二为一：进入训练页直接开始计时并展示组数登记
    private var isPreWorkoutPreview: Bool { false }
    private func toggleLibrarySelection(_ item: LibraryExercise) {
        if let index = librarySelection.firstIndex(where: { $0.id == item.id }) {
            librarySelection.remove(at: index)
        } else {
            librarySelection.append(item)
        }
        BojiHaptics.light()
    }

    private func commitLibrarySelection() {
        guard !librarySelection.isEmpty else { showLibrary = false; return }
        if store.addExercises(librarySelection, on: selectedDate) {
            librarySelection = []
            showLibrary = false
            // 空白自由开练首次添加动作时，立即开启本场计时与手表心率监测，不必等到勾完第 1 组。
            if !isFuture && !hasFinished && log.workoutStartedAt == nil && Calendar.current.isDateInToday(selectedDate) {
                _ = store.beginWorkout(on: selectedDate)
                if let sid = store.log(for: selectedDate).activeWorkoutSessionID {
                    BojiWorkoutLocationCapture.shared.captureIfAuthorized(for: sid)
                }
                updateActivity()
            }
            watchSyncRef?.syncPlan(from: store, on: selectedDate)
        } else {
            actionError = store.takeMessage(fallback: "添加失败，请重试。")
        }
    }

    /// 先收起键盘再执行（键盘没开就立即执行）。用于所有会弹出 sheet / 对话框的按钮。
    private func afterKeyboard(_ action: @escaping () -> Void) {
        guard keyboardVisible else { action(); return }
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) { action() }
    }

    private func finishWorkout(endedAt: Date? = nil, customDurationMinutes: Int? = nil) {
        let showCompletion = !hasFinished
        guard let owner = store.editingAccountID else {
            actionError = "登录状态已变化，请在当前账号重新打开训练。"
            return
        }
        persistElapsedRestIfNeeded(now: endedAt ?? Date())
        let saveTime = endedAt ?? Date()
        guard store.saveWorkout(on: selectedDate, now: saveTime, customDurationMinutes: customDurationMinutes) else {
            actionError = store.takeMessage(fallback: "训练未能保存。原记录保留，请检查存储空间后重试。")
            return
        }
        TrainingActivityService.shared.end(); restEnd = nil; restPausedRemaining = nil
        BojiRestAlertEngine.shared.stop()
        releaseIdleTimerIfOwned()
        // BUILD181 #3：刚结束训练会直接换成完成页，不再在训练页上弹「本次训练记录已确认」（那一下正好露在用户眼前）。
        // 已结束后再改数据点「保存」仍然提示。
        if !showCompletion { saveFeedback &+= 1 }
        // 明确通知手表本次训练已结束：手表据此退出记组界面并结束自己的健康会话。
        watchSyncRef?.syncPlan(from: store, on: selectedDate)
        if showCompletion {
            let saved = store.log(for: selectedDate)
            let snapshot = WorkoutCompletionSnapshot(ownerID: owner, date: selectedDate, sessionID: saved.activeWorkoutSessionID)
            if let onWorkoutFinished {
                onWorkoutFinished(snapshot)
            } else {
                completion = snapshot
            }
        }
    }

    /// v13 #1：按开关与页面生命周期安全托管屏幕常亮；不误关室内有氧或跑步驾驶舱持有的常亮。
    private func syncIdleTimer() {
        let shouldStayAwake = keepScreenAwake && !isFuture && !hasFinished && scenePhase == .active
        if shouldStayAwake {
            if !didDisableIdleTimer {
                UIApplication.shared.isIdleTimerDisabled = true
                didDisableIdleTimer = true
            }
        } else {
            releaseIdleTimerIfOwned()
        }
    }

    private func releaseIdleTimerIfOwned() {
        guard didDisableIdleTimer else { return }
        didDisableIdleTimer = false
        let otherCockpitActive = BojiCardioEngine.shared.isPresentingCockpit || BojiRunEngine.shared.isPresentingCockpit
        if !otherCockpitActive {
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    /// v13 #6：将正在计时的这段休息实际持续秒数写回对应组，供完成页计算「做组 vs 休息」与每动作平均休息。
    private func persistElapsedRestIfNeeded(now: Date = Date()) {
        guard let started = restStartedAt, let anchor = restAnchor else {
            restStartedAt = nil
            restAnchor = nil
            return
        }
        let elapsed = Int(now.timeIntervalSince(started).rounded())
        restStartedAt = nil
        restAnchor = nil
        if elapsed >= 5 {
            store.recordSetActualRest(elapsed, exerciseID: anchor.exerciseID, setID: anchor.setID, on: selectedDate)
        }
    }

    /// v13 #4：查找本场同一动作中「位于 index 之前最近完成的参考组」（正式组跳过热身组，避免 20kg 热身覆盖正式重量）。
    private func previousCompletedInSession(for exercise: Exercise, before index: Int, target: TrainingSet) -> TrainingSet? {
        let prefix = exercise.sets.prefix(index).filter {
            $0.validCompletion && ($0.durationSeconds == nil) == (target.durationSeconds == nil)
        }
        if target.setKind != .warmup, let working = prefix.last(where: { $0.setKind != .warmup }) {
            return working
        }
        return prefix.last
    }
    private var hasFinished: Bool { log.workoutEndedAt != nil || log.workoutSavedAt != nil }
    /// 已结束、但一组都没完成的场次。「保存」按钮在 0 组时是禁用的，所以必须给这种场次留一个舍弃出口。
    private var isEmptyEndedWorkout: Bool { hasFinished && log.completedSets == 0 }
    private var log: DayLog { store.log(for: selectedDate).trainingLog }

    // MARK: - 智能组间休息（跟着当前该练的那个动作走）
    private var restBaseSeconds: Int { restSeconds > 0 ? restSeconds : 60 }
    private var smartRestTargetExercise: Exercise? {
        log.exercises.first { !$0.isCardioExercise && $0.sets.contains { !$0.validCompletion } }
            ?? log.exercises.first { !$0.isCardioExercise }
            ?? log.exercises.first
    }
    private func nextExerciseAfter(_ exercise: Exercise) -> Exercise? {
        let strength = log.exercises.filter { !$0.isCardioExercise }
        guard let idx = strength.firstIndex(where: { $0.id == exercise.id }), idx + 1 < strength.count else { return nil }
        return strength[idx + 1]
    }
    private var smartRestCurrentDetail: BojiSmartRest.Suggestion {
        guard let ex = smartRestTargetExercise else {
            return BojiSmartRest.Suggestion(seconds: restBaseSeconds, reasons: ["按默认休息"], shortReason: "默认休息")
        }
        return store.smartRestDetail(
            for: ex,
            plannedRest: ex.restSeconds ?? restBaseSeconds,
            nextExercise: nextExerciseAfter(ex),
            liveHeartRateBPM: liveHeartRate,
            sessionCompletedSets: log.completedSets
        )
    }
    private var smartRestSuggestionSeconds: Int {
        smartRestCurrentDetail.seconds
    }
    /// 真正用在计时器上的秒数。
    private var effectiveRestSeconds: Int {
        smartRestEnabled ? smartRestSuggestionSeconds : restBaseSeconds
    }
    private var smartRestHint: String {
        let detail = smartRestCurrentDetail
        return detail.shortReason.isEmpty ? "按动作强度与恢复自动调整" : detail.shortReason
    }

    private var day: DayLog { store.log(for: selectedDate) }
    private var isFuture: Bool { ClubDates.isFuture(selectedDate) }
    private var isPlannedRestDay: Bool {
        let key = ClubDates.key(selectedDate)
        guard log.exercises.isEmpty, let cycle = day.planCycle,
              cycle.dates.contains(key) else { return false }
        return !cycle.plannedDates.contains(key)
    }

    var body: some View {
        // BUILD181 #3：没有上层接管（我的计划 / 历史训练等入口）时，完成页原来是训练页自己再弹一个全屏页：
        // 结束确认面板还在往下收，系统只能等它收完再弹，中间露出一下训练页（按钮变「保存」、底栏消失、弹「已确认」提示）。
        // 现在直接在原位把内容换成完成页；完成页的「×」收起整个训练，「继续本场训练」换回训练页。
        if let snapshot = completion, onWorkoutFinished == nil {
            ClubWorkoutSummaryView(
                date: snapshot.date,
                sessionID: snapshot.sessionID ?? day.activeWorkoutSessionID ?? UUID(),
                isFreshFinish: true,
                onEditWorkout: { completion = nil },
                onCloseWorkout: {
                    completion = nil
                    dismissWorkout()
                }
            )
        } else {
            restTaskWorkout
                .alert("操作未完成", isPresented: Binding(get: { actionError != nil }, set: { if !$0 { actionError = nil } })) {
                    Button("知道了") { actionError = nil }
                } message: {
                    Text(actionError ?? "请稍后再试。")
                }
        }
    }

    private static let floatingTopBarSpacerHeight: CGFloat = 56

    private var workoutContent: some View {
        // BUILD219：与记录页完全同源架构——彻底隐藏系统导航栏，用全屏 ZStack(alignment: .top) + 纯 SwiftUI 悬浮顶栏
        // 叠加 BojiProgressiveTopFade 渐进毛玻璃，卡片上滑自然穿过顶栏与状态栏背后，彻底消除实心栏与水平硬切线。
        ZStack(alignment: .top) {
            if !isFuture && !isPreWorkoutPreview {
                workoutHorizontalPager
            } else {
                workoutSetsScrollContent
            }

            if !confirmFinish {
                workoutFloatingTopBar
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 16)
                    .frame(maxWidth: .infinity)
                    .background {
                        BojiProgressiveTopFade()
                            .padding(.bottom, -12)
                    }
                    .zIndex(2)
            }
        }
        .bojiOnChange(of: consoleHeight) { _, height in updateConsoleReserve(height) }
        .onAppear { updateConsoleReserve(consoleHeight) }
        // BUILD179 #6：离开训练页时一定收起键盘，避免工具条残留到别的页面。
        .onDisappear {
            releaseIdleTimerIfOwned()
            keypad.persistIfEdited(store: store, date: selectedDate, plan: isFuture)
            keypad.close()
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
    }

    /// 纯 SwiftUI 悬浮顶栏：左「收起/返回 + BOJI Q1.0 自动感应发光胶囊」 / 中「计时 + 场次切换」 / 右「完成 + 更多」。
    private var workoutFloatingTopBar: some View {
        ZStack {
            // 中间：绝对居中计时器与多场次切换
            Group {
                if !isFuture && !isPreWorkoutPreview {
                    VStack(spacing: 0) {
                        TrainingElapsedLabel(date: selectedDate)
                        if let sessions = day.workoutSessions, sessions.count > 1 {
                            Menu {
                                ForEach(Array(sessions.enumerated()), id: \.element.id) { index, session in
                                    Button {
                                        _ = store.selectWorkoutSession(session.id, on: selectedDate)
                                    } label: {
                                        HStack {
                                            Text("第 \(index + 1) 场（\(session.savedAt == nil ? "待确认" : "已确认")）")
                                            if session.id == day.activeWorkoutSessionID {
                                                Image(systemName: "checkmark")
                                            }
                                        }
                                    }
                                }
                                if let id = day.activeWorkoutSessionID, EmptyWorkoutSessionRules.canRemove(id, from: day) {
                                    Divider()
                                    Button("删除这次空白训练", role: .destructive) {
                                        _ = store.removeEmptyWorkoutSession(id, on: selectedDate)
                                    }
                                }
                            } label: {
                                HStack(spacing: 3) {
                                    let currentIndex = (sessions.firstIndex(where: { $0.id == day.activeWorkoutSessionID }) ?? 0) + 1
                                    Text("第 \(currentIndex) 场")
                                    Image(systemName: "chevron.down")
                                }
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(BojiColor.textSecondary)
                            }
                        }
                    }
                } else {
                    Text(isFuture ? "当天安排" : "训前准备")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                }
            }

            // 左右两翼：原生 Liquid Glass 控件簇
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Button {
                        BojiHaptics.tick()
                        if let onCollapse {
                            onCollapse()
                        } else {
                            dismissWorkout()
                        }
                    } label: {
                        Image(systemName: collapseSymbol)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                            .frame(width: 36, height: 36)
                            .bojiLiquidGlass(in: Circle(), interactive: true)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.bojiTap)
                    .accessibilityLabel(collapseSymbol == "chevron.down" ? "收起" : "返回")
                    .accessibilityIdentifier("v2-workout-collapse")

                    if !isFuture && !isPreWorkoutPreview && !hasFinished, let watchSync = watchSyncRef {
                        WorkoutWatchAutoDetectCapsule219(watchSync: watchSync) {
                            watchSync.syncPlan(from: store, on: selectedDate)
                        }
                    }
                }

                Spacer(minLength: 8)

                HStack(spacing: 6) {
                    if !isFuture && !log.exercises.isEmpty {
                        let canFinish = log.completedSets > 0
                        Button {
                            keypad.persistIfEdited(store: store, date: selectedDate, plan: isFuture)
                            keypad.close()
                            afterKeyboard {
                                if hasFinished {
                                    finishWorkout()
                                } else {
                                    BojiHaptics.selection()
                                    finishReviewOwner = store.editingAccountID
                                    finishReviewSession = day.activeWorkoutSessionID
                                    finishReviewEndedAt = Date()
                                    confirmFinish = true
                                }
                            }
                        } label: {
                            Text(hasFinished ? "保存" : "完成")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(canFinish ? BojiColor.invertedInk : BojiColor.textTertiary)
                                .padding(.horizontal, 14)
                                .frame(height: 36)
                                .background {
                                    if canFinish {
                                        Capsule().fill(BojiColor.textPrimary)
                                    } else {
                                        Color.clear.bojiLiquidGlass(in: Capsule(), interactive: false)
                                    }
                                }
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.bojiTap)
                        .disabled(!canFinish)
                        .accessibilityLabel(hasFinished ? "保存训练修改" : "结束并保存本次训练")
                    }

                    workoutMoreMenu
                }
            }
        }
        .frame(height: 38)
    }

    @ViewBuilder
    private var workoutHorizontalPager: some View {
        if #available(iOS 17.0, *) {
            // 与记录页同源：ForEach + bojiRelativeFrame(.horizontal) + bojiScrollTargets() + 水平居中锚点，
            // 纵向滚动区完整延展至顶栏与状态栏背后，零硬切边、零 GeometryReader 偏移抖动。
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(WorkoutPage219.allCases, id: \.self) { page in
                        Group {
                            switch page {
                            case .music:
                                WorkoutMusicPage219(sessionID: day.activeWorkoutSessionID, topInset: Self.floatingTopBarSpacerHeight)
                            case .sets:
                                workoutSetsScrollContent
                            case .stats:
                                WorkoutStatsPage219(
                                    exercises: log.exercises,
                                    session: day.workoutSessions?.first(where: { $0.id == day.activeWorkoutSessionID }),
                                    fallbackStart: log.workoutStartedAt ?? day.workoutStartedAt,
                                    bodyKG: store.effectiveWeightKilograms(for: selectedDate) ?? store.state.profile.weight,
                                    watchSync: watchSyncRef,
                                    topInset: Self.floatingTopBarSpacerHeight,
                                    onJumpToExercise: { exID in
                                        expandedExerciseIDs.insert(exID)
                                        withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86)) {
                                            activePage = .sets
                                            scrolledPage = .sets
                                        }
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
                                            jumpToExerciseID = exID
                                        }
                                    }
                                )
                            }
                        }
                        .bojiRelativeFrame(.horizontal)
                        .id(page)
                    }
                }
                .bojiScrollTargets()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $scrolledPage)
            .defaultScrollAnchor(UnitPoint(x: 0.5, y: 0.0))
            .scrollIndicators(.hidden)
            .scrollDisabled(keypad.isOpen)
            .onAppear {
                if !pagerReady {
                    var plain = Transaction(); plain.disablesAnimations = true
                    withTransaction(plain) { scrolledPage = activePage }
                }
            }
            .task {
                if scrolledPage != activePage {
                    var plain = Transaction(); plain.disablesAnimations = true
                    withTransaction(plain) { scrolledPage = activePage }
                }
                pagerReady = true
            }
            .bojiOnChange(of: scrolledPage) { _, next in
                guard pagerReady, let next else { return }
                if activePage != next { activePage = next }
            }
            .bojiOnChange(of: keypad.isOpen) { _, open in
                if open && activePage != .sets {
                    activePage = .sets
                    scrolledPage = .sets
                }
            }
        } else {
            TabView(selection: $activePage) {
                WorkoutMusicPage219(sessionID: day.activeWorkoutSessionID, topInset: Self.floatingTopBarSpacerHeight)
                    .tag(WorkoutPage219.music)

                workoutSetsScrollContent
                    .tag(WorkoutPage219.sets)

                WorkoutStatsPage219(
                    exercises: log.exercises,
                    session: day.workoutSessions?.first(where: { $0.id == day.activeWorkoutSessionID }),
                    fallbackStart: log.workoutStartedAt ?? day.workoutStartedAt,
                    bodyKG: store.effectiveWeightKilograms(for: selectedDate) ?? store.state.profile.weight,
                    watchSync: watchSyncRef,
                    topInset: Self.floatingTopBarSpacerHeight,
                    onJumpToExercise: { exID in
                        expandedExerciseIDs.insert(exID)
                        withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86)) {
                            activePage = .sets
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
                            jumpToExerciseID = exID
                        }
                    }
                )
                .tag(WorkoutPage219.stats)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .scrollDisabled(keypad.isOpen)
            .bojiOnChange(of: keypad.isOpen) { _, open in
                if open && activePage != .sets { activePage = .sets }
            }
        }
    }

    private var workoutSetsScrollContent: some View {
        ScrollViewReader { proxy in
        ScrollView {
            // BUILD179 #6：原来外层、内层都是 LazyVStack。每保存一组，store 一变所有动作卡重算，
            // LazyVStack 会按「估算高度」重新排一次，滚动位置被修正 → 卡片上下抖一下。
            // 一天的动作最多十几个，用普通 VStack 高度是确定的，保存一组不会再跳。
            VStack(spacing: 18) {
                Color.clear.frame(height: Self.floatingTopBarSpacerHeight).accessibilityHidden(true)
                Text(ClubDates.label(selectedDate, format: "M月d日 EEEE"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                trainingContent
                // 为底部悬浮操作台（三胶囊 / 休息条 / 键盘 / 保存计划）预留高度。
                // 变高立即生效，变矮延后平滑收回：列表从上往下排，底部留白变化不会推动上面的卡片。
                if !log.exercises.isEmpty || !isFuture {
                    Color.clear.frame(height: max(isFuture ? 156 : WorkoutFloatingDock219.dockReserveHeight + 48, consoleReserve)).accessibilityHidden(true)
                }
            }
            .padding(.horizontal, ClubUI.pageInset)
            .padding(.top, 4)
            .padding(.bottom, ClubUI.pageInset)
        }
        .bojiWorkoutIndicatorTopInset(Self.floatingTopBarSpacerHeight)
        .scrollDismissesKeyboard(.interactively)
        // 打开键盘时，把正在填的那一组滚到操作台上方。
        .bojiOnChange(of: keypad.target?.setID) { _, id in
            guard let id else { return }
            DispatchQueue.main.async {
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) {
                    proxy.scrollTo("set-row-\(id)", anchor: UnitPoint(x: 0.5, y: 0.3))
                }
            }
        }
        .bojiOnChange(of: jumpToExerciseID) { _, exID in
            guard let exID else { return }
            DispatchQueue.main.async {
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.34)) {
                    // 停在悬浮顶栏下方（y = 0.12），避免动作卡标题被 56pt 悬浮顶栏遮挡
                    proxy.scrollTo("exercise-card-\(exID)", anchor: UnitPoint(x: 0.5, y: 0.12))
                }
                jumpToExerciseID = nil
            }
        }
        }
    }

    /// 底部操作台此刻的高度（不含底部安全区）。
    private var consoleHeight: CGFloat {
        guard !log.exercises.isEmpty else { return isFuture ? 0 : 108 }
        if keypad.isOpen { return WorkoutConsole185.keypadHeight + (resting ? WorkoutConsole185.restStripHeight : 0) + 42 }
        return WorkoutFloatingDock219.dockReserveHeight + 48
    }

    private var resting: Bool { !isFuture && !hasFinished && (restEnd != nil || restPausedRemaining != nil) }

    private func updateConsoleReserve(_ height: CGFloat) {
        consoleReserveTask?.cancel()
        if height >= consoleReserve {
            var plain = Transaction(); plain.disablesAnimations = true
            withTransaction(plain) { consoleReserve = height }
        } else {
            consoleReserveTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(450))
                guard !Task.isCancelled else { return }
                withAnimation(.smooth(duration: 0.35)) { consoleReserve = height }
            }
        }
    }

    private var presentedWorkout: some View {
        workoutContent
        .background { ClubBackground() }
        .navigationTitle(isFuture ? "当天安排" : (isPreWorkoutPreview ? "训前准备" : navBarTitle))
        .onAppear {
            restOwnerID = store.editingAccountID; restDateKey = ClubDates.key(selectedDate)
            if !isFuture && !hasFinished && !log.exercises.isEmpty && log.workoutStartedAt == nil && Calendar.current.isDateInToday(selectedDate) {
                _ = store.beginWorkout(on: selectedDate)
                if let sid = store.log(for: selectedDate).activeWorkoutSessionID {
                    BojiWorkoutLocationCapture.shared.captureIfAuthorized(for: sid)
                }
                updateActivity()
            }
            if expandedExerciseIDs.isEmpty, let first = log.exercises.first(where: { $0.sets.contains { !$0.validCompletion } }) ?? log.exercises.first {
                expandedExerciseIDs = [first.id]
            }
            if let owner = store.editingAccountID {
                pauseService.load(owner: owner, date: selectedDate, sessionID: day.activeWorkoutSessionID)
                restEnd = ClubRestStorage.deadline(owner: owner, date: selectedDate, sessionID: day.activeWorkoutSessionID, unfinished: !hasFinished)
                restPausedRemaining = ClubRestStorage.pausedRemaining(owner: owner, date: selectedDate, sessionID: day.activeWorkoutSessionID, unfinished: !hasFinished)
            }
            if restEnd == nil, restPausedRemaining == nil, let end = initialRestEnd, end > Date(), !hasFinished { restEnd = end }
            if let end = restEnd {
                restPlannedSeconds = max(restPlannedSeconds, Int(end.timeIntervalSinceNow.rounded()))
                BojiRestAlertEngine.shared.sync(deadline: end, plannedSeconds: restPlannedSeconds, alertsEnabled: restAlerts)
            }
            syncIdleTimer()
            watchSyncRef?.syncPlan(from: store, on: selectedDate)
            refreshLastTimeSets()
        }
        .bojiOnChange(of: log.exercises.map(\.id)) { _, _ in refreshLastTimeSets() }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
        .alert("训练标题", isPresented: $showTitleEditor) {
            TextField("例如：肩与核心训练", text: $titleDraft)
            Button("保存") {
                _ = store.setWorkoutTitle(titleDraft, on: selectedDate)
            }
            if let existing = log.workoutTitle, !existing.isEmpty {
                Button("恢复默认", role: .destructive) {
                    _ = store.setWorkoutTitle("", on: selectedDate)
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("留空将自动按本场肌群显示标题")
        }
        .bojiFeedback(.success, trigger: log.completedSets)
        .bojiFeedback(.heavy, trigger: allSetsDone)
        .sheet(isPresented: $showPlan) { PlanCreationSheet(date: selectedDate) }
        // BUILD196 #11：我的计划、提前训练改为 push。
        .bojiPush(isPresented: $showMyPlans) { TrainingPlansView(focusDate: selectedDate) }
        .bojiPush(isPresented: $showAdvance) { AdvanceWorkoutView(date: selectedDate) }
        .fullScreenCover(isPresented: $showLibrary, onDismiss: { librarySelection = [] }) {
            NavigationStack {
                ExerciseLibraryView(
                    date: selectedDate,
                    selectionAction: { toggleLibrarySelection($0) },
                    selectedIDs: Set(librarySelection.map(\.id)),
                    trayCommit: B183LibraryCommit(title: "加入训练") { commitLibrarySelection() },
                    added: { showLibrary = false }
                )
                .navigationTitle("选择动作")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { showLibrary = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(librarySelection.isEmpty ? "完成" : "添加 \(librarySelection.count) 个") { commitLibrarySelection() }
                            .disabled(librarySelection.isEmpty)
                    }
                }
            }
        }
        .sheet(isPresented: $showAddCardio) {
            AddCardioSheet(date: selectedDate, onRunSelected: {
                showRunLaunch = true
            })
        }
        .sheet(isPresented: $showRunLaunch) {
            BojiRunLaunchSheet(targetDate: selectedDate)
        }
        .sheet(isPresented: $showWorkoutPackPicker) {
            BojiPlanPackSheet(date: selectedDate, dismissesItself: true) { pack in
                loadWorkoutPack(pack)
            }
            .environment(\.clubEmbeddedNavigation132, false)
            .environment(\.clubPushed132, false)
        }
        .sheet(isPresented: $showSavePack) {
            SavePlanPackSheet(date: selectedDate, sessionID: day.activeWorkoutSessionID)
        }
        .sheet(isPresented: $showReorder) {
            WorkoutReorderSheet(exercises: log.exercises, date: selectedDate, onReordered: {
                watchSyncRef?.syncPlan(from: store, on: selectedDate)
                // 交给父视图刷新实时活动：这里能拿到正确的休息状态，避免重排把休息/暂停覆盖掉。
                updateActivity()
            })
        }
        .bojiOnChange(of: confirmFinish) { _, shown in
            if shown { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
        }
        .bojiOnChange(of: confirmDiscard) { _, shown in
            if shown { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
        }
        // BUILD196 #4：结束确认不再单独弹 sheet，而是在训练页这一层从下面推上来（同一个全屏流程里换内容）。
        .overlay {
            if confirmFinish {
                Group {
                    let totalVol = log.exercises.reduce(0.0) { $0 + $1.totalVolume }
                    let endAt = finishReviewEndedAt ?? Date()
                    let activeSession = day.workoutSessions?.first(where: { $0.id == day.activeWorkoutSessionID })
                    let elapsedText: String = {
                        if let custom = finishReviewDurationMinutes, custom > 0 {
                            let h = custom / 60, m = custom % 60
                            if h > 0 { return m > 0 ? "\(h) 小时 \(m) 分" : "\(h) 小时" }
                            return "\(m) 分钟"
                        }
                        guard let start = activeSession?.startedAt ?? day.workoutStartedAt ?? log.workoutStartedAt,
                              endAt >= start else { return "未计时" }
                        let paused = activeSession?.pausedSeconds(through: endAt) ?? 0
                        let raw = Int(max(1, endAt.timeIntervalSince(start) - paused))
                        let secs = min(raw, 12 * 60 * 60)
                        let h = secs / 3600, m = (secs % 3600) / 60, s = secs % 60
                        if h > 0 { return m > 0 ? "\(h) 小时 \(m) 分" : "\(h) 小时" }
                        if m == 0 { return "\(s) 秒" }
                        return s > 0 ? "\(m) 分 \(s) 秒" : "\(m) 分钟"
                    }()
                    WorkoutFinishReview125(
                        completed: log.completedSets,
                        total: log.totalSets,
                        durationText: elapsedText,
                        volumeKG: totalVol,
                        exercises: log.exercises,
                        date: selectedDate,
                        customDurationMinutes: $finishReviewDurationMinutes,
                        confirm: {
                            let frozenEnd = finishReviewEndedAt
                            let customMins = finishReviewDurationMinutes
                            confirmFinish = false
                            finishReviewEndedAt = nil
                            finishReviewDurationMinutes = nil
                            guard store.editingAccountID == finishReviewOwner, day.activeWorkoutSessionID == finishReviewSession else {
                                actionError = "训练或账号已变化，请重新核对。"; return
                            }
                            finishWorkout(endedAt: frozenEnd, customDurationMinutes: customMins)
                        },
                        cancel: {
                            confirmFinish = false
                            finishReviewEndedAt = nil
                            finishReviewDurationMinutes = nil
                        },
                        onDiscard: {
                            confirmFinish = false
                            finishReviewEndedAt = nil
                            finishReviewDurationMinutes = nil
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
                                confirmDiscard = true
                            }
                        }
                    )
                
                }
                .transition(AnyTransition.move(edge: .bottom).animation(.spring(duration: 0.45, bounce: 0.12)))
                .zIndex(20)
            }
        }
        .alert(
            "确定舍弃本次进行中的训练？",
            isPresented: $confirmDiscard
        ) {
            Button("舍弃并清空本次记录", role: .destructive) {
                // BUILD199：舍弃之前先记下当前场次 id（和下发给手表的同一个；舍弃后场次会被删除或复位）。
                let rawDay = store.log(for: selectedDate)
                let discardedSessionID = rawDay.activeWorkoutSessionID
                    ?? (rawDay.workoutSessions?.isEmpty != false ? rawDay.exercises.first?.id : nil)
                if store.discardActiveWorkout(on: selectedDate) {
                    restEnd = nil
                    restPausedRemaining = nil
                    notifications.cancelRestReminder()
                    // 通知手表一起舍弃（手表若在记录同一场，会结束会话、不写入健康），并重新下发计划。
                    (watchSyncRef ?? BojiAppModel.shared.watchSync).notifyWatchDiscarded(sessionID: discardedSessionID, date: selectedDate)
                    dismissWorkout()
                } else {
                    actionError = store.takeMessage(fallback: "舍弃失败，请重试。")
                }
            }
            Button("继续训练", role: .cancel) { }
        } message: {
            Text(day.planCycle != nil ? "已完成组数和计时将被清空，今天的计划动作仍会保留。" : "本次未保存的训练记录与计时将被直接清除。")
        }
        .sheet(item: $shareDraft) { draft in
            ShareCardPreview(draft: draft)
        }
    }

    private var observedWorkout: some View {
        presentedWorkout
        .clubSuccessFeedback("本次训练记录已确认", trigger: saveFeedback)
        .clubSuccessFeedback("训练计划已保存", trigger: planFeedback)
        .bojiFeedback(.success, trigger: saveFeedback)
        .bojiFeedback(.success, trigger: restFeedback)
        .bojiOnChange(of: selectedDate) { _, _ in restEnd = nil; completion = nil; confirmFinish = false; finishReviewEndedAt = nil; confirmDiscard = false }
        .bojiOnChange(of:store.editingAccountID) { _, _ in restEnd = nil; completion = nil; confirmFinish = false; finishReviewEndedAt = nil; confirmDiscard = false }
        .bojiOnChange(of: day.activeWorkoutSessionID) { previous, value in
            pauseService.load(owner: store.editingAccountID ?? 0, date: selectedDate, sessionID: value)
            store.restoreWorkoutPause(on: selectedDate)
            // nil -> first ID freezes the same workout, rather than switching workouts.
            if WorkoutSessionTransition.shouldResetRest(previous: previous, current: value) { TrainingActivityService.shared.end(); restEnd = nil }
            if let completion, completion.sessionID != value { self.completion = nil }
        }
        .bojiOnChange(of: log.completedSets) { _, count in if count > 0 { ClubInlineGuide.complete("first_set", owner: store.editingAccountID) }; updateActivity(); watchSyncRef?.syncPlan(from: store, on: selectedDate) }
        .bojiOnChange(of: log.totalSets) { _, _ in updateActivity(); watchSyncRef?.syncPlan(from: store, on: selectedDate) }
        // 结束训练 / 撤销结束后都要让手表立刻知道，否则手表会停在记录组数界面。
        .bojiOnChange(of: log.workoutSavedAt) { _, _ in updateActivity(); watchSyncRef?.syncPlan(from: store, on: selectedDate) }
        .bojiOnChange(of: log.exercises.map { "\($0.id)|\($0.weightUnit?.rawValue ?? "")|\($0.weightBasis?.rawValue ?? "")|\($0.isUnilateral.map(String.init) ?? "")|\($0.splitSides.map(String.init) ?? "")" }) { _, _ in
            updateActivity()
            watchSyncRef?.syncPlan(from: store, on: selectedDate)
        }
        .onReceive(NotificationCenter.default.publisher(for: .bojiWatchSkippedRest)) { note in
            guard (note.userInfo?["dateKey"] as? String) == ClubDates.key(selectedDate) else { return }
            persistElapsedRestIfNeeded()
            if restEnd != nil { suppressWatchRestPush = true }
            restEnd = nil
            restPausedRemaining = nil
            notifications.cancelRestReminder()
            BojiRestAlertEngine.shared.stop()
        }
        .onReceive(NotificationCenter.default.publisher(for: .bojiWatchUpdatedRest)) { note in
            guard !isFuture, !hasFinished, (note.userInfo?["dateKey"] as? String) == ClubDates.key(selectedDate) else { return }
            let total = (note.userInfo?["totalSeconds"] as? Int) ?? restPlannedSeconds
            if let paused = note.userInfo?["pausedRemaining"] as? TimeInterval, paused > 0 {
                restPlannedSeconds = max(total, Int(paused.rounded(.up)))
                restPausedRemaining = paused
                let wasNil = restEnd == nil
                if !wasNil { suppressWatchRestPush = true }
                restEnd = nil
                notifications.cancelRestReminder()
                BojiRestAlertEngine.shared.stop()
                if wasNil {
                    updateActivity()
                }
                return
            }
            let deadline = note.userInfo?["deadline"] as? Date
            restPausedRemaining = nil
            if let deadline, deadline > Date() {
                restPlannedSeconds = max(total, Int(deadline.timeIntervalSinceNow.rounded(.up)))
                if restEnd != deadline {
                    suppressWatchRestPush = true
                    restEnd = deadline
                }
            } else {
                persistElapsedRestIfNeeded()
                if restEnd != nil {
                    suppressWatchRestPush = true
                    restEnd = nil
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .bojiWatchWorkoutDidFinish)) { note in
            guard (note.userInfo?["dateKey"] as? String) == ClubDates.key(selectedDate) else { return }
            restEnd = nil
            restPausedRemaining = nil
            confirmFinish = false
            BojiRestAlertEngine.shared.stop()
            notifications.cancelRestReminder()
            releaseIdleTimerIfOwned()
            if onWorkoutFinished == nil, let owner = store.editingAccountID {
                let sid = (note.userInfo?["sessionID"] as? UUID) ?? day.activeWorkoutSessionID
                completion = WorkoutCompletionSnapshot(ownerID: owner, date: selectedDate, sessionID: sid)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .bojiWatchCommittedSet)) { note in
            guard !isFuture, !hasFinished, (note.userInfo?["dateKey"] as? String) == ClubDates.key(selectedDate) else { return }
            let sec = (note.userInfo?["restSeconds"] as? Int) ?? restSeconds
            let incomingEnd = (note.userInfo?["restEndsAt"] as? Date).flatMap { $0 > Date() ? $0 : nil }
            let targetEnd = incomingEnd ?? (sec > 0 ? Date().addingTimeInterval(TimeInterval(sec)) : nil)
            guard let targetEnd else { return }
            restPlannedSeconds = max(sec, Int(targetEnd.timeIntervalSinceNow.rounded(.up)))
            restPausedRemaining = nil
            if restEnd != targetEnd {
                suppressWatchRestPush = true
                restEnd = targetEnd
            }
        }
    }

    private var restObservedWorkout: some View {
        observedWorkout
        .bojiOnChange(of: keepScreenAwake) { _, _ in syncIdleTimer() }
        .bojiOnChange(of: hasFinished) { _, _ in syncIdleTimer() }
        .bojiOnChange(of: restEnd) { _, end in
            if end != nil, restPausedRemaining != nil { restPausedRemaining = nil }
            if let owner = restOwnerID, owner == store.editingAccountID, restDateKey == ClubDates.key(selectedDate) {
                if let remaining = restPausedRemaining {
                    ClubRestStorage.savePaused(remaining, owner: owner, date: selectedDate, sessionID: day.activeWorkoutSessionID)
                } else {
                    ClubRestStorage.save(end, owner: owner, date: selectedDate, sessionID: day.activeWorkoutSessionID)
                }
            }
            restChanged?(end)
            updateActivity()
            let planned = end.map { max(restPlannedSeconds, Int($0.timeIntervalSinceNow.rounded(.up))) } ?? 0
            // v13 #2：存储落盘后立即走独立通道同步给手表（来自手表的被动更新跳过回弹）。
            if suppressWatchRestPush {
                suppressWatchRestPush = false
            } else {
                watchSyncRef?.syncRestState(endsAt: end, totalSeconds: planned, pausedRemaining: restPausedRemaining, source: end == nil ? "phone_cancel" : "phone")
            }
            if restAlerts, let end {
                notifications.scheduleRestReminder(until: end, on: selectedDate)
                notifications.scheduleRestPreAlert(until: end, plannedSeconds: max(1, planned), on: selectedDate)
                notifications.ensureRestNotificationPermissionIfNeeded(reScheduleEnd: end, plannedSeconds: max(1, planned), on: selectedDate)
                BojiRestAlertEngine.shared.sync(deadline: end, plannedSeconds: max(1, planned), alertsEnabled: true)
            } else {
                notifications.cancelRestReminder()
                BojiRestAlertEngine.shared.stop()
            }
        }
        .bojiOnChange(of: pauseService.state?.isPaused) { previous, paused in
            if paused == true, let end = restEnd {
                restPausedRemaining = max(0, end.timeIntervalSinceNow); restEnd = nil
                notifications.cancelRestReminder()
                BojiRestAlertEngine.shared.stop()
            } else if previous == true, let remaining = restPausedRemaining {
                restPausedRemaining = nil; restEnd = Date().addingTimeInterval(remaining)
            }
        }
        .bojiOnChange(of: restAlerts) { _, enabled in
            if enabled, let restEnd {
                let planned = max(restPlannedSeconds, Int(restEnd.timeIntervalSinceNow.rounded(.up)))
                notifications.scheduleRestReminder(until: restEnd, on: selectedDate)
                notifications.scheduleRestPreAlert(until: restEnd, plannedSeconds: max(1, planned), on: selectedDate)
                notifications.ensureRestNotificationPermissionIfNeeded(reScheduleEnd: restEnd, plannedSeconds: max(1, planned), on: selectedDate)
                BojiRestAlertEngine.shared.sync(deadline: restEnd, plannedSeconds: max(1, planned), alertsEnabled: true)
            } else {
                notifications.cancelRestReminder()
                BojiRestAlertEngine.shared.stop()
            }
        }
        .bojiOnChange(of: restPreAlertSeconds) { _, _ in
            watchSyncRef?.syncPlan(from: store, on: selectedDate)
            if restAlerts, let restEnd {
                let planned = max(restPlannedSeconds, Int(restEnd.timeIntervalSinceNow.rounded(.up)))
                notifications.scheduleRestPreAlert(until: restEnd, plannedSeconds: max(1, planned), on: selectedDate)
                BojiRestAlertEngine.shared.sync(deadline: restEnd, plannedSeconds: max(1, planned), alertsEnabled: true)
            }
        }
        .bojiOnChange(of: scenePhase) { _, phase in
            BojiRestAlertEngine.shared.setAppActive(phase == .active)
            syncIdleTimer()
            if phase == .active {
                Task { await notifications.refreshAuthorizationStatus() }
            } else if let owner = restOwnerID, owner == store.editingAccountID, restDateKey == ClubDates.key(selectedDate) {
                if let remaining = restPausedRemaining { ClubRestStorage.savePaused(remaining, owner: owner, date: selectedDate, sessionID: day.activeWorkoutSessionID) }
                else { ClubRestStorage.save(restEnd, owner: owner, date: selectedDate, sessionID: day.activeWorkoutSessionID) }
            }
        }
    }

    private var restTaskWorkout: some View {
        restObservedWorkout
        .task(id: ClubDates.key(selectedDate)) {
            // BUILD169：智能休息结合 Apple 健康的恢复数据（睡眠、静息心率）。
            let recent = (1...14).compactMap { offset in
                ClubDates.calendar.date(byAdding: .day, value: -offset, to: Date()).flatMap { services.health?.summary(for: $0) }
            }
            BojiSmartRest.updateRecovery(today: services.health?.summary(for: Date()), recent: recent)
        }
        .bojiOnChange(of: restEnd) { old, end in
            if old == nil || end == nil {
                let currentBPM = liveHeartRate > 30 ? liveHeartRate : (watchSyncRef?.liveHeartRateBPM ?? 0)
                restStartHeartRate = end == nil ? 0 : currentBPM
                heartRateRecoveredNotified = false
                if end == nil {
                    activeRestReason = nil
                    restHeartAutoExtendCount = 0
                }
            }
        }
        .background { WorkoutHeartRateRelay(bpm: $liveHeartRate, isResting: resting) }
        .bojiOnChange(of: liveHeartRate) { _, bpm in
            // 戴着手表时，心率回落到这组峰值的 85% 以下且已歇 40 秒，轻震提示可以开始下一组；
            // 不再在倒计时临近结束时强制自动顺延，避免与手表端互相回推导致无限循环。
            guard let end = restEnd, bpm > 30 else { return }
            let remaining = end.timeIntervalSinceNow
            let planned = TimeInterval(max(1, restPlannedSeconds))
            let elapsed = planned - remaining
            if !heartRateRecoveredNotified, restStartHeartRate > 60, elapsed >= 40, Double(bpm) <= Double(restStartHeartRate) * 0.85 {
                heartRateRecoveredNotified = true
                BojiHaptics.success()
                BojiVoiceCoach221.shared.announceHeartRateReady()
            }
        }
        .task(id: restEnd) {
            guard let end = restEnd, end > Date() else { return }
            do { try await Task.sleep(for: .seconds(max(0, end.timeIntervalSinceNow))) } catch { return }
            guard !Task.isCancelled, restEnd == end else { return }
            if smartRestEnabled, restManuallyAdjusted {
                let anchoredName = restAnchor.flatMap { anchor in
                    log.exercises.first(where: { $0.id == anchor.exerciseID })?.displayName
                } ?? smartRestTargetExercise?.displayName
                if let name = anchoredName, !name.isEmpty {
                    BojiSmartRest.recordAdjustment(exerciseName: name, resultingPlannedSeconds: restPlannedSeconds)
                }
                restManuallyAdjusted = false
            }
            persistElapsedRestIfNeeded()
            // v13 #5：前台强触感 + 压低音乐铃声已由 BojiRestAlertEngine 精确触发；仅保留自动收起休息台。
            restEnd = nil
        }
        // BUILD170：输入重量/次数时键盘弹起，底栏（休息 / 添加动作）不再被一起顶上来压住输入行；
        // 键盘收起后恢复。键盘上方仍有全局「完成」。
        // #17：底栏改为 overlay 浮在内容上方，不再用 safeAreaInset。
        // safeAreaInset 的高度会在「休息 / 添加动作」(约 64pt) 与「休息倒计时卡」(约 108pt)、键盘弹起/收起之间来回变化，
        // 每完成一组都会触发一次 → ScrollView 内容区高度变化 → 动作卡片上下跳一下。
        // 现在内容底部固定留白（见 workoutContent），底栏怎么切换都不会再推动列表。
        .onReceive(NotificationCenter.default.publisher(for: .bojiCardioBlockStarted)) { _ in
            restEnd = nil
            restPausedRemaining = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { note in
            withAnimation(.easeOut(duration: 0.18)) { keyboardVisible = true }
            keyboardReserveTask?.cancel()
            if let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect {
                var plain = Transaction(); plain.disablesAnimations = true
                withTransaction(plain) { keyboardReserve = max(keyboardReserve, frame.height) }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            withAnimation(.easeOut(duration: 0.22)) { keyboardVisible = false }
            keyboardReserveTask?.cancel()
            keyboardReserveTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(450))
                guard !Task.isCancelled else { return }
                withAnimation(.smooth(duration: 0.35)) { keyboardReserve = 0 }
            }
        }
        .overlay(alignment: .bottom) {
            // BUILD196（用户反馈修复）：结束确认页从下面盖上来时，这条底栏（休息倒计时 / +30 / 跳过）原来还露在它下面——
            // 确认页是另一层 overlay，没盖住整个屏幕高度，底栏比它矮，边缘就露出来了。确认页弹出时这条栏直接不画。
            // v18.12：底栏「跑到屏幕中间」——数字键盘收起后（尤其是键盘开着时锁屏 / 下拉控制中心 / 收起训练再回来），
            // SwiftUI 偶尔没把键盘那块安全区（约 290pt = 数字键盘 + 工具条）还回来，overlay 就按缩短后的底边对齐，
            // 底栏悬在列表中间。底栏只在键盘收起时才显示，所以这里让它直接忽略键盘安全区，永远贴着屏幕底部。
            ZStack(alignment: .bottom) {
                if (!log.exercises.isEmpty || (!isFuture && !isPreWorkoutPreview)) && !keyboardVisible && !confirmFinish {
                    bottomDock
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .ignoresSafeArea(.keyboard, edges: .bottom)
        }
        // BUILD185 #12：锁屏 / 灵动岛改了休息截止时间，训练页的倒计时跟着变（手表来源已由专属通知处理，避免重复置位 suppressWatchRestPush）。
        .onReceive(NotificationCenter.default.publisher(for: .bojiRestDeadlineChangedExternally)) { note in
            let source = note.userInfo?["source"] as? String
            if source == "watch" { return }
            let deadline = note.userInfo?["deadline"] as? Date
            if let total = note.userInfo?["totalSeconds"] as? Int, total > 0 {
                restPlannedSeconds = total
            }
            restPausedRemaining = nil
            if deadline == nil { persistElapsedRestIfNeeded() }
            if restEnd != deadline {
                if source == "live_activity" || source == "quick_complete" { suppressWatchRestPush = true }
                restEnd = deadline
            }
        }
        .bojiOnChange(of: restEnd) { old, end in
            // 新的一段休息：记下总秒数（进度环用）。
            if old == nil, let end { restPlannedSeconds = max(1, Int(end.timeIntervalSinceNow.rounded())) }
        }
        .bojiOnChange(of: scenePhase) { _, phase in
            if phase != .active { keypad.persistIfEdited(store: store, date: selectedDate, plan: isFuture) }
        }
    }

    // MARK: - BUILD219：底部无边框渐隐悬浮操作台

    /// 底部：键盘（点任意一格弹出）> 未来计划保存条 > 无边框渐隐悬浮液态玻璃操作台（常态三胶囊 ⇄ 休息态玻璃条 + 三图标负一页签）。
    @ViewBuilder private var bottomDock: some View {
        if keypad.isOpen, let context = keypadContext {
            WorkoutConsole185(
                keypad: keypad, keypadContext: context, rest: restContext,
                weightStep: $keypadWeightStep,
                onRestAdjust: adjustRest, onRestPause: pauseRest, onRestResume: resumeRest, onRestSkip: endRest,
                onEditNext: openNextPending,
                onClose: closeKeypad
            )
            .transition(.move(edge: .bottom).combined(with: .opacity))
        } else if isFuture {
            if !log.exercises.isEmpty {
                futurePlanSaveDock
            }
        } else {
            VStack(spacing: 6) {
                if resting, restAlerts, notifications.authorizationStatus == .denied {
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "bell.slash.fill")
                                .font(.caption)
                                .foregroundStyle(BojiColor.warningAmber)
                            Text("系统通知已关闭，熄屏时休息结束不会响铃")
                                .font(.caption)
                                .foregroundStyle(BojiColor.textPrimary)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text("去开启")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(BojiColor.timerAccent)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .bojiLiquidGlass(in: Capsule(), interactive: true)
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, ClubUI.pageInset)
                }

                WorkoutFloatingDock219(
                    activePage: Binding(
                        get: { activePage },
                        set: { next in
                            activePage = next
                            if scrolledPage != next { scrolledPage = next }
                        }
                    ),
                    showActions: !hasFinished && !log.exercises.isEmpty,
                    showPager: !isPreWorkoutPreview,
                    rest: restContext,
                    restSmartEnabled: smartRestEnabled,
                    effectiveRestSeconds: effectiveRestSeconds,
                    allSetsDone: allSetsDone,
                    hasPendingStrengthSet: nextPending != nil,
                    hasCompletedAnySet: log.completedSets > 0,
                    hasExercises: !log.exercises.isEmpty,
                    onAddExercise: { showLibrary = true },
                    onStartManualRest: { startManualRest() },
                    onAddCardio: { showAddCardio = true },
                    onOpenReorder: { showReorder = true },
                    onPrimaryAction: {
                        if allSetsDone || (nextPending == nil && log.completedSets > 0) {
                            openFinishConfirmation()
                        } else {
                            requestCompleteCurrentSet()
                        }
                    },
                    onRestAdjust: adjustRest,
                    onRestPause: pauseRest,
                    onRestResume: resumeRest,
                    onRestSkip: endRest,
                    onToggleSmartRest: { smartRestEnabled.toggle() },
                    onSetRestPreset: { seconds in
                        restSeconds = seconds
                        if resting {
                            restPlannedSeconds = seconds
                            restPausedRemaining = nil
                            restManuallyAdjusted = true
                            activeRestReason = "已手动设为 \(BojiSmartRest.timeText(seconds))"
                            ClubRestStorage.savePaused(nil, owner: restOwnerID ?? 0, date: selectedDate, sessionID: day.activeWorkoutSessionID)
                            restStartedAt = Date()
                            restEnd = Date().addingTimeInterval(TimeInterval(seconds))
                        }
                    },
                    onEditNext: {
                        if activePage != .sets { activePage = .sets }
                        openNextPending()
                    }
                )
            }
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private func startManualRest() {
        let detail = smartRestCurrentDetail
        let secs = smartRestEnabled ? detail.seconds : restBaseSeconds
        restPlannedSeconds = secs
        activeRestReason = smartRestEnabled ? (detail.shortReason.isEmpty ? nil : detail.shortReason) : nil
        restHeartAutoExtendCount = 0
        restManuallyAdjusted = false
        restStartHeartRate = liveHeartRate
        heartRateRecoveredNotified = false
        restStartedAt = Date()
        restEnd = Date().addingTimeInterval(TimeInterval(secs))
    }

    private func openFinishConfirmation() {
        keypad.persistIfEdited(store: store, date: selectedDate, plan: isFuture)
        keypad.close()
        afterKeyboard {
            if hasFinished {
                finishWorkout()
            } else {
                BojiHaptics.selection()
                finishReviewOwner = store.editingAccountID
                finishReviewSession = day.activeWorkoutSessionID
                finishReviewEndedAt = Date()
                confirmFinish = true
            }
        }
    }

    private var restContext: WorkoutRestContext? {
        guard resting else { return nil }
        let next = nextPending
        return WorkoutRestContext(
            end: restEnd,
            pausedRemaining: restPausedRemaining,
            plannedSeconds: restPlannedSeconds,
            heartRate: liveHeartRate > 30 ? liveHeartRate : (watchSyncRef?.liveHeartRateBPM ?? 0),
            heartRecovered: heartRateRecoveredNotified,
            nextTitle: next.map { (pending) -> String in "\(pending.exercise.displayName)  第 \(pending.index + 1) 组" },
            nextValue: next.map { (pending) -> String in
                let unit = pending.exercise.effectiveWeightUnit
                if pending.set.hasActualEntry { return WorkoutSetHint.short(pending.set, unit: unit, showUnit: true) }
                let prev = previousCompletedInSession(for: pending.exercise, before: pending.index, target: pending.set)
                let hint = WorkoutSetHint.make(set: pending.set, lastTime: lastTime(pending.exercise.id, pending.index), previousInSession: prev, plan: false, showWeight: pending.exercise.showsWeightInput, unit: unit)
                if pending.set.durationSeconds != nil { return hint.amount.map { "\($0) 秒" } ?? "填数" }
                guard let amount = hint.amount else { return "填数" }
                if let weight = hint.weight, (Double(weight) ?? 0) > 0 { return "\(weight) \(unit.label) × \(amount)" }
                return "\(amount) 次"
            },
            isSmart: smartRestEnabled,
            reasonSummary: smartRestEnabled ? (activeRestReason ?? smartRestHint) : nil
        )
    }

    /// 键盘对准的那一组的资料。
    private var keypadContext: WorkoutKeypadContext? {
        guard let target = keypad.target,
              let exercise = log.exercises.first(where: { $0.id == target.exerciseID }),
              let index = exercise.sets.firstIndex(where: { $0.id == target.setID }) else { return nil }
        let set = exercise.sets[index]
        let previous = previousCompletedInSession(for: exercise, before: index, target: set)
        let nextPendingIndex = exercise.sets.firstIndex(where: { !$0.validCompletion })
        let previousForHint = (index == nextPendingIndex) ? previous : nil
        let last = lastTime(exercise.id, index).flatMap { ($0.durationSeconds == nil) == (set.durationSeconds == nil) ? $0 : nil }
        let showWeight = exercise.showsWeightInput
        let unit = exercise.effectiveWeightUnit
        let perSide = exercise.effectivePerSideLoad
        let canTogglePerSide = exercise.supportsPerSideToggle && !exercise.effectiveUnilateral
        let weightTitle: String = {
            switch exercise.loadMode {
            case .assisted: return "辅助重量"
            case .bodyweight: return "附加负重"
            case .weighted, .timed:
                if exercise.effectiveUnilateral { return "单侧重量" }
                if perSide { return "\(exercise.perSideShortLabel)重量" }
                return "重量"
            }
        }()
        return WorkoutKeypadContext(
            exerciseName: exercise.displayName,
            setNumber: index + 1,
            timed: set.durationSeconds != nil,
            showWeight: showWeight,
            weightTitle: weightTitle,
            weightUnit: unit,
            perSide: perSide,
            perSideLabel: exercise.perSideShortLabel,
            canTogglePerSide: canTogglePerSide,
            onToggleUnit: {
                let nextUnit: ExerciseWeightUnit = unit == .kg ? .lbs : .kg
                keypad.switchUnit(to: nextUnit)
                store.setExerciseWeightUnit(exerciseID: exercise.id, on: selectedDate, unit: nextUnit)
            },
            onTogglePerSide: canTogglePerSide ? {
                let nextBasis: ExerciseWeightBasis = perSide ? .total : .perSide
                store.setExerciseWeightBasis(exerciseID: exercise.id, on: selectedDate, basis: nextBasis)
            } : nil,
            plan: isFuture,
            previousInSession: previous,
            lastTime: last,
            hint: WorkoutSetHint.make(set: set, lastTime: last, previousInSession: previousForHint, plan: isFuture, showWeight: showWeight, unit: unit),
            done: set.validCompletion
        )
    }

    /// 下一组还没完成的力量组（有氧、跑步在自己的卡片里记）。
    private var nextPending: (exercise: Exercise, set: TrainingSet, index: Int)? {
        for exercise in log.exercises where !exercise.isCardioExercise {
            if let index = exercise.sets.firstIndex(where: { !$0.validCompletion }) {
                return (exercise, exercise.sets[index], index)
            }
        }
        return nil
    }

    private func lastTime(_ exerciseID: UUID, _ index: Int) -> TrainingSet? {
        guard let sets = lastTimeSets[exerciseID], sets.indices.contains(index) else { return nil }
        return sets[index]
    }

    private func refreshLastTimeSets() {
        var next: [UUID: [TrainingSet]] = [:]
        for exercise in log.exercises where !exercise.isCardioExercise {
            // v11 #16：每次刷新都重查，避免历史同步到达前把空数组永久缓存。
            next[exercise.id] = store.previousSessionSets(matching: exercise, before: selectedDate) ?? []
        }
        lastTimeSets = next
    }

    /// 休息台「下一组 … 修改」：直接打开下一组的键盘。
    private func openNextPending() {
        guard let pending = nextPending else { return }
        keypad.persistIfEdited(store: store, date: selectedDate, plan: isFuture)
        expandedExerciseIDs.insert(pending.exercise.id)
        let showWeight = pending.exercise.showsWeightInput
        let unit = pending.exercise.effectiveWeightUnit
        let prev = previousCompletedInSession(for: pending.exercise, before: pending.index, target: pending.set)
        keypad.open(exerciseID: pending.exercise.id, set: pending.set, field: showWeight ? .weight : .amount,
                    hint: WorkoutSetHint.make(set: pending.set, lastTime: lastTime(pending.exercise.id, pending.index), previousInSession: prev, plan: false, showWeight: showWeight, unit: unit),
                    plan: isFuture, showWeight: showWeight, unit: unit)
    }

    private func closeKeypad() {
        let wasEdited = keypad.edited
        keypad.persistIfEdited(store: store, date: selectedDate, plan: isFuture)
        if wasEdited {
            watchSyncRef?.syncPlan(from: store, on: selectedDate)
        }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { keypad.close() }
    }

    private func adjustRest(_ delta: TimeInterval) {
        guard let end = restEnd else { return }
        let next = max(Date(), end.addingTimeInterval(delta))
        restPlannedSeconds = max(1, restPlannedSeconds + Int(delta))
        restManuallyAdjusted = true
        restEnd = next
    }

    private func pauseRest() {
        guard let end = restEnd else { return }
        restPausedRemaining = max(0, end.timeIntervalSinceNow)
        restEnd = nil
    }

    private func resumeRest() {
        guard let paused = restPausedRemaining else { return }
        restPausedRemaining = nil
        restEnd = Date().addingTimeInterval(paused)
    }

    private var workoutMoreMenu: some View {
        Menu {
            if !isFuture && !isPreWorkoutPreview {
                Button {
                    BojiHaptics.tick()
                    titleDraft = log.workoutTitle ?? ""
                    showTitleEditor = true
                } label: {
                    Label("修改本场标题", systemImage: "pencil")
                }
            }
            Button { afterKeyboard { showLibrary = true } } label: { Label("添加力量动作", systemImage: "dumbbell") }
            Button { afterKeyboard { showAddCardio = true } } label: { Label("添加有氧训练", systemImage: "figure.run") }
            Divider()
            if hasFinished { additionalWorkoutMenu }
            if true {
                if !isFuture, !hasFinished, log.workoutStartedAt != nil, let owner = store.editingAccountID,
                   let session = day.activeWorkoutSessionID {
                    Button {
                        let paused = pauseService.state?.isPaused == true
                        if !store.setWorkoutPaused(!paused, on: selectedDate) { actionError = "暂停状态未保存，请重试。" }
                        updateActivity()
                        watchSyncRef?.syncPlan(from: store, on: selectedDate)
                    } label: {
                        Label(pauseService.state?.isPaused == true ? "继续训练" : "暂停训练",
                              systemImage: pauseService.state?.isPaused == true ? "play.circle" : "pause.circle")
                    }
                }
                Toggle(isOn: $keepScreenAwake) { Label("屏幕常亮", systemImage: "sun.max") }
                Toggle(isOn: $smartRestEnabled) { Label("智能组间休息", systemImage: "timer") }
                if let watchSync = watchSyncRef {
                    Toggle(
                        isOn: Binding(
                            get: { watchSync.autoDetectEnabled },
                            set: { enabled in
                                watchSync.autoDetectEnabled = enabled
                                watchSync.syncPlan(from: store, on: selectedDate)
                            }
                        )
                    ) {
                        Label("手表自动识别组数", systemImage: "applewatch.radiowaves.left.and.right")
                    }
                }
                Menu(restSeconds == 0 ? "默认休息：关闭" : "默认休息：\(restSeconds) 秒") {
                    ForEach([0, 30, 60, 90, 120, 180], id: \.self) { seconds in
                        Button(seconds == 0 ? "关闭自动休息" : "\(seconds) 秒") { restSeconds = seconds }
                    }
                }
                Menu("结束提醒") {
                    Toggle("结束震动与通知", isOn: $restAlerts)
                    Menu("提前提醒") {
                        ForEach([10, 20, 29, 30, 60], id: \.self) { seconds in
                            Button(restPreAlertSeconds == seconds ? "剩 \(seconds) 秒（当前）" : "剩 \(seconds) 秒") { restPreAlertSeconds = seconds }
                        }
                    }
                    if notifications.authorizationStatus == .denied {
                        Button("去系统设置开启通知（熄屏响铃必需）") {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }
                    } else if notifications.authorizationStatus == .notDetermined {
                        Button("开启系统通知权限（熄屏响铃）") { Task { await notifications.requestAuthorization() } }
                    } else {
                        Button("系统通知已开启（请关闭侧边静音键）") {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }
                    }
                }
                if !isFuture && log.workoutSavedAt != nil {
                    Button {
                        let card = ShareCardView(
                            title: "\(ClubDates.label(selectedDate)) \(log.totalSets > 0 && log.completedSets >= log.totalSets ? "训练完成" : "训练记录")",
                            headline: [.cardio, .mixed].contains(B180SessionDescriptor.kind(exercises: log.exercises))
                                ? B180SessionDescriptor.summary(exercises: log.exercises) + "，每一段都有记录。"
                                : "已完成 \(log.completedSets) / \(log.totalSets) 组，每一组都有记录。",
                            stats: TrainingRecordText.summary(log),
                            tagline: "把进步交给时间。"
                        )
                        shareDraft = ShareDraft(card: card)
                    } label: { Label("分享训练记录卡", systemImage: "square.and.arrow.up") }
                }
                // 已结束但一组都没完成的场次也给舍弃入口：这种场次「保存」是禁用的，原来没有任何出口。
                if !isFuture && (!hasFinished || isEmptyEndedWorkout) && (!log.exercises.isEmpty || log.workoutStartedAt != nil) {
                    Divider()
                    Button(role: .destructive) {
                        confirmDiscard = true
                    } label: {
                        Label(isEmptyEndedWorkout ? "清空这场没有记录的训练" : "舍弃进行中的训练", systemImage: "trash")
                    }
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(BojiColor.textPrimary)
                .frame(width: 36, height: 36)
                .bojiLiquidGlass(in: Circle(), interactive: true)
                .contentShape(Circle())
        }
        .accessibilityLabel("更多操作")
    }

    private func updateActivity() {
        store.restoreWorkoutPause(on: selectedDate)
        guard Calendar.current.isDateInToday(selectedDate) || WorkoutTiming.isOngoing(log,on:selectedDate) else { return }
        let snapshot = ActiveWorkoutRules.snapshot(state: store.state, now: Date(), pause: pauseService.state,
                                                   restEndsAt: restPausedRemaining == nil ? restEnd : nil)
        let nextRest = store.plannedRestSecondsForCurrentSet(on: selectedDate, liveHeartRateBPM: liveHeartRate)
        TrainingActivityService.shared.sync(snapshot: snapshot, restPausedRemaining: restPausedRemaining, nextRestSeconds: nextRest)
    }

    private var trainingContent: some View {
        VStack(spacing: 14) {
            movedTrainingNotice
            if hasFinished && !isFuture && !log.exercises.isEmpty {
                // #14：从「修改今日训练」进来时明确告诉用户当前是勘误模式、改完怎么保存。
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "pencil.circle.fill").foregroundStyle(ClubBrand.accent)
                    Text("正在重新编辑已完成的训练，改完点右上角「保存」")
                        .bojiFont(.label).foregroundStyle(BojiColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(ClubBrand.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: BojiRadius.inner, style: .continuous))
            }
            if isPreWorkoutPreview {
                preWorkoutPreviewContent
            } else {
                if !isFuture && !log.exercises.isEmpty { trainingProgressSummary }
                trainingStartControls
                ClubInlineGuide(step: "first_set", message: "点重量或次数填写实际数值，做完一组再点完成。")

                emptyTrainingContent
                trainingExerciseList
            }
        }
    }

    @ViewBuilder private var preWorkoutPreviewContent: some View { EmptyView() }

    /// BUILD170：进度按「块」算——力量算组数，每段有氧/跑步算一块，不再把一段 20 分钟有氧算成「1 组」。
    private var blockProgress: (title: String, done: Int, total: Int) {
        let strength = log.bojiStrengthSetProgress
        let cardio = log.exercises.filter(\.isCardioExercise)
        let cardioDone = cardio.filter { $0.sets.contains(where: \.validCompletion) }.count
        var parts: [String] = []
        if strength.total > 0 { parts.append("已完成 \(strength.done)/\(strength.total) 组") }
        if !cardio.isEmpty { parts.append("有氧 \(cardioDone)/\(cardio.count)") }
        return (parts.isEmpty ? "已完成 0/0 组" : parts.joined(separator: "  "), strength.done + cardioDone, strength.total + cardio.count)
    }

    /// 顶部进度卡（BUILD186）：左边部位 + 一行状态，右边完成环。
    /// 原来五行（标题、状态行、进度条、「智能组间休息」开关行、「完成首组后可保存」提示行），开练那一刻一个都用不上；
    /// 「负重训练量 2840 kg×次」这种单位也看不懂。现在固定两行、高度不变，智能休息开关放进右上角 ⋯。
    @ViewBuilder private var trainingProgressSummary: some View {
        let progress = blockProgress
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    BojiHaptics.tick()
                    titleDraft = log.workoutTitle ?? ""
                    showTitleEditor = true
                } label: {
                    HStack(spacing: 5) {
                        Text(summaryTitle)
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Image(systemName: "pencil")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(BojiColor.textTertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("训练标题 \(summaryTitle)，点按修改")
                HStack(spacing: 8) {
                    if !hasFinished && log.workoutStartedAt == nil && log.completedSets == 0 && Calendar.current.isDateInToday(selectedDate) {
                        Button {
                            BojiHaptics.tick()
                            _ = store.beginWorkout(on: selectedDate)
                            updateActivity()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "play.fill").font(.system(size: 9, weight: .bold))
                                Text("开始计时").font(.system(size: 13, weight: .semibold))
                            }
                            .foregroundStyle(BojiColor.invertedInk)
                            .padding(.horizontal, 11)
                            .frame(height: 26)
                            .bojiProminentGlass(in: Capsule(), interactive: true)
                        }
                        .buttonStyle(.bojiTap)
                    } else {
                        Circle()
                            .fill(hasFinished ? BojiColor.textTertiary : BojiColor.emerald)
                            .frame(width: 6, height: 6)
                        Text(summaryStatus)
                            .font(.system(size: 13, weight: .medium).monospacedDigit())
                            .foregroundStyle(BojiColor.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    if hasFinished, let sid = day.activeWorkoutSessionID ?? day.workoutSessions?.last(where: { $0.cancelledAt == nil })?.id {
                        NavigationLink {
                            // 一天多练时先列当天每一场，否则入口只会把最近一场当成「训练记录」。
                            if ClubWorkoutSummaryRules.available(state: store.state, date: selectedDate).count > 1 {
                                ClubDaySessionListView(date: selectedDate)
                            } else {
                                ClubWorkoutSummaryView(date: selectedDate, sessionID: sid)
                            }
                        } label: {
                            HStack(spacing: 2) {
                                Text("查看训练记录")
                                Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold))
                            }
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                        }
                        .buttonStyle(.bojiTap)
                    }
                }
                .frame(height: 26)
                .transaction { $0.animation = nil }
            }
            Spacer(minLength: 8)
            WorkoutProgressRing185(done: progress.done, total: progress.total)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: BojiRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: BojiRadius.card, style: .continuous).strokeBorder(BojiColor.outline, lineWidth: 0.5))
    }

    /// 导航标题：自定义标题优先 → 按肌群自动命名 → 空白引导占位「输入训练标题」。
    private var navBarTitle: String {
        if let custom = log.workoutTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            return custom
        }
        let auto = B184DayFocus.title(log.exercises.filter { !$0.sets.isEmpty })
        return auto.isEmpty ? "输入训练标题" : auto
    }

    /// 「胸、三头」或用户自定义标题；全是有氧时是「有氧」。
    private var summaryTitle: String {
        if let custom = log.workoutTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            return custom
        }
        let title = B184DayFocus.title(log.exercises.filter { !$0.sets.isEmpty })
        return title.isEmpty ? "今天的训练" : title
    }

    /// 「进行中  14:02 开始  容量 2,840 kg」。
    private var summaryStatus: String {
        var parts: [String] = []
        parts.append(log.workoutSavedAt != nil ? "已保存" : (log.workoutEndedAt != nil ? "待保存" : "进行中"))
        if let start = log.workoutStartedAt { parts.append(start.formatted(date: .omitted, time: .shortened) + " 开始") }
        if log.volume > 0 { parts.append("容量 " + log.volume.formatted(.number.precision(.fractionLength(0))) + " kg") }
        else if log.timedSeconds >= 60 { parts.append("计时 \(log.timedSeconds / 60) 分钟") }
        return parts.joined(separator: "  ")
    }

    @ViewBuilder private var movedTrainingNotice: some View {
        if let original = day.movedFromDate {
                Text("今天提前执行了 \(original) 的训练安排，原日期不会重复待练。")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
    }

    @ViewBuilder private var trainingPurpose: some View {
        PlanDayPurposeView(dateKey: ClubDates.key(selectedDate), day: day)
    }

    @ViewBuilder private var workoutSessionPicker: some View {
        if let sessions = day.workoutSessions, sessions.count > 1 {
                Picker("当天训练", selection: Binding<UUID?>(get: { day.activeWorkoutSessionID }, set: { id in if let id { _ = store.selectWorkoutSession(id, on: selectedDate) } })) {
                    ForEach(Array(sessions.enumerated()), id: \.element.id) { index, session in
                        Text("第 \(index + 1) 场（\(session.savedAt == nil ? "待确认" : "已确认")）").tag(Optional(session.id))
                    }
                }.pickerStyle(.menu)
                if let id = day.activeWorkoutSessionID, EmptyWorkoutSessionRules.canRemove(id, from: day) {
                    Button("删除这次空白训练", role: .destructive) { _ = store.removeEmptyWorkoutSession(id, on: selectedDate) }.buttonStyle(DestructiveButton())
                }
            }
    }

    @ViewBuilder private var additionalWorkoutMenu: some View {
        let inProgress = log.workoutStartedAt != nil && log.workoutEndedAt == nil && log.workoutSavedAt == nil
        if !isFuture && !log.exercises.isEmpty && !inProgress && !day.hasUnconfirmedTraining {
                Menu("同日再练一场") {
                    Button("新建空白训练") { if store.addWorkoutSession(on: selectedDate, copyPlan: false) { restEnd = nil } }
                    Button("复制当前动作，清空完成标记") { if store.addWorkoutSession(on: selectedDate, copyPlan: true) { restEnd = nil } }
                    if ClubDates.calendar.isDateInToday(selectedDate), AdvanceRules217.canReceiveToday(store.state),
                       !AdvanceRules217.dates(after: selectedDate, state: store.state).isEmpty {
                        Button("提前到今天") { showAdvance = true }
                    }
                }.font(.caption)
            }
    }

    @ViewBuilder private var trainingStartControls: some View {
        if isFuture {
            Text("这是未来的训练计划。可以安排动作和目标组数，到了当天再勾选完成。")
                .font(.subheadline).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var trainingTimingHelp: some View {
        EmptyView()
    }

    private func loadWorkoutPack(_ pack: ManualPlanTemplate) {
        guard store.requireMemberWrite(.addToPlan, retry: {}) else { return }
        let draft = BojiWorkoutPreviewSheet.draftExercises(from: pack)
        guard !draft.isEmpty else { return }
        if store.applyPlanPackDraft(draft, on: selectedDate, mode: .append, assignDayOwner: true) {
            if let firstID = draft.first?.id {
                expandedExerciseIDs.insert(firstID)
            }
            if finishReviewDurationMinutes == nil {
                finishReviewDurationMinutes = 45
            }
            BojiHaptics.success()
        }
    }

    @ViewBuilder private var emptyTrainingContent: some View {
        if log.exercises.isEmpty {
            let packs = Array(store.syncedPlanTemplates().prefix(6))
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("安排训练内容")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(BojiColor.textPrimary)
                    Text("选一个常用训练包，或自由添加力量与有氧动作。")
                        .font(.subheadline)
                        .foregroundStyle(BojiColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 4)

                VStack(spacing: 10) {
                    workoutSetupActionRow(
                        symbol: "square.stack.3d.up.fill",
                        tint: BojiColor.actionBlue,
                        title: "从训练包载入",
                        subtitle: packs.isEmpty ? "使用常用模板快速填入整场动作" : "已有 \(store.syncedPlanTemplates().count) 套训练包，点选即填入"
                    ) {
                        showWorkoutPackPicker = true
                    }

                    workoutSetupActionRow(
                        symbol: "dumbbell.fill",
                        tint: BojiColor.emerald,
                        title: "挑选力量动作",
                        subtitle: "从动作库选择一个或多个动作"
                    ) {
                        showLibrary = true
                    }

                    workoutSetupActionRow(
                        symbol: "figure.run",
                        tint: Color.orange,
                        title: "添加跑步或有氧",
                        subtitle: "跑步机、户外跑、单车、爬坡机"
                    ) {
                        showAddCardio = true
                    }
                }

                if !packs.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("一键载入常用训练包")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(BojiColor.textSecondary)
                            .padding(.horizontal, 4)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(packs) { pack in
                                    BojiPackPosterCard(pack: pack, width: 112) {
                                        loadWorkoutPack(pack)
                                    }
                                }
                            }
                            .padding(.horizontal, 2)
                        }
                    }
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
    }

    private func workoutSetupActionRow(
        symbol: String,
        tint: Color,
        title: String,
        subtitle: String,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            BojiHaptics.tick()
            action()
        } label: {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 38, height: 38)
                    .background(tint.opacity(0.12), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                    Text(subtitle)
                        .font(.system(size: 13))
                        .foregroundStyle(BojiColor.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(BojiColor.textTertiary)
            }
            .padding(14)
            .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(BojiColor.borderHairline, lineWidth: 0.5)
            )
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.bojiTap)
    }

    private var addTrainingCapsules: some View { EmptyView() }
    private var quickCardioMenu: some View { EmptyView() }

    @ViewBuilder private var trainingExerciseList: some View {
        VStack(spacing: 14) {
            ForEach(Array(log.exercises.enumerated()), id: \.element.id) { _, exercise in
                TrainingExerciseCard(
                    exercise: exercise,
                    date: selectedDate,
                    expandedIDs: $expandedExerciseIDs,
                    restEnd: $restEnd,
                    completeRequest: $completeRequest,
                    keypad: keypad,
                    liveHeartRate: liveHeartRate,
                    onRestStarted: { seconds, reason, exID, setID in
                        persistElapsedRestIfNeeded()
                        restPlannedSeconds = seconds
                        activeRestReason = reason
                        restHeartAutoExtendCount = 0
                        restManuallyAdjusted = false
                        restStartHeartRate = liveHeartRate
                        heartRateRecoveredNotified = false
                        restStartedAt = Date()
                        restAnchor = (exerciseID: exID, setID: setID)
                    },
                    onWeightEdited: {
                        watchSyncRef?.syncPlan(from: store, on: selectedDate)
                    },
                    onAddNew: { showLibrary = true }
                )
                // 长按卡片再拖即换位。只加 draggable/dropDestination，不加 tap 手势，
                // 否则会和卡片内的填写、完成勾选抢事件。
                .draggable(exercise.id.uuidString) { exerciseDragPreview(exercise) }
                .dropDestination(for: String.self) { items, _ in
                    moveExercise(items.first, onto: exercise.id)
                } isTargeted: { targeted in
                    if targeted {
                        dropTargetExerciseID = exercise.id
                    } else if dropTargetExerciseID == exercise.id {
                        dropTargetExerciseID = nil
                    }
                }
                .overlay { exerciseDropHighlight(exercise) }
                .id("exercise-card-\(exercise.id)")
            }
        }
    }

    /// 拖动时跟随手指的小卡片：只露图标与动作名，避免整张大卡片盖住列表。
    private func exerciseDragPreview(_ exercise: Exercise) -> some View {
        HStack(spacing: 7) {
            Image(systemName: exercise.isCardioExercise ? "figure.run" : "dumbbell.fill")
                .font(.system(size: 13, weight: .semibold))
            Text(exercise.displayName)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
        }
        .foregroundStyle(BojiColor.textPrimary)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .clubFloatingGlass(in: Capsule())
    }

    /// 落点提示：目标卡片描一圈品牌色。比插入线克制，也不用判断卡片上下半区——
    /// 卡片高度会随展开态变化，按高度判断落点前后会错位。
    @ViewBuilder private func exerciseDropHighlight(_ exercise: Exercise) -> some View {
        if dropTargetExerciseID == exercise.id {
            RoundedRectangle(cornerRadius: ClubUI.cardRadius, style: .continuous)
                .strokeBorder(ClubBrand.accent.opacity(0.7), lineWidth: 2)
                .allowsHitTesting(false)
        }
    }

    /// 把拖起的动作放进目标卡片所在的槽位。
    /// 松手即写盘，走的是「更多 → 调整动作顺序」同一个 store 接口，
    /// 顺序会同步到实时活动、Apple Watch 与训练包预览。
    private func moveExercise(_ raw: String?, onto targetID: UUID) -> Bool {
        defer { dropTargetExerciseID = nil }
        guard let raw, let draggedID = UUID(uuidString: raw), draggedID != targetID else { return false }
        let currentOrder = log.exercises.map(\.id)
        guard let from = currentOrder.firstIndex(of: draggedID),
              let to = currentOrder.firstIndex(of: targetID) else { return false }
        var reordered = currentOrder
        reordered.move(fromOffsets: IndexSet(integer: from), toOffset: from < to ? to + 1 : to)
        guard reordered != currentOrder else { return false }
        guard store.reorderExercises(orderedIDs: reordered, on: selectedDate) else {
            actionError = store.takeMessage(fallback: "动作顺序未能保存，请重试。")
            return false
        }
        // 与「调整动作顺序」弹层保持一致：顺序变了，手表计划与实时活动要同步刷新。
        watchSyncRef?.syncPlan(from: store, on: selectedDate)
        updateActivity()
        BojiHaptics.success()
        return true
    }

    @ViewBuilder private var healthLink: some View {
        if log.completedSets > 0 && !isFuture { WorkoutHealthLinkCard(date: selectedDate) }
    }

    @ViewBuilder private var trainingFooter: some View { EmptyView() }

    @Environment(\.dynamicTypeSize) private var restTypeSize

    private var canCompleteSetFromToolbar: Bool {
        guard !isFuture else { return false }
        return log.exercises.contains { exercise in
            exercise.sets.contains { $0.reps > 0 && !$0.validCompletion }
        }
    }

    /// 全部组已完成（含热身组以外的全部正式组）。
    private var allSetsDone: Bool {
        guard !isFuture, log.totalSets > 0 else { return false }
        return log.completedSets >= log.totalSets
    }

    private func requestCompleteCurrentSet() {
        guard !isFuture, let pending = nextPending else { return }
        if !expandedExerciseIDs.contains(pending.exercise.id) {
            expandedExerciseIDs.insert(pending.exercise.id)
        }
        jumpToExerciseID = pending.exercise.id
        completeRequest = WorkoutCompleteRequest(exerciseID: pending.exercise.id, setID: pending.set.id)
        BojiHaptics.tick()
    }

    private func endRest() {
        if smartRestEnabled {
            let anchoredName = restAnchor.flatMap { anchor in
                log.exercises.first(where: { $0.id == anchor.exerciseID })?.displayName
            } ?? smartRestTargetExercise?.displayName
            if let name = anchoredName, !name.isEmpty, let started = restStartedAt {
                let elapsed = Int(Date().timeIntervalSince(started).rounded())
                if restManuallyAdjusted, elapsed >= 15 {
                    BojiSmartRest.recordAdjustment(exerciseName: name, resultingPlannedSeconds: elapsed)
                } else {
                    BojiSmartRest.recordSkip(exerciseName: name, elapsedSeconds: elapsed, plannedSeconds: restPlannedSeconds)
                }
            }
        }
        restManuallyAdjusted = false
        persistElapsedRestIfNeeded()
        restEnd = nil; restPausedRemaining = nil
        ClubRestStorage.savePaused(nil, owner: restOwnerID ?? 0, date: selectedDate, sessionID: day.activeWorkoutSessionID)
    }

    private var futurePlanSaveDock: some View {
        VStack(spacing: 10) {
            Text("\(log.exercises.count) 个动作  \(log.totalSets) 组计划").bojiFont(.label).foregroundStyle(BojiColor.textSecondary)
            Button("保存训练计划") { if store.saveWorkoutPlan(on:selectedDate) { planFeedback &+= 1 } }
                .buttonStyle(BojiButtonStyle(kind: .primary))
            Text("只保存动作和目标数值，未来日期不能确认完成。")
                .bojiFont(.label).foregroundStyle(BojiColor.textSecondary)
        }
        .padding(.horizontal, ClubUI.pageInset)
        .padding(.top, BojiSpace.general)
        .padding(.bottom, 10)
        .background(.regularMaterial)
        .overlay(alignment: .top) { Rectangle().fill(BojiColor.cardSurface.opacity(0.75)).frame(height: 1) }
    }



}

/// #9：只有这个小视图订阅手表实时心率，变化时把数值交回训练页；训练页本身不再随心率整页重算。
/// v13 #10：组间休息期间按 1 bpm 精度实时回传，让心跳动画与心率数字丝滑联动；非休息期间保持 3 bpm 节流。
private struct WorkoutHeartRateRelay: View {
    @EnvironmentObject private var watchSync: BojiWatchSyncService
    @Binding var bpm: Int
    var isResting: Bool = false
    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .bojiOnChange(of: watchSync.liveHeartRateBPM, initial: true) { _, value in
                let threshold = isResting ? 1 : 3
                if abs(value - bpm) >= threshold || (value == 0) != (bpm == 0) { bpm = value }
            }
            .bojiOnChange(of: isResting) { _, resting in
                if resting { bpm = watchSync.liveHeartRateBPM }
            }
    }
}

private struct TrainingExerciseCard: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let exercise: Exercise
    let date: Date
    @Binding var expandedIDs: Set<UUID>
    @State private var activeSetID: UUID?
    @State private var quickAdjustSetID: UUID?
    @State private var editingSetID: UUID?
    @State private var editingWeight = true
    @State private var completeAfterEdit: UUID?
    @State private var pendingTimerSet: TrainingSet?
    @State private var setError: String?
    @State private var exerciseFeedback = 0
    @State private var weightStep = 2.5
    @State private var completionFeedback = 0
    @State private var autoStartFeedback = 0
    @State private var confirmingExerciseRemoval = false
    @State private var replacingExercise: Exercise?
    @State private var explainCompletedReplacement = false
    @State private var actionError: String?
    private let onAddNew: () -> Void
    private let liveHeartRate: Int
    private let onRestStarted: ((Int, String?, UUID, UUID) -> Void)?
    private let onWeightEdited: (() -> Void)?
    @State private var timedSet: TrainingSet?
    @State private var editingCardioSet: TrainingSet?
    @State private var showHistoryDetail = false
    @State private var kindSetID: UUID?
    @State private var cachedPreviousSets: [TrainingSet] = []
    @AppStorage("training.rest.seconds") private var restSeconds = 60
    @AppStorage("training.rest.smartEnabled") private var smartRestEnabled = true
    @Binding var restEnd: Date?
    @Binding var completeRequest: WorkoutCompleteRequest?
    @ObservedObject var keypad: WorkoutKeypadModel

    init(exercise: Exercise, date: Date, expandedIDs: Binding<Set<UUID>>, restEnd: Binding<Date?>, completeRequest: Binding<WorkoutCompleteRequest?>,
         keypad: WorkoutKeypadModel, liveHeartRate: Int = 0, onRestStarted: ((Int, String?, UUID, UUID) -> Void)? = nil, onWeightEdited: (() -> Void)? = nil, onAddNew: @escaping () -> Void) {
        self.exercise = exercise
        self.date = date
        self._expandedIDs = expandedIDs
        self._restEnd = restEnd
        self._completeRequest = completeRequest
        self._keypad = ObservedObject(wrappedValue: keypad)
        self.liveHeartRate = liveHeartRate
        self.onRestStarted = onRestStarted
        self.onWeightEdited = onWeightEdited
        self.onAddNew = onAddNew
    }

    private var plan: Bool { ClubDates.isFuture(date) }

    private func lastTime(_ index: Int) -> TrainingSet? {
        cachedPreviousSets.indices.contains(index) ? cachedPreviousSets[index] : nil
    }

    /// 存储里这一组的最新值（行里拿到的可能是上一帧的旧快照）。
    private func latestSet(_ id: UUID) -> TrainingSet? {
        store.log(for: date).trainingLog.exercises.first(where: { $0.id == exercise.id })?.sets.first(where: { $0.id == id })
    }

    /// BUILD216 #13：当前动作下一组待完成的序号；只有这一组继承上一已完成组的重量和次数预填。
    private var nextPendingSetIndex: Int? {
        exercise.sets.firstIndex(where: { !$0.validCompletion })
    }

    private func previousSetForHint(before index: Int, target: TrainingSet) -> TrainingSet? {
        let prefix = exercise.sets.prefix(index).filter {
            $0.validCompletion && ($0.durationSeconds == nil) == (target.durationSeconds == nil)
        }
        if target.setKind != .warmup, let working = prefix.last(where: { $0.setKind != .warmup }) {
            return working
        }
        return prefix.last
    }

    /// 仅对紧邻的下一待完成组返回本场上一组提示，后续未完成组不整列预填。
    private func previousSetForNextOnlyHint(before index: Int, target: TrainingSet) -> TrainingSet? {
        guard index == nextPendingSetIndex else { return nil }
        return previousSetForHint(before: index, target: target)
    }

    // MARK: BUILD186：自带键盘

    private func openKeypad(_ set: TrainingSet, index: Int, field: WorkoutKeypadTarget.Field) {
        if keypad.target?.setID != set.id { keypad.persistIfEdited(store: store, date: date, plan: plan) }
        let last = lastTime(index).flatMap { ($0.durationSeconds == nil) == (set.durationSeconds == nil) ? $0 : nil }
        let prev = previousSetForNextOnlyHint(before: index, target: set)
        let showWeight = exercise.showsWeightInput
        let unit = exercise.effectiveWeightUnit
        let targetField: WorkoutKeypadTarget.Field = (set.durationSeconds != nil || !showWeight) ? .amount : field
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
            keypad.open(exerciseID: exercise.id, set: set, field: targetField,
                        hint: WorkoutSetHint.make(set: set, lastTime: last, previousInSession: prev, plan: plan, showWeight: showWeight, unit: unit),
                        plan: plan, showWeight: showWeight, unit: unit)
        }
    }

    /// 点组行右边的圈。正在用键盘编辑这一组时等于按「完成本组」；否则用已填的数（没填就用浅灰提示值）完成 / 撤销。
    private func tapComplete(_ set: TrainingSet, index: Int) {
        if keypad.target?.setID == set.id { keypad.requestCommit(); return }
        // v28 P2-1：编辑第 1 组时直接点第 2 组的勾选，先提交第 1 组的未保存改动，避免丢字。
        if keypad.target != nil { keypad.persistIfEdited(store: store, date: date, plan: plan) }
        guard let latest = latestSet(set.id) else { return }
        let showWeight = exercise.showsWeightInput
        let unit = exercise.effectiveWeightUnit
        if plan { openKeypad(latest, index: index, field: showWeight ? .weight : .amount); return }
        if latest.validCompletion {
            var value = latest; value.completed = false
            _ = toggleSet(latest, updated: value)
            return
        }
        let last = lastTime(index).flatMap { ($0.durationSeconds == nil) == (latest.durationSeconds == nil) ? $0 : nil }
        let prev = previousSetForNextOnlyHint(before: index, target: latest)
        let hint = WorkoutSetHint.make(set: latest, lastTime: last, previousInSession: prev, plan: false, showWeight: showWeight, unit: unit)
        var draft = TrainingSetDraft125(latest, unit: unit)
        if !showWeight { draft.weight = "" }
        else if draft.weight.isEmpty, let ghost = hint.weight { draft.weight = ghost }
        if draft.amount.isEmpty, let ghost = hint.amount { draft.amount = ghost }
        do {
            let value = try draft.saved(over: latest, completed: true, allowEmptyWeight: !showWeight, unit: unit)
            if toggleSet(latest, updated: value) {
                if !BojiPRMarks196.shared.contains(value.id) { BojiHaptics.latch() }
            }
        } catch {
            // 缺数：直接把键盘打开到缺的那一格。
            BojiHaptics.warning()
            let issue = draft.issue(over: latest, allowEmptyWeight: !showWeight, unit: unit) ?? .amount(empty: true)
            openKeypad(latest, index: index, field: (issue.isWeight && showWeight) ? .weight : .amount)
        }
    }

    /// 键盘里按了「完成本组 / 保存」。
    private func commitFromKeypad() {
        guard let target = keypad.commitTarget, target.exerciseID == exercise.id,
              let latest = latestSet(target.setID) else { return }
        switch keypad.draftResult(over: latest, completed: !plan, plan: plan) {
        case .failure(let issue):
            BojiHaptics.warning()
            keypad.switchField(issue.isWeight ? .weight : .amount)
        case .success(let value):
            if plan || latest.validCompletion {
                // 计划目标 / 修改已完成的组：只保存数值。
                guard rowSave(latest, value) else { return }
                keypad.persistIfEdited(store: store, date: date, plan: plan)
                if plan { advanceKeypad(after: latest.id) } else { keypad.close() }
                return
            }
            guard toggleSet(latest, updated: value) else { return }
            // v11 #21：破纪录已触发连击强震；普通组才补一次 latch，避免触感打架。
            if !BojiPRMarks196.shared.contains(value.id) { BojiHaptics.latch() }
            // 开始休息了：键盘收起，底部换成休息台（「下一组 … 修改」随时再进键盘）。没有休息就直接跳到下一组。
            if restEnd != nil { withAnimation(.easeOut(duration: 0.2)) { keypad.close() } }
            else { advanceKeypad(after: latest.id) }
        }
    }

    private func advanceKeypad(after setID: UUID) {
        let sets = store.log(for: date).trainingLog.exercises.first(where: { $0.id == exercise.id })?.sets ?? exercise.sets
        guard let from = sets.firstIndex(where: { $0.id == setID }),
              let nextIndex = sets.indices.first(where: { $0 > from && (plan || !sets[$0].validCompletion) }) else {
            withAnimation(.easeOut(duration: 0.2)) { keypad.close() }
            return
        }
        openKeypad(sets[nextIndex], index: nextIndex, field: exercise.showsWeightInput ? .weight : .amount)
    }
    /// 多个动作可以同时展开；已展开的再点收起，不影响其他动作。
    private var expanded: Bool { expandedIDs.contains(exercise.id) }
    private func toggleExpanded() {
        // 收起正在用键盘编辑的这张卡：先把输入写回、收起键盘。
        if expanded, keypad.target?.exerciseID == exercise.id {
            keypad.persistIfEdited(store: store, date: date, plan: plan)
            keypad.close()
        }
        withAnimation(reduceMotion ? nil : BojiMotion.cardExpand(reduceMotion: reduceMotion)) {
            if expanded { expandedIDs.remove(exercise.id) } else { expandedIDs.insert(exercise.id) }
        }
    }

    private var completed: Int { exercise.sets.filter(\.validCompletion).count }
    private var stepKey: String { "training.weight.step." + (exercise.libraryID ?? exercise.customExerciseID?.uuidString ?? exercise.name) }
    /// 删除一组（左滑、长按、组类型面板共用）。
    private func deleteSet(_ set: TrainingSet) {
        if keypad.target?.setID == set.id { keypad.close() }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            store.removeSet(set.id, exerciseID: exercise.id, on: date)
            if activeSetID == set.id { activeSetID = nil }
            if editingSetID == set.id { editingSetID = nil }
            if kindSetID == set.id { kindSetID = nil }
        }
    }

    /// “之前的锻炼”单元格文字：重量×次数，计时动作显示秒。没有记录返回 nil。
    private func previousLabel(_ set: TrainingSet?) -> String? {
        guard let set, set.validCompletion else { return nil }
        if let seconds = set.durationSeconds { return "\(seconds)秒" }
        let weight = set.weight.formatted(.number.precision(.fractionLength(0...1)))
        return set.weight > 0 ? "\(weight)kg×\(set.reps)" : "\(set.reps)次"
    }

    private func previousSet(before index: Int) -> TrainingSet? {
        exercise.sets.prefix(index).last(where: { $0.validCompletion })
    }

    var body: some View {
        Group {
            if expanded { expandedCard } else {
                TrainingCollapsedExerciseCard(
                    exercise: exercise,
                    completed: completed,
                    moreMenu: AnyView(moreMenu),
                    toggle: toggleExpanded
                )
            }
        }
        // 键盘的「完成本组」：挂在收起 / 展开共同的父层上。
        .bojiOnChange(of: keypad.commitToken) { _, _ in commitFromKeypad() }
        .sheet(item: $replacingExercise) { original in
            ReplaceWorkoutExerciseView(original: original, date: date) { restEnd = nil }
        }
        .sheet(item: $timedSet) { set in
            TimedTrainingSetView(date: date, exerciseID: exercise.id, original: set) { updated in toggleSet(set, updated: updated) }
        }
        .sheet(item: $editingCardioSet) { set in
            TrainingCardioSetEditorSheet(
                date: date,
                exerciseTitle: exercise.displayName,
                original: set,
                isPlanTarget: ClubDates.isFuture(date),
                save: { updated in toggleSet(set, updated: updated) }
            )
        }
        .confirmationDialog("删除这个动作及全部训练组？", isPresented: $confirmingExerciseRemoval, titleVisibility: .visible) {
            Button("删除动作", role: .destructive) {
                if store.removeExercise(exercise.id, on: date) { restEnd = nil }
                else { actionError = store.takeMessage(fallback: "动作未能删除。原记录保留，请重试。") }
            }
            Button("取消", role: .cancel) { }
        }
        // F13：更换动作的提示挂在收起/展开共同父层，收起状态下也能弹出。
        .confirmationDialog("这个动作已经练完", isPresented: $explainCompletedReplacement, titleVisibility: .visible) {
            Button("添加其他动作", action: onAddNew)
            Button("继续查看", role: .cancel) { }
        } message: {
            Text("已完成的组保留在原动作下；如需更换请先取消勾选。")
        }
        .alert("操作未完成", isPresented: Binding(get: { actionError != nil }, set: { if !$0 { actionError = nil } })) {
            Button("知道了", role: .cancel) { actionError = nil }
        } message: {
            Text(actionError ?? "请重试。")
        }
    }

    private var expandedCard: some View {
        VStack(alignment: .leading, spacing: BojiSpace.tightRow) {
            TrainingExerciseHeader(
                exercise: exercise,
                completed: completed,
                expanded: expanded,
                moreMenu: AnyView(moreMenu),
                toggle: toggleExpanded,
                titleAccessory: exercise.isCardioExercise ? nil : AnyView(ExerciseDemoButton(exercise: exercise, inlineTextStyle: true)),
                secondaryChips: exercise.isCardioExercise ? nil : AnyView(headerChips)
            )

            if showHistoryDetail && !exercise.isCardioExercise {
                let historySet = cachedPreviousSets.last(where: { $0.validCompletion && $0.setKind != .warmup })
                    ?? cachedPreviousSets.last(where: \.validCompletion)
                    ?? store.lastCompletedSet(matching: exercise, before: date)
                VStack(alignment: .leading, spacing: 8) {
                    if let history = historySet {
                        HStack {
                            Label("上次记录参考", systemImage: "clock.arrow.circlepath")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(BojiColor.textPrimary)
                            Spacer()
                            let histUnit = exercise.effectiveWeightUnit
                            Text(history.durationSeconds.map { "\($0) 秒" } ?? (history.weight > 0 ? "\(histUnit.formatDisplay(history.weight)) \(histUnit.label) × \(history.reps) 次" : "自重 × \(history.reps) 次"))
                                .font(.subheadline.weight(.bold).monospacedDigit())
                        }
                        .padding(10)
                        .background(BojiColor.textPrimary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    } else {
                        Text("首次记录这个动作，稳步完成当前组数后将自动建立基准。")
                            .font(.caption)
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                    HStack(spacing: 12) {
                        Label(exercise.muscle.isEmpty ? "综合肌群" : exercise.muscle, systemImage: "figure.strengthtraining.traditional")
                        if let equip = exercise.equipment, !equip.isEmpty {
                            Label(equip, systemImage: "dumbbell")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(BojiColor.textSecondary)
                }
                .padding(.vertical, 4)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if exercise.isRunningExercise {
                BojiRunWorkoutRowCard(exercise: exercise, date: date)
            } else if exercise.isCardioExercise {
                BojiCardioWorkoutCard(exercise: exercise, date: date) { original, updated in
                    toggleSet(original, updated: updated)
                }
                if let setError {
                    Label(setError, systemImage: "exclamationmark.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.red)
                        .padding(.top, 2)
                }
            } else {
                setTable

                // BUILD216 #14：原先空的 Group 挂载 .frame(maxWidth: .infinity) 会被 SwiftUI 透传给 0 个子节点而塌缩为 0 宽，
                // 导致「添加一组」靠左。改为有错误显示错误、无错误用 Spacer(minLength: 0) 稳定把按钮推到最右。
                HStack(alignment: .center, spacing: 10) {
                    if let setError {
                        Label(setError, systemImage: "exclamationmark.circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.red)
                            .lineLimit(2)
                            .minimumScaleFactor(0.85)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .transition(.opacity)
                    } else {
                        Spacer(minLength: 0)
                    }
                    Button {
                        store.addSet(exerciseID: exercise.id, on: date)
                    } label: {
                        ClubInlineActionLabel(title: "添加一组", symbol: "plus")
                    }
                    .buttonStyle(.bojiTap)
                    .layoutPriority(1)
                }
                .frame(maxWidth: .infinity, minHeight: 36)
                .animation(.easeOut(duration: 0.2), value: setError)

                // BUILD182 #7：加重建议原来插在组表上方，最后一组一完成整张卡变高、手指下的那一行被往下推。
                // 现在放到卡片最底部：出现时只往下长，上面的组行不动。
                suggestionBand
                    .transition(.opacity)
            }
        }
        .padding(BojiSpace.workoutCardInset)
        .frame(maxWidth: .infinity, alignment: .leading)
        // BUILD186：实色卡 + 发丝线（原来是玻璃，格子的浅底叠在玻璃上发灰发脏）。
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: BojiRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: BojiRadius.card, style: .continuous).strokeBorder(BojiColor.outline, lineWidth: 0.5))
        // #17：只在「增删组」时做过渡动画。原来整张卡还挂了 value: activeSetID 的 easeInOut，
        // 每完成一组 activeSetID 变化 → 同一帧里的键盘收起、底栏切换、建议条出现全部被做成动画，卡片就会上下跳一下。
        .clubMotion(value: exercise.sets.count)
        .bojiFeedback(.success, trigger: completionFeedback)
        .clubSuccessFeedback("这个动作已完成", trigger: exerciseFeedback)
        .onAppear {
            let saved = UserDefaults.standard.double(forKey: stepKey)
            let validSteps = exercise.effectiveWeightUnit.stepOptions
            weightStep = validSteps.contains(saved) ? saved : exercise.effectiveWeightUnit.defaultStep
            // BUILD178g：「上次同动作」的查找只在下面的 .task 里做一次（原来 onAppear 和 task 各做一遍）。
            completeRequestedSet()
        }
        .task(id: "\(exercise.id.uuidString)-\(ClubDates.key(date))-\(store.state.days.count)-\(store.log(for: date).confirmedWorkoutSessions.count)") {
            cachedPreviousSets = store.previousSessionSets(matching: exercise, before: date) ?? []
        }
        .bojiOnChange(of: completeRequest?.id) { _, _ in
            completeRequestedSet()
        }
        .bojiOnChange(of: weightStep) { _, value in UserDefaults.standard.set(value, forKey: stepKey) }
        .clubSuccessFeedback("已自动开始训练", trigger: autoStartFeedback)
    }

    /// 底部操作栏「完成本组」：复用 tapComplete（自动带入上组/上次提示值，缺值时直接打开键盘到缺项）。
    private func completeRequestedSet() {
        guard let request = completeRequest, request.exerciseID == exercise.id,
              let idx = exercise.sets.firstIndex(where: { $0.id == request.setID }) else { return }
        let set = exercise.sets[idx]
        guard !set.validCompletion else { completeRequest = nil; return }
        guard editingSetID != set.id else { return }
        completeRequest = nil
        tapComplete(set, index: idx)
    }

    /// v13 #9：动作要领已移至第一行动作名旁；第二行保留「上次/第一次练」及单动作单位/单只×2快捷标签。
    private var headerChips: some View {
        HStack(spacing: 8) {
            let unit = exercise.effectiveWeightUnit
            Button {
                BojiHaptics.tick()
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { showHistoryDetail.toggle() }
            } label: {
                let lastSummary = cachedPreviousSets.first(where: \.validCompletion).map { "上次 " + WorkoutSetHint.short($0, unit: unit, showUnit: unit == .lbs) }
                Text(showHistoryDetail ? "收起" : (lastSummary ?? "第一次练"))
                    .monospacedDigit()
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(lastSummary != nil ? BojiColor.timerAccent : BojiColor.textSecondary)
                    .lineLimit(1)
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(showHistoryDetail ? "收起上次记录" : "查看上次记录与动作细节")

            if !exercise.isCardioExercise && exercise.showsWeightInput {
                if exercise.effectivePerSideLoad && !exercise.effectiveUnilateral {
                    Button {
                        BojiHaptics.selection()
                        store.setExerciseWeightBasis(exerciseID: exercise.id, on: date, basis: .total)
                    } label: {
                        Text("\(exercise.perSideShortLabel)×2")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(BojiColor.textSecondary)
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(BojiColor.subtleSurface, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("当前按\(exercise.perSideShortLabel)计重，容量乘二，点按切回总重")
                }
                if unit == .lbs {
                    Button {
                        BojiHaptics.selection()
                        if keypad.target?.exerciseID == exercise.id { keypad.switchUnit(to: .kg) }
                        store.setExerciseWeightUnit(exerciseID: exercise.id, on: date, unit: .kg)
                    } label: {
                        Text("lbs")
                            .font(.system(size: 11, weight: .bold).monospacedDigit())
                            .foregroundStyle(BojiColor.timerAccent)
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(BojiColor.timerAccentSoft.opacity(0.16), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("当前单位磅，点按切换公斤")
                }
            }
        }
    }

    /// 动作全部正式组完成后的轻量提示：覆盖力竭、递增试重、稳态加重、大重量及自重全部场景。
    @ViewBuilder private var suggestionBand: some View {
        let workingSets = exercise.sets.filter { $0.setKind != .warmup && $0.durationSeconds == nil }
        let doneSets = workingSets.filter(\.validCompletion)
        let failureCount = doneSets.filter { $0.setKind == .failure }.count
        if doneSets.count >= 2, doneSets.count == workingSets.count, let first = doneSets.first {
            let straight = doneSets.filter { $0.setKind != .dropSet }
            let maxWeight = doneSets.map(\.effectiveWeight).max() ?? 0
            let firstWeight = first.effectiveWeight
            let unit = exercise.effectiveWeightUnit
            let uLabel = unit.label
            let fmt: (Double) -> String = { unit.formatDisplay($0) }

            if maxWeight > 0 {
                let sameWeightDrop: Bool = {
                    guard straight.count >= 2,
                          let f = straight.first, let l = straight.last,
                          abs(f.effectiveWeight - l.effectiveWeight) <= 0.01,
                          f.effectiveReps > 0 else { return false }
                    return Double(l.effectiveReps) <= Double(f.effectiveReps) * 0.75 && (f.effectiveReps - l.effectiveReps) >= 3
                }()
                let allSameWeight = straight.count >= 2 && straight.allSatisfy { abs($0.effectiveWeight - firstWeight) <= 0.01 }
                let minReps = straight.map(\.effectiveReps).min() ?? 0
                let maxReps = straight.map(\.effectiveReps).max() ?? 0

                if failureCount > 0 || sameWeightDrop {
                    TrainingSuggestionBand(
                        symbol: "checkmark",
                        headline: "下次先稳住 \(fmt(maxWeight)) \(uLabel)",
                        detail: failureCount > 0 ? "有 \(failureCount) 组力竭" : "后程已有衰减"
                    )
                } else if maxWeight > firstWeight + 0.01 {
                    let topReps = doneSets
                        .filter { abs($0.effectiveWeight - maxWeight) <= 0.01 }
                        .map(\.effectiveReps).max() ?? 0
                    if topReps >= 8 {
                        TrainingSuggestionBand(
                            symbol: "arrow.up.right",
                            headline: "下次可从 \(fmt(maxWeight)) \(uLabel) 起",
                            detail: "顶组做满 \(topReps) 次"
                        )
                    } else {
                        TrainingSuggestionBand(
                            symbol: "arrow.up.right",
                            headline: "已探顶 \(fmt(maxWeight)) \(uLabel)",
                            detail: "下次先稳 \(fmt(maxWeight)) \(uLabel)"
                        )
                    }
                } else if allSameWeight, minReps >= 8, (maxReps - minReps) <= 2 {
                    let nextDisplay = unit.displayValue(fromKilograms: firstWeight) + (unit == .lbs ? 5.0 : weightStep)
                    TrainingSuggestionBand(
                        symbol: "arrow.up.right",
                        headline: "下次可试 \(unit.formatRawDisplay(nextDisplay)) \(uLabel)",
                        detail: "\(straight.count) 组都很稳"
                    )
                } else {
                    let currentVol = doneSets.reduce(0.0) { $0 + exercise.setVolume($1) }
                    let prevVol = cachedPreviousSets
                        .filter { $0.validCompletion && $0.setKind != .warmup && $0.durationSeconds == nil }
                        .reduce(0.0) { $0 + exercise.setVolume($1) }
                    if prevVol > 0, currentVol - prevVol >= 20 {
                        TrainingSuggestionBand(
                            symbol: "arrow.up.right",
                            headline: "较上次多举 \(Int((currentVol - prevVol).rounded())) kg",
                            detail: "状态在线"
                        )
                    } else if minReps > 0, minReps < 8 {
                        TrainingSuggestionBand(
                            symbol: "checkmark",
                            headline: "大重量完成 \(doneSets.count) 组",
                            detail: "下次继续稳住"
                        )
                    } else {
                        TrainingSuggestionBand(
                            symbol: "checkmark",
                            headline: "本动作已完成 \(doneSets.count) 组",
                            detail: "最高 \(fmt(maxWeight)) \(uLabel)"
                        )
                    }
                }
            } else {
                let totalReps = doneSets.reduce(0) { $0 + $1.effectiveReps }
                if totalReps > 0 {
                    TrainingSuggestionBand(
                        symbol: "checkmark",
                        headline: "完成 \(doneSets.count) 组，共 \(totalReps) 次",
                        detail: failureCount > 0 ? "已到力竭" : "节奏稳健"
                    )
                }
            }
        }
    }

    private var setTable: some View {
        VStack(spacing: BojiSetTable.rowSpacing) {
            if exercise.isCardioExercise {
                BojiCardioWorkoutCard(exercise: exercise, date: date) { original, updated in
                    toggleSet(original, updated: updated)
                }
            } else {
                let timed = !exercise.sets.isEmpty && exercise.sets.allSatisfy { $0.durationSeconds != nil }
                let mixed = exercise.sets.contains { $0.durationSeconds != nil } && exercise.sets.contains { $0.durationSeconds == nil }
                let isUni = exercise.effectiveUnilateral
                let isSplit = exercise.effectiveSplitSides && !timed
                // 之前的锻炼：使用缓存的上次同动作同序号组，避免滚动/输入时重复全历史扫描。
                let previousSets = cachedPreviousSets
                if isSplit {
                    let unit = exercise.effectiveWeightUnit
                    HStack(spacing: BojiSpace.tightRow) {
                        Text("组").font(.system(size: 11, weight: .medium)).foregroundStyle(BojiColor.textTertiary)
                            .frame(width: BojiSetTable.numberColumn)
                        Text("侧").font(.system(size: 11, weight: .medium)).foregroundStyle(BojiColor.textTertiary)
                            .frame(width: 24)
                        Text("单侧 \(unit.label)").font(.system(size: 11, weight: .medium)).foregroundStyle(BojiColor.textTertiary).frame(maxWidth: .infinity)
                        Text("次数").font(.system(size: 11, weight: .medium)).foregroundStyle(BojiColor.textTertiary).frame(maxWidth: .infinity)
                        Color.clear.frame(width: BojiSetTable.completeColumn, height: 1)
                    }
                    ForEach(Array(exercise.sets.enumerated()), id: \.element.id) { index, set in
                        let prevSplit = previousSetForNextOnlyHint(before: index, target: set)
                        SplitSidesSetRow28(
                            number: index + 1,
                            set: set,
                            plan: plan,
                            weightStep: weightStep,
                            weightUnit: unit,
                            ghostWeight: prevSplit.flatMap { $0.effectiveWeight > 0 ? $0.effectiveWeight : nil },
                            onSave: { updated in _ = rowSave(set, updated) },
                            onTapNumber: plan ? nil : { kindSetID = set.id },
                            onDelete: { deleteSet(set) }
                        )
                        .id("set-row-\(set.id)")
                    }
                } else {
                    let showWeight = exercise.showsWeightInput && !timed
                    let unit = exercise.effectiveWeightUnit
                    HStack(spacing: BojiSpace.tightRow) {
                        Text("组").font(.system(size: 11, weight: .medium)).foregroundStyle(BojiColor.textTertiary)
                            .frame(width: BojiSetTable.numberColumn)
                        Text("上次").font(.system(size: 11, weight: .medium)).foregroundStyle(BojiColor.textTertiary)
                            .frame(width: BojiSetTable.previousColumn, alignment: .leading)
                        if timed {
                            Text("秒").font(.system(size: 11, weight: .medium)).foregroundStyle(BojiColor.textTertiary).frame(maxWidth: .infinity)
                        } else {
                            if showWeight {
                                Text(exercise.weightColumnLabel).font(.system(size: 11, weight: .medium)).foregroundStyle(BojiColor.textTertiary).frame(maxWidth: .infinity)
                            }
                            Text(mixed ? "次 / 秒" : (isUni ? "每侧 次" : "次")).font(.system(size: 11, weight: .medium)).foregroundStyle(BojiColor.textTertiary).frame(maxWidth: .infinity)
                        }
                        Color.clear.frame(width: BojiSetTable.completeColumn, height: 1)
                    }
                    ForEach(Array(exercise.sets.enumerated()), id: \.element.id) { index, set in
                        // BUILD186：格子不是输入框了，点一下弹出底部的自带键盘。
                        // BUILD216 #13：只对紧邻的下一待完成组预填上一组重量和次数，避免后面所有组被批量预填。
                        TrainingKeypadSetRow185(
                            number: index + 1, set: set,
                            current: currentSetID == set.id, plan: plan,
                            showWeight: showWeight,
                            weightUnit: unit,
                            lastTime: previousSets.indices.contains(index) ? previousSets[index] : nil,
                            previousInSession: previousSetForNextOnlyHint(before: index, target: set),
                            keypad: keypad,
                            onEdit: { field in openKeypad(set, index: index, field: field) },
                            onToggle: { tapComplete(set, index: index) },
                            onTapNumber: plan ? nil : { kindSetID = set.id },
                            onMore: { keypad.close(); quickAdjustSetID = nil; editingWeight = true; editingSetID = set.id },
                            onDelete: { deleteSet(set) }
                        )
                        .id("set-row-\(set.id)")
                    }
                }
            }
        }
        .sheet(item: Binding(get: {
            kindSetID.flatMap { id in exercise.sets.first(where: { $0.id == id }) }
        }, set: { if $0 == nil { kindSetID = nil } })) { set in
            TrainingSetKindSheet(
                current: set.setKind,
                number: (exercise.sets.firstIndex(where: { $0.id == set.id }) ?? 0) + 1,
                onSelect: { kind in
                    var updated = set
                    updated.setKind = kind == .working ? nil : kind
                    toggleSet(set, updated: updated)
                },
                onDelete: { deleteSet(set) }
            )
        }
        .sheet(item: Binding(get: {
            editingSetID.flatMap { id in exercise.sets.first(where: { $0.id == id }) }
        }, set: { if $0 == nil { editingSetID = nil } }), onDismiss: {
            // 计时页等编辑面板完全关闭后再呈现，避免同层弹层冲突。
            completeAfterEdit = nil
            if let set = pendingTimerSet { pendingTimerSet = nil; timedSet = set }
        }) { set in
            let setIndex = exercise.sets.firstIndex(where: { $0.id == set.id }) ?? 0
            let previous = previousSet(before: setIndex)
            let history = store.lastCompletedSet(matching: exercise, before: date)
            return TrainingSetEditPanel(
                original: set,
                number: setIndex + 1,
                previous: previous,
                // 沿用上一组仅同计量单位（秒/次不互抄），且当前组未完成。
                canUsePrevious: previous.map { ($0.durationSeconds == nil) == (set.durationSeconds == nil) && !set.completed } ?? false,
                history: history,
                canUseHistory: history.map { ($0.durationSeconds == nil) == (set.durationSeconds == nil) && !set.completed } ?? false,
                weightStep: $weightStep,
                allowTimer: !ClubDates.isFuture(date), isPlanTarget: ClubDates.isFuture(date), completeOnSave: completeAfterEdit == set.id, initialWeight: editingWeight && exercise.showsWeightInput,
                showWeight: exercise.showsWeightInput,
                weightTitle: exercise.weightColumnLabel,
                weightUnit: exercise.effectiveWeightUnit,
                save: { updated in toggleSet(set, updated: updated) },
                startTimer: { completeAfterEdit = nil; pendingTimerSet = $0 },
                performDelete: {
                    store.removeSet(set.id, exerciseID: exercise.id, on: date)
                    if activeSetID == set.id { activeSetID = nil }
                    if editingSetID == set.id { editingSetID = nil }
                }
            )
        }
    }

    /// 当前组：完成一组后自动指向下一组；首屏指向第一组未完成。
    private var currentSetID: UUID? {
        activeSetID ?? exercise.sets.first(where: { !$0.validCompletion })?.id
    }

    private var moreMenu: some View {
        Menu {
            Button {
                if !exercise.sets.isEmpty && exercise.sets.allSatisfy(\.validCompletion) { explainCompletedReplacement = true }
                else { replacingExercise = exercise }
            } label: { Label("更换动作", systemImage: "arrow.triangle.2.circlepath") }
            if !exercise.isCardioExercise {
                if exercise.showsWeightInput && !exercise.sets.allSatisfy({ $0.durationSeconds != nil }) {
                    Button {
                        BojiHaptics.selection()
                        let nextUnit: ExerciseWeightUnit = exercise.effectiveWeightUnit == .kg ? .lbs : .kg
                        if keypad.target?.exerciseID == exercise.id { keypad.switchUnit(to: nextUnit) }
                        store.setExerciseWeightUnit(exerciseID: exercise.id, on: date, unit: nextUnit)
                    } label: {
                        Label(
                            exercise.effectiveWeightUnit == .lbs ? "重量单位：切回公斤 (kg)" : "重量单位：切换为磅 (lbs)",
                            systemImage: "scalemass.fill"
                        )
                    }
                    if exercise.supportsPerSideToggle {
                        let isPerSide = exercise.effectivePerSideLoad || exercise.effectiveUnilateral
                        Button {
                            BojiHaptics.selection()
                            if isPerSide { keypad.close() }
                            store.setExerciseWeightBasis(exerciseID: exercise.id, on: date, basis: isPerSide ? .total : .perSide)
                        } label: {
                            Label(
                                isPerSide ? "切回总重计重" : "按\(exercise.perSideShortLabel)计重（容量 ×2）",
                                systemImage: isPerSide ? "checkmark.circle.fill" : "plus.forwardslash.minus"
                            )
                        }
                    }
                }
                if exercise.loadMode == .bodyweight && !exercise.sets.allSatisfy({ $0.durationSeconds != nil }) {
                    Button {
                        BojiHaptics.selection()
                        keypad.close()
                        store.setExerciseAddedWeight(exerciseID: exercise.id, on: date, enabled: !exercise.showsWeightInput)
                    } label: {
                        Label(
                            exercise.showsWeightInput ? "切回纯自重（隐藏 kg）" : "记录附加负重（kg）",
                            systemImage: exercise.showsWeightInput ? "figure.walk" : "scalemass"
                        )
                    }
                }
                if exercise.supportsSplitSidesMenu {
                    Button {
                        BojiHaptics.selection()
                        keypad.close()
                        store.setExerciseSplitSides(exerciseID: exercise.id, on: date, enabled: !exercise.effectiveSplitSides)
                    } label: {
                        Label(
                            exercise.effectiveSplitSides ? "合并左右侧记录" : "分左右侧单独记录",
                            systemImage: exercise.effectiveSplitSides ? "rectangle.compress.vertical" : "rectangle.split.2x1"
                        )
                    }
                }
                Menu("更正未完成组的记录单位") {
                    Button("按次数记录") { _ = store.setRecordingUnit(exerciseID: exercise.id, on: date, timed: false) }
                    Button("按秒记录") { _ = store.setRecordingUnit(exerciseID: exercise.id, on: date, timed: true) }
                }
            }
            Button(role: .destructive) { confirmingExerciseRemoval = true } label: {
                Label("删除动作", systemImage: "trash")
            }
        } label: {
            Image(systemName: "ellipsis")
                .foregroundStyle(BojiColor.textSecondary)
                .frame(width: BojiSize.minimumTap, height: BojiSize.minimumTap)
                .contentShape(Circle())
        }
        .accessibilityLabel("动作菜单")
    }

    /// #14：行内输入「失焦自动保存」之后紧接着点勾 / 点键盘上的「完成本组」，
    /// 行里捕获的 set 还是上一帧的旧值，乐观并发校验必然失败 → 红字「未能保存，请核对这组记录后重试」。
    /// 这里改用存储里的最新值作为基准；组类型、有氧字段仍以最新存储为准，不会被旧快照覆盖。
    @discardableResult
    private func rowSave(_ captured: TrainingSet, _ value: TrainingSet) -> Bool {
        let latest = store.log(for: date).trainingLog.exercises.first(where: { $0.id == exercise.id })?
            .sets.first(where: { $0.id == captured.id }) ?? captured
        var merged = value
        merged.setKind = latest.setKind
        merged.distanceKM = latest.distanceKM
        merged.floors = latest.floors
        if merged == latest { return true }
        let ok = toggleSet(latest, updated: merged)
        if ok, latest.weight != merged.weight || latest.leftWeight != merged.leftWeight || latest.rightWeight != merged.rightWeight {
            onWeightEdited?()
        }
        return ok
    }

    @discardableResult
    private func toggleSet(_ set: TrainingSet, updated: TrainingSet) -> Bool {
        let autoStarted = updated.validCompletion && !set.validCompletion && Calendar.current.isDateInToday(date) && store.log(for:date).workoutStartedAt == nil
        guard let current = store.log(for: date).trainingLog.exercises.first(where: { $0.id == exercise.id })?.sets.first(where: { $0.id == set.id }),
              current.weight == set.weight, current.reps == set.reps,
              current.durationSeconds == set.durationSeconds,
              current.distanceKM == set.distanceKM,
              current.floors == set.floors,
              // 组类型也参与乐观并发校验：其他设备改了 W/F/D 时不能静默覆盖。
              current.setKind == set.setKind,
              current.completed == set.completed else {
            setError = "这组记录已变化，请重新核对后操作。"; return false
        }
        guard store.updateSet(updated, exerciseID: exercise.id, on: date) else {
            setError = store.takeMessage(fallback: "保存失败，原记录保留，请重试。"); return false
        }
        setError = nil
        if set.completed && !updated.completed {
            restEnd = nil; activeSetID = set.id
            BojiSmartRest.forgetCompletion(exerciseID: exercise.id)
        }
        if autoStarted && store.log(for: date).workoutStartedAt != nil { autoStartFeedback &+= 1 }
        if updated.completed && !set.completed {
            completionFeedback &+= 1
            let savedSets = store.log(for: date).trainingLog.exercises.first(where: { $0.id == exercise.id })?.sets ?? []
            // BUILD182 #7：完成那一帧只让「勾」动，当前组指针的切换不带出任何隐式动画。
            var plain = Transaction(); plain.disablesAnimations = true
            withTransaction(plain) { activeSetID = savedSets.first(where: { !$0.validCompletion })?.id }
            if !savedSets.isEmpty && savedSets.allSatisfy(\.validCompletion) { exerciseFeedback &+= 1 }
            let day = store.log(for: date).trainingLog
            // BUILD169：手机上也记录真实休息，智能休息才能学到你的习惯。
            BojiSmartRest.noteSetCompleted(exerciseID: exercise.id, exerciseName: exercise.displayName, set: updated)
            // BUILD181 #5：Apple Music 正在放歌时，把这首记进「本场原声带」（专辑封面海报的 B 面）。
            BojiSessionSoundtrack.note(sessionID: store.log(for: date).activeWorkoutSessionID)
            let plannedRest = exercise.restSeconds ?? self.restSeconds
            // v11 #20：多因子智能休息（结合动作类型、负荷强度、上组力竭/掉次、下项前瞻、手表心率与健康恢复），同时回传 1 行休息依据。
            let savedExercise = day.exercises.first(where: { $0.id == exercise.id }) ?? exercise
            let strengthList = day.exercises.filter { !$0.isCardioExercise }
            let nextEx: Exercise? = {
                guard let idx = strengthList.firstIndex(where: { $0.id == savedExercise.id }), idx + 1 < strengthList.count else { return nil }
                return strengthList[idx + 1]
            }()
            let smartDetail = smartRestEnabled && plannedRest > 0
                ? store.smartRestDetail(for: savedExercise, plannedRest: plannedRest, nextExercise: nextEx, liveHeartRateBPM: liveHeartRate, sessionCompletedSets: day.completedSets)
                : nil
            let restSeconds = smartDetail?.seconds ?? plannedRest
            let startsRest = !exercise.isCardioExercise && restSeconds > 0 && day.completedSets < day.totalSets && (Calendar.current.isDateInToday(date) || WorkoutTiming.isOngoing(day,on:date))
            if startsRest {
                onRestStarted?(restSeconds, smartDetail.flatMap { $0.shortReason.isEmpty ? nil : $0.shortReason }, exercise.id, updated.id)
                restEnd = Date().addingTimeInterval(TimeInterval(restSeconds))
            } else { restEnd = nil }
            // BUILD221：手机点完成本组且戴着耳机时，同步触发耳机语音教练播报（与手表确认去重）
            if !exercise.isCardioExercise, (Calendar.current.isDateInToday(date) || WorkoutTiming.isOngoing(day, on: date)) {
                let doneCount = savedSets.filter(\.validCompletion).count
                let isNewPR: Bool = {
                    guard updated.effectiveWeight > 0, updated.effectiveReps > 0, updated.setKind != .warmup,
                          let prevSets = store.previousSessionSets(matching: savedExercise, before: date) else { return false }
                    let prevMax = prevSets.filter(\.validCompletion).map(\.effectiveWeight).max() ?? 0
                    let earlierTodayMax = savedSets.filter { $0.id != updated.id && $0.validCompletion }.map(\.effectiveWeight).max() ?? 0
                    return prevMax > 0 && updated.effectiveWeight > max(prevMax, earlierTodayMax)
                }()
                BojiVoiceCoach221.shared.announceSetConfirmed(
                    setID: updated.id,
                    exerciseName: savedExercise.displayName,
                    completedSetNumber: doneCount,
                    totalSets: savedSets.count,
                    restSeconds: startsRest ? restSeconds : 0,
                    smartRestReason: smartDetail?.shortReason,
                    isNewPR: isNewPR
                )
            }
        }
        return true
    }
}

private struct TimedTrainingSetView: View {
    let date: Date
    let exerciseID: UUID
    let original: TrainingSet
    let save: (TrainingSet) -> Bool
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var stopwatch = WorkoutStopwatch()
    @ObservedObject private var workoutPause = WorkoutPauseService.shared
    @State private var resumeSetAfterPause = false
    @State private var owner: Int?
    @State private var sessionID: UUID?
    @State private var error: String?
    @State private var confirmClose = false
    private var unchanged: Bool {
        guard owner != nil, owner == store.editingAccountID, sessionID == store.log(for: date).activeWorkoutSessionID,
              let current = store.log(for: date).trainingLog.exercises.first(where: { $0.id == exerciseID })?.sets.first(where: { $0.id == original.id }) else { return false }
        return (try? CloudMerge.same(current, original)) == true
    }
    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                Text("目标 \(original.durationSeconds ?? 0) 秒").bojiFont(.cardTitle).foregroundStyle(BojiColor.textPrimary)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let elapsed = Int(stopwatch.elapsed(at: context.date))
                    VStack(spacing: 20) {
                        Text("\(elapsed) 秒").font(.system(.largeTitle, design: .rounded, weight: .semibold)).monospacedDigit()
                        Text(elapsed >= (original.durationSeconds ?? 0) && elapsed > 0 ? "已达到目标，结束后核对并登记。" : "只记录实际坚持的时间，暂停期间不计时。")
                            .font(.caption).foregroundStyle(.secondary)
                        Button(stopwatch.isRunning ? "暂停" : elapsed > 0 ? "继续计时" : "开始计时", action: toggleTimer)
                            .buttonStyle(PrimaryButton()).disabled(!unchanged)
                        Button("结束并登记实际秒数", action: registerTimedSet)
                            .buttonStyle(SecondaryButton()).disabled(elapsed < 1 || !unchanged)
                    }
                }
                if let error { Text(error).font(.caption).foregroundStyle(.red) }
                Text("计时结束后请点击登记完成").font(.caption2).foregroundStyle(.secondary)
            }.padding(ClubUI.pageInset)
            .navigationTitle("动作计时").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { if stopwatch.elapsed() > 0 { stopwatch.pause(); confirmClose = true } else { dismiss() } } } }
            .interactiveDismissDisabled(stopwatch.elapsed() > 0)
            .confirmationDialog("这次计时尚未登记", isPresented: $confirmClose, titleVisibility: .visible) {
                Button("放弃计时，不标记完成", role: .destructive) { dismiss() }
                Button("继续核对", role: .cancel) { }
            }
            .onAppear { if owner == nil { owner = store.editingAccountID; sessionID = store.log(for: date).activeWorkoutSessionID } }
            .bojiOnChange(of: store.editingAccountID) { _, id in if id != owner { dismiss() } }
            .bojiOnChange(of: workoutPause.state?.isPaused) { _, paused in
                guard workoutPause.state?.sessionID == sessionID else { return }
                if paused == true { resumeSetAfterPause = stopwatch.isRunning; stopwatch.pause() }
                else if resumeSetAfterPause { resumeSetAfterPause = false; stopwatch.start() }
            }
        }
    }

    private func toggleTimer() {
        guard unchanged, !ClubDates.isFuture(date) else { error = "账号、日期或训练组已变化，请重新打开。"; return }
        guard workoutPause.state?.isPaused != true else { error = "请先继续本次训练，再开始动作计时。"; return }
        error = nil
        if stopwatch.isRunning { stopwatch.pause(); return }
        let day = store.log(for: date).trainingLog
        if day.workoutStartedAt == nil && day.completedSets == 0 && ClubDates.calendar.isDateInToday(date) {
            guard store.beginWorkout(on: date) else {
                error = store.takeMessage(fallback: "训练开始时间未保存，请重试。"); return
            }
            // This synchronous mutation can assign the first session ID.
            sessionID = store.log(for: date).activeWorkoutSessionID
        }
        guard unchanged else { error = "这组记录已变化，请关闭后重新核对。"; return }
        stopwatch.start()
    }

    private func registerTimedSet() {
        guard unchanged else { error = "这组记录已变化，计时不会覆盖它，请重新打开核对。"; return }
        stopwatch.pause()
        guard stopwatch.elapsed() >= 1 else { error = "请记录至少 1 秒的实际完成时间。"; return }
        guard stopwatch.elapsed() <= Double(RecordLimits.maximumSeconds) else {
            error = "单组最多登记 6 小时。这次计时已暂停，不会缩短后保存，请核对后分段记录。"; return
        }
        var updated = original
        updated.durationSeconds = max(1, Int(stopwatch.elapsed())); updated.reps = 0; updated.completed = true; updated.actualEntered = true
        if save(updated) { dismiss() } else { error = store.takeMessage(fallback: "保存失败，计时已暂停，可以重试。") }
    }
}



private struct ReplaceWorkoutExerciseView: View {
    let original: Exercise
    let date: Date
    let replaced: () -> Void
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var selected: LibraryExercise?
    @State private var confirming = false
    @State private var owner: Int?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("更换：\(original.displayName)").bojiFont(.cardTitle).foregroundStyle(BojiColor.textPrimary)
                    Text("仅替换未完成的组，已完成组保留在原动作下。")
                        .font(.caption).foregroundStyle(.secondary)
                    if let error { Text(error).font(.caption).foregroundStyle(.red) }
                    ExerciseLibraryView(date: date, selectionAction: { item in
                        selected = item; confirming = true
                    }, initialQuery: original.muscle, embedded: true) { }
                }.padding(ClubUI.pageInset)
            }
            .background { ClubBackground() }
            .navigationTitle("更换动作").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
            .onAppear { if owner == nil { owner = store.editingAccountID } }
            .confirmationDialog("确认更换动作？", isPresented: $confirming, titleVisibility: .visible, presenting: selected) { item in
                Button("更换为\(item.displayName)") {
                    guard owner != nil, owner == store.editingAccountID else { error = "账号已变化，请重新打开。"; return }
                    if store.replaceExercise(original, with: item, on: date) { replaced(); dismiss() }
                    else { error = store.takeMessage(fallback: "更换未保存，请重试。"); store.message = nil }
                }
                Button("取消", role: .cancel) { }
            } message: { _ in Text("已完成训练保留；未来日期的计划不会因此改变。") }
        }
    }
}


struct WorkoutCompletionSnapshot: Identifiable {
    let id = UUID()
    let ownerID: Int
    let date: Date
    let sessionID: UUID?
}

/// BUILD214 #1：原来是「把下一次训练提前到今天」大标题，下面把以后每一天的动作逐行列出来，
/// 每张卡一颗一样的「预览完成，提前这次训练」，点了也没有预览、直接弹确认。
/// 现在：「今天练哪一次？」——一组单选行（哪天 · 练什么 · 规模），默认选最近的一次，点箭头展开看动作；底部一颗「改到今天练」。
enum AdvanceRules217 {
    static func canMove(_ day: DayLog) -> Bool {
        !day.exercises.isEmpty && !WorkoutEditing.isProtected(day) && !day.hasUnconfirmedTraining &&
        !(day.workoutSessions ?? []).contains { $0.startedAt != nil || $0.savedAt != nil || $0.cancelledAt != nil }
    }

    static func dates(after target: Date, state: SavedState) -> [Date] {
        let lower = max(ClubDates.key(target), ClubDates.key(Date()))
        return state.days.compactMap { key, day -> Date? in
            guard key > lower, canMove(day) else { return nil }
            return ClubDates.date(fromKey: key)
        }.sorted()
    }

    static func canReceiveToday(_ state: SavedState) -> Bool {
        let log = state.days[ClubDates.key(Date())] ?? DayLog()
        return !log.hasUnconfirmedTraining && ActiveWorkoutRules.snapshot(state: state) == nil &&
            !(log.workoutSessions ?? []).contains { $0.cancelledAt == nil && $0.savedAt == nil && $0.startedAt != nil } &&
            !(log.workoutStartedAt != nil && log.workoutSavedAt == nil && !log.trainingLog.exercises.isEmpty)
    }
}

struct AdvanceWorkoutView: View {
    let date: Date
    var initialSource: Date? = nil
    var onApplied: ((Date) -> Void)? = nil
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    // BUILD197-v13-fix：这一页只会被 push 进来（从没被 sheet 过），系统已经有返回箭头。
    @Environment(\.clubPushed132) private var pushed197
    @State private var owner: Int?
    @State private var selection: Date?
    @State private var expanded: Set<Date> = []
    @State private var advanceMode: AdvanceMode = .insertShift
    @State private var cascadeAfterSource = false
    @State private var confirming = false
    @State private var busy = false
    @State private var error: String?

    private enum AdvanceMode: String, CaseIterable, Identifiable {
        case insertShift, swap, separateSession
        var id: String { rawValue }
    }

    private var isToday: Bool { ClubDates.calendar.isDateInToday(date) }
    private var dayWord: String { isToday ? "今天" : ClubDates.label(date, format: "M月d日") }
    private var destinationDay: DayLog { store.log(for: date) }
    /// 当天原本已有未开始安排时，开放「插入并顺延平移 / 对调 / 另加一场」选择；已开始或空日则沿用原逻辑。
    private var canReorderExistingDestination: Bool {
        !destinationDay.exercises.isEmpty
            && !WorkoutEditing.isProtected(destinationDay)
            && !destinationDay.hasUnconfirmedTraining
    }

    private var candidates: [Date] {
        let all = AdvanceRules217.dates(after: date, state: store.state)
        var visible = Array(all.prefix(14))
        if let source = initialSource,
           let day = all.first(where: { ClubDates.calendar.isDate($0, inSameDayAs: source) }),
           !visible.contains(day) { visible.append(day) }
        return visible
    }

    private var chosen: Date? {
        if let value = selection ?? initialSource {
            return candidates.first { ClubDates.calendar.isDate($0, inSameDayAs: value) }
        }
        return candidates.first
    }

    private var separateAllowed: Bool {
        isToday && AdvanceRules217.canReceiveToday(store.state)
    }

    private var activeMovePlan: PlanMovePlan? {
        guard canReorderExistingDestination, advanceMode != .separateSession, let chosen else { return nil }
        let strategy: PlanMoveStrategy = advanceMode == .swap ? .swap : .insertShift
        return PlanMovePlanner.build(
            source: ClubDates.key(chosen),
            target: ClubDates.key(date),
            strategy: strategy,
            cascadeAfterSource: advanceMode == .insertShift && cascadeAfterSource,
            state: store.state
        )
    }

    var body: some View {
        ClubNavigationStack132 {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(dayWord)练哪一次？")
                            .font(.system(size: 28, weight: .bold))
                            .foregroundStyle(BojiColor.textPrimary)
                        Text(canReorderExistingDestination
                             ? "可以把后面某天挪到\(dayWord)，原有安排自动顺延平移或直接对调。"
                             : "所选训练将移到今天，原日期不再安排这次训练。")
                            .font(.subheadline)
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                    if (isToday && !separateAllowed) || (!isToday && !canReorderExistingDestination) {
                        Text("当前日期的训练已变化或正在进行，请返回日历核对。").foregroundStyle(BojiColor.textSecondary)
                    } else if candidates.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("后面没有可以挪过来的训练").font(.system(size: 17, weight: .semibold)).foregroundStyle(BojiColor.textPrimary)
                            Text("请返回日历选择其他日期。").font(.subheadline).foregroundStyle(BojiColor.textSecondary)
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .bojiDS3Card()
                    } else {
                        VStack(spacing: 0) {
                            let visibleDates = candidates
                            let selectedDate = selection ?? initialSource ?? visibleDates.first
                            ForEach(Array(visibleDates.enumerated()), id: \.element) { index, value in
                                if index > 0 { Rectangle().fill(BojiColor.listDivider).frame(height: ListMetrics.hairline).padding(.leading, 52) }
                                candidateRow(value, selectedDate: selectedDate)
                            }
                        }
                        .bojiDS3Card()

                        if canReorderExistingDestination, let chosen {
                            let sourceLabel = ClubDates.label(chosen, format: "M月d日")
                            VStack(alignment: .leading, spacing: 0) {
                                advanceModeRow(
                                    .insertShift,
                                    title: "插入\(dayWord)，原安排顺延平移（推荐）",
                                    detail: "\(sourceLabel)提前到\(dayWord)，\(dayWord)及中间安排自动后移 1 天，不覆盖不丢课。"
                                )
                                if advanceMode == .insertShift, activeMovePlan?.hasFutureAfterSource == true {
                                    Divider().padding(.leading, 44)
                                    Toggle(isOn: $cascadeAfterSource) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text("后面日历也整体顺延 1 天")
                                                .font(.subheadline.weight(.medium))
                                                .foregroundStyle(BojiColor.textPrimary)
                                            Text("开启后，\(sourceLabel)之后的未开始计划也会一起往后平移 1 天。")
                                                .font(.caption)
                                                .foregroundStyle(BojiColor.textSecondary)
                                        }
                                    }
                                    .tint(BojiColor.textPrimary)
                                    .padding(.leading, 44)
                                    .padding(.trailing, 16)
                                    .padding(.vertical, 10)
                                }
                                Divider().padding(.leading, 44)
                                advanceModeRow(
                                    .swap,
                                    title: "仅与\(dayWord)对调",
                                    detail: "\(dayWord)与\(sourceLabel)互换安排，其他日期不动。"
                                )
                                if separateAllowed {
                                    Divider().padding(.leading, 44)
                                    advanceModeRow(.separateSession, title: "保留今天原安排，另加一场",
                                                   detail: "\(sourceLabel)的训练移到今天，保留今天原来的训练。")
                                }
                            }
                            .bojiDS3Card()

                            if let plan = activeMovePlan {
                                if plan.hasHardConflict {
                                    Label("目标区间包含已开始或未确认的训练，请换一天或选择「另加一场」。", systemImage: "exclamationmark.triangle")
                                        .font(.footnote)
                                        .foregroundStyle(BojiSemantic.warning)
                                } else {
                                    PlanMoveTimelinePreviewCard(plan: plan, state: store.state)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, ClubUI.pageInset)
                .padding(.top, 8)
                .padding(.bottom, 24)
                .frame(maxWidth: BojiSize.contentWidth)
                .frame(maxWidth: .infinity)
            }
            .background { ClubBackground() }
            .navigationTitle(isToday ? "提前到今天" : "调整训练顺序").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { if !pushed197 { Button("取消") { dismiss() }.disabled(busy) } } }
            .safeAreaInset(edge: .bottom) {
                let blockedByConflict = canReorderExistingDestination && advanceMode != .separateSession && (activeMovePlan == nil || activeMovePlan?.hasHardConflict == true || activeMovePlan?.softConflicts.isEmpty == false)
                VStack(spacing: 8) {
                    if let error {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.circle.fill")
                                .font(.caption.weight(.semibold))
                            Text(error)
                                .font(.footnote.weight(.medium))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .foregroundStyle(BojiSemantic.danger)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(BojiSemantic.danger.opacity(0.32), lineWidth: 0.8))
                    } else if busy {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("正在核对最新记录并保存…")
                                .font(.footnote)
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .center)
                    }
                    Button(busy ? "正在保存…" : confirmLabel) {
                        error = nil
                        if let chosen { selection = chosen }
                        confirming = true
                    }
                    .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .large, fillsWidth: true))
                    .disabled(busy || chosen == nil || blockedByConflict ||
                              (isToday && !separateAllowed) ||
                              (!isToday && (!canReorderExistingDestination || advanceMode == .separateSession)))
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .background {
                    LinearGradient(colors: [Color.appBackground.opacity(0), Color.appBackground], startPoint: .top, endPoint: .center)
                        .ignoresSafeArea()
                }
            }
            .interactiveDismissDisabled(busy)
            .onAppear {
                owner = store.editingAccountID
                if selection == nil { selection = chosen }
            }
            .bojiOnChange(of: store.editingAccountID) { _, current in if current != owner { dismiss() } }
            .alert(chosen.map { "把 \(ClubDates.label($0, format: "M月d日"))的训练挪到\(dayWord)？" } ?? "", isPresented: $confirming) {
                Button("确认调整") { move() }
                Button("取消", role: .cancel) { }
            } message: {
                if let chosen {
                    Text(confirmMessage(for: chosen))
                }
            }
        }
    }

    private var confirmLabel: String {
        guard canReorderExistingDestination else { return "改到\(dayWord)练" }
        switch advanceMode {
        case .insertShift: return "挪到\(dayWord)并顺延原安排"
        case .swap: return "与\(dayWord)对调"
        case .separateSession: return "改到\(dayWord)另加一场"
        }
    }

    private func confirmMessage(for chosen: Date) -> String {
        let sourceLabel = ClubDates.label(chosen, format: "M月d日")
        guard canReorderExistingDestination else {
            let group = store.calendarDay217(chosen).focus
            let target = ClubDates.label(date, format: "M月d日")
            let effect = destinationDay.exercises.isEmpty ? "其他日期不变。" : "保留今天原来的训练，另加一场。"
            return "将\(sourceLabel)的\(group)训练移到\(target)。\(sourceLabel)不再安排这次训练。\(effect)"
        }
        switch advanceMode {
        case .insertShift:
            return cascadeAfterSource
                ? "\(sourceLabel)移到\(dayWord)，原有安排及后面未开始日历均顺延 1 天。"
                : "\(sourceLabel)移到\(dayWord)，\(dayWord)至\(sourceLabel)之间的安排顺延 1 天。"
        case .swap:
            return "\(dayWord)与\(sourceLabel)互换训练安排，其他日期不变。"
        case .separateSession:
            return "\(sourceLabel)会变成休息日；\(dayWord)原来的训练保留，这次另算一场。"
        }
    }

    private func advanceModeRow(_ mode: AdvanceMode, title: String, detail: String) -> some View {
        let selected = advanceMode == mode
        return Button {
            BojiHaptics.selection()
            advanceMode = mode
            if mode != .insertShift { cascadeAfterSource = false }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22))
                    .foregroundStyle(selected ? BojiColor.textPrimary : BojiColor.textTertiary)
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(BojiColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func relativeLabel(_ value: Date) -> String {
        let calendar = ClubDates.calendar
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: Date()), to: calendar.startOfDay(for: value)).day ?? 0
        let prefix: String = days == 1 ? "明天" : (days == 2 ? "后天" : ClubDates.label(value, format: "EEEE"))
        return "\(prefix)  \(ClubDates.label(value, format: "M月d日"))"
    }

    private func focus(_ exercises: [Exercise]) -> String {
        if !exercises.isEmpty, exercises.allSatisfy(\.isCardioExercise) { return "有氧" }
        var seen: [String] = []
        for exercise in exercises where !exercise.isCardioExercise {
            let muscle = exercise.muscle.trimmingCharacters(in: .whitespacesAndNewlines)
            if !muscle.isEmpty, !seen.contains(muscle) { seen.append(muscle) }
        }
        return seen.isEmpty ? "训练" : seen.prefix(3).joined(separator: "、")
    }

    private func candidateRow(_ value: Date, selectedDate: Date?) -> some View {
        let exercises = store.log(for: value).exercises
        let sets = exercises.reduce(0) { $0 + $1.sets.count }
        let minutes = max(15, Int((Double(sets) * 2.5 + 5) / 5) * 5)
        let selected = selectedDate.map { ClubDates.calendar.isDate($0, inSameDayAs: value) } ?? false
        let open = expanded.contains(value)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Button {
                    BojiHaptics.selection()
                    selection = value
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 22))
                            .foregroundStyle(selected ? BojiColor.textPrimary : BojiColor.textTertiary)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(relativeLabel(value))
                                .font(.system(size: 13))
                                .foregroundStyle(BojiColor.textSecondary)
                            Text(focus(exercises))
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(BojiColor.textPrimary)
                                .lineLimit(1)
                            Text("\(exercises.count) 个动作  \(sets) 组  约 \(minutes) 分钟")
                                .font(.system(size: 13).monospacedDigit())
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.bojiTap)
                Button {
                    BojiHaptics.tick()
                    withAnimation(.snappy(duration: 0.25)) {
                        if open { expanded.remove(value) } else { expanded.insert(value) }
                    }
                } label: {
                    Image(systemName: open ? "chevron.up" : "chevron.down")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(BojiColor.textTertiary)
                        .frame(width: 36, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(open ? "收起动作" : "看看有哪些动作")
            }
            .padding(.vertical, 12)
            if open {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(exercises) { exercise in
                        HStack {
                            Text(exercise.displayName).font(.system(size: 14)).foregroundStyle(BojiColor.textPrimary)
                            Spacer()
                            Text("\(exercise.sets.count) 组").font(.system(size: 13).monospacedDigit()).foregroundStyle(BojiColor.textSecondary)
                        }
                    }
                }
                .padding(.leading, 36)
                .padding(.bottom, 12)
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 16)
    }

    private func move() {
        guard !busy, let owner, owner == store.editingAccountID, let source = chosen else { return }
        guard (isToday && separateAllowed) ||
                (ClubDates.isFuture(date) && canReorderExistingDestination && advanceMode != .separateSession) else {
            error = "日期或场次已经变化，请返回日历重新选择。"; return
        }
        if canReorderExistingDestination, advanceMode != .separateSession {
            guard let plan = activeMovePlan, !plan.hasHardConflict, plan.softConflicts.isEmpty else {
                error = "目标区间包含不可调整的安排，请换一天再试。"
                return
            }
            let mode = advanceMode
            busy = true; error = nil
            Task {
                defer { busy = false }
                let synchronized = await store.syncForPlanAdoption(ownerID: owner)
                guard owner == store.editingAccountID, !Task.isCancelled else { return }
                guard synchronized else {
                    let msg = store.takeMessage(fallback: "记录还没同步完，请稍后再试；原安排已保留。")
                    error = msg
                    BojiToastCenter.shared.show("暂未调整", detail: msg, kind: .info, duration: 4)
                    return
                }
                if store.shiftPlannedSchedule(
                    moves: plan.moves,
                    shiftDays: max(1, abs(plan.dayDelta)),
                    replaceTargets: plan.replaceTargets,
                    expectedFingerprint: plan.fingerprint,
                    reason: mode == .swap ? "calendar_swap" : "calendar_insert_shift",
                    allowTodaySource: true
                ) {
                    BojiHaptics.success()
                    BojiToastCenter.shared.show(mode == .swap ? "已与\(dayWord)对调" : "已挪到\(dayWord)并顺延原安排")
                    onApplied?(date)
                    dismiss()
                } else {
                    error = store.takeMessage(fallback: "安排刚刚有变化，请重新选一次。")
                }
            }
            return
        }
        let sourceSnapshot = store.log(for: source)
        let destinationSnapshot = store.log(for: date)
        busy = true; error = nil
        Task {
            defer { busy = false }
            let synchronized = await store.syncForPlanAdoption(ownerID: owner)
            guard owner == store.editingAccountID, !Task.isCancelled else { return }
            guard synchronized else { error = store.takeMessage(fallback: "记录还没同步完，请稍后再试；原安排已保留。"); return }
            if store.advancePlannedWorkout(from: source, to: date, expectedSource: sourceSnapshot,
                                           expectedDestination: destinationSnapshot, asSeparateSession: !destinationSnapshot.exercises.isEmpty) {
                BojiHaptics.success()
                BojiToastCenter.shared.show("已改到\(dayWord)练")
                onApplied?(date)
                dismiss()
            } else { error = store.takeMessage(fallback: "安排刚刚有变化，请重新选一次。") }
        }
    }
}

#if DEBUG
#endif


private struct TrainingCardioSetEditorSheet: View {
    let date: Date
    let exerciseTitle: String
    let original: TrainingSet
    let isPlanTarget: Bool
    let save: (TrainingSet) -> Bool

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var health: HealthDataService
    @Environment(\.dismiss) private var dismiss

    @State private var minutesText: String
    @State private var distanceText: String
    @State private var floorsText: String
    @State private var avgHRText: String
    @State private var error: String?

    init(date: Date, exerciseTitle: String, original: TrainingSet, isPlanTarget: Bool, save: @escaping (TrainingSet) -> Bool) {
        self.date = date
        self.exerciseTitle = exerciseTitle
        self.original = original
        self.isPlanTarget = isPlanTarget
        self.save = save
        let mins = max(0, (original.durationSeconds ?? 1200) / 60)
        _minutesText = State(initialValue: mins > 0 ? "\(mins)" : "")
        _distanceText = State(initialValue: (original.distanceKM ?? 0) > 0 ? String(format: "%.2f", original.distanceKM ?? 0) : "")
        _floorsText = State(initialValue: (original.floors ?? 0) > 0 ? "\(original.floors ?? 0)" : "")
        _avgHRText = State(initialValue: (original.avgHeartRate ?? 0) > 0 ? "\(original.avgHeartRate ?? 0)" : "")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    BojiGlassCard(padding: 16) {
                        VStack(alignment: .leading, spacing: 14) {
                            Text(exerciseTitle).font(.headline)
                            fieldRow(title: "运动时长（分钟）", text: $minutesText, keyboard: .numberPad, unit: "分钟")
                            fieldRow(title: "移动距离（选填）", text: $distanceText, keyboard: .decimalPad, unit: "km")
                            fieldRow(title: "爬楼层数（选填）", text: $floorsText, keyboard: .numberPad, unit: "层")
                            fieldRow(title: "平均心率（选填）", text: $avgHRText, keyboard: .numberPad, unit: "bpm")
                        }
                    }

                    if let todayHealth = health.summary(for: date) ?? store.log(for: date).health,
                       ((todayHealth.distanceKM?.value ?? 0) > 0 || (todayHealth.flightsClimbed?.value ?? 0) > 0) {
                        Button {
                            BojiHaptics.tick()
                            if let d = todayHealth.distanceKM?.value, d > 0 {
                                distanceText = String(format: "%.2f", d)
                            }
                            if let fl = todayHealth.flightsClimbed?.value, fl > 0 {
                                floorsText = "\(Int(fl.rounded()))"
                            }
                            if let mins = todayHealth.exerciseMinutes?.value, mins > 0 {
                                minutesText = "\(Int(mins.rounded()))"
                            }
                        } label: {
                            Label("一键填入今日 Apple 健康步行/爬楼数据", systemImage: "heart.fill")
                                .font(.subheadline.weight(.medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(ClubBrand.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .foregroundStyle(ClubBrand.accent)
                        }
                        .buttonStyle(.bojiTap)
                    }

                    if let error {
                        Text(error).font(.caption).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(16)
            }
            .background(Color.appBackground)
            .navigationTitle("有氧记录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("保存", action: submit) }
            }
            .clubKeyboardDone()
        }
    }

    private func fieldRow(title: String, text: Binding<String>, keyboard: UIKeyboardType, unit: String) -> some View {
        HStack {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            Spacer()
            TextField("0", text: text)
                .keyboardType(keyboard)
                .multilineTextAlignment(.trailing)
                .font(.body.weight(.semibold).monospacedDigit())
                .frame(width: 96)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            Text(unit).font(.caption).foregroundStyle(.secondary).frame(width: 34, alignment: .leading)
        }
    }

    private func submit() {
        let mins = Int(minutesText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        let dist = Double(distanceText.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")) ?? 0
        let fl = Int(floorsText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        let hr = Int(avgHRText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0

        guard mins > 0 || dist > 0 || fl > 0 else {
            error = "请至少填写时长、距离或爬楼层数其中一项。"
            return
        }
        guard mins <= 360, dist >= 0 && dist <= 500, fl >= 0 && fl <= 5000 else {
            error = "数值超出合理范围（最长 360 分钟 / 500 km / 5000 层）。"
            return
        }

        var updated = original
        updated.durationSeconds = mins > 0 ? mins * 60 : (original.durationSeconds ?? 60)
        updated.distanceKM = dist > 0 ? (dist * 100).rounded() / 100 : nil
        updated.floors = fl > 0 ? fl : nil
        updated.avgHeartRate = (30...230).contains(hr) ? hr : nil
        updated.reps = 0
        updated.weight = 0
        updated.actualEntered = !isPlanTarget
        updated.completed = !isPlanTarget
        if save(updated) { dismiss() }
        else { error = store.takeMessage(fallback: "保存有氧记录失败，请重试。") }
    }
}

// MARK: - 动作顺序调整（原生拖拽排序）

/// 训练记录页的动作顺序调整。
/// 用原生 List + .onMove 承担拖拽，原因有两个：
/// 1) 力量页的动作卡是展开态大卡片，直接在 LazyVStack 里拖动会与内部的组编辑控件抢手势；
/// 2) List 的 onMove 自带长按抬起、让位、自动滚动的手感，和自己实现 drag 相比更接近「提醒事项」。
struct WorkoutReorderSheet: View {
    let exercises: [Exercise]
    let date: Date
    var onReordered: (() -> Void)?
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var order: [Exercise]
    @State private var error: String?

    init(exercises: [Exercise], date: Date, onReordered: (() -> Void)? = nil) {
        self.exercises = exercises
        self.date = date
        self.onReordered = onReordered
        _order = State(initialValue: exercises)
    }

    private var changed: Bool { order.map(\.id) != exercises.map(\.id) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(order) { exercise in
                        HStack(spacing: 12) {
                            Image(systemName: exercise.isCardioExercise ? "figure.run" : "dumbbell.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(exercise.isCardioExercise ? BojiColor.emerald : BojiColor.textSecondary)
                                .frame(width: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(exercise.displayName)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(BojiColor.textPrimary)
                                    .lineLimit(1)
                                Text(subtitle(for: exercise))
                                    .font(.caption)
                                    .foregroundStyle(BojiColor.textSecondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 2)
                        .listRowBackground(BojiColor.cardSurface)
                    }
                    .onMove { source, destination in
                        order.move(fromOffsets: source, toOffset: destination)
                        BojiHaptics.tick()
                    }
                } header: {
                    Text("长按右侧把手拖动，松手即生效")
                } footer: {
                    if let error {
                        Text(error).foregroundStyle(.red)
                    } else {
                        Text("顺序会同步到手表和锁屏")
                    }
                }
            }
            .environment(\.editMode, .constant(.active))
            .scrollContentBackground(.hidden)
            .background(Color.appBackground)
            .navigationTitle("调整动作顺序")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { save() }
                        .fontWeight(.semibold)
                        .disabled(!changed)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func subtitle(for exercise: Exercise) -> String {
        let done = exercise.sets.filter(\.validCompletion).count
        guard let first = exercise.sets.first else { return "0 组" }
        // BUILD180 #10：有氧 / 跑步按时长、距离、配速描述，不再说「1 组 · 已完成 1」。
        if exercise.isCardioExercise {
            if let part = B180SessionDescriptor.cardioParts([exercise]).first {
                return B180SessionDescriptor.fullText(part, includeTitle: false)
            }
            return done > 0 ? "已完成" : "未开始"
        }
        if let seconds = first.durationSeconds { return "\(exercise.sets.count) 组 × \(seconds) 秒，已完成 \(done)" }
        let unit = exercise.effectiveWeightUnit
        if first.weight > 0 { return "\(exercise.sets.count) 组 × \(first.reps) 次  \(unit.formatDisplay(first.weight)) \(unit.label)，已完成 \(done)" }
        return "\(exercise.sets.count) 组 × \(first.reps) 次，已完成 \(done)"
    }

    private func save() {
        guard changed else { dismiss(); return }
        if store.reorderExercises(orderedIDs: order.map(\.id), on: date) {
            BojiHaptics.success()
            onReordered?()
            dismiss()
        } else {
            error = store.takeMessage(fallback: "顺序未能保存，请重试。")
        }
    }
}

// MARK: - v28：单侧分左右配对记录行（同一组内左右配对，先勾左不弹休息，勾完右才完成整组并开始休息）

private struct SplitSidesSetRow28: View {
    let number: Int
    let set: TrainingSet
    let plan: Bool
    let weightStep: Double
    var weightUnit: ExerciseWeightUnit = .kg
    var ghostWeight: Double? = nil
    let onSave: (TrainingSet) -> Void
    let onTapNumber: (() -> Void)?
    let onDelete: () -> Void

    @State private var editingSide: Side? = nil
    @State private var draftWeight = ""
    @State private var draftReps = ""

    enum Side: String, Identifiable {
        case left = "左侧"
        case right = "右侧"
        var id: String { rawValue }
    }

    private var lw: Double { self.set.leftWeight ?? self.set.weight }
    private var lr: Int { self.set.leftReps ?? self.set.reps }
    private var lDone: Bool { self.set.leftCompleted ?? self.set.completed }
    private var rw: Double { self.set.rightWeight ?? self.set.weight }
    private var rr: Int { self.set.rightReps ?? self.set.reps }
    private var rDone: Bool { self.set.rightCompleted ?? self.set.completed }

    var body: some View {
        VStack(spacing: 5) {
            sideLine(tag: "左", weight: lw, reps: lr, done: lDone, side: .left, showIndex: true)
            sideLine(tag: "右", weight: rw, reps: rr, done: rDone, side: .right, showIndex: false)
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 4)
        .background(
            (set.validCompletion ? BojiColor.emerald.opacity(0.08) : BojiColor.subtleSurface.opacity(0.55)),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .contextMenu {
            Button(role: .destructive, action: onDelete) { Label("删除这一组", systemImage: "trash") }
        }
        .sheet(item: $editingSide) { side in
            NavigationStack {
                Form {
                    Section("第 \(number) 组  \(side.rawValue)") {
                        HStack {
                            Text("单侧重量 (\(weightUnit.label))")
                            Spacer()
                            TextField("0", text: $draftWeight)
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                        }
                        HStack {
                            Text("完成次数")
                            Spacer()
                            TextField("10", text: $draftReps)
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                }
                .navigationTitle("编辑\(side.rawValue)")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { editingSide = nil } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") {
                            let parsedDisplay = Double(draftWeight.replacingOccurrences(of: ",", with: "."))
                            let w = parsedDisplay.map { weightUnit.kilograms(fromDisplay: max(0, min(weightUnit.maximumInput, $0))) } ?? (side == .left ? lw : rw)
                            let r = max(1, min(Int(RecordLimits.maximumReps), Int(draftReps) ?? (side == .left ? lr : rr)))
                            var updated = set
                            updated.unilateral = true
                            updated.splitSides = true
                            if side == .left {
                                updated.leftWeight = w
                                updated.leftReps = r
                            } else {
                                updated.rightWeight = w
                                updated.rightReps = r
                            }
                            updated.weight = max(updated.leftWeight ?? w, updated.rightWeight ?? rw)
                            updated.reps = max(updated.leftReps ?? r, updated.rightReps ?? rr)
                            updated.actualEntered = true
                            onSave(updated)
                            editingSide = nil
                        }.fontWeight(.semibold)
                    }
                }
            }
            .presentationDetents([.height(260)])
        }
    }

    private func sideLine(tag: String, weight: Double, reps: Int, done: Bool, side: Side, showIndex: Bool) -> some View {
        HStack(spacing: BojiSpace.tightRow) {
            if showIndex {
                Button {
                    onTapNumber?()
                } label: {
                    Text((set.setKind != nil && set.setKind != .working) ? (set.setKind?.letter ?? "\(number)") : "\(number)")
                        .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(set.setKind == .warmup ? .orange : BojiColor.textPrimary)
                        .frame(width: BojiSetTable.numberColumn, height: 30)
                }
                .buttonStyle(.plain)
                .disabled(onTapNumber == nil)
            } else {
                Color.clear.frame(width: BojiSetTable.numberColumn, height: 30)
            }

            Text(tag)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(done ? BojiColor.emerald : BojiColor.textSecondary)
                .frame(width: 24, height: 24)
                .background((done ? BojiColor.emerald.opacity(0.14) : BojiColor.cardSurface), in: Circle())

            let effectiveDisplayWeight = weight > 0 ? weight : ((!set.hasActualEntry && !plan) ? (ghostWeight ?? 0) : 0)
            let isGhostWeight = weight <= 0 && !set.hasActualEntry && !plan && (ghostWeight ?? 0) > 0
            Button {
                draftWeight = effectiveDisplayWeight > 0 ? weightUnit.formatDisplay(effectiveDisplayWeight) : ""
                draftReps = "\(reps)"
                editingSide = side
            } label: {
                Text(effectiveDisplayWeight > 0 ? weightUnit.formatDisplay(effectiveDisplayWeight) : "自重")
                    .font(.system(size: 15, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(isGhostWeight ? BojiColor.textTertiary : BojiColor.textPrimary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 32)
                    .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)

            Button {
                draftWeight = effectiveDisplayWeight > 0 ? weightUnit.formatDisplay(effectiveDisplayWeight) : ""
                draftReps = "\(reps)"
                editingSide = side
            } label: {
                Text("\(reps)")
                    .font(.system(size: 15, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(BojiColor.textPrimary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 32)
                    .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)

            Button {
                guard !plan else { return }
                var updated = set
                updated.unilateral = true
                updated.splitSides = true
                let resolvedLW = lw > 0 ? lw : ((!set.hasActualEntry ? (ghostWeight ?? 0) : 0))
                let resolvedRW = rw > 0 ? rw : ((!set.hasActualEntry ? (ghostWeight ?? 0) : 0))
                updated.leftWeight = resolvedLW
                updated.leftReps = lr
                updated.rightWeight = resolvedRW
                updated.rightReps = rr
                let nextL = side == .left ? !lDone : lDone
                let nextR = side == .right ? !rDone : rDone
                updated.leftCompleted = nextL
                updated.rightCompleted = nextR
                // 只有左右两侧全部勾完，整组 completed 才变 true（进而触发 1 次组间休息计时）！
                updated.completed = nextL && nextR
                updated.actualEntered = nextL || nextR || set.actualEntered == true
                updated.weight = max(resolvedLW, resolvedRW)
                updated.reps = max(lr, rr)
                if nextL && !nextR {
                    BojiHaptics.selection()
                } else {
                    BojiHaptics.latch()
                }
                onSave(updated)
            } label: {
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(done ? BojiColor.emerald : BojiColor.textTertiary)
                    .frame(width: BojiSetTable.completeColumn, height: 32)
            }
            .buttonStyle(.plain)
            .disabled(plan)
        }
    }
}

// MARK: - 休息计时卡片的横向吸附

/// 休息卡片的横向拖动与弹簧位移全部在这个子视图里完成。
/// `BojiSpringDriver` 每帧都会发新值，如果在训练页 body 里直接读它，
/// 每帧都要重算整页（组数行、计时、按钮全在里面），拖动就会粘手。
/// 拖拽过程中的基准位移也放在这里的 `@State`，父视图完全不参与逐帧刷新。
private struct BojiRestCardSnap: ViewModifier {
    @ObservedObject var spring: BojiSpringDriver
    @State private var dragBaseX: CGFloat? = nil

    func body(content: Content) -> some View {
        content
            .offset(x: spring.value)
            .simultaneousGesture(
                DragGesture(minimumDistance: 10)
                    .onChanged { gesture in
                        if dragBaseX == nil { dragBaseX = spring.value }
                        let raw = (dragBaseX ?? 0) + gesture.translation.width
                        spring.jump(to: max(-90, min(90, raw)))
                    }
                    .onEnded { gesture in
                        let predicted = spring.value + gesture.predictedEndTranslation.width * 0.35
                        dragBaseX = nil
                        let target: CGFloat = predicted > 28 ? 16 : (predicted < -28 ? -16 : 0)
                        BojiHaptics.tick()
                        spring.animate(to: target, velocity: gesture.velocity.width)
                    }
            )
    }
}

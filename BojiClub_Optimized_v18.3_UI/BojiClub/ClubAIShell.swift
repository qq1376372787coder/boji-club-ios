import SwiftUI

/// Remote feature availability configuration; kept intact for remote config & tests.
@MainActor
final class FeatureFlagService: ObservableObject {
    static let shared = FeatureFlagService()
    let aiNativeHome = true
    @Published private(set) var aiEnabled = true
    @Published private(set) var streamingV2 = false
    @Published private(set) var referencesEnabled = false
    @Published private(set) var planSquareEnabled = true

    func apply(remote: ClubRemoteConfig?) {
        referencesEnabled = remote?.config.aiContextReferencesV1 ?? false
        aiEnabled = remote?.config.aiEnabled ?? true
        planSquareEnabled = remote?.config.planSquareEnabled ?? true
        #if DEBUG
        streamingV2 = ProcessInfo.processInfo.environment["BOJI_STREAMING_V2"] == "1" || (remote?.config.aiStreamingV2 ?? false)
        #else
        streamingV2 = remote?.config.aiStreamingV2 ?? false
        #endif
    }
}

// ClubModeCapsulePicker(mode: $mode) .pickerStyle(.segmented) ToolbarItem(placement:
enum ClubShellMode: Hashable { case clubAI, training, records }

private struct ClubDateRoute: Identifiable { let id = UUID(); let date: Date }
/// BUILD170：当天计划只有跑步时，「开始训练」直接打开跑步工作台。
private struct ClubRunLaunchRoute: Identifiable { let id = UUID(); let date: Date; let exerciseID: UUID; let name: String }

/// 训练侧的呈现位。整个 shell 只用**一个** fullScreenCover 承载「训练页 ↔ 完成页」：
/// 结束训练时把内容从训练页换成完成页是同一次呈现内的切换，
/// 不再 `trainingRoute = nil` + `asyncAfter(0.32)` 另开一个 cover 去抢同一个 presenter。
/// 之前两个 cover + 猜时长，才会出现「关掉完成页又弹回记录组数页」这类互相打架。
///
/// BUILD181 #3：原来训练页 id 是 `training-…`、完成页是 `completion-…`，身份一变 SwiftUI 就把全屏页整页收起、再弹一个新的——
/// 用户看到的就是「先退回训练页（甚至首页）一下，再进完成页」。现在完成页沿用训练页的呈现身份（`presentation`），
/// 同一个全屏页里直接换内容；完成页点「继续本场训练」同理（`ClubTrainingRoute.presentationKey`）。
private enum ClubWorkoutCover: Identifiable {
    case training(ClubTrainingRoute)
    case completion(WorkoutCompletionSnapshot, presentation: String)

    var id: String {
        switch self {
        case .training(let route): return route.presentationKey ?? ("workout-" + ClubDates.key(route.date))
        case .completion(let snapshot, let presentation): return presentation.isEmpty ? ("workout-" + snapshot.id.uuidString) : presentation
        }
    }
    /// 只有训练页算「训练界面进行中」，完成页不算（通知路由可继续处理）。
    var isTraining: Bool { if case .training = self { return true } else { return false } }
    /// 同一个全屏页里换了内容（训练 ↔ 完成）时 id 不变，用这个键感知「现在显示的是哪一页」。
    var stateKey: String { id + (isTraining ? "#training" : "#completion") }
}

/// Coordinates the 4-Tab BojiStudioRoot with modal workout, meal, body, plan, and report sheets.
struct ClubAIShellView: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var ai: AIService
    @EnvironmentObject private var account: AccountService
    @EnvironmentObject private var membership: MembershipService
    @EnvironmentObject private var notifications: AppNotificationService
    // 手表遥测约 1Hz 会发布；这里只调用 syncPlan，不需要跟着它重算整个 Tab 宿主。
    @Environment(\.bojiBackgroundServices) private var services
    /// AirPods 头部姿态服务（用于前台点头确认与跑步跑姿提示）。
    @Environment(\.bojiAirPodsService) private var airpods: BojiAirPodsMotionService?
    @Environment(\.scenePhase) private var scenePhase

    @State private var selectedTab: BojiStudioTab = .home
    @State private var trainingScrollAnchor: String?
    @State private var calendarExpanded = false
    @State private var recordsCategory = "训练"
    @State private var mealEntryRoute: ClubComposerMealRoute?
    /// BUILD197：按住说话松手后的半屏确认卡（不再进 .large 长页面）。
    @State private var voiceDraftRoute: MealVoiceDraftRoute196?
    @State private var bodyEntryRoute: ClubDateRoute?
    @State private var shellPush: StudioPushRequest?
    @State private var routedDailyDate = Date()
    @Namespace private var workoutZoom
    @State private var selectedDate = Date()
    @State private var currentDay = ClubDates.key(Date())
    @State private var workoutCover: ClubWorkoutCover?
    @State private var previewWorkoutRoute: ClubTrainingRoute?
    @State private var restDeadlines: [String: ClubRestResume] = [:]
    @State private var creatingForDate: ClubTrainingRoute?
    /// 训前准备 sheet 要"接着"打开训练页时，先把目标记在这里，
    /// 等 sheet 真正 dismiss 完再从 onDismiss 里取出——不再靠 asyncAfter 猜时长。
    /// 完成页 → 训练页已经不再走这里（改成同一个 cover 内的内容切换）。
    @State private var pendingTrainingRoute: ClubTrainingRoute?
    /// 建训 sheet 里点了「开始训练」，等 sheet 收完再开训。
    @State private var startTrainingAfterCreation = false
    @State private var runLaunchRoute: ClubRunLaunchRoute?
    /// BUILD181：新手短片「薄肌的一天」。
    @State private var playDayFilm = false
    // BUILD189 #2a：打开 bojiclub://pack/… 或扫码 → 训练包预览。
    @State private var packLink: BojiPackLink189?
    // v21 #4：打开 bojiclub://plan/…、H5 链接或口令 → 计划导入预览。
    @State private var planLink: BojiPlanLink197?

    private var ownerID: Int? { store.editingAccountID }

    // v18.9-fix：原来是一条 40 多个修饰的长链，类型检查超时；拆成三段，每段单独检查。行为和顺序不变。
    var body: some View {
        shellSystemEvents(shellWorkoutEvents(shellLaunchEvents(shellWithPresentations)))
    }

    /// 开场短片、深链、快捷路由、通知跳转。
    private func shellLaunchEvents<Content: View>(_ content: Content) -> some View {
        content
            .bojiDayFilm(trigger: $playDayFilm)
            // 注册完第一次进首页：等首页站稳（开屏、进场动画结束）再放短片。
            .task(id: account.user?.id) {
                guard let owner = account.user?.id else { return }
                #if DEBUG
                let forced = ProcessInfo.processInfo.environment["BOJI_PREVIEW_DAYFILM"] == "1"
                #else
                let forced = false
                #endif
                guard forced || BojiDayFilmStore.isPending(owner: owner) else { return }
                try? await Task.sleep(for: .milliseconds(900))
                guard !Task.isCancelled, account.user?.id == owner, workoutCover == nil else { return }
                BojiDayFilmStore.clear(owner: owner)
                playDayFilm = true
            }
            // 片尾按钮：短片收完之后才执行，不会和训练页抢同一个呈现位。
            .onReceive(NotificationCenter.default.publisher(for: BojiDayFilmAction.notification)) { notice in
                switch notice.userInfo?["action"] as? String {
                case BojiDayFilmAction.startTraining.rawValue:
                    beginTodayTraining()
                case BojiDayFilmAction.openTraining.rawValue:
                    withAnimation(.snappy) { selectedTab = .training }
                default:
                    break
                }
            }
            .onOpenURL(perform: handleURL)
            .onReceive(NotificationCenter.default.publisher(for: .clubAIStartTraining)) { notice in
                let key = notice.userInfo?["date"] as? String
                let date = key.flatMap(ClubDates.date(fromKey:)) ?? Date()
                // 全屏流程（跑步驾驶舱）在最上层时先记下来，驾驶舱关掉后再开（原来直接丢弃）。
                guard !BojiFlowPresenter.shared.isPresenting else { pendingTrainingRoute = ClubTrainingRoute(date: date); return }
                // BUILD178：倒计时结束 = 明确要进训练页。先把本页管理的所有 sheet 状态一次清空，
                // 让 SwiftUI 自己把整条 sheet 链收掉；原来靠各层 sheet 逐个接力 dismiss，
                // 嵌套两层时第二次 dismiss 常被系统丢掉，最后用 UIKit 强行 dismiss，
                // SwiftUI 状态与界面不一致，训练页就弹不出来（「有时候可以有时候不行」）。
                // BUILD196 #3：倒计时结束 = 直接盖上记录组数页。倒计时还盖在最上面时，把下面整条呈现链一次性无动画收掉，
                // 再无动画打开训练页（训练页自己从倒计时的底色淡出）。原来要等下面的 sheet 一层层带动画退场，
                // 用户看到的就是「一页一页往回退，再进记录页」。
                if notice.userInfo?["source"] as? String == "countdown" {
                    coverTrainingFromCountdown196(date)
                    return
                }
                presentTrainingWhenClear(date)
            }
            .onReceive(NotificationCenter.default.publisher(for: .bojiQuickRoute)) { _ in
                if let route = BojiQuickRoute.take(), let url = URL(string: "bojiclub://" + route) { handleURL(url) }
            }
            .onReceive(NotificationCenter.default.publisher(for: .bojiCompleteCurrentSet)) { notice in
                if let setKey = notice.userInfo?["setKey"] as? String, !setKey.isEmpty {
                    completeSetByKey(setKey)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in refreshDay() }
            .task {
                recomputeActiveWorkout()
                store.refreshClubInsights()
                ai.resume()
            }
    }

    /// 进行中训练、手表开始 / 结束、账号与同步。
    private func shellWorkoutEvents<Content: View>(_ content: Content) -> some View {
        content
            // BUILD181 #2：只在真实数据变更时重算进行中训练快照，避免 body 每次求值都做磁盘 IO。
            .bojiOnChange(of: store.stateVersion) { _, _ in recomputeActiveWorkout() }
            .bojiOnChange(of: store.editingAccountID) { _, _ in recomputeActiveWorkout() }
            .bojiOnChange(of: activeWorkout?.sessionID) { _, _ in
                refreshDay()
                syncTrainingActivity()
            }
            .bojiOnChange(of: workoutCover?.stateKey) { _, _ in
                store.trainingInterfacePresented = workoutCover?.isTraining == true
            }
            .onReceive(NotificationCenter.default.publisher(for: .bojiRestDeadlineChangedExternally)) { _ in
                recomputeActiveWorkout()
                syncTrainingActivity()
            }
            .onReceive(NotificationCenter.default.publisher(for: .bojiWatchCommittedSet)) { _ in
                recomputeActiveWorkout()
                syncTrainingActivity()
            }
            // 手表开始训练（力量或有氧）后，手机 App 自动进入对应训练页。
            .onReceive(NotificationCenter.default.publisher(for: .bojiWatchWorkoutDidStart)) { notice in
                let key = notice.userInfo?["dateKey"] as? String
                let date = key.flatMap(ClubDates.date(fromKey:)) ?? Date()
                recomputeActiveWorkout()
                syncTrainingActivity()
                // BUILD216 #3：手表上发起的户外跑步走 BojiRunEngine；室内有氧（跑步机/爬坡机/椭圆机/单车/划船机/楼梯机/跳绳/游泳）
                // 走 BojiCardioEngine 的手表主导有氧驾驶舱（由 BojiClubApp.attachWatchCardio 弹出），均不得再打开力量记录页，
                // 避免与有氧界面抢占顶层呈现位或将其强行关闭。
                if notice.userInfo?["isRun"] as? Bool == true, BojiRunEngine.shared.isWatchDriven {
                    if BojiRunEngine.shared.isRunActive && !BojiRunEngine.shared.isPresentingCockpit {
                        BojiRunEngine.shared.restoreCockpit()
                    }
                    return
                }
                if notice.userInfo?["isIndoorCardio"] as? Bool == true
                    || WatchLiveWorkoutCoordinator.shared.live?.isIndoorCardio == true
                    || (BojiCardioEngine.shared.isWatchLed && BojiCardioEngine.shared.isSessionActive) {
                    if BojiCardioEngine.shared.isSessionActive && !BojiCardioEngine.shared.isPresentingCockpit {
                        BojiCardioEngine.shared.restoreCockpit()
                    }
                    return
                }
                guard !BojiFlowPresenter.shared.isPresenting else {
                    pendingTrainingRoute = ClubTrainingRoute(date: date)
                    return
                }
                presentTrainingWhenClear(date)
            }
            // BUILD199：手表上舍弃了这场训练：手机这边已同步舍弃，收起这一天的训练页。
            .onReceive(NotificationCenter.default.publisher(for: .bojiWatchWorkoutDiscarded)) { notice in
                let key = notice.userInfo?["dateKey"] as? String
                // 舍弃的是另一场（不是手机当前在练的那一场）时不收起训练页，也不清当前的休息。
                guard notice.userInfo?["closeTraining"] as? Bool != false else {
                    recomputeActiveWorkout()
                    syncTrainingActivity()
                    return
                }
                restDeadlines[key ?? ClubDates.key(Date())] = nil
                recomputeActiveWorkout()
                syncTrainingActivity()
                if case .training(let route)? = workoutCover, key == nil || ClubDates.key(route.date) == key {
                    workoutCover = nil
                }
            }
            // 手表点击完成训练并回传结果后，手机 App 自动进入训练完成结算页。
            .onReceive(NotificationCenter.default.publisher(for: .bojiWatchWorkoutDidFinish)) { notice in
                let key = notice.userInfo?["dateKey"] as? String
                let date = key.flatMap(ClubDates.date(fromKey:)) ?? Date()
                let owner = (notice.userInfo?["ownerID"] as? Int) ?? store.editingAccountID
                let sid = (notice.userInfo?["sessionID"] as? UUID) ?? store.log(for: date).activeWorkoutSessionID
                restDeadlines[ClubDates.key(date)] = nil
                recomputeActiveWorkout()
                TrainingActivityService.shared.end()
                guard let owner, owner == store.editingAccountID else { return }
                services.watchSync?.pendingWatchFinishRoute = nil
                let snapshot = WorkoutCompletionSnapshot(ownerID: owner, date: date, sessionID: sid)
                pendingTrainingRoute = nil
                selectedDate = date
                workoutCover = .completion(snapshot, presentation: workoutCover?.id ?? "")
            }
            .onAppear {
                recomputeActiveWorkout()
                refreshDay()
                if let pendingURL = BojiPendingDeepLink.take() {
                    handleURL(pendingURL)
                }
                syncTrainingActivity()
                // 冷启动时由快捷指令拉起：界面出现后再处理。
                if let route = BojiQuickRoute.take(), let url = URL(string: "bojiclub://" + route) {
                    Task { @MainActor in try? await Task.sleep(for: .milliseconds(400)); handleURL(url) }
                }
            }
            .task(id: account.user?.id) { await considerAutomaticLetter() }
            // BUILD183 #11：老数据里「有动作、没场次」的日子补建场次（每个账号一次）。
            .task(id: account.user?.id) {
                guard let owner = account.user?.id else { return }
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled, account.user?.id == owner, workoutCover == nil else { return }
                store.migrateSessionlessDays183(owner: owner)
            }
            .onReceive(store.syncStatusMonitor.$status.removeDuplicates().dropFirst()) { value in
                if case .synced = value {
                    Task { @MainActor in store.refreshClubInsights() }
                }
            }
            .bojiOnChange(of: notifications.route?.id, initial: true) { _, _ in handleNotificationRoute() }
            .bojiOnChange(of: store.trainingInterfacePresented) { _, visible in
                if !visible { handleNotificationRoute() }
            }
    }

    /// 实时活动（锁屏 / 灵动岛）、前后台切换、切换账号时清空呈现状态。
    private func shellSystemEvents<Content: View>(_ content: Content) -> some View {
        content
            // BUILD185 #12：跑步 / 有氧结束交还实时活动后，力量训练还在进行就重新同步。
            .onReceive(NotificationCenter.default.publisher(for: TrainingActivityService.released)) { _ in
                recomputeActiveWorkout()
                syncTrainingActivity()
            }
            // BUILD185 #12：锁屏 / 灵动岛上点了「+30 秒」「跳过」。
            .onReceive(NotificationCenter.default.publisher(for: TrainingRestCommandQueue.notification)) { _ in
                applyLiveActivityRestCommands()
            }
            // 锁屏 / 灵动岛上点了「完成」：立即在主 App 进程落盘本组并启动组间休息。
            .onReceive(NotificationCenter.default.publisher(for: TrainingIntentQueue.notification)) { _ in
                applyLiveActivityCompletions()
            }
            .bojiOnChange(of: scenePhase) { _, phase in
                if phase == .active {
                    applyLiveActivityCompletions()
                    applyLiveActivityRestCommands()
                    recomputeActiveWorkout()
                    refreshDay()
                    store.refreshClubInsights()
                    // 回到前台：清掉「已结束但一组都没完成」的空场次；把刚才没拉起成功的手表训练再试一次。
                    services.watchSync?.handleLinkBecameActive()
                    ai.resume()
                    syncTrainingActivity()
                    // 锁屏/后台期间手表已结束训练：解锁回到前台立刻补弹完成结算页并关闭灵动岛。
                    if let pendingFinish = services.watchSync?.pendingWatchFinishRoute,
                       pendingFinish.ownerID == store.editingAccountID,
                       let finishDate = ClubDates.date(fromKey: pendingFinish.dateKey) {
                        services.watchSync?.pendingWatchFinishRoute = nil
                        TrainingActivityService.shared.end()
                        let snapshot = WorkoutCompletionSnapshot(ownerID: pendingFinish.ownerID, date: finishDate, sessionID: pendingFinish.sessionID)
                        selectedDate = finishDate
                        workoutCover = .completion(snapshot, presentation: workoutCover?.id ?? "")
                    }
                } else if phase == .background {
                    ai.pause()
                }
            }
            .bojiOnChange(of: store.editingAccountID) { _, _ in
                workoutCover = nil
                restDeadlines = [:]
                mealEntryRoute = nil
                bodyEntryRoute = nil
                voiceDraftRoute = nil
                previewWorkoutRoute = nil
                packLink = nil
                planLink = nil
                runLaunchRoute = nil
                creatingForDate = nil
                shellPush = nil
                recordsCategory = "训练"
                trainingScrollAnchor = nil
                calendarExpanded = false
                selectedDate = Date()
                currentDay = ClubDates.key(Date())
            }
    }

    private var shellWithPresentations: some View {
        BojiStudioRoot(
            selectedDate: $selectedDate,
            calendarExpanded: $calendarExpanded,
            trainingScrollAnchor: $trainingScrollAnchor,
            recordsCategory: $recordsCategory,
            tab: $selectedTab,
            activeWorkout: activeWorkout,
            onStartToday: beginTodayTraining,
            onOpenWorkout: startTrainingFromPlan,
            onResumeWorkout: openActiveWorkout,
            onRecordMeal: { mode, explicitDate in
                // BUILD197：「语音:转写文本」= 按住说话松手后的结果，弹半屏确认卡；其余入口照旧进编辑页。
                func open() {
                    let target = explicitDate ?? selectedDate
                    let mealDate = ClubDates.isFuture(target) ? Date() : target
                    if mode.hasPrefix("语音:") {
                        let text = String(mode.dropFirst(3)).trimmingCharacters(in: .whitespacesAndNewlines)
                        voiceDraftRoute = MealVoiceDraftRoute196(date: mealDate, category: MealCategorySuggestion.recommended(for: mealDate, meals: MainActor.assumeIsolated { store.log(for: mealDate).meals }), text: text)
                    } else {
                        mealEntryRoute = ClubComposerMealRoute(date: mealDate, mode: mode)
                    }
                }
                if !membership.hasMemberAccess {
                    EnvelopePresenter.shared.arm(.logMeal) { open() }
                } else {
                    open()
                }
            },
            onOpenBody: {
                if !membership.hasMemberAccess {
                    EnvelopePresenter.shared.arm(.logBody) {
                        bodyEntryRoute = ClubDateRoute(date: Date())
                    }
                } else {
                    bodyEntryRoute = ClubDateRoute(date: Date())
                }
            },
            pendingPush: shellPush,
            workoutNamespace: workoutZoom
        )
        .background { Color.appBackground.ignoresSafeArea() }
        .safeAreaInset(edge: .top, spacing: 0) { bannerStack }
        .fullScreenCover(item: $workoutCover, onDismiss: {
            store.trainingInterfacePresented = false
            presentPendingTraining()
        }) { cover in
            switch cover {
            case .training(let route): workoutCoverFor(route)
            case .completion(let snapshot, _): workoutCompletionCoverFor(snapshot)
            }
        }
        .sheet(item: $previewWorkoutRoute, onDismiss: presentPendingTraining) { route in
            BojiWorkoutPreviewSheet(date: route.date) {
                // BUILD170：倒计时那边已经发了 .clubAIStartTraining，这里只收页。
                previewWorkoutRoute = nil
            }
        }
        .sheet(item: $creatingForDate, onDismiss: {
            // 与 ProductArchitecture 同一套语义：建训 sheet 只登记意图，收完页再开训。
            if startTrainingAfterCreation {
                startTrainingAfterCreation = false
                startTrainingFromPlan()
            }
        }) { route in
            PlanCreationSheet(date: route.date, onOpenWorkout: {
                selectedDate = route.date
                startTrainingAfterCreation = true
            })
        }
        // BUILD168 P1-1：跑步驾驶舱改为从最上层弹出（BojiFlowPresenter），这里不再把训练页等强制关掉——
        // 驾驶舱就叠在它们上面，关掉驾驶舱会直接把训练页也带走。跑完回到发起的那一页。
        // 驾驶舱关闭后，补处理期间排队的训练通知。
        .onReceive(BojiFlowPresenter.shared.$activeFlowID) { id in
            if id == nil {
                handleNotificationRoute()
                if workoutCover == nil, let route = pendingTrainingRoute, store.log(for: route.date).workoutStartedAt != nil {
                    pendingTrainingRoute = nil
                    presentTrainingWhenClear(route.date)
                }
            }
        }
        // BUILD196（用户反馈）：改回半屏弹窗，不要全屏。
        .sheet(item: $mealEntryRoute) { route in
            MealEditorView(date: route.date, initialEntryMode: route.mode, onSaved: {
                recordsCategory = "饮食"
                withAnimation(.snappy) {
                    selectedTab = .records
                }
                Task { _ = await store.syncNow() }
            })
        }
        .sheet(item: $voiceDraftRoute) { route in
            MealVoiceConfirmSheet196(route: route, onSaved: {
                recordsCategory = "饮食"
                withAnimation(.snappy) { selectedTab = .records }
                Task { _ = await store.syncNow() }
            }, onDismiss: {
                voiceDraftRoute = nil
            })
        }
        .sheet(item: $packLink) { link in BojiPackLinkSheet189(link: link) }
        .sheet(item: $planLink) { link in BojiPlanImportSheet197(link: link) }
        .sheet(item: $bodyEntryRoute) { route in BodyWeightEntrySheet(date: route.date) }
        .sheet(item: $runLaunchRoute) { route in
            BojiRunLaunchSheet(targetDate: route.date, existingExerciseID: route.exerciseID, existingExerciseName: route.name)
        }
    }

    private var bannerStack: some View {
        VStack(spacing: 0) {
            // BUILD170：跑步还在进行但驾驶舱被收起时，给一条「回到跑步」，不再下次启动时突然弹出。
            // #20：跑步收起后改为底部胶囊（BojiRunFloatingCapsule），顶部横幅不再显示。
            if membership.isVerifyingMembership {
                BojiStatusBanner(
                    icon: "crown.fill",
                    title: "会员已购买，正在核验",
                    detail: "可使用全部功能；服务器核验完成后会自动更新，请勿重复购买。",
                    tint: .primary,
                    actionTitle: membership.isBusy ? nil : "重新查询",
                    action: { membership.refreshMembershipStatus() }
                )
            }
            // 同步整理：只有「需要用户处理」的问题才常驻顶部；
            // 「已保存 / 已同步 / 已更新」这类结果说明不再弹横幅（原来几乎每个操作都会顶一条，还要手动点「知道了」）。
            if let message = store.message ?? ai.notice, !BojiNoticeFilter.isRoutine(message) {
                BojiStatusBanner(
                    icon: "info.circle",
                    title: message,
                    tint: BojiColor.textSecondary,
                    actionTitle: "知道了",
                    action: { store.message = nil; ai.notice = nil }
                )
                .task(id: message) {
                    // 普通提示 8 秒后自动收起，不用每次都手动关。
                    try? await Task.sleep(for: .seconds(8))
                    if (store.message ?? ai.notice) == message { store.message = nil; ai.notice = nil }
                }
            }
        }
    }

    /// BUILD181 #2（滚动卡顿）：原来这是个 computed property，在 body 内被读取多次，
    /// 每次都做 2 次 UserDefaults.data(forKey:) + JSONDecoder + 2 次全量快照；
    /// 而 shell 是 4 个 Tab 的宿主，任何 @EnvironmentObject 发布（同步、AI 轮询）都会重算，
    /// 造成所有页面滚动时的周期性卡顿。现在改为 @State 缓存，只在数据版本 / 场景 /
    /// 日期真实变化时刷新（见 body 上的 onChange），body 读取零 IO。
    @State private var cachedActiveWorkout: ActiveWorkoutSnapshot?
    private var activeWorkout: ActiveWorkoutSnapshot? { cachedActiveWorkout }

    private func recomputeActiveWorkout(now: Date = Date()) {
        guard let owner = store.editingAccountID,
              let base = ActiveWorkoutRules.snapshot(state: store.state, now: now),
              let date = ClubDates.date(fromKey: base.dateKey) else {
            cachedActiveWorkout = nil
            return
        }
        let pause = ClubWorkoutPauseStorage.load(owner: owner, date: date, sessionID: base.sessionID)
        let rest = ClubRestStorage.deadline(owner: owner, date: date, sessionID: base.sessionID, unfinished: true)
        cachedActiveWorkout = ActiveWorkoutRules.snapshot(state: store.state, now: now, pause: pause, restEndsAt: rest)
    }

    private func considerAutomaticLetter() async {
        // 用户进入 App 浏览页面时不随机定时强弹信封；仅在用户实际点击功能入口时触发信封弹窗。
    }

    private func presentTrainingDirect(_ date: Date, instant: Bool) {
        if case .training(let existing)? = workoutCover, ClubDates.key(existing.date) == ClubDates.key(date) {
            return
        }
        selectedDate = date
        let route = ClubTrainingRoute(date: date, skipZoomTransition: instant)
        if instant {
            var plain = Transaction()
            plain.disablesAnimations = true
            withTransaction(plain) { workoutCover = .training(route) }
        } else {
            workoutCover = .training(route)
        }
    }

    private func beginTodayTraining() {
        beginTodayTraining(instant: false)
    }

    private func beginTodayTraining(instant: Bool) {
        if activeWorkout != nil { openActiveWorkout(instant: instant); return }
        // v11 #12：当天存在已结束但尚未确认的训练时，直接打开训练页完成确认，不误入新建流程。
        if store.log(for: Date()).hasUnconfirmedTraining {
            presentTrainingDirect(Date(), instant: instant)
            return
        }
        EnvelopePresenter.shared.requireAccess(.startWorkout, hasAccess: membership.hasMemberAccess) {
            selectedDate = Date()
            // BUILD183 #11：看「当前这一场」，不看整天——当天已经练完一场（已保存）或当前这一场没有动作时，
            // 打开开始训练面板；原来看整天有没有动作，会把人送进一个空的训练页。
            let current = store.log(for: Date()).trainingLog
            if current.exercises.isEmpty || current.workoutSavedAt != nil {
                creatingForDate = ClubTrainingRoute(date: Date())
                return
            }
            startTrainingFromPlan()
        }
    }

    private func openActiveWorkout() {
        openActiveWorkout(instant: false)
    }

    private func openActiveWorkout(instant: Bool) {
        guard let snapshot = activeWorkout, let date = ClubDates.date(fromKey: snapshot.dateKey) else { return }
        presentTrainingDirect(date, instant: instant)
    }

    /// BUILD185 #12：应用锁屏 / 灵动岛的休息命令：改存储里的休息截止时间、重排提醒，并通知训练页更新倒计时。
    private func applyLiveActivityRestCommands() {
        let commands = TrainingRestCommandQueue.drain()
        guard !commands.isEmpty else { return }
        recomputeActiveWorkout()
        guard let owner = store.editingAccountID, let snapshot = activeWorkout,
              let date = ClubDates.date(fromKey: snapshot.dateKey) else { return }
        var deadline = ClubRestStorage.deadline(owner: owner, date: date, sessionID: snapshot.sessionID, unfinished: true)
        for command in commands {
            if command == "skip" {
                deadline = nil
            } else if command.hasPrefix("extend:"), let seconds = Double(command.dropFirst("extend:".count)), let current = deadline, current > Date() {
                deadline = min(current.addingTimeInterval(seconds), Date().addingTimeInterval(3600))
            }
        }
        ClubRestStorage.save(deadline, owner: owner, date: date, sessionID: snapshot.sessionID)
        restDeadlines[ClubDates.key(date)] = deadline.map { ClubRestResume(deadline: $0, sessionID: snapshot.sessionID) }
        let plannedTotal = deadline.map { max(1, Int($0.timeIntervalSinceNow.rounded(.up))) } ?? 0
        // 和训练页同一个开关（「组间休息提醒」）。
        let alertsOn = UserDefaults.standard.object(forKey: "training.rest.alerts") as? Bool ?? true
        if let deadline, alertsOn {
            notifications.scheduleRestReminder(until: deadline, on: date)
            notifications.scheduleRestPreAlert(until: deadline, plannedSeconds: plannedTotal, on: date)
            BojiRestAlertEngine.shared.sync(deadline: deadline, plannedSeconds: plannedTotal, alertsEnabled: true)
        } else {
            notifications.cancelRestReminder()
            BojiRestAlertEngine.shared.stop()
        }
        // v13 #2：灵动岛/锁屏跳过或延长休息时，同步通知 Apple Watch。
        services.watchSync?.syncRestState(endsAt: deadline, totalSeconds: plannedTotal, source: "live_activity")
        var info: [String: Any] = ["source": "live_activity"]
        if let deadline { info["deadline"] = deadline; info["totalSeconds"] = plannedTotal }
        NotificationCenter.default.post(name: .bojiRestDeadlineChangedExternally, object: nil, userInfo: info)
        recomputeActiveWorkout()
        syncTrainingActivity()
    }

    /// 锁屏/灵动岛/悬浮胶囊点「完成本组」：智能沿用上一组或历史参考值，杜绝把未填的 0 kg × 10 误标完成，并自动进入组间休息。
    private func applyLiveActivityCompletions() {
        let entries = TrainingIntentQueue.drainEntries()
        guard !entries.isEmpty else { return }
        recomputeActiveWorkout()
        for entry in entries {
            completeSetByKey(entry.setKey, fromExternal: true, completedAt: entry.completedAt)
        }
    }

    private func isBodyweightExercise(_ exercise: Exercise) -> Bool {
        // v11 #13：统一以动作负载模式为准，覆盖全部 266+ 个自重动作。
        exercise.loadMode == .bodyweight
    }

    private func completeSetByKey(_ key: String, fromExternal: Bool = false, completedAt: Date = Date()) {
        recomputeActiveWorkout()
        guard let snapshot = activeWorkout, let date = ClubDates.date(fromKey: snapshot.dateKey) else { return }
        let parts = key.split(separator: "|").map(String.init)
        guard parts.count == 2, let exerciseID = UUID(uuidString: parts[0]), let setID = UUID(uuidString: parts[1]),
              let exercise = store.log(for: date).trainingLog.exercises.first(where: { $0.id == exerciseID }),
              var set = exercise.sets.first(where: { $0.id == setID }),
              !set.validCompletion, set.durationSeconds == nil else { return }

        // 按优先级确定本组真实数值，绝不盲目完成默认 0 kg × 10
        if !set.hasActualEntry {
            if let prevDone = exercise.sets.last(where: { $0.validCompletion && $0.durationSeconds == nil }) {
                set.weight = prevDone.weight
                set.reps = prevDone.reps
            } else if let hist = store.lastCompletedSet(matching: exercise, before: date), hist.durationSeconds == nil {
                set.weight = hist.weight
                set.reps = hist.reps
            } else if set.weight > 0 || isBodyweightExercise(exercise) {
                // 计划已给出有效非 0 重量，或明确属于自重动作
            } else {
                // 既未填重量，又无历史/上一组参考，且非自重动作：拦截误完成并引导进入训练页填写
                if !fromExternal {
                    store.message = "请先填写本组实际重量与次数，再标记完成。"
                    openActiveWorkout()
                }
                syncTrainingActivity()
                return
            }
        }

        set.completed = true
        set.actualEntered = true
        set.completedAt = completedAt
        guard store.updateSet(set, exerciseID: exerciseID, on: date) else {
            recomputeActiveWorkout()
            syncTrainingActivity()
            return
        }

        BojiSmartRest.noteSetCompleted(exerciseID: exerciseID, exerciseName: exercise.displayName, set: set)
        BojiSessionSoundtrack.note(sessionID: store.log(for: date).activeWorkoutSessionID)

        let updatedDay = store.log(for: date).trainingLog
        let restSec = store.plannedRestSecondsForCurrentSet(
            on: date,
            exerciseID: exerciseID,
            liveHeartRateBPM: services.watchSync?.liveHeartRateBPM ?? 0
        )
        var restDeadline: Date? = nil
        if !exercise.isCardioExercise && restSec > 0 && updatedDay.completedSets < updatedDay.totalSets && !snapshot.isPaused {
            let candidate = completedAt.addingTimeInterval(TimeInterval(restSec))
            if candidate > Date() {
                restDeadline = candidate
            }
        }
        if let owner = store.editingAccountID {
            let sid = store.log(for: date).activeWorkoutSessionID ?? snapshot.sessionID
            ClubRestStorage.savePaused(nil, owner: owner, date: date, sessionID: sid)
            ClubRestStorage.save(restDeadline, owner: owner, date: date, sessionID: sid)
            restDeadlines[ClubDates.key(date)] = restDeadline.map { ClubRestResume(deadline: $0, sessionID: sid) }
            let alertsOn = UserDefaults.standard.object(forKey: "training.rest.alerts") as? Bool ?? true
            if let restDeadline, alertsOn {
                notifications.scheduleRestReminder(until: restDeadline, on: date)
                notifications.scheduleRestPreAlert(until: restDeadline, plannedSeconds: restSec, on: date)
                BojiRestAlertEngine.shared.sync(deadline: restDeadline, plannedSeconds: restSec, alertsEnabled: true)
            } else {
                notifications.cancelRestReminder()
                BojiRestAlertEngine.shared.stop()
            }
            services.watchSync?.syncRestState(
                endsAt: restDeadline,
                totalSeconds: restDeadline == nil ? 0 : restSec,
                source: fromExternal ? "live_activity" : "phone"
            )
            var info: [String: Any] = ["source": fromExternal ? "live_activity" : "quick_complete"]
            if let restDeadline {
                info["deadline"] = restDeadline
                info["totalSeconds"] = restSec
            }
            NotificationCenter.default.post(name: .bojiRestDeadlineChangedExternally, object: nil, userInfo: info)
        }
        recomputeActiveWorkout()
        syncTrainingActivity()
        services.watchSync?.syncPlan(from: store, on: date)
    }

    private func syncTrainingActivity() {
        if let date = activeWorkout.flatMap({ ClubDates.date(fromKey: $0.dateKey) }) {
            store.restoreWorkoutPause(on: date)
        }
        guard let owner = store.editingAccountID,
              let snapshot = activeWorkout,
              let date = ClubDates.date(fromKey: snapshot.dateKey) else {
            TrainingActivityService.shared.end()
            BojiAppModel.shared.airpods.setWorkoutStandby(false)
            return
        }
        BojiAppModel.shared.airpods.setWorkoutStandby(!snapshot.isPaused)
        let pausedRest = ClubRestStorage.pausedRemaining(owner: owner, date: date, sessionID: snapshot.sessionID, unfinished: true)
        let nextRest = store.plannedRestSecondsForCurrentSet(on: date, liveHeartRateBPM: services.watchSync?.liveHeartRateBPM ?? 0)
        TrainingActivityService.shared.sync(snapshot: snapshot, restPausedRemaining: pausedRest, nextRestSeconds: nextRest)
    }

    private func startTrainingFromPlan() {
        EnvelopePresenter.shared.requireAccess(.startWorkout, hasAccess: membership.hasMemberAccess) {
            let day = store.log(for: selectedDate).trainingLog
            // BUILD183 #11 兜底：当前这一场一个动作都没有时，不打开空的训练页（截图那页），改为打开开始训练面板。
            if day.exercises.isEmpty, activeWorkout == nil {
                creatingForDate = ClubTrainingRoute(date: selectedDate)
                return
            }
            // BUILD170：只有跑步、还没跑过 → 直接进跑步工作台，不经过记录组数页。
            if Calendar.current.isDateInToday(selectedDate), day.workoutStartedAt == nil,
               !day.exercises.isEmpty, day.exercises.allSatisfy(\.isRunningExercise),
               let run = day.exercises.first(where: { !$0.sets.contains(where: \.validCompletion) }) {
                runLaunchRoute = ClubRunLaunchRoute(date: selectedDate, exerciseID: run.id, name: run.displayName)
                return
            }
            let shouldPreview = Calendar.current.isDateInToday(selectedDate)
                && !day.exercises.isEmpty
                && day.workoutStartedAt == nil
                && day.workoutEndedAt == nil
                && day.workoutSavedAt == nil
            if shouldPreview {
                previewWorkoutRoute = ClubTrainingRoute(date: selectedDate)
            } else {
                workoutCover = .training(ClubTrainingRoute(date: selectedDate))
            }
        }
    }

    private func restDeadline(for date: Date) -> Date? {
        guard let saved = restDeadlines[ClubDates.key(date)], saved.deadline > Date(),
              saved.sessionID == store.log(for: date).activeWorkoutSessionID else { return nil }
        return saved.deadline
    }

    private func handleNotificationRoute() {
        guard let route = notifications.route, route.accountID == store.editingAccountID else { return }
        if route.kind == "report" {
            routedDailyDate = ClubDates.date(fromKey: route.date) ?? Date()
            shellPush = StudioPushRequest(route: .daily(ClubDates.key(routedDailyDate)))
            notifications.route = nil
            return
        }
        if ["weekly_review", "weekly_center", "club_weekly"].contains(route.kind) {
            let key = route.date.isEmpty ? ClubDates.key(WeeklyReportWindow.previous().end) : route.date
            shellPush = StudioPushRequest(route: .weekly(key))
            notifications.route = nil
            return
        }
        // Let BojiClubApp's sheet router handle meal / body / task / club_workout notifications.
        guard route.kind == "training", let date = ClubDates.date(fromKey: route.date) else {
            return
        }
        // BUILD216 #3：「手表正在训练」通知回跳：手表主导的室内有氧优先恢复有氧驾驶舱，跑步恢复跑步镜像页。
        if BojiCardioEngine.shared.isWatchLed, BojiCardioEngine.shared.isSessionActive {
            BojiCardioEngine.shared.restoreCockpit()
            notifications.route = nil
            return
        }
        if BojiRunEngine.shared.isWatchDriven, BojiRunEngine.shared.isRunActive {
            BojiRunEngine.shared.restoreCockpit()
            notifications.route = nil
            return
        }
        // Keep the route queued until an active full-screen training cover closes.
        guard workoutCover == nil, !store.trainingInterfacePresented, !BojiFlowPresenter.shared.isPresenting else { return }
        selectedDate = date
        workoutCover = .training(ClubTrainingRoute(date: date))
        notifications.route = nil
    }

    /// 上一个 modal 收完之后再打开训练页。
    /// 原来靠 `asyncAfter(0.18/0.3)` 猜转场时长：短于系统动画就会两个 modal 撞在同一个 presenter 上，
    /// 表现是点了没反应、或者停在原页不动；onDismiss 是系统确认"收完了"之后才回调，不存在这个窗口。
    private func presentPendingTraining() {
        guard let route = pendingTrainingRoute else { return }
        pendingTrainingRoute = nil
        selectedDate = route.date
        workoutCover = .training(ClubTrainingRoute(date: route.date))
    }

    /// BUILD170：等呈现链上的 sheet 全部收完、没有转场在进行时再打开记录组数页。
    /// 倒计时结束时，发起它的 sheet（训练 tab 的计划 sheet / 预览 sheet）往往还在退场，
    /// 这时直接设 workoutCover 会被系统丢掉——表现就是「倒计时完又回到训练页」。
    /// BUILD196 #3：见 .clubAIStartTraining 处理。
    private func coverTrainingFromCountdown196(_ date: Date) {
        selectedDate = date
        let finish = {
            var plain = Transaction()
            plain.disablesAnimations = true
            withTransaction(plain) {
                startTrainingAfterCreation = false
                creatingForDate = nil
                previewWorkoutRoute = nil
                runLaunchRoute = nil
                mealEntryRoute = nil
                bodyEntryRoute = nil
            }
            // 其它页面自己持有的 sheet（训练包列表、我的计划里的预览……）跟着把状态清掉，和界面保持一致。
            NotificationCenter.default.post(name: .bojiTrainingFlowDidCover196, object: nil)
            presentTrainingWhenClear(date, instant: true)
        }
        if let root = BojiFlowPresenter.rootController(), root.presentedViewController != nil, workoutCover == nil {
            root.dismiss(animated: false) { finish() }
        } else {
            finish()
        }
    }

    private func presentTrainingWhenClear(_ date: Date, attempt: Int = 0, instant: Bool = false) {
        selectedDate = date
        if case .training(let route)? = workoutCover, ClubDates.key(route.date) == ClubDates.key(date) { return }
        let root = BojiFlowPresenter.rootController()
        let top = BojiFlowPresenter.topController()
        let busy = top?.transitionCoordinator != nil || top?.isBeingDismissed == true || top?.isBeingPresented == true
        let sheetStillUp = workoutCover == nil && root?.presentedViewController != nil
        // 等到第 8 次（约 1 秒）仍有本页的 sheet 没收，再清一次状态（防止接力中途被重新赋值）。
        if attempt == 8, sheetStillUp {
            creatingForDate = nil; previewWorkoutRoute = nil; runLaunchRoute = nil; mealEntryRoute = nil; bodyEntryRoute = nil
        }
        // 最多等约 2.4 秒。
        if (busy || sheetStillUp) && attempt < 20 {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(120))
                presentTrainingWhenClear(date, attempt: attempt + 1, instant: instant)
            }
            return
        }
        if sheetStillUp, let root {
            // 仍有残留 sheet：直接收掉再开训练页，绝不让人停在原地。
            root.dismiss(animated: false) {
                openTrainingCover196(date, instant: instant)
            }
            return
        }
        openTrainingCover196(date, instant: instant)
    }

    private func openTrainingCover196(_ date: Date, instant: Bool) {
        let route = ClubTrainingRoute(date: date, revealFromCountdown: instant)
        if instant {
            var plain = Transaction()
            plain.disablesAnimations = true
            withTransaction(plain) { workoutCover = .training(route) }
        } else {
            workoutCover = .training(route)
        }
    }

    private func refreshDay(now: Date = Date()) {
        let key = ClubDates.key(now)
        if ClubDates.key(selectedDate) == currentDay {
            if WorkoutTiming.isOngoing(store.log(for: selectedDate), on: selectedDate, now: now) { return }
            selectedDate = now
        }
        currentDay = key
    }

    private func handleURL(_ url: URL) {
        if let pLink = BojiPlanShareCodec197.parse(url) {
            planLink = pLink
            return
        }
        if let link = BojiPackLink189.parse(url) {
            packLink = link
            return
        }
        guard url.scheme == "bojiclub" else { return }
        switch url.host {
        case "cardio":
            if BojiCardioEngine.shared.isSessionActive {
                BojiCardioEngine.shared.restoreCockpit()
            }
        case "run":
            if BojiRunEngine.shared.isRunActive {
                BojiRunEngine.shared.restoreCockpit()
            }
        case "training":
            NotificationCenter.default.post(name: .bojiDismissBrandOpening, object: nil)
            if BojiCardioEngine.shared.isSessionActive {
                BojiCardioEngine.shared.restoreCockpit()
                return
            }
            if BojiRunEngine.shared.isRunActive {
                BojiRunEngine.shared.restoreCockpit()
                return
            }
            recomputeActiveWorkout()
            let date = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
                .first(where: { $0.name == "date" })?.value.flatMap(ClubDates.date(fromKey:)) ?? Date()
            if case .training(let existing)? = workoutCover, ClubDates.key(existing.date) == ClubDates.key(date) {
                return
            }
            selectedDate = date
            if Calendar.current.isDateInToday(date) {
                beginTodayTraining(instant: true)
            } else {
                presentTrainingDirect(date, instant: true)
            }
        case "meal-camera":
            if !membership.hasMemberAccess {
                EnvelopePresenter.shared.arm(.logMeal) {
                    mealEntryRoute = ClubComposerMealRoute(date: Date(), mode: "photo")
                }
            } else {
                mealEntryRoute = ClubComposerMealRoute(date: Date(), mode: "photo")
            }
        case "meal-voice":
            // BUILD178c：Siri / 操作按钮 / 控制中心「语音记一餐」。
            if !membership.hasMemberAccess {
                EnvelopePresenter.shared.arm(.logMeal) { mealEntryRoute = ClubComposerMealRoute(date: Date(), mode: "voice") }
            } else {
                mealEntryRoute = ClubComposerMealRoute(date: Date(), mode: "voice")
            }
        case "meal":
            recordsCategory = "饮食"
            withAnimation(.snappy) { selectedTab = .records }
            if !membership.hasMemberAccess {
                EnvelopePresenter.shared.arm(.logMeal) {
                    mealEntryRoute = ClubComposerMealRoute(date: Date(), mode: "manual")
                }
            } else {
                mealEntryRoute = ClubComposerMealRoute(date: Date(), mode: "manual")
            }
        case "report":
            // BUILD170：小组件「今日简报」→ 日报详情。
            let key = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
                .first(where: { $0.name == "date" })?.value ?? ClubDates.key(Date())
            shellPush = StudioPushRequest(route: .daily(key))
        case "records":
            withAnimation(.snappy) { selectedTab = .records }
        case "home":
            withAnimation(.snappy) { selectedTab = .home }
        default:
            break
        }
    }

    /// 训练完成页。替换掉原来独立挂在 shell 上的第二个 fullScreenCover，
    /// 现在它和训练页共用一个呈现位，收页/换页都由 `workoutCover` 决定。
    private func workoutCompletionCoverFor(_ snapshot: WorkoutCompletionSnapshot) -> some View {
        NavigationStack {
            ClubWorkoutSummaryView(
                date: snapshot.date,
                sessionID: snapshot.sessionID ?? store.log(for: snapshot.date).activeWorkoutSessionID ?? UUID(),
                isFreshFinish: true,
                onEditWorkout: {
                    // 完成页 → 训练页：同一个全屏页里换内容（沿用呈现身份），不收起、不重新弹出。
                    workoutCover = .training(ClubTrainingRoute(date: snapshot.date, presentationKey: workoutCover?.id))
                },
                onCloseWorkout: {
                    workoutCover = nil
                }
            )
        }
    }

    private func workoutCoverFor(_ route: ClubTrainingRoute) -> some View {
        NavigationStack {
            WorkoutView(
                selectedDate: .constant(route.date),
                focused: true,
                initialRestEnd: restDeadline(for: route.date),
                restChanged: { deadline in
                    restDeadlines[ClubDates.key(route.date)] = deadline.map {
                        ClubRestResume(deadline: $0, sessionID: store.log(for: route.date).activeWorkoutSessionID)
                    }
                },
                onWorkoutFinished: { snapshot in
                    // 同一次呈现内把内容换成完成页；不另开 cover，也不猜转场时长。
                    // BUILD181 #3：沿用训练页的呈现身份，结束确认面板往下收的同时，后面露出来的已经是完成页。
                    pendingTrainingRoute = nil
                    workoutCover = .completion(snapshot, presentation: workoutCover?.id ?? "")
                }
            )
            .id(route.id)
            .modifier(WorkoutZoomTransition(namespace: workoutZoom, enabled: !route.skipZoomTransition && !route.revealFromCountdown))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        BojiHaptics.tick()
                        workoutCover = nil
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .accessibilityLabel("收起")
                    .accessibilityIdentifier("v2-workout-collapse")
                }
            }
        }
        // BUILD196 #3：从倒计时进来时，先盖一层倒计时的底色再淡出——视觉上就是「GO 溶解，记录页浮现」。
        .overlay {
            if route.revealFromCountdown { BojiCountdownRevealVeil196() }
        }
    }
}

/// 从训练胶囊放大进入训练页（iOS 18+；深链/灵动岛直达或旧系统退化为无额外 zoom 跳跃）。
private struct WorkoutZoomTransition: ViewModifier {
    let namespace: Namespace.ID
    var enabled: Bool = true
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *), enabled {
            content.navigationTransition(.zoom(sourceID: "workout", in: namespace))
        } else {
            content
        }
    }
}

/// 哪些提示属于「操作结果说明」，不需要打断用户。
enum BojiNoticeFilter {
    static func isRoutine(_ message: String) -> Bool {
        let routine = ["已同步", "同步完成", "已保存", "已更新", "已导入", "已恢复", "已确认", "已撤销", "已添加", "已删除"]
        let problem = ["失败", "未能", "无法", "错误", "异常", "请", "暂停", "过期", "冲突", "需要"]
        return routine.contains(where: message.contains) && !problem.contains(where: message.contains)
    }
}

extension Notification.Name {
    static let bojiPlanApplied135 = Notification.Name("bojiPlanApplied135")
    static let clubShellReturnToToday = Notification.Name("clubShellReturnToToday")
    static let clubDeviceSetupFinished = Notification.Name("clubDeviceSetupFinished")
    static let bojiCompleteCurrentSet = Notification.Name("bojiCompleteCurrentSet")
}

extension Notification.Name {
    /// BUILD185 #12：休息截止时间被锁屏 / 灵动岛改了（userInfo["deadline"] 为新的截止时间，没有 = 跳过）。
    static let bojiRestDeadlineChangedExternally = Notification.Name("bojiRestDeadlineChangedExternally")
}

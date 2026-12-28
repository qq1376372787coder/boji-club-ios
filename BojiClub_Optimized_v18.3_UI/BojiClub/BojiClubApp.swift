import SwiftUI
import Combine
import AuthenticationServices
import UserNotifications
import UIKit


/// 一根「不订阅 objectWillChange」的服务引用。
/// `@EnvironmentObject` 无论 body 有没有读这个属性，都会订阅 objectWillChange；
/// 把它挂在 RootView 上，等于让整条 App 视图链跟着高频服务每帧重算（全局掉帧）。
/// RootView 只在「继续跑步」这个按钮动作里要传一下耳机服务，用普通 Environment 值就够。
private struct BojiAirPodsServiceKey: EnvironmentKey {
    static let defaultValue: BojiAirPodsMotionService? = nil
}

extension EnvironmentValues {
    var bojiAirPodsService: BojiAirPodsMotionService? {
        get { self[BojiAirPodsServiceKey.self] }
        set { self[BojiAirPodsServiceKey.self] = newValue }
    }
}

/// 顶层只需要「调用方法」、不需要「跟着它的发布重算」的服务。
///
/// `@EnvironmentObject` 无论 body 有没有读该属性都会订阅 objectWillChange。
/// RootView / Tab 宿主只是调用 `activate` / `syncPlan` 这类方法，
/// 却因为订阅关系，让这些服务每次发布都把整条页面链重算一遍。
/// 这里用普通 Environment 传引用：调用照样能用，发布不再触发重算。
struct BojiBackgroundServices {
    var weekly: WeeklyReviewService?
    var health: HealthDataService?
    var watchSync: BojiWatchSyncService?
    var imuFlywheel: BojiIMUFlywheelStore?
}

private struct BojiBackgroundServicesKey: EnvironmentKey {
    static let defaultValue = BojiBackgroundServices()
}

extension EnvironmentValues {
    var bojiBackgroundServices: BojiBackgroundServices {
        get { self[BojiBackgroundServicesKey.self] }
        set { self[BojiBackgroundServicesKey.self] = newValue }
    }
}

/// 全局服务容器：只持有，不订阅。见 `BojiClubApp` 里的说明。
@MainActor
final class BojiAppModel {
    static let shared = BojiAppModel()
    let store = AppStore()
    let ai = AIService()
    let account = AccountService()
    let health = HealthDataService()
    let weekly = WeeklyReviewService()
    let membership = MembershipService()
    let notifications = AppNotificationService()
    let automation = ClubAutomationService()
    let airpods = BojiAirPodsMotionService()
    let watchSync = BojiWatchSyncService()
    let imuFlywheel = BojiIMUFlywheelStore()
    let runEngine = BojiRunEngine.shared
    let runTrackStore = BojiRunTrackStore.shared
    private init() {}
}

@main
struct BojiClubApp: App {
    @UIApplicationDelegateAdaptor(ClubPushDelegate.self) private var pushDelegate
    // BUILD178g：这 14 个全局对象原来都用 @StateObject 挂在 App 上。@StateObject 会让 App 的 body 订阅
    // 它们的每一次发布——记录同步、AI 任务轮询、健康刷新、手表遥测、跑步计时……任何一个动一下，
    // 整个根视图（含 13 个 environmentObject 注入和 BojiBackgroundServices 的新实例）就被重新求值一次，
    // 再带着页面链往下传。现在由一个「不发布」的容器持有，根只订阅主题（切主题要换调色板）。
    private let model = BojiAppModel.shared
    private var store: AppStore { model.store }
    private var ai: AIService { model.ai }
    private var account: AccountService { model.account }
    private var health: HealthDataService { model.health }
    private var weekly: WeeklyReviewService { model.weekly }
    private var membership: MembershipService { model.membership }
    private var notifications: AppNotificationService { model.notifications }
    private var automation: ClubAutomationService { model.automation }
    private var airpods: BojiAirPodsMotionService { model.airpods }
    private var watchSync: BojiWatchSyncService { model.watchSync }
    private var imuFlywheel: BojiIMUFlywheelStore { model.imuFlywheel }
    @StateObject private var theme = BojiThemeManager.shared
    private var runEngine: BojiRunEngine { model.runEngine }
    private var runTrackStore: BojiRunTrackStore { model.runTrackStore }
    @State private var showingLaunch = true
    @Environment(\.scenePhase) private var appPhase

    init() {
        // BUILD168 P0-5：所有输入框（含 sheet、搜索栏、数字键盘）统一带「完成」收起键盘。
        ClubKeyboardAccessory.install()
        // BUILD169：日报 / 周报后台刷新任务必须在启动阶段注册。
        ClubReportScheduler.register()
        #if DEBUG
        BojiPresentationAudit.install()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                // 窗口底色固定为 Color.appBackground（浅色 #F5F5F6）。
                // 页面自己已经刷了同一个色，但转场、安全区、以及个别没刷底的位置
                // 原来透出的是窗口系统默认灰，取样就会差 1/255。
                Color.appBackground.ignoresSafeArea()
                RootView().environmentObject(store).environmentObject(ai).environmentObject(account)
                    .environmentObject(health)
                    .environmentObject(weekly)
                    .environmentObject(membership)
                    .environmentObject(notifications)
                    .environmentObject(automation)
                    .environmentObject(airpods)
                    .environmentObject(watchSync)
                    .environmentObject(imuFlywheel)
                    .environmentObject(theme)
                    .environmentObject(runEngine)
                    .environmentObject(runTrackStore)
                    .environment(\.bojiTheme, theme.palette)
                    .environment(\.bojiAirPodsService, airpods)
                    .environment(\.bojiBackgroundServices, BojiBackgroundServices(
                        weekly: weekly,
                        health: health,
                        watchSync: watchSync,
                        imuFlywheel: imuFlywheel
                    ))
                    .task { await Routes215.shared.refresh() }
                    .onAppear {
                        watchSync.bind(store: store, airpods: airpods, flywheel: imuFlywheel)
                        watchSync.syncPlan(from: store, on: Date())
                        installFlowEnvironment()
                    }
                if showingLaunch {
                    LaunchArtworkView(isPresented: $showingLaunch)
                        .zIndex(10)
                        .transition(.opacity)
                }
            }
            .tint(.primary)
            .environment(\.locale, Locale(identifier: "zh_CN"))
            .bojiOnChange(of: appPhase) { _, phase in
                guard phase == .background else { return }
                // BUILD169：进入后台时排好下一次后台生成与到点提醒。
                ClubReportScheduler.scheduleNext(settings: automation.settings)
                let jobs = ai.jobs
                let unfinished = ["failed", "deleted", "discarded", "expired", "rejected"]
                ClubReportScheduler.scheduleReminder(settings: automation.settings, owner: account.user?.id, allowsAI: ai.routingConsentGranted, reportExists: { key in
                    jobs.contains { $0.request.kind == "report" && $0.request.date == key && !unfinished.contains($0.status) }
                }, weeklyExists: { key in
                    jobs.contains { job in
                        let purpose = job.request.payload["purpose"]?.string ?? job.result?.coach?.purpose
                        return purpose == "weekly" && job.request.date == key && !unfinished.contains(job.status)
                    }
                })
                // BUILD170：没记晚餐 → 日报前 1 小时提醒；小组件里的「今日简报」一起更新。
                let todayKey = ClubDates.key(Date())
                ClubReportScheduler.scheduleDinnerNudge(
                    settings: automation.settings,
                    owner: account.user?.id,
                    allowsAI: ai.routingConsentGranted,
                    dinnerLogged: store.log(for: Date()).meals.contains { $0.category == "晚餐" },
                    reportExists: jobs.contains { $0.request.kind == "report" && $0.request.date == todayKey && $0.status == "succeeded" }
                )
                let latest = jobs
                    .filter { $0.request.kind == "report" && $0.status == "succeeded" && !(store.state.deletedAIJobIDs ?? []).contains($0.id) }
                    .max { $0.request.date == $1.request.date ? $0.created < $1.created : $0.request.date < $1.request.date }
                BojiReportBriefStore.save(
                    latest.map { BojiReportBrief(date: $0.request.date, headline: $0.result?.summary ?? "", dailyHour: automation.settings.dailyHour, updatedAt: Date()) }
                        ?? BojiReportBrief(date: "", headline: "", dailyHour: automation.settings.dailyHour, updatedAt: Date())
                )
            }
        }
    }
}

extension BojiClubApp {
    /// BUILD168 P1-1：UIKit 承载的全屏流程（跑步驾驶舱）拿不到 SwiftUI 树上的 environmentObject，这里统一补齐。
    fileprivate func installFlowEnvironment() {
        let store = store, ai = ai, account = account, health = health, weekly = weekly
        let membership = membership, notifications = notifications
        let automation = automation, airpods = airpods, watchSync = watchSync, imuFlywheel = imuFlywheel
        let theme = theme, runEngine = runEngine, runTrackStore = runTrackStore
        // BUILD169：后台刷新任务被拉起时：同步记录 → 检查并提交日报 / 周报 → 留一点时间给任务轮询。
        ClubReportScheduler.handler = {
            guard account.user != nil else { return }
            await store.syncNow()
            automation.evaluate(store: store, ai: ai, account: account, membership: membership)
            ai.resume()
            try? await Task.sleep(for: .seconds(20))
        }
        BojiFlowPresenter.shared.environment = { content in
            AnyView(
                content
                    .environmentObject(store).environmentObject(ai).environmentObject(account)
                    .environmentObject(health).environmentObject(weekly)
                    .environmentObject(membership).environmentObject(notifications).environmentObject(automation)
                    .environmentObject(airpods).environmentObject(watchSync).environmentObject(imuFlywheel)
                    .environmentObject(theme).environmentObject(runEngine).environmentObject(runTrackStore)
                    .environment(\.bojiTheme, theme.palette)
                    .environment(\.bojiAirPodsService, airpods)
                    .environment(\.bojiBackgroundServices, BojiBackgroundServices(
                        weekly: weekly, health: health, watchSync: watchSync, imuFlywheel: imuFlywheel
                    ))
                    .environment(\.locale, Locale(identifier: "zh_CN"))
                    .tint(.primary)
            )
        }
    }
}

private struct LaunchArtworkView: View {
    @Binding var isPresented: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        ZStack {
            Color("LaunchBackground").ignoresSafeArea()
            BojiBrandMark(size:96)
        }
        .allowsHitTesting(false).accessibilityHidden(true)
        .task {
            guard isPresented else { return }
            // Match the native launch screen and yield immediately to the real UI.
            await Task.yield()
            withAnimation(reduceMotion ? nil : .easeOut(duration:0.18)) { isPresented = false }
        }
    }
}

/// 通知路由里需要「推栈」打开的报告页面（日报 / 周报）。
enum PushedReportPage: Identifiable, Hashable {
    case daily(String)
    case weekly(String)

    var id: String {
        switch self {
        case .daily(let key): return "daily/" + key
        case .weekly(let key): return "weekly/" + key
        }
    }
}

enum ClubOccasionDates {
    private static let fractionalFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let standardFormatter = ISO8601DateFormatter()

    static func parse(_ value: String) -> Date? {
        fractionalFormatter.date(from: value) ?? standardFormatter.date(from: value)
    }
}

struct RootView: View {
    // 这几个服务只调用方法、不读 @Published，所以走普通 Environment：
    // 用 @EnvironmentObject 会让它们每次发布都带着整条页面链重算。
    @Environment(\.bojiBackgroundServices) private var services
    // 性能优化：automation / runTrackStore 不再通过 @EnvironmentObject 订阅，
    // 避免后台轮询状态或跑步记录变动导致 RootView 带动整棵页面树重算；
    // 真正需要响应的属性改为定点 onReceive 监听。
    private var automation: ClubAutomationService { BojiAppModel.shared.automation }
    @EnvironmentObject private var account: AccountService
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var ai: AIService
    @EnvironmentObject private var membership: MembershipService
    @EnvironmentObject private var notifications: AppNotificationService
    @Environment(\.scenePhase) private var scenePhase
    private var runEngine: BojiRunEngine { BojiRunEngine.shared }
    private var runTrackStore: BojiRunTrackStore { BojiRunTrackStore.shared }
    // 不要用 @EnvironmentObject：耳机姿态服务在收帧时会发布，RootView 不该跟着它重算整条页面链。
    @Environment(\.bojiAirPodsService) private var airpods: BojiAirPodsMotionService?
    @State private var showRecordRepair = false
    @State private var defaultsSyncTask: Task<Void, Never>?
    @State private var pushedReportPage: PushedReportPage?
    @State private var lastForegroundSyncAt: Date?
    @State private var lastForegroundSyncUserID: Int?
    @State private var pendingCardioDraft: BojiCardioDraft? = nil
    @State private var pendingRunDraft: BojiRunDraft? = nil
    @State private var lastIncludeHealthRecovery: Bool? = nil
    @AppStorage("remoteConfig.dismissedVersion") private var dismissedConfigVersion = -1
    @ObservedObject private var envelope = EnvelopePresenter.shared

    var body: some View {
        foregroundContent
        .bojiBrandOpening()
        // v13 #11：在根视图尽早截获灵动岛/深链 URL：冷启动时立刻关闭开屏动画并暂存深链，避免先卡在首页/训练页再二次跳转。
        .onOpenURL { url in
            if url.scheme == "bojiclub", ["training", "run", "cardio"].contains(url.host ?? "") {
                NotificationCenter.default.post(name: .bojiDismissBrandOpening, object: nil)
                if account.phase != .ready {
                    BojiPendingDeepLink.stash(url)
                }
            }
        }
        // BUILD196 v3：全 App 唯一的提示条出口。
        .bojiToastHost()
        .sheet(item: $envelope.feature, onDismiss: { envelope.noteDismissed() }) { feature in
            MembershipEnvelopeSheet(feature: feature)
        }
        .bojiOnChange(of: membership.hasMemberAccess, initial: true) { _, _ in applyMemberAccess() }
        .bojiOnChange(of: account.phase) { _, _ in applyMemberAccess() }
        .bojiOnChange(of: membership.trialEndsAt) { _, _ in syncOccasionNotes() }
            // BUILD168 P1-1：驾驶舱改由 BojiFlowPresenter 从最上层弹出（见 Design.swift），
            // 不再挂在 RootView 上和下面的训练页 / sheet 抢呈现位，也不需要 ClubAIShell 强制清场。
            .onReceive(BojiRunEngine.shared.$isPresentingCockpit.removeDuplicates()) { presenting in
                if presenting {
                    BojiFlowPresenter.shared.present(id: "run-cockpit", onDismissed: {
                        // 非引擎主动关闭：还在跑就转为「最小化」（首页横幅可回到跑步），不在跑就收尾。
                        BojiRunEngine.shared.handleCockpitDismissedExternally()
                    }) {
                        BojiRunCockpitRootView()
                    }
                } else {
                    BojiFlowPresenter.shared.dismiss(id: "run-cockpit")
                }
            }
            // 室内有氧仪表盘同样由 BojiFlowPresenter 顶层托管，彻底脱离外层 sheet 生命周期，切后台/回桌面绝不丢失。
            .onReceive(BojiCardioEngine.shared.$isPresentingCockpit.removeDuplicates()) { presenting in
                if presenting {
                    BojiFlowPresenter.shared.present(id: "cardio-cockpit", onDismissed: {
                        BojiCardioEngine.shared.handleCockpitDismissedExternally()
                    }) {
                        BojiCardioCockpitRootView()
                    }
                } else {
                    BojiFlowPresenter.shared.dismiss(id: "cardio-cockpit")
                }
            }
            // BUILD213 #4：手表上开始的室内有氧，手机自动进和手机发起时同一个有氧页面（手表主导模式）。
            .onReceive(WatchLiveWorkoutCoordinator.shared.$live) { live in
                attachWatchCardio(live)
            }
            .bojiOnChange(of: account.phase) { _, _ in
                attachWatchCardio(WatchLiveWorkoutCoordinator.shared.live)
            }
            .onReceive(BojiCardioEngine.shared.$pendingDraft) { draft in
                pendingCardioDraft = draft
            }
            .onReceive(BojiRunTrackStore.shared.$pendingDraft) { draft in
                pendingRunDraft = draft
            }
            .alert(
                "检测到未结束的室内有氧",
                isPresented: Binding(
                    get: {
                        account.phase == .ready
                            && pendingCardioDraft != nil
                            && !BojiCardioEngine.shared.isPresentingCockpit
                            && !BojiCardioEngine.shared.isSessionActive
                            && ProcessInfo.processInfo.environment["BOJI_AUDIT_SCREEN"] == nil
                    },
                    set: { _ in }
                )
            ) {
                Button("继续训练") {
                    if let draft = pendingCardioDraft {
                        BojiCardioEngine.shared.resumeDraft(
                            draft,
                            store: store,
                            watchSync: services.watchSync,
                            health: services.health
                        )
                    }
                }
                Button("放弃草稿", role: .destructive) {
                    BojiCardioEngine.shared.discardPendingDraft()
                }
            } message: {
                if let draft = pendingCardioDraft {
                    Text("上次 \(draft.displayTitle) 已进行 \(BojiCardioMath.clockLabel(seconds: draft.elapsedSeconds))，是否继续计时？")
                }
            }
            .alert(
                "检测到未结束的跑步",
                isPresented: Binding(
                    get: {
                        account.phase == .ready
                            && pendingCardioDraft == nil
                            && pendingRunDraft != nil
                            && !runEngine.isPresentingCockpit
                            && !runEngine.isRunActive
                            && ProcessInfo.processInfo.environment["BOJI_AUDIT_SCREEN"] == nil
                    },
                    set: { _ in }
                )
            ) {
                Button("继续跑步") {
                    if let draft = pendingRunDraft {
                        runEngine.resumeDraft(
                            draft,
                            store: store,
                            watchSync: services.watchSync,
                            airpods: airpods,
                            bodyWeightKG: store.effectiveWeightKilograms(for: Date()) ?? store.state.profile.weight
                        )
                    }
                }
                Button("放弃草稿", role: .destructive) {
                    runEngine.discardPendingDraft()
                }
            } message: {
                if let draft = pendingRunDraft {
                    Text("上次 \(draft.mode.title) 已记录 \(draft.distanceKM.formatted(.number.precision(.fractionLength(2)))) km，是否继续？")
                }
            }
    }

    @ViewBuilder private var remoteConfigNotice: some View {
        if let config = account.remoteConfig, config.hasNotice, config.version > dismissedConfigVersion {
            RemoteConfigNoticeView(config: config, dismiss: { dismissedConfigVersion = config.version })
        }
    }

    private var accountContent: some View {
        Group {
            if account.pendingDeletionID != nil, account.phase != .signedOut { AccountDeletionStatusView() }
            else { switch account.phase {
            case .checking:
                ZStack {
                    BojiColor.pageBackground.ignoresSafeArea()
                    if let notice = account.notice {
                        VStack(spacing: 14) {
                            BojiBrandMark(size: 56)
                            Text(notice)
                                .font(.subheadline)
                                .foregroundStyle(BojiColor.textSecondary)
                                .multilineTextAlignment(.center)
                            Button("重新连接") { Task { await account.restore() } }
                                .buttonStyle(SecondaryButton())
                        }
                        .padding(28)
                        .frame(maxWidth: 360)
                    }
                }
            case .signedOut:
                NavigationStack { AccountEntryView().toolbar(.hidden, for: .navigationBar) }
                    .transition(.opacity)
            case .onboarding:
                BojiOnboardingFlow().id(account.user?.id)
                    .transition(.opacity)
            case .ready:
                mainOrAuditContent
                    .transition(.opacity)
            } }
        }
        .animation(.easeInOut(duration: 0.25), value: account.phase)
    }

    @ViewBuilder private var mainOrAuditContent: some View {
        #if DEBUG
        if let screen = ProcessInfo.processInfo.environment["BOJI_AUDIT_SCREEN"] {
            BojiAuditHost(initialScreen: screen)
        } else { ClubAIShellView().id(account.user?.id) }
        #else
        ClubAIShellView().id(account.user?.id)
        #endif
    }

    private var recoveryContent: some View {
        accountContent
        .safeAreaInset(edge: .top) {
            if account.user != nil, store.localRecovery != nil || !store.photoSyncIssues.isEmpty || store.mediaCleanupNotice != nil {
                BojiStatusBanner(
                    icon: "exclamationmark.triangle.fill",
                    title: store.localRecovery != nil ? "本机记录需要恢复" : store.photoSyncIssues.isEmpty ? "有照片附件待清理" : "记录已保留，\(store.photoSyncIssues.count) 张照片待处理",
                    detail: "点击查看安全的处理与恢复方式",
                    tint: BojiColor.warningAmber,
                    actionTitle: "处理",
                    action: { showRecordRepair = true }
                )
            }
        }
        .sheet(isPresented: $showRecordRepair) { RecordRepairView() }
        .bojiOnChange(of: account.user?.id) { _, _ in showRecordRepair = false }
        .bojiOnChange(of: store.localRecovery == nil && store.photoSyncIssues.isEmpty && store.mediaCleanupNotice == nil) { _, clean in
            if clean { showRecordRepair = false }
        }
    }

    private var accountLifecycleContent: some View {
        recoveryContent
        .task { if case .checking = account.phase { await account.restore() } }
        .onReceive(NotificationCenter.default.publisher(for: ASAuthorizationAppleIDProvider.credentialRevokedNotification)) { _ in Task { await account.checkAppleCredential(force: true) } }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in
            // BUILD216：设备解锁后若本机记录此前处于锁屏静默等待态，立刻无感恢复。
            _ = store.retryLocalRecordsIfNeeded()
        }
        .bojiOnChange(of: store.protectedDataRecoveryRevision) { _, _ in
            // BUILD216：无论是通知自动自愈还是用户点击重新读取恢复，统一在此补同步手表与云端，杜绝通知顺序竞态。
            guard !store.awaitingProtectedDataUnlock, store.canSave, account.user != nil else { return }
            services.watchSync?.flushUnresolvedEvents()
            services.watchSync?.syncPlan(from: store, on: Date())
            WatchLiveWorkoutCoordinator.shared.accountDidActivate()
            if !account.isPreviewAccount {
                store.beginCloudSync(account: account, ai: ai)
            }
        }
        .bojiOnChange(of: scenePhase, initial: true) { _, phase in
            services.weekly?.setForeground(phase == .active)
            if phase == .active {
                _ = store.retryLocalRecordsIfNeeded()
                BojiCardioEngine.shared.handleForegroundResume()
                services.watchSync?.flushUnresolvedEvents()
                Task {
                    await account.checkAppleCredential()
                    await notifications.refreshAuthorizationStatus()
                    membership.refresh(force: false)
                }
            } else {
                BojiCardioEngine.shared.handleBackgroundSuspend()
            }
        }
        .bojiOnChange(of: account.user?.id, initial: true) { _, id in
            if id == nil, case .checking = account.phase { return }
            BojiRestAlertEngine.shared.stop()
            BojiVoiceCoach221.shared.stopAll()
            airpods?.setWorkoutStandby(false)
            airpods?.clearPendingConfirmations()
            ClubReportScheduler.cancelAllScheduled(exceptOwner: id)
            notifications.activate(id)
            automation.activate(id)
            ClubPushService.shared.activate(id)
            Task { await FoodCutout.clearCache() }
            TrainingActivityService.shared.activate(id)
            services.health?.activate(id)
            services.weekly?.activate(id)
            runTrackStore.activate(accountID: id)
            BojiCardioEngine.shared.activate(accountID: id)
            if let id {
                store.activateAccount(id, profile: account.user?.profile)
                ai.activateAccount(id, account: account)
                if let profile = account.user?.profile { store.seedProfile(profile) }
                let allowed = account.user?.membership?.active == true || account.isPreviewAccount || account.user == nil
                store.memberWritesAllowed = allowed
                store.memberCloudSyncAllowed = allowed
                ai.memberAIAllowed = allowed
                runTrackStore.memberWritesAllowed = allowed
                notifications.habitRemindersAllowed = account.user?.membership?.active == true || account.isPreviewAccount
                // 闸门先设好，再处理手表事件、下发计划。若此时处于锁屏静默等待态，等解锁自愈后再补发，不向手表刷空计划。
                if !store.awaitingProtectedDataUnlock {
                    services.watchSync?.flushUnresolvedEvents()
                    services.watchSync?.syncPlan(from: store, on: Date())
                    WatchLiveWorkoutCoordinator.shared.accountDidActivate()
                    if !account.isPreviewAccount {
                        store.beginCloudSync(account: account, ai: ai)
                    }
                }
            }
            else { store.deactivateAccount(); ai.deactivateAccount() }
            membership.activate(account: account.user, accountService: account)
        }
        .task(id: "\(account.user?.id ?? 0)-\(scenePhase == .active)") {
            guard let owner = account.user?.id, scenePhase == .active, !account.isPreviewAccount else { return }
            services.health?.activate(owner)
            try? await account.syncAIConsentDecision(owner: owner, refresh: true)
        }
        .onReceive(store.syncStatusMonitor.$status.removeDuplicates().dropFirst()) { value in
            if case .synced = value {
                Task { @MainActor in
                    services.watchSync?.flushUnresolvedEvents()
                    services.watchSync?.syncPlan(from: store, on: Date())
                }
            }
        }
        .task(id: "\(account.pendingLocalErasureIDs)-\(account.localErasureRetry)") {
            for id in account.pendingLocalErasureIDs {
                let saved = store.eraseAccountData(id)
                let jobs = ai.eraseAccountData(id)
                let reviews = services.weekly?.eraseAccountData(id) ?? false
                let devices = services.health?.eraseAccountData(id) ?? false
                let runs = runTrackStore.eraseAccountData(id)
                let keepsakes = await ClubDiskCache.shared.erase(id)
                BodyWeightResolver.erase(accountID: id)
                BojiJournalDayLineOwner189.erase(accountID: id)
                BojiPlanPackVault197.shared.erase(accountID: id)
                services.imuFlywheel?.clearAll()
                account.completeLocalErasure(id, success: saved && jobs && reviews && devices && runs && keepsakes)
            }
        }
        .bojiOnChange(of: account.phase) { _, phase in
            if case .signedOut = phase {
                BojiRestAlertEngine.shared.stop()
                airpods?.setWorkoutStandby(false)
                airpods?.clearPendingConfirmations()
                ClubReportScheduler.cancelAllScheduled(exceptOwner: nil)
                TrainingActivityService.shared.activate(nil)
                runTrackStore.activate(accountID: nil)
                BojiCardioEngine.shared.activate(accountID: nil)
                store.deactivateAccount()
                notifications.syncTrainingReminders(profile: nil)
                notifications.syncMealReminders(days: [:])
            }
        }
    }

    private var notificationRoutingContent: some View {
        let shellHandlesRoute: (ClubNotificationRoute?) -> Bool = { route in
            guard let kind = route?.kind else { return false }
            return ["training", "report", "weekly_center", "weekly_review", "club_weekly"].contains(kind)
        }
        return accountLifecycleContent
        .bojiOnChange(of: notifications.route) { _, route in
            guard let route else { return }
            let reportKinds: Set<String> = ["report", "weekly_center", "weekly_review", "club_weekly", "club_workout"]
            if reportKinds.contains(route.kind), let weekly = services.weekly {
                Task {
                    await store.syncNow()
                    await ai.recoverTasks(account: account, weekly: weekly, store: store)
                }
            }
        }
        .sheet(item: Binding(get: {
            guard let route = notifications.route else { return nil }
            if shellHandlesRoute(route) || store.trainingInterfacePresented || store.clubAIInterfacePresented { return nil }
            return route
        }, set: { notifications.route = $0 }), onDismiss: { pushedReportPage = nil }) { route in
            NavigationStack {
                Group {
                    if ["club_weekly","club_workout"].contains(route.kind) {
                        if let id = route.jobID { ClubAutomaticReportReader(jobID: id) }
                        else { ReportLibraryView(initialKind: route.kind == "club_weekly" ? .weekly : .workout) }
                    }
                    else if route.kind == "weekly_center" || route.kind == "weekly_review" {
                        WeeklyReportPage(weekEndingKey: route.date.isEmpty ? ClubDates.key(WeeklyReportWindow.previous().end) : route.date, jobID: route.jobID)
                    }
                    else if route.kind == "report" {
                        DailyReportPage(dateKey: route.date.isEmpty ? ClubDates.key(Date()) : route.date)
                    }
                    else if route.kind == "task" || route.kind == "task_center" { TaskCenterView() }
                    else if route.kind == "body" { BodyWeightEntrySheet(date: ClubDates.date(fromKey: route.date) ?? Date()) }
                    else if route.kind == "diet218" {
                        ScrollView {
                            DietPanel218(date: Date(), owner: route.accountID, range: nil).padding()
                        }.navigationTitle("饮食计划与饮水")
                    }
                    else if route.kind == "meal" {
                        if let date = ClubDates.date(fromKey: route.date) { MealEditorView(date: date) }
                        else { EmptyNote(title: "日期不可用", detail: "请从输入框左侧“＋”或侧栏“我的记录 → 饮食”重新打开登记。") }
                    }
                    else { TaskCenterView() }
                }
                .bojiDestination(item: $pushedReportPage) { page in
                    switch page {
                    case .daily(let key): DailyReportPage(dateKey: key)
                    case .weekly(let key): WeeklyReportPage(weekEndingKey: key)
                    }
                }
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { notifications.route = nil } } }
            }
        }
    }

    private var reminderContent: some View {
        notificationRoutingContent
        .bojiOnChange(of: store.trainingScheduleSignature, initial: true) { _, _ in
            notifications.syncTrainingReminders(profile: account.user == nil ? nil : store.state.profile, plannedDays: store.state.days)
            notifications.syncMealReminders(days: store.state.days)
            syncOccasionNotes()
        }
        .bojiOnChange(of: notifications.trainingRemindersEnabled) { _, _ in
            notifications.syncTrainingReminders(profile: account.user == nil ? nil : store.state.profile, plannedDays: store.state.days)
        }
        .bojiOnChange(of: notifications.timeRevision) { _, _ in
            // A4/A5：提醒时间或餐次设置变化后重排；签名幂等，不会重复添加。
            notifications.syncTrainingReminders(profile: account.user == nil ? nil : store.state.profile, plannedDays: store.state.days)
            notifications.syncMealReminders(days: store.state.days)
        }
        .bojiOnChange(of: notifications.mealReminders) { _, _ in
            notifications.syncMealReminders(days: store.state.days)
            syncDinnerNudge()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            notifications.syncMealReminders(days: store.state.days)
            if store.editingAccountID != nil { WaterHealth218.shared.refresh(store) }
        }
        .bojiOnChange(of: store.mealReminderSignature) { _, _ in
            // 记录/删除餐食后重排：已有记录的餐次不再提醒；补记晚餐后也立刻撤掉日报前晚餐提醒。
            notifications.syncMealReminders(days: store.state.days)
            syncDinnerNudge()
        }
        .bojiOnChange(of: notifications.authorizationStatus) { _, _ in
            notifications.syncTrainingReminders(profile: account.user == nil ? nil : store.state.profile, plannedDays: store.state.days)
            // F11：首次授权后餐次提醒立即生效，不等其他事件触发。
            notifications.syncMealReminders(days: store.state.days)
            Task { await ClubPushService.shared.sync(account: account, ai: ai, notifications: notifications, settings: automation.settings) }
        }
        .bojiOnChange(of: account.user?.membership?.active) { _, _ in
            membership.activate(account: account.user, accountService: account)
        }
        .bojiOnChange(of: ai.cloudChangeID) { _, _ in store.scheduleCloudSync() }
    }

    /// BUILD213 #4：手表开始室内有氧 → 手机打开同一个有氧页面，时间 / 心率 / 消耗跟手表走，坡度 / 速度在手机上调。
    /// 已经接上的不再重复打开；跑步页正开着时只在后台接上，不抢屏。
    private func attachWatchCardio(_ live: WatchLiveWorkoutCoordinator.LiveSession?) {
        guard account.phase == .ready, let live, !live.provisional, let machine = live.machine,
              let date = ClubDates.date(fromKey: live.dateKey) else { return }
        BojiCardioEngine.shared.attachWatchLed(
            sessionID: live.sessionID, draftID: live.draftID, machine: machine, startedAt: live.startedAt,
            date: date, store: store, watchSync: services.watchSync, health: services.health,
            present: !BojiRunEngine.shared.isPresentingCockpit
        )
    }

    private func applyMemberAccess() {
        let allowed = membership.hasMemberAccess || account.user == nil
        let accessChanged = store.memberWritesAllowed != allowed
        store.memberWritesAllowed = allowed
        store.memberCloudSyncAllowed = allowed
        ai.memberAIAllowed = allowed
        runTrackStore.memberWritesAllowed = allowed
        notifications.habitRemindersAllowed = membership.hasMemberAccess
        notifications.syncTrainingReminders(profile: account.user == nil ? nil : store.state.profile, plannedDays: store.state.days)
        notifications.syncMealReminders(days: store.state.days)
        if allowed, account.phase == .ready, !account.isPreviewAccount, account.user != nil {
            store.beginCloudSync(account: account, ai: ai)
        }
        syncOccasionNotes()
        if membership.hasMemberAccess { envelope.resume() }
        // 会员状态变了：马上把新的「能不能记录」下发给手表。手表据此拦住开练和记组并说明原因，
        // 而不是让用户在手表上记了半天、手机一条都没收。
        if accessChanged { services.watchSync?.syncPlan(from: store, on: Date()) }
    }

    private func syncOccasionNotes() {
        let created = account.user?.createdAt.flatMap { ClubOccasionDates.parse($0) }
        notifications.syncOccasionNotes(owner: account.user?.id, member: membership.hasMemberAccess, createdAt: created, trialEnds: membership.trialEndsAt, days: store.state.days)
    }

    private func syncDinnerNudge() {
        let todayKey = ClubDates.key(Date())
        ClubReportScheduler.scheduleDinnerNudge(
            settings: automation.settings,
            owner: account.user?.id,
            allowsAI: ai.routingConsentGranted,
            dinnerLogged: store.log(for: Date()).meals.contains { $0.category == "晚餐" },
            reportExists: ai.jobs.contains { $0.request.kind == "report" && $0.request.date == todayKey && $0.status == "succeeded" }
        )
    }

    private var automationContent: some View {
        reminderContent
        .onReceive(ClubPushService.shared.$token) { _ in
            Task { await ClubPushService.shared.sync(account: account, ai: ai, notifications: notifications, settings: automation.settings) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
            defaultsSyncTask?.cancel()
            defaultsSyncTask = Task {
                do { try await Task.sleep(for: .milliseconds(800)) } catch { return }
                guard !Task.isCancelled else { return }
                await automation.syncServer(account: account, ai: ai, store: store)
                await ClubPushService.shared.sync(account: account, ai: ai, notifications: notifications, settings: automation.settings)
            }
        }
        .bojiOnChange(of: ai.routingConsentGranted) { _, allowed in Task {
            if !allowed {
                ClubReportScheduler.scheduleReminder(settings: automation.settings, owner: account.user?.id, allowsAI: false, reportExists: { _ in false })
                ClubReportScheduler.scheduleDinnerNudge(settings: automation.settings, owner: account.user?.id, allowsAI: false, dinnerLogged: false, reportExists: false)
            }
            automation.evaluate(store: store, ai: ai, account: account, membership: membership)
            // 云端 AI 开关变化后立刻对账一次：开启时带上健康汇总，关闭时不再带。
            await store.syncNow()
            await automation.syncServer(account: account, ai: ai, store: store)
            await ClubPushService.shared.sync(account: account, ai: ai, notifications: notifications, settings: automation.settings)
        } }
        .bojiOnChange(of: notifications.dailyReportEnabled) { _, _ in Task { await ClubPushService.shared.sync(account: account, ai: ai, notifications: notifications, settings: automation.settings) } }
        .bojiOnChange(of: notifications.weeklyReviewEnabled) { _, _ in Task { await ClubPushService.shared.sync(account: account, ai: ai, notifications: notifications, settings: automation.settings) } }
        // 「健康与手表」或自动报告设置变了：定点响应 settings 变更，不再因 status/probe 轮询触发整棵 RootView 重绘。
        .onReceive(BojiAppModel.shared.automation.$settings.removeDuplicates()) { newSettings in
            guard let previousHealth = lastIncludeHealthRecovery else {
                lastIncludeHealthRecovery = newSettings.includeHealthRecovery
                return
            }
            let healthChanged = newSettings.includeHealthRecovery != previousHealth
            lastIncludeHealthRecovery = newSettings.includeHealthRecovery
            syncDinnerNudge()
            Task {
                if healthChanged { await store.syncNow() }
                await automation.syncServer(account: account, ai: ai, store: store)
                await ClubPushService.shared.sync(account: account, ai: ai, notifications: notifications, settings: newSettings)
            }
            if scenePhase == .active { automation.evaluate(store: store, ai: ai, account: account, membership: membership) }
        }
        .onReceive(store.syncStatusMonitor.$status.removeDuplicates().dropFirst()) { status in
            guard case .synced = status else { return }
            Task {
                await automation.syncServer(account: account, ai: ai, store: store)
            }
        }
    }

    private var foregroundContent: some View {
        automationContent
        .safeAreaInset(edge: .top, spacing: 0) { remoteConfigNotice }
        .task(id: "\(account.user?.id ?? 0)-\(scenePhase == .active)") {
            guard let userID = account.user?.id, scenePhase == .active else { return }
            // 让回前台首帧与切页手势先流畅落地，再启动例行后台对账。
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled, account.user?.id == userID, scenePhase == .active else { return }
            if store.editingAccountID == userID {
                notifications.syncMealReminders(days: store.state.days)
                WaterHealth218.shared.refresh(store)
            }
            if lastForegroundSyncUserID == userID,
               let last = lastForegroundSyncAt,
               Date().timeIntervalSince(last) < 180 {
                let remaining = max(10, 180 - Date().timeIntervalSince(last))
                do { try await Task.sleep(for: .seconds(remaining)) } catch { return }
            }
            await account.loadRemoteConfig()
            // BUILD188 #10：手表识别档位规则（有缓存，6 小时一次；远程配置里的版本号变了立刻拉）。
            BojiSenseQualityCenter.shared.bind(owner: store.editingAccountID)
            await BojiSenseQualityCenter.shared.refreshRulesIfNeeded(account: account)
            await BojiSenseQualityCenter.shared.uploadIfNeeded(account: account)
            await BojiQ2ModelManager.shared.refreshManifestAndSyncModel(account: account)
            _ = await BojiQ2ModelManager.shared.uploadPendingCaptures(account: account)
            while !Task.isCancelled {
                lastForegroundSyncUserID = userID
                lastForegroundSyncAt = Date()
                await account.refreshAccount()
                guard !Task.isCancelled, account.user?.id == userID else { return }
                store.extendWeeklyPlans130()
                notifications.syncTrainingReminders(profile: store.state.profile, plannedDays: store.state.days)
                store.publishWidgetSnapshot()
                await store.syncNow()
                if store.editingAccountID == userID { WaterHealth218.shared.refresh(store) }
                try? await account.syncAIConsentDecision(owner: userID)
                guard !Task.isCancelled, account.user?.id == userID else { return }
                services.weekly?.reconcileCloudReviews(store: store)
                await ClubPushService.shared.sync(account: account, ai: ai, notifications: notifications, settings: automation.settings)
                if let weekly = services.weekly { await ai.recoverTasks(account: account, weekly: weekly, store: store) }
                guard !Task.isCancelled, account.user?.id == userID, scenePhase == .active else { return }
                await automation.syncServer(account: account, ai: ai, store: store)
                automation.evaluate(store: store, ai: ai, account: account, membership: membership)
                do { try await Task.sleep(for: .seconds(180)) } catch { return }
            }
        }
    }
}

private struct RemoteConfigNoticeView: View {
    let config: ClubRemoteConfig
    let dismiss: () -> Void
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: config.requiresUpdateNotice ? "arrow.down.circle.fill" : "megaphone.fill")
                .foregroundStyle(ClubBrand.accent)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                Text(config.config.announcement.enabled ? config.config.announcement.title : "版本更新提示")
                    .font(.system(size: 13, weight: .semibold))
                if config.config.announcement.enabled {
                    Text(config.config.announcement.body)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if config.requiresUpdateNotice {
                    Text("当前构建号 \(ClubRemoteConfig.currentBuild())，请更新至 \(config.config.minimumBuild) 或以上以获得完整修复。")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 6)
            Button("收起提示", action: dismiss)
                .font(.system(size: 13, weight: .semibold))
                .buttonStyle(.borderless)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial)
        .overlay(alignment: .bottom) { Divider() }
    }
}

private struct AccountDeletionStatusView: View {
    @EnvironmentObject private var account: AccountService
    @State private var checking = false
    @State private var nonce = ""
    var body: some View {
        VStack(spacing: 22) {
            Image(systemName: "person.crop.circle.badge.clock").font(.largeTitle)
            Text("正在确认注销申请").bojiFont(.pageTitle).foregroundStyle(BojiColor.textPrimary)
            Text(account.notice ?? "请保持网络连接。确认申请已受理后，会清除本机记录并退出账号。").foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button(checking ? "检查中…" : "检查注销状态") {
                checking = true
                Task { await account.restore(); checking = false }
            }.buttonStyle(PrimaryButton()).disabled(checking)
            Button("稍后检查，返回登录") { account.returnToSignInForUnconfirmedDeletion() }
                .buttonStyle(SecondaryButton()).disabled(checking)
            Text("注销申请状态会保留；重新使用申请时的 Apple 账号登录，可继续核对，不会重复提交。").font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            SignInWithAppleButton(.continue) { request in
                nonce = UUID().uuidString.lowercased(); request.nonce = nonce
            } onCompletion: { result in
                guard case .success(let authorization) = result,
                      let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                      let data = credential.identityToken, let token = String(data: data, encoding: .utf8) else { return }
                checking = true
                Task {
                    defer { checking = false }
                    do { try await account.signInWithApple(identityToken: token, nonce: nonce, authorizationCode: credential.authorizationCode.flatMap { String(data: $0, encoding: .utf8) }, appleUserID: credential.user) }
                    catch { account.notice = AppErrorText.message(error) }
                }
            }.signInWithAppleButtonStyle(.black).frame(height: 48).disabled(checking)
        }.padding(28)
    }
}

struct FirstLaunchPermissionsView: View {
    let ownerID: Int
    @EnvironmentObject private var account: AccountService
    @EnvironmentObject private var notifications: AppNotificationService
    @EnvironmentObject private var health: HealthDataService
    @Environment(\.dismiss) private var dismiss

    private var notificationsAuthorized: Bool {
        [.authorized, .provisional, .ephemeral].contains(notifications.authorizationStatus)
    }

    var body: some View {
        ZStack {
            FlowBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    FlowHeading(eyebrow: "首次设置", title: "开启提醒与健康同步", subtitle: "随时可以在「设置」里更改；也可以先跳过，不影响记录。")
                    ClubCard {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: "bell.badge").font(.title2).foregroundStyle(ClubBrand.accent)
                            VStack(alignment: .leading, spacing: 6) {
                                Text("训练与餐次提醒").font(.headline)
                                Text("完成后提醒你训练、同步周报。").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Button(notificationsAuthorized ? "已开启" : "打开通知") {
                            Task { await notifications.requestAuthorization() }
                        }
                        .buttonStyle(SecondaryButton())
                        .disabled(notificationsAuthorized)
                    }
                    ClubCard {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: "heart.text.square").font(.title2).foregroundStyle(ClubBrand.accent)
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Apple 健康").font(.headline)
                                Text(health.enabled ? "已完成连接设置；只显示系统实际可读取的数据。" : "按你的选择读取步数和设备训练；训练写入需另行开启。").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Button("连接 Apple 健康") {
                            Task { await health.connect() }
                        }
                        .buttonStyle(SecondaryButton()).disabled(health.busy)
                        Button(health.writeWorkoutsEnabled ? "已开启训练写入" : "允许同步已确认训练") {
                            Task { await health.setWorkoutWritingEnabled(true) }
                        }.buttonStyle(SecondaryButton()).disabled(health.busy || health.writeWorkoutsEnabled)
                        if let message = health.message { Text(message).font(.footnote).foregroundStyle(.secondary) }
                    }
                    Button("暂不开启") { finish() }
                        .buttonStyle(SecondaryButton())
                    Button("完成") { finish() }
                        .buttonStyle(PrimaryButton())
                }
                .padding(ClubUI.pageInset).frame(maxWidth: ClubUI.contentWidth).frame(maxWidth: .infinity)
            }
        }
        .bojiOnChange(of: account.user?.id) { _, id in if id != ownerID { dismiss() } }
    }
    private func finish() {
        guard account.user?.id == ownerID else { dismiss(); return }
        UserDefaults.standard.set(true, forKey: "firstLaunchPermissions.\(ownerID)")
        dismiss()
    }
}

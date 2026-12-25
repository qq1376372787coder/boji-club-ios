import SwiftUI

struct ClubTrainingRoute: Identifiable {
    let id = UUID()
    let date: Date
    /// BUILD181 #3：沿用已在屏幕上的全屏页身份（完成页 → 「继续本场训练」时用），
    /// 这样只换页内内容，不会整页收起再弹出。nil = 新开一次。
    var presentationKey: String? = nil
    /// BUILD196 #3：从 3-2-1 倒计时直接进来：训练页先盖一层倒计时的底色，再淡出露出记录页（中间不经过任何退场动画）。
    var revealFromCountdown = false
    /// v13 #11：从灵动岛/深链直达训练页时跳过跨 Tab 的 zoom 源位转场，避免先闪到训练页再跳进记录组数页。
    var skipZoomTransition = false
}

/// 计划卡路由：携带被点选的周期 ID；「查看我的计划」才使用默认焦点。
struct PlanListRoute: Identifiable {
    let id = UUID()
    let cycleStart: String?
}

struct PlanMoveRoute: Identifiable {
    let id = UUID()
    let date: Date
}

struct PlanAdvanceRoute: Identifiable {
    let id = UUID()
    let date: Date
    var source: Date? = nil
}

struct PlanListSummaryRoute: Identifiable {
    let id = UUID()
    let date: Date
    let sessionID: UUID
}

struct ClubPlanHub: View {
    @Binding var selectedDate: Date
    let openWorkout: () -> Void
    var overnightResume: (() -> Void)? = nil
    var embeddedInShell = false
    var scrollAnchor: Binding<String?> = .constant(nil)
    var calendarExpanded: Binding<Bool>? = nil
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var membership: MembershipService
    @EnvironmentObject private var ai: AIService
    @State private var showGenerator = false
    @State private var resumePlanJob: AILocalJob? = nil
    /// BUILD168 P0-3：横幅「放弃这份计划」的确认对象。
    @State private var discardingPlanJob: AILocalJob? = nil
    @State private var showCreationSheet = false
    @State private var pendingExtraSessionID: UUID? = nil
    var createOnOpen = false
    @State private var showCreation = false
    @State private var planRoute: PlanListRoute?
    @State private var showLibrary = false
    @State private var packViewport: CGFloat = 0
    @State private var searchDate = Date()
    @State private var searchSeed: [Exercise] = []
    @Environment(\.dynamicTypeSize) private var trainingSize
    @State private var showManualPlan = false
    @State private var showVersions = false
    @State private var moveRoute: PlanMoveRoute?
    @State private var advanceRoute: PlanAdvanceRoute?
    @State private var restDate: Date?
    @State private var showRestConfirm = false
    @State private var summarySessionRoute: PlanListSummaryRoute?
    /// 一天多练时的场次列表入口；只有一场仍走 summarySessionRoute，体验不变。
    @State private var daySessionsRoute: ClubDaySessionRoute?
    /// 建训 sheet 里点了「开始训练」但还没收完页时，先把意图记在这里，由 onDismiss 兑现。
    @State private var startTrainingAfterCreation = false
    @State private var showPlanPacks = false
    @State private var showTextImport = false
    /// BUILD187 #2：点训练包 → 训前准备「预览」这个包（开练时才写进当天）。
    @State private var prepPack: ManualPlanTemplate?
    /// 训练包列表里选中的包：等列表收完再打开预览（同一帧连开两张 sheet 会被吞掉）。
    @State private var queuedPrepPack: ManualPlanTemplate?
    /// BUILD195 #4：从训练包列表点开的预览（叠在列表上面）和收完预览后要不要顺手收列表。
    @State private var listPrepPack195: ManualPlanTemplate?
    @State private var closePacksAfterPrep195 = false
    /// 预览的是别的日期并点了「加到某天」：预览收完后打开训练页。
    @State private var openWorkoutAfterPrep = false
    @State private var editingPack: ManualPlanTemplate?
    @State private var showCreatePack = false
    /// 独立隔离的页头滚动状态：避免滑过 8pt 时触发整个 ClubPlanHub 重新求值掉帧。
    @State private var headerScrollBox = BojiHeaderScrollBox()
    /// BUILD214：往期补记页、调整动作和组数页、往后推页（都由本页托管，卡片在懒加载容器里挂不住 push）。
    @State private var backfillRoute: BojiBackfillRoute?
    @State private var adjustDayRoute: PlanMoveRoute?
    @State private var shiftFromRoute: PlanMoveRoute?

    private func openAfterPreview() {
        if ClubDates.calendar.isDateInToday(selectedDate), let overnightResume {
            overnightResume()
        } else if ClubDates.key(selectedDate) >= ClubDates.key(Date()) {
            openWorkout()
        }
    }

    private var hasActiveOrUnconfirmedWorkoutToday: Bool {
        if overnightResume != nil { return true }
        let todayLog = store.log(for: Date())
        if todayLog.hasUnconfirmedTraining { return true }
        let training = todayLog.trainingLog
        return training.workoutStartedAt != nil && training.workoutSavedAt == nil && !training.exercises.isEmpty
    }

    /// BUILD187 #2：点训练包只是打开预览，不写入当天。今天按住「开始训练」、其它日期点「加到某天」才写进去。
    /// v11 #19：今天已有进行中或待确认训练时，不允许叠开新训练包，直接引导继续当前训练。
    private func resumePastIfNeeded() -> Bool {
        guard ClubDates.key(selectedDate) < ClubDates.key(Date()) else { return false }
        let day = store.log(for: selectedDate)
        guard day.hasUnconfirmedTraining ||
                (day.workoutStartedAt != nil && day.workoutSavedAt == nil && !day.trainingLog.exercises.isEmpty) else { return false }
        store.message = "请先完成或确认这一天的训练。"
        openWorkout()
        return true
    }

    private func startPack(_ pack: ManualPlanTemplate) {
        if resumePastIfNeeded() { return }
        if ClubDates.calendar.isDateInToday(selectedDate) && hasActiveOrUnconfirmedWorkoutToday {
            store.message = "当前有一场训练正在进行中或待确认，请先继续完成或确认。"
            openAfterPreview()
            return
        }
        guard store.requireMemberWrite(.addToPlan, retry: {}) else { return }
        prepPack = pack
    }

    private var activeCycles: [TrainingCycle] {
        store.trainingCycles.filter { cycle in
            cycle.plannedDates.contains { key in
                guard let log = store.state.days[key] else { return false }
                return PlanCalendarDay.liveExercises(log).contains { PlanMembership.isPlanned($0, day: log, dateKey: key) }
            }
        }
    }
    private var currentCycle: TrainingCycle? {
        let today = ClubDates.key(Date())
        let cycles = activeCycles
        return cycles.first { $0.dates.contains(today) && $0.end >= today }
            ?? cycles.filter { $0.start > today }.min { $0.start < $1.start }
    }
    private var cycleTitle: String? {
        guard let currentCycle else { return nil }
        return currentCycle.dates.contains(ClubDates.key(Date())) ? "当前计划" : "即将开始"
    }
    private var cycleDetail: String? {
        guard let cycle = currentCycle else { return nil }
        return "\(compactCycleLabel(cycle))，\(cycle.plannedDates.count) 个训练日"
    }

    /// 右上角「+」菜单：AI 生成训练计划 / 自建周计划 / 训练包。嵌在外壳里用页头圆钮的样子，独立打开时用系统工具栏按钮。
    @ViewBuilder
    private func createMenu(iconStyle: Bool) -> some View {
        Menu {
            if ClubDates.calendar.isDateInToday(selectedDate) && hasActiveOrUnconfirmedWorkoutToday {
                Button {
                    BojiHaptics.selection()
                    openAfterPreview()
                } label: {
                    Label("继续当前训练", systemImage: "play.fill")
                }

                Divider()
            }

            Button {
                BojiHaptics.selection()
                EnvelopePresenter.shared.requireAccess(.generatePlan, hasAccess: membership.hasMemberAccess) {
                    showGenerator = true
                }
            } label: {
                Label("AI 生成训练计划", systemImage: "sparkles")
            }

            Button {
                BojiHaptics.selection()
                EnvelopePresenter.shared.requireAccess(.editPlan, hasAccess: membership.hasMemberAccess) {
                    showManualPlan = true
                }
            } label: {
                Label("编排计划", systemImage: "calendar.badge.plus")
            }
        } label: {
            if iconStyle {
                BojiTabHeaderIcon(symbol: "plus")
            } else {
                Label("创建或导入训练计划", systemImage: "plus")
                    .labelStyle(.iconOnly)
                    .font(.system(size: 17, weight: .semibold))
            }
        }
        .accessibilityLabel("创建或导入训练计划")
        .accessibilityIdentifier("training-create-menu")
    }

    var body: some View {
        // BUILD219：改为 ZStack 悬浮顶部渐隐毛玻璃，卡片上滑自然钻入毛玻璃下方，彻底消除实心顶栏硬切。
        ZStack(alignment: .top) {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                if embeddedInShell {
                    Color.clear.frame(height: BojiTabHeader<EmptyView>.contentTopInset - 22).accessibilityHidden(true)
                }
                if !embeddedInShell {
                    BojiPageHeader(
                        eyebrow: "",
                        title: cycleTitle ?? "训练计划",
                        subtitle: cycleDetail ?? "自定义每周训练安排"
                    )
                }
                if let pendingJob = latestPendingPlanJob {
                    pendingPlanJobBanner(pendingJob)
                }
                // #10 ③：周一到周三，上周复盘就绪 / 可生成时在训练页顶部提示一次。
                BojiWeeklyReadyCard()
                VStack(alignment: .leading, spacing: 16) {
                    PlanWeekCard(selectedDate: $selectedDate, monthExpanded: calendarExpanded,
                                 cycleTitle: nil,
                                 cycleDetail: nil,
                                 embedded: true,
                                 onQuickAdvanceToToday: { target in
                                     advanceRoute = PlanAdvanceRoute(date: Date(), source: target)
                                 },
                                 onQuickMoveDate: { target in
                                     moveRoute = PlanMoveRoute(date: target)
                                 },
                                 onQuickRestDate: { target in
                                     restDate = target
                                     showRestConfirm = true
                                 },
                                 onQuickAdjustDate: { target in
                                     if ClubDates.key(target) < ClubDates.key(Date()) {
                                         backfillRoute = BojiBackfillRoute(date: target)
                                     } else {
                                         adjustDayRoute = PlanMoveRoute(date: target)
                                     }
                                 })

                    Divider()
                        .overlay(BojiColor.divider)

                    PlanDaySummaryCard(date: selectedDate, openWorkout: openWorkout,
                                       onMove: { moveRoute = PlanMoveRoute(date: selectedDate) },
                                       onRest: { restDate = selectedDate; showRestConfirm = true },
                                       onAdvance: { advanceRoute = PlanAdvanceRoute(date: selectedDate) },
                                       onAdvanceToToday: {
                                           advanceRoute = PlanAdvanceRoute(date: Date(), source: selectedDate)
                                       },
                                       resumeOvernight: overnightResume,
                                       openPlan: {
                                           EnvelopePresenter.shared.requireAccess(.editPlan, hasAccess: membership.hasMemberAccess) {
                                               showCreationSheet = true
                                           }
                                       },
                                       selectDate: { selectedDate = $0 },
                                       onOpenSummary: {
                                           // 先按场次数量分流：原来取 `.last` 会把当天更早的训练藏起来。
                                           let dayLog = store.log(for: selectedDate)
                                           let sessions = ClubWorkoutSummaryRules.available(state: store.state, date: selectedDate)
                                           if sessions.count > 1 {
                                               daySessionsRoute = ClubDaySessionRoute(date: selectedDate)
                                           } else if let sessionID = sessions.last
                                                       ?? dayLog.activeWorkoutSessionID
                                                       ?? dayLog.workoutSessions?.last(where: { $0.cancelledAt == nil })?.id {
                                               summarySessionRoute = PlanListSummaryRoute(date: selectedDate, sessionID: sessionID)
                                           } else {
                                               openWorkout()
                                           }
                                       },
                                       onAddExtraWorkout: ClubDates.key(selectedDate) < ClubDates.key(Date()) ? nil : {
                                           EnvelopePresenter.shared.requireAccess(.addWorkout, hasAccess: membership.hasMemberAccess) {
                                               if store.addWorkoutSession(on: selectedDate, copyPlan: false) {
                                                   pendingExtraSessionID = store.log(for: selectedDate).activeWorkoutSessionID
                                                   showCreationSheet = true
                                               }
                                           }
                                       },
                                       onOpenPacks: { showPlanPacks = true },
                                       onBackfill: { newSession in backfillRoute = BojiBackfillRoute(date: selectedDate, startsNewSession: newSession) },
                                       onAdjustDay: {
                                           if ClubDates.key(selectedDate) < ClubDates.key(Date()) {
                                               backfillRoute = BojiBackfillRoute(date: selectedDate)
                                           } else {
                                               adjustDayRoute = PlanMoveRoute(date: selectedDate)
                                           }
                                       },
                                       onShiftFromDay: { shiftFromRoute = PlanMoveRoute(date: $0) },
                                       embedded: true)
                }
                .padding(BojiSpace.cardInset)
                .clubGlassEffect(in: RoundedRectangle(cornerRadius: ListMetrics.cardCornerRadius, style: .continuous))
                .id("training-calendar")
                compactWorkbenchGrid.id("training-workbench")
                trainingPacksCarousel.id("training-packs-carousel")
            }
            // BUILD188 #8：iOS 17 量滚动位置用的探针（iOS 18 直接读滚动偏移），不占高度。
            .overlay(alignment: .top) { BojiScrollProbe() }
            // BUILD178g：原来这里有 .scrollTargetLayout() + .scrollPosition(id: scrollAnchor)，
            // scrollAnchor 绑定的是外壳 ClubAIShellView 的 @State。滚动时系统每经过一个分区就会把「当前顶部是哪一块」
            // 写进这个状态，外壳（4 个标签页、所有 sheet / cover）随之整体重新求值——训练页每滑过一块就卡一下。
            // 这个值全 App 只被置为 nil、从未被读取用来定位，所以直接去掉（保留参数，调用处不用改）。
            .padding(.horizontal, ClubUI.pageInset).padding(.bottom, 96)
            .frame(maxWidth: ClubUI.contentWidth)
            .frame(maxWidth: .infinity)
        }
        .modifier(BojiScrolledPastHeaderState(threshold: 8, state: headerScrollBox.state))
        if embeddedInShell {
            BojiObservedTabHeader(title: "训练", scrollState: headerScrollBox.state) {
                createMenu(iconStyle: true)
            }
            .zIndex(2)
        }
        }
        .background { ClubBackground() }
        .navigationTitle(embeddedInShell ? "" : "训练")
        .navigationBarTitleDisplayMode(embeddedInShell ? .inline : .large)
        .toolbar(embeddedInShell ? .hidden : .automatic, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if !embeddedInShell { createMenu(iconStyle: false) }
            }
        }
        .onAppear {
            store.ensurePresetPlanPacks()
            if !hasCurrentPlan { showCreation = true }
            if createOnOpen { showCreationSheet = true }
        }
        .sheet(isPresented: $showCreationSheet, onDismiss: {
            if let sid = pendingExtraSessionID {
                pendingExtraSessionID = nil
                let day = store.log(for: selectedDate)
                // #18：只清理「真的什么都没加」的空白场次；已经开过倒计时 / 加过动作的场次一律保留。
                if EmptyWorkoutSessionRules.canRemove(sid, from: day),
                   day.activeWorkoutSessionID != sid || day.exercises.allSatisfy({ $0.workoutSessionID != sid }) {
                    _ = store.removeEmptyWorkoutSession(sid, on: selectedDate)
                }
            }
            // 建训流程点「开始」只登记意图；等这张 sheet 真的收完再 present 训练页。
            // 同一轮里 present 会被 sheet 退场动画吃掉，人停在训练 tab 上。
            if startTrainingAfterCreation {
                startTrainingAfterCreation = false
                openWorkout()
            }
        }) {
            PlanCreationSheet(date: selectedDate, onOpenWorkout: {
                pendingExtraSessionID = nil
                startTrainingAfterCreation = true
            })
        }
        // BUILD195 #4：训前准备叠在训练包列表上面弹出（不再先关列表、在回调里再开，那样偶尔拿到空动作）。
        // 预览收完再收训练包列表；列表收完再按需打开训练页。
        // BUILD196 #11：训练包列表改为 push；训前准备仍从列表上弹出（半屏 → 倒计时 → 训练页一条线，见 #3）。
        .bojiPush(isPresented: $showPlanPacks) {
            BojiPlanPackSheet(date: selectedDate, dismissesItself: false, onChoosePack: { pack in
                if ClubDates.key(selectedDate) < ClubDates.key(Date()) {
                    let log = store.log(for: selectedDate)
                    if log.hasUnconfirmedTraining || (log.workoutStartedAt != nil && log.workoutSavedAt == nil && !log.trainingLog.exercises.isEmpty) {
                        store.message = "请先完成或确认这一天的训练。"
                        showPlanPacks = false
                        return
                    }
                }
                if ClubDates.calendar.isDateInToday(selectedDate) && hasActiveOrUnconfirmedWorkoutToday {
                    store.message = "当前有一场训练正在进行中或待确认，请先继续完成或确认。"
                    openWorkoutAfterPrep = true
                    showPlanPacks = false
                    return
                }
                listPrepPack195 = pack
            })
        }
        // v13 #12：训练包预览 sheet 挂在宿主层级并重置嵌入导航环境，避免挂在 push 目标内部时发生导航上下文错乱或空白页。
        .sheet(item: $listPrepPack195, onDismiss: {
            if closePacksAfterPrep195 { closePacksAfterPrep195 = false; showPlanPacks = false }
        }) { pack in
            BojiWorkoutPreviewSheet(date: selectedDate, pendingPack: pack, onAddedForAnotherDay: {
                openWorkoutAfterPrep = true
                closePacksAfterPrep195 = true
            }) {
                // 训练页由 ClubAIShell 收到开练通知、等 sheet 全部收完再打开；这里只收页。
                closePacksAfterPrep195 = true
                listPrepPack195 = nil
            }
            .id(pack.id)
            .environment(\.clubEmbeddedNavigation132, false)
            .environment(\.clubPushed132, false)
        }
        .bojiOnChange(of: showPlanPacks) { _, shown in
            guard !shown, openWorkoutAfterPrep else { return }
            openWorkoutAfterPrep = false
            openAfterPreview()
        }
        // BUILD196 #3：训练页无动画盖上来以后，本页持有的列表 / 预览状态跟着清掉，回来时停在训练页本身。
        .bojiResetOnTrainingCover {
            listPrepPack195 = nil
            prepPack = nil
            showPlanPacks = false
            planRoute = nil
            openWorkoutAfterPrep = false
            closePacksAfterPrep195 = false
        }
        // 横滑训练包卡片直接点开的预览（不经过训练包列表）。
        .sheet(item: $prepPack, onDismiss: {
            if openWorkoutAfterPrep {
                openWorkoutAfterPrep = false
                openAfterPreview()
            }
        }) { pack in
            BojiWorkoutPreviewSheet(date: selectedDate, pendingPack: pack, onAddedForAnotherDay: { openWorkoutAfterPrep = true }) {
                prepPack = nil
            }
            .id(pack.id)
        }
        .bojiPush(item: $editingPack) { pack in
            BojiPlanPackEditor(template: pack)
        }
        .bojiPush(isPresented: $showCreatePack) {
            BojiPlanPackEditor(template: nil)
        }
        .bojiPush(isPresented: $showGenerator) {
            GeneratePlanView(date: max(Date(), selectedDate), onDeferred: { _ in })
        }
        .bojiPush(isPresented: $showTextImport) {
            ParsePlanView(date: max(Date(), selectedDate), onDeferred: { _ in })
        }
        .confirmationDialog(
            discardingPlanJob?.status == "succeeded" ? "放弃这份 AI 计划？" : "停止生成这份 AI 计划？",
            isPresented: Binding(get: { discardingPlanJob != nil }, set: { if !$0 { discardingPlanJob = nil } }),
            titleVisibility: .visible
        ) {
            Button(discardingPlanJob?.status == "succeeded" ? "放弃计划" : "停止生成", role: .destructive) {
                if let job = discardingPlanJob {
                    BojiHaptics.tick()
                    withAnimation(.snappy(duration: 0.28)) { ai.discardPlanJob(job.id) }
                }
                discardingPlanJob = nil
            }
            Button("保留", role: .cancel) { discardingPlanJob = nil }
        } message: {
            Text("不会改动你的日历和已采用的计划，之后可以重新生成。")
        }
        .bojiPush(item: $resumePlanJob) { job in
            PlanView(
                date: ClubDates.date(fromKey: job.request.date) ?? max(Date(), selectedDate),
                initialMode: job.request.kind,
                initialJobID: job.id,
                onDeferred: { _ in }
            )
        }
        .bojiPush(isPresented: $showManualPlan) { BojiPlanWorkbench197(startDate: max(Date(), selectedDate)) }
        .bojiPush(isPresented: $showVersions) { ClubPlanVersionsView() }
        .bojiPush(item: $planRoute) { route in TrainingPlansView(focusDate: selectedDate, initialCycleStart: route.cycleStart) }
        // BUILD214 #9：换日期、往后推都是内容多的页面，改为全屏 push（原来是半屏 sheet）。
        .bojiPush(item: $moveRoute) { route in PlanMoveSheet(sourceDate: route.date) }
        .bojiPush(item: $shiftFromRoute) { route in ShiftScheduleView(startDate: route.date) }
        .bojiPush(item: $advanceRoute) { route in
            AdvanceWorkoutView(date: route.date, initialSource: route.source, onApplied: { selectedDate = $0 })
        }
        .bojiPush(item: $backfillRoute) { route in
            BojiBackfillWorkoutView(date: route.date, startsNewSession: route.startsNewSession)
                .id(route.id)
        }
        // BUILD214 #10：「调整动作和组数」：训前准备页的调整模式，每行点开就能改组数 / 次数 / 重量，底部是「完成」。
        .sheet(item: $adjustDayRoute) { route in
            BojiWorkoutPreviewSheet(date: route.date, adjustOnly: true) { adjustDayRoute = nil }
                .environment(\.clubEmbeddedNavigation132, false)
                .environment(\.clubPushed132, false)
        }
        .bojiPush(item: $summarySessionRoute) { route in
            ClubWorkoutSummaryView(
                date: route.date,
                sessionID: route.sessionID,
                onEditWorkout: {
                    summarySessionRoute = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                        openWorkout()
                    }
                }
            )
        }
        .bojiPush(item: $daySessionsRoute) { route in
            ClubDaySessionListView(date: route.date)
        }
        .fullScreenCover(isPresented: $showLibrary) {
            searchContent
                .environment(\.clubEmbeddedNavigation132, false)
                .environment(\.clubPushed132, false)
        }
        .alert(restDate.map { ClubDates.calendar.isDateInToday($0) ? "今天改为休息日？" : "\(ClubDates.label($0))改为休息日？" } ?? "改为休息日？",
               isPresented: $showRestConfirm) {
            Button("改为休息日", role: .destructive) {
                if let date = restDate, !store.setPlannedRestDay(on: date) {
                    store.message = store.takeMessage(fallback: "这一天暂时不能改为休息日，请先确认没有已开始的训练。")
                }
                restDate = nil
            }
            Button("取消", role: .cancel) { restDate = nil }
        } message: {
            Text("这天的安排会去掉，后面的不变。")
        }
    }

    private var latestPendingPlanJob: AILocalJob? {
        ai.jobs.first { job in
            ["generate_plan", "parse_plan"].contains(job.request.kind)
                && !job.consumed
                && job.replacementID == nil
                && !store.hasAppliedAIJob(job.id)
                && !["deleted", "expired", "discarded"].contains(job.status)
                // BUILD168 P0-3：生成好却 72 小时没处理的方案不再常驻横幅。
                && !(job.status == "succeeded" && job.created < Date().addingTimeInterval(-72 * 3600))
        }
    }

    private func pendingPlanJobBanner(_ job: AILocalJob) -> some View {
        let isReady = job.status == "succeeded" && job.result?.kind == "plan"
        let isFailed = ["failed", "waiting_connection", "waiting_service", "rejected"].contains(job.status)
        let title: String = isReady ? "AI 训练计划已生成，点击预览并保存" : (isFailed ? "AI 计划生成未完成，点击重试或离线生成" : "AI 正在后台生成你的训练计划…")
        let subtitle: String = isReady ? "从 \(job.request.date) 起，确认前不会改动日历" : (isFailed ? (job.error ?? "点击查看原因或改用动作库极速生成") : "可随时点此查看进度，完成后直接采用")
        let iconName = isReady ? "checkmark.seal.fill" : (isFailed ? "exclamationmark.triangle.fill" : "sparkles")
        let tint: Color = isReady ? BojiColor.emerald : (isFailed ? .orange : BojiColor.actionBlue)

        return HStack(spacing: 10) {
            Button {
                BojiHaptics.tick()
                resumePlanJob = job
            } label: {
                HStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(tint.opacity(0.14))
                            .frame(width: 36, height: 36)
                        if !isReady && !isFailed {
                            ProgressView()
                                .controlSize(.small)
                                .tint(tint)
                        } else {
                            Image(systemName: iconName)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(tint)
                        }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                            .lineLimit(1)
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(BojiColor.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(BojiColor.textTertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.bojiTap)

            // BUILD168 P0-3：原来只有失败态有 ×，生成成功的方案没有任何地方能删。
            // 失败态直接清除；已生成 / 生成中先确认再放弃。
            Button {
                BojiHaptics.tick()
                if isFailed {
                    withAnimation(.snappy(duration: 0.28)) { ai.markConsumed(job.id) }
                } else {
                    discardingPlanJob = job
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(BojiColor.textTertiary)
                    .frame(width: 28, height: 28)
                    .background(BojiColor.subtleSurface, in: Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.bojiTap)
            .accessibilityLabel(isFailed ? "清除失败提示" : (isReady ? "放弃这份计划" : "停止生成"))
        }
        .padding(.leading, 14)
        .padding(.vertical, 8)
        .padding(.trailing, 4)
        .clubGlassEffect(in: RoundedRectangle(cornerRadius: ListMetrics.cardCornerRadius, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: ListMetrics.cardCornerRadius, style: .continuous))
        .contextMenu {
            Button { resumePlanJob = job } label: {
                Label(isReady ? "预览并保存" : (isFailed ? "查看原因" : "查看进度"), systemImage: "eye")
            }
            Button(role: .destructive) {
                if isFailed { ai.markConsumed(job.id) } else { discardingPlanJob = job }
            } label: {
                Label(isReady ? "放弃这份计划" : (isFailed ? "清除提示" : "停止生成"), systemImage: "trash")
            }
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private func compactCycleLabel(_ cycle: TrainingCycle) -> String {
        guard let start = ClubDates.date(fromKey: cycle.start),
              let end = ClubDates.date(fromKey: cycle.end) else { return cycle.label }
        let calendar = ClubDates.calendar
        let startYear = calendar.component(.year, from: start)
        let endYear = calendar.component(.year, from: end)
        let startMonth = calendar.component(.month, from: start)
        let endMonth = calendar.component(.month, from: end)
        if startYear != endYear {
            return "\(ClubDates.label(start, format: "yyyy年M月d日"))—\(ClubDates.label(end, format: "yyyy年M月d日"))"
        }
        if startMonth == endMonth {
            return "\(ClubDates.label(start, format: "M月d日"))—\(ClubDates.label(end, format: "d日"))"
        }
        return "\(ClubDates.label(start, format: "M月d日"))—\(ClubDates.label(end, format: "M月d日"))"
    }

    // MARK: - BUILD197-v9：同一行双液态玻璃入口——左「动作库搜索框」+ 右「我的计划」醒目胶囊（不叠罗汉、一眼可见）

    @ViewBuilder private var searchContent: some View {
        if ClubDates.key(searchDate) < ClubDates.key(Date()) {
            if searchSeed.isEmpty {
                NavigationStack {
                    ExerciseLibraryView(date: searchDate, selectionAction: { item in
                        searchSeed = BojiWorkoutPreviewSheet.libraryDraft([item], tag: nil, customExercises: store.customExercises)
                    }, added: {})
                    .navigationTitle("补记到 \(ClubDates.label(searchDate))")
                    .toolbar { ToolbarItem(placement: .cancellationAction) { DismissButton() } }
                }
            } else {
                BojiBackfillWorkoutView(date: searchDate, seed: searchSeed)
            }
        } else {
            NavigationStack {
                ExerciseLibraryView(date: searchDate) { showLibrary = false }
                    .navigationTitle("添加到 \(ClubDates.label(searchDate))")
                    .toolbar { ToolbarItem(placement: .cancellationAction) { DismissButton() } }
            }
        }
    }

    private var compactWorkbenchGrid: some View {
        let libraryCount = ExerciseVisibleCatalog.count
        let label = cycleTitle ?? "我的计划"
        let hasCycle = label != "我的计划"
        let layout = trainingSize >= .xxLarge ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            Button {
                BojiHaptics.tick()
                if resumePastIfNeeded() { return }
                if ClubDates.calendar.isDateInToday(selectedDate), let overnightResume { overnightResume(); return }
                searchDate = selectedDate
                searchSeed = []
                showLibrary = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(BojiColor.textSecondary)
                    Text(libraryCount > 0 && trainingSize <= .large ? "搜索 \(libraryCount) 个动作…" : "搜索动作库…")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(BojiColor.textSecondary)
                        .lineLimit(trainingSize.isAccessibilitySize ? nil : 1)
                    Spacer(minLength: 2)
                }
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 46)
                .clubFloatingGlass(in: Capsule())
            }
            .buttonStyle(.bojiTap)
            .accessibilityIdentifier("plan-open-library")
            .accessibilityLabel("搜索动作库")
            .accessibilityHint("为\(ClubDates.label(selectedDate))选择动作")

            Button {
                BojiHaptics.tick()
                planRoute = PlanListRoute(cycleStart: currentCycle?.start)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "calendar.badge.clock")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(hasCycle ? BojiColor.emerald : BojiColor.textPrimary)
                    Text(label)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .lineLimit(trainingSize.isAccessibilitySize ? nil : 1)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(BojiColor.textTertiary)
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 46)
                .clubFloatingGlass(in: Capsule())
            }
            .buttonStyle(.bojiTap)
            .accessibilityLabel(label)
            .accessibilityIdentifier("training-plans")
        }
        .clubGlassGroup(spacing: 10)
    }

    // MARK: - 底部横向滑动训练包卡片区（对标 IMG_2531.PNG：金属排版封面 + 一键开练）

    private var trainingPacksCarousel: some View {
        let allPacks = store.syncedPlanTemplates().filter { BojiPlanPackEngine.isPack($0) }
        let customPacks = allPacks.filter { !BojiPlanPackEngine.isPreset($0) }
        let orderedPacks = customPacks + allPacks.filter { BojiPlanPackEngine.isPreset($0) }
        let cardWidth = trainingSize.isAccessibilitySize ? max(140, packViewport - 4) : max(128, (packViewport - 12) / 2)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Text("常用训练包")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(BojiColor.textPrimary)
                Spacer()
                Button("全部 \(orderedPacks.count) 套") {
                    BojiHaptics.tick()
                    showPlanPacks = true
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(BojiColor.textSecondary)
                Button {
                    BojiHaptics.tick()
                    showCreatePack = true
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .frame(width: 28, height: 28)
                        .clubFloatingGlass(in: Circle())
                }
                .buttonStyle(.bojiTap)
                .accessibilityLabel("创建训练包")
            }
            .padding(.horizontal, 4)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    // 仅首页使用横版。所有日期先预览，不在轻点时写入。
                    ForEach(orderedPacks.prefix(10)) { pack in
                        TrainingPackTile217(pack: pack, date: selectedDate, width: cardWidth) { startPack(pack) }
                            .contextMenu {
                                if !BojiPlanPackEngine.isPreset(pack) {
                                    Button { editingPack = pack } label: { Label("编辑", systemImage: "pencil") }
                                }
                            }
                    }
                }
                .bojiScrollTargets()
                .padding(.vertical, 2)
            }
            .bojiAligned()
            .background {
                GeometryReader { proxy in
                    Color.clear.onAppear { packViewport = proxy.size.width }
                        .bojiOnChange(of: proxy.size.width) { _, value in packViewport = value }
                }
            }
        }
        .padding(.top, 4)
    }

    private var hasCurrentPlan: Bool {
        let today = ClubDates.key(Date())
        return activeCycles.contains { $0.end >= today } ||
            store.state.days.contains { $0.key >= today && !$0.value.exercises.isEmpty }
    }
}


struct ClubPlanVersionsView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var owner: Int?
    private var versions: [ClubPlanVersion] {
        var values: [ClubPlanVersion] = []
        for log in store.state.days.values { values.append(contentsOf: log.planVersions ?? []) }
        values.sort { (left: ClubPlanVersion, right: ClubPlanVersion) -> Bool in
            if left.recordedAt == right.recordedAt { return left.id > right.id }
            return left.recordedAt > right.recordedAt
        }
        var seen = Set<String>()
        return values.filter { seen.insert($0.id).inserted }
    }
    var body: some View {
        ClubNavigationStack132 {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("历史计划").bojiFont(.pageTitle).foregroundStyle(BojiColor.textPrimary)
                    if versions.isEmpty { EmptyNote(title: "暂无历史计划", detail: "更换或重置计划后，旧计划会保留在此。") }
                    ForEach(versions) { version in versionRow(version) }
                }.padding(ClubUI.pageInset)
            }.background { ClubBackground() }
                .navigationTitle("历史计划").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { DismissButton() } }
                .onAppear { owner = store.editingAccountID }
                .bojiOnChange(of: store.editingAccountID) { _, id in if id != owner { dismiss() } }
        }
    }
    private func versionRow(_ version: ClubPlanVersion) -> some View {
        NavigationLink {
            ClubPlanVersionDetail(version: version)
        } label: {
            ClubCard {
                HStack {
                    Text(version.title).bojiFont(.cardTitle).foregroundStyle(BojiColor.textPrimary)
                    Spacer()
                    Image(systemName: "chevron.right")
                }
                Text("\(version.start) 起，\(version.duration) 天，\(adoptedDaysLabel(version))")
                    .font(.subheadline).foregroundStyle(.secondary)
                Text("确认于 \(ClubDates.label(version.recordedAt, format: "M月d日 HH:mm"))")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }.buttonStyle(ClubMotionButton())
    }
    private func adoptedDaysLabel(_ version: ClubPlanVersion) -> String {
        guard let changes = version.changes, Set(changes.map(\.date)) == Set(version.scopeDates) else {
            return "实际采用总数未留存"
        }
        let count = changes.filter { !$0.retained && !version.retainedDates.contains($0.date) && !$0.after.isEmpty }.count
        return "\(count) 个训练安排日"
    }
}

private struct ClubPlanVersionDetail: View {
    let version: ClubPlanVersion
    @State private var restoredDraft: ManualPlanDraft?
    @State private var restoreError: String?
    private var source: String {
        if version.id.hasPrefix("coach-plan-") { return "AI 建议（待确认）" }
        if version.planPattern == "square" { return "计划广场" }
        switch version.source { case "manual": return "自由创建"; case "weekly_review": return "周报调整"; case "continuation": return "沿用已有计划"; default: return "AI 制定" }
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ClubCard {
                    Text(version.title).bojiFont(.pageTitle).foregroundStyle(BojiColor.textPrimary)
                    Text("\(source)，\(version.start) 起 \(version.duration) 天")
                    Text("采用时目标：\(version.requestedProfile.goal)，每周 \(version.requestedProfile.daysPerWeek) 练")
                        .font(.subheadline).foregroundStyle(.secondary)
                    if version.requestedProfile != version.adoptedProfile {
                        Text("采用时资料已有变化；原方案的制定资料与采用时资料分别保留。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if let description = version.planDescription, !description.isEmpty {
                        Text("计划描述：\(description)").font(.subheadline)
                    }
                    if let intent = version.planIntent, !intent.isEmpty {
                        Text("计划意图：\(intent)").font(.subheadline)
                    }
                    if let pattern = version.planPattern, !pattern.isEmpty {
                        Text("安排方式：\(pattern)").font(.footnote).foregroundStyle(.secondary)
                    }
                    if let notes = version.notes, !notes.isEmpty,
                       version.planDescription == nil, version.planIntent == nil, version.planPattern == nil {
                        // 旧版本只把描述/意图放在 notes 里；继续可读，但不补造字段。
                        ForEach(Array(notes.enumerated()), id: \.offset) { _, note in
                            Text(note).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    if !version.previousIDs.isEmpty { Text("本次涉及此前 \(version.previousIDs.count) 份方案的日期范围，旧快照继续保留。")
                        .font(.footnote).foregroundStyle(.secondary) }
                    if !version.retainedDates.isEmpty { Text("保留已开始的训练：\(version.retainedDates.joined(separator: "、"))")
                        .font(.footnote).foregroundStyle(.secondary) }
                }
                Button("以此为基础创建新计划") {
                    do {
                        guard let changes = version.changes, Set(changes.map(\.date)) == Set(version.scopeDates) else {
                            throw ManualPlanError.message("这份旧方案缺少完整的实际采用快照，无法可靠复用。请从动作库创建。")
                        }
                        guard let origin = ClubDates.date(fromKey: version.start) else { throw ManualPlanError.message("原方案日期无法读取。") }
                        let scope = Set((0..<version.duration).compactMap { ClubDates.calendar.date(byAdding: .day, value: $0, to: origin) }.map(ClubDates.key))
                        guard scope == Set(version.scopeDates) else { throw ManualPlanError.message("这份方案只调整了部分日期，不能据此补造整个周期。请从完整方案复用或自由创建。") }
                        let sessions = changes.filter { !$0.after.isEmpty }.map { AIPlanSession(date: $0.date, label: "复用训练", exercises: $0.after) }
                        let result = AIResult(kind: "plan", notes: [], title: String(("复用：" + version.title).prefix(80)), sessions: sessions, plan_days: version.duration)
                        restoredDraft = try ManualPlanDraft.importing(result, originalStart: version.start)
                        restoreError = nil
                    } catch { restoreError = AppErrorText.message(error) }
                }.buttonStyle(SecondaryButton())
                if let restoreError { FlowError(message: restoreError) }
                NavigationLink("查看方案执行跟进") { ClubPlanFollowupView(version: version) }.buttonStyle(PrimaryButton())
                if let changes = version.changes {
                    ClubCard { ClubPlanChangesView(changes: changes, title: "这次确认的变更") }
                }
                ForEach(version.scopeDates, id: \.self) { key in
                    ClubPlanVersionDay(version: version, key: key)
                }
            }.padding(ClubUI.pageInset)
        }.background { ClubBackground() }.navigationTitle("当时保存的安排").navigationBarTitleDisplayMode(.inline)
            .sheet(item: $restoredDraft) { ManualPlanView(initialDraft: $0) }
    }
}

private struct ClubPlanVersionDay: View {
    let version: ClubPlanVersion
    let key: String
    var body: some View {
                    ClubCard(compact: true) {
                        Text(key).bojiFont(.cardTitle).foregroundStyle(BojiColor.textPrimary)
                        let saved = version.changes?.first { $0.date == key }
                        let originalSession = version.sessions.first { $0.date == key }
                        let exercises = saved?.after ?? originalSession?.exercises ?? []
                        if version.retainedDates.contains(key) {
                            Text("保留当天原训练，没有采用这一天的新建议").font(.subheadline).foregroundStyle(.secondary)
                        } else if let session = originalSession {
                            Text(session.label).font(.subheadline.weight(.medium))
                        }
                        // New snapshots show the actual saved schedule, including
                        // existing movements when the member chose to append.
                        if !version.retainedDates.contains(key) || saved != nil {
                            ForEach(Array(exercises.enumerated()), id: \.offset) { _, exercise in
                                DisclosureGroup(exercise.displayName + "  \(exercise.sets.count) 组") {
                                    ForEach(Array(exercise.sets.enumerated()), id: \.offset) { index, set in
                                        Text("第 \(index + 1) 组  " + ClubPlanChangeRules.setLabel(set))
                                            .font(.subheadline).padding(.vertical, 3)
                                    }
                                }.font(.subheadline)
                            }
                            if exercises.isEmpty { Text("休息与恢复").foregroundStyle(.secondary) }
                        }
                    }
    }
}

struct ClubPlanChangesView: View {
    let changes: [ClubPlanDayChange]
    var title = "采用前后对比"
    private var updated: Int { changes.filter { $0.changed && !$0.retained }.count }
    private var retained: Int { changes.filter(\.retained).count }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).bojiFont(.cardTitle).foregroundStyle(BojiColor.textPrimary)
            Text("\(updated) 天有变化" + (retained > 0 ? "，\(retained) 天保留已开始的训练" : ""))
                .font(.subheadline).foregroundStyle(.secondary)
            ForEach(changes) { day in
                DisclosureGroup {
                    if day.retained {
                        Text("当天已经开始的训练会保留。本次不会把建议写入这一天。")
                            .font(.subheadline).foregroundStyle(.secondary).padding(.vertical, BojiSpace.tight)
                    }
                    if day.before.isEmpty && day.after.isEmpty {
                        Text("没有新增训练动作").font(.subheadline).foregroundStyle(.secondary)
                    }
                    ForEach(ClubPlanChangeRules.movements(day)) { row in
                        ClubPlanMovementChangeRow(row: row).padding(.vertical, BojiSpace.tight)
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(day.date).font(.subheadline.weight(.semibold))
                        Text(day.label).font(.subheadline).foregroundStyle(.secondary)
                    }.padding(.vertical, 4)
                }
                if day.id != changes.last?.id { Divider() }
            }
        }
    }
}

private struct ClubPlanMovementChangeRow: View {
    let row: ClubPlanMovementChange
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text((row.after ?? row.before)?.displayName ?? "训练动作").font(.subheadline.weight(.medium))
            if row.changed {
                DisclosureGroup(row.label + "（查看每组对比）") {
                    parameters("原安排", movement: row.before, index: row.oldIndex)
                    parameters("采用后", movement: row.after, index: row.newIndex)
                }.font(.subheadline)
            } else {
                Text("保持原安排  \(row.after?.sets.count ?? 0) 组").font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
    private func parameters(_ label: String, movement: AIPlanExercise?, index: Int?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label + (index.map { "  第 \($0 + 1) 个动作" } ?? "")).fontWeight(.medium)
            if let movement {
                Text(movement.rest_seconds.map { "组间休息 \($0) 秒" } ?? "组间休息沿用训练设置").foregroundStyle(.secondary)
                if movement.sets.isEmpty { Text("尚未设置训练组").foregroundStyle(.secondary) }
                ForEach(Array(movement.sets.enumerated()), id: \.offset) { index, set in
                    Text("第 \(index + 1) 组  " + ClubPlanChangeRules.setLabel(set))
                        .foregroundStyle(.secondary)
                }
            } else { Text("无此动作").foregroundStyle(.secondary) }
        }.font(.subheadline).padding(.vertical, BojiSpace.tight)
    }
}

#if DEBUG
#endif

// MARK: - 当天场次列表（一天多练）

struct ClubDaySessionRoute: Identifiable {
    let id = UUID()
    let date: Date
}

/// 一天多练时的场次清单。
/// 训练记录入口原来直接取 `ClubWorkoutSummaryRules.available(...).last`，
/// 同一天练了两场就只能看到最近一场；这里把当天每一场都列出来，各自进总结页。
/// 只有一场时入口仍然直达总结页，不经过这一层。
struct ClubDaySessionListView: View {
    let date: Date
    @EnvironmentObject private var store: AppStore

    private var day: DayLog { store.log(for: date) }
    /// 与入口判断同源：当天已保存、且至少完成一组的场次，按开始时间升序。
    private var sessionIDs: [UUID] { ClubWorkoutSummaryRules.available(state: store.state, date: date) }

    var body: some View {
        // 只取一次：available 会遍历全部日期，放进 body 里多处引用会被重复计算。
        let ids = sessionIDs
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if ids.isEmpty {
                    Group {
                        if #available(iOS 17.0, *) {
                            ContentUnavailableView {
                                Label("今天还没有训练记录", systemImage: "list.bullet.clipboard")
                            } description: {
                                Text("完成并保存至少一组后，这里会按时间列出当天的每一场训练。")
                            }
                        } else {
                            BojiEmptyState("今天还没有训练记录", systemImage: "list.bullet.clipboard",
                                           description: Text("完成并保存至少一组后，这里会按时间列出当天的每一场训练。"))
                        }
                    }
                    .padding(.vertical, 36)
                } else {
                    Text("当天共 \(ids.count) 场训练")
                        .font(.subheadline)
                        .foregroundStyle(BojiColor.textSecondary)
                    ForEach(Array(ids.enumerated()), id: \.element) { index, sessionID in
                        NavigationLink {
                            ClubWorkoutSummaryView(date: date, sessionID: sessionID)
                        } label: {
                            sessionRow(index: index, session: session(sessionID))
                        }
                        .buttonStyle(.bojiTap)
                    }
                }
            }
            .padding(ClubUI.pageInset)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background { ClubBackground() }
        .navigationTitle(ClubDates.label(date, format: "M月d日") + " 训练记录")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// 每行：第 N 场、开始–结束时间、按场次类型生成的摘要。
    /// BUILD180 #10：户外跑步 / 室内有氧 / 混合训练不再显示「X 个动作 · 已完成 X 组」，
    /// 改由 `B180SessionDescriptor` 按类型给出距离、时长、配速或坡度。
    private func sessionRow(index: Int, session: WorkoutSession?) -> some View {
        let sessionExercises = exercises(for: session?.id)
        let summary = B180SessionDescriptor.summary(exercises: sessionExercises, session: session)
        let symbol = B180SessionDescriptor.symbol(exercises: sessionExercises, session: session)
        let typeTitle = B180SessionDescriptor.typeTitle(exercises: sessionExercises, session: session)
        return HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(BojiColor.brandAccent)
                .frame(width: 28, height: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("第 \(index + 1) 场  \(typeTitle)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                Text(timeLabel(session))
                    .font(.caption)
                    .foregroundStyle(BojiColor.textSecondary)
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(BojiColor.textSecondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(BojiColor.textSecondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .clubGlassEffect(in: RoundedRectangle(cornerRadius: ListMetrics.cardCornerRadius, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    /// 场次元数据取自当天记录；更早的单场数据没有 workoutSessions，用当天时间兜底。
    private func session(_ id: UUID) -> WorkoutSession? {
        if let matched = day.workoutSessions?.first(where: { $0.id == id }) { return matched }
        guard day.workoutSavedAt != nil else { return nil }
        return WorkoutSession(id: id, startedAt: day.workoutStartedAt, endedAt: day.workoutEndedAt, savedAt: day.workoutSavedAt)
    }

    /// 只统计本场次的动作；老数据没有场次归属（workoutSessionID 为空）时退回这些动作。
    private func exercises(for sessionID: UUID?) -> [Exercise] {
        guard let sessionID else { return [] }
        let matched = day.exercises.filter { $0.workoutSessionID == sessionID }
        return matched.isEmpty ? day.exercises.filter { $0.workoutSessionID == nil } : matched
    }

    /// 与记录页场次时间一致：缺少开始时间说未记录，没有结束时间只显示开始。
    private func timeLabel(_ session: WorkoutSession?) -> String {
        guard let start = session?.startedAt else { return "时间未记录" }
        let startText = start.formatted(date: .omitted, time: .shortened)
        guard let end = session?.endedAt else { return "开始 \(startText)" }
        return "\(startText)–\(end.formatted(date: .omitted, time: .shortened))"
    }
}

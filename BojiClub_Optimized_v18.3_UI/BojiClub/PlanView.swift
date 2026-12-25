import SwiftUI

struct PlanEditTarget: Identifiable {
    let session: Int
    let exercise: Int
    var id: String { "\(session)-\(exercise)" }
}

struct PlanAdoptionPreview: Identifiable {
    let id = UUID()
    let result: AIResult
    let jobID: String
    let baseline: [String: DayLog]
    let scope: [String]
    let replace: Bool
}

// MARK: - BUILD184 #5：AI 排课任务的四种页面状态

/// 页面状态不再靠 `isBusy`（「没结束 且 不在等待」）推断：
/// 原来 `waiting_connection` / `waiting_service` 的任务 `isBusy == false`、又没结果，就落到了设置页。
enum PlanJobPhase: Equatable {
    /// 有结果 → 确认计划页。
    case result
    /// 生成中 → 等待页（计划格子一格一格填色）。
    case generating
    /// 等网络 / 等服务 → 等待页的「暂停」样式（格子停住变灰 + 现在重试）。
    case paused
    /// 失败 / 没有任务 → 设置页。
    case setup

    static func of(_ job: AILocalJob?, hasPreview: Bool = false) -> PlanJobPhase {
        if hasPreview { return .result }
        guard let job else { return .setup }
        if job.status == "succeeded" { return job.result?.kind == "plan" ? .result : .setup }
        if job.isWaiting { return .paused }
        if !job.isTerminal { return .generating }
        return .setup
    }

    /// 训练页横幅 / 状态行的文字，跟着四种状态走。
    var bannerTitle: String {
        switch self {
        case .generating: return "AI 正在生成…（约 1 分钟）"
        case .paused: return "网络恢复后继续生成"
        case .result: return "已生成，点击预览并保存"
        case .setup: return "没生成成功，点击重试"
        }
    }
}

enum PlanJobRestoreRules {
    /// 任务里记录的生成天数；没有或不合法时按 7 天。
    static func planDays(of job: AILocalJob) -> Int {
        if case .number(let value)? = job.request.payload["plan_days"], [7.0, 14.0, 28.0].contains(value) { return Int(value) }
        return 7
    }

    /// 只有用户自己在设置页里改天数，才重新匹配任务。
    /// 从已有任务恢复时改 `planDays`（`suppressed == true`）、或页面不在设置页时，都不重新匹配。
    static func shouldRematch(afterPlanDaysChangeTo value: Int, suppressed: Bool, phase: PlanJobPhase) -> Bool {
        guard !suppressed, [7, 14, 28].contains(value) else { return false }
        return phase == .setup
    }
}

// MARK: - 1. AI 生成计划页面 (GeneratePlanView)

struct GeneratePlanView: View {
    let date: Date
    @State private var planStartDate: Date
    let onPlanApplied: (() -> Void)?
    let onDeferred: ((String) -> Void)?
    let replacesProfileWeek: Bool
    let initialJobID: String?

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var ai: AIService
    @EnvironmentObject private var account: AccountService
    @Environment(\.dismiss) private var dismiss
    // BUILD197-v13-fix：这一页只会被 push 进来（ProductArchitecture 唯一入口，没有 sheet 过），
    // 系统已经有返回箭头；原来右上角「xmark」关闭按钮无条件显示，和返回箭头在左上角重叠成两个按钮。
    @Environment(\.clubPushed132) private var pushed197

    @State private var planningProfile = MemberProfile()
    @State private var planDays = 7
    /// BUILD216 #9：AI 生成计划默认也优先展示「练几休几」，与自编计划保持一致。
    @State private var scheduleMode: String = "cycle" // "cycle" | "weekdays"
    @State private var selectedWeekdays: Set<Int> = [1, 3, 5]
    @State private var homeWeekdays: Set<Int> = []
    @State private var cycleTrainDays: Int = 2
    @State private var cycleRestDays: Int = 1
    @State private var cycleGymDays: Int = 1
    @State private var editingAccountID: Int?
    @State private var jobID: String?
    @State private var preview: AIResult?
    @State private var fallbackPlanJobID: String?
    @State private var fallbackPlanPreview: AIResult?
    @State private var expanded: Set<Int> = [0]
    @State private var selectedPreviewDateKey: String = ""
    @State private var error: String?
    @State private var featureAuthorization: OptionalFeatureAuthorization?
    @State private var applying = false
    @State private var actionProposal: CapabilityRouteResult?
    @State private var preparingAction = false
    @State private var editing: PlanEditTarget?
    @State private var showConditions = false
    @State private var showAIChatAdjust = false
    @State private var aiAdjustHistory: [BojiPlanChatMessage] = []
    @State private var undoResultSnapshot: AIResult?
    @State private var chooseApplyMode = false
    @State private var adoptionPreview: PlanAdoptionPreview?
    @State private var applyBaseline: [String: DayLog]?
    @State private var savedSessionDates: Set<String> = []
    @State private var restoredPlanScope = false
    @State private var isLocalFallbackPlan = false
    /// BUILD168 P0-3：确认页也能放弃方案。
    @State private var confirmDiscardPlan = false
    @Environment(\.bojiTheme) private var theme
    /// BUILD182 #17：生成中计划格子一格一格填色。
    @State private var waitingFill = 0
    /// BUILD179 #4：一屏一问的当前步骤与切换方向。
    @State private var planStep = 0
    @State private var planStepForward = true
    @State private var returnToReviewAfterEdit = false
    /// v18：档案齐全时直接落在确认页（只在第一次进入时跳一次）。
    @State private var didAutoReview = false
    @State private var quickPathActive = false
    @State private var showFocusBodyPicker = false
    /// v18.2：底部摘要栏是否展开。
    @State private var summaryExpanded = false
    /// v18.4：配方单里正在展开的那一行。
    @State private var editingToken: PlanToken?
    /// BUILD180：选项高亮在同组内滑动。
    @Namespace private var b180PlanNS
    /// BUILD184 #5：从已有任务恢复时改 `planDays`，不触发 `onChange(of: planDays)` 的重新匹配。
    @State private var suppressPlanDaysRematch = false
    /// BUILD184 #5：等待页右上角「重新设置」——只有用户自己点了才回设置页。
    @State private var reconfiguring = false
    /// BUILD214 #7：这次打开页面后用户看过 / 改过条件没有。没有时点「生成计划」先弹一层确认，避免没看条件就生成。
    @State private var conditionsReviewed = false
    @State private var showGenerateCheck = false

    private var job: AILocalJob? { ai.job(jobID) }
    /// BUILD184 #5：明确的四种页面状态。
    /// 任务已成功但预览还没读进来（第一帧）按「生成中」显示，避免先闪一下设置页。
    private var phase: PlanJobPhase {
        if reconfiguring && preview == nil { return .setup }
        let raw = PlanJobPhase.of(job, hasPreview: preview != nil)
        return (raw == .result && preview == nil) ? .generating : raw
    }
    private var sessions: [AIPlanSession] { preview?.sessions ?? [] }
    private var alreadyApplied: Bool { job.map { store.hasAppliedAIJob($0.id) } ?? false }
    private var isBusy: Bool { job.map { !$0.isTerminal && !$0.isWaiting } ?? false }
    private var hasFailure: Bool { job.map { ["failed", "waiting_connection", "waiting_service", "deleted", "expired", "rejected", "discarded"].contains($0.status) } ?? false }
    private var earliestPlanStart: Date { NewPlanDateRules.earliestStart(replacingProfileWeek: replacesProfileWeek) }

    private var weightLabel: String {
        let weight = store.effectiveWeightKilograms() ?? store.state.profile.weight
        let weightStr = weight.formatted(.number.precision(.fractionLength(0...1))) + " kg"
        if let point = store.bodyWeightPoints(through: Date()).last {
            return "\(weightStr)（\(ClubDates.label(point.date, format: "M月d日"))实测）"
        }
        return "\(weightStr)（资料）"
    }

    init(date: Date, initialJobID: String? = nil, replacesProfileWeek: Bool = false, onDeferred: ((String) -> Void)? = nil, onPlanApplied: (() -> Void)? = nil) {
        self.date = date
        let minimum = NewPlanDateRules.earliestStart(replacingProfileWeek: replacesProfileWeek)
        let start = initialJobID == nil ? max(date, minimum) : date
        self._planStartDate = State(initialValue: start)
        self.initialJobID = initialJobID
        // BUILD184 #5：第一帧就认传进来的任务，直接是等待页 / 结果页，不再先闪一下设置页。
        self._jobID = State(initialValue: initialJobID)
        self.replacesProfileWeek = replacesProfileWeek
        self.onDeferred = onDeferred
        self.onPlanApplied = onPlanApplied
    }

    var body: some View {
        ClubNavigationStack132 {
            Group {
                switch phase {
                case .result:
                    if let preview { previewContent(preview) } else { waitingView(paused: false) }
                case .generating:
                    waitingView(paused: false)
                case .paused:
                    waitingView(paused: true)
                case .setup:
                    configurationForm
                }
            }
            .navigationTitle(preview == nil ? "AI 生成计划" : "确认计划")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if !pushed197 {
                        Button {
                            dismiss()
                        } label: {
                            Image(systemName: "xmark").font(.subheadline.weight(.medium))
                        }
                        .accessibilityLabel("关闭")
                    }
                }
                // BUILD184 #5：等待页右上角「重新设置」，用户自己想改才回设置页。
                if phase == .generating || phase == .paused {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("重新设置") {
                            BojiHaptics.selection()
                            withAnimation(.smooth(duration: 0.3)) { reconfiguring = true }
                        }
                        .font(.subheadline.weight(.medium))
                    }
                }
                if preview != nil, !alreadyApplied, jobID != nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Button(role: .destructive) { confirmDiscardPlan = true } label: {
                                Label("放弃这份方案", systemImage: "trash")
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle").font(.subheadline.weight(.medium))
                        }
                        .accessibilityLabel("更多")
                    }
                }
            }
            .confirmationDialog("放弃这份 AI 方案？", isPresented: $confirmDiscardPlan, titleVisibility: .visible) {
                Button("放弃方案", role: .destructive) {
                    if let jobID { ai.discardPlanJob(jobID) }
                    BojiHaptics.tick()
                    dismiss()
                }
                Button("保留", role: .cancel) { }
            } message: {
                Text("训练页不再提示这份方案；日历和已采用的计划不受影响。")
            }
            .confirmationDialog("有几天已经排了训练", isPresented: $chooseApplyMode, titleVisibility: .visible) {
                if replacesProfileWeek {
                    Button("更新这 7 天") { prepareAdoption(replace: true) }
                } else {
                    Button("用新计划替换") { prepareAdoption(replace: true) }
                    Button("保留原来的，只填空着的日子") { prepareAdoption(replace: false) }
                }
                Button("取消", role: .cancel) { }
            } message: {
                Text(adoptionMessage)
            }
            // BUILD197-v13-fix：GeneratePlanView 永远是 push 的，环境值会一路带进下面两个 .sheet 的内容。
            // ManualPlanView / PlanExerciseEditor 自己用 ClubNavigationStack132 包自己、以为自己是独立弹出页，
            // 收到「已经在导航栈里」的环境值后不会再建导航栏——sheet 弹出来会没有标题、没有按钮。这里显式复位。
            .sheet(item: $featureAuthorization) { FeatureAuthorizationSheet(topic: $0) }
            .sheet(item: $adoptionPreview) { value in adoptionSheet(value) }
            .sheet(item: $editing) { target in
                if sessions.indices.contains(target.session), sessions[target.session].exercises.indices.contains(target.exercise) {
                    let exercises = sessions[target.session].exercises
                    PlanExerciseEditor(exercise: exercises[target.exercise]) { value in
                        preview?.sessions?[target.session].exercises[target.exercise] = value
                        undoResultSnapshot = nil
                        persistPreview()
                    }
                    .environment(\.clubEmbeddedNavigation132, false)
                    .environment(\.clubPushed132, false)
                    .presentationDragIndicator(.visible)
                }
            }
            .sheet(isPresented: $showAIChatAdjust) {
                if let preview {
                    BojiPlanAIChatSheet(
                        currentPlan: preview,
                        profile: planningProfile,
                        messages: $aiAdjustHistory,
                        canUndo: undoResultSnapshot != nil,
                        onApplyPlan: { nextPlan in
                            undoResultSnapshot = self.preview
                            self.preview = nextPlan
                            if nextPlan.sessions?.contains(where: { $0.date == selectedPreviewDateKey }) != true {
                                selectedPreviewDateKey = nextPlan.sessions?.first?.date ?? ""
                            }
                            persistPreview()
                        },
                        onUndoLast: {
                            if let prev = undoResultSnapshot {
                                self.preview = prev
                                undoResultSnapshot = nil
                                if let firstKey = prev.sessions?.first?.date {
                                    selectedPreviewDateKey = firstKey
                                }
                                persistPreview()
                            }
                        }
                    )
                    .environment(\.clubEmbeddedNavigation132, false)
                    .environment(\.clubPushed132, false)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
                }
            }
            .sheet(isPresented: $showConditions) { PlanMissingConditions131 { error = nil; submit() } }
            .onAppear {
                editingAccountID = store.editingAccountID
                var p = store.state.profile
                p.goal = store.state.profile.normalizedGoal
                planningProfile = p
                let initialDays = (p.trainingDays?.isEmpty == false ? p.trainingDays! : defaultTrainingDays(for: p.daysPerWeek))
                selectedWeekdays = Set(initialDays)
                if let homes = p.homeTrainingDays, !homes.isEmpty {
                    homeWeekdays = Set(homes).intersection(selectedWeekdays)
                } else {
                    homeWeekdays = []
                }
                cycleGymDays = max(0, min(cycleTrainDays, max(1, cycleTrainDays - 1)))
                restore()
                if !didAutoReview {
                    didAutoReview = true
                    // 只有「填过」的档案才走快速通道：训练日是用户在档案里或上一次生成时明确选过才会有的。
                    if p.trainingDays?.isEmpty == false, !p.venue.isEmpty, !p.experience.isEmpty, planStep == 0, !hasFailure {
                        quickPathActive = true
                        summaryExpanded = true
                    }
                }
            }
            .bojiOnChange(of: store.editingAccountID) { _, id in
                if editingAccountID != id { adoptionPreview = nil; editing = nil; showAIChatAdjust = false; dismiss() }
            }
            .bojiOnChange(of: planStep) { _, newValue in
                if newValue == wizardLast { returnToReviewAfterEdit = false }
            }
            .bojiOnChange(of: planStartDate) { _, _ in
                guard !returnToReviewAfterEdit else { return }
                restore(useInitialJob: false)
            }
            .bojiOnChange(of: planDays) { _, value in
                // BUILD184 #5：原来恢复任务时把 planDays 改成 14 / 28 也会走到这里，
                // 于是不认传进来的任务、按当前资料重新拼请求去匹配，匹配不到 → jobID = nil → 设置页。
                let suppressed = suppressPlanDaysRematch
                suppressPlanDaysRematch = false
                guard !returnToReviewAfterEdit,
                      PlanJobRestoreRules.shouldRematch(afterPlanDaysChangeTo: value, suppressed: suppressed, phase: phase)
                else { return }
                restore(useInitialJob: false)
            }
            .bojiOnChange(of: job?.status) { _, _ in receiveResult() }
        }
    }

    // MARK: - 生成配置（卡片式：每个选项都能直接改，底部固定显示计划摘要与生成按钮）

    // BUILD178c #2：资料页改成「一问一答」。每一步一个问题 + 一句人话说明，选项带解释；
    // 顶部一句话实时复述「将为你生成什么」，不用读完整页也知道结果。逻辑、字段和提交流程不变。
    // BUILD179 #4：配置页重做成「一屏一问」的引导流程。
    // 原来六个问题一口气铺在一页：每题都是同款带图标的长条，密、平、没有节奏，也和 App 其它页面不像。
    // 现在：顶部分段进度 → 一屏只问一件事（大标题 + 大卡片）→ 底部「上一步 / 下一步」→ 最后一页总览，点任意一项可以回去改。
    // 所有字段、默认值和提交流程都没变，只换了呈现方式。
    // v18：7 屏收成 3 问 + 确认。目标选完自动进下一屏；训练条件（几天 / 在哪 / 多久）一屏答完；
    // 档案里已经有目标、场地和经验时，直接落在确认页，一次点击就能生成。
    // v18.2：不再单独做确认页——底部常驻一条摘要，点开就是确认内容；任何一步都能直接「生成计划」。
    private static let wizardSteps: [(title: String, hint: String)] = [
        ("你最想达成什么？", "决定动作选择、组数次数和饮食方向"),
        ("你的训练条件", "一周练几天、在哪练、练了多久"),
        ("重点和开始时间", "不选部位就是全身均衡；生成后确认前不会改动日历")
    ]
    private var wizardLast: Int { Self.wizardSteps.count - 1 }

    // MARK: v18.4：一屏「训练配方」
    //
    // v18.2 是「3 问分页 + 底部常驻摘要栏（点开 360pt 高）+ 上一步 / 下一步」：摘要栏和按钮叠在一起盖住了半屏内容，
    // 一屏一问还要来回翻。现在整页就是一张配方单，六行填空：
    //   我想 [增肌塑形] / 每周 [练 3 天 · 一三五] / 在 [健身房] 练 / 经验 [有基础] / 重点 [全身均衡] / 从 [12月10日] 起 · 排 2 周
    // 每一行点开就在这一行下面展开它的选项（不弹窗、不盖内容），选完自动收起；下面实时给出「排出来大概是这样」的格子。
    // 底部只有一颗「生成计划」。档案填过时一进来六行都已填好，一次点击就能生成。

    fileprivate enum PlanToken: Int, CaseIterable, Identifiable {
        case goal, days, venue, experience, focus, start
        var id: Int { rawValue }
        var lead: String {
            switch self {
            case .goal: return "我想"
            case .days: return "每周"
            case .venue: return "在"
            case .experience: return "经验"
            case .focus: return "重点"
            case .start: return "从"
            }
        }
    }

    private static let weekdayShort = ["一", "二", "三", "四", "五", "六", "日"]

    private func tokenValue(_ token: PlanToken) -> String {
        switch token {
        case .goal:
            return planningProfile.goal.isEmpty ? "选个目标" : planningProfile.goal
        case .days:
            if scheduleMode == "cycle" { return "练\(cycleTrainDays)休\(cycleRestDays)" }
            let days = selectedWeekdays.sorted().compactMap { (1...7).contains($0) ? Self.weekdayShort[$0 - 1] : nil }.joined()
            return "练 \(max(1, selectedWeekdays.count)) 天" + (days.isEmpty ? "" : "  " + days)
        case .venue:
            // BUILD214 #7：没选过的不替用户填，提醒点一下（生成时仍按健身房）。
            return planningProfile.venue.isEmpty ? "未选（健身房）" : planningProfile.venue
        case .experience:
            return MemberProfile.normalizedExperience(planningProfile.experience)
        case .focus:
            return planningProfile.focus.isEmpty ? "未选（全身均衡）" : planningProfile.focus
        case .start:
            return ClubDates.label(planStartDate, format: "M月d日")
        }
    }

    private func tokenTail(_ token: PlanToken) -> String? {
        switch token {
        case .venue: return "练"
        case .start: return replacesProfileWeek ? "起" : "起  排 \(max(1, planLengthDays / 7)) 周"
        default: return nil
        }
    }

    private var configurationForm: some View {
        VStack(spacing: 0) {
            // BUILD184 #5：失败时顶部一行原因 +「用原来的设置重试」；
            // 用户自己点「重新设置」进来、原任务还在跑时，给一个回去看进度的入口。
            if reconfiguring, let job, !job.isTerminal {
                setupNoticeStrip(icon: "sparkles", tint: BojiColor.inkPrimary,
                                 text: job.status == "waiting_service" ? "原来的任务正在等待服务恢复" : (job.isWaiting ? "原来的任务在等网络，恢复后会自动继续" : "原来的任务仍在生成"),
                                 action: ("返回查看", { withAnimation(.smooth(duration: 0.3)) { reconfiguring = false } }))
            } else if hasFailure, let job, !job.isWaiting {
                setupNoticeStrip(icon: "exclamationmark.triangle.fill", tint: .orange,
                                 text: failureReason,
                                 action: ("用原来的设置重试", { retryOriginal(job) }))
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        VStack(alignment: .leading, spacing: 6) {
                            Label("AI 训练配方", systemImage: "sparkles")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(BojiColor.textSecondary)
                            Text("说说你想怎么练")
                                .font(.system(size: 28, weight: .bold))
                                .foregroundStyle(BojiColor.textPrimary)
                            Text(quickPathActive ? "已按你的档案填好，可以直接生成；想改哪行点哪行" : "点任意一行修改，AI 按这张配方给你排计划")
                                .font(.system(size: 14))
                                .foregroundStyle(BojiColor.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.horizontal, 4)

                        if !ai.routingConsentGranted {
                            FeatureAuthorizationNotice(topic: .cloudAI, detail: "开启云端 AI 后，根据你的目标、训练时间和器械生成计划。")
                        }

                        recipeCard

                        planPreviewCard

                        if let error {
                            Text(error).font(.footnote).foregroundStyle(BojiSemantic.danger)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 4)
                        }
                        if hasFailure || reconfiguring, let fallbackPlanJobID, let fallbackPlanPreview {
                            // 失败原因和重试已经放到顶部；这里只保留「返回上次方案」。
                            Button("返回上次方案") {
                                jobID = fallbackPlanJobID
                                preview = fallbackPlanPreview
                                error = nil
                                reconfiguring = false
                            }
                            .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .regular))
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
                    .padding(.bottom, 24)
                }
                .scrollDismissesKeyboard(.interactively)
                .bojiOnChange(of: editingToken) { _, token in
                    guard let token else { return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
                        withAnimation(.smooth(duration: 0.35)) { proxy.scrollTo(token, anchor: .top) }
                    }
                }
            }
        }
        .background(Color.appBackground.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) { planGenerateBar }
        .sheet(isPresented: $showGenerateCheck) {
            generateCheckSheet
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
        .task {
            // 还没选目标时，第一行自动打开。
            try? await Task.sleep(for: .milliseconds(250))
            if editingToken == nil, planningProfile.goal.isEmpty, !quickPathActive {
                withAnimation(BojiDS3.Motion.spring(false)) { editingToken = .goal }
            }
        }
    }

    // MARK: BUILD214 #7：生成前确认

    /// 只放最影响结果的三项（目标 / 每周几天 / 在哪练），大字、点哪项就回去改哪项；其余三项收成一行小字。
    private var generateCheckSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("按这些生成？")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(BojiColor.textPrimary)
                Text("这三项最影响排出来的计划，点一项可以回去改。")
                    .font(.system(size: 13))
                    .foregroundStyle(BojiColor.textSecondary)
            }
            VStack(spacing: 0) {
                checkRow(.goal, title: "目标")
                Rectangle().fill(BojiColor.listDivider).frame(height: ListMetrics.hairline)
                checkRow(.days, title: "每周")
                Rectangle().fill(BojiColor.listDivider).frame(height: ListMetrics.hairline)
                checkRow(.venue, title: "在哪练")
            }
            .padding(.horizontal, 16)
            .bojiDS3Card()
            Text("经验 \(tokenValue(.experience))，重点 \(tokenValue(.focus))，\(tokenValue(.start))起")
                .font(.system(size: 12))
                .foregroundStyle(BojiColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            HStack(spacing: 10) {
                Button("再改改") {
                    conditionsReviewed = true
                    showGenerateCheck = false
                }
                .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .large, fillsWidth: true))
                Button("就按这个生成") {
                    conditionsReviewed = true
                    showGenerateCheck = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { submit() }
                }
                .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .large, fillsWidth: true))
                .disabled(planningProfile.goal.isEmpty)
            }
        }
        .padding(20)
        .background(Color.appBackground.ignoresSafeArea())
    }

    private func checkRow(_ token: PlanToken, title: String) -> some View {
        Button {
            BojiHaptics.selection()
            conditionsReviewed = true
            showGenerateCheck = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                withAnimation(BojiDS3.Motion.spring(false)) { editingToken = token }
            }
        } label: {
            HStack {
                Text(title)
                    .font(.system(size: 14))
                    .foregroundStyle(BojiColor.textSecondary)
                    .frame(width: 56, alignment: .leading)
                Text(tokenValue(token))
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 6)
                Text("改").font(.system(size: 13, weight: .semibold)).foregroundStyle(BojiColor.textTertiary)
            }
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.bojiTap)
    }

    /// 结果页顶部一行：按什么条件生成的，可以直接改条件重新生成。
    private var resultConditionsLine: some View {
        HStack(spacing: 8) {
            let submitted = job?.request.payload["profile"]?.object
            let goal = submitted?["goal"]?.string.flatMap { $0.isEmpty ? nil : $0 } ?? tokenValue(.goal)
            let venue = submitted?["venue"]?.string.flatMap { $0.isEmpty ? nil : $0 } ?? (planningProfile.venue.isEmpty ? "健身房" : planningProfile.venue)
            Text("按：" + [goal, tokenValue(.days), venue].joined(separator: "、"))
                .font(.system(size: 13))
                .foregroundStyle(BojiColor.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 6)
            if !alreadyApplied {
                Button("改条件重新生成") {
                    BojiHaptics.selection()
                    if let preview, let jobID {
                        fallbackPlanPreview = preview
                        fallbackPlanJobID = jobID
                    }
                    conditionsReviewed = true
                    withAnimation(.smooth(duration: 0.3)) {
                        preview = nil
                        reconfiguring = true
                    }
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(BojiColor.textPrimary)
                .buttonStyle(.bojiTap)
            }
        }
        .padding(.horizontal, 4)
    }

    private var recipeCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(PlanToken.allCases) { token in
                recipeRow(token)
                if token != PlanToken.allCases.last {
                    Rectangle().fill(BojiColor.listDivider).frame(height: ListMetrics.hairline)
                }
            }
        }
        .padding(.horizontal, 18)
        .bojiDS3Card()
        .animation(BojiDS3.Motion.spring(false), value: editingToken)
    }

    private func toggleToken(_ token: PlanToken) {
        BojiHaptics.selection()
        quickPathActive = false
        conditionsReviewed = true
        withAnimation(BojiDS3.Motion.spring(false)) {
            editingToken = editingToken == token ? nil : token
        }
    }

    private func closeToken(after delay: Double = 0.2) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            withAnimation(BojiDS3.Motion.spring(false)) { editingToken = nil }
        }
    }

    private func recipeRow(_ token: PlanToken) -> some View {
        let open = editingToken == token
        // BUILD214 #7：没选过的行（目标 / 场地 / 重点）都显示成灰字，提醒点一下。
        let placeholder = (token == .goal && planningProfile.goal.isEmpty)
            || (token == .venue && planningProfile.venue.isEmpty)
            || (token == .focus && planningProfile.focus.isEmpty)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                toggleToken(token)
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(token.lead)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(BojiColor.textTertiary)
                        .frame(width: 34, alignment: .leading)
                    Text(tokenValue(token))
                        .font(.system(size: 21, weight: .bold))
                        .foregroundStyle(placeholder ? BojiColor.textTertiary : BojiColor.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .padding(.bottom, 3)
                        .overlay(alignment: .bottom) {
                            // 填空线：打开时加粗变黑
                            Rectangle()
                                .fill(open ? BojiColor.textPrimary : BojiColor.textTertiary.opacity(0.35))
                                .frame(height: open ? 2 : 1)
                        }
                        .contentTransition(.opacity)
                    if let tail = tokenTail(token) {
                        Text(tail)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(BojiColor.textTertiary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    Spacer(minLength: 6)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(BojiColor.textTertiary)
                        .rotationEffect(.degrees(open ? 180 : 0))
                }
                .padding(.vertical, 15)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(token.lead + tokenValue(token) + (tokenTail(token) ?? ""))
            .accessibilityHint(open ? "轻点收起" : "轻点修改")

            if open {
                tokenEditor(token)
                    .padding(.bottom, 18)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .id(token)
    }

    @ViewBuilder
    private func tokenEditor(_ token: PlanToken) -> some View {
        switch token {
        case .goal: goalTokenPicker
        case .days: planScheduleStep
        case .venue: planVenueCompactStep
        case .experience: planExperienceCompactStep
        case .focus: planFocusStep
        case .start: planStartStep
        }
    }

    /// 目标：两列小卡（图标 + 名称 + 一句话），点一下选中并收起。
    private var goalTokenPicker: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            ForEach(MemberProfile.standardGoals, id: \.self) { goal in
                let on = planningProfile.goal == goal
                Button {
                    BojiHaptics.selection()
                    withAnimation(.snappy(duration: 0.2)) { planningProfile.goal = goal }
                    closeToken(after: 0.25)
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        Image(systemName: Self.goalSymbols[goal] ?? "figure.mixed.cardio")
                            .font(.system(size: 17, weight: .semibold))
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(on ? BojiColor.invertedInk : BojiColor.textPrimary)
                        Text(goal)
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(on ? BojiColor.invertedInk : BojiColor.textPrimary)
                        Text(Self.goalHints[goal] ?? "")
                            .font(.system(size: 11))
                            .foregroundStyle(on ? BojiColor.invertedInk.opacity(0.75) : BojiColor.textSecondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, minHeight: 104, alignment: .topLeading)
                    .modifier(BojiPlanTileGlassChrome(selected: on))
                    .contentShape(RoundedRectangle(cornerRadius: BojiDS3.Radius.row, style: .continuous))
                }
                .buttonStyle(.bojiTap)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    /// 实时预览：按配方排出来的格子。
    private var planPreviewCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("排出来大概是这样")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                Spacer(minLength: 8)
                Text("\(max(1, planLengthDays / 7)) 周  共 \(trainingDayCount) 练")
                    .font(.system(size: 13, weight: .medium).monospacedDigit())
                    .foregroundStyle(BojiColor.textTertiary)
                    .contentTransition(.numericText())
            }
            B182PlanGridPreview(pattern: planDayPattern, startDate: planStartDate)
            HStack(spacing: 14) {
                legendDot(BojiColor.textPrimary, "健身房")
                if planningProfile.venue != "健身房" && !planningProfile.venue.isEmpty {
                    legendDot(BojiColor.textPrimary.opacity(0.55), "在家")
                }
                legendDot(Color.primary.opacity(0.12), "休息")
                Spacer(minLength: 0)
            }
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "scalemass").font(.system(size: 11))
                Text("按体重 \(weightLabel) 估算起始重量")
                    .font(.system(size: 12))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(BojiColor.textTertiary)
        }
        .padding(18)
        .bojiDS3Card()
        .animation(.snappy(duration: 0.25), value: planDayPattern)
    }

    private func legendDot(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 3, style: .continuous).fill(color).frame(width: 10, height: 10)
            Text(text).font(.system(size: 11, weight: .medium)).foregroundStyle(BojiColor.textSecondary)
        }
    }

    /// 底部只有一颗「生成计划」+ 一行说明。
    private var planGenerateBar: some View {
        VStack(spacing: 7) {
            Button {
                returnToReviewAfterEdit = false
                summaryExpanded = false
                withAnimation(BojiDS3.Motion.spring(false)) { editingToken = nil }
                // BUILD214 #7：档案填过时六行一进来就是满的，用户常常不看就点生成，结果和想要的不一样。
                // 这次打开页面还没看过 / 改过任何一行时，先弹一层只放三项关键条件的确认。
                if conditionsReviewed { submit() } else { showGenerateCheck = true }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles")
                    Text("生成计划")
                }
            }
            .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .large, fillsWidth: true))
            .disabled((isBusy && !reconfiguring) || planningProfile.goal.isEmpty)
            Text(planningProfile.goal.isEmpty ? "先在第一行选个目标" : "生成后可以逐天调整，确认前不会改动日历")
                .font(.system(size: 12))
                .foregroundStyle(BojiColor.textTertiary)
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 6)
        .background {
            Rectangle().fill(.bar)
                .overlay(alignment: .top) { Rectangle().fill(BojiColor.listDivider).frame(height: 0.5) }
                .ignoresSafeArea(edges: .bottom)
        }
    }

    /// 顶部实时总结：目标 · 频率 · 场地 · 开始日。
    private var b180WizardSummary: String {
        var parts: [String] = []
        if !planningProfile.goal.isEmpty { parts.append(planningProfile.goal) }
        parts.append(scheduleMode == "cycle" ? "练\(cycleTrainDays)休\(cycleRestDays)" : "每周 \(max(1, selectedWeekdays.count)) 练")
        if !planningProfile.venue.isEmpty { parts.append(planningProfile.venue) }
        parts.append(ClubDates.label(planStartDate, format: "M月d日") + "起")
        return parts.joined(separator: "  ")
    }

    /// BUILD182 #17：顶部「票据」——每一步一段，答完的那段从灰变黑、轻轻落下。顺序和步骤一致。
    private var b182WizardStamps: [String] {
        [
            planningProfile.goal.isEmpty ? "目标" : planningProfile.goal,
            scheduleMode == "cycle" ? "练\(cycleTrainDays)休\(cycleRestDays)" : "每周 \(max(1, selectedWeekdays.count)) 练",
            planningProfile.venue.isEmpty ? "场地" : planningProfile.venue,
            MemberProfile.normalizedExperience(planningProfile.experience),
            planningProfile.focus.isEmpty ? "全身均衡" : planningProfile.focus,
            ClubDates.label(planStartDate, format: "M/d") + " 起"
        ]
    }

    private func goToPlanStep(_ step: Int) {
        let target = min(wizardLast, max(0, step))
        guard target != planStep else { return }
        BojiHaptics.selection()
        planStepForward = target > planStep
        planStep = target
    }

    /// 顶部分段进度条 + 步数。
    private var planWizardProgress: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                ForEach(0..<Self.wizardSteps.count, id: \.self) { index in
                    Capsule()
                        .fill(index <= planStep ? BojiColor.inkPrimary : BojiColor.textTertiary.opacity(0.22))
                        .frame(height: 4)
                }
            }
            HStack {
                Text(planStep == wizardLast ? "最后一步" : "第 \(planStep + 1) / \(wizardLast) 步")
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(BojiColor.textTertiary)
                Spacer()
                if planStep < wizardLast {
                    Button("跳到确认") {
                        returnToReviewAfterEdit = false
                        goToPlanStep(wizardLast)
                    }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(BojiColor.textSecondary)
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, 8)
        .animation(.smooth(duration: 0.3), value: planStep)
    }

    @ViewBuilder private var planWizardStepContent: some View {
        switch planStep {
        case 0: planGoalStep
        case 1: planConditionsStep
        default: planFocusAndStartStep
        }
    }

    /// 一屏里的一个小问题：17pt 标题 + 内容。
    private func planBlock<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(BojiType.headline)
                .foregroundStyle(BojiColor.textPrimary)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var planConditionsStep: some View {
        VStack(alignment: .leading, spacing: 32) {
            planBlock("每周练几天") { planScheduleStep }
            planBlock("在哪练") { planVenueCompactStep }
            planBlock("练了多久") { planExperienceCompactStep }
        }
    }

    private var planFocusAndStartStep: some View {
        VStack(alignment: .leading, spacing: 32) {
            planBlock("想重点练哪里") { planFocusStep }
            planBlock("从哪天开始") { planStartStep }
        }
    }

    /// 场地：一条分段选择（健身房 / 在家 / 两者都有），在家时展开器械。
    private var planVenueCompactStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            BojiPlanChoiceBar(
                selection: Binding(
                    get: { planningProfile.venue.isEmpty ? "健身房" : planningProfile.venue },
                    set: { next in
                        planningProfile.venue = next
                        if next == "健身房" { homeWeekdays = [] }
                        if next == "在家" { homeWeekdays = selectedWeekdays }
                    }
                ),
                titles: ["健身房", "在家", "两者都有"]
            )
            if planningProfile.venue == "两者都有" {
                venueSplitSelector
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            if planningProfile.venue != "健身房" && !planningProfile.venue.isEmpty {
                B182EquipmentStickers(equipment: $planningProfile.equipment)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(.smooth(duration: 0.3), value: planningProfile.venue)
    }

    /// 经验：三档分段选择 + 一句说明 + 起始重量示例（原来是一根只有 3 档的滑杆，刻度还和说明对不上）。
    private var planExperienceCompactStep: some View {
        let levels = MemberProfile.standardExperiences
        let current = MemberProfile.normalizedExperience(planningProfile.experience)
        let index = levels.firstIndex(of: current) ?? 0
        let weight = store.effectiveWeightKilograms() ?? store.state.profile.weight
        let factor: [Double] = [0.5, 0.8, 1.2]
        let squat = max(20, (weight * factor[min(index, factor.count - 1)] / 2.5).rounded() * 2.5)
        let bench = max(15, (weight * factor[min(index, factor.count - 1)] * 0.75 / 2.5).rounded() * 2.5)
        return VStack(alignment: .leading, spacing: 12) {
            BojiPlanChoiceBar(
                selection: Binding(
                    get: { levels.contains(current) ? current : levels[0] },
                    set: { planningProfile.experience = $0 }
                ),
                titles: levels
            )
            Text(Self.experienceHints[levels[index]] ?? "")
                .font(BojiType.caption)
                .foregroundStyle(BojiColor.textSecondary)
                .contentTransition(.opacity)
            HStack(spacing: 10) {
                experienceExample("深蹲", kg: squat)
                experienceExample("卧推", kg: bench)
            }
            .animation(.snappy, value: index)
        }
    }

    // MARK: 第 1 问：目标（BUILD180：设置式分组列表，选中整行主题色淡底 + 勾选，不再用黑白大方块）

    // BUILD182 #17：一步一个能直接操作的图形，不再是一行行设置式列表。
    private var planGoalStep: some View {
        // v18：人形图卡片看不出含义、5 张卡第 5 张还被底栏挡住。改成原生分组列表：图标 + 名称 + 一句话，点一下就进下一屏。
        VStack(spacing: 0) {
            ForEach(Array(MemberProfile.standardGoals.enumerated()), id: \.element) { index, goal in
                let on = planningProfile.goal == goal
                Button {
                    BojiHaptics.selection()
                    planningProfile.goal = goal
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                        guard planStep == 0, planningProfile.goal == goal else { return }
                        goToPlanStep(1)
                    }
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: Self.goalSymbols[goal] ?? "figure.mixed.cardio")
                            .font(.system(size: 17, weight: .medium))
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(BojiColor.textPrimary)
                            .frame(width: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(goal)
                                .font(BojiType.headline)
                                .foregroundStyle(BojiColor.textPrimary)
                            Text(Self.goalHints[goal] ?? "")
                                .font(BojiType.caption)
                                .foregroundStyle(BojiColor.textSecondary)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: on ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 22))
                            .foregroundStyle(on ? BojiColor.textPrimary : BojiColor.textTertiary.opacity(0.6))
                            .contentTransition(.bojiReplace)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.bojiTap)
                .accessibilityAddTraits(on ? .isSelected : [])
                if index < MemberProfile.standardGoals.count - 1 {
                    Rectangle()
                        .fill(BojiColor.listDivider)
                        .frame(height: ListMetrics.hairline)
                        .padding(.leading, 58)
                }
            }
        }
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: BojiDS3.Radius.card, style: .continuous))
    }

    // MARK: 第 2 问：每周安排

    private var planScheduleStep: some View {
        VStack(alignment: .leading, spacing: 18) {
            BojiPlanChoiceBar(
                selection: $scheduleMode,
                options: [("cycle", "练几休几"), ("weekdays", "固定星期几")]
            )
            .bojiOnChange(of: scheduleMode) { _, newMode in
                if newMode == "cycle" {
                    planningProfile.daysPerWeek = max(1, min(7, Int((7.0 * Double(cycleTrainDays) / Double(max(1, cycleTrainDays + cycleRestDays))).rounded())))
                } else {
                    planningProfile.daysPerWeek = max(1, min(7, selectedWeekdays.count))
                }
            }

            if scheduleMode == "weekdays" {
                let count = max(1, selectedWeekdays.count)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("每周")
                        .font(.system(size: 17, weight: .medium)).foregroundStyle(BojiColor.textSecondary)
                    Text("\(count)")
                        .font(.system(size: 54, weight: .semibold, design: .rounded).monospacedDigit())
                        .contentTransition(.numericText())
                    Text("练").font(.system(size: 17, weight: .medium)).foregroundStyle(BojiColor.textSecondary)
                    Spacer()
                    Text("休息 \(7 - count) 天").font(.system(size: 15, weight: .medium)).foregroundStyle(BojiColor.textTertiary)
                        .contentTransition(.numericText())
                }
                .foregroundStyle(BojiColor.textPrimary)
                .animation(.snappy, value: count)
                planWeekdayCircles
                Text(count >= 6 ? "每周练 6 天以上，记得安排好睡眠和主动恢复。" : count <= 2 ? "每周 2 天也有效，AI 会把每次安排得更完整。" : "这个频率很适合大多数人，恢复和进步都兼顾。")
                    .font(.system(size: 13))
                    .foregroundStyle(BojiColor.textSecondary)
            } else {
                B182CycleRing(train: cycleTrainDays, rest: cycleRestDays)
                    .frame(maxWidth: .infinity)
                B180ListGroup {
                    let cycles: [(String, Int, Int)] = [("练 2 休 1", 2, 1), ("练 3 休 1", 3, 1), ("练 1 休 1", 1, 1), ("练 4 休 2", 4, 2)]
                    ForEach(Array(cycles.enumerated()), id: \.offset) { index, cycle in
                        planCycleCard(cycle.0, train: cycle.1, rest: cycle.2)
                        if index < cycles.count - 1 { B180ChoiceDivider(inset: 16) }
                    }
                }
                VStack(spacing: 8) {
                    planStepperRow("连续练", value: $cycleTrainDays, range: 1...6, unit: "天")
                        .bojiOnChange(of: cycleTrainDays) { _, newVal in
                            cycleGymDays = min(cycleGymDays, newVal)
                            planningProfile.daysPerWeek = max(1, min(7, Int((7.0 * Double(newVal) / Double(newVal + cycleRestDays)).rounded())))
                        }
                    planStepperRow("然后休息", value: $cycleRestDays, range: 1...3, unit: "天")
                        .bojiOnChange(of: cycleRestDays) { _, newVal in
                            planningProfile.daysPerWeek = max(1, min(7, Int((7.0 * Double(cycleTrainDays) / Double(cycleTrainDays + newVal)).rounded())))
                        }
                }
            }
        }
    }

    /// BUILD182 #17：七个圆形的周条，点一下 = 健身房（实心），再点 = 在家（下半填色），再点 = 休息。
    /// 「在家」的日子就是原来场地页里「两者都有」时的居家日（同一份 homeWeekdays），场地跟着自动对上。
    private var planWeekdayCircles: some View {
        B182WeekStrip(
            state: { day in
                guard selectedWeekdays.contains(day) else { return 0 }
                return homeWeekdays.contains(day) ? 2 : 1
            },
            onTap: { day in
                // v18：点一下就是「练 / 休」切换。原来藏着「点两下 = 在家」的第三态，没人会发现；
                // 哪几天在家改由下面「在哪练 → 两者都有」里明确分配。
                if selectedWeekdays.contains(day) {
                    guard selectedWeekdays.count > 1 else { return }
                    selectedWeekdays.remove(day)
                    homeWeekdays.remove(day)
                } else {
                    selectedWeekdays.insert(day)
                    if planningProfile.venue == "在家" { homeWeekdays.insert(day) }
                }
                planningProfile.daysPerWeek = max(1, selectedWeekdays.count)
            }
        )
    }

    /// 周条里标了「在家」的日子决定场地：全是在家 → 在家；有在家也有健身房 → 两者都有；没有在家 → 健身房。
    private func syncVenueWithWeekdays() {
        let homes = selectedWeekdays.intersection(homeWeekdays)
        if homes.isEmpty {
            if planningProfile.venue == "两者都有" { planningProfile.venue = "健身房" }
        } else if homes.count == selectedWeekdays.count {
            planningProfile.venue = "在家"
        } else {
            planningProfile.venue = "两者都有"
        }
    }

    private func planCycleCard(_ title: String, train: Int, rest: Int) -> some View {
        let on = cycleTrainDays == train && cycleRestDays == rest
        return B180ChoiceRow(symbol: nil, title: title, selected: on, highlightID: "b180-cycle", namespace: b180PlanNS, action: {
            cycleTrainDays = train
            cycleRestDays = rest
            cycleGymDays = max(0, min(train, train - (train > 1 ? 1 : 0)))
            planningProfile.daysPerWeek = max(1, min(7, Int((7.0 * Double(train) / Double(train + rest)).rounded())))
        }) {
            B180CycleBars(train: train, rest: rest, highlighted: on)
        }
    }

    // MARK: 第 3 问：场地

    private var planVenueStep: some View {
        // BUILD182 #17：两张大卡「健身房 / 在家」；「两者都有」不再单列——在上一步的周条里把某几天点成「在家」就自动是两者都有，
        // 「练几休几」模式下用下面的文字链接打开按天分配。
        let venues: [(String, String, String)] = [("健身房", "dumbbell", "杠铃、哑铃、绳索和固定器械都能用"),
                                                   ("在家", "house", "徒手或你家里有的小器械")]
        return VStack(spacing: 14) {
            HStack(spacing: 10) {
                ForEach(venues, id: \.0) { item in
                    let on = planningProfile.venue == item.0
                    Button {
                        BojiHaptics.selection()
                        planningProfile.venue = item.0
                        if item.0 == "健身房" { homeWeekdays = [] }
                        if item.0 == "在家" { homeWeekdays = selectedWeekdays }
                    } label: {
                        VStack(alignment: .leading, spacing: 0) {
                            Image(systemName: item.1)
                                .font(.system(size: 22, weight: .medium))
                                .foregroundStyle(on ? theme.accent : BojiColor.textSecondary)
                                .frame(height: 30, alignment: .leading)
                            Spacer(minLength: 16)
                            Text(item.0)
                                .font(.system(size: 17, weight: .bold))
                                .foregroundStyle(BojiColor.textPrimary)
                            Text(item.2)
                                .font(.system(size: 11))
                                .foregroundStyle(BojiColor.textSecondary)
                                .lineLimit(3)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.top, 3)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
                        .b180Card(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .strokeBorder(on ? theme.accent : Color.clear, lineWidth: 2)
                        }
                        .scaleEffect(on ? 1.02 : 1)
                        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    }
                    .buttonStyle(.bojiTap)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            Button {
                BojiHaptics.selection()
                planningProfile.venue = planningProfile.venue == "两者都有" ? "健身房" : "两者都有"
                if planningProfile.venue == "健身房" { homeWeekdays = [] }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: planningProfile.venue == "两者都有" ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(planningProfile.venue == "两者都有" ? theme.accent : BojiColor.textTertiary)
                    Text("两种都有，按天分配")
                        .foregroundStyle(BojiColor.textPrimary)
                }
                .font(.system(size: 15, weight: .semibold))
            }
            .buttonStyle(.bojiTap)
            .frame(maxWidth: .infinity, alignment: .leading)
            if planningProfile.venue == "两者都有" {
                venueSplitSelector
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            if planningProfile.venue != "健身房" {
                B182EquipmentStickers(equipment: $planningProfile.equipment)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(.smooth(duration: 0.3), value: planningProfile.venue)
    }

    // MARK: 第 4 问：经验（带等级刻度）

    /// BUILD182 #17：一根滑杆「刚开始 → 1 年 → 3 年+」，滑块上方实时显示对应的起始重量示例。
    private var planExperienceStep: some View {
        let levels = MemberProfile.standardExperiences
        let index = levels.firstIndex(of: MemberProfile.normalizedExperience(planningProfile.experience)) ?? 0
        let weight = store.effectiveWeightKilograms() ?? store.state.profile.weight
        let factor: [Double] = [0.5, 0.8, 1.2]
        let squat = max(20, (weight * factor[min(index, factor.count - 1)] / 2.5).rounded() * 2.5)
        let bench = max(15, (weight * factor[min(index, factor.count - 1)] * 0.75 / 2.5).rounded() * 2.5)
        return VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text(levels[index])
                    .font(.system(size: 34, weight: .heavy))
                    .foregroundStyle(BojiColor.textPrimary)
                    .contentTransition(.opacity)
                Text(Self.experienceHints[levels[index]] ?? "")
                    .font(.system(size: 15))
                    .foregroundStyle(BojiColor.textSecondary)
            }
            Slider(value: Binding(
                get: { Double(index) },
                set: { value in
                    let next = levels[max(0, min(levels.count - 1, Int(value.rounded())))]
                    if next != planningProfile.experience {
                        BojiHaptics.selection()
                        planningProfile.experience = next
                    }
                }
            ), in: 0...Double(levels.count - 1), step: 1)
            .tint(theme.accent)
            HStack {
                Text("刚开始").frame(maxWidth: .infinity, alignment: .leading)
                Text("1 年").frame(maxWidth: .infinity, alignment: .center)
                Text("3 年+").frame(maxWidth: .infinity, alignment: .trailing)
            }
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(BojiColor.textTertiary)
            HStack(spacing: 10) {
                experienceExample("深蹲", kg: squat)
                experienceExample("卧推", kg: bench)
            }
            .animation(.snappy, value: index)
        }
    }

    private func experienceExample(_ name: String, kg: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("起始 \(name) ≈")
                .font(.system(size: 13))
                .foregroundStyle(BojiColor.textSecondary)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(kg.formatted(.number.precision(.fractionLength(0...1))))
                    .font(.system(size: 28, weight: .semibold, design: .rounded).monospacedDigit())
                    .contentTransition(.numericText())
                Text("kg").font(.system(size: 13, weight: .medium)).foregroundStyle(BojiColor.textTertiary)
            }
            .foregroundStyle(BojiColor.textPrimary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .b180Card(RoundedRectangle(cornerRadius: 16, style: .continuous), interactive: false)
    }

    // MARK: 第 5 问：重点部位

    private var planFocusStep: some View {
        let parts = Set(planningProfile.focus
            .split(whereSeparator: { ["、", ",", "，", " ", "/"].contains($0) })
            .map(String.init)
            .filter { $0 != "全身均衡" && $0 != "全身" })
        return VStack(alignment: .leading, spacing: 14) {
            // BUILD182 #17：点人形上的部位就选上（和下面的标签是同一份数据），不选就是全身均衡。
            focusChipGrid(selection: $planningProfile.focus)
            // v18：人体图默认收起（占 280pt 高），想在图上点的再展开。
            Button {
                BojiHaptics.selection()
                withAnimation(.smooth(duration: 0.3)) { showFocusBodyPicker.toggle() }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "figure.arms.open")
                    Text(showFocusBodyPicker ? "收起人体图" : "在人体图上选")
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .rotationEffect(.degrees(showFocusBodyPicker ? 180 : 0))
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(BojiColor.textSecondary)
            }
            .buttonStyle(.bojiTap)
            if showFocusBodyPicker {
                B182FocusBodyPicker(selected: parts) { option in
                    var next = Self.focusOptions.filter { parts.contains($0) && $0 != "全身均衡" }
                    if let idx = next.firstIndex(of: option) { next.remove(at: idx) } else { next.append(option) }
                    planningProfile.focus = Self.focusOptions.filter { next.contains($0) }.joined(separator: "、")
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "figure.arms.open")
                    .font(.system(size: 15, weight: .medium))
                    .symbolRenderingMode(.hierarchical)
                Text(planningProfile.focus.isEmpty ? "全身均衡：推、拉、腿、核心都会安排到" : "将围绕「\(planningProfile.focus)」集中安排训练，不插入未选部位")
                    .font(.system(size: 13))
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
            }
            .foregroundStyle(BojiColor.textSecondary)
            .padding(.horizontal, 4)
            .animation(.easeInOut(duration: 0.2), value: planningProfile.focus)
        }
    }

    // MARK: 第 6 问：开始日期与长度

    private var planStartStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            // BUILD182 #17：横向日期条 + 快捷胶囊，其它日期点「选其它日期」。
            Text(ClubDates.label(planStartDate, format: "M月d日 EEEE"))
                .font(.system(size: 28, weight: .heavy))
                .foregroundStyle(BojiColor.textPrimary)
                .contentTransition(.numericText())
            HStack(spacing: 8) {
                planStartChip("明天", date: tomorrowDate)
                planStartChip("下周一", date: nextMondayDate)
                Spacer(minLength: 4)
                BojiPlanDayField(title: "选其它日期", date: $planStartDate, earliest: earliestPlanStart)
            }
            B182DateStrip(date: $planStartDate, earliest: earliestPlanStart)
                .bojiOnChange(of: planStartDate) { _, _ in BojiHaptics.selection() }
            if !replacesProfileWeek {
                VStack(alignment: .leading, spacing: 10) {
                    Text("排多久").font(.system(size: 13, weight: .semibold)).foregroundStyle(BojiColor.textSecondary)
                    BojiPlanChoiceBar(
                        selection: $planDays,
                        options: [(7, "先排 1 周"), (14, "2 周"), (28, "4 周")]
                    )
                }
            }
            HStack(spacing: 6) {
                Image(systemName: "scalemass").font(.caption)
                Text("按体重 \(weightLabel) 估算起始重量，要改请到「我的 → 体格资料与目标」")
                    .font(.caption)
            }
            .foregroundStyle(BojiColor.textTertiary)
        }
    }

    private func planStartChip(_ title: String, date: Date) -> some View {
        let target = max(date, earliestPlanStart)
        let on = ClubDates.key(planStartDate) == ClubDates.key(target)
        return Button {
            BojiHaptics.selection()
            planStartDate = target
        } label: {
            Text(title)
                .font(.system(size: 15, weight: on ? .bold : .semibold))
                .foregroundStyle(on ? theme.onAccent : BojiColor.textPrimary)
                .padding(.horizontal, 14)
                .frame(height: 34)
                .background(on ? theme.accent : Color.primary.opacity(0.06), in: Capsule())
        }
        .buttonStyle(.bojiTap)
    }

    private func planStartChoice(_ title: String, date: Date) -> some View {
        let target = max(date, earliestPlanStart)
        let on = ClubDates.key(planStartDate) == ClubDates.key(target)
        return B180ChoiceRow(symbol: title == "明天" ? "sunrise" : "calendar", title: title,
                             detail: ClubDates.label(target, format: "M月d日 EEEE"),
                             selected: on, highlightID: "b180-start", namespace: b180PlanNS) {
            planStartDate = target
        }
    }

    // MARK: 最后：总览

    /// v18.2：底部摘要栏收起时的一行：目标 · 每周 · 场地 · 经验 · 重点 · 开始。
    private var dockSummaryLine: String {
        let focus = planningProfile.focus.isEmpty ? "全身" : planningProfile.focus
        return [
            planningProfile.goal,
            scheduleSummaryBrief,
            planningProfile.venue,
            planningProfile.experience,
            focus,
            ClubDates.label(planStartDate, format: "M/d") + " 起"
        ].filter { !$0.isEmpty }.joined(separator: "  ")
    }

    /// v18.2：原来的确认页内容，放进底部摘要栏的展开态。点任何一行收起并跳到那一问。
    private var planSummaryDockContent: some View {
        let focus = planningProfile.focus.isEmpty ? "全身均衡" : planningProfile.focus
        let rows: [(String, String, Int)] = [
            ("目标", planningProfile.goal, 0),
            ("每周", scheduleSummaryBrief, 1),
            ("场地", planningProfile.venue, 1),
            ("经验", planningProfile.experience, 1),
            ("重点", focus, 2),
            ("开始", ClubDates.label(planStartDate, format: "M月d日") + "  \(planLengthDays / 7) 周", 2)
        ]
        return VStack(alignment: .leading, spacing: 14) {
            if quickPathActive {
                Text("已按你的档案填好，可以直接生成；想改哪项点哪项")
                    .font(BojiType.caption)
                    .foregroundStyle(BojiColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("\(planLengthDays / 7) 周  共 \(trainingDayCount) 练")
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(BojiColor.textSecondary)
                B182PlanGridPreview(pattern: planDayPattern, startDate: planStartDate)
            }
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    Button {
                        BojiHaptics.selection()
                        quickPathActive = false
                        withAnimation(BojiDS3.Motion.spring(false)) { summaryExpanded = false }
                        goToPlanStep(row.2)
                    } label: {
                        HStack {
                            Text(row.0).font(.system(size: 15)).foregroundStyle(BojiColor.textSecondary)
                            Spacer(minLength: 12)
                            Text(row.1).font(.system(size: 15, weight: .semibold)).foregroundStyle(BojiColor.textPrimary).lineLimit(1)
                            Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(BojiColor.textTertiary)
                        }
                        .frame(minHeight: 42)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.bojiTap)
                    if index < rows.count - 1 {
                        Rectangle().fill(BojiColor.listDivider).frame(height: ListMetrics.hairline)
                    }
                }
            }
        }
    }

    private var planSummaryDock: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                BojiHaptics.selection()
                withAnimation(BojiDS3.Motion.spring(false)) { summaryExpanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(BojiColor.textSecondary)
                    Text(summaryExpanded ? "将为你生成" : dockSummaryLine)
                        .font(.system(size: 13, weight: summaryExpanded ? .semibold : .medium))
                        .foregroundStyle(summaryExpanded ? BojiColor.textPrimary : BojiColor.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .contentTransition(.opacity)
                    Spacer(minLength: 6)
                    Image(systemName: "chevron.up")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(BojiColor.textTertiary)
                        .rotationEffect(.degrees(summaryExpanded ? 180 : 0))
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(summaryExpanded ? "收起摘要" : "展开摘要：\(dockSummaryLine)")

            if summaryExpanded {
                ScrollView {
                    planSummaryDockContent
                        .padding(.horizontal, 16)
                        .padding(.bottom, 14)
                }
                .bojiScrollBounce()
                .frame(maxHeight: 360)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: BojiDS3.Radius.media, style: .continuous))
    }

    // MARK: 底部操作条

    private var planWizardBar: some View {
        let generatesNow = planStep >= wizardLast || summaryExpanded
        return VStack(spacing: 10) {
            planSummaryDock
            HStack(spacing: 12) {
                if planStep > 0 {
                    Button {
                        withAnimation(BojiDS3.Motion.spring(false)) { summaryExpanded = false }
                        goToPlanStep(planStep - 1)
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                            .frame(width: 52, height: 52)
                            .b180Control(Circle())
                    }
                    .buttonStyle(.bojiTap)
                    .accessibilityLabel("上一步")
                    .transition(.scale.combined(with: .opacity))
                }
                Button {
                    if generatesNow {
                        returnToReviewAfterEdit = false
                        summaryExpanded = false
                        submit()
                    } else {
                        goToPlanStep(planStep + 1)
                    }
                } label: {
                    HStack(spacing: 8) {
                        Text(generatesNow ? "生成计划" : "下一步")
                        Image(systemName: generatesNow ? "sparkles" : "arrow.right")
                            .contentTransition(.bojiReplace)
                    }
                }
                .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .large, fillsWidth: true))
                .disabled(isBusy && !reconfiguring)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background {
            Rectangle().fill(.ultraThinMaterial)
                .overlay(alignment: .top) { Rectangle().fill(BojiColor.listDivider).frame(height: 0.5) }
                .ignoresSafeArea(edges: .bottom)
        }
        .animation(.snappy(duration: 0.25), value: planStep > 0)
        .animation(.snappy(duration: 0.25), value: generatesNow)
    }

    private static let goalHints: [String: String] = [
        "增肌塑形": "长肌肉、练出形状，体重可以慢慢涨",
        "减脂瘦身": "以掉脂肪为主，同时尽量保住肌肉",
        "紧致线条": "体重变化不大，让身体更紧、线条更清楚",
        "提升力量": "让主要动作能举得更重",
        "养成运动习惯": "先固定节奏、不受伤，难度循序渐进"
    ]
    private static let goalSymbols: [String: String] = [
        "增肌塑形": "figure.strengthtraining.traditional", "减脂瘦身": "flame.fill", "紧致线条": "figure.cooldown",
        "提升力量": "scalemass.fill", "养成运动习惯": "calendar.badge.checkmark"
    ]
    private static let experienceHints: [String: String] = [
        "新手": "没系统练过，或停练超过 3 个月",
        "有基础": "规律练了 3 个月到 1 年，基本动作都会",
        "进阶": "练了 1 年以上，熟悉大重量和分化训练"
    ]
    private static let experienceSymbols: [String: String] = ["新手": "leaf.fill", "有基础": "chart.bar.fill", "进阶": "bolt.fill"]

    /// 拼成一个 AttributedString（多个 Text 用 + 连接会让编译器类型推断超时）。
    private func planSummarySentence(focus: String) -> AttributedString {
        let parts: [(String, Bool)] = [
            ("从 ", false), (ClubDates.label(planStartDate, format: "M月d日"), true), (" 开始的 ", false),
            ("\(planLengthDays / 7) 周计划", true), ("，", false), (scheduleSummaryBrief, true),
            ("，在", false), (planningProfile.venue, true), ("，以", false), (planningProfile.goal, true),
            ("为目标，重点 ", false), (focus, true), ("。", false)
        ]
        var result = AttributedString()
        for (text, strong) in parts {
            var piece = AttributedString(text)
            if strong { piece.font = Font.system(size: 22, weight: .bold) } else { piece.foregroundColor = BojiColor.textSecondary }
            result += piece
        }
        return result
    }

    /// 顶部一句话复述：将为你生成什么。
    private var planSummaryHero: some View {
        let focus = planningProfile.focus.isEmpty ? "全身均衡" : planningProfile.focus
        return VStack(alignment: .leading, spacing: 10) {
            Text("AI 将为你排")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(BojiColor.textTertiary)
            Text(planSummarySentence(focus: focus))
                .font(.system(size: 22))
                .foregroundStyle(BojiColor.textPrimary)
                .lineSpacing(5)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .animation(.easeInOut(duration: 0.2), value: planningProfile.goal)
    }

    private func planQuestion<Content: View>(_ number: Int, _ title: String, hint: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("\(number)")
                    .font(.system(size: 13, weight: .heavy, design: .rounded))
                    .foregroundStyle(BojiColor.invertedInk)
                    .frame(width: 24, height: 24)
                    .background(BojiColor.textPrimary, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 22, weight: .bold)).foregroundStyle(BojiColor.textPrimary)
                    Text(hint).font(.system(size: 13)).foregroundStyle(BojiColor.textSecondary)
                }
            }
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func planOptionRow(title: String, detail: String, symbol: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            BojiHaptics.selection(); action()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(selected ? BojiColor.invertedInk : BojiColor.textPrimary)
                    .frame(width: 34, height: 34)
                    .background(selected ? Color.white.opacity(0.18) : BojiColor.subtleSurface, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 17, weight: .semibold))
                    if !detail.isEmpty {
                        Text(detail).font(.system(size: 13)).opacity(selected ? 0.8 : 1)
                            .foregroundStyle(selected ? BojiColor.invertedInk : BojiColor.textSecondary)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22))
                    .foregroundStyle(selected ? BojiColor.invertedInk : BojiColor.textTertiary)
            }
            .foregroundStyle(selected ? BojiColor.invertedInk : BojiColor.textPrimary)
            .padding(.horizontal, 14).padding(.vertical, 12)
            .background(selected ? BojiColor.inkPrimary : BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(BojiPressableButtonStyle(scale: 0.98))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func planTile(title: String, detail: String, symbol: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            BojiHaptics.selection(); action()
        } label: {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 17, weight: .semibold))
                Text(title).font(.system(size: 15, weight: .bold))
                Text(detail).font(.system(size: 11)).opacity(0.75).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(selected ? BojiColor.invertedInk : BojiColor.textPrimary)
            .frame(maxWidth: .infinity).frame(height: 96)
            .background(selected ? BojiColor.inkPrimary : BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(BojiPressableButtonStyle(scale: 0.97))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func planStepperRow(_ title: String, value: Binding<Int>, range: ClosedRange<Int>, unit: String) -> some View {
        HStack {
            Text(title).font(.system(size: 15)).foregroundStyle(BojiColor.textSecondary)
            Text("\(value.wrappedValue) \(unit)").font(.system(size: 17, weight: .bold).monospacedDigit()).foregroundStyle(BojiColor.textPrimary)
            Spacer()
            Stepper(title, value: value, in: range).labelsHidden()
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var planLengthDays: Int { replacesProfileWeek ? 7 : planDays }

    /// BUILD182 #17：从开始日起每一天是练（1）/ 在家练（2）/ 休息（0），只用于预览格子（真正的排期由 AI 和提交逻辑决定）。
    private var planDayPattern: [Int] {
        let days = min(28, max(7, planLengthDays))
        let cal = ClubDates.calendar
        let start = cal.startOfDay(for: planStartDate)
        return (0..<days).map { offset in
            if scheduleMode == "weekdays" {
                guard let day = cal.date(byAdding: .day, value: offset, to: start) else { return 0 }
                let weekday = (cal.component(.weekday, from: day) + 5) % 7 + 1
                guard selectedWeekdays.contains(weekday) else { return 0 }
                if planningProfile.venue == "在家" { return 2 }
                return planningProfile.venue == "两者都有" && homeWeekdays.contains(weekday) ? 2 : 1
            } else {
                let cycle = max(1, cycleTrainDays + cycleRestDays)
                let position = offset % cycle
                guard position < cycleTrainDays else { return 0 }
                if planningProfile.venue == "在家" { return 2 }
                return planningProfile.venue == "两者都有" && position >= cycleGymDays ? 2 : 1
            }
        }
    }

    private var trainingDayCount: Int { planDayPattern.filter { $0 > 0 }.count }

    /// 粗略估算：计划天数 × 每周训练天数 ÷ 7。只用于摘要，不代表实际排期。
    private var planSessionEstimate: Int {
        Int((Double(planLengthDays) / 7 * Double(planningProfile.daysPerWeek)).rounded())
    }

    private var planSummaryText: String {
        "\(planLengthDays) 天  每周 \(planningProfile.daysPerWeek) 练  约 \(planSessionEstimate) 次训练"
    }

    private var tomorrowDate: Date {
        ClubDates.calendar.date(byAdding: .day, value: 1, to: Date()) ?? Date()
    }

    private var nextMondayDate: Date {
        ClubDates.calendar.nextDate(after: Date(), matching: DateComponents(weekday: 2), matchingPolicy: .nextTime) ?? Date()
    }

    private var planBottomBar: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(planSummaryText)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                Text("生成后可逐天调整，确认前不会改动日历")
                    .font(.caption2)
                    .foregroundStyle(BojiColor.textSecondary)
            }
            Spacer(minLength: 8)
            Button { submit() } label: {
                Label("生成计划", systemImage: "arrow.right").font(.system(size: 17, weight: .bold))
            }
            .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .large))
            .disabled(isBusy && !reconfiguring)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private func planCard<Content: View>(_ title: String, @ViewBuilder content: @escaping () -> Content) -> some View {
        BojiGlassCard {
            Text(title)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(BojiColor.textSecondary)
            content()
        }
    }

    private func planLabel(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(BojiColor.textTertiary)
            .padding(.top, 2)
    }

    private static let focusOptions = ["全身均衡", "胸", "背", "肩", "臀腿", "手臂", "核心"]

    private func focusChipGrid(selection: Binding<String>) -> some View {
        let currentParts = selection.wrappedValue
            .split(whereSeparator: { ["、", ",", "，", " ", "/"].contains($0) })
            .map(String.init)
            .filter { !$0.isEmpty }
        let isBalanced = currentParts.isEmpty || currentParts.contains("全身均衡") || currentParts.contains("全身")

        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 78), spacing: 8)], alignment: .leading, spacing: 8) {
            ForEach(Self.focusOptions, id: \.self) { option in
                let isSelected = option == "全身均衡" ? isBalanced : currentParts.contains(option)
                Button {
                    BojiHaptics.selection()
                    if option == "全身均衡" {
                        selection.wrappedValue = ""
                    } else {
                        var next = currentParts.filter { $0 != "全身均衡" && $0 != "全身" }
                        if let idx = next.firstIndex(of: option) {
                            next.remove(at: idx)
                        } else {
                            next.append(option)
                        }
                        selection.wrappedValue = next.joined(separator: "、")
                    }
                } label: {
                    // BUILD180：选中为主题色淡底 + 描边 + 小勾，不再黑底白字。
                    HStack(spacing: 4) {
                        if isSelected {
                            Image(systemName: "checkmark").font(.system(size: 11, weight: .bold))
                                .transition(.scale.combined(with: .opacity))
                        }
                        Text(option).font(.system(size: 15, weight: isSelected ? .semibold : .regular))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .foregroundStyle(isSelected ? BojiColor.brandAccent : BojiColor.textPrimary)
                    .background(isSelected ? BojiColor.brandAccent.opacity(0.12) : Color(uiColor: .tertiarySystemFill), in: Capsule())
                    .overlay(Capsule().strokeBorder(isSelected ? BojiColor.brandAccent.opacity(0.5) : Color.clear, lineWidth: 1))
                    .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isSelected)
                }
                .buttonStyle(.bojiTap)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    private func planChipGrid(_ options: [String], selection: Binding<String>) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 8)], alignment: .leading, spacing: 8) {
            ForEach(options, id: \.self) { option in
                let on = selection.wrappedValue == option
                Button {
                    selection.wrappedValue = option
                    BojiHaptics.selection()
                } label: {
                    Text(option)
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .foregroundStyle(on ? BojiColor.invertedInk : BojiColor.textPrimary)
                        .background(on ? BojiColor.inkPrimary : BojiColor.inputSurface, in: Capsule())
                }
                .buttonStyle(.bojiTap)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    private func planQuickDateChip(_ title: String, date: Date) -> some View {
        Button {
            planStartDate = max(date, earliestPlanStart)
            BojiHaptics.selection()
        } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .foregroundStyle(BojiColor.textPrimary)
                .background(BojiColor.inputSurface, in: Capsule())
        }
        .buttonStyle(.bojiTap)
    }

    private var weekdayToggleRow: some View {
        let labels = [(1, "一"), (2, "二"), (3, "三"), (4, "四"), (5, "五"), (6, "六"), (7, "日")]
        return ForEach(labels, id: \.0) { day, text in
            let on = selectedWeekdays.contains(day)
            Button {
                BojiHaptics.selection()
                if on {
                    if selectedWeekdays.count > 1 {
                        selectedWeekdays.remove(day)
                        homeWeekdays.remove(day)
                    }
                } else {
                    selectedWeekdays.insert(day)
                }
                planningProfile.daysPerWeek = max(1, selectedWeekdays.count)
            } label: {
                Text(text)
                    .font(.subheadline.weight(.bold))
                    .frame(maxWidth: .infinity, minHeight: 38)
                    .foregroundStyle(on ? BojiColor.invertedInk : BojiColor.textSecondary)
                    .background(on ? BojiColor.inkPrimary : BojiColor.inputSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.bojiTap)
        }
    }

    private func cyclePresetChip(_ title: String, train: Int, rest: Int) -> some View {
        let on = cycleTrainDays == train && cycleRestDays == rest
        return Button {
            BojiHaptics.selection()
            cycleTrainDays = train
            cycleRestDays = rest
            cycleGymDays = max(0, min(train, train - (train > 1 ? 1 : 0)))
            planningProfile.daysPerWeek = max(1, min(7, Int((7.0 * Double(train) / Double(train + rest)).rounded())))
        } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .foregroundStyle(on ? BojiColor.invertedInk : BojiColor.textPrimary)
                .background(on ? BojiColor.inkPrimary : BojiColor.inputSurface, in: Capsule())
        }
        .buttonStyle(.bojiTap)
    }

    private var venueSplitSelector: some View {
        let weekdayNames = [1: "周一", 2: "周二", 3: "周三", 4: "周四", 5: "周五", 6: "周六", 7: "周日"]
        return VStack(alignment: .leading, spacing: 8) {
            if scheduleMode == "weekdays" {
                let sorted = selectedWeekdays.sorted()
                let homeCount = sorted.filter { homeWeekdays.contains($0) }.count
                let gymCount = sorted.count - homeCount
                HStack {
                    Text("分配各日场地（点击切换）")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BojiColor.textSecondary)
                    Spacer()
                    Text("健身房 \(gymCount) 天  在家 \(homeCount) 天")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(BojiColor.textSecondary)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 94), spacing: 8)], alignment: .leading, spacing: 8) {
                    ForEach(sorted, id: \.self) { day in
                        let isHome = homeWeekdays.contains(day)
                        Button {
                            BojiHaptics.selection()
                            if isHome { homeWeekdays.remove(day) } else { homeWeekdays.insert(day) }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: isHome ? "house.fill" : "dumbbell.fill")
                                    .font(.system(size: 11, weight: .semibold))
                                Text("\(weekdayNames[day] ?? "")  \(isHome ? "在家" : "健身房")")
                                    .font(.caption2.weight(.semibold))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .foregroundStyle(isHome ? BojiColor.invertedInk : BojiColor.textPrimary)
                            .bojiModeGlassChip(selected: isHome)
                        }
                        .buttonStyle(.bojiTap)
                    }
                }
            } else {
                let homeInCycle = max(0, cycleTrainDays - cycleGymDays)
                HStack {
                    Text("每轮场地分配")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BojiColor.textSecondary)
                    Spacer()
                    Text("健身房 \(cycleGymDays) 天  在家 \(homeInCycle) 天")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(BojiColor.textSecondary)
                }
                HStack {
                    Text("每轮健身房天数")
                        .font(.subheadline)
                        .foregroundStyle(BojiColor.textPrimary)
                    Spacer()
                    Stepper("健身房天数", value: $cycleGymDays, in: 0...cycleTrainDays)
                        .labelsHidden()
                }
            }
        }
        .padding(12)
        .background(BojiColor.subtleSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - 等待状态（三步呼吸进度）

    /// BUILD184 #5：`paused == true` 是「等网络 / 等服务」的暂停样式：
    /// 计划格子停住变灰 +「网络恢复后自动继续」+「现在重试」。
    private func waitingView(paused: Bool) -> some View {
        let isServiceWait = job?.status == "waiting_service"
        let steps = [
            ("提交你的目标与场地", "\(planningProfile.goal)  \(scheduleSummaryBrief)  \(planningProfile.venue)"),
            ("排队等待 AI", paused ? (isServiceWait ? "服务端响应较慢，可随时点下方立即重试" : "网络恢复后自动继续，资料已保留") : "高峰时可能需要多等一会儿，资料已保留"),
            ("编排动作、组数与恢复节奏", "从动作库匹配器械，平衡每周负荷")
        ]
        return ZStack {
            BojiBrandMosaicStage(mode: .ai, appeared: true, paused: paused)
                .ignoresSafeArea()

            VStack(spacing: 20) {
                Spacer()
                if ai.requiresRoutingConsent { AIRoutingConsentView() }

                let stage = PlanWaitStage.from(status: job?.status)
                VStack(spacing: 18) {
                    HStack(spacing: 6) {
                        Image(systemName: paused ? "pause.circle.fill" : "sparkles")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(paused ? BojiColor.textTertiary : BojiColor.logoRibbon)
                        Text(paused ? "等待恢复连接" : "AI 周期编排中")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .bojiControlGlass(in: Capsule())

                    // 计划格子从第一周开始逐格点亮，浮在原生液态玻璃卡上折射底层 AI 像素光阵
                    B182PlanGridPreview(pattern: planDayPattern, filled: waitingFill)
                        .saturation(paused ? 0 : 1)
                        .opacity(paused ? 0.55 : 1)
                        .animation(.bojiFluid, value: paused)
                        .padding(16)
                        .bojiNativeGlassCard(radius: 22, lightTint: 0.54, darkTint: 0.34)
                        .task(id: paused) {
                            guard !paused else { return }
                            let total = max(1, planDayPattern.count)
                            while !Task.isCancelled {
                                try? await Task.sleep(for: .milliseconds(140))
                                waitingFill = waitingFill >= total ? 0 : waitingFill + 1
                            }
                        }

                    VStack(spacing: 6) {
                        Text(paused ? (isServiceWait ? "AI 排队或响应超时" : "网络恢复后自动继续") : "正在排计划")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(BojiColor.textPrimary)
                            .contentTransition(.opacity)
                        Text(paused ? pausedMessage : waitingMessage)
                            .font(.caption)
                            .foregroundStyle(BojiColor.textSecondary)
                            .multilineTextAlignment(.center)
                            .contentTransition(.opacity)
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(Array(steps.enumerated()), id: \.offset) { idx, item in
                            let active = idx == stage
                            let done = idx < stage
                            HStack(spacing: 10) {
                                ZStack {
                                    if done {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(BojiColor.emerald)
                                            .transition(.scale.combined(with: .opacity))
                                    } else if active && paused {
                                        Image(systemName: "pause.circle.fill")
                                            .foregroundStyle(BojiColor.textTertiary)
                                    } else if active {
                                        ProgressView().controlSize(.mini)
                                    } else {
                                        Image(systemName: "circle")
                                            .foregroundStyle(BojiColor.textTertiary)
                                    }
                                }
                                .font(.system(size: 15, weight: .semibold))
                                .frame(width: 18, height: 18)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.0)
                                        .font(.subheadline.weight(active ? .bold : .medium))
                                        .foregroundStyle(active || done ? BojiColor.textPrimary : BojiColor.textSecondary)
                                    if active {
                                        Text(item.1)
                                            .font(.caption2)
                                            .foregroundStyle(BojiColor.textSecondary)
                                            .transition(.opacity)
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .bojiNativeGlassCard(radius: 22, lightTint: 0.56, darkTint: 0.36)
                    .animation(.bojiFluid, value: stage)
                }

                Spacer()
                VStack(spacing: 10) {
                    if paused, let job {
                        Button {
                            BojiHaptics.tick()
                            retryOriginal(job)
                        } label: {
                            Text("现在重试")
                        }
                        .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .regular, fillsWidth: true))
                    }
                    Button {
                        if let jobID { onDeferred?(jobID) }
                        dismiss()
                    } label: {
                        Text(paused ? "先关掉，恢复后在训练页查看" : "后台生成，稍后在训练页查看")
                    }
                    .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .regular, fillsWidth: true))
                }
                .padding(.bottom, 12)
            }
            .padding(.horizontal, 18)
        }
    }

    private var pausedMessage: String {
        if job?.status == "waiting_service" { return "暂时无法获取 AI 的进度。可以立即重新查询，原任务和设置已保留。" }
        return "系统暂时无法联网。连接恢复后会继续查询进度，你的设置已保留。"
    }

    /// 设置页顶部的一行提示（失败原因 / 原任务仍在生成）。
    private func setupNoticeStrip(icon: String, tint: Color, text: String, action: (title: String, run: () -> Void)) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint)
            Text(text)
                .font(.footnote)
                .foregroundStyle(BojiColor.textPrimary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action.title) {
                BojiHaptics.tick()
                action.run()
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(tint)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private var failureReason: String {
        let friendly = AIVisibleError.message(code: job?.errorCode, fallback: job?.error)
        return friendly ?? "AI 排课暂时没能完成，你的配置都已保留，点重试就能重新生成。"
    }

    /// 「用原来的设置重试」：已放弃的任务按当前（即原来恢复出来的）设置重新提交，其它直接重试原任务。
    private func retryOriginal(_ job: AILocalJob) {
        guard ai.routingConsentGranted else { featureAuthorization = .cloudAI; return }
        error = nil
        reconfiguring = false
        if job.status == "discarded" { submit() } else { ai.retry(job.id, manual: true); ai.resume() }
    }

    private var scheduleSummaryBrief: String {
        if scheduleMode == "cycle" {
            return "练\(cycleTrainDays)休\(cycleRestDays)循环"
        }
        let map = [1: "一", 2: "二", 3: "三", 4: "四", 5: "五", 6: "六", 7: "日"]
        let text = selectedWeekdays.sorted().compactMap { map[$0] }.joined(separator: "/")
        return "每周\(selectedWeekdays.count)练（周\(text)）"
    }

    private var waitingMessage: String {
        if job?.errorCode == "invalid_output" {
            return "AI 已返回方案，但格式未符合要求，正在重新生成；你的资料已保留。"
        }
        if job?.status == "retrying" { return "正在重新查询生成进度，你的设置已保留。" }
        if job?.status == "pending" { return "任务等待处理，输入已经保留。" }
        return "正在等待 AI 返回完整方案。"
    }

    // MARK: - 预览状态（排课思路卡 + 真实动作图 + 场地微标）

    private func previewContent(_ result: AIResult) -> some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                resultConditionsLine
                planSummary(result)
                // #6：AI 生成计划的预览页也要有模型署名（原来只有附带「安排说明」时卡片里才有）。
                if !(result.explanation?.version == 1) {
                    BojiAIJobModelBadge(jobID: jobID)
                }

                if let explanation = result.explanation, explanation.version == 1 {
                    PlanExplanationCard(explanation: explanation, notice: explanationNotice, jobID: jobID).id(jobID ?? "preview")
                } else {
                    coachRationaleCard(result)
                }

                calendarPlanPreview
            }
            .padding(16)
            .padding(.bottom, 16)
        }
        .background(Color.appBackground.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 10) {
                if !alreadyApplied && !sessions.isEmpty {
                    Button {
                        BojiHaptics.selection()
                        showAIChatAdjust = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 15, weight: .semibold))
                            Text("AI 调整")
                                .font(.subheadline.weight(.semibold))
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 54)
                        .foregroundStyle(BojiColor.textPrimary)
                        .bojiControlGlass(in: Capsule(), interactive: true)
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.bojiTap)
                    .accessibilityIdentifier("ai-plan-chat-adjust")
                }

                Button {
                    if alreadyApplied { finish() } else { requestApply() }
                } label: {
                    Text(alreadyApplied ? "完成，返回训练页" : "保存到训练日历")
                }
                .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .large, fillsWidth: true))
                .disabled(applying || sessions.isEmpty)
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 8)
            .background {
                Rectangle().fill(.ultraThinMaterial)
                    .overlay(alignment: .top) { Rectangle().fill(BojiColor.listDivider).frame(height: 0.5) }
                    .ignoresSafeArea(edges: .bottom)
            }
        }
    }

    private func coachRationaleCard(_ result: AIResult) -> some View {
        let focusText = planningProfile.focus.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "全身均衡发展" : "重点强化\(planningProfile.focus)"
        let venueText: String = {
            if planningProfile.venue == "两者都有" {
                if scheduleMode == "weekdays" {
                    let h = selectedWeekdays.intersection(homeWeekdays).count
                    let g = max(0, selectedWeekdays.count - h)
                    return "健身房 \(g) 天 + 在家 \(h) 天自动区分器械动作"
                } else {
                    return "每轮健身房 \(cycleGymDays) 天 + 在家 \(max(0, cycleTrainDays - cycleGymDays)) 天"
                }
            }
            return "全部动作匹配「\(planningProfile.venue)」可用器械"
        }()
        return BojiGlassCard(radius: 20, padding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 7) {
                    Image(systemName: "text.quote")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(BojiColor.inkPrimary)
                    Text("为什么这样为你排课")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(BojiColor.textPrimary)
                }
                VStack(alignment: .leading, spacing: 7) {
                    rationaleBullet("目标与分化", "围绕「\(planningProfile.goal)」与\(focusText)，将 \(sessions.count) 次训练错开肌群负荷，避免连续疲劳。")
                    rationaleBullet("节奏与恢复", "按\(scheduleSummaryBrief)排班，保证主力肌群有 48–72 小时超量恢复窗口。")
                    rationaleBullet("场地适配", venueText)
                }
            }
        }
    }

    private func rationaleBullet(_ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Circle()
                .fill(BojiColor.inkPrimary.opacity(0.6))
                .frame(width: 5, height: 5)
                .padding(.top, 6)
            Text("\(title)：\(detail)")
                .font(.caption)
                .foregroundStyle(BojiColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func planSummary(_ result: AIResult) -> some View {
        BojiGlassCard(radius: 22, padding: 16) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label(isLocalFallbackPlan ? "动作库极速排课" : "AI 方案已就绪", systemImage: "checkmark.seal.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BojiColor.emerald)
                    Spacer()
                    Text(scheduleSummaryBrief)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(BojiColor.textSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(BojiColor.subtleSurface, in: Capsule())
                }
                Text(PlanDisplayCopy.heading(result.title ?? "", fallback: "你的训练方案"))
                    .font(.title3.weight(.bold))
                    .foregroundStyle(BojiColor.textPrimary)

                HStack(spacing: 10) {
                    summaryMetric("训练日", "\(sessions.count)", "天")
                    summaryMetric("计划动作", "\(sessions.reduce(0) { $0 + $1.exercises.count })", "项")
                    summaryMetric("起始日", ClubDates.label(planStartDate, format: "M.dd"), "")
                }
            }
        }
    }

    private var firstTrainingDateLabel: String {
        let first = sessions.compactMap { ClubDates.date(fromKey: $0.date) }.min()
        return first.map { ClubDates.label($0, format: "M.dd") } ?? "—"
    }

    private var explanationNotice: String? {
        let changed = !PlanExplanationRules.sameStructure(job?.result?.sessions ?? [], sessions)
        let notice = PlanExplanationRules.notice(profileChanged: PlanExplanationRules.profileDiffers(job?.request.payload["profile"], from: store.state.profile, weightReference: job?.request.payload["weight_reference"]), planChanged: changed)
        let source = PlanWeightReference.description(job?.request.payload["weight_reference"])
        let values = [source, notice].compactMap { $0 }
        return values.isEmpty ? nil : values.joined(separator: "\n")
    }

    private func summaryMetric(_ label: String, _ value: String, _ unit: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption2).foregroundStyle(BojiColor.textSecondary)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value).font(.system(size: 17, weight: .bold, design: .rounded).monospacedDigit()).foregroundStyle(BojiColor.textPrimary)
                if !unit.isEmpty { Text(unit).font(.caption2).foregroundStyle(BojiColor.textSecondary) }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BojiColor.subtleSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    /// v11 #10：日历式 AI 计划预览——7 天展示紧凑周条，14/28 天展示紧凑月网格，点击日期即可查看当日安排与动作，不再拉长页。
    @ViewBuilder
    private var calendarPlanPreview: some View {
        let cal = ClubDates.calendar
        let sessionByDate: [String: (index: Int, session: AIPlanSession)] = Dictionary(
            sessions.enumerated().map { ($0.element.date, ($0.offset, $0.element)) },
            uniquingKeysWith: { first, _ in first }
        )
        let sortedSessionDates = sessions.map(\.date).sorted()
        let startDay: Date = {
            if let first = sortedSessionDates.first.flatMap(ClubDates.date(fromKey:)) {
                return min(cal.startOfDay(for: planStartDate), cal.startOfDay(for: first))
            }
            return cal.startOfDay(for: planStartDate)
        }()
        let endDay: Date = {
            let minSpanEnd = cal.date(byAdding: .day, value: max(6, (replacesProfileWeek ? 7 : planDays) - 1), to: startDay) ?? startDay
            if let last = sortedSessionDates.last.flatMap(ClubDates.date(fromKey:)) {
                return max(minSpanEnd, cal.startOfDay(for: last))
            }
            return minSpanEnd
        }()
        let spanDays = max(1, (cal.dateComponents([.day], from: startDay, to: endDay).day ?? 6) + 1)
        let startKey = ClubDates.key(startDay)
        let endKey = ClubDates.key(endDay)
        let activeKey: String = {
            if !selectedPreviewDateKey.isEmpty, selectedPreviewDateKey >= startKey, selectedPreviewDateKey <= endKey {
                return selectedPreviewDateKey
            }
            return sortedSessionDates.first ?? startKey
        }()
        let isCompactWeek = spanDays <= 7

        VStack(alignment: .leading, spacing: 14) {
            BojiCard(padding: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("训练日历")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(BojiColor.textPrimary)
                            Text("\(ClubDates.label(startDay, format: "M月d日")) – \(ClubDates.label(endDay, format: "M月d日"))  点日期查看安排")
                                .font(.caption)
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                        Spacer()
                        HStack(spacing: 5) {
                            Circle().fill(BojiSemantic.success).frame(width: 6, height: 6)
                            Text("训练日 \(sessions.count) 天")
                                .font(.caption2.weight(.medium).monospacedDigit())
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                    }

                    if isCompactWeek {
                        let days: [Date] = (0..<spanDays).compactMap { cal.date(byAdding: .day, value: $0, to: startDay) }
                        HStack(spacing: 6) {
                            ForEach(days, id: \.self) { d in
                                let key = ClubDates.key(d)
                                let hasSession = sessionByDate[key] != nil
                                let isSelected = key == activeKey
                                Button {
                                    BojiHaptics.selection()
                                    withAnimation(.snappy(duration: 0.22)) { selectedPreviewDateKey = key }
                                } label: {
                                    VStack(spacing: 5) {
                                        Text(ClubDates.label(d, format: "EEEEE"))
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(isSelected ? BojiColor.invertedInk.opacity(0.82) : BojiColor.textTertiary)
                                        Text(ClubDates.label(d, format: "d"))
                                            .font(.system(size: 15, weight: isSelected || hasSession ? .bold : .regular).monospacedDigit())
                                            .foregroundStyle(isSelected ? BojiColor.invertedInk : (hasSession ? BojiColor.textPrimary : BojiColor.textTertiary))
                                        Circle()
                                            .fill(hasSession ? (isSelected ? BojiColor.invertedInk : BojiSemantic.success) : Color.clear)
                                            .frame(width: 4.5, height: 4.5)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 9)
                                    .background(
                                        isSelected ? BojiColor.inkPrimary : (hasSession ? BojiColor.subtleSurface : Color.clear),
                                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    } else {
                        let leadOffset = (cal.component(.weekday, from: startDay) + 5) % 7
                        let gridStart = cal.date(byAdding: .day, value: -leadOffset, to: startDay) ?? startDay
                        let endWeekdayOffset = (cal.component(.weekday, from: endDay) + 5) % 7
                        let tailPad = 6 - endWeekdayOffset
                        let gridEnd = cal.date(byAdding: .day, value: tailPad, to: endDay) ?? endDay
                        let gridCount = max(7, min(42, (cal.dateComponents([.day], from: gridStart, to: gridEnd).day ?? 13) + 1))
                        let gridDates: [Date] = (0..<gridCount).compactMap { cal.date(byAdding: .day, value: $0, to: gridStart) }

                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 7), spacing: 6) {
                            ForEach(["一", "二", "三", "四", "五", "六", "日"], id: \.self) { wd in
                                Text(wd)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(BojiColor.textTertiary)
                                    .frame(height: 18)
                            }
                            ForEach(gridDates, id: \.self) { d in
                                let key = ClubDates.key(d)
                                let inScope = key >= startKey && key <= endKey
                                let hasSession = inScope && sessionByDate[key] != nil
                                let isSelected = inScope && key == activeKey
                                Button {
                                    guard inScope else { return }
                                    BojiHaptics.selection()
                                    withAnimation(.snappy(duration: 0.2)) { selectedPreviewDateKey = key }
                                } label: {
                                    VStack(spacing: 2.5) {
                                        Text(ClubDates.label(d, format: "d"))
                                            .font(.system(size: 13, weight: (isSelected || hasSession) ? .semibold : .regular).monospacedDigit())
                                            .foregroundStyle(
                                                isSelected
                                                    ? BojiColor.invertedInk
                                                    : (hasSession ? BojiColor.textPrimary : BojiColor.textTertiary)
                                            )
                                        Circle()
                                            .fill(hasSession ? (isSelected ? BojiColor.invertedInk : BojiSemantic.success) : Color.clear)
                                            .frame(width: 4, height: 4)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 36)
                                    .background(
                                        isSelected ? BojiColor.inkPrimary : (hasSession ? BojiColor.subtleSurface : Color.clear),
                                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    )
                                    .opacity(inScope ? 1 : 0.22)
                                }
                                .buttonStyle(.plain)
                                .disabled(!inScope)
                            }
                        }
                    }
                }
            }

            // 当日详情卡片
            if let entry = sessionByDate[activeKey] {
                let session = entry.session
                let index = entry.index
                let isHomeTag = session.label.contains("在家") || session.label.contains("居家")
                let posInSessions = sortedSessionDates.firstIndex(of: activeKey)
                BojiCard(padding: 16) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(alignment: .center, spacing: 8) {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(dayLabel(session.date, format: "M月d日 EEEE"))
                                        .font(.headline)
                                        .foregroundStyle(BojiColor.textPrimary)
                                    if planningProfile.venue == "两者都有" {
                                        Text(isHomeTag ? "在家" : "健身房")
                                            .font(.system(size: 11, weight: .bold))
                                            .foregroundStyle(isHomeTag ? BojiColor.emerald : BojiColor.textPrimary)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .background((isHomeTag ? BojiColor.emerald : BojiColor.inkPrimary).opacity(0.1), in: Capsule())
                                    }
                                }
                                Text("\(session.label)  \(session.exercises.count) 动作  \(session.exercises.reduce(0) { $0 + $1.sets.count }) 组")
                                    .font(.caption)
                                    .foregroundStyle(BojiColor.textSecondary)
                            }
                            Spacer(minLength: 4)
                            if sortedSessionDates.count > 1, let pos = posInSessions {
                                HStack(spacing: 4) {
                                    Button {
                                        BojiHaptics.selection()
                                        withAnimation(.snappy(duration: 0.2)) {
                                            selectedPreviewDateKey = sortedSessionDates[pos - 1]
                                        }
                                    } label: {
                                        Image(systemName: "chevron.left")
                                            .font(.caption.weight(.semibold))
                                            .frame(width: 28, height: 28)
                                            .background(BojiColor.subtleSurface, in: Circle())
                                    }
                                    .disabled(pos <= 0)
                                    .opacity(pos <= 0 ? 0.35 : 1)

                                    Button {
                                        BojiHaptics.selection()
                                        withAnimation(.snappy(duration: 0.2)) {
                                            selectedPreviewDateKey = sortedSessionDates[pos + 1]
                                        }
                                    } label: {
                                        Image(systemName: "chevron.right")
                                            .font(.caption.weight(.semibold))
                                            .frame(width: 28, height: 28)
                                            .background(BojiColor.subtleSurface, in: Circle())
                                    }
                                    .disabled(pos >= sortedSessionDates.count - 1)
                                    .opacity(pos >= sortedSessionDates.count - 1 ? 0.35 : 1)
                                }
                                .foregroundStyle(BojiColor.textPrimary)
                                .buttonStyle(.plain)
                            }
                        }

                        ForEach(Array(session.exercises.enumerated()), id: \.offset) { exerciseIndex, exercise in
                            Divider().overlay(BojiColor.divider)
                            HStack(spacing: 10) {
                                BojiPreviewExerciseThumb(
                                    name: exercise.displayName,
                                    libraryID: exercise.library_id,
                                    libraryQuery: exercise.library_query,
                                    customExerciseID: exercise.custom_id,
                                    isCardio: exercise.isCardioExercise,
                                    index: exerciseIndex + 1,
                                    size: 46
                                )
                                .id("\(session.date)|\(exerciseIndex)|\(exercise.library_id ?? exercise.library_query ?? exercise.displayName)")
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(exercise.displayName)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(BojiColor.textPrimary)
                                        .lineLimit(1)
                                    Text(exercise.summaryLine)
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(BojiColor.textSecondary)
                                }
                                Spacer(minLength: 4)
                                if !alreadyApplied {
                                    Button {
                                        editing = PlanEditTarget(session: index, exercise: exerciseIndex)
                                    } label: {
                                        Image(systemName: "slider.horizontal.3")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(BojiColor.textPrimary)
                                            .frame(width: 34, height: 34)
                                            .background(BojiColor.subtleSurface, in: Circle())
                                    }
                                    .buttonStyle(.bojiTap)
                                }
                            }
                        }
                    }
                }
            } else {
                BojiCard(padding: 18) {
                    HStack(spacing: 12) {
                        Image(systemName: "moon.zzz.fill")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(BojiColor.textSecondary)
                            .frame(width: 40, height: 40)
                            .background(BojiColor.subtleSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(dayLabel(activeKey, format: "M月d日 EEEE"))  休息日")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(BojiColor.textPrimary)
                            Text("安排肌肉恢复与睡眠，避免连续疲劳。")
                                .font(.caption)
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                        Spacer(minLength: 4)
                        if let nextKey = sortedSessionDates.first(where: { $0 > activeKey }) ?? sortedSessionDates.first {
                            Button("下个训练日") {
                                BojiHaptics.selection()
                                withAnimation(.snappy(duration: 0.2)) { selectedPreviewDateKey = nextKey }
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(BojiColor.actionBlue)
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private func dayLabel(_ key: String, format: String) -> String {
        ClubDates.date(fromKey: key).map { ClubDates.label($0, format: format) } ?? key
    }

    // MARK: - 业务逻辑

    /// BUILD184 #5：恢复流程里改天数一律走这里——值真的变了才置标记，
    /// 否则 onChange 不触发、标记残留，会吞掉用户下一次自己改天数。
    private func setPlanDaysSilently(_ value: Int) {
        guard value != planDays else { return }
        suppressPlanDaysRematch = true
        planDays = value
    }

    /// v11 #9：确定性计算本次计划应落盘的全部训练日期（与服务端 `all_plan_dates` 一致）。
    private func resolvedPlannedDates(start: Date, totalDays: Int) -> [String] {
        let cal = ClubDates.calendar
        let startDay = cal.startOfDay(for: start)
        let daysCount = max(1, min(28, totalDays))
        var result: [String] = []
        if scheduleMode == "cycle" {
            let train = max(1, min(6, cycleTrainDays))
            let rest = max(1, min(6, cycleRestDays))
            let span = train + rest
            for offset in 0..<daysCount {
                if (offset % span) < train, let d = cal.date(byAdding: .day, value: offset, to: startDay) {
                    result.append(ClubDates.key(d))
                }
            }
        } else {
            let chosen = selectedWeekdays.isEmpty ? Set(defaultTrainingDays(for: max(1, min(7, planningProfile.daysPerWeek)))) : selectedWeekdays
            for offset in 0..<daysCount {
                guard let d = cal.date(byAdding: .day, value: offset, to: startDay) else { continue }
                let wd = cal.component(.weekday, from: d)
                let isoWeekday = wd == 1 ? 7 : wd - 1
                if chosen.contains(isoWeekday) {
                    result.append(ClubDates.key(d))
                }
            }
        }
        return result
    }

    private func hydrateScheduleFromJob(_ existing: AILocalJob) {
        let payload = existing.request.payload
        if case .string(let mode) = payload["schedule_mode"], mode == "cycle" || mode == "weekdays" {
            scheduleMode = mode
        }
        if case .number(let t) = payload["cycle_train_days"] {
            cycleTrainDays = max(1, min(6, Int(t.rounded())))
        }
        if case .number(let r) = payload["cycle_rest_days"] {
            cycleRestDays = max(1, min(6, Int(r.rounded())))
        }
        if case .object(let prof) = payload["profile"],
           case .array(let arr) = prof["trainingDays"] {
            let days = Set(arr.compactMap { item -> Int? in
                if case .number(let n) = item { let v = Int(n.rounded()); return (1...7).contains(v) ? v : nil }
                return nil
            })
            if !days.isEmpty { selectedWeekdays = days }
        }
    }

    private func restore(useInitialJob: Bool = true) {
        guard editingAccountID != nil, editingAccountID == store.editingAccountID else { return }
        var targetDays = planDays
        if !restoredPlanScope {
            let configured = replacesProfileWeek ? 7 : store.state.profile.planDurationDays ?? 7
            targetDays = [7, 14, 28].contains(configured) ? configured : 7
            restoredPlanScope = true
        }
        if useInitialJob, let initialJobID, let existing = ai.job(initialJobID), existing.request.kind == "generate_plan",
           existing.request.date == ClubDates.key(planStartDate), !existing.consumed, !store.hasAppliedAIJob(existing.id) {
            // 只算一次最终天数再写，避免「先改成默认、再改回任务的天数」两次写入。
            setPlanDaysSilently(PlanJobRestoreRules.planDays(of: existing))
            hydrateScheduleFromJob(existing)
            jobID = existing.id; preview = nil; error = nil; receiveResult(); ai.resume(); return
        }
        setPlanDaysSilently(targetDays)
        if let value = try? JSONValue.encode(store.state.profile.aiProfile) {
            let startKey = ClubDates.key(planStartDate)
            let input = AIInput(kind: "generate_plan", date: startKey, payload: ["profile": value, "goal_context": (try? JSONValue.encode(recentGoalContext)) ?? .null, "plan_days": .number(Double(planDays))])
            let candidate = ai.matching(input)
                ?? (planDays == 7 ? ai.matching(AIInput(kind: "generate_plan", date: startKey, payload: ["profile": value])) : nil)
                // v11 #9：兼容带 schedule_mode / planned_dates 新结构化字段提交的未应用任务，退出重进仍能准确恢复。
                ?? ai.jobs.first(where: { item in
                    item.request.kind == "generate_plan"
                        && item.request.date == startKey
                        && PlanJobRestoreRules.planDays(of: item) == planDays
                        && !item.consumed
                        && item.replacementID == nil
                        && !store.hasAppliedAIJob(item.id)
                })
            jobID = candidate.flatMap { item in
                item.consumed || store.hasAppliedAIJob(item.id) ? nil : item.id
            }
            if let matched = candidate, jobID == matched.id {
                hydrateScheduleFromJob(matched)
            }
        }
        preview = nil; error = nil; receiveResult()
        ai.resume()
    }

    private func previewKey(_ id: String) -> String { "plan.preview.v2.user-\(editingAccountID ?? 0).\(id)" }

    private func receiveResult() {
        guard editingAccountID != nil, editingAccountID == store.editingAccountID else { return }
        guard let job, job.status == "succeeded", job.result?.kind == "plan" else { return }
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: previewKey(job.id)),
           let saved = try? JSONDecoder().decode(AIResult.self, from: data) {
            preview = saved
        } else if let raw = job.result {
            let previousKey = "plan.preview.user-\(editingAccountID ?? 0).\(job.id)"
            let previous = defaults.data(forKey: previousKey)
                .flatMap { try? JSONDecoder().decode(AIResult.self, from: $0) }
            let submittedProfile = job.request.payload["profile"]?.object
            preview = AIPlanFocusFilter.enforceIfNeeded(
                previous ?? raw,
                focus: submittedProfile?["focus"]?.string ?? "",
                venue: submittedProfile?["venue"]?.string ?? planningProfile.venue,
                goal: submittedProfile?["goal"]?.string ?? planningProfile.goal,
                experience: submittedProfile?["experience"]?.string ?? planningProfile.experience
            )
            persistPreview()
        }
        expanded = [0]
        selectedPreviewDateKey = preview?.sessions?.first?.date ?? ""
    }

    private func persistPreview() {
        guard editingAccountID != nil, editingAccountID == store.editingAccountID else { return }
        if let id = jobID, let preview, let data = try? JSONEncoder().encode(preview) {
            UserDefaults.standard.set(data, forKey: previewKey(id))
        }
    }

    private var recentGoalContext: ClubAIContext {
        let end = Date()
        let start = ClubDates.calendar.date(byAdding: .day, value: -27, to: end) ?? end
        return ClubAIContext.make(state: store.state, start: start, end: end)
    }

    private func defaultTrainingDays(for count: Int) -> [Int] {
        switch count {
        case 1: return [3]
        case 2: return [2, 5]
        case 3: return [1, 3, 5]
        case 4: return [1, 2, 4, 5]
        case 5: return [1, 2, 3, 5, 6]
        case 6: return [1, 2, 3, 4, 5, 6]
        default: return [1, 2, 3, 4, 5, 6, 7]
        }
    }

    private func submit(profile: MemberProfile? = nil) {
        guard ai.routingConsentGranted else { featureAuthorization = .cloudAI; return }
        guard ai.memberAIAllowed else {
            EnvelopePresenter.shared.arm(.generatePlan) { submit(profile: profile) }
            return
        }
        guard editingAccountID != nil, editingAccountID == store.editingAccountID else { return }
        if !NewPlanDateRules.isValidStart(ClubDates.key(planStartDate), replacingProfileWeek: replacesProfileWeek) {
            error = replacesProfileWeek ? "更新计划请从明天或之后开始，今天的训练会保留。" : "计划起始日已过去，请改为今天或之后的日期，再重新制定。"
            return
        }
        let effectivePlanDays = replacesProfileWeek ? 7 : planDays
        let plannedDates = resolvedPlannedDates(start: planStartDate, totalDays: effectivePlanDays)
        let source = profile ?? planningProfile
        var merged = store.state.profile
        merged.goal = source.goal.isEmpty ? merged.normalizedGoal : source.goal
        if scheduleMode == "weekdays" {
            let chosen = selectedWeekdays.isEmpty ? Set(defaultTrainingDays(for: max(1, min(7, source.daysPerWeek)))) : selectedWeekdays
            merged.daysPerWeek = max(1, min(7, chosen.count))
            merged.trainingDays = chosen.sorted()
        } else {
            let train = max(1, min(6, cycleTrainDays))
            let rest = max(1, min(6, cycleRestDays))
            // v11 #9：练几休几模式按首周实际命中训练日推导兼容 weekdays，同时透传结构化循环参数与精确日期表。
            let firstWeekDates = plannedDates.filter { key in
                guard let d = ClubDates.date(fromKey: key),
                      let diff = ClubDates.calendar.dateComponents([.day], from: ClubDates.calendar.startOfDay(for: planStartDate), to: ClubDates.calendar.startOfDay(for: d)).day else { return false }
                return (0..<7).contains(diff)
            }
            let firstWeekISO = firstWeekDates.compactMap { key -> Int? in
                guard let d = ClubDates.date(fromKey: key) else { return nil }
                let wd = ClubDates.calendar.component(.weekday, from: d)
                return wd == 1 ? 7 : wd - 1
            }.sorted()
            merged.daysPerWeek = max(1, min(7, firstWeekISO.isEmpty ? Int((7.0 * Double(train) / Double(train + rest)).rounded()) : firstWeekISO.count))
            merged.trainingDays = firstWeekISO.isEmpty ? defaultTrainingDays(for: merged.daysPerWeek) : firstWeekISO
        }
        merged.venue = source.venue.isEmpty ? merged.venue : source.venue
        merged.experience = source.experience.isEmpty ? merged.experience : source.experience
        merged.focus = source.focus
        if merged.venue == "两者都有" && scheduleMode == "weekdays" {
            let homes = selectedWeekdays.intersection(homeWeekdays).sorted()
            merged.homeTrainingDays = homes.isEmpty ? nil : homes
        } else {
            merged.homeTrainingDays = nil
        }
        if (merged.venue == "在家" || merged.venue == "两者都有"),
           (merged.equipment ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            merged.equipment = "徒手"
        }
        if !merged.canPrepareTrainingPlan {
            error = nil
            showConditions = true
            return
        }
        do {
            var activeProfile = merged.aiProfile
            activeProfile.goal = merged.goal
            activeProfile.daysPerWeek = merged.daysPerWeek
            activeProfile.trainingDays = merged.trainingDays
            activeProfile.homeTrainingDays = merged.homeTrainingDays
            activeProfile.venue = merged.venue
            activeProfile.experience = merged.experience
            activeProfile.focus = merged.focus

            var reference: JSONValue?
            if let point = store.bodyWeightPoints(through: Date()).last {
                activeProfile.weight = point.kilograms
                let dayKey = point.dayKey ?? ClubDates.key(point.date)
                reference = .object(["date": .string(dayKey), "kilograms": .number(point.kilograms)])
            }
            var payload: [String: JSONValue] = ["profile": try .encode(activeProfile)]
            if activeProfile.factState != nil {
                var v2 = activeProfile.v2PlanProfile
                v2["goal"] = .string(activeProfile.goal)
                v2["daysPerWeek"] = .number(Double(activeProfile.daysPerWeek))
                v2["venue"] = .string(activeProfile.venue)
                v2["experience"] = .string(activeProfile.experience)
                if !activeProfile.focus.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    v2["focus"] = .string(activeProfile.focus)
                }
                if let tDays = activeProfile.trainingDays, !tDays.isEmpty {
                    v2["trainingDays"] = .array(tDays.map { .number(Double($0)) })
                }
                if let hDays = activeProfile.homeTrainingDays, !hDays.isEmpty {
                    v2["homeTrainingDays"] = .array(hDays.map { .number(Double($0)) })
                }
                payload["profile"] = .object(v2)
                payload["_v2_profile"] = .bool(true)
                payload["_v2_schema_version"] = .number(1)
                payload["timeZone"] = .string(TimeZone.current.identifier)
            }
            if let reference, activeProfile.hasConfirmedBasics { payload["weight_reference"] = reference }
            if activeProfile.factState == nil { payload["goal_context"] = try .encode(recentGoalContext) }
            payload["plan_days"] = .number(Double(effectivePlanDays))
            payload["schedule_pattern"] = .string(scheduleSummaryBrief)
            payload["schedule_mode"] = .string(scheduleMode)
            if scheduleMode == "cycle" {
                payload["cycle_train_days"] = .number(Double(max(1, min(6, cycleTrainDays))))
                payload["cycle_rest_days"] = .number(Double(max(1, min(6, cycleRestDays))))
            }
            if !plannedDates.isEmpty {
                payload["planned_dates"] = .array(plannedDates.map { .string($0) })
            }
            let strictFocusParts = AIPlanFocusFilter.parseParts(from: activeProfile.focus)
            if !strictFocusParts.isEmpty {
                payload["focus_only"] = .bool(true)
                payload["focus_parts"] = .array(strictFocusParts.map { .string($0) })
            }

            let input = AIInput(kind: "generate_plan", date: ClubDates.key(planStartDate), payload: payload)
            let previous = ai.matching(input)
            let wasApplied = previous.map { $0.consumed || store.hasAppliedAIJob($0.id) } ?? false
            if let preview, let jobID {
                fallbackPlanPreview = preview
                fallbackPlanJobID = jobID
            }
            isLocalFallbackPlan = false
            let newJobID = try ai.submit(input, forceNew: wasApplied)
            if newJobID != jobID {
                aiAdjustHistory.removeAll()
                undoResultSnapshot = nil
            }
            jobID = newJobID
            reconfiguring = false
            preview = nil
            error = nil
            receiveResult()
        } catch {
            self.error = AppErrorText.message(error)
        }
    }

    private var adoptionMessage: String {
        // BUILD169：用大白话说清楚冲突在哪几天、两个选项分别会怎样。
        let busy = adoptionDates.filter { !(store.state.days[$0]?.exercises.isEmpty ?? true) }
        let days = busy.prefix(4).compactMap { ClubDates.date(fromKey: $0).map { ClubDates.label($0, format: "M月d日") } }
        let list = days.joined(separator: "、") + (busy.count > 4 ? " 等 \(busy.count) 天" : "")
        if replacesProfileWeek { return "\(list)已有安排。新计划会更新这 7 天里还没开始的训练；已经练过的不会动。" }
        return "\(list)已经有训练安排了。\n用新计划替换：这些天换成新计划的内容。\n保留原来的：只把新计划放进空着的日子。\n已经开始或练完的训练都不会被改动。"
    }

    private var adoptionDates: [String] {
        return (0..<(preview?.plan_days ?? 7)).compactMap {
            ClubDates.calendar.date(byAdding: .day, value: $0, to: planStartDate).map(ClubDates.key)
        }
    }

    private func requestApply() {
        applyBaseline = Dictionary(uniqueKeysWithValues: Set(adoptionDates).map { ($0, store.state.days[$0] ?? DayLog()) })
        if replacesProfileWeek || adoptionDates.contains(where: { !(store.state.days[$0]?.exercises.isEmpty ?? true) }) {
            chooseApplyMode = true
        } else {
            prepareAdoption(replace: false)
        }
    }

    /// BUILD169：去掉「核对计划变更」这一页。原来：预览 → 选追加/替换 → 再进一页满是「基线 / 范围」的对比页 → 保存，
    /// 而且只要有一天已经开始训练，整个保存按钮就被禁用。现在：直接保存；已开始的日子自动跳过并告诉用户。
    /// 只有服务端草稿（action_draft）需要先拿服务端预览，才保留原来的核对页。
    private func prepareAdoption(replace: Bool) {
        guard let result = preview, let jobID, !sessions.isEmpty else { return }
        let baseline = applyBaseline ?? Dictionary(uniqueKeysWithValues: Set(adoptionDates).map { ($0, store.state.days[$0] ?? DayLog()) })
        error = nil
        actionProposal = nil
        let usesServerDraft = job?.request.payload["action_draft_id"]?.string != nil
        if usesServerDraft {
            let scope = replace ? adoptionDates : sessions.map(\.date)
            adoptionPreview = PlanAdoptionPreview(result: result, jobID: jobID, baseline: baseline, scope: scope, replace: replace)
            return
        }
        let protectedDates: Set<String> = replacesProfileWeek ? [] : Set((result.sessions ?? []).map(\.date).filter {
            PlanAdoptionRules.isProtected(baseline[$0] ?? DayLog())
        })
        var filtered = result
        filtered.sessions = result.sessions?.filter { !protectedDates.contains($0.date) }
        guard filtered.sessions?.isEmpty == false else {
            error = "新计划的训练日都已经开始或练完了，请换一个开始日期。"
            return
        }
        let scope = (replace ? adoptionDates : (filtered.sessions ?? []).map(\.date)).filter { !protectedDates.contains($0) }
        let value = PlanAdoptionPreview(result: filtered, jobID: jobID, baseline: baseline, scope: scope, replace: replace)
        let count = filtered.sessions?.count ?? 0
        let skipped = protectedDates.sorted().compactMap { ClubDates.date(fromKey: $0).map { ClubDates.label($0, format: "M月d日") } }
        apply(value)
        if error == nil {
            store.message = "已从 \(ClubDates.label(planStartDate, format: "M月d日")) 起安排 \(count) 次训练"
                + (skipped.isEmpty ? "" : "，\(skipped.joined(separator: "、")) 已开始训练，保持不变")
                + "。可在「我的计划」里修改。"
        }
    }

    private func adoptionSheet(_ value: PlanAdoptionPreview) -> some View {
        let blocked = (replacesProfileWeek || job?.request.payload["action_draft_id"]?.string != nil) ? [] : (value.result.sessions ?? []).map(\.date).filter { PlanAdoptionRules.isProtected(value.baseline[$0] ?? DayLog()) }
        return ClubNavigationStack132 {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(value.replace ? "更新所选日期的安排" : "加入新的训练安排")
                        .font(.title2.weight(.bold))
                        .foregroundStyle(BojiColor.textPrimary)
                    Text("以下对比按打开预览时的安排计算。确认前不会修改月历；已开始的训练不会被替换。")
                        .font(.subheadline).foregroundStyle(.secondary)
                    ClubCard {
                        ClubPlanChangesView(changes: ClubPlanChangeRules.preview(before: value.baseline,
                            sessions: value.result.sessions ?? [], scope: value.scope, replace: value.replace))
                    }
                    if let card = actionProposal?.card {
                        var readOnly = card
                        AICardView(card: { readOnly.actions = []; return readOnly }()) { _ in }
                    }
                    if preparingAction { ProgressView("正在取得服务端预览…") }
                    if !blocked.isEmpty {
                        Text("这些训练日已有开始记录：" + blocked.joined(separator: "、") + "。请返回调整日期后重新预览。")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                }
                .padding(16)
            }
            .navigationTitle("核对计划变更")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("返回核对") { adoptionPreview = nil }.disabled(applying)
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button(applying ? "正在保存…" : "保存这些安排") { apply(value) }
                    .buttonStyle(.borderedProminent)
                    .disabled(applying || preparingAction || !blocked.isEmpty || (job?.request.payload["action_draft_id"]?.string != nil && actionProposal == nil))
                    .padding(16)
                    .background(.regularMaterial)
            }
        }
        .interactiveDismissDisabled(applying)
        .task(id: value.id) { await prepareActionPlan(value) }
    }

    private func prepareActionPlan(_ value: PlanAdoptionPreview) async {
        guard let job, let draft = job.request.payload["action_draft_id"]?.string, let hash = job.request.payload["action_draft_hash"]?.string, let owner = account.user?.id else { return }
        preparingAction = true
        defer { preparingAction = false }
        do {
            let prepared = try await CapabilityRouter.preparePlan(draftID: draft, result: value.result, expectedHash: hash, baseline: value.baseline, replace: value.replace, previewID: value.id.uuidString.lowercased(), owner: owner, account: account) { savedHash in
                ai.updateActionDraftHash(id: job.id, hash: savedHash)
            }
            guard account.user?.id == owner else { return }
            ai.updateActionDraftHash(id: job.id, hash: prepared.1)
            actionProposal = prepared.0
        } catch {
            self.error = AppErrorText.message(error)
        }
    }

    private func generateLocalFallbackPlan() {
        if let existingJob = job {
            ai.markConsumed(existingJob.id)
        }
        let daysCount = max(7, replacesProfileWeek ? 7 : planDays)
        let focusParts = AIPlanFocusFilter.parseParts(from: planningProfile.focus)

        let activeWeekdays = selectedWeekdays.isEmpty ? Set(defaultTrainingDays(for: max(1, min(7, planningProfile.daysPerWeek)))) : selectedWeekdays
        let cycleLen = max(2, cycleTrainDays + cycleRestDays)
        var generatedSessions: [AIPlanSession] = []
        var templateCursor = 0
        for offset in 0..<daysCount {
            guard let dayDate = ClubDates.calendar.date(byAdding: .day, value: offset, to: planStartDate) else { continue }
            let weekday = (ClubDates.calendar.component(.weekday, from: dayDate) + 5) % 7 + 1
            let isTrainDay: Bool = (scheduleMode == "cycle")
                ? ((offset % cycleLen) < cycleTrainDays)
                : activeWeekdays.contains(weekday)
            guard isTrainDay else { continue }
            let useHome: Bool = {
                if planningProfile.venue == "在家" { return true }
                if planningProfile.venue == "健身房" { return false }
                if scheduleMode == "cycle" {
                    return (offset % cycleLen) >= cycleGymDays
                }
                return homeWeekdays.contains(weekday)
            }()
            let pool = AIPlanFocusFilter.templates(
                forFocusParts: focusParts,
                home: useHome,
                goal: planningProfile.goal,
                experience: planningProfile.experience
            )
            let tpl = pool[templateCursor % pool.count]
            templateCursor += 1
            generatedSessions.append(AIPlanSession(date: ClubDates.key(dayDate), label: tpl.label, exercises: tpl.exercises))
        }
        if generatedSessions.isEmpty {
            let pool = AIPlanFocusFilter.templates(
                forFocusParts: focusParts,
                home: planningProfile.venue == "在家",
                goal: planningProfile.goal,
                experience: planningProfile.experience
            )
            if let first = pool.first {
                generatedSessions.append(AIPlanSession(date: ClubDates.key(planStartDate), label: first.label, exercises: first.exercises))
            }
        }

        let localID = "local-plan-\(UUID().uuidString)"
        let title = "\(planningProfile.goal)  \(daysCount) 天\(planningProfile.venue)计划"
        let noteText = focusParts.isEmpty
            ? "已根据你的目标与场地条件从动作库快速生成，保存前可逐项调整重量与组数。"
            : "已严格围绕「\(focusParts.joined(separator: "、"))」生成计划，保存前可随时对话 AI 或点动作微调。"
        let result = AIResult(
            kind: "plan",
            notes: [noteText],
            title: title,
            sessions: generatedSessions,
            plan_days: daysCount
        )
        BojiHaptics.success()
        isLocalFallbackPlan = true
        jobID = localID
        preview = result
        expanded = [0]
        selectedPreviewDateKey = generatedSessions.first?.date ?? ""
        error = nil
    }

    private func apply(_ value: PlanAdoptionPreview) {
        guard editingAccountID != nil, editingAccountID == store.editingAccountID else { return }
        guard !applying else { return }
        let isLocal = isLocalFallbackPlan || value.jobID.hasPrefix("local-plan-")
        if !isLocal {
            guard let job, job.id == value.jobID else { return }
        }
        let preview = value.result
        applying = true
        defer { applying = false }
        let applied: Bool
        if isLocal {
            applied = store.applyAIPlan(preview, jobID: value.jobID, replaceUnstarted: value.replace, cycleStart: planStartDate, expectedDays: value.baseline)
        } else if replacesProfileWeek, let job {
            guard PlanExplanationRules.profileDiffers(job.request.payload["profile"], from: store.state.profile, weightReference: job.request.payload["weight_reference"]) == false else {
                error = "资料在生成后又发生了变化，请重新按当前资料生成计划。"
                return
            }
            applied = store.applyProfilePlan(preview, jobID: job.id, start: planStartDate, expectedDays: value.baseline)
        } else if let job {
            applied = store.applyAIPlan(preview, jobID: job.id, replaceUnstarted: value.replace, cycleStart: planStartDate, expectedDays: value.baseline)
        } else {
            applied = false
        }
        guard applied else {
            error = store.takeMessage(fallback: "保存失败，请重试。")
            return
        }
        adoptionPreview = nil
        if let job {
            ai.markConsumed(job.id)
            ai.settlePlanCandidates(adopted: job.id)
        }
        finish()
    }

    private func finish() {
        onPlanApplied?()
        dismiss()
    }
}

// MARK: - 2. 文字计划解析页面 (ParsePlanView)

struct ParsePlanView: View {
    let date: Date
    @State private var planStartDate: Date
    let onPlanApplied: (() -> Void)?
    let onDeferred: ((String) -> Void)?
    let initialJobID: String?

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var ai: AIService
    @EnvironmentObject private var account: AccountService
    @Environment(\.dismiss) private var dismiss
    // BUILD197-v13-fix：这一页只会被 push 进来（ProductArchitecture 唯一入口，没有 sheet 过），
    // 系统已经有返回箭头；原来右上角「xmark」关闭按钮无条件显示，和返回箭头在左上角重叠成两个按钮。
    @Environment(\.clubPushed132) private var pushed197

    @State private var text = ""
    @State private var editingAccountID: Int?
    @State private var jobID: String?
    @State private var preview: AIResult?
    @State private var expanded: Set<Int> = [0]
    @State private var error: String?
    @State private var featureAuthorization: OptionalFeatureAuthorization?
    @State private var applying = false
    @State private var editing: PlanEditTarget?
    @State private var chooseApplyMode = false
    @State private var adoptionPreview: PlanAdoptionPreview?
    @State private var applyBaseline: [String: DayLog]?
    @State private var editableDraft: ManualPlanDraft?

    private var job: AILocalJob? { ai.job(jobID) }
    private var sessions: [AIPlanSession] { preview?.sessions ?? [] }
    private var alreadyApplied: Bool { job.map { store.hasAppliedAIJob($0.id) } ?? false }
    private var isBusy: Bool { job.map { !$0.isTerminal && !$0.isWaiting } ?? false }
    private var hasFailure: Bool { job.map { ["failed", "waiting_connection", "waiting_service", "deleted", "expired", "rejected", "discarded"].contains($0.status) } ?? false }

    init(date: Date, initialJobID: String? = nil, onDeferred: ((String) -> Void)? = nil, onPlanApplied: (() -> Void)? = nil) {
        self.date = date
        self._planStartDate = State(initialValue: date)
        self.initialJobID = initialJobID
        self.onDeferred = onDeferred
        self.onPlanApplied = onPlanApplied
    }

    var body: some View {
        ClubNavigationStack132 {
            Group {
                if let preview {
                    previewContent(preview)
                } else if isBusy {
                    waitingView
                } else {
                    textForm
                }
            }
            .navigationTitle(preview == nil ? "识别训练计划" : "确认计划")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if !pushed197 {
                        Button {
                            if store.savePlanText(text) { dismiss() } else { dismiss() }
                        } label: {
                            Image(systemName: "xmark").font(.subheadline.weight(.medium))
                        }
                        .accessibilityLabel("关闭")
                    }
                }
                if preview == nil && !isBusy {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("识别") {
                            submit()
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            .confirmationDialog("这些日期已有安排，如何加入新计划？", isPresented: $chooseApplyMode, titleVisibility: .visible) {
                Button("追加到已有安排") { prepareAdoption(replace: false) }
                Button("替换这些日期的未开始动作") { prepareAdoption(replace: true) }
                Button("取消", role: .cancel) { }
            } message: {
                Text("仅处理导入的训练日期，不更改其他日期。已记录完成的训练会保留。")
            }
            // BUILD197-v13-fix：ParsePlanView 永远是 push 的，环境值会一路带进下面两个 .sheet 的内容，
            // 导致 ManualPlanView / PlanExerciseEditor 自己的 ClubNavigationStack132 不会再建导航栏
            // （弹出来没有标题、没有按钮）。这里显式复位，和 GeneratePlanView 的同一处改法一致。
            .sheet(item: $featureAuthorization) { FeatureAuthorizationSheet(topic: $0) }
            .sheet(item: $editableDraft) {
                ManualPlanView(initialDraft: $0)
                    .environment(\.clubEmbeddedNavigation132, false)
                    .environment(\.clubPushed132, false)
            }
            .sheet(item: $adoptionPreview) { value in adoptionSheet(value) }
            .sheet(item: $editing) { target in
                if sessions.indices.contains(target.session), sessions[target.session].exercises.indices.contains(target.exercise) {
                    let exercises = sessions[target.session].exercises
                    PlanExerciseEditor(exercise: exercises[target.exercise]) { value in
                        preview?.sessions?[target.session].exercises[target.exercise] = value
                    }
                    .environment(\.clubEmbeddedNavigation132, false)
                    .environment(\.clubPushed132, false)
                }
            }
            .onAppear {
                editingAccountID = store.editingAccountID
                text = store.state.importedPlan
                restore()
            }
            .bojiOnChange(of: text) { _, value in
                if value.count > 16000 {
                    text = String(value.prefix(16000))
                    error = "计划文字最多 16000 字，请分段导入。"
                }
            }
            .task(id: text) {
                do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                guard !Task.isCancelled, editingAccountID != nil, editingAccountID == store.editingAccountID else { return }
                _ = store.savePlanText(text)
            }
            .bojiOnChange(of: job?.status) { _, _ in receiveResult() }
        }
    }

    private var textForm: some View {
        Form {
            if !ai.routingConsentGranted {
                Section {
                    FeatureAuthorizationNotice(topic: .cloudAI, detail: "开启云端 AI 后，可以把粘贴的文字整理为训练计划。")
                }
            }
            Section("粘贴你的文字计划") {
                ZStack(alignment: .topLeading) {
                    if text.isEmpty {
                        Text("例如：\n周一练胸：俯卧撑 3 组，每组 12 次\n周三练腿：深蹲 4 组，每组 10 次")
                            .font(.body)
                            .foregroundStyle(.tertiary)
                            .padding(.top, 8)
                            .padding(.leading, 4)
                            .allowsHitTesting(false)
                    }
                    TextEditor(text: $text)
                        .frame(minHeight: 180)
                }
                HStack {
                    Text("原文自动保存在当前账号")
                    Spacer()
                    Text("\(text.count) / 16000")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Section("起始日期") {
                DatePicker("计划起始日", selection: $planStartDate, displayedComponents: .date)
                if ClubDates.key(planStartDate) < ClubDates.key(Date()) {
                    Text("起始日早于今天：这份计划会加入过去的月历，请确认是补录历史安排。")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            if let error {
                Section {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
            }

            if hasFailure {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("识别未成功", systemImage: "wifi.exclamationmark")
                            .font(.subheadline.weight(.semibold))
                        Text(job?.error ?? "连接中断，输入已保留。请稍后重试。")
                            .font(.footnote).foregroundStyle(.secondary)
                        Button("重新识别") {
                            submit()
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
        }.clubSettingsListChrome()
    }

    private var waitingView: some View {
        ZStack {
            BojiBrandMosaicStage(mode: .ai, appeared: true)
                .ignoresSafeArea()

            VStack(spacing: 20) {
                Spacer()
                VStack(spacing: 16) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(BojiColor.logoRibbon)
                        .frame(width: 64, height: 64)
                        .bojiControlGlass(in: RoundedRectangle(cornerRadius: BojiDS3.Radius.row, style: .continuous))
                    VStack(spacing: 6) {
                        Text("正在整理你的计划")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(BojiColor.textPrimary)
                        Text("正在分析文字中的动作、组数与训练日")
                            .font(.footnote)
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                    ClubWaitBar(tint: BojiColor.logoRibbon)
                        .frame(maxWidth: 180)
                }
                .padding(24)
                .frame(maxWidth: .infinity)
                .bojiNativeGlassCard(radius: 27, lightTint: 0.56, darkTint: 0.36)
                Spacer()
                Button("后台处理，稍后查看") {
                    if let jobID { onDeferred?(jobID) }
                    dismiss()
                }
                .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .regular, fillsWidth: true))
                .padding(.bottom, 20)
            }
            .padding(.horizontal, 20)
        }
    }

    private func previewContent(_ result: AIResult) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Label("已识别完成", systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(BojiColor.emerald)
                        Spacer()
                        Text("\(sessions.count) 个训练日")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Text(result.title ?? "导入的训练安排")
                        .font(.title2.weight(.bold))
                        .foregroundStyle(BojiColor.textPrimary)
                }
                .padding(16)
                .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: ListMetrics.cardCornerRadius, style: .continuous))

                ForEach(Array(sessions.enumerated()), id: \.offset) { index, session in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(session.date)  \(session.label)")
                                    .font(.subheadline.weight(.semibold))
                                Text("\(session.exercises.count) 个动作")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        ForEach(Array(session.exercises.enumerated()), id: \.offset) { _, ex in
                            Divider()
                            HStack {
                                Text(ex.displayName).font(.subheadline)
                                Spacer()
                                let setLabels = ex.sets.map { $0.repetitionLabel }
                                Text(setLabels.joined(separator: " / "))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(14)
                    .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
            .padding(16)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                Button(alreadyApplied ? "完成，继续" : "查看并保存计划") {
                    if alreadyApplied { finish() } else { requestApply() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(applying || sessions.isEmpty)
            }
            .padding()
            .background(.regularMaterial)
        }
    }

    private func restore() {
        guard editingAccountID != nil, editingAccountID == store.editingAccountID else { return }
        if let initialJobID, let existing = ai.job(initialJobID), existing.request.kind == "parse_plan",
           !existing.consumed, !store.hasAppliedAIJob(existing.id) {
            jobID = existing.id
            receiveResult()
            ai.resume()
            return
        }
        jobID = ai.latest(kind: "parse_plan", date: planStartDate)?.id
        receiveResult()
        ai.resume()
    }

    private func receiveResult() {
        guard let job, job.status == "succeeded", job.result?.kind == "plan" else { return }
        preview = job.result
        expanded = [0]
    }

    private func submit() {
        guard ai.routingConsentGranted else { featureAuthorization = .cloudAI; return }
        guard ai.memberAIAllowed else {
            EnvelopePresenter.shared.arm(.generatePlan) { submit() }
            return
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        guard store.savePlanText(text) else { return }
        do {
            let payload: [String: JSONValue] = ["text": .string(text)]
            let input = AIInput(kind: "parse_plan", date: ClubDates.key(planStartDate), payload: payload)
            jobID = try ai.submit(input, forceNew: true)
            preview = nil
            error = nil
            receiveResult()
        } catch {
            self.error = AppErrorText.message(error)
        }
    }

    private func requestApply() {
        let dates = sessions.map(\.date)
        applyBaseline = Dictionary(uniqueKeysWithValues: Set(dates).map { ($0, store.state.days[$0] ?? DayLog()) })
        if dates.contains(where: { !(store.state.days[$0]?.exercises.isEmpty ?? true) }) {
            chooseApplyMode = true
        } else {
            prepareAdoption(replace: false)
        }
    }

    private func prepareAdoption(replace: Bool) {
        guard let result = preview, let jobID, !sessions.isEmpty else { return }
        let dates = sessions.map(\.date)
        let baseline = applyBaseline ?? Dictionary(uniqueKeysWithValues: Set(dates).map { ($0, store.state.days[$0] ?? DayLog()) })
        adoptionPreview = PlanAdoptionPreview(result: result, jobID: jobID, baseline: baseline, scope: dates, replace: replace)
    }

    private func adoptionSheet(_ value: PlanAdoptionPreview) -> some View {
        ClubNavigationStack132 {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(value.replace ? "替换这些日期的未开始安排" : "加入新的训练安排")
                        .font(.title2.weight(.bold))
                    ClubCard {
                        ClubPlanChangesView(changes: ClubPlanChangeRules.preview(before: value.baseline,
                            sessions: value.result.sessions ?? [], scope: value.scope, replace: value.replace))
                    }
                }
                .padding(16)
            }
            .navigationTitle("核对计划变更")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("返回") { adoptionPreview = nil }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button("保存这些安排") {
                    apply(value)
                }
                .buttonStyle(.borderedProminent)
                .padding(16)
                .background(.regularMaterial)
            }
        }
    }

    private func apply(_ value: PlanAdoptionPreview) {
        guard let job, job.id == value.jobID, !applying else { return }
        applying = true
        defer { applying = false }
        let applied = store.applyAIPlan(value.result, jobID: job.id, replaceUnstarted: value.replace, cycleStart: nil, expectedDays: value.baseline)
        if applied {
            adoptionPreview = nil
            ai.markConsumed(job.id)
            finish()
        } else {
            error = store.takeMessage(fallback: "保存失败，请重试。")
        }
    }

    private func finish() {
        onPlanApplied?()
        dismiss()
    }
}

// MARK: - 3. 计划路由容器 (PlanView 适配器)

struct PlanView: View {
    let date: Date
    let initialMode: String
    let initialJobID: String?
    let replacesProfileWeek: Bool
    let onDeferred: ((String) -> Void)?
    let onPlanApplied: (() -> Void)?

    init(date: Date, initialMode: String = "generate_plan", initialJobID: String? = nil, replacesProfileWeek: Bool = false, onDeferred: ((String) -> Void)? = nil, onPlanApplied: (() -> Void)? = nil) {
        self.date = date
        self.initialMode = initialMode
        self.initialJobID = initialJobID
        self.replacesProfileWeek = replacesProfileWeek
        self.onDeferred = onDeferred
        self.onPlanApplied = onPlanApplied
    }

    var body: some View {
        if initialMode == "parse_plan" {
            ParsePlanView(date: date, initialJobID: initialJobID, onDeferred: onDeferred, onPlanApplied: onPlanApplied)
        } else {
            GeneratePlanView(date: date, initialJobID: initialJobID, replacesProfileWeek: replacesProfileWeek, onDeferred: onDeferred, onPlanApplied: onPlanApplied)
        }
    }
}

// MARK: - 4. 动作微调编辑器 (PlanExerciseEditor)

private struct PlanExerciseEditor: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: AppStore
    @State var exercise: AIPlanExercise
    let save: (AIPlanExercise) -> Void
    @State private var query = ""
    @State private var results: [LibraryExercise] = []
    @State private var loading = false
    @State private var searchError: String?
    @State private var searchingLibrary = false
    @State private var searchTask: Task<Void, Never>?

    private var isDurationUnit: Bool {
        exercise.sets.first?.durationSeconds != nil
    }

    private var offlineQuickAlternatives: [AIPlanExercise] {
        let matchedPart = AIPlanFocusFilter.canonicalPart(for: exercise.muscle, exerciseName: exercise.displayName)
        let parts = matchedPart.map { [$0] } ?? AIPlanFocusFilter.standardParts
        let gym = AIPlanFocusFilter.templates(forFocusParts: parts, home: false, goal: "增肌塑形", experience: "有基础").flatMap(\.exercises)
        let home = AIPlanFocusFilter.templates(forFocusParts: parts, home: true, goal: "增肌塑形", experience: "有基础").flatMap(\.exercises)
        var seen = Set<String>([exercise.displayName])
        return (gym + home).filter { seen.insert($0.displayName).inserted }
    }

    var body: some View {
        ClubNavigationStack132 {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    heroCard
                    setsCard

                    if searchingLibrary {
                        replacementPanel
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }


                }
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 24)
            }
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle("调整动作与组数")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                    }
                    .accessibilityLabel("取消")
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    if !validWeights {
                        Text("重量请填写 0 到 2000 kg，或留空。")
                            .font(.caption)
                            .foregroundStyle(BojiSemantic.danger)
                    }
                    Button {
                        BojiHaptics.success()
                        save(exercise)
                        dismiss()
                    } label: {
                        Text("保存调整")
                    }
                    .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .large, fillsWidth: true))
                    .disabled(!validWeights)
                }
                .padding(.horizontal, 20)
                .padding(.top, 10)
                .padding(.bottom, 8)
                .background {
                    Rectangle().fill(.ultraThinMaterial)
                        .overlay(alignment: .top) { Rectangle().fill(BojiColor.listDivider).frame(height: 0.5) }
                        .ignoresSafeArea(edges: .bottom)
                }
            }
        }
        .animation(.spring(duration: 0.34, bounce: 0.14), value: searchingLibrary)
        .onDisappear { searchTask?.cancel() }
    }

    private var heroCard: some View {
        BojiCard(padding: 16) {
            HStack(spacing: 12) {
                BojiPreviewExerciseThumb(
                    name: exercise.displayName,
                    libraryID: exercise.library_id,
                    libraryQuery: exercise.library_query,
                    customExerciseID: exercise.custom_id,
                    isCardio: exercise.isCardioExercise,
                    index: 1,
                    size: 54
                )
                VStack(alignment: .leading, spacing: 5) {
                    Text(exercise.displayName)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .lineLimit(2)
                    Text(exercise.muscle)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BojiColor.textSecondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(BojiColor.subtleSurface, in: Capsule())
                }
                Spacer(minLength: 8)
                Button {
                    BojiHaptics.selection()
                    searchingLibrary.toggle()
                    if searchingLibrary && results.isEmpty && query.isEmpty {
                        runLibrarySearch(queryText: exercise.muscle)
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: searchingLibrary ? "chevron.up" : "arrow.left.arrow.right")
                            .font(.system(size: 13, weight: .semibold))
                        Text(searchingLibrary ? "收起" : "更换动作")
                            .font(.subheadline.weight(.semibold))
                    }
                    .padding(.horizontal, 13)
                    .padding(.vertical, 9)
                    .foregroundStyle(BojiColor.textPrimary)
                    .bojiControlGlass(in: Capsule(), interactive: true)
                }
                .buttonStyle(.bojiTap)
            }
        }
    }

    private var replacementPanel: some View {
        BojiCard(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(BojiColor.textSecondary)
                    TextField("搜动作名称或部位，如 哑铃卧推", text: $query)
                        .font(.subheadline)
                        .submitLabel(.search)
                        .onSubmit { runLibrarySearch(queryText: query) }
                    if !query.isEmpty {
                        Button {
                            query = ""
                            results = []
                            searchError = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(BojiColor.textTertiary)
                        }
                        .buttonStyle(.plain)
                    }
                    Button("搜索") {
                        BojiHaptics.selection()
                        runLibrarySearch(queryText: query)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(BojiColor.invertedInk)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .bojiProminentGlass(in: Capsule(), interactive: true)
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(BojiColor.inputSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(["胸", "背", "肩", "臀腿", "手臂", "核心"], id: \.self) { tag in
                            Button {
                                query = tag
                                runLibrarySearch(queryText: tag)
                            } label: {
                                Text(tag)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(query == tag ? BojiColor.invertedInk : BojiColor.textPrimary)
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 6)
                                    .background(query == tag ? BojiColor.inkPrimary : BojiColor.subtleSurface, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if loading {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在检索动作库…")
                            .font(.caption)
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                    .padding(.vertical, 6)
                } else if let searchError {
                    Text(searchError)
                        .font(.caption)
                        .foregroundStyle(BojiColor.textSecondary)
                }

                let customMatches = store.customExercises
                    .map(\.libraryItem)
                    .filter { query.trimmingCharacters(in: .whitespaces).isEmpty || $0.displayName.localizedCaseInsensitiveContains(query) || $0.muscleLabel.localizedCaseInsensitiveContains(query) }

                let combinedLibrary = customMatches + results
                if !combinedLibrary.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(Array(combinedLibrary.prefix(8).enumerated()), id: \.element.id) { idx, item in
                            Button {
                                replaceWithLibraryItem(item)
                            } label: {
                                HStack(spacing: 10) {
                                    BojiPreviewExerciseThumb(
                                        name: item.displayName,
                                        libraryID: item.customID == nil ? item.id : nil,
                                        libraryQuery: item.displayName,
                                        customExerciseID: item.customID,
                                        isCardio: item.trainingTypeZH == "有氧",
                                        index: idx + 1,
                                        size: 38
                                    )
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.displayName)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(BojiColor.textPrimary)
                                            .lineLimit(1)
                                        Text("\(item.muscleLabel)  \(item.equipmentLabel)")
                                            .font(.caption)
                                            .foregroundStyle(BojiColor.textSecondary)
                                    }
                                    Spacer(minLength: 6)
                                    replacementMark(isCurrent: exercise.library_id == item.id || exercise.displayName == item.displayName)
                                }
                                .padding(.vertical, 8)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            if idx < min(combinedLibrary.count, 8) - 1 {
                                Rectangle().fill(BojiColor.listDivider).frame(height: 0.5)
                            }
                        }
                    }
                } else if !loading {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("同部位替代推荐")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(BojiColor.textSecondary)
                        ForEach(Array(offlineQuickAlternatives.prefix(5).enumerated()), id: \.offset) { idx, candidate in
                            Button {
                                replaceWithTemplate(candidate)
                            } label: {
                                HStack {
                                    Text(candidate.displayName)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(BojiColor.textPrimary)
                                    Spacer()
                                    replacementMark(isCurrent: false)
                                }
                                .padding(.vertical, 7)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            if idx < min(offlineQuickAlternatives.count, 5) - 1 {
                                Rectangle().fill(BojiColor.listDivider).frame(height: 0.5)
                            }
                        }
                    }
                }
            }
        }
    }

    private func replacementMark(isCurrent: Bool) -> some View {
        Image(systemName: isCurrent ? "checkmark.circle.fill" : "circle")
            .font(.system(size: 22))
            .foregroundStyle(isCurrent ? BojiColor.inkPrimary : BojiColor.textTertiary)
            .accessibilityHidden(true)
    }

    private var setsCard: some View {
        BojiCard(padding: 16) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(isDurationUnit ? "组数与时长" : "组数与次数")
                            .font(.headline)
                            .foregroundStyle(BojiColor.textPrimary)
                        Text("共 \(exercise.sets.count) 组")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                    Spacer()
                    BojiPlanChoiceBar(
                        selection: Binding(
                            get: { isDurationUnit ? "seconds" : "reps" },
                            set: { mode in
                                for idx in exercise.sets.indices {
                                    if mode == "seconds" {
                                        exercise.sets[idx].durationSeconds = max(15, exercise.sets[idx].durationSeconds ?? 30)
                                        exercise.sets[idx].reps = 0
                                        exercise.sets[idx].weight = nil
                                    } else {
                                        exercise.sets[idx].durationSeconds = nil
                                        if exercise.sets[idx].reps <= 0 { exercise.sets[idx].reps = 10 }
                                    }
                                }
                            }
                        ),
                        options: [("reps", "按次数"), ("seconds", "按秒数")]
                    )
                }

                VStack(spacing: 10) {
                    ForEach(exercise.sets.indices, id: \.self) { index in
                        VStack(spacing: 10) {
                            if index > 0 {
                                Rectangle().fill(BojiColor.listDivider).frame(height: 0.5)
                            }
                            HStack(spacing: 10) {
                                Text(String(format: "%02d", index + 1))
                                    .font(.caption.weight(.bold).monospacedDigit())
                                    .foregroundStyle(BojiColor.textSecondary)
                                    .frame(width: 28, height: 28)
                                    .background(BojiColor.subtleSurface, in: Circle())

                                if exercise.sets[index].durationSeconds != nil {
                                    unitStepperPill(
                                        value: exercise.sets[index].durationSeconds ?? 30,
                                        unit: "秒",
                                        onMinus: {
                                            let cur = exercise.sets[index].durationSeconds ?? 30
                                            exercise.sets[index].durationSeconds = max(5, cur - 5)
                                        },
                                        onPlus: {
                                            let cur = exercise.sets[index].durationSeconds ?? 30
                                            exercise.sets[index].durationSeconds = min(RecordLimits.maximumSeconds, cur + 5)
                                        }
                                    )
                                } else {
                                    unitStepperPill(
                                        value: exercise.sets[index].reps,
                                        unit: "次",
                                        onMinus: {
                                            exercise.sets[index].reps = max(1, exercise.sets[index].reps - 1)
                                        },
                                        onPlus: {
                                            exercise.sets[index].reps = min(100, exercise.sets[index].reps + 1)
                                        }
                                    )
                                }

                                Spacer(minLength: 4)

                                if exercise.sets[index].durationSeconds == nil {
                                    HStack(spacing: 4) {
                                        TextField("开练填", value: $exercise.sets[index].weight, format: .number)
                                            .keyboardType(.decimalPad)
                                            .accessibilityLabel("第 \(index + 1) 组重量")
                                            .multilineTextAlignment(.trailing)
                                            .font(.subheadline.weight(.semibold).monospacedDigit())
                                            .frame(width: 58)
                                        Text("kg")
                                            .font(.caption)
                                            .foregroundStyle(BojiColor.textSecondary)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .background(BojiColor.inputSurface, in: Capsule())
                                }

                                if exercise.sets.count > 1 {
                                    Button {
                                        BojiHaptics.tick()
                                        withAnimation(.snappy(duration: 0.2)) {
                                            _ = exercise.sets.remove(at: index)
                                        }
                                    } label: {
                                        Image(systemName: "minus.circle")
                                            .font(.system(size: 17, weight: .medium))
                                            .foregroundStyle(BojiColor.textTertiary)
                                            .frame(width: 44, height: 44)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("删除第 \(index + 1) 组")
                                }
                            }
                        }
                    }
                }

                Button {
                    BojiHaptics.tick()
                    _ = withAnimation(.snappy(duration: 0.22)) {
                        exercise.sets.append(exercise.sets.last ?? AIPlanSet(weight: nil, reps: 10))
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus")
                            .font(.caption.weight(.bold))
                        Text("增加一组")
                            .font(.subheadline.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .foregroundStyle(BojiColor.textPrimary)
                    .bojiControlGlass(in: Capsule(), interactive: true)
                }
                .buttonStyle(.bojiTap)
                .disabled(exercise.sets.count >= 10)
                .opacity(exercise.sets.count >= 10 ? 0.45 : 1)
            }
        }
    }

    private func unitStepperPill(value: Int, unit: String, onMinus: @escaping () -> Void, onPlus: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            Button {
                BojiHaptics.tick()
                onMinus()
            } label: {
                Image(systemName: "minus")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .frame(width: 30, height: 30)
                    .bojiControlGlass(in: Circle(), interactive: true)
            }
            .buttonStyle(.plain)

            Text("\(value) \(unit)")
                .font(.subheadline.weight(.bold).monospacedDigit())
                .foregroundStyle(BojiColor.textPrimary)
                .frame(minWidth: 48)
                .multilineTextAlignment(.center)

            Button {
                BojiHaptics.tick()
                onPlus()
            } label: {
                Image(systemName: "plus")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .frame(width: 30, height: 30)
                    .bojiControlGlass(in: Circle(), interactive: true)
            }
            .buttonStyle(.plain)
        }
    }

    private func runLibrarySearch(queryText: String) {
        let cleaned = queryText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        searchTask?.cancel()
        loading = true
        searchError = nil
        searchTask = Task {
            do {
                let found = try await ExerciseLibraryAPI.resolve(cleaned, limit: 16)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    results = found
                    loading = false
                    if found.isEmpty { searchError = "动作库暂无直接匹配，可选下方同部位推荐或自定义动作。" }
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    loading = false
                    searchError = "动作库检索暂不可用，可直接选用下方推荐替代动作。"
                }
            }
        }
    }

    private func replaceWithLibraryItem(_ item: LibraryExercise) {
        BojiHaptics.success()
        let initial = ExerciseMeasurement.initialSets(name: item.displayName, query: item.name,
                                                       recordingUnit: item.suggestedRecordingUnit, trainingType: item.trainingTypeZH)
        let isTimed = initial.first?.durationSeconds != nil
        exercise.name = item.displayName
        exercise.muscle = item.muscleLabel
        exercise.library_query = item.name
        exercise.library_id = item.customID == nil ? item.id : nil
        exercise.custom_id = item.customID
        exercise.custom_unit = nil
        updateSetsForReplacement(timedSeconds: isTimed ? initial.first?.durationSeconds : nil)
        searchingLibrary = false
        BojiToastCenter.shared.show("已更换为「\(item.displayName)」")
    }

    private func replaceWithTemplate(_ candidate: AIPlanExercise) {
        BojiHaptics.success()
        exercise.name = candidate.name
        exercise.muscle = candidate.muscle
        exercise.library_query = candidate.library_query ?? candidate.name
        exercise.library_id = candidate.library_id
        exercise.custom_id = candidate.custom_id
        exercise.custom_unit = candidate.custom_unit
        updateSetsForReplacement(timedSeconds: candidate.sets.first?.durationSeconds)
        searchingLibrary = false
        BojiToastCenter.shared.show("已更换为「\(candidate.displayName)」")
    }

    private func updateSetsForReplacement(timedSeconds: Int?) {
        for index in exercise.sets.indices {
            exercise.sets[index].weight = nil
            if let timedSeconds {
                exercise.sets[index].durationSeconds = exercise.sets[index].durationSeconds ?? timedSeconds
                exercise.sets[index].reps = 0
            } else {
                exercise.sets[index].durationSeconds = nil
                exercise.sets[index].reps = max(1, exercise.sets[index].reps == 0 ? 10 : exercise.sets[index].reps)
            }
        }
    }

    private var validWeights: Bool {
        exercise.sets.allSatisfy { $0.weight.map { $0.isFinite && (0...2000).contains($0) } ?? true }
    }
}

// MARK: - 4B. 对话 AI 微调计划面板 (BojiPlanAIChatSheet)

struct BojiPlanChatMessage: Identifiable, Equatable {
    let id = UUID()
    let isUser: Bool
    let text: String
}

private struct BojiPlanAIChatSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var ai: AIService
    let currentPlan: AIResult
    let profile: MemberProfile
    @Binding var messages: [BojiPlanChatMessage]
    let canUndo: Bool
    let onApplyPlan: (AIResult) -> Void
    let onUndoLast: () -> Void

    @State private var draft = ""
    @State private var proposed: AIResult?
    @State private var adjustmentTask: Task<Void, Never>?
    @State private var requestError: String?
    @FocusState private var inputFocused: Bool

    private let quickChips = [
        ("单次太久精简", "单次训练太久了，帮我精简动作和组数。"),
        ("护膝换动作", "膝盖有点不舒服，帮我把伤膝盖的动作换成护膝替代动作。"),
        ("加练手臂核心", "帮我在合适日期多加两个手臂或核心动作。"),
        ("把某动作换掉", "请把____换成____。")
    ]

    var body: some View {
        ClubNavigationStack132 {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 14) {
                            if messages.isEmpty {
                                BojiCard(padding: 16) {
                                    VStack(alignment: .leading, spacing: 8) {
                                        Text("直接说哪里想改")
                                            .font(.headline)
                                            .foregroundStyle(BojiColor.textPrimary)
                                        Text("可以说换掉不适动作、加练某个部位、调组数次数，或把单次训练排短一点；AI 会直接给出改动方案供你确认应用。")
                                            .font(.subheadline)
                                            .foregroundStyle(BojiColor.textSecondary)
                                    }
                                }
                            }

                            ForEach(messages) { msg in
                                HStack {
                                    if msg.isUser { Spacer(minLength: 42) }
                                    Text(msg.text)
                                        .font(.subheadline)
                                        .foregroundStyle(msg.isUser ? BojiColor.invertedInk : BojiColor.textPrimary)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 10)
                                        .background {
                                            if msg.isUser {
                                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                                    .fill(Color.clear)
                                                    .bojiProminentGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous), interactive: false)
                                            } else {
                                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                                    .fill(BojiColor.cardSurface)
                                            }
                                        }
                                    if !msg.isUser { Spacer(minLength: 42) }
                                }
                                .id(msg.id)
                            }
                            if adjustmentTask != nil {
                                ProgressView("正在整理调整建议…")
                                    .font(.footnote)
                                    .foregroundStyle(BojiColor.textSecondary)
                            }
                            if let requestError {
                                Text(requestError)
                                    .font(.footnote)
                                    .foregroundStyle(BojiColor.textSecondary)
                                    .accessibilityAddTraits(.updatesFrequently)
                            }
                            if let proposed {
                                adjustmentPreview(proposed)
                                    .id("adjustment-preview")
                            }
                        }
                        .padding(16)
                    }
                    .bojiOnChange(of: messages.count) { _, _ in
                        if let last = messages.last {
                            withAnimation(.snappy) { proxy.scrollTo(last.id, anchor: .bottom) }
                        }
                    }
                    .bojiOnChange(of: proposed) { _, result in
                        if result != nil { withAnimation(.snappy) { proxy.scrollTo("adjustment-preview", anchor: .bottom) } }
                    }
                }

                VStack(spacing: 10) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(quickChips, id: \.0) { chip in
                                Button {
                                    BojiHaptics.selection()
                                    draft = chip.1
                                    inputFocused = true
                                } label: {
                                    Text(chip.0)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(BojiColor.textPrimary)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .bojiControlGlass(in: Capsule(), interactive: true)
                                }
                                .buttonStyle(.bojiTap)
                            }
                        }
                        .padding(.horizontal, 16)
                    }

                    HStack(alignment: .bottom, spacing: 8) {
                        TextField("例如：右膝不适不想做深蹲，帮我换掉", text: $draft, axis: .vertical)
                            .font(.subheadline)
                            .lineLimit(1...4)
                            .focused($inputFocused)
                            .padding(.vertical, 6)

                        Button {
                            send(draft)
                        } label: {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(BojiColor.invertedInk)
                                .frame(width: 34, height: 34)
                                .bojiProminentGlass(in: Circle(), interactive: true)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("发送")
                        .disabled(adjustmentTask != nil || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .opacity(adjustmentTask != nil || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.35 : 1)
                    }
                    .padding(.leading, 14)
                    .padding(.trailing, 8)
                    .padding(.vertical, 6)
                    .bojiControlGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: false)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
                }
                .padding(.top, 8)
                .background {
                    Rectangle().fill(.ultraThinMaterial)
                        .overlay(alignment: .top) { Rectangle().fill(BojiColor.listDivider).frame(height: 0.5) }
                        .ignoresSafeArea(edges: .bottom)
                }
            }
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle("AI 调整计划")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                    }
                    .accessibilityLabel("关闭")
                }
                if canUndo {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("撤销上次") {
                            BojiHaptics.selection()
                            proposed = nil
                            onUndoLast()
                            messages.append(BojiPlanChatMessage(isUser: false, text: "已撤销上一次修改，恢复为原计划内容。"))
                        }
                        .font(.subheadline.weight(.semibold))
                        .disabled(adjustmentTask != nil)
                    }
                }
            }
        }
        .onDisappear { adjustmentTask?.cancel() }
    }

    private func send(_ rawText: String) {
        let cleaned = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, adjustmentTask == nil else { return }
        guard !cleaned.contains("____"), cleaned.count <= 500 else {
            requestError = cleaned.contains("____") ? "请先补全预设里的空白。" : "请将调整要求控制在 500 字以内。"
            return
        }
        let plan = currentPlan
        let sessions = plan.sessions ?? []
        var seen = Set<String>()
        let names = sessions.flatMap(\.exercises).map(\.displayName)
            .filter { !$0.isEmpty && $0.count <= 100 && seen.insert($0).inserted }
        guard !names.isEmpty else { return }
        let priorHistory: [(isUser: Bool, text: String)] = messages.suffix(6).map { ($0.isUser, $0.text) }
        BojiHaptics.selection()
        requestError = nil
        proposed = nil
        draft = ""
        inputFocused = false
        if messages.last?.isUser != true || messages.last?.text != cleaned {
            messages.append(BojiPlanChatMessage(isUser: true, text: cleaned))
        }
        adjustmentTask = Task {
            defer { adjustmentTask = nil }
            do {
                let outcome = try await ai.planAdjustment(
                    instruction: cleaned,
                    exerciseNames: Array(names.prefix(84)),
                    sessions: sessions,
                    profile: profile,
                    history: priorHistory
                )
                guard !Task.isCancelled else { return }
                proposed = outcome.preview(for: plan, profile: profile)
                let reply = outcome.reply.isEmpty ? "可以再说具体一点，比如想换哪个动作、加练哪个部位或调轻组数。" : outcome.reply
                if proposed == nil && outcome.hasProposedChanges {
                    messages.append(BojiPlanChatMessage(isUser: false, text: reply + "\n这份计划里未匹配到需要变动的项，可以换个说法或直接在计划页点动作编辑。"))
                } else {
                    messages.append(BojiPlanChatMessage(isUser: false, text: reply))
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                draft = cleaned
                requestError = AppErrorText.message(error)
            }
        }
    }

    private func adjustmentPreview(_ proposed: AIResult) -> some View {
        let revised = Dictionary((proposed.sessions ?? []).map { ($0.date, $0) }, uniquingKeysWith: { first, _ in first })
        let changes = (currentPlan.sessions ?? []).filter { revised[$0.date] != $0 }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(BojiColor.emerald)
                Text("待确认改动  \(changes.count) 天")
                    .font(.headline)
                    .foregroundStyle(BojiColor.textPrimary)
            }
            ForEach(changes, id: \.date) { before in
                VStack(alignment: .leading, spacing: 5) {
                    Text(ClubDates.date(fromKey: before.date).map { ClubDates.label($0, format: "M月d日 EEEE") } ?? before.date)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                    if let after = revised[before.date] {
                        let beforeNames = before.exercises.map(\.displayName)
                        let afterNames = after.exercises.map(\.displayName)
                        let removed = beforeNames.filter { !afterNames.contains($0) }
                        let added = after.exercises.filter { !beforeNames.contains($0.displayName) }
                        let pairCount = min(removed.count, added.count)
                        // 成对展示为「替换」，其余展示为「移除」或「新增」
                        if pairCount > 0 {
                            ForEach(0..<pairCount, id: \.self) { idx in
                                Text("替换：\(removed[idx]) → \(added[idx].displayName)")
                                    .foregroundStyle(BojiColor.textPrimary)
                            }
                        }
                        let extraRemoved = Array(removed.dropFirst(pairCount))
                        let extraAdded = Array(added.dropFirst(pairCount))
                        if !extraRemoved.isEmpty {
                            Text("移除：\(extraRemoved.joined(separator: "、"))")
                                .foregroundStyle(Color.orange)
                        }
                        if !extraAdded.isEmpty {
                            ForEach(Array(extraAdded.enumerated()), id: \.offset) { _, ex in
                                Text("新增：\(ex.displayName)（\(ex.sets.count) 组 × \(ex.sets.first?.repetitionLabel ?? "10 次")）")
                                    .foregroundStyle(BojiColor.emerald)
                            }
                        }
                        ForEach(Array(after.exercises.enumerated()), id: \.offset) { _, exercise in
                            if let old = before.exercises.first(where: { $0.displayName == exercise.displayName }) {
                                let oldRep = old.sets.first?.repetitionLabel ?? ""
                                let newRep = exercise.sets.first?.repetitionLabel ?? ""
                                if old.sets.count != exercise.sets.count || oldRep != newRep {
                                    Text("调整：\(exercise.displayName)  \(old.sets.count) 组×\(oldRep) → \(exercise.sets.count) 组×\(newRep)")
                                        .foregroundStyle(BojiColor.textSecondary)
                                }
                            }
                        }
                    } else {
                        Text("取消当天训练")
                            .foregroundStyle(Color.orange)
                    }
                }
                .font(.footnote)
                .padding(.vertical, 4)
            }
            HStack(spacing: 8) {
                Button("放弃建议") { self.proposed = nil }
                    .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, fillsWidth: true))
                Button("确认应用改动") {
                    onApplyPlan(proposed)
                    self.proposed = nil
                    BojiHaptics.success()
                    messages.append(BojiPlanChatMessage(isUser: false, text: "已应用到方案预览，关闭本页即可查看或保存到训练日历。"))
                }
                .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, fillsWidth: true))
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(BojiColor.emerald.opacity(0.35), lineWidth: 1))
    }
}

// MARK: - 5. 跨周沿用计划 (ContinueWeekView)

struct ContinueWeekView: View {
    let endDate: Date
    var initialCycle: TrainingCycle? = nil
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var selected = Set<String>()
    @State private var confirming = false
    @State private var error: String?
    @State private var sourceEnd = Date()
    @State private var ownerID: Int?
    @State private var destinationStart: Date?
    @State private var sourceDayCount = 7
    @State private var operationID = UUID()
    @State private var confirmedSessions: [AIPlanSession] = []
    @State private var sourceBaseline: [String: DayLog] = [:]
    @State private var targetBaseline: [String: DayLog] = [:]

    private var sourceStart: Date { ClubDates.calendar.date(byAdding: .day, value: -(sourceDayCount - 1), to: sourceEnd) ?? sourceEnd }
    private var sessions: [AIPlanSession] { store.continuationSessions(starting: sourceStart, ending: sourceEnd, nextStart: destinationStart ?? earliestDestinationStart) }
    private var earliestDestinationStart: Date {
        let today = ClubDates.calendar.startOfDay(for: Date())
        let followingSourceDate = ClubDates.calendar.date(byAdding: .day, value: 1, to: sourceEnd) ?? sourceEnd
        let followingSource = ClubDates.calendar.startOfDay(for: followingSourceDate)
        return max(today, followingSource)
    }

    var body: some View {
        ClubNavigationStack132 {
            List {
                sourceSection
                ForEach(sessions, id: \.date) { session in
                    Toggle(isOn: Binding(get: { selected.contains(session.date) }, set: { if $0 { selected.insert(session.date) } else { selected.remove(session.date) } })) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(session.date)  \(session.label)").font(.subheadline.weight(.semibold))
                            Text("\(session.exercises.count) 个动作").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }.clubSettingsListChrome()
            .navigationTitle("沿用上一周计划")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("添加") {
                        prepareConfirmation()
                    }
                    .disabled(selected.isEmpty)
                }
            }
            .confirmationDialog("确认添加这些日期的安排？", isPresented: $confirming, titleVisibility: .visible) {
                Button("确认添加") { applyContinuation() }
            }
            .onAppear {
                ownerID = store.editingAccountID
                sourceEnd = endDate
                if let cycle = initialCycle, let start = ClubDates.date(fromKey: cycle.start), let end = ClubDates.date(fromKey: cycle.end) {
                    sourceDayCount = (ClubDates.calendar.dateComponents([.day], from: start, to: end).day ?? 6) + 1
                    sourceEnd = end
                }
                selected = Set(sessions.map(\.date))
            }
        }
    }

    private var sourceSection: some View {
        Section("来源与目标范围") {
            let start = sourceStart
            let nextStart = max(destinationStart ?? ClubDates.calendar.date(byAdding: .day, value: 1, to: sourceEnd) ?? sourceEnd, earliestDestinationStart)
            let nextEnd = ClubDates.calendar.date(byAdding: .day, value: 6, to: nextStart) ?? nextStart
            Text("\(ClubDates.label(start))—\(ClubDates.label(sourceEnd)) → \(ClubDates.label(nextStart))—\(ClubDates.label(nextEnd))")
                .font(.headline)
            Text("已选择 \(selected.count) 次训练").font(.subheadline)
        }
    }

    private func applyContinuation() {
        guard ownerID != nil, ownerID == store.editingAccountID else { dismiss(); return }
        let chosen = confirmedSessions
        guard !chosen.isEmpty else { return }
        let result = AIResult(kind: "plan", notes: [], title: "下一周训练安排", sessions: chosen)
        if store.applyAIPlan(result, jobID: PlanContinuationRules.operationID(operationID), cycleStart: destinationStart ?? earliestDestinationStart, minimumCycleStart: earliestDestinationStart, expectedDays: targetBaseline) {
            dismiss()
        } else {
            error = store.takeMessage()
        }
    }

    private func prepareConfirmation() {
        let keys = PlanContinuationRules.sourceDates(start: sourceStart, end: sourceEnd).map(ClubDates.key)
        sourceBaseline = Dictionary(uniqueKeysWithValues: keys.map { ($0, store.state.days[$0] ?? DayLog()) })
        confirmedSessions = sessions.filter { selected.contains($0.date) }
        // AI 计划里同一天可能有两场训练，uniqueKeysWithValues 遇到重复日期会直接崩溃。
        targetBaseline = Dictionary(confirmedSessions.map { ($0.date, store.state.days[$0.date] ?? DayLog()) }, uniquingKeysWith: { first, _ in first })
        confirming = true
    }
}

#if DEBUG
#endif


// MARK: - BUILD169：AI 排课等待动画
/// 任务真实状态 → 步骤序号（只前进）。
enum PlanWaitStage {
    static func from(status: String?) -> Int {
        switch AIWaitPhase(status: status) {
        case .submitting: return 0
        case .queued, .retrying, .waitingConnection, .waitingService: return 1
        case .processing: return 2
        case .completed: return 3
        default: return 0
        }
    }
}

/// 逐帧连续旋转的圆弧 + 呼吸光晕；减弱动态效果时静止。
struct PlanWaitSpinner: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion || scenePhase != .active)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let angle = (t.truncatingRemainder(dividingBy: 1.4) / 1.4) * 360
            let breathe = 0.5 + 0.5 * sin(t * 2.2)
            ZStack {
                Circle()
                    .fill(BojiColor.actionBlue.opacity(0.08 + 0.06 * breathe))
                    .scaleEffect(0.9 + 0.08 * breathe)
                Circle()
                    .stroke(BojiColor.inkPrimary.opacity(0.08), lineWidth: 1.5)
                Circle()
                    .trim(from: 0, to: 0.28)
                    .stroke(
                        AngularGradient(colors: [BojiColor.actionBlue.opacity(0), BojiColor.actionBlue], center: .center),
                        style: StrokeStyle(lineWidth: 3, lineCap: .round)
                    )
                    .rotationEffect(.degrees(reduceMotion ? 0 : angle))
                Image(systemName: "sparkles")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(BojiColor.inkPrimary)
                    .scaleEffect(reduceMotion ? 1 : 0.94 + 0.08 * breathe)
            }
        }
        .accessibilityLabel("正在生成")
    }
}

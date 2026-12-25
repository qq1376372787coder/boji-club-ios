import SwiftUI

private struct ClubManagementSurfaceKey132: EnvironmentKey { static let defaultValue = false }
private struct ClubNativeSectionsKey132: EnvironmentKey { static let defaultValue = false }
private struct ClubEmbeddedNavigationKey132: EnvironmentKey { static let defaultValue = false }
private struct ClubPushedKey132: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var clubManagementSurface132: Bool { get { self[ClubManagementSurfaceKey132.self] } set { self[ClubManagementSurfaceKey132.self] = newValue } }
    var clubNativeSections132: Bool { get { self[ClubNativeSectionsKey132.self] } set { self[ClubNativeSectionsKey132.self] = newValue } }
    var clubEmbeddedNavigation132: Bool { get { self[ClubEmbeddedNavigationKey132.self] } set { self[ClubEmbeddedNavigationKey132.self] = newValue } }
    var clubPushed132: Bool { get { self[ClubPushedKey132.self] } set { self[ClubPushedKey132.self] = newValue } }
}

/// A page owns one navigation container. Pushed destinations reuse their parent's;
/// sheets and dedicated editors create their own, with fresh presentation context.
struct ClubNavigationStack132<Content: View>: View {
    @Environment(\.clubEmbeddedNavigation132) private var embedded
    private let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        if embedded { content.environment(\.clubEmbeddedNavigation132, false).clubKeyboardDone() }
        else { NavigationStack { content.environment(\.clubEmbeddedNavigation132, false).environment(\.clubPushed132, false).environment(\.clubManagementSurface132, false).environment(\.clubNativeSections132, false).clubKeyboardDone() } }
    }
}

extension View {
    func clubPushDestination132(ownsNavigationContainer: Bool = true) -> some View {
        environment(\.clubEmbeddedNavigation132, ownsNavigationContainer).environment(\.clubPushed132, true).environment(\.clubManagementSurface132, false).environment(\.clubNativeSections132, false).clubKeyboardDone()
    }
    func clubManagementList132() -> some View {
        listStyle(.insetGrouped)
            .environment(\.clubManagementSurface132, true)
            .environment(\.clubNativeSections132, true)
            // 统一最小行高：这些页大多是原生 Section + Text 行，
            // 逐行加 listRowInsets 改动面太大，先把高度和节奏统一到 52pt。
            .environment(\.defaultMinListRowHeight, ListMetrics.rowHeight)
            .tint(.primary)
            .scrollDismissesKeyboard(.interactively)
            // 这些页原先靠 List 默认的 systemGroupedBackground，和 #F5F5F6 不是同一个灰。
            // 统一到 Color.appBackground；实例上若另有 .background 会覆盖这里，不受影响。
            .scrollContentBackground(.hidden)
            .background(Color.appBackground)
            // 卡片外边距、卡片间距、行底色也在这里收口，
            // 否则每个页面各写一遍，写着写着就有一半不符合规格。
            .bojiSectionSpacing(ListMetrics.cardSpacing)
            .bojiMargins(.horizontal, ListMetrics.cardHorizontalMargin)
            .listRowBackground(BojiColor.cardSurface)
    }
    func clubComposerGlass132() -> some View { modifier(ClubComposerGlass132()) }
}
private struct ClubComposerGlass132: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 30, style: .continuous)
        if reduceTransparency || contrast == .increased {
            content.background(Color(uiColor: .secondarySystemGroupedBackground), in: shape)
        } else if #available(iOS 26.0, *) { content.glassEffect(.regular, in: shape) }
        else { content.background(.regularMaterial, in: shape) }
    }
}

struct AccountSettings132: View {
    @EnvironmentObject private var account: AccountService
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var owner132: Int?
    @State private var identity = false
    @State private var logout = false
    @State private var busy = false
    @State private var error: String?
    var body: some View {
        ClubNavigationStack132 {
            List {
                Section {
                    Button {
                        BojiHaptics.tick()
                        identity = true
                    } label: {
                        HStack(spacing: 12) {
                            ClubAvatarView(profile: store.state.profile, size: 48)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(store.state.profile.nickname.isEmpty ? "薄肌成员" : store.state.profile.nickname)
                                    .font(.system(size: ListMetrics.titleFontSize, weight: .semibold))
                                    .foregroundStyle(BojiColor.textPrimary)
                                Text(account.user?.clubNumber ?? "未登录")
                                    .font(.subheadline)
                                    .foregroundStyle(BojiColor.textSecondary)
                            }
                            Spacer()
                            BojiDisclosureChevron()
                        }
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.bojiTapRow)
                    .clubSettingsRowChrome()
                    .listRowSeparator(.hidden)
                }

                Section {
                    ClubSettingsLink(symbol: "crown", title: "会员与订阅") {
                        MembershipView()
                    }
                    .listRowSeparator(.hidden)
                }

                Section {
                    Button(role: .destructive) {
                        BojiHaptics.tick()
                        logout = true
                    } label: {
                        HStack(spacing: ListMetrics.iconTitleSpacing) {
                            Image(systemName: "rectangle.portrait.and.arrow.right")
                                .font(.system(size: ListMetrics.iconSize, weight: .medium))
                                .frame(width: ListMetrics.iconColumnWidth, height: ListMetrics.iconColumnWidth)
                            Text(busy ? "正在处理…" : "退出登录")
                                .font(.system(size: ListMetrics.titleFontSize))
                            Spacer()
                        }
                        .frame(minHeight: ListMetrics.rowHeight)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.bojiTapRow)
                    .disabled(busy || account.user == nil)
                    .clubSettingsRowChrome()
                    .clubSettingsRowDivider()

                    ClubSettingsLink(symbol: "person.crop.circle.badge.xmark", title: "注销账号") {
                        AccountDeletionFlowView197()
                    }
                    .listRowSeparator(.hidden)
                    .disabled(busy || account.user == nil)
                } footer: {
                    if let error {
                        Text(error).foregroundStyle(BojiSemantic.danger)
                    }
                }
            }
            .clubSettingsListChrome()
            .listRowSeparator(.hidden)
            .navigationTitle("账号").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetOnlyDismissButton()
                }
            }
            .onAppear { if owner132 == nil { owner132 = account.user?.id } }
            .bojiOnChange(of: account.user?.id) { _, value in
                if value != owner132 { logout = false; identity = false; dismiss() }
            }
            .sheet(isPresented: $identity) { MemberIdentityEditor() }
            .confirmationDialog("退出当前账号？", isPresented: $logout, titleVisibility: .visible) {
                Button("退出登录", role: .destructive) { Task { guard let owner132, owner132 == account.user?.id else { return }; await account.logout() } }
            }
        }
    }
}

/// 正式注销账号确认页：严格复用全 App 统一设置页组件（BojiSectionLabel + AppListCard + ClubListInfoRow/ActionRow/ToggleRow）。
private struct AccountDeletionFlowView197: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var account: AccountService
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss

    @State private var agreedDataLoss = false
    @State private var agreedSubscription = false
    @State private var showFinalAlert = false
    @State private var confirmText = ""
    @State private var busy = false
    @State private var error: String?

    private var trainedDaysCount: Int {
        store.state.days.values.filter { $0.hasConfirmedTraining }.count
    }
    private var dietDaysCount: Int {
        store.state.days.values.filter { $0.calories > 0 || !$0.knownMeals.isEmpty }.count
    }
    private var customPacksCount: Int {
        store.syncedPlanTemplates().filter { BojiPlanPackEngine.isPack($0) && !BojiPlanPackEngine.isPreset($0) }.count
    }
    private var canSubmit: Bool {
        agreedDataLoss && agreedSubscription && !busy && account.user != nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                section("当前账号") {
                    ClubListInfoRow(
                        symbol: "person.crop.circle",
                        title: store.state.profile.nickname.isEmpty ? "薄肌成员" : store.state.profile.nickname,
                        statusText: account.user?.clubNumber ?? "未登录"
                    )
                    if let masked = account.user?.phoneMasked, !masked.isEmpty {
                        AppListHairline()
                        ClubListInfoRow(symbol: "iphone", title: "登录账号", statusText: masked)
                    }
                }

                section("将被永久删除的数据", footer: "注销后服务器上的账号、个人资料、记录、照片视频和 AI 数据将进入删除流程，本机副本一并清掉，无法撤销。") {
                    ClubListInfoRow(symbol: "figure.strengthtraining.traditional", title: "训练与力量记录", statusText: "\(trainedDaysCount) 天")
                    AppListHairline()
                    ClubListInfoRow(symbol: "fork.knife", title: "饮食与身体记录", statusText: "\(dietDaysCount) 天")
                    AppListHairline()
                    ClubListInfoRow(symbol: "square.stack.3d.up", title: "自建训练包与计划", statusText: "\(customPacksCount) 套")
                }

                section("订阅与注意事项", footer: "注销账号不会自动取消 Apple 连续订阅。为避免后续扣费，请先在系统设置中取消订阅。") {
                    ClubListActionRow(symbol: "creditcard", title: "管理 Apple 订阅", showsChevron: true) {
                        if let url = URL(string: "https://apps.apple.com/account/subscriptions") {
                            openURL(url)
                        }
                    }
                    AppListHairline()
                    ClubListNavRow(symbol: "doc.text", title: "注销账号与数据删除说明") {
                        LegalDocumentView(document: .deletion)
                    }
                }

                section("注销前确认") {
                    ClubListToggleRow(
                        symbol: "checkmark.shield",
                        title: "已知晓数据删除后不可恢复",
                        isOn: $agreedDataLoss
                    )
                    AppListHairline()
                    ClubListToggleRow(
                        symbol: "creditcard.and.123",
                        title: "已确认处理 Apple 自动续费订阅",
                        isOn: $agreedSubscription
                    )
                }

                if let error {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .padding(.horizontal, 4)
                }

                AppListCard {
                    ClubListCustomRow {
                        Button(role: .destructive) {
                            BojiHaptics.tick()
                            confirmText = ""
                            showFinalAlert = true
                        } label: {
                            HStack(spacing: 8) {
                                if busy { ProgressView() }
                                Text(busy ? "正在提交注销…" : "确认永久注销账号")
                                    .font(.system(size: ListMetrics.titleFontSize, weight: .medium))
                            }
                            .frame(maxWidth: .infinity, alignment: .center)
                        }
                        .disabled(!canSubmit)
                    }
                }
            }
            .padding(.horizontal, BojiDS3.Space.page)
            .padding(.vertical, 16)
        }
        .environment(\.clubPageProvidesCardMargin, true)
        .scrollIndicators(.hidden)
        .background(Color.appBackground.ignoresSafeArea())
        .navigationTitle("注销账号")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarBackground(Color.appBackground.opacity(0.94), for: .navigationBar)
        .alert("最后确认：永久注销账号？", isPresented: $showFinalAlert) {
            TextField("请输入「注销」确认", text: $confirmText)
            Button("取消", role: .cancel) {}
            Button("永久注销", role: .destructive) {
                executeDeletion()
            }
            .disabled(confirmText.trimmingCharacters(in: .whitespacesAndNewlines) != "注销")
        } message: {
            Text("请输入「注销」二字以确认此不可逆操作。提交后当前账号立即停用。")
        }
    }

    private func section<Content: View>(_ title: String, footer: String? = nil, @ViewBuilder content: @escaping () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            BojiSectionLabel(title: title)
            AppListCard { content() }
            if let footer {
                Text(footer)
                    .font(.footnote)
                    .foregroundStyle(BojiColor.textTertiary)
                    .padding(.horizontal, 4)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func executeDeletion() {
        let targetOwner = account.user?.id
        busy = true
        error = nil
        Task {
            defer { busy = false }
            guard targetOwner != nil, targetOwner == account.user?.id else { return }
            do {
                _ = try await account.deleteAccount()
                dismiss()
            } catch {
                if targetOwner == account.user?.id {
                    self.error = AppErrorText.message(error)
                }
            }
        }
    }
}

struct AboutSettings132: View {
    var body: some View {
        List {
            Section {
                HStack(spacing: 12) {
                    BojiBrandMark(size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("薄肌俱乐部")
                            .font(.system(size: ListMetrics.titleFontSize, weight: .semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                        Text("版本 \(Self.version)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                    Spacer()
                }
                .padding(.vertical, 6)
                .clubSettingsRowChrome()
                .clubSettingsRowDivider()

                Link(destination: URL(string: "https://beian.miit.gov.cn/")!) {
                    AppListRow(symbol: "checkmark.seal", title: "App 备案号", showsChevron: false) {
                        Text("豫ICP备2026056517号-1A")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                }
                .clubSettingsRowChrome()
                .listRowSeparator(.hidden)
            }

            Section {
                ClubSettingsLink(symbol: "doc.text", title: "用户协议") { LegalDocumentView(document: .terms) }
                    .clubSettingsRowDivider()
                ClubSettingsLink(symbol: "hand.raised", title: "隐私政策") { LegalDocumentView(document: .privacy) }
                    .clubSettingsRowDivider()
                ClubSettingsLink(symbol: "creditcard", title: "购买与退款政策") { LegalDocumentView(document: .purchase) }
                    .clubSettingsRowDivider()
                ClubSettingsLink(symbol: "trash", title: "注销账号与数据删除") { LegalDocumentView(document: .deletion) }
                    .clubSettingsRowDivider()
                ClubSettingsLink(symbol: "sparkles", title: "AI 服务说明") { LegalDocumentView(document: .aiNotice) }
                    .clubSettingsRowDivider()
                ClubSettingsLink(symbol: "heart.text.square", title: "健康与运动风险提示") { LegalDocumentView(document: .healthDisclaimer) }
                    .clubSettingsRowDivider()
                ClubSettingsLink(symbol: "text.book.closed", title: "致谢与素材授权") { B180CreditsView() }
                    .clubSettingsRowDivider()
                #if DEBUG || BOJI_TESTFLIGHT
                ClubSettingsLink(symbol: "waveform.path.ecg", title: "同步与诊断") { DiagnosticsView130() }
                    .clubSettingsRowDivider()
                #else
                ClubSettingsLink(symbol: "waveform.path.ecg", title: "同步与诊断") { DiagnosticsView130() }
                    .listRowSeparator(.hidden)
                #endif
                #if DEBUG
                ClubSettingsLink(symbol: "speedometer", title: "卡顿监测") { BojiHitchMonitorView() }
                    .clubSettingsRowDivider()
                ClubSettingsLink(symbol: "wrench.and.screwdriver", title: "开发者调试") { BojiDeveloperDebugView() }
                    .listRowSeparator(.hidden)
                #elseif BOJI_TESTFLIGHT
                ClubSettingsLink(symbol: "speedometer", title: "卡顿监测") { BojiHitchMonitorView() }
                    .listRowSeparator(.hidden)
                #endif
            }
        }
        .clubSettingsListChrome()
        .listRowSeparator(.hidden)
        .navigationTitle("隐私与关于").navigationBarTitleDisplayMode(.inline)
    }

    static var version: String {
        let info = Bundle.main.infoDictionary ?? [:]
        return "\(info["CFBundleShortVersionString"] as? String ?? "—") (\(info["CFBundleVersion"] as? String ?? "—"))"
    }
}

struct ManagedPlanList: View {
    let focusDate: Date
    let initialCycleStart: String?
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var ai: AIService
    @State private var creation = false
    @State private var openInitial = false
    @State private var restored = false
    /// 训前预览倒计时跑完要直接进训练页。这一页原来没接 `onOpenWorkout`，
    /// 倒计时结束只是一次空调用，人就留在计划列表里，只能自己再去点「继续训练」。
    @State private var pendingWorkoutDate: Date?
    @State private var workout: ClubTrainingRoute?
    /// BUILD191 #13：「新建计划」选了哪种方式（AI / 自建周计划 / 计划广场）。
    @State private var newPlanRoute: BojiNewPlanRoute191?
    private var current: [ManagedPlan] { store.managedPlans.filter { !store.planIsEnded($0.id) && !store.planIsArchived($0.id) && (!store.supersededPlanIDs126.contains($0.id) || !store.cancellableDates(for: $0).isEmpty) } }
    private var history: [ManagedPlan] { store.managedPlans.filter { store.planIsEnded($0.id) || store.planIsArchived($0.id) || (store.supersededPlanIDs126.contains($0.id) && store.cancellableDates(for: $0).isEmpty) } }
    private var drafts: [AILocalJob] {
        ai.jobs.filter { ["generate_plan","parse_plan"].contains($0.request.kind) && $0.status == "succeeded" && !$0.consumed && $0.replacementID == nil && !store.hasAppliedAIJob($0.id) && !(store.state.deletedAIJobIDs ?? []).contains($0.id) }
    }
    var body: some View {
        ClubNavigationStack132 {
            List {
                // BUILD169：重排「我的计划」。原来是「当前计划 / 待采用的方案 / 历史计划」三个纯文字列表，
                // 每行只有标题和「2026-11-24 — 2026-12-21」这样的日期串，看不出进度，也不知道点进去能干什么。
                Section {
                    if current.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("还没有正在执行的计划").font(.headline)
                            Text("可以让 AI 排一份，或者编排计划、选一个训练包。").font(.subheadline).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 6)
                    }
                    ForEach(current) { plan in currentPlanCard(plan) }
                } header: { Text("正在执行") }
                if !drafts.isEmpty {
                    Section {
                        ForEach(drafts) { job in
                            NavigationLink {
                                PlanView(date: ClubDates.date(fromKey: job.request.date) ?? focusDate, initialMode: job.request.kind, initialJobID: job.id).clubPushDestination132()
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(job.request.kind == "parse_plan" ? "导入的计划" : "AI 排好的计划")
                                    Text("从 \(friendlyDate(job.request.date)) 开始，还没保存到日历").font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                            .swipeActions(edge: .trailing) {
                                Button("放弃", role: .destructive) { ai.discardPlanJob(job.id) }
                            }
                        }
                    } header: { Text("等你确认的方案") } footer: { Text("左滑可以放弃不想要的方案。") }
                }
                if !history.isEmpty {
                    Section("以前的计划") { ForEach(history) { plan in planRow(plan) } }
                }
                // BUILD191 #13：计划能分享、能发到计划广场了，列表里把广场相关的入口也放进来。
                if FeatureFlagService.shared.planSquareEnabled {
                    Section {
                        NavigationLink { BojiPlanSquareView190().clubPushDestination132() } label: {
                            Label("计划广场里我在练的", systemImage: "person.2.fill")
                        }
                        // BUILD195 #3：「我发布的计划」挪到计划广场里，不再出现在「我的计划」。
                    } header: { Text("计划广场") }
                }
                // BUILD191 #13：「新建计划」原来打开的是「开始训练」面板（标题就叫开始训练），和「建一份计划」对不上。
                // 现在直接给三种建计划的方式。
                Section {
                    BojiNewPlanMenu191(route: $newPlanRoute) {
                        Label("新建计划", systemImage: "plus")
                    }
                }
            }.clubManagementList132().navigationTitle("我的计划").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { DismissButton() } }
                // BUILD197-v13-fix：ManagedPlanList 是旧版「我的计划」（关掉 BojiRedesign194 才会看到），
                // 它本身是被 TrainingPlansView push 进来的。下面两处 sheet 原来没有重置环境值：
                //  · $newPlanRoute → BojiNewPlanDestination191：AI / 广场两种方式内部用 ClubNavigationStack132，
                //    编排方式用 BojiPlanWorkbench197（同样包 ClubNavigationStack132）——三种都会因为环境值
                //    leak 而建不出导航栏；
                //  · $workout → ClubNavigationStack132 { WorkoutView }：训练页同样会没有标题和「关闭」按钮。
                // PlanCreationSheet 本身不用 ClubNavigationStack132，不在这次修复范围（和训练页开训主流程
                // 共用的那个已知风险点一致，故意没动，见下文「发现但没有动」）。
                .sheet(item: $newPlanRoute) { route in
                    BojiNewPlanDestination191(route: route, date: max(focusDate, Date()))
                        .environment(\.clubEmbeddedNavigation132, false)
                        .environment(\.clubPushed132, false)
                }
                .sheet(isPresented: $creation, onDismiss: {
                    guard let pending = pendingWorkoutDate else { return }
                    pendingWorkoutDate = nil
                    workout = ClubTrainingRoute(date: pending)
                }) {
                    PlanCreationSheet(date: max(focusDate, Date()), onOpenWorkout: {
                        pendingWorkoutDate = max(focusDate, Date())
                    })
                }
                .sheet(item: $workout) { route in
                    ClubNavigationStack132 {
                        WorkoutView(selectedDate: .constant(route.date), focused: true)
                            .toolbar { ToolbarItem(placement: .cancellationAction) { DismissButton() } }
                    }
                    .environment(\.clubEmbeddedNavigation132, false)
                    .environment(\.clubPushed132, false)
                }
                .navigationDestination(isPresented: $openInitial) { ManagedPlanDetail132(focusDate: focusDate, initialCycleStart: initialCycleStart).clubPushDestination132() }
                .task { if !restored { restored = true; openInitial = initialCycleStart != nil } }
        }
    }
    private func friendlyDate(_ key: String) -> String {
        ClubDates.date(fromKey: key).map { ClubDates.label($0, format: "M月d日") } ?? key
    }

    /// 正在执行的计划：进度、下一次训练、入口一目了然。
    private func currentPlanCard(_ plan: ManagedPlan) -> some View {
        // BUILD181：计划进度原来用「当天有任意已确认训练」兜底，会把与计划无关的临时训练
        // 也算成计划训练日，导致进度虚高、下一次训练判断错乱。现在分母只认本计划的训练日，
        // 分子只认其中真正含有效完成组的日子，口径一致、互不打架。
        func plannedExercises(_ key: String) -> [Exercise] {
            guard let day = store.state.days[key] else { return [] }
            return store.exercises(in: day, ownedBy: plan)
        }
        func planDone(_ key: String) -> Bool {
            plannedExercises(key).contains { $0.sets.contains { $0.validCompletion } }
        }
        let trainingDates = plan.dates.filter { !plannedExercises($0).isEmpty }
        let done = trainingDates.filter { planDone($0) }.count
        let today = ClubDates.key(Date())
        let next = trainingDates.first { $0 >= today && !planDone($0) }
        let progress = trainingDates.isEmpty ? 0 : Double(done) / Double(trainingDates.count)
        return NavigationLink {
            ManagedPlanDetail132(initialPlanID132: plan.id, focusDate: focusDate, initialCycleStart: initialCycleStart).clubPushDestination132()
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text(plan.version.title).font(.headline).foregroundStyle(BojiColor.textPrimary).lineLimit(2)
                    Spacer()
                    Text(plan.sourceLabel)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                        .foregroundStyle(BojiColor.textSecondary)
                }
                Text(plan.range).font(.subheadline).foregroundStyle(BojiColor.textSecondary)
                ProgressView(value: progress)
                    .tint(BojiColor.emerald)
                HStack {
                    Text("已练 \(done) / \(trainingDates.count) 次").font(.caption.weight(.semibold).monospacedDigit())
                    Spacer()
                    Text(next.map { "下一次：\(friendlyDate($0))" } ?? (trainingDates.isEmpty ? "" : "这份计划练完了"))
                        .font(.caption)
                        .foregroundStyle(BojiColor.textSecondary)
                }
            }
            .padding(.vertical, 6)
        }
    }

    private func planRow(_ plan: ManagedPlan) -> some View {
        NavigationLink {
            ManagedPlanDetail132(initialPlanID132: plan.id, focusDate: focusDate, initialCycleStart: initialCycleStart).clubPushDestination132()
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(plan.version.title)
                Text(plan.range).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}

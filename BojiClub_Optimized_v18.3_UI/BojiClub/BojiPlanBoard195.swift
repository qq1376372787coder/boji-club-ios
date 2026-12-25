import SwiftUI
import UIKit

// MARK: - BUILD197-v16：「我的计划」（100% iOS 原生设计体系 v3 重构）
//
// 严格对齐全 App 设计体系（BojiDesignSystem196）：
//  · L0 页面底：Color.appBackground（系统分组灰底）
//  · L1 内容卡：BojiCard（实色 cardSurface，27pt 连续圆角，无投影，深色 6% 细描边）
//  · 零黑底霓虹渐变、零彩色标签墙、零 AI 味大圆角四宫格抽屉
//  · 信息流像 Apple 日历 + Apple 健身：
//    1. 右上角原生「+」Menu（BojiNewPlanMenu191）直接建计划 / 去广场 / AI 排计划
//    2. 当前计划与本周日程合并在一张清爽的 BojiCard 内：顶部标题进度 + 原生发丝线 + 7 日单行日历条
//    3. 下方紧接选中日详情 BojiCard：标准动作列表行 + 主操作按钮（开始训练 / 调期 / 编辑）
//    4. 计划包横滑列表（与计划广场同款极简 Editorial 封面）+ 待确认草稿与历史计划原生分组列表
//    5. 跨周调期直接用 iOS 原生图形日历 DatePicker(.graphical)

enum BojiMagnetTone195 {
    static func color(_ family: BojiPackFamily) -> Color {
        switch family {
        case .push: return Color(red: 0.78, green: 0.36, blue: 0.30)
        case .pull: return Color(red: 0.26, green: 0.48, blue: 0.74)
        case .legs: return Color(red: 0.72, green: 0.54, blue: 0.22)
        case .core: return Color(red: 0.26, green: 0.56, blue: 0.42)
        case .cardio: return Color(red: 0.28, green: 0.56, blue: 0.66)
        }
    }

    static func label(_ family: BojiPackFamily) -> String {
        switch family {
        case .push: return "推"
        case .pull: return "拉"
        case .legs: return "腿"
        case .core: return "核心"
        case .cardio: return "有氧"
        }
    }

    static func family(_ exercises: [Exercise]) -> BojiPackFamily {
        if !exercises.isEmpty, exercises.allSatisfy(\.isCardioExercise) { return .cardio }
        var count: [String: Int] = [:]
        for exercise in exercises where !exercise.isCardioExercise {
            count[exercise.muscle, default: 0] += max(1, exercise.sets.count)
        }
        let ranked = count.sorted { $0.value > $1.value }.map(\.key)
        return BojiPackFamily.of(parts: ranked.isEmpty ? exercises.map(\.muscle) : ranked)
    }

    static func focus(_ exercises: [Exercise]) -> String {
        guard !exercises.isEmpty else { return "休息日" }
        if exercises.allSatisfy(\.isCardioExercise) { return "有氧训练" }
        var counts: [String: Int] = [:]
        for ex in exercises where !ex.isCardioExercise {
            let m = ex.muscle.trimmingCharacters(in: .whitespacesAndNewlines)
            if !m.isEmpty { counts[m, default: 0] += max(1, ex.sets.count) }
        }
        let top = counts.sorted { $0.value > $1.value }.prefix(2).map(\.key)
        if !top.isEmpty { return top.joined(separator: "  ") }
        return label(family(exercises)) + "训练"
    }
}

struct BojiPlanBoardView195: View {
    let focusDate: Date
    var initialCycleStart: String? = nil
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var ai: AIService
    @EnvironmentObject private var membership: MembershipService
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme

    @State private var selectedDate: Date = Date()
    @State private var calendarExpanded = false
    @State private var showAllExercises = false
    @State private var rescheduleSourceKey: String?
    @State private var pendingMove: PendingMove?
    @State private var busy = false
    @State private var error: String?
    @State private var newPlanRoute: BojiNewPlanRoute191?
    @State private var presetForNew: BojiPlanComposerModel196.SplitPreset?
    @State private var previewPack: BojiPlanPack197?
    @State private var previewDay: ClubTrainingRoute?
    @State private var editRoute: PlanEditRoute126?
    @State private var publishing = false
    @State private var publishSourcePlan: BojiSharedPlan190?
    @State private var showScanner = false
    @State private var pendingAction: String?
    @State private var chosenPlanID: String?
    @State private var dayRoute: BojiPlanDayRoute196?
    @State private var openFullCycle = false
    @State private var pendingDeleteHistoryPlan: ManagedPlan?
    /// BUILD216 #4：当用户已有进行中的计划时，从「我的计划包」一键应用前先确认是否替换当前计划。
    @State private var pendingVaultApply: BojiPlanPack197?
    /// v18.4：历史计划删除延迟 6 秒落盘（撤销时直接取消任务，避免过早写入 deleted 触发云端并集复活或覆盖新记录）。
    @State private var deferredDeletedPlanIDs: Set<String> = []
    @State private var deferredDeleteTasks: [String: Task<Void, Never>] = [:]
    @ObservedObject private var planVault197 = BojiPlanPackVault197.shared
    @State private var sharePack197: BojiPlanPack197?
    /// v18：空态下方展示计划广场的官方精选。
    @EnvironmentObject private var account: AccountService
    @StateObject private var featuredModel = BojiPlanSquareModel190()

    struct PendingMove: Identifiable {
        let id = UUID()
        let source: String
        let target: String
        let soft: Bool
        let canSwap: Bool
        let canCascade: Bool
    }

    private enum MoveMode {
        case insertShift, insertShiftCascade, swap, replace, push
    }

    // MARK: 数据源

    private var currentPlans: [ManagedPlan] {
        store.managedPlans.filter {
            !store.planIsEnded($0.id)
                && !store.planIsArchived($0.id)
                && (!store.supersededPlanIDs126.contains($0.id) || !store.cancellableDates(for: $0).isEmpty)
        }
    }

    private var history: [ManagedPlan] {
        store.managedPlans.filter {
            !deferredDeletedPlanIDs.contains($0.id) && (
                store.planIsEnded($0.id)
                    || store.planIsArchived($0.id)
                    || (store.supersededPlanIDs126.contains($0.id) && store.cancellableDates(for: $0).isEmpty)
            )
        }
    }

    private var drafts: [AILocalJob] {
        ai.jobs.filter {
            ["generate_plan", "parse_plan"].contains($0.request.kind)
                && $0.status == "succeeded"
                && !$0.consumed
                && $0.replacementID == nil
                && !store.hasAppliedAIJob($0.id)
                && !(store.state.deletedAIJobIDs ?? []).contains($0.id)
        }
    }

    private var active: ManagedPlan? {
        currentPlans.first { $0.id == chosenPlanID }
            ?? currentPlans.first { $0.dates.contains(initialCycleStart ?? ClubDates.key(focusDate)) }
            ?? currentPlans.first
    }

    private var todayKey: String { ClubDates.key(Date()) }
    private var selectedDayKey: String { ClubDates.key(selectedDate) }

    private func planned(_ key: String, in plan: ManagedPlan) -> [Exercise] {
        guard let day = store.state.days[key] else { return [] }
        return store.exercises(in: day, ownedBy: plan)
    }

    private func plannedAny(_ key: String) -> [Exercise] {
        guard let day = store.state.days[key] else { return [] }
        return PlanMembership.plannedExercises(day, dateKey: key)
    }

    private func done(_ key: String, in plan: ManagedPlan) -> Bool {
        planned(key, in: plan).contains { $0.sets.contains { $0.validCompletion } }
    }

    private func doneAny(_ key: String) -> Bool {
        let list = plannedAny(key)
        return !list.isEmpty && list.contains { $0.sets.contains { $0.validCompletion } }
    }

    private var hairline: Color { Color(uiColor: .separator) }
    private var hairlineHeight: CGFloat { 1 / UIScreen.main.scale }

    // MARK: 视图

    var body: some View { boardAlerts }

    /// body 的修饰链有二十多个 .sheet / .alert / .bojiPush，一次推断会超时；按层拆成几个属性。
    private var boardRoot: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let plan = active {
                    activePlanHubCard(plan)
                    if let missed = plan.dates.last(where: { key in
                        guard key < todayKey, let day = store.state.days[key] else { return false }
                        return !PlanAdoptionRules.isProtected(day) && !day.hasUnconfirmedTraining && !planned(key, in: plan).isEmpty && day.exercises.allSatisfy({ $0.planID == plan.id && !$0.sets.contains(where: { $0.actualEntered == true }) }) && day.movedFromDate == nil && day.plannedMoveDestination == nil
                    }) {
                        let missedLabel = ClubDates.date(fromKey: missed).map { ClubDates.label($0, format: "M月d日") } ?? missed
                        BojiCard(padding: BojiDS3.Space.card) {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("有未练的计划安排")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(BojiColor.textPrimary)
                                    Text("可以把 \(missedLabel) 的课表挪到今天接着练")
                                        .font(.caption)
                                        .foregroundStyle(BojiColor.textSecondary)
                                }
                                Spacer(minLength: 8)
                                Button("移到今天") {
                                    BojiHaptics.selection()
                                    requestMove(from: missed, to: todayKey)
                                }
                                .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .small))
                            }
                        }
                    }
                } else {
                    emptyStateView
                }

                if !planVault197.packs.isEmpty {
                    packsSection
                }

                if FeatureFlagService.shared.planSquareEnabled && active != nil {
                    plazaShortcutCard
                }

                if !drafts.isEmpty {
                    draftsSection
                }

                if !history.isEmpty {
                    historySection
                }
            }
            .padding(.horizontal, BojiDS3.Space.page)
            .padding(.top, 8)
            .padding(.bottom, 48)
        }
        .scrollIndicators(.hidden)
        .background(Color.appBackground.ignoresSafeArea())
        .navigationTitle("我的计划")
        .navigationBarTitleDisplayMode(.large)
    }

    private var boardNavigation: some View {
        boardRoot
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if active != nil && FeatureFlagService.shared.planSquareEnabled {
                    Button {
                        BojiHaptics.selection()
                        newPlanRoute = .square
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "square.grid.2x2")
                                .font(.system(size: 13, weight: .semibold))
                            Text("广场")
                                .font(.footnote.weight(.semibold))
                        }
                    }
                    .accessibilityLabel("计划广场")
                }

                Button {
                    BojiHaptics.tick()
                    showScanner = true
                } label: {
                    Image(systemName: "qrcode.viewfinder")
                }
                .accessibilityLabel("扫一扫导入计划")

                if active != nil {
                    BojiNewPlanMenu191(route: $newPlanRoute) {
                        Image(systemName: "plus")
                    }
                }
            }
        }
        .bojiUniversalScanSheet(isPresented: $showScanner)
        .onAppear {
            if let initialKey = initialCycleStart, let d = ClubDates.date(fromKey: initialKey) {
                selectedDate = d
            } else {
                selectedDate = focusDate
            }
        }
        .bojiOnChange(of: selectedDate) { _, _ in
            showAllExercises = false
        }
        .navigationDestination(isPresented: $openFullCycle) {
            if let plan = active {
                ManagedPlanDetail132(
                    initialPlanID132: plan.id,
                    focusDate: focusDate,
                    initialCycleStart: initialCycleStart
                )
                .clubPushDestination132()
            }
        }
        .bojiPush(item: $newPlanRoute) { route in
            BojiNewPlanDestination191(route: route, date: max(Date(), focusDate), preset: presetForNew)
        }
        .bojiOnChange(of: newPlanRoute?.id) { _, id in if id == nil { presetForNew = nil } }
        .bojiPush(isPresented: $publishing) {
            BojiPlanComposer190(sourcePlan: publishSourcePlan)
        }
        .bojiOnChange(of: publishing) { _, showing in if !showing { publishSourcePlan = nil } }
        .bojiPush(item: $editRoute) { route in
            ManagedPlanEditor126(plan: route.plan, initialDate: route.date) { _ in }
        }
        .bojiPush(item: $dayRoute) { route in
            BojiPlanDayPage196(
                dateKey: route.key,
                planID: active?.id,
                onStart: { date in
                    dayRoute = nil
                    previewDay = ClubTrainingRoute(date: date)
                },
                onEdit: { plan, key in
                    dayRoute = nil
                    editRoute = PlanEditRoute126(plan: plan, date: key)
                }
            )
        }
    }

    private var boardSheets: some View {
        boardNavigation
        .sheet(isPresented: Binding(
            get: { rescheduleSourceKey != nil },
            set: { if !$0 { rescheduleSourceKey = nil } }
        )) {
            if let sourceKey = rescheduleSourceKey {
                BojiPlanRescheduleSheet(
                    sourceKey: sourceKey,
                    plan: active
                ) { targetKey in
                    rescheduleSourceKey = nil
                    requestMove(from: sourceKey, to: targetKey)
                }
            }
        }
        .sheet(item: $previewPack) { pack in
            BojiPlanPackPreviewSheet(
                pack: pack,
                onApply: {
                    previewPack = nil
                    requestApplyVaultPack(pack)
                },
                onShare: {
                    previewPack = nil
                    sharePack197 = pack
                },
                onPublish: FeatureFlagService.shared.planSquareEnabled ? {
                    previewPack = nil
                    publishSourcePlan = pack.sharedPlan
                    publishing = true
                } : nil,
                onDelete: {
                    previewPack = nil
                    planVault197.delete(id: pack.id)
                    BojiToastCenter.shared.show("已删除计划包")
                }
            )
        }
        .sheet(item: $sharePack197) { pack in
            BojiPlanShareSheet197(
                title: pack.title,
                planID: pack.sharedPlan.isLoop ? pack.id : (pack.sourceID ?? pack.id),
                sharedPlan: pack.sharedPlan,
                authorName: store.state.profile.nickname.isEmpty ? "薄肌成员" : store.state.profile.nickname,
                coverPhotoURL: pack.coverPhotoURL,
                initialPhoto: BojiPlanLocalCoverStore197.shared.image(for: pack.id)
            )
        }
        .fullScreenCover(item: $previewDay) { route in
            ClubNavigationStack132 {
                WorkoutView(selectedDate: .constant(route.date), focused: true)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { DismissButton() } }
            }
            .environment(\.clubEmbeddedNavigation132, false)
            .environment(\.clubPushed132, false)
        }
    }

    private var boardAlerts: some View {
        boardSheets
        .alert(moveTitle, isPresented: Binding(get: { pendingMove != nil }, set: { if !$0 { pendingMove = nil } }), presenting: pendingMove) { move in
            if move.soft {
                if move.canSwap {
                    if move.canCascade {
                        Button("插入并顺延平移（仅区间）") { executeMove(move, mode: .insertShift) }
                        Button("插入并整体顺延（含后续）") { executeMove(move, mode: .insertShiftCascade) }
                    } else {
                        Button("插入并顺延平移") { executeMove(move, mode: .insertShift) }
                    }
                    Button("对调两天安排") { executeMove(move, mode: .swap) }
                } else {
                    Button("保留两天并顺延") { executeMove(move, mode: .push) }
                }
                Button("替换那天安排", role: .destructive) { executeMove(move, mode: .replace) }
            } else {
                Button("确认调整") { executeMove(move, mode: .push) }
            }
            Button("取消", role: .cancel) { pendingMove = nil }
        } message: { _ in
            Text(moveMessage)
        }
        .confirmationDialog(
            "你现在有一份进行中的计划",
            isPresented: Binding(get: { pendingVaultApply != nil }, set: { if !$0 { pendingVaultApply = nil } }),
            titleVisibility: .visible,
            presenting: pendingVaultApply
        ) { pack in
            Button("从今天起替换当前计划", role: .destructive) {
                pendingVaultApply = nil
                applyVaultPackToCalendar(pack, replaceCurrent: true)
            }
            Button("保留已有安排并顺延") {
                pendingVaultApply = nil
                applyVaultPackToCalendar(pack, replaceCurrent: false)
            }
            Button("取消", role: .cancel) { pendingVaultApply = nil }
        } message: { pack in
            Text("把「\(pack.title)」从今天开始写入日历，已完成的训练记录会完整保留。")
        }
        .alert(actionTitle, isPresented: Binding(get: { pendingAction != nil }, set: { if !$0 { pendingAction = nil } })) {
            if let action = pendingAction, let plan = active {
                Button(actionConfirmTitle(action), role: .destructive) {
                    runPlanAction(action, plan: plan)
                }
            }
            Button("取消", role: .cancel) { pendingAction = nil }
        } message: {
            Text(actionMessage)
        }
        .alert(
            "删除历史计划",
            isPresented: Binding(get: { pendingDeleteHistoryPlan != nil }, set: { if !$0 { pendingDeleteHistoryPlan = nil } }),
            presenting: pendingDeleteHistoryPlan
        ) { plan in
            Button("删除「\(plan.version.title)」", role: .destructive) {
                deleteHistoryPlan(plan)
            }
            Button("取消", role: .cancel) { pendingDeleteHistoryPlan = nil }
        } message: { _ in
            Text("仅从历史计划列表移除，已完成的训练记录仍会完整保留。")
        }
        .alert("操作未完成", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("知道了", role: .cancel) { error = nil }
        } message: { Text(error ?? "") }
        .onDisappear { flushDeferredHistoryDeletes() }
    }

    // MARK: ① 当前计划一体化中枢卡（标题 + 方案 A 右上极简图标组 + 进度 + 日历 + 当日动作合为一张白卡）

    private func activePlanHubCard(_ plan: ManagedPlan) -> some View {
        let trainingKeys = plan.dates.filter { !planned($0, in: plan).isEmpty }
        let completedCount = trainingKeys.filter { done($0, in: plan) }.count
        let totalCount = trainingKeys.count
        let progress = totalCount > 0 ? Double(completedCount) / Double(totalCount) : 0
        let totalWeeks = max(1, Int(ceil(Double(max(1, plan.dates.count)) / 7.0)))
        let currentWeek: Int = {
            guard let first = plan.dates.first, let d0 = ClubDates.date(fromKey: first) else { return 1 }
            let diff = ClubDates.calendar.dateComponents([.day], from: ClubDates.calendar.startOfDay(for: d0), to: ClubDates.calendar.startOfDay(for: Date())).day ?? 0
            return min(totalWeeks, max(1, diff / 7 + 1))
        }()

        let key = selectedDayKey
        let date = ClubDates.date(fromKey: key) ?? Date()
        let planOwned = planned(key, in: plan)
        let exercises = planOwned.isEmpty ? plannedAny(key) : planOwned
        let isToday = key == todayKey
        let isPast = key < todayKey
        let isDone = doneAny(key)
        let dayStatus = PlanDayStatus.resolve(date: date, state: store.state)
        let movedDestination: String? = {
            if case .moved(let dest) = dayStatus { return dest }
            return nil
        }()
        let isPlanRestDay = movedDestination == nil && (dayStatus == .restDay || (exercises.isEmpty && plan.dates.contains(key)))
        let totalSets = exercises.reduce(0) { $0 + max(1, $1.sets.count) }
        let dayLabel = isToday ? "今天" : ClubDates.label(date, format: "M月d日 EEEE")
        let focusTitle: String = {
            if !exercises.isEmpty { return BojiMagnetTone195.focus(exercises) }
            if let dest = movedDestination {
                let targetLabel = ClubDates.date(fromKey: dest).map { ClubDates.label($0, format: "M月d日") } ?? dest
                return "原计划已移至 \(targetLabel)"
            }
            return isPlanRestDay ? "休息日" : "无训练安排"
        }()
        let isLoopPlan: Bool = {
            let pattern = plan.version.planPattern ?? ""
            let firstNote = plan.version.notes?.first ?? ""
            return (pattern.contains("练") && pattern.contains("休")) || firstNote.contains("天一轮") || (firstNote.contains("练") && firstNote.contains("休"))
        }()

        return BojiCard(padding: BojiDS3.Space.card) {
            VStack(alignment: .leading, spacing: 14) {
                // 顶栏：计划名 + 进度副标 | 方案 A 右侧三枚 30pt 极简圆形按钮（分享 / 发广场 / 更多）
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        if currentPlans.count > 1 {
                            Menu {
                                ForEach(currentPlans) { item in
                                    Button {
                                        BojiHaptics.selection()
                                        chosenPlanID = item.id
                                    } label: {
                                        if item.id == plan.id {
                                            Label(item.version.title, systemImage: "checkmark")
                                        } else {
                                            Text(item.version.title)
                                        }
                                    }
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    Text(plan.version.title)
                                        .font(.title3.weight(.semibold))
                                        .foregroundStyle(BojiColor.textPrimary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                    Image(systemName: "chevron.up.chevron.down")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(BojiColor.textTertiary)
                                }
                            }
                            .buttonStyle(.plain)
                        } else {
                            Text(plan.version.title)
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(BojiColor.textPrimary)
                                .lineLimit(2)
                        }

                        Button {
                            BojiHaptics.selection()
                            openFullCycle = true
                        } label: {
                            HStack(spacing: 4) {
                                Text(isLoopPlan ? "共 \(plan.version.scopeDates.count) 天  已练 \(completedCount)/\(totalCount)" : "第 \(currentWeek)/\(totalWeeks) 周  已练 \(completedCount)/\(totalCount)")
                                    .font(.footnote.monospacedDigit())
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 9.5, weight: .bold))
                            }
                            .foregroundStyle(BojiColor.textSecondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("查看全周期")
                    }

                    Spacer(minLength: 6)

                    // 方案 A：克制轻量圆形图标组（不占首屏高度、危险操作收进更多菜单防误触）
                    HStack(spacing: 6) {
                        planIconChip(symbol: "square.and.arrow.up", label: "分享计划") {
                            BojiHaptics.tick()
                            shareCurrentPlan(plan)
                        }

                        if FeatureFlagService.shared.planSquareEnabled {
                            planIconChip(symbol: "paperplane", label: "发布到广场") {
                                BojiHaptics.tick()
                                publishCurrentPlan(plan)
                            }
                        }

                        Menu {
                            Button {
                                BojiHaptics.selection()
                                openFullCycle = true
                            } label: {
                                Label("查看全周期", systemImage: "calendar.day.timeline.left")
                            }

                            Button {
                                BojiHaptics.selection()
                                let targetKey = plan.dates.contains(selectedDayKey) ? selectedDayKey : (plan.dates.first { $0 >= todayKey } ?? plan.dates.first)
                                editRoute = PlanEditRoute126(plan: plan, date: targetKey)
                            } label: {
                                Label("编辑计划动作", systemImage: "pencil")
                            }

                            Divider()

                            Button(role: .destructive) {
                                BojiHaptics.warning()
                                pendingAction = "ended"
                            } label: {
                                Label("结束这份计划", systemImage: "stop.circle")
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(BojiColor.textSecondary)
                                .frame(width: 30, height: 30)
                                .background(BojiColor.brandMist, in: Circle())
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("更多计划操作")
                    }
                }

                // 极细 3pt 原生进度条
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(BojiColor.brandMist)
                        Capsule()
                            .fill(BojiColor.inkPrimary)
                            .frame(width: max(progress > 0 ? 5 : 0, geo.size.width * progress))
                    }
                }
                .frame(height: 3)

                // 复用训练页同一套周↔月日历
                PlanWeekCard(
                    selectedDate: $selectedDate,
                    monthExpanded: $calendarExpanded,
                    cycleTitle: nil,
                    cycleDetail: nil,
                    embedded: true
                )

                // 原生 0.5pt 发丝分隔线，无缝衔接下方选中日动作
                Rectangle()
                    .fill(hairline)
                    .frame(height: hairlineHeight)

                // 选中日部位与动作区（与上方日历同属一张白卡，强因果联动）
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .center, spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(dayLabel)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(BojiColor.textSecondary)
                                if isDone {
                                    Text("已完成")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(BojiSemantic.success)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1.5)
                                        .background(BojiSemantic.success.opacity(0.12), in: Capsule())
                                }
                            }
                            Text(focusTitle)
                                .font(.headline)
                                .foregroundStyle(BojiColor.textPrimary)
                        }
                        Spacer()
                        if !exercises.isEmpty {
                            Text("\(exercises.count) 动作  \(totalSets) 组")
                                .font(.footnote.monospacedDigit())
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                    }

                    if exercises.isEmpty {
                        if let dest = movedDestination {
                            let targetDate = ClubDates.date(fromKey: dest)
                            Text(isToday ? "今天的计划安排已经挪走，想练也可以随时自由开练。" : "这一天的计划安排已经移到别的日期。")
                                .font(.subheadline)
                                .foregroundStyle(BojiColor.textSecondary)

                            HStack(spacing: 10) {
                                if !isPast {
                                    Button {
                                        BojiHaptics.light()
                                        previewDay = ClubTrainingRoute(date: date)
                                    } label: {
                                        Text(isToday ? "开始自由训练" : "安排自由训练")
                                    }
                                    .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .regular, fillsWidth: true))
                                }
                                if let targetDate {
                                    Button {
                                        BojiHaptics.selection()
                                        selectedDate = targetDate
                                    } label: {
                                        Text("查看去向")
                                    }
                                    .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .regular, fillsWidth: true))
                                }
                            }
                            .clubGlassGroup(spacing: 10)
                        } else {
                            Text(isPlanRestDay
                                 ? (isToday ? "今天是计划休息日，让肌肉充分恢复。" : "这一天是计划休息日，未安排训练。")
                                 : "这一天不在当前计划安排内。")
                                .font(.subheadline)
                                .foregroundStyle(BojiColor.textSecondary)

                            HStack(spacing: 10) {
                                Button {
                                    BojiHaptics.selection()
                                    openFullCycle = true
                                } label: {
                                    Text("查看全周期")
                                }
                                .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .regular, fillsWidth: true))

                                if !isPast {
                                    Button {
                                        BojiHaptics.selection()
                                        editRoute = PlanEditRoute126(plan: plan, date: key)
                                    } label: {
                                        Text("加练添加动作")
                                    }
                                    .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .regular, fillsWidth: true))
                                }
                            }
                            .clubGlassGroup(spacing: 10)
                        }
                    } else {
                        let limit = showAllExercises ? exercises.count : min(4, exercises.count)
                        VStack(spacing: 0) {
                            ForEach(Array(exercises.prefix(limit).enumerated()), id: \.element.id) { idx, ex in
                                HStack(spacing: 12) {
                                    BojiPreviewExerciseThumb(exercise: ex, index: idx, size: 38)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(ex.displayName)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(BojiColor.textPrimary)
                                            .lineLimit(1)
                                        Text(exerciseSummary(ex))
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(BojiColor.textSecondary)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 6)
                                    if ex.sets.contains(where: { $0.validCompletion }) {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.system(size: 17))
                                            .foregroundStyle(BojiSemantic.success)
                                    }
                                }
                                .padding(.vertical, 8.5)
                                .overlay(alignment: .bottom) {
                                    if idx < limit - 1 {
                                        Rectangle()
                                            .fill(hairline)
                                            .frame(height: hairlineHeight)
                                            .padding(.leading, 50)
                                    }
                                }
                            }
                        }

                        if exercises.count > 4 {
                            Button {
                                BojiHaptics.tick()
                                withAnimation(BojiDS3.Motion.quick(reduceMotion)) {
                                    showAllExercises.toggle()
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Text(showAllExercises ? "收起动作列表" : "展开全部 \(exercises.count) 个动作")
                                    Image(systemName: showAllExercises ? "chevron.up" : "chevron.down")
                                        .font(.system(size: 11, weight: .semibold))
                                }
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(BojiColor.textSecondary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 3)
                            }
                            .buttonStyle(.plain)
                        }

                        VStack(spacing: 10) {
                            if isToday && !isDone {
                                Button {
                                    BojiHaptics.light()
                                    previewDay = ClubTrainingRoute(date: date)
                                } label: {
                                    Text("开始今日训练")
                                }
                                .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .large, fillsWidth: true))
                            } else if !isPast && !isDone {
                                Button {
                                    BojiHaptics.light()
                                    previewDay = ClubTrainingRoute(date: date)
                                } label: {
                                    Text("进入当天训练")
                                }
                                .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .large, fillsWidth: true))
                            } else {
                                Button {
                                    BojiHaptics.selection()
                                    dayRoute = BojiPlanDayRoute196(key: key)
                                } label: {
                                    Text("查看训练详情")
                                }
                                .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .regular, fillsWidth: true))
                            }

                            if !isPast && !isDone {
                                HStack(spacing: 10) {
                                    Button {
                                        BojiHaptics.selection()
                                        rescheduleSourceKey = key
                                    } label: {
                                        Label("换一天练", systemImage: "calendar.badge.clock")
                                    }
                                    .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .regular, fillsWidth: true))

                                    Button {
                                        BojiHaptics.selection()
                                        editRoute = PlanEditRoute126(plan: plan, date: key)
                                    } label: {
                                        Label("编辑动作", systemImage: "pencil")
                                    }
                                    .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .regular, fillsWidth: true))
                                }
                                .clubGlassGroup(spacing: 10)
                            }
                        }
                        .padding(.top, 2)
                    }
                }
            }
        }
    }

    private func planIconChip(symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(BojiColor.textPrimary)
                .frame(width: 30, height: 30)
                .background(BojiColor.brandMist, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.bojiTap)
        .accessibilityLabel(label)
    }

    private var plazaShortcutCard: some View {
        Button {
            BojiHaptics.selection()
            newPlanRoute = .square
        } label: {
            BojiCard(padding: BojiDS3.Space.card) {
                HStack(spacing: 12) {
                    Image(systemName: "square.grid.2x2")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .frame(width: 38, height: 38)
                        .background(BojiColor.brandMist, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("逛计划广场")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                        Text("看看官方精选、社群热门排行与最新分化")
                            .font(.caption)
                            .foregroundStyle(BojiColor.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(BojiColor.textTertiary)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func exerciseSummary(_ ex: Exercise) -> String {
        if ex.isCardioExercise {
            let mins = max(1, (ex.cardioDurationSeconds ?? 1200) / 60)
            return "有氧  约 \(mins) 分钟"
        }
        let sets = max(1, ex.sets.count)
        let reps = ex.sets.first?.reps ?? 10
        let w = ex.sets.first?.weight ?? 0
        if w > 0 {
            return "\(sets) 组 × \(reps) 次  \(w.formatted(.number.precision(.fractionLength(0...1)))) kg"
        }
        return "\(sets) 组 × \(reps) 次"
    }

    // MARK: ③ 空态（v18：一张「本周骨架」主卡 + 原生列表行 + 广场精选，不再三张同权重卡片并排）
    //
    // 原来：灰方块里放 sparkles 图标 + 口号 + 三个无信息量的胶囊 + 深灰胶囊按钮，下面两张同样大小的卡，再往下半屏空白。
    // 现在：主卡直接画出「排好之后这里长什么样」（一周 7 格，训练日虚线占位），只留一个主按钮；
    // 次要入口降级成列表行；空出来的下半屏用计划广场的真实官方计划填上。

    private var emptyStateView: some View {
        VStack(alignment: .leading, spacing: 24) {
            BojiCard(padding: 20) {
                VStack(alignment: .leading, spacing: 20) {
                    emptyWeekSkeleton
                    VStack(alignment: .leading, spacing: 4) {
                        Text("这周还没有计划")
                            .font(BojiType.title)
                            .foregroundStyle(BojiColor.textPrimary)
                        Text("排好之后，每天打开就知道练什么")
                            .font(BojiType.secondary)
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                    Button {
                        BojiHaptics.light()
                        EnvelopePresenter.shared.requireAccess(.generatePlan, hasAccess: membership.hasMemberAccess) {
                            newPlanRoute = .ai
                        }
                    } label: {
                        Label("用 AI 生成计划", systemImage: "sparkles")
                    }
                    .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .large, fillsWidth: true))
                }
            }

            BojiCard(padding: 0) {
                VStack(spacing: 0) {
                    emptyActionRow(symbol: "slider.horizontal.3", title: "自己编排", subtitle: "定分化，挑动作") {
                        BojiHaptics.selection()
                        EnvelopePresenter.shared.requireAccess(.editPlan, hasAccess: membership.hasMemberAccess) {
                            presetForNew = nil
                            newPlanRoute = .weekly
                        }
                    }
                    if FeatureFlagService.shared.planSquareEnabled {
                        Rectangle()
                            .fill(BojiColor.listDivider)
                            .frame(height: ListMetrics.hairline)
                            .padding(.leading, 58)
                        emptyActionRow(symbol: "square.grid.2x2", title: "从计划广场挑", subtitle: "直接套用经典课表") {
                            BojiHaptics.selection()
                            newPlanRoute = .square
                        }
                    }
                }
            }

            if FeatureFlagService.shared.planSquareEnabled {
                emptyFeaturedPlans
            }
        }
        .task {
            guard FeatureFlagService.shared.planSquareEnabled, featuredModel.phase == .idle else { return }
            await featuredModel.load(account: account)
        }
    }

    /// 一周 7 格的骨架：今天加粗，示意的训练日（一 / 三 / 五）虚线占位。
    private var emptyWeekSkeleton: some View {
        let names = ["一", "二", "三", "四", "五", "六", "日"]
        let today = (ClubDates.calendar.component(.weekday, from: Date()) + 5) % 7
        let pattern: Set<Int> = [0, 2, 4]
        return HStack(spacing: 6) {
            ForEach(0..<7, id: \.self) { i in
                let isTrain = pattern.contains(i)
                VStack(spacing: 8) {
                    Text(names[i])
                        .font(.system(size: 13, weight: i == today ? .bold : .regular))
                        .foregroundStyle(i == today ? BojiColor.textPrimary : BojiColor.textTertiary)
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(isTrain ? Color.primary.opacity(0.04) : Color.clear)
                        if isTrain {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(BojiColor.textTertiary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        } else {
                            Circle()
                                .fill(BojiColor.textTertiary.opacity(0.35))
                                .frame(width: 4, height: 4)
                        }
                    }
                    .frame(height: 48)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .accessibilityHidden(true)
    }

    private func emptyActionRow(symbol: String, title: String, subtitle: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(BojiColor.textPrimary)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(BojiType.body)
                        .foregroundStyle(BojiColor.textPrimary)
                    Text(subtitle)
                        .font(BojiType.caption)
                        .foregroundStyle(BojiColor.textSecondary)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(BojiColor.textTertiary)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(.bojiTap)
    }

    /// 广场里的官方计划：真实内容，横向滑动，点开即详情。
    @ViewBuilder
    private var emptyFeaturedPlans: some View {
        let official = Array(featuredModel.plans.filter(\.official).prefix(8))
        if !official.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("官方精选")
                        .font(BojiType.headline)
                        .foregroundStyle(BojiColor.textPrimary)
                    Spacer()
                    Button {
                        BojiHaptics.selection()
                        newPlanRoute = .square
                    } label: {
                        Text("全部")
                            .font(BojiType.secondary)
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                    .buttonStyle(.bojiTap)
                }
                .padding(.horizontal, 4)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(official) { card in
                            NavigationLink {
                                BojiPlanDetailView190(card: card)
                                    .clubPushDestination132()
                                    .toolbar(.hidden, for: .tabBar)
                            } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    BojiPlanPoster197(card: card, compact: true)
                                        .frame(width: 148, height: 188)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(card.title)
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundStyle(BojiColor.textPrimary)
                                            .lineLimit(1)
                                        Text("\(card.plan.detectedRhythmShort)  \(card.plan.span215)")
                                            .font(BojiType.metric(13, .regular))
                                            .foregroundStyle(BojiColor.textSecondary)
                                    }
                                    .padding(.horizontal, 2)
                                }
                                .frame(width: 148, alignment: .leading)
                            }
                            .buttonStyle(.bojiTap)
                        }
                    }
                    .padding(.horizontal, BojiDS3.Space.page)
                }
                .padding(.horizontal, -BojiDS3.Space.page)
            }
        }
    }

    // MARK: ④ 我的计划包（与计划广场同源的极简封面流）

    private var packsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                BojiSectionLabel(title: "我的计划包")
                Spacer()
                Text("\(planVault197.packs.count) 套")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(BojiColor.textTertiary)
                    .padding(.trailing, 4)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(planVault197.packs) { pack in
                        Button {
                            BojiHaptics.selection()
                            previewPack = pack
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                BojiPlanPoster197(pack: pack, compact: true)
                                    .frame(width: 152, height: 176)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(pack.title)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(BojiColor.textPrimary)
                                        .lineLimit(1)
                                    Text("\(pack.sharedPlan.detectedRhythmShort)  \(pack.sharedPlan.span215)")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(BojiColor.textSecondary)
                                }
                                .padding(.horizontal, 2)
                            }
                            .frame(width: 152, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, BojiDS3.Space.page)
            }
            .padding(.horizontal, -BojiDS3.Space.page)
        }
    }

    // MARK: ⑤ 待确认草稿 & 历史计划（纯正原生分组列表卡）

    private var draftsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            BojiSectionLabel(title: "待确认草稿")
            BojiCard(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(drafts.enumerated()), id: \.element.id) { idx, job in
                        NavigationLink {
                            PlanView(date: ClubDates.date(fromKey: job.request.date) ?? focusDate, initialMode: job.request.kind, initialJobID: job.id)
                                .clubPushDestination132()
                                .toolbar(.hidden, for: .tabBar)
                        } label: {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(job.request.kind == "parse_plan" ? "导入的计划待确认" : "AI 排好了一份计划")
                                        .font(.body.weight(.medium))
                                        .foregroundStyle(BojiColor.textPrimary)
                                        .lineLimit(1)
                                    Text("确认后才会排进日程")
                                        .font(.footnote)
                                        .foregroundStyle(BojiColor.textSecondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(BojiColor.textTertiary)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 13)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if idx < drafts.count - 1 {
                            Rectangle().fill(hairline).frame(height: hairlineHeight).padding(.leading, 16)
                        }
                    }
                }
            }
        }
    }

    private var historySection: some View {
        let items = Array(history.prefix(12))
        return VStack(alignment: .leading, spacing: 10) {
            BojiSectionLabel(title: "历史计划")
            BojiCard(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { idx, plan in
                        HStack(spacing: 8) {
                            NavigationLink {
                                ManagedPlanDetail132(
                                    initialPlanID132: plan.id,
                                    focusDate: focusDate,
                                    initialCycleStart: plan.dates.first
                                )
                                .clubPushDestination132()
                            } label: {
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(plan.version.title)
                                            .font(.body.weight(.medium))
                                            .foregroundStyle(BojiColor.textPrimary)
                                            .lineLimit(1)
                                        Text(historySubtitle(plan))
                                            .font(.footnote.monospacedDigit())
                                            .foregroundStyle(BojiColor.textSecondary)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(BojiColor.textTertiary)
                                }
                                .padding(.leading, 16)
                                .padding(.vertical, 13)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Button {
                                BojiHaptics.tick()
                                pendingDeleteHistoryPlan = plan
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(BojiColor.textTertiary)
                                    .frame(width: 36, height: 36)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .padding(.trailing, 8)
                            .accessibilityLabel("删除历史计划 \(plan.version.title)")
                        }
                        .contextMenu {
                            Button(role: .destructive) {
                                pendingDeleteHistoryPlan = plan
                            } label: {
                                Label("删除历史计划", systemImage: "trash")
                            }
                        }

                        if idx < items.count - 1 {
                            Rectangle().fill(hairline).frame(height: hairlineHeight).padding(.leading, 16)
                        }
                    }
                }
            }
        }
    }

    private func historySubtitle(_ plan: ManagedPlan) -> String {
        let first = plan.dates.first.flatMap { ClubDates.date(fromKey: $0) }.map { ClubDates.label($0, format: "M月d日") } ?? ""
        let last = plan.dates.last.flatMap { ClubDates.date(fromKey: $0) }.map { ClubDates.label($0, format: "M月d日") } ?? ""
        let range = (!first.isEmpty && !last.isEmpty) ? "\(first)–\(last)" : ""
        let doneCount = plan.dates.filter { done($0, in: plan) }.count
        return [range, "完成 \(doneCount) 练"].filter { !$0.isEmpty }.joined(separator: "  ")
    }

    // MARK: 操作逻辑

    private func requestApplyVaultPack(_ pack: BojiPlanPack197) {
        if !currentPlans.isEmpty {
            pendingVaultApply = pack
        } else {
            applyVaultPackToCalendar(pack, replaceCurrent: true)
        }
    }

    private func applyVaultPackToCalendar(_ pack: BojiPlanPack197, replaceCurrent: Bool) {
        // BUILD216 #4：优先使用广场源 ID 并生成全新实例 tag，彻底杜绝结束计划后重加变僵尸计划、以及硬编码 replace=false 导致的可用日期不足。
        let canonicalID = pack.sourceID ?? pack.id
        let todayStart = ClubDates.calendar.startOfDay(for: Date())
        if pack.sharedPlan.isLoop {
            let draft = BojiPlanApplier190.schedule215(pack.sharedPlan, id: canonicalID, start: todayStart, delay: true, replace: replaceCurrent, store: store)
            let committed = BojiPlanApplier190.commit215WithReason(pack.sharedPlan, id: canonicalID, start: todayStart, schedule: draft, store: store, replaceExisting: replaceCurrent)
            if committed.ok {
                BojiHaptics.success()
                BojiToastCenter.shared.show(replaceCurrent ? "已将「\(pack.title)」应用到日历" : "已按循环加入日历，保留已有安排")
            } else {
                BojiToastCenter.shared.show(committed.reason ?? "可用日期不足或排期未保存", kind: .warning)
            }
            return
        }
        let tag = BojiPlanApplier190.instanceTag(canonicalID)
        if replaceCurrent {
            store.endOtherPlans195(except: tag)
        }
        let outcome = BojiPlanApplier190.apply(pack.sharedPlan, id: canonicalID, start: todayStart, skipBusy: !replaceCurrent, store: store, versionID: tag)
        if outcome.trainingDays > 0 {
            if store.recordSquarePlan195(versionID: tag, title: pack.title, start: todayStart, weeks: pack.weeks, notes: nil) {
                BojiHaptics.success()
                BojiToastCenter.shared.show("已将「\(pack.title)」应用到训练日历")
            } else {
                BojiToastCenter.shared.show(store.takeMessage(fallback: "排期未能保存，请稍后重试"), kind: .warning)
            }
        } else {
            BojiToastCenter.shared.show(outcome.skipped > 0 ? "所选日期均已有训练安排，请尝试替换当前计划" : "计划包暂无可排动作", kind: .warning)
        }
    }

    private func requestMove(from source: String, to target: String) {
        guard source != target else { return }
        guard target >= todayKey else {
            error = "只能调整到今天或以后的日期。"
            return
        }
        let conflicts = ClubShiftRules.conflicts(moves: [(source, target)], state: store.state)
        guard conflicts.hard.isEmpty else {
            error = "目标日期已经开始或完成训练，换一天吧。"
            return
        }
        error = nil
        let canSwap = !conflicts.soft.isEmpty && source >= todayKey
        let canCascade = canSwap && target < source && ClubShiftRules.movableDates(state: store.state, includeToday: true).contains { ClubDates.key($0) > source }
        pendingMove = PendingMove(source: source, target: target, soft: !conflicts.soft.isEmpty, canSwap: canSwap, canCascade: canCascade)
    }

    private var moveTitle: String {
        guard let m = pendingMove else { return "调整训练日期" }
        return m.soft ? "目标日期已有安排" : "调整训练日期"
    }

    private var moveMessage: String {
        guard let m = pendingMove else { return "" }
        let s = ClubDates.date(fromKey: m.source).map { ClubDates.label($0, format: "M月d日") } ?? m.source
        let t = ClubDates.date(fromKey: m.target).map { ClubDates.label($0, format: "M月d日") } ?? m.target
        if !m.soft {
            return "将 \(s) 的训练安排调整到 \(t)。"
        }
        if m.canSwap {
            return "\(t) 已有安排，可以选择插入并顺延平移、与 \(s) 对调，或替换那天安排。"
        }
        return "\(t) 已有安排，可以选择保留两天并顺延，或替换那天安排。"
    }

    private func executeMove(_ move: PendingMove, mode: MoveMode) {
        pendingMove = nil
        guard !busy else { return }
        busy = true
        let targetDate = ClubDates.date(fromKey: move.target)
        var proposed: [(String, String)] = [(move.source, move.target)]
        var replaceTargets: Set<String> = []
        if move.soft {
            switch mode {
            case .insertShift, .insertShiftCascade:
                guard let plan = PlanMovePlanner.build(
                    source: move.source,
                    target: move.target,
                    strategy: .insertShift,
                    cascadeAfterSource: mode == .insertShiftCascade,
                    state: store.state
                ), !plan.hasHardConflict, plan.softConflicts.isEmpty else {
                    busy = false
                    error = "无法安全顺延平移，请选择空闲日期或直接对调两天。"
                    return
                }
                proposed = plan.moves
                replaceTargets = plan.replaceTargets
            case .swap:
                // BUILD216 #4：真正实现双向对调（shiftPlannedSchedule 两阶段写入天然支持 [(A, B), (B, A)] 无覆盖互换）。
                proposed = [(move.source, move.target), (move.target, move.source)]
            case .replace:
                replaceTargets = [move.target]
            case .push:
                guard let day = targetDate, let displaced = store.state.days[move.target], !PlanAdoptionRules.isProtected(displaced),
                      displaced.movedFromDate == nil, displaced.plannedMoveDestination == nil,
                      displaced.exercises.allSatisfy({ $0.planID != nil && !$0.sets.contains(where: { $0.actualEntered == true }) }),
                      let next = (1...28).compactMap({ ClubDates.calendar.date(byAdding: .day, value: $0, to: day) }).first(where: { date in
                          let dest = store.log(for: date)
                          return ClubDates.key(date) != move.source && dest.exercises.isEmpty && !PlanAdoptionRules.isProtected(dest) && dest.movedFromDate == nil && dest.plannedMoveDestination == nil
                      }) else { busy = false; error = "无法安全顺延，请选择空闲日期或直接对调两天。"; return }
                proposed.append((move.target, ClubDates.key(next)))
            }
        }
        let changes215 = proposed
        var snapshot = [String: DayLog]()
        for (from, to) in changes215 {
            snapshot[from] = store.state.days[from] ?? DayLog()
            snapshot[to] = store.state.days[to] ?? DayLog()
        }
        let fingerprint = ClubShiftRules.fingerprint(snapshot)
        Task {
            defer { busy = false }
            guard let owner = store.editingAccountID else { error = "登录状态已变化，请重新打开。"; return }
            let synchronized = await store.syncForPlanAdoption(ownerID: owner)
            guard synchronized, owner == store.editingAccountID else {
                error = store.takeMessage(fallback: "记录还没同步完，稍后再试；原安排保留。")
                return
            }
            let delta = ClubDates.calendar.dateComponents(
                [.day],
                from: ClubDates.date(fromKey: move.source) ?? Date(),
                to: targetDate ?? Date()
            ).day ?? 1
            if store.shiftPlannedSchedule(
                moves: changes215,
                shiftDays: max(1, abs(delta)),
                replaceTargets: replaceTargets,
                expectedFingerprint: fingerprint,
                reason: move.source < todayKey ? "resume_missed" : (mode == .swap ? "calendar_swap" : ((mode == .insertShift || mode == .insertShiftCascade) ? "calendar_insert_shift" : "calendar_move")),
                allowTodaySource: true
            ) {
                BojiHaptics.success()
                if let d = targetDate {
                    selectedDate = d
                }
                BojiToastCenter.shared.show(mode == .swap ? "已对调两天安排" : (mode == .insertShiftCascade ? "已插入并整体顺延后续日历" : (mode == .insertShift ? "已插入并顺延原安排" : "已调整到新日期")))
            } else {
                error = store.takeMessage(fallback: "未能完成调整，原安排保留。")
            }
        }
    }

    private func publishCurrentPlan(_ plan: ManagedPlan) {
        guard let shared = BojiPlanExtractHelper197.sharedPlan(from: plan, store: store) else {
            error = "当前计划暂无可发布的训练内容"
            return
        }
        publishSourcePlan = shared
        publishing = true
    }

    private func shareCurrentPlan(_ plan: ManagedPlan) {
        guard let shared = BojiPlanExtractHelper197.sharedPlan(from: plan, store: store) else {
            error = "当前计划暂无可分享的训练内容"
            return
        }
        let pack = BojiPlanPack197(
            id: plan.id,
            title: plan.version.title,
            goal: shared.goal,
            splitLabel: shared.splitKind?.label ?? "分化",
            weeks: shared.weeks,
            coverStyleIndex: BojiStableHash197.index(plan.id, mod: 5),
            source: "自建",
            sharedPlan: shared
        )
        sharePack197 = pack
    }

    private var actionTitle: String {
        switch pendingAction {
        case "ended": return "结束这份计划"
        default: return "确认操作"
        }
    }

    private func actionConfirmTitle(_ action: String) -> String {
        switch action {
        case "ended": return "结束计划"
        default: return "确认"
        }
    }

    private var actionMessage: String {
        switch pendingAction {
        case "ended": return "还没练的日子会从日程上拿掉，已完成的训练记录完整保留。"
        default: return ""
        }
    }

    private func runPlanAction(_ action: String, plan: ManagedPlan) {
        pendingAction = nil
        if store.managePlan(plan.id, action: action, expectedDays: store.state.days) {
            BojiHaptics.success()
            BojiToastCenter.shared.show("已结束这份计划")
            // BUILD216 #4：结束广场计划时同步取消服务端跟练标记，避免广场详情页仍错误显示「正在跟练」。
            if action == "ended", let cardID = BojiPlanApplier190.squareCardID(from: plan.id) {
                Task {
                    _ = await BojiSocialAPI189.send(BojiOK189.self, account: account, path: "/plans/\(cardID)/follow", method: "DELETE")
                }
            }
        } else {
            error = store.takeMessage(fallback: "操作未完成，请稍后重试。")
        }
    }

    private func deleteHistoryPlan(_ plan: ManagedPlan) {
        pendingDeleteHistoryPlan = nil
        let planID = plan.id
        let title = plan.version.title
        deferredDeleteTasks[planID]?.cancel()
        withAnimation(.snappy(duration: 0.22)) {
            deferredDeletedPlanIDs.insert(planID)
        }
        BojiHaptics.success()
        // 延迟 6 秒真正写入 planActions 与云同步：撤销窗口内零落盘、零云冲突、绝不覆盖当天其它记录。
        deferredDeleteTasks[planID] = Task { @MainActor in
            try? await Task.sleep(for: .seconds(6.1))
            guard !Task.isCancelled else { return }
            commitDeferredHistoryDelete(planID: planID)
        }
        BojiToastCenter.shared.show("已删除「\(title)」", kind: .record, duration: 6, actionTitle: "撤销") {
            guard deferredDeletedPlanIDs.contains(planID) else {
                BojiHaptics.warning()
                BojiToastCenter.shared.show("删除已提交，无法撤销", kind: .warning)
                return
            }
            deferredDeleteTasks.removeValue(forKey: planID)?.cancel()
            withAnimation(.snappy(duration: 0.22)) {
                deferredDeletedPlanIDs.remove(planID)
            }
            BojiHaptics.success()
            BojiToastCenter.shared.show("已恢复")
        }
    }

    private func commitDeferredHistoryDelete(planID: String) {
        deferredDeleteTasks.removeValue(forKey: planID)?.cancel()
        guard deferredDeletedPlanIDs.remove(planID) != nil else { return }
        if !store.managePlan(planID, action: "deleted", expectedDays: store.state.days) {
            error = store.takeMessage(fallback: "未能删除，请稍后重试。")
        }
    }

    private func flushDeferredHistoryDeletes() {
        guard !deferredDeletedPlanIDs.isEmpty else { return }
        let ids = Array(deferredDeletedPlanIDs)
        for id in ids {
            deferredDeleteTasks.removeValue(forKey: id)?.cancel()
            deferredDeletedPlanIDs.remove(id)
            _ = store.managePlan(id, action: "deleted", expectedDays: store.state.days)
        }
        if BojiToastCenter.shared.current?.actionTitle == "撤销" {
            BojiToastCenter.shared.dismiss()
        }
    }
}

// MARK: - 跨周调期 Sheet（纯正 iOS 原生图形日历 DatePicker）

struct BojiPlanRescheduleSheet: View {
    let sourceKey: String
    let plan: ManagedPlan?
    let onConfirm: (String) -> Void

    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var pickedDate: Date

    init(sourceKey: String, plan: ManagedPlan?, onConfirm: @escaping (String) -> Void) {
        self.sourceKey = sourceKey
        self.plan = plan
        self.onConfirm = onConfirm
        let base = ClubDates.date(fromKey: sourceKey) ?? Date()
        let next = ClubDates.calendar.date(byAdding: .day, value: 1, to: base) ?? base
        _pickedDate = State(initialValue: max(ClubDates.calendar.startOfDay(for: Date()), next))
    }

    private var targetKey: String { ClubDates.key(pickedDate) }
    private var sourceLabel: String {
        ClubDates.date(fromKey: sourceKey).map { ClubDates.label($0, format: "M月d日 EEEE") } ?? sourceKey
    }
    private var targetLabel: String {
        ClubDates.label(pickedDate, format: "M月d日 EEEE")
    }
    private var targetHasWorkout: Bool {
        guard let day = store.state.days[targetKey] else { return false }
        return !PlanMembership.plannedExercises(day, dateKey: targetKey).isEmpty
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    BojiCard(padding: 14) {
                        HStack {
                            Text("原定日期")
                                .font(.subheadline)
                                .foregroundStyle(BojiColor.textSecondary)
                            Spacer()
                            Text(sourceLabel)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(BojiColor.textPrimary)
                        }
                    }

                    BojiCard(padding: 8) {
                        DatePicker(
                            "新日期",
                            selection: $pickedDate,
                            in: ClubDates.calendar.startOfDay(for: Date())...,
                            displayedComponents: .date
                        )
                        .datePickerStyle(.graphical)
                        .tint(BojiColor.inkPrimary)
                    }

                    if targetKey != sourceKey {
                        Text(targetHasWorkout
                             ? "\(targetLabel) 已有训练安排，下一步可选择与 \(sourceLabel) 对调、顺延或替换。"
                             : "确认后将移至 \(targetLabel)。")
                            .font(.footnote)
                            .foregroundStyle(BojiColor.textSecondary)
                            .padding(.horizontal, 6)
                    }
                }
                .padding(.horizontal, BojiDS3.Space.page)
                .padding(.top, 12)
                .padding(.bottom, 24)
            }
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle("调整训练日期")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                BojiBottomBar(
                    title: targetHasWorkout ? "下一步" : "确认调整",
                    enabled: targetKey != sourceKey
                ) { EmptyView() } action: {
                    onConfirm(targetKey)
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }
}

// MARK: - 计划包预览弹窗（原生 BojiCard + BojiBottomBar）

struct BojiPlanPackPreviewSheet: View {
    let pack: BojiPlanPack197
    let onApply: () -> Void
    let onShare: () -> Void
    var onPublish: (() -> Void)? = nil
    let onDelete: () -> Void
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var planVault = BojiPlanPackVault197.shared
    @State private var confirmDelete = false
    @State private var editingCover = false
    @State private var draftCoverStyle: BojiPlanCoverStyle197 = .riso
    @State private var draftCoverPhoto: UIImage? = nil

    private var livePack: BojiPlanPack197 {
        planVault.packs.first(where: { $0.id == pack.id }) ?? pack
    }

    private static let weekdayNames = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]
    private var hairline: Color { Color(uiColor: .separator) }

    private func openCoverEditor() {
        BojiHaptics.tick()
        if let local = BojiPlanLocalCoverStore197.shared.image(for: livePack.id) {
            draftCoverPhoto = local
            draftCoverStyle = .photo
        } else if let remote = BojiRemoteCoverCache197.shared.image(for: livePack.coverPhotoURL),
                  livePack.coverStyle == nil || livePack.coverStyle == BojiPlanCoverStyle197.photo.rawValue {
            draftCoverPhoto = remote
            draftCoverStyle = .photo
        } else if let raw = livePack.coverStyle, let parsed = BojiPlanCoverStyle197(rawValue: raw) {
            draftCoverPhoto = nil
            draftCoverStyle = parsed == .photo ? .riso : parsed
        } else {
            let all = BojiPlanCoverStyle197.templateCases
            draftCoverPhoto = nil
            draftCoverStyle = all[BojiStableHash197.index(livePack.id, mod: all.count)]
        }
        editingCover = true
    }

    var body: some View {
        let current = livePack
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(spacing: 16) {
                        Button { openCoverEditor() } label: {
                            ZStack(alignment: .bottomTrailing) {
                                BojiPlanPoster197(pack: current, compact: true)
                                    .frame(width: 112, height: 148)
                                Image(systemName: "photo.badge.plus")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(BojiColor.textPrimary)
                                    .frame(width: 26, height: 26)
                                    .background(.regularMaterial, in: Circle())
                                    .shadow(color: .black.opacity(0.16), radius: 3, y: 1)
                                    .offset(x: 5, y: 5)
                            }
                        }
                        .buttonStyle(.bojiTap)
                        .accessibilityLabel("更换计划包封面")

                        VStack(alignment: .leading, spacing: 6) {
                            Text(current.title)
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(BojiColor.textPrimary)
                                .lineLimit(2)
                            Text("\(current.sharedPlan.detectedRhythmShort)  \(current.sharedPlan.span215)")
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(BojiColor.textSecondary)
                            if !current.splitLabel.isEmpty || !current.goal.isEmpty {
                                Text([current.splitLabel, current.goal].filter { !$0.isEmpty }.joined(separator: "  "))
                                    .font(.footnote)
                                    .foregroundStyle(BojiColor.textTertiary)
                            }
                            Button { openCoverEditor() } label: {
                                Label("更换封面", systemImage: "paintbrush")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(BojiColor.textSecondary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(BojiColor.brandMist, in: Capsule())
                            }
                            .buttonStyle(.bojiTap)
                            .padding(.top, 2)
                        }
                        Spacer(minLength: 0)
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        let slots215 = current.sharedPlan.isLoop ? current.sharedPlan.effectiveLoopSequence : current.sharedPlan.cycle
                        BojiSectionLabel(title: current.sharedPlan.isLoop ? "循环安排" : "每周排班")
                        BojiCard(padding: 0) {
                            VStack(spacing: 0) {
                                ForEach(slots215.indices, id: \.self) { i in
                                    let packIdx = slots215[i]
                                    let dayPack = packIdx.flatMap { pack.sharedPlan.packs.indices.contains($0) ? pack.sharedPlan.packs[$0] : nil }
                                    HStack(spacing: 12) {
                                        Text(current.sharedPlan.isLoop ? "D\(i + 1)" : Self.weekdayNames[i])
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(dayPack != nil ? BojiColor.textPrimary : BojiColor.textTertiary)
                                            .frame(width: 38, alignment: .leading)
                                        if let dayPack {
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(dayPack.title)
                                                    .font(.subheadline.weight(.medium))
                                                    .foregroundStyle(BojiColor.textPrimary)
                                                Text(dayPack.moves.prefix(3).map(\.name).joined(separator: "、"))
                                                    .font(.caption)
                                                    .foregroundStyle(BojiColor.textSecondary)
                                                    .lineLimit(1)
                                            }
                                            Spacer()
                                            Text("\(dayPack.moves.count) 动作")
                                                .font(.caption.monospacedDigit())
                                                .foregroundStyle(BojiColor.textTertiary)
                                        } else {
                                            Text("休息")
                                                .font(.subheadline)
                                                .foregroundStyle(BojiColor.textTertiary)
                                            Spacer()
                                        }
                                    }
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 12)

                                    if i + 1 < slots215.count {
                                        Rectangle()
                                            .fill(hairline)
                                            .frame(height: 1 / UIScreen.main.scale)
                                            .padding(.leading, 16)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, BojiDS3.Space.page)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle("计划包")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { openCoverEditor() } label: { Label("更换封面", systemImage: "photo.on.rectangle.angled") }
                        Button { onShare() } label: { Label("分享计划包", systemImage: "square.and.arrow.up") }
                        if let onPublish {
                            Button { onPublish() } label: { Label("发布到计划广场", systemImage: "paperplane") }
                        }
                        Divider()
                        Button(role: .destructive) { confirmDelete = true } label: { Label("删除计划包", systemImage: "trash") }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                BojiBottomBar(title: "从今天开始执行") { EmptyView() } action: {
                    onApply()
                }
            }
            .sheet(isPresented: $editingCover) {
                NavigationStack {
                    ScrollView(showsIndicators: false) {
                        BojiPlanCoverStudioCard197(
                            title: current.title,
                            subtitle: [current.splitLabel, current.goal].filter { !$0.isEmpty }.joined(separator: "  "),
                            weeks: current.weeks,
                            days: current.sharedPlan.days197,
                            seed: current.id,
                            coverStyle: $draftCoverStyle,
                            coverPhoto: $draftCoverPhoto,
                            compactPreview: false
                        )
                        .padding(.horizontal, BojiDS3.Space.page)
                        .padding(.top, 14)
                        .padding(.bottom, 28)
                    }
                    .background(Color.appBackground.ignoresSafeArea())
                    .navigationTitle("更换计划封面")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("取消") { editingCover = false }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("保存") {
                                planVault.updateCover(id: current.id, style: draftCoverStyle, photo: draftCoverPhoto)
                                BojiHaptics.success()
                                BojiToastCenter.shared.show("已更新计划封面")
                                editingCover = false
                            }
                            .fontWeight(.semibold)
                        }
                    }
                }
                .presentationDetents([.medium, .large])
            }
            .confirmationDialog("删除此计划包？", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("删除", role: .destructive) { onDelete() }
                Button("取消", role: .cancel) {}
            } message: {
                Text("不影响已经写入日程的训练安排。")
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }
}

// MARK: - 单日计划详情页（纯正原生 BojiCard）

struct BojiPlanDayRoute196: Identifiable, Hashable {
    let key: String
    var id: String { key }
}

struct BojiPlanDayPage196: View {
    let dateKey: String
    let planID: String?
    var onStart: (Date) -> Void
    var onEdit: (ManagedPlan, String) -> Void
    @EnvironmentObject private var store: AppStore

    private var date: Date { ClubDates.date(fromKey: dateKey) ?? Date() }
    private var list: [Exercise] { PlanMembership.plannedExercises(store.log(for: date), dateKey: dateKey) }
    private var loggedList: [Exercise] { store.log(for: date).trainingLog.exercises }
    private var past: Bool { dateKey < ClubDates.key(Date()) }
    private var isToday: Bool { ClubDates.calendar.isDateInToday(date) }
    private var owner: ManagedPlan? {
        guard let planID, let plan = store.managedPlans.first(where: { $0.id == planID }) else { return nil }
        return store.exercises(in: store.state.days[dateKey] ?? DayLog(), ownedBy: plan).isEmpty ? nil : plan
    }

    private func exerciseSummary(_ exercise: Exercise) -> String {
        if exercise.isCardioExercise {
            let minutes = max(1, (exercise.cardioDurationSeconds ?? 1_200) / 60)
            return "有氧  约 \(minutes) 分钟"
        }
        let sets = max(1, exercise.sets.count)
        let reps = exercise.sets.first?.reps ?? 10
        return "\(sets) 组 × \(reps) 次"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                BojiCard(padding: BojiDS3.Space.card) {
                    HStack(spacing: 12) {
                        let family = list.isEmpty ? nil : BojiMagnetTone195.family(list)
                        let iconTint = family.map { BojiMagnetTone195.color($0) } ?? BojiColor.textTertiary
                        Image(systemName: family?.symbol197 ?? "moon.zzz")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(iconTint)
                            .frame(width: 40, height: 40)
                            .background(iconTint.opacity(0.12), in: Circle())
                        VStack(alignment: .leading, spacing: 3) {
                            Text(list.isEmpty ? "休息日" : BojiMagnetTone195.focus(list))
                                .font(.headline)
                                .foregroundStyle(BojiColor.textPrimary)
                            Text(ClubDates.label(date, format: "M月d日 EEEE"))
                                .font(.footnote)
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                        Spacer()
                        if !list.isEmpty {
                            let doneSets = list.reduce(0) { $0 + $1.sets.filter(\.validCompletion).count }
                            let totalSets = list.reduce(0) { $0 + max(1, $1.sets.count) }
                            Text("\(doneSets)/\(totalSets) 组")
                                .font(.footnote.monospacedDigit())
                                .foregroundStyle(doneSets >= totalSets ? BojiSemantic.success : BojiColor.textSecondary)
                        }
                    }
                }

                let shown = list.isEmpty ? loggedList : list
                if !shown.isEmpty {
                    BojiSectionLabel(title: "动作清单")
                    BojiCard(padding: 0) {
                        VStack(spacing: 0) {
                            ForEach(Array(shown.enumerated()), id: \.element.id) { idx, ex in
                                HStack(spacing: 12) {
                                    BojiPreviewExerciseThumb(exercise: ex, index: idx, size: 42)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(ex.displayName)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(BojiColor.textPrimary)
                                        Text(exerciseSummary(ex))
                                            .font(.footnote.monospacedDigit())
                                            .foregroundStyle(BojiColor.textSecondary)
                                    }
                                    Spacer()
                                    if ex.sets.contains(where: \.validCompletion) {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(BojiSemantic.success)
                                    }
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 11)

                                if idx < shown.count - 1 {
                                    Rectangle()
                                        .fill(Color(uiColor: .separator))
                                        .frame(height: 1 / UIScreen.main.scale)
                                        .padding(.leading, 70)
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, BojiDS3.Space.page)
            .padding(.top, 12)
            .padding(.bottom, 40)
        }
        .background(Color.appBackground.ignoresSafeArea())
        .navigationTitle(ClubDates.label(date, format: "M月d日"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let owner, !past {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("编辑") { onEdit(owner, dateKey) }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !list.isEmpty && !past {
                BojiBottomBar(title: isToday ? "开始今日训练" : "进入当天训练") { EmptyView() } action: {
                    onStart(date)
                }
            }
        }
    }
}

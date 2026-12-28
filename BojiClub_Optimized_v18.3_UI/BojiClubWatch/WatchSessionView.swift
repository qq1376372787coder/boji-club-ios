import SwiftUI
import WatchKit
import Charts

/// BUILD199：训练中采用和 Apple「体能训练」一样的结构——左右滑动分页，每页一屏放完、不用上下滚：
///   右滑 → 控制页（结束 / 暂停 / 下一动作 / 全部动作 / 防误触，两列大按钮；自动识别开关在主页右上角）
///   默认 → 主页（只放当前最该做的一件事：记这一组 / 组间休息 / 核对识别 / 有氧实时数据）
///   左滑 → 指标页（用时、消耗、心率、进度），再左滑 → 正在播放
/// 主页的重量、次数轻点选中后转表冠调，不再用两排很小的 −/+ 按钮。休息、待确认、暂停都只换主页内容，左右滑永远可用。
struct WatchSessionView: View {
    @EnvironmentObject private var manager: WatchWorkoutManager
    @ObservedObject private var collector = WatchQ2ProCollector.shared
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isLuminanceReduced) private var reduced

    private enum Route: Hashable { case templates, cardio, health, summary }
    private enum StartChoice { case today, template(BojiWatchTemplate), cardio(BojiWatchRunKind) }
    private enum Page: Hashable { case controls, primary, metrics, nowPlaying }
    private enum CrownField: Hashable { case weight, reps }

    @State private var path: [Route] = []
    @State private var countdown: Int?
    @State private var countdownTask: Task<Void, Never>?
    @State private var page: Page = .primary
    @State private var confirmEnd = false
    @State private var showingExercises = false
    @State private var showingFreeformPicker = false
    @State private var collectorFinishReps: Int = 10
    @State private var showingCollectorClassPicker = false
    @State private var storageIssue: String?
    @State private var revealed = false
    @State private var crownField: CrownField = .weight
    @State private var crownValue: Double = 0
    @State private var crownApplied = 0
    @FocusState private var crownFocused: Bool
    /// BUILD213 #1：确认框里选了「结束并保存 / 舍弃」之后，等确认框收起再执行。
    @State private var endTask: Task<Void, Never>?
    /// BUILD213 #3：主页识别开关的轻提示（1.5 秒）。
    @State private var hint: String?
    @State private var hintTask: Task<Void, Never>?

    private var phoneMonitor: Bool { manager.wristWorkout == nil && manager.plan?.activeBlock != nil }
    private var resting: Bool { manager.restRemainingSeconds > 0 || manager.isRestPaused }
    private var exercises: [BojiWatchExerciseItem] { manager.plan?.exercises ?? [] }
    private var hasExerciseList: Bool { manager.wristWorkout?.run == nil && !phoneMonitor && !exercises.isEmpty }
    /// 有氧 / 跑步 / 手机计时的有氧段：主页本身就是指标页，不再单独放一页指标。
    private var isCardioSession: Bool {
        manager.wristWorkout?.run != nil || phoneMonitor || manager.currentExercise?.isCardio == true
    }
    /// 能不能「舍弃」：手表自己发起的训练，或手机发起、手表正在记录的力量训练。手机计时的有氧段只能停止监测。
    private var canDiscard: Bool { !phoneMonitor && (manager.wristWorkout != nil || manager.plan?.sessionActive == true) }

    var body: some View {
        content
            .lineLimit(nil)
            .confirmationDialog(phoneMonitor ? "停止手表监测？" : "结束本次训练？",
                                isPresented: $confirmEnd, titleVisibility: .visible) {
                Button(phoneMonitor ? "停止手表监测" : "结束并保存") {
                    afterEndDialog {
                        if manager.finishWorkoutSession() { returnToWorkout() }
                    }
                }
                if canDiscard {
                    Button("舍弃本次训练", role: .destructive) {
                        afterEndDialog {
                            manager.discardCurrentWorkout()
                            returnToWorkout()
                        }
                    }
                }
                Button("取消", role: .cancel) {}
            } message: {
                if canDiscard { Text("舍弃后手表和 iPhone 都不保留这次记录，也不写入健康。") }
            }
            .alert("尚未保存", isPresented: Binding(
                get: { storageIssue != nil },
                set: { if !$0 { storageIssue = nil } }
            )) {
                Button("好", role: .cancel) { manager.dismissSessionError() }
            } message: { Text(storageIssue ?? "") }
            .bojiOnChange(of: manager.sessionErrorMessage) { _, issue in
                if let issue, issue.contains("尚未保存") || issue.contains("请重试保存") || issue.contains("存储空间") {
                    storageIssue = issue
                }
            }
            .bojiOnChange(of: reduced) { _, dim in if !dim { revealed = false } }
            .bojiOnChange(of: manager.lastWorkout?.id) { _, id in
                if id != nil { path = [.summary] }
            }
            .bojiOnChange(of: manager.planFinished) { _, finished in
                if finished { path = [.summary] }
            }
            .bojiOnChange(of: manager.hasWorkout) { _, active in
                returnToWorkout()
                confirmEnd = false
                showingExercises = false
                if active {
                    cancelCountdown()
                    path.removeAll()
                    manager.ensureSensorsRunningIfNeeded()
                }
            }
            // 识别出一组 / 开始休息：自动回到主页，不用自己找。
            .bojiOnChange(of: manager.pendingConfirm?.id) { _, id in
                if id != nil { page = .primary }
            }
            .bojiOnChange(of: resting) { _, now in
                if now { page = .primary }
            }
            .bojiOnChange(of: isCardioSession) { _, cardio in
                if cardio && page == .metrics { page = .primary }
            }
            .bojiOnChange(of: manager.currentExercise?.id) { _, _ in
                resetCrownField()
            }
            .bojiOnChange(of: scenePhase) { _, phase in
                if phase == .active {
                    manager.retryWorkoutSync()
                    manager.ensureSensorsRunningIfNeeded()
                } else if countdown != nil { cancelCountdown() }
            }
            .task {
                manager.requestTodayPlan()
                manager.refreshLocalHealthOverview()
                manager.ensureSensorsRunningIfNeeded()
            }
    }

    @ViewBuilder private var content: some View {
        if collector.isActive {
            collectorOverlayView
        } else if manager.tryOutPhase != .idle {
            tryOut
        } else if let countdown {
            countdownView(countdown, local: true)
        } else if let seconds = manager.remoteCountdownSeconds {
            countdownView(seconds, local: false)
        } else if manager.remoteCountdownGo {
            Text("开始").font(.system(size: 44, weight: .bold, design: .rounded)).foregroundStyle(.green)
        } else if manager.isFinalizing {
            ProgressView("正在保存训练")
        } else if manager.hasWorkout {
            workout
        } else {
            NavigationStack(path: $path) {
                home.navigationTitle("薄肌训练")
                    .navigationDestination(for: Route.self) { route in
                        switch route {
                        case .templates: templates.navigationTitle("训练包")
                        case .cardio: cardioMenu.navigationTitle("有氧训练")
                        case .health: health.navigationTitle("健康概览")
                        case .summary: summary.navigationTitle("训练总结")
                        }
                    }
            }
        }
    }

    // MARK: - 首页与运动选择

    private var home: some View {
        List {
            notices
            if !manager.phoneWritesAllowed {
                Text("请先在 iPhone 上处理会员状态，再开始训练。").foregroundStyle(.orange)
            }
            if manager.canResumePhoneMonitor {
                Button { manager.resumePhoneMonitor() } label: {
                    row("继续监测", "heart.fill", .pink, manager.phonePlan?.activeBlock?.name)
                }
            }
            Section {
                if manager.canStartToday, let today = manager.todayPlan {
                    let resume = today.sessionActive == true
                    let next = today.exercises.first { $0.completedSets < $0.targetSets }
                    Button {
                        if resume { manager.startToday() } else { startCountdown(.today) }
                    } label: {
                        row(resume ? "继续训练" : "今日训练", "play.fill", .green, next?.name)
                    }
                    .listRowBackground(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.green.opacity(0.22)))
                    .disabled(!manager.phoneWritesAllowed && !resume)
                }
                NavigationLink(value: Route.cardio) {
                    row("有氧训练", "figure.run", .green)
                }
                .disabled(!manager.phoneWritesAllowed)
                if !manager.availableTemplates.isEmpty {
                    NavigationLink(value: Route.templates) {
                        row("力量训练包", "dumbbell.fill", .orange)
                    }
                    .disabled(!manager.phoneWritesAllowed)
                }
                Button {
                    manager.startFreeformWorkout()
                } label: {
                    row("自由开练", "waveform.path.ecg", Color(red: 0.48, green: 0.62, blue: 0.84), "无模板自动识别")
                }
                .disabled(!manager.phoneWritesAllowed)
            }
            Section {
                if let last = manager.lastWorkout {
                    NavigationLink(value: Route.summary) {
                        row("上次训练", "checkmark.circle.fill", .green,
                            manager.canRetryLastWorkout ? "\(last.title) 待同步" : "\(last.title) \(clock(last.elapsedSeconds))")
                    }
                } else if manager.planFinished {
                    NavigationLink(value: Route.summary) { row("训练总结", "checkmark.circle", .green) }
                }
                NavigationLink(value: Route.health) {
                    row("健康概览", "heart.fill", .pink,
                        (manager.effectiveLocalStepsToday ?? manager.todayPlan?.healthOverview?.steps).map { "\($0.formatted()) 步" })
                }
            }
            Section {
                Button { manager.requestTodayPlan() } label: {
                    row("同步计划", "arrow.clockwise", .cyan)
                }
            } footer: {
                VStack(alignment: .leading) {
                    if !manager.canStartToday {
                        Text(manager.todayPlan == nil || manager.todayPlan?.detailsPending == true ? "今日计划待同步" : "今日暂无待练计划")
                    }
                    Text(manager.statusMessage)
                    if let last = manager.phonePlan?.updatedAt {
                        Text("上次同步 \(last.formatted(date: .abbreviated, time: .shortened))")
                    }
                }.fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var cardioMenu: some View {
        List {
            notices
            Section("室内有氧") {
                ForEach(BojiCardioMachineKind.indoorMenu) { machine in
                    Button { startCountdown(.cardio(.machine(machine))) } label: {
                        row(machine.title, machine.symbol, .green, machine == .swimming ? "25 米泳池" : nil)
                    }
                }
            }
            Section("户外") {
                Button { startCountdown(.cardio(.outdoor)) } label: {
                    row(BojiWatchRunKind.outdoor.title, "figure.run", .cyan, "GPS 轨迹")
                }
            }
        }
    }

    private var templates: some View {
        List {
            notices
            ForEach(manager.availableTemplates) { template in
                let muscles = template.exercises.map(\.muscle).reduce(into: [String]()) { names, name in
                    if !name.isEmpty && !names.contains(name) { names.append(name) }
                }
                Button { startCountdown(.template(template)) } label: {
                    row(template.name, "dumbbell.fill", .orange,
                        (["\(template.exercises.count) 个动作"] + Array(muscles.prefix(3))).joined(separator: " "))
                }
            }
        }
    }

    /// 列表行：说明文字与标题共用一列，不在右侧挤占标题宽度。
    private func row(_ title: String, _ symbol: String, _ color: Color, _ detail: String? = nil) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium))
                if let detail, !detail.isEmpty {
                    Text(detail).font(.footnote).foregroundStyle(.secondary)
                }
            }
            .multilineTextAlignment(.leading)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol).foregroundStyle(color)
        }
        .labelStyle(.titleAndIcon)
    }

    /// 列表页里的提示（首页、选择页、总结页）。
    @ViewBuilder private var notices: some View {
        if let notice = manager.wristNotice {
            Button { manager.dismissWristNotice() } label: {
                row(notice, "info.circle", .orange)
            }.accessibilityHint("轻点关闭")
        }
        if let error = manager.sessionErrorMessage {
            Button { manager.dismissSessionError() } label: {
                row(error, "exclamationmark.triangle", .red)
            }.accessibilityHint("轻点关闭")
        }
    }

    /// 训练中的提示：浮在页面顶部的一条横幅，轻点关闭，不占用页面布局。
    @ViewBuilder private var noticeBanner: some View {
        if let text = manager.wristNotice ?? manager.sessionErrorMessage {
            let isError = manager.wristNotice == nil
            Button {
                if isError { manager.dismissSessionError() } else { manager.dismissWristNotice() }
            } label: {
                Text(text)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.white)
                    .lineLimit(3)
                    .minimumScaleFactor(0.8)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill((isError ? Color.red : Color.orange).opacity(0.92)))
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 2)
            .accessibilityHint("轻点关闭")
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    // MARK: - 训练（分页）

    @ViewBuilder private var workout: some View {
        if reduced && !revealed {
            alwaysOn
        } else {
            TabView(selection: $page) {
                controls.tag(Page.controls)
                // BUILD213 #5：底部给分页小圆点留位置，按钮不再被小圆点盖住。
                primary.padding(.bottom, 10).tag(Page.primary)
                if !isCardioSession {
                    metrics.tag(Page.metrics)
                }
                NowPlayingView().tag(Page.nowPlaying)
            }
            .tabViewStyle(.page(indexDisplayMode: .automatic))
            .overlay(alignment: .top) { noticeBanner }
            .overlay(alignment: .top) { hintBanner }
            .animation(.easeInOut(duration: 0.2), value: manager.wristNotice)
            .sheet(isPresented: $showingExercises) { exerciseList }
        }
    }

    private func returnToWorkout() {
        page = .primary
    }

    /// BUILD213 #1：打开结束确认。正在保存或已经选过一次时不再打开，避免连点弹两次。
    private func askToEnd() {
        guard !manager.isFinalizing, endTask == nil else { return }
        confirmEnd = true
    }

    /// BUILD213 #1：确认框里的选择要等确认框完全收起再执行。
    /// 原来按钮里直接结束训练，界面立刻从训练页换成「正在保存」，确认框的收起还没走完，
    /// watchOS 会按「确认框还开着」再弹一次，第二次点什么都没用。
    private func afterEndDialog(_ work: @escaping () -> Void) {
        confirmEnd = false
        guard endTask == nil else { return }
        endTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            endTask = nil
            guard !Task.isCancelled else { return }
            work()
        }
    }

    /// BUILD213 #3：顶部轻提示，1.5 秒后自动消失。
    private func flashHint(_ text: String) {
        hintTask?.cancel()
        withAnimation(.easeOut(duration: 0.15)) { hint = text }
        hintTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1500))
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.2)) { hint = nil }
        }
    }

    @ViewBuilder private var hintBanner: some View {
        if manager.wristNotice == nil, manager.sessionErrorMessage == nil, let hint {
            Text(hint)
                .font(.footnote.weight(.medium))
                .foregroundStyle(.white)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(white: 0.2).opacity(0.96)))
                .padding(.horizontal, 2)
                .allowsHitTesting(false)
                .transition(.opacity)
        }
    }

    // MARK: 控制页

    private var controls: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text(clock(manager.elapsedSeconds))
                        .font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.yellow)
                    Spacer(minLength: 4)
                    Text(manager.isSessionPaused ? "已暂停" : (phoneMonitor ? "手机计时" : "进行中"))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(manager.isSessionPaused ? .yellow : .green)
                }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 10) {
                    controlTile(phoneMonitor ? "停止监测" : "结束", "xmark", .red) { askToEnd() }
                    if !phoneMonitor {
                        if manager.isSessionPaused {
                            controlTile("继续", "play.fill", .green) {
                                manager.toggleWorkoutSession()
                                returnToWorkout()
                            }
                        } else {
                            controlTile("暂停", "pause.fill", .yellow) { manager.toggleWorkoutSession() }
                        }
                    }
                    if hasExerciseList && !manager.isSessionPaused && !resting && manager.pendingConfirm == nil {
                        controlTile("下一动作", "forward.end.fill", .green) {
                            manager.selectNextExercise()
                            returnToWorkout()
                        }
                    }
                    if hasExerciseList {
                        controlTile("全部动作", "list.bullet", .blue) { showingExercises = true }
                    }
                    if !manager.isSessionPaused {
                        controlTile("防误触", "drop.fill", .cyan) { WKInterfaceDevice.current().enableWaterLock() }
                    }
                    // BUILD213 #3：自动识别开关移到力量主页右上角（心率旁边的小圆按钮），控制页不再放。
                    if !manager.isSessionActive && !manager.startingWorkout && !manager.isSessionPaused {
                        controlTile("开启监测", "heart.fill", .pink) { manager.enableWorkoutSensors() }
                    }
                }
                if phoneMonitor {
                    Text("这段有氧由 iPhone 计时，请在 iPhone 上暂停或继续。")
                        .font(.footnote).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 2)
        }
    }

    /// 控制页的一个按钮：上面是彩色胶囊图标，下面是文字（和系统体能训练的控制页一致）。
    private func controlTile(_ title: String, _ symbol: String, _ tint: Color, action: @escaping () -> Void) -> some View {
        VStack(spacing: 4) {
            Button(action: action) {
                Image(systemName: symbol)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(RoundedRectangle(cornerRadius: 23, style: .continuous).fill(tint.opacity(0.24)))
            }
            .buttonStyle(.plain)
            Text(title)
                .font(.caption2.weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
    }

    // MARK: 主页

    @ViewBuilder private var primary: some View {
        if manager.isSessionPaused && !phoneMonitor {
            pausedPrimary
        } else if let pending = manager.pendingConfirm {
            confirmationPrimary(pending)
        } else if resting {
            restPrimary
        } else if let exercise = manager.currentExercise, exercise.isCardio {
            cardioPrimary(exercise)
        } else if let exercise = manager.currentExercise, manager.plan?.detailsPending != true {
            strengthPrimary(exercise)
                .id(exercise.nextSetID ?? exercise.id)
        } else if manager.isFreeformMode || (manager.plan?.sessionActive == true && exercises.isEmpty) {
            freeformPrimary
        } else {
            VStack(spacing: 10) {
                Spacer(minLength: 0)
                Text("等待训练详情").font(.headline)
                Text("iPhone 正在同步这场训练的动作").font(.footnote).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Spacer(minLength: 0)
                Button { manager.requestTodayPlan() } label: {
                    Label("刷新训练", systemImage: "arrow.clockwise")
                }
                .buttonStyle(WatchFilledButtonStyle(tint: .cyan, prominent: false))
            }
        }
    }

    private var pausedPrimary: some View {
        VStack(spacing: 6) {
            Text("已暂停  \(manager.currentExercise?.name ?? manager.activeSessionTitle)")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.yellow)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(clock(manager.elapsedSeconds))
                .font(.system(size: 36, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(.yellow)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Spacer(minLength: 0)
            Button {
                manager.toggleWorkoutSession()
            } label: {
                Label("继续训练", systemImage: "play.fill")
            }
            .buttonStyle(WatchFilledButtonStyle(tint: .green))
            Button { askToEnd() } label: {
                Label("结束", systemImage: "xmark")
            }
            .buttonStyle(WatchFilledButtonStyle(tint: .red, prominent: false))
        }
    }

    // MARK: 力量：记这一组

    private func strengthPrimary(_ exercise: BojiWatchExerciseItem) -> some View {
        let complete = exercise.completedSets >= exercise.targetSets
        let sides = manager.sides
        let right = manager.editingRightSide
        let weight = (right ? sides?.rightWeight : sides?.leftWeight) ?? exercise.targetWeight
        let reps = (right ? sides?.rightReps : sides?.leftReps) ?? exercise.targetReps
        let kind = setKind(manager.nextTarget?.kind ?? "working")
        let detected = manager.liveDetectedReps > 0 ? "  识别 \(manager.liveDetectedReps) 次" : ""
        let subtitle = complete ? "已完成 \(exercise.targetSets) 组" : "\(kind)  \(setTitle(exercise))\(detected)"
        let split = sides?.isSplit == true && !complete
        // BUILD213 #3：左右分侧时右上角已有「左侧 / 右侧」，心率挪到副标题行。
        let heartSuffix = split && manager.heartRateBPM > 0 ? "  ♥ \(manager.heartRateBPM)" : ""
        let showsDetectToggle = !complete && exercise.durationSeconds == nil && !manager.isCardioOnlySession
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 4) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(exercise.name)
                        .font(.system(size: 16, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text(subtitle + heartSuffix)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                Spacer(minLength: 2)
                if let sides, split {
                    sideSwitch(sides)
                } else if manager.heartRateBPM > 0 {
                    heartBadge
                }
                if showsDetectToggle {
                    detectToggle
                }
            }
            if complete {
                Spacer(minLength: 0)
                Label("这个动作已完成", systemImage: "checkmark.circle.fill")
                    .font(.headline)
                    .foregroundStyle(.green)
                    .frame(maxWidth: .infinity)
                Spacer(minLength: 0)
                finishedAction
            } else if let seconds = exercise.durationSeconds {
                Spacer(minLength: 0)
                Group {
                    if let start = manager.timedSetStartedAt {
                        Text(start, style: .timer).foregroundStyle(.green)
                    } else {
                        Text("\(seconds) 秒").foregroundStyle(.primary)
                    }
                }
                .font(.system(size: 38, weight: .semibold, design: .rounded).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity)
                Text(manager.timedSetStartedAt == nil ? "目标时长" : "目标 \(seconds) 秒")
                    .font(.caption2).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                Spacer(minLength: 0)
                Button { manager.triggerManualSetCompletion() } label: {
                    Label(setButton(exercise), systemImage: manager.timedSetStartedAt == nil ? "timer" : "checkmark")
                }
                .buttonStyle(WatchFilledButtonStyle(tint: .green))
            } else {
                doseCells(exercise, weight: weight, reps: reps, needsWeight: manager.needsWeightEntry)
                Spacer(minLength: 0)
                if manager.needsWeightEntry {
                    // BUILD216 #1：手表与手机统一允许记 0 重量。未调重量时给橙色「无负重 (0) 完成 / 自重完成」，
                    // 轻点即确认 0 并完成本组；转表冠填入 > 0 或主动归零后直接变绿色「完成本组」。
                    Button {
                        manager.confirmWeightEntry()
                        manager.triggerManualSetCompletion()
                    } label: {
                        Label(exercise.zeroWeightActionTitle, systemImage: "checkmark")
                    }
                    .buttonStyle(WatchFilledButtonStyle(tint: .orange))
                } else {
                    Button { manager.triggerManualSetCompletion() } label: {
                        Label(setButton(exercise), systemImage: "checkmark")
                    }
                    .buttonStyle(WatchFilledButtonStyle(tint: .green))
                }
            }
        }
        .onAppear { resetCrownField() }
    }

    /// 重量 / 次数两个大格子：轻点选中（绿框），转表冠调。自重动作只有次数格。
    private func doseCells(_ exercise: BojiWatchExerciseItem, weight: Double, reps: Int, needsWeight: Bool) -> some View {
        let showsWeight = exercise.isBodyweight != true
        return HStack(spacing: 6) {
            if showsWeight {
                valueCell(needsWeight ? "—" : exercise.formattedWeightValue(fromKilograms: weight),
                          unit: needsWeight ? "转表冠调重" : exercise.resolvedWeightUnitLabel,
                          field: .weight, warn: needsWeight)
            } else {
                staticCell("自重", unit: "无需重量")
            }
            valueCell("\(reps)", unit: "次", field: .reps, warn: false)
        }
        .focusable(true)
        .focused($crownFocused)
        .bojiHideFocusRing()
        .digitalCrownRotation($crownValue, from: -100_000, through: 100_000, by: 1,
                              sensitivity: .low, isContinuous: false, isHapticFeedbackEnabled: false)
        .bojiOnChange(of: crownValue) { _, value in applyCrown(value) }
        .onAppear { crownFocused = true }
    }

    private func valueCell(_ value: String, unit: String, field: CrownField, warn: Bool) -> some View {
        let active = crownField == field
        return VStack(spacing: 0) {
            Text(value)
                .font(.system(size: 30, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(warn ? Color.orange : Color.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            Text(unit)
                .font(.caption2)
                .foregroundStyle(warn ? Color.orange : Color.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, minHeight: 58)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(active ? 0.16 : 0.09)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(active ? Color.green : Color.clear, lineWidth: 2))
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onTapGesture {
            crownField = field
            crownFocused = true
            WKInterfaceDevice.current().play(.click)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(field == .weight ? "重量 \(value) \(unit)" : "次数 \(value)")
        .accessibilityHint("轻点选中后转动表冠调整")
        .accessibilityAdjustableAction { direction in
            crownField = field
            switch direction {
            case .increment: adjust(field, steps: 1)
            case .decrement: adjust(field, steps: -1)
            @unknown default: break
            }
        }
    }

    private func staticCell(_ value: String, unit: String) -> some View {
        VStack(spacing: 0) {
            Text(value).font(.system(size: 22, weight: .semibold, design: .rounded))
                .lineLimit(1).minimumScaleFactor(0.6)
            Text(unit).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, minHeight: 58)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.06)))
    }

    private func sideSwitch(_ sides: BojiWatchSetTarget) -> some View {
        let right = manager.editingRightSide
        let done = right ? sides.rightCompleted == true : sides.leftCompleted == true
        return Button {
            manager.chooseSide(!right)
            WKInterfaceDevice.current().play(.click)
        } label: {
            HStack(spacing: 2) {
                Text(right ? "右侧" : "左侧")
                Image(systemName: done ? "checkmark" : "arrow.left.arrow.right")
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.cyan)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color.cyan.opacity(0.2)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("当前\(right ? "右侧" : "左侧")，轻点切换")
    }

    /// BUILD213 #3 + BOJI Q1.0：力量主页右上角的 BOJI Q1.0 自动识别开关。看起来 26pt，可点区域 32pt。
    private var detectToggle: some View {
        let on = manager.isAutoDetectEnabled
        let tint: Color = on ? Color(red: 0.48, green: 0.62, blue: 0.84) : .gray
        return Button {
            manager.toggleAutoDetect()
            flashHint(on ? "\(BojiQ1ModelIdentity.shortTitle) 已暂停，记组请点完成本组" : "\(BojiQ1ModelIdentity.shortTitle) 自动识别已开启")
        } label: {
            Image(systemName: on ? "waveform.path.ecg" : "hand.raised.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 26, height: 26)
                .background(Circle().fill(tint.opacity(0.24)))
                .frame(width: 32, height: 32)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .padding(.top, -4)
        .accessibilityLabel(on ? "\(BojiQ1ModelIdentity.shortTitle) 自动识别已开启" : "\(BojiQ1ModelIdentity.shortTitle) 自动识别已关闭")
        .accessibilityHint("轻点切换")
    }

    /// BUILD213 #2：选中重量格，提示转表冠。
    private func focusWeight() {
        crownField = .weight
        crownFocused = true
        WKInterfaceDevice.current().play(.click)
    }

    private var heartBadge: some View {
        HStack(spacing: 2) {
            Image(systemName: "heart.fill")
            Text("\(manager.heartRateBPM)").monospacedDigit()
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(.pink)
    }

    private func resetCrownField() {
        let bodyweight = manager.pendingConfirm?.exercise.isBodyweight ?? manager.currentExercise?.isBodyweight
        crownField = bodyweight == true ? .reps : .weight
    }

    private func applyCrown(_ value: Double) {
        let target = Int(value.rounded())
        let steps = target - crownApplied
        guard steps != 0 else { return }
        crownApplied = target
        adjust(crownField, steps: steps)
    }

    private func adjust(_ field: CrownField, steps: Int) {
        let pending = manager.pendingConfirm != nil
        switch field {
        case .weight:
            if pending { manager.adjustPendingWeight(steps: steps) } else { manager.adjustCurrentWeight(steps: steps) }
        case .reps:
            if pending { manager.adjustPendingReps(delta: steps) } else { manager.adjustCurrentReps(delta: steps) }
        }
    }

    @ViewBuilder private var finishedAction: some View {
        if exercises.allSatisfy({ $0.completedSets >= $0.targetSets }) {
            Button { askToEnd() } label: {
                Label("结束训练", systemImage: "flag.checkered")
            }
            .buttonStyle(WatchFilledButtonStyle(tint: .green))
        } else {
            Button {
                if let next = exercises.firstIndex(where: { $0.completedSets < $0.targetSets }) {
                    manager.selectExercise(at: next)
                } else {
                    manager.selectNextExercise()
                }
            } label: {
                Label("下一个动作", systemImage: "forward.end.fill")
            }
            .buttonStyle(WatchFilledButtonStyle(tint: .green))
        }
    }

    // MARK: 核对识别出来的一组

    private func confirmationPrimary(_ item: WatchWorkoutManager.PendingSetConfirmation) -> some View {
        let needsWeight = manager.pendingNeedsWeightEntry
        let baseSubtitle = item.usedDetectedReps
            ? (item.isTentativeReps ? "\(BojiQ1ModelIdentity.shortTitle) 请核对次数" : "\(BojiQ1ModelIdentity.shortTitle) 识别完成")
            : "\(BojiQ1ModelIdentity.shortTitle) 请核对计划次数"
        let effortTag: String = {
            if item.isNearFailure, let vl = item.velocityLossRatio {
                return "  掉速 \(Int((vl * 100).rounded()))% 近力竭"
            }
            if let tempo = item.tempoSecondsPerRep, tempo > 0 {
                return String(format: "  均 %.1fs/次", tempo)
            }
            return ""
        }()
        let queued = manager.queuedConfirmationCount > 0 ? "，另有 \(manager.queuedConfirmationCount) 组" : ""
        let brandBlue = Color(red: 0.48, green: 0.62, blue: 0.84)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 4) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.exercise.name)
                        .font(.system(size: 16, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text(baseSubtitle + effortTag + queued)
                        .font(.caption2)
                        .foregroundStyle(item.isNearFailure ? Color.orange : brandBlue)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                Spacer(minLength: 2)
                if item.isFreeform {
                    Button {
                        showingFreeformPicker = true
                    } label: {
                        Text("换动作")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(brandBlue.opacity(0.35), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            doseCells(item.exercise, weight: item.weight, reps: item.reps, needsWeight: needsWeight)
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                Button { manager.rejectPendingSet() } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(WatchFilledButtonStyle(tint: .gray, prominent: false))
                .frame(width: 54)
                .accessibilityLabel("忽略本组")
                Button {
                    if needsWeight { manager.confirmPendingWeightEntry() }
                    manager.confirmPendingSet()
                } label: {
                    Label(needsWeight ? item.exercise.zeroWeightConfirmTitle : "确认本组", systemImage: "checkmark")
                }
                .buttonStyle(WatchFilledButtonStyle(tint: needsWeight ? .orange : .green))
            }
        }
        .id(item.id)
        .onAppear { resetCrownField() }
        .sheet(isPresented: $showingFreeformPicker) {
            freeformCandidateSheet(item)
        }
    }

    // MARK: BOJI Q2.0 空白模板自由开练主页 + Top-3 换动作页 + 开发者采集 HUD

    private var freeformPrimary: some View {
        let brandBlue = Color(red: 0.48, green: 0.62, blue: 0.84)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 4) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("自由开练")
                        .font(.system(size: 16, weight: .semibold))
                    Text(manager.liveDetectedReps > 0 ? "正在识别 \(manager.liveDetectedReps) 次" : "BOJI Q 自动识别中")
                        .font(.caption2)
                        .foregroundStyle(brandBlue)
                }
                Spacer(minLength: 2)
                if manager.heartRateBPM > 0 { heartBadge }
                detectToggle
            }
            Spacer(minLength: 0)
            VStack(spacing: 4) {
                Text(clock(manager.elapsedSeconds))
                    .font(.system(size: 32, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(brandBlue)
                Text("直接开始任意力量动作，停稳后自动弹出动作与次数")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            Spacer(minLength: 0)
        }
    }

    private func freeformCandidateSheet(_ item: WatchWorkoutManager.PendingSetConfirmation) -> some View {
        NavigationStack {
            List {
                if !item.freeformCandidates.isEmpty {
                    Section("识别推荐") {
                        ForEach(item.freeformCandidates) { cand in
                            Button {
                                manager.selectPendingFreeformCandidate(cand)
                                showingFreeformPicker = false
                            } label: {
                                HStack {
                                    Text(cand.exerciseName).font(.footnote.weight(.semibold))
                                    Spacer()
                                    Text("\(Int((cand.confidence * 100).rounded()))%")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                Section("全部核心动作") {
                    ForEach(BojiQ2Taxonomy.positiveClasses) { cls in
                        Button {
                            manager.selectPendingFreeformCandidate(
                                BojiQ2Candidate(canonicalClass: cls, exerciseName: cls.defaultExerciseName, confidence: 1.0)
                            )
                            showingFreeformPicker = false
                        } label: {
                            HStack {
                                Text(cls.defaultExerciseName).font(.footnote)
                                Spacer()
                                Text(cls.muscleGroup).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("选择动作")
        }
    }

    private var collectorOverlayView: some View {
        let brandBlue = Color(red: 0.48, green: 0.62, blue: 0.84)
        return ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("BOJI Q2 采录")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(brandBlue)
                    Spacer()
                    Text("\(collector.capturedSetsCount)组 / \(collector.capturedNegClipsCount)负")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                if collector.countdownSeconds > 0 {
                    Text("\(collector.countdownSeconds)")
                        .font(.system(size: 46, weight: .bold, design: .rounded))
                        .foregroundStyle(.orange)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                } else if collector.mode == .continuousSet {
                    Text(collector.activeExerciseName)
                        .font(.headline)
                        .lineLimit(1)
                    Text("采组中 \(clock(collector.elapsedSeconds))")
                        .font(.system(size: 24, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.green)
                    HStack(spacing: 8) {
                        Button { collectorFinishReps = max(1, collectorFinishReps - 1) } label: { Image(systemName: "minus") }
                            .buttonStyle(.bordered)
                        Text("\(collectorFinishReps) 次")
                            .font(.headline.monospacedDigit())
                            .frame(maxWidth: .infinity)
                        Button { collectorFinishReps = min(50, collectorFinishReps + 1) } label: { Image(systemName: "plus") }
                            .buttonStyle(.bordered)
                    }
                    Button {
                        collector.markSetEnd(trueReps: collectorFinishReps, weightKg: collector.activeWeightKg)
                    } label: {
                        Label("结束并保存本组", systemImage: "checkmark.circle.fill")
                    }
                    .buttonStyle(WatchFilledButtonStyle(tint: .green))
                } else if collector.mode == .negativeBurst {
                    Text(collector.activeExerciseName)
                        .font(.headline)
                    Text("负样本连录 \(clock(collector.elapsedSeconds))")
                        .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.orange)
                    Button { collector.stopCollector() } label: {
                        Label("结束负样本采集", systemImage: "stop.fill")
                    }
                    .buttonStyle(WatchFilledButtonStyle(tint: .red))
                } else {
                    Text("组间自动切负样本中 \(clock(collector.elapsedSeconds))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Button {
                        showingCollectorClassPicker = true
                    } label: {
                        Label(collector.activeExerciseName, systemImage: "list.bullet")
                            .lineLimit(1)
                    }
                    .buttonStyle(WatchFilledButtonStyle(tint: brandBlue, prominent: false))
                    Button {
                        collector.markSetStart(canonicalClass: collector.activeClass, exerciseName: collector.activeExerciseName, weightKg: collector.activeWeightKg)
                    } label: {
                        Label("开始采下一组", systemImage: "record.circle")
                    }
                    .buttonStyle(WatchFilledButtonStyle(tint: .green))
                    Button { collector.stopCollector() } label: {
                        Label("结束采录", systemImage: "xmark")
                    }
                    .buttonStyle(WatchFilledButtonStyle(tint: .red, prominent: false))
                }
                if let banner = collector.statusBanner {
                    Text(banner)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 2)
        }
        .sheet(isPresented: $showingCollectorClassPicker) {
            NavigationStack {
                List {
                    ForEach(BojiQ2Taxonomy.positiveClasses) { cls in
                        Button {
                            collector.markSetStart(canonicalClass: cls, exerciseName: cls.defaultExerciseName)
                            showingCollectorClassPicker = false
                        } label: {
                            HStack {
                                Text(cls.defaultExerciseName).font(.footnote)
                                Spacer()
                                Text(cls.muscleGroup).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .navigationTitle("选择采集动作")
            }
        }
    }

    // MARK: 组间休息

    private var restPrimary: some View {
        let remaining = manager.restRemainingSeconds
        let total = max(1, manager.restTotalSeconds, remaining)
        let color: Color = manager.isRestPaused ? .yellow : (manager.readyForNextSetHint ? .green : .cyan)
        let title = manager.isRestPaused ? "休息已暂停，轻点继续" : (manager.readyForNextSetHint ? "心率已回落，可以开始" : "组间休息，轻点暂停")
        let next = manager.currentExercise.flatMap { $0.completedSets < $0.targetSets ? $0 : nil }
        let ringWidth: CGFloat = 6
        return VStack(spacing: 5) {
            // BUILD213 #5：心率放到标题行右边（和训练页同一个位置），环里只放倒计时。
            HStack(spacing: 4) {
                Text(title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 2)
                if manager.heartRateBPM > 0 { heartBadge }
            }
            // BUILD213 #5：原来线沿边界居中画（7pt 有一半画到外面），尺寸又撑满剩余空间，上下文字和按钮都贴着它。
            // 现在直径取可用宽高里较小的那个再减 4pt，线往里画，不超出自己的范围。
            GeometryReader { geo in
                let diameter = max(44, min(geo.size.width, geo.size.height) - 4)
                ZStack {
                    Circle().strokeBorder(color.opacity(0.22), lineWidth: ringWidth)
                    Circle()
                        .inset(by: ringWidth / 2)
                        .trim(from: 0, to: CGFloat(Double(remaining) / Double(total)))
                        .stroke(color, style: StrokeStyle(lineWidth: ringWidth, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.linear(duration: 0.9), value: remaining)
                    Text(clock(remaining))
                        .font(.system(size: max(18, diameter * 0.27), weight: .semibold, design: .rounded).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .padding(.horizontal, ringWidth + 8)
                }
                .frame(width: diameter, height: diameter)
                .contentShape(Circle())
                .onTapGesture { manager.toggleRestPause() }
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("剩余休息 \(remaining) 秒")
            .accessibilityHint(manager.isRestPaused ? "轻点继续休息" : "轻点暂停休息")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { manager.toggleRestPause() }
            if let next {
                Text("下一组 \(next.name)  \(dose(next))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            HStack(spacing: 6) {
                Button { manager.extendRest(by: 30) } label: { Text("+30 秒") }
                    .buttonStyle(WatchFilledButtonStyle(tint: .cyan, prominent: false))
                Button { manager.skipRest() } label: { Text("跳过") }
                    .buttonStyle(WatchFilledButtonStyle(tint: .green))
            }
        }
    }

    // MARK: 有氧 / 跑步

    private func cardioPrimary(_ exercise: BojiWatchExerciseItem) -> some View {
        let run = manager.wristWorkout?.run
        let machine = run?.indoorMachine ?? BojiCardioMachineKind.infer(from: exercise.name)
        let symbol = run?.indoorMachine?.symbol ?? (run != nil ? "figure.run" : machine.symbol)
        let swimming = machine == .swimming && (run == nil || run?.indoorMachine != nil)
        let showsPace = run?.showsPace ?? (machine == .treadmill)
        let km = manager.distanceKM
        let planSegment = run == nil && !phoneMonitor
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Image(systemName: symbol).foregroundStyle(.green)
                Text(exercise.name).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                if phoneMonitor {
                    Image(systemName: "iphone").foregroundStyle(.secondary)
                }
            }
            .font(.footnote.weight(.semibold))
            Text(clock(manager.elapsedSeconds))
                .font(.system(size: 40, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(.yellow)
                .lineLimit(1)
                .minimumScaleFactor(0.55)
            metricLine(manager.heartRateBPM > 0 ? "\(manager.heartRateBPM)" : "--", "次/分", symbol: "heart.fill", tint: .pink)
            metricLine("\(Int(manager.activeEnergyKcal))", "千卡", symbol: "flame.fill", tint: .orange)
            if km > 0 {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    metricLine(swimming ? "\(Int((km * 1000).rounded()))" : km.formatted(.number.precision(.fractionLength(2))),
                               swimming ? "米" : "公里", symbol: nil, tint: .primary)
                    if showsPace && km >= 0.05 && manager.elapsedSeconds > 0 {
                        Text("\(clock(Int((Double(manager.elapsedSeconds) / km).rounded())))/公里")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                    }
                }
            }
            if run == .outdoor && manager.locationDenied {
                Text(manager.locationStatusMessage ?? "定位未开启，无法记录路线。")
                    .font(.caption2).foregroundStyle(.orange)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            if planSegment {
                if exercise.completedSets < exercise.targetSets {
                    Button { manager.triggerManualSetCompletion() } label: {
                        Label(manager.timedSetStartedAt == nil ? "开始本段" : "完成本段",
                              systemImage: manager.timedSetStartedAt == nil ? "timer" : "checkmark")
                    }
                    .buttonStyle(WatchFilledButtonStyle(tint: .green))
                } else {
                    finishedAction
                }
            }
        }
    }

    private func metricLine(_ value: String, _ unit: String, symbol: String?, tint: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(value)
                .font(.system(size: 26, weight: .semibold, design: .rounded).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if let symbol {
                Image(systemName: symbol).font(.caption.weight(.bold)).foregroundStyle(tint)
            }
            Text(unit).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
        }
    }

    // MARK: 指标页（力量）

    private var metrics: some View {
        let done = exercises.reduce(0) { $0 + $1.completedSets }
        let total = exercises.reduce(0) { $0 + $1.targetSets }
        return VStack(alignment: .leading, spacing: 0) {
            Text(clock(manager.elapsedSeconds))
                .font(.system(size: 36, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(.yellow)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            metricLine("\(Int(manager.activeEnergyKcal))", "千卡", symbol: "flame.fill", tint: .orange)
            metricLine(manager.heartRateBPM > 0 ? "\(manager.heartRateBPM)" : "--", "次/分", symbol: "heart.fill", tint: .pink)
            metricLine("\(done)/\(total)", "组", symbol: nil, tint: .primary)
            ProgressView(value: Double(min(done, total)), total: Double(max(1, total)))
                .tint(.green)
                .padding(.vertical, 3)
            Text("动作 \(manager.completedExerciseCount)/\(exercises.count)  共 \(manager.totalCompletedReps) 次")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: 全部动作（从控制页打开）

    private var exerciseList: some View {
        List {
            Section("全部动作") {
                ForEach(Array(exercises.enumerated()), id: \.element.id) { index, item in
                    let done = item.completedSets >= item.targetSets
                    let selected = manager.selectedIndex == index
                    Button {
                        if !selected { manager.selectExercise(at: index) }
                        showingExercises = false
                        returnToWorkout()
                    } label: {
                        row(item.name, done ? "checkmark.circle.fill" : (selected ? "play.fill" : "circle"),
                            done ? .green : (selected ? .cyan : .secondary),
                            "\(item.completedSets)/\(item.targetSets) 组" + (selected ? "（当前）" : ""))
                    }
                }
            }
            let cells = manager.setHeatCells
            if cells.contains(where: \.isCompleted) {
                Section("每组相对容量") {
                    Chart {
                        ForEach(Array(cells.enumerated()), id: \.element.id) { index, cell in
                            BarMark(x: .value("组", index + 1), y: .value("相对容量", cell.intensity))
                                .foregroundStyle(Color.green)
                        }
                    }
                    .chartXAxis(.hidden).chartYAxis(.hidden).frame(height: 66)
                }
            }
        }
    }

    // MARK: - 健康与总结

    private var health: some View {
        let steps = manager.effectiveLocalStepsToday ?? manager.todayPlan?.healthOverview?.steps
        let sleep = manager.effectiveLocalSleepMinutes ?? manager.todayPlan?.healthOverview?.sleepMinutes
        let today = manager.effectiveLocalTodayHourlySteps
        let yesterday = manager.effectiveLocalYesterdayHourlySteps
        return List {
            notices
            Section {
                Text(steps.map { $0.formatted() } ?? "暂无数据").font(.title2.bold().monospacedDigit())
                    .foregroundStyle(.green)
                if !today.isEmpty || !yesterday.isEmpty {
                    Chart {
                        ForEach(today.indices, id: \.self) { hour in
                            LineMark(x: .value("小时", hour), y: .value("步数", today[hour]), series: .value("日期", "今天"))
                                .foregroundStyle(Color.green)
                        }
                        ForEach(yesterday.indices, id: \.self) { hour in
                            LineMark(x: .value("小时", hour), y: .value("步数", yesterday[hour]), series: .value("日期", "昨天"))
                                .foregroundStyle(Color.gray)
                        }
                    }.chartXScale(domain: 0...23).chartXAxis(.hidden).chartYAxis(.hidden).frame(height: 72)
                    if let now = today.last, yesterday.indices.contains(today.count - 1) {
                        let delta = Int(now - yesterday[today.count - 1])
                        Text("较昨日同一小时\(delta >= 0 ? "多" : "少") \(abs(delta)) 步")
                            .font(.footnote).fixedSize(horizontal: false, vertical: true)
                    }
                }
            } header: {
                Text("今日步数")
            } footer: {
                if !today.isEmpty && !yesterday.isEmpty { Text("绿色为今天，灰色为昨天。") }
            }
            Section("昨晚睡眠") {
                Text(sleep.map { "\($0 / 60) 小时 \($0 % 60) 分" } ?? "暂无睡眠记录")
                    .font(.headline).fixedSize(horizontal: false, vertical: true)
            }
            Section {
                if manager.isLoadingLocalHealth { ProgressView("正在更新") }
                else { Button("刷新健康数据") { refreshHealth() } }
            } footer: {
                if let date = manager.effectiveLocalHealthUpdatedAt ?? manager.todayPlan?.healthOverview?.updatedAt {
                    Text("更新于 \(date.formatted(date: .omitted, time: .shortened))")
                } else {
                    Text("请授权读取 Apple 健康中的步数与睡眠。")
                }
            }
        }.task { refreshHealth() }
    }

    private func refreshHealth() {
        manager.refreshLocalHealthOverview()
        manager.requestTodayPlan(refreshHealth: true)
    }

    private var summary: some View {
        List {
            notices
            if let result = manager.lastWorkout {
                let cardio = result.run != nil || (!result.exercises.isEmpty && result.exercises.allSatisfy(\.isCardio))
                let symbol = result.run?.indoorMachine?.symbol ?? (result.run != nil ? "figure.run" : (cardio ? "figure.mixed.cardio" : "dumbbell.fill"))
                Section {
                    row(result.title, symbol, .green, result.startedAt.formatted(date: .abbreviated, time: .shortened))
                    metric("训练用时", clock(result.elapsedSeconds))
                    if cardio && result.distanceKM > 0 {
                        distance(result.distanceKM, swimming: result.run?.indoorMachine == .swimming)
                        if result.run?.showsPace == true { pace(result.elapsedSeconds, km: result.distanceKM) }
                    }
                    if !cardio {
                        setSummary(result.exercises)
                        let reps = result.completed.reduce(0) { $0 + max(0, $1.reps) }
                        if reps > 0 { metric("总次数", "\(reps)") }
                    }
                    if let bpm = result.averageHeartRate { metric("平均心率", "\(bpm) 次/分") }
                    if result.energyKcal > 0 { metric("活动消耗", "\(Int(result.energyKcal)) 千卡") }
                }
                Section {
                    if let sync = manager.workoutSyncLabel {
                        row(sync, "iphone", manager.canRetryLastWorkout ? .orange : .green)
                    }
                    row(healthStatus(result.healthState), "heart.fill", .pink)
                    if manager.canRetryLastWorkout {
                        Button("重试同步") { manager.retryWorkoutSync() }
                    }
                }
            } else {
                setSummary(exercises)
                Text("训练已在 iPhone 保存")
            }
            Button("完成") { path.removeAll() }
        }
    }

    private func distance(_ km: Double, swimming: Bool) -> some View {
        metric("距离", swimming ? "\(Int((km * 1000).rounded())) 米" :
               "\(km.formatted(.number.precision(.fractionLength(2)))) 公里")
    }

    @ViewBuilder private func pace(_ seconds: Int, km: Double) -> some View {
        if km >= 0.05 && seconds > 0 {
            metric("平均配速", "\(clock(Int((Double(seconds) / km).rounded()))) / 公里")
        }
    }

    private func metric(_ title: String, _ value: String) -> some View {
        ViewThatFits(in: .horizontal) {
            LabeledContent(title, value: value).fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading) {
                Text(title).font(.footnote).foregroundStyle(.secondary)
                Text(value)
            }.fixedSize(horizontal: false, vertical: true)
        }.monospacedDigit()
    }

    private func setSummary(_ items: [BojiWatchExerciseItem]) -> some View {
        let done = items.reduce(0) { $0 + $1.completedSets }
        let total = items.reduce(0) { $0 + $1.targetSets }
        return metric("完成组数", "\(done)/\(total)")
    }

    // MARK: - 开始、息屏和体验

    private func countdownView(_ seconds: Int, local: Bool) -> some View {
        VStack(spacing: 8) {
            Text("\(seconds)")
                .font(.system(size: 80, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(.green)
            if local {
                Button("取消", role: .cancel) { cancelCountdown() }
            } else {
                Text("由 iPhone 开始").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func startCountdown(_ choice: StartChoice) {
        cancelCountdown()
        guard manager.phoneWritesAllowed else { path.removeAll(); return }
        countdown = 3
        countdownTask = Task { @MainActor in
            for second in [3, 2, 1] {
                guard !Task.isCancelled else { return }
                countdown = second
                WKInterfaceDevice.current().play(.click)
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            countdown = nil
            countdownTask = nil
            path.removeAll()
            guard !manager.hasWorkout else { return }
            returnToWorkout()
            switch choice {
            case .today: manager.startToday()
            case .template(let template): manager.startTemplate(template)
            case .cardio(let kind): manager.startCardio(kind)
            }
            if manager.hasWorkout { WKInterfaceDevice.current().play(.start) }
        }
    }

    private func cancelCountdown() {
        countdownTask?.cancel()
        countdownTask = nil
        countdown = nil
    }

    // MARK: 息屏（BUILD213 #6）

    /// 息屏时按当前状态只放最该看的内容：一个大数字、一行说明、底部一行小字，力量训练再加一条细进度条。
    /// 纯黑底、不用实心色块、只用调暗的强调色、不加动画；用时和休息倒计时用系统计时文字，息屏也按秒走。
    private var alwaysOn: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(aodStatus)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(aodAccent.opacity(0.75))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            aodBig
                .font(.system(size: aodBigSize, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(Color.white.opacity(0.88))
                .lineLimit(1)
                .minimumScaleFactor(0.45)
            if let detail = aodDetail {
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
            }
            Spacer(minLength: 0)
            aodFooter
            if showsAODProgress { aodProgress }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture { revealed = true }
    }

    private enum AODState { case paused, pending, resting, cardio, working, idle }

    private var aodState: AODState {
        if manager.isSessionPaused && !phoneMonitor { return .paused }
        if manager.pendingConfirm != nil { return .pending }
        if resting { return .resting }
        if isCardioSession { return .cardio }
        if let exercise = manager.currentExercise, exercise.completedSets < exercise.targetSets,
           manager.plan?.detailsPending != true { return .working }
        return .idle
    }

    private var aodAccent: Color {
        switch aodState {
        case .paused: return .yellow
        case .pending: return .green
        case .resting: return manager.readyForNextSetHint ? .green : .cyan
        case .cardio: return .green
        case .working, .idle: return .orange
        }
    }

    private var aodStatus: String {
        switch aodState {
        case .paused: return "已暂停"
        case .pending: return "识别到一组"
        case .resting: return manager.isRestPaused ? "休息已暂停" : "组间休息"
        case .cardio: return manager.currentExercise?.name ?? manager.activeSessionTitle
        case .working: return "当前这一组"
        case .idle: return manager.activeSessionTitle
        }
    }

    private var aodBigSize: CGFloat {
        switch aodState {
        case .paused, .pending, .working: return 30
        default: return 40
        }
    }

    /// 当前这一组的重量和次数（和主页同一套取值：分侧动作取当前这一侧）。
    private func aodDose(_ exercise: BojiWatchExerciseItem) -> String {
        if let seconds = exercise.durationSeconds { return "\(seconds) 秒" }
        let right = manager.editingRightSide
        let weight = (right ? manager.sides?.rightWeight : manager.sides?.leftWeight) ?? exercise.targetWeight
        let reps = (right ? manager.sides?.rightReps : manager.sides?.leftReps) ?? exercise.targetReps
        if exercise.isBodyweight == true { return "自重 × \(reps)" }
        if manager.needsWeightEntry { return "— × \(reps)" }
        guard weight > 0 else { return "\(reps) 次" }
        return "\(exercise.formattedWeightValue(fromKilograms: weight)) \(exercise.resolvedWeightUnitLabel) × \(reps)"
    }

    @ViewBuilder private var aodBig: some View {
        switch aodState {
        case .paused:
            Text("已暂停")
        case .pending:
            Text("识别 \(manager.pendingConfirm?.reps ?? 0) 次")
        case .resting:
            if let deadline = manager.restDeadlineDate, deadline > Date() {
                Text(timerInterval: Date()...deadline, countsDown: true)
            } else {
                Text(clock(manager.restRemainingSeconds))
            }
        case .working:
            if let exercise = manager.currentExercise { Text(aodDose(exercise)) } else { aodElapsed }
        case .cardio, .idle:
            aodElapsed
        }
    }

    @ViewBuilder private var aodElapsed: some View {
        if let anchor = manager.elapsedAnchorDate {
            Text(anchor, style: .timer)
        } else {
            Text(clock(manager.elapsedSeconds))
        }
    }

    private var aodDetail: String? {
        switch aodState {
        case .paused:
            return "已用时 \(clock(manager.elapsedSeconds))"
        case .pending:
            return manager.pendingConfirm.map { "抬腕确认  \($0.exercise.name)" }
        case .resting:
            if let next = manager.currentExercise, next.completedSets < next.targetSets {
                return "下一组 \(aodDose(next))"
            }
            return nil
        case .working:
            return manager.currentExercise.map { "\($0.name)  \(setTitle($0))" }
        case .cardio:
            let kcal = Int(manager.activeEnergyKcal)
            let km = manager.distanceKM
            if km > 0 { return "\(kcal) 千卡  \(km.formatted(.number.precision(.fractionLength(2)))) 公里" }
            return "\(kcal) 千卡"
        case .idle:
            return manager.currentExercise?.name
        }
    }

    @ViewBuilder private var aodFooter: some View {
        let bpm = manager.heartRateBPM
        let extra: String? = {
            switch aodState {
            case .working: return manager.liveDetectedReps > 0 ? "已识别 \(manager.liveDetectedReps) 次" : nil
            case .resting: return manager.readyForNextSetHint ? "心率已回落" : nil
            default: return nil
            }
        }()
        if bpm > 0 || extra != nil {
            HStack(spacing: 4) {
                if bpm > 0 {
                    Image(systemName: "heart.fill").foregroundStyle(Color.pink.opacity(0.7))
                    Text("\(bpm)").monospacedDigit()
                }
                if let extra {
                    if bpm > 0 { Text("/") }
                    Text(extra).foregroundStyle(aodState == .resting ? Color.green.opacity(0.8) : Color.secondary)
                }
            }
            .font(.caption2.weight(.medium))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
    }

    private var showsAODProgress: Bool {
        !isCardioSession && !exercises.isEmpty && exercises.contains { !$0.isCardio }
    }

    /// 整场进度：一个动作一段的细分段条（不用圆环）。
    private var aodProgress: some View {
        let items = Array(exercises.prefix(12))
        return HStack(spacing: 2) {
            ForEach(items) { item in
                let fraction = item.targetSets > 0 ? min(1, Double(item.completedSets) / Double(item.targetSets)) : 0
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.18))
                        Capsule().fill(Color.green.opacity(0.65))
                            .frame(width: geo.size.width * fraction)
                    }
                }
                .frame(height: 3)
            }
        }
        .padding(.top, 3)
        .accessibilityHidden(true)
    }

    private var tryOut: some View {
        ScrollView {
            VStack(spacing: 8) {
                Text("动作识别体验").font(.footnote).foregroundStyle(.secondary)
                Text(manager.tryOutExerciseName).font(.headline)
                switch manager.tryOutPhase {
                case .countdown(let n):
                    Text("\(n)").font(.largeTitle.bold())
                    Text("准备开始")
                case .active:
                    Text("\(manager.tryOutLiveReps)").font(.largeTitle.bold().monospacedDigit()).foregroundStyle(.green)
                    Text("实时次数")
                case .finished: Text("完成").font(.title2.bold()).foregroundStyle(.green)
                case .idle: EmptyView()
                }
            }.multilineTextAlignment(.center)
        }
    }

    // MARK: - 文案

    private func dose(_ exercise: BojiWatchExerciseItem, weight: Double? = nil, reps: Int? = nil) -> String {
        if let seconds = exercise.durationSeconds { return "\(seconds) 秒" }
        let kg = weight ?? exercise.targetWeight
        let count = "\(reps ?? exercise.targetReps) 次"
        if exercise.isBodyweight == true { return "自重 × \(count)" }
        guard kg > 0 else { return count }
        return "\(exercise.formattedWeightValue(fromKilograms: kg)) \(exercise.resolvedWeightUnitLabel) × \(count)"
    }

    private func setTitle(_ exercise: BojiWatchExerciseItem) -> String {
        "第 \(min(exercise.targetSets, exercise.completedSets + 1))/\(exercise.targetSets) 组"
    }

    private func setButton(_ exercise: BojiWatchExerciseItem) -> String {
        if manager.sides != nil { return manager.editingRightSide ? "完成右侧" : "完成左侧" }
        if exercise.durationSeconds != nil && manager.timedSetStartedAt == nil { return "开始计时" }
        return "完成本组"
    }

    private func setKind(_ value: String) -> String {
        switch value {
        case "warmup": return "热身"
        case "failure": return "力竭"
        case "dropSet": return "递减"
        default: return "正式"
        }
    }

    private func healthStatus(_ status: String?) -> String {
        switch status {
        case "saved": return "已写入 Apple 健康"
        case "failed": return "Apple 健康保存失败"
        case "saving": return "正在写入 Apple 健康"
        case "discarded": return "末段过短，Apple 健康未单独记录"
        case "unconfirmed": return "Apple 健康保存状态待确认"
        default: return "Apple 健康无写入记录"
        }
    }

    private func clock(_ seconds: Int) -> String {
        let t = max(0, seconds)
        if t >= 3600 { return String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) }
        return String(format: "%02d:%02d", t / 60, t % 60)
    }
}

/// 训练页的主按钮：整行宽、44pt 高的圆角胶囊。prominent 为实心（主操作），否则为浅色底（次要操作）。
private struct WatchFilledButtonStyle: ButtonStyle {
    var tint: Color
    var prominent = true

    func makeBody(configuration: Configuration) -> some View {
        WatchFilledButtonBody(configuration: configuration, tint: tint, prominent: prominent)
    }
}

private struct WatchFilledButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let tint: Color
    let prominent: Bool
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold, design: .rounded))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .foregroundStyle(prominent ? Color.black : tint)
            .frame(maxWidth: .infinity, minHeight: 44)
            .padding(.horizontal, 6)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(prominent ? tint : tint.opacity(0.24)))
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
    }
}

private extension View {
    /// 表冠调值时选中的格子已经有自己的绿框，系统焦点框会叠成两层；watchOS 10 起关掉系统那一层（watchOS 9 无此接口，保持系统样式）。
    @ViewBuilder func bojiHideFocusRing() -> some View {
        if #available(watchOS 10.0, *) { focusEffectDisabled() } else { self }
    }
}

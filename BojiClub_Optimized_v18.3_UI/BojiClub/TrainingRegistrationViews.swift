import SwiftUI

// 训练登记页组件（任务书 4.1）。业务写入口仍走 AppStore；此处只做展示与交互组织。

// MARK: - 训练用时

/// 顶栏中间的训练用时。按实际开始时间累计；未开始或补记历史不编造用时。
struct TrainingElapsedLabel: View {
    let date: Date
    @EnvironmentObject private var store: AppStore
    /// BUILD199：手表上发起的有氧 / 跑步由手表计时，顶栏跟手表的用时走（原来全是有氧时只算已完成的有氧，进行中一直是 00:00）。
    @ObservedObject private var watchLive = WatchLiveWorkoutCoordinator.shared
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            HStack(spacing: 5) {
                Circle()
                    .fill(BojiColor.timerAccent)
                    .frame(width: 6, height: 6)
                Text(label(at: context.date))
                    .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(BojiColor.timerAccent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(minWidth: 86)
        }
        .accessibilityLabel("训练用时")
    }

    private func label(at now: Date) -> String {
        let raw = store.log(for: date)
        let log = raw.trainingLog
        guard !ClubDates.isFuture(date) else { return "未开始" }
        let activeSession = raw.activeWorkoutSessionID ?? raw.workoutSessions?.first?.id
        if watchLive.live?.isStrength == false, watchLive.isWatchLive(sessionID: activeSession) {
            return clock(TimeInterval(watchLive.currentElapsed(at: now)))
        }
        if let frozen = watchLive.endedElapsed(sessionID: activeSession) {
            return clock(TimeInterval(frozen))
        }
        // v11 #11：当前场次全是有氧时，顶部用时严格对齐已完成有氧总时长（开练前 00:00，完成后与有氧卡一致），不再出现墙钟空跑漂移。
        if !log.exercises.isEmpty && log.exercises.allSatisfy(\.isCardioExercise) {
            let cardioSeconds = log.exercises
                .flatMap(\.sets)
                .filter(\.validCompletion)
                .reduce(0) { $0 + ($1.durationSeconds ?? 0) }
            return clock(TimeInterval(cardioSeconds))
        }
        if let duration = WorkoutTiming.completedDuration(raw, on: date, now: now) {
            return clock(duration)
        }
        if let start = log.workoutStartedAt ?? raw.workoutStartedAt {
            let session = raw.activeWorkoutSessionID ?? raw.workoutSessions?.first?.id
            let pause = ClubWorkoutPauseStorage.load(owner: store.editingAccountID ?? 0, date: date,
                                                     sessionID: session, now: now)
            let sessionRecord = raw.workoutSessions?.first(where: { $0.id == session })
            let duration = sessionRecord?.pauseIntervals != nil
                ? max(0, now.timeIntervalSince(start) - (sessionRecord?.pausedSeconds(through: now) ?? 0))
                : (pause?.elapsed(startedAt: start, now: now) ?? max(0, now.timeIntervalSince(start)))
            return clock(duration)
        }
        if ClubDates.calendar.isDateInToday(date) && !log.exercises.isEmpty {
            return "00:00"
        }
        return "—:—"
    }

    private func clock(_ interval: TimeInterval) -> String {
        let seconds = max(0, Int(interval.rounded(.down)))
        if seconds >= 3600 {
            return String(format: "%d:%02d:%02d", seconds / 3600, (seconds % 3600) / 60, seconds % 60)
        }
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}

// MARK: - 提示带：训练建议（仅展示已有可靠依据，不制造建议）

/// 动作完成后的极简一行提示条：单行紧凑、信息聚焦，避免多行灰块占空间。
struct TrainingSuggestionBand: View {
    var symbol: String = "arrow.up.right"
    let headline: String
    let detail: String?

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(BojiColor.textPrimary)
                .frame(width: 20, height: 20)
                .background(BojiColor.cardSurface, in: Circle())
                .overlay(Circle().strokeBorder(BojiColor.outline, lineWidth: 0.5))
            Text(headline)
                .font(.system(size: 13, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(BojiColor.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Spacer(minLength: 6)
            if let detail, !detail.isEmpty {
                Text(detail)
                    .font(.system(size: 13, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(BojiColor.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 34)
        .background(BojiColor.subtleSurface.opacity(0.65), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(BojiColor.outline, lineWidth: 0.5))
    }
}

// MARK: - 展开动作卡头部

struct TrainingExerciseHeader: View {
    let exercise: Exercise
    let completed: Int
    let expanded: Bool
    let moreMenu: AnyView
    let toggle: () -> Void
    /// v13 #9：动作名旁的轻量按钮（动作要领），永远不折行、不被长动作名挤掉。
    var titleAccessory: AnyView? = nil
    /// 次要入口（上次/第一次练等），挂在“已完成 x/y 组”旁，不单独占行。
    var secondaryChips: AnyView? = nil
    var body: some View {
        // v13 #9：动作要领移到第一行动作名旁并锁定不换行；第二行只留「0/3 组 · 休 X:XX · 上次/第一次练」，清爽不折叠。
        HStack(alignment: .top, spacing: BojiSpace.general) {
            if !exercise.isCardioExercise {
                BojiExerciseThumb(exercise: exercise, side: 48)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: toggle)
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(exercise.displayName)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .contentShape(Rectangle())
                        .onTapGesture(perform: toggle)
                    if exercise.effectiveUnilateral {
                        Text(exercise.effectiveSplitSides ? "单侧分左右" : "单侧")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(BojiColor.actionBlue)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(BojiColor.actionBlue.opacity(0.11), in: Capsule())
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    if let titleAccessory {
                        titleAccessory
                            .fixedSize(horizontal: true, vertical: false)
                            .layoutPriority(2)
                    }
                    Spacer(minLength: 0)
                        .contentShape(Rectangle())
                        .onTapGesture(perform: toggle)
                }

                if exercise.isCardioExercise {
                    Text(exercise.equipment ?? (exercise.isRunningExercise ? "户外 GPS / 跑步机" : "有氧计时"))
                        .bojiFont(.label).foregroundStyle(BojiColor.textSecondary)
                        .onTapGesture(perform: toggle)
                } else {
                    HStack(spacing: 10) {
                        HStack(alignment: .firstTextBaseline, spacing: 1) {
                            Text("\(completed)")
                                .foregroundStyle(completed > 0 && completed >= exercise.sets.count ? BojiColor.emerald : BojiColor.textPrimary)
                            Text("/\(exercise.sets.count) 组")
                        }
                        .fixedSize()
                        .onTapGesture(perform: toggle)

                        if let seconds = exercise.restSeconds {
                            Text(seconds == 0 ? "不自动休息" : "休 \(seconds / 60):\(String(format: "%02d", seconds % 60))")
                                .fixedSize()
                                .onTapGesture(perform: toggle)
                        }
                        if let secondaryChips {
                            secondaryChips
                        }
                        Spacer(minLength: 0)
                    }
                    .font(.system(size: 13, weight: .medium).monospacedDigit())
                    .foregroundStyle(BojiColor.textSecondary)
                }
            }
            VStack(alignment: .trailing, spacing: 6) {
                moreMenu
                Button(action: toggle) {
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BojiColor.textTertiary)
                        .frame(width: 28, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(exercise.displayName)，已完成 \(completed) 组，共 \(exercise.sets.count) 组")
    }
}

// MARK: - 收起动作卡

struct TrainingCollapsedExerciseCard: View {
    let exercise: Exercise
    let completed: Int
    let moreMenu: AnyView
    let toggle: () -> Void

    private var cardioSymbol: String {
        if exercise.isRunningExercise { return "figure.run" }
        let name = exercise.displayName
        if name.contains("楼") { return "figure.stairs" }
        if name.contains("单车") || name.contains("骑") { return "bicycle" }
        if name.contains("划船") { return "figure.rower" }
        if name.contains("跳绳") { return "figure.jumprope" }
        return "heart.circle"
    }

    var body: some View {
        HStack(spacing: BojiSpace.general) {
            VStack(alignment: .leading, spacing: 8) {
                if exercise.isCardioExercise {
                    Label(exercise.displayName, systemImage: cardioSymbol)
                        .bojiFont(.exerciseName)
                        .foregroundStyle(BojiColor.textPrimary)
                        .lineLimit(1)
                } else {
                    Text(exercise.displayName)
                        .bojiFont(.exerciseName)
                        .foregroundStyle(BojiColor.textPrimary)
                        .lineLimit(1)
                }
                if exercise.isCardioExercise {
                    let valid = exercise.sets.filter(\.validCompletion)
                    let totalDist = valid.reduce(0.0) { $0 + ($1.distanceKM ?? 0) }
                    let totalSecs = valid.reduce(0) { $0 + ($1.durationSeconds ?? 0) }
                    Text(valid.isEmpty
                         ? (exercise.isRunningExercise ? "点击展开打开跑步" : "点击展开开始有氧计时")
                         : "已完成\(totalDist > 0 ? "  \(totalDist.formatted(.number.precision(.fractionLength(2)))) km" : "")\(totalSecs > 0 ? "  \(BojiCardioMath.clockLabel(seconds: totalSecs))" : "")")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(valid.isEmpty ? BojiColor.textSecondary : BojiColor.emerald)
                } else {
                    HStack(spacing: 10) {
                        Text("\(completed)/\(exercise.sets.count) 组")
                            .bojiFont(.label, monospacedDigits: true)
                            .foregroundStyle(BojiColor.textSecondary)
                        BojiSegmentedProgress(total: exercise.sets.count, completed: completed)
                    }
                }
            }
            Spacer(minLength: 0)
            // BUILD186：练完的动作收起后右边一个绿勾，一眼看出哪些练完了。
            if !exercise.isCardioExercise, !exercise.sets.isEmpty, completed >= exercise.sets.count {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(BojiColor.emerald)
            }
            moreMenu
        }
        .padding(BojiSpace.workoutCardInset)
        .frame(minHeight: 70)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: BojiRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: BojiRadius.card, style: .continuous).strokeBorder(BojiColor.outline, lineWidth: 0.5))
        .contentShape(Rectangle())
        .onTapGesture(perform: toggle)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - 组次表


/// 轻按反馈（公开版，供训练页复用）。
struct BojiRowPressStylePublic: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: BojiMotion.pressDuration), value: configuration.isPressed)
            // 训练行、动作行点击：之前只有视觉变化，没有任何触感。
            .bojiPressHaptics(configuration.isPressed, enabled: enabled)
    }
}

// MARK: - 数字编辑底部面板

/// 点击数值打开。临时值只在保存成功后写入；取消不落任何输入。
/// 切换动作、关闭面板、交互式下拉关闭时均拦截未保存输入。
struct TrainingSetEditPanel: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let original: TrainingSet
    let number: Int
    let previous: TrainingSet?
    let canUsePrevious: Bool
    let history: TrainingSet?
    let canUseHistory: Bool
    let weightStep: Binding<Double>
    let allowTimer: Bool
    let save: (TrainingSet) -> Bool
    /// 打开计时页时传入要计时的组（保存后传更新值，避免丢输入）。
    let startTimer: (TrainingSet) -> Void
    /// 删除在面板内确认并执行（避免面板与确认弹层跨层竞争）。
    let performDelete: () -> Void

    @State private var keypadWeight: Bool
    @State private var weight: String
    @State private var amount: String
    @State private var error: String?
    @State private var owner: Int?
    @State private var snapshot: TrainingSet?
    var isPlanTarget = false
    var completeOnSave = false
    var showWeight = true
    var weightTitle = "重量（kg）"
    var weightUnit: ExerciseWeightUnit = .kg
    @State private var confirmDiscard = false
    @State private var confirmDelete = false
    @State private var confirmTimer = false

    init(original: TrainingSet, number: Int, previous: TrainingSet?, canUsePrevious: Bool,
         history: TrainingSet? = nil, canUseHistory: Bool = false,
         weightStep: Binding<Double>, allowTimer: Bool, isPlanTarget: Bool = false, completeOnSave: Bool = false, initialWeight: Bool = true,
         showWeight: Bool = true, weightTitle: String = "重量（kg）", weightUnit: ExerciseWeightUnit = .kg,
         save: @escaping (TrainingSet) -> Bool, startTimer: @escaping (TrainingSet) -> Void,
         performDelete: @escaping () -> Void) {
        _keypadWeight = State(initialValue: showWeight && initialWeight && original.durationSeconds == nil)
        self.original = original; self.number = number
        self.previous = previous; self.canUsePrevious = canUsePrevious
        self.history = history; self.canUseHistory = canUseHistory
        self.weightStep = weightStep; self.allowTimer = allowTimer; self.isPlanTarget = isPlanTarget; self.completeOnSave = completeOnSave
        self.showWeight = showWeight; self.weightTitle = weightTitle; self.weightUnit = weightUnit
        self.save = save; self.startTimer = startTimer; self.performDelete = performDelete
        _weight = State(initialValue: showWeight && (original.hasActualEntry || isPlanTarget) ? weightUnit.formatDisplay(original.weight) : "")
        _amount = State(initialValue: original.hasActualEntry || isPlanTarget ? String(original.durationSeconds ?? original.reps) : "")
    }

    private var isTimed: Bool { original.durationSeconds != nil }
    private var dirty: Bool {
        weight != (original.hasActualEntry || isPlanTarget ? weightUnit.formatDisplay(original.weight) : "")
            || amount != (original.hasActualEntry || isPlanTarget ? String(original.durationSeconds ?? original.reps) : "")
    }

    var body: some View {
        NavigationStack {
            Form {
                if !original.hasActualEntry && !isPlanTarget {
                    Section("本组目标参考") {
                        Text(isTimed ? "目标 \(original.durationSeconds ?? 0) 秒" : (showWeight && original.weight > 0 ? "目标 \(weightUnit.formatDisplay(original.weight)) \(weightUnit.label) × \(original.reps) 次" : "目标 \(original.reps) 次"))
                            .font(.footnote).foregroundStyle(.secondary)
                        Button("填入本组目标值") {
                            if showWeight {
                                weight = weightUnit.formatDisplay(original.weight)
                            }
                            amount = String(original.durationSeconds ?? original.reps)
                        }
                    }
                }

                if isTimed || showWeight {
                    Section(isTimed ? "时长（秒）" : weightTitle) {
                        HStack(spacing: BojiSpace.general) {
                            if !isTimed {
                                stepButton(symbol: "minus") { adjust(isWeight: true, positive: false) }
                                ClubNumericField(value: $weight, placeholder: "无额外负重填 0", decimal: true, selected: keypadWeight) { keypadWeight = true }
                                stepButton(symbol: "plus") { adjust(isWeight: true, positive: true) }
                            } else {
                                stepButton(symbol: "minus") { adjust(isWeight: false, positive: false, timed: true) }
                                ClubNumericField(value: $amount, placeholder: "实际秒数", decimal: false, selected: !keypadWeight) { keypadWeight = false }
                                stepButton(symbol: "plus") { adjust(isWeight: false, positive: true, timed: true) }
                            }
                        }
                        if !isTimed {
                            SmartWeightStepper(currentWeight: Double(weight.replacingOccurrences(of: ",", with: ".")) ?? 0) { delta in
                                let current = Double(weight.replacingOccurrences(of: ",", with: ".")) ?? 0
                                let next = min(weightUnit.maximumInput, max(0, ((current + delta) * 10).rounded() / 10))
                                weight = next.formatted(.number.grouping(.never).precision(.fractionLength(0...1)))
                            }
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.top, 4)
                        }
                    }
                }
                if !isTimed {
                    Section("次数") {
                        HStack(spacing: BojiSpace.general) {
                            stepButton(symbol: "minus") { adjust(isWeight: false, positive: false) }
                            ClubNumericField(value: $amount, placeholder: "实际完成次数", decimal: false, selected: !keypadWeight) { keypadWeight = false }
                            stepButton(symbol: "plus") { adjust(isWeight: false, positive: true) }
                        }
                    }
                    if showWeight {
                        Section("重量步长") {
                            Picker("重量步长", selection: weightStep) {
                                ForEach(weightUnit.stepOptions, id: \.self) {
                                    Text("\($0.formatted()) \(weightUnit.label)").tag($0)
                                }
                            }.clubAdaptivePicker()
                        }
                    }
                }
                Section {
                    if isTimed && allowTimer && !original.validCompletion {
                        Button("开始计时") {
                            // F12：有未保存输入时先问，不能静默丢弃。
                            if dirty { confirmTimer = true }
                            else { startTimer(original); dismiss() }
                        }.buttonStyle(BojiButtonStyle(kind: .secondary))
                    }
                    if canUseHistory, let history {
                        let historyText = history.durationSeconds == nil
                            ? (showWeight && history.weight > 0 ? "\(weightUnit.formatDisplay(history.weight)) \(weightUnit.label) × \(history.reps) 次" : "\(history.reps) 次")
                            : "\(history.durationSeconds ?? 0) 秒"
                        Button("沿用上次训练（\(historyText)）") {
                            if showWeight { weight = weightUnit.formatDisplay(history.weight) }
                            amount = String(history.durationSeconds ?? history.reps)
                        }.buttonStyle(BojiButtonStyle(kind: .secondary))
                    }
                    if canUsePrevious, let previous {
                        let previousText = previous.durationSeconds == nil
                            ? (showWeight && previous.weight > 0 ? "\(weightUnit.formatDisplay(previous.weight)) \(weightUnit.label) × \(previous.reps) 次" : "\(previous.reps) 次")
                            : "\(previous.durationSeconds ?? 0) 秒"
                        Button("沿用上一组（\(previousText)）") {
                            if showWeight { weight = weightUnit.formatDisplay(previous.weight) }
                            amount = String(previous.durationSeconds ?? previous.reps)
                        }.buttonStyle(BojiButtonStyle(kind: .secondary))
                    }
                    Button("保存数值", action: submit).buttonStyle(BojiButtonStyle(kind: .primary))
                    if let error {
                        Text(error).bojiFont(.secondary).foregroundStyle(.red)
                    }
                    Text("只修改这一组；取消不会写入输入内容。").bojiFont(.secondary)
                        .foregroundStyle(BojiColor.textSecondary)
                }
            }.clubGroupedSurface()
            .navigationTitle("第 \(number) 组").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { if dirty { confirmDiscard = true } else { dismiss() } }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("删除本组", role: .destructive) { confirmDelete = true }
                    } label: {
                        Image(systemName: "ellipsis").frame(width: BojiSize.minimumTap, height: BojiSize.minimumTap)
                    }
                    .accessibilityLabel("本组更多操作")
                }
                ToolbarItem(placement: .confirmationAction) { Button("保存", action: submit) }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 0) {
                    HStack {
                        Text(keypadWeight ? "重量 \(weightUnit.label)" : isTimed ? "时长 秒" : "次数").font(.caption)
                        Spacer()
                        Button("清空") { if keypadWeight { weight = "" } else { amount = "" } }.font(.caption)
                    }
                    ClubNumericKeypad(value: keypadWeight ? $weight : $amount, decimal: keypadWeight, next: keypadWeight && !isTimed ? { keypadWeight = false } : nil)
                }.padding(.horizontal, 20).background(.regularMaterial)
            }
            .interactiveDismissDisabled(dirty)
            .confirmationDialog("放弃这组未保存的输入？", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("放弃输入", role: .destructive) { dismiss() }
                Button("继续编辑", role: .cancel) { }
            }
            .confirmationDialog("删除这组训练记录？", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("删除训练组", role: .destructive) {
                    performDelete()
                    dismiss()
                }
                Button("取消", role: .cancel) { }
            } message: {
                Text("删除后这组不再计入完成统计；动作和其他训练组保留。")
            }
            .confirmationDialog("开始计时前如何处理已输入的数值？", isPresented: $confirmTimer, titleVisibility: .visible) {
                Button("保存输入并开始计时") { commitTyped(startTimerAfter: true) }
                Button("放弃输入，直接计时", role: .destructive) { startTimer(original); dismiss() }
                Button("继续编辑", role: .cancel) { }
            }
            .onAppear {
                if snapshot == nil { snapshot = original; owner = store.editingAccountID }
                if !weightUnit.stepOptions.contains(weightStep.wrappedValue) {
                    weightStep.wrappedValue = weightUnit.defaultStep
                }
            }
            .bojiOnChange(of: store.editingAccountID) { _, value in if value != owner { dismiss() } }
        }
        .presentationDetents([.large])
    }

    private func stepButton(symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: BojiSize.minimumTap, height: BojiSize.minimumTap)
        }.buttonStyle(BojiCircleButtonStyle(visualDiameter: 36))
    }

    private func adjust(isWeight: Bool, positive: Bool, timed: Bool = false) {
        if isWeight {
            let delta = positive ? weightStep.wrappedValue : -weightStep.wrappedValue
            let current = Double(weight.replacingOccurrences(of: ",", with: ".")) ?? 0
            let next = min(weightUnit.maximumInput, max(0, ((current + delta) * 10).rounded() / 10))
            weight = next.formatted(.number.grouping(.never).precision(.fractionLength(0...1)))
        } else {
            let current = Int(amount) ?? 0
            let delta = (timed ? 5 : 1) * (positive ? 1 : -1)
            let next = min(timed ? RecordLimits.maximumSeconds : RecordLimits.maximumReps, max(0, current + delta))
            amount = String(next)
        }
    }

    private func submit() { commitTyped(startTimerAfter: false) }

    private func commitTyped(startTimerAfter: Bool) {
        guard owner == store.editingAccountID, let snapshot,
              snapshot.weight == original.weight, snapshot.reps == original.reps,
              snapshot.durationSeconds == original.durationSeconds, snapshot.completed == original.completed else {
            error = "记录或账号已变化，请关闭后重新核对。"; return
        }
        let cleaned = (isTimed || !showWeight ? "0" : weight).trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        guard let entered = Double(cleaned), entered.isFinite, entered >= 0, entered <= weightUnit.maximumInput,
              let count = Int(amount.trimmingCharacters(in: .whitespacesAndNewlines)), count > 0,
              count <= (isTimed ? RecordLimits.maximumSeconds : RecordLimits.maximumReps) else {
            error = showWeight ? "请填写有效负重和大于 0 的次数或秒数。" : "请填写大于 0 的次数或秒数。"; return
        }
        var value = original; value.weight = weightUnit.kilograms(fromDisplay: entered); value.actualEntered = !isPlanTarget
        if completeOnSave && !startTimerAfter { value.completed = true }
        if isTimed { value.durationSeconds = count; value.reps = 0 } else { value.reps = count }
        if save(value) {
            if startTimerAfter { startTimer(value) }
            dismiss()
        } else { error = "未能保存，请检查训练记录后重试。" }
    }
}

// MARK: - 应用内迷你训练栏

/// 可跨页面复用的轻量训练状态；完整训练仍由全屏 WorkoutView 承载。
struct MiniWorkoutBar: View {
    let snapshot: ActiveWorkoutSnapshot
    let open: () -> Void
    let togglePause: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(spacing: 10) {
            Button(action: open) {
                HStack(spacing: 10) {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(clock(snapshot.isPaused ? snapshot.elapsed : snapshot.elapsed(at: context.date)))
                            // 系统字号（subheadline=15pt）随动态字体缩放；固定 15pt 会被
                            // 审计判"完全不支持动态字体"（硬失败）。fixedSize 防止
                            // 辅助字号下时间在冒号处折行（00:\n14）。
                            .font(.system(.subheadline, design: .rounded).weight(.semibold).monospacedDigit())
                            .foregroundStyle(BojiColor.timerAccent)
                            .fixedSize(horizontal: true, vertical: false)
                            .frame(minWidth: 48, alignment: .leading)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        // 不设行数上限：设限后更大动态字体下会被审计判"可能裁切"。
                        Text(snapshot.isPaused ? "训练已暂停" : snapshot.currentExerciseName ?? snapshot.workoutName)
                            .font(.subheadline.weight(.semibold))
                        HStack(spacing: 8) {
                            Text("\(snapshot.completedSets)/\(snapshot.totalSets) 组")
                                .font(.caption.monospacedDigit())
                                // 系统 .secondary 在半透明材质上不足 4.5:1，用品牌次级文本色。
                                .foregroundStyle(BojiColor.textSecondary)
                            BojiSegmentedProgress(total: snapshot.totalSets, completed: snapshot.completedSets)
                            if let rest = snapshot.restEndsAt, rest > Date() {
                                TimelineView(.periodic(from: .now, by: 1)) { context in
                                    Text("休息 \(max(0, Int(ceil(rest.timeIntervalSince(context.date)))))s")
                                        .font(.caption.monospacedDigit()).foregroundStyle(BojiColor.timerAccent)
                                }
                            }
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up").font(.caption).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.bojiTap)
            Button(action: togglePause) {
                Image(systemName: snapshot.isPaused ? "play.fill" : "pause.fill")
                    .font(.footnote.weight(.semibold))
                    .frame(width: 38, height: 38)
                    .background(BojiColor.subtleSurface, in: Circle())
                    .foregroundStyle(BojiColor.textPrimary)
            }
            .buttonStyle(.bojiTap)
            .accessibilityLabel(snapshot.isPaused ? "继续训练" : "暂停训练")
        }
        .padding(.horizontal, BojiSpace.workoutCardInset)
        .frame(minHeight: dynamicTypeSize.isAccessibilitySize ? 96 : 78)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .bojiSpecularBorder(cornerRadius: 22)
        .shadow(color: .black.opacity(0.14), radius: 18, y: 6)
        .accessibilityIdentifier("mini-workout-bar")
        .accessibilityElement(children: .contain)
    }
    private func clock(_ seconds: TimeInterval) -> String {
        let value = max(0, Int(seconds.rounded(.down)))
        return String(format: "%02d:%02d", value / 60, value % 60)
    }
}

private struct MiniWorkoutInsetModifier: ViewModifier {
    let snapshot: ActiveWorkoutSnapshot?
    let open: () -> Void
    let togglePause: () -> Void
    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) {
            if let snapshot {
                MiniWorkoutBar(snapshot: snapshot, open: open, togglePause: togglePause)
                    .padding(.horizontal, BojiSpace.general)
                    .padding(.bottom, 4)
            }
        }
    }
}

extension View {
    func miniWorkoutInset(snapshot: ActiveWorkoutSnapshot?, open: @escaping () -> Void,
                          togglePause: @escaping () -> Void) -> some View {
        modifier(MiniWorkoutInsetModifier(snapshot: snapshot, open: open, togglePause: togglePause))
    }
}

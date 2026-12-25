import SwiftUI
import HealthKit

// BUILD214：往期日期的「补记」。
// 原来往期日期打开训练包会出现「加到 12月10日」，点了进记录组数页——那一页只在今天才计时，
// 往期打开就是一页没有计时、没有开始的记录页，用户以为是 bug。往期日期也会出现绿色的「开始训练」。
// 现在：过去的日子一律叫「补记」，走这一页——勾选做过的组、填重量次数、选大概几点练的和练了多久，保存。
// 不计时、没有休息倒计时、不连手表；补记的场次标「补记」，算训练天数、训练量和个人最佳；写不写 Apple 健康由用户选。

struct BojiBackfillRoute: Identifiable, Hashable {
    let id = UUID()
    let date: Date
    /// 这天已经练过、再补一场：只在保存成功时新增场次。
    var startsNewSession = false
}

/// 补记一天的训练。
struct BojiBackfillWorkoutView: View {
    let date: Date
    var startsNewSession = false

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var health: HealthDataService
    @EnvironmentObject private var watchSync: BojiWatchSyncService
    @Environment(\.dismiss) private var dismiss
    @Environment(\.clubPushed132) private var pushed

    private struct DraftSet: Equatable {
        var done: Bool
        var weight: String
        var reps: String
        var seconds: String
    }

    @State private var drafts: [UUID: DraftSet] = [:]
    @State private var startTime: Date
    @State private var minutes: Int = 0
    @State private var minutesTouched = false
    @State private var writeHealth = false
    @State private var showLibrary = false
    @State private var error: String?
    @State private var saving = false
    @State private var prepared = false
    private let seed: [Exercise]
    private let onSaved: (() -> Void)?
    @State private var baseline: DayLog?
    @State private var owner: Int?
    @State private var separate = false
    @State private var exercises: [Exercise] = []
    @State private var picked: [LibraryExercise] = []
    @State private var saved = false

    init(date: Date, startsNewSession: Bool = false, seed: [Exercise] = [], onSaved: (() -> Void)? = nil) {
        self.seed = seed
        self.onSaved = onSaved
        self.date = date
        self.startsNewSession = startsNewSession
        let calendar = ClubDates.calendar
        let evening = calendar.date(bySettingHour: 19, minute: 0, second: 0, of: date) ?? date
        _startTime = State(initialValue: evening)
    }


    private var dayTitle: String { ClubDates.label(date, format: "M月d日 EEEE") }
    private var doneCount: Int { drafts.values.filter(\.done).count }
    private var setFingerprint: String {
        exercises.map { "\($0.id)" + $0.sets.map(\.id.uuidString).joined() }.joined(separator: "|")
    }

    /// 没手动改过时长时按勾选的组数估：每组约 2.5 分钟，加 5 分钟热身，最少 15 分钟。
    private var estimatedMinutes: Int {
        var seconds = 5.0 * 60
        for exercise in exercises {
            for set in exercise.sets where drafts[set.id]?.done == true {
                if let d = Int(drafts[set.id]?.seconds ?? ""), d > 0, d <= RecordLimits.maximumSeconds, set.durationSeconds != nil {
                    seconds += Double(exercise.isCardioExercise ? d * 60 : d) + 60
                } else {
                    seconds += 150
                }
            }
        }
        return max(15, Int((seconds / 60 / 5).rounded()) * 5)
    }

    private var effectiveMinutes: Int { minutesTouched ? minutes : estimatedMinutes }

    var body: some View {
        ClubNavigationStack132 {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    timeCard
                    if exercises.isEmpty {
                        emptyCard
                    } else {
                        ForEach(exercises) { exercise in
                            exerciseCard(exercise)
                        }
                    }
                    healthCard
                    if let error {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, ClubUI.pageInset)
                .padding(.top, 8)
                .padding(.bottom, 24)
                .frame(maxWidth: BojiSize.contentWidth)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background { ClubBackground() }
            .navigationTitle("补记训练")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !pushed {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(saving) }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        BojiHaptics.tick()
                        showLibrary = true
                    } label: {
                        Label("加动作", systemImage: "plus")
                    }
                    .disabled(saving)
                }
            }
            .safeAreaInset(edge: .bottom) { saveBar }
            .fullScreenCover(isPresented: $showLibrary) {
                NavigationStack {
                    ExerciseLibraryView(date: date, selectionAction: { item in
                        if let index = picked.firstIndex(where: { $0.id == item.id }) { picked.remove(at: index) }
                        else { picked.append(item) }
                    }, selectedIDs: Set(picked.map(\.id)),
                       trayCommit: B183LibraryCommit(title: "加入补记", action: appendPicked),
                       added: { showLibrary = false })
                        .navigationTitle("补记到 \(ClubDates.label(date))")
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("添加", action: appendPicked).disabled(picked.isEmpty)
                            }
                            ToolbarItem(placement: .cancellationAction) {
                                Button("返回") {
                                    picked = []
                                    BojiHaptics.tick()
                                    showLibrary = false
                                }
                            }
                        }
                }
                .environment(\.clubEmbeddedNavigation132, false)
                .environment(\.clubPushed132, false)
            }
            .onAppear(perform: prepare)
            .bojiOnChange(of: setFingerprint) { _, _ in syncDrafts() }
            .bojiOnChange(of: store.editingAccountID) { _, current in
                if prepared && current != owner { dismiss() }
            }
        }
    }

    // MARK: 顶部

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(dayTitle)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(BojiColor.textSecondary)
            Text("补记这天的训练")
                .font(.system(size: 28, weight: .bold))
                .foregroundStyle(BojiColor.textPrimary)
            Text("勾选做过的组，按实际填重量和次数。补记不计时，也不连手表。")
                .font(.system(size: 14))
                .foregroundStyle(BojiColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var timeCard: some View {
        VStack(spacing: 0) {
            HStack {
                Text("大约几点开始练")
                    .font(.system(size: 15))
                    .foregroundStyle(BojiColor.textPrimary)
                Spacer()
                DatePicker("", selection: $startTime, displayedComponents: .hourAndMinute)
                    .labelsHidden()
            }
            .frame(minHeight: 48)
            Rectangle().fill(BojiColor.listDivider).frame(height: ListMetrics.hairline)
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("练了多久")
                        .font(.system(size: 15))
                        .foregroundStyle(BojiColor.textPrimary)
                    if !minutesTouched {
                        Text("按勾选的组数估算，可以改")
                            .font(.system(size: 12))
                            .foregroundStyle(BojiColor.textTertiary)
                    }
                }
                Spacer()
                BojiBackfillStepper(value: "\(effectiveMinutes) 分钟") {
                    minutes = max(5, effectiveMinutes - 5); minutesTouched = true
                } plus: {
                    minutes = min(300, effectiveMinutes + 5); minutesTouched = true
                }
            }
            .frame(minHeight: 56)
        }
        .padding(.horizontal, 16)
        .bojiDS3Card()
    }

    private var emptyCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("这天还没有动作")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(BojiColor.textPrimary)
            Text("点右上角「加动作」，把那天练的动作加进来。")
                .font(.system(size: 14))
                .foregroundStyle(BojiColor.textSecondary)
            Button {
                BojiHaptics.tick()
                showLibrary = true
            } label: {
                Label("加动作", systemImage: "plus")
            }
            .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .regular))
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .bojiDS3Card()
    }

    // MARK: 动作

    private func exerciseCard(_ exercise: Exercise) -> some View {
        let unit = exercise.effectiveWeightUnit
        let showsWeight = exercise.showsWeightInput && !exercise.isCardioExercise
        let allDone = !exercise.sets.isEmpty && exercise.sets.allSatisfy { drafts[$0.id]?.done == true }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(exercise.displayName)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .lineLimit(2)
                    if !exercise.muscle.isEmpty {
                        Text(exercise.muscle)
                            .font(.system(size: 13))
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                }
                Spacer(minLength: 8)
                Button(allDone ? "全部取消" : "全部做了") {
                    BojiHaptics.selection()
                    for set in exercise.sets { drafts[set.id]?.done = !allDone }
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(BojiColor.textSecondary)
                .buttonStyle(.bojiTap)
            }
            .padding(.vertical, 12)
            ForEach(Array(exercise.sets.enumerated()), id: \.element.id) { index, set in
                Rectangle().fill(BojiColor.listDivider).frame(height: ListMetrics.hairline)
                setRow(set, index: index, exercise: exercise, unit: unit, showsWeight: showsWeight)
            }
            Rectangle().fill(BojiColor.listDivider).frame(height: ListMetrics.hairline)
            Button {
                BojiHaptics.tick()
                guard let i = exercises.firstIndex(where: { $0.id == exercise.id }) else { return }
                guard exercises[i].sets.count < 50 else { error = "每个动作最多 50 组。"; return }
                let last = exercise.sets.last
                var set = TrainingSet(weight: last?.weight ?? 0, reps: last?.reps ?? 10,
                                      durationSeconds: last?.durationSeconds, actualEntered: false)
                set.unilateral = exercise.effectiveUnilateral
                set.splitSides = exercise.effectiveSplitSides && set.durationSeconds == nil
                exercises[i].sets.append(set)
                syncDrafts()
            } label: {
                Label("加一组", systemImage: "plus")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(BojiColor.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.bojiTap)
        }
        .padding(.horizontal, 16)
        .bojiDS3Card()
    }

    private func setRow(_ set: TrainingSet, index: Int, exercise: Exercise, unit: ExerciseWeightUnit, showsWeight: Bool) -> some View {
        let binding = Binding<DraftSet>(
            get: { drafts[set.id] ?? DraftSet(done: false, weight: "", reps: "", seconds: "") },
            set: { drafts[set.id] = $0 }
        )
        let done = binding.wrappedValue.done
        return HStack(spacing: 10) {
            Button {
                BojiHaptics.selection()
                binding.wrappedValue.done.toggle()
            } label: {
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 24))
                    .foregroundStyle(done ? BojiColor.textPrimary : BojiColor.textTertiary)
                    .frame(width: 32, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(done ? "第 \(index + 1) 组，已做" : "第 \(index + 1) 组，没做")
            Text("第 \(index + 1) 组")
                .font(.system(size: 14).monospacedDigit())
                .foregroundStyle(BojiColor.textSecondary)
                .frame(width: 52, alignment: .leading)
            Spacer(minLength: 0)
            if set.durationSeconds != nil {
                numberField(binding.seconds, placeholder: exercise.isCardioExercise ? "分钟" : "秒", decimal: false)
                Text(exercise.isCardioExercise ? "分钟" : "秒")
                    .font(.system(size: 13)).foregroundStyle(BojiColor.textSecondary)
            } else {
                if showsWeight {
                    numberField(binding.weight, placeholder: index == 0 ? "重量" : "同上", decimal: true)
                    Text(unit.label).font(.system(size: 13)).foregroundStyle(BojiColor.textSecondary)
                    Text("×").font(.system(size: 13)).foregroundStyle(BojiColor.textTertiary)
                }
                numberField(binding.reps, placeholder: "次数", decimal: false)
                Text("次").font(.system(size: 13)).foregroundStyle(BojiColor.textSecondary)
            }
        }
        .frame(minHeight: 52)
        .opacity(done ? 1 : 0.55)
    }

    private func numberField(_ text: Binding<String>, placeholder: String, decimal: Bool) -> some View {
        TextField(placeholder, text: text)
            .keyboardType(decimal ? .decimalPad : .numberPad)
            .multilineTextAlignment(.center)
            .font(.system(size: 16, weight: .semibold, design: .rounded).monospacedDigit())
            .frame(width: 58, height: 36)
            .background(BojiColor.inputSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: 健康

    private var healthCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: $writeHealth) {
                Text("同时写入 Apple 健康")
                    .font(.system(size: 15))
                    .foregroundStyle(BojiColor.textPrimary)
            }
            .disabled(!health.writeWorkoutsEnabled)
            Text(health.writeWorkoutsEnabled
                 ? "补记没有真实心率，默认不写。打开后会按上面的时间写一条力量训练。"
                 : "在「设备与健康」里开启训练写入后才能写入。")
                .font(.system(size: 12))
                .foregroundStyle(BojiColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .bojiDS3Card()
    }

    private var saveBar: some View {
        VStack(spacing: 6) {
            Button {
                save()
            } label: {
                Text(saving ? "正在保存…" : (doneCount > 0 ? "保存补记（\(doneCount) 组）" : "保存补记"))
            }
            .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .large, fillsWidth: true))
            .disabled(saving || doneCount == 0)
            Text("补记的训练会标「补记」，算进训练天数、训练量和个人最佳。")
                .font(.system(size: 12))
                .foregroundStyle(BojiColor.textTertiary)
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 6)
        .background {
            LinearGradient(colors: [Color.appBackground.opacity(0), Color.appBackground], startPoint: .top, endPoint: .center)
                .ignoresSafeArea()
        }
    }

    // MARK: 逻辑

    private func prepare() {
        guard !prepared else { syncDrafts(); return }
        prepared = true
        let original = store.log(for: date)
        owner = store.editingAccountID
        baseline = original
        let newSession = BackfillTransaction.needsNewSession(original, requested: startsNewSession)
        separate = newSession
        exercises = (newSession ? [] : original.trainingLog.exercises) + seed
        if !newSession, let started = original.trainingLog.workoutStartedAt,
           ClubDates.calendar.isDate(started, inSameDayAs: date) { startTime = started }
        syncDrafts()
    }

    private func appendPicked() {
        let added = BojiWorkoutPreviewSheet.libraryDraft(picked, tag: nil, customExercises: store.customExercises)
        let existing = baseline?.exercises.count ?? 0
        let replacing = separate ? 0 : (baseline?.trainingLog.exercises.count ?? 0)
        guard existing - replacing + exercises.count + added.count <= 30, added.count == picked.count else {
            store.message = "请检查动作是否可用，一天最多 30 个动作。"
            return
        }
        exercises.append(contentsOf: added)
        syncDrafts()
        picked = []
        showLibrary = false
    }

    /// 动作或组有增减时补上新的草稿行；已经填过的不动。
    private func syncDrafts() {
        var next = drafts
        let alive = Set(exercises.flatMap(\.sets).map(\.id))
        next = next.filter { alive.contains($0.key) }
        for exercise in exercises {
            let unit = exercise.effectiveWeightUnit
            let history = store.lastCompletedSet(matching: exercise, before: date)
            for set in exercise.sets where next[set.id] == nil {
                let kg = set.weight > 0 ? set.weight : (history?.weight ?? 0)
                let weight = kg > 0 && exercise.showsWeightInput ? unit.formatDisplay(kg) : ""
                let reps = set.reps > 0 ? "\(set.reps)" : "10"
                let seconds: String = {
                    guard let d = set.durationSeconds, d > 0 else { return exercise.isCardioExercise ? "20" : "30" }
                    return exercise.isCardioExercise ? "\(max(1, d / 60))" : "\(d)"
                }()
                next[set.id] = DraftSet(done: set.validCompletion, weight: weight, reps: reps, seconds: seconds)
            }
        }
        drafts = next
    }

    private func save() {
        guard !saving, !saved, let owner, let baseline else { return }
        error = nil
        var inputs: [BojiBackfillSetInput] = []
        for exercise in exercises {
            let unit = exercise.effectiveWeightUnit
            let needsWeight = exercise.showsWeightInput && !exercise.isCardioExercise && exercise.loadMode == .weighted
            var lastWeightText = ""
            for (index, set) in exercise.sets.enumerated() {
                guard let draft = drafts[set.id] else { continue }
                var weightKG = 0.0
                var reps = 0
                var seconds: Int?
                if draft.done {
                    if set.durationSeconds != nil {
                        guard let value = Int(draft.seconds.trimmingCharacters(in: .whitespaces)), value > 0 else {
                            error = "\(exercise.displayName) 第 \(index + 1) 组：请填时长。"; return
                        }
                        guard value <= RecordLimits.maximumSeconds / (exercise.isCardioExercise ? 60 : 1) else {
                            error = "单组时长最多 6 小时。"; return
                        }
                        seconds = exercise.isCardioExercise ? value * 60 : value
                    } else {
                        guard let value = Int(draft.reps.trimmingCharacters(in: .whitespaces)), value > 0 else {
                            error = "\(exercise.displayName) 第 \(index + 1) 组：请填次数。"; return
                        }
                        reps = value
                        var text = draft.weight.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
                        // 只填了第一组的重量：后面空着的组沿用上一组，不用每组都填一遍。
                        if text.isEmpty { text = lastWeightText }
                        lastWeightText = text
                        if text.isEmpty {
                            if needsWeight { error = "\(exercise.displayName) 第 \(index + 1) 组：请填重量（自重填 0）。"; return }
                        } else {
                            guard let shown = Double(text), shown >= 0, shown <= unit.maximumInput else {
                                error = "\(exercise.displayName) 第 \(index + 1) 组：重量格式不对。"; return
                            }
                            weightKG = unit.kilograms(fromDisplay: shown)
                        }
                    }
                }
                inputs.append(BojiBackfillSetInput(exerciseID: exercise.id, setID: set.id, done: draft.done,
                                                   weightKG: weightKG, reps: reps, seconds: seconds))
            }
        }
        saving = true
        defer { saving = false }
        guard store.saveBackfill(inputs, exercises: exercises, baseline: baseline, owner: owner,
                                 separate: separate, on: date, start: startTime, minutes: effectiveMinutes) else {
            error = store.takeMessage(fallback: "补记没能保存，请重试。")
            return
        }
        saved = true
        onSaved?()
        BojiHaptics.success()
        watchSync.syncPlan(from: store, on: date)
        writeHealthIfNeeded()
        BojiToastCenter.shared.show("已补记 \(ClubDates.label(date)) 的训练")
        dismiss()
    }

    private func writeHealthIfNeeded() {
        guard writeHealth, health.writeWorkoutsEnabled else { return }
        let day = store.log(for: date)
        guard let sessionID = day.activeWorkoutSessionID,
              let session = day.workoutSessions?.first(where: { $0.id == sessionID }),
              let start = session.startedAt, let end = session.endedAt else { return }
        let completed = day.trainingLog.completedSets
        let owner = store.editingAccountID
        Task {
            _ = try? await health.writeConfirmedWorkout(sessionID: sessionID, start: start, end: end,
                                                         completedSets: completed, expectedOwner: owner)
        }
    }

}

/// 补记页 / 调整页共用的胶囊加减。
struct BojiBackfillStepper: View {
    let value: String
    let minus: () -> Void
    let plus: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button {
                BojiHaptics.tick(); minus()
            } label: {
                Image(systemName: "minus").frame(width: 36, height: 34).contentShape(Rectangle())
            }
            .buttonStyle(.bojiTap)
            Text(value)
                .font(.system(size: 15, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(BojiColor.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(minWidth: 64)
            Button {
                BojiHaptics.tick(); plus()
            } label: {
                Image(systemName: "plus").frame(width: 36, height: 34).contentShape(Rectangle())
            }
            .buttonStyle(.bojiTap)
        }
        .font(.system(size: 13, weight: .bold))
        .foregroundStyle(BojiColor.textPrimary)
        .background(BojiColor.inputSurface, in: Capsule())
    }
}

// MARK: - 补记身体数据（连续几天一起填）

struct BojiBodyBackfillView: View {
    let endDate: Date

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var health: HealthDataService
    @Environment(\.dismiss) private var dismiss
    @Environment(\.clubPushed132) private var pushed

    @State private var span = 7
    @State private var weights: [String: String] = [:]
    @State private var fats: [String: String] = [:]
    @State private var writeHealth = false
    @State private var error: String?
    @State private var saving = false

    private var dates: [Date] {
        let calendar = ClubDates.calendar
        let end = calendar.startOfDay(for: min(endDate, Date()))
        return (0..<span).compactMap { calendar.date(byAdding: .day, value: -$0, to: end) }
    }

    private var filledCount: Int {
        dates.filter { date in
            let key = ClubDates.key(date)
            return !(weights[key] ?? "").trimmingCharacters(in: .whitespaces).isEmpty
                || !(fats[key] ?? "").trimmingCharacters(in: .whitespaces).isEmpty
        }.count
    }

    var body: some View {
        ClubNavigationStack132 {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("补记身体数据")
                            .font(.system(size: 28, weight: .bold))
                            .foregroundStyle(BojiColor.textPrimary)
                        Text("把以前称过的体重、量过的体脂一次补上。只填有数的那几天，空着的不会保存。")
                            .font(.system(size: 14))
                            .foregroundStyle(BojiColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Picker("范围", selection: $span) {
                        Text("近 7 天").tag(7)
                        Text("近 14 天").tag(14)
                        Text("近 30 天").tag(30)
                    }
                    .pickerStyle(.segmented)

                    VStack(spacing: 0) {
                        HStack {
                            Text("日期").frame(maxWidth: .infinity, alignment: .leading)
                            Text("体重 kg").frame(width: 82)
                            Text("体脂 %").frame(width: 82)
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(BojiColor.textTertiary)
                        .frame(minHeight: 34)
                        ForEach(dates, id: \.self) { date in
                            Rectangle().fill(BojiColor.listDivider).frame(height: ListMetrics.hairline)
                            row(date)
                        }
                    }
                    .padding(.horizontal, 16)
                    .bojiDS3Card()

                    VStack(alignment: .leading, spacing: 6) {
                        Toggle(isOn: $writeHealth) {
                            Text("同时写入 Apple 健康").font(.system(size: 15)).foregroundStyle(BojiColor.textPrimary)
                        }
                        Text("默认只存在这里。打开后按每天早上 8 点写入。")
                            .font(.system(size: 12)).foregroundStyle(BojiColor.textTertiary)
                    }
                    .padding(16)
                    .bojiDS3Card()

                    if let error {
                        Text(error).font(.footnote).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, ClubUI.pageInset)
                .padding(.top, 8)
                .padding(.bottom, 24)
                .frame(maxWidth: BojiSize.contentWidth)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background { ClubBackground() }
            .navigationTitle("补记身体数据")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !pushed {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button(saving ? "正在保存…" : (filledCount > 0 ? "保存 \(filledCount) 天" : "保存")) { save() }
                    .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .large, fillsWidth: true))
                    .disabled(saving || filledCount == 0)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
                    .background {
                        LinearGradient(colors: [Color.appBackground.opacity(0), Color.appBackground], startPoint: .top, endPoint: .center)
                            .ignoresSafeArea()
                    }
            }
        }
    }

    private func row(_ date: Date) -> some View {
        let key = ClubDates.key(date)
        let day = store.log(for: date)
        let existingKG = day.weighIn?.measuredKilograms
        let existingFat = day.bodyFatEntry?.bodyFatPercentage
        return HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(ClubDates.calendar.isDateInToday(date) ? "今天" : ClubDates.label(date, format: "M月d日"))
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(BojiColor.textPrimary)
                Text(ClubDates.label(date, format: "EEEE"))
                    .font(.system(size: 12))
                    .foregroundStyle(BojiColor.textTertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            cell(Binding(get: { weights[key] ?? "" }, set: { weights[key] = $0 }),
                 placeholder: existingKG.map { $0.formatted(.number.precision(.fractionLength(0...1))) } ?? "—")
            cell(Binding(get: { fats[key] ?? "" }, set: { fats[key] = $0 }),
                 placeholder: existingFat.map { $0.formatted(.number.precision(.fractionLength(0...1))) } ?? "—")
        }
        .frame(minHeight: 54)
    }

    private func cell(_ text: Binding<String>, placeholder: String) -> some View {
        TextField(placeholder, text: text)
            .keyboardType(.decimalPad)
            .multilineTextAlignment(.center)
            .font(.system(size: 16, weight: .semibold, design: .rounded).monospacedDigit())
            .frame(width: 74, height: 36)
            .background(BojiColor.inputSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .frame(width: 82)
    }

    private func parse(_ text: String?) -> Double? {
        let raw = (text ?? "").trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard !raw.isEmpty else { return nil }
        return Double(raw)
    }

    private func save() {
        guard !saving else { return }
        saving = true
        defer { saving = false }
        error = nil
        var savedDays = 0
        for date in dates.reversed() {
            let key = ClubDates.key(date)
            let kgText = weights[key] ?? ""
            let fatText = fats[key] ?? ""
            let kg = parse(kgText)
            let fat = parse(fatText)
            if !kgText.trimmingCharacters(in: .whitespaces).isEmpty && kg == nil
                || !fatText.trimmingCharacters(in: .whitespaces).isEmpty && fat == nil {
                error = "\(ClubDates.label(date)) 的数字格式不对。"; return
            }
            guard kg != nil || fat != nil else { continue }
            let measuredAt = ClubDates.calendar.date(bySettingHour: 8, minute: 0, second: 0, of: date) ?? date
            let stamp = min(measuredAt, Date())
            guard store.saveBodyMeasurements(kilograms: kg, bodyFatPercentage: fat, waistCircumferenceCM: nil,
                                             on: date, measuredAt: stamp) else {
                error = store.takeMessage(fallback: "\(ClubDates.label(date)) 没能保存。")
                return
            }
            savedDays += 1
            weights[key] = nil
            fats[key] = nil
            if writeHealth, let entry = store.log(for: date).bodyMeasurements?
                .last(where: { ($0.recordedAt ?? $0.updatedAt) == stamp && $0.source == "manual" }) {
                Task { await health.writeBodyMeasurements(entry) }
            }
        }
        guard savedDays > 0 else { return }
        BojiHaptics.success()
        BojiToastCenter.shared.show("已补记 \(savedDays) 天的身体数据")
        dismiss()
    }
}

// MARK: - 来自 Apple 健康的运动（骑行、徒步……）

/// Apple 健康里的外部运动（骑行、徒步、游泳、瑜伽等）：默认展示并支持一键「计入运动」，也可在设置中开启按类型自动导入。
/// 本 App 和薄肌手表写进健康的记录、以及已关联或已导入到训练场次的记录自动去重，不会重复显示。
enum BojiExternalWorkouts {
    static let hiddenIDsKey = "boji.externalWorkout.hiddenIDs.v1"
    static let hiddenKindsKey = "boji.externalWorkout.hiddenKinds.v1"
    static let autoImportEnabledKey = "boji.externalWorkout.autoImportEnabled.v1"
    static let autoImportKindsKey = "boji.externalWorkout.autoImportKinds.v1"
    static let autoImportMinMinutesKey = "boji.externalWorkout.autoImportMinMinutes.v1"
    static let autoImportDismissedIDsKey = "boji.externalWorkout.autoImportDismissedIDs.v1"

    struct KindOption: Identifiable, Equatable {
        let code: String
        let title: String
        let symbol: String
        var id: String { code }
    }

    static let selectableKinds: [KindOption] = [
        KindOption(code: "cycling", title: "骑行", symbol: "figure.outdoor.cycle"),
        KindOption(code: "hiking", title: "徒步", symbol: "figure.hiking"),
        KindOption(code: "running", title: "跑步", symbol: "figure.run"),
        KindOption(code: "swimming", title: "游泳", symbol: "figure.pool.swim"),
        KindOption(code: "rowing", title: "划船", symbol: "figure.rower"),
        KindOption(code: "skiing", title: "滑雪机", symbol: "figure.skiing.crosscountry"),
        KindOption(code: "elliptical", title: "椭圆机", symbol: "figure.elliptical"),
        KindOption(code: "stairs", title: "爬楼梯", symbol: "figure.stair.stepper"),
        KindOption(code: "jumpRope", title: "跳绳", symbol: "figure.jumprope"),
        KindOption(code: "interval", title: "间歇训练", symbol: "figure.highintensity.intervaltraining"),
        KindOption(code: "yoga", title: "瑜伽", symbol: "figure.yoga"),
        KindOption(code: "dance", title: "舞蹈", symbol: "figure.dance"),
        KindOption(code: "walking", title: "步行（日常散步）", symbol: "figure.walk"),
        KindOption(code: "other", title: "其他运动（球类等）", symbol: "figure.mixed.cardio")
    ]

    /// 默认勾选的自动导入类型（排除日常散步 walking 与力量训练 strength，避免误打卡）。
    static let defaultAutoImportKindsCSV = "cycling,hiking,running,swimming,rowing,skiing,elliptical,stairs,jumpRope,interval,yoga,dance,other"
    static let defaultAutoImportMinMinutes = 15

    static var autoImportEnabled: Bool {
        UserDefaults.standard.bool(forKey: autoImportEnabledKey)
    }

    static var autoImportMinMinutes: Int {
        let stored = UserDefaults.standard.integer(forKey: autoImportMinMinutesKey)
        return stored > 0 ? stored : defaultAutoImportMinMinutes
    }

    static func selectedAutoImportKinds(raw: String? = nil) -> Set<String> {
        let csv = raw ?? UserDefaults.standard.string(forKey: autoImportKindsKey) ?? defaultAutoImportKindsCSV
        return Set(csv.split(separator: ",").map(String.init).filter { !$0.isEmpty })
    }

    private static let knownKindCodes: Set<String> = Set(selectableKinds.map(\.code) + ["strength"])

    static func normalizedKind(for workout: DeviceWorkout) -> String {
        if let kind = workout.comparableKind, !kind.isEmpty {
            return knownKindCodes.contains(kind) ? kind : "other"
        }
        return "other"
    }

    static func shouldAutoImport(
        _ workout: DeviceWorkout,
        enabled: Bool? = nil,
        selectedKinds: Set<String>? = nil,
        minMinutes: Int? = nil,
        dismissedIDs: Set<String>? = nil
    ) -> Bool {
        guard enabled ?? autoImportEnabled else { return false }
        let floor = minMinutes ?? autoImportMinMinutes
        guard workout.minutes >= Double(floor) else { return false }
        let dismissed = dismissedIDs ?? dismissedFromAutoImportIDs()
        guard !dismissed.contains(workout.id) else { return false }
        let kind = normalizedKind(for: workout)
        guard kind != "strength" else { return false }
        let allowed = selectedKinds ?? selectedAutoImportKinds()
        return allowed.contains(kind)
    }

    static func dismissedFromAutoImportIDs() -> Set<String> {
        let raw = UserDefaults.standard.string(forKey: autoImportDismissedIDsKey) ?? ""
        return Set(raw.split(separator: ",").map(String.init).filter { !$0.isEmpty })
    }

    static func isDismissedFromAutoImport(_ workoutID: String) -> Bool {
        dismissedFromAutoImportIDs().contains(workoutID)
    }

    static func markDismissedFromAutoImport(_ workoutID: String) {
        var set = dismissedFromAutoImportIDs()
        set.insert(workoutID)
        UserDefaults.standard.set(set.sorted().suffix(400).joined(separator: ","), forKey: autoImportDismissedIDsKey)
    }

    static func clearDismissedFromAutoImport(_ workoutID: String) {
        var set = dismissedFromAutoImportIDs()
        guard set.remove(workoutID) != nil else { return }
        UserDefaults.standard.set(set.sorted().joined(separator: ","), forKey: autoImportDismissedIDsKey)
    }

    static func importedSessionID(for workoutID: String) -> UUID {
        BojiStableID.uuid(for: "external-health-session/\(workoutID.lowercased())")
    }

    static func importedExerciseID(for workoutID: String) -> UUID {
        BojiStableID.uuid(for: "external-health-exercise/\(workoutID.lowercased())")
    }

    static func importedSetID(for workoutID: String) -> UUID {
        BojiStableID.uuid(for: "external-health-set/\(workoutID.lowercased())")
    }

    static func visible(in day: DayLog, hiddenIDs: String, hiddenKinds: String) -> [DeviceWorkout] {
        guard let all = day.health?.workouts, !all.isEmpty else { return [] }
        let ids = Set(hiddenIDs.split(separator: ",").map(String.init))
        let kinds = Set(hiddenKinds.split(separator: ",").map(String.init))
        var linked = Set<String>()
        if let id = day.linkedDeviceWorkoutID { linked.insert(id) }
        for session in day.workoutSessions ?? [] where session.cancelledAt == nil {
            if let id = session.linkedDeviceWorkoutID { linked.insert(id) }
            if let id = session.importedHealthWorkoutID { linked.insert(id) }
        }
        let ownPrefix = Bundle.main.bundleIdentifier ?? "com.bojiclub"
        let hasAppStrength = day.hasConfirmedTraining || day.exercises.contains { !$0.isCardioExercise && $0.sets.contains(where: \.validCompletion) }
        return all.filter { workout in
            guard !ids.contains(workout.id), !linked.contains(workout.id), workout.segmentGroup == nil else { return false }
            guard !workout.source.id.hasPrefix(ownPrefix), !workout.source.id.lowercased().contains("bojiclub") else { return false }
            let kind = workout.comparableKind ?? workout.name
            if kinds.contains(kind) { return false }
            // 当天在 App 里记过力量训练：健康里的「力量训练」多半是同一场，不再重复列出。
            if kind == "strength" && hasAppStrength { return false }
            return workout.minutes >= 1
        }
        .sorted { $0.start < $1.start }
    }

    static func symbol(_ workout: DeviceWorkout) -> String {
        switch workout.comparableKind {
        case "running": return "figure.run"
        case "walking": return "figure.walk"
        case "cycling": return "figure.outdoor.cycle"
        case "swimming": return "figure.pool.swim"
        case "hiking": return "figure.hiking"
        case "yoga": return "figure.yoga"
        case "rowing": return "figure.rower"
        case "skiing": return "figure.skiing.crosscountry"
        case "elliptical": return "figure.elliptical"
        case "stairs": return "figure.stair.stepper"
        case "jumpRope": return "figure.jumprope"
        case "dance": return "figure.dance"
        case "strength": return "figure.strengthtraining.traditional"
        case "interval": return "figure.highintensity.intervaltraining"
        default: return "figure.mixed.cardio"
        }
    }

    static func summary(_ workout: DeviceWorkout) -> String {
        var parts = ["\(max(1, Int(workout.minutes.rounded()))) 分钟"]
        if let km = workout.distanceKM, km >= 0.1 { parts.append(km.formatted(.number.precision(.fractionLength(1))) + " 公里") }
        if let kcal = workout.calories, kcal >= 1 { parts.append("\(Int(kcal.rounded())) 千卡") }
        return parts.joined(separator: "  ")
    }
}

/// 训练卡 / 记录页里「来自 Apple 健康」的几行。
struct BojiExternalWorkoutRows: View {
    let date: Date
    /// 记录页里单独成卡（带标题）；训练卡里直接列几行。
    var asCard = false
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var health: HealthDataService
    @AppStorage(BojiExternalWorkouts.hiddenIDsKey) private var hiddenIDs = ""
    @AppStorage(BojiExternalWorkouts.hiddenKindsKey) private var hiddenKinds = ""

    var body: some View {
        let rows = BojiExternalWorkouts.visible(in: store.log(for: date), hiddenIDs: hiddenIDs, hiddenKinds: hiddenKinds)
        Group {
            if !rows.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    if asCard {
                        Text("Apple 健康里的运动")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                        Text("来自其他 App 或手表「体能训练」，点「计入运动」可导入为当日运动记录，不会覆盖力量计划。")
                            .font(.caption)
                            .foregroundStyle(BojiColor.textTertiary)
                    }
                    ForEach(rows) { workout in
                        row(workout)
                    }
                }
                .padding(asCard ? 16 : 0)
                .frame(maxWidth: .infinity, alignment: .leading)
                .modifier(BojiExternalCardChrome(enabled: asCard))
            }
        }
        // BUILD216：训练页卡片在已开启 Apple 健康时主动轻刷新当日运动，避免当天已有步数/睡眠导致新完成的骑行/徒步未拉取。
        .task(id: ClubDates.key(date)) {
            guard !asCard, health.enabled, !ClubDates.isFuture(date) else { return }
            await health.refresh(date, force: false)
            if let summary = health.summary(for: date), summary.hasData {
                _ = store.saveHealthIfChanged(summary, on: date)
            }
        }
    }

    private func row(_ workout: DeviceWorkout) -> some View {
        HStack(spacing: 10) {
            Image(systemName: BojiExternalWorkouts.symbol(workout))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(BojiColor.textSecondary)
                .frame(width: 30, height: 30)
                .background(BojiColor.subtleSurface, in: Circle())
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(workout.name)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(BojiColor.textPrimary)
                    Text("来自 Apple 健康")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(BojiColor.textTertiary)
                }
                Text(ClubDates.label(workout.start, format: "HH:mm") + "  " + BojiExternalWorkouts.summary(workout))
                    .font(.system(size: 13).monospacedDigit())
                    .foregroundStyle(BojiColor.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Spacer(minLength: 6)
            Button {
                BojiHaptics.selection()
                if store.importExternalHealthWorkout(workout, on: date, isAuto: false) {
                    BojiHaptics.success()
                    BojiToastCenter.shared.show("已将「\(workout.name)」计入当日运动")
                }
            } label: {
                Text("计入运动")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(BojiColor.inkPrimary.opacity(0.08), in: Capsule())
            }
            .buttonStyle(.bojiTap)
            .accessibilityLabel("将\(workout.name)计入当日运动")
            Menu {
                Button {
                    BojiHaptics.selection()
                    if store.importExternalHealthWorkout(workout, on: date, isAuto: false) {
                        BojiHaptics.success()
                        BojiToastCenter.shared.show("已将「\(workout.name)」计入当日运动")
                    }
                } label: { Label("计入当日运动", systemImage: "plus.circle") }
                Button { hide(id: workout.id) } label: { Label("不在这里显示", systemImage: "eye.slash") }
                Button { hide(kind: workout.comparableKind ?? workout.name) } label: {
                    Label("「\(workout.name)」都不显示", systemImage: "nosign")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(BojiColor.textTertiary)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(workout.name)，来自 Apple 健康，\(BojiExternalWorkouts.summary(workout))")
    }

    private func hide(id: String) {
        BojiHaptics.tick()
        var set = Set(hiddenIDs.split(separator: ",").map(String.init))
        set.insert(id)
        hiddenIDs = set.sorted().suffix(300).joined(separator: ",")
    }

    private func hide(kind: String) {
        BojiHaptics.tick()
        var set = Set(hiddenKinds.split(separator: ",").map(String.init))
        set.insert(kind)
        hiddenKinds = set.sorted().joined(separator: ",")
        BojiToastCenter.shared.show("以后不再显示这类运动", detail: "在「记录」页右上角「补记」里可以恢复", kind: .info)
    }
}

private struct BojiExternalCardChrome: ViewModifier {
    let enabled: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if enabled { content.bojiDS3Card() } else { content }
    }
}

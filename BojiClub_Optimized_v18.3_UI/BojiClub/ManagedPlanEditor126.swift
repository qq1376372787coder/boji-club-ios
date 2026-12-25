import SwiftUI
import UIKit
import CryptoKit

/// Swift 6.2 起 `Array.remove(at:)` 与 `RangeReplaceableCollection.remove(at:)` 的签名撞车：
/// 结果被丢弃、又落在泛型闭包里（例如 `withAnimation { … }`）时编译器会报
/// “ambiguous use of 'remove(at:)'”。这里套一层泛型上下文，候选只剩协议扩展那一个。
private func bojiRemoveElementAt<T: RangeReplaceableCollection>(_ collection: T, at index: T.Index) -> T {
    var copy = collection
    _ = copy.remove(at: index)
    return copy
}

struct PlanEditDay126: Identifiable {
    let id: String
    var date: String
    var exercises: [Exercise]
    let editable: Bool
}

enum PlanEditRules126 {
    struct Failure: LocalizedError {
        let text: String
        var errorDescription: String? { text }
    }
    private static func stableID(_ key: String) -> UUID { BojiStableID.uuid(for: key) }
    /// 计划里「由计划生成、还没单独记录过」的动作 ID 集合。
    /// 只依赖 plan 本身，所以同一天数内可以复用，不必每天重算一遍哈希。
    ///
    /// 注意：同一个版本 id 可能被追加新的 sessions（见 AppStore 的版本合并），
    /// 所以缓存键必须带上「每个 session 的日期 + 动作数」——这正是 expected 的全部输入。
    private static let expectedCacheLock = NSLock()
    private static var expectedCache: [String: Set<UUID>] = [:]

    private static func expectedCacheKey(for plan: ManagedPlan) -> String {
        var key = plan.id
        key.reserveCapacity(64)
        for row in plan.version.sessions {
            key += "|" + row.date + ":" + String(row.exercises.count)
        }
        return key
    }

    static func expectedIDs(for plan: ManagedPlan) -> Set<UUID> {
        let cacheKey = expectedCacheKey(for: plan)
        expectedCacheLock.lock()
        let cached = expectedCache[cacheKey]
        expectedCacheLock.unlock()
        if let cached { return cached }
        let expected = Set(plan.version.sessions.flatMap { row in row.exercises.indices.map { stableID("\(plan.id)/\(row.date)/\($0)") } })
        expectedCacheLock.lock()
        expectedCache[cacheKey] = expected
        expectedCacheLock.unlock()
        return expected
    }
    static func editable(_ day: DayLog, key: String, now: Date = Date()) -> Bool {
        key >= ClubDates.key(now) && !PlanAdoptionRules.isProtected(day) && !day.hasUnconfirmedTraining
    }
    static func owned(_ day: DayLog, plan: ManagedPlan, date: String? = nil) -> [Exercise] {
        owned(day, plan: plan, date: date, expected: expectedIDs(for: plan))
    }
    static func owned(_ day: DayLog, plan: ManagedPlan, date: String? = nil, expected: Set<UUID>) -> [Exercise] {
        day.exercises.filter { e in
            if let id = e.planID { return id == plan.id || (date.map { plan.version.retainedDates.contains($0) } == true && plan.version.previousIDs.contains(id)) }
            if expected.contains(e.id) { return true }
            return plan.version.recordedAt == .distantPast && (day.planCycle?.sourceJobID == plan.id || (plan.id.hasPrefix("legacy-plan-") && day.planCycle?.start == plan.version.start) || date.map { plan.dates.contains($0) } == true)
        }
    }
    static func draft(plan: ManagedPlan, days: [String: DayLog], now: Date = Date()) -> [PlanEditDay126] {
        // expected 只跟 plan 有关：原来每个计划日都重算一遍整套动作 ID 的 SHA256，
        // 一屏 90 天就是 90 轮重复哈希，滚动时直接把主线程占满。
        let expected = expectedIDs(for: plan)
        return plan.dates.map { key in
            let day = days[key] ?? DayLog()
            return .init(id: key, date: key, exercises: owned(day, plan: plan, date: key, expected: expected), editable: editable(day, key: key, now: now))
        }
    }
    static func copying(_ exercises: [Exercise], planID: String) -> [Exercise] {
        exercises.map { item in
            var e = item; e.id = UUID(); e.planID = planID; e.workoutSessionID = nil; e.deletedSetIDs = nil
            e.sets = item.sets.map { source in var s = source; s.id = UUID(); s.completed = false; s.actualEntered = false; return s }
            return e
        }
    }
    /// Prepare the complete transaction before touching the store. Other plans and
    /// execution facts survive; the immutable new version documents every change.
    static func prepare(plan: ManagedPlan, draft: [PlanEditDay126], baseline: [String: DayLog], current: [String: DayLog],
                        newID: String, now: Date = Date()) throws -> [String: DayLog] {
        func fail(_ text: String) throws -> Never { throw Failure(text: text) }
        guard !PlanManagementRules.isCancelled(plan.id, days: current) else { try fail("这份计划已结束，请重新打开。") }
        let expected = Set(plan.dates)
        guard Set(draft.map(\.id)) == expected, draft.count == expected.count else { try fail("计划范围已变化，请重新打开。") }
        let targets = draft.filter { $0.editable && !$0.exercises.isEmpty }.map(\.date)
        guard Set(targets).count == targets.count else { try fail("同一份计划的训练日期重复，请调整后再保存。") }
        guard !targets.isEmpty else { try fail("如需取消全部剩余安排，请返回使用结束计划。") }
        let allDates = expected.union(targets)
        guard let first = allDates.min(), let last = allDates.max(), let firstDate = ClubDates.date(fromKey: first), let lastDate = ClubDates.date(fromKey: last),
              (ClubDates.calendar.dateComponents([.day], from: firstDate, to: lastDate).day ?? 999) < 84 else { try fail("本次编辑范围最多 12 周（84 天），请另建后续计划。") }
        for key in allDates {
            guard PlanAdoptionRules.sameTraining(current[key] ?? DayLog(), baseline[key] ?? DayLog()), (try? CloudMerge.same(current[key]?.planActions ?? [], baseline[key]?.planActions ?? [])) == true else { try fail("\(key) 的训练已变化，请重新打开编辑，不会覆盖其他设备的改动。") }
        }
        var result = current
        var changed = false
        let eventID = UUID().uuidString
        for row in draft {
            let old = baseline[row.id] ?? DayLog()
            if !row.editable {
                guard row.date == row.id, (try? CloudMerge.same(row.exercises, owned(old, plan: plan, date: row.id))) == true else { try fail("已开始或过去的训练不可通过计划编辑改写。") }
                continue
            }
            guard editable(current[row.id] ?? DayLog(), key: row.id, now: now), row.date >= ClubDates.key(now), ClubDates.date(fromKey: row.date) != nil else { try fail("只能编辑尚未开始的今天及以后安排。") }
            if !row.exercises.isEmpty {
                let target = current[row.date] ?? DayLog()
                guard editable(target, key: row.date, now: now) else { try fail("\(row.date) 已开始训练，请保留原记录并另选日期。") }
                if row.date != row.id, !target.exercises.filter({ e in !owned(target, plan: plan, date: row.date).contains(where: { $0.id == e.id }) }).isEmpty {
                    try fail("\(row.date) 已有其他训练安排，请另选日期，或先到日历处理冲突。")
                }
            }
            guard row.exercises.count <= 30 else { try fail("单日动作过多，请拆分安排。") }
            for exercise in row.exercises {
                guard !exercise.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !exercise.sets.isEmpty, exercise.sets.count <= 30,
                      exercise.sets.allSatisfy({ RecordLimits.valid($0) && !$0.completed && !$0.hasActualEntry && ($0.durationSeconds.map { $0 > 0 } ?? ($0.reps > 0)) }) else { try fail("请填写有效的目标组次；实记数据不能作为计划写入。") }
            }
            if (!row.exercises.isEmpty && row.date != row.id) || !ClubPlanChangeRules.sameContents(ClubPlanChangeRules.snapshot(owned(old, plan: plan, date: row.id)), ClubPlanChangeRules.snapshot(row.exercises)) { changed = true }
            var day = result[row.id] ?? DayLog()
            let oldIDs = Set(owned(old, plan: plan, date: row.id).map(\.id))
            day.exercises.removeAll { oldIDs.contains($0.id) }
            day.planActions = (day.planActions ?? []) + [.init(id: eventID, planID: plan.id, kind: "ended", createdAt: now, exerciseIDs: oldIDs.map { $0.uuidString }, clearsCycle: day.planCycle?.sourceJobID == plan.id)]
            result[row.id] = day
        }
        guard changed else { try fail("没有检测到计划变化。") }
        for row in draft where row.editable && !row.exercises.isEmpty {
            var day = result[row.date] ?? DayLog()
            day.exercises += copying(row.exercises, planID: newID)
            result[row.date] = day
        }
        for key in allDates {
            if var day = result[key] { PlanManagementRules.reconcile(&day); result[key] = day }
        }
        return result
    }
    static func applyFollowing(source: String, rows: inout [PlanEditDay126]) -> Int {
        guard let row = rows.first(where: { $0.id == source }), row.editable, let date = ClubDates.date(fromKey: row.date) else { return 0 }
        let weekday = ClubDates.calendar.component(.weekday, from: date)
        var count = 0
        for index in rows.indices where rows[index].editable && rows[index].date > row.date {
            guard let target = ClubDates.date(fromKey: rows[index].date), ClubDates.calendar.component(.weekday, from: target) == weekday else { continue }
            rows[index].exercises = copying(row.exercises, planID: "draft"); count += 1
        }
        return count
    }
}

struct ManagedPlanEditor126: View {
    let plan: ManagedPlan
    var initialDate: String? = nil
    let saved: (String) -> Void
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.clubPushed132) private var pushed197
    @Environment(\.colorScheme) private var scheme
    @State private var owner: Int?
    @State private var baseline: [String: DayLog] = [:]
    @State private var rows: [PlanEditDay126] = []
    @State private var selected = ""
    @State private var loading = true
    @State private var saving = false
    @State private var review = false
    @State private var library = false
    @State private var replacingID: UUID?
    @State private var error: String?
    @State private var confirmDiscard = false
    @State private var repeatConfirm = false
    @State private var originalFingerprint = ""

    private var index: Int? { rows.firstIndex { $0.id == selected } }
    private var fingerprint: String {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return rows.map { $0.id + ":" + $0.date + ":" + ((try? encoder.encode($0.exercises)).map { $0.base64EncodedString() } ?? "") }.joined()
    }
    private var hasChanges: Bool { !loading && fingerprint != originalFingerprint }
    private var changes: [ClubPlanDayChange] {
        let expected = PlanEditRules126.expectedIDs(for: plan)
        return rows.map { row in
            .init(
                date: row.id,
                before: ClubPlanChangeRules.snapshot(PlanEditRules126.owned(baseline[row.id] ?? DayLog(), plan: plan, date: row.id, expected: expected)),
                after: ClubPlanChangeRules.snapshot(row.exercises),
                retained: !row.editable
            )
        }
    }
    private var changedDayCount: Int {
        rows.indices.filter { changes[$0].changed || rows[$0].date != rows[$0].id }.count
    }

    var body: some View {
        ClubNavigationStack132 {
            VStack(spacing: 0) {
                if loading {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("正在同步并加载计划…")
                            .font(.subheadline)
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    // 顶部原生横向日期条
                    ScrollViewReader { proxy in
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(rows) { row in
                                    datePill(row)
                                        .id(row.id)
                                }
                            }
                            .padding(.horizontal, BojiDS3.Space.page)
                            .padding(.vertical, 10)
                        }
                        .onAppear {
                            if !selected.isEmpty { proxy.scrollTo(selected, anchor: .center) }
                        }
                        .bojiOnChange(of: selected) { _, next in
                            withAnimation(BojiDS3.Motion.quick(false)) { proxy.scrollTo(next, anchor: .center) }
                        }
                    }

                    Rectangle()
                        .fill(Color(uiColor: .separator))
                        .frame(height: 1 / UIScreen.main.scale)

                    ScrollView(showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 16) {
                            if let index {
                                dayEditorContent(index)
                            }
                            if let error {
                                Text(error)
                                    .font(.footnote)
                                    .foregroundStyle(BojiSemantic.danger)
                                    .padding(.horizontal, 4)
                            }
                        }
                        .padding(.horizontal, BojiDS3.Space.page)
                        .padding(.top, 14)
                        .padding(.bottom, 100)
                    }
                }
            }
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle(plan.version.title)
            .navigationBarTitleDisplayMode(.inline)
            .disabled(loading || saving)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if !pushed197 {
                        Button("取消") { if hasChanges { confirmDiscard = true } else { dismiss() } }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if hasChanges {
                        Button("核对") { error = nil; review = true }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if !loading {
                    BojiBottomBar(
                        title: saving ? "正在保存…" : (hasChanges ? "保存修改（\(changedDayCount) 天）" : "暂无改动"),
                        enabled: hasChanges && !saving
                    ) { EmptyView() } action: {
                        error = nil
                        if changedDayCount > 1 {
                            review = true
                        } else {
                            Task { await commit() }
                        }
                    }
                }
            }
            .interactiveDismissDisabled(hasChanges || saving)
            .task {
                guard loading else { return }
                owner = store.editingAccountID
                // BUILD219：最多等待 3 秒拉取最新云端状态；4G 弱网或后台上传较慢时立刻用本机已有计划秒开编辑页，同步继续在后台跑。
                await store.syncBrieflyForPlanOpen(timeoutSeconds: 3)
                guard owner == store.editingAccountID, !Task.isCancelled else { dismiss(); return }
                baseline = store.state.days
                rows = PlanEditRules126.draft(plan: plan, days: baseline)
                if store.planIsEnded(plan.id) { rows = rows.map { .init(id: $0.id, date: $0.date, exercises: $0.exercises, editable: false) } }
                selected = initialDate.flatMap { key in rows.contains(where: { $0.id == key }) ? key : nil }
                    ?? rows.first(where: { $0.editable && !$0.exercises.isEmpty })?.id
                    ?? rows.first?.id ?? ""
                originalFingerprint = fingerprint
                loading = false
            }
            .bojiOnChange(of: store.editingAccountID) { _, value in if value != owner { dismiss() } }
            .fullScreenCover(isPresented: $library) {
                ClubNavigationStack132 {
                    ExerciseLibraryView(date: ClubDates.date(fromKey: selected) ?? Date(), selectionAction: { item in
                        guard let index, rows[index].editable else { return }
                        let replacement = Exercise(name: item.displayName, muscle: item.muscleLabel,
                            sets: ExerciseMeasurement.initialSets(name: item.displayName, query: item.name, recordingUnit: item.suggestedRecordingUnit, trainingType: item.trainingTypeZH),
                            libraryID: item.customID == nil ? item.id : nil, equipment: item.equipmentLabel, imageURL: item.imageURL, gifURL: item.gifURL,
                            planID: plan.id, libraryQuery: item.name, customExerciseID: item.customID)
                        if let replacingID, let e = rows[index].exercises.firstIndex(where: { $0.id == replacingID }) { rows[index].exercises[e] = replacement }
                        else { rows[index].exercises.append(replacement) }
                        replacingID = nil; library = false
                    }, added: {})
                    .navigationTitle("选择动作")
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { library = false } } }
                }
                .environment(\.clubEmbeddedNavigation132, false)
                .environment(\.clubPushed132, false)
            }
            .sheet(isPresented: $review) { reviewSheet }
            .confirmationDialog("放弃未保存的计划修改？", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("放弃修改", role: .destructive) { dismiss() }
                Button("继续编辑", role: .cancel) {}
            }
            .confirmationDialog("同步到后续同星期训练日？", isPresented: $repeatConfirm, titleVisibility: .visible) {
                Button("应用到后续同星期") {
                    let count = PlanEditRules126.applyFollowing(source: selected, rows: &rows)
                    BojiHaptics.success()
                    BojiToastCenter.shared.show("已同步 \(count) 个同星期训练日", detail: "点下方保存后生效", kind: .info)
                }
                Button("取消", role: .cancel) {}
            } message: { Text("只更新本计划后续未开始的同星期日程，已完成的记录不会受影响。") }
        }
        .accessibilityIdentifier("managed-plan-editor")
    }

    private func datePill(_ row: PlanEditDay126) -> some View {
        let on = row.id == selected
        let date = ClubDates.date(fromKey: row.date) ?? Date()
        let hasWorkout = !row.exercises.isEmpty

        return Button {
            BojiHaptics.selection()
            selected = row.id
        } label: {
            VStack(spacing: 4) {
                HStack(spacing: 2) {
                    Text(ClubDates.label(date, format: "EEE").replacingOccurrences(of: "周", with: ""))
                        .font(.system(size: 11, weight: .medium))
                    if !row.editable {
                        Image(systemName: "lock.fill").font(.system(size: 8))
                    }
                }
                .foregroundStyle(on ? BojiColor.invertedInk.opacity(0.75) : BojiColor.textTertiary)

                Text(ClubDates.label(date, format: "M/d"))
                    .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(on ? BojiColor.invertedInk : BojiColor.textPrimary)

                Circle()
                    .fill(
                        hasWorkout
                            ? (on ? BojiColor.invertedInk : BojiColor.textPrimary.opacity(0.45))
                            : Color.clear
                    )
                    .frame(width: 4, height: 4)
            }
            .frame(width: 54)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: BojiDS3.Radius.row, style: .continuous)
                    .fill(on ? BojiColor.inkPrimary : BojiColor.cardSurface)
            )
            .opacity(row.editable ? 1.0 : 0.6)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func dayEditorContent(_ i: Int) -> some View {
        let editable = rows[i].editable
        let date = ClubDates.date(fromKey: rows[i].date) ?? Date()

        // 当日信息与日期设置（原生 BojiCard）
        BojiCard(padding: BojiDS3.Space.card) {
            VStack(spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ClubDates.label(date, format: "M月d日 EEEE"))
                            .font(.headline)
                            .foregroundStyle(BojiColor.textPrimary)
                        Text(editable ? "\(rows[i].exercises.count) 个动作" : "已完成或已开始，不可修改")
                            .font(.footnote)
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                    Spacer()
                    if editable {
                        DatePicker("", selection: Binding(
                            get: { ClubDates.date(fromKey: rows[i].date) ?? Date() },
                            set: { rows[i].date = ClubDates.key($0) }
                        ), in: ClubDates.calendar.startOfDay(for: Date())..., displayedComponents: .date)
                        .labelsHidden()
                        .tint(BojiColor.inkPrimary)
                    }
                }

                if editable {
                    Rectangle()
                        .fill(Color(uiColor: .separator))
                        .frame(height: 1 / UIScreen.main.scale)

                    HStack(spacing: 12) {
                        Button {
                            BojiHaptics.tick()
                            replacingID = nil
                            library = true
                        } label: {
                            Label("添加动作", systemImage: "plus.circle.fill")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(BojiColor.actionBlue)
                        }
                        .buttonStyle(.plain)

                        Spacer()

                        Menu {
                            Button {
                                BojiHaptics.tick()
                                repeatConfirm = true
                            } label: {
                                Label("同步到后续同星期", systemImage: "repeat")
                            }
                            if !rows[i].exercises.isEmpty {
                                Button(role: .destructive) {
                                    BojiHaptics.tick()
                                    withAnimation(BojiDS3.Motion.quick(false)) { rows[i].exercises.removeAll() }
                                } label: {
                                    Label("改为休息日", systemImage: "moon")
                                }
                            }
                        } label: {
                            Label("更多操作", systemImage: "ellipsis.circle")
                                .font(.subheadline)
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                    }
                }
            }
        }

        if rows[i].exercises.isEmpty {
            BojiCard(padding: 24) {
                VStack(spacing: 8) {
                    Text("这一天是休息日")
                        .font(.headline)
                        .foregroundStyle(BojiColor.textPrimary)
                    Text(editable ? "点击上方「添加动作」即可把今天设为训练日。" : "该日未安排训练。")
                        .font(.footnote)
                        .foregroundStyle(BojiColor.textSecondary)
                }
                .frame(maxWidth: .infinity)
            }
        } else {
            ForEach(rows[i].exercises.indices, id: \.self) { e in
                exerciseEditorCard(dayIndex: i, exerciseIndex: e, editable: editable)
            }
        }
    }

    private func exerciseEditorCard(dayIndex i: Int, exerciseIndex e: Int, editable: Bool) -> some View {
        let exercise = rows[i].exercises[e]
        return BojiCard(padding: BojiDS3.Space.card) {
            VStack(spacing: 12) {
                HStack(spacing: 12) {
                    BojiPreviewExerciseThumb(exercise: exercise, index: e + 1, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(exercise.displayName)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                            .lineLimit(1)
                        Text(exercise.muscle)
                            .font(.footnote)
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                    Spacer(minLength: 8)
                    if editable {
                        Menu {
                            if e > 0 {
                                Button {
                                    withAnimation(BojiDS3.Motion.quick(false)) { rows[i].exercises.swapAt(e, e - 1) }
                                } label: { Label("上移", systemImage: "arrow.up") }
                            }
                            if e + 1 < rows[i].exercises.count {
                                Button {
                                    withAnimation(BojiDS3.Motion.quick(false)) { rows[i].exercises.swapAt(e, e + 1) }
                                } label: { Label("下移", systemImage: "arrow.down") }
                            }
                            Button {
                                replacingID = rows[i].exercises[e].id
                                library = true
                            } label: { Label("替换为其他动作", systemImage: "arrow.triangle.2.circlepath") }
                            Divider()
                            Button(role: .destructive) {
                                withAnimation(BojiDS3.Motion.quick(false)) {
                                    rows[i].exercises = bojiRemoveElementAt(rows[i].exercises, at: e)
                                }
                            } label: { Label("删除动作", systemImage: "trash") }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .font(.system(size: 17))
                                .foregroundStyle(BojiColor.textSecondary)
                                .frame(width: 30, height: 30)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }

                Rectangle()
                    .fill(Color(uiColor: .separator))
                    .frame(height: 1 / UIScreen.main.scale)

                VStack(spacing: 8) {
                    ForEach(rows[i].exercises[e].sets.indices, id: \.self) { s in
                        let removeSet: (() -> Void)? = editable ? {
                            rows[i].exercises[e].sets = bojiRemoveElementAt(rows[i].exercises[e].sets, at: s)
                        } : nil
                        if rows[i].exercises[e].sets[s].durationSeconds == nil {
                            PlanSetValueRow(
                                index: s,
                                weight: $rows[i].exercises[e].sets[s].weight,
                                reps: $rows[i].exercises[e].sets[s].reps,
                                onRemove: removeSet
                            )
                            .disabled(!editable)
                        } else {
                            PlanSetValueRow(
                                index: s,
                                seconds: Binding<Int>(
                                    get: { rows[i].exercises[e].sets[s].durationSeconds ?? 30 },
                                    set: { rows[i].exercises[e].sets[s].durationSeconds = $0 }
                                ),
                                onRemove: removeSet
                            )
                            .disabled(!editable)
                        }
                    }
                }

                if editable {
                    Button {
                        BojiHaptics.tick()
                        let timed = rows[i].exercises[e].sets.last?.durationSeconds != nil
                        rows[i].exercises[e].sets.append(TrainingSet(
                            weight: rows[i].exercises[e].sets.last?.weight ?? 0,
                            reps: timed ? 0 : (rows[i].exercises[e].sets.last?.reps ?? 10),
                            durationSeconds: timed ? (rows[i].exercises[e].sets.last?.durationSeconds ?? 30) : nil,
                            actualEntered: false
                        ))
                    } label: {
                        Label("添加一组", systemImage: "plus")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(BojiColor.textSecondary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 36)
                            .background(BojiColor.brandMist, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var reviewSheet: some View {
        ClubNavigationStack132 {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    Text("确认后保存为新版本，已完成的训练记录完全保留。")
                        .font(.subheadline)
                        .foregroundStyle(BojiColor.textSecondary)
                        .padding(.horizontal, 4)

                    ForEach(Array(rows.enumerated()), id: \.element.id) { i, row in
                        if changes[i].changed || row.date != row.id {
                            BojiCard(padding: BojiDS3.Space.card) {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(row.id + (row.date == row.id ? "" : " → " + row.date))
                                        .font(.headline)
                                        .foregroundStyle(BojiColor.textPrimary)
                                    Text("原：" + (changes[i].before.isEmpty ? "休息日" : changes[i].before.map { "\($0.displayName) \($0.sets.count)组" }.joined(separator: "、")))
                                        .font(.footnote)
                                        .foregroundStyle(BojiColor.textTertiary)
                                    Text("改：" + (row.exercises.isEmpty ? "休息日" : row.exercises.map { "\($0.displayName) \($0.sets.count)组" }.joined(separator: "、")))
                                        .font(.subheadline)
                                        .foregroundStyle(BojiColor.textPrimary)
                                }
                            }
                        }
                    }

                    if let error {
                        Text(error).font(.footnote).foregroundStyle(BojiSemantic.danger)
                    }
                }
                .padding(16)
            }
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle("核对 \(changedDayCount) 天更改")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("返回") { review = false }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "保存中…" : "确认保存") { Task { await commit() } }
                        .fontWeight(.bold)
                        .disabled(saving)
                }
            }
            .interactiveDismissDisabled(saving)
        }
    }

    private func commit() async {
        saving = true; defer { saving = false }
        await store.syncNow()
        guard let owner, owner == store.editingAccountID else { dismiss(); return }
        if !store.isPreviewAccount126 {
            guard case .synced = store.syncStatus else {
                error = "请先联网完成同步，再确认修改；草稿仍然保留。"
                return
            }
        }
        if let id = store.commitPlanEdit126(plan: plan, draft: rows, baseline: baseline, owner: owner) {
            BojiHaptics.success()
            BojiToastCenter.shared.show("计划修改已保存")
            saved(id)
            dismiss()
        } else {
            error = store.takeMessage(fallback: "计划未保存，原安排保留。")
        }
    }
}

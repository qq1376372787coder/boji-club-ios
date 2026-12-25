import SwiftUI
import OSLog
import UIKit

// MARK: - BUILD197-v13：计划制作台（把「编排我的计划」和「新建计划包」合成一页）
//
// 原来「编排我的计划」这几个字指向两个不同的页面：
//   · 训练页「＋」/ 开始训练面板 → BojiPlanComposerFlow196（三步页，标题「编排我的计划」）；
//   · 我的计划页的「新建计划包」/「编排我的计划」→ BojiPlanPackCreator197（静态海报 + 表单，标题「新建计划包」）。
// 同一个名字、两套界面、两套保存逻辑。现在所有入口都进这一页：
//   台面（BojiWorkbenchMat190，和训练包制作台同一块）+ 三步打勾 + 随内容实时长出色条的封面 + 居中大名字
//   → 节奏（按星期 / 循环：练几休几和推拉腿本质是同一件事，合成一个）→ 每个训练日练什么 → 从哪天开始、练多久 → 保存方式 → 固定底栏。
// 数据层继续用 BojiPlanComposerModel196（节奏展开、冲突检测、saveWeeklyPlan130 / saveSchedulePlan196 都是现成并有测试的）。
//
// 保存方式有两个独立的开关：
//   · 应用到训练日历：按星期的走 saveWeeklyPlan130（可每周自动续上），其余按天展开走 saveSchedulePlan196；
//   · 存进我的计划包：BojiPlanPackVault197，之后能分享二维码、发布到计划广场。
//     计划包是「一周 7 天」的结构（BojiSharedPlan190.cycle），所以按星期排的、以及一轮刚好 7 天的循环可以存；
//     练三休一这类一轮不是 7 天的，只能写进日历（页面上会直说，不是悄悄丢掉）。

// MARK: - 数据层补充

extension BojiPlanComposerModel196 {
    /// 按星期且周期为 4 周时走原来的周计划；8/12 周及自由循环按天完整展开写入全部周数。
    var usesWeeklyRules: Bool { mode == .weekdays && weeks == 4 }

    /// 切换「每周哪几天练」：已经配好的内容跟着星期走（原来按「第几个训练日」对位，取消周一后周二的内容会挪到周三）。
    func toggleWeekday(_ day: Int) {
        var byDay: [Int: ManualPlanDay] = [:]
        for (index, weekday) in weekdays.sorted().enumerated() where templates.indices.contains(index) {
            byDay[weekday] = templates[index]
        }
        if weekdays.contains(day) {
            guard weekdays.count > 1 else { return }
            weekdays.remove(day)
        } else {
            weekdays.insert(day)
        }
        templates = weekdays.sorted().map { byDay[$0] ?? ManualPlanDay() }
    }

    /// 循环里删掉一格后，训练日编号重新压紧（否则会剩下一个没人用、却要求配动作的训练日，保存被它拦住）。
    func compactSequence() {
        var order: [Int] = []
        for slot in sequence {
            if case .train(let index) = slot, !order.contains(index) { order.append(index) }
        }
        var mapping: [Int: Int] = [:]
        for (newIndex, oldIndex) in order.enumerated() { mapping[oldIndex] = newIndex }
        let old = templates
        templates = order.map { old.indices.contains($0) ? old[$0] : ManualPlanDay() }
        sequence = sequence.map { slot -> Slot in
            if case .train(let index) = slot, let mapped = mapping[index] { return .train(mapped) }
            return slot
        }
        syncTemplates()
    }

    // MARK: 封面

    /// 一天的动作按「组数最多的部位」归到推 / 拉 / 腿 / 核心 / 有氧。
    static func family(of movements: [ManualPlanMovement]) -> BojiPackFamily {
        var sets: [String: Int] = [:]
        for movement in movements { sets[movement.muscle, default: 0] += max(1, movement.effectiveSets.count) }
        let ranked = sets.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map(\.key)
        return BojiPackFamily.of(parts: ranked.isEmpty ? ["综合"] : ranked)
    }

    /// 存成训练包 / 分享用的部位标签：组数最多的两个部位，「胸·肩」。
    static func muscleTag(of movements: [ManualPlanMovement]) -> String {
        var sets: [String: Int] = [:]
        for movement in movements where !movement.muscle.isEmpty { sets[movement.muscle, default: 0] += max(1, movement.effectiveSets.count) }
        let ranked = sets.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map(\.key)
        return ranked.isEmpty ? "综合" : ranked.prefix(2).joined(separator: "、")
    }

    static func day197(_ day: ManualPlanDay) -> BojiPlanDay197 {
        guard !day.movements.isEmpty else { return BojiPlanDay197(family: nil, moves: 0) }
        return BojiPlanDay197(family: family(of: day.movements), moves: day.movements.count)
    }

    /// 封面上的 7 个色条：按星期排的是周一…周日；其余是开始后的前 7 天。
    var previewDays: [BojiPlanDay197] {
        switch mode {
        case .weekdays: return weekdayDays().map { Self.day197($0) }
        case .loop: return schedule().prefix(7).map { Self.day197($0) }
        }
    }

    /// 平均每周练几天（练三休一 = 每 4 天练 3 天 → 约 5 天/周）。
    var perWeek: Int {
        let pattern = rhythm
        guard !pattern.isEmpty else { return 0 }
        let trains = pattern.filter { $0 }.count
        return Int((Double(trains) / Double(pattern.count) * 7).rounded())
    }

    // MARK: 存成计划包（v28：按星期与任意练几休几循环全部支持存为计划包！）

    /// 按星期时返回周一…周日 7 格；循环模式返回兼容 7 天快照（不再限制 rhythm.count == 7）。
    func weeklySnapshot() -> [ManualPlanDay]? {
        switch mode {
        case .weekdays:
            return weekdayDays()
        case .loop:
            guard rhythm.contains(true), !sequence.isEmpty else { return nil }
            let days = schedule()
            guard !days.isEmpty else { return nil }
            return (0..<7).map { i in days[i % days.count] }
        }
    }

    var canSaveAsPack: Bool { rhythm.contains(true) && emptyTemplates.isEmpty }

    /// 由当前编排生成共享计划（和计划广场、扫码导入同一个格式），原生保留练几休几循环序列。
    func sharedPlan(id: String, title: String, store: AppStore) -> BojiSharedPlan190? {
        guard canSaveAsPack else { return nil }
        var packs: [BojiSharedPack189] = []
        var seen: [String: Int] = [:]
        var families = Set<BojiPackFamily>()

        func packIndex(for day: ManualPlanDay, fallbackName: String) -> Int? {
            guard !day.movements.isEmpty else { return nil }
            families.insert(Self.family(of: day.movements))
            let signature = day.title + "|" + day.movements.map { "\($0.name)#\($0.count)x\($0.reps)x\($0.seconds)@\($0.weight)" }.joined(separator: ",")
            if let existing = seen[signature] { return existing }
            guard packs.count < 7 else { return seen.values.first }
            let trimmed = day.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = trimmed.isEmpty ? fallbackName : trimmed
            let blueprint = BojiPlanPackBlueprint(stableID: UUID(), name: name, muscleTag: Self.muscleTag(of: day.movements), systemPreset: false, movements: day.movements)
            let template = BojiPlanPackEngine.template(from: blueprint)
            packs.append(BojiPackShareBuilder189.payload(for: template, store: store, includeWeight: false))
            let idx = packs.count - 1
            seen[signature] = idx
            return idx
        }

        let cycle: [Int?]
        let rhythmMode: String
        let loopSeq: [Int?]?
        let label: String

        switch mode {
        case .weekdays:
            let week = weekdayDays()
            cycle = week.enumerated().map { wd, day in
                let fallback = "周" + (BojiPlanText190.weekdays.indices.contains(wd) ? BojiPlanText190.weekdays[wd] : "")
                return packIndex(for: day, fallbackName: fallback)
            }
            rhythmMode = "weekdays"
            loopSeq = nil
            label = "每周 \(weekdays.count) 练"
        case .loop:
            let mapped: [Int?] = sequence.map { slot in
                switch slot {
                case .rest: return nil
                case .train(let idx):
                    guard templates.indices.contains(idx) else { return nil }
                    return packIndex(for: templates[idx], fallbackName: templateName(idx))
                }
            }
            loopSeq = mapped
            cycle = BojiSharedPlan190.compatWeeklyCycle(from: mapped)
            rhythmMode = "loop"
            label = loopRestCount > 0 ? "练 \(loopTrainCount) 休 \(loopRestCount)" : "每天循环"
        }

        guard !packs.isEmpty else { return nil }
        let split: BojiPlanSplit190
        if families.isSuperset(of: [BojiPackFamily.push, BojiPackFamily.pull, BojiPackFamily.legs]) {
            split = .ppl
        } else if packs.count <= 1 || families == [BojiPackFamily.core] {
            split = .full
        } else {
            switch packs.count {
            case 2: split = .upperLower
            case 3: split = .split3
            case 4: split = .split4
            default: split = .split5
            }
        }
        return BojiSharedPlan190(
            sourcePlanID: id,
            title: title,
            notes: "自建 \(weeks) 周计划  " + rhythmLabel,
            split: split.rawValue,
            weeks: weeks,
            goal: goal,
            level: BojiPlanLevel190.beginner.rawValue,
            cycle: cycle,
            packs: packs,
            rhythmMode: rhythmMode,
            loopSequence: loopSeq,
            rhythmLabel: label
        )
    }

    // MARK: 写进日历

    /// 要检查冲突 / 写进日历的日期（周计划只看前 28 天，其余按 weeks × 7 天）。
    func calendarKeys() -> [String] {
        let total = usesWeeklyRules ? 28 : max(7, min(84, weeks * 7))
        return (0..<total).compactMap { offset in
            ClubDates.calendar.date(byAdding: .day, value: offset, to: start).map { ClubDates.key($0) }
        }
    }

    /// 写进日历。成功返回 nil，失败返回给用户看的原因。
    func commitToCalendar(title: String, store: AppStore, baseline: [String: DayLog]) -> String? {
        let ok: Bool
        if usesWeeklyRules {
            let draft = WeeklyPlanRules130.draft(days: weekdayDays(), start: start, title: title)
            if let problem = draft.validation() { return problem }
            let weekBaseline = baseline.filter { key, _ in (0..<28).contains { draft.dateKey(offset: $0) == key } }
            ok = store.saveWeeklyPlan130(draft: draft, weekdays: weekdayDays(), repeats: repeats, baseline: weekBaseline, replacing: nil)
        } else {
            ok = store.saveSchedulePlan196(title: title, start: start, schedule: schedule(), patternLabel: rhythmLabel, baseline: baseline)
        }
        return ok ? nil : store.takeMessage(fallback: "没保存成功，请稍后再试。")
    }
}

extension BojiPlanComposerModel196.SplitPreset {
    /// 这种分化「一轮」的形状（nil = 休息）。每个训练日按 6 个动作示意，不写任何假的周数 / 人数。
    var demoPattern197: [BojiPackFamily?] {
        switch self {
        case .ppl: return [.push, .pull, .legs, nil]
        case .upperLower: return [.push, .legs, nil]
        case .fullBody: return [.core, nil]
        case .custom: return [.push, .pull, nil]
        }
    }

    /// 空状态里的示意封面：一轮的形状循环铺满 7 天。
    var demo197: [BojiPlanDay197] {
        let pattern = demoPattern197
        return (0..<7).map { index in
            let family = pattern[index % pattern.count]
            return BojiPlanDay197(family: family, moves: family == nil ? 0 : 6)
        }
    }

    /// 平均每周练几天（练三休一 = 每 4 天练 3 天 → 约 5 天/周）。
    var demoPerWeek197: Int {
        let pattern = demoPattern197
        let trains = pattern.filter { $0 != nil }.count
        return max(1, Int((Double(trains) / Double(pattern.count) * 7).rounded()))
    }
}

// MARK: - 三步打勾（和训练包制作台同一个写法）

struct BojiWorkbenchSteps197: View {
    let done: [Bool]
    let names: [String]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(names.enumerated()), id: \.offset) { index, name in
                let isDone = done.indices.contains(index) && done[index]
                HStack(spacing: 5) {
                    ZStack {
                        Circle().fill(isDone ? BojiColor.inkPrimary : Color.primary.opacity(0.08))
                        if isDone {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .heavy))
                                .foregroundStyle(BojiColor.invertedInk)
                                .transition(.scale.combined(with: .opacity))
                        } else {
                            Text(String(index + 1))
                                .font(.system(size: 11, weight: .bold).monospacedDigit())
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                    }
                    .frame(width: 18, height: 18)
                    Text(name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(isDone ? BojiColor.textPrimary : BojiColor.textTertiary)
                }
                if index < names.count - 1 {
                    Capsule()
                        .fill(isDone ? BojiColor.inkPrimary.opacity(0.5) : Color.primary.opacity(0.08))
                        .frame(height: 2)
                        .frame(maxWidth: 28)
                }
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: done)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("已完成 \(done.filter { $0 }.count) 步，共 \(names.count) 步")
    }
}

// MARK: - 训练日选包。旧系统独立呈现，不经过布尔导航桥和动态封面。
private let pickerTrace218 = Logger(subsystem: Bundle.main.bundleIdentifier ?? "BojiClub", category: "DayPicker218")
private extension View {
    @ViewBuilder func packPush218<Page: View>(_ route: Binding<PackRoute218?>,
                                            @ViewBuilder page: @escaping (PackRoute218) -> Page) -> some View {
        if #available(iOS 17, *) { self.bojiPush(item: route, destination: page) }
        else { self }
    }
}
private struct PackRoute218: Identifiable {
    let id = UUID()
    let index: Int
    let owner: Int
    let original: ManualPlanDay
    let title: String
}
enum PackSafety218 {
    static func usable(_ item: ManualPlanTemplate) -> Bool {
        guard item.draft.structurallyValid, item.deleted != true, BojiPlanPackEngine.isPack(item),
              !item.draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        let moves = BojiPlanPackEngine.movements(from: item)
        return (1...30).contains(moves.count) && moves.allSatisfy { $0.valid }
    }

    static func unique(_ list: [ManualPlanTemplate]) -> [ManualPlanTemplate] {
        var seen = Set<UUID>()
        return list.filter { usable($0) && seen.insert($0.id).inserted }
    }
}

/// 给某个训练日选一个训练包：带封面、肌群、动作数、时长；没有训练包时可以直接去新建一个。
struct BojiPackPickerPage197: View {
    let title: String
    let onPick: (ManualPlanTemplate) -> Void
    @EnvironmentObject private var store: AppStore
    @State private var creating = false

    @State private var items: [ManualPlanTemplate] = []
    @State private var unavailable = false
    @State private var ready = false

    private func refresh() {
        let source = store.syncedPlanTemplates().filter { BojiPlanPackEngine.isPack($0) }
        items = PackSafety218.unique(source)
        unavailable = items.count != source.count
        ready = true
        pickerTrace218.info("picker content ready")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if unavailable {
                    Text("部分训练包重复或内容不完整，已保留原数据。可在训练包管理中检查。").font(.footnote)
                }
                if !ready { ProgressView() }
                else if items.isEmpty {
                    VStack(spacing: 8) {
                        Text("还没有训练包")
                            .font(.headline)
                            .foregroundStyle(BojiColor.textPrimary)
                        Text("训练包是「一天练什么」。建一个，再回来选它。")
                            .font(.footnote)
                            .foregroundStyle(BojiColor.textSecondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 32)
                } else {
                    if #available(iOS 17, *) {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 18) {
                            ForEach(items) { pack in cell(pack) }
                        }
                    } else {
                        VStack(spacing: 4) {
                            ForEach(items) { pack in
                                Button { onPick(pack) } label: {
                                    HStack {
                                        Image(systemName: "square.stack.fill")
                                        VStack(alignment: .leading, spacing: 5) {
                                            Text(pack.draft.title).font(.headline)
                                            Text("\(pack.draft.planIntent ?? "综合")  \(BojiPlanPackEngine.movements(from: pack).count) 个动作")
                                                .font(.subheadline).foregroundColor(.secondary)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                    }
                                    .padding(.vertical, 12).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("workbench-pack-row")
                                Divider()
                            }
                        }
                    }
                }
                Button {
                    guard !creating else { return }
                    BojiHaptics.tick()
                    creating = true
                } label: {
                    Label("新建训练包", systemImage: "plus")
                }
                .buttonStyle(BojiGlassButtonStyle(fillsWidth: true))
            }
            .padding(.horizontal, BojiDS3.Space.page)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .background(Color.appBackground.ignoresSafeArea())
        .navigationTitle("给「\(title)」选训练包")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { refresh() }
        .sheet(isPresented: $creating, onDismiss: { refresh() }) {
            // 这一页本身是被 push 进来的（clubEmbeddedNavigation132 / clubPushed132 = true），
            // 这两个环境值会一路带进 .sheet 的内容。BojiPlanPackEditor 的 ClubNavigationStack132
            // 看到「已经在导航栈里」就不会再建一个新的，sheet 弹出来会少了标题和按钮。
            // 这里显式复位成「不是被 push 的」，保证它当一个独立的弹出页，标题、取消、保存都正常。
            BojiPlanPackEditor(template: nil)
                .environment(\.clubEmbeddedNavigation132, false)
                .environment(\.clubPushed132, false)
        }
    }

    private func cell(_ pack: ManualPlanTemplate) -> some View {
        let moves = BojiPlanPackEngine.movements(from: pack)
        let minutes = WorkoutDurationEstimate.minutes(movements: moves, defaultRest: UserDefaults.standard.object(forKey: "training.rest.seconds") as? Int ?? 60)
        return Button {
            BojiHaptics.success()
            onPick(pack)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                BojiPackCoverArtworkView(
                    packID: pack.id,
                    title: pack.draft.title,
                    muscleTag: pack.draft.planIntent ?? "综合",
                    actionCount: moves.count,
                    compact: true
                )
                .frame(height: 150)
                .clipShape(RoundedRectangle(cornerRadius: BojiDS3.Radius.media, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(pack.draft.title)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                            .lineLimit(1)
                        if BojiPlanPackEngine.isPreset(pack) {
                            Text("精选")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(BojiColor.textSecondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(BojiColor.subtleSurface, in: Capsule())
                        }
                    }
                    Text("\(BojiPlanPackEngine.muscleParts(pack.draft.planIntent ?? "综合").joined(separator: "、"))  \(moves.count) 个动作  约 \(minutes) 分")
                        .font(.system(size: 11))
                        .foregroundStyle(BojiColor.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .padding(.horizontal, 2)
            }
        }
        .buttonStyle(.bojiTap)
        .accessibilityElement(children: .combine)
        .accessibilityHint("选它做这一天的训练")
        .accessibilityIdentifier("workbench-pack-row")
    }
}

// MARK: - 全新三步式计划编排向导（1. 定方向与节奏 → 2. 分页配每日动作 → 3. 排期预览并保存）

struct BojiPlanWorkbench197: View {
    var startDate = Date()
    var preset: BojiPlanComposerModel196.SplitPreset? = nil
    var onSaved: (() -> Void)? = nil

    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @ObservedObject private var vault = BojiPlanPackVault197.shared
    @StateObject private var model = BojiPlanComposerModel196()

    @State private var activeDayIndex = 0
    @State private var loaded = false
    @State private var applyToCalendar = true
    @State private var saveAsPack = true
    @State private var picking: PackRoute218?
    @State private var legacyPick: PackRoute218?
    @State private var legacyBusy = false
    private func openPicker(_ index: Int) {
        guard !legacyBusy, picking == nil, legacyPick == nil, !saving, !showSaveSheet, !showExerciseLibrary,
              let owner = store.editingAccountID, model.templates.indices.contains(index) else { return }
        let route = PackRoute218(index: index, owner: owner, original: model.templates[index], title: contextName(index))
        pickerTrace218.info("open day picker")
        if #available(iOS 17, *) { picking = route }
        else { legacyBusy = true; legacyPick = route }
    }

    private func pickerPage(_ route: PackRoute218) -> some View {
        BojiPackPickerPage197(title: route.title) { pack in
            guard (picking ?? legacyPick)?.id == route.id else { return }
            defer { picking = nil; legacyPick = nil }
            guard route.owner == store.editingAccountID,
                  model.templates.indices.contains(route.index), model.templates[route.index] == route.original,
                  PackSafety218.usable(pack), store.syncedPlanTemplates().contains(pack) else {
                error = "训练日或训练包已变化，请重新选择。原草稿已保留。"
                return
            }
            var day = BojiPlanPackEngine.planDay(from: pack)
            if model.mode == .loop && model.preset != .custom && !route.original.title.isEmpty { day.title = route.original.title }
            model.templates[route.index] = day
            pickerTrace218.info("pack applied to draft")
        }
        .environmentObject(store)
        .bojiOnChange(of: store.editingAccountID) { _, owner in
            if owner != route.owner { picking = nil; legacyPick = nil }
        }
    }
    @State private var showExerciseLibrary = false
    @State private var librarySelection: [LibraryExercise] = []
    @State private var expandedMoveID: UUID?
    @State private var error: String?
    @State private var baseline: [String: DayLog] = [:]
    @State private var conflictDates: [String] = []
    @State private var confirmConflict = false
    @State private var saving = false
    /// v23：新建计划直接支持 3 套实体封面 + 自定义照片上传与实时联动预览
    @State private var coverStyle: BojiPlanCoverStyle197 = .riso
    @State private var coverPhoto: UIImage? = nil
    @FocusState private var titleFocused: Bool
    /// v18.2：保存半屏。
    @State private var showSaveSheet = false
    @State private var saveDetent: PresentationDetent = .medium

    private var coverPreviewDays: [BojiPlanDay197] {
        let actual = model.previewDays
        if actual.contains(where: { $0.family != nil }) { return actual }
        let pattern: [BojiPackFamily] = [.push, .pull, .legs, .push, .pull, .core, .legs]
        switch model.mode {
        case .weekdays:
            var seq = 0
            return (0..<7).map { wd in
                if model.weekdays.contains(wd) {
                    let fam = pattern[seq % pattern.count]
                    seq += 1
                    return BojiPlanDay197(family: fam, moves: 5)
                }
                return BojiPlanDay197(family: nil, moves: 0)
            }
        case .loop:
            let r = model.rhythm
            guard !r.isEmpty else { return Array(repeating: BojiPlanDay197(family: nil, moves: 0), count: 7) }
            var seq = 0
            return (0..<7).map { i in
                if r[i % r.count] {
                    let fam = pattern[seq % pattern.count]
                    seq += 1
                    return BojiPlanDay197(family: fam, moves: 5)
                }
                return BojiPlanDay197(family: nil, moves: 0)
            }
        }
    }

    private var packs: [ManualPlanTemplate] { store.syncedPlanTemplates().filter { BojiPlanPackEngine.isPack($0) } }
    private var trimmedTitle: String { model.title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var displayTitle: String { trimmedTitle.isEmpty ? model.defaultTitle : trimmedTitle }
    private var willSavePack: Bool { saveAsPack && model.canSaveAsPack }

    private var stepDone: [Bool] {
        [
            model.rhythm.contains(true),
            model.rhythm.contains(true) && model.emptyTemplates.isEmpty,
            applyToCalendar || willSavePack
        ]
    }

    private var hint: String? {
        if !model.rhythm.contains(true) { return "请先至少选择 1 个训练日" }
        if !model.emptyTemplates.isEmpty { return "还有 \(model.emptyTemplates.count) 个训练日未配置动作" }
        if !applyToCalendar && !willSavePack { return "请至少开启一种保存方式" }
        return nil
    }

    private var saveTitle: String {
        if applyToCalendar && willSavePack { return "保存并应用到日历" }
        if applyToCalendar { return "应用到训练日历" }
        return "存为我的计划包"
    }

    private func minutes(_ movements: [ManualPlanMovement]) -> Int {
        WorkoutDurationEstimate.minutes(movements: movements, defaultRest: UserDefaults.standard.object(forKey: "training.rest.seconds") as? Int ?? 60)
    }

    private func contextName(_ index: Int) -> String {
        guard model.mode == .weekdays else { return model.templateName(index) }
        let sorted = model.weekdays.sorted()
        guard sorted.indices.contains(index) else { return model.templateName(index) }
        let weekday = BojiPlanComposerModel196.weekdayNames[sorted[index]]
        let title = model.templates.indices.contains(index) ? model.templates[index].title.trimmingCharacters(in: .whitespaces) : ""
        return title.isEmpty ? weekday : weekday + "  " + title
    }

    var body: some View {
        ClubNavigationStack132 {
            VStack(spacing: 0) {
                // v18.2：一屏编辑——每周怎么练 + 每个训练日练什么；名字、目标、封面、开始日期在点「保存」后的半屏里填。
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 20) {
                        stepPlanView

                        if let error {
                            Text(error)
                                .font(.footnote)
                                .foregroundStyle(BojiSemantic.danger)
                                .padding(.horizontal, 4)
                        }
                    }
                    .padding(.horizontal, BojiDS3.Space.page)
                    .padding(.top, 12)
                    .padding(.bottom, 108)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle("新建计划")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { DismissButton() } }
            .safeAreaInset(edge: .bottom) { wizardBottomBar }
            .bojiFormSheet(isPresented: $showSaveSheet, detent: $saveDetent) { saveSheet }
            .packPush218($picking) { route in pickerPage(route) }
            .fullScreenCover(item: $legacyPick, onDismiss: { legacyBusy = false }) { route in
                NavigationStack {
                    pickerPage(route)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("取消") { legacyPick = nil }
                            }
                        }
                }
                .environmentObject(store)
                .environment(\.clubEmbeddedNavigation132, false)
                .environment(\.clubPushed132, false)
            }
            // v21 #12：点「添加动作」直接弹出动作库选择器，彻底消灭中间 WeeklyDayEditorView 套娃页！
            .fullScreenCover(isPresented: $showExerciseLibrary) {
                NavigationStack {
                    ExerciseLibraryView(
                        date: Date(),
                        selectionAction: { item in
                            BojiHaptics.light()
                            let idx = min(activeDayIndex, max(0, model.templates.count - 1))
                            let existingCount = model.templates.indices.contains(idx) ? model.templates[idx].movements.count : 0
                            if let pos = librarySelection.firstIndex(where: { $0.id == item.id }) {
                                librarySelection.remove(at: pos)
                            } else if librarySelection.count + existingCount < 30 {
                                librarySelection.append(item)
                            }
                        },
                        selectedIDs: Set(librarySelection.map(\.id)),
                        added: {}
                    )
                    .navigationTitle("为「\(contextName(min(activeDayIndex, max(0, model.templates.count - 1))))」选动作")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("取消") {
                                librarySelection = []
                                showExerciseLibrary = false
                            }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button(librarySelection.isEmpty ? "完成" : "添加 \(librarySelection.count) 个") {
                                commitPickedExercises()
                            }
                            .fontWeight(.semibold)
                            .disabled(librarySelection.isEmpty)
                        }
                    }
                }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                store.ensurePresetPlanPacks()
                // v18：目标默认跟着个人档案走（和 AI 生成计划同一个来源）。
                model.goal = Self.goalCode(fromProfile: store.state.profile.normalizedGoal)
                model.start = max(ClubDates.calendar.startOfDay(for: Date()), ClubDates.calendar.startOfDay(for: startDate))
                if let preset {
                    model.mode = .loop
                    model.applyPreset(preset, packs: packs)
                }
                model.syncTemplates()
            }
            .bojiOnChange(of: model.templateCount) { _, count in
                if activeDayIndex >= count { activeDayIndex = max(0, count - 1) }
            }
            .bojiOnChange(of: model.finished) { _, done in
                guard done else { return }
                if showSaveSheet {
                    // 先收起半屏，再关掉整页（两层同时关会有一层动画被吞掉）。
                    showSaveSheet = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        onSaved?()
                        dismiss()
                    }
                } else {
                    onSaved?()
                    dismiss()
                }
            }
        }
    }

    private var saveSheet: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    stepSaveView
                    if let error {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(BojiSemantic.danger)
                            .padding(.horizontal, 4)
                    }
                }
                .padding(.horizontal, BojiDS3.Space.page)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle("命名与保存")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        titleFocused = false
                        showSaveSheet = false
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                BojiBottomBar(title: saveTitle, enabled: !saving && (applyToCalendar || willSavePack)) {
                    attemptSave()
                }
            }
            .confirmationDialog("替换这些日期的未开始安排？", isPresented: $confirmConflict, titleVisibility: .visible) {
                Button("替换并保存", role: .destructive) { commit() }
                Button("返回修改", role: .cancel) {}
            } message: {
                Text(conflictDates.prefix(8).joined(separator: "、") + (conflictDates.count > 8 ? " 等 \(conflictDates.count) 天" : "") + "。已开始和已完成的训练会保留。")
            }
        }
    }

    /// 第 1 步还没完成的原因（nil = 可以去保存）。
    private var planStepProblem: String? {
        if !model.rhythm.contains(true) { return "先选至少 1 个训练日" }
        if !model.emptyTemplates.isEmpty { return "还有 \(model.emptyTemplates.count) 个训练日没配动作" }
        return nil
    }

    private func commitPickedExercises() {
        let idx = min(activeDayIndex, max(0, model.templates.count - 1))
        guard model.templates.indices.contains(idx) else {
            librarySelection = []
            showExerciseLibrary = false
            return
        }
        for item in librarySelection {
            let sets = item.customID.flatMap { id in store.customExercises.first(where: { $0.id == id })?.exercise().sets }
                ?? ExerciseMeasurement.initialSets(
                    name: item.displayName,
                    query: item.name,
                    recordingUnit: item.suggestedRecordingUnit,
                    trainingType: item.trainingTypeZH
                )
            let first = sets.first ?? TrainingSet()
            model.templates[idx].movements.append(
                ManualPlanMovement(
                    name: item.displayName,
                    muscle: item.muscleLabel,
                    query: item.customID == nil ? item.name : nil,
                    libraryID: item.customID == nil ? item.id : nil,
                    customID: item.customID,
                    unit: first.durationSeconds == nil ? "次" : "秒",
                    count: sets.count,
                    weight: first.weight,
                    reps: first.reps,
                    seconds: first.durationSeconds ?? 30
                )
            )
        }
        model.templates[idx].placeholder = nil
        librarySelection = []
        showExerciseLibrary = false
        BojiHaptics.success()
    }

    private var hairline: Color { Color(uiColor: .separator) }
    private var hairlineH: CGFloat { 1 / UIScreen.main.scale }

    // MARK: 1. 节奏（原生分组表单风格）

    // MARK: v18 新建计划：两步（① 安排训练：节奏 + 每天练什么 → ② 命名与保存：封面 / 名字 / 目标 / 开始日期）
    //
    // 原来第 1 步先让人挑封面、起名字，真正要决定的「每周练几天」反而被压在页面最底下、被底栏挡住；
    // 第 2 步一次只能看一天；第 3 步「日程预览」又单独占一屏。现在先决定练什么，最后再给它起名字、选封面。

    static let goalOptions: [(code: String, label: String)] = [
        ("增肌", "增肌塑形"), ("减脂", "减脂瘦身"), ("塑形", "紧致线条"), ("力量", "提升力量"), ("综合", "养成运动习惯")
    ]

    static func goalLabel(_ code: String) -> String {
        goalOptions.first { $0.code == code }?.label ?? code
    }

    /// 个人档案里的目标（AI 向导那套说法）→ 计划用的短值。
    static func goalCode(fromProfile goal: String) -> String {
        goalOptions.first { $0.label == goal }?.code ?? "增肌"
    }

    // MARK: v18.4 新建计划：一块「一周看板」+ 一张「当天工作台」
    //
    // v18.2 的主屏是「节奏卡（分段 + 星期圆点 / 步进器 + D1 条）」再接一串可展开的训练日卡片，
    // 同一件事（哪天练、练什么）拆成上下两块、样式四五种，越往下越乱。现在：
    //   · 看板：一周 7 格（或一轮 D1…Dn）。格子本身就是开关和目录——休息格点一下变训练日，训练格点一下进它的工作台；
    //     配好的格子按部位上色（推 / 拉 / 腿 / 核心 / 有氧，和训练包封面同一套颜色），一眼看出这周练得均不均。
    //   · 工作台：只摊开当前这一天。名字直接在标题上改；动作一行一个，点「组 × 次」就地调；空的时候给「选训练包 / 挑动作 / 照搬某天」三条路。
    //   · 底栏：还差几天一目了然，配齐了才是「下一步」。

    private var stepPlanView: some View {
        VStack(alignment: .leading, spacing: 0) {
            weekBoard
            dayStudio
                .padding(.top, 2)
        }
    }

    private var stepSaveView: some View {
        VStack(alignment: .leading, spacing: 24) {
            basicInfoSection
            stepScheduleAndSaveView
        }
    }

    private var basicInfoSection: some View {
        VStack(alignment: .leading, spacing: 20) {
            // 封面在最上面，名字紧跟着——封面上的字就是名字，改了立刻看得到。
            BojiPlanCoverStudioCard197(
                title: displayTitle,
                subtitle: "\(Self.goalLabel(model.goal))  \(model.rhythmLabel)",
                weeks: model.weeks,
                days: coverPreviewDays,
                seed: model.coverSeed,
                coverStyle: $coverStyle,
                coverPhoto: $coverPhoto,
                compactPreview: false
            )

            VStack(alignment: .leading, spacing: 10) {
                BojiSectionLabel(title: "名字")
                HStack(spacing: 8) {
                    TextField(
                        "",
                        text: $model.title,
                        prompt: Text(model.defaultTitle).foregroundColor(BojiColor.textTertiary)
                    )
                    .focused($titleFocused)
                    .submitLabel(.done)
                    .onSubmit { titleFocused = false }
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(BojiColor.textPrimary)
                    if !model.title.isEmpty {
                        Button {
                            BojiHaptics.tick()
                            model.title = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 17))
                                .foregroundStyle(BojiColor.textTertiary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("清空名字")
                    }
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 54)
                .bojiDS3Card(radius: BojiDS3.Radius.media)
                Text("不填就叫「\(model.defaultTitle)」")
                    .font(.system(size: 12))
                    .foregroundStyle(BojiColor.textTertiary)
                    .padding(.horizontal, 4)
            }

            // v18：目标和 AI 生成计划用同一套 5 个说法；存下来的仍是计划广场认识的短值（增肌 / 减脂 / 塑形 / 力量 / 综合）。
            VStack(alignment: .leading, spacing: 10) {
                BojiSectionLabel(title: "目标")
                FlowWrapLayout196(spacing: 8) {
                    ForEach(Self.goalOptions, id: \.code) { option in
                        let on = model.goal == option.code
                        Button {
                            titleFocused = false
                            BojiHaptics.selection()
                            model.goal = option.code
                        } label: {
                            Text(option.label)
                                .font(.system(size: 15, weight: on ? .semibold : .regular))
                                .foregroundStyle(on ? BojiColor.invertedInk : BojiColor.textPrimary)
                                .padding(.horizontal, 14)
                                .frame(height: 38)
                                .background(on ? BojiColor.textPrimary : BojiColor.cardSurface, in: Capsule())
                                .overlay(Capsule().strokeBorder(on ? Color.clear : BojiColor.outline, lineWidth: 1))
                        }
                        .buttonStyle(.bojiTap)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
        }
    }

    // MARK: 一周看板

    /// 看板上的一格。templateIndex == nil = 休息。
    private struct BoardCell: Identifiable {
        let id: Int
        let label: String
        let weekday: Int?
        let templateIndex: Int?
    }

    private var boardCells: [BoardCell] {
        switch model.mode {
        case .weekdays:
            let sorted = model.weekdays.sorted()
            return (0..<7).map { wd in
                BoardCell(id: wd, label: String(BojiPlanComposerModel196.weekdayNames[wd].suffix(1)), weekday: wd,
                          templateIndex: sorted.firstIndex(of: wd))
            }
        case .loop:
            return model.sequence.enumerated().map { offset, slot in
                switch slot {
                case .rest: return BoardCell(id: offset, label: "D\(offset + 1)", weekday: nil, templateIndex: nil)
                case .train(let index): return BoardCell(id: offset, label: "D\(offset + 1)", weekday: nil, templateIndex: index)
                }
            }
        }
    }

    private var configuredCount: Int { max(0, model.templateCount - model.emptyTemplates.count) }

    private var boardHeadline: String {
        switch model.mode {
        case .weekdays: return "每周 \(model.weekdays.count) 练"
        case .loop: return "练 \(model.loopTrainCount) 休 \(model.loopRestCount)"
        }
    }

    private var boardSubline: String {
        if model.emptyTemplates.isEmpty { return "\(model.templateCount) 个训练日都安排好了" }
        if configuredCount == 0 { return model.mode == .weekdays ? "点格子选哪天练，再给每天配动作" : "点 A、B、C 给每个训练日配动作" }
        return "已安排 \(configuredCount) / \(model.templateCount) 个训练日"
    }

    private var weekBoard: some View {
        let cells = boardCells
        let active = min(activeDayIndex, max(0, model.templateCount - 1))
        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(boardHeadline)
                        .font(.system(size: 28, weight: .bold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .contentTransition(.numericText())
                    Text(boardSubline)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(model.emptyTemplates.isEmpty ? BojiSemantic.success : BojiColor.textSecondary)
                        .contentTransition(.opacity)
                }
                Spacer(minLength: 8)
                modeSwitch
            }

            HStack(alignment: .top, spacing: cells.count > 7 ? 4 : 6) {
                ForEach(cells) { cell in
                    boardTile(cell, active: cell.templateIndex == active)
                }
            }

            if model.mode == .loop {
                loopControls
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(18)
        .bojiDS3Card()
        .animation(BojiDS3.Motion.quick(reduceMotion), value: model.rhythm)
        .animation(BojiDS3.Motion.quick(reduceMotion), value: activeDayIndex)
    }

    /// 「按星期 / 练几休几」：一个小胶囊开关，不再占一整行分段控件。
    private var modeSwitch: some View {
        HStack(spacing: 0) {
            ForEach(BojiPlanComposerModel196.Mode.allCases) { mode in
                let on = model.mode == mode
                Button {
                    guard !on else { return }
                    BojiHaptics.selection()
                    titleFocused = false
                    withAnimation(BojiDS3.Motion.quick(reduceMotion)) {
                        model.mode = mode
                        if mode == .loop, model.loopRestCount == 0 {
                            model.setTrainRest(train: max(1, min(6, model.loopTrainCount)), rest: 1)
                        } else {
                            model.syncTemplates()
                        }
                        activeDayIndex = 0
                    }
                } label: {
                    Image(systemName: mode.symbol)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(on ? BojiColor.invertedInk : BojiColor.textSecondary)
                        .frame(width: 40, height: 32)
                        .background {
                            if on { Capsule().fill(BojiColor.textPrimary) }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(mode.title)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Color.primary.opacity(0.06), in: Capsule())
    }

    private func dayFamily(_ templateIndex: Int) -> BojiPackFamily? {
        guard model.templates.indices.contains(templateIndex), !model.templates[templateIndex].movements.isEmpty else { return nil }
        return BojiPlanComposerModel196.family(of: model.templates[templateIndex].movements)
    }

    private func boardTile(_ cell: BoardCell, active: Bool) -> some View {
        let index = cell.templateIndex
        let family = index.flatMap { dayFamily($0) }
        let tone = family.map { BojiTypeCoverTone.tone(for: $0) }
        let moves = index.flatMap { model.templates.indices.contains($0) ? model.templates[$0].movements.count : nil } ?? 0
        let tileShape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return VStack(spacing: 6) {
            Text(cell.label)
                .font(.system(size: 12, weight: active ? .bold : .semibold).monospacedDigit())
                .foregroundStyle(active ? BojiColor.textPrimary : BojiColor.textTertiary)
            Button {
                tapTile(cell)
            } label: {
                ZStack {
                    if let tone {
                        tileShape.fill(tone.ground)
                        VStack(spacing: 3) {
                            Text(family?.glyph197 ?? "练")
                                .font(.system(size: 19, weight: .heavy))
                                .foregroundStyle(tone.ink)
                            Text("\(moves)")
                                .font(.system(size: 11, weight: .bold).monospacedDigit())
                                .foregroundStyle(tone.muted)
                        }
                    } else if index != nil {
                        tileShape.fill(Color.primary.opacity(0.05))
                        tileShape.strokeBorder(BojiColor.textTertiary.opacity(0.55), style: StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
                        Image(systemName: "plus")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(BojiColor.textSecondary)
                    } else {
                        tileShape.strokeBorder(BojiColor.outline, lineWidth: 1)
                        Text("休")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(BojiColor.textTertiary)
                    }
                }
                .frame(height: 84)
                .overlay {
                    if active {
                        RoundedRectangle(cornerRadius: 17, style: .continuous)
                            .strokeBorder(BojiColor.textPrimary, lineWidth: 2)
                            .padding(-3)
                    }
                }
                .contentShape(tileShape)
            }
            .buttonStyle(.bojiTap)
            .contextMenu {
                if let weekday = cell.weekday {
                    if index == nil {
                        Button("设为训练日", systemImage: "plus") { tapTile(cell) }
                    } else if model.weekdays.count > 1 {
                        Button("改成休息日", systemImage: "moon.zzz") { setRest(weekday) }
                    }
                }
            }
            .accessibilityLabel(tileAccessibility(cell, family: family, moves: moves))
            .accessibilityHint(index == nil ? (cell.weekday == nil ? "" : "轻点设为训练日") : "轻点编辑这一天")
            // 指向下方工作台的小三角
            B183PointerTriangle()
                .fill(BojiColor.textPrimary)
                .frame(width: 10, height: 6)
                .opacity(active ? 1 : 0)
        }
        .frame(maxWidth: .infinity)
    }

    private func tileAccessibility(_ cell: BoardCell, family: BojiPackFamily?, moves: Int) -> String {
        let name = cell.weekday.map { BojiPlanComposerModel196.weekdayNames[$0] } ?? cell.label
        guard let index = cell.templateIndex else { return name + "，休息" }
        if family == nil { return name + "，" + model.templateName(index) + "，还没配动作" }
        return name + "，" + model.templateName(index) + "，\(moves) 个动作"
    }

    private func tapTile(_ cell: BoardCell) {
        titleFocused = false
        if let index = cell.templateIndex {
            guard index != activeDayIndex else { return }
            BojiHaptics.selection()
            withAnimation(BojiDS3.Motion.quick(reduceMotion)) {
                activeDayIndex = index
                expandedMoveID = nil
            }
        } else if let weekday = cell.weekday {
            BojiHaptics.latch()
            withAnimation(BojiDS3.Motion.quick(reduceMotion)) {
                model.toggleWeekday(weekday)
                activeDayIndex = model.weekdays.sorted().firstIndex(of: weekday) ?? 0
                expandedMoveID = nil
            }
        }
    }

    private func setRest(_ weekday: Int) {
        guard model.weekdays.contains(weekday), model.weekdays.count > 1 else { return }
        BojiHaptics.tick()
        withAnimation(BojiDS3.Motion.quick(reduceMotion)) {
            model.toggleWeekday(weekday)
            activeDayIndex = min(activeDayIndex, max(0, model.templateCount - 1))
            expandedMoveID = nil
        }
    }

    /// 练几休几：两颗步进胶囊 + 常用组合。
    private var loopControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                capsuleStepper("连练", value: model.loopTrainCount, range: 1...6) { next in
                    model.setTrainRest(train: next, rest: max(1, model.loopRestCount))
                }
                capsuleStepper("再休", value: max(1, model.loopRestCount), range: 1...3) { next in
                    model.setTrainRest(train: max(1, model.loopTrainCount), rest: next)
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach([(2, 1), (3, 1), (4, 1), (5, 2), (1, 1)], id: \.0) { pair in
                        let on = model.loopTrainCount == pair.0 && model.loopRestCount == pair.1
                        Button {
                            guard !on else { return }
                            BojiHaptics.selection()
                            withAnimation(BojiDS3.Motion.quick(reduceMotion)) {
                                model.setTrainRest(train: pair.0, rest: pair.1)
                                activeDayIndex = min(activeDayIndex, max(0, model.templateCount - 1))
                            }
                        } label: {
                            Text("练\(pair.0)休\(pair.1)")
                                .font(.system(size: 13, weight: on ? .semibold : .medium))
                                .foregroundStyle(on ? BojiColor.textPrimary : BojiColor.textSecondary)
                                .padding(.horizontal, 12)
                                .frame(height: 30)
                                .background(on ? Color.primary.opacity(0.10) : Color.clear, in: Capsule())
                                .overlay(Capsule().strokeBorder(BojiColor.outline, lineWidth: on ? 0 : 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func capsuleStepper(_ title: String, value: Int, range: ClosedRange<Int>, apply: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 0) {
            Button {
                guard value > range.lowerBound else { return }
                BojiHaptics.tick()
                withAnimation(BojiDS3.Motion.quick(reduceMotion)) {
                    apply(value - 1)
                    activeDayIndex = min(activeDayIndex, max(0, model.templateCount - 1))
                }
            } label: {
                Image(systemName: "minus").font(.system(size: 13, weight: .bold)).frame(width: 36, height: 38)
            }
            .buttonStyle(.plain)
            .disabled(value <= range.lowerBound)
            .accessibilityLabel(title + "减一天")
            VStack(spacing: 0) {
                Text(title).font(.system(size: 10, weight: .semibold)).foregroundStyle(BojiColor.textTertiary)
                Text("\(value) 天").font(.system(size: 15, weight: .bold).monospacedDigit()).foregroundStyle(BojiColor.textPrimary)
                    .contentTransition(.numericText())
            }
            .frame(maxWidth: .infinity)
            Button {
                guard value < range.upperBound else { return }
                BojiHaptics.tick()
                withAnimation(BojiDS3.Motion.quick(reduceMotion)) { apply(value + 1) }
            } label: {
                Image(systemName: "plus").font(.system(size: 13, weight: .bold)).frame(width: 36, height: 38)
            }
            .buttonStyle(.plain)
            .disabled(value >= range.upperBound)
            .accessibilityLabel(title + "加一天")
        }
        .foregroundStyle(BojiColor.textPrimary)
        .background(Color.primary.opacity(0.05), in: Capsule())
    }

    // MARK: 当天工作台

    private func daySummary(_ day: ManualPlanDay) -> String {
        guard !day.movements.isEmpty else { return "还没配动作" }
        let sets = day.movements.reduce(0) { $0 + max(1, $1.count) }
        return "\(day.movements.count) 个动作  \(sets) 组  约 \(minutes(day.movements)) 分钟"
    }

    private var dayStudio: some View {
        let count = max(1, model.templateCount)
        let idx = min(activeDayIndex, count - 1)
        let day = model.templates.indices.contains(idx) ? model.templates[idx] : ManualPlanDay()
        let family = dayFamily(idx)
        let tone = family.map { BojiTypeCoverTone.tone(for: $0) }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(tone?.ground ?? Color.primary.opacity(0.06))
                    Text(family?.glyph197 ?? String(model.templateName(idx).prefix(1)))
                        .font(.system(size: 18, weight: .heavy))
                        .foregroundStyle(tone?.ink ?? BojiColor.textSecondary)
                }
                .frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 1) {
                    Text(studioKicker(idx, count: count))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(BojiColor.textTertiary)
                    if model.templates.indices.contains(idx) {
                        TextField("", text: $model.templates[idx].title,
                                  prompt: Text(model.mode == .weekdays ? "起个名字，如「推胸与肩」" : model.templateName(idx)).foregroundColor(BojiColor.textTertiary))
                            .font(.system(size: 19, weight: .bold))
                            .foregroundStyle(BojiColor.textPrimary)
                            .submitLabel(.done)
                    }
                }
                Spacer(minLength: 4)
                studioMenu(idx, day: day)
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)

            Text(daySummary(day))
                .font(.system(size: 13, weight: .medium).monospacedDigit())
                .foregroundStyle(day.movements.isEmpty ? BojiColor.textTertiary : BojiColor.textSecondary)
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 14)

            Rectangle().fill(hairline).frame(height: hairlineH)

            if day.movements.isEmpty {
                emptyDay(idx)
                    .padding(16)
            } else {
                movementList(idx)
                Rectangle().fill(hairline).frame(height: hairlineH)
                HStack(spacing: 10) {
                    Button {
                        BojiHaptics.tick()
                        librarySelection = []
                        showExerciseLibrary = true
                    } label: {
                        Label("加动作", systemImage: "plus")
                    }
                    .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .regular, fillsWidth: true))
                    Button {
                        BojiHaptics.tick()
                        openPicker(idx)
                    } label: {
                        Label("换训练包", systemImage: "square.stack")
                    }
                    .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .regular, fillsWidth: true))
                }
                .clubGlassGroup(spacing: 10)
                .padding(16)
            }
        }
        .bojiDS3Card()
        .id("studio-\(idx)")
        .transition(.opacity)
    }

    private func studioKicker(_ idx: Int, count: Int) -> String {
        switch model.mode {
        case .weekdays:
            let sorted = model.weekdays.sorted()
            let name = sorted.indices.contains(idx) ? BojiPlanComposerModel196.weekdayNames[sorted[idx]] : "训练日"
            return "\(name)  第 \(idx + 1)/\(count) 个训练日"
        case .loop:
            let letter = BojiPlanComposerModel196.letters.indices.contains(idx) ? BojiPlanComposerModel196.letters[idx] : "\(idx + 1)"
            return "训练日 \(letter)  \(idx + 1)/\(count)"
        }
    }

    /// 其它已经配好的训练日（照搬用）。
    private func otherConfigured(_ idx: Int) -> [Int] {
        (0..<model.templateCount).filter { $0 != idx && model.templates.indices.contains($0) && !model.templates[$0].movements.isEmpty }
    }

    private func copyDay(from source: Int, to target: Int) {
        guard model.templates.indices.contains(source), model.templates.indices.contains(target) else { return }
        var copy = model.templates[source]
        copy.movements = copy.movements.map { movement in
            var fresh = movement
            fresh.id = UUID()
            return fresh
        }
        let keepTitle = model.templates[target].title.trimmingCharacters(in: .whitespaces)
        if !keepTitle.isEmpty { copy.title = keepTitle }
        copy.placeholder = nil
        BojiHaptics.success()
        withAnimation(BojiDS3.Motion.quick(reduceMotion)) { model.templates[target] = copy }
    }

    private func studioMenu(_ idx: Int, day: ManualPlanDay) -> some View {
        Menu {
            if model.mode == .weekdays, model.weekdays.count > 1 {
                let sorted = model.weekdays.sorted()
                if sorted.indices.contains(idx) {
                    Button("改成休息日", systemImage: "moon.zzz") { setRest(sorted[idx]) }
                }
            }
            let others = otherConfigured(idx)
            if !others.isEmpty {
                Menu {
                    ForEach(others, id: \.self) { other in
                        Button(contextName(other)) { copyDay(from: other, to: idx) }
                    }
                } label: {
                    Label("照搬另一天", systemImage: "doc.on.doc")
                }
            }
            if !day.movements.isEmpty {
                Button("清空动作", systemImage: "trash", role: .destructive) {
                    BojiHaptics.tick()
                    withAnimation(BojiDS3.Motion.quick(reduceMotion)) {
                        if model.templates.indices.contains(idx) { model.templates[idx].movements = [] }
                    }
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(BojiColor.textSecondary)
                .frame(width: 36, height: 36)
                .background(Color.primary.opacity(0.06), in: Circle())
        }
        .accessibilityLabel("这一天的更多操作")
    }

    private func emptyDay(_ idx: Int) -> some View {
        let others = otherConfigured(idx)
        return VStack(alignment: .leading, spacing: 14) {
            Text("这一天还空着")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(BojiColor.textPrimary)
            Text("选一个训练包最快；想自己排，就从动作库挑。")
                .font(.system(size: 13))
                .foregroundStyle(BojiColor.textSecondary)
            HStack(spacing: 10) {
                Button {
                    BojiHaptics.tick()
                    openPicker(idx)
                } label: {
                    Label("选训练包", systemImage: "square.stack.fill")
                }
                .accessibilityIdentifier("workbench-select-pack")
                .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .regular, fillsWidth: true))
                Button {
                    BojiHaptics.tick()
                    librarySelection = []
                    showExerciseLibrary = true
                } label: {
                    Label("挑动作", systemImage: "plus")
                }
                .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .regular, fillsWidth: true))
            }
            .clubGlassGroup(spacing: 10)
            if !others.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("或者照搬")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(BojiColor.textTertiary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(others, id: \.self) { other in
                                let fam = dayFamily(other)
                                let tone = fam.map { BojiTypeCoverTone.tone(for: $0) }
                                Button {
                                    copyDay(from: other, to: idx)
                                } label: {
                                    HStack(spacing: 6) {
                                        Text(fam?.glyph197 ?? "练")
                                            .font(.system(size: 11, weight: .heavy))
                                            .foregroundStyle(tone?.ink ?? BojiColor.textPrimary)
                                            .frame(width: 20, height: 20)
                                            .background(tone?.ground ?? Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                        Text(contextName(other))
                                            .font(.system(size: 13, weight: .medium))
                                            .foregroundStyle(BojiColor.textPrimary)
                                            .lineLimit(1)
                                    }
                                    .padding(.leading, 6)
                                    .padding(.trailing, 12)
                                    .frame(height: 32)
                                    .background(Color.primary.opacity(0.05), in: Capsule())
                                }
                                .buttonStyle(.bojiTap)
                            }
                        }
                    }
                }
            }
        }
    }

    private func movementList(_ currentIdx: Int) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(model.templates[currentIdx].movements.enumerated()), id: \.element.id) { mIdx, move in
                let isExpanded = expandedMoveID == move.id
                VStack(spacing: 10) {
                    HStack(spacing: 12) {
                        Text("\(mIdx + 1)")
                            .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(BojiColor.textTertiary)
                            .frame(width: 20, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(move.name)
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(BojiColor.textPrimary)
                                .lineLimit(1)
                            if !move.muscle.isEmpty {
                                Text(move.muscle)
                                    .font(.system(size: 12))
                                    .foregroundStyle(BojiColor.textTertiary)
                            }
                        }
                        Spacer(minLength: 6)
                        Button {
                            BojiHaptics.selection()
                            withAnimation(BojiDS3.Motion.quick(reduceMotion)) {
                                expandedMoveID = isExpanded ? nil : move.id
                            }
                        } label: {
                            Text("\(max(1, move.count)) × \(move.unit == "秒" ? "\(move.seconds)s" : "\(move.reps)")")
                                .font(.system(size: 14, weight: .semibold).monospacedDigit())
                                .foregroundStyle(isExpanded ? BojiColor.invertedInk : BojiColor.textPrimary)
                                .padding(.horizontal, 11)
                                .frame(height: 30)
                                .background(isExpanded ? BojiColor.textPrimary : Color.primary.opacity(0.06), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(max(1, move.count)) 组，每组 " + (move.unit == "秒" ? "\(move.seconds) 秒" : "\(move.reps) 次"))
                        .accessibilityHint("轻点调整组数和次数")
                    }
                    if isExpanded {
                        moveEditor(currentIdx, move: move)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                if mIdx < model.templates[currentIdx].movements.count - 1 {
                    Rectangle().fill(hairline).frame(height: hairlineH).padding(.leading, 48)
                }
            }
        }
    }

    private func moveBinding(_ dayIdx: Int, _ id: UUID, _ keyPath: WritableKeyPath<ManualPlanMovement, Int>, fallback: Int) -> Binding<Int> {
        Binding<Int>(
            get: {
                guard model.templates.indices.contains(dayIdx) else { return fallback }
                return model.templates[dayIdx].movements.first(where: { $0.id == id })?[keyPath: keyPath] ?? fallback
            },
            set: { newValue in
                guard model.templates.indices.contains(dayIdx),
                      let index = model.templates[dayIdx].movements.firstIndex(where: { $0.id == id }) else { return }
                model.templates[dayIdx].movements[index][keyPath: keyPath] = newValue
            }
        )
    }

    private func moveEditor(_ dayIdx: Int, move: ManualPlanMovement) -> some View {
        let liveIndex = model.templates[dayIdx].movements.firstIndex(where: { $0.id == move.id }) ?? 0
        let total = model.templates[dayIdx].movements.count
        return VStack(spacing: 10) {
            HStack(spacing: 10) {
                miniStepper("组", value: moveBinding(dayIdx, move.id, \.count, fallback: move.count), range: 1...12, step: 1, unit: "组")
                if move.unit == "秒" {
                    miniStepper("每组", value: moveBinding(dayIdx, move.id, \.seconds, fallback: move.seconds), range: 10...300, step: 5, unit: "秒")
                } else {
                    miniStepper("每组", value: moveBinding(dayIdx, move.id, \.reps, fallback: move.reps), range: 1...50, step: 1, unit: "次")
                }
            }
            HStack(spacing: 8) {
                Button {
                    BojiHaptics.tick()
                    withAnimation(BojiDS3.Motion.quick(reduceMotion)) {
                        if let index = model.templates[dayIdx].movements.firstIndex(where: { $0.id == move.id }), index > 0 {
                            model.templates[dayIdx].movements.swapAt(index, index - 1)
                        }
                    }
                } label: {
                    Label("上移", systemImage: "arrow.up")
                }
                .disabled(liveIndex == 0)
                Button {
                    BojiHaptics.tick()
                    withAnimation(BojiDS3.Motion.quick(reduceMotion)) {
                        if let index = model.templates[dayIdx].movements.firstIndex(where: { $0.id == move.id }), index < model.templates[dayIdx].movements.count - 1 {
                            model.templates[dayIdx].movements.swapAt(index, index + 1)
                        }
                    }
                } label: {
                    Label("下移", systemImage: "arrow.down")
                }
                .disabled(liveIndex >= total - 1)
                Spacer(minLength: 4)
                Button(role: .destructive) {
                    BojiHaptics.tick()
                    withAnimation(BojiDS3.Motion.quick(reduceMotion)) {
                        expandedMoveID = nil
                        model.templates[dayIdx].movements.removeAll { $0.id == move.id }
                    }
                } label: {
                    Label("移除", systemImage: "trash")
                }
                .foregroundStyle(BojiSemantic.danger)
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(BojiColor.textSecondary)
            .buttonStyle(.bojiTap)
        }
        .padding(12)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: BojiDS3.Radius.row, style: .continuous))
    }

    private func miniStepper(_ title: String, value: Binding<Int>, range: ClosedRange<Int>, step: Int, unit: String) -> some View {
        HStack(spacing: 0) {
            Button {
                let next = max(range.lowerBound, value.wrappedValue - step)
                guard next != value.wrappedValue else { return }
                BojiHaptics.tick()
                value.wrappedValue = next
            } label: {
                Image(systemName: "minus").font(.system(size: 12, weight: .bold)).frame(width: 34, height: 40)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title + "减少")
            VStack(spacing: 0) {
                Text(title).font(.system(size: 10, weight: .semibold)).foregroundStyle(BojiColor.textTertiary)
                Text("\(value.wrappedValue) \(unit)")
                    .font(.system(size: 15, weight: .bold).monospacedDigit())
                    .foregroundStyle(BojiColor.textPrimary)
                    .contentTransition(.numericText())
            }
            .frame(maxWidth: .infinity)
            Button {
                let next = min(range.upperBound, value.wrappedValue + step)
                guard next != value.wrappedValue else { return }
                BojiHaptics.tick()
                value.wrappedValue = next
            } label: {
                Image(systemName: "plus").font(.system(size: 12, weight: .bold)).frame(width: 34, height: 40)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title + "增加")
        }
        .foregroundStyle(BojiColor.textPrimary)
        .background(BojiColor.cardSurface, in: Capsule())
    }

    // MARK: 3. 排期、默认日历预览与保存

    private var stepScheduleAndSaveView: some View {
        let fullSchedule = model.schedule()
        let previewSlice = Array(fullSchedule.prefix(28))
        let totalSessions = fullSchedule.filter { !$0.movements.isEmpty }.count
        let endDate = ClubDates.calendar.date(byAdding: .day, value: max(0, fullSchedule.count - 1), to: model.start) ?? model.start
        let rangeSubtitle = "\(ClubDates.label(model.start, format: "M月d日")) – \(ClubDates.label(endDate, format: "M月d日"))  共 \(totalSessions) 练"

        return VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 10) {
                BojiSectionLabel(title: "时间与周期")
                BojiCard(padding: BojiDS3.Space.card) {
                    VStack(spacing: 12) {
                        HStack {
                            Text("开始日期")
                                .font(.body)
                                .foregroundStyle(BojiColor.textPrimary)
                            Spacer()
                            BojiPlanDayField(
                                title: ClubDates.label(model.start, format: "yyyy年M月d日"),
                                date: $model.start,
                                earliest: ClubDates.calendar.startOfDay(for: Date())
                            )
                        }

                        Rectangle().fill(hairline).frame(height: hairlineH)

                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("计划周期")
                                    .font(.body)
                                    .foregroundStyle(BojiColor.textPrimary)
                                Spacer()
                                Text("\(model.weeks) 周")
                                    .font(.subheadline.monospacedDigit())
                                    .foregroundStyle(BojiColor.textSecondary)
                            }
                            BojiPlanChoiceBar(
                                selection: $model.weeks,
                                options: BojiPlanText190.weekOptions.map { ($0, "\($0) 周") }
                            )
                        }

                        if model.mode == .weekdays {
                            Rectangle().fill(hairline).frame(height: hairlineH)
                            Toggle("到期自动续排", isOn: $model.repeats)
                                .tint(BojiColor.inkPrimary)
                        }
                    }
                }
            }

            // v21 #12：保存前默认直接展开的日历式「日程预览」，清晰易懂不折叠
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    BojiSectionLabel(title: "日程预览")
                    Spacer()
                    Text(rangeSubtitle)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(BojiColor.textSecondary)
                        .padding(.trailing, 4)
                }

                BojiCard(padding: BojiDS3.Space.card) {
                    VStack(alignment: .leading, spacing: 10) {
                        BojiComposerCalendar196(start: model.start, schedule: previewSlice)
                        if fullSchedule.count > 28 {
                            Text("展示前 4 周排课效果，保存后完整写入全部 \(model.weeks) 周。")
                                .font(.caption)
                                .foregroundStyle(BojiColor.textTertiary)
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                BojiSectionLabel(title: "保存方式")
                BojiCard(padding: BojiDS3.Space.card) {
                    VStack(spacing: 12) {
                        Toggle("应用到训练日历", isOn: $applyToCalendar)
                            .tint(BojiColor.inkPrimary)

                        Rectangle().fill(hairline).frame(height: hairlineH)

                        VStack(alignment: .leading, spacing: 4) {
                            Toggle("同时存为计划包", isOn: Binding(get: { willSavePack }, set: { saveAsPack = $0 }))
                                .tint(BojiColor.inkPrimary)
                                .disabled(!model.canSaveAsPack)
                            if !model.canSaveAsPack {
                                Text("请先为所有训练日配置动作，即可同时存为可复用的计划包。")
                                    .font(.caption)
                                    .foregroundStyle(BojiColor.textTertiary)
                            }
                        }
                    }
                }
            }
        }
    }

    private func slotLabel(_ slot: BojiPlanComposerModel196.Slot) -> String {
        switch slot {
        case .rest: return "休"
        case .train(let index): return String(model.templateName(index).prefix(2))
        }
    }

    // MARK: 固定底栏（统一使用 BojiBottomBar）

    /// v18.4：底栏左边是「还差几天」的进度格，右边主按钮：没配齐时是「配下一天」（直接跳到下一个空着的训练日），配齐了是「命名并保存」。
    private var wizardBottomBar: some View {
        let total = max(1, model.templateCount)
        let empty = Set(model.emptyTemplates)
        let ready = planStepProblem == nil
        return HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 7) {
                Text(ready ? "都安排好了" : "还差 \(empty.count) 个训练日")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(ready ? BojiSemantic.success : BojiColor.textSecondary)
                    .contentTransition(.numericText())
                HStack(spacing: 3) {
                    ForEach(0..<total, id: \.self) { i in
                        Capsule()
                            .fill(empty.contains(i) ? Color.primary.opacity(0.12) : BojiColor.textPrimary)
                            .frame(width: total > 5 ? 10 : 16, height: 4)
                    }
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            Button {
                titleFocused = false
                if let problem = planStepProblem {
                    if let firstEmpty = model.emptyTemplates.first(where: { $0 != activeDayIndex }) ?? model.emptyTemplates.first, model.rhythm.contains(true) {
                        BojiHaptics.selection()
                        withAnimation(BojiDS3.Motion.quick(reduceMotion)) {
                            activeDayIndex = firstEmpty
                            expandedMoveID = nil
                        }
                    } else {
                        BojiHaptics.warning()
                        BojiToastCenter.shared.show(problem, kind: .warning, edge: .top)
                    }
                    return
                }
                BojiHaptics.light()
                error = nil
                saveDetent = .large
                showSaveSheet = true
            } label: {
                HStack(spacing: 6) {
                    Text(ready ? "命名并保存" : "配下一天")
                    Image(systemName: "arrow.right")
                }
                .padding(.horizontal, 8)
            }
            .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .large))
            .disabled(saving)
        }
        .padding(.horizontal, BojiDS3.Space.page)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .background {
            Rectangle().fill(.bar)
                .overlay(alignment: .top) { Rectangle().fill(BojiColor.listDivider).frame(height: 0.5) }
                .ignoresSafeArea(edges: .bottom)
        }
        .animation(.snappy(duration: 0.25), value: ready)
    }

    private func attemptSave() {
        titleFocused = false
        error = nil
        if let hint {
            BojiHaptics.warning()
            if !model.rhythm.contains(true) {
                showSaveSheet = false
            } else if !model.emptyTemplates.isEmpty {
                if let firstEmpty = model.emptyTemplates.first { activeDayIndex = firstEmpty }
                showSaveSheet = false
            }
            BojiToastCenter.shared.show(hint, kind: .warning, edge: .top)
            return
        }
        guard !saving else { return }
        if applyToCalendar {
            let snapshot = Dictionary(uniqueKeysWithValues: model.calendarKeys().map { ($0, store.state.days[$0] ?? DayLog()) })
            baseline = snapshot
            conflictDates = snapshot.keys.filter { key in
                let day = snapshot[key] ?? DayLog()
                return (!day.exercises.isEmpty || day.planCycle != nil) && !PlanAdoptionRules.isProtected(day)
            }.sorted()
            if !conflictDates.isEmpty {
                confirmConflict = true
                return
            }
        }
        commit()
    }

    private func commit() {
        guard !saving else { return }
        saving = true
        let title = displayTitle
        if applyToCalendar {
            // BUILD216 #4：当用户确认覆盖已有日历安排时，先将冲突的旧活跃计划规范结束，避免两份计划在日历中重叠并存。
            var effectiveBaseline = baseline
            if !conflictDates.isEmpty {
                store.endOtherPlans195(except: "")
                effectiveBaseline = Dictionary(uniqueKeysWithValues: model.calendarKeys().map { ($0, store.state.days[$0] ?? DayLog()) })
            }
            if let problem = model.commitToCalendar(title: title, store: store, baseline: effectiveBaseline) {
                error = problem
                saving = false
                return
            }
        }
        var savedPack = false
        if willSavePack, let shared = model.sharedPlan(id: model.coverSeed, title: title, store: store) {
            let finalCoverStyle: String = (coverStyle == .photo && coverPhoto != nil)
                ? BojiPlanCoverStyle197.photo.rawValue
                : (coverStyle == .photo ? BojiPlanCoverStyle197.riso.rawValue : coverStyle.rawValue)
            BojiPlanLocalCoverStore197.shared.save(
                finalCoverStyle == BojiPlanCoverStyle197.photo.rawValue ? coverPhoto : nil,
                for: model.coverSeed
            )
            vault.save(BojiPlanPack197(
                id: model.coverSeed,
                title: title,
                goal: model.goal,
                splitLabel: BojiPlanSplit190(rawValue: shared.split)?.label ?? "分化",
                weeks: model.weeks,
                coverStyleIndex: BojiStableHash197.index(model.coverSeed, mod: 6),
                source: "自建",
                sharedPlan: shared,
                coverStyle: finalCoverStyle
            ))
            savedPack = true
        }
        if !applyToCalendar && willSavePack && !savedPack {
            error = "当前节奏暂不支持保存为 7 天计划包，请开启「应用到训练日历」或调整为 7 天周期。"
            saving = false
            return
        }
        BojiHaptics.success()
        if applyToCalendar {
            BojiToastCenter.shared.show("计划已保存", detail: "从 " + ClubDates.label(model.start, format: "M月d日") + " 开始  " + model.rhythmLabel + (savedPack ? "  也存进了我的计划包" : ""))
        } else {
            BojiToastCenter.shared.show("已存为我的计划包")
        }
        model.finished = true
    }
}

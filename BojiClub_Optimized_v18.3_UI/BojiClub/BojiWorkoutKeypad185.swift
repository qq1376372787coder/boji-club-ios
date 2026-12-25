import SwiftUI
import UIKit

// MARK: - BUILD186：记录组数页（183 版式）+ 自带数字键盘 + 休息台 + 完成环
//
// 183 的页面结构不变（顶部一张进度卡、动作卡可多张展开、组表、添加一组、加重建议、底栏）。改的是：
// · 组表里的重量 / 次数不再是系统输入框：点一下格子，底部操作台直接弹出自带的数字键盘，光标就在这一格。
//   184 要先点「完成这一组」上面的数字才进得去键盘，太深了；现在一步到位。
// · 键盘：左边 0–9，右边「−2.5 / +2.5」「同上组」「完成本组」；上面两个格子（重量 / 次数）点一下就切换。
//   没有系统键盘，页面不会被顶起来、不会跳。
// · 休息倒计时和键盘在同一个操作台里：完成一组后操作台变成休息台（大号倒计时 + 一圈进度），
//   休息时点任意一格，键盘出来，倒计时收成键盘上方的一条，不会消失。
// · 顶部进度卡右边换成完成环（184 的那个），去掉进度条、「智能组间休息」开关行和「完成首组后可保存」提示行。

/// 键盘正在编辑哪一格。
struct WorkoutKeypadTarget: Equatable {
    enum Field: Equatable { case weight, amount }
    let exerciseID: UUID
    let setID: UUID
    var field: Field
}

/// 键盘的状态：动作卡（显示正在输入的数）和底部操作台（按键）共用。
@MainActor
final class WorkoutKeypadModel: ObservableObject {
    @Published private(set) var target: WorkoutKeypadTarget?
    @Published var weightText = ""
    @Published var amountText = ""
    /// 刚切到这一格：第一下按数字是替换，不是接在后面。
    @Published var fresh = true
    /// 「完成本组 / 保存目标」：动作卡收到后用当前输入完成这一组（动作卡里有开始休息、触感这些逻辑）。
    @Published private(set) var commitToken = 0
    private(set) var commitTarget: WorkoutKeypadTarget?
    /// 打开这一组时算好的提示值（空格提交时用它补）。
    private(set) var hint = WorkoutSetHint()
    /// 真的按过键：只是点开看看再收起，不往记录里写东西。
    private(set) var edited = false
    /// v11 #13：自重动作隐藏重量列时允许重量为空（保存为 0 kg）。
    private(set) var allowEmptyWeight = false
    /// v18.4：当前编辑动作的重量单位（kg / lbs），保存时自动折算为 kg。
    @Published private(set) var unit: ExerciseWeightUnit = .kg

    var isOpen: Bool { target != nil }

    func open(exerciseID: UUID, set: TrainingSet, field: WorkoutKeypadTarget.Field, hint: WorkoutSetHint, plan: Bool, showWeight: Bool = true, unit: ExerciseWeightUnit = .kg) {
        let effectiveField: WorkoutKeypadTarget.Field = (set.durationSeconds != nil || !showWeight) ? .amount : field
        let next = WorkoutKeypadTarget(exerciseID: exerciseID, setID: set.id, field: effectiveField)
        if target?.setID != set.id || self.unit != unit {
            // 换了一组：从这一组已有的数开始（没填就是浅灰提示值，按第一下数字时替换）。
            let draft = TrainingSetDraft125(set, plan: plan, unit: unit)
            weightText = showWeight ? (draft.weight.isEmpty ? (hint.weight ?? "") : draft.weight) : ""
            amountText = draft.amount.isEmpty ? (hint.amount ?? "") : draft.amount
            self.hint = hint
            self.unit = unit
            edited = false
        }
        allowEmptyWeight = !showWeight
        target = next
        fresh = true
    }

    /// 键盘打开期间原地切换 kg ⇄ lbs：将当前输入值无损换算到新单位。
    func switchUnit(to newUnit: ExerciseWeightUnit) {
        guard unit != newUnit else { return }
        if let val = Double(weightText.replacingOccurrences(of: ",", with: ".")), val > 0 {
            let kg = unit.kilograms(fromDisplay: val)
            weightText = newUnit.formatDisplay(kg)
        }
        if let hintStr = hint.weight, let hVal = Double(hintStr.replacingOccurrences(of: ",", with: ".")), hVal > 0 {
            let kg = unit.kilograms(fromDisplay: hVal)
            hint.weight = newUnit.formatDisplay(kg)
        }
        unit = newUnit
        fresh = true
    }

    /// 键盘里改过的数写回记录（不改完成状态）。收起键盘、换到别的组、离开页面前调用。
    func persistIfEdited(store: AppStore, date: Date, plan: Bool) {
        guard edited, let target,
              let latest = store.log(for: date).trainingLog.exercises.first(where: { $0.id == target.exerciseID })?
                .sets.first(where: { $0.id == target.setID }) else { return }
        guard let value = draftValue(over: latest, completed: latest.completed, plan: plan),
              value != latest else { edited = false; return }
        _ = store.updateSet(value, exerciseID: target.exerciseID, on: date)
        edited = false
    }

    /// 用键盘里的数生成这一组（空着的格子用提示值补；校验和 183 一样）。不合格返回 nil。
    func draftValue(over latest: TrainingSet, completed: Bool, plan: Bool) -> TrainingSet? {
        try? draftResult(over: latest, completed: completed, plan: plan).get()
    }

    func draftResult(over latest: TrainingSet, completed: Bool, plan: Bool) -> Result<TrainingSet, TrainingSetFieldIssue125> {
        var draft = TrainingSetDraft125(latest, plan: plan, unit: unit)
        let weight = weightText.trimmingCharacters(in: .whitespaces)
        let amount = amountText.trimmingCharacters(in: .whitespaces)
        draft.weight = allowEmptyWeight ? "" : (weight.isEmpty ? (hint.weight ?? draft.weight) : weight)
        draft.amount = amount.isEmpty ? (hint.amount ?? draft.amount) : amount
        do {
            return .success(try draft.saved(over: latest, completed: completed, plan: plan, allowEmptyWeight: allowEmptyWeight, unit: unit))
        } catch {
            return .failure(draft.issue(over: latest, allowEmptyWeight: allowEmptyWeight, unit: unit) ?? .amount(empty: draft.amount.isEmpty))
        }
    }

    func markEdited() { edited = true }

    func switchField(_ field: WorkoutKeypadTarget.Field) {
        guard var current = target, current.field != field else { return }
        current.field = field
        target = current
        fresh = true
    }

    func close() {
        target = nil
        fresh = true
    }

    func requestCommit() {
        guard let target else { return }
        commitTarget = target
        commitToken &+= 1
    }

    /// 正在编辑这一组时，格子里显示的数。
    func display(for setID: UUID) -> (weight: String, amount: String)? {
        guard target?.setID == setID else { return nil }
        return (weightText, amountText)
    }

    func press(_ key: String) {
        guard let field = target?.field else { return }
        var text = field == .weight ? weightText : amountText
        if fresh { text = ""; fresh = false }
        switch key {
        case "⌫":
            if !text.isEmpty { text.removeLast() }
        case ".":
            guard field == .weight, !text.contains(".") else { return }
            text += text.isEmpty ? "0." : "."
        default:
            if let dot = text.firstIndex(of: "."), text.distance(from: dot, to: text.endIndex) > 2 { return }
            guard text.count < 6 else { return }
            if text == "0" { text = "" }
            text += key
        }
        if field == .weight { weightText = text } else { amountText = text }
        edited = true
    }

    func step(_ delta: Double, timed: Bool) {
        guard let field = target?.field else { return }
        fresh = false
        edited = true
        if field == .weight {
            let typed = weightText.isEmpty ? (hint.weight ?? "") : weightText
            let current = Double(typed.replacingOccurrences(of: ",", with: ".")) ?? 0
            let value = min(unit.maximumInput, max(0, ((current + delta) * 100).rounded() / 100))
            weightText = WorkoutSetHint.weightText(value)
        } else {
            let current = Int(amountText.isEmpty ? (hint.amount ?? "") : amountText) ?? 0
            let limit = timed ? RecordLimits.maximumSeconds : RecordLimits.maximumReps
            amountText = String(min(limit, max(1, current + Int(delta))))
        }
    }

    func fill(from set: TrainingSet) {
        if let seconds = set.durationSeconds { amountText = String(max(1, seconds)) }
        else { weightText = unit.formatDisplay(set.weight); amountText = String(max(1, set.reps)) }
        fresh = true
        edited = true
    }
}

extension TrainingSetFieldIssue125: Error {}

/// v13 #4：没填的格子里的浅灰预显提示值：本场同动作上一已完成组优先（热身组除外），再回落到计划目标或上次同序号组。
struct WorkoutSetHint: Equatable {
    var weight: String?
    var amount: String?

    static func make(
        set: TrainingSet,
        lastTime: TrainingSet?,
        previousInSession: TrainingSet? = nil,
        plan: Bool,
        showWeight: Bool = true,
        unit: ExerciseWeightUnit = .kg
    ) -> WorkoutSetHint {
        guard !plan, !set.hasActualEntry else { return WorkoutSetHint() }
        var hint = WorkoutSetHint()
        let prevValid = previousInSession.flatMap {
            ($0.validCompletion && ($0.durationSeconds == nil) == (set.durationSeconds == nil)) ? $0 : nil
        }
        if set.durationSeconds == nil && showWeight {
            if let prev = prevValid, prev.effectiveWeight > 0 {
                hint.weight = unit.formatDisplay(prev.effectiveWeight)
            } else if set.weight > 0 {
                hint.weight = unit.formatDisplay(set.weight)
            } else if let last = lastTime, last.validCompletion, last.durationSeconds == nil, last.effectiveWeight > 0 {
                hint.weight = unit.formatDisplay(last.effectiveWeight)
            }
        }
        if let seconds = set.durationSeconds {
            hint.amount = seconds > 0 ? String(seconds) : nil
        } else if let prev = prevValid, prev.effectiveReps > 0 {
            hint.amount = String(prev.effectiveReps)
        } else if set.reps > 0 {
            hint.amount = String(set.reps)
        } else if let last = lastTime, last.validCompletion, last.durationSeconds == nil, last.reps > 0 {
            hint.amount = String(last.reps)
        }
        return hint
    }

    static func weightText(_ value: Double) -> String {
        value.formatted(.number.grouping(.never).precision(.fractionLength(0...2)))
    }

    /// 「22 × 10」/「50 × 8」/「45 秒」/「10 次」。
    static func short(_ set: TrainingSet, unit: ExerciseWeightUnit = .kg, showUnit: Bool = false) -> String {
        if let seconds = set.durationSeconds { return "\(seconds) 秒" }
        guard set.weight > 0 else { return "\(set.reps) 次" }
        let w = unit.formatDisplay(set.weight)
        return showUnit ? "\(w) \(unit.label) × \(set.reps)" : "\(w) × \(set.reps)"
    }
}

// MARK: - 完成环（顶部进度卡右边）

struct WorkoutProgressRing185: View {
    let done: Int
    let total: Int
    var size: CGFloat = 58
    @Environment(\.bojiTheme) private var theme

    var body: some View {
        let progress = total > 0 ? min(1, CGFloat(done) / CGFloat(total)) : 0
        let complete = total > 0 && done >= total
        ZStack {
            Circle().stroke(BojiColor.textPrimary.opacity(0.08), lineWidth: 4)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(complete ? BojiColor.emerald : theme.accent, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.smooth(duration: 0.4), value: done)
            if complete {
                Image(systemName: "checkmark")
                    .font(.system(size: size * 0.3, weight: .bold))
                    .foregroundStyle(BojiColor.emerald)
                    .transition(.scale.combined(with: .opacity))
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text("\(done)")
                        .font(.system(size: size * 0.31, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(BojiColor.textPrimary)
                        .contentTransition(.numericText())
                    Text("/\(total)")
                        .font(.system(size: size * 0.2, weight: .medium).monospacedDigit())
                        .foregroundStyle(BojiColor.textSecondary)
                }
                .minimumScaleFactor(0.6)
                .padding(.horizontal, 6)
            }
        }
        .frame(width: size, height: size)
        .animation(.spring(response: 0.4, dampingFraction: 0.7), value: complete)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(complete ? "全部完成" : "已完成 \(done) 组，共 \(total) 组")
    }
}

// MARK: - 组行

/// 一组：组号 / 上次 / 重量 / 次数 / 完成。重量、次数是可点的格子（不是输入框）：点一下底部弹出自带键盘。
struct TrainingKeypadSetRow185: View {
    let number: Int
    let set: TrainingSet
    let current: Bool
    let plan: Bool
    var showWeight: Bool = true
    var weightUnit: ExerciseWeightUnit = .kg
    let lastTime: TrainingSet?
    var previousInSession: TrainingSet? = nil
    @ObservedObject var keypad: WorkoutKeypadModel
    let onEdit: (WorkoutKeypadTarget.Field) -> Void
    let onToggle: () -> Void
    let onTapNumber: (() -> Void)?
    let onMore: () -> Void
    let onDelete: () -> Void
    @Environment(\.bojiTheme) private var theme
    @State private var dragX: CGFloat = 0
    /// BUILD196 #4：破纪录的那一组，组号旁出现墨色「PR」。
    @ObservedObject private var prMarks = BojiPRMarks196.shared

    private var timed: Bool { self.set.durationSeconds != nil }
    private var done: Bool { self.set.validCompletion }
    private var hint: WorkoutSetHint {
        WorkoutSetHint.make(set: set, lastTime: lastTime, previousInSession: previousInSession, plan: plan, showWeight: showWeight, unit: weightUnit)
    }
    private var editing: WorkoutKeypadTarget.Field? {
        guard let target = keypad.target, target.setID == set.id else { return nil }
        return target.field
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            if dragX < -8 {
                Button(role: .destructive) {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { dragX = 0; onDelete() }
                } label: {
                    Image(systemName: "trash.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 50, height: 42)
                        .background(Color.red, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.bojiTap)
                .padding(.trailing, 2)
                .transition(.opacity)
            }
            HStack(spacing: BojiSpace.tightRow) {
                numberButton
                    .overlay(alignment: .bottomTrailing) {
                        if done && prMarks.contains(set.id) {
                            BojiPRInlineBadge196()
                                .offset(x: 10, y: 1)
                                .allowsHitTesting(false)
                        }
                    }
                    .zIndex(1)
                Text(lastTime.map { WorkoutSetHint.short($0, unit: weightUnit) } ?? "—")
                    .font(.system(size: 13, weight: .medium).monospacedDigit())
                    .foregroundStyle(lastTime == nil ? BojiColor.textTertiary.opacity(0.6) : BojiColor.textTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .frame(width: BojiSetTable.previousColumn, alignment: .leading)
                    .accessibilityLabel(lastTime.map { "上次 " + WorkoutSetHint.short($0, unit: weightUnit, showUnit: true) } ?? "上次没有记录")
                if !timed && showWeight {
                    cell(.weight, value: weightValue, ghost: hint.weight, unitLabel: weightUnit.spokenLabel)
                }
                cell(.amount, value: amountValue, ghost: hint.amount, unitLabel: timed ? "秒" : "次")
                completeButton
            }
            .padding(.vertical, 3)
            .background(dragX < -1 ? BojiColor.cardSurface : Color.clear)
            .offset(x: dragX)
            .highPriorityGesture(
                DragGesture(minimumDistance: 20, coordinateSpace: .local)
                    .onChanged { value in
                        let dx = value.translation.width, dy = value.translation.height
                        guard abs(dx) > abs(dy) * 1.6 else { return }
                        if dx < 0 { dragX = max(-64, dx) } else if dragX < 0 { dragX = min(0, dragX + dx) }
                    }
                    .onEnded { value in
                        guard dragX < 0 || abs(value.translation.width) > abs(value.translation.height) * 1.4 else { return }
                        withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                            if dragX < -30 { dragX = -58; BojiHaptics.tick() } else { dragX = 0 }
                        }
                    }
            )
            .onTapGesture {
                if dragX < 0 { withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) { dragX = 0 } }
            }
            .contextMenu {
                Button("编辑微调", action: onMore)
                Button(role: .destructive, action: onDelete) { Label("删除这组", systemImage: "trash") }
            }
        }
        .clipped()
    }

    private var weightValue: String? {
        if let display = keypad.display(for: set.id) { return display.weight.isEmpty ? nil : display.weight }
        if set.hasActualEntry || plan { return (plan && set.weight == 0 && !set.hasActualEntry) ? nil : weightUnit.formatDisplay(set.weight) }
        return nil
    }

    private var amountValue: String? {
        if let display = keypad.display(for: set.id) { return display.amount.isEmpty ? nil : display.amount }
        if set.hasActualEntry || plan {
            let value = set.durationSeconds ?? set.reps
            return value > 0 ? String(value) : nil
        }
        return nil
    }

    private var numberButton: some View {
        let kind = set.setKind ?? .working
        return Button {
            onTapNumber?()
        } label: {
            Text(kind == .working ? "\(number)" : kind.letter)
                .font(.system(size: 15, weight: current && !done ? .bold : .semibold).monospacedDigit())
                .foregroundStyle(kind != .working ? kind.tint : (current && !done ? BojiColor.textPrimary : BojiColor.textTertiary))
                .frame(width: BojiSetTable.numberColumn, height: 42)
                .contentShape(Rectangle())
        }
        .buttonStyle(.bojiTap)
        .disabled(onTapNumber == nil)
        .accessibilityLabel("第\(number)组，\(kind.title)" + (onTapNumber == nil ? "" : "，点按更改组类型"))
    }

    /// 一格：有数就是墨色；没填显示浅灰提示值；正在键盘里编辑时主题色描边 + 浅底。
    private func cell(_ field: WorkoutKeypadTarget.Field, value: String?, ghost: String?, unitLabel: String) -> some View {
        let isEditing = editing == field
        let freshSelection = isEditing && keypad.fresh && value != nil
        return Button {
            BojiHaptics.selection()
            onEdit(field)
        } label: {
            HStack(spacing: 1) {
                Text(value ?? ghost ?? (plan ? "目标" : "—"))
                    .font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(done && !isEditing ? BojiColor.textSecondary : (value != nil ? BojiColor.textPrimary : BojiColor.textTertiary))
                    .padding(.horizontal, freshSelection ? 4 : 0)
                    .background(freshSelection ? theme.accent.opacity(0.18) : Color.clear, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .contentTransition(.numericText())
                if isEditing {
                    // 光标：一条细竖线（不闪，避免分心）。
                    Capsule().fill(theme.accent).frame(width: 2, height: 20)
                        .opacity(freshSelection ? 0 : 1)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, minHeight: 42)
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isEditing ? theme.accent.opacity(0.08) : (done ? Color.clear : BojiColor.textPrimary.opacity(0.045)))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(theme.accent.opacity(isEditing ? 0.9 : 0), lineWidth: 1.5)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.15), value: isEditing)
        .accessibilityLabel("第\(number)组\(field == .weight ? "重量" : (timed ? "秒数" : "次数"))，\(value ?? ghost ?? "未填")\(field == .weight ? weightUnit.spokenLabel : unitLabel)")
        .accessibilityHint("点按用键盘输入")
        .accessibilityIdentifier(field == .weight ? "set-weight-\(set.id)" : "set-amount-\(set.id)")
    }

    private var completeButton: some View {
        Button {
            onToggle()
        } label: {
            ZStack {
                if plan {
                    Image(systemName: "square.and.arrow.down")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(BojiColor.textSecondary)
                } else {
                    Circle()
                        .strokeBorder(done ? Color.clear : BojiColor.textTertiary.opacity(0.7), lineWidth: 1.6)
                    if done {
                        Circle().fill(theme.accent)
                        Image(systemName: "checkmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                    }
                }
            }
            .frame(width: 28, height: 28)
            .scaleEffect(done ? 1 : 0.94)
            .animation(.spring(response: 0.28, dampingFraction: 0.55), value: done)
            .frame(width: BojiSetTable.completeColumn, height: 42)
            .contentShape(Rectangle())
        }
        .buttonStyle(.bojiTap)
        .accessibilityLabel(plan ? "保存本组目标" : (done ? "撤销本组完成" : "完成本组"))
        .accessibilityIdentifier("set-complete-\(set.id)")
    }
}

// MARK: - 底部操作台：键盘 / 休息

/// 操作台里键盘对准的那一组的资料（由记录组数页算好传进来）。
struct WorkoutKeypadContext {
    let exerciseName: String
    let setNumber: Int
    let timed: Bool
    var showWeight: Bool = true
    var weightTitle: String = "重量"
    var weightUnit: ExerciseWeightUnit = .kg
    var perSide: Bool = false
    var perSideLabel: String = "单只"
    var canTogglePerSide: Bool = false
    var onToggleUnit: (() -> Void)? = nil
    var onTogglePerSide: (() -> Void)? = nil
    let plan: Bool
    /// 同一动作里上一组（已完成）。
    let previousInSession: TrainingSet?
    /// 上次训练同动作同序号的组。
    let lastTime: TrainingSet?
    let hint: WorkoutSetHint
    let done: Bool
}

/// 休息的资料。
struct WorkoutRestContext {
    let end: Date?
    let pausedRemaining: TimeInterval?
    let plannedSeconds: Int
    let heartRate: Int
    let heartRecovered: Bool
    /// 「下一组」：动作名 + 「24 kg × 8」。
    let nextTitle: String?
    let nextValue: String?
    /// v11 #20：是否启用智能组间休息，以及极简 1 行休息依据（例如「复合主项 · 上组力竭」）。
    var isSmart: Bool = false
    var reasonSummary: String? = nil
}

struct WorkoutConsole185: View {
    static let keypadHeight: CGFloat = 322
    static let restStripHeight: CGFloat = 50
    static let restHeight: CGFloat = 212

    @ObservedObject var keypad: WorkoutKeypadModel
    let keypadContext: WorkoutKeypadContext?
    let rest: WorkoutRestContext?
    @Binding var weightStep: Double
    let onRestAdjust: (TimeInterval) -> Void
    let onRestPause: () -> Void
    let onRestResume: () -> Void
    let onRestSkip: () -> Void
    let onEditNext: () -> Void
    let onClose: () -> Void

    @Environment(\.bojiTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("training.keypad.weightStepLbs") private var weightStepLbs = 5.0

    private var resting: Bool { rest != nil }

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(BojiColor.outline).frame(height: 0.5)
            Group {
                if keypad.isOpen, let context = keypadContext {
                    VStack(spacing: 0) {
                        if let rest { restStrip(rest) }
                        keypadPanel(context)
                    }
                    .transition(.opacity)
                } else if let rest {
                    restPanel(rest).transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: keypad.isOpen)
        }
        // BUILD187 #7：操作台只取自己需要的高度，不受外面给多少空间影响（重量 / 次数切换时高度不变）。
        .fixedSize(horizontal: false, vertical: true)
        .background(.regularMaterial)
    }

    // MARK: 键盘

    private func keypadPanel(_ context: WorkoutKeypadContext) -> some View {
        let field = keypad.target?.field ?? .amount
        let activeWeightStep = context.weightUnit == .lbs ? weightStepLbs : weightStep
        return VStack(spacing: 10) {
            HStack(spacing: 6) {
                Text("第 \(context.setNumber) 组")
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(BojiColor.textPrimary)
                Text(context.exerciseName)
                    .font(.system(size: 13))
                    .foregroundStyle(BojiColor.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 6)
                if !context.timed && context.showWeight {
                    if context.canTogglePerSide, let onTogglePerSide = context.onTogglePerSide {
                        Button {
                            BojiHaptics.selection()
                            onTogglePerSide()
                        } label: {
                            Text(context.perSide ? "\(context.perSideLabel)×2" : "总重")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(context.perSide ? theme.accent : BojiColor.textSecondary)
                                .padding(.horizontal, 8)
                                .frame(height: 24)
                                .background(
                                    context.perSide ? theme.accent.opacity(0.14) : BojiColor.textPrimary.opacity(0.06),
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.bojiTap)
                        .accessibilityLabel(context.perSide ? "当前按\(context.perSideLabel)计重，容量乘二，点按切换为总重" : "当前按总重计重，点按切换为\(context.perSideLabel)计重")
                    }
                    if let onToggleUnit = context.onToggleUnit {
                        Button {
                            BojiHaptics.selection()
                            onToggleUnit()
                        } label: {
                            Text(context.weightUnit == .lbs ? "lbs" : "kg")
                                .font(.system(size: 11, weight: .bold).monospacedDigit())
                                .foregroundStyle(context.weightUnit == .lbs ? BojiColor.actionBlue : BojiColor.textSecondary)
                                .padding(.horizontal, 8)
                                .frame(height: 24)
                                .background(
                                    context.weightUnit == .lbs ? BojiColor.actionBlue.opacity(0.14) : BojiColor.textPrimary.opacity(0.06),
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.bojiTap)
                        .accessibilityLabel("当前重量单位 \(context.weightUnit.spokenLabel)，点按切换公斤或磅")
                    }
                }
                Button {
                    BojiHaptics.tick()
                    onClose()
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(BojiColor.textSecondary)
                        .frame(width: 32, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.bojiTap)
                .accessibilityLabel("收起键盘")
            }
            .frame(height: 26)

            HStack(spacing: 8) {
                if !context.timed && context.showWeight {
                    fieldTab(.weight, title: context.weightTitle, value: keypad.weightText, ghost: context.hint.weight, unit: context.weightUnit.label, active: field == .weight)
                }
                fieldTab(.amount, title: context.timed ? "时长" : "次数", value: keypad.amountText, ghost: context.hint.amount,
                         unit: context.timed ? "秒" : "次", active: field == .amount)
            }

            HStack(alignment: .top, spacing: 8) {
                digitGrid(field: field)
                VStack(spacing: 6) {
                    let stepValue = field == .weight ? activeWeightStep : (context.timed ? 5 : 1)
                    let stepLabel = field == .weight ? WorkoutSetHint.weightText(activeWeightStep) : (context.timed ? "5" : "1")
                    sideKey("− " + stepLabel) { keypad.step(-stepValue, timed: context.timed) }
                        .contextMenu { if field == .weight { stepMenu(for: context.weightUnit) } }
                    sideKey("+ " + stepLabel) { keypad.step(stepValue, timed: context.timed) }
                        .contextMenu { if field == .weight { stepMenu(for: context.weightUnit) } }
                    let copySource = context.previousInSession ?? context.lastTime
                    sideKey(context.previousInSession != nil ? "同上组" : "同上次", enabled: copySource != nil, small: true) {
                        if let copySource { keypad.fill(from: copySource) }
                    }
                    Button {
                        // v11 #21：破纪录时由 BojiCelebrationHaptics 播发连击强震，普通组在 commitFromKeypad 成功后补一次 latch，避免触感打架。
                        keypad.requestCommit()
                    } label: {
                        VStack(spacing: 2) {
                            Image(systemName: context.plan ? "square.and.arrow.down" : (context.done ? "checkmark.circle" : "checkmark"))
                                .font(.system(size: 15, weight: .bold))
                            Text(context.plan ? "保存" : (context.done ? "保存" : "完成本组"))
                                .font(.system(size: 13, weight: .semibold))
                        }
                        .foregroundStyle(BojiColor.invertedInk)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .bojiProminentGlass(in: RoundedRectangle(cornerRadius: 12, style: .continuous), interactive: true)
                        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.bojiTap)
                    .accessibilityIdentifier("keypad-commit")
                }
                .frame(width: 96)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 8)
    }

    private func fieldTab(_ field: WorkoutKeypadTarget.Field, title: String, value: String, ghost: String?, unit: String, active: Bool) -> some View {
        Button {
            BojiHaptics.selection()
            keypad.switchField(field)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(active ? theme.accent : BojiColor.textSecondary)
                Spacer(minLength: 4)
                Text(value.isEmpty ? (ghost ?? "0") : value)
                    .font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(value.isEmpty ? BojiColor.textTertiary : BojiColor.textPrimary)
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(unit)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(BojiColor.textSecondary)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(active ? theme.accent : BojiColor.outline, lineWidth: active ? 1.5 : 0.5)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title) \(value.isEmpty ? (ghost ?? "未填") : value) \(unit)")
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func digitGrid(field: WorkoutKeypadTarget.Field) -> some View {
        let keys: [[String]] = [["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"], [field == .weight ? "." : "", "0", "⌫"]]
        return VStack(spacing: 6) {
            ForEach(0..<4, id: \.self) { row in
                HStack(spacing: 6) {
                    ForEach(keys[row], id: \.self) { key in
                        if key.isEmpty {
                            // BUILD187 #7：占位格必须定高。原来只给了 minHeight，Color 会吃掉全部可用高度，
                            // 切到「次数」（这一格没有小数点）时整个键盘被撑到屏幕最高。
                            Color.clear.frame(maxWidth: .infinity).frame(height: 46).accessibilityHidden(true)
                        } else {
                            Button {
                                BojiHaptics.tick()
                                keypad.press(key)
                            } label: {
                                Group {
                                    if key == "⌫" { Image(systemName: "delete.left").font(.system(size: 17, weight: .medium)) }
                                    else { Text(key).font(.system(size: 22, weight: .medium).monospacedDigit()) }
                                }
                                .foregroundStyle(BojiColor.textPrimary)
                                .frame(maxWidth: .infinity, minHeight: 46)
                                .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .shadow(color: .black.opacity(0.06), radius: 0, y: 1)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.bojiTap)
                            .accessibilityLabel(key == "⌫" ? "删除" : (key == "." ? "小数点" : key))
                        }
                    }
                }
            }
        }
    }

    private func sideKey(_ title: String, enabled: Bool = true, small: Bool = false, action: @escaping () -> Void) -> some View {
        Button {
            BojiHaptics.tick()
            withAnimation(.snappy(duration: 0.15)) { action() }
        } label: {
            Text(title)
                .font(.system(size: small ? 14 : 16, weight: .semibold).monospacedDigit())
                .foregroundStyle(BojiColor.textPrimary.opacity(enabled ? 1 : 0.3))
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(BojiColor.textPrimary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.bojiTap)
        .disabled(!enabled)
    }

    /// 长按 ± 选重量步进（自动适配 kg / lbs 刻度）。
    @ViewBuilder private func stepMenu(for unit: ExerciseWeightUnit) -> some View {
        let current = unit == .lbs ? weightStepLbs : weightStep
        ForEach(unit.stepOptions, id: \.self) { step in
            Button {
                if unit == .lbs { weightStepLbs = step } else { weightStep = step }
            } label: {
                if current == step {
                    Label("每次 \(WorkoutSetHint.weightText(step)) \(unit.label)", systemImage: "checkmark")
                } else {
                    Text("每次 \(WorkoutSetHint.weightText(step)) \(unit.label)")
                }
            }
        }
    }

    // MARK: 休息

    /// 键盘开着时，休息收成键盘上方的一条：细进度 + 倒计时 + −15 / +30 / 跳过。
    private func restStrip(_ rest: WorkoutRestContext) -> some View {
        HStack(spacing: 10) {
            TimelineView(.periodic(from: .now, by: 0.5)) { context in
                let remaining = remainingSeconds(rest, at: context.date)
                HStack(spacing: 8) {
                    smallRing(progress: progress(rest, remaining: remaining))
                    Text(BojiRestFormat.clock(Int(ceil(remaining))))
                        .font(.system(size: 17, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(BojiRestFormat.tint)
                        .contentTransition(.numericText(countsDown: true))
                    Text(rest.pausedRemaining != nil ? "已暂停" : (rest.isSmart ? "智能" : "休息"))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(BojiColor.textSecondary)
                        .fixedSize()
                    if rest.isSmart, rest.pausedRemaining == nil, let summary = rest.reasonSummary, !summary.isEmpty {
                        Text("\(summary)")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(BojiColor.textTertiary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
            }
            Spacer(minLength: 6)
            if rest.pausedRemaining != nil {
                stripKey("继续", action: onRestResume)
            } else {
                stripKey("−15") { onRestAdjust(-15) }
                stripKey("+30") { onRestAdjust(30) }
            }
            stripKey("跳过", action: onRestSkip)
        }
        .padding(.horizontal, 14)
        .frame(height: Self.restStripHeight)
        .overlay(alignment: .bottom) { Rectangle().fill(BojiColor.outline).frame(height: 0.5) }
    }

    /// 没在输入时的休息台：大号倒计时 + 一圈进度；右边是下一组，点「修改」直接进键盘。
    private func restPanel(_ rest: WorkoutRestContext) -> some View {
        VStack(spacing: 12) {
            HStack(alignment: .center, spacing: 18) {
                TimelineView(.periodic(from: .now, by: 0.25)) { context in
                    let remaining = remainingSeconds(rest, at: context.date)
                    ZStack {
                        Circle().stroke(BojiColor.textPrimary.opacity(0.08), lineWidth: 4)
                        Circle()
                            .trim(from: 0, to: progress(rest, remaining: remaining))
                            .stroke(BojiRestFormat.tint, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(.linear(duration: 0.25), value: remaining)
                        VStack(spacing: 0) {
                            Text(BojiRestFormat.clock(Int(ceil(remaining))))
                                .font(.system(size: 28, weight: .semibold, design: .rounded).monospacedDigit())
                                .foregroundStyle(BojiRestFormat.tint)
                                .contentTransition(.numericText(countsDown: true))
                            Text(rest.pausedRemaining != nil ? "已暂停" : (rest.isSmart ? "智能休息" : "组间休息"))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                    }
                    .frame(width: 98, height: 98)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("组间休息，还剩 \(Int(ceil(remaining))) 秒")
                }
                VStack(alignment: .leading, spacing: 4) {
                    if let title = rest.nextTitle {
                        Text("下一组")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(BojiColor.textSecondary)
                        Text(title)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                            .lineLimit(1)
                        Button {
                            BojiHaptics.selection()
                            onEditNext()
                        } label: {
                            HStack(spacing: 6) {
                                Text(rest.nextValue ?? "填数")
                                    .font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(BojiColor.textPrimary)
                                Text("修改")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(theme.accent)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.bojiTap)
                        .accessibilityLabel("修改下一组 \(rest.nextValue ?? "")")
                    } else {
                        Text("最后一组了")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                    }
                    if rest.heartRecovered || rest.heartRate > 30 {
                        RestHeartRateIndicator(bpm: rest.heartRate, recovered: rest.heartRecovered)
                            .padding(.top, 1)
                    }
                    if rest.isSmart, let summary = rest.reasonSummary, !summary.isEmpty {
                        HStack(spacing: 4) {
                            Image(systemName: "timer")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(theme.accent)
                            Text(summary)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(BojiColor.textSecondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.82)
                        }
                        .padding(.top, 1)
                    }
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                if rest.pausedRemaining != nil {
                    restKey("继续", action: onRestResume)
                } else {
                    restKey("−15") { onRestAdjust(-15) }
                    restKey("+30") { onRestAdjust(30) }
                    restKey("暂停", action: onRestPause)
                }
                restKey("跳过", prominent: true, action: onRestSkip)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 10)
        .frame(height: Self.restHeight, alignment: .top)
    }

    private func remainingSeconds(_ rest: WorkoutRestContext, at now: Date) -> TimeInterval {
        if let paused = rest.pausedRemaining { return max(0, paused) }
        guard let end = rest.end else { return 0 }
        return max(0, end.timeIntervalSince(now))
    }

    private func progress(_ rest: WorkoutRestContext, remaining: TimeInterval) -> CGFloat {
        guard rest.plannedSeconds > 0 else { return 0 }
        return CGFloat(min(1, max(0, remaining / TimeInterval(rest.plannedSeconds))))
    }

    private func smallRing(progress: CGFloat) -> some View {
        ZStack {
            Circle().stroke(BojiColor.textPrimary.opacity(0.08), lineWidth: 2.5)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(BojiRestFormat.tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 20, height: 20)
    }

    private func stripKey(_ title: String, action: @escaping () -> Void) -> some View {
        Button {
            BojiHaptics.tick()
            action()
        } label: {
            Text(title)
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .foregroundStyle(BojiColor.textPrimary)
                .padding(.horizontal, 12)
                .frame(minHeight: 32)
                .background(BojiColor.textPrimary.opacity(0.07), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.bojiTap)
    }

    private func restKey(_ title: String, prominent: Bool = false, action: @escaping () -> Void) -> some View {
        Button {
            BojiHaptics.tick()
            action()
        } label: {
            Text(title)
                .font(.system(size: 15, weight: .semibold).monospacedDigit())
                .foregroundStyle(prominent ? Color.white : BojiColor.textPrimary)
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(prominent ? BojiColor.actionBlue : BojiColor.textPrimary.opacity(0.07), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.bojiTap)
    }
}

enum BojiRestFormat {
    static func clock(_ seconds: Int) -> String {
        let s = max(0, seconds)
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    /// 休息倒计时：浅色石板灰 #4E5563 / 深色雾蓝 #B4C6E0（和锁屏、灵动岛一致）。
    static let tint = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0xB4 / 255, green: 0xC6 / 255, blue: 0xE0 / 255, alpha: 1)
            : UIColor(red: 0x4E / 255, green: 0x55 / 255, blue: 0x63 / 255, alpha: 1)
    })
}

/// v13 #10：按真实 BPM 节律跳动的双峰（lub-dub）红心动画，仅在自身小视图内独立驱动，不触发整页重绘。
private struct RestHeartRateIndicator: View {
    let bpm: Int
    let recovered: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    private var heartColor: Color {
        recovered ? BojiColor.emerald : BojiColor.heartPulse
    }

    var body: some View {
        let activePulse = bpm > 30 && !reduceMotion && scenePhase == .active
        HStack(spacing: 5) {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !activePulse)) { context in
                let scale = activePulse ? heartbeatScale(at: context.date) : 1.0
                ZStack {
                    if activePulse {
                        Image(systemName: "heart.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(heartColor.opacity(max(0, (scale - 1.0) * 1.4)))
                            .scaleEffect(1.0 + (scale - 1.0) * 1.9)
                    }
                    Image(systemName: "heart.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(heartColor)
                        .scaleEffect(scale)
                }
                .frame(width: 16, height: 16)
            }

            if recovered {
                if bpm > 30 {
                    Text("\(bpm) bpm  心率已回落，可提前开始")
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .foregroundStyle(BojiColor.emerald)
                        .contentTransition(.numericText())
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                } else {
                    Text("心率已回落，可提前开始")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(BojiColor.emerald)
                        .lineLimit(1)
                }
            } else {
                Text("\(bpm) bpm")
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(BojiColor.textPrimary)
                    .contentTransition(.numericText())
                    .animation(.easeOut(duration: 0.2), value: bpm)
                Text("实时心率")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(BojiColor.textTertiary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func heartbeatScale(at date: Date) -> CGFloat {
        let clampedBPM = Double(max(45, min(200, bpm)))
        let period = 60.0 / clampedBPM
        let phase = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period
        if phase < 0.16 {
            return 1.0 + 0.24 * CGFloat(sin((phase / 0.16) * .pi))
        } else if phase >= 0.22 && phase < 0.38 {
            return 1.0 + 0.12 * CGFloat(sin(((phase - 0.22) / 0.16) * .pi))
        }
        return 1.0
    }
}

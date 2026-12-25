import SwiftUI
import UIKit
import Charts

/// Drafts never count as actual training until the member explicitly saves the row.
struct TrainingSetDraft125: Equatable {
    var weight: String
    var amount: String
    init(_ set: TrainingSet, plan: Bool = false, unit: ExerciseWeightUnit = .kg) {
        let entered = set.hasActualEntry || plan
        weight = entered ? unit.formatDisplay(set.weight) : ""
        amount = entered ? String(set.durationSeconds ?? set.reps) : ""
    }
    func saved(over original: TrainingSet, completed: Bool, plan: Bool = false, allowEmptyWeight: Bool = false, unit: ExerciseWeightUnit = .kg) throws -> TrainingSet {
        let raw = amount.trimmingCharacters(in: .whitespacesAndNewlines)
        guard raw.range(of: "^[0-9]+$", options: .regularExpression) != nil, let count = Int(raw), count > 0,
              count <= (original.durationSeconds == nil ? RecordLimits.maximumReps : RecordLimits.maximumSeconds) else {
            throw EntryError.message(original.durationSeconds == nil ? "请填写实际次数，次数需为正整数。" : "请填写实际秒数，秒数需为正整数。")
        }
        var value = original
        if original.durationSeconds == nil {
            let text = weight.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
            if allowEmptyWeight && text.isEmpty {
                value.weight = 0; value.reps = count
            } else {
                guard text.range(of: "^[0-9]+(?:\\.[0-9]{1,2})?$", options: .regularExpression) != nil,
                      let entered = Double(text), entered.isFinite, entered >= 0, entered <= unit.maximumInput else {
                    throw EntryError.message("请填写重量（\(unit.label)）；自重或无额外负重时填 0，支持 1.25、2.5 等小数。")
                }
                value.weight = unit.kilograms(fromDisplay: entered); value.reps = count
            }
        } else { value.durationSeconds = count; value.reps = 0 }
        value.actualEntered = !plan; value.completed = completed && !plan
        return value
    }
    enum EntryError: LocalizedError {
        case message(String)
        var errorDescription: String? { if case let .message(text) = self { return text }; return nil }
    }

    /// BUILD181 #2：哪一格不合格（和 `saved` 的校验顺序一致：先次数/秒数，再重量）。只用于提示，不改变保存规则。
    func issue(over original: TrainingSet, allowEmptyWeight: Bool = false, unit: ExerciseWeightUnit = .kg) -> TrainingSetFieldIssue125? {
        let raw = amount.trimmingCharacters(in: .whitespacesAndNewlines)
        let limit = original.durationSeconds == nil ? RecordLimits.maximumReps : RecordLimits.maximumSeconds
        if raw.range(of: "^[0-9]+$", options: .regularExpression) == nil || (Int(raw) ?? 0) <= 0 || (Int(raw) ?? 0) > limit {
            return .amount(empty: raw.isEmpty)
        }
        guard original.durationSeconds == nil else { return nil }
        let text = weight.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        if allowEmptyWeight && text.isEmpty { return nil }
        if text.range(of: "^[0-9]+(?:\\.[0-9]{1,2})?$", options: .regularExpression) == nil
            || !(Double(text).map { $0.isFinite && $0 >= 0 && $0 <= unit.maximumInput } ?? false) {
            return .weight(empty: text.isEmpty)
        }
        return nil
    }
}

/// BUILD181 #2：记组行的出错位置。出错时只给这一格描红 + 抖动 + 「之前」列换成短提示，整行高度不变。
enum TrainingSetFieldIssue125: Equatable {
    case weight(empty: Bool)
    case amount(empty: Bool)
    var isWeight: Bool { if case .weight = self { return true }; return false }
}

struct TrainingInlineSetRow125: View {
    let number: Int
    let original: TrainingSet
    let active: Bool
    let plan: Bool
    let save: (TrainingSet) -> Bool
    let more: () -> Void
    var onDelete: (() -> Void)? = nil
    @State private var draft: TrainingSetDraft125
    /// BUILD181 #2：原来出错时在这一组下面插一行红字（重量那条会折成两行），整张动作卡先被撑高、补完再缩回 → 跳两下。
    /// 现在出错只描红那一格 + 抖一下 + 「之前」列临时换成红色短提示，行高始终不变；完整说明交给读屏播报。
    @State private var issue: TrainingSetFieldIssue125?
    @State private var shake: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var weightFocusRequest = 0
    @State private var amountFocusRequest = 0
    /// BUILD182 #7：提交进行中。收键盘 / 移焦点会同步触发「失焦自动保存」，那时 `original` 还是提交前的旧值，
    /// 会把刚完成的组又写回未完成。提交期间一律跳过失焦保存。
    @State private var committing = false
    /// 刚提交的完成状态（`original` 还没刷新成新值之前用它；`original` 一变就清掉）。
    @State private var committedCompleted: Bool?
    @State private var dragX: CGFloat = 0
    /// “之前的锻炼”一列的文字（上次同序号组）；没有记录时为 nil。
    let previous: String?
    /// 点组号打开组类型面板；nil 表示不可更改（如未来计划）。
    let onTapNumber: (() -> Void)?
    /// BUILD181 #2：上次同动作同序号的那一组（已完成才有），计划里没写重量时用它做浅灰提示值。
    let previousSet: TrainingSet?

    init(number: Int, original: TrainingSet, active: Bool, plan: Bool,
         save: @escaping (TrainingSet) -> Bool, more: @escaping () -> Void, onDelete: (() -> Void)? = nil,
         previous: String? = nil, previousSet: TrainingSet? = nil, onTapNumber: (() -> Void)? = nil) {
        self.number = number; self.original = original; self.active = active; self.plan = plan
        self.save = save; self.more = more; self.onDelete = onDelete
        self.previous = previous; self.previousSet = previousSet; self.onTapNumber = onTapNumber
        _draft = State(initialValue: TrainingSetDraft125(original, plan: plan))
    }

    /// BUILD181 #2：空格里显示的浅灰提示值（计划目标优先，计划没写重量再用上次同序号组）。
    /// 点「完成」时空着的格子就用它——用户看得见才会被采用；提示值不存在时仍要求手填。
    private var ghostWeight: String? {
        guard !plan, !original.hasActualEntry, original.durationSeconds == nil else { return nil }
        if original.weight > 0 { return Self.weightText(original.weight) }
        if let last = previousSet, last.validCompletion, last.durationSeconds == nil { return Self.weightText(last.weight) }
        return nil
    }
    private var ghostAmount: String? {
        guard !plan, !original.hasActualEntry else { return nil }
        if let seconds = original.durationSeconds { return seconds > 0 ? String(seconds) : nil }
        if original.reps > 0 { return String(original.reps) }
        if let last = previousSet, last.validCompletion, last.durationSeconds == nil, last.reps > 0 { return String(last.reps) }
        return nil
    }
    private static func weightText(_ kg: Double) -> String {
        kg.formatted(.number.grouping(.never).precision(.fractionLength(0...2)))
    }
    /// 「之前」列出错时的短提示（4 个字以内，放得进 64pt 的列宽）。
    private var issueHint: String? {
        guard let issue else { return nil }
        let timed = original.durationSeconds != nil
        switch issue {
        case .weight(let empty): return empty ? "填重量" : "重量有误"
        case .amount(let empty): return empty ? (timed ? "填秒数" : "填次数") : (timed ? "秒数有误" : "次数有误")
        }
    }
    private var changed: Bool { draft != TrainingSetDraft125(original, plan: plan) }
    private var done: Bool { original.validCompletion && !changed }

    /// 组号：正式组显示数字；热身/力竭/递减显示 W / F / D（颜色 + 字母成对）。点按打开组类型面板。
    private var numberButton: some View {
        let kind = original.setKind ?? .working
        return Button {
            hideKeyboard()
            onTapNumber?()
        } label: {
            Text(kind == .working ? "\(number)" : kind.letter)
                .font(.subheadline.weight(.bold).monospacedDigit())
                .foregroundStyle(kind == .working ? BojiColor.textSecondary : kind.tint)
                .frame(width: BojiSetTable.numberColumn, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.bojiTap)
        .disabled(onTapNumber == nil)
        .accessibilityLabel("第\(number)组，\(kind.title)" + (onTapNumber == nil ? "" : "，点按更改组类型"))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack(alignment: .trailing) {
                if dragX < -8, let onDelete {
                    Button(role: .destructive) {
                        hideKeyboard()
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                            dragX = 0
                            onDelete()
                        }
                    } label: {
                        Image(systemName: "trash.fill")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 50, height: 44)
                            .background(Color.red, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.bojiTap)
                    .padding(.trailing, 2)
                    .transition(.opacity)
                }

                HStack(spacing: BojiSpace.tightRow) {
                    numberButton
                    Text(issueHint ?? previous ?? "—")
                        .font(issueHint == nil ? .caption.monospacedDigit() : .caption.weight(.bold))
                        .foregroundStyle(issueHint == nil ? BojiColor.textTertiary : Color.red)
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .frame(width: BojiSetTable.previousColumn, alignment: .leading)
                        .accessibilityHidden(issueHint != nil)
                    if original.durationSeconds == nil {
                        TrainingNumericInput125(text: $draft.weight, placeholder: plan ? "目标" : (ghostWeight ?? "重量"),
                            label: "第\(number)组重量，千克" + (ghostWeight.map { "，留空按 \($0) 千克" } ?? ""), identifier: "set-weight-\(original.id)", focusRequest: weightFocusRequest,
                            alert: issue?.isWeight == true,
                            onEndEditing: { persistDraftIfValid() },
                            commitTitle: plan ? "保存目标" : (done ? nil : "完成本组"), onCommit: { commit() })
                            .frame(height: 40).contentShape(Rectangle())
                            .onTapGesture { weightFocusRequest += 1 }
                            .modifier(TrainingNumberStyle125(alert: issue?.isWeight == true))
                    }
                    TrainingNumericInput125(text: $draft.amount, placeholder: original.durationSeconds == nil ? (ghostAmount ?? "次数") : (ghostAmount ?? "秒数"),
                        label: "第\(number)组\(original.durationSeconds == nil ? "次数" : "秒数")" + (ghostAmount.map { "，留空按 \($0)" } ?? ""), identifier: "set-amount-\(original.id)", focusRequest: amountFocusRequest,
                        alert: issue != nil && issue?.isWeight == false,
                        onEndEditing: { persistDraftIfValid() },
                        commitTitle: plan ? "保存目标" : (done ? nil : "完成本组"), onCommit: { commit() })
                        .frame(height: 40).contentShape(Rectangle())
                        .onTapGesture { amountFocusRequest += 1 }
                        .modifier(TrainingNumberStyle125(alert: issue != nil && issue?.isWeight == false))
                    Button { commit() } label: {
                        Image(systemName: done ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 22, weight: .regular))
                            .foregroundStyle(done ? ClubBrand.accent : BojiColor.textSecondary)
                            // BUILD182 #7：完成那一帧只让这个圈原位换成勾，不带动整行。
                            .contentTransition(.bojiReplace)
                            .frame(width: BojiSetTable.completeColumn, height: 40)
                    }.buttonStyle(.bojiTap)
                        .accessibilityLabel(plan ? "保存本组目标" : done ? "撤销本组完成" : "保存并完成本组")
                        .accessibilityIdentifier("set-complete-\(original.id)")
                }
                // 只平移绘制，不参与布局：抖动时卡片高度、相邻行位置都不变。
                .modifier(BojiShakeEffect(animatableData: shake))
                .background(dragX < -1 ? BojiColor.cardSurface : Color.clear)
                .offset(x: dragX)
                .highPriorityGesture(
                    DragGesture(minimumDistance: 20, coordinateSpace: .local)
                        .onChanged { value in
                            guard onDelete != nil else { return }
                            let dx = value.translation.width
                            let dy = value.translation.height
                            guard abs(dx) > abs(dy) * 1.6 else { return }
                            if dx < 0 {
                                dragX = max(-64, dx)
                            } else if dragX < 0 {
                                dragX = min(0, dragX + dx)
                            }
                        }
                        .onEnded { value in
                            guard onDelete != nil else { return }
                            guard dragX < 0 || abs(value.translation.width) > abs(value.translation.height) * 1.4 else { return }
                            withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                                if dragX < -30 {
                                    dragX = -58
                                    BojiHaptics.tick()
                                } else {
                                    dragX = 0
                                }
                            }
                        }
                )
                .onTapGesture {
                    if dragX < 0 {
                        withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                            dragX = 0
                        }
                    }
                }
                .contextMenu {
                    Button("编辑微调", action: more)
                    if let onDelete {
                        Button(role: .destructive, action: onDelete) {
                            Label("删除这组", systemImage: "trash")
                        }
                    }
                }
            }
            .clipped()
        }
        .padding(.vertical, 4)
        .bojiOnChange(of: original) { _, value in draft = TrainingSetDraft125(value, plan: plan); issue = nil; committedCompleted = nil }
        // 一开始改出错的那一格，红框和短提示就撤掉。
        .bojiOnChange(of: draft) { _, _ in if issue != nil { issue = nil } }
    }
    private func hideKeyboard() { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
    /// 失焦时自动把有效输入同步到记录，防止用户改完数值没点勾直接结束或退出导致草稿丢失。
    private func latestCompleted() -> Bool? { committedCompleted }

    private func persistDraftIfValid() {
        guard !committing, changed else { return }
        // BUILD182 #7：失焦保存只改重量 / 次数，完成状态一律沿用存储里这一组的最新值，永远不改。
        // `original` 是这一行上次渲染时的快照，可能还是完成前的旧值。
        if var value = try? draft.saved(over: original, completed: original.completed, plan: plan) {
            if let latest = latestCompleted() { value.completed = latest }
            _ = save(value)
        }
    }
    private func commit() {
        committing = true
        // 收键盘 / 移焦点触发的 didEndEditing 是同步回调；放到下一轮再复位，保证它们都被跳过。
        defer { DispatchQueue.main.async { committing = false } }
        if done && !plan {
            var value = original; value.completed = false
            if save(value) { committedCompleted = false; hideKeyboard(); issue = nil }
            return
        }
        // BUILD181 #2：空着的格子用浅灰提示值补上（只补空格，手填的数一律以手填为准）。
        var candidate = draft
        if !plan {
            if candidate.weight.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let ghost = ghostWeight { candidate.weight = ghost }
            if candidate.amount.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let ghost = ghostAmount { candidate.amount = ghost }
        }
        do {
            let value = try candidate.saved(over: original, completed: true, plan: plan)
            if save(value) {
                committedCompleted = value.completed
                issue = nil
                BojiHaptics.latch()
                // BUILD182 #7：完成一组后不收键盘——收键盘会让列表底部的键盘空间一下消失，整页被往下拽（卡片「跳一下」的主因）。
                // 键盘开着：光标直接跳到下一组的输入框（Hevy / Strong 的做法）；后面没有输入框了才收键盘。
                if BojiKeyboardPresence.shared.visible {
                    let current = "set-amount-\(original.id)"
                    DispatchQueue.main.async {
                        if !TrainingFieldNavigator.focusField(after: current) { hideKeyboard() }
                    }
                }
            }
            // 保存失败的原因由动作卡底部（不占行高的浮层）给出，这里不再叠一条。
        } catch {
            let found = candidate.issue(over: original) ?? .amount(empty: candidate.amount.isEmpty)
            flag(found, message: error.localizedDescription)
        }
    }

    /// 出错：描红那一格 + 抖一下 + 警告触感 + 读屏播报完整原因。
    /// 键盘本来就开着才把光标移到出错的格子；键盘没开时不主动弹键盘——弹键盘会把列表顶上去，正是「跳一下」的来源。
    private func flag(_ found: TrainingSetFieldIssue125, message: String) {
        issue = found
        BojiHaptics.warning()
        if !reduceMotion {
            withAnimation(.linear(duration: 0.36)) { shake += 1 }
        }
        UIAccessibility.post(notification: .announcement, argument: message)
        if BojiKeyboardPresence.shared.visible {
            if found.isWeight { weightFocusRequest += 1 } else { amountFocusRequest += 1 }
        }
    }
}
private struct TrainingNumericInput125: UIViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let label: String
    let identifier: String
    var focusRequest = 0
    /// BUILD181 #2：这一格没填对，占位字变红（不改布局）。
    var alert = false
    var onEndEditing: (() -> Void)? = nil
    /// BUILD170：键盘上方「完成本组 / 保存目标」。
    var commitTitle: String? = nil
    var onCommit: (() -> Void)? = nil
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.keyboardType = .decimalPad; field.textAlignment = .center
        field.font = .monospacedDigitSystemFont(ofSize: 19, weight: .medium)
        field.adjustsFontForContentSizeCategory = true; field.textColor = .label
        field.autocorrectionType = .no; field.spellCheckingType = .no
        field.accessibilityLabel = label; field.accessibilityIdentifier = identifier
        field.text = text
        context.coordinator.applyPlaceholder(placeholder, alert: alert, to: field)
        _ = BojiKeyboardPresence.shared
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        context.coordinator.field = field
        // BUILD170：上一项 / 下一项在本页所有组的输入框之间按位置跳；「完成本组」直接提交这一组。
        field.inputAccessoryView = context.coordinator.makeBar(commitTitle: commitTitle)
        context.coordinator.barTitle = commitTitle
        return field
    }
    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.parent = self
        // 这一组完成 / 撤销后，工具条上的「完成本组」要跟着出现或消失。
        if context.coordinator.barTitle != commitTitle {
            context.coordinator.barTitle = commitTitle
            field.inputAccessoryView = context.coordinator.makeBar(commitTitle: commitTitle)
            // BUILD179 #6：完成一组时「收起键盘」和这里的工具条重载是同一帧发生的。
            // 原来立即 reloadInputViews()，会在键盘退场途中把工具条重新挂回去 →
            // 键盘没了，「↑ ↓ 收起」那一条却卡在屏幕最底下，切到别的页面也还在。
            // 现在推迟到下一轮，并且只有它仍是第一响应者、还在窗口里时才重载。
            DispatchQueue.main.async { [weak field] in
                guard let field, field.window != nil, field.isFirstResponder else { return }
                field.reloadInputViews()
            }
        }
        if field.text != text { field.text = text }
        // 提示值会随计划 / 上次记录变化，出错时变红：只在真的变了时才重设。
        context.coordinator.applyPlaceholder(placeholder, alert: alert, to: field)
        if context.coordinator.lastFocus != focusRequest {
            context.coordinator.lastFocus = focusRequest
            DispatchQueue.main.async { [weak field] in if field?.window != nil { field?.becomeFirstResponder() } }
        }
    }
    /// BUILD179 #6：输入框被移出页面（离开训练页、组被删除、卡片收起）时，如果它还是第一响应者，
    /// 它的键盘工具条会留在屏幕底部成为「孤儿」。拆除前先失焦并摘掉工具条。
    static func dismantleUIView(_ field: UITextField, coordinator: Coordinator) {
        if field.isFirstResponder { field.resignFirstResponder() }
        field.inputAccessoryView = nil
    }
    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: TrainingNumericInput125
        weak var field: UITextField?
        var lastFocus = 0
        var barTitle: String?
        private var lastPlaceholder: String?
        private var lastAlert = false
        init(_ parent: TrainingNumericInput125) { self.parent = parent }

        func applyPlaceholder(_ text: String, alert: Bool, to field: UITextField) {
            guard text != lastPlaceholder || alert != lastAlert || field.attributedPlaceholder == nil else { return }
            lastPlaceholder = text; lastAlert = alert
            field.attributedPlaceholder = NSAttributedString(string: alert ? "必填" : text, attributes: [
                .foregroundColor: alert ? UIColor.systemRed : UIColor.placeholderText
            ])
        }

        func makeBar(commitTitle: String?) -> UIToolbar {
            let bar = UIToolbar(frame: CGRect(x: 0, y: 0, width: 320, height: 44))
            bar.autoresizingMask = [.flexibleWidth]
            let ink = UIColor(BojiColor.textPrimary)
            let prev = UIBarButtonItem(image: UIImage(systemName: "chevron.up"), style: .plain, target: self, action: #selector(previous))
            prev.accessibilityLabel = "上一项"
            let next = UIBarButtonItem(image: UIImage(systemName: "chevron.down"), style: .plain, target: self, action: #selector(next))
            next.accessibilityLabel = "下一项"
            var items: [UIBarButtonItem] = [prev, next, UIBarButtonItem(systemItem: .flexibleSpace)]
            if let commitTitle {
                items.append(UIBarButtonItem(title: commitTitle, style: .done, target: self, action: #selector(commit)))
                items.append(UIBarButtonItem(systemItem: .fixedSpace))
            }
            // #12：「收起」改用闭包，不依赖 target-action。
            // UIBarButtonItem 的 target 是弱引用：LazyVStack 里动作卡被回收/重建、或只剩「收起」一项时
            // 工具条被重建后，旧 Coordinator 可能已释放，点「收起」就没有任何反应。
            // 这里直接让当前第一响应者失焦，不管工具条属于哪个输入框都一定能收起。
            let collapse = UIBarButtonItem(title: "收起", primaryAction: UIAction { _ in
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            })
            collapse.style = .plain
            items.append(collapse)
            items.forEach { $0.tintColor = ink }
            bar.items = items
            bar.sizeToFit()
            return bar
        }
        @objc func changed(_ field: UITextField) { parent.text = field.text ?? "" }
        func textFieldDidBeginEditing(_ field: UITextField) { field.selectAll(nil) }
        func textFieldDidEndEditing(_ field: UITextField) {
            parent.text = field.text ?? ""
            parent.onEndEditing?()
        }
        @objc func done() {
            field?.resignFirstResponder()
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
        @objc func commit() {
            // 只在当前确实显示「完成本组」时提交；已完成的组不会被这个按钮误撤销。
            guard parent.commitTitle != nil else { field?.resignFirstResponder(); return }
            if let field { parent.text = field.text ?? "" }
            parent.onCommit?()
        }
        @objc func previous() { move(by: -1) }
        @objc func next() { move(by: 1) }

        /// 收集当前窗口里所有组的输入框（标识以 set- 开头），按屏幕上的位置排序后前后跳。
        private func move(by step: Int) {
            guard let field, let window = field.window else { return }
            var all: [UITextField] = []
            func collect(_ view: UIView) {
                for sub in view.subviews {
                    if let text = sub as? UITextField, text.isEnabled, !text.isHidden, text.alpha > 0.01,
                       text.accessibilityIdentifier?.hasPrefix("set-") == true {
                        all.append(text)
                    }
                    collect(sub)
                }
            }
            collect(window)
            let sorted = all.sorted { a, b in
                let fa = a.convert(a.bounds, to: window), fb = b.convert(b.bounds, to: window)
                if abs(fa.midY - fb.midY) > 8 { return fa.midY < fb.midY }
                return fa.minX < fb.minX
            }
            guard let index = sorted.firstIndex(of: field) else { return }
            let target = index + step
            guard sorted.indices.contains(target) else {
                BojiHaptics.tick()
                return
            }
            BojiHaptics.selection()
            sorted[target].becomeFirstResponder()
        }
    }
}

/// BUILD182 #7：在本页所有组的输入框之间按屏幕位置找「下一个」。和键盘工具条的上一项 / 下一项是同一套规则。
enum TrainingFieldNavigator {
    static func fields(in window: UIWindow) -> [UITextField] {
        var all: [UITextField] = []
        func collect(_ view: UIView) {
            for sub in view.subviews {
                if let text = sub as? UITextField, text.isEnabled, !text.isHidden, text.alpha > 0.01,
                   text.accessibilityIdentifier?.hasPrefix("set-") == true {
                    all.append(text)
                }
                collect(sub)
            }
        }
        collect(window)
        return all.sorted { a, b in
            let fa = a.convert(a.bounds, to: window), fb = b.convert(b.bounds, to: window)
            if abs(fa.midY - fb.midY) > 8 { return fa.midY < fb.midY }
            return fa.minX < fb.minX
        }
    }

    /// 把光标移到 `identifier` 那一格之后的下一格。找不到（已经是最后一格）返回 false。
    @discardableResult
    static func focusField(after identifier: String) -> Bool {
        guard let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene }).flatMap(\.windows).first(where: \.isKeyWindow) else { return false }
        let sorted = fields(in: window)
        guard let index = sorted.firstIndex(where: { $0.accessibilityIdentifier == identifier }),
              sorted.indices.contains(index + 1) else { return false }
        return sorted[index + 1].becomeFirstResponder()
    }
}

private struct TrainingNumberStyle125: ViewModifier {
    var alert = false
    func body(content: Content) -> some View {
        content.font(.system(size: 17, weight: .medium, design: .rounded).monospacedDigit())
            .multilineTextAlignment(.center).textFieldStyle(.plain)
            .padding(.horizontal, 6).frame(maxWidth: .infinity, minHeight: 40)
            .background(BojiColor.brandMist.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
            // BUILD181 #2：出错描红用描边叠层，不占布局。
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color.red.opacity(alert ? 0.9 : 0), lineWidth: 1.5)
                    .background(Color.red.opacity(alert ? 0.06 : 0), in: RoundedRectangle(cornerRadius: 10))
                    .allowsHitTesting(false)
            }
            .animation(.easeOut(duration: 0.18), value: alert)
            .autocorrectionDisabled()
    }
}

/// BUILD181 #2：键盘此刻是否在屏幕上。出错时只有键盘本来开着才挪光标，避免主动弹键盘把列表顶起来。
/// 只在主线程读写（通知回调指定了 .main 队列）。
final class BojiKeyboardPresence {
    static let shared = BojiKeyboardPresence()
    private(set) var visible = false
    private var tokens: [NSObjectProtocol] = []
    private init() {
        let center = NotificationCenter.default
        tokens.append(center.addObserver(forName: UIResponder.keyboardWillShowNotification, object: nil, queue: .main) { [weak self] _ in
            self?.visible = true
        })
        tokens.append(center.addObserver(forName: UIResponder.keyboardWillHideNotification, object: nil, queue: .main) { [weak self] _ in
            self?.visible = false
        })
    }
}

struct WorkoutFinishReview125: View {
    let completed: Int
    let total: Int
    var durationText: String = "—"
    var volumeKG: Double = 0
    /// BUILD188 #3：本场的动作（逐个列出完成了几组，比一排方格更容易看出漏了哪个动作）。
    var exercises: [Exercise] = []
    var date: Date = Date()
    var customDurationMinutes: Binding<Int?>? = nil
    let confirm: () -> Void
    let cancel: () -> Void
    var onDiscard: (() -> Void)? = nil

    @Environment(\.bojiTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var finishing = false
    @State private var showDurationEditor = false

    private var allDone: Bool { total > 0 && completed >= total }
    private var remaining: Int { max(0, total - completed) }

    // BUILD196 #4：结束确认并进训练流程的同一层（不再单独弹 sheet）。
    // 版式：大标题 → 一行三个大数字（用时 / 组数 / 容量）→ 动作状态行（同 iCloud 页「资源服务器 ✓」）→ 底部「按住结束」。
    // 按住结束后不放彩纸，直接进完成页的训练小票。
    var body: some View {
        ZStack(alignment: .top) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    header
                    numbers
                    if customDurationMinutes != nil { durationAdjustCard }
                    if !exercises.isEmpty { exerciseRows }
                }
                .padding(.horizontal, 20)
                .padding(.top, 64)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .safeAreaInset(edge: .bottom) { bottomActions }
            .onAppear {
                if durationText == "未计时" {
                    showDurationEditor = true
                }
            }

            topBar
                .padding(.bottom, 10)
                .background {
                    BojiProgressiveTopFade()
                        .padding(.bottom, -10)
                }
        }
        .background(Color.appBackground.ignoresSafeArea())
    }

    private var topBar: some View {
        HStack {
            BojiGlassCircleButton(symbol: "chevron.down") {
                guard !finishing else { return }
                cancel()
            }
            .accessibilityLabel("再练一会儿")
            Spacer()
            if let onDiscard {
                Menu {
                    Button(role: .destructive) {
                        BojiHaptics.warning()
                        onDiscard()
                    } label: {
                        Label("舍弃本次训练", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .frame(width: 44, height: 44)
                        .bojiControlGlass(in: Circle(), interactive: true)
                }
                .disabled(finishing)
                .accessibilityLabel("更多")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(B182Eyebrow.date(date, long: true))
                .font(.footnote.weight(.medium))
                .foregroundStyle(BojiColor.textSecondary)
            Text(finishing ? "辛苦了" : "练完这一场？")
                .font(.largeTitle.weight(.bold))
                .foregroundStyle(BojiColor.textPrimary)
                .contentTransition(.opacity)
            Text(summaryLine)
                .font(.subheadline)
                .foregroundStyle(allDone ? BojiSemantic.success : BojiColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    /// 一行三个大数字。
    private var numbers: some View {
        HStack(alignment: .top, spacing: 0) {
            number("用时", durationText, "")
            divider
            number("组数", "\(completed)", "/ \(total)")
            divider
            number("容量", volumeKG > 0 ? Int(volumeKG.rounded()).formatted(.number.grouping(.automatic)) : "自重", volumeKG > 0 ? "kg" : "")
        }
        .padding(.vertical, 16)
        .bojiDS3Card()
    }

    private var divider: some View {
        Rectangle().fill(Color(uiColor: .separator)).frame(width: 1 / UIScreen.main.scale, height: 44)
    }

    private func number(_ label: String, _ value: String, _ unit: String) -> some View {
        VStack(spacing: 4) {
            Text(label)
                .font(.footnote)
                .foregroundStyle(BojiColor.textSecondary)
            BojiBigNumber(value: value, unit: unit, size: 28)
                .padding(.horizontal, 6)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var durationAdjustCard: some View {
        if let binding = customDurationMinutes {
            let current = binding.wrappedValue
            VStack(alignment: .leading, spacing: 12) {
                Button {
                    BojiHaptics.tick()
                    withAnimation(.smooth(duration: 0.22)) { showDurationEditor.toggle() }
                } label: {
                    HStack {
                        Label("调整本次训练时长", systemImage: "clock.arrow.circlepath")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                        Spacer()
                        Text(current.map { "\($0) 分钟" } ?? "自动计时")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(current != nil ? theme.accent : BojiColor.textSecondary)
                        Image(systemName: showDurationEditor ? "chevron.up" : "chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(BojiColor.textTertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if showDurationEditor {
                    let presets = [20, 30, 45, 60, 75, 90]
                    HStack(spacing: 8) {
                        ForEach(presets, id: \.self) { mins in
                            let selected = current == mins
                            Button {
                                BojiHaptics.selection()
                                binding.wrappedValue = mins
                            } label: {
                                Text("\(mins)分")
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(selected ? BojiColor.actionBlue : BojiColor.textPrimary)
                                    .frame(maxWidth: .infinity, minHeight: 34)
                                    .background(selected ? BojiColor.actionBlue.opacity(0.13) : BojiColor.subtleSurface, in: Capsule())
                                    .overlay(Capsule().strokeBorder(selected ? BojiColor.actionBlue.opacity(0.32) : Color.clear, lineWidth: 0.8))
                            }
                            .buttonStyle(.bojiTap)
                        }
                    }

                    HStack(spacing: 10) {
                        Button {
                            BojiHaptics.selection()
                            let base = current ?? 45
                            binding.wrappedValue = max(5, base - 5)
                        } label: {
                            Text("-5分")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .background(BojiColor.subtleSurface, in: Capsule())
                        }
                        .buttonStyle(.bojiTap)

                        Button {
                            BojiHaptics.selection()
                            let base = current ?? 45
                            binding.wrappedValue = min(360, base + 5)
                        } label: {
                            Text("+5分")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .background(BojiColor.subtleSurface, in: Capsule())
                        }
                        .buttonStyle(.bojiTap)

                        Spacer()
                        if current != nil {
                            Button("恢复自动计时") {
                                BojiHaptics.tick()
                                binding.wrappedValue = nil
                            }
                            .font(.caption.weight(.medium))
                            .foregroundStyle(BojiColor.textSecondary)
                        }
                    }
                }
            }
            .padding(14)
            .bojiDS3Card()
        }
    }

    /// 每个动作一行状态：做完是绿色对勾，没做完右侧红色「2/4 组」。
    private var exerciseRows: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(exercises.enumerated()), id: \.element.id) { index, exercise in
                let done = exercise.sets.filter(\.validCompletion).count
                let planned = exercise.sets.count
                HStack(spacing: 12) {
                    BojiPreviewExerciseThumb(exercise: exercise, index: index + 1, size: 40)
                    Text(exercise.displayName)
                        .font(.body)
                        .foregroundStyle(BojiColor.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    if planned > 0 && done >= planned {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 22))
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, BojiSemantic.success)
                            .accessibilityLabel("已完成")
                    } else {
                        Text("\(done)/\(planned) 组")
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .foregroundStyle(done == 0 ? BojiSemantic.danger : BojiSemantic.warning)
                    }
                }
                .frame(minHeight: 60)
                .overlay(alignment: .bottom) {
                    if index < exercises.count - 1 { ListRowHairline() }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, 16)
        .bojiDS3Card()
    }

    private var bottomActions: some View {
        VStack(spacing: 6) {
            BojiHoldToStartButton(
                title: finishing ? "辛苦了" : "按住  结束训练",
                accent: BojiColor.actionBlue,
                enabled: completed > 0 && !finishing,
                symbol: "flag.checkered",
                accessibilityText: "结束训练"
            ) {
                guard !finishing else { return }
                withAnimation(.easeOut(duration: 0.2)) { finishing = true }
                BojiPRCenter.shared.celebrateFinish(accent: theme.accent)
                DispatchQueue.main.asyncAfter(deadline: .now() + (reduceMotion ? 0.15 : 0.45)) { confirm() }
            }
            .accessibilityIdentifier("finish-review-confirm")
            Button {
                BojiHaptics.tick()
                cancel()
            } label: {
                Text("再练一会儿")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(BojiColor.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.bojiTap)
            .disabled(finishing)
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .background {
            LinearGradient(colors: [Color.appBackground.opacity(0), Color.appBackground], startPoint: .top, endPoint: .center)
                .ignoresSafeArea()
        }
    }

    private var summaryLine: String {
        if completed == 0 { return "还没有完成的组，先练一组再结束" }
        if allDone { return "计划里的每一组都完成了" }
        return "还有 \(remaining) 组没做，结束后不计入"
    }
}

struct WorkoutFacts125 {
    struct ExerciseFact: Identifiable { let id: UUID; let ordinal: Int; let name: String; let muscle: String; let completed: Int; let planned: Int }
    let exercises: [ExerciseFact]
    let completed: Int
    let planned: Int
    let volume: Double
    let reps: Int
    let seconds: Int
    let distanceKM: Double
    var registeredExercises: Int { exercises.filter { $0.completed > 0 }.count }
    init(_ log: DayLog) {
        exercises = log.exercises.enumerated().map { index, exercise in .init(id:exercise.id, ordinal:index+1, name:exercise.displayName, muscle:exercise.muscle, completed:exercise.sets.filter(\.validCompletion).count, planned:exercise.sets.count) }
        let valid = log.exercises.flatMap(\.sets).filter(\.validCompletion)
        completed = valid.count; planned = log.exercises.reduce(0) { $0 + $1.sets.count }
        volume = log.volume
        reps = valid.filter { $0.durationSeconds == nil }.reduce(0) { $0 + $1.reps }
        seconds = valid.reduce(0) { $0 + ($1.durationSeconds ?? 0) }
        distanceKM = valid.reduce(0) { $0 + ($1.distanceKM ?? 0) }
    }
}

struct WorkoutCelebration125: View {
    let facts: WorkoutFacts125
    let duration: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false
    var body: some View {
        VStack(spacing: 18) {
            BojiBrandMark(size: 62).padding(22)
                .background(BojiColor.brandMist, in: Circle())
                .overlay { Circle().stroke(ClubBrand.accent.opacity(0.2), lineWidth: 1) }
                .scaleEffect(appeared || reduceMotion ? 1 : 0.88)
            Text("辛苦了，训练已完成").font(.title2.weight(.semibold))
            Text("已保存，共完成 \(facts.completed) 组").font(.subheadline).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.flexible()),GridItem(.flexible()),GridItem(.flexible())],spacing:20) {
                fact("完成组", "\(appeared ? facts.completed : 0)", "组")
                fact("训练用时", duration, "")
                fact("登记动作", "\(facts.registeredExercises)", "项")
                if facts.distanceKM > 0 && facts.volume == 0 {
                    fact("有氧距离", facts.distanceKM.formatted(.number.precision(.fractionLength(2))), "km")
                    fact("运动计秒", BojiCardioMath.clockLabel(seconds: facts.seconds), "")
                    fact("平均配速", BojiCardioMath.paceLabel(durationSeconds: facts.seconds, distanceKM: facts.distanceKM), "min/km")
                } else {
                    fact("累计次数", "\(facts.reps)", "次")
                    fact("额外负重训练量", facts.volume.formatted(.number.precision(.fractionLength(0...1))), "kg×次")
                    fact(facts.distanceKM > 0 ? "有氧距离" : "计时动作", facts.distanceKM > 0 ? facts.distanceKM.formatted(.number.precision(.fractionLength(2))) : "\(facts.seconds)", facts.distanceKM > 0 ? "km" : "秒")
                }
            }.padding(.top,8)
        }.frame(maxWidth:.infinity).padding(.vertical,16)
            .onAppear { withAnimation(reduceMotion ? nil : .spring(duration:0.55, bounce:0.12)) { appeared = true } }
    }
    private func fact(_ title: String,_ value: String,_ unit: String) -> some View {
        VStack(spacing:5) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.system(size:22,weight:.semibold,design:.rounded).monospacedDigit()).contentTransition(.numericText()).lineLimit(1).minimumScaleFactor(0.65)
            Text(unit.isEmpty ? " " : unit).font(.caption2).foregroundStyle(.secondary)
        }.frame(maxWidth:.infinity)
    }
}

struct WorkoutCharts125: View {
    let facts: WorkoutFacts125
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showAll = false
    @State private var appeared = false
    private var muscles: [MusclePetal134] {
        Dictionary(grouping: facts.exercises, by: { $0.muscle.isEmpty ? "未标注" : $0.muscle })
            .map { MusclePetal134(name: $0.key, sets: $0.value.reduce(0) { $0 + $1.completed }) }
            .sorted { $0.name < $1.name }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ClubCard {
                Text("这次完成了多少").font(.title3.weight(.semibold))
                let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 20)) : AnyLayout(HStackLayout(spacing: 24))
                layout {
                    BojiRingGauge(progress: NativeData134.share(Double(facts.completed), total: Double(facts.planned)), tint: DataPalette134.blue, lineWidth: 12) {
                        VStack(spacing: 2) {
                            Text("\(facts.completed)").font(.system(size: 34, weight: .semibold, design: .rounded)).contentTransition(.numericText())
                            Text("完成组").font(.caption).foregroundStyle(.secondary)
                        }
                    }.frame(width: 128, height: 128)
                        .accessibilityElement(children: .ignore).accessibilityLabel("实际完成\(facts.completed)组，本次安排\(facts.planned)组")
                    VStack(alignment: .leading, spacing: 9) {
                        Text("本次安排 \(facts.planned) 组").font(.headline)
                        Text("\(max(0, facts.planned - facts.completed)) 组未完成").font(.subheadline).foregroundStyle(.secondary)
                        Text("只统计你已登记完成的组").font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(.vertical, 10)
            }
            ClubCard {
                HStack { Text("每个动作的完成情况").font(.title3.weight(.semibold)); Spacer() }
                Text("彩色为已完成，浅色底为本次安排。")
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(showAll ? facts.exercises : Array(facts.exercises.prefix(5))) { item in
                    VStack(alignment: .leading, spacing: 9) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(item.name).font(.subheadline.weight(.medium))
                            Spacer(minLength: 12)
                            Text("\(item.completed) / \(item.planned) 组").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        GeometryReader { geometry in
                            ZStack(alignment: .leading) {
                                Capsule().fill(BojiColor.brandMist)
                                Capsule().fill(DataPalette134.color(item.muscle).gradient)
                                    .frame(width: geometry.size.width * (appeared ? NativeData134.share(Double(item.completed), total: Double(item.planned)) : 0))
                            }
                        }.frame(height: 10)
                    }.padding(.vertical, 10).accessibilityElement(children: .combine)
                }
                if facts.exercises.count > 5 {
                    Button(showAll ? "收起动作" : "查看全部 \(facts.exercises.count) 个动作") {
                        withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) { showAll.toggle() }
                        BojiHaptics.selection()
                    }.font(.subheadline).frame(minHeight: 44)
                }
            }
            if muscles.contains(where: { $0.sets > 0 }) {
                ClubCard {
                    Text("这次练到了哪里").font(.title3.weight(.semibold))
                    MuscleFlower134(items: muscles)
                }
            }
        }
        .onAppear { withAnimation(reduceMotion ? nil : .smooth(duration: 0.5)) { appeared = true } }
    }
}

enum AIRunFailureText125 {
    static func message(code: String) -> String {
        switch code {
        case "invalid_output": return "AI 这次没有完整回复，请重试本条消息。已保存的记录仍在。"
        case "task_timeout", "UPSTREAM_TIMEOUT": return "这次回复等待较久，请稍后重试，输入已保留。"
        case "RESULT_PERSIST_FAILED", "RECOVERY_UNAVAILABLE": return "回复或部分操作暂未确认，请先查看原消息的操作回执。"
        case "UPSTREAM_REQUEST_REJECTED", "INVALID_RUN_REQUEST": return "引用或资料可能已更新，请刷新后重试。"
        default: return "这次回复暂未完成，输入已保留，请稍后重试。"
        }
    }
}

extension TrainingSetKind {
    /// 跨页面统一标签：正式组不额外标字母，其余统一成「W · 热身组」这种写法。
    /// 训练录入、完成页、记录页、报告页都读这一处，避免各写一套。
    var displayLabel: String { self == .working ? title : "\(letter)  \(title)" }

    /// 组类型颜色只作辅助，组号旁边总有字母（W / F / D）。
    var tint: Color {
        switch self {
        case .warmup: .orange
        case .working: .primary
        case .failure: .red
        case .dropSet: .blue
        }
    }
}

/// 点组号弹出的“选择组类型”面板：四种组、每行 ? 解释、底部删除组。
struct TrainingSetKindSheet: View {
    let current: TrainingSetKind?
    let number: Int
    let onSelect: (TrainingSetKind) -> Void
    let onDelete: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var explaining: TrainingSetKind?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(TrainingSetKind.allCases) { kind in
                        Button {
                            onSelect(kind)
                            dismiss()
                        } label: {
                            HStack(spacing: 14) {
                                Text(kind.letter)
                                    .font(.headline.monospacedDigit())
                                    .foregroundStyle(kind.tint)
                                    .frame(width: 24)
                                Text(kind.title).foregroundStyle(BojiColor.textPrimary)
                                Spacer(minLength: 8)
                                if (current ?? .working) == kind {
                                    Image(systemName: "checkmark").foregroundStyle(BojiColor.textSecondary)
                                }
                                Button {
                                    explaining = kind
                                } label: {
                                    Image(systemName: "questionmark.circle")
                                        .font(.body)
                                        .foregroundStyle(BojiColor.textTertiary)
                                        .frame(width: 36, height: 36)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.bojiTap)
                                .accessibilityLabel("\(kind.title)是什么")
                            }
                            .frame(minHeight: 44)
                        }
                    }
                }
                Section {
                    Button(role: .destructive) {
                        onDelete()
                        dismiss()
                    } label: {
                        Label("删除这组", systemImage: "trash")
                    }
                }
            }.clubSettingsListChrome()
            .navigationTitle("第 \(number) 组类型")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .alert(explaining?.title ?? "", isPresented: Binding(get: { explaining != nil }, set: { if !$0 { explaining = nil } })) {
                Button("知道了", role: .cancel) { explaining = nil }
            } message: {
                Text(explaining?.explanation ?? "")
            }
        }
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
    }
}

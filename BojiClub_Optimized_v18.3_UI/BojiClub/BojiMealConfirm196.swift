import SwiftUI

// MARK: - BUILD196 问题7：按住说话 → 确认卡
//
// 松手之后弹半屏「确认卡」：餐别+时间、食物 chips（可改名/加减份量/删除）、热量与三大营养素一览、主按钮「记下这餐」。
// 「展开详情」进入完整 MealEditorView。

/// 一次「记一餐」草稿：语音/文字/拍照/相册识别的产物，用户显式点主按钮才落库；改名与重算彼此解耦。
struct MealDraft196: Identifiable, Equatable {
    enum Origin: Equatable { case voice(String), text(String), photo, manual }

    var id = UUID()
    var date: Date
    var category: String
    var name: String
    var components: [FoodComponent] = []
    var fraction: Double = 1
    /// 没有逐项食材时的兜底总量。
    var fallbackCalories: Double = 0
    var fallbackProtein: Double = 0
    var fallbackCarbs: Double = 0
    var fallbackFat: Double = 0
    var sourceJobID: String?
    var photo: Data?
    var notes: [String] = []
    var origin: Origin
    /// 改名后是否还没有按「按新名字重新估算」重算过。
    var nameEdited = false

    var calories: Double { FoodComponent.total(\.calories, components: components, fraction: fraction, fallback: fallbackCalories) }
    var protein: Double { FoodComponent.total(\.protein, components: components, fraction: fraction, fallback: fallbackProtein) }
    var carbs: Double { FoodComponent.total(\.carbs, components: components, fraction: fraction, fallback: fallbackCarbs) }
    var fat: Double { FoodComponent.total(\.fat, components: components, fraction: fraction, fallback: fallbackFat) }

    static func == (a: MealDraft196, b: MealDraft196) -> Bool { a.id == b.id }

    /// 转成要落库的 `Meal`。
    func makeMeal() -> Meal {
        let finalName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return Meal(
            id: id,
            name: finalName.isEmpty ? "餐食" : String(finalName.prefix(100)),
            category: category,
            calories: calories, protein: protein, carbs: carbs, fat: fat,
            sourceAIJobID: sourceJobID,
            estimated: sourceJobID == nil ? nil : true,
            estimateNotes: notes.isEmpty ? nil : notes,
            components: components.isEmpty ? nil : components,
            consumedFraction: components.isEmpty ? nil : fraction,
            nutritionKnown: true
        )
    }
}

/// 松手说话之后要打开的确认卡路由。
struct MealVoiceDraftRoute196: Identifiable {
    let id = UUID()
    let date: Date
    let category: String
    let text: String
}

/// 识别状态：和「保存」解耦——只有 `.ready` 才允许点主按钮，草稿预览与可确认是两件事分开表达。
private enum MealDraftStage196: Equatable { case recognizing, ready, failed(String) }

/// BUILD196 问题7 §3.2：半屏确认卡。detent 建议 `.height(380)`（≥4 个 chips 或多餐时 `.height(460)`），可展开到 `.large`。
struct MealVoiceConfirmSheet196: View {
    let route: MealVoiceDraftRoute196
    var onSaved: (() -> Void)? = nil
    var onDismiss: () -> Void

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var ai: AIService
    @Environment(\.dismiss) private var dismiss

    @State private var draft: MealDraft196
    @State private var stage: MealDraftStage196 = .recognizing
    @State private var jobID: String?
    @State private var pollTask: Task<Void, Never>?
    @State private var showDetail = false
    @State private var saved = false
    @State private var editingComponentID: String?
    @State private var includeHydration = false
    @State private var hydrationTouched = false
    @State private var customHydrationML: Int? = nil

    private var hydrationEstimate: MealBeverageHydration219.Estimate? {
        guard stage == .ready, !ClubDates.isFuture(draft.date) else { return nil }
        return MealBeverageHydration219.estimate(
            mealName: draft.name,
            components: draft.components,
            fraction: draft.fraction,
            totalCalories: draft.calories
        )
    }

    private var hasRecentManualWater: Bool {
        MealBeverageHydration219.hasRecentManualWater(in: store.log(for: draft.date).diet218)
    }

    init(route: MealVoiceDraftRoute196, onSaved: (() -> Void)? = nil, onDismiss: @escaping () -> Void) {
        self.route = route
        self.onSaved = onSaved
        self.onDismiss = onDismiss
        _draft = State(initialValue: MealDraft196(date: route.date, category: route.category, name: "识别中…", origin: .voice(route.text)))
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: BojiDS3.Space.gap) {
                header
                transcriptRow
                chipsRow
                macroStrip
                if let est = hydrationEstimate {
                    MealHydrationLinkRow219(
                        estimate: est,
                        hasRecentManualWater: hasRecentManualWater,
                        isEnabled: Binding(
                            get: { includeHydration },
                            set: { newVal in
                                hydrationTouched = true
                                includeHydration = newVal
                            }
                        ),
                        customML: $customHydrationML,
                        isToday: ClubDates.calendar.isDateInToday(draft.date),
                        compact: true,
                        onLogWaterOnly: est.isPureWaterOnly ? { commitWaterOnly(est) } : nil
                    )
                }
                if !ai.routingConsentGranted {
                    FeatureAuthorizationNotice(topic: .cloudAI, detail: "开启云端 AI 后，可以把这段描述识别成一餐。也可以展开详情手动记录。")
                } else if case .failed(let message) = stage {
                    Text(message).font(.system(size: BojiDS.Size.footnote)).foregroundStyle(BojiSemantic.danger)
                }
                Spacer(minLength: 0)
                actionRow
            }
            .padding(.horizontal, BojiDS3.Space.page)
            .padding(.top, 10)
            .padding(.bottom, 14)
            .background { Color.appBackground.ignoresSafeArea() }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss(); onDismiss() } label: { Image(systemName: "xmark") }
                }
            }
            .sheet(isPresented: $showDetail) {
                MealEditorView(date: draft.date, category: draft.category,
                               prefilled: MealBatchSeed(item: AIBatchMeal(
                                   id: draft.id.uuidString, date: ClubDates.key(draft.date), category: draft.category,
                                   name: draft.name, notes: draft.notes, components: draft.components, estimated: true,
                                   calories: draft.calories, protein: draft.protein, carbs: draft.carbs, fat: draft.fat
                               ), sourceID: draft.sourceJobID ?? "voice-draft/\(draft.id.uuidString)")) {
                    onSaved?()
                    dismiss()
                    onDismiss()
                }
            }
        }
        .presentationDetents(sheetDetents)
        .presentationDragIndicator(.visible)
        .bojiSheetRadius(BojiDS3.Radius.cover)
        .bojiSheetBackground(.regularMaterial)
        .onAppear { startRecognition() }
        .bojiOnChange(of: ai.routingConsentGranted) { _, allowed in
            if allowed { startRecognition() }
        }
        .bojiOnChange(of: hydrationEstimate) { oldEst, newEst in
            guard let newEst else {
                includeHydration = false
                customHydrationML = nil
                return
            }
            if oldEst?.effectiveML != newEst.effectiveML {
                customHydrationML = nil
            }
            if !hydrationTouched {
                includeHydration = newEst.defaultEnabled && !hasRecentManualWater
            }
        }
        .onDisappear { pollTask?.cancel() }
    }

    private var sheetDetents: Set<PresentationDetent> {
        if let est = hydrationEstimate {
            let base: CGFloat = est.isPureWaterOnly ? 510 : (draft.components.count >= 4 ? 520 : 460)
            return [.height(base), .large]
        }
        return draft.components.count >= 4 ? [.height(460), .large] : [.height(380), .large]
    }

    // MARK: 顶部：餐别 + 时间

    private var header: some View {
        HStack {
            Menu {
                ForEach(MealCategorySuggestion.categories, id: \.self) { value in
                    Button(value) { draft.category = value }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(draft.category).font(.system(size: BojiDS.Size.body, weight: .semibold))
                    Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(BojiColor.textPrimary)
            }
            Text(ClubDates.calendar.isDateInToday(draft.date) ? "今天 \(Date().formatted(date: .omitted, time: .shortened))" : ClubDates.label(draft.date, format: "M月d日"))
                .font(.system(size: BojiDS.Size.body))
                .foregroundStyle(BojiColor.textSecondary)
            Spacer()
        }
    }

    private var transcriptRow: some View {
        HStack(alignment: .top, spacing: 8) {
            Text("“\(route.text)”")
                .font(.system(size: BojiDS.Size.footnote))
                .foregroundStyle(BojiColor.textSecondary)
                .lineLimit(2)
            Spacer(minLength: 4)
        }
    }

    // MARK: 食物 chips

    @ViewBuilder private var chipsRow: some View {
        if stage == .recognizing && draft.components.isEmpty {
            HStack(spacing: 8) {
                ForEach(0..<3, id: \.self) { _ in
                    Capsule().fill(BojiColor.subtleSurface).frame(width: 78, height: 36)
                        .overlay { ProgressView().controlSize(.mini) }
                }
            }
        } else if draft.components.isEmpty {
            Text(draft.name).font(.system(size: BojiDS.Size.headline, weight: .semibold)).foregroundStyle(BojiColor.textPrimary)
        } else {
            FlowWrapLayout196(spacing: 8) {
                ForEach(draft.components) { component in
                    mealChip(component)
                }
            }
        }
    }

    private func mealChip(_ component: FoodComponent) -> some View {
        Button {
            BojiHaptics.tick()
            editingComponentID = component.id
        } label: {
            HStack(spacing: 6) {
                Text(component.name).font(.system(size: 15, weight: .medium)).foregroundStyle(BojiColor.textPrimary).lineLimit(1)
                Text("\(Int(component.amount))\(component.unit)")
                    .font(.system(size: 13).monospacedDigit())
                    .foregroundStyle(BojiColor.textSecondary)
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(BojiColor.subtleSurface, in: Capsule())
        }
        .buttonStyle(.plain)
        .popover(isPresented: Binding(get: { editingComponentID == component.id }, set: { if !$0 { editingComponentID = nil } })) {
            chipEditor(component)
                .bojiAdaptation(popover: false)
        }
    }

    private func chipEditor(_ component: FoodComponent) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            TextField("食物名称", text: Binding(
                get: { component.name },
                set: { newValue in updateComponent(component.id) { $0.name = newValue } }
            )).font(.system(size: 17, weight: .semibold))
            HStack {
                Text("份量").foregroundStyle(BojiColor.textSecondary)
                Spacer()
                Stepper(value: Binding(
                    get: { component.amount },
                    set: { newValue in updateComponent(component.id) { $0.resize(to: max(1, newValue)) } }
                ), in: 1...2000, step: 10) {
                    Text("\(Int(component.amount))\(component.unit)").monospacedDigit()
                }
            }
            Button(role: .destructive) {
                draft.components.removeAll { $0.id == component.id }
                if draft.components.isEmpty {
                    draft.fallbackCalories = 0
                    draft.fallbackProtein = 0
                    draft.fallbackCarbs = 0
                    draft.fallbackFat = 0
                }
                editingComponentID = nil
            } label: { Label("删除这一项", systemImage: "trash") }
        }
        .padding(20)
        .frame(minWidth: 260)
    }

    private func updateComponent(_ id: String, _ apply: (inout FoodComponent) -> Void) {
        guard let index = draft.components.firstIndex(where: { $0.id == id }) else { return }
        apply(&draft.components[index])
    }

    // MARK: 热量 + 三大营养素

    private var macroStrip: some View {
        HStack {
            macroColumn(stage == .recognizing ? nil : draft.calories, unit: "千卡", label: "热量", big: true)
            macroColumn(stage == .recognizing ? nil : draft.protein, unit: "g", label: "蛋白", tint: BojiColor.macroProtein)
            macroColumn(stage == .recognizing ? nil : draft.carbs, unit: "g", label: "碳水", tint: BojiColor.macroCarbs)
            macroColumn(stage == .recognizing ? nil : draft.fat, unit: "g", label: "脂肪", tint: BojiColor.macroFat)
        }
    }

    private func macroColumn(_ value: Double?, unit: String, label: String, tint: Color? = nil, big: Bool = false) -> some View {
        VStack(spacing: 2) {
            Text(value == nil ? "—" : "\(Int(value!.rounded()))")
                .font(.system(size: big ? BojiDS.Size.largeTitle : BojiDS.Size.title, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(BojiColor.textPrimary)
            HStack(spacing: 4) {
                if let tint { Circle().fill(tint).frame(width: 6, height: 6) }
                Text("\(label) \(unit)").font(.system(size: BojiDS.Size.footnote)).foregroundStyle(BojiColor.textSecondary)
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: 按钮

    private var actionRow: some View {
        HStack(spacing: 10) {
            Button("展开详情") { showDetail = true }
                .buttonStyle(BojiButtonStyle(kind: .secondary))
            Button {
                commit()
            } label: {
                HStack(spacing: 6) {
                    if saved { ClubActivityMark(size: 16) }
                    Text("记下这餐")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(BojiButtonStyle(kind: .primary))
            .disabled(stage != .ready || saved)
        }
    }

    // MARK: 识别

    private func startRecognition() {
        guard jobID == nil, ai.routingConsentGranted else { return }
        let payload: [String: JSONValue] = [
            "source": .string("text"),
            "description": .string(String(route.text.prefix(200))),
            "meal_category": .string(route.category),
            "timeZone": .string(TimeZone.current.identifier)
        ]
        do {
            let id = try ai.submit(AIInput(kind: "food", date: ClubDates.key(route.date), payload: payload))
            jobID = id
            pollTask = Task { @MainActor in await pollJob(id) }
        } catch {
            stage = .failed(AppErrorText.message(error))
        }
    }

    private func pollJob(_ id: String) async {
        let deadline = Date().addingTimeInterval(30)
        while Date() < deadline, !Task.isCancelled {
            if let job = ai.job(id) {
                if job.status == "succeeded" {
                    guard let result = job.result, result.kind == "meal" || result.kind == "meal_batch",
                          result.is_food != false else {
                        stage = .failed("没能从这段话里识别出食物，去「展开详情」手动填写吧。")
                        return
                    }
                    if result.kind == "meal_batch", let meals = result.meals, !meals.isEmpty {
                        draft.components = meals.flatMap { $0.components ?? [] }
                        draft.fallbackCalories = meals.reduce(0) { $0 + $1.calories }
                        draft.fallbackProtein = meals.reduce(0) { $0 + $1.protein }
                        draft.fallbackCarbs = meals.reduce(0) { $0 + $1.carbs }
                        draft.fallbackFat = meals.reduce(0) { $0 + $1.fat }
                        draft.notes = meals.flatMap { $0.notes ?? [] }
                        if let firstName = meals.first?.name, !firstName.isEmpty {
                            draft.name = meals.count > 1 ? "\(firstName) 等 \(meals.count) 项" : firstName
                        }
                    } else {
                        draft.components = result.components ?? []
                        draft.fallbackCalories = result.calories ?? 0
                        draft.fallbackProtein = result.protein ?? 0
                        draft.fallbackCarbs = result.carbs ?? 0
                        draft.fallbackFat = result.fat ?? 0
                        draft.notes = result.notes
                    }
                    draft.sourceJobID = id
                    if draft.name == "识别中…" || draft.name.isEmpty {
                        draft.name = String(route.text.prefix(20))
                    }
                    stage = .ready
                    BojiHaptics.tick()
                    ClubAccessibility.announce("识别完成，请核对食物与份量。")
                    return
                }
                if ["failed", "deleted", "expired", "rejected"].contains(job.status) {
                    stage = .failed(job.error?.isEmpty == false ? job.error! : "识别没有完成，去「展开详情」手动填写吧。")
                    return
                }
            }
            try? await Task.sleep(for: .seconds(0.8))
        }
        if !Task.isCancelled { stage = .failed("识别服务等太久了，去「展开详情」手动填写吧。") }
    }

    // MARK: 保存（带 6 秒可撤销 Toast）

    private func commit() {
        guard stage == .ready, !saved else { return }
        saved = true
        let meal = draft.makeMeal()
        let handled = [draft.sourceJobID].compactMap { $0 }
        guard store.addMeal(meal, photo: draft.photo, on: draft.date, handledAIJobIDs: handled) else {
            saved = false
            return
        }
        BojiHaptics.success()
        for id in handled { ai.markConsumed(id) }
        let finalMealID = meal.sourceAIJobID != nil ? BojiStableID.uuid(for: "meal/\(meal.sourceAIJobID!)") : meal.id
        var linkedWaterML: Int? = nil
        if includeHydration, let est = hydrationEstimate {
            let ml = max(10, min(5000, customHydrationML ?? est.effectiveML))
            if store.recordLinkedMealWater219(mealID: finalMealID, ml: ml, label: est.sourceLabel, time: Date(), on: draft.date) {
                linkedWaterML = ml
            }
        }
        let undoDate = draft.date
        let kcalText = "\(Int(meal.calories.rounded())) 千卡"
        let detail = linkedWaterML.map { "\(kcalText)  已计饮水 +\($0) ml" } ?? kcalText
        BojiToastCenter.shared.show("已记录 \(meal.name)", detail: detail, kind: .record, duration: 6, actionTitle: "撤销") {
            store.removeMeal(finalMealID, on: undoDate)
        }
        onSaved?()
        dismiss()
        onDismiss()
    }

    private func commitWaterOnly(_ est: MealBeverageHydration219.Estimate) {
        guard stage == .ready, !saved else { return }
        let ml = max(10, min(5000, customHydrationML ?? est.effectiveML))
        let previousTotal = store.log(for: draft.date).diet218?.total ?? 0
        let goal = DietSchedule218(store.state.days).plan(draft.date).goal
        guard let entry = store.recordPureWaterFromRecognition219(ml: ml, label: est.sourceLabel, time: Date(), on: draft.date) else {
            let reason = store.takeMessage(fallback: "饮水未保存，请重试。")
            BojiToastCenter.shared.show("保存未完成", detail: reason, kind: .info, duration: 4)
            return
        }
        saved = true
        if let jobID = draft.sourceJobID { ai.markConsumed(jobID) }
        let newTotal = store.log(for: draft.date).diet218?.total ?? (previousTotal + ml)
        BojiHaptics.waterDrop(reachedGoal: goal > 0 && previousTotal < goal && newTotal >= goal)
        let undoDate = draft.date
        let owner = store.editingAccountID
        BojiToastCenter.shared.show("已记入饮水 +\(ml) ml", detail: est.sourceLabel, kind: .record, duration: 6, actionTitle: "撤销") {
            guard let owner else { return }
            var removed = entry
            removed.deleted = true
            _ = store.recordWater218(removed, on: undoDate, owner: owner, replacing: entry)
        }
        onSaved?()
        dismiss()
        onDismiss()
    }
}

/// 极简自动换行布局：chips 超出一行自动折到下一行，最多两行由外层 frame 限制。
struct FlowWrapLayout196: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x + size.width > maxWidth, x > 0 {
                x = 0; y += rowHeight + spacing; rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxWidth.isFinite ? maxWidth : x, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x: CGFloat = bounds.minX, y: CGFloat = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX {
                x = bounds.minX; y += rowHeight + spacing; rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: .unspecified)
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

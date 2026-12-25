import SwiftUI

struct AIBatchMeal: Identifiable, Codable, Equatable {
    var id: String
    var date: String
    var category: String
    var name: String
    var notes: [String]
    var components: [FoodComponent]
    var estimated: Bool
    var calories: Double
    var protein: Double
    var carbs: Double
    var fat: Double
}

struct MealBatchSeed {
    let item: AIBatchMeal
    let sourceID: String
    var invalidOriginalDate: String? = nil
}

enum MealBatchIdentity {
    static func sourceID(root: String, item: String) -> String { "meal-batch/\(root)/\(item)" }
    static func parentID(_ source: String) -> String? {
        let parts = source.split(separator: "/")
        guard parts.count == 3, parts[0] == "meal-batch", UUID(uuidString: String(parts[1])) != nil else { return nil }
        return String(parts[1])
    }
}

private struct SavedBatchMeal {
    let dateKey: String
    let meal: Meal
}

/// BUILD196: 批量保存的撤销令牌。本地定义、不依赖 AppStore.swift 的任何新增方法——
/// `AppStore`/`AIService` 目前只有公开的 `addMeal`/`removeMeal`/`markConsumed`，没有「取消已消费标记」
/// 和「移出 appliedAIJobs」的公开方法（这两个方法本该加在 AppStore.swift/AIService.swift 里，但因为
/// 本次工具限制没能落地，见 workspace/tmp/changes/impl-meal.md 第 3.1/3.2 节）。所以这里的撤销只做
/// 「把这条 Meal 从记录里删掉」这一件事：对用户可见的效果是真实的（撤销后这条记录确实消失），已知的
/// 局限是撤销之后不能用同一条识别任务再保存一次（需要重新说一遍/重新识别）。
private struct MealBatchUndoToken196 {
    let mealID: UUID
    let dateKey: String
}

struct MealBatchReviewView: View {
    let jobID: String
    var onFinished: (() -> Void)? = nil
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var ai: AIService
    @Environment(\.dismiss) private var dismiss
    @State private var editing: AIBatchMeal?
    @State private var skipping: AIBatchMeal?
    @State private var owner: Int?
    @State private var message: String?
    @State private var refreshing = false
    @State private var savingAll = false
    @State private var expandedIDs: Set<String> = []
    @State private var savedFeedback = 0
    // BUILD196: 全部保存前的行内改动——改名、份量倍数、取消勾选；均在保存那一刻才落库，不影响识别原始结果。
    @State private var nameOverrides: [String: String] = [:]
    @State private var fractionOverrides: [String: Double] = [:]
    @State private var excludedIDs: Set<String> = []
    @State private var hydrationOverrides: [String: Bool] = [:]
    @State private var hydrationMLOverrides: [String: Int] = [:]
    private var meals: [AIBatchMeal] { ai.job(jobID)?.result?.meals ?? [] }
    private var canAct: Bool { owner != nil && owner == store.editingAccountID && !store.hasAppliedAIJob(jobID) && ai.job(jobID)?.consumed != true }
    private func token(_ item: AIBatchMeal) -> String { MealBatchIdentity.sourceID(root: jobID, item: item.id) }
    private func handled(_ item: AIBatchMeal) -> Bool { store.hasAppliedAIJob(token(item)) }
    // BUILD196: 取消勾选的餐不计入"全部保存"，但仍留在列表里，随时可以再勾回来。
    private var pendingMeals: [AIBatchMeal] { meals.filter { !handled($0) && !excludedIDs.contains($0.id) } }
    private var remaining: Int { pendingMeals.count }
    private var pendingCalories: Double { pendingMeals.reduce(0) { $0 + $1.calories * (fractionOverrides[$1.id] ?? 1) } }
    private var savedRecords: [String: SavedBatchMeal] {
        var result: [String: SavedBatchMeal] = [:]
        for (key, log) in store.state.days {
            for meal in log.meals { if let id = meal.sourceAIJobID { result[id] = SavedBatchMeal(dateKey: key, meal: meal) } }
        }
        return result
    }

    private func displayName(_ item: AIBatchMeal) -> String { nameOverrides[item.id] ?? item.name }
    private func displayFraction(_ item: AIBatchMeal) -> Double { fractionOverrides[item.id] ?? 1 }
    private func nameBinding(_ item: AIBatchMeal) -> Binding<String> {
        Binding(get: { displayName(item) }, set: { nameOverrides[item.id] = $0 })
    }

    /// 识别出的日期可直接用（合法且不是未来）才允许一键保存；否则这餐需要单独核对日期。
    private func usableDate(_ item: AIBatchMeal) -> Date? {
        guard let parsed = ClubDates.date(fromKey: item.date), !ClubDates.isFuture(parsed) else { return nil }
        return parsed
    }

    var body: some View {
        let saved = savedRecords
        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: BojiSpace.sectionSpacing) {
                    summaryCard
                    if meals.isEmpty { emptyState }
                    ForEach(meals) { item in mealCard(item, saved: saved[token(item)]) }
                    if let description = ai.job(jobID)?.request.payload["description"]?.string, !description.isEmpty {
                        DisclosureGroup {
                            Text(description).font(.subheadline).foregroundStyle(BojiColor.textSecondary)
                                .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
                        } label: {
                            Label("对照原话", systemImage: "text.quote").bojiFont(.label).foregroundStyle(BojiColor.textSecondary)
                        }
                        .tint(BojiColor.textSecondary)
                        .padding(.horizontal, 4)
                    }
                    Color.clear.frame(height: 90).accessibilityHidden(true)
                }
                .padding(ClubUI.pageInset)
            }
            .background { ClubBackground() }
            .navigationTitle("核对识别结果")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("稍后") { dismiss() } } }
            .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
            .clubSuccessFeedback("已保存到饮食记录", trigger: savedFeedback)
            .sheet(item: $editing, onDismiss: finishIfComplete) { item in
                let parsed = ClubDates.date(fromKey: item.date)
                let usable = parsed.map { !ClubDates.isFuture($0) } == true
                let date = usable ? (parsed ?? Date()) : Date()
                let adjusted: AIBatchMeal = {
                    let mult = fractionOverrides[item.id] ?? 1
                    var copy = item
                    copy.name = nameOverrides[item.id] ?? item.name
                    if abs(mult - 1) > 0.001 {
                        copy.calories *= mult
                        copy.protein *= mult
                        copy.carbs *= mult
                        copy.fat *= mult
                        copy.components = item.components.map { comp in
                            var c = comp
                            c.resize(to: max(1, comp.amount * mult))
                            return c
                        }
                    }
                    return copy
                }()
                MealEditorView(date: date, category: adjusted.category, prefilled: MealBatchSeed(item: adjusted, sourceID: token(item), invalidOriginalDate: usable ? nil : item.date)) { editing = nil }
            }
            .confirmationDialog("跳过这餐？", isPresented: Binding(get: { skipping != nil }, set: { if !$0 { skipping = nil } }), titleVisibility: .visible) {
                Button("跳过，不登记", role: .destructive) {
                    guard canAct, let item = skipping else { return }
                    if store.handleMealRecognitionIDs([token(item)]) { skipping = nil; finishIfComplete() }
                    else { message = store.takeMessage(fallback: "处理状态未保存，请重试。") }
                }
                Button("取消", role: .cancel) { skipping = nil }
            } message: { Text("这餐不会进入饮食记录，其他餐不受影响。") }
            .alert("提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("知道了") { message = nil }
            } message: { Text(message ?? "") }
            .onAppear { owner = store.editingAccountID }
            .bojiOnChange(of: store.editingAccountID) { _, value in if value != owner { dismiss() } }
            .task(id: jobID) {
                guard !refreshing else { return }
                refreshing = true
                defer { refreshing = false }
                await ai.refreshMealBatch(jobID)
            }
        }
    }

    // MARK: 顶部概览：几餐、总热量、识别模型，一眼看完

    private var summaryCard: some View {
        ClubCard {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(remaining == 0 && !meals.isEmpty ? "全部处理完成" : "识别出 \(meals.count) 餐")
                        .bojiFont(.cardTitle)
                        .foregroundStyle(BojiColor.textPrimary)
                    Text(remaining == 0 ? "已保存的不会重复登记" : "还有 \(remaining) 餐待保存  约 \(Int(pendingCalories.rounded())) kcal")
                        .bojiFont(.label, monospacedDigits: true)
                        .foregroundStyle(BojiColor.textSecondary)
                }
                Spacer(minLength: 8)
                BojiAIJobModelBadge(jobID: jobID, compact: true)
            }
            ForEach(Array((ai.job(jobID)?.result?.notes ?? []).enumerated()), id: \.offset) { _, note in
                Text(note).font(.caption).foregroundStyle(BojiColor.textSecondary)
            }
        }
    }

    @ViewBuilder private var emptyState: some View {
        BojiEmptyState("暂无可保存的分餐", systemImage: "fork.knife", description: Text("请说清楚吃了什么、哪一餐；一次最多 6 餐。"))
        Button(action: refreshResult) {
            HStack(spacing: 8) {
                if refreshing { ClubActivityMark(size: 16) }
                Text(refreshing ? "正在查询结果…" : "重新查询识别结果")
            }
        }
        .buttonStyle(BojiButtonStyle(kind: .secondary))
        .disabled(refreshing)
    }

    // MARK: 单餐卡片：勾选 + 餐别 + 名称（可改）+ 热量 + 份量倍数 + 三大营养素；明细默认收起

    private func mealCard(_ item: AIBatchMeal, saved: SavedBatchMeal?) -> some View {
        let done = handled(item)
        let excluded = !done && excludedIDs.contains(item.id)
        let fraction = displayFraction(item)
        let portion = saved?.meal.consumedFraction ?? (done ? 1 : fraction)
        let components = saved?.meal.components ?? item.components
        let calories = (saved?.meal.calories ?? item.calories) * (done ? 1 : fraction)
        let protein = (saved?.meal.protein ?? item.protein) * (done ? 1 : fraction)
        let carbs = (saved?.meal.carbs ?? item.carbs) * (done ? 1 : fraction)
        let fat = (saved?.meal.fat ?? item.fat) * (done ? 1 : fraction)
        let expanded = expandedIDs.contains(item.id)
        let dateLabel = ClubDates.date(fromKey: saved?.dateKey ?? item.date).map { ClubDates.calendar.isDateInToday($0) ? "今天" : ClubDates.label($0, format: "M月d日") } ?? (saved?.dateKey ?? item.date)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                // BUILD196: 取消勾选 = 把这餐从"全部保存"排除，仍留在列表里，随时可再勾回。
                if !done {
                    Button {
                        BojiHaptics.selection()
                        if excluded { excludedIDs.remove(item.id) } else { excludedIDs.insert(item.id) }
                    } label: {
                        Image(systemName: excluded ? "circle" : "checkmark.circle.fill")
                            .foregroundStyle(excluded ? BojiColor.textTertiary : BojiColor.emerald)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(excluded ? "已取消勾选，不计入全部保存" : "已勾选，计入全部保存")
                }
                Text(saved?.meal.category ?? item.category)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(BojiColor.subtleSurface, in: Capsule())
                Text(dateLabel).font(.caption).foregroundStyle(BojiColor.textSecondary)
                if usableDate(item) == nil && !done {
                    Label("日期需确认", systemImage: "exclamationmark.circle").font(.caption2.weight(.semibold)).foregroundStyle(.orange)
                }
                Spacer()
                if done {
                    Label(saved == nil ? "已跳过" : "已保存", systemImage: saved == nil ? "minus.circle" : "checkmark.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(saved == nil ? BojiColor.textTertiary : BojiColor.emerald)
                } else {
                    // BUILD196-fix: 调整入口直接可见（原来藏在"···"的 Menu 里），不用再多点一层。
                    HStack(spacing: 4) {
                        Button { editing = item } label: {
                            Image(systemName: "slider.horizontal.3")
                                .foregroundStyle(BojiColor.textSecondary)
                                .frame(width: 32, height: 28)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("逐项调整")
                        Button(role: .destructive) { skipping = item } label: {
                            Image(systemName: "xmark")
                                .foregroundStyle(BojiColor.textSecondary)
                                .frame(width: 32, height: 28)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("跳过这餐")
                    }
                    .disabled(!canAct)
                }
            }
            HStack(alignment: .firstTextBaseline) {
                if done {
                    Text(saved?.meal.name ?? item.name)
                        .bojiFont(.exerciseName)
                        .foregroundStyle(BojiColor.textPrimary)
                        .lineLimit(2)
                } else {
                    // BUILD196: 行内改名，不用打开编辑器；改名不会重新触发识别。
                    TextField("餐食名称", text: nameBinding(item))
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .textFieldStyle(.plain)
                        .disabled(!canAct)
                }
                Spacer(minLength: 8)
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text("\(Int(calories.rounded()))").font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                    Text("kcal").font(.caption).foregroundStyle(BojiColor.textSecondary)
                }
                .foregroundStyle(BojiColor.textPrimary)
            }
            if !done {
                // BUILD196: 行内份量倍数，本地即时换算，不需要 AI。
                HStack(spacing: 10) {
                    Text("份量").font(.caption).foregroundStyle(BojiColor.textSecondary)
                    Stepper(value: Binding(get: { fraction }, set: {
                        fractionOverrides[item.id] = max(0.25, min(3, $0))
                        hydrationMLOverrides.removeValue(forKey: item.id)
                    }), in: 0.25...3, step: 0.25) {
                        Text("× \(fraction.formatted(.number.precision(.fractionLength(2))))")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(BojiColor.textPrimary)
                    }
                    .labelsHidden()
                    .fixedSize()
                    .disabled(!canAct)
                }
            }
            HStack(spacing: 8) {
                macroChip("蛋白", protein, BojiColor.macroProtein)
                macroChip("碳水", carbs, BojiColor.macroCarbs)
                macroChip("脂肪", fat, BojiColor.macroFat)
            }
            if !done && !excluded,
               let itemDate = usableDate(item),
               let est = MealBeverageHydration219.estimate(
                   mealName: displayName(item),
                   components: components,
                   fraction: fraction,
                   totalCalories: calories
               ) {
                let recentWater = MealBeverageHydration219.hasRecentManualWater(in: store.log(for: itemDate).diet218)
                let defaultOn = est.defaultEnabled && !recentWater
                MealHydrationLinkRow219(
                    estimate: est,
                    hasRecentManualWater: recentWater,
                    isEnabled: Binding(
                        get: { hydrationOverrides[item.id] ?? defaultOn },
                        set: { hydrationOverrides[item.id] = $0 }
                    ),
                    customML: Binding(
                        get: { hydrationMLOverrides[item.id] },
                        set: { hydrationMLOverrides[item.id] = $0 }
                    ),
                    isToday: ClubDates.calendar.isDateInToday(itemDate),
                    compact: true
                )
                .disabled(!canAct)
            }
            if !components.isEmpty || !item.notes.isEmpty {
                Button {
                    withAnimation(.snappy(duration: 0.22)) {
                        if expanded { expandedIDs.remove(item.id) } else { expandedIDs.insert(item.id) }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(expanded ? "收起明细" : "食物明细 \(components.count) 项")
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(BojiColor.textSecondary)
                }
                .buttonStyle(.bojiTap)
                if expanded {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(components.enumerated()), id: \.offset) { _, component in
                            HStack {
                                Text(component.name).font(.subheadline).foregroundStyle(BojiColor.textPrimary)
                                Spacer()
                                Text("\((component.amount * portion).formatted(.number.precision(.fractionLength(0...1))))\(component.unit)")
                                    .font(.subheadline.monospacedDigit()).foregroundStyle(BojiColor.textSecondary)
                                // BUILD178i：每一项也显示自己的热量与蛋白，不用整餐数字代替。
                                Text("\(Int((component.calories * portion).rounded())) kcal  蛋白 \(Int((component.protein * portion).rounded()))g")
                                    .font(.caption.monospacedDigit()).foregroundStyle(BojiColor.textTertiary)
                            }
                        }
                        ForEach(Array(item.notes.enumerated()), id: \.offset) { _, note in
                            Text(note).font(.footnote).foregroundStyle(BojiColor.textTertiary)
                        }
                    }
                    .padding(12)
                    .background(BojiColor.subtleSurface, in: RoundedRectangle(cornerRadius: BojiRadius.inner, style: .continuous))
                }
            }
        }
        .padding(BojiSpace.cardInset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .clubGlassEffect(in: RoundedRectangle(cornerRadius: BojiRadius.card, style: .continuous))
        .opacity(done ? 0.6 : (excluded ? 0.55 : 1))
    }

    private func macroChip(_ title: String, _ grams: Double, _ tint: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(tint).frame(width: 6, height: 6)
            Text(title).foregroundStyle(BojiColor.textSecondary)
            Text("\(Int(grams.rounded()))g").foregroundStyle(BojiColor.textPrimary)
        }
        .font(.caption.weight(.medium).monospacedDigit())
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(BojiColor.subtleSurface, in: Capsule())
    }

    // MARK: 底部：一键保存全部（主操作）

    @ViewBuilder private var bottomBar: some View {
        if !meals.isEmpty {
            VStack(spacing: 6) {
                if remaining > 0 {
                    Button(action: saveAll) {
                        HStack(spacing: 8) {
                            if savingAll { ClubActivityMark(size: 16) } else { Image(systemName: "checkmark") }
                            Text(remaining == meals.count ? "全部保存（\(remaining) 餐）" : "保存其余 \(remaining) 餐")
                        }
                    }
                    .buttonStyle(BojiButtonStyle(kind: .primary))
                    .disabled(!canAct || savingAll)
                    Text("可在每餐上直接改名、调份量，或取消勾选跳过")
                        .font(.caption2).foregroundStyle(BojiColor.textTertiary)
                } else {
                    Button("完成") { finishIfComplete(); if !canAct { dismiss() } }
                        .buttonStyle(BojiButtonStyle(kind: .primary))
                }
            }
            .padding(.horizontal, ClubUI.pageInset)
            .padding(.top, 10)
            .padding(.bottom, 8)
            .background(.regularMaterial)
        }
    }

    /// 一键保存全部未处理的分餐；行内改名/份量倍数在这里生效；日期无效/是未来日期的餐不自动保存。
    /// BUILD196-fix: 用公开的 `store.addMeal` 落库（不依赖未落地的 AppStore 扩展，见文件顶部
    /// `MealBatchUndoToken196` 的注释），保存后用 Toast 给一次性批量撤销。
    private func saveAll() {
        guard canAct, !savingAll else { return }
        savingAll = true
        defer { savingAll = false }
        var tokens: [MealBatchUndoToken196] = []
        var handledJobIDs: [String] = []
        var totalLinkedWaterML = 0
        var needsReview = 0
        for item in pendingMeals {
            guard let date = usableDate(item) else { needsReview += 1; continue }
            let fraction = displayFraction(item)
            let finalName = displayName(item).trimmingCharacters(in: .whitespacesAndNewlines)
            let sourceID = token(item)
            let meal = Meal(
                name: finalName.isEmpty ? "餐食" : String(finalName.prefix(100)),
                category: item.category,
                calories: item.calories * fraction, protein: item.protein * fraction,
                carbs: item.carbs * fraction, fat: item.fat * fraction,
                sourceAIJobID: sourceID,
                estimated: true,
                estimateNotes: item.notes.isEmpty ? nil : item.notes,
                components: item.components.isEmpty ? nil : item.components,
                consumedFraction: item.components.isEmpty ? nil : fraction,
                nutritionKnown: true
            )
            if store.addMeal(meal, photo: nil, on: date, handledAIJobIDs: [sourceID]) {
                // `addMeal` 在 `sourceAIJobID != nil` 时会把落库后的 id 重写成 `stableID("meal/\(jobID)")`，
                // 撤销要用这个最终 id，不能用 `meal.id`（本地初始随机值）。
                let finalID = BojiStableID.uuid(for: "meal/\(sourceID)")
                if let est = MealBeverageHydration219.estimate(
                    mealName: meal.name,
                    components: item.components,
                    fraction: fraction,
                    totalCalories: meal.calories
                ) {
                    let recentWater = MealBeverageHydration219.hasRecentManualWater(in: store.log(for: date).diet218)
                    let enabled = hydrationOverrides[item.id] ?? (est.defaultEnabled && !recentWater)
                    if enabled {
                        let ml = max(10, min(5000, hydrationMLOverrides[item.id] ?? est.effectiveML))
                        if store.recordLinkedMealWater219(mealID: finalID, ml: ml, label: est.sourceLabel, time: Date(), on: date) {
                            totalLinkedWaterML += ml
                        }
                    }
                }
                tokens.append(MealBatchUndoToken196(mealID: finalID, dateKey: ClubDates.key(date)))
                handledJobIDs.append(sourceID)
            } else {
                // 会员拦截、数值异常等：停在这里，把原因告诉用户，已保存的不回滚。
                message = store.takeMessage(fallback: "有一餐未能保存，请点它的调整按钮单独核对。")
                break
            }
        }
        if !tokens.isEmpty {
            BojiHaptics.success()
            savedFeedback &+= 1
            for id in handledJobIDs { ai.markConsumed(id) }
            let count = tokens.count
            let waterDetail: String? = totalLinkedWaterML > 0 ? "同步计入饮水 +\(totalLinkedWaterML) ml" : nil
            BojiToastCenter.shared.show("已记录 \(count) 餐", detail: waterDetail, kind: .record, duration: 6, actionTitle: "撤销") {
                for undoToken in tokens {
                    guard let date = ClubDates.date(fromKey: undoToken.dateKey) else { continue }
                    store.removeMeal(undoToken.mealID, on: date)
                }
            }
        }
        if needsReview > 0, message == nil {
            message = "有 \(needsReview) 餐的日期识别不完整，请点它的调整按钮确认日期后保存。"
        }
        finishIfComplete()
    }

    private func refreshResult() {
        guard !refreshing, owner != nil, owner == store.editingAccountID else { return }
        refreshing = true
        Task {
            defer { refreshing = false }
            await ai.refreshMealBatch(jobID)
        }
    }

    private func finishIfComplete() {
        guard canAct, !meals.isEmpty, remaining == 0 else { return }
        guard store.handleMealRecognitionIDs([jobID]) else { message = store.takeMessage(fallback: "完成状态未保存，请重试。"); return }
        ai.markConsumed(jobID)
        onFinished?(); dismiss()
    }
}

import SwiftUI

struct FoodComponent: Identifiable, Codable, Equatable {
    var id: String = UUID().uuidString
    var name: String
    var amount: Double
    var unit: String
    var calories: Double
    var protein: Double
    var carbs: Double
    var fat: Double
    var basis: String
    var details: [String]
    // Phase 3 evidence chain (optional for backward compatibility).
    var sourceKind: String? = nil
    var sourceRef: String? = nil
    var sourceDatabase: String? = nil
    var sourceVersion: String? = nil
    var confidenceLow: Double? = nil
    var confidenceHigh: Double? = nil
    var edibleGrams: Double? = nil
    var uncertaintyFlags: [String]? = nil
    var requiresReview: Bool? = nil
    var nutritionEngine: String? = nil

    /// Both meal entry and later editing use this derived total.
    static func total(_ key: KeyPath<FoodComponent, Double>, components: [FoodComponent],
                      fraction: Double, fallback: Double) -> Double {
        components.isEmpty ? fallback * fraction : components.reduce(0) { $0 + $1[keyPath: key] } * fraction
    }

    var valid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && amount > 0 &&
        [amount, calories, protein, carbs, fat].allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 10000 }
    }
    mutating func resize(to value: Double) {
        guard value.isFinite, value > 0, value <= 10000, amount > 0 else { return }
        let ratio = value / amount
        calories *= ratio; protein *= ratio; carbs *= ratio; fat *= ratio
        confidenceLow = confidenceLow.map { $0 * ratio }
        confidenceHigh = confidenceHigh.map { $0 * ratio }
        edibleGrams = edibleGrams.map { $0 * ratio }
        amount = value
    }

    var needsIdentityRematch: Bool {
        (uncertaintyFlags ?? []).contains("identity_changed_needs_rematch")
    }

    mutating func rename(to value: String) {
        guard value.trimmingCharacters(in: .whitespacesAndNewlines) != name.trimmingCharacters(in: .whitespacesAndNewlines) else { name = value; return }
        name = value
        // 不再把已有热量和三大营养素直接清零（否则用户再改重量会变成 0 × 比例 = 0，被迫全手动重填）；
        // 保留旧值作临时参考，同时标出「食物已更换，需重新匹配」，引导一键按新名称和份量 AI 重算。
        sourceKind = "estimate"; sourceRef = nil; sourceDatabase = nil; sourceVersion = nil
        confidenceLow = nil; confidenceHigh = nil; edibleGrams = nil; nutritionEngine = nil
        let hasExistingNutrition = [calories, protein, carbs, fat].contains { $0 > 0 }
        uncertaintyFlags = hasExistingNutrition ? ["identity_changed_needs_rematch"] : ["identity_changed_needs_rematch", "nutrition_unknown"]
        requiresReview = true
        details = ["名称已修改，可点下方「按新名称和份量重算营养」自动更新，或手动调整数值。"]
    }

    mutating func applyReestimatedNutrition(from result: AIResult, requestedAmount: Double) {
        let comps = result.components ?? []
        var newCalories = comps.isEmpty ? (result.calories ?? 0) : comps.reduce(0) { $0 + $1.calories }
        var newProtein = comps.isEmpty ? (result.protein ?? 0) : comps.reduce(0) { $0 + $1.protein }
        var newCarbs = comps.isEmpty ? (result.carbs ?? 0) : comps.reduce(0) { $0 + $1.carbs }
        var newFat = comps.isEmpty ? (result.fat ?? 0) : comps.reduce(0) { $0 + $1.fat }
        let ratio = (requestedAmount > 0 && amount > 0 && abs(amount - requestedAmount) > 0.01) ? (amount / requestedAmount) : 1.0
        newCalories *= ratio; newProtein *= ratio; newCarbs *= ratio; newFat *= ratio
        calories = max(0, newCalories)
        protein = max(0, newProtein)
        carbs = max(0, newCarbs)
        fat = max(0, newFat)
        basis = "described"
        if comps.count == 1, let single = comps.first {
            sourceKind = single.sourceKind ?? "estimate"
            sourceRef = single.sourceRef
            sourceDatabase = single.sourceDatabase
            sourceVersion = single.sourceVersion
            confidenceLow = single.confidenceLow.map { $0 * ratio }
            confidenceHigh = single.confidenceHigh.map { $0 * ratio }
            edibleGrams = single.edibleGrams.map { $0 * ratio }
            nutritionEngine = single.nutritionEngine
            let cleanedFlags = (single.uncertaintyFlags ?? []).filter { $0 != "identity_changed_needs_rematch" && $0 != "nutrition_unknown" }
            uncertaintyFlags = cleanedFlags.isEmpty ? nil : cleanedFlags
            requiresReview = cleanedFlags.isEmpty ? false : (single.requiresReview ?? false)
        } else {
            sourceKind = "estimate"; sourceRef = nil; sourceDatabase = nil; sourceVersion = nil
            confidenceLow = nil; confidenceHigh = nil; edibleGrams = nil; nutritionEngine = nil
            uncertaintyFlags = nil
            requiresReview = false
        }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let amountText = amount.formatted(.number.precision(.fractionLength(0...1)).grouping(.never))
        details = ["已按「\(trimmed) \(amountText)\(unit)」重新估算营养。"]
    }

    mutating func editNutrient(_ key: WritableKeyPath<FoodComponent, Double>, value: Double) {
        self[keyPath: key] = value
        sourceKind = "user_input"; sourceRef = nil; sourceDatabase = nil; sourceVersion = nil
        confidenceLow = nil; confidenceHigh = nil; nutritionEngine = nil
        uncertaintyFlags = ["manual_nutrient_entry"]
        requiresReview = true
    }
}

@MainActor
enum FoodComponentAIReestimator {
    struct ReestimateError: LocalizedError {
        let errorDescription: String?
    }

    static func reestimate(name: String, amount: Double, unit: String, ai: AIService) async -> Result<AIResult, ReestimateError> {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .failure(ReestimateError(errorDescription: "请先输入食物名称。"))
        }
        guard amount.isFinite, amount > 0, amount <= 10000 else {
            return .failure(ReestimateError(errorDescription: "请先填写有效的份量。"))
        }
        guard ai.routingConsentGranted else {
            return .failure(ReestimateError(errorDescription: "请先开启云端 AI 服务授权后再自动重算。"))
        }
        let amountText = amount.formatted(.number.precision(.fractionLength(0...1)).grouping(.never))
        let description = String("\(trimmed) \(amountText)\(unit)".prefix(200))
        let payload: [String: JSONValue] = [
            "source": .string("text"),
            "description": .string(description),
            "timeZone": .string(TimeZone.current.identifier)
        ]
        do {
            let id = try ai.submit(AIInput(kind: "food", date: ClubDates.key(Date()), payload: payload), forceNew: true)
            let deadline = Date().addingTimeInterval(30)
            while Date() < deadline, !Task.isCancelled {
                if let job = ai.job(id) {
                    if job.status == "succeeded" {
                        ai.markConsumed(id)
                        guard let result = job.result, result.kind == "meal",
                              (result.components?.isEmpty == false) || [result.calories, result.protein, result.carbs, result.fat].contains(where: { ($0 ?? 0) > 0 }) else {
                            return .failure(ReestimateError(errorDescription: "没能按「\(trimmed)」算出营养，换个常见名称试试或手动填写。"))
                        }
                        return .success(result)
                    }
                    if ["failed", "deleted", "expired", "rejected"].contains(job.status) {
                        ai.markConsumed(id)
                        let msg = AIVisibleError.message(code: job.errorCode, fallback: job.error) ?? "暂时未能重新估算，请稍后重试或手动填写。"
                        return .failure(ReestimateError(errorDescription: msg))
                    }
                }
                try? await Task.sleep(for: .milliseconds(250))
            }
            ai.markConsumed(id)
            return .failure(ReestimateError(errorDescription: "重新估算超时，请稍后再试或手动填写。"))
        } catch {
            return .failure(ReestimateError(errorDescription: AppErrorText.message(error)))
        }
    }
}

struct FoodCompositionEditor: View {
    @Binding var items: [FoodComponent]
    @Binding var fraction: Double
    @Binding var editingValid: Bool
    /// BUILD170：餐食详情页把份量放在单独的卡片里，这里可以不再重复。
    var showsPortion: Bool = true
    @EnvironmentObject private var ai: AIService
    @State private var invalidAmounts: Set<String> = []
    @State private var recomputingIDs: Set<String> = []
    @State private var recomputeErrors: [String: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            if showsPortion {
            Text("实际吃了多少").bojiFont(.cardTitle).foregroundStyle(BojiColor.textPrimary)
            // BUILD169：和拍照识别页共用同一个份量组件（原来这里是 ¼–全部，那边是 ½–双倍，两处不一致）。
            FoodPortionPicker(fraction: $fraction, components: items)
            }
            // BUILD169：每样食物一张圆角小卡（原来是一条条系统 DisclosureGroup + 分隔线，样式很旧）。
            Text("这一餐里有").font(.subheadline.weight(.semibold)).foregroundStyle(BojiColor.textSecondary)
            ForEach($items) { $item in
                let isRecomputing = recomputingIDs.contains(item.id)
                let trimmedName = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
                let needsRematch = item.needsIdentityRematch || item.calories <= 0
                DisclosureGroup {
                    VStack(spacing: 14) {
                        TextField("食物名称", text: Binding(get: { item.name }, set: {
                            recomputeErrors.removeValue(forKey: item.id)
                            item.rename(to: $0)
                        }))
                        HStack {
                            Text("整份份量")
                            Spacer()
                            FoodPortionField(item: $item) { valid in
                                if valid { invalidAmounts.remove(item.id) } else { invalidAmounts.insert(item.id) }
                                editingValid = invalidAmounts.isEmpty
                            }
                            Text(item.unit).foregroundStyle(.secondary)
                        }
                        if !trimmedName.isEmpty {
                            Button {
                                triggerReestimate(itemID: item.id, name: trimmedName, amount: item.amount, unit: item.unit)
                            } label: {
                                HStack(spacing: 6) {
                                    if isRecomputing {
                                        ProgressView().controlSize(.small)
                                    } else {
                                        Image(systemName: "sparkles")
                                            .font(.system(size: 13, weight: .semibold))
                                    }
                                    Text(isRecomputing
                                         ? "正在按新名称和份量估算…"
                                         : (needsRematch ? "按新名称和份量重算营养" : "按当前名称和份量重新估算"))
                                        .font(.subheadline.weight(.semibold))
                                }
                                .frame(maxWidth: .infinity, minHeight: 40)
                                .foregroundStyle(needsRematch ? Color.white : BojiColor.textPrimary)
                                .background(needsRematch ? BojiColor.actionBlue : BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(.bojiTap)
                            .disabled(isRecomputing || invalidAmounts.contains(item.id))
                        }
                        if let err = recomputeErrors[item.id] {
                            Text(err)
                                .font(.caption)
                                .foregroundStyle(.orange)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        nutrient("热量 kcal", value: Binding(get: { item.calories }, set: { item.editNutrient(\.calories, value: $0) }))
                        nutrient("蛋白质 g", value: Binding(get: { item.protein }, set: { item.editNutrient(\.protein, value: $0) }))
                        nutrient("碳水 g", value: Binding(get: { item.carbs }, set: { item.editNutrient(\.carbs, value: $0) }))
                        nutrient("脂肪 g", value: Binding(get: { item.fat }, set: { item.editNutrient(\.fat, value: $0) }))
                        ForEach(Array(item.details.enumerated()), id: \.offset) { _, detail in
                            Text(detail).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if let flags = item.uncertaintyFlags, !flags.isEmpty {
                            Text("需确认：" + flags.map(uncertaintyLabel).joined(separator: "、"))
                                .font(.caption).foregroundStyle(.orange)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if let database = item.sourceDatabase, !database.isEmpty {
                            Text("营养来源：" + (database == "USDA_FDC_SR_LEGACY" ? "USDA 食物成分参考库" : "参考营养库") + (item.sourceVersion.map { "（" + $0 + "）" } ?? ""))
                                .font(.caption).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if let low = item.confidenceLow, let high = item.confidenceHigh, low != high {
                            Text("估算区间：\((low * fraction).formatted(.number.precision(.fractionLength(0))))–\((high * fraction).formatted(.number.precision(.fractionLength(0)))) kcal")
                                .font(.caption).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        Button("移除这项食物", role: .destructive) { items.removeAll { $0.id == item.id } }
                            .buttonStyle(DestructiveButton()).disabled(items.count <= 1)
                    }.padding(.top, BojiSpace.workoutCardInset)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(item.name.isEmpty ? "新增食物" : item.name).font(.subheadline.weight(.semibold))
                            Text("\(item.amount.formatted(.number.precision(.fractionLength(0...1)))) \(item.unit)  \(item.basis == "assumed" ? "按常见做法估算" : item.basis == "user" ? "手动填写" : item.basis == "described" ? "文字描述估算" : "照片识别估算")")
                                .font(.caption).foregroundStyle(.secondary)
                            if item.requiresReview == true {
                                Text("来源/份量待确认").font(.caption2).foregroundStyle(.orange)
                            }
                        }
                        Spacer()
                        Text("\((item.calories * fraction).formatted(.number.precision(.fractionLength(0)))) kcal")
                            .font(.caption.monospacedDigit())
                    }
                }
                .tint(.primary)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(BojiColor.subtleSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            Menu {
                Button("补充食物或酱汁") { add(oil: false) }
                Button("补充食用油（默认 5 g，可修改）") { add(oil: true) }
            } label: { Label("补充食物 / 油 / 酱汁", systemImage: "plus.circle") }
                .buttonStyle(SecondaryButton())
                .disabled(items.count >= 20)
            Text("先看看原来的条目是不是已经算了油和酱")
                .font(.caption).foregroundStyle(.secondary)
        }.onAppear {
            // BUILD169：允许加量（最多 2 倍）。原来 >1 一律被重置成 1，拍照页选了「双倍」到这里就被改回去了。
            if !fraction.isFinite || fraction <= 0 || fraction > FoodPortionPicker.maximum { fraction = 1 }
        }.bojiOnChange(of: items.map(\.id)) { _, ids in
            invalidAmounts.formIntersection(Set(ids)); editingValid = invalidAmounts.isEmpty
        }
    }
    private func uncertaintyLabel(_ flag: String) -> String {
        switch flag {
        case "volume_requires_density": return "体积需密度才能换算质量"
        case "source_unverified": return "来源未验证"
        case "portion_requires_mass": return "按个/碗/份记录，质量未确认，营养为估算"
        case "portion_estimated": return "份量为估算"
        case "portion_total_not_per_100g": return "尚无每百克参考值"
        case "manual_nutrient_entry": return "营养已手动修改，请核对"
        case "identity_changed_needs_rematch": return "食物已更换，需重新匹配"
        case "nutrition_unknown": return "营养未知"
        case "added_fat_or_sauce_unknown": return "油/酱料未知"
        case "mixed_confirmed_and_estimated_mass": return "含估算份量"
        default: return flag
        }
    }

    private func nutrient(_ label: String, value: Binding<Double>) -> some View {
        HStack {
            Text(label); Spacer()
            TextField("0", value: value, format: .number.precision(.fractionLength(0...1)))
                .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
        }
    }
    private func add(oil: Bool) {
        items.append(FoodComponent(name: oil ? "食用油" : "", amount: oil ? 5 : 100, unit: "g",
            calories: oil ? 45 : 0, protein: 0, carbs: 0, fat: oil ? 5 : 0, basis: "user", details: []))
    }

    private func triggerReestimate(itemID: String, name: String, amount: Double, unit: String) {
        guard !recomputingIDs.contains(itemID) else { return }
        recomputingIDs.insert(itemID)
        recomputeErrors.removeValue(forKey: itemID)
        Task { @MainActor in
            defer { recomputingIDs.remove(itemID) }
            let outcome = await FoodComponentAIReestimator.reestimate(name: name, amount: amount, unit: unit, ai: ai)
            switch outcome {
            case .success(let result):
                guard let idx = items.firstIndex(where: { $0.id == itemID }) else { return }
                guard items[idx].name.trimmingCharacters(in: .whitespacesAndNewlines) == name else {
                    recomputeErrors[itemID] = "等待期间名称又改了，请重新点击估算。"
                    return
                }
                BojiHaptics.success()
                withAnimation(.snappy(duration: 0.25)) {
                    items[idx].applyReestimatedNutrition(from: result, requestedAmount: amount)
                }
            case .failure(let error):
                recomputeErrors[itemID] = error.errorDescription ?? "暂时未能重新估算，请稍后再试。"
            }
        }
    }
}

private struct FoodPortionField: View {
    @Binding var item: FoodComponent
    let validation: (Bool) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool
    private var value: Double? { Double(text.replacingOccurrences(of: ",", with: ".")) }
    private var valid: Bool { value.map { $0.isFinite && $0 > 0 && $0 <= 10000 } == true }
    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            TextField("份量", text: $text).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                .focused($focused).accessibilityLabel("\(item.name)整份份量")
            if !valid { Text("请输入大于 0、最多 10000 的份量").font(.footnote).foregroundStyle(.red) }
        }
        .onAppear { text = String(item.amount); validation(item.amount.isFinite && item.amount > 0 && item.amount <= 10000) }
        .bojiOnChange(of: text) { _, _ in
            validation(valid)
            if valid, let value { item.resize(to: value) }
        }
        .bojiOnChange(of: item.amount) { _, amount in if !focused { text = String(amount) } }
    }
}


/// Explicit whole-meal ratios update the draft only, without another model request.
enum MealCorrectionRules {
    static func explicitFraction(_ text:String) -> Double? {
        let value=text.trimmingCharacters(in:.whitespacesAndNewlines).replacingOccurrences(of:"。",with:"")
        if value.range(of:"^(?:这餐|这份|整餐|整份|我)?(?:实际)?(?:只)?吃了?(?:一半|半份|半餐|50[%％])$",options:.regularExpression) != nil { return 0.5 }
        if value.range(of:"^(?:这餐|这份|我)?(?:只)?吃了?(?:四分之一|25[%％])$",options:.regularExpression) != nil { return 0.25 }
        if value.range(of:"^(?:这餐|这份|我)?(?:只)?吃了?(?:四分之三|75[%％])$",options:.regularExpression) != nil { return 0.75 }
        return nil
    }
}


// MARK: - BUILD169：统一的「实际吃了多少」
/// 常用快捷项 + 5%–200% 连续滑杆，实时换算克数与热量。
/// 只吃了两小口时选「两口」（约 10%），不再只能从「一半」起选。
struct FoodPortionPicker: View {
    @Binding var fraction: Double
    let components: [FoodComponent]
    var fallbackCalories: Double = 0

    static let minimum = 0.05
    static let maximum = 2.0

    private struct Option: Identifiable {
        let value: Double
        let title: String
        var id: Double { value }
    }
    private let options: [Option] = [
        Option(value: 0.1, title: "两口"),
        Option(value: 0.25, title: "¼"),
        Option(value: 0.5, title: "一半"),
        Option(value: 0.75, title: "¾"),
        Option(value: 1.0, title: "全部"),
        Option(value: 1.5, title: "加量")
    ]

    /// 整份的可食重量（克）。只用确实知道的克数：数据库给的可食克数，或单位本身就是 g / ml；
    /// 不再把「1 个」「1 碗」一律按 100 g 算。
    static func fullGrams(_ components: [FoodComponent]) -> Double? {
        var total = 0.0
        for item in components {
            if let grams = item.edibleGrams, grams > 0 { total += grams; continue }
            let unit = item.unit.lowercased()
            if ["g", "克", "ml", "毫升"].contains(unit) { total += item.amount; continue }
            return nil
        }
        return total > 0 ? total : nil
    }

    private var fullCalories: Double {
        components.isEmpty ? fallbackCalories : components.reduce(0) { $0 + $1.calories }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                ForEach(options) { option in
                    let active = abs(fraction - option.value) < 0.02
                    Button {
                        BojiHaptics.selection()
                        withAnimation(.snappy(duration: 0.22)) { fraction = option.value }
                    } label: {
                        Text(option.title)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .foregroundStyle(active ? Color.white : BojiColor.textPrimary)
                            .background(active ? BojiColor.actionBlue : BojiColor.subtleSurface, in: Capsule())
                    }
                    .buttonStyle(.bojiTap)
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }

            Slider(value: Binding(get: { min(Self.maximum, max(Self.minimum, fraction)) },
                                  set: { fraction = ($0 * 20).rounded() / 20 }),
                   in: Self.minimum...Self.maximum)
                .tint(BojiColor.actionBlue)
                .accessibilityLabel("吃了多少")
                .accessibilityValue("\(Int((fraction * 100).rounded()))%")

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(Int((fraction * 100).rounded()))%")
                    .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(BojiColor.textPrimary)
                    .contentTransition(.bojiNumeric(value: fraction))
                if let grams = Self.fullGrams(components) {
                    Text("约 \(Int((grams * fraction).rounded())) g")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(BojiColor.textSecondary)
                }
                Spacer()
                Text("\(Int((fullCalories * fraction).rounded())) kcal")
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(BojiColor.textPrimary)
                    .contentTransition(.bojiNumeric(value: fullCalories * fraction))
            }
            .animation(.snappy(duration: 0.2), value: fraction)

            Text("按照片里整份算")
                .font(.caption)
                .foregroundStyle(BojiColor.textTertiary)
        }
    }
}


// MARK: - BUILD178i：单个食材的详情与编辑

struct BojiIdentifiedString: Identifiable, Hashable { let id: String }

/// 点「食材清单」里的某一项时打开：显示这一项自己的份量与营养（按「实际吃了多少」折算），可改名、改份量、改营养、删除。
struct FoodComponentDetailSheet: View {
    @Binding var item: FoodComponent
    let fraction: Double
    let canDelete: Bool
    let onDelete: () -> Void
    @EnvironmentObject private var ai: AIService
    @Environment(\.dismiss) private var dismiss
    @State private var amountText = ""
    @State private var recomputing = false
    @State private var recomputeError: String?
    @FocusState private var focused: Bool

    private var eaten: Double { max(0, fraction) }
    private var macroKcal: Double { max(1, item.protein * 4 + item.carbs * 4 + item.fat * 9) }

    var body: some View {
        let trimmedName = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let needsRematch = item.needsIdentityRematch || item.calories <= 0
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        TextField("食物名称", text: Binding(get: { item.name }, set: {
                            recomputeError = nil
                            item.rename(to: $0)
                        }))
                            .font(.title2.weight(.bold))
                            .focused($focused)
                        Text(basisText)
                            .font(.caption)
                            .foregroundStyle(BojiColor.textSecondary)
                    }

                    if !trimmedName.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Button {
                                triggerReestimate(name: trimmedName)
                            } label: {
                                HStack(spacing: 6) {
                                    if recomputing {
                                        ProgressView().controlSize(.small)
                                    } else {
                                        Image(systemName: "sparkles")
                                            .font(.system(size: 13, weight: .semibold))
                                    }
                                    Text(recomputing
                                         ? "正在按新名称和份量估算…"
                                         : (needsRematch ? "按新名称和份量重算营养" : "按当前名称和份量重新估算"))
                                        .font(.subheadline.weight(.semibold))
                                }
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .foregroundStyle(needsRematch ? BojiColor.invertedInk : BojiColor.textPrimary)
                                .background(needsRematch ? BojiColor.textPrimary : BojiColor.cardSurface, in: Capsule())
                            }
                            .buttonStyle(.bojiTap)
                            .disabled(recomputing || item.amount <= 0)
                            if let recomputeError {
                                Text(recomputeError)
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            }
                        }
                    }

                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(Int((item.calories * eaten).rounded()))")
                            .font(.system(size: 44, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(BojiColor.textPrimary)
                        Text("kcal").font(.headline).foregroundStyle(BojiColor.textSecondary)
                        Spacer()
                        if abs(eaten - 1) > 0.001 {
                            Text("按实际吃了 \(Int((eaten * 100).rounded()))% 折算")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                    }

                    HStack(spacing: 8) {
                        macroTile("蛋白质", item.protein * eaten, item.protein * 4 / macroKcal, BojiColor.macroProtein)
                        macroTile("碳水", item.carbs * eaten, item.carbs * 4 / macroKcal, BojiColor.macroCarbs)
                        macroTile("脂肪", item.fat * eaten, item.fat * 9 / macroKcal, BojiColor.macroFat)
                    }

                    VStack(spacing: 0) {
                        row("整份份量") {
                            HStack(spacing: 4) {
                                TextField("份量", text: $amountText)
                                    .keyboardType(.decimalPad)
                                    .multilineTextAlignment(.trailing)
                                    .frame(width: 90)
                                    .focused($focused)
                                    .bojiOnChange(of: amountText) { _, value in
                                        if let number = Double(value.replacingOccurrences(of: ",", with: ".")), number > 0, number <= 10000 {
                                            item.resize(to: number)
                                        }
                                    }
                                Text(item.unit).foregroundStyle(BojiColor.textSecondary)
                            }
                        }
                        Divider().padding(.leading, 16)
                        nutrientRow("热量", unit: "kcal", key: \.calories, digits: 0)
                        Divider().padding(.leading, 16)
                        nutrientRow("蛋白质", unit: "g", key: \.protein, digits: 1)
                        Divider().padding(.leading, 16)
                        nutrientRow("碳水", unit: "g", key: \.carbs, digits: 1)
                        Divider().padding(.leading, 16)
                        nutrientRow("脂肪", unit: "g", key: \.fat, digits: 1)
                    }
                    .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    Text("这里填整份，吃了多少在上一页调")
                        .font(.caption)
                        .foregroundStyle(BojiColor.textTertiary)

                    if !item.details.isEmpty || item.sourceDatabase != nil || item.uncertaintyFlags?.isEmpty == false || item.confidenceLow != nil {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("识别说明").font(.subheadline.weight(.semibold))
                            ForEach(Array(item.details.enumerated()), id: \.offset) { _, detail in
                                Text("  " + detail).font(.caption).foregroundStyle(BojiColor.textSecondary)
                            }
                            if let database = item.sourceDatabase, !database.isEmpty {
                                Text("营养来源：" + (database == "USDA_FDC_SR_LEGACY" ? "USDA 食物成分参考库" : "参考营养库") + (item.sourceVersion.map { "（" + $0 + "）" } ?? ""))
                                    .font(.caption).foregroundStyle(BojiColor.textSecondary)
                            }
                            if let low = item.confidenceLow, let high = item.confidenceHigh, low != high {
                                Text("估算区间：\(Int((low * eaten).rounded()))–\(Int((high * eaten).rounded())) kcal")
                                    .font(.caption).foregroundStyle(BojiColor.textSecondary)
                            }
                            if item.requiresReview == true {
                                Text("来源 / 份量待确认，建议核对后再保存").font(.caption).foregroundStyle(.orange)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .background(BojiColor.subtleSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }

                    if canDelete {
                        Button(role: .destructive) {
                            BojiHaptics.warning()
                            onDelete()
                            dismiss()
                        } label: {
                            Label("从这一餐里移除", systemImage: "trash")
                        }
                        .buttonStyle(BojiCanonicalButtonStyle(kind: .destructive, size: .regular, fillsWidth: true))
                    }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle("食材详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { focused = false; dismiss() }.fontWeight(.semibold)
                }
            }
            .onAppear { amountText = item.amount.formatted(.number.precision(.fractionLength(0...1)).grouping(.never)) }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var basisText: String {
        let source: String
        switch item.basis {
        case "assumed": source = "按常见做法估算"
        case "user": source = "手动填写"
        case "described": source = "文字描述估算"
        default: source = "照片识别估算"
        }
        return "整份 \(item.amount.formatted(.number.precision(.fractionLength(0...1)))) \(item.unit)  " + source
    }

    private func macroTile(_ title: String, _ grams: Double, _ share: Double, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(BojiColor.textSecondary)
            Text("\(grams.formatted(.number.precision(.fractionLength(0...1)))) g")
                .font(.headline.monospacedDigit()).foregroundStyle(BojiColor.textPrimary)
            Text("占热量 \(Int((share * 100).rounded()))%").font(.caption2).foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func row<Trailing: View>(_ title: String, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack {
            Text(title).font(.subheadline)
            Spacer()
            trailing()
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 50)
    }

    private func triggerReestimate(name: String) {
        guard !recomputing else { return }
        focused = false
        let requestedAmount = item.amount
        let unit = item.unit
        recomputing = true
        recomputeError = nil
        Task { @MainActor in
            defer { recomputing = false }
            let outcome = await FoodComponentAIReestimator.reestimate(name: name, amount: requestedAmount, unit: unit, ai: ai)
            switch outcome {
            case .success(let result):
                guard item.name.trimmingCharacters(in: .whitespacesAndNewlines) == name else {
                    recomputeError = "等待期间名称又改了，请重新点击估算。"
                    return
                }
                BojiHaptics.success()
                withAnimation(.snappy(duration: 0.25)) {
                    item.applyReestimatedNutrition(from: result, requestedAmount: requestedAmount)
                }
            case .failure(let error):
                recomputeError = error.errorDescription ?? "暂时未能重新估算，请稍后再试。"
            }
        }
    }

    private func nutrientRow(_ title: String, unit: String, key: WritableKeyPath<FoodComponent, Double>, digits: Int) -> some View {
        row(title) {
            HStack(spacing: 4) {
                TextField("0", value: Binding(get: { item[keyPath: key] }, set: { item.editNutrient(key, value: max(0, $0)) }),
                          format: .number.precision(.fractionLength(0...digits)))
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 90)
                    .focused($focused)
                Text(unit).foregroundStyle(BojiColor.textSecondary)
            }
        }
    }
}


// MARK: - v18.12：编辑食材明细（和拍照识别页同一套卡片）
//
// 原来的「编辑食材明细」是 BUILD169 的老页面：一串系统 DisclosureGroup，展开后是系统 TextField 和一颗红色大按钮，
// 和识别结果页（玻璃卡 + 图标格 + 一行一项 + 点开进「食材详情」）完全两种样子。
// 现在：顶部一张「这一餐」合计卡（大热量 + 三大营养素 + 实际吃了多少）→ 一张「食材清单」卡（和识别页同样的行，
// 点一行进同一个「食材详情」半屏；长按可移除）→ 两颗「补充食物 / 补充食用油」胶囊。
struct BojiMealCompositionSheet: View {
    @Binding var items: [FoodComponent]
    @Binding var fraction: Double
    @Binding var editingValid: Bool
    let onDone: () -> Void

    @State private var editingID: String?

    private func sum(_ key: KeyPath<FoodComponent, Double>) -> Double { items.reduce(0) { $0 + $1[keyPath: key] } * max(0, fraction) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    summaryCard
                    listCard
                    addRow
                    Text("先看看原来的条目是不是已经算了油和酱，避免重复加。")
                        .font(.caption)
                        .foregroundStyle(BojiColor.textTertiary)
                        .padding(.horizontal, 4)
                }
                .padding(.horizontal, BojiDS3.Space.page)
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle("食材明细")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { onDone() }.fontWeight(.semibold)
                }
            }
            .sheet(item: Binding(
                get: { editingID.flatMap { id in items.contains(where: { $0.id == id }) ? BojiIdentifiedString(id: id) : nil } },
                set: { editingID = $0?.id }
            )) { target in
                if let index = items.firstIndex(where: { $0.id == target.id }) {
                    FoodComponentDetailSheet(
                        item: $items[index],
                        fraction: fraction,
                        canDelete: items.count > 1,
                        onDelete: {
                            items.removeAll { $0.id == target.id }
                            editingID = nil
                        }
                    )
                }
            }
            .onAppear {
                if !fraction.isFinite || fraction <= 0 || fraction > FoodPortionPicker.maximum { fraction = 1 }
                // 份量在「食材详情」里校验，非法输入不会写回，这里始终可以点完成。
                editingValid = true
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private var summaryCard: some View {
        BojiGlassCard(radius: 22, padding: 16) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("这一餐")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(BojiColor.textSecondary)
                    Spacer()
                    Text("\(Int(sum(\.calories).rounded()))")
                        .font(.system(size: 30, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(BojiColor.textPrimary)
                        .contentTransition(.numericText())
                    Text("kcal").font(.subheadline.weight(.medium)).foregroundStyle(BojiColor.textSecondary)
                }
                HStack(spacing: 0) {
                    macro("蛋白质", sum(\.protein), BojiColor.macroProtein)
                    Rectangle().fill(BojiColor.divider).frame(width: 1, height: 28)
                    macro("碳水", sum(\.carbs), BojiColor.macroCarbs)
                    Rectangle().fill(BojiColor.divider).frame(width: 1, height: 28)
                    macro("脂肪", sum(\.fat), BojiColor.macroFat)
                }
                Rectangle().fill(BojiColor.divider).frame(height: ListMetrics.hairline)
                Text("实际吃了多少")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(BojiColor.textSecondary)
                FoodPortionPicker(fraction: $fraction, components: items)
            }
        }
    }

    private func macro(_ title: String, _ grams: Double, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(tint)
            Text("\(grams.formatted(.number.precision(.fractionLength(0...1)))) g")
                .font(.subheadline.weight(.bold).monospacedDigit())
                .foregroundStyle(BojiColor.textPrimary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
    }

    private var listCard: some View {
        BojiGlassCard(radius: 22, padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("食材清单")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(BojiColor.textSecondary)
                    Spacer()
                    Text("\(items.count) 项  点一项修改")
                        .font(.caption)
                        .foregroundStyle(BojiColor.textTertiary)
                }
                ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                    Button {
                        BojiHaptics.tick()
                        editingID = item.id
                    } label: {
                        row(item)
                    }
                    .buttonStyle(.bojiTap)
                    .contextMenu {
                        if items.count > 1 {
                            Button("从这一餐里移除", systemImage: "trash", role: .destructive) {
                                withAnimation(.snappy) { items.removeAll { $0.id == item.id } }
                            }
                        }
                    }
                    if idx < items.count - 1 {
                        Divider().overlay(BojiColor.divider).padding(.leading, 56)
                    }
                }
            }
        }
    }

    private func row(_ item: FoodComponent) -> some View {
        let name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(BojiColor.subtleSurface)
                .frame(width: 44, height: 44)
                .overlay {
                    Image(systemName: Self.symbol(for: name))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color(red: 0.32, green: 0.64, blue: 0.36))
                }
            VStack(alignment: .leading, spacing: 2) {
                Text(name.isEmpty ? "新增食物（点这里填）" : name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(name.isEmpty ? BojiColor.textTertiary : BojiColor.textPrimary)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text("\((item.amount * fraction).formatted(.number.precision(.fractionLength(0...1)))) \(item.unit)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(BojiColor.textSecondary)
                    if item.requiresReview == true || item.needsIdentityRematch {
                        Text(item.needsIdentityRematch ? "需重算" : "待确认")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(BojiSemantic.warning)
                    }
                }
            }
            Spacer(minLength: 8)
            Text("\(Int((item.calories * fraction).rounded())) kcal")
                .font(.subheadline.weight(.bold).monospacedDigit())
                .foregroundStyle(BojiColor.textPrimary)
            Image(systemName: "chevron.right")
                .font(.caption2.weight(.bold))
                .foregroundStyle(BojiColor.textTertiary)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    private var addRow: some View {
        HStack(spacing: 10) {
            Button {
                BojiHaptics.tick()
                add(oil: false)
            } label: {
                Label("补充食物", systemImage: "plus")
            }
            .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .regular, fillsWidth: true))
            Button {
                BojiHaptics.tick()
                add(oil: true)
            } label: {
                Label("加食用油 5 g", systemImage: "drop")
            }
            .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .regular, fillsWidth: true))
        }
        .disabled(items.count >= 20)
    }

    private func add(oil: Bool) {
        let item = FoodComponent(name: oil ? "食用油" : "", amount: oil ? 5 : 100, unit: "g",
                                 calories: oil ? 45 : 0, protein: 0, carbs: 0, fat: oil ? 5 : 0, basis: "user", details: [])
        withAnimation(.snappy) { items.append(item) }
        // 补充食物直接打开详情填名字；油已经填好了，不打扰。
        if !oil { editingID = item.id }
    }

    static func symbol(for name: String) -> String {
        if ["肉", "牛", "鸡", "肠", "鱼", "虾", "蛋"].contains(where: name.contains) { return "flame.fill" }
        if ["菜", "果", "蔬"].contains(where: name.contains) { return "leaf.fill" }
        if ["汤", "奶", "饮", "咖啡"].contains(where: name.contains) { return "cup.and.saucer.fill" }
        if name.contains("油") || name.contains("酱") { return "drop.fill" }
        return "takeoutbag.and.cup.and.straw.fill"
    }
}

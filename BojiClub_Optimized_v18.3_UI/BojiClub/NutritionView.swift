import SwiftUI
import ImageIO
import UIKit

struct NutritionView: View {
    @Binding var selectedDate: Date
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var ai: AIService
    @State private var pendingBatch: AILocalJob?
    private var pendingBatches: [AILocalJob] {
        ai.jobs.filter { $0.request.kind == "food" && $0.request.payload["mode"]?.string == "multiple" &&
            $0.status == "succeeded" && !$0.consumed && !store.hasAppliedAIJob($0.id) && $0.result?.meals?.isEmpty != true }
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var saveFeedback = 0
    @State private var recorder: MealEntryRequest?
    @State private var showHistory = false
    @State private var expandedMeals: Set<String> = []
    @State private var editing: MealNutritionEditRequest?
    @State private var deleting: MealNutritionEditRequest?
    private var log: DayLog { store.log(for: selectedDate) }
    private var target: NutritionTarget? { store.nutritionTarget(on: selectedDate) }
    private var categories: [String] {
        MealCategorySuggestion.categories + Set(log.meals.map(\.category)).subtracting(MealCategorySuggestion.categories).sorted()
    }
    private var recentDays: [Date] {
        (-6...0).compactMap { ClubDates.calendar.date(byAdding: .day, value: $0, to: selectedDate) }
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                dateNavigation
                if !pendingBatches.isEmpty {
                    ClubCard {
                        Text("继续未完成的分餐").bojiFont(.cardTitle).foregroundStyle(BojiColor.textPrimary)
                        ForEach(pendingBatches) { job in
                            Button { pendingBatch = job } label: {
                                HStack {
                                    let count = job.result?.meals?.filter { !store.hasAppliedAIJob(MealBatchIdentity.sourceID(root: job.id, item: $0.id)) }.count
                                    Text("\(job.request.date)  \(count.map { "\($0) 餐待处理" } ?? "查看分餐结果")").font(.subheadline)
                                    Spacer(); Image(systemName: "chevron.right")
                                }
                            }.buttonStyle(ClubActionButtonStyle(kind: .row)).tint(.primary)
                        }
                    }
                }
                dailySummary
                ClubContextualInsightStrip(date: selectedDate, kinds: [.nutrition])
                if !store.mealPlacementIssues.isEmpty { MealPlacementReviewCard() }
                HStack {
                    Text("这一天的餐食").bojiFont(.cardTitle).foregroundStyle(BojiColor.textPrimary)
                    Spacer()
                    Button { showHistory = true } label: { Label("历史", systemImage: "clock.arrow.circlepath") }.buttonStyle(SecondaryButton())
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: dynamicTypeSize.isAccessibilitySize ? 2 : 4), spacing: 8) {
                    ForEach(MealCategorySuggestion.categories, id: \.self) { category in
                        Button { recorder = MealEntryRequest(date: selectedDate, category: category) } label: {
                            VStack(spacing: 5) {
                                Text(category).font(.caption.weight(.medium))
                                Text(log.meals.filter { $0.category == category }.isEmpty ? "+ 记录" : "已记 \(log.meals.filter { $0.category == category }.map(\.calories).reduce(0, +).formatted(.number.precision(.fractionLength(0)))) kcal")
                                    .font(.caption).foregroundStyle(.secondary)
                            }.frame(maxWidth: .infinity).padding(.vertical, BojiSpace.general)
                                .background(ClubUI.insetSurface, in: RoundedRectangle(cornerRadius: ClubUI.controlRadius, style: .continuous))
                        }.buttonStyle(ClubMotionButton()).accessibilityLabel("记录\(category)")
                    }
                }
                if log.meals.isEmpty {
                    ClubCard { EmptyNote(title: "这一天还没有餐食记录", detail: "支持拍照识别、语音描述或手动记录。") }
                } else {
                    ForEach(categories.filter { category in log.meals.contains { $0.category == category } }, id: \.self) { category in
                        mealSection(category)
                    }
                }
                if !log.meals.isEmpty {
                    ClubCard {
                        Toggle("\(ClubDates.label(selectedDate))饮食已记完", isOn: Binding(get: { log.mealsComplete }, set: { _ = store.confirmMeals(on: selectedDate, complete: $0) }))
                        Text("确认今日餐食已记全；后续若增改餐食将自动重置此状态。").font(.footnote).foregroundStyle(.secondary)
                        if log.unknownNutritionMeals > 0 { Text("还有营养值未知的餐食，可补填后计入周报。").font(.footnote).foregroundStyle(.secondary) }
                    }
                }
                DisclosureGroup("目标与营养策略") {
                    NutritionStrategyCard(date: selectedDate).padding(.top, BojiSpace.general)
                }.font(.subheadline).tint(ClubBrand.accent)
                weeklyTrend
            }.padding(ClubUI.pageInset)
        }
        .safeAreaInset(edge: .bottom) {
            Button { recorder = MealEntryRequest(date: selectedDate) } label: {
                Label("记录饮食", systemImage: "plus").frame(maxWidth: .infinity, minHeight: 44)
            }.buttonStyle(PrimaryButton())
                .padding(.horizontal, ClubUI.pageInset).padding(.vertical, BojiSpace.tightRow)
                .background(Color.appBackground)
        }
        .clubSuccessFeedback("这一餐已保存到本机", trigger: saveFeedback)
        .bojiFeedback(.success, trigger: saveFeedback)
        .background { ClubBackground() }
        .navigationTitle("饮食").navigationBarTitleDisplayMode(.inline)
        .onAppear { if ClubDates.isFuture(selectedDate) { selectedDate=Date() } }
        .sheet(item: $recorder) { request in MealEditorView(date: request.date, category: request.category) { saveFeedback &+= 1 } }
        .sheet(item: $pendingBatch) { job in MealBatchReviewView(jobID: job.id) { saveFeedback &+= 1 } }
        .sheet(isPresented: $showHistory) { NutritionHistoryView(selectedDate: $selectedDate) }
        .sheet(item: $editing) { request in MealNutritionEditor(date: request.date, meal: request.meal) }
        .confirmationDialog("删除这条饮食记录？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("删除记录", role: .destructive) {
                BojiHaptics.warning()
                if let request = deleting { store.removeMeal(request.meal.id, on: request.date) }; deleting = nil
            }
        } message: { Text("当天营养汇总会随之更新，联网后同步到云端。") }
    }
    @ViewBuilder private var dateNavigation: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 12) {
                DatePicker("饮食日期", selection: $selectedDate, in: ...Date(), displayedComponents: .date)
                    .labelsHidden().frame(maxWidth: .infinity, alignment: .leading)
                HStack {
                    Button { moveDate(-1) } label: { Image(systemName: "chevron.left") }
                        .buttonStyle(ClubIconButtonStyle()).accessibilityLabel("前一天")
                    Spacer()
                    Button("今天") { selectedDate = Date() }.font(.subheadline.weight(.medium)).buttonStyle(ClubMotionButton())
                    Spacer()
                    Button { moveDate(1) } label: { Image(systemName: "chevron.right") }
                        .buttonStyle(ClubIconButtonStyle()).disabled(ClubDates.calendar.isDateInToday(selectedDate)).accessibilityLabel("后一天")
                }
            }
        } else {
HStack {
                    Button { moveDate(-1) } label: { Image(systemName: "chevron.left") }.buttonStyle(ClubIconButtonStyle()).accessibilityLabel("前一天")
                    DatePicker("饮食日期", selection: $selectedDate, in: ...Date(), displayedComponents: .date).labelsHidden().frame(maxWidth: .infinity)
                    Button { moveDate(1) } label: { Image(systemName: "chevron.right") }.buttonStyle(ClubIconButtonStyle()).disabled(ClubDates.calendar.isDateInToday(selectedDate)).accessibilityLabel("后一天")
                    Button("今天") { selectedDate = Date() }.font(.subheadline.weight(.medium)).buttonStyle(ClubMotionButton())
                }
        }
    }

    private var dailySummary: some View {
        let carbsTotal = log.knownMeals.reduce(0) { $0 + $1.carbs }
        let fatTotal = log.knownMeals.reduce(0) { $0 + $1.fat }
        return ClubCard {
            HStack(alignment: .firstTextBaseline) {
                Text("这一天，吃得怎么样").font(.title3.weight(.semibold))
                Spacer(minLength: 8)
                Text("已记 \(log.meals.count) 餐").font(.caption).foregroundStyle(.secondary)
            }
            if let target, target.generalGuidanceOnly != true {
                Text("热量参考 \(target.caloriesMin.formatted(.number.precision(.fractionLength(0))))–\(target.caloriesMax.formatted(.number.precision(.fractionLength(0)))) kcal")
                    .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }
            BojiMacroDonut(protein: log.protein, carbs: carbsTotal, fat: fatTotal,
                calorieProgress: (log.mealsComplete && log.knownMeals.count == log.meals.count && target?.generalGuidanceOnly != true && (target?.caloriesMax ?? 0) > 0) ? log.calories / (target?.caloriesMax ?? 1) : nil,
                centerTitle: "已记录热量", centerValue: log.knownMeals.isEmpty ? "—" : "\(log.calories.formatted(.number.precision(.fractionLength(0)))) kcal", size: 216)
                .frame(maxWidth: .infinity).padding(.vertical, 14)
            let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16)) : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
            layout {
                macroMetric("蛋白质", value: log.protein, color: DataPalette134.protein)
                macroMetric("碳水", value: carbsTotal, color: DataPalette134.carbs)
                macroMetric("脂肪", value: fatTotal, color: DataPalette134.fat)
            }
            Text("按供能算：蛋白和碳水 4 千卡/克，脂肪 9 千卡/克")
                .font(.caption).foregroundStyle(.secondary)
            if log.mealsComplete && log.knownMeals.count == log.meals.count && target?.generalGuidanceOnly != true && (target?.caloriesMax ?? 0) > 0 {
                Text("内圈为已记录热量相对参考上限的进度，不代表越满越好。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if log.unknownNutritionMeals > 0 {
                Label("另有 \(log.unknownNutritionMeals) 餐待补营养信息，未计入图表。", systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    private func macroMetric(_ name: String, value: Double, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Capsule().fill(color.opacity(0.7)).frame(width: 24, height: 4)
            DataMetric134(title: name, value: log.knownMeals.isEmpty ? "—" : value.formatted(.number.precision(.fractionLength(0...1))), unit: "g")
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private var weeklyTrend: some View {
        let bars = recentDays.map { date in
            let day = store.log(for: date)
            return BojiBarTrendChart.Bar(
                date: date,
                value: day.knownMeals.isEmpty ? nil : day.calories,
                metGoal: DashboardMetricProvider.nutritionStatus(day, target: store.nutritionTarget(on: date))
            )
        }
        return ClubCard {
            HStack {
                Text("近 7 天热量").bojiFont(.cardTitle).foregroundStyle(BojiColor.textPrimary)
                Spacer()

            }
            BojiBarTrendChart(bars: bars, target: nil, unit: "kcal")
            Text("截至所选日期：参考区间按各日版本核对").font(.caption).foregroundStyle(.secondary)
        }
    }
    private func mealSection(_ category: String) -> some View {
        let meals = log.meals.filter { $0.category == category }
        let knownMeals = meals.filter(\.hasNutrition)
        let expanded = expandedMeals.contains(category)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: reduceMotion ? 0 : 0.2)) {
                    if expanded { expandedMeals.remove(category) } else { expandedMeals.insert(category) }
                }
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    BojiAdaptiveGroup {
                        Text(category).font(.headline)
                        Spacer(minLength: 0)
                        Text(knownMeals.isEmpty ? "营养数据未知" : "\(knownMeals.reduce(0) { $0 + $1.calories }.formatted(.number.precision(.fractionLength(0)))) kcal")
                            .font(.subheadline.monospacedDigit()).foregroundStyle(BojiColor.textSecondary)
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            .font(.caption.weight(.semibold)).foregroundStyle(BojiColor.textTertiary)
                    }
                    Text(meals.map(\.name).joined(separator: "、"))
                        .font(.footnote).foregroundStyle(BojiColor.textSecondary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                }
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.bojiTap)
            .accessibilityIdentifier("meal-group-" + category)
            .accessibilityLabel("\(category)分组，\(expanded ? "收起" : "展开")")
            .accessibilityHint(meals.map(\.name).joined(separator: "、"))

            if expanded {
                ForEach(meals) { meal in
                    HStack(alignment: .top, spacing: 12) {
                        Button { editing = MealNutritionEditRequest(date: selectedDate, meal: meal) } label: {
                            HStack(alignment: .top, spacing: 12) {
                                MealThumbnail(meal: meal).frame(width: 64, height: 64).clipShape(RoundedRectangle(cornerRadius: BojiRadius.inner))
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(meal.name).font(.subheadline.weight(.medium)).multilineTextAlignment(.leading)
                                    Text(meal.hasNutrition ? "\(meal.calories.formatted(.number.precision(.fractionLength(0)))) kcal  蛋白质 \(meal.protein.formatted(.number.precision(.fractionLength(0...1)))) g" : "营养数据未知，轻点补填").font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                                    Text(meal.estimated == true ? "AI 估算（轻点修改）" : "手动记录（轻点修改）").font(.caption).foregroundStyle(.secondary)
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }
                        .buttonStyle(ClubMotionButton())
                        .accessibilityIdentifier("meal-edit-\(meal.id.uuidString)")
                        Button { deleting = MealNutritionEditRequest(date: selectedDate, meal: meal) } label: {
                            Image(systemName: "trash").font(.body).foregroundStyle(.secondary)
                        }
                        .buttonStyle(ClubIconButtonStyle())
                        .accessibilityIdentifier("meal-delete-\(meal.id.uuidString)")
                        .accessibilityLabel("删除\(meal.name)")
                    }.transition(ClubMotion.transition(reduced: reduceMotion))
                }
            }
            Divider().overlay(BojiColor.divider)
        }.clubMotion(value: meals.map(\.id))
    }
    private func moveDate(_ offset: Int) {
        if let next = ClubDates.calendar.date(byAdding:.day,value:offset,to:selectedDate), !ClubDates.isFuture(next) { selectedDate=next }
    }
}

private struct MealPlacementReviewCard: View {
    @EnvironmentObject private var store: AppStore
    @State private var owner: Int?
    @State private var error: String?
    var body: some View {
        ClubCard {
            Text("核对跨设备餐食日期").bojiFont(.cardTitle).foregroundStyle(BojiColor.textPrimary)
            Text("同一次识别在不同设备记到了不同日期，当前只计入一餐。选对日期后，其他设备也会同步这个选择。")
                .font(.footnote).foregroundStyle(.secondary)
            ForEach(store.mealPlacementIssues) { issue in
                VStack(alignment: .leading, spacing: 8) {
                    Text(issue.meal.name).font(.subheadline.weight(.semibold))
                    Text("当前记在 \(issue.date)").font(.caption).foregroundStyle(.secondary)
                    ForEach(issue.meal.placementConflictDates ?? [issue.date], id: \.self) { date in
                        Button("确认记在 \(date)") {
                            guard owner != nil, owner == store.editingAccountID else { return }
                            if !store.confirmMealPlacement(issue.id, currentDate: issue.date, destination: date) { error = store.takeMessage() }
                            else { error = nil }
                        }.buttonStyle(SecondaryButton())
                    }
                }
            }
            if let error { Text(error).font(.footnote).foregroundStyle(.red) }
        }.onAppear { owner = store.editingAccountID }
            .disabled(owner == nil || owner != store.editingAccountID)
    }
}

struct MealNutritionEditRequest: Identifiable {
    let id = UUID()
    let date: Date
    let meal: Meal
}

private struct MealThumbnail: View {
    let meal: Meal
    @EnvironmentObject private var store: AppStore
    @State private var image: UIImage?
    var body: some View {
        ZStack {
            BojiColor.textPrimary.opacity(0.04)
            if let image { Image(uiImage: image).resizable().scaledToFill() }
            else { Image(systemName: "fork.knife").font(.title3).foregroundStyle(.secondary) }
        }.clipped()
            .task(id: "\(meal.photoFilename ?? "")-\(store.photoChangeID)") {
                guard let file = store.photoFile(for: meal) else { image = nil; return }
                if let cached = BojiImagePipeline.shared.cachedThumbnail(at: file, maxPixelSize: 192) {
                    image = cached
                    return
                }
                let decoded = await BojiImagePipeline.shared.thumbnail(at: file, maxPixelSize: 192)
                guard !Task.isCancelled else { return }
                image = decoded
            }
    }
}

private struct NutritionHistoryView: View {
    @Binding var selectedDate: Date
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    private var dates: [String] { store.state.days.keys.filter { !(store.state.days[$0]?.meals.isEmpty ?? true) }.sorted(by: >) }
    var body: some View {
        ClubNavigationStack132 {
            List {
                if dates.isEmpty { BojiEmptyState("还没有饮食记录", systemImage: "fork.knife", description: Text("保存第一餐后，可以在这里回看。")) }
                ForEach(dates, id: \.self) { key in
                    if let date = ClubDates.date(fromKey: key), let log = store.state.days[key] {
                        Button { selectedDate = date; dismiss() } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(ClubDates.label(date, format: "yyyy年M月d日")).font(.subheadline.weight(.medium))
                                    Text("\(log.meals.count) 条餐食  \(log.knownMeals.isEmpty ? "营养数据未知" : "已知蛋白质 \(log.protein.formatted(.number.precision(.fractionLength(0...1)))) g")").font(.caption).foregroundStyle(.secondary)
                                    if log.unknownNutritionMeals > 0 { Text("\(log.unknownNutritionMeals) 餐待补填营养数据").font(.footnote).foregroundStyle(.secondary) }
                                }
                                Spacer()
                                Text(log.knownMeals.isEmpty ? "—" : "\(log.calories.formatted(.number.precision(.fractionLength(0)))) kcal").font(.caption.monospacedDigit())
                            }
                        }.buttonStyle(ClubActionButtonStyle(kind: .row)).tint(ClubBrand.accent)
                    }
                }
            }.clubListSurface().navigationTitle("饮食历史").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
    }
}

struct MealNutritionEditor: View {
    let date: Date
    @State var meal: Meal
    @State private var items: [FoodComponent]
    @State private var fraction: Double
    @State private var photo: Data?
    /// Snapshot at open time; only fields changed from this base are written.
    private let original: Meal
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var error: String?
    @State private var confirmUnknown = false
    @State private var confirmDelete = false
    @State private var portionInputsValid = true
    @State private var editingMacros = false
    @FocusState private var titleFocused: Bool
    init(date: Date, meal: Meal) {
        self.date = date
        self.original = meal
        _meal = State(initialValue: meal)
        _items = State(initialValue: meal.components ?? [])
        _fraction = State(initialValue: meal.consumedFraction ?? 1)
    }
    private var categories: [String] { Array(Set(["早餐", "午餐", "晚餐", "加餐", meal.category])).sorted() }
    private func total(_ key: KeyPath<FoodComponent, Double>, fallback: Double) -> Double {
        FoodComponent.total(key, components: items, fraction: fraction, fallback: fallback)
    }
    private var valid: Bool {
        portionInputsValid && !meal.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && meal.name.count <= 100 && items.allSatisfy(\.valid) &&
        [total(\.calories, fallback: meal.calories), total(\.protein, fallback: meal.protein), total(\.carbs, fallback: meal.carbs), total(\.fat, fallback: meal.fat)].allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 100000 }
    }
    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                // BUILD170：和拍照识别后的核对页同一套结构与顺序——
                // 贴纸舞台 → 居中菜名 → 膳食结构 → 本餐营养点评 → 实际吃了多少 → 食材清单 → 餐别。
                VStack(spacing: 12) {
                    photoStage
                    nameStage
                    BojiGlassCard {
                        VStack(alignment: .leading, spacing: 10) {
                            DatePicker("实际用餐时间", selection: Binding(get: {
                                DietClock218.time(meal.eatenMinute218 ?? DietClock218.minute(meal.loggedAt ?? Date()), on: date) ?? date
                            }, set: { chosen in
                                meal.eatenMinute218 = DietClock218.minute(chosen)
                                meal.eatenAt218 = DietClock218.time(DietClock218.minute(chosen), on: date)
                            }), displayedComponents: .hourAndMinute)
                            Button(meal.eatenAt218 == nil ? "使用所示时间" : "取消指定时间") {
                                if meal.eatenAt218 == nil {
                                    let minute = DietClock218.minute(meal.loggedAt ?? Date())
                                    meal.eatenMinute218 = minute
                                    meal.eatenAt218 = DietClock218.time(minute, on: date)
                                } else { meal.eatenAt218 = nil; meal.eatenMinute218 = nil }
                            }.font(.footnote)
                        }
                    }
                    dietaryStructureCard
                    if editingMacros || items.isEmpty {
                        macroSummaryCard
                    }
                    adviceCard
                    if !items.isEmpty {
                        BojiGlassCard(radius: 22, padding: 16) {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("你实际吃了多少？")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(BojiColor.textSecondary)
                                FoodPortionPicker(fraction: $fraction, components: items, fallbackCalories: meal.calories)
                            }
                        }
                        BojiGlassCard(radius: 22, padding: 16) {
                            VStack(alignment: .leading, spacing: 12) {
                                Text("食材清单")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(BojiColor.textSecondary)
                                FoodCompositionEditor(items: $items, fraction: $fraction, editingValid: $portionInputsValid, showsPortion: false)
                            }
                        }
                    }
                    categoryCard
                    if let error {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(BojiColor.actionRed)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 4)
                    }
                    deleteButton
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 90)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle("餐食详情")
            .navigationBarTitleDisplayMode(.inline)
            .task { photo = store.photoData(for: meal) }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let hasPositive = [total(\.calories,fallback:meal.calories),total(\.protein,fallback:meal.protein),total(\.carbs,fallback:meal.carbs),total(\.fat,fallback:meal.fat)].contains(where:{$0>0})
                        let hasKnownZeroItem = !items.isEmpty && !items.allSatisfy({ ($0.uncertaintyFlags ?? []).contains("nutrition_unknown") })
                        if hasPositive || hasKnownZeroItem || (meal.hasNutrition && meal.sourceAIJobID != nil) { save(unknown:false) }
                        else { confirmUnknown=true }
                    }.disabled(!valid)
                }
            }
            .clubKeyboardDone()
            .confirmationDialog("这餐还没有营养数据",isPresented:$confirmUnknown,titleVisibility:.visible) {
                Button("保存并标记营养数据未知") { save(unknown:true) }
                Button("继续填写",role:.cancel) { }
            }
            .confirmationDialog("删除这条饮食记录？", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("删除记录", role: .destructive) {
                    BojiHaptics.warning()
                    store.removeMeal(meal.id, on: date)
                    dismiss()
                }
                Button("取消", role: .cancel) {}
            }
        }
    }

    // MARK: - 顶部抠图舞台（与新建餐食的核对页同一套视觉）

    @ViewBuilder
    private var photoStage: some View {
        if let photo {
            ZStack {
                RadialGradient(colors: [Color.orange.opacity(0.08), Color.primary.opacity(0.02), Color.clear],
                               center: .center, startRadius: 16, endRadius: 125)
                    .frame(height: 195)
                FoodCutoutView(data: photo, backdrop: false, height: 185)
                    .frame(width: 185, height: 185)
                    .shadow(color: .black.opacity(0.14), radius: 14, y: 6)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 4)
        } else {
            ZStack {
                Circle().fill(BojiColor.subtleSurface).frame(width: 88, height: 88)
                Image(systemName: "fork.knife.circle.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(BojiColor.textPrimary)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 8)
        }
    }

    // MARK: - 名称与餐别

    private var nameStage: some View {
        VStack(spacing: 6) {
            ZStack {
                TextField("输入餐食名称", text: $meal.name)
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .multilineTextAlignment(.center)
                    .focused($titleFocused)
                    .padding(.horizontal, 42)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("meal-name-field")
                HStack {
                    Spacer()
                    Button {
                        BojiHaptics.tick()
                        titleFocused = true
                    } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(BojiColor.actionBlue)
                            .frame(width: 28, height: 28)
                            .background(BojiColor.actionBlue.opacity(0.12), in: Circle())
                    }
                    .buttonStyle(.bojiTap)
                }
                .padding(.horizontal, 12)
            }
            HStack(spacing: 6) {
                Text(ClubDates.label(date))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(BojiColor.textSecondary)
                if meal.estimated == true {
                    Text("照片估算，数字可以直接改")
                        .font(.caption)
                        .foregroundStyle(BojiColor.textTertiary)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// 与识别页「膳食结构」卡一致：大号热量 + 宏量环 + 三列占比。点一下展开数值编辑。
    private var dietaryStructureCard: some View {
        let kcal = total(\.calories, fallback: meal.calories)
        let carb = total(\.carbs, fallback: meal.carbs)
        let fat = total(\.fat, fallback: meal.fat)
        let pro = total(\.protein, fallback: meal.protein)
        let sum = max(1, carb * 4 + fat * 9 + pro * 4)
        let carbPct = Int((carb * 4 / sum * 100).rounded())
        let fatPct = Int((fat * 9 / sum * 100).rounded())
        let proPct = max(0, 100 - carbPct - fatPct)
        return Button {
            BojiHaptics.tick()
            withAnimation(.snappy) { editingMacros.toggle() }
        } label: {
            BojiGlassCard(radius: 22, padding: 16) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("膳食结构")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(BojiColor.textSecondary)
                        Spacer()
                        Image(systemName: editingMacros ? "chevron.down" : "chevron.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(BojiColor.textTertiary)
                    }
                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .firstTextBaseline, spacing: 4) {
                                Text("\(Int(kcal.rounded()))")
                                    .font(.system(size: 38, weight: .black, design: .rounded).monospacedDigit())
                                    .foregroundStyle(BojiColor.textPrimary)
                                Text("kcal")
                                    .font(.headline.weight(.bold))
                                    .foregroundStyle(BojiColor.textPrimary)
                            }
                            Text("食物热量")
                                .font(.caption)
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                        Spacer()
                        MealMacroDonutRing(carbsGrams: carb, fatGrams: fat, proteinGrams: pro, size: 58)
                    }
                    Divider().overlay(BojiColor.divider)
                    HStack(spacing: 0) {
                        macroPercent("碳水 \(carbPct)%", "\(Int(carb.rounded())) g", BojiColor.macroCarbs)
                        Rectangle().fill(BojiColor.divider).frame(width: 1, height: 28)
                        macroPercent("脂肪 \(fatPct)%", "\(Int(fat.rounded())) g", BojiColor.macroFat)
                        Rectangle().fill(BojiColor.divider).frame(width: 1, height: 28)
                        macroPercent("蛋白质 \(proPct)%", "\(Int(pro.rounded())) g", BojiColor.macroProtein)
                    }
                }
            }
        }
        .buttonStyle(.bojiTap)
    }

    private func macroPercent(_ label: String, _ grams: String, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(tint)
            Text(grams)
                .font(.subheadline.weight(.bold).monospacedDigit())
                .foregroundStyle(BojiColor.textPrimary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 6)
    }

    private var adviceCard: some View {
        BojiGlassCard(radius: 22, padding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(BojiColor.emerald)
                    Text("本餐营养点评")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(BojiColor.textSecondary)
                    Spacer()
                }
                Text(MealNutritionAdvice.sanitize(
                    meal.estimateNotes ?? [],
                    calories: total(\.calories, fallback: meal.calories),
                    protein: total(\.protein, fallback: meal.protein),
                    carbs: total(\.carbs, fallback: meal.carbs),
                    fat: total(\.fat, fallback: meal.fat),
                    goal: store.state.profile.normalizedGoal
                ))
                .font(.subheadline)
                .foregroundStyle(BojiColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var categoryCard: some View {
        BojiGlassCard(radius: 22, padding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                Text("餐别")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(BojiColor.textSecondary)
                Picker("餐别", selection: Binding(
                    get: { meal.category },
                    set: { next in
                        BojiHaptics.selection()
                        withAnimation(.snappy(duration: 0.2)) { meal.category = next }
                    }
                )) {
                    ForEach(categories, id: \.self) { category in
                        Text(category).tag(category)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
        }
    }

    // MARK: - 营养合计（四宫格，和饮食看板同一套配色）

    private var macroSummaryCard: some View {
        BojiGlassCard(radius: 22, padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(items.isEmpty ? "营养数值" : "营养合计")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(BojiColor.textSecondary)
                    Spacer()
                    if !items.isEmpty {
                        Text("按你吃的份量折算")
                            .font(.caption)
                            .foregroundStyle(BojiColor.textTertiary)
                    }
                }

                HStack(spacing: 8) {
                    if items.isEmpty {
                        macroFieldTile("热量", unit: "kcal", value: $meal.calories, tint: macroCalorieTint)
                        macroFieldTile("蛋白质", unit: "g", value: $meal.protein, tint: macroProteinTint)
                    } else {
                        macroValueTile("热量", unit: "kcal", value: total(\.calories, fallback: meal.calories), tint: macroCalorieTint)
                        macroValueTile("蛋白质", unit: "g", value: total(\.protein, fallback: meal.protein), tint: macroProteinTint)
                    }
                }

                HStack(spacing: 8) {
                    if items.isEmpty {
                        macroFieldTile("碳水", unit: "g", value: $meal.carbs, tint: macroCarbsTint)
                        macroFieldTile("脂肪", unit: "g", value: $meal.fat, tint: macroFatTint)
                    } else {
                        macroValueTile("碳水", unit: "g", value: total(\.carbs, fallback: meal.carbs), tint: macroCarbsTint)
                        macroValueTile("脂肪", unit: "g", value: total(\.fat, fallback: meal.fat), tint: macroFatTint)
                    }
                }
            }
        }
    }

    private var macroCalorieTint: Color { Color(red: 0.92, green: 0.36, blue: 0.32) }
    private var macroProteinTint: Color { BojiColor.macroProtein }
    private var macroCarbsTint: Color { BojiColor.macroCarbs }
    private var macroFatTint: Color { BojiColor.macroFat }

    private func macroValueTile(_ title: String, unit: String, value: Double, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value.formatted(.number.precision(.fractionLength(0...1))))
                    .font(.system(size: 17, weight: .black, design: .rounded).monospacedDigit())
                    .foregroundStyle(BojiColor.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(unit)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(BojiColor.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(BojiColor.subtleSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func macroFieldTile(_ title: String, unit: String, value: Binding<Double>, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                TextField("0", value: value, format: .number.precision(.fractionLength(0...1)))
                    .keyboardType(.decimalPad)
                    .font(.system(size: 17, weight: .black, design: .rounded))
                    .foregroundStyle(BojiColor.textPrimary)
                    .accessibilityLabel("\(title) \(unit)")
                Text(unit)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(BojiColor.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(BojiColor.subtleSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var deleteButton: some View {
        Button(role: .destructive) {
            confirmDelete = true
        } label: {
            Label("删除这条饮食记录", systemImage: "trash")
        }
        .buttonStyle(DestructiveButton())
        .padding(.top, 8)
    }

    private func save(unknown: Bool) {
        meal.name=meal.name.trimmingCharacters(in:.whitespacesAndNewlines)
        meal.calories=total(\.calories,fallback:meal.calories);meal.protein=total(\.protein,fallback:meal.protein)
        meal.carbs=total(\.carbs,fallback:meal.carbs);meal.fat=total(\.fat,fallback:meal.fat)
        meal.components=items.isEmpty ? nil : items;meal.consumedFraction=items.isEmpty ? nil : fraction
        meal.nutritionKnown = !unknown
        if store.updateMealNutrition(meal, base: original, on: date) { dismiss() } else { error=store.takeMessage(fallback: "保存失败，请稍后重试。") }
    }
}


struct NutritionStrategyCard: View {
    @State private var reviewingTarget = false
    let date: Date
    @EnvironmentObject private var store: AppStore
    var body: some View {
        if let target = store.log(for: date).nutritionTarget ?? store.state.nutritionTarget {
            ClubCard {
                Text(JourneyCopy.nutritionTitle(target.strategy)).bojiFont(.cardTitle).foregroundStyle(BojiColor.textPrimary)
                Text(JourneyCopy.nutritionPurpose(target.strategy)).font(.subheadline).lineSpacing(4)
                if target.generalGuidanceOnly != true {
                    LabeledContent("每日热量参考", value: "\(Int(target.caloriesMin))–\(Int(target.caloriesMax)) 千卡")
                    LabeledContent("每日蛋白质参考", value: "\(Int(target.proteinMin))–\(Int(target.proteinMax)) 克")
                    Text("参考区间仅供日常对照，无需每天严格卡点。").font(.footnote).foregroundStyle(.secondary)
                }
                DisclosureGroup("这个参考怎么来的？") {
                    if target.generalGuidanceOnly != true, let low = target.maintenanceMin, let high = target.maintenanceMax {
                        Text("按身体资料、活动量和训练频率估计，你每天大致消耗 \(Int(low))–\(Int(high)) 千卡。上方参考是在这个基础上结合目标确定的。").font(.subheadline)
                    }
                    Text(target.note).font(.footnote).foregroundStyle(.secondary)
                    NutritionTrendSummary(through: date)
                }
                Button("更新资料与饮食参考") { reviewingTarget = true }.buttonStyle(SecondaryButton())
            }.sheet(isPresented: $reviewingTarget) {
                NavigationStack {
                    BojiProfileAndGoalsView()
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("关闭") { reviewingTarget = false }
                            }
                        }
                }
            }
        }
    }
}
private struct NutritionTrendSummary: View {
    let through: Date
    @EnvironmentObject private var store: AppStore
    var body: some View {
        let points = store.bodyWeightPoints(through: through).filter { (ClubDates.calendar.dateComponents([.day], from: $0.date, to: through).day ?? 99) < 14 }
        let recent = points.filter { (ClubDates.calendar.dateComponents([.day], from: $0.date, to: through).day ?? 99) < 7 }
        let previous = points.filter { (ClubDates.calendar.dateComponents([.day], from: $0.date, to: through).day ?? 99) >= 7 }
        if recent.count >= 3 && previous.count >= 3 {
            let before = previous.reduce(0) { $0 + $1.kilograms } / Double(previous.count)
            let after = recent.reduce(0) { $0 + $1.kilograms } / Double(recent.count)
            Text("最近两周实测均值：\(before.formatted(.number.precision(.fractionLength(1)))) → \(after.formatted(.number.precision(.fractionLength(1)))) kg；分别有 \(previous.count)、\(recent.count) 次记录。").font(.footnote)
            Text("这不是脂肪或肌肉变化的结论。结合已记完整的饮食、训练表现和饥饿感，在周报中检查是否需要调整。").font(.footnote).foregroundStyle(.secondary)
        } else {
            Text("近两周各有至少 3 次体重记录后，将展示双周均值对比。").font(.footnote).foregroundStyle(.secondary)
        }
    }
}

#if DEBUG
#endif

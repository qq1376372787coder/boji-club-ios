import SwiftUI
import PhotosUI
import UIKit

/// BUILD183 #13：取景器模式拨盘的四个模式。
enum B183MealCameraMode: Hashable { case photo, voice, text, manual }

enum MealEntryMode: String {
    case photo = "照片", voice = "语音", manual = "手动"
    static func resolve(_ raw: String?) -> MealEntryMode {
        switch raw {
        case "语音", "voice", "text", "文字": return .voice
        case "手动", "manual": return .manual
        default: return .photo
        }
    }
}

enum MealNutritionAdvice {
    private static let defensiveKeywords = [
        "无法确认", "不能确定", "无法判断", "不能直接判断", "仅供参考", "仅为估算",
        "以实际为准", "存在误差", "可能偏差", "需用户核对", "不代表真实",
        "未标注", "难以准确", "无法准确", "不构成", "医疗", "诊断", "不能作为"
    ]

    /// 过滤后端可能返回的防御性免责套话，保留简洁实用的本餐点评；若过滤后为空则用本地目标感知点评兜底。
    static func sanitize(_ notes: [String], calories: Double, protein: Double, carbs: Double, fat: Double, goal: String? = nil) -> String {
        let kept = notes
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { note in
                guard !note.isEmpty else { return false }
                return !defensiveKeywords.contains(where: { note.contains($0) })
            }
        if !kept.isEmpty {
            let joined = kept.joined(separator: " ")
            if joined.count <= 90 { return joined }
            return String(joined.prefix(88)) + "…"
        }
        return tip(calories: calories, protein: protein, carbs: carbs, fat: fat, goal: goal)
    }

    static func tip(calories: Double, protein: Double, carbs: Double, fat: Double, goal: String? = nil) -> String {
        let proteinKcal = max(0, protein) * 4
        let carbKcal = max(0, carbs) * 4
        let fatKcal = max(0, fat) * 9
        let macroTotal = proteinKcal + carbKcal + fatKcal
        let total = max(macroTotal, max(0, calories))
        let goalTag = goal ?? ""
        guard total > 40 else {
            return "这一餐热量很轻盈，适合当作加餐；正餐记得补够优质蛋白和蔬菜。"
        }
        let proteinShare = proteinKcal / total
        let fatShare = fatKcal / total
        let carbShare = carbKcal / total
        if proteinShare >= 0.28 && fatShare < 0.42 {
            if goalTag.contains("减脂") {
                return "高蛋白，适合减脂期"
            }
            return "高蛋白，适合练后"
        }
        if fatShare >= 0.45 {
            if goalTag.contains("减脂") {
                return "油偏多，下一餐清淡些"
            }
            return "脂肪偏多，其余餐多吃点瘦肉和菜"
        }
        if carbShare >= 0.55 && proteinShare < 0.16 {
            return "碳水偏多，当正餐加个蛋"
        }
        return "三大营养素挺均衡"
    }
}

// MARK: - 膳食结构三色圆环

struct MealMacroDonutRing: View {
    let carbsGrams: Double
    let fatGrams: Double
    let proteinGrams: Double
    var size: CGFloat = 58

    private var shares: (carb: Double, fat: Double, protein: Double) {
        let cKcal = max(0, carbsGrams) * 4
        let fKcal = max(0, fatGrams) * 9
        let pKcal = max(0, proteinGrams) * 4
        let sum = cKcal + fKcal + pKcal
        guard sum > 0 else { return (0.50, 0.30, 0.20) }
        return (cKcal / sum, fKcal / sum, pKcal / sum)
    }

    var body: some View {
        let s = shares
        ZStack {
            Circle()
                .stroke(Color.primary.opacity(0.08), lineWidth: 10)

            // 碳水 (绿)
            Circle()
                .trim(from: 0, to: max(0.01, s.carb - 0.015))
                .stroke(
                    Color(red: 0.28, green: 0.72, blue: 0.44),
                    style: StrokeStyle(lineWidth: 10, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))

            // 脂肪 (蓝)
            Circle()
                .trim(from: s.carb, to: max(s.carb + 0.01, s.carb + s.fat - 0.015))
                .stroke(
                    Color(red: 0.27, green: 0.48, blue: 0.92),
                    style: StrokeStyle(lineWidth: 10, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))

            // 蛋白质 (橙)
            Circle()
                .trim(from: s.carb + s.fat, to: max(s.carb + s.fat + 0.01, 0.985))
                .stroke(
                    Color(red: 0.94, green: 0.62, blue: 0.22),
                    style: StrokeStyle(lineWidth: 10, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
        }
        .frame(width: size, height: size)
    }
}

// MARK: - 点击「膳食结构」弹出的底部营养素快改抽屉

private struct MealMacroQuickEditSheet: View {
    @Binding var calories: Double
    @Binding var carbs: Double
    @Binding var fat: Double
    @Binding var protein: Double
    /// BUILD178i：有食材明细时，这里要显示「整餐合计」而不是旧的整餐数值；并提示保存后会改为整餐数值。
    var initial: (calories: Double, carbs: Double, fat: Double, protein: Double)? = nil
    var note: String? = nil
    var onCommit: () -> Void
    @Environment(\.dismiss) private var dismiss

    private enum MacroField: Hashable { case calories, carbs, fat, protein }
    @FocusState private var focusedField: MacroField?

    @State private var caloriesText: String = ""
    @State private var carbsText: String = ""
    @State private var fatText: String = ""
    @State private var proteinText: String = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: BojiDS3.Space.gap) {
                    BojiCard(padding: 0) {
                        VStack(spacing: 0) {
                            macroInputRow(
                                field: .calories,
                                emoji: "🔥",
                                title: "食物热量",
                                text: $caloriesText,
                                unit: "kcal",
                                allowDecimal: false
                            )
                            Divider().padding(.leading, 56)
                            macroInputRow(
                                field: .carbs,
                                emoji: "🌾",
                                title: "碳水",
                                text: $carbsText,
                                unit: "g",
                                allowDecimal: true
                            )
                            Divider().padding(.leading, 56)
                            macroInputRow(
                                field: .fat,
                                emoji: "🥑",
                                title: "脂肪",
                                text: $fatText,
                                unit: "g",
                                allowDecimal: true
                            )
                            Divider().padding(.leading, 56)
                            macroInputRow(
                                field: .protein,
                                emoji: "🥚",
                                title: "蛋白质",
                                text: $proteinText,
                                unit: "g",
                                allowDecimal: true
                            )
                        }
                    }

                    if let note {
                        Text(note)
                            .font(.footnote)
                            .foregroundStyle(BojiColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 4)
                    }
                }
                .padding(.horizontal, BojiDS3.Space.page)
                .padding(.top, 12)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle("修改整餐营养")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        BojiHaptics.tick()
                        focusedField = nil
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        commitAndDismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .clubKeyboardDone()
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .bojiSheetBackground(Color.appBackground)
        .onAppear {
            loadDrafts()
        }
    }

    private func loadDrafts() {
        let baseCalories = initial?.calories ?? calories
        let baseCarbs = initial?.carbs ?? carbs
        let baseFat = initial?.fat ?? fat
        let baseProtein = initial?.protein ?? protein
        caloriesText = formatDraft(baseCalories, maxFractionDigits: 0)
        carbsText = formatDraft(baseCarbs, maxFractionDigits: 1)
        fatText = formatDraft(baseFat, maxFractionDigits: 1)
        proteinText = formatDraft(baseProtein, maxFractionDigits: 1)
    }

    private func formatDraft(_ value: Double, maxFractionDigits: Int) -> String {
        let safe = value.isFinite ? max(0, value) : 0
        if maxFractionDigits == 0 {
            return String(Int(safe.rounded()))
        }
        return safe.formatted(.number.grouping(.never).precision(.fractionLength(0...maxFractionDigits)))
    }

    private func parseDraft(_ raw: String, fallback: Double) -> Double {
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        if cleaned.isEmpty { return 0 }
        guard let parsed = Double(cleaned), parsed.isFinite else { return max(0, fallback) }
        return max(0, parsed)
    }

    private func commitAndDismiss() {
        focusedField = nil
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        calories = parseDraft(caloriesText, fallback: initial?.calories ?? calories)
        carbs = parseDraft(carbsText, fallback: initial?.carbs ?? carbs)
        fat = parseDraft(fatText, fallback: initial?.fat ?? fat)
        protein = parseDraft(proteinText, fallback: initial?.protein ?? protein)
        BojiHaptics.success()
        onCommit()
        dismiss()
    }

    private func macroInputRow(
        field: MacroField,
        emoji: String,
        title: String,
        text: Binding<String>,
        unit: String,
        allowDecimal: Bool
    ) -> some View {
        HStack(spacing: 12) {
            Text(emoji)
                .font(.title3)
                .frame(width: 28)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(BojiColor.textPrimary)
            Spacer(minLength: 8)
            TextField("0", text: text)
                .keyboardType(allowDecimal ? .decimalPad : .numberPad)
                .multilineTextAlignment(.trailing)
                .font(.subheadline.weight(.bold).monospacedDigit())
                .foregroundStyle(BojiColor.textPrimary)
                .focused($focusedField, equals: field)
                .frame(minWidth: 72, maxWidth: 96)
            Text(unit)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(BojiColor.textSecondary)
                .frame(minWidth: 28, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 54)
        .contentShape(Rectangle())
        .onTapGesture {
            focusedField = field
        }
    }
}

struct MealEditorView: View {
    @State private var date: Date
    let onSaved: (() -> Void)?
    private let requestedCategory: String?
    private let requestedEntryMode: String?
    private let prefilled: MealBatchSeed?
    private let initialJobID: String?
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var ai: AIService
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var category = "午餐"
    @State private var calories: Double = 0
    @State private var protein: Double = 0
    @State private var carbs: Double = 0
    @State private var fat: Double = 0
    @State private var components: [FoodComponent] = []
    @State private var fraction = 1.0
    @State private var portionInputsValid = true
    @State private var repairedDateConfirmed = false
    @State private var photoItem: PhotosPickerItem?
    @State private var photo: Data?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var descriptionFocused: Bool
    @FocusState private var titleFocused: Bool
    @State private var captureMode = true
    @State private var cameraStatus: MealCameraStatus = .preparing
    @State private var captureID = 0
    @State private var cameraAttempt = 0
    @State private var flashMode: MealCameraFlashMode = .off
    @State private var takingPhoto = false
    @State private var photoLoadID = UUID()
    @State private var cameraMessage: String?
    @State private var loadingPhoto = false
    @State private var jobID: String?
    @State private var sourceJobID: String?
    @State private var previousRecognitionJobID: String?
    @State private var confirmExistingEstimate = false
    @State private var estimateNotes: [String] = []
    @State private var confirmRetake = false
    @State private var draftID = UUID()
    @State private var draftCreatedAt = Date()
    @State private var chosenMinute218: Int?
    private var draftClock218: Binding<Date> {
        Binding(get: { DietClock218.time(chosenMinute218 ?? DietClock218.minute(draftCreatedAt), on: date) ?? date },
                set: { chosenMinute218 = DietClock218.minute($0) })
    }
    @State private var draftOwner: Int?
    @State private var draftLoaded = false
    @State private var draftReadable = true
    @State private var saved = false
    @State private var recognitionFeedback = 0
    @State private var restoredDraft = false
    @State private var showRestoredHint = false
    @State private var draftChoices: [MealDraftChoice] = []
    @State private var showDraftChoices = false
    @State private var deletingDraft: MealDraftChoice?
    @State private var legacyDraftFile: URL?
    @State private var confirmUnknownNutrition = false
    @StateObject private var speech = MealSpeechInput()
    @State private var entryMode: MealEntryMode = .photo
    @State private var mealDescription = ""
    @State private var speechPrefix = ""
    /// BUILD183 #14：示例轮换、按住说话的按下时间 / 按下时是否已经在录 / 是否按住模式 / 麦克风没准备好就松手。
    @State private var b183ExampleIndex = 0
    @State private var b183PressBegan: Date?
    @State private var b183WasRecordingAtPress = false
    @State private var b183HoldTalking = false
    @State private var b183StopWhenReady = false
    @State private var confirmTextRecognition = false
    @State private var featureAuthorization: OptionalFeatureAuthorization?
    @State private var pendingTextHint: MealDescriptionHint?
    @State private var textNeedsAI = true
    @State private var multipleMeals = false
    @State private var showMealCorrection131 = false
    @State private var showMacroEditSheet = false
    /// BUILD178i：点食材清单里的某一项，只编辑这一项（原来弹出的是整餐营养编辑，保存还会清空全部食材）。
    @State private var editingComponentID: String?
    @State private var showCompositionSheet = false
    @State private var showPortionPicker = true
    @State private var showDateSheet = false
    @State private var showBatchReview = false
    @State private var correctionText = ""
    @State private var correctionBusy = false
    @State private var correctionError: String?
    @State private var correctionSequence = 0
    @State private var correctionJobID: String?
    /// BUILD187 #3：改餐名后按新名字重新识别营养。
    @State private var nameBeforeEdit: String?
    @State private var renameBusy = false
    @State private var renameError: String?
    @State private var renameUndo: MealRenameUndo?
    /// BUILD188 #11：当前营养数值对应的名字（开始改名时记下）。和输入框里的名字对不上 = 还没按新名字重算。
    @State private var renameSource: String?
    /// 记下 renameSource 时这餐对应的识别任务；重新拍照 / 重新识别后旧的对照作废。
    @State private var renameSourceJob: String?
    @State private var renameTask: Task<Void, Never>?
    /// 名字改了但没重算成功，点保存时让用户选。
    @State private var confirmRenameBeforeSave = false
    @State private var cachedFrequentMeals: [Meal] = []
    @State private var includeHydration = false
    @State private var hydrationTouched = false
    @State private var customHydrationML: Int? = nil
    // BUILD180 W5：识餐「抠图悬浮 → 飞到顶部」。抠图模型由识别舞台与结果页顶部共用，
    // 两端是同一张图，matchedGeometryEffect 的飞行才连贯。
    @StateObject private var b180Cutout = B180FoodCutoutModel()
    @Namespace private var b180FoodNS

    private var batchHasHandledMeals: Bool {
        guard let jobID, !store.hasAppliedAIJob(jobID), let items = ai.job(jobID)?.result?.meals else { return false }
        return items.contains { store.hasAppliedAIJob(MealBatchIdentity.sourceID(root: jobID, item: $0.id)) }
    }

    init(date: Date, category: String? = nil, prefilled: MealBatchSeed? = nil, initialEntryMode: String? = nil, initialJobID: String? = nil, onSaved: (() -> Void)? = nil) {
        _date = State(initialValue: date)
        self.onSaved = onSaved
        requestedCategory = category
        self.prefilled = prefilled
        self.initialJobID = initialJobID
        requestedEntryMode = initialEntryMode
        let resolved = MealEntryMode.resolve(initialEntryMode)
        _entryMode = State(initialValue: resolved)
        _captureMode = State(initialValue: resolved == .photo)
        _category = State(initialValue: category ?? "早餐")
        // BUILD197（用户反馈：说完弹出长页面）：语音 / 文字入口先用半屏，识别出结果再展开；原来一进来就强制 .large。
        let opensLarge = prefilled != nil || initialJobID != nil || resolved == .manual
        _detent = State(initialValue: opensLarge ? .large : .medium)
    }

    private func total(_ key: KeyPath<FoodComponent, Double>, fallback: Double) -> Double {
        FoodComponent.total(key, components: components, fraction: fraction, fallback: fallback)
    }

    private var currentHydrationEstimate: MealBeverageHydration219.Estimate? {
        guard !isBusy, !isPlaceholderName, !ClubDates.isFuture(date) else { return nil }
        return MealBeverageHydration219.estimate(
            mealName: name,
            components: components,
            fraction: fraction,
            totalCalories: total(\.calories, fallback: calories)
        )
    }

    private var hasRecentManualWater: Bool {
        MealBeverageHydration219.hasRecentManualWater(in: store.log(for: date).diet218)
    }

    @State private var detent: PresentationDetent = .medium

    var body: some View {
        NavigationStack { presentedEditor }
            .sheet(item: $featureAuthorization) { FeatureAuthorizationSheet(topic: $0) }
            // 营养值输入用的是 decimalPad，键盘上没有 return 键；
            // 不挂键盘工具栏的话这个 sheet 的键盘只能靠点别处收起，等于收不掉。
            .clubKeyboardDone()
            .presentationDetents(isReviewStage ? [.large] : [.medium, .large], selection: Binding(
                get: { isReviewStage ? .large : detent },
                set: { detent = isReviewStage ? .large : $0 }
            ))
            .presentationDragIndicator(.visible)
            .bojiSheetRadius(28)
            .bojiSheetInteraction(scrolls: isReviewStage)
            .bojiOnChange(of: isReviewStage) { _, review in
                if review { withAnimation(.snappy) { detent = .large } }
            }
            .bojiOnChange(of: currentHydrationEstimate, initial: true) { oldEst, newEst in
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
    }

    private var isReviewStage: Bool {
        if entryMode == .manual || prefilled != nil || photo != nil { return true }
        if sourceJobID != nil || !components.isEmpty || calories > 0 { return true }
        if !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        return false
    }

    // MARK: BUILD180 W5 识别舞台状态
    /// 识别任务真的在跑（含读取相册照片）。任务失败 / 被作废 / 关闭后立刻为 false。
    private var b180Recognizing: Bool { isBusy || loadingPhoto }
    /// 照片识别进行中：整页模糊背景 + 中间悬浮食物；下面的卡片先不出现。
    private var b180Scanning: Bool { photo != nil && b180Recognizing }
    /// 任务已经结束、但餐名还停在「识别中…」占位：说明这次没有拿到可用结果（失败 / 超时 / 不是食物）。
    /// 原来这种情况会一直停在识别动画上；现在退出动画，给出原因和「重新识别 / 重拍 / 手动填写」。
    private var b180RecognitionStalled: Bool { photo != nil && !b180Recognizing && isPlaceholderName }
    private var b180StalledMessage: String {
        if ai.job(jobID)?.result?.is_food == false { return "没有在照片里认出食物" }
        if let error = ai.job(jobID)?.error, !error.isEmpty { return error }
        return "这次识别没有完成"
    }

    private var isFullScreenCameraCapture: Bool {
        !isReviewStage && entryMode == .photo && captureMode && photo == nil
    }

    private var editorScroll: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 12) {
                    if !isReviewStage {
                        stageOneCaptureView
                    } else {
                        stageTwoReviewView
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, isReviewStage ? 28 : 24)
                .animation(BojiMotion.smoothSpring(), value: isReviewStage)
                // BUILD180 W5：识别中 ↔ 识别完成的切换带弹簧，食物沿 matchedGeometryEffect 飞到顶部。
                .animation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.62, dampingFraction: 0.84), value: b180Scanning)
            }
            .scrollDismissesKeyboard(.interactively)
            // 识别中：整页铺照片的模糊背景；识别完成 / 失败 / 取消后 b180Scanning 变 false，自动淡回页面底色，不会残留。
            .background { B180FoodScanBackdrop(image: b180Cutout.backdrop, active: b180Scanning) }
            .bojiOnChange(of: photo, initial: true) { _, newPhoto in
                // 换照片（含重拍）时重新抠图；同一张照片不会重复抠。
                b180Cutout.load(newPhoto)
            }
            .bojiOnChange(of: b180RecognitionStalled) { wasStalled, stalled in
                // 识别没拿到结果：轻提示一下（成功的触感由 recognitionFeedback 那条负责）。
                if stalled, !wasStalled { BojiHaptics.warning() }
            }
            .animation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.5, dampingFraction: 0.86), value: b180RecognitionStalled)
            .task(id: recognitionFeedback) {
                guard recognitionFeedback > 0 else { return }
                BojiHaptics.latch()
                do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
                guard !Task.isCancelled, scenePhase == .active, !saved,
                      draftOwner != nil, draftOwner == store.editingAccountID,
                      sourceJobID != nil, sourceJobID == jobID, !showBatchReview, !showDraftChoices else { return }
                // 照片识别：食物正从中间飞到顶部、卡片依次出现，不再自动滚走（结果页一屏内已能看到营养卡）。
                guard photo == nil else { return }
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
                    proxy.scrollTo("meal-nutrition", anchor: .top)
                }
            }
        }
    }

    @ViewBuilder
    private var stageOneCaptureView: some View {
        if entryMode == .voice {
            if isBusy {
                voiceParsingStageView
            } else {
                textInputArea
                // BUILD183 #14：常吃餐食只在还没输入、也没在录音时出现，输入后整页只剩输入本身。
                if !cachedFrequentMeals.isEmpty, mealDescription.isEmpty, !speech.isRecording { quickMealsStrip }
                recognitionSection
            }
        } else if entryMode == .manual {
            mealHeader
        } else {
            photoCaptureArea
        }
    }

    // MARK: - 识别中与识别后核对页（修复「识别中…」偏左错位、AI 分析日志机械文案与食用份量文案理解问题）

    @ViewBuilder
    private var stageTwoReviewView: some View {
        // 1. 顶部贴纸式食物抠图舞台 + 100% 绝对居中大字菜名 + 右侧悬浮铅笔图标
        VStack(spacing: 12) {
            if b180Scanning {
                // BUILD180 W5：识别中——抠出的食物悬浮在页面中间，背后是这张照片的模糊背景（见 editorScroll 的 background）。
                // 舞台占满可见高度、食物居中；识别完成后食物沿 matchedGeometryEffect 缩小飞到下面 B180FoodHero 的位置。
                VStack(spacing: 0) {
                    Spacer(minLength: 24)
                    B180FoodScanStage(model: b180Cutout, hasPhoto: true, namespace: b180FoodNS)
                    Spacer(minLength: 24)
                    b180ScanControls
                }
                .frame(maxWidth: .infinity)
                .bojiRelativeFrame(.vertical, alignment: .center) { length, _ in max(420, length * 0.82) }
                .transition(.opacity)
            } else if b180RecognitionStalled, let photo {
                // 识别结束却没有拿到结果：退出动画，照片回到顶部，给出原因和下一步。
                B180FoodHero(model: b180Cutout, data: photo, namespace: b180FoodNS)
                B180FoodScanFailedNote(
                    message: b180StalledMessage,
                    onRetry: { identify(forceNew: true) },
                    onRetake: { confirmRetake = true },
                    onManual: {
                        abortRecognition()
                        captureMode = false
                    }
                )
                .transition(.opacity.combined(with: .offset(y: 8)))
            } else if isBusy || isPlaceholderName {
                // 文字 / 语音（无照片）在核对页重新识别：同一套克制的悬浮舞台，墨色、页面底色。
                B180FoodScanStage(model: b180Cutout, hasPhoto: false, multipleMeals: multipleMeals)
                    .padding(.vertical, 20)
            } else if let photo {
                // 识别完成的落点：与识别舞台共用同一份抠图，matchedGeometryEffect 两端是同一张图。
                B180FoodHero(model: b180Cutout, data: photo, namespace: b180FoodNS)
                if entryMode != .manual, jobID == nil {
                    if !ai.routingConsentGranted {
                        FeatureAuthorizationNotice(topic: .cloudAI, detail: "开启云端 AI 后，可以从这张照片识别食材和估算营养。")
                    } else if sourceJobID == nil {
                        Button("AI 识别这张照片") { identify() }.buttonStyle(SecondaryButton())
                    }
                }
            } else {
                ZStack {
                    Circle()
                        .fill(BojiColor.subtleSurface)
                        .frame(width: 88, height: 88)
                    Image(systemName: "fork.knife.circle.fill")
                        .font(.system(size: 44))
                        .foregroundStyle(BojiColor.textPrimary)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 8)
            }

            // 修复问题 19：识别中状态使用居中胶囊动效，不与右侧铅笔图标挤占导致偏左错位；识别完成后标题绝对居中，铅笔图标独立右对齐悬浮
            if isBusy || isPlaceholderName {
                EmptyView()
            } else {
                ZStack {
                    TextField("输入餐食名称", text: $name)
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .multilineTextAlignment(.center)
                        .focused($titleFocused)
                        .submitLabel(.done)
                        .onSubmit { titleFocused = false }
                        .disabled(isBusy || renameBusy)
                        .padding(.horizontal, 42)
                        .frame(maxWidth: .infinity, alignment: .center)

                    HStack {
                        Spacer()
                        Button {
                            BojiHaptics.tick()
                            titleFocused = true
                        } label: {
                            Image(systemName: "pencil")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(BojiColor.timerAccent)
                                .frame(width: 28, height: 28)
                                .background(BojiColor.timerAccentSoft.opacity(0.16), in: Circle())
                        }
                        .buttonStyle(.bojiTap)
                    }
                    .padding(.horizontal, 12)
                }
                .frame(maxWidth: .infinity)
                .bojiOnChange(of: titleFocused) { _, focused in
                    if focused {
                        nameBeforeEdit = name
                        // 只记第一次：连着改几次名字，对照的仍是营养数值所属的那个名字。
                        if renameSource == nil || renameSourceJob != (sourceJobID ?? jobID) {
                            renameSource = name
                            renameSourceJob = sourceJobID ?? jobID
                        }
                        renameUndo = nil
                    } else if nameBeforeEdit != nil {
                        nameBeforeEdit = nil
                        handleRenameCommit()
                    }
                }
                renameStatusLine
            }
        }
        .confirmationDialog("重新拍摄这一餐？", isPresented: $confirmRetake, titleVisibility: .visible) {
            Button("重拍（清除当前照片）", role: .destructive) {
                // 清除 = 真的清干净：作废在飞识别，也不留一份空草稿等下次弹「记录草稿 / 新建」
                abortRecognition()
                self.photo = nil
                hydrationTouched = false
                customHydrationML = nil
                captureMode = true; entryMode = .photo
            }
            Button("取消", role: .cancel) { }
        }

        // BUILD180 W5：照片识别中只留悬浮舞台，下面的卡片等结果回来再从上到下依次出现（b180MealStagger）。
        // 识别失败 / 停止识别后 b180Scanning 为 false，卡片照常出现，用户可以直接手填。
        if !b180Scanning {
            // 单餐识别也要署名。之前只有「逐餐核对」那一页有，用户拍完照看不到是哪个模型认的。
            BojiAIJobModelBadge(jobID: jobID)
                .padding(.horizontal, 4)
                .b180MealStagger(0)

            // 2. 膳食结构卡片
            dietaryStructureCard
                .id("meal-nutrition")
                .b180MealStagger(1)

            // 2.5 饮品补水联动卡（识别到咖啡/奶饮/茶/纯水时自动出现，默认按补水率折算，可随手微调或关闭）
            if let est = currentHydrationEstimate {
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
                    isToday: ClubDates.calendar.isDateInToday(date),
                    onLogWaterOnly: est.isPureWaterOnly ? { saveWaterOnly(est) } : nil
                )
                .b180MealStagger(2)
            }

            // 3. 本餐营养点评卡片（原「AI 分析日志」自然化升级）
            aiAnalysisLogCard
                .b180MealStagger(2)

            // 4. 食用份量卡片（默认展开 + 口语化中文份量标签）
            consumedPortionCard
                .b180MealStagger(3)

            // 5. 食材清单卡片
            ingredientsListCard
                .b180MealStagger(4)

            // 6. 底部双列卡片：记录时间 + 餐别
            timeAndCategoryRow
                .b180MealStagger(5)
        }
    }

    /// 照片识别中舞台下方的两件事：首次使用 AI 的同意说明（必须能看到，否则识别会一直等），
    /// 以及随时可以退出的「直接手动填」。白字配模糊背景，不再是一张白卡片。
    @ViewBuilder
    private var b180ScanControls: some View {
        VStack(spacing: 12) {
            if !ai.routingConsentGranted {
                BojiGlassCard(radius: 22, padding: 16) {
                    FeatureAuthorizationNotice(topic: .cloudAI, detail: "开启云端 AI 后，可以从照片估算食材和营养。")
                }
            }
            B180FoodScanManualButton {
                abortRecognition()
                loadingPhoto = false
                captureMode = false
            }
        }
        .padding(.bottom, 8)
    }

    // MARK: - Card 1: 膳食结构

    private var dietaryStructureCard: some View {
        let totalKcal = total(\.calories, fallback: calories)
        let totalCarb = total(\.carbs, fallback: carbs)
        let totalFat = total(\.fat, fallback: fat)
        let totalPro = total(\.protein, fallback: protein)
        let macroSumKcal = max(1, totalCarb * 4 + totalFat * 9 + totalPro * 4)
        let carbPct = Int(((totalCarb * 4) / macroSumKcal * 100).rounded())
        let fatPct = Int(((totalFat * 9) / macroSumKcal * 100).rounded())
        let proPct = max(0, 100 - carbPct - fatPct)

        return Button {
            guard !isBusy else { return }
            BojiHaptics.tick()
            showMacroEditSheet = true
        } label: {
            BojiGlassCard(radius: 22, padding: 16) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("膳食结构")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(BojiColor.textSecondary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(BojiColor.textTertiary)
                    }

                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .firstTextBaseline, spacing: 4) {
                                // BUILD180 W5：识别完成后热量从 0 滚到结果；之后改份量 / 改营养也用数字滚动过渡。
                                B180MealRollingNumber(
                                    value: totalKcal,
                                    font: .system(size: 38, weight: .black, design: .rounded).monospacedDigit(),
                                    color: BojiColor.textPrimary
                                )
                                Text("kcal")
                                    .font(.headline.weight(.bold))
                                    .foregroundStyle(BojiColor.textPrimary)
                            }
                            Text("食物热量")
                                .font(.caption)
                                .foregroundStyle(BojiColor.textSecondary)
                        }

                        Spacer()

                        MealMacroDonutRing(
                            carbsGrams: totalCarb,
                            fatGrams: totalFat,
                            proteinGrams: totalPro,
                            size: 58
                        )
                    }

                    Divider().overlay(BojiColor.divider)

                    HStack(spacing: 0) {
                        macroPercentColumn(
                            label: "碳水 \(carbPct)%",
                            grams: totalCarb,
                            tint: Color(red: 0.28, green: 0.72, blue: 0.44)
                        )
                        Rectangle().fill(BojiColor.divider).frame(width: 1, height: 28)
                        macroPercentColumn(
                            label: "脂肪 \(fatPct)%",
                            grams: totalFat,
                            tint: Color(red: 0.27, green: 0.48, blue: 0.92)
                        )
                        Rectangle().fill(BojiColor.divider).frame(width: 1, height: 28)
                        macroPercentColumn(
                            label: "蛋白质 \(proPct)%",
                            grams: totalPro,
                            tint: Color(red: 0.94, green: 0.62, blue: 0.22)
                        )
                    }
                }
            }
        }
        .buttonStyle(.bojiTap)
        .sheet(isPresented: $showMacroEditSheet) {
            MealMacroQuickEditSheet(
                calories: $calories,
                carbs: $carbs,
                fat: $fat,
                protein: $protein,
                initial: components.isEmpty ? nil : (total(\.calories, fallback: calories), total(\.carbs, fallback: carbs), total(\.fat, fallback: fat), total(\.protein, fallback: protein)),
                note: components.isEmpty ? nil : "这里改的是整餐合计。保存后改为按整餐记录，上面的 \(components.count) 项食材明细会清除；只想改某一样食物，请在「食材清单」里点那一项。",
                onCommit: {
                    if !components.isEmpty {
                        fraction = 1.0
                        components = []
                    }
                    persistDraft()
                }
            )
        }
        .sheet(item: Binding(
            get: { editingComponentID.flatMap { id in components.contains(where: { $0.id == id }) ? BojiIdentifiedString(id: id) : nil } },
            set: { editingComponentID = $0?.id }
        ), onDismiss: { persistDraft() }) { target in
            if let index = components.firstIndex(where: { $0.id == target.id }) {
                FoodComponentDetailSheet(
                    item: $components[index],
                    fraction: fraction,
                    canDelete: components.count > 1,
                    onDelete: {
                        components.removeAll { $0.id == target.id }
                        editingComponentID = nil
                    }
                )
            }
        }
        .sheet(isPresented: $showCompositionSheet, onDismiss: { persistDraft() }) {
            // v18.12：换成和识别页同一套卡片的「食材明细」页（见 FoodComponents.swift）。
            BojiMealCompositionSheet(items: $components, fraction: $fraction, editingValid: $portionInputsValid) {
                showCompositionSheet = false
            }
        }
    }

    private func macroPercentColumn(label: String, grams: Double, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(tint)
            B180MealRollingNumber(
                value: grams,
                suffix: " g",
                font: .subheadline.weight(.bold).monospacedDigit(),
                color: BojiColor.textPrimary
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 6)
    }

    // MARK: - Card 2: 本餐营养点评（修复问题 19：替换生硬机械的「AI 分析日志」文案）

    private var aiAnalysisLogCard: some View {
        BojiGlassCard(radius: 22, padding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    BojiHaptics.tick()
                    withAnimation(.snappy) {
                        showMealCorrection131.toggle()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(BojiColor.emerald)
                        Text("本餐营养点评")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(BojiColor.textSecondary)
                        Spacer()
                        Text(showMealCorrection131 ? "收起" : "有出入？补充说明")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(BojiColor.actionBlue)
                        Image(systemName: showMealCorrection131 ? "chevron.down" : "chevron.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(BojiColor.textTertiary)
                    }
                }
                .buttonStyle(.bojiTap)

                if isBusy || loadingPhoto {
                    modernMealParsingView
                } else {
                    let logText = MealNutritionAdvice.sanitize(
                        estimateNotes,
                        calories: total(\.calories, fallback: calories),
                        protein: total(\.protein, fallback: protein),
                        carbs: total(\.carbs, fallback: carbs),
                        fat: total(\.fat, fallback: fat),
                        goal: store.state.profile.normalizedGoal
                    )
                    Text(logText)
                        .font(.subheadline)
                        .foregroundStyle(BojiColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if showMealCorrection131 {
                    Divider().overlay(BojiColor.divider)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            TextField("例如：只吃了一半 / 汤没喝 / 肉是鸡胸肉", text: $correctionText)
                                .textFieldStyle(.roundedBorder)
                                .font(.subheadline)
                            Button(correctionBusy ? "重算中…" : "重新核算") {
                                Task { await applyNaturalLanguageCorrection() }
                            }
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .foregroundStyle(BojiColor.invertedInk)
                            .bojiProminentGlass(in: Capsule(), interactive: false)
                    .contentShape(Capsule())
                            .disabled(correctionBusy || correctionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                        if let correctionError {
                            Text(correctionError).font(.caption).foregroundStyle(.red)
                        }
                    }
                }
            }
        }
    }

    private var modernMealParsingView: some View {
        mealParsingCardView(isTextMode: false, isMultiMeal: false)
    }

    private var voiceParsingStageView: some View {
        VStack(spacing: 16) {
            // BUILD180 W5：文字 / 语音识别用同一套悬浮舞台的克制版本——玻璃圆里一枚单色餐具图标轻浮，
            // 柔光只在图标轮廓内扫过，下面一行阶段文字 + 三个小点，引用用户原话。不再是「营养轨道」。
            B180FoodScanStage(model: b180Cutout, hasPhoto: false, multipleMeals: multipleMeals,
                              quote: String(mealDescription.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60)))
                .padding(.top, 28)

            BojiGlassCard(radius: 22, padding: 16) {
                mealParsingCardView(isTextMode: true, isMultiMeal: multipleMeals)
            }
        }
    }

    private func mealParsingCardView(isTextMode: Bool, isMultiMeal: Bool) -> some View {
        let stages: [(icon: String, title: String, detail: String)] = isTextMode ? [
            (isMultiMeal ? "square.stack.3d.up" : "text.magnifyingglass",
             isMultiMeal ? "拆分早/中/晚多餐结构" : "解析文字中的食材与餐别",
             isMultiMeal ? "正在按时段拆分为独立餐次，互不合并" : "正在提取已吃下的主食、蛋白与配菜"),
            ("scalemass", "估算份量与克重", "结合个、碗、根等口语份量推算克重"),
            ("flame", "核算热量与三大营养素", "正在生成蛋白质、碳水与脂肪明细")
        ] : [
            ("viewfinder", "辨认餐盘食材", "正在识别画面中的主食、蛋白与配菜"),
            ("scalemass", "估算份量与克重", "结合餐具比例推算各项食材份量"),
            ("flame", "核算热量与三大营养素", "正在生成蛋白质、碳水与脂肪明细")
        ]
        _ = stages
        return Group {
            VStack(alignment: .leading, spacing: 12) {
                if !ai.routingConsentGranted {
                    FeatureAuthorizationNotice(topic: .cloudAI, detail: "开启云端 AI 后，可以识别描述或照片中的食物。")
                }
                HStack {
                    Text(isMultiMeal ? "识别完成后将自动弹出多餐核对清单" : "识别完成后会自动填入营养与食材明细")
                        .font(.caption2)
                        .foregroundStyle(BojiColor.textTertiary)
                    Spacer()
                    Button("直接手动填") {
                        BojiHaptics.tick()
                        abortRecognition()
                        loadingPhoto = false
                        captureMode = false
                        if isTextMode {
                            entryMode = .manual
                            multipleMeals = false
                        }
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(BojiColor.textSecondary)
                    .buttonStyle(.bojiTap)
                }
            }
        }
    }

    // MARK: - Card 3: 食用份量（修复问题 19：默认展开 + 口语化好理解的中文份量标签）

    private struct PortionOption: Identifiable {
        let multiplier: Double
        let title: String
        let subtitle: String
        var id: Double { multiplier }
    }

    private var portionOptions: [PortionOption] {
        [
            PortionOption(multiplier: 0.5, title: "只吃一半", subtitle: "约 50%"),
            PortionOption(multiplier: 0.75, title: "小份 / 七分", subtitle: "约 75%"),
            PortionOption(multiplier: 1.0, title: "标准 1 份", subtitle: "整份 100%"),
            PortionOption(multiplier: 1.25, title: "偏大份", subtitle: "1.25 倍"),
            PortionOption(multiplier: 1.5, title: "大份 / 一份半", subtitle: "1.5 倍"),
            PortionOption(multiplier: 2.0, title: "双倍份量", subtitle: "2 份")
        ]
    }

    private func portionFriendlySummary(for mult: Double) -> String {
        if let matched = portionOptions.first(where: { abs($0.multiplier - mult) < 0.02 }) {
            return "\(totalGramWeightText)  \(matched.title)（\(matched.subtitle)）"
        }
        return "\(totalGramWeightText)（约 \(Int((mult * 100).rounded()))% 份量）"
    }

    private var totalGramWeightText: String {
        // BUILD169：只用真实知道的克数；不知道就显示百分比，不再把「1 个」按 100 g、或无数据时按 250 g 编一个数。
        if let grams = FoodPortionPicker.fullGrams(components) {
            return "约 \(Int((grams * fraction).rounded())) g"
        }
        return "约 \(Int((fraction * 100).rounded()))% 份量"
    }

    private var consumedPortionCard: some View {
        // BUILD169：统一份量组件（快捷项 + 5%–200% 滑杆 + 实时克数 / 热量）。
        BojiGlassCard(radius: 22, padding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                Text("你实际吃了多少？")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(BojiColor.textSecondary)
                FoodPortionPicker(fraction: $fraction, components: components, fallbackCalories: calories)
                    .disabled(isBusy)
            }
        }
    }

    // MARK: - Card 4: 食材清单

    private var ingredientsListCard: some View {
        BojiGlassCard(radius: 22, padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("食材清单")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(BojiColor.textSecondary)
                    Spacer()
                    Button {
                        BojiHaptics.tick()
                        if components.isEmpty {
                            let first = FoodComponent(
                                name: name.isEmpty ? "主食/食材" : name,
                                amount: 100,
                                unit: "g",
                                calories: max(0, calories),
                                protein: max(0, protein),
                                carbs: max(0, carbs),
                                fat: max(0, fat),
                                basis: "user",
                                details: []
                            )
                            components = [first]
                            editingComponentID = first.id
                        } else {
                            showCompositionSheet = true
                        }
                    } label: {
                        Text(components.isEmpty ? "+ 添加食材" : "编辑明细")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                    .buttonStyle(.bojiTap)
                }

                if components.isEmpty {
                    Button {
                        BojiHaptics.tick()
                        showMacroEditSheet = true
                    } label: {
                        HStack(spacing: 12) {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(BojiColor.subtleSurface)
                                .frame(width: 44, height: 44)
                                .overlay {
                                    Image(systemName: "leaf.fill")
                                        .foregroundStyle(Color(red: 0.28, green: 0.68, blue: 0.38))
                                }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(name.isEmpty ? "整餐估算营养" : name)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(BojiColor.textPrimary)
                                Text(totalGramWeightText)
                                    .font(.caption)
                                    .foregroundStyle(BojiColor.textSecondary)
                            }
                            Spacer()
                            Text("\(Int(total(\.calories, fallback: calories).rounded())) kcal")
                                .font(.subheadline.weight(.bold).monospacedDigit())
                                .foregroundStyle(BojiColor.textPrimary)
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(BojiColor.textTertiary)
                        }
                    }
                    .buttonStyle(.bojiTap)
                } else {
                    ForEach(Array(components.enumerated()), id: \.element.id) { idx, comp in
                        Button {
                            BojiHaptics.tick()
                            // BUILD178i：只打开这一项食材的详情与编辑。
                            editingComponentID = comp.id
                        } label: {
                            HStack(spacing: 12) {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(BojiColor.subtleSurface)
                                    .frame(width: 44, height: 44)
                                    .overlay {
                                        Image(systemName: ingredientSymbol(for: comp.name))
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(Color(red: 0.32, green: 0.64, blue: 0.36))
                                    }

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(comp.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(BojiColor.textPrimary)
                                    Text("\((comp.amount * fraction).formatted(.number.precision(.fractionLength(0...1)))) \(comp.unit)")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(BojiColor.textSecondary)
                                }

                                Spacer()

                                Text("\(Int((comp.calories * fraction).rounded())) kcal")
                                    .font(.subheadline.weight(.bold).monospacedDigit())
                                    .foregroundStyle(BojiColor.textPrimary)

                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(BojiColor.textTertiary)
                            }
                            .padding(.vertical, 4)
                        }
                        .buttonStyle(.bojiTap)
                        // BUILD180 W5：食材一行一行从上往下出现（在整张卡片落位之后）。
                        .b180MealStagger(idx, base: 0.34)

                        if idx < components.count - 1 {
                            Divider().overlay(BojiColor.divider).padding(.leading, 56)
                                .b180MealStagger(idx, base: 0.34)
                        }
                    }
                }
            }
        }
    }

    private func ingredientSymbol(for itemName: String) -> String {
        if itemName.contains("肉") || itemName.contains("牛") || itemName.contains("鸡") || itemName.contains("肠") || itemName.contains("鱼") {
            return "flame.fill"
        }
        if itemName.contains("菜") || itemName.contains("果") || itemName.contains("蔬") {
            return "leaf.fill"
        }
        if itemName.contains("汤") || itemName.contains("奶") || itemName.contains("饮") || itemName.contains("咖啡") {
            return "cup.and.saucer.fill"
        }
        return "takeoutbag.and.cup.and.straw.fill"
    }

    // MARK: - Card 5: 底部双列卡片（记录时间 + 餐别）

    private var timeAndCategoryRow: some View {
        HStack(spacing: 12) {
            Button {
                BojiHaptics.tick()
                showDateSheet = true
            } label: {
                BojiGlassCard(radius: 20, padding: 14) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("记录时间")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(BojiColor.textSecondary)
                            Text(ClubDates.label(date, format: "M月d日") + " " + (chosenMinute218.map(DietClock218.label) ?? "设置时间"))
                                .font(.subheadline.weight(.bold).monospacedDigit())
                                .foregroundStyle(BojiColor.textPrimary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(BojiColor.textTertiary)
                    }
                }
            }
            .buttonStyle(.bojiTap)
            .sheet(isPresented: $showDateSheet) {
                NavigationStack {
                    Form {
                        DatePicker(
                            "记录日期",
                            selection: Binding(get: { date }, set: { _ = changeDraftDate(to: $0) }),
                            in: ...Date(),
                            displayedComponents: .date
                        )
                        DatePicker("用餐时间", selection: draftClock218, displayedComponents: .hourAndMinute)
                        Button(chosenMinute218 == nil ? "使用所示时间" : "取消指定时间") {
                            chosenMinute218 = chosenMinute218 == nil ? DietClock218.minute(draftCreatedAt) : nil
                        }
                    }.clubSettingsListChrome()
                    .navigationTitle("修改记录时间")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { showDateSheet = false }
                        }
                    }
                }
                .presentationDetents([.height(280)])
            }

            Menu {
                ForEach(MealCategorySuggestion.categories, id: \.self) { value in
                    Button {
                        BojiHaptics.selection()
                        category = value
                    } label: {
                        HStack {
                            Text(value)
                            if category == value {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                BojiGlassCard(radius: 20, padding: 14) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("餐别")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(BojiColor.textSecondary)
                            Text(category)
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(BojiColor.textPrimary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(BojiColor.textTertiary)
                    }
                }
            }
            .buttonStyle(.bojiTap)
        }
    }

    @ViewBuilder
    private var mealHeader: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(ClubDates.label(date, format: "M月d日 EEE"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(BojiColor.textSecondary)
                Text(isReviewStage ? "核对这一餐" : "记录这一餐")
                    .bojiFont(.pageTitle)
                    .foregroundStyle(BojiColor.textPrimary)
            }
            Spacer()
            if restoredDraft {
                Text("已恢复草稿")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(BojiColor.emerald)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(BojiColor.emerald.opacity(0.12), in: Capsule())
            }
        }
        if prefilled == nil, !draftChoices.isEmpty, draftLoaded {
            Button("查看其他餐食草稿") { guard persistDraft() else { return }; loadDraftChoices(); showDraftChoices = true }
                .font(.caption.weight(.semibold))
                .foregroundStyle(BojiColor.textSecondary)
                .disabled(isBusy || loadingPhoto || takingPhoto)
        }
    }

    @ViewBuilder
    private var prefilledDateNotice: some View {
        if let original = prefilled?.invalidOriginalDate {
            Text("原结果日期“\(original)”无法使用。请在下面明确选择这餐的实际日期，再保存。")
                .font(.subheadline).foregroundStyle(.red)
            Button(repairedDateConfirmed ? "已确认记录日期" : "确认这餐记在 \(ClubDates.label(date))") { repairedDateConfirmed = true }
                .buttonStyle(SecondaryButton())
        }
        DatePicker("记录日期", selection: Binding(get: { date }, set: { _ = changeDraftDate(to: $0) }), in: ...Date(), displayedComponents: .date)
            .bojiOnChange(of: ClubDates.key(date)) { _, _ in if prefilled?.invalidOriginalDate != nil { repairedDateConfirmed = false } }
        Text("看看日期和份量，确认后保存。").font(.caption).foregroundStyle(BojiColor.textSecondary)
    }

    @ViewBuilder
    private var quickMealsStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("最近常吃")
                .font(.caption.weight(.medium))
                .foregroundStyle(BojiColor.textTertiary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(cachedFrequentMeals, id: \.id) { item in
                        Button {
                            applyQuickMeal(item)
                        } label: {
                            HStack(spacing: 6) {
                                Text(item.name)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(BojiColor.textPrimary)
                                    .lineLimit(1)
                                Text("\(Int(item.calories.rounded())) kcal")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(BojiColor.textSecondary)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(BojiColor.subtleSurface, in: Capsule())
                        }
                        .buttonStyle(.bojiTap)
                    }
                }
            }
        }
        .padding(.top, 4)
        .padding(.bottom, 12)
    }

    private struct CorrectionSnapshot: Codable {
        var id: UUID; var date: String; var name: String; var category: String; var components: [FoodComponent]
        var calories: Double; var protein: Double; var carbs: Double; var fat: Double; var fraction: Double
    }

    private var correctionSnapshot: Data? {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return try? encoder.encode(CorrectionSnapshot(id: draftID, date: ClubDates.key(date), name: name, category: category, components: components, calories: calories, protein: protein, carbs: carbs, fat: fat, fraction: fraction))
    }

    // MARK: BUILD187 #3 / BUILD188 #11：改名后按新名字重新计算营养

    /// 名字下面的一行：有待重算的新名字 → 「按『X』重新计算营养」按钮；正在算；算好了（新旧对比 + 撤销）；没算成（真实原因 + 重试）。
    @ViewBuilder private var renameStatusLine: some View {
        Group {
            if renameBusy {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("正在按「\(name.trimmingCharacters(in: .whitespacesAndNewlines))」重新计算…")
                }
                .foregroundStyle(BojiColor.textSecondary)
            } else if renamePending {
                VStack(spacing: 4) {
                    if let renameError {
                        Text(renameError)
                            .foregroundStyle(Color.orange)
                            .multilineTextAlignment(.center)
                    }
                    Button {
                        BojiHaptics.tick()
                        titleFocused = false
                        startRenameRecompute()
                    } label: {
                        Label(renameError == nil ? "按「\(String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(12)))」重新计算营养" : "重试",
                              systemImage: "arrow.triangle.2.circlepath")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(BojiColor.actionBlue)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(BojiColor.actionBlue.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.bojiTap)
                    .disabled(isBusy || correctionBusy)
                    .accessibilityIdentifier("meal-rename-recompute")
                }
            } else if let undo = renameUndo {
                HStack(spacing: 10) {
                    Text(renameDiffText(undo))
                        .foregroundStyle(BojiColor.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Button("撤销") {
                        BojiHaptics.tick()
                        applyRenameUndo(undo)
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(BojiColor.actionBlue)
                }
            } else if let renameError {
                Text(renameError)
                    .foregroundStyle(BojiColor.textSecondary)
            }
        }
        .font(.system(size: 13))
        .frame(maxWidth: .infinity)
        .transition(.opacity)
        .animation(.easeOut(duration: 0.2), value: renameBusy)
        .animation(.easeOut(duration: 0.2), value: renameUndo?.id)
        .animation(.easeOut(duration: 0.2), value: renamePending)
    }

    /// 只比较字和数字：只改了空格、标点不算改名。
    private static func renameKey(_ value: String) -> String {
        String(value.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    /// 已经有估算值可以按新名字重算（纯手填、什么都没识别过的记录只改名字）。
    private var hasRecomputableEstimate: Bool {
        !components.isEmpty || [calories, protein, carbs, fat].contains(where: { $0 > 0 })
    }

    /// 名字已经改了，但营养还是旧名字的数值。
    private var renamePending: Bool {
        guard let source = renameSource, renameSourceJob == (sourceJobID ?? jobID),
              !isPlaceholderName, hasRecomputableEstimate else { return false }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && Self.renameKey(source) != Self.renameKey(trimmed)
    }

    /// 「热量 520 → 380 千卡  蛋白 18 → 26 克」。
    private func renameDiffText(_ undo: MealRenameUndo) -> String {
        let oldKcal = FoodComponent.total(\.calories, components: undo.components, fraction: undo.fraction, fallback: undo.calories)
        let oldProtein = FoodComponent.total(\.protein, components: undo.components, fraction: undo.fraction, fallback: undo.protein)
        let newKcal = total(\.calories, fallback: calories)
        let newProtein = total(\.protein, fallback: protein)
        return "热量 \(Int(oldKcal.rounded())) → \(Int(newKcal.rounded())) 千卡  蛋白 \(Int(oldProtein.rounded())) → \(Int(newProtein.rounded())) 克"
    }

    /// 离开输入框 / 点键盘「完成」：名字和营养对不上就自动开始重算。
    private func handleRenameCommit() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed != name { name = trimmed }
        if let source = renameSource, Self.renameKey(source) == Self.renameKey(trimmed) {
            // 改回了原来的名字：什么都不用算。
            renameSource = nil
            renameError = nil
            return
        }
        guard renameSource != nil else { return }
        persistDraft()
        guard renamePending else {
            // 没有可以重算的估算值：只改名字。
            renameSource = nil
            return
        }
        // BUILD197（用户反馈：改完名字识别结果被自动改、还自动保存了）：失焦只把状态标成「名字和营养对不上」，
        // 页面上会出现「按『X』重新计算营养」按钮，由用户自己点；不再静默发起重算去覆盖已经核对过的数值。
    }

    /// 开始按新名字重算。`renameBusy` 在这里同步置位，按钮、失焦、保存几条路径同时触发也只会算一次。
    private func startRenameRecompute() {
        guard renamePending, let source = renameSource, !isBusy, !correctionBusy, !renameBusy else { return }
        guard ai.routingConsentGranted else { featureAuthorization = .cloudAI; return }
        let target = name.trimmingCharacters(in: .whitespacesAndNewlines)
        renameBusy = true
        renameError = nil
        renameUndo = nil
        renameTask?.cancel()
        renameTask = Task { await reestimateForRename(from: source, to: target) }
    }

    private func applyRenameUndo(_ undo: MealRenameUndo) {
        withAnimation(.snappy(duration: 0.3)) {
            name = undo.name
            components = undo.components
            calories = undo.calories; protein = undo.protein; carbs = undo.carbs; fat = undo.fat
            fraction = undo.fraction
            estimateNotes = undo.notes
            renameUndo = nil
            renameSource = nil
            renameError = nil
        }
        persistDraft()
    }

    /// 底部「保存」。BUILD188 #11：原来键盘还开着时点保存，失焦和保存同一刻发生，存进去的是旧名字的营养、
    /// 页面随即关掉，重算结果没处落。现在先收键盘、按需开始重算，算完自动保存；没算成就让用户选。
    private func attemptBottomSave() {
        if titleFocused { titleFocused = false }
        if nameBeforeEdit != nil { nameBeforeEdit = nil }
        handleRenameCommit()
        // BUILD197：正在重算时点保存只提示，不排队自动保存——算完让用户再看一眼数值、再手动点保存。
        if renameBusy {
            BojiToastCenter.shared.show("正在重新计算", detail: "算完再保存", kind: .info)
            return
        }
        if renamePending {
            confirmRenameBeforeSave = true
            return
        }
        performBottomSave()
    }

    private func performBottomSave() {
        if entryMode == .voice && multipleMeals {
            showBatchReview = true
        } else if hasNutritionValues {
            save()
        } else {
            confirmUnknownNutrition = true
        }
    }

    /// 按新名字重算。不再带着旧食材的名字和营养去问（模型会照抄旧数值），只带份量作参考，按普通文字识别算一遍；
    /// 名字以用户改的为准，整餐食用比例沿用照片识别的结果。
    private func reestimateForRename(from oldName: String, to newName: String) async {
        defer { renameBusy = false }
        func fail(_ text: String) {
            renameError = text
        }
        guard draftLoaded, draftOwner == store.editingAccountID else { fail("草稿还没准备好，稍后再试"); return }
        guard let captured = correctionSnapshot else { fail("草稿数值暂时读不到，稍后再试"); return }
        let undo = MealRenameUndo(name: oldName, components: components, calories: calories, protein: protein,
                                  carbs: carbs, fat: fat, fraction: fraction, notes: estimateNotes)
        let owner = draftOwner
        let grams = components.filter { ["g", "克", "G", "ml", "毫升"].contains($0.unit.trimmingCharacters(in: .whitespaces)) }
            .reduce(0.0) { $0 + $1.amount }
        let portion = grams >= 10 ? "，整份约 \(Int(grams.rounded())) 克" : ""
        let payload: [String: JSONValue] = [
            "source": .string("text"),
            "description": .string(String((newName + portion).prefix(200))),
            "meal_category": .string(category),
            "draft_id": .string(draftID.uuidString.lowercased()),
            "timeZone": .string(TimeZone.current.identifier)
        ]
        let started = Date()
        do {
            let id = try ai.submit(AIInput(kind: "food", date: ClubDates.key(date), payload: payload))
            let deadline = Date().addingTimeInterval(30)
            while Date() < deadline, !Task.isCancelled {
                if let job = ai.job(id) {
                    if job.status == "succeeded" {
                        guard let result = job.result, result.kind == "meal",
                              (result.components?.isEmpty == false) || [result.calories, result.protein, result.carbs, result.fat].contains(where: { ($0 ?? 0) > 0 }) else {
                            ai.markConsumed(id)
                            Self.logRename("no-meal-result", id: id, started: started, detail: job.result?.kind)
                            fail("没能按「\(newName)」算出营养，换个说法试试")
                            return
                        }
                        guard owner == store.editingAccountID, draftOwner == owner, correctionSnapshot == captured,
                              Self.renameKey(name) == Self.renameKey(newName) else {
                            ai.markConsumed(id)
                            fail("等待期间你又改了内容，这次结果没有覆盖")
                            return
                        }
                        BojiHaptics.tick()
                        withAnimation(.snappy(duration: 0.35)) {
                            // 名字以你改的为准，不用模型返回的名字。
                            components = result.components ?? []
                            calories = result.calories ?? 0; protein = result.protein ?? 0
                            carbs = result.carbs ?? 0; fat = result.fat ?? 0
                            estimateNotes = result.notes.isEmpty ? ["已按「\(newName)」重新估算营养，请核对。"] : result.notes
                            sourceJobID = nil
                            renameSource = nil
                            renameSourceJob = nil
                            renameUndo = undo
                        }
                        ai.markConsumed(id)
                        persistDraft()
                        // BUILD197：重算完只更新页面，保存一律由用户点；结果可用「撤销」退回旧数值。
                        BojiToastCenter.shared.show("已按「\(newName)」重新估算，请核对")
                        return
                    }
                    if ["failed", "deleted", "expired", "rejected"].contains(job.status) {
                        Self.logRename(job.status, id: id, started: started, detail: job.error)
                        fail(Self.renameFailureText(job.error))
                        return
                    }
                }
                try? await Task.sleep(for: .seconds(0.8))
            }
            if Task.isCancelled { return }
            Self.logRename("timeout", id: id, started: started, detail: nil)
            fail("识别服务等太久了，稍后点「重试」")
        } catch {
            Self.logRename("submit-error", id: nil, started: started, detail: AppErrorText.message(error))
            fail(Self.renameFailureText(AppErrorText.message(error)))
        }
    }

    /// 把服务端 / 网络的原因翻成一句能看懂的话（原来一律是「名字已改，营养数值没有变」，看不出是哪种失败）。
    private static func renameFailureText(_ raw: String?) -> String {
        let text = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = text.lowercased()
        if lower.contains("network") || lower.contains("offline") || text.contains("网络") || text.contains("连接") {
            return "网络不太好，稍后点「重试」"
        }
        if text.contains("繁忙") || lower.contains("busy") || lower.contains("rate") || text.contains("稍后") {
            return "识别服务繁忙，稍后点「重试」"
        }
        if text.contains("不是食物") || text.contains("无法识别") || lower.contains("not food") {
            return "这个名字没认出来，换个说法试试"
        }
        if text.isEmpty { return "这次没算成，名字已改，营养还是原来的数值" }
        return "没算成：" + String(text.prefix(40))
    }

    /// 留一条诊断记录（「设置 › 反馈问题」导出日志时能看到是哪一种失败）。
    private static func logRename(_ outcome: String, id: String?, started: Date, detail: String?) {
        let line = "[MealRename] \(outcome) job=\(id ?? "-") \(Int(Date().timeIntervalSince(started) * 1000))ms \(detail ?? "")"
        #if DEBUG
        print(line)
        #endif
        var recent = UserDefaults.standard.stringArray(forKey: "diagnostics.mealRename") ?? []
        recent.append(ISO8601DateFormatter().string(from: Date()) + " " + line)
        UserDefaults.standard.set(Array(recent.suffix(20)), forKey: "diagnostics.mealRename")
    }

    private func applyNaturalLanguageCorrection() async {
        let text = correctionText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, draftLoaded, draftOwner == store.editingAccountID, !isBusy, !correctionBusy else { return }
        guard ai.routingConsentGranted else { featureAuthorization = .cloudAI; return }
        correctionBusy = true; correctionError = nil; correctionJobID = nil
        defer { correctionBusy = false }
        if let value = MealCorrectionRules.explicitFraction(text) {
            fraction = value; estimateNotes.append("整餐食用比例已按你的描述调整，请核对后保存。"); persistDraft(); correctionText = ""; return
        }
        guard let captured = correctionSnapshot else { correctionError = "草稿数值暂不可用，请先核对。"; return }
        let owner = draftOwner
        correctionSequence += 1
        let context: [String: JSONValue] = [
            "draft_id": .string(draftID.uuidString.lowercased()),
            "revision": .number(Double(correctionSequence)),
            "name": .string(name), "category": .string(category),
            "components": .array(components.map { component in
                .object(["name": .string(component.name), "amount": .number(component.amount), "unit": .string(component.unit),
                         "calories": .number(component.calories), "protein": .number(component.protein),
                         "carbs": .number(component.carbs), "fat": .number(component.fat)])
            }),
            "fraction": .number(fraction),
            "nutrition_sources": .array(components.compactMap { $0.sourceDatabase.map(JSONValue.string) }),
            "uncertainty_note": .string(estimateNotes.joined(separator: "；"))
        ]
        let payload: [String: JSONValue] = [
            "source": .string("text"), "description": .string(text), "meal_category": .string(category),
            "draft_id": .string(draftID.uuidString.lowercased()), "draft_context": .object(context),
            "timeZone": .string(TimeZone.current.identifier)
        ]
        do {
            let id = try ai.submit(AIInput(kind: "food", date: ClubDates.key(date), payload: payload))
            correctionJobID = id
            let deadline = Date().addingTimeInterval(60)
            while Date() < deadline, !Task.isCancelled {
                if let job = ai.job(id) {
                    if job.status == "succeeded", let result = job.result, result.kind == "meal" {
                        guard owner == store.editingAccountID, draftOwner == owner, correctionSnapshot == captured else {
                            correctionError = "草稿在等待期间已修改，这次结果没有覆盖新修改。请重新核对后再试。"
                            return
                        }
                        if let value = result.consumed_fraction, value.isFinite, value > 0, value <= FoodPortionPicker.maximum { fraction = value }
                        if let newName = result.name, !newName.isEmpty { name = newName }
                        if let newComponents = result.components { components = newComponents }
                        calories = result.calories ?? 0; protein = result.protein ?? 0
                        carbs = result.carbs ?? 0; fat = result.fat ?? 0
                        estimateNotes = result.notes
                        sourceJobID = nil
                        // BUILD188 #11：自然语言修正已经按新内容算过了，改名的对照作废。
                        renameSource = nil
                        renameUndo = nil
                        renameError = nil
                        persistDraft()
                        correctionText = ""
                        showMealCorrection131 = false
                        return
                    }
                    if ["failed", "deleted", "expired", "rejected"].contains(job.status) {
                        correctionError = job.error ?? "这次修正没有完成，原草稿已保留。"
                        return
                    }
                }
                try? await Task.sleep(for: .seconds(0.8))
            }
            correctionError = "修正等待较久，原草稿已保留；可稍后重试。"
        } catch { correctionError = AppErrorText.message(error) }
    }

    private func computeRecentFrequentMeals() -> [Meal] {
        var seen = Set<String>()
        var results: [Meal] = []
        for key in store.state.days.keys.sorted(by: >).prefix(21) {
            guard let meals = store.state.days[key]?.meals else { continue }
            for meal in meals.reversed() {
                let trimmed = meal.name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, meal.hasNutrition, seen.insert(trimmed).inserted else { continue }
                results.append(meal)
                if results.count >= 6 { return results }
            }
        }
        return results
    }

    private func applyQuickMeal(_ item: Meal) {
        BojiHaptics.latch()
        name = item.name
        calories = item.calories
        protein = item.protein
        carbs = item.carbs
        fat = item.fat
        components = item.components ?? []
        fraction = 1.0
        persistDraft()
    }

    private var macroAwareTip: String {
        MealNutritionAdvice.tip(calories: calories, protein: protein, carbs: carbs, fat: fat, goal: store.state.profile.normalizedGoal)
    }

    @ViewBuilder
    private var recognitionSection: some View {
        if entryMode == .voice, jobID == nil, !ai.routingConsentGranted {
            FeatureAuthorizationNotice(topic: .cloudAI, detail: "开启云端 AI 后，可以识别你填的餐食描述并估算营养。")
        }
        if loadingPhoto { ClubLoadingCard(title: "正在读取照片…") }
        AIJobStatusView(id: jobID, animated: true)
        BojiAIJobModelBadge(jobID: jobID)
        if ai.job(jobID)?.result?.kind == "meal_batch" {
            ForEach(Array((ai.job(jobID)?.result?.notes ?? []).enumerated()), id: \.offset) { _, note in
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
        }
        if estimateIsStale {
            Label("描述已更新。点此重新识别，或直接保存现有估算数值。", systemImage: "info.circle")
                .font(.caption).foregroundStyle(.secondary)
        }
        if let previous = previousRecognitionJobID, !isBusy {
            Button("返回上一次识别结果") {
                if let jobID, jobID != previous { ai.markConsumed(jobID) }
                jobID = previous; previousRecognitionJobID = nil; applyResult(); persistDraft()
            }.buttonStyle(SecondaryButton())
        }
        if isBusy {
            Button("停止识别，改为手动填写") {
                BojiHaptics.tick()
                abortRecognition()
                captureMode = false
                if entryMode == .voice {
                    entryMode = .manual; multipleMeals = false
                }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(BojiColor.textSecondary)
        }
        if ai.job(jobID)?.result?.is_food == false {
            Text(ai.job(jobID)?.request.payload["source"]?.string == "text" ? "这段描述暂时无法整理为一餐，请核对食物、日期和餐别后重试。" : "没有识别到可辨认的食物，请重拍或手动填写。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var compositionSection: some View {
        if !components.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                FoodCompositionEditor(items: $components, fraction: $fraction, editingValid: $portionInputsValid)
                    .disabled(isBusy)
            }
        } else {
            VStack(spacing: 12) {
                valueRow("热量", value: $calories, unit: "kcal")
                Divider()
                valueRow("蛋白质", value: $protein, unit: "g")
                Divider()
                valueRow("碳水", value: $carbs, unit: "g")
                Divider()
                valueRow("脂肪", value: $fat, unit: "g")
            }
            .disabled(isBusy)
        }
    }

    private var bottomAction: some View {
        VStack(spacing: 8) {
            if let reason = bottomActionReason {
                Text(reason)
                    .font(.caption)
                    .foregroundStyle(BojiColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button {
                if !canUseBottomAction {
                    BojiHaptics.warning()
                    if let reason = bottomActionReason {
                        BojiToastCenter.shared.show(reason, kind: .info)
                    }
                    return
                }
                // 这里只给中性反馈：成功震动只在真正写入成功后由 save() 发出。
                // 之前 success() 写在动作之前，走「逐餐核对」「营养未知确认」甚至失败路径也会响成功震动。
                BojiHaptics.tick()
                attemptBottomSave()
            } label: {
                Text(renameBusy ? "计算中…" : (entryMode == .voice && multipleMeals ? "核对并保存全部餐食" : "保存"))
                    .font(ClubActionMetrics.labelFont)
                    .foregroundStyle(BojiColor.invertedInk)
                    .frame(maxWidth: .infinity, minHeight: ClubActionMetrics.primaryHeight)
                    .bojiProminentGlass(in: Capsule(), interactive: false)
                    .contentShape(Capsule())
                    .opacity(canUseBottomAction && !renameBusy ? 1 : 0.38)
            }
            .buttonStyle(ClubPillButtonStyle())
            .disabled(renameBusy)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.regularMaterial, ignoresSafeAreaEdges: .bottom)
    }

    /// 拍照阶段：取景框填满整个弹窗，顶部与底部按钮全部直接内嵌悬浮于取景画面内（修复问题 17）
    private var photoStage: some View {
        ZStack(alignment: .top) {
            photoCaptureArea
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if showRestoredHint {
                Text("已恢复草稿")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(BojiColor.emerald)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.black.opacity(0.55), in: Capsule())
                    .padding(.top, 56)
                    .transition(.opacity)
            }
        }
        .task(id: showRestoredHint) {
            guard showRestoredHint else { return }
            try? await Task.sleep(for: .seconds(2))
            withAnimation(.easeInOut(duration: 0.2)) { showRestoredHint = false }
        }
    }

    private var navigationEditor: some View {
        Group {
            if isReviewStage || entryMode == .voice {
                VStack(spacing: 0) {
                    editorScroll
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if isReviewStage {
                        // BUILD180 W5：照片识别中底栏先藏起来（这时也不能保存），整页只有悬浮的食物；结果回来再显示。
                        // 改为直接由 VStack 承托底栏，避免 iOS 26 上动态 presentationDetents + 条件 safeAreaInset + move transition 导致底栏偶发不显示或失灵。
                        if !b180Scanning {
                            bottomAction
                        }
                    } else if entryMode == .voice {
                        voiceBottomBar
                    }
                }
                .animation(reduceMotion ? .easeInOut(duration: 0.2) : .easeInOut(duration: 0.24), value: b180Scanning)
                .animation(reduceMotion ? .easeInOut(duration: 0.2) : .easeInOut(duration: 0.24), value: isReviewStage)
            } else {
                photoStage
                    .background(Color.black)
                    .ignoresSafeArea()
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(isFullScreenCameraCapture ? .hidden : .visible, for: .navigationBar)
        .toolbar {
            if !isFullScreenCameraCapture {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        BojiHaptics.tick()
                        // 关闭就是关闭：先把在飞的识别作废，返回后不会被旧结果回填到下一餐
                        abortRecognition()
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(BojiColor.textPrimary)
                            .frame(width: 34, height: 34)
                            .background(BojiColor.subtleSurface, in: Circle())
                    }
                    .buttonStyle(.bojiTap)
                }
                // BUILD183 #14：语音 / 文字页的日期和餐别已经在页面顶部一行里，导航栏中间不再重复。
                if !isReviewStage && entryMode != .voice {
                    ToolbarItem(placement: .principal) {
                        Menu {
                            ForEach(MealCategorySuggestion.categories, id: \.self) { value in
                                Button(value) { category = value }
                            }
                        } label: {
                            VStack(spacing: 1) {
                                HStack(spacing: 4) {
                                    Text(category).font(.headline)
                                    Image(systemName: "chevron.down").font(.caption.weight(.bold))
                                }
                                if !ClubDates.calendar.isDateInToday(date) {
                                    Text(ClubDates.label(date, format: "M月d日 EEE"))
                                        .font(.caption2)
                                        .foregroundStyle(BojiColor.textSecondary)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .clubFloatingGlass(in: Capsule())
                        }
                        .accessibilityIdentifier("meal-category-menu")
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("手动") {
                            BojiHaptics.selection()
                            entryMode = .manual
                            captureMode = false
                            detent = .large
                        }
                    }
                } else if !isReviewStage && entryMode == .voice {
                    // v11 #4：语音/文字录入页右上角只保留极简「手动」切换，不再错误落入核对页的「⋯ + 选图」工具栏。
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("手动") {
                            BojiHaptics.selection()
                            descriptionFocused = false
                            speech.stop()
                            entryMode = .manual
                            captureMode = false
                            detent = .large
                        }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(BojiColor.textSecondary)
                    }
                } else {
                    ToolbarItem(placement: .topBarTrailing) {
                        HStack(spacing: 8) {
                            Menu {
                                if photo != nil {
                                    Button {
                                        identify(forceNew: true)
                                    } label: {
                                        Label("重新 AI 识别", systemImage: "sparkles")
                                    }
                                    Button(role: .destructive) {
                                        confirmRetake = true
                                    } label: {
                                        Label("重拍照片", systemImage: "camera")
                                    }
                                }
                                Button {
                                    showMacroEditSheet = true
                                } label: {
                                    Label("手动修改热量与营养素", systemImage: "slider.horizontal.3")
                                }
                                if prefilled == nil, !draftChoices.isEmpty, draftLoaded {
                                    Button("查看其他餐食草稿") {
                                        guard persistDraft() else { return }
                                        loadDraftChoices()
                                        showDraftChoices = true
                                    }
                                }
                            } label: {
                                Image(systemName: "ellipsis")
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundStyle(BojiColor.textPrimary)
                                    .frame(width: 34, height: 34)
                                    .background(BojiColor.subtleSurface, in: Circle())
                            }

                            PhotosPicker(selection: $photoItem, matching: .images) {
                                Image(systemName: "photo.badge.plus")
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundStyle(BojiColor.textPrimary)
                                    .frame(width: 34, height: 34)
                                    .background(BojiColor.subtleSurface, in: Circle())
                            }
                            .buttonStyle(.bojiTap)
                        }
                    }
                }
            }
        }
    }

    /// BUILD183 #14：底栏 = 相机 · 大号「按住说话」· 识别 →。按住说话、松开结束；也支持轻点开始 / 再点结束。
    /// 「仅记餐名（不估算）」放进「识别 →」的长按菜单。
    private var voiceBottomBar: some View {
        let trimmed = mealDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        let liveHint = trimmed.isEmpty ? nil : MealDescriptionUnderstanding.inspect(trimmed, date: date, category: category)
        let willSplit = liveHint?.isMultipleMeals == true
        let talkDisabled = isBusy || batchHasHandledMeals
        return HStack(spacing: 12) {
            Button {
                BojiHaptics.selection()
                descriptionFocused = false
                speech.stop()
                entryMode = .photo
                captureMode = true
                takingPhoto = false
            } label: {
                Image(systemName: "camera.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .frame(width: 52, height: 52)
                    .b180Control(Circle())
            }
            .buttonStyle(.bojiTap)
            .accessibilityLabel("切回拍照识餐")

            HStack(spacing: 8) {
                Image(systemName: speech.isRecording ? "waveform" : "mic.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(speech.isRecording ? BojiColor.emerald : BojiColor.textPrimary)
                    .bojiVariableColor(speech.isRecording, repeats: true)
                Text(speech.isRecording ? (b183HoldTalking ? "松开结束" : "点按结束") : (speech.isPreparing ? "准备中…" : "按住说话"))
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 52)
            .clubFloatingGlass(in: Capsule())
            .scaleEffect(b183PressBegan != nil ? 0.97 : 1)
            .animation(.snappy(duration: 0.18), value: b183PressBegan != nil)
            .opacity(talkDisabled ? 0.4 : 1)
            .contentShape(Capsule())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard !talkDisabled, b183PressBegan == nil else { return }
                        b183PressBegan = Date()
                        if speech.isRecording {
                            b183WasRecordingAtPress = true
                        } else {
                            b183WasRecordingAtPress = false
                            BojiHaptics.light()
                            descriptionFocused = false
                            speechPrefix = trimmed
                            Task { await speech.start() }
                        }
                    }
                    .onEnded { _ in
                        guard let began = b183PressBegan else { return }
                        b183PressBegan = nil
                        let held = Date().timeIntervalSince(began) > 0.4
                        if b183WasRecordingAtPress || held {
                            b183HoldTalking = false
                            if speech.isRecording {
                                // 结束录音用卡扣感，和开始录音的轻触明显区分。
                                BojiHaptics.latch()
                                speech.finishRecording()
                                persistDraft()
                            } else if speech.isPreparing {
                                b183StopWhenReady = true
                            }
                        } else {
                            // 轻点：保持录音，等再点一下结束。
                            b183HoldTalking = false
                        }
                    }
            )
            .bojiOnChange(of: b183PressBegan) { _, began in
                if began != nil, !b183WasRecordingAtPress {
                    // 按住超过 0.4 秒就是「按住说话」模式（提示文字换成「松开结束」）。
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(400))
                        if b183PressBegan != nil { b183HoldTalking = true }
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(speech.isRecording ? "结束录音" : "开始语音记餐")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                if speech.isRecording {
                    speech.finishRecording(); persistDraft()
                } else if !talkDisabled {
                    speechPrefix = trimmed
                    Task { await speech.start() }
                }
            }

            Button {
                BojiHaptics.latch()
                requestTextAction(estimate: true)
            } label: {
                HStack(spacing: 4) {
                    Text(willSplit ? "分餐" : "识别")
                    Image(systemName: "arrow.right").font(.system(size: 13, weight: .bold))
                }
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(trimmed.isEmpty ? BojiColor.textTertiary : BojiColor.textPrimary)
                .padding(.horizontal, 16)
                .frame(minHeight: 52)
                .b180Control(Capsule())
            }
            .buttonStyle(.bojiTap)
            .disabled(isBusy || speech.isRecording || speech.isPreparing || batchHasHandledMeals || trimmed.isEmpty)
            .contextMenu {
                if !willSplit && !trimmed.isEmpty {
                    Button { requestTextAction(estimate: false) } label: { Label("仅记餐名（不估算）", systemImage: "text.badge.checkmark") }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 10)
        .background(.ultraThinMaterial, ignoresSafeAreaEdges: .bottom)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(BojiColor.outline)
                .frame(height: 0.5)
        }
    }

    private var photoRecognitionEditor: some View {
        navigationEditor
            .task(id: photoItem) {
                guard let photoItem else { return }
                let loadID = UUID(); photoLoadID = loadID
                loadingPhoto = true
                defer { if photoLoadID == loadID { loadingPhoto = false; self.photoItem = nil } }
                do {
                    if let data = try await photoItem.loadTransferable(type: Data.self), let image = await ClubImage.preview(data, pixels: 960) {
                        guard !Task.isCancelled, photoLoadID == loadID else { return }; setPhoto(image)
                    } else if !Task.isCancelled, photoLoadID == loadID { cameraMessage = "无法读取这张照片，请换一张。" }
                } catch { if !Task.isCancelled { cameraMessage = "照片读取失败，请重试。" } }
            }
    }

    private var textRecognitionEditor: some View {
        photoRecognitionEditor
            .confirmationDialog(textNeedsAI ? "核对后识别这一餐？" : "只保存食物名称？", isPresented: $confirmTextRecognition, titleVisibility: .visible) {
                Button(textNeedsAI ? "确认日期餐别，识别餐食" : "确认日期餐别，保存名称") {
                    guard let hint = pendingTextHint, applyTextContext(hint) else { return }
                    if textNeedsAI { identifyText() }
                    else { prepareNameOnlyRecord() }
                }
                Button("取消", role: .cancel) { }
            } message: {
                let hint = pendingTextHint ?? MealDescriptionHint(date: date, category: category)
                Text("\(ClubDates.label(hint.date, format: "yyyy年M月d日"))  \(hint.category)\n" +
                     (store.log(for: hint.date).meals.contains { $0.category == hint.category } ? "这天已有同类餐食，本次另记一餐，不会覆盖。\n" : "") +
                     (textNeedsAI ? "仅核对后的文字用于云端 AI 分析，不发送录音或照片。识别会替换当前名称和营养数据，请核对份量后再保存。" : "营养值将标为未知，不会当作零热量。"))
            }
            .onAppear {
                cachedFrequentMeals = computeRecentFrequentMeals()
                restoreDraft()
                if MealEntryMode.resolve(requestedEntryMode) == .manual { entryMode = .manual; captureMode = false }
                // BUILD195 #8：饮食页底部「按住说话」录好的那一段，打开编辑页时直接填进描述。
                if let spoken = BojiMealVoicePrefill195.take(), !spoken.isEmpty {
                    updateDescription(mealDescription.isEmpty ? spoken : mealDescription + "\n" + spoken)
                }
                if isReviewStage { detent = .large }
            }
    }

    private var reviewEditor: some View {
        textRecognitionEditor
            .confirmationDialog("保留当前营养估算？", isPresented: $confirmExistingEstimate, titleVisibility: .visible) {
                Button("已核对，保留现有数值并保存") { save(unknownNutrition: !hasNutritionValues, acceptingExistingEstimate: true) }
                Button("继续修改或重新识别", role: .cancel) { }
            } message: { Text("描述改了，数值还是上次识别的") }
            .sheet(isPresented: $showBatchReview) {
                // 只在确实有分餐结果时呈现：之前是裸 `if let jobID`，
                // 一旦 jobID 在呈现瞬间被清空（清除/重拍/新建），就会弹出一张完全空白的「逐餐核对」页，
                // 用户看到的就是「识别过程中突然跳走、还关不掉」。
                if let jobID, ai.job(jobID)?.result?.kind == "meal_batch" {
                    MealBatchReviewView(jobID: jobID) { saved = true; clearDraft(); onSaved?(); dismiss() }
                } else {
                    Color.clear.onAppear { showBatchReview = false }
                }
            }
            .sheet(isPresented: $showDraftChoices) { draftSelection }
    }

    private var draftSelection: some View {
        NavigationStack {
            List {
                Section("这一天尚未保存的餐食") {
                    ForEach(draftChoices) { choice in
                        Button { if restore(choice) { showDraftChoices = false } } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text("\(choice.draft.category)  \(choice.draft.name.isEmpty ? "未命名餐食" : choice.draft.name)")
                                if let created = choice.draft.createdAt {
                                    Text("创建于 \(created.formatted(date: .omitted, time: .shortened))").font(.caption).foregroundStyle(.secondary)
                                }
                                if choice.draft.category == category { Text("优先继续这餐").font(.caption2).foregroundStyle(.secondary) }
                            }
                        }.buttonStyle(ClubActionButtonStyle(kind: .row)).tint(.primary).swipeActions { Button("删除", role: .destructive) { deletingDraft = choice } }
                    }
                }
                Button("新建另一餐") { startNewDraft(); showDraftChoices = false }.buttonStyle(ClubActionButtonStyle(kind: .row))
            }.clubListSurface()
            .navigationTitle("继续草稿或新建")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消记餐") { showDraftChoices = false; dismiss() } } }
        }
        .confirmationDialog("删除这份餐食草稿？", isPresented: Binding(get: { deletingDraft != nil }, set: { if !$0 { deletingDraft = nil } }), titleVisibility: .visible) {
            Button("删除草稿和未采用的识别", role: .destructive) { if let choice = deletingDraft { deleteDraft(choice) }; deletingDraft = nil }
            Button("保留", role: .cancel) { deletingDraft = nil }
        } message: { Text("已保存的餐食不会受影响；其他餐食草稿会继续保留。") }
        .alert("餐食草稿提示", isPresented: Binding(get: { cameraMessage != nil }, set: { if !$0 { cameraMessage = nil } })) { Button("知道了") { cameraMessage = nil } } message: { Text(cameraMessage ?? "") }
        .interactiveDismissDisabled()
    }

    private var lifecycleEditor: some View {
        reviewEditor
            .task(id: draftData) {
                do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                guard !Task.isCancelled else { return }; persistDraft()
            }
            .bojiOnChange(of: photo) { _, _ in persistDraftPhoto() }
            .onDisappear { speech.stop(); persistDraft() }
            .bojiOnChange(of: entryMode) { _, mode in
                speech.stop()
                captureMode = mode == .photo
                takingPhoto = false
                // BUILD197：切到语音输入不再强拉 .large（保持半屏，识别出结果后才展开）。
            }
            .bojiOnChange(of: scenePhase) { _, phase in if phase == .background || (phase != .active && speech.isRecording) { speech.stop(); persistDraft() } }
            // 独立挂在 lifecycleEditor 上，避免与 reviewEditor 的 confirmationDialog 叠在同一节点导致 iOS 26.4 弹窗失效。
            .confirmationDialog("这餐还没有营养数据", isPresented: $confirmUnknownNutrition, titleVisibility: .visible) {
                Button("先保存，营养值标记为未知") { save(unknownNutrition: true) }
                Button("继续填写", role: .cancel) { }
            } message: { Text("会保存名字和照片，热量记为未知") }
    }

    private var observedEditor: some View {
        lifecycleEditor
            .bojiFeedback(.success, trigger: recognitionFeedback)
            .bojiOnChange(of: speech.transcript) { _, text in
                guard !text.isEmpty else { return }
                updateDescription(speechPrefix.isEmpty ? text : speechPrefix + "\n" + text)
                if mealDescription.count >= 2000 { speech.stop() }
            }
            .bojiOnChange(of: ai.job(jobID)?.status) { _, _ in applyResult() }
            .bojiOnChange(of: jobID) { _, _ in applyResult() }
            .bojiOnChange(of: store.editingAccountID) { _, owner in
                if draftOwner != nil, owner != draftOwner { showDraftChoices = false; dismiss() }
            }
            // BUILD188 #11：名字改了、营养还是旧名字的（没算成或网络不通）时点保存。移出 safeAreaInset 避免 iOS 26.4 弹窗不触发。
            .confirmationDialog("名字改了，营养还是原来的数值", isPresented: $confirmRenameBeforeSave, titleVisibility: .visible) {
                Button("重新计算") { startRenameRecompute() }
                Button("只保存名字") {
                    renameSource = nil
                    performBottomSave()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("现在的热量和三大营养素是按「\(renameSource ?? "原来的名字")」算的。")
            }
    }

    // 独立挂在最外层节点，避免与 observedEditor 的 confirmationDialog 叠在同一节点导致 iOS 26 弹窗被吞。
    private var presentedEditor: some View {
        observedEditor
            .alert("餐食记录提示", isPresented: Binding(get: { cameraMessage != nil && !showDraftChoices }, set: { if !$0 { cameraMessage = nil } })) {
                Button("知道了") { cameraMessage = nil }
            } message: { Text(cameraMessage ?? "") }
    }

    private var cameraActive: Bool {
        draftLoaded && !showDraftChoices && draftOwner != nil && draftOwner == store.editingAccountID && captureMode &&
        photo == nil && scenePhase == .active && !loadingPhoto && !isBusy
    }

    // BUILD183 #14：语音 / 文字记餐重做成单屏。日期和餐别合进顶部一行；输入就是页面本身（22pt 大字、没有卡片框）；
    // 识别出的食物在输入下面排成浅底「词块」，多餐时每段前面标 早 / 午 / 晚；空的时候只有一条示例，点 ↻ 换一条；
    // 录音时输入区边缘泛一圈红色微光 + 一条随音量起伏的声波，不再插红色提示条；字数只在超过 1800 字时出现。
    private static let b183Examples: [String] = [
        "早上三个鸡蛋，中午两个包子，晚上三根油条",
        "午餐一碗米饭、150 克煎鸡胸和一份清炒西兰花",
        "加餐一杯冰美式和一个蛋白棒",
        "晚饭一份牛肉面，加了一个卤蛋",
        "早餐一杯燕麦拿铁、两片全麦吐司"
    ]

    private var textInputArea: some View {
        let trimmed = mealDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        let liveHint = trimmed.isEmpty ? nil : MealDescriptionUnderstanding.inspect(trimmed, date: date, category: category)
        let detectedMulti = liveHint?.isMultipleMeals == true
        let example = Self.b183Examples[b183ExampleIndex % Self.b183Examples.count]
        return VStack(alignment: .leading, spacing: 18) {
            // 1. 顶部一行：日期 · 餐别 ▾
            HStack(spacing: 6) {
                DatePicker("", selection: Binding(get: { date }, set: { _ = changeDraftDate(to: $0) }), in: ...Date(), displayedComponents: .date)
                    .labelsHidden()
                    .fixedSize()
                    .disabled(isBusy || jobID != nil || speech.isRecording || speech.isPreparing)
                Text(" ").foregroundStyle(BojiColor.textTertiary)
                if detectedMulti {
                    Text("自动分餐  " + (liveHint?.detectedCategories ?? []).joined(separator: " "))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(BojiColor.emerald)
                        .lineLimit(1)
                } else {
                    Menu {
                        ForEach(MealCategorySuggestion.categories, id: \.self) { value in
                            Button(value) { category = value }
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Text(liveHint?.category ?? category)
                            Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold))
                        }
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                    }
                    .accessibilityIdentifier("meal-category-menu")
                }
                Spacer(minLength: 4)
                if !trimmed.isEmpty && !batchHasHandledMeals {
                    Button {
                        BojiHaptics.tick()
                        mealDescription = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 17))
                            .foregroundStyle(BojiColor.textTertiary)
                    }
                    .buttonStyle(.bojiTap)
                    .accessibilityLabel("清空")
                }
            }

            // 2. 输入就是页面本身（v11 #4：示例直接融入 Placeholder，释放半屏空间彻底杜绝与底栏重叠）
            ZStack(alignment: .topLeading) {
                if mealDescription.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("吃了什么？直接说，或者写下来")
                            .font(.system(size: 22, weight: .medium))
                            .foregroundStyle(BojiColor.textTertiary)
                        Text("例如：\(example)")
                            .font(.system(size: 13))
                            .foregroundStyle(BojiColor.textTertiary.opacity(0.85))
                            .lineLimit(1)
                    }
                    .padding(.top, 8)
                    .padding(.leading, 5)
                    .allowsHitTesting(false)
                }
                TextEditor(text: Binding(get: { mealDescription }, set: { newValue in
                    if speech.message != nil { speech.clearMessage() }
                    updateDescription(newValue)
                }))
                    .focused($descriptionFocused)
                    .font(.system(size: 22, weight: .medium))
                    .lineSpacing(5)
                    .frame(minHeight: 84, maxHeight: 200)
                    .scrollContentBackground(.hidden)
                    .accessibilityLabel("描述吃了什么、餐别和份量")
                    .disabled(isBusy || speech.isRecording || speech.isPreparing || batchHasHandledMeals)
            }
            .padding(.horizontal, -5)
            // BUILD197-v9：移除突兀的粉红输入框呼吸边框，保持原生干净输入区

            // 3. 识别出的食物词块（多餐时每段标 早 / 午 / 晚）
            if !trimmed.isEmpty {
                B183MealChunkFlow(chunks: B183MealChunks.split(trimmed))
                    .transition(.opacity)
            }

            // 5. 录音中改用克制的原生动态波形徽标（移除手绘红横线波纹）
            if speech.isRecording {
                HStack(spacing: 8) {
                    Image(systemName: "waveform")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(BojiColor.emerald)
                        .bojiVariableColor(true, repeats: true)
                    Text("正在聆听，说完轻点下方结束")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(BojiColor.textSecondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .clubFloatingGlass(in: Capsule())
                .transition(.opacity)
            } else if speech.isFinishing || speech.isPreparing {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.mini)
                    Text(speech.isFinishing ? "正在整理语音文字…" : "正在开启麦克风…")
                        .font(.system(size: 13))
                        .foregroundStyle(BojiColor.textSecondary)
                }
            }

            if mealDescription.count > 1800 {
                Text("\(mealDescription.count) / 2000")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(mealDescription.count >= 2000 ? Color.red : BojiColor.textTertiary)
            }
            if let message = speech.message {
                Text(message).font(.caption).foregroundStyle(BojiColor.textSecondary)
            }
            if batchHasHandledMeals {
                Text("这次分餐已开始保存，请先处理剩余餐食；已保存的不会重复识别。")
                    .font(.caption).foregroundStyle(BojiColor.textSecondary)
            }
        }
        .animation(.snappy(duration: 0.25), value: speech.isRecording)
        .bojiOnChange(of: speech.isRecording) { _, recording in
            // 按住说话时麦克风还没准备好就松手了：开起来以后马上结束。
            if recording, b183StopWhenReady {
                b183StopWhenReady = false
                speech.finishRecording()
                persistDraft()
            }
        }
    }

    private var canUseBottomAction: Bool {
        let activeBatch = jobID.map { !store.hasAppliedAIJob($0) && ai.job($0)?.consumed != true } ?? false
        let available = entryMode == .voice && multipleMeals ? activeBatch && !(ai.job(jobID)?.result?.meals?.isEmpty ?? true) : canSave
        return available && !loadingPhoto && !isBusy && !speech.isRecording && !speech.isPreparing
    }

    private var estimateIsStale: Bool {
        let id = sourceJobID ?? (ai.job(jobID)?.result?.kind == "meal_batch" ? jobID : nil)
        guard let id, let job = ai.job(id) else { return false }
        if job.result?.kind == "meal_batch", !multipleMeals { return true }
        // 仅文字/语音识别任务才需要比对原描述；拍照识别任务本身不带 description，避免从文字页切拍照时被误判过期。
        guard job.request.payload["source"]?.string == "text" else { return false }
        let original = job.request.payload["description"]?.string ?? ""
        return original.trimmingCharacters(in: .whitespacesAndNewlines) != mealDescription.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func updateDescription(_ value: String) {
        let clean = String(value.prefix(2000))
        guard clean != mealDescription else { return }
        guard !batchHasHandledMeals else { speech.stop(); cameraMessage = "请先处理剩余分餐，再修改原话。"; return }
        mealDescription = clean
    }

    private func finishReplacingRecognition(_ replacement: String) -> Bool {
        guard let previous = previousRecognitionJobID, previous != replacement else { return true }
        if let items = ai.job(previous)?.result?.meals {
            let ids = items.map { MealBatchIdentity.sourceID(root: previous, item: $0.id) } + [previous]
            guard store.handleMealRecognitionIDs(ids) else { cameraMessage = store.takeMessage(); return false }
        }
        ai.markConsumed(previous); previousRecognitionJobID = nil
        return true
    }

    private func requestTextAction(estimate: Bool) {
        descriptionFocused = false
        speech.stop()
        // 这四条守卫原来是静默 return：按了「AI 识别」什么都不发生，用户只会反复点、以为卡住。
        guard !saved else { cameraMessage = "这餐已经保存，请在饮食记录里修改。"; return }
        guard draftLoaded, draftReadable else { cameraMessage = "这餐还在准备中，请稍等一秒再试。"; return }
        guard draftOwner == store.editingAccountID else { cameraMessage = "请在当前登录账号重新打开这餐。"; return }
        guard !isBusy else { cameraMessage = "上一次识别还在进行，请等结果出来。"; return }
        let text = mealDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let hint = MealDescriptionUnderstanding.inspect(text, date: date, category: category)
        if estimate {
            guard !batchHasHandledMeals else { return }
            if hint.isMultipleMeals {
                multipleMeals = true
            } else {
                multipleMeals = false
                if !ClubDates.isFuture(hint.date) {
                    _ = changeDraftDate(to: hint.date)
                }
                category = hint.category
            }
            guard persistDraft() else { return }
            identifyText()
            return
        }
        multipleMeals = false
        if let problem = hint.problem { cameraMessage = problem; return }
        guard persistDraft() else { return }
        pendingTextHint = hint; textNeedsAI = estimate
        guard applyTextContext(hint) else { return }
        prepareNameOnlyRecord()
    }

    private func prepareNameOnlyRecord() {
        showMacroEditSheet = true
        if let jobID { ai.markConsumed(jobID) }
        jobID = nil; sourceJobID = nil; components = []; fraction = 1
        calories = 0; protein = 0; carbs = 0; fat = 0; estimateNotes = []
        name = String(mealDescription.trimmingCharacters(in: .whitespacesAndNewlines).prefix(100))
        confirmUnknownNutrition = true
    }

    private func applyTextContext(_ hint: MealDescriptionHint) -> Bool {
        guard !ClubDates.isFuture(hint.date), !isBusy, draftOwner == store.editingAccountID else { return false }
        guard changeDraftDate(to: hint.date) else { return false }
        category = hint.category
        return persistDraft()
    }

    private func changeDraftDate(to candidate: Date) -> Bool {
        guard !ClubDates.isFuture(candidate), draftLoaded, draftReadable, !saved, !isBusy, draftOwner == store.editingAccountID else { return false }
        guard ClubDates.key(candidate) != ClubDates.key(date) else { return true }
        let previous = date, oldStem = draftStem
        do {
            let folder = try prepareDraftFolder()
            date = candidate
            if let photo { try photo.write(to: folder.appendingPathComponent(draftStem + ".jpg"), options: [.atomic, .completeFileProtection]) }
            guard persistDraft() else { date = previous; return false }
            let oldJSON = folder.appendingPathComponent(oldStem + ".json")
            do {
                if FileManager.default.fileExists(atPath: oldJSON.path) {
                    try FileManager.default.moveItem(at: oldJSON, to: folder.appendingPathComponent(oldStem + "-" + UUID().uuidString + ".discarded"))
                }
            } catch {
                for ext in ["json", "jpg"] { try? FileManager.default.removeItem(at: folder.appendingPathComponent(draftStem + "." + ext)) }
                date = previous; throw error
            }
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(oldStem + ".jpg"))
            draftChoices = []; return true
        } catch { date = previous; cameraMessage = "日期修改未保存，原草稿已保留，请稍后重试。"; return false }
    }

    private func identifyText() {
        // 同样不再静默丢弃：这两种情况下按「识别」必须有回音。
        guard !batchHasHandledMeals else { cameraMessage = "这次分餐已开始保存，请先处理剩余餐食。"; return }
        guard draftOwner != nil, draftOwner == store.editingAccountID else { cameraMessage = "请在当前登录账号重新打开这餐再识别。"; return }
        guard ai.routingConsentGranted else { featureAuthorization = .cloudAI; return }
        do {
            var payload: [String: JSONValue] = [
                "source": .string("text"),
                "description": .string(mealDescription.trimmingCharacters(in: .whitespacesAndNewlines)),
                "meal_category": .string(category),
                "draft_id": .string(draftID.uuidString.lowercased())
            ]
            if multipleMeals {
                payload["mode"] = .string("multiple")
                payload["reference_date"] = .string(ClubDates.key(Date()))
            }
            let input = AIInput(kind: "food", date: ClubDates.key(date), payload: payload)
            let submitted = try ai.submit(input, forceNew: jobID != nil)
            // 重新识别就是替换：旧任务直接作废，不再保留「上一次结果」这条隐式回滚状态。
            // 这条兜底会让两套流程并行存在，用户看到的就是「点了清除还在识别中」。
            if let previous = jobID, previous != submitted { ai.markConsumed(previous) }
            jobID = submitted
            if ai.job(submitted)?.consumed == true { cameraMessage = "这段描述已经记录，可在饮食历史中修改原记录。" }
            applyResult()
        } catch {
            clearPlaceholderName()
            cameraMessage = AppErrorText.message(error)
        }
    }

    // MARK: - 相机取景框（修复问题 17：彻底消除纯白看不清字的 Bug，左上角 ×、餐别、手动 及底部快门/语音/相册全部以暗色半透明玻璃浮在取景画面中）

    private var photoCaptureArea: some View {
        VStack(spacing: 12) {
            if let photo {
                ZStack {
                    FoodCutoutView(data: photo)
                    LaserScanBeamOverlay(isScanning: isBusy)
                }
                .clipShape(RoundedRectangle(cornerRadius: BojiRadius.image, style: .continuous))
            } else if captureMode {
                // BUILD183 #13：和分享海报、「我的画面」同一套取景器：四角括号的方形取景框 + 三分线、顶部玻璃按钮、
                // 中间餐别胶囊、白色快门环、底部「拍照 · 语音 · 文字 · 手动」模式拨盘（左右滑也能切）。
                // BUILD185 #13：取景不再是正方形小框——相机画面铺满整页（填充裁切），顶部按钮、快门和模式拨盘浮在画面上；
                // 上下各一道很淡的暗角，保证白色按钮在亮画面上也看得清。拍到的是完整画面，识别用整张照片。
                GeometryReader { geo in
                    ZStack {
                        Color.black
                        MealCameraPreview(active: cameraActive, captureID: captureID, flashMode: flashMode, receive: { image in
                            guard cameraActive else { takingPhoto = false; return }; setPhoto(image)
                        }, status: { status in
                            if cameraStatus != status { cameraStatus = status }
                        }, captureFinished: { message in
                            takingPhoto = false
                            if let message { cameraMessage = message }
                        }).id(cameraAttempt)
                        .ignoresSafeArea()

                        VStack(spacing: 0) {
                            LinearGradient(colors: [.black.opacity(0.45), .clear], startPoint: .top, endPoint: .bottom)
                                .frame(height: 160)
                            Spacer(minLength: 0)
                            LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .top, endPoint: .bottom)
                                .frame(height: 260)
                        }
                        .ignoresSafeArea()
                        .allowsHitTesting(false)

                        Group {
                            if cameraStatus == .ready {
                                // 四角括号框住画面中间的主要区域（不贴屏幕边），只作构图提示，拍到的是整个画面。
                                BojiViewfinderGuides()
                                    .padding(.horizontal, 28)
                                    .padding(.top, 96)
                                    .padding(.bottom, 230)
                                BojiViewfinderHint(text: "对准这一餐")
                            } else if cameraStatus == .preparing {
                                ProgressView().tint(.white)
                            } else {
                                VStack(spacing: 12) {
                                    Image(systemName: cameraStatus == .denied ? "camera.badge.ellipsis" : "camera.fill")
                                        .font(.system(size: 28))
                                        .foregroundStyle(.white.opacity(0.85))
                                    Text(cameraStatus.message)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(.white.opacity(0.85))
                                        .multilineTextAlignment(.center)
                                        .padding(.horizontal, 20)
                                    if cameraStatus == .denied {
                                        Button("打开系统设置开启相机") {
                                            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                                        }
                                        .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .regular))
                                    } else {
                                        Button("重新打开相机") {
                                            cameraStatus = .preparing
                                            cameraAttempt += 1
                                            takingPhoto = false
                                        }
                                        .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .regular))
                                    }
                                }
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(Color.black.opacity(0.55))
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                        VStack(spacing: 0) {
                        HStack(spacing: 10) {
                            BojiViewfinderGlassButton(symbol: "xmark", label: "关闭记餐") {
                                BojiHaptics.tick()
                                // 取景框的 × 也必须先作废在飞任务。
                                abortRecognition()
                                dismiss()
                            }
                            Spacer(minLength: 6)
                            Menu {
                                ForEach(MealCategorySuggestion.categories, id: \.self) { value in
                                    Button(value) { category = value }
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    Text(category).font(.system(size: 15, weight: .bold))
                                    if !ClubDates.calendar.isDateInToday(date) {
                                        Text(ClubDates.label(date, format: "M月d日"))
                                            .font(.system(size: 13, weight: .semibold))
                                            .opacity(0.85)
                                    }
                                    Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold))
                                }
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .frame(height: 36)
                                .b180Control(Capsule())
                            }
                            .accessibilityIdentifier("meal-category-menu")
                            Spacer(minLength: 6)
                            BojiViewfinderGlassButton(symbol: flashMode.symbolName, label: flashMode.label,
                                                      tint: flashMode == .off ? .white : Color(red: 1.0, green: 0.84, blue: 0.25)) {
                                BojiHaptics.tick()
                                flashMode = flashMode.next
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 16)

                        Spacer(minLength: 10)

                        HStack {
                            PhotosPicker(selection: $photoItem, matching: .images) {
                                Image(systemName: "photo.on.rectangle")
                                    .font(.system(size: 22, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 56, height: 56)
                                    .b180Control(Circle())
                            }
                            .buttonStyle(.bojiTap)
                            .disabled(loadingPhoto || takingPhoto)
                            .accessibilityLabel("从相册选择餐食照片")
                            Spacer()
                            BojiViewfinderShutter(busy: takingPhoto, enabled: cameraStatus == .ready && cameraActive && !takingPhoto) {
                                takingPhoto = true
                                captureID += 1
                            }
                            .accessibilityLabel("拍摄这一餐")
                            .bojiFeedback(.medium, trigger: captureID)
                            Spacer()
                            // 和系统相机一样，右边是翻转位；饮食识别只用后置，这里放「语音 / 文字」的快捷入口。
                            BojiViewfinderGlassButton(symbol: "mic.fill", label: "改用语音描述", size: 56) {
                                switchMealMode(.voice)
                            }
                        }
                        .padding(.horizontal, 26)

                        BojiViewfinderModeDial(
                            modes: [(B183MealCameraMode.photo, "拍照"), (.voice, "语音"), (.text, "文字"), (.manual, "手动")],
                            selection: Binding(get: { .photo }, set: { switchMealMode($0) })
                        )
                        .padding(.top, 14)
                        .padding(.bottom, max(30, geo.safeAreaInsets.bottom + 6))
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                    }
                }
                .background(Color.black.ignoresSafeArea())
                .environment(\.colorScheme, .dark)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ClubCard {
                    Label("手动记录", systemImage: "square.and.pencil").bojiFont(.cardTitle).foregroundStyle(BojiColor.textPrimary)
                    Text("无需照片也能保存，填写下方名称和营养信息即可。").font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button("打开相机") { entryMode = .photo; captureMode = true }
                        Spacer()
                        PhotosPicker(selection: $photoItem, matching: .images) { Label("选择照片", systemImage: "photo") }
                    }.buttonStyle(SecondaryButton()).tint(.primary).disabled(loadingPhoto || isBusy)
                }
            }
        }
    }

    /// BUILD183 #13：取景器底部模式拨盘。语音 = 切过去并马上开始听；文字 = 切过去并弹出键盘；手动 = 手动填写。
    private func switchMealMode(_ mode: B183MealCameraMode) {
        switch mode {
        case .photo:
            return
        case .voice, .text:
            BojiHaptics.selection()
            captureMode = false
            takingPhoto = false
            entryMode = .voice
            if mode == .voice {
                speechPrefix = mealDescription.trimmingCharacters(in: .whitespacesAndNewlines)
                Task { await speech.start() }
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { descriptionFocused = true }
            }
        case .manual:
            BojiHaptics.selection()
            entryMode = .manual
            captureMode = false
            detent = .large
        }
    }

    private var draftFolder: URL? {
        guard let draftOwner else { return nil }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("BojiClub/meal-drafts-user-\(draftOwner)", isDirectory: true)
    }

    private var draftData: Data? {
        try? JSONEncoder().encode(MealEditorDraft(chosenMinute218: chosenMinute218, id: draftID, name: name, category: category, calories: calories, protein: protein, carbs: carbs, fat: fat, components: components, fraction: fraction, jobID: jobID, sourceJobID: sourceJobID, estimateNotes: estimateNotes, photoAttached: photo != nil, createdAt: draftCreatedAt, mealDescription: mealDescription.isEmpty ? nil : mealDescription, textEntry: entryMode == .voice, multipleMeals: multipleMeals, previousRecognitionJobID: previousRecognitionJobID))
    }

    private var draftStem: String { ClubDates.key(date) + "-" + draftID.uuidString.lowercased() }

    private func prepareDraftFolder() throws -> URL {
        guard var folder = draftFolder else { throw AccountError.message("请先登录再填写餐食。") }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
        var values = URLResourceValues(); values.isExcludedFromBackup = true; try folder.setResourceValues(values)
        return folder
    }

    @discardableResult
    private func persistDraft() -> Bool {
        guard draftLoaded, draftReadable, !saved, draftOwner == store.editingAccountID, let data = draftData else { return false }
        guard !mealDescription.isEmpty || !name.isEmpty || photo != nil || !components.isEmpty || jobID != nil || [calories, protein, carbs, fat].contains(where: { $0 > 0 }) || restoredDraft else { return true }
        do {
            let folder = try prepareDraftFolder()
            if legacyDraftFile != nil, let photo { try photo.write(to: folder.appendingPathComponent(draftStem + ".jpg"), options: [.atomic, .completeFileProtection]) }
            var updated = try JSONDecoder().decode(MealEditorDraft.self, from: data); updated.updatedAt = Date()
            try JSONEncoder().encode(updated).write(to: folder.appendingPathComponent(draftStem + ".json"), options: [.atomic, .completeFileProtection])
            if let legacyDraftFile {
                try? FileManager.default.removeItem(at: legacyDraftFile)
                try? FileManager.default.removeItem(at: legacyDraftFile.deletingPathExtension().appendingPathExtension("jpg"))
                self.legacyDraftFile = nil
            }
            return true
        } catch { cameraMessage = "草稿暂未保存，请保留当前页面后重试。"; return false }
    }

    private func persistDraftPhoto() {
        guard draftLoaded, draftReadable, !saved, draftOwner == store.editingAccountID, let photo else { return }
        do { let folder = try prepareDraftFolder(); try photo.write(to: folder.appendingPathComponent(draftStem + ".jpg"), options: [.atomic, .completeFileProtection]) }
        catch { cameraMessage = "草稿照片暂未保存，请保留当前页面后重试。" }
    }

    private func clearDraft() {
        guard draftReadable, let folder = draftFolder else { return }
        for ext in ["json", "jpg"] { try? FileManager.default.removeItem(at: folder.appendingPathComponent(draftStem + "." + ext)) }
        if let legacyDraftFile {
            try? FileManager.default.removeItem(at: legacyDraftFile)
            try? FileManager.default.removeItem(at: legacyDraftFile.deletingPathExtension().appendingPathExtension("jpg"))
        }
    }

    private func restoreDraft() {
        guard !draftLoaded else { return }; draftOwner = store.editingAccountID
        category = requestedCategory ?? MealCategorySuggestion.recommended(for: date, meals: store.log(for: date).meals)
        if let id = initialJobID {
            guard let job = ai.job(id), job.request.kind == "food", !job.consumed, !store.hasAppliedAIJob(id),
                  job.request.date == ClubDates.key(date) else { draftLoaded = true; draftReadable = false; cameraMessage = "这份识别结果已处理或暂未恢复，请返回处理进度重试。"; return }
            do {
                if let folder = draftFolder, FileManager.default.fileExists(atPath: folder.path),
                   let existing = try availableDrafts(in: folder).first(where: { $0.draft.jobID == id || $0.draft.sourceJobID == id }) {
                    _ = restore(existing); captureMode = false; return
                }
            } catch { draftLoaded = true; draftReadable = false; cameraMessage = "原草稿暂不可读，文件已保留。"; return }
            jobID = id; sourceJobID = id; draftID = UUID(uuidString: id) ?? UUID()
            mealDescription = job.request.payload["description"]?.string ?? ""
            photo = job.request.payload["image_base64"]?.string.flatMap { Data(base64Encoded: $0) }
            entryMode = job.request.payload["source"]?.string == "text" ? .voice : .photo
            captureMode = false; draftLoaded = true
            applyResult(); _ = persistDraft()
            return
        }
        if let prefilled {
            guard !store.hasAppliedAIJob(prefilled.sourceID),
                  MealBatchIdentity.parentID(prefilled.sourceID).map({ !store.hasAppliedAIJob($0) && ai.job($0)?.consumed != true }) == true else {
                draftLoaded = true; draftReadable = false; cameraMessage = "这餐已处理，请返回分餐列表。"; return
            }
            do {
                if let folder = draftFolder, FileManager.default.fileExists(atPath: folder.path) {
                    var matches: [MealDraftChoice] = []
                    for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) where file.pathExtension == "json" {
                        let data = try Data(contentsOf: file)
                        do {
                            let draft = try JSONDecoder().decode(MealEditorDraft.self, from: data)
                            if draft.sourceJobID == prefilled.sourceID { matches.append(MealDraftChoice(draft: draft, file: file)) }
                        } catch is DecodingError {
                            cameraMessage = "有一份旧草稿格式损坏，原文件已保留；其他餐食仍可继续核对。"
                        }
                    }
                    if let choice = matches.max(by: { ($0.draft.updatedAt ?? $0.draft.createdAt ?? .distantPast) < ($1.draft.updatedAt ?? $1.draft.createdAt ?? .distantPast) }) {
                        if let restoredDate = ClubDates.date(fromKey: String(choice.file.lastPathComponent.prefix(10))) { date = restoredDate }
                        if !restore(choice) { draftLoaded = true; draftReadable = false }; return
                    }
                }
                let item = prefilled.item
                name = item.name; category = item.category; calories = item.calories; protein = item.protein
                carbs = item.carbs; fat = item.fat; components = item.components; estimateNotes = item.notes
                sourceJobID = prefilled.sourceID; entryMode = .manual; captureMode = false
                draftLoaded = true; persistDraft(); return
            } catch { draftLoaded = true; draftReadable = false; cameraMessage = "分餐草稿暂时无法读取，文件已保留，请解锁手机后重试。"; return }
        }
        guard let folder = draftFolder, FileManager.default.fileExists(atPath: folder.path) else { draftLoaded = true; return }
        do {
            for id in MealDraftLibrary.abandonedJobIDs(in: folder) { ai.markConsumed(id) }
            // 不再「打开即自动恢复」、也不再「打开即弹『记录草稿 / 新建』选择页」。
            // 打开编辑器就是一餐新的空白记录；想接着上次没填完的，用显式的「查看其他餐食草稿」入口。
            // 旧逻辑在「同餐别恰好只有一份草稿」时会静默把它塞进来，两套流程互相打架，
            // 用户看到的就是「点了拍一餐却卡在识别页 / 莫名其妙进入草稿页」。
            draftChoices = try availableDrafts(in: folder)
            draftLoaded = true
        } catch {
            // 新建一餐拥有独立 draftID，不会覆盖历史草稿文件；旧草稿列表短暂不可读时不再置 draftReadable = false 连坐整页无法保存。
            draftChoices = []
            draftReadable = true
            draftLoaded = true
        }
    }

    private func availableDrafts(in folder: URL) throws -> [MealDraftChoice] {
        try MealDraftLibrary.choices(in: folder, dateKey: ClubDates.key(date), category: category).filter { choice in
            !store.log(for: date).meals.contains(where: { $0.id == choice.draft.id }) &&
            ![choice.draft.jobID, choice.draft.sourceJobID].compactMap({ $0 }).contains(where: store.hasAppliedAIJob) &&
            choice.draft.sourceJobID.flatMap(MealBatchIdentity.parentID) == nil
        }
    }

    private func loadDraftChoices() {
        guard let folder = draftFolder, draftOwner == store.editingAccountID else { return }
        do { draftChoices = try availableDrafts(in: folder) } catch { cameraMessage = "草稿读取失败，原文件已保留。" }
    }

    private func startNewDraft() {
        speech.stop(); mealDescription = ""; multipleMeals = false
        draftLoaded = false
        draftID = UUID(); draftCreatedAt = Date(); chosenMinute218 = nil; name = ""; photo = nil; photoItem = nil
        calories = 0; protein = 0; carbs = 0; fat = 0; components = []; fraction = 1
        jobID = nil; sourceJobID = nil; previousRecognitionJobID = nil; estimateNotes = []; restoredDraft = false; legacyDraftFile = nil
        category = requestedCategory ?? MealCategorySuggestion.recommended(for: date, meals: store.log(for: date).meals)
        draftReadable = true; draftLoaded = true
    }

    private func deleteDraft(_ choice: MealDraftChoice) {
        guard let folder = draftFolder, draftOwner == store.editingAccountID else { return }
        do {
            try MealDraftLibrary.remove(choice, in: folder)
            for id in MealDraftLibrary.abandonedJobIDs(in: folder) { ai.markConsumed(id) }
            if choice.draft.id == draftID { startNewDraft() }
            loadDraftChoices()
        } catch { cameraMessage = "草稿未能删除，请解锁手机后重试。" }
    }

    private func restore(_ choice: MealDraftChoice) -> Bool {
        guard draftOwner == store.editingAccountID else { return false }
        do {
            let draft = choice.draft
            let photoFile = choice.file.deletingPathExtension().appendingPathExtension("jpg")
            let restoredPhoto: Data? = draft.photoAttached != false && FileManager.default.fileExists(atPath: photoFile.path) ? try Data(contentsOf: photoFile) : nil
            draftLoaded = false; legacyDraftFile = nil; photo = restoredPhoto
            chosenMinute218 = draft.chosenMinute218
            draftCreatedAt = draft.createdAt ?? draft.updatedAt ?? Date()
            draftID = draft.id; name = draft.name; category = draft.category; calories = draft.calories; protein = draft.protein; carbs = draft.carbs; fat = draft.fat
            restoredDraft = true
            showRestoredHint = true
            components = draft.components; fraction = draft.fraction; jobID = draft.jobID; sourceJobID = draft.sourceJobID; estimateNotes = draft.estimateNotes
            mealDescription = draft.mealDescription ?? ""
            previousRecognitionJobID = draft.previousRecognitionJobID
            multipleMeals = draft.multipleMeals ?? (ai.job(draft.jobID)?.request.payload["mode"]?.string == "multiple")
            entryMode = draft.textEntry == true ? .voice : restoredPhoto != nil ? .photo : .manual
            captureMode = entryMode == .photo
            if choice.file.deletingPathExtension().lastPathComponent != draftStem { legacyDraftFile = choice.file }
            draftReadable = true; draftLoaded = true; persistDraft(); applyResult(); return true
        } catch { cameraMessage = "原草稿暂时无法读取，文件已保留。请解锁手机后重试。"; return false }
    }

    private var mealInputProblem: String? {
        EntryValidation.meal(
            name: name,
            nutrition: [total(\.calories, fallback: calories), total(\.protein, fallback: protein), total(\.carbs, fallback: carbs), total(\.fat, fallback: fat)],
            componentsValid: portionInputsValid && components.allSatisfy(\.valid)
        )
    }

    private var bottomActionReason: String? {
        if prefilled?.invalidOriginalDate != nil, !repairedDateConfirmed { return "请先确认这餐的实际日期。" }
        if saved { return "这餐已经保存，请在饮食记录中查看或修改。" }
        if !draftLoaded { return "正在准备餐食草稿…" }
        if draftOwner == nil || draftOwner != store.editingAccountID { return "请在当前登录账号重新打开这餐。" }
        if !draftReadable { return "草稿暂时无法读取，原内容已保留；请解锁手机后重新打开。" }
        if ClubDates.isFuture(date) { return "未来日期不能记录饮食，请选择今天或过去的日期。" }
        if loadingPhoto { return "正在读取照片，完成后可以继续。" }
        if speech.isFinishing { return "正在整理识别文字，请稍候…" }
        if speech.isPreparing { return "正在准备语音输入…" }
        if speech.isRecording { return "请先结束录音，再核对并保存。" }
        if isBusy { return "AI 正在分析这餐的营养结构，请稍候…" }
        if isPlaceholderName { return "这张照片还没识别出食物，稍等一下或重拍；识别不出来也可以直接手填名称。" }
        if entryMode == .voice && multipleMeals {
            return canUseBottomAction ? nil : "请先识别这段多餐描述，再核对保存。"
        }
        if ai.job(jobID)?.result?.kind == "meal_batch" { return "这次包含多餐，进入核对页可一键全部保存。" }
        if let issue = mealInputProblem { return issue }
        if !canSave { return "请先输入餐食名称或完成识别后再保存。" }
        return nil
    }

    private var canSave: Bool {
        (prefilled?.invalidOriginalDate == nil || repairedDateConfirmed) && ai.job(jobID)?.result?.kind != "meal_batch" && !(entryMode == .voice && multipleMeals) && prefilled.map({ !store.hasAppliedAIJob($0.sourceID) }) != false &&
        sourceJobID.flatMap(MealBatchIdentity.parentID).map({ !store.hasAppliedAIJob($0) && ai.job($0)?.consumed != true }) != false &&
        !ClubDates.isFuture(date) && draftLoaded && draftReadable && !isPlaceholderName && draftOwner != nil && draftOwner == store.editingAccountID && mealInputProblem == nil &&
        (entryMode != .voice || mealDescription.isEmpty || sourceJobID != nil || name == String(mealDescription.trimmingCharacters(in: .whitespacesAndNewlines).prefix(100))) &&
        !saved
    }

    /// 只要任务没到终态就算「忙」：排队中（waiting_connection / waiting_service）同样算忙。
    ///
    /// 旧实现写成 `!isTerminal && !isWaiting`，把排队中的任务当成「不忙」，
    /// 于是「还没分析出来」的时候保存键是可以按下的——这正是用户报的体验问题。
    private var isBusy: Bool {
        guard let job = ai.job(jobID) else { return false }
        return !job.isTerminal
    }

    /// 拍照后、识别结果回来之前，餐名先占位成「识别中…」。
    /// 占位文案不是真实食物名，绝不能当成可保存的餐名：
    /// 识别一旦失败/超时，`jobID` 会被清空、`isBusy` 变 false，
    /// 旧实现就会让保存键亮起来，存下一条名叫「识别中…」的记录。
    private var isPlaceholderName: Bool {
        name.trimmingCharacters(in: .whitespacesAndNewlines) == "识别中…"
    }

    /// 识别没能给出结果时把占位清空，让用户直接手填，而不是卡在占位文案上。
    private func clearPlaceholderName() {
        guard isPlaceholderName else { return }
        name = ""
        estimateNotes = []
    }

    private var hasNutritionValues: Bool {
        let hasPositive = [total(\.calories, fallback: calories), total(\.protein, fallback: protein), total(\.carbs, fallback: carbs), total(\.fat, fallback: fat)].contains { $0 > 0 }
        if !components.isEmpty {
            if components.allSatisfy({ ($0.uncertaintyFlags ?? []).contains("nutrition_unknown") }) { return false }
            // AI 或用户明确拆出的 0 卡饮品（如无糖可乐/纯茶/黑咖啡）属于已知 0 热量，不应误标营养未知。
            return true
        }
        if hasPositive { return true }
        return sourceJobID != nil
    }

    /// 彻底断开当前这一餐的识别：作废在飞任务并清空所有 job 引用。
    ///
    /// `markConsumed` 会把非终态的食物任务置成 `discarded` 并取消 worker，配合 `applyResult`
    /// 的 `!job.consumed` 守卫，作废之后旧结果不可能再回填——「清除」才真的清得掉。
    private func abortRecognition() {
        if let jobID { ai.markConsumed(jobID) }
        jobID = nil
        sourceJobID = nil
        previousRecognitionJobID = nil
        estimateNotes = []
        loadingPhoto = false
        clearPlaceholderName()
    }

    // 修复问题 18：将食物识别上传图片尺寸优化为 640px@0.65，大幅降低上传体积与视觉模型编码耗时
    private func setPhoto(_ image: UIImage) {
        let shouldRecognize = entryMode != .manual
        speech.stop()
        // 这四条守卫原来一律静默 return：快门按下去、照片却凭空消失，用户只会觉得「拍照没反应」。
        // 现在只有真的不能接收照片时才拦，并且明确告诉原因。
        guard draftLoaded else { cameraMessage = "这餐还在准备中，请稍等一秒再拍。"; return }
        guard draftOwner != nil, draftOwner == store.editingAccountID else { cameraMessage = "请在当前登录账号重新打开这餐再拍照。"; return }
        guard !isBusy else { cameraMessage = "这一餐正在识别中，请等结果出来再重拍。"; return }
        // 缩放与 JPEG 编码离开主线程：12MP 原图在主线程上走 UIGraphicsImageRenderer + jpegData
        // 会堵住 UI 一二百毫秒，这是「按快门后界面僵一下、滑动掉帧」的来源之一。
        Task { @MainActor in
            let stamp215 = Date()
            let data = await Task.detached(priority: .userInitiated) { MealEditorView.encodePhoto(image) }.value
            Timing215.log("photo-encode", stamp215, bytes: data?.count ?? 0)
            guard !Task.isCancelled, draftLoaded, draftOwner == store.editingAccountID else { return }
            applyEncodedPhoto(data, shouldRecognize: shouldRecognize)
        }
    }

    /// BUILD179 #16：640px@0.65 太糊，看图模型认不清配菜和做法（识别不准的来源之一）。
    /// 改为最长边 1024px、0.78 质量：体积约 120–200KB，上传多花不到 0.3 秒，换来明显更准的识别。
    nonisolated static func encodePhoto(_ image: UIImage) -> Data? {
        let scale = min(1, 1024 / max(image.size.width, image.size.height))
        let size = CGSize(width: max(1, image.size.width * scale), height: max(1, image.size.height * scale))
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }.jpegData(compressionQuality: 0.78)
    }

    private func applyEncodedPhoto(_ data: Data?, shouldRecognize: Bool) {
        let hadEstimate = sourceJobID != nil || components.contains { ["visible", "assumed"].contains($0.basis) }
        if let jobID { ai.markConsumed(jobID) }
        photo = data
        if data != nil { detent = .large }
        jobID = nil; sourceJobID = nil
        let canRecognize = shouldRecognize && ai.routingConsentGranted
        if hadEstimate {
            name = canRecognize ? "识别中…" : ""
            calories = 0; protein = 0; carbs = 0; fat = 0; components = []; fraction = 1
        } else if name.isEmpty, canRecognize {
            name = "识别中…"
        }
        // BUILD179 #16：换照片时旧的点评必须一起清掉，否则新菜名下面会挂着上一张照片的点评。
        estimateNotes = []
        hydrationTouched = false
        customHydrationML = nil
        if persistDraft() {
            if shouldRecognize { identify() }
        } else {
            clearPlaceholderName()
        }
    }

    private func identify(forceNew: Bool = false) {
        guard let photo else { return }
        guard ai.routingConsentGranted else { featureAuthorization = .cloudAI; return }
        let context = name == "识别中…" ? "" : name
        do {
            let submitted = try ai.submit(AIInput(kind: "food", date: ClubDates.key(date), payload: ["image_base64": .string(photo.base64EncodedString()), "context": .string(context), "draft_id": .string(draftID.uuidString.lowercased())]), forceNew: forceNew)
            if forceNew, let previous = jobID, previous != submitted { ai.markConsumed(previous) }
            jobID = submitted
            if ai.job(jobID)?.consumed == true { cameraMessage = "这张照片已记录，可在饮食历史中修改原记录。" }
            applyResult()
        } catch { cameraMessage = AppErrorText.message(error) }
    }

    private func applyResult() {
        if let jobID, !store.hasAppliedAIJob(jobID), ai.job(jobID)?.consumed != true,
           ai.job(jobID)?.result?.kind == "meal_batch" {
            if !(ai.job(jobID)?.result?.meals?.isEmpty ?? true), finishReplacingRecognition(jobID) { showBatchReview = true }
            return
        }
        guard !saved, let jobID, let job = ai.job(jobID), sourceJobID != job.id, !job.consumed, !store.hasAppliedAIJob(job.id),
              job.status == "succeeded", let result = job.result, result.is_food == true else { return }
        guard finishReplacingRecognition(job.id) else { return }
        Timing215.log("food-to-view", job.created)
        name = result.name ?? "餐食"; calories = result.calories ?? 0; protein = result.protein ?? 0
        carbs = result.carbs ?? 0; fat = result.fat ?? 0; components = result.components ?? []; fraction = 1
        sourceJobID = job.id; estimateNotes = result.notes
        descriptionFocused = false
        withAnimation(.snappy) { detent = .large }
        recognitionFeedback &+= 1
        ClubAccessibility.announce("识别完成，请核对食物名称、份量和营养数据。")
    }

    private func save(unknownNutrition: Bool = false, acceptingExistingEstimate: Bool = false) {
        guard canSave, !saved, !isBusy, !loadingPhoto, !speech.isRecording, !speech.isPreparing else {
            if !saved, let reason = bottomActionReason {
                BojiToastCenter.shared.show(reason, kind: .info)
            }
            return
        }
        if estimateIsStale && !acceptingExistingEstimate { confirmExistingEstimate = true; return }
        var notes = estimateNotes
        if estimateIsStale { notes.append("描述修改后保留了此前估算，已由用户核对；营养仍为估算。") }
        let finalName = (name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || name == "识别中…") ? "餐食" : name.trimmingCharacters(in: .whitespacesAndNewlines)
        let actual = chosenMinute218.flatMap { DietClock218.time($0, on: date) }
        if let minute = chosenMinute218 {
            guard let actual, actual <= Date(), DietClock218.minute(actual) == minute else {
                cameraMessage = "请检查用餐时间，不能填写将来或不存在的时刻。"; return
            }
        }
        let meal = Meal(
            id: draftID,
            name: finalName,
            category: category,
            calories: total(\.calories, fallback: calories),
            protein: total(\.protein, fallback: protein),
            carbs: total(\.carbs, fallback: carbs),
            fat: total(\.fat, fallback: fat),
            sourceAIJobID: sourceJobID,
            estimated: sourceJobID == nil ? nil : true,
            estimateNotes: notes.isEmpty ? nil : notes,
            components: components.isEmpty ? nil : components,
            consumedFraction: (components.isEmpty && fraction == 1) ? nil : fraction,
            nutritionKnown: unknownNutrition ? false : true,
            loggedAt: Date(), eatenAt218: actual, eatenMinute218: chosenMinute218
        )
        let handled = Array(Set([jobID, ai.job(jobID)?.id, sourceJobID, previousRecognitionJobID].compactMap { $0 }))
        if store.addMeal(meal, photo: photo, on: date, handledAIJobIDs: handled) {
            saved = true
            // 成功震动只在这一行之后：写入真的成功了才响，失败路径（store.takeMessage）不响。
            BojiHaptics.success()
            for id in handled { ai.markConsumed(id) }
            clearDraft()
            let savedID = meal.sourceAIJobID.map { BojiStableID.uuid(for: "meal/\($0)") } ?? meal.id
            var linkedWaterML: Int? = nil
            if includeHydration, let est = currentHydrationEstimate {
                let ml = max(10, min(5000, customHydrationML ?? est.effectiveML))
                if store.recordLinkedMealWater219(mealID: savedID, ml: ml, label: est.sourceLabel, time: actual ?? Date(), on: date) {
                    linkedWaterML = ml
                }
            }
            let savedDate = date
            let savedStore = store
            let kcal = Int(meal.calories.rounded())
            let baseDetail = kcal > 0 ? "\(kcal) 千卡  点这餐可再编辑" : "点这餐可再编辑"
            let finalDetail = linkedWaterML.map { "\(kcal > 0 ? "\(kcal) 千卡  " : "")已计饮水 +\($0) ml" } ?? baseDetail
            BojiToastCenter.shared.show("已记录  \(finalName)",
                                        detail: finalDetail,
                                        kind: .record, duration: 6, actionTitle: "撤销") {
                savedStore.removeMeal(savedID, on: savedDate)
            }
            onSaved?(); dismiss()
        } else {
            let reason = store.takeMessage(fallback: "保存失败，请重试。")
            cameraMessage = reason
            BojiToastCenter.shared.show("保存未完成", detail: reason, kind: .info, duration: 4)
        }
    }

    private func saveWaterOnly(_ est: MealBeverageHydration219.Estimate) {
        guard !saved, !isBusy else { return }
        let actual = chosenMinute218.flatMap { DietClock218.time($0, on: date) }
        if let minute = chosenMinute218 {
            guard let actual, actual <= Date(), DietClock218.minute(actual) == minute else {
                cameraMessage = "请检查记录时间，不能填写将来或不存在的时刻。"; return
            }
        }
        let ml = max(10, min(5000, customHydrationML ?? est.effectiveML))
        let previousTotal = store.log(for: date).diet218?.total ?? 0
        let goal = DietSchedule218(store.state.days).plan(date).goal
        guard let entry = store.recordPureWaterFromRecognition219(ml: ml, label: est.sourceLabel, time: actual ?? Date(), on: date) else {
            let reason = store.takeMessage(fallback: "饮水未保存，请重试。")
            cameraMessage = reason
            BojiToastCenter.shared.show("保存未完成", detail: reason, kind: .info, duration: 4)
            return
        }
        saved = true
        let handled = Array(Set([jobID, ai.job(jobID)?.id, sourceJobID, previousRecognitionJobID].compactMap { $0 }))
        for id in handled { ai.markConsumed(id) }
        clearDraft()
        let newTotal = store.log(for: date).diet218?.total ?? (previousTotal + ml)
        BojiHaptics.waterDrop(reachedGoal: goal > 0 && previousTotal < goal && newTotal >= goal)
        let savedDate = date
        let savedStore = store
        let owner = store.editingAccountID
        BojiToastCenter.shared.show("已记入饮水 +\(ml) ml", detail: est.sourceLabel, kind: .record, duration: 6, actionTitle: "撤销") {
            guard let owner else { return }
            var removed = entry
            removed.deleted = true
            _ = savedStore.recordWater218(removed, on: savedDate, owner: owner, replacing: entry)
        }
        onSaved?(); dismiss()
    }

    private func valueRow(_ title: String, value: Binding<Double>, unit: String) -> some View {
        HStack {
            Text(title); Spacer()
            TextField("0", value: value, format: .number.precision(.fractionLength(0...1)))
                .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(minWidth: 80, maxWidth: 150)
                .accessibilityLabel("\(title)，\(unit == "kcal" ? "千卡" : "克")")
            Text(unit).foregroundStyle(.secondary)
        }
    }
}


// MARK: - BUILD183 #14：语音 / 文字记餐的词块与声波

/// 把一段描述按标点和「和 / 还有 / 加」切成食物词块；遇到「早上 / 中午 / 晚上 / 加餐」开新的一段并打上餐别标签。
/// 只是本机的即时视觉反馈（真正的拆分和估算仍由识别负责）。
enum B183MealChunks {
    struct Chunk: Identifiable, Hashable {
        let id: Int
        let text: String
        /// 早 / 午 / 晚 / 加（这一段第一块才有）。
        let meal: String?
    }

    private static let mealMarkers: [(String, [String])] = [
        ("早", ["早上", "早晨", "早餐", "早饭", "今早", "上午"]),
        ("午", ["中午", "午餐", "午饭", "午间"]),
        ("晚", ["晚上", "晚餐", "晚饭", "傍晚", "今晚"]),
        ("加", ["加餐", "夜宵", "宵夜", "下午茶", "零食"])
    ]
    private static let fillers = ["吃了", "喝了", "吃", "喝", "了", "一共", "大概", "然后", "我"]

    static func split(_ text: String) -> [Chunk] {
        var chunks: [Chunk] = []
        var pendingMeal: String?
        let separators = CharacterSet(charactersIn: "，,。.、；;！!？?\n")
        var pieces: [String] = []
        for raw in text.components(separatedBy: separators) {
            var parts = [raw]
            for joiner in ["和", "还有", "以及", "加上", "配"] {
                parts = parts.flatMap { $0.components(separatedBy: joiner) }
            }
            pieces.append(contentsOf: parts)
        }
        for piece in pieces {
            var item = piece.trimmingCharacters(in: .whitespaces)
            for (tag, words) in mealMarkers {
                for word in words where item.hasPrefix(word) || item.contains(word) {
                    pendingMeal = tag
                    item = item.replacingOccurrences(of: word, with: "")
                }
            }
            for filler in fillers where item.hasPrefix(filler) {
                item = String(item.dropFirst(filler.count))
            }
            item = item.trimmingCharacters(in: .whitespaces)
            guard item.count >= 1, item.count <= 24 else { continue }
            chunks.append(Chunk(id: chunks.count, text: item, meal: pendingMeal))
            pendingMeal = nil
        }
        return Array(chunks.prefix(24))
    }
}

/// 简单的流式换行布局（词块用）。
struct B183FlowLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? 320
        var x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth { x = 0; y += lineHeight + lineSpacing; lineHeight = 0 }
            x += size.width + spacing
            widest = max(widest, x - spacing)
            lineHeight = max(lineHeight, size.height)
        }
        return CGSize(width: min(maxWidth, widest), height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, lineHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX { x = bounds.minX; y += lineHeight + lineSpacing; lineHeight = 0 }
            view.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}

struct B183MealChunkFlow: View {
    let chunks: [B183MealChunks.Chunk]

    var body: some View {
        B183FlowLayout(spacing: 6, lineSpacing: 8) {
            ForEach(chunks) { chunk in
                HStack(spacing: 5) {
                    if let meal = chunk.meal {
                        Text(meal)
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(BojiColor.invertedInk)
                            .frame(width: 18, height: 18)
                            .background(BojiColor.inkPrimary, in: Circle())
                    }
                    Text(chunk.text)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(BojiColor.textPrimary)
                        .lineLimit(1)
                }
                .padding(.leading, chunk.meal == nil ? 10 : 4)
                .padding(.trailing, 10)
                .frame(height: 28)
                .background(BojiColor.subtleSurface, in: Capsule())
            }
        }
        .animation(.snappy(duration: 0.2), value: chunks)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("识别出：" + chunks.map(\.text).joined(separator: "，"))
    }
}

/// 录音时一条随音量起伏的实时声波（30fps；减弱动态效果时只显示静态的一条）。
struct B183LiveWaveform: View {
    let level: Float
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion || scenePhase != .active)) { context in
            Canvas { ctx, size in
                let t = context.date.timeIntervalSinceReferenceDate
                let amp = size.height * 0.42 * CGFloat(max(0.08, min(1, level)))
                var path = Path()
                let steps = Int(size.width / 3)
                for i in 0...steps {
                    let x = CGFloat(i) / CGFloat(steps) * size.width
                    let p = Double(i) / Double(steps)
                    // 两端收窄的包络，中间最高。
                    let envelope: Double = sin(p * .pi)
                    let primaryWave: Double = sin(p * 18.0 + t * 6.0) * 0.6
                    let secondaryWave: Double = sin(p * 7.0 - t * 4.0) * 0.4
                    let waveOffset: CGFloat = CGFloat(primaryWave + secondaryWave) * amp * CGFloat(envelope)
                    let y: CGFloat = size.height * 0.5 + waveOffset
                    if i == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
                }
                ctx.stroke(path, with: .color(.red.opacity(0.85)), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
        }
        .accessibilityHidden(true)
    }
}

/// BUILD187 #3：改名重算前的数值，3 秒内可以一键回到这里。
struct MealRenameUndo: Equatable {
    let id = UUID()
    let name: String
    let components: [FoodComponent]
    let calories: Double
    let protein: Double
    let carbs: Double
    let fat: Double
    let fraction: Double
    let notes: [String]

    static func == (lhs: MealRenameUndo, rhs: MealRenameUndo) -> Bool { lhs.id == rhs.id }
}

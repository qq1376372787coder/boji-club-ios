import SwiftUI

/// BUILD178f #6：「体格资料与健身目标」重做。
/// 原来一页铺满尺子、按钮和说明，密密麻麻；现在按「身体 / 目标 / 训练习惯 / 特殊情况」分组成一行一项，
/// 每行写清「这项用在哪里」，点开再单独编辑；改动先暂存，底部出现保存条，并预览保存后的每日热量。
/// 同时承载记录→身体「完整身体档案」与我的「体格资料与健身目标」。
struct BojiProfileAndGoalsView: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var account: AccountService

    @State private var draft = MemberProfile()
    @State private var saved = MemberProfile()
    @State private var loaded = false
    @State private var editing: BojiProfileField?
    @State private var showDietTargetModal = false
    @State private var saving = false
    @State private var errorMessage: String?

    private var hasChanges: Bool { loaded && draft != saved }
    private var measuredWeight: Double? { store.effectiveWeightKilograms(for: Date()) }

    /// 热量估算按「最近实测体重」算，和保存时 AppStore.saveProfile 的口径一致。
    private func estimateProfile(_ p: MemberProfile) -> MemberProfile {
        var copy = p
        if let measuredWeight { copy.weight = measuredWeight }
        return copy
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                heroCard
                fieldSection("身体数据", [.gender, .age, .height, .weight, .bodyFat])
                fieldSection("目标", [.goal, .targetWeight])
                fieldSection("训练习惯", [.experience, .venue, .trainingDays, .sessionMinutes, .dailyActivity])
                fieldSection("特殊情况（选填）", [.nutritionContext, .limitations])
                nutritionCard
                Text("只用来算目标和写报告，不对外展示")
                    .font(.caption)
                    .foregroundStyle(BojiColor.textTertiary)
                    .padding(.horizontal, 4)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        .background(Color.appBackground.ignoresSafeArea())
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if hasChanges || errorMessage != nil { saveBar.transition(.move(edge: .bottom).combined(with: .opacity)) }
        }
        .animation(.bojiFluid, value: hasChanges)
        .navigationTitle("体格资料与目标")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: load)
        .sheet(item: $editing) { field in
            BojiProfileFieldEditor(field: field, profile: $draft, measuredWeight: measuredWeight) { kg in
                store.saveBodyWeight(kg, on: Date())
            }
            .presentationDetents(field.prefersLargeSheet ? [.large] : [.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showDietTargetModal) {
            BojiDietTargetModal(profile: estimateProfile(draft))
        }
    }

    // MARK: 顶部概览

    // BUILD179 #4：顶部概览去掉四个灰色小方块，改成「目标 + 完整度圆环 + 三个大数字」，留白更多。
    private var heroCard: some View {
        let bmi = BodyProfileAssessment.bmi(estimateProfile(draft))
        // 体脂率是选填，不计入完整度（不知道体脂的人也能 100%）。
        let counted = BojiProfileField.allCases.filter { $0 != .bodyFat }
        let filled = counted.filter { !$0.isMissing(in: draft) }.count
        let total = counted.count
        let fraction = Double(filled) / Double(max(1, total))
        return VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 16) {
                ZStack {
                    Circle().stroke(BojiColor.textTertiary.opacity(0.18), lineWidth: 4)
                    Circle()
                        .trim(from: 0, to: fraction)
                        .stroke(filled < total ? Color.orange : BojiColor.emerald, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    ClubAvatarView(profile: draft, size: 52)
                }
                .frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text("当前目标")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(BojiColor.textTertiary)
                    Text(draft.normalizedGoal)
                        .font(.system(size: 28, weight: .bold))
                        .foregroundStyle(BojiColor.textPrimary)
                    Text(filled < total ? "资料完成 \(filled)/\(total)，补全后热量和计划更准" : "资料已全部填写")
                        .font(.caption)
                        .foregroundStyle(BojiColor.textSecondary)
                }
                Spacer(minLength: 0)
            }
            HStack(alignment: .top, spacing: 0) {
                heroStat("BMI", bmi.map { $0.formatted(.number.precision(.fractionLength(1))) } ?? "—", bmiLabel(bmi))
                heroDivider
                heroStat("体重", measuredWeight.map { $0.formatted(.number.precision(.fractionLength(0...1))) } ?? "—", "kg")
                heroDivider
                heroStat("目标体重", draft.targetWeightKg.map { $0.formatted(.number.precision(.fractionLength(0...1))) } ?? "未设", targetGapText)
                heroDivider
                heroStat("每周", "\(draft.effectiveTrainingDays.count)", "练")
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .clubGlassEffect(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var heroDivider: some View {
        Rectangle().fill(BojiColor.divider).frame(width: 1, height: 40).padding(.horizontal, 4)
    }

    private func heroStat(_ title: String, _ value: String, _ unit: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption2.weight(.medium)).foregroundStyle(BojiColor.textTertiary)
            Text(value).font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit()).foregroundStyle(BojiColor.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.6)
            Text(unit).font(.caption2.weight(.medium)).foregroundStyle(BojiColor.textSecondary).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func bmiLabel(_ bmi: Double?) -> String {
        guard let bmi else { return "需身高体重" }
        switch bmi {
        case ..<18.5: return "偏轻"
        case ..<24: return "正常"
        case ..<28: return "超重"
        default: return "肥胖"
        }
    }

    private var targetGapText: String {
        guard let t = draft.targetWeightKg, let w = measuredWeight else { return "kg" }
        let gap = t - w
        if abs(gap) < 0.25 { return "已达成" }
        return (gap > 0 ? "还需 +" : "还需 ") + gap.formatted(.number.precision(.fractionLength(1))) + " kg"
    }

    // MARK: 分组列表

    // BUILD179 #4：原来每一项都是「图标 + 标题 + 一行『用于：…』小字 + 值」的长条，一页十四行、十四个图标，非常挤。
    // 现在改成两列数据卡：只留「名称 + 大号数值」，图标和「用在哪里」挪进点开后的编辑页。
    // 长文本项（训练日、场地、伤病）占满一行。
    private func fieldSection(_ title: String, _ fields: [BojiProfileField]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(BojiColor.textPrimary)
                .padding(.horizontal, 4)
            let wide = fields.filter(\.prefersWideTile)
            let compact = fields.filter { !$0.prefersWideTile }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(compact) { field in fieldTileButton(field) }
            }
            ForEach(wide) { field in fieldTileButton(field) }
        }
    }

    private func fieldTileButton(_ field: BojiProfileField) -> some View {
        Button {
            BojiHaptics.tick()
            editing = field
        } label: {
            fieldRow(field)
        }
        .buttonStyle(BojiPressableButtonStyle(scale: 0.97))
    }

    private func fieldRow(_ field: BojiProfileField) -> some View {
        let missing = field.isMissing(in: draft) && field != .bodyFat
        let changed = field.value(in: draft, measuredWeight: measuredWeight) != field.value(in: saved, measuredWeight: measuredWeight)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(field.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(BojiColor.textSecondary)
                if changed {
                    Circle().fill(BojiColor.actionBlue).frame(width: 6, height: 6)
                        .accessibilityLabel("未保存")
                }
                Spacer(minLength: 0)
            }
            if missing {
                Text("去填写")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.orange)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(Color.orange.opacity(0.12), in: Capsule())
            } else {
                Text(field.value(in: draft, measuredWeight: measuredWeight))
                    .font(.system(size: field.prefersWideTile ? 17 : 21, weight: .semibold, design: field.prefersWideTile ? .default : .rounded))
                    .foregroundStyle(BojiColor.textPrimary)
                    .lineLimit(field.prefersWideTile ? 2 : 1)
                    .minimumScaleFactor(0.6)
                    .multilineTextAlignment(.leading)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, minHeight: 80, alignment: .topLeading)
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityHint("用于：" + field.usage)
    }

    // MARK: 每日饮食目标

    private var nutritionCard: some View {
        let custom = store.state.nutritionTarget?.isCustomOverride == true
        let current = store.reportNutritionTarget(on: Date()) ?? NutritionTarget.estimate(estimateProfile(saved))
        let preview = custom ? current : NutritionTarget.estimate(estimateProfile(draft))
        let delta = Int(preview.targetCaloriesMid.rounded()) - Int(current.targetCaloriesMid.rounded())
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("每日饮食目标").font(.subheadline.weight(.bold))
                    Text(custom ? "你手动设定了目标，改资料不会自动覆盖" : (draft.bodyFatPercent != nil ? "按体脂率用 Katch-McArdle 公式推算" : "按 Mifflin-St Jeor 公式推算"))
                        .font(.caption)
                        .foregroundStyle(BojiColor.textSecondary)
                }
                Spacer()
                Button("怎么算的") { showDietTargetModal = true }
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(BojiColor.subtleSurface, in: Capsule())
                    .buttonStyle(.bojiTap)
            }
            HStack(spacing: 8) {
                BojiBentoMetricCell(title: "日热量", value: "\(Int(preview.targetCaloriesMid.rounded()))", unit: "kcal")
                BojiBentoMetricCell(title: "蛋白", value: "\(Int(preview.targetProteinGrams.rounded()))", unit: "g")
                BojiBentoMetricCell(title: "碳水", value: "\(Int(preview.targetCarbsGrams.rounded()))", unit: "g")
                BojiBentoMetricCell(title: "脂肪", value: "\(Int(preview.targetFatGrams.rounded()))", unit: "g")
            }
            if hasChanges && !custom && delta != 0 {
                Label("保存后每日热量 \(delta > 0 ? "+" : "")\(delta) kcal", systemImage: "arrow.triangle.2.circlepath")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(BojiColor.actionBlue)
            }
        }
        .padding(16)
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: 保存

    private var saveBar: some View {
        VStack(spacing: 6) {
            if let errorMessage {
                BojiInlineFieldError(text: errorMessage)
            }
            HStack(spacing: 10) {
                Button("撤销") {
                    BojiHaptics.tick()
                    withAnimation(.bojiFluid) { draft = saved; errorMessage = nil }
                }
                .font(.subheadline.weight(.semibold))
                .frame(minWidth: 72, minHeight: 48)
                .background(BojiColor.subtleSurface, in: Capsule())
                .buttonStyle(.bojiTap)
                Button { save() } label: {
                    Text(saving ? "正在保存…" : "保存 \(changedCount) 项改动")
                        .font(.subheadline.weight(.bold))
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .foregroundStyle(BojiColor.invertedInk)
                        .bojiProminentGlass(in: Capsule(), interactive: true)
                }
                .buttonStyle(.bojiTap)
                .disabled(saving || !hasChanges)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(.bar)
    }

    private var changedCount: Int {
        BojiProfileField.allCases.filter { $0.value(in: draft, measuredWeight: measuredWeight) != $0.value(in: saved, measuredWeight: measuredWeight) }.count
    }

    private func load() {
        guard !loaded else { return }
        var current = store.state.profile
        if let w = measuredWeight { current.weight = w }
        current.goal = current.normalizedGoal
        current.experience = current.normalizedExperience
        draft = current
        saved = current
        loaded = true
    }

    private func save() {
        var next = draft
        next.trainingDays = next.effectiveTrainingDays
        next.daysPerWeek = next.effectiveTrainingDays.count
        if let days = next.homeTrainingDays { next.homeTrainingDays = days.filter { next.effectiveTrainingDays.contains($0) } }
        guard store.saveProfile(next) else {
            BojiHaptics.warning()
            errorMessage = store.takeMessage(fallback: "保存失败，请检查数值范围。")
            return
        }
        errorMessage = nil
        saving = true
        BojiHaptics.latch()
        draft = store.state.profile
        saved = store.state.profile
        Task {
            defer { saving = false }
            try? await account.saveOnboarding(profile: next, planMode: account.user?.planMode ?? "generate_plan")
            BojiToastCenter.shared.show("已保存", detail: "热量目标、下次计划和日报都会按新资料")
        }
    }
}

/// 资料页每一项：标题、图标、显示值、用在哪里。
enum BojiProfileField: String, Identifiable, CaseIterable, Hashable {
    case gender, age, height, weight, bodyFat, goal, targetWeight
    case experience, venue, trainingDays, sessionMinutes, dailyActivity
    case nutritionContext, limitations

    var id: String { rawValue }

    var title: String {
        switch self {
        case .gender: return "性别"
        case .age: return "年龄"
        case .height: return "身高"
        case .weight: return "体重"
        case .bodyFat: return "体脂率"
        case .goal: return "健身方向"
        case .targetWeight: return "目标体重"
        case .experience: return "训练经验"
        case .venue: return "训练场地"
        case .trainingDays: return "每周训练日"
        case .sessionMinutes: return "每次训练时长"
        case .dailyActivity: return "日常活动量"
        case .nutritionContext: return "饮食评估方式"
        case .limitations: return "伤病与限制"
        }
    }

    var symbol: String {
        switch self {
        case .gender: return "person.fill"
        case .age: return "birthday.cake.fill"
        case .height: return "ruler.fill"
        case .weight: return "scalemass.fill"
        case .bodyFat: return "drop.fill"
        case .goal: return "scope"
        case .targetWeight: return "flag.checkered"
        case .experience: return "chart.bar.fill"
        case .venue: return "dumbbell.fill"
        case .trainingDays: return "calendar"
        case .sessionMinutes: return "timer"
        case .dailyActivity: return "figure.walk"
        case .nutritionContext: return "cross.case.fill"
        case .limitations: return "bandage.fill"
        }
    }

    /// 写实：每一项真正被哪些功能读取（BUILD178f 已逐项核对并补上原来没用上的体脂率、目标体重）。
    var usage: String {
        switch self {
        case .gender, .age: return "热量目标，AI 计划，日报周报"
        case .height: return "热量目标，BMI，AI 计划，日报"
        case .weight: return "热量与蛋白目标，训练消耗估算，日报"
        case .bodyFat: return "填了改按去脂体重算代谢，AI 计划，日报"
        case .goal: return "热量缺口或盈余，蛋白目标，AI 计划，日报"
        case .targetWeight: return "体重趋势目标线，AI 计划，日报"
        case .experience: return "AI 计划的难度和组数，日报点评"
        case .venue: return "AI 计划选哪些动作和器械"
        case .trainingDays: return "热量活动系数，AI 计划排期，日报"
        case .sessionMinutes: return "AI 计划每次的动作量"
        case .dailyActivity: return "每日总消耗（TDEE）日报"
        case .nutritionContext: return "是否套用通用减脂 / 增肌算法"
        case .limitations: return "AI 计划避开不适合的动作"
        }
    }

    var prefersLargeSheet: Bool { self == .venue || self == .limitations || self == .goal }
    /// BUILD179 #4：数值较长的几项在资料页占满一行。
    var prefersWideTile: Bool { self == .venue || self == .trainingDays || self == .limitations || self == .nutritionContext || self == .dailyActivity }

    func isMissing(in p: MemberProfile) -> Bool {
        switch self {
        case .gender: return !["男", "女"].contains(p.gender ?? "")
        case .targetWeight: return p.targetWeightKg == nil
        case .sessionMinutes: return p.sessionMinutes == nil
        case .dailyActivity: return p.dailyActivity == nil
        case .bodyFat: return p.bodyFatPercent == nil
        default: return false
        }
    }

    func value(in p: MemberProfile, measuredWeight: Double?) -> String {
        func kg(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(0...1))) + " kg" }
        switch self {
        case .gender: return ["男", "女"].contains(p.gender ?? "") ? p.gender! : "未填写"
        case .age: return "\(p.age) 岁"
        case .height: return "\(Int(p.height.rounded())) cm"
        case .weight: return kg(measuredWeight ?? p.weight)
        case .bodyFat: return p.bodyFatPercent.map { $0.formatted(.number.precision(.fractionLength(0...1))) + "%" } ?? "选填"
        case .goal: return p.normalizedGoal
        case .targetWeight: return p.targetWeightKg.map(kg) ?? "未设置"
        case .experience: return p.normalizedExperience
        case .venue:
            let equipment = (p.equipment ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return p.venue != "健身房" && !equipment.isEmpty ? "\(p.venue)  \(equipment)" : p.venue
        case .trainingDays:
            let names = ["一", "二", "三", "四", "五", "六", "日"]
            let days = p.effectiveTrainingDays.sorted()
            return days.map { names[max(0, min(6, $0 - 1))] }.joined(separator: " ") + "  \(days.count) 练"
        case .sessionMinutes: return p.sessionMinutes.map { "\($0) 分钟" } ?? "未填写"
        case .dailyActivity: return p.dailyActivity ?? "未填写"
        case .nutritionContext: return p.nutritionContext ?? "普通成人"
        case .limitations:
            let text = (p.limitations ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? "无" : String(text.prefix(10)) + (text.count > 10 ? "…" : "")
        }
    }

    /// 编辑页顶部那一句说明。
    var explain: String {
        switch self {
        case .gender: return "只用于代谢公式里男女系数不同的那一项。"
        case .age: return "用于估算基础代谢与训练心率区间（仅面向年满 18 周岁用户）。"
        case .height: return "用于基础代谢和 BMI。"
        case .weight: return "在这里记一次，就算今天称过"
        case .bodyFat: return "填了会按去脂体重算，不确定就别填"
        case .goal: return "决定热量是做缺口、盈余还是维持，以及蛋白给多少。"
        case .targetWeight: return "体重趋势图会画出目标线，AI 计划和日报会按离目标还有多远来安排节奏。"
        case .experience: return "决定 AI 计划的动作难度、组数和进阶速度。"
        case .venue: return "AI 计划只会安排你所在场地能做的动作。"
        case .trainingDays: return "选你通常能练的星期几；训练频率也会计入每日消耗。"
        case .sessionMinutes: return "AI 计划按这个时长控制每次的动作数量。"
        case .dailyActivity: return "训练之外的日常活动，占每日总消耗的很大一部分。"
        case .nutritionContext: return "孕期、哺乳期或遵医嘱饮食时，App 不会给你套用普通成人的减脂或增重算法。"
        case .limitations: return "比如「左膝半月板术后，避免深蹲跳跃」。AI 计划会避开相关动作；不是医学评估。"
        }
    }
}

/// 单项编辑页。改动写进页面的暂存资料，回到资料页后统一保存（记体重除外，记体重会直接写入记录）。
struct BojiProfileFieldEditor: View {
    let field: BojiProfileField
    @Binding var profile: MemberProfile
    let measuredWeight: Double?
    let onRecordWeight: (Double) -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var weightDraft: Double = 68
    @State private var bodyFatDraft: Double = 18
    @State private var targetDraft: Double = 65
    @State private var limitationsDraft = ""
    @State private var weightSaved = false
    @FocusState private var textFocused: Bool

    private static let equipmentChoices = ["徒手", "哑铃", "弹力带", "壶铃", "引体向上杆", "瑜伽垫", "小杠铃", "卧推凳", "有氧器械"]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(field.explain)
                        .font(.subheadline)
                        .foregroundStyle(BojiColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    // BUILD179 #4：「用于：…」从资料页列表挪到这里。
                    Label("用于：" + field.usage, systemImage: field.symbol)
                        .font(.caption)
                        .foregroundStyle(BojiColor.textTertiary)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(BojiColor.cardSurface, in: Capsule())
                    editor
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle(field.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { commit(); dismiss() }.fontWeight(.semibold)
                }
            }
        }
        .onAppear {
            weightDraft = ((measuredWeight ?? profile.weight) * 10).rounded() / 10
            bodyFatDraft = profile.bodyFatPercent ?? (profile.gender == "女" ? 25 : 18)
            targetDraft = profile.targetWeightKg ?? weightDraft
            limitationsDraft = profile.limitations ?? ""
        }
    }

    private func bigValue(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 44, weight: .bold, design: .rounded).monospacedDigit())
            .foregroundStyle(BojiColor.textPrimary)
            .frame(maxWidth: .infinity)
            .contentTransition(.numericText())
    }

    @ViewBuilder
    private var editor: some View {
        switch field {
        case .gender:
            HStack(spacing: 12) {
                ForEach(["男", "女"], id: \.self) { g in
                    let on = profile.gender == g
                    Button {
                        BojiHaptics.selection()
                        profile.gender = g
                    } label: {
                        VStack(spacing: 6) {
                            Image(systemName: g == "男" ? "figure.stand" : "figure.stand.dress")
                                .font(.system(size: 28, weight: .medium))
                            Text(g).font(.headline)
                        }
                        .frame(maxWidth: .infinity, minHeight: 110)
                        .foregroundStyle(on ? BojiColor.invertedInk : BojiColor.textPrimary)
                        .background(on ? BojiColor.inkPrimary : BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .buttonStyle(.bojiTap)
                }
            }
        case .age:
            Picker("年龄", selection: $profile.age) {
                ForEach(18...85, id: \.self) { Text("\($0) 岁").tag($0) }
            }
            .pickerStyle(.wheel)
            .frame(maxWidth: .infinity)
            .onAppear {
                if profile.age < 18 { profile.age = 18 }
            }
        case .height:
            bigValue("\(Int(profile.height.rounded())) cm")
            BojiHapticRuler(value: $profile.height, range: 140...220, step: 1, unit: "cm", precision: 0)
        case .weight:
            bigValue(weightDraft.formatted(.number.precision(.fractionLength(1))) + " kg")
            BojiHapticRuler(value: $weightDraft, range: 30...200, step: 0.1, unit: "kg")
            Button {
                if onRecordWeight(weightDraft) {
                    profile.weight = weightDraft
                    weightSaved = true
                    BojiHaptics.success()
                } else {
                    BojiHaptics.warning()
                }
            } label: {
                Label(weightSaved ? "已记为今天的体重" : "记为今天的体重", systemImage: weightSaved ? "checkmark.circle.fill" : "plus.circle.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .foregroundStyle(BojiColor.invertedInk)
                    .bojiProminentGlass(in: Capsule(), interactive: true)
            }
            .buttonStyle(.bojiTap)
            .disabled(weightSaved)
        case .bodyFat:
            Toggle("我知道自己的体脂率", isOn: Binding(
                get: { profile.bodyFatPercent != nil },
                set: { profile.bodyFatPercent = $0 ? (bodyFatDraft * 2).rounded() / 2 : nil }
            ))
            .font(.subheadline.weight(.semibold))
            if profile.bodyFatPercent != nil {
                bigValue(bodyFatDraft.formatted(.number.precision(.fractionLength(0...1))) + "%")
                BojiHapticRuler(value: $bodyFatDraft, range: 5...50, step: 0.5, unit: "%")
                    .bojiOnChange(of: bodyFatDraft) { _, v in profile.bodyFatPercent = v }
                Text("参考：男 10–20%，女 18–28%")
                    .font(.caption)
                    .foregroundStyle(BojiColor.textTertiary)
            }
        case .goal:
            VStack(spacing: 10) {
                ForEach(MemberProfile.standardGoals, id: \.self) { g in
                    ClubOptionRow(title: g, detail: Self.goalDetail(g), selected: profile.normalizedGoal == g) {
                        BojiHaptics.selection()
                        profile.goal = g
                    }
                }
            }
        case .targetWeight:
            bigValue(targetDraft.formatted(.number.precision(.fractionLength(1))) + " kg")
            BojiHapticRuler(value: $targetDraft, range: 35...160, step: 0.5, unit: "kg")
                .bojiOnChange(of: targetDraft) { _, v in profile.targetWeightKg = v }
            if let w = measuredWeight {
                let gap = targetDraft - w
                Text(abs(gap) < 0.25 ? "和现在体重一样：目标是保持" : "比现在\(gap > 0 ? "重" : "轻") \(abs(gap).formatted(.number.precision(.fractionLength(1)))) kg。健康节奏一般是每周体重变化 0.25–1%。")
                    .font(.caption)
                    .foregroundStyle(BojiColor.textSecondary)
            }
            if profile.targetWeightKg != nil {
                Button("不设目标体重", role: .destructive) { profile.targetWeightKg = nil }
                    .font(.subheadline)
            }
        case .experience:
            VStack(spacing: 10) {
                ForEach(MemberProfile.standardExperiences, id: \.self) { level in
                    ClubOptionRow(title: level, detail: Self.experienceDetail(level), selected: profile.normalizedExperience == level) {
                        BojiHaptics.selection()
                        profile.experience = level
                    }
                }
            }
        case .venue:
            VStack(spacing: 10) {
                ForEach(["健身房", "在家", "两者都有"], id: \.self) { venue in
                    let current = (profile.venue == "居家器械" || profile.venue == "徒手自重") ? "在家" : profile.venue
                    ClubOptionRow(title: venue, detail: venue == "健身房" ? "器械齐全" : venue == "在家" ? "按你家里有的器械安排" : "健身房和家里交替", selected: current == venue) {
                        BojiHaptics.selection()
                        profile.venue = venue
                        if venue != "健身房", (profile.equipment ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            profile.equipment = "徒手"
                        }
                    }
                }
            }
            if profile.venue != "健身房" {
                Text("家里有哪些器械（可多选）").font(.subheadline.weight(.semibold)).padding(.top, 4)
                let selected = Set((profile.equipment ?? "").split(separator: "、").map(String.init))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 8)], spacing: 8) {
                    ForEach(Self.equipmentChoices, id: \.self) { item in
                        let on = selected.contains(item)
                        Button {
                            BojiHaptics.tick()
                            var next = selected
                            if on { next.remove(item) } else { next.insert(item) }
                            if next.isEmpty { next = ["徒手"] }
                            profile.equipment = Self.equipmentChoices.filter { next.contains($0) }.joined(separator: "、")
                        } label: {
                            Text(item)
                                .font(.subheadline.weight(on ? .bold : .medium))
                                .frame(maxWidth: .infinity, minHeight: 38)
                                .foregroundStyle(on ? BojiColor.actionBlue : BojiColor.textPrimary)
                                .background(on ? BojiColor.actionBlue.opacity(0.13) : BojiColor.cardSurface, in: Capsule())
                                .overlay(Capsule().strokeBorder(on ? BojiColor.actionBlue.opacity(0.32) : BojiColor.borderHairline, lineWidth: on ? 0.9 : 0.5))
                        }
                        .buttonStyle(.bojiTap)
                    }
                }
            }
        case .trainingDays:
            let days = Set(profile.effectiveTrainingDays)
            let names = [(1, "周一"), (2, "周二"), (3, "周三"), (4, "周四"), (5, "周五"), (6, "周六"), (7, "周日")]
            bigValue("每周 \(days.count) 练")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ForEach(names, id: \.0) { code, label in
                    let on = days.contains(code)
                    Button {
                        BojiHaptics.tick()
                        var next = days
                        if on, next.count > 1 { next.remove(code) } else if !on { next.insert(code) }
                        profile.trainingDays = next.sorted()
                        profile.daysPerWeek = next.count
                        if let home = profile.homeTrainingDays { profile.homeTrainingDays = home.filter { next.contains($0) } }
                    } label: {
                        Text(label)
                            .font(.subheadline.weight(on ? .bold : .medium))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .foregroundStyle(on ? BojiColor.actionBlue : BojiColor.textPrimary)
                            .background(on ? BojiColor.actionBlue.opacity(0.13) : BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(on ? BojiColor.actionBlue.opacity(0.32) : BojiColor.borderHairline, lineWidth: on ? 0.9 : 0.5))
                    }
                    .buttonStyle(.bojiTap)
                }
            }
            Text("至少保留 1 天。").font(.caption).foregroundStyle(BojiColor.textTertiary)
        case .sessionMinutes:
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach([30, 45, 60, 75, 90, 120], id: \.self) { minutes in
                    let on = (profile.sessionMinutes ?? 0) == minutes
                    Button {
                        BojiHaptics.selection()
                        profile.sessionMinutes = minutes
                    } label: {
                        Text("\(minutes) 分钟")
                            .font(.subheadline.weight(on ? .bold : .medium))
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .foregroundStyle(on ? BojiColor.actionBlue : BojiColor.textPrimary)
                            .background(on ? BojiColor.actionBlue.opacity(0.13) : BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(on ? BojiColor.actionBlue.opacity(0.32) : BojiColor.borderHairline, lineWidth: on ? 0.9 : 0.5))
                    }
                    .buttonStyle(.bojiTap)
                }
            }
        case .dailyActivity:
            VStack(spacing: 10) {
                ForEach(BodyProfileAssessment.activityOptions, id: \.self) { value in
                    ClubOptionRow(title: value, detail: Self.activityDetail(value), selected: profile.dailyActivity == value) {
                        BojiHaptics.selection()
                        profile.dailyActivity = value
                    }
                }
            }
        case .nutritionContext:
            VStack(spacing: 10) {
                ForEach(BodyProfileAssessment.contextOptions, id: \.self) { value in
                    ClubOptionRow(title: value, detail: value == "普通成人" ? "按通用公式计算热量目标" : "只给规律饮食建议，具体目标请遵专业意见", selected: (profile.nutritionContext ?? "普通成人") == value) {
                        BojiHaptics.selection()
                        profile.nutritionContext = value
                    }
                }
            }
        case .limitations:
            ZStack(alignment: .topLeading) {
                TextEditor(text: $limitationsDraft)
                    .focused($textFocused)
                    .frame(minHeight: 140)
                    .scrollContentBackground(.hidden)
                    .padding(10)
                    .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .bojiOnChange(of: limitationsDraft) { _, v in if v.count > 500 { limitationsDraft = String(v.prefix(500)) } }
                if limitationsDraft.isEmpty {
                    Text("没有就留空")
                        .foregroundStyle(BojiColor.textTertiary)
                        .padding(.horizontal, 16).padding(.vertical, 18)
                        .allowsHitTesting(false)
                }
            }
            Text("\(limitationsDraft.count)/500").font(.caption2.monospacedDigit()).foregroundStyle(BojiColor.textTertiary)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    private func commit() {
        if field == .limitations {
            let trimmed = limitationsDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            profile.limitations = trimmed.isEmpty ? nil : trimmed
        }
        if field == .targetWeight, profile.targetWeightKg != nil { profile.targetWeightKg = (targetDraft * 2).rounded() / 2 }
        if field == .bodyFat, profile.bodyFatPercent != nil { profile.bodyFatPercent = (bodyFatDraft * 2).rounded() / 2 }
    }

    static func goalDetail(_ goal: String) -> String {
        switch goal {
        case "增肌塑形": return "小幅热量盈余，蛋白 1.6–2.0 g/kg"
        case "减脂瘦身": return "温和热量缺口，蛋白拉高保住肌肉"
        case "紧致线条": return "维持热量，力量训练为主"
        case "提升力量": return "大重量低次数为主，热量略有盈余"
        default: return "先把训练变成固定节奏"
        }
    }

    static func experienceDetail(_ level: String) -> String {
        switch level {
        case "新手": return "练了不到半年，或很久没练"
        case "有基础": return "规律练过半年以上，主要动作会做"
        default: return "两年以上，熟悉渐进超负荷和分化"
        }
    }

    static func activityDetail(_ value: String) -> String {
        switch value {
        case "主要久坐": return "办公、学习为主，日常走动较少（×1.2）"
        case "经常站立走动": return "平时经常走路、站立或做家务（×1.4）"
        default: return "工作或生活中经常搬动、劳动（×1.55）"
        }
    }
}


enum DietTargetFocus: String, Identifiable {
    case calories, protein, carbs, fat
    var id: String { rawValue }
    var title: String {
        switch self {
        case .calories: return "热量"
        case .protein: return "蛋白质"
        case .carbs: return "碳水化合物"
        case .fat: return "脂肪"
        }
    }
}

/// 饮食目标公式溯源与手动覆盖弹窗 (#10)。
struct BojiDietTargetModal: View {
    var profile: MemberProfile? = nil
    var focus: DietTargetFocus = .calories
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var useCustomMode = false
    @State private var calories: Double = 2000
    @State private var protein: Double = 130
    @State private var carbs: Double = 220
    @State private var fat: Double = 60
    @State private var error: String?
    @AppStorage(NutritionTarget.carbCyclingKey) private var carbCycling = false

    private var activeProfile: MemberProfile { profile ?? store.state.profile }
    private var formula: NutritionTarget.FormulaBreakdown { NutritionTarget.breakdown(for: activeProfile) }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    BojiGlassCard {
                        Text(formula.formulaName)
                            .font(.subheadline.weight(.semibold))
                        Text("这里改的是每天的目标")
                            .font(.caption)
                            .foregroundStyle(BojiColor.textSecondary)
                        ForEach(formula.summaryLines, id: \.self) { line in
                            Text(line)
                                .font(.caption)
                                .foregroundStyle(BojiColor.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if formula.ready {
                            HStack(spacing: 8) {
                                BojiBentoMetricCell(title: "BMR 静息", value: "\(Int(formula.bmr))", unit: "kcal")
                                BojiBentoMetricCell(title: "TDEE 消耗", value: "\(Int(formula.tdee))", unit: "kcal")
                                BojiBentoMetricCell(title: "公式推荐", value: "\(Int(formula.suggestedCalories))", unit: "kcal")
                            }
                        }
                    }

                    // BUILD170：碳水轮换——训练日多吃碳水、休息日少吃，一周总量基本不变。
                    BojiGlassCard {
                        Toggle("训练日 / 休息日碳水轮换", isOn: $carbCycling)
                            .font(.subheadline.weight(.semibold))
                        Text("练的日子碳水多 15%，休息日少 15%")
                            .font(.caption)
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                    // BUILD189 #3：今天比平时多动的消耗，加回预算多少
                    BojiEnergyAddBackSetting189()

                    BojiGlassCard {
                        Toggle("启用手动自定义目标", isOn: $useCustomMode.animation(.bojiSnappy))
                            .font(.subheadline.weight(.semibold))

                        if useCustomMode {
                            macroAdjustRow(title: "每日热量", value: $calories, range: 900...6000, step: 50, unit: "kcal")
                                .id(DietTargetFocus.calories.rawValue)
                            Divider().overlay(BojiColor.divider)
                            macroAdjustRow(title: "蛋白质", value: $protein, range: 30...400, step: 5, unit: "g")
                                .id(DietTargetFocus.protein.rawValue)
                            Divider().overlay(BojiColor.divider)
                            macroAdjustRow(title: "碳水化合物", value: $carbs, range: 30...700, step: 5, unit: "g")
                                .id(DietTargetFocus.carbs.rawValue)
                            Divider().overlay(BojiColor.divider)
                            macroAdjustRow(title: "脂肪", value: $fat, range: 20...250, step: 5, unit: "g")
                                .id(DietTargetFocus.fat.rawValue)

                            let macroKcal = Int((protein * 4 + carbs * 4 + fat * 9).rounded())
                            Text("营养素折算热量：\(macroKcal) kcal（供参考，以你设定的总热量为准）")
                                .font(.caption2)
                                .foregroundStyle(BojiColor.textSecondary)
                        } else {
                            let auto = NutritionTarget.estimate(activeProfile)
                            Text("当前按公式自动适配：\(Int(auto.targetCaloriesMid.rounded())) kcal  蛋白 \(Int(auto.targetProteinGrams.rounded()))g  碳水 \(Int(auto.targetCarbsGrams.rounded()))g  脂肪 \(Int(auto.targetFatGrams.rounded()))g")
                                .font(.caption)
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                    }

                    if let error {
                        Text(error).font(.caption).foregroundStyle(.red)
                    }
                }
                .padding(16)
            }
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle("每日饮食目标说明与修改")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("应用") { applyChanges() }
                }
            }
            .onAppear {
                let current = store.reportNutritionTarget(on: Date()) ?? NutritionTarget.estimate(activeProfile)
                if focus != .calories { useCustomMode = true }
                else { useCustomMode = current.isCustomOverride == true }
                calories = max(900, current.targetCaloriesMid.rounded())
                protein = max(30, current.targetProteinGrams.rounded())
                carbs = max(30, current.targetCarbsGrams.rounded())
                fat = max(20, current.targetFatGrams.rounded())
                DispatchQueue.main.async {
                    proxy.scrollTo(focus.rawValue, anchor: .top)
                }
            }
            }
        }
    }

    private func macroAdjustRow(title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double, unit: String) -> some View {
        HStack {
            Text(title).font(.subheadline)
            Spacer()
            Stepper(value: value, in: range, step: step) {
                Text("\(Int(value.wrappedValue.rounded())) \(unit)")
                    .font(.subheadline.weight(.bold).monospacedDigit())
            }
        }
    }

    private func applyChanges() {
        BojiHaptics.latch()
        if useCustomMode {
            if store.saveCustomNutritionTarget(calories: calories, protein: protein, carbs: carbs, fat: fat) {
                dismiss()
            } else {
                error = store.takeMessage(fallback: "保存自定义目标失败，请核对范围。")
            }
        } else {
            if store.resetNutritionTargetToAuto() {
                dismiss()
            } else {
                error = store.takeMessage(fallback: "恢复自动推算失败。")
            }
        }
    }
}

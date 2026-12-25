import SwiftUI

// BUILD168 P0-6 + P2-3：「给你的训练提醒」重做。
// 原来是没包卡片的裸 VStack（同页其他模块都是 BojiGlassCard），内容是 AI notes 原样平铺，
// 读起来像说明书。现在改成「本周要点」：大部分要点由本地规则从这份计划本身算出来（不消耗 AI），
// AI 的 notes 只挑 1 条非免责的作为「教练补充」，免责压成卡片底部一行。
// 旧计划里待翻译的英文提醒仍走原来的翻译任务（只整理文字，不改计划）。

struct PlanReminderInsight: Identifiable, Equatable {
    let id: String
    let symbol: String
    let title: String
    let detail: String
}

enum PlanReminderRules {
    /// 免责 / 说明书式句子：不当作「干货」展示。
    static let boilerplateKeywords = ["医生", "咨询", "免责", "仅供参考", "如有不适", "身体状况", "专业人士", "专业人员", "停止训练", "量力而行", "因人而异", "请根据自身", "本计划", "AI 生成", "AI生成"]

    static func isBoilerplate(_ text: String) -> Bool {
        boilerplateKeywords.contains { text.contains($0) }
    }

    static func shortMuscle(_ raw: String, name: String) -> String {
        let s = (raw + " " + name).lowercased()
        if s.contains("胸") || s.contains("chest") { return "胸" }
        if s.contains("背") || s.contains("back") || s.contains("引体") || s.contains("划船") { return "背" }
        if s.contains("肩") || s.contains("三角") || s.contains("shoulder") { return "肩" }
        if s.contains("腿") || s.contains("臀") || s.contains("深蹲") || s.contains("硬拉") || s.contains("leg") { return "腿" }
        if s.contains("二头") || s.contains("三头") || s.contains("手臂") || s.contains("臂") || s.contains("arm") { return "手臂" }
        if s.contains("腹") || s.contains("核心") || s.contains("core") || s.contains("abs") { return "核心" }
        return ""
    }

    static func insights(sessions: [AIPlanSession], proteinGrams: Double?, bodyWeightKG: Double?) -> [PlanReminderInsight] {
        var result: [PlanReminderInsight] = []
        let ordered = sessions.sorted { $0.date < $1.date }
        let strength = ordered.flatMap(\.exercises).filter { !$0.isCardioExercise }

        // 1. 渐进负荷：首周定基线，再给出明确的加重规则。
        if let main = strength.first {
            let reps = main.sets.first?.reps ?? 10
            result.append(PlanReminderInsight(
                id: "progression", symbol: "chart.line.uptrend.xyaxis",
                title: "第 1 周先定基线",
                detail: "每组留 2–3 次余力（RPE 7）。像「\(main.displayName)」这样所有组都能做满 \(reps) 次时，下次加 2.5 kg；哑铃和小肌群动作改为每组 +1 次。"))
        }

        // 2. 本周训练量最大的部位。
        var setsByMuscle: [String: Int] = [:]
        for ex in strength {
            let m = shortMuscle(ex.muscle, name: ex.displayName)
            if !m.isEmpty { setsByMuscle[m, default: 0] += ex.sets.count }
        }
        if let top = setsByMuscle.max(by: { $0.value < $1.value }), top.value > 0 {
            let total = setsByMuscle.values.reduce(0, +)
            result.append(PlanReminderInsight(
                id: "volume", symbol: "scope",
                title: "重点是\(top.key)",
                detail: "这份计划里\(top.key)共 \(top.value) 组，占力量总组数的 \(Int((Double(top.value) / Double(max(1, total)) * 100).rounded()))%。这些组优先保证动作质量，宁可少做 1 次也别借力。"))
        }

        // 3. 恢复间隔：相邻两天练到同一部位就提醒。
        var conflict: (String, String, String)?
        for (a, b) in zip(ordered, ordered.dropFirst()) {
            guard let da = ClubDates.date(fromKey: a.date), let db = ClubDates.date(fromKey: b.date),
                  ClubDates.calendar.dateComponents([.day], from: da, to: db).day == 1 else { continue }
            let ma = Set(a.exercises.filter { !$0.isCardioExercise }.map { shortMuscle($0.muscle, name: $0.displayName) }.filter { !$0.isEmpty })
            let mb = Set(b.exercises.filter { !$0.isCardioExercise }.map { shortMuscle($0.muscle, name: $0.displayName) }.filter { !$0.isEmpty })
            if let shared = ma.intersection(mb).sorted().first {
                conflict = (ClubDates.label(da, format: "M月d日"), ClubDates.label(db, format: "M月d日"), shared)
                break
            }
        }
        if let conflict {
            result.append(PlanReminderInsight(
                id: "recovery", symbol: "bed.double",
                title: "\(conflict.0)、\(conflict.1)连着练\(conflict.2)",
                detail: "第二天\(conflict.2)的动作重量先降 10%，或把这一天和后面的休息日对调，给\(conflict.2)留够 48 小时恢复。"))
        } else if ordered.count >= 2 {
            result.append(PlanReminderInsight(
                id: "recovery", symbol: "bed.double",
                title: "同一部位已错开 48 小时",
                detail: "没睡够 6 小时，第二天最后一个动作少 1 组"))
        }

        // 4. 组间休息。
        let rests = strength.compactMap(\.rest_seconds).filter { $0 > 0 }
        if let longest = rests.max(), let shortest = rests.min() {
            result.append(PlanReminderInsight(
                id: "rest", symbol: "timer",
                title: "组间休息 \(shortest == longest ? "\(longest)" : "\(shortest)–\(longest)") 秒",
                detail: "大重量歇长一点，呼吸没平稳就再歇 30 秒"))
        }

        // 5. 蛋白质。
        if let proteinGrams, proteinGrams > 0 {
            let perKG = bodyWeightKG.map { $0 > 25 ? proteinGrams / $0 : 0 } ?? 0
            let perKGText = perKG > 0 ? "（约每公斤体重 \(perKG.formatted(.number.precision(.fractionLength(1)))) g）" : ""
            result.append(PlanReminderInsight(
                id: "protein", symbol: "fork.knife",
                title: "每天蛋白质 \(Int(proteinGrams.rounded())) g",
                detail: "\(perKGText)分到 3–4 餐。训练日练完 2 小时内吃一餐，含 30–40 g 蛋白质。"))
        }
        return result
    }
}

/// Translation is a separate text task. It never mutates the plan or its original notes.
struct PlanRemindersView: View {
    let notes: [String]
    let date: Date
    var sessions: [AIPlanSession] = []
    @EnvironmentObject private var ai: AIService
    @EnvironmentObject private var store: AppStore
    @State private var taskID: String?
    @State private var ownerID: Int?
    @State private var error: String?
    @State private var showAll = false
    private var pending: [String] { notes.filter(PlanDisplayCopy.needsTranslation) }
    private var input: AIInput {
        AIInput(kind: "parse_plan", date: ClubDates.key(date),
            payload: ["operation": .string("notes_only"), "notes": .array(pending.map { .string($0) })])
    }
    private var job: AILocalJob? { ai.job(taskID) }
    private var translated: [String]? {
        guard let result = job?.result, job?.status == "succeeded", result.kind == "plan_notes",
              result.notes.count == pending.count, !result.notes.contains(where: PlanDisplayCopy.needsTranslation) else { return nil }
        return result.notes
    }
    private var busy: Bool { job.map { !$0.isTerminal && !$0.isWaiting } ?? false }

    private var insights: [PlanReminderInsight] {
        let target = store.state.nutritionTarget ?? NutritionTarget.estimate(store.state.profile)
        let weight = store.effectiveWeightKilograms() ?? store.state.profile.weight
        return PlanReminderRules.insights(sessions: sessions, proteinGrams: target.targetProteinGrams, bodyWeightKG: weight)
    }

    /// AI 原文里挑 1 条「干货」：已是中文（或已翻译）、不是免责/说明类。
    private var coachNote: String? {
        var readable = notes.filter { !PlanDisplayCopy.needsTranslation($0) }.map { PlanDisplayCopy.text($0) }
        if let translated { readable += translated }
        return readable
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty && !PlanReminderRules.isBoilerplate($0) }
    }

    var body: some View {
        BojiGlassCard(radius: 20, padding: 16) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 7) {
                    Image(systemName: "list.bullet.rectangle")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(BojiColor.inkPrimary)
                    Text("本周要点")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(BojiColor.textPrimary)
                    Spacer()
                }

                let items = insights
                let visible = showAll ? items : Array(items.prefix(3))
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(visible) { item in insightRow(item) }
                }
                .animation(.snappy(duration: 0.28), value: showAll)

                if items.count > 3 {
                    Button(showAll ? "收起" : "再看 \(items.count - 3) 条") {
                        BojiHaptics.tick()
                        showAll.toggle()
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(BojiColor.textSecondary)
                }

                if let coachNote {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "quote.opening")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(BojiColor.textTertiary)
                            .frame(width: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("教练补充").font(.caption.weight(.semibold)).foregroundStyle(BojiColor.textSecondary)
                            Text(coachNote).font(.caption).foregroundStyle(BojiColor.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(10)
                    .background(BojiColor.subtleSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                if !pending.isEmpty && translated == nil {
                    legacyTranslationBlock
                }

                Text("训练中出现疼痛或明显不适请立即停止。")
                    .font(.caption2)
                    .foregroundStyle(BojiColor.textTertiary)
            }
        }
        .onAppear {
            if ownerID == nil { ownerID = store.editingAccountID }
            if taskID == nil && !pending.isEmpty { taskID = ai.matching(input)?.id }
        }
        .bojiOnChange(of: notes) { _, _ in taskID = pending.isEmpty ? nil : ai.matching(input)?.id; error = nil }
        .bojiOnChange(of: store.editingAccountID) { _, id in if id != ownerID { taskID = nil; error = nil } }
    }

    private func insightRow(_ item: PlanReminderInsight) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: item.symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(BojiColor.inkPrimary)
                .frame(width: 28, height: 28)
                .background(BojiColor.subtleSurface, in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                Text(item.detail)
                    .font(.caption)
                    .foregroundStyle(BojiColor.textSecondary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    /// 旧计划的英文提醒：折叠起来，不再占据主体。
    private var legacyTranslationBlock: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(pending.enumerated()), id: \.offset) { _, original in
                    Text(original).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
                }
                if !ai.routingConsentGranted {
                    FeatureAuthorizationNotice(topic: .cloudAI, detail: "开启云端 AI 后，可以把旧计划的提醒整理为中文。")
                } else if busy {
                    AILoadingCard(title: "正在整理训练提醒…", detail: "只整理文字，可以离开后回来查看。", status: job?.status)
                } else {
                    Button(job == nil ? "整理为中文" : "重试中文整理") { translate() }.buttonStyle(SecondaryButton())
                }
                if let text = error ?? job?.error { Text(text).font(.footnote).foregroundStyle(.red) }
            }
            .padding(.top, 6)
        } label: {
            Text("还有 \(pending.count) 条原始提醒未整理成中文")
                .font(.footnote)
                .foregroundStyle(BojiColor.textSecondary)
        }
    }

    private func translate() {
        guard ownerID != nil, ownerID == store.editingAccountID, !pending.isEmpty, !busy else { return }
        error = nil
        do {
            if let job, ["failed", "waiting_connection", "waiting_service"].contains(job.status) { ai.retry(job.id) }
            else { taskID = try ai.submit(input, forceNew: job?.status == "succeeded" && translated == nil) }
        } catch { self.error = AppErrorText.message(error) }
    }
}

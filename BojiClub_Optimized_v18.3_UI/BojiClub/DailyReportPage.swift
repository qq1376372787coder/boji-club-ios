import SwiftUI

struct DailyReportCardModel: Identifiable, Equatable {
    let id: String
    let date: Date
    enum State: Equatable {
        case scheduled(at: Int)
        case ready(canGenerate: Bool)
        case generating(jobID: String)
        case failed(jobID: String, reason: String)
        case done(jobID: String)
        case insufficient
        case consentOff
        case membershipRequired
    }
    let state: State
    let summary: String?
    let feedback: TrainingFeedback?
    let stats: [(label: String, value: String)]
    /// 相对生成那一刻，用户记录真正变了哪些地方。空数组 = 没变。
    let changes: [DailyReportSourceChange]
    let recordedLine: String
    var isOutdated: Bool { !changes.isEmpty }

    static func == (lhs: DailyReportCardModel, rhs: DailyReportCardModel) -> Bool {
        lhs.id == rhs.id && lhs.state == rhs.state && lhs.summary == rhs.summary && lhs.changes == rhs.changes
    }
}

enum DailyReportCatalog {
    // BUILD178g：实验室页一次刷新会取 5 次日报卡片，每张卡片还要对全部历史重建一次「目标上下文」。
    // 结果只取决于下面这几个值，没变就直接用上一次的。
    private struct MemoKey: Equatable {
        let store: Int; let jobs: Int; let settings: ClubAutomationSettings
        let member: Bool; let consent: Bool; let minute: Int
    }
    @MainActor private static var memo: (key: MemoKey, cards: [DailyReportCardModel])?

    @MainActor
    static func cards(store: AppStore, ai: AIService, automation: ClubAutomationService, membership: MembershipService, now: Date = Date()) -> [DailyReportCardModel] {
        let key = MemoKey(store: store.stateVersion, jobs: ai.jobsRevision, settings: automation.settings,
                          member: membership.hasMemberAccess, consent: ai.routingConsentGranted,
                          minute: Int(now.timeIntervalSinceReferenceDate / 60))
        if let memo, memo.key == key { return memo.cards }
        let built = buildCards(store: store, ai: ai, automation: automation, membership: membership, now: now)
        memo = (key, built)
        return built
    }

    @MainActor
    private static func buildCards(store: AppStore, ai: AIService, automation: ClubAutomationService, membership: MembershipService, now: Date) -> [DailyReportCardModel] {
        let calendar = ClubDates.calendar
        let today = calendar.startOfDay(for: now)
        var models = [model(for: today, store: store, ai: ai, automation: automation, membership: membership, now: now, always: true)]
        let deleted = Set(store.state.deletedAIJobIDs ?? [])
        let reports = ReportHistory.latestPerDay(ReportHistory.visible(ai.jobs, dateKey: nil, deleted: deleted))
        let oldest = calendar.date(byAdding: .day, value: -14, to: today) ?? today
        for job in reports {
            guard let date = ClubDates.date(fromKey: job.request.date), date < today, date >= oldest else { continue }
            models.append(model(for: date, store: store, ai: ai, automation: automation, membership: membership, now: now, always: false))
        }
        return models
    }

    @MainActor
    static func model(for date: Date, store: AppStore, ai: AIService, automation: ClubAutomationService, membership: MembershipService, now: Date, always: Bool) -> DailyReportCardModel {
        let key = ClubDates.key(date)
        let log = store.log(for: date)
        let deleted = Set(store.state.deletedAIJobIDs ?? [])
        let visible = ReportHistory.visible(ai.jobs, dateKey: key, deleted: deleted)
        let latest = visible.first
        let running = ReportHistory.inflight(ai.jobs, dateKey: key, deleted: deleted)
        // BUILD170：最近一次尝试失败（比最新的成功日报还新）要显示出来，原来只看成功的日报，失败被藏起来了。
        let lastFailed = ReportHistory.lastFailed(ai.jobs, dateKey: key, deleted: deleted, newerThan: latest)
        let sets = log.confirmedTraining.completedSets > 0 ? log.confirmedTraining.completedSets : log.completedSets
        let recorded = "训练 \(sets) 组  \(log.meals.count) 餐"
        var stats: [(String, String)] = [("训练", sets > 0 ? "\(sets) 组" : "—")]
        stats.append(("摄入", log.calories > 0 ? "\(Int(log.calories.rounded()))" : "—"))
        let sleepHours = log.health?.nightSleep?.value ?? log.health?.sleep?.value
        let steps = log.health?.steps?.value
        if let sleepHours, sleepHours > 0 {
            stats.append(("睡眠", String(format: "%.1f 小时", sleepHours)))
        } else if let steps, steps > 0 {
            stats.append(("步数", "\(Int(steps.rounded()))"))
        } else {
            stats.append(("健康", "—"))
        }
        let calendar = ClubDates.calendar
        // 只有生成时留下了语义基线，才谈得上「变了」。老日报没有基线 → 不提示，
        // 宁可少提示一次，也不要一直挂着一条假的「记录已更新」。
        var changes: [DailyReportSourceChange] = []
        if let latest, let stored = DailyReportSourceFacts.stored(in: latest.request.payload) {
            let target = store.reportNutritionTarget(on: date)
            let goalContext = ClubAIContext.make(state: store.state, start: date, end: date)
            let dietSlot = DietSchedule218(store.state.days).slot(date)
            let current = DailyReportSourceFacts.collect(log: log, target: target, goal: goalContext, dietSlot: dietSlot)
            changes = DailyReportSourceFacts.changes(stored: stored, current: current)
        }
        let state: DailyReportCardModel.State
        if !ai.routingConsentGranted {
            if let job = latest, job.status == "succeeded" {
                state = .done(jobID: job.id)
            } else {
                state = .consentOff
            }
        } else if !membership.hasMemberAccess {
            state = .membershipRequired
        } else if let job = running {
            state = .generating(jobID: job.id)
        } else if let job = lastFailed {
            state = .failed(jobID: job.id, reason: job.error ?? "生成没有完成，可以再试一次")
        } else if let job = latest, job.status == "succeeded" {
            state = .done(jobID: job.id)
        } else if !DailyReportEligibility.hasRecords(log) {
            state = .insufficient
        } else if (calendar.isDateInToday(date) || calendar.isDateInYesterday(date)), automation.settings.dailyEnabled, now < automation.settings.due215(date, calendar: calendar) {
            state = .scheduled(at: automation.settings.dailyChoice215)
        } else {
            state = .ready(canGenerate: true)
        }
        _ = always
        return DailyReportCardModel(
            id: key, date: date, state: state,
            summary: latest?.result?.summary,
            feedback: latest?.result?.training_feedback,
            stats: Array(stats.prefix(3)),
            changes: changes,
            recordedLine: recorded
        )
    }
}

// MARK: - 日报「记录有更新」的语义基线
//
// 不能拿整个提交 payload 做哈希再比对：payload 会随客户端版本新增字段
// （analysis_version、observation_dimensions、coaching_version…），
// 于是老日报的哈希永远和当前算法算不出来的一致 —— 这就是「一直提示记录已更新」的成因。
// 这里改成只比对用户真正感知得到的事实，而且只有生成那一刻留下了基线
// （payload 里的 `_source_facts`）才敢声称有变化；老日报没有基线就不提示。

/// 一条人话变更，例如「完成组数 12 → 15 组」。
struct DailyReportSourceChange: Identifiable, Equatable {
    let id: String
    /// 训练 / 饮食 / 健康 / 目标
    let group: String
    let text: String
}

enum DailyReportSourceFacts {
    struct Fact: Equatable {
        let key: String
        let value: String
    }

    /// 变更的种类，只影响措辞。
    enum Change {
        case added(String)
        case removed(String)
        case modified(String, String)
    }

    static func collect(log: DayLog, target: NutritionTarget?, goal: ClubAIContext?, dietSlot: EatingSlot218? = nil) -> [Fact] {
        var facts: [Fact] = []

        // 训练：按动作记「完成组数」。删掉一个动作、加一个动作都会留下痕迹，
        // 而不是只让总数变动看不出来。未完成的组不算进分析，也就不算进这里。
        var doneSets = 0
        var volume = 0.0
        var warmup = 0, failure = 0, drop = 0
        let sourceExercises = log.hasConfirmedTraining ? log.confirmedTraining.exercises : log.exercises
        for exercise in sourceExercises {
            let sets = exercise.sets.filter(\.validCompletion)
            guard !sets.isEmpty else { continue }
            doneSets += sets.count
            // v28：统一走 Exercise.setVolume（热身组不计入、单侧自动 ×2 或左+右之和）。
            volume += sets.reduce(0.0) { $0 + exercise.setVolume($1) }
            for set in sets {
                switch set.setKind ?? .working {
                case .warmup: warmup += 1
                case .failure: failure += 1
                case .dropSet: drop += 1
                case .working: break
                }
            }
            facts.append(Fact(key: "training.exercise." + String(exercise.displayName.prefix(40)), value: "\(sets.count)"))
            if let imb = exercise.unilateralImbalance {
                facts.append(Fact(key: "training.unilateral." + String(exercise.displayName.prefix(30)), value: "\(imb.weakerSide)偏弱 \(imb.diffPercent)%"))
            }
        }
        facts.append(Fact(key: "training.sets", value: "\(doneSets)"))
        facts.append(Fact(key: "training.volume", value: "\(Int(volume.rounded()))"))
        if warmup + failure + drop > 0 {
            facts.append(Fact(key: "training.setKinds", value: "W\(warmup)/F\(failure)/D\(drop)"))
        }

        // 饮食：餐数、热量、蛋白质、手动饮水与当日进食窗口。
        facts.append(Fact(key: "nutrition.meals", value: "\(log.meals.count)"))
        facts.append(Fact(key: "nutrition.calories", value: "\(Int(log.calories.rounded()))"))
        facts.append(Fact(key: "nutrition.protein", value: "\(Int(log.protein.rounded()))"))
        if let waterTotal = log.diet218?.total, waterTotal > 0 {
            facts.append(Fact(key: "nutrition.water", value: "\(waterTotal)"))
        }
        if let dietSlot, dietSlot.valid {
            facts.append(Fact(key: "nutrition.window", value: dietSlot.label))
        }

        // 健康：睡眠、步数、体重。数据是后台同步来的，用户改不了，
        // 但同步到新数据同样属于「记录变了」，值得提示一次。
        if let health = log.health {
            if let sleep = health.nightSleep?.value ?? health.sleep?.value, sleep > 0 {
                facts.append(Fact(key: "health.sleep", value: String(format: "%.1f", sleep)))
            }
            // BUILD195 #2：步数一直在涨（手表每隔几分钟同步一次），不算「记录变了」，否则日报页会一直提示更新。
            if let mass = health.bodyMass?.value, mass > 0 {
                facts.append(Fact(key: "health.bodyMass", value: String(format: "%.1f", mass)))
            }
        }

        // 目标：当天的目标快照 + 生效的营养目标。
        // 日报的 goalContext 是按单日构造的，最后一天就是这一天本身。
        if let goalText = goal?.days.last?.profile?.goal, !goalText.isEmpty {
            facts.append(Fact(key: "goal.training", value: goalText))
        }
        if let target, target.generalGuidanceOnly != true {
            facts.append(Fact(key: "target.calories", value: "\(Int(target.caloriesMax.rounded()))"))
            facts.append(Fact(key: "target.protein", value: "\(Int(target.proteinMax.rounded()))"))
        }

        return facts
    }

    /// 存进 payload 的紧凑形态：key → value。
    static func snapshot(_ facts: [Fact]) -> JSONValue {
        .object(facts.reduce(into: [String: JSONValue]()) { result, fact in
            result[fact.key] = .string(fact.value)
        })
    }

    /// 读出基线。老日报没有这个字段 → nil → 不做任何声明。
    static func stored(in payload: [String: JSONValue]) -> [String: String]? {
        guard let object = payload["_source_facts"]?.object else { return nil }
        var facts: [String: String] = [:]
        for (key, value) in object {
            if let text = value.string { facts[key] = text }
        }
        return facts.isEmpty ? nil : facts
    }

    /// 比对基线与当前事实，产出变更清单。空数组就代表真的没有变化。
    static func changes(stored: [String: String], current: [Fact]) -> [DailyReportSourceChange] {
        let currentMap = Dictionary(current.map { ($0.key, $0.value) }, uniquingKeysWith: { first, _ in first })
        var changes: [DailyReportSourceChange] = []
        for (key, newValue) in currentMap.sorted(by: { $0.key < $1.key }) {
            guard let oldValue = stored[key] else {
                changes.append(describe(key: key, change: .added(newValue)))
                continue
            }
            if oldValue != newValue {
                changes.append(describe(key: key, change: .modified(oldValue, newValue)))
            }
        }
        for (key, oldValue) in stored.sorted(by: { $0.key < $1.key }) where currentMap[key] == nil {
            changes.append(describe(key: key, change: .removed(oldValue)))
        }
        return changes
    }

    private static func describe(key: String, change: Change) -> DailyReportSourceChange {
        let info = label(for: key)
        let text: String
        switch change {
        case .added(let value):
            text = info.isExercise ? "新增动作 \(info.label)  \(value) 组" : "新增 \(info.label)"
        case .removed:
            text = info.isExercise ? "删除了动作 \(info.label)" : "移除了 \(info.label)"
        case .modified(let old, let new):
            text = "\(info.label) \(old) → \(new)\(info.unit)"
        }
        return DailyReportSourceChange(id: key, group: info.group, text: text)
    }

    private static func label(for key: String) -> (group: String, label: String, unit: String, isExercise: Bool) {
        if key.hasPrefix("training.exercise.") {
            return ("训练", String(key.dropFirst("training.exercise.".count)), " 组", true)
        }
        switch key {
        case "training.sets": return ("训练", "完成组数", " 组", false)
        case "training.volume": return ("训练", "训练容量", " kg", false)
        case "training.setKinds": return ("训练", "组类型分布 W/F/D", "", false)
        case "nutrition.meals": return ("饮食", "记录餐数", " 餐", false)
        case "nutrition.calories": return ("饮食", "摄入热量", " kcal", false)
        case "nutrition.protein": return ("饮食", "蛋白质", " g", false)
        case "nutrition.water": return ("饮食", "饮水量", " ml", false)
        case "nutrition.window": return ("饮食", "进食窗口", "", false)
        case "health.sleep": return ("健康", "睡眠", " 小时", false)
        case "health.steps": return ("健康", "步数", " 步", false)
        case "health.bodyMass": return ("健康", "体重", " kg", false)
        case "goal.training": return ("目标", "训练目标", "", false)
        case "target.calories": return ("目标", "热量目标", " kcal", false)
        case "target.protein": return ("目标", "蛋白质目标", " g", false)
        default: return ("其他", key, "", false)
        }
    }
}

/// 往前取 7 天的记录，供日报判断节奏（前两天逐日写、整周算执行率）。
@MainActor
func recentReportDays(store: AppStore, before date: Date, count: Int = 7) -> [(date: Date, log: DayLog)] {
    let calendar = ClubDates.calendar
    return (1...max(1, count)).compactMap { offset in
        guard let day = calendar.date(byAdding: .day, value: -offset, to: date) else { return nil }
        return (day, store.log(for: day))
    }
}

/// 明天的记录：里面是计划中、尚未完成的动作，用来让日报针对明天的安排说话。
@MainActor
func tomorrowReportDay(store: AppStore, after date: Date) -> (date: Date, log: DayLog)? {
    guard let day = ClubDates.calendar.date(byAdding: .day, value: 1, to: date) else { return nil }
    let log = store.log(for: day)
    return log.exercises.isEmpty ? nil : (day, log)
}

struct DailyReportCard: View {
    let card: DailyReportCardModel
    var onGenerate: () -> Void
    var onOpenMeal: () -> Void
    var onMembership: () -> Void
    var onConsent: () -> Void
    @State private var acknowledgeIncomplete = false

    var body: some View {
        // BUILD170：卡片重做——日期 + 状态点 → 衬线大标题 → 一句说明 → 发丝线分隔的三栏数字（无底色）→ 一行动作。
        // 去掉了三格灰底小块和右上角的「Briefing」花体字。
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 6) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 6, height: 6)
                Text(dateLabel)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(BojiColor.textSecondary)
                Spacer(minLength: 4)
                if case .done = card.state, let feedback = card.feedback {
                    TrainingFeedbackBadge(feedback: feedback)
                }
            }

            Text(title)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(BojiColor.textPrimary)
                .lineSpacing(3)
                .lineLimit(3)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)

            Group {
                if case .generating = card.state {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text("正在为您生成，通常不到一分钟")
                            .lineLimit(1)
                    }
                } else if card.isOutdated {
                    Text("生成后又改了 \(card.changes.count) 处记录")
                        .foregroundStyle(Color.orange)
                } else if case .failed = card.state {
                    Text(subtitle)
                        .foregroundStyle(Color.orange)
                        .lineLimit(2)
                } else {
                    Text(subtitle)
                        .lineLimit(2)
                }
            }
            .font(.system(size: 13))
            .foregroundStyle(BojiColor.textSecondary)
            .padding(.top, 6)

            Spacer(minLength: 12)

            Rectangle()
                .fill(BojiColor.borderHairline)
                .frame(height: 0.5)
            HStack(spacing: 0) {
                ForEach(Array(card.stats.enumerated()), id: \.offset) { index, item in
                    if index > 0 {
                        Rectangle()
                            .fill(BojiColor.borderHairline)
                            .frame(width: 0.5, height: 26)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.value)
                            .font(.system(size: 17, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(item.value == "—" ? BojiColor.textTertiary : BojiColor.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        Text(item.label)
                            .font(.system(size: 11))
                            .foregroundStyle(BojiColor.textTertiary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, index > 0 ? 10 : 0)
                }
            }
            .padding(.vertical, 12)
            Rectangle()
                .fill(BojiColor.borderHairline)
                .frame(height: 0.5)

            Group {
                if buttonTitle != nil {
                    Button {
                        BojiHaptics.selection()
                        tap()
                    } label: {
                        actionLabel(buttonTitleText, emphasized: true)
                    }
                    .buttonStyle(.bojiTap)
                    .accessibilityIdentifier("daily-card-action-\(card.id)")
                } else if case .done = card.state {
                    actionLabel("阅读日报", emphasized: false)
                } else {
                    actionLabel("正在生成", emphasized: false)
                }
            }
            .padding(.top, 12)
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: ListMetrics.cardCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: ListMetrics.cardCornerRadius, style: .continuous)
                .stroke(BojiColor.borderHairline, lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.04), radius: 14, y: 6)
    }

    private func actionLabel(_ text: String, emphasized: Bool) -> some View {
        HStack(spacing: 4) {
            Text(text)
                .font(.system(size: 15, weight: .semibold))
            Spacer(minLength: 4)
            Image(systemName: "arrow.right")
                .font(.system(size: 13, weight: .semibold))
        }
        .foregroundStyle(emphasized ? BojiColor.textPrimary : BojiColor.textSecondary)
        .frame(minHeight: 28)
        .contentShape(Rectangle())
    }

    private var dateLabel: String {
        let calendar = ClubDates.calendar
        if calendar.isDateInToday(card.date) { return "今天" }
        if calendar.isDateInYesterday(card.date) { return "昨天" }
        return ClubDates.label(card.date, format: "M月d日")
    }

    private var statusColor: Color {
        switch card.state {
        case .done: return card.isOutdated ? .orange : BojiColor.emerald
        case .failed: return .orange
        case .generating: return BojiColor.inkPrimary
        default: return BojiColor.textTertiary.opacity(0.6)
        }
    }

    /// 动作文案：写清楚是生成还是重写，「现在生成」那种话不再用。
    private var buttonTitleText: String {
        switch card.state {
        case .generating: return "正在生成"
        case .done: return "重新生成"
        default: return "生成日报"
        }
    }

    private var title: String {
        switch card.state {
        case .scheduled(let hour): return "日报将在\(ClubAutomationSettings.label215(hour)) 生成"
        case .insufficient: return "今天还没有可分析的记录"
        case .generating: return "正在生成…"
        case .failed: return "这次没有生成成功"
        case .done: return card.summary?.isEmpty == false ? card.summary! : "日报已生成"
        case .consentOff: return "需要开启云端分析"
        case .membershipRequired: return "今天这一页，还是示例"
        case .ready: return ClubDates.calendar.isDateInToday(card.date) ? "今天的日报" : ClubDates.label(card.date, format: "M月d日") + " 日报"
        }
    }

    private var subtitle: String {
        switch card.state {
        case .scheduled, .ready: return card.recordedLine
        case .insufficient: return "记一餐或完成一组训练后再来"
        case .generating: return card.recordedLine
        case .failed(_, let reason): return reason
        case .done: return card.isOutdated ? "生成后又有 \(card.changes.count) 处改动，进来看是哪几处" : card.recordedLine
        case .consentOff: return "记录会发送到云端由 AI 分析"
        case .membershipRequired: return "示例：训练、饮食和恢复，各留一行。"
        }
    }

    private var buttonTitle: String? {
        switch card.state {
        case .scheduled, .ready: return "生成日报"
        case .insufficient: return "去记一餐"
        case .failed: return "重新生成"
        case .done: return card.isOutdated ? "按最新记录再生成" : nil
        case .consentOff: return "开启"
        case .membershipRequired: return "拆开这封信"
        case .generating: return nil
        }
    }

    private func tap() {
        switch card.state {
        case .insufficient: onOpenMeal()
        case .consentOff: onConsent()
        case .membershipRequired: onMembership()
        case .scheduled, .ready, .failed, .done:
            onGenerate()
        default: break
        }
    }
}

private extension DailyReportCardModel.State {
    var isDone: Bool { if case .done = self { return true }; return false }
}


enum DailyReportShare {
    @MainActor
    static func make(result: AIResult, log: DayLog, date: Date, store: AppStore, theme: BojiThemePalette, health: HealthDay? = nil) -> ShareCardView {
        let sections = ReportShareContent.sections(summary: result.summary, training: result.training, nutrition: result.nutrition, recovery: result.recovery, comprehensive: result.comprehensive)
        let target = store.reportNutritionTarget(on: date) ?? NutritionTarget.estimate(store.state.profile)
        let range = BojiTimeScope.day.resolve(anchor: date, customStart: date, customEnd: date)
        let training = BojiTrainingPeriodSummary.compute(state: store.state, range: range)
        var stats: [String] = []
        if training.completedSets > 0 { stats.append("完成训练 \(training.completedSets) 组") }
        if log.calories > 0 { stats.append("摄入 \(Int(log.calories.rounded())) kcal") }
        if log.protein > 0 { stats.append("蛋白 \(Int(log.protein.rounded())) g") }
        let accent = theme.kind == .minimalLab ? DataPalette134.blue : theme.accent
        return ShareCardView(
            title: ClubDates.key(date) + " 日报",
            headline: result.summary ?? "",
            stats: stats,
            tagline: "认真训练，认真记录。",
            sections: sections,
            artwork: nil,
            trainingFeedback: result.training_feedback ?? .legacy,
            themeBadge: theme.badgeSymbol,
            themeTint: accent,
            daily: BojiDailyShareData.make(result: result, log: log, date: date, store: store, health: health)
        )
    }
}

struct DailyReportPage: View {
    let dateKey: String
    var preferredJobID: String? = nil
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var ai: AIService
    @EnvironmentObject private var health: HealthDataService
    @EnvironmentObject private var membership: MembershipService
    @EnvironmentObject private var account: AccountService
    @EnvironmentObject private var weekly: WeeklyReviewService
    @Environment(\.bojiTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shareDraft: ShareDraft?
    @State private var featureAuthorization: OptionalFeatureAuthorization?
    @State private var confirmDelete = false
    @State private var appliedSuccess = false
    @State private var error: String?
    /// BUILD180：顶部章节标签栏——当前高亮的章节、标签栏底边位置、跳转请求、跳转期间暂停自动高亮。
    @State private var activeSection: String?
    @State private var chapterBarBottom: CGFloat = 0
    @State private var jumpRequest: B180ReportJump?
    @State private var autoHighlightPausedUntil: Date = .distantPast
    /// v18.3：阅读进度（0…1）与可视高度。
    @State private var readModel = BojiReadingProgressModel()

    private var date: Date { ClubDates.date(fromKey: dateKey) ?? Date() }
    private var dayLog: DayLog { store.log(for: date).withoutReportPrivateHealth }
    /// 日报页的健康指标直接读手机本地的 Apple 健康汇总，不再绕服务器一圈。
    private var effectiveHealth: HealthDay? { health.summary(for: date) ?? store.log(for: date).health }
    private var earliestEligibleKey: String {
        let cal = ClubDates.calendar
        let today = cal.startOfDay(for: Date())
        let start = BojiCompanionMilestone.startDate(
            dayKeys: store.derived.earliestDayKey.map { [$0] } ?? [],
            accountCreated: account.user?.createdAt
        ) ?? today
        return ClubDates.key(min(today, cal.startOfDay(for: start)))
    }
    private var isBeforeRegistration: Bool { dateKey < earliestEligibleKey }
    private var hasSourceRecords: Bool {
        dayLog.hasConfirmedTraining
            || dayLog.trainingLog.completedSets > 0
            || !dayLog.meals.isEmpty
            || dayLog.bodyWeight != nil
    }
    private var canGenerateForDate: Bool {
        !ClubDates.isFuture(date) && !isBeforeRegistration && (hasSourceRecords || ClubDates.calendar.isDateInToday(date))
    }
    private var jobs: [AILocalJob] {
        ReportHistory.visible(ai.jobs, dateKey: dateKey, deleted: Set(store.state.deletedAIJobIDs ?? []))
    }
    private var report: AILocalJob? {
        if let preferredJobID, let job = jobs.first(where: { $0.id == preferredJobID }) { return job }
        return jobs.first
    }
    private var result: AIResult? { report?.status == "succeeded" ? report?.result : nil }
    /// 相对生成那一刻的真实变更。没有基线（老日报）时返回空，不提示。
    private var changes: [DailyReportSourceChange] {
        guard let report, let stored = DailyReportSourceFacts.stored(in: report.request.payload) else { return [] }
        let current = DailyReportSourceFacts.collect(
            log: dayLog,
            target: store.reportNutritionTarget(on: date),
            goal: ClubAIContext.make(state: store.state, start: date, end: date),
            dietSlot: DietSchedule218(store.state.days).slot(date)
        )
        return DailyReportSourceFacts.changes(stored: stored, current: current)
    }
    private var isOutdated: Bool { !changes.isEmpty }

    /// 章节目录（顶部标签栏与右上角「目录」共用），按这份日报实际有的章节生成。
    private func bookmarks(for result: AIResult) -> [BojiReportBookmark] {
        // v18.4：标签短一点（两个字），顶部标签栏一屏放得下，不用横滑。
        var items = [BojiReportBookmark(id: BojiReportAnchor.cover, title: "总览")]
        if !(result.highlights ?? []).isEmpty { items.append(.init(id: BojiReportAnchor.findings, title: "要点")) }
        if !BojiReportChapterItem.daily(result).isEmpty { items.append(.init(id: BojiReportAnchor.review, title: "复盘")) }
        if !(result.actions ?? []).isEmpty || !(result.tomorrow ?? []).isEmpty { items.append(.init(id: BojiReportAnchor.tomorrow, title: "明天")) }
        items.append(.init(id: BojiReportAnchor.data, title: "数据"))
        if !(result.references ?? []).isEmpty { items.append(.init(id: BojiReportAnchor.evidence, title: "依据")) }
        return items
    }

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            // v18.4：卡片之间统一 12pt（节标题自带 20pt 上间距）；版心 600。
            VStack(alignment: .leading, spacing: 12) {
                // BUILD170：`report` 只取成功的日报，原来这里永远判断不到「正在生成」，生成中页面还显示「还没有这份日报」。
                if result == nil, let running = inflightReport {
                    // BUILD178c：生成中是一张「正在被写出来」的报告；只有排队/等待/需要授权时才补一行状态说明。
                    BojiReportComposingStage()
                    if let job = ai.job(running.id), job.isWaiting || ai.requiresRoutingConsent {
                        AIJobStatusView(id: running.id, animated: false)
                    }
                } else if let result {
                    if let running = inflightReport {
                        BojiReportComposingStage(title: "正在按最新记录为您重新生成")
                        if let job = ai.job(running.id), job.isWaiting || ai.requiresRoutingConsent {
                            AIJobStatusView(id: running.id, animated: false)
                        }
                    }
                    if let error {
                        Text(error).font(.caption).foregroundStyle(.orange)
                    } else if inflightReport == nil, let failed = lastFailedReport {
                        Text(Self.failureLine(prefix: "刚才的重新生成没有成功：", job: failed))
                            .font(.caption).foregroundStyle(.orange)
                    }
                    // 记录真的变了才出现。BUILD180：默认收成一行「记录有更新 · N 处」，
                    // 点「查看」才展开明细（最多先列 3 条），改动多时不再把整页顶得很长。
                    if isOutdated {
                        B180ReportChangesCard(changes: changes) { generate(force: true) }
                    }
                    // 「查看此前分析」原来在最底部，得先把整篇读完才看得到；
                    // 它和「再生成」是同一类动作（换一个版本看），所以贴到同一块区域。
                    if let report {
                        ReportPreviousAnalysesLink(dateKey: report.request.date)
                    }
                    // v18.4：一份好读的小报——刊头（结论 + 分数 + 今日四格）→ 要点 → 分节复盘 → 明天 → 数据 → 研究依据。
                    // 每一块都是同一种实色卡 + 同一种节标题，话题颜色（训练蓝 / 饮食琥珀 / 恢复紫 / 综合绿）全页一致。
                    let target = store.reportNutritionTarget(on: date) ?? NutritionTarget.estimate(store.state.profile)
                    let chapters = BojiReportChapterItem.daily(result)
                    let dietSchedule = DietSchedule218(store.state.days)
                    BojiReportMasthead(
                        result: result, date: date, log: dayLog, target: target, health: effectiveHealth,
                        createdAt: report?.created,
                        readingMinutes: BojiReportArticleText.readingMinutes(
                            [result.summary, result.training, result.nutrition, result.recovery, result.comprehensive]
                                + (result.highlights ?? []).map { $0.detail }
                        ),
                        waterGoal: dietSchedule.plan(date).goal,
                        eatingSlot: dietSchedule.slot(date)
                    )
                    .b180ReportSection(BojiReportAnchor.cover)

                    if let highlights = result.highlights, !highlights.isEmpty {
                        BojiReportSectionTitle(title: "今天的要点", trailing: "\(min(5, highlights.count)) 条")
                            .b180ReportSection(BojiReportAnchor.findings)
                        BojiReportTakeaways(items: Array(highlights.prefix(5)))
                    }

                    if !chapters.isEmpty {
                        BojiReportSectionTitle(title: "复盘", trailing: chapters.count > 1 ? "左右滑动换一节" : nil)
                            .b180ReportSection(BojiReportAnchor.review)
                        BojiReportChapterReader(
                            chapters: chapters,
                            emphasis: result.emphasis ?? [],
                            glossary: result.glossary,
                            onSectionSwitch: {
                                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.28)) {
                                    proxy.scrollTo(BojiReportAnchor.review, anchor: .top)
                                }
                            }
                        )
                    }

                    let steps = BojiReportStepsCard.daily(result)
                    if !steps.isEmpty {
                        BojiReportSectionTitle(title: "明天这样做")
                            .b180ReportSection(BojiReportAnchor.tomorrow)
                        BojiReportStepsCard(steps: steps, referenceCount: result.references?.count ?? 0)
                    }

                    // 今日数据 = 2×2 大数字总览 + 三条默认收起的明细行（训练 / 饮食 / 恢复）。
                    BojiReportSectionTitle(title: "今日数据")
                        .b180ReportSection(BojiReportAnchor.data)
                    BojiReportTodayDataPanel(
                        date: date,
                        log: dayLog,
                        health: effectiveHealth,
                        target: target,
                        watchMatched: watch.matched,
                        watchStandalone: watch.standalone
                    )
                    if let refs = result.references, !refs.isEmpty {
                        // 研究依据：编号与「明天」里的上标对应，默认收起。
                        BojiReportEndnotes(references: refs)
                            .padding(.top, 8)
                            .b180ReportSection(BojiReportAnchor.evidence)
                    }
                    if let item = proposalCandidate { proposalCard(jobID: item.0, proposal: item.1) }
                    if let report {
                        BojiAIJobModelBadge(jobID: report.id)
                            .padding(.top, 2)
                    }
                    Text("AI 生成，仅作参考，不替代医疗建议")
                        .font(.caption2)
                        .foregroundStyle(BojiColor.textTertiary)
                        .padding(.top, 2)
                } else {
                    dailyReportEmptyOrReadyCard
                }
            }
            // BUILD183 #20：版心最大 600（iPad / 横屏居中），左右边距 24。
            .bojiDuoReadableWidth(600)
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 32)
            .bojiReadingProgressSource(space: "dailyReportScroll")
        }
        .coordinateSpace(name: "dailyReportScroll")
        .background(GeometryReader { geo in
            Color.clear.onAppear { readModel.viewport = geo.size.height }
                .bojiOnChange(of: geo.size.height) { _, h in readModel.viewport = h }
        })
        .onPreferenceChange(BojiReadingProgressKey.self) { frame in readModel.update(contentFrame: frame) }
        // BUILD180：右侧自绘书签条换成顶部吸顶的玻璃章节标签栏。
        // 内容从标签栏下面滚过；滚动时按章节标题的位置自动高亮当前章节。
        .safeAreaInset(edge: .top, spacing: 0) { chapterBar }
        .onPreferenceChange(B180ReportBarBottomKey.self) { chapterBarBottom = $0 }
        .onPreferenceChange(B180ReportSectionTopKey.self) { tops in
            updateActiveSection(tops)
        }
        .bojiOnChange(of: jumpRequest) { _, request in
            guard let request else { return }
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.4)) {
                proxy.scrollTo(request.id, anchor: .top)
            }
        }
        }
        .background(Color.appBackground.ignoresSafeArea())
        .modifier(SoftTopScrollEdge())
        .navigationTitle(ClubDates.label(date, format: "M月d日") + " 日报")
        // v18.4：刊头卡就是大标题，导航栏收成小标题，不再上下各写一遍日期。
        .navigationBarTitleDisplayMode(result == nil ? .large : .inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if let result {
                    Menu {
                        ForEach(bookmarks(for: result)) { item in
                            Button {
                                jump(to: item.id)
                            } label: {
                                if item.id == (activeSection ?? BojiReportAnchor.cover) {
                                    Label(item.title, systemImage: "checkmark")
                                } else {
                                    Text(item.title)
                                }
                            }
                        }
                    } label: {
                        Label("目录", systemImage: "list.bullet")
                    }
                    .accessibilityLabel("日报目录")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                if let result {
                    Button { share(result) } label: { Label("分享日报", systemImage: "square.and.arrow.up") }
                        .accessibilityLabel("分享日报")
                }
            }
            if canGenerateForDate || report != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if canGenerateForDate && hasSourceRecords {
                            Button("重新生成", systemImage: "arrow.clockwise") { generate(force: true) }
                        }
                        if let report {
                            Button("删除这份日报", systemImage: "trash", role: .destructive) { confirmDelete = true }
                                .disabled(report.id.isEmpty)
                        }
                    } label: { Label("更多操作", systemImage: "ellipsis.circle") }
                }
            }
        }
        .confirmationDialog("删除这份日报？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                if let id = report?.id, store.archiveAIJob(id) { dismiss() }
            }
            Button("取消", role: .cancel) {}
        }
        .sheet(item: $shareDraft) { ShareCardPreview(draft: $0) }
        .sheet(item: $featureAuthorization) { FeatureAuthorizationSheet(topic: $0) }
        // BUILD182 #11：看过今天的日报，首页 Club AI 胶囊上的「日报 +1」角标就消失（不管从哪个入口进来）。
        .task(id: result != nil) {
            if result != nil, dateKey == ClubDates.key(Date()) { B180ClubAIStatus.markDailyOpened(store: store) }
        }
        .task(id: dateKey) {
            if report == nil, ai.routingConsentGranted {
                await ai.recoverTasks(account: account, weekly: weekly, store: store, targetID: preferredJobID)
            }
        }
    }

    private var watch: (matched: DeviceWorkout?, standalone: [DeviceWorkout]) {
        WorkoutAssociation.autoMatchedSummary(for: dayLog, health: effectiveHealth)
    }

    // MARK: BUILD180 章节标签栏

    /// 吸顶章节标签栏；还没有成功的日报时不显示。单独拆出来，减轻 body 的类型推断负担。
    @ViewBuilder private var chapterBar: some View {
        if let result {
            let items = bookmarks(for: result)
            B180ReportChapterBar(items: items, activeID: activeSection ?? items.first?.id) { item in
                jump(to: item.id)
            }
            .bojiDuoReadableWidth(680)
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 8)
            .overlay(alignment: .bottom) {
                BojiReadingProgressBar(model: readModel)
            }
            .background {
                GeometryReader { geo in
                    Color.clear.preference(key: B180ReportBarBottomKey.self, value: geo.frame(in: .global).maxY)
                }
            }
        }
    }

    /// 点标签 / 目录：先高亮，再平滑滚过去；滚动动画期间暂停自动高亮，避免标签来回跳。
    private func jump(to id: String) {
        BojiHaptics.selection()
        autoHighlightPausedUntil = Date().addingTimeInterval(0.8)
        if activeSection != id { activeSection = id }
        jumpRequest = B180ReportJump(id: id)
    }

    /// 滚动时由章节位置推算当前章节：顶部已越过「标签栏底边 + 32」的最后一个章节。
    private func updateActiveSection(_ tops: [String: CGFloat]) {
        guard Date() >= autoHighlightPausedUntil else { return }
        let threshold = max(chapterBarBottom, 120) + 32
        guard let current = B180ReportSectionTracker.activeSection(tops: tops, threshold: threshold) else { return }
        if current != activeSection { activeSection = current }
    }

    /// 日报空态 / 待生成 / 失败重试页：薄肌 AI 像素光阵顶幕 + iOS 原生液态玻璃主体卡 + 统一操作胶囊。
    @ViewBuilder
    private var dailyReportEmptyOrReadyCard: some View {
        let isToday = ClubDates.calendar.isDateInToday(date)
        let failedJob = lastFailedReport
        let hasFailure = error != nil || failedJob != nil
        let cardShape = RoundedRectangle(cornerRadius: 27, style: .continuous)

        ZStack(alignment: .top) {
            BojiBrandMosaicStage(mode: .ai, compact: true)
                .clipShape(cardShape)

            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 14) {
                    ZStack {
                        Image(systemName: isBeforeRegistration ? "calendar.badge.clock" : (!hasSourceRecords ? "square.and.pencil" : (hasFailure ? "arrow.clockwise.circle.fill" : "sparkles")))
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(hasFailure ? BojiSemantic.warning : BojiColor.logoRibbon)
                    }
                    .frame(width: 48, height: 48)
                    .bojiControlGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                    VStack(alignment: .leading, spacing: 3) {
                        Text(emptyCardTitle(isToday: isToday, hasFailure: hasFailure))
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                        Text(emptyCardSubtitle(isToday: isToday, hasFailure: hasFailure))
                            .font(.footnote)
                            .foregroundStyle(BojiColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if !isBeforeRegistration && hasSourceRecords {
                    todaySourcePreviewStrip
                } else if !isBeforeRegistration && isToday {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("记录训练或饮食后即可解锁今日日报")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(BojiColor.textSecondary)
                        HStack(spacing: 10) {
                            Button {
                                BojiHaptics.selection()
                                dismiss()
                                Task { @MainActor in
                                    try? await Task.sleep(for: .milliseconds(180))
                                    BojiQuickRoute.request("training")
                                }
                            } label: {
                                emptyUnlockChip(icon: "dumbbell.fill", text: "开始训练")
                            }
                            .buttonStyle(.bojiTap)

                            Button {
                                BojiHaptics.selection()
                                dismiss()
                                Task { @MainActor in
                                    try? await Task.sleep(for: .milliseconds(180))
                                    BojiQuickRoute.request("meal-voice")
                                }
                            } label: {
                                emptyUnlockChip(icon: "fork.knife", text: "去记一餐")
                            }
                            .buttonStyle(.bojiTap)
                        }
                        .clubGlassGroup(spacing: 10)
                    }
                }

                if let error {
                    failureNoticeBanner(error)
                } else if let failed = failedJob {
                    failureNoticeBanner(Self.failureLine(prefix: "", job: failed))
                }

                if !isBeforeRegistration && hasSourceRecords {
                    if !ai.routingConsentGranted {
                        FeatureAuthorizationNotice(topic: .cloudAI, detail: "开启云端 AI 后即可为你整理日报复盘。")
                    } else {
                        Button {
                            BojiHaptics.light()
                            generate(force: hasFailure)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: hasFailure ? "arrow.clockwise" : "sparkles")
                                    .font(.system(size: 15, weight: .semibold))
                                Text(membership.hasMemberAccess ? (hasFailure ? "重新生成日报" : (isToday ? "生成今日日报" : "生成这份日报")) : "查看示例日报")
                            }
                        }
                        .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .large, fillsWidth: true))
                        .padding(.top, 2)
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .bojiNativeGlassCard(radius: 22, lightTint: 0.60, darkTint: 0.36)
            .padding(14)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipShape(cardShape)
        .overlay(
            cardShape.strokeBorder(BojiColor.outline.opacity(0.45), lineWidth: 0.6)
                .allowsHitTesting(false)
        )
    }

    private func emptyCardTitle(isToday: Bool, hasFailure: Bool) -> String {
        if isBeforeRegistration { return "当天尚未加入俱乐部" }
        if !hasSourceRecords { return isToday ? "今天还没有记录" : "当天暂无可复盘记录" }
        if !membership.hasMemberAccess { return "今日总结大概是这样" }
        if hasFailure { return "日报生成遇到点小状况" }
        return isToday ? "今日日报已就绪" : "这份日报还未生成"
    }

    private func emptyCardSubtitle(isToday: Bool, hasFailure: Bool) -> String {
        if isBeforeRegistration { return "该日期早于你的账号注册时间，没有可分析的记录。" }
        if !hasSourceRecords { return isToday ? "完成一场训练、记一顿餐食或称一次体重后，AI 会帮你复盘当天状态。" : "这一天没有训练、饮食或体重记录，无法生成复盘。" }
        if !membership.hasMemberAccess { return "这是预览示例，不会写入你的个人记录。" }
        if hasFailure { return "你的训练和饮食记录都完好保留着，点下方即可重新整理。" }
        return "结合当天的训练表现、饮食营养与身体恢复，生成今日复盘与明日建议。"
    }

    private var todaySourcePreviewStrip: some View {
        let sets = dayLog.hasConfirmedTraining ? dayLog.confirmedCompletedSets : dayLog.trainingLog.completedSets
        let mealCount = dayLog.meals.count
        let kcal = Int(dayLog.calories.rounded())
        let sleepH = effectiveHealth?.nightSleep?.value ?? effectiveHealth?.sleep?.value
        let steps = effectiveHealth?.steps?.value
        return HStack(spacing: 8) {
            sourceMetricPill(
                icon: "figure.strengthtraining.traditional",
                label: "训练",
                value: sets > 0 ? "已练 \(sets) 组" : "休息日",
                active: sets > 0
            )
            sourceMetricPill(
                icon: "fork.knife",
                label: "饮食",
                value: mealCount > 0 ? (kcal > 0 ? "\(kcal) kcal" : "\(mealCount) 餐") : "未记录",
                active: mealCount > 0
            )
            sourceMetricPill(
                icon: "heart.text.square",
                label: sleepH != nil ? "睡眠" : (steps != nil ? "步数" : "身体"),
                value: {
                    if let s = sleepH, s > 0 { return String(format: "%.1f 小时", s) }
                    if let st = steps, st > 0 { return "\(Int(st.rounded())) 步" }
                    if let w = dayLog.weighIn?.measuredKilograms, w > 0 { return String(format: "%.1f kg", w) }
                    return "待同步"
                }(),
                active: (sleepH ?? 0) > 0 || (steps ?? 0) > 0 || dayLog.weighIn?.measuredKilograms != nil
            )
        }
    }

    private func sourceMetricPill(icon: String, label: String, value: String, active: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                Text(label)
                    .font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(BojiColor.textTertiary)
            Text(value)
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .foregroundStyle(active ? BojiColor.textPrimary : BojiColor.textTertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 11)
        .padding(.vertical, 10)
        .background(BojiColor.subtleSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func emptyUnlockChip(icon: String, text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 11, weight: .semibold))
            Text(text).font(.system(size: 13, weight: .semibold))
        }
        .foregroundStyle(BojiColor.textPrimary)
        .frame(maxWidth: .infinity, minHeight: 38)
        .bojiControlGlass(in: Capsule(), interactive: true)
    }

    private func failureNoticeBanner(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(BojiSemantic.warning)
                .padding(.top, 1)
            Text(text)
                .font(.footnote)
                .foregroundStyle(BojiColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BojiSemantic.warning.opacity(0.10), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var proposalCandidate: (String, ClubNutritionTargetProposal)? {
        if let job = report, let proposal = job.result?.nutrition_proposal {
            return ("nutrition-prop-" + job.id, proposal)
        }
        return nil
    }

    private var inflightReport: AILocalJob? {
        ReportHistory.inflight(ai.jobs, dateKey: dateKey, deleted: Set(store.state.deletedAIJobIDs ?? []))
    }

    /// BUILD170：比当前日报更新的那次失败（原来失败的任务在这一页完全看不到）。
    /// v11 #3：面向用户的失败提示不再拼接原始技术编号，统一走通俗中文说明。
    static func failureLine(prefix: String, job: AILocalJob) -> String {
        let friendly = AIVisibleError.message(code: job.errorCode, fallback: job.error)
            ?? "这次生成未能完成，你的记录都已保留，请稍后重试。"
        return prefix + friendly
    }

    private var lastFailedReport: AILocalJob? {
        ReportHistory.lastFailed(ai.jobs, dateKey: dateKey, deleted: Set(store.state.deletedAIJobIDs ?? []), newerThan: report)
    }

    private func generate(force: Bool) {
        guard !isBeforeRegistration else {
            error = "该日期早于注册时间，无法生成日报。"
            return
        }
        guard !ClubDates.isFuture(date) else {
            error = "未来日期暂不支持生成日报。"
            return
        }
        guard hasSourceRecords else {
            error = "当天暂无可用于生成日报的训练、饮食或手动测量记录。"
            return
        }
        guard ai.routingConsentGranted else {
            featureAuthorization = .cloudAI
            return
        }
        guard membership.hasMemberAccess else {
            EnvelopePresenter.shared.arm(.generateReport) { generate(force: force) }
            return
        }
        error = nil
        Task {
            let fresh = store.log(for: date)
            do {
                let input = try ai.reportInput(date: date, log: fresh, dietSchedule218: DietSchedule218(store.state.days), nutritionTarget: store.reportNutritionTarget(on: date), weightHistory: store.manualReportWeightPoints(through: date), goalContext: ClubAIContext.make(state: store.state, start: date, end: date),
                                               recentDays: recentReportDays(store: store, before: date),
                                               tomorrowPlan: tomorrowReportDay(store: store, after: date))
                if let failed = lastFailedReport, let after = failed.retryAfter, after > Date() {
                    self.error = failed.error ?? "服务暂时繁忙，请稍后再试。"
                    return
                }
                // 上一次失败了就按最新记录新建任务，不再 retry 旧任务（旧任务可能被限流或仍在队列里，表现为没反应）。
                _ = try ai.submit(input, forceNew: force || lastFailedReport != nil || jobs.first?.status == "discarded")
                BojiHaptics.success()
            } catch {
                self.error = AppErrorText.message(error)
            }
        }
    }

    private func share(_ result: AIResult) {
        guard let owner = store.editingAccountID else { return }
        shareDraft = ShareDraft(card: DailyReportShare.make(result: result, log: dayLog, date: date, store: store, theme: theme, health: effectiveHealth), ownerID: owner)
    }

    @ViewBuilder
    private func proposalCard(jobID: String, proposal: ClubNutritionTargetProposal) -> some View {
        let already = store.hasAppliedAIJob(jobID) || appliedSuccess
        let current = store.reportNutritionTarget(on: date) ?? NutritionTarget.estimate(store.state.profile)
        BojiGlassCard {
            Text(already ? "建议已确认采纳" : "待确认目标微调建议")
                .font(.subheadline.weight(.semibold))
            Text(proposal.reason).font(.caption).foregroundStyle(BojiColor.textSecondary)
            Text("热量 \(Int(current.targetCaloriesMid)) → \(Int((proposal.caloriesMin + proposal.caloriesMax) / 2)) kcal")
                .font(.caption.monospacedDigit())
            if !already {
                Button("确认采纳饮食目标调整") {
                    if store.applyProposedNutritionTarget(proposal, jobID: jobID) { appliedSuccess = true }
                }
                .buttonStyle(.bojiTap)
            }
        }
    }
}

// MARK: - BUILD170：日报 / 周报的「干货」——全部本地计算，AI 只负责把它写成人话
//
// 用户真正想在报告里看到的是：这次比上次强了没有、哪个部位落下了、下次具体练多重、
// 吃得对不对（按缺口/盈余方向）、体重变化的速度对不对、照这样多久到目标、明天做哪三件事。

enum BojiReportInsights {
    struct Lift: Identifiable {
        let id = UUID()
        let name: String
        let todayWeight: Double
        let todayReps: Int
        let previous: (weight: Double, reps: Int, dateKey: String)?
        let isPR: Bool
        let next: String
        var delta1RM: Double? {
            guard let previous else { return nil }
            return BojiReportInsights.e1rm(todayWeight, todayReps) - BojiReportInsights.e1rm(previous.weight, previous.reps)
        }
    }

    struct MuscleLoad: Identifiable {
        var id: String { group }
        let group: String
        let sets: Int
        var status: String { sets < 10 ? "偏少" : (sets > 20 ? "偏多" : "合适") }
    }

    /// Epley 估算 1RM。徒手（0 kg）按次数比较。
    static func e1rm(_ weight: Double, _ reps: Int) -> Double {
        guard weight > 0 else { return Double(reps) }
        return weight * (1 + Double(min(reps, 15)) / 30)
    }

    static func muscleGroup(_ muscle: String, name: String) -> String? {
        let m = muscle + name
        if m.contains("胸") { return "胸" }
        if m.contains("背") || m.contains("划船") || m.contains("下拉") || m.contains("引体") { return "背" }
        if m.contains("肩") || m.contains("侧平举") || m.contains("推举") { return "肩" }
        if m.contains("臂") || m.contains("二头") || m.contains("三头") || m.contains("弯举") || m.contains("下压") { return "手臂" }
        if m.contains("腿") || m.contains("臀") || m.contains("蹲") || m.contains("硬拉") { return "腿臀" }
        if m.contains("核心") || m.contains("腹") || m.contains("卷腹") { return "核心" }
        return nil
    }

    private static func workingSets(_ exercise: Exercise) -> [TrainingSet] {
        exercise.sets.filter { $0.validCompletion && $0.durationSeconds == nil && $0.setKind != .warmup && $0.reps > 0 }
    }

    private static func sameMovement(_ a: Exercise, _ b: Exercise) -> Bool {
        if let id = a.libraryID, !id.isEmpty { return b.libraryID == id }
        if let id = a.customExerciseID { return b.customExerciseID == id }
        return a.name == b.name
    }

    /// 今天每个力量动作的最佳组，对比上一次练同一个动作的最佳组。
    @MainActor
    static func lifts(store: AppStore, date: Date) -> [Lift] {
        let calendar = ClubDates.calendar
        let today = store.log(for: date)
        var result: [Lift] = []
        for exercise in today.exercises where !exercise.isCardioExercise {
            let sets = workingSets(exercise)
            guard let best = sets.max(by: { e1rm($0.weight, $0.reps) < e1rm($1.weight, $1.reps) }) else { continue }
            var previous: (Double, Int, String)?
            var historicBest = 0.0
            for back in 1...90 {
                guard let day = calendar.date(byAdding: .day, value: -back, to: date) else { continue }
                let key = ClubDates.key(day)
                guard let log = store.state.days[key] else { continue }
                for candidate in log.exercises where sameMovement(exercise, candidate) {
                    let cs = workingSets(candidate)
                    guard let cb = cs.max(by: { e1rm($0.weight, $0.reps) < e1rm($1.weight, $1.reps) }) else { continue }
                    if previous == nil { previous = (cb.weight, cb.reps, key) }
                    historicBest = max(historicBest, e1rm(cb.weight, cb.reps))
                }
            }
            let todayBest = e1rm(best.weight, best.reps)
            let isPR = previous != nil && todayBest > historicBest + 0.4
            // 双进阶：所有工作组都做到了最佳组的次数（≥ 8 次）→ 下次加重；否则同重量争取每组 +1 次。
            let minReps = sets.map(\.reps).min() ?? best.reps
            let step: Double = exercise.displayName.contains("哑铃") ? 2 : 2.5
            let next: String
            if best.weight <= 0 {
                next = "下次每组争取 \(best.reps + 1)–\(best.reps + 2) 次"
            } else if minReps >= max(8, best.reps) || (sets.count >= 3 && minReps >= best.reps) {
                next = "下次 \(fmt(best.weight + step)) kg × \(max(5, best.reps - 2))–\(best.reps)"
            } else {
                next = "下次保持 \(fmt(best.weight)) kg，每组争取 +1 次"
            }
            result.append(Lift(name: exercise.displayName, todayWeight: best.weight, todayReps: best.reps,
                               previous: previous.map { (weight: $0.0, reps: $0.1, dateKey: $0.2) }, isPR: isPR, next: next))
        }
        return result
    }

    /// 本周（周一起）到这一天为止，各部位的有效组数。
    @MainActor
    static func weekMuscleLoad(store: AppStore, endingOn date: Date, days: Int? = nil) -> [MuscleLoad] {
        let calendar = ClubDates.calendar
        let weekday = calendar.component(.weekday, from: date)
        let span = days ?? ((weekday + 5) % 7 + 1)
        var counts: [String: Int] = [:]
        for back in 0..<span {
            guard let day = calendar.date(byAdding: .day, value: -back, to: date),
                  let log = store.state.days[ClubDates.key(day)] else { continue }
            for exercise in log.exercises where !exercise.isCardioExercise {
                guard let group = muscleGroup(exercise.muscle, name: exercise.displayName) else { continue }
                counts[group, default: 0] += workingSets(exercise).count
            }
        }
        return ["胸", "背", "肩", "腿臀", "手臂", "核心"].map { MuscleLoad(group: $0, sets: counts[$0] ?? 0) }
    }

    static func proteinSuggestion(gap: Double) -> String {
        guard gap >= 8 else { return "蛋白够了" }
        if gap <= 20 { return "加 \(Int((gap / 6.5).rounded(.up))) 个鸡蛋就能补齐 \(Int(gap.rounded())) g 蛋白" }
        if gap <= 45 { return "补一份约 \(Int((gap / 0.23 / 10).rounded(.up)) * 10) g 的鸡胸肉（≈ \(Int(gap.rounded())) g 蛋白）" }
        return "还差 \(Int(gap.rounded())) g 蛋白：一份鸡胸 + 一杯牛奶 + 两个鸡蛋"
    }

    static func fmt(_ v: Double) -> String {
        v.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(v)) : String(format: "%.1f", v)
    }

    struct WeekCompare {
        let trainingDays: (Int, Int)
        let sets: (Int, Int)
        let avgCalories: (Double?, Double?)
        let avgWeight: (Double?, Double?)
        let weightEntries: (Int, Int)
        let avgWater: (Double?, Double?)
    }

    @MainActor
    static func weekCompare(store: AppStore, endingOn end: Date) -> WeekCompare {
        let calendar = ClubDates.calendar
        func window(_ offset: Int) -> (Int, Int, Double?, Double?, Int, Double?) {
            var trainingDays = 0, sets = 0, mealDays = 0, weightN = 0, waterN = 0
            var kcal = 0.0, weight = 0.0, water = 0.0
            for back in 0..<7 {
                guard let day = calendar.date(byAdding: .day, value: -(back + offset), to: end),
                      let log = store.state.days[ClubDates.key(day)] else { continue }
                let done = log.exercises.flatMap(\.sets).filter(\.validCompletion)
                if !done.isEmpty { trainingDays += 1 }
                sets += log.exercises.filter { !$0.isCardioExercise }.flatMap(\.sets).filter { $0.validCompletion && $0.setKind != .warmup }.count
                if !log.meals.isEmpty { mealDays += 1; kcal += log.calories }
                if let kg = log.bodyWeight?.kilograms, kg > 0 { weightN += 1; weight += kg }
                if let ml = log.diet218?.total, ml > 0 { waterN += 1; water += Double(ml) }
            }
            return (
                trainingDays,
                sets,
                mealDays > 0 ? kcal / Double(mealDays) : nil,
                weightN > 0 ? weight / Double(weightN) : nil,
                weightN,
                waterN > 0 ? water / Double(waterN) : nil
            )
        }
        let this = window(0), last = window(7)
        return WeekCompare(trainingDays: (this.0, last.0), sets: (this.1, last.1), avgCalories: (this.2, last.2),
                           avgWeight: (this.3, last.3), weightEntries: (this.4, last.4), avgWater: (this.5, last.5))
    }

    struct PaceResult {
        let verdict: String
        let advice: String?
        let projection: String?
        /// 建议的每日热量调整（kcal，正数 = 加）；速度正好或数据不够时为 nil。
        let kcalDelta: Int?
    }

    /// 体重速度 vs 目标速度（每周占体重的百分比）。
    static func weightPace(compare: WeekCompare, direction: NutritionDirection, targetKg: Double?) -> PaceResult {
        guard compare.weightEntries.0 >= 3, compare.weightEntries.1 >= 3,
              let now = compare.avgWeight.0, let before = compare.avgWeight.1, before > 0 else {
            let missing = max(0, 3 - compare.weightEntries.0) + max(0, 3 - compare.weightEntries.1)
            return PaceResult(verdict: "体重记录还不够算速度",
                              advice: missing > 0 ? "这周和上周各称 3 次以上（还差约 \(missing) 次），就能看出变化快慢" : nil,
                              projection: nil, kcalDelta: nil)
        }
        let change = now - before
        let pct = change / before * 100
        var verdict = "7 日均值 \(String(format: "%+.1f kg", change))（\(String(format: "%+.2f%%", pct))/周）"
        var advice: String?
        var delta: Int?
        switch direction {
        case .deficit:
            if pct > -0.4 { verdict += "，掉得偏慢"; advice = "每天再少 150 kcal，或多走 3000 步"; delta = -150 }
            else if pct < -1.0 { verdict += "，掉得偏快"; advice = "每天加回 150 kcal，避免掉肌肉"; delta = 150 }
            else { verdict += "，速度正好（目标约 −0.5%～−1%/周）" }
        case .surplus:
            if pct < 0.15 { verdict += "，涨得偏慢"; advice = "每天再加 150 kcal（比如一根香蕉 + 一杯牛奶）"; delta = 150 }
            else if pct > 0.6 { verdict += "，涨得偏快"; advice = "每天少 150 kcal，脂肪会涨得慢一些"; delta = -150 }
            else { verdict += "，速度正好（目标约 +0.25%～+0.5%/周）" }
        case .maintain:
            if abs(pct) > 0.5 {
                verdict += "，波动偏大"
                advice = pct > 0 ? "每天少 100 kcal 左右" : "每天多 100 kcal 左右"
                delta = pct > 0 ? -100 : 100
            } else { verdict += "，稳定" }
        }
        var projection: String?
        if let targetKg, targetKg > 0, abs(change) >= 0.05 {
            let remaining = targetKg - now
            if abs(remaining) < 0.3 {
                projection = "已经在目标体重附近"
            } else if remaining * change > 0 {
                let weeks = Int((remaining / change).rounded(.up))
                if weeks <= 104 { projection = "照这个节奏，约 \(weeks) 周到目标体重 \(fmt(targetKg)) kg" }
            } else {
                projection = "现在的方向离目标体重 \(fmt(targetKg)) kg 越来越远"
            }
        }
        return PaceResult(verdict: verdict, advice: advice, projection: projection, kcalDelta: delta)
    }

    struct LiftTrend: Identifiable {
        let id = UUID()
        let name: String
        /// 最近 4 周每周的最佳估算 1RM（老 → 新），没练的那周为 nil。
        let weekly: [Double?]
        var change: Double? {
            guard let first = weekly.compactMap({ $0 }).first, let last = weekly.compactMap({ $0 }).last, weekly.compactMap({ $0 }).count >= 2 else { return nil }
            return last - first
        }
    }

    /// 近 4 周练得最多的 3 个力量动作，每周的最佳估算 1RM。
    @MainActor
    static func liftTrends(store: AppStore, endingOn end: Date) -> [LiftTrend] {
        let calendar = ClubDates.calendar
        var bestByName: [String: [Int: Double]] = [:]
        var countByName: [String: Int] = [:]
        for back in 0..<28 {
            guard let day = calendar.date(byAdding: .day, value: -back, to: end),
                  let log = store.state.days[ClubDates.key(day)] else { continue }
            let week = 3 - back / 7
            for exercise in log.exercises where !exercise.isCardioExercise {
                let sets = workingSets(exercise).filter { $0.weight > 0 }
                guard let best = sets.map({ e1rm($0.weight, $0.reps) }).max() else { continue }
                let name = exercise.displayName
                countByName[name, default: 0] += 1
                bestByName[name, default: [:]][week] = max(bestByName[name]?[week] ?? 0, best)
            }
        }
        return countByName
            .filter { $0.value >= 2 }
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .prefix(3)
            .map { name, _ in LiftTrend(name: name, weekly: (0..<4).map { bestByName[name]?[$0] }) }
    }
}

private struct BojiInsightCard<Content: View>: View {
    let title: String
    var trailing: String? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                Spacer()
                if let trailing {
                    Text(trailing)
                        .font(.system(size: 13).monospacedDigit())
                        .foregroundStyle(BojiColor.textTertiary)
                }
            }
            content()
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: ListMetrics.cardCornerRadius, style: .continuous))
    }
}

private struct BojiMuscleBars: View {
    let loads: [BojiReportInsights.MuscleLoad]
    /// 单日模式：按当天最多的部位等比例画，不画「每周 10–20 组」的推荐带。
    var daily = false
    var body: some View {
        if daily { dailyBody } else { weeklyBody }
    }
    private var dailyBody: some View {
        let maxSets = max(1, loads.map(\.sets).max() ?? 1)
        return VStack(spacing: 9) {
            ForEach(loads) { load in
                HStack(spacing: 10) {
                    Text(load.group)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(BojiColor.textPrimary)
                        .frame(width: 34, alignment: .leading)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.primary.opacity(0.07))
                            Capsule().fill(DataPalette134.color(load.group).gradient)
                                .frame(width: max(6, geo.size.width * Double(load.sets) / Double(maxSets)))
                        }
                    }
                    .frame(height: 10)
                    Text("\(load.sets) 组")
                        .font(.system(size: 13).monospacedDigit())
                        .foregroundStyle(BojiColor.textSecondary)
                        .frame(width: 44, alignment: .trailing)
                }
            }
        }
    }
    private var weeklyBody: some View {
        VStack(spacing: 9) {
            ForEach(loads) { load in
                HStack(spacing: 10) {
                    Text(load.group)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(BojiColor.textPrimary)
                        .frame(width: 34, alignment: .leading)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.primary.opacity(0.07))
                            // 10–20 组的推荐带
                            Capsule().fill(BojiColor.emerald.opacity(0.14))
                                .frame(width: geo.size.width * 0.4)
                                .offset(x: geo.size.width * 0.4)
                            Capsule().fill(load.status == "合适" ? BojiColor.emerald : (load.status == "偏多" ? Color.orange : BojiColor.inkPrimary.opacity(0.55)))
                                .frame(width: max(load.sets > 0 ? 6 : 0, geo.size.width * min(1, Double(load.sets) / 25)))
                        }
                    }
                    .frame(height: 8)
                    Text("\(load.sets) 组")
                        .font(.system(size: 13).monospacedDigit())
                        .foregroundStyle(BojiColor.textSecondary)
                        .frame(width: 44, alignment: .trailing)
                }
            }
            Text("浅绿色是每周 10–20 组的推荐区间")
                .font(.system(size: 13))
                .foregroundStyle(BojiColor.textTertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// 日报的干货区：一句定性 → 和上次比 → 本周各部位 → 吃得对不对 → 恢复 → 明天三件事（可以直接去做）。
struct BojiDailyInsightDeck: View {
    let date: Date
    /// 只显示哪些块：verdict / lifts / muscles / nutrition / recovery / todos。日报新版按块拆开排版。
    var sections: Set<String> = ["verdict", "lifts", "muscles", "nutrition", "recovery", "todos"]
    /// 服务端给了「明天三件事」就用服务端的，不再本地拼。
    var serverTodos: [String]? = nil
    @EnvironmentObject private var store: AppStore
    @State private var showMeal = false
    @State private var showWeight = false

    private enum TodoAction { case meal, weight, none }
    private struct Todo: Identifiable {
        let id = UUID()
        let text: String
        let action: TodoAction
    }

    var body: some View {
        let log = store.log(for: date)
        let lifts = BojiReportInsights.lifts(store: store, date: date)
        // 日报里看的是「今天」各部位（原来统计的是周一到今天，标题却在日报里，用户会以为是今天练的）。
        let loads = BojiReportInsights.weekMuscleLoad(store: store, endingOn: date, days: 1)
        let target = store.reportNutritionTarget(on: date) ?? NutritionTarget.estimate(store.state.profile)
        let isToday = ClubDates.calendar.isDateInToday(date)
        let energy = target.energyStatus(intake: log.calories, dayIsOver: !isToday)
        let proteinGap = max(0, target.targetProteinGrams - log.protein)
        let recovery = recoveryStatus(log: log)
        let verdict = dayVerdict(log: log, lifts: lifts, energy: energy, proteinGap: proteinGap, isToday: isToday)
        VStack(alignment: .leading, spacing: 14) {
            if sections.contains("verdict") {
            VStack(alignment: .leading, spacing: 6) {
                Text(verdict.title)
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                Text(verdict.reason)
                    .font(.system(size: 15))
                    .foregroundStyle(BojiColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 4)
            }

            if sections.contains("lifts"), !lifts.isEmpty {
                BojiInsightCard(title: "和上次比", trailing: lifts.contains(where: \.isPR) ? "有新纪录" : nil) {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(lifts) { lift in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(alignment: .firstTextBaseline, spacing: 6) {
                                    Text(lift.name)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(BojiColor.textPrimary)
                                        .lineLimit(1)
                                    if lift.isPR {
                                        Text("PR")
                                            .font(.system(size: 11, weight: .heavy))
                                            .foregroundStyle(BojiColor.invertedInk)
                                            .padding(.horizontal, 6).padding(.vertical, 1)
                                            .background(BojiColor.inkPrimary, in: Capsule())
                                    }
                                    Spacer()
                                    if let d = lift.delta1RM, abs(d) >= 0.3 {
                                        Text((d > 0 ? "+" : "") + String(format: "%.1f kg", d))
                                            .font(.system(size: 13, weight: .semibold).monospacedDigit())
                                            .foregroundStyle(d > 0 ? BojiColor.emerald : Color.orange)
                                    }
                                }
                                Text(liftLine(lift))
                                    .font(.system(size: 13).monospacedDigit())
                                    .foregroundStyle(BojiColor.textSecondary)
                                Text(lift.next)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(BojiColor.textPrimary)
                            }
                        }
                        Text("按估算 1RM 比较，所有组做满再加重")
                            .font(.system(size: 13))
                            .foregroundStyle(BojiColor.textTertiary)
                    }
                }
            }
            if sections.contains("muscles"), loads.contains(where: { $0.sets > 0 }) {
                BojiInsightCard(title: isToday ? "今天各部位" : "当天各部位", trailing: "有效组数") {
                    BojiMuscleBars(loads: loads.filter { $0.sets > 0 }, daily: true)
                }
            }
            if sections.contains("nutrition") {
            BojiInsightCard(title: "吃得对不对", trailing: target.directionBadge) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(log.calories > 0 ? energy.line : "这天还没有饮食记录")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(energy.tone == .warn ? Color.orange : BojiColor.textPrimary)
                    Text("蛋白 \(Int(log.protein.rounded())) / \(Int(target.targetProteinGrams.rounded())) g  " + BojiReportInsights.proteinSuggestion(gap: proteinGap))
                        .font(.system(size: 13))
                        .foregroundStyle(BojiColor.textSecondary)
                    if let heaviest = log.meals.max(by: { $0.calories < $1.calories }), log.meals.count >= 2, heaviest.calories > log.calories * 0.45 {
                        Text("「\(heaviest.name)」占了这天 \(Int((heaviest.calories / max(1, log.calories) * 100).rounded()))% 的热量")
                            .font(.system(size: 13))
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                }
            }
            }
            if sections.contains("recovery"), let recovery {
                BojiInsightCard(title: "恢复", trailing: "和你近 14 天比") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Circle().fill(recovery.color).frame(width: 10, height: 10)
                            Text(recovery.advice)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(BojiColor.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        ForEach(recovery.lines, id: \.self) { line in
                            Text(line)
                                .font(.system(size: 13).monospacedDigit())
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                    }
                }
            }
            let weekLoads = BojiReportInsights.weekMuscleLoad(store: store, endingOn: date)
            let localTodos = tomorrowTodos(lifts: lifts, loads: weekLoads, proteinGap: proteinGap, target: target, log: log, recovery: recovery)
            let todos: [Todo] = (serverTodos?.isEmpty == false)
                ? serverTodos!.prefix(3).map { text in
                    Todo(text: text, action: text.contains("餐") || text.contains("蛋白") || text.contains("吃") ? .meal : (text.contains("体重") || text.contains("称") ? .weight : .none))
                }
                : localTodos
            if sections.contains("todos"), !todos.isEmpty {
                BojiInsightCard(title: isToday ? "明天三件事" : "接下来三件事") {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(todos.enumerated()), id: \.element.id) { index, item in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text("\(index + 1)")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(BojiColor.textTertiary)
                                    .frame(width: 14)
                                Text(item.text)
                                    .font(.system(size: 15))
                                    .foregroundStyle(BojiColor.textPrimary)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 6)
                                switch item.action {
                                case .meal:
                                    Button("记一餐") { BojiHaptics.tick(); showMeal = true }
                                        .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .small))
                                case .weight:
                                    Button("称体重") { BojiHaptics.tick(); showWeight = true }
                                        .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .small))
                                case .none:
                                    EmptyView()
                                }
                            }
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $showMeal) { MealEditorView(date: Date(), initialEntryMode: "photo") }
        .sheet(isPresented: $showWeight) { BodyWeightEntrySheet(date: Date()) }
    }

    private func liftLine(_ lift: BojiReportInsights.Lift) -> String {
        let today = "\(BojiReportInsights.fmt(lift.todayWeight)) kg × \(lift.todayReps)"
        guard let prev = lift.previous else { return "这次 \(today)  第一次记录这个动作" }
        return "这次 \(today) ← \(ReportLibraryView.friendlyDate(prev.dateKey)) \(BojiReportInsights.fmt(prev.weight)) kg × \(prev.reps)"
    }

    /// 一句话定性：推进日 / 维持日 / 欠账日 / 恢复日。
    private func dayVerdict(log: DayLog, lifts: [BojiReportInsights.Lift], energy: NutritionEnergyStatus, proteinGap: Double, isToday: Bool) -> (title: String, reason: String) {
        let doneSets = log.exercises.flatMap(\.sets).filter(\.validCompletion).count
        let planned = !log.exercises.isEmpty
        if let pr = lifts.first(where: \.isPR) {
            return ("推进日", "\(pr.name) 打破了自己的纪录。")
        }
        if let up = lifts.filter({ ($0.delta1RM ?? 0) > 0.3 }).max(by: { ($0.delta1RM ?? 0) < ($1.delta1RM ?? 0) }) {
            return ("推进日", "\(up.name) 比上次强了 \(String(format: "%.1f", up.delta1RM ?? 0)) kg（估算 1RM）。")
        }
        if planned && doneSets == 0 && !isToday {
            return ("欠账日", "计划了训练但没有完成记录，下次训练优先补上落下的部位。")
        }
        if doneSets > 0 {
            if energy.tone == .warn || proteinGap > 30 {
                return ("维持日", "练了 \(doneSets) 组，但\(proteinGap > 30 ? "蛋白还差 \(Int(proteinGap.rounded())) g" : "热量没在目标区间")，进步会慢一点。")
            }
            return ("维持日", "练了 \(doneSets) 组，吃得也在目标里，稳稳往前。")
        }
        if !planned {
            return ("恢复日", log.calories > 0 ? "没有安排训练，\(energy.line)。" : "没有安排训练，记得吃够蛋白、睡够觉。")
        }
        return ("还在进行", "今天的训练还没开始，练完再来看。")
    }

    private struct Recovery {
        let color: Color
        let advice: String
        let lines: [String]
        let level: Int
    }

    /// 睡眠、静息心率、HRV 和自己前 14 天的平均比；没有健康数据就不显示。
    private func recoveryStatus(log: DayLog) -> Recovery? {
        guard let health = log.health else { return nil }
        let calendar = ClubDates.calendar
        var sleeps: [Double] = [], rhrs: [Double] = [], hrvs: [Double] = []
        for back in 1...14 {
            guard let day = calendar.date(byAdding: .day, value: -back, to: date),
                  let h = store.state.days[ClubDates.key(day)]?.health else { continue }
            if let v = (h.nightSleep ?? h.sleep)?.value, v > 0 { sleeps.append(v) }
            if let v = h.restingHeartRate?.value, v > 0 { rhrs.append(v) }
            if let v = h.hrvSDNN?.value, v > 0 { hrvs.append(v) }
        }
        func avg(_ a: [Double]) -> Double? { a.count >= 4 ? a.reduce(0, +) / Double(a.count) : nil }
        var lines: [String] = []
        var flags = 0
        if let sleep = (health.nightSleep ?? health.sleep)?.value, sleep > 0 {
            if let base = avg(sleeps) {
                lines.append("睡眠 \(String(format: "%.1f", sleep)) 小时（平时 \(String(format: "%.1f", base))）")
                if sleep < base - 0.75 || sleep < 6 { flags += 1 }
            } else {
                lines.append("睡眠 \(String(format: "%.1f", sleep)) 小时")
                if sleep < 6 { flags += 1 }
            }
        }
        if let rhr = health.restingHeartRate?.value, rhr > 0 {
            if let base = avg(rhrs) {
                lines.append("静息心率 \(Int(rhr.rounded())) bpm（平时 \(Int(base.rounded()))）")
                if rhr > base + 5 { flags += 1 }
            } else {
                lines.append("静息心率 \(Int(rhr.rounded())) bpm")
            }
        }
        if let hrv = health.hrvSDNN?.value, hrv > 0 {
            if let base = avg(hrvs) {
                lines.append("HRV \(Int(hrv.rounded())) ms（平时 \(Int(base.rounded()))）")
                if hrv < base * 0.85 { flags += 1 }
            } else {
                lines.append("HRV \(Int(hrv.rounded())) ms")
            }
        }
        guard !lines.isEmpty else { return nil }
        switch flags {
        case 0: return Recovery(color: BojiColor.emerald, advice: "恢复得不错，接下来可以按计划强度练。", lines: lines, level: 0)
        case 1: return Recovery(color: Color.orange, advice: "恢复一般：主项留 1–2 次余力，或少做一组。", lines: lines, level: 1)
        default: return Recovery(color: Color.red, advice: "恢复不足：换成轻松有氧或拉伸，别冲重量。", lines: lines, level: 2)
        }
    }

    private func tomorrowTodos(lifts: [BojiReportInsights.Lift], loads: [BojiReportInsights.MuscleLoad], proteinGap: Double, target: NutritionTarget, log: DayLog, recovery: Recovery?) -> [Todo] {
        var items: [Todo] = []
        if let recovery, recovery.level >= 2 {
            items.append(Todo(text: "先恢复：今晚早点睡，下次训练降一档强度", action: .none))
        }
        if let lagging = loads.filter({ $0.group != "核心" }).min(by: { $0.sets < $1.sets }), lagging.sets < 10 {
            items.append(Todo(text: "本周\(lagging.group)只练了 \(lagging.sets) 组，下次训练优先安排", action: .none))
        }
        if proteinGap >= 15 {
            items.append(Todo(text: "蛋白目标 \(Int(target.targetProteinGrams.rounded())) g，早餐先吃够 30 g", action: .meal))
        } else if target.direction == .surplus, log.calories > 0, log.calories < target.caloriesMin {
            items.append(Todo(text: "加一顿加餐，把热量吃进盈余区间", action: .meal))
        }
        if log.bodyWeight?.kilograms == nil {
            items.append(Todo(text: "起床空腹称一次体重", action: .weight))
        }
        if let first = lifts.first, items.count < 3 {
            items.append(Todo(text: "\(first.name)：\(first.next)", action: .none))
        }
        return Array(items.prefix(3))
    }
}

/// 周报的干货区：本周 vs 上周 → 体重速度 vs 目标速度（附预测与可采纳的热量调整）→ 主项力量 4 周走势 → 各部位周组数。
struct BojiWeeklyInsightDeck: View {
    let endDate: Date
    @EnvironmentObject private var store: AppStore
    @State private var confirmAdjust = false
    @State private var adjustResult: String?

    var body: some View {
        let compare = BojiReportInsights.weekCompare(store: store, endingOn: endDate)
        let target = store.reportNutritionTarget(on: endDate) ?? NutritionTarget.estimate(store.state.profile)
        let targetKg = store.state.profile.targetWeightKg
        let pace = BojiReportInsights.weightPace(compare: compare, direction: target.direction, targetKg: targetKg)
        let previousEnd = ClubDates.calendar.date(byAdding: .day, value: -7, to: endDate) ?? endDate
        let previousPace = BojiReportInsights.weightPace(compare: BojiReportInsights.weekCompare(store: store, endingOn: previousEnd), direction: target.direction, targetKg: targetKg)
        // 连续两周往同一个方向偏离，才建议改热量（单周波动不改）。
        let sustained: Int? = {
            guard let a = pace.kcalDelta, let b = previousPace.kcalDelta, (a > 0) == (b > 0) else { return nil }
            return a
        }()
        let loads = BojiReportInsights.weekMuscleLoad(store: store, endingOn: endDate, days: 7)
        let trends = BojiReportInsights.liftTrends(store: store, endingOn: endDate)
        VStack(alignment: .leading, spacing: 14) {
            BojiInsightCard(title: "本周 vs 上周") {
                VStack(spacing: 10) {
                    compareRow("训练天数", "\(compare.trainingDays.0) 天", "\(compare.trainingDays.1) 天", better: compare.trainingDays.0 >= compare.trainingDays.1)
                    compareRow("有效组数", "\(compare.sets.0) 组", "\(compare.sets.1) 组", better: compare.sets.0 >= compare.sets.1)
                    compareRow("日均热量", compare.avgCalories.0.map { "\(Int($0.rounded()))" } ?? "—", compare.avgCalories.1.map { "\(Int($0.rounded()))" } ?? "—", better: nil)
                    if compare.avgWater.0 != nil || compare.avgWater.1 != nil {
                        compareRow(
                            "日均饮水",
                            compare.avgWater.0.map { "\(Int($0.rounded())) ml" } ?? "—",
                            compare.avgWater.1.map { "\(Int($0.rounded())) ml" } ?? "—",
                            better: (compare.avgWater.0 ?? 0) >= (compare.avgWater.1 ?? 0)
                        )
                    }
                    compareRow("体重均值", compare.avgWeight.0.map { BojiReportInsights.fmt(($0 * 10).rounded() / 10) + " kg" } ?? "—", compare.avgWeight.1.map { BojiReportInsights.fmt(($0 * 10).rounded() / 10) + " kg" } ?? "—", better: nil)
                }
            }
            BojiInsightCard(title: "体重速度", trailing: target.directionBadge) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(pace.verdict)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let advice = pace.advice {
                        Text("建议：\(advice)。")
                            .font(.system(size: 13))
                            .foregroundStyle(BojiColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let projection = pace.projection {
                        Text(projection)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(BojiColor.textPrimary)
                    }
                    if let delta = sustained, target.generalGuidanceOnly != true {
                        let newCalories = Int((target.targetCaloriesMid + Double(delta)).rounded())
                        Divider()
                        Text("已经连续两周\(delta > 0 ? "偏慢" : "偏快")。建议每日热量 \(Int(target.targetCaloriesMid.rounded())) → \(newCalories) kcal。")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(BojiColor.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("采纳这个调整") {
                            BojiHaptics.tick()
                            confirmAdjust = true
                        }
                        .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .small))
                        .confirmationDialog("把每日热量改成 \(newCalories) kcal？", isPresented: $confirmAdjust, titleVisibility: .visible) {
                            Button("采纳") { adopt(target: target, delta: delta) }
                            Button("先不改", role: .cancel) {}
                        } message: {
                            Text("蛋白和脂肪目标不变，碳水跟着调整。随时可以在「饮食目标」里改回自动。")
                        }
                    }
                    if let adjustResult {
                        Text(adjustResult)
                            .font(.system(size: 13))
                            .foregroundStyle(BojiColor.emerald)
                    }
                }
            }
            if !trends.isEmpty {
                BojiInsightCard(title: "主项力量走势", trailing: "近 4 周  估算 1RM") {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(trends) { trend in
                            HStack(spacing: 10) {
                                Text(trend.name)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(BojiColor.textPrimary)
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                BojiTrendBars(values: trend.weekly)
                                    .frame(width: 72, height: 24)
                                Text(trend.change.map { ($0 >= 0 ? "+" : "") + String(format: "%.1f", $0) + " kg" } ?? "—")
                                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                                    .foregroundStyle((trend.change ?? 0) >= 0 ? BojiColor.emerald : Color.orange)
                                    .frame(width: 70, alignment: .trailing)
                            }
                        }
                    }
                }
            }
            BojiInsightCard(title: "这 7 天各部位") {
                BojiMuscleBars(loads: loads)
            }
        }
    }

    private func adopt(target: NutritionTarget, delta: Int) {
        let calories = (target.targetCaloriesMid + Double(delta)).rounded()
        let protein = target.targetProteinGrams.rounded()
        let fat = target.targetFatGrams.rounded()
        let carbs = max(30, ((calories - protein * 4 - fat * 9) / 4).rounded())
        if store.saveCustomNutritionTarget(calories: calories, protein: protein, carbs: carbs, fat: fat) {
            adjustResult = "已改为每日 \(Int(calories)) kcal"
            BojiHaptics.success()
        } else {
            adjustResult = store.takeMessage(fallback: "没能保存，请稍后再试。")
        }
    }

    private func compareRow(_ label: String, _ now: String, _ before: String, better: Bool?) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 13))
                .foregroundStyle(BojiColor.textSecondary)
            Spacer()
            Text(before)
                .font(.system(size: 13).monospacedDigit())
                .foregroundStyle(BojiColor.textTertiary)
            Image(systemName: "arrow.right")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(BojiColor.textTertiary)
            Text(now)
                .font(.system(size: 15, weight: .semibold).monospacedDigit())
                .foregroundStyle(better == false ? Color.orange : BojiColor.textPrimary)
                .frame(minWidth: 64, alignment: .trailing)
        }
    }
}

/// 4 根小柱：每周一个值，没练的那周留空。
private struct BojiTrendBars: View {
    let values: [Double?]
    var body: some View {
        let known = values.compactMap { $0 }
        let low = (known.min() ?? 0) * 0.92
        let high = max(low + 1, known.max() ?? 1)
        GeometryReader { geo in
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                    let ratio = value.map { ($0 - low) / (high - low) } ?? 0
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(value == nil ? Color.primary.opacity(0.08) : (index == values.count - 1 ? BojiColor.inkPrimary : BojiColor.inkPrimary.opacity(0.35)))
                        .frame(height: value == nil ? 3 : max(4, geo.size.height * ratio))
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .accessibilityHidden(true)
    }
}


// MARK: - 日报 v3 组件
// 设计原则：先数字和图形、后文字；每块都有图标和一句结论；能跳转的地方直接给按钮。

struct BojiReportSectionHeader: View {
    let title: String
    let symbol: String
    let tint: Color
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(tint.gradient, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            Text(title)
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(BojiColor.textPrimary)
            Spacer()
        }
        .padding(.top, 10)
        .padding(.horizontal, 2)
        .accessibilityAddTraits(.isHeader)
    }
}




/// 今日训练表格：动作 | 组 | 最佳组 | 容量，附和上次比的变化与 PR；下方容量条形图。
struct BojiReportTrainingTable: View {
    /// 拆成独立函数，避免 Text 里的字符串拼接让编译器类型推断超时。
    static func deltaLine(_ delta: Double, next: String?) -> String {
        let sign: String = delta > 0 ? "+" : ""
        var line: String = "比上次 " + sign + String(format: "%.1f", delta) + " kg（估算 1RM）"
        if let next { line += "  " + next }
        return line
    }
    let date: Date
    @EnvironmentObject private var store: AppStore
    @Environment(\.bojiTheme) private var theme

    private struct Row: Identifiable {
        let id: UUID
        let name: String
        let cardio: Bool
        let done: Int
        let total: Int
        let best: String
        let volume: Double
        let extra: String
        let delta: Double?
        let pr: Bool
        let next: String?
    }

    private var rows: [Row] {
        let log = store.log(for: date)
        let lifts = Dictionary(BojiReportInsights.lifts(store: store, date: date).map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        return log.exercises.map { ex in
            let doneSets = ex.sets.filter(\.validCompletion)
            if ex.isCardioExercise {
                let secs = doneSets.reduce(0) { $0 + ($1.durationSeconds ?? 0) }
                let km = doneSets.reduce(0.0) { $0 + ($1.distanceKM ?? 0) }
                let best = secs > 0 ? "\(max(1, secs / 60)) 分钟" : "—"
                return Row(id: ex.id, name: ex.displayName, cardio: true, done: doneSets.count, total: ex.sets.count, best: best, volume: 0,
                           extra: km > 0 ? String(format: "%.2f km", km) : "", delta: nil, pr: false, next: nil)
            }
            let working = doneSets.filter { $0.durationSeconds == nil }
            let top = working.max { BojiReportInsights.e1rm($0.weight, $0.reps) < BojiReportInsights.e1rm($1.weight, $1.reps) }
            let unit = ex.effectiveWeightUnit
            let best = top.map { $0.weight > 0 ? "\(unit.formatDisplay($0.weight))\(unit == .lbs ? "lb" : "")×\($0.reps)" : "\($0.reps) 次" }
                ?? (doneSets.first?.durationSeconds.map { "\($0) 秒" } ?? "—")
            let lift = lifts[ex.displayName]
            return Row(id: ex.id, name: ex.displayName, cardio: false, done: doneSets.count, total: ex.sets.count, best: best,
                       volume: ex.totalVolume, extra: "", delta: lift?.delta1RM, pr: lift?.isPR == true, next: lift?.next)
        }
    }

    var body: some View {
        let items = rows
        let accent = theme.kind == .minimalLab ? DataPalette134.blue : theme.accent
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("动作").frame(maxWidth: .infinity, alignment: .leading)
                Text("组").frame(width: 40)
                Text("最佳").frame(width: 72)
                Text("容量").frame(width: 58, alignment: .trailing)
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(BojiColor.textTertiary)
            .padding(.horizontal, 14).padding(.vertical, 10)
            ForEach(items) { row in
                Divider().overlay(BojiColor.divider).padding(.leading, 14)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        HStack(spacing: 5) {
                            Image(systemName: row.cardio ? "figure.run" : "dumbbell")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(row.done == row.total && row.total > 0 ? accent : BojiColor.textTertiary)
                            Text(row.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(BojiColor.textPrimary).lineLimit(1)
                            if row.pr {
                                Text("PR").font(.system(size: 9, weight: .heavy)).foregroundStyle(BojiColor.invertedInk)
                                    .padding(.horizontal, 5).padding(.vertical, 1).background(BojiColor.aiGold, in: Capsule())
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Text("\(row.done)/\(row.total)").frame(width: 40)
                            .foregroundStyle(row.done < row.total ? Color.orange : BojiColor.textSecondary)
                        Text(row.best).frame(width: 72).lineLimit(1).minimumScaleFactor(0.75)
                        Text(row.cardio ? row.extra : (row.volume > 0 ? row.volume.formatted(.number.precision(.fractionLength(0))) : "—"))
                            .frame(width: 58, alignment: .trailing).lineLimit(1).minimumScaleFactor(0.75)
                    }
                    .font(.system(size: 13).monospacedDigit())
                    .foregroundStyle(BojiColor.textSecondary)
                    if let delta = row.delta, abs(delta) >= 0.3 {
                        Text(Self.deltaLine(delta, next: row.next))
                            .font(.system(size: 11))
                            .foregroundStyle(delta > 0 ? BojiColor.emerald : Color.orange)
                            .padding(.leading, 15)
                    } else if let next = row.next {
                        Text(next).font(.system(size: 11)).foregroundStyle(BojiColor.textTertiary).padding(.leading, 15)
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
            }
            let volumes = items.filter { $0.volume > 0 }
            if volumes.count >= 2 {
                Divider().overlay(BojiColor.divider)
                VStack(alignment: .leading, spacing: 8) {
                    Text("各动作容量（kg）").font(.system(size: 13, weight: .semibold)).foregroundStyle(BojiColor.textSecondary)
                    let maxV = volumes.map(\.volume).max() ?? 1
                    ForEach(volumes) { row in
                        HStack(spacing: 8) {
                            Text(row.name).font(.system(size: 11)).foregroundStyle(BojiColor.textSecondary).lineLimit(1).frame(width: 88, alignment: .leading)
                            GeometryReader { geo in
                                Capsule().fill(accent.gradient).frame(width: max(6, geo.size.width * row.volume / maxV))
                            }
                            .frame(height: 9)
                            Text(row.volume.formatted(.number.precision(.fractionLength(0))))
                                .font(.system(size: 11).monospacedDigit()).foregroundStyle(BojiColor.textTertiary).frame(width: 46, alignment: .trailing)
                        }
                    }
                }
                .padding(14)
            }
        }
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: ListMetrics.cardCornerRadius, style: .continuous))
    }
}

/// 今日饮食画廊：每餐一张抠图（没有照片显示餐别图标）+ 餐别、名称、热量、三大营养素。
struct BojiReportMealGallery: View {
    let date: Date
    let log: DayLog
    @EnvironmentObject private var store: AppStore
    private let order = ["早餐", "上午加餐", "午餐", "下午加餐", "晚餐", "夜宵", "加餐"]

    private var meals: [Meal] {
        log.meals.sorted { (order.firstIndex(of: $0.category) ?? 9) < (order.firstIndex(of: $1.category) ?? 9) }
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 10) {
                ForEach(meals) { meal in card(meal) }
            }
            .padding(.horizontal, 2)
            .padding(.vertical, 2)
        }
    }

    private func symbol(_ category: String) -> String {
        if category.contains("早") { return "sunrise.fill" }
        if category.contains("午") { return "sun.max.fill" }
        if category.contains("晚") { return "moon.stars.fill" }
        if category.contains("夜") { return "moon.fill" }
        return "cup.and.saucer.fill"
    }

    private func card(_ meal: Meal) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous).fill(BojiColor.subtleSurface)
                if let data = store.photoData(for: meal) {
                    FoodCutoutView(data: data, backdrop: false, height: 104)
                } else {
                    Image(systemName: symbol(meal.category))
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(DataPalette134.carbs.opacity(0.7))
                }
            }
            .frame(width: 136, height: 112)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            HStack(spacing: 4) {
                Text(meal.category.isEmpty ? "餐食" : meal.category)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(DataPalette134.carbs)
                Spacer(minLength: 2)
                Text("\(Int(meal.calories.rounded())) kcal")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(BojiColor.textPrimary)
            }
            Text(meal.name.isEmpty ? "餐食" : meal.name)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(BojiColor.textPrimary)
                .lineLimit(1)
            HStack(spacing: 6) {
                macro("蛋", meal.protein, DataPalette134.protein)
                macro("碳", meal.carbs, DataPalette134.carbs)
                macro("脂", meal.fat, DataPalette134.fat)
            }
        }
        .padding(10)
        .frame(width: 156, alignment: .leading)
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func macro(_ label: String, _ grams: Double, _ tint: Color) -> some View {
        HStack(spacing: 2) {
            Circle().fill(tint).frame(width: 5, height: 5)
            Text("\(label)\(Int(grams.rounded()))").font(.system(size: 11).monospacedDigit()).foregroundStyle(BojiColor.textSecondary)
        }
    }
}


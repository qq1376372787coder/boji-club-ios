import SwiftUI

enum PlanExplanationRules {
    static func profileDiffers(_ snapshot: JSONValue?, from profile: MemberProfile, weightReference: JSONValue? = nil) -> Bool? {
        guard let snapshot, case .object(let before) = snapshot,
              let current = try? JSONValue.encode(profile.aiProfile),
              case .object(let after) = current else { return nil }
        let keys = ["age", "height", "weight", "goal", "experience", "venue", "daysPerWeek", "focus", "gender", "equipment", "equipmentOther", "sessionMinutes", "limitations", "trainingDays", "homeTrainingDays", "dailyActivity", "nutritionContext"]
        func normalized(_ value: JSONValue?) -> JSONValue {
            if value == nil || value == .string("") { return .null }
            return value ?? .null
        }
        return keys.contains { key in
            if key == "weight", let reference = PlanWeightReference.kilograms(weightReference), before[key] == .number(reference) { return false }
            if key == "dailyActivity" || key == "nutritionContext" {
                let fallback = JSONValue.string(key == "dailyActivity" ? "主要久坐" : "普通成人")
                let a = normalized(before[key]), b = normalized(after[key])
                return (a == .null ? fallback : a) != (b == .null ? fallback : b)
            }
            return normalized(before[key]) != normalized(after[key])
        }
    }

    static func sameStructure(_ before: [AIPlanSession], _ after: [AIPlanSession]) -> Bool {
        guard before.count == after.count else { return false }
        let left = before.sorted { $0.date < $1.date }, right = after.sorted { $0.date < $1.date }
        for (a, b) in zip(left, right) {
            guard a.date == b.date, a.exercises.count == b.exercises.count else { return false }
            for (x, y) in zip(a.exercises, b.exercises) {
                guard x.library_id == y.library_id, x.custom_id == y.custom_id,
                      x.custom_unit == y.custom_unit, x.rest_seconds == y.rest_seconds, x.name == y.name, x.sets.count == y.sets.count else { return false }
                for (s, t) in zip(x.sets, y.sets) {
                    guard s.reps == t.reps, s.durationSeconds == t.durationSeconds else { return false }
                    // The AI leaves loads unset; entering an actual load is not a new prescription.
                    if let weight = s.weight, Optional(weight) != t.weight { return false }
                }
            }
        }
        return true
    }

    static func originalSessions(_ sessions: [AIPlanSession], in cycle: TrainingCycle) -> [AIPlanSession] {
        sessions.filter { cycle.dates.contains($0.date) }
    }
    static func sessions(in cycle: TrainingCycle, days: [String: DayLog]) -> [AIPlanSession] {
        cycle.dates.compactMap { key in
            guard let day = days[key], !day.exercises.isEmpty else { return nil }
            return session(date: key, exercises: day.exercises)
        }
    }

    static func session(date: String, exercises: [Exercise]) -> AIPlanSession {
        AIPlanSession(date: date, label: "", exercises: exercises.map { exercise in
            AIPlanExercise(name: exercise.name, muscle: exercise.muscle,
                sets: exercise.sets.map { AIPlanSet(weight: $0.weight, reps: $0.reps, durationSeconds: $0.durationSeconds) },
                library_query: exercise.libraryQuery, library_id: exercise.libraryID,
                custom_id: exercise.customExerciseID, custom_unit: exercise.customUnit, rest_seconds: exercise.restSeconds)
        })
    }

    static func notice(profileChanged: Bool?, planChanged: Bool) -> String? {
        if planChanged { return "你已调整动作、组次或休息目标。以下说明对应生成时的原方案，请结合当前安排核对。" }
        if profileChanged == true { return "个人资料与生成时不同。以下说明保留原方案的依据，不会自动套用现在的资料。" }
        if profileChanged == nil { return "当前资料暂无法与生成时完整核对。以下说明对应生成时保存的方案。" }
        return nil
    }
}

struct PlanExplanationCard: View {
    let explanation: AIPlanExplanation
    var notice: String? = nil
    /// 生成这份计划的 AI 任务；传进来才会显示模型署名。
    var jobID: String? = nil
    @State private var expanded = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
        ClubCard {
            HStack(spacing: 10) {
                BojiBrandMark(size:24)
                    .foregroundStyle(LinearGradient(colors: [Color(red: 0.11, green: 0.31, blue: 0.85), Color(red: 0.43, green: 0.16, blue: 0.85), Color(red: 0.75, green: 0.09, blue: 0.36)], startPoint: .leading, endPoint: .trailing))
                Spacer()
                Image(systemName: "text.bubble").foregroundStyle(.secondary).accessibilityHidden(true)
            }
            Text(notice == nil ? "安排说明" : "原方案制定依据").bojiFont(.cardTitle).foregroundStyle(BojiColor.textPrimary)
            if let notice { Text(notice).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            ForEach(Array(explanation.summary.prefix(3).enumerated()), id: \.offset) { index, text in
                HStack(alignment: .top, spacing: 10) {
                    Text("\(index + 1)").font(.caption.monospacedDigit()).foregroundStyle(.secondary).padding(.top, 3)
                    Text(text).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                }
            }
            DisclosureGroup("查看完整安排依据", isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 20) {
                    Text("基于生成时的个人资料与原始计划。身体信息为自填背景，训练量与时间仍需结合实际执行核对。")
                        .font(.footnote).foregroundStyle(.secondary)
                    ForEach(explanation.sections) { reason in
                        VStack(alignment: .leading, spacing: 9) {
                            Text(reason.title).bojiFont(.cardTitle).foregroundStyle(BojiColor.textPrimary)
                            Text(reason.basis).font(.subheadline).foregroundStyle(.secondary)
                            Text(reason.detail).font(.body).lineSpacing(5)
                        }.fixedSize(horizontal: false, vertical: true)
                    }
                }.padding(.top, BojiSpace.workoutCardInset)
            }.font(.subheadline.weight(.semibold)).tint(.primary)
        }
        // 署名放在卡片外：它是备注，不是卡片内容。
        BojiAIJobModelBadge(jobID: jobID)
        }
    }
}

#if DEBUG
#endif

struct PlanDayPurposeView: View {
    let dateKey: String
    let day: DayLog
    @EnvironmentObject private var ai: AIService
    private var purpose: String? {
        guard let source = day.planCycle?.sourceJobID, let result = ai.job(source)?.result,
              result.explanation?.version == 1,
              let expected = result.sessions?.first(where: { $0.date == (day.movedFromDate ?? dateKey) }),
              let purpose = result.explanation?.sessions.first(where: { $0.date == (day.movedFromDate ?? dateKey) }) else { return nil }
        let current = PlanExplanationRules.session(date: day.movedFromDate ?? dateKey, exercises: day.trainingLog.exercises)
        return PlanExplanationRules.sameStructure([expected], [current]) ? purpose.purpose : nil
    }
    var body: some View {
        if let purpose {
            VStack(alignment: .leading, spacing: 7) {
                Text("本次训练的目的").font(.subheadline.weight(.semibold))
                Text(purpose).font(.subheadline).foregroundStyle(.secondary).lineSpacing(3)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(BojiSpace.workoutCardInset)
                .background(ClubUI.insetSurface, in: RoundedRectangle(cornerRadius: ClubUI.controlRadius, style: .continuous))
        }
    }
}

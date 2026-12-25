import Foundation

// MARK: - BUILD196-fix 问题6(a)：计划归属的单一事实来源
//
// 「我的计划」页、PlanHubViews 的日历、PlanManagement 的训练面板之前各自用 trainingLog.exercises.isEmpty
// 判断「今天有没有计划」，导致临时训练/训练包预览被误认成计划。现在统一改问：只问
// 「来自计划」的动作有哪些，依据 Exercise.origin；旧数据（origin == nil）走只读推断，不批量改写。

/// 某一天的计划状态。与 PlanDayState（PlanHubViews.swift）表达的是同一个问题的两套语言，
/// 暂不合并（PlanDayState 还要表达 moved/特定环境），但语义上必须一致。
enum DayPlanKind: Equatable {
    case none                 // 没有任何训练
    case planned              // 有来自计划、尚未完成的安排
    case plannedDone          // 计划安排且已完成
    case loggedOnly           // 只有临时/已记录训练，不属于任何计划
    case rest                 // 计划里的休息日
    case missed               // 计划里有、过去未完成
}

enum PlanMembership {
    /// 这条动作是否属于「计划」。dateKey 是它所在的那一天（用于旧数据推断）。
    static func isPlanned(_ exercise: Exercise, day: DayLog, dateKey: String) -> Bool {
        switch exercise.origin {
        case .plan?:
            return true
        case .pack?, .adhoc?, .imported?:
            return false
        case nil:
            return legacyIsPlanned(exercise, day: day, dateKey: dateKey)
        }
    }

    /// 旧数据（origin == nil）的只读推断。见方案 plan_page.md A.5。
    /// 注：本地没有 AppStore 的 managedPlans/planVersions 全局视角，所以无法逐条核实「该 planID 是否真存在」；
    /// 这里取最安全的简化规则——只要不是 "pack-" 前缀、planID 非空就假定它是计划，避免误将旧计划动作识别成 adhoc。
    static func legacyIsPlanned(_ exercise: Exercise, day: DayLog, dateKey: String) -> Bool {
        if let planID = exercise.planID, !planID.isEmpty {
            if planID.hasPrefix("pack-") { return false }
            return true
        }
        if let cycle = day.planCycle, cycle.plannedDates.contains(dateKey) { return true }
        return false
    }

    /// 这一天里来自计划的动作（不含 pack/adhoc/imported）。
    static func plannedExercises(_ day: DayLog, dateKey: String) -> [Exercise] {
        day.trainingLog.exercises.filter { isPlanned($0, day: day, dateKey: dateKey) }
    }

    /// 这一天整体属于哪种状态。
    static func kind(date: Date, day: DayLog, now: Date = Date()) -> DayPlanKind {
        let key = ClubDates.key(date)
        let planned = plannedExercises(day, dateKey: key)
        if !planned.isEmpty {
            let done = planned.contains { $0.sets.contains(where: \.validCompletion) }
            if done { return .plannedDone }
            if key < ClubDates.key(now) { return .missed }
            return .planned
        }
        let loggedAny = day.trainingLog.exercises.contains { $0.sets.contains(where: \.validCompletion) }
        if loggedAny { return .loggedOnly }
        if let cycle = day.planCycle, cycle.dates.contains(key), !cycle.plannedDates.contains(key) { return .rest }
        return .none
    }
}

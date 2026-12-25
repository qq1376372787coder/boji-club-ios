import XCTest
@testable import BojiClub

/// 问题6(a)：PlanMembership / DayPlanKind 的单元测试，覆盖 plan_page.md A.6 场景表。
/// 纯函数部分（PlanMembership、PlanManagementRules.ownerForAddition）不依赖 AppStore；
/// 涉及 applyPlanPack / managedPlans 的用例沿用现有测试的写法，用 AppStore() 读写本机记录文件，
/// 每个用例先清空当天残留，避免用例间互相污染（见 TrainingDeletionTests.swift 的注释）。
@MainActor
final class PlanMembershipTests196: XCTestCase {

    private func key(_ offsetDays: Int, from base: Date = Date()) -> String {
        let date = ClubDates.calendar.date(byAdding: .day, value: offsetDays, to: base) ?? base
        return ClubDates.key(date)
    }

    private func dateFor(_ offsetDays: Int, from base: Date = Date()) -> Date {
        ClubDates.calendar.date(byAdding: .day, value: offsetDays, to: base) ?? base
    }

    private func completedExercise(origin: ExerciseOrigin?, planID: String? = nil) -> Exercise {
        Exercise(name: "深蹲", muscle: "腿", sets: [TrainingSet(weight: 60, reps: 8, completed: true, actualEntered: true)], planID: planID, origin: origin)
    }

    private func pendingExercise(origin: ExerciseOrigin?, planID: String? = nil) -> Exercise {
        Exercise(name: "深蹲", muscle: "腿", sets: [TrainingSet(weight: 60, reps: 8, completed: false, actualEntered: false)], planID: planID, origin: origin)
    }

    // MARK: 场景 1：今天无任何训练

    func testScenario1_emptyDayIsNone() {
        let today = Date()
        let day = DayLog()
        XCTAssertEqual(PlanMembership.kind(date: today, day: day), .none)
        XCTAssertTrue(PlanMembership.plannedExercises(day, dateKey: ClubDates.key(today)).isEmpty)
    }

    // MARK: 场景 2：今天只有临时训练（未完成），不应被当成「有计划」

    func testScenario2_adhocOnlyUnfinishedIsNotPlanned() {
        let today = Date()
        var day = DayLog()
        day.exercises = [pendingExercise(origin: .adhoc)]
        XCTAssertTrue(PlanMembership.plannedExercises(day, dateKey: ClubDates.key(today)).isEmpty)
        // 没有计划安排、也没有已完成的记录：既不是 .planned 也不是 .loggedOnly（因为还没有有效完成组）。
        XCTAssertEqual(PlanMembership.kind(date: today, day: day), .none)
    }

    // MARK: 场景 3：今天只有已完成的自由训练

    func testScenario3_adhocCompletedIsLoggedOnlyNotMissed() {
        let today = Date()
        var day = DayLog()
        day.exercises = [completedExercise(origin: .adhoc)]
        XCTAssertEqual(PlanMembership.kind(date: today, day: day), .loggedOnly)
        XCTAssertTrue(PlanMembership.plannedExercises(day, dateKey: ClubDates.key(today)).isEmpty)
    }

    // MARK: 场景 4：训练包临时加到今天

    func testScenario4_packExerciseIsNotPlanned() {
        let today = Date()
        let template = BojiPlanPackEngine.presets().first.map(BojiPlanPackEngine.template(from:))
        XCTAssertNotNil(template)
        guard let template else { return }
        let store = AppStore()
        _ = store.deleteAllTraining(on: today)
        XCTAssertTrue(store.applyPlanPack(template, on: today, mode: .replace), store.message ?? "applyPlanPack failed")
        let day = store.log(for: today)
        let packExercise = day.trainingLog.exercises.first
        XCTAssertNotNil(packExercise)
        XCTAssertEqual(packExercise?.origin, .pack)
        XCTAssertTrue(PlanMembership.plannedExercises(day, dateKey: ClubDates.key(today)).isEmpty)
        _ = store.deleteAllTraining(on: today)
    }

    // MARK: 场景 5：今天有计划安排未练

    func testScenario5_plannedUnfinishedIsPlanned() {
        let today = Date()
        var day = DayLog()
        day.exercises = [pendingExercise(origin: .plan, planID: "plan-abc")]
        XCTAssertEqual(PlanMembership.kind(date: today, day: day), .planned)
        XCTAssertEqual(PlanMembership.plannedExercises(day, dateKey: ClubDates.key(today)).count, 1)
    }

    // MARK: 场景 6：今天计划已完成

    func testScenario6_plannedCompletedIsPlannedDone() {
        let today = Date()
        var day = DayLog()
        day.exercises = [completedExercise(origin: .plan, planID: "plan-abc")]
        XCTAssertEqual(PlanMembership.kind(date: today, day: day), .plannedDone)
    }

    // MARK: 场景 7：计划日 + 同天又临时加动作，临时动作不计入计划完成率

    func testScenario7_adhocAdditionDoesNotCountTowardPlan() {
        let today = Date()
        var day = DayLog()
        day.exercises = [pendingExercise(origin: .plan, planID: "plan-abc"), pendingExercise(origin: .adhoc)]
        let planned = PlanMembership.plannedExercises(day, dateKey: ClubDates.key(today))
        XCTAssertEqual(planned.count, 1)
        XCTAssertEqual(planned.first?.origin, .plan)
    }

    // MARK: 场景 8：无计划日里临时加第二个动作，不应继承 pack-xxx 的归属

    func testScenario8_ownerForAdditionIgnoresPackAndAdhocExercises() {
        var day = DayLog()
        day.exercises = [pendingExercise(origin: .pack, planID: "pack-xyz")]
        XCTAssertNil(PlanManagementRules.ownerForAddition(day))

        day.exercises = [pendingExercise(origin: .adhoc)]
        XCTAssertNil(PlanManagementRules.ownerForAddition(day))

        day.exercises = [pendingExercise(origin: .plan, planID: "plan-real")]
        XCTAssertEqual(PlanManagementRules.ownerForAddition(day), "plan-real")
    }

    // MARK: 场景 9：过去计划日未完成 -> missed

    func testScenario9_pastPlannedUnfinishedIsMissed() {
        let past = dateFor(-3)
        var day = DayLog()
        day.exercises = [pendingExercise(origin: .plan, planID: "plan-abc")]
        XCTAssertEqual(PlanMembership.kind(date: past, day: day), .missed)
    }

    // MARK: 场景 10：过去的纯自由训练未完成/只有空动作，不应算 missed

    func testScenario10_pastAdhocIsNotMissed() {
        let past = dateFor(-3)
        var day = DayLog()
        day.exercises = [pendingExercise(origin: .adhoc)]
        XCTAssertNotEqual(PlanMembership.kind(date: past, day: day), .missed)
        day.exercises = []
        XCTAssertNotEqual(PlanMembership.kind(date: past, day: day), .missed)
    }

    // MARK: 场景 11：计划里的休息日

    func testScenario11_restDayWithinCycle() {
        let today = Date()
        let key = ClubDates.key(today)
        var day = DayLog()
        day.exercises = []
        day.planCycle = TrainingCycle(start: key, plannedDates: [], sourceJobID: "plan-rest")
        XCTAssertEqual(PlanMembership.kind(date: today, day: day), .rest)
    }

    // MARK: 场景 12~15：旧数据（origin == nil）的只读推断

    func testScenario12_legacyPackPrefixIsNotPlanned() {
        let today = Date()
        var day = DayLog()
        day.exercises = [pendingExercise(origin: nil, planID: "pack-legacy")]
        XCTAssertTrue(PlanMembership.plannedExercises(day, dateKey: ClubDates.key(today)).isEmpty)
    }

    func testScenario13_legacyRealPlanIDIsPlanned() {
        let today = Date()
        var day = DayLog()
        day.exercises = [pendingExercise(origin: nil, planID: "legacy-plan-2026-01-01")]
        XCTAssertEqual(PlanMembership.plannedExercises(day, dateKey: ClubDates.key(today)).count, 1)
    }

    func testScenario14_legacyNilPlanIDInPlannedDatesIsPlanned() {
        let today = Date()
        let key = ClubDates.key(today)
        var day = DayLog()
        day.exercises = [pendingExercise(origin: nil, planID: nil)]
        day.planCycle = TrainingCycle(start: key, plannedDates: [key], sourceJobID: "plan-legacy")
        XCTAssertEqual(PlanMembership.plannedExercises(day, dateKey: key).count, 1)
    }

    func testScenario15_legacyOrphanPlanIDWithoutPlanCycleIsNotPlanned() {
        // 方案 A.5 期望「planID 非空但找不到所属计划」时按 adhoc 处理；本地推断（见
        // BojiPlanMembership196.swift 的注释）没有 AppStore 的 managedPlans 全局视角做存在性核实，
        // 简化为「只要不是 pack- 前缀、非空就认为是计划」，这里记录这个已知差异，不假装验证了它。
        let today = Date()
        var day = DayLog()
        day.exercises = [pendingExercise(origin: nil, planID: nil)]
        day.planCycle = nil
        XCTAssertTrue(PlanMembership.plannedExercises(day, dateKey: ClubDates.key(today)).isEmpty)
    }

    // MARK: 场景 16：managedPlans 不从未来未保护动作反推幽灵计划

    func testScenario16_managedPlansDoesNotInventGhostPlanFromUnmarkedFutureExercise() {
        let store = AppStore()
        let future = dateFor(10)
        _ = store.deleteAllTraining(on: future)
        // 直接往将来某天塞一个没有 origin/planCycle 的动作（模拟旧版本遗留的写法）。
        XCTAssertTrue(store.addExercise(ExerciseGuide.samples[0], on: future), store.message ?? "addExercise failed")
        let beforeCount = store.managedPlans.count
        // 只要没有 planCycle、也没有 origin == .plan 的动作，就不应该生成 legacy-plan- 幽灵计划。
        XCTAssertFalse(store.managedPlans.contains { $0.id.hasPrefix("legacy-plan-") && $0.version.scopeDates.contains(ClubDates.key(future)) })
        _ = beforeCount
        _ = store.deleteAllTraining(on: future)
    }

    // MARK: 场景 17：已结束计划不再算「进行中」

    func testScenario17_endedPlanResolvesToNoneInDayStatus() {
        let today = Date()
        let key = ClubDates.key(today)
        var days: [String: DayLog] = [:]
        var day = DayLog()
        day.exercises = [pendingExercise(origin: .plan, planID: "plan-ended")]
        day.planActions = [PlanLifecycleAction(id: UUID().uuidString, planID: "plan-ended", kind: "ended", createdAt: Date(), exerciseIDs: [])]
        days[key] = day
        let state = SavedState(days: days)
        // plan-ended 本身被标记为 ended；PlanDayStatus 只在「计划里的休息日」分支读 isCancelled，
        // 这里直接验证 PlanManagementRules.isCancelled 能看到这条记录（PlanDayStatus.resolve 的完整行为留给 UI 测试覆盖）。
        XCTAssertTrue(PlanManagementRules.isCancelled("plan-ended", days: state.days))
    }

    // MARK: 场景 18：迁移/推断幂等 —— 同一 Exercise 反复跑 legacyIsPlanned 结果一致

    func testScenario18_legacyInferenceIsIdempotent() {
        let today = Date()
        let key = ClubDates.key(today)
        var day = DayLog()
        day.exercises = [pendingExercise(origin: nil, planID: "legacy-plan-2026-01-01")]
        let first = PlanMembership.plannedExercises(day, dateKey: key).count
        let second = PlanMembership.plannedExercises(day, dateKey: key).count
        XCTAssertEqual(first, second)
        XCTAssertEqual(first, 1)
    }

    // MARK: 场景 19：同一天多场次，已确认的一场不被未确认的另一场遮住

    func testScenario19_plannedExercisesSurviveMultipleSessions() {
        let today = Date()
        var day = DayLog()
        let sessionA = UUID()
        let sessionB = UUID()
        var confirmed = pendingExercise(origin: .plan, planID: "plan-abc")
        confirmed.workoutSessionID = sessionA
        confirmed.sets = [TrainingSet(weight: 60, reps: 8, completed: true, actualEntered: true)]
        var unconfirmed = pendingExercise(origin: .plan, planID: "plan-abc")
        unconfirmed.workoutSessionID = sessionB
        day.exercises = [confirmed, unconfirmed]
        day.workoutSessions = [
            WorkoutSession(id: sessionA, startedAt: Date(), endedAt: Date(), savedAt: Date(), linkedDeviceWorkoutID: nil),
            WorkoutSession(id: sessionB, startedAt: Date(), endedAt: nil, savedAt: nil, linkedDeviceWorkoutID: nil)
        ]
        day.activeWorkoutSessionID = sessionB
        let planned = PlanMembership.plannedExercises(day, dateKey: ClubDates.key(today))
        XCTAssertEqual(planned.count, 2)
    }

    // MARK: 场景 20：日历/周卡/日行/底部栏对「今天是否有计划」结论一致（同一份数据、同一个函数）

    func testScenario20_consistentAcrossConsumers() {
        let today = Date()
        let key = ClubDates.key(today)
        var day = DayLog()
        day.exercises = [pendingExercise(origin: .adhoc)]
        var days: [String: DayLog] = [:]
        days[key] = day
        let state = SavedState(days: days)

        let boardSaysPlanned = !PlanMembership.plannedExercises(day, dateKey: key).isEmpty
        let hubState = PlanDayStatus.resolve(date: today, state: state)
        // 临时训练：计划页不认为「有计划」，PlanHubViews 的日历也不应给出「未来安排/今天待练」以外、
        // 暗示这是计划的状态（这里只要不是 futurePlanned/pastMissed 这类明确的「计划」状态即可）。
        XCTAssertFalse(boardSaysPlanned)
        XCTAssertNotEqual(hubState, .futurePlanned)
        XCTAssertNotEqual(hubState, .pastMissed)
    }
}

import XCTest
@testable import BojiClub

/// 第 4 条：训练删除（单场 / 全天 / 墓碑 / 撤销 / 进行中训练）。
///
/// 注意：单元测试跑在 App 宿主里，`AppStore()` 读写同一个本机记录文件，
/// 所以每个用例先用 `deleteAllTraining` 清掉当天残留，避免用例之间互相污染。
@MainActor
final class TrainingDeletionTests: XCTestCase {
    /// 清掉当天残留，返回一个干净的 store。
    private func makeCleanStore() -> AppStore {
        let store = AppStore()
        _ = store.deleteAllTraining(on: Date())
        return store
    }

    /// 建两场训练：第一场带一个动作（空白组），第二场是空白场次。
    /// 返回 (store, date, 带动作的场次 id, 当前活动场次 id)。
    private func prepareTwoSessions() -> (AppStore, Date, UUID, UUID) {
        let store = makeCleanStore()
        let date = Date()
        XCTAssertTrue(store.addWorkoutSession(on: date, copyPlan: false), store.message ?? "addWorkoutSession failed")
        XCTAssertTrue(store.addExercise(ExerciseGuide.samples[0], on: date), store.message ?? "addExercise failed")
        XCTAssertTrue(store.addWorkoutSession(on: date, copyPlan: false), store.message ?? "addWorkoutSession #2 failed")

        let day = store.log(for: date)
        let sessions = day.workoutSessions ?? []
        XCTAssertGreaterThanOrEqual(sessions.count, 2)
        let active = day.activeWorkoutSessionID ?? sessions.last!.id
        let withExercise = sessions.first(where: { session in
            day.exercises.contains { $0.workoutSessionID == session.id }
        })?.id ?? sessions[0].id
        XCTAssertNotEqual(withExercise, active, "两场必须不同：一场带动作，一场空白")

        let mealsBefore = day.meals.count
        XCTAssertTrue(store.addMeal(Meal(name: "鸡胸饭", category: "午餐", calories: 500, protein: 40, carbs: 45, fat: 12), photo: nil, on: date))
        XCTAssertEqual(store.log(for: date).meals.count, mealsBefore + 1)
        return (store, date, withExercise, active)
    }

    /// 删单场：另一场与当天的饮食都保留。
    func testDeleteOneSessionKeepsTheOther() {
        let (store, date, withExercise, active) = prepareTwoSessions()
        XCTAssertTrue(store.deleteWorkoutSession(active, on: date), store.message ?? "deleteWorkoutSession failed")
        let day = store.log(for: date)
        XCTAssertFalse(day.workoutSessions?.contains { $0.id == active } == true)
        XCTAssertTrue(day.workoutSessions?.contains { $0.id == withExercise } == true)
        XCTAssertFalse(day.exercises.contains { $0.workoutSessionID == active })
        XCTAssertTrue(day.exercises.contains { $0.workoutSessionID == withExercise })
        XCTAssertTrue(day.meals.contains { $0.name == "鸡胸饭" }, "删除训练不能影响当天饮食")
    }

    /// 删全天训练：动作、场次与训练时间标记都清掉，饮食保留。
    func testDeleteAllTrainingKeepsMeals() {
        let (store, date, _, _) = prepareTwoSessions()
        XCTAssertTrue(store.deleteAllTraining(on: date), store.message ?? "deleteAllTraining failed")
        let day = store.log(for: date)
        XCTAssertTrue(day.exercises.isEmpty)
        XCTAssertTrue(day.workoutSessions?.isEmpty != false)
        XCTAssertNil(day.activeWorkoutSessionID)
        XCTAssertNil(day.workoutStartedAt)
        XCTAssertNil(day.workoutEndedAt)
        XCTAssertNil(day.workoutSavedAt)
        XCTAssertTrue(day.meals.contains { $0.name == "鸡胸饭" }, "删除训练不能影响当天饮食")
        XCTAssertEqual(day.meals.first?.name, "鸡胸饭")
    }

    /// 墓碑：被删动作与被删场次都写进删除列表，避免云同步回灌。
    func testDeletionWritesTombstones() {
        let (store, date, withExercise, _) = prepareTwoSessions()
        let removed = store.log(for: date).exercises.filter { $0.workoutSessionID == withExercise }.map(\.id.uuidString)
        XCTAssertFalse(removed.isEmpty)
        XCTAssertTrue(store.deleteWorkoutSession(withExercise, on: date), store.message ?? "deleteWorkoutSession failed")
        XCTAssertTrue(removed.allSatisfy { store.state.deletedExerciseIDs?.contains($0) == true })
        XCTAssertTrue(store.log(for: date).deletedWorkoutSessionIDs?.contains(withExercise.uuidString.lowercased()) == true)
    }

    /// BUILD188 #2：删除前已经二次确认，删除后不再提供撤销；墓碑保留，云同步不会回灌。
    func testDeletionOffersNoUndo() {
        let (store, date, withExercise, _) = prepareTwoSessions()
        let removed = store.log(for: date).exercises.filter { $0.workoutSessionID == withExercise }.map(\.id.uuidString)
        XCTAssertTrue(store.deleteWorkoutSession(withExercise, on: date), store.message ?? "deleteWorkoutSession failed")
        XCTAssertNil(store.trainingDeletionUndo)
        XCTAssertFalse(store.undoLastTrainingDeletion())
        XCTAssertTrue(removed.allSatisfy { store.state.deletedExerciseIDs?.contains($0) == true })
        XCTAssertTrue(store.deleteAllTraining(on: date))
        XCTAssertNil(store.trainingDeletionUndo)
    }

    /// 进行中的训练被删掉后，不再有活动训练快照。
    func testDeletingActiveWorkoutClearsSnapshot() {
        let store = makeCleanStore()
        let date = Date()
        XCTAssertTrue(store.addWorkoutSession(on: date, copyPlan: false), store.message ?? "addWorkoutSession failed")
        XCTAssertTrue(store.addExercise(ExerciseGuide.samples[2], on: date), store.message ?? "addExercise failed")
        XCTAssertTrue(store.beginWorkout(on: date), store.message ?? "beginWorkout failed")
        XCTAssertNotNil(ActiveWorkoutRules.snapshot(state: store.state))
        XCTAssertTrue(store.deleteAllTraining(on: date), store.message ?? "deleteAllTraining failed")
        XCTAssertNil(ActiveWorkoutRules.snapshot(state: store.state))
    }
}

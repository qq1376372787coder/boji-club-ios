import XCTest
@testable import BojiClub

@MainActor
final class TrainingPlanAndRoutineTests: XCTestCase {

    func testPresetsSeedingAndSanity() {
        let presets = BojiPlanPackEngine.presets()
        XCTAssertEqual(presets.count, 8)
        for preset in presets {
            XCTAssertFalse(preset.name.isEmpty)
            XCTAssertFalse(preset.muscleTag.isEmpty)
            XCTAssertFalse(preset.movements.isEmpty)
            XCTAssertTrue(preset.systemPreset)
            let template = BojiPlanPackEngine.template(from: preset)
            XCTAssertTrue(BojiPlanPackEngine.isPack(template))
            XCTAssertTrue(BojiPlanPackEngine.isPreset(template))
            XCTAssertEqual(template.draft.planPatternLabel, "boji-pack-preset")
        }
    }

    func testForkPresetProducesIndependentCustomPack() {
        let presets = BojiPlanPackEngine.presets()
        let presetTemplate = BojiPlanPackEngine.template(from: presets[0])
        XCTAssertTrue(BojiPlanPackEngine.isPreset(presetTemplate))

        let forked = BojiPlanPackEngine.forkPreset(presetTemplate, title: "我的定制练胸日")
        XCTAssertTrue(BojiPlanPackEngine.isPack(forked))
        XCTAssertFalse(BojiPlanPackEngine.isPreset(forked))
        XCTAssertEqual(forked.draft.planPatternLabel, "boji-pack")
        XCTAssertEqual(forked.draft.title, "我的定制练胸日")
        XCTAssertNotEqual(forked.id, presetTemplate.id)

        let originalMovements = BojiPlanPackEngine.movements(from: presetTemplate)
        let forkedMovements = BojiPlanPackEngine.movements(from: forked)
        XCTAssertEqual(originalMovements.count, forkedMovements.count)
        // IDs of movements should be independent
        XCTAssertNotEqual(originalMovements[0].id, forkedMovements[0].id)
    }

    func testBlueprintPreservesIndividualSetsAndPyramidWeights() {
        var exercise = Exercise(name: "哑铃推胸", muscle: "胸", sets: [
            TrainingSet(weight: 20, reps: 12),
            TrainingSet(weight: 24, reps: 10),
            TrainingSet(weight: 28, reps: 8)
        ])
        exercise.restSeconds = 90

        let blueprint = BojiPlanPackEngine.blueprint(named: "推力专项", muscleTag: "胸", from: [exercise])
        XCTAssertEqual(blueprint.name, "推力专项")
        XCTAssertEqual(blueprint.movements.count, 1)

        let movement = blueprint.movements[0]
        XCTAssertEqual(movement.name, "哑铃推胸")
        XCTAssertEqual(movement.muscle, "胸")
        XCTAssertEqual(movement.restSeconds, 90)
        XCTAssertEqual(movement.count, 3)
        XCTAssertNotNil(movement.individualSets)
        XCTAssertEqual(movement.effectiveSets.count, 3)
        XCTAssertEqual(movement.effectiveSets[0].weight, 20)
        XCTAssertEqual(movement.effectiveSets[0].reps, 12)
        XCTAssertEqual(movement.effectiveSets[1].weight, 24)
        XCTAssertEqual(movement.effectiveSets[1].reps, 10)
        XCTAssertEqual(movement.effectiveSets[2].weight, 28)
        XCTAssertEqual(movement.effectiveSets[2].reps, 8)
    }

    func testReplacingMovementsUpdatesDraftCleanly() {
        let presets = BojiPlanPackEngine.presets()
        let template = BojiPlanPackEngine.template(from: presets[0])

        let newMovements = [
            ManualPlanMovement(name: "上斜杠铃卧推", muscle: "胸", count: 4, weight: 60, reps: 8, restSeconds: 90),
            ManualPlanMovement(name: "双杠臂屈伸", muscle: "胸三头", count: 3, weight: 0, reps: 12, restSeconds: 60)
        ]

        let updated = BojiPlanPackEngine.replacingMovements(template, movements: newMovements, title: "重装胸部", muscleTag: "胸大肌")
        XCTAssertEqual(updated.draft.title, "重装胸部")
        XCTAssertEqual(updated.draft.planIntent, "胸大肌")
        XCTAssertEqual(BojiPlanPackEngine.movements(from: updated).count, 2)
        XCTAssertEqual(BojiPlanPackEngine.movements(from: updated)[0].name, "上斜杠铃卧推")
        XCTAssertEqual(BojiPlanPackEngine.movements(from: updated)[1].name, "双杠臂屈伸")
    }

    func testApplyPlanPackInAppendMode() {
        let existingExercise = Exercise(name: "热身跑步", muscle: "有氧", sets: [TrainingSet(weight: 0, reps: 0, durationSeconds: 600)])
        let incomingMovements = [
            ManualPlanMovement(name: "引体向上", muscle: "背", count: 3, weight: 0, reps: 8, restSeconds: 90)
        ]

        let incomingExercises = BojiPlanPackEngine.exercises(from: incomingMovements, sessionID: nil, planID: "pack-test-123")
        XCTAssertEqual(incomingExercises.count, 1)
        XCTAssertEqual(incomingExercises[0].planID, "pack-test-123")

        let applied = BojiPlanPackEngine.apply(existing: [existingExercise], incoming: incomingExercises, mode: .append, sessionID: nil)
        XCTAssertEqual(applied.count, 2)
        XCTAssertEqual(applied[0].name, "热身跑步")
        XCTAssertEqual(applied[1].name, "引体向上")
    }

    func testApplyPlanPackInReplaceModeProtectsCompletedExercises() {
        var completedExercise = Exercise(name: "深蹲", muscle: "腿", sets: [
            TrainingSet(weight: 100, reps: 5, completed: true, actualEntered: true)
        ])
        let unstartedExercise = Exercise(name: "腿弯举", muscle: "腿", sets: [
            TrainingSet(weight: 40, reps: 12, completed: false, actualEntered: false)
        ])

        let incomingMovements = [
            ManualPlanMovement(name: "哈克深蹲", muscle: "腿", count: 3, weight: 80, reps: 10, restSeconds: 90)
        ]
        let incomingExercises = BojiPlanPackEngine.exercises(from: incomingMovements, sessionID: nil, planID: "pack-leg-456")

        let applied = BojiPlanPackEngine.apply(existing: [completedExercise, unstartedExercise], incoming: incomingExercises, mode: .replace, sessionID: nil)

        // Completed exercise must be preserved!
        XCTAssertTrue(applied.contains(where: { $0.name == "深蹲" }))
        // Unstarted exercise is replaced
        XCTAssertFalse(applied.contains(where: { $0.name == "腿弯举" }))
        // Incoming exercise is added
        XCTAssertTrue(applied.contains(where: { $0.name == "哈克深蹲" }))
    }

    func testAISessionToRoutineBlueprint() {
        let aiSession = AIPlanSession(
            date: "2026-11-15",
            label: "推力发展日",
            exercises: [
                AIPlanExercise(name: "杠铃卧推", muscle: "胸", sets: [
                    AIPlanSet(weight: 70, reps: 8),
                    AIPlanSet(weight: 70, reps: 8),
                    AIPlanSet(weight: 75, reps: 6)
                ], rest_seconds: 90),
                AIPlanExercise(name: "过顶臂屈伸", muscle: "三头", sets: [
                    AIPlanSet(weight: 20, reps: 12),
                    AIPlanSet(weight: 20, reps: 12)
                ], rest_seconds: 60)
            ]
        )

        let movements = aiSession.exercises.map { ex -> ManualPlanMovement in
            let timed = ex.sets.contains { $0.durationSeconds != nil }
            let first = ex.sets.first
            let indSets: [AIPlanSet]? = ex.sets.count > 1 ? ex.sets : nil
            return ManualPlanMovement(
                name: ex.displayName,
                muscle: ex.muscle.isEmpty ? "综合" : ex.muscle,
                query: ex.library_query,
                libraryID: ex.library_id,
                customID: ex.custom_id,
                unit: timed ? "秒" : "次",
                count: max(1, ex.sets.count),
                weight: max(0, first?.weight ?? 0),
                reps: timed ? 1 : max(1, first?.reps ?? 10),
                seconds: timed ? max(1, first?.durationSeconds ?? 30) : 30,
                restSeconds: ex.rest_seconds ?? (timed ? 30 : 90),
                individualSets: indSets
            )
        }

        let bp = BojiPlanPackBlueprint(stableID: UUID(), name: "\(aiSession.label) (AI定制)", muscleTag: "胸", systemPreset: false, movements: movements)
        let template = BojiPlanPackEngine.template(from: bp)

        XCTAssertTrue(BojiPlanPackEngine.isPack(template))
        XCTAssertFalse(BojiPlanPackEngine.isPreset(template))
        XCTAssertEqual(template.draft.title, "推力发展日 (AI定制)")
        let extractedMovements = BojiPlanPackEngine.movements(from: template)
        XCTAssertEqual(extractedMovements.count, 2)
        XCTAssertEqual(extractedMovements[0].name, "杠铃卧推")
        XCTAssertEqual(extractedMovements[0].effectiveSets.count, 3)
        XCTAssertEqual(extractedMovements[0].effectiveSets[2].weight, 75)
    }


    // MARK: BUILD183 #11：没有场次的日子，「当前这一场」就是整天

    func testTrainingLogWithoutSessionsIsWholeDay() {
        var day = DayLog()
        day.exercises = [
            Exercise(name: "杠铃卧推", muscle: "胸"),
            Exercise(name: "哑铃飞鸟", muscle: "胸"),
            Exercise(name: "绳索下压", muscle: "手臂")
        ]
        XCTAssertNil(day.workoutSessions)
        XCTAssertEqual(day.trainingLog.exercises.count, 3)
    }

    func testTrainingLogAfterInitializeKeepsAllExercises() {
        var day = DayLog()
        day.exercises = [Exercise(name: "深蹲", muscle: "腿"), Exercise(name: "腿举", muscle: "腿")]
        WorkoutSessions.initialize(&day)
        WorkoutSessions.synchronize(&day)
        XCTAssertEqual(day.workoutSessions?.count, 1)
        XCTAssertNotNil(day.activeWorkoutSessionID)
        XCTAssertEqual(day.trainingLog.exercises.count, 2)
    }

    func testTrainingLogFallsBackWhenActiveSessionIsDangling() {
        var day = DayLog()
        day.exercises = [Exercise(name: "引体向上", muscle: "背")]
        WorkoutSessions.initialize(&day)
        let real = day.activeWorkoutSessionID
        day.activeWorkoutSessionID = UUID()   // 指向一个不存在的场次（删除 / 云合并竞态）
        XCTAssertEqual(day.trainingLog.exercises.count, 1)
        XCTAssertEqual(day.trainingLog.exercises.first?.workoutSessionID, real)
    }

    func testTrainingLogEmptyWhenAllSessionsCancelled() {
        var day = DayLog()
        day.exercises = [Exercise(name: "硬拉", muscle: "背")]
        WorkoutSessions.initialize(&day)
        if var sessions = day.workoutSessions {
            for i in sessions.indices { sessions[i].cancelledAt = Date() }
            day.workoutSessions = sessions
        }
        XCTAssertTrue(day.trainingLog.exercises.isEmpty)
    }
}

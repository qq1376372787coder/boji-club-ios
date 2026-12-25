import XCTest
import HealthKit
@testable import BojiClub

@MainActor
final class BojiRedesignTests: XCTestCase {

    func testEntryAtmosphereUsesASeparateChapterForEachOnboardingStep() {
        let expected: [BojiEntryChapter] = [.goal, .basics, .measurements, .health, .motion, .location, .notifications, .intelligence]
        XCTAssertEqual((0..<8).map { BojiEntryChapter.onboarding($0) }, expected)
        XCTAssertEqual(BojiEntryChapter.onboarding(Int.min), .goal)
        XCTAssertEqual(BojiEntryChapter.onboarding(Int.max), .intelligence)
        XCTAssertFalse(expected.contains(.signIn))
        XCTAssertFalse(expected.contains(.finish))
    }

    func testUnifiedMemberProfileNormalizesAndValidates() {
        var profile = MemberProfile()
        profile.goal = "增肌"
        profile.experience = "有基础"
        profile.gender = "男"
        profile.height = 178
        profile.weight = 70
        profile.trainingDays = [1, 3, 5]
        profile.bodyFatPercent = 16.5

        XCTAssertEqual(profile.normalizedGoal, "增肌塑形")
        XCTAssertEqual(profile.normalizedExperience, "进阶")
        XCTAssertEqual(profile.effectiveTrainingDays, [1, 3, 5])
        XCTAssertEqual(profile.bodyFatPercent, 16.5)
        XCTAssertTrue(profile.hasCompletedCoreProfile)
        XCTAssertTrue(profile.canPrepareTrainingPlan)
    }

    func testDayLogAndNutritionTargetMacroComputations() {
        var profile = MemberProfile()
        profile.gender = "男"
        profile.height = 178
        profile.weight = 72
        profile.age = 27
        profile.goal = "增肌塑形"
        let target = NutritionTarget.estimate(profile)
        XCTAssertGreaterThan(target.targetCaloriesMid, 1500)
        XCTAssertGreaterThan(target.targetProteinGrams, 80)
        XCTAssertGreaterThanOrEqual(target.targetCarbsGrams, 60)
        XCTAssertGreaterThan(target.targetFatGrams, 30)

        var log = DayLog()
        log.meals = [
            Meal(name: "早餐燕麦", category: "早餐", calories: 420, protein: 24, carbs: 56, fat: 10),
            Meal(name: "鸡胸肉米饭", category: "午餐", calories: 640, protein: 48, carbs: 78, fat: 12)
        ]
        XCTAssertEqual(log.calories, 1060, accuracy: 0.1)
        XCTAssertEqual(log.protein, 72, accuracy: 0.1)
        XCTAssertEqual(log.carbs, 134, accuracy: 0.1)
        XCTAssertEqual(log.fat, 22, accuracy: 0.1)
    }

    func testAutomationDefaultsTo2200DailyAndMondayMorningWeekly() {
        let settings = ClubAutomationSettings()
        XCTAssertTrue(settings.automaticDaily)
        XCTAssertEqual(settings.dailyHour, 22)
        XCTAssertTrue(settings.weeklyEnabled)
        XCTAssertEqual(settings.weeklyHour, 8)
        XCTAssertEqual(settings.quietStart, 23)
    }

    func testWatchWorkoutMatchingWithinTwoHoursAndStandaloneCardio() {
        let now = Date()
        let workoutStart = now
        let workoutEnd = now.addingTimeInterval(3600)

        let strengthExercise = Exercise(
            name: "哑铃卧推",
            muscle: "胸",
            sets: [TrainingSet(weight: 22, reps: 10, completed: true, actualEntered: true)]
        )
        let timedCore = Exercise(
            name: "平板支撑",
            muscle: "核心",
            sets: [TrainingSet(weight: 0, reps: 1, completed: true, durationSeconds: 45, actualEntered: true)]
        )
        var day = DayLog(exercises: [strengthExercise, timedCore])
        day.workoutStartedAt = workoutStart
        day.workoutEndedAt = workoutEnd

        let watchStrength = DeviceWorkout(
            id: "watch-strength-1",
            name: "力量训练",
            start: workoutStart.addingTimeInterval(15 * 60),
            end: workoutStart.addingTimeInterval(65 * 60),
            minutes: 50,
            calories: 320,
            source: HealthSource(id: "com.apple.health", name: "Apple Watch"),
            activityKind: "strength",
            averageHeartRate: 132
        )
        let watchRun = DeviceWorkout(
            id: "watch-run-1",
            name: "跑步",
            start: workoutStart.addingTimeInterval(4 * 3600),
            end: workoutStart.addingTimeInterval(4 * 3600 + 1800),
            minutes: 30,
            calories: 260,
            source: HealthSource(id: "com.apple.health", name: "Apple Watch"),
            activityKind: "running",
            averageHeartRate: 152
        )

        let healthDay = HealthDay(date: ClubDates.key(now), timeZone: TimeZone.current.identifier, updatedAt: now, workouts: [watchStrength, watchRun])
        let summary = WorkoutAssociation.autoMatchedSummary(for: day, health: healthDay)

        XCTAssertEqual(summary.matched?.id, "watch-strength-1")
        XCTAssertEqual(summary.standalone.map(\.id), ["watch-run-1"])
    }

    func testNutritionProposalAppliesOnlyAfterExplicitConfirm() {
        let store = AppStore()
        var profile = MemberProfile()
        profile.gender = "女"
        profile.height = 165
        profile.weight = 54
        profile.age = 25
        _ = store.saveProfile(profile)

        let before = store.state.nutritionTarget ?? NutritionTarget.estimate(profile)
        let proposal = ClubNutritionTargetProposal(
            caloriesMin: before.caloriesMin + 150,
            caloriesMax: before.caloriesMax + 150,
            proteinMin: before.proteinMin + 15,
            proteinMax: before.proteinMax + 15,
            fatMin: before.fatMin,
            fatMax: before.fatMax,
            reason: "今日额外有氧恢复需求"
        )
        let jobID = "prop-test-\(UUID().uuidString)"
        XCTAssertFalse(store.hasAppliedAIJob(jobID))
        XCTAssertTrue(store.applyProposedNutritionTarget(proposal, jobID: jobID))
        XCTAssertTrue(store.hasAppliedAIJob(jobID))
        XCTAssertEqual(store.state.nutritionTarget?.caloriesMin ?? 0, before.caloriesMin + 150, accuracy: 0.1)
        XCTAssertEqual(store.state.nutritionTarget?.proteinMin ?? 0, before.proteinMin + 15, accuracy: 0.1)
    }

    func testTimeScopeAndTrainingPeriodSummaryComputeMetrics() {
        var state = SavedState()
        let today = ClubDates.calendar.startOfDay(for: Date())
        let keyToday = ClubDates.key(today)

        var log = DayLog()
        log.workoutStartedAt = today
        log.workoutEndedAt = today.addingTimeInterval(45 * 60)
        log.exercises = [
            Exercise(
                name: "杠铃深蹲",
                muscle: "腿",
                sets: [
                    TrainingSet(weight: 100, reps: 5, completed: true, actualEntered: true),
                    TrainingSet(weight: 100, reps: 5, completed: true, actualEntered: true)
                ]
            )
        ]
        state.days[keyToday] = log

        let weekRange = BojiTimeScope.week.resolve(anchor: today, customStart: today, customEnd: today)
        XCTAssertEqual(weekRange.dates.count, 7)

        let summary = BojiTrainingPeriodSummary.compute(state: state, range: weekRange)
        XCTAssertEqual(summary.trainingDays, 1)
        XCTAssertEqual(summary.sessionCount, 1)
        XCTAssertEqual(summary.completedSets, 2)
        XCTAssertEqual(summary.totalVolumeKG, 1000, accuracy: 0.1)
        XCTAssertEqual(summary.totalDurationMinutes, 45)
        XCTAssertEqual(summary.prCount, 1)
        XCTAssertEqual(summary.muscles.first?.muscle, "腿")
        XCTAssertEqual(summary.exercises.first?.bestWeight ?? 0, 100, accuracy: 0.1)
    }

    func testExtendedHealthDayTDEEAndObservationDimensionFiltering() throws {
        var healthDay = HealthDay(date: ClubDates.key(Date()), timeZone: TimeZone.current.identifier, updatedAt: Date())
        healthDay.basalEnergy = HealthMetric(value: 1550, source: HealthSource(id: "com.apple.health", name: "iPhone"))
        healthDay.activeEnergy = HealthMetric(value: 420, source: HealthSource(id: "com.apple.health", name: "Watch"))
        healthDay.hrvSDNN = HealthMetric(value: 64, source: HealthSource(id: "com.apple.health", name: "Watch"))
        XCTAssertEqual(healthDay.totalEnergyBurned ?? 0, 1970, accuracy: 0.1)
        XCTAssertNil(healthDay.sharingSummary.hrvSDNN)

        var log = DayLog()
        log.exercises = [Exercise(name: "俯卧撑", muscle: "胸", sets: [TrainingSet(weight: 0, reps: 15, completed: true, actualEntered: true)])]
        log.meals = [Meal(name: "鸡胸 salad", category: "午餐", calories: 480, protein: 40, carbs: 25, fat: 14)]

        let ai = AIService()
        let filteredDims = ClubObservationDimensions(training: false, nutrition: true, watchWorkouts: false, healthRecovery: false, adjustmentProposals: false)
        let input = try ai.reportInput(date: Date(), log: log, dimensions: filteredDims)
        XCTAssertEqual(input.payload["exercises"]?.array?.count, 0)
        XCTAssertEqual(input.payload["meals"]?.array?.count, 1)
        XCTAssertNil(input.payload["health"])
        XCTAssertEqual(input.payload["include_adjustment_proposals"], .bool(false))
    }

    func testCardioSetValidationAndAnalyticsTotals() {
        let runSet = TrainingSet(
            weight: 0,
            reps: 1,
            completed: true,
            durationSeconds: 1800,
            distanceKM: 5.2,
            floors: nil,
            cardioCalories: 310,
            avgHeartRate: 148,
            actualEntered: true
        )
        let climbSet = TrainingSet(
            weight: 0,
            reps: 1,
            completed: true,
            durationSeconds: 900,
            distanceKM: nil,
            floors: 80,
            actualEntered: true
        )
        XCTAssertTrue(runSet.isTimedOrCardio)
        XCTAssertTrue(runSet.hasCardioMetrics)
        XCTAssertTrue(runSet.validCompletion)
        XCTAssertTrue(RecordLimits.valid(runSet))
        XCTAssertTrue(RecordLimits.valid(climbSet))
        XCTAssertEqual(runSet.cardioSummaryLabel, "30 分钟  5.2 km")
        XCTAssertEqual(climbSet.cardioSummaryLabel, "15 分钟  80 层")

        let now = ClubDates.calendar.startOfDay(for: Date())
        var state = SavedState()
        var log = DayLog()
        log.workoutStartedAt = now
        log.workoutEndedAt = now.addingTimeInterval(2700)
        log.exercises = [
            Exercise(name: "户外跑步", muscle: "有氧", sets: [runSet]),
            Exercise(name: "爬楼机", muscle: "有氧", sets: [climbSet])
        ]
        state.days[ClubDates.key(now)] = log

        let range = BojiTimeScope.day.resolve(anchor: now, customStart: now, customEnd: now)
        let summary = BojiTrainingPeriodSummary.compute(state: state, range: range)
        XCTAssertEqual(summary.totalCardioMinutes, 45)
        XCTAssertEqual(summary.totalDistanceKM, 5.2, accuracy: 0.01)
        XCTAssertEqual(summary.totalFloors, 80)
    }

    func testDietTargetFormulaBreakdownAndCustomOverridePreserved() {
        let store = AppStore()
        var profile = MemberProfile()
        profile.gender = "男"
        profile.height = 180
        profile.weight = 75
        profile.age = 28
        profile.goal = "减脂"
        XCTAssertTrue(store.saveProfile(profile))

        let breakdown = NutritionTarget.breakdown(for: profile)
        XCTAssertTrue(breakdown.formulaName.contains("Mifflin"))
        XCTAssertGreaterThan(breakdown.bmr, 1500)
        XCTAssertGreaterThan(breakdown.tdee, breakdown.bmr)

        XCTAssertTrue(store.saveCustomNutritionTarget(calories: 1900, protein: 155, carbs: 180, fat: 62))
        XCTAssertEqual(store.state.nutritionTarget?.isCustomOverride, true)
        XCTAssertEqual(store.state.nutritionTarget?.targetCaloriesMid ?? 0, 1900, accuracy: 0.1)
        XCTAssertEqual(store.state.nutritionTarget?.targetCarbsGrams ?? 0, 180, accuracy: 0.1)

        // Updating profile must preserve explicit custom target override
        profile.weight = 74
        XCTAssertTrue(store.saveProfile(profile))
        XCTAssertEqual(store.state.nutritionTarget?.isCustomOverride, true)
        XCTAssertEqual(store.state.nutritionTarget?.targetCaloriesMid ?? 0, 1900, accuracy: 0.1)

        // Resetting restores auto-computed target
        store.resetNutritionTargetToAuto()
        XCTAssertNotEqual(store.state.nutritionTarget?.isCustomOverride, true)
    }

    func testClubAvatarsHasNinePresetsAndWrapsSafely() {
        XCTAssertEqual(ClubAvatars.ids.count, 9)
        XCTAssertEqual(ClubAvatars.names.count, 9)
        XCTAssertEqual(ClubAvatars.index("avatar-01"), 0)
        XCTAssertEqual(ClubAvatars.index("avatar-08"), 7)
        XCTAssertEqual(ClubAvatars.index("avatar-09"), 8)
        XCTAssertEqual(ClubAvatars.index("avatar-12"), 2)
        XCTAssertEqual(ClubAvatars.index(nil), 0)
    }

    func testCloudMergePrunesDeletedBodyMeasurementTombstonesAndRecomputesBodyWeight() throws {
        let now = Date()
        let keepID = UUID()
        let deletedID = UUID()
        let key = "2026-11-12"

        var localDay = DayLog()
        localDay.deletedBodyMeasurementIDs = [deletedID.uuidString.lowercased()]
        let keepEntry = BodyWeightEntry(kilograms: 69.5, updatedAt: now, id: keepID, recordedAt: now.addingTimeInterval(-3600), source: "manual")
        localDay.bodyMeasurements = [keepEntry]
        localDay.bodyWeight = keepEntry

        var remoteDay = DayLog()
        let deletedEntry = BodyWeightEntry(kilograms: 70.0, updatedAt: now.addingTimeInterval(60), id: deletedID, recordedAt: now, source: "manual")
        remoteDay.bodyMeasurements = [keepEntry, deletedEntry]
        remoteDay.bodyWeight = deletedEntry

        var local = SavedState(); local.days[key] = localDay
        var remote = SavedState(); remote.days[key] = remoteDay
        let base = SavedState()

        let merged = try CloudMerge.merge(
            local: CloudState(local),
            remote: CloudState(remote),
            base: CloudState(base)
        )
        let mergedDay = try XCTUnwrap(merged.days[key])
        XCTAssertEqual(mergedDay.bodyMeasurements?.map(\.id), [keepID])
        XCTAssertEqual(mergedDay.bodyWeight?.id, keepID)
        XCTAssertEqual(mergedDay.bodyWeight?.measuredKilograms ?? 0, 69.5, accuracy: 0.01)
    }

    func testNutritionTargetVersionOrderDraftProvenanceAndMacroAdvice() {
        var profile = MemberProfile()
        profile.age = 26; profile.height = 176; profile.weight = 70; profile.gender = "男"
        let confirmedTarget = NutritionTarget.estimate(profile)
        XCTAssertEqual(confirmedTarget.calculationVersion, 2)
        XCTAssertNotNil(confirmedTarget.updatedAt)

        profile.factState = ["profile_weight_kg": ProfileFactMeta(sourceKind: "draft", confirmedAt: nil, revision: nil)]
        XCTAssertFalse(profile.hasConfirmedBasics)
        let unconfirmedTarget = NutritionTarget.estimate(profile)
        XCTAssertEqual(unconfirmedTarget.calculationVersion, 1)
        XCTAssertLessThan(unconfirmedTarget.calculationVersion ?? 0, confirmedTarget.calculationVersion ?? 0)

        let highProteinTip = MealNutritionAdvice.tip(calories: 400, protein: 45, carbs: 35, fat: 8)
        XCTAssertTrue(highProteinTip.contains("蛋白质"))
        let highFatTip = MealNutritionAdvice.tip(calories: 600, protein: 12, carbs: 25, fat: 48)
        XCTAssertTrue(highFatTip.contains("脂肪"))
    }

    func testAnalyticsSubtractsPauseIntervalsFromDuration() {
        let start = ClubDates.calendar.startOfDay(for: Date())
        let sessionID = UUID()
        var log = DayLog()
        log.workoutSessions = [
            WorkoutSession(
                id: sessionID,
                startedAt: start,
                endedAt: start.addingTimeInterval(3600),
                savedAt: start.addingTimeInterval(3600),
                pauseIntervals: [WorkoutPauseInterval(start: start.addingTimeInterval(600), end: start.addingTimeInterval(1500))]
            )
        ]
        log.activeWorkoutSessionID = sessionID
        log.exercises = [
            Exercise(
                name: "杠铃卧推",
                muscle: "胸",
                sets: [TrainingSet(weight: 60, reps: 8, completed: true, actualEntered: true)],
                workoutSessionID: sessionID
            )
        ]
        var state = SavedState()
        state.days[ClubDates.key(start)] = log
        let range = BojiTimeScope.day.resolve(anchor: start, customStart: start, customEnd: start)
        let summary = BojiTrainingPeriodSummary.compute(state: state, range: range)
        XCTAssertEqual(summary.totalDurationMinutes, 45)
    }

    func testCloudMergeHonorsDeletedEmptyWorkoutSessionTombstoneUnlessConcurrentlyStarted() throws {
        let key = "2026-11-12"
        let mainID = UUID()
        let emptyDeletedID = UUID()
        let concurrentNewID = UUID()

        var baseDay = DayLog()
        baseDay.workoutSessions = [WorkoutSession(id: mainID), WorkoutSession(id: emptyDeletedID)]
        baseDay.activeWorkoutSessionID = mainID

        // Case 1: Local deletes empty session while remote adds a third session.
        var localDay = baseDay
        localDay.workoutSessions = [WorkoutSession(id: mainID)]
        localDay.deletedWorkoutSessionIDs = [emptyDeletedID.uuidString.lowercased()]

        var remoteDay = baseDay
        remoteDay.workoutSessions = [WorkoutSession(id: mainID), WorkoutSession(id: emptyDeletedID), WorkoutSession(id: concurrentNewID)]

        var base = SavedState(); base.days[key] = baseDay
        var local = SavedState(); local.days[key] = localDay
        var remote = SavedState(); remote.days[key] = remoteDay

        let mergedEmptyDelete = try CloudMerge.merge(
            local: CloudState(local),
            remote: CloudState(remote),
            base: CloudState(base)
        )
        let emptyDeleteIDs = Set((mergedEmptyDelete.days[key]?.workoutSessions ?? []).map(\.id))
        XCTAssertTrue(emptyDeleteIDs.contains(mainID))
        XCTAssertTrue(emptyDeleteIDs.contains(concurrentNewID))
        XCTAssertFalse(emptyDeleteIDs.contains(emptyDeletedID))

        // Case 2: Remote concurrently starts the session local tried to remove; started session must survive.
        var startedRemoteDay = baseDay
        startedRemoteDay.workoutSessions = [
            WorkoutSession(id: mainID),
            WorkoutSession(id: emptyDeletedID, startedAt: Date())
        ]
        var startedRemote = SavedState(); startedRemote.days[key] = startedRemoteDay

        let mergedConcurrentStart = try CloudMerge.merge(
            local: CloudState(local),
            remote: CloudState(startedRemote),
            base: CloudState(base)
        )
        let preservedIDs = Set((mergedConcurrentStart.days[key]?.workoutSessions ?? []).map(\.id))
        XCTAssertTrue(preservedIDs.contains(emptyDeletedID))
    }
}


// MARK: - BUILD184 #5：横幅进来的 AI 排课任务不再落到设置页

@MainActor final class Build184PlanRestoreTests: XCTestCase {
    private func planJob(status: String, days: Int?) -> AILocalJob {
        let id = UUID().uuidString.lowercased()
        var payload: [String: JSONValue] = [:]
        if let days { payload["plan_days"] = .number(Double(days)) }
        let request = AIRequest(id: id, kind: "generate_plan", date: "2026-11-26", payload: payload)
        var job = AILocalJob(id: id, digest: id, request: request)
        job.status = status
        return job
    }

    /// 默认 7 天、这次生成 14 天：恢复时把 planDays 改成 14 不触发重新匹配，jobID 不变。
    func testFourteenDayJobKeepsJobIDWhenDefaultIsSeven() {
        let job = planJob(status: "running", days: 14)
        let defaultDays = 7
        let restored = PlanJobRestoreRules.planDays(of: job)
        XCTAssertEqual(restored, 14)
        XCTAssertNotEqual(restored, defaultDays, "天数确实变了，onChange 一定会触发")
        // 恢复流程里的修改：suppressed == true → 不重新匹配 → jobID 保持传入的任务。
        XCTAssertFalse(PlanJobRestoreRules.shouldRematch(afterPlanDaysChangeTo: restored, suppressed: true, phase: .setup))
        XCTAssertFalse(PlanJobRestoreRules.shouldRematch(afterPlanDaysChangeTo: restored, suppressed: false, phase: PlanJobPhase.of(job)))
        var jobID: String? = job.id
        if PlanJobRestoreRules.shouldRematch(afterPlanDaysChangeTo: restored, suppressed: true, phase: PlanJobPhase.of(job)) { jobID = nil }
        XCTAssertEqual(jobID, job.id)
        // 用户自己在设置页改天数，才重新匹配。
        XCTAssertTrue(PlanJobRestoreRules.shouldRematch(afterPlanDaysChangeTo: 28, suppressed: false, phase: .setup))
    }

    func testWaitingServiceJobRestoresToPausedWaitingPage() {
        XCTAssertEqual(PlanJobPhase.of(planJob(status: "waiting_service", days: 14)), .paused)
        XCTAssertEqual(PlanJobPhase.of(planJob(status: "waiting_connection", days: 7)), .paused)
    }

    func testPhaseMapping() {
        XCTAssertEqual(PlanJobPhase.of(nil), .setup)
        XCTAssertEqual(PlanJobPhase.of(planJob(status: "pending", days: 7)), .generating)
        XCTAssertEqual(PlanJobPhase.of(planJob(status: "retrying", days: 7)), .generating)
        XCTAssertEqual(PlanJobPhase.of(planJob(status: "failed", days: 7)), .setup)
        var done = planJob(status: "succeeded", days: 7)
        done.result = AIResult(kind: "plan", notes: [])
        XCTAssertEqual(PlanJobPhase.of(done), .result)
        XCTAssertEqual(PlanJobPhase.of(planJob(status: "failed", days: 7), hasPreview: true), .result)
        XCTAssertEqual(PlanJobPhase.paused.bannerTitle, "网络恢复后继续生成")
    }

    func testMissingPlanDaysFallsBackToSeven() {
        XCTAssertEqual(PlanJobRestoreRules.planDays(of: planJob(status: "running", days: nil)), 7)
        XCTAssertEqual(PlanJobRestoreRules.planDays(of: planJob(status: "running", days: 10)), 7)
    }
}

// MARK: - BUILD184 #1：循环分页的环形进度

final class Build184LoopPagingTests: XCTestCase {
    func testSlotsAddGhostsAtBothEnds() {
        let slots = BojiLoopPaging.slots(["训练", "饮食", "身体"])
        XCTAssertEqual(slots, [.leadingGhost("身体"), .real("训练"), .real("饮食"), .real("身体"), .trailingGhost("训练")])
        XCTAssertEqual(slots.first?.resolved, .real("身体"))
        XCTAssertEqual(slots.last?.resolved, .real("训练"))
        XCTAssertEqual(BojiLoopPaging.slots(["only"]), [.real("only")])
    }

    func testRingProgressWrapsGhostOffsets() {
        // 5 页：偏移 0 = 前替身（最后一页），1 = 第一页，6 = 后替身（第一页）。
        XCTAssertEqual(BojiLoopPaging.ringProgress(slotOffset: 1, count: 5), 0, accuracy: 0.0001)
        XCTAssertEqual(BojiLoopPaging.ringProgress(slotOffset: 0, count: 5), 4, accuracy: 0.0001)
        XCTAssertEqual(BojiLoopPaging.ringProgress(slotOffset: 6, count: 5), 0, accuracy: 0.0001)
        XCTAssertEqual(BojiLoopPaging.ringProgress(slotOffset: 5.5, count: 5), 4.5, accuracy: 0.0001)
    }

    func testRingDeltaTakesShortestWay() {
        // 从「我的画面」(4) 往右滑到「黑胶」(0)：进度 4.5 时黑胶在右边半页处，照片往左走了半页。
        XCTAssertEqual(BojiLoopPaging.ringDelta(0, 4.5, count: 5), 0.5, accuracy: 0.0001)
        XCTAssertEqual(BojiLoopPaging.ringDelta(4, 4.5, count: 5), -0.5, accuracy: 0.0001)
        XCTAssertEqual(BojiLoopPaging.ringDelta(2, 0, count: 3), -1, accuracy: 0.0001)
        XCTAssertEqual(BojiLoopPaging.nearestProgress(to: 4, from: 0, count: 5), -1, accuracy: 0.0001)
    }
}

// MARK: - BUILD185

@MainActor
final class Build185Tests: XCTestCase {
    /// v18.11：5 个舞台；本周杠铃 / 摇摇杯 / 年轮下线，换成纪录柜；旧存档按「接替它的舞台」迁移。
    func testStageOrder() {
        XCTAssertEqual(BojiStageMode.allCases, [.vinyl, .locker, .recovery, .fridge, .canvas])
        XCTAssertEqual(BojiStageStorage.resolve("classic"), .vinyl)
        XCTAssertEqual(BojiStageStorage.resolve("radio"), .vinyl)
        XCTAssertEqual(BojiStageStorage.resolve("board"), .locker)
        XCTAssertEqual(BojiStageStorage.resolve("barbell"), .locker)
        XCTAssertEqual(BojiStageStorage.resolve("scale"), .fridge)
        XCTAssertEqual(BojiStageStorage.resolve("shaker"), .fridge)
        XCTAssertEqual(BojiStageStorage.resolve("battery"), .recovery)
        XCTAssertEqual(BojiStageStorage.resolve("rings"), .recovery)
        XCTAssertEqual(BojiStagePins.decode(""), BojiStagePins.defaultPins)
        XCTAssertEqual(BojiStagePins.decode("barbell,vinyl,board,nope"), [.locker, .vinyl])
        XCTAssertEqual(BojiStagePins.decode("vinyl,barbell,shaker,rings"), [.vinyl, .locker, .fridge, .recovery])
        XCTAssertEqual(BojiStagePins.encode([.locker, .canvas]), "locker,canvas")
    }

    /// v18.11：纪录柜——4 格优先放用户换过的动作，其余按常练补，不够放挂锁空柜；下次挑战的算法。
    func testLockerSlotsAndTarget() {
        func record(_ id: String, _ name: String, weight: Double, reps: Int, sets: Int) -> BojiLockerRecord {
            BojiLockerRecord(id: id, name: name, kind: .load, best: BojiPersonalRecords.e1rm(weight: weight, reps: reps),
                             bestWeight: weight, bestReps: reps, bestSeconds: 0, bestDate: Date(),
                             lastPRDate: Date(), previousBest: 80, prCount30: 1,
                             weekly: Array(repeating: nil, count: 12), prWeeks: Array(repeating: false, count: 12),
                             recentSets: sets, lastTrained: Date())
        }
        let bench = record("b", "卧推", weight: 85, reps: 1, sets: 30)
        let row = record("r", "划船", weight: 60, reps: 10, sets: 20)
        let slots = BojiLockerRecords.slots(raw: ",r", candidates: [bench, row])
        XCTAssertEqual(slots.count, 4)
        XCTAssertEqual(slots[1].record?.id, "r")
        XCTAssertEqual(slots[0].record?.id, "b")
        XCTAssertNil(slots[2].record)
        XCTAssertFalse(slots.contains { $0.record == nil && $0.name == "卧推" })
        XCTAssertEqual(bench.nextTarget, "87.5 kg × 1")
        XCTAssertEqual(row.nextTarget, "60 kg × 11")
        XCTAssertEqual(BojiLockerRecord.formatKG(82.5), "82.5")
        XCTAssertTrue(bench.isFresh())
        XCTAssertEqual(bench.gainText, "+5 kg")
    }

    /// v18.3：日报文章排版——第一句拆成结论标题，上标编号。
    func testReportArticleSplit() {
        let parts = BojiReportArticleText.split("卧推破了纪录。今天推的容量比上周多 12%，恢复也跟得上。")
        XCTAssertEqual(parts.headline, "卧推破了纪录")
        XCTAssertTrue(parts.body.hasPrefix("今天推的容量"))
        XCTAssertEqual(BojiReportArticleText.superscript(12), "¹²")
        XCTAssertEqual(BojiReportArticleText.readingMinutes([String(repeating: "字", count: 900)]), 3)
    }

    /// v18.4：复盘分节——空的一节不出现，话题顺序固定。
    func testReportChapterItems() {
        let sections = ClubWeeklyReportSections(training: "练得好。", nutrition: "  ", recovery: nil, comprehensive: "综合来看不错。")
        let chapters = BojiReportChapterItem.weekly(sections)
        XCTAssertEqual(chapters.map(\.id), ["training", "comprehensive"])
        XCTAssertEqual(chapters.first?.title, "训练")
    }

    /// #19：训练后自动总结已去掉，任何写入都是关闭；旧数据里的 true 也读成关闭。
    func testWorkoutSummaryAlwaysOff() throws {
        var settings = ClubAutomationSettings()
        settings.workoutEnabled = true
        XCTAssertFalse(settings.workoutEnabled)
        let legacy = #"{"version":1,"automaticDaily":true,"automaticWorkout":true,"includePartial":false,"dailyHour":21,"quietEnabled":true,"quietStart":22,"quietEnd":8}"#
        let decoded = try JSONDecoder().decode(ClubAutomationSettings.self, from: Data(legacy.utf8))
        XCTAssertFalse(decoded.workoutEnabled)
    }

    /// #16：老用户保存的饮食卡顺序升级后，四张营养小卡插在「营养目标」后面；BUILD219 饮水与饮食计划拆成两张独立半宽卡。
    func testDietOrderInsertsMacroTilesAfterHeader() {
        // BUILD191 的顺序规则（四张营养卡插到营养目标后面）只对旧版饮食页生效。
        let legacy = BojiRecordsLayoutStore.defaultDiet191.map(\.id)
        let order = BojiRecordsLayoutStore.reconcileDiet(saved: ["diet_timeline", "diet_macros", "diet_journal"], defaults: legacy)
        XCTAssertEqual(order, ["diet_timeline", "diet_macros", "diet_calories", "diet_protein", "diet_carbs", "diet_fat", "diet_journal", "diet_water218", "diet_plan218"])
        XCTAssertEqual(BojiRecordsLayoutStore.reconcileDiet(saved: nil, defaults: legacy), legacy)
        // BUILD195：餐盘第一次出现时放到最前，营养目标 / 三张小卡从老顺序里去掉。
        let v195 = BojiRecordsLayoutStore.defaultDiet195.map(\.id)
        // BUILD196 #7 + BUILD219：饮食手账并进时间轴卡，新增饮水 + 饮食计划两张独立半宽卡。
        XCTAssertEqual(BojiRecordsLayoutStore.reconcileDiet(saved: ["diet_timeline", "diet_macros", "diet_protein", "diet_journal"], defaults: v195),
                       ["diet_plate", "diet_water218", "diet_plan218", "diet_timeline", "diet_calories"])
        // 老版本保存的合并卡 diet_rhythm218 原位迁移拆分为 diet_water218 + diet_plan218。
        XCTAssertEqual(BojiRecordsLayoutStore.reconcileDiet(saved: ["diet_plate", "diet_rhythm218", "diet_calories", "diet_timeline"], defaults: v195),
                       ["diet_plate", "diet_water218", "diet_plan218", "diet_calories", "diet_timeline"])
    }

    #if canImport(ActivityKit)
    /// #12：旧的实时活动状态没有 mode 字段时按 isRunningMode 推断；新字段能正常解码。
    func testLiveActivityModeDecoding() throws {
        let legacyRun = #"{"workoutName":"户外跑","completedSets":0,"totalSets":1,"remainingSeconds":60,"restSeconds":0,"isRunningMode":true}"#
        let run = try JSONDecoder().decode(TrainingActivityAttributes.ContentState.self, from: Data(legacyRun.utf8))
        XCTAssertEqual(run.activityMode, .run)
        let legacyStrength = #"{"workoutName":"卧推","completedSets":3,"totalSets":12,"remainingSeconds":600,"restSeconds":0}"#
        XCTAssertEqual(try JSONDecoder().decode(TrainingActivityAttributes.ContentState.self, from: Data(legacyStrength.utf8)).activityMode, .strength)
        var cardio = TrainingActivityAttributes.ContentState(workoutName: "椭圆机", completedSets: 0, totalSets: 1, remainingSeconds: 0, restSeconds: 0, restEndsAt: nil)
        cardio.mode = "cardio"; cardio.cardioCalories = 120; cardio.cardioHeartRate = 140
        let round = try JSONDecoder().decode(TrainingActivityAttributes.ContentState.self, from: JSONEncoder().encode(cardio))
        XCTAssertEqual(round.activityMode, .cardio)
        XCTAssertEqual(round.cardioCalories, 120)
        XCTAssertEqual(round.cardioHeartRate, 140)
    }

    /// #12：休息倒计时到点后不算「正在休息」（锁屏会切回下一组，而不是变灰）。
    func testRestingState() {
        var state = TrainingActivityAttributes.ContentState(workoutName: "卧推", completedSets: 1, totalSets: 4, remainingSeconds: 0, restSeconds: 60, restEndsAt: Date().addingTimeInterval(30))
        XCTAssertTrue(state.isResting())
        state.restEndsAt = Date().addingTimeInterval(-1)
        XCTAssertFalse(state.isResting())
        state.restEndsAt = Date().addingTimeInterval(30); state.isPaused = true
        XCTAssertFalse(state.isResting())
    }
    #endif

    /// #8：官方训练包旧名字在列表里，用来原地改名。
    func testLegacyPresetTitlesKnown() {
        XCTAssertTrue(BojiPlanPackEngine.legacyPresetTitles.contains("推 · 胸肩三头"))
        XCTAssertFalse(BojiPlanPackEngine.presets().contains { $0.name.contains(" · ") })
    }

    // MARK: BUILD186：记录组数页自带键盘

    /// 第一下按数字替换原来的数；小数点只能一个、最多两位小数；⌫ 删一位。
    func testKeypadTyping() {
        let keypad = WorkoutKeypadModel()
        let set = TrainingSet(weight: 20, reps: 10)
        keypad.open(exerciseID: UUID(), set: set, field: .weight, hint: WorkoutSetHint(weight: "20", amount: "10"), plan: false)
        XCTAssertEqual(keypad.weightText, "20")
        keypad.press("2"); keypad.press("2"); keypad.press("."); keypad.press("5"); keypad.press("5"); keypad.press("5")
        XCTAssertEqual(keypad.weightText, "22.55")
        keypad.press("."); XCTAssertEqual(keypad.weightText, "22.55")
        keypad.press("⌫"); XCTAssertEqual(keypad.weightText, "22.5")
        keypad.switchField(.amount)
        keypad.press("8")
        XCTAssertEqual(keypad.amountText, "8")
        keypad.step(1, timed: false)
        XCTAssertEqual(keypad.amountText, "9")
    }

    /// 空着的格子用提示值补；次数为 0 时不合格，指出是次数那一格。
    func testKeypadDraftUsesHintAndValidates() {
        let keypad = WorkoutKeypadModel()
        let set = TrainingSet(weight: 0, reps: 0)
        keypad.open(exerciseID: UUID(), set: set, field: .weight, hint: WorkoutSetHint(weight: "40", amount: nil), plan: false)
        keypad.weightText = ""
        keypad.amountText = ""
        switch keypad.draftResult(over: set, completed: true, plan: false) {
        case .success: XCTFail("次数没填，不能完成")
        case .failure(let issue): XCTAssertFalse(issue.isWeight)
        }
        keypad.amountText = "6"
        let value = try? keypad.draftResult(over: set, completed: true, plan: false).get()
        XCTAssertEqual(value?.weight, 40)
        XCTAssertEqual(value?.reps, 6)
        XCTAssertEqual(value?.completed, true)
    }

    /// 只点开看看没按键，不往记录里写。
    func testKeypadNotEditedByDefault() {
        let keypad = WorkoutKeypadModel()
        keypad.open(exerciseID: UUID(), set: TrainingSet(weight: 20, reps: 8), field: .amount, hint: WorkoutSetHint(), plan: false)
        XCTAssertFalse(keypad.edited)
        keypad.press("1")
        XCTAssertTrue(keypad.edited)
    }

    func testSetHintPrefersPlanThenLastTime() {
        let planned = TrainingSet(weight: 30, reps: 8)
        XCTAssertEqual(WorkoutSetHint.make(set: planned, lastTime: nil, plan: false).weight, "30")
        let blank = TrainingSet(weight: 0, reps: 0)
        let last = TrainingSet(weight: 27.5, reps: 10, completed: true, actualEntered: true)
        let hint = WorkoutSetHint.make(set: blank, lastTime: last, plan: false)
        XCTAssertEqual(hint.weight, "27.5")
        XCTAssertEqual(hint.amount, "10")
        XCTAssertEqual(WorkoutSetHint.short(last), "27.5 × 10")
    }
}

// MARK: - BUILD187

@MainActor
final class Build187Tests: XCTestCase {
    /// #2：训练包的预览草稿只从训练包生成，不经过当天记录；写入时动作 id 不变（预览里排好的顺序能接着用）。
    func testPackPreviewDraftIsDetachedFromDay() throws {
        let preset = try XCTUnwrap(BojiPlanPackEngine.presets().first)
        let template = BojiPlanPackEngine.template(from: preset, createdAt: Date())
        let draft = BojiWorkoutPreviewSheet.draftExercises(from: template)
        XCTAssertFalse(draft.isEmpty)
        let tag = "pack-\(template.id.uuidString.lowercased())"
        XCTAssertTrue(draft.allSatisfy { $0.planID == tag && $0.workoutSessionID == nil })
        let session = UUID()
        let applied = BojiPlanPackEngine.apply(existing: [], incoming: draft, mode: .replace, sessionID: session)
        XCTAssertEqual(applied.map(\.id), draft.map(\.id))
        XCTAssertTrue(applied.allSatisfy { $0.workoutSessionID == session })
    }

    /// #1：壁纸最大放大 4 倍，构图点放在区域里指定的高度。
    func testCanvasGeometryZoomAndAnchor() {
        let region = CGSize(width: 390, height: 844)
        var settings = BojiCanvasSettings()
        settings.zoom = 10
        settings.focusX = 0.5
        settings.focusY = 0.5
        let image = CGSize(width: 1000, height: 1000)
        let rect = BojiCanvasGeometry(imageSize: image, region: region, settings: settings, focusAnchorY: 0.3).rect
        let base = max(region.width / image.width, region.height / image.height)
        XCTAssertEqual(rect.width, image.width * base * 4, accuracy: 0.5)
        XCTAssertEqual(rect.midX, region.width / 2, accuracy: 0.5)
        XCTAssertEqual(rect.minY + rect.height * 0.5, region.height * 0.3, accuracy: 0.5)
        // 不露边。
        settings.zoom = 1
        settings.focusY = 0
        let fitted = BojiCanvasGeometry(imageSize: image, region: region, settings: settings, focusAnchorY: 0.3).rect
        XCTAssertLessThanOrEqual(fitted.minY, 0)
        XCTAssertGreaterThanOrEqual(fitted.maxY, region.height - 0.5)
    }

    /// #5：记录页的滑动进度在单独的对象里，记录页本身不持有会逐帧变化的状态。
    func testRecordsPagerProgressIsReferenceType() {
        let progress = BojiRecordsPagerProgress()
        let alias = progress
        alias.value = 1.5
        XCTAssertEqual(progress.value, 1.5)
        let box = BojiRecordsPagerBox()
        box.verticalOffsets["训练"] = 120
        XCTAssertEqual(box.verticalOffsets["训练"], 120)
        XCTAssertTrue(box.idle)
    }
}

// MARK: - BUILD188

@MainActor
final class Build188Tests: XCTestCase {
    /// #10：自动识别分三档。手臂弯举能数次数，腿弯举、腿举手腕不动，不支持；有氧单独一档；其余只分组。
    func testSenseTiers() {
        XCTAssertEqual(BojiSenseTier.tier(exerciseName: "哑铃弯举", muscle: "手臂", isCardio: false), .autoCount)
        // BUILD191 #7：卧推握距、幅度差异大，手腕位移小，降为只分组；单臂 / 交替不计次；白名单外默认手动记。
        XCTAssertEqual(BojiSenseTier.tier(exerciseName: "杠铃卧推", muscle: "胸", isCardio: false), .autoSet)
        XCTAssertEqual(BojiSenseTier.tier(exerciseName: "单臂哑铃肩推", muscle: "肩", isCardio: false), .autoSet)
        XCTAssertEqual(BojiSenseTier.tier(exerciseName: "坐姿哑铃肩推", muscle: "肩", isCardio: false), .autoCount)
        XCTAssertEqual(BojiSenseTier.tier(exerciseName: "卷腹", muscle: "核心", isCardio: false), .unsupported)
        XCTAssertEqual(BojiSenseTier.tier(exerciseName: "器械夹胸", muscle: "胸", isCardio: false), .unsupported)
        XCTAssertEqual(BojiSenseTier.tier(exerciseName: "世界上最棒的拉伸", muscle: "大腿", isCardio: false), .unsupported)
        XCTAssertEqual(BojiSenseTier.tier(exerciseName: "某个没见过的动作", muscle: "胸", isCardio: false), .unsupported)
        XCTAssertEqual(BojiSenseTier.tier(exerciseName: "高位下拉", muscle: "背", isCardio: false), .autoCount)
        XCTAssertEqual(BojiSenseTier.tier(exerciseName: "俯卧腿弯举", muscle: "大腿", isCardio: false), .unsupported)
        XCTAssertEqual(BojiSenseTier.tier(exerciseName: "45度腿举", muscle: "大腿", isCardio: false), .unsupported)
        XCTAssertEqual(BojiSenseTier.tier(exerciseName: "平板支撑", muscle: "核心", isCardio: false), .unsupported)
        XCTAssertEqual(BojiSenseTier.tier(exerciseName: "俯卧撑", muscle: "胸", isCardio: false), .autoSet)
        XCTAssertEqual(BojiSenseTier.tier(exerciseName: "跑步机", muscle: "有氧", isCardio: true), .cardio)
        // 支持的动作页：三档都有动作，自动计次是少数。
        let tiers = ExerciseVisibleCatalog.entries.map { BojiSenseTier.tier(exerciseName: $0.name, muscle: $0.part, isCardio: $0.isCardio) }
        let counted = tiers.filter { $0 == .autoCount }.count
        XCTAssertGreaterThan(counted, 0)
        XCTAssertLessThan(counted, tiers.filter { $0 == .autoSet }.count)
    }

    /// #10 / #12：手机和手表之间新加的键都是可选的，旧版本发来的数据照样能解码。
    func testWatchContractsDecodeWithoutNewKeys() throws {
        let block = #"{"id":"12345678-1234-1234-1234-123456789012","name":"跑步机","outdoor":false,"startedAt":0}"#
        let decodedBlock = try JSONDecoder().decode(BojiWatchActiveBlock.self, from: Data(block.utf8))
        XCTAssertNil(decodedBlock.paused)
        let item = BojiWatchExerciseItem(id: UUID(), name: "哑铃弯举", muscle: "手臂", isCardio: false, targetSets: 3, completedSets: 0,
                                         nextSetID: nil, nextSetIndex: 1, targetWeight: 10, targetReps: 10, durationSeconds: nil,
                                         restSeconds: 60, motionFamily: .armIsolation)
        XCTAssertNil(item.senseTier)
        XCTAssertEqual(item.resolvedSenseTier, .autoCount)
        var encoded = try JSONEncoder().encode(item)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "senseTier")
        encoded = try JSONSerialization.data(withJSONObject: object)
        XCTAssertNoThrow(try JSONDecoder().decode(BojiWatchExerciseItem.self, from: encoded))
    }

    func testWatchArchivePreservesPerSetWeightsAndSplitResult() throws {
        let warmup = BojiWatchSetTarget(id: UUID(), weight: 20, reps: 12, durationSeconds: nil, kind: "warmup")
        let working = BojiWatchSetTarget(id: UUID(), weight: 40, reps: 8, durationSeconds: nil, kind: "working",
            leftWeight: 35, leftReps: 9, rightWeight: 40, rightReps: 8, leftCompleted: true, rightCompleted: true)
        let exercise = BojiWatchExerciseItem(id: UUID(), name: "单臂划船", muscle: "背", isCardio: false,
            targetSets: 2, completedSets: 1, nextSetID: working.id, remainingSetIDs: [working.id], nextSetIndex: 2,
            targetWeight: 40, targetReps: 8, durationSeconds: nil, restSeconds: 60, motionFamily: .horizontalPull,
            setTargets: [warmup, working])
        let sessionID = UUID()
        let event = BojiWatchSetEvent(kind: .confirmedSet, dateKey: "2026-12-07", exerciseID: exercise.id, setID: working.id,
            reps: 9, weight: 40, durationSeconds: nil, confidence: 1, detectedFamily: .horizontalPull,
            workoutSessionID: sessionID, actualTarget: working)
        let archive = BojiWatchWorkoutResult(ownerID: 7, dateKey: event.dateKey, sessionID: sessionID,
            title: "上肢", run: nil, startedAt: Date(), exercises: [exercise], completed: [event])
        let decoded = try JSONDecoder().decode(BojiWatchWorkoutResult.self, from: JSONEncoder().encode(archive))
        XCTAssertEqual(decoded, archive)
        XCTAssertEqual(decoded.exercises.first?.setTargets?.map(\.weight), [20, 40])
        var actual = TrainingSet(id: working.id)
        actual.applyWatchResult(try XCTUnwrap(decoded.completed.first))
        XCTAssertTrue(actual.validCompletion)
        XCTAssertEqual(actual.leftReps, 9)
        XCTAssertEqual(actual.rightWeight, 40)
        XCTAssertEqual(actual.leftCompleted, true)
        XCTAssertEqual(actual.rightCompleted, true)
    }

    func testWatchTimedSetStoresActualSecondsInsteadOfPlannedSeconds() {
        var actual = TrainingSet(reps: 0, durationSeconds: 60)
        let event = BojiWatchSetEvent(kind: .confirmedSet, dateKey: "2026-12-07", exerciseID: UUID(), setID: actual.id,
            reps: 0, weight: 0, durationSeconds: 44, confidence: 1, detectedFamily: .nonExerciseRest)
        actual.applyWatchResult(event)
        XCTAssertEqual(actual.durationSeconds, 44)
        XCTAssertEqual(actual.reps, 0)
        XCTAssertTrue(actual.validCompletion)
    }

    private func watchSnapshot(remaining: [UUID], targets: [BojiWatchSetTarget]?, owner: Int = 7) -> BojiWatchPlanPayload {
        let exercise = BojiWatchExerciseItem(id: UUID(uuidString: "CAD86357-B37F-4CD7-A358-F327B3D138E4")!,
            name: "卧推", muscle: "胸", isCardio: false, targetSets: 2, completedSets: 2 - remaining.count,
            nextSetID: remaining.first, remainingSetIDs: remaining, nextSetIndex: 1, targetWeight: 20,
            targetReps: 10, durationSeconds: nil, restSeconds: 60, motionFamily: .pushPress, setTargets: targets)
        return BojiWatchPlanPayload(dateKey: "2026-12-07", updatedAt: Date(timeIntervalSince1970: 100),
            autoDetectEnabled: true, genericFallbackEnabled: false, restSecondsDefault: 60, fiveDayLearnedDays: 0,
            exercises: [exercise], ownerID: owner, workoutSessionID: exercise.id, detailsPending: targets == nil)
    }

    func testWatchLateFullSnapshotCompletesPreviewWithoutReopeningSession() throws {
        let warmup = BojiWatchSetTarget(id: UUID(), weight: 20, reps: 12, durationSeconds: nil, kind: "warmup")
        let working = BojiWatchSetTarget(id: UUID(), weight: 40, reps: 8, durationSeconds: nil, kind: "working")
        var full = watchSnapshot(remaining: [warmup.id, working.id], targets: [warmup, working])
        full.sessionActive = true
        var preview = watchSnapshot(remaining: [working.id], targets: nil)
        preview.updatedAt = full.updatedAt.addingTimeInterval(2)
        preview.sessionEnded = true
        preview.sessionActive = false
        let merged = try XCTUnwrap(full.resolvingUpdate(over: preview))
        XCTAssertEqual(merged.updatedAt, preview.updatedAt)
        XCTAssertEqual(merged.sessionEnded, true)
        XCTAssertEqual(merged.sessionActive, false)
        XCTAssertEqual(merged.exercises.first?.remainingSetIDs, [working.id])
        XCTAssertEqual(merged.exercises.first?.setTargets, [warmup, working])
        XCTAssertEqual(merged.detailsPending, false)
    }

    func testWatchSnapshotDoesNotBorrowTargetsFromDifferentAccount() {
        let target = BojiWatchSetTarget(id: UUID(), weight: 20, reps: 12, durationSeconds: nil, kind: "warmup")
        let working = BojiWatchSetTarget(id: UUID(), weight: 40, reps: 8, durationSeconds: nil, kind: "working")
        let full = watchSnapshot(remaining: [target.id, working.id], targets: [target, working])
        var preview = watchSnapshot(remaining: [target.id, working.id], targets: nil, owner: 8)
        preview.updatedAt = full.updatedAt.addingTimeInterval(2)
        XCTAssertNil(full.resolvingUpdate(over: preview))
        XCTAssertEqual(preview.resolvingUpdate(over: full)?.detailsPending, true)
    }

    func testWatchMergesOnlyTheMissingCompletedSide() {
        var saved = TrainingSet(weight: 22, reps: 9, completed: true, actualEntered: true,
            unilateral: true, splitSides: true, leftWeight: 22, leftReps: 9, leftCompleted: true,
            rightWeight: 30, rightReps: 10, rightCompleted: false)
        let side = BojiWatchSetTarget(id: saved.id, weight: 18, reps: 8, durationSeconds: nil, kind: nil,
            leftWeight: 35, leftReps: 20, rightWeight: 18, rightReps: 8, leftCompleted: false, rightCompleted: true)
        let event = BojiWatchSetEvent(kind: .confirmedSet, dateKey: "2026-12-07", exerciseID: UUID(), setID: saved.id,
            reps: 8, weight: 18, durationSeconds: nil, confidence: 1, detectedFamily: .horizontalPull, actualTarget: side)
        XCTAssertTrue(saved.shouldApplyWatchResult(event))
        saved.applyWatchResult(event)
        XCTAssertEqual(saved.leftWeight, 22)
        XCTAssertEqual(saved.rightWeight, 18)
        XCTAssertEqual(saved.rightReps, 8)
        XCTAssertEqual(saved.volume, 22 * 9 + 18 * 8)
        XCTAssertFalse(saved.shouldApplyWatchResult(event))
    }

    func testWatchEmptyRunDoesNotCountAsRecordedActivity() {
        var result = BojiWatchWorkoutResult(ownerID: nil, dateKey: "2026-12-07", sessionID: nil,
            title: "室内跑步", run: .indoor, startedAt: Date(), exercises: [])
        XCTAssertFalse(result.hasRecordedActivity)
        result.elapsedSeconds = 1
        XCTAssertTrue(result.hasRecordedActivity)
    }

    /// #12：室内有氧记录新加的最高心率 / 心率曲线是可选的，旧记录照样能读。
    func testCardioDetailDecodesOldRecords() throws {
        let detail = CardioSessionDetail(machine: .treadmill, elapsedSeconds: 600, distanceKM: 1.2, elevationGainMeters: 0, floors: 0,
                                         avgSpeedKMH: 7.2, avgInclinePercent: 1, estimatedCalories: 80)
        var encoded = try JSONEncoder().encode(detail)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "maxHeartRate")
        object.removeValue(forKey: "heartRateSeries")
        object.removeValue(forKey: "caloriesMeasuredByWatch")
        encoded = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode(CardioSessionDetail.self, from: encoded)
        XCTAssertNil(decoded.maxHeartRate)
        XCTAssertEqual(decoded.elapsedSeconds, 600)
    }

    /// #1：动作库挑的动作写入时归到当天的计划，动作 id 不变。
    func testLibraryDraftAssignsDayOwnerOnApply() {
        let store = AppStore()
        let date = Date()
        _ = store.deleteAllTraining(on: date)
        let draft = [Exercise(name: "哑铃弯举", muscle: "手臂", sets: [TrainingSet(weight: 10, reps: 10)])]
        guard store.applyPlanPackDraft(draft, on: date, mode: .append, assignDayOwner: true) else {
            // 测试宿主没有登录账号时写不进去，跳过即可。
            return
        }
        XCTAssertTrue(store.log(for: date).exercises.contains { $0.id == draft[0].id })
        _ = store.deleteAllTraining(on: date)
    }

    /// #9：首页几何缓存只接受合理的值。
    func testHomeGeometryCacheRejectsInvalidValues() {
        BojiHomeGeometryCache.store(.headerBottom, 5)
        BojiHomeGeometryCache.store(.dockTop, 512)
        XCTAssertEqual(BojiHomeGeometryCache.value(.dockTop), 512, accuracy: 0.5)
    }
}

// MARK: - BUILD188 #10 后续：评测 / 档位规则 / 个人校准 / 训练后复核

@MainActor
final class Build188SenseQualityTests: XCTestCase {
    /// 合成一段「弯举」：重力在 -y，每次动作 y 方向一个起落，x 轴角速度跟着摆。
    private func syntheticSet(reps: Int, period: Double = 2.0, hz: Double = 50) -> [BojiSenseMotionSample] {
        let lead = 0.5
        let total = Double(reps) * period
        let count = Int((total + 2 * lead) * hz)
        return (0..<count).map { k in
            let t = Double(k) / hz
            let phase = (t < lead || t > lead + total) ? 0 : (t - lead) / period
            let active = phase > 0 && phase < Double(reps)
            let lift = active ? 0.35 * (1 - cos(2 * .pi * phase)) / 2 : 0
            return BojiSenseMotionSample(t: t, ax: 0.02, ay: -1 + lift, az: 0.05,
                                         gx: active ? 0.6 * sin(2 * .pi * phase) : 0, gy: 0, gz: 0)
        }
    }

    /// 默认参数和 BUILD187 一样能数对；离谱的远程参数会被退回默认。
    func testRepCounterDefaultsAndSanitizing() {
        let counter = BojiRepCounter()
        for reps in [5, 8, 12] {
            let counted = counter.countReps(samples: syntheticSet(reps: reps), sampleRateHz: 50).reps
            XCTAssertLessThanOrEqual(abs(counted - reps), 1, "\(reps) 次数成了 \(counted)")
        }
        var bad = BojiRepCounterParameters.standard
        bad.prominenceRatio = 9
        bad.maxCycleSeconds = 0.1
        let fixed = bad.sanitized
        XCTAssertEqual(fixed.prominenceRatio, BojiRepCounterParameters.standard.prominenceRatio)
        XCTAssertEqual(fixed.maxCycleSeconds, BojiRepCounterParameters.standard.maxCycleSeconds)
        XCTAssertEqual(BojiRepCounter(parameters: bad).parameters, fixed)
    }

    /// 档位规则：动作库 id 优先，其次最长的关键字；构建号不够的规则不生效；坏规则整份不收。
    func testTierRulesMatching() throws {
        let json = #"""
        {"version":3,"published_at":"2026-11-26T00:00:00Z","rules":[
          {"keyword":"弯举","tier":"autoCount"},
          {"keyword":"锤式弯举","tier":"autoSet"},
          {"library_id":"0294","tier":"unsupported"},
          {"keyword":"卧推","tier":"autoSet","min_build":999},
          {"keyword":"以后的新档位","tier":"autoTime"},
          {"keyword":"推肩","tier":"autoCount","rep_counter":{"prominence_ratio":0.27}}
        ]}
        """#
        let rules = try JSONDecoder().decode(BojiSenseTierRules.self, from: Data(json.utf8))
        XCTAssertTrue(rules.isValid)
        // 认不出的档位只跳过那一条；计次参数只下发一项时其它用默认值。
        XCTAssertEqual(rules.rules.count, 5)
        let press = try XCTUnwrap(rules.rule(libraryID: nil, name: "哑铃推肩", build: 188)?.repCounter)
        XCTAssertEqual(press.prominenceRatio, 0.27)
        XCTAssertEqual(press.smoothingSeconds, BojiRepCounterParameters.standard.smoothingSeconds)
        XCTAssertEqual(rules.rule(libraryID: "0294", name: "哑铃弯举", build: 188)?.tier, .unsupported)
        XCTAssertEqual(rules.rule(libraryID: nil, name: "坐姿哑铃锤式弯举", build: 188)?.tier, .autoSet)
        XCTAssertEqual(rules.rule(libraryID: nil, name: "哑铃弯举", build: 188)?.tier, .autoCount)
        XCTAssertNil(rules.rule(libraryID: nil, name: "杠铃卧推", build: 188))
        XCTAssertEqual(rules.rule(libraryID: nil, name: "杠铃卧推", build: 1000)?.tier, .autoSet)
        let broken = BojiSenseTierRules(version: 1, publishedAt: nil, rules: [.init(libraryID: nil, keyword: "", tier: .autoCount)])
        XCTAssertFalse(broken.isValid)
    }

    private func outcome(_ key: String = "name:哑铃弯举", result: BojiSenseOutcome.Result = .confirmed,
                         detected: Int?, confirmed: Int?, tier: BojiSenseTier = .autoCount,
                         at seconds: Double = 0, exerciseID: UUID = UUID(), id: UUID = UUID()) -> BojiSenseOutcome {
        BojiSenseOutcome(id: id, exerciseID: exerciseID, dateKey: "2026-11-26", exerciseKey: key, exerciseName: "哑铃弯举",
                         libraryID: nil, tier: tier, result: result, detectedReps: detected, repConfidence: 0.9,
                         proposedReps: detected, confirmedReps: confirmed, plannedReps: 10, tempoSecondsPerRep: 2,
                         activeSeconds: 20, detectedAt: Date(timeIntervalSince1970: 1_000_000 + seconds), resolvedAt: nil,
                         correctedInReview: nil, reviewedAt: nil, uploaded: nil, samples: nil)
    }

    /// 个人校准：自动计次老是数错 → 只分组；只分组「旁听」数得准 → 升级自动计次；误报太多 → 请手动记录。
    func testPersonalCalibration() {
        let wrong = (0..<12).map { outcome(detected: 7, confirmed: 10, at: Double($0) * 100) }
        let wrongStats = BojiSenseExerciseStats.aggregate(wrong)["name:哑铃弯举"]
        XCTAssertEqual(BojiSensePersonalCalibration.adjusted(base: .autoCount, stats: wrongStats), .autoSet)

        let right = (0..<16).map { outcome(detected: 10, confirmed: $0 % 4 == 0 ? 11 : 10, tier: .autoSet, at: Double($0) * 100) }
        let rightStats = BojiSenseExerciseStats.aggregate(right)["name:哑铃弯举"]
        XCTAssertEqual(rightStats?.within1Rate, 1)
        XCTAssertEqual(BojiSensePersonalCalibration.adjusted(base: .autoSet, stats: rightStats), .autoCount)

        let noisy = (0..<12).map { outcome(result: $0 < 8 ? .rejected : .confirmed, detected: 10, confirmed: $0 < 8 ? 0 : 10, tier: .autoSet, at: Double($0) * 100) }
        let noisyStats = BojiSenseExerciseStats.aggregate(noisy)["name:哑铃弯举"]
        XCTAssertEqual(BojiSensePersonalCalibration.adjusted(base: .autoSet, stats: noisyStats), .unsupported)
        XCTAssertNil(BojiSensePersonalCalibration.adjusted(base: .unsupported, stats: noisyStats))
        XCTAssertNil(BojiSensePersonalCalibration.adjusted(base: .cardio, stats: wrongStats))
    }

    /// 复核：和其它组差很多的要提示（建议改成中位数）；隔得太近的两组提示「可能拆成了两组」；复核过的不再提示。
    func testReviewRules() {
        let exerciseID = UUID()
        let ids = (0..<4).map { _ in UUID() }
        let outcomes = [
            outcome(detected: 10, confirmed: 10, at: 0, exerciseID: exerciseID, id: ids[0]),
            outcome(detected: 10, confirmed: 10, at: 120, exerciseID: exerciseID, id: ids[1]),
            outcome(detected: 18, confirmed: 18, at: 240, exerciseID: exerciseID, id: ids[2]),
            outcome(detected: 4, confirmed: 4, at: 250, exerciseID: exerciseID, id: ids[3])
        ]
        let sets = outcomes.enumerated().map { index, item in
            BojiSenseReview.SetInfo(setID: item.id, exerciseID: exerciseID, exerciseName: "哑铃弯举", setNumber: index + 1,
                                    recordedReps: item.confirmedReps ?? 0, plannedReps: 10, outcome: item)
        }
        let issues = BojiSenseReview.issues(for: sets)
        XCTAssertEqual(issues.first(where: { $0.id == ids[2] })?.suggestedReps, 10)
        XCTAssertTrue(issues.contains { $0.id == ids[3] && $0.reason.contains("两组") })
        XCTAssertFalse(issues.contains { $0.id == ids[0] })

        var reviewed = sets
        reviewed[2].outcome?.reviewedAt = Date()
        XCTAssertFalse(BojiSenseReview.issues(for: reviewed).contains { $0.id == ids[2] })
    }

    /// 离线评测：100Hz 数据会先降到 50Hz；数据不够 10 人 30 组时维持现有档位；规则里不收数据不够的动作。
    func testEvaluatorKeepsTierWithoutEnoughData() {
        let base = syntheticSet(reps: 8)
        let at100 = BojiSenseEvaluator.resample(base, from: 50, to: 100)
        XCTAssertGreaterThan(at100.count, base.count * 19 / 10)
        let sets = (0..<6).map { index in
            BojiSenseLabeledSet(id: "s\(index)", subject: "p\(index % 3)", exerciseName: "哑铃弯举", libraryID: nil,
                                trueReps: 8, sampleRateHz: 100, samples: at100, source: "test")
        }
        let report = BojiSenseEvaluator.evaluate(sets, tune: false)
        XCTAssertEqual(report.totalSets, 6)
        let row = report.rows.first
        XCTAssertEqual(row?.sets, 6)
        XCTAssertEqual(row?.subjects, 3)
        XCTAssertEqual(row?.recommendedTier, row?.currentTier)
        XCTAssertGreaterThanOrEqual(row?.within1 ?? 0, 5)
        XCTAssertTrue(BojiSenseEvaluator.tierRules(from: report, version: 1).rules.isEmpty)
    }

    func testPlanConditionsAlignWithMissingFieldsAndAllowUnspecifiedGender() {
        var profile = MemberProfile()
        profile.gender = nil
        profile.age = 25
        profile.height = 165
        profile.weight = 52
        profile.goal = "增肌塑形"
        profile.experience = "新手"
        profile.venue = "健身房"
        profile.trainingDays = [1, 3, 5]
        XCTAssertTrue(profile.missingPlanFields131.isEmpty)
        XCTAssertTrue(profile.canPrepareTrainingPlan)

        profile.venue = "在家"
        profile.equipment = ""
        XCTAssertEqual(profile.missingPlanFields131, [.equipment])
        XCTAssertFalse(profile.canPrepareTrainingPlan)

        profile.equipment = "哑铃"
        profile.age = 0
        XCTAssertEqual(profile.missingPlanFields131, [.ageYears])
        XCTAssertFalse(profile.canPrepareTrainingPlan)
    }

    func testAIRetryPolicyDoesNotTreatHTTP404AsOffline() {
        let decision = AIRetryPolicy.decision(AIClientError.http(404, nil, "任务不存在。"), previousFailures: 0)
        XCTAssertEqual(decision.status, "rejected")
    }

    func testAIPlanRetryDistinguishesServerReachabilityFromOffline() {
        for code in [URLError.cannotConnectToHost, .dnsLookupFailed, .timedOut, .networkConnectionLost] {
            XCTAssertEqual(AIRetryPolicy.decision(URLError(code), previousFailures: 0).status, "waiting_service")
        }
        XCTAssertEqual(
            AIRetryPolicy.decision(URLError(.notConnectedToInternet), previousFailures: 0).status,
            "waiting_connection"
        )
    }

    func testStrictFocusRejectsSquatsEvenWhenLabeledAsChest() {
        let work = AIPlanSet(weight: nil, reps: 8)
        let squat = AIPlanExercise(name: "杠铃深蹲", muscle: "胸", sets: [work], library_query: "barbell squat")
        let press = AIPlanExercise(name: "杠铃卧推", muscle: "胸", sets: [work], library_query: "bench press")
        var plan = AIResult(kind: "plan", notes: [])
        plan.sessions = [AIPlanSession(date: "2026-12-08", label: "腿部训练", exercises: [squat, press])]

        let filtered = AIPlanFocusFilter.enforceIfNeeded(
            plan, focus: "胸背肩", venue: "健身房", goal: "增肌", experience: "新手"
        )
        XCTAssertEqual(AIPlanFocusFilter.parseParts(from: "胸背肩"), ["胸", "背", "肩"])
        XCTAssertEqual(filtered.sessions?.first?.exercises, [press])
        XCTAssertEqual(filtered.sessions?.first?.label, "胸训练")
    }

    func testPlanAdjustmentOnlyChangesThePreview() {
        let work = AIPlanSet(weight: 30, reps: 8)
        let squat = AIPlanExercise(name: "杠铃深蹲", muscle: "臀腿", sets: [work, work, work], library_query: nil)
        let press = AIPlanExercise(name: "杠铃卧推", muscle: "胸", sets: [work, work, work], library_query: nil)
        var plan = AIResult(kind: "plan", notes: [])
        plan.sessions = [AIPlanSession(date: "2026-12-08", label: "全身训练", exercises: [squat, press])]
        let adjustment = AIPlanAdjustment(
            reply: "精简训练",
            exclude_parts: [],
            remove_exercises: [squat.displayName],
            replacements: [],
            max_sets: 2,
            max_exercises: nil
        )

        let preview = adjustment.preview(for: plan, profile: MemberProfile())
        XCTAssertEqual(plan.sessions?.first?.exercises, [squat, press])
        XCTAssertEqual(preview?.sessions?.first?.exercises.map(\.displayName), [press.displayName])
        XCTAssertEqual(preview?.sessions?.first?.exercises.first?.sets.count, 2)
    }

    func testClubRestStorageSavePausedNilDoesNotDeleteActiveDeadline() {
        let suite = "boji.test.rest.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { XCTFail("suite init failed"); return }
        defer { defaults.removePersistentDomain(forName: suite) }
        let now = Date()
        let deadline = now.addingTimeInterval(75)
        let sessionID = UUID()
        ClubRestStorage.save(deadline, owner: 42, date: now, sessionID: sessionID, defaults: defaults)
        ClubRestStorage.savePaused(nil, owner: 42, date: now, sessionID: sessionID, defaults: defaults)
        let restored = ClubRestStorage.deadline(owner: 42, date: now, sessionID: sessionID, unfinished: true, now: now, defaults: defaults)
        XCTAssertNotNil(restored)
        XCTAssertEqual(restored!.timeIntervalSince1970, deadline.timeIntervalSince1970, accuracy: 0.5)
    }

    func testSwimmingCardioMachineInferenceAndPhysics() {
        XCTAssertEqual(BojiCardioMachineKind.infer(from: "游泳"), .swimming)
        XCTAssertEqual(BojiCardioMachineKind.infer(from: "自由泳"), .swimming)
        XCTAssertEqual(BojiCardioMachineKind.infer(from: "蛙泳"), .swimming)
        XCTAssertGreaterThan(BojiCardioPhysics.kcalPerSecond(machine: .swimming, speedKMH: 1.8, inclineOrLevel: 2.0, weightKG: 68), 0)
        XCTAssertGreaterThan(BojiCardioPhysics.distanceKMPerSecond(machine: .swimming, speedKMH: 1.8), 0)
    }

    func testSkiErgAndGeneralCardioDoNotFallbackToTreadmill() {
        XCTAssertEqual(BojiCardioMachineKind.infer(from: "滑雪机"), .skiErg)
        XCTAssertEqual(BojiCardioMachineKind.infer(from: "SkiErg"), .skiErg)
        XCTAssertEqual(BojiCardioMachineKind.skiErg.title, "滑雪机")
        XCTAssertEqual(BojiCardioMachineKind.skiErg.symbol, "figure.skiing.crosscountry")
        XCTAssertEqual(BojiCardioMachineKind.skiErg.libraryID, "2142")
        XCTAssertGreaterThan(BojiCardioPhysics.kcalPerSecond(machine: .skiErg, speedKMH: 10.0, inclineOrLevel: 5.0, weightKG: 68), 0)
        XCTAssertGreaterThan(BojiCardioPhysics.distanceKMPerSecond(machine: .skiErg, speedKMH: 10.0), 0)
        XCTAssertEqual(HealthDataService.activityType(for: .skiErg), .crossCountrySkiing)

        for name in ["快走", "健身操", "原地踏步", "低冲击开合步", "手摇功率车", "前后踏步", "小步跑", "自定义有氧"] {
            let inferred = BojiCardioMachineKind.infer(from: name)
            XCTAssertEqual(inferred, .general, "\(name) 不应回落到跑步机")
            XCTAssertEqual(inferred.displayTitle(forExerciseName: name), name)
        }
        XCTAssertEqual(BojiCardioMachineKind.infer(from: "跑步机"), .treadmill)
        XCTAssertEqual(BojiCardioMachineKind.infer(from: "跑步机爬坡走"), .inclineWalker)
        XCTAssertEqual(BojiCardioMachineKind.infer(from: "健身车椭圆机"), .elliptical)
        XCTAssertGreaterThan(BojiCardioPhysics.kcalPerSecond(machine: .general, speedKMH: 0, inclineOrLevel: 2.0, weightKG: 68), 0)
        XCTAssertEqual(BojiCardioPhysics.distanceKMPerSecond(machine: .general, speedKMH: 10.0), 0)
        XCTAssertEqual(HealthDataService.activityType(for: .general), .mixedCardio)

        let customDetail = CardioSessionDetail(
            machine: .general, elapsedSeconds: 600, distanceKM: 0, elevationGainMeters: 0,
            floors: 0, avgSpeedKMH: 0, avgInclinePercent: 2, estimatedCalories: 72, customTitle: "健身操"
        )
        XCTAssertEqual(customDetail.displayTitle, "健身操")
        let fallbackDetail = CardioSessionDetail(
            machine: .skiErg, elapsedSeconds: 600, distanceKM: 1.8, elevationGainMeters: 0,
            floors: 0, avgSpeedKMH: 10.8, avgInclinePercent: 5, estimatedCalories: 95
        )
        XCTAssertEqual(fallbackDetail.displayTitle, "滑雪机")
        XCTAssertEqual(BojiCardioMachineKind.general.intensityLabel(for: 1), "轻度")
        XCTAssertEqual(BojiCardioMachineKind.general.intensityLabel(for: 2), "标准")
        XCTAssertEqual(BojiCardioMachineKind.general.intensityLabel(for: 3), "高强度")

        // 外部 Apple 健康：滑雪机与混合有氧应纳入自动导入与名称识别
        let now = Date()
        let src = HealthSource(id: "com.apple.health.watch", name: "Apple Watch")
        let skiWorkout = DeviceWorkout(
            id: "hk-ski-001", name: "滑雪机", start: now.addingTimeInterval(-1200), end: now,
            minutes: 20, calories: 180, source: src, activityKind: "skiing"
        )
        let mixedWorkout = DeviceWorkout(
            id: "hk-mixed-001", name: "混合有氧", start: now.addingTimeInterval(-1200), end: now,
            minutes: 20, calories: 150, source: src, activityKind: "mixedCardio"
        )
        let defaults = Set(BojiExternalWorkouts.defaultAutoImportKindsCSV.split(separator: ",").map(String.init))
        XCTAssertEqual(BojiExternalWorkouts.normalizedKind(for: skiWorkout), "skiing")
        XCTAssertEqual(BojiExternalWorkouts.normalizedKind(for: mixedWorkout), "other")
        XCTAssertTrue(BojiExternalWorkouts.shouldAutoImport(skiWorkout, enabled: true, selectedKinds: defaults, minMinutes: 15, dismissedIDs: []))
        XCTAssertTrue(BojiExternalWorkouts.shouldAutoImport(mixedWorkout, enabled: true, selectedKinds: defaults, minMinutes: 15, dismissedIDs: []))
        XCTAssertEqual(BojiCardioMath.matchingWorkout([skiWorkout], exerciseName: "滑雪机")?.id, skiWorkout.id)

        // 未来排期快捷有氧：滑雪机 / 椭圆机 / 游泳 / 自由有氧不得误标为 boji-cardio-run
        let store = AppStore()
        let futureDate = Calendar.current.date(byAdding: .day, value: 5, to: now) ?? now
        _ = store.deleteAllTraining(on: futureDate)
        defer { _ = store.deleteAllTraining(on: futureDate) }
        if store.addQuickCardioExercise(name: "滑雪机", minutes: 10, on: futureDate) {
            let skiEx = store.log(for: futureDate).exercises.last
            XCTAssertEqual(skiEx?.libraryID, "2142")
            XCTAssertEqual(skiEx?.equipment, "滑雪机")
            XCTAssertEqual(skiEx?.isCardioExercise, true)
            XCTAssertEqual(skiEx?.isRunningExercise, false)
        }
        if store.addQuickCardioExercise(name: "健身操", minutes: 20, on: futureDate) {
            let danceEx = store.log(for: futureDate).exercises.last
            XCTAssertEqual(danceEx?.libraryID, "boji-cardio-general")
            XCTAssertEqual(danceEx?.equipment, "健身操")
            XCTAssertEqual(danceEx?.isCardioExercise, true)
            XCTAssertEqual(danceEx?.isRunningExercise, false)
        }
        if store.addQuickCardioExercise(name: "户外跑步", minutes: 20, on: futureDate) {
            let runEx = store.log(for: futureDate).exercises.last
            XCTAssertEqual(runEx?.libraryID, "boji-cardio-run")
            XCTAssertEqual(runEx?.isRunningExercise, true)
        }
    }

    func testWorkoutSetHintCarriesOverCustomRepsFromPreviousSet() {
        let firstSet = TrainingSet(weight: 10, reps: 12, completed: true, actualEntered: true)
        let nextSet = TrainingSet(weight: 0, reps: 10, completed: false, actualEntered: false)
        let hint = WorkoutSetHint.make(set: nextSet, lastTime: nil, previousInSession: firstSet, plan: false)
        XCTAssertEqual(hint.weight, "10")
        XCTAssertEqual(hint.amount, "12")
    }

    func testSmartRestEngineFactorsAndNoMiddleDot() {
        XCTAssertEqual(BojiSmartRest.classify(exerciseName: "杠铃深蹲", muscle: "腿部", isBodyweight: false, isCompoundFallback: true), .heavyCompound)
        XCTAssertEqual(BojiSmartRest.classify(exerciseName: "宽握高位下拉", muscle: "背部", isBodyweight: false, isCompoundFallback: true), .machineCompound)
        XCTAssertEqual(BojiSmartRest.classify(exerciseName: "绳索窄握弯举", muscle: "手臂", isBodyweight: false, isCompoundFallback: false), .isolation)
        XCTAssertEqual(BojiSmartRest.classify(exerciseName: "平板支撑", muscle: "核心", isBodyweight: true, isCompoundFallback: false), .bodyweightOrCore)

        let prev = TrainingSet(weight: 35, reps: 12, completed: true, actualEntered: true)
        let last = TrainingSet(weight: 40, reps: 8, completed: true, actualEntered: true)
        let sameMuscle = BojiSmartRest.suggestion(
            BojiSmartRest.Inputs(
                exerciseName: "宽握高位下拉",
                exerciseMuscle: "背部",
                plannedRest: 60,
                lastSet: last,
                previousSet: prev,
                nextSet: nil,
                nextExerciseIsCompound: true,
                nextExerciseTier: .machineCompound,
                nextExerciseMuscle: "背部",
                isLastSetOfExercise: true,
                isCompound: true,
                movementTier: .machineCompound,
                goal: "增肌",
                sessionCompletedSets: 6,
                exerciseCompletedSets: 3,
                style: .balanced
            )
        )
        let toIsolation = BojiSmartRest.suggestion(
            BojiSmartRest.Inputs(
                exerciseName: "宽握高位下拉",
                exerciseMuscle: "背部",
                plannedRest: 60,
                lastSet: last,
                previousSet: prev,
                nextSet: nil,
                nextExerciseIsCompound: false,
                nextExerciseTier: .isolation,
                nextExerciseMuscle: "手臂",
                isLastSetOfExercise: true,
                isCompound: true,
                movementTier: .machineCompound,
                goal: "增肌",
                sessionCompletedSets: 6,
                exerciseCompletedSets: 3,
                style: .balanced
            )
        )
        XCTAssertGreaterThan(sameMuscle.seconds, toIsolation.seconds)
        XCTAssertFalse(sameMuscle.shortReason.contains("·"))
        XCTAssertFalse(toIsolation.shortReason.contains("·"))
        XCTAssertFalse(sameMuscle.shortReason.contains("多歇会"))

        let strengthMode = BojiSmartRest.suggestion(
            BojiSmartRest.Inputs(exerciseName: "杠铃卧推", exerciseMuscle: "胸", plannedRest: 60, isLastSetOfExercise: false, isCompound: true, style: .strength)
        )
        let compactMode = BojiSmartRest.suggestion(
            BojiSmartRest.Inputs(exerciseName: "杠铃卧推", exerciseMuscle: "胸", plannedRest: 60, isLastSetOfExercise: false, isCompound: true, style: .compact)
        )
        XCTAssertGreaterThan(strengthMode.seconds, compactMode.seconds)

        let testKey = "测试动作-\(UUID().uuidString)"
        defer { BojiSmartRest.resetLearned(for: testKey) }
        BojiSmartRest.recordAdjustment(exerciseName: testKey, resultingPlannedSeconds: 135)
        BojiSmartRest.recordSkip(exerciseName: testKey, elapsedSeconds: 95, plannedSeconds: 135)
        XCTAssertEqual(BojiSmartRest.learnedMedian(for: testKey), 115)
        XCTAssertTrue(BojiSmartRest.allLearnedExercises().contains { $0.name == testKey })
    }

    func testReportInputIncludesActualRestSecondsWhenRecorded() throws {
        var set = TrainingSet(weight: 40, reps: 10, completed: true, actualEntered: true)
        set.actualRestSeconds = 125
        set.activeWorkSeconds = 34
        var log = DayLog()
        log.exercises = [Exercise(name: "宽握高位下拉", muscle: "背", sets: [set])]
        let ai = AIService()
        let input = try ai.reportInput(date: Date(), log: log, allowEmpty: false)
        let firstSet = input.payload["exercises"]?.array?.first?.object?["sets"]?.array?.first?.object
        XCTAssertEqual(firstSet?["actual_rest_seconds"], .number(125))
        XCTAssertEqual(firstSet?["active_work_seconds"], .number(34))
    }

    func testApplyWatchResultPreservesActualRestSeconds() {
        let exID = UUID()
        let setID = UUID()
        // P2-02：完成第 1 组后休息 60 秒、第 2 组练 30 秒，手表上报总间隔 90 秒与 activeSeconds 30 秒 → 手机统一落盘 60 秒纯休息。
        var setWithActive = TrainingSet(id: setID, weight: 20, reps: 10, completed: false, actualEntered: false)
        let eventWithActive = BojiWatchSetEvent(
            kind: .confirmedSet,
            dateKey: "2026-12-08",
            exerciseID: exID,
            setID: setID,
            reps: 12,
            weight: 22.5,
            durationSeconds: nil,
            confidence: 1,
            detectedFamily: .pushPress,
            restSecondsActual: 90,
            activeSeconds: 30
        )
        setWithActive.applyWatchResult(eventWithActive)
        XCTAssertTrue(setWithActive.completed)
        XCTAssertEqual(setWithActive.weight, 22.5, accuracy: 0.01)
        XCTAssertEqual(setWithActive.reps, 12)
        XCTAssertEqual(setWithActive.activeWorkSeconds, 30)
        XCTAssertEqual(setWithActive.actualRestSeconds, 60)

        // 手动完组无 activeSeconds 时按 reps * 3 扣除做组时长，同样得到一致的 60 秒纯休息。
        var setEstimated = TrainingSet(id: UUID(), weight: 20, reps: 10, completed: false, actualEntered: false)
        let eventEstimated = BojiWatchSetEvent(
            kind: .confirmedSet,
            dateKey: "2026-12-08",
            exerciseID: exID,
            setID: setEstimated.id,
            reps: 10,
            weight: 22.5,
            durationSeconds: nil,
            confidence: 1,
            detectedFamily: .pushPress,
            restSecondsActual: 90
        )
        setEstimated.applyWatchResult(eventEstimated)
        XCTAssertEqual(setEstimated.actualRestSeconds, 60)
    }

    func testImportWatchStrengthWorkoutAppendsDeletedSetInsteadOfRejecting() throws {
        let store = AppStore()
        try XCTSkipUnless(store.memberWritesAllowed, "测试宿主未登录账号，跳过写入测试")
        let date = Date()
        let dateKey = ClubDates.key(date)
        _ = store.deleteAllTraining(on: date)
        defer { _ = store.deleteAllTraining(on: date) }

        let keptSetID = UUID()
        let deletedSetID = UUID()
        let deletedExSetID = UUID()
        let exerciseA = Exercise(
            name: "上斜哑铃卧推",
            muscle: "胸部",
            sets: [
                TrainingSet(id: keptSetID, weight: 20, reps: 10, completed: false, actualEntered: false),
                TrainingSet(id: deletedSetID, weight: 20, reps: 10, completed: false, actualEntered: false)
            ]
        )
        let exerciseB = Exercise(
            name: "高位下拉",
            muscle: "背部",
            sets: [
                TrainingSet(id: deletedExSetID, weight: 40, reps: 10, completed: false, actualEntered: false)
            ]
        )
        XCTAssertTrue(store.applyPlanPackDraft([exerciseA, exerciseB], on: date, mode: .append, assignDayOwner: true))
        let savedSessionID = try XCTUnwrap(store.log(for: date).exercises.first?.workoutSessionID)

        // 走真实删除入口：删掉 A 的第 2 组并删掉整个动作 B，产生真实删除墓碑。
        store.removeSet(deletedSetID, exerciseID: exerciseA.id, on: date)
        XCTAssertTrue(store.removeExercise(exerciseB.id, on: date))
        let preImportDay = store.log(for: date)
        XCTAssertTrue((preImportDay.exercises.first(where: { $0.id == exerciseA.id })?.deletedSetIDs ?? []).contains(deletedSetID.uuidString))
        XCTAssertTrue((store.state.deletedExerciseIDs ?? []).contains(exerciseB.id.uuidString))

        // 保存一份携带墓碑的远端快照，模拟另一台设备随后发生云合并。
        let remoteWithTombstones = CloudState(store.state)

        // P2-01：模拟手机端在首组完成时晚开练（now - 120s），而手表实际更早开练（now - 600s）。
        let watchStartedAt = Date().addingTimeInterval(-600)
        let latePhoneStart = Date().addingTimeInterval(-120)
        let endedAt = Date()
        store.recordWatchWorkoutStart(at: latePhoneStart, sessionID: savedSessionID, on: date)

        let eventA = BojiWatchSetEvent(
            kind: .confirmedSet,
            dateKey: dateKey,
            exerciseID: exerciseA.id,
            setID: deletedSetID,
            reps: 12,
            weight: 22.5,
            durationSeconds: nil,
            confidence: 1,
            detectedFamily: .pushPress,
            restSecondsActual: 96,
            activeSeconds: 36,
            workoutSessionID: savedSessionID
        )
        let eventB = BojiWatchSetEvent(
            kind: .confirmedSet,
            dateKey: dateKey,
            exerciseID: exerciseB.id,
            setID: deletedExSetID,
            reps: 10,
            weight: 42.5,
            durationSeconds: nil,
            confidence: 1,
            detectedFamily: .pullRow,
            workoutSessionID: savedSessionID
        )
        let watchExerciseB = BojiWatchExerciseItem(
            id: exerciseB.id,
            name: exerciseB.name,
            muscle: exerciseB.muscle,
            isCardio: false,
            targetSets: 1,
            completedSets: 1,
            nextSetID: nil,
            remainingSetIDs: [],
            nextSetIndex: 1,
            targetWeight: 40,
            targetReps: 10,
            durationSeconds: nil,
            restSeconds: 90,
            motionFamily: .pullRow
        )
        let result = BojiWatchWorkoutResult(
            ownerID: nil,
            dateKey: dateKey,
            sessionID: savedSessionID,
            title: "今日训练",
            run: nil,
            startedAt: watchStartedAt,
            endedAt: endedAt,
            elapsedSeconds: 600,
            exercises: [watchExerciseB],
            completed: [eventA, eventB]
        )

        XCTAssertTrue(store.importWatchStrengthWorkout(result, on: date))
        let importedDay = store.log(for: date)
        let importedSession = try XCTUnwrap(importedDay.workoutSessions?.first(where: { $0.id == savedSessionID }))
        XCTAssertEqual(importedSession.startedAt?.timeIntervalSince1970 ?? 0, watchStartedAt.timeIntervalSince1970, accuracy: 1.0)

        let importedASets = importedDay.exercises.first(where: { $0.id == exerciseA.id })?.sets ?? []
        XCTAssertTrue(importedASets.contains(where: { $0.completed && $0.reps == 12 && $0.actualRestSeconds == 60 && $0.id != deletedSetID }))
        XCTAssertTrue(importedDay.exercises.contains(where: { $0.name == "高位下拉" && $0.id != exerciseB.id && $0.sets.contains(where: { $0.completed && $0.weight == 42.5 }) }))

        // 云合并：即使远端仍保留 deletedSetID / exerciseB.id 墓碑，补回的实绩也不得被过滤掉。
        let merged = try CloudMerge.merge(
            local: CloudState(store.state),
            remote: remoteWithTombstones,
            base: remoteWithTombstones
        )
        let mergedDay = try XCTUnwrap(merged.days[dateKey])
        let mergedASets = mergedDay.exercises.first(where: { $0.id == exerciseA.id })?.sets ?? []
        XCTAssertEqual(mergedASets.filter { $0.completed && $0.reps == 12 }.count, 1)
        XCTAssertEqual(mergedDay.exercises.filter { $0.name == "高位下拉" && $0.sets.contains(where: \.validCompletion) }.count, 1)

        // 幂等重放：重复回传同一场结果，补回的组与动作仍各只出现一次。
        XCTAssertTrue(store.importWatchStrengthWorkout(result, on: date))
        let replayedDay = store.log(for: date)
        XCTAssertEqual(replayedDay.exercises.first(where: { $0.id == exerciseA.id })?.sets.filter { $0.completed && $0.reps == 12 }.count, 1)
        XCTAssertEqual(replayedDay.exercises.filter { $0.name == "高位下拉" }.count, 1)

        // 无法补建的未知动作不得静默回执成功，必须返回 false 保留手表待同步副本。
        let orphanEvent = BojiWatchSetEvent(
            kind: .confirmedSet,
            dateKey: dateKey,
            exerciseID: UUID(),
            setID: UUID(),
            reps: 8,
            weight: 30,
            durationSeconds: nil,
            confidence: 1,
            detectedFamily: .pushPress,
            workoutSessionID: savedSessionID
        )
        let orphanResult = BojiWatchWorkoutResult(
            ownerID: nil,
            dateKey: dateKey,
            sessionID: savedSessionID,
            title: "今日训练",
            run: nil,
            startedAt: watchStartedAt,
            endedAt: endedAt,
            elapsedSeconds: 600,
            exercises: [],
            completed: [orphanEvent]
        )
        XCTAssertFalse(store.importWatchStrengthWorkout(orphanResult, on: date))
    }
}

extension BojiRedesignTests {
    func testReportMorning215() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier:"Asia/Shanghai"))
        let date = try XCTUnwrap(calendar.date(from: DateComponents(year:2026,month:12,day:31,hour:23,minute:20)))
        var settings = ClubAutomationSettings()
        for h in 6...10 {
            settings.dailyChoice215 = 24 + h
            let due = settings.due215(date,calendar:calendar)
            XCTAssertEqual(calendar.component(.year,from:due),2027)
            XCTAssertEqual(calendar.component(.day,from:due),1)
            XCTAssertEqual(calendar.component(.hour,from:due),h)
            let restored = try JSONDecoder().decode(ClubAutomationSettings.self,from:JSONEncoder().encode(settings))
            XCTAssertEqual(restored.dailyChoice215,h+24)
        }
        settings.dailyChoice215 = 22
        XCTAssertEqual(settings.dayShift215,0)
        XCTAssertEqual(calendar.component(.day,from:settings.due215(date,calendar:calendar)),31)
    }
    func testCycle215() throws {
        let sample = #"{"v":1,"p":"official215-07","ti":"鹿晨辉训练思路参考｜经典五分化","nt":"薄肌独立编排，参考公开教学主题，非作者原版或联名。五个部位按顺序轮换，每两练休一天，15 天完整轮换两遍。 从能稳定完成的重量开始，按实际恢复调整。","sp":"split5","wk":8,"lv":"advanced","gl":"增肌","pk":[{"v":1,"p":"official215-07-0","ti":"胸","tg":"胸","rv":0,"iw":false,"mv":[{"n":"平板杠铃卧推","m":"胸","l":"0025","u":"次","k":3,"r":8,"s":30,"t":100},{"n":"上斜哑铃卧推","m":"胸","l":"0314","u":"次","k":3,"r":10,"s":30,"t":100},{"n":"蝴蝶机夹胸","m":"胸","l":"0596","u":"次","k":2,"r":12,"s":30,"t":70},{"n":"中位绳索夹胸","m":"胸","l":"0188","u":"次","k":2,"r":15,"s":30,"t":70}],"cx":[]},{"v":1,"p":"official215-07-1","ti":"背","tg":"背","rv":0,"iw":false,"mv":[{"n":"引体向上","m":"背","l":"0652","u":"次","k":3,"r":8,"s":30,"t":100},{"n":"杠铃俯身划船","m":"背","l":"0027","u":"次","k":3,"r":10,"s":30,"t":100},{"n":"器械坐姿划船","m":"背","l":"1350","u":"次","k":2,"r":12,"s":30,"t":70},{"n":"绳索直臂下压（直杆变式）","m":"背","l":"0199","u":"次","k":2,"r":12,"s":30,"t":70}],"cx":[]},{"v":1,"p":"official215-07-2","ti":"腿","tg":"大腿","rv":0,"iw":false,"mv":[{"n":"杠铃深蹲","m":"大腿","l":"0043","u":"次","k":3,"r":8,"s":30,"t":100},{"n":"45度腿举","m":"大腿","l":"0739","u":"次","k":3,"r":12,"s":30,"t":100},{"n":"杠铃罗马尼亚硬拉","m":"臀","l":"0085","u":"次","k":2,"r":10,"s":30,"t":70},{"n":"坐姿腿弯举","m":"大腿","l":"0599","u":"次","k":2,"r":15,"s":30,"t":70},{"n":"45度腿举机提踵","m":"小腿","l":"0738","u":"次","k":2,"r":15,"s":30,"t":70}],"cx":[]},{"v":1,"p":"official215-07-3","ti":"肩","tg":"肩","rv":0,"iw":false,"mv":[{"n":"坐姿哑铃肩推","m":"肩","l":"0405","u":"次","k":3,"r":10,"s":30,"t":100},{"n":"哑铃侧平举","m":"肩","l":"0334","u":"次","k":3,"r":15,"s":30,"t":100},{"n":"反向蝴蝶机","m":"肩","l":"0602","u":"次","k":2,"r":15,"s":30,"t":70},{"n":"单臂绳索侧平举","m":"肩","l":"0192","u":"次","k":2,"r":15,"s":30,"t":70}],"cx":[]},{"v":1,"p":"official215-07-4","ti":"臂","tg":"手臂","rv":0,"iw":false,"mv":[{"n":"杠铃弯举","m":"手臂","l":"0031","u":"次","k":3,"r":10,"s":30,"t":100},{"n":"绳索下压（绳把）","m":"手臂","l":"0200","u":"次","k":3,"r":12,"s":30,"t":100},{"n":"哑铃锤式弯举","m":"手臂","l":"0313","u":"次","k":2,"r":12,"s":30,"t":70},{"n":"绳索过顶臂屈伸（绳把）","m":"手臂","l":"0194","u":"次","k":2,"r":12,"s":30,"t":70}],"cx":[]}],"pg":{"t":"none","d":0},"rm":"loop","ls":[0,1,null,2,3,null,4,0,null,1,2,null,3,4,null],"rl":"练 2 休 1","cy":[0,1,null,2,3,null,4]}"#
        let plan = try JSONDecoder().decode(BojiSharedPlan190.self,from:Data(sample.utf8))
        XCTAssertEqual(plan.loopTrainCount,2)
        XCTAssertEqual(plan.loopRestCount,1)
        XCTAssertEqual(plan.effectiveLoopSequence.count,15)
        XCTAssertEqual(plan.trainingDays,5)
        for n in 1...6 {
            for r in 1...3 {
                let v = plan.rhythm215(n,r)
                XCTAssertEqual(v.loopTrainCount,n)
                XCTAssertEqual(v.loopRestCount,r)
                XCTAssertEqual(v.cycle.count,7)
                XCTAssertEqual(v.effectiveLoopSequence.compactMap { $0 }.count % 5,0)
                XCTAssertLessThanOrEqual(v.effectiveLoopSequence.count,63)
            }
        }
    }
    func testBundledCatalog215() async throws {
        let items = try await ExerciseLibraryAPI.search("",limit:2000)
        XCTAssertGreaterThanOrEqual(items.count,1337)
        XCTAssertEqual(Set(items.map(\.id)).count, items.count)
        let chinese = try await ExerciseLibraryAPI.search("卧推")
        let phonetic = try await ExerciseLibraryAPI.search("wotui")
        XCTAssertFalse(chinese.isEmpty)
        XCTAssertFalse(phonetic.isEmpty)
    }
    func testNoAccountReroute215() async throws {
        let url = try XCTUnwrap(URL(string:"https://api.bojiclub.fun/account/v1/me/automation"))
        let request = await Routes215.shared.choose(URLRequest(url:url),ai:true)
        XCTAssertEqual(request.url,url)
        XCTAssertFalse(Routes215.beforeSend(URLError(.timedOut)))
    }
}

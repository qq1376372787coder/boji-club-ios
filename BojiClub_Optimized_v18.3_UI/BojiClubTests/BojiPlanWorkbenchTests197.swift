import XCTest
@testable import BojiClub

/// BUILD197-v13：计划制作台的数据层（切换星期时内容跟着走、分化循环压紧编号、能不能存成计划包、封面色条）。
@MainActor
final class BojiPlanWorkbenchTests197: XCTestCase {
    private func day(_ title: String, muscle: String = "胸") -> ManualPlanDay {
        var day = ManualPlanDay()
        day.title = title
        day.movements = [ManualPlanMovement(name: "动作-" + title, muscle: muscle)]
        return day
    }

    // MARK: 稳定哈希

    func testStableHashIsDeterministicAndInRange() {
        XCTAssertEqual(BojiStableHash197.fnv("推拉腿"), BojiStableHash197.fnv("推拉腿"))
        XCTAssertNotEqual(BojiStableHash197.fnv("推拉腿"), BojiStableHash197.fnv("上下肢"))
        for text in ["a", "b", "计划-1", "计划-2", ""] {
            let index = BojiStableHash197.index(text, mod: 6)
            XCTAssertTrue((0..<6).contains(index))
        }
        XCTAssertEqual(BojiStableHash197.uuid("today-2026-11-30"), BojiStableHash197.uuid("today-2026-11-30"))
        XCTAssertNotEqual(BojiStableHash197.uuid("today-2026-11-30"), BojiStableHash197.uuid("today-2026-12-01"))
    }

    // MARK: 切换星期

    func testToggleWeekdayKeepsContentByWeekday() {
        let model = BojiPlanComposerModel196()
        model.mode = .weekdays
        model.weekdays = [0, 2, 4]
        model.syncTemplates()
        model.templates[1] = day("周三的内容")
        // 取消周一：周三的内容必须还是周三的（原来按位置对位，会挪到周五）。
        model.toggleWeekday(0)
        XCTAssertEqual(model.weekdays, [2, 4])
        XCTAssertEqual(model.templates.count, 2)
        XCTAssertEqual(model.templates[0].title, "周三的内容")
        // 再加上周二：周二是空的，周三的内容跟着挪到第二位。
        model.toggleWeekday(1)
        XCTAssertEqual(model.weekdays.sorted(), [1, 2, 4])
        XCTAssertTrue(model.templates[0].movements.isEmpty)
        XCTAssertEqual(model.templates[1].title, "周三的内容")
    }

    func testToggleWeekdayNeverRemovesTheLastOne() {
        let model = BojiPlanComposerModel196()
        model.mode = .weekdays
        model.weekdays = [3]
        model.syncTemplates()
        model.toggleWeekday(3)
        XCTAssertEqual(model.weekdays, [3])
    }

    // MARK: 分化循环压紧

    func testCompactSequenceRenumbersAfterRemovingMiddleDay() {
        let model = BojiPlanComposerModel196()
        model.mode = .loop
        model.applyPreset(.ppl, packs: [])
        XCTAssertEqual(model.templateCount, 3)
        // 删掉「拉」：剩下的「腿」要从 2 号变成 1 号，且内容跟着走；不能留下一个没人用、却要求配动作的训练日。
        model.sequence.remove(at: 1)
        model.compactSequence()
        XCTAssertEqual(model.templateCount, 2)
        XCTAssertEqual(model.templates.count, 2)
        XCTAssertEqual(model.templates[0].title, "推")
        XCTAssertEqual(model.templates[1].title, "腿")
        XCTAssertEqual(model.sequence, [.train(0), .train(1), .rest])
    }

    // MARK: 能不能存成计划包

    func testWeeklySnapshotOnlyForWeekdaysOrSevenDayCycle() {
        let model = BojiPlanComposerModel196()
        model.mode = .weekdays
        model.weekdays = [0, 2, 4]
        model.syncTemplates()
        XCTAssertTrue(model.canSaveAsPack)
        XCTAssertEqual(model.weeklySnapshot()?.count, 7)

        model.mode = .loop
        model.sequence = [.train(0), .train(1), .train(2), .rest]   // 练三休一：一轮 4 天，不是一周 7 天，存不成计划包。
        model.syncTemplates()
        XCTAssertFalse(model.canSaveAsPack)
        XCTAssertNil(model.weeklySnapshot())

        model.sequence = [.train(0), .train(1), .train(2), .train(3), .train(4), .rest, .rest]   // 练五休二：一轮刚好 7 天，按开始日对到星期上。
        model.syncTemplates()
        model.templates[0] = day("第一天")
        XCTAssertTrue(model.canSaveAsPack)
        let week = model.weeklySnapshot()
        XCTAssertEqual(week?.count, 7)
        let startWeekday = BojiPlanText190.weekdayIndex(model.start)
        XCTAssertEqual(week?[startWeekday].title, "第一天")
    }

    func testPerWeekAveragesOverTheCycle() {
        let model = BojiPlanComposerModel196()
        model.mode = .weekdays
        model.weekdays = [0, 2, 4]
        XCTAssertEqual(model.perWeek, 3)
        model.mode = .loop
        model.sequence = [.train(0), .train(1), .train(2), .rest]
        XCTAssertEqual(model.perWeek, 5)   // 3/4 × 7 = 5.25
    }

    // MARK: 封面色条

    func testPreviewDaysFollowWeekdayContent() {
        let model = BojiPlanComposerModel196()
        model.mode = .weekdays
        model.weekdays = [0, 2]
        model.syncTemplates()
        model.templates[0] = day("推", muscle: "胸")
        model.templates[1] = day("腿", muscle: "大腿")
        let days = model.previewDays
        XCTAssertEqual(days.count, 7)
        XCTAssertEqual(days[0].family, .push)
        XCTAssertNil(days[1].family)
        XCTAssertEqual(days[2].family, .legs)
        XCTAssertEqual(days[0].moves, 1)
    }

    func testSharedPlanDays197MapsCycleToFamilies() {
        let push = BojiSharedPack189(sourcePackID: "a", title: "推", muscleTag: "胸", revision: 0,
                                     moves: [BojiSharedMove189(name: "卧推", muscle: "胸"), BojiSharedMove189(name: "肩推", muscle: "肩")])
        let pull = BojiSharedPack189(sourcePackID: "b", title: "拉", muscleTag: "背", revision: 0,
                                     moves: [BojiSharedMove189(name: "划船", muscle: "背")])
        let plan = BojiSharedPlan190(sourcePlanID: "x", title: "t", split: "ppl", weeks: 4,
                                     cycle: [0, 1, nil, 0, nil, nil, nil], packs: [push, pull])
        let days = plan.days197
        XCTAssertEqual(days.count, 7)
        XCTAssertEqual(days[0].family, .push)
        XCTAssertEqual(days[0].moves, 2)
        XCTAssertEqual(days[1].family, .pull)
        XCTAssertNil(days[2].family)
        XCTAssertEqual(days[3].family, .push)
    }

    // MARK: 空状态示意封面

    func testPresetDemoShapesAreHonest() {
        XCTAssertEqual(BojiPlanComposerModel196.SplitPreset.ppl.demo197.count, 7)
        XCTAssertEqual(BojiPlanComposerModel196.SplitPreset.ppl.demoPerWeek197, 5)        // 一轮 4 天练 3 天 → 约 5/周
        XCTAssertEqual(BojiPlanComposerModel196.SplitPreset.upperLower.demoPerWeek197, 5) // 一轮 3 天练 2 天 → 约 4.7/周
        XCTAssertEqual(BojiPlanComposerModel196.SplitPreset.ppl.demo197[3].family, nil)    // 第 4 天休息
    }

    // MARK: 练几休几模式

    func testLoopLabelsAndDefaultTitleForCustomAndPreset() {
        let model = BojiPlanComposerModel196()
        model.mode = .loop
        model.applyPreset(.ppl, packs: [])
        XCTAssertEqual(model.defaultTitle, "练3休1")
        XCTAssertEqual(model.rhythmLabel, "练 3 休 1")
        model.sequence.remove(at: 1)
        model.preset = .custom
        model.compactSequence()
        XCTAssertEqual(model.loopTrainCount, 2)
        XCTAssertEqual(model.loopRestCount, 1)
        XCTAssertEqual(model.defaultTitle, "练2休1")
        XCTAssertEqual(model.rhythmLabel, "练 2 休 1")
    }

    func testLoopHasOnlyTwoModes() {
        XCTAssertEqual(BojiPlanComposerModel196.Mode.allCases.map(\.title), ["练几休几", "每周几练"])
        let model = BojiPlanComposerModel196()
        XCTAssertEqual(model.mode, .loop)
    }

    // MARK: BUILD216 回归测试

    func testPlanShortLabelExtractsCleanSplitTags() {
        XCTAssertEqual(BojiPlanText190.short("推 · 胸肩三头"), "推")
        XCTAssertEqual(BojiPlanText190.short("拉 · 背后束二头"), "拉")
        XCTAssertEqual(BojiPlanText190.short("腿 · 前后侧"), "腿")
        XCTAssertEqual(BojiPlanText190.short("胸与三头"), "胸三")
        XCTAssertEqual(BojiPlanText190.short("背与二头"), "背二")
        XCTAssertEqual(BojiPlanText190.short("腿与肩部"), "腿肩")
        XCTAssertEqual(BojiPlanText190.short("下肢+核心"), "下肢")
        XCTAssertEqual(BojiPlanText190.short("Day 1 · 胸肩"), "胸肩")
        XCTAssertEqual(BojiPlanText190.short("   "), "练")
    }

    func testDetectedRhythmDetailHasProperSeparator() {
        let p1 = BojiSharedPack189(sourcePackID: "1", title: "推 · 胸肩三头", muscleTag: "胸", revision: 0, moves: [BojiSharedMove189(name: "卧推", muscle: "胸")])
        let p2 = BojiSharedPack189(sourcePackID: "2", title: "拉 · 背二头", muscleTag: "背", revision: 0, moves: [BojiSharedMove189(name: "划船", muscle: "背")])
        let p3 = BojiSharedPack189(sourcePackID: "3", title: "腿 · 前后侧", muscleTag: "大腿", revision: 0, moves: [BojiSharedMove189(name: "深蹲", muscle: "大腿")])
        let plan = BojiSharedPlan190(
            sourcePlanID: "official-ppl",
            title: "三分化",
            split: "ppl",
            weeks: 4,
            cycle: [0, nil, 1, nil, 2, nil, nil],
            packs: [p1, p2, p3],
            rhythmMode: "loop",
            loopSequence: [0, nil, 1, nil, 2, nil],
            rhythmLabel: "练 1 休 1"
        )
        XCTAssertEqual(plan.detectedRhythmDetail, "练 1 休 1 · 3 个训练日 · 6 天一轮")
        XCTAssertFalse(plan.detectedRhythmDetail.contains("休 13"))
    }

    func testPlanInstanceTagMatchingAndSquareCardID() {
        let tagA = BojiPlanApplier190.instanceTag("official215-01")
        let tagB = BojiPlanApplier190.instanceTag("official215-01")
        XCTAssertNotEqual(tagA, tagB)
        XCTAssertTrue(BojiPlanApplier190.matchesPlan(tagA, cardID: "official215-01"))
        XCTAssertTrue(BojiPlanApplier190.matchesPlan("plan190-official215-01", cardID: "official215-01"))
        XCTAssertFalse(BojiPlanApplier190.matchesPlan("plan190-official215-010", cardID: "official215-01"))
        XCTAssertEqual(BojiPlanApplier190.squareCardID(from: tagA), "official215-01")
        XCTAssertEqual(BojiPlanApplier190.squareCardID(from: "plan190-official215-01"), "official215-01")
    }

    func testEmptyUnstartedSessionPrunedAndNotLive() {
        var day = DayLog()
        let emptySessionID = UUID()
        day.workoutSessions = [WorkoutSession(id: emptySessionID)]
        day.activeWorkoutSessionID = emptySessionID
        XCTAssertFalse(WorkoutSessions.hasLiveSession(day))
        WorkoutSessions.pruneEmptyUnstarted(&day)
        XCTAssertNil(day.workoutSessions)
        XCTAssertNil(day.activeWorkoutSessionID)

        var startedDay = DayLog()
        startedDay.workoutSessions = [WorkoutSession(id: UUID(), startedAt: Date())]
        XCTAssertTrue(WorkoutSessions.hasLiveSession(startedDay))
    }

    func testMovedDayWithNewExercisesPrioritizesTrainingOverMoved() {
        let today = ClubDates.calendar.startOfDay(for: Date())
        let todayKey = ClubDates.key(today)
        let tomorrowKey = ClubDates.key(ClubDates.calendar.date(byAdding: .day, value: 1, to: today) ?? today)

        var state = SavedState()
        var movedEmpty = DayLog()
        movedEmpty.plannedMoveDestination = tomorrowKey
        state.days[todayKey] = movedEmpty
        XCTAssertEqual(PlanDayStatus.resolve(date: today, state: state), .moved(destination: tomorrowKey))

        var movedThenTrained = movedEmpty
        movedThenTrained.exercises = [Exercise(name: "哑铃卧推", muscle: "胸", sets: [TrainingSet(weight: 20, reps: 10)])]
        state.days[todayKey] = movedThenTrained
        XCTAssertEqual(PlanDayStatus.resolve(date: today, state: state), .todayPending)
    }

    func testWatchExerciseAlwaysAllowsZeroWeight() {
        let weighted = BojiWatchExerciseItem(
            id: UUID(), name: "哑铃弯举", muscle: "手臂", isCardio: false,
            targetSets: 3, completedSets: 0, nextSetID: nil, nextSetIndex: 1,
            targetWeight: 0, targetReps: 12, durationSeconds: nil,
            restSeconds: 60, motionFamily: .armIsolation
        )
        XCTAssertTrue(weighted.allowsZeroWeight)
        XCTAssertEqual(weighted.zeroWeightActionTitle, "无负重 (0) 完成")
        XCTAssertEqual(weighted.zeroWeightConfirmTitle, "按 0 确认")
    }

    // MARK: - BUILD216 专项回归：锁屏保护 / 日历提前顺延 / 健康外部运动导入

    func testFileProtectionLockedErrorClassification() {
        let corrupt = DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "bad json"))
        XCTAssertFalse(AppStore.isFileProtectionLockedError(corrupt, protectedDataAvailable: true))
        XCTAssertTrue(AppStore.isFileProtectionLockedError(corrupt, protectedDataAvailable: false))

        let noPerm = NSError(domain: NSCocoaErrorDomain, code: CocoaError.fileReadNoPermission.rawValue)
        XCTAssertTrue(AppStore.isFileProtectionLockedError(noPerm, protectedDataAvailable: true))

        let posixPerm = NSError(domain: NSPOSIXErrorDomain, code: Int(POSIXErrorCode.EPERM.rawValue))
        let wrapped = NSError(
            domain: NSCocoaErrorDomain,
            code: CocoaError.fileReadUnknown.rawValue,
            userInfo: [NSUnderlyingErrorKey: posixPerm]
        )
        XCTAssertTrue(AppStore.isFileProtectionLockedError(wrapped, protectedDataAvailable: true))
    }

    func testPlanMovePlannerInsertShiftSwapAndCascade() {
        let calendar = ClubDates.calendar
        let today = calendar.startOfDay(for: Date())
        func key(_ offset: Int) -> String {
            ClubDates.key(calendar.date(byAdding: .day, value: offset, to: today) ?? today)
        }
        func makeDay(_ name: String, muscle: String) -> DayLog {
            var d = DayLog()
            d.exercises = [Exercise(name: name, muscle: muscle, sets: [TrainingSet(weight: 40, reps: 10)], planID: "plan-test", origin: .plan)]
            return d
        }

        let d0 = key(0) // 13 胸
        let d1 = key(1) // 14 背
        let d2 = key(2) // 15 肩
        let d3 = key(3) // 16 休
        let d4 = key(4) // 17 胸
        let d5 = key(5) // 18

        var state = SavedState()
        state.days[d0] = makeDay("平板卧推", muscle: "胸")
        state.days[d1] = makeDay("高位下拉", muscle: "背")
        state.days[d2] = makeDay("哑铃推举", muscle: "肩")
        state.days[d4] = makeDay("上斜卧推", muscle: "胸")

        // PlanMoveRules.preview 必须允许将未来训练挪到今天 (d0)
        let previewToToday = PlanMoveRules.preview(source: d2, target: d0, state: state, now: today)
        XCTAssertNotNil(previewToToday)
        XCTAssertEqual(previewToToday?.targetKey, d0)

        // 插入并顺延平移（不级联 15 号之后）：15->13, 13->14, 14->15
        let insertOnly = PlanMovePlanner.build(
            source: d2,
            target: d0,
            strategy: .insertShift,
            cascadeAfterSource: false,
            state: state,
            now: today
        )
        XCTAssertNotNil(insertOnly)
        XCTAssertFalse(insertOnly?.hasHardConflict ?? true)
        XCTAssertTrue(insertOnly?.softConflicts.isEmpty ?? false)
        XCTAssertTrue(insertOnly?.hasFutureAfterSource ?? false)
        XCTAssertTrue(insertOnly?.replaceTargets.isEmpty ?? false)
        let insertMap = Dictionary(uniqueKeysWithValues: insertOnly?.moves ?? [])
        XCTAssertEqual(insertMap, [d2: d0, d0: d1, d1: d2])

        // 插入并勾选「后面日历也整体顺延 1 天」：额外将 17->18
        let insertCascade = PlanMovePlanner.build(
            source: d2,
            target: d0,
            strategy: .insertShift,
            cascadeAfterSource: true,
            state: state,
            now: today
        )
        XCTAssertNotNil(insertCascade)
        XCTAssertFalse(insertCascade?.hasHardConflict ?? true)
        XCTAssertTrue(insertCascade?.softConflicts.isEmpty ?? false)
        let cascadeMap = Dictionary(uniqueKeysWithValues: insertCascade?.moves ?? [])
        XCTAssertEqual(cascadeMap, [d2: d0, d0: d1, d1: d2, d4: d5])

        // 仅对调：15<->13
        let swapPlan = PlanMovePlanner.build(
            source: d2,
            target: d0,
            strategy: .swap,
            state: state,
            now: today
        )
        XCTAssertNotNil(swapPlan)
        XCTAssertFalse(swapPlan?.hasHardConflict ?? true)
        XCTAssertTrue(swapPlan?.softConflicts.isEmpty ?? false)
        let swapMap = Dictionary(uniqueKeysWithValues: swapPlan?.moves ?? [])
        XCTAssertEqual(swapMap, [d2: d0, d0: d2])

        // 往后推到已有安排的日子 (13->15)：13->15, 15->16, 17->18
        let pushPlan = PlanMovePlanner.build(
            source: d0,
            target: d2,
            strategy: .insertShift,
            state: state,
            now: today
        )
        XCTAssertNotNil(pushPlan)
        XCTAssertFalse(pushPlan?.hasHardConflict ?? true)
        XCTAssertTrue(pushPlan?.softConflicts.isEmpty ?? false)
        let pushMap = Dictionary(uniqueKeysWithValues: pushPlan?.moves ?? [])
        XCTAssertEqual(pushMap, [d0: d2, d2: d3, d4: d5])
    }

    func testExternalWorkoutAutoImportFilterAndDeduplication() {
        let now = Date()
        let appleSource = HealthSource(id: "com.apple.health.watch", name: "Apple Watch")
        let cycling = DeviceWorkout(
            id: "hk-cycle-001",
            name: "户外骑行",
            start: now.addingTimeInterval(-2100),
            end: now,
            minutes: 35,
            calories: 280,
            source: appleSource,
            activityKind: "cycling",
            averageHeartRate: 142,
            distanceKM: 12.4
        )
        let shortRide = DeviceWorkout(
            id: "hk-cycle-short",
            name: "户外骑行",
            start: now.addingTimeInterval(-480),
            end: now,
            minutes: 8,
            calories: 60,
            source: appleSource,
            activityKind: "cycling"
        )
        let walking = DeviceWorkout(
            id: "hk-walk-001",
            name: "步行",
            start: now.addingTimeInterval(-1800),
            end: now,
            minutes: 30,
            calories: 120,
            source: appleSource,
            activityKind: "walking"
        )
        let watchStrength = DeviceWorkout(
            id: "hk-strength-001",
            name: "传统力量训练",
            start: now.addingTimeInterval(-2400),
            end: now,
            minutes: 40,
            calories: 240,
            source: appleSource,
            activityKind: "strength"
        )

        let defaults = Set(BojiExternalWorkouts.defaultAutoImportKindsCSV.split(separator: ",").map(String.init))
        XCTAssertTrue(BojiExternalWorkouts.shouldAutoImport(cycling, enabled: true, selectedKinds: defaults, minMinutes: 15, dismissedIDs: []))
        XCTAssertFalse(BojiExternalWorkouts.shouldAutoImport(cycling, enabled: false, selectedKinds: defaults, minMinutes: 15, dismissedIDs: []))
        XCTAssertFalse(BojiExternalWorkouts.shouldAutoImport(shortRide, enabled: true, selectedKinds: defaults, minMinutes: 15, dismissedIDs: []))
        XCTAssertFalse(BojiExternalWorkouts.shouldAutoImport(walking, enabled: true, selectedKinds: defaults, minMinutes: 15, dismissedIDs: []))
        XCTAssertFalse(BojiExternalWorkouts.shouldAutoImport(watchStrength, enabled: true, selectedKinds: defaults, minMinutes: 15, dismissedIDs: []))
        XCTAssertFalse(BojiExternalWorkouts.shouldAutoImport(cycling, enabled: true, selectedKinds: defaults, minMinutes: 15, dismissedIDs: [cycling.id]))

        // 确定性稳定 ID
        XCTAssertEqual(BojiExternalWorkouts.importedSessionID(for: cycling.id), BojiExternalWorkouts.importedSessionID(for: cycling.id.uppercased()))

        // 导入后自动去重（不再在外部列表中重复展示）
        var day = DayLog()
        day.health = HealthDay(date: ClubDates.key(now), timeZone: TimeZone.current.identifier, updatedAt: now, workouts: [cycling, walking])
        XCTAssertEqual(BojiExternalWorkouts.visible(in: day, hiddenIDs: "", hiddenKinds: "").map(\.id), [cycling.id, walking.id])

        day.workoutSessions = [WorkoutSession(
            id: BojiExternalWorkouts.importedSessionID(for: cycling.id),
            startedAt: cycling.start,
            endedAt: cycling.end,
            savedAt: cycling.end,
            linkedDeviceWorkoutID: cycling.id,
            importedHealthWorkoutID: cycling.id
        )]
        XCTAssertEqual(BojiExternalWorkouts.visible(in: day, hiddenIDs: "", hiddenKinds: "").map(\.id), [walking.id])
    }
}


// BUILD217：日期、计划归属、跨场次统计和补记事务。
@MainActor
final class TrainingCalendarTests217: XCTestCase {
    private var today: Date { ClubDates.calendar.startOfDay(for: Date()) }
    private func day(_ offset: Int) -> Date {
        ClubDates.calendar.date(byAdding: .day, value: offset, to: today)!
    }
    private func move(_ name: String = "背", planned: Bool = false) -> Exercise {
        var item = Exercise(name: name, muscle: name, sets: [TrainingSet()])
        item.origin = planned ? .plan : .adhoc
        return item
    }
    private func info(_ log: DayLog, on date: Date) -> PlanCalendarDay {
        var state = SavedState()
        state.days[ClubDates.key(date)] = log
        return PlanCalendarDay(date: date, state: state, index: PlanCalendarIndex(days: state.days))
    }
    private func prepare(_ original: DayLog, _ moves: [Exercise], separate: Bool = false, for date: Date? = nil,
                         reps: Int = 8, done: Bool = true, start: Date? = nil) throws -> BackfillTransaction.Result {
        let inputs = moves.flatMap { ex in
            ex.sets.map { set in
                BojiBackfillSetInput(exerciseID: ex.id, setID: set.id, done: done,
                                    weightKG: 22, reps: reps, seconds: set.durationSeconds)
            }
        }
        return try BackfillTransaction.prepare(original: original, exercises: moves, inputs: inputs,
            separate: separate, date: date ?? day(-1), start: start ?? day(-1), minutes: 40, now: today)
    }

    func testShortStatesAndSevenDayWindow() {
        let window = PlanCalendarRules.window(centeredOn: today)
        XCTAssertEqual(window.count, 7)
        XCTAssertEqual(window[3], today)
        XCTAssertEqual(info(DayLog(), on: day(-2)).status, PlanDayState.none)
        var log = DayLog()
        log.planCycle = TrainingCycle(start: ClubDates.key(day(-1)), plannedDates: [ClubDates.key(day(1))])
        XCTAssertEqual(info(log, on: day(-1)).status, PlanDayState.restDay)
        XCTAssertEqual(info(log, on: today).status, PlanDayState.restDay)
        XCTAssertFalse(info(log, on: today).planned)
        XCTAssertEqual(PlanCalendarRules.shiftWeeks(day(-2), by: 1), day(5))
    }

    func testMonthEndAndLeapDay() {
        let jan = ClubDates.date(fromKey: "2028-01-31")!
        let feb = PlanCalendarRules.shiftMonth(jan, by: 1)
        XCTAssertEqual(ClubDates.key(PlanCalendarRules.selectedMonthDay(jan, in: feb)), "2028-02-29")
        XCTAssertEqual(PlanCalendarRules.monthCells(anchor: feb).compactMap { $0 }.count, 29)
        XCTAssertEqual(ClubDates.key(PlanCalendarRules.selectedMonthDay(jan, in: PlanCalendarRules.shiftMonth(feb, by: 12))), "2029-02-28")
    }

    func testPackDraftCancellationAndConfirmation() throws {
        var original = DayLog()
        original.missedMarkedAt = day(-1)
        original.plannedMoveDestination = ClubDates.key(today)
        var pack = move()
        pack.origin = nil
        pack.planID = "pack-test"
        let result = try prepare(original, [pack])
        XCTAssertTrue(original.exercises.isEmpty)
        XCTAssertNil(original.workoutSessions)
        XCTAssertNotNil(original.missedMarkedAt)
        XCTAssertNil(result.day.missedMarkedAt)
        XCTAssertEqual(result.day.workoutSessions?.count, 1)
        XCTAssertNotNil(result.day.workoutSessions?.first?.backfilledAt)
        XCTAssertEqual(result.day.confirmedCompletedSets, 1)
        XCTAssertTrue(info(result.day, on: day(-1)).trained)
        XCTAssertFalse(info(result.day, on: day(-1)).planned)
        XCTAssertFalse(BackfillTransaction.matches(original, result.day))
    }

    func testMultipleSessionsPreserveFirstAndCountOneDay() throws {
        let first = try prepare(DayLog(), [move("腿", planned: true)]).day
        XCTAssertTrue(BackfillTransaction.needsNewSession(first, requested: false))
        XCTAssertThrowsError(try prepare(first, [move()]))
        let second = try prepare(first, [move()], separate: true).day
        XCTAssertEqual(second.workoutSessions?.count, 2)
        XCTAssertEqual(first.workoutSessions?.first?.savedAt, second.workoutSessions?.first?.savedAt)
        XCTAssertEqual(second.confirmedCompletedSets, 2)
        XCTAssertTrue(info(second, on: day(-1)).planned)
        XCTAssertTrue(info(second, on: day(-1)).trained)
        var copy = second
        XCTAssertTrue(WorkoutSessions.select(first.activeWorkoutSessionID!, in: &copy))
        XCTAssertTrue(info(copy, on: day(-1)).planned)
        XCTAssertTrue(info(copy, on: day(-1)).trained)
        XCTAssertFalse(BackfillTransaction.matches(copy, second))
    }

    func testPendingAndMissedAreNotTrained() {
        var log = DayLog()
        log.exercises = [move(planned: true)]
        XCTAssertTrue(info(log, on: day(-1)).planned)
        XCTAssertFalse(info(log, on: day(-1)).trained)
        XCTAssertEqual(info(log, on: day(-1)).status, PlanDayState.pastMissed)
        log.exercises[0].sets[0].completed = true
        XCTAssertFalse(info(log, on: today).trained)
        XCTAssertThrowsError(try prepare(log, log.exercises))
    }

    func testNoPartialCommitAndLimits() {
        let original = DayLog()
        let a = move()
        XCTAssertThrowsError(try prepare(original, [a], for: today))
        XCTAssertThrowsError(try prepare(original, [a], for: day(1)))
        XCTAssertThrowsError(try prepare(original, [a], done: false))
        XCTAssertThrowsError(try prepare(original, [a, a]))
        XCTAssertThrowsError(try prepare(original, [a], reps: RecordLimits.maximumReps + 1))
        XCTAssertThrowsError(try prepare(original, (0..<31).map { _ in move() }))
        var bad = move()
        bad.sets = (0..<51).map { _ in TrainingSet() }
        XCTAssertThrowsError(try prepare(original, [a, bad]))
        XCTAssertTrue(original.exercises.isEmpty)
        XCTAssertNil(original.workoutSessions)
    }

    func testTimedSetAndMidnightClamp() throws {
        var item = move("跑步")
        item.sets = [TrainingSet(durationSeconds: 60)]
        let result = try prepare(DayLog(), [item], start: today)
        XCTAssertEqual(result.day.exercises.first?.sets.first?.durationSeconds, 60)
        XCTAssertTrue(result.end < today)
        XCTAssertTrue(result.day.workoutStartedAt! < result.end)
        XCTAssertEqual(result.day.confirmedCompletedSets, 1)
    }

    func testAdvanceCandidatesExcludeStartedAndMoved() {
        var state = SavedState()
        var pending = DayLog()
        pending.exercises = [move(planned: true)]
        state.days[ClubDates.key(day(3))] = pending
        state.days[ClubDates.key(day(1))] = pending
        var busy = pending
        busy.workoutStartedAt = today
        state.days[ClubDates.key(day(2))] = busy
        XCTAssertEqual(AdvanceRules217.dates(after: today, state: state), [day(1), day(3)])
        XCTAssertEqual(AdvanceRules217.dates(after: day(2), state: state), [day(3)])
        var moved = DayLog()
        moved.plannedMoveDestination = ClubDates.key(today)
        state.days[ClubDates.key(day(1))] = moved
        XCTAssertFalse(info(moved, on: day(1)).planned)
        XCTAssertEqual(AdvanceRules217.dates(after: today, state: state), [day(3)])
        state.days[ClubDates.key(today)] = busy
        XCTAssertFalse(AdvanceRules217.canReceiveToday(state))
    }

    func testFutureAdhocScheduleCountsAsPlanned() {
        var futureLog = DayLog()
        futureLog.exercises = [move("肩", planned: false)]
        let futureInfo = info(futureLog, on: day(1))
        XCTAssertEqual(futureInfo.status, PlanDayState.futurePlanned)
        XCTAssertTrue(futureInfo.planned)
        XCTAssertFalse(futureInfo.trained)
    }
}

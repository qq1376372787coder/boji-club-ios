import XCTest
@testable import BojiClub

/// BUILD197-v13：余额曲线的数据缺口兜底（时间推断、虚线台阶、超预算、看过去的某一天）。
final class BojiBalanceCurveTests197: XCTestCase {
    private let cal = ClubDates.calendar
    private var today: Date { cal.startOfDay(for: Date()) }

    private func at(_ hour: Int, _ minute: Int = 0, on day: Date? = nil) -> Date {
        cal.date(bySettingHour: hour, minute: minute, second: 0, of: day ?? today)!
    }

    private func meal(_ category: String, _ kcal: Double, loggedAt: Date?) -> Meal {
        var m = Meal(name: category, category: category, calories: kcal, protein: 0, carbs: 0, fat: 0)
        m.loggedAt = loggedAt
        return m
    }

    // MARK: 时间推断

    func testRealLoggedTimeInsideWindowIsKept() {
        let placed = BojiMealClock197.place([meal("午餐", 900, loggedAt: at(12, 40))], on: today, now: at(14))
        XCTAssertEqual(placed.first?.minutes, 12 * 60 + 40)
        XCTAssertEqual(placed.first?.estimated, false)
    }

    func testMissingLoggedAtIsEstimatedByCategory() {
        let placed = BojiMealClock197.place([meal("早餐", 400, loggedAt: nil)], on: today, now: at(14))
        XCTAssertEqual(placed.first?.minutes, 8 * 60)
        XCTAssertEqual(placed.first?.estimated, true)
    }

    func testBackfilledLunchOutsideWindowFallsBackToCategory() {
        // 晚上 21:10 才补记午餐：不能显示成 21:10 的午餐。
        let placed = BojiMealClock197.place([meal("午餐", 900, loggedAt: at(21, 10))], on: today, now: at(21, 30))
        XCTAssertEqual(placed.first?.minutes, 12 * 60)
        XCTAssertEqual(placed.first?.estimated, true)
    }

    func testEstimatedTimeNeverLaterThanNowToday() {
        // 现在 17:00，已经记了晚餐但没有登记时刻：不能画到 18:30。
        let placed = BojiMealClock197.place([meal("晚餐", 700, loggedAt: nil)], on: today, now: at(17))
        XCTAssertLessThanOrEqual(placed.first?.minutes ?? 9999, 17 * 60)
    }

    func testSameCategoryEstimatesAreStaggered() {
        let meals = [meal("加餐", 100, loggedAt: nil), meal("加餐", 120, loggedAt: nil)]
        let placed = BojiMealClock197.place(meals, on: today, now: at(23))
        XCTAssertNotEqual(placed[0].minutes, placed[1].minutes)
    }

    // MARK: 曲线

    func testLevelsAreConsistentWithBudget() {
        let meals = [meal("早餐", 420, loggedAt: at(7, 50)), meal("午餐", 960, loggedAt: at(12, 40))]
        let model = BojiBalanceModel197.make(meals: meals, budget: 2620, date: today, now: at(13, 20))
        XCTAssertEqual(model.intake, 1380, accuracy: 0.01)
        XCTAssertEqual(model.remaining, 1240, accuracy: 0.01)
        XCTAssertEqual(model.steps.map(\.level), [2200, 1240])
    }

    func testOnlyBreakfastLoggedShowsLunchAndDinnerGhosts() {
        let model = BojiBalanceModel197.make(meals: [meal("早餐", 420, loggedAt: at(8, 10))], budget: 2620, date: today, now: at(10, 5))
        XCTAssertEqual(model.ghosts.map(\.category), ["午餐", "晚餐"])
        XCTAssertEqual(model.ghosts.last?.level, 0)
        XCTAssertGreaterThan(model.ghosts.first?.level ?? 0, 0)
    }

    func testEmptyMorningStillHasGhosts() {
        let model = BojiBalanceModel197.make(meals: [], budget: 2620, date: today, now: at(7, 30))
        XCTAssertEqual(model.ghosts.map(\.category), ["早餐", "午餐", "晚餐"])
        XCTAssertEqual(model.remaining, 2620)
    }

    func testNoGhostsForMealsAlreadyPast() {
        // 晚上 21:30，晚餐没记：19:00 已经过了，不再画虚线台阶。
        let meals = [meal("早餐", 420, loggedAt: at(8)), meal("午餐", 900, loggedAt: at(12, 30))]
        let model = BojiBalanceModel197.make(meals: meals, budget: 2620, date: today, now: at(21, 30))
        XCTAssertTrue(model.ghosts.isEmpty)
    }

    func testOverBudgetHasNoGhostsAndNegativeRemaining() {
        let meals = [meal("早餐", 620, loggedAt: at(8)), meal("午餐", 1100, loggedAt: at(12, 30)), meal("晚餐", 1050, loggedAt: at(19, 30))]
        let model = BojiBalanceModel197.make(meals: meals, budget: 2620, date: today, now: at(20, 40))
        XCTAssertEqual(model.remaining, -150, accuracy: 0.01)
        XCTAssertTrue(model.ghosts.isEmpty)
    }

    func testPastDayHasNoNowAndNoGhosts() {
        let yesterday = cal.date(byAdding: .day, value: -1, to: today)!
        let meals = [meal("早餐", 420, loggedAt: at(8, on: yesterday))]
        let model = BojiBalanceModel197.make(meals: meals, budget: 2620, date: yesterday, now: at(14))
        XCTAssertNil(model.nowMinutes)
        XCTAssertTrue(model.ghosts.isEmpty)
    }

    func testStartMinutesFollowsEarlyMeal() {
        let model = BojiBalanceModel197.make(meals: [meal("早餐", 300, loggedAt: at(4, 50))], budget: 2000, date: today, now: at(9))
        XCTAssertLessThan(model.startMinutes, 6 * 60)
        XCTAssertGreaterThanOrEqual(model.startMinutes, 0)
    }
}

final class DietFlowTests218: XCTestCase {
    private let today = ClubDates.calendar.startOfDay(for: Date())
    private var key: String { ClubDates.key(today) }
    func testMergeWaterAndUpdateBothWays() {
        let first = Water218(ml: 250, time: today)
        let next = Water218(ml: 500, time: today)
        let a = DietDay218(entries: [first], plan: DietPlan218())
        let b = DietDay218(entries: [next])
        let union = DietDay218.merged([a,b], key: key)
        XCTAssertEqual(union?.total,750)
        XCTAssertEqual(union?.plan,a.plan)
        XCTAssertEqual(union,DietDay218.merged([b,a],key:key))
        XCTAssertEqual(union,DietDay218.merged([union,union,nil],key:key))
        var edited = first
        edited.updated = first.updated.addingTimeInterval(10)
        edited.ml = 350
        let edit = DietDay218(entries:[edited])
        XCTAssertEqual(DietDay218.merged([union,edit],key:key)?.total,850)
        var deleted = first
        deleted.deleted = true
        let result = DietDay218.merged([union,DietDay218(entries:[deleted]),edit],key:key)
        XCTAssertEqual(result?.total,500)
        XCTAssertEqual(result?.live.count,1)
        XCTAssertEqual(result?.entries.count,2)
    }
    func testLegacyDateAndInvalidWater() throws {
        let old = DayLog()
        let decoded = try JSONDecoder().decode(DayLog.self, from: JSONEncoder().encode(old))
        XCTAssertNil(decoded.diet218)
        let cup = Water218(ml: 150,time: today)
        XCTAssertTrue(cup.valid(key))
        XCTAssertFalse(DietDay218(entries:[cup,cup]).valid(key))
        XCTAssertFalse(Water218(ml:0,time:today).valid(key))
        XCTAssertFalse(Water218(ml:10000,time:today).valid(key))
        XCTAssertFalse(cup.valid("1999-01-01"))
        var log = old
        log.diet218 = DietDay218(entries:[cup])
        XCTAssertTrue(log.meals.isEmpty)
        XCTAssertEqual(log.calories,0)
        XCTAssertFalse(log.hasConfirmedTraining)
        let data = try JSONEncoder().encode(log)
        XCTAssertEqual(try JSONDecoder().decode(DayLog.self,from:data).diet218?.total,150)
    }
    func testWindowBoundariesAndMidnight() throws {
        let slot = EatingSlot218(start:1200,end:240)
        let interval = try XCTUnwrap(DietClock218.interval(slot,on:today))
        XCTAssertFalse(ClubDates.calendar.isDate(interval.end,inSameDayAs:today))
        XCTAssertTrue(DietClock218.status([interval],now:interval.start).contains("窗口内"))
        XCTAssertFalse(DietClock218.status([interval],now:interval.start.addingTimeInterval(-1)).contains("窗口内"))
        XCTAssertFalse(DietClock218.status([interval],now:interval.end).contains("窗口内"))
        XCTAssertTrue(DietClock218.status([interval],now:interval.end.addingTimeInterval(-1)).contains("窗口内"))
        XCTAssertNil(DietClock218.interval(EatingSlot218(start:0,end:0),on:today))
        XCTAssertNil(DietClock218.time(1440,on:today))
        XCTAssertEqual(DietClock218.combined([interval,interval]).count,1)
    }
    func testTemplatesAndVersionHistory() throws {
        var plan = DietPlan218()
        XCTAssertNil(plan.slot(weekday:1,training:true))
        plan.enabled = true
        plan.mode = .weekend
        XCTAssertEqual(plan.slot(weekday:1,training:true),plan.alternate)
        XCTAssertEqual(plan.slot(weekday:2,training:false),plan.normal)
        plan.mode = .training
        XCTAssertEqual(plan.slot(weekday:7,training:true),plan.normal)
        XCTAssertEqual(plan.slot(weekday:7,training:false),plan.alternate)
        plan.mode = .weekly
        plan.week[0].start = 123
        XCTAssertEqual(plan.slot(weekday:2,training:false)?.start,123)
        let yesterday = try XCTUnwrap(ClubDates.calendar.date(byAdding:.day,value:-1,to:today))
        var a = DayLog()
        a.diet218 = DietDay218(plan:plan)
        plan.paused = true
        var b = DayLog()
        b.diet218 = DietDay218(plan:plan)
        let schedule = DietSchedule218([ClubDates.key(yesterday):a,key:b])
        XCTAssertNil(schedule.slot(today))
        XCTAssertNotNil(schedule.slot(yesterday))
        XCTAssertTrue(schedule.intervals(from:today,through:7).isEmpty)
        plan.week = []
        XCTAssertFalse(plan.valid)
    }
    func testExplicitTimeOutranksEstimate() {
        var meal = Meal(name:"午餐",category:"午餐",calories:200,protein:1,carbs:2,fat:3)
        meal.eatenMinute218 = 1270
        meal.eatenAt218 = DietClock218.time(1270,on:today)
        let result = BojiMealClock197.place([meal],on:today)
        XCTAssertEqual(result.first?.minutes,1270)
        XCTAssertEqual(result.first?.estimated,false)
        XCTAssertEqual(BojiMealClock197.estimate("加餐",order:-5),630)
    }
    func testTemplateDuplicatesAndEmptyDraft() {
        var draft = ManualPlanDraft()
        draft.planPatternLabel = "boji-pack"
        let empty = ManualPlanTemplate(createdAt:today,draft:draft)
        XCTAssertFalse(PackSafety218.usable(empty))
        draft.days[0].movements = [ManualPlanMovement(name:"划船",muscle:"背")]
        let pack = ManualPlanTemplate(createdAt:today,draft:draft)
        XCTAssertTrue(PackSafety218.usable(pack))
        XCTAssertEqual(PackSafety218.unique([empty,pack,pack]).count,1)
        XCTAssertNotEqual(BojiPlanPackEngine.planDay(from:pack).movements.first?.id,draft.days[0].movements.first?.id)
        draft.days[0].movements[0].count = -1
        XCTAssertFalse(PackSafety218.usable(ManualPlanTemplate(createdAt:today,draft:draft)))
        draft.days = []
        XCTAssertFalse(PackSafety218.usable(ManualPlanTemplate(createdAt:today,draft:draft)))
    }
}

final class DietCloudTests218: XCTestCase {
    @MainActor func testReportSummary218IgnoresDeletedAndPrivateData() {
        let date = Date()
        var log = DayLog()
        var plan = DietPlan218()
        plan.enabled = true
        plan.goal = 1600
        plan.normal = EatingSlot218(start: 1320, end: 300)
        var removed = Water218(ml: 900, time: date)
        removed.deleted = true
        log.diet218 = DietDay218(entries: [removed, Water218(ml: 220, time: date)], plan: plan)
        let facts = DietSchedule218([ClubDates.key(date): log]).reportFacts218(on: date)
        XCTAssertEqual(facts, ["water_ml": .number(220), "goal_ml": .number(1600),
                               "start_minute": .number(1320), "end_minute": .number(300)])
        let empty = DietSchedule218([:]).reportFacts218(on: date)
        XCTAssertTrue(empty.isEmpty)
    }

    func testWaterOnlyPartitionAndConcurrentDeletion() throws {
        let time = Date()
        let key = ClubDates.key(time)
        var old = SavedState()
        let cup = Water218(ml:250,time:time)
        var day = DayLog()
        day.diet218 = DietDay218(entries:[cup], plan:DietPlan218())
        old.days[key] = day
        let base = CloudState(old)
        let parts = try CloudPartitionUnits.split(base)
        let restored = try XCTUnwrap(CloudPartitionUnits.combine(parts))
        XCTAssertEqual(restored.days[key]?.diet218?.total,250)
        var local = old
        var remote = old
        var deleted = cup
        deleted.deleted = true
        local.days[key]?.diet218?.entries = [deleted]
        remote.days[key]?.diet218?.entries.append(Water218(ml:350,time:time))
        let result = try CloudMerge.merge(local:CloudState(local),remote:CloudState(remote),base:base)
        XCTAssertEqual(result.days[key]?.diet218?.total,350)
        XCTAssertTrue(result.days[key]?.meals.isEmpty == true)
        XCTAssertNotNil(result.days[key]?.diet218?.plan)
        let replay = try CloudMerge.merge(local:result,remote:base,base:base)
        XCTAssertEqual(replay.days[key]?.diet218?.total,350)
    }

    func testDietPlanPresetsWaterRecommendationAndWindowProgress() throws {
        let fast168 = EatingSlot218(start: 720, end: 1200)
        XCTAssertEqual(fast168.durationMinutes, 480)
        XCTAssertEqual(fast168.fastingMinutes, 960)
        XCTAssertEqual(fast168.ratioTag, "16:8")
        XCTAssertEqual(fast168.planTitle, "16:8 轻断食")

        let fast1410 = EatingSlot218(start: 600, end: 1200)
        XCTAssertEqual(fast1410.planTitle, "14:10 温和断食")

        let overnight = EatingSlot218(start: 1080, end: 120)
        XCTAssertEqual(overnight.durationMinutes, 480)
        XCTAssertEqual(overnight.fastingMinutes, 960)
        XCTAssertEqual(overnight.ratioTag, "16:8")

        XCTAssertEqual(DietPlan218.recommendedWaterGoal(weightKg: 70), 2500)
        XCTAssertEqual(DietPlan218.recommendedWaterGoal(weightKg: 35), 1500)
        XCTAssertEqual(DietPlan218.recommendedWaterGoal(weightKg: 130), 3500)
        XCTAssertEqual(DietPlan218.recommendedWaterGoal(weightKg: nil), 2000)

        let day = try XCTUnwrap(ClubDates.date(fromKey: "2026-12-17"))
        let interval = try XCTUnwrap(DietClock218.interval(fast168, on: day))
        let midInside = try XCTUnwrap(DietClock218.time(960, on: day))
        let insideProg = DietClock218.windowProgress([interval], now: midInside)
        XCTAssertTrue(insideProg.isInside)
        XCTAssertEqual(insideProg.stateLabel, "进食中")
        XCTAssertEqual(insideProg.progress, 0.5, accuracy: 0.01)

        let beforeStart = try XCTUnwrap(DietClock218.time(600, on: day))
        let fastingProg = DietClock218.windowProgress([interval], now: beforeStart)
        XCTAssertFalse(fastingProg.isInside)
        XCTAssertEqual(fastingProg.stateLabel, "空腹期")
        XCTAssertEqual(fastingProg.remainingMinutes, 120)
    }

    func testDailyReportSourceFactsTracksWaterAndWindow() {
        let now = Date()
        var log = DayLog()
        let before = DailyReportSourceFacts.collect(log: log, target: nil, goal: nil, dietSlot: nil)
        let stored = before.reduce(into: [String: String]()) { $0[$1.key] = $1.value }

        log.diet218 = DietDay218(entries: [Water218(ml: 500, time: now)])
        let slot = EatingSlot218(start: 720, end: 1200)
        let after = DailyReportSourceFacts.collect(log: log, target: nil, goal: nil, dietSlot: slot)
        let changes = DailyReportSourceFacts.changes(stored: stored, current: after)
        XCTAssertTrue(changes.contains { $0.id == "nutrition.water" && $0.text.contains("饮水量") })
        XCTAssertTrue(changes.contains { $0.id == "nutrition.window" && $0.text.contains("进食窗口") })
    }
}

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

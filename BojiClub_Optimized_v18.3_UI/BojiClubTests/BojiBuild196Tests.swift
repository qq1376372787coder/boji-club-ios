import XCTest
@testable import BojiClub

/// BUILD196：体重读取、编排计划展开、成长季任务过滤。
@MainActor
final class BojiBuild196Tests: XCTestCase {

    // MARK: #1 体重

    func testFatOnlyMeasurementDoesNotHideWeight() {
        let now = Date()
        var day = DayLog()
        let weight = BodyWeightEntry(kilograms: 70.2, updatedAt: now, id: UUID(), recordedAt: now.addingTimeInterval(-600), source: "manual")
        let fat = BodyWeightEntry(kilograms: nil, updatedAt: now, id: UUID(), bodyFatPercentage: 18, recordedAt: now, source: "manual")
        day.bodyMeasurements = [weight, fat]
        day.bodyWeight = fat
        XCTAssertEqual(day.weighIn?.measuredKilograms, 70.2)
        XCTAssertEqual(day.bodyFatEntry?.bodyFatPercentage, 18)
    }

    func testImplausibleHealthWeightIsRejected() {
        XCTAssertTrue(BodyWeightResolver.plausible(71, reference: 70))
        XCTAssertFalse(BodyWeightResolver.plausible(25, reference: 70))
        // 没有参照时只做范围检查。
        XCTAssertTrue(BodyWeightResolver.plausible(25, reference: nil))
        XCTAssertFalse(BodyWeightResolver.plausible(10, reference: nil))
    }

    func testHealthkitOutlierIsDroppedFromHistory() {
        let today = ClubDates.calendar.startOfDay(for: Date())
        var days: [String: DayLog] = [:]
        for back in 1...5 {
            let d = ClubDates.calendar.date(byAdding: .day, value: -back, to: today)!
            var log = DayLog()
            log.bodyMeasurements = [BodyWeightEntry(kilograms: 70 + Double(back) * 0.1, updatedAt: d, id: UUID(), recordedAt: d, source: "manual")]
            days[ClubDates.key(d)] = log
        }
        var odd = DayLog()
        odd.bodyMeasurements = [BodyWeightEntry(kilograms: 25, updatedAt: today, id: UUID(), recordedAt: today, source: "healthkit")]
        days[ClubDates.key(today)] = odd
        let points = BodyWeightHistory.points(days: days, through: today, limit: 30)
        XCTAssertFalse(points.contains { abs($0.kilograms - 25) < 0.01 })
        XCTAssertEqual(points.count, 5)
    }

    // MARK: #6 编排计划

    func testCycleScheduleTrainThreeRestOne() {
        // BUILD197-v13：「练几休几」并进「循环」：练三休一 = 一轮 [训练日 A、B、C、休]。
        let model = BojiPlanComposerModel196()
        model.mode = .loop
        model.sequence = [.train(0), .train(1), .train(2), .rest]
        model.weeks = 4
        model.syncTemplates()
        for i in model.templates.indices {
            model.templates[i].movements = [ManualPlanMovement(name: "动作\(i)", muscle: "胸")]
        }
        let schedule = model.schedule()
        XCTAssertEqual(schedule.count, 28)
        XCTAssertEqual(schedule.prefix(8).map { !$0.movements.isEmpty }, [true, true, true, false, true, true, true, false])
        XCTAssertEqual(schedule[4].movements.first?.name, "动作0")
    }

    func testSplitSequenceRepeats() {
        let model = BojiPlanComposerModel196()
        model.mode = .loop
        model.sequence = [.train(0), .train(1), .rest, .train(2), .rest]
        model.weeks = 4
        model.syncTemplates()
        XCTAssertEqual(model.templateCount, 3)
        for i in model.templates.indices { model.templates[i].movements = [ManualPlanMovement(name: "D\(i)", muscle: "背")] }
        let schedule = model.schedule()
        XCTAssertEqual(schedule[3].movements.first?.name, "D2")
        XCTAssertTrue(schedule[4].movements.isEmpty)
        XCTAssertEqual(schedule[5].movements.first?.name, "D0")
        XCTAssertTrue(model.emptyTemplates.isEmpty)
    }

    func testWeekdayModeMapsTemplatesInOrder() {
        let model = BojiPlanComposerModel196()
        model.mode = .weekdays
        model.weekdays = [0, 2, 4]
        model.syncTemplates()
        for i in model.templates.indices { model.templates[i].movements = [ManualPlanMovement(name: "W\(i)", muscle: "腿")] }
        let week = model.weekdayDays()
        XCTAssertEqual(week[0].movements.first?.name, "W0")
        XCTAssertEqual(week[2].movements.first?.name, "W1")
        XCTAssertEqual(week[4].movements.first?.name, "W2")
        XCTAssertTrue(week[1].movements.isEmpty)
    }

    // MARK: #2 成长季

    func testSocialTasksAreRemovedFromSeason() {
        let tasks = [
            ClubSeasonTask(id: 1, title: "练 3 天", detail: "", metric: "training_days", target: 3, current: 0, completed: false),
            ClubSeasonTask(id: 2, title: "小队打卡", detail: "", metric: "squad_checkins", target: 3, current: 0, completed: false),
            ClubSeasonTask(id: 3, title: "漂流手账", detail: "", metric: "drift_entries", target: 1, current: 0, completed: false)
        ]
        let envelope = ClubSeasonEnvelope(season: nil, joined: true, joinedAt: nil, tasks: tasks, rewards: [], announcements: nil, memberCount: nil)
        XCTAssertTrue(envelope.hasSocialTasks196)
        XCTAssertEqual(envelope.withoutSocialTasks196.tasks?.map(\.id), [1])
    }
}


/// Build 202：云端 AI 与 Apple 健康单开关。
@MainActor
final class CloudAIHealthTests202: XCTestCase {
    private let source = HealthSource(id: "com.apple.health", name: "Apple 健康")

    private func metric(_ value: Double) -> HealthMetric {
        HealthMetric(value: value, source: source, availableSources: nil)
    }

    private func sampleDay(date: String = "2026-12-05") -> HealthDay {
        HealthDay(date: date, timeZone: "Asia/Shanghai", updatedAt: Date(),
                  steps: metric(8200), activeEnergy: metric(420), heartRate: nil,
                  restingHeartRate: metric(58), sleep: metric(7.4),
                  bodyMass: metric(70), bodyFatPercentage: nil, leanBodyMass: nil, height: nil,
                  bodyMassIndex: nil, waistCircumference: nil)
    }

    func testAISummaryKeepsSupportedMetricsOnly() {
        var day = sampleDay()
        day.hrvSDNN = metric(48)
        day.sleepDeepMinutes = 80
        let shared = day.aiSummary
        XCTAssertEqual(shared.steps?.value, 8200)
        XCTAssertEqual(shared.sleep?.value, 7.4)
        XCTAssertEqual(shared.restingHeartRate?.value, 58)
        XCTAssertNil(shared.hrvSDNN)
        XCTAssertNil(shared.sleepDeepMinutes)
        XCTAssertTrue(shared.workouts.isEmpty)
        XCTAssertTrue(shared.hasAIData)
    }

    func testAISummaryDropsOutOfRangeValues() {
        var day = sampleDay()
        day.steps = metric(999_999)
        day.sleep = metric(30)
        day.restingHeartRate = metric(.nan)
        let shared = day.aiSummary
        XCTAssertNil(shared.steps)
        XCTAssertNil(shared.sleep)
        XCTAssertNil(shared.restingHeartRate)
        XCTAssertEqual(shared.activeEnergy?.value, 420)
    }

    func testReportLogRespectsConsent() {
        var log = DayLog()
        log.health = sampleDay()
        log.linkedDeviceWorkoutID = "watch-1"
        XCTAssertNil(log.reportLog(includeHealth: false).health)
        let allowed = log.reportLog(includeHealth: true)
        XCTAssertEqual(allowed.health?.steps?.value, 8200)
        XCTAssertNil(allowed.linkedDeviceWorkoutID)
    }

    func testHealthSummaryEncodesWithKeysTheServerReads() throws {
        let value = try JSONValue.encode(sampleDay().aiSummary)
        let object = try XCTUnwrap(value.object)
        for key in ["date", "timeZone", "updatedAt", "steps", "restingHeartRate", "sleep", "workouts"] {
            XCTAssertNotNil(object[key], key)
        }
        XCTAssertNil(object["hrvSDNN"])
        XCTAssertNil(object["weightSamples"])
    }

    func testTokenHub219AttributionAndLegacy() {
        for (id, name) in [("hy4-flash","由腾讯混元大模型生成"),("mimo-v2.6-flash","由小米MiMo大模型生成"),("deepseek/deepseek-flash","由深度求索DeepSeek大模型生成")] {
            XCTAssertEqual(BojiAIModelSignature.resolve(provider: nil, model: id)?.text, name)
        }
        XCTAssertEqual(BojiAIModelSignature.resolve(provider: "ds219", model: nil)?.text, "由深度求索DeepSeek大模型生成")
        XCTAssertEqual(BojiAIModelSignature.resolve(provider: "deepseek", model: "deepseek/deepseek-flash")?.text, "内容由DeepSeek大模型生成")
    }

    func testNoticeVersionMatchesServerContract() {
        XCTAssertEqual(AIPrivacyNotice.version, "2026-12-12.cloud-ai-v2")
        XCTAssertTrue(AIPrivacyNotice.supports("2026-12-05.cloud-ai-health-v1"))
        XCTAssertFalse(AIPrivacyNotice.supports(nil))
        XCTAssertFalse(AIPrivacyNotice.supports("unrecognized"))
        for (id, name) in [("Ling-3.2-air", "Ling"), ("qwen4-35b-a3b", "Qwen"), ("deepseek-v4.1-flash", "DeepSeek")] {
            XCTAssertEqual(BojiAIModelSignature.resolve(provider: nil, model: id)?.text, "内容由" + name + "大模型生成")
        }
    }
}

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
        model.weekdays = [0, 2, 4]
        XCTAssertEqual(model.perWeek, 3)
        model.mode = .loop
        model.sequence = [.train(0), .train(1), .train(2), .rest]
        XCTAssertEqual(model.perWeek, 5)   // 3/4 × 7 = 5.25
    }

    // MARK: 封面色条

    func testPreviewDaysFollowWeekdayContent() {
        let model = BojiPlanComposerModel196()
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
        XCTAssertEqual(BojiPlanComposerModel196.Mode.allCases.map(\.title), ["每周几练", "练几休几"])
    }
}

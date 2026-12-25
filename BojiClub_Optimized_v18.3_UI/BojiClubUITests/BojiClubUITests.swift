import XCTest
import UIKit

final class BojiClubUITests: XCTestCase {
    private let shotDir = "/Users/a01/.gemini/antigravity/brain/c1b087a7-55aa-417b-b122-028596376cf0"

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func snap(_ name: String) {
        let prefix = UIScreen.main.traitCollection.userInterfaceStyle == .dark ? "p5_dark_" : "p5_"
        let fullName = "\(prefix)\(name)"
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = fullName
        attachment.lifetime = .keepAlways
        add(attachment)
        let url = URL(fileURLWithPath: shotDir).appendingPathComponent("\(fullName).png")
        try? shot.pngRepresentation.write(to: url)
        // 同时写到测试宿主临时目录，便于在宿主机上收集（simctl 沙箱可能挡住上面的绝对路径）。
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("\(fullName).png")
        try? shot.pngRepresentation.write(to: tmp)
    }

    private func launchReadyPreview(seed: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["BOJI_PREVIEW_ACCOUNT"] = "complete"
        app.launchEnvironment["BOJI_PREVIEW_SKIP_GUIDE"] = "1"
        app.launchEnvironment["BOJI_UI_TEST_SEED"] = seed ? "1" : "0"
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 15), "Home glass TabView should appear")
        return app
    }

    func testHomeReplacesScoreWithDualProgressAndElasticDock() {
        let app = launchReadyPreview()
        XCTAssertFalse(app.staticTexts["状态分"].exists, "Removed legacy 状态分 label must not appear")
        XCTAssertFalse(app.staticTexts["饮水"].exists, "Removed legacy 饮水 metric must not appear")
        XCTAssertFalse(app.buttons["+250ml"].exists, "Removed hydration quick button must not appear")
        XCTAssertTrue(app.staticTexts["home-scene-headline"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["home_observation_hub"].exists, "Club AI quick entry should be visible on Home")
        XCTAssertTrue(app.buttons["home_quick_camera"].exists, "拍一餐 camera quick entry should be visible on Home")
        snap("home_collapsed")

        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
        start.press(forDuration: 0.05, thenDragTo: end)
        XCTAssertTrue(app.staticTexts["今日营养拆解"].waitForExistence(timeout: 5))
        snap("home_expanded")

        let downStart = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.42))
        let downEnd = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.78))
        downStart.press(forDuration: 0.05, thenDragTo: downEnd)
        XCTAssertTrue(app.buttons["home-dock-toggle"].waitForExistence(timeout: 4))
    }

    func testWorkbenchPack218() {
        let app = launchReadyPreview(seed: false)
        app.tabBars.buttons["训练"].tap()
        app.buttons["training-create-menu"].tap()
        app.buttons["编排计划"].tap()
        let select = app.buttons["workbench-select-pack"].firstMatch
        XCTAssertTrue(select.waitForExistence(timeout: 8))
        if !select.isHittable { app.swipeUp() }
        let row = app.buttons["workbench-pack-row"].firstMatch
        for _ in 0..<3 {
            select.tap()
            XCTAssertTrue(row.waitForExistence(timeout: 8))
            if app.navigationBars.buttons["取消"].exists { app.navigationBars.buttons["取消"].tap() }
            else { app.navigationBars.buttons.firstMatch.tap() }
            XCTAssertTrue(select.waitForExistence(timeout: 6))
        }
        select.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
        XCTAssertTrue(app.buttons["换训练包"].waitForExistence(timeout: 8))
    }

    func testDietWaterUndo218() {
        let app = launchReadyPreview(seed: false)
        app.tabBars.buttons["记录"].tap()
        app.buttons["records_category_饮食"].tap()
        if app.buttons["records_scope_单日"].exists { app.buttons["records_scope_单日"].tap() }
        let cup = app.buttons["water-add218"]
        for _ in 0..<3 where !cup.isHittable { app.swipeUp() }
        XCTAssertTrue(cup.waitForExistence(timeout: 5))
        let before = app.buttons["water-details218"].label
        cup.tap()
        let undo = app.buttons["water-undo218"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        XCTAssertNotEqual(app.buttons["water-details218"].label,before)
        undo.tap()
        XCTAssertEqual(app.buttons["water-details218"].label,before)
    }

    func testTrainingCalendarNavigation217() {
        let app = launchReadyPreview(seed: false)
        app.tabBars.buttons["训练"].tap()
        let reset = app.buttons["plan-calendar-today"]
        XCTAssertTrue(reset.waitForExistence(timeout: 10))
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.calendar = Calendar(identifier: .gregorian)
        fmt.dateFormat = "yyyy-MM-dd"
        let now = Date()
        func cell(_ offset: Int) -> XCUIElement {
            let value = fmt.calendar.date(byAdding: .day, value: offset, to: now)!
            return app.buttons["training-date-" + fmt.string(from: value)]
        }
        XCTAssertTrue(cell(0).waitForExistence(timeout: 5))
        cell(-1).tap()
        XCTAssertTrue(reset.isEnabled)
        app.buttons["plan-calendar-next"].tap()
        XCTAssertTrue(cell(6).waitForExistence(timeout: 5))
        XCTAssertTrue(cell(6).isSelected)
        reset.tap()
        XCTAssertTrue(cell(0).waitForExistence(timeout: 5))
        XCTAssertTrue(cell(0).isSelected)
        let toggle = app.buttons["plan-calendar-toggle"]
        toggle.tap()
        app.buttons["plan-calendar-next"].tap()
        XCTAssertTrue(reset.isEnabled)
        reset.tap()
        toggle.tap()
        XCTAssertTrue(cell(0).waitForExistence(timeout: 5))
        XCTAssertTrue(cell(0).isSelected)
    }

    func testTrainingExerciseLibraryAndRecordsDashboards() {
        let app = launchReadyPreview()
        app.tabBars.buttons["训练"].tap()
        XCTAssertTrue(app.buttons["plan-calendar-today"].waitForExistence(timeout: 6))
        // BUILD188 #8：训练页顶部和「我的」「记录」页同一个页头，右上角是「+」圆钮。
        XCTAssertTrue(app.buttons["training-create-menu"].waitForExistence(timeout: 4))
        snap("training")

        let libButton = app.buttons["plan-open-library"]
        if libButton.waitForExistence(timeout: 3) {
            libButton.tap()
            XCTAssertTrue(app.textFields["exercise-search"].waitForExistence(timeout: 6) || app.searchFields.firstMatch.waitForExistence(timeout: 3))
            snap("exercise_library")
            if app.buttons["完成"].exists {
                app.buttons["完成"].tap()
            } else if app.navigationBars.buttons.firstMatch.exists {
                app.navigationBars.buttons.firstMatch.tap()
            }
        }

        app.tabBars.buttons["记录"].tap()
        // 记录页现在是 BojiRecordsDashboard（导航标题「记录」），
        // 旧版的「记录与档案」「当日训练执行」「本周训练总览」文案随页面重构一起没有了。
        // 改成断言当前实现稳定存在、且带无障碍标识的分类/周期切换条。
        XCTAssertTrue(app.buttons["records_category_训练"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["records_scope_本周"].waitForExistence(timeout: 6))
        snap("records_train")

        if app.buttons["records_scope_本周"].waitForExistence(timeout: 3) {
            app.buttons["records_scope_本周"].tap()
            XCTAssertTrue(app.buttons["records_scope_单日"].exists, "切到本周后周期切换条应仍在")
            snap("records_train_week")
            app.buttons["records_scope_单日"].tap()
        }

        app.buttons["records_category_饮食"].tap()
        XCTAssertTrue(app.buttons["records_diet_add_meal_button"].waitForExistence(timeout: 6))
        // 旧断言的「供能比与餐次分布」是旧版饮食页的分区标题；
        // 现版本的饮食页没有分区标题（比例明细在 BojiDietMacrosSheet 弹层里），
        // 改为断言「记一餐」按钮确实在屏上可点。
        XCTAssertTrue(app.buttons["records_diet_add_meal_button"].isHittable)
        snap("records_diet")

        if app.buttons["records_diet_target_formula"].waitForExistence(timeout: 3) {
            app.buttons["records_diet_target_formula"].tap()
            XCTAssertTrue(app.staticTexts["Mifflin-St Jeor 代谢公式"].waitForExistence(timeout: 5) || app.buttons["关闭"].waitForExistence(timeout: 4))
            snap("diet_target_modal")
            if app.buttons["关闭"].exists { app.buttons["关闭"].tap() }
        }

        app.buttons["records_diet_add_meal_button"].tap()
        XCTAssertTrue(app.buttons["meal-entry-mode"].waitForExistence(timeout: 6) || app.staticTexts["记一餐"].waitForExistence(timeout: 4))
        snap("meal_editor")
        if app.buttons["取消"].exists {
            app.buttons["取消"].tap()
        } else if app.buttons["关闭"].exists {
            app.buttons["关闭"].tap()
        }

        app.buttons["records_category_身体"].tap()
        // 身体分类现在是 2x2 Bento 卡片（体重与走势 / 身体成分与围度 / Apple 健康 / 身体档案与目标），
        // 没有分区标题；旧断言的「Apple 健康同步与档案」在全仓都不存在（引用的是已删除的旧页面）。
        // 卡片标题渲染在 Button 的 label 里 —— SwiftUI 会把 Button 的可访问性标签合并，
        // 不会作为独立 staticText 暴露，所以按 label 包含来匹配。
        for cardTitle in ["体重与走势", "身体成分与围度"] {
            let card = app.buttons
                .matching(NSPredicate(format: "label CONTAINS %@", cardTitle))
                .firstMatch
            XCTAssertTrue(card.waitForExistence(timeout: 6), "身体分类应有「\(cardTitle)」卡片")
        }
        snap("records_body")

        if app.buttons["body_health_connections_button"].waitForExistence(timeout: 3) {
            app.buttons["body_health_connections_button"].tap()
            XCTAssertTrue(app.staticTexts["Apple 健康与手表"].waitForExistence(timeout: 5) || app.buttons["关闭"].waitForExistence(timeout: 5))
            snap("health_connections")
            if app.buttons["关闭"].exists { app.buttons["关闭"].tap() }
        }
    }

    func testMeObservationHubAndDimensionSchedule() {
        let app = launchReadyPreview()
        app.tabBars.buttons["我的"].tap()
        XCTAssertTrue(app.buttons["me_identity_edit_button"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["me_stat_weight"].exists)
        snap("me")

        let paywallRow = app.buttons["会员方案与权益"]
        if paywallRow.waitForExistence(timeout: 4) {
            paywallRow.tap()
            XCTAssertTrue(app.staticTexts["¥8"].waitForExistence(timeout: 5) || app.staticTexts["BOJI CLUB PRO"].waitForExistence(timeout: 5))
            snap("paywall_pro")
            if app.navigationBars.buttons.firstMatch.exists {
                app.navigationBars.buttons.firstMatch.tap()
            }
        }

        let row = app.buttons["Club AI"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
        XCTAssertTrue(app.staticTexts["Club AI"].waitForExistence(timeout: 6))
        snap("observation_hub")

        if app.buttons["observation_tab_观察维度"].waitForExistence(timeout: 4) {
            app.buttons["observation_tab_观察维度"].tap()
            XCTAssertTrue(app.staticTexts["选择需要分析的数据维度"].waitForExistence(timeout: 5))
            snap("observation_dims")
        }

        if app.buttons["observation_tab_排程设置"].waitForExistence(timeout: 4) {
            app.buttons["observation_tab_排程设置"].tap()
            XCTAssertTrue(app.staticTexts["每晚自动生成「今日总结」"].waitForExistence(timeout: 5))
            snap("observation_schedule")
        }
    }

    /// 登录页：一镜到底圆点半调运动人像 + 极简 Logo/名称 + 隐私勾选与 Apple 登录；引导共 8 步（方向 → 性别与经验 → 身体数据 → Apple 健康 → 运动与健身 → 定位服务 → 通知提醒 → 智能功能）。
    func testSignedOutLoginAndFourStepOnboardingFlow() {
        let app = XCUIApplication()
        app.launchEnvironment["BOJI_PREVIEW_ACCOUNT"] = "signedOut"
        app.launch()
        XCTAssertTrue(app.staticTexts["薄肌俱乐部"].waitForExistence(timeout: 8))
        let consent = app.buttons["我已年满 18 周岁，已理解并同意薄肌俱乐部的条款和隐私政策。"]
        XCTAssertTrue(consent.waitForExistence(timeout: 8))
        XCTAssertGreaterThan(consent.frame.midY, app.frame.height * 0.55, "勾选框应固定在屏幕下半部分")
        snap("login")

        let devTools = app.staticTexts["开发者快捷通道"].firstMatch
        if devTools.waitForExistence(timeout: 3) { devTools.tap() }
        let preview = app.buttons["体验全新 8 步一镜到底引导"]
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        preview.tap()

        XCTAssertTrue(app.staticTexts["你的训练方向"].waitForExistence(timeout: 8))
        snap("onboarding_goal")
        let next = app.buttons["继续"]
        XCTAssertTrue(next.waitForExistence(timeout: 6))
        next.tap()                                   // 方向 → 性别与经验
        XCTAssertTrue(app.staticTexts["性别与经验"].waitForExistence(timeout: 6))
        snap("onboarding_basics")
        next.tap()                                   // 性别与经验 → 身体数据
        XCTAssertTrue(app.staticTexts["身体数据"].waitForExistence(timeout: 6))
        snap("onboarding_body")
        next.tap()                                   // 身体数据 → Apple 健康
        XCTAssertTrue(app.staticTexts["Apple 健康"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["onboarding_health_permission_button"].exists)
        snap("onboarding_health")
        app.buttons["稍后再说"].tap()                // Apple 健康 → 运动与健身
        XCTAssertTrue(app.staticTexts["运动与健身"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["onboarding_motion_permission_button"].exists)
        snap("onboarding_motion")
        app.buttons["稍后再说"].tap()                // 运动与健身 → 定位服务
        XCTAssertTrue(app.staticTexts["定位服务"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["onboarding_location_permission_button"].exists)
        snap("onboarding_location")
        app.buttons["稍后再说"].tap()                // 定位服务 → 通知提醒
        XCTAssertTrue(app.staticTexts["通知提醒"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["onboarding_notif_permission_button"].exists)
        snap("onboarding_notif")
        app.buttons["稍后再说"].tap()                // 通知提醒 → 智能功能
        XCTAssertTrue(app.staticTexts["智能功能"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["进入薄肌俱乐部"].waitForExistence(timeout: 6), "预览账号不需要授权，可直接进入")
        snap("onboarding_intelligence")
    }

    func testThemedHeroStagesVisualCapture() {
        for themeKind in ["cat", "dog", "octopus", "minimalLab"] {
            let app = XCUIApplication()
            app.launchEnvironment["BOJI_PREVIEW_ACCOUNT"] = "complete"
            app.launchEnvironment["BOJI_PREVIEW_SKIP_GUIDE"] = "1"
            app.launchEnvironment["BOJI_UI_TEST_SEED"] = "1"
            app.launchEnvironment["BOJI_PREVIEW_THEME"] = themeKind
            app.launch()
            XCTAssertTrue(app.staticTexts["home-scene-headline"].waitForExistence(timeout: 12))
            if themeKind != "minimalLab" {
                let stageCenter = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.32))
                stageCenter.tap()
            }
            snap("theme_home_\(themeKind)")
            if themeKind == "cat" {
                app.buttons["home_observation_hub"].tap()
                XCTAssertTrue(app.staticTexts["Club AI"].waitForExistence(timeout: 6))
                snap("theme_obs_cat")
            }
        }
    }

    func testReportExperienceInteractiveVisualCapture() {
        // 1. Daily report reader with Bento KPIs, Charts, Section Tabs, Line Focus & Upgraded Share Poster
        let dailyApp = XCUIApplication()
        dailyApp.launchEnvironment["BOJI_PREVIEW_ACCOUNT"] = "complete"
        dailyApp.launchEnvironment["BOJI_PREVIEW_SKIP_GUIDE"] = "1"
        dailyApp.launchEnvironment["BOJI_UI_TEST_SEED"] = "1"
        dailyApp.launchEnvironment["BOJI_PREVIEW_THEME"] = "cat"
        dailyApp.launchEnvironment["BOJI_AUDIT_SCREEN"] = "daily_report_reader"
        dailyApp.launch()

        XCTAssertTrue(dailyApp.buttons["report.tab.all"].waitForExistence(timeout: 12))
        XCTAssertTrue(dailyApp.buttons["report.tab.nutrition"].exists)
        snap("p6_daily_reader")

        // Tap first interactive paragraph in 今日结论 to verify focus + copy + single-section poster controls
        let firstLine = dailyApp.descendants(matching: .any)["report.line.summary.0"]
        if firstLine.waitForExistence(timeout: 5) {
            firstLine.tap()
            XCTAssertTrue(dailyApp.buttons["复制本段"].waitForExistence(timeout: 4))
            XCTAssertTrue(dailyApp.buttons["海报卡片"].exists)
            snap("p6_daily_focused")

            dailyApp.buttons["海报卡片"].tap()
            XCTAssertTrue(dailyApp.staticTexts["分享预览"].waitForExistence(timeout: 8))
            _ = dailyApp.images["即将分享的记录卡片"].waitForExistence(timeout: 10)
            snap("p6_daily_share_preview")
        }

        // 2. Weekly review reader with 7-day heatmap, charts, survey badges & interactive prose
        let weeklyApp = XCUIApplication()
        weeklyApp.launchEnvironment["BOJI_PREVIEW_ACCOUNT"] = "complete"
        weeklyApp.launchEnvironment["BOJI_PREVIEW_SKIP_GUIDE"] = "1"
        weeklyApp.launchEnvironment["BOJI_UI_TEST_SEED"] = "1"
        weeklyApp.launchEnvironment["BOJI_PREVIEW_THEME"] = "dog"
        weeklyApp.launchEnvironment["BOJI_AUDIT_SCREEN"] = "weekly_review_reader"
        weeklyApp.launch()

        XCTAssertTrue(weeklyApp.buttons["report.tab.all"].waitForExistence(timeout: 12))
        XCTAssertTrue(weeklyApp.buttons["report.tab.training"].exists)
        snap("p6_weekly_reader")
    }

    func testRunningOverhaulVisualCapture() {
        let screens: [(env: String, shot: String, assertText: String, forbidText: String?)] = [
            ("run_launch", "p7_run_launch", "跑步工作台", nil),
            ("run_summary", "p7_run_summary", "每公里分段配速 (Splits)", nil),
            ("records_running", "p7_records_running", "去跑步", nil),
            ("clean_cardio", "p7_clean_cardio", "计划目标 20 分钟", "添加一组")
        ]

        for item in screens {
            let app = XCUIApplication()
            app.launchEnvironment["BOJI_PREVIEW_ACCOUNT"] = "complete"
            app.launchEnvironment["BOJI_PREVIEW_SKIP_GUIDE"] = "1"
            app.launchEnvironment["BOJI_UI_TEST_SEED"] = "1"
            app.launchEnvironment["BOJI_PREVIEW_THEME"] = "cat"
            app.launchEnvironment["BOJI_AUDIT_SCREEN"] = item.env
            app.launch()

            let target = app.descendants(matching: .any)[item.assertText].firstMatch
            XCTAssertTrue(target.waitForExistence(timeout: 15), "Expected \(item.assertText) on audit route \(item.env)")
            if let forbid = item.forbidText {
                XCTAssertFalse(app.buttons[forbid].exists, "Button \(forbid) must NOT appear on clean cardio/running cards")
            }
            snap(item.shot)

            if item.env == "clean_cardio" {
                let runRow = app.descendants(matching: .any)["滨江 5K 节奏跑"].firstMatch
                if runRow.waitForExistence(timeout: 5) {
                    runRow.tap()
                    XCTAssertTrue(app.buttons["查看轨迹与分段战报"].waitForExistence(timeout: 8))
                    XCTAssertFalse(app.buttons["添加一组"].exists, "Running card must NOT have 添加一组")
                    snap("p7_clean_running_card")
                }
            }
        }
    }

    func testRound2AcceptanceShots() {
        let app = XCUIApplication()
        app.launchEnvironment["BOJI_PREVIEW_ACCOUNT"] = "complete"
        app.launchEnvironment["BOJI_PREVIEW_SKIP_GUIDE"] = "1"
        app.launchEnvironment["BOJI_UI_TEST_SEED"] = "1"
        app.launchEnvironment["BOJI_PREVIEW_COMPLETED_TODAY"] = "1"
        app.launch()
        XCTAssertTrue(app.buttons["查看训练"].waitForExistence(timeout: 15))
        snap("r2_home_completed")
        app.tabBars.buttons["训练"].tap()
        XCTAssertTrue(app.buttons["查看训练记录"].waitForExistence(timeout: 8))
        app.buttons["training-day-more"].tap()
        snap("r2_training_menu")
        // 关掉菜单再切 Tab，否则菜单会挡住下一次点击。
        if app.navigationBars.staticTexts.firstMatch.exists {
            app.navigationBars.staticTexts.firstMatch.tap()
        } else {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
        }
        app.tabBars.buttons["主页"].tap()
        XCTAssertTrue(app.buttons["home_quick_camera"].waitForExistence(timeout: 8))
        app.buttons["home_quick_camera"].tap()
        _ = app.buttons["拍摄这一餐"].waitForExistence(timeout: 10)
        snap("r2_meal_sheet")
        if app.buttons["关闭"].firstMatch.exists { app.buttons["关闭"].firstMatch.tap() }
        XCTAssertTrue(app.buttons["home_observation_hub"].waitForExistence(timeout: 8))
        app.buttons["home_observation_hub"].tap()
        XCTAssertTrue(app.staticTexts["Club AI"].waitForExistence(timeout: 8))
        snap("r2_club_ai")

        // 日报全页：点今天的日报卡（先点「现在生成」让预览账号产出本地结果，再进全页）。
        let dailyAction = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'daily-card-action-'")).firstMatch
        if dailyAction.waitForExistence(timeout: 6) {
            dailyAction.tap()
            _ = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'daily-card-action-'")).firstMatch.waitForExistence(timeout: 8)
        }
        let dailyCard = app.buttons["daily-report-card"].firstMatch
        if dailyCard.waitForExistence(timeout: 8) {
            dailyCard.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.18)).tap()
            _ = app.staticTexts["日报"].firstMatch.waitForExistence(timeout: 8)
            snap("r2_daily_page")
            if app.navigationBars.buttons.firstMatch.exists { app.navigationBars.buttons.firstMatch.tap() }
        }

        // 周报全页：点周报卡。
        let weeklyCard = app.buttons["weekly-report-card"].firstMatch
        if weeklyCard.waitForExistence(timeout: 8) {
            weeklyCard.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.2)).tap()
            _ = app.staticTexts["周报"].firstMatch.waitForExistence(timeout: 8)
            snap("r2_weekly_page")
            if app.navigationBars.buttons.firstMatch.exists { app.navigationBars.buttons.firstMatch.tap() }
        }

        app.swipeUp()
        snap("r2_club_ai_sense")
        app.navigationBars.buttons.firstMatch.tap()
        app.tabBars.buttons["记录"].tap()
        app.swipeUp()
        snap("r2_records")
    }

    /// 记录 Tab 下滑后：Tab 栏收缩为小胶囊 + 训练中的悬浮胶囊。
    func testRound2RecordsTabMinimizeAndTrainingCapsule() {
        let app = XCUIApplication()
        app.launchEnvironment["BOJI_PREVIEW_ACCOUNT"] = "complete"
        app.launchEnvironment["BOJI_PREVIEW_SKIP_GUIDE"] = "1"
        app.launchEnvironment["BOJI_UI_TEST_SEED"] = "1"
        app.launchEnvironment["BOJI_PREVIEW_ACTIVE_WORKOUT"] = "1"
        app.launch()
        // 预览账号入口：环境变量有时不会把账号带进来，改用登录页的 DEBUG 入口兜底。
        let homeButton = app.buttons["继续训练"]
        if !homeButton.waitForExistence(timeout: 12) {
            let previewEntry = app.buttons["直接进入主页"]
            if previewEntry.waitForExistence(timeout: 12) { previewEntry.tap() }
        }
        XCTAssertTrue(homeButton.waitForExistence(timeout: 20))
        // 训练进行中时 iOS 26 的底部 accessory 会改变 tab bar 的无障碍暴露方式，
        // 这里用坐标点「记录」Tab，不依赖 tabBars 元素。
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.62, dy: 0.955)).tap()
        _ = app.buttons["records_category_picker"].waitForExistence(timeout: 8)
        // 连续下滑触发 Tab 栏收缩（tabBarMinimizeBehavior(.onScrollDown)）。
        // 用慢速拖拽（更接近真实手指滚动），合成 swipe 不会触发系统的滚动联动。
        for _ in 0..<4 {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.24))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.15)
            usleep(400_000)
        }
        snap("r2_records_tab_minimized")
    }

    // MARK: - 临时性能探针（滚动掉帧）

    /// 真实慢速拖拽，模拟手指滚动（合成 swipe 不触发系统滚动联动）。
    private func slowScroll(_ app: XCUIApplication, times: Int) {
        for _ in 0..<times {
            let down = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62))
            let up = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.24))
            down.press(forDuration: 0.05, thenDragTo: up, withVelocity: .slow, thenHoldForDuration: 0.15)
            usleep(350_000)
            let back = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.24))
            let backDown = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62))
            back.press(forDuration: 0.05, thenDragTo: backDown, withVelocity: .slow, thenHoldForDuration: 0.15)
            usleep(350_000)
        }
    }

    func testPerfScrollHomeHitches() {
        let app = launchReadyPreview()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 20))
        usleep(1_000_000)
        let opts = XCTMeasureOptions.default
        opts.iterationCount = 1
        var metrics: [XCTMetric] = [XCTCPUMetric(application: app)]
        if #available(iOS 26.0, *) { metrics.append(XCTHitchMetric(application: app)) }
        measure(metrics: metrics, options: opts) {
            slowScroll(app, times: 3)
        }
    }

    /// 页面静止时的 CPU 占用：如果某页在待机就持续烧 CPU，卡顿会渗透到该页的全部滚动。
    func testPerfIdleHomeCPU() {
        let app = launchReadyPreview()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 20))
        usleep(3_000_000)
        let opts = XCTMeasureOptions.default
        opts.iterationCount = 1
        measure(metrics: [XCTCPUMetric(application: app)], options: opts) {
            usleep(6_000_000)
        }
    }

    /// 对照组：关掉 hero 视频后的首页滚动 CPU。
    /// 对照组：关掉 hero 视频后的首页待机 CPU，用来量化视频本身占多少。
    func testPerfIdleRecordsCPU() {
        let app = launchReadyPreview()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 20))
        app.tabBars.buttons["记录"].tap()
        usleep(3_000_000)
        let opts = XCTMeasureOptions.default
        opts.iterationCount = 1
        measure(metrics: [XCTCPUMetric(application: app)], options: opts) {
            usleep(6_000_000)
        }
    }

    func testPerfScrollRecordsHitches() {
        let app = launchReadyPreview()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 20))
        app.tabBars.buttons["记录"].tap()
        usleep(1_000_000)
        let opts = XCTMeasureOptions.default
        opts.iterationCount = 1
        var metrics: [XCTMetric] = [XCTCPUMetric(application: app)]
        if #available(iOS 26.0, *) { metrics.append(XCTHitchMetric(application: app)) }
        measure(metrics: metrics, options: opts) {
            slowScroll(app, times: 3)
        }
    }
}

import XCTest
import CoreLocation
@testable import BojiClub

@MainActor
final class BojiUXV2Tests: XCTestCase {

    func testLunarFestivalsAndCivilHolidays() {
        let zone = TimeZone(identifier: "Asia/Shanghai")!
        let spring = BojiFestivalCalendar.firstDate(inYear: 2026, timeZone: zone) {
            $0.month == 1 && $0.day == 1 && !$0.isLeapMonth
        }
        let boat = BojiFestivalCalendar.firstDate(inYear: 2026, timeZone: zone) {
            $0.month == 5 && $0.day == 5 && !$0.isLeapMonth
        }
        let moon = BojiFestivalCalendar.firstDate(inYear: 2026, timeZone: zone) {
            $0.month == 8 && $0.day == 15 && !$0.isLeapMonth
        }
        XCTAssertNotNil(spring)
        XCTAssertNotNil(boat)
        XCTAssertNotNil(moon)
        XCTAssertEqual(BojiFestivalCalendar.match(spring!, timeZone: zone), .spring)
        XCTAssertEqual(BojiFestivalCalendar.match(boat!, timeZone: zone), .dragonBoat)
        XCTAssertEqual(BojiFestivalCalendar.match(moon!, timeZone: zone), .midAutumn)

        XCTAssertEqual(BojiFestivalCalendar.kind(lunarMonth: 12, lunarDay: 29, isLeapMonth: false, gregorianMonth: 1, gregorianDay: 20, isBirthday: false), .spring)
        XCTAssertEqual(BojiFestivalCalendar.kind(lunarMonth: 1, lunarDay: 3, isLeapMonth: false, gregorianMonth: 2, gregorianDay: 2, isBirthday: false), .spring)
        XCTAssertEqual(BojiFestivalCalendar.kind(lunarMonth: 12, lunarDay: 28, isLeapMonth: false, gregorianMonth: 1, gregorianDay: 20, isBirthday: false), nil)
        XCTAssertEqual(BojiFestivalCalendar.kind(lunarMonth: 5, lunarDay: 5, isLeapMonth: true, gregorianMonth: 7, gregorianDay: 1, isBirthday: false), nil)
        XCTAssertEqual(BojiFestivalCalendar.kind(lunarMonth: 5, lunarDay: 5, isLeapMonth: false, gregorianMonth: 6, gregorianDay: 19, isBirthday: false), .dragonBoat)
        XCTAssertEqual(BojiFestivalCalendar.kind(lunarMonth: 8, lunarDay: 15, isLeapMonth: false, gregorianMonth: 9, gregorianDay: 25, isBirthday: false), .midAutumn)
        XCTAssertEqual(BojiFestivalCalendar.kind(lunarMonth: 1, lunarDay: 15, isLeapMonth: false, gregorianMonth: 3, gregorianDay: 3, isBirthday: false), .lantern)
        XCTAssertEqual(BojiFestivalCalendar.kind(lunarMonth: 6, lunarDay: 6, isLeapMonth: false, gregorianMonth: 8, gregorianDay: 8, isBirthday: false), .fitnessDay)
        XCTAssertEqual(BojiFestivalCalendar.kind(lunarMonth: 8, lunarDay: 20, isLeapMonth: false, gregorianMonth: 10, gregorianDay: 2, isBirthday: false), .nationalDay)
        XCTAssertEqual(BojiFestivalCalendar.kind(lunarMonth: 11, lunarDay: 2, isLeapMonth: false, gregorianMonth: 12, gregorianDay: 22, isBirthday: false), .winterSolstice)
        XCTAssertEqual(BojiFestivalCalendar.kind(lunarMonth: 11, lunarDay: 12, isLeapMonth: false, gregorianMonth: 1, gregorianDay: 1, isBirthday: false), .newYear)
        XCTAssertEqual(BojiFestivalCalendar.kind(lunarMonth: 4, lunarDay: 4, isLeapMonth: false, gregorianMonth: 5, gregorianDay: 5, isBirthday: true), .birthday)

        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = zone
        let national = gregorian.date(from: DateComponents(timeZone: zone, year: 2026, month: 10, day: 1, hour: 12))!
        XCTAssertEqual(BojiFestivalCalendar.match(national, timeZone: zone), .nationalDay)
        let fitness = gregorian.date(from: DateComponents(timeZone: zone, year: 2026, month: 8, day: 8, hour: 12))!
        XCTAssertEqual(BojiFestivalCalendar.match(fitness, timeZone: zone), .fitnessDay)
    }

    func testCompanionMilestones() {
        XCTAssertEqual(BojiCompanionMilestone.unlockedTier(days: 0), 0)
        XCTAssertEqual(BojiCompanionMilestone.unlockedTier(days: 1), 1)
        XCTAssertEqual(BojiCompanionMilestone.unlockedTier(days: 6), 1)
        XCTAssertEqual(BojiCompanionMilestone.unlockedTier(days: 7), 7)
        XCTAssertEqual(BojiCompanionMilestone.unlockedTier(days: 29), 7)
        XCTAssertEqual(BojiCompanionMilestone.unlockedTier(days: 30), 30)
        XCTAssertEqual(BojiCompanionMilestone.unlockedTier(days: 100), 100)
        XCTAssertEqual(BojiCompanionMilestone.unlockedTier(days: 364), 100)
        XCTAssertEqual(BojiCompanionMilestone.unlockedTier(days: 365), 365)

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let start = calendar.date(from: DateComponents(timeZone: calendar.timeZone, year: 2026, month: 1, day: 1, hour: 9))!
        XCTAssertEqual(BojiCompanionMilestone.inclusiveDays(from: start, to: start, calendar: calendar), 1)
        let day7 = calendar.date(byAdding: .day, value: 6, to: start)!
        XCTAssertEqual(BojiCompanionMilestone.inclusiveDays(from: start, to: day7, calendar: calendar), 7)
        XCTAssertEqual(BojiCompanionMilestone.unlockedTier(days: BojiCompanionMilestone.inclusiveDays(from: start, to: day7, calendar: calendar)), 7)
    }

    func testThemePersistenceForCutePacks() {
        let suite = "boji.theme.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        // 旧版猫咪/汪汪/章鱼主题已下线，读取时自动回落并重置为极简黑白。
        for legacy in ["cat", "dog", "octopus", "minimalLab"] {
            defaults.set(legacy, forKey: BojiThemeStorage.kindKey)
            let reader = BojiThemeManager(defaults: defaults, reloadWidgets: false)
            XCTAssertEqual(reader.kind, .minimalLab)
            XCTAssertEqual(reader.palette.kind, .minimalLab)
            XCTAssertEqual(reader.palette.badgeSymbol, BojiThemeKind.minimalLab.badgeSymbol)
        }
        let writer = BojiThemeManager(defaults: defaults, reloadWidgets: false)
        writer.festivalAutoDress = false
        let reader = BojiThemeManager(defaults: defaults, reloadWidgets: false)
        XCTAssertFalse(reader.festivalAutoDress)
    }

    func testPlanPackAppendReplaceAndSave() throws {
        let chest = try XCTUnwrap(BojiPlanPackEngine.presets().first { $0.name == "练胸与三头" })
        let template = BojiPlanPackEngine.template(from: chest, createdAt: Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertTrue(template.draft.structurallyValid)
        XCTAssertTrue(BojiPlanPackEngine.isPack(template))
        XCTAssertTrue(BojiPlanPackEngine.isPreset(template))
        let incoming = BojiPlanPackEngine.exercises(from: BojiPlanPackEngine.movements(from: template), sessionID: nil)
        XCTAssertGreaterThanOrEqual(incoming.count, 4)

        let kept = Exercise(name: "旧动作", muscle: "背", sets: [TrainingSet(weight: 10, reps: 8)])
        let appended = BojiPlanPackEngine.apply(existing: [kept], incoming: incoming, mode: .append, sessionID: nil)
        XCTAssertEqual(appended.count, incoming.count + 1)
        XCTAssertEqual(appended.first?.name, "旧动作")

        let replaced = BojiPlanPackEngine.apply(existing: [kept], incoming: incoming, mode: .replace, sessionID: nil)
        XCTAssertEqual(replaced.map(\.name), incoming.map(\.name))
        XCTAssertFalse(replaced.contains { $0.name == "旧动作" })

        let session = UUID()
        let otherSession = UUID()
        var other = Exercise(name: "另一场", muscle: "腿", sets: [TrainingSet(weight: 40, reps: 5, completed: true, actualEntered: true)])
        other.workoutSessionID = otherSession
        var current = Exercise(name: "这场", muscle: "胸", sets: [TrainingSet(weight: 20, reps: 8)])
        current.workoutSessionID = session
        let scoped = BojiPlanPackEngine.apply(existing: [other, current], incoming: incoming, mode: .replace, sessionID: session)
        XCTAssertTrue(scoped.contains { $0.name == "另一场" && $0.workoutSessionID == otherSession })
        XCTAssertFalse(scoped.contains { $0.name == "这场" })
        XCTAssertTrue(scoped.contains { $0.name == incoming[0].name && $0.workoutSessionID == session })

        let saved = BojiPlanPackEngine.blueprint(named: "我的胸日", muscleTag: "胸", from: incoming)
        let savedTemplate = BojiPlanPackEngine.template(from: saved)
        XCTAssertEqual(savedTemplate.draft.title, "我的胸日")
        XCTAssertEqual(BojiPlanPackEngine.movements(from: savedTemplate).map(\.name), incoming.map(\.name))
        XCTAssertFalse(BojiPlanPackEngine.isPreset(savedTemplate))
        let mounted = BojiPlanPackEngine.planDay(from: savedTemplate)
        XCTAssertEqual(mounted.movements.count, incoming.count)
        XCTAssertNotEqual(mounted.movements.first?.id, BojiPlanPackEngine.movements(from: savedTemplate).first?.id)
    }

    func testCardioPaceAndBackgroundElapsed() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var clock = BojiCardioClock()
        clock.start(at: now.addingTimeInterval(-24 * 60 - 18))
        XCTAssertEqual(clock.elapsed(at: now), 1458, accuracy: 0.001)
        XCTAssertEqual(BojiCardioMath.clockLabel(seconds: 1458), "00:24:18")
        XCTAssertEqual(BojiCardioMath.paceLabel(durationSeconds: 1458, distanceKM: 5), "4'52\"")
        XCTAssertEqual(BojiCardioMath.paceSecondsPerKM(durationSeconds: 1458, distanceKM: 5) ?? 0, 291.6, accuracy: 0.001)
        XCTAssertNil(BojiCardioMath.paceSecondsPerKM(durationSeconds: 100, distanceKM: 0))

        clock.pause(at: now)
        let later = now.addingTimeInterval(90)
        XCTAssertEqual(clock.elapsed(at: later), 1458, accuracy: 0.001)
        XCTAssertFalse(clock.isRunning)
        XCTAssertNil(clock.runningSince)
    }

    func testHomeTrainingLogIsolationAndObservationCopy() {
        var day = DayLog()
        let finished = UUID()
        let active = UUID()
        day.workoutSessions = [
            WorkoutSession(id: finished, startedAt: Date(), endedAt: Date(), savedAt: Date()),
            WorkoutSession(id: active, startedAt: Date())
        ]
        day.activeWorkoutSessionID = active
        let done = TrainingSet(weight: 20, reps: 8, completed: true, actualEntered: true)
        let waiting = TrainingSet(weight: 20, reps: 8, completed: false, actualEntered: false)
        day.exercises = [
            Exercise(name: "已结束卧推", muscle: "胸", sets: [done, done, done], workoutSessionID: finished),
            Exercise(name: "飞鸟", muscle: "胸", sets: [done, waiting, waiting], workoutSessionID: active)
        ]
        day.meals = [Meal(name: "午饭", category: "午餐", calories: 500, protein: 30, carbs: 40, fat: 12)]

        let training = day.trainingLog
        XCTAssertEqual(training.exercises.map(\.name), ["飞鸟"])
        XCTAssertEqual(training.completedSets, 1)
        XCTAssertEqual(training.totalSets, 3)
        XCTAssertEqual(day.completedSets, 4)
        XCTAssertEqual(training.calories, day.calories)

        let scene = BojiHomeSceneCopy.make(
            exercises: training.exercises,
            activeWorkout: false,
            confirmed: false,
            calories: day.calories,
            protein: day.protein,
            calorieTarget: 1920,
            proteinTarget: 116,
            sessionMinutes: 40
        )
        XCTAssertEqual(scene.phase, .training)
        XCTAssertEqual(scene.headline, "训练中  已完成 1/3 组")
        XCTAssertTrue(scene.legend.contains("练 1/3"))
        XCTAssertTrue(scene.subline.contains("飞鸟"))

        let before = BojiHomeSceneCopy.make(
            exercises: [Exercise(name: "卧推", muscle: "胸", sets: [waiting, waiting])],
            activeWorkout: false,
            confirmed: false,
            calories: 500,
            protein: 30,
            calorieTarget: 1920,
            proteinTarget: 116,
            sessionMinutes: 40
        )
        XCTAssertEqual(before.phase, .before)
        XCTAssertEqual(before.headline, "今天练胸  1 个动作 2 组")
        XCTAssertTrue(before.subline.contains("还能吃"))
        XCTAssertTrue(before.subline.contains("蛋白还差"))

        let empty = BojiHomeSceneCopy.make(exercises: [], activeWorkout: false, confirmed: false, calories: 0, protein: 0, calorieTarget: 1800, proteinTarget: 100, sessionMinutes: 30)
        XCTAssertEqual(empty.headline, "今天待安排")

        XCTAssertEqual(BojiObservationCopy.reportLine(dailyEnabled: true, dailyHour: 21, reportReady: false), "每晚 21:00 自动生成今日总结")
        XCTAssertEqual(BojiObservationCopy.reportLine(dailyEnabled: false, dailyHour: 22, reportReady: false), "手动总结，随时回顾训练与饮食")
        XCTAssertEqual(BojiObservationCopy.statusCapsule(dailyEnabled: true, dailyHour: 21, dimensionCount: 5), "自动总结已开启（每晚 21:00）")
        XCTAssertTrue(BojiObservationCopy.weeklySummaryLine(enabled: true, hour: 8, weekday: 2).contains("周一"))
        XCTAssertFalse(BojiObservationCopy.hubSubtitle(dailyEnabled: true, dailyHour: 21, weeklyEnabled: true, weeklyHour: 8, weekday: 2).contains("22:00"))
    }

    func testThemedMatrixPointClouds() {
        let minimal = BojiMatrixPointCloud.points(for: .minimalLab, time: 0.5)
        XCTAssertEqual(minimal.count, 150)
    }

    @MainActor
    func testReportExperienceFormattingAndPosters() {
        let prose = """
        ### 今日执行评估
        今天完成了卧推与划船共 12 组，整体训练节奏稳定。第一句已经超过三十个字用来验证长段落会自动拆分成舒适的分行；第二句继续补充恢复节奏建议与下一练观察点。
        - 蛋白摄入接近目标下限
        - 建议今晚保证 7.5 小时睡眠
        """
        let segments = BojiReportTextFormatter.segments(from: prose)
        XCTAssertGreaterThanOrEqual(segments.count, 5)
        XCTAssertFalse(segments.joined().contains("###"))

        let muscles = [
            BojiTrainingPeriodSummary.MuscleSlice(muscle: "胸", sets: 8, volumeKG: 3200, reps: 80),
            BojiTrainingPeriodSummary.MuscleSlice(muscle: "背", sets: 6, volumeKG: 2400, reps: 60)
        ]
        let dailyArtwork = BojiReportArtworkRenderer.renderDailyArtwork(
            calories: 1850,
            calorieTarget: 2000,
            protein: 135,
            carbs: 210,
            fat: 52,
            muscles: muscles,
            accent: BojiThemeCatalog.palette(.minimalLab).accent,
            nutritionTint: BojiThemeCatalog.palette(.minimalLab).nutrition
        )
        XCTAssertNotNil(dailyArtwork)
        XCTAssertGreaterThan(dailyArtwork?.size.width ?? 0, 100)

        let weeklyArtwork = BojiReportArtworkRenderer.renderWeeklyArtwork(
            bars: [("周一", 2800), ("周二", 0), ("周三", 3400), ("周五", 3100), ("周日", 2200)],
            metricTitle: "本周每日训练容量",
            unit: "kg",
            accent: BojiThemeCatalog.palette(.minimalLab).accent
        )
        XCTAssertNotNil(weeklyArtwork)

        let darkCard = ShareCardView(
            title: "2026-11-12 日报",
            headline: "今天卧推和划船容量稳步推进，蛋白质接近目标，今晚优先保证深睡恢复。",
            stats: ["完成训练 14 组", "总容量 5600 kg", "摄入 1850 kcal", "体重 68.4 kg"],
            tagline: "认真训练，认真记录。",
            sections: [ReportShareSection(title: "今日结论", text: "今天卧推和划船容量稳步推进，蛋白质接近目标。")],
            artwork: dailyArtwork,
            themeBadge: BojiThemeCatalog.palette(.minimalLab).badgeSymbol,
            themeTint: BojiThemeCatalog.palette(.minimalLab).accent,
            cardStyle: .dark
        )
        let darkSummary = darkCard.summaryPage
        XCTAssertEqual(darkSummary.stats.count, 4)
        XCTAssertNotNil(darkSummary.artwork)
        let renderedDark = renderShareImage(darkSummary)
        XCTAssertEqual(Int(renderedDark?.size.width ?? 0), 1080)
        XCTAssertEqual(Int(renderedDark?.size.height ?? 0), 1350)

        var lightCard = darkSummary
        lightCard.cardStyle = .light
        let renderedLight = renderShareImage(lightCard)
        XCTAssertEqual(Int(renderedLight?.size.width ?? 0), 1080)
        XCTAssertEqual(Int(renderedLight?.size.height ?? 0), 1350)

        let dir = URL(fileURLWithPath: "/Users/a01/.gemini/antigravity/brain/c1b087a7-55aa-417b-b122-028596376cf0")
        if FileManager.default.fileExists(atPath: dir.path) {
            if let d = renderedDark?.jpegData(compressionQuality: 0.88) {
                try? d.write(to: dir.appendingPathComponent("p6_daily_poster_dark.jpg"))
            }
            if let l = renderedLight?.jpegData(compressionQuality: 0.88) {
                try? l.write(to: dir.appendingPathComponent("p6_daily_poster_light.jpg"))
            }
        }
    }

    func testBojiRunMathAndGPSSpikeFilter() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let loc0 = CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: 31.2304, longitude: 121.4737),
            altitude: 10,
            horizontalAccuracy: 8,
            verticalAccuracy: 8,
            timestamp: t0
        )
        let poorLoc = CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: 31.2305, longitude: 121.4738),
            altitude: 10,
            horizontalAccuracy: 55,
            verticalAccuracy: 8,
            timestamp: t0.addingTimeInterval(2)
        )
        XCTAssertFalse(BojiRunMath.shouldAcceptLocation(poorLoc, previous: loc0))

        let spikeLoc = CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: 31.2400, longitude: 121.4830),
            altitude: 10,
            horizontalAccuracy: 8,
            verticalAccuracy: 8,
            timestamp: t0.addingTimeInterval(1)
        )
        XCTAssertFalse(BojiRunMath.shouldAcceptLocation(spikeLoc, previous: loc0))

        let validLoc = CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: 31.23048, longitude: 121.4737),
            altitude: 11,
            horizontalAccuracy: 8,
            verticalAccuracy: 8,
            timestamp: t0.addingTimeInterval(3)
        )
        XCTAssertTrue(BojiRunMath.shouldAcceptLocation(validLoc, previous: loc0))

        XCTAssertEqual(BojiRunMath.paceSecondsPerKM(durationSeconds: 1500, distanceKM: 5.0), 300)
        XCTAssertEqual(BojiRunMath.paceLabel(secondsPerKM: 300), "5'00\"")
        XCTAssertEqual(BojiRunMath.clockLabel(seconds: 1505), "25:05")
        XCTAssertGreaterThan(BojiRunMath.estimateCalories(bodyWeightKG: 70, distanceKM: 5, durationSeconds: 1500), 300)

        let splits = BojiRunMath.computeSplits(from: [], totalDurationSeconds: 1550, totalDistanceKM: 5.2)
        XCTAssertEqual(splits.count, 6)
        XCTAssertEqual(splits.first?.kmIndex, 1)
    }

    func testBojiRunTrackStorePersistenceAndAccountErasure() {
        let store = BojiRunTrackStore.shared
        let tempAccountID = 987_654
        defer { _ = store.eraseAccountData(tempAccountID) }

        store.activate(accountID: tempAccountID)
        let rec = BojiRunRecord(
            id: UUID(),
            accountID: tempAccountID,
            dateKey: "2026-11-13",
            exerciseID: nil,
            exerciseName: "测试夜跑",
            mode: .outdoor,
            startedAt: Date().addingTimeInterval(-900),
            endedAt: Date(),
            durationSeconds: 900,
            pausedSeconds: 0,
            distanceKM: 3.0,
            calories: 210,
            avgPaceSeconds: 300,
            bestPaceSeconds: 285,
            avgHeartRate: 156,
            maxHeartRate: 168,
            avgCadenceSPM: 174,
            elevationGainMeters: 12,
            elevationLossMeters: 10,
            splits: BojiRunMath.computeSplits(from: [], totalDurationSeconds: 900, totalDistanceKM: 3.0),
            points: [],
            source: "test"
        )
        store.saveRecord(rec)
        XCTAssertEqual(store.record(id: rec.id)?.exerciseName, "测试夜跑")
        XCTAssertEqual(store.records(in: ["2026-11-13"]).count, 1)

        XCTAssertTrue(store.eraseAccountData(tempAccountID))
        store.activate(accountID: tempAccountID)
        XCTAssertTrue(store.records.isEmpty)
        XCTAssertNil(store.record(id: rec.id))
    }

    func testAppStoreEnsureAndCommitCompletedRunRecordAndCardioClassification() {
        let appStore = AppStore()
        let today = Date()

        XCTAssertTrue(appStore.addQuickCardioExercise(name: "动感单车 / 骑行", minutes: 20, on: today))
        let cycleEx = appStore.log(for: today).exercises.last!
        XCTAssertTrue(cycleEx.isCardioExercise)
        XCTAssertFalse(cycleEx.isRunningExercise)
        XCTAssertEqual(cycleEx.libraryID, "boji-cardio-cycle")

        let runExID = appStore.ensureRunExerciseForCockpit(name: "户外晨跑", mode: .outdoor, on: today)
        XCTAssertNotNil(runExID)
        let runEx = appStore.log(for: today).exercises.first(where: { $0.id == runExID })
        XCTAssertTrue(runEx?.isRunningExercise == true)
        XCTAssertTrue(runEx?.isCardioExercise == true)

        let record = BojiRunRecord(
            id: UUID(),
            accountID: appStore.editingAccountID ?? 0,
            dateKey: ClubDates.key(today),
            exerciseID: runExID,
            exerciseName: "户外晨跑",
            mode: .outdoor,
            startedAt: today.addingTimeInterval(-1800),
            endedAt: today,
            durationSeconds: 1800,
            pausedSeconds: 15,
            distanceKM: 5.42,
            calories: 375,
            avgPaceSeconds: 332,
            bestPaceSeconds: 308,
            avgHeartRate: 159,
            maxHeartRate: 173,
            avgCadenceSPM: 176,
            elevationGainMeters: 28,
            elevationLossMeters: 25,
            splits: BojiRunMath.computeSplits(from: [], totalDurationSeconds: 1800, totalDistanceKM: 5.42),
            points: [],
            source: "test"
        )
        XCTAssertTrue(appStore.commitCompletedRunRecord(record, on: today))
        let committedSet = appStore.log(for: today).exercises.first(where: { $0.id == runExID })?.sets.first
        XCTAssertEqual(committedSet?.validCompletion, true)
        XCTAssertEqual(committedSet?.distanceKM ?? 0, 5.42, accuracy: 0.01)
        XCTAssertEqual(committedSet?.runTrackID, record.id)
        XCTAssertEqual(committedSet?.avgCadenceSPM, 176)
        XCTAssertFalse(committedSet?.cardioSummaryLabel.isEmpty ?? true)
    }
}

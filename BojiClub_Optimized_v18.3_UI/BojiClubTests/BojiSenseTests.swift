import XCTest
@testable import BojiClub

@MainActor
final class BojiSenseTests: XCTestCase {

    func testFiveDayHabitProfilerCapsAtFiveDaysAndComputesPersona() {
        let baseMorning = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 10, minute: 30)) ?? Date()
        var days: [BojiHabitDayInput] = []
        for idx in 0..<6 {
            let start = Calendar.current.date(byAdding: .day, value: idx, to: baseMorning) ?? baseMorning
            let end = start.addingTimeInterval(2400)
            days.append(
                BojiHabitDayInput(
                    dateKey: String(format: "2026-11-%02d", idx + 1),
                    startedAt: start,
                    endedAt: end,
                    exercises: [
                        .init(name: "平板杠铃卧推", muscle: "胸", isCardio: false, completedSetCount: 4, repsList: [10, 10, 8, 8], restSeconds: 90, estimatedSetSeconds: 28),
                        .init(name: "上斜哑铃卧推", muscle: "胸", isCardio: false, completedSetCount: 3, repsList: [12, 10, 10], restSeconds: 75, estimatedSetSeconds: 30)
                    ]
                )
            )
        }

        let profile = BojiFiveDayHabitProfiler.buildProfile(from: days)
        XCTAssertEqual(profile.learnedDays, 5)
        XCTAssertEqual(profile.dailyProgress, [true, true, true, true, true])
        XCTAssertTrue(profile.isReady)
        XCTAssertEqual(profile.dominantMuscle, "胸")
        XCTAssertEqual(profile.dominantMuscleRatio, 1.0, accuracy: 0.01)
        XCTAssertEqual(profile.topExercises.first, "平板杠铃卧推")
        XCTAssertTrue([75, 90].contains(profile.medianRestSeconds))
        XCTAssertEqual(profile.preferredWindow, "上午")
    }

    func testAirPodsRunningPostureAnalyzerDetectsHeadDownAndFatigue() {
        let calibration = AirPodsCalibrationProfile(neutralPitchDeg: -2.0, neutralRollDeg: 0, calibratedAt: Date(), isCalibrated: true)
        let analyzer = RunningPostureAnalyzer(
            calibration: calibration,
            baselineWindowSeconds: 10,
            headDownThresholdDeg: -15,
            headDownSustainSeconds: 4,
            alertCooldownSeconds: 20,
            // 生产默认是 240 秒（4 分钟，见 RunningPostureAnalyzer 的注释）。
            // 这里测的是「疲劳能不能被识别出来」，所以显式给一个短门槛，
            // 让基线在第 10 秒锁定之后就能进入疲劳判定。
            allowFatigueAfterSeconds: 20
        )

        var sawHeadDown = false
        var sawFatigue = false

        // 前 12 秒稳态跑姿，正常抬头，轻微晃动
        for i in 0..<24 {
            let t = Double(i) * 0.5
            let accelPeak = (i % 2 == 0) ? 0.5 : 0.05
            let alert = analyzer.process(HeadPostureFrame(t: t, pitchDeg: -3.0, rollDeg: (i % 2 == 0 ? 1.2 : -1.2), yawDeg: 0, verticalAccelG: accelPeak))
            if case .headDown = alert { sawHeadDown = true }
        }
        XCTAssertFalse(sawHeadDown)

        // 13s ~ 22s 持续低头
        for i in 24..<44 {
            let t = Double(i) * 0.5
            let alert = analyzer.process(HeadPostureFrame(t: t, pitchDeg: -24.0, rollDeg: (i % 2 == 0 ? 1.0 : -1.0), yawDeg: 0, verticalAccelG: (i % 2 == 0 ? 0.45 : 0.05)))
            if case .headDown = alert { sawHeadDown = true }
        }
        XCTAssertTrue(sawHeadDown)

        // 30s 之后抬头但头部晃动大幅加剧 + 步频变慢
        for i in 60..<120 {
            let t = Double(i) * 0.5
            let sway = (i % 2 == 0) ? 7.5 : -7.5
            let slowStep = (i % 4 == 0) ? 0.5 : 0.05
            let alert = analyzer.process(HeadPostureFrame(t: t, pitchDeg: -2.0, rollDeg: sway, yawDeg: 0, verticalAccelG: slowStep))
            if case .fatigueDrift = alert { sawFatigue = true }
        }
        XCTAssertTrue(sawFatigue)

        let report = analyzer.finalizeReport(exerciseName: "户外跑步")
        XCTAssertEqual(report.exerciseName, "户外跑步")
        XCTAssertLessThan(report.stabilityScore, 100)
        XCTAssertGreaterThan(report.headDownRatio, 0.1)
        XCTAssertLessThanOrEqual(report.pitchSamples.count, 24)
        XCTAssertNotNil(report.fatigueOnsetMinute)
    }

    func testHeadGestureGateStrictlyEnforcesEightSecondWindow() {
        var gate = HeadGestureConfirmationGate()
        let t0 = Date()

        // 门控未打开时，任何点头都必须被忽略
        XCTAssertEqual(gate.ingest(pitchDeg: 0, yawDeg: 0, at: t0), .none)
        XCTAssertEqual(gate.ingest(pitchDeg: -22, yawDeg: 0, at: t0.addingTimeInterval(0.3)), .none)

        // 打开 8 秒窗口
        gate.open(at: t0, duration: 8.0)
        XCTAssertTrue(gate.isOpen(at: t0.addingTimeInterval(2)))

        // 超时第 9 秒必须自动关闭
        XCTAssertFalse(gate.isOpen(at: t0.addingTimeInterval(9)))
        XCTAssertEqual(gate.ingest(pitchDeg: -25, yawDeg: 0, at: t0.addingTimeInterval(9.1)), .none)
    }

    /// 一次真实点头：低下去 30° 再用 0.4 秒抬回来，必须命中 nodConfirm。
    func testHeadGestureGateDetectsDeliberateNod() {
        var gate = HeadGestureConfirmationGate()
        let t0 = Date()
        gate.open(at: t0, duration: 8.0)

        // 40Hz 采样（AirPods 头部姿态常见帧率），0.05s 一帧
        let pitchTrack: [Double] = [0, 0, -2, -8, -16, -24, -30, -30, -26, -14, -4, 0, 0]
        var decision = HeadGestureDecision.none
        for (idx, pitch) in pitchTrack.enumerated() {
            let t = t0.addingTimeInterval(0.2 + Double(idx) * 0.05)
            let out = gate.ingest(pitchDeg: pitch, yawDeg: 0, at: t)
            if out != .none { decision = out }
        }
        XCTAssertEqual(decision, .nodConfirm)
    }

    /// 用户报的「轻轻一动就直接结束测试」：小幅晃动必须既不确认也不结束窗口。
    func testHeadGestureGateIgnoresSlightMovementAndKeepsWindowOpen() {
        var gate = HeadGestureConfirmationGate()
        let t0 = Date()
        gate.open(at: t0, duration: 8.0)

        // 日常轻微晃动：俯仰 ±12°、偏航 ±10°，来回好几轮
        let jitter: [(Double, Double)] = [
            (0, 0), (-6, 3), (-12, 6), (-8, 2), (-2, -4), (4, -8),
            (10, -10), (6, -6), (0, 0), (-5, 4), (-11, 8), (-7, 3), (0, -2)
        ]
        for (idx, sample) in jitter.enumerated() {
            let t = t0.addingTimeInterval(0.3 + Double(idx) * 0.05)
            XCTAssertEqual(gate.ingest(pitchDeg: sample.0, yawDeg: sample.1, at: t), .none)
        }
        // 关键：窗口不能被这次晃动关掉
        XCTAssertTrue(gate.isOpen(at: t0.addingTimeInterval(1.2)))
    }

    /// 一直低头看手机（低头 30° 但不抬头）不能被判成点头确认。
    func testHeadGestureGateRejectsSustainedHeadDown() {
        var gate = HeadGestureConfirmationGate()
        let t0 = Date()
        gate.open(at: t0, duration: 8.0)

        var decision = HeadGestureDecision.none
        for idx in 0..<20 {
            let t = t0.addingTimeInterval(0.2 + Double(idx) * 0.05)
            let out = gate.ingest(pitchDeg: idx < 4 ? Double(idx) * -7.5 : -30, yawDeg: 0, at: t)
            if out != .none { decision = out }
        }
        XCTAssertEqual(decision, .none)
        XCTAssertTrue(gate.isOpen(at: t0.addingTimeInterval(1.5)))
    }

    /// 瞬时抽动（0.1 秒内摆动 30°）不能被判成点头。
    func testHeadGestureGateRejectsInstantaneousJerk() {
        var gate = HeadGestureConfirmationGate()
        let t0 = Date()
        gate.open(at: t0, duration: 8.0)

        var decision = HeadGestureDecision.none
        let track: [Double] = [0, 0, -30, 0, 0, 0, 0, 0, 0]
        for (idx, pitch) in track.enumerated() {
            let t = t0.addingTimeInterval(0.2 + Double(idx) * 0.012)
            let out = gate.ingest(pitchDeg: pitch, yawDeg: 0, at: t)
            if out != .none { decision = out }
        }
        XCTAssertEqual(decision, .none)
    }

    /// 摇头必须命中 shakeReject，且左右摆幅足够、能回正。
    func testHeadGestureGateDetectsDeliberateShake() {
        var gate = HeadGestureConfirmationGate()
        let t0 = Date()
        gate.open(at: t0, duration: 8.0)

        let yawTrack: [Double] = [0, 0, 10, 22, 34, 38, 30, 12, -8, -14, -6, 0, 0]
        var decision = HeadGestureDecision.none
        for (idx, yaw) in yawTrack.enumerated() {
            let t = t0.addingTimeInterval(0.2 + Double(idx) * 0.05)
            let out = gate.ingest(pitchDeg: 0, yawDeg: yaw, at: t)
            if out != .none { decision = out }
        }
        XCTAssertEqual(decision, .shakeReject)
    }

    func testBodyPoseRepStateMachineSquatPushupAndPlank() {
        let squat = BodyPoseRepStateMachine(kind: .squat)
        let squatDown = BodyPoseJointMap(leftHip: CGPoint(x: 0.45, y: 0.45), leftKnee: CGPoint(x: 0.62, y: 0.43), leftAnkle: CGPoint(x: 0.50, y: 0.15))
        let squatUp = BodyPoseJointMap(leftHip: CGPoint(x: 0.50, y: 0.65), leftKnee: CGPoint(x: 0.51, y: 0.40), leftAnkle: CGPoint(x: 0.50, y: 0.15))
        _ = squat.process(joints: squatDown, timestamp: 1.0)
        let sqOut = squat.process(joints: squatUp, timestamp: 2.0)
        XCTAssertEqual(sqOut.reps, 1)

        let plank = BodyPoseRepStateMachine(kind: .plankHold)
        let aligned = BodyPoseJointMap(leftShoulder: CGPoint(x: 0.2, y: 0.55), leftHip: CGPoint(x: 0.5, y: 0.54), leftAnkle: CGPoint(x: 0.8, y: 0.52))
        _ = plank.process(joints: aligned, timestamp: 0.0)
        let plankOut = plank.process(joints: aligned, timestamp: 0.5)
        XCTAssertTrue(plankOut.alignmentOK)
        XCTAssertEqual(plankOut.holdSeconds, 0.5, accuracy: 0.01)
    }

    func testWatchSetMotionDetectorCompletesSetAfterRestCooldownAndRejectsIdleNoise() {
        let detector = WatchSetMotionDetector(
            expectedFamily: .pushPress,
            sampleRateHz: 50.0,
            minActiveSeconds: 3.0,
            stopStillnessSeconds: 1.5
        )

        // 先喂 3 秒静止/微小干扰 -> 不能误触发
        for i in 0..<150 {
            let t = Double(i) / 50.0
            let out = detector.ingest(BojiSenseMotionSample(t: t, ax: 0.01, ay: -0.99, az: 0.02, gx: 0.02, gy: 0.01, gz: 0.01))
            XCTAssertNotEqual(out.phase, .setCompleted)
        }

        // 喂 5 秒 0.8Hz 周期卧推波形 -> 必须进入 activeSet
        var sawActive = false
        for i in 150..<400 {
            let t = Double(i) / 50.0
            let s = sin(2.0 * .pi * 0.8 * t)
            let c = cos(2.0 * .pi * 0.8 * t)
            let out = detector.ingest(BojiSenseMotionSample(t: t, ax: 0.25 * s, ay: 0.85 * s - 1.0, az: 0.25 * c, gx: 1.1 * c, gy: 0.35 * s, gz: 0.35 * c))
            if out.phase == .activeSet { sawActive = true }
        }
        XCTAssertTrue(sawActive)

        // 放下杠铃静止 3 秒 -> 触发一次 .setCompleted
        var completedCount = 0
        for i in 400..<550 {
            let t = Double(i) / 50.0
            let out = detector.ingest(BojiSenseMotionSample(t: t, ax: 0.0, ay: -1.0, az: 0.0, gx: 0.0, gy: 0.0, gz: 0.0))
            if out.phase == .setCompleted { completedCount += 1 }
        }
        XCTAssertEqual(completedCount, 1)
    }

    func testIMUFlywheelStoreExportsCreateMLDatasetDirectories() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("BojiFlywheelTest_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = BojiIMUFlywheelStore(fileURL: tempDir.appendingPathComponent("flywheel.json"))
        let samples = (0..<50).map { i in
            BojiSenseMotionSample(t: Double(i) / 50.0, ax: 0.1, ay: -0.8, az: 0.2, gx: 0.4, gy: 0.2, gz: 0.1)
        }
        store.appendRecord(
            exerciseName: "杠铃卧推",
            family: .pushPress,
            labelSource: .confirmedSet,
            reps: 10,
            weight: 60,
            samples: samples,
            forceRecord: true
        )
        XCTAssertEqual(store.records.count, 1)
        let exportRoot = store.exportCreateMLDataset(to: tempDir)
        XCTAssertNotNil(exportRoot)
        if let exportRoot {
            let classFolder = exportRoot.appendingPathComponent("pushPress")
            let contents = try FileManager.default.contentsOfDirectory(atPath: classFolder.path)
            XCTAssertFalse(contents.isEmpty)
        }
    }

    func testEmptyHabitProfileUsesSixtySecondDefaultRestParity() {
        let empty = BojiFiveDayHabitProfiler.buildProfile(from: [])
        XCTAssertEqual(empty.medianRestSeconds, 60)
        XCTAssertEqual(empty.learnedDays, 0)
    }

    func testWatchSetRejectedKindRoundTripsWithoutZeroingPayload() throws {
        let event = BojiWatchSetEvent(
            kind: .rejectedSet,
            dateKey: "2026-11-12",
            exerciseID: UUID(),
            setID: UUID(),
            reps: 10,
            weight: 60,
            durationSeconds: nil,
            confidence: 0.91,
            detectedFamily: .pushPress
        )
        let data = try JSONEncoder().encode(event)
        let decoded = try JSONDecoder().decode(BojiWatchSetEvent.self, from: data)
        if case .rejectedSet = decoded.kind {
            XCTAssertEqual(decoded.reps, 10)
        } else {
            XCTFail("Expected .rejectedSet, got \(decoded.kind)")
        }
    }

    func testSlowTempoPeriodicityCompletesSet() {
        for hz in [0.25, 0.35, 0.5] {
            let detector = WatchSetMotionDetector(
                expectedFamily: .pushPress,
                sampleRateHz: 50.0,
                minActiveSeconds: 4.0,
                stopStillnessSeconds: 1.5
            )
            var completed = 0
            let activeFrames = Int(50 * 16)
            for i in 0..<activeFrames {
                let t = Double(i) / 50.0
                let s = sin(2.0 * .pi * hz * t)
                let c = cos(2.0 * .pi * hz * t)
                _ = detector.ingest(BojiSenseMotionSample(
                    t: t,
                    ax: 0.35 * s,
                    ay: 0.9 * s - 1.0,
                    az: 0.3 * c,
                    gx: 1.2 * c,
                    gy: 0.4 * s,
                    gz: 0.4 * c
                ))
            }
            for i in activeFrames..<(activeFrames + 150) {
                let t = Double(i) / 50.0
                let out = detector.ingest(BojiSenseMotionSample(t: t, ax: 0, ay: -1, az: 0, gx: 0, gy: 0, gz: 0))
                if out.phase == .setCompleted { completed += 1 }
            }
            XCTAssertEqual(completed, 1, "Expected setCompleted for \(hz)Hz slow tempo")
        }
    }

    func testNoiseDoesNotTriggerSetCompleted() {
        let detector = WatchSetMotionDetector(
            expectedFamily: .pushPress,
            sampleRateHz: 50.0,
            minActiveSeconds: 3.0,
            stopStillnessSeconds: 1.5
        )
        var completed = 0
        for i in 0..<(50 * 60) {
            let t = Double(i) / 50.0
            let noise = Double.random(in: -0.03...0.03)
            let out = detector.ingest(BojiSenseMotionSample(
                t: t,
                ax: noise,
                ay: -1.0 + noise,
                az: noise,
                gx: noise,
                gy: noise,
                gz: noise
            ))
            if out.phase == .setCompleted { completed += 1 }
        }
        XCTAssertEqual(completed, 0)
    }

    func testRepCounterCountsKnownPeaks() {
        let rate = 50.0
        var samples: [BojiSenseMotionSample] = []
        // 10 个完整周期，约 1.5s/次
        for i in 0..<(50 * 16) {
            let t = Double(i) / rate
            let s = sin(2.0 * .pi * (1.0 / 1.5) * t)
            samples.append(BojiSenseMotionSample(t: t, ax: 0.6 * s, ay: -1 + 0.8 * s, az: 0.1, gx: 0.8 * s, gy: 0.2, gz: 0.1))
        }
        let result = BojiRepCounter().countReps(samples: samples, sampleRateHz: rate)
        XCTAssertEqual(result.reps, 10)
    }

    func testKinematicArchetypeInferenceCoversAllStrengthPatterns() {
        XCTAssertEqual(BojiKinematicArchetype.infer(exerciseName: "哑铃弯举", muscle: "二头", expectedFamily: .armIsolation), .curlArc)
        XCTAssertEqual(BojiKinematicArchetype.infer(exerciseName: "哑铃侧平举", muscle: "肩", expectedFamily: .armIsolation), .armRaise)
        XCTAssertEqual(BojiKinematicArchetype.infer(exerciseName: "绳索三头下压", muscle: "三头", expectedFamily: .armIsolation), .extensionArc)
        XCTAssertEqual(BojiKinematicArchetype.infer(exerciseName: "哑铃推肩", muscle: "肩", expectedFamily: .pushPress), .verticalPress)
        XCTAssertEqual(BojiKinematicArchetype.infer(exerciseName: "平板杠铃卧推", muscle: "胸", expectedFamily: .pushPress), .horizontalPress)
        XCTAssertEqual(BojiKinematicArchetype.infer(exerciseName: "俯卧撑", muscle: "胸", expectedFamily: .pushPress), .plantedPress)
        XCTAssertEqual(BojiKinematicArchetype.infer(exerciseName: "高位下拉", muscle: "背", expectedFamily: .verticalPull), .pullRow)
        XCTAssertEqual(BojiKinematicArchetype.infer(exerciseName: "坐姿划船", muscle: "背", expectedFamily: .horizontalPull), .pullRow)
        XCTAssertEqual(BojiKinematicArchetype.infer(exerciseName: "杠铃深蹲", muscle: "腿", expectedFamily: .lowerHold), .lowerCompound)
        // 动作库全量审计边界回归用例
        XCTAssertEqual(BojiKinematicArchetype.infer(exerciseName: "高双杠宽距臂屈伸", muscle: "胸", expectedFamily: .pushPress), .plantedPress)
        XCTAssertEqual(BojiKinematicArchetype.infer(exerciseName: "凳上臂屈伸（双腿抬高）", muscle: "手臂", expectedFamily: .armIsolation), .plantedPress)
        XCTAssertEqual(BojiKinematicArchetype.infer(exerciseName: "倒立撑", muscle: "手臂", expectedFamily: .pushPress), .plantedPress)
        XCTAssertEqual(BojiKinematicArchetype.infer(exerciseName: "固定器械坐姿小腿推举", muscle: "小腿", expectedFamily: .lowerHold), .lowerCompound)
        XCTAssertEqual(BojiKinematicArchetype.infer(exerciseName: "负重窄握引体向上（臂屈伸架）", muscle: "背", expectedFamily: .verticalPull), .pullRow)
        XCTAssertEqual(BojiKinematicArchetype.infer(exerciseName: "拉力器绳索上斜卧推式划船", muscle: "背", expectedFamily: .horizontalPull), .pullRow)
        XCTAssertEqual(BojiKinematicArchetype.infer(exerciseName: "蝴蝶机夹胸", muscle: "胸", expectedFamily: .armIsolation), .armRaise)
        XCTAssertEqual(BojiKinematicArchetype.infer(exerciseName: "中位绳索夹胸", muscle: "胸", expectedFamily: .armIsolation), .armRaise)
        XCTAssertEqual(BojiKinematicArchetype.infer(exerciseName: "杠铃片夹胸推", muscle: "胸", expectedFamily: .pushPress), .horizontalPress)

        let heavyBench = BojiExerciseKinematicContext.infer(
            exerciseName: "平板杠铃卧推",
            muscle: "胸",
            targetWeightKg: 80,
            targetReps: 5,
            expectedFamily: .pushPress
        )
        XCTAssertTrue(heavyBench.isHeavyStrengthLoad)
        XCTAssertEqual(heavyBench.equipment, .barbell)
        XCTAssertGreaterThanOrEqual(heavyBench.minCycleSeconds, 0.90)

        let cableRow = BojiExerciseKinematicContext.infer(
            exerciseName: "绳索坐姿划船",
            muscle: "背",
            targetWeightKg: 35,
            targetReps: 12,
            expectedFamily: .horizontalPull
        )
        XCTAssertEqual(cableRow.equipment, .cable)
        XCTAssertLessThan(cableRow.strokeFloorScale, 1.0)
    }

    func testWristJitterAndTapsProduceZeroRepsAndNeverCompleteSet() {
        let rate = 50.0
        // 模拟高频手腕晃动 / 震动（4Hz 小幅抖动，无真实动作行程）
        var jitter: [BojiSenseMotionSample] = []
        for i in 0..<(50 * 8) {
            let t = Double(i) / rate
            let shake = sin(2.0 * .pi * 4.2 * t)
            jitter.append(BojiSenseMotionSample(
                t: t,
                ax: 0.14 * shake,
                ay: -1.0 + 0.12 * shake,
                az: 0.08 * cos(2.0 * .pi * 3.8 * t),
                gx: 0.55 * shake,
                gy: 0.25 * shake,
                gz: 0.18 * shake
            ))
        }
        let contexts: [BojiExerciseKinematicContext] = [
            .infer(exerciseName: "哑铃弯举", muscle: "二头", targetWeightKg: 10, targetReps: 12, expectedFamily: .armIsolation),
            .infer(exerciseName: "哑铃推肩", muscle: "肩", targetWeightKg: 14, targetReps: 10, expectedFamily: .pushPress),
            .infer(exerciseName: "杠铃卧推", muscle: "胸", targetWeightKg: 60, targetReps: 8, expectedFamily: .pushPress),
            .infer(exerciseName: "坐姿划船", muscle: "背", targetWeightKg: 40, targetReps: 12, expectedFamily: .horizontalPull)
        ]
        for ctx in contexts {
            let countRes = BojiRepCounter(kinematicContext: ctx).countReps(samples: jitter, sampleRateHz: rate)
            XCTAssertEqual(countRes.reps, 0, "Wrist jitter must count 0 reps for \(ctx.exerciseName)")

            let detector = WatchSetMotionDetector(
                expectedFamily: ctx.expectedFamily,
                sampleRateHz: rate,
                minActiveSeconds: 3.0,
                stopStillnessSeconds: 1.5,
                kinematicContext: ctx
            )
            var completed = 0
            for s in jitter {
                let out = detector.ingest(s)
                XCTAssertNil(out.liveDetectedReps, "Live reps must stay clean on jitter for \(ctx.exerciseName)")
                if out.phase == .setCompleted { completed += 1 }
            }
            for i in 0..<150 {
                let t = 8.0 + Double(i) / rate
                let out = detector.ingest(BojiSenseMotionSample(t: t, ax: 0, ay: -1, az: 0, gx: 0, gy: 0, gz: 0))
                if out.phase == .setCompleted { completed += 1 }
            }
            XCTAssertEqual(completed, 0, "Wrist jitter must never complete a set for \(ctx.exerciseName)")
        }
    }

    func testLiveRepDisplayLocksInOnlyAfterTwoValidReps() {
        let rate = 50.0
        let ctx = BojiExerciseKinematicContext.infer(
            exerciseName: "哑铃推肩",
            muscle: "肩",
            targetWeightKg: 15,
            targetReps: 10,
            expectedFamily: .pushPress
        )
        let detector = WatchSetMotionDetector(
            expectedFamily: .pushPress,
            sampleRateHz: rate,
            minActiveSeconds: 3.0,
            stopStillnessSeconds: 1.5,
            kinematicContext: ctx
        )
        var maxLive = 0
        var sawOneRepLive = false
        for i in 0..<(50 * 8) {
            let t = Double(i) / rate
            let s = sin(2.0 * .pi * 0.65 * t)
            let c = cos(2.0 * .pi * 0.65 * t)
            let out = detector.ingest(BojiSenseMotionSample(
                t: t,
                ax: 0.25 * s,
                ay: 0.85 * s - 1.0,
                az: 0.20 * c,
                gx: 1.0 * c,
                gy: 0.30 * s,
                gz: 0.25 * c
            ))
            if let live = out.liveDetectedReps {
                if live == 1 { sawOneRepLive = true }
                maxLive = max(maxLive, live)
            }
        }
        XCTAssertFalse(sawOneRepLive, "Live rep display must stay clean until at least 2 valid reps are locked in")
        XCTAssertGreaterThanOrEqual(maxLive, 2)
    }

    func testRepCounterSurvivesSingleUnrackSpikeWhileCountingSquat() {
        let rate = 50.0
        var samples: [BojiSenseMotionSample] = []
        // 5 个标准深蹲周期（约 2.0s/次），但在第 0.4s 处注入一次真实的出杠瞬间冲击尖峰
        for i in 0..<(50 * 11) {
            let t = Double(i) / rate
            let s = sin(2.0 * .pi * 0.5 * t)
            let unrackBump = (i >= 18 && i <= 23) ? 2.6 : 0.0
            samples.append(BojiSenseMotionSample(
                t: t,
                ax: 0.12 * s,
                ay: -1.0 + 0.35 * s + unrackBump,
                az: 0.10 * s,
                gx: 0.25 * s,
                gy: 0.15 * s,
                gz: 0.10 * s
            ))
        }
        let ctx = BojiExerciseKinematicContext.infer(
            exerciseName: "史密斯深蹲",
            muscle: "腿",
            targetWeightKg: 80,
            targetReps: 5,
            expectedFamily: .lowerHold
        )
        let result = BojiRepCounter(kinematicContext: ctx).countReps(samples: samples, sampleRateHz: rate)
        XCTAssertGreaterThanOrEqual(result.reps, 4, "Single unrack spike must not zero out a real squat set")
    }

    func testCadenceEstimatorTracksSyntheticVerticalSignal() {
        let analyzer = RunningPostureAnalyzer(calibration: AirPodsCalibrationProfile(isCalibrated: true))
        var series: [(t: TimeInterval, v: Double)] = []
        let rate = 25.0
        let stepHz = 2.8 // 168 spm
        for i in 0..<Int(rate * 8) {
            let t = Double(i) / rate
            let v = abs(sin(2.0 * .pi * stepHz * t)) * 0.5
            series.append((t, v))
        }
        let spm = analyzer.estimateCadenceSPM(from: series)
        XCTAssertNotNil(spm)
        if let spm {
            XCTAssertEqual(spm, 168, accuracy: 8)
        }
    }

    func testWatchSetEventDecodesLegacyPayloadWithoutNewFields() throws {
        let legacy = """
        {"id":"AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE","kind":"confirmedSet","dateKey":"2026-11-13","exerciseID":"AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE","setID":"AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE","reps":10,"weight":60,"confidence":0.9,"detectedFamily":"pushPress","createdAt":0}
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(BojiWatchSetEvent.self, from: legacy)
        XCTAssertNil(decoded.detectedReps)
        XCTAssertNil(decoded.restSecondsActual)
        XCTAssertEqual(decoded.reps, 10)
    }

    func testAirPodsConfirmationGateDoesNotAutoConfirmOnTimeout() async throws {
        let service = BojiAirPodsMotionService()
        service.nodConfirmEnabled = false
        var confirmCalled = false

        service.openConfirmationGate(
            title: "第 1 组  杠铃卧推",
            subtitle: "60kg × 10 次",
            exerciseID: UUID(),
            setID: UUID(),
            date: Date(),
            reps: 10,
            weight: 60,
            duration: 0.05,
            onConfirm: { confirmCalled = true },
            onReject: {}
        )
        XCTAssertNotNil(service.pendingConfirmation)

        try await Task.sleep(for: .milliseconds(160))
        XCTAssertFalse(confirmCalled, "8s timeout must never auto-confirm without nod or manual tap")
        XCTAssertNotNil(service.pendingConfirmation)
        XCTAssertEqual(service.lastGestureStatus, "没有确认，这一组不会自动记上")

        service.confirmPendingNow()
        XCTAssertTrue(confirmCalled)
        XCTAssertNil(service.pendingConfirmation)
    }

    // MARK: - 画像「已学到 vs 学习中」判定

    /// 零训练用户不能被显示成「已记住」。
    /// 回归点：旧实现拿中文哨兵串（"尚未固定时段" / "待采样"）在两处各判各的，
    /// 空画像的 preferredWindow 实际是 "待采样"，于是被判成已记住。
    func testEmptyHabitProfileIsNeverMarkedAsLearned() {
        let empty = BojiFiveDayHabitProfiler.buildProfile(from: [])
        XCTAssertFalse(empty.hasRealSamples)
        XCTAssertFalse(empty.learnedTopExercises)
        XCTAssertFalse(empty.learnedDominantMuscle)
        XCTAssertFalse(empty.learnedTempo)
        XCTAssertFalse(empty.learnedRestSeconds)
        XCTAssertFalse(empty.learnedRepRange)
        XCTAssertFalse(empty.learnedPreferredWindow)
        XCTAssertFalse(empty.learnedSessionScale)
        // 规则默认值仍要保留（历史兼容）
        XCTAssertEqual(empty.medianRestSeconds, 60)
    }

    func testHabitProfileWithRealSamplesIsMarkedAsLearned() {
        let start = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 10, minute: 30)) ?? Date()
        let days: [BojiHabitDayInput] = (0..<3).map { idx in
            let dayStart = Calendar.current.date(byAdding: .day, value: idx, to: start) ?? start
            return BojiHabitDayInput(
                dateKey: String(format: "2026-11-%02d", idx + 1),
                startedAt: dayStart,
                endedAt: dayStart.addingTimeInterval(2400),
                exercises: [
                    .init(name: "平板杠铃卧推", muscle: "胸", isCardio: false, completedSetCount: 4, repsList: [10, 10, 8, 8], restSeconds: 90, estimatedSetSeconds: 28)
                ]
            )
        }
        let profile = BojiFiveDayHabitProfiler.buildProfile(from: days)
        XCTAssertTrue(profile.hasRealSamples)
        XCTAssertTrue(profile.learnedTopExercises)
        XCTAssertTrue(profile.learnedDominantMuscle)
        XCTAssertTrue(profile.learnedRestSeconds)
        XCTAssertTrue(profile.learnedPreferredWindow)
    }

    // MARK: - 动作库「可见」口径

    /// 服务端、App 和本地名称表使用相同的动作 ID 集合。
    func testVisibleCatalogMatchesProductScope() {
        XCTAssertEqual(ExerciseVisibleCatalog.count, 1337)
        XCTAssertEqual(ExerciseVisibleCatalog.idSet.count, 1337, "id 不应重复")
        let groupedSum = ExerciseVisibleCatalog.groupedByPart.reduce(0) { $0 + $1.items.count }
        XCTAssertEqual(groupedSum, ExerciseVisibleCatalog.count, "部位分组条目数之和必须等于总数")
        XCTAssertFalse(ExerciseVisibleCatalog.groupedByPart.isEmpty)
    }

    func testFullCatalogAliasesAndIDs() {
        XCTAssertEqual(ExerciseVisibleCatalog.idSet, Set(ExerciseNames.allLocalizedCatalog.map(\.id)))
        XCTAssertEqual(ExerciseAliases.catalogName(for: "暴力上杠"), "单杠双力臂")
        XCTAssertEqual(ExerciseAliases.catalogName(for: "HSPU"), "倒立撑")
        XCTAssertTrue(ExerciseAliases.catalogMatches(id: "0631", tokens: ["shuanglibi"]))
        XCTAssertTrue(ExerciseAliases.catalogMatches(id: "1773", tokens: ["单手", "毛巾"]))
        XCTAssertTrue(ExerciseAliases.catalogMatches(id: "0796", tokens: ["zzjfl"]))
    }

    /// 体能与持续有氧独立统计。
    /// 体能动作不能因为部位字符串带「有氧」而被判成有氧动作族。
    func testVisibleCatalogSeparatesCardioFromConditioning() {
        let cardio = ExerciseVisibleCatalog.entries.filter { $0.isCardio }
        XCTAssertEqual(cardio.count, 24, "持续有氧应为 24 项")
        for entry in cardio {
            XCTAssertEqual(
                BojiMotionFamily.infer(exerciseName: entry.name, muscle: entry.part, isCardio: entry.isCardio),
                .cardioRhythm,
                "\(entry.name) 应归为有氧节律族"
            )
        }

        let conditioning = ExerciseVisibleCatalog.entries.filter { $0.trainingType == "体能／全身" }
        XCTAssertEqual(conditioning.count, 54, "体能／全身应为 54 项")
        for entry in conditioning {
            XCTAssertNotEqual(
                BojiMotionFamily.infer(exerciseName: entry.name, muscle: entry.part, isCardio: entry.isCardio),
                .cardioRhythm,
                "\(entry.name) 是体能动作，不应被判成有氧节律族"
            )
        }
    }
}

extension BojiSenseTests {
    func testWatchCardioWireFormatAndMenu() throws {
        let menu = BojiCardioMachineKind.indoorMenu
        XCTAssertEqual(menu.map(\.title), ["跑步机", "爬坡机", "楼梯机", "动感单车", "椭圆机", "划船机", "滑雪机", "跳绳燃脂", "游泳", "自由有氧"])
        XCTAssertEqual(Set(menu), Set(BojiCardioMachineKind.allCases))
        let kinds: [BojiWatchRunKind] = [.indoor, .outdoor] + menu.map { BojiWatchRunKind.machine($0) }
        for kind in kinds {
            let encoded = try JSONEncoder().encode(kind)
            XCTAssertEqual(try JSONDecoder().decode(String.self, from: encoded), kind.rawValue)
            XCTAssertEqual(try JSONDecoder().decode(BojiWatchRunKind.self, from: encoded), kind)
        }
        XCTAssertEqual(BojiWatchRunKind(rawValue: "indoor"), .indoor)
        XCTAssertEqual(BojiWatchRunKind(rawValue: "outdoor"), .outdoor)
        XCTAssertNil(BojiWatchRunKind(rawValue: "unknown"))
    }

    func testWatchIndoorCardioOfflineAndRetry() throws {
        for machine in BojiCardioMachineKind.indoorMenu {
            let start = Date(timeIntervalSince1970: 1_750_000_000)
            let result = BojiWatchWorkoutResult(ownerID: 1, dateKey: ClubDates.key(start), sessionID: nil,
                title: machine.title, run: .machine(machine), startedAt: start, endedAt: start.addingTimeInterval(620),
                elapsedSeconds: 600, distanceKM: machine == .swimming ? 0.25 : 0, energyKcal: 65,
                averageHeartRate: 122, exercises: [],
                pauseIntervals: [.init(start: start.addingTimeInterval(120), end: start.addingTimeInterval(140))])
            var day = DayLog()
            XCTAssertTrue(day.mergeWatchIndoorCardio(result))
            XCTAssertTrue(day.mergeWatchIndoorCardio(result))
            XCTAssertEqual(day.workoutSessions?.count, 1)
            XCTAssertEqual(day.exercises.count, 1)
            let session = try XCTUnwrap(day.workoutSessions?.first)
            XCTAssertEqual(session.watchImportID, result.id)
            XCTAssertEqual(session.sessionKind, .indoorCardio)
            XCTAssertEqual(session.cardioDetail?.machine, machine)
            XCTAssertEqual(session.pausedSeconds(through: start.addingTimeInterval(620)), 20)
            XCTAssertEqual(session.cardioDetail?.distanceKM, result.distanceKM)
            let exercise = try XCTUnwrap(day.exercises.first)
            XCTAssertEqual(exercise.libraryID, machine.libraryID)
            let set = try XCTUnwrap(exercise.sets.first)
            XCTAssertTrue(set.validCompletion)
            XCTAssertEqual(set.cardioMachine, machine.rawValue)
            XCTAssertEqual(set.avgHeartRate, 122)
            XCTAssertEqual(set.durationSeconds, 600)
            XCTAssertNil(set.runMode)
            XCTAssertNil(set.runTrackID)
        }
    }

    func testWatchCardioReplacesOnlyItsPlaceholder() throws {
        let start = Date()
        var result = BojiWatchWorkoutResult(ownerID: nil, dateKey: ClubDates.key(start), sessionID: nil,
            title: "划船机", run: .machine(.rowing), startedAt: start,
            endedAt: start.addingTimeInterval(120), elapsedSeconds: 120, exercises: [])
        var day = DayLog()
        let otherID = UUID()
        let placeholder = TrainingSet(reps: 0, durationSeconds: 0, cardioMachine: "rowing", actualEntered: false)
        day.exercises = [Exercise(name: "划船机", muscle: "有氧", sets: [placeholder], workoutSessionID: result.id)]
        day.workoutSessions = [WorkoutSession(id: otherID), WorkoutSession(id: result.id, sessionKind: .indoorCardio)]
        day.activeWorkoutSessionID = otherID
        XCTAssertTrue(day.mergeWatchIndoorCardio(result))
        XCTAssertEqual(day.activeWorkoutSessionID, otherID)
        XCTAssertEqual(day.exercises.count, 1)
        XCTAssertEqual(day.exercises.first?.sets.first?.id, placeholder.id)
        XCTAssertEqual(day.exercises.first?.sets.first?.validCompletion, true)
        result.run = .outdoor
        XCTAssertFalse(day.mergeWatchIndoorCardio(result))
        result.run = .indoor
        XCTAssertFalse(day.mergeWatchIndoorCardio(result))
    }
}

/// BUILD199：舍弃同步与控制指令的协议契约。
@MainActor
final class BojiWatchControlContractTests: XCTestCase {
    func testPlanPayloadWithoutDiscardMarksStillDecodes() throws {
        let payload = BojiWatchPlanPayload(dateKey: "2026-12-12", updatedAt: Date(), autoDetectEnabled: true,
                                           genericFallbackEnabled: false, restSecondsDefault: 60,
                                           fiveDayLearnedDays: 0, exercises: [])
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(payload)) as? [String: Any])
        json.removeValue(forKey: "discardedSessions")
        let decoded = try JSONDecoder().decode(BojiWatchPlanPayload.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(decoded.discardedSessions)
    }

    func testDiscardMarksRoundTrip() throws {
        let id = UUID()
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        var payload = BojiWatchPlanPayload(dateKey: "2026-12-12", updatedAt: at, autoDetectEnabled: true,
                                           genericFallbackEnabled: false, restSecondsDefault: 60,
                                           fiveDayLearnedDays: 0, exercises: [])
        payload.discardedSessions = [BojiWatchDiscardMark(sessionID: id, at: at)]
        let decoded = try JSONDecoder().decode(BojiWatchPlanPayload.self, from: JSONEncoder().encode(payload))
        XCTAssertEqual(decoded.discardedSessions, [BojiWatchDiscardMark(sessionID: id, at: at)])
    }

    func testControlCommandRoundTrip() throws {
        let command = BojiWatchControlCommand(kind: .discard, sessionID: UUID(), dateKey: "2026-12-12", ownerID: 7)
        let decoded = try JSONDecoder().decode(BojiWatchControlCommand.self, from: JSONEncoder().encode(command))
        XCTAssertEqual(decoded, command)
        XCTAssertEqual(BojiWatchControlCommand.messageKey, "boji_watch_control")
        for kind in [BojiWatchControlCommand.Kind.discard, .pause, .resume, .end] {
            let item = BojiWatchControlCommand(kind: kind, sessionID: nil, dateKey: "2026-12-12", ownerID: nil)
            XCTAssertEqual(try JSONDecoder().decode(BojiWatchControlCommand.self, from: JSONEncoder().encode(item)).kind, kind)
        }
    }

    func testDiscardMarkCoversOnlySessionsStartedBeforeDiscard() {
        let discardedAt = Date(timeIntervalSince1970: 1_800_000_000)
        // 舍弃前开始的那一场：已舍弃。
        XCTAssertTrue(BojiWatchDiscardMark.covers(discardedAt: discardedAt, startedAt: discardedAt.addingTimeInterval(-600)))
        // 同一个场次 id 舍弃后重新开始：不算舍弃。
        XCTAssertFalse(BojiWatchDiscardMark.covers(discardedAt: discardedAt, startedAt: discardedAt.addingTimeInterval(60)))
        // 两端时钟误差在容差内：仍算舍弃。
        XCTAssertTrue(BojiWatchDiscardMark.covers(discardedAt: discardedAt, startedAt: discardedAt.addingTimeInterval(1), tolerance: 2))
        // 开始时间未知：按已舍弃处理；没有标记：不舍弃。
        XCTAssertTrue(BojiWatchDiscardMark.covers(discardedAt: discardedAt, startedAt: nil))
        XCTAssertFalse(BojiWatchDiscardMark.covers(discardedAt: nil, startedAt: discardedAt))
    }

    func testQ2TaxonomyAndLosslessCodecAndSelfSimilarity() {
        // 1. 动作库 Q 标映射与低腕部信号器械排除
        XCTAssertEqual(BojiQ2Taxonomy.canonicalClass(forExerciseName: "平板杠铃卧推"), .chestFlatPress)
        XCTAssertEqual(BojiQ2Taxonomy.canonicalClass(forExerciseName: "宽握高位下拉"), .latPulldown)
        XCTAssertEqual(BojiQ2Taxonomy.canonicalClass(forExerciseName: "哑铃二头弯举"), .bicepCurlSupinated)
        XCTAssertNil(BojiQ2Taxonomy.canonicalClass(forExerciseName: "坐姿腿屈伸"))
        XCTAssertNil(BojiQ2Taxonomy.canonicalClass(forExerciseName: "器械坐姿提踵"))
        XCTAssertNil(BojiQ2Taxonomy.canonicalClass(forExerciseName: "平板支撑"))
        XCTAssertTrue(BojiQ2Taxonomy.isAutoDetectSupported(exerciseName: "上斜哑铃卧推"))
        XCTAssertFalse(BojiQ2Taxonomy.isAutoDetectSupported(exerciseName: "45度腿举"))

        // 2. 无损 50Hz 10 通道二进制压缩编解码往返精度校验
        let samples = (0..<200).map { i -> BojiSenseMotionSample in
            let t = Double(i) / 50.0
            let s = sin(2.0 * .pi * 0.7 * t)
            return BojiSenseMotionSample(
                t: t,
                ax: 0.3 * s, ay: -0.95, az: 0.12 * s,
                gx: 1.2 * s, gy: -0.4 * s, gz: 0.25 * s,
                ux: 0.3 * s, uy: 0.05 * s, uz: 0.12 * s,
                gvx: 0.0, gvy: -1.0, gvz: 0.0
            )
        }
        let encoded = BojiQ2LosslessCodec.encode(samples)
        let decoded = BojiQ2LosslessCodec.decode(encoded)
        XCTAssertEqual(decoded.count, samples.count)
        XCTAssertLessThan(abs((decoded[50].ux ?? 0) - (samples[50].ux ?? 0)), 0.001)
        XCTAssertLessThan(abs(decoded[50].gx - samples[50].gx), 0.001)

        // 3. 周期波形自相似度：规则正弦力量组高分
        let sim = BojiQ2AntiFalsePositiveGate.cycleSelfSimilarity(
            samples: samples,
            repTimestamps: [0.35, 1.78, 3.21],
            archetype: .horizontalPress,
            sampleRateHz: 50.0
        )
        XCTAssertGreaterThan(sim, 0.70)
    }
}

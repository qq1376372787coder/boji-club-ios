import Foundation
import CoreGraphics

// MARK: - 5 天习惯画像分析器（Pure Swift，零大模型依赖）

/// 从每日训练日志抽象出的轻量输入结构，确保 shared 层解耦 UI 与 AppStore。
struct BojiHabitDayInput: Sendable {
    struct ExerciseEntry: Sendable {
        var name: String
        var muscle: String
        var isCardio: Bool
        var completedSetCount: Int
        var repsList: [Int]
        var restSeconds: Int?
        var estimatedSetSeconds: Int?
    }

    var dateKey: String
    var startedAt: Date?
    var endedAt: Date?
    var exercises: [ExerciseEntry]
}

enum BojiFiveDayHabitProfiler {
    static let targetDays = 5

    static func buildProfile(from inputs: [BojiHabitDayInput]) -> BojiSenseFiveDayProfile {
        let validDays = inputs
            .filter { day in day.exercises.contains(where: { $0.completedSetCount > 0 }) }
            .sorted { $0.dateKey > $1.dateKey }

        let learnedDays = min(targetDays, validDays.count)
        let dailyProgress = (0..<targetDays).map { $0 < learnedDays }

        guard !validDays.isEmpty else {
            // 空画像不再写中文占位文案：「还没学到」由 hasRealSamples == false 表达，
            // 具体显示什么交给 UI 决定，避免同一个哨兵字符串在两处各判各的。
            // medianRestSeconds 保留 60 的规则默认值（单测有断言）。
            return BojiSenseFiveDayProfile(
                learnedDays: 0,
                dailyProgress: dailyProgress,
                topExercises: [],
                dominantMuscle: nil,
                dominantMuscleRatio: 0,
                tempoSummary: "",
                medianRestSeconds: 60,
                repRangeSummary: "",
                preferredWindow: "",
                sessionScaleSummary: ""
            )
        }

        let windowDays = Array(validDays.prefix(targetDays))
        var exerciseSetCounts: [String: Int] = [:]
        var muscleSetCounts: [String: Int] = [:]
        var allReps: [Int] = []
        var restSamples: [Int] = []
        var setDurationSamples: [Int] = []
        var startHours: [Int] = []
        var totalCompletedSets = 0
        var totalExerciseCount = 0

        let calendar = Calendar(identifier: .gregorian)
        for day in windowDays {
            if let started = day.startedAt {
                startHours.append(calendar.component(.hour, from: started))
            }
            var dayExerciseCount = 0
            var daySets = 0
            for ex in day.exercises where ex.completedSetCount > 0 {
                dayExerciseCount += 1
                daySets += ex.completedSetCount
                exerciseSetCounts[ex.name, default: 0] += ex.completedSetCount
                let m = ex.muscle.isEmpty ? (ex.isCardio ? "有氧" : "综合") : ex.muscle
                muscleSetCounts[m, default: 0] += ex.completedSetCount
                allReps.append(contentsOf: ex.repsList.filter { $0 > 0 })
                if let r = ex.restSeconds, r > 0 { restSamples.append(r) }
                if let dur = ex.estimatedSetSeconds, dur > 0 { setDurationSamples.append(dur) }
            }
            totalCompletedSets += daySets
            totalExerciseCount += dayExerciseCount

            if restSamples.isEmpty, let s = day.startedAt, let e = day.endedAt, daySets > 1 {
                let totalSpan = max(60.0, e.timeIntervalSince(s))
                let activeEstimate = Double(daySets) * 32.0
                let restGap = Int(max(35.0, min(240.0, (totalSpan - activeEstimate) / Double(max(1, daySets - 1)))))
                restSamples.append(restGap)
            }
        }

        let sortedExercises = exerciseSetCounts.sorted { lhs, rhs in
            lhs.value == rhs.value ? lhs.key < rhs.key : lhs.value > rhs.value
        }
        let topExercises = Array(sortedExercises.prefix(3).map(\.key))

        let totalMuscleSets = max(1, muscleSetCounts.values.reduce(0, +))
        let topMuscle = muscleSetCounts.max { lhs, rhs in lhs.value < rhs.value }
        let dominantMuscle = topMuscle?.key
        let dominantRatio = topMuscle.map { Double($0.value) / Double(totalMuscleSets) } ?? 0

        let medianRest: Int = {
            guard !restSamples.isEmpty else { return 75 }
            let sorted = restSamples.sorted()
            return sorted[sorted.count / 2]
        }()

        let repRangeSummary: String = {
            guard !allReps.isEmpty else { return "自重/计时为主" }
            let sorted = allReps.sorted()
            let low = sorted[max(0, (sorted.count - 1) / 4)]
            let high = sorted[min(sorted.count - 1, (sorted.count * 3) / 4)]
            return low == high ? "约 \(low) 次/组" : "多在 \(low)–\(high) 次"
        }()

        let preferredWindow: String = {
            guard !startHours.isEmpty else { return "尚未固定时段" }
            let avgHour = startHours.reduce(0, +) / startHours.count
            switch avgHour {
            case 5..<10: return "清晨"
            case 10..<13: return "上午"
            case 13..<18: return "下午"
            default: return "晚间"
            }
        }()

        let avgSets = Int((Double(totalCompletedSets) / Double(windowDays.count)).rounded())
        let avgEx = max(1, Int((Double(totalExerciseCount) / Double(windowDays.count)).rounded()))
        let sessionScale = "约 \(avgSets) 组 \(avgEx) 个动作"

        let tempoSummary: String = {
            if !setDurationSamples.isEmpty {
                let avgDur = setDurationSamples.reduce(0, +) / setDurationSamples.count
                if avgDur <= 22 { return "紧凑爆发（约 \(avgDur)s/组）" }
                if avgDur <= 42 { return "稳态控制（约 \(avgDur)s/组）" }
                return "耐力/慢离心（约 \(avgDur)s/组）"
            }
            if !allReps.isEmpty {
                let avgRep = allReps.reduce(0, +) / allReps.count
                return avgRep <= 6 ? "重负荷低次数节律" : (avgRep >= 15 ? "肌耐力高次节律" : "标准增肌控速节律")
            }
            return "稳态周期节奏"
        }()

        return BojiSenseFiveDayProfile(
            learnedDays: learnedDays,
            dailyProgress: dailyProgress,
            topExercises: topExercises,
            dominantMuscle: dominantMuscle,
            dominantMuscleRatio: dominantRatio,
            tempoSummary: tempoSummary,
            medianRestSeconds: medianRest,
            repRangeSummary: repRangeSummary,
            preferredWindow: preferredWindow,
            sessionScaleSummary: sessionScale
        )
    }
}

// MARK: - AirPods 跑步低头与疲劳分析引擎

struct HeadPostureFrame: Sendable {
    var t: TimeInterval
    var pitchDeg: Double
    var rollDeg: Double
    var yawDeg: Double
    var verticalAccelG: Double
}

enum RunningPostureAlert: Equatable, Sendable {
    case headDown(pitchDeltaDeg: Double)
    case fatigueDrift(swayRatio: Double, cadenceDropRatio: Double)

    var spokenPrompt: String {
        switch self {
        case .headDown:
            return "注意抬头，视线看向正前方。"
        case .fatigueDrift(_, let cadenceDropRatio):
            if cadenceDropRatio >= 0.05 {
                let pct = Int((cadenceDropRatio * 100).rounded())
                return "步频比刚才慢了约 \(pct)%，注意节奏。"
            }
            return "身体晃动变大了，收紧核心、稳住节奏。"
        }
    }
}

final class RunningPostureAnalyzer {
    let calibration: AirPodsCalibrationProfile
    let baselineWindowSeconds: TimeInterval
    let headDownEnterDeg: Double
    let headDownExitDeg: Double
    let headDownSustainSeconds: TimeInterval
    let alertCooldownSeconds: TimeInterval
    let allowFatigueAfterSeconds: TimeInterval
    let maxFatigueAlertsPerRun: Int
    let headDownEnabled: Bool
    let fatigueEnabled: Bool

    /// 保留最近 20 秒滚动窗口供实时摆动与疲劳窗口评估，防止长跑 1 小时后内存与 O(N²) 膨胀。
    private(set) var frames: [HeadPostureFrame] = []
    private var baselineBuffer: [HeadPostureFrame] = []
    private var totalFrameCount: Int = 0
    private var startTimestamp: TimeInterval?
    private var lastTimestamp: TimeInterval?
    private var pitchDeltaSum: Double = 0
    private var headDownFrameCount: Int = 0
    private var rollMean: Double = 0
    private var rollM2: Double = 0
    private var peakSwayObserved: Double = 0
    /// 压缩时间轴（每 ~2 秒采样 1 点，上限 1800 点），用于报告底部 24 点倾角趋势。
    private var sampledPitchDeltas: [Double] = []
    private var lastPitchSampleAt: TimeInterval = -.infinity

    private var headDownStartedAt: TimeInterval?
    private var lastHeadDownAlertAt: TimeInterval = -.infinity
    private var lastFatigueAlertAt: TimeInterval = -.infinity
    private var lastFatigueEvalAt: TimeInterval = -.infinity
    private var consecutiveFatigueWindows = 0
    private var fatigueAlertsFired = 0

    private var baselineSwayStd: Double?
    private var baselineCadenceSPM: Double?
    /// 未手动校准时，开跑前 25 秒自动学习自然抬头跑姿基线（夹紧至 -18°...+12°），免去每次跑前手动校准。
    private var autoPitchBaselineDeg: Double?
    private var autoPitchSamples: [Double] = []
    private let autoPitchWarmupSeconds: TimeInterval = 25.0
    private(set) var fatigueOnsetSecond: TimeInterval?
    private(set) var alertsCount = 0

    /// 当前生效的平视基准俯仰角：已手动校准优先用校准值；未校准时用开跑前 25 秒自动学到的基线。
    var effectiveNeutralPitchDeg: Double {
        calibration.isCalibrated ? calibration.neutralPitchDeg : (autoPitchBaselineDeg ?? calibration.neutralPitchDeg)
    }

    /// 未手动校准且仍在自动学习开跑基线阶段。
    var isLearningAutoPitchBaseline: Bool {
        !calibration.isCalibrated && autoPitchBaselineDeg == nil
    }

    /// 步频估计：竖直加速度序列 + 8s 自相关（60–240 SPM）。
    private var verticalSeries: [(t: TimeInterval, v: Double)] = []
    private var emaCadenceSPM: Double = 0
    private var lastCadenceEstimateAt: TimeInterval = -.infinity
    private var referencePedometerSPM: Double?

    init(
        calibration: AirPodsCalibrationProfile = AirPodsCalibrationProfile(),
        baselineWindowSeconds: TimeInterval = 180,
        headDownThresholdDeg: Double = -16,
        headDownSustainSeconds: TimeInterval = 6,
        alertCooldownSeconds: TimeInterval = 75,
        // 疲劳提醒的最早触发时间：基线本身要 180 秒才锁定，留 60 秒余量让基线先稳定下来。
        allowFatigueAfterSeconds: TimeInterval = 240,
        maxFatigueAlertsPerRun: Int = 2,
        headDownEnabled: Bool = true,
        fatigueEnabled: Bool = true
    ) {
        self.calibration = calibration
        self.baselineWindowSeconds = baselineWindowSeconds
        self.headDownEnterDeg = headDownThresholdDeg
        self.headDownExitDeg = headDownThresholdDeg + 6
        self.headDownSustainSeconds = headDownSustainSeconds
        self.alertCooldownSeconds = alertCooldownSeconds
        self.allowFatigueAfterSeconds = allowFatigueAfterSeconds
        self.maxFatigueAlertsPerRun = maxFatigueAlertsPerRun
        self.headDownEnabled = headDownEnabled
        self.fatigueEnabled = fatigueEnabled
    }

    /// 户外场景可用手机计步器步频做八度修正（c / 2c / c/2）。
    func updatePedometerReference(_ spm: Int?) {
        guard let spm, spm >= 60, spm <= 240 else { return }
        referencePedometerSPM = Double(spm)
    }

    func process(_ frame: HeadPostureFrame) -> RunningPostureAlert? {
        if startTimestamp == nil { startTimestamp = frame.t }
        lastTimestamp = frame.t
        totalFrameCount += 1

        // 维护有界滚动窗（最近 20 秒，最多 ~1000 帧）
        frames.append(frame)
        let windowCutoff = frame.t - 20.0
        if frames.count > 40, let firstKeep = frames.firstIndex(where: { $0.t >= windowCutoff }), firstKeep > 0 {
            frames.removeFirst(firstKeep)
        }
        if frames.count > 1200 {
            frames.removeFirst(frames.count - 1200)
        }

        let t0 = startTimestamp ?? frame.t
        let elapsed = frame.t - t0

        // 未手动校准时，用开跑前 25 秒的头部俯仰角截尾中位数自动锁定个人自然跑姿基线，避免一上来就误报低头。
        if !calibration.isCalibrated && autoPitchBaselineDeg == nil {
            autoPitchSamples.append(frame.pitchDeg)
            if autoPitchSamples.count > 1500 {
                autoPitchSamples = stride(from: 0, to: autoPitchSamples.count, by: 2).map { autoPitchSamples[$0] }
            }
            if elapsed >= autoPitchWarmupSeconds && autoPitchSamples.count >= 20 {
                let sorted = autoPitchSamples.sorted()
                let lo = sorted.count / 4
                let hi = max(lo + 1, sorted.count - sorted.count / 4)
                let trimmedMean = sorted[lo..<hi].reduce(0, +) / Double(hi - lo)
                autoPitchBaselineDeg = max(-18.0, min(12.0, trimmedMean))
                autoPitchSamples.removeAll()
            }
        }

        // O(1) 增量统计（Welford 方差 + 均值 + 低头占比 + 压缩趋势点）
        let pitchDelta = frame.pitchDeg - effectiveNeutralPitchDeg
        pitchDeltaSum += pitchDelta
        if !isLearningAutoPitchBaseline, pitchDelta <= headDownEnterDeg { headDownFrameCount += 1 }
        let dRoll = frame.rollDeg - rollMean
        rollMean += dRoll / Double(totalFrameCount)
        rollM2 += dRoll * (frame.rollDeg - rollMean)
        if frame.t - lastPitchSampleAt >= 2.0 || sampledPitchDeltas.isEmpty {
            lastPitchSampleAt = frame.t
            sampledPitchDeltas.append(pitchDelta)
            if sampledPitchDeltas.count > 1800 {
                // 每 2 点折半压缩，始终 O(1) 内存
                var folded: [Double] = []
                folded.reserveCapacity(900)
                for i in stride(from: 0, to: sampledPitchDeltas.count - 1, by: 2) {
                    folded.append((sampledPitchDeltas[i] + sampledPitchDeltas[i + 1]) * 0.5)
                }
                sampledPitchDeltas = folded
            }
        }

        ingestCadenceSample(frame)

        // 低头：进入 / 退出迟滞，避免边界抖动重复计时；未校准自动基线学习期及关闭低头提醒时不误报。
        if headDownEnabled && !isLearningAutoPitchBaseline {
            if pitchDelta <= headDownEnterDeg {
                if headDownStartedAt == nil { headDownStartedAt = frame.t }
                if let downAt = headDownStartedAt,
                   frame.t - downAt >= headDownSustainSeconds,
                   frame.t - lastHeadDownAlertAt >= alertCooldownSeconds {
                    lastHeadDownAlertAt = frame.t
                    headDownStartedAt = frame.t
                    alertsCount += 1
                    return .headDown(pitchDeltaDeg: pitchDelta)
                }
            } else if pitchDelta >= headDownExitDeg {
                headDownStartedAt = nil
            }
        } else {
            headDownStartedAt = nil
        }

        // 基线：优先取第 2–5 分钟（避开热身），否则回退到 baselineWindowSeconds
        let hasWarmupToAvoid = baselineWindowSeconds >= 120
        let baselineReadyAt = hasWarmupToAvoid ? max(baselineWindowSeconds, 120) : baselineWindowSeconds
        if baselineSwayStd == nil {
            if !hasWarmupToAvoid || (elapsed >= 120 && elapsed <= 300) {
                baselineBuffer.append(frame)
                if baselineBuffer.count > 1500 {
                    // 等距稀疏保留基线样本，控制内存
                    baselineBuffer = stride(from: 0, to: baselineBuffer.count, by: 2).map { baselineBuffer[$0] }
                }
            }
            if elapsed >= baselineReadyAt && totalFrameCount >= 20 {
                let slice = baselineBuffer.count >= 12 ? baselineBuffer : frames
                baselineSwayStd = max(0.8, rollSpread(of: slice))
                baselineCadenceSPM = emaCadenceSPM > 40 ? emaCadenceSPM : nil
                baselineBuffer.removeAll()
            }
        }

        // 疲劳判定：按 10 秒非重叠窗口采样（修复旧实现 50Hz 下 2 帧 = 40ms 即误报的 Bug）
        let fatigueWindowInterval: TimeInterval = 10.0
        if let baseSway = baselineSwayStd,
           frame.t - lastFatigueEvalAt >= fatigueWindowInterval {
            lastFatigueEvalAt = frame.t
            let recentSway = rollSpread(of: frames)
            peakSwayObserved = max(peakSwayObserved, recentSway)

            if fatigueEnabled,
               elapsed >= allowFatigueAfterSeconds,
               fatigueAlertsFired < maxFatigueAlertsPerRun,
               frame.t - lastFatigueAlertAt >= alertCooldownSeconds {
                let swayRatio = recentSway / max(0.8, baseSway)
                let recentCadence = emaCadenceSPM
                let cadenceDrop: Double = {
                    guard let baseCadence = baselineCadenceSPM, baseCadence > 60, recentCadence > 40 else { return 0 }
                    return max(0, (baseCadence - recentCadence) / baseCadence)
                }()

                let triggered = swayRatio >= 1.38 || cadenceDrop >= 0.085
                if triggered {
                    consecutiveFatigueWindows += 1
                } else {
                    consecutiveFatigueWindows = 0
                }

                if consecutiveFatigueWindows >= 2 {
                    consecutiveFatigueWindows = 0
                    lastFatigueAlertAt = frame.t
                    fatigueAlertsFired += 1
                    if fatigueOnsetSecond == nil { fatigueOnsetSecond = elapsed }
                    alertsCount += 1
                    return .fatigueDrift(swayRatio: swayRatio, cadenceDropRatio: cadenceDrop)
                }
            }
        }

        return nil
    }

    /// O(1) 实时指标读取（供跑步页 2Hz 刷新，不再每 0.5 秒扫描全量帧构建完整报告）。
    func liveMetrics() -> (stabilityScore: Int, averageCadenceSPM: Int) {
        guard totalFrameCount > 0 else { return (100, 0) }
        let downRatio = Double(headDownFrameCount) / Double(totalFrameCount)
        let allSway = sqrt(max(0, rollM2 / Double(totalFrameCount)))
        let scoreRaw = 100.0 - downRatio * 42.0 - max(0, allSway - 3.0) * 3.5 - Double(alertsCount) * 4.0
        let score = max(35, min(100, Int(scoreRaw.rounded())))
        return (score, Int(emaCadenceSPM.rounded()))
    }

    private func ingestCadenceSample(_ frame: HeadPostureFrame) {
        verticalSeries.append((frame.t, frame.verticalAccelG))
        let cutoff = frame.t - 10
        if let firstKeep = verticalSeries.firstIndex(where: { $0.t >= cutoff }) {
            if firstKeep > 0 { verticalSeries.removeFirst(firstKeep) }
        }
        guard frame.t - lastCadenceEstimateAt >= 2.0, verticalSeries.count >= 40 else { return }
        lastCadenceEstimateAt = frame.t
        if let estimated = estimateCadenceSPM(from: verticalSeries) {
            var value = estimated
            if let ref = referencePedometerSPM, ref > 0 {
                let candidates = [value, value * 2, value / 2].filter { $0 >= 60 && $0 <= 240 }
                if let best = candidates.min(by: { abs($0 - ref) < abs($1 - ref) }) {
                    value = best
                }
            }
            emaCadenceSPM = emaCadenceSPM > 0 ? (emaCadenceSPM * 0.7 + value * 0.3) : value
        }
    }

    /// 8s 窗自相关估步频；归一化峰 < 0.3 视为无效。
    func estimateCadenceSPM(from series: [(t: TimeInterval, v: Double)]) -> Double? {
        guard series.count >= 40 else { return nil }
        let duration = series.last!.t - series.first!.t
        guard duration >= 4 else { return nil }
        let rate = Double(series.count - 1) / max(0.001, duration)
        guard rate >= 8 else { return nil }

        // 双通零相位平滑（近似 1–4Hz 带通前低通去高频冲击毛刺）
        let radius = max(1, Int(rate * 0.05))
        let smoothed = BojiRepCounter.doublePassMovingAverage(series.map(\.v), radius: radius)

        let mean = smoothed.reduce(0, +) / Double(smoothed.count)
        let centered = smoothed.map { $0 - mean }
        let energy = centered.reduce(0.0) { $0 + $1 * $1 }
        guard energy > 1e-6 else { return nil }

        let minLag = max(1, Int((rate * 0.25).rounded())) // 240 SPM
        let maxLag = min(centered.count / 2, Int((rate * 1.0).rounded())) // 60 SPM
        guard minLag < maxLag else { return nil }

        var bestCorr = 0.0
        var bestLag = minLag
        for lag in minLag...maxLag {
            var num = 0.0
            var denomA = 0.0
            var denomB = 0.0
            for i in 0..<(centered.count - lag) {
                let a = centered[i]
                let b = centered[i + lag]
                num += a * b
                denomA += a * a
                denomB += b * b
            }
            let denom = sqrt(denomA * denomB)
            guard denom > 1e-6 else { continue }
            let corr = num / denom
            if corr > bestCorr {
                bestCorr = corr
                bestLag = lag
            }
        }
        guard bestCorr >= 0.3 else { return nil }

        // 抛物线插值亚采样峰位
        var refinedLag = Double(bestLag)
        if bestLag > minLag, bestLag < maxLag {
            func corrAt(_ lag: Int) -> Double {
                var num = 0.0
                var denomA = 0.0
                var denomB = 0.0
                for i in 0..<(centered.count - lag) {
                    let a = centered[i]
                    let b = centered[i + lag]
                    num += a * b
                    denomA += a * a
                    denomB += b * b
                }
                let denom = sqrt(denomA * denomB)
                return denom > 1e-6 ? num / denom : 0
            }
            let y0 = corrAt(bestLag - 1)
            let y1 = bestCorr
            let y2 = corrAt(bestLag + 1)
            let denom = (y0 - 2 * y1 + y2)
            if abs(denom) > 1e-9 {
                refinedLag = Double(bestLag) + 0.5 * (y0 - y2) / denom
            }
        }

        let period = refinedLag / rate
        guard period > 0.24, period < 1.05 else { return nil }
        let spm = 60.0 / period
        return min(240, max(60, spm))
    }

    func finalizeReport(exerciseName: String, endedAt: Date = Date()) -> AirPodsRunPostureReport {
        guard totalFrameCount > 0, let firstT = startTimestamp, let lastT = lastTimestamp else {
            return AirPodsRunPostureReport(
                recordedAt: endedAt,
                exerciseName: exerciseName,
                durationSeconds: 0,
                stabilityScore: 100,
                averagePitchDeltaDeg: 0,
                headDownRatio: 0,
                averageCadenceSPM: 0,
                fatigueOnsetMinute: nil,
                swayBaselineDeg: 0,
                swayPeakDeg: 0,
                alertsTriggered: 0,
                pitchSamples: []
            )
        }

        let durationSec = max(1, Int((lastT - firstT).rounded()))
        let avgDelta = pitchDeltaSum / Double(totalFrameCount)
        let downRatio = Double(headDownFrameCount) / Double(totalFrameCount)

        let allSway = sqrt(max(0, rollM2 / Double(totalFrameCount)))
        let baseSway = baselineSwayStd ?? allSway
        let peakSway = max(peakSwayObserved, rollSpread(of: frames), allSway)
        let avgCadence = Int(emaCadenceSPM.rounded())

        let scoreRaw = 100.0 - downRatio * 42.0 - max(0, allSway - 3.0) * 3.5 - Double(alertsCount) * 4.0
        let score = max(35, min(100, Int(scoreRaw.rounded())))

        return AirPodsRunPostureReport(
            recordedAt: endedAt,
            exerciseName: exerciseName,
            durationSeconds: durationSec,
            stabilityScore: score,
            averagePitchDeltaDeg: (avgDelta * 10).rounded() / 10,
            headDownRatio: (downRatio * 1000).rounded() / 1000,
            averageCadenceSPM: avgCadence,
            fatigueOnsetMinute: fatigueOnsetSecond.map { max(1, Int(($0 / 60.0).rounded())) },
            swayBaselineDeg: (baseSway * 10).rounded() / 10,
            swayPeakDeg: (peakSway * 10).rounded() / 10,
            alertsTriggered: alertsCount,
            pitchSamples: downsample(sampledPitchDeltas, maxCount: 24)
        )
    }

    private func rollSpread(of slice: [HeadPostureFrame]) -> Double {
        guard !slice.isEmpty else { return 0 }
        let meanRoll = slice.map(\.rollDeg).reduce(0, +) / Double(slice.count)
        let variance = slice.map { pow($0.rollDeg - meanRoll, 2) }.reduce(0, +) / Double(slice.count)
        return sqrt(variance)
    }

    private func stridePeakSway(frames: [HeadPostureFrame]) -> Double {
        guard frames.count >= 10 else { return rollSpread(of: frames) }
        let chunkSize = max(10, frames.count / 6)
        var peak = 0.0
        var i = 0
        while i < frames.count {
            let end = min(frames.count, i + chunkSize)
            peak = max(peak, rollSpread(of: Array(frames[i..<end])))
            i += chunkSize
        }
        return peak
    }

    private func downsample(_ values: [Double], maxCount: Int) -> [Double] {
        guard values.count > maxCount, maxCount > 1 else {
            return values.map { ($0 * 10).rounded() / 10 }
        }
        let step = Double(values.count - 1) / Double(maxCount - 1)
        return (0..<maxCount).map { idx in
            let v = values[Int((Double(idx) * step).rounded())]
            return (v * 10).rounded() / 10
        }
    }
}

// MARK: - AirPods 8 秒限时点头/摇头确认门控

enum HeadGestureDecision: Equatable, Sendable {
    case none
    case nodConfirm
    case shakeReject
}

/// 点头/摇头识别门控（限时窗口，默认 10 秒）。
///
/// 针对自然点头手感和「低头看表误触」深度调优，五条同时满足才判定：
/// 1. **真实低头下压幅度**：点头必须包含相对动作前基准的向下俯仰 ≥ 13.5°（总摆幅 ≥ 14°），
///    自然轻点即可通过，同时彻底避开日常 ±12° 轻微晃动；摇头峰峰值 ≥ 24°；
/// 2. **干脆的角速度特征**：点头峰值角速度 ≥ 42°/s（摇头 ≥ 55°/s），屏蔽慢速抬头/仰头漂移；
/// 3. **回摆**：动作末尾必须回到峰值的 45% 以内，持续低头看手机/看表不触发；
/// 4. **防看表驻留守卫**：低头停留在底部超过 0.85 秒后再抬头（看表/看手机动作）直接拒识；
/// 5. **防抽动 & 主导轴**：极值回正耗时 ≥ 0.14 秒且至少 6 帧，俯仰/偏航互为主导 ≥ 1.35 倍。
///
/// 判出结果后仅进入 0.8 秒冷却，不永久关闭窗口，便于自检测试连续体验。
struct HeadGestureConfirmationGate: Sendable {
    /// 点头最小向下压幅与总摆幅（自然点头约 14°~24°，避开日常 ±12° 晃动）
    static let nodDownDipMinDeg: Double = 13.5
    static let nodExcursionDeg: Double = 14.0
    static let nodSingleSidedMinDeg: Double = 13.5
    /// 摇头最小峰峰值（度）
    static let shakeExcursionDeg: Double = 24.0
    /// 回摆判定：末端偏移必须 ≤ 峰值 × 该比例
    static let returnRatio: Double = 0.45
    /// 一次摆动的最短回正时间（挡住 24ms 级瞬时抽动，同时允许干脆的自然点头）
    static let minSwingSeconds: TimeInterval = 0.14
    /// 判定所需最少帧数
    static let minSamples = 6
    /// 俯仰/偏航互为主导的最低倍数
    static let dominanceRatio: Double = 1.35
    /// 真实点头 / 摇头最低峰值角速度（度/秒）
    static let minNodSpeedDegPerSec: Double = 42.0
    static let minShakeSpeedDegPerSec: Double = 55.0
    /// 底部最大驻留时长（秒）：低头看表停顿 > 0.85s 再抬头不会误判为点头
    static let maxNodDwellSeconds: TimeInterval = 0.85
    static let maxShakeDwellSeconds: TimeInterval = 0.95
    /// 判定后的冷却时间
    static let cooldownSeconds: TimeInterval = 0.8
    /// 只看最近多少秒的连续摆动
    static let recentWindowSeconds: TimeInterval = 1.5

    private(set) var windowStart: Date?
    private(set) var windowDuration: TimeInterval = 10.0
    private var samples: [(t: TimeInterval, pitchDeg: Double, yawDeg: Double, pitchRateDegS: Double?, yawRateDegS: Double?)] = []
    /// 上一次判定的时刻（相对窗口起点）。只用于冷却，不再充当「已结束」标记。
    private var lastDecisionAt: TimeInterval = -1_000_000

    var isOpen: Bool { isOpen(at: Date()) }

    func isOpen(at now: Date) -> Bool {
        guard let start = windowStart else { return false }
        let elapsed = now.timeIntervalSince(start)
        return elapsed >= 0 && elapsed <= windowDuration
    }

    func remainingSeconds(at now: Date) -> Int {
        guard let start = windowStart else { return 0 }
        return max(0, Int(ceil(windowDuration - now.timeIntervalSince(start))))
    }

    mutating func open(at now: Date = Date(), duration: TimeInterval = 10.0) {
        windowStart = now
        windowDuration = max(2.0, duration)
        samples.removeAll()
        lastDecisionAt = -1_000_000
    }

    mutating func close() {
        windowStart = nil
        samples.removeAll()
    }

    mutating func ingest(
        pitchDeg: Double,
        yawDeg: Double,
        pitchRateRadS: Double? = nil,
        yawRateRadS: Double? = nil,
        at now: Date = Date()
    ) -> HeadGestureDecision {
        guard isOpen(at: now) else { return .none }
        let elapsed = now.timeIntervalSince(windowStart ?? now)

        let pRateDegS = pitchRateRadS.map { abs($0) * 180.0 / .pi }
        let yRateDegS = yawRateRadS.map { abs($0) * 180.0 / .pi }
        samples.append((elapsed, pitchDeg, yawDeg, pRateDegS, yRateDegS))
        trimSamples()

        // 冷却期内只收样本不判定：一次判定不会连响两次，也不会让测试提前结束
        guard elapsed - lastDecisionAt >= Self.cooldownSeconds else { return .none }

        // 只看最近 1.5 秒内的连续摆动，避免慢速转头误触
        let recent = samples.filter { elapsed - $0.t <= Self.recentWindowSeconds }
        guard recent.count >= Self.minSamples else { return .none }

        let times = recent.map(\.t)
        let pitchSwing = swing(
            recent.map(\.pitchDeg),
            times: times,
            ratesDegS: recent.map(\.pitchRateDegS),
            unwrapAngles: false
        )
        // 偏航角存在 ±180° 跳变边界，必须连续展开后再计算摆幅，避免面向临界角时误判摇头或屏蔽点头。
        let yawSwing = swing(
            recent.map(\.yawDeg),
            times: times,
            ratesDegS: recent.map(\.yawRateDegS),
            unwrapAngles: true
        )

        if pitchSwing.downDip >= Self.nodDownDipMinDeg,
           pitchSwing.peak >= Self.nodExcursionDeg,
           pitchSwing.peak >= yawSwing.peak * Self.dominanceRatio,
           pitchSwing.returned,
           pitchSwing.duration >= Self.minSwingSeconds,
           pitchSwing.maxSpeedDegPerSec >= Self.minNodSpeedDegPerSec,
           pitchSwing.dwellSeconds <= Self.maxNodDwellSeconds {
            lastDecisionAt = elapsed
            samples.removeAll()
            return .nodConfirm
        }

        if yawSwing.peak >= Self.shakeExcursionDeg,
           yawSwing.peak >= pitchSwing.peak * Self.dominanceRatio,
           yawSwing.returned,
           yawSwing.duration >= Self.minSwingSeconds,
           yawSwing.maxSpeedDegPerSec >= Self.minShakeSpeedDegPerSec,
           yawSwing.dwellSeconds <= Self.maxShakeDwellSeconds {
            lastDecisionAt = elapsed
            samples.removeAll()
            return .shakeReject
        }

        return .none
    }

    // MARK: 内部

    private mutating func trimSamples() {
        if samples.count > 600 {
            samples.removeFirst(samples.count - 600)
        }
    }

    private struct Swing {
        var peak: Double = 0
        var downDip: Double = 0
        var maxSingleSided: Double = 0
        var returned: Bool = false
        var duration: TimeInterval = 0
        var maxSpeedDegPerSec: Double = 0
        var dwellSeconds: TimeInterval = 0
    }

    private func unwrap(_ degrees: [Double]) -> [Double] {
        guard let first = degrees.first else { return [] }
        var out = [first]
        out.reserveCapacity(degrees.count)
        for i in 1..<degrees.count {
            let diff = degrees[i] - degrees[i - 1]
            let rad = diff * .pi / 180.0
            let wrappedDiff = atan2(sin(rad), cos(rad)) * 180.0 / .pi
            out.append(out[i - 1] + wrappedDiff)
        }
        return out
    }

    /// 基准取窗口最早 3 帧的中位数（动作开始前的静止基准），结合峰值角速度与极值驻留时长区分真实点头与低头看表。
    private func swing(
        _ rawValues: [Double],
        times: [TimeInterval],
        ratesDegS: [Double?],
        unwrapAngles: Bool
    ) -> Swing {
        guard rawValues.count >= 2, rawValues.count == times.count else { return Swing() }
        let values = unwrapAngles ? unwrap(rawValues) : rawValues
        let base = median(Array(values.prefix(min(3, values.count))))
        let deviations = values.map { $0 - base }
        let peakPos = deviations.max() ?? 0
        let peakNeg = deviations.min() ?? 0
        let peak = peakPos - peakNeg
        let downDip = max(0, -peakNeg)
        let maxSingleSided = max(abs(peakPos), abs(peakNeg))
        guard peak > 0.0001 else { return Swing() }

        let endDeviation = deviations.last ?? 0
        let returned = abs(endDeviation) <= peak * Self.returnRatio

        let extremeIsNeg = (-peakNeg >= peakPos)
        let extremeIndex: Int = {
            if extremeIsNeg {
                return deviations.firstIndex(of: peakNeg) ?? 0
            }
            return deviations.firstIndex(of: peakPos) ?? 0
        }()
        let extremeAt = times[min(extremeIndex, times.count - 1)]
        let duration = max(0, (times.last ?? extremeAt) - extremeAt)

        // 计算峰值角速度：使用 >= 25ms 跨度差分防高频抖动；若真机提供了陀螺仪角速度则综合校验。
        var finiteDiffMaxSpeed = 0.0
        for i in 1..<values.count {
            var j = i - 1
            while j > 0 && (times[i] - times[j]) < 0.025 {
                j -= 1
            }
            let dt = times[i] - times[j]
            if dt >= 0.008 {
                let speed = abs(values[i] - values[j]) / dt
                if speed > finiteDiffMaxSpeed { finiteDiffMaxSpeed = speed }
            }
        }
        let gyroRates = ratesDegS.compactMap { $0 }
        let maxSpeed: Double = {
            guard let maxGyro = gyroRates.max() else { return finiteDiffMaxSpeed }
            // maxGyro 为旋转不变的合角速度（≥ 任意轴分量），既挡住静态漂移，也 100% 不受耳机耳道倾角影响
            return min(finiteDiffMaxSpeed, maxGyro * 1.15)
        }()

        // 统计极值附近驻留时长（偏离超过主极值 65% 的连续跨度）：低头看表 > 0.85s 直接剔除。
        let extremeMag = extremeIsNeg ? downDip : max(0, peakPos)
        let dwellThreshold = extremeMag * 0.65
        var firstDwellIdx: Int? = nil
        var lastDwellIdx: Int? = nil
        for i in 0..<deviations.count {
            let inZone = extremeIsNeg ? (-deviations[i] >= dwellThreshold) : (deviations[i] >= dwellThreshold)
            if inZone {
                if firstDwellIdx == nil { firstDwellIdx = i }
                lastDwellIdx = i
            }
        }
        let dwellSeconds: TimeInterval = {
            guard let first = firstDwellIdx, let last = lastDwellIdx, last >= first else { return 0 }
            return max(0, times[last] - times[first])
        }()

        return Swing(
            peak: peak,
            downDip: downDip,
            maxSingleSided: maxSingleSided,
            returned: returned,
            duration: duration,
            maxSpeedDegPerSec: maxSpeed,
            dwellSeconds: dwellSeconds
        )
    }

    private func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        if sorted.count % 2 == 0 {
            return (sorted[mid - 1] + sorted[mid]) / 2
        }
        return sorted[mid]
    }
}

// MARK: - iPhone 视觉自重动作状态机（基于人体关节点几何角度）

struct BodyPoseJointMap: Sendable {
    var leftShoulder: CGPoint?
    var leftElbow: CGPoint?
    var leftWrist: CGPoint?
    var rightShoulder: CGPoint?
    var rightElbow: CGPoint?
    var rightWrist: CGPoint?
    var leftHip: CGPoint?
    var leftKnee: CGPoint?
    var leftAnkle: CGPoint?
    var rightHip: CGPoint?
    var rightKnee: CGPoint?
    var rightAnkle: CGPoint?

    static func angleDegrees(a: CGPoint, vertex b: CGPoint, c: CGPoint) -> Double {
        let v1 = CGVector(dx: a.x - b.x, dy: a.y - b.y)
        let v2 = CGVector(dx: c.x - b.x, dy: c.y - b.y)
        let mag1 = hypot(v1.dx, v1.dy)
        let mag2 = hypot(v2.dx, v2.dy)
        guard mag1 > 1e-4, mag2 > 1e-4 else { return 180 }
        let dot = max(-1.0, min(1.0, (v1.dx * v2.dx + v1.dy * v2.dy) / (mag1 * mag2)))
        return acos(dot) * 180.0 / .pi
    }
}

struct BodyPoseStepOutput: Equatable, Sendable {
    var reps: Int
    var holdSeconds: TimeInterval
    var alignmentOK: Bool
    var phaseLabel: String
    var cue: String?
}

final class BodyPoseRepStateMachine {
    let kind: BojiBodyPoseExerciseKind
    private(set) var reps = 0
    private(set) var holdSeconds: TimeInterval = 0
    private var inBottomPhase = false
    private var lastFrameTime: TimeInterval?

    init(kind: BojiBodyPoseExerciseKind) {
        self.kind = kind
    }

    func reset() {
        reps = 0
        holdSeconds = 0
        inBottomPhase = false
        lastFrameTime = nil
    }

    func process(joints: BodyPoseJointMap, timestamp: TimeInterval) -> BodyPoseStepOutput {
        let dt = lastFrameTime.map { max(0, min(0.5, timestamp - $0)) } ?? 0
        lastFrameTime = timestamp

        switch kind {
        case .squat:
            guard let angle = kneeAngle(from: joints) else {
                return BodyPoseStepOutput(reps: reps, holdSeconds: 0, alignmentOK: false, phaseLabel: "请全身入镜（侧面更准）", cue: nil)
            }
            var cue: String? = nil
            if angle < 105 {
                if !inBottomPhase { inBottomPhase = true; cue = "下蹲到位" }
            } else if angle > 152 && inBottomPhase {
                inBottomPhase = false
                reps += 1
                cue = "第 \(reps) 次"
            }
            return BodyPoseStepOutput(
                reps: reps,
                holdSeconds: 0,
                alignmentOK: true,
                phaseLabel: inBottomPhase ? "蹲底发力中（膝角 \(Int(angle))°）" : "准备站起（膝角 \(Int(angle))°）",
                cue: cue
            )

        case .pushup:
            guard let angle = elbowAngle(from: joints) else {
                return BodyPoseStepOutput(reps: reps, holdSeconds: 0, alignmentOK: false, phaseLabel: "请让肩肘腕完整入镜", cue: nil)
            }
            var cue: String? = nil
            if angle < 98 {
                if !inBottomPhase { inBottomPhase = true; cue = "下放最低点" }
            } else if angle > 152 && inBottomPhase {
                inBottomPhase = false
                reps += 1
                cue = "完成第 \(reps) 次"
            }
            return BodyPoseStepOutput(
                reps: reps,
                holdSeconds: 0,
                alignmentOK: true,
                phaseLabel: inBottomPhase ? "贴近地面（肘角 \(Int(angle))°）" : "顶峰支撑（肘角 \(Int(angle))°）",
                cue: cue
            )

        case .jumpingJack:
            guard let ls = joints.leftShoulder, let lw = joints.leftWrist,
                  let rs = joints.rightShoulder, let rw = joints.rightWrist else {
                return BodyPoseStepOutput(reps: reps, holdSeconds: 0, alignmentOK: false, phaseLabel: "请全身站在取景框内", cue: nil)
            }
            // Vision 归一化坐标原点在左下，y 越大越高
            let handsUp = lw.y > ls.y + 0.05 && rw.y > rs.y + 0.05
            let handsDown = lw.y < ls.y - 0.06 && rw.y < rs.y - 0.06
            var cue: String? = nil
            if handsUp {
                inBottomPhase = true
            } else if handsDown && inBottomPhase {
                inBottomPhase = false
                reps += 1
                cue = "\(reps) 次"
            }
            return BodyPoseStepOutput(
                reps: reps,
                holdSeconds: 0,
                alignmentOK: true,
                phaseLabel: inBottomPhase ? "双臂上举打开" : "落地合拢",
                cue: cue
            )

        case .plankHold:
            guard let hipAngle = hipAlignmentAngle(from: joints) else {
                return BodyPoseStepOutput(reps: 0, holdSeconds: holdSeconds, alignmentOK: false, phaseLabel: "请侧面入镜显示肩髋踝", cue: nil)
            }
            let aligned = hipAngle >= 158
            if aligned { holdSeconds += dt }
            return BodyPoseStepOutput(
                reps: 0,
                holdSeconds: holdSeconds,
                alignmentOK: aligned,
                phaseLabel: aligned ? "躯干稳定计时中（夹角 \(Int(hipAngle))°）" : "注意别塌腰/撅臀（夹角 \(Int(hipAngle))°）",
                cue: aligned ? nil : "收紧核心保持平直"
            )
        }
    }

    private func kneeAngle(from j: BodyPoseJointMap) -> Double? {
        if let h = j.leftHip, let k = j.leftKnee, let a = j.leftAnkle {
            return BodyPoseJointMap.angleDegrees(a: h, vertex: k, c: a)
        }
        if let h = j.rightHip, let k = j.rightKnee, let a = j.rightAnkle {
            return BodyPoseJointMap.angleDegrees(a: h, vertex: k, c: a)
        }
        return nil
    }

    private func elbowAngle(from j: BodyPoseJointMap) -> Double? {
        if let s = j.leftShoulder, let e = j.leftElbow, let w = j.leftWrist {
            return BodyPoseJointMap.angleDegrees(a: s, vertex: e, c: w)
        }
        if let s = j.rightShoulder, let e = j.rightElbow, let w = j.rightWrist {
            return BodyPoseJointMap.angleDegrees(a: s, vertex: e, c: w)
        }
        return nil
    }

    private func hipAlignmentAngle(from j: BodyPoseJointMap) -> Double? {
        if let s = j.leftShoulder, let h = j.leftHip, let a = j.leftAnkle {
            return BodyPoseJointMap.angleDegrees(a: s, vertex: h, c: a)
        }
        if let s = j.rightShoulder, let h = j.rightHip, let a = j.rightAnkle {
            return BodyPoseJointMap.angleDegrees(a: s, vertex: h, c: a)
        }
        return nil
    }
}

// MARK: - Phase 2/3：Apple Watch 50Hz 计划限定周期组间自动识别器

struct WatchMotionDetectorOutput: Equatable, Sendable {
    enum Phase: String, Equatable, Sendable {
        case idle
        case activeSet
        case cooldownCheck
        case setCompleted
    }

    var phase: Phase
    var predictedFamily: BojiMotionFamily
    var periodicityConfidence: Double
    var activeDurationSeconds: TimeInterval
    var detectedReps: Int? = nil
    var repConfidence: Double? = nil
    var tempoSecondsPerRep: Double? = nil
    var liveDetectedReps: Int? = nil
    /// BOJI Q1.0：VBT 末段掉速比例、近力竭标记、节律一致性与个人模板命中标记。
    var velocityLossRatio: Double? = nil
    var isNearFailure: Bool = false
    var repConsistencyScore: Double? = nil
    var selfSimilarityScore: Double? = nil
    var usedPersonalTemplate: Bool = false
    var modelTag: String = BojiQ1ModelIdentity.shortTitle
}

final class WatchSetMotionDetector {
    let sampleRateHz: Double
    let expectedFamily: BojiMotionFamily
    let kinematicContext: BojiExerciseKinematicContext
    let minActiveSeconds: TimeInterval
    let stopStillnessSeconds: TimeInterval
    /// 计划外动作：仅用周期+能量判组，不依赖分类器 family。
    let genericFallbackEnabled: Bool

    private let classificationWindow = 100 // 2 秒 @ 50Hz
    private let shortPeriodicityWindow = 200 // 4 秒 @ 50Hz (常规 0.5~2.2s 动作 2.5~3.5 秒即可锁定开组)
    private let periodicityWindow = 400     // 8 秒 @ 50Hz (全面覆盖 2~4.5s 慢速离心动作)
    /// 「此刻还在动吗」的判定窗口。用短窗是因为 1.5s 的能量窗太钝：
    /// 停下来之后还要再等 1.5s 才判没劲，会把弹卡推迟好几秒。
    private let motionWindowSeconds: TimeInterval = 0.5
    private var ringBuffer: [BojiSenseMotionSample] = []
    /// 首次检测到真实发力动作的时刻（早于 8 秒周期窗过阈值，防止漏掉前 1~3 次动作）。
    private var motionStartAt: TimeInterval?
    private var activeStartAt: TimeInterval?
    private var cooldownStartAt: TimeInterval?
    private var lastLiveReps: Int = 0
    /// 最近完成一组的真实做组波形（不含停稳后的静止尾段，供旧版事件飞轮采集）。
    private var lastCompletedSetSamples: [BojiSenseMotionSample] = []
    /// BOJI Q2.0：最近完成一组的完整无损 50Hz 波形（不降采样，最长 90 秒 = 4500 帧）。
    private var lastCompletedSetLosslessSamples: [BojiSenseMotionSample] = []
    /// BOJI Q2.0：由 Apple Watch 硬件 CMMotionActivityManager 实时注入的步行/跑步屏蔽开关。
    var externalWalkingBlocked: Bool = false
    private var lastWalkingBlockedAt: TimeInterval = -.infinity
    private(set) var phase: WatchMotionDetectorOutput.Phase = .idle
    private var classifier: BojiMotionFamilyClassifier
    private let repCounter: BojiRepCounter
    private let personalTemplate: BojiQ1PersonalTemplate?
    /// BUILD188 #10 + BOJI Q1.0 v2：8 类多分类 TinyHAR 端侧模型 + 物理抗干扰门控。
    private let segmenter: BojiSetSegmenter
    private var lastSegmentProbability: Double?
    private var lastAssessment: BojiQ2ActivityAssessment?
    private var lastPhysicalStrokeOK: Bool = false

    // 降低手表功耗：每 25 样本 (0.5 秒) 执行一次 CoreML 分类推理
    private var sampleCounter: Int = 0
    private var cachedClassification: BojiMotionClassificationResult? = nil
    private var lastPeriodicScore: Double = 0.0
    /// 上一帧的时间戳，用来按帧累计「确实在动」的时间。
    private var lastSampleT: TimeInterval?
    /// 本组累计的运动时长（秒）。
    ///
    /// 不能用「周期窗首帧 → 停稳时刻」算一组做了多久：周期性用的是 8 秒长窗，
    /// 天然滞后最多 8 秒，等分数过阈值时动作已经做了好几秒，一组的时长会被严重低估，
    /// 短组就永远达不到 `minActiveSeconds`。改成逐帧累计确实在动的时间。
    private var activeMotionSeconds: TimeInterval = 0
    /// 最近一次「确实在动」的时刻，用来算停稳了多久。
    private var lastMotionAt: TimeInterval?

    init(
        expectedFamily: BojiMotionFamily,
        sampleRateHz: Double = 50.0,
        // BUILD169：5 秒 → 3 秒。大重量 3 次左右的组常常只有 4 秒左右，原来会被当成干扰丢掉。
        minActiveSeconds: TimeInterval = 3.0,
        stopStillnessSeconds: TimeInterval = 1.8,
        genericFallbackEnabled: Bool = false,
        classifier: BojiMotionFamilyClassifier = BojiMotionFamilyClassifier(),
        repCounterParameters: BojiRepCounterParameters = .standard,
        segmenter: BojiSetSegmenter? = nil,
        personalTemplate: BojiQ1PersonalTemplate? = nil,
        kinematicContext: BojiExerciseKinematicContext? = nil
    ) {
        let resolvedContext = kinematicContext ?? BojiExerciseKinematicContext.infer(
            exerciseName: "",
            muscle: "",
            targetWeightKg: 0,
            targetReps: 0,
            expectedFamily: expectedFamily
        )
        self.expectedFamily = expectedFamily
        self.kinematicContext = resolvedContext
        self.sampleRateHz = sampleRateHz
        self.minActiveSeconds = minActiveSeconds
        self.stopStillnessSeconds = stopStillnessSeconds
        self.genericFallbackEnabled = genericFallbackEnabled
        self.classifier = classifier
        self.personalTemplate = personalTemplate
        self.repCounter = BojiRepCounter(
            parameters: repCounterParameters,
            personalTemplate: personalTemplate,
            kinematicContext: resolvedContext
        )
        self.segmenter = segmenter ?? BojiSetSegmenter()
    }

    /// BUILD169：按本组节奏自适应的「停稳多久算结束」。慢节奏、顶端停顿久的动作不再被切成两组。
    private var adaptiveStillnessSeconds: TimeInterval?

    func reset() {
        adaptiveStillnessSeconds = nil
        ringBuffer.removeAll()
        motionStartAt = nil
        activeStartAt = nil
        cooldownStartAt = nil
        lastLiveReps = 0
        lastCompletedSetSamples.removeAll()
        lastCompletedSetLosslessSamples.removeAll()
        lastWalkingBlockedAt = -.infinity
        phase = .idle
        sampleCounter = 0
        cachedClassification = nil
        lastPeriodicScore = 0
        lastSegmentProbability = nil
        lastAssessment = nil
        lastPhysicalStrokeOK = false
        lastSampleT = nil
        activeMotionSeconds = 0
        lastMotionAt = nil
    }

    /// 输入单帧 50Hz 传感器样本，仅当完成一组并停稳进入休息时发出 `.setCompleted` 并携带真实计次。
    func ingest(_ sample: BojiSenseMotionSample) -> WatchMotionDetectorOutput {
        ringBuffer.append(sample)
        // 保留最长 120 秒 (6000 帧) 以便长组/慢离心动作也能完整回溯整组波形
        let maxBufferCount = Int(sampleRateHz * 120)
        if ringBuffer.count > maxBufferCount {
            ringBuffer.removeFirst(ringBuffer.count - maxBufferCount)
        }

        // 满 0.5s (25 帧) 即开始追踪真实发力起势与时长，避免刚结束休息重置检测器时丢掉前 1.5 秒的第 1 次动作。
        let dt = lastSampleT.map { max(0, sample.t - $0) } ?? 0
        lastSampleT = sample.t
        let warmupMotionNow = ringBuffer.count >= 25 && isRecentEnergyActive(seconds: motionWindowSeconds)

        guard ringBuffer.count >= classificationWindow else {
            if warmupMotionNow {
                if motionStartAt == nil {
                    motionStartAt = max(ringBuffer.first?.t ?? sample.t, sample.t - motionWindowSeconds)
                }
                activeMotionSeconds += dt
                lastMotionAt = sample.t
            }
            return WatchMotionDetectorOutput(
                phase: phase,
                predictedFamily: expectedFamily,
                periodicityConfidence: 0,
                activeDurationSeconds: activeMotionSeconds
            )
        }

        sampleCounter += 1
        // 每 0.5s (25 样本) 评估一次 8 类 TinyHAR 推理、物理行程校验与双窗有符号自相关
        if sampleCounter % 25 == 0 || cachedClassification == nil {
            let classWindow = Array(ringBuffer.suffix(classificationWindow))
            cachedClassification = classifier.classify(
                samples: classWindow,
                expectedFamily: expectedFamily,
                personalTemplate: personalTemplate
            )

            let longWindow = Array(ringBuffer.suffix(min(ringBuffer.count, periodicityWindow)))
            var bestScore = computePeriodicityScore(longWindow)
            if ringBuffer.count >= 120 {
                let shortWindow = Array(ringBuffer.suffix(min(ringBuffer.count, shortPeriodicityWindow)))
                bestScore = max(bestScore, computePeriodicityScore(shortWindow))
                lastPhysicalStrokeOK = repCounter.hasMeaningfulPhysicalStroke(samples: shortWindow, sampleRateHz: sampleRateHz)
            } else {
                lastPhysicalStrokeOK = repCounter.hasMeaningfulPhysicalStroke(samples: classWindow, sampleRateHz: sampleRateHz)
            }
            lastPeriodicScore = bestScore
            let assessment = segmenter.q2ActivityAssessment(
                classWindow,
                context: kinematicContext,
                personalTemplate: personalTemplate
            )
            lastAssessment = assessment
            lastSegmentProbability = assessment?.activeProbability
        }

        let classification = cachedClassification ?? BojiMotionClassificationResult(family: expectedFamily, confidence: 0.5, usedCoreML: false)
        let periodicScore = lastPeriodicScore
        let recentEnergyActive = isRecentEnergyActive(seconds: 1.5)
        /// 此刻还在动吗（0.5s 短窗）：仅在神经网络确认动作匹配且未被物理否决时辅助保持活跃。
        let segmentP = lastSegmentProbability
        let strongNeuralHold = (lastAssessment?.usedNeuralModel == true
            && (lastAssessment?.activeProbability ?? 0) >= 0.80
            && lastAssessment?.isArchetypeCompatible == true
            && lastAssessment?.isHardVetoed != true)
        let motionNow = warmupMotionNow || strongNeuralHold

        // 按帧累计运动时长：一组做了多久 = 累计「确实在动」的时间。
        if motionNow {
            if motionStartAt == nil {
                motionStartAt = max(ringBuffer.first?.t ?? sample.t, sample.t - motionWindowSeconds)
            }
            activeMotionSeconds += dt
            lastMotionAt = sample.t
        }

        let familyActive: Bool = {
            if expectedFamily != .nonExerciseRest, periodicScore >= 0.42 { return true }
            if classification.family != .nonExerciseRest { return true }
            return genericFallbackEnabled && periodicScore >= 0.44 && recentEnergyActive
        }()

        // 硬件步态防误报：若 Apple Watch CMMotionActivity 刚检测到走路，记录冷却时间戳（2.5 秒内禁止开组与落组）
        if externalWalkingBlocked {
            lastWalkingBlockedAt = sample.t
        }
        let walkingVetoActive = externalWalkingBlocked || (sample.t - lastWalkingBlockedAt) <= 2.5

        // BOJI Q2.0 严格交叉验证开组门控（硬件非走路 AND 物理行程底线 AND 神经网络验证 AND 周期性）：
        // 1. 正在健身房走路、手腕未走出当前动作所需的真实物理角度或空间位移、或触发看表/敲击硬否决 → 直接拦截；
        // 2. 神经网络判静息（< 0.30）或动作类型不符 → 严格拦截（不再允许走路高周期绕过）；
        // 3. 物理行程达标 + 神经网络确认在做组 + 周期达标共同通过才进入 activeSet。
        let candidateStart: Bool = {
            guard !walkingVetoActive, lastPhysicalStrokeOK, recentEnergyActive else { return false }
            if lastAssessment?.isHardVetoed == true { return false }
            if let assessment = lastAssessment, assessment.usedNeuralModel {
                if assessment.activeProbability < 0.30 { return false }
                if kinematicContext.archetype != .genericLinear,
                   !assessment.isArchetypeCompatible,
                   assessment.compatibleClassMass < 0.18 {
                    return false
                }
                return (periodicScore >= 0.48 && assessment.activeProbability >= 0.44)
                    || (assessment.activeProbability >= 0.72 && assessment.isArchetypeCompatible && periodicScore >= 0.34)
                    || (periodicScore >= 0.66 && assessment.activeProbability >= 0.36 && assessment.isArchetypeCompatible)
            }
            if let segmentP, segmentP < 0.30 { return false }
            return familyActive && periodicScore >= 0.46 && recentEnergyActive
        }()

        switch phase {
        case .idle, .setCompleted:
            if candidateStart {
                phase = .activeSet
                if activeStartAt == nil { activeStartAt = motionStartAt ?? sample.t }
                cooldownStartAt = nil
            } else {
                phase = .idle
                if let lastMotion = lastMotionAt, sample.t - lastMotion >= stopStillnessSeconds {
                    activeMotionSeconds = 0
                    lastMotionAt = nil
                    motionStartAt = nil
                    activeStartAt = nil
                    lastLiveReps = 0
                }
            }

        case .activeSet:
            if motionNow {
                cooldownStartAt = nil
                if sampleCounter % 30 == 0, let start = activeStartAt {
                    let partial = ringBuffer.filter { $0.t >= start }
                    let live = repCounter.countReps(samples: partial, sampleRateHz: sampleRateHz, anchorEnd: false)
                    // 满 2 次完整有效生物力学动作且置信度达标才锁定上屏，彻底移除无置信度兜底旁路
                    if live.reps >= 2 && live.confidence >= 0.48 {
                        lastLiveReps = live.reps
                    }
                }
            } else {
                phase = .cooldownCheck
                cooldownStartAt = lastMotionAt ?? sample.t
                if let start = activeStartAt {
                    let partial = ringBuffer.filter { $0.t >= start && $0.t <= (cooldownStartAt ?? sample.t) }
                    let res = repCounter.countReps(samples: partial, sampleRateHz: sampleRateHz, anchorEnd: true)
                    if res.reps >= 2 && res.confidence >= 0.48 { lastLiveReps = res.reps }
                    adaptiveStillnessSeconds = res.tempoSecondsPerRep.map { min(3.2, max(stopStillnessSeconds, $0 * 1.25)) }
                }
            }

        case .cooldownCheck:
            if candidateStart {
                phase = .activeSet
                cooldownStartAt = nil
            } else if let cStart = cooldownStartAt,
                      sample.t - cStart >= (adaptiveStillnessSeconds ?? stopStillnessSeconds),
                      !motionNow {
                let activeDur = activeMotionSeconds
                adaptiveStillnessSeconds = nil
                let sliceStart = activeStartAt ?? motionStartAt ?? cStart
                let activeSamples = activeDur >= 2.0
                    ? ringBuffer.filter { $0.t >= sliceStart && $0.t <= cStart }
                    : []
                let repResult = activeSamples.isEmpty ? BojiRepCountResult.zero : repCounter.countReps(samples: activeSamples, sampleRateHz: sampleRateHz, anchorEnd: true)
                // BOJI Q2.0 事后双闸门：走路步态谱否决 + 组内相邻周期波形自相似度校验（彻底拦下喝水/玩手机/调插销/晃手误报）
                let physicsWalking = walkingVetoActive
                    || BojiQ2AntiFalsePositiveGate.isLikelyWalkingMotion(samples: activeSamples, sampleRateHz: sampleRateHz)
                let selfSim = repResult.reps >= 2
                    ? BojiQ2AntiFalsePositiveGate.cycleSelfSimilarity(
                        samples: activeSamples,
                        repTimestamps: repResult.repTimestamps,
                        archetype: kinematicContext.archetype,
                        sampleRateHz: sampleRateHz
                    )
                    : 0.0
                let selfSimOK = selfSim >= 0.54 || (repResult.reps >= 4 && repResult.consistencyScore >= 0.72 && selfSim >= 0.46)
                let validRepCompleted = !physicsWalking && selfSimOK && repResult.reps >= 2 && repResult.confidence >= 0.52
                let sustainedValidSet = !physicsWalking && selfSimOK && activeDur >= minActiveSeconds && repResult.reps >= 2 && repResult.confidence >= 0.46
                if validRepCompleted || sustainedValidSet {
                    phase = .setCompleted
                    let predicted: BojiMotionFamily = {
                        if classification.family != .nonExerciseRest { return classification.family }
                        return genericFallbackEnabled ? expectedFamily : .nonExerciseRest
                    }()
                    lastCompletedSetLosslessSamples = Array(activeSamples.suffix(Int(sampleRateHz * 90)))
                    lastCompletedSetSamples = Self.downsample(activeSamples, maxCount: 300)

                    motionStartAt = nil
                    activeStartAt = nil
                    cooldownStartAt = nil
                    activeMotionSeconds = 0
                    lastMotionAt = nil
                    lastLiveReps = 0
                    return WatchMotionDetectorOutput(
                        phase: .setCompleted,
                        predictedFamily: predicted,
                        periodicityConfidence: max(periodicScore, repResult.confidence),
                        activeDurationSeconds: activeDur,
                        detectedReps: repResult.reps > 0 ? repResult.reps : nil,
                        repConfidence: repResult.confidence,
                        tempoSecondsPerRep: repResult.tempoSecondsPerRep,
                        liveDetectedReps: repResult.reps >= 2 ? repResult.reps : nil,
                        velocityLossRatio: repResult.velocityLossRatio,
                        isNearFailure: repResult.isNearFailure,
                        repConsistencyScore: repResult.consistencyScore,
                        selfSimilarityScore: selfSim,
                        usedPersonalTemplate: repResult.usedPersonalTemplate,
                        modelTag: BojiQ2CoreModelRunner.shared.isQ2NeuralActive ? "BOJI Q2.0" : BojiQ1ModelIdentity.shortTitle
                    )
                } else {
                    // 未达到至少 2 次完整有效生物力学动作 → 当作干扰丢弃，不产生误报记录
                    phase = .idle
                    motionStartAt = nil
                    activeStartAt = nil
                    cooldownStartAt = nil
                    activeMotionSeconds = 0
                    lastMotionAt = nil
                    lastLiveReps = 0
                }
            }
        }

        let elapsed = activeStartAt.map { max(0, sample.t - $0) } ?? 0
        return WatchMotionDetectorOutput(
            phase: phase,
            predictedFamily: classification.family,
            periodicityConfidence: periodicScore,
            activeDurationSeconds: elapsed,
            liveDetectedReps: (phase == .activeSet || phase == .cooldownCheck) && lastLiveReps >= 2 ? lastLiveReps : nil
        )
    }

    private static func downsample(_ samples: [BojiSenseMotionSample], maxCount: Int) -> [BojiSenseMotionSample] {
        guard samples.count > maxCount, maxCount > 1 else { return samples }
        var out: [BojiSenseMotionSample] = []
        out.reserveCapacity(maxCount)
        let step = Double(samples.count - 1) / Double(maxCount - 1)
        for i in 0..<maxCount {
            let idx = min(samples.count - 1, Int((Double(i) * step).rounded()))
            out.append(samples[idx])
        }
        return out
    }

    /// 导出最近完成一组的真实动作波形（不含停稳后的静止尾段），供旧版事件飞轮采集。
    func snapshotLastCompletedSet(maxSamples: Int = 300) -> [BojiSenseMotionSample] {
        if !lastCompletedSetSamples.isEmpty {
            return Self.downsample(lastCompletedSetSamples, maxCount: maxSamples)
        }
        return snapshotRecentWindow(maxSamples: maxSamples)
    }

    /// BOJI Q2.0：导出最近完成一组的完整无损 50Hz 原始波形（不降采样，供 Int16+zlib 无损压缩上传）。
    func snapshotLosslessCompletedSet() -> [BojiSenseMotionSample] {
        if !lastCompletedSetLosslessSamples.isEmpty {
            return lastCompletedSetLosslessSamples
        }
        return snapshotRollingWindow(seconds: 35.0)
    }

    /// BOJI Q2.0：回溯导出最近 N 秒完整 50Hz 环形缓冲波形（用于用户手动完成本组时的漏检正样本回溯抓取）。
    func snapshotRollingWindow(seconds: TimeInterval = 35.0) -> [BojiSenseMotionSample] {
        guard let lastT = ringBuffer.last?.t else { return [] }
        let cutoff = lastT - max(2.0, seconds)
        return ringBuffer.filter { $0.t >= cutoff }
    }

    private func isRecentEnergyActive(seconds: TimeInterval) -> Bool {
        guard let lastT = ringBuffer.last?.t else { return false }
        let recent = ringBuffer.filter { lastT - $0.t <= seconds }
        guard !recent.isEmpty else { return false }
        let accelRMS = sqrt(recent.map { pow($0.dynamicAccelMagnitude, 2) }.reduce(0, +) / Double(recent.count))
        let gyroRMS = sqrt(recent.map { pow($0.gyroMagnitude, 2) }.reduce(0, +) / Double(recent.count))
        // 收紧静息微动底噪门槛，防止轻微手腕晃动或调整握姿持续拉长做组状态
        return !(accelRMS < 0.070 && gyroRMS < 0.28)
    }

    /// 导出最近高频 IMU 波形片段供 Phase 3 飞轮收集。
    func snapshotRecentWindow(maxSamples: Int = 300) -> [BojiSenseMotionSample] {
        Array(ringBuffer.suffix(maxSamples))
    }

    /// 有符号主轴 PCA 自相关：消除全波整流倍频问题，支持 0.22Hz ~ 2.2Hz 动作（单次 0.45s 至 4.5s）。
    func computePeriodicityScore(_ window: [BojiSenseMotionSample]) -> Double {
        guard window.count >= 50 else { return 0 }

        // 2 倍下采样平滑处理 (50Hz -> 25Hz)，保留向量符号信息
        var linVecs: [(Double, Double, Double)] = []
        var gyroVecs: [(Double, Double, Double)] = []
        linVecs.reserveCapacity(window.count / 2)
        gyroVecs.reserveCapacity(window.count / 2)
        for i in stride(from: 0, to: window.count - 1, by: 2) {
            let a = window[i]
            let b = window[i + 1]
            let la = a.worldLinearAccelVector
            let lb = b.worldLinearAccelVector
            linVecs.append(((la.0 + lb.0) * 0.5, (la.1 + lb.1) * 0.5, (la.2 + lb.2) * 0.5))
            gyroVecs.append(((a.gx + b.gx) * 0.5, (a.gy + b.gy) * 0.5, (a.gz + b.gz) * 0.5))
        }
        guard linVecs.count >= 25 else { return 0 }

        let (projA, _) = BojiRepCounter.projectDominantPCA(linVecs)
        let (projGRaw, _) = BojiRepCounter.projectDominantPCA(gyroVecs)
        let projG = projGRaw.map { $0 * 0.28 }

        let effectiveRate = sampleRateHz / 2.0 // 25Hz
        let (corrA, rmsA) = BojiRepCounter.bestSignedAutocorrelation(projA, sampleRateHz: effectiveRate)
        let (corrG, rmsG) = BojiRepCounter.bestSignedAutocorrelation(projG, sampleRateHz: effectiveRate)

        let scoreA = rmsA >= 0.04 ? max(0.0, min(1.0, corrA * 0.85 + min(0.15, rmsA * 0.35))) : 0.0
        let scoreG = rmsG >= 0.04 ? max(0.0, min(1.0, corrG * 0.85 + min(0.15, rmsG * 0.35))) : 0.0
        return max(scoreA, scoreG)
    }
}

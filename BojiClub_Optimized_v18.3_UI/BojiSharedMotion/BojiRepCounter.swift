import Foundation

/// 力量训练与自重动作高精度在线峰值计次器（纯本地数学计算，兼容 iOS 与 watchOS）。
/// 核心原理：
/// 1. 去重力与自适应 3 轴在线 PCA（主成分分析），自动锁定动作主做功方向；
/// 2. 4Hz 二阶低通滤波平滑噪点；
/// 3. 动态显著性峰谷对与波谷-波峰-波谷周期闭环检测；
/// 4. 变异系数（CV）评估节奏一致性并输出置信度。
struct BojiRepCountResult: Equatable, Sendable {
    var reps: Int
    var repTimestamps: [TimeInterval]
    var confidence: Double
    var tempoSecondsPerRep: Double?
    /// BOJI Q1.0：每次动作的耗时序列（秒），用于计算末段掉速与发力稳定性。
    var repDurations: [Double] = []
    /// BOJI Q1.0：VBT 速度衰减比例（0...0.95），对比前段最快基准与最后 2 次平均耗时。
    var velocityLossRatio: Double? = nil
    /// BOJI Q1.0：节律一致性评分（0...1）。
    var consistencyScore: Double = 0
    /// BOJI Q1.0：本次计次是否融合了用户个人发力指纹模板。
    var usedPersonalTemplate: Bool = false

    var isNearFailure: Bool {
        (velocityLossRatio ?? 0) >= 0.25 && reps >= 4
    }

    var isConfident: Bool {
        confidence >= 0.55 && reps >= 1
    }

    static let zero = BojiRepCountResult(
        reps: 0,
        repTimestamps: [],
        confidence: 0,
        tempoSecondsPerRep: nil
    )
}

/// BUILD188 #10：计次参数。原来写死在算法里；现在可以按动作下发（评测脚本按真值数据搜出每个动作的最佳参数，
/// 写进服务端的「识别档位规则」，手机随计划发给手表）。默认值和原来完全一样。
struct BojiRepCounterParameters: Codable, Equatable, Sendable {
    /// 平滑窗半径（秒）。原来 0.08。
    var smoothingSeconds: Double = 0.08
    /// 波峰显著性 = 信号跨度（P90 − P10）× 这个比例。原来 0.32。
    var prominenceRatio: Double = 0.32
    /// 相邻波峰波谷最短间隔（秒）。原来 0.35。
    var minExtremaSeconds: Double = 0.35
    /// 一次动作的时长范围（秒）。兼容爆发力与慢速增肌离心（最高 7.0s）。
    var minCycleSeconds: Double = 0.7
    var maxCycleSeconds: Double = 7.0
    /// 第一次动作明显短于中位数（比例）时当作准备动作剔除。原来 0.45。
    var warmupRatio: Double = 0.45

    static let standard = BojiRepCounterParameters()

    enum CodingKeys: String, CodingKey {
        case smoothingSeconds = "smoothing_s", prominenceRatio = "prominence_ratio", minExtremaSeconds = "min_extrema_s"
        case minCycleSeconds = "min_cycle_s", maxCycleSeconds = "max_cycle_s", warmupRatio = "warmup_ratio"
    }

    /// 远程下发的参数先过一遍范围检查，离谱的值退回默认，免得一条坏配置把计次弄坏。
    var sanitized: BojiRepCounterParameters {
        var p = self
        let d = Self.standard
        if !(0.02...0.3).contains(p.smoothingSeconds) { p.smoothingSeconds = d.smoothingSeconds }
        if !(0.1...0.8).contains(p.prominenceRatio) { p.prominenceRatio = d.prominenceRatio }
        if !(0.15...1.5).contains(p.minExtremaSeconds) { p.minExtremaSeconds = d.minExtremaSeconds }
        if !(0.3...3).contains(p.minCycleSeconds) { p.minCycleSeconds = d.minCycleSeconds }
        if !(2...12).contains(p.maxCycleSeconds) || p.maxCycleSeconds <= p.minCycleSeconds { p.maxCycleSeconds = d.maxCycleSeconds }
        if !(0...0.9).contains(p.warmupRatio) { p.warmupRatio = d.warmupRatio }
        return p
    }
}

extension BojiRepCounterParameters {
    /// 缺的键用默认值（服务端只下发要改的几项也能用）。写在扩展里，保留结构体的逐成员初始化。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = BojiRepCounterParameters.standard
        self.init(
            smoothingSeconds: try c.decodeIfPresent(Double.self, forKey: .smoothingSeconds) ?? d.smoothingSeconds,
            prominenceRatio: try c.decodeIfPresent(Double.self, forKey: .prominenceRatio) ?? d.prominenceRatio,
            minExtremaSeconds: try c.decodeIfPresent(Double.self, forKey: .minExtremaSeconds) ?? d.minExtremaSeconds,
            minCycleSeconds: try c.decodeIfPresent(Double.self, forKey: .minCycleSeconds) ?? d.minCycleSeconds,
            maxCycleSeconds: try c.decodeIfPresent(Double.self, forKey: .maxCycleSeconds) ?? d.maxCycleSeconds,
            warmupRatio: try c.decodeIfPresent(Double.self, forKey: .warmupRatio) ?? d.warmupRatio
        )
    }
}

final class BojiRepCounter: Sendable {
    let parameters: BojiRepCounterParameters
    let personalTemplate: BojiQ1PersonalTemplate?

    init(
        parameters: BojiRepCounterParameters = .standard,
        personalTemplate: BojiQ1PersonalTemplate? = nil
    ) {
        self.personalTemplate = personalTemplate
        if let personalTemplate {
            self.parameters = personalTemplate.calibratedParameters(from: parameters)
        } else {
            self.parameters = parameters.sanitized
        }
    }

    /// 对一组运动样本执行世界系重力对齐主轴投影、个人指纹匹配与零相位峰谷闭环计次，并输出 VBT 末段掉速指标。
    /// - Parameters:
    ///   - samples: 动作期间采集的原始 IMU 样本（建议采样率 25~50Hz）
    ///   - sampleRateHz: 采样频率
    /// - Returns: 识别到的真实次数、时间戳、平均节奏、末段掉速与置信度
    func countReps(
        samples: [BojiSenseMotionSample],
        sampleRateHz: Double = 50.0
    ) -> BojiRepCountResult {
        guard samples.count >= max(30, Int(sampleRateHz * 1.5)) else {
            return .zero
        }

        let n = samples.count

        // 1. BOJI Q1.0：优先使用四元数世界坐标系线性加速度 (wx, wy, wz) 消除手腕翻转干扰，旧样本自动回退。
        var linVecs: [(Double, Double, Double)] = []
        var gyroVecs: [(Double, Double, Double)] = []
        var verticalSeries: [Double] = []
        linVecs.reserveCapacity(n)
        gyroVecs.reserveCapacity(n)
        verticalSeries.reserveCapacity(n)
        var hasVerticalCount = 0
        for s in samples {
            linVecs.append(s.worldLinearAccelVector)
            gyroVecs.append((s.gx, s.gy, s.gz))
            if let vz = s.verticalAccel {
                verticalSeries.append(vz)
                hasVerticalCount += 1
            } else {
                verticalSeries.append(0)
            }
        }
        let hasWorldVertical = hasVerticalCount >= (n * 3) / 4

        // 2. 分别提取世界系线性加速度主轴与角速度主轴（避免旋转动作中 1g 重力分量与 90° 相位差互相抵消）
        let (projAs, _) = Self.projectDominantPCA(linVecs)
        let (projGsRaw, gyroTrace) = Self.projectDominantPCA(gyroVecs)
        let projGs = projGsRaw.map { $0 * 0.30 }

        var normA2 = 0.0
        var normG2 = 0.0
        var dotAG = 0.0
        for i in 0..<n {
            let a = projAs[i]
            let g = projGs[i]
            normA2 += a * a
            normG2 += g * g
            dotAG += a * g
        }
        let normA = sqrt(normA2)
        let normG = sqrt(normG2)
        let corrAG = (normA > 1e-5 && normG > 1e-5 && gyroTrace > 0.06) ? (dotAG / (normA * normG)) : 0.0

        // 3. BOJI Q1.0 相位感知多通道择优：综合比较世界系主轴、角速度主轴与真实竖直通道（垂直推拉类 SNR 显著更高）。
        let raw1D: [Double]
        if abs(corrAG) >= 0.45, normA > 1e-5, normG > 1e-5 {
            let sign = corrAG >= 0 ? 1.0 : -1.0
            var fused = [Double](repeating: 0, count: n)
            for i in 0..<n {
                fused[i] = projAs[i] + sign * projGs[i] * 0.45
            }
            if hasWorldVertical {
                let step = sampleRateHz >= 40 ? 2 : 1
                let effRate = sampleRateHz / Double(step)
                let decF = stride(from: 0, to: n, by: step).map { fused[$0] }
                let decV = stride(from: 0, to: n, by: step).map { verticalSeries[$0] }
                let (rf, rmsF) = Self.bestSignedAutocorrelation(decF, sampleRateHz: effRate)
                let (rv, rmsV) = Self.bestSignedAutocorrelation(decV, sampleRateHz: effRate)
                let preferVertical = (personalTemplate?.verticalDominance ?? 0) >= 0.58
                let boost = preferVertical ? 1.08 : 1.0
                if rv * min(1.0, rmsV / 0.08) * boost > rf * min(1.0, rmsF / 0.08) * 1.06 && rmsV >= 0.045 {
                    raw1D = verticalSeries
                } else {
                    raw1D = fused
                }
            } else {
                raw1D = fused
            }
        } else if gyroTrace > 0.06 || hasWorldVertical {
            let step = sampleRateHz >= 40 ? 2 : 1
            let effRate = sampleRateHz / Double(step)
            let decA = stride(from: 0, to: n, by: step).map { projAs[$0] }
            let decG = stride(from: 0, to: n, by: step).map { projGs[$0] }
            let (ra, rmsA) = Self.bestSignedAutocorrelation(decA, sampleRateHz: effRate)
            let (rg, rmsG) = Self.bestSignedAutocorrelation(decG, sampleRateHz: effRate)
            var bestChannel = projAs
            var bestScore = ra * min(1.0, rmsA / 0.08)
            let scoreG = rg * min(1.0, rmsG / 0.08)
            if gyroTrace > 0.06 && scoreG > bestScore * 1.05 && rmsG >= 0.045 {
                bestChannel = projGs
                bestScore = scoreG
            }
            if hasWorldVertical {
                let decV = stride(from: 0, to: n, by: step).map { verticalSeries[$0] }
                let (rv, rmsV) = Self.bestSignedAutocorrelation(decV, sampleRateHz: effRate)
                let vBoost = (personalTemplate?.verticalDominance ?? 0) >= 0.58 ? 1.08 : 1.0
                let scoreV = rv * min(1.0, rmsV / 0.08) * vBoost
                if scoreV > bestScore * 1.04 && rmsV >= 0.045 {
                    bestChannel = verticalSeries
                }
            }
            raw1D = bestChannel
        } else {
            raw1D = projAs
        }

        // 4. 双通零相位 O(N) 移动平滑滤波（近似二阶低通，无相位滞后、平滑去毛刺）
        let filterRadius = max(2, Int(sampleRateHz * parameters.smoothingSeconds))
        let smoothed = Self.doublePassMovingAverage(raw1D, radius: filterRadius)

        // 5. 动态分位数与幅度门限计算（下限 0.08 兼顾平滑绳索/器械低加速度动作）
        let sorted = smoothed.sorted()
        let p08 = sorted[Int(Double(n - 1) * 0.08)]
        let p92 = sorted[Int(Double(n - 1) * 0.92)]
        let span = max(0.08, p92 - p08)
        let minProminence = span * parameters.prominenceRatio

        // 6. 极值点搜索 (Peak & Valley)
        struct Extremum {
            let index: Int
            let time: TimeInterval
            let value: Double
            let isPeak: Bool
        }

        var extrema: [Extremum] = []
        let minDistanceFrames = max(Int(sampleRateHz * 0.15), Int(sampleRateHz * parameters.minExtremaSeconds))

        for i in 1..<(n - 1) {
            let prev = smoothed[i - 1]
            let curr = smoothed[i]
            let next = smoothed[i + 1]

            if curr > prev && curr >= next {
                if extrema.isEmpty || (i - extrema.last!.index >= minDistanceFrames && !extrema.last!.isPeak) || (extrema.last!.isPeak && curr > extrema.last!.value) {
                    if let last = extrema.last, last.isPeak {
                        extrema.removeLast()
                    }
                    extrema.append(Extremum(index: i, time: samples[i].t, value: curr, isPeak: true))
                }
            } else if curr < prev && curr <= next {
                if extrema.isEmpty || (i - extrema.last!.index >= minDistanceFrames && extrema.last!.isPeak) || (!extrema.last!.isPeak && curr < extrema.last!.value) {
                    if let last = extrema.last, !last.isPeak {
                        extrema.removeLast()
                    }
                    extrema.append(Extremum(index: i, time: samples[i].t, value: curr, isPeak: false))
                }
            }
        }

        // 起点基线锚定：从静止零位起势的第 1 次动作往往只有 2N 个内极值，补齐起点异极性锚点可消除结构性少算 1 次。
        // 不锚定尾段，避免未做完的半次动作被多算。
        if let first = extrema.first, first.index >= max(2, Int(sampleRateHz * 0.12)) {
            let departure = first.isPeak ? (first.value - smoothed[0]) : (smoothed[0] - first.value)
            if departure >= minProminence * 0.65 {
                extrema.insert(Extremum(index: 0, time: samples[0].t, value: smoothed[0], isPeak: !first.isPeak), at: 0)
            }
        }

        // 7. 闭环周期匹配与极性锁定（首个有效周期确定波谷-波峰-波谷或波峰-波谷-波峰方向，防止中途翻极性漏次/多计）
        var validReps = 0
        var repTimestamps: [TimeInterval] = []
        var cycleDurations: [TimeInterval] = []
        var cycleAmplitudes: [Double] = []
        var lockedPeakCycle: Bool? = nil

        if extrema.count >= 3 {
            var i = 0
            while i < extrema.count - 2 {
                let e1 = extrema[i]
                let e2 = extrema[i + 1]
                let e3 = extrema[i + 2]

                let isPeakCycle = (!e1.isPeak && e2.isPeak && !e3.isPeak)
                let isValleyCycle = (e1.isPeak && !e2.isPeak && e3.isPeak)
                let polarityMatches: Bool = {
                    if let locked = lockedPeakCycle {
                        return locked ? isPeakCycle : isValleyCycle
                    }
                    return isPeakCycle || isValleyCycle
                }()

                if polarityMatches {
                    let amplitude = abs(e2.value - (e1.value + e3.value) * 0.5)
                    let cycleDuration = e3.time - e1.time

                    if amplitude >= minProminence && cycleDuration >= parameters.minCycleSeconds && cycleDuration <= parameters.maxCycleSeconds {
                        if lockedPeakCycle == nil { lockedPeakCycle = isPeakCycle }
                        validReps += 1
                        repTimestamps.append(e2.time)
                        cycleDurations.append(cycleDuration)
                        cycleAmplitudes.append(amplitude)
                        i += 2
                        continue
                    }
                }
                i += (lockedPeakCycle == nil ? 1 : 2)
            }
        }

        guard validReps > 0 else {
            return .zero
        }

        // 8. 保守剔除首个小幅出杠/起手准备动作（仅当时长偏短且幅度偏小时剔除，避免误删大重量首下爆发力）
        if validReps > 1 && repTimestamps.count >= 2 {
            let firstDur = cycleDurations.first ?? 0
            let firstAmp = cycleAmplitudes.first ?? 0
            let medianDur = cycleDurations.sorted()[cycleDurations.count / 2]
            let medianAmp = cycleAmplitudes.sorted()[cycleAmplitudes.count / 2]
            if firstDur < medianDur * parameters.warmupRatio && firstAmp < medianAmp * 0.85 {
                validReps -= 1
                repTimestamps.removeFirst()
                cycleDurations.removeFirst()
                cycleAmplitudes.removeFirst()
            }
        }

        // 9. 计算节奏均匀度与疲劳宽容置信度
        let avgTempo = cycleDurations.isEmpty ? nil : (cycleDurations.reduce(0, +) / Double(cycleDurations.count))
        var cv = 0.0
        if let avg = avgTempo, avg > 0, cycleDurations.count >= 2 {
            let variance = cycleDurations.reduce(0) { $0 + pow($1 - avg, 2) } / Double(cycleDurations.count)
            cv = sqrt(variance) / avg
        }
        var adjacentRegularity = 1.0
        if cycleDurations.count >= 2 {
            var deviations: [Double] = []
            deviations.reserveCapacity(cycleDurations.count - 1)
            for idx in 1..<cycleDurations.count {
                let prev = max(0.2, cycleDurations[idx - 1])
                let curr = max(0.2, cycleDurations[idx])
                let ratio = max(prev, curr) / min(prev, curr)
                deviations.append(max(0.0, ratio - 1.0))
            }
            let sortedDev = deviations.sorted()
            let medianDev = sortedDev[sortedDev.count / 2]
            adjacentRegularity = max(0.0, min(1.0, 1.0 - medianDev / 0.85))
        }

        let globalRegularity = max(0.0, min(1.0, 1.0 - cv / 0.70))
        let regularityScore = adjacentRegularity * 0.65 + globalRegularity * 0.35
        let volumeConfidence = min(1.0, Double(validReps) / 3.0)

        // 10. BOJI Q1.0 个人发力指纹模板互相关加权（匹配度高则提升置信度，明显偏移则适度收紧）
        var templateBoost = 0.0
        var templateApplied = false
        if let tpl = personalTemplate, tpl.waveformSignature.count >= 16, validReps >= 2 {
            templateApplied = true
            let sig = BojiQ1PersonalTemplateExtractor.canonicalCycleSignature(from: smoothed, repCount: validReps, bins: tpl.waveformSignature.count)
            let similarity = BojiQ1PersonalTemplateExtractor.waveformSimilarity(sig, tpl.waveformSignature)
            if similarity >= 0.55 {
                templateBoost = min(0.10, (similarity - 0.55) * 0.22)
            } else if similarity < 0.20 {
                templateBoost = -0.06
            }
        }

        // 11. BOJI Q1.0 VBT 末段掉速分析：比较前 60% 最快半数基准与最后 2 次平均耗时。
        let roundedDurations = cycleDurations.map { (round($0 * 100) / 100) }
        let velocityLoss: Double? = {
            guard cycleDurations.count >= 4 else { return nil }
            let headCount = max(2, Int((Double(cycleDurations.count) * 0.6).rounded(.down)))
            let headSorted = cycleDurations.prefix(headCount).sorted()
            let fastHalfCount = max(1, (headSorted.count + 1) / 2)
            let baseline = headSorted.prefix(fastHalfCount).reduce(0, +) / Double(fastHalfCount)
            let tailSlice = cycleDurations.suffix(2)
            let tailAvg = tailSlice.reduce(0, +) / Double(tailSlice.count)
            guard baseline >= 0.35, tailAvg > baseline else { return 0.0 }
            let loss = (tailAvg - baseline) / tailAvg
            return min(0.95, max(0.0, (loss * 100).rounded() / 100))
        }()

        let totalConfidence = max(0.15, min(0.98, regularityScore * 0.7 + volumeConfidence * 0.3 + templateBoost))

        return BojiRepCountResult(
            reps: validReps,
            repTimestamps: repTimestamps,
            confidence: totalConfidence,
            tempoSecondsPerRep: avgTempo.map { (round($0 * 10) / 10) },
            repDurations: roundedDurations,
            velocityLossRatio: velocityLoss,
            consistencyScore: (regularityScore * 100).rounded() / 100,
            usedPersonalTemplate: templateApplied
        )
    }

    // MARK: - 公共数学内核（同步供 WatchSetMotionDetector 复用）

    /// 3 轴在线 PCA 主成分投影（幂迭代 12 次 + 最大绝对分量符号归一化）。
    static func projectDominantPCA(_ vectors: [(Double, Double, Double)]) -> (projection: [Double], trace: Double) {
        let n = vectors.count
        guard n > 0 else { return ([], 0) }
        var mx = 0.0, my = 0.0, mz = 0.0
        for v in vectors {
            mx += v.0; my += v.1; mz += v.2
        }
        let invN = 1.0 / Double(n)
        mx *= invN; my *= invN; mz *= invN

        var cxx = 0.0, cyy = 0.0, czz = 0.0
        var cxy = 0.0, cxz = 0.0, cyz = 0.0
        for v in vectors {
            let dx = v.0 - mx
            let dy = v.1 - my
            let dz = v.2 - mz
            cxx += dx * dx; cyy += dy * dy; czz += dz * dz
            cxy += dx * dy; cxz += dx * dz; cyz += dy * dz
        }
        let trace = (cxx + cyy + czz) * invN
        guard trace > 1e-9 else {
            return ([Double](repeating: 0, count: n), 0)
        }

        var vx: Double, vy: Double, vz: Double
        if cxx >= cyy && cxx >= czz {
            vx = 1.0; vy = 0.15; vz = 0.15
        } else if cyy >= cxx && cyy >= czz {
            vx = 0.15; vy = 1.0; vz = 0.15
        } else {
            vx = 0.15; vy = 0.15; vz = 1.0
        }
        for _ in 0..<12 {
            let nx = cxx * vx + cxy * vy + cxz * vz
            let ny = cxy * vx + cyy * vy + cyz * vz
            let nz = cxz * vx + cyz * vy + czz * vz
            let norm = max(1e-9, sqrt(nx * nx + ny * ny + nz * nz))
            vx = nx / norm; vy = ny / norm; vz = nz / norm
        }
        if abs(vx) >= abs(vy) && abs(vx) >= abs(vz) {
            if vx < 0 { vx = -vx; vy = -vy; vz = -vz }
        } else if abs(vy) >= abs(vx) && abs(vy) >= abs(vz) {
            if vy < 0 { vx = -vx; vy = -vy; vz = -vz }
        } else if vz < 0 {
            vx = -vx; vy = -vy; vz = -vz
        }

        var proj = [Double](repeating: 0, count: n)
        for i in 0..<n {
            let v = vectors[i]
            proj[i] = (v.0 - mx) * vx + (v.1 - my) * vy + (v.2 - mz) * vz
        }
        return (proj, trace)
    }

    /// 有符号一维序列归一化自相关峰值（0.45s ~ 4.5s 动作基频）与 RMS 幅度。
    static func bestSignedAutocorrelation(
        _ signal: [Double],
        sampleRateHz: Double,
        minPeriodSeconds: Double = 0.45,
        maxPeriodSeconds: Double = 4.5
    ) -> (corr: Double, rms: Double) {
        let n = signal.count
        guard n >= 20, sampleRateHz > 0 else { return (0, 0) }
        let mean = signal.reduce(0, +) / Double(n)
        var centered = [Double](repeating: 0, count: n)
        var energy = 0.0
        for i in 0..<n {
            let c = signal[i] - mean
            centered[i] = c
            energy += c * c
        }
        let rms = sqrt(energy / Double(n))
        guard rms >= 1e-4, energy > 1e-7 else { return (0, rms) }

        let minLag = max(4, Int(sampleRateHz * minPeriodSeconds))
        let maxLag = min(Int(Double(n) * 0.65), Int(sampleRateHz * maxPeriodSeconds))
        guard minLag < maxLag else { return (0, rms) }

        var best = 0.0
        for lag in minLag...maxLag {
            var num = 0.0
            var denomA = 0.0
            var denomB = 0.0
            for i in 0..<(n - lag) {
                let a = centered[i]
                let b = centered[i + lag]
                num += a * b
                denomA += a * a
                denomB += b * b
            }
            let denom = sqrt(denomA * denomB)
            if denom > 1e-6 {
                let r = num / denom
                if r > best { best = r }
            }
        }
        return (best, rms)
    }

    /// 双通前缀和零相位移动平均滤波（O(N)）。
    static func doublePassMovingAverage(_ source: [Double], radius: Int) -> [Double] {
        let n = source.count
        guard n > 2, radius > 0 else { return source }
        func onePass(_ input: [Double]) -> [Double] {
            var prefix = [Double](repeating: 0, count: n + 1)
            for i in 0..<n { prefix[i + 1] = prefix[i] + input[i] }
            var output = [Double](repeating: 0, count: n)
            for i in 0..<n {
                let lo = max(0, i - radius)
                let hi = min(n - 1, i + radius)
                output[i] = (prefix[hi + 1] - prefix[lo]) / Double(hi - lo + 1)
            }
            return output
        }
        return onePass(onePass(source))
    }
}

// MARK: - BOJI Q1.0 个人发力指纹提取与闭环自校准器

enum BojiQ1PersonalTemplateExtractor {
    static let signatureBins = 24

    /// 从一组用户确认（或手动微调）后的真实波形中提取 / 增量更新 BOJI Q1.0 个人发力指纹。
    static func extract(
        from samples: [BojiSenseMotionSample],
        confirmedReps: Int,
        detectedReps: Int?,
        exerciseKey: String,
        exerciseName: String,
        existing: BojiQ1PersonalTemplate?
    ) -> BojiQ1PersonalTemplate? {
        guard samples.count >= 35, confirmedReps >= 1, confirmedReps <= 60 else { return nil }
        let span = max(1.0, (samples.last?.t ?? 0) - (samples.first?.t ?? 0))
        let cycleSec = max(0.55, min(7.5, span / Double(confirmedReps)))

        // 1. 提取主做功通道与归一化 24 点单拍指纹
        let worldVecs = samples.map(\.worldLinearAccelVector)
        let (projA, _) = BojiRepCounter.projectDominantPCA(worldVecs)
        let smoothed = BojiRepCounter.doublePassMovingAverage(projA, radius: 3)
        let freshSig = canonicalCycleSignature(from: smoothed, repCount: confirmedReps, bins: signatureBins)

        // 2. 提取平均重力朝向单位向量（用于区分推举/卧推/弯举/划船的握持姿态）
        var gxSum = 0.0, gySum = 0.0, gzSum = 0.0
        var gCount = 0
        var vEnergy = 0.0, totalEnergy = 0.0
        for s in samples {
            if let g = s.gravityVector {
                gxSum += g.0; gySum += g.1; gzSum += g.2
                gCount += 1
            }
            let w = s.worldLinearAccelVector
            let e = w.0 * w.0 + w.1 * w.1 + w.2 * w.2
            totalEnergy += e
            if let vz = s.verticalAccel {
                vEnergy += vz * vz
            }
        }
        let freshGrav: [Double] = {
            guard gCount > 0 else { return existing?.meanGravity ?? [0, -1, 0] }
            let mx = gxSum / Double(gCount), my = gySum / Double(gCount), mz = gzSum / Double(gCount)
            let norm = max(1e-6, sqrt(mx * mx + my * my + mz * mz))
            return [mx / norm, my / norm, mz / norm]
        }()
        let freshVertDom = totalEnergy > 1e-6 ? min(1.0, max(0.0, vEnergy / totalEnergy)) : (existing?.verticalDominance ?? 0.5)

        // 3. 闭环显著性门限自校准：多算则抬高门槛，漏算则放宽门槛，准确则向 1.0 平滑收敛
        var cal = existing?.prominenceCalibration ?? 1.0
        if let det = detectedReps, det > 0 {
            let err = det - confirmedReps
            if err >= 2 {
                cal *= 1.10
            } else if err == 1 {
                cal *= 1.04
            } else if err <= -2 {
                cal *= 0.90
            } else if err == -1 {
                cal *= 0.96
            } else {
                cal = cal * 0.92 + 1.0 * 0.08
            }
        }
        cal = max(0.65, min(1.45, cal))

        // 4. 指数平滑融合历史指纹（前 3 组快速收敛，之后稳态抗噪）
        let prevCount = existing?.sampleCount ?? 0
        let alpha = prevCount == 0 ? 1.0 : max(0.25, 1.0 / Double(prevCount + 1))

        let mergedSig: [Double] = {
            guard let old = existing?.waveformSignature, old.count == freshSig.count else { return freshSig }
            let raw = zip(old, freshSig).map { $0 * (1.0 - alpha) + $1 * alpha }
            return normalizeVector(raw)
        }()
        let mergedGrav: [Double] = {
            guard let old = existing?.meanGravity, old.count == 3 else { return freshGrav }
            let raw = (0..<3).map { old[$0] * (1.0 - alpha) + freshGrav[$0] * alpha }
            let norm = max(1e-6, sqrt(raw[0] * raw[0] + raw[1] * raw[1] + raw[2] * raw[2]))
            return [raw[0] / norm, raw[1] / norm, raw[2] / norm]
        }()
        let mergedVert = (existing?.verticalDominance ?? freshVertDom) * (1.0 - alpha) + freshVertDom * alpha
        let mergedCycle = (existing?.medianCycleSeconds ?? cycleSec) * (1.0 - alpha) + cycleSec * alpha

        return BojiQ1PersonalTemplate(
            exerciseKey: exerciseKey,
            exerciseName: exerciseName,
            sampleCount: prevCount + 1,
            waveformSignature: mergedSig,
            meanGravity: mergedGrav,
            verticalDominance: (mergedVert * 1000).rounded() / 1000,
            medianCycleSeconds: (mergedCycle * 100).rounded() / 100,
            minCycleSeconds: max(0.45, (mergedCycle * 0.50 * 100).rounded() / 100),
            maxCycleSeconds: min(8.5, (mergedCycle * 2.25 * 100).rounded() / 100),
            prominenceCalibration: (cal * 1000).rounded() / 1000,
            updatedAt: Date()
        )
    }

    /// 将整组波形按次数折叠平均为固定长度（24 点）的零均值单位方差单拍波形指纹。
    static func canonicalCycleSignature(from signal: [Double], repCount: Int, bins: Int) -> [Double] {
        guard !signal.isEmpty, repCount >= 1, bins >= 8 else { return [Double](repeating: 0, count: max(1, bins)) }
        let n = signal.count
        var acc = [Double](repeating: 0, count: bins)
        let cycleLen = Double(n) / Double(repCount)
        for rep in 0..<repCount {
            let start = Double(rep) * cycleLen
            for b in 0..<bins {
                let pos = start + (Double(b) / Double(bins)) * cycleLen
                let idx = min(n - 1, max(0, Int(pos.rounded(.down))))
                acc[b] += signal[idx]
            }
        }
        let inv = 1.0 / Double(repCount)
        return normalizeVector(acc.map { $0 * inv })
    }

    /// 相位无关循环最大相似度（解决首帧相位偏移导致的相关性下降）。
    static func waveformSimilarity(_ a: [Double], _ b: [Double]) -> Double {
        let m = min(a.count, b.count)
        guard m >= 8 else { return 0 }
        let na = normalizeVector(Array(a.prefix(m)))
        let nb = normalizeVector(Array(b.prefix(m)))
        var best = -1.0
        for shift in 0..<m {
            var dot = 0.0
            for i in 0..<m {
                dot += na[i] * nb[(i + shift) % m]
            }
            let corr = abs(dot) / Double(m)
            if corr > best { best = corr }
        }
        return max(0, min(1, best))
    }

    /// 重力朝向余弦相似度（-1...1，用于验证用户做该动作时的手腕空间朝向）。
    static func gravityCosineSimilarity(_ a: [Double], _ b: [Double]) -> Double {
        guard a.count == 3, b.count == 3 else { return 0 }
        let dot = a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
        let na = sqrt(a[0] * a[0] + a[1] * a[1] + a[2] * a[2])
        let nb = sqrt(b[0] * b[0] + b[1] * b[1] + b[2] * b[2])
        guard na > 1e-6, nb > 1e-6 else { return 0 }
        return max(-1, min(1, dot / (na * nb)))
    }

    private static func normalizeVector(_ v: [Double]) -> [Double] {
        guard !v.isEmpty else { return v }
        let mean = v.reduce(0, +) / Double(v.count)
        let centered = v.map { $0 - mean }
        let varSum = centered.reduce(0.0) { $0 + $1 * $1 }
        let std = sqrt(varSum / Double(v.count))
        guard std > 1e-6 else { return [Double](repeating: 0, count: v.count) }
        return centered.map { (($0 / std) * 1000).rounded() / 1000 }
    }
}

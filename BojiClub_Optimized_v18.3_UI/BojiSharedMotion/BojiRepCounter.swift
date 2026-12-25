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

    init(parameters: BojiRepCounterParameters = .standard) {
        self.parameters = parameters.sanitized
    }

    /// 对一组运动样本执行主轴投影与峰谷闭环计次。
    /// - Parameters:
    ///   - samples: 动作期间采集的原始 IMU 样本（建议采样率 25~50Hz）
    ///   - sampleRateHz: 采样频率
    /// - Returns: 识别到的真实次数、时间戳、平均节奏与置信度
    func countReps(
        samples: [BojiSenseMotionSample],
        sampleRateHz: Double = 50.0
    ) -> BojiRepCountResult {
        guard samples.count >= max(30, Int(sampleRateHz * 1.5)) else {
            return .zero
        }

        // 1. 提取去中心化加速度与角速度
        let n = samples.count
        var meanAx = 0.0, meanAy = 0.0, meanAz = 0.0
        var meanGx = 0.0, meanGy = 0.0, meanGz = 0.0
        for s in samples {
            meanAx += s.ax; meanAy += s.ay; meanAz += s.az
            meanGx += s.gx; meanGy += s.gy; meanGz += s.gz
        }
        meanAx /= Double(n); meanAy /= Double(n); meanAz /= Double(n)
        meanGx /= Double(n); meanGy /= Double(n); meanGz /= Double(n)

        // 2. 在线 PCA 计算加速度主成分轴（从方差最大轴初始化 + 12 次幂迭代 + 规范化符号）
        var cxx = 0.0, cyy = 0.0, czz = 0.0
        var cxy = 0.0, cxz = 0.0, cyz = 0.0
        var gxx = 0.0, gyy = 0.0, gzz = 0.0
        var gxy = 0.0, gxz = 0.0, gyz = 0.0
        for s in samples {
            let dx = s.ax - meanAx
            let dy = s.ay - meanAy
            let dz = s.az - meanAz
            cxx += dx * dx; cyy += dy * dy; czz += dz * dz
            cxy += dx * dy; cxz += dx * dz; cyz += dy * dz

            let dgx = s.gx - meanGx
            let dgy = s.gy - meanGy
            let dgz = s.gz - meanGz
            gxx += dgx * dgx; gyy += dgy * dgy; gzz += dgz * dgz
            gxy += dgx * dgy; gxz += dgx * dgz; gyz += dgy * dgz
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
            let nvx = cxx * vx + cxy * vy + cxz * vz
            let nvy = cxy * vx + cyy * vy + cyz * vz
            let nvz = cxz * vx + cyz * vy + czz * vz
            let norm = max(1e-6, sqrt(nvx * nvx + nvy * nvy + nvz * nvz))
            vx = nvx / norm; vy = nvy / norm; vz = nvz / norm
        }
        // 固定主轴符号：最大绝对分量取正，避免佩戴左右手/表冠朝向引起极性翻转
        if abs(vx) >= abs(vy) && abs(vx) >= abs(vz) {
            if vx < 0 { vx = -vx; vy = -vy; vz = -vz }
        } else if abs(vy) >= abs(vx) && abs(vy) >= abs(vz) {
            if vy < 0 { vx = -vx; vy = -vy; vz = -vz }
        } else if vz < 0 {
            vx = -vx; vy = -vy; vz = -vz
        }

        // 陀螺仪主成分轴：仅在旋转能量显著时按与加速度投影的同相符号增强（不会因表冠朝向抵消主信号）
        let gyroTrace = (gxx + gyy + gzz) / Double(n)
        var gvx = 1.0, gvy = 0.15, gvz = 0.15
        if gyy >= gxx && gyy >= gzz { gvx = 0.15; gvy = 1.0; gvz = 0.15 }
        else if gzz >= gxx && gzz >= gyy { gvx = 0.15; gvy = 0.15; gvz = 1.0 }
        if gyroTrace > 0.08 {
            for _ in 0..<10 {
                let nx = gxx * gvx + gxy * gvy + gxz * gvz
                let ny = gxy * gvx + gyy * gvy + gyz * gvz
                let nz = gxz * gvx + gyz * gvy + gzz * gvz
                let norm = max(1e-6, sqrt(nx * nx + ny * ny + nz * nz))
                gvx = nx / norm; gvy = ny / norm; gvz = nz / norm
            }
        }

        // 3. 投影到主轴并同相融合陀螺仪主轴
        var projAs: [Double] = []
        var projGs: [Double] = []
        projAs.reserveCapacity(n)
        projGs.reserveCapacity(n)
        var dotAG = 0.0
        for s in samples {
            let pa = (s.ax - meanAx) * vx + (s.ay - meanAy) * vy + (s.az - meanAz) * vz
            let pg = gyroTrace > 0.08
                ? ((s.gx - meanGx) * gvx + (s.gy - meanGy) * gvy + (s.gz - meanGz) * gvz)
                : 0.0
            projAs.append(pa)
            projGs.append(pg)
            dotAG += pa * pg
        }
        let gyroSign = dotAG >= 0 ? 1.0 : -1.0
        var raw1D: [Double] = []
        raw1D.reserveCapacity(n)
        for i in 0..<n {
            raw1D.append(projAs[i] + gyroSign * projGs[i] * 0.15)
        }

        // 4. 4Hz 移动平滑滤波 (去除高频抖动，保留 0.2~2.5Hz 动作基频)
        let filterRadius = max(2, Int(sampleRateHz * parameters.smoothingSeconds)) // 默认约 80ms 窗
        var smoothed: [Double] = []
        smoothed.reserveCapacity(n)
        for i in 0..<n {
            let start = max(0, i - filterRadius)
            let end = min(n - 1, i + filterRadius)
            var sum = 0.0
            for j in start...end { sum += raw1D[j] }
            smoothed.append(sum / Double(end - start + 1))
        }

        // 5. 动态分位数与幅度门限计算
        let sorted = smoothed.sorted()
        let p10 = sorted[Int(Double(n - 1) * 0.10)]
        let p90 = sorted[Int(Double(n - 1) * 0.90)]
        let span = max(0.12, p90 - p10)
        let minProminence = span * parameters.prominenceRatio

        // 6. 极值点搜索 (Peak & Valley)
        struct Extremum {
            let index: Int
            let time: TimeInterval
            let value: Double
            let isPeak: Bool
        }

        var extrema: [Extremum] = []
        // BUILD169：相邻波峰波谷至少 0.35 秒（原 0.6 秒 = 一次动作至少 1.2 秒，快速动作会少数）。
        let minDistanceFrames = max(Int(sampleRateHz * 0.15), Int(sampleRateHz * parameters.minExtremaSeconds))

        for i in 1..<(n - 1) {
            let prev = smoothed[i - 1]
            let curr = smoothed[i]
            let next = smoothed[i + 1]

            if curr > prev && curr >= next {
                // 候选波峰
                if extrema.isEmpty || (i - extrema.last!.index >= minDistanceFrames && !extrema.last!.isPeak) || (extrema.last!.isPeak && curr > extrema.last!.value) {
                    if let last = extrema.last, last.isPeak {
                        extrema.removeLast()
                    }
                    extrema.append(Extremum(index: i, time: samples[i].t, value: curr, isPeak: true))
                }
            } else if curr < prev && curr <= next {
                // 候选波谷
                if extrema.isEmpty || (i - extrema.last!.index >= minDistanceFrames && extrema.last!.isPeak) || (!extrema.last!.isPeak && curr < extrema.last!.value) {
                    if let last = extrema.last, !last.isPeak {
                        extrema.removeLast()
                    }
                    extrema.append(Extremum(index: i, time: samples[i].t, value: curr, isPeak: false))
                }
            }
        }

        // 7. 闭环周期匹配与极性锁定（首个有效周期确定波谷-波峰-波谷或波峰-波谷-波峰方向，防止中途翻极性漏次/多计）
        var validReps = 0
        var repTimestamps: [TimeInterval] = []
        var cycleDurations: [TimeInterval] = []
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

                    // 单次动作时长合理范围：0.7s ~ 7.0s (兼顾爆发力与慢速增肌离心)
                    if amplitude >= minProminence && cycleDuration >= parameters.minCycleSeconds && cycleDuration <= parameters.maxCycleSeconds {
                        if lockedPeakCycle == nil { lockedPeakCycle = isPeakCycle }
                        validReps += 1
                        repTimestamps.append(e2.time)
                        cycleDurations.append(cycleDuration)
                        i += 2 // 推进到下一个同极性起点
                        continue
                    }
                }
                i += (lockedPeakCycle == nil ? 1 : 2)
            }
        }

        guard validReps > 0 else {
            return .zero
        }

        // 8. 剔除过小的首个准备动作
        if validReps > 1 && repTimestamps.count >= 2 {
            let firstDur = cycleDurations.first ?? 0
            let medianDur = cycleDurations.sorted()[cycleDurations.count / 2]
            if firstDur < medianDur * parameters.warmupRatio {
                validReps -= 1
                repTimestamps.removeFirst()
                cycleDurations.removeFirst()
            }
        }

        // 9. 计算节奏均匀度与疲劳宽容置信度
        // 力量训练后半程因疲劳自然减速，全局 CV 会偏大；结合相邻两次节奏比（平滑减速依然高分，杂乱噪声低分）。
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
        let totalConfidence = max(0.15, min(0.98, regularityScore * 0.7 + volumeConfidence * 0.3))

        return BojiRepCountResult(
            reps: validReps,
            repTimestamps: repTimestamps,
            confidence: totalConfidence,
            tempoSecondsPerRep: avgTempo.map { (round($0 * 10) / 10) }
        )
    }
}

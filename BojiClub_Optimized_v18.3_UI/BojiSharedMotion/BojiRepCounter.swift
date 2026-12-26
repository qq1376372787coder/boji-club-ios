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
    /// BOJI Q1.0 v2 动作运动学上下文（当前动作原型 + 器械类型 + 目标负重/次数）。
    let kinematicContext: BojiExerciseKinematicContext?

    init(
        parameters: BojiRepCounterParameters = .standard,
        personalTemplate: BojiQ1PersonalTemplate? = nil,
        kinematicContext: BojiExerciseKinematicContext? = nil
    ) {
        self.personalTemplate = personalTemplate
        self.kinematicContext = kinematicContext
        if let personalTemplate {
            self.parameters = personalTemplate.calibratedParameters(from: parameters)
        } else {
            self.parameters = parameters.sanitized
        }
    }

    /// 动作物理特征包：优先使用 Apple Watch 硬件融合重力/世界系加速度，旧样本/原始 6 轴数据自动走 50Hz 陀螺-加计互补滤波。
    struct ExtractedKinematics: Sendable {
        let gravityUnit: [(Double, Double, Double)]
        let userAccel: [(Double, Double, Double)]
        let verticalAccel: [Double]
        let forearmTiltDeg: [Double]
        let gyroAngleDeg: [Double]
    }

    /// 对一组运动样本执行 BOJI Q1.0 v2 生物力学物理计次（前臂重力倾角 / 世界系速度位移双积分 + 双向速度门控 + VBT 末段掉速）。
    /// - Parameters:
    ///   - samples: 动作期间采集的原始 IMU 样本（建议采样率 25~50Hz）
    ///   - sampleRateHz: 采样频率
    ///   - anchorEnd: 是否在尾段补齐回归锚点（整组结算为 true；组中实时预览为 false，避免未做完的半次抢跑）
    func countReps(
        samples: [BojiSenseMotionSample],
        sampleRateHz: Double = 50.0,
        anchorEnd: Bool = true
    ) -> BojiRepCountResult {
        guard samples.count >= max(30, Int(sampleRateHz * 1.5)) else {
            return .zero
        }

        let kin = Self.extractKinematics(samples: samples, sampleRateHz: sampleRateHz)
        let arch = kinematicContext?.archetype ?? .genericLinear
        let scaleS = kinematicContext?.strokeFloorScale ?? 1.0
        let scaleV = kinematicContext?.velocityFloorScale ?? 1.0
        let baseProm = parameters.prominenceRatio
        // 个人发力指纹的闭环倍率（0.65...1.45）同比微调各原型显著性门槛
        let promScale = max(0.70, min(1.40, baseProm / BojiRepCounterParameters.standard.prominenceRatio))

        let minCycle: Double = {
            if personalTemplate != nil {
                return max(0.45, parameters.minCycleSeconds)
            }
            if let ctx = kinematicContext {
                return max(0.45, ctx.minCycleSeconds)
            }
            return parameters.minCycleSeconds
        }()
        let maxCycle: Double = {
            if let ctx = kinematicContext {
                return max(parameters.maxCycleSeconds, ctx.maxCycleSeconds)
            }
            return parameters.maxCycleSeconds
        }()

        switch arch {
        case .curlArc, .armRaise:
            let primary = countClosedLoopPhysical(
                signal: kin.forearmTiltDeg,
                samples: samples,
                sampleRateHz: sampleRateHz,
                smoothingSeconds: 0.10,
                minAbsoluteAmplitude: 32.0 * scaleS,
                prominenceRatio: min(0.62, max(0.22, 0.38 * promScale)),
                minExtremaSeconds: 0.32,
                minCycleSeconds: max(minCycle, 0.65),
                maxCycleSeconds: maxCycle,
                auxVelocity: nil,
                minAuxVelocity: 0,
                maxCrestFactor: 99,
                anchorEnd: anchorEnd
            )
            if primary.reps > 0 { return primary }
            let gyroAbsP92 = Self.percentile(kin.gyroAngleDeg.map(abs).sorted(), 0.92)
            if gyroAbsP92 >= 28.0 * scaleS {
                return countClosedLoopPhysical(
                    signal: kin.gyroAngleDeg,
                    samples: samples,
                    sampleRateHz: sampleRateHz,
                    smoothingSeconds: 0.10,
                    minAbsoluteAmplitude: 34.0 * scaleS,
                    prominenceRatio: min(0.62, max(0.22, 0.38 * promScale)),
                    minExtremaSeconds: 0.32,
                    minCycleSeconds: max(minCycle, 0.65),
                    maxCycleSeconds: maxCycle,
                    auxVelocity: nil,
                    minAuxVelocity: 0,
                    maxCrestFactor: 99,
                    anchorEnd: anchorEnd
                )
            }
            return .zero

        case .extensionArc:
            let primary = countClosedLoopPhysical(
                signal: kin.forearmTiltDeg,
                samples: samples,
                sampleRateHz: sampleRateHz,
                smoothingSeconds: 0.09,
                minAbsoluteAmplitude: 30.0 * scaleS,
                prominenceRatio: min(0.62, max(0.22, 0.38 * promScale)),
                minExtremaSeconds: 0.28,
                minCycleSeconds: max(minCycle, 0.60),
                maxCycleSeconds: maxCycle,
                auxVelocity: nil,
                minAuxVelocity: 0,
                maxCrestFactor: 99,
                anchorEnd: anchorEnd
            )
            if primary.reps > 0 { return primary }
            let gyroAbsP92 = Self.percentile(kin.gyroAngleDeg.map(abs).sorted(), 0.92)
            if gyroAbsP92 >= 26.0 * scaleS {
                return countClosedLoopPhysical(
                    signal: kin.gyroAngleDeg,
                    samples: samples,
                    sampleRateHz: sampleRateHz,
                    smoothingSeconds: 0.09,
                    minAbsoluteAmplitude: 32.0 * scaleS,
                    prominenceRatio: min(0.62, max(0.22, 0.38 * promScale)),
                    minExtremaSeconds: 0.28,
                    minCycleSeconds: max(minCycle, 0.60),
                    maxCycleSeconds: maxCycle,
                    auxVelocity: nil,
                    minAuxVelocity: 0,
                    maxCrestFactor: 99,
                    anchorEnd: anchorEnd
                )
            }
            return .zero

        case .plantedPress:
            // 俯卧撑 / 双杠臂屈伸：手掌支撑不动，靠前臂俯仰倾角闭环（12°+）精确计次
            return countClosedLoopPhysical(
                signal: kin.forearmTiltDeg,
                samples: samples,
                sampleRateHz: sampleRateHz,
                smoothingSeconds: 0.10,
                minAbsoluteAmplitude: 12.0 * scaleS,
                prominenceRatio: min(0.62, max(0.22, 0.38 * promScale)),
                minExtremaSeconds: 0.32,
                minCycleSeconds: max(minCycle, 0.70),
                maxCycleSeconds: max(6.0, maxCycle),
                auxVelocity: nil,
                minAuxVelocity: 0,
                maxCrestFactor: 99,
                anchorEnd: anchorEnd
            )

        case .verticalPress:
            let (vz, dz) = Self.leakyIntegrateVelocityAndDisplacement(kin.verticalAccel, sampleRateHz: sampleRateHz)
            let primary = countClosedLoopPhysical(
                signal: dz,
                samples: samples,
                sampleRateHz: sampleRateHz,
                smoothingSeconds: 0.08,
                minAbsoluteAmplitude: 0.10 * scaleS,
                prominenceRatio: min(0.62, max(0.22, 0.36 * promScale)),
                minExtremaSeconds: 0.32,
                minCycleSeconds: max(minCycle, 0.70),
                maxCycleSeconds: maxCycle,
                auxVelocity: vz,
                minAuxVelocity: 0.18 * scaleV,
                maxCrestFactor: 3.8,
                anchorEnd: anchorEnd
            )
            if primary.reps > 0 { return primary }
            let (uPca, _) = Self.projectDominantPCA(kin.userAccel)
            let (vp, dp) = Self.leakyIntegrateVelocityAndDisplacement(uPca, sampleRateHz: sampleRateHz)
            return countClosedLoopPhysical(
                signal: dp,
                samples: samples,
                sampleRateHz: sampleRateHz,
                smoothingSeconds: 0.08,
                minAbsoluteAmplitude: 0.10 * scaleS,
                prominenceRatio: min(0.62, max(0.22, 0.38 * promScale)),
                minExtremaSeconds: 0.32,
                minCycleSeconds: max(minCycle, 0.70),
                maxCycleSeconds: maxCycle,
                auxVelocity: vp,
                minAuxVelocity: 0.18 * scaleV,
                maxCrestFactor: 3.8,
                anchorEnd: anchorEnd
            )

        case .horizontalPress:
            let (vz, dz) = Self.leakyIntegrateVelocityAndDisplacement(kin.verticalAccel, sampleRateHz: sampleRateHz)
            let primary = countClosedLoopPhysical(
                signal: dz,
                samples: samples,
                sampleRateHz: sampleRateHz,
                smoothingSeconds: 0.08,
                minAbsoluteAmplitude: 0.09 * scaleS,
                prominenceRatio: min(0.62, max(0.22, 0.36 * promScale)),
                minExtremaSeconds: 0.32,
                minCycleSeconds: max(minCycle, 0.70),
                maxCycleSeconds: maxCycle,
                auxVelocity: vz,
                minAuxVelocity: 0.17 * scaleV,
                maxCrestFactor: 3.8,
                anchorEnd: anchorEnd
            )
            if primary.reps > 0 { return primary }
            let (uPca, _) = Self.projectDominantPCA(kin.userAccel)
            let (vp, dp) = Self.leakyIntegrateVelocityAndDisplacement(uPca, sampleRateHz: sampleRateHz)
            return countClosedLoopPhysical(
                signal: dp,
                samples: samples,
                sampleRateHz: sampleRateHz,
                smoothingSeconds: 0.08,
                minAbsoluteAmplitude: 0.095 * scaleS,
                prominenceRatio: min(0.62, max(0.22, 0.38 * promScale)),
                minExtremaSeconds: 0.32,
                minCycleSeconds: max(minCycle, 0.70),
                maxCycleSeconds: maxCycle,
                auxVelocity: vp,
                minAuxVelocity: 0.17 * scaleV,
                maxCrestFactor: 3.8,
                anchorEnd: anchorEnd
            )

        case .pullRow:
            let (uPca, _) = Self.projectDominantPCA(kin.userAccel)
            let (vp, dp) = Self.leakyIntegrateVelocityAndDisplacement(uPca, sampleRateHz: sampleRateHz)
            let (vz, dz) = Self.leakyIntegrateVelocityAndDisplacement(kin.verticalAccel, sampleRateHz: sampleRateHz)
            let linearRes = countClosedLoopPhysical(
                signal: dp,
                samples: samples,
                sampleRateHz: sampleRateHz,
                smoothingSeconds: 0.09,
                minAbsoluteAmplitude: 0.095 * scaleS,
                prominenceRatio: min(0.62, max(0.22, 0.35 * promScale)),
                minExtremaSeconds: 0.28,
                minCycleSeconds: max(minCycle, 0.65),
                maxCycleSeconds: maxCycle,
                auxVelocity: vp,
                minAuxVelocity: 0.17 * scaleV,
                maxCrestFactor: 3.8,
                anchorEnd: anchorEnd
            )
            let verticalRes = countClosedLoopPhysical(
                signal: dz,
                samples: samples,
                sampleRateHz: sampleRateHz,
                smoothingSeconds: 0.09,
                minAbsoluteAmplitude: 0.095 * scaleS,
                prominenceRatio: min(0.62, max(0.22, 0.35 * promScale)),
                minExtremaSeconds: 0.28,
                minCycleSeconds: max(minCycle, 0.65),
                maxCycleSeconds: maxCycle,
                auxVelocity: vz,
                minAuxVelocity: 0.17 * scaleV,
                maxCrestFactor: 3.8,
                anchorEnd: anchorEnd
            )
            let tiltRes = countClosedLoopPhysical(
                signal: kin.forearmTiltDeg,
                samples: samples,
                sampleRateHz: sampleRateHz,
                smoothingSeconds: 0.10,
                minAbsoluteAmplitude: 28.0 * scaleS,
                prominenceRatio: min(0.62, max(0.22, 0.37 * promScale)),
                minExtremaSeconds: 0.28,
                minCycleSeconds: max(minCycle, 0.65),
                maxCycleSeconds: maxCycle,
                auxVelocity: nil,
                minAuxVelocity: 0,
                maxCrestFactor: 99,
                anchorEnd: anchorEnd
            )
            let candidates = [linearRes, verticalRes, tiltRes]
            let validCandidates = candidates.filter { $0.reps >= 2 }
            if let best = validCandidates.max(by: { lhs, rhs in
                let sl = lhs.confidence * (0.90 + 0.02 * min(Double(lhs.reps), 15.0))
                let sr = rhs.confidence * (0.90 + 0.02 * min(Double(rhs.reps), 15.0))
                return sl < sr
            }) {
                return best
            }
            return linearRes.reps >= verticalRes.reps ? linearRes : verticalRes

        case .lowerCompound:
            let (vz, dz) = Self.leakyIntegrateVelocityAndDisplacement(kin.verticalAccel, sampleRateHz: sampleRateHz)
            let primary = countClosedLoopPhysical(
                signal: dz,
                samples: samples,
                sampleRateHz: sampleRateHz,
                smoothingSeconds: 0.09,
                minAbsoluteAmplitude: 0.10 * scaleS,
                prominenceRatio: min(0.62, max(0.22, 0.34 * promScale)),
                minExtremaSeconds: 0.32,
                minCycleSeconds: max(minCycle, 0.75),
                maxCycleSeconds: max(7.0, maxCycle),
                auxVelocity: vz,
                minAuxVelocity: 0.17 * scaleV,
                maxCrestFactor: 3.8,
                anchorEnd: anchorEnd
            )
            if primary.reps > 0 { return primary }
            let (uPca, _) = Self.projectDominantPCA(kin.userAccel)
            let (vp, dp) = Self.leakyIntegrateVelocityAndDisplacement(uPca, sampleRateHz: sampleRateHz)
            return countClosedLoopPhysical(
                signal: dp,
                samples: samples,
                sampleRateHz: sampleRateHz,
                smoothingSeconds: 0.09,
                minAbsoluteAmplitude: 0.10 * scaleS,
                prominenceRatio: min(0.62, max(0.22, 0.35 * promScale)),
                minExtremaSeconds: 0.32,
                minCycleSeconds: max(minCycle, 0.75),
                maxCycleSeconds: max(7.0, maxCycle),
                auxVelocity: vp,
                minAuxVelocity: 0.17 * scaleV,
                maxCrestFactor: 3.8,
                anchorEnd: anchorEnd
            )

        case .genericLinear:
            let (uPca, _) = Self.projectDominantPCA(kin.userAccel)
            let (vp, dp) = Self.leakyIntegrateVelocityAndDisplacement(uPca, sampleRateHz: sampleRateHz)
            let primary = countClosedLoopPhysical(
                signal: dp,
                samples: samples,
                sampleRateHz: sampleRateHz,
                smoothingSeconds: parameters.smoothingSeconds,
                minAbsoluteAmplitude: 0.09 * scaleS,
                prominenceRatio: min(0.62, max(0.22, max(0.36, baseProm))),
                minExtremaSeconds: parameters.minExtremaSeconds,
                minCycleSeconds: minCycle,
                maxCycleSeconds: maxCycle,
                auxVelocity: vp,
                minAuxVelocity: 0.17 * scaleV,
                maxCrestFactor: 4.0,
                anchorEnd: anchorEnd
            )
            if primary.reps > 0 { return primary }
            return countClosedLoopPhysical(
                signal: kin.forearmTiltDeg,
                samples: samples,
                sampleRateHz: sampleRateHz,
                smoothingSeconds: 0.10,
                minAbsoluteAmplitude: 28.0 * scaleS,
                prominenceRatio: min(0.62, max(0.22, 0.38 * promScale)),
                minExtremaSeconds: 0.30,
                minCycleSeconds: minCycle,
                maxCycleSeconds: maxCycle,
                auxVelocity: nil,
                minAuxVelocity: 0,
                maxCrestFactor: 99,
                anchorEnd: anchorEnd
            )
        }
    }

    /// 实时开组物理行程门控：在进入 activeSet 之前先验证最近 2~4 秒手腕是否真正走出了该动作所需的物理角度或空间位移，
    /// 直接拦截轻微晃手、手腕颤动、敲击与看表抬腕。
    func hasMeaningfulPhysicalStroke(
        samples: [BojiSenseMotionSample],
        sampleRateHz: Double = 50.0
    ) -> Bool {
        guard samples.count >= max(45, Int(sampleRateHz * 1.2)) else { return false }
        let kin = Self.extractKinematics(samples: samples, sampleRateHz: sampleRateHz)
        let arch = kinematicContext?.archetype ?? .genericLinear
        let scaleS = kinematicContext?.strokeFloorScale ?? 1.0
        let scaleV = kinematicContext?.velocityFloorScale ?? 1.0

        func signalSpan(_ s: [Double], smoothSec: Double) -> Double {
            let sm = Self.doublePassMovingAverage(s, radius: max(2, Int(sampleRateHz * smoothSec)))
            let sorted = sm.sorted()
            return Self.percentile(sorted, 0.95) - Self.percentile(sorted, 0.05)
        }

        func linearStrokeOK(_ accelG: [Double], minDisp: Double, minVel: Double) -> Bool {
            let (v, d) = Self.leakyIntegrateVelocityAndDisplacement(accelG, sampleRateHz: sampleRateHz)
            let dSpan = signalSpan(d, smoothSec: 0.08)
            guard dSpan >= minDisp else { return false }
            let vSm = Self.doublePassMovingAverage(v, radius: max(2, Int(sampleRateHz * 0.06)))
            let sortedVAbs = vSm.map(abs).sorted()
            let vP92 = Self.percentile(sortedVAbs, 0.92)
            guard vP92 >= minVel else { return false }
            let vRMS = sqrt(vSm.reduce(0.0) { $0 + $1 * $1 } / Double(vSm.count)) + 1e-6
            let vP98 = Self.percentile(sortedVAbs, 0.98)
            return (vP98 / vRMS) <= 4.2
        }

        switch arch {
        case .curlArc, .armRaise:
            let tiltSpan = signalSpan(kin.forearmTiltDeg, smoothSec: 0.10)
            if tiltSpan >= 24.0 * scaleS { return true }
            let gyroSpan = signalSpan(kin.gyroAngleDeg, smoothSec: 0.10)
            return gyroSpan >= 24.0 * scaleS

        case .extensionArc:
            let tiltSpan = signalSpan(kin.forearmTiltDeg, smoothSec: 0.09)
            if tiltSpan >= 22.0 * scaleS { return true }
            let gyroSpan = signalSpan(kin.gyroAngleDeg, smoothSec: 0.09)
            return gyroSpan >= 22.0 * scaleS

        case .plantedPress:
            return signalSpan(kin.forearmTiltDeg, smoothSec: 0.10) >= 10.0 * scaleS

        case .verticalPress, .horizontalPress, .lowerCompound:
            let minD = (arch == .lowerCompound ? 0.085 : 0.075) * scaleS
            let minV = 0.15 * scaleV
            if linearStrokeOK(kin.verticalAccel, minDisp: minD, minVel: minV) { return true }
            let (uPca, _) = Self.projectDominantPCA(kin.userAccel)
            return linearStrokeOK(uPca, minDisp: minD, minVel: minV)

        case .pullRow:
            if linearStrokeOK(kin.verticalAccel, minDisp: 0.075 * scaleS, minVel: 0.15 * scaleV) { return true }
            let (uPca, _) = Self.projectDominantPCA(kin.userAccel)
            if linearStrokeOK(uPca, minDisp: 0.075 * scaleS, minVel: 0.15 * scaleV) { return true }
            return signalSpan(kin.forearmTiltDeg, smoothSec: 0.10) >= 22.0 * scaleS

        case .genericLinear:
            let (uPca, _) = Self.projectDominantPCA(kin.userAccel)
            if linearStrokeOK(uPca, minDisp: 0.075 * scaleS, minVel: 0.15 * scaleV) { return true }
            return signalSpan(kin.forearmTiltDeg, smoothSec: 0.10) >= 24.0 * scaleS
        }
    }

    // MARK: - 生物力学闭环峰值核心

    private func countClosedLoopPhysical(
        signal: [Double],
        samples: [BojiSenseMotionSample],
        sampleRateHz: Double,
        smoothingSeconds: Double,
        minAbsoluteAmplitude: Double,
        prominenceRatio: Double,
        minExtremaSeconds: Double,
        minCycleSeconds: Double,
        maxCycleSeconds: Double,
        auxVelocity: [Double]?,
        minAuxVelocity: Double,
        maxCrestFactor: Double,
        anchorEnd: Bool
    ) -> BojiRepCountResult {
        let n = signal.count
        guard n == samples.count, n >= max(30, Int(sampleRateHz * 1.5)) else { return .zero }

        let filterRadius = max(2, Int(sampleRateHz * smoothingSeconds))
        let smoothed = Self.doublePassMovingAverage(signal, radius: filterRadius)
        let sorted = smoothed.sorted()
        let p08 = Self.percentile(sorted, 0.08)
        let p92 = Self.percentile(sorted, 0.92)
        let span = p92 - p08
        // 绝对物理行程底线：幅值不足直接归零，彻底杜绝微颤缩放放大
        guard span >= minAbsoluteAmplitude * 1.05 else {
            return .zero
        }

        // 线性平动速度 + P98 尖峰因子门控：对单次出杠/放杆磕碰免疫，同时严格拦截孤立敲击与慢漂移
        if let vel = auxVelocity, minAuxVelocity > 0, vel.count == n {
            let vSm = Self.doublePassMovingAverage(vel, radius: max(2, Int(sampleRateHz * 0.06)))
            let sortedVAbs = vSm.map(abs).sorted()
            let vP92 = Self.percentile(sortedVAbs, 0.92)
            guard vP92 >= minAuxVelocity else { return .zero }
            let vRMS = sqrt(vSm.reduce(0.0) { $0 + $1 * $1 } / Double(n)) + 1e-6
            let vP98 = Self.percentile(sortedVAbs, 0.98)
            if (vP98 / vRMS) > maxCrestFactor {
                return .zero
            }
        }

        let minProminence = max(minAbsoluteAmplitude, span * prominenceRatio)

        struct Extremum {
            let index: Int
            let time: TimeInterval
            let value: Double
            let isPeak: Bool
        }

        var extrema: [Extremum] = []
        let minDistanceFrames = max(Int(sampleRateHz * 0.15), Int(sampleRateHz * minExtremaSeconds))

        for i in 1..<(n - 1) {
            let prev = smoothed[i - 1]
            let curr = smoothed[i]
            let next = smoothed[i + 1]

            if curr > prev && curr >= next {
                if extrema.isEmpty || (i - extrema.last!.index >= minDistanceFrames && !extrema.last!.isPeak) || (extrema.last!.isPeak && curr > extrema.last!.value) {
                    if let last = extrema.last, last.isPeak { extrema.removeLast() }
                    extrema.append(Extremum(index: i, time: samples[i].t, value: curr, isPeak: true))
                }
            } else if curr < prev && curr <= next {
                if extrema.isEmpty || (i - extrema.last!.index >= minDistanceFrames && extrema.last!.isPeak) || (!extrema.last!.isPeak && curr < extrema.last!.value) {
                    if let last = extrema.last, !last.isPeak { extrema.removeLast() }
                    extrema.append(Extremum(index: i, time: samples[i].t, value: curr, isPeak: false))
                }
            }
        }

        // 起点基线锚定（消除第 1 次动作结构性漏算）
        let edgeMinFrames = max(2, Int(sampleRateHz * 0.12))
        if let first = extrema.first, first.index >= edgeMinFrames {
            let departure = first.isPeak ? (first.value - smoothed[0]) : (smoothed[0] - first.value)
            if departure >= minProminence * 0.65 {
                extrema.insert(Extremum(index: 0, time: samples[0].t, value: smoothed[0], isPeak: !first.isPeak), at: 0)
            }
        }
        // 整组结算时尾段回归锚定（消除最后 1 次回落停稳时的结构性漏算）
        if anchorEnd, let last = extrema.last, (n - 1 - last.index) >= edgeMinFrames {
            let ret = last.isPeak ? (last.value - smoothed[n - 1]) : (smoothed[n - 1] - last.value)
            if ret >= minProminence * 0.65 {
                extrema.append(Extremum(index: n - 1, time: samples[n - 1].t, value: smoothed[n - 1], isPeak: !last.isPeak))
            }
        }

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

                    // 双向速度校验：真正的一次动作必须同时有向心（正向）与离心（反向）有效速度
                    var cycleVelOK = true
                    if let vel = auxVelocity, minAuxVelocity > 0, e3.index < vel.count, e3.index - e1.index > 2 {
                        var posMax = 0.0
                        var negMax = 0.0
                        for k in e1.index...e3.index {
                            let vk = vel[k]
                            if vk > posMax { posMax = vk }
                            if -vk > negMax { negMax = -vk }
                        }
                        if min(posMax, negMax) < minAuxVelocity * 0.55 || max(posMax, negMax) < minAuxVelocity {
                            cycleVelOK = false
                        }
                    }

                    if cycleVelOK && amplitude >= minProminence && cycleDuration >= minCycleSeconds && cycleDuration <= maxCycleSeconds {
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

        guard validReps > 0 else { return .zero }

        // 保守剔除首个小幅出杠/起手准备动作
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

        // 计算节奏均匀度与疲劳宽容置信度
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
        let regularityScore = cycleDurations.count >= 2 ? (adjacentRegularity * 0.65 + globalRegularity * 0.35) : 0.55
        let volumeConfidence = min(1.0, Double(validReps) / 3.0)

        // BOJI Q1.0 个人发力指纹模板互相关加权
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

        // BOJI Q1.0 VBT 末段掉速分析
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

    // MARK: - 生物力学信号提取内核（重力倾角 + 世界系速度/位移带通双积分）

    static func extractKinematics(samples: [BojiSenseMotionSample], sampleRateHz: Double) -> ExtractedKinematics {
        let n = samples.count
        guard n > 0 else {
            return ExtractedKinematics(gravityUnit: [], userAccel: [], verticalAccel: [], forearmTiltDeg: [], gyroAngleDeg: [])
        }
        let dt = 1.0 / max(1.0, sampleRateHz)

        var nativeCount = 0
        for s in samples {
            if s.gravityVector != nil && (s.ux != nil || s.wx != nil) {
                nativeCount += 1
            }
        }

        var gSeries: [(Double, Double, Double)] = []
        var uSeries: [(Double, Double, Double)] = []
        var wzSeries: [Double] = []
        gSeries.reserveCapacity(n)
        uSeries.reserveCapacity(n)
        wzSeries.reserveCapacity(n)

        if nativeCount >= (n * 3) / 4 {
            // Apple Watch 真机路径：直接采用硬件卡尔曼融合重力向量与世界系线性加速度
            var lastG = (0.0, -1.0, 0.0)
            for s in samples {
                let g = s.gravityVector ?? lastG
                lastG = g
                gSeries.append(g)
                let w = s.worldLinearAccelVector
                uSeries.append(w)
                wzSeries.append(s.verticalAccel ?? -(w.0 * g.0 + w.1 * g.1 + w.2 * g.2))
            }
        } else {
            // 原始 6 轴回退路径（单元测试 / 旧版缓存 / 公开数据集）：50Hz 陀螺-加计互补滤波估计重力与世界竖直加速度
            let initCount = min(10, n)
            var gx = 0.0, gy = 0.0, gz = 0.0
            for i in 0..<initCount {
                gx += samples[i].ax; gy += samples[i].ay; gz += samples[i].az
            }
            gx /= Double(initCount); gy /= Double(initCount); gz /= Double(initCount)
            let g0n = sqrt(gx * gx + gy * gy + gz * gz)
            if g0n > 0.2 {
                gx /= g0n; gy /= g0n; gz /= g0n
            } else {
                gx = 0.0; gy = -1.0; gz = 0.0
            }

            let alpha = 0.96
            var accMags = [Double](repeating: 0, count: n)
            for i in 0..<n {
                let s = samples[i]
                let wx = s.gx * dt, wy = s.gy * dt, wz = s.gz * dt
                let rx = gx - (wy * gz - wz * gy)
                let ry = gy - (wz * gx - wx * gz)
                let rz = gz - (wx * gy - wy * gx)
                let aNorm = sqrt(s.ax * s.ax + s.ay * s.ay + s.az * s.az)
                accMags[i] = aNorm
                let nx: Double, ny: Double, nz: Double
                if aNorm >= 0.65 && aNorm <= 1.45 {
                    let axn = s.ax / aNorm, ayn = s.ay / aNorm, azn = s.az / aNorm
                    nx = alpha * rx + (1.0 - alpha) * axn
                    ny = alpha * ry + (1.0 - alpha) * ayn
                    nz = alpha * rz + (1.0 - alpha) * azn
                } else {
                    nx = rx; ny = ry; nz = rz
                }
                let nn = sqrt(nx * nx + ny * ny + nz * nz)
                if nn > 1e-6 {
                    gx = nx / nn; gy = ny / nn; gz = nz / nn
                }
                gSeries.append((gx, gy, gz))
            }

            let sortedMags = accMags.sorted()
            let gScale = max(0.85, min(1.15, Self.percentile(sortedMags, 0.50)))
            for i in 0..<n {
                let s = samples[i]
                let g = gSeries[i]
                let ux = s.ax - g.0 * gScale
                let uy = s.ay - g.1 * gScale
                let uz = s.az - g.2 * gScale
                uSeries.append((ux, uy, uz))
                wzSeries.append(ux * g.0 + uy * g.1 + uz * g.2)
            }
        }

        // 前臂重力倾角（度）：重力单位向量在主运动平面上的弧度展开
        let (gp, _) = Self.projectDominantPCA(gSeries)
        let radToDeg = 180.0 / Double.pi
        var tiltDeg = [Double](repeating: 0, count: n)
        for i in 0..<n {
            tiltDeg[i] = asin(max(-1.0, min(1.0, gp[i]))) * radToDeg
        }

        // 陀螺仪泄漏积分角度（度）：用于水平面弧线动作的兜底通道
        var gyroVecs: [(Double, Double, Double)] = []
        gyroVecs.reserveCapacity(n)
        for s in samples { gyroVecs.append((s.gx, s.gy, s.gz)) }
        let (gyrPca, _) = Self.projectDominantPCA(gyroVecs)
        var angRaw = [Double](repeating: 0, count: n)
        let decayA = exp(-dt / 1.6)
        for i in 1..<n {
            angRaw[i] = decayA * angRaw[i - 1] + 0.5 * (gyrPca[i] + gyrPca[i - 1]) * dt * radToDeg
        }
        let angTrend = Self.doublePassMovingAverage(angRaw, radius: max(2, Int(sampleRateHz * 1.5)))
        var gyroAngleDeg = [Double](repeating: 0, count: n)
        for i in 0..<n { gyroAngleDeg[i] = angRaw[i] - angTrend[i] }

        return ExtractedKinematics(
            gravityUnit: gSeries,
            userAccel: uSeries,
            verticalAccel: wzSeries,
            forearmTiltDeg: tiltDeg,
            gyroAngleDeg: gyroAngleDeg
        )
    }

    /// 线性加速度（单位 g）→ 泄漏带通积分速度 v（m/s）→ 空间位移 d（米）。
    /// 高频晃手在二次积分下按 1/ω² 自然衰减超过 40 倍，真实力量推拉完整保留。
    static func leakyIntegrateVelocityAndDisplacement(
        _ accelG: [Double],
        sampleRateHz: Double,
        hpTau: Double = 1.5
    ) -> (velocity: [Double], displacement: [Double]) {
        let n = accelG.count
        guard n >= 4, sampleRateHz > 0 else {
            return ([Double](repeating: 0, count: n), [Double](repeating: 0, count: n))
        }
        let dt = 1.0 / sampleRateHz
        let meanA = accelG.reduce(0.0, +) / Double(n)
        var aMS2 = [Double](repeating: 0, count: n)
        for i in 0..<n { aMS2[i] = (accelG[i] - meanA) * 9.80665 }

        let decay = exp(-dt / hpTau)
        var vRaw = [Double](repeating: 0, count: n)
        for i in 1..<n {
            vRaw[i] = decay * vRaw[i - 1] + 0.5 * (aMS2[i] + aMS2[i - 1]) * dt
        }
        let trendRadius = max(2, Int(sampleRateHz * 1.5))
        let vTrend = Self.doublePassMovingAverage(vRaw, radius: trendRadius)
        var v = [Double](repeating: 0, count: n)
        for i in 0..<n { v[i] = vRaw[i] - vTrend[i] }

        var dRaw = [Double](repeating: 0, count: n)
        for i in 1..<n {
            dRaw[i] = decay * dRaw[i - 1] + 0.5 * (v[i] + v[i - 1]) * dt
        }
        let dTrend = Self.doublePassMovingAverage(dRaw, radius: trendRadius)
        var d = [Double](repeating: 0, count: n)
        for i in 0..<n { d[i] = dRaw[i] - dTrend[i] }
        return (v, d)
    }

    static func percentile(_ sorted: [Double], _ q: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        let clamped = max(0.0, min(1.0, q))
        let pos = clamped * Double(sorted.count - 1)
        let lo = Int(pos.rounded(.down))
        let hi = min(sorted.count - 1, lo + 1)
        let frac = pos - Double(lo)
        return sorted[lo] + (sorted[hi] - sorted[lo]) * frac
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

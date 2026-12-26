import Foundation
#if canImport(CoreML)
import CoreML
#endif

/// BOJI Q1.0 v2 多类 TinyHAR 端侧推理结果（支持 8 类动作原型概率 + 活跃度双输出）。
struct BojiQ2NeuralInference: Equatable, Sendable {
    var activeProbability: Double
    /// 8 类概率分布（0=静息/非训练, 1=curlArc, 2=armRaise, 3=extensionArc, 4=verticalPress, 5=horizontalPress, 6=pullRow, 7=lowerCompound）；旧版单输出模型为空。
    var classProbabilities: [Double]
    var predictedClassIndex: Int
}

/// BOJI Q1.0 v2 动作门控综合评估结果：融合 8 类神经网络验证、动作原型一致性与物理抗干扰否决。
struct BojiQ2ActivityAssessment: Equatable, Sendable {
    var activeProbability: Double
    var isArchetypeCompatible: Bool
    var compatibleClassMass: Double
    var predictedClassIndex: Int?
    var usedNeuralModel: Bool
    var isHardVetoed: Bool
}

// MARK: - BOJI Q1.0 TinyHAR 端侧分段与多类动作验证模型（Core ML NeuralNetwork + 物理抗干扰双保险）
//
// 模型接口（输入/输出契约严格锁定）：
// - 模型文件：`BojiQ1Segmenter.mlmodel`（Xcode 编译为 `BojiQ1Segmenter.mlmodelc`，兼容旧名 `BojiSetSegmenter.mlmodelc`）
// - 输入 `imu`：MLMultiArray，Float32，shape = [1, 6, 100]（2 秒 @ 50Hz）。
//   通道顺序 ax, ay, az, gx, gy, gz；加速度单位 g、含重力（CMDeviceMotion 的 userAcceleration + gravity），
//   角速度单位 rad/s（rotationRate），设备坐标系；旋转不变物理特征提取与归一化均内置在模型图内。
// - 输出 `p_active`：MLMultiArray（shape [1] 或 [1, 1]）或 Double，这 2 秒处在一组动作当中的概率 0...1。
// - 输出 `class_probs`（可选，v2 模型内置）：MLMultiArray（shape [1, 8]），8 类动作原型概率分布。
final class BojiSetSegmenter {
    static let windowLength = 100

    #if canImport(CoreML)
    private let model: MLModel?
    private let lock = NSLock()
    #endif

    init(bundle: Bundle = .main) {
        #if canImport(CoreML)
        let url = bundle.url(forResource: "BojiQ1Segmenter", withExtension: "mlmodelc")
            ?? bundle.url(forResource: "BojiSetSegmenter", withExtension: "mlmodelc")
        if let url,
           let loaded = try? MLModel(contentsOf: url),
           Self.interfaceMatches(loaded) {
            model = loaded
        } else {
            model = nil
        }
        #endif
    }

    static var isBundledNeuralModelPresent: Bool {
        #if canImport(CoreML)
        return Bundle.main.url(forResource: "BojiQ1Segmenter", withExtension: "mlmodelc") != nil
            || Bundle.main.url(forResource: "BojiSetSegmenter", withExtension: "mlmodelc") != nil
        #else
        return false
        #endif
    }

    var isAvailable: Bool {
        #if canImport(CoreML)
        return model != nil
        #else
        return false
        #endif
    }

    #if canImport(CoreML)
    /// 接口不对（名字 / 形状）就当没有模型，不让一个导错的模型把识别弄坏。
    private static func interfaceMatches(_ model: MLModel) -> Bool {
        let inputs = model.modelDescription.inputDescriptionsByName
        let outputs = model.modelDescription.outputDescriptionsByName
        guard let imu = inputs["imu"], let shape = imu.multiArrayConstraint?.shape.map(\.intValue),
              shape == [1, 6, windowLength], outputs["p_active"] != nil else { return false }
        return true
    }
    #endif

    /// 执行一次端侧 TinyHAR 推理，同时读取活跃概率 `p_active` 与 8 类原型概率 `class_probs`。
    func infer(_ window: [BojiSenseMotionSample]) -> BojiQ2NeuralInference? {
        #if canImport(CoreML)
        guard let model, window.count >= Self.windowLength else { return nil }
        let recent = Array(window.suffix(Self.windowLength))
        lock.lock()
        defer { lock.unlock() }
        guard let array = try? MLMultiArray(shape: [1, 6, NSNumber(value: Self.windowLength)], dataType: .float32) else { return nil }
        for (i, s) in recent.enumerated() {
            let values = [s.ax, s.ay, s.az, s.gx, s.gy, s.gz]
            for (c, v) in values.enumerated() {
                array[[0, NSNumber(value: c), NSNumber(value: i)]] = NSNumber(value: Float(v.isFinite ? v : 0))
            }
        }
        guard let provider = try? MLDictionaryFeatureProvider(dictionary: ["imu": MLFeatureValue(multiArray: array)]),
              let output = try? model.prediction(from: provider),
              let feature = output.featureValue(for: "p_active") else { return nil }
        let rawActive: Double
        if let multi = feature.multiArrayValue, multi.count > 0 {
            rawActive = multi[0].doubleValue
        } else {
            rawActive = feature.doubleValue
        }
        guard rawActive.isFinite else { return nil }
        let activeP = max(0.0, min(1.0, rawActive))

        var classProbs: [Double] = []
        var bestIdx = activeP >= 0.5 ? 1 : 0
        if let clsFeature = output.featureValue(for: "class_probs"),
           let clsMulti = clsFeature.multiArrayValue,
           clsMulti.count >= 8 {
            classProbs.reserveCapacity(8)
            var bestVal = -1.0
            for idx in 0..<8 {
                let p = clsMulti[idx].doubleValue
                let clamped = p.isFinite ? max(0.0, min(1.0, p)) : 0.0
                classProbs.append(clamped)
                if clamped > bestVal {
                    bestVal = clamped
                    bestIdx = idx
                }
            }
        }
        return BojiQ2NeuralInference(
            activeProbability: activeP,
            classProbabilities: classProbs,
            predictedClassIndex: bestIdx
        )
        #else
        return nil
        #endif
    }

    /// 最近 2 秒处在一组动作当中的概率；没有模型、样本不够或推理失败时返回 nil（调用方照旧用规则）。
    func activeProbability(_ window: [BojiSenseMotionSample]) -> Double? {
        infer(window)?.activeProbability
    }

    /// BOJI Q1.0 v2 联合门控评估：
    /// 结合物理防抖（抬腕看表、低能静息、敲击尖峰因子）、8 类 TinyHAR 动作原型验证与个人重力朝向指纹。
    func q2ActivityAssessment(
        _ window: [BojiSenseMotionSample],
        context: BojiExerciseKinematicContext,
        personalTemplate: BojiQ1PersonalTemplate?
    ) -> BojiQ2ActivityAssessment? {
        guard window.count >= 50 else { return nil }
        if BojiMotionFamilyClassifier.isWatchGlanceBurst(samples: window) {
            return BojiQ2ActivityAssessment(
                activeProbability: 0.06,
                isArchetypeCompatible: false,
                compatibleClassMass: 0,
                predictedClassIndex: 0,
                usedNeuralModel: false,
                isHardVetoed: true
            )
        }
        let accelRMS = sqrt(window.map { pow($0.dynamicAccelMagnitude, 2) }.reduce(0, +) / Double(window.count))
        let gyroRMS = sqrt(window.map { pow($0.gyroMagnitude, 2) }.reduce(0, +) / Double(window.count))
        if accelRMS < 0.065 && gyroRMS < 0.24 {
            return BojiQ2ActivityAssessment(
                activeProbability: 0.04,
                isArchetypeCompatible: false,
                compatibleClassMass: 0,
                predictedClassIndex: 0,
                usedNeuralModel: false,
                isHardVetoed: true
            )
        }
        // 高频单次冲击（走路脚步 / 拍手 / 磕碰哑铃）：高尖峰因子 + 低角速度直接否决
        let peakAccel = window.map(\.dynamicAccelMagnitude).max() ?? 0
        let crestFactor = accelRMS > 1e-4 ? peakAccel / accelRMS : 0
        if crestFactor > 4.8 && gyroRMS < 0.65 {
            return BojiQ2ActivityAssessment(
                activeProbability: 0.10,
                isArchetypeCompatible: false,
                compatibleClassMass: 0,
                predictedClassIndex: 0,
                usedNeuralModel: false,
                isHardVetoed: true
            )
        }

        if let ml = infer(window) {
            var activeP = ml.activeProbability
            let hasMultiClass = ml.classProbabilities.count == 8
            let compatSet = context.archetype.compatibleNeuralIndices
            let compatMass: Double = {
                guard hasMultiClass else { return activeP }
                var sum = 0.0
                for idx in compatSet where idx >= 0 && idx < ml.classProbabilities.count {
                    sum += ml.classProbabilities[idx]
                }
                return sum
            }()
            var isCompat: Bool = {
                guard hasMultiClass, context.archetype != .genericLinear else { return true }
                if compatSet.contains(ml.predictedClassIndex) { return true }
                return compatMass >= 0.22
            }()
            var vetoed = false
            if let tpl = personalTemplate, tpl.sampleCount >= 2, tpl.meanGravity.count == 3,
               let liveGrav = BojiMotionFamilyClassifier.meanGravity(samples: window),
               context.expectedFamily != .cardioRhythm {
                let cosSim = BojiQ1PersonalTemplateExtractor.gravityCosineSimilarity(liveGrav, tpl.meanGravity)
                if cosSim < -0.20 {
                    activeP = min(activeP * 0.40, 0.16)
                    isCompat = false
                    vetoed = true
                }
            }
            return BojiQ2ActivityAssessment(
                activeProbability: activeP,
                isArchetypeCompatible: isCompat,
                compatibleClassMass: compatMass,
                predictedClassIndex: hasMultiClass ? ml.predictedClassIndex : nil,
                usedNeuralModel: true,
                isHardVetoed: vetoed
            )
        }

        // 无 Core ML 兜底路径：叠加个人重力朝向指纹
        if let tpl = personalTemplate, tpl.sampleCount >= 2, tpl.meanGravity.count == 3,
           let liveGrav = BojiMotionFamilyClassifier.meanGravity(samples: window),
           context.expectedFamily != .cardioRhythm {
            let cosSim = BojiQ1PersonalTemplateExtractor.gravityCosineSimilarity(liveGrav, tpl.meanGravity)
            if cosSim < -0.15 {
                return BojiQ2ActivityAssessment(
                    activeProbability: 0.14,
                    isArchetypeCompatible: false,
                    compatibleClassMass: 0,
                    predictedClassIndex: nil,
                    usedNeuralModel: false,
                    isHardVetoed: true
                )
            }
            if cosSim >= 0.72 && (accelRMS >= 0.09 || gyroRMS >= 0.34) {
                return BojiQ2ActivityAssessment(
                    activeProbability: min(0.88, 0.56 + (cosSim - 0.72) * 0.95),
                    isArchetypeCompatible: true,
                    compatibleClassMass: 0.70,
                    predictedClassIndex: nil,
                    usedNeuralModel: false,
                    isHardVetoed: false
                )
            }
        }
        return nil
    }

    /// BOJI Q1.0 统一做组活动度评估（保留旧签名，内部委托给 v2 评估引擎）。
    func q1ActivityProbability(
        _ window: [BojiSenseMotionSample],
        expectedFamily: BojiMotionFamily,
        personalTemplate: BojiQ1PersonalTemplate?
    ) -> Double? {
        let ctx = BojiExerciseKinematicContext.infer(
            exerciseName: "",
            muscle: "",
            targetWeightKg: 0,
            targetReps: 0,
            expectedFamily: expectedFamily
        )
        return q2ActivityAssessment(window, context: ctx, personalTemplate: personalTemplate)?.activeProbability
    }
}

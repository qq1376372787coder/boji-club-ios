import Foundation
#if canImport(CoreML)
import CoreML
#endif

struct BojiMotionClassificationResult: Equatable, Sendable {
    var family: BojiMotionFamily
    var confidence: Double
    var usedCoreML: Bool
}

/// Phase 3 端侧轻量 6 动作族 + 静息噪声分类器：
/// 优先调用 Xcode 编译进主包的 `BojiSenseClassifier.mlmodelc`（Create ML 活动分类器），
/// 并融合传感器能量门控与生物力学主轴先验，彻底抑制走动/喝水/摘表误判。
final class BojiMotionFamilyClassifier {
    #if canImport(CoreML)
    private let coreMLModel: MLModel?

    /// 保留下来的 LSTM 隐状态，以及它覆盖到的**最后一个样本的时间戳**（状态边界）。
    ///
    /// 旧实现用「调用次数」推进状态（`samplesSinceStateStep >= 10`），但 `classify`
    /// 现在每 25 个样本（0.5 秒）才被调用一次，于是隐状态实际每 5 秒才推进一步，
    /// 而窗口每次只滑 25 帧 —— 状态与数据严重错配。
    /// 现在改成按**实际经过的样本数**判定：只有当窗口正好接在这段状态的边界之后
    /// （窗口相对该状态整体前进了「一个窗口长度」= 100 样本 = 2 秒 @50Hz）时才复用它。
    private var pendingState: MLMultiArray?
    private var pendingStateBoundaryT: TimeInterval?

    /// 复用的全零初始状态，避免每次推理重新分配。
    private var zeroState: MLMultiArray?

    private let lock = NSLock()
    #endif

    init(bundle: Bundle = .main) {
        #if canImport(CoreML)
        if let url = bundle.url(forResource: "BojiSenseClassifier", withExtension: "mlmodelc"),
           let loaded = try? MLModel(contentsOf: url) {
            self.coreMLModel = loaded
        } else {
            self.coreMLModel = nil
        }
        #endif
    }

    var isCoreMLAvailable: Bool {
        #if canImport(CoreML)
        return coreMLModel != nil
        #else
        return false
        #endif
    }

    func classify(samples: [BojiSenseMotionSample], expectedFamily: BojiMotionFamily) -> BojiMotionClassificationResult {
        guard samples.count >= 25 else {
            return BojiMotionClassificationResult(family: .nonExerciseRest, confidence: 0.9, usedCoreML: false)
        }

        // 先做物理底噪门槛：几乎不动（例如看手机、站着喘气）直接判定非训练静息，省电且绝不误触
        let accelRMS = sqrt(samples.map { pow($0.dynamicAccelMagnitude, 2) }.reduce(0, +) / Double(samples.count))
        let gyroRMS = sqrt(samples.map { pow($0.gyroMagnitude, 2) }.reduce(0, +) / Double(samples.count))
        if accelRMS < 0.08 && gyroRMS < 0.30 {
            return BojiMotionClassificationResult(family: .nonExerciseRest, confidence: 0.92, usedCoreML: false)
        }

        #if canImport(CoreML)
        if let model = coreMLModel, samples.count >= 100,
           let coreResult = runCoreML(model: model, window: Array(samples.suffix(100)), stepState: true) {
            // 计划限定融合：若 CoreML 给出明确休息干扰类且置信度高，直接拒识
            if coreResult.family == .nonExerciseRest && coreResult.confidence >= 0.55 {
                return coreResult
            }
            // BUILD188 #10：原来模型没把握时直接返回「计划里的动作族」、置信度还抬到 0.58，等于按计划猜。
            // 现在如实返回模型的结果（分组只看周期和能量，不受这里影响；这个结果只用于上报和飞轮数据）。
            return coreResult
        }
        #endif

        // 确定性生物力学特征分类（Simulator / 无 CoreML 上下文回退）
        let predicted = classifyHeuristically(samples: samples, accelRMS: accelRMS, gyroRMS: gyroRMS, expected: expectedFamily)
        return predicted
    }

    private func classifyHeuristically(
        samples: [BojiSenseMotionSample],
        accelRMS: Double,
        gyroRMS: Double,
        expected: BojiMotionFamily
    ) -> BojiMotionClassificationResult {
        let axVar = variance(samples.map(\.ax))
        let ayVar = variance(samples.map(\.ay))
        let gxVar = variance(samples.map(\.gx))

        if expected == .cardioRhythm || (accelRMS > 0.42 && gyroRMS > 1.0) {
            return BojiMotionClassificationResult(family: .cardioRhythm, confidence: 0.84, usedCoreML: false)
        }
        if gxVar > 1.4 && accelRMS < 0.45 {
            return BojiMotionClassificationResult(family: .armIsolation, confidence: 0.80, usedCoreML: false)
        }
        if axVar > ayVar * 1.4 && expected == .horizontalPull {
            return BojiMotionClassificationResult(family: .horizontalPull, confidence: 0.78, usedCoreML: false)
        }
        if expected == .lowerHold && accelRMS >= 0.10 {
            return BojiMotionClassificationResult(family: .lowerHold, confidence: 0.75, usedCoreML: false)
        }
        // BUILD188 #10：规则认不出时只是沿用计划先验，置信度不超过 0.5，不冒充「识别结果」。
        return BojiMotionClassificationResult(
            family: expected,
            confidence: min(0.5, 0.3 + accelRMS * 0.3),
            usedCoreML: false
        )
    }

    private func variance(_ vals: [Double]) -> Double {
        guard !vals.isEmpty else { return 0 }
        let m = vals.reduce(0, +) / Double(vals.count)
        return vals.map { pow($0 - m, 2) }.reduce(0, +) / Double(vals.count)
    }

    #if canImport(CoreML)
    /// 窗口的平均采样间隔（秒）。用首尾时间戳求平均，容忍个别抖动帧。
    private static func sampleInterval(of window: [BojiSenseMotionSample]) -> TimeInterval? {
        guard window.count >= 2 else { return nil }
        let span = window[window.count - 1].t - window[0].t
        guard span > 0 else { return nil }
        return span / Double(window.count - 1)
    }

    /// 本次推理要用的 `stateIn`，以及旧状态是否作废。
    private enum StateInPlan {
        /// 复用保留下来的隐状态（状态与窗口严格对齐），旧状态同时作废。
        case reuse(MLMultiArray)
        /// 用全零状态做一次独立窗口推理。`keepPending` 为 true 表示旧状态还要留着，
        /// 等一个与它对齐的窗口。
        case cold(keepPending: Bool)
    }

    /// 按「实际经过的样本数」决定是否复用隐状态。
    ///
    /// 判定：设状态边界为 `boundaryT`（这段状态覆盖到的最后一个样本），当前窗口首帧为 `windowStartT`，
    /// 采样间隔为 `dt`。
    /// - `gap ≈ 1`（窗口首帧正好是边界之后的第 1 帧）→ 说明窗口相对这段状态整体前进了
    ///   「一个窗口长度」，LSTM 继续往下走正好衔接上，**零重叠**，可以复用。
    /// - `gap` 在 `(-窗口长度, 1)` 之间 → 窗口还没走到对齐点，旧状态继续留着等。
    /// - `gap >= 1.5` → 窗口已经越过对齐点，旧状态永远等不到对齐，作废。
    /// - `gap < -窗口长度` → 时间戳回退（重新开始一段训练）或长时间断流，旧状态作废。
    ///
    /// 不对齐时用全零状态做独立窗口推理，而不是沿用一个错位的状态：错位状态会让 LSTM
    /// 把窗口里已经被摘要过的帧再吃一遍（重复计数），比冷启动更糟。
    private func planStateIn(window: [BojiSenseMotionSample], stepState: Bool) -> StateInPlan {
        guard stepState, let pending = pendingState, let boundaryT = pendingStateBoundaryT,
              let dt = Self.sampleInterval(of: window), dt > 0 else {
            return .cold(keepPending: false)
        }
        let gapSamples = (window[0].t - boundaryT) / dt
        if abs(gapSamples - 1.0) < 0.5 {
            return .reuse(pending)
        }
        if gapSamples >= 1.5 || gapSamples < -Double(window.count) {
            return .cold(keepPending: false)
        }
        return .cold(keepPending: true)
    }

    private func makeZeroState() throws -> MLMultiArray {
        if let zeroState { return zeroState }
        let arr = try MLMultiArray(shape: [400], dataType: .double)
        for i in 0..<400 { arr[i] = 0 }
        zeroState = arr
        return arr
    }

    private func runCoreML(model: MLModel, window: [BojiSenseMotionSample], stepState: Bool) -> BojiMotionClassificationResult? {
        guard window.count == 100 else { return nil }
        lock.lock()
        defer { lock.unlock() }
        do {
            let ax = try MLMultiArray(shape: [100], dataType: .double)
            let ay = try MLMultiArray(shape: [100], dataType: .double)
            let az = try MLMultiArray(shape: [100], dataType: .double)
            let gx = try MLMultiArray(shape: [100], dataType: .double)
            let gy = try MLMultiArray(shape: [100], dataType: .double)
            let gz = try MLMultiArray(shape: [100], dataType: .double)

            for (i, s) in window.enumerated() {
                ax[i] = NSNumber(value: s.ax)
                ay[i] = NSNumber(value: s.ay)
                az[i] = NSNumber(value: s.az)
                gx[i] = NSNumber(value: s.gx)
                gy[i] = NSNumber(value: s.gy)
                gz[i] = NSNumber(value: s.gz)
            }

            let plan = planStateIn(window: window, stepState: stepState)
            let stateIn: MLMultiArray
            var keepPending = false
            switch plan {
            case .reuse(let state):
                stateIn = state
            case .cold(let keep):
                stateIn = try makeZeroState()
                keepPending = keep
            }

            let provider = try MLDictionaryFeatureProvider(dictionary: [
                "ax": MLFeatureValue(multiArray: ax),
                "ay": MLFeatureValue(multiArray: ay),
                "az": MLFeatureValue(multiArray: az),
                "gx": MLFeatureValue(multiArray: gx),
                "gy": MLFeatureValue(multiArray: gy),
                "gz": MLFeatureValue(multiArray: gz),
                "stateIn": MLFeatureValue(multiArray: stateIn)
            ])
            let output = try model.prediction(from: provider)
            if stepState, let nextState = output.featureValue(for: "stateOut")?.multiArrayValue {
                if keepPending {
                    // 旧状态还在等一个与自身对齐的窗口：保留它。
                    // 本次新状态的边界比它更靠前，等不到对齐，留着只会错配。
                } else {
                    // 旧状态已被消费或已作废：用这次的新状态接替，边界 = 当前窗口末帧。
                    // 下一段对齐的窗口会落在「再过一个窗长」之后，状态因此按样本数推进。
                    pendingState = nextState
                    pendingStateBoundaryT = window[window.count - 1].t
                }
            }
            let rawLabel = output.featureValue(for: "label")?.stringValue ?? ""
            let probs = output.featureValue(for: "labelProbability")?.dictionaryValue as? [String: Double]
            let conf = probs?[rawLabel] ?? 0.65
            let family = BojiMotionFamily(rawValue: rawLabel) ?? .nonExerciseRest
            return BojiMotionClassificationResult(family: family, confidence: conf, usedCoreML: true)
        } catch {
            return nil
        }
    }
    #endif
}

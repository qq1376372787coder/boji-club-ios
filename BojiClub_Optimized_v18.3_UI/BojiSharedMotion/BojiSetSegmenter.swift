import Foundation
#if canImport(CoreML)
import CoreML
#endif

// MARK: - BUILD188 #10：可选的「在不在做组」分段模型
//
// 现在判断一组开始 / 结束只靠「周期性 + 能量」两条规则。服务端 / 离线训练好分段模型后（见
// 《BUILD188 手表识别联网任务提示词》），把 `BojiSetSegmenter.mlmodel` 拖进手表 target 就会自动启用；
// 没有这个文件时完全走原来的规则，行为不变。
//
// 模型接口（训练方必须严格按这个导出）：
// · 输入 `imu`：MLMultiArray，Float32，shape = [1, 6, 100]（2 秒 @ 50Hz）。
//   通道顺序 ax, ay, az, gx, gy, gz；加速度单位 g、含重力（CMDeviceMotion 的 userAcceleration + gravity），
//   角速度单位 rad/s（rotationRate），设备坐标系，不做归一化（归一化写进模型里）。
// · 输出 `p_active`：MLMultiArray（shape [1] 或 [1, 1]）或 Double，这 2 秒处在一组动作当中的概率 0…1。
final class BojiSetSegmenter {
    static let windowLength = 100

    #if canImport(CoreML)
    private let model: MLModel?
    private let lock = NSLock()
    #endif

    init(bundle: Bundle = .main) {
        #if canImport(CoreML)
        if let url = bundle.url(forResource: "BojiSetSegmenter", withExtension: "mlmodelc"),
           let loaded = try? MLModel(contentsOf: url),
           Self.interfaceMatches(loaded) {
            model = loaded
        } else {
            model = nil
        }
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

    /// 最近 2 秒处在一组动作当中的概率；没有模型、样本不够或推理失败时返回 nil（调用方照旧用规则）。
    func activeProbability(_ window: [BojiSenseMotionSample]) -> Double? {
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
        let value: Double
        if let multi = feature.multiArrayValue, multi.count > 0 {
            value = multi[0].doubleValue
        } else {
            value = feature.doubleValue
        }
        guard value.isFinite else { return nil }
        return max(0, min(1, value))
        #else
        return nil
        #endif
    }
}

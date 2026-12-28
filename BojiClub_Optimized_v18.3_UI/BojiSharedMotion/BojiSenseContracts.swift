import Foundation

/// 50Hz 腕部/耳机运动传感器原始帧（仅包含纯数值，不含位置或身份标识）。
/// BOJI Q1.0 升级：支持重力单位向量 (gvx, gvy, gvz) 与四元数世界坐标系线性加速度 (wx, wy, wz)，
/// 全部可选字段，旧版缓存与单元测试完全向后兼容。
struct BojiSenseMotionSample: Codable, Equatable, Sendable {
    var t: TimeInterval
    var ax: Double
    var ay: Double
    var az: Double
    var gx: Double
    var gy: Double
    var gz: Double
    /// CoreMotion 已剥离 1g 重力的纯线性加速度（userAcceleration）。
    /// 可选字段：旧版缓存 / 单元测试不传时自动回退到 `(ax, ay, az)`，完全向后兼容。
    var ux: Double? = nil
    var uy: Double? = nil
    var uz: Double? = nil
    /// BOJI Q1.0：归一化重力向量（设备坐标系，经左右手佩戴镜像归一化后，用于姿态指纹区分推举/卧推/弯举/划船）。
    var gvx: Double? = nil
    var gvy: Double? = nil
    var gvz: Double? = nil
    /// BOJI Q1.0：经四元数旋转到世界/重力对齐坐标系的线性加速度（wz 恒为真实竖直向上加速度）。
    var wx: Double? = nil
    var wy: Double? = nil
    var wz: Double? = nil

    /// 优先使用去重力后的纯线性合加速度，避免手腕旋转时 1g 重力分量串入及全波整流倍频。
    var dynamicAccelMagnitude: Double {
        if let ux, let uy, let uz {
            return sqrt(ux * ux + uy * uy + uz * uz)
        }
        let total = sqrt(ax * ax + ay * ay + az * az)
        return abs(total - 1.0)
    }

    /// 优先返回纯线性加速度向量，供 PCA 主轴提取与有符号周期分析使用。
    var linearAccelVector: (Double, Double, Double) {
        if let ux, let uy, let uz {
            return (ux, uy, uz)
        }
        return (ax, ay, az)
    }

    /// BOJI Q1.0：优先返回世界/重力对齐坐标系下的线性加速度向量，手腕翻转不丢失空间方向。
    var worldLinearAccelVector: (Double, Double, Double) {
        if let wx, let wy, let wz {
            return (wx, wy, wz)
        }
        return linearAccelVector
    }

    /// BOJI Q1.0：重力单位向量（若未显式传入且有 ux/uy/uz，则由 total - user 自动还原）。
    var gravityVector: (Double, Double, Double)? {
        if let gvx, let gvy, let gvz {
            return (gvx, gvy, gvz)
        }
        if let ux, let uy, let uz {
            let rx = ax - ux, ry = ay - uy, rz = az - uz
            let n = sqrt(rx * rx + ry * ry + rz * rz)
            if n > 0.25 { return (rx / n, ry / n, rz / n) }
        }
        return nil
    }

    /// BOJI Q1.0：真实竖直向上线性加速度分量（优先取世界系 wz，其次按 -dot(u, gravity) 投影）。
    var verticalAccel: Double? {
        if let wz { return wz }
        if let ux, let uy, let uz, let g = gravityVector {
            // CoreMotion 中重力指向地心 (-g)，因此与重力反向投影即为竖直向上加速度。
            return -(ux * g.0 + uy * g.1 + uz * g.2)
        }
        return nil
    }

    var gyroMagnitude: Double {
        sqrt(gx * gx + gy * gy + gz * gz)
    }
}

/// BOJI Q1.0 运动坐标系变换内核：四元数旋转到重力对齐世界坐标系 + 左右手/表冠方向镜像归一化。
enum BojiQ1MotionTransform {
    /// 使用单位四元数 (qx, qy, qz, qw) 将设备系线性加速度旋转到世界坐标系（Z 轴竖直向上）。
    static func rotateToWorld(
        ux: Double, uy: Double, uz: Double,
        qx: Double, qy: Double, qz: Double, qw: Double
    ) -> (wx: Double, wy: Double, wz: Double) {
        let tx = 2.0 * (qy * uz - qz * uy)
        let ty = 2.0 * (qz * ux - qx * uz)
        let tz = 2.0 * (qx * uy - qy * ux)
        let wx = ux + qw * tx + (qy * tz - qz * ty)
        let wy = uy + qw * ty + (qz * tx - qx * tz)
        let wz = uz + qw * tz + (qx * ty - qy * tx)
        return (wx, wy, wz)
    }

    /// 归一化设备系重力向量，并按右手佩戴做 X 轴镜像，确保左右手佩戴的姿态指纹一致。
    static func normalizedGravity(gx: Double, gy: Double, gz: Double, isRightWrist: Bool) -> (Double, Double, Double) {
        let len = max(1e-6, sqrt(gx * gx + gy * gy + gz * gz))
        let signX = isRightWrist ? -1.0 : 1.0
        return (signX * gx / len, gy / len, gz / len)
    }
}

/// BOJI Q1.0 模型统一身份标识（iOS / watchOS 共用单一事实源）。
enum BojiQ1ModelIdentity {
    static let name = "BOJI Q1.0"
    static let displayTitle = "BOJI Q1.0 动作识别模型"
    static let shortTitle = "BOJI Q1.0"
    static let engineVersion = "2.0.0"
    static let archetypeCount = 32
    static let capabilitiesSummary = "多类 TinyHAR 动作验证  生物力学行程计次  个人发力指纹"
}

/// BOJI Q1.0 v2 精细生物力学动作原型：
/// 决定物理计次主通道（前臂重力倾角 vs 世界系竖直位移积分 vs 水平主轴位移）与绝对物理行程底线，
/// 并与 8 类多分类 TinyHAR Core ML 输出 `class_probs` 严格索引对齐。
enum BojiKinematicArchetype: String, Codable, CaseIterable, Equatable, Sendable {
    case curlArc          // class 1: 弯举类（前臂重力倾角大摆幅）
    case armRaise         // class 2: 侧平举 / 前平举 / 俯身飞鸟（抬臂倾角大摆幅）
    case extensionArc     // class 3: 绳索下压 / 颈后臂屈伸 / 仰卧臂屈伸 / 俯身臂屈伸（前臂倾角大摆幅）
    case verticalPress    // class 4: 推肩 / 推举（世界系竖直位移 + 双向速度积分）
    case horizontalPress  // class 5: 卧推 / 推胸（世界系/主轴位移 + 双向速度积分）
    case plantedPress     // class 5: 俯卧撑 / 双杠臂屈伸（手掌固定支撑，前臂俯仰角摆幅）
    case pullRow          // class 6: 高位下拉 / 引体 / 坐姿划船 / 哑铃划船 / 面拉（主轴位移 + 倾角协同）
    case lowerCompound    // class 7: 深蹲 / 弓步 / 硬拉 / 壶铃摆（世界系竖直位移 + 双向速度积分）
    case genericLinear    // 通用兜底（未知自定义动作或未传上下文时）

    /// 对应 8 类 TinyHAR `class_probs` 向量中的索引（0 = nonExerciseRest）。
    var neuralClassIndex: Int? {
        switch self {
        case .curlArc: return 1
        case .armRaise: return 2
        case .extensionArc: return 3
        case .verticalPress: return 4
        case .horizontalPress, .plantedPress: return 5
        case .pullRow: return 6
        case .lowerCompound: return 7
        case .genericLinear: return nil
        }
    }

    /// 与当前原型兼容的神经网络动作类索引集合（覆盖相似运动学边界，防止边缘动作被误杀）。
    var compatibleNeuralIndices: Set<Int> {
        switch self {
        case .curlArc: return [1, 3]
        case .armRaise: return [2, 1]
        case .extensionArc: return [3, 1, 6]
        case .verticalPress: return [4, 5]
        case .horizontalPress, .plantedPress: return [5, 4]
        case .pullRow: return [6, 3, 7]
        case .lowerCompound: return [7, 6]
        case .genericLinear: return [1, 2, 3, 4, 5, 6, 7]
        }
    }

    /// 是否以「前臂重力倾角（度）」为主物理测量通道。
    var usesGravityTiltChannel: Bool {
        switch self {
        case .curlArc, .armRaise, .extensionArc, .plantedPress: return true
        default: return false
        }
    }

    static func infer(exerciseName: String, muscle: String, expectedFamily: BojiMotionFamily) -> BojiKinematicArchetype {
        let title = exerciseName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if title.isEmpty {
            return fromFamily(expectedFamily)
        }
        // 1. 支撑推类（俯卧撑 / 双杠臂屈伸 / 凳上臂屈伸 / 倒立撑：手掌固定支撑，优先于「腿」「臂屈伸」规则）
        if ["俯卧撑", "双杠臂屈伸", "双杠撑", "凳上臂屈伸", "板凳臂屈伸", "屈臂撑", "倒立撑", "push-up", "push up", "pushup", "handstand push"].contains(where: { title.contains($0) })
            || (title.contains("双杠") && title.contains("臂屈伸"))
            || title == "dip" || title.contains("臂屈伸撑") {
            return .plantedPress
        }
        // 2. 拉背 / 划船类（优先于「臂屈伸架」「卧推式」修饰词，排除「弯举」和「直臂下压」）
        if !title.contains("弯举") && !title.contains("curl") && !title.contains("直臂下压"),
           ["下拉", "引体", "拉背", "划船", "面拉", "pulldown", "pull-down", "pull-up", "pull up", "chin-up", "row", "face pull", "lawnmower"].contains(where: { title.contains($0) }) {
            return .pullRow
        }
        // 3. 弯举弧线类（排除腿弯举）
        if !title.contains("腿") && !title.contains("leg") && !title.contains("腘绳"),
           ["弯举", "curl"].contains(where: { title.contains($0) }) {
            return .curlArc
        }
        // 4. 抬臂 / 飞鸟 / 夹胸宽弧线类（排除卧推和夹胸推）
        if !title.contains("卧推") && !title.contains("夹胸推"),
           ["侧平举", "前平举", "飞鸟", "反向飞鸟", "夹胸", "蝴蝶机", "lateral raise", "front raise", "back fly", "rear delt fly", "pec deck", "fly"].contains(where: { title.contains($0) }) {
            return .armRaise
        }
        // 5. 三头下压 / 臂屈伸 / 直臂下压弧线类
        if ["下压", "三头", "臂屈伸", "kickback", "pushdown", "tricep", "skull crusher", "extension"].contains(where: { title.contains($0) }),
           !title.contains("腿") && !title.contains("leg") && !title.contains("背伸") && !title.contains("back extension") {
            return .extensionArc
        }
        // 6. 水平推胸（卧推 / 推胸 / 夹胸推）
        if ["卧推", "推胸", "夹胸推", "bench press", "chest press", "incline press", "decline press", "floor press"].contains(where: { title.contains($0) }) {
            return .horizontalPress
        }
        // 7. 垂直推举（推肩 / 肩推 / 推举，排除小腿推举/腿推举）
        if !title.contains("腿") && !title.contains("leg"),
           ["推肩", "肩推", "阿诺德", "过头推", "推举", "shoulder press", "overhead press", "military press", "arnold press"].contains(where: { title.contains($0) }) {
            return .verticalPress
        }
        // 8. 下肢复合（深蹲 / 弓步 / 硬拉 / 腿举 / 腿推 / 倒蹬 / 壶铃摆）
        if ["深蹲", "弓步", "箭步", "硬拉", "腿举", "腿推", "倒蹬", "壶铃摆", "高翻", "抓举", "squat", "lunge", "deadlift", "leg press", "kettlebell swing", "swing"].contains(where: { title.contains($0) }) {
            return .lowerCompound
        }
        return fromFamily(expectedFamily)
    }

    static func fromFamily(_ family: BojiMotionFamily) -> BojiKinematicArchetype {
        switch family {
        case .pushPress: return .verticalPress
        case .horizontalPull, .verticalPull: return .pullRow
        case .armIsolation: return .curlArc
        case .lowerHold: return .lowerCompound
        case .cardioRhythm, .nonExerciseRest: return .genericLinear
        }
    }
}

/// 器械物理特性：绳索/固定器械加速度更平滑、轨迹更受约束；自由重量加速度峰更尖锐。
enum BojiExerciseEquipmentKind: String, Codable, Equatable, Sendable {
    case barbell
    case dumbbell
    case cable
    case machine
    case kettlebell
    case bodyweight
    case unknown

    static func infer(exerciseName: String, isBodyweight: Bool = false) -> BojiExerciseEquipmentKind {
        let low = exerciseName.lowercased()
        if ["绳索", "滑轮", "龙门架", "高位下拉", "坐姿划船", "cable", "pulley", "band", "弹力带"].contains(where: { low.contains($0) }) {
            return .cable
        }
        if ["史密斯", "器械", "固定", "smith", "machine", "rack", "hack", "哈克"].contains(where: { low.contains($0) }) {
            return .machine
        }
        if ["壶铃", "kettlebell"].contains(where: { low.contains($0) }) { return .kettlebell }
        if ["哑铃", "dumbbell"].contains(where: { low.contains($0) }) { return .dumbbell }
        if ["杠铃", "曲杆", "ez", "barbell"].contains(where: { low.contains($0) }) { return .barbell }
        if isBodyweight || ["俯卧撑", "引体", "双杠", "自重", "徒手", "pushup", "push-up", "pull-up", "dip"].contains(where: { low.contains($0) }) {
            return .bodyweight
        }
        return .unknown
    }
}

/// BOJI Q1.0 v2 当前组运动学上下文：将「当前是什么动作 + 器械 + 计划重量 + 目标次数」真正接入物理计次与神经网络验证。
struct BojiExerciseKinematicContext: Equatable, Sendable {
    var exerciseName: String
    var archetype: BojiKinematicArchetype
    var equipment: BojiExerciseEquipmentKind
    var targetWeightKg: Double
    var targetReps: Int
    var expectedFamily: BojiMotionFamily

    /// 是否属于高负重低次数力量组（速度更慢、周期更长、稳态控制更强）。
    var isHeavyStrengthLoad: Bool {
        if targetReps > 0 && targetReps <= 6 { return true }
        switch equipment {
        case .barbell, .machine:
            return targetWeightKg >= 55
        case .dumbbell:
            return targetWeightKg >= 20
        case .cable:
            return targetWeightKg >= 45
        default:
            return false
        }
    }

    /// 绳索 / 固定器械动作速度曲线更平滑，位移与速度门槛适度柔和 12%，避免平滑拉背被误杀；
    /// 大重量动作单次速度更慢，速度门槛柔和 12% 并放宽最长单次耗时。
    var strokeFloorScale: Double {
        var scale = 1.0
        if equipment == .cable || equipment == .machine { scale *= 0.88 }
        if isHeavyStrengthLoad { scale *= 0.92 }
        return scale
    }

    var velocityFloorScale: Double {
        var scale = 1.0
        if equipment == .cable || equipment == .machine { scale *= 0.88 }
        if isHeavyStrengthLoad { scale *= 0.85 }
        return scale
    }

    var minCycleSeconds: Double {
        if isHeavyStrengthLoad { return 0.90 }
        if targetReps >= 14 { return 0.55 }
        return archetype == .lowerCompound ? 0.80 : 0.65
    }

    var maxCycleSeconds: Double {
        if isHeavyStrengthLoad { return 7.5 }
        return archetype == .lowerCompound ? 7.0 : 6.5
    }

    static func infer(
        exerciseName: String,
        muscle: String,
        targetWeightKg: Double,
        targetReps: Int,
        isBodyweight: Bool = false,
        expectedFamily: BojiMotionFamily
    ) -> BojiExerciseKinematicContext {
        BojiExerciseKinematicContext(
            exerciseName: exerciseName,
            archetype: BojiKinematicArchetype.infer(exerciseName: exerciseName, muscle: muscle, expectedFamily: expectedFamily),
            equipment: BojiExerciseEquipmentKind.infer(exerciseName: exerciseName, isBodyweight: isBodyweight),
            targetWeightKg: max(0, targetWeightKg),
            targetReps: max(0, targetReps),
            expectedFamily: expectedFamily
        )
    }
}

/// BOJI Q1.0 单动作个人熟悉度分级。
enum BojiQ1FamiliarityLevel: Int, Codable, Equatable, Sendable {
    case universal = 0
    case learning = 1
    case locked = 2

    var title: String {
        switch self {
        case .universal: return "通用先验"
        case .learning: return "学习中"
        case .locked: return "专属指纹"
        }
    }
}

/// BOJI Q1.0 单动作端侧个人发力指纹模板（约 300B，支持手机与手表双向同步、完全离线推理）。
struct BojiQ1PersonalTemplate: Codable, Equatable, Identifiable, Sendable {
    var id: String { exerciseKey }
    var exerciseKey: String
    var exerciseName: String
    var sampleCount: Int
    /// 24 点归一化单次动作标准波形指纹（零均值、单位方差，用于同动作后续组 DTW/互相关匹配）。
    var waveformSignature: [Double]
    /// 3 维手腕重力均值单位向量 [gx, gy, gz]，用于验证发力姿态方向并抑制走动/看表误触。
    var meanGravity: [Double]
    /// 竖直做功占比（0...1），自动区分垂直推拉与水平推拉。
    var verticalDominance: Double
    /// 个人自然单次动作周期（秒）。
    var medianCycleSeconds: Double
    var minCycleSeconds: Double
    var maxCycleSeconds: Double
    /// 闭环自校准波峰显著性倍率（0.65...1.45）：用户调低次数自动抬高门槛，调高次数自动放宽门槛。
    var prominenceCalibration: Double
    var updatedAt: Date

    var familiarity: BojiQ1FamiliarityLevel {
        if sampleCount >= 3 { return .locked }
        if sampleCount >= 1 { return .learning }
        return .universal
    }

    var familiarityProgress: Double {
        min(1.0, Double(sampleCount) / 3.0)
    }

    /// 结合个人发力指纹微调后的计次参数。
    func calibratedParameters(from base: BojiRepCounterParameters) -> BojiRepCounterParameters {
        var p = base.sanitized
        let factor = max(0.65, min(1.45, prominenceCalibration))
        p.prominenceRatio = max(0.16, min(0.62, p.prominenceRatio * factor))
        if medianCycleSeconds >= 0.6 && medianCycleSeconds <= 6.5 {
            p.minCycleSeconds = max(0.45, min(p.minCycleSeconds, medianCycleSeconds * 0.48))
            p.maxCycleSeconds = max(p.maxCycleSeconds, min(8.5, medianCycleSeconds * 2.35))
        }
        return p.sanitized
    }
}

/// BOJI Q1.0 动作统计与个人发力指纹统一键（位于 BojiSharedMotion/BojiSenseContracts，iOS / watchOS / 单测全 Target 共用）。
enum BojiSenseExerciseKey {
    /// 有动作库 id 用 id；没有（自定义动作、旧记录）用规整后的名字。
    static func make(libraryID: String?, name: String) -> String {
        if let libraryID, !libraryID.isEmpty { return "lib:" + libraryID }
        return "name:" + normalize(name)
    }

    static func normalize(_ name: String) -> String {
        String(name.lowercased().filter { $0.isLetter || $0.isNumber })
    }
}

/// BOJI Q1.0 端侧个人发力指纹库（纯 Foundation，iOS 与 watchOS 共用，按账号隔离存储，离线毫秒级读写）。
final class BojiQ1PersonalTemplateStore: @unchecked Sendable {
    static let shared = BojiQ1PersonalTemplateStore()

    private let lock = NSLock()
    private let legacyStorageKey = "boji.q1.personalTemplates.v1"
    private let maxTemplates = 96
    private var activeOwnerID: Int? = nil
    private var templatesByKey: [String: BojiQ1PersonalTemplate] = [:]

    private init() {
        loadLocked()
    }

    private func storageKey(for owner: Int?) -> String {
        if let owner { return "boji.q1.personalTemplates.v1.\(owner)" }
        return "boji.q1.personalTemplates.v1.guest"
    }

    /// 绑定当前登录账号（切换账号时自动隔离个人动作指纹，首次绑定非空账号时平滑迁移历史全局指纹）。
    func bind(owner: Int?) {
        lock.lock()
        defer { lock.unlock() }
        guard owner != activeOwnerID else { return }
        activeOwnerID = owner
        loadLocked()
    }

    private func loadLocked() {
        let key = storageKey(for: activeOwnerID)
        if let data = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode([String: BojiQ1PersonalTemplate].self, from: data) {
            templatesByKey = decoded
            return
        }
        // 平滑迁移旧版未分账号键（仅迁移一次）
        if let legacy = UserDefaults.standard.data(forKey: legacyStorageKey),
           let decoded = try? JSONDecoder().decode([String: BojiQ1PersonalTemplate].self, from: legacy),
           !decoded.isEmpty {
            templatesByKey = decoded
            UserDefaults.standard.set(legacy, forKey: key)
            UserDefaults.standard.removeObject(forKey: legacyStorageKey)
            return
        }
        templatesByKey = [:]
    }

    private func saveLocked() {
        if templatesByKey.count > maxTemplates {
            let keep = templatesByKey.values.sorted { $0.updatedAt > $1.updatedAt }.prefix(maxTemplates)
            templatesByKey = Dictionary(uniqueKeysWithValues: keep.map { ($0.exerciseKey, $0) })
        }
        let key = storageKey(for: activeOwnerID)
        if let data = try? JSONEncoder().encode(templatesByKey) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    func template(forKey key: String) -> BojiQ1PersonalTemplate? {
        lock.lock()
        defer { lock.unlock() }
        return templatesByKey[key]
    }

    func template(libraryID: String?, exerciseName: String) -> BojiQ1PersonalTemplate? {
        let key = BojiSenseExerciseKey.make(libraryID: libraryID, name: exerciseName)
        if let hit = template(forKey: key) { return hit }
        let fallbackKey = BojiSenseExerciseKey.make(libraryID: nil, name: exerciseName)
        return fallbackKey == key ? nil : template(forKey: fallbackKey)
    }

    func allTemplates() -> [BojiQ1PersonalTemplate] {
        lock.lock()
        defer { lock.unlock() }
        return templatesByKey.values.sorted {
            if $0.sampleCount != $1.sampleCount { return $0.sampleCount > $1.sampleCount }
            return $0.updatedAt > $1.updatedAt
        }
    }

    var learnedCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return templatesByKey.count
    }

    var lockedCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return templatesByKey.values.filter { $0.familiarity == .locked }.count
    }

    func upsert(_ template: BojiQ1PersonalTemplate) {
        lock.lock()
        templatesByKey[template.exerciseKey] = template
        saveLocked()
        lock.unlock()
    }

    func remove(forKey key: String) {
        lock.lock()
        templatesByKey.removeValue(forKey: key)
        saveLocked()
        lock.unlock()
    }

    func removeAll() {
        lock.lock()
        templatesByKey.removeAll()
        saveLocked()
        lock.unlock()
    }
}

/// 将动作库 200+ 变式折叠成 6 个生物力学动作族 + 1 个非训练干扰负类。
enum BojiMotionFamily: String, Codable, CaseIterable, Identifiable, Sendable {
    case pushPress
    case horizontalPull
    case verticalPull
    case armIsolation
    case lowerHold
    case cardioRhythm
    case nonExerciseRest

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .pushPress: return "推举动作族"
        case .horizontalPull: return "水平拉动作族"
        case .verticalPull: return "垂直拉动作族"
        case .armIsolation: return "上肢孤立族"
        case .lowerHold: return "下肢握持稳态族"
        case .cardioRhythm: return "有氧高频节律族"
        case .nonExerciseRest: return "走动/喝水等干扰项"
        }
    }

    var shortBadge: String {
        switch self {
        case .pushPress: return "推举"
        case .horizontalPull: return "划船"
        case .verticalPull: return "下拉"
        case .armIsolation: return "弯举/臂"
        case .lowerHold: return "下肢"
        case .cardioRhythm: return "有氧"
        case .nonExerciseRest: return "干扰静息"
        }
    }

    /// 计划限定映射：由当前计划动作名与肌群映射到预期生物力学动作族。
    static func infer(exerciseName: String, muscle: String, isCardio: Bool) -> BojiMotionFamily {
        if isCardio || muscle.contains("有氧") { return .cardioRhythm }
        let title = exerciseName.lowercased()
        if ["下拉", "引体", "拉背", "pulldown", "pull-up", "pull up", "chin"].contains(where: { title.contains($0) }) {
            return .verticalPull
        }
        if ["划船", "面拉", "反向飞鸟", "row", "face pull"].contains(where: { title.contains($0) }) {
            return .horizontalPull
        }
        if ["弯举", "臂屈伸", "下压", "侧平举", "前平举", "飞鸟", "夹胸", "curl", "tricep", "fly", "raise", "extension"].contains(where: { title.contains($0) }) {
            return .armIsolation
        }
        if ["卧推", "推胸", "推举", "肩推", "俯卧撑", "臂屈伸撑", "press", "push-up", "push up", "dip"].contains(where: { title.contains($0) }) {
            return .pushPress
        }
        if ["深蹲", "硬拉", "腿举", "弓步", "臀桥", "提踵", "squat", "deadlift", "lunge", "thrust"].contains(where: { title.contains($0) })
            || muscle.contains("腿") || muscle.contains("臀") {
            return .lowerHold
        }
        if muscle.contains("胸") || muscle.contains("肩") { return .pushPress }
        if muscle.contains("背") { return .horizontalPull }
        if muscle.contains("手") { return .armIsolation }
        return .pushPress
    }
}

/// BUILD188 #10：Apple Watch 自动识别按动作分三档，宁可少而准。
/// - autoCount 自动计次：手腕动作幅度大、节奏清楚的少数动作，手表数次数（动作由计划决定，不需要识别「是什么动作」）；
/// - autoSet 自动分组：大部分动作，只判断「一组开始、一组结束」，次数按计划、抬手一点确认；
/// - unsupported 不支持：腕部几乎不动的动作（腿举、腿屈伸、静态支撑等），请手动记录；
/// - cardio 有氧：不靠手腕记组，只记心率、时长和消耗。
/// 白名单要靠评测扩充：每个动作 × 至少 10 人 × 3 组，「±1 次以内 ≥ 90%」才放进 autoCount。
enum BojiSenseTier: String, Codable, CaseIterable, Sendable {
    case autoCount
    case autoSet
    case unsupported
    case cardio

    var title: String {
        switch self {
        case .autoCount: return "自动计次"
        case .autoSet: return "自动分组  参考计次"
        case .unsupported: return "请手动记录"
        case .cardio: return "心率与时长"
        }
    }

    var detail: String {
        switch self {
        case .autoCount: return "做完一组，手表自动统计实际完成次数，抬手确认或旋表冠微调。"
        case .autoSet: return "做完一组手表自动震动提醒并给出参考次数，可转表冠快速调整。"
        case .unsupported: return "这个动作手腕几乎不动，手表认不准，请在手机或手表上手动记。"
        case .cardio: return "有氧不靠手腕记组，手表记录心率、时长和消耗。"
        }
    }

    // BUILD191 #7：从「黑名单」改成「白名单」。
    // 原来只排除少数腿部器械 / 静态动作，其余 200 多个动作全部默认「自动分组」，页面看起来什么都能认，
    // 实际上手腕不怎么动的动作（器械夹胸、卷腹、坐姿腿部器械、单侧动作的另一只手……）误报很多。
    // 现在默认「请手动记录」，只有下面两张白名单里的动作才开自动识别；白名单以外的动作要靠评测数据升级
    // （服务端规则 / 个人校准，见 BojiSenseQualityCenter），不再靠默认值「假装支持」。

    /// 自动计次：手腕跟着负重走一条大而清楚的直线 / 弧线，一次一个波峰。
    /// 结合去重力线性加速度 + 相位感知陀螺仪主轴重写后，覆盖双侧高信噪比弯举、推肩、下拉、坐姿划船及双臂孤立平举/下压动作。
    private static let countKeywords = ["哑铃弯举", "杠铃弯举", "曲杆弯举", "锤式弯举", "绳索弯举", "牧师凳弯举",
                                        "哑铃推肩", "杠铃推肩", "坐姿推肩", "站姿推肩", "哑铃肩推", "推举",
                                        "高位下拉", "坐姿划船", "绳索划船",
                                        "侧平举", "前平举", "绳索下压", "三头下压", "直臂下压",
                                        "dumbbell curl", "barbell curl", "hammer curl", "cable curl", "preacher curl",
                                        "shoulder press", "overhead press", "military press", "lat pulldown", "seated row", "cable row",
                                        "lateral raise", "front raise", "tricep pushdown", "cable pushdown", "straight-arm pulldown"]
    /// 命中计次关键字、但不能让手表数次数的情况。
    private static let countExclusions = ["单臂", "单手", "交替", "借力", "深蹲推举", "抗旋转", "single arm", "single-arm", "one arm", "one-arm", "alternating", "push press", "thruster"]
    /// 自动分组：手腕位移明显、节奏清楚，能判断「一组开始 / 结束」，但次数受握法、幅度影响大，按计划次数确认。
    private static let setKeywords = ["卧推", "俯卧撑", "划船", "下拉", "引体", "深蹲", "硬拉", "弓步", "箭步",
                                      "臂屈伸", "下压", "侧平举", "前平举", "飞鸟", "面拉", "上提", "耸肩",
                                      "高翻", "抓举", "挺举", "壶铃摆", "推雪橇", "弯举",
                                      "bench press", "push-up", "push up", "row", "pulldown", "pull-up", "pull up", "chin-up",
                                      "squat", "deadlift", "lunge", "dip", "pushdown", "lateral raise", "front raise",
                                      "fly", "face pull", "shrug", "clean", "snatch", "jerk", "swing", "curl"]
    /// 手腕几乎不动、静态保持、或者主要靠腿 / 核心发力的动作：一律手动记（优先级最高）。
    private static let unsupportedKeywords = ["腿举", "腿弯举", "腿屈伸", "腿伸展", "平板支撑", "靠墙", "静蹲", "支撑", "悬垂",
                                              "臀桥", "提踵", "腿外展", "腿内收", "髋外展", "髋内收", "臀推", "卷腹", "仰卧起坐",
                                              "举腿", "死虫", "鸟狗", "俄罗斯转体", "器械夹胸", "蝴蝶机", "拉伸", "泡沫轴",
                                              "保加利亚", "单腿", "腹肌", "背伸", "山羊挺身", "抗旋转",
                                              "leg press", "leg curl", "leg extension", "plank", "wall sit", "hang", "calf raise",
                                              "hip thrust", "glute bridge", "abduction", "adduction", "crunch", "sit-up", "leg raise",
                                              "pec deck", "stretch", "back extension"]

    static func tier(exerciseName: String, muscle: String, isCardio: Bool) -> BojiSenseTier {
        if isCardio || muscle.contains("有氧") { return .cardio }
        let name = exerciseName.lowercased()
        if unsupportedKeywords.contains(where: { name.contains($0) }) { return .unsupported }
        // 「腿弯举」等已在上面排除，这里的「弯举」只剩手臂弯举。
        // 单臂 / 交替：表戴在哪只手上不确定，另一只手做的那几次手表看不见，次数会少一半——只分组不计次。
        // 借力推举、深蹲推举（腿先发力）、抗旋转推举（基本是静态）同理。
        let countBlocked = countExclusions.contains(where: { name.contains($0) })
        if !countBlocked, countKeywords.contains(where: { name.contains($0) }) { return .autoCount }
        if setKeywords.contains(where: { name.contains($0) }) || countKeywords.contains(where: { name.contains($0) }) { return .autoSet }
        return .unsupported
    }
}

/// AirPods 头部基准角度校准配置。
struct AirPodsCalibrationProfile: Codable, Equatable, Sendable {
    var neutralPitchDeg: Double = 0
    var neutralRollDeg: Double = 0
    var calibratedAt: Date = .distantPast
    var isCalibrated: Bool = false
}

/// 单次有氧训练结束后的 AirPods 跑姿与疲劳报告，持久化在当日训练记录上。
struct AirPodsRunPostureReport: Codable, Identifiable, Equatable, Sendable {
    var id: UUID = UUID()
    var recordedAt: Date = Date()
    var exerciseName: String
    var durationSeconds: Int
    var stabilityScore: Int
    var averagePitchDeltaDeg: Double
    var headDownRatio: Double
    var averageCadenceSPM: Int
    var fatigueOnsetMinute: Int?
    var swayBaselineDeg: Double
    var swayPeakDeg: Double
    var alertsTriggered: Int
    /// 压缩采样点（最多 24 点），用于在记录页绘制点阵头部倾角趋势。
    var pitchSamples: [Double]
}

/// Boji Sense 5天训练感知画像（纯本地统计与规则建模，零大模型推理成本）。
struct BojiSenseFiveDayProfile: Equatable, Sendable {
    var learnedDays: Int
    var dailyProgress: [Bool]
    var topExercises: [String]
    var dominantMuscle: String?
    var dominantMuscleRatio: Double
    var tempoSummary: String
    var medianRestSeconds: Int
    var repRangeSummary: String
    var preferredWindow: String
    var sessionScaleSummary: String

    var isReady: Bool { learnedDays >= 5 }
    var remainingDays: Int { max(0, 5 - learnedDays) }
    var progressRatio: Double { min(1.0, Double(learnedDays) / 5.0) }

    /// 是否已有真实训练样本（用于区分「规则默认值」和「实测值」）。
    /// UI 判断「学到没有」一律走这里，不再比对中文哨兵字符串。
    var hasRealSamples: Bool { learnedDays > 0 }

    /// 各字段是否已有实测结论。智能识别页与 Club AI 实验室页共用这一份口径。
    var learnedTopExercises: Bool { hasRealSamples && !topExercises.isEmpty }
    var learnedDominantMuscle: Bool { hasRealSamples && dominantMuscle != nil }
    var learnedTempo: Bool { hasRealSamples && !tempoSummary.isEmpty }
    /// 组间休息：空画像的 60 秒是规则默认值而不是实测值，所以同样要看 hasRealSamples。
    var learnedRestSeconds: Bool { hasRealSamples && medianRestSeconds > 0 }
    var learnedRepRange: Bool { hasRealSamples && !repRangeSummary.isEmpty }
    var learnedPreferredWindow: Bool { hasRealSamples && !preferredWindow.isEmpty }
    var learnedSessionScale: Bool { hasRealSamples && !sessionScaleSummary.isEmpty }
}

/// iOS <-> Apple Watch 同步的当日训练计划项。
struct BojiWatchSetTarget: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var weight: Double
    var reps: Int
    var durationSeconds: Int?
    var kind: String?
    var leftWeight: Double? = nil
    var leftReps: Int? = nil
    var rightWeight: Double? = nil
    var rightReps: Int? = nil
    var leftCompleted: Bool? = nil
    var rightCompleted: Bool? = nil

    var isSplit: Bool { leftReps != nil && rightReps != nil }
}

struct BojiWatchTemplate: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var name: String
    var exercises: [BojiWatchExerciseItem]
}

struct BojiWatchHealthOverview: Codable, Equatable, Sendable {
    var dateKey: String
    var updatedAt: Date
    var steps: Int?
    var sleepMinutes: Int?
}

enum BojiCardioMachineKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case inclineWalker = "incline_walker"
    case treadmill = "treadmill"
    case stairClimber = "stair_climber"
    case cycling = "cycling"
    case elliptical = "elliptical"
    case rowing = "rowing"
    case skiErg = "ski_erg"
    case jumpRope = "jump_rope"
    case swimming = "swimming"
    case general = "general"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .inclineWalker: return "爬坡机"
        case .treadmill: return "跑步机"
        case .stairClimber: return "楼梯机"
        case .cycling: return "动感单车"
        case .elliptical: return "椭圆机"
        case .rowing: return "划船机"
        case .skiErg: return "滑雪机"
        case .jumpRope: return "跳绳燃脂"
        case .swimming: return "游泳"
        case .general: return "自由有氧"
        }
    }

    var symbol: String {
        switch self {
        case .inclineWalker: return "figure.walk.motion"
        case .treadmill: return "figure.run"
        case .stairClimber: return "figure.stairs"
        case .cycling: return "bicycle"
        case .elliptical: return "figure.elliptical"
        case .rowing: return "figure.rower"
        case .skiErg: return "figure.skiing.crosscountry"
        case .jumpRope: return "figure.jumprope"
        case .swimming: return "figure.pool.swim"
        case .general: return "figure.mixed.cardio"
        }
    }

    var libraryID: String {
        switch self {
        case .inclineWalker: return "boji-cardio-incline"
        case .treadmill: return "boji-cardio-treadmill"
        case .stairClimber: return "boji-cardio-stairs"
        case .cycling: return "boji-cardio-cycle"
        case .elliptical: return "boji-cardio-elliptical"
        case .rowing: return "boji-cardio-row"
        case .skiErg: return "2142"
        case .jumpRope: return "boji-cardio-rope"
        case .swimming: return "boji-cardio-swim-free"
        case .general: return "boji-cardio-general"
        }
    }

    /// 两端选择器共用同一顺序，保留原有 allCases 顺序供其他页面使用。
    static var indoorMenu: [Self] { [.treadmill] + allCases.filter { $0 != .treadmill } }

    /// 计划 / 动作库中未命中特定器械（.general）时保留动作原名，避免显示泛化名称或误显示「跑步机」。
    func displayTitle(forExerciseName exerciseName: String?) -> String {
        if self == .general,
           let trimmed = exerciseName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !trimmed.isEmpty {
            return trimmed
        }
        return title
    }

    static func infer(from name: String) -> BojiCardioMachineKind {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if t.contains("爬坡") || t.contains("incline") { return .inclineWalker }
        if t.contains("楼梯") || t.contains("爬楼") || t.contains("登山机") || (t.contains("登山") && !t.contains("跑")) || t.contains("stair") || t.contains("stepmill") { return .stairClimber }
        if t.contains("椭圆") || t.contains("elliptical") { return .elliptical }
        if t.contains("单车") || t.contains("骑行") || t.contains("自行车") || t.contains("cycle") || t.contains("bike") { return .cycling }
        if t.contains("划船") || t.contains("row") { return .rowing }
        if t.contains("滑雪机") || t.contains("skierg") || t.contains("ski erg") || t.contains("ski machine") || (t.contains("滑雪") && !t.contains("滑雪步") && !t.contains("摆举")) { return .skiErg }
        if t.contains("跳绳") || t.contains("jumprope") || t.contains("jump rope") || t == "rope" { return .jumpRope }
        if t.contains("泳") || t.contains("swim") { return .swimming }
        if t.contains("跑步机") || t.contains("跑台") || t.contains("跑步") || t.contains("慢跑") || t.contains("室内跑") || t.contains("户外跑") || t.contains("treadmill") || t.contains("running") || t == "run" {
            return .treadmill
        }
        return .general
    }
}

/// 独立有氧在草稿、实时开练和最终回传里共用同一个标识。
/// 旧版 indoor 仍按原跑步记录导入。新跑步机与其他器械一样进入室内有氧。
enum BojiWatchRunKind: RawRepresentable, Codable, Equatable, Sendable {
    case indoor, outdoor
    case machine(BojiCardioMachineKind)

    init?(rawValue: String) {
        switch rawValue {
        case "indoor": self = .indoor
        case "outdoor": self = .outdoor
        default:
            guard let value = BojiCardioMachineKind(rawValue: rawValue) else { return nil }
            self = .machine(value)
        }
    }

    var rawValue: String {
        switch self {
        case .indoor: return "indoor"
        case .outdoor: return "outdoor"
        case .machine(let value): return value.rawValue
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let key = try container.decode(String.self)
        guard let value = Self(rawValue: key) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "未知手表有氧项目")
        }
        self = value
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    var indoorMachine: BojiCardioMachineKind? {
        if case .machine(let machine) = self { return machine }
        return nil
    }

    var title: String {
        indoorMachine?.title ?? (self == .outdoor ? "户外跑步" : "室内跑步")
    }

    var showsPace: Bool { indoorMachine == nil || indoorMachine == .treadmill }
}

struct BojiWatchRoutePoint: Codable, Equatable, Sendable {
    var latitude: Double
    var longitude: Double
    var altitude: Double
    var timestamp: Date
    var distanceKM: Double
    var activeSeconds: Double? = nil
}

struct BojiWatchPauseInterval: Codable, Equatable, Sendable {
    var start: Date
    var end: Date
}

struct BojiWatchWorkoutResult: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var ownerID: Int?
    var dateKey: String
    var sessionID: UUID?
    var title: String
    var run: BojiWatchRunKind?
    var startedAt: Date
    var endedAt: Date? = nil
    var elapsedSeconds = 0
    var distanceKM = 0.0
    var energyKcal = 0.0
    var averageHeartRate: Int? = nil
    var healthWorkoutID: UUID? = nil
    var healthState: String? = nil
    var exercises: [BojiWatchExerciseItem]
    var completed: [BojiWatchSetEvent] = []
    var route: [BojiWatchRoutePoint]? = nil
    var pauseIntervals: [BojiWatchPauseInterval]? = nil
    var phoneSavePending: Bool? = nil

    var hasRecordedActivity: Bool {
        if run != nil { return elapsedSeconds > 0 || distanceKM >= 0.01 }
        return !completed.isEmpty || exercises.contains { $0.completedSets > 0 }
    }
}

struct BojiWatchExerciseItem: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var name: String
    var muscle: String
    var isCardio: Bool
    var targetSets: Int
    var completedSets: Int
    var nextSetID: UUID?
    var remainingSetIDs: [UUID]? = nil
    var nextSetIndex: Int
    var targetWeight: Double
    var targetReps: Int
    var durationSeconds: Int?
    var restSeconds: Int
    var motionFamily: BojiMotionFamily
    /// BUILD188 #10：这个动作的自动识别档位。可选：旧版手机不带这个键，手表按动作名自己算。
    var senseTier: BojiSenseTier? = nil
    /// BUILD188 #10：这个动作的计次参数（服务端评测后按动作下发）。nil = 默认参数。
    var repCounterParameters: BojiRepCounterParameters? = nil
    /// BOJI Q1.0：手机同步给手表的个人发力指纹模板（可选，旧版手机不带此字段）。
    var q1Template: BojiQ1PersonalTemplate? = nil
    /// v13 #3：是否属于自重动作（用于区分「自重」与「未填重量 —」，避免非自重动作重量为 0 时误标「自重」）。
    var isBodyweight: Bool? = nil
    /// v13 #3：重量单位展示标签（例如 "kg"、"辅助 kg"、"附加 kg"）。nil 时默认按 "kg" 展示。
    var weightUnitLabel: String? = nil
    var setTargets: [BojiWatchSetTarget]? = nil
    var libraryID: String? = nil
    var customID: UUID? = nil
    var packID: String? = nil
    /// v18.4：动作重量展示单位（"kg" / "lbs"），内部 targetWeight 与回传事件重量仍统一存 kg。
    var weightUnit: String? = nil
    /// v18.4：计重口径（"total" / "per_side"），供手表热力图与独立开练同步回手机还原口径。
    var weightBasis: String? = nil
    /// BUILD213 #2：手机上这个动作的负重类型（"weighted" / "bodyweight" / "assisted" / "timed"）。
    /// 手表据此决定没填重量时能不能直接记 0。可选：旧版手机不带这个键，手表保持原来的行为。
    var loadMode: String? = nil

    /// BUILD216 #1：手表与手机规则统一——所有非计时动作均允许明确记为 0 重量（如空杆热身、徒手、康复零负重等）。
    var allowsZeroWeight: Bool {
        true
    }

    /// 没填重量时直接以 0 重量完成这一组的按钮文案。
    var zeroWeightActionTitle: String {
        switch loadMode {
        case "bodyweight": return "自重完成"
        case "assisted": return "无辅助完成"
        default: return "无负重 (0) 完成"
        }
    }

    /// 识别确认卡上的同一个按钮。
    var zeroWeightConfirmTitle: String {
        switch loadMode {
        case "bodyweight": return "自重确认"
        case "assisted": return "无辅助确认"
        default: return "按 0 确认"
        }
    }

    var resolvedSenseTier: BojiSenseTier {
        senseTier ?? BojiSenseTier.tier(exerciseName: name, muscle: muscle, isCardio: isCardio)
    }

    static let kgPerPound: Double = 0.45359237

    var isLbsUnit: Bool {
        if let weightUnit { return weightUnit == "lbs" }
        return weightUnitLabel?.lowercased().contains("lbs") == true
    }

    var isPerSideBasis: Bool {
        weightBasis == "per_side"
    }

    /// 内部 kg → 手表展示单位数值（lbs 下贴合 0.5 lb 刻度，消除 50 lbs → 22.68 kg → 49.99 lbs 浮点误差）。
    func displayWeight(fromKilograms kg: Double) -> Double {
        guard kg.isFinite, kg > 0 else { return 0 }
        guard isLbsUnit else { return (kg * 100).rounded() / 100 }
        let raw = kg / Self.kgPerPound
        let snappedHalf = (raw * 2.0).rounded() / 2.0
        if abs(raw - snappedHalf) <= 0.06 { return snappedHalf }
        return (raw * 10.0).rounded() / 10.0
    }

    /// 手表展示单位数值 → 内部 kg（保留两位小数，与 iPhone 端 ExerciseWeightUnit.kilograms 完全一致）。
    func kilograms(fromDisplayWeight value: Double) -> Double {
        guard value.isFinite, value > 0 else { return 0 }
        guard isLbsUnit else { return min(500, (value * 100).rounded() / 100) }
        return min(500, (value * Self.kgPerPound * 100).rounded() / 100)
    }

    /// 格式化重量数值（不带单位后缀）。
    func formattedWeightValue(fromKilograms kg: Double) -> String {
        let shown = displayWeight(fromKilograms: kg)
        if abs(shown - shown.rounded()) < 0.05 { return String(Int(shown.rounded())) }
        return shown.formatted(.number.grouping(.never).precision(.fractionLength(0...1)))
    }

    /// 手表展示的重量单位标签（自重返回空串，避免非自重缺字段时漏单位）。
    var resolvedWeightUnitLabel: String {
        if isBodyweight == true { return "" }
        if let label = weightUnitLabel, !label.isEmpty { return label }
        return isLbsUnit ? "lbs" : "kg"
    }
}

/// v13 #2：iOS <-> Apple Watch 双向组间休息状态（单一事实源，防止单靠 restEndsAt: nil 丢失跳过/暂停/总时长信息）。
struct BojiWatchRestState: Codable, Equatable, Sendable {
    var isActive: Bool
    var endsAt: Date?
    var startedAt: Date?
    var totalSeconds: Int
    var pausedRemaining: TimeInterval?
    var updatedAt: Date
    var source: String
    var workoutSessionID: UUID? = nil
}

/// 手机同步给手表的当前场次上下文载荷。
struct BojiWatchPlanPayload: Codable, Equatable, Sendable {
    var dateKey: String
    var updatedAt: Date
    var autoDetectEnabled: Bool
    var genericFallbackEnabled: Bool
    var restSecondsDefault: Int
    var fiveDayLearnedDays: Int
    var exercises: [BojiWatchExerciseItem]
    /// 休息剩多少秒时开始轻震提醒。可选：旧版手机不带这个键，手表按 29 秒兜底。
    var restPreAlertSeconds: Int? = nil
    /// 手机是否已经点过「结束训练」并保存本次训练。
    /// 可选：旧版手机不带这个键，手表按「未结束」处理。
    /// 手表收到 true 后必须停止记组界面并结束自己的健康会话，否则会出现
    /// 「手机已经练完、手表还停在记录组数」的状态。
    var sessionFinished: Bool? = nil
    /// 手机是否正处于一场已开始但未结束的训练（已开始、未结束、未保存）。
    /// 手表据此在打开 App 且还有未完成组时自动开启心率与腕上感知。
    var sessionActive: Bool? = nil
    /// BUILD170：手机上正在进行的有氧 / 跑步段（全屏有氧页或跑步页开着并在计时）。
    /// 手表据此把健康记录切到对应的运动类型；结束后置空，手表切回力量。可选：旧版手机不带这个键。
    var activeBlock: BojiWatchActiveBlock? = nil
    /// BUILD178i：手机这场训练已点「结束」但还没保存（停在完成页）。手表据此正常收尾并写入健康。
    var sessionEnded: Bool? = nil
    /// BUILD178i：这场训练的身份（日期 / 场次 / 开始时间）。手表用它区分「同一场」和「新的一场」：
    /// 手表上主动结束后，同一场不再自动重新开始；手机放弃这一场时，手表能认出来并丢弃记录。
    var sessionKey: String? = nil
    /// 手机端力量训练当前是否已暂停。手表据此同步暂停/继续。
    var sessionPaused: Bool? = nil
    /// 手机端当前组间休息截止时间（用于双端倒计时对齐）。
    var restEndsAt: Date? = nil
    /// v13 #2：手机端完整组间休息状态（含激活态、截止时刻、总时长与暂停剩余），供手表精准对齐或立刻取消倒计时。
    var restState: BojiWatchRestState? = nil
    var ownerID: Int? = nil
    var workoutSessionID: UUID? = nil
    var templates: [BojiWatchTemplate]? = nil
    var healthOverview: BojiWatchHealthOverview? = nil
    var detailsPending: Bool? = nil
    /// iPhone 当前是否允许记录训练（会员状态生效）。为 false 时 iPhone 会拒绝手表发起的开练和记组，
    /// 手表据此提前拦住并说明原因，而不是让用户在手表上记了半天、手机毫无反应。
    /// 可选：旧版手机不带这个键，手表按「允许」处理。
    var writesAllowed: Bool? = nil
    /// BUILD199：iPhone 上被舍弃 / 删除的场次和舍弃时间。手表据此丢弃仍在进行的同一场（不写入健康），
    /// 并忽略舍弃之前生成的旧计划。可选：旧版手机不带这个键。
    var discardedSessions: [BojiWatchDiscardMark]? = nil
    /// BOJI Q2.0：用户是否在 iPhone 端授权开启了「帮助改进手表识别」（无损 50Hz 样本回流开关）。
    var flywheelUploadEnabled: Bool? = nil
}

/// BUILD199：一条「这场训练已被舍弃」的标记。at 之前开始的同一场训练都视为已舍弃；
/// 之后用同一个场次 id 重新开始的训练不受影响（今日计划场次舍弃后会复位，id 不变）。
struct BojiWatchDiscardMark: Codable, Equatable, Sendable {
    var sessionID: UUID
    var at: Date

    /// 一条舍弃标记是否覆盖「这一场」：舍弃时间不早于它的开始时间（允许 tolerance 秒的两端时钟误差）。
    /// 开始时间未知时按已舍弃处理；没有标记就没有舍弃。手机、手表共用这一条规则。
    static func covers(discardedAt: Date?, startedAt: Date?, tolerance: TimeInterval = 0) -> Bool {
        guard let discardedAt else { return false }
        guard let startedAt else { return true }
        return discardedAt >= startedAt.addingTimeInterval(-tolerance)
    }
}

/// BUILD199：手机与手表之间的训练控制指令（舍弃 / 暂停 / 继续 / 结束）。
/// 两端都同时走 sendMessage（即时）和 transferUserInfo（可靠），接收端按 id 去重。
struct BojiWatchControlCommand: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case discard
        case pause
        case resume
        case end
    }

    static let messageKey = "boji_watch_control"

    var id: UUID = UUID()
    var kind: Kind
    /// 目标场次：手表自己发起的训练是草稿的场次 id（今日计划为原场次 id，训练包 / 有氧为草稿 id）。
    var sessionID: UUID?
    var dateKey: String
    var ownerID: Int?
    var createdAt: Date = Date()
}

extension BojiWatchPlanPayload {
    /// Use the most recent session state even if a full plan file arrives after its preview.
    func resolvingUpdate(over cached: Self?) -> Self? {
        guard let cached else { return self }
        if updatedAt == cached.updatedAt, cached.detailsPending != true, detailsPending == true { return cached }
        if updatedAt < cached.updatedAt {
            guard cached.detailsPending == true, detailsPending != true else { return nil }
            return cached.fillingTargets(from: self)
        }
        if detailsPending == true {
            return fillingTargets(from: cached) ?? self
        }
        return self
    }

    private func fillingTargets(from full: Self) -> Self? {
        guard full.detailsPending != true,
              ownerID == full.ownerID, dateKey == full.dateKey, workoutSessionID == full.workoutSessionID,
              exercises.count == full.exercises.count else { return nil }
        var merged = self
        for index in merged.exercises.indices {
            let exercise = merged.exercises[index]
            guard let source = full.exercises.first(where: { $0.id == exercise.id }),
                  let targets = source.setTargets,
                  targets.count == exercise.targetSets,
                  Set(exercise.remainingSetIDs ?? []).isSubset(of: Set(targets.map(\.id))) else { return nil }
            merged.exercises[index].setTargets = targets
        }
        merged.templates = full.templates
        merged.detailsPending = false
        return merged
    }
}

/// BUILD170：一段有氧 / 跑步。id 是当天训练里对应的动作 id；计划外单独跑步时是这次跑步的 id，
/// 不一定出现在 exercises 里。
struct BojiWatchActiveBlock: Codable, Equatable, Sendable {
    var id: UUID
    var name: String
    var outdoor: Bool
    var startedAt: Date
    /// BUILD188 #12 C5：手机上这一段暂停了。手表据此暂停 / 继续自己的健康记录。可选：旧版手机不带这个键。
    var paused: Bool? = nil
}

/// 手表回传给手机的组完成 / 调整 / 跳过休息事件。
struct BojiWatchSetEvent: Codable, Identifiable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case autoDetectedSet
        case confirmedSet
        case adjustedSet
        case rejectedSet
        case skippedRest
        case workoutPaused
        case workoutResumed
        /// BUILD178i：用户在手表上主动结束了记录（手机上的训练可能还在进行）。
        case workoutEndedOnWatch
        /// v17：手表端主动开始已绑定今日场次的训练（将真实开练时间即时同步给 iPhone）。
        case workoutStartedOnWatch
        /// v13 #2：手表端发起或顺延了组间休息（如 +30s / 心率顺延 / 独立暂停），回传截止时刻或暂停剩余秒数同步给手机与灵动岛。
        case restUpdated
    }

    var id: UUID = UUID()
    var kind: Kind
    var dateKey: String
    var exerciseID: UUID
    var setID: UUID
    var reps: Int
    var weight: Double
    var durationSeconds: Int?
    var confidence: Double
    var detectedFamily: BojiMotionFamily
    var createdAt: Date = Date()
    var detectedReps: Int? = nil
    var repConfidence: Double? = nil
    var tempoSecondsPerRep: Double? = nil
    var restSecondsActual: Int? = nil
    /// BUILD188 #10：确认卡上一开始写的次数（用户在手表上 ±1 之前）。和 `reps`（最终确认）对比就知道手表数得准不准。
    var proposedReps: Int? = nil
    /// BUILD188 #10：手表识别时这个动作的档位、这一组识别到的运动时长（秒）。
    var senseTier: BojiSenseTier? = nil
    var activeSeconds: Double? = nil
    /// v13 #2：手表端当前组间休息的精确截止时刻与总时长，用于与手机/灵动岛秒级对齐。
    var restEndsAt: Date? = nil
    var restTotalSeconds: Int? = nil
    var workoutSessionID: UUID? = nil
    var actualTarget: BojiWatchSetTarget? = nil
    var distanceKM: Double? = nil
    var ownerID: Int? = nil
    /// v17：手表端独立暂停休息时的剩余秒数（非 nil 且 >0 表示休息处于暂停态，手机/灵动岛同步暂停并取消提醒）。
    var restPausedRemainingSeconds: Int? = nil
    /// v17：手表端实际开练时间（供手机端在首组入账或补传时准确对齐场次开始时刻）。
    var workoutStartedAt: Date? = nil
    /// 只在 workoutEndedOnWatch 上使用，其它事件都不带（旧版手表 / 手机不带这两个键，解码为 nil）。
    /// watchRunEnded：这场是手表上发起的跑步——手机上对应的是一个跑步占位场次，不按力量训练那一套收尾。
    /// watchResultWillFollow：手表之后还会不会回传整场结果（这场有记录才会）。没有的话手机当场清掉空占位。
    var watchRunEnded: Bool? = nil
    var watchResultWillFollow: Bool? = nil
    /// BOJI Q1.0：本组末段掉速比例（0...1，例如 0.35 表示最后两下速度下降 35%）、近力竭标记、节律一致性与模型标识。
    var velocityLossRatio: Double? = nil
    var isNearFailure: Bool? = nil
    var repConsistencyScore: Double? = nil
    var modelTag: String? = nil
    var usedPersonalTemplate: Bool? = nil
    /// BOJI Q2.0：空白模板自由开练时手表识别并经用户确认的动作名称与标准原型 ID。
    var freeformExerciseName: String? = nil
    var freeformCanonicalClass: String? = nil
}

/// Phase 3：本地收集与 Create ML 训练飞轮的高置信度 50Hz IMU 样本包。
struct BojiIMUFlywheelRecord: Codable, Identifiable, Equatable, Sendable {
    enum LabelSource: String, Codable, Sendable {
        case confirmedSet
        case falsePositiveNoise
        case manualLabeled
    }

    var id: UUID = UUID()
    var recordedAt: Date = Date()
    var exerciseName: String
    var family: BojiMotionFamily
    var labelSource: LabelSource
    var reps: Int
    var weight: Double
    var sampleRateHz: Double = 50.0
    var samples: [BojiSenseMotionSample]
    var uploaded: Bool = false
    var detectedReps: Int? = nil
    var confirmedReps: Int? = nil
    var wristSide: String? = nil
    var cadenceSPM: Int? = nil
}

/// 「体验一下」独立消息（不复用训练组事件，避免混入 DayLog）。
struct BojiWatchTryOutMessage: Codable, Equatable, Sendable {
    enum Stage: String, Codable, Sendable {
        case request
        case countdown
        case active
        case result
        case cancelled
        case failed
    }

    var id: UUID = UUID()
    var stage: Stage
    var exerciseName: String
    var family: BojiMotionFamily
    var targetReps: Int
    var detectedReps: Int? = nil
    var durationSeconds: Int? = nil
    var confidence: Double? = nil
    var failureReason: String? = nil
    var countdownValue: Int? = nil
    /// BOJI Q1.0：体验校准完成后随结果回传给手机的个人发力指纹。
    var learnedTemplate: BojiQ1PersonalTemplate? = nil
}

/// 支持视觉姿态计数的居家自重动作枚举。
enum BojiBodyPoseExerciseKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case squat
    case pushup
    case jumpingJack
    case plankHold

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .squat: return "徒手深蹲"
        case .pushup: return "标准俯卧撑"
        case .jumpingJack: return "开合跳"
        case .plankHold: return "平板支撑"
        }
    }

    var isHoldTimer: Bool { self == .plankHold }

    static func match(exerciseName: String) -> BojiBodyPoseExerciseKind? {
        let lower = exerciseName.lowercased()
        if lower.contains("深蹲") || lower.contains("squat") { return .squat }
        if lower.contains("俯卧撑") || lower.contains("push-up") || lower.contains("pushup") { return .pushup }
        if lower.contains("开合跳") || lower.contains("jumping jack") { return .jumpingJack }
        if lower.contains("平板支撑") || lower.contains("plank") { return .plankHold }
        return nil
    }
}


// MARK: - BUILD196 #9：「识别效果」页列出的自动计次动作，和内置规则同一份名单（不再在页面里另写一份）。
extension BojiSenseTier {
    struct Family: Identifiable, Sendable {
        let id: String
        let name: String
        let keywords: [String]
    }

    /// 内置「自动计次」的四类动作（与 countKeywords 一致）。服务端规则另外升级的动作由页面从规则里补上。
    static let autoCountFamilies: [Family] = [
        Family(id: "curl", name: "弯举", keywords: ["哑铃弯举", "杠铃弯举", "曲杆弯举", "锤式弯举", "绳索弯举", "牧师凳弯举", "dumbbell curl", "barbell curl", "hammer curl", "cable curl", "preacher curl"]),
        Family(id: "press", name: "推肩", keywords: ["哑铃推肩", "杠铃推肩", "坐姿推肩", "站姿推肩", "哑铃肩推", "推举", "shoulder press", "overhead press", "military press"]),
        Family(id: "pulldown", name: "高位下拉", keywords: ["高位下拉", "lat pulldown"]),
        Family(id: "row", name: "坐姿划船", keywords: ["坐姿划船", "绳索划船", "seated row", "cable row"])
    ]
}

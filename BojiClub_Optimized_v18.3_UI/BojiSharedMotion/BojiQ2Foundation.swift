import Foundation
#if canImport(Compression)
import Compression
#endif
#if canImport(CoreML)
import CoreML
#endif
#if canImport(CryptoKit)
import CryptoKit
#endif

// MARK: - BOJI Q2.0 动作标准分类体系（6 类显式负样本 + 28 类高信噪比标准腕部原型）

/// BOJI Q2.0 固定动作原型标识（iOS / watchOS / 后端数据湖 / PyTorch 训练脚本共用唯一标准 ID，永不漂移）。
enum BojiQ2CanonicalClass: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    // 6 类显式健身房干扰负样本（Class 0...5）
    case negStillRest = "neg_still_rest"
    case negWalking = "neg_walking"
    case negPhone = "neg_phone"
    case negDrinkWipe = "neg_drink_wipe"
    case negAdjustGear = "neg_adjust_gear"
    case negRandomFidget = "neg_random_fidget"

    // 胸部（6 类）
    case chestFlatPress = "chest_flat_press"
    case chestInclinePress = "chest_incline_press"
    case chestDeclinePress = "chest_decline_press"
    case chestFlyPecdeck = "chest_fly_pecdeck"
    case pushup = "pushup"
    case dip = "dip"

    // 背部与斜方（7 类）
    case latPulldown = "lat_pulldown"
    case pullupChinup = "pullup_chinup"
    case cableSeatedRow = "cable_seated_row"
    case bentOverRow = "bent_over_row"
    case straightArmPulldown = "straight_arm_pulldown"
    case facePull = "face_pull"
    case shrug = "shrug"

    // 肩部（5 类）
    case overheadPressBarbell = "overhead_press_barbell"
    case overheadPressDumbbell = "overhead_press_dumbbell"
    case lateralRaise = "lateral_raise"
    case frontRaise = "front_raise"
    case rearDeltFly = "rear_delt_fly"

    // 手臂（6 类）
    case bicepCurlSupinated = "bicep_curl_supinated"
    case hammerReverseCurl = "hammer_reverse_curl"
    case tricepPushdown = "tricep_pushdown"
    case tricepOverheadExt = "tricep_overhead_ext"
    case tricepLyingKickback = "tricep_lying_kickback"
    case uprightRow = "upright_row"

    // 下肢与动态核心（4 类）
    case squatBarbell = "squat_barbell"
    case lungeSplitSquat = "lunge_split_squat"
    case deadliftHinge = "deadlift_hinge"
    case kettlebellSwingCore = "kettlebell_swing_core"

    var id: String { rawValue }

    var isNegative: Bool {
        switch self {
        case .negStillRest, .negWalking, .negPhone, .negDrinkWipe, .negAdjustGear, .negRandomFidget:
            return true
        default:
            return false
        }
    }

    /// 6 类负样本在 `state_probs`（[0]=active, [1..6]=neg）中的索引。
    var negativeStateIndex: Int? {
        switch self {
        case .negStillRest: return 1
        case .negWalking: return 2
        case .negPhone: return 3
        case .negDrinkWipe: return 4
        case .negAdjustGear: return 5
        case .negRandomFidget: return 6
        default: return nil
        }
    }

    var displayName: String {
        switch self {
        case .negStillRest: return "静息坐姿休息"
        case .negWalking: return "健身房走动搬运"
        case .negPhone: return "玩手机看手表"
        case .negDrinkWipe: return "喝水擦汗整理"
        case .negAdjustGear: return "调器械装卸片"
        case .negRandomFidget: return "甩手热身闲聊"
        case .chestFlatPress: return "平板卧推 / 推胸"
        case .chestInclinePress: return "上斜卧推 / 推胸"
        case .chestDeclinePress: return "下斜卧推 / 推胸"
        case .chestFlyPecdeck: return "夹胸 / 飞鸟"
        case .pushup: return "俯卧撑"
        case .dip: return "双杠臂屈伸"
        case .latPulldown: return "高位下拉"
        case .pullupChinup: return "引体向上"
        case .cableSeatedRow: return "坐姿划船"
        case .bentOverRow: return "俯身 / 单臂划船"
        case .straightArmPulldown: return "直臂下压 / 上拉"
        case .facePull: return "绳索面拉"
        case .shrug: return "耸肩"
        case .overheadPressBarbell: return "杠铃 / 器械推肩"
        case .overheadPressDumbbell: return "哑铃推肩"
        case .lateralRaise: return "侧平举"
        case .frontRaise: return "前平举"
        case .rearDeltFly: return "后束反向飞鸟"
        case .bicepCurlSupinated: return "二头弯举"
        case .hammerReverseCurl: return "锤式 / 反握弯举"
        case .tricepPushdown: return "绳索三头下压"
        case .tricepOverheadExt: return "过头臂屈伸"
        case .tricepLyingKickback: return "仰卧 / 俯身臂屈伸"
        case .uprightRow: return "直立划船 / 提拉"
        case .squatBarbell: return "深蹲"
        case .lungeSplitSquat: return "弓步 / 分腿蹲"
        case .deadliftHinge: return "硬拉 / 髋铰链"
        case .kettlebellSwingCore: return "壶铃摆 / 动态核心"
        }
    }

    /// 空白模板开练时直接展示的简洁默认动作名。
    var defaultExerciseName: String {
        switch self {
        case .chestFlatPress: return "平板杠铃卧推"
        case .chestInclinePress: return "上斜哑铃卧推"
        case .chestDeclinePress: return "下斜推胸"
        case .chestFlyPecdeck: return "蝴蝶机夹胸"
        case .pushup: return "标准俯卧撑"
        case .dip: return "双杠臂屈伸"
        case .latPulldown: return "宽握高位下拉"
        case .pullupChinup: return "引体向上"
        case .cableSeatedRow: return "绳索坐姿划船"
        case .bentOverRow: return "俯身杠铃划船"
        case .straightArmPulldown: return "绳索直臂下拉"
        case .facePull: return "绳索面拉"
        case .shrug: return "哑铃耸肩"
        case .overheadPressBarbell: return "坐姿杠铃推肩"
        case .overheadPressDumbbell: return "坐姿哑铃推肩"
        case .lateralRaise: return "哑铃侧平举"
        case .frontRaise: return "哑铃前平举"
        case .rearDeltFly: return "反向蝴蝶机飞鸟"
        case .bicepCurlSupinated: return "哑铃二头弯举"
        case .hammerReverseCurl: return "哑铃锤式弯举"
        case .tricepPushdown: return "绳索三头下压"
        case .tricepOverheadExt: return "颈后臂屈伸"
        case .tricepLyingKickback: return "仰卧臂屈伸"
        case .uprightRow: return "杠铃直立划船"
        case .squatBarbell: return "杠铃深蹲"
        case .lungeSplitSquat: return "保加利亚分腿蹲"
        case .deadliftHinge: return "罗马尼亚硬拉"
        case .kettlebellSwingCore: return "壶铃摆荡"
        default: return displayName
        }
    }

    var muscleGroup: String {
        switch self {
        case .negStillRest, .negWalking, .negPhone, .negDrinkWipe, .negAdjustGear, .negRandomFidget:
            return "干扰负样本"
        case .chestFlatPress, .chestInclinePress, .chestDeclinePress, .chestFlyPecdeck, .pushup, .dip:
            return "胸部"
        case .latPulldown, .pullupChinup, .cableSeatedRow, .bentOverRow, .straightArmPulldown, .facePull, .shrug:
            return "背部"
        case .overheadPressBarbell, .overheadPressDumbbell, .lateralRaise, .frontRaise, .rearDeltFly:
            return "肩部"
        case .bicepCurlSupinated, .hammerReverseCurl, .tricepPushdown, .tricepOverheadExt, .tricepLyingKickback, .uprightRow:
            return "手臂"
        case .squatBarbell, .lungeSplitSquat, .deadliftHinge, .kettlebellSwingCore:
            return "下肢与核心"
        }
    }

    var targetGoalCount: Int {
        switch self {
        case .negWalking, .negAdjustGear: return 60
        case .negPhone, .negDrinkWipe, .negStillRest, .negRandomFidget: return 45
        case .chestFlatPress, .latPulldown, .bentOverRow, .bicepCurlSupinated, .squatBarbell: return 45
        case .chestFlyPecdeck, .cableSeatedRow, .lateralRaise, .tricepPushdown, .deadliftHinge: return 42
        case .chestDeclinePress, .shrug, .uprightRow: return 24
        default: return 36
        }
    }

    var kinematicArchetype: BojiKinematicArchetype {
        switch self {
        case .chestFlatPress, .chestInclinePress, .chestDeclinePress: return .horizontalPress
        case .pushup, .dip: return .plantedPress
        case .chestFlyPecdeck, .lateralRaise, .frontRaise, .rearDeltFly: return .armRaise
        case .latPulldown, .pullupChinup, .cableSeatedRow, .bentOverRow, .facePull, .uprightRow, .shrug: return .pullRow
        case .straightArmPulldown, .tricepPushdown, .tricepOverheadExt, .tricepLyingKickback: return .extensionArc
        case .overheadPressBarbell, .overheadPressDumbbell: return .verticalPress
        case .bicepCurlSupinated, .hammerReverseCurl: return .curlArc
        case .squatBarbell, .lungeSplitSquat, .deadliftHinge, .kettlebellSwingCore: return .lowerCompound
        default: return .genericLinear
        }
    }

    var motionFamily: BojiMotionFamily {
        switch self {
        case .negStillRest, .negWalking, .negPhone, .negDrinkWipe, .negAdjustGear, .negRandomFidget:
            return .nonExerciseRest
        case .chestFlatPress, .chestInclinePress, .chestDeclinePress, .chestFlyPecdeck, .pushup, .dip,
             .overheadPressBarbell, .overheadPressDumbbell:
            return .pushPress
        case .latPulldown, .pullupChinup, .straightArmPulldown:
            return .verticalPull
        case .cableSeatedRow, .bentOverRow, .facePull, .shrug, .uprightRow, .rearDeltFly:
            return .horizontalPull
        case .bicepCurlSupinated, .hammerReverseCurl, .tricepPushdown, .tricepOverheadExt, .tricepLyingKickback,
             .lateralRaise, .frontRaise:
            return .armIsolation
        case .squatBarbell, .lungeSplitSquat, .deadliftHinge, .kettlebellSwingCore:
            return .lowerHold
        }
    }

    var isBodyweightDefault: Bool {
        self == .pushup || self == .pullupChinup || self == .dip
    }
}

/// BOJI Q2.0 动作库映射与 `Q` 标支持判定中心（1,337 动作 → 28 个高信噪比标准腕部原型）。
enum BojiQ2Taxonomy {
    static let version = 1

    static let negativeClasses: [BojiQ2CanonicalClass] = [
        .negStillRest, .negWalking, .negPhone, .negDrinkWipe, .negAdjustGear, .negRandomFidget
    ]

    static let positiveClasses: [BojiQ2CanonicalClass] = [
        .chestFlatPress, .chestInclinePress, .chestDeclinePress, .chestFlyPecdeck, .pushup, .dip,
        .latPulldown, .pullupChinup, .cableSeatedRow, .bentOverRow, .straightArmPulldown, .facePull, .shrug,
        .overheadPressBarbell, .overheadPressDumbbell, .lateralRaise, .frontRaise, .rearDeltFly,
        .bicepCurlSupinated, .hammerReverseCurl, .tricepPushdown, .tricepOverheadExt, .tricepLyingKickback, .uprightRow,
        .squatBarbell, .lungeSplitSquat, .deadliftHinge, .kettlebellSwingCore
    ]

    static let allPositiveRawIDs: Set<String> = Set(positiveClasses.map(\.rawValue))

    /// 明确属于低腕部信号/静态握持的器械与静力动作，绝不强行亮 `Q` 标。
    private static let lowWristSignalKeywords: [String] = [
        "腿屈伸", "腿弯举", "腿举", "提踵", "平板支撑", "静蹲", "靠墙", "死虫",
        "悬垂举腿", "悬垂直腿", "仰卧举腿", "侧卧抬腿", "坐姿举腿", "臀桥", "臀推", "臀冲",
        "山羊挺身", "拉伸", "放松", "泡沫轴", "leg extension", "leg curl", "leg press",
        "calf raise", "plank", "wall sit", "hanging leg raise", "stretch"
    ]

    /// 将任意动作库条目映射到 28 类标准腕部原型；返回 nil 表示不适合自动识别（不亮 `Q` 标）。
    static func canonicalClass(
        forExerciseName name: String,
        bodyPart: String? = nil,
        isCardio: Bool = false
    ) -> BojiQ2CanonicalClass? {
        if isCardio { return nil }
        if let bp = bodyPart?.lowercased(), bp == "cardio" || bp == "有氧" { return nil }
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !title.isEmpty else { return nil }
        if lowWristSignalKeywords.contains(where: { title.contains($0) }) { return nil }
        if ["跑步", "慢跑", "快走", "健走", "单车", "骑行", "椭圆机", "划船机", "跳绳", "爬楼", "游泳", "滑雪机", "treadmill", "cycling", "elliptical", "jump rope"].contains(where: { title.contains($0) }) {
            return nil
        }

        // 1. 支撑推（俯卧撑 / 双杠臂屈伸）
        if ["俯卧撑", "push-up", "push up", "pushup"].contains(where: { title.contains($0) }) { return .pushup }
        if ["双杠臂屈伸", "双杠撑", "凳上臂屈伸", "板凳臂屈伸", "屈臂撑", "臂屈伸撑", "tricep dip", "chest dip"].contains(where: { title.contains($0) }) || title == "dip" {
            return .dip
        }
        // 2. 面拉 / 直臂下压 / 直立划船 / 耸肩
        if ["面拉", "拉脸", "face pull"].contains(where: { title.contains($0) }) { return .facePull }
        if ["直臂下压", "直臂下拉", "哑铃上拉", "直臂上拉", "straight arm", "pullover"].contains(where: { title.contains($0) }) {
            return .straightArmPulldown
        }
        if ["直立划船", "立姿划船", "斜向上提拉", "提拉", "upright row"].contains(where: { title.contains($0) }) {
            return .uprightRow
        }
        if ["耸肩", "shrug"].contains(where: { title.contains($0) }) { return .shrug }
        // 3. 背部下拉 / 引体 / 划船
        if ["引体向上", "引体", "pull-up", "pull up", "chin-up", "chin up"].contains(where: { title.contains($0) }) {
            return .pullupChinup
        }
        if !title.contains("三头") && !title.contains("下压"),
           ["高位下拉", "拉背", "下拉", "pulldown", "pull-down"].contains(where: { title.contains($0) }) {
            return .latPulldown
        }
        if ["坐姿划船", "坐姿绳索划船", "坐姿器械划船", "低位划船", "seated row", "cable row"].contains(where: { title.contains($0) }) {
            return .cableSeatedRow
        }
        if !title.contains("划船机"),
           ["俯身划船", "杠铃划船", "哑铃划船", "单臂划船", "t杠", "海豹划船", "潘德雷", "划船", "bent over row", "dumbbell row", "barbell row", "row"].contains(where: { title.contains($0) }) {
            return .bentOverRow
        }
        // 4. 胸部上斜 / 下斜 / 平板卧推 / 夹胸飞鸟
        if ["上斜卧推", "上斜哑铃卧推", "上斜杠铃卧推", "上斜史密斯", "上斜推胸", "上斜胸推", "incline press", "incline bench"].contains(where: { title.contains($0) }),
           !title.contains("飞鸟") && !title.contains("夹胸") {
            return .chestInclinePress
        }
        if ["下斜卧推", "下斜推胸", "下斜胸推", "decline press", "decline bench"].contains(where: { title.contains($0) }),
           !title.contains("飞鸟") && !title.contains("夹胸") {
            return .chestDeclinePress
        }
        if ["反向飞鸟", "后束飞鸟", "反向蝴蝶机", "俯身侧平举", "俯身飞鸟", "rear delt", "reverse fly"].contains(where: { title.contains($0) }) {
            return .rearDeltFly
        }
        if ["蝴蝶机", "夹胸", "飞鸟", "pec deck", "chest fly", "cable fly", "dumbbell fly"].contains(where: { title.contains($0) }) {
            return .chestFlyPecdeck
        }
        if ["卧推", "推胸", "胸推", "bench press", "chest press", "floor press"].contains(where: { title.contains($0) }) {
            return .chestFlatPress
        }
        // 5. 肩部推举与平举
        if ["侧平举", "lateral raise"].contains(where: { title.contains($0) }) { return .lateralRaise }
        if ["前平举", "front raise"].contains(where: { title.contains($0) }) { return .frontRaise }
        if !title.contains("腿") && !title.contains("小腿"),
           ["哑铃推肩", "哑铃肩推", "哑铃推举", "阿诺德", "arnold press", "dumbbell shoulder press"].contains(where: { title.contains($0) }) {
            return .overheadPressDumbbell
        }
        if !title.contains("腿") && !title.contains("小腿"),
           ["推肩", "肩推", "推举", "军事推", "过头推", "shoulder press", "overhead press", "military press"].contains(where: { title.contains($0) }) {
            return .overheadPressBarbell
        }
        // 6. 手臂弯举与三头
        if !title.contains("腕") && !title.contains("wrist") && !title.contains("腿"),
           ["锤式", "反握弯举", "对握弯举", "hammer curl", "reverse curl"].contains(where: { title.contains($0) }) {
            return .hammerReverseCurl
        }
        if !title.contains("腕") && !title.contains("wrist") && !title.contains("腿"),
           ["弯举", "curl"].contains(where: { title.contains($0) }) {
            return .bicepCurlSupinated
        }
        if ["三头下压", "绳索下压", "下压", "pushdown", "pressdown"].contains(where: { title.contains($0) }) {
            return .tricepPushdown
        }
        if ["颈后臂屈伸", "过头臂屈伸", "过顶臂屈伸", "法式推举", "overhead tricep", "french press"].contains(where: { title.contains($0) }) {
            return .tricepOverheadExt
        }
        if ["仰卧臂屈伸", "俯身臂屈伸", "碎颅", "臂屈伸", "skull crusher", "kickback", "tricep extension"].contains(where: { title.contains($0) }) {
            return .tricepLyingKickback
        }
        // 7. 下肢复合与动态核心
        if ["弓步", "箭步", "保加利亚", "分腿蹲", "登阶", "lunge", "split squat", "step-up", "step up"].contains(where: { title.contains($0) }) {
            return .lungeSplitSquat
        }
        if ["深蹲", "squat"].contains(where: { title.contains($0) }) { return .squatBarbell }
        if ["硬拉", "罗马尼亚", "早安式", "deadlift", "rdl", "good morning"].contains(where: { title.contains($0) }) {
            return .deadliftHinge
        }
        if ["壶铃摆", "摆荡", "高翻", "抓举", "绳索卷腹", "跪姿卷腹", "俄罗斯转体", "伐木", "kettlebell swing", "clean", "snatch", "cable crunch", "russian twist", "woodchop"].contains(where: { title.contains($0) }) {
            return .kettlebellSwingCore
        }
        return nil
    }

    /// 动作库左上角 `Q` 标统一判定（同时支持云端 OTA Manifest 动态放开更多动作类）。
    static func isAutoDetectSupported(
        exerciseName: String,
        bodyPart: String? = nil,
        isCardio: Bool = false,
        allowedClasses: Set<String>? = nil
    ) -> Bool {
        guard let cls = canonicalClass(forExerciseName: exerciseName, bodyPart: bodyPart, isCardio: isCardio) else {
            return false
        }
        if let allowedClasses, !allowedClasses.isEmpty {
            return allowedClasses.contains(cls.rawValue)
        }
        return true
    }
}

// MARK: - 解剖学前臂坐标系归一化（同时消除左右手 + 表冠朝左/朝右差异）

enum BojiQ2AnatomicalNormalizer {
    /// 将手表原始传感帧统一映射到「标准左手、表冠朝右」解剖学前臂坐标系。
    /// - crownOnLeft = true（屏幕倒置 180° 佩戴）时，手表本体 X/Y 轴同步翻转 180°，旋转前先回正；
    /// - isRightWrist = true（右手佩戴）时，对设备系 X 轴做左右镜像并同步调整手性角速度符号。
    static func normalize(
        ux: Double, uy: Double, uz: Double,
        gx: Double, gy: Double, gz: Double,
        gravX: Double, gravY: Double, gravZ: Double,
        isRightWrist: Bool,
        crownOnLeft: Bool
    ) -> (u: (Double, Double, Double), g: (Double, Double, Double), r: (Double, Double, Double)) {
        // 1. 表冠在左侧 = 手表绕屏幕法线 Z 旋转 180°
        let cSign = crownOnLeft ? -1.0 : 1.0
        var lux = ux * cSign
        let luy = uy * cSign
        let luz = uz
        var lgvx = gravX * cSign
        let lgvy = gravY * cSign
        let lgvz = gravZ
        let lrx = gx * cSign
        let lry = gy * cSign
        let lrz = gz

        // 2. 归一化单位重力
        let glen = max(1e-6, sqrt(lgvx * lgvx + lgvy * lgvy + lgvz * lgvz))
        lgvx /= glen
        let ngy = lgvy / glen
        let ngz = lgvz / glen

        // 3. 右手佩戴镜像回标准左手系（X 轴取反，角速度 Y/Z 保持手性一致）
        if isRightWrist {
            lux = -lux
            lgvx = -lgvx
            return (
                u: (lux, luy, luz),
                g: (lgvx, ngy, ngz),
                r: (lrx, -lry, -lrz)
            )
        }
        return (
            u: (lux, luy, luz),
            g: (lgvx, ngy, ngz),
            r: (lrx, lry, lrz)
        )
    }
}

// MARK: - 止血抗误报物理闸门（周期波形自相似度 + 步行步态谱特征）

enum BojiQ2AntiFalsePositiveGate {
    /// 计算一次候选组内相邻周期波形的平均余弦自相似度（0...1）。
    /// 真实力量组每次行程波形高度一致（通常 0.65...0.95）；调器械/喝水/玩手机/随意晃手通常 < 0.45。
    static func cycleSelfSimilarity(
        samples: [BojiSenseMotionSample],
        repTimestamps: [TimeInterval],
        archetype: BojiKinematicArchetype,
        sampleRateHz: Double = 50.0
    ) -> Double {
        guard samples.count >= 60 else { return 0 }
        let kin = BojiRepCounter.extractKinematics(samples: samples, sampleRateHz: sampleRateHz)
        let rawSignal: [Double] = {
            if archetype.usesGravityTiltChannel {
                return kin.forearmTiltDeg
            }
            let (uPca, _) = BojiRepCounter.projectDominantPCA(kin.userAccel)
            let (_, d) = BojiRepCounter.leakyIntegrateVelocityAndDisplacement(uPca, sampleRateHz: sampleRateHz)
            return d
        }()
        guard rawSignal.count == samples.count else { return 0 }
        let smoothed = BojiRepCounter.doublePassMovingAverage(rawSignal, radius: max(2, Int(sampleRateHz * 0.08)))

        // 构建周期边界索引：优先按 repTimestamps 中点切分，不足时回退均分
        var bounds: [Int] = []
        if repTimestamps.count >= 2 {
            var peakIndices: [Int] = []
            peakIndices.reserveCapacity(repTimestamps.count)
            for ts in repTimestamps {
                if let idx = samples.firstIndex(where: { $0.t >= ts }) {
                    peakIndices.append(idx)
                }
            }
            if peakIndices.count >= 2 {
                let firstStep = max(10, (peakIndices[1] - peakIndices[0]) / 2)
                bounds.append(max(0, peakIndices[0] - firstStep))
                for i in 0..<(peakIndices.count - 1) {
                    bounds.append((peakIndices[i] + peakIndices[i + 1]) / 2)
                }
                let lastStep = max(10, (peakIndices[peakIndices.count - 1] - peakIndices[peakIndices.count - 2]) / 2)
                bounds.append(min(smoothed.count - 1, peakIndices[peakIndices.count - 1] + lastStep))
            }
        }
        if bounds.count < 3 {
            let k = max(2, min(6, repTimestamps.count))
            bounds = (0...k).map { ($0 * (smoothed.count - 1)) / k }
        }

        let bins = 32
        var templates: [[Double]] = []
        for i in 0..<(bounds.count - 1) {
            let a = bounds[i]
            let b = bounds[i + 1]
            guard b - a >= 12 else { continue }
            let slice = Array(smoothed[a...b])
            let resampled = resampleNormalized(slice, bins: bins)
            if !resampled.isEmpty { templates.append(resampled) }
        }
        guard templates.count >= 2 else { return 0.50 }

        var simSum = 0.0
        var simCount = 0
        for i in 0..<(templates.count - 1) {
            let dot = zip(templates[i], templates[i + 1]).reduce(0.0) { $0 + $1.0 * $1.1 }
            simSum += max(0.0, min(1.0, dot))
            simCount += 1
        }
        return simCount > 0 ? (simSum / Double(simCount)) : 0.50
    }

    /// 硬件活动状态延迟时的物理兜底走路检测：
    /// 识别典型健身房走路特征（低幅竖直脚步冲击谐波 + 垂臂平稳摆动 + 缺乏大扭矩发力）。
    static func isLikelyWalkingMotion(samples: [BojiSenseMotionSample], sampleRateHz: Double = 50.0) -> Bool {
        guard samples.count >= Int(sampleRateHz * 2.5) else { return false }
        let kin = BojiRepCounter.extractKinematics(samples: samples, sampleRateHz: sampleRateHz)
        let n = samples.count
        let linRMS = sqrt(samples.reduce(0.0) { $0 + pow($1.dynamicAccelMagnitude, 2) } / Double(n))
        let gyroRMS = sqrt(samples.reduce(0.0) { $0 + pow($1.gyroMagnitude, 2) } / Double(n))
        // 剧烈训练动作一般角速度或线性加速度远超慢走；过强力量动作用神经/硬件判定，不误杀
        guard linRMS >= 0.08 && linRMS <= 0.34 && gyroRMS >= 0.30 && gyroRMS <= 1.65 else { return false }

        // 检查竖直加速度在 1.5~2.3Hz（步频 90~138 步/分）是否出现强周期谐波，而手臂倾角恰为其半频（0.75~1.15Hz）
        let vz = kin.verticalAccel
        let tilt = kin.forearmTiltDeg
        guard vz.count == n, tilt.count == n else { return false }
        let vzCorr = normalizedLagCorrelation(vz, minLag: Int(sampleRateHz * 0.42), maxLag: Int(sampleRateHz * 0.68))
        let tiltCorr = normalizedLagCorrelation(tilt, minLag: Int(sampleRateHz * 0.85), maxLag: Int(sampleRateHz * 1.35))
        let sortedTilt = tilt.sorted()
        let tiltSpan = sortedTilt[Int(Double(n - 1) * 0.92)] - sortedTilt[Int(Double(n - 1) * 0.08)]
        // 走路特征：竖直脚步 2x 谐波清晰 + 垂臂摆幅 18~62° + 无大重量低频滞留
        return vzCorr >= 0.52 && tiltCorr >= 0.55 && tiltSpan >= 16.0 && tiltSpan <= 64.0
    }

    private static func resampleNormalized(_ values: [Double], bins: Int) -> [Double] {
        guard values.count >= 2, bins >= 4 else { return [] }
        var out = [Double](repeating: 0, count: bins)
        let step = Double(values.count - 1) / Double(bins - 1)
        for i in 0..<bins {
            let pos = Double(i) * step
            let lo = Int(floor(pos))
            let hi = min(values.count - 1, lo + 1)
            let frac = pos - Double(lo)
            out[i] = values[lo] * (1.0 - frac) + values[hi] * frac
        }
        let mean = out.reduce(0, +) / Double(bins)
        for i in 0..<bins { out[i] -= mean }
        let norm = sqrt(out.reduce(0) { $0 + $1 * $1 })
        guard norm > 1e-6 else { return [] }
        for i in 0..<bins { out[i] /= norm }
        return out
    }

    private static func normalizedLagCorrelation(_ s: [Double], minLag: Int, maxLag: Int) -> Double {
        let n = s.count
        guard maxLag > minLag, maxLag < n - 10 else { return 0 }
        let mean = s.reduce(0, +) / Double(n)
        let centered = s.map { $0 - mean }
        var best = 0.0
        for lag in stride(from: minLag, through: maxLag, by: 2) {
            var num = 0.0, d1 = 0.0, d2 = 0.0
            let limit = n - lag
            for i in 0..<limit {
                let a = centered[i]
                let b = centered[i + lag]
                num += a * b
                d1 += a * a
                d2 += b * b
            }
            let denom = sqrt(d1 * d2)
            if denom > 1e-6 {
                best = max(best, num / denom)
            }
        }
        return best
    }
}

// MARK: - 无损 50Hz 10 通道二进制压缩编解码（Int16 量化 + zlib，30 秒一整组约 15–22 KB）

enum BojiQ2LosslessCodec {
    private static let magic: [UInt8] = [0x42, 0x51, 0x32, 0x53] // "BQ2S"
    private static let version: UInt8 = 1

    /// 编码完整 50Hz 样本序列：每帧 10 个 Int16（dt_ms, ux, uy, uz, gvx, gvy, gvz, gx, gy, gz）。
    static func encode(_ samples: [BojiSenseMotionSample]) -> Data {
        guard !samples.isEmpty else { return Data() }
        var raw = Data()
        raw.reserveCapacity(8 + samples.count * 20)
        raw.append(contentsOf: magic)
        raw.append(version)
        raw.append(10) // channels
        var countLE = UInt32(samples.count).littleEndian
        withUnsafeBytes(of: &countLE) { raw.append(contentsOf: $0) }

        func clampI16(_ v: Double, scale: Double) -> Int16 {
            let scaled = (v.isFinite ? v : 0) * scale
            return Int16(max(-32767.0, min(32767.0, scaled.rounded())))
        }

        var prevT = samples[0].t
        for s in samples {
            let dtMs = max(0.0, min(32000.0, (s.t - prevT) * 1000.0))
            prevT = s.t
            let u = s.linearAccelVector
            let g = s.gravityVector ?? (0.0, -1.0, 0.0)
            let vals: [Int16] = [
                clampI16(dtMs, scale: 1.0),
                clampI16(u.0, scale: 4000.0),
                clampI16(u.1, scale: 4000.0),
                clampI16(u.2, scale: 4000.0),
                clampI16(g.0, scale: 10000.0),
                clampI16(g.1, scale: 10000.0),
                clampI16(g.2, scale: 10000.0),
                clampI16(s.gx, scale: 2000.0),
                clampI16(s.gy, scale: 2000.0),
                clampI16(s.gz, scale: 2000.0)
            ]
            for v in vals {
                var le = v.littleEndian
                withUnsafeBytes(of: &le) { raw.append(contentsOf: $0) }
            }
        }
        return compressZlib(raw) ?? raw
    }

    /// 解码无损 50Hz 压缩块，还原完整 `BojiSenseMotionSample` 数组（用于本地验证、端侧重放与单元测试）。
    static func decode(_ data: Data) -> [BojiSenseMotionSample] {
        guard !data.isEmpty else { return [] }
        let raw: Data = {
            if data.count >= 4 && Array(data.prefix(4)) == magic { return data }
            return decompressZlib(data) ?? data
        }()
        guard raw.count >= 10, Array(raw.prefix(4)) == magic else { return [] }
        let count = raw.subdata(in: 6..<10).withUnsafeBytes { $0.load(as: UInt32.self).littleEndian }
        let n = Int(count)
        guard n > 0, raw.count >= 10 + n * 20 else { return [] }
        var out: [BojiSenseMotionSample] = []
        out.reserveCapacity(n)
        var t = 0.0
        raw.withUnsafeBytes { buf in
            let base = buf.baseAddress!.advanced(by: 10)
            for i in 0..<n {
                let row = base.advanced(by: i * 20)
                func readI16(_ idx: Int) -> Double {
                    let v = row.advanced(by: idx * 2).loadUnaligned(as: Int16.self).littleEndian
                    return Double(v)
                }
                t += readI16(0) / 1000.0
                let ux = readI16(1) / 4000.0
                let uy = readI16(2) / 4000.0
                let uz = readI16(3) / 4000.0
                let gvx = readI16(4) / 10000.0
                let gvy = readI16(5) / 10000.0
                let gvz = readI16(6) / 10000.0
                let gx = readI16(7) / 2000.0
                let gy = readI16(8) / 2000.0
                let gz = readI16(9) / 2000.0
                out.append(BojiSenseMotionSample(
                    t: t,
                    ax: ux + gvx,
                    ay: uy + gvy,
                    az: uz + gvz,
                    gx: gx, gy: gy, gz: gz,
                    ux: ux, uy: uy, uz: uz,
                    gvx: gvx, gvy: gvy, gvz: gvz
                ))
            }
        }
        return out
    }

    private static func compressZlib(_ source: Data) -> Data? {
        #if canImport(Compression)
        let dstCap = max(64, source.count + 64)
        var dst = Data(count: dstCap)
        let written = dst.withUnsafeMutableBytes { dstPtr in
            source.withUnsafeBytes { srcPtr in
                compression_encode_buffer(
                    dstPtr.bindMemory(to: UInt8.self).baseAddress!,
                    dstCap,
                    srcPtr.bindMemory(to: UInt8.self).baseAddress!,
                    source.count,
                    nil,
                    COMPRESSION_ZLIB
                )
            }
        }
        guard written > 0 else { return nil }
        dst.count = written
        return dst
        #else
        return nil
        #endif
    }

    private static func decompressZlib(_ source: Data) -> Data? {
        #if canImport(Compression)
        var dstCap = max(4096, source.count * 8)
        for _ in 0..<4 {
            var dst = Data(count: dstCap)
            let written = dst.withUnsafeMutableBytes { dstPtr in
                source.withUnsafeBytes { srcPtr in
                    compression_decode_buffer(
                        dstPtr.bindMemory(to: UInt8.self).baseAddress!,
                        dstCap,
                        srcPtr.bindMemory(to: UInt8.self).baseAddress!,
                        source.count,
                        nil,
                        COMPRESSION_ZLIB
                    )
                }
            }
            if written > 0 && written < dstCap {
                dst.count = written
                return dst
            }
            dstCap *= 2
        }
        return nil
        #else
        return nil
        #endif
    }
}

// MARK: - 无损 50Hz 样本上传协议与 OTA 模型清单契约

struct BojiQ2CaptureRecord: Codable, Identifiable, Equatable, Sendable {
    enum CollectorSource: String, Codable, Sendable {
        case seedCollector = "seed_collector"
        case seedNegativeBurst = "seed_negative_burst"
        case seedIntersetAuto = "seed_interset_auto"
        case userConfirmed = "user_confirmed"
        case userCorrectedExercise = "user_corrected_exercise"
        case userCorrectedReps = "user_corrected_reps"
        case userRejectedFP = "user_rejected_fp"
        case userManualFnRecovery = "user_manual_fn_recovery"
    }

    var schemaVersion: Int = 2
    var id: UUID = UUID()
    var recordedAt: Date = Date()
    var collectorSource: CollectorSource
    var wristSide: String // "left" | "right"
    var crownSide: String // "left" | "right"
    var watchModel: String
    var watchOSVersion: String
    var appBuild: Int
    var canonicalClass: String
    var libraryID: String?
    var exerciseName: String
    var equipment: String?
    var weightKg: Double?
    var trueReps: Int
    var predictedClass: String?
    var predictedReps: Int?
    var repConfidence: Double?
    var sessionUUID: String?
    var avgHR: Int?
    var peakHR: Int?
    var durationSec: Double
    var sampleRateHz: Double = 50.0
    var sampleCount: Int
    /// Base64 编码的 `BojiQ2LosslessCodec.encode(...)` 无损压缩 10 通道波形。
    var imuBinaryBase64: String
    var uploaded: Bool = false

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case id
        case recordedAt = "recorded_at"
        case collectorSource = "collector_source"
        case wristSide = "wrist_side"
        case crownSide = "crown_side"
        case watchModel = "watch_model"
        case watchOSVersion = "watchos_version"
        case appBuild = "app_build"
        case canonicalClass = "canonical_class"
        case libraryID = "library_id"
        case exerciseName = "exercise_name"
        case equipment
        case weightKg = "weight_kg"
        case trueReps = "true_reps"
        case predictedClass = "predicted_class"
        case predictedReps = "predicted_reps"
        case repConfidence = "rep_confidence"
        case sessionUUID = "session_uuid"
        case avgHR = "avg_hr"
        case peakHR = "peak_hr"
        case durationSec = "duration_sec"
        case sampleRateHz = "sample_rate_hz"
        case sampleCount = "sample_count"
        case imuBinaryBase64 = "imu_binary_base64"
        case uploaded
    }
}

struct BojiQ2ModelManifest: Codable, Equatable, Sendable {
    var modelVersion: String
    var taxonomyVersion: Int
    var minAppBuild: Int
    var downloadURL: String?
    var sha256: String?
    var fileSizeBytes: Int?
    var supportedClasses: [String]
    var classLabels: [String]
    var stateLabels: [String]
    var notes: String?
    var publishedAt: String?

    enum CodingKeys: String, CodingKey {
        case modelVersion = "model_version"
        case taxonomyVersion = "taxonomy_version"
        case minAppBuild = "min_app_build"
        case downloadURL = "download_url"
        case sha256
        case fileSizeBytes = "file_size_bytes"
        case supportedClasses = "supported_classes"
        case classLabels = "class_labels"
        case stateLabels = "state_labels"
        case notes
        case publishedAt = "published_at"
    }

    static let builtinFallback = BojiQ2ModelManifest(
        modelVersion: "q1.0-builtin",
        taxonomyVersion: BojiQ2Taxonomy.version,
        minAppBuild: 219,
        downloadURL: nil,
        sha256: nil,
        fileSizeBytes: nil,
        supportedClasses: BojiQ2Taxonomy.positiveClasses.map(\.rawValue),
        classLabels: BojiQ2Taxonomy.positiveClasses.map(\.rawValue),
        stateLabels: ["active_set"] + BojiQ2Taxonomy.negativeClasses.map(\.rawValue),
        notes: "内置底座模型（支持 28 类标准原型，采集真机数据后可 OTA 无感升级）",
        publishedAt: nil
    )
}

// MARK: - 场次上下文先验（HMM）+ 个人 64 维 Embedding 记忆 + 空白模板动作推理

struct BojiQ2Candidate: Codable, Identifiable, Equatable, Sendable {
    var canonicalClass: BojiQ2CanonicalClass
    var exerciseName: String
    var confidence: Double
    var id: String { canonicalClass.rawValue }
}

struct BojiQ2SetPrediction: Equatable, Sendable {
    var isNegativeNoise: Bool
    var negativeClass: BojiQ2CanonicalClass?
    var activeProbability: Double
    var candidates: [BojiQ2Candidate]
    var embedding: [Float]?
    var usedQ2NeuralModel: Bool
}

/// 场次上下文贝叶斯先验：同一场训练里，继续练同一动作的概率最高，其次是同肌群分化动作。
final class BojiQ2SessionPrior {
    private var recentClasses: [BojiQ2CanonicalClass] = []
    private var preferredNameByClass: [BojiQ2CanonicalClass: String] = [:]

    func reset() {
        recentClasses.removeAll()
    }

    func recordConfirmed(canonicalClass: BojiQ2CanonicalClass, exerciseName: String) {
        guard !canonicalClass.isNegative else { return }
        recentClasses.append(canonicalClass)
        if recentClasses.count > 24 { recentClasses.removeFirst(recentClasses.count - 24) }
        if !exerciseName.isEmpty {
            preferredNameByClass[canonicalClass] = exerciseName
        }
    }

    func preferredName(for cls: BojiQ2CanonicalClass) -> String {
        preferredNameByClass[cls] ?? cls.defaultExerciseName
    }

    func priorMultiplier(for candidate: BojiQ2CanonicalClass) -> Double {
        guard let last = recentClasses.last else { return 1.0 }
        if candidate == last { return 2.45 }
        if recentClasses.suffix(4).contains(candidate) { return 1.65 }
        if candidate.muscleGroup == last.muscleGroup { return 1.35 }
        // 常见推拉分化联动（胸+三头、背+二头、肩+臂）
        let pair = Set([candidate.muscleGroup, last.muscleGroup])
        if pair == ["胸部", "手臂"] || pair == ["背部", "手臂"] || pair == ["胸部", "肩部"] {
            return 1.15
        }
        return 0.88
    }
}

/// 端侧个人动作 Embedding 原型记忆（支持 64 维神经网络 Embedding 或 12 维物理签名 Few-Shot 匹配）。
final class BojiQ2PrototypeMemory {
    struct Entry: Codable {
        var canonicalClass: String
        var exerciseName: String
        var vector: [Float]
        var count: Int
        var updatedAt: Date
    }

    static let shared = BojiQ2PrototypeMemory()
    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    private let storageKey = "boji.q2.prototype.memory.v1"

    private init() { load() }

    func update(canonicalClass: BojiQ2CanonicalClass, exerciseName: String, vector: [Float]) {
        guard !vector.isEmpty else { return }
        let norm = Self.l2Normalize(vector)
        lock.lock()
        if var existing = entries[canonicalClass.rawValue], existing.vector.count == norm.count {
            let alpha: Float = 1.0 / Float(min(existing.count + 1, 8))
            var merged = [Float](repeating: 0, count: norm.count)
            for i in 0..<norm.count {
                merged[i] = existing.vector[i] * (1.0 - alpha) + norm[i] * alpha
            }
            existing.vector = Self.l2Normalize(merged)
            existing.count += 1
            existing.exerciseName = exerciseName.isEmpty ? existing.exerciseName : exerciseName
            existing.updatedAt = Date()
            entries[canonicalClass.rawValue] = existing
        } else {
            entries[canonicalClass.rawValue] = Entry(
                canonicalClass: canonicalClass.rawValue,
                exerciseName: exerciseName,
                vector: norm,
                count: 1,
                updatedAt: Date()
            )
        }
        let snapshot = entries
        lock.unlock()
        if let data = try? JSONEncoder().encode(snapshot) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }

    func similarityScores(for vector: [Float]) -> [BojiQ2CanonicalClass: Double] {
        guard !vector.isEmpty else { return [:] }
        let q = Self.l2Normalize(vector)
        lock.lock()
        let snapshot = entries
        lock.unlock()
        var out: [BojiQ2CanonicalClass: Double] = [:]
        for (raw, entry) in snapshot where entry.vector.count == q.count {
            guard let cls = BojiQ2CanonicalClass(rawValue: raw), !cls.isNegative else { continue }
            var dot: Float = 0
            for i in 0..<q.count { dot += q[i] * entry.vector[i] }
            out[cls] = Double(max(0, min(1, dot)))
        }
        return out
    }

    func preferredExerciseName(for cls: BojiQ2CanonicalClass) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return entries[cls.rawValue]?.exerciseName
    }

    static func l2Normalize(_ v: [Float]) -> [Float] {
        let sum = v.reduce(Float(0)) { $0 + $1 * $1 }
        let denom = sqrt(max(sum, 1e-8))
        return v.map { $0 / denom }
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([String: Entry].self, from: data) else { return }
        entries = decoded
    }
}

// MARK: - BOJI Q2.0 Core ML OTA 模型加载与多窗整组推理器

final class BojiQ2CoreModelRunner {
    static let shared = BojiQ2CoreModelRunner()
    static let q2WindowLength = 200 // 4.0 秒 @ 50Hz

    #if canImport(CoreML)
    private var q2Model: MLModel?
    #endif
    private let lock = NSLock()
    private(set) var installedModelVersion: String = "q1.0-builtin"
    private var classLabels: [BojiQ2CanonicalClass] = BojiQ2Taxonomy.positiveClasses

    static var modelsDirectoryURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("boji_q2_models", isDirectory: true)
    }

    static var activeCompiledModelURL: URL {
        modelsDirectoryURL.appendingPathComponent("BojiQ2Core_active.mlmodelc", isDirectory: true)
    }

    static var activeManifestURL: URL {
        modelsDirectoryURL.appendingPathComponent("manifest.json")
    }

    private init() {
        reloadInstalledModel()
    }

    var isQ2NeuralActive: Bool {
        #if canImport(CoreML)
        lock.lock()
        defer { lock.unlock() }
        return q2Model != nil
        #else
        return false
        #endif
    }

    /// 计算文件 SHA-256 十六进制字符串（用于 OTA 模型安全校验）。
    static func sha256Hex(of data: Data) -> String {
        #if canImport(CryptoKit)
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
        #else
        return ""
        #endif
    }

    /// 用于 iPhone → Watch 传输已编译 `.mlmodelc` 目录的单文件归档格式（watchOS 不支持就地调用 `MLModel.compileModel`）。
    private struct CompiledModelArchive: Codable {
        let files: [String: Data]
    }

    static var watchTransferBundleURL: URL {
        modelsDirectoryURL.appendingPathComponent("BojiQ2Core_watch.q2bundle")
    }

    /// 把本机已安装的 `.mlmodelc` 目录打包为单文件 `.q2bundle`，供 iPhone 通过 `WCSession.transferFile` 推送给 Apple Watch。
    func exportCompiledBundleForWatch() -> URL? {
        let fm = FileManager.default
        let compiledDir = Self.activeCompiledModelURL
        guard fm.fileExists(atPath: compiledDir.path) else { return nil }
        guard let enumerator = fm.enumerator(
            at: compiledDir,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }

        let basePath = compiledDir.standardizedFileURL.path
        var files: [String: Data] = [:]
        for case let fileURL as URL in enumerator {
            let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey])
            guard values?.isRegularFile == true else { continue }
            let fullPath = fileURL.standardizedFileURL.path
            guard fullPath.hasPrefix(basePath + "/") else { continue }
            let relPath = String(fullPath.dropFirst(basePath.count + 1))
            guard !relPath.isEmpty, let data = try? Data(contentsOf: fileURL) else { continue }
            files[relPath] = data
        }
        guard !files.isEmpty else { return nil }

        do {
            try fm.createDirectory(at: Self.modelsDirectoryURL, withIntermediateDirectories: true)
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            let encoded = try encoder.encode(CompiledModelArchive(files: files))
            let outURL = Self.watchTransferBundleURL
            try encoded.write(to: outURL, options: [.atomic])
            return outURL
        } catch {
            return nil
        }
    }

    /// 将 `.q2bundle` 解包为临时 `.mlmodelc` 目录（附安全路径防穿越校验）。
    private static func unpackCompiledBundle(_ bundleURL: URL) throws -> URL {
        let data = try Data(contentsOf: bundleURL)
        let archive = try PropertyListDecoder().decode(CompiledModelArchive.self, from: data)
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("BojiQ2_\(UUID().uuidString).mlmodelc", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let baseStd = tempDir.standardizedFileURL.path
        for (relPath, content) in archive.files {
            guard !relPath.isEmpty, !relPath.hasPrefix("/"), !relPath.contains("..") else { continue }
            let dest = tempDir.appendingPathComponent(relPath).standardizedFileURL
            guard dest.path.hasPrefix(baseStd + "/") else { continue }
            try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            try content.write(to: dest, options: [.atomic])
        }
        return tempDir
    }

    /// 原子安装并加载新版模型：iOS 支持编译 `.mlmodel` 或安装 `.q2bundle`/`.mlmodelc`；watchOS 直接解包安装由 iPhone 预编译的 `.q2bundle`/`.mlmodelc`。
    @discardableResult
    func installAndCompileModel(from rawModelURL: URL, manifest: BojiQ2ModelManifest) -> Bool {
        #if canImport(CoreML)
        do {
            let fm = FileManager.default
            let ext = rawModelURL.pathExtension.lowercased()
            let compiledTemp: URL

            if ext == "q2bundle" {
                compiledTemp = try Self.unpackCompiledBundle(rawModelURL)
            } else if ext == "mlmodelc" {
                let staging = fm.temporaryDirectory.appendingPathComponent("BojiQ2_\(UUID().uuidString).mlmodelc", isDirectory: true)
                try fm.copyItem(at: rawModelURL, to: staging)
                compiledTemp = staging
            } else {
                #if os(watchOS)
                // watchOS 不提供 MLModel.compileModel(at:)，仅接收 iPhone 预编译的 .q2bundle / .mlmodelc
                return false
                #else
                if let expectedHash = manifest.sha256?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                   !expectedHash.isEmpty {
                    let data = try Data(contentsOf: rawModelURL)
                    let actual = Self.sha256Hex(of: data)
                    guard actual == expectedHash else { return false }
                }
                compiledTemp = try MLModel.compileModel(at: rawModelURL)
                #endif
            }

            let loaded = try MLModel(contentsOf: compiledTemp)
            guard Self.interfaceMatchesQ2(loaded) else {
                try? fm.removeItem(at: compiledTemp)
                return false
            }
            try fm.createDirectory(at: Self.modelsDirectoryURL, withIntermediateDirectories: true)
            let dest = Self.activeCompiledModelURL
            if fm.fileExists(atPath: dest.path) {
                try fm.removeItem(at: dest)
            }
            try fm.moveItem(at: compiledTemp, to: dest)
            let manifestData = try JSONEncoder().encode(manifest)
            try manifestData.write(to: Self.activeManifestURL, options: [.atomic])
            reloadInstalledModel()
            return true
        } catch {
            return false
        }
        #else
        return false
        #endif
    }

    /// 重新加载已安装的 OTA 模型（优先 Application Support 热更新版，其次 Bundle 内置版）。
    func reloadInstalledModel() {
        #if canImport(CoreML)
        let fm = FileManager.default
        var loadedManifest: BojiQ2ModelManifest? = nil
        if let mData = try? Data(contentsOf: Self.activeManifestURL),
           let decoded = try? JSONDecoder().decode(BojiQ2ModelManifest.self, from: mData) {
            loadedManifest = decoded
        }
        let candidateURL: URL? = {
            if fm.fileExists(atPath: Self.activeCompiledModelURL.path) {
                return Self.activeCompiledModelURL
            }
            return Bundle.main.url(forResource: "BojiQ2Core", withExtension: "mlmodelc")
        }()
        var nextModel: MLModel? = nil
        if let url = candidateURL,
           let model = try? MLModel(contentsOf: url),
           Self.interfaceMatchesQ2(model) {
            nextModel = model
        }
        lock.lock()
        q2Model = nextModel
        if let m = loadedManifest, nextModel != nil {
            installedModelVersion = m.modelVersion
            let mapped = m.classLabels.compactMap(BojiQ2CanonicalClass.init(rawValue:))
            if !mapped.isEmpty { classLabels = mapped }
        } else if nextModel != nil {
            installedModelVersion = "q2.0-bundled"
            classLabels = BojiQ2Taxonomy.positiveClasses
        } else {
            installedModelVersion = "q1.0-builtin"
            classLabels = BojiQ2Taxonomy.positiveClasses
        }
        lock.unlock()
        #endif
    }

    #if canImport(CoreML)
    private static func interfaceMatchesQ2(_ model: MLModel) -> Bool {
        let inputs = model.modelDescription.inputDescriptionsByName
        let outputs = model.modelDescription.outputDescriptionsByName
        guard let imu = inputs["imu"],
              let shape = imu.multiArrayConstraint?.shape.map(\.intValue),
              shape == [1, 12, q2WindowLength],
              outputs["state_probs"] != nil,
              outputs["exercise_probs"] != nil else {
            return false
        }
        return true
    }
    #endif

    /// 对整组完成后的 50Hz 波形做多滑窗整组投票识别（空白模板开练 + 事后防误报核验核心）。
    func classifyCompletedSet(
        samples: [BojiSenseMotionSample],
        fallbackSegmenter: BojiSetSegmenter,
        sessionPrior: BojiQ2SessionPrior,
        prototypeMemory: BojiQ2PrototypeMemory = .shared
    ) -> BojiQ2SetPrediction {
        // 路径 1：已安装 BOJI Q2.0 12 通道三头模型 → 多滑窗整组投票 + Embedding 融合
        #if canImport(CoreML)
        lock.lock()
        let activeQ2 = q2Model
        let labels = classLabels
        lock.unlock()
        if let activeQ2, samples.count >= Self.q2WindowLength {
            if let q2Pred = runQ2MultiWindow(
                model: activeQ2,
                labels: labels,
                samples: samples,
                sessionPrior: sessionPrior,
                prototypeMemory: prototypeMemory
            ) {
                return q2Pred
            }
        }
        #endif

        // 路径 2：冷启动兜底（用户尚未完成首次 Q2 真机采集前）→ 复用 Q1 8 类 TinyHAR + 生物力学姿态特征 + 场次先验 + 个人记忆
        return runFallbackMultiWindow(
            samples: samples,
            segmenter: fallbackSegmenter,
            sessionPrior: sessionPrior,
            prototypeMemory: prototypeMemory
        )
    }

    #if canImport(CoreML)
    private func runQ2MultiWindow(
        model: MLModel,
        labels: [BojiQ2CanonicalClass],
        samples: [BojiSenseMotionSample],
        sessionPrior: BojiQ2SessionPrior,
        prototypeMemory: BojiQ2PrototypeMemory
    ) -> BojiQ2SetPrediction? {
        let winLen = Self.q2WindowLength
        let strideStep = 50 // 1.0 秒步长
        var starts: [Int] = []
        if samples.count <= winLen {
            starts = [0]
        } else {
            var idx = 0
            while idx + winLen <= samples.count && starts.count < 16 {
                starts.append(idx)
                idx += strideStep
            }
            if let last = starts.last, last + winLen < samples.count {
                starts.append(samples.count - winLen)
            }
        }

        var stateAcc = [Double](repeating: 0, count: 7)
        var exAcc = [Double](repeating: 0, count: labels.count)
        var embAcc: [Float] = []
        var validWindows = 0

        for sIdx in starts {
            let slice = Array(samples[sIdx..<(sIdx + winLen)])
            guard let arr = try? MLMultiArray(shape: [1, 12, NSNumber(value: winLen)], dataType: .float32) else { continue }
            for (t, s) in slice.enumerated() {
                let u = s.linearAccelVector
                let g = s.gravityVector ?? (0.0, -1.0, 0.0)
                let w = s.worldLinearAccelVector
                let channels = [u.0, u.1, u.2, g.0, g.1, g.2, s.gx, s.gy, s.gz, w.0, w.1, w.2]
                for (c, v) in channels.enumerated() {
                    arr[[0, NSNumber(value: c), NSNumber(value: t)]] = NSNumber(value: Float(v.isFinite ? v : 0))
                }
            }
            guard let provider = try? MLDictionaryFeatureProvider(dictionary: ["imu": MLFeatureValue(multiArray: arr)]),
                  let out = try? model.prediction(from: provider),
                  let stArr = out.featureValue(for: "state_probs")?.multiArrayValue,
                  let exArr = out.featureValue(for: "exercise_probs")?.multiArrayValue else { continue }

            validWindows += 1
            for i in 0..<min(7, stArr.count) { stateAcc[i] += max(0, stArr[i].doubleValue) }
            for i in 0..<min(labels.count, exArr.count) { exAcc[i] += max(0, exArr[i].doubleValue) }
            if let embArr = out.featureValue(for: "embedding")?.multiArrayValue, embArr.count > 0 {
                if embAcc.isEmpty { embAcc = [Float](repeating: 0, count: embArr.count) }
                if embAcc.count == embArr.count {
                    for i in 0..<embArr.count { embAcc[i] += embArr[i].floatValue }
                }
            }
        }

        guard validWindows > 0 else { return nil }
        let inv = 1.0 / Double(validWindows)
        for i in 0..<stateAcc.count { stateAcc[i] *= inv }
        for i in 0..<exAcc.count { exAcc[i] *= inv }
        let finalEmb: [Float]? = embAcc.isEmpty ? nil : BojiQ2PrototypeMemory.l2Normalize(embAcc)

        let activeProb = stateAcc[0]
        var bestNegIdx = 1
        var bestNegProb = 0.0
        for i in 1..<7 {
            if stateAcc[i] > bestNegProb {
                bestNegProb = stateAcc[i]
                bestNegIdx = i
            }
        }
        let isNeg = activeProb < 0.48 || bestNegProb > activeProb
        let negClass = isNeg ? BojiQ2Taxonomy.negativeClasses[min(max(0, bestNegIdx - 1), BojiQ2Taxonomy.negativeClasses.count - 1)] : nil

        let memScores = finalEmb.map { prototypeMemory.similarityScores(for: $0) } ?? [:]
        var scored: [(BojiQ2CanonicalClass, Double)] = []
        for (idx, cls) in labels.enumerated() where !cls.isNegative {
            let base = exAcc[idx]
            let prior = sessionPrior.priorMultiplier(for: cls)
            let memBoost = 1.0 + 0.35 * (memScores[cls] ?? 0)
            scored.append((cls, base * prior * memBoost))
        }
        let totalScore = max(1e-6, scored.reduce(0.0) { $0 + $1.1 })
        let top3 = scored
            .sorted { $0.1 > $1.1 }
            .prefix(3)
            .map { cls, score in
                let name = prototypeMemory.preferredExerciseName(for: cls) ?? sessionPrior.preferredName(for: cls)
                return BojiQ2Candidate(canonicalClass: cls, exerciseName: name, confidence: min(0.99, score / totalScore))
            }

        return BojiQ2SetPrediction(
            isNegativeNoise: isNeg,
            negativeClass: negClass,
            activeProbability: activeProb,
            candidates: top3,
            embedding: finalEmb,
            usedQ2NeuralModel: true
        )
    }
    #endif

    private func runFallbackMultiWindow(
        samples: [BojiSenseMotionSample],
        segmenter: BojiSetSegmenter,
        sessionPrior: BojiQ2SessionPrior,
        prototypeMemory: BojiQ2PrototypeMemory
    ) -> BojiQ2SetPrediction {
        let winLen = BojiSetSegmenter.windowLength
        var pActiveSum = 0.0
        var clsSum = [Double](repeating: 0, count: 8)
        var count = 0
        if samples.count >= winLen {
            var idx = 0
            while idx + winLen <= samples.count && count < 12 {
                if let res = segmenter.infer(Array(samples[idx..<(idx + winLen)])) {
                    pActiveSum += res.activeProbability
                    if res.classProbabilities.count == 8 {
                        for c in 0..<8 { clsSum[c] += res.classProbabilities[c] }
                    }
                    count += 1
                }
                idx += 50
            }
        }
        let avgActive = count > 0 ? pActiveSum / Double(count) : 0.60
        let inv = count > 0 ? 1.0 / Double(count) : 0.0
        for c in 0..<8 { clsSum[c] *= inv }

        // 12 维轻量物理签名（用于个人 Few-Shot 记忆）
        let physEmb = Self.extractPhysicsSignature(samples: samples)
        let memScores = prototypeMemory.similarityScores(for: physEmb)

        // 把 8 类 Q1 原型概率 + 重力朝向粗分映射到 28 类标准原型，再叠加场次先验与个人记忆
        let gMean = Self.meanGravityTuple(samples: samples)
        var scores: [BojiQ2CanonicalClass: Double] = [:]
        for cls in BojiQ2Taxonomy.positiveClasses {
            let archIdx = cls.kinematicArchetype.neuralClassIndex ?? 1
            let baseNeural = (count > 0 && archIdx < 8) ? max(0.03, clsSum[archIdx]) : 0.08
            // 利用重力 Z 分量区分仰卧卧推 vs 站姿推肩，重力 Y 区分下拉 vs 划船
            var postureWeight = 1.0
            switch cls {
            case .chestFlatPress, .chestInclinePress, .chestDeclinePress:
                postureWeight = abs(gMean.2) > 0.45 ? 1.35 : 0.85
            case .overheadPressBarbell, .overheadPressDumbbell:
                postureWeight = abs(gMean.1) > 0.50 ? 1.30 : 0.85
            default:
                break
            }
            let prior = sessionPrior.priorMultiplier(for: cls)
            let memBoost = 1.0 + 0.55 * (memScores[cls] ?? 0)
            scores[cls] = baseNeural * postureWeight * prior * memBoost
        }
        let sum = max(1e-6, scores.values.reduce(0, +))
        let top3 = scores
            .sorted { $0.value > $1.value }
            .prefix(3)
            .map { cls, sc in
                let name = prototypeMemory.preferredExerciseName(for: cls) ?? sessionPrior.preferredName(for: cls)
                return BojiQ2Candidate(canonicalClass: cls, exerciseName: name, confidence: min(0.95, sc / sum))
            }

        return BojiQ2SetPrediction(
            isNegativeNoise: avgActive < 0.36,
            negativeClass: avgActive < 0.36 ? .negRandomFidget : nil,
            activeProbability: avgActive,
            candidates: top3,
            embedding: physEmb,
            usedQ2NeuralModel: false
        )
    }

    private static func meanGravityTuple(samples: [BojiSenseMotionSample]) -> (Double, Double, Double) {
        if let vec = BojiMotionFamilyClassifier.meanGravity(samples: samples), vec.count >= 3 {
            return (vec[0], vec[1], vec[2])
        }
        return (0.0, -1.0, 0.0)
    }

    static func extractPhysicsSignature(samples: [BojiSenseMotionSample]) -> [Float] {
        guard !samples.isEmpty else { return [] }
        let n = Double(samples.count)
        let gMean = Self.meanGravityTuple(samples: samples)
        let uxRMS = sqrt(samples.reduce(0.0) { $0 + pow($1.linearAccelVector.0, 2) } / n)
        let uyRMS = sqrt(samples.reduce(0.0) { $0 + pow($1.linearAccelVector.1, 2) } / n)
        let uzRMS = sqrt(samples.reduce(0.0) { $0 + pow($1.linearAccelVector.2, 2) } / n)
        let gxRMS = sqrt(samples.reduce(0.0) { $0 + $1.gx * $1.gx } / n)
        let gyRMS = sqrt(samples.reduce(0.0) { $0 + $1.gy * $1.gy } / n)
        let gzRMS = sqrt(samples.reduce(0.0) { $0 + $1.gz * $1.gz } / n)
        let kin = BojiRepCounter.extractKinematics(samples: samples, sampleRateHz: 50.0)
        let sortedTilt = kin.forearmTiltDeg.sorted()
        let tiltSpan = sortedTilt.isEmpty ? 0 : (sortedTilt[Int(Double(sortedTilt.count - 1) * 0.92)] - sortedTilt[Int(Double(sortedTilt.count - 1) * 0.08)]) / 120.0
        let vzRMS = sqrt(kin.verticalAccel.reduce(0.0) { $0 + $1 * $1 } / max(1, Double(kin.verticalAccel.count)))
        let raw: [Float] = [
            Float(gMean.0), Float(gMean.1), Float(gMean.2),
            Float(uxRMS), Float(uyRMS), Float(uzRMS),
            Float(gxRMS * 0.3), Float(gyRMS * 0.3), Float(gzRMS * 0.3),
            Float(tiltSpan), Float(vzRMS), Float(min(2.0, n / 1500.0))
        ]
        return BojiQ2PrototypeMemory.l2Normalize(raw)
    }
}

// MARK: - Watch Pro Collector 远控与状态同步消息契约

struct BojiQ2CollectorControlMessage: Codable, Equatable, Sendable {
    enum Action: String, Codable, Sendable {
        case startContinuous
        case markSetStart
        case markSetEnd
        case startNegativeBurst
        case stopCollector
        case pingStatus
    }

    static let messageKey = "boji_q2_collector_cmd"

    var id: UUID = UUID()
    var action: Action
    var canonicalClass: String?
    var exerciseName: String?
    var equipment: String?
    var weightKg: Double?
    var trueReps: Int?
    var burstDurationSec: Int?
}

struct BojiQ2CollectorStatusMessage: Codable, Equatable, Sendable {
    static let messageKey = "boji_q2_collector_status"

    var isActive: Bool
    var mode: String // "idle" | "continuous_idle" | "continuous_set" | "negative_burst"
    var activeClass: String?
    var activeExerciseName: String?
    var elapsedSec: Int
    var capturedSetsCount: Int
    var capturedNegClipsCount: Int
    var installedModelVersion: String
    var updatedAt: Date = Date()
}

import SwiftUI
import UIKit

// BUILD180 · Workout：本轮重设计新增的视图与组件。
// 1. B180MuscleHeatMap      —— 人体正 / 背面肌群热力图（记录页训练 Tab、肌群热力海报共用）
// 2. B180SessionDescriptor  —— 按场次类型生成摘要文案（户外跑 / 室内有氧 / 力量 / 混合）
// 3. 训练完成页的成绩单、分段控件、可折叠逐组明细

// MARK: - 1. 肌群热力图

/// 热力图使用的 8 个肌群。rawValue 是 App 里 `Exercise.muscle` 的中文写法。
enum B180HeatMuscle: String, CaseIterable, Hashable {
    case chest = "胸"
    case back = "背"
    case shoulders = "肩"
    case arms = "手臂"
    case core = "核心"
    case glutes = "臀"
    case thighs = "大腿"
    case calves = "小腿"

    /// 把任意写法的部位名映射到热力图肌群。
    /// 兼容旧数据：腿 → 大腿 + 小腿；腿臀 → 大腿 + 臀；全身 → 全部；有氧 → 不计入。
    static func resolve(_ raw: String) -> [B180HeatMuscle] {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !t.contains("有氧") else { return [] }
        if t.contains("全身") { return B180HeatMuscle.allCases }
        if t.contains("上肢") { return [.chest, .back, .shoulders, .arms] }
        if t.contains("下肢") { return [.thighs, .glutes, .calves] }
        if t.contains("后链") { return [.back, .glutes, .thighs] }
        if t.contains("腿臀") || t.contains("臀腿") { return [.thighs, .glutes] }
        var out: [B180HeatMuscle] = []
        if t.contains("胸") { out.append(.chest) }
        if t.contains("背") || t.contains("背阔") || t.contains("斜方") || t.contains("竖脊") { out.append(.back) }
        if t.contains("肩") || t.contains("三角") { out.append(.shoulders) }
        if t.contains("手臂") || t.contains("臂") || t.contains("二头") || t.contains("三头") || t.contains("前臂") { out.append(.arms) }
        if t.contains("核心") || t.contains("腹") || t.contains("腰") { out.append(.core) }
        if t.contains("臀") { out.append(.glutes) }
        if t.contains("小腿") {
            out.append(.calves)
        }
        if t.contains("大腿") || t.contains("股四") || t.contains("腘绳") || t.contains("股二") {
            out.append(.thighs)
        } else if t.contains("腿") && !t.contains("小腿") {
            out.append(contentsOf: [.thighs, .calves])
        }
        var seen = Set<B180HeatMuscle>()
        return out.filter { seen.insert($0).inserted }
    }

    /// 按组数从多到少排好的部位列表（组数相同按固定顺序），0 组不出现。
    static func ranked(_ sets: [String: Int]) -> [B180MuscleCount] {
        let order = Dictionary(uniqueKeysWithValues: B180HeatMuscle.allCases.enumerated().map { ($0.element, $0.offset) })
        return normalize(sets)
            .map { B180MuscleCount(muscle: $0.key, sets: $0.value) }
            .sorted { $0.sets == $1.sets ? (order[$0.muscle] ?? 0) < (order[$1.muscle] ?? 0) : $0.sets > $1.sets }
    }

    /// 把 `[部位名: 组数]` 归并成 `[肌群: 组数]`。
    static func normalize(_ sets: [String: Int]) -> [B180HeatMuscle: Int] {
        var result: [B180HeatMuscle: Int] = [:]
        for (key, value) in sets where value > 0 {
            for muscle in resolve(key) { result[muscle, default: 0] += value }
        }
        return result
    }
}

// MARK: - 2. 场次摘要（#10：有氧 / 跑步不再显示「X 个动作 · 已完成 X 组」）

enum B180SessionDescriptor {
    /// 一段有氧（一条有氧动作的有效完成组合计）。
    struct CardioPart: Equatable {
        var title: String
        var symbol: String
        var seconds: Int
        var km: Double
        var incline: Double?
        var speed: Double?
        var isOutdoorRun: Bool
        var isRun: Bool
    }

    enum Kind: Equatable {
        case empty
        case strength
        case cardio
        case mixed
    }

    // MARK: 统计

    static func strengthStats(_ exercises: [Exercise]) -> (exercises: Int, sets: Int) {
        let strength = exercises.filter { !$0.isCardioExercise }
        let sets = strength.flatMap(\.sets).filter(\.validCompletion).count
        return (strength.count, sets)
    }

    static func cardioParts(_ exercises: [Exercise], session: WorkoutSession? = nil) -> [CardioPart] {
        var parts: [CardioPart] = []
        for exercise in exercises where exercise.isCardioExercise {
            let valid = exercise.sets.filter(\.validCompletion)
            guard !valid.isEmpty else { continue }
            let seconds = valid.reduce(0) { $0 + max(0, $1.durationSeconds ?? 0) }
            let km = valid.reduce(0.0) { $0 + max(0, $1.distanceKM ?? 0) }
            let inclines = valid.compactMap(\.inclinePercent).filter { $0 > 0 }
            let speeds = valid.compactMap(\.speedKMH).filter { $0 > 0 }
            let runMode = exercise.sets.compactMap(\.runMode).first
            let isRun = exercise.isRunningExercise
            let isOutdoor = runMode == BojiRunMode.outdoor.rawValue
                || (runMode == nil && isRun && session?.sessionKind == .outdoorRun)
            let machineRaw = exercise.sets.compactMap(\.cardioMachine).first
            let machine = machineRaw.flatMap { BojiCardioMachineKind(rawValue: $0) }
            let title: String
            let symbol: String
            if isOutdoor {
                title = BojiRunMode.outdoor.title
                symbol = BojiRunMode.outdoor.icon
            } else if runMode == BojiRunMode.treadmill.rawValue {
                title = BojiRunMode.treadmill.title
                symbol = BojiRunMode.treadmill.icon
            } else if let machine {
                title = machine.displayTitle(forExerciseName: exercise.displayName)
                symbol = machine.symbol
            } else {
                title = exercise.displayName
                symbol = isRun ? "figure.run" : "figure.mixed.cardio"
            }
            parts.append(CardioPart(
                title: title,
                symbol: symbol,
                seconds: seconds,
                km: km,
                incline: inclines.isEmpty ? nil : inclines.reduce(0, +) / Double(inclines.count),
                speed: speeds.isEmpty ? nil : speeds.reduce(0, +) / Double(speeds.count),
                isOutdoorRun: isOutdoor,
                isRun: isRun
            ))
        }
        // 室内有氧工作台的整场汇总（CardioSessionDetail）比单组字段更全：只有一段有氧时用它补齐缺的值。
        if let detail = session?.cardioDetail {
            if parts.isEmpty, detail.elapsedSeconds > 0 {
                parts.append(CardioPart(
                    title: detail.displayTitle,
                    symbol: detail.machine.symbol,
                    seconds: detail.elapsedSeconds,
                    km: max(0, detail.distanceKM),
                    incline: detail.avgInclinePercent > 0 ? detail.avgInclinePercent : nil,
                    speed: detail.avgSpeedKMH > 0 ? detail.avgSpeedKMH : nil,
                    isOutdoorRun: false,
                    isRun: detail.machine == .treadmill
                ))
            } else if parts.count == 1 {
                if parts[0].seconds <= 0 { parts[0].seconds = max(0, detail.elapsedSeconds) }
                if parts[0].km <= 0 { parts[0].km = max(0, detail.distanceKM) }
                if parts[0].incline == nil, detail.avgInclinePercent > 0 { parts[0].incline = detail.avgInclinePercent }
                if parts[0].speed == nil, detail.avgSpeedKMH > 0 { parts[0].speed = detail.avgSpeedKMH }
            }
        }
        return parts
    }

    static func kind(exercises: [Exercise], session: WorkoutSession? = nil) -> Kind {
        let strength = strengthStats(exercises)
        let cardio = cardioParts(exercises, session: session)
        let hasStrength = strength.exercises > 0 && (strength.sets > 0 || cardio.isEmpty)
        switch (hasStrength, !cardio.isEmpty) {
        case (true, true): return .mixed
        case (true, false): return .strength
        case (false, true): return .cardio
        case (false, false): return exercises.isEmpty ? .empty : .strength
        }
    }

    // MARK: 文案

    /// 场次列表 / 记录页时间轴用的完整摘要。
    /// - 户外跑步：`户外跑步 5.20 km · 28:30 · 5'29"/km`
    /// - 室内有氧：`爬坡机 30 分钟 · 2.10 km · 坡度 12%`
    /// - 力量：`4 个动作 · 已完成 12 组`
    /// - 混合：`力量 4 个动作 12 组 + 跑步机 20 分钟`
    static func summary(exercises: [Exercise], session: WorkoutSession? = nil) -> String {
        let strength = strengthStats(exercises)
        let cardio = cardioParts(exercises, session: session)
        switch kind(exercises: exercises, session: session) {
        case .empty:
            return "0 个动作  已完成 0 组"
        case .strength:
            return "\(strength.exercises) 个动作  已完成 \(strength.sets) 组"
        case .cardio:
            if cardio.count == 1 { return fullText(cardio[0]) }
            return cardio.map(shortText).joined(separator: " + ")
        case .mixed:
            let strengthText = "力量 \(strength.exercises) 个动作 \(strength.sets) 组"
            return ([strengthText] + cardio.map(shortText)).joined(separator: " + ")
        }
    }

    /// 首页等窄位置用的短摘要：`4 个动作 12 组` / `30 分钟 · 2.1 km` / `力量 12 组 + 有氧 20 分钟`。
    static func compactSummary(exercises: [Exercise], session: WorkoutSession? = nil) -> String {
        let strength = strengthStats(exercises)
        let cardio = cardioParts(exercises, session: session)
        let seconds = cardio.reduce(0) { $0 + $1.seconds }
        let km = cardio.reduce(0.0) { $0 + $1.km }
        switch kind(exercises: exercises, session: session) {
        case .empty, .strength:
            return "\(strength.exercises) 个动作 \(strength.sets) 组"
        case .cardio:
            var bits = [minutesText(seconds)]
            if km > 0 { bits.append(kmText(km, digits: 1)) }
            return bits.joined(separator: "  ")
        case .mixed:
            return "力量 \(strength.sets) 组 + 有氧 \(minutesText(seconds))"
        }
    }

    /// 场次类型图标（SF Symbol）。
    static func symbol(exercises: [Exercise], session: WorkoutSession? = nil) -> String {
        switch kind(exercises: exercises, session: session) {
        case .cardio:
            return cardioParts(exercises, session: session).first?.symbol ?? "figure.mixed.cardio"
        case .mixed:
            return "figure.cross.training"
        case .strength, .empty:
            return "dumbbell.fill"
        }
    }

    /// 场次类型名：户外跑步 / 爬坡机 / 力量训练 / 力量 + 有氧。
    static func typeTitle(exercises: [Exercise], session: WorkoutSession? = nil) -> String {
        switch kind(exercises: exercises, session: session) {
        case .cardio:
            let parts = cardioParts(exercises, session: session)
            return parts.count == 1 ? parts[0].title : "有氧训练"
        case .mixed:
            return "力量 + 有氧"
        case .strength, .empty:
            return "力量训练"
        }
    }

    static func fullText(_ part: CardioPart, includeTitle: Bool = true) -> String {
        func compose(_ bits: [String]) -> String {
            guard includeTitle else { return bits.isEmpty ? "未记录时长" : bits.joined(separator: "  ") }
            return bits.isEmpty ? part.title : part.title + " " + bits.joined(separator: "  ")
        }
        if part.isOutdoorRun || part.isRun {
            var bits: [String] = []
            if part.km > 0 { bits.append(kmText(part.km, digits: 2)) }
            if part.seconds > 0 { bits.append(clockText(part.seconds)) }
            if let pace = paceText(seconds: part.seconds, km: part.km) { bits.append(pace) }
            if !part.isOutdoorRun, let incline = part.incline { bits.append("坡度 \(numberText(incline))%") }
            return compose(bits)
        }
        var bits: [String] = []
        if part.seconds > 0 { bits.append(minutesText(part.seconds)) }
        if part.km > 0 { bits.append(kmText(part.km, digits: 2)) }
        if let incline = part.incline {
            bits.append("坡度 \(numberText(incline))%")
        } else if let speed = part.speed {
            bits.append("速度 \(numberText(speed)) km/h")
        }
        return compose(bits)
    }

    static func shortText(_ part: CardioPart) -> String {
        if part.seconds > 0 { return "\(part.title) \(minutesText(part.seconds))" }
        if part.km > 0 { return "\(part.title) \(kmText(part.km, digits: 2))" }
        return part.title
    }

    // MARK: 格式化

    static func clockText(_ seconds: Int) -> String {
        let s = max(0, seconds)
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }

    static func minutesText(_ seconds: Int) -> String {
        let s = max(0, seconds)
        if s < 60 { return "\(s) 秒" }
        let minutes = Int((Double(s) / 60).rounded())
        if minutes >= 60 {
            let h = minutes / 60, m = minutes % 60
            return m == 0 ? "\(h) 小时" : "\(h) 小时 \(m) 分"
        }
        return "\(minutes) 分钟"
    }

    static func kmText(_ km: Double, digits: Int) -> String {
        String(format: "%.\(max(0, digits))f km", km)
    }

    /// 配速 m'ss"/km；距离太短或配速离谱（慢于 30 分钟/公里）时不显示。
    static func paceText(seconds: Int, km: Double) -> String? {
        guard seconds > 0, km >= 0.05 else { return nil }
        let perKm = Double(seconds) / km
        guard perKm.isFinite, perKm > 60, perKm < 30 * 60 else { return nil }
        let total = Int(perKm.rounded())
        return String(format: "%d'%02d\"/km", total / 60, total % 60)
    }

    private static func numberText(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1)))
    }
}

struct B180MuscleCount: Identifiable, Hashable {
    let muscle: B180HeatMuscle
    let sets: Int
    var id: B180HeatMuscle { muscle }
}

/// 设计稿坐标系（单个人形 120 × 260）里的基本图元。全部是值类型，Shape 可安全持有。
enum B180AnatomyElement: Equatable {
    case rounded(CGRect, CGFloat)
    case ellipse(CGRect)
    /// 闭合折线，绘制时用二次曲线经过各边中点做平滑。
    case smooth([CGPoint])
}

enum B180AnatomySide: Equatable {
    case front
    case back
}

/// 人形轮廓与各肌群区域的几何定义。
enum B180AnatomyGeometry {
    static let designSize = CGSize(width: 120, height: 260)

    private static func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
        CGRect(x: x, y: y, width: w, height: h)
    }

    /// 左右对称复制：以 x = 60 为轴。
    private static func mirrored(_ rect: CGRect) -> CGRect {
        CGRect(x: 120 - rect.maxX, y: rect.minY, width: rect.width, height: rect.height)
    }

    private static func pair(_ rect: CGRect, radius: CGFloat) -> [B180AnatomyElement] {
        [.rounded(rect, radius), .rounded(mirrored(rect), radius)]
    }

    private static func ellipsePair(_ rect: CGRect) -> [B180AnatomyElement] {
        [.ellipse(rect), .ellipse(mirrored(rect))]
    }

    private static let torso: [CGPoint] = [
        CGPoint(x: 44, y: 38), CGPoint(x: 76, y: 38), CGPoint(x: 92, y: 46), CGPoint(x: 90, y: 70),
        CGPoint(x: 82, y: 100), CGPoint(x: 84, y: 128), CGPoint(x: 82, y: 142), CGPoint(x: 60, y: 148),
        CGPoint(x: 38, y: 142), CGPoint(x: 36, y: 128), CGPoint(x: 38, y: 100), CGPoint(x: 30, y: 70),
        CGPoint(x: 28, y: 46)
    ]

    /// 整个人形（正背面同一轮廓）。
    static let silhouette: [B180AnatomyElement] = {
        var parts: [B180AnatomyElement] = [
            .ellipse(r(48, 4, 24, 28)),            // 头
            .rounded(r(53, 28, 14, 14), 5),        // 颈
            .smooth(torso)                          // 躯干
        ]
        parts += pair(r(17, 46, 14, 50), radius: 7)     // 上臂
        parts += pair(r(13, 96, 13, 46), radius: 6.5)   // 前臂
        parts += ellipsePair(r(11, 140, 14, 17))        // 手
        parts += pair(r(38, 136, 21, 70), radius: 10.5) // 大腿
        parts += pair(r(40, 204, 17, 46), radius: 8.5)  // 小腿
        parts += ellipsePair(r(39, 246, 19, 10))        // 脚
        return parts
    }()

    static func elements(for muscle: B180HeatMuscle, side: B180AnatomySide) -> [B180AnatomyElement] {
        switch (muscle, side) {
        case (.shoulders, _):
            return ellipsePair(r(19, 39, 21, 19))
        case (.chest, .front):
            return pair(r(38, 50, 21, 22), radius: 9)
        case (.chest, .back):
            return []
        case (.back, .front):
            return []
        case (.back, .back):
            return [.smooth([
                CGPoint(x: 46, y: 44), CGPoint(x: 74, y: 44), CGPoint(x: 84, y: 54), CGPoint(x: 80, y: 82),
                CGPoint(x: 72, y: 104), CGPoint(x: 60, y: 108), CGPoint(x: 48, y: 104), CGPoint(x: 40, y: 82),
                CGPoint(x: 36, y: 54)
            ])]
        case (.arms, .front):
            return pair(r(18.5, 58, 11, 32), radius: 5.5) + pair(r(14.5, 100, 10, 34), radius: 5)
        case (.arms, .back):
            return pair(r(18.5, 54, 11, 36), radius: 5.5) + pair(r(14.5, 100, 10, 30), radius: 5)
        case (.core, .front):
            return [.rounded(r(47, 76, 26, 44), 9)]
        case (.core, .back):
            return [.rounded(r(49, 110, 22, 16), 6)]
        case (.glutes, .front):
            return []
        case (.glutes, .back):
            return ellipsePair(r(39, 124, 21, 24))
        case (.thighs, .front):
            return pair(r(41, 144, 15, 54), radius: 7.5)
        case (.thighs, .back):
            return pair(r(41, 152, 15, 46), radius: 7.5)
        case (.calves, .front):
            return pair(r(43, 210, 11, 32), radius: 5.5)
        case (.calves, .back):
            return ellipsePair(r(42, 207, 13, 32))
        }
    }

    static func visibleMuscles(on side: B180AnatomySide) -> [B180HeatMuscle] {
        B180HeatMuscle.allCases.filter { !elements(for: $0, side: side).isEmpty }
    }
}

/// 把设计坐标系里的图元按 aspect-fit 画进任意矩形。
struct B180AnatomyShape: Shape {
    let elements: [B180AnatomyElement]

    func path(in rect: CGRect) -> Path {
        let design = B180AnatomyGeometry.designSize
        let scale = min(rect.width / design.width, rect.height / design.height)
        let dx = rect.minX + (rect.width - design.width * scale) / 2
        let dy = rect.minY + (rect.height - design.height * scale) / 2
        func map(_ p: CGPoint) -> CGPoint { CGPoint(x: dx + p.x * scale, y: dy + p.y * scale) }
        func map(_ r: CGRect) -> CGRect {
            CGRect(x: dx + r.minX * scale, y: dy + r.minY * scale, width: r.width * scale, height: r.height * scale)
        }

        var path = Path()
        for element in elements {
            switch element {
            case .rounded(let r, let radius):
                path.addRoundedRect(in: map(r), cornerSize: CGSize(width: radius * scale, height: radius * scale), style: .continuous)
            case .ellipse(let r):
                path.addEllipse(in: map(r))
            case .smooth(let points):
                guard points.count >= 3 else { continue }
                let pts = points.map(map)
                func mid(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }
                path.move(to: mid(pts[pts.count - 1], pts[0]))
                for i in 0..<pts.count {
                    let next = pts[(i + 1) % pts.count]
                    path.addQuadCurve(to: mid(pts[i], next), control: pts[i])
                }
                path.closeSubpath()
            }
        }
        return path
    }
}

/// 人体肌群热力图。`sets` 的 key 是中文部位名（胸 / 背 / 肩 / 手臂 / 大腿 / 臀 / 小腿 / 核心，兼容 腿 / 腿臀 / 全身），
/// value 是组数。颜色按「该部位组数 ÷ 最多的部位组数」决定深浅，0 组为极浅灰。
struct B180MuscleHeatMap: View {
    private static let revealKey = "records.train.muscleHeat"

    let sets: [String: Int]
    let tint: Color
    let showsBack: Bool
    /// false：不做入场渐显，直接画最终颜色（海报导出 / ImageRenderer 用，避免导出到渐显前的淡色）。
    let animatesIn: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.bojiPageRevealToken) private var revealToken
    @State private var revealed: Bool

    private func triggerHeatReveal(replay: Bool) {
        guard !revealed else { return }
        if reduceMotion || !animatesIn || revealToken < 0 {
            revealed = true
            return
        }
        guard revealToken > 0 else { return }
        if BojiRecordsRevealSession.shared.hasRevealed(Self.revealKey) {
            revealed = true
            return
        }
        BojiRecordsRevealSession.shared.markRevealed(Self.revealKey)
        withAnimation(.easeOut(duration: 0.40)) { revealed = true }
    }

    init(sets: [String: Int], tint: Color = BojiColor.brandAccent, showsBack: Bool = true) {
        self.sets = sets
        self.tint = tint
        self.showsBack = showsBack
        self.animatesIn = true
        _revealed = State(initialValue: BojiRecordsRevealSession.shared.hasRevealed(Self.revealKey))
    }

    /// 静态版本（不做入场动画）。
    init(sets: [String: Int], tint: Color = BojiColor.brandAccent, showsBack: Bool = true, animated: Bool) {
        self.sets = sets
        self.tint = tint
        self.showsBack = showsBack
        self.animatesIn = animated
        _revealed = State(initialValue: !animated || BojiRecordsRevealSession.shared.hasRevealed(Self.revealKey))
    }

    private var shown: Bool { revealed || !animatesIn }

    private var normalized: [B180HeatMuscle: Int] { B180HeatMuscle.normalize(sets) }

    var body: some View {
        let data = normalized
        let peak = max(1, data.values.max() ?? 0)
        HStack(alignment: .top, spacing: 18) {
            figure(.front, data: data, peak: peak, caption: showsBack ? "正面" : nil)
            if showsBack {
                figure(.back, data: data, peak: peak, caption: "背面")
            }
        }
        .frame(maxWidth: .infinity)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: data)
        .onAppear { triggerHeatReveal(replay: false) }
        .bojiOnChange(of: revealToken) { _, _ in triggerHeatReveal(replay: true) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText(data))
    }

    @ViewBuilder
    private func figure(_ side: B180AnatomySide, data: [B180HeatMuscle: Int], peak: Int, caption: String?) -> some View {
        VStack(spacing: 6) {
            ZStack {
                B180AnatomyShape(elements: B180AnatomyGeometry.silhouette)
                    .fill(Color.primary.opacity(0.055))
                ForEach(B180AnatomyGeometry.visibleMuscles(on: side), id: \.self) { muscle in
                    let count = data[muscle] ?? 0
                    let shape = B180AnatomyShape(elements: B180AnatomyGeometry.elements(for: muscle, side: side))
                    shape
                        .fill(fill(count: count, peak: peak))
                        .overlay {
                            shape.stroke(count > 0 ? tint.opacity(shown ? 0.35 : 0) : Color.primary.opacity(0.05), lineWidth: 0.6)
                        }
                }
            }
            .aspectRatio(B180AnatomyGeometry.designSize.width / B180AnatomyGeometry.designSize.height, contentMode: .fit)
            if let caption {
                Text(caption)
                    .font(.caption2)
                    .foregroundStyle(BojiColor.textTertiary)
            }
        }
    }

    private func fill(count: Int, peak: Int) -> Color {
        guard count > 0 else { return Color.primary.opacity(0.07) }
        let ratio = Double(count) / Double(peak)
        let opacity = 0.22 + 0.70 * ratio
        return tint.opacity(shown ? opacity : 0.08)
    }

    private func accessibilityText(_ data: [B180HeatMuscle: Int]) -> String {
        let parts = B180HeatMuscle.allCases.compactMap { muscle -> String? in
            guard let count = data[muscle], count > 0 else { return nil }
            return "\(muscle.rawValue) \(count) 组"
        }
        return parts.isEmpty ? "肌群热力图：暂无力量训练组" : "肌群热力图：" + parts.joined(separator: "，")
    }
}

extension B180MuscleHeatMap {
    /// 从一组动作统计每个部位的有效组数（只算力量动作的有效完成组，热身组不算）。
    static func sets(from exercises: [Exercise]) -> [String: Int] {
        var result: [String: Int] = [:]
        for exercise in exercises where !exercise.isCardioExercise {
            let count = exercise.sets.filter { $0.validCompletion && $0.setKind != .warmup }.count
            guard count > 0 else { continue }
            let key = exercise.muscle.isEmpty ? "全身" : exercise.muscle
            result[key, default: 0] += count
        }
        return result
    }
}

// MARK: - 3. 训练完成页：成绩单 + 分段 + 吸顶

/// 训练完成页的三段内容。
enum B180SummaryTab: String, CaseIterable, Identifiable {
    case overview = "概览"
    case sets = "逐组明细"
    case history = "历史对比"
    var id: String { rawValue }
}

/// 页内分段控件在全局坐标里的顶边（用来判断是否已滚到顶栏下面，需要显示吸顶副本）。
struct B180SummarySegmentMinYKey: PreferenceKey {
    static let defaultValue: CGFloat = .greatestFiniteMagnitude
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = min(value, nextValue()) }
}

/// 顶部悬浮操作栏在全局坐标里的底边。
struct B180SummaryTopBarMaxYKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// 统一采用 iOS 原生液态玻璃胶囊组的完成页分段切换条（概览 / 逐组明细 / 历史对比）。
struct B180SummarySegmentBar: View {
    @Binding var selection: B180SummaryTab
    var tabs: [B180SummaryTab] = B180SummaryTab.allCases
    var onChange: ((B180SummaryTab) -> Void)? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 8) {
            ForEach(tabs) { tab in
                let isCurrent = selection == tab
                Button {
                    guard !isCurrent else { return }
                    BojiHaptics.selection()
                    withAnimation(reduceMotion ? nil : BojiDS3.Motion.quick(false)) {
                        selection = tab
                    }
                } label: {
                    Text(tab.rawValue)
                        .font(.system(size: 13, weight: isCurrent ? .semibold : .medium))
                        .foregroundStyle(isCurrent ? BojiColor.invertedInk : BojiColor.textPrimary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .bojiModeGlassChip(selected: isCurrent)
                        .contentShape(Capsule())
                }
                .buttonStyle(.bojiTap)
                .accessibilityAddTraits(isCurrent ? .isSelected : [])
            }
        }
        .clubGlassGroup(spacing: 8)
        .bojiOnChange(of: selection) { _, next in
            onChange?(next)
        }
    }
}

/// 成绩单里的一个核心数字。
struct B180ScoreItem: Identifiable, Equatable {
    let label: String
    let value: String
    let unit: String
    var id: String { label }
}

/// 地图下方的「成绩单」：3 个核心数字 + 耗能评级入口 + 可选右侧小圆环。
struct B180SummaryScoreCard<Trailing: View>: View {
    let title: String
    let items: [B180ScoreItem]
    let effortText: String
    let effortRated: Bool
    let onEffort: () -> Void
    @ViewBuilder var trailing: () -> Trailing

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(BojiColor.textSecondary)
                Spacer(minLength: 8)
                // BUILD187 #9：effortText 为空就不显示耗能胶囊（完成页下面已有耗能卡）。
                if !effortText.isEmpty {
                Button(action: {
                    BojiHaptics.tick()
                    onEffort()
                }) {
                    HStack(spacing: 5) {
                        Image(systemName: effortRated ? "flame.fill" : "flame")
                            .symbolRenderingMode(.hierarchical)
                            .font(.system(size: 13, weight: .semibold))
                        Text(effortText)
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(effortRated ? BojiColor.brandAccent : BojiColor.textSecondary)
                    .padding(.horizontal, 11)
                    .frame(height: 30)
                    .background((effortRated ? BojiColor.brandAccent.opacity(0.12) : Color.primary.opacity(0.05)), in: Capsule())
                }
                .buttonStyle(.bojiTap)
                .accessibilityLabel(effortRated ? "耗能评级：\(effortText)，点按修改" : "为这场训练评个耗能")
                }
            }
            .frame(minHeight: 30)

            HStack(alignment: .center, spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline, spacing: 3) {
                            Text(item.value)
                                // BUILD182 #14：和首页大数字同一套（New York Semibold）。
                                .font(.system(size: 28, weight: .semibold, design: .rounded).monospacedDigit())
                                .foregroundStyle(BojiColor.textPrimary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                                .contentTransition(.numericText())
                            if !item.unit.isEmpty {
                                Text(item.unit)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(BojiColor.textSecondary)
                            }
                        }
                        Text(item.label)
                            .font(.system(size: 13))
                            .foregroundStyle(BojiColor.textTertiary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .opacity(appeared ? 1 : 0)
                    .offset(y: appeared ? 0 : 8)
                    .animation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.85).delay(0.05 * Double(index)), value: appeared)
                    .accessibilityElement(children: .combine)
                }
                trailing()
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .clubGlassEffect(in: RoundedRectangle(cornerRadius: ListMetrics.cardCornerRadius, style: .continuous))
        .onAppear { appeared = true }
    }
}

extension B180SummaryScoreCard where Trailing == EmptyView {
    init(title: String, items: [B180ScoreItem], effortText: String, effortRated: Bool, onEffort: @escaping () -> Void) {
        self.init(title: title, items: items, effortText: effortText, effortRated: effortRated, onEffort: onEffort) { EmptyView() }
    }
}

enum B180SummaryText {
    /// 逐组明细折叠时的一行摘要：最佳组 + 组数（支持 lbs 与双边单只计重）。
    static func collapsedLine(_ sets: [TrainingSet], unit: ExerciseWeightUnit = .kg, perSide: Bool = false) -> String {
        let done = sets.filter(\.validCompletion)
        guard !done.isEmpty else { return "未完成" }
        let working = done.filter { $0.setKind != .warmup }
        let pool = working.isEmpty ? done : working
        if pool.contains(where: \.isTimedOrCardio) {
            let label = pool.first(where: { !$0.cardioSummaryLabel.isEmpty })?.cardioSummaryLabel
            return label ?? "\(done.count) 段已完成"
        }
        let best = pool.max { a, b in
            a.effectiveWeight == b.effectiveWeight ? a.effectiveReps < b.effectiveReps : a.effectiveWeight < b.effectiveWeight
        }
        guard let best else { return "\(done.count) 组" }
        let top: String
        if best.effectiveWeight > 0 {
            let w = unit.formatDisplay(best.effectiveWeight)
            if perSide || best.isUnilateralSet {
                top = "(左\(w)+右\(w)) \(unit.label) × \(best.effectiveReps)"
            } else {
                top = "\(w) \(unit.label) × \(best.effectiveReps)"
            }
        } else {
            top = "\(best.effectiveReps) 次"
        }
        return "最佳 \(top)  \(done.count) 组"
    }
}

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

// MARK: - BUILD219 记录页全面升级套件（7 日快切条 / 耗能 RPE 分布 / 14 周打卡热力墙 / 彩色时间轴 / 耗能色环月历）

/// 训练耗能（RPE 1~10）五档语义色体系（与品牌钢蓝、翡翠绿、iOS 原生紫/绯红协调）。
enum BojiEffortTier219: Int, CaseIterable, Identifiable {
    case easy = 0
    case moderate = 1
    case hard = 2
    case maximal = 3
    case unrated = 4

    var id: Int { rawValue }

    init(rating: Int?) {
        guard let r = rating, r > 0 else { self = .unrated; return }
        switch r {
        case 1...3: self = .easy
        case 4...6: self = .moderate
        case 7...8: self = .hard
        default: self = .maximal
        }
    }

    var title: String {
        switch self {
        case .easy: return "轻松"
        case .moderate: return "适中"
        case .hard: return "困难"
        case .maximal: return "竭尽全力"
        case .unrated: return "未评"
        }
    }

    var color: Color {
        switch self {
        case .easy: return BojiColor.emerald
        case .moderate: return BojiColor.timerAccent
        case .hard: return Color(red: 0.56, green: 0.36, blue: 0.90)
        case .maximal: return Color(red: 0.91, green: 0.27, blue: 0.44)
        case .unrated: return Color.primary.opacity(0.20)
        }
    }

    var ringColor: Color {
        self == .unrated ? BojiColor.timerAccent.opacity(0.55) : color
    }
}

/// 统一的单场已确认训练摘要模型（供 7 日条、耗能分布、14 周热力墙、彩色时间轴、耗能色环月历共用）。
struct BojiWorkoutRecordItem219: Identifiable, Hashable {
    let id: String
    let sessionID: UUID
    let dateKey: String
    let date: Date
    let startedAt: Date?
    let title: String
    let shortTag: String
    let durationMinutes: Int
    let calories: Int
    let volumeKG: Double
    let completedSets: Int
    let effortRating: Int?
    let placeName: String?
    let isCardioOnly: Bool

    var effortTier: BojiEffortTier219 { BojiEffortTier219(rating: effortRating) }
}

@MainActor
enum BojiWorkoutRecordCollector219 {
    private static var cachedVersion: Int = -1
    private static var cachedOwner: Int? = nil
    private static var cachedAllSorted: [BojiWorkoutRecordItem219] = []
    private static var cachedByDateKey: [String: [BojiWorkoutRecordItem219]] = [:]
    private(set) static var cacheEpoch: Int = 0

    /// 修改耗能自评或关闭单场总结后主动失效缓存，确保最新自评色立即生效。
    static func invalidate() {
        cacheEpoch &+= 1
        cachedVersion = -1
        cachedAllSorted = []
        cachedByDateKey = [:]
    }

    private static func ensureCache(store: AppStore) {
        let ver = store.stateVersion
        let owner = store.editingAccountID
        if cachedVersion == ver && cachedOwner == owner { return }

        var items: [BojiWorkoutRecordItem219] = []
        let bodyKG = store.state.profile.weight

        for (key, day) in store.state.days {
            guard let date = ClubDates.date(fromKey: key) else { continue }
            let confirmed = day.confirmedTraining
            let confirmedSessions = day.confirmedWorkoutSessions.filter { s in
                day.exercises.contains { $0.workoutSessionID == s.id && $0.sets.contains(where: \.validCompletion) }
            }
            if !confirmedSessions.isEmpty {
                for session in confirmedSessions {
                    let exs = confirmed.exercises.filter { $0.workoutSessionID == session.id }
                    let validExs = exs.isEmpty ? confirmed.exercises : exs
                    let sets = validExs.reduce(0) { $0 + $1.sets.filter(\.validCompletion).count }
                    guard sets > 0 else { continue }
                    let vol = validExs.reduce(0.0) { $0 + $1.totalVolume }
                    let mins: Int = {
                        if let st = session.startedAt, let en = session.endedAt ?? session.savedAt, en > st {
                            let raw = max(0, en.timeIntervalSince(st) - session.pausedSeconds(through: en))
                            return max(1, Int((min(raw, 12 * 3600) / 60.0).rounded()))
                        }
                        return max(1, sets * 2)
                    }()
                    let kcal: Int = {
                        if let est = BojiStrengthEnergy.estimate(
                            sessionID: session.id,
                            exercises: validExs,
                            session: session,
                            fallbackStart: session.startedAt,
                            fallbackEnd: session.endedAt ?? session.savedAt ?? date,
                            bodyKG: bodyKG
                        ) {
                            return max(1, Int(est.shownKcal.rounded()))
                        }
                        return max(5, mins * 5)
                    }()
                    let rpe = owner.flatMap { ClubWorkoutFeedbackStore.load(owner: $0, session: session.id)?.effortRating }
                    let rawPlace = BojiWorkoutLocationCapture.shared.snapshot(for: session.id)?.placeName
                    let place = (rawPlace != nil && rawPlace != "训练地点" && !(rawPlace?.isEmpty ?? true)) ? rawPlace : nil
                    let isCardioOnly = !validExs.isEmpty && validExs.allSatisfy(\.isCardioExercise)
                    let title = sessionTitle(for: validExs, explicitTitle: session.customTitle ?? day.workoutTitle)
                    let tag = shortMuscleTag(for: validExs, isCardioOnly: isCardioOnly)
                    items.append(BojiWorkoutRecordItem219(
                        id: "\(key)-\(session.id.uuidString)",
                        sessionID: session.id,
                        dateKey: key,
                        date: date,
                        startedAt: session.startedAt ?? session.savedAt,
                        title: title,
                        shortTag: tag,
                        durationMinutes: mins,
                        calories: kcal,
                        volumeKG: vol,
                        completedSets: sets,
                        effortRating: rpe,
                        placeName: place,
                        isCardioOnly: isCardioOnly
                    ))
                }
            } else if confirmed.completedSets > 0 {
                let validExs = confirmed.exercises
                let sets = confirmed.completedSets
                let vol = validExs.reduce(0.0) { $0 + $1.totalVolume }
                let mins: Int = {
                    if let st = day.workoutStartedAt, let en = day.workoutEndedAt ?? day.workoutSavedAt, en > st {
                        return max(1, Int((min(en.timeIntervalSince(st), 12 * 3600) / 60.0).rounded()))
                    }
                    return max(1, sets * 2)
                }()
                let sid = day.activeWorkoutSessionID ?? BojiStableID.uuid(for: "legacy-session-" + key)
                let rpe = owner.flatMap { ClubWorkoutFeedbackStore.load(owner: $0, session: sid)?.effortRating }
                let isCardioOnly = !validExs.isEmpty && validExs.allSatisfy(\.isCardioExercise)
                let title = sessionTitle(for: validExs, explicitTitle: day.workoutTitle)
                let tag = shortMuscleTag(for: validExs, isCardioOnly: isCardioOnly)
                items.append(BojiWorkoutRecordItem219(
                    id: "\(key)-\(sid.uuidString)",
                    sessionID: sid,
                    dateKey: key,
                    date: date,
                    startedAt: day.workoutStartedAt ?? day.workoutSavedAt,
                    title: title,
                    shortTag: tag,
                    durationMinutes: mins,
                    calories: max(5, mins * 5),
                    volumeKG: vol,
                    completedSets: sets,
                    effortRating: rpe,
                    placeName: nil,
                    isCardioOnly: isCardioOnly
                ))
            }
        }
        items.sort { a, b in
            if a.dateKey != b.dateKey { return a.dateKey > b.dateKey }
            return (a.startedAt ?? a.date) > (b.startedAt ?? b.date)
        }
        var grouped: [String: [BojiWorkoutRecordItem219]] = [:]
        for item in items { grouped[item.dateKey, default: []].append(item) }

        cachedVersion = ver
        cachedOwner = owner
        cachedAllSorted = items
        cachedByDateKey = grouped
    }

    /// 采集某日期范围内（或全量）所有已确认训练场次，按时间倒序排列（走 stateVersion 内存缓存，滑动零 IO）。
    static func collect(store: AppStore, keys: [String]? = nil) -> [BojiWorkoutRecordItem219] {
        ensureCache(store: store)
        guard let keys else { return cachedAllSorted }
        var result: [BojiWorkoutRecordItem219] = []
        for k in keys {
            if let list = cachedByDateKey[k] { result.append(contentsOf: list) }
        }
        result.sort { a, b in
            if a.dateKey != b.dateKey { return a.dateKey > b.dateKey }
            return (a.startedAt ?? a.date) > (b.startedAt ?? b.date)
        }
        return result
    }

    private static func sessionTitle(for exercises: [Exercise], explicitTitle: String?) -> String {
        if let t = explicitTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { return t }
        if exercises.allSatisfy(\.isCardioExercise), let first = exercises.first?.displayName, !first.isEmpty {
            return first
        }
        let muscles = Array(NSOrderedSet(array: exercises.compactMap { ex -> String? in
            let m = ex.muscle.trimmingCharacters(in: .whitespacesAndNewlines)
            return m.isEmpty ? nil : m
        })) as? [String] ?? []
        if muscles.isEmpty { return "力量训练" }
        return muscles.prefix(2).joined(separator: "、") + "训练"
    }

    private static func shortMuscleTag(for exercises: [Exercise], isCardioOnly: Bool) -> String {
        if isCardioOnly {
            let name = exercises.first?.displayName ?? "有氧"
            return String(name.prefix(4))
        }
        let firstMuscle = exercises.first(where: { !$0.muscle.isEmpty })?.muscle ?? ""
        if firstMuscle.isEmpty { return "力量训练" }
        return firstMuscle.split(whereSeparator: { "、,/ ".contains($0) }).first.map(String.init) ?? firstMuscle
    }

    /// 计算包含某日期的周一到周日 7 天数组。
    static func mondayWeek(containing anchor: Date) -> [Date] {
        let cal = ClubDates.calendar
        let dayStart = cal.startOfDay(for: anchor)
        let weekday = cal.component(.weekday, from: dayStart) // 1=Sun, 2=Mon...
        let offsetFromMonday = (weekday + 5) % 7
        guard let monday = cal.date(byAdding: .day, value: -offsetFromMonday, to: dayStart) else { return [dayStart] }
        return (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: monday) }
    }
}

/// 彩色多段耗能圆环（用于 7 日快切条、月历视图中显示当天训练场次的耗能色环）。
struct BojiTrainingMultiEffortRing219: View {
    let tiers: [BojiEffortTier219]
    var diameter: CGFloat = 34
    var lineWidth: CGFloat = 3.0
    var showCheckmark: Bool = false
    var centerText: String? = nil
    var selected: Bool = false
    var isToday: Bool = false

    var body: some View {
        let segments = Array(tiers.prefix(6))
        ZStack {
            if selected {
                Circle()
                    .fill(BojiColor.timerAccent.opacity(0.14))
            }
            if segments.isEmpty {
                Circle()
                    .stroke(
                        selected ? BojiColor.timerAccent : (isToday ? BojiColor.timerAccent.opacity(0.42) : Color.primary.opacity(0.10)),
                        lineWidth: selected ? 1.8 : 1.0
                    )
            } else if segments.count == 1 {
                Circle()
                    .stroke(segments[0].ringColor, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            } else {
                let count = Double(segments.count)
                let gap = min(0.06, 0.22 / count)
                let span = max(0.04, (1.0 / count) - gap)
                ForEach(Array(segments.enumerated()), id: \.offset) { idx, tier in
                    let start = Double(idx) / count + gap * 0.5
                    Circle()
                        .trim(from: start, to: min(1.0, start + span))
                        .stroke(tier.ringColor, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
            }

            if showCheckmark {
                Image(systemName: "checkmark")
                    .font(.system(size: diameter * 0.36, weight: .bold))
                    .foregroundStyle(selected ? BojiColor.timerAccent : BojiColor.textPrimary)
            } else if let centerText {
                Text(centerText)
                    .font(.system(size: diameter * 0.40, weight: selected || isToday ? .bold : .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(selected || isToday ? BojiColor.timerAccent : BojiColor.textPrimary)
            }
        }
        .frame(width: diameter, height: diameter)
    }
}

/// 记录页顶部轻盈 7 日快切条（单指轻点一秒切天；按「训练 / 饮食 / 身体」分别呈现耗能色环 / 达标色点 / 称重蓝点）。
struct BojiRecordsWeekQuickStrip219: View {
    let category: String
    @Binding var selectedDate: Date
    let target: NutritionTarget
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var health: HealthDataService

    private static let weekdaySymbols = ["一", "二", "三", "四", "五", "六", "日"]

    var body: some View {
        let week = BojiWorkoutRecordCollector219.mondayWeek(containing: selectedDate)
        let cal = ClubDates.calendar
        let weekKeys = week.map(ClubDates.key)
        let workoutsByDay: [String: [BojiEffortTier219]] = {
            guard category == "训练" else { return [:] }
            let list = BojiWorkoutRecordCollector219.collect(store: store, keys: weekKeys)
            var map: [String: [BojiEffortTier219]] = [:]
            for item in list { map[item.dateKey, default: []].append(item.effortTier) }
            return map
        }()

        HStack(spacing: 4) {
            ForEach(Array(week.enumerated()), id: \.offset) { idx, day in
                let key = ClubDates.key(day)
                let isSelected = cal.isDate(day, inSameDayAs: selectedDate)
                let isFuture = ClubDates.isFuture(day)
                let dayNum = "\(cal.component(.day, from: day))"
                let label = Self.weekdaySymbols[idx % 7]

                Button {
                    guard !isFuture else { return }
                    BojiHaptics.selection()
                    var plain = Transaction(); plain.disablesAnimations = true
                    withTransaction(plain) { selectedDate = day }
                } label: {
                    VStack(spacing: 5) {
                        Text(label)
                            .font(.system(size: 11, weight: isSelected ? .bold : .medium))
                            .foregroundStyle(isSelected ? BojiColor.timerAccent : (isFuture ? BojiColor.textTertiary.opacity(0.6) : BojiColor.textTertiary))

                        if category == "训练" {
                            let tiers = workoutsByDay[key] ?? []
                            BojiTrainingMultiEffortRing219(
                                tiers: tiers,
                                diameter: 34,
                                lineWidth: tiers.isEmpty ? 1.5 : 2.8,
                                showCheckmark: false,
                                centerText: dayNum,
                                selected: isSelected
                            )
                            .opacity(isFuture ? 0.34 : 1.0)
                        } else {
                            ZStack {
                                Circle()
                                    .fill(isSelected ? BojiColor.timerAccent.opacity(0.14) : Color.clear)
                                Circle()
                                    .stroke(isSelected ? BojiColor.timerAccent : Color.primary.opacity(0.10), lineWidth: isSelected ? 1.8 : 1.0)
                                Text(dayNum)
                                    .font(.system(size: 13.5, weight: isSelected ? .bold : .semibold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(isSelected ? BojiColor.timerAccent : BojiColor.textPrimary)
                            }
                            .frame(width: 34, height: 34)
                            .opacity(isFuture ? 0.34 : 1.0)
                        }

                        // 底部状态微点（饮食达标色 / 身体称重蓝点 / 训练今日蓝点）
                        let dotColor = statusDotColor(for: day, key: key, isFuture: isFuture, trained: !(workoutsByDay[key] ?? []).isEmpty)
                        Circle()
                            .fill(dotColor ?? Color.clear)
                            .frame(width: 4.5, height: 4.5)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isFuture)
                .accessibilityLabel("\(ClubDates.label(day, format: "M月d日")) 星期\(label)")
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 4)
    }

    private func statusDotColor(for date: Date, key: String, isFuture: Bool, trained: Bool) -> Color? {
        guard !isFuture else { return nil }
        let log = store.state.days[key]
        switch category {
        case "训练":
            return trained ? BojiColor.timerAccent : nil
        case "饮食":
            let kcal = log?.calories ?? 0
            let water = log?.diet218?.total ?? 0
            if kcal > 0 {
                let budget = max(1, BojiEnergyLedgerEngine.ledger(store: store, health: health, target: target, date: date).budget)
                let ratio = kcal / budget
                if ratio > 1.15 { return BojiSemantic.danger }
                if ratio > 1.03 { return Color.orange }
                return BojiColor.emerald
            }
            return water > 0 ? BojiColor.timerAccent : nil
        default:
            let hasWeight = !(log?.weightMeasurements.isEmpty ?? true) || log?.bodyWeight != nil
            return hasWeight ? BojiColor.timerAccent : nil
        }
    }
}

/// BUILD219：记录页右上角「渐隐可滑动日历圆圈流 + 周期切换双态控件」（方案 3A）：
/// - 单日模式：展示 3–4 个左右边缘柔和渐隐微缩的日历圆圈（训练耗能色环 / 饮食达标微点 / 身体称重蓝点），
///   支持自由左右滑动选天；最右侧配一颗 32pt 原生玻璃日历圆钮，轻点圆钮、再点已选中圆圈或长按圆圈均可展开「单日/本周/本月/本年/区间」时间面板。
/// - 周期模式（本周/本月/本年/区间）：丝滑收束为「今 + 周期玻璃胶囊」，一键回到今天单日或切换其它周期。
struct BojiRecordsHeaderDateStrip219: View {
    let category: String
    @Binding var selectedDate: Date
    @Binding var timeScope: BojiTimeScope
    @Binding var isCalendarExpanded: Bool
    let scopeLabel: String
    let target: NutritionTarget

    @EnvironmentObject private var store: AppStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 记录最近一次长按打开时间面板的时刻，拦截松手瞬间 Button 同步触发把面板立刻关掉的冲突。
    @State private var lastLongPressAt: Date = .distantPast

    private var isToday: Bool { ClubDates.calendar.isDateInToday(selectedDate) }

    /// 连续 35 天窗口：常规以今天为右端，若通过月历跳到更早日期则以选中日为中心（不超过今天）。
    private var visibleDays: [Date] {
        let cal = ClubDates.calendar
        let today = cal.startOfDay(for: Date())
        let anchor = min(today, cal.startOfDay(for: selectedDate))
        let deltaToToday = cal.dateComponents([.day], from: anchor, to: today).day ?? 0
        let endDate: Date = deltaToToday <= 28
            ? today
            : min(today, cal.date(byAdding: .day, value: 17, to: anchor) ?? today)
        return (0..<35).reversed().compactMap { offset in
            cal.date(byAdding: .day, value: -offset, to: endDate)
        }
    }

    var body: some View {
        Group {
            if timeScope == .day {
                singleDayRibbon
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .trailing)))
            } else {
                multiScopeCapsule
                    .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .trailing)))
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86), value: timeScope)
    }

    // MARK: 单日态：3–4 个左右渐隐滑动圆圈 + 右侧周期圆钮

    private var singleDayRibbon: some View {
        let days = visibleDays
        let cal = ClubDates.calendar
        let selectedKey = ClubDates.key(selectedDate)
        let workoutsByDay: [String: [BojiEffortTier219]] = {
            guard category == "训练" else { return [:] }
            let list = BojiWorkoutRecordCollector219.collect(store: store, keys: days.map(ClubDates.key))
            var map: [String: [BojiEffortTier219]] = [:]
            for item in list { map[item.dateKey, default: []].append(item.effortTier) }
            return map
        }()

        return HStack(spacing: 6) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    // 35 个 30pt 小圆圈用普通 HStack（布局 < 0.5ms）配合 .defaultScrollAnchor(.trailing)，
                    // 首帧第 0 毫秒直接稳稳锚定在最右侧「今天」，彻底杜绝 LazyHStack 滚不到底或从一个月前闪跳的问题。
                    HStack(spacing: 6) {
                        ForEach(days, id: \.self) { day in
                            let key = ClubDates.key(day)
                            let isSelected = cal.isDate(day, inSameDayAs: selectedDate)
                            let isDayToday = cal.isDateInToday(day)
                            let dayNum = "\(cal.component(.day, from: day))"
                            let tiers = workoutsByDay[key] ?? []
                            let dotColor = statusDotColor(for: key, trained: !tiers.isEmpty)

                            dayCircleButton(
                                day: day,
                                dayNum: dayNum,
                                isSelected: isSelected,
                                isDayToday: isDayToday,
                                tiers: tiers,
                                dotColor: dotColor
                            )
                            .id(key)
                            .modifier(BojiHeaderCircleEdgeFocus219())
                        }
                    }
                    .padding(.leading, 16)
                    .padding(.trailing, 18)
                    .padding(.vertical, 2)
                }
                .modifier(BojiTrailingScrollAnchor219())
                .frame(minWidth: 112, idealWidth: 146, maxWidth: 162, minHeight: 38, maxHeight: 38)
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: .black, location: 0.14),
                            .init(color: .black, location: 0.86),
                            .init(color: .clear, location: 1.0)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .onAppear {
                    proxy.scrollTo(selectedKey, anchor: isToday ? .trailing : .center)
                }
                .bojiOnChange(of: selectedKey) { _, nextKey in
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.26)) {
                        proxy.scrollTo(nextKey, anchor: isToday ? .trailing : .center)
                    }
                }
            }
            .layoutPriority(-1)

            // 最右侧周期/月历迷你玻璃圆钮
            Button {
                BojiHaptics.tick()
                withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86)) {
                    isCalendarExpanded.toggle()
                }
            } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: isCalendarExpanded ? "xmark" : "calendar")
                        .font(.system(size: isCalendarExpanded ? 12 : 13.5, weight: .semibold))
                        .foregroundStyle(isCalendarExpanded || !isToday ? BojiColor.timerAccent : BojiColor.textPrimary)
                        .frame(width: 32, height: 32)
                        .bojiLiquidGlass(in: Circle(), interactive: true)

                    if !isToday && !isCalendarExpanded {
                        Circle()
                            .fill(BojiColor.timerAccent)
                            .frame(width: 5.5, height: 5.5)
                            .offset(x: -1, y: 1)
                    }
                }
                .contentShape(Circle())
            }
            .buttonStyle(.bojiTap)
            .fixedSize()
            .accessibilityIdentifier("records_calendar_toggle_pill")
            .accessibilityLabel("切换时间范围与月历")
        }
    }

    private func dayCircleButton(
        day: Date,
        dayNum: String,
        isSelected: Bool,
        isDayToday: Bool,
        tiers: [BojiEffortTier219],
        dotColor: Color?
    ) -> some View {
        Button {
            guard Date().timeIntervalSince(lastLongPressAt) >= 0.6 else { return }
            if isSelected {
                BojiHaptics.tick()
                withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86)) {
                    isCalendarExpanded.toggle()
                }
            } else {
                BojiHaptics.selection()
                var plain = Transaction(); plain.disablesAnimations = true
                withTransaction(plain) { selectedDate = day }
                if isCalendarExpanded {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.88)) {
                        isCalendarExpanded = false
                    }
                }
            }
        } label: {
            VStack(spacing: 2.5) {
                if category == "训练" {
                    BojiTrainingMultiEffortRing219(
                        tiers: tiers,
                        diameter: 30,
                        lineWidth: tiers.isEmpty ? 1.4 : 2.5,
                        showCheckmark: false,
                        centerText: dayNum,
                        selected: isSelected,
                        isToday: isDayToday
                    )
                } else {
                    ZStack {
                        Circle()
                            .fill(isSelected ? BojiColor.timerAccent.opacity(0.15) : Color.clear)
                        Circle()
                            .stroke(
                                isSelected ? BojiColor.timerAccent : (isDayToday ? BojiColor.timerAccent.opacity(0.42) : Color.primary.opacity(0.12)),
                                lineWidth: isSelected ? 1.7 : 1.0
                            )
                        Text(dayNum)
                            .font(.system(size: 12.5, weight: isSelected || isDayToday ? .bold : .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(isSelected || isDayToday ? BojiColor.timerAccent : BojiColor.textPrimary)
                    }
                    .frame(width: 30, height: 30)
                }

                Circle()
                    .fill(dotColor ?? Color.clear)
                    .frame(width: 3.5, height: 3.5)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.38).onEnded { _ in
                lastLongPressAt = Date()
                BojiHaptics.tick()
                withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86)) {
                    isCalendarExpanded = true
                }
            }
        )
        .accessibilityLabel("\(ClubDates.label(day, format: "M月d日"))\(isDayToday ? " 今天" : "")\(isSelected ? " 已选中，再点可切换本周本月本年" : "")")
    }

    // MARK: 多日周期态（本周 / 本月 / 本年 / 区间）：今 + 周期玻璃胶囊

    private var multiScopeCapsule: some View {
        HStack(spacing: 6) {
            Button {
                BojiHaptics.selection()
                var plain = Transaction(); plain.disablesAnimations = true
                withTransaction(plain) {
                    selectedDate = Date()
                    timeScope = .day
                }
                if isCalendarExpanded {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.88)) {
                        isCalendarExpanded = false
                    }
                }
            } label: {
                Text("今")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(BojiColor.invertedInk)
                    .frame(width: 28, height: 28)
                    .background(BojiColor.inkPrimary, in: Circle())
            }
            .buttonStyle(.bojiTap)
            .accessibilityLabel("回到今天单日")

            Button {
                BojiHaptics.tick()
                withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86)) {
                    isCalendarExpanded.toggle()
                }
            } label: {
                HStack(spacing: 4) {
                    Text(scopeLabel)
                        .font(.system(size: 14, weight: .semibold).monospacedDigit())
                        .lineLimit(1)
                    Image(systemName: isCalendarExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(BojiColor.textTertiary)
                }
                .foregroundStyle(BojiColor.textPrimary)
                .padding(.horizontal, 12)
                .frame(height: 32)
                .bojiLiquidGlass(in: Capsule(), interactive: true)
            }
            .buttonStyle(.bojiTap)
            .accessibilityIdentifier("records_calendar_toggle_pill")
            .accessibilityLabel("当前周期：\(scopeLabel)")
        }
        .fixedSize()
    }

    private func statusDotColor(for key: String, trained: Bool) -> Color? {
        let log = store.state.days[key]
        switch category {
        case "训练":
            return trained ? BojiColor.timerAccent : nil
        case "饮食":
            let kcal = log?.calories ?? 0
            let water = log?.diet218?.total ?? 0
            if kcal > 0 {
                // O(1) 目标热量比对，避免在 35 日圆圈条里重复运行完整能量账本回溯导致饮食页切 Tab 掉帧
                let budget = max(1, target.targetCaloriesMid)
                let ratio = kcal / budget
                if ratio > 1.15 { return BojiSemantic.danger }
                if ratio > 1.03 { return Color.orange }
                return BojiColor.emerald
            }
            return water > 0 ? BojiColor.timerAccent : nil
        default:
            let hasWeight = !(log?.weightMeasurements.isEmpty ?? true) || log?.bodyWeight != nil
            return hasWeight ? BojiColor.timerAccent : nil
        }
    }
}

/// iOS 17+ 首帧直接右端锚定在「今天」，避免从 34 天前闪跳。
private struct BojiTrailingScrollAnchor219: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.defaultScrollAnchor(.trailing)
        } else {
            content
        }
    }
}

/// 顶栏圆圈左右边界光学柔焦微缩（iOS 17+ 走 GPU 硬件 scrollTransition，零帧率损耗）。
private struct BojiHeaderCircleEdgeFocus219: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.scrollTransition(.interactive, axis: .horizontal) { view, phase in
                view
                    .scaleEffect(phase.isIdentity ? 1.0 : 0.85)
                    .opacity(phase.isIdentity ? 1.0 : 0.72)
                    .blur(radius: phase.isIdentity ? 0 : 0.65)
            }
        } else {
            content
        }
    }
}

/// 耗能强度（RPE）彩色分段分布条（按时长汇总轻松 / 适中 / 困难 / 竭尽全力 / 未评）。
struct BojiTrainingEffortBar219: View {
    let items: [BojiWorkoutRecordItem219]
    var title: String = "耗能分布"
    var embedded: Bool = false
    var showChevron: Bool = false

    private var minutesByTier: [(tier: BojiEffortTier219, minutes: Int)] {
        var map: [BojiEffortTier219: Int] = [:]
        for item in items {
            map[item.effortTier, default: 0] += max(1, item.durationMinutes)
        }
        return BojiEffortTier219.allCases.map { ($0, map[$0] ?? 0) }
    }

    private var dominantSummary: String? {
        let rated = minutesByTier.filter { $0.tier != .unrated && $0.minutes > 0 }
        guard let top = rated.max(by: { $0.minutes < $1.minutes }) else { return nil }
        return "近期偏「\(top.tier.title)」"
    }

    var body: some View {
        let buckets = minutesByTier
        let totalMinutes = max(1, buckets.reduce(0) { $0 + $1.minutes })
        let nonZero = buckets.filter { $0.minutes > 0 }

        let content = VStack(alignment: .leading, spacing: 11) {
            if !embedded {
                BojiRecordCardHeader(
                    title: title,
                    symbol: "chart.bar.xaxis",
                    tint: BojiColor.timerAccent
                ) {
                    HStack(spacing: 4) {
                        if let summary = dominantSummary {
                            Text(summary)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(BojiColor.timerAccent)
                        } else if items.isEmpty {
                            Text("完成训练并自评后显示")
                                .font(.caption)
                                .foregroundStyle(BojiColor.textTertiary)
                        }
                        if showChevron {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(BojiColor.textTertiary)
                        }
                    }
                }
            }

            GeometryReader { geo in
                let totalW = max(1, geo.size.width)
                let gap: CGFloat = nonZero.count > 1 ? 3 : 0
                let usableW = max(1, totalW - gap * CGFloat(max(0, nonZero.count - 1)))
                let minSeg: CGFloat = min(8, usableW / CGFloat(max(1, nonZero.count)))
                let rawWidths: [CGFloat] = nonZero.map { max(minSeg, usableW * (CGFloat($0.minutes) / CGFloat(totalMinutes))) }
                let rawSum: CGFloat = max(1, rawWidths.reduce(CGFloat(0), +))
                let scale: CGFloat = rawSum > usableW ? (usableW / rawSum) : 1.0
                HStack(spacing: gap) {
                    if nonZero.isEmpty {
                        Capsule()
                            .fill(Color.primary.opacity(0.08))
                            .frame(maxWidth: .infinity)
                    } else {
                        ForEach(Array(nonZero.enumerated()), id: \.offset) { idx, entry in
                            Capsule()
                                .fill(entry.tier.color)
                                .frame(width: rawWidths[idx] * scale)
                        }
                    }
                }
            }
            .frame(height: 9)

            HStack(spacing: 0) {
                ForEach(buckets, id: \.tier) { entry in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(entry.tier.color)
                                .frame(width: 6, height: 6)
                            Text(entry.tier.title)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(BojiColor.textSecondary)
                                .lineLimit(1)
                        }
                        Text("\(entry.minutes) 分")
                            .font(.system(size: 12.5, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(entry.minutes > 0 ? BojiColor.textPrimary : BojiColor.textTertiary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }

        if embedded {
            content
        } else {
            BojiCard { content }
        }
    }
}

/// 近 14 周热力图网格 O(1) 缓存：避免 120Hz 卡片拖拽排序期间每帧重复运行 196 次 DateFormatter。
@MainActor
private enum BojiHeatmap14WCache219 {
    struct Key: Hashable {
        let stateVersion: Int
        let owner: Int?
        let collectorEpoch: Int
        let anchorOrd: Int
        let todayOrd: Int
    }

    struct Result {
        let weeks: [[BojiTrainingHeatmap14WCard219.DayCell]]
        let totalSessions: Int
        let activeDays: Int
    }

    private static var lastStateVersion: Int = -1
    private static var lastOwner: Int? = nil
    private static var lastEpoch: Int = -1
    private static var storage: [Key: Result] = [:]

    private static func dayOrdinal(_ date: Date) -> Int {
        let c = ClubDates.calendar.dateComponents([.year, .month, .day], from: date)
        return (c.year ?? 0) * 10000 + (c.month ?? 0) * 100 + (c.day ?? 0)
    }

    static func grid(store: AppStore, anchorDate: Date) -> Result {
        let ver = store.stateVersion
        let owner = store.editingAccountID
        let epoch = BojiWorkoutRecordCollector219.cacheEpoch
        let cal = ClubDates.calendar
        let now = Date()
        let todayStart = cal.startOfDay(for: now)
        let anchorStart = cal.startOfDay(for: anchorDate)
        let offsetFromMonday = (cal.component(.weekday, from: anchorStart) + 5) % 7
        guard let thisMonday = cal.date(byAdding: .day, value: -offsetFromMonday, to: anchorStart) else {
            return Result(weeks: [], totalSessions: 0, activeDays: 0)
        }
        let key = Key(
            stateVersion: ver,
            owner: owner,
            collectorEpoch: epoch,
            anchorOrd: dayOrdinal(thisMonday),
            todayOrd: dayOrdinal(todayStart)
        )
        if lastStateVersion == ver, lastOwner == owner, lastEpoch == epoch, let hit = storage[key] {
            return hit
        }
        if lastStateVersion != ver || lastOwner != owner || lastEpoch != epoch || storage.count >= 6 {
            storage.removeAll(keepingCapacity: true)
            lastStateVersion = ver
            lastOwner = owner
            lastEpoch = epoch
        }

        let todayKey = ClubDates.key(todayStart)
        var allKeys: [String] = []
        allKeys.reserveCapacity(98)
        var weekEntries: [[(key: String, isFuture: Bool)]] = []
        weekEntries.reserveCapacity(14)
        for w in stride(from: 13, through: 0, by: -1) {
            guard let weekStart = cal.date(byAdding: .day, value: -w * 7, to: thisMonday) else { continue }
            var entries: [(key: String, isFuture: Bool)] = []
            entries.reserveCapacity(7)
            for offset in 0..<7 {
                guard let d = cal.date(byAdding: .day, value: offset, to: weekStart) else { continue }
                let k = ClubDates.key(d)
                allKeys.append(k)
                entries.append((key: k, isFuture: k > todayKey))
            }
            weekEntries.append(entries)
        }
        let items = BojiWorkoutRecordCollector219.collect(store: store, keys: allKeys)
        var byKey: [String: (mins: Int, sessions: Int, sets: Int)] = [:]
        for item in items {
            let cur = byKey[item.dateKey] ?? (0, 0, 0)
            byKey[item.dateKey] = (cur.mins + item.durationMinutes, cur.sessions + 1, cur.sets + item.completedSets)
        }
        var activeDays = 0
        var totalSessions = 0
        let grid: [[BojiTrainingHeatmap14WCard219.DayCell]] = weekEntries.map { entries in
            entries.map { entry in
                let stat = byKey[entry.key] ?? (0, 0, 0)
                if stat.sessions > 0 { activeDays += 1; totalSessions += stat.sessions }
                return BojiTrainingHeatmap14WCard219.DayCell(
                    key: entry.key,
                    minutes: stat.mins,
                    sessions: stat.sessions,
                    sets: stat.sets,
                    isFuture: entry.isFuture
                )
            }
        }
        let built = Result(weeks: grid, totalSessions: totalSessions, activeDays: activeDays)
        storage[key] = built
        return built
    }
}

/// 近 14 周训练坚持热力格子墙（GitHub 打卡墙风格，按日训练强度四级品牌蓝着色）。
struct BojiTrainingHeatmap14WCard219: View {
    let store: AppStore
    var anchorDate: Date = Date()
    var onTap: (() -> Void)? = nil

    struct DayCell {
        let key: String
        let minutes: Int
        let sessions: Int
        let sets: Int
        let isFuture: Bool
    }

    @MainActor
    static func hasAnySession(store: AppStore, anchorDate: Date) -> Bool {
        BojiHeatmap14WCache219.grid(store: store, anchorDate: anchorDate).totalSessions > 0
    }

    private func buildGrid() -> (weeks: [[DayCell]], totalSessions: Int, activeDays: Int) {
        let cached = BojiHeatmap14WCache219.grid(store: store, anchorDate: anchorDate)
        return (cached.weeks, cached.totalSessions, cached.activeDays)
    }

    private func cellColor(for cell: DayCell) -> Color {
        if cell.isFuture { return Color.primary.opacity(0.03) }
        guard cell.sessions > 0 else { return Color.primary.opacity(0.065) }
        if cell.minutes >= 65 || cell.sessions >= 2 || cell.sets >= 20 { return BojiColor.timerAccent }
        if cell.minutes >= 40 || cell.sets >= 12 { return BojiColor.timerAccent.opacity(0.76) }
        if cell.minutes >= 20 || cell.sets >= 6 { return BojiColor.timerAccent.opacity(0.50) }
        return BojiColor.timerAccent.opacity(0.28)
    }

    var body: some View {
        let result = buildGrid()
        let cardContent = BojiCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center) {
                    BojiRecordCardHeader(
                        title: "最近 14 周",
                        symbol: "calendar.badge.checkmark",
                        tint: BojiColor.timerAccent
                    ) {
                        HStack(spacing: 4) {
                            Text("少")
                                .font(.system(size: 10.5))
                                .foregroundStyle(BojiColor.textTertiary)
                            ForEach([0.07, 0.28, 0.50, 0.76, 1.0], id: \.self) { op in
                                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                    .fill(op < 0.1 ? Color.primary.opacity(0.07) : BojiColor.timerAccent.opacity(op))
                                    .frame(width: 9, height: 9)
                            }
                            Text("久")
                                .font(.system(size: 10.5))
                                .foregroundStyle(BojiColor.textTertiary)
                        }
                    }
                }

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(result.totalSessions)")
                        .font(.system(size: 32, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(result.totalSessions == 0 ? BojiColor.zeroValueInk : BojiColor.textPrimary)
                    Text("次训练")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(BojiColor.textSecondary)
                    Spacer()
                    if result.activeDays > 0 {
                        Text("活跃 \(result.activeDays) 天")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(BojiColor.timerAccent)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(BojiColor.timerAccentSoft.opacity(0.16), in: Capsule())
                    }
                }

                // 14 列 × 7 行等比圆角方格矩阵
                HStack(spacing: 4) {
                    ForEach(Array(result.weeks.enumerated()), id: \.offset) { _, week in
                        VStack(spacing: 4) {
                            ForEach(Array(week.enumerated()), id: \.offset) { _, cell in
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(cellColor(for: cell))
                                    .aspectRatio(1, contentMode: .fit)
                            }
                        }
                    }
                }
            }
        }

        if let onTap {
            Button {
                BojiHaptics.tick()
                onTap()
            } label: {
                cardContent
            }
            .buttonStyle(.bojiTap)
        } else {
            cardContent
        }
    }
}

/// 训练明细工作台 — 视图 2：竖向彩色时间轴（顶部 7 日耗能圆环条 + 耗能分布条 + 彩色时间线列表）。
struct BojiTrainingTimelineView219: View {
    @Binding var anchorDate: Date
    let searchQuery: String
    let onSelectSession: (BojiWorkoutRecordItem219) -> Void
    @EnvironmentObject private var store: AppStore

    private var weekItems: [BojiWorkoutRecordItem219] {
        let weekKeys = BojiWorkoutRecordCollector219.mondayWeek(containing: anchorDate).map(ClubDates.key)
        return BojiWorkoutRecordCollector219.collect(store: store, keys: weekKeys)
    }

    private var allFilteredItems: [BojiWorkoutRecordItem219] {
        let all = BojiWorkoutRecordCollector219.collect(store: store)
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return Array(all.prefix(80)) }
        return all.filter {
            $0.title.lowercased().contains(q)
            || $0.shortTag.lowercased().contains(q)
            || ($0.placeName?.lowercased().contains(q) ?? false)
            || $0.dateKey.contains(q)
        }
    }

    private var groupedByDate: [(dateKey: String, date: Date, sessions: [BojiWorkoutRecordItem219])] {
        var order: [String] = []
        var map: [String: [BojiWorkoutRecordItem219]] = [:]
        for item in allFilteredItems {
            if map[item.dateKey] == nil { order.append(item.dateKey) }
            map[item.dateKey, default: []].append(item)
        }
        return order.compactMap { key in
            guard let list = map[key], let first = list.first else { return nil }
            return (key, first.date, list)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if searchQuery.isEmpty {
                weekHeaderStrip
                BojiTrainingEffortBar219(items: weekItems, embedded: true)
                    .padding(.horizontal, 2)
            }

            if groupedByDate.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "figure.strengthtraining.traditional")
                        .font(.system(size: 30, weight: .light))
                        .foregroundStyle(BojiColor.textTertiary)
                    Text(searchQuery.isEmpty ? "还没有已确认的训练记录" : "没有找到匹配的训练记录")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(BojiColor.textSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 48)
            } else {
                ForEach(groupedByDate, id: \.dateKey) { group in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            if ClubDates.calendar.isDateInToday(group.date) {
                                Text("今天")
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(BojiColor.timerAccent)
                            }
                            Text(ClubDates.label(group.date, format: "M月d日 EEEE"))
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(BojiColor.textSecondary)
                            Spacer()
                            Text("\(group.sessions.count) 场")
                                .font(.caption.weight(.medium).monospacedDigit())
                                .foregroundStyle(BojiColor.textTertiary)
                        }

                        VStack(spacing: 0) {
                            ForEach(Array(group.sessions.enumerated()), id: \.element.id) { idx, item in
                                timelineRow(item, isLast: idx == group.sessions.count - 1)
                            }
                        }
                    }
                    .padding(.top, 4)
                }
            }
        }
    }

    private var weekHeaderStrip: some View {
        let week = BojiWorkoutRecordCollector219.mondayWeek(containing: anchorDate)
        let cal = ClubDates.calendar
        let weekdays = ["一", "二", "三", "四", "五", "六", "日"]
        var tiersByKey: [String: [BojiEffortTier219]] = [:]
        for item in weekItems { tiersByKey[item.dateKey, default: []].append(item.effortTier) }

        return HStack(spacing: 4) {
            ForEach(Array(week.enumerated()), id: \.offset) { idx, day in
                let key = ClubDates.key(day)
                let isSelected = cal.isDate(day, inSameDayAs: anchorDate)
                let isFuture = ClubDates.isFuture(day)
                Button {
                    guard !isFuture else { return }
                    BojiHaptics.selection()
                    anchorDate = day
                } label: {
                    VStack(spacing: 5) {
                        Text(weekdays[idx % 7])
                            .font(.system(size: 11, weight: isSelected ? .bold : .medium))
                            .foregroundStyle(isSelected ? BojiColor.timerAccent : BojiColor.textTertiary)
                        BojiTrainingMultiEffortRing219(
                            tiers: tiersByKey[key] ?? [],
                            diameter: 34,
                            lineWidth: (tiersByKey[key]?.isEmpty ?? true) ? 1.4 : 3.0,
                            showCheckmark: false,
                            centerText: "\(cal.component(.day, from: day))",
                            selected: isSelected
                        )
                        .opacity(isFuture ? 0.34 : 1)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .disabled(isFuture)
            }
        }
    }

    private func timelineRow(_ item: BojiWorkoutRecordItem219, isLast: Bool) -> some View {
        Button {
            BojiHaptics.tick()
            onSelectSession(item)
        } label: {
            HStack(alignment: .top, spacing: 14) {
                // 左侧彩色耗能节点 + 连续时间线
                VStack(spacing: 0) {
                    Circle()
                        .fill(item.effortTier.color)
                        .frame(width: 9, height: 9)
                        .padding(.top, 6)
                    if !isLast {
                        Rectangle()
                            .fill(BojiColor.divider)
                            .frame(width: 1.5)
                            .frame(maxHeight: .infinity)
                            .padding(.top, 4)
                    }
                }
                .frame(width: 12)

                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .lineLimit(1)

                    HStack(spacing: 8) {
                        if let st = item.startedAt {
                            Text(ClubDates.label(st, format: "HH:mm"))
                        }
                        Text("\(item.durationMinutes) 分钟")
                        if item.volumeKG > 0 {
                            Text("\(Int(item.volumeKG.rounded())) kg")
                        } else {
                            Text("\(item.calories) 千卡")
                        }
                    }
                    .font(.system(size: 13).monospacedDigit())
                    .foregroundStyle(BojiColor.textSecondary)

                    if let place = item.placeName, !place.isEmpty {
                        HStack(spacing: 4) {
                            Image(systemName: "mappin.and.ellipse")
                                .font(.system(size: 10.5))
                            Text(place)
                                .lineLimit(1)
                        }
                        .font(.system(size: 12))
                        .foregroundStyle(BojiColor.textTertiary)
                    }
                }
                .padding(.bottom, isLast ? 6 : 18)

                Spacer(minLength: 8)

                // 右侧来源视觉徽章（力量用品牌黑底「薄」徽章，有氧用品牌蓝圆环徽章）
                if item.isCardioOnly {
                    ZStack {
                        Circle()
                            .stroke(BojiColor.timerAccent.opacity(0.24), lineWidth: 4.5)
                        Circle()
                            .trim(from: 0, to: 0.78)
                            .stroke(item.effortTier.ringColor, style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Image(systemName: "figure.run")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                    }
                    .frame(width: 44, height: 44)
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .fill(BojiColor.inkPrimary)
                        Text("薄")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(BojiColor.invertedInk)
                    }
                    .frame(width: 44, height: 44)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.bojiTapRow)
    }
}

/// 训练明细工作台 — 视图 3：耗能色环月历（整月色环打卡 + 下方选中日耗能自评场次列表）。
struct BojiTrainingEffortCalendarView219: View {
    @Binding var selectedDate: Date
    let onSelectSession: (BojiWorkoutRecordItem219) -> Void
    @EnvironmentObject private var store: AppStore
    @State private var displayedMonth: Date

    init(selectedDate: Binding<Date>, onSelectSession: @escaping (BojiWorkoutRecordItem219) -> Void) {
        self._selectedDate = selectedDate
        self.onSelectSession = onSelectSession
        self._displayedMonth = State(initialValue: selectedDate.wrappedValue)
    }

    private var monthDays: [Date?] {
        let cal = ClubDates.calendar
        guard let range = cal.range(of: .day, in: .month, for: displayedMonth),
              let first = cal.date(from: cal.dateComponents([.year, .month], from: displayedMonth)) else { return [] }
        let weekday = cal.component(.weekday, from: first)
        let leadingBlanks = (weekday + 5) % 7
        var cells: [Date?] = Array(repeating: nil, count: leadingBlanks)
        for day in range {
            if let d = cal.date(byAdding: .day, value: day - 1, to: first) {
                cells.append(d)
            }
        }
        return cells
    }

    var body: some View {
        let cal = ClubDates.calendar
        let days = monthDays
        let validDates = days.compactMap { $0 }
        let monthItems = BojiWorkoutRecordCollector219.collect(store: store, keys: validDates.map(ClubDates.key))
        let byKey = monthItems.reduce(into: [String: [BojiWorkoutRecordItem219]]()) { acc, item in
            acc[item.dateKey, default: []].append(item)
        }
        let selectedKey = ClubDates.key(selectedDate)
        let selectedSessions = byKey[selectedKey] ?? BojiWorkoutRecordCollector219.collect(store: store, keys: [selectedKey])

        VStack(alignment: .leading, spacing: 16) {
            // 月份切换 + 耗能图例
            HStack {
                Button {
                    BojiHaptics.selection()
                    if let prev = cal.date(byAdding: .month, value: -1, to: displayedMonth) { displayedMonth = prev }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .frame(width: 32, height: 32)
                        .background(BojiColor.subtleSurface, in: Circle())
                }
                .buttonStyle(.bojiTap)

                Spacer()

                Text(ClubDates.label(displayedMonth, format: "yyyy年M月"))
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(BojiColor.textPrimary)

                Spacer()

                let canGoNextMonth = !cal.isDate(displayedMonth, equalTo: Date(), toGranularity: .month) && displayedMonth < Date()
                Button {
                    guard canGoNextMonth else { return }
                    BojiHaptics.selection()
                    if let next = cal.date(byAdding: .month, value: 1, to: displayedMonth) { displayedMonth = next }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(canGoNextMonth ? BojiColor.textPrimary : BojiColor.textTertiary.opacity(0.4))
                        .frame(width: 32, height: 32)
                        .background(BojiColor.subtleSurface, in: Circle())
                }
                .buttonStyle(.bojiTap)
                .disabled(!canGoNextMonth)
            }

            // 耗能色环图例
            HStack(spacing: 12) {
                Text("耗能")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(BojiColor.textTertiary)
                ForEach([BojiEffortTier219.easy, .moderate, .hard, .maximal], id: \.self) { tier in
                    HStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                            .fill(tier.color)
                            .frame(width: 8, height: 8)
                        Text(tier.title)
                            .font(.caption)
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                }
                Spacer(minLength: 0)
            }

            // 星期标题
            HStack(spacing: 0) {
                ForEach(["一", "二", "三", "四", "五", "六", "日"], id: \.self) { wd in
                    Text(wd)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BojiColor.textTertiary)
                        .frame(maxWidth: .infinity)
                }
            }

            // 月历网格
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 10) {
                ForEach(Array(days.enumerated()), id: \.offset) { _, maybeDate in
                    if let d = maybeDate {
                        let key = ClubDates.key(d)
                        let daySessions = byKey[key] ?? []
                        let isSel = cal.isDate(d, inSameDayAs: selectedDate)
                        let isFuture = ClubDates.isFuture(d)
                        let dayNum = "\(cal.component(.day, from: d))"

                        Button {
                            guard !isFuture else { return }
                            BojiHaptics.selection()
                            selectedDate = d
                        } label: {
                            VStack(spacing: 4) {
                                if !daySessions.isEmpty {
                                    BojiTrainingMultiEffortRing219(
                                        tiers: daySessions.map(\.effortTier),
                                        diameter: 34,
                                        lineWidth: 2.8,
                                        showCheckmark: true,
                                        selected: isSel
                                    )
                                    let firstTag = daySessions[0].shortTag
                                    let tagText = daySessions.count > 1 ? "\(firstTag) +\(daySessions.count - 1)" : firstTag
                                    Text(tagText)
                                        .font(.system(size: 9.5, weight: .medium))
                                        .foregroundStyle(isSel ? BojiColor.timerAccent : BojiColor.textSecondary)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.75)
                                } else {
                                    Text(dayNum)
                                        .font(.system(size: 14, weight: isSel ? .bold : .medium, design: .rounded).monospacedDigit())
                                        .foregroundStyle(isSel ? BojiColor.timerAccent : (isFuture ? BojiColor.textTertiary.opacity(0.45) : BojiColor.textPrimary))
                                        .frame(width: 34, height: 34)
                                    Text(" ")
                                        .font(.system(size: 9.5))
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                            .background(
                                isSel ? BojiColor.timerAccent.opacity(0.10) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(isFuture)
                    } else {
                        Color.clear.frame(height: 50)
                    }
                }
            }

            Divider().overlay(BojiColor.divider)

            // 选中日期场次摘要 + 自评色块列表
            HStack(alignment: .firstTextBaseline) {
                if cal.isDateInToday(selectedDate) {
                    Text("今天")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(BojiColor.timerAccent)
                }
                Text(ClubDates.label(selectedDate, format: "M月d日 EEEE"))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                Spacer()
                if !selectedSessions.isEmpty {
                    let mins = selectedSessions.reduce(0) { $0 + $1.durationMinutes }
                    Text("\(selectedSessions.count) 次  \(mins) 分")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(BojiColor.textSecondary)
                }
            }

            if selectedSessions.isEmpty {
                Text("这一天暂无已确认的训练记录")
                    .font(.subheadline)
                    .foregroundStyle(BojiColor.textTertiary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 18)
            } else {
                VStack(spacing: 10) {
                    ForEach(selectedSessions) { item in
                        Button {
                            BojiHaptics.tick()
                            onSelectSession(item)
                        } label: {
                            HStack(spacing: 12) {
                                VStack(spacing: 2) {
                                    Text(item.effortRating.map { "\($0)" } ?? "—")
                                        .font(.system(size: 15, weight: .bold, design: .rounded).monospacedDigit())
                                        .foregroundStyle(item.effortRating != nil ? .white : BojiColor.textSecondary)
                                        .frame(width: 34, height: 34)
                                        .background(
                                            item.effortRating != nil ? item.effortTier.color : BojiColor.subtleSurface,
                                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        )
                                    Text(item.effortRating != nil ? "自评" : "未评")
                                        .font(.system(size: 9.5, weight: .medium))
                                        .foregroundStyle(BojiColor.textTertiary)
                                }

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.title)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(BojiColor.textPrimary)
                                        .lineLimit(1)
                                    HStack(spacing: 8) {
                                        if let st = item.startedAt {
                                            Text(ClubDates.label(st, format: "HH:mm"))
                                        }
                                        Text("\(item.durationMinutes) 分钟")
                                        if item.volumeKG > 0 {
                                            Text("\(Int(item.volumeKG.rounded())) kg")
                                        } else {
                                            Text("\(item.calories) 千卡")
                                        }
                                    }
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(BojiColor.textSecondary)
                                }

                                Spacer(minLength: 6)

                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(BojiColor.textTertiary)
                            }
                            .padding(12)
                            .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .strokeBorder(BojiColor.borderHairline, lineWidth: 0.6)
                            )
                        }
                        .buttonStyle(.bojiTap)
                    }
                }
            }
        }
        .bojiOnChange(of: selectedDate) { _, newDate in
            if !cal.isDate(newDate, equalTo: displayedMonth, toGranularity: .month) {
                displayedMonth = newDate
            }
        }
    }
}

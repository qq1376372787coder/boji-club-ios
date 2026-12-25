import SwiftUI
import UIKit

// MARK: - BUILD189 #1：训练包封面的「肌肉几何」图形库
//
// 每个部位一个抽象几何图形（不画人）：胸 = 两块圆底胸板，肩 = 一道拱，背 = V 形倒梯形 + 脊线，
// 手臂 = 屈臂的 L 形 + 肱二头一个圆，腿 = 两个水滴，臀 = 两个圆，核心 = 2×3 圆角格，
// 有氧 = 一道心电折线，全身 = 圆 + 倒梯形。坐标按正方形 0…1 写，各部件互不重叠（背的脊线是镂空）。
// 训练包封面、勋章、分享海报都用这一套。

enum BojiMuscleGlyph: String, CaseIterable, Identifiable {
    case chest, shoulders, back, arms, legs, glutes, core, cardio, fullBody

    var id: String { rawValue }

    var label: String {
        switch self {
        case .chest: return "胸"
        case .shoulders: return "肩"
        case .back: return "背"
        case .arms: return "手臂"
        case .legs: return "腿"
        case .glutes: return "臀"
        case .core: return "核心"
        case .cardio: return "有氧"
        case .fullBody: return "全身"
        }
    }

    /// 从部位名认出图形（「大腿」「小腿」都是腿，「二头」「三头」都是手臂）。
    static func of(_ raw: String) -> BojiMuscleGlyph? {
        let t = raw
        if t.contains("全身") { return .fullBody }
        if t.contains("有氧") || t.contains("跑") || t.contains("燃脂") { return .cardio }
        if t.contains("胸") { return .chest }
        if t.contains("肩") { return .shoulders }
        if t.contains("背") { return .back }
        if t.contains("臂") || t.contains("二头") || t.contains("三头") { return .arms }
        if t.contains("臀") { return .glutes }
        if t.contains("腿") { return .legs }
        if t.contains("核心") || t.contains("腹") { return .core }
        return nil
    }

    static func list(from parts: [String]) -> [BojiMuscleGlyph] {
        var out: [BojiMuscleGlyph] = []
        for part in parts {
            if let g = of(part), !out.contains(g) { out.append(g) }
        }
        return out
    }

    /// 背的脊线是从倒梯形里镂空的，要用奇偶填充。
    var usesEvenOdd: Bool { self == .back }

    func path(in rect: CGRect, rotation: Angle = .zero) -> Path {
        let s = min(rect.width, rect.height)
        let ox = rect.midX - s / 2
        let oy = rect.midY - s / 2
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * s, y: oy + y * s) }
        func box(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat) -> CGRect {
            CGRect(x: ox + x0 * s, y: oy + y0 * s, width: (x1 - x0) * s, height: (y1 - y0) * s)
        }
        var path = Path()
        switch self {
        case .chest:
            let plates: [(CGFloat, CGFloat)] = [(0.06, 0.47), (0.53, 0.94)]
            for (x0, x1) in plates {
                let top: CGFloat = 0.16, belly: CGFloat = 0.56, r: CGFloat = 0.05
                path.move(to: p(x0, top + r))
                path.addQuadCurve(to: p(x0 + r, top), control: p(x0, top))
                path.addLine(to: p(x1 - r, top))
                path.addQuadCurve(to: p(x1, top + r), control: p(x1, top))
                path.addLine(to: p(x1, belly))
                path.addCurve(to: p(x0, belly), control1: p(x1, belly + 0.34), control2: p(x0, belly + 0.34))
                path.closeSubpath()
            }
        case .shoulders:
            var arch = Path()
            arch.addArc(center: p(0.5, 0.74), radius: 0.36 * s, startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
            path = arch.strokedPath(StrokeStyle(lineWidth: 0.26 * s, lineCap: .round))
        case .back:
            path.addLines([p(0.06, 0.10), p(0.94, 0.10), p(0.66, 0.92), p(0.34, 0.92)])
            path.closeSubpath()
            path.addRect(box(0.47, 0.20, 0.53, 0.84))
        case .arms:
            let corner = CGSize(width: 0.12 * s, height: 0.12 * s)
            path.addRoundedRect(in: box(0.08, 0.66, 0.62, 0.90), cornerSize: corner)
            path.addRoundedRect(in: box(0.66, 0.10, 0.90, 0.90), cornerSize: corner)
            path.addEllipse(in: box(0.21, 0.33, 0.51, 0.63))
        case .legs:
            let centers: [CGFloat] = [0.28, 0.72]
            for cx in centers {
                path.move(to: p(cx, 0.04))
                path.addCurve(to: p(cx + 0.2, 0.66), control1: p(cx + 0.06, 0.28), control2: p(cx + 0.2, 0.46))
                path.addCurve(to: p(cx - 0.2, 0.66), control1: p(cx + 0.2, 0.97), control2: p(cx - 0.2, 0.97))
                path.addCurve(to: p(cx, 0.04), control1: p(cx - 0.2, 0.46), control2: p(cx - 0.06, 0.28))
                path.closeSubpath()
            }
        case .glutes:
            path.addEllipse(in: box(0.09, 0.34, 0.49, 0.74))
            path.addEllipse(in: box(0.51, 0.34, 0.91, 0.74))
        case .core:
            let corner = CGSize(width: 0.06 * s, height: 0.06 * s)
            let cols: [(CGFloat, CGFloat)] = [(0.18, 0.48), (0.52, 0.82)]
            let rows: [(CGFloat, CGFloat)] = [(0.08, 0.34), (0.38, 0.64), (0.68, 0.94)]
            for (y0, y1) in rows {
                for (x0, x1) in cols { path.addRoundedRect(in: box(x0, y0, x1, y1), cornerSize: corner) }
            }
        case .cardio:
            var line = Path()
            line.addLines([p(0.04, 0.58), p(0.26, 0.58), p(0.37, 0.30), p(0.52, 0.84), p(0.65, 0.16), p(0.75, 0.58), p(0.96, 0.58)])
            path = line.strokedPath(StrokeStyle(lineWidth: 0.13 * s, lineCap: .round, lineJoin: .round))
        case .fullBody:
            path.addEllipse(in: box(0.36, 0.04, 0.64, 0.32))
            path.addLines([p(0.18, 0.38), p(0.82, 0.38), p(0.64, 0.96), p(0.36, 0.96)])
            path.closeSubpath()
        }
        guard rotation.radians != 0 else { return path }
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let t = CGAffineTransform(translationX: c.x, y: c.y)
            .rotated(by: CGFloat(rotation.radians))
            .translatedBy(x: -c.x, y: -c.y)
        return path.applying(t)
    }
}

struct BojiMuscleGlyphShape: Shape {
    let glyph: BojiMuscleGlyph
    var rotation: Angle = .zero
    func path(in rect: CGRect) -> Path { glyph.path(in: rect, rotation: rotation) }
}

/// 一层「印刷」：实色，或者裁在图形里的半调网点（孔版那一层）。
struct BojiGlyphPrint: View {
    enum Ink { case solid, halftone(pitch: CGFloat) }
    let glyph: BojiMuscleGlyph
    let color: Color
    var rotation: Angle = .zero
    var ink: Ink = .solid

    var body: some View {
        switch ink {
        case .solid:
            BojiMuscleGlyphShape(glyph: glyph, rotation: rotation)
                .fill(color, style: FillStyle(eoFill: glyph.usesEvenOdd))
        case .halftone(let pitch):
            Canvas { ctx, size in
                let rect = CGRect(origin: .zero, size: size)
                ctx.clip(to: glyph.path(in: rect, rotation: rotation), style: FillStyle(eoFill: glyph.usesEvenOdd))
                let step = max(2.5, pitch)
                var y: CGFloat = step / 2
                var row = 0
                while y < size.height {
                    var x: CGFloat = row.isMultiple(of: 2) ? step / 2 : step
                    let r = step * (0.20 + 0.18 * y / max(1, size.height))
                    while x < size.width {
                        ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(color))
                        x += step
                    }
                    y += step * 0.866
                    row += 1
                }
            }
            .allowsHitTesting(false)
        }
    }
}

// MARK: 四色 + 家族配色

enum BojiPosterInk {
    // BUILD195 #10：孔版油墨饱和度降约 35%（珊瑚 / 雾蓝 / 沙黄），一排封面放在一起不再刺眼。
    static let vermilion = Color(red: 0.851, green: 0.443, blue: 0.369)
    static let cobalt = Color(red: 0.302, green: 0.427, blue: 0.639)
    static let mustard = Color(red: 0.878, green: 0.718, blue: 0.408)
    static let ink = Color(red: 0.102, green: 0.098, blue: 0.106)
    static let paper = Color(red: 0.957, green: 0.937, blue: 0.894)
    /// 深色模式的纸：#1C1C1E。
    static let graphite = Color(red: 0.110, green: 0.110, blue: 0.118)
}

struct BojiPosterPalette {
    let ground: Color
    let primary: Color
    let secondary: Color
    let text: Color
    /// BUILD191 #15：压在 primary 色块上的字色（nil = 按 BojiPackPoster.ink(on:) 推算）。
    var onPrimary: Color? = nil
    /// BUILD191 #15：烫金 / 金属点缀色（票根的票号和条码）。nil = 不用。
    var foil: Color? = nil
}

// MARK: BUILD191 #15：每种封面风格一套独立配色

/// 原来三种风格共用同一套朱红 / 钴蓝 / 芥黄，只换构图，看起来像「同样的颜色换个摆法」。
/// 现在每种风格有自己的材质和颜色，部位家族只在这套颜色里挑主色：
/// - 孔版：印刷感，保留朱红 / 钴蓝 / 芥黄 + 米白纸；
/// - 杠铃片：深石墨底 + 金属轮缘，片面是比赛杠铃片的颜色（推红、拉蓝、腿黄、核心绿、有氧白）；
/// - 票根：牛皮纸底 + 奶油色票面 + 深色油墨（酒红 / 藏青 / 森林绿 / 墨黑 / 深青），票号和条码烫金。
enum BojiPosterStyleInk {
    // 杠铃片
    // BUILD195 #10：比赛杠铃片色降 40% 饱和、加灰，而且只用在一圈轮缘上。
    static let plateRed = Color(red: 0.722, green: 0.361, blue: 0.341)
    static let plateBlue = Color(red: 0.357, green: 0.475, blue: 0.651)
    static let plateYellow = Color(red: 0.820, green: 0.710, blue: 0.420)
    static let plateGreen = Color(red: 0.384, green: 0.573, blue: 0.459)
    static let plateWhite = Color(red: 0.933, green: 0.929, blue: 0.910)
    static let steel = Color(red: 0.722, green: 0.733, blue: 0.753)
    static let plateGround = Color(red: 0.157, green: 0.165, blue: 0.180)
    static let plateGroundDark = Color(red: 0.086, green: 0.090, blue: 0.098)
    // 票根
    static let kraft = Color(red: 0.792, green: 0.667, blue: 0.510)
    static let kraftDark = Color(red: 0.255, green: 0.216, blue: 0.176)
    static let cream = Color(red: 0.965, green: 0.937, blue: 0.859)
    static let creamDark = Color(red: 0.820, green: 0.792, blue: 0.722)
    static let wine = Color(red: 0.506, green: 0.110, blue: 0.169)
    static let navy = Color(red: 0.118, green: 0.192, blue: 0.376)
    static let forest = Color(red: 0.122, green: 0.322, blue: 0.231)
    static let inkBlack = Color(red: 0.133, green: 0.125, blue: 0.118)
    static let deepTeal = Color(red: 0.067, green: 0.341, blue: 0.376)
    static let gold = Color(red: 0.757, green: 0.596, blue: 0.282)
}

// MARK: 封面风格（每个包单独存，默认 B 孔版）

enum BojiPackCoverStyle: String, CaseIterable, Identifiable {
    // BUILD190：A 构成、C 巨字下线；存过 A / C 的包读不出值，自动回落到默认 B。
    case riso = "B"
    case plate = "D"
    case ticket = "E"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .riso: return "巨数"
        case .plate: return "质感"
        case .ticket: return "小票"
        }
    }
}

final class BojiPackCoverStyleStore: ObservableObject {
    static let shared = BojiPackCoverStyleStore()
    static let defaultStyle: BojiPackCoverStyle = .riso

    @Published private(set) var revision = UUID()
    private let key = "boji.pack.coverStyle.v189"
    private var map: [String: String]

    private init() {
        map = UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
    }

    func style(for id: UUID) -> BojiPackCoverStyle {
        map[id.uuidString.lowercased()].flatMap(BojiPackCoverStyle.init(rawValue:)) ?? Self.defaultStyle
    }

    func set(_ style: BojiPackCoverStyle, for id: UUID) {
        map[id.uuidString.lowercased()] = style.rawValue
        UserDefaults.standard.set(map, forKey: key)
        revision = UUID()
    }
}

/// 按训练包 id 算出的固定随机数：同一个包每次都一样，不同包略有不同。
struct BojiPosterSeed {
    let raw: UInt64

    init(_ id: UUID) {
        var h: UInt64 = 0xcbf29ce484222325
        withUnsafeBytes(of: id.uuid) { bytes in
            for b in bytes {
                h ^= UInt64(b)
                h = h &* 0x100000001b3
            }
        }
        raw = h
    }

    /// 0…1。
    func unit(_ salt: UInt64) -> CGFloat {
        var x = raw ^ (salt &* 0x9E3779B97F4A7C15)
        x ^= x >> 33
        x = x &* 0xff51afd7ed558ccd
        x ^= x >> 33
        return CGFloat(x % 10_000) / 10_000
    }

    /// −4°…+4°。
    func degrees(_ salt: UInt64) -> Double { Double(unit(salt)) * 8 - 4 }

    /// 右上角的期号 01–99。
    var issue: Int { Int(raw % 99) + 1 }
}

// MARK: 字体：思源黑体 Heavy（常用字子集）+ Archivo Black，都是 SIL OFL

enum BojiPosterFont {
    static let heavyName = "SourceHanSansCN-Heavy"
    static let numberName = "ArchivoBlack-Regular"
    private static let hasHeavy = UIFont(name: heavyName, size: 12) != nil
    private static let hasNumber = UIFont(name: numberName, size: 12) != nil

    static func heavy(_ size: CGFloat) -> Font {
        hasHeavy ? .custom(heavyName, fixedSize: size) : .system(size: size, weight: .black)
    }

    static func number(_ size: CGFloat) -> Font {
        hasNumber ? .custom(numberName, fixedSize: size) : .system(size: size, weight: .black, design: .rounded)
    }
}

// MARK: 纸纹颗粒：只画一次，缓存成小图平铺，滚动不重算

enum BojiPaperGrain {
    static let tile: UIImage = {
        let size = CGSize(width: 128, height: 128)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = false
        var state: UInt64 = 189
        func next() -> CGFloat {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return CGFloat(state >> 40) / CGFloat(1 << 24)
        }
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            for _ in 0..<1800 {
                let x = next() * size.width
                let y = next() * size.height
                let dark = next() < 0.6
                UIColor(white: dark ? 0 : 1, alpha: 0.04 + next() * 0.10).setFill()
                ctx.fill(CGRect(x: x, y: y, width: 0.7, height: 0.7))
            }
        }
    }()
}

struct BojiPaperGrainLayer: View {
    var body: some View {
        Image(uiImage: BojiPaperGrain.tile)
            .resizable(resizingMode: .tile)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

// MARK: 编辑页「封面风格」孔版 / 杠铃片 / 票根

/// 三张小样，点一下就选中；编辑页保存时才写进 BojiPackCoverStyleStore。
struct BojiPackCoverStylePicker: View {
    @Binding var selection: BojiPackCoverStyle
    let packID: UUID
    let title: String
    let muscleTag: String
    var muscleSets: [String: Int]? = nil
    var moves: Int? = nil
    var minutes: Int? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ForEach(BojiPackCoverStyle.allCases) { option in
                let selected = selection == option
                Button {
                    BojiHaptics.tick()
                    selection = option
                } label: {
                    VStack(spacing: 6) {
                        BojiPackPoster(
                            packID: packID,
                            title: title,
                            muscleTag: muscleTag,
                            muscleSets: muscleSets,
                            moves: moves,
                            minutes: minutes,
                            style: option
                        )
                        .frame(width: 60)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(selected ? BojiColor.textPrimary : BojiColor.outline, lineWidth: selected ? 2 : 0.5)
                        )
                        Text(option.title)
                            .font(.system(size: 12, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? BojiColor.textPrimary : BojiColor.textSecondary)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("封面风格 \(option.title)")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
    }
}

import SwiftUI
import UIKit
import AudioToolbox

// MARK: - BUILD194 成长季 / 俱乐部重做：材质、音效、开关
//
// 成长季 = 墙上的一根奖牌架，俱乐部 = 会所里的一面墙。和首页的唱机、冰箱门同一套语言：
// 一件真实的器物，数据就是器物的状态。颜色只来自材质（钢、铜银金、牛皮纸、烤漆、软木），不用装饰渐变。
// 这个文件只放「材质」：颜色、纹理贴图（生成一次后缓存）、压印字、音效。

enum BojiRedesign194 {
    /// 新旧切换开关。出问题时把 `boji.redesign194.enabled` 写成 false 即回到 192 / 193 的页面。
    static var enabled: Bool {
        UserDefaults.standard.object(forKey: "boji.redesign194.enabled") as? Bool ?? true
    }
}

// MARK: 颜色

enum BojiMaterial194 {
    /// 微水泥墙面（浅色 = 开灯的会所，深色 = 关灯的会所）。
    static func wall(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.094, green: 0.098, blue: 0.106) : Color(red: 0.902, green: 0.894, blue: 0.875)
    }
    static func wallDeep(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.066, green: 0.070, blue: 0.075) : Color(red: 0.851, green: 0.839, blue: 0.816)
    }
    /// 物体投在墙上的影子。
    static func shadow(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.black.opacity(0.7) : Color(red: 0.12, green: 0.10, blue: 0.08).opacity(0.28)
    }
    /// 射灯打在墙上的暖光。
    static func spot(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 1.0, green: 0.84, blue: 0.59).opacity(0.30) : Color(red: 1.0, green: 0.965, blue: 0.886).opacity(0.85)
    }

    /// 拉丝钢（从上到下：高光 → 主体 → 暗部 → 反光）。
    static func steel(_ scheme: ColorScheme) -> [Gradient.Stop] {
        if scheme == .dark {
            return [.init(color: Color(white: 0.60), location: 0), .init(color: Color(white: 0.42), location: 0.4),
                    .init(color: Color(white: 0.24), location: 0.65), .init(color: Color(white: 0.43), location: 1)]
        }
        return [.init(color: Color(white: 0.945), location: 0), .init(color: Color(white: 0.77), location: 0.38),
                .init(color: Color(white: 0.56), location: 0.62), .init(color: Color(white: 0.79), location: 1)]
    }

    static let kraft = Color(red: 0.788, green: 0.651, blue: 0.471)
    static let kraftDark = Color(red: 0.561, green: 0.459, blue: 0.322)
    static let kraftInk = Color(red: 0.231, green: 0.165, blue: 0.094)
    static let twine = Color(red: 0.749, green: 0.631, blue: 0.478)
    static let brass = [Color(red: 0.914, green: 0.812, blue: 0.561), Color(red: 0.706, green: 0.541, blue: 0.239)]
    static let brassInk = Color(red: 0.227, green: 0.165, blue: 0.063)
    static let note = Color(red: 0.957, green: 0.937, blue: 0.851)
    static let noteDark = Color(red: 0.749, green: 0.722, blue: 0.627)
    static let flap = Color(red: 0.082, green: 0.086, blue: 0.090)
    static let flapInk = Color(red: 0.949, green: 0.945, blue: 0.933)
    static let flapAccent = Color(red: 0.945, green: 0.773, blue: 0.416)
    static let cork = Color(red: 0.722, green: 0.545, blue: 0.353)
    static let corkDark = Color(red: 0.478, green: 0.353, blue: 0.224)
    static let corkFrame = Color(red: 0.427, green: 0.298, blue: 0.184)
    static let vermilion = Color(red: 0.706, green: 0.263, blue: 0.184)
    static let lampGlow = Color(red: 1.0, green: 0.85, blue: 0.58)

    /// 缎带颜色：赛季主题色（服务端 `accent`），没有时墨蓝。
    static func ribbon(_ hex: String?) -> Color {
        if let hex, let color = Color(boji194Hex: hex) { return color }
        return Color(red: 0.165, green: 0.239, blue: 0.361)
    }

    /// 柜门烤漆。
    static func lockerPaint(_ scheme: ColorScheme) -> [Color] {
        scheme == .dark
            ? [Color(red: 0.204, green: 0.212, blue: 0.227), Color(red: 0.145, green: 0.153, blue: 0.165)]
            : [Color(red: 0.925, green: 0.918, blue: 0.898), Color(red: 0.839, green: 0.827, blue: 0.804)]
    }
}

extension Color {
    /// "#2A3D5C" / "2A3D5C"。
    init?(boji194Hex raw: String) {
        let hex = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        guard hex.count == 6, let value = UInt32(hex, radix: 16) else { return nil }
        self.init(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }
}

// MARK: 奖牌材质

enum BojiMedalTier194: String {
    case bronze, silver, gold

    /// 服务端 `tier` 优先；没有时按任务排序三等分：前 1/3 铜、中间银、最后金。
    static func of(_ task: ClubSeasonTask, index: Int, count: Int) -> BojiMedalTier194 {
        if let raw = task.tier, let tier = BojiMedalTier194(rawValue: raw) { return tier }
        guard count > 2 else { return index == count - 1 ? .gold : .silver }
        let third = Double(index) / Double(count)
        if third < 1.0 / 3.0 { return .bronze }
        if third < 2.0 / 3.0 { return .silver }
        return .gold
    }

    /// 外圈的环形渐变（金属转一圈的明暗）。
    var rim: [Color] {
        switch self {
        case .bronze: return [c(0x7D4F25), c(0xD29A62), c(0xF1CD9D), c(0xB5763F), c(0x6E431F), c(0xC88A50), c(0x7D4F25)]
        case .silver: return [c(0x80868D), c(0xE6EAEE), c(0xFFFFFF), c(0xA9AFB6), c(0x737981), c(0xD3D8DD), c(0x80868D)]
        case .gold: return [c(0x8E6820), c(0xE6C060), c(0xFFF0B8), c(0xC7983A), c(0x80601E), c(0xE0B550), c(0x8E6820)]
        }
    }
    /// 牌面（亮 → 暗）。
    var face: [Color] {
        switch self {
        case .bronze: return [c(0xD9A571), c(0xA8692F)]
        case .silver: return [c(0xF4F6F8), c(0xA7ADB4)]
        case .gold: return [c(0xF6DC8A), c(0xBF8F2E)]
        }
    }
    /// 压印图形 / 刻字的颜色。
    var ink: Color {
        switch self {
        case .bronze: return c(0x6A3F18)
        case .silver: return c(0x5D636A)
        case .gold: return c(0x7A5816)
        }
    }
    var title: String {
        switch self { case .bronze: return "铜"; case .silver: return "银"; case .gold: return "金" }
    }

    private func c(_ hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

// MARK: 纹理贴图（每种只生成一次，缓存成位图平铺；不每帧画噪点）

enum BojiTexture194 {
    enum Kind: Hashable { case wall, paper, cork, frost }

    private static let cache = NSCache<NSString, UIImage>()

    private static func key(_ kind: Kind) -> NSString {
        switch kind { case .wall: return "wall"; case .paper: return "paper"; case .cork: return "cork"; case .frost: return "frost" }
    }

    static func image(_ kind: Kind) -> UIImage {
        if let hit = cache.object(forKey: key(kind)) { return hit }
        let side: CGFloat = kind == .cork ? 140 : 180
        let format = UIGraphicsImageRendererFormat.default()
        format.opaque = false
        format.scale = 2
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { context in
            var rng = BojiSeededRNG194(seed: kind == .wall ? 194 : (kind == .paper ? 7 : (kind == .cork ? 31 : 77)))
            let cg = context.cgContext
            let count: Int
            let alpha: ClosedRange<CGFloat>
            let radius: ClosedRange<CGFloat>
            let tone: (CGFloat) -> UIColor
            switch kind {
            case .wall:
                count = 1400; alpha = 0.02...0.07; radius = 0.3...0.9
                tone = { $0 > 0.5 ? UIColor.black : UIColor.white }
            case .paper:
                count = 900; alpha = 0.05...0.18; radius = 0.3...1.0
                tone = { $0 > 0.35 ? UIColor(red: 0.30, green: 0.20, blue: 0.10, alpha: 1) : UIColor.white }
            case .cork:
                count = 1100; alpha = 0.18...0.5; radius = 0.4...1.6
                tone = { $0 > 0.4 ? UIColor(red: 0.25, green: 0.15, blue: 0.05, alpha: 1) : UIColor(red: 0.95, green: 0.82, blue: 0.62, alpha: 1) }
            case .frost:
                count = 1600; alpha = 0.10...0.35; radius = 0.3...0.8
                tone = { _ in UIColor.white }
            }
            for _ in 0..<count {
                let x = CGFloat.random(in: 0..<side, using: &rng)
                let y = CGFloat.random(in: 0..<side, using: &rng)
                let r = CGFloat.random(in: radius, using: &rng)
                let a = CGFloat.random(in: alpha, using: &rng)
                let pick = CGFloat.random(in: 0...1, using: &rng)
                cg.setFillColor(tone(pick).withAlphaComponent(a).cgColor)
                cg.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
            }
        }
        cache.setObject(image, forKey: key(kind))
        return image
    }
}

/// 平铺一张纹理（叠在底色上）。
struct BojiTextureLayer194: View {
    let kind: BojiTexture194.Kind
    var opacity: Double = 1

    var body: some View {
        Image(uiImage: BojiTexture194.image(kind))
            .resizable(resizingMode: .tile)
            .opacity(opacity)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// 会所墙面：底色 + 自上而下压暗 + 噪点。
struct BojiWallSurface194: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            LinearGradient(colors: [BojiMaterial194.wall(scheme), BojiMaterial194.wallDeep(scheme)], startPoint: .top, endPoint: .bottom)
            BojiTextureLayer194(kind: .wall, opacity: scheme == .dark ? 0.6 : 1)
        }
        .accessibilityHidden(true)
    }
}

/// 拉丝钢面（横向细纹 + 竖向明暗）。用在钢管、铭牌、把手。
struct BojiBrushedSteel194<S: Shape>: View {
    let shape: S
    var vertical = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        shape
            .fill(LinearGradient(stops: BojiMaterial194.steel(scheme),
                                 startPoint: vertical ? .leading : .top,
                                 endPoint: vertical ? .trailing : .bottom))
            .overlay {
                Canvas { context, size in
                    // 拉丝：一组很细的平行线，透明度随机。
                    var rng = BojiSeededRNG194(seed: 9)
                    let step: CGFloat = 1.5
                    var p: CGFloat = 0
                    while p < (vertical ? size.height : size.width) {
                        var line = Path()
                        if vertical {
                            line.move(to: CGPoint(x: 0, y: p)); line.addLine(to: CGPoint(x: size.width, y: p))
                        } else {
                            line.move(to: CGPoint(x: p, y: 0)); line.addLine(to: CGPoint(x: p, y: size.height))
                        }
                        context.stroke(line, with: .color(.white.opacity(Double.random(in: 0.02...0.12, using: &rng))), lineWidth: 0.5)
                        p += step
                    }
                }
                .clipShape(shape)
                .allowsHitTesting(false)
            }
    }
}

/// 压印字：上沿一道暗、下沿一道亮（金属铭牌、标签机字条）。
struct BojiEngraved194: ViewModifier {
    var depth: CGFloat = 0.8
    var dark = false
    func body(content: Content) -> some View {
        content
            .shadow(color: .white.opacity(dark ? 0.12 : 0.6), radius: 0, x: 0, y: depth)
            .shadow(color: .black.opacity(dark ? 0.6 : 0.25), radius: 0, x: 0, y: -depth * 0.8)
    }
}

extension View {
    func boji194Engraved(depth: CGFloat = 0.8, dark: Bool = false) -> some View { modifier(BojiEngraved194(depth: depth, dark: dark)) }
}

/// 黄铜小铭牌（「抄作业」「计划广场」这类墙上的标牌，奖牌上的「可领」）。
struct BojiBrassPlaque194: View {
    let text: String
    var size: CGFloat = 9

    var body: some View {
        Text(text)
            .font(.system(size: size, weight: .bold))
            .tracking(size * 0.28)
            .foregroundStyle(BojiMaterial194.brassInk)
            .padding(.leading, size * 0.9)
            .padding(.trailing, size * 0.62)
            .padding(.vertical, size * 0.34)
            .background(LinearGradient(colors: BojiMaterial194.brass, startPoint: .top, endPoint: .bottom), in: RoundedRectangle(cornerRadius: 2, style: .continuous))
            .overlay(alignment: .top) {
                Rectangle().fill(.white.opacity(0.5)).frame(height: 0.6).padding(.horizontal, 1)
            }
            .shadow(color: .black.opacity(0.25), radius: 1, y: 1)
    }
}

/// 手写体（吊牌、便签、白板）：沿用已打包的 ZCOOL 快乐体。
enum BojiHand194 {
    static func font(_ size: CGFloat) -> Font { .custom("ZCOOLKuaiLe-Regular", size: size) }
}

// MARK: 音效

/// 器物自己的声音：落钩、奖牌相碰、翻牌、柜门、贴纸、撕纸、灯绳。
/// 用系统声音播放：跟随静音键、和正在放的音乐混音、不动 App 的音频会话（唱机、短片、跑步播报都有自己的会话设置）。
/// 只在主线程调用（视图回调、显示链接回调）。
enum BojiSound194 {
    enum Cue: String, CaseIterable {
        case land = "boji194_land"
        case clink = "boji194_clink"
        case clinkSoft = "boji194_clink_soft"
        case flap = "boji194_flap"
        case locker = "boji194_locker"
        case sticker = "boji194_sticker"
        case tear = "boji194_tear"
        case lamp = "boji194_lamp"
    }

    /// 关掉后只保留触感。默认开。
    static var enabled: Bool {
        UserDefaults.standard.object(forKey: "boji.sound194.enabled") as? Bool ?? true
    }

    private static var ids: [Cue: SystemSoundID] = [:]
    private static var last: [Cue: CFTimeInterval] = [:]

    static func preload() {
        for cue in Cue.allCases where ids[cue] == nil { _ = id(for: cue) }
    }

    static func play(_ cue: Cue, minimumGap: CFTimeInterval = 0.06) {
        guard enabled else { return }
        let now = CACurrentMediaTime()
        if let previous = last[cue], now - previous < minimumGap { return }
        last[cue] = now
        guard let sound = id(for: cue) else { return }
        AudioServicesPlaySystemSound(sound)
    }

    private static func id(for cue: Cue) -> SystemSoundID? {
        if let hit = ids[cue] { return hit }
        guard let url = Bundle.main.url(forResource: cue.rawValue, withExtension: "wav", subdirectory: "Sounds194")
                ?? Bundle.main.url(forResource: cue.rawValue, withExtension: "wav") else { return nil }
        var sound: SystemSoundID = 0
        guard AudioServicesCreateSystemSoundID(url as CFURL, &sound) == kAudioServicesNoError else { return nil }
        ids[cue] = sound
        return sound
    }
}

// MARK: 工具

struct BojiSeededRNG194: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed &+ 0x9E3779B97F4A7C15 }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }

    /// 字符串做种子（贴纸位置、吊牌歪的角度按 id 固定）。
    static func seed(_ text: String) -> UInt64 {
        var hash: UInt64 = 1469598103934665603
        for byte in text.utf8 { hash = (hash ^ UInt64(byte)) &* 1099511628211 }
        return hash
    }
}

enum BojiNumber194 {
    /// 12,480 → "1.2 万"；860 → "860"。
    static func compact(_ value: Int) -> String {
        if value >= 10_000 {
            let w = Double(value) / 10_000
            return (w >= 100 ? String(format: "%.0f", w) : String(format: "%.1f", w)).replacingOccurrences(of: ".0", with: "") + " 万"
        }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }
}

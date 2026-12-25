import SwiftUI
import PhotosUI
import UIKit
import AVFoundation

// MARK: - BUILD178c 训练完成分享海报（全部重做）
// 不再用「标题 + 一段文字 + 几行数据」的通用卡片，而是围绕「数字」做排版：
// 巨幅数字 / 杂志封面 / 训练小票 / 瑞士网格 / 透明贴纸。全部 1080×1350，适合朋友圈与小红书。

struct BojiWorkoutPosterData {
    struct Item: Identifiable {
        let id = UUID()
        let name: String
        let sets: Int
        let best: String
        var isCardio: Bool = false
    }
    var date: Date
    var title: String
    var durationMinutes: Int?
    var sets: Int
    var volumeKG: Double
    var items: [Item]
    var km: Double?
    var prCount: Int
    var sessionNumber: Int
    var nickname: String?
    /// BUILD180：本场各部位有效组数（中文部位名 → 组数），供「肌群热力」海报使用。
    var muscleSets: [String: Int] = [:]
    /// BUILD181：本场结束时间（刚练完的 2 小时内，放照片默认先给「拍一张」）。
    var finishedAt: Date? = nil
    /// BUILD181：本场原声带（记组时 Apple Music 正在放的歌，「歌名 — 歌手」，按先后、去重）。供「专辑封面」B 面使用。
    var soundtrack: [String] = []

    /// v13 #13：统一主数字与单位口径（负重训练显示 KG，纯自重显示 SETS，纯有氧优先显示 KM 或 MIN）。
    var volumeText: String {
        if volumeKG > 0 { return Int(volumeKG.rounded()).formatted(.number.grouping(.automatic)) }
        if sets > 0 { return "\(sets)" }
        if let km, km > 0 { return String(format: "%.2f", km) }
        if let mins = durationMinutes, mins > 0 { return "\(mins)" }
        return "0"
    }
    var volumeUnit: String {
        if volumeKG > 0 { return "KG" }
        if sets > 0 { return "SETS" }
        if let km, km > 0 { return "KM" }
        return "MIN"
    }
    /// v18.12：海报上「N 个动作 / MOVES」只数力量动作（有氧单独写）；全是有氧时数有氧项目。
    var strengthItems: [Item] { items.filter { !$0.isCardio } }
    var cardioItems: [Item] { items.filter(\.isCardio) }
    var moveCount: Int { strengthItems.isEmpty ? cardioItems.count : strengthItems.count }
    /// 名字列表：最多 n 个，多出来的写「等 N 个」（原来直接截掉，看着像少了动作）。
    func namesLine(_ n: Int, separator: String = "、") -> String {
        let names = items.prefix(n).map(\.name).joined(separator: separator)
        return items.count > n ? names + " 等 \(items.count) 项" : names
    }
    var dateLine: String { ClubDates.label(date, format: "yyyy.MM.dd") }
    var weekday: String { ClubDates.label(date, format: "EEEE") }
    var issue: String { String(format: "No.%03d", max(1, sessionNumber)) }

    func itemDetailText(_ item: Item, separator: String = "  ") -> String {
        if item.isCardio {
            return item.best.isEmpty ? "已完成" : item.best
        }
        return item.best.isEmpty ? "\(item.sets)组" : "\(item.sets)组\(separator)\(item.best)"
    }
}

enum BojiPosterTemplate: String, CaseIterable, Identifiable {
    // BUILD182 #6：透明贴纸放在第一位（也是默认选中）。
    case sticker = "透明贴纸"
    case monolith = "巨幅数字"
    // BUILD181 #5：新增三套，放在最前面——粉色性感风 / 薄肌品牌主场 / 音乐专辑封面。
    case brand = "BOJI 主场"
    case sweetPink = "甜辣 PINK"
    case album = "专辑封面"
    case cover = "杂志封面"
    case receipt = "训练小票"
    case swiss = "瑞士网格"
    // BUILD179 #6：新增三套，和前五套在风格、构图、材质上都不重复。
    case polaroid = "拍立得"
    // BUILD180 #12：「训练地形」的等高线和海拔是装饰性伪数据，已删除；换成用真实组数着色的肌群热力图。
    case muscle = "肌群热力"
    case muscleInk = "墨色热力"
    case arcade = "街机通关"
    var id: String { rawValue }
    /// 只有「透明贴纸」且没选背景照片时才导出透明 PNG。
    var transparent: Bool { self == .sticker }
    /// 可以放自己照片的模板。
    var usesPhoto: Bool { self == .cover || self == .sticker || self == .polaroid || self == .sweetPink || self == .album }
    var photoButtonTitle: String {
        switch self {
        case .sticker: return "加背景照片"
        case .polaroid: return "放一张照片"
        case .album: return "放封面照片"
        default: return "选封面照片"
        }
    }
    /// BUILD181 #4：照片在海报里的取景比例（宽 / 高）。相机取景框按这个比例，拍到的就是导出后的构图。
    var photoAspect: CGFloat {
        switch self {
        case .polaroid, .album: return 1
        default: return 1080.0 / 1350.0
        }
    }
    /// 取景时把海报本身实时叠在画面上（只有「透明贴纸」：其它模板有自己的底色，叠上去会挡住画面）。
    var liveCameraOverlay: Bool { self == .sticker }
}

/// 海报本体（1080×1350 设计尺寸）。
struct BojiWorkoutPoster: View {
    let data: BojiWorkoutPosterData
    let template: BojiPosterTemplate
    var photo: UIImage? = nil
    var showNames = true

    var body: some View {
        Group {
            switch template {
            case .monolith: monolith
            case .brand: brandPoster
            case .sweetPink: sweetPink
            case .album: albumPoster
            case .cover: cover
            case .receipt: receipt
            case .swiss: swiss
            case .sticker: sticker
            case .polaroid: polaroid
            case .muscle: musclePoster(ink: false)
            case .muscleInk: musclePoster(ink: true)
            case .arcade: arcade
            }
        }
        .frame(width: 1080, height: 1350)
        .clipped()
        .environment(\.colorScheme, .light)
    }

    // MARK: 10. BOJI 主场（BUILD181 #5）：App 图标的四条色带放大成主视觉，冲出画面边缘；
    // 每条色带上写一项本场数据——顶部那条写时长、斜着那条写容量、弧形那条写组数、竖着那条写动作数，
    // 等于这一场的数据拼出了一个 B。只用品牌色：石板灰 / 雾灰 / 雾蓝 / 浅蓝，底色是微微偏蓝的白。
    private var brandPoster: some View {
        let paper = Color(red: 0.957, green: 0.965, blue: 0.980)
        let stemTone = Color(red: 0.831, green: 0.847, blue: 0.875)
        let bowlTone = Color(red: 0.706, green: 0.776, blue: 0.878)
        let ribbonTone = Color(red: 0.475, green: 0.580, blue: 0.722)
        let capTone = Color(red: 0.259, green: 0.282, blue: 0.322)
        let deep = Color(red: 0.12, green: 0.14, blue: 0.18)
        let scale: CGFloat = 1.6
        let origin = CGPoint(x: 230, y: 318)
        let at: (CGFloat, CGFloat) -> CGPoint = { CGPoint(x: origin.x + $0 * scale, y: origin.y + $1 * scale) }
        let tone: (BojiLogoGeometry.Layer) -> Color = { layer in
            switch layer {
            case .stem: return stemTone
            case .bowl: return bowlTone
            case .ribbon: return ribbonTone
            case .cap: return capTone
            }
        }
        let hasKG = data.volumeKG > 0
        let capText = data.durationMinutes.flatMap { $0 > 0 ? "\($0) MIN" : nil } ?? "BOJI CLUB"
        let ribbonText = data.volumeText + " " + data.volumeUnit
        let bowlText = (hasKG && data.sets > 0) ? "\(data.sets) SETS" : "\(data.moveCount) MOVES"
        let stemText: String = {
            if hasKG { return "\(data.moveCount) MOVES" }
            if data.prCount > 0 { return "PR ×\(data.prCount)" }
            if let km = data.km, km > 0, data.sets > 0 { return String(format: "%.1f KM", km) }
            return "BOJI"
        }()
        return ZStack(alignment: .topLeading) {
            paper
            ForEach(Array(BojiLogoGeometry.Layer.allCases.enumerated()), id: \.offset) { _, layer in
                BojiPosterLogoBand(layer: layer, scale: scale, origin: origin).fill(tone(layer))
            }
            brandBandLabel(capText, size: 68, color: .white, width: 420, angle: 26.8, at: at(350, 175))
            brandBandLabel(ribbonText, size: 100, color: .white, width: 560, angle: -30.8, at: at(300, 432))
            brandBandLabel(stemText, size: 54, color: capTone, width: 240, angle: -90, at: at(142, 330))
            brandBandLabel(bowlText, size: 66, color: deep, width: 400, angle: 0, at: at(360, 604))
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 14) {
                    BojiBrandMark(size: 46)
                    Text("BOJI CLUB").font(.system(size: 28, weight: .bold)).tracking(5).foregroundStyle(capTone)
                    Spacer()
                    Text(data.dateLine).font(.system(size: 24, weight: .medium, design: .monospaced)).foregroundStyle(capTone.opacity(0.6))
                }
                Text(data.title)
                    .font(.system(size: 78, weight: .semibold))
                    .foregroundStyle(deep)
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .padding(.top, 40)
                HStack(spacing: 12) {
                    Text(data.weekday.uppercased())
                        .font(.system(size: 22, weight: .semibold)).tracking(4)
                        .foregroundStyle(capTone.opacity(0.55))
                    if data.prCount > 0 {
                        Text("PR ×\(data.prCount)")
                            .font(.system(size: 22, weight: .heavy))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14).padding(.vertical, 5)
                            .background(ribbonTone, in: Capsule())
                    }
                }
                .padding(.top, 8)
                if showNames, !data.items.isEmpty {
                    Text(data.namesLine(4))
                        .font(.system(size: 24, weight: .regular))
                        .foregroundStyle(capTone.opacity(0.6))
                        .lineLimit(1)
                        .frame(maxWidth: 820, alignment: .leading)
                        .padding(.top, 12)
                }
                Spacer(minLength: 0)
                VStack(alignment: .leading, spacing: 2) {
                    Text("MEMBER SESSION").font(.system(size: 18, weight: .bold)).tracking(3).foregroundStyle(capTone.opacity(0.55))
                    Text(data.issue).font(.system(size: 52, weight: .heavy).width(.condensed)).foregroundStyle(deep)
                }
            }
            .padding(.horizontal, 76)
            .padding(.top, 78)
            .padding(.bottom, 64)
            .frame(width: 1080, height: 1350, alignment: .topLeading)
        }
    }

    private func brandBandLabel(_ text: String, size: CGFloat, color: Color, width: CGFloat, angle: Double, at point: CGPoint) -> some View {
        Text(text)
            .font(.system(size: size, weight: .black).width(.condensed))
            .tracking(1)
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .frame(width: width)
            .rotationEffect(.degrees(angle))
            .position(point)
    }

    // MARK: 11. 甜辣 PINK（BUILD181 #5）：美妆 / 内衣广告的语气——莓红到裸粉的缎面、唇釉镜面光泽的斜体衬线大标题、
    // 口红吻痕、蕾丝花边；数据排成香水标签（BOJI N°012 · EAU DE SWEAT）。只靠配色和字体营造性感，不放任何身体画面。
    private var sweetPink: some View {
        let berry = Color(red: 0.55, green: 0.05, blue: 0.25)
        let rose = Color(red: 0.93, green: 0.44, blue: 0.59)
        let nude = Color(red: 0.98, green: 0.83, blue: 0.83)
        let lipstick = Color(red: 0.77, green: 0.06, blue: 0.28)
        let cream = Color(red: 1.0, green: 0.957, blue: 0.968)
        let thread = Color(red: 0.84, green: 0.38, blue: 0.53)
        let headline = pinkHeadline
        let gloss = LinearGradient(stops: [
            .init(color: .white, location: 0),
            .init(color: Color(red: 1.0, green: 0.67, blue: 0.80), location: 0.32),
            .init(color: Color(red: 0.84, green: 0.16, blue: 0.43), location: 0.55),
            .init(color: Color(red: 1.0, green: 0.84, blue: 0.90), location: 0.63),
            .init(color: Color(red: 0.59, green: 0.04, blue: 0.27), location: 1)
        ], startPoint: .top, endPoint: .bottom)
        let italic: (CGFloat, Font.Weight) -> Font = { .system(size: $0, weight: $1, design: .serif).italic() }
        let minutes = data.durationMinutes.flatMap { $0 > 0 ? "\($0) MIN" : nil }
        // v13 #13：主数字已展示 SETS 时不重复写 SETS，纯有氧不写 0 SETS。
        let setsPart: String? = (data.volumeKG > 0 && data.sets > 0) ? "\(data.sets) SETS" : nil
        let kmPart: String? = (data.sets == 0 && (data.km ?? 0) > 0 && data.volumeUnit != "KM") ? String(format: "%.1f KM", data.km ?? 0) : nil
        let stats = [setsPart, minutes, kmPart, "\(data.moveCount) MOVES"].compactMap { $0 }.joined(separator: "  ")
        // 两行标题共用一个字号（按较长的一行算，第二行有缩进），不再各自 minimumScaleFactor 缩成两种大小。
        let longest = CGFloat(max(headline.0.count, headline.1.count + 1))
        let titleSize = min(210, 900 / max(1, longest) * 1.5)
        return ZStack(alignment: .topLeading) {
            if let photo {
                Image(uiImage: photo).resizable().scaledToFill().frame(width: 1080, height: 1350).clipped()
                rose.blendMode(.softLight)
                LinearGradient(colors: [berry.opacity(0.82), rose.opacity(0.18), rose.opacity(0.35), berry.opacity(0.55)], startPoint: .top, endPoint: .bottom)
            } else {
                LinearGradient(colors: [berry, rose, nude], startPoint: UnitPoint(x: 0.1, y: 0), endPoint: UnitPoint(x: 0.75, y: 1))
                    .frame(width: 1080, height: 1350)
                // 缎面上的两道柔光。
                // BUILD182 #6：原来两个椭圆（最宽 1600）直接放在 topLeading 的 ZStack 里，把整个 ZStack 撑到 1600 宽，
                // 外层裁回 1080 时居中裁切，所有内容整体左移 260pt、右边露出一条粉底。现在先装进固定 1080×1350 的画布再裁掉溢出。
                ZStack {
                    Ellipse().fill(Color.white.opacity(0.34)).frame(width: 1500, height: 260)
                        .rotationEffect(.degrees(-18)).offset(x: -50, y: -165).blur(radius: 70)
                    Ellipse().fill(Color.white.opacity(0.22)).frame(width: 1600, height: 150)
                        .rotationEffect(.degrees(-18)).offset(x: 60, y: 240).blur(radius: 60)
                }
                .frame(width: 1080, height: 1350)
                .clipped()
            }
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text("BOJI CLUB").font(.system(size: 26, weight: .bold)).tracking(6)
                    Spacer()
                    Text(data.dateLine).font(.system(size: 24, weight: .medium, design: .serif))
                }
                .foregroundStyle(cream.opacity(0.92))
                // BUILD182 #6：两行同一个字号、固定行高（不再用负间距叠压），斜体右侧笔画留出余量不被裁。
                VStack(alignment: .leading, spacing: 0) {
                    Text(headline.0)
                        .font(italic(titleSize, .black)).tracking(-4)
                        .foregroundStyle(gloss)
                        .lineLimit(1).fixedSize()
                        .padding(.trailing, titleSize * 0.12)
                        .shadow(color: Color(red: 0.43, green: 0.0, blue: 0.18).opacity(0.45), radius: 18, x: 6, y: 16)
                        .frame(height: titleSize * 0.86, alignment: .bottom)
                    Text(headline.1)
                        .font(italic(titleSize, .black)).tracking(-4)
                        .foregroundStyle(gloss)
                        .lineLimit(1).fixedSize()
                        .padding(.trailing, titleSize * 0.12)
                        .shadow(color: Color(red: 0.43, green: 0.0, blue: 0.18).opacity(0.45), radius: 18, x: 6, y: 16)
                        .frame(height: titleSize * 0.86, alignment: .bottom)
                        .padding(.leading, titleSize * 0.8)
                }
                .frame(width: 920, height: 440, alignment: .topLeading)
                .padding(.top, 60)
                HStack(alignment: .firstTextBaseline) {
                    Text("sweet & spicy").font(italic(42, .regular))
                    Spacer()
                    if data.prCount > 0 {
                        Text("PR ×\(data.prCount) ♡").font(italic(32, .semibold))
                    }
                }
                .foregroundStyle(cream)
                .padding(.top, 34)
                if showNames, !data.items.isEmpty {
                    Text(data.namesLine(4))
                        .font(italic(26, .regular))
                        .foregroundStyle(cream.opacity(0.82))
                        .lineLimit(1)
                        .padding(.top, 8)
                }
                Spacer(minLength: 0)
                // 香水标签
                VStack(spacing: 8) {
                    Text("BOJI  N°" + String(format: "%03d", max(1, data.sessionNumber)))
                        .font(.system(size: 26, weight: .regular, design: .serif)).tracking(4)
                    Text(data.volumeText)
                        .font(italic(104, .bold))
                        .lineLimit(1).minimumScaleFactor(0.5)
                    Text(data.volumeKG > 0 ? "KILOGRAMS LIFTED" : (data.sets > 0 ? "SETS COMPLETED" : ((data.km ?? 0) > 0 ? "KILOMETERS RUN" : "MINUTES ACTIVE")))
                        .font(.system(size: 20, weight: .regular, design: .serif)).tracking(5)
                    Rectangle().fill(cream.opacity(0.6)).frame(width: 120, height: 1).padding(.vertical, 6)
                    Text(stats)
                        .font(.system(size: 25, weight: .regular, design: .serif)).tracking(1.5)
                        .lineLimit(1).minimumScaleFactor(0.6)
                    Text("EAU DE SWEAT")
                        .font(italic(22, .regular)).tracking(3)
                        .opacity(0.85)
                }
                .foregroundStyle(.white)
                .padding(.vertical, 26)
                .padding(.horizontal, 30)
                .frame(width: 600)
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.white, lineWidth: 3))
                .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Color.white.opacity(0.6), lineWidth: 1).padding(12))
                .overlay(alignment: .bottomTrailing) {
                    BojiKissMark()
                        .fill(lipstick.opacity(0.92))
                        .overlay { BojiKissCreases().stroke(Color.white.opacity(0.16), lineWidth: 2).clipShape(BojiKissMark()) }
                        .frame(width: 190, height: 118)
                        .rotationEffect(.degrees(-12))
                        // BUILD182 #6：原来 (120, 86) 压到下面的蕾丝和落款上，收回到标签框右下角内侧。
                        .offset(x: 70, y: 40)
                        .shadow(color: berry.opacity(0.25), radius: 6, y: 3)
                }
                .frame(maxWidth: .infinity)
                .padding(.bottom, 150)
            }
            .padding(.horizontal, 80)
            .padding(.top, 84)
            .frame(width: 1080, height: 1350, alignment: .topLeading)
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                BojiLaceTrim(cream: cream, thread: thread)
                    .frame(width: 1080, height: 150)
                    .overlay(alignment: .bottom) {
                        Text("xoxo, " + (data.nickname ?? "BOJI") + "  " + data.issue)
                            .font(italic(24, .regular))
                            .foregroundStyle(thread)
                            .lineLimit(1)
                            .padding(.bottom, 34)
                    }
            }
            .frame(width: 1080, height: 1350)
        }
    }

    /// 标题按本场练得最多的部位来：练了臀 / 腿就是 BOOTY DAY。
    private var pinkHeadline: (String, String) {
        let worked = B180HeatMuscle.normalize(data.muscleSets)
        if (worked[.glutes] ?? 0) > 0 { return ("BOOTY", "DAY") }
        switch B180HeatMuscle.ranked(data.muscleSets).first?.muscle {
        case .thighs?, .calves?: return ("BOOTY", "DAY")
        case .core?: return ("CORE", "GLOW")
        case .back?: return ("OPEN", "BACK")
        case .shoulders?, .arms?: return ("SCULPT", "DAY")
        case .chest?: return ("LIFT", "DAY")
        case .glutes?: return ("BOOTY", "DAY")
        case nil: return ("PINK", "HOUR")
        }
    }

    // MARK: 12. 专辑封面（BUILD181 #5）：一张方形唱片封套，黑胶从封套里抽出一半，唱片标签是 Boji logo（和首页唱机呼应）。
    // 专辑名是本场训练，歌手是你；背面曲目表就是动作；有「本场原声带」时（记组时 Apple Music 在放的歌）印成 B 面。
    private var albumPoster: some View {
        let bg = Color(red: 0.086, green: 0.082, blue: 0.078)
        let palette = BojiAlbumPalette.pick(data.sessionNumber)
        let mono: (CGFloat) -> Font = { .system(size: $0, weight: .regular, design: .monospaced) }
        let songs = Array(data.soundtrack.prefix(2))
        let trackLimit = songs.isEmpty ? 5 : 3
        let tracks = Array(data.items.prefix(trackLimit))
        let hidden = max(0, data.items.count - tracks.count)
        let year = ClubDates.label(data.date, format: "yyyy")
        let catalog = String(format: "BJC-%03d", max(1, data.sessionNumber))
        let artist = (data.nickname ?? "BOJI MEMBER").uppercased()
        return ZStack(alignment: .topLeading) {
            bg
            BojiVinylDisc(rim: palette.field)
                .frame(width: 690, height: 690)
                .position(x: 795, y: 465)
            // 封套
            ZStack(alignment: .bottomLeading) {
                if let photo {
                    Image(uiImage: photo).resizable().scaledToFill().frame(width: 730, height: 730).clipped()
                    LinearGradient(colors: [.clear, .clear, .black.opacity(0.65)], startPoint: .top, endPoint: .bottom)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(data.title).font(.system(size: 78, weight: .heavy)).lineLimit(2).minimumScaleFactor(0.5)
                        Text(artist).font(.system(size: 30, weight: .bold).width(.condensed)).tracking(3).opacity(0.85)
                    }
                    .foregroundStyle(.white)
                    .frame(width: 470, alignment: .leading)
                    .padding(.leading, 44).padding(.bottom, 40)
                } else {
                    palette.field
                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            Spacer()
                            BojiBrandMark(size: 54, style: palette.dark ? .onDark : .monochrome)
                        }
                        Text(data.title)
                            .font(.system(size: 210, weight: .heavy))
                            .foregroundStyle(palette.ink)
                            .lineLimit(3).minimumScaleFactor(0.3)
                            .frame(width: 640, height: 440, alignment: .topLeading)
                        Spacer(minLength: 0)
                        Text(artist)
                            .font(.system(size: 46, weight: .heavy).width(.condensed))
                            .foregroundStyle(palette.ink)
                            .lineLimit(1).minimumScaleFactor(0.5)
                            .frame(width: 430, alignment: .leading)
                    }
                    .padding(.horizontal, 44)
                    .padding(.top, 36)
                    .padding(.bottom, 40)
                    .frame(width: 730, height: 730, alignment: .topLeading)
                }
            }
            .frame(width: 730, height: 730)
            .overlay(alignment: .bottomTrailing) {
                // 「高强度」标签只在这一场真的练得多时才贴（原来每一场都贴）。
                if data.sets >= 16 || data.volumeKG >= 5000 {
                VStack(spacing: 2) {
                    Text("HEAVY").font(.system(size: 34, weight: .black))
                    Text("CONTENT").font(.system(size: 19, weight: .black)).tracking(1)
                    Rectangle().fill(Color.black).frame(height: 2).padding(.vertical, 3)
                    Text("高强度").font(.system(size: 18, weight: .bold))
                }
                .foregroundStyle(.black)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(Color.white)
                .overlay(Rectangle().strokeBorder(Color.black, lineWidth: 4).padding(4))
                .padding(26)
                }
            }
            .overlay(Rectangle().strokeBorder(Color.white.opacity(0.08), lineWidth: 2))
            .shadow(color: .black.opacity(0.55), radius: 34, x: 14, y: 18)
            .position(x: 70 + 365, y: 100 + 365)
            // 背面：曲目表
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text("SIDE A").font(.system(size: 24, weight: .black)).tracking(3).foregroundStyle(palette.accent)
                    Text("训练曲目").font(.system(size: 22, weight: .medium)).foregroundStyle(.white.opacity(0.45)).padding(.leading, 10)
                    Spacer()
                    Text(data.durationMinutes.map { "\($0):00" } ?? "--:--").font(mono(24)).foregroundStyle(.white.opacity(0.7))
                }
                if showNames {
                    ForEach(Array(tracks.enumerated()), id: \.element.id) { index, item in
                        HStack(alignment: .firstTextBaseline, spacing: 22) {
                            Text(String(format: "%02d", index + 1)).font(mono(26)).foregroundStyle(.white.opacity(0.4))
                            Text(item.name).font(.system(size: 32, weight: .medium)).foregroundStyle(.white.opacity(0.92)).lineLimit(1)
                            Spacer(minLength: 16)
                            Text(data.itemDetailText(item)).font(mono(24)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                        }
                        .padding(.top, 16)
                    }
                    if hidden > 0 {
                        Text("+ \(hidden) HIDDEN TRACKS").font(mono(20)).foregroundStyle(.white.opacity(0.4)).padding(.top, 12)
                    }
                } else {
                    Text(["\(data.items.count) TRACKS", data.sets > 0 ? "\(data.sets) SETS" : nil, data.volumeKG > 0 ? "\(data.volumeText) KG" : nil].compactMap { $0 }.joined(separator: "  "))
                        .font(mono(28)).foregroundStyle(.white.opacity(0.85)).padding(.top, 18)
                }
                if !songs.isEmpty {
                    HStack(alignment: .firstTextBaseline) {
                        Text("SIDE B").font(.system(size: 24, weight: .black)).tracking(3).foregroundStyle(palette.accent)
                        Text("本场原声带").font(.system(size: 22, weight: .medium)).foregroundStyle(.white.opacity(0.45)).padding(.leading, 10)
                    }
                    .padding(.top, 26)
                    ForEach(Array(songs.enumerated()), id: \.offset) { _, song in
                        HStack(spacing: 18) {
                            Text("♪").font(.system(size: 26)).foregroundStyle(palette.accent)
                            Text(song).font(.system(size: 28, weight: .regular)).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
                        }
                        .padding(.top, 12)
                    }
                }
                Spacer(minLength: 0)
                Rectangle().fill(Color.white.opacity(0.16)).frame(height: 2)
                HStack(alignment: .center) {
                    Text("℗ \(year) BOJI CLUB RECORDS   \(catalog)").font(.system(size: 20, weight: .medium)).foregroundStyle(.white.opacity(0.5))
                    Spacer()
                    barcode.frame(width: 190, height: 44).colorInvert().opacity(0.7)
                }
                .padding(.top, 22)
            }
            .padding(.horizontal, 70)
            .padding(.top, 890)
            .padding(.bottom, 56)
            .frame(width: 1080, height: 1350, alignment: .topLeading)
        }
    }

    // MARK: 1. 巨幅数字：黑底，一个数字占满画面，荧光黄只用在一处。
    private var monolith: some View {
        let lime = Color(red: 0.84, green: 1.0, blue: 0.23)
        return ZStack(alignment: .topLeading) {
            Color(red: 0.04, green: 0.04, blue: 0.05)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("BOJI CLUB").font(.system(size: 30, weight: .black)).tracking(6)
                        Text("TRAINING LOG  " + data.issue).font(.system(size: 22, weight: .medium, design: .monospaced)).opacity(0.55)
                    }
                    Spacer()
                    Text(data.dateLine).font(.system(size: 26, weight: .semibold, design: .monospaced)).opacity(0.7)
                }
                .foregroundStyle(.white)
                Spacer()
                Text(data.title)
                    .font(.system(size: 58, weight: .heavy))
                    .foregroundStyle(lime)
                    .padding(.bottom, 4)
                Text(data.volumeText)
                    .font(.system(size: 300, weight: .black).width(.compressed))
                    .foregroundStyle(.white)
                    .minimumScaleFactor(0.4)
                    .lineLimit(1)
                    .padding(.leading, -8)
                HStack(alignment: .firstTextBaseline) {
                    Text(data.volumeUnit + (data.volumeKG > 0 ? "  TOTAL VOLUME" : (data.sets > 0 ? "  COMPLETED" : "  CARDIO")))
                        .font(.system(size: 28, weight: .bold)).tracking(4)
                        .foregroundStyle(.white.opacity(0.55))
                    Spacer()
                    if data.prCount > 0 {
                        Text("PR ×\(data.prCount)")
                            .font(.system(size: 30, weight: .black))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 18).padding(.vertical, 8)
                            .background(lime, in: Capsule())
                    }
                }
                Rectangle().fill(.white.opacity(0.18)).frame(height: 2).padding(.vertical, 40)
                HStack(alignment: .top, spacing: 0) {
                    monoStat("TIME", data.durationMinutes.flatMap { $0 > 0 ? "\($0)" : nil } ?? "—", "min")
                    if data.sets > 0 { monoStat("SETS", "\(data.sets)", "") }
                    monoStat("MOVES", "\(data.moveCount)", "")
                    if let km = data.km, km > 0 { monoStat("CARDIO", String(format: "%.1f", km), "km") }
                }
                if showNames {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(data.items.prefix(4)) { item in
                            HStack {
                                Text(item.name).font(.system(size: 28, weight: .semibold)).lineLimit(1)
                                Spacer()
                                Text(data.itemDetailText(item)).font(.system(size: 26, weight: .medium, design: .monospaced))
                            }
                            .foregroundStyle(.white.opacity(0.78))
                        }
                        if data.items.count > 4 {
                            Text("+ 还有 \(data.items.count - 4) 项")
                                .font(.system(size: 22, weight: .medium))
                                .foregroundStyle(.white.opacity(0.45))
                        }
                    }
                    .padding(.top, 36)
                }
            }
            .padding(80)
        }
    }

    private func monoStat(_ label: String, _ value: String, _ unit: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.system(size: 20, weight: .bold)).tracking(3).foregroundStyle(.white.opacity(0.45))
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(value).font(.system(size: 64, weight: .heavy).width(.condensed)).foregroundStyle(.white)
                Text(unit).font(.system(size: 22, weight: .semibold)).foregroundStyle(.white.opacity(0.5))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: 2. 杂志封面：满版照片 + 超大刊头 + 封面标题式数据。
    private var cover: some View {
        ZStack {
            if let photo {
                Image(uiImage: photo).resizable().scaledToFill().frame(width: 1080, height: 1350).clipped()
            } else {
                LinearGradient(colors: [Color(red: 0.12, green: 0.13, blue: 0.16), Color(red: 0.32, green: 0.20, blue: 0.16)], startPoint: .top, endPoint: .bottom)
                Text("练").font(.system(size: 900, weight: .black)).foregroundStyle(.white.opacity(0.05)).offset(x: 160, y: 120)
            }
            LinearGradient(colors: [.black.opacity(0.45), .clear, .clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .lastTextBaseline) {
                    Text("BOJI").font(.system(size: 250, weight: .black).width(.compressed)).tracking(-6)
                    Spacer()
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(data.issue).font(.system(size: 30, weight: .heavy))
                        Text(data.dateLine).font(.system(size: 22, weight: .semibold, design: .monospaced))
                        Text("TRAINING ISSUE").font(.system(size: 18, weight: .bold)).tracking(3)
                    }
                    .padding(.bottom, 40)
                }
                .foregroundStyle(.white)
                Spacer()
                VStack(alignment: .leading, spacing: 18) {
                    Text(data.title)
                        .font(.system(size: 40, weight: .heavy))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 16).padding(.vertical, 6)
                        .background(Color(red: 1, green: 0.85, blue: 0.2))
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(data.volumeText).font(.system(size: 170, weight: .black).width(.compressed))
                        Text(data.volumeUnit).font(.system(size: 48, weight: .heavy))
                    }
                    .foregroundStyle(.white)
                    if showNames {
                        // v13 #13：杂志封面每个动作显示真实组数与最佳组，超过 3 个动作时明确标出「+ 等 N 个动作」，不再让底部总组数显得对不上。
                        ForEach(data.items.prefix(3)) { item in
                            Text("— " + item.name + "  " + data.itemDetailText(item))
                                .font(.system(size: 34, weight: .bold))
                                .foregroundStyle(.white.opacity(0.92))
                                .lineLimit(1)
                                .minimumScaleFactor(0.76)
                        }
                        if data.items.count > 3 {
                            Text("+ 还有 \(data.items.count - 3) 项")
                                .font(.system(size: 28, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.72))
                        }
                    }
                    HStack(spacing: 26) {
                        if let mins = data.durationMinutes, mins > 0 {
                            Text("\(mins) 分钟").font(.system(size: 28, weight: .semibold))
                        }
                        if data.sets > 0 && data.volumeUnit != "SETS" {
                            Text("\(data.sets) 组").font(.system(size: 28, weight: .semibold))
                        } else if let km = data.km, km > 0, data.volumeUnit != "KM" {
                            Text(String(format: "%.2f km", km)).font(.system(size: 28, weight: .semibold))
                        }
                        if data.prCount > 0 { Text("刷新 \(data.prCount) 项纪录").font(.system(size: 28, weight: .semibold)) }
                        Spacer()
                        barcode.frame(width: 190, height: 70).colorInvert()
                    }
                    .foregroundStyle(.white.opacity(0.85))
                }
            }
            .padding(70)
        }
    }

    // MARK: 3. 训练小票：热敏纸 + 等宽字 + 锯齿边。
    private var receipt: some View {
        let ink = Color(red: 0.13, green: 0.13, blue: 0.14)
        return ZStack {
            Color(red: 0.89, green: 0.33, blue: 0.24)
            VStack(spacing: 0) {
                VStack(spacing: 18) {
                    Text("BOJI CLUB").font(.system(size: 54, weight: .black, design: .monospaced))
                    Text("薄肌俱乐部  训练收据").font(.system(size: 26, weight: .medium, design: .monospaced))
                    Text("\(data.dateLine)  \(data.weekday)  \(data.issue)").font(.system(size: 22, design: .monospaced)).opacity(0.7)
                    dashed
                    VStack(spacing: 12) {
                        ForEach(data.items.prefix(showNames ? 7 : 0)) { item in
                            HStack {
                                Text(item.name).lineLimit(1)
                                Spacer(minLength: 12)
                                Text(data.itemDetailText(item, separator: "  "))
                            }
                            .font(.system(size: 28, weight: .medium, design: .monospaced))
                        }
                        if showNames && data.items.count > 7 {
                            Text("+ 还有 \(data.items.count - 7) 项")
                                .font(.system(size: 22, weight: .medium, design: .monospaced))
                                .opacity(0.65)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                        if !showNames {
                            Text("\(data.moveCount) 个动作" + (data.strengthItems.isEmpty || data.cardioItems.isEmpty ? "" : "  有氧 \(data.cardioItems.count) 项")).font(.system(size: 28, weight: .medium, design: .monospaced))
                        }
                    }
                    dashed
                    if data.sets > 0 { receiptLine("组数", "\(data.sets)") }
                    receiptLine("时长", data.durationMinutes.flatMap { $0 > 0 ? "\($0) MIN" : nil } ?? "—")
                    if let km = data.km, km > 0 { receiptLine("有氧", String(format: "%.2f KM", km)) }
                    if data.prCount > 0 { receiptLine("新纪录", "\(data.prCount) 项") }
                    dashed
                    HStack(alignment: .firstTextBaseline) {
                        Text("TOTAL").font(.system(size: 40, weight: .black, design: .monospaced))
                        Spacer()
                        Text(data.volumeText + " " + data.volumeUnit).font(.system(size: 56, weight: .black, design: .monospaced))
                    }
                    dashed
                    Text("* 汗水不找零  THANK YOU FOR LIFTING *").font(.system(size: 22, weight: .semibold, design: .monospaced))
                    barcode.frame(height: 90).padding(.horizontal, 60)
                    if let nickname = data.nickname, showNames { Text("会员  " + nickname).font(.system(size: 22, design: .monospaced)).opacity(0.7) }
                }
                .foregroundStyle(ink)
                .padding(.horizontal, 60).padding(.vertical, 56)
                .background(Color(red: 0.98, green: 0.97, blue: 0.94))
                ZigzagEdge().fill(Color(red: 0.98, green: 0.97, blue: 0.94)).frame(height: 26)
            }
            .frame(width: 820)
            .rotationEffect(.degrees(-2.5))
            .shadow(color: .black.opacity(0.3), radius: 30, y: 20)
        }
    }

    private func receiptLine(_ k: String, _ v: String) -> some View {
        HStack { Text(k); Spacer(); Text(v) }.font(.system(size: 30, weight: .semibold, design: .monospaced))
    }
    private var dashed: some View {
        Line().stroke(style: StrokeStyle(lineWidth: 2, dash: [8, 8])).frame(height: 2).opacity(0.5)
    }

    // MARK: 4. 瑞士网格：米白 + 红色色块 + 粗黑无衬线，信息按网格对齐。
    private var swiss: some View {
        let red = Color(red: 0.90, green: 0.20, blue: 0.15)
        let ink = Color(red: 0.07, green: 0.07, blue: 0.08)
        return ZStack(alignment: .topLeading) {
            Color(red: 0.95, green: 0.94, blue: 0.90)
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(data.dateLine).font(.system(size: 30, weight: .bold))
                        Spacer()
                        Text(data.title).font(.system(size: 76, weight: .black)).lineLimit(2).minimumScaleFactor(0.6)
                    }
                    .foregroundStyle(ink)
                    .padding(50)
                    .frame(width: 600, height: 520, alignment: .topLeading)
                    VStack(alignment: .leading) {
                        Text(data.issue).font(.system(size: 34, weight: .black))
                        Spacer()
                        Text("BOJI\nCLUB").font(.system(size: 80, weight: .black)).lineSpacing(-10)
                    }
                    .foregroundStyle(.white)
                    .padding(44)
                    .frame(width: 480, height: 520, alignment: .topLeading)
                    .background(red)
                }
                Rectangle().fill(ink).frame(height: 6)
                HStack(spacing: 0) {
                    swissCell(
                        data.volumeKG > 0 ? "总容量" : (data.sets > 0 ? "完成组数" : ((data.km ?? 0) > 0 ? "有氧里程" : "训练时长")),
                        data.volumeText,
                        data.volumeUnit.lowercased(),
                        big: true
                    ).frame(width: 600)
                    Rectangle().fill(ink).frame(width: 6)
                    VStack(spacing: 0) {
                        swissCell("时长", data.durationMinutes.flatMap { $0 > 0 ? "\($0)" : nil } ?? "—", "min", big: false)
                        Rectangle().fill(ink).frame(height: 6)
                        if data.volumeKG > 0 && data.sets > 0 {
                            swissCell("组数", "\(data.sets)", "sets", big: false)
                        } else {
                            swissCell("动作", "\(data.moveCount)", "moves", big: false)
                        }
                    }
                }
                .frame(height: 420)
                Rectangle().fill(ink).frame(height: 6)
                VStack(alignment: .leading, spacing: 14) {
                    if showNames {
                        ForEach(Array(data.items.prefix(4).enumerated()), id: \.element.id) { index, item in
                            HStack(alignment: .firstTextBaseline) {
                                Text(String(format: "%02d", index + 1)).font(.system(size: 26, weight: .black)).foregroundStyle(red)
                                Text(item.name).font(.system(size: 32, weight: .bold)).lineLimit(1)
                                Spacer()
                                Text(data.itemDetailText(item)).font(.system(size: 28, weight: .semibold).monospacedDigit())
                            }
                        }
                        if data.items.count > 4 {
                            Text("+ 还有 \(data.items.count - 4) 项").font(.system(size: 24, weight: .semibold)).opacity(0.55)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .foregroundStyle(ink)
                .padding(.horizontal, 50).padding(.top, 34)
            }
        }
    }

    private func swissCell(_ label: String, _ value: String, _ unit: String, big: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(.system(size: 28, weight: .bold))
            Spacer()
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(value).font(.system(size: big ? 170 : 96, weight: .black).width(.condensed)).lineLimit(1).minimumScaleFactor(0.5)
                Text(unit).font(.system(size: 30, weight: .bold))
            }
        }
        .foregroundStyle(Color(red: 0.07, green: 0.07, blue: 0.08))
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: 5. 透明贴纸：只留数字，叠在自己的照片上发。
    // BUILD179 #6：原来找不到在哪里放照片。现在工作台里可以直接「加背景照片」：
    // 选了照片 → 数字直接压在照片上导出；不选 → 仍导出透明 PNG，拿去别的 App 里叠。
    private var sticker: some View {
        ZStack {
            if let photo {
                Image(uiImage: photo).resizable().scaledToFill().frame(width: 1080, height: 1350).clipped()
                LinearGradient(colors: [.clear, .clear, .black.opacity(0.55)], startPoint: .top, endPoint: .bottom)
            }
            stickerNumbers
        }
    }

    private var stickerNumbers: some View {
        VStack(alignment: .leading, spacing: 10) {
            Spacer()
            Text(data.title).font(.system(size: 54, weight: .heavy))
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(data.volumeText).font(.system(size: 220, weight: .black).width(.compressed))
                Text(data.volumeUnit).font(.system(size: 56, weight: .heavy))
            }
            HStack(spacing: 40) {
                if let mins = data.durationMinutes, mins > 0, data.volumeUnit != "MIN" { Text("\(mins) MIN") }
                if data.volumeKG > 0 && data.sets > 0 {
                    Text("\(data.sets) SETS")
                } else {
                    Text("\(data.moveCount) MOVES")
                }
                if data.prCount > 0 { Text("PR ×\(data.prCount)") }
            }
            .font(.system(size: 44, weight: .heavy).width(.condensed))
            Text("BOJI CLUB  " + data.dateLine).font(.system(size: 26, weight: .bold)).tracking(4).opacity(0.85)
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.45), radius: 14, y: 4)
        .padding(80)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
    }

    // MARK: 6. 拍立得：一张贴在桌上的相纸，手写字幕 + 胶片日期戳。
    private var polaroid: some View {
        let paper = Color(red: 0.985, green: 0.98, blue: 0.965)
        let marker = Color(red: 0.16, green: 0.16, blue: 0.20)
        let stamp = Color(red: 1.0, green: 0.52, blue: 0.16)
        let hand: (CGFloat) -> Font = { .custom("ZCOOLKuaiLe-Regular", size: $0) }
        let year = ClubDates.label(data.date, format: "yy")
        let md = ClubDates.label(data.date, format: "MM dd")
        return ZStack {
            LinearGradient(colors: [Color(red: 0.80, green: 0.76, blue: 0.70), Color(red: 0.66, green: 0.61, blue: 0.55)], startPoint: .topLeading, endPoint: .bottomTrailing)
            // 桌面上散落的另一张相纸边角，制造景深。
            RoundedRectangle(cornerRadius: 6).fill(paper.opacity(0.55))
                .frame(width: 700, height: 820).rotationEffect(.degrees(9)).offset(x: 260, y: 300)
                .shadow(color: .black.opacity(0.15), radius: 20, y: 10)
            VStack(spacing: 0) {
                ZStack(alignment: .bottomTrailing) {
                    Group {
                        if let photo {
                            Image(uiImage: photo).resizable().scaledToFill()
                        } else {
                            ZStack {
                                LinearGradient(colors: [Color(red: 0.99, green: 0.62, blue: 0.36), Color(red: 0.90, green: 0.30, blue: 0.42), Color(red: 0.36, green: 0.20, blue: 0.48)], startPoint: .top, endPoint: .bottom)
                                Circle().fill(Color(red: 1, green: 0.88, blue: 0.62)).frame(width: 300).offset(y: 120).blur(radius: 2)
                                Rectangle().fill(Color(red: 0.20, green: 0.12, blue: 0.28)).frame(height: 220).offset(y: 290)
                                VStack(spacing: 0) {
                                    Text(data.volumeText).font(.system(size: 190, weight: .black).width(.compressed))
                                    Text(data.volumeUnit).font(.system(size: 40, weight: .heavy)).tracking(8)
                                }
                                .foregroundStyle(.white).shadow(color: .black.opacity(0.25), radius: 10, y: 6).offset(y: -60)
                            }
                        }
                    }
                    .frame(width: 780, height: 780).clipped()
                    // 胶片相机的橙色日期戳
                    Text("'\(year)  \(md)")
                        .font(.system(size: 40, weight: .semibold, design: .monospaced))
                        .foregroundStyle(stamp)
                        .shadow(color: stamp.opacity(0.8), radius: 6)
                        .padding(26)
                }
                VStack(alignment: .leading, spacing: 14) {
                    Text(data.title).font(hand(64)).foregroundStyle(marker).lineLimit(1).minimumScaleFactor(0.6)
                    let polaroidParts: [String] = [
                        data.durationMinutes.flatMap { $0 > 0 ? "\($0) 分钟" : nil },
                        data.sets > 0 ? "\(data.sets) 组" : nil,
                        data.volumeKG > 0 ? "\(data.volumeText) kg" : nil,
                        (data.sets == 0 && (data.km ?? 0) > 0) ? String(format: "%.2f km", data.km ?? 0) : nil,
                        data.prCount > 0 ? "破纪录 \(data.prCount)" : nil
                    ].compactMap { $0 }
                    Text(polaroidParts.joined(separator: "  "))
                        .font(hand(36)).foregroundStyle(marker.opacity(0.75)).lineLimit(1).minimumScaleFactor(0.6)
                    if showNames {
                        Text(data.namesLine(3, separator: " / "))
                            .font(hand(30)).foregroundStyle(marker.opacity(0.55)).lineLimit(1)
                    }
                }
                .frame(width: 780, alignment: .leading)
                .padding(.top, 34)
                Spacer(minLength: 0)
            }
            .padding(.top, 40)
            .frame(width: 860, height: 1080)
            .background(paper)
            .overlay(alignment: .top) {
                // 两条和纸胶带
                HStack {
                    Rectangle().fill(Color(red: 0.96, green: 0.90, blue: 0.70).opacity(0.8)).frame(width: 200, height: 58).rotationEffect(.degrees(-24))
                    Spacer()
                    Rectangle().fill(Color(red: 0.78, green: 0.88, blue: 0.86).opacity(0.8)).frame(width: 200, height: 58).rotationEffect(.degrees(22))
                }
                .padding(.horizontal, -40).offset(y: -18)
            }
            .rotationEffect(.degrees(-3.5))
            .shadow(color: .black.opacity(0.28), radius: 34, x: 0, y: 24)
            Text("BOJI CLUB  " + data.issue)
                .font(.system(size: 22, weight: .bold)).tracking(6).foregroundStyle(.white.opacity(0.8))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing).padding(56)
        }
    }

    // MARK: 7. 肌群热力（BUILD180 #12）：人体正 / 背面按本场真实有效组数着色，大量留白 + 细字。
    // 米白底（ink = false）与墨色底（ink = true）两套；全部数据来自本场记录，没有任何装饰性伪数据。
    private func musclePoster(ink: Bool) -> some View {
        let paper = ink ? Color(red: 0.07, green: 0.07, blue: 0.08) : Color(red: 0.965, green: 0.948, blue: 0.918)
        let inkColor = ink ? Color(red: 0.95, green: 0.93, blue: 0.89) : Color(red: 0.12, green: 0.11, blue: 0.10)
        let heat = ink ? Color(red: 1.0, green: 0.60, blue: 0.34) : Color(red: 0.78, green: 0.35, blue: 0.22)
        let ranked = B180HeatMuscle.ranked(data.muscleSets)
        let peak = max(1, ranked.first?.sets ?? 0)
        return ZStack(alignment: .topLeading) {
            paper
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text("BOJI CLUB").font(.system(size: 24, weight: .semibold)).tracking(8)
                    Spacer()
                    Text(data.dateLine + "  " + data.issue)
                        .font(.system(size: 22, weight: .regular, design: .monospaced))
                        .opacity(0.55)
                }
                Rectangle().fill(inkColor.opacity(0.18)).frame(height: 1.5).padding(.top, 26)
                Text("MUSCLE MAP")
                    .font(.system(size: 20, weight: .medium)).tracking(10)
                    .opacity(0.45)
                    .padding(.top, 40)
                Text(data.title)
                    .font(.system(size: 64, weight: .semibold))
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .padding(.top, 8)
                HStack(alignment: .center, spacing: 40) {
                    B180MuscleHeatMap(sets: data.muscleSets, tint: heat, showsBack: true, animated: false)
                        .environment(\.colorScheme, ink ? .dark : .light)
                        .frame(width: 600, height: 640)
                    VStack(alignment: .leading, spacing: 26) {
                        if ranked.isEmpty {
                            Text("本场以有氧为主")
                                .font(.system(size: 30, weight: .medium))
                                .opacity(0.6)
                        } else {
                            ForEach(Array(ranked.prefix(5))) { entry in
                                VStack(alignment: .leading, spacing: 10) {
                                    HStack(alignment: .firstTextBaseline) {
                                        Text(entry.muscle.rawValue).font(.system(size: 30, weight: .medium))
                                        Spacer(minLength: 8)
                                        Text("\(entry.sets)").font(.system(size: 34, weight: .semibold, design: .monospaced))
                                        Text("组").font(.system(size: 20, weight: .regular)).opacity(0.5)
                                    }
                                    GeometryReader { geo in
                                        ZStack(alignment: .leading) {
                                            Capsule().fill(inkColor.opacity(0.08))
                                            Capsule().fill(heat.opacity(0.35 + 0.6 * Double(entry.sets) / Double(peak)))
                                                .frame(width: max(8, geo.size.width * CGFloat(entry.sets) / CGFloat(peak)))
                                        }
                                    }
                                    .frame(height: 6)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.top, 36)
                Spacer(minLength: 0)
                Rectangle().fill(inkColor.opacity(0.18)).frame(height: 1.5).padding(.bottom, 30)
                HStack(alignment: .top, spacing: 0) {
                    muscleStat("用时", data.durationMinutes.flatMap { $0 > 0 ? "\($0)" : nil } ?? "—", "min")
                    if data.volumeKG > 0 {
                        muscleStat("容量", Int(data.volumeKG.rounded()).formatted(.number.grouping(.automatic)), "kg")
                    }
                    if data.sets > 0 {
                        muscleStat("组数", "\(data.sets)", "")
                    } else if let km = data.km, km > 0 {
                        muscleStat("有氧", String(format: "%.1f", km), "km")
                    }
                    muscleStat("动作", "\(data.moveCount)", "")
                    if data.prCount > 0 { muscleStat("新纪录", "\(data.prCount)", "") }
                }
                if showNames, !data.items.isEmpty {
                    Text(data.namesLine(4))
                        .font(.system(size: 24, weight: .regular))
                        .opacity(0.5)
                        .lineLimit(1)
                        .padding(.top, 24)
                }
            }
            .foregroundStyle(inkColor)
            .padding(80)
        }
    }

    private func muscleStat(_ label: String, _ value: String, _ unit: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.system(size: 20, weight: .medium)).opacity(0.45)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value).font(.system(size: 58, weight: .light, design: .rounded)).lineLimit(1).minimumScaleFactor(0.6)
                if !unit.isEmpty { Text(unit).font(.system(size: 22, weight: .regular)).opacity(0.5) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: 8. 街机通关：像素字 + 扫描线 + 霓虹错位，把训练量当成通关分数。
    private var arcade: some View {
        let magenta = Color(red: 1.0, green: 0.18, blue: 0.62)
        let cyan = Color(red: 0.18, green: 0.95, blue: 1.0)
        let yellow = Color(red: 1.0, green: 0.88, blue: 0.20)
        let pixel: (CGFloat) -> Font = { .system(size: $0, weight: .black, design: .monospaced) }
        let score = String(format: "%07d", Int(max(data.volumeKG, Double(data.sets)).rounded()))
        return ZStack {
            Color(red: 0.03, green: 0.02, blue: 0.08)
            // 透视地面网格
            Canvas { ctx, size in
                let horizon = size.height * 0.60
                for i in 0...14 {
                    let t = CGFloat(i) / 14
                    let y = horizon + pow(t, 2.2) * (size.height - horizon)
                    ctx.stroke(Path { $0.move(to: CGPoint(x: 0, y: y)); $0.addLine(to: CGPoint(x: size.width, y: y)) }, with: .color(magenta.opacity(0.18 + 0.5 * Double(t))), lineWidth: 2)
                }
                for i in -12...12 {
                    let x0 = size.width / 2 + CGFloat(i) * 36
                    let x1 = size.width / 2 + CGFloat(i) * 220
                    ctx.stroke(Path { $0.move(to: CGPoint(x: x0, y: horizon)); $0.addLine(to: CGPoint(x: x1, y: size.height)) }, with: .color(magenta.opacity(0.35)), lineWidth: 2)
                }
                // 扫描线
                for y in stride(from: 0, to: size.height, by: 6) {
                    ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 2)), with: .color(.black.opacity(0.28)))
                }
            }
            // 像素太阳
            VStack(spacing: 10) {
                ForEach(0..<6, id: \.self) { i in
                    Rectangle().fill(LinearGradient(colors: [yellow, magenta], startPoint: .top, endPoint: .bottom))
                        .frame(width: 420 - CGFloat(i * i) * 9, height: 22)
                }
            }
            .offset(y: 70)
            .opacity(0.9)
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("1P").font(pixel(34)).foregroundStyle(cyan)
                    Spacer()
                    Text(data.dateLine).font(pixel(30)).foregroundStyle(.white.opacity(0.8))
                }
                ZStack {
                    Text("STAGE CLEAR").font(pixel(118)).foregroundStyle(cyan).offset(x: -6, y: 4)
                    Text("STAGE CLEAR").font(pixel(118)).foregroundStyle(magenta).offset(x: 6, y: -4)
                    Text("STAGE CLEAR").font(pixel(118)).foregroundStyle(.white)
                }
                .lineLimit(1).minimumScaleFactor(0.5)
                .padding(.top, 60)
                Text(data.title + "  通关").font(.system(size: 38, weight: .heavy)).foregroundStyle(yellow).padding(.top, 8)
                Spacer()
                VStack(alignment: .leading, spacing: 18) {
                    arcadeRow("SCORE", score, yellow, pixel)
                    arcadeRow("TIME ", data.durationMinutes.flatMap { $0 > 0 ? String(format: "%02d:00", $0) : nil } ?? "--:--", .white, pixel)
                    if data.sets > 0 {
                        arcadeRow("SETS ", "×\(data.sets)", .white, pixel)
                    } else if let km = data.km, km > 0 {
                        arcadeRow("DIST ", String(format: "%.2f KM", km), .white, pixel)
                    }
                    if data.prCount > 0 { arcadeRow("NEW! ", "PR ×\(data.prCount)", magenta, pixel) }
                    if showNames {
                        ForEach(Array(data.items.prefix(3).enumerated()), id: \.element.id) { index, item in
                            HStack(spacing: 18) {
                                Text("\(index + 1)-UP").font(pixel(24)).foregroundStyle(cyan)
                                Text(item.name).font(.system(size: 30, weight: .bold)).foregroundStyle(.white).lineLimit(1)
                                Spacer()
                                // 原来是按组数折算的星星（2 组 1 星），看不出真实数据；改成这一项的组数 / 有氧成绩。
                                Text(data.itemDetailText(item)).font(pixel(24)).foregroundStyle(yellow).lineLimit(1)
                            }
                        }
                        if data.items.count > 3 {
                            Text("+ \(data.items.count - 3) MORE").font(pixel(22)).foregroundStyle(.white.opacity(0.6))
                        }
                    }
                }
                .padding(36)
                .background(Color.black.opacity(0.55))
                .overlay(Rectangle().strokeBorder(cyan, lineWidth: 6))
                Text("PRESS ▶ TO CONTINUE   BOJI CLUB " + data.issue)
                    .font(pixel(22)).foregroundStyle(.white.opacity(0.7)).padding(.top, 28)
            }
            .padding(64)
        }
    }

    private func arcadeRow(_ label: String, _ value: String, _ color: Color, _ pixel: (CGFloat) -> Font) -> some View {
        HStack {
            Text(label).font(pixel(36)).foregroundStyle(.white.opacity(0.65))
            Spacer()
            Text(value).font(pixel(52)).foregroundStyle(color)
        }
    }

    /// 由日期生成的伪条码（纯装饰）。
    private var barcode: some View {
        let seed = data.dateLine.unicodeScalars.reduce(UInt64(data.sessionNumber)) { $0 &* 31 &+ UInt64($1.value) }
        return GeometryReader { geo in
            HStack(spacing: 3) {
                ForEach(0..<46, id: \.self) { i in
                    let w = CGFloat(((seed >> UInt64(i % 60)) & 3) + 1) * 1.6
                    Rectangle().fill(Color.black).frame(width: w)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .leading)
            .clipped()
        }
    }
}

private struct Line: Shape {
    func path(in rect: CGRect) -> Path { Path { p in p.move(to: CGPoint(x: 0, y: rect.midY)); p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY)) } }
}

private struct ZigzagEdge: Shape {
    func path(in rect: CGRect) -> Path {
        Path { p in
            let step: CGFloat = 26
            p.move(to: .zero)
            var x: CGFloat = 0
            while x < rect.width {
                p.addLine(to: CGPoint(x: min(rect.width, x + step / 2), y: rect.height))
                p.addLine(to: CGPoint(x: min(rect.width, x + step), y: 0))
                x += step
            }
            p.closeSubpath()
        }
    }
}

// MARK: - 海报工作台：选模板 → 预览 → 分享/保存

struct BojiWorkoutPosterStudio: View {
    let data: BojiWorkoutPosterData
    @Environment(\.dismiss) private var dismiss
    @State private var template: BojiPosterTemplate = .sticker
    @State private var photoItem: PhotosPickerItem?
    @State private var photo: UIImage?
    @State private var showNames = true
    /// BUILD181 #4：放照片可以「拍一张」或「从相册选」。
    @State private var showCamera = false
    @State private var showLibrary = false
    /// BUILD179 #6：原来是 `exported: URL?` + `sheet(isPresented:)`，弹层内容取到的还是旧的 nil → 一张白屏。
    /// 改为 `sheet(item:)`，弹出的那一刻就带着导出好的文件。
    @State private var exported: BojiPosterExport?
    @State private var error: String?
    // BUILD188 #5：「透明贴纸」的预览区直接就是取景框（数字实时叠在相机画面上），点快门就定格成背景照片。
    @Environment(\.scenePhase) private var studioScenePhase
    @AppStorage("poster.camera.front") private var inlinePreferFront = false
    @AppStorage("poster.camera.timer") private var inlineTimerRaw = 0
    @State private var inlineCaptureID = 0
    @State private var inlineSwitchID = 0
    @State private var inlineStatus: MealCameraStatus = .preparing
    @State private var inlineCapturing = false
    @State private var inlineCountdown: Int?
    @State private var inlineCountdownTask: Task<Void, Never>?
    /// 还没决定过相机权限时，先让用户点一下再开（不一打开分享页就弹系统授权）。
    @State private var inlineCameraOptIn = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
    /// 只要透明 PNG（拿去别的 App 叠）：关掉取景，导出透明图。
    @State private var transparentExport = false

    private var inlineTimer: BojiPosterCameraTimer { BojiPosterCameraTimer(rawValue: inlineTimerRaw) ?? .off }

    /// 预览区要不要显示取景画面。
    private var showsInlineViewfinder: Bool {
        template.liveCameraOverlay && photo == nil && !transparentExport
    }

    /// 相机此刻要不要开：只在取景框可见、App 在前台、没有别的弹层时开。切走模板 / 退后台 / 弹出分享面板立刻停。
    private var inlineCameraActive: Bool {
        showsInlineViewfinder && inlineCameraOptIn && studioScenePhase == .active
            && exported == nil && !showCamera && !showLibrary
    }

    /// 刚练完（结束 2 小时内）多半人还在健身房：「拍一张」放在前面。
    private var cameraFirst: Bool {
        guard let end = data.finishedAt else { return Calendar.current.isDateInToday(data.date) }
        return Date().timeIntervalSince(end) < 2 * 3600
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                GeometryReader { geo in
                    let scale = min(geo.size.width / 1080, geo.size.height / 1350)
                    ZStack {
                        if template.transparent && photo == nil {
                            // 透明贴纸预览时垫一张深色，导出时不带。
                            RoundedRectangle(cornerRadius: 18).fill(LinearGradient(colors: [Color(white: 0.25), Color(white: 0.1)], startPoint: .top, endPoint: .bottom))
                                .frame(width: 1080 * scale, height: 1350 * scale)
                        }
                        if showsInlineViewfinder {
                            inlineViewfinder
                                .frame(width: 1080 * scale, height: 1350 * scale)
                                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        }
                        BojiWorkoutPoster(data: data, template: template, photo: photo, showNames: showNames)
                            .scaleEffect(scale)
                            .frame(width: 1080 * scale, height: 1350 * scale)
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                            // BUILD188 #5：海报只是显示，点按交给下面取景框里的按钮（开启取景 / 去开启）。
                            .allowsHitTesting(false)
                            .overlay(alignment: .top) { previewChips.padding(10) }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .shadow(color: .black.opacity(0.18), radius: 20, y: 10)
                    .animation(.easeInOut(duration: 0.25), value: template)
                }
                .padding(.horizontal, 20)

                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(BojiPosterTemplate.allCases) { item in
                                Button { BojiHaptics.selection(); template = item } label: {
                                    VStack(spacing: 6) {
                                        BojiWorkoutPoster(data: data, template: item, photo: photo, showNames: showNames)
                                            .scaleEffect(64.0 / 1080)
                                            .frame(width: 64, height: 80)
                                            .background(item.transparent && photo == nil ? Color(white: 0.2) : .clear)
                                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .strokeBorder(template == item ? BojiColor.textPrimary : .clear, lineWidth: 2.5))
                                        Text(item.rawValue).font(.system(size: 11, weight: template == item ? .bold : .medium))
                                            .foregroundStyle(template == item ? BojiColor.textPrimary : BojiColor.textSecondary)
                                            .lineLimit(1)
                                    }
                                }
                                .buttonStyle(.bojiTap)
                                .id(item)
                            }
                        }
                        .padding(.horizontal, 20)
                    }
                    .bojiOnChange(of: template) { _, item in
                        withAnimation(.snappy) { proxy.scrollTo(item, anchor: .center) }
                    }
                }

                HStack(spacing: 12) {
                    if showsInlineViewfinder {
                        inlineCameraControls
                            .transition(.opacity.combined(with: .move(edge: .leading)))
                    } else if template.usesPhoto && !(template.transparent && transparentExport && photo == nil) {
                        photoSourceControl
                            .transition(.opacity.combined(with: .move(edge: .leading)))
                    }
                    Spacer(minLength: 0)
                    Button { export() } label: { Label("分享", systemImage: "square.and.arrow.up") }
                        .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .regular))
                }
                .padding(.horizontal, 20)
                .animation(.snappy(duration: 0.25), value: template.usesPhoto)
                .animation(.snappy(duration: 0.25), value: showsInlineViewfinder)
                if template.transparent && photo == nil {
                    Toggle(isOn: $transparentExport) {
                        Text("只导出透明数字（拿去别的 App 叠）")
                            .font(.system(size: 13))
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                    .tint(BojiColor.emerald)
                    .padding(.horizontal, 20)
                }
                if let error { Text(error).font(.caption).foregroundStyle(.red) }
            }
            .padding(.bottom, 12)
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle("分享训练")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
            .photosPicker(isPresented: $showLibrary, selection: $photoItem, matching: .images)
            .bojiOnChange(of: photoItem) { _, item in
                guard let item else { return }
                Task {
                    defer { photoItem = nil }
                    // 相册原图可能上亿像素，导出前先按长边 2400 缩一下（海报只有 1080×1350）。
                    guard let raw = try? await item.loadTransferable(type: Data.self),
                          let image = await ClubImage.preview(raw, pixels: 2400) else {
                        error = "这张照片读不出来，换一张试试。"
                        return
                    }
                    error = nil
                    photo = image
                }
            }
            .fullScreenCover(isPresented: $showCamera) {
                BojiShareCameraSheet(data: data, template: template, showNames: showNames) { image in
                    error = nil
                    photo = image
                }
            }
            .sheet(item: $exported) { file in
                ShareSheet(items: [file.url])
            }
        }
    }

    /// 预览图上的两个小开关：左边「显示动作」，右边「移除照片」（有照片时）。不占工作台的按钮行。
    private var previewChips: some View {
        HStack {
            Button {
                BojiHaptics.selection()
                showNames.toggle()
            } label: {
                Label("动作", systemImage: showNames ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(Color.black.opacity(0.42), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.bojiTap)
            .accessibilityLabel("显示动作")
            .accessibilityValue(showNames ? "开" : "关")
            Spacer()
            if showsInlineViewfinder {
                // BUILD188 #5：取景中右上角是「相册」（从相册选背景）。
                Button {
                    BojiHaptics.tick()
                    showLibrary = true
                } label: {
                    Label("相册", systemImage: "photo.on.rectangle")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .background(Color.black.opacity(0.42), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.bojiTap)
                .transition(.opacity)
            } else if photo != nil && template.usesPhoto {
                Button {
                    BojiHaptics.tick()
                    withAnimation(.easeOut(duration: 0.2)) { photo = nil }
                } label: {
                    Label(template.liveCameraOverlay ? "重拍" : "移除照片", systemImage: template.liveCameraOverlay ? "camera.rotate" : "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .background(Color.black.opacity(0.42), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.bojiTap)
                .transition(.opacity)
            }
        }
    }

    // MARK: BUILD188 #5：预览区里的取景器

    @ViewBuilder private var inlineViewfinder: some View {
        ZStack {
            Color(white: 0.1)
            if inlineCameraOptIn {
                BojiPosterCameraPreview(
                    active: inlineCameraActive,
                    captureID: inlineCaptureID,
                    switchID: inlineSwitchID,
                    flashMode: .off,
                    initialFront: inlinePreferFront,
                    receive: { image in
                        BojiHaptics.latch()
                        error = nil
                        withAnimation(.easeOut(duration: 0.22)) { photo = image }
                    },
                    status: { value in inlineStatus = value },
                    captureFinished: { message in
                        inlineCapturing = false
                        if let message { error = message }
                    },
                    deviceChanged: { isFront, _ in inlinePreferFront = isFront }
                )
                if inlineStatus != .ready && inlineStatus != .preparing {
                    inlineCameraNotice(inlineStatus == .denied ? "允许使用相机，就能直接在这里取景" : inlineStatus.message.replacingOccurrences(of: "餐食", with: "画面"),
                                       button: inlineStatus == .denied ? "去开启" : nil) {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                } else if inlineStatus == .preparing {
                    ProgressView().tint(.white)
                }
            } else {
                inlineCameraNotice("允许使用相机，就能直接在这里取景", button: "开启取景") {
                    inlineCameraOptIn = true
                }
            }
            if let inlineCountdown {
                Text("\(inlineCountdown)")
                    .font(.system(size: 96, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.4), radius: 12)
                    .contentTransition(.numericText())
                    .allowsHitTesting(false)
            }
        }
    }

    private func inlineCameraNotice(_ text: String, button: String?, action: @escaping () -> Void) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "camera.viewfinder")
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(.white.opacity(0.8))
            Text(text)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.white.opacity(0.85))
                .multilineTextAlignment(.center)
            if let button {
                Button(button) { BojiHaptics.tick(); action() }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 16)
                    .frame(height: 34)
                    .background(Color.white, in: Capsule())
                    .buttonStyle(.bojiTap)
            }
        }
        .padding(24)
    }

    /// 快门（和系统相机一样的白圈）+ 翻转镜头 + 倒计时 3s / 10s。
    private var inlineCameraControls: some View {
        HStack(spacing: 14) {
            Button {
                BojiHaptics.selection()
                inlineSwitchID += 1
            } label: {
                Image(systemName: "arrow.triangle.2.circlepath.camera")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .frame(width: 44, height: 44)
                    .b180Control(Circle())
            }
            .buttonStyle(.bojiTap)
            .disabled(!inlineCameraActive || inlineStatus != .ready || inlineCountdown != nil)
            .accessibilityLabel("翻转镜头")

            Button { inlineShutter() } label: {
                ZStack {
                    Circle().strokeBorder(BojiColor.textPrimary, lineWidth: 3).frame(width: 58, height: 58)
                    Circle().fill(BojiColor.textPrimary).frame(width: 46, height: 46)
                        .scaleEffect(inlineCapturing ? 0.85 : 1)
                }
                .contentShape(Circle())
            }
            .buttonStyle(.bojiTap)
            .disabled(!inlineCameraActive || inlineStatus != .ready || inlineCapturing)
            .accessibilityLabel(inlineCountdown != nil ? "取消倒计时" : "拍照")

            Button {
                BojiHaptics.selection()
                inlineTimerRaw = inlineTimer.next.rawValue
            } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: "timer")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(inlineTimer == .off ? BojiColor.textPrimary : BojiColor.emerald)
                        .frame(width: 44, height: 44)
                        .b180Control(Circle())
                    if inlineTimer != .off {
                        Text(inlineTimer.badge)
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 4)
                            .background(BojiColor.emerald, in: Capsule())
                    }
                }
            }
            .buttonStyle(.bojiTap)
            .accessibilityLabel(inlineTimer.label)
        }
    }

    private func inlineShutter() {
        if inlineCountdown != nil {
            inlineCountdownTask?.cancel()
            inlineCountdown = nil
            return
        }
        guard inlineCameraActive, inlineStatus == .ready, !inlineCapturing else { return }
        let seconds = inlineTimer.rawValue
        guard seconds > 0 else {
            BojiHaptics.tick()
            inlineCapturing = true
            inlineCaptureID += 1
            return
        }
        inlineCountdownTask?.cancel()
        inlineCountdownTask = Task { @MainActor in
            for value in stride(from: seconds, through: 1, by: -1) {
                withAnimation(.easeOut(duration: 0.2)) { inlineCountdown = value }
                BojiHaptics.tick()
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
            }
            inlineCountdown = nil
            guard inlineCameraActive, inlineStatus == .ready else { return }
            inlineCapturing = true
            inlineCaptureID += 1
        }
    }

    /// 「拍一张 | 相册」一枚胶囊。刚练完时拍照在前，其它时候相册在前。
    private var photoSourceControl: some View {
        BojiPhotoSourceCapsule(
            hasPhoto: photo != nil,
            cameraFirst: cameraFirst,
            onCamera: { showCamera = true },
            onLibrary: { showLibrary = true }
        )
    }

    @MainActor private func export() {
        let renderer = ImageRenderer(content: BojiWorkoutPoster(data: data, template: template, photo: photo, showNames: showNames))
        renderer.proposedSize = ProposedViewSize(width: 1080, height: 1350)
        renderer.scale = 1
        let transparent = template.transparent && photo == nil
        renderer.isOpaque = !transparent
        guard let image = renderer.uiImage, let png = image.pngData() else { error = "海报生成失败，请重试。"; return }
        // 文件名只用 ASCII：部分分享目标（微信 / 小红书）遇到中文文件名会读不出图。
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("BojiClub-\(ClubDates.label(data.date, format: "yyyyMMdd"))-\(UUID().uuidString.prefix(6)).png")
        do { try png.write(to: url, options: .atomic); error = nil; exported = BojiPosterExport(url: url); BojiHaptics.success() }
        catch { self.error = "海报保存失败，请重试。" }
    }
}

/// 导出好的海报文件，用于 `sheet(item:)`。
struct BojiPosterExport: Identifiable {
    let id = UUID()
    let url: URL
}


// MARK: - BUILD181 #5 新模板用到的图形

/// App 图标的一条色带（矢量母版和 App / 小组件同一份），按海报坐标缩放平移。
private struct BojiPosterLogoBand: Shape {
    let layer: BojiLogoGeometry.Layer
    let scale: CGFloat
    let origin: CGPoint
    func path(in rect: CGRect) -> Path {
        let base = BojiLogoGeometry.path(layer)
        var transform = CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: rect.minX + origin.x, ty: rect.minY + origin.y)
        return Path(base.copy(using: &transform) ?? base)
    }
}

/// 口红吻痕（上唇带唇峰 + 下唇），坐标系 200×125。
struct BojiKissMark: Shape {
    func path(in r: CGRect) -> Path {
        let sx = r.width / 200, sy = r.height / 125
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * sx, y: r.minY + y * sy) }
        var path = Path()
        path.move(to: p(0, 50))
        path.addCurve(to: p(80, 15), control1: p(20, 30), control2: p(55, 5))
        path.addCurve(to: p(100, 28), control1: p(90, 19), control2: p(95, 26))
        path.addCurve(to: p(120, 15), control1: p(105, 26), control2: p(110, 19))
        path.addCurve(to: p(200, 50), control1: p(145, 5), control2: p(180, 30))
        path.addCurve(to: p(100, 54), control1: p(160, 58), control2: p(130, 46))
        path.addCurve(to: p(0, 50), control1: p(70, 46), control2: p(40, 58))
        path.closeSubpath()
        path.move(to: p(4, 57))
        path.addCurve(to: p(100, 62), control1: p(40, 65), control2: p(70, 55))
        path.addCurve(to: p(196, 57), control1: p(130, 55), control2: p(160, 65))
        path.addCurve(to: p(100, 120), control1: p(170, 107), control2: p(130, 122))
        path.addCurve(to: p(4, 57), control1: p(70, 122), control2: p(30, 107))
        path.closeSubpath()
        return path
    }
}

/// 唇纹：从唇线往外散开的细线，叠在吻痕上（外面再裁成唇形）。
private struct BojiKissCreases: Shape {
    func path(in r: CGRect) -> Path {
        let sx = r.width / 200, sy = r.height / 125
        var path = Path()
        for i in 0..<15 {
            let x = 16 + CGFloat(i) * 12
            let lean = (CGFloat(i) - 7) * 1.6
            path.move(to: CGPoint(x: r.minX + x * sx, y: r.minY + 68 * sy))
            path.addLine(to: CGPoint(x: r.minX + (x + lean) * sx, y: r.minY + 108 * sy))
            path.move(to: CGPoint(x: r.minX + x * sx, y: r.minY + 46 * sy))
            path.addLine(to: CGPoint(x: r.minX + (x + lean * 0.8) * sx, y: r.minY + 22 * sy))
        }
        return path
    }
}

/// 蕾丝花边：一排扇贝边（每个扇贝一个小孔 + 顶上一颗小珠），下面一排针孔和一条缝线。
private struct BojiLaceTrim: View {
    let cream: Color
    let thread: Color
    var body: some View {
        Canvas { ctx, size in
            let r: CGFloat = 30
            let top: CGFloat = r + 10
            ctx.fill(Path(CGRect(x: 0, y: top, width: size.width, height: size.height - top)), with: .color(cream))
            var x: CGFloat = r
            while x < size.width + r {
                ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: top - r, width: 2 * r, height: 2 * r)), with: .color(cream))
                ctx.fill(Path(ellipseIn: CGRect(x: x - 4, y: top - r - 8, width: 8, height: 8)), with: .color(cream))
                ctx.fill(Path(ellipseIn: CGRect(x: x - 7, y: top - r + 9, width: 14, height: 14)), with: .color(thread))
                x += 2 * r
            }
            var hx: CGFloat = 4
            while hx < size.width {
                ctx.fill(Path(ellipseIn: CGRect(x: hx, y: top + 16, width: 8, height: 8)), with: .color(thread.opacity(0.8)))
                hx += 20
            }
            ctx.fill(Path(CGRect(x: 0, y: top + 38, width: size.width, height: 2)), with: .color(thread.opacity(0.55)))
        }
    }
}

/// 专辑封面的配色：按场次编号轮换，同一场每次导出都一样。
private struct BojiAlbumPalette {
    let field: Color
    let ink: Color
    let accent: Color
    let dark: Bool
    static let all: [BojiAlbumPalette] = [
        BojiAlbumPalette(field: Color(red: 0.91, green: 0.38, blue: 0.28), ink: Color(red: 0.10, green: 0.08, blue: 0.07), accent: Color(red: 0.95, green: 0.45, blue: 0.33), dark: false),
        BojiAlbumPalette(field: Color(red: 0.18, green: 0.31, blue: 0.78), ink: .white, accent: Color(red: 0.45, green: 0.60, blue: 1.0), dark: true),
        BojiAlbumPalette(field: Color(red: 0.84, green: 0.93, blue: 0.30), ink: Color(red: 0.08, green: 0.09, blue: 0.06), accent: Color(red: 0.84, green: 0.93, blue: 0.30), dark: false),
        BojiAlbumPalette(field: Color(red: 0.94, green: 0.90, blue: 0.82), ink: Color(red: 0.12, green: 0.11, blue: 0.10), accent: Color(red: 0.94, green: 0.90, blue: 0.82), dark: false),
        BojiAlbumPalette(field: Color(red: 0.96, green: 0.62, blue: 0.70), ink: Color(red: 0.20, green: 0.05, blue: 0.10), accent: Color(red: 0.98, green: 0.66, blue: 0.74), dark: false),
        BojiAlbumPalette(field: Color(red: 0.26, green: 0.28, blue: 0.32), ink: .white, accent: Color(red: 0.71, green: 0.78, blue: 0.88), dark: true)
    ]
    static func pick(_ number: Int) -> BojiAlbumPalette { all[abs(number) % all.count] }
}

/// 黑胶：同心纹 + 两道反光 + 中间的 Boji 标签。
private struct BojiVinylDisc: View {
    let rim: Color
    var body: some View {
        ZStack {
            Circle().fill(RadialGradient(colors: [Color(white: 0.12), Color(white: 0.035)], center: .center, startRadius: 110, endRadius: 345))
            Canvas { ctx, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                var r = size.width / 2 - 10
                while r > 130 {
                    ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)), with: .color(.white.opacity(0.05)), lineWidth: 1)
                    r -= 6
                }
            }
            Circle().fill(AngularGradient(colors: [.clear, .white.opacity(0.15), .clear, .clear, .clear, .white.opacity(0.10), .clear, .clear], center: .center))
            ZStack {
                Circle().fill(Color(red: 0.95, green: 0.93, blue: 0.88))
                Circle().strokeBorder(rim, lineWidth: 14)
                BojiBrandMark(size: 104)
                    .offset(y: -10)
                Text("SIDE A  45 RPM")
                    .font(.system(size: 13, weight: .bold)).tracking(2)
                    .foregroundStyle(Color(red: 0.26, green: 0.28, blue: 0.32))
                    .offset(y: 72)
            }
            .frame(width: 240, height: 240)
            Circle().fill(Color(red: 0.086, green: 0.082, blue: 0.078)).frame(width: 16, height: 16)
        }
    }
}

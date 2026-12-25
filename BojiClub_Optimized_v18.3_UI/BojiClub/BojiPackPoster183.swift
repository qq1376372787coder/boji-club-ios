import SwiftUI

// MARK: - BUILD189 #1：训练包封面换一整套设计语言（重写 BUILD183 #10 的海报）
//
// 188 的封面是低饱和纯色底 + 系统 serif 大字 + 半调波点，几张放一起分不出谁是谁，中文还会回退成苹方。
// 现在改成「肌肉几何图形（BojiMuscleGlyph189）+ 高饱和四色 + 思源黑体 Heavy / Archivo Black」，三套风格：
// BUILD190：A 构成、C 巨字和 B 太像，换成 D 杠铃片、E 票根两套完全不同的构图；旧包存的 A / C 自动回落到 B。
// B 孔版（默认）：一层实色图形 + 一层错位几像素的半调网点，部位大字也错版叠一层；
// D 杠铃片：整片杠铃片压在右下，片面写时长大数字；E 票根：斜放的入场券，齿孔虚线分出票根，票根上写信息和条码。
// 两个部位时主图形在下、副图形在上叠印（重叠处正片叠底）；三个以上取组数最多的两个。
// 配色按部位家族固定，同一家族按训练包 id 微调点缀圆位置和图形角度（±4°）。
// 深色模式只把米白纸底压暗成石墨（#1C1C1E），图形颜色不变。自定义照片封面不受风格影响。
enum BojiPackFamily {
    case push, pull, legs, core, cardio
    /// 按部位名判断家族（取第一个能认出的部位）。
    static func of(parts: [String]) -> BojiPackFamily {
        for raw in parts {
            let t = raw
            if t.contains("有氧") || t.contains("跑") { return .cardio }
            if t.contains("胸") || t.contains("肩") || t.contains("三头") || t.contains("推") { return .push }
            if t.contains("背") || t.contains("二头") || t.contains("拉") { return .pull }
            if t.contains("腿") || t.contains("臀") || t.contains("小腿") { return .legs }
            if t.contains("核心") || t.contains("腹") || t.contains("全身") { return .core }
            if t.contains("手臂") { return .pull }
        }
        return .core
    }

    /// 推：朱红 + 钴蓝；拉：钴蓝 + 芥黄；腿臀：芥黄 + 朱红；核心：墨底 + 朱红；有氧：钴蓝底 + 米白。
    func palette(dark: Bool) -> BojiPosterPalette {
        let paper = dark ? BojiPosterInk.graphite : BojiPosterInk.paper
        let onPaper = dark ? BojiPosterInk.paper : BojiPosterInk.ink
        switch self {
        case .push:
            return BojiPosterPalette(ground: paper, primary: BojiPosterInk.vermilion, secondary: BojiPosterInk.cobalt, text: onPaper)
        case .pull:
            return BojiPosterPalette(ground: paper, primary: BojiPosterInk.cobalt, secondary: BojiPosterInk.mustard, text: onPaper)
        case .legs:
            return BojiPosterPalette(ground: paper, primary: BojiPosterInk.mustard, secondary: BojiPosterInk.vermilion, text: onPaper)
        case .core:
            return BojiPosterPalette(ground: BojiPosterInk.ink, primary: BojiPosterInk.vermilion, secondary: BojiPosterInk.mustard, text: BojiPosterInk.paper)
        case .cardio:
            return BojiPosterPalette(ground: BojiPosterInk.cobalt, primary: BojiPosterInk.paper, secondary: BojiPosterInk.mustard, text: BojiPosterInk.paper)
        }
    }

    /// BUILD191 #15：按封面风格取配色。孔版沿用上面的四色；杠铃片、票根各有一套自己的颜色和材质。
    func palette(for style: BojiPackCoverStyle, dark: Bool) -> BojiPosterPalette {
        switch style {
        case .riso:
            return palette(dark: dark)
        case .plate:
            // 深石墨底 + 金属轮缘；片面是比赛杠铃片的颜色。白片、黄片上用墨色字，其它用白字。
            let face: Color
            switch self {
            case .push: face = BojiPosterStyleInk.plateRed
            case .pull: face = BojiPosterStyleInk.plateBlue
            case .legs: face = BojiPosterStyleInk.plateYellow
            case .core: face = BojiPosterStyleInk.plateGreen
            case .cardio: face = BojiPosterStyleInk.plateWhite
            }
            let lightFace = self == .legs || self == .cardio
            return BojiPosterPalette(
                ground: dark ? BojiPosterStyleInk.plateGroundDark : BojiPosterStyleInk.plateGround,
                primary: face,
                secondary: BojiPosterStyleInk.steel,
                text: BojiPosterStyleInk.plateWhite,
                onPrimary: lightFace ? BojiPosterInk.ink : BojiPosterStyleInk.plateWhite,
                foil: BojiPosterStyleInk.steel
            )
        case .ticket:
            // 牛皮纸底 + 奶油色票面；部位只换油墨色；票号和条码烫金。
            let inkColor: Color
            switch self {
            case .push: inkColor = BojiPosterStyleInk.wine
            case .pull: inkColor = BojiPosterStyleInk.navy
            case .legs: inkColor = BojiPosterStyleInk.forest
            case .core: inkColor = BojiPosterStyleInk.inkBlack
            case .cardio: inkColor = BojiPosterStyleInk.deepTeal
            }
            return BojiPosterPalette(
                ground: dark ? BojiPosterStyleInk.kraftDark : BojiPosterStyleInk.kraft,
                primary: dark ? BojiPosterStyleInk.creamDark : BojiPosterStyleInk.cream,
                secondary: inkColor,
                text: dark ? BojiPosterStyleInk.cream : BojiPosterStyleInk.inkBlack,
                onPrimary: inkColor,
                foil: BojiPosterStyleInk.gold
            )
        }
    }
}

struct BojiPackPoster: View {
    let packID: UUID
    let title: String
    let muscleTag: String
    /// 各肌群组数：部位多于两个时按组数挑最多的两个画图形。
    var muscleSets: [String: Int]? = nil
    var moves: Int? = nil
    var minutes: Int? = nil
    var isPreset = false
    var photo: UIImage? = nil
    /// nil = 用这个包在编辑页选的风格（没选过是默认 B 孔版）。
    var style: BojiPackCoverStyle? = nil

    @Environment(\.colorScheme) private var scheme
    @ObservedObject private var styleStore = BojiPackCoverStyleStore.shared

    private var parts: [String] {
        let fromTag = BojiPlanPackEngine.muscleParts(muscleTag).filter { $0 != "综合" }
        if !fromTag.isEmpty { return fromTag }
        if let sets = muscleSets {
            let ranked = B180HeatMuscle.ranked(sets).prefix(2).map(\.muscle.rawValue)
            if !ranked.isEmpty { return Array(ranked) }
        }
        return []
    }

    /// 部位大字：最多两个部位；认不出部位时用名字前 4 个字。
    private var headline: [String] {
        let shown = Array(parts.prefix(2))
        if !shown.isEmpty { return shown }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return [String((trimmed.isEmpty ? "训练" : trimmed).prefix(4))]
    }

    /// 封面上画的图形：最多两个；三个以上部位时按组数取最多的两个（同分保持原顺序）。
    private var glyphs: [BojiMuscleGlyph] {
        var candidates = BojiMuscleGlyph.list(from: parts)
        if candidates.count > 2, let muscleSets, !muscleSets.isEmpty {
            func score(_ g: BojiMuscleGlyph) -> Int {
                muscleSets.reduce(0) { sum, kv in BojiMuscleGlyph.of(kv.key) == g ? sum + kv.value : sum }
            }
            candidates = candidates.enumerated().sorted { a, b in
                let sa = score(a.element), sb = score(b.element)
                return sa != sb ? sa > sb : a.offset < b.offset
            }.map(\.element)
        }
        if candidates.isEmpty, let g = BojiMuscleGlyph.of(muscleTag) ?? BojiMuscleGlyph.of(title) { candidates = [g] }
        if candidates.isEmpty { candidates = [.fullBody] }
        return Array(candidates.prefix(2))
    }

    func coverStyle(_ style: BojiPackCoverStyle?) -> BojiPackPoster {
        var copy = self
        copy.style = style
        return copy
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let resolvedStyle = style ?? styleStore.style(for: packID)
            // BUILD191 #15：配色跟着风格走（原来三种风格共用一套颜色）。
            let pal = BojiPackFamily.of(parts: parts.isEmpty ? [muscleTag] : parts).palette(for: resolvedStyle, dark: scheme == .dark)
            let seed = BojiPosterSeed(packID)
            Group {
                if let photo {
                    photoPoster(photo, w: w, h: h)
                } else {
                    // v18：三套拟物风格（孔版 / 杠铃片 / 票根）收成同一套字体封面，只换排版。
                    let _ = (pal, seed)
                    typeCover(resolvedStyle, w: w, h: h)
                }
            }
            .frame(width: w, height: h)
            .clipped()
        }
        .aspectRatio(3.0 / 4.0, contentMode: .fit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("训练包封面：\(title)")
    }

    // MARK: v18 字体封面

    private func typeCover(_ style: BojiPackCoverStyle, w: CGFloat, h: CGFloat) -> some View {
        let family = BojiPackFamily.of(parts: parts.isEmpty ? [muscleTag] : parts)
        let partsText = headline.joined(separator: "、")
        let kicker = minutes.map { "约 \($0) 分钟" } ?? ""
        let hasMoves = (moves ?? 0) > 0
        // v18.5：三种风格 = 巨数 / 质感（iOS）/ 小票（木纹台面）。
        // v18.12：还没加动作时，巨数原来退回成质感封面，制作台里「巨数」「质感」两张一模一样。
        // 现在巨数照样是巨数：没有动作数时，大字写主练部位的第一个字（胸 / 背 / 腿…），加了动作就换成动作数。
        let layout: BojiTypeCoverLayout
        switch style {
        case .riso: layout = .number
        case .plate: layout = .glass
        case .ticket: layout = .receipt
        }
        let glyph = String((headline.first ?? "练").prefix(1))
        var lines: [BojiCoverLine] = [BojiCoverLine(label: "部位", value: partsText)]
        if hasMoves { lines.append(BojiCoverLine(label: "动作", value: "\(moves ?? 0) 个")) }
        if let minutes { lines.append(BojiCoverLine(label: "时长", value: "约 \(minutes) 分")) }
        return BojiTypeCover(
            title: title,
            kicker: layout == .glass ? partsText : kicker,
            bigNumber: hasMoves ? "\(moves ?? 0)" : (layout == .number ? glyph : ""),
            unit: hasMoves ? "个动作" : "",
            days: [],
            lines: lines,
            symbol: family.symbol197,
            badge: isPreset && w >= 92 ? "精选" : nil,
            kind: .pack,
            layout: layout,
            tone: BojiTypeCoverTone.tone(for: family),
            cornerRadius: 0,
            seed: packID.uuidString
        )
        .frame(width: w, height: h)
    }

    // MARK: B 孔版（默认）

    @ViewBuilder
    private func riso(_ pal: BojiPosterPalette, _ seed: BojiPosterSeed, w: CGFloat, h: CGFloat) -> some View {
        let longest = CGFloat(headline.map(\.count).max() ?? 1)
        let size = min(w * 0.34, w * 0.84 / max(1, longest))
        ZStack(alignment: .topLeading) {
            pal.ground
            BojiPaperGrainLayer()
            glyphLayer(pal, seed, w: w, h: h, risograph: true)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    Spacer(minLength: 0)
                    brandDisc(w: w)
                }
                ZStack(alignment: .topLeading) {
                    headlineStack(size: size, color: pal.secondary)
                        .offset(x: size * 0.05, y: size * 0.04)
                    headlineStack(size: size, color: pal.text)
                }
                .padding(.top, h * 0.01)
                Spacer(minLength: 0)
            }
            .padding(w * 0.07)
            footerTag(pal, w: w)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        }
    }

    // MARK: D 杠铃片（BUILD195 #10 重做构图）

    /// BUILD195 #10：原来三种风格都是「左上部位大字 + 错版」，只是换了背景物件，所以看起来一样。
    /// 现在杠铃片没有左上大字：一整片哑光石墨杠铃片居中，只有一圈彩色轮缘（不再整片纯色）；
    /// 部位、时长刻在外圈的环形压印字里，片中心一个大数字（动作数），像片上的「20 KG」。字体全用 Archivo Black。
    @ViewBuilder
    private func plate(_ pal: BojiPosterPalette, _ seed: BojiPosterSeed, w: CGFloat, h: CGFloat) -> some View {
        let d = w * 0.88
        let ring = ([bandTitle] + Array(headline.prefix(2))).joined(separator: "  ") + (minutes.map { "  \($0) MIN" } ?? "")
        ZStack {
            pal.ground
            BojiPaperGrainLayer()
            BojiPlateMedallion195(rim: pal.primary, ring: "BOJI  " + ring + "  ",
                                  number: moves.map { "\($0)" } ?? plateNumber.value,
                                  unit: moves != nil ? "MOVES" : plateNumber.unit)
                .frame(width: d, height: d)
                .rotationEffect(.degrees(seed.degrees(2)))
                .position(x: w / 2, y: h * 0.47)
            Text(footer)
                .font(BojiPosterFont.number(max(8, w * 0.05)))
                .tracking(w * 0.006)
                .foregroundStyle(pal.text.opacity(0.75))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, h * 0.05)
                .padding(.horizontal, w * 0.08)
        }
    }

    /// 片面上的数字：有时长写分钟，没有就写动作数，再没有写期号。
    private var plateNumber: (value: String, unit: String) {
        if let minutes, minutes > 0 { return ("\(minutes)", "MIN") }
        if let moves, moves > 0 { return ("\(moves)", "MOVES") }
        return (String(format: "%02d", BojiPosterSeed(packID).issue), "NO.")
    }

    // MARK: E 票根（BUILD195 #10 重做构图）

    /// BUILD195 #10：横放的一张车票，表格式排版：「部位 / 时长 / 动作 / 期号」四个字段，等宽小字；
    /// 右边是撕得下来的票根（竖向齿孔 + 竖条码）。奶油纸面 + 一种油墨色的线条，几乎没有色块，也没有大字。
    @ViewBuilder
    private func ticket(_ pal: BojiPosterPalette, _ seed: BojiPosterSeed, w: CGFloat, h: CGFloat) -> some View {
        let tw = w * 0.92
        let th = h * 0.52
        let stub = tw * 0.24
        let onCard = pal.onPrimary ?? Self.ink(on: pal.primary)
        let foil = pal.foil ?? onCard
        let mono: (CGFloat) -> Font = { .system(size: $0, weight: .semibold, design: .monospaced) }
        ZStack {
            pal.ground
            BojiPaperGrainLayer()
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: th * 0.06) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("BOJI 训练入场券")
                            .font(.system(size: max(8, w * 0.045), weight: .heavy))
                            .foregroundStyle(onCard)
                        Spacer(minLength: 0)
                        Text("No." + String(format: "%03d", seed.issue))
                            .font(mono(max(7, w * 0.038)))
                            .foregroundStyle(foil)
                    }
                    Rectangle().fill(onCard).frame(height: max(1, w * 0.004))
                    Grid(alignment: .leading, horizontalSpacing: tw * 0.05, verticalSpacing: th * 0.05) {
                        GridRow {
                            field("部位", headline.joined(separator: "+"), onCard, mono, w)
                            field("时长", minutes.map { "\($0) 分" } ?? "—", onCard, mono, w)
                        }
                        GridRow {
                            field("动作", moves.map { "\($0) 个" } ?? "—", onCard, mono, w)
                            field("期号", String(format: "%02d", seed.issue), onCard, mono, w)
                        }
                    }
                    Spacer(minLength: 0)
                    Text(bandTitle)
                        .font(mono(max(7, w * 0.036)))
                        .foregroundStyle(onCard.opacity(0.75))
                        .lineLimit(1)
                }
                .padding(tw * 0.06)
                .frame(width: tw - stub, height: th, alignment: .topLeading)
                // 竖向齿孔
                Path { p in
                    p.move(to: CGPoint(x: 0, y: th * 0.08)); p.addLine(to: CGPoint(x: 0, y: th * 0.92))
                }
                .stroke(onCard.opacity(0.5), style: StrokeStyle(lineWidth: max(1, w * 0.006), lineCap: .round, dash: [max(2, w * 0.014), max(2, w * 0.014)]))
                .frame(width: 1, height: th)
                VStack(spacing: th * 0.06) {
                    Text("ADMIT ONE")
                        .font(mono(max(6, w * 0.03)))
                        .foregroundStyle(onCard)
                        .rotationEffect(.degrees(-90))
                        .fixedSize()
                        .frame(height: th * 0.38)
                    BojiTicketBarcode190(seed: seed, color: foil)
                        .frame(width: stub * 0.5, height: th * 0.4)
                }
                .frame(width: stub - 1, height: th)
            }
            .frame(width: tw, height: th)
            .background(pal.primary)
            .clipShape(BojiTicketSideShape195(stubAt: tw - stub, notch: w * 0.04, corner: w * 0.03))
            .compositingGroup()
            .shadow(color: .black.opacity(0.14), radius: w * 0.02, y: w * 0.012)
            .rotationEffect(.degrees(-4 + seed.degrees(3) * 0.3))
            .position(x: w / 2, y: h / 2)
        }
    }

    private func field(_ title: String, _ value: String, _ color: Color, _ mono: (CGFloat) -> Font, _ w: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.system(size: max(6, w * 0.028), weight: .medium)).foregroundStyle(color.opacity(0.6))
            Text(value).font(mono(max(8, w * 0.05))).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.6)
        }
    }

    /// 压在高饱和色块上的字：钴蓝上用米白，其他颜色上用墨色。
    static func ink(on color: Color) -> Color {
        color == BojiPosterInk.cobalt ? BojiPosterInk.paper : BojiPosterInk.ink
    }

    // MARK: 自定义照片封面（不受风格影响）

    @ViewBuilder
    private func photoPoster(_ photo: UIImage, w: CGFloat, h: CGFloat) -> some View {
        let longest = CGFloat(headline.map(\.count).max() ?? 1)
        let size = min(w * 0.34, w * 0.84 / max(1, longest))
        ZStack(alignment: .topLeading) {
            Color.black
            Image(uiImage: photo)
                .resizable()
                .scaledToFill()
                .frame(width: w, height: h)
                .clipped()
            LinearGradient(stops: [
                .init(color: .black.opacity(0.15), location: 0),
                .init(color: .black.opacity(0), location: 0.35),
                .init(color: .black.opacity(0.65), location: 1)
            ], startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    Spacer(minLength: 0)
                    // v18.5：照片封面右上角也是类型标识，和计划包区分开。
                    BojiCoverKindBadge(kind: .pack, look: .photo, coverWidth: w)
                }
                headlineStack(size: size, color: .white)
                    .padding(.top, h * 0.01)
                Spacer(minLength: 0)
                Text(footer)
                    .font(.system(size: max(9, w * 0.062), weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.85))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .padding(w * 0.07)
        }
    }

    // MARK: 共用部件

    /// 图形层：一个部位 = 主图形出血到右下 + 点缀圆；两个部位 = 主图形在下、副图形在上，正片叠底。
    /// 孔版再叠一层错位的半调网点。整层单独合成，叠底只在图形之间发生，不会把底色压黑。
    private func glyphLayer(_ pal: BojiPosterPalette, _ seed: BojiPosterSeed, w: CGFloat, h: CGFloat, risograph: Bool) -> some View {
        let gs = glyphs
        let two = gs.count >= 2
        let jx = (seed.unit(1) - 0.5) * w * 0.06
        let jy = (seed.unit(2) - 0.5) * w * 0.05
        // BUILD195 #10：图形缩小（≤ 画面 30%），留更多纸色，看着不累。
        let mainSide = two ? w * 0.70 : w * 0.76
        let main = CGPoint(x: (two ? w * 0.64 : w * 0.70) + jx, y: (two ? h * 0.77 : h * 0.72) + jy)
        let subSide = w * 0.54
        let sub = CGPoint(x: w * 0.80 - jx * 0.5, y: h * 0.40 + jy * 0.5)
        let rotMain = Angle.degrees(seed.degrees(3))
        let rotSub = Angle.degrees(seed.degrees(4))
        let pitch = max(3.2, w * 0.034)
        let misreg = CGSize(width: w * 0.022, height: -w * 0.018)
        let dot = w * 0.2
        let dotAt = CGPoint(x: w * (0.60 + 0.16 * seed.unit(5)), y: h * (0.30 + 0.08 * seed.unit(6)))
        return ZStack(alignment: .topLeading) {
            if two {
                BojiGlyphPrint(glyph: gs[1], color: pal.secondary, rotation: rotSub, ink: risograph ? .halftone(pitch: pitch) : .solid)
                    .frame(width: subSide, height: subSide)
                    .position(sub)
            } else {
                Circle()
                    .fill(pal.secondary)
                    .frame(width: dot, height: dot)
                    .position(dotAt)
            }
            BojiGlyphPrint(glyph: gs[0], color: pal.primary, rotation: rotMain)
                .frame(width: mainSide, height: mainSide)
                .position(main)
                .blendMode(.multiply)
            if risograph {
                BojiGlyphPrint(glyph: gs[0], color: pal.secondary, rotation: rotMain, ink: .halftone(pitch: pitch))
                    .frame(width: mainSide, height: mainSide)
                    .position(main)
                    .offset(misreg)
                    .opacity(0.55)
                    .blendMode(.multiply)
            }
        }
        .frame(width: w, height: h)
        .compositingGroup()
        .allowsHitTesting(false)
    }

    private func headlineStack(size: CGFloat, color: Color) -> some View {
        VStack(alignment: .leading, spacing: -size * 0.12) {
            ForEach(Array(headline.enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(BojiPosterFont.heavy(size))
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.4)
            }
        }
    }

    /// 左下：一道短线 + 「6 个动作 约 55 分钟」，垫一块纸色，压在图形上也看得清。
    private func footerTag(_ pal: BojiPosterPalette, w: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: w * 0.022) {
            Rectangle()
                .fill(pal.text)
                .frame(width: w * 0.12, height: max(2, w * 0.016))
            Text(footer)
                .font(.system(size: max(9, w * 0.06), weight: .bold))
                .foregroundStyle(pal.text)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, w * 0.03)
        .padding(.vertical, w * 0.026)
        .background(pal.ground)
        .padding(.leading, w * 0.04)
        .padding(.bottom, w * 0.05)
    }

    /// BUILD185 #3：彩色 logo 放在小白圆上，深色模式下白圆仍是白色，加一层很淡的阴影。
    private func brandDisc(w: CGFloat) -> some View {
        let disc = max(16, w * 0.13)
        return ZStack {
            Circle().fill(Color.white)
            BojiBrandMark(size: disc * 0.64, style: .adaptive)
                .environment(\.colorScheme, .light)
        }
        .frame(width: disc, height: disc)
        .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
        .accessibilityHidden(true)
    }

    private var bandTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "训练" : trimmed
    }

    private var footer: String {
        var bits: [String] = []
        // BUILD185 #4：不用英文眉题。
        if let moves { bits.append("\(moves) 个动作") }
        if let minutes, minutes > 0 { bits.append("约 \(minutes) 分钟") }
        return bits.isEmpty ? bandTitle : bits.joined(separator: " ")
    }
}

extension BojiPackPoster {
    /// 直接从训练包模板生成封面（读它的动作算肌群、动作数和时长）。
    init(template: ManualPlanTemplate, photo: UIImage? = nil) {
        let movements = BojiPlanPackEngine.movements(from: template)
        var sets: [String: Int] = [:]
        for movement in movements { sets[movement.muscle, default: 0] += max(1, movement.effectiveSets.count) }
        let rest = UserDefaults.standard.object(forKey: "training.rest.seconds") as? Int ?? 60
        self.init(
            packID: template.id,
            title: template.draft.title,
            muscleTag: template.draft.planIntent ?? "",
            muscleSets: sets,
            moves: movements.count,
            minutes: WorkoutDurationEstimate.minutes(movements: movements, defaultRest: rest),
            isPreset: BojiPlanPackEngine.isPreset(template),
            photo: photo
        )
    }
}

/// 训练包列表 / 开始训练面板里的一张封面卡：海报 + 名字一行。点一下 = 加到当天并打开训前准备。
struct TrainingPackTile217: View {
    let pack: ManualPlanTemplate
    let date: Date
    let width: CGFloat
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var size
    @ObservedObject private var covers = BojiPackCoverStore.shared
    @ObservedObject private var styles = BojiPackCoverStyleStore.shared

    var body: some View {
        let _ = covers.revision
        let moves = BojiPlanPackEngine.movements(from: pack).filter(\.valid)
        let sets = moves.reduce(0) { $0 + max(1, $1.effectiveSets.count) }
        let info = "\(moves.count) 个动作  \(sets) 组"
        let family = BojiPackFamily.of(parts: moves.map(\.muscle))
        let palette = family.palette(for: styles.style(for: pack.id), dark: scheme == .dark)
        let photo = covers.image(for: pack.id)
        let large = size.isAccessibilitySize
        return Button {
            BojiHaptics.tick()
            action()
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                Text(pack.draft.title).font(.subheadline.weight(.bold))
                    .lineLimit(large ? nil : 2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(info).font(.caption.weight(.medium).monospacedDigit())
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 20)
            }
            .foregroundStyle(photo == nil ? palette.text : Color.white)
            .padding(12)
            .frame(width: width, alignment: .leading)
            .frame(minHeight: 108, alignment: .topLeading)
            .background {
                if let photo {
                    Image(uiImage: photo).resizable().scaledToFill()
                        .overlay(Color.black.opacity(0.62))
                } else {
                    palette.ground.overlay(alignment: .bottomTrailing) {
                        ZStack {
                            Circle().strokeBorder(palette.primary, lineWidth: 15).frame(width: 82, height: 82)
                            Circle().fill(palette.secondary).frame(width: 24, height: 24).offset(x: -49, y: -17)
                        }
                        .offset(x: 10, y: 47)
                        .opacity(0.82)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(BojiColor.outline, lineWidth: 0.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.bojiTap)
        .accessibilityLabel("\(pack.draft.title)，\(info)")
        .accessibilityHint(ClubDates.key(date) < ClubDates.key(Date())
                            ? "预览并补记到\(ClubDates.label(date))" : "预览\(ClubDates.label(date))的训练包")
    }
}

struct BojiPackPosterCard: View {
    let pack: ManualPlanTemplate
    var width: CGFloat? = 140
    let action: () -> Void
    @ObservedObject private var coverStore = BojiPackCoverStore.shared

    var body: some View {
        let _ = coverStore.revision
        Button {
            BojiHaptics.tick()
            action()
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Group {
                    if let width {
                        BojiPackPoster(template: pack, photo: coverStore.image(for: pack.id))
                            .frame(width: width)
                    } else {
                        BojiPackPoster(template: pack, photo: coverStore.image(for: pack.id))
                            .frame(maxWidth: .infinity)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(BojiColor.outline, lineWidth: 0.5))
                Text(pack.draft.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .lineLimit(1)
                    .frame(width: width, alignment: .leading)
                    .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.bojiTap)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("训练包 \(pack.draft.title)")
        .accessibilityHint("轻点查看训练包")
    }
}


// MARK: - BUILD183 #4：开始训练面板的力量 / 有氧两张大卡（线稿插画）
// BUILD185 #2：开始训练不再强制深色，卡片和线稿都跟随系统浅色 / 深色。

struct B183ModeCard: View {
    enum Art { case barbell, route }
    let title: String
    let subtitle: String
    let art: Art
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button {
            BojiHaptics.tick()
            action()
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                Group {
                    switch art {
                    case .barbell: B183BarbellArt()
                    case .route: B183RouteArt()
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 74)
                Spacer(minLength: 10)
                Text(title)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(subtitle)
                    .font(.system(size: 13))
                    .foregroundStyle(BojiColor.textSecondary)
                    .lineLimit(1)
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 160, alignment: .topLeading)
            .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(BojiColor.outline, lineWidth: 0.5))
            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .buttonStyle(.bojiTap)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
    }
}

/// 杠铃线稿：一根杆 + 两侧三片杠铃片（四色带的颜色从外到内）。
struct B183BarbellArt: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let ink = scheme == .dark ? Color.white.opacity(0.85) : BojiColor.textPrimary.opacity(0.85)
        let mist = Color(red: 0.706, green: 0.776, blue: 0.878)
        let deep = Color(red: 0.475, green: 0.580, blue: 0.722)
        Canvas { ctx, size in
            let midY = size.height / 2
            let w = size.width
            var bar = Path()
            bar.move(to: CGPoint(x: w * 0.06, y: midY))
            bar.addLine(to: CGPoint(x: w * 0.94, y: midY))
            ctx.stroke(bar, with: .color(ink), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
            let plates: [(CGFloat, CGFloat, Color)] = [
                (0.20, 0.86, scheme == .dark ? mist : deep),
                (0.27, 0.66, mist),
                (0.33, 0.46, ink)
            ]
            for (x, hFrac, color) in plates {
                for side in [x, 1 - x] {
                    let h = size.height * hFrac
                    let rect = CGRect(x: w * side - 4, y: midY - h / 2, width: 8, height: h)
                    ctx.stroke(Path(roundedRect: rect, cornerRadius: 3), with: .color(color), lineWidth: 1.6)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// 路线线稿：一条弯曲的跑步路线 + 起点空心圆 + 终点实心圆。
struct B183RouteArt: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let ink = scheme == .dark ? Color.white : BojiColor.textPrimary
        let route = scheme == .dark ? Color(red: 0.706, green: 0.776, blue: 0.878) : Color(red: 0.475, green: 0.580, blue: 0.722)
        Canvas { ctx, size in
            let w = size.width, h = size.height
            var path = Path()
            path.move(to: CGPoint(x: w * 0.10, y: h * 0.80))
            path.addCurve(to: CGPoint(x: w * 0.46, y: h * 0.34), control1: CGPoint(x: w * 0.30, y: h * 0.86), control2: CGPoint(x: w * 0.22, y: h * 0.30))
            path.addCurve(to: CGPoint(x: w * 0.90, y: h * 0.22), control1: CGPoint(x: w * 0.70, y: h * 0.38), control2: CGPoint(x: w * 0.68, y: h * 0.04))
            ctx.stroke(path, with: .color(route), style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
            ctx.stroke(Path(ellipseIn: CGRect(x: w * 0.10 - 5, y: h * 0.80 - 5, width: 10, height: 10)), with: .color(ink.opacity(0.85)), lineWidth: 1.6)
            ctx.fill(Path(ellipseIn: CGRect(x: w * 0.90 - 5, y: h * 0.22 - 5, width: 10, height: 10)), with: .color(ink))
        }
        .accessibilityHidden(true)
    }
}


// MARK: - BUILD188 #7：训练包封面的半调波点

/// 六边形错位排布的点阵，点的半径沿一条斜向渐变由 0 长到最大（半调网点）。
/// 方向、相位都由训练包 id 决定：每个包略有不同，同一个包每次打开都一样（不用 hashValue，它每次启动都会变）。
struct BojiPolkaHalftone: View {
    let seed: UUID
    let dot: Color

    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            guard w > 1, h > 1 else { return }
            let bytes = seed.uuid
            let phase = Double(bytes.0) / 255.0
            // 渐变方向：基准是「往右下」，按 id 在 ±15° 内转一点。
            let baseAngle = atan2(0.75, 0.45)
            let tilt = (Double(bytes.1) / 255.0 - 0.5) * (30.0 * Double.pi / 180.0)
            let dirX = cos(baseAngle + tilt), dirY = sin(baseAngle + tilt)
            let step = Double(w) * 0.083
            let rows = Int(Double(h) / step) + 3
            let cols = Int(Double(w) / step) + 3
            for row in -1..<rows {
                for col in -1..<cols {
                    let x = Double(col) * step + (row % 2 == 0 ? 0 : step / 2) + phase * step * 0.5
                    let y = Double(row) * step
                    // 沿渐变方向的位置 0…1（左上角 ≈ 0，右下角 ≈ 1）。
                    let along = (x / Double(w)) * dirX + (y / Double(h)) * dirY
                    let t = max(0, min(1, along * 1.05 - 0.38))
                    let r = step * 0.06 + step * 0.40 * pow(t, 1.4)
                    guard t > 0, r >= 1.2 else { continue }
                    ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(dot))
                }
            }
        }
        .accessibilityHidden(true)
    }

    /// 点的颜色：底色的同色系，亮底压暗 8%、暗底提亮 9%（对比度高了就成了童装）。深色模式统一雾蓝 10%。
    static func dotColor(on background: Color, dark: Bool) -> Color {
        if dark { return Color(red: 0.71, green: 0.78, blue: 0.88).opacity(0.10) }
        let ui = UIColor(background)
        var hue: CGFloat = 0, sat: CGFloat = 0, bri: CGFloat = 0, alpha: CGFloat = 0
        guard ui.getHue(&hue, saturation: &sat, brightness: &bri, alpha: &alpha) else {
            return Color.black.opacity(0.06)
        }
        let shifted = bri > 0.5 ? max(0, bri - 0.08) : min(1, bri + 0.09)
        return Color(hue: Double(hue), saturation: Double(sat), brightness: Double(shifted))
    }
}


// MARK: - BUILD190：杠铃片 / 票根封面的部件

/// 一片杠铃片：轮缘、两道凸线、三个握把孔、中心轴套和孔；上方写数字和单位。
struct BojiPlateDisc190: View {
    let face: Color
    let rim: Color
    let ink: Color
    let hole: Color
    let number: String
    let unit: String

    var body: some View {
        GeometryReader { geo in
            let d = min(geo.size.width, geo.size.height)
            let r = d / 2
            ZStack {
                Canvas { ctx, size in
                    let c = CGPoint(x: size.width / 2, y: size.height / 2)
                    func circle(_ rr: CGFloat) -> Path {
                        Path(ellipseIn: CGRect(x: c.x - rr, y: c.y - rr, width: rr * 2, height: rr * 2))
                    }
                    ctx.fill(circle(r), with: .color(face))
                    ctx.stroke(circle(r * 0.955), with: .color(rim), lineWidth: r * 0.09)
                    ctx.stroke(circle(r * 0.83), with: .color(ink.opacity(0.22)), lineWidth: max(1, r * 0.012))
                    ctx.stroke(circle(r * 0.40), with: .color(ink.opacity(0.22)), lineWidth: max(1, r * 0.012))
                    // 握把孔在下方和两侧，上方留给数字。
                    for k in 0..<3 {
                        let a = Double(k) * 2 * Double.pi / 3 + Double.pi / 2
                        let mid = CGPoint(x: c.x + CGFloat(cos(a)) * r * 0.62, y: c.y + CGFloat(sin(a)) * r * 0.62)
                        let t = CGAffineTransform(translationX: mid.x, y: mid.y).rotated(by: CGFloat(a + Double.pi / 2))
                        let slot = Path(roundedRect: CGRect(x: -r * 0.17, y: -r * 0.065, width: r * 0.34, height: r * 0.13), cornerRadius: r * 0.065)
                            .applying(t)
                        ctx.fill(slot, with: .color(hole))
                    }
                    ctx.fill(circle(r * 0.24), with: .color(ink.opacity(0.85)))
                    ctx.fill(circle(r * 0.11), with: .color(hole))
                }
                VStack(spacing: -r * 0.02) {
                    Text(number)
                        .font(BojiPosterFont.number(r * 0.3))
                        .foregroundStyle(ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                    Text(unit)
                        .font(BojiPosterFont.heavy(max(7, r * 0.09)))
                        .foregroundStyle(ink.opacity(0.8))
                }
                .frame(width: r * 0.8)
                .offset(y: -r * 0.6)
            }
            .frame(width: d, height: d)
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .accessibilityHidden(true)
    }
}

/// 票面外形：圆角矩形，齿孔那一行左右各挖一个半圆缺口。
struct BojiTicketShape190: Shape {
    var cut: CGFloat
    var notch: CGFloat
    var corner: CGFloat

    func path(in rect: CGRect) -> Path {
        let body = Path(roundedRect: rect, cornerRadius: corner, style: .continuous)
        var holes = Path()
        holes.addEllipse(in: CGRect(x: rect.minX - notch, y: rect.minY + cut - notch, width: notch * 2, height: notch * 2))
        holes.addEllipse(in: CGRect(x: rect.maxX - notch, y: rect.minY + cut - notch, width: notch * 2, height: notch * 2))
        return body.bojiSubtracting(holes)
    }
}

/// 票根上的装饰条码：按训练包 id 固定，每个包不一样。
struct BojiTicketBarcode190: View {
    let seed: BojiPosterSeed
    let color: Color

    var body: some View {
        Canvas { ctx, size in
            let unit = max(0.6, size.width / 56)
            var x: CGFloat = 0
            var i: UInt64 = 11
            while x < size.width {
                let bar = unit * (1 + floor(seed.unit(i) * 3))
                let gap = unit * (1 + floor(seed.unit(i &+ 97) * 2))
                if x + bar > size.width { break }
                ctx.fill(Path(CGRect(x: x, y: 0, width: bar, height: size.height)), with: .color(color))
                x += bar + gap
                i &+= 1
            }
        }
        .accessibilityHidden(true)
    }
}


// MARK: - BUILD195 #10：杠铃片封面的「哑光石墨片 + 一圈彩色轮缘 + 环形压印字」

struct BojiPlateMedallion195: View {
    let rim: Color
    let ring: String
    let number: String
    let unit: String

    var body: some View {
        GeometryReader { geo in
            let d = min(geo.size.width, geo.size.height)
            let r = d / 2
            ZStack {
                Canvas { ctx, size in
                    let c = CGPoint(x: size.width / 2, y: size.height / 2)
                    func circle(_ rr: CGFloat) -> Path { Path(ellipseIn: CGRect(x: c.x - rr, y: c.y - rr, width: rr * 2, height: rr * 2)) }
                    ctx.fill(circle(r), with: .radialGradient(Gradient(colors: [Color(white: 0.30), Color(white: 0.17)]), center: CGPoint(x: c.x - r * 0.25, y: c.y - r * 0.3), startRadius: 0, endRadius: r * 1.2))
                    ctx.stroke(circle(r * 0.94), with: .color(rim), lineWidth: r * 0.1)
                    ctx.stroke(circle(r * 0.86), with: .color(.white.opacity(0.10)), lineWidth: max(1, r * 0.01))
                    ctx.stroke(circle(r * 0.58), with: .color(.white.opacity(0.08)), lineWidth: max(1, r * 0.012))
                    for k in 0..<3 {
                        let a = Double(k) * 2 * Double.pi / 3 + Double.pi / 2
                        let mid = CGPoint(x: c.x + CGFloat(cos(a)) * r * 0.42, y: c.y + CGFloat(sin(a)) * r * 0.42)
                        let t = CGAffineTransform(translationX: mid.x, y: mid.y).rotated(by: CGFloat(a + Double.pi / 2))
                        let slot = Path(roundedRect: CGRect(x: -r * 0.12, y: -r * 0.045, width: r * 0.24, height: r * 0.09), cornerRadius: r * 0.045).applying(t)
                        ctx.fill(slot, with: .color(Color(white: 0.08)))
                    }
                    ctx.fill(circle(r * 0.17), with: .linearGradient(Gradient(colors: [Color(white: 0.85), Color(white: 0.5)]), startPoint: CGPoint(x: c.x, y: c.y - r * 0.17), endPoint: CGPoint(x: c.x, y: c.y + r * 0.17)))
                    ctx.fill(circle(r * 0.08), with: .color(Color(white: 0.08)))
                }
                BojiCircularText(text: ring, radius: r * 0.75, size: r * 0.075, color: .white.opacity(0.55))
                VStack(spacing: -r * 0.02) {
                    Text(number)
                        .font(BojiPosterFont.number(r * 0.32))
                        .foregroundStyle(.white.opacity(0.92))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                    Text(unit)
                        .font(BojiPosterFont.number(max(6, r * 0.075)))
                        .tracking(r * 0.02)
                        .foregroundStyle(rim)
                }
                .frame(width: r * 0.7)
                .offset(y: r * 0.02)
                .shadow(color: .black.opacity(0.6), radius: 0, y: -0.6)
            }
            .frame(width: d, height: d)
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .accessibilityHidden(true)
    }
}

/// 横放票面：圆角矩形，票根那一列上下各挖一个半圆缺口。
struct BojiTicketSideShape195: Shape {
    var stubAt: CGFloat
    var notch: CGFloat
    var corner: CGFloat

    func path(in rect: CGRect) -> Path {
        let body = Path(roundedRect: rect, cornerRadius: corner, style: .continuous)
        var holes = Path()
        holes.addEllipse(in: CGRect(x: rect.minX + stubAt - notch, y: rect.minY - notch, width: notch * 2, height: notch * 2))
        holes.addEllipse(in: CGRect(x: rect.minX + stubAt - notch, y: rect.maxY - notch, width: notch * 2, height: notch * 2))
        return body.bojiSubtracting(holes)
    }
}

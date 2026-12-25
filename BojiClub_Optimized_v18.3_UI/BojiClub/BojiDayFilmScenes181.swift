import SwiftUI
import UIKit

// MARK: - BUILD181 · 新手短片「薄肌的一天」：9 个场景
//
// 每一幕都是「时间 → 画面」的纯函数：不用 withAnimation，不存动画状态。
// 这样暂停、跳过、掉帧、减弱动态效果（直接取某一刻的静帧）都不会错位。
// 设计尺寸按 390×844 写，用 u 等比缩放；位置按屏幕比例摆，适配所有 iPhone / iPad。

/// 时间曲线工具（放在命名空间里，避免和别的文件里的全局函数重名）。
enum BF {
    static func clamp(_ x: Double) -> Double { min(1, max(0, x)) }
    /// t 在 [a, b] 里走到哪了（0…1）。
    static func span(_ t: Double, _ a: Double, _ b: Double) -> Double {
        guard b > a else { return t >= b ? 1 : 0 }
        return clamp((t - a) / (b - a))
    }
    static func eOut(_ x: Double) -> Double { let p = 1 - clamp(x); return 1 - p * p * p }
    static func eInOut(_ x: Double) -> Double {
        let v = clamp(x)
        return v < 0.5 ? 4 * v * v * v : 1 - pow(-2 * v + 2, 3) / 2
    }
    /// 带一点回弹的出场。
    static func back(_ x: Double) -> Double {
        let v = clamp(x)
        let c1 = 1.70158, c3 = c1 + 1
        return 1 + c3 * pow(v - 1, 3) + c1 * pow(v - 1, 2)
    }
    /// 在 [a, b] 里显示，两头各淡入淡出 fade 秒。
    static func window(_ t: Double, _ a: Double, _ b: Double, fade: Double = 0.3) -> Double {
        span(t, a, a + fade) * (1 - span(t, b - fade, b))
    }
    static func mix(_ a: CGFloat, _ b: CGFloat, _ p: Double) -> CGFloat { a + (b - a) * CGFloat(p) }
    /// 120 BPM 的拍子脉冲：每拍开头 1，迅速落到 0。
    static func beat(_ t: Double) -> Double {
        let phase = (t * 2).truncatingRemainder(dividingBy: 1)
        return max(0, 1 - phase * 3)
    }
}

/// 一帧需要的全部信息。
struct BojiFilmFrame {
    let t: Double
    let size: CGSize
    let safeTop: CGFloat
    let safeBottom: CGFloat
    let content: BojiDayFilmContent

    var u: CGFloat { max(0.78, min(1.25, min(size.width / 390, size.height / 844))) }
    var w: CGFloat { size.width }
    var h: CGFloat { size.height }
    func x(_ p: CGFloat) -> CGFloat { size.width * p }
    func y(_ p: CGFloat) -> CGFloat { size.height * p }
}

// MARK: 共用小件

/// 每一幕左上角的时间戳：细体大数字 + 一行小字。
struct BojiFilmStamp: View {
    let time: String
    let label: String
    let dark: Bool
    let f: BojiFilmFrame
    let appear: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 2 * f.u) {
            Text(time)
                .font(.system(size: 54 * f.u, weight: .ultraLight).monospacedDigit())
                .tracking(-1)
            Text(label)
                .font(.system(size: 15 * f.u, weight: .medium))
                .opacity(0.62)
        }
        .foregroundStyle(dark ? Color.white : BojiFilmPalette.ink)
        .opacity(appear)
        .offset(y: 12 * f.u * CGFloat(1 - appear))
        .padding(.leading, 28 * f.u)
        // 顶部留给进度条和静音 / 跳过按钮（约 56pt）。
        .padding(.top, f.safeTop + 66 * f.u)
        .frame(width: f.w, height: f.h, alignment: .topLeading)
        .accessibilityHidden(true)
    }
}

/// 抠图贴纸：透明 PNG 外面描一圈白边 + 柔和投影（和 App 里餐食贴纸同一种质感）。
struct BojiFilmSticker: View {
    let name: String
    let width: CGFloat
    var outline: Double = 1

    var body: some View {
        let border = width * 0.035 * CGFloat(outline)
        ZStack {
            ForEach(0..<8, id: \.self) { i in
                let angle = Double(i) * .pi / 4
                Image(name)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(Color.white)
                    .offset(x: CGFloat(cos(angle)) * border, y: CGFloat(sin(angle)) * border)
            }
            Image(name).resizable().scaledToFit()
        }
        .frame(width: width)
        .compositingGroup()
        .shadow(color: .black.opacity(0.18 * outline), radius: width * 0.05, y: width * 0.035)
    }
}

/// 对勾。
struct BojiFilmCheck: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX + r.width * 0.12, y: r.minY + r.height * 0.55))
        p.addLine(to: CGPoint(x: r.minX + r.width * 0.42, y: r.minY + r.height * 0.84))
        p.addLine(to: CGPoint(x: r.minX + r.width * 0.92, y: r.minY + r.height * 0.18))
        return p
    }
}

/// 便签条（冰箱门 / 贴纸下面的热量）。
struct BojiFilmNote: View {
    let text: String
    let u: CGFloat
    var body: some View {
        Text(text)
            .font(.system(size: 12 * u, weight: .semibold, design: .rounded).monospacedDigit())
            .foregroundStyle(Color(red: 0.25, green: 0.24, blue: 0.22))
            .padding(.horizontal, 9 * u)
            .padding(.vertical, 4 * u)
            .background(Color(red: 1.0, green: 0.94, blue: 0.66))
            .shadow(color: .black.opacity(0.12), radius: 1.5, y: 1.5)
    }
}

// MARK: 0 开场（0–3s）：logo 一块块拼出来，然后是你的名字

struct BojiFilmOpening: View {
    let f: BojiFilmFrame

    static func logo(_ t: Double) -> BojiLogoAssemblyState {
        BojiLogoAssemblyState(
            stem: CGFloat(BF.eOut(BF.span(t, 0.15, 0.75))),
            bowl: CGFloat(BF.eOut(BF.span(t, 0.40, 1.20))),
            ribbon: CGFloat(BF.eOut(BF.span(t, 0.85, 1.35))),
            cap: CGFloat(BF.back(BF.span(t, 1.10, 1.60))),
            shine: CGFloat(BF.span(t, 1.75, 2.45))
        )
    }

    var body: some View {
        let t = f.t, u = f.u
        let name = BF.eOut(BF.span(t, 0.9, 1.6))
        let push = BF.eInOut(BF.span(t, 2.5, 3.4))
        ZStack {
            BojiFilmPalette.night
            RadialGradient(colors: [f.content.accent.opacity(0.30 * BF.span(t, 0.6, 2.0)), .clear],
                           center: .center, startRadius: 0, endRadius: 300 * u)
            VStack(spacing: 28 * u) {
                BojiLogoAssembly(state: Self.logo(t))
                    .environment(\.colorScheme, .dark)
                    .frame(width: 108 * u)
                VStack(spacing: 10 * u) {
                    Text(f.content.nickname)
                        .font(.system(size: 36 * u, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .opacity(name)
                        .offset(y: 12 * u * CGFloat(1 - name))
                    Text("BOJI CLUB")
                        .font(.system(size: 12 * u, weight: .semibold))
                        .tracking(6 * u)
                        .foregroundStyle(.white.opacity(0.5))
                        .opacity(BF.span(t, 1.5, 2.1))
                }
                .padding(.horizontal, 32 * u)
            }
            .scaleEffect(1 + 0.12 * CGFloat(push))
            .opacity(1 - 0.7 * push)
        }
        .frame(width: f.w, height: f.h)
    }
}

// MARK: 1 早上（3–9s）：今天练什么已经排好了；AI 计划 / 训练包 / 有氧 三张卡扇形展开，落在一张上

struct BojiFilmMorning: View {
    let f: BojiFilmFrame

    private struct Source { let symbol: String; let title: String; let detail: String }
    private let sources = [
        Source(symbol: "square.stack.3d.up.fill", title: "训练包", detail: "一键开练"),
        Source(symbol: "sparkles", title: "AI 计划", detail: "按目标排好"),
        Source(symbol: "figure.run", title: "有氧", detail: "跑步、单车")
    ]

    var body: some View {
        let lt = f.t - 3.0, u = f.u
        let sun = BF.eOut(BF.span(lt, 0, 3.2))
        let card = BF.eOut(BF.span(lt, 0.3, 1.1))
        ZStack {
            LinearGradient(colors: [Color(red: 1.0, green: 0.86, blue: 0.74), Color(red: 1.0, green: 0.955, blue: 0.91), Color(red: 0.965, green: 0.95, blue: 0.925)],
                           startPoint: .top, endPoint: .bottom)
            // 日出
            Circle()
                .fill(RadialGradient(colors: [Color(red: 1.0, green: 0.80, blue: 0.48), Color(red: 1.0, green: 0.62, blue: 0.36).opacity(0.0)],
                                     center: .center, startRadius: 0, endRadius: 170 * u))
                .frame(width: 340 * u, height: 340 * u)
                .position(x: f.x(0.78), y: BF.mix(f.y(0.48), f.y(0.235), sun))
            Circle()
                .fill(Color(red: 1.0, green: 0.74, blue: 0.42))
                .frame(width: 92 * u, height: 92 * u)
                .position(x: f.x(0.78), y: BF.mix(f.y(0.48), f.y(0.235), sun))

            BojiFilmStamp(time: "07:30", label: "早上好", dark: false, f: f, appear: BF.span(lt, 0.1, 0.6))

            todayCard
                .frame(width: f.w - 56 * u)
                .opacity(card)
                .offset(y: 26 * u * CGFloat(1 - card))
                .position(x: f.w / 2, y: f.y(0.445))

            ForEach(0..<3, id: \.self) { i in sourceCard(i, lt: lt) }
                .position(x: f.w / 2, y: f.y(0.69))
        }
        .frame(width: f.w, height: f.h)
    }

    private var todayCard: some View {
        let u: CGFloat = f.u
        let c = f.content
        let shape = RoundedRectangle(cornerRadius: 28 * u, style: .continuous)
        let summaryText = "\(c.moveCount) 个动作  \(c.setCount) 组  约 \(c.minutes) 分钟"
        return VStack(alignment: .leading, spacing: 10 * u) {
            todayCardHeader
            Text(c.workoutTitle)
                .font(.system(size: 32 * u, weight: .semibold))
                .foregroundStyle(BojiFilmPalette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(summaryText)
                .font(.system(size: 14 * u, weight: .medium).monospacedDigit())
                .foregroundStyle(BojiFilmPalette.ink.opacity(0.6))
            todayCardMoves
        }
        .padding(22 * u)
        .background(.ultraThinMaterial, in: shape)
        .background(Color.white.opacity(0.45), in: shape)
        .overlay(shape.strokeBorder(Color.white.opacity(0.8), lineWidth: 1))
        .shadow(color: Color(red: 0.55, green: 0.35, blue: 0.2).opacity(0.14), radius: 24 * u, y: 12 * u)
        .environment(\.colorScheme, .light)
    }

    private var todayCardHeader: some View {
        let u: CGFloat = f.u
        return HStack(spacing: 8 * u) {
            BojiBrandMark(size: 18 * u).environment(\.colorScheme, .light)
            Text(f.content.workoutDay)
                .font(.system(size: 13 * u, weight: .semibold))
                .foregroundStyle(BojiFilmPalette.ink.opacity(0.55))
            Spacer()
            Text("第 1 练")
                .font(.system(size: 11 * u, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 9 * u)
                .padding(.vertical, 4 * u)
                .background(BojiFilmPalette.ink, in: Capsule())
        }
    }

    private var todayCardMoves: some View {
        let u: CGFloat = f.u
        let items: [String] = Array(f.content.moves.prefix(3))
        return HStack(spacing: 6 * u) {
            ForEach(items.indices, id: \.self) { index in
                todayCardMoveChip(items[index])
            }
        }
    }

    private func todayCardMoveChip(_ move: String) -> some View {
        let u: CGFloat = f.u
        return Text(move)
            .font(.system(size: 12 * u, weight: .medium))
            .foregroundStyle(BojiFilmPalette.ink.opacity(0.75))
            .lineLimit(1)
            .padding(.horizontal, 10 * u)
            .padding(.vertical, 5 * u)
            .background(Color.white.opacity(0.7), in: Capsule())
    }

    private func sourceCardBox(_ i: Int, chosen: Bool) -> some View {
        let u = f.u
        let s = sources[i]
        return VStack(alignment: .leading, spacing: 6 * u) {
            Image(systemName: s.symbol)
                .font(.system(size: 18 * u, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(chosen ? f.content.accent : BojiFilmPalette.ink.opacity(0.7))
            Spacer(minLength: 0)
            Text(s.title).font(.system(size: 15 * u, weight: .semibold)).foregroundStyle(BojiFilmPalette.ink)
            Text(s.detail).font(.system(size: 11 * u)).foregroundStyle(BojiFilmPalette.ink.opacity(0.55))
        }
        .padding(14 * u)
        .frame(width: 106 * u, height: 126 * u, alignment: .topLeading)
        .background(Color.white.opacity(0.92), in: RoundedRectangle(cornerRadius: 20 * u, style: .continuous))
    }

    private func sourceCard(_ i: Int, lt: Double) -> some View {
        let u = f.u
        let spread = BF.back(BF.span(lt, 2.6, 3.5))
        let pick = BF.eOut(BF.span(lt, 4.4, 4.9))
        let chosen = i == 1
        let dx: CGFloat = CGFloat(i - 1) * 116 * u * CGFloat(spread)
        let rot = Double(i - 1) * 8 * spread
        let appear = BF.span(lt, 2.55, 2.9)
        let scale: CGFloat = chosen ? 1 + 0.08 * CGFloat(pick) : 1 - 0.06 * CGFloat(pick)
        return sourceCardBox(i, chosen: chosen)
        .overlay(alignment: .topTrailing) {
            if chosen {
                ZStack {
                    Circle().fill(f.content.accent)
                    BojiFilmCheck().trim(from: 0, to: CGFloat(BF.span(lt, 4.45, 4.75)))
                        .stroke(Color.white, style: StrokeStyle(lineWidth: 2.2 * u, lineCap: .round, lineJoin: .round))
                        .frame(width: 11 * u, height: 11 * u)
                }
                .frame(width: 24 * u, height: 24 * u)
                .scaleEffect(CGFloat(BF.back(BF.span(lt, 4.4, 4.7))))
                .offset(x: 7 * u, y: -7 * u)
            }
        }
        .shadow(color: .black.opacity(0.08 + (chosen ? 0.06 * pick : 0)), radius: 14 * u, y: 8 * u)
        .scaleEffect(scale * (0.85 + 0.15 * CGFloat(spread)))
        .rotationEffect(.degrees(chosen ? 0 : rot * (1 - 0.4 * pick)))
        .offset(x: dx, y: chosen ? -12 * u * CGFloat(pick) : 6 * u * CGFloat(pick))
        .opacity(appear * (chosen ? 1 : 1 - 0.45 * pick))
        .zIndex(chosen ? 1 : 0)
    }
}

// MARK: 2 早餐（9–15s）：取景 → 咔嚓 → 食物被抠成贴纸 → 热量数字滚出来

struct BojiFilmBreakfast: View {
    let f: BojiFilmFrame

    var body: some View {
        let lt = f.t - 9.0, u = f.u
        let close = BF.eOut(BF.span(lt, 0.1, 0.8))
        let photoFade = 1 - BF.span(lt, 1.2, 1.8)
        let flash = lt >= 1.0 ? 1 - BF.span(lt, 1.0, 1.4) : 0
        let apple = lt < 1.4 ? 0.86 : 0.86 + 0.14 * BF.back(BF.span(lt, 1.4, 1.85))
        let shake = lt < 2.3 ? 0.86 : 0.86 + 0.14 * BF.back(BF.span(lt, 2.3, 2.75))
        let outline = BF.span(lt, 1.3, 1.7)
        let kcal = Int((275 * BF.eOut(BF.span(lt, 2.9, 3.9))).rounded())
        let photoSize = CGSize(width: 272 * u, height: 318 * u)
        ZStack {
            LinearGradient(colors: [Color(red: 0.975, green: 0.96, blue: 0.935), Color(red: 0.93, green: 0.905, blue: 0.865)], startPoint: .top, endPoint: .bottom)
            BojiFilmStamp(time: "08:10", label: "早餐", dark: false, f: f, appear: BF.span(lt, 0.1, 0.6))

            // 「照片」：木桌暖色 + 一只白盘子。拍完后照片淡掉，只剩抠出来的贴纸。
            ZStack {
                LinearGradient(colors: [Color(red: 0.84, green: 0.70, blue: 0.55), Color(red: 0.66, green: 0.51, blue: 0.39)], startPoint: .topLeading, endPoint: .bottomTrailing)
                Ellipse()
                    .fill(Color(white: 0.97))
                    .frame(width: 236 * u, height: 150 * u)
                    .shadow(color: .black.opacity(0.22), radius: 12 * u, y: 8 * u)
                    .offset(y: 54 * u)
            }
            .frame(width: photoSize.width, height: photoSize.height)
            .clipShape(RoundedRectangle(cornerRadius: 30 * u, style: .continuous))
            .opacity(photoFade)
            .position(x: f.w / 2, y: f.y(0.44))

            BojiFilmSticker(name: "BojiPieceApple", width: 132 * u, outline: outline)
                .scaleEffect(CGFloat(apple))
                .rotationEffect(.degrees(-6 * outline))
                .position(x: f.w / 2 - 52 * u, y: f.y(0.44) + 34 * u)
            BojiFilmSticker(name: "BojiPieceShaker", width: 92 * u, outline: outline)
                .scaleEffect(CGFloat(shake))
                .rotationEffect(.degrees(7 * outline))
                .position(x: f.w / 2 + 66 * u, y: f.y(0.44) + 4 * u)

            // 取景框四角收拢
            viewfinder(size: CGSize(width: photoSize.width + 60 * u * CGFloat(1 - close), height: photoSize.height + 60 * u * CGFloat(1 - close)))
                .opacity(BF.window(lt, 0.05, 1.15, fade: 0.2))
                .position(x: f.w / 2, y: f.y(0.44))

            Color.white.opacity(0.9 * flash).allowsHitTesting(false)

            // 识别结果
            VStack(spacing: 10 * u) {
                HStack(spacing: 6 * u) {
                    Image(systemName: "sparkles").font(.system(size: 11 * u, weight: .bold))
                    Text("早餐  苹果 + 蛋白奶昔").font(.system(size: 13 * u, weight: .semibold))
                }
                .foregroundStyle(BojiFilmPalette.ink.opacity(0.7))
                .padding(.horizontal, 12 * u).padding(.vertical, 6 * u)
                .background(Color.white.opacity(0.75), in: Capsule())
                .opacity(BF.span(lt, 2.8, 3.1))
                HStack(alignment: .firstTextBaseline, spacing: 4 * u) {
                    Text("\(kcal)")
                        .font(.system(size: 54 * u, weight: .semibold, design: .serif).monospacedDigit())
                    Text("kcal").font(.system(size: 16 * u, weight: .medium)).opacity(0.55)
                }
                .foregroundStyle(BojiFilmPalette.ink)
                .opacity(BF.span(lt, 2.9, 3.2))
                Text("蛋白 25g  碳水 31g  脂肪 4g")
                    .font(.system(size: 14 * u, weight: .medium).monospacedDigit())
                    .foregroundStyle(BojiFilmPalette.ink.opacity(0.6))
                    .opacity(BF.span(lt, 3.5, 4.0))
            }
            .position(x: f.w / 2, y: f.y(0.72))
        }
        .frame(width: f.w, height: f.h)
    }

    private func viewfinder(size: CGSize) -> some View {
        let l = 30 * f.u
        return Path { p in
            let w = size.width, h = size.height
            let corners: [(CGPoint, CGFloat, CGFloat)] = [(CGPoint(x: 0, y: 0), 1, 1), (CGPoint(x: w, y: 0), -1, 1), (CGPoint(x: 0, y: h), 1, -1), (CGPoint(x: w, y: h), -1, -1)]
            for (c, dx, dy) in corners {
                p.move(to: CGPoint(x: c.x, y: c.y + dy * l))
                p.addLine(to: c)
                p.addLine(to: CGPoint(x: c.x + dx * l, y: c.y))
            }
        }
        .stroke(Color.white, style: StrokeStyle(lineWidth: 3 * f.u, lineCap: .round, lineJoin: .round))
        .frame(width: size.width, height: size.height)
        .shadow(color: .black.opacity(0.25), radius: 4)
    }
}

// MARK: 3 健身房（15–29s）：打勾、休息、手表自动记组、耳机看跑姿

struct BojiFilmGym: View {
    let f: BojiFilmFrame

    var body: some View {
        let lt = f.t - 15.0
        let accent = f.content.accent
        ZStack {
            Color(red: 0.067, green: 0.071, blue: 0.086)
            RadialGradient(colors: [Color.white.opacity(0.07), .clear], center: UnitPoint(x: 0.5, y: 0.0), startRadius: 0, endRadius: f.h * 0.7)
            // 镜头切换时整个画面跟着拍子轻轻「呼吸」一下
            accent.opacity(0.05 * BF.beat(lt)).blendMode(.plusLighter)
            BojiFilmStamp(time: "19:00", label: "健身房", dark: true, f: f, appear: BF.span(lt, 0.1, 0.6))

            if lt < 5.0 { sets(lt).opacity(1 - BF.span(lt, 4.5, 4.9)) }
            if lt > 4.5, lt < 7.2 { rest(lt).opacity(BF.window(lt, 4.6, 7.0)) }
            if lt > 6.5, lt < 10.9 { watch(lt).opacity(BF.window(lt, 6.6, 10.7)) }
            if lt > 10.3 { run(lt).opacity(BF.span(lt, 10.4, 10.8)) }
        }
        .frame(width: f.w, height: f.h)
    }

    // A. 三组依次打勾，背后的大数字跟着跳
    private func sets(_ lt: Double) -> some View {
        let u = f.u, accent = f.content.accent
        let done = (0..<3).filter { lt >= 2.0 + Double($0) }.count
        let last = 2.0 + Double(max(0, done - 1))
        let punch = done == 0 ? 0 : 1 - BF.span(lt, last, last + 0.45)
        let enter = BF.eOut(BF.span(lt, 0.2, 0.8))
        return ZStack {
            // 大数字放在时间戳右边、压在卡片上沿后面露出一截（放正中会被卡片整个挡住）。
            Text(done == 0 ? "" : "\(done)")
                .font(.system(size: 230 * u, weight: .black, design: .rounded).monospacedDigit())
                .foregroundStyle(accent.opacity(0.22))
                .scaleEffect(1 + 0.12 * CGFloat(punch))
                .position(x: f.x(0.74), y: f.y(0.29))
            VStack(alignment: .leading, spacing: 8 * u) {
                HStack(alignment: .firstTextBaseline) {
                    Text(f.content.firstMove)
                        .font(.system(size: 22 * u, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1).minimumScaleFactor(0.7)
                    Spacer()
                    Text("\(done) / 3 组")
                        .font(.system(size: 13 * u, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.5))
                }
                .padding(.horizontal, 6 * u)
                .padding(.bottom, 4 * u)
                ForEach(0..<3, id: \.self) { i in row(i, lt: lt) }
            }
            .padding(16 * u)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 26 * u, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 26 * u, style: .continuous).strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
            .frame(width: f.w - 48 * u)
            .opacity(enter)
            .offset(y: 30 * u * CGFloat(1 - enter))
            .position(x: f.w / 2, y: f.y(0.535))
        }
    }

    private func row(_ i: Int, lt: Double) -> some View {
        let u = f.u, accent = f.content.accent
        let at = 2.0 + Double(i)
        let fill = BF.back(BF.span(lt, at, at + 0.3))
        let tick = BF.span(lt, at + 0.05, at + 0.32)
        let glow = BF.span(lt, at, at + 0.3)
        return HStack(spacing: 14 * u) {
            Text("\(i + 1)")
                .font(.system(size: 15 * u, weight: .bold).monospacedDigit())
                .foregroundStyle(.white.opacity(0.45))
                .frame(width: 20 * u)
            Text(f.content.firstMoveLoad)
                .font(.system(size: 20 * u, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(.white)
            Spacer()
            ZStack {
                Circle().strokeBorder(Color.white.opacity(0.28), lineWidth: 1.5 * u)
                Circle().fill(accent).scaleEffect(CGFloat(fill))
                BojiFilmCheck().trim(from: 0, to: CGFloat(tick))
                    .stroke(Color.white, style: StrokeStyle(lineWidth: 2.6 * u, lineCap: .round, lineJoin: .round))
                    .frame(width: 14 * u, height: 14 * u)
            }
            .frame(width: 30 * u, height: 30 * u)
        }
        .padding(.horizontal, 16 * u)
        .frame(height: 56 * u)
        .background(accent.opacity(0.16 * glow), in: RoundedRectangle(cornerRadius: 16 * u, style: .continuous))
    }

    // B. 智能休息：环在收拢，秒数在倒数
    private func rest(_ lt: Double) -> some View {
        let u = f.u, accent = f.content.accent
        let p = BF.span(lt, 4.8, 6.6)
        let seconds = Int((90 * (1 - p)).rounded(.up))
        return ZStack {
            Circle().stroke(Color.white.opacity(0.10), lineWidth: 12 * u)
            Circle()
                .trim(from: 0, to: CGFloat(1 - p))
                .stroke(accent, style: StrokeStyle(lineWidth: 12 * u, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: accent.opacity(0.6), radius: 10 * u)
            VStack(spacing: 4 * u) {
                Text("休息").font(.system(size: 14 * u, weight: .medium)).foregroundStyle(.white.opacity(0.55))
                Text(seconds >= 60 ? "1′\(String(format: "%02d", seconds - 60))″" : "\(seconds)″")
                    .font(.system(size: 48 * u, weight: .light, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                Text("按这组的强度算好的").font(.system(size: 12 * u)).foregroundStyle(.white.opacity(0.45))
            }
        }
        .frame(width: 212 * u, height: 212 * u)
        .position(x: f.w / 2, y: f.y(0.47))
    }

    // C. Apple Watch：心率在跳，第 3 组自动记下
    private func watch(_ lt: Double) -> some View {
        let u = f.u
        let bpm = 118 + Int((24 * BF.eOut(BF.span(lt, 6.8, 9.2))).rounded())
        let toast = BF.back(BF.span(lt, 8.2, 8.6))
        let pulse = BF.beat(lt)
        let metal = LinearGradient(colors: [Color(white: 0.42), Color(white: 0.20)], startPoint: .topLeading, endPoint: .bottomTrailing)
        return VStack(spacing: 26 * u) {
            ZStack {
                RoundedRectangle(cornerRadius: 30 * u, style: .continuous)
                    .fill(Color(white: 0.14))
                    .frame(width: 118 * u, height: 330 * u)
                RoundedRectangle(cornerRadius: 50 * u, style: .continuous)
                    .fill(metal)
                    .frame(width: 162 * u, height: 196 * u)
                    .shadow(color: .black.opacity(0.5), radius: 20 * u, y: 10 * u)
                Capsule().fill(metal).frame(width: 11 * u, height: 34 * u).offset(x: 85 * u, y: -28 * u)
                Capsule().fill(Color(white: 0.3)).frame(width: 6 * u, height: 44 * u).offset(x: 83 * u, y: 32 * u)
                RoundedRectangle(cornerRadius: 42 * u, style: .continuous)
                    .fill(Color.black)
                    .frame(width: 146 * u, height: 180 * u)
                VStack(spacing: 2 * u) {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 22 * u))
                        .foregroundStyle(Color(red: 1.0, green: 0.27, blue: 0.33))
                        .scaleEffect(1 + 0.16 * CGFloat(pulse))
                    Text("\(bpm)")
                        .font(.system(size: 46 * u, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white)
                    Text("BPM").font(.system(size: 11 * u, weight: .bold)).foregroundStyle(Color(red: 1.0, green: 0.27, blue: 0.33))
                }
                .offset(y: -14 * u)
                VStack(spacing: 1 * u) {
                    HStack(spacing: 4 * u) {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 12 * u, weight: .bold))
                        Text("第 3 组").font(.system(size: 13 * u, weight: .bold))
                    }
                    Text("已自动记录").font(.system(size: 10 * u, weight: .medium)).opacity(0.85)
                }
                .foregroundStyle(Color(red: 0.06, green: 0.18, blue: 0.10))
                .padding(.horizontal, 12 * u).padding(.vertical, 6 * u)
                .background(Color(red: 0.55, green: 0.92, blue: 0.55), in: Capsule())
                .scaleEffect(CGFloat(0.6 + 0.4 * toast))
                .opacity(BF.span(lt, 8.2, 8.4))
                .offset(y: 58 * u)
            }
            .frame(height: 330 * u)
            Text(f.content.watchPaired ? "你的 Apple Watch 在帮你数" : "戴上 Apple Watch，组数自己记")
                .font(.system(size: 14 * u, weight: .medium))
                .foregroundStyle(.white.opacity(0.6))
                .opacity(BF.span(lt, 7.2, 7.6))
        }
        .position(x: f.w / 2, y: f.y(0.50))
    }

    // D. 跑步：路线一笔画出来，耳机提醒「抬头」
    static func routePoint(_ s: Double, in rect: CGRect) -> CGPoint {
        let x = 0.08 + 0.84 * s
        let y = 0.62 + 0.20 * sin(s * 2.3 * .pi + 0.5) - 0.24 * s
        return CGPoint(x: rect.minX + rect.width * CGFloat(x), y: rect.minY + rect.height * CGFloat(y))
    }

    private func run(_ lt: Double) -> some View {
        let u = f.u, accent = f.content.accent
        let rect = CGRect(x: 20 * u, y: f.y(0.28), width: f.w - 40 * u, height: f.y(0.34))
        let p = BF.eInOut(BF.span(lt, 10.6, 13.8))
        let head = Self.routePoint(p, in: rect)
        let bubble = BF.back(BF.span(lt, 11.8, 12.2))
        let route = Path { path in
            let steps = max(2, Int(80 * p))
            path.move(to: Self.routePoint(0, in: rect))
            for k in 1...steps { path.addLine(to: Self.routePoint(p * Double(k) / Double(steps), in: rect)) }
        }
        return ZStack {
            Canvas { ctx, _ in
                var x = rect.minX
                while x <= rect.maxX {
                    ctx.stroke(Path { $0.move(to: CGPoint(x: x, y: rect.minY)); $0.addLine(to: CGPoint(x: x, y: rect.maxY)) }, with: .color(.white.opacity(0.05)), lineWidth: 1)
                    x += 30 * u
                }
                var y = rect.minY
                while y <= rect.maxY {
                    ctx.stroke(Path { $0.move(to: CGPoint(x: rect.minX, y: y)); $0.addLine(to: CGPoint(x: rect.maxX, y: y)) }, with: .color(.white.opacity(0.05)), lineWidth: 1)
                    y += 30 * u
                }
            }
            route
                .stroke(accent, style: StrokeStyle(lineWidth: 5 * u, lineCap: .round, lineJoin: .round))
                .shadow(color: accent.opacity(0.8), radius: 8 * u)
            Circle().fill(Color.white).frame(width: 14 * u, height: 14 * u)
                .overlay(Circle().stroke(accent, lineWidth: 3 * u))
                .shadow(color: accent, radius: 10 * u)
                .position(head)
            HStack(spacing: 8 * u) {
                Image(systemName: "airpodspro").font(.system(size: 34 * u, weight: .regular))
                Image(systemName: "wave.3.right", variableValue: BF.beat(lt * 0.5 + 0.3))
                    .font(.system(size: 18 * u, weight: .semibold))
            }
            .foregroundStyle(.white.opacity(0.9))
            .position(x: f.x(0.76), y: f.y(0.24))
            HStack(spacing: 8 * u) {
                Image(systemName: "figure.run").font(.system(size: 15 * u, weight: .semibold)).foregroundStyle(accent)
                Text("抬头，肩膀放松").font(.system(size: 16 * u, weight: .semibold)).foregroundStyle(.white)
            }
            .padding(.horizontal, 18 * u).frame(height: 46 * u)
            .background(Color.white.opacity(0.12), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
            .scaleEffect(CGFloat(0.7 + 0.3 * bubble))
            .opacity(BF.span(lt, 11.8, 12.0))
            .position(x: f.w / 2, y: f.y(0.69))
            Text(String(format: "%.1f km", 3.2 * p) + "   配速 5′42″")
                .font(.system(size: 14 * u, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.55))
                .position(x: f.w / 2, y: f.y(0.765))
        }
    }
}

// MARK: 4 晚饭（29–33s）：晚餐贴纸「啪」地贴上冰箱门

struct BojiFilmFridge: View {
    let f: BojiFilmFrame

    var body: some View {
        let lt = f.t - 29.0, u = f.u
        let fly = BF.eOut(BF.span(lt, 0.6, 1.2))
        let squash = lt < 1.2 ? 0 : 1 - BF.span(lt, 1.2, 1.5)
        let polaroid = BF.back(BF.span(lt, 2.0, 2.35))
        let hand: (CGFloat) -> Font = { .custom("ZCOOLKuaiLe-Regular", size: $0) }
        ZStack {
            LinearGradient(colors: [Color(red: 0.975, green: 0.97, blue: 0.955), Color(red: 0.915, green: 0.91, blue: 0.89)], startPoint: .top, endPoint: .bottom)
            // 冷冻室分缝 + 镀铬把手
            Rectangle().fill(Color.black.opacity(0.08)).frame(height: 1.5).position(x: f.w / 2, y: f.y(0.30))
            VStack(spacing: f.y(0.06)) {
                Capsule().fill(LinearGradient(colors: [Color(white: 0.99), Color(white: 0.70), Color(white: 0.93)], startPoint: .leading, endPoint: .trailing))
                    .frame(width: 9 * u, height: f.y(0.09))
                Capsule().fill(LinearGradient(colors: [Color(white: 0.99), Color(white: 0.70), Color(white: 0.93)], startPoint: .leading, endPoint: .trailing))
                    .frame(width: 9 * u, height: f.y(0.24))
            }
            .shadow(color: .black.opacity(0.18), radius: 2, x: 1, y: 1)
            .position(x: f.w - 22 * u, y: f.y(0.42))
            BojiFilmStamp(time: "20:00", label: "晚饭", dark: false, f: f, appear: BF.span(lt, 0.1, 0.5))

            // 早上的两张贴纸已经在门上
            VStack(spacing: 6 * u) {
                BojiFilmSticker(name: "BojiPieceApple", width: 88 * u)
                BojiFilmNote(text: "早餐 275", u: u).rotationEffect(.degrees(3))
            }
            .rotationEffect(.degrees(-8))
            .position(x: f.x(0.28), y: f.y(0.44))
            BojiFilmSticker(name: "BojiPieceShaker", width: 62 * u)
                .rotationEffect(.degrees(8))
                .position(x: f.x(0.52), y: f.y(0.41))

            // 晚餐从下面飞上来，贴上去时压扁一下
            VStack(spacing: 8 * u) {
                BojiFilmDinnerPlate(size: 150 * u)
                BojiFilmNote(text: "晚餐 620", u: u).rotationEffect(.degrees(-3)).opacity(BF.span(lt, 1.5, 1.7))
            }
            .scaleEffect(x: 1 + 0.10 * CGFloat(squash), y: 1 - 0.08 * CGFloat(squash))
            .rotationEffect(.degrees(22 * (1 - fly) - 4))
            .position(x: f.x(0.70), y: BF.mix(f.h + 140 * u, f.y(0.60), fly))

            // 训练拍立得
            VStack(spacing: 5 * u) {
                ZStack {
                    LinearGradient(colors: [Color(red: 0.26, green: 0.28, blue: 0.32), Color(red: 0.12, green: 0.13, blue: 0.16)], startPoint: .top, endPoint: .bottom)
                    VStack(spacing: 0) {
                        Text("\(f.content.setCount)")
                            .font(.system(size: 34 * u, weight: .black, design: .rounded).monospacedDigit())
                        Text("组").font(.system(size: 12 * u, weight: .semibold)).opacity(0.7)
                    }
                    .foregroundStyle(.white)
                }
                .frame(width: 98 * u, height: 82 * u)
                Text("今天练完啦").font(hand(15 * u)).foregroundStyle(Color(red: 0.2, green: 0.2, blue: 0.24))
            }
            .padding(.top, 8 * u).padding(.bottom, 10 * u).padding(.horizontal, 8 * u)
            .background(Color(red: 0.99, green: 0.985, blue: 0.97))
            .shadow(color: .black.opacity(0.18), radius: 3, y: 3)
            .overlay(alignment: .top) {
                Circle().fill(Color(red: 0.93, green: 0.36, blue: 0.30)).frame(width: 13 * u, height: 13 * u)
                    .shadow(color: .black.opacity(0.25), radius: 1.5, y: 1.5).offset(y: -5 * u)
            }
            .rotationEffect(.degrees(-6))
            .scaleEffect(CGFloat(polaroid))
            .opacity(BF.span(lt, 2.0, 2.15))
            .position(x: f.x(0.30), y: f.y(0.69))
        }
        .frame(width: f.w, height: f.h)
    }
}

/// 一盘晚饭（三文鱼 + 米饭 + 西兰花 + 柠檬），矢量画的贴纸。
struct BojiFilmDinnerPlate: View {
    let size: CGFloat

    var body: some View {
        let s = size
        ZStack {
            Circle().fill(Color.white).frame(width: s * 1.08, height: s * 1.08)
            Circle().fill(Color(white: 0.965)).frame(width: s, height: s)
            Circle().strokeBorder(Color(white: 0.88), lineWidth: s * 0.018).frame(width: s * 0.80, height: s * 0.80)
            // 米饭
            Ellipse().fill(Color(red: 0.995, green: 0.975, blue: 0.92))
                .frame(width: s * 0.38, height: s * 0.28)
                .overlay {
                    ForEach(0..<9, id: \.self) { i in
                        Capsule().fill(Color(red: 0.93, green: 0.90, blue: 0.82))
                            .frame(width: s * 0.035, height: s * 0.014)
                            .rotationEffect(.degrees(Double(i * 37)))
                            .offset(x: s * CGFloat(Double((i * 13) % 9) / 9 - 0.45) * 0.30, y: s * CGFloat(Double((i * 7) % 5) / 5 - 0.4) * 0.18)
                    }
                }
                .offset(x: -s * 0.15, y: s * 0.13)
            // 三文鱼
            RoundedRectangle(cornerRadius: s * 0.07, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.97, green: 0.56, blue: 0.38), Color(red: 0.95, green: 0.68, blue: 0.46)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: s * 0.38, height: s * 0.21)
                .overlay {
                    HStack(spacing: s * 0.06) {
                        ForEach(0..<3, id: \.self) { _ in
                            Capsule().fill(Color.white.opacity(0.55)).frame(width: s * 0.016, height: s * 0.17).rotationEffect(.degrees(18))
                        }
                    }
                }
                .rotationEffect(.degrees(-16))
                .offset(x: s * 0.10, y: -s * 0.10)
            // 西兰花
            ZStack {
                Capsule().fill(Color(red: 0.62, green: 0.78, blue: 0.45)).frame(width: s * 0.05, height: s * 0.10).offset(y: s * 0.06)
                ForEach(0..<5, id: \.self) { i in
                    let a = Double(i) / 5 * 2 * .pi
                    Circle().fill(i % 2 == 0 ? Color(red: 0.30, green: 0.58, blue: 0.30) : Color(red: 0.36, green: 0.65, blue: 0.34))
                        .frame(width: s * 0.10, height: s * 0.10)
                        .offset(x: CGFloat(cos(a)) * s * 0.045, y: CGFloat(sin(a)) * s * 0.035)
                }
            }
            .offset(x: s * 0.17, y: s * 0.17)
            // 柠檬片
            Circle().fill(Color(red: 1.0, green: 0.88, blue: 0.35))
                .frame(width: s * 0.11, height: s * 0.11)
                .overlay(Circle().strokeBorder(Color(red: 1.0, green: 0.96, blue: 0.75), lineWidth: s * 0.012).padding(s * 0.012))
                .offset(x: -s * 0.20, y: -s * 0.16)
        }
        .frame(width: s * 1.08, height: s * 1.08)
        .compositingGroup()
        .shadow(color: .black.opacity(0.18), radius: s * 0.05, y: s * 0.03)
    }
}

// MARK: 5 夜里（33–40s）：通知「咚」地滑下来，展开成今天的日报

struct BojiFilmNight: View {
    let f: BojiFilmFrame

    private static let stars: [(CGFloat, CGFloat, CGFloat, Double)] = {
        var seed: UInt32 = 2026
        func next() -> Double { seed = seed &* 1664525 &+ 1013904223; return Double(seed % 10_000) / 10_000 }
        return (0..<46).map { _ in (CGFloat(next()), CGFloat(next() * 0.6), CGFloat(0.8 + next() * 1.8), next() * 6) }
    }()

    var body: some View {
        let lt = f.t - 33.0, u = f.u
        // 先让「22:00」露一下，通知再滑下来（时间戳同时淡出，两者不重叠）。
        let drop = BF.back(BF.span(lt, 0.9, 1.35))
        let morph = BF.eInOut(BF.span(lt, 2.2, 2.85))
        let bannerTop = f.safeTop + 64 * u
        let bannerH: CGFloat = 78 * u
        // 内容实际高约 300pt（标题会折成两行），卡片按内容收紧，不留大块空白。
        let cardH: CGFloat = 318 * u
        let cardCenter = f.y(0.51)
        let height = BF.mix(bannerH, cardH, morph)
        let centerY = BF.mix(bannerTop + bannerH / 2 - (1 - CGFloat(drop)) * 160 * u, cardCenter, morph)
        let width = BF.mix(f.w - 24 * u, f.w - 40 * u, morph)
        ZStack {
            LinearGradient(colors: [Color(red: 0.035, green: 0.06, blue: 0.15), Color(red: 0.09, green: 0.15, blue: 0.29)], startPoint: .top, endPoint: .bottom)
            ForEach(Array(Self.stars.enumerated()), id: \.offset) { _, star in
                Circle().fill(Color.white)
                    .frame(width: star.2 * u, height: star.2 * u)
                    .opacity(0.25 + 0.45 * (0.5 + 0.5 * sin(f.t * 1.6 + star.3)))
                    .position(x: star.0 * f.w, y: star.1 * f.h)
            }
            // 月亮
            Circle().fill(Color(red: 0.96, green: 0.94, blue: 0.86))
                .frame(width: 54 * u, height: 54 * u)
                .mask {
                    Rectangle().overlay(Circle().frame(width: 54 * u, height: 54 * u).offset(x: 16 * u, y: -10 * u).blendMode(.destinationOut))
                        .compositingGroup()
                }
                .shadow(color: Color(red: 0.96, green: 0.94, blue: 0.86).opacity(0.4), radius: 16 * u)
                .position(x: f.x(0.80), y: f.safeTop + 96 * u)
            BojiFilmStamp(time: "22:00", label: "晚上好", dark: true, f: f, appear: BF.span(lt, 0.1, 0.5) * (1 - BF.span(lt, 0.7, 0.95)))

            ZStack {
                RoundedRectangle(cornerRadius: BF.mix(22 * u, 28 * u, morph), style: .continuous)
                    .fill(Color(white: 0.985).opacity(0.86 + 0.14 * morph))
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22 * u, style: .continuous))
                    .shadow(color: .black.opacity(0.35), radius: 26 * u, y: 14 * u)
                banner.opacity(1 - BF.span(lt, 2.2, 2.45))
                report(lt).opacity(BF.span(lt, 2.65, 3.05))
            }
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: BF.mix(22 * u, 28 * u, morph), style: .continuous))
            .position(x: f.w / 2, y: centerY)
            .opacity(BF.span(lt, 0.9, 1.05))
            .environment(\.colorScheme, .light)
        }
        .frame(width: f.w, height: f.h)
    }

    private var banner: some View {
        let u = f.u
        return HStack(spacing: 12 * u) {
            ZStack {
                RoundedRectangle(cornerRadius: 9 * u, style: .continuous).fill(Color.white)
                BojiBrandMark(size: 26 * u)
            }
            .frame(width: 40 * u, height: 40 * u)
            .shadow(color: .black.opacity(0.08), radius: 2)
            VStack(alignment: .leading, spacing: 2 * u) {
                HStack {
                    Text("薄肌").font(.system(size: 15 * u, weight: .semibold))
                    Spacer()
                    Text("现在").font(.system(size: 12 * u)).foregroundStyle(.secondary)
                }
                Text("你的今日日报写好了，来看看今天的自己").font(.system(size: 14 * u)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(BojiFilmPalette.ink)
        }
        .padding(.horizontal, 14 * u)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.top, 17 * u)
    }

    private func report(_ lt: Double) -> some View {
        let u = f.u, c = f.content, accent = c.accent
        let ring = BF.eOut(BF.span(lt, 2.8, 4.0))
        let score = Int((86 * ring).rounded())
        let rows: [(String, String, String)] = [
            ("dumbbell.fill", "训练", "\(c.workoutTitle)  \(c.setCount) 组"),
            ("fork.knife", "饮食", "蛋白 \(max(0, c.proteinTarget - 20)) / \(c.proteinTarget)g，还差 20g"),
            ("moon.stars.fill", "明天", "练背，再加 20 分钟有氧")
        ]
        return VStack(alignment: .leading, spacing: 16 * u) {
            HStack {
                Text("今日日报  " + ClubDates.label(Date(), format: "M月d日"))
                    .font(.system(size: 13 * u, weight: .semibold))
                    .foregroundStyle(BojiFilmPalette.ink.opacity(0.55))
                Spacer()
                BojiBrandMark(size: 18 * u)
            }
            HStack(spacing: 18 * u) {
                ZStack {
                    Circle().stroke(accent.opacity(0.16), lineWidth: 9 * u)
                    Circle().trim(from: 0, to: CGFloat(0.86 * ring))
                        .stroke(accent, style: StrokeStyle(lineWidth: 9 * u, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text("\(score)")
                        .font(.system(size: 30 * u, weight: .semibold, design: .serif).monospacedDigit())
                        .foregroundStyle(BojiFilmPalette.ink)
                }
                .frame(width: 84 * u, height: 84 * u)
                VStack(alignment: .leading, spacing: 6 * u) {
                    Text("今天练了 \(c.setCount) 组，状态在线")
                        .font(.system(size: 19 * u, weight: .semibold))
                        .foregroundStyle(BojiFilmPalette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("比上次多做了 1 组").font(.system(size: 13 * u)).foregroundStyle(BojiFilmPalette.ink.opacity(0.55))
                }
            }
            VStack(spacing: 10 * u) {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    let at = 3.5 + Double(index) * 0.3
                    HStack(spacing: 12 * u) {
                        Image(systemName: row.0)
                            .font(.system(size: 13 * u, weight: .semibold))
                            .foregroundStyle(accent)
                            .frame(width: 30 * u, height: 30 * u)
                            .background(accent.opacity(0.12), in: Circle())
                        Text(row.1).font(.system(size: 13 * u, weight: .semibold)).foregroundStyle(BojiFilmPalette.ink.opacity(0.55))
                        Text(row.2).font(.system(size: 14 * u, weight: .medium)).foregroundStyle(BojiFilmPalette.ink).lineLimit(1).minimumScaleFactor(0.75)
                        Spacer(minLength: 0)
                    }
                    .opacity(BF.span(lt, at, at + 0.3))
                    .offset(x: 12 * u * CGFloat(1 - BF.eOut(BF.span(lt, at, at + 0.4))))
                }
            }
        }
        .padding(22 * u)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: 6 周一（40–45s）：一周翻过，上周复盘

struct BojiFilmWeekly: View {
    let f: BojiFilmFrame

    var body: some View {
        let lt = f.t - 40.0, u = f.u, accent = f.content.accent
        let trained = [0, 2, 4]
        let days = ["一", "二", "三", "四", "五", "六", "日"]
        let card = BF.eOut(BF.span(lt, 1.6, 2.3))
        let flip = BF.eOut(BF.span(lt, 0.0, 0.5))
        ZStack {
            LinearGradient(colors: [Color(red: 0.945, green: 0.953, blue: 0.97), Color(red: 0.90, green: 0.915, blue: 0.945)], startPoint: .top, endPoint: .bottom)
            BojiFilmStamp(time: "周一", label: "新的一周", dark: false, f: f, appear: BF.span(lt, 0.1, 0.5))

            HStack(spacing: 10 * u) {
                ForEach(0..<7, id: \.self) { i in
                    let index = trained.firstIndex(of: i)
                    let fill = index.map { BF.back(BF.span(lt, 1.0 + Double($0) * 0.3, 1.25 + Double($0) * 0.3)) } ?? 0
                    VStack(spacing: 8 * u) {
                        ZStack {
                            Circle().strokeBorder(BojiFilmPalette.ink.opacity(0.14), lineWidth: 1.2 * u)
                            Circle().fill(accent).scaleEffect(CGFloat(fill))
                            if index != nil {
                                Image(systemName: "checkmark").font(.system(size: 12 * u, weight: .bold)).foregroundStyle(.white).opacity(fill)
                            }
                        }
                        .frame(width: 36 * u, height: 36 * u)
                        Text(days[i]).font(.system(size: 12 * u, weight: .medium)).foregroundStyle(BojiFilmPalette.ink.opacity(0.5))
                    }
                }
            }
            .rotation3DEffect(.degrees(70 * (1 - flip)), axis: (x: 1, y: 0, z: 0), anchor: .top, perspective: 0.6)
            .opacity(flip)
            .position(x: f.w / 2, y: f.y(0.31))

            weeklyCard(lt)
                .frame(width: f.w - 40 * u)
                .opacity(card)
                .offset(y: 30 * u * CGFloat(1 - card))
                .position(x: f.w / 2, y: f.y(0.57))
        }
        .frame(width: f.w, height: f.h)
    }

    private func weeklyCard(_ lt: Double) -> some View {
        let u = f.u, accent = f.content.accent
        let window = WeeklyReportWindow.previous()
        let range = ClubDates.label(window.start, format: "M.d") + " – " + ClubDates.label(window.end, format: "M.d")
        let bars: [Double] = [0.62, 0.0, 0.86, 0.0, 0.70, 0.18, 0.0]
        return VStack(alignment: .leading, spacing: 16 * u) {
            HStack {
                Label("上周复盘", systemImage: "calendar").font(.system(size: 14 * u, weight: .semibold))
                Spacer()
                Text(range).font(.system(size: 12 * u).monospacedDigit()).opacity(0.5)
            }
            .foregroundStyle(BojiFilmPalette.ink)
            HStack(alignment: .firstTextBaseline, spacing: 10 * u) {
                Text("练了 3 次").font(.system(size: 32 * u, weight: .semibold)).foregroundStyle(BojiFilmPalette.ink)
                Text("比前一周多 1 次")
                    .font(.system(size: 12 * u, weight: .semibold))
                    .foregroundStyle(Color(red: 0.12, green: 0.55, blue: 0.32))
                    .padding(.horizontal, 8 * u).padding(.vertical, 3 * u)
                    .background(Color(red: 0.12, green: 0.55, blue: 0.32).opacity(0.12), in: Capsule())
            }
            HStack(alignment: .bottom, spacing: 12 * u) {
                ForEach(0..<7, id: \.self) { i in
                    let grow = BF.eOut(BF.span(lt, 2.4 + Double(i) * 0.06, 2.95 + Double(i) * 0.06))
                    Capsule()
                        .fill(bars[i] > 0.3 ? accent : BojiFilmPalette.ink.opacity(0.12))
                        .frame(height: max(5 * u, 92 * u * CGFloat(bars[i] * grow)))
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 92 * u, alignment: .bottom)
            HStack(spacing: 8 * u) {
                chip("总容量 +12%")
                chip("蛋白达标 5 天")
                chip("平均睡眠 7.2h")
            }
            .opacity(BF.span(lt, 3.0, 3.4))
        }
        .padding(22 * u)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 28 * u, style: .continuous))
        .shadow(color: Color(red: 0.2, green: 0.3, blue: 0.5).opacity(0.10), radius: 24 * u, y: 12 * u)
        .environment(\.colorScheme, .light)
    }

    private func chip(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11 * f.u, weight: .semibold))
            .foregroundStyle(BojiFilmPalette.ink.opacity(0.7))
            .lineLimit(1).minimumScaleFactor(0.8)
            .padding(.horizontal, 9 * f.u).padding(.vertical, 5 * f.u)
            .background(BojiFilmPalette.ink.opacity(0.06), in: Capsule())
    }
}

// MARK: 7 改变（45–52s）：第 1 周 → 第 4 周 → 第 12 周，线条和肌群一点点亮起来

struct BojiFilmChange: View {
    let f: BojiFilmFrame

    static let stages: [(start: Double, title: String, caption: String)] = [
        (0.5, "第 1 周", "WEEK 01"), (2.6, "第 4 周", "WEEK 04"), (4.4, "第 12 周", "WEEK 12")
    ]

    var body: some View {
        let lt = f.t - 45.0, u = f.u, accent = f.content.accent
        let draw = BF.eInOut(BF.span(lt, 0.0, 1.4))
        let p3 = BF.span(lt, 4.4, 5.0)
        let figureH = min(f.h * 0.42, 340 * u)
        ZStack {
            BojiFilmPalette.night
            RadialGradient(colors: [accent.opacity(0.10 + 0.22 * p3), .clear], center: UnitPoint(x: 0.5, y: 0.56), startRadius: 0, endRadius: f.h * 0.45)
            ForEach(0..<Self.stages.count, id: \.self) { i in stageLabel(i, lt: lt) }
            HStack(spacing: 26 * u) {
                figure(.front, lt: lt, draw: draw)
                figure(.back, lt: lt, draw: draw)
            }
            .frame(height: figureH)
            .shadow(color: accent.opacity(0.5 * p3), radius: 18 * u)
            .scaleEffect(1 + 0.03 * CGFloat(p3))
            .position(x: f.w / 2, y: f.y(0.56))
        }
        .frame(width: f.w, height: f.h)
    }

    private func stageLabel(_ i: Int, lt: Double) -> some View {
        let u = f.u
        let stage = Self.stages[i]
        let next = i + 1 < Self.stages.count ? Self.stages[i + 1].start : 99
        let inP = BF.eOut(BF.span(lt, stage.start, stage.start + 0.45))
        let outP = BF.span(lt, next, next + 0.3)
        return VStack(spacing: 6 * u) {
            Text(stage.title)
                .font(.system(size: 46 * u, weight: .semibold, design: .serif))
                .foregroundStyle(.white)
            Text(stage.caption)
                .font(.system(size: 12 * u, weight: .semibold))
                .tracking(6 * u)
                .foregroundStyle(.white.opacity(0.45))
        }
        .opacity(inP * (1 - outP))
        .offset(y: 22 * u * CGFloat(1 - inP) - 22 * u * CGFloat(outP))
        .position(x: f.w / 2, y: f.safeTop + f.y(0.13))
    }

    /// 每块肌肉的亮度：第 1 周只亮最先练到的两块，第 4 周四块，第 12 周全身。
    private func intensity(_ muscle: B180HeatMuscle, lt: Double) -> Double {
        let rank = f.content.goal.emphasis.firstIndex(of: muscle) ?? 7
        let p1 = BF.span(lt, 0.5, 1.1), p2 = BF.span(lt, 2.6, 3.2), p3 = BF.span(lt, 4.4, 5.0)
        var v = 0.0
        if rank < 2 { v += 0.35 * p1 }
        v += (rank < 4 ? 0.30 : 0.12) * p2
        v += (rank < 5 ? 0.30 : 0.38) * p3
        return min(0.95, v)
    }

    private func figure(_ side: B180AnatomySide, lt: Double, draw: Double) -> some View {
        let accent = f.content.accent
        return ZStack {
            B180AnatomyShape(elements: B180AnatomyGeometry.silhouette)
                .fill(Color.white.opacity(0.04 * draw))
            ForEach(B180AnatomyGeometry.visibleMuscles(on: side), id: \.self) { muscle in
                B180AnatomyShape(elements: B180AnatomyGeometry.elements(for: muscle, side: side))
                    .fill(accent.opacity(intensity(muscle, lt: lt)))
            }
            B180AnatomyShape(elements: B180AnatomyGeometry.silhouette)
                .trim(from: 0, to: CGFloat(draw))
                .stroke(Color.white.opacity(0.8), style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
        }
        .aspectRatio(B180AnatomyGeometry.designSize.width / B180AnatomyGeometry.designSize.height, contentMode: .fit)
    }
}

// MARK: 8 片尾（52s–）：logo + 一句话 + 开始第一练

struct BojiFilmEndActions {
    var primaryTitle: String
    var onPrimary: () -> Void
    var onClose: () -> Void
}

struct BojiFilmEnd: View {
    let f: BojiFilmFrame
    let actions: BojiFilmEndActions
    @EnvironmentObject private var ai: AIService

    var body: some View {
        let lt = f.t - 52.0, u = f.u
        let title = BF.eOut(BF.span(lt, 0.6, 1.1))
        let buttons = BF.eOut(BF.span(lt, 1.3, 1.8))
        ZStack {
            Color.appBackground
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                BojiLogoAssembly(state: BojiFilmOpening.logo(lt * 1.6 + 0.1))
                    .frame(width: 84 * u)
                Text("从今天的第一组，开始吧。")
                    .font(.system(size: 27 * u, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 30 * u)
                    .opacity(title)
                    .offset(y: 10 * u * CGFloat(1 - title))
                Text("BOJI CLUB  薄肌俱乐部")
                    .font(.system(size: 13 * u, weight: .medium))
                    .tracking(1.5)
                    .foregroundStyle(BojiColor.textSecondary)
                    .padding(.top, 10 * u)
                    .opacity(BF.span(lt, 0.9, 1.3))
                Spacer(minLength: 0)
                VStack(spacing: 12 * u) {
                    // 云端 AI 已在引导第 4 步选过；没开的人这里不再追问一次。
                    if ai.routingConsentGranted {
                        BojiReportScheduleInline()
                            .b180Card(RoundedRectangle(cornerRadius: 18, style: .continuous), interactive: false)
                    }
                    Button(actions.primaryTitle) { actions.onPrimary() }
                        .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .large, fillsWidth: true))
                    Button("先逛逛") { actions.onClose() }
                        .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .large, fillsWidth: true))
                    Text("以后想再看，在「我的 › 设置 › 薄肌的一天」")
                        .font(.system(size: 11 * u))
                        .foregroundStyle(BojiColor.textTertiary)
                        .padding(.top, 2 * u)
                }
                .padding(.horizontal, 24 * u)
                .padding(.bottom, f.safeBottom + 18 * u)
                .opacity(buttons)
                .offset(y: 20 * u * CGFloat(1 - buttons))
                .allowsHitTesting(lt >= 1.3)
            }
            .frame(maxWidth: 520)
        }
        .frame(width: f.w, height: f.h)
    }
}

// MARK: 某一时刻的完整画面（播放器和静态卡片共用）

struct BojiFilmScenes: View {
    let f: BojiFilmFrame
    let actions: BojiFilmEndActions

    var body: some View {
        let t = f.t
        let starts = BojiFilmScript.sceneStarts
        // 第 i 幕在 [starts[i], starts[i+1] + 0.4] 内显示；后一幕叠在上面淡入。
        func visible(_ i: Int) -> Bool {
            let start = starts[i]
            let end = i + 1 < starts.count ? starts[i + 1] + 0.4 : .infinity
            return t >= start - 0.001 && t <= end
        }
        func fadeIn(_ i: Int) -> Double { i == 0 ? 1 : BF.span(t, starts[i], starts[i] + 0.4) }
        return ZStack {
            if visible(0) { BojiFilmOpening(f: f).opacity(fadeIn(0)) }
            if visible(1) { BojiFilmMorning(f: f).opacity(fadeIn(1)) }
            if visible(2) { BojiFilmBreakfast(f: f).opacity(fadeIn(2)) }
            if visible(3) { BojiFilmGym(f: f).opacity(fadeIn(3)) }
            if visible(4) { BojiFilmFridge(f: f).opacity(fadeIn(4)) }
            if visible(5) { BojiFilmNight(f: f).opacity(fadeIn(5)) }
            if visible(6) { BojiFilmWeekly(f: f).opacity(fadeIn(6)) }
            if visible(7) { BojiFilmChange(f: f).opacity(fadeIn(7)) }
            if visible(8) { BojiFilmEnd(f: f, actions: actions).opacity(fadeIn(8)) }
        }
        .frame(width: f.w, height: f.h)
        .clipped()
    }

    /// 这一刻是深色画面吗（决定顶部按钮、字幕用白字还是黑字）。
    static func isDark(_ t: Double, scheme: ColorScheme) -> Bool {
        let starts = BojiFilmScript.sceneStarts
        var index = 0
        for (i, s) in starts.enumerated() where t >= s + 0.2 { index = i }
        switch index {
        case 0, 3, 5, 7: return true
        case 8: return scheme == .dark
        default: return false
        }
    }
}

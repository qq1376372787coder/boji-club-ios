import SwiftUI

// 登录过渡已改为克制的原生淡入淡出（移除旧版灵动岛出小票动画），
// 此文件保留极简内联登录加载指示器供 AccountEntryView 使用。

struct BojiSignInProgress196: View {
    let done: Bool

    var body: some View {
        HStack(spacing: 10) {
            if done {
                Image(systemName: "checkmark")
                    .font(.system(size: 15, weight: .bold))
            } else {
                ProgressView()
                    .tint(BojiColor.invertedInk)
                    .controlSize(.small)
            }
            Text(done ? "登录成功" : "正在验证 Apple 账号…")
                .font(.subheadline.weight(.semibold))
        }
        .foregroundStyle(BojiColor.invertedInk)
        .frame(maxWidth: .infinity)
        .frame(height: 52)
        .bojiProminentGlass(in: Capsule(), interactive: false)
        .accessibilityLabel(done ? "登录成功" : "正在登录")
    }
}

import SwiftUI

// 登录与引导共用一条流线。每一步只换构图参数，画布与流动的时钟持续存在。
enum BojiEntryChapter: Int, CaseIterable {
    case signIn, goal, basics, measurements, health, motion, location, notifications, intelligence, finish

    static func onboarding(_ step: Int) -> Self {
        Self(rawValue: max(0, min(7, step)) + 1) ?? .goal
    }
}

struct BojiEntryAtmosphere: View {
    let chapter: BojiEntryChapter
    var response: Double = 0
    var intensity: Double = 1
    var paused = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var elapsed: TimeInterval = 0
    @State private var startedAt: Date?

    private var running: Bool { !reduceMotion && !paused && scenePhase == .active }

    var body: some View {
        let transition: Animation? = running ? .easeInOut(duration: 0.85) : nil
        ZStack {
            BojiColor.pageBackground
            BojiEntryFlow(
                phase: Double(chapter.rawValue),
                response: response,
                intensity: intensity,
                clockStart: startedAt,
                elapsed: elapsed,
                running: running,
                reduceMotion: reduceMotion,
                dark: colorScheme == .dark,
                highContrast: contrast == .increased,
                login: chapter == .signIn
            )
            .animation(transition, value: chapter)
            .animation(transition, value: response)
            .animation(transition, value: intensity)

            // 页首和底部操作区留白，确保动效经过时文本对比度也稳定。
            LinearGradient(stops: [
                .init(color: BojiColor.pageBackground.opacity(0.68), location: 0),
                .init(color: .clear, location: 0.30),
                .init(color: .clear, location: 0.70),
                .init(color: BojiColor.pageBackground.opacity(0.92), location: 1)
            ], startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .bojiOnChange(of: running, initial: true) { _, active in
            if active {
                if startedAt == nil { startedAt = Date() }
            } else if let start = startedAt {
                elapsed += max(0, Date().timeIntervalSince(start))
                startedAt = nil
            }
        }
    }
}

private struct BojiEntryFlow: View, Animatable {
    var phase: Double
    var response: Double
    var intensity: Double
    let clockStart: Date?
    let elapsed: TimeInterval
    let running: Bool
    let reduceMotion: Bool
    let dark: Bool
    let highContrast: Bool
    let login: Bool

    var animatableData: AnimatablePair<Double, AnimatablePair<Double, Double>> {
        get { AnimatablePair(phase, AnimatablePair(response, intensity)) }
        set {
            phase = newValue.first
            response = newValue.second.first
            intensity = newValue.second.second
        }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !running)) { clock in
            let time = reduceMotion ? 1.2 : elapsed + (clockStart.map { max(0, clock.date.timeIntervalSince($0)) } ?? 0)
            let chapter = BojiEntryComposition.at(phase)
            Canvas { context, size in
                guard size.width > 0, size.height > 0 else { return }
                let painter = BojiEntryRibbon(
                    size: size,
                    chapter: chapter,
                    time: time,
                    response: response,
                    intensity: max(0, intensity),
                    dark: dark,
                    subtle: highContrast,
                    login: login
                )
                painter.draw(in: context)
            }
        }
    }
}

private struct BojiEntryComposition {
    let height: Double
    let slope: Double
    let amplitude: Double
    let spread: Double
    let turn: Double
    let red: Double
    let green: Double
    let blue: Double

    private init(_ height: Double, _ slope: Double, _ amplitude: Double, _ spread: Double, _ turn: Double, _ rgb: (Double, Double, Double)) {
        self.height = height
        self.slope = slope
        self.amplitude = amplitude
        self.spread = spread
        self.turn = turn
        red = rgb.0
        green = rgb.1
        blue = rgb.2
    }

    private static let chapters: [Self] = [
        .init(0.49, -0.28, 0.17, 0.15, 0.10, (0.36, 0.43, 0.60)), // 登录
        .init(0.47,  0.12, 0.16, 0.13, 0.78, (0.36, 0.44, 0.61)), // 方向
        .init(0.46, -0.19, 0.12, 0.17, 1.44, (0.49, 0.45, 0.61)), // 基础
        .init(0.52,  0.03, 0.07, 0.12, 2.14, (0.39, 0.49, 0.60)), // 身体
        .init(0.45, -0.11, 0.15, 0.16, 2.86, (0.38, 0.57, 0.53)), // 健康
        .init(0.49, -0.34, 0.16, 0.11, 3.58, (0.36, 0.47, 0.69)), // 运动
        .init(0.50,  0.26, 0.12, 0.15, 4.26, (0.34, 0.56, 0.60)), // 定位
        .init(0.44, -0.08, 0.13, 0.18, 4.91, (0.60, 0.47, 0.43)), // 通知
        .init(0.49,  0.06, 0.18, 0.12, 5.61, (0.44, 0.44, 0.69)), // 智能
        .init(0.46,  0.00, 0.095, 0.085, 6.28, (0.43, 0.50, 0.65)) // 完成
    ]

    static func at(_ phase: Double) -> Self {
        let position = min(Double(chapters.count - 1), max(0, phase))
        let index = Int(position)
        let start = chapters[index]
        let end = chapters[min(index + 1, chapters.count - 1)]
        let fraction = position - Double(index)
        func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * fraction }
        return Self(
            mix(start.height, end.height), mix(start.slope, end.slope),
            mix(start.amplitude, end.amplitude), mix(start.spread, end.spread),
            mix(start.turn, end.turn),
            (mix(start.red, end.red), mix(start.green, end.green), mix(start.blue, end.blue))
        )
    }
}

private struct BojiEntryRibbon {
    let size: CGSize
    let chapter: BojiEntryComposition
    let time: TimeInterval
    let intensity: Double
    let dark: Bool
    let subtle: Bool
    let login: Bool

    private let breath: Double
    private let folded: Double

    init(size: CGSize, chapter: BojiEntryComposition, time: TimeInterval, response: Double,
         intensity: Double, dark: Bool, subtle: Bool, login: Bool) {
        self.size = size
        self.chapter = chapter
        self.time = time
        self.intensity = intensity
        self.dark = dark
        self.subtle = subtle
        self.login = login
        breath = sin(time * 2 * .pi / 4.8)
        folded = time * 2 * .pi / 17 + chapter.turn + response * 0.6
    }
    private var gain: Double {
        intensity * (login ? 1 : 0.80) * (subtle ? 0.50 : 1)
    }

    private var tone: Color {
        if dark {
            return Color(red: 0.36 + chapter.red * 0.5,
                         green: 0.36 + chapter.green * 0.5,
                         blue: 0.42 + chapter.blue * 0.49)
        }
        return Color(red: chapter.red, green: chapter.green, blue: chapter.blue)
    }

    private var silver: Color { dark ? Color(white: 0.96) : Color(white: 0.19) }

    func draw(in context: GraphicsContext) {
        let area = CGRect(origin: .zero, size: size)
        let glow = point(at: 0.65 + sin(folded) * 0.13, lane: 0)
        context.fill(Path(area), with: .radialGradient(
            Gradient(colors: [tone.opacity((dark ? 0.19 : 0.16) * gain * (1 + 0.22 * breath)), .clear]),
            center: glow,
            startRadius: 0,
            endRadius: max(size.width * 0.72, size.height * 0.25)
        ))

        let start = CGPoint(x: -size.width * 0.08, y: 0)
        let end = CGPoint(x: size.width * 1.08, y: 0)
        let sweep = 0.56 + sin(folded - 0.5) * 0.22
        let fabric = Gradient(stops: [
            .init(color: .clear, location: 0),
            .init(color: tone.opacity(0.045 * gain), location: 0.20),
            .init(color: tone.opacity((dark ? 0.21 : 0.15) * gain), location: sweep),
            .init(color: tone.opacity(0.065 * gain), location: 0.84),
            .init(color: .clear, location: 1)
        ])
        context.fill(band(from: -0.94, to: 0.94), with: .linearGradient(fabric, startPoint: start, endPoint: end))

        let inner = Gradient(stops: [
            .init(color: .clear, location: 0),
            .init(color: silver.opacity(0.040 * gain), location: 0.28),
            .init(color: tone.opacity((dark ? 0.12 : 0.105) * gain), location: sweep),
            .init(color: .clear, location: 1)
        ])
        context.fill(band(from: -0.44, to: 0.30), with: .linearGradient(inner, startPoint: start, endPoint: end))

        for index in 0..<15 {
            let lane = -1 + Double(index) / 7
            let threadAlpha = (dark ? 0.15 : 0.12) * gain * (0.55 + 0.45 * (1 - abs(lane)))
            let width: CGFloat = index.isMultiple(of: 4) ? 1.05 : 0.65
            let glint = Gradient(stops: [
                .init(color: .clear, location: 0),
                .init(color: tone.opacity(threadAlpha * 0.54), location: 0.23),
                .init(color: silver.opacity(threadAlpha * 1.35), location: sweep),
                .init(color: tone.opacity(threadAlpha * 0.55), location: 0.82),
                .init(color: .clear, location: 1)
            ])
            context.stroke(line(lane: lane), with: .linearGradient(glint, startPoint: start, endPoint: end), style: StrokeStyle(lineWidth: width, lineCap: .round))
        }

        // 光点沿纹理走。两端在屏外并已淡出，循环时不会跳闪。
        for index in 0..<6 {
            let progress = (time / (8.6 + Double(index) * 0.47) + Double(index) * 0.192).truncatingRemainder(dividingBy: 1)
            let envelope = pow(sin(progress * .pi), 2)
            let spot = point(at: progress * 1.24 - 0.12, lane: Double(index % 3 - 1) * 0.36)
            let radius = CGFloat(1.0 + 1.9 * envelope)
            let halo = CGRect(x: spot.x - radius * 3, y: spot.y - radius * 3, width: radius * 6, height: radius * 6)
            context.fill(Path(ellipseIn: halo), with: .radialGradient(
                Gradient(colors: [(dark ? silver : tone).opacity(0.22 * envelope * gain), .clear]),
                center: spot, startRadius: 0, endRadius: radius * 3
            ))
            let center = CGRect(x: spot.x - radius * 0.5, y: spot.y - radius * 0.5, width: radius, height: radius)
            context.fill(Path(ellipseIn: center), with: .color((dark ? silver : tone).opacity((dark ? 0.46 : 0.35) * envelope * gain)))
        }
    }

    private func line(lane: Double) -> Path {
        var path = Path()
        path.addLines((0...42).map { point(at: -0.15 + Double($0) / 42 * 1.30, lane: lane) })
        return path
    }

    private func band(from first: Double, to second: Double) -> Path {
        var path = line(lane: first)
        for index in (0...42).reversed() {
            path.addLine(to: point(at: -0.15 + Double(index) / 42 * 1.30, lane: second))
        }
        path.closeSubpath()
        return path
    }

    private func point(at u: Double, lane: Double) -> CGPoint {
        let curve = u * 4.7 + folded
        let pinch = 0.49 + 0.51 * pow(cos(u * 2.9 - folded * 0.5), 2)
        let fold = sin(curve) * chapter.amplitude * (0.94 + 0.12 * breath)
        let ripple = sin(u * 8.8 - folded * 0.83 + lane) * 0.022
        let depth = lane * chapter.spread * pinch * (1 + 0.18 * breath)
        let y = chapter.height + chapter.slope * (u - 0.5) + fold + ripple + depth + breath * 0.025
        return CGPoint(x: size.width * CGFloat(u), y: size.height * CGFloat(y))
    }
}


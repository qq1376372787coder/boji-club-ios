import SwiftUI
import AVFoundation
import CoreHaptics
import AudioToolbox

// MARK: - BUILD182 #20：开始训练 / 跑步的 3-2-1 倒计时
//
// 原来：黑底白圈 + 数字；音效是纯正弦波「嘀」（660 Hz / 880+1320 Hz，像微波炉），而且每次响之前才在主线程现场合成 WAV、
// 新建一个播放器，延迟几十毫秒，声音和画面对不上；跑步那边只有一下系统轻震。
// 现在：
//   · 画面：「四色带拼出 B」——3 / 2 / 1 每拍有一块 logo 色带从不同方向划进来拼上，GO 时 B 完整亮一下、放大溶解进训练页。
//     跑步版是一条路线，3 / 2 / 1 每拍画出三分之一，GO 时首尾闭合，小圆点开始沿着跑。
//   · 声音：启动时一次性合成「马林巴」音色（基频 + 3.9 倍、9.2 倍两个快速衰减的泛音），缓存成 PCM，AVAudioEngine 零延迟播放。
//     3 / 2 / 1 是 A4 → C♯5 → E5 上行（一拍比一拍亮），GO 是 A 大三和弦 + 一下低音「咚」。
//     正在听歌时把歌压低再恢复；没在听歌时跟随静音开关。
//   · 触感：Core Haptics，每拍一下清脆的点，GO 是一下重击 + 0.25 秒渐弱的余震，和声音同一时刻触发。

/// v22 #7：将 PCM 音频合成、AVAudioSession 激活与引擎启动全部移至后台串行队列，彻底消除 3-2-1 倒计时主线程卡顿掉帧。
final class BojiCountdownSound: @unchecked Sendable {
    static let shared = BojiCountdownSound()

    private let queue = DispatchQueue(label: "boji.countdown.audio.v22", qos: .userInteractive)
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var buffers: [Int: AVAudioPCMBuffer] = [:]
    private var ready = false
    private var sessionConfigured = false
    private var ducking = false
    private var restoreWorkItem: DispatchWorkItem?

    private init() {}

    /// 提前在后台队列合成好所有音并预热引擎（进入训前准备页 / 跑步驾驶舱时调用一次，零阻塞主线程）。
    func prepare() {
        queue.async { [weak self] in
            self?.prepareLocked()
        }
    }

    private func prepareLocked() {
        guard !ready else { return }
        let sampleRate = 44_100.0
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1) else { return }
        buffers[3] = Self.buffer(format, Self.mallet([440], duration: 0.42, sampleRate: sampleRate))
        buffers[2] = Self.buffer(format, Self.mallet([554.37], duration: 0.42, sampleRate: sampleRate))
        buffers[1] = Self.buffer(format, Self.mallet([659.25], duration: 0.42, sampleRate: sampleRate))
        buffers[0] = Self.buffer(format, Self.goChord(sampleRate: sampleRate))
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        engine.prepare()
        ready = true
    }

    /// step：3 / 2 / 1 是倒数，0 是 GO。全程异步零阻塞，主线程 120Hz 动画绝不掉帧。
    func play(_ step: Int) {
        queue.async { [weak self] in
            guard let self else { return }
            self.prepareLocked()
            guard let buffer = self.buffers[step] else { return }
            self.configureSessionOnceLocked()
            if !self.engine.isRunning { try? self.engine.start() }
            guard self.engine.isRunning else { return }
            self.player.scheduleBuffer(buffer, at: nil, options: .interrupts, completionHandler: nil)
            if !self.player.isPlaying { self.player.play() }
            if step == 0 { self.scheduleRestoreLocked() }
        }
    }

    /// 整轮 3-2-1-GO 只在首拍配置一次音频会话，不再每拍阻塞调用 setActive(true)。
    private func configureSessionOnceLocked() {
        restoreWorkItem?.cancel()
        restoreWorkItem = nil
        guard !sessionConfigured else { return }
        let session = AVAudioSession.sharedInstance()
        if session.isOtherAudioPlaying || ducking {
            if !ducking { try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers, .duckOthers]) }
            ducking = true
        } else if session.category == .soloAmbient {
            try? session.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
        }
        try? session.setActive(true)
        sessionConfigured = true
    }

    /// GO 尾音放完后恢复外部音乐音量并复位会话标记。
    private func scheduleRestoreLocked() {
        restoreWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.player.stop()
            self.engine.stop()
            self.sessionConfigured = false
            if self.ducking {
                self.ducking = false
                try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.mixWithOthers])
            }
        }
        restoreWorkItem = item
        queue.asyncAfter(deadline: .now() + 1.4, execute: item)
    }

    // MARK: 合成

    private static func buffer(_ format: AVAudioFormat, _ samples: [Float]) -> AVAudioPCMBuffer? {
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        for (i, v) in samples.enumerated() { channel[i] = v }
        return buffer
    }

    /// 马林巴：2 ms 起音，主音指数衰减（τ = 0.11 s），3.9 倍和 9.2 倍泛音衰减得更快。
    private static func mallet(_ frequencies: [Double], duration: Double, sampleRate: Double, gain: Double = 0.5) -> [Float] {
        let count = Int(sampleRate * duration)
        let norm = 1.0 / Double(max(1, frequencies.count))
        return (0..<count).map { i in
            let t = Double(i) / sampleRate
            let attack = min(1, t / 0.002)
            var s = 0.0
            for f in frequencies {
                s += sin(2 * .pi * f * t) * exp(-t / 0.11)
                s += 0.35 * sin(2 * .pi * f * 3.9 * t) * exp(-t / 0.04)
                s += 0.12 * sin(2 * .pi * f * 9.2 * t) * exp(-t / 0.02)
            }
            return Float(max(-1, min(1, s * norm * attack * gain)))
        }
    }

    /// GO：A 大三和弦的马林巴 + 低音「咚」，尾音 0.9 秒。
    private static func goChord(sampleRate: Double) -> [Float] {
        let chord = mallet([440, 554.37, 659.25, 880], duration: 0.9, sampleRate: sampleRate, gain: 0.7)
        let count = chord.count
        var out = chord
        var phase = 0.0
        for i in 0..<count {
            let t = Double(i) / sampleRate
            guard t < 0.22 else { break }
            let f = 60 - 20 * min(1, t / 0.08)
            phase += 2 * .pi * f / sampleRate
            let thump = sin(phase) * exp(-t / 0.06) * min(1, t / 0.003) * 0.55
            out[i] = Float(max(-1, min(1, Double(out[i]) + thump)))
        }
        return out
    }
}

/// 倒计时触感。预热一次引擎，每拍零重启触发，避免主线程卡顿。
@MainActor
final class BojiCountdownHaptics {
    static let shared = BojiCountdownHaptics()
    private var engine: CHHapticEngine?
    private var engineStarted = false
    private let fallback = UIImpactFeedbackGenerator(style: .heavy)

    private init() {}

    func prepare() {
        fallback.prepare()
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        if engine == nil {
            let created = try? CHHapticEngine()
            created?.isAutoShutdownEnabled = true
            created?.stoppedHandler = { [weak self] _ in
                Task { @MainActor in self?.engineStarted = false }
            }
            created?.resetHandler = { [weak self] in
                Task { @MainActor in
                    self?.engineStarted = false
                    if let eng = self?.engine, (try? eng.start()) != nil {
                        self?.engineStarted = true
                    }
                }
            }
            engine = created
        }
        if !engineStarted, let engine {
            if (try? engine.start()) != nil { engineStarted = true }
        }
    }

    func beat() {
        play(events: [
            CHHapticEvent(eventType: .hapticTransient, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.7),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.4)
            ], relativeTime: 0)
        ], curves: [], fallbackIntensity: 0.7)
    }

    func go() {
        play(events: [
            CHHapticEvent(eventType: .hapticTransient, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 1.0),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.55)
            ], relativeTime: 0),
            CHHapticEvent(eventType: .hapticContinuous, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.6),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.2)
            ], relativeTime: 0.02, duration: 0.25)
        ], curves: [
            CHHapticParameterCurve(parameterID: .hapticIntensityControl, controlPoints: [
                CHHapticParameterCurve.ControlPoint(relativeTime: 0, value: 1),
                CHHapticParameterCurve.ControlPoint(relativeTime: 0.27, value: 0)
            ], relativeTime: 0)
        ], fallbackIntensity: 1.0)
    }

    private func play(events: [CHHapticEvent], curves: [CHHapticParameterCurve], fallbackIntensity: CGFloat) {
        if engine == nil || !engineStarted { prepare() }
        guard let engine else {
            fallback.impactOccurred(intensity: fallbackIntensity)
            fallback.prepare()
            return
        }
        do {
            let pattern = try CHHapticPattern(events: events, parameterCurves: curves)
            try engine.makePlayer(with: pattern).start(atTime: CHHapticTimeImmediate)
        } catch {
            engineStarted = false
            fallback.impactOccurred(intensity: fallbackIntensity)
        }
    }
}

/// v22 #7：纯 GPU 合成变换（移除 180pt 超大字体动态高斯 blur，120Hz 满帧无掉帧）。
private struct BojiCountdownDigitEntry: ViewModifier {
    let amount: CGFloat
    func body(content: Content) -> some View {
        content
            .scaleEffect(1 + 0.24 * amount)
            .offset(y: -10 * amount)
            .opacity(Double(1 - amount))
    }
}

/// 跑步版的路线：一条首尾相接的不规则环线。
private struct BojiCountdownRoute: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        var p = Path()
        p.move(to: CGPoint(x: w * 0.18, y: h * 0.72))
        p.addCurve(to: CGPoint(x: w * 0.30, y: h * 0.20), control1: CGPoint(x: w * 0.02, y: h * 0.50), control2: CGPoint(x: w * 0.10, y: h * 0.22))
        p.addCurve(to: CGPoint(x: w * 0.78, y: h * 0.26), control1: CGPoint(x: w * 0.48, y: h * 0.18), control2: CGPoint(x: w * 0.60, y: h * 0.04))
        p.addCurve(to: CGPoint(x: w * 0.80, y: h * 0.78), control1: CGPoint(x: w * 0.98, y: h * 0.46), control2: CGPoint(x: w * 0.96, y: h * 0.70))
        p.addCurve(to: CGPoint(x: w * 0.18, y: h * 0.72), control1: CGPoint(x: w * 0.60, y: h * 0.90), control2: CGPoint(x: w * 0.34, y: h * 0.96))
        return p
    }
}

/// 3-2-1-GO 全屏仪式（力量训练 / 跑步共用）。
struct BojiCountdownCeremony: View {
    enum Style { case strength, run }

    /// 3 / 2 / 1；nil 表示还没开始或已经 GO。
    var value: Int?
    var isGo: Bool
    var style: Style = .strength
    var accent: Color = BojiColor.emerald
    var title: String? = nil
    var subtitle: String
    /// 轻点任意位置跳过（nil = 不可跳过）。
    var onSkip: (() -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var runnerPhase: CGFloat = 0
    @State private var glow: CGFloat = 0

    private let background = Color(red: 0.055, green: 0.063, blue: 0.075)
    /// GO 之后 logo 放大充满屏幕、溶解（接着进训练页 / 驾驶舱）。
    @State private var dissolve = false

    /// 已经拼上的块数：3 → 1 块，2 → 2 块，1 → 3 块，GO → 4 块。
    private var assembled: Int {
        if isGo { return 4 }
        guard let value else { return 0 }
        return max(0, min(3, 4 - value))
    }

    var body: some View {
        ZStack {
            // 跑步版背后是压暗的地图：底色留 15% 透明。
            background.opacity(style == .run ? 0.85 : 1).ignoresSafeArea()

            // 薄肌四阶冷灰蓝全屏脉冲马赛克光阵：随 3 → 2 → 1 → GO 每一拍扩散径向冲击波，与开始训练出发台一脉相承。
            BojiBrandMosaicStage(
                mode: .countdown(assembled),
                appeared: true,
                paused: dissolve,
                forceDark: true,
                transparentBase: true,
                focalYFraction: 0.44
            )
            .scaleEffect(reduceMotion ? 1 : (dissolve ? 1.12 : (isGo ? 1.05 : 1.0)))
            .opacity(dissolve ? 0 : (style == .run ? 0.68 : 0.90))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.36), value: isGo)
            .ignoresSafeArea()

            // v18.13：保留轻量纯 GPU 径向主光晕，改用薄肌品牌冷灰蓝色系，并在 dissolve 阶段柔和融进深底。
            RadialGradient(colors: [BojiColor.logoRibbon.opacity(0.42), BojiColor.logoBowl.opacity(0.14), Color.clear],
                           center: .center, startRadius: 0, endRadius: 340)
                .scaleEffect(dissolve ? 1.25 : ((isGo ? 1.32 : 1.0) + glow * 0.12))
                .opacity(dissolve ? 0 : (isGo ? 0.94 : 0.74))
                .animation(reduceMotion ? nil : .easeOut(duration: 0.36), value: isGo)
                .ignoresSafeArea()

            VStack(spacing: 34) {
                if let title {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                        .tracking(3)
                        .foregroundStyle(Color.white.opacity(0.55))
                        .opacity(dissolve ? 0 : 1)
                }
                Group {
                    switch style {
                    case .strength: logo.drawingGroup()
                    case .run: route
                    }
                }
                .frame(width: 230, height: 230)
                .scaleEffect(reduceMotion ? 1 : (dissolve ? 1.38 : (isGo ? 1.12 : 1)))
                .opacity(dissolve ? 0 : 1)
                .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.78), value: assembled)
                .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.72), value: isGo)

                ZStack {
                    if isGo {
                        Text("GO")
                            .font(.system(size: 150, weight: .heavy, design: .serif))
                            .foregroundStyle(.white)
                            .scaleEffect(reduceMotion ? 1 : (dissolve ? 1.12 : 1))
                            .opacity(dissolve ? 0 : 1)
                            .transition(reduceMotion ? .opacity : .modifier(active: BojiCountdownDigitEntry(amount: 1), identity: BojiCountdownDigitEntry(amount: 0)))
                    } else if let value {
                        Text("\(value)")
                            .font(.system(size: 180, weight: .heavy, design: .serif).monospacedDigit())
                            .foregroundStyle(.white)
                            .id(value)
                            .transition(reduceMotion ? .opacity : .asymmetric(
                                insertion: .modifier(active: BojiCountdownDigitEntry(amount: 1), identity: BojiCountdownDigitEntry(amount: 0)),
                                removal: .opacity.animation(.easeOut(duration: 0.12))))
                    }
                }
                .frame(height: 200)
                .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.74), value: value)
                .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.74), value: isGo)

                Text(subtitle)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.68))
                    .opacity(dissolve ? 0 : 1)
                    .frame(height: 18)
            }

            if onSkip != nil {
                VStack {
                    Spacer()
                    Text("轻点任意位置立即开始")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.76))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .bojiControlGlass(in: Capsule())
                        .opacity(dissolve ? 0 : 1)
                        .padding(.bottom, 36)
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { onSkip?() }
        .bojiOnChange(of: assembled) { _, _ in pulse() }
        .bojiOnChange(of: isGo) { _, go in
            guard go, !reduceMotion, style == .strength else { dissolve = false; return }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(240))
                withAnimation(.easeInOut(duration: 0.28)) { dissolve = true }
            }
        }
        .onAppear { pulse() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isGo ? "开始" : "倒计时 \(value ?? 0)")
        .accessibilityAddTraits(.updatesFrequently)
    }

    private func pulse() {
        guard !reduceMotion else { return }
        glow = 1
        withAnimation(.easeOut(duration: 0.8)) { glow = 0 }
    }

    // MARK: 四色带拼出 B

    private func pieceColor(_ layer: BojiLogoGeometry.Layer) -> Color {
        switch layer {
        case .stem: return Color(red: 0.46, green: 0.50, blue: 0.57)
        case .bowl: return Color(red: 0.58, green: 0.70, blue: 0.86)
        case .ribbon: return Color(red: 0.45, green: 0.61, blue: 0.80)
        case .cap: return Color(red: 0.86, green: 0.89, blue: 0.94)
        }
    }

    /// 拼上的顺序：竖笔（从左）→ 顶盖（从上）→ 碗形（从右）→ GO 时斜带（从左下）补齐。
    private static let order: [BojiLogoGeometry.Layer] = [.stem, .cap, .bowl, .ribbon]

    private func entry(_ layer: BojiLogoGeometry.Layer) -> CGSize {
        switch layer {
        case .stem: return CGSize(width: -260, height: 0)
        case .cap: return CGSize(width: 0, height: -260)
        case .bowl: return CGSize(width: 260, height: 0)
        case .ribbon: return CGSize(width: -200, height: 200)
        }
    }

    private var logo: some View {
        ZStack {
            // 还没拼上的位置留一道很淡的影子，让人看出是在拼一个 B。
            ForEach(BojiLogoGeometry.Layer.allCases, id: \.self) { layer in
                BojiLogoPiece(layer: layer).fill(Color.white.opacity(0.05))
            }
            ForEach(Array(Self.order.enumerated()), id: \.offset) { index, layer in
                let shown = index < assembled
                BojiLogoPiece(layer: layer)
                    .fill(pieceColor(layer))
                    .offset(shown || reduceMotion ? .zero : entry(layer))
                    .opacity(shown ? 1 : 0)
            }
            // GO：完整的 B 闪一下柔白高光（常驻节点仅改 opacity，避免 GO 当帧临时插节点与 plusLighter 管线切换掉帧）。
            ZStack { ForEach(BojiLogoGeometry.Layer.allCases, id: \.self) { BojiLogoPiece(layer: $0) } }
                .foregroundStyle(Color.white)
                .opacity(isGo && !dissolve ? 0.36 : 0)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.28), value: isGo)
        }
        .aspectRatio(BojiLogoGeometry.canvas.width / BojiLogoGeometry.canvas.height, contentMode: .fit)
    }

    // MARK: 跑步版：路线一笔一笔画出来

    private var route: some View {
        ZStack {
            BojiCountdownRoute()
                .stroke(Color.white.opacity(0.08), style: StrokeStyle(lineWidth: 14, lineCap: .round, lineJoin: .round))
            BojiCountdownRoute()
                // 3 → 1/4，2 → 2/4，1 → 3/4，GO → 首尾闭合。
                .trim(from: 0, to: CGFloat(assembled) / 4)
                .stroke(accent, style: StrokeStyle(lineWidth: 14, lineCap: .round, lineJoin: .round))
            if isGo {
                // 小圆点（你）开始沿着路线跑。
                BojiCountdownRoute()
                    .trim(from: runnerPhase, to: min(1, runnerPhase + 0.001))
                    .stroke(Color.white, style: StrokeStyle(lineWidth: 26, lineCap: .round))
                    .shadow(color: accent, radius: 10)
                    .onAppear {
                        guard !reduceMotion else { return }
                        runnerPhase = 0
                        withAnimation(.linear(duration: 2.4).repeatForever(autoreverses: false)) { runnerPhase = 0.999 }
                    }
            }
        }
    }
}


// MARK: - BUILD182 #16：训前准备页的「按住开始」和设备状态胶囊

/// 按住 0.6 秒开始：进度沿着按钮描一圈，中途松手取消（防误触），读屏双击直接开始。
struct BojiHoldToStartButton: View {
    let title: String
    var accent: Color = BojiColor.emerald
    var enabled: Bool = true
    /// BUILD188 #3：结束确认页复用这个按钮（「按住 结束训练」），图标和读屏文字可以换。
    var symbol: String = "play.fill"
    var accessibilityText: String = "开始训练"
    let action: () -> Void

    @GestureState private var pressing = false
    @State private var progress: CGFloat = 0
    @State private var fired = false

    var body: some View {
        ZStack {
            // iOS 26 原生曜石黑液态玻璃胶囊（深色模式自动反转为霜白玻璃），按住时描出细腻亮边进度环
            Color.clear
                .bojiProminentGlass(in: Capsule(), interactive: true)
                .opacity(enabled ? 1 : 0.38)
            Capsule()
                .trim(from: 0, to: progress)
                .stroke(BojiColor.invertedInk.opacity(0.92), style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                .padding(2.5)
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .bold))
                Text(pressing ? "继续按住…" : title)
                    .font(.system(size: 17, weight: .bold))
            }
            .foregroundStyle(BojiColor.invertedInk)
        }
        .frame(height: 58)
        .scaleEffect(pressing ? 0.97 : 1)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: pressing)
        .contentShape(Capsule())
        .gesture(
            LongPressGesture(minimumDuration: 0.6)
                .updating($pressing) { value, state, _ in state = value }
                .onEnded { _ in
                    guard enabled, !fired else { return }
                    fired = true
                    BojiHaptics.success()
                    action()
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(1))
                        fired = false
                    }
                }
        )
        .bojiOnChange(of: pressing) { _, isPressing in
            guard enabled else { return }
            if isPressing {
                BojiHaptics.tick()
                withAnimation(.linear(duration: 0.6)) { progress = 1 }
            } else {
                withAnimation(.easeOut(duration: 0.2)) { progress = 0 }
            }
        }
        .allowsHitTesting(enabled)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { if enabled { action() } }
    }
}

/// 设备辅助的一枚状态胶囊：轻点开 / 关，长按看说明；设备不可用时变灰，点一下直接说原因。
struct BojiAssistChip: View {
    let symbol: String
    let title: String
    let isOn: Bool
    let available: Bool
    let unavailableHint: String
    let helpTitle: String
    let helpText: String
    let onToggle: () -> Void

    @State private var showHelp = false

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(available ? (isOn ? BojiColor.emerald : BojiColor.textTertiary) : Color.orange)
                .frame(width: 6, height: 6)
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .foregroundStyle(BojiColor.textPrimary.opacity(available ? 1 : 0.5))
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(Color.primary.opacity(isOn && available ? 0.10 : 0.05), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(isOn && available ? 0.18 : 0.08), lineWidth: 0.8))
        .contentShape(Capsule())
        .onTapGesture {
            if available {
                BojiHaptics.selection()
                onToggle()
            } else {
                BojiHaptics.warning()
                showHelp = true
            }
        }
        .onLongPressGesture(minimumDuration: 0.45) {
            BojiHaptics.tick()
            showHelp = true
        }
        .popover(isPresented: $showHelp) {
            VStack(alignment: .leading, spacing: 8) {
                Text(helpTitle).font(.headline)
                Text(helpText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !available, !unavailableHint.isEmpty {
                    Text(unavailableHint)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("去系统设置") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                    .font(.footnote.weight(.semibold))
                }
            }
            .padding(18)
            .frame(width: 300)
            .bojiAdaptation(popover: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(available ? (isOn ? "已开启" : "已关闭") : "不可用")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { if available { onToggle() } else { showHelp = true } }
        .accessibilityAction(named: "说明") { showHelp = true }
    }
}

// MARK: - v13 #5：强触感 + 压低背景音乐的组间休息提醒引擎（前台 + 音频闪避 + 3-2-1 + 结束三连重震）

final class BojiRestAlertAudio: @unchecked Sendable {
    static let shared = BojiRestAlertAudio()

    private let queue = DispatchQueue(label: "boji.rest.alert.audio.v13", qos: .userInteractive)
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var preBuffer: AVAudioPCMBuffer?
    private var tickBuffers: [Int: AVAudioPCMBuffer] = [:]
    private var doneBuffer: AVAudioPCMBuffer?
    private var ready = false
    private var sessionActive = false
    private var restoreWorkItem: DispatchWorkItem?

    private init() {}

    func prepare() {
        queue.async { [weak self] in
            self?.prepareLocked()
        }
    }

    func playPreAlert() {
        queue.async { [weak self] in
            guard let self else { return }
            self.prepareLocked()
            guard let buf = self.preBuffer else { return }
            self.playBufferLocked(buf, restoreAfter: 1.2)
        }
    }

    func playTick(_ step: Int) {
        queue.async { [weak self] in
            guard let self else { return }
            self.prepareLocked()
            guard let buf = self.tickBuffers[step] else { return }
            self.playBufferLocked(buf, restoreAfter: 1.4)
        }
    }

    func playFinished() {
        queue.async { [weak self] in
            guard let self else { return }
            self.prepareLocked()
            guard let buf = self.doneBuffer else { return }
            self.playBufferLocked(buf, restoreAfter: 2.2)
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.restoreWorkItem?.cancel()
            self.restoreWorkItem = nil
            if self.player.isPlaying { self.player.stop() }
            if self.engine.isRunning { self.engine.stop() }
            self.unduckLocked()
        }
    }

    private func prepareLocked() {
        guard !ready else { return }
        let sr = 44_100.0
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 1) else { return }
        preBuffer = Self.makeBuffer(format, Self.synthDoubleChime(sampleRate: sr))
        tickBuffers[3] = Self.makeBuffer(format, Self.synthStrike([659.25], duration: 0.28, sampleRate: sr, gain: 0.72, tau: 0.09))
        tickBuffers[2] = Self.makeBuffer(format, Self.synthStrike([783.99], duration: 0.28, sampleRate: sr, gain: 0.78, tau: 0.09))
        tickBuffers[1] = Self.makeBuffer(format, Self.synthStrike([987.77], duration: 0.30, sampleRate: sr, gain: 0.84, tau: 0.10))
        doneBuffer = Self.makeBuffer(format, Self.synthTripleBell(sampleRate: sr))
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        engine.prepare()
        ready = true
    }

    private func playBufferLocked(_ buffer: AVAudioPCMBuffer, restoreAfter: TimeInterval) {
        restoreWorkItem?.cancel()
        restoreWorkItem = nil
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers, .duckOthers])
        try? session.setActive(true)
        sessionActive = true
        if !engine.isRunning { try? engine.start() }
        guard engine.isRunning else {
            unduckLocked()
            return
        }
        player.scheduleBuffer(buffer, at: nil, options: .interrupts, completionHandler: nil)
        if !player.isPlaying { player.play() }
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.player.stop()
            self.engine.stop()
            self.unduckLocked()
        }
        restoreWorkItem = item
        queue.asyncAfter(deadline: .now() + restoreAfter, execute: item)
    }

    private func unduckLocked() {
        guard sessionActive else { return }
        sessionActive = false
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        if !BojiAirPodsMotionService.isBackgroundAudioKeepaliveActive {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    private static func makeBuffer(_ format: AVAudioFormat, _ samples: [Float]) -> AVAudioPCMBuffer? {
        guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let ch = buf.floatChannelData?[0] else { return nil }
        buf.frameLength = AVAudioFrameCount(samples.count)
        for (i, v) in samples.enumerated() { ch[i] = v }
        return buf
    }

    private static func synthStrike(_ freqs: [Double], duration: Double, sampleRate: Double, gain: Double, tau: Double) -> [Float] {
        let count = Int(sampleRate * duration)
        let norm = 1.0 / Double(max(1, freqs.count))
        return (0..<count).map { i in
            let t = Double(i) / sampleRate
            let attack = min(1.0, t / 0.0025)
            var s = 0.0
            for f in freqs {
                s += sin(2 * .pi * f * t) * exp(-t / tau)
                s += 0.38 * sin(2 * .pi * f * 3.0 * t) * exp(-t / (tau * 0.42))
                s += 0.16 * sin(2 * .pi * f * 5.4 * t) * exp(-t / (tau * 0.22))
            }
            return Float(max(-0.98, min(0.98, s * norm * attack * gain)))
        }
    }

    private static func mix(into buf: inout [Float], clip: [Float], at startSec: Double, sampleRate: Double) {
        let offset = Int(startSec * sampleRate)
        let end = offset + clip.count
        if end > buf.count { buf.append(contentsOf: repeatElement(0, count: end - buf.count)) }
        for i in 0..<clip.count {
            buf[offset + i] = max(-0.98, min(0.98, buf[offset + i] + clip[i]))
        }
    }

    private static func synthDoubleChime(sampleRate: Double) -> [Float] {
        var out: [Float] = []
        mix(into: &out, clip: synthStrike([1046.5, 523.25], duration: 0.34, sampleRate: sampleRate, gain: 0.82, tau: 0.11), at: 0.00, sampleRate: sampleRate)
        mix(into: &out, clip: synthStrike([1318.5, 659.25], duration: 0.46, sampleRate: sampleRate, gain: 0.88, tau: 0.15), at: 0.18, sampleRate: sampleRate)
        return out
    }

    private static func synthTripleBell(sampleRate: Double) -> [Float] {
        var out: [Float] = []
        mix(into: &out, clip: synthStrike([880.0, 1108.73, 1318.5], duration: 0.48, sampleRate: sampleRate, gain: 0.88, tau: 0.16), at: 0.00, sampleRate: sampleRate)
        mix(into: &out, clip: synthStrike([880.0, 1108.73, 1318.5], duration: 0.48, sampleRate: sampleRate, gain: 0.92, tau: 0.16), at: 0.32, sampleRate: sampleRate)
        mix(into: &out, clip: synthStrike([880.0, 1108.73, 1318.5, 1760.0], duration: 0.92, sampleRate: sampleRate, gain: 0.95, tau: 0.28), at: 0.64, sampleRate: sampleRate)
        return out
    }
}

@MainActor
final class BojiRestAlertEngine {
    static let shared = BojiRestAlertEngine()

    private static let stateLock = NSLock()
    private nonisolated(unsafe) static var _hasActiveTimer = false
    private nonisolated(unsafe) static var _isAppActive = true
    /// 供 UNUserNotificationCenterDelegate.willPresent 线程安全判断前台或耳机语音保活期是否已由本引擎接管强提醒。
    nonisolated static var isManagingForegroundAlert: Bool {
        stateLock.lock()
        let hasTimer = _hasActiveTimer
        let active = _isAppActive
        stateLock.unlock()
        guard hasTimer else { return false }
        if active { return true }
        return BojiAirPodsMotionService.isBackgroundAudioKeepaliveActive && BojiVoiceCoach221.isRestVoiceHandlingActive
    }

    private var canDeliverAlertInCurrentState: Bool {
        UIApplication.shared.applicationState == .active
            || (BojiAirPodsMotionService.isBackgroundAudioKeepaliveActive && BojiVoiceCoach221.shared.canDeliverRestVoice)
    }

    private static func setHasActiveTimer(_ active: Bool) {
        stateLock.lock()
        _hasActiveTimer = active
        stateLock.unlock()
    }

    nonisolated static func setAppActiveState(_ active: Bool) {
        stateLock.lock()
        _isAppActive = active
        stateLock.unlock()
    }

    func setAppActive(_ active: Bool) {
        Self.setAppActiveState(active)
        if active, let deadline = activeDeadline, deadline <= Date() {
            activeDeadline = nil
            Self.setHasActiveTimer(false)
        }
    }

    private var engine: CHHapticEngine?
    private var engineStarted = false
    private var monitorTask: Task<Void, Never>?
    private var activeDeadline: Date?
    private let heavyFallback = UIImpactFeedbackGenerator(style: .heavy)
    private var lifecycleObservers: [NSObjectProtocol] = []

    private init() {
        Self.setAppActiveState(UIApplication.shared.applicationState == .active)
        let nc = NotificationCenter.default
        let resign = nc.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { _ in
            Self.setAppActiveState(false)
        }
        let background = nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            Self.setAppActiveState(false)
        }
        let active = nc.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Self.setAppActiveState(true)
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let deadline = self.activeDeadline, deadline <= Date() {
                    self.activeDeadline = nil
                    Self.setHasActiveTimer(false)
                }
            }
        }
        lifecycleObservers = [resign, background, active]
    }

    func sync(deadline: Date?, plannedSeconds: Int, alertsEnabled: Bool) {
        monitorTask?.cancel()
        monitorTask = nil
        activeDeadline = deadline
        Self.setAppActiveState(UIApplication.shared.applicationState == .active)
        guard alertsEnabled, let deadline, deadline.timeIntervalSinceNow > 0.2 else {
            Self.setHasActiveTimer(false)
            if deadline == nil { BojiRestAlertAudio.shared.stop() }
            return
        }
        Self.setHasActiveTimer(true)
        prepareHaptics()
        BojiRestAlertAudio.shared.prepare()

        let configured = min(90, max(5, UserDefaults.standard.object(forKey: "training.rest.preAlertSeconds") as? Int ?? 29))
        let total = max(1, plannedSeconds > 0 ? plannedSeconds : Int(deadline.timeIntervalSinceNow.rounded(.up)))
        let lead = min(configured, max(5, total / 2))

        monitorTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let preTime = deadline.addingTimeInterval(-TimeInterval(lead))
            if preTime.timeIntervalSinceNow > 0.3 {
                let wait = preTime.timeIntervalSinceNow
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled, self.activeDeadline == deadline else { return }
                if self.canDeliverAlertInCurrentState {
                    self.playPreAlert(remainingSeconds: lead)
                }
            }
            for step in [3, 2, 1] {
                let tickTime = deadline.addingTimeInterval(-TimeInterval(step))
                let wait = tickTime.timeIntervalSinceNow
                if wait > 0.15 {
                    try? await Task.sleep(for: .seconds(wait))
                    guard !Task.isCancelled, self.activeDeadline == deadline else { return }
                    if UIApplication.shared.applicationState == .active {
                        self.playCountdownTick(step)
                    }
                }
            }
            let finalWait = deadline.timeIntervalSinceNow
            if finalWait > 0 {
                try? await Task.sleep(for: .seconds(finalWait))
            }
            guard !Task.isCancelled, self.activeDeadline == deadline else { return }
            Self.setHasActiveTimer(false)
            self.activeDeadline = nil
            if self.canDeliverAlertInCurrentState {
                self.playRestFinished()
            }
        }
    }

    func stop() {
        monitorTask?.cancel()
        monitorTask = nil
        activeDeadline = nil
        Self.setHasActiveTimer(false)
        BojiRestAlertAudio.shared.stop()
    }

    func playPreAlert(remainingSeconds: Int = 29) {
        let voiced = BojiVoiceCoach221.shared.announceRestPreAlert(remainingSeconds: remainingSeconds)
        if !voiced {
            BojiRestAlertAudio.shared.playPreAlert()
        }
        playPattern(events: [
            CHHapticEvent(eventType: .hapticTransient, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.90),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.72)
            ], relativeTime: 0),
            CHHapticEvent(eventType: .hapticContinuous, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.72),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.50)
            ], relativeTime: 0.02, duration: 0.10),
            CHHapticEvent(eventType: .hapticTransient, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.96),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.80)
            ], relativeTime: 0.22),
            CHHapticEvent(eventType: .hapticContinuous, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.78),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.55)
            ], relativeTime: 0.24, duration: 0.12)
        ], fallbackVibrate: false)
    }

    func playCountdownTick(_ step: Int) {
        if !BojiVoiceCoach221.shared.isSpeaking {
            BojiRestAlertAudio.shared.playTick(step)
        }
        playPattern(events: [
            CHHapticEvent(eventType: .hapticTransient, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.85),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.68)
            ], relativeTime: 0)
        ], fallbackVibrate: false)
    }

    func playRestFinished() {
        let voiced = BojiVoiceCoach221.shared.announceRestFinished()
        if !voiced {
            BojiRestAlertAudio.shared.playFinished()
        }
        var events: [CHHapticEvent] = []
        for burst in 0..<3 {
            let t = Double(burst) * 0.36
            events.append(CHHapticEvent(eventType: .hapticTransient, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 1.0),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.85)
            ], relativeTime: t))
            events.append(CHHapticEvent(eventType: .hapticContinuous, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.95),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.65)
            ], relativeTime: t + 0.015, duration: 0.20))
        }
        playPattern(events: events, fallbackVibrate: true)
    }

    private func prepareHaptics() {
        heavyFallback.prepare()
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        if engine == nil {
            let created = try? CHHapticEngine()
            created?.isAutoShutdownEnabled = true
            created?.stoppedHandler = { [weak self] _ in
                Task { @MainActor in self?.engineStarted = false }
            }
            created?.resetHandler = { [weak self] in
                Task { @MainActor in
                    self?.engineStarted = false
                    if let eng = self?.engine, (try? eng.start()) != nil {
                        self?.engineStarted = true
                    }
                }
            }
            engine = created
        }
        if !engineStarted, let engine, (try? engine.start()) != nil {
            engineStarted = true
        }
    }

    private func playPattern(events: [CHHapticEvent], fallbackVibrate: Bool) {
        if engine == nil || !engineStarted { prepareHaptics() }
        if let engine {
            do {
                let pattern = try CHHapticPattern(events: events, parameterCurves: [])
                try engine.makePlayer(with: pattern).start(atTime: CHHapticTimeImmediate)
                return
            } catch {
                engineStarted = false
            }
        }
        if fallbackVibrate {
            AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
        } else {
            heavyFallback.impactOccurred(intensity: 1.0)
            heavyFallback.prepare()
        }
    }
}

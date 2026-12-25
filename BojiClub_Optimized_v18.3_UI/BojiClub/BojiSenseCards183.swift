import SwiftUI
import Combine

// MARK: - BUILD183 #17：Club AI 实验室「感知」两张半宽设备卡
//
// 原来 Apple Watch、AirPods 是两段长长的设置列表。现在首页只放两张深色玻璃小卡，用动画说明「它在识别」：
// · Apple Watch：一段实时滚动的腕部加速度波形。手表在线时波形活跃，每隔几秒出现一次「识别到一次动作」的波峰并弹 +1；
//   手表发来真实的自动记组事件时，用真实事件触发波峰。手表不在线时是一条平直的灰线。
// · AirPods：一个三维线框圆环（头部朝向），连接时跟着耳机的真实姿态转动；点一下头，圆环往下点一下并闪一次 ✓。
//   未连接时圆环静止、半透明。
// 两张卡点开都是设备详情页（原来的开关、教程、支持的动作、体验一下都在里面）。开了「减弱动态效果」只显示静态图形。

private let senseInk = Color(red: 0.07, green: 0.08, blue: 0.095)

struct B183SenseCardChrome<Art: View>: View {
    let title: String
    let online: Bool
    let status: String
    /// BUILD184 #2：不传时按 online 显示绿 / 灰；手表卡传入统一状态的颜色（如「未装 App」= 橙）。
    var dotColor: Color? = nil
    var pulsing: Bool = false
    @ViewBuilder let art: () -> Art

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                BojiStatusDotMark(
                    color: dotColor ?? (online ? Color(red: 0.36, green: 0.85, blue: 0.55) : Color.white.opacity(0.25)),
                    pulsing: pulsing,
                    size: 7
                )
            }
            art()
                .frame(maxWidth: .infinity)
                .frame(height: 74)
            Text(status)
                .font(.system(size: 13))
                .foregroundStyle(Color.white.opacity(0.6))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(senseInk, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 0.6))
        .environment(\.colorScheme, .dark)
    }
}

// MARK: Apple Watch

struct B183WatchSenseCard: View {
    @EnvironmentObject private var watchSync: BojiWatchSyncService

    /// BUILD184 #2：不再自带判断，统一用 `BojiSenseStatusKit`。
    private var state: BojiSenseStatusKit.WatchState { BojiSenseStatusKit.watchState(watchSync) }
    private var online: Bool { state == .ready || state == .live }
    private var offlineHint: String {
        switch state {
        case .checking: return "检测中…"
        case .unsupported: return "这台 iPhone 不支持"
        case .unpaired: return "未配对 Apple Watch"
        case .appNotInstalled: return "手表未安装 App"
        case .ready, .live: return ""
        }
    }

    var body: some View {
        B183SenseCardChrome(
            title: "Apple Watch",
            online: online,
            status: online ? BojiSenseStatusKit.watchText(state) + "  自动记组" + (watchSync.autoDetectEnabled ? "已开" : "已关") : offlineHint,
            dotColor: online ? Color(red: 0.36, green: 0.85, blue: 0.55) : (state == .appNotInstalled ? .orange : Color.white.opacity(0.25)),
            pulsing: state == .live
        ) {
            B183WristWaveform(active: online)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Apple Watch，" + (online ? BojiSenseStatusKit.watchText(state) + "，自动记组" + (watchSync.autoDetectEnabled ? "已开" : "已关") : offlineHint))
    }
}

/// 腕部加速度波形：基线噪声 + 周期性出现的一个「动作」波峰，波峰上方弹 +1。
struct B183WristWaveform: View {
    let active: Bool
    @EnvironmentObject private var watchSync: BojiWatchSyncService
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var realPeakAt: Date?
    @State private var count = 0

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !active || reduceMotion)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            // 演示节奏：每 3.2 秒一次动作；手表发来真实事件时用真实事件的时间。
            let period = 3.2
            let demoPhase = t.truncatingRemainder(dividingBy: period) / period
            let realAge = realPeakAt.map { context.date.timeIntervalSince($0) } ?? 99
            let peakProgress: Double? = realAge < 1.2 ? realAge / 1.2 : (realPeakAt == nil && active ? demoPhase : nil)
            Canvas { ctx, size in
                let w = size.width, h = size.height
                let mid = h * 0.62
                var path = Path()
                let steps = Int(w / 2)
                for i in 0...steps {
                    let x = CGFloat(i) / CGFloat(steps) * w
                    let p = Double(i) / Double(steps)
                    var y = mid
                    if active && !reduceMotion {
                        let primaryWave: Double = sin(p * 40.0 + t * 9.0) * 2.2
                        let secondaryWave: Double = sin(p * 13.0 - t * 5.0) * 1.6
                        y += CGFloat(primaryWave + secondaryWave)
                        if let peak = peakProgress {
                            // 波峰从右往左滚过去。
                            let center = 1.0 - peak
                            let d = (p - center) / 0.06
                            y -= CGFloat(exp(-d * d)) * h * 0.48
                        }
                    }
                    if i == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
                }
                let color = active ? Color(red: 0.706, green: 0.776, blue: 0.878) : Color.white.opacity(0.25)
                ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                if active && !reduceMotion, let peak = peakProgress, peak > 0.25, peak < 0.85 {
                    let x = w * CGFloat(1.0 - peak)
                    let alpha = 1 - abs(peak - 0.55) / 0.3
                    ctx.draw(Text("+1").font(.system(size: 13, weight: .bold, design: .rounded)).foregroundColor(.white.opacity(alpha)),
                             at: CGPoint(x: x, y: h * 0.1))
                }
            }
        }
        .onReceive(watchSync.$lastAutoEvent.dropFirst()) { _ in
            realPeakAt = Date()
            count += 1
        }
        .accessibilityHidden(true)
    }
}

// MARK: AirPods

struct B183AirPodsSenseCard: View {
    @EnvironmentObject private var airpods: BojiAirPodsMotionService

    var body: some View {
        let motionReady = airpods.isMotionHeadphoneConnected || airpods.isStreamingHeadMotion
        let nonMotion = airpods.isHeadphoneRouteActive && airpods.hasConfirmedNonMotionHeadphone
        let online = motionReady || (airpods.isHeadphoneRouteActive && !nonMotion)
        let statusText: String = {
            if nonMotion { return "普通耳机，不支持点头" }
            if online { return "点头确认  " + (airpods.nodConfirmEnabled ? "已开" : "已关") }
            return "戴上 AirPods"
        }()
        B183SenseCardChrome(
            title: "AirPods",
            online: online,
            status: statusText
        ) {
            B183HeadRing(active: motionReady)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("AirPods，" + statusText)
    }
}

/// 三维线框圆环：三条经纬圈，按耳机的俯仰 / 偏航 / 翻滚转动；俯仰快速下压再回来 = 一次点头，闪一次 ✓。
struct B183HeadRing: View {
    let active: Bool
    @EnvironmentObject private var airpods: BojiAirPodsMotionService
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var nodTracker = B183NodTracker()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !active || reduceMotion)) { context in
            let pitch = active ? airpods.currentPitchDeg : 0
            let yaw = active ? airpods.currentYawDeg : 0
            let roll = active ? airpods.currentRollDeg : 0
            let nodded = active && !reduceMotion && nodTracker.feed(pitch: pitch, at: context.date)
            Canvas { ctx, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                let r = min(size.width, size.height) * 0.42
                let p = pitch * .pi / 180, y = yaw * .pi / 180, rl = roll * .pi / 180
                func project(_ v: (Double, Double, Double)) -> CGPoint {
                    // 依次绕 Y（偏航）、X（俯仰）、Z（翻滚）旋转，再正交投影。
                    var (x0, y0, z0) = v
                    (x0, z0) = (x0 * cos(y) + z0 * sin(y), -x0 * sin(y) + z0 * cos(y))
                    (y0, z0) = (y0 * cos(p) - z0 * sin(p), y0 * sin(p) + z0 * cos(p))
                    (x0, y0) = (x0 * cos(rl) - y0 * sin(rl), x0 * sin(rl) + y0 * cos(rl))
                    _ = z0
                    return CGPoint(x: c.x + CGFloat(x0) * r, y: c.y + CGFloat(y0) * r)
                }
                let color = active ? Color(red: 0.706, green: 0.776, blue: 0.878) : Color.white.opacity(0.22)
                for ring in 0..<3 {
                    var path = Path()
                    for i in 0...48 {
                        let a = Double(i) / 48 * 2 * .pi
                        let v: (Double, Double, Double)
                        switch ring {
                        case 0: v = (cos(a), sin(a), 0)          // 正面
                        case 1: v = (cos(a), 0, sin(a))          // 水平（朝向）
                        default: v = (0, cos(a), sin(a))         // 侧面
                        }
                        let pt = project(v)
                        if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
                    }
                    ctx.stroke(path, with: .color(color.opacity(ring == 1 ? 1 : 0.6)), lineWidth: ring == 1 ? 1.6 : 1)
                }
                // 鼻尖方向的小点
                let nose = project((0, 0, 1))
                ctx.fill(Path(ellipseIn: CGRect(x: nose.x - 3, y: nose.y - 3, width: 6, height: 6)), with: .color(active ? .white : .white.opacity(0.3)))
            }
            .overlay(alignment: .topTrailing) {
                if nodded {
                    Text("✓ 识别到点头")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .frame(height: 20)
                        .background(Color(red: 0.36, green: 0.85, blue: 0.55).opacity(0.85), in: Capsule())
                        .transition(.opacity)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// 简单的点头识别：俯仰在 0.7 秒内往下超过 12° 又回到 5° 以内，算一次；识别后 ✓ 显示 1.2 秒。
final class B183NodTracker {
    private var baseline: Double?
    private var dippedAt: Date?
    private var shownUntil: Date?

    func feed(pitch: Double, at now: Date) -> Bool {
        if let until = shownUntil, now < until { return true }
        let base = baseline ?? pitch
        baseline = base * 0.97 + pitch * 0.03
        let delta = pitch - base
        if delta < -12 { if dippedAt == nil { dippedAt = now } }
        if let dipped = dippedAt {
            if now.timeIntervalSince(dipped) > 0.7 { dippedAt = nil }
            else if abs(delta) < 5 {
                dippedAt = nil
                shownUntil = now.addingTimeInterval(1.2)
                return true
            }
        }
        return false
    }
}

// MARK: 智能休息（与 Apple Watch / AirPods 同族深色玻璃实验室卡）

struct B183SmartRestSenseCard: View {
    let enabled: Bool
    let style: BojiSmartRestStyle
    let learnedCount: Int
    let recoveryLabel: String
    let recoverySlow: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var statusLine: String {
        guard enabled else { return "已关闭  当前使用固定倒计时" }
        if learnedCount > 0 {
            return "已学习 \(learnedCount) 个动作  \(recoveryLabel)"
        }
        return "按负荷与恢复动态调节  \(recoveryLabel)"
    }

    private var dotColor: Color {
        guard enabled else { return Color.white.opacity(0.25) }
        return recoverySlow ? Color(red: 0.96, green: 0.72, blue: 0.28) : Color(red: 0.36, green: 0.85, blue: 0.55)
    }

    private var compoundBenchmarkText: String {
        let base = Double(BojiSmartRest.MovementTier.machineCompound.defaultSeconds) * style.multiplier
        return BojiSmartRest.timeText(Int(base.rounded()))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("智能休息")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(enabled ? style.title : "已关闭")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(enabled ? Color(red: 0.78, green: 0.85, blue: 0.94) : Color.white.opacity(0.45))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(Color.white.opacity(enabled ? 0.10 : 0.06), in: Capsule())
                Spacer(minLength: 4)
                BojiStatusDotMark(
                    color: dotColor,
                    pulsing: enabled && !reduceMotion,
                    size: 7
                )
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.32))
            }

            HStack(spacing: 12) {
                B183RecoveryCurveArt(
                    active: enabled,
                    style: style,
                    accentColor: dotColor
                )
                .frame(maxWidth: .infinity)
                .frame(height: 68)

                B183RestDialArt(
                    active: enabled,
                    style: style,
                    benchmarkText: compoundBenchmarkText,
                    accentColor: dotColor
                )
                .frame(width: 68, height: 68)
            }

            HStack(spacing: 6) {
                Text(statusLine)
                    .font(.system(size: 13))
                    .foregroundStyle(Color.white.opacity(0.6))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 0)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(senseInk, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 0.6))
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("智能休息，\(enabled ? style.title : "已关闭")，\(statusLine)")
    }
}

/// 组间恢复衰减曲线：展现做完一组后心率与疲劳随时间平滑回落至「准备就绪」阈值。
struct B183RecoveryCurveArt: View {
    let active: Bool
    let style: BojiSmartRestStyle
    let accentColor: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var decayRate: Double {
        switch style {
        case .strength: return 2.15
        case .balanced: return 2.85
        case .compact: return 3.75
        }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !active || reduceMotion)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let phase = active && !reduceMotion ? (t * 0.24).truncatingRemainder(dividingBy: 1.0) : 0.72

            Canvas { ctx, size in
                let w = size.width
                let h = size.height
                let topPad: CGFloat = 10
                let bottomPad: CGFloat = 10
                let usableH = max(1, h - topPad - bottomPad)
                let readyY = topPad + usableH * 0.78

                // 恢复就绪虚线基线
                var baseLine = Path()
                baseLine.move(to: CGPoint(x: 0, y: readyY))
                baseLine.addLine(to: CGPoint(x: w, y: readyY))
                ctx.stroke(
                    baseLine,
                    with: .color(Color.white.opacity(0.14)),
                    style: StrokeStyle(lineWidth: 1, dash: [3, 4])
                )

                // 指数恢复曲线
                let k = decayRate
                func curveY(for p: Double) -> CGFloat {
                    let norm = exp(-k * p)
                    let gentleBreath = active && !reduceMotion ? sin(p * 10 - t * 2.4) * 0.018 * norm : 0
                    return topPad + usableH * CGFloat(0.84 - (norm * 0.76) + gentleBreath)
                }

                var curve = Path()
                let steps = 56
                for i in 0...steps {
                    let p = Double(i) / Double(steps)
                    let pt = CGPoint(x: CGFloat(p) * w, y: curveY(for: p))
                    if i == 0 { curve.move(to: pt) } else { curve.addLine(to: pt) }
                }

                // 曲线下方极淡科技填充
                var fillPath = curve
                fillPath.addLine(to: CGPoint(x: w, y: h - 2))
                fillPath.addLine(to: CGPoint(x: 0, y: h - 2))
                fillPath.closeSubpath()
                let iceLine = active ? Color(red: 0.706, green: 0.776, blue: 0.878) : Color.white.opacity(0.24)
                ctx.fill(
                    fillPath,
                    with: .linearGradient(
                        Gradient(colors: [iceLine.opacity(active ? 0.14 : 0.04), .clear]),
                        startPoint: CGPoint(x: 0, y: topPad),
                        endPoint: CGPoint(x: 0, y: h)
                    )
                )

                ctx.stroke(
                    curve,
                    with: .color(iceLine),
                    style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)
                )

                // 动态追踪光点
                let dotX = CGFloat(phase) * w
                let dotY = curveY(for: phase)
                let dotCenter = CGPoint(x: dotX, y: dotY)
                if active {
                    ctx.fill(
                        Path(ellipseIn: CGRect(x: dotCenter.x - 6.5, y: dotCenter.y - 6.5, width: 13, height: 13)),
                        with: .color(accentColor.opacity(0.26))
                    )
                }
                ctx.fill(
                    Path(ellipseIn: CGRect(x: dotCenter.x - 3, y: dotCenter.y - 3, width: 6, height: 6)),
                    with: .color(active ? accentColor : Color.white.opacity(0.35))
                )
            }
        }
        .accessibilityHidden(true)
    }
}

/// 精简精密刻度计时环：展示当前策略下的典型复合动作休息基准。
struct B183RestDialArt: View {
    let active: Bool
    let style: BojiSmartRestStyle
    let benchmarkText: String
    let accentColor: Color

    private var arcFraction: Double {
        switch style {
        case .strength: return 0.82
        case .balanced: return 0.66
        case .compact: return 0.50
        }
    }

    var body: some View {
        ZStack {
            Canvas { ctx, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let radius = min(size.width, size.height) * 0.44
                let tickCount = 24
                for i in 0..<tickCount {
                    let angle = (Double(i) / Double(tickCount)) * 2 * .pi - .pi / 2
                    let inner = radius - (i % 6 == 0 ? 4.5 : 2.5)
                    var tick = Path()
                    tick.move(to: CGPoint(x: center.x + CGFloat(cos(angle)) * inner, y: center.y + CGFloat(sin(angle)) * inner))
                    tick.addLine(to: CGPoint(x: center.x + CGFloat(cos(angle)) * radius, y: center.y + CGFloat(sin(angle)) * radius))
                    ctx.stroke(tick, with: .color(Color.white.opacity(i % 6 == 0 ? 0.24 : 0.11)), lineWidth: 1)
                }
            }

            Circle()
                .trim(from: 0, to: active ? arcFraction : 0.25)
                .stroke(
                    active ? Color(red: 0.706, green: 0.776, blue: 0.878) : Color.white.opacity(0.20),
                    style: StrokeStyle(lineWidth: 2.2, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .padding(5)
                .animation(.spring(response: 0.45, dampingFraction: 0.82), value: arcFraction)

            VStack(spacing: 0) {
                Text(benchmarkText)
                    .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(active ? .white : Color.white.opacity(0.45))
                Text("基准")
                    .font(.system(size: 8.5, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.46))
            }
        }
        .accessibilityHidden(true)
    }
}

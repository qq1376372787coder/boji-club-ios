import SwiftUI
import Combine

// MARK: - Club AI 实验室端侧智能卡片（BOJI Q1.0 动作识别 + 智能休息同族深色曜石玻璃）

private let senseInk = Color(red: 0.07, green: 0.08, blue: 0.095)

// MARK: BOJI Q1.0 动作识别展示卡（点击直达唯一 Apple Watch 页面，零套娃）

struct B183BojiQ1SenseCard: View {
    @EnvironmentObject private var watchSync: BojiWatchSyncService
    @ObservedObject private var quality = BojiSenseQualityCenter.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var watchState: BojiSenseStatusKit.WatchState { BojiSenseStatusKit.watchState(watchSync) }
    private var watchReady: Bool { watchState == .ready || watchState == .live }
    private var active: Bool { watchReady && watchSync.autoDetectEnabled }

    private var learnedCount: Int {
        _ = quality.q1TemplateRevision
        let keys = Set(BojiQ1PersonalTemplateStore.shared.allTemplates().map(\.exerciseKey))
            .union(quality.allStats.map(\.key))
        return keys.count
    }

    private var dotColor: Color {
        if active { return Color(red: 0.36, green: 0.85, blue: 0.55) }
        if watchState == .appNotInstalled { return Color(red: 0.96, green: 0.72, blue: 0.28) }
        return Color.white.opacity(0.28)
    }

    private var statusSummary: String {
        if active {
            return learnedCount > 0
                ? "已记住 \(learnedCount) 个动作节奏  Apple Watch 自动记组"
                : "戴上 Apple Watch 开练  自动识别组数与节奏"
        }
        if watchReady {
            return "自动识别已暂停  轻点前往 Apple Watch 开启"
        }
        if watchState == .appNotInstalled {
            return "在 Watch 应用安装薄肌俱乐部后即可启用"
        }
        return "连接 Apple Watch 后启用本地自动记组"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(BojiQ1ModelIdentity.shortTitle)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text("动作识别")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color(red: 0.78, green: 0.85, blue: 0.94))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(Color.white.opacity(0.10), in: Capsule())
                Spacer(minLength: 4)
                BojiStatusDotMark(
                    color: dotColor,
                    pulsing: watchState == .live && active && !reduceMotion,
                    size: 7
                )
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.32))
            }

            HStack(spacing: 12) {
                B183BojiQ1WaveArt(active: active, accentColor: dotColor)
                    .frame(maxWidth: .infinity)
                    .frame(height: 64)

                B183BojiQ1DialArt(active: active, learnedCount: learnedCount)
                    .frame(width: 68, height: 68)
            }

            HStack(spacing: 6) {
                Text(statusSummary)
                    .font(.system(size: 13))
                    .foregroundStyle(Color.white.opacity(0.62))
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
        .accessibilityLabel("\(BojiQ1ModelIdentity.shortTitle) 动作识别，\(statusSummary)")
    }
}

/// BOJI Q1.0 节律识别波形：连接时平顺呼吸律动，未连接时呈现克制的静态参考波形（不再是一条死横线）。
private struct B183BojiQ1WaveArt: View {
    let active: Bool
    let accentColor: Color
    @EnvironmentObject private var watchSync: BojiWatchSyncService
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var realPeakAt: Date?

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !active || reduceMotion)) { context in
            let t = active && !reduceMotion ? context.date.timeIntervalSinceReferenceDate : 0.0
            let period = 3.2
            let demoPhase = active && !reduceMotion ? (t.truncatingRemainder(dividingBy: period) / period) : 0.38
            let realAge = realPeakAt.map { context.date.timeIntervalSince($0) } ?? 99
            let peakProgress: Double = realAge < 1.2 ? realAge / 1.2 : demoPhase

            Canvas { ctx, size in
                let w = size.width
                let h = size.height
                let mid = h * 0.66

                var baseLine = Path()
                baseLine.move(to: CGPoint(x: 0, y: mid))
                baseLine.addLine(to: CGPoint(x: w, y: mid))
                ctx.stroke(
                    baseLine,
                    with: .color(Color.white.opacity(0.11)),
                    style: StrokeStyle(lineWidth: 1, dash: [3, 4])
                )

                var wave = Path()
                let steps = 64
                for i in 0...steps {
                    let p = Double(i) / Double(steps)
                    let x = CGFloat(p) * w
                    let center = 1.0 - peakProgress
                    let dist = (p - center) / 0.085
                    let pulse = exp(-dist * dist) * (active ? 0.50 : 0.24)
                    let ripple = active && !reduceMotion ? (sin(p * 22.0 + t * 4.5) * 0.032) : (sin(p * 18.0) * 0.018)
                    let y = mid - CGFloat(pulse + ripple) * h
                    if i == 0 { wave.move(to: CGPoint(x: x, y: y)) }
                    else { wave.addLine(to: CGPoint(x: x, y: y)) }
                }

                var fillPath = wave
                fillPath.addLine(to: CGPoint(x: w, y: h - 2))
                fillPath.addLine(to: CGPoint(x: 0, y: h - 2))
                fillPath.closeSubpath()

                let iceLine = active ? Color(red: 0.706, green: 0.776, blue: 0.878) : Color.white.opacity(0.30)
                ctx.fill(
                    fillPath,
                    with: .linearGradient(
                        Gradient(colors: [iceLine.opacity(active ? 0.16 : 0.06), .clear]),
                        startPoint: CGPoint(x: 0, y: 6),
                        endPoint: CGPoint(x: 0, y: h)
                    )
                )
                ctx.stroke(
                    wave,
                    with: .color(iceLine),
                    style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)
                )

                // 峰顶光点
                let peakX = CGFloat(1.0 - peakProgress) * w
                let peakY = mid - CGFloat(active ? 0.50 : 0.24) * h
                if active {
                    ctx.fill(
                        Path(ellipseIn: CGRect(x: peakX - 6.5, y: peakY - 6.5, width: 13, height: 13)),
                        with: .color(accentColor.opacity(0.24))
                    )
                }
                ctx.fill(
                    Path(ellipseIn: CGRect(x: peakX - 3, y: peakY - 3, width: 6, height: 6)),
                    with: .color(active ? accentColor : Color.white.opacity(0.36))
                )
            }
        }
        .onReceive(watchSync.$lastAutoEvent.dropFirst()) { _ in
            realPeakAt = Date()
        }
        .accessibilityHidden(true)
    }
}

/// 右侧紧凑状态圆环（与智能休息右侧刻度环同尺寸，形成双引擎视觉对齐）。
private struct B183BojiQ1DialArt: View {
    let active: Bool
    let learnedCount: Int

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
                .trim(from: 0, to: active ? 0.76 : 0.28)
                .stroke(
                    active ? Color(red: 0.706, green: 0.776, blue: 0.878) : Color.white.opacity(0.22),
                    style: StrokeStyle(lineWidth: 2.2, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .padding(5)

            VStack(spacing: 1) {
                if learnedCount > 0 {
                    Text("\(learnedCount)")
                        .font(.system(size: 14, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(active ? .white : Color.white.opacity(0.55))
                    Text("已学动作")
                        .font(.system(size: 8.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.48))
                } else {
                    Image(systemName: "applewatch")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(active ? .white : Color.white.opacity(0.50))
                    Text("自动记组")
                        .font(.system(size: 8.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.48))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: 智能休息（与 BOJI Q1.0 同族深色玻璃实验室卡）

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

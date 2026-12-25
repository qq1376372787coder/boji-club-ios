import SwiftUI
import Charts
import UIKit
import Lottie
import Motion

// MARK: - Monochrome Lottie Adapter

enum BojiLottieAsset: String {
    case brandPulse = "boji_brand_pulse"
    case checkPop = "boji_check_pop"
    case aiOrbit = "boji_ai_orbit"
    case emptyOrbit = "boji_empty_orbit"

    var fallbackSymbol: String {
        switch self {
        case .brandPulse: return "figure.strengthtraining.traditional"
        case .checkPop: return "checkmark.circle.fill"
        case .aiOrbit: return "sparkles"
        case .emptyOrbit: return "circle.dotted"
        }
    }
}

/// Renders minimal monochrome Lottie animations adapted automatically to Light/Dark Mode.
struct BojiLottieBadge: View {
    let asset: BojiLottieAsset
    var size: CGFloat = 56
    var loop: Bool = true
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var monochromeColor: LottieColor {
        colorScheme == .dark
            ? LottieColor(r: 0.96, g: 0.97, b: 0.98, a: 1.0)
            : LottieColor(r: 0.08, g: 0.09, b: 0.11, a: 1.0)
    }

    var body: some View {
        Group {
            if reduceMotion {
                Image(systemName: asset.fallbackSymbol)
                    .font(.system(size: size * 0.48, weight: .semibold))
                    .foregroundStyle(.primary)
            } else {
                LottieView(animation: loadedAnimation)
                    .playing(loopMode: loop ? .loop : .playOnce)
                    .configure { animView in
                        let provider = ColorValueProvider(monochromeColor)
                        animView.setValueProvider(provider, keypath: AnimationKeypath(keypath: "**.Stroke 1.Color"))
                        animView.setValueProvider(provider, keypath: AnimationKeypath(keypath: "**.Fill 1.Color"))
                    }
                    .id("\(asset.rawValue)-\(colorScheme == .dark ? "d" : "l")")
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private var loadedAnimation: LottieAnimation? {
        if Bundle.main.url(forResource: asset.rawValue, withExtension: "json") != nil,
           let anim = LottieAnimation.named(asset.rawValue) {
            return anim
        }
        if Bundle.main.url(forResource: asset.rawValue, withExtension: "json", subdirectory: "Animations") != nil,
           let anim = LottieAnimation.named(asset.rawValue, subdirectory: "Animations") {
            return anim
        }
        return nil
    }
}

// MARK: - Interruptible Physics Spring Controller (b3ll/Motion)

/// Drives velocity-preserving interruptible 1D physics springs for sheet detents and floating controls.
@MainActor
final class BojiSpringDriver: ObservableObject {
    @Published private(set) var value: CGFloat
    private let spring: SpringAnimation<CGFloat>

    init(initialValue: CGFloat = 0, response: CGFloat = 0.42, dampingRatio: CGFloat = 0.82) {
        self.value = initialValue
        self.spring = SpringAnimation<CGFloat>(initialValue: initialValue)
        self.spring.configure(response: response, dampingRatio: dampingRatio)
        self.spring.onValueChanged { [weak self] next in
            self?.value = next
        }
    }

    func jump(to target: CGFloat) {
        spring.stop()
        spring.updateValue(to: target, postValueChanged: false)
        value = target
    }

    func animate(to target: CGFloat, velocity: CGFloat = 0, response: CGFloat = 0.42, dampingRatio: CGFloat = 0.82) {
        spring.stop()
        spring.configure(response: response, dampingRatio: dampingRatio)
        spring.updateValue(to: value, postValueChanged: false)
        spring.toValue = target
        spring.velocity = velocity
        spring.start()
    }
}

/// Drives 2D velocity-preserving interruptible spring physics (e.g. corner-snapping rest timer).
@MainActor
final class BojiPointSpringDriver: ObservableObject {
    @Published private(set) var point: CGPoint
    private let spring: SpringAnimation<CGPoint>

    init(initial: CGPoint = .zero, response: Double = 0.40, dampingRatio: Double = 0.78) {
        self.point = initial
        self.spring = SpringAnimation<CGPoint>(initialValue: initial)
        self.spring.configure(response: CGFloat(response), dampingRatio: CGFloat(dampingRatio))
        self.spring.onValueChanged { [weak self] next in
            self?.point = next
        }
    }

    func jump(to target: CGPoint) {
        spring.stop()
        spring.updateValue(to: target, postValueChanged: false)
        point = target
    }

    func animate(to target: CGPoint, velocity: CGPoint = .zero) {
        spring.stop()
        spring.updateValue(to: point, postValueChanged: false)
        spring.toValue = target
        spring.velocity = velocity
        spring.start()
    }
}

// MARK: - Dual Concentric Progress Ring (Home Execution)

struct BojiDualRingGauge: View {
    /// Outer ring progress (Training completion 0...1)
    var outerProgress: Double
    /// Inner ring progress (Nutrition calories/protein 0...1)
    var innerProgress: Double
    var size: CGFloat = 72
    var outerColor: Color = .primary
    var innerColor: Color = Color(red: 0.12, green: 0.55, blue: 0.32)
    var centerText: String = ""
    var legend: String? = nil

    var body: some View {
        let clampedOuter = max(0, min(1, outerProgress))
        let clampedInner = max(0, min(1, innerProgress))
        VStack(spacing: 6) {
            ZStack {
                Circle()
                    .stroke(outerColor.opacity(0.22), lineWidth: 6)
                Circle()
                    .trim(from: 0, to: clampedOuter)
                    .stroke(outerColor, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))

                Circle()
                    .inset(by: 9)
                    .stroke(innerColor.opacity(0.22), lineWidth: 5)
                Circle()
                    .inset(by: 9)
                    .trim(from: 0, to: clampedInner)
                    .stroke(innerColor, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))

                Text(centerText)
                    .font(.system(size: max(11, size * 0.24), weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
            }
            .frame(width: size, height: size)
            if let legend, !legend.isEmpty {
                Text(legend)
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: clampedOuter)
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: clampedInner)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Scrubbable Haptic Ruler (SwiftPieces Pattern)

/// Precision haptic drag ruler for weight, height, target weight, and load entry.
struct BojiHapticRuler: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let unit: String
    var precision: Int = 1

    @State private var dragStartValue: Double?
    @State private var lastSteppedValue: Double = .nan
    @State private var typing = false
    @State private var draft = ""

    private var formattedValue: String {
        value.formatted(.number.precision(.fractionLength(0...precision)))
    }

    private func commitTypedValue() {
        let cleaned = draft.replacingOccurrences(of: ",", with: "")
        if let number = Double(cleaned) {
            let stepped = (number / step).rounded() * step
            value = min(range.upperBound, max(range.lowerBound, stepped))
            BojiHaptics.tick()
        }
        typing = false
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                if typing {
                    TextField(unit, text: $draft)
                        .keyboardType(precision == 0 ? .numberPad : .decimalPad)
                        .font(.system(size: 38, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 160)
                        .bojiOnChange(of: draft) { _, newValue in
                            let filtered = newValue.filter { $0.isNumber || $0 == "." }
                            if filtered != newValue { draft = filtered }
                        }
                    Button("完成") { commitTypedValue() }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(BojiColor.actionBlue)
                } else {
                    Button {
                        draft = formattedValue
                        typing = true
                        BojiHaptics.selection()
                    } label: {
                        Text(formattedValue)
                            .font(.system(size: 38, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(BojiColor.textPrimary)
                    }
                    .buttonStyle(.bojiTap)
                    .accessibilityHint("点按后用键盘输入")
                }
                Text(unit)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
            }

            GeometryReader { geo in
                let center = geo.size.width * 0.5
                let spacing: CGFloat = 11
                let majorEvery = precision == 0 ? 5 : 10
                let currentSteps = Int((value / step).rounded())
                let visibleSpan = Int(ceil(geo.size.width / spacing)) + 4
                let minStep = max(Int(ceil(range.lowerBound / step)), currentSteps - visibleSpan / 2)
                let maxStep = min(Int(floor(range.upperBound / step)), currentSteps + visibleSpan / 2)

                ZStack {
                    Canvas { ctx, size in
                        let baselineY = size.height * 0.72
                        for tick in minStep...max(minStep, maxStep) {
                            let dx = CGFloat(Double(tick) - value / step) * spacing
                            let x = center + dx
                            let isMajor = tick % majorEvery == 0
                            let isMid = tick % (majorEvery / 2) == 0
                            let h: CGFloat = isMajor ? 24 : (isMid ? 16 : 10)
                            let distFade = max(0.15, 1.0 - abs(dx) / (center + 1))
                            var path = Path()
                            path.move(to: CGPoint(x: x, y: baselineY - h))
                            path.addLine(to: CGPoint(x: x, y: baselineY))
                            ctx.opacity = (isMajor ? 0.82 : 0.35) * distFade
                            ctx.stroke(path, with: .color(.primary), lineWidth: isMajor ? 1.6 : 1.0)
                        }
                    }
                    Capsule()
                        .fill(Color.primary)
                        .frame(width: 2.5, height: 34)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 1)
                        .onChanged { gesture in
                            if dragStartValue == nil {
                                dragStartValue = value
                                lastSteppedValue = value
                            }
                            let start = dragStartValue ?? value
                            let deltaSteps = -gesture.translation.width / spacing
                            let raw = start + Double(deltaSteps) * step
                            let snapped = (max(range.lowerBound, min(range.upperBound, raw)) / step).rounded() * step
                            let rounded = (snapped * 100).rounded() / 100
                            if rounded != value {
                                value = rounded
                                if abs(rounded - lastSteppedValue) >= step * 0.9 {
                                    lastSteppedValue = rounded
                                    BojiHaptics.tick()
                                }
                            }
                        }
                        .onEnded { _ in
                            dragStartValue = nil
                        }
                )
            }
            .frame(height: 54)
        }
        .padding(.vertical, 6)
    }
}

// MARK: - Scrubbable Monochrome Charts (SwiftPieces Pattern)

struct BojiChartDatum: Identifiable {
    let date: Date
    let label: String
    let value: Double
    var id: String { "\(label)-\(date.timeIntervalSince1970)" }
}

private struct BojiPageRevealTokenKey: EnvironmentKey {
    static let defaultValue: Int = 1
}

/// v26：记录页（训练 / 饮食 / 身体）会话级入场动效锁（线程安全，供 View.init 与 body 同步读取）。
/// 同一 App 运行会话内，每个分页与主角组件最多只播放一次轻盈入场；
/// 之后无论切换底部 Tab、左右翻页、切换日/周/月、开关详情页或 SwiftUI 重建子视图，
/// 初始态直接为已完成态，彻底杜绝每次打开重播加载动画。
final class BojiRecordsRevealSession: @unchecked Sendable {
    static let shared = BojiRecordsRevealSession()
    private let lock = NSLock()
    private var revealedPages: Set<String> = []
    private var revealedWidgets: Set<String> = []

    func hasRevealedPage(_ page: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return revealedPages.contains(page)
    }

    func markPageRevealed(_ page: String) {
        lock.lock()
        defer { lock.unlock() }
        revealedPages.insert(page)
    }

    func hasRevealed(_ key: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return revealedWidgets.contains(key)
    }

    func markRevealed(_ key: String) {
        lock.lock()
        defer { lock.unlock() }
        revealedWidgets.insert(key)
    }

    func reset() {
        lock.lock()
        defer { lock.unlock() }
        revealedPages.removeAll()
        revealedWidgets.removeAll()
    }
}

extension EnvironmentValues {
    /// 记录页分页入场生长令牌：> 0 当前页可见并触发入场动画；0 后台预热中等待进入；-1 静态满态（替身页/已揭示页/海报）。
    var bojiPageRevealToken: Int {
        get { self[BojiPageRevealTokenKey.self] }
        set { self[BojiPageRevealTokenKey.self] = newValue }
    }
}

struct BojiScrubbableBarChart: View {
    let points: [BojiChartDatum]
    let unit: String
    var targetValue: Double? = nil
    var accent: Color = .primary
    var height: CGFloat = 176

    @State private var selectedIndex: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let idx = selectedIndex, points.indices.contains(idx) {
                HStack(spacing: 8) {
                    Text(points[idx].label)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text("\(points[idx].value.formatted(.number.precision(.fractionLength(0...1)))) \(unit)")
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Color.primary.opacity(0.07), in: Capsule())
            } else {
                Color.clear.frame(height: 24)
            }

            if points.isEmpty || points.contains(where: { $0.value > 0 }) {
                Chart {
                    if let targetValue, targetValue > 0 {
                        RuleMark(y: .value("目标", targetValue))
                            .foregroundStyle(Color.primary.opacity(0.28))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    }
                    ForEach(Array(points.enumerated()), id: \.offset) { idx, item in
                        let isSelected = selectedIndex == idx
                        BarMark(
                            x: .value("日期", item.label),
                            y: .value(unit, item.value)
                        )
                        .foregroundStyle(isSelected ? accent : accent.opacity(selectedIndex == nil ? 0.78 : 0.32))
                        .cornerRadius(5)
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading) { value in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(Color.primary.opacity(0.08))
                        AxisValueLabel().font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .chartXAxis {
                    AxisMarks { value in
                        AxisValueLabel().font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .frame(height: height)
                .chartOverlay { proxy in
                    GeometryReader { geo in
                        Rectangle()
                            .fill(Color.clear)
                            .contentShape(Rectangle())
                            // BUILD178g：原来是 DragGesture(minimumDistance: 0)——手指一落在图表上就被图表独占，
                            // 页面的上下滑动根本启动不了（记录页满屏都是图表，手指经常按在上面开始滑）。
                            // 改成「先轻按 0.15 秒、再横向拖动」才查看数值，快速上下滑直接交给页面滚动。
                            // BUILD183 #5：记录页三页可以左右滑动翻页了，改成按住 0.2 秒（手指移动不超过 8pt）再拖，快速横扫就是翻页。
                            .gesture(
                                LongPressGesture(minimumDuration: 0.2, maximumDistance: 8)
                                    .sequenced(before: DragGesture(minimumDistance: 0))
                                    .onChanged { value in
                                        guard case .second(true, let drag?) = value,
                                              !points.isEmpty, let plotFrame = proxy.bojiPlotFrame else { return }
                                        let frame = geo[plotFrame]
                                        let relX = max(0, min(frame.width, drag.location.x - frame.origin.x))
                                        let idx = min(points.count - 1, max(0, Int((relX / max(1, frame.width)) * CGFloat(points.count))))
                                        if selectedIndex != idx {
                                            selectedIndex = idx
                                            BojiHaptics.tick()
                                        }
                                    }
                                    .onEnded { _ in
                                        selectedIndex = nil
                                    }
                            )
                    }
                }
            } else {
                // v18：一整周都是 0 时不再画一块空白坐标系，改成一排淡灰占位柱 + 一句话。
                placeholderBars
                    .frame(height: height)
            }
        }
    }

    private static let placeholderRatios: [CGFloat] = [0.36, 0.58, 0.44, 0.72, 0.5, 0.64, 0.4]

    private var placeholderBars: some View {
        let dense = points.count > 10
        return VStack(spacing: 6) {
            HStack(alignment: .bottom, spacing: dense ? 3 : 8) {
                ForEach(Array(points.enumerated()), id: \.offset) { idx, _ in
                    RoundedRectangle(cornerRadius: dense ? 2 : 5, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                        .frame(height: max(6, (height - 24) * Self.placeholderRatios[idx % Self.placeholderRatios.count]))
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
            .overlay {
                Text("还没有数据")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            if !dense {
                HStack(spacing: 8) {
                    ForEach(Array(points.enumerated()), id: \.offset) { _, item in
                        Text(item.label)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .accessibilityLabel("暂无数据")
    }
}

struct BojiScrubbableLineChart: View {
    let points: [BojiChartDatum]
    let unit: String
    var targetValue: Double? = nil
    var accent: Color = .primary
    var height: CGFloat = 176

    @State private var selectedIndex: Int?

    private var domain: ClosedRange<Double> {
        let vals = points.map(\.value) + (targetValue.map { [$0] } ?? [])
        let low = vals.min() ?? 0
        let high = vals.max() ?? 100
        let pad = max(1.0, (high - low) * 0.18)
        return max(0, low - pad)...(high + pad)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let idx = selectedIndex, points.indices.contains(idx) {
                HStack(spacing: 8) {
                    Text(points[idx].label)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text("\(points[idx].value.formatted(.number.precision(.fractionLength(0...1)))) \(unit)")
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Color.primary.opacity(0.07), in: Capsule())
            } else {
                Color.clear.frame(height: 24)
            }

            Chart {
                if let targetValue, targetValue > 0 {
                    RuleMark(y: .value("目标", targetValue))
                        .foregroundStyle(Color.primary.opacity(0.3))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                }
                ForEach(Array(points.enumerated()), id: \.offset) { idx, item in
                    LineMark(
                        x: .value("日期", item.date),
                        y: .value(unit, item.value)
                    )
                    .foregroundStyle(accent)
                    .interpolationMethod(.catmullRom)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))

                    AreaMark(
                        x: .value("日期", item.date),
                        yStart: .value("下限", domain.lowerBound),
                        yEnd: .value(unit, item.value)
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: [accent.opacity(0.16), accent.opacity(0.0)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .interpolationMethod(.catmullRom)

                    PointMark(
                        x: .value("日期", item.date),
                        y: .value(unit, item.value)
                    )
                    .symbolSize(selectedIndex == idx ? 70 : 22)
                    .foregroundStyle(accent)
                }
            }
            .chartYScale(domain: domain)
            .chartYAxis {
                AxisMarks(position: .leading) {
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(Color.primary.opacity(0.08))
                    AxisValueLabel().font(.caption2).foregroundStyle(.secondary)
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) {
                    AxisValueLabel(format: .dateTime.month(.defaultDigits).day(.defaultDigits))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(height: height)
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Rectangle()
                        .fill(Color.clear)
                        .contentShape(Rectangle())
                        .gesture(
                            LongPressGesture(minimumDuration: 0.2, maximumDistance: 8)
                                .sequenced(before: DragGesture(minimumDistance: 0))
                                .onChanged { value in
                                    guard case .second(true, let drag?) = value,
                                          !points.isEmpty, let plotFrame = proxy.bojiPlotFrame else { return }
                                    let frame = geo[plotFrame]
                                    let relX = max(0, min(frame.width, drag.location.x - frame.origin.x))
                                    if let date: Date = proxy.value(atX: relX),
                                       let nearest = points.enumerated().min(by: {
                                           abs($0.element.date.timeIntervalSince(date)) < abs($1.element.date.timeIntervalSince(date))
                                       })?.offset {
                                        if selectedIndex != nearest {
                                            selectedIndex = nearest
                                            BojiHaptics.tick()
                                        }
                                    }
                                }
                                .onEnded { _ in
                                    selectedIndex = nil
                                }
                        )
                }
            }
        }
    }
}

// MARK: - Unified Glass Chrome Helpers

struct BojiGlassCard<Content: View>: View {
    var radius: CGFloat = ListMetrics.cardCornerRadius
    var padding: CGFloat = BojiDS3.Space.card
    @ViewBuilder var content: () -> Content

    /// v18：历史调用点传过 16–26 的各种圆角、12–18 的各种内边距，同一页里卡片长得都不一样。
    /// 这里统一收口：整卡 27 圆角、小格子卡 22，内边距统一 16。
    /// 整卡（≥ 22）→ 27；小格子卡（17–21）→ 22，免得半宽小卡圆成胶囊；≤ 16 的内嵌块不动。
    private var resolvedRadius: CGFloat {
        if radius >= 22 { return ListMetrics.cardCornerRadius }
        if radius > 16 { return BojiDS3.Radius.media }
        return radius
    }
    private var resolvedPadding: CGFloat { (padding >= 12 && padding <= 18) ? BojiDS3.Space.card : padding }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            content()
        }
        .padding(resolvedPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .clubGlassEffect(in: RoundedRectangle(cornerRadius: resolvedRadius, style: .continuous))
        // 让行分隔线知道自己被垫了多少，从而把 64 / 21 的绝对缩进换算成相对缩进。
        .environment(\.clubCardContentInset, resolvedPadding)
    }
}

/// BUILD185 #1：和 BojiGlassCard 一样的排版，但不带背景（外层自己给实色底）。
struct BojiPlainPanel<Content: View>: View {
    var padding: CGFloat = BojiDS3.Space.card
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            content()
        }
        .padding(padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .environment(\.clubCardContentInset, padding)
    }
}

/// 统一实色内容卡：与 BojiCard 共享同一圆角与内边距阶梯。
struct BojiSolidCard<Content: View>: View {
    var radius: CGFloat = BojiDS3.Radius.card
    var padding: CGFloat = BojiDS3.Space.card
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            content()
        }
        .padding(padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .bojiDS3Card(radius: radius)
        .environment(\.clubCardContentInset, padding)
    }
}

// MARK: - Unified Donut Chart

struct BojiDonutSlice: Identifiable, Equatable {
    let id: String
    let title: String
    let value: Double
    let tint: Color
    var subtitle: String? = nil

    init(id: String? = nil, title: String, value: Double, tint: Color, subtitle: String? = nil) {
        self.id = id ?? title
        self.title = title
        self.value = max(0, value)
        self.tint = tint
        self.subtitle = subtitle
    }
}

struct BojiDonutChart: View {
    let slices: [BojiDonutSlice]
    var centerValue: String
    var centerLabel: String
    var size: CGFloat = 148
    var unitSuffix: String = ""

    private var nonZeroSlices: [BojiDonutSlice] {
        slices.filter { $0.value > 0.001 }
    }

    private var totalValue: Double {
        max(nonZeroSlices.reduce(0) { $0 + $1.value }, 0.001)
    }

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            ZStack {
                if nonZeroSlices.isEmpty {
                    Circle()
                        .stroke(BojiColor.inputSurface, lineWidth: 20)
                        .padding(10)
                } else {
                    if #available(iOS 17.0, *) {
                        Chart(nonZeroSlices) { slice in
                            SectorMark(
                                angle: .value(slice.title, slice.value),
                                innerRadius: .ratio(0.62),
                                angularInset: 2.0
                            )
                            .cornerRadius(5)
                            .foregroundStyle(slice.tint)
                        }
                        .chartLegend(.hidden)
                    } else {
                        BojiLegacyRing(slices: nonZeroSlices.map { ($0.title, $0.value, $0.tint) }, ratio: 0.62)
                    }
                }

                VStack(spacing: 1) {
                    Text(centerValue)
                        .font(.system(size: 17, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(BojiColor.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Text(centerLabel)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(BojiColor.textSecondary)
                }
                .padding(.horizontal, 12)
            }
            .frame(width: size, height: size)

            VStack(alignment: .leading, spacing: 8) {
                if nonZeroSlices.isEmpty {
                    Text("当前周期暂无分布数据")
                        .font(.caption)
                        .foregroundStyle(BojiColor.textSecondary)
                } else {
                    ForEach(nonZeroSlices) { slice in
                        let pct = Int(((slice.value / totalValue) * 100).rounded())
                        HStack(spacing: 8) {
                            Circle()
                                .fill(slice.tint)
                                .frame(width: 8, height: 8)
                            Text(slice.title)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(BojiColor.textPrimary)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            if let subtitle = slice.subtitle, !subtitle.isEmpty {
                                Text(subtitle)
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(BojiColor.textSecondary)
                            } else if !unitSuffix.isEmpty {
                                Text("\(Int(slice.value.rounded()))\(unitSuffix)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(BojiColor.textSecondary)
                            }
                            Text("\(pct)%")
                                .font(.caption2.weight(.semibold).monospacedDigit())
                                .foregroundStyle(BojiColor.textPrimary)
                                .frame(width: 34, alignment: .trailing)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

import SwiftUI

// MARK: - BUILD178c 加载动画：食物识别 / 日报生成
// 原则：一眼看得懂「正在做什么」，动效克制、连续、不闪烁；文字只保留一行当前步骤，不再堆一列说明。
// 所有动画都尊重「减弱动态效果」，后台或不可见时停止刷新。

/// 一行会轮换的状态文字（淡入淡出 + 轻微上移），下面三段细进度。
struct BojiStepTicker: View {
    let steps: [String]
    var interval: Double = 1.9
    var tint: Color = BojiColor.textPrimary
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var index = 0
    @State private var timer: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 10) {
            Text(steps.isEmpty ? "" : steps[index % max(1, steps.count)])
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundStyle(tint)
                .id(index)
                .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 6)), removal: .opacity.combined(with: .offset(y: -6))))
                .frame(height: 20)
            HStack(spacing: 5) {
                ForEach(steps.indices, id: \.self) { i in
                    Capsule()
                        .fill(i <= index % max(1, steps.count) ? tint : tint.opacity(0.15))
                        .frame(width: i == index % max(1, steps.count) ? 22 : 10, height: 4)
                }
            }
            .animation(.spring(response: 0.45, dampingFraction: 0.8), value: index)
        }
        .accessibilityElement(children: .combine)
        .onAppear {
            timer?.cancel()
            guard !reduceMotion, steps.count > 1 else { return }
            timer = Task { @MainActor in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(interval))
                    if Task.isCancelled { return }
                    // 停在最后一步，不再循环回第一步（循环会让人以为重新开始了）。
                    if index < steps.count - 1 { withAnimation(.easeInOut(duration: 0.35)) { index += 1 } }
                }
            }
        }
        .onDisappear { timer?.cancel(); timer = nil }
    }
}

/// 三色营养轨道：蛋白 / 碳水 / 脂肪三颗光点沿不同半径的轨道转，中心是食物或图标。
struct BojiMacroOrbit<Center: View>: View {
    var size: CGFloat = 180
    @ViewBuilder var center: () -> Center
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    private let orbits: [(Color, CGFloat, Double, Double)] = [
        (DataPalette134.protein, 0.50, 5.2, 0.0),
        (DataPalette134.carbs, 0.42, 3.8, 0.33),
        (DataPalette134.fat, 0.34, 2.9, 0.66)
    ]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: reduceMotion || scenePhase != .active)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            ZStack {
                ForEach(orbits.indices, id: \.self) { i in
                    let (color, ratio, period, offset) = orbits[i]
                    let radius = size * ratio
                    let angle = (t / period + offset) * 2 * .pi
                    Circle()
                        .stroke(color.opacity(0.14), style: StrokeStyle(lineWidth: 1, dash: [2, 5]))
                        .frame(width: radius * 2, height: radius * 2)
                    Circle()
                        .fill(color)
                        .frame(width: 9, height: 9)
                        .shadow(color: color.opacity(0.6), radius: 6)
                        .offset(x: CGFloat(cos(angle)) * radius, y: CGFloat(sin(angle)) * radius)
                }
                center()
            }
            .frame(width: size, height: size)
        }
        .accessibilityHidden(true)
    }
}

/// 扫描光带：从上到下柔和扫过，带两条极细的边光。
struct BojiScanSweep: View {
    var tint: Color = BojiColor.emerald
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: reduceMotion || scenePhase != .active)) { context in
            GeometryReader { geo in
                let cycle = 2.4
                let raw = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: cycle) / cycle
                // 往返：0→1→0，缓入缓出
                let p = 0.5 - 0.5 * cos(raw * 2 * .pi)
                let y = geo.size.height * CGFloat(p)
                ZStack(alignment: .top) {
                    LinearGradient(colors: [tint.opacity(0), tint.opacity(0.28), tint.opacity(0)], startPoint: .top, endPoint: .bottom)
                        .frame(height: 70)
                        .offset(y: y - 35)
                    Rectangle().fill(tint.opacity(0.85)).frame(height: 1.5).offset(y: y)
                        .shadow(color: tint, radius: 6)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 四角取景框。
struct BojiViewfinderCorners: View {
    var tint: Color = .white
    var length: CGFloat = 22
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            Path { p in
                p.move(to: CGPoint(x: 0, y: length)); p.addLine(to: .zero); p.addLine(to: CGPoint(x: length, y: 0))
                p.move(to: CGPoint(x: w - length, y: 0)); p.addLine(to: CGPoint(x: w, y: 0)); p.addLine(to: CGPoint(x: w, y: length))
                p.move(to: CGPoint(x: w, y: h - length)); p.addLine(to: CGPoint(x: w, y: h)); p.addLine(to: CGPoint(x: w - length, y: h))
                p.move(to: CGPoint(x: length, y: h)); p.addLine(to: CGPoint(x: 0, y: h)); p.addLine(to: CGPoint(x: 0, y: h - length))
            }
            .stroke(tint, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
        }
        .allowsHitTesting(false)
    }
}

/// 食物识别等待舞台。有照片：照片 + 扫描光带 + 取景框 + 营养轨道；文字/语音：营养轨道中心放图标。
struct BojiFoodRecognitionStage: View {
    var photo: Data?
    var isText: Bool
    var multipleMeals = false
    var quote: String = ""

    private var steps: [String] {
        if isText {
            return multipleMeals ? ["按时段拆分每一餐", "估算每样食物的份量", "核算热量与三大营养素"]
                                 : ["读懂你吃了什么", "估算份量与克重", "核算热量与三大营养素"]
        }
        return ["辨认餐盘里的食物", "按餐具比例估算份量", "核算热量与三大营养素"]
    }

    var body: some View {
        VStack(spacing: 18) {
            BojiMacroOrbit(size: 210) {
                if let photo {
                    ZStack {
                        FoodCutoutView(data: photo, backdrop: false, height: 132)
                            .frame(width: 132, height: 132)
                        BojiScanSweep(tint: BojiColor.emerald)
                            .frame(width: 140, height: 140)
                            .clipShape(RoundedRectangle(cornerRadius: 27, style: .continuous))
                        BojiViewfinderCorners(tint: BojiColor.textPrimary.opacity(0.85), length: 18)
                            .frame(width: 150, height: 150)
                    }
                } else {
                    ZStack {
                        Circle().fill(BojiColor.textPrimary).frame(width: 76, height: 76)
                        Image(systemName: multipleMeals ? "square.stack.3d.up.fill" : (isText ? "text.viewfinder" : "fork.knife"))
                            .font(.system(size: 28, weight: .semibold))
                            .foregroundStyle(BojiColor.invertedInk)
                            .bojiPulse()
                    }
                }
            }
            BojiStepTicker(steps: steps)
            if !quote.isEmpty {
                Text("「" + quote + "」")
                    .font(.system(size: 13))
                    .foregroundStyle(BojiColor.textTertiary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }
}

/// 日报/周报生成等待剧场：薄肌冷灰蓝 AI 星核像素光阵 + iOS 原生液态玻璃进度面板 + 轻盈骨架显影。
struct BojiReportComposingStage: View {
    var title = "正在为您生成今天的日报"
    var steps: [String] = ["整理今天的训练与饮食", "对照近七天的节奏", "核算营养缺口与恢复状态", "生成复盘与明日行动"]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 27, style: .continuous)
        ZStack(alignment: .bottom) {
            BojiBrandMosaicStage(mode: .ai, compact: true)
                .clipShape(shape)

            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(BojiColor.logoRibbon)
                        Text("AI 深度复盘中")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .bojiControlGlass(in: Capsule())

                    Spacer(minLength: 0)
                }
                .padding(.top, 4)

                Spacer(minLength: 52)

                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(title)
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(BojiColor.textPrimary)
                        BojiStepTicker(steps: steps, interval: 4.5, tint: BojiColor.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion || scenePhase != .active)) { context in
                        let t = context.date.timeIntervalSinceReferenceDate
                        let shimmer = CGFloat((t / 1.7).truncatingRemainder(dividingBy: 1))
                        VStack(alignment: .leading, spacing: 8) {
                            skeleton(width: 0.88, height: 10, shimmer: shimmer)
                            skeleton(width: 0.64, height: 8, shimmer: shimmer)
                            skeleton(width: 0.78, height: 8, shimmer: shimmer)
                        }
                    }

                    Text("通常 20–60 秒。可以先离开，写好后会通知你。")
                        .font(.system(size: 13))
                        .foregroundStyle(BojiColor.textTertiary)
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .bojiNativeGlassCard(radius: 22, lightTint: 0.56, darkTint: 0.36)
            }
            .padding(16)
        }
        .frame(maxWidth: .infinity, minHeight: 276, alignment: .leading)
        .clipShape(shape)
        .overlay(
            shape.strokeBorder(
                colorScheme == .dark ? Color.white.opacity(0.10) : BojiColor.outline.opacity(0.6),
                lineWidth: 0.6
            )
            .allowsHitTesting(false)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
    }

    private func skeleton(width: CGFloat, height: CGFloat, shimmer: CGFloat) -> some View {
        GeometryReader { geo in
            RoundedRectangle(cornerRadius: height / 2, style: .continuous)
                .fill(BojiColor.logoBowl.opacity(colorScheme == .dark ? 0.22 : 0.26))
                .overlay {
                    LinearGradient(colors: [.clear, Color.white.opacity(0.55), .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: geo.size.width * 0.35)
                        .offset(x: (shimmer * 1.7 - 0.35) * geo.size.width)
                        .blendMode(.plusLighter)
                }
                .clipShape(RoundedRectangle(cornerRadius: height / 2, style: .continuous))
                .frame(width: geo.size.width * width)
        }
        .frame(height: height)
    }
}

// MARK: - 半调点阵运动加载动效（Halftone Dot-Matrix Athletic Motion）
//
// 纯 SwiftUI Canvas + 2D 平滑融合有向距离场（SDF）实时渲染雕塑感圆点半调运动人像：
// - 支持连续自由流（targetPose == nil，用于建档加载 / 日报等待）
// - 支持状态驱动 9 帧编舞（targetPose == 0...8，登录页与 8 步引导每步丝滑衔接一个运动动作，
//   切到完成加载时从当前动作直接过渡进连续运动流，一镜到底零跳帧）。

struct BojiHalftoneMotionCanvas: View {
    var columns: Int = 26
    var rows: Int = 34
    var tint: Color? = nil
    var paused: Bool = false
    /// 非空时锁定并平滑过渡到指定编舞动作（0...8）；为 nil 时自动衔接连续运动流。
    var targetPose: Int? = nil
    /// 同一页面内切换选项时的细微动态重心偏移（-1...1）。
    var microOffset: CGFloat = 0

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var driver: HalftonePoseDriver

    init(
        columns: Int = 26,
        rows: Int = 34,
        tint: Color? = nil,
        paused: Bool = false,
        targetPose: Int? = nil,
        microOffset: CGFloat = 0
    ) {
        self.columns = columns
        self.rows = rows
        self.tint = tint
        self.paused = paused
        self.targetPose = targetPose
        self.microOffset = microOffset
        _driver = State(initialValue: HalftonePoseDriver(initialPoseIndex: targetPose))
    }

    private var dotColor: Color {
        if let tint { return tint }
        return colorScheme == .dark
            ? Color.white.opacity(0.86)
            : Color(white: 0.14)
    }

    fileprivate struct Pose: Sendable {
        var head: CGPoint
        var neck: CGPoint
        var chest: CGPoint
        var hip: CGPoint
        var lShoulder: CGPoint
        var lElbow: CGPoint
        var lHand: CGPoint
        var rShoulder: CGPoint
        var rElbow: CGPoint
        var rHand: CGPoint
        var lKnee: CGPoint
        var lFoot: CGPoint
        var rKnee: CGPoint
        var rFoot: CGPoint

        static func lerp(_ a: Pose, _ b: Pose, t: CGFloat) -> Pose {
            let clamped = max(0, min(1, t))
            func p(_ p1: CGPoint, _ p2: CGPoint) -> CGPoint {
                CGPoint(x: p1.x + (p2.x - p1.x) * clamped, y: p1.y + (p2.y - p1.y) * clamped)
            }
            return Pose(
                head: p(a.head, b.head),
                neck: p(a.neck, b.neck),
                chest: p(a.chest, b.chest),
                hip: p(a.hip, b.hip),
                lShoulder: p(a.lShoulder, b.lShoulder),
                lElbow: p(a.lElbow, b.lElbow),
                lHand: p(a.lHand, b.lHand),
                rShoulder: p(a.rShoulder, b.rShoulder),
                rElbow: p(a.rElbow, b.rElbow),
                rHand: p(a.rHand, b.rHand),
                lKnee: p(a.lKnee, b.lKnee),
                lFoot: p(a.lFoot, b.lFoot),
                rKnee: p(a.rKnee, b.rKnee),
                rFoot: p(a.rFoot, b.rFoot)
            )
        }
    }

    /// 连续渲染平滑驱动器：在帧循环中按真实 dt 做指数阻尼插值，切步与切加载流零跳帧。
    private final class HalftonePoseDriver {
        var current: Pose
        var lastTime: TimeInterval?
        var flowTime: Double = 0

        init(initialPoseIndex: Int?) {
            let idx = max(0, min(BojiHalftoneMotionCanvas.choreography.count - 1, initialPoseIndex ?? 6))
            self.current = BojiHalftoneMotionCanvas.choreography[idx]
        }

        func step(now: TimeInterval, targetPose: Int?, microOffset: CGFloat, reduceMotion: Bool) -> Pose {
            let dt: Double
            if let last = lastTime {
                dt = min(0.05, max(0.001, now - last))
            } else {
                dt = 1.0 / 60.0
            }
            lastTime = now

            let desired: Pose
            if let idx = targetPose {
                let clamped = max(0, min(BojiHalftoneMotionCanvas.choreography.count - 1, idx))
                var base = BojiHalftoneMotionCanvas.choreography[clamped]
                if microOffset != 0 {
                    let dx = microOffset * 0.022
                    let dy = abs(microOffset) * 0.010
                    base.head.x += dx
                    base.neck.x += dx * 0.85
                    base.chest.x += dx * 0.65
                    base.lShoulder.x += dx * 0.7
                    base.rShoulder.x += dx * 0.7
                    base.lHand.y -= dy
                    base.rHand.y += dy * 0.6
                }
                desired = base
            } else {
                flowTime += dt
                let seq = BojiHalftoneMotionCanvas.flowSequence
                let cycleDuration = 2.05
                let total = cycleDuration * Double(seq.count)
                let phase = flowTime.truncatingRemainder(dividingBy: total)
                let iA = Int(phase / cycleDuration) % seq.count
                let iB = (iA + 1) % seq.count
                let rawT = (phase - Double(iA) * cycleDuration) / cycleDuration
                let eased = CGFloat(rawT * rawT * (3 - 2 * rawT))
                desired = Pose.lerp(
                    BojiHalftoneMotionCanvas.choreography[seq[iA]],
                    BojiHalftoneMotionCanvas.choreography[seq[iB]],
                    t: eased
                )
            }

            if reduceMotion {
                current = desired
            } else {
                let speed = targetPose == nil ? 5.2 : 4.2
                let factor = CGFloat(1.0 - exp(-dt * speed))
                current = Pose.lerp(current, desired, t: factor)
            }

            var animated = current
            if !reduceMotion {
                let breatheFreq = targetPose == nil ? 2.6 : 1.7
                let breatheY = CGFloat(sin(now * breatheFreq)) * (targetPose == nil ? 0.011 : 0.008)
                let swayX = CGFloat(cos(now * 1.15)) * 0.006
                animated.head.y += breatheY
                animated.neck.y += breatheY
                animated.chest.y += breatheY
                animated.lShoulder.y += breatheY
                animated.rShoulder.y += breatheY
                animated.lHand.x += swayX
                animated.rHand.x -= swayX
            }
            return animated
        }
    }

    // 9 帧雕塑感连续编舞（登录 0 -> 方向 1 -> 性别经验 2 -> 身体数据 3 -> 健康 4 -> 运动 5 -> 定位 6 -> 通知 7 -> 智能 8）
    fileprivate static let choreography: [Pose] = [
        // 0. 登录页：静立蓄力（3/4 挺拔站姿，舒展沉静）
        Pose(
            head: CGPoint(x: 0.51, y: 0.19),
            neck: CGPoint(x: 0.505, y: 0.27),
            chest: CGPoint(x: 0.50, y: 0.36),
            hip: CGPoint(x: 0.495, y: 0.54),
            lShoulder: CGPoint(x: 0.38, y: 0.31),
            lElbow: CGPoint(x: 0.32, y: 0.44),
            lHand: CGPoint(x: 0.31, y: 0.56),
            rShoulder: CGPoint(x: 0.62, y: 0.315),
            rElbow: CGPoint(x: 0.68, y: 0.44),
            rHand: CGPoint(x: 0.67, y: 0.56),
            lKnee: CGPoint(x: 0.43, y: 0.71),
            lFoot: CGPoint(x: 0.41, y: 0.88),
            rKnee: CGPoint(x: 0.57, y: 0.71),
            rFoot: CGPoint(x: 0.60, y: 0.88)
        ),
        // 1. 第 1 步（训练方向）：起跑蓄势（微倾前探，动势初起）
        Pose(
            head: CGPoint(x: 0.57, y: 0.22),
            neck: CGPoint(x: 0.54, y: 0.29),
            chest: CGPoint(x: 0.51, y: 0.38),
            hip: CGPoint(x: 0.46, y: 0.54),
            lShoulder: CGPoint(x: 0.43, y: 0.33),
            lElbow: CGPoint(x: 0.33, y: 0.44),
            lHand: CGPoint(x: 0.27, y: 0.54),
            rShoulder: CGPoint(x: 0.61, y: 0.34),
            rElbow: CGPoint(x: 0.69, y: 0.42),
            rHand: CGPoint(x: 0.63, y: 0.50),
            lKnee: CGPoint(x: 0.39, y: 0.70),
            lFoot: CGPoint(x: 0.34, y: 0.87),
            rKnee: CGPoint(x: 0.56, y: 0.69),
            rFoot: CGPoint(x: 0.58, y: 0.88)
        ),
        // 2. 第 2 步（性别与经验）：哑铃备举（双臂屈肘提肩，力量感凝聚）
        Pose(
            head: CGPoint(x: 0.50, y: 0.20),
            neck: CGPoint(x: 0.50, y: 0.28),
            chest: CGPoint(x: 0.50, y: 0.37),
            hip: CGPoint(x: 0.50, y: 0.55),
            lShoulder: CGPoint(x: 0.37, y: 0.32),
            lElbow: CGPoint(x: 0.29, y: 0.43),
            lHand: CGPoint(x: 0.33, y: 0.30),
            rShoulder: CGPoint(x: 0.63, y: 0.32),
            rElbow: CGPoint(x: 0.71, y: 0.43),
            rHand: CGPoint(x: 0.67, y: 0.30),
            lKnee: CGPoint(x: 0.41, y: 0.71),
            lFoot: CGPoint(x: 0.39, y: 0.89),
            rKnee: CGPoint(x: 0.59, y: 0.71),
            rFoot: CGPoint(x: 0.61, y: 0.89)
        ),
        // 3. 第 3 步（身体数据）：深蹲稳态（下肢扎稳、重心沉稳）
        Pose(
            head: CGPoint(x: 0.56, y: 0.29),
            neck: CGPoint(x: 0.53, y: 0.36),
            chest: CGPoint(x: 0.49, y: 0.44),
            hip: CGPoint(x: 0.41, y: 0.58),
            lShoulder: CGPoint(x: 0.45, y: 0.39),
            lElbow: CGPoint(x: 0.56, y: 0.43),
            lHand: CGPoint(x: 0.68, y: 0.41),
            rShoulder: CGPoint(x: 0.56, y: 0.40),
            rElbow: CGPoint(x: 0.65, y: 0.45),
            rHand: CGPoint(x: 0.74, y: 0.43),
            lKnee: CGPoint(x: 0.54, y: 0.69),
            lFoot: CGPoint(x: 0.46, y: 0.87),
            rKnee: CGPoint(x: 0.62, y: 0.70),
            rFoot: CGPoint(x: 0.56, y: 0.88)
        ),
        // 4. 第 4 步（Apple 健康）：弓步律动（舒展跨步，生命活力）
        Pose(
            head: CGPoint(x: 0.53, y: 0.22),
            neck: CGPoint(x: 0.52, y: 0.30),
            chest: CGPoint(x: 0.50, y: 0.39),
            hip: CGPoint(x: 0.47, y: 0.55),
            lShoulder: CGPoint(x: 0.40, y: 0.34),
            lElbow: CGPoint(x: 0.29, y: 0.43),
            lHand: CGPoint(x: 0.22, y: 0.52),
            rShoulder: CGPoint(x: 0.60, y: 0.34),
            rElbow: CGPoint(x: 0.71, y: 0.41),
            rHand: CGPoint(x: 0.76, y: 0.33),
            lKnee: CGPoint(x: 0.34, y: 0.70),
            lFoot: CGPoint(x: 0.26, y: 0.87),
            rKnee: CGPoint(x: 0.62, y: 0.67),
            rFoot: CGPoint(x: 0.65, y: 0.87)
        ),
        // 5. 第 5 步（运动与健身）：爆发上推（双臂高举推举，力量巅峰）
        Pose(
            head: CGPoint(x: 0.50, y: 0.22),
            neck: CGPoint(x: 0.50, y: 0.30),
            chest: CGPoint(x: 0.50, y: 0.39),
            hip: CGPoint(x: 0.50, y: 0.56),
            lShoulder: CGPoint(x: 0.38, y: 0.34),
            lElbow: CGPoint(x: 0.27, y: 0.26),
            lHand: CGPoint(x: 0.32, y: 0.13),
            rShoulder: CGPoint(x: 0.62, y: 0.34),
            rElbow: CGPoint(x: 0.73, y: 0.26),
            rHand: CGPoint(x: 0.68, y: 0.13),
            lKnee: CGPoint(x: 0.41, y: 0.72),
            lFoot: CGPoint(x: 0.38, y: 0.89),
            rKnee: CGPoint(x: 0.59, y: 0.72),
            rFoot: CGPoint(x: 0.62, y: 0.89)
        ),
        // 6. 第 6 步（定位服务）：跨步冲刺（大步幅户外奔跑剪影）
        Pose(
            head: CGPoint(x: 0.60, y: 0.20),
            neck: CGPoint(x: 0.56, y: 0.28),
            chest: CGPoint(x: 0.53, y: 0.36),
            hip: CGPoint(x: 0.45, y: 0.53),
            lShoulder: CGPoint(x: 0.45, y: 0.31),
            lElbow: CGPoint(x: 0.30, y: 0.41),
            lHand: CGPoint(x: 0.18, y: 0.50),
            rShoulder: CGPoint(x: 0.62, y: 0.33),
            rElbow: CGPoint(x: 0.75, y: 0.38),
            rHand: CGPoint(x: 0.72, y: 0.28),
            lKnee: CGPoint(x: 0.32, y: 0.67),
            lFoot: CGPoint(x: 0.21, y: 0.84),
            rKnee: CGPoint(x: 0.61, y: 0.66),
            rFoot: CGPoint(x: 0.54, y: 0.86)
        ),
        // 7. 第 7 步（通知提醒）：舒展拉伸（单臂弧线过顶，恢复呼吸）
        Pose(
            head: CGPoint(x: 0.48, y: 0.21),
            neck: CGPoint(x: 0.49, y: 0.29),
            chest: CGPoint(x: 0.50, y: 0.38),
            hip: CGPoint(x: 0.51, y: 0.55),
            lShoulder: CGPoint(x: 0.39, y: 0.34),
            lElbow: CGPoint(x: 0.33, y: 0.47),
            lHand: CGPoint(x: 0.35, y: 0.58),
            rShoulder: CGPoint(x: 0.60, y: 0.32),
            rElbow: CGPoint(x: 0.66, y: 0.20),
            rHand: CGPoint(x: 0.54, y: 0.13),
            lKnee: CGPoint(x: 0.43, y: 0.72),
            lFoot: CGPoint(x: 0.40, y: 0.89),
            rKnee: CGPoint(x: 0.58, y: 0.72),
            rFoot: CGPoint(x: 0.61, y: 0.89)
        ),
        // 8. 第 8 步（智能功能）：收势凝神（均衡开放站姿，准备无缝转入加载流）
        Pose(
            head: CGPoint(x: 0.50, y: 0.19),
            neck: CGPoint(x: 0.50, y: 0.27),
            chest: CGPoint(x: 0.50, y: 0.36),
            hip: CGPoint(x: 0.50, y: 0.54),
            lShoulder: CGPoint(x: 0.38, y: 0.31),
            lElbow: CGPoint(x: 0.27, y: 0.41),
            lHand: CGPoint(x: 0.21, y: 0.50),
            rShoulder: CGPoint(x: 0.62, y: 0.31),
            rElbow: CGPoint(x: 0.73, y: 0.41),
            rHand: CGPoint(x: 0.79, y: 0.50),
            lKnee: CGPoint(x: 0.43, y: 0.71),
            lFoot: CGPoint(x: 0.41, y: 0.88),
            rKnee: CGPoint(x: 0.57, y: 0.71),
            rFoot: CGPoint(x: 0.59, y: 0.88)
        )
    ]

    /// 连续自由流（加载等待 / 建档阶段）的循环动作序列。
    fileprivate static let flowSequence: [Int] = [6, 5, 4, 3, 2]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: paused || reduceMotion || scenePhase != .active)) { context in
            let t = reduceMotion ? 0.35 : context.date.timeIntervalSinceReferenceDate
            let pose = driver.step(now: t, targetPose: targetPose, microOffset: microOffset, reduceMotion: reduceMotion)
            Canvas { ctx, size in
                drawHalftone(ctx: &ctx, size: size, pose: pose, time: t)
            }
        }
        .accessibilityHidden(true)
    }

    private func drawHalftone(ctx: inout GraphicsContext, size: CGSize, pose: Pose, time: Double) {
        let cellW = size.width / CGFloat(columns)
        let cellH = size.height / CGFloat(rows)
        let step = min(cellW, cellH)
        let originX = (size.width - step * CGFloat(columns)) * 0.5
        let originY = (size.height - step * CGFloat(rows)) * 0.5
        let maxR = step * 0.52
        let color = dotColor

        for row in 0..<rows {
            let ny = (CGFloat(row) + 0.5) / CGFloat(rows)
            for col in 0..<columns {
                let nx = (CGFloat(col) + 0.5) / CGFloat(columns)
                let p = CGPoint(x: nx, y: ny)
                let d = bodySDF(p, pose: pose)
                if d > 0.044 { continue }

                // 深度权重：核心圆点饱满、边缘细腻收细为微尘
                let edgeFade = max(0, min(1, (0.042 - d) / 0.112))
                // 左上柔光、右下厚重的雕塑明暗梯度
                let lightBias = 0.74 + 0.30 * ((1 - nx) * 0.42 + ny * 0.58)
                // 极克制的微光波纹呼吸感
                let wave = 0.94 + 0.06 * CGFloat(sin(Double(ny) * 7.5 - time * 2.4))
                let strength = max(0, min(1, edgeFade * lightBias * wave))
                if strength < 0.085 { continue }

                let radius = maxR * (0.16 + 0.84 * pow(strength, 0.84))
                let cx = originX + (CGFloat(col) + 0.5) * step
                let cy = originY + (CGFloat(row) + 0.5) * step
                let rect = CGRect(x: cx - radius, y: cy - radius, width: radius * 2, height: radius * 2)
                let alpha = Double(min(0.95, 0.22 + strength * 0.74))
                ctx.fill(Path(ellipseIn: rect), with: .color(color.opacity(alpha)))
            }
        }
    }

    private func bodySDF(_ p: CGPoint, pose: Pose) -> CGFloat {
        // 收腰 V 字雕塑躯干
        let waist = CGPoint(
            x: pose.chest.x * 0.42 + pose.hip.x * 0.58,
            y: pose.chest.y * 0.42 + pose.hip.y * 0.58
        )
        var d = hypot(p.x - pose.head.x, p.y - pose.head.y) - 0.052
        d = smin(d, sdCapsule(p, pose.neck, pose.chest, r: 0.052), k: 0.040)
        d = smin(d, sdCapsule(p, pose.chest, waist, r: 0.072), k: 0.045)
        d = smin(d, sdCapsule(p, waist, pose.hip, r: 0.068), k: 0.045)
        d = smin(d, sdCapsule(p, pose.lShoulder, pose.rShoulder, r: 0.048), k: 0.038)

        // 双臂
        d = smin(d, sdCapsule(p, pose.lShoulder, pose.lElbow, r: 0.037), k: 0.028)
        d = smin(d, sdCapsule(p, pose.lElbow, pose.lHand, r: 0.029), k: 0.022)
        d = smin(d, sdCapsule(p, pose.rShoulder, pose.rElbow, r: 0.037), k: 0.028)
        d = smin(d, sdCapsule(p, pose.rElbow, pose.rHand, r: 0.029), k: 0.022)

        // 双腿
        d = smin(d, sdCapsule(p, pose.hip, pose.lKnee, r: 0.060), k: 0.042)
        d = smin(d, sdCapsule(p, pose.lKnee, pose.lFoot, r: 0.044), k: 0.028)
        d = smin(d, sdCapsule(p, pose.hip, pose.rKnee, r: 0.060), k: 0.042)
        d = smin(d, sdCapsule(p, pose.rKnee, pose.rFoot, r: 0.044), k: 0.028)

        // 足部微接地体块
        d = smin(d, hypot(p.x - pose.lFoot.x, p.y - pose.lFoot.y) - 0.034, k: 0.018)
        d = smin(d, hypot(p.x - pose.rFoot.x, p.y - pose.rFoot.y) - 0.034, k: 0.018)
        return d
    }

    private func sdCapsule(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint, r: CGFloat) -> CGFloat {
        let pax = p.x - a.x, pay = p.y - a.y
        let bax = b.x - a.x, bay = b.y - a.y
        let denom = max(0.0001, bax * bax + bay * bay)
        let h = max(0, min(1, (pax * bax + pay * bay) / denom))
        return hypot(pax - bax * h, pay - bay * h) - r
    }

    private func smin(_ a: CGFloat, _ b: CGFloat, k: CGFloat) -> CGFloat {
        let h = max(k - abs(a - b), 0) / k
        return min(a, b) - h * h * k * 0.25
    }
}

/// 整页式点阵运动等待舞台（用于建档、AI 生成训练计划等核心等待）。
struct BojiHalftoneMotionStage: View {
    var statusText: String
    var subtitle: String? = nil
    var tint: Color? = nil

    var body: some View {
        VStack(spacing: 26) {
            Spacer(minLength: 24)
            BojiHalftoneMotionCanvas(columns: 28, rows: 36, tint: tint)
                .frame(maxWidth: 310, maxHeight: 400)
                .aspectRatio(28.0 / 36.0, contentMode: .fit)
            Spacer(minLength: 16)
            VStack(spacing: 6) {
                Text(statusText)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(BojiColor.textSecondary)
                    .contentTransition(.opacity)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 13))
                        .foregroundStyle(BojiColor.textTertiary)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 36)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(statusText)
    }
}

/// 单色曜石银微粒球（用于智能功能独立引导页：克制高级、无紫/蓝廉价 AI 感，后台自动停帧）。
struct BojiMonochromeParticleOrb: View {
    var active: Bool = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    private let particleCount = 78

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: reduceMotion || scenePhase != .active)) { context in
            let t = reduceMotion ? 1.2 : context.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
                let baseR = min(size.width, size.height) * 0.38
                let goldenAngle = Double.pi * (3.0 - sqrt(5.0))
                let rotY = t * (active ? 0.55 : 0.32)
                let rotX = sin(t * 0.42) * 0.38
                let cosY = cos(rotY), sinY = sin(rotY)
                let cosX = cos(rotX), sinX = sin(rotX)

                // 极柔单色底晕
                let haloRect = CGRect(
                    x: center.x - baseR * 1.12,
                    y: center.y - baseR * 1.12,
                    width: baseR * 2.24,
                    height: baseR * 2.24
                )
                let ink = colorScheme == .dark ? Color.white : Color(white: 0.10)
                ctx.fill(Path(ellipseIn: haloRect), with: .color(ink.opacity(active ? 0.07 : 0.04)))

                // 极细轨道环
                let ringRect = CGRect(
                    x: center.x - baseR * 1.05,
                    y: center.y - baseR * 1.05,
                    width: baseR * 2.1,
                    height: baseR * 2.1
                )
                ctx.stroke(
                    Path(ellipseIn: ringRect),
                    with: .color(ink.opacity(0.09)),
                    style: StrokeStyle(lineWidth: 0.8, dash: [3, 5])
                )

                for i in 0..<particleCount {
                    let frac = (Double(i) + 0.5) / Double(particleCount)
                    let y0 = 1.0 - 2.0 * frac
                    let ringR = sqrt(max(0.0, 1.0 - y0 * y0))
                    let theta = goldenAngle * Double(i)
                    let breathe = 1.0 + 0.06 * sin(t * 1.8 + Double(i) * 0.35)
                    let x0 = cos(theta) * ringR * breathe
                    let z0 = sin(theta) * ringR * breathe
                    let yb = y0 * breathe

                    // 3D 旋转投影
                    let x1 = x0 * cosY - z0 * sinY
                    let z1 = x0 * sinY + z0 * cosY
                    let y2 = yb * cosX - z1 * sinX
                    let z2 = yb * sinX + z1 * cosX

                    let depth = (z2 + 1.35) / 2.35 // ~0.15...1.0
                    let px = center.x + CGFloat(x1) * baseR
                    let py = center.y + CGFloat(y2) * baseR
                    let dotR = CGFloat(1.3 + depth * 3.1)
                    let alpha = max(0.08, min(0.92, 0.12 + depth * 0.78))
                    let rect = CGRect(x: px - dotR, y: py - dotR, width: dotR * 2, height: dotR * 2)
                    ctx.fill(Path(ellipseIn: rect), with: .color(ink.opacity(alpha)))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

import SwiftUI
import UIKit

// BUILD180 · Meal：照片识餐的「抠图悬浮 → 飞到顶部」动效。
//
// 流程：
// 1. 拍照后 `B180FoodCutoutModel.load(_:)` 在后台读预览图、跑 Vision 前景抠图（复用 `FoodCutout.make`，
//    同一张照片有内存 + 磁盘缓存，不会重复抠）。抠图 1.2 秒内没回来就先用圆角原图，晚到再无缝换上。
// 2. 识别中：整页背景换成这张照片的高斯模糊 + 压暗（`B180FoodScanBackdrop`），
//    抠出来的食物悬浮在中间，上下轻浮、呼吸缩放，一道柔光只在食物轮廓内扫过（`B180FoodScanStage`）。
// 3. 识别完成：食物借 matchedGeometryEffect 缩小飞到结果页顶部（`B180FoodHero`），
//    模糊背景淡出为页面底色，下面的卡片依次出现（`b180MealStagger`），数字从 0 滚到结果（`B180MealRollingNumber`）。
// 识别请求、快速通道、队列回退、结果结构一律不动——这里只有视觉。

// MARK: - 抠图模型（识别页与结果页共用同一份图，飞行动画两端才是同一张）

@MainActor
final class B180FoodCutoutModel: ObservableObject {
    enum Phase: Equatable { case idle, loading, cutout, fallback }

    @Published private(set) var original: UIImage?
    @Published private(set) var backdrop: UIImage?
    @Published private(set) var cutout: UIImage?
    @Published private(set) var phase: Phase = .idle

    private var loadedFingerprint: Int?
    private var work: Task<Void, Never>?

    private static func fingerprint(_ data: Data) -> Int {
        var h = Hasher()
        h.combine(data.count)
        h.combine(data.prefix(64))
        h.combine(data.suffix(64))
        return h.finalize()
    }

    /// 换照片时调用；同一张照片重复调用直接忽略（不重新抠），不长期驻留原始多 MB 照片字节。
    func load(_ data: Data?) {
        let fp = data.map(Self.fingerprint)
        guard fp != loadedFingerprint else { return }
        loadedFingerprint = fp
        work?.cancel()
        original = nil; backdrop = nil; cutout = nil
        guard let data else { phase = .idle; return }
        phase = .loading
        work = Task { [weak self] in
            async let previewImage = ClubImage.preview(data, pixels: 1100)
            async let blurSource = ClubImage.preview(data, pixels: 360)
            let preview = await previewImage
            let small = await blurSource
            guard !Task.isCancelled, let self, self.loadedFingerprint == fp else { return }
            self.original = preview
            self.backdrop = small ?? preview

            // 抠图与 1.2 秒超时赛跑：超时先显示圆角原图，识别流程完全不等它。
            let cutTask = Task { () async -> UIImage? in
                guard let png = await FoodCutout.make(data) else { return nil }
                return await ClubImage.preview(png, pixels: 1100)
            }
            let timeout = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(1200))
                guard !Task.isCancelled, let self, self.loadedFingerprint == fp, self.phase == .loading else { return }
                withAnimation(.easeInOut(duration: 0.3)) { self.phase = .fallback }
            }
            let result = await withTaskCancellationHandler {
                await cutTask.value
            } onCancel: {
                cutTask.cancel()
                timeout.cancel()
            }
            timeout.cancel()
            guard !Task.isCancelled, self.loadedFingerprint == fp else { return }
            withAnimation(.easeInOut(duration: 0.35)) {
                if let result {
                    self.cutout = result
                    self.phase = .cutout
                } else {
                    self.phase = .fallback
                }
            }
        }
    }
}

// MARK: - 整页模糊背景

/// 识别中：照片高斯模糊 + 上浅下深的压暗；`active` 变 false 时淡出成页面底色。
/// 背景是静态的（不在 TimelineView 里），模糊只渲染一次。
struct B180FoodScanBackdrop: View {
    let image: UIImage?
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Color.appBackground
            if let image {
                Color.clear
                    .overlay {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .blur(radius: 30, opaque: true)
                            .saturation(1.12)
                    }
                    .overlay {
                        // 顶部压得轻一点，导航栏按钮仍看得清；中下部压深，白色状态文字有足够对比。
                        LinearGradient(stops: [
                            .init(color: Color.black.opacity(0.14), location: 0),
                            .init(color: Color.black.opacity(0.40), location: 0.45),
                            .init(color: Color.black.opacity(0.52), location: 1)
                        ], startPoint: .top, endPoint: .bottom)
                    }
                    .clipped()
                    .opacity(active ? 1 : 0)
            }
        }
        .ignoresSafeArea()
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : .easeInOut(duration: 0.5), value: active)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - 识别中舞台

struct B180FoodScanStage: View {
    @ObservedObject var model: B180FoodCutoutModel
    /// true：照片识别（白字，配合模糊背景）；false：文字 / 语音识别（墨色，页面底色）。
    var hasPhoto: Bool
    var multipleMeals = false
    var quote: String = ""
    /// 传入时食物与结果页顶部的食物图做共享元素过渡。
    var namespace: Namespace.ID? = nil
    static let heroID = "b180-food-hero"

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var startedAt = Date()
    @State private var visible = false

    private var side: CGFloat { hasPhoto ? 236 : 132 }

    private var steps: [String] {
        if !hasPhoto {
            return multipleMeals ? ["按时段拆分每一餐", "估算每样食物的份量", "核算热量与三大营养素"]
                                 : ["读懂你吃了什么", "估算份量与克重", "核算热量与三大营养素"]
        }
        return ["辨认餐盘里的食物", "按餐具比例估算份量", "核算热量与三大营养素"]
    }

    private var ink: Color { hasPhoto ? Color.white : BojiColor.textPrimary }

    var body: some View {
        VStack(spacing: hasPhoto ? 26 : 20) {
            ZStack {
                // 地面投影：食物浮起时变小变淡，落下时变大，读起来像真的悬在空中。
                TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !animating)) { context in
                    let t = context.date.timeIntervalSince(startedAt)
                    let lift = floatOffset(t)
                    Ellipse()
                        .fill(Color.black.opacity(hasPhoto ? 0.30 : 0.10))
                        .frame(width: side * 0.56, height: hasPhoto ? 18 : 12)
                        .blur(radius: hasPhoto ? 12 : 8)
                        .scaleEffect(1 + lift / 60)
                        .opacity(0.9 + Double(lift) / 40)
                        .offset(y: side * 0.5 + (hasPhoto ? 14 : 10))
                }
                subject
                    .frame(width: side, height: side)
                    .modifier(B180MealMatchedIf(id: Self.heroID, namespace: hasPhoto ? namespace : nil))
            }
            .frame(height: side + (hasPhoto ? 40 : 28))

            statusLine
        }
        .frame(maxWidth: .infinity)
        .onAppear {
            startedAt = Date()
            visible = true
        }
        .onDisappear { visible = false }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(hasPhoto ? "正在识别照片里的食物" : "正在识别你描述的食物")
        .accessibilityAddTraits(.updatesFrequently)
    }

    private var animating: Bool { visible && !reduceMotion && scenePhase == .active }

    // MARK: 主体：抠图 / 圆角原图 / SF Symbol

    private var subject: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !animating)) { context in
            let t = context.date.timeIntervalSince(startedAt)
            subjectLayer(t: t)
                .scaleEffect(reduceMotion ? 1 : 1 + 0.018 * CGFloat(sin(t * 2 * .pi / 2.8)))
                .offset(y: floatOffset(t))
        }
    }

    private func floatOffset(_ t: TimeInterval) -> CGFloat {
        reduceMotion ? 0 : CGFloat(sin(t * 2 * .pi / 3.6)) * (hasPhoto ? -7 : -5)
    }

    @ViewBuilder
    private func subjectLayer(t: TimeInterval) -> some View {
        if hasPhoto {
            if model.phase == .cutout, let cut = model.cutout {
                let glow = reduceMotion ? 0.22 : 0.16 + 0.12 * (0.5 + 0.5 * sin(t * 2 * .pi / 2.8))
                Image(uiImage: cut)
                    .resizable()
                    .scaledToFit()
                    .shadow(color: Color.white.opacity(glow), radius: 22)
                    .overlay {
                        // 光带只在食物轮廓内出现：用抠图本身当遮罩。
                        sweep(t: t)
                            .mask {
                                Image(uiImage: cut)
                                    .resizable()
                                    .scaledToFit()
                            }
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.94)))
            } else if let original = model.original {
                let shape = RoundedRectangle(cornerRadius: 30, style: .continuous)
                let settled = model.phase == .fallback
                Image(uiImage: original)
                    .resizable()
                    .scaledToFill()
                    .frame(width: side * 0.86, height: side * 0.86)
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(Color.white.opacity(0.5), lineWidth: 1))
                    .overlay { sweep(t: t).clipShape(shape) }
                    .shadow(color: Color.black.opacity(0.28), radius: 22, y: 12)
                    // 抠图还在跑：原图稍微虚一点、小一点，像「正在从照片里揭下来」。
                    .blur(radius: settled ? 0 : 3)
                    .scaleEffect(settled ? 1 : 0.94)
                    .opacity(settled ? 1 : 0.82)
                    .transition(.opacity)
            } else {
                Circle()
                    .fill(Color.white.opacity(0.10))
                    .frame(width: side * 0.7, height: side * 0.7)
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
            }
        } else {
            ZStack {
                Circle()
                    .strokeBorder(BojiColor.textPrimary.opacity(0.08), lineWidth: 1)
                    .scaleEffect(reduceMotion ? 1.08 : 1.04 + 0.06 * CGFloat(0.5 + 0.5 * sin(t * 2 * .pi / 2.8)))
                Circle()
                    .fill(Color.clear)
                    .clubGlassEffect(in: Circle())
                    .padding(10)
                Image(systemName: multipleMeals ? "square.stack.3d.up" : "fork.knife")
                    .font(.system(size: 34, weight: .medium))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(BojiColor.textPrimary)
                    .overlay {
                        sweep(t: t)
                            .mask {
                                Image(systemName: multipleMeals ? "square.stack.3d.up" : "fork.knife")
                                    .font(.system(size: 34, weight: .medium))
                            }
                    }
            }
        }
    }

    /// 一道斜向柔光，2.4 秒一个周期：前 1.4 秒扫过，后 1 秒停在画外，节奏不急。
    private func sweep(t: TimeInterval) -> some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let cycle = t.truncatingRemainder(dividingBy: 2.4)
            let p = CGFloat(min(1, cycle / 1.4))
            LinearGradient(colors: [Color.white.opacity(0), Color.white.opacity(hasPhoto ? 0.62 : 0.5), Color.white.opacity(0)],
                           startPoint: .leading, endPoint: .trailing)
                .frame(width: w * 0.42, height: h * 1.6)
                .rotationEffect(.degrees(18))
                .offset(x: -w * 0.65 + p * w * 1.75, y: -h * 0.3)
        }
        .blendMode(.plusLighter)
        .opacity(reduceMotion ? 0 : 1)
        .allowsHitTesting(false)
    }

    // MARK: 状态行：一句话 + 三个细小阶段点

    private var statusLine: some View {
        TimelineView(.periodic(from: startedAt, by: 0.4)) { context in
            let index = stepIndex(at: context.date)
            VStack(spacing: 12) {
                Text(steps[index])
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(ink.opacity(hasPhoto ? 0.94 : 0.9))
                    .id(index)
                    .transition(reduceMotion ? AnyTransition.opacity : AnyTransition.opacity.combined(with: AnyTransition.offset(y: 6)))
                HStack(spacing: 6) {
                    ForEach(0..<3, id: \.self) { i in
                        Capsule()
                            .fill(ink.opacity(i <= index ? (hasPhoto ? 0.92 : 0.75) : 0.22))
                            .frame(width: i == index ? 18 : 5, height: 5)
                    }
                }
                if !quote.isEmpty {
                    Text("「" + quote + "」")
                        .font(.system(size: 13))
                        .foregroundStyle(hasPhoto ? Color.white.opacity(0.6) : BojiColor.textTertiary)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
            }
            .animation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.82), value: index)
        }
    }

    /// 按真实等待时间推进，停在最后一步不循环（识别通常 2–4 秒）。
    private func stepIndex(at date: Date) -> Int {
        let elapsed = date.timeIntervalSince(startedAt)
        if elapsed < 1.8 { return 0 }
        if elapsed < 4.2 { return 1 }
        return 2
    }
}

// MARK: - 结果页顶部的食物图（飞行动画的落点）

struct B180FoodHero: View {
    @ObservedObject var model: B180FoodCutoutModel
    let data: Data
    var namespace: Namespace.ID? = nil

    /// 每张照片固定一个 ±3° 倾角，和原贴纸一致，同一餐每次打开都一样。
    private var tilt: Double {
        let seed = data.prefix(64).reduce(0) { ($0 &* 31 &+ Int($1)) & 0xFFFF }
        return Double(seed % 61 - 30) / 10
    }

    var body: some View {
        ZStack {
            RadialGradient(
                colors: [Color.orange.opacity(0.08), Color.primary.opacity(0.02), Color.clear],
                center: .center,
                startRadius: 16,
                endRadius: 125
            )
            .frame(height: 195)

            Group {
                if let cut = model.cutout {
                    Image(uiImage: cut)
                        .resizable()
                        .scaledToFit()
                        .rotationEffect(.degrees(tilt))
                } else if let original = model.original {
                    Image(uiImage: original)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 168, height: 168)
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                } else {
                    // 模型还没读完（极少见：刚打开旧记录的第一帧）：沿用原贴纸视图。
                    FoodCutoutView(data: data, backdrop: false, height: 185)
                }
            }
            .frame(width: 185, height: 185)
            .modifier(B180MealMatchedIf(id: B180FoodScanStage.heroID, namespace: namespace))
            .shadow(color: Color.black.opacity(0.14), radius: 14, y: 6)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("餐食照片")
    }
}

// MARK: - 识别中舞台下方的「直接手动填」（白字玻璃胶囊，浮在模糊背景上）

struct B180FoodScanManualButton: View {
    let action: () -> Void

    var body: some View {
        Button {
            BojiHaptics.tick()
            action()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 13, weight: .semibold))
                Text("不等了，直接手动填")
                    .font(.system(size: 15, weight: .medium))
            }
            .foregroundStyle(Color.white.opacity(0.92))
            .padding(.horizontal, 16)
            .frame(minHeight: 40)
            .background(Color.white.opacity(0.12), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.6))
            .contentShape(Capsule())
        }
        .buttonStyle(.bojiTap)
        .accessibilityLabel("停止识别，改为手动填写")
    }
}

// MARK: - 识别没有拿到结果：退出动画后给出原因与下一步

struct B180FoodScanFailedNote: View {
    let message: String
    let onRetry: () -> Void
    let onRetake: () -> Void
    let onManual: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var bounce = 0

    var body: some View {
        VStack(spacing: 14) {
            VStack(spacing: 6) {
                Image(systemName: "text.magnifyingglass")
                    .font(.system(size: 22, weight: .medium))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(BojiColor.textSecondary)
                    .bojiBounce(bounce)
                Text(message)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Text("可以再试一次、换个角度重拍，或者直接手动填写。")
                    .font(.system(size: 13))
                    .foregroundStyle(BojiColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 12)

            HStack(spacing: 8) {
                Button("重新识别") {
                    BojiHaptics.tick()
                    onRetry()
                }
                .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .small))

                Button("重拍") {
                    BojiHaptics.tick()
                    onRetake()
                }
                .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .small))

                Button("手动填写") {
                    BojiHaptics.tick()
                    onManual()
                }
                .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .small))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .onAppear { if !reduceMotion { bounce += 1 } }
        .accessibilityElement(children: .contain)
    }
}

// MARK: - 小工具

/// 只在给了 namespace 时挂 matchedGeometryEffect。
struct B180MealMatchedIf: ViewModifier {
    let id: String
    let namespace: Namespace.ID?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let namespace {
            content.matchedGeometryEffect(id: id, in: namespace)
        } else {
            content
        }
    }
}

/// 出现时依次淡入上移；index 越大越晚，`base` 是整体起始延迟（让食物先落位）。
struct B180MealStaggerIn: ViewModifier {
    let index: Int
    var base: Double = 0.18
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 14)
            .onAppear {
                guard !shown else { return }
                if reduceMotion {
                    withAnimation(.easeOut(duration: 0.2)) { shown = true }
                } else {
                    withAnimation(.spring(response: 0.5, dampingFraction: 0.86).delay(base + 0.04 * Double(index))) {
                        shown = true
                    }
                }
            }
    }
}

extension View {
    func b180MealStagger(_ index: Int, base: Double = 0.18) -> some View {
        modifier(B180MealStaggerIn(index: index, base: base))
    }
}

/// 出现时从 0 滚到目标值；之后值再变（改份量、改营养）也用数字滚动过渡。
struct B180MealRollingNumber: View {
    let value: Double
    var suffix: String = ""
    var font: Font
    var color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: Double = 0

    var body: some View {
        Text("\(Int(shown.rounded()))\(suffix)")
            .font(font)
            .foregroundStyle(color)
            .contentTransition(.bojiNumeric(value: shown))
            .onAppear {
                if reduceMotion || value <= 0 {
                    shown = value
                } else {
                    withAnimation(.snappy(duration: 0.7).delay(0.3)) { shown = value }
                }
            }
            .bojiOnChange(of: value) { _, newValue in
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.45)) { shown = newValue }
            }
            .accessibilityLabel("\(Int(value.rounded()))\(suffix)")
    }
}

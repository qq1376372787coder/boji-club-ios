import SwiftUI
import UIKit
import PhotosUI
import Vision
import CoreImage
import CoreMotion

// MARK: - BUILD182 · 首页舞台：分页进度、第五个舞台「我的画面」、新手手势指引
//
// #2 舞台切换改成系统分页 ScrollView：跟手、橡皮筋回弹、按速度翻页都是系统给的。
//    分页进度放在一个单独的引用对象里，只有页码点和铺满全屏的背景层订阅它——
//    滑动时首页 body 本身不重算（首页 body 里有 hero 视频层、五个 sheet，重算一次很贵）。
// #3 第五个舞台「我的画面」：用户自己的照片做背景，iOS 锁屏那样的景深（主体压在问候语上）、
//    随手机倾斜的视差、按显著区域自动构图、按亮度自动切换文字可读性。所有图像处理只在导入 / 改设置时做一次。
// #2 新手指引：舞台区「左右滑，换个舞台」、底部面板「上滑，看今天的全部数据」，每个账号各一次。

/// 舞台分页进度：0 = 第一页，1 = 第二页……滑动中是小数。
final class BojiStageProgress: ObservableObject {
    @Published var value: CGFloat = 0
}

extension BojiStageMode {
    /// v18.3：页码按「常驻」的顺序算；没钉住的舞台不在分页里，返回 -1。
    var pageIndex: CGFloat { CGFloat(BojiStagePins.current.firstIndex(of: self) ?? -1) }
    var isPinned: Bool { BojiStagePins.current.contains(self) }

    /// BUILD184 #1：舞台是循环的，相邻判断、位移都按环形距离算。
    static var loopCount: Int { BojiStagePins.current.count }

    /// 不在分页里的舞台离谁都「很远」（不画它的背景层，页码点也不亮）。
    func ringDelta(to progress: CGFloat) -> CGFloat {
        guard isPinned else { return 99 }
        return BojiLoopPaging.ringDelta(pageIndex, progress, count: Self.loopCount)
    }

    func ringDistance(to other: BojiStageMode) -> CGFloat {
        guard isPinned, other.isPinned else { return 99 }
        return abs(BojiLoopPaging.ringDelta(pageIndex, other.pageIndex, count: Self.loopCount))
    }
}

/// 铺满全屏的舞台背景层（经典器物、我的画面）跟着分页进度左右移，看起来和其它舞台一起滑。
struct BojiStagePagedLayer<Content: View>: View {
    @ObservedObject var progress: BojiStageProgress
    let pageIndex: CGFloat
    let width: CGFloat
    /// 视差：0 = 和手指 1:1；负数 = 比手指慢一点（经典器物用 -0.08，原来拖动时器物轻微滞后的手感）。
    var parallax: CGFloat = 0
    @ViewBuilder let content: () -> Content

    var body: some View {
        // BUILD184 #1：环形最短距离——从「我的画面」滑到「黑胶」时照片往左滑走，不会倒着飞回去。
        let delta = pageIndex < 0 ? 99 : BojiLoopPaging.ringDelta(pageIndex, progress.value, count: BojiStageMode.loopCount)
        content()
            .offset(x: delta * width * (1 + parallax))
            .opacity(max(0, 1 - abs(delta) * 0.9))
    }
}

/// 不拦截任何触摸的「轻点任意位置」监听：在窗口上挂一个不取消触摸、和所有手势同时识别的点按识别器。
/// 新手指引用它实现「轻点任意位置就消失」，又不挡住舞台横滑和面板上滑。
struct BojiAnyTapObserver: UIViewRepresentable {
    let onTap: () -> Void

    func makeUIView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.onTap = onTap
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: ObserverView, context: Context) { view.onTap = onTap }

    static func dismantleUIView(_ view: ObserverView, coordinator: ()) { view.detach() }

    final class ObserverView: UIView, UIGestureRecognizerDelegate {
        var onTap: (() -> Void)?
        private var recognizer: UITapGestureRecognizer?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            detach()
            guard let window else { return }
            let tap = UITapGestureRecognizer(target: self, action: #selector(fire))
            tap.cancelsTouchesInView = false
            tap.delaysTouchesBegan = false
            tap.delaysTouchesEnded = false
            tap.delegate = self
            window.addGestureRecognizer(tap)
            recognizer = tap
        }

        func detach() {
            if let recognizer { recognizer.view?.removeGestureRecognizer(recognizer) }
            recognizer = nil
        }

        @objc private func fire() { onTap?() }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { false }
    }
}

/// iOS 18+：滑动时把分页进度连续写进 `BojiStageProgress`。iOS 17 由翻页完成时写入。
/// BUILD184 #1：`loopCount > 0` 时分页首尾有替身页，偏移换算成环形页码 [0, loopCount)。
struct BojiStageProgressReader: ViewModifier {
    let progress: BojiStageProgress
    var loopCount: Int = 0
    /// BUILD188 #9：分页还没对齐到保存的舞台时不采信（第一次布局时偏移是 0 = 前替身页，会把进度读成最后一页）。
    var armed: Bool = true

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: CGFloat.self) { geo in
                let raw = geo.contentOffset.x / max(1, geo.containerSize.width)
                return loopCount > 0 ? BojiLoopPaging.ringProgress(slotOffset: raw, count: loopCount) : raw
            } action: { _, value in
                guard armed else { return }
                if abs(value - progress.value) > 0.001 { progress.value = value }
            }
        } else {
            content
        }
    }
}

// MARK: - 新手手势指引

enum BojiCoachStep: Equatable {
    case stage, dock, recordsDrag

    var flagName: String {
        switch self {
        case .stage: return "coach.stage.v1"
        case .dock: return "coach.dock.v1"
        case .recordsDrag: return "coach.records.drag.v1"
        }
    }

    var label: String {
        switch self {
        case .stage: return "左右滑，换个舞台"
        case .dock: return "上滑，看今天的全部数据"
        case .recordsDrag: return "长按卡片，自由拖动排序"
        }
    }
}

@MainActor
enum BojiCoachRules {
    static let sessionsKey = "coach.home.sessions.v1"
    static let recordsSessionsKey = "coach.records.sessions.v1"

    static func done(_ step: BojiCoachStep, owner: Int?) -> Bool {
        BojiReportDiscovery.flag(step.flagName, owner: owner)
    }

    static func complete(_ step: BojiCoachStep, owner: Int?) {
        BojiReportDiscovery.mark(step.flagName, owner: owner)
    }

    /// 6 秒没操作就淡出，下次进首页最多再提示 1 次（一共最多 2 次），之后不再出现。
    static func sessions(owner: Int?) -> Int {
        UserDefaults.standard.integer(forKey: "\(sessionsKey).\(owner ?? -1)")
    }

    static func noteSession(owner: Int?) {
        let key = "\(sessionsKey).\(owner ?? -1)"
        UserDefaults.standard.set(UserDefaults.standard.integer(forKey: key) + 1, forKey: key)
    }

    static func recordsSessions(owner: Int?) -> Int {
        UserDefaults.standard.integer(forKey: "\(recordsSessionsKey).\(owner ?? -1)")
    }

    static func noteRecordsSession(owner: Int?) {
        let key = "\(recordsSessionsKey).\(owner ?? -1)"
        UserDefaults.standard.set(UserDefaults.standard.integer(forKey: key) + 1, forKey: key)
    }

    /// 当前没有任何弹层（短片、sheet、全屏页）压在首页上。
    static var nothingPresented: Bool {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow) else { return false }
        return window.rootViewController?.presentedViewController == nil
    }
}

/// 一只半透明玻璃手沿着一条渐隐的轨迹来回演示，旁边一个小玻璃标签。
struct BojiCoachMarkView: View {
    let step: BojiCoachStep
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                trail
                if reduceMotion {
                    hand.offset(x: step == .stage ? -10 : 0, y: step == .dock ? -10 : 0)
                } else {
                    TimelineView(.animation(minimumInterval: 1.0 / 30, paused: scenePhase != .active)) { context in
                        if step == .recordsDrag {
                            let period = 2.1
                            let t = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period
                            // 0.00–0.28: 长按蓄力压下；0.28–0.82: 抬起并沿轨迹拖动；0.82–1.00: 释放淡出
                            let pressPhase = t < 0.28
                            let dragT = max(0, min(1, (t - 0.28) / 0.54))
                            let easedDrag = dragT < 0.5 ? 2 * dragT * dragT : 1 - pow(-2 * dragT + 2, 2) / 2
                            let scale: CGFloat = pressPhase ? 0.88 : 1.04
                            let fade = t < 0.10 ? (t / 0.10) : (t > 0.84 ? max(0, (1.0 - t) / 0.16) : 1.0)
                            ZStack {
                                if pressPhase {
                                    Circle()
                                        .stroke(Color.primary.opacity(0.22), lineWidth: 1.5)
                                        .frame(width: 54, height: 54)
                                        .scaleEffect(0.85 + CGFloat(t / 0.28) * 0.35)
                                        .opacity(1.0 - t / 0.28)
                                }
                                hand
                                    .scaleEffect(scale)
                            }
                            .offset(y: CGFloat(24 - 48 * easedDrag))
                            .opacity(fade)
                        } else {
                            let period = 1.7
                            let t = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period
                            let eased = t < 0.5 ? 2 * t * t : 1 - pow(-2 * t + 2, 2) / 2
                            let fade = sin(.pi * min(1, t * 1.15))
                            hand
                                .offset(x: step == .stage ? CGFloat(56 - 112 * eased) : 0,
                                        y: step == .dock ? CGFloat(26 - 52 * eased) : 0)
                                .opacity(max(0, fade))
                        }
                    }
                }
            }
            .frame(width: step == .stage ? 160 : 60, height: step == .stage ? 56 : 90)
            Text(step.label)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(BojiColor.textPrimary)
                .padding(.horizontal, 13)
                .frame(height: 30)
                .b180Control(Capsule())
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var hand: some View {
        Image(systemName: "hand.point.up.left.fill")
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(BojiColor.textPrimary)
            .frame(width: 44, height: 44)
            .b180Control(Circle())
            .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
    }

    private var trail: some View {
        Capsule()
            .fill(LinearGradient(colors: [Color.primary.opacity(0), Color.primary.opacity(0.14), Color.primary.opacity(0)],
                                 startPoint: step == .stage ? .leading : .bottom,
                                 endPoint: step == .stage ? .trailing : .top))
            .frame(width: step == .stage ? 150 : 6, height: step == .stage ? 6 : 84)
    }
}

// MARK: - #3 我的画面：数据

enum BojiCanvasTone: String, Codable, CaseIterable, Identifiable {
    case original, duotone, film, soft
    var id: String { rawValue }
    var title: String {
        switch self {
        case .original: return "原色"
        case .duotone: return "主题双色"
        case .film: return "胶片"
        case .soft: return "柔焦"
        }
    }
}

struct BojiCanvasSettings: Codable, Equatable {
    /// 景深：抠出的主体压在问候语、标题上面。
    var depth = true
    /// 视差：跟着手机倾斜，背景和主体以不同速度移动。
    var parallax = true
    var tone: BojiCanvasTone = .original
    /// 自动可读性：照片太亮 / 太暗时给顶部加一层渐隐，保证问候语看得清。
    var autoContrast = true
    /// 构图：照片里哪一点放在舞台中心（0…1，左上为原点）。
    var focusX: Double = 0.5
    var focusY: Double = 0.45
    var zoom: Double = 1
}

/// BUILD183 #12：首页的结构在整屏里的位置（都是 0…1 的比例），给画面编辑页和取景器画「首页结构示意」用，
/// 构图点也按它对准舞台区的视觉中心。
struct BojiCanvasLayoutGuide: Equatable {
    var focusY: CGFloat = 0.30
    var headerBottom: CGFloat = 0.13
    var titleTop: CGFloat = 0.44
    var dockTop: CGFloat = 0.60
    /// 整屏宽高比（宽 / 高）。
    var aspect: CGFloat = 0.46
}

extension BojiCanvasLayoutGuide {
    /// 还没进过首页时的估计值：比例按这台手机的屏幕算。
    @MainActor static var screenDefault: BojiCanvasLayoutGuide {
        let bounds = UIScreen.main.bounds
        var guide = BojiCanvasLayoutGuide()
        if bounds.height > 0 { guide.aspect = max(0.35, min(1, bounds.width / bounds.height)) }
        return guide
    }
}

/// 叠在编辑预览和取景画面上的首页结构示意：顶栏、标题、底部面板、Tab 栏，20% 白色细线。
struct BojiCanvasHomeGuideOverlay: View {
    let guide: BojiCanvasLayoutGuide

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let line = Color.white.opacity(0.32)
            ZStack(alignment: .topLeading) {
                // 顶栏：问候语 + 头像
                RoundedRectangle(cornerRadius: 4).fill(line).frame(width: w * 0.26, height: 5)
                    .position(x: w * 0.06 + w * 0.13, y: h * guide.headerBottom - 14)
                RoundedRectangle(cornerRadius: 3).fill(line.opacity(0.7)).frame(width: w * 0.16, height: 4)
                    .position(x: w * 0.06 + w * 0.08, y: h * guide.headerBottom - 4)
                Circle().stroke(line, lineWidth: 1).frame(width: 18, height: 18)
                    .position(x: w * 0.92, y: h * guide.headerBottom - 10)
                // 标题
                RoundedRectangle(cornerRadius: 4).fill(line).frame(width: w * 0.42, height: 7)
                    .position(x: w * 0.06 + w * 0.21, y: h * guide.titleTop + 6)
                // 底部面板（会盖住照片的部分）
                UnevenRoundedRectangle(topLeadingRadius: 16, bottomLeadingRadius: 0, bottomTrailingRadius: 0, topTrailingRadius: 16, style: .continuous)
                    .strokeBorder(line, style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .background(UnevenRoundedRectangle(topLeadingRadius: 16, bottomLeadingRadius: 0, bottomTrailingRadius: 0, topTrailingRadius: 16, style: .continuous).fill(Color.white.opacity(0.06)))
                    .frame(width: w, height: max(0, h * (1 - guide.dockTop)))
                    .position(x: w / 2, y: h * guide.dockTop + h * (1 - guide.dockTop) / 2)
                Text("底部面板")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.6))
                    .position(x: w / 2, y: h * guide.dockTop + 16)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 舞台画面的几何：照片按「铺满 + 缩放」放进区域，构图点对准区域的视觉中心，不露边。
struct BojiCanvasGeometry {
    let rect: CGRect
    /// BUILD187 #1：最大放大 4 倍（原来 3 倍）。
    static let maxZoom: Double = 4

    /// focusAnchorY：照片的构图点放在区域的哪个高度（0…1）。BUILD183 #12 起区域是整个屏幕，构图点对准舞台区的视觉中心（约 0.3）。
    init(imageSize: CGSize, region: CGSize, settings: BojiCanvasSettings, focusAnchorY: CGFloat = 0.46) {
        guard imageSize.width > 0, imageSize.height > 0, region.width > 0, region.height > 0 else {
            rect = CGRect(origin: .zero, size: region); return
        }
        let scale = max(region.width / imageSize.width, region.height / imageSize.height) * CGFloat(max(1, min(Self.maxZoom, settings.zoom)))
        let w = imageSize.width * scale, h = imageSize.height * scale
        var x = region.width * 0.5 - CGFloat(settings.focusX) * w
        var y = region.height * focusAnchorY - CGFloat(settings.focusY) * h
        x = min(0, max(region.width - w, x))
        y = min(0, max(region.height - h, y))
        rect = CGRect(x: x, y: y, width: w, height: h)
    }
}

/// 图像处理：只在导入 / 改设置时跑一次，结果缓存成普通位图。
enum BojiCanvasProcessor {
    struct Prepared: @unchecked Sendable {
        let source: UIImage
        let subject: UIImage?
        let focus: CGPoint
    }

    struct Rendered: @unchecked Sendable {
        let background: UIImage
        let subject: UIImage?
        let topIsBright: Bool
        let bottomIsBright: Bool
        let dominant: UIColor?
    }

    static let context = CIContext(options: [.cacheIntermediates: false])

    static func downscaled(_ image: UIImage, maxSide: CGFloat) -> UIImage? {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let ratio = min(1, maxSide / max(size.width, size.height))
        let target = CGSize(width: (size.width * ratio).rounded(), height: (size.height * ratio).rounded())
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }

    /// 缩到长边 2000、摆正方向；Vision 抠主体（景深用）+ 找显著区域（默认构图用）。
    static func prepare(_ input: UIImage) -> Prepared? {
        guard let source = downscaled(input, maxSide: 2000), let cg = source.cgImage else { return nil }
        let handler = VNImageRequestHandler(cgImage: cg, orientation: .up, options: [:])
        let saliency = VNGenerateAttentionBasedSaliencyImageRequest()
        // 模拟器、旧机型没有神经网络引擎时抠图会失败：没有主体就不做景深，照片照样能用。
        try? handler.perform([saliency])
        var subject: UIImage?
        if #available(iOS 17.0, *) {
            let mask = VNGenerateForegroundInstanceMaskRequest()
            try? handler.perform([mask])
            if let observation = mask.results?.first, !observation.allInstances.isEmpty,
               let buffer = try? observation.generateMaskedImage(ofInstances: observation.allInstances, from: handler, croppedToInstancesExtent: false) {
                let ci = CIImage(cvPixelBuffer: buffer)
                if let out = context.createCGImage(ci, from: ci.extent) {
                    subject = UIImage(cgImage: out)
                }
            }
        }
        var focus = CGPoint(x: 0.5, y: 0.45)
        if let box = saliency.results?.first?.salientObjects?.first?.boundingBox {
            // Vision 的坐标原点在左下角。
            focus = CGPoint(x: box.midX, y: 1 - box.midY)
        }
        return Prepared(source: source, subject: subject, focus: focus)
    }

    static func render(source: UIImage, subject: UIImage?, tone: BojiCanvasTone, accent: UIColor, depth: Bool) -> Rendered? {
        guard let cg = source.cgImage else { return nil }
        var base = CIImage(cgImage: cg)
        // 景深开着时，背景层里主体所在的位置（往外扩 14px）做轻微模糊：视差时前后两层错开，不会露出一个清晰的「重影」。
        if depth, let scg = subject?.cgImage {
            let mask = CIImage(cgImage: scg)
                .applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: 14])
                .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 10])
                .cropped(to: base.extent)
            let blurred = base.clampedToExtent()
                .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 16])
                .cropped(to: base.extent)
            base = blurred.applyingFilter("CIBlendWithAlphaMask", parameters: [
                kCIInputBackgroundImageKey: base,
                kCIInputMaskImageKey: mask
            ])
        }
        let toned = apply(tone, to: base, accent: accent)
        guard let bgCG = context.createCGImage(toned, from: base.extent) else { return nil }
        var tonedSubject: UIImage?
        if let subject, let scg = subject.cgImage {
            let sci = CIImage(cgImage: scg)
            // 主体和背景用同一个调色；透明区域用原主体的透明度遮住，不被调色填满。
            let colored = apply(tone, to: sci, accent: accent)
                .applyingFilter("CIBlendWithAlphaMask", parameters: [
                    kCIInputBackgroundImageKey: CIImage.empty(),
                    kCIInputMaskImageKey: sci
                ])
            if let out = context.createCGImage(colored, from: sci.extent) { tonedSubject = UIImage(cgImage: out) }
        }
        let extent = base.extent
        // 顶部居中 18%（[头像] 早上好，昵称 所在精确区域）：CIImage 原点在左下，顶部为 y 最大的 18%。
        let top = CGRect(
            x: extent.minX + extent.width * 0.20,
            y: extent.minY + extent.height * 0.82,
            width: extent.width * 0.60,
            height: extent.height * 0.18
        )
        func luma(_ color: UIColor?) -> CGFloat {
            guard let color else { return 0.5 }
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            color.getRed(&r, green: &g, blue: &b, alpha: &a)
            return 0.299 * r + 0.587 * g + 0.114 * b
        }
        let brightness = luma(average(toned, in: top))
        // 底部标题带（2B 单行状态标题与抽屉上沿所在区域）的精确亮度，决定底部文字与抽屉衬托深浅。
        let bottom = CGRect(
            x: extent.minX + extent.width * 0.15,
            y: extent.minY + extent.height * 0.18,
            width: extent.width * 0.70,
            height: extent.height * 0.24
        )
        let bottomBrightness = luma(average(toned, in: bottom))
        return Rendered(background: UIImage(cgImage: bgCG), subject: tonedSubject,
                        topIsBright: brightness > 0.54, bottomIsBright: bottomBrightness > 0.54,
                        dominant: average(toned, in: extent))
    }

    private static func apply(_ tone: BojiCanvasTone, to image: CIImage, accent: UIColor) -> CIImage {
        switch tone {
        case .original:
            return image
        case .duotone:
            let dark = CIColor(color: UIColor(red: 0.13, green: 0.15, blue: 0.19, alpha: 1))
            let light = CIColor(color: accent.withAlphaComponent(1))
            return image.applyingFilter("CIFalseColor", parameters: ["inputColor0": dark, "inputColor1": light])
        case .film:
            return image
                .applyingFilter("CIPhotoEffectFade")
                .applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 1.06, kCIInputSaturationKey: 0.92])
        case .soft:
            return image
                .clampedToExtent()
                .applyingFilter("CIBloom", parameters: [kCIInputRadiusKey: 12, kCIInputIntensityKey: 0.55])
                .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0.9, kCIInputBrightnessKey: 0.02])
                .cropped(to: image.extent)
        }
    }

    private static func average(_ image: CIImage, in rect: CGRect) -> UIColor? {
        let avg = image.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: rect)])
        var pixel = [UInt8](repeating: 0, count: 4)
        context.render(avg, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: avg.extent.minX, y: avg.extent.minY, width: 1, height: 1),
                       format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        return UIColor(red: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255, blue: CGFloat(pixel[2]) / 255, alpha: 1)
    }
}

/// 「我的画面」的存储：每个账号一份，只存在这台手机上（Application Support），不上传。
@MainActor
final class BojiCanvasStore: ObservableObject {
    static let shared = BojiCanvasStore()

    @Published private(set) var background: UIImage?
    @Published private(set) var subject: UIImage?
    @Published private(set) var settings = BojiCanvasSettings()
    @Published private(set) var topIsBright = true
    @Published private(set) var bottomIsBright = true
    @Published private(set) var dominant: Color?
    @Published private(set) var processing = false
    @Published var message: String?

    private var source: UIImage?
    private var rawSubject: UIImage?
    private var owner: Int?
    private var loaded = false
    private var accent: UIColor = UIColor(red: 0.71, green: 0.78, blue: 0.88, alpha: 1)
    private var renderTask: Task<Void, Never>?

    var hasImage: Bool { background != nil }
    var hasSubject: Bool { rawSubject != nil }
    var imageSize: CGSize { background?.size ?? .zero }

    /// BUILD187 #1：首页实际量到的结构位置（首页每次布局都会写进来）。
    /// 编辑页（不管从首页还是「主题设置」进）都用它，和首页按同一套几何画，所见即所得。
    /// 不发布变化：只是给编辑页读的参考值，写它不应该让任何视图重算。
    var layoutGuide = BojiCanvasLayoutGuide()
    /// 编辑页起草用：当前壁纸的原图 / 抠出的主体 / 主题色。
    var currentSource: UIImage? { source }
    var currentSubject: UIImage? { rawSubject }
    var accentColor: UIColor { accent }

    private init() {
        layoutGuide = .screenDefault
    }

    /// BUILD187 #1：编辑页点「设为壁纸」才写入（原来是边改边存，选完图就已经换掉了）。
    func apply(source newSource: UIImage, subject newSubject: UIImage?, settings newSettings: BojiCanvasSettings, imageChanged: Bool) {
        renderTask?.cancel()
        source = newSource
        rawSubject = newSubject
        var next = newSettings
        if newSubject == nil { next.depth = false }
        settings = next
        message = nil
        Self.writeSettings(next, owner: owner)
        if imageChanged { Self.writeImages(source: newSource, subject: newSubject, owner: owner) }
        rerender()
    }

    func load(owner: Int?) {
        guard !loaded || owner != self.owner else { return }
        loaded = true
        self.owner = owner
        source = nil; rawSubject = nil; background = nil; subject = nil
        settings = Self.readSettings(owner)
        guard let dir = Self.directory(owner) else { return }
        let srcURL = dir.appendingPathComponent("source.jpg")
        let subURL = dir.appendingPathComponent("subject.png")
        // 性能优化：把首页自定义壁纸的大图磁盘读取移出主线程，避免冷启动首帧卡顿。
        Task.detached(priority: .userInitiated) { [weak self] in
            let src = UIImage(contentsOfFile: srcURL.path)
            let sub = UIImage(contentsOfFile: subURL.path)
            await MainActor.run {
                guard let self, self.owner == owner else { return }
                self.source = src
                self.rawSubject = sub
                if src != nil { self.rerender() }
            }
        }
    }

    /// 主题双色用主题强调色。首页出现时告诉存储当前主题色。
    func setAccent(_ color: Color) {
        let ui = UIColor(color)
        guard !ui.isEqual(accent) else { return }
        accent = ui
        if settings.tone == .duotone { rerender() }
    }

    func importImage(_ image: UIImage) async {
        processing = true
        message = nil
        defer { processing = false }
        let owner = self.owner
        let prepared = await Task.detached(priority: .userInitiated) { BojiCanvasProcessor.prepare(image) }.value
        guard owner == self.owner else { return }
        guard let prepared else { message = "这张照片读不出来，换一张试试"; return }
        source = prepared.source
        rawSubject = prepared.subject
        var next = settings
        next.focusX = Double(prepared.focus.x)
        next.focusY = Double(prepared.focus.y)
        next.zoom = 1
        if prepared.subject == nil { next.depth = false }
        settings = next
        Self.writeSettings(next, owner: owner)
        Self.writeImages(source: prepared.source, subject: prepared.subject, owner: owner)
        if prepared.subject == nil { message = "这张照片没找到清晰的主体，景深效果先关掉了" }
        rerender()
    }

    func update(_ change: (inout BojiCanvasSettings) -> Void) {
        var next = settings
        change(&next)
        guard next != settings else { return }
        let needsRender = next.tone != settings.tone || next.depth != settings.depth
        settings = next
        Self.writeSettings(next, owner: owner)
        if needsRender { rerender() }
    }

    func remove() {
        renderTask?.cancel()
        source = nil; rawSubject = nil; background = nil; subject = nil; dominant = nil
        settings = BojiCanvasSettings()
        if let dir = Self.directory(owner) { try? FileManager.default.removeItem(at: dir) }
        UserDefaults.standard.removeObject(forKey: Self.settingsKey(owner))
    }

    private func rerender() {
        guard let source else { return }
        let sub = rawSubject, tone = settings.tone, accent = self.accent, owner = self.owner, depth = settings.depth
        renderTask?.cancel()
        renderTask = Task { [weak self] in
            let rendered = await Task.detached(priority: .userInitiated) {
                BojiCanvasProcessor.render(source: source, subject: sub, tone: tone, accent: accent, depth: depth)
            }.value
            guard let self, !Task.isCancelled, owner == self.owner, let rendered else { return }
            withAnimation(.easeInOut(duration: 0.35)) {
                self.background = rendered.background
                self.subject = rendered.subject
                self.topIsBright = rendered.topIsBright
                self.bottomIsBright = rendered.bottomIsBright
                self.dominant = rendered.dominant.map { Color(uiColor: $0) }
            }
        }
    }

    // MARK: 持久化

    private static func settingsKey(_ owner: Int?) -> String { "home.canvas.settings.v1.\(owner ?? -1)" }

    private static func readSettings(_ owner: Int?) -> BojiCanvasSettings {
        guard let data = UserDefaults.standard.data(forKey: settingsKey(owner)),
              let value = try? JSONDecoder().decode(BojiCanvasSettings.self, from: data) else { return BojiCanvasSettings() }
        return value
    }

    private static func writeSettings(_ value: BojiCanvasSettings, owner: Int?) {
        if let data = try? JSONEncoder().encode(value) { UserDefaults.standard.set(data, forKey: settingsKey(owner)) }
    }

    private static func directory(_ owner: Int?) -> URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return base.appendingPathComponent("BojiStageCanvas", isDirectory: true)
            .appendingPathComponent(String(owner ?? -1), isDirectory: true)
    }

    private static func writeImages(source: UIImage, subject: UIImage?, owner: Int?) {
        guard let dir = directory(owner) else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let sourceURL = dir.appendingPathComponent("source.jpg")
        let subjectURL = dir.appendingPathComponent("subject.png")
        try? source.jpegData(compressionQuality: 0.9)?.write(to: sourceURL, options: .atomic)
        if let subject, let png = subject.pngData() {
            try? png.write(to: subjectURL, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: subjectURL)
        }
    }
}

/// 手机倾斜（-1…1），首页背景视差用。背景层和主体层共用一份，谁在用谁计数，没人用就停掉陀螺仪。
@MainActor
final class BojiCanvasMotion: ObservableObject {
    static let shared = BojiCanvasMotion()
    @Published private(set) var x: Double = 0
    @Published private(set) var y: Double = 0
    private let manager = CMMotionManager()
    private var users = 0
    private var baseRoll: Double?
    private var basePitch: Double?

    private init() {}

    func retain() {
        users += 1
        guard users == 1, manager.isDeviceMotionAvailable else { return }
        baseRoll = nil
        basePitch = nil
        manager.deviceMotionUpdateInterval = 1.0 / 30.0
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let attitude = motion?.attitude else { return }
            if self.baseRoll == nil { self.baseRoll = attitude.roll; self.basePitch = attitude.pitch }
            let tx = max(-1, min(1, (attitude.roll - (self.baseRoll ?? attitude.roll)) / 0.5))
            let ty = max(-1, min(1, (attitude.pitch - (self.basePitch ?? attitude.pitch)) / 0.5))
            let nx = self.x + (tx - self.x) * 0.16
            let ny = self.y + (ty - self.y) * 0.16
            // 变化太小不发布，避免静止时也 30 次 / 秒重绘。
            if abs(nx - self.x) > 0.002 || abs(ny - self.y) > 0.002 { self.x = nx; self.y = ny }
        }
    }

    func release() {
        users = max(0, users - 1)
        guard users == 0 else { return }
        if manager.isDeviceMotionActive { manager.stopDeviceMotionUpdates() }
        x = 0
        y = 0
    }
}

// MARK: - #3 我的画面：视图

/// 铺满舞台区（从屏幕顶到标题上方）的照片背景层。画在顶栏后面。
struct BojiCanvasBackdrop: View {
    @ObservedObject var store: BojiCanvasStore
    let region: CGSize
    var focusAnchorY: CGFloat = 0.46
    let active: Bool
    @ObservedObject private var motion = BojiCanvasMotion.shared
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var retained = false

    private var parallaxOn: Bool { store.settings.parallax && !reduceMotion && active }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let image = store.background {
                let geo = BojiCanvasGeometry(imageSize: image.size, region: region, settings: store.settings, focusAnchorY: focusAnchorY)
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: geo.rect.width, height: geo.rect.height)
                    // 视差时背景放大一点点，左右上下移动也不露边。
                    .scaleEffect(parallaxOn ? 1.05 : 1)
                    .offset(x: geo.rect.minX + (parallaxOn ? CGFloat(-motion.x) * 10 : 0),
                            y: geo.rect.minY + (parallaxOn ? CGFloat(-motion.y) * 8 : 0))
                readabilityScrim
            }
        }
        .frame(width: region.width, height: region.height, alignment: .topLeading)
        .clipped()
        .onAppear { updateMotion() }
        .bojiOnChange(of: parallaxOn) { _, _ in updateMotion() }
        .onDisappear { if retained { retained = false; motion.release() } }
    }

    private func updateMotion() {
        if parallaxOn, !retained { retained = true; motion.retain() }
        else if !parallaxOn, retained { retained = false; motion.release() }
    }

    /// 顶部（问候语）和底部（标题）各一层渐隐到页面底色。照片顶部和当前外观反差大时顶部那层更浓。
    private var readabilityScrim: some View {
        let mismatch = (scheme == .light && !store.topIsBright) || (scheme == .dark && store.topIsBright)
        let fade = store.topIsBright ? Color.white : Color.black
        // 自动可读性开着时顶栏文字已经按照片亮度换了深浅，这里只垫一层很淡的渐隐；关掉时不垫。
        let topStrength: Double = store.settings.autoContrast ? (mismatch ? 0.18 : 0.12) : 0
        return VStack(spacing: 0) {
            LinearGradient(colors: [fade.opacity(topStrength), fade.opacity(0)],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: region.height * 0.42)
            Spacer(minLength: 0)
            // BUILD183 #12：照片一直铺到底部面板和 Tab 栏后面。面板是浮动玻璃，照片从后面透出来；
            // 这里垫一层渐隐压暗（浅色模式压白、深色压黑），照片下半部分和当前外观反差越大压得越浓，面板里的数字始终看得清。
            let bottomMismatch = (scheme == .light && !store.bottomIsBright) || (scheme == .dark && store.bottomIsBright)
            let bottomFade = scheme == .dark ? Color.black : Color.white
            LinearGradient(stops: [
                .init(color: bottomFade.opacity(0), location: 0),
                .init(color: bottomFade.opacity(bottomMismatch ? 0.55 : 0.32), location: 0.45),
                .init(color: bottomFade.opacity(bottomMismatch ? 0.72 : 0.45), location: 1)
            ], startPoint: .top, endPoint: .bottom)
                .frame(height: region.height * 0.55)
        }
        .frame(width: region.width, height: region.height)
        .allowsHitTesting(false)
    }
}

/// 景深：抠出的主体画在顶栏「上面」，和背景层用完全相同的几何，视差方向相反。
struct BojiCanvasSubjectLayer: View {
    @ObservedObject var store: BojiCanvasStore
    @ObservedObject var progress: BojiStageProgress
    let region: CGSize
    var focusAnchorY: CGFloat = 0.46
    /// 主体从这个高度开始渐隐、到这个高度完全透明（屏幕坐标）。nil = 按区域比例（62% → 86%）。
    var fadeStartY: CGFloat? = nil
    var fadeEndY: CGFloat? = nil
    let active: Bool
    @ObservedObject private var motion = BojiCanvasMotion.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let delta = BojiStageMode.canvas.ringDelta(to: progress.value)
        let parallaxOn = store.settings.parallax && !reduceMotion && active
        ZStack(alignment: .topLeading) {
            if store.settings.depth, let subject = store.subject, let bg = store.background {
                let geo = BojiCanvasGeometry(imageSize: bg.size, region: region, settings: store.settings, focusAnchorY: focusAnchorY)
                // 主体只压在问候语上，过了标题就渐隐（不压到底部面板）。
                // 渐隐位置换算成照片自己坐标里的比例，遮罩在位移之前挂上，跟着照片一起动。
                let startY = fadeStartY ?? region.height * 0.62
                let endY = fadeEndY ?? region.height * 0.86
                let fadeStart = min(0.98, max(0, (startY - geo.rect.minY) / max(1, geo.rect.height)))
                let fadeEnd = min(1, max(fadeStart + 0.01, (endY - geo.rect.minY) / max(1, geo.rect.height)))
                Image(uiImage: subject)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: geo.rect.width, height: geo.rect.height)
                    .mask {
                        LinearGradient(stops: [
                            .init(color: .black, location: 0),
                            .init(color: .black, location: fadeStart),
                            .init(color: .clear, location: fadeEnd)
                        ], startPoint: .top, endPoint: .bottom)
                    }
                    .scaleEffect(parallaxOn ? 1.05 : 1)
                    .offset(x: geo.rect.minX + (parallaxOn ? CGFloat(motion.x) * 6 : 0),
                            y: geo.rect.minY + (parallaxOn ? CGFloat(motion.y) * 5 : 0))
                    .rotation3DEffect(.degrees(parallaxOn ? motion.x * 2 : 0), axis: (x: 0, y: 1, z: 0))
                    .shadow(color: .black.opacity(0.18), radius: 14, y: 8)
            }
        }
        .frame(width: region.width, height: region.height, alignment: .topLeading)
        .clipped()
        .offset(x: delta * region.width)
        .opacity(max(0, 1 - abs(delta) * 1.4))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 分页里「我的画面」这一页：没照片时是一张玻璃占位卡；有照片时是右下角的「今日」小挂件 + 编辑按钮。
struct BojiCanvasStagePage: View {
    @ObservedObject var store: BojiCanvasStore
    let snapshot: BojiHomeStageSnapshot
    let palette: BojiThemePalette
    let size: CGSize
    var guide = BojiCanvasLayoutGuide()
    let onOpenTraining: () -> Void
    let onEdit: () -> Void
    /// BUILD187 #1：占位卡里选好 / 拍好的照片交给外层，带进全屏编辑页调构图（「设为壁纸」才写入）。
    var onPicked: ((UIImage) -> Void)? = nil
    @State private var photoItem: PhotosPickerItem?
    @State private var showCamera = false

    var body: some View {
        ZStack {
            if store.hasImage {
                VStack {
                    HStack {
                        Spacer()
                        Button {
                            BojiHaptics.tick()
                            onEdit()
                        } label: {
                            Label("编辑画面", systemImage: "slider.horizontal.3")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(BojiColor.textPrimary)
                                .padding(.horizontal, 11)
                                .frame(height: 30)
                                .b180Control(Capsule())
                        }
                        .buttonStyle(.bojiTap)
                    }
                    Spacer()
                    HStack {
                        Spacer()
                        todayWidget
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 8)
            } else {
                placeholder
            }
        }
        .frame(width: size.width, height: size.height)
        .contentShape(Rectangle())
        // 占位卡里选好 / 拍好照片后：处理完直接进编辑页调整构图。
        .bojiOnChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let image = await ClubImage.preview(data, pixels: 2400) {
                    if let onPicked {
                        onPicked(image)
                    } else {
                        await store.importImage(image)
                        if store.hasImage { onEdit() }
                    }
                } else {
                    store.message = "这张照片读不出来，换一张试试"
                }
                photoItem = nil
            }
        }
        .fullScreenCover(isPresented: $showCamera) {
            // BUILD183 #12：取景框是整屏比例，叠一层首页结构示意（样式沿用分享取景器）。
            BojiShareCameraSheet(title: "我的画面", aspect: guide.aspect,
                                 liveOverlay: AnyView(BojiCanvasHomeGuideOverlay(guide: guide)), guidesWithOverlay: true) { image in
                if let onPicked {
                    // 等取景器收完再打开编辑页（同一时刻两个全屏页会抢呈现位）。
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { onPicked(image) }
                } else {
                    Task {
                        await store.importImage(image)
                        if store.hasImage { onEdit() }
                    }
                }
            }
        }
        .contextMenu {
            if store.hasImage {
                Button { onEdit() } label: { Label("编辑画面", systemImage: "slider.horizontal.3") }
                Button(role: .destructive) { store.remove() } label: { Label("移除照片", systemImage: "trash") }
            }
        }
    }

    private var todayWidget: some View {
        Button {
            BojiHaptics.tick()
            onOpenTraining()
        } label: {
            HStack(spacing: 10) {
                ZStack {
                    Circle().stroke(Color.primary.opacity(0.14), lineWidth: 4)
                    Circle()
                        .trim(from: 0, to: snapshot.progress)
                        .stroke(store.dominant ?? palette.accent, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(snapshot.setsTotal > 0 ? "\(snapshot.setsDone) / \(snapshot.setsTotal) 组" : "休息日")
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .foregroundStyle(BojiColor.textPrimary)
                    Text(snapshot.calories > 0 ? "\(Int(snapshot.calories.rounded())) kcal" : "还没记饮食")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(BojiColor.textSecondary)
                }
            }
            .padding(.leading, 8)
            .padding(.trailing, 13)
            .frame(height: 46)
            .b180Control(Capsule())
        }
        .buttonStyle(.bojiTap)
        .accessibilityLabel("今日：\(snapshot.setsTotal > 0 ? "\(snapshot.setsDone) / \(snapshot.setsTotal) 组" : "休息日")")
    }

    private var placeholder: some View {
        VStack(spacing: 12) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 26, weight: .regular))
                .foregroundStyle(BojiColor.textSecondary)
            VStack(spacing: 4) {
                Text("放一张你的照片")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                Text("自动构图，景深，随手机倾斜的视差")
                    .font(.system(size: 12.5))
                    .foregroundStyle(BojiColor.textSecondary)
            }
            if store.processing {
                ProgressView()
                    .frame(height: 38)
            } else {
                HStack(spacing: 10) {
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Label("相册", systemImage: "photo.on.rectangle")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(BojiColor.invertedInk)
                            .padding(.horizontal, 16)
                            .frame(height: 38)
                            .bojiProminentGlass(in: Capsule(), interactive: true)
                    }
                    Button {
                        BojiHaptics.tick()
                        showCamera = true
                    } label: {
                        Label("拍一张", systemImage: "camera.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                            .padding(.horizontal, 16)
                            .frame(height: 38)
                            .b180Control(Capsule())
                    }
                    .buttonStyle(.bojiTap)
                }
            }
            if let message = store.message {
                Text(message)
                    .font(.system(size: 11.5))
                    .foregroundStyle(BojiColor.textSecondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 22)
        .frame(maxWidth: min(size.width - 48, 320))
        .b180Card(RoundedRectangle(cornerRadius: 28, style: .continuous), interactive: false)
    }
}

/// 编辑「我的画面」：和锁屏壁纸编辑一样，直接拖动 / 双指缩放构图，下面选效果。
struct BojiCanvasEditorSheet: View {
    @ObservedObject var store: BojiCanvasStore
    let palette: BojiThemePalette
    /// 舞台区的宽高比（预览按这个比例画）。
    let regionAspect: CGFloat
    /// BUILD183 #12：首页结构的位置（预览按整屏比例画，叠一层结构示意，所见即所得）。
    var guide = BojiCanvasLayoutGuide()
    @Environment(\.dismiss) private var dismiss
    @State private var photoItem: PhotosPickerItem?
    @State private var showCamera = false
    @State private var dragStart: CGPoint?
    @State private var zoomStart: Double?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    preview
                    if let message = store.message {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                    sourceButtons
                    if store.hasImage { effects }
                }
                .padding(20)
            }
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle("我的画面")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
                if store.hasImage {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("移除", role: .destructive) { store.remove() }
                    }
                }
            }
            .bojiOnChange(of: photoItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                        await store.importImage(image)
                    } else {
                        store.message = "这张照片读不出来，换一张试试"
                    }
                    photoItem = nil
                }
            }
            .fullScreenCover(isPresented: $showCamera) {
                BojiShareCameraSheet(title: "我的画面", aspect: regionAspect,
                                     liveOverlay: AnyView(BojiCanvasHomeGuideOverlay(guide: guide)), guidesWithOverlay: true) { image in
                    Task { await store.importImage(image) }
                }
            }
        }
        .presentationDetents([.large])
    }

    private var preview: some View {
        GeometryReader { geo in
            let region = geo.size
            ZStack(alignment: .topLeading) {
                Color.appBackground
                if let bg = store.background {
                    let rect = BojiCanvasGeometry(imageSize: bg.size, region: region, settings: store.settings, focusAnchorY: guide.focusY).rect
                    Image(uiImage: bg).resizable()
                        .frame(width: rect.width, height: rect.height)
                        .offset(x: rect.minX, y: rect.minY)
                    // 示意首页顶栏的问候语，看得出景深压字的效果。
                    VStack(alignment: .leading, spacing: 2) {
                        Text("早上好").font(.system(size: 13, weight: .semibold))
                        Text("周三").font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                    .foregroundStyle(BojiColor.textPrimary)
                    .padding(.leading, 12)
                    .padding(.top, max(10, region.height * guide.headerBottom - 30))
                    if store.settings.depth, let subject = store.subject {
                        // 和首页一样：主体只压在问候语上，过了标题就渐隐。
                        let startY = region.height * (guide.headerBottom + (guide.titleTop - guide.headerBottom) * 0.7)
                        let endY = region.height * guide.titleTop + 12
                        let fadeStart = min(0.98, max(0, (startY - rect.minY) / max(1, rect.height)))
                        let fadeEnd = min(1, max(fadeStart + 0.01, (endY - rect.minY) / max(1, rect.height)))
                        Image(uiImage: subject).resizable()
                            .frame(width: rect.width, height: rect.height)
                            .mask {
                                LinearGradient(stops: [
                                    .init(color: .black, location: 0),
                                    .init(color: .black, location: fadeStart),
                                    .init(color: .clear, location: fadeEnd)
                                ], startPoint: .top, endPoint: .bottom)
                            }
                            .offset(x: rect.minX, y: rect.minY)
                    }
                    BojiCanvasHomeGuideOverlay(guide: guide)
                } else {
                    VStack(spacing: 8) {
                        if store.processing {
                            ProgressView()
                            Text("正在识别主体和构图…").font(.footnote).foregroundStyle(BojiColor.textSecondary)
                        } else {
                            Image(systemName: "photo").font(.system(size: 28)).foregroundStyle(BojiColor.textTertiary)
                            Text("选一张照片，拖动调整构图").font(.footnote).foregroundStyle(BojiColor.textSecondary)
                        }
                    }
                    .frame(width: region.width, height: region.height)
                }
            }
            .frame(width: region.width, height: region.height)
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(BojiColor.outline, lineWidth: 0.5))
            .contentShape(Rectangle())
            .gesture(panGesture(region: region))
            .simultaneousGesture(zoomGesture)
            .overlay(alignment: .topTrailing) {
                if store.processing && store.hasImage {
                    ProgressView().padding(12)
                }
            }
        }
        // BUILD183 #12：照片铺满整页，预览就是一台手机屏幕的比例（宽 260，高按屏幕比例）。
        .aspectRatio(regionAspect, contentMode: .fit)
        .frame(maxWidth: 260)
        .frame(maxWidth: .infinity)
        .shadow(color: .black.opacity(0.12), radius: 18, y: 8)
    }

    private func panGesture(region: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                guard let bg = store.background else { return }
                let rect = BojiCanvasGeometry(imageSize: bg.size, region: region, settings: store.settings, focusAnchorY: guide.focusY).rect
                guard rect.width > 0, rect.height > 0 else { return }
                if dragStart == nil { dragStart = CGPoint(x: store.settings.focusX, y: store.settings.focusY) }
                let start = dragStart ?? .zero
                let nx = Double(start.x - value.translation.width / rect.width)
                let ny = Double(start.y - value.translation.height / rect.height)
                store.update { $0.focusX = min(1, max(0, nx)); $0.focusY = min(1, max(0, ny)) }
            }
            .onEnded { _ in dragStart = nil }
    }

    private var zoomGesture: some Gesture {
        bojiPinch()
            .onChanged { value in
                if zoomStart == nil { zoomStart = store.settings.zoom }
                let next = (zoomStart ?? 1) * Double(value.magnification)
                store.update { $0.zoom = min(3, max(1, next)) }
            }
            .onEnded { _ in zoomStart = nil }
    }

    private var sourceButtons: some View {
        HStack(spacing: 10) {
            PhotosPicker(selection: $photoItem, matching: .images) {
                Label(store.hasImage ? "换一张" : "相册", systemImage: "photo.on.rectangle")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .regular, fillsWidth: true))
            Button {
                showCamera = true
            } label: {
                Label("拍一张", systemImage: "camera.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .regular, fillsWidth: true))
        }
        .disabled(store.processing)
    }

    private var effects: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("效果")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(BojiColor.textSecondary)
            VStack(spacing: 0) {
                toggleRow("景深", detail: store.hasSubject ? "照片里的人 / 物压在问候语上面" : "这张照片没找到清晰的主体",
                          isOn: Binding(get: { store.settings.depth }, set: { v in store.update { $0.depth = v } }))
                    .disabled(!store.hasSubject)
                ClubAIRowDivider()
                toggleRow("视差", detail: "跟着手机倾斜，前后两层以不同速度移动",
                          isOn: Binding(get: { store.settings.parallax }, set: { v in store.update { $0.parallax = v } }))
                ClubAIRowDivider()
                toggleRow("自动可读性", detail: "照片太亮或太暗时，给顶部文字垫一层渐隐",
                          isOn: Binding(get: { store.settings.autoContrast }, set: { v in store.update { $0.autoContrast = v } }))
            }
            .padding(.horizontal, 16)
            .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: ListMetrics.cardCornerRadius, style: .continuous))

            Text("调色")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(BojiColor.textSecondary)
            Picker("调色", selection: Binding(get: { store.settings.tone }, set: { v in store.update { $0.tone = v } })) {
                ForEach(BojiCanvasTone.allCases) { tone in Text(tone.title).tag(tone) }
            }
            .pickerStyle(.segmented)
            Text("照片只存在这台手机上，不会上传。")
                .font(.caption)
                .foregroundStyle(BojiColor.textTertiary)
        }
    }

    private func toggleRow(_ title: String, detail: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 16)).foregroundStyle(BojiColor.textPrimary)
                Text(detail).font(.system(size: 12)).foregroundStyle(BojiColor.textSecondary)
            }
            Spacer(minLength: 8)
            Toggle(title, isOn: isOn).labelsHidden().tint(BojiColor.emerald)
        }
        .frame(minHeight: 60)
    }
}


/// 只在需要时覆盖外观（nil = 跟随系统）。
struct BojiOptionalColorScheme: ViewModifier {
    let scheme: ColorScheme?
    func body(content: Content) -> some View {
        if let scheme { content.environment(\.colorScheme, scheme) } else { content }
    }
}


// MARK: - BUILD188 #9：首页几何缓存

/// 首页顶栏下沿、底部面板上沿上一次量到的值。启动第一帧就用它布局，
/// 不再先按估算值画一帧、量到真实值后再跳（黑胶和唱盘会跟着跳一下）。每次量到新值都会覆盖，
/// 所以换机器 / 改字号后最多第一帧用旧值（这时舞台还没淡入，看不到）。
/// 不读屏幕尺寸：这里会在视图初始化时调用，不能碰主线程专属的 UIKit 对象。
enum BojiHomeGeometryCache {
    /// BUILD191 #11：加了 titleTop（首页标题上沿），舞台高度第一帧就按真实位置算。
    enum Key: String { case headerBottom, dockTop, titleTop }

    private static func storageKey(_ key: Key) -> String { "home.geometry.220.\(key.rawValue)" }

    static func value(_ key: Key) -> CGFloat {
        let stored = UserDefaults.standard.double(forKey: storageKey(key))
        // 只接受合理范围（屏幕内）；没存过是 0，按原来的估算走。
        return stored > 20 && stored < 2000 ? CGFloat(stored) : 0
    }

    static func store(_ key: Key, _ value: CGFloat) {
        guard value > 20, value < 2000 else { return }
        let storage = storageKey(key)
        if abs(UserDefaults.standard.double(forKey: storage) - Double(value)) > 0.5 {
            UserDefaults.standard.set(Double(value), forKey: storage)
        }
    }
}

/// BUILD191 #11 + v27：首页底部面板与标题的零重绘几何探针。
/// 故意用普通引用类型（不是 ObservableObject / @Observable）：拖面板、滑卡片时每帧读写它，
/// 不会触发 BojiStudioHome.body 120Hz 重算，只在静止或按需点击时读取。
final class BojiHeroTitleProbe191 {
    var latest: CGFloat?
    var hasPendingTitle = false
    var latestDockTop: CGFloat?
    var clubAIBarFrame: CGRect = .zero
    var dragBaseHeight: CGFloat?
    var dragAxisLockedVertical: Bool?
}

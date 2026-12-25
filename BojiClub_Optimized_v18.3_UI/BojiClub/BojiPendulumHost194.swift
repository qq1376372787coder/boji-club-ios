import SwiftUI
import UIKit
import Combine

// MARK: - BUILD194 挂件物理：奖牌、吊牌、钥匙牌都挂在钩子上
//
// 和唱盘（BojiVinylSpinHost）同一个做法：物理在 UIKit 里用显示链接推，每帧只改挂件图层的 transform，
// 不经过 SwiftUI 重算。挂件的画面仍然是 SwiftUI（放在 UIHostingController 里），只有内容变了才更新。
//
// 物理：每个挂件是一个阻尼摆锤 θ'' = −k·sin(θ − φ) − c·θ'，φ = 手机倾斜（共用 BojiCanvasMotion，不另开陀螺仪）。
// 同一排相邻挂件会相碰（按水平速度交换动量），碰得够重时回调一次（叮一声 + 轻触感）。
// 静止 2 秒、手机也不动时停掉显示链接；倾斜、拖动、内容变化时再唤醒。
// 打开「减弱动态效果」：不晃、不摆、不落钩，状态直接切换。

struct BojiPendulumItem194: Identifiable {
    /// 唯一 id：挂件变了（吊牌 → 奖牌）就换一个 id。
    let id: String
    /// 挂在第几个钩子上（同一个钩子换挂件时，用来做「撕下吊牌 → 奖牌落钩」）。
    let slot: Int
    /// 钩子在这一排里的 x。
    let hookX: CGFloat
    /// 挂件画面的尺寸，顶边中点就是挂点。
    let size: CGSize
    /// 挂点到重心的距离（决定摆的周期和碰撞位置）。
    let length: CGFloat
    /// 碰撞半宽。
    let halfWidth: CGFloat
    var stiffness: CGFloat = 26
    var damping: CGFloat = 1.4
    var tiltGain: CGFloat = 1
    /// 每次 +1 播一次「落钩」：先挂上 prelude（打满孔的吊牌），撕下，再让这个挂件从上方落下来。
    var celebrateToken: Int = 0
    var prelude: AnyView? = nil
    var preludeSize: CGSize = .zero
    var accessibilityLabel: String = ""
    let content: AnyView
}

struct BojiPendulumRow194: UIViewRepresentable {
    let items: [BojiPendulumItem194]
    /// false：只跟着手机晃（「我的」页入口），点按交给外层按钮。
    var interactive = true
    /// 变化时所有挂件轻轻晃一下（进场、刷新）。
    var kick = 0
    var onTap: (String) -> Void = { _ in }
    /// 相碰的力度 0…1。
    var onCollide: (CGFloat) -> Void = { _ in }
    /// 落钩那一下（slot）。
    var onLand: (Int) -> Void = { _ in }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeUIView(context: Context) -> BojiPendulumRowView194 {
        let view = BojiPendulumRowView194()
        view.backgroundColor = .clear
        view.clipsToBounds = false
        return view
    }

    func updateUIView(_ view: BojiPendulumRowView194, context: Context) {
        view.interactive = interactive
        view.reduceMotion = reduceMotion
        view.onTap = onTap
        view.onCollide = onCollide
        view.onLand = onLand
        view.apply(items, kick: kick)
    }

    static func dismantleUIView(_ view: BojiPendulumRowView194, coordinator: ()) {
        view.teardown()
    }
}

final class BojiPendulumRowView194: UIView, UIGestureRecognizerDelegate {
    @MainActor final class Bob {
        let id: String
        var slot: Int
        var hookX: CGFloat
        var size: CGSize
        var length: CGFloat
        var halfWidth: CGFloat
        var stiffness: CGFloat
        var damping: CGFloat
        var tiltGain: CGFloat
        var celebrateToken: Int
        var label: String
        var prelude: AnyView?
        var preludeSize: CGSize
        var theta: CGFloat = 0
        var omega: CGFloat = 0
        var dragging = false
        /// 落钩动画进行中：物理不推它，transform 交给 UIView 动画。
        var frozen = false
        let host: UIHostingController<AnyView>

        var contentView: UIView {
            host.loadViewIfNeeded()
            if let v = host.view { return v }
            let fallback = UIView(frame: .zero)
            host.view = fallback
            return fallback
        }

        init(_ item: BojiPendulumItem194) {
            id = item.id
            slot = item.slot
            hookX = item.hookX
            size = item.size
            length = item.length
            halfWidth = item.halfWidth
            stiffness = item.stiffness
            damping = item.damping
            tiltGain = item.tiltGain
            celebrateToken = item.celebrateToken
            label = item.accessibilityLabel
            prelude = item.prelude
            preludeSize = item.preludeSize
            host = UIHostingController(rootView: item.content)
            if #available(iOS 16.4, *) { host.safeAreaRegions = [] }
            let v = { host.loadViewIfNeeded(); return host.view ?? UIView() }()
            v.backgroundColor = .clear
            v.isUserInteractionEnabled = false
            v.accessibilityElementsHidden = true
            v.layer.anchorPoint = CGPoint(x: 0.5, y: 0)
            v.bounds = CGRect(origin: .zero, size: item.size)
        }

        func update(_ item: BojiPendulumItem194) {
            slot = item.slot
            hookX = item.hookX
            length = item.length
            halfWidth = item.halfWidth
            stiffness = item.stiffness
            damping = item.damping
            tiltGain = item.tiltGain
            label = item.accessibilityLabel
            prelude = item.prelude
            preludeSize = item.preludeSize
            if size != item.size {
                size = item.size
                contentView.bounds = CGRect(origin: .zero, size: item.size)
            }
            host.rootView = item.content
        }
    }

    var interactive = true { didSet { if oldValue != interactive { isUserInteractionEnabled = interactive } } }
    var reduceMotion = false
    var onTap: (String) -> Void = { _ in }
    var onCollide: (CGFloat) -> Void = { _ in }
    var onLand: (Int) -> Void = { _ in }

    private var bobs: [Bob] = []
    private var link: CADisplayLink?
    private var lastTimestamp: CFTimeInterval = 0
    private var quiet: CFTimeInterval = 0
    private var tilt: CGFloat = 0
    private var lastKick = 0
    private var lastCollision: CFTimeInterval = 0
    private var motionRetained = false
    private var tiltObserver: AnyCancellable?
    private weak var dragged: Bob?
    private var dragLastTheta: CGFloat = 0
    private var dragLastTime: CFTimeInterval = 0
    /// 还没上屏时就要求落钩的挂件：上屏后再播。
    private var pendingCelebrations: [String] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.delegate = self
        pan.maximumNumberOfTouches = 1
        addGestureRecognizer(pan)
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tap.delegate = self
        addGestureRecognizer(tap)
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // MARK: 数据

    func apply(_ items: [BojiPendulumItem194], kick: Int) {
        var next: [Bob] = []
        var added: [(Bob, BojiPendulumItem194)] = []
        for item in items {
            if let bob = bobs.first(where: { $0.id == item.id }) {
                bob.update(item)
                if item.celebrateToken != bob.celebrateToken {
                    bob.celebrateToken = item.celebrateToken
                    if item.celebrateToken > 0 { requestCelebration(bob) }
                }
                next.append(bob)
            } else {
                let bob = Bob(item)
                addSubview(bob.contentView)
                next.append(bob)
                added.append((bob, item))
            }
        }
        // 被换掉的挂件：同一个钩子上有新挂件 → 撕下来掉出画面；否则直接拿掉。
        for old in bobs where !next.contains(where: { $0 === old }) {
            let replaced = next.contains(where: { $0.slot == old.slot })
            if replaced && !reduceMotion && window != nil { tearOff(old) } else { old.contentView.removeFromSuperview() }
        }
        bobs = next.sorted { $0.hookX < $1.hookX }
        for (bob, item) in added where item.celebrateToken > 0 {
            requestCelebration(bob)
        }
        if kick != lastKick {
            lastKick = kick
            if !reduceMotion {
                for (index, bob) in bobs.enumerated() where !bob.frozen { bob.omega += index % 2 == 0 ? -0.75 : 0.75 }
            }
        }
        layoutBobs()
        wake()
    }

    func teardown() {
        stopLink()
        releaseMotion()
        bobs.forEach { $0.contentView.removeFromSuperview() }
        bobs.removeAll()
    }

    // MARK: 落钩

    private func requestCelebration(_ bob: Bob) {
        if window == nil {
            if !pendingCelebrations.contains(bob.id) { pendingCelebrations.append(bob.id) }
            // 先藏起来，等上屏后从上方落下。
            if !reduceMotion { bob.frozen = true; bob.contentView.alpha = 0 }
            return
        }
        celebrate(bob, prelude: bob.prelude, preludeSize: bob.preludeSize)
    }

    private func flushPendingCelebrations() {
        guard !pendingCelebrations.isEmpty else { return }
        let ids = pendingCelebrations
        pendingCelebrations.removeAll()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            guard let self, self.window != nil else { return }
            for id in ids {
                if let bob = self.bobs.first(where: { $0.id == id }) { self.celebrate(bob, prelude: bob.prelude, preludeSize: bob.preludeSize) }
            }
        }
    }

    private func celebrate(_ bob: Bob, prelude: AnyView?, preludeSize: CGSize) {
        guard !reduceMotion, window != nil else {
            bob.frozen = false
            bob.contentView.alpha = 1
            bob.contentView.transform = .identity
            BojiHaptics.heavyDrop()
            onLand(bob.slot)
            return
        }
        bob.frozen = true
        bob.theta = 0
        bob.omega = 0
        let medal = bob.contentView
        medal.layer.removeAllAnimations()
        medal.transform = CGAffineTransform(translationX: 0, y: -bounds.height - 260)
        medal.alpha = 1

        var tag: UIView?
        if let prelude, preludeSize != .zero {
            let host = UIHostingController(rootView: prelude)
            if #available(iOS 16.4, *) { host.safeAreaRegions = [] }
            host.loadViewIfNeeded()
            if let tagView = host.view {
                tagView.backgroundColor = .clear
                tagView.isUserInteractionEnabled = false
                tagView.layer.anchorPoint = CGPoint(x: 0.5, y: 0)
                tagView.bounds = CGRect(origin: .zero, size: preludeSize)
                tagView.center = CGPoint(x: bob.hookX, y: 0)
                insertSubview(tagView, belowSubview: medal)
                tag = tagView
            }
        }

        // 1. 最后一个孔被打穿：吊牌抖一下
        if let tag {
            UIView.animateKeyframes(withDuration: 0.32, delay: 0.05, options: []) {
                UIView.addKeyframe(withRelativeStartTime: 0, relativeDuration: 0.3) { tag.transform = CGAffineTransform(rotationAngle: 0.10) }
                UIView.addKeyframe(withRelativeStartTime: 0.3, relativeDuration: 0.4) { tag.transform = CGAffineTransform(rotationAngle: -0.07) }
                UIView.addKeyframe(withRelativeStartTime: 0.7, relativeDuration: 0.3) { tag.transform = .identity }
            }
            // 2. 从棉绳上撕下来，翻着掉出画面
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.42) {
                BojiSound194.play(.tear)
                BojiHaptics.tick()
                let drift = CGFloat.random(in: -50...50)
                let spin = CGFloat.random(in: 0.7...1.1) * (drift >= 0 ? 1 : -1)
                UIView.animate(withDuration: 0.7, delay: 0, options: [.curveEaseIn]) {
                    tag.transform = CGAffineTransform(translationX: drift, y: 560).rotated(by: spin)
                    tag.alpha = 0
                } completion: { _ in tag.removeFromSuperview() }
            }
        }

        // 3. 奖牌从上方落到钩子上，撞一下，来回摆着停下
        let dropDelay: TimeInterval = tag == nil ? 0.1 : 0.62
        UIView.animate(withDuration: 0.44, delay: dropDelay, options: [.curveEaseIn]) {
            medal.transform = .identity
        } completion: { [weak self] _ in
            guard let self else { return }
            BojiSound194.play(.land)
            BojiHaptics.heavyDrop()
            self.onLand(bob.slot)
            UIView.animate(withDuration: 0.11, delay: 0, options: [.curveEaseOut]) {
                medal.transform = CGAffineTransform(translationX: 0, y: -12)
            } completion: { _ in
                UIView.animate(withDuration: 0.16, delay: 0, options: [.curveEaseIn]) {
                    medal.transform = .identity
                } completion: { _ in
                    bob.frozen = false
                    bob.omega = Bool.random() ? 2.6 : -2.6
                    self.wake()
                }
            }
        }
    }

    private func tearOff(_ bob: Bob) {
        let view = bob.contentView
        let drift = CGFloat.random(in: -40...40)
        UIView.animate(withDuration: 0.6, delay: 0, options: [.curveEaseIn]) {
            view.transform = CGAffineTransform(translationX: drift, y: 520).rotated(by: drift >= 0 ? 0.9 : -0.9)
            view.alpha = 0
        } completion: { _ in view.removeFromSuperview() }
    }

    // MARK: 生命周期

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            stopLink()
            releaseMotion()
        } else {
            retainMotion()
            wake()
            flushPendingCelebrations()
        }
    }

    private func retainMotion() {
        guard !motionRetained, !reduceMotion else { return }
        motionRetained = true
        BojiCanvasMotion.shared.retain()
        tiltObserver = BojiCanvasMotion.shared.$x
            .removeDuplicates()
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.wake() } }
    }

    private func releaseMotion() {
        guard motionRetained else { return }
        motionRetained = false
        tiltObserver = nil
        BojiCanvasMotion.shared.release()
    }

    private func wake() {
        guard window != nil else { return }
        quiet = 0
        guard link == nil else { return }
        if reduceMotion {
            for bob in bobs where !bob.frozen && !bob.dragging { bob.theta = 0; bob.omega = 0 }
            layoutBobs()
            return
        }
        let displayLink = CADisplayLink(target: self, selector: #selector(step(_:)))
        displayLink.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        displayLink.add(to: .main, forMode: .common)
        link = displayLink
        lastTimestamp = 0
    }

    private func stopLink() {
        link?.invalidate()
        link = nil
    }

    // MARK: 物理

    @objc private func step(_ displayLink: CADisplayLink) {
        let now = displayLink.timestamp
        let dt = lastTimestamp == 0 ? 1.0 / 60.0 : min(1.0 / 30.0, now - lastTimestamp)
        lastTimestamp = now
        let target = reduceMotion ? 0 : CGFloat(BojiCanvasMotion.shared.x) * 0.24
        tilt += (target - tilt) * 0.12
        let substeps = 3
        let h = CGFloat(dt) / CGFloat(substeps)
        for pass in 0..<substeps {
            for bob in bobs where !bob.dragging && !bob.frozen {
                let accel = -bob.stiffness * sin(bob.theta - tilt * bob.tiltGain) - bob.damping * bob.omega
                bob.omega += accel * h
                bob.theta += bob.omega * h
            }
            collide(report: pass == 0, now: now)
        }
        layoutBobs()

        var energy: CGFloat = abs(target - tilt)
        for bob in bobs { energy += abs(bob.omega) + abs(bob.theta - tilt * bob.tiltGain) }
        if energy < 0.003 && dragged == nil && !bobs.contains(where: \.frozen) {
            quiet += dt
            if quiet > 2 { stopLink() }
        } else {
            quiet = 0
        }
    }

    private func collide(report: Bool, now: CFTimeInterval) {
        guard bobs.count > 1 else { return }
        for index in 0..<(bobs.count - 1) {
            let a = bobs[index], b = bobs[index + 1]
            if a.frozen || b.frozen { continue }
            let ax = a.hookX + a.length * sin(a.theta)
            let bx = b.hookX + b.length * sin(b.theta)
            let gap = bx - ax - (a.halfWidth + b.halfWidth)
            guard gap < 0 else { continue }
            let ca = max(0.2, a.length * cos(a.theta))
            let cb = max(0.2, b.length * cos(b.theta))
            let va = a.omega * ca, vb = b.omega * cb
            let closing = va - vb
            if closing > 0 {
                let restitution: CGFloat = 0.45
                let mean = (va + vb) / 2
                if !a.dragging { a.omega = (mean - restitution * closing / 2) / ca }
                if !b.dragging { b.omega = (mean + restitution * closing / 2) / cb }
                if report, closing > 45, now - lastCollision > 0.07 {
                    lastCollision = now
                    onCollide(min(1, closing / 420))
                }
            }
            let push = -gap / 2
            if !a.dragging { a.theta -= push / a.length }
            if !b.dragging { b.theta += push / b.length }
        }
    }

    private func layoutBobs() {
        for bob in bobs where !bob.frozen {
            let view = bob.contentView
            if view.center != CGPoint(x: bob.hookX, y: 0) { view.center = CGPoint(x: bob.hookX, y: 0) }
            view.transform = CGAffineTransform(rotationAngle: -bob.theta)
        }
    }

    // MARK: 手势

    /// 屏幕上的点落在哪个挂件上（按挂件当前的转角反算到它自己的坐标系里）。
    private func hitBob(at point: CGPoint) -> Bob? {
        for bob in bobs.reversed() where !bob.frozen {
            let dx = point.x - bob.hookX, dy = point.y
            let c = cos(bob.theta), s = sin(bob.theta)
            let lx = dx * c - dy * s
            let ly = dx * s + dy * c
            if abs(lx) <= bob.size.width / 2 + 6, ly >= -4, ly <= bob.size.height + 6 { return bob }
        }
        return nil
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        interactive && hitBob(at: point) != nil
    }

    override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        let location = recognizer.location(in: self)
        guard interactive, hitBob(at: location) != nil else { return false }
        if let pan = recognizer as? UIPanGestureRecognizer {
            // 竖着划留给页面滚动，横着拨才是拨挂件。
            let velocity = pan.velocity(in: self)
            return abs(velocity.x) > abs(velocity.y) * 0.8
        }
        return true
    }

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended, let bob = hitBob(at: recognizer.location(in: self)) else { return }
        onTap(bob.id)
    }

    @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
        let point = recognizer.location(in: self)
        switch recognizer.state {
        case .began:
            guard let bob = hitBob(at: point) else { return }
            dragged = bob
            bob.dragging = true
            dragLastTheta = bob.theta
            dragLastTime = CACurrentMediaTime()
            BojiHaptics.selection()
            wake()
        case .changed:
            guard let bob = dragged else { return }
            let theta = max(-1.2, min(1.2, atan2(point.x - bob.hookX, max(10, point.y))))
            let now = CACurrentMediaTime()
            let dt = max(1.0 / 240.0, now - dragLastTime)
            bob.omega = bob.omega * 0.4 + 0.6 * (theta - dragLastTheta) / CGFloat(dt)
            bob.theta = reduceMotion ? 0 : theta
            dragLastTheta = theta
            dragLastTime = now
            wake()
        case .ended, .cancelled, .failed:
            guard let bob = dragged else { return }
            bob.dragging = false
            bob.omega = max(-12, min(12, bob.omega))
            if CACurrentMediaTime() - dragLastTime > 0.08 { bob.omega *= 0.3 }
            dragged = nil
            wake()
        default:
            break
        }
    }

    // MARK: 旁白

    @MainActor private final class Element: UIAccessibilityElement {
        var activate: () -> Void = {}
        override func accessibilityActivate() -> Bool { activate(); return true }
    }

    override var accessibilityElements: [Any]? {
        get {
            guard interactive else { return [] }
            return bobs.filter { !$0.label.isEmpty }.map { bob in
                let element = Element(accessibilityContainer: self)
                element.accessibilityLabel = bob.label
                element.accessibilityTraits = .button
                element.accessibilityFrameInContainerSpace = CGRect(x: bob.hookX - bob.size.width / 2, y: 0, width: bob.size.width, height: bob.size.height)
                let id = bob.id
                element.activate = { [weak self] in self?.onTap(id) }
                return element
            }
        }
        set { }
    }
}

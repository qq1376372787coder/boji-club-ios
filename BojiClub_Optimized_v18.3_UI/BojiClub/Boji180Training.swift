import SwiftUI
import UIKit

// BUILD180 · Training：记录页训练 Tab 重排、饮食输入栏、三个 Tab 共用的「桌面图标式」拖拽排序。

// MARK: - 1. 拖拽排序容器

/// 记录页外层 ScrollView 的 proxy，拖到屏幕上下边缘时用它自动滚动。
struct B180ScrollProxyKey: EnvironmentKey {
    static let defaultValue: ScrollViewProxy? = nil
}

extension EnvironmentValues {
    var b180ScrollProxy: ScrollViewProxy? {
        get { self[B180ScrollProxyKey.self] }
        set { self[B180ScrollProxyKey.self] = newValue }
    }
}

/// 各卡片在全局坐标里的布局位置（不含拖动时的位移）。
struct B180CardFramesKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

/// 拖动排序进行中：上报给记录页，记录页据此锁住外层滚动（拖卡片时页面不跟着滚）。
struct B180ReorderingKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

/// 像手机桌面图标一样排序：按住 0.35 秒卡片浮起，跟着手指走，其它卡片实时弹性让位；
/// 靠近屏幕上下边缘自动滚动；松手落位并保存。
///
/// BUILD182 #9：原来每张卡片挂的是 `.highPriorityGesture(LongPress.sequenced(before: Drag))`。
/// 高优先级手势在判定结束前会压住外层 ScrollView 的拖动——手指只要从卡片上开始滑，整页就滑不动，
/// 记录页三个 Tab 卡片铺满全屏，表现就是「上下滑不了」。
/// 现在：iOS 18+ 用 UIKit 长按识别器（按住期间手指移动超过 10pt 就判定为滚动、长按作废，和系统滚动天然共存）；
/// iOS 17 用 simultaneousGesture（不抢滚动）。真正开始拖动后再通过 `B180ReorderingKey` 锁住外层滚动。
/// 卡片位置只在拖动时才触发重绘（平时滚动只写引用盒子，不改任何状态）。
struct B180ReorderableStack<Content: View>: View {
    let ids: [String]
    var spacing: CGFloat = 14
    /// 松手后的新顺序（只在顺序真的变了时调用）。
    let onCommit: ([String]) -> Void
    @ViewBuilder let content: (String) -> Content

    @Environment(\.b180ScrollProxy) private var scrollProxy
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var working: [String]?
    @State private var draggingID: String?
    @State private var fingerY: CGFloat = 0
    @State private var grabDY: CGFloat?
    /// 卡片位置放在引用盒子里：平时滚动只写盒子、不触发重绘；只有拖动中才用 layoutTick 让页面跟着刷新。
    @State private var box = B180FrameBox()
    @State private var layoutTick = 0
    @State private var autoScroll = 0

    private var order: [String] { working ?? ids }
    private var swapAnimation: Animation? { reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.82) }
    private static var space: String { "b180.stack" }

    private var frames: [String: CGRect] { box.frames }
    private var localFingerY: CGFloat {
        if let container = box.containerView, let window = container.window {
            return container.convert(CGPoint(x: 0, y: fingerY), from: window).y
        }
        return fingerY - box.origin.y
    }

    var body: some View {
        let _ = layoutTick
        VStack(alignment: .leading, spacing: spacing) {
            ForEach(order, id: \.self) { id in
                let isDragging = draggingID == id
                content(id)
                    .scaleEffect(isDragging ? 1.03 : 1)
                    .shadow(color: Color.black.opacity(isDragging ? 0.18 : 0), radius: isDragging ? 22 : 0, y: isDragging ? 12 : 0)
                    .offset(y: isDragging ? dragOffset(for: id) : 0)
                    // 位置改用容器局部坐标：平时竖向滚动零 120Hz 全局坐标回调。
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { frame in
                        guard frame.width > 0, frame.height > 0 else { return }
                        box.frames[id] = frame
                        if draggingID != nil {
                            layoutTick &+= 1
                            updateTarget()
                        }
                    }
                    .zIndex(isDragging ? 10 : 0)
                    .id(id)
                    .modifier(B180ReorderGesture(
                        onBegin: { point in begin(id, at: point) },
                        onMove: { point in move(id, to: point) },
                        onEnd: { finish() },
                        onStep: { delta in step(id, by: delta) }
                    ))
                    .accessibilityAction(named: "上移一位") { step(id, by: -1) }
                    .accessibilityAction(named: "下移一位") { step(id, by: 1) }
            }
        }
        .coordinateSpace(name: Self.space)
        .background(B180ContainerAnchorView(box: box))
        .preference(key: B180ReorderingKey.self, value: draggingID != nil)
        .bojiOnChange(of: ids) { _, _ in
            if draggingID == nil { working = nil }
        }
        .task(id: autoScroll) { await runAutoScroll() }
    }

    // MARK: 手势回调（坐标一律是全局 / 窗口坐标）

    private func dragOffset(for id: String) -> CGFloat {
        guard let grab = grabDY, let frame = frames[id] else { return 0 }
        return (localFingerY - grab) - frame.minY
    }

    private func begin(_ id: String, at point: CGPoint?) {
        guard draggingID == nil else { return }
        BojiHaptics.latch()
        working = ids
        if let point {
            fingerY = point.y
            grabDY = frames[id].map { localFingerY - $0.minY }
        } else {
            grabDY = nil
        }
        withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.7)) {
            draggingID = id
        }
    }

    private func move(_ id: String, to point: CGPoint) {
        guard draggingID == id else { return }
        fingerY = point.y
        if grabDY == nil, let frame = frames[id] { grabDY = localFingerY - frame.minY }
        updateTarget()
        updateAutoScroll()
    }

    /// 被拖卡片的中心越过哪几张卡片的中线，就插到哪里。换位后被越过的卡片会移到另一侧，不会来回抖。
    private func updateTarget() {
        guard let dragged = draggingID, let grab = grabDY, var list = working,
              let height = frames[dragged]?.height,
              let current = list.firstIndex(of: dragged) else { return }
        let center = localFingerY - grab + height / 2
        var target = 0
        for other in list where other != dragged {
            if let frame = frames[other], frame.midY < center { target += 1 }
        }
        guard target != current else { return }
        list.remove(at: current)
        list.insert(dragged, at: min(target, list.count))
        BojiHaptics.selection()
        withAnimation(swapAnimation) { working = list }
    }

    private func finish() {
        guard draggingID != nil else { return }
        let final = working ?? ids
        let changed = final != ids
        autoScroll = 0
        withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.78)) {
            draggingID = nil
            grabDY = nil
        }
        if changed {
            BojiHaptics.heavyDrop()
            onCommit(final)
        } else {
            BojiHaptics.tick()
        }
        working = nil
    }

    private func step(_ id: String, by delta: Int) {
        var list = ids
        guard let index = list.firstIndex(of: id) else { return }
        let target = max(0, min(list.count - 1, index + delta))
        guard target != index else { return }
        list.swapAt(index, target)
        BojiHaptics.selection()
        withAnimation(swapAnimation) { onCommit(list) }
    }

    // MARK: 边缘自动滚动

    private func updateAutoScroll() {
        let height = Self.windowHeight
        let direction = fingerY < 150 ? -1 : (fingerY > height - 120 ? 1 : 0)
        if direction != autoScroll { autoScroll = direction }
    }

    private func runAutoScroll() async {
        guard autoScroll != 0 else { return }
        while !Task.isCancelled, autoScroll != 0, draggingID != nil {
            if let proxy = scrollProxy, let dragged = draggingID, let list = working,
               let index = list.firstIndex(of: dragged) {
                let targetIndex = autoScroll > 0 ? min(list.count - 1, index + 1) : max(0, index - 1)
                if targetIndex != index {
                    withAnimation(.easeInOut(duration: 0.35)) {
                        proxy.scrollTo(list[targetIndex], anchor: autoScroll > 0 ? .bottom : .top)
                    }
                }
            }
            try? await Task.sleep(nanoseconds: 450_000_000)
        }
    }

    private static var windowHeight: CGFloat {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        return scene?.keyWindow?.bounds.height ?? scene?.screen.bounds.height ?? 800
    }
}

/// BUILD183 #6：两列流式布局。每张卡声明自己占 1 格（半宽）还是 2 格（整宽）：
/// 半宽卡两两并排；单出来的一张半宽卡（后面紧跟整宽卡或已经是最后一张）自动拉成整宽。
struct B183BentoLayout: Layout {
    var spans: [Int]
    var spacing: CGFloat = 10

    /// BUILD191 #3：span 取值。1 = 半宽（一行两张），2 = 整宽，3 = 三分之一宽（一行三张，营养小卡用）。
    static let half = 1
    static let full = 2
    static let third = 3

    /// 每一行放哪些子视图（1～3 个）。半宽和三分之一宽不混在同一行：类型变了就先把上一行收掉。
    func rows(count: Int) -> [[Int]] {
        var rows: [[Int]] = []
        var pending: [Int] = []
        var pendingKind = 0
        func flush() { if !pending.isEmpty { rows.append(pending); pending = []; pendingKind = 0 } }
        for index in 0..<count {
            let span = index < spans.count ? spans[index] : Self.full
            switch span {
            case Self.half, Self.third:
                if pendingKind != span { flush() }
                pending.append(index)
                pendingKind = span
                if pending.count == (span == Self.third ? 3 : 2) { flush() }
            default:
                flush()
                rows.append([index])
            }
        }
        flush()
        return rows
    }

    /// 这一行每张卡的宽度：按行里实际是哪种 span 分。行没放满（例如只剩一张半宽卡）时仍按它自己的份额，不拉成整宽。
    private func itemWidth(_ row: [Int], total width: CGFloat) -> CGFloat {
        guard let first = row.first else { return width }
        let span = first < spans.count ? spans[first] : Self.full
        switch span {
        case Self.third: return row.count >= 3 ? max(0, (width - spacing * 2) / 3) : max(0, (width - spacing * CGFloat(row.count - 1)) / CGFloat(row.count))
        case Self.half: return row.count == 2 ? max(0, (width - spacing) / 2) : width
        default: return width
        }
    }

    private func rowHeight(_ row: [Int], width: CGFloat, subviews: Subviews) -> CGFloat {
        row.map { subviews[$0].sizeThatFits(ProposedViewSize(width: width, height: nil)).height }.max() ?? 0
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 360
        let layoutRows = rows(count: subviews.count)
        var height: CGFloat = 0
        for (index, row) in layoutRows.enumerated() {
            height += rowHeight(row, width: itemWidth(row, total: width), subviews: subviews)
            if index > 0 { height += spacing }
        }
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let width = bounds.width
        var y = bounds.minY
        for row in rows(count: subviews.count) {
            let itemWidth = itemWidth(row, total: width)
            let height = rowHeight(row, width: itemWidth, subviews: subviews)
            for (column, index) in row.enumerated() {
                let x = bounds.minX + CGFloat(column) * (itemWidth + spacing)
                // 同一行的卡一样高。
                subviews[index].place(at: CGPoint(x: x, y: y), anchor: .topLeading,
                                      proposal: ProposedViewSize(width: itemWidth, height: row.count >= 2 ? height : nil))
            }
            y += height + spacing
        }
    }
}

/// BUILD183 #6：整宽 / 半宽混排的长按拖动排序（训练、饮食、身体三页通用）。
/// 手势、跟手、边缘自动滚动和 B180ReorderableStack 一样；「插到哪里」改成二维：
/// 被拖卡片的中心进入哪张卡片的范围（四周各缩进 12%，防止来回抖），就换到那张卡片的位置。
struct B183ReorderableBento<Content: View>: View {
    let ids: [String]
    var spacing: CGFloat = 10
    /// 1 = 半宽，2 = 整宽。
    let span: (String) -> Int
    let onCommit: ([String]) -> Void
    @ViewBuilder let content: (String) -> Content

    @Environment(\.b180ScrollProxy) private var scrollProxy
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    @State private var working: [String]?
    @State private var draggingID: String?
    @State private var finger: CGPoint = .zero
    @State private var grab: CGSize?
    @State private var box = B180FrameBox()
    @State private var layoutTick = 0
    @State private var autoScroll = 0

    private var order: [String] { working ?? ids }
    private var swapAnimation: Animation? { reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.84) }
    private var frames: [String: CGRect] { box.frames }
    /// BUILD187 #5 + v19：卡片位置始终按容器局部坐标量（滚页时不变化、零 120Hz 重绘）；
    /// 手指窗口坐标通过 containerView.convert 实时换算，彻底摆脱全局 onGeometryChange 漂移与断手势问题。
    private static var space: String { "b183.bento" }
    private var localFinger: CGPoint {
        if let container = box.containerView, let window = container.window {
            return container.convert(finger, from: window)
        }
        return CGPoint(x: finger.x - box.origin.x, y: finger.y - box.origin.y)
    }

    var body: some View {
        let _ = layoutTick
        let list = order
        // 单一稳定容器树：绝不在 draggingID == nil 时切换容器类型，避免长按瞬间销毁子树导致手势中断或卡死。
        B183BentoLayout(spans: list.map(span), spacing: spacing) {
            ForEach(list, id: \.self) { id in
                let isDragging = draggingID == id
                content(id)
                    .scaleEffect(isDragging ? 1.025 : 1)
                    .shadow(
                        color: isDragging ? Color.black.opacity(0.16) : .clear,
                        radius: isDragging ? 20 : 0,
                        y: isDragging ? 10 : 0
                    )
                    .offset(isDragging ? dragOffset(for: id) : .zero)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { frame in
                        guard frame.width > 0, frame.height > 0 else { return }
                        box.frames[id] = frame
                    }
                    .zIndex(isDragging ? 10 : 0)
                    .id(id)
                    .modifier(B180ReorderGesture(
                        onBegin: { point in begin(id, at: point) },
                        onMove: { point in move(id, to: point) },
                        onEnd: { finish() },
                        onStep: { delta in step(id, by: delta) }
                    ))
                    .accessibilityAction(named: "上移一位") { step(id, by: -1) }
                    .accessibilityAction(named: "下移一位") { step(id, by: 1) }
            }
        }
        .coordinateSpace(name: Self.space)
        .background(B180ContainerAnchorView(box: box))
        .preference(key: B180ReorderingKey.self, value: draggingID != nil)
        .bojiOnChange(of: ids) { _, newIDs in
            if let dragged = draggingID, !newIDs.contains(dragged) {
                cancelDrag()
            } else if draggingID == nil {
                working = nil
            }
        }
        .bojiOnChange(of: scenePhase) { _, phase in
            if phase != .active, draggingID != nil { cancelDrag() }
        }
        .onDisappear {
            if draggingID != nil { cancelDrag() }
        }
        .task(id: autoScroll) { await runAutoScroll() }
    }

    private func dragOffset(for id: String) -> CGSize {
        guard let grab, let frame = frames[id] else { return .zero }
        let p = localFinger
        return CGSize(width: (p.x - grab.width) - frame.minX, height: (p.y - grab.height) - frame.minY)
    }

    private func begin(_ id: String, at point: CGPoint?) {
        guard draggingID == nil, ids.contains(id) else { return }
        BojiHaptics.latch()
        working = ids
        box.lastSwapAt = 0
        if let point {
            finger = point
            if let frame = frames[id] {
                let p = localFinger
                grab = CGSize(width: p.x - frame.minX, height: p.y - frame.minY)
            } else {
                grab = nil
            }
        } else {
            grab = nil
        }
        withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.78)) {
            draggingID = id
        }
    }

    private func move(_ id: String, to point: CGPoint) {
        guard draggingID == id else { return }
        finger = point
        if grab == nil, let frame = frames[id] {
            let p = localFinger
            grab = CGSize(width: p.x - frame.minX, height: p.y - frame.minY)
        }
        updateTarget()
        updateAutoScroll()
    }

    private func updateTarget() {
        guard let dragged = draggingID, let grab, var list = working,
              let size = frames[dragged]?.size,
              let current = list.firstIndex(of: dragged) else { return }
        let now = Date().timeIntervalSinceReferenceDate
        guard now - box.lastSwapAt >= 0.085 else { return }
        let p = localFinger
        let center = CGPoint(x: p.x - grab.width + size.width / 2, y: p.y - grab.height + size.height / 2)
        guard let hit = list.first(where: { other in
            guard other != dragged, let frame = frames[other] else { return false }
            return frame.insetBy(dx: frame.width * 0.16, dy: frame.height * 0.16).contains(center)
        }), let target = list.firstIndex(of: hit), target != current else { return }
        box.lastSwapAt = now
        list.remove(at: current)
        list.insert(dragged, at: min(target, list.count))
        BojiHaptics.selection()
        withAnimation(swapAnimation) { working = list }
    }

    private func finish() {
        guard draggingID != nil else { return }
        let final = working ?? ids
        let changed = final != ids
        autoScroll = 0
        withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.82)) {
            draggingID = nil
            grab = nil
        }
        if changed {
            BojiHaptics.heavyDrop()
            onCommit(final)
        } else {
            BojiHaptics.tick()
        }
        working = nil
    }

    private func cancelDrag() {
        autoScroll = 0
        draggingID = nil
        grab = nil
        working = nil
    }

    private func step(_ id: String, by delta: Int) {
        var list = ids
        guard let index = list.firstIndex(of: id) else { return }
        let target = max(0, min(list.count - 1, index + delta))
        guard target != index else { return }
        list.swapAt(index, target)
        BojiHaptics.selection()
        withAnimation(swapAnimation) { onCommit(list) }
    }

    private func updateAutoScroll() {
        let height = Self.windowHeight
        let direction = finger.y < 150 ? -1 : (finger.y > height - 120 ? 1 : 0)
        if direction != autoScroll { autoScroll = direction }
    }

    private func runAutoScroll() async {
        guard autoScroll != 0 else { return }
        while !Task.isCancelled, autoScroll != 0, draggingID != nil {
            if let proxy = scrollProxy, let dragged = draggingID, let list = working,
               let index = list.firstIndex(of: dragged) {
                // 半宽卡一行两张、三分之一宽一行三张：一次跨一整行，才能真的滚到上 / 下一行。
                let dragSpan = span(dragged)
                let step = dragSpan == B183BentoLayout.third ? 3 : (dragSpan == B183BentoLayout.half ? 2 : 1)
                let targetIndex = autoScroll > 0 ? min(list.count - 1, index + step) : max(0, index - step)
                if targetIndex != index {
                    withAnimation(.easeInOut(duration: 0.35)) {
                        proxy.scrollTo(list[targetIndex], anchor: autoScroll > 0 ? .bottom : .top)
                    }
                }
            }
            try? await Task.sleep(nanoseconds: 450_000_000)
        }
    }

    private static var windowHeight: CGFloat {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        return scene?.keyWindow?.bounds.height ?? scene?.screen.bounds.height ?? 800
    }
}

/// 记录页「整理卡片」入口（iOS 17 的长按菜单用）。
struct B180OrganizeActionKey: EnvironmentKey {
    static let defaultValue: (() -> Void)? = nil
}

extension EnvironmentValues {
    var b180OrganizeCards: (() -> Void)? {
        get { self[B180OrganizeActionKey.self] }
        set { self[B180OrganizeActionKey.self] = newValue }
    }
}

/// 长按排序：iOS 18+ 走 UIKit 长按识别器（和滚动天然共存）；
/// iOS 17 没有 UIGestureRecognizerRepresentable，SwiftUI 的长按 + 拖动组合手势怎么挂都会和滚动抢，
/// 所以改用系统长按菜单：上移 / 下移 / 整理卡片（进布局页用原生拖拽把手排序）。
private struct B180ReorderGesture: ViewModifier {
    let onBegin: (CGPoint?) -> Void
    let onMove: (CGPoint) -> Void
    let onEnd: () -> Void
    let onStep: (Int) -> Void
    @Environment(\.b180OrganizeCards) private var organize

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.gesture(B180ReorderPress(began: onBegin, changed: onMove, ended: onEnd))
                // 卡片自己挂了长按菜单 / 点按的，交给系统按优先级处理；排序长按同时识别（见 B180ReorderPress）。
        } else {
            content.contextMenu {
                Button { onStep(-1) } label: { Label("上移一位", systemImage: "arrow.up") }
                Button { onStep(1) } label: { Label("下移一位", systemImage: "arrow.down") }
                if let organize {
                    Divider()
                    Button { organize() } label: { Label("整理卡片", systemImage: "slider.horizontal.3") }
                }
            }
        }
    }
}

/// UIKit 长按识别器：0.35 秒内手指移动超过 10pt 就作废（交给 ScrollView 滚动），按住不动才进入拖动。
///
/// BUILD185 #16：恢复度、活动圆环、心肺适能、训练负荷这几张卡拖不动。它们整张（或大半张）是按钮 / 点按区 / 图表，
/// 里面的手势先拿到触摸，外层这个长按就一直等不到机会。现在：
/// · 识别器和其它手势同时识别（delegate 一律放行），卡片里的按钮、图表照常工作；
/// · 一旦真的进入拖动（按住 0.35 秒没动），取消卡片内部的触摸——松手时不会再误触发卡片的点击。
@available(iOS 18.0, *)
private struct B180ReorderPress: UIGestureRecognizerRepresentable {
    let began: (CGPoint?) -> Void
    let changed: (CGPoint) -> Void
    let ended: () -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRequireFailureOf other: UIGestureRecognizer) -> Bool { false }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { false }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer()
        recognizer.minimumPressDuration = 0.35
        recognizer.allowableMovement = 10
        recognizer.delegate = context.coordinator
        // 普通点按（不到 0.35 秒）不受影响；进入拖动后才取消内部触摸。
        recognizer.cancelsTouchesInView = true
        recognizer.delaysTouchesBegan = false
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        let point = recognizer.location(in: recognizer.view?.window)
        switch recognizer.state {
        case .began:
            began(point)
            changed(point)
        case .changed:
            changed(point)
        case .ended, .cancelled, .failed:
            ended()
        default:
            break
        }
    }
}

final class B180FrameBox {
    var frames: [String: CGRect] = [:]
    /// B183ReorderableBento：容器在窗口里的原点（备用）。
    var origin: CGPoint = .zero
    /// 容器在 UIKit 层级的弱引用，用于零开销实时坐标换算（无需全局 onGeometryChange）。
    weak var containerView: UIView?
    /// 防抖时间戳：避免连续帧往复换位造成卡片抖动。
    var lastSwapAt: TimeInterval = 0
}

private struct B180ContainerAnchorView: UIViewRepresentable {
    let box: B180FrameBox

    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        box.containerView = view
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        box.containerView = uiView
    }
}

// MARK: - 2. 训练 Tab：指标格（点哪个格，下方趋势图就切到哪个指标）

struct B180MetricTile: Identifiable, Equatable {
    let metric: BojiTrainingPeriodSummary.TrendMetric
    let title: String
    let value: String
    let unit: String
    var id: String { metric.rawValue }
}

struct B180MetricSelector: View {
    let tiles: [B180MetricTile]
    @Binding var selection: BojiTrainingPeriodSummary.TrendMetric
    var tint: Color = BojiColor.brandAccent

    @Namespace private var ns
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// BUILD183 #9：BUILD182 改成横滑胶囊后，最后一个「训练容量」画到了卡片外面（还开了 scrollClipDisabled）。
    /// 现在四格等宽一行、固定在卡片宽度内：上面 11pt 标签，下面 17pt New York 数字 + 单位；点哪格下面的趋势就换成哪个指标。
    var body: some View {
        HStack(spacing: 6) {
            ForEach(tiles) { tile in
                let on = tile.metric == selection
                Button {
                    guard !on else { return }
                    BojiHaptics.selection()
                    withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.84)) { selection = tile.metric }
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(tile.title)
                            .font(.system(size: 11, weight: on ? .semibold : .medium))
                            .foregroundStyle(on ? BojiColor.textPrimary : BojiColor.textTertiary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        HStack(alignment: .firstTextBaseline, spacing: 2) {
                            Text(tile.value)
                                .font(.system(size: 17, weight: .semibold, design: .rounded).monospacedDigit())
                                .foregroundStyle(BojiColor.textPrimary)
                                .contentTransition(.numericText())
                            if !tile.unit.isEmpty {
                                Text(tile.unit)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(BojiColor.textTertiary)
                            }
                        }
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background {
                        // v18：未选中的格子不再各带一块灰底（四块灰方块挤在一起很「表格」），只有选中的那格浮起一层浅底。
                        if on {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color.primary.opacity(0.06))
                                .matchedGeometryEffect(id: "b180-metric", in: ns)
                        }
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.bojiTap)
                .accessibilityLabel("\(tile.title) \(tile.value)\(tile.unit)")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// 出现时从底部「长出来」（柱状图切换指标 / 进入训练页时用）；开了「减弱动态效果」时直接显示。
struct B180GrowFromBottom: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.bojiPageRevealToken) private var revealToken
    @State private var grown = false

    private func triggerGrow(replay: Bool) {
        guard !grown else { return }
        if reduceMotion || revealToken < 0 {
            grown = true
            return
        }
        guard revealToken > 0 else { return }
        withAnimation(.easeOut(duration: 0.42)) { grown = true }
    }

    func body(content: Content) -> some View {
        let visible = grown || reduceMotion || revealToken < 0
        content
            .scaleEffect(x: 1, y: visible ? 1 : 0.04, anchor: .bottom)
            .opacity(visible ? 1 : 0)
            .onAppear { triggerGrow(replay: false) }
            .bojiOnChange(of: revealToken) { _, _ in triggerGrow(replay: true) }
    }
}

/// 日视图里并入总览卡底部的场次时间轴。
struct B180SessionTimelineRow: Identifiable {
    let id: UUID
    let time: String
    let symbol: String
    let title: String
    let summary: String
}

struct B180SessionTimeline: View {
    let rows: [B180SessionTimelineRow]
    let destination: (UUID) -> AnyView

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                NavigationLink {
                    destination(row.id)
                } label: {
                    HStack(alignment: .top, spacing: 12) {
                        VStack(spacing: 0) {
                            Image(systemName: row.symbol)
                                .font(.system(size: 13, weight: .semibold))
                                .symbolRenderingMode(.hierarchical)
                                .foregroundStyle(BojiColor.brandAccent)
                                .frame(width: 28, height: 28)
                                .background(BojiColor.brandAccent.opacity(0.10), in: Circle())
                            if index < rows.count - 1 {
                                Rectangle()
                                    .fill(BojiColor.listDivider)
                                    .frame(width: 1)
                                    .frame(maxHeight: .infinity)
                            }
                        }
                        .frame(width: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(row.title)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(BojiColor.textPrimary)
                                Text(row.time)
                                    .font(.system(size: 13).monospacedDigit())
                                    .foregroundStyle(BojiColor.textTertiary)
                            }
                            Text(row.summary)
                                .font(.system(size: 13))
                                .foregroundStyle(BojiColor.textSecondary)
                                .lineLimit(2)
                        }
                        .padding(.bottom, index < rows.count - 1 ? 14 : 2)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(BojiColor.textTertiary)
                            .padding(.top, 8)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.bojiTapRow)
            }
        }
    }
}

// MARK: - 3. 训练负荷半圆仪表

/// 近 7 天日均 ÷ 近 28 天日均。0–160% 映射到半圆，65–125% 是「稳定」区间。
/// 单色深浅渐变的色带 + 弹性指针，不再是五段彩色条。
struct B180LoadGauge: View {
    private static let revealKey = "records.train.loadGauge"

    let ratioPercent: Int
    let hasData: Bool
    var tint: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.bojiPageRevealToken) private var revealToken
    @State private var shown: Bool

    init(ratioPercent: Int, hasData: Bool, tint: Color = BojiColor.brandAccent) {
        self.ratioPercent = ratioPercent
        self.hasData = hasData
        self.tint = tint
        _shown = State(initialValue: BojiRecordsRevealSession.shared.hasRevealed(Self.revealKey))
    }

    private var fraction: Double { min(1, max(0, Double(ratioPercent) / 160.0)) }

    private func triggerGauge(replay: Bool) {
        guard !shown else { return }
        if reduceMotion || revealToken < 0 {
            shown = true
            return
        }
        guard revealToken > 0 else { return }
        if BojiRecordsRevealSession.shared.hasRevealed(Self.revealKey) {
            shown = true
            return
        }
        BojiRecordsRevealSession.shared.markRevealed(Self.revealKey)
        withAnimation(.spring(response: 0.50, dampingFraction: 0.88)) { shown = true }
    }

    var body: some View {
        let active = shown || reduceMotion || revealToken < 0
        GeometryReader { geo in
            let width = geo.size.width
            let radius = min(width / 2, geo.size.height) - 8
            let center = CGPoint(x: width / 2, y: radius + 8)
            ZStack {
                B180ArcShape(start: 0, end: 1)
                    .stroke(Color.primary.opacity(0.07), style: StrokeStyle(lineWidth: 12, lineCap: .round))
                B180ArcShape(start: 0, end: 1)
                    .trim(from: 0, to: active ? 1 : 0.02)
                    .stroke(
                        AngularGradient(colors: [tint.opacity(0.25), tint.opacity(0.6), tint, tint.opacity(0.6), tint.opacity(0.95)],
                                        center: .bottom, startAngle: .degrees(180), endAngle: .degrees(360)),
                        style: StrokeStyle(lineWidth: 12, lineCap: .round)
                    )
                    .opacity(hasData ? 1 : 0.35)
                // 「稳定」区间刻度
                B180ArcShape(start: 65.0 / 160.0, end: 125.0 / 160.0)
                    .stroke(BojiColor.textPrimary.opacity(0.18), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .padding(-12)
                if hasData {
                    let angle = Angle.degrees(180 + 180 * (active ? fraction : 0))
                    Capsule()
                        .fill(BojiColor.textPrimary)
                        .frame(width: 3, height: radius * 0.78)
                        .offset(y: -radius * 0.39)
                        .rotationEffect(angle + .degrees(90), anchor: .center)
                        .position(center)
                    Circle()
                        .fill(BojiColor.textPrimary)
                        .frame(width: 10, height: 10)
                        .position(center)
                }
            }
        }
        .aspectRatio(2.1, contentMode: .fit)
        .onAppear { triggerGauge(replay: false) }
        .bojiOnChange(of: revealToken) { _, _ in triggerGauge(replay: false) }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.36), value: ratioPercent)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(hasData ? "训练负荷 \(ratioPercent)%" : "训练负荷暂无数据")
    }
}

/// v18：训练负荷改成一根三段式横条（偏低 / 稳定 / 偏高）+ 一个位置点，替代原来的大半圆仪表。
/// 比值 = 近 7 天日均负荷 ÷ 近 28 天日均，0–160% 映射到整条宽度。
struct B180LoadZoneBar: View {
    let ratioPercent: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            let lowEnd = w * 65 / 160
            let highStart = w * 125 / 160
            let x = w * CGFloat(min(160, max(0, ratioPercent))) / 160
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .leading) {
                    HStack(spacing: 3) {
                        Capsule().fill(Color.primary.opacity(0.08)).frame(width: max(0, lowEnd - 3))
                        Capsule().fill(BojiSemantic.success.opacity(0.5)).frame(width: max(0, highStart - lowEnd - 3))
                        Capsule().fill(BojiSemantic.warning.opacity(0.45))
                    }
                    .frame(height: 6)
                    Circle()
                        .fill(BojiColor.cardSurface)
                        .frame(width: 14, height: 14)
                        .overlay(Circle().strokeBorder(BojiColor.textPrimary, lineWidth: 2.5))
                        .offset(x: min(w - 14, max(0, x - 7)))
                }
                .frame(height: 16)
                HStack(spacing: 0) {
                    Text("偏低").frame(width: lowEnd, alignment: .leading)
                    Text("稳定").frame(width: highStart - lowEnd, alignment: .center)
                    Text("偏高").frame(maxWidth: .infinity, alignment: .trailing)
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(BojiColor.textTertiary)
            }
        }
        .frame(height: 40)
        .animation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.85), value: ratioPercent)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("训练负荷 \(ratioPercent)%")
    }
}

/// 半圆弧：start / end 为 0…1，从左（180°）顺时针到右（360°）。
struct B180ArcShape: Shape {
    var start: Double
    var end: Double

    func path(in rect: CGRect) -> Path {
        let radius = min(rect.width / 2, rect.height) - 8
        let center = CGPoint(x: rect.midX, y: rect.minY + radius + 8)
        var path = Path()
        path.addArc(center: center, radius: radius,
                    startAngle: .degrees(180 + 180 * start), endAngle: .degrees(180 + 180 * end), clockwise: false)
        return path
    }
}

// MARK: - 4. 饮食 Tab：一条玻璃输入栏（取代一黑一白两个大按钮）

struct B180DietInputBar: View {
    let onText: () -> Void
    let onCamera: () -> Void
    let onVoice: () -> Void
    var cameraIdentifier: String = "records_diet_add_meal_button"
    var voiceIdentifier: String = "records_diet_add_meal_voice"

    @State private var cameraBounce = 0
    @State private var micBounce = 0

    var body: some View {
        HStack(spacing: 6) {
            Button {
                BojiHaptics.tick()
                onText()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "fork.knife")
                        .font(.system(size: 15, weight: .medium))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(BojiColor.brandAccent)
                    Text("今天吃了什么？")
                        .font(.system(size: 15))
                        .foregroundStyle(BojiColor.textTertiary)
                    Spacer(minLength: 0)
                }
                .padding(.leading, 16)
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.bojiTap)
            .accessibilityLabel("文字记一餐")

            circleButton(symbol: "camera.fill", bounce: cameraBounce, label: "拍照记一餐", identifier: cameraIdentifier) {
                cameraBounce += 1
                onCamera()
            }
            circleButton(symbol: "mic.fill", bounce: micBounce, label: "语音记一餐", identifier: voiceIdentifier) {
                micBounce += 1
                onVoice()
            }
        }
        .padding(5)
        .clubFloatingGlass(in: Capsule())
    }

    private func circleButton(symbol: String, bounce: Int, label: String, identifier: String, action: @escaping () -> Void) -> some View {
        Button {
            BojiHaptics.tick()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(BojiColor.textPrimary)
                .bojiBounce(bounce)
                .frame(width: 44, height: 44)
                .background(Color.primary.opacity(0.06), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.bojiTap)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }
}

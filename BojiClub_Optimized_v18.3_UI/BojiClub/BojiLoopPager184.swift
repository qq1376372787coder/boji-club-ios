import SwiftUI

// MARK: - BUILD184 #1：首页舞台、记录页循环滑动
//
// 做法：首尾各加一张「替身页」。
//
//   [最后一页′] 第 1 页 第 2 页 … 最后一页 [第 1 页′]
//        ↑ 替身                              ↑ 替身
//
// 滑到替身页、停稳的那一刻，不带动画地瞬间跳到真正那一页。用户看到的就是一直往一个方向滑，首尾无缝。
// · 「停稳」：iOS 18 用 `onScrollPhaseChange` 等滚动静止；iOS 17 用 `scrollPosition` 的变化（稍等一下再跳）。
//   用户手指还在拖时不跳。
// · 进度改成环形：连续进度对页数取模；背景层、页码点、标题字号都按「环形最短距离」算位移，
//   从最后一页滑到第一页时，第一页从右边进来，不会倒着飞回去。
// · 替身页只负责显示：唱片不转、音乐不响、按钮不响应。只有真正那一页是「当前页」。

/// 循环分页里的一个位置：真页，或者首尾的替身页。
enum BojiLoopSlot<Page: Hashable>: Hashable {
    /// 第一页左边的替身（显示的是最后一页）。
    case leadingGhost(Page)
    case real(Page)
    /// 最后一页右边的替身（显示的是第一页）。
    case trailingGhost(Page)

    var page: Page {
        switch self {
        case .leadingGhost(let page), .real(let page), .trailingGhost(let page): return page
        }
    }

    var isGhost: Bool {
        if case .real = self { return false }
        return true
    }

    /// 替身 → 它对应的真页。
    var resolved: BojiLoopSlot<Page> { .real(page) }
}

enum BojiLoopPaging {
    /// 分页里实际排列的位置：[最后一页′] + 真页 + [第一页′]。少于 2 页时不加替身。
    static func slots<Page: Hashable>(_ pages: [Page]) -> [BojiLoopSlot<Page>] {
        guard pages.count >= 2, let first = pages.first, let last = pages.last else { return pages.map { .real($0) } }
        return [.leadingGhost(last)] + pages.map { .real($0) } + [.trailingGhost(first)]
    }

    /// 把任意实数折到 [0, count)。
    static func wrap(_ value: CGFloat, count: Int) -> CGFloat {
        guard count > 0 else { return value }
        let n = CGFloat(count)
        let r = value.truncatingRemainder(dividingBy: n)
        return r < 0 ? r + n : r
    }

    /// 分页的横向偏移（以「页宽」为单位，0 = 前替身）→ 环形页码进度 [0, count)。
    static func ringProgress(slotOffset: CGFloat, count: Int) -> CGFloat {
        guard count >= 2 else { return slotOffset }
        return wrap(slotOffset - 1, count: count)
    }

    /// 环形最短距离：`pageIndex - progress`，折到 [-count/2, count/2]。
    /// 背景层位移、页码点、标题字号都用它，跨过首尾时不会倒着飞回去。
    static func ringDelta(_ pageIndex: CGFloat, _ progress: CGFloat, count: Int) -> CGFloat {
        guard count >= 2 else { return pageIndex - progress }
        let n = CGFloat(count)
        var d = (pageIndex - progress).truncatingRemainder(dividingBy: n)
        if d > n / 2 { d -= n }
        if d < -n / 2 { d += n }
        return d
    }

    /// iOS 17 没有连续进度，翻页完成时用动画把进度推到目标页——走环形最近的那一边。
    /// 返回值可能落在 [0, count) 之外（比如 -1 表示「最后一页，从左边来」），消费方都按环形距离算，等价。
    static func nearestProgress(to pageIndex: CGFloat, from progress: CGFloat, count: Int) -> CGFloat {
        progress + ringDelta(pageIndex, progress, count: count)
    }
}

/// 循环分页「停稳」检测。
/// iOS 18：滚动阶段回到 `.idle` 时回调（也会把「是否正在滚动」报出来，拖动中不跳）。
/// iOS 17：没有这个 API，由调用方在 `scrollPosition` 变化后稍等再跳。
struct BojiLoopSettleReader: ViewModifier {
    let onPhase: (_ idle: Bool) -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollPhaseChange { _, phase in
                onPhase(phase == .idle)
            }
        } else {
            content
        }
    }
}

/// BUILD184 #1：记录页替身页和真页的竖向滚动位置保持一致。
/// iOS 18：每页记住自己的竖向位置；替身页出现时用同一个位置，跳回真页那一下内容不会上下错位。
/// iOS 17：不处理（调用方让替身页和真页都回到顶部）。
struct BojiLoopVerticalSync: ViewModifier {
    @Binding var offset: CGFloat
    /// 只有「当前真页」上报自己的位置；替身页读取并对齐位置。
    let reports: Bool
    var isGhost: Bool = false

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.modifier(BojiLoopVerticalSync18(offset: $offset, reports: reports, isGhost: isGhost))
        } else {
            content
        }
    }
}

@available(iOS 18.0, *)
private struct BojiLoopVerticalSync18: ViewModifier {
    @Binding var offset: CGFloat
    let reports: Bool
    let isGhost: Bool
    @State private var position = ScrollPosition(edge: .top)
    @State private var pendingOffset: CGFloat = 0

    func body(content: Content) -> some View {
        // 真页绝不绑定 ScrollPosition / 调用 scrollTo：保留系统原生 UIScrollView 惯性与位置，
        // 彻底杜绝横向切页时触发系统重锚导致的下拉震动；只有替身页才在出现时同步位置。
        if isGhost {
            content
                .scrollPosition($position)
                .onAppear {
                    if offset > 1 {
                        position.scrollTo(y: offset)
                    }
                }
        } else {
            content
                .onScrollGeometryChange(for: CGFloat.self) { geo in
                    geo.contentOffset.y + geo.contentInsets.top
                } action: { _, y in
                    guard reports else { return }
                    pendingOffset = max(0, y)
                }
                .onScrollPhaseChange { _, phase in
                    if reports, phase == .idle, abs(pendingOffset - offset) > 1 {
                        offset = pendingOffset
                    }
                }
        }
    }
}

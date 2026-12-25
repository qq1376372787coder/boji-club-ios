import SwiftUI
import UIKit

// BUILD180 · Report：日报查看页重设计。
// 1. 「记录有更新」默认收成一行，点「查看」才展开，最多先列 3 条。
// 2. 右侧自绘书签条换成顶部吸顶的玻璃章节标签栏：滚动时自动高亮当前章节，点标签平滑跳转。

// MARK: - 1. 记录有更新（可折叠）

struct B180ReportChangesCard: View {
    let changes: [DailyReportSourceChange]
    let onRegenerate: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expanded = false
    @State private var showsAll = false

    private let previewLimit = 3

    private var visibleChanges: [DailyReportSourceChange] {
        showsAll ? changes : Array(changes.prefix(previewLimit))
    }

    private var spring: Animation? {
        reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86)
    }

    var body: some View {
        BojiGlassCard(radius: 20, padding: 14) {
            VStack(alignment: .leading, spacing: 0) {
                header
                if expanded {
                    details
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
                }
            }
        }
        .bojiOnChange(of: changes.count) { _, count in
            if count <= previewLimit { showsAll = false }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 15, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(Color.orange)
                .accessibilityHidden(true)

            HStack(spacing: 0) {
                Text("记录有更新  ")
                Text("\(changes.count)")
                    .contentTransition(.numericText())
                Text(" 处")
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(BojiColor.textPrimary)
            .lineLimit(1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("记录有更新，共 \(changes.count) 处")

            Spacer(minLength: 6)

            Button {
                BojiHaptics.tick()
                withAnimation(spring) {
                    expanded.toggle()
                    if !expanded { showsAll = false }
                }
            } label: {
                HStack(spacing: 3) {
                    Text(expanded ? "收起" : "查看")
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11, weight: .bold))
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                }
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(BojiColor.textSecondary)
                .padding(.horizontal, 10)
                .frame(minHeight: 32)
                .contentShape(Capsule())
            }
            .buttonStyle(.bojiTap)
            .accessibilityLabel(expanded ? "收起改动明细" : "查看改动明细")

            Button("再生成") { onRegenerate() }
                .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .small))
                .accessibilityHint("按最新记录重新生成这份日报")
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 8) {
            Rectangle()
                .fill(BojiColor.listDivider)
                .frame(height: ListMetrics.hairline)
                .padding(.top, 12)
                .padding(.bottom, 2)

            ForEach(visibleChanges) { change in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(change.group)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(BojiColor.textTertiary)
                        .frame(width: 28, alignment: .leading)
                    Text(change.text)
                        .font(.caption)
                        .foregroundStyle(BojiColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
                .transition(.opacity)
            }

            if changes.count > previewLimit && !showsAll {
                Button {
                    BojiHaptics.tick()
                    withAnimation(spring) { showsAll = true }
                } label: {
                    HStack(spacing: 4) {
                        Text("展开全部（共 \(changes.count) 条）")
                        Image(systemName: "chevron.down")
                            .font(.system(size: 11, weight: .bold))
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(BojiColor.textPrimary)
                    .frame(minHeight: 30)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.bojiTap)
                .transition(.opacity)
            }

            Text("生成之后又改过这些，想按最新记录写就再生成一次")
                .font(.caption2)
                .foregroundStyle(BojiColor.textTertiary)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
        }
    }
}

// MARK: - 2. 吸顶章节标签栏

/// 各章节标题在全局坐标里的顶部位置（章节 ID → minY）。
struct B180ReportSectionTopKey: PreferenceKey {
    static let defaultValue: [String: CGFloat] = [:]
    static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

/// 标签栏底边在全局坐标里的位置：大标题收起时标签栏会跟着上移，阈值要跟着变。
struct B180ReportBarBottomKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// 一次跳转请求。带 nonce：连续点同一个标签也能再跳一次。
struct B180ReportJump: Equatable {
    let id: String
    let nonce = UUID()
}

extension View {
    /// 章节锚点：既是 ScrollViewReader 的跳转目标，也向上报告自己的位置，供标签栏自动高亮。
    func b180ReportSection(_ id: String) -> some View {
        background {
            GeometryReader { geo in
                Color.clear.preference(key: B180ReportSectionTopKey.self, value: [id: geo.frame(in: .global).minY])
            }
        }
        .id(id)
    }
}

enum B180ReportSectionTracker {
    /// 当前章节 = 顶部已经越过阈值的最后一个章节；一个都没越过时取第一个章节。
    static func activeSection(tops: [String: CGFloat], threshold: CGFloat) -> String? {
        guard !tops.isEmpty else { return nil }
        let passed = tops.filter { $0.value <= threshold }
        if let current = passed.max(by: { $0.value < $1.value }) { return current.key }
        return tops.min(by: { $0.value < $1.value })?.key
    }
}

struct B180ReportChapterBar: View {
    let items: [BojiReportBookmark]
    let activeID: String?
    let onSelect: (BojiReportBookmark) -> Void

    @Environment(\.bojiTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var highlight

    private func tabID(_ id: String) -> String { "b180-report-tab-" + id }

    var body: some View {
        ScrollViewReader { barProxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(items) { item in
                        tab(item)
                    }
                }
                .padding(4)
            }
            .clipShape(Capsule(style: .continuous))
            .clubFloatingGlass(in: Capsule(style: .continuous))
            .shadow(color: Color.black.opacity(0.06), radius: 10, y: 3)
            .bojiOnChange(of: activeID) { _, id in
                guard let id else { return }
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) {
                    barProxy.scrollTo(tabID(id), anchor: .center)
                }
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.82), value: activeID)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("日报章节")
    }

    private func tab(_ item: BojiReportBookmark) -> some View {
        let active = item.id == activeID
        return Button {
            onSelect(item)
        } label: {
            Text(item.title)
                .font(.system(size: 15, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? BojiColor.textPrimary : BojiColor.textSecondary)
                .lineLimit(1)
                .padding(.horizontal, 14)
                .frame(minHeight: 34)
                .background {
                    if active {
                        Capsule(style: .continuous)
                            .fill(theme.accent.opacity(0.16))
                            .overlay {
                                Capsule(style: .continuous)
                                    .stroke(theme.accent.opacity(0.22), lineWidth: 0.6)
                            }
                            .matchedGeometryEffect(id: "b180-report-tab-highlight", in: highlight)
                    }
                }
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.bojiTap)
        .id(tabID(item.id))
        .accessibilityLabel(item.title)
        .accessibilityHint("跳到这一章")
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

import SwiftUI

// MARK: - BUILD178c 登录页：用户评价弹幕

/// 登录页展示的用户评价。
/// ⚠️ 上线前必须替换成真实、并已获得本人同意公开的评价（App Store 审核指南 5.6 与《广告法》都禁止虚构评价）。
/// 下面几条只是排版示例，用来看效果；`isSample = true` 的条目在 Release 包里不会显示。
struct BojiLoginReview: Identifiable, Hashable {
    let id = UUID()
    let text: String
    let author: String
    var tag: String = ""
    var isSample = false
}

enum BojiLoginReviews {
    static let all: [BojiLoginReview] = [
        .init(text: "拍一张照就记完一餐，终于坚持记满一个月", author: "示例用户 A", tag: "减脂", isSample: true),
        .init(text: "日报会告诉我明天该加重还是减量，像有教练盯着", author: "示例用户 B", tag: "增肌", isSample: true),
        .init(text: "手表一戴，组数自动记，训练时不用一直摸手机", author: "示例用户 C", tag: "力量", isSample: true),
        .init(text: "蛋白差多少克写得清清楚楚，晚上补一杯奶就够", author: "示例用户 D", tag: "塑形", isSample: true),
        .init(text: "周报把一周的节奏摊开看，懒没懒一目了然", author: "示例用户 E", tag: "习惯", isSample: true),
        .init(text: "爬坡机速度坡度随手调，记录比健身房屏幕还全", author: "示例用户 F", tag: "有氧", isSample: true)
    ]

    /// 还没有真实评价时显示的功能短句（不加引号、不署名，不冒充用户评价）。
    /// BUILD180：8 条互不重复、只说功能本身；两条轨道各分 4 条，同一屏不会出现同一句。
    static let features: [BojiLoginReview] = [
        .init(text: "拍一张照，记下一餐", author: ""),
        .init(text: "Apple Watch 帮你数组数", author: ""),
        .init(text: "每天一份训练日报", author: ""),
        .init(text: "蛋白还差多少，一眼看清", author: ""),
        .init(text: "跑步机、爬坡机实时仪表", author: ""),
        .init(text: "每周一送上周复盘", author: ""),
        .init(text: "说一句话，也能记饮食", author: ""),
        .init(text: "体重与体脂，趋势一条线", author: "")
    ]

    static var items: [BojiLoginReview] {
        #if DEBUG
        return all
        #else
        let real = all.filter { !$0.isSample }
        return real.isEmpty ? features : real
        #endif
    }
}

/// 两条轨道，速度和起点错开，像视频弹幕一样从右向左匀速飘过；每条是一枚液态玻璃胶囊。
/// BUILD180：原来三条轨道、每条还会把别的轨道的 2 条再塞一遍，同屏常见重复文字。
/// 现在按序号奇偶均分到两条轨道，每条只放自己的，胶囊间距加大，整体更疏朗。
struct BojiReviewBarrage: View {
    let reviews: [BojiLoginReview]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let laneCount = 2

    var body: some View {
        if reviews.isEmpty {
            Color.clear
        } else {
            VStack(spacing: 18) {
                ForEach(0..<Self.laneCount, id: \.self) { lane in
                    let items = laneItems(lane)
                    if !items.isEmpty {
                        BojiBarrageLane(items: items, speed: [24, 19][lane], phase: [0, 0.5][lane], paused: reduceMotion)
                            .frame(height: 46)
                    }
                }
            }
            .mask {
                // 左右两端渐隐，弹幕从屏幕边缘自然出现和消失。
                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.14),
                                       .init(color: .black, location: 0.86), .init(color: .clear, location: 1)],
                               startPoint: .leading, endPoint: .trailing)
            }
        }
    }

    /// 只有 1 条时放在第一条轨道；不再从别的轨道借条目，保证全局不重复。
    private func laneItems(_ lane: Int) -> [BojiLoginReview] {
        reviews.enumerated()
            .filter { $0.offset % Self.laneCount == lane }
            .map(\.element)
    }
}

private struct BojiBarrageLane: View {
    let items: [BojiLoginReview]
    let speed: Double      // 点 / 秒
    let phase: Double      // 0...1 起点错位
    let paused: Bool
    @Environment(\.scenePhase) private var scenePhase
    @State private var contentWidth: CGFloat = 0
    /// 胶囊之间、以及循环衔接处的间距（两处必须相同，循环才无缝）。
    private let gap: CGFloat = 44

    var body: some View {
        GeometryReader { geo in
            TimelineView(.animation(minimumInterval: 1.0 / 60, paused: paused || scenePhase != .active || contentWidth == 0)) { context in
                let loop = max(1, contentWidth)
                let travelled = context.date.timeIntervalSinceReferenceDate * speed + phase * loop
                let x = -CGFloat(travelled.truncatingRemainder(dividingBy: Double(loop)))
                // 一条轨道内容比屏幕还窄时（真实评价很少），把整段至少撑到一屏宽，
                // 这样首尾衔接的第二份不会和第一份同时出现在屏幕上。
                HStack(spacing: gap) {
                    row(minWidth: geo.size.width)
                    row(minWidth: geo.size.width)
                }
                .fixedSize()
                .offset(x: x + geo.size.width * 0.15)
            }
        }
        .clipped()
    }

    private func row(minWidth: CGFloat) -> some View {
        HStack(spacing: gap) {
            ForEach(items) { item in BojiReviewChip(review: item) }
        }
        .fixedSize()
        .frame(minWidth: minWidth, alignment: .leading)
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { contentWidth = proxy.size.width + gap }
                    .bojiOnChange(of: proxy.size.width) { _, width in contentWidth = width + gap }
            }
        }
    }
}

private struct BojiReviewChip: View {
    let review: BojiLoginReview
    var body: some View {
        HStack(spacing: 8) {
            Text(review.author.isEmpty ? review.text : "“" + review.text + "”")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(BojiColor.textPrimary)
                .lineLimit(1)
            if !review.author.isEmpty {
                Text(review.tag.isEmpty ? review.author : review.author + "  " + review.tag)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(BojiColor.textTertiary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 42)
        .clubFloatingGlass(in: Capsule())
    }
}

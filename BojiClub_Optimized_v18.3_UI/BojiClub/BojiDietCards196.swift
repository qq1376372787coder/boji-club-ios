import SwiftUI

// MARK: - BUILD196-fix：问题3「今天吃得怎么样」只有百分比没有克数 / 问题4「今天的热量」不美观
//
// BUILD197-v13：「今天吃得怎么样」「今天的热量」已经换成 BojiDietCards197.swift 里的新版。
// 这里只留新版还在用的行状态判定（BojiMacroStatus196）、克数格式（bojiGrams196），
// 以及旧热量卡（BojiEnergyBudgetCard189，关掉 BojiRedesign194 时的兜底）还在用的餐次堆叠条。
// 原来的一行营养素（BojiMacroRow196）、进度条（BojiMacroBar196）、半环表盘（BojiEnergyGauge196）已经没有任何地方用，删除。

/// 行/卡的三态：不足、达标、超标。阈值统一在这里，供「一句话结论」和「单行状态」共用，
/// 避免 BojiDiet195.swift 里出现文案和颜色互相矛盾的情况。
enum BojiMacroStatus196 {
    case low, ok, over

    init(ratio: Double, lowCut: Double = 0.9, overCut: Double = 1.1) {
        self = ratio < lowCut ? .low : (ratio > overCut ? .over : .ok)
    }
}

/// 克数统一取整显示（千位用系统分隔符）。千卡调用方自己传 Double，同一个函数够用。
func bojiGrams196(_ v: Double) -> String { Int(v.rounded()).formatted() }

/// 早/午/晚/加餐热量堆叠条：同一色不同明度，不引入彩虹色；未记录的餐次图例用空心点。
struct BojiMealSplitBar196: View {
    /// (餐次名, 这餐的千卡)，顺序固定为早/午/晚/加餐。
    let segments: [(String, Double)]
    /// 条形的总刻度（一般取 max(预算, 已吃)），避免已吃超过预算时条形被截断。
    let scale: Double

    private static let shades: [Double] = [0.85, 0.6, 0.38, 0.22]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geo in
                let w = geo.size.width
                HStack(spacing: 2) {
                    ForEach(Array(segments.enumerated()), id: \.offset) { idx, seg in
                        if seg.1 > 0 {
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(BojiColor.textPrimary.opacity(Self.shades[idx % Self.shades.count]))
                                .frame(width: max(4, w * CGFloat(seg.1 / max(1, scale))))
                        }
                    }
                    Capsule()
                        .fill(BojiPalette195.track)
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 6)
            let activeSegments = Array(segments.enumerated()).filter { $0.element.1 > 0 }
            if !activeSegments.isEmpty {
                HStack(spacing: 12) {
                    ForEach(activeSegments, id: \.offset) { idx, seg in
                        HStack(spacing: 4) {
                            Circle()
                                .fill(BojiColor.textPrimary.opacity(Self.shades[idx % Self.shades.count]))
                                .frame(width: 6, height: 6)
                            Text("\(seg.0) \(bojiGrams196(seg.1))")
                                .font(.system(size: 11, weight: .medium).monospacedDigit())
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(segments.map { "\($0.0) \($0.1 > 0 ? bojiGrams196($0.1) + "千卡" : "未记录")" }.joined(separator: "，"))
    }
}

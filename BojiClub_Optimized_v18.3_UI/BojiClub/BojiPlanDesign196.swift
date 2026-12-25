import SwiftUI

// MARK: - BUILD196-fix：「编排我的计划」「计划广场」共用小件
//
// 两页重设计共享的几个小组件：墨色单强调、hairline 分隔、数字驱动，不再用七彩 palette、
// 不再用封面/插画。独立放一个新文件，不改已有文件里的类型。

/// 7 点周节奏：实心=训练日，空心描边=休息日。替代原来按标题取色的彩色方块（BojiPlanWeekGrid190 / BojiPlanCover195）。
struct PlanRhythmDots196: View {
    /// 7 个元素，true = 训练日。
    let rhythm: [Bool]
    var dotSize: CGFloat = 7
    var spacing: CGFloat = 6

    var body: some View {
        HStack(spacing: spacing) {
            ForEach(Array(rhythm.enumerated()), id: \.offset) { _, on in
                Circle()
                    .fill(on ? BojiColor.textPrimary : Color.clear)
                    .overlay(Circle().strokeBorder(on ? Color.clear : BojiColor.textTertiary, lineWidth: 1))
                    .frame(width: dotSize, height: dotSize)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
    }

    private var accessibilityLabel: String {
        rhythm.enumerated().map { index, on in
            let name = BojiPlanText190.weekdays.indices.contains(index) ? BojiPlanText190.weekdays[index] : "\(index + 1)"
            return "周\(name) " + (on ? "训练" : "休息")
        }.joined(separator: "，")
    }
}

/// 三个等宽数字列：计划周数 / 每周练几天 / 单次时长这类「可比较」的指标。
struct PlanNumberTriplet196: View {
    struct Item { let value: String; let label: String }
    let items: [Item]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.value)
                        .font(.system(size: BojiDS.Size.title, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(BojiColor.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text(item.label)
                        .font(.system(size: BojiDS.Size.caption))
                        .foregroundStyle(BojiColor.textTertiary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// 统一的胶囊按钮样式：筛选、分享/查看入口、原来三种玻璃/实色胶囊收成一种。
/// filled = 选中/主操作（墨色实心）；未选中为描边。
struct BojiPlanPillStyle196: ButtonStyle {
    var filled: Bool
    var height: CGFloat = 34
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: BojiDS.Size.footnote, weight: .semibold))
            .lineLimit(1)
            .padding(.horizontal, 14)
            .frame(minHeight: height)
            .foregroundStyle(filled ? BojiColor.actionBlue : BojiColor.textPrimary)
            .background {
                if filled {
                    Capsule()
                        .fill(BojiColor.actionBlue.opacity(configuration.isPressed ? 0.22 : 0.13))
                        .overlay(Capsule().strokeBorder(BojiColor.actionBlue.opacity(0.35), lineWidth: 0.8))
                } else {
                    Capsule()
                        .fill(configuration.isPressed ? BojiColor.subtleSurface : Color.clear)
                        .overlay(Capsule().strokeBorder(BojiColor.outline, lineWidth: 0.8))
                }
            }
            .contentShape(Capsule())
            .opacity(enabled ? 1 : 0.35)
    }
}

/// 一行「可比较」的计划行：计划名、三数字、周节奏、作者/来源，hairline 由调用方加在外面。
/// 供「计划广场」全部列表、Feed 卡、legacy 列表（BojiPlanRow190）共用。
struct PlanListRow196: View {
    let card: BojiPlanCard190
    /// 行尾文字，例如「在练 · 第 2 周」。
    var trailing: String? = nil

    private var rhythm: [Bool] { (0..<7).map { card.plan.cycle.indices.contains($0) ? card.plan.cycle[$0] != nil : false } }

    /// 根据训练包肌群标签或分化类型生成微缩热力图数据，赋予每张计划卡视觉辨识度。
    private var muscleSets: [String: Int] {
        var out: [String: Int] = [:]
        for pack in card.plan.packs {
            let tag = pack.muscleTag.isEmpty ? pack.title : pack.muscleTag
            let count = max(3, pack.moves.count)
            if tag.contains("胸") || tag.contains("推") { out["胸", default: 0] += count }
            if tag.contains("背") || tag.contains("拉") { out["背", default: 0] += count }
            if tag.contains("肩") { out["肩", default: 0] += count }
            if tag.contains("腿") || tag.contains("臀") || tag.contains("下肢") { out["腿", default: 0] += count }
            if tag.contains("臂") || tag.contains("二头") || tag.contains("三头") { out["手臂", default: 0] += count }
            if tag.contains("核") || tag.contains("腹") { out["核心", default: 0] += count }
        }
        if out.isEmpty {
            let split = (card.splitLabel ?? card.split).lowercased()
            if split.contains("上") { return ["胸": 5, "背": 5, "肩": 4, "手臂": 3] }
            if split.contains("推拉腿") { return ["胸": 6, "背": 6, "腿": 6, "肩": 4] }
            return ["胸": 4, "背": 4, "腿": 4, "核心": 3]
        }
        return out
    }

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .center, spacing: 6) {
                    Text(card.title)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .lineLimit(1)
                    if card.official {
                        Text("官方")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(BojiColor.emerald)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(BojiColor.emerald.opacity(0.12), in: Capsule())
                    }
                    if let trailing, trailing != "查看" {
                        Text(trailing)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(BojiColor.textSecondary)
                            .lineLimit(1)
                    }
                }

                // 紧凑图标指标行，取代干巴巴的三列数字表
                HStack(spacing: 12) {
                    metricChip(symbol: "calendar", text: "\(card.weeks) 周")
                    metricChip(symbol: "flame", text: "\(card.daysPerWeek) 天/周")
                    metricChip(symbol: "clock", text: "\(card.estMinutes) 分")
                }

                HStack(spacing: 10) {
                    PlanRhythmDots196(rhythm: rhythm)
                    Text(card.splitLabel ?? card.plan.splitKind?.label ?? "分化")
                        .font(.system(size: 11))
                        .foregroundStyle(BojiColor.textTertiary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            // 右侧微缩肌群热力线稿 + 轻箭头
            HStack(spacing: 6) {
                B180MuscleHeatMap(sets: muscleSets, tint: BojiColor.emerald, showsBack: false)
                    .frame(width: 44, height: 64)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(BojiColor.textTertiary)
            }
        }
        .padding(.vertical, 14)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func metricChip(symbol: String, text: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(BojiColor.textTertiary)
            Text(text)
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .foregroundStyle(BojiColor.textPrimary)
        }
        .lineLimit(1)
    }
}

/// v22 #13：满宽原生骨架占位（首帧 .loading 恒定撑满屏幕宽度，杜绝塌缩留白与标题裁切）。
struct PlanListPlaceholderRows196: View {
    var count: Int = 4
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            // 顶部官方精选轮播骨架卡
            BojiCard(padding: 12) {
                VStack(alignment: .leading, spacing: 12) {
                    RoundedRectangle(cornerRadius: BojiDS3.Radius.media, style: .continuous)
                        .fill(BojiColor.brandMist)
                        .frame(maxWidth: .infinity)
                        .frame(height: 170)
                    VStack(alignment: .leading, spacing: 6) {
                        Capsule().fill(BojiColor.brandMist).frame(width: 160, height: 15)
                        Capsule().fill(BojiColor.brandMist).frame(width: 220, height: 11)
                    }
                }
            }

            // 排行榜骨架卡片
            BojiCard(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(0..<max(1, count), id: \.self) { index in
                        HStack(spacing: 12) {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(BojiColor.brandMist)
                                .frame(width: 52, height: 64)
                            VStack(alignment: .leading, spacing: 8) {
                                Capsule().fill(BojiColor.brandMist).frame(width: 140, height: 14)
                                Capsule().fill(BojiColor.brandMist).frame(width: 190, height: 11)
                                Capsule().fill(BojiColor.brandMist).frame(width: 100, height: 10)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .overlay(alignment: .bottom) { if index < count - 1 { ListRowHairline().padding(.leading, 78) } }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityHidden(true)
    }
}

/// 空态/错误态：一句文案 + 可选按钮，不用插画。
struct PlanNoticeBlock196: View {
    let title: String
    var subtitle: String? = nil
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 10) {
            Text(title)
                .font(.headline)
                .foregroundStyle(BojiColor.textPrimary)
                .multilineTextAlignment(.center)
            if let subtitle {
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(BojiColor.textSecondary)
                    .multilineTextAlignment(.center)
            }
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(BojiPlanPillStyle196(filled: false))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
        .padding(.horizontal, 24)
    }
}

/// BUILD197-fix2：计划广场筛选栏从 4 排 17 颗胶囊收拢为单行 4 颗下拉筛选胶囊，省出首屏空间。
struct PlanSquareFilterBar196: View {
    @ObservedObject var model: BojiPlanSquareModel190

    private var hasFilter: Bool {
        !model.goal.isEmpty || model.days != 0 || !model.equipment.isEmpty || !model.split.isEmpty
    }

    private var goalOptions: [(String, String)] {
        [("", "全部目标")] + BojiPlanText190.goals.filter { $0 != "综合" }.map { ($0, $0) }
    }
    private var dayOptions: [(String, String)] {
        [("0", "每周天数"), ("2", "每周 2 天"), ("3", "每周 3 天"), ("4", "每周 4 天"), ("5", "每周 5 天"), ("6", "每周 6 天")]
    }
    private var equipOptions: [(String, String)] {
        [("", "全部器械"), ("bodyweight", "徒手"), ("home", "在家能练"), ("gym", "健身房")]
    }
    private var splitOptions: [(String, String)] {
        [("", "全部分化")] + BojiPlanSplit190.allCases.map { ($0.rawValue, $0.label) }
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterMenu(defaultTitle: "目标", options: goalOptions, selection: $model.goal)
                filterMenu(
                    defaultTitle: "每周",
                    options: dayOptions,
                    selection: Binding(get: { String(model.days) }, set: { model.days = Int($0) ?? 0 }),
                    defaultValue: "0"
                )
                filterMenu(defaultTitle: "器械", options: equipOptions, selection: $model.equipment)
                filterMenu(defaultTitle: "分化", options: splitOptions, selection: $model.split)
                if hasFilter {
                    Button {
                        BojiHaptics.selection()
                        model.goal = ""; model.days = 0; model.equipment = ""; model.split = ""
                    } label: {
                        Text("重置")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(BojiColor.textSecondary)
                            .padding(.horizontal, 10)
                            .frame(height: 34)
                    }
                    .buttonStyle(.plain)
                }
            }
            .clubGlassGroup(spacing: 8)
            .padding(.vertical, 2)
        }
    }

    private func filterMenu(defaultTitle: String, options: [(String, String)], selection: Binding<String>, defaultValue: String = "") -> some View {
        let active = selection.wrappedValue != defaultValue
        let currentLabel = active ? (options.first(where: { $0.0 == selection.wrappedValue })?.1 ?? defaultTitle) : defaultTitle
        return Menu {
            ForEach(options, id: \.0) { option in
                Button {
                    BojiHaptics.selection()
                    selection.wrappedValue = option.0
                } label: {
                    if selection.wrappedValue == option.0 {
                        Label(option.1, systemImage: "checkmark")
                    } else {
                        Text(option.1)
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(currentLabel)
                    .font(.system(size: 13, weight: active ? .semibold : .medium))
                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .bold))
            }
            .foregroundStyle(active ? Color.white : BojiColor.textPrimary)
            .padding(.horizontal, 12)
            .frame(height: 34)
            .modifier(BojiFilterPillGlass197(active: active))
        }
    }
}


/// 计划广场筛选胶囊材质：未选中态使用 iOS 26 原生 Liquid Glass，选中态使用高对比墨色实心胶囊。
private struct BojiFilterPillGlass197: ViewModifier {
    let active: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if active {
            content.background(BojiColor.textPrimary, in: Capsule())
        } else {
            content.clubFloatingGlass(in: Capsule())
        }
    }
}

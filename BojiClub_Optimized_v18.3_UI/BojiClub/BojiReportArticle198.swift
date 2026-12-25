import SwiftUI

// MARK: - v18.4：日报 / 周报阅读页重做——「一份好读的小报」
//
// v18.3 把整页改成一长列连续正文：章节头、引文、热力条、正文、编号列表、时间线、参考……七八种样式顺着往下排，
// 中间只靠留白隔开，读起来很散、很长，看不出哪是重点。现在整页只有一种骨架：
//   刊头卡（结论 + 分数 + 今日四格）→ 要点卡（3–5 条，点开看细节）→ 复盘卡（训练 / 饮食 / 恢复 / 综合 分页阅读，
//   一次只读一节，左右滑或点「下一节」）→ 明天卡（编号步骤）→ 数据 → 参考（默认收起）。
// 每一块都是同一种实色卡、同一种 22pt 节标题；颜色只用来区分「训练 / 饮食 / 恢复 / 综合」四个话题，全页一致。
// 周报同一套：周刊头（结论引文 + 7 天柱 + 本周四格）→ 复盘卡 → 下周卡 → 本周数据。

enum BojiReportArticleText {
    /// 把一段 AI 正文拆成「一句结论」+「其余正文」。
    static func split(_ raw: String) -> (headline: String, body: String) {
        let cleaned = raw.replacingOccurrences(of: "**", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return ("", "") }
        if let end = cleaned.firstIndex(where: { "。！？\n".contains($0) }) {
            let headEnd = cleaned.index(after: end)
            let head = cleaned[..<headEnd].trimmingCharacters(in: .whitespacesAndNewlines)
            let rest = cleaned[headEnd...].trimmingCharacters(in: .whitespacesAndNewlines)
            // 第一句太长（超过 46 字）就不当标题，整段作正文。
            if head.count <= 46 { return (head.trimmingCharacters(in: CharacterSet(charactersIn: "。")), rest) }
        }
        return ("", cleaned)
    }

    /// 中文阅读速度按每分钟约 400 字估算。
    static func readingMinutes(_ texts: [String?]) -> Int {
        let count = texts.compactMap { $0 }.reduce(0) { $0 + $1.count }
        return max(1, Int((Double(count) / 400).rounded(.up)))
    }

    static let superscripts: [Character] = ["⁰", "¹", "²", "³", "⁴", "⁵", "⁶", "⁷", "⁸", "⁹"]
    static func superscript(_ n: Int) -> String {
        String(String(n).compactMap { $0.wholeNumberValue.map { superscripts[$0] } })
    }
}

// MARK: 话题（训练 / 饮食 / 恢复 / 综合）——全页唯一的一套颜色

struct BojiReportChapterItem: Identifiable, Equatable {
    let id: String
    let title: String
    let symbol: String
    let tint: Color
    let text: String

    static let trainingTint = Color(red: 0.27, green: 0.46, blue: 0.86)

    static func tint(for id: String) -> Color {
        switch id {
        case "training": return trainingTint
        case "nutrition": return BojiColor.macroCarbs
        case "recovery": return BojiColor.aiViolet
        default: return BojiColor.emerald
        }
    }

    static func make(_ raw: [(String, String, String, String?)]) -> [BojiReportChapterItem] {
        raw.compactMap { item in
            guard let text = item.3?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
            return BojiReportChapterItem(id: item.0, title: item.1, symbol: item.2, tint: tint(for: item.0), text: text)
        }
    }

    static func daily(_ result: AIResult) -> [BojiReportChapterItem] {
        make([
            ("training", "训练", "dumbbell.fill", result.training),
            ("nutrition", "饮食", "fork.knife", result.nutrition),
            ("recovery", "恢复", "moon.zzz.fill", result.recovery),
            ("comprehensive", "综合", "sparkles", result.comprehensive)
        ])
    }

    static func weekly(_ sections: ClubWeeklyReportSections) -> [BojiReportChapterItem] {
        make([
            ("training", "训练", "dumbbell.fill", sections.training),
            ("nutrition", "营养", "fork.knife", sections.nutrition),
            ("recovery", "节奏", "moon.zzz.fill", sections.recovery),
            ("comprehensive", "综合", "sparkles", sections.comprehensive)
        ])
    }
}

// MARK: 节标题

/// 全页唯一的节标题：22pt 粗体 + 右侧一句灰字。
struct BojiReportSectionTitle: View {
    let title: String
    var trailing: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(BojiColor.textPrimary)
            Spacer(minLength: 8)
            if let trailing, !trailing.isEmpty {
                Text(trailing)
                    .font(.system(size: 13, weight: .medium).monospacedDigit())
                    .foregroundStyle(BojiColor.textTertiary)
            }
        }
        .padding(.top, 20)
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: 刊头小格（今日四格 / 本周四格）

struct BojiReportMetricTile: View {
    let symbol: String
    let label: String
    let value: String
    var unit: String = ""
    var progress: Double? = nil
    var tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(tint)
                Text(label)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(BojiColor.textSecondary)
                    .lineLimit(1)
            }
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value)
                    .font(BojiType.metric(19, .bold))
                    .foregroundStyle(value == "—" ? BojiColor.zeroValueInk : BojiColor.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if !unit.isEmpty {
                    Text(unit)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(BojiColor.textTertiary)
                        .lineLimit(1)
                }
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(tint.opacity(0.14))
                    if let progress {
                        Capsule().fill(tint).frame(width: geo.size.width * min(1, max(0.05, progress)))
                    }
                }
            }
            .frame(height: 3)
            .opacity(progress == nil ? 0 : 1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BojiColor.subtleSurface, in: RoundedRectangle(cornerRadius: BojiDS3.Radius.row, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// 刊头卡的底：实色卡 + 顶部一层很淡的话题色 + 右上角一枚超大的浅色日期 / 周号水印。
private struct BojiMastheadBackground: View {
    let tint: Color
    let watermark: String

    var body: some View {
        RoundedRectangle(cornerRadius: BojiDS3.Radius.cover, style: .continuous)
            .fill(BojiColor.cardSurface)
            .overlay(alignment: .top) {
                LinearGradient(colors: [tint.opacity(0.16), tint.opacity(0)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 200)
            }
            .overlay(alignment: .topTrailing) {
                Text(watermark)
                    .font(.system(size: 132, weight: .heavy, design: .rounded).monospacedDigit())
                    .tracking(-6)
                    .foregroundStyle(tint.opacity(0.09))
                    .offset(x: 14, y: -34)
                    .accessibilityHidden(true)
            }
            .clipShape(RoundedRectangle(cornerRadius: BojiDS3.Radius.cover, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: BojiDS3.Radius.cover, style: .continuous).strokeBorder(BojiColor.outline, lineWidth: 0.5))
    }
}

// MARK: 日报刊头

struct BojiReportMasthead: View {
    let result: AIResult
    let date: Date
    let log: DayLog
    let target: NutritionTarget
    let health: HealthDay?
    let createdAt: Date?
    let readingMinutes: Int
    var waterGoal: Int = 0
    var eatingSlot: EatingSlot218? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var swept = false

    private var feedback: TrainingFeedback { (result.training_feedback ?? .legacy).presentation }
    private var tone: Color {
        switch feedback.status {
        case "green": return BojiColor.emerald
        case "yellow": return BojiSemantic.warning
        case "red": return BojiSemantic.danger
        default: return BojiReportChapterItem.trainingTint
        }
    }
    private var score: Int? { result.score.map { max(0, min(100, $0)) } }
    private var doneSets: Int { log.exercises.flatMap(\.sets).filter(\.validCompletion).count }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 8) {
                Text("BOJI DAILY")
                    .font(.system(size: 11, weight: .heavy))
                    .tracking(2.2)
                    .foregroundStyle(BojiColor.textPrimary)
                Text(ClubDates.label(date, format: "M月d日 EEEE"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(BojiColor.textSecondary)
                Spacer(minLength: 4)
                Label(feedback.title, systemImage: feedback.symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(tone)
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .background(tone.opacity(0.12), in: Capsule())
                    .lineLimit(1)
            }

            HStack(alignment: .center, spacing: 18) {
                scoreDial
                VStack(alignment: .leading, spacing: 6) {
                    Text("今天一句话")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(tone)
                    Text(result.headline?.isEmpty == false ? result.headline! : "今日复盘")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .lineSpacing(2)
                        .lineLimit(3)
                        .minimumScaleFactor(0.8)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let summary = result.summary?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
                Text(summary)
                    .font(.system(size: 16))
                    .foregroundStyle(BojiColor.textSecondary)
                    .lineSpacing(6)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                BojiReportMetricTile(symbol: "dumbbell.fill", label: "训练",
                                     value: doneSets > 0 ? "\(doneSets)" : "—", unit: doneSets > 0 ? "组" : "休息",
                                     progress: nil, tint: BojiReportChapterItem.trainingTint)
                BojiReportMetricTile(symbol: "flame.fill", label: "摄入",
                                     value: log.calories > 0 ? "\(Int(log.calories.rounded()))" : "—", unit: "kcal",
                                     progress: target.targetCaloriesMid > 0 && log.calories > 0 ? log.calories / target.targetCaloriesMid : nil,
                                     tint: BojiColor.macroCarbs)
                BojiReportMetricTile(symbol: "circle.hexagongrid.fill", label: "蛋白",
                                     value: log.protein > 0 ? "\(Int(log.protein.rounded()))" : "—", unit: "g",
                                     progress: target.targetProteinGrams > 0 && log.protein > 0 ? log.protein / target.targetProteinGrams : nil,
                                     tint: BojiColor.macroProtein)
                if let sleep = health?.nightSleep?.value ?? health?.sleep?.value, sleep > 0 {
                    BojiReportMetricTile(symbol: "moon.fill", label: "睡眠", value: String(format: "%.1f", sleep), unit: "h",
                                         progress: min(1, sleep / 8), tint: BojiColor.aiViolet)
                } else {
                    let steps = health?.steps?.value
                    BojiReportMetricTile(symbol: "figure.walk", label: "步数",
                                         value: steps.map { $0 >= 10000 ? String(format: "%.1f万", $0 / 10000) : "\(Int($0))" } ?? "—",
                                         progress: steps.map { min(1, $0 / 8000) }, tint: BojiColor.emerald)
                }
            }

            if let expenditure = result.daily_expenditure, expenditure.total_kcal > 0 {
                expenditureLine(expenditure)
            }

            let waterTotal = log.diet218?.total ?? 0
            if waterTotal > 0 || eatingSlot != nil {
                dietHydrationLine(waterTotal: waterTotal)
            }

            HStack(spacing: 6) {
                Image(systemName: "book.closed")
                    .font(.system(size: 11, weight: .semibold))
                Text("约 \(readingMinutes) 分钟读完" + (createdAt.map { "  " + $0.formatted(date: .omitted, time: .shortened) + " 生成" } ?? ""))
                    .font(.system(size: 12).monospacedDigit())
            }
            .foregroundStyle(BojiColor.textTertiary)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BojiMastheadBackground(tint: tone, watermark: ClubDates.label(date, format: "dd")))
        .onAppear {
            guard !swept else { return }
            if reduceMotion { swept = true } else {
                withAnimation(.spring(response: 1.0, dampingFraction: 0.85).delay(0.15)) { swept = true }
            }
        }
    }

    private var scoreDial: some View {
        let value = Double(score ?? 0) / 100
        return ZStack {
            Circle().stroke(tone.opacity(0.14), lineWidth: 9)
            Circle()
                .trim(from: 0, to: swept ? value : 0)
                .stroke(AngularGradient(colors: [tone.opacity(0.55), tone], center: .center, startAngle: .degrees(0), endAngle: .degrees(360 * max(0.01, value))),
                        style: StrokeStyle(lineWidth: 9, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if let score {
                VStack(spacing: -2) {
                    Text("\(score)")
                        .font(.system(size: 34, weight: .heavy, design: .rounded).monospacedDigit())
                        .foregroundStyle(BojiColor.textPrimary)
                    Text("综合分")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(BojiColor.textTertiary)
                }
            } else {
                Image(systemName: feedback.symbol)
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(tone)
            }
        }
        .frame(width: 92, height: 92)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(score.map { "今日综合分 \($0)" } ?? feedback.title)
    }

    private func expenditureLine(_ expenditure: AIReportExpenditure) -> some View {
        let balance: Int? = expenditure.balance_kcal ?? (log.calories > 0 ? Int(log.calories.rounded()) - expenditure.total_kcal : nil)
        let info: (String, Color)? = balance.map { value in
            if value <= -50 { return ("缺口 \(-value)", BojiColor.emerald) }
            if value >= 50 { return ("盈余 +\(value)", BojiSemantic.warning) }
            return ("基本持平", BojiColor.textSecondary)
        }
        return HStack(spacing: 8) {
            Image(systemName: "bolt.heart.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(BojiSemantic.warning)
            Text("今日总消耗约 \(expenditure.total_kcal.formatted(.number.grouping(.automatic))) kcal")
                .font(.system(size: 13, weight: .medium).monospacedDigit())
                .foregroundStyle(BojiColor.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Spacer(minLength: 4)
            if let info {
                Text(info.0)
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(info.1)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func dietHydrationLine(waterTotal: Int) -> some View {
        let reached = waterGoal > 0 && waterTotal >= waterGoal
        return HStack(spacing: 10) {
            if waterTotal > 0 {
                HStack(spacing: 5) {
                    Image(systemName: "drop.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(reached ? BojiColor.emerald : BojiColor.water)
                    Text("饮水 \(waterTotal) ml" + (waterGoal > 0 ? " / \(waterGoal)" : ""))
                        .font(.system(size: 13, weight: .medium).monospacedDigit())
                        .foregroundStyle(BojiColor.textSecondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if let eatingSlot {
                HStack(spacing: 4) {
                    Image(systemName: "clock.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(BojiColor.macroProtein)
                    Text("\(eatingSlot.ratioTag ?? "计划") \(eatingSlot.label)")
                        .font(.system(size: 13, weight: .medium).monospacedDigit())
                        .foregroundStyle(BojiColor.textSecondary)
                        .lineLimit(1)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: 要点

/// 3–5 条要点：一行一条，先给标题，细节默认露两行，点一下展开。
struct BojiReportTakeaways: View {
    let items: [AIReportHighlight]
    @State private var opened: String?

    private func tone(_ item: AIReportHighlight) -> (String, Color) {
        switch item.tone {
        case "good": return ("做得好", BojiColor.emerald)
        case "warn": return ("要改进", BojiSemantic.warning)
        default: return ("留意", BojiReportChapterItem.trainingTint)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                let t = tone(item)
                let isOpen = opened == item.id
                Button {
                    BojiHaptics.tick()
                    withAnimation(.smooth(duration: 0.28)) { opened = isOpen ? nil : item.id }
                } label: {
                    HStack(alignment: .top, spacing: 14) {
                        ZStack {
                            Circle().fill(t.1.opacity(0.14))
                            Image(systemName: item.symbol)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(t.1)
                        }
                        .frame(width: 34, height: 34)
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 6) {
                                Text(t.0)
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(t.1)
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(BojiColor.textTertiary)
                                    .rotationEffect(.degrees(isOpen ? 180 : 0))
                            }
                            Text(item.title)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(BojiColor.textPrimary)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(item.detail)
                                .font(.system(size: 14))
                                .foregroundStyle(BojiColor.textSecondary)
                                .lineSpacing(4)
                                .multilineTextAlignment(.leading)
                                .lineLimit(isOpen ? nil : 2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.vertical, 14)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityHint(isOpen ? "轻点收起" : "轻点展开")
                if index < items.count - 1 {
                    Rectangle().fill(BojiColor.listDivider).frame(height: ListMetrics.hairline).padding(.leading, 48)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .bojiDS3Card()
    }
}

// MARK: 复盘：分节阅读

/// 一次只读一节。顶部话题标签（训练 / 饮食 / 恢复 / 综合），左右滑或点「下一节」翻页。
struct BojiReportChapterReader: View {
    let chapters: [BojiReportChapterItem]
    var emphasis: [String] = []
    var glossary: [AIReportTerm]? = nil
    var onSectionSwitch: (() -> Void)? = nil

    @State private var index = 0
    @State private var forward = true
    @Namespace private var tabSpace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let safe = min(index, max(0, chapters.count - 1))
        if chapters.indices.contains(safe) {
            let current = chapters[safe]
            let parts = BojiReportArticleText.split(current.text)
            VStack(alignment: .leading, spacing: 0) {
                tabs(selected: safe)

                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 8) {
                        Text(String(format: "%02d", safe + 1))
                            .font(.system(size: 13, weight: .heavy, design: .rounded).monospacedDigit())
                            .foregroundStyle(current.tint)
                        Rectangle().fill(current.tint.opacity(0.45)).frame(width: 18, height: 1.5)
                        Text(current.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(current.tint)
                    }
                    if !parts.headline.isEmpty {
                        Text(parts.headline)
                            .font(.system(size: 21, weight: .bold))
                            .foregroundStyle(BojiColor.textPrimary)
                            .lineSpacing(4)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    let bodyText = parts.body.isEmpty ? (parts.headline.isEmpty ? current.text : "") : parts.body
                    if !bodyText.isEmpty {
                        BojiReportRichText(text: bodyText, emphasis: emphasis,
                                           terms: BojiReportGlossary.terms(in: bodyText, server: glossary),
                                           accent: current.tint, leadSentence: false, longform: false)
                    }
                }
                .padding(.top, 20)
                .id(current.id)
                .transition(reduceMotion ? .opacity : .asymmetric(
                    insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                    removal: .opacity))

                footer(selected: safe)
                    .padding(.top, 20)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .bojiDS3Card()
            .clipped()
            .simultaneousGesture(
                DragGesture(minimumDistance: 24)
                    .onEnded { value in
                        let dx = value.translation.width
                        guard abs(dx) > 60, abs(dx) > abs(value.translation.height) * 1.6 else { return }
                        select(dx < 0 ? safe + 1 : safe - 1, scrollToTop: true)
                    }
            )
        }
    }

    private func select(_ next: Int, scrollToTop: Bool = false) {
        guard chapters.indices.contains(next), next != index else { return }
        BojiHaptics.selection()
        forward = next > index
        withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.38, dampingFraction: 0.86)) { index = next }
        if scrollToTop, let onSectionSwitch {
            DispatchQueue.main.async {
                onSectionSwitch()
            }
        }
    }

    private func tabs(selected: Int) -> some View {
        HStack(spacing: 4) {
            ForEach(Array(chapters.enumerated()), id: \.element.id) { i, chapter in
                let on = i == selected
                Button {
                    select(i)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: chapter.symbol).font(.system(size: 11, weight: .bold))
                        Text(chapter.title).font(.system(size: 14, weight: .semibold))
                    }
                    .foregroundStyle(on ? Color.white : BojiColor.textSecondary)
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity, minHeight: 34)
                    .background {
                        if on {
                            Capsule().fill(chapter.tint)
                                .matchedGeometryEffect(id: "report-tab", in: tabSpace)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Color.primary.opacity(0.05), in: Capsule())
    }

    private func footer(selected: Int) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 5) {
                ForEach(chapters.indices, id: \.self) { i in
                    Capsule()
                        .fill(i == selected ? chapters[selected].tint : Color.primary.opacity(0.14))
                        .frame(width: i == selected ? 16 : 6, height: 6)
                }
            }
            .animation(.snappy(duration: 0.25), value: selected)
            Spacer(minLength: 8)
            if chapters.indices.contains(selected + 1) {
                let next = chapters[selected + 1]
                Button {
                    select(selected + 1, scrollToTop: true)
                } label: {
                    HStack(spacing: 5) {
                        Text("下一节  " + next.title)
                        Image(systemName: "arrow.right").font(.system(size: 12, weight: .bold))
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .padding(.horizontal, 14)
                    .frame(height: 36)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                }
                .buttonStyle(.bojiTap)
            } else if chapters.count > 1 {
                Button {
                    select(0, scrollToTop: true)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.counterclockwise").font(.system(size: 12, weight: .bold))
                        Text("回到第一节")
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(BojiColor.textSecondary)
                    .padding(.horizontal, 14)
                    .frame(height: 36)
                }
                .buttonStyle(.bojiTap)
            }
        }
    }
}

// MARK: 明天 / 下周：编号步骤

struct BojiReportStepsCard: View {
    struct Step: Identifiable {
        let id: Int
        let when: String
        let title: String
        let detail: String
    }

    let steps: [Step]
    var referenceCount = 0

    static func daily(_ result: AIResult) -> [Step] {
        if let actions = result.actions, !actions.isEmpty {
            return actions.prefix(3).enumerated().map { Step(id: $0.offset, when: $0.element.when, title: $0.element.title, detail: $0.element.detail) }
        }
        return (result.tomorrow ?? []).prefix(3).enumerated().map { Step(id: $0.offset, when: "", title: $0.element, detail: "") }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(steps) { step in
                let last = step.id == (steps.last?.id ?? 0)
                HStack(alignment: .top, spacing: 14) {
                    VStack(spacing: 0) {
                        Text("\(step.id + 1)")
                            .font(.system(size: 13, weight: .heavy, design: .rounded))
                            .foregroundStyle(BojiColor.invertedInk)
                            .frame(width: 26, height: 26)
                            .background(BojiColor.textPrimary, in: Circle())
                        if !last {
                            Rectangle()
                                .fill(BojiColor.listDivider)
                                .frame(width: 1.5)
                                .frame(maxHeight: .infinity)
                                .padding(.vertical, 4)
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        if !step.when.isEmpty {
                            Text(step.when)
                                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(BojiColor.textSecondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(BojiColor.subtleSurface, in: Capsule())
                        }
                        (Text(step.title)
                            + Text(step.id < referenceCount ? BojiReportArticleText.superscript(step.id + 1) : "")
                                .foregroundColor(BojiColor.textTertiary))
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        if !step.detail.isEmpty {
                            Text(step.detail)
                                .font(.system(size: 14))
                                .foregroundStyle(BojiColor.textSecondary)
                                .lineSpacing(4)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.top, step.when.isEmpty ? 3 : 0)
                    .padding(.bottom, last ? 0 : 22)
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .bojiDS3Card()
    }
}

// MARK: 参考（默认收起）

struct BojiReportEndnotes: View {
    let references: [AIReportReference]
    @State private var expanded = false
    @State private var opened: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                BojiHaptics.tick()
                withAnimation(.smooth(duration: 0.3)) { expanded.toggle() }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "books.vertical.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(BojiColor.textSecondary)
                    Text("研究依据")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                    Text("\(references.count) 篇")
                        .font(.system(size: 13).monospacedDigit())
                        .foregroundStyle(BojiColor.textTertiary)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(BojiColor.textTertiary)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                }
                .padding(16)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(references.enumerated()), id: \.element.id) { index, ref in
                        Rectangle().fill(BojiColor.listDivider).frame(height: ListMetrics.hairline)
                        Button {
                            BojiHaptics.tick()
                            withAnimation(.smooth(duration: 0.25)) { opened = opened == ref.id ? nil : ref.id }
                        } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text(BojiReportArticleText.superscript(index + 1))
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(BojiColor.textTertiary)
                                    .frame(width: 16, alignment: .leading)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(ref.finding)
                                        .font(.system(size: 14))
                                        .foregroundStyle(BojiColor.textPrimary)
                                        .multilineTextAlignment(.leading)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Text(ref.title + "  " + ref.source)
                                        .font(.system(size: 12))
                                        .foregroundStyle(BojiColor.textTertiary)
                                        .lineLimit(opened == ref.id ? nil : 1)
                                    if opened == ref.id, let why = ref.why, !why.isEmpty {
                                        Text("和你的关系：" + why)
                                            .font(.system(size: 13))
                                            .foregroundStyle(BojiColor.textSecondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                            .transition(.opacity)
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 12)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    Text("文献结论为通俗转述，只作训练与饮食参考，不替代医生或营养师的个别建议。")
                        .font(.system(size: 11))
                        .foregroundStyle(BojiColor.textTertiary)
                        .padding(.vertical, 12)
                }
                .padding(.horizontal, 16)
                .transition(.opacity)
            }
        }
        .bojiDS3Card()
    }
}

// MARK: 阅读进度

struct BojiReadingProgressKey: PreferenceKey {
    static var defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) { value = nextValue() }
}

extension View {
    /// 挂在 ScrollView 的内容上：把内容在 `space` 坐标系里的位置报出来。
    func bojiReadingProgressSource(space: String) -> some View {
        background(GeometryReader { geo in
            Color.clear.preference(key: BojiReadingProgressKey.self, value: geo.frame(in: .named(space)))
        })
    }
}

/// 阅读进度。页面用 @State 持有（不订阅变化），只有进度线订阅：滚动时不会让整页重算。
final class BojiReadingProgressModel: ObservableObject {
    @Published var value: CGFloat = 0
    var viewport: CGFloat = 1

    func update(contentFrame frame: CGRect) {
        let scrollable = max(1, frame.height - viewport)
        let next = min(1, max(0, -frame.minY / scrollable))
        if abs(next - value) > 0.004 { value = next }
    }
}

/// 顶部细进度线（2pt）。
struct BojiReadingProgressBar: View {
    @ObservedObject var model: BojiReadingProgressModel

    private var progress: CGFloat { model.value }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle().fill(Color.primary.opacity(0.06))
                Rectangle().fill(BojiColor.textPrimary).frame(width: geo.size.width * min(1, max(0, progress)))
            }
        }
        .frame(height: 2)
        .animation(.linear(duration: 0.08), value: progress)
        .accessibilityElement()
        .accessibilityLabel("阅读进度 \(Int((min(1, max(0, progress)) * 100).rounded()))%")
    }
}

// MARK: 周报刊头

/// 一周 7 根柱：柱高 = 当天完成组数，柱下小点 = 当天饮食记全。
struct BojiReportWeekHeat: View {
    let days: [Date]
    @EnvironmentObject private var store: AppStore

    var body: some View {
        let logs = days.map { store.log(for: $0) }
        let sets = logs.map { $0.confirmedCompletedSets }
        let peak = max(1, sets.max() ?? 1)
        HStack(alignment: .bottom, spacing: 8) {
            ForEach(Array(days.enumerated()), id: \.offset) { index, day in
                let value = sets[index]
                VStack(spacing: 6) {
                    Text(value > 0 ? "\(value)" : "")
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundStyle(BojiColor.textSecondary)
                        .frame(height: 12)
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.primary.opacity(0.05))
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(value > 0 ? BojiReportChapterItem.trainingTint.opacity(0.35 + 0.65 * Double(value) / Double(peak)) : Color.clear)
                            .frame(height: value > 0 ? max(8, 56 * CGFloat(value) / CGFloat(peak)) : 0)
                    }
                    .frame(height: 56)
                    Circle()
                        .fill(logs[index].mealsComplete ? BojiColor.macroCarbs : Color.primary.opacity(0.1))
                        .frame(width: 5, height: 5)
                    Text(ClubDates.label(day, format: "EEE").replacingOccurrences(of: "周", with: ""))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(BojiColor.textTertiary)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("本周练了 \(sets.filter { $0 > 0 }.count) 天，共 \(sets.reduce(0, +)) 组，饮食记全 \(logs.filter(\.mealsComplete).count) 天")
    }
}

struct BojiWeeklyMasthead: View {
    let headline: String
    let summary: String?
    let start: Date
    let end: Date
    let created: Date?
    let readingMinutes: Int
    @EnvironmentObject private var store: AppStore

    private var days: [Date] { WeeklyReportWindow.days(in: start, end: end) }

    var body: some View {
        let target = store.reportNutritionTarget(on: end)?.targetCaloriesMid ?? NutritionTarget.estimate(store.state.profile).targetCaloriesMid
        let metrics = BojiWeeklyBento.metrics(dayKeys: days.map(ClubDates.key), days: store.state.days, calorieTarget: target)
        let weekNumber = ClubDates.calendar.component(.weekOfYear, from: end)
        let weight: String = {
            guard let delta = metrics.weightDeltaKG else { return "—" }
            return (delta > 0 ? "+" : "") + delta.formatted(.number.precision(.fractionLength(1)))
        }()
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 8) {
                Text("BOJI WEEKLY")
                    .font(.system(size: 11, weight: .heavy))
                    .tracking(2.2)
                    .foregroundStyle(BojiColor.textPrimary)
                Text(ClubDates.label(start, format: "M月d日") + "–" + ClubDates.label(end, format: "M月d日"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(BojiColor.textSecondary)
                Spacer(minLength: 0)
            }
            Text(headline)
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(BojiColor.textPrimary)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
            if let summary, !summary.isEmpty {
                HStack(alignment: .top, spacing: 12) {
                    Capsule().fill(BojiColor.textPrimary).frame(width: 3)
                    Text(summary)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(BojiColor.textSecondary)
                        .lineSpacing(6)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            BojiReportWeekHeat(days: days)
            HStack(spacing: 8) {
                BojiReportMetricTile(symbol: "calendar", label: "训练", value: "\(metrics.trainingDays)", unit: "天",
                                     progress: Double(metrics.trainingDays) / Double(max(1, store.state.profile.daysPerWeek)),
                                     tint: BojiReportChapterItem.trainingTint)
                BojiReportMetricTile(symbol: "square.stack.3d.up.fill", label: "总组数", value: "\(metrics.totalSets)", unit: "组",
                                     progress: nil, tint: BojiReportChapterItem.trainingTint)
                BojiReportMetricTile(symbol: "scalemass.fill", label: "体重", value: weight, unit: weight == "—" ? "" : "kg",
                                     progress: nil, tint: BojiColor.aiViolet)
                BojiReportMetricTile(symbol: "fork.knife", label: "饮食达标", value: metrics.dietHitRate > 0 ? "\(Int((metrics.dietHitRate * 100).rounded()))" : "—",
                                     unit: metrics.dietHitRate > 0 ? "%" : "", progress: metrics.dietHitRate > 0 ? metrics.dietHitRate : nil,
                                     tint: BojiColor.macroCarbs)
            }
            let dietSchedule218 = DietSchedule218(store.state.days)
            let weekWaterTotals = days.map { store.log(for: $0).diet218?.total ?? 0 }.filter { $0 > 0 }
            let weekWaterMet = days.filter { day in
                let total = store.log(for: day).diet218?.total ?? 0
                let goal = dietSchedule218.plan(day).goal
                return goal > 0 && total >= goal
            }.count
            if !weekWaterTotals.isEmpty {
                let avgWater = weekWaterTotals.reduce(0, +) / weekWaterTotals.count
                HStack(spacing: 8) {
                    Image(systemName: "drop.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(BojiColor.water)
                    Text("本周饮水已记 \(weekWaterTotals.count) 天，日均 \(avgWater) ml")
                        .font(.system(size: 13, weight: .medium).monospacedDigit())
                        .foregroundStyle(BojiColor.textSecondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if weekWaterMet > 0 {
                        Text("达标 \(weekWaterMet) 天")
                            .font(.system(size: 11, weight: .semibold).monospacedDigit())
                            .foregroundStyle(BojiColor.emerald)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            HStack(spacing: 6) {
                Image(systemName: "book.closed")
                    .font(.system(size: 11, weight: .semibold))
                Text("约 \(readingMinutes) 分钟读完" + (created.map { "  " + $0.formatted(date: .abbreviated, time: .shortened) + " 生成" } ?? ""))
                    .font(.system(size: 12).monospacedDigit())
            }
            .foregroundStyle(BojiColor.textTertiary)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BojiMastheadBackground(tint: BojiReportChapterItem.trainingTint, watermark: "W\(weekNumber)"))
    }
}

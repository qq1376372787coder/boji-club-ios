import SwiftUI

// MARK: - BUILD178c 日报查看页 v4
// 读法：结论（封面）→ 关键发现 → 深度复盘（训练 / 营养 / 恢复）→ 明日行动 → 今日数据明细。
// 正文排版：每段先一句加粗结论，其余分段；关键短语加粗着色，数字加粗；专业词带「?」，点开看通俗解释。

// MARK: 专业词词典（服务端 glossary 优先；旧报告或模型漏给时用本地释义）

enum BojiReportGlossary {
    static let local: [String: String] = [
        "训练容量": "这次练的总工作量：每组重量 × 次数加起来。容量稳步上涨，肌肉才有理由继续长。",
        "渐进超负荷": "每隔一段时间让训练难一点点（多 1 次、加 2.5 公斤），身体才会持续进步。",
        "估算1RM": "按你某组的重量和次数推算出「只做 1 次能举起的最大重量」，用来比较力量有没有涨。",
        "估算 1RM": "按你某组的重量和次数推算出「只做 1 次能举起的最大重量」，用来比较力量有没有涨。",
        "1RM": "只能完整做 1 次的最大重量，衡量绝对力量的标尺。",
        "RIR": "做完这组还能再做几次。RIR 2 = 还剩 2 次力气，增肌常用 1–3。",
        "RPE": "主观用力程度，1–10 分。8 分大约是「还能再做 2 次」。",
        "力竭": "这一组做到一次都推不起来为止。偶尔用效果好，次次力竭恢复不过来。",
        "递减组": "做到力竭后立刻降重量接着做，用很短时间堆训练量。",
        "复合动作": "一次调动多个关节和大肌群的动作，如深蹲、卧推、硬拉，是力量的主体。",
        "孤立动作": "只练一个关节的动作，如弯举、侧平举，用来补短板。",
        "离心": "肌肉被拉长时的下放阶段。放慢离心能明显增加刺激。",
        "热量缺口": "吃进去的热量比消耗的少。减脂靠它，但缺口过大会掉肌肉。",
        "热量盈余": "吃进去的比消耗的多。增肌需要小幅盈余，太多会长脂肪。",
        "TDEE": "一天总消耗：基础代谢 + 日常活动 + 运动 + 消化食物所用的热量。",
        "基础代谢": "躺着不动一天也要消耗的热量，占总消耗的六到七成。",
        "BMR": "基础代谢：躺着不动一天也要消耗的热量。",
        "NEAT": "运动以外的日常活动消耗：走路、站立、做家务。每天能差出几百千卡。",
        "HRV": "心率变异性，心跳间隔的细微波动。比平时高通常说明恢复得好，明显偏低说明累了。",
        "心率变异性": "心跳间隔的细微波动。比平时高通常说明恢复得好，明显偏低说明累了。",
        "静息心率": "安静时每分钟心跳数。比平时高 5 次以上，常见于没睡好、太累或快生病。",
        "超量恢复": "训练后身体会恢复到比原来更强一点，这个窗口期再练效果最好。",
        "肌肉蛋白合成": "身体用蛋白质修复、长出新肌肉的过程。训练加足量蛋白会让它更活跃。",
        "糖原": "存在肌肉和肝脏里的碳水「电池」，高强度训练主要靠它供能。",
        "碳水循环": "训练日多吃碳水、休息日少吃，让能量跟着训练量走。",
        "主动恢复": "低强度活动（散步、拉伸、轻松骑车），促进血液循环，比完全躺着恢复更快。",
        "训练频率": "同一个部位一周练几次。大多数人每个部位一周 2 次效果最好。",
        "组间休息": "两组之间歇多久。力量主项 2–3 分钟，孤立动作 60–90 秒。"
    ]

    /// 本段正文里出现、需要标「?」的词：服务端给的优先，再补本地词典里出现的（最多 6 个）。
    static func terms(in text: String, server: [AIReportTerm]?) -> [AIReportTerm] {
        var result: [AIReportTerm] = []
        for item in server ?? [] where text.contains(item.term) && !result.contains(where: { $0.term == item.term }) {
            result.append(item)
        }
        for key in local.keys.sorted(by: { $0.count > $1.count }) where text.contains(key) {
            guard result.count < 6 else { break }
            // 已有更长的词覆盖了它（如「估算1RM」已包含「1RM」）就跳过。
            if result.contains(where: { $0.term.contains(key) || key.contains($0.term) }) { continue }
            result.append(AIReportTerm(term: key, plain: local[key] ?? ""))
        }
        return result
    }
}

// MARK: 富文本正文

struct BojiReportRichText: View {
    let text: String
    var emphasis: [String] = []
    var terms: [AIReportTerm] = []
    var accent: Color
    var leadSentence = true
    /// BUILD183 #20：深度复盘这类长段落——左侧 2pt 主题色细线、段落可以折叠（只露第一句 + 「展开」）。
    var longform = false
    @State private var openedTerm: OpenedTerm?
    @State private var expanded = false

    /// v18.3：显式初始化器——有 private @State 时合成的成员初始化器是 private，别的文件（文章排版、周报）调不到。
    init(text: String, emphasis: [String] = [], terms: [AIReportTerm] = [], accent: Color,
         leadSentence: Bool = true, longform: Bool = false) {
        self.text = text
        self.emphasis = emphasis
        self.terms = terms
        self.accent = accent
        self.leadSentence = leadSentence
        self.longform = longform
    }

    /// 哪一段里点开了哪个词（气泡挂在那一段上）。
    private struct OpenedTerm: Identifiable, Equatable {
        let paragraph: Int
        let term: AIReportTerm
        var id: String { "\(paragraph)-\(term.term)" }
        static func == (a: OpenedTerm, b: OpenedTerm) -> Bool { a.id == b.id }
    }

    private static let numberPattern = try? NSRegularExpression(
        pattern: #"[+\-−]?\d+(?:[.,]\d+)?\s*(?:kg|公斤|千克|克|g|kcal|千卡|大卡|次|组|分钟|小时|步|%|bpm|ms|公里|km|毫升|ml)"#)

    // BUILD183 #20：按「阅读」来排。正文 17pt、行距 12（约 1.75 倍行高）、字距 +0.2、段距 22；
    // 第一句（结论）20pt New York Medium 单独成段，下面留 28pt；数字 Medium 等宽（不再每个都加粗）；
    // 重点短语改荧光笔底色（主题色 18%，一段最多 2 处）；术语 1pt 实线下划线、不加「?」，点一下弹小气泡；
    // 每段下面一行小字「术语 · 1RM　RPE」，点开同一个气泡。
    var body: some View {
        let paragraphs = Self.paragraphs(text)
        let shown = longform && !expanded && paragraphs.count > 1 ? Array(paragraphs.prefix(1)) : paragraphs
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(shown.enumerated()), id: \.offset) { index, paragraph in
                let isLead = leadSentence && index == 0
                let paragraphTerms = terms.enumerated().filter { paragraph.contains($0.element.term) }
                VStack(alignment: .leading, spacing: 8) {
                    Text(attributed(paragraph, isLead: isLead, paragraphIndex: index))
                        .font(isLead ? .system(size: 22, weight: .semibold) : .system(size: 17))
                        .tracking(isLead ? 0 : 0.2)
                        .foregroundStyle(BojiColor.textPrimary.opacity(isLead ? 1 : 0.88))
                        .lineSpacing(isLead ? 5 : 9)
                        .tint(BojiColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .popover(item: Binding(
                            get: { openedTerm?.paragraph == index ? openedTerm : nil },
                            set: { if $0 == nil { openedTerm = nil } }
                        ), arrowEdge: .bottom) { opened in
                            BojiTermPopover(term: opened.term)
                                .bojiAdaptation(popover: true)
                        }
                    if !paragraphTerms.isEmpty {
                        HStack(spacing: 10) {
                            Text("术语")
                                .foregroundStyle(BojiColor.textTertiary)
                            ForEach(paragraphTerms, id: \.element.term) { pair in
                                Button {
                                    BojiHaptics.tick()
                                    openedTerm = OpenedTerm(paragraph: index, term: pair.element)
                                } label: {
                                    Text(pair.element.term)
                                        .foregroundStyle(BojiColor.textSecondary)
                                        .underline(true, color: BojiColor.textTertiary.opacity(0.4))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("术语 \(pair.element.term)")
                                .accessibilityHint(pair.element.plain)
                            }
                        }
                        .font(.system(size: 13))
                    }
                }
                .padding(.leading, longform ? 14 : 0)
                .overlay(alignment: .leading) {
                    if longform {
                        Rectangle().fill(accent.opacity(0.7)).frame(width: 2)
                    }
                }
                .padding(.bottom, index == shown.count - 1 ? 0 : (isLead ? 28 : 22))
            }
            if longform && paragraphs.count > 1 {
                Button {
                    BojiHaptics.tick()
                    withAnimation(.smooth(duration: 0.3)) { expanded.toggle() }
                } label: {
                    HStack(spacing: 3) {
                        Text(expanded ? "收起" : "展开")
                        Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.system(size: 11, weight: .bold))
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(BojiColor.textSecondary)
                    .padding(.top, 14)
                }
                .buttonStyle(.bojiTap)
            }
        }
        .frame(maxWidth: 600, alignment: .leading)
        .environment(\.openURL, OpenURLAction { url in
            guard url.scheme == "bojiterm",
                  let parts = Optional(url.pathComponents.filter { $0 != "/" }), parts.count == 2,
                  let paragraph = Int(parts[0]), let index = Int(parts[1]), terms.indices.contains(index) else { return .systemAction }
            BojiHaptics.tick()
            openedTerm = OpenedTerm(paragraph: paragraph, term: terms[index])
            return .handled
        })
    }

    /// 第一句单独成段作结论，其余每两句一段，避免一大片字。
    static func paragraphs(_ raw: String) -> [String] {
        let cleaned = raw.replacingOccurrences(of: "**", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        var sentences: [String] = []
        var current = ""
        for character in cleaned {
            if character == "\n" {
                if !current.trimmingCharacters(in: .whitespaces).isEmpty { sentences.append(current) }
                current = ""; continue
            }
            current.append(character)
            if "。！？；".contains(character) { sentences.append(current); current = "" }
        }
        if !current.trimmingCharacters(in: .whitespaces).isEmpty { sentences.append(current) }
        sentences = sentences.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard let first = sentences.first else { return [] }
        var result = [first]
        var index = 1
        while index < sentences.count {
            let pair = sentences[index..<min(index + 2, sentences.count)].joined()
            result.append(pair); index += 2
        }
        return result
    }

    private func attributed(_ paragraph: String, isLead: Bool, paragraphIndex: Int) -> AttributedString {
        var value = AttributedString(paragraph)
        let size: CGFloat = isLead ? 22 : 17
        // 1. 数字 + 单位：Medium + 等宽。
        if let regex = Self.numberPattern {
            let ns = paragraph as NSString
            for match in regex.matches(in: paragraph, range: NSRange(location: 0, length: ns.length)) {
                guard let range = Range(match.range, in: paragraph), let target = attributedRange(value, paragraph, range) else { continue }
                value[target].font = isLead
                    ? Font.system(size: size, weight: .semibold).monospacedDigit()
                    : Font.system(size: size, weight: .medium).monospacedDigit()
            }
        }
        // 2. 服务端指定的关键短语：文字颜色不变，加一道荧光笔底色；一段最多 2 处。
        var highlighted = 0
        for phrase in emphasis where phrase.count >= 2 && highlighted < 2 {
            if let found = paragraph.range(of: phrase), let target = attributedRange(value, paragraph, found) {
                value[target].backgroundColor = accent.opacity(0.18)
                highlighted += 1
            }
        }
        // 3. 术语：1pt 实线下划线（textTertiary 40%），点一下弹气泡；不再插「?」。
        for (index, term) in terms.enumerated() {
            guard let found = paragraph.range(of: term.term),
                  let url = URL(string: "bojiterm://t/\(paragraphIndex)/\(index)"),
                  let target = attributedRange(value, paragraph, found) else { continue }
            value[target].link = url
            value[target].underlineStyle = Text.LineStyle(pattern: .solid, color: BojiColor.textTertiary.opacity(0.4))
            value[target].foregroundColor = BojiColor.textPrimary.opacity(isLead ? 1 : 0.88)
        }
        return value
    }

    private func attributedRange(_ value: AttributedString, _ source: String, _ range: Range<String.Index>) -> Range<AttributedString.Index>? {
        let lower = source.distance(from: source.startIndex, to: range.lowerBound)
        let length = source.distance(from: range.lowerBound, to: range.upperBound)
        guard lower >= 0, length > 0, lower + length <= value.characters.count else { return nil }
        let start = value.index(value.startIndex, offsetByCharacters: lower)
        let end = value.index(start, offsetByCharacters: length)
        return start..<end
    }
}

/// BUILD183 #20：术语小气泡（popover，iPhone 上也是气泡而不是 sheet），旁白会读出解释。
struct BojiTermPopover: View {
    let term: AIReportTerm

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(term.term)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(BojiColor.textPrimary)
            Text(term.plain)
                .font(.system(size: 15))
                .foregroundStyle(BojiColor.textSecondary)
                .lineSpacing(5)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(idealWidth: 280, maxWidth: 300, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct BojiTermExplainSheet: View {
    let term: AIReportTerm
    let accent: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Text("?")
                    .font(.system(size: 15, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(accent, in: Circle())
                Text(term.term)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(BojiColor.textPrimary)
            }
            Text(term.plain)
                .font(.system(size: 17))
                .foregroundStyle(BojiColor.textSecondary)
                .lineSpacing(5)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: 封面

struct BojiReportCover: View {
    let result: AIResult
    let date: Date
    let log: DayLog
    let target: NutritionTarget
    let health: HealthDay?
    let createdAt: Date?
    @Environment(\.bojiTheme) private var theme

    private var feedback: TrainingFeedback { (result.training_feedback ?? .legacy).presentation }
    private var tone: Color {
        switch feedback.status {
        case "green": return BojiColor.emerald
        case "yellow": return Color.orange
        case "red": return Color.red
        default: return theme.accent
        }
    }
    private var score: Int? { result.score.map { max(0, min(100, $0)) } }
    private var doneSets: Int { log.exercises.flatMap(\.sets).filter(\.validCompletion).count }
    private var volume: Double { log.volume }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline) {
                Text(ClubDates.label(date, format: "M月d日 EEEE"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(BojiColor.textSecondary)
                Spacer()
                Label(feedback.title, systemImage: feedback.symbol)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(tone)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(tone.opacity(0.12), in: Capsule())
            }
            HStack(alignment: .bottom, spacing: 16) {
                if let score {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(alignment: .firstTextBaseline, spacing: 2) {
                            Text("\(score)")
                                .font(.system(size: 64, weight: .heavy, design: .rounded).monospacedDigit())
                                .foregroundStyle(tone)
                                .contentTransition(.numericText())
                            Text("/100")
                                .font(.system(size: 15, weight: .semibold, design: .rounded))
                                .foregroundStyle(BojiColor.textTertiary)
                        }
                        Text("今日综合分")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(BojiColor.textTertiary)
                    }
                    .accessibilityElement(children: .combine)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(result.headline?.isEmpty == false ? result.headline! : "今日复盘")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.bottom, 6)
            }
            if let summary = result.summary, !summary.isEmpty {
                Text(summary)
                    .font(.system(size: 17))
                    .foregroundStyle(BojiColor.textSecondary)
                    .lineSpacing(5)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Rectangle().fill(BojiColor.outline).frame(height: 1)
            HStack(alignment: .top, spacing: 0) {
                metric("训练", doneSets > 0 ? "\(doneSets)" : "—", doneSets > 0 ? "组" : "休息",
                       detail: volume > 0 ? volume.formatted(.number.precision(.fractionLength(0))) + " kg 容量" : nil, progress: nil, tint: theme.accent)
                divider
                metric("摄入", log.calories > 0 ? "\(Int(log.calories.rounded()))" : "—", "kcal",
                       detail: target.targetCaloriesMid > 0 ? "目标 \(Int(target.targetCaloriesMid.rounded()))" : nil,
                       progress: target.targetCaloriesMid > 0 && log.calories > 0 ? log.calories / target.targetCaloriesMid : nil, tint: DataPalette134.carbs)
                divider
                metric("蛋白", log.protein > 0 ? "\(Int(log.protein.rounded()))" : "—", "g",
                       detail: target.targetProteinGrams > 0 ? "目标 \(Int(target.targetProteinGrams.rounded()))" : nil,
                       progress: target.targetProteinGrams > 0 && log.protein > 0 ? log.protein / target.targetProteinGrams : nil, tint: DataPalette134.protein)
                divider
                if let sleep = health?.nightSleep?.value ?? health?.sleep?.value, sleep > 0 {
                    metric("睡眠", String(format: "%.1f", sleep), "h", detail: (health?.steps?.value).map { "\(Int($0)) 步" }, progress: nil, tint: BojiColor.aiViolet)
                } else {
                    metric("步数", (health?.steps?.value).map { $0 >= 10000 ? String(format: "%.1f万", $0 / 10000) : "\(Int($0))" } ?? "—", "",
                           detail: nil, progress: nil, tint: BojiColor.emerald)
                }
            }
            if let expenditure = result.daily_expenditure, expenditure.total_kcal > 0 {
                expenditureStrip(expenditure)
            }
            if let createdAt {
                Text("\(createdAt.formatted(date: .omitted, time: .shortened)) 生成，依据当天训练、饮食与健康记录")
                    .font(.system(size: 11))
                    .foregroundStyle(BojiColor.textTertiary)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .fill(BojiColor.cardSurface)
                .overlay(alignment: .topTrailing) {
                    // 一笔克制的品牌色光晕，不再满屏渐变。
                    Circle().fill(tone.opacity(0.12)).frame(width: 260, height: 260).blur(radius: 40).offset(x: 90, y: -120)
                }
                .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        }
        .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).strokeBorder(BojiColor.outline, lineWidth: 0.5))
    }

    private var divider: some View {
        Rectangle().fill(BojiColor.outline).frame(width: 1, height: 44).padding(.horizontal, 8)
    }

    @ViewBuilder
    private func expenditureStrip(_ expenditure: AIReportExpenditure) -> some View {
        let balance: Int? = expenditure.balance_kcal ?? (log.calories > 0 ? Int(log.calories.rounded()) - expenditure.total_kcal : nil)
        let balanceInfo: (text: String, tint: Color)? = balance.map { value in
            if value <= -50 { return ("预估缺口 \(-value) kcal", BojiColor.emerald) }
            if value >= 50 { return ("预估盈余 +\(value) kcal", Color.orange) }
            return ("收支基本持平", BojiColor.textSecondary)
        }
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "flame.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.orange)
                Text("今日总消耗预估")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                Text("AI 估算")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(BojiColor.textSecondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(BojiColor.cardSurface, in: Capsule())
                Spacer(minLength: 4)
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(expenditure.total_kcal.formatted(.number.grouping(.automatic)))
                        .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(BojiColor.textPrimary)
                    Text("kcal")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(BojiColor.textTertiary)
                }
            }
            if expenditure.base_kcal != nil || expenditure.activity_kcal != nil || balanceInfo != nil {
                HStack(alignment: .center, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 10) {
                            if let base = expenditure.base_kcal {
                                Text("基础代谢 ~\(base)")
                                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                                    .foregroundStyle(BojiColor.textSecondary)
                            }
                            if let activity = expenditure.activity_kcal {
                                Text("活动训练 ~\(activity)")
                                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                                    .foregroundStyle(BojiColor.textSecondary)
                            }
                        }
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    }
                    Spacer(minLength: 4)
                    if let info = balanceInfo {
                        Text(info.text)
                            .font(.system(size: 11, weight: .semibold).monospacedDigit())
                            .foregroundStyle(info.tint)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(info.tint.opacity(0.12), in: Capsule())
                    }
                }
            }
            if let basis = expenditure.basis, !basis.isEmpty {
                Text(basis)
                    .font(.system(size: 11))
                    .foregroundStyle(BojiColor.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BojiColor.subtleSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func metric(_ title: String, _ value: String, _ unit: String, detail: String?, progress: Double?, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(BojiColor.textTertiary)
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text(value)
                    .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(value == "—" ? BojiColor.zeroValueInk : BojiColor.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.6)
                Text(unit).font(.system(size: 11, weight: .medium)).foregroundStyle(BojiColor.textTertiary)
            }
            if let progress {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(tint.opacity(0.15))
                        Capsule().fill(tint).frame(width: geo.size.width * min(1, max(0.04, progress)))
                    }
                }
                .frame(height: 3)
            }
            if let detail {
                Text(detail).font(.system(size: 11)).foregroundStyle(BojiColor.textTertiary).lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: 区块标题

struct BojiReportChapter: View {
    /// BUILD185 #4 #14：不再显示英文眉题（参数保留，调用处不用改）。
    var eyebrow: String = ""
    let title: String
    var subtitle: String? = nil
    var body: some View {
        // BUILD185 #14：原来每章上方 40pt 留白 + 一条发丝线 + 英文眉题 + 中文标题，章节之间空得像断了，
        // 发丝线和卡片边框叠在一起显得碎。现在只留中文标题（20pt 半粗）+ 可选的一行说明，上方 28pt。
        // v18.3：章节 = 一根粗一点的墨色短线 + 28pt 粗标题（像杂志的栏目头），和节内 22pt 的结论标题拉开层级。
        VStack(alignment: .leading, spacing: 10) {
            Capsule()
                .fill(BojiColor.textPrimary)
                .frame(width: 28, height: 3)
            Text(title)
                .font(.system(size: 28, weight: .bold))
                .foregroundStyle(BojiColor.textPrimary)
            if let subtitle {
                Text(subtitle).font(.system(size: 13)).foregroundStyle(BojiColor.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 36)
        .padding(.bottom, 4)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: 关键发现

struct BojiReportKeyFindings: View {
    let items: [AIReportHighlight]
    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                let tint: Color = item.tone == "good" ? BojiColor.emerald : item.tone == "warn" ? Color.orange : DataPalette134.blue
                HStack(alignment: .top, spacing: 14) {
                    Image(systemName: item.symbol)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(tint)
                        .frame(width: 32, height: 32)
                        .background(tint.opacity(0.12), in: Circle())
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(item.title).font(.system(size: 15, weight: .bold)).foregroundStyle(BojiColor.textPrimary)
                            if item.tone == "good" { tag("做得好", tint) } else if item.tone == "warn" { tag("要改进", tint) }
                        }
                        Text(item.detail).font(.system(size: 15)).foregroundStyle(BojiColor.textSecondary)
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 12)
                if index < items.count - 1 { Rectangle().fill(BojiColor.outline).frame(height: 1).padding(.leading, 46) }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 4)
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
    private func tag(_ text: String, _ tint: Color) -> some View {
        Text(text).font(.system(size: 11, weight: .bold)).foregroundStyle(tint)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(tint.opacity(0.12), in: Capsule())
    }
}

// MARK: 深度复盘（原「教练解读」）

struct BojiReportDeepReview: View {
    let result: AIResult
    @Environment(\.bojiTheme) private var theme
    var body: some View {
        VStack(spacing: 12) {
            block("训练表现", "dumbbell.fill", DataPalette134.blue, result.training)
            block("营养分析", "fork.knife", DataPalette134.carbs, result.nutrition)
            block("恢复与明日强度", "waveform.path.ecg", BojiColor.aiViolet, result.recovery)
            block("综合分析", "sparkles.rectangle.stack", BojiColor.textPrimary, result.comprehensive, subtitle: "联动今日、昨日、明日计划、近期趋势")
            if hasTerms {
                Label("带下划线的词可以点开，看通俗解释", systemImage: "text.magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(BojiColor.textTertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
            }
        }
    }

    private var hasTerms: Bool {
        [result.training, result.nutrition, result.recovery, result.comprehensive].compactMap { $0 }
            .contains { !BojiReportGlossary.terms(in: $0, server: result.glossary).isEmpty }
    }

    @ViewBuilder private func block(_ title: String, _ symbol: String, _ tint: Color, _ text: String?, subtitle: String? = nil) -> some View {
        if let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: symbol)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(tint)
                        .frame(width: 26, height: 26)
                        .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title)
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(tint)
                        if let subtitle {
                            Text(subtitle)
                                .font(.caption2)
                                .foregroundStyle(BojiColor.textTertiary)
                        }
                    }
                    Spacer()
                }
                BojiReportRichText(text: text, emphasis: result.emphasis ?? [],
                                   terms: BojiReportGlossary.terms(in: text, server: result.glossary),
                                   accent: tint, longform: false)
            }
            .bojiReportCard()
        }
    }
}

// MARK: 明日行动（只是安排，不放按钮）

struct BojiReportTomorrowPlan: View {
    let result: AIResult
    private var items: [AIReportAction] {
        if let actions = result.actions, !actions.isEmpty { return Array(actions.prefix(3)) }
        return (result.tomorrow ?? []).prefix(3).enumerated().map { AIReportAction(when: "第 \($0.offset + 1) 件", title: $0.element, detail: "") }
    }
    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    HStack(alignment: .top, spacing: 14) {
                        VStack(spacing: 0) {
                            Text("\(index + 1)")
                                .font(.system(size: 13, weight: .heavy, design: .rounded))
                                .foregroundStyle(BojiColor.invertedInk)
                                .frame(width: 26, height: 26)
                                .background(BojiColor.textPrimary, in: Circle())
                            if index < items.count - 1 {
                                Rectangle().fill(BojiColor.outline).frame(width: 2).frame(maxHeight: .infinity)
                            }
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.when)
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(BojiColor.textTertiary)
                            Text(item.title)
                                .font(.system(size: 17, weight: .bold))
                                .foregroundStyle(BojiColor.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                            if !item.detail.isEmpty {
                                Text(item.detail)
                                    .font(.system(size: 15))
                                    .foregroundStyle(BojiColor.textSecondary)
                                    .lineSpacing(3)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(.bottom, index < items.count - 1 ? 18 : 0)
                        Spacer(minLength: 0)
                    }
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
    }
}


// MARK: - BUILD185 #14：文献依据默认收起

struct BojiCollapsedReferences: View {
    let references: [AIReportReference]
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                BojiHaptics.tick()
                withAnimation(.bojiFluid) { open.toggle() }
            } label: {
                HStack(spacing: 4) {
                    Text("\(references.count) 条依据")
                    Image(systemName: open ? "chevron.up" : "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                    Spacer(minLength: 0)
                }
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(BojiColor.textSecondary)
                .frame(minHeight: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.bojiTap)
            if open {
                BojiReportReferences(references: references)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }
}

// MARK: - BUILD178f #4：文献依据（「这条建议有出处」）

struct BojiReportReferences: View {
    let references: [AIReportReference]
    @State private var expanded: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(references.enumerated()), id: \.element.id) { index, ref in
                Button {
                    BojiHaptics.tick()
                    withAnimation(.bojiFluid) { expanded = expanded == ref.id ? nil : ref.id }
                } label: {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "book.closed.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(BojiColor.aiViolet)
                            .frame(width: 30, height: 30)
                            .background(BojiColor.aiViolet.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        VStack(alignment: .leading, spacing: 5) {
                            Text(ref.finding)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(BojiColor.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                            if let why = ref.why, !why.isEmpty {
                                Text("和你的关系：" + why)
                                    .font(.system(size: 13))
                                    .foregroundStyle(BojiColor.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            if expanded == ref.id {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(ref.title)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(BojiColor.textSecondary)
                                    Text(ref.source)
                                        .font(.system(size: 11, design: .serif).italic())
                                        .foregroundStyle(BojiColor.textTertiary)
                                }
                                .fixedSize(horizontal: false, vertical: true)
                                .transition(.opacity.combined(with: .move(edge: .top)))
                            } else {
                                Text("查看出处")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(BojiColor.aiViolet)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.bojiTap)
                if index < references.count - 1 {
                    Divider().overlay(BojiColor.divider).padding(.leading, 42)
                }
            }
            Text("文献结论为通俗转述，只作训练与饮食参考，不替代医生或营养师的个别建议。")
                .font(.system(size: 11))
                .foregroundStyle(BojiColor.textTertiary)
                .padding(.top, 6)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}


// MARK: - BUILD182 #19：日报「关键发现」横滑卡组 / 「明日行动 + 研究怎么说」翻面卡 / 「今日数据」总览

/// 关键发现：竖排 5 条改成横滑卡组。每张卡宽 = 屏宽 − 56，右边露出下一张的边，告诉你可以滑；右上角 1 / 5。
struct BojiReportFindingsCarousel: View {
    let items: [AIReportHighlight]
    @State private var current: String?
    @State private var expanded: Set<String> = []

    private func tint(_ item: AIReportHighlight) -> Color {
        item.tone == "good" ? BojiColor.emerald : item.tone == "warn" ? Color.orange : DataPalette134.blue
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Spacer()
                let index = (items.firstIndex { $0.id == (current ?? items.first?.id) } ?? 0) + 1
                Text("\(index) / \(items.count)")
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundStyle(BojiColor.textTertiary)
                    .contentTransition(.numericText())
                    .animation(.snappy, value: index)
            }
            Group {
                if #available(iOS 17.0, *) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 12) {
                            ForEach(items) { item in
                                card(item)
                                    .bojiRelativeFrame(.horizontal) { width, _ in width - 56 }
                                    .id(item.id)
                            }
                        }
                        .bojiScrollTargets()
                    }
                    .bojiAligned()
                    .scrollPosition(id: $current)
                    .bojiUnclip()
                } else {
                    BojiCardStrip16(selected: $current, spacing: 12, inset: 0) {
                        ForEach(items) { item in
                            card(item).frame(width: max(1, UIScreen.main.bounds.width - 56)).bojiCardID(item.id)
                        }
                    }
                }
            }
        }
        .bojiOnChange(of: current) { _, _ in BojiHaptics.selection() }
    }

    // BUILD183 #20：语气色条从顶部 4pt 横条改成左侧 3pt 竖条；标题 18pt、正文 15pt / 行高约 1.6；收起时固定 176 高。
    private func card(_ item: AIReportHighlight) -> some View {
        let open = expanded.contains(item.id)
        let color = tint(item)
        return HStack(alignment: .top, spacing: 0) {
            Rectangle().fill(color).frame(width: 3)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: item.symbol)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(color)
                    Text(item.tone == "good" ? "做得好" : item.tone == "warn" ? "要改进" : "注意")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(color)
                }
                Text(item.title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(item.detail)
                    .font(.system(size: 15))
                    .foregroundStyle(BojiColor.textSecondary)
                    .lineSpacing(9)
                    .lineLimit(open ? nil : 2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if !open, item.detail.count > 40 {
                    Button {
                        BojiHaptics.tick()
                        withAnimation(.smooth(duration: 0.3)) { _ = expanded.insert(item.id) }
                    } label: {
                        Text("展开 ›")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(BojiColor.textTertiary)
                    }
                    .buttonStyle(.bojiTap)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(height: open ? nil : 176, alignment: .topLeading)
        .frame(minHeight: 176, alignment: .topLeading)
        .background(BojiColor.cardSurface)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(BojiColor.outline, lineWidth: 0.33))
        .accessibilityElement(children: .combine)
    }
}

/// 明日行动 + 研究怎么说：合成一组横滑卡片。正面是「几点 · 做什么」，点底部「依据」翻到背面看文献原文和「和你的关系」。
/// 行动和文献按顺序配对；配不上的文献放在最后一张「其他依据」里。原来两个章节竖排，各占一整屏。
struct BojiReportTomorrowDeck: View {
    let result: AIResult
    @State private var flipped: Set<Int> = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var actions: [AIReportAction] {
        if let actions = result.actions, !actions.isEmpty { return Array(actions.prefix(3)) }
        return (result.tomorrow ?? []).prefix(3).enumerated().map { AIReportAction(when: "第 \($0.offset + 1) 件", title: $0.element, detail: "") }
    }

    private var references: [AIReportReference] { result.references ?? [] }

    var body: some View {
        let acts = actions
        let refs = references
        let extra = Array(refs.dropFirst(acts.count))
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 12) {
                ForEach(Array(acts.enumerated()), id: \.offset) { index, action in
                    flipCard(index: index, action: action, reference: refs.indices.contains(index) ? refs[index] : nil)
                        .bojiRelativeFrame(.horizontal) { width, _ in width - 56 }
                }
                if !extra.isEmpty {
                    extraCard(extra)
                        .bojiRelativeFrame(.horizontal) { width, _ in width - 56 }
                }
            }
            .bojiScrollTargets()
        }
        .bojiAligned()
        .bojiUnclip()
    }

    private func flipCard(index: Int, action: AIReportAction, reference: AIReportReference?) -> some View {
        let isFlipped = flipped.contains(index)
        return ZStack {
            front(index: index, action: action, reference: reference)
                .opacity(isFlipped ? 0 : 1)
            if let reference {
                back(index: index, reference: reference)
                    // 背面先转 180°，整张卡再转 180°，文字就是正的。
                    .rotation3DEffect(.degrees(180), axis: (x: 0, y: 1, z: 0))
                    .opacity(isFlipped ? 1 : 0)
            }
        }
        .frame(minHeight: 200, alignment: .topLeading)
        .rotation3DEffect(.degrees(isFlipped && !reduceMotion ? 180 : 0), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
        .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.82), value: isFlipped)
    }

    private func front(index: Int, action: AIReportAction, reference: AIReportReference?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(String(format: "%02d", index + 1))
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundStyle(BojiColor.textTertiary)
                Text(action.when)
                    .font(.system(size: 13, weight: .bold).monospacedDigit())
                    .foregroundStyle(BojiColor.textSecondary)
            }
            Text(action.title)
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(BojiColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            if !action.detail.isEmpty {
                Text(action.detail)
                    .font(.system(size: 15))
                    .foregroundStyle(BojiColor.textSecondary)
                    .lineSpacing(3)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if let reference {
                Rectangle().fill(BojiColor.listDivider).frame(height: 0.5)
                Button {
                    BojiHaptics.tick()
                    flipped.insert(index)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "book.closed")
                            .font(.system(size: 13, weight: .semibold))
                        Text("依据：" + reference.title)
                            .font(.system(size: 13, weight: .medium))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(BojiColor.aiViolet)
                    .frame(height: 28)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.bojiTap)
                .accessibilityLabel("查看依据：\(reference.title)")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 200, alignment: .topLeading)
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(BojiColor.outline, lineWidth: 0.33))
    }

    private func back(index: Int, reference: AIReportReference) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("研究怎么说")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(BojiColor.aiViolet)
            Text(reference.finding)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(BojiColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            if let why = reference.why, !why.isEmpty {
                Text("和你的关系：" + why)
                    .font(.system(size: 13))
                    .foregroundStyle(BojiColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Text(reference.source)
                .font(.system(size: 11, design: .serif).italic())
                .foregroundStyle(BojiColor.textTertiary)
                .lineLimit(2)
            Button {
                BojiHaptics.tick()
                flipped.remove(index)
            } label: {
                Label("翻回去", systemImage: "arrow.uturn.backward")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(BojiColor.textSecondary)
            }
            .buttonStyle(.bojiTap)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 200, alignment: .topLeading)
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(BojiColor.outline, lineWidth: 0.33))
    }

    private func extraCard(_ refs: [AIReportReference]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("其他依据")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(BojiColor.aiViolet)
            ForEach(refs) { ref in
                VStack(alignment: .leading, spacing: 3) {
                    Text(ref.finding)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(ref.source)
                        .font(.system(size: 11, design: .serif).italic())
                        .foregroundStyle(BojiColor.textTertiary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Text("文献结论为通俗转述，只作参考。")
                .font(.system(size: 11))
                .foregroundStyle(BojiColor.textTertiary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 200, alignment: .topLeading)
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(BojiColor.outline, lineWidth: 0.33))
    }
}

/// 今日数据：一张 2×2 大数字总览 + 三条默认收起的明细行（训练 / 饮食 / 恢复）。
/// 原来训练表、肌群卡、餐食画廊、营养仪表盘、恢复仪表盘一路往下排，占四五屏。
struct BojiReportTodayDataPanel: View {
    let date: Date
    let log: DayLog
    let health: HealthDay?
    let target: NutritionTarget
    let watchMatched: DeviceWorkout?
    let watchStandalone: [DeviceWorkout]
    @EnvironmentObject private var store: AppStore
    @SceneStorage("report.daily.open.training") private var openTraining = false
    @SceneStorage("report.daily.open.diet") private var openDiet = false
    @SceneStorage("report.daily.open.recovery") private var openRecovery = false

    private var doneSets: [TrainingSet] { log.exercises.flatMap(\.sets).filter(\.validCompletion) }
    private var volumeKG: Double { log.volume }
    private var sleepHours: Double? { (health?.nightSleep ?? health?.sleep)?.value }
    /// 恢复度：身体页已经算过就直接用（同一份本机缓存），没有就不显示。
    private var recoveryScore: Int? {
        B180BodyInsightsStore.shared.insights(for: date).map(B180Recovery.compute)?.score
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // v18.3：2×2 大格子 → 一张分组表（像数据附录）：一行一个指标，左名称、中大数字、右目标。
            VStack(spacing: 0) {
                cell("训练", value: log.completedSets > 0 ? "\(log.completedSets)" : "—", unit: log.completedSets > 0 ? "组" : "",
                     detail: volumeKG > 0 ? (volumeKG >= 1000 ? String(format: "%.1f 吨", volumeKG / 1000) : "\(Int(volumeKG.rounded())) kg") : "今天没练",
                     ok: log.completedSets > 0)
                dataDivider
                cell("摄入", value: log.calories > 0 ? Int(log.calories.rounded()).formatted(.number.grouping(.automatic)) : "—", unit: log.calories > 0 ? "kcal" : "",
                     detail: target.targetCaloriesMid > 0 ? "目标 \(Int(target.targetCaloriesMid.rounded()))" : "",
                     ok: log.calories >= target.caloriesMin && log.calories <= target.caloriesMax && log.calories > 0)
                dataDivider
                cell("蛋白", value: log.protein > 0 ? "\(Int(log.protein.rounded()))" : "—", unit: log.protein > 0 ? "g" : "",
                     detail: target.targetProteinGrams > 0 ? "目标 \(Int(target.targetProteinGrams.rounded())) g" : "",
                     ok: target.targetProteinGrams > 0 && log.protein >= target.targetProteinGrams * 0.95)
                let dietSchedule218 = DietSchedule218(store.state.days)
                let waterTotal218 = log.diet218?.total ?? 0
                let waterGoal218 = dietSchedule218.plan(date).goal
                let dietSlot218 = dietSchedule218.slot(date)
                if waterTotal218 > 0 || dietSlot218 != nil {
                    dataDivider
                    let waterDetail: String = {
                        if waterGoal218 > 0 { return "目标 \(waterGoal218) ml" }
                        if let dietSlot218 { return "\(dietSlot218.planTitle) \(dietSlot218.label)" }
                        return ""
                    }()
                    cell("饮水",
                         value: waterTotal218 > 0 ? "\(waterTotal218)" : "—",
                         unit: waterTotal218 > 0 ? "ml" : "",
                         detail: waterDetail,
                         ok: waterGoal218 > 0 && waterTotal218 >= waterGoal218)
                }
                dataDivider
                cell("睡眠与恢复", value: sleepHours.map { String(format: "%.1f", $0) } ?? "—", unit: sleepHours == nil ? "" : "h",
                     detail: recoveryScore.map { "恢复度 \($0)" } ?? (health?.restingHeartRate?.value).map { "静息心率 \(Int($0.rounded()))" } ?? "",
                     ok: (sleepHours ?? 0) >= 7)
            }
            .padding(.horizontal, 16)
            .bojiDS3Card()

            if !log.exercises.isEmpty {
                disclosure("训练明细", symbol: "dumbbell.fill", summary: trainingSummary, isOpen: $openTraining) {
                    BojiReportTrainingTable(date: date)
                    BojiDailyInsightDeck(date: date, sections: ["muscles"])
                }
            }
            if !log.meals.isEmpty || log.calories > 0 {
                disclosure("饮食明细", symbol: "fork.knife", summary: "\(log.meals.count) 餐", isOpen: $openDiet, header: { mealStrip; macroBar }) {
                    BojiReportMealGallery(date: date, log: log)
                }
            }
            disclosure("恢复指标", symbol: "bed.double.fill", summary: "", isOpen: $openRecovery, header: { recoveryChips }) {
                BojiDailyReportVisualDashboard(date: date, log: log, effectiveHealth: health, nutritionTarget: target, sectionFilter: "recovery")
                BojiWatchSummaryBanner(matched: watchMatched, standalone: watchStandalone)
            }
        }
    }

    private var trainingSummary: String {
        let pool = doneSets.filter { $0.setKind != .warmup && $0.durationSeconds == nil }
        let best = pool.max { a, b in a.weight == b.weight ? a.reps < b.reps : a.weight < b.weight }
        let count = log.exercises.count
        if let best, best.weight > 0 {
            return "最佳 \(best.weight.formatted(.number.precision(.fractionLength(0...1))))kg×\(best.reps)  \(count) 个动作"
        }
        return "\(count) 个动作"
    }

    // BUILD183 #20：数字和单位基线对齐；「目标 2100」那一行固定在格子底部，不和数字挤在一起；格子统一成日报卡片样式。
    private var dataDivider: some View {
        Rectangle().fill(BojiColor.listDivider).frame(height: ListMetrics.hairline)
    }

    private func cell(_ title: String, value: String, unit: String, detail: String, ok: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            HStack(spacing: 5) {
                Text(title)
                    .font(.system(size: 15))
                    .foregroundStyle(BojiColor.textSecondary)
                if ok {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(BojiSemantic.success)
                }
            }
            Spacer(minLength: 8)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value)
                    .font(BojiType.metric(22))
                    .foregroundStyle(value == "—" ? BojiColor.textTertiary : BojiColor.textPrimary)
                if !unit.isEmpty {
                    Text(unit)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(BojiColor.textTertiary)
                }
            }
            if !detail.isEmpty {
                Text(detail)
                    .font(.system(size: 13).monospacedDigit())
                    .foregroundStyle(BojiColor.textTertiary)
                    .lineLimit(1)
                    .frame(minWidth: 72, alignment: .trailing)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(minHeight: 52)
        .accessibilityElement(children: .combine)
    }

    private func disclosure<Header: View, Content: View>(
        _ title: String, symbol: String, summary: String, isOpen: Binding<Bool>,
        @ViewBuilder header: () -> Header = { EmptyView() },
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                BojiHaptics.tick()
                withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) { isOpen.wrappedValue.toggle() }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(BojiColor.textTertiary)
                        .rotationEffect(.degrees(isOpen.wrappedValue ? 90 : 0))
                    Image(systemName: symbol)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(BojiColor.textSecondary)
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                    Spacer(minLength: 6)
                    Text(summary)
                        .font(.system(size: 13).monospacedDigit())
                        .foregroundStyle(BojiColor.textSecondary)
                        .lineLimit(1)
                }
                .frame(minHeight: 30)
                .contentShape(Rectangle())
            }
            .buttonStyle(.bojiTap)
            header()
            if isOpen.wrappedValue {
                VStack(alignment: .leading, spacing: 12) { content() }
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(14)
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    /// 饮食：每餐一张抠图贴纸横滑。
    private var mealStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(log.meals) { meal in
                    VStack(spacing: 4) {
                        Group {
                            if let url = store.photoFile(for: meal) {
                                BojiMealCutoutThumbView(fileURL: url, size: 52)
                            } else {
                                Image(systemName: "fork.knife")
                                    .font(.system(size: 17))
                                    .foregroundStyle(BojiColor.textTertiary)
                                    .frame(width: 52, height: 52)
                                    .background(BojiColor.subtleSurface, in: Circle())
                            }
                        }
                        Text("\(meal.category) \(Int(meal.calories.rounded()))")
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(BojiColor.textSecondary)
                            .lineLimit(1)
                    }
                }
            }
        }
    }

    /// 三大营养素合成一条按热量占比的堆叠条。
    private var macroBar: some View {
        let p = max(0, log.protein) * 4, c = max(0, log.carbs) * 4, f = max(0, log.fat) * 9
        let total = max(1, p + c + f)
        let protein = BojiColor.macroProtein
        let carbs = BojiColor.macroCarbs
        let fat = BojiColor.macroFat
        return VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                HStack(spacing: 2) {
                    Capsule().fill(protein).frame(width: max(0, geo.size.width * p / total - 2))
                    Capsule().fill(carbs).frame(width: max(0, geo.size.width * c / total - 2))
                    Capsule().fill(fat).frame(width: max(0, geo.size.width * f / total - 2))
                }
            }
            .frame(height: 8)
            HStack(spacing: 12) {
                legend("蛋白", p / total, protein)
                legend("碳水", c / total, carbs)
                legend("脂肪", f / total, fat)
            }
        }
        .opacity(p + c + f > 0 ? 1 : 0.4)
    }

    private func legend(_ title: String, _ share: Double, _ tint: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(tint).frame(width: 6, height: 6)
            Text("\(title) \(Int((share * 100).rounded()))%")
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(BojiColor.textSecondary)
        }
    }

    /// 恢复：横向一行小胶囊。
    private var recoveryChips: some View {
        let items: [(String, String)] = [
            ("静息心率", (health?.restingHeartRate?.value).map { "\(Int($0.rounded()))" } ?? "—"),
            ("HRV", (health?.hrvSDNN?.value).map { "\(Int($0.rounded()))" } ?? "—"),
            ("步数", (health?.steps?.value).map { Int($0.rounded()).formatted(.number.grouping(.automatic)) } ?? "—")
        ]
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(items, id: \.0) { item in
                    HStack(spacing: 4) {
                        Text(item.0).font(.system(size: 11)).foregroundStyle(BojiColor.textSecondary)
                        Text(item.1).font(.system(size: 13, weight: .semibold).monospacedDigit()).foregroundStyle(BojiColor.textPrimary)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(BojiColor.subtleSurface, in: Capsule())
                }
            }
        }
    }
}


// MARK: - BUILD183 #20：日报里的卡片统一一种

extension View {
    /// cardSurface 实色 + 20pt 圆角 + 0.33pt 发丝线 + 16pt 内边距（关键发现、明日卡、今日数据、深度复盘都用这一种）。
    func bojiReportCard(padding: CGFloat = 16) -> some View {
        self
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(BojiColor.outline, lineWidth: 0.33))
    }
}

import SwiftUI
import UIKit

private func feedbackAdaptive(_ light: UIColor, _ dark: UIColor) -> Color {
    Color(uiColor: UIColor { traits in traits.userInterfaceStyle == .dark ? dark : light })
}

private extension TrainingFeedback {
    // AUD-010/FIX-010：状态卡前景与背景成对定义。此前浅色固定卡面在深色
    // 外观里仍使用浅色正文，名义对比不足。
    var fillColor: Color {
        switch status {
        case "green": return feedbackAdaptive(UIColor(red: 234.0/255, green: 243.0/255, blue: 236.0/255, alpha: 1), UIColor(red: 34/255, green: 52/255, blue: 40/255, alpha: 1))
        case "yellow": return feedbackAdaptive(UIColor(red: 250.0/255, green: 241.0/255, blue: 216.0/255, alpha: 1), UIColor(red: 55/255, green: 47/255, blue: 26/255, alpha: 1))
        case "red": return feedbackAdaptive(UIColor(red: 248.0/255, green: 233.0/255, blue: 231.0/255, alpha: 1), UIColor(red: 57/255, green: 34/255, blue: 33/255, alpha: 1))
        default: return feedbackAdaptive(UIColor(red: 239.0/255, green: 240.0/255, blue: 241.0/255, alpha: 1), UIColor(red: 39/255, green: 41/255, blue: 44/255, alpha: 1))
        }
    }
    var inkColor: Color {
        switch status {
        case "green": return feedbackAdaptive(UIColor(red: 55.0/255, green: 98.0/255, blue: 71.0/255, alpha: 1), UIColor(red: 191/255, green: 227/255, blue: 200/255, alpha: 1))
        case "yellow": return feedbackAdaptive(UIColor(red: 112.0/255, green: 85.0/255, blue: 25.0/255, alpha: 1), UIColor(red: 236/255, green: 215/255, blue: 164/255, alpha: 1))
        case "red": return feedbackAdaptive(UIColor(red: 140.0/255, green: 63.0/255, blue: 56.0/255, alpha: 1), UIColor(red: 238/255, green: 190/255, blue: 185/255, alpha: 1))
        default: return feedbackAdaptive(UIColor(red: 79.0/255, green: 86.0/255, blue: 94.0/255, alpha: 1), UIColor(red: 188/255, green: 195/255, blue: 202/255, alpha: 1))
        }
    }
}

struct TrainingFeedbackBadge: View {
    let feedback: TrainingFeedback
    var large = false
    @ViewBuilder
    var body: some View {
        let value = feedback.presentation
        if value.title != "暂不评价" {
            Label(value.title, systemImage: value.symbol)
                .font(large ? .system(size: 22, weight: .semibold) : .subheadline.weight(.semibold))
                .foregroundStyle(value.inkColor)
                .padding(.horizontal, large ? 16 : 11).padding(.vertical, large ? 9 : 6)
                .background(value.fillColor, in: Capsule())
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("训练反馈：" + value.title)
        }
    }
}

struct TrainingFeedbackCard: View {
    let feedback: TrainingFeedback
    @ScaledMetric(relativeTo: .body) private var textSize: CGFloat = 18
    init(feedback: TrainingFeedback, baseSize: CGFloat = 18) {
        self.feedback = feedback
        _textSize = ScaledMetric(wrappedValue: baseSize, relativeTo: .body)
    }
    private var value: TrainingFeedback { feedback.presentation }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("训练反馈").bojiFont(.cardTitle).foregroundStyle(value.inkColor)
            TrainingFeedbackBadge(feedback: value)
            ForEach(value.evidence.indices, id: \.self) { index in
                Text(value.evidence[index]).font(.system(size: textSize)).foregroundStyle(BojiColor.textPrimary)
                    .lineSpacing(5).fixedSize(horizontal: false, vertical: true)
            }
            Divider().overlay(value.inkColor.opacity(0.1))
            Text("下一步").bojiFont(.cardTitle).foregroundStyle(value.inkColor)
            Text(value.next_step).font(.system(size: textSize)).foregroundStyle(BojiColor.textPrimary)
                .lineSpacing(5).fixedSize(horizontal: false, vertical: true)
            Text("依据已记录内容评价执行情况，动作标准与实际用力程度仍需本人核对。")
                .font(.footnote).foregroundStyle(value.inkColor)
            DisclosureGroup("颜色怎么看") {
                VStack(alignment: .leading, spacing: 10) {
                    Text("浅绿：按计划练完了")
                    Text("浅黄：训练已确认结束，仍有原目标组数或计时时长没有落实。")
                    Text("浅红：完成不到一半")
                    Text("浅灰：还不能评价")
                    Text("重量大小和饮食是否记全，都不会直接改变训练颜色。")
                }.font(.footnote).foregroundStyle(value.inkColor).lineSpacing(4).padding(.top, BojiSpace.tightRow)
            }.font(.subheadline.weight(.medium)).tint(value.inkColor)
        }
        .padding(BojiSpace.pageInset).frame(maxWidth: .infinity, alignment: .leading)
        .background(value.fillColor, in: RoundedRectangle(cornerRadius: ClubUI.cardRadius, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

struct AIJobStatusView: View {
    let id: String?
    var animated = false
    @EnvironmentObject private var ai: AIService
    var body: some View {
        if let job = ai.job(id) {
            VStack(alignment: .leading, spacing: 8) {
                if !ai.routingConsentGranted && !job.isTerminal {
                    AIRoutingConsentView()
                } else if job.status == "discarded" {
                    Text(job.error ?? "这次分析不再使用，原记录仍保留。")
                } else if job.status == "succeeded" {
                    Label(job.consumed ? "结果已确认保存" : job.request.kind == "coach" ? "智能周报已完成" : job.request.kind == "report" ? "日报已完成，可以阅读全文" : "已准备好，请核对后保存", systemImage: "checkmark.circle")
                } else if ["failed", "waiting_connection", "waiting_service", "deleted", "expired", "rejected"].contains(job.status) {
                    Text(job.error ?? "输入已保存，可稍后重试。")
                    if job.isWaiting { AIWaitProgress(status: job.status) }
                    if ai.routingConsentGranted {
                        Button(["deleted", "expired", "rejected"].contains(job.status) ? "重新生成" : job.isWaiting ? "继续查看处理结果" : "重新尝试分析") { ai.retry(job.id) }.buttonStyle(SecondaryButton())
                    } else {
                        FeatureAuthorizationNotice(topic: .cloudAI, detail: "重新分析前，请开启云端 AI。")
                    }
                } else {
                    AILoadingCard(title: job.request.kind == "food" ? "正在识别食物…" : job.request.kind == "coach" ? "正在分析训练与健康记录…" : job.request.kind == "report" ? "正在分析你的记录…" : "正在准备训练计划…",
                                  detail: "输入已保留，可以稍后回来查看。", status: job.status, compact: !animated)
                }
            }.font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct ReportCardSurface<Content: View>: View {
    let openReport: (() -> Void)?
    let embedded: Bool
    let content: Content
    init(openReport: (() -> Void)?, embedded: Bool = false, @ViewBuilder content: () -> Content) {
        self.openReport = openReport; self.embedded = embedded; self.content = content()
    }
    private var radius: CGFloat { embedded ? ClubUI.controlRadius : ClubUI.cardRadius }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(embedded ? ClubUI.cardInset : ClubUI.pageInset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if let openReport {
                    Button(action: openReport) {
                        surface
                            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                    }.buttonStyle(ClubMotionButton()).accessibilityHidden(true)
                } else { surface }
            }
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .stroke(embedded ? ClubUI.border : BojiColor.cardSurface, lineWidth: 1)
                    .allowsHitTesting(false)
            }
    }
    @ViewBuilder private var surface: some View {
        if embedded {
            RoundedRectangle(cornerRadius: radius, style: .continuous).fill(ClubUI.insetSurface)
        } else {
            RoundedRectangle(cornerRadius: radius, style: .continuous).fill(.regularMaterial)
        }
    }
}

struct AIReportHistoryView: View {
    @EnvironmentObject private var store: AppStore
    var dateKey: String? = nil
    var showsVersions = false
    @EnvironmentObject private var ai: AIService
    private var reports: [AILocalJob] {
        ReportHistory.visible(ai.jobs, dateKey: dateKey, deleted: Set(store.state.deletedAIJobIDs ?? []))
    }
    var body: some View {
        Group {
            if dateKey != nil, !showsVersions, let report = reports.first {
                AIReportReaderView(jobID: report.id)
            } else if let dateKey, !showsVersions, let date = ClubDates.date(fromKey: dateKey) {
                DailyReportPage(dateKey: dateKey)
            } else { historyList }
        }
    }
    private var listedReports: [AILocalJob] { dateKey == nil ? ReportHistory.latestPerDay(reports) : reports }

    private var historyList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ClubAISectionHeader(title: dateKey == nil ? "我的日报" : "此前分析")
                BojiGlassCard {
                    if reports.isEmpty {
                        Text("还没有生成过日报。已生成的报告会保留在这里，即使当天记录后来有改动。")
                            .font(.subheadline).foregroundStyle(BojiColor.textSecondary)
                    }
                    ForEach(Array(listedReports.enumerated()), id: \.element.id) { index, job in
                        if index > 0 { ClubAIRowDivider() }
                        NavigationLink {
                            AIReportReaderView(jobID: job.id)
                        } label: {
                            historyRow(job)
                        }
                        .buttonStyle(.bojiTap)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 40)
        }
        .background(Color.appBackground.ignoresSafeArea())
        .navigationTitle(dateKey == nil ? "我的日报" : "此前分析")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func historyRow(_ job: AILocalJob) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ClubAINavRow(symbol: "doc.text", title: job.request.date, subtitle: job.result?.summary ?? "") { EmptyView() }
            TrainingFeedbackBadge(feedback: job.result?.training_feedback ?? .legacy)
            Text((job.id == reports.first(where: { $0.request.date == job.request.date })?.id ? "最新分析  " : "此前分析  ") + job.created.formatted(date: .abbreviated, time: .shortened))
                .font(.caption).foregroundStyle(BojiColor.textSecondary)
            if dateKey == nil {
                let versions = reports.filter { $0.request.date == job.request.date }.count
                if versions > 1 { Text("当天重新分析过 \(versions - 1) 次，详情中可查看此前分析").font(.caption).foregroundStyle(BojiColor.textSecondary) }
            }
        }
    }

}


struct ReportSectionText: View {
    let title: String
    let text: String?
    @ScaledMetric(relativeTo: .body) private var bodySize: CGFloat = 16
    init(title: String, text: String?, baseSize: CGFloat = 16) {
        self.title = title; self.text = text
        _bodySize = ScaledMetric(wrappedValue: baseSize, relativeTo: .body)
    }
    var body: some View {
        if let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            BojiGlassCard(radius: 20, padding: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    if !title.isEmpty {
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(BojiColor.brandAccent)
                                .frame(width: 3.5, height: 16)
                            Text(title)
                                .font(.system(size: 17, weight: .bold))
                                .foregroundStyle(BojiColor.textPrimary)
                        }
                    }
                    ForEach(ReportTextLayout.blocks(text)) { block in blockView(block) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
    @ViewBuilder private func blockView(_ block: ReportTextBlock) -> some View {
        switch block.kind {
        case .heading:
            readable(block.text)
                .font(.system(size: bodySize, weight: .bold))
                .padding(.top, 2)
        case .bullet, .numbered:
            HStack(alignment: .top, spacing: 8) {
                Circle()
                    .fill(BojiColor.brandAccent.opacity(0.7))
                    .frame(width: 5, height: 5)
                    .padding(.top, 9)
                readable(block.text).font(.system(size: bodySize))
            }
        case .paragraph:
            readable(block.text).font(.system(size: bodySize))
        }
    }
    private func readable(_ raw: String) -> some View {
        let attributed = Self.highlightedAttributedString(from: raw, fontSize: bodySize)
        return Text(attributed)
            .lineSpacing(6)
            .foregroundStyle(BojiColor.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
    }

    private static func highlightedAttributedString(from raw: String, fontSize: CGFloat) -> AttributedString {
        var attributed = (try? AttributedString(markdown: raw, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(raw)
        let plain = String(attributed.characters)

        // 先给「建议句」上色，再让具体数据把它盖过去：
        // 整篇黑字读起来没有重点，而给每一句都上色又变成花脸。
        // 这里的分工是——建议句用品牌色（细体），数据用品牌色加粗，正文保持墨色。
        for sentence in adviceSentences(in: plain) {
            guard let attrRange = Range(sentence, in: attributed) else { continue }
            attributed[attrRange].foregroundColor = BojiColor.brandAccent
        }

        let pattern = "(\\d+(?:\\.\\d+)?\\s*(?:kcal|千卡|大卡|kg|公斤|g|克|%|组|次|分钟|小时|步|bpm|km|公里)|「[^」]{1,18}」)"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return attributed
        }
        let nsRange = NSRange(plain.startIndex..., in: plain)
        for match in regex.matches(in: plain, range: nsRange) {
            guard let swiftRange = Range(match.range, in: plain), let attrRange = Range(swiftRange, in: attributed) else { continue }
            // 原来这里只给 11% 的淡底色，字色仍是墨色，所以「重点」在视觉上等于不存在。
            attributed[attrRange].font = .system(size: fontSize, weight: .semibold, design: .rounded)
            attributed[attrRange].foregroundColor = BojiColor.brandAccent
            attributed[attrRange].backgroundColor = BojiColor.brandAccent.opacity(0.10)
        }
        return attributed
    }

    /// 会改变你下一步怎么做的那几句：建议、提醒、明天的安排。
    /// 按句号切，不整段上色——整段上色等于没重点。
    private static func adviceSentences(in plain: String) -> [Range<String.Index>] {
        let markers = ["建议", "推荐", "注意", "优先", "明天", "今晚", "下次", "尽量", "可以试着", "别再", "记得"]
        var sentences: [Range<String.Index>] = []
        var start = plain.startIndex
        while start < plain.endIndex {
            var end = start
            while end < plain.endIndex, !"。！？；\n".contains(plain[end]) {
                end = plain.index(after: end)
            }
            if markers.contains(where: { plain[start..<end].contains($0) }) {
                sentences.append(start..<end)
            }
            start = end < plain.endIndex ? plain.index(after: end) : end
        }
        return sentences
    }
}


struct AIRoutingConsentView: View {
    @EnvironmentObject private var ai: AIService

    var body: some View {
        ClubCard {
            FeatureAuthorizationNotice(topic: .cloudAI, detail: "开启云端 AI 后，可以继续处理这项分析。")
            Button("取消待处理的云端任务", role: .cancel) { ai.declineRoutingConsent() }
                .buttonStyle(SecondaryButton())
                .font(.subheadline)
        }
    }
}

struct AIReportReaderView: View {
    let jobID: String
    @EnvironmentObject private var ai: AIService

    var body: some View {
        DailyReportPage(dateKey: ai.job(jobID)?.request.date ?? ClubDates.key(Date()), preferredJobID: jobID)
    }
}

struct ReportPreviousAnalysesLink: View {
    let dateKey: String
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var ai: AIService
    @State private var showing = false
    private var count: Int { ReportHistory.visible(ai.jobs, dateKey: dateKey, deleted: Set(store.state.deletedAIJobIDs ?? [])).count }
    var body: some View {
        if count > 1 {
            // BUILD195 #2b：原来是 NavigationLink，要靠外层导航栈接住；日报页有 8 个入口（推送打开、记录页、全部报告…），
            // 有的入口外层栈接不住，点了没反应。现在自己弹出一页、自带导航栈，从哪里进来都能打开。
            Button {
                BojiHaptics.tick()
                showing = true
            } label: {
                Label("查看此前分析（\(count - 1) 份）", systemImage: "clock.arrow.circlepath")
            }
            .buttonStyle(SecondaryButton())
            .sheet(isPresented: $showing) {
                NavigationStack {
                    AIReportHistoryView(dateKey: dateKey, showsVersions: true)
                        .toolbar { ToolbarItem(placement: .cancellationAction) { DismissButton() } }
                }
                .environment(\.clubEmbeddedNavigation132, false)
                .environment(\.clubPushed132, false)
                .presentationDetents([.large])
            }
        }
    }
}

// MARK: - AI 模型署名徽章
//
// 只在能确认是哪个模型时显示，认不出来就整块不渲染。
// provider / model 来自服务端 AI 网关的运行时字符串，仓库里没有枚举，
// 所以这里只做子串匹配，宁可少显示也不猜错。

struct BojiAIModelSignature: Equatable {
    enum Brand: String, CaseIterable, Identifiable {
        // 当前服务的模型品牌
        case hunyuan, mimo, deepseek
        // 历史报告里仍可能出现，保留只读识别
        case step, ling, qwen, minimax, glm
        var id: String { rawValue }

        /// 给用户看的正式名称。
        var displayName: String {
            switch self {
            case .step: return "阶跃星辰 Step 大模型"
            case .minimax: return "MiniMax 大模型"
            case .ling: return "Ling大模型"
            case .qwen: return "Qwen大模型"
            case .deepseek: return "DeepSeek大模型"
            case .mimo: return "小米MiMo大模型"
            case .hunyuan: return "腾讯混元大模型"
            case .glm: return "智谱 GLM 大模型"
            }
        }
        var vendor: String {
            switch self {
            case .step: return "上海阶跃星辰智能科技有限公司"
            case .minimax: return "上海稀宇科技有限公司（MiniMax）"
            case .ling: return "蚂蚁百灵（Ling-3.2-air）"
            case .qwen: return "阿里云百炼（qwen4-35b-a3b）"
            case .deepseek: return "深度求索（详见本次任务的服务平台）"
            case .mimo: return "小米科技有限责任公司"
            case .hunyuan: return "深圳市腾讯计算机系统有限公司"
            case .glm: return "北京智谱华章科技股份有限公司"
            }
        }
        /// 模型官网。上线前请再核对一次链接是否有效。
        var website: URL? {
            switch self {
            case .step: return URL(string: "https://www.stepfun.com")
            case .minimax: return URL(string: "https://www.minimaxi.com")
            case .ling: return URL(string: "https://developer.ant-ling.com/zh-CN/docs/models/ling/")
            case .qwen: return URL(string: "https://help.aliyun.com/zh/model-studio/qwen4-35b-a3b")
            case .deepseek: return URL(string: "https://www.deepseek.com")
            case .mimo: return URL(string: "https://mimo.xiaomi.com")
            case .hunyuan: return URL(string: "https://hunyuan.tencent.com")
            case .glm: return URL(string: "https://www.zhipuai.cn")
            }
        }
        var isCurrent: Bool { [.hunyuan, .mimo, .deepseek].contains(self) }
        /// 服务端 provider / model 字符串里的识别关键词（小写）。
        var keywords: [String] {
            switch self {
            case .step: return ["step", "stepfun", "阶跃"]
            case .minimax: return ["minimax", "abab"]
            case .ling: return ["ling-", "百灵", "ant-ling"]
            case .qwen: return ["qwen", "千问"]
            case .deepseek: return ["deepseek", "ds41"]
            case .mimo: return ["mimo", "xiaomi", "小米"]
            case .hunyuan: return ["hunyuan", "混元", "hy4", "hy-4"]
            case .glm: return ["glm", "zhipu", "bigmodel", "chatglm", "智谱"]
            }
        }
    }

    var brand: Brand
    var modelLabel: String

    var hub219: Bool = false
    var lead219: String { hub219 ? "由" : "内容由" }
    var name219: String {
        if hub219 && brand == .deepseek { return "深度求索DeepSeek大模型" }
        if !hub219 && brand == .mimo { return "小米 MiMo 大模型" }
        return brand.displayName
    }
    var text: String { "\(lead219)\(name219)生成" }

    static func resolve(provider: String?, model: String?) -> BojiAIModelSignature? {
        let raw = [provider ?? "", model ?? ""].joined(separator: " ").lowercased()
        guard !raw.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        // 优先识别模型名，平台名称不等同于模型品牌。
        let order: [Brand] = [.qwen, .deepseek, .ling, .step, .minimax, .mimo, .glm, .hunyuan]
        let modelID = (model ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let sources: [String: Brand] = ["hy219": .hunyuan, "mimo219": .mimo, "ds219": .deepseek]
        let models: [String: Brand] = ["hy4-flash": .hunyuan, "mimo-v2.6-flash": .mimo, "deepseek/deepseek-flash": .deepseek]
        let channel = (provider ?? "").lowercased()
        if let active = sources[channel] ?? (channel.isEmpty || channel == "tokenhub" ? models[modelID] : nil) {
            return BojiAIModelSignature(brand: active, modelLabel: displayLabel(from: model) ?? active.displayName, hub219: true)
        }
        let detected = order.first(where: { b in b.keywords.contains(where: { modelID.contains($0) }) })
        let fallback = order.first(where: { b in b.keywords.contains(where: { raw.contains($0) }) })
        guard let brand = detected ?? fallback ?? Brand(rawValue: (provider ?? "").lowercased()) else { return nil }
        return BojiAIModelSignature(brand: brand, modelLabel: displayLabel(from: model) ?? brand.displayName)
    }

    private static func displayLabel(from model: String?) -> String? {
        guard var text = model?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        let lower = text.lowercased()
        for suffix in ["-latest", "_latest", "-stable", "_stable", "-online"] where lower.hasSuffix(suffix) {
            text = String(text.dropLast(suffix.count))
            break
        }
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }
}

/// 署名：「内容由」灰色斜体 + 模型名蓝色斜体可点；点开是本 App 内的「AI 服务说明」，
/// 里面写清楚模型提供方、调用平台和官网链接。
/// 不直接跳外部网站：外链随时可能失效，而且 App 审核要求在 App 内说明数据会交给哪家第三方 AI。
struct BojiAIModelBadge: View {
    let signature: BojiAIModelSignature
    var compact = false
    @State private var showInfo = false

    var body: some View {
        Button {
            BojiHaptics.tick()
            showInfo = true
        } label: {
            // PingFang SC 中文系统字体本身不含真斜体字形，SwiftUI 原生 `.italic()` 只会让英文（MiMo / DeepSeek）倾斜，
            // 纯中文的「腾讯混元大模型」完全不斜。改用统一 11° 正向斜切矩阵（不叠加 `.italic()` 防英文二次过斜），
            // 让中英文与所有模型名保持完全一致的清晰斜体。
            (Text(signature.lead219).foregroundColor(BojiColor.textTertiary)
             + Text(signature.name219).foregroundColor(BojiColor.actionBlue)
             + Text("生成").foregroundColor(BojiColor.textTertiary))
                .font(.system(size: compact ? 12 : 13))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .transformEffect(CGAffineTransform(a: 1, b: 0, c: -0.20, d: 1, tx: 3.2, ty: 0))
                .padding(.trailing, 4)
        }
        .buttonStyle(.bojiTap)
        .accessibilityLabel(signature.text)
        .accessibilityHint("查看 AI 服务说明")
        .sheet(isPresented: $showInfo) { BojiAIServiceInfoSheet(highlight: signature.brand, actualModel: signature.modelLabel, tokenHub219: signature.hub219) }
    }
}

/// AI 服务说明：模型、提供方、调用方式、数据说明与官网链接。
struct BojiAIServiceInfoSheet: View {
    var highlight: BojiAIModelSignature.Brand? = nil
    var actualModel: String? = nil
    var tokenHub219 = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            List {
                Section("当前使用的模型") {
                    ForEach(BojiAIModelSignature.Brand.allCases.filter(\.isCurrent)) { brand in row(brand) }
                }
                if let highlight, !highlight.isCurrent {
                    Section("这份内容生成时使用") { row(highlight) }
                }
                Section("数据说明") {
                    Text("开启云端 AI 后，薄肌会加密传输完成任务所需的餐食照片或文字、训练记录、目标和身体资料。日报和周报可结合已授权的 Apple 健康汇总，自动报告按你的设置生成。饮食观察可包含手动饮水总量、自设目标和进食窗口。手表组数复核使用云端 AI。社区文字和图片另行审核。不用于广告，不出售。可在隐私设置中关闭云端 AI，或单独停止发送健康汇总。")
                        .font(.footnote)
                        .foregroundStyle(BojiColor.textSecondary)
                    if let url = URL(string: "https://cloud.tencent.com/document/product/301/129852") {
                        Button("腾讯云 TokenHub 服务条款") { openURL(url) }
                    }
                    if !tokenHub219, highlight == .qwen || highlight == .deepseek, let url = URL(string: "https://help.aliyun.com/zh/model-studio/") {
                        Button("阿里云百炼平台说明") { openURL(url) }
                    }
                    if highlight == .ling, let url = URL(string: "https://developer.ant-ling.com/zh-CN/docs/") {
                        Button("蚂蚁百灵平台说明") { openURL(url) }
                    }
                }
                Section("内容反馈") {
                    NavigationLink {
                        MemberFeedbackHub128()
                    } label: {
                        Label("反馈此 AI 内容有误或不当", systemImage: "exclamationmark.bubble")
                    }
                }
            }
            .navigationTitle("AI 服务说明")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    private func row(_ brand: BojiAIModelSignature.Brand) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(brand.displayName).font(.body.weight(brand == highlight ? .semibold : .regular))
                if brand == highlight {
                    Text("本内容").font(.caption2.weight(.semibold)).foregroundStyle(BojiColor.actionBlue)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(BojiColor.actionBlue.opacity(0.1), in: Capsule())
                }
            }
            Text(brand.vendor).font(.caption).foregroundStyle(BojiColor.textSecondary)
            if let url = brand.website {
                Button("访问官网") { openURL(url) }.font(.caption)
            }
        }
        .padding(.vertical, 2)
    }
}

/// 传 jobID 就自动从 AI 服务里取终态 provider；取不到不占位。
struct BojiAIJobModelBadge: View {
    let jobID: String?
    var compact = false
    @EnvironmentObject private var ai: AIService

    var body: some View {
        if let jobID, let job = ai.job(jobID),
           let signature = BojiAIModelSignature.resolve(provider: job.provider, model: job.model) {
            BojiAIModelBadge(signature: signature, compact: compact)
        }
    }
}

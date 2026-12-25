import Foundation
import SwiftUI
import UIKit
import CryptoKit
import ImageIO

/// 计划 / 记录里「稳定 ID」的派生。
///
/// ID 一旦落库就不能变（旧数据靠它对齐），所以算法必须和旧实现逐位一致：
/// `SHA256(key)` → 64 位小写 hex → 按 8-4-4-4-12 拼成 UUID。
///
/// 旧实现每次都跑 32 次 `String(format: "%02x", _)` 再拼字符串，而它会被 view body
/// 反复调用：每个计划日 × 每个动作各一次，一屏列表就能触发上千次 SHA256。
/// 这里改成查表拼 hex，并把结果缓存下来：同样的 key 直接命中，不再重复哈希。
enum BojiStableID {
    private static let hexTable: [UInt8] = Array("0123456789abcdef".utf8)
    private static let cache = NSCache<NSString, NSUUID>()

    static func uuid(for key: String) -> UUID {
        let cacheKey = key as NSString
        if let cached = cache.object(forKey: cacheKey) { return cached as UUID }
        let digest = SHA256.hash(data: Data(key.utf8))
        var hex = [UInt8]()
        hex.reserveCapacity(64)
        for byte in digest {
            hex.append(hexTable[Int(byte >> 4)])
            hex.append(hexTable[Int(byte & 0x0F)])
        }
        let text = String(decoding: hex, as: UTF8.self)
        let value = "\(text.prefix(8))-\(text.dropFirst(8).prefix(4))-\(text.dropFirst(12).prefix(4))-\(text.dropFirst(16).prefix(4))-\(text.dropFirst(20).prefix(12))"
        let uuid = UUID(uuidString: value) ?? UUID()
        cache.setObject(uuid as NSUUID, forKey: cacheKey)
        return uuid
    }
}

struct ClubComposerMealRoute: Identifiable {
    let id = UUID()
    let date: Date
    let mode: String
}

extension MemberProfile {
    var missingPlanFields131: [OnboardingFieldSpec] {
        var result: [OnboardingFieldSpec] = []
        if !(18...100).contains(age) { result.append(.ageYears) }
        if !(50...250).contains(height) { result.append(.heightCm) }
        if !(20...400).contains(weight) { result.append(.profileWeightKg) }
        if goal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { result.append(.goal) }
        if experience.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { result.append(.experience) }
        if effectiveTrainingDays.isEmpty { result.append(.trainingDays) }
        if venue == "在家" && (equipment ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            result.append(.equipment)
        }
        return result
    }
}

@MainActor
final class ClubScrollMemory: ObservableObject {
    private weak var scrollView: UIScrollView?
    private var offsets: [String: CGPoint] = [:]
    private var currentKey: String?
    private var restoreTicket = UUID()
    private var fieldFocusKey: String?
    func capture() {
        fieldFocusKey = nil
        guard let key = currentKey, let scrollView else { return }
        offsets[key] = scrollView.contentOffset
    }
    func prepareForFieldFocus(key: String) {
        restoreTicket = UUID(); fieldFocusKey = key
    }
    func attach(_ view: UIView, key: String) {
        var parent = view.superview
        while let candidate = parent, !(candidate is UIScrollView) { parent = candidate.superview }
        guard let scroll = parent as? UIScrollView else { return }
        guard currentKey != key || scrollView !== scroll else { return }
        scrollView = scroll; currentKey = key
        let ticket = UUID(); restoreTicket = ticket
        guard fieldFocusKey != key else { return }
        DispatchQueue.main.async { [weak self, weak scroll] in
            guard let self, let scroll, self.restoreTicket == ticket, self.currentKey == key else { return }
            scroll.layoutIfNeeded()
            let top = -scroll.adjustedContentInset.top
            let bottom = max(top, scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom)
            let desired = self.offsets[key]?.y ?? top
            scroll.setContentOffset(CGPoint(x: -scroll.adjustedContentInset.left, y: JourneyScrollRules.clamped(desired, minimum: top, maximum: bottom)), animated: false)
        }
    }
}

struct ClubScrollPositionProbe: UIViewRepresentable {
    let memory: ClubScrollMemory
    let key: String
    func makeUIView(context: Context) -> ClubLayoutProbeView { ClubLayoutProbeView(frame: .zero) }
    func updateUIView(_ view: ClubLayoutProbeView, context: Context) {
        view.changed = { [weak memory, weak view] in
            guard let memory, let view else { return }
            memory.attach(view, key: key)
        }
        view.scheduleCheck()
    }
}

@MainActor
final class ClubLayoutProbeView: UIView {
    var changed: (() -> Void)?
    private var scheduled = false
    override init(frame: CGRect) { super.init(frame: frame); isUserInteractionEnabled = false }
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }
    override func layoutSubviews() { super.layoutSubviews(); scheduleCheck() }
    override func didMoveToWindow() { super.didMoveToWindow(); scheduleCheck() }
    override func didMoveToSuperview() { super.didMoveToSuperview(); scheduleCheck() }
    func scheduleCheck() {
        guard !scheduled else { return }; scheduled = true
        DispatchQueue.main.async { [weak self] in guard let self else { return }; self.scheduled = false; self.changed?() }
    }
}

extension View {
    func clubViewportVisibility(_ visible: Binding<Bool>) -> some View {
        onAppear { if !visible.wrappedValue { visible.wrappedValue = true } }
            .onDisappear { if visible.wrappedValue { visible.wrappedValue = false } }
    }
}

@MainActor protocol AccountCredentialStore127: AnyObject {
    var accessToken: String? { get set }
    var appleUser: String? { get set }
}

@MainActor final class MemoryAccountCredentials127: AccountCredentialStore127 {
    var accessToken: String?
    var appleUser: String?
    init(token: String? = nil, appleUser: String? = nil) { accessToken = token; self.appleUser = appleUser }
}

enum ChatContextPurpose127: String {
    case dialogue, daily, weekly, workout, contextContinue
    static func restored(payload: [String: JSONValue], sourceSession: UUID? = nil) -> Self {
        if payload["context_source"]?.object != nil || payload["_context_source"]?.object != nil || payload["purpose"]?.string == "context_continue" { return .contextContinue }
        if sourceSession != nil || payload["purpose"]?.string == "workout" { return .workout }
        if payload["review_scope"]?.object?["kind"]?.string == "daily" { return .daily }
        if payload["purpose"]?.string == "weekly" { return .weekly }
        return .dialogue
    }
    func accepts(days: Int) -> Bool {
        switch self {
        case .dialogue: return [7, 14].contains(days)
        case .daily: return days == 1
        case .weekly: return [7, 14].contains(days)
        case .workout: return days == 7
        case .contextContinue: return days == 0
        }
    }
}

@MainActor enum BojiInstall131 {
    static var identifier: String {
        let key = "boji.install131"
        if let id = UserDefaults.standard.string(forKey: key) { return id }
        let id = UUID().uuidString.lowercased(); UserDefaults.standard.set(id, forKey: key); return id
    }
}

extension AIService {
    /// Builds structured report/review input payload from historical days & nutrition/training targets (no conversational coach UI).
    func coachInput(question: String, conversation: String, history: [JSONValue], through date: Date,
                    contextDays: Int, store: AppStore, sessionID: UUID? = nil, contextPurpose: ChatContextPurpose127 = .dialogue) throws -> AIInput {
        guard contextPurpose.accepts(days: contextDays), UUID(uuidString: conversation) != nil,
              !ClubDates.isFuture(date) else { throw AIClientError.message("报告日期或上下文不正确。") }
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, question.count <= 1200 else { throw AIClientError.message("请求内容过长。") }
        var days: [JSONValue] = []; var groups = 0; var meals = 0
        let schedule218: DietSchedule218? = DietSchedule218(store.state.days)
        for offset in (0..<contextDays).reversed() {
            guard let day = ClubDates.calendar.date(byAdding: .day, value: -offset, to: date) else { continue }
            var log = store.log(for: day)
            if offset == 0, let sessionID {
                guard let session = log.workoutSessions?.first(where: { $0.id == sessionID }), session.savedAt != nil else { throw AIClientError.message("本次训练尚未确认保存。") }
                log.exercises = log.exercises.filter { $0.workoutSessionID == sessionID }
                log.workoutSessions = [session]; log.activeWorkoutSessionID = sessionID
                log.workoutStartedAt = session.startedAt; log.workoutEndedAt = session.endedAt; log.workoutSavedAt = session.savedAt
                log.linkedDeviceWorkoutID = nil
            }
            let waterDay218 = schedule218 != nil && (log.diet218?.total ?? 0) > 0 && canIncludeDiet218
            if offset > 0 && !DailyReportEligibility.hasRecords(log) && log.exercises.isEmpty && !waterDay218 { continue }
            groups += log.totalSets; meals += log.meals.count
            guard groups <= 2100, meals <= 200 else { throw AIClientError.message("这段时间记录较多，请先选择近 7 天。") }
            let input = try reportInput(date: day, log: log, dietSchedule218: schedule218, nutritionTarget: store.reportNutritionTarget(on: day),
                                      weightHistory: [], goalContext: ClubAIContext.make(state: store.state, start: day, end: day), allowEmpty: true)
            days.append(.object(["date": .string(ClubDates.key(day)), "payload": .object(input.payload)]))
        }
        let upcoming = ClubAdjustmentRules.upcoming(state: store.state, after: date)
        return AIInput(kind: "coach", date: ClubDates.key(date), payload: [
            "version": .number(1),
            "conversation_id": .string(conversation),
            "question": .string(question),
            "history": .array(history),
            "days": .array(days),
            "upcoming": try .encode(upcoming),
            "context_days": .number(Double(contextDays)),
            "timeZone": .string(TimeZone.current.identifier)
        ])
    }
}

// MARK: - Preserved Wire Models for Automated Reports & Proposals (No Chat UI)

struct ClubCoachSource: Identifiable, Codable, Equatable {
    let id: String
    let date: String
    let label: String
    let detail: String
}

struct ClubCoachAction: Codable, Equatable, Identifiable {
    let type: String
    let date: String
    var id: String { type + "/" + date }
    var label: String {
        switch type {
        case "training": return "查看当天训练"
        case "nutrition": return "登记饮食"
        case "body": return "查看身体记录"
        case "plans": return "预览新的训练方案"
        case "daily": return "查看当天分析"
        case "weekly": return "进入周报"
        case "schedule_shift": return "预览日程调整"
        default: return "暂不支持的操作"
        }
    }
}

struct ClubScheduleMove: Codable, Equatable {
    let from: String
    let to: String
}

struct ClubScheduleProposal: Codable, Equatable {
    let version: Int
    let moves: [ClubScheduleMove]
    let baseline: [AIPlanSession]
}

struct ClubWeeklyReportSections: Codable, Equatable {
    var headline: String? = nil
    var summary: String? = nil
    var training: String? = nil
    var nutrition: String? = nil
    var recovery: String? = nil
    var comprehensive: String? = nil
    var actions: [String]? = nil
    var action_items: [AIReportAction]? = nil

    enum CodingKeys: String, CodingKey {
        case headline, summary, training, nutrition, recovery, comprehensive, actions, action_items
    }

    init(
        headline: String? = nil,
        summary: String? = nil,
        training: String? = nil,
        nutrition: String? = nil,
        recovery: String? = nil,
        comprehensive: String? = nil,
        actions: [String]? = nil,
        action_items: [AIReportAction]? = nil
    ) {
        self.headline = headline
        self.summary = summary
        self.training = training
        self.nutrition = nutrition
        self.recovery = recovery
        self.comprehensive = comprehensive
        self.actions = actions
        self.action_items = action_items
    }

    private struct FlexibleAction: Decodable {
        var when: String?
        var title: String?
        var detail: String?
    }

    /// 容错解码：同时兼容服务端返回 `[String]` 或 `[{"when","title","detail"}]` 两种 actions 结构，
    /// 彻底杜绝因单个字段类型变化导致整份周报 `DecodingError` 无法展示。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        headline = try c.decodeIfPresent(String.self, forKey: .headline)
        summary = try c.decodeIfPresent(String.self, forKey: .summary)
        training = try c.decodeIfPresent(String.self, forKey: .training)
        nutrition = try c.decodeIfPresent(String.self, forKey: .nutrition)
        recovery = try c.decodeIfPresent(String.self, forKey: .recovery)
        comprehensive = try c.decodeIfPresent(String.self, forKey: .comprehensive)
        if let rawItems = try? c.decodeIfPresent([FlexibleAction].self, forKey: .action_items) {
            let mapped = rawItems.compactMap { item -> AIReportAction? in
                let t = (item.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !t.isEmpty else { return nil }
                return AIReportAction(
                    when: (item.when ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                    title: t,
                    detail: (item.detail ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                )
            }
            action_items = mapped.isEmpty ? nil : mapped
        }

        if let strActions = try? c.decodeIfPresent([String].self, forKey: .actions) {
            actions = strActions
        } else if let rawObjs = try? c.decodeIfPresent([FlexibleAction].self, forKey: .actions) {
            let mapped = rawObjs.compactMap { item -> AIReportAction? in
                let t = (item.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !t.isEmpty else { return nil }
                return AIReportAction(
                    when: (item.when ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                    title: t,
                    detail: (item.detail ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                )
            }
            if action_items == nil || action_items?.isEmpty == true {
                action_items = mapped.isEmpty ? nil : mapped
            }
            actions = mapped.map { act in
                let prefix = (!act.when.isEmpty && act.when != "下周") ? "【\(act.when)】" : ""
                return act.detail.isEmpty ? "\(prefix)\(act.title)" : "\(prefix)\(act.title)：\(act.detail)"
            }
        } else {
            actions = nil
        }
    }

    var resolvedActionSteps: [(when: String, title: String, detail: String)] {
        if let items = action_items, !items.isEmpty {
            return items.prefix(5).map {
                (
                    when: $0.when.trimmingCharacters(in: .whitespacesAndNewlines),
                    title: $0.title.trimmingCharacters(in: .whitespacesAndNewlines),
                    detail: $0.detail.trimmingCharacters(in: .whitespacesAndNewlines)
                )
            }.filter { !$0.title.isEmpty }
        }
        return (actions ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .prefix(5)
            .map { (when: "", title: $0, detail: "") }
    }

    var hasStructuredContent: Bool {
        let fields = [training, nutrition, recovery, comprehensive]
        return fields.contains { !($0?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) }
    }
}

struct ClubCoachAnswer: Codable, Equatable {
    struct CapabilityCall: Codable, Equatable {
        var capability: String
        var input: [String: JSONValue] = [:]
    }
    let answer: String
    let sources: [ClubCoachSource]
    let actions: [ClubCoachAction]
    var purpose: String? = nil
    var source_session: String? = nil
    var proposal: ClubParameterProposal? = nil
    var schedule_proposal: ClubScheduleProposal? = nil
    var cards: [AICardEnvelope]? = nil
    var capability_calls: [CapabilityCall]? = nil
    var onboarding: ClubOnboardingOutput? = nil
    var prompt_version: String? = nil
    var safety_blocked: Bool? = nil
    var weekly_sections: ClubWeeklyReportSections? = nil
}

struct ClubOnboardingCandidate: Codable, Equatable {
    var field: String
    var value: JSONValue
    var unit: String?
    var evidence_quote: String
}

struct ClubOnboardingOutput: Codable, Equatable {
    var schema_version: Int
    var candidates: [ClubOnboardingCandidate]
}

struct ClubReviewScope: Codable, Equatable {
    enum Kind: String, Codable { case daily, completedCalendarWeek, rolling7 }
    let kind: Kind
    let from: String
    let to: String
    let timeZone: String
    var endDate: Date { ClubDates.date(fromKey: to) ?? Date() }
    var contextDays: Int { kind == .daily ? 1 : 14 }
    static func make(_ kind: Kind, through date: Date = Date()) -> Self {
        let cal = ClubDates.calendar
        var end = cal.startOfDay(for: min(date, Date()))
        if kind == .completedCalendarWeek {
            let offset = (cal.component(.weekday, from: end) + 5) % 7
            end = cal.date(byAdding: .day, value: -offset - 1, to: end) ?? end
        }
        let start = kind == .daily ? end : cal.date(byAdding: .day, value: -6, to: end) ?? end
        return Self(kind: kind, from: ClubDates.key(start), to: ClubDates.key(end), timeZone: cal.timeZone.identifier)
    }
}

// MARK: - AI Consent & Sync Bridge

enum OptionalFeatureAuthorization: String, Identifiable {
    case cloudAI

    var id: String { rawValue }
    var actionTitle: String {
        switch self {
        case .cloudAI: return "开启云端 AI"
        }
    }

    var title: String {
        switch self {
        case .cloudAI: return "云端 AI"
        }
    }

    var benefit: String {
        switch self {
        case .cloudAI: return "识餐、训练计划、日报和周报（含 Apple 健康汇总）"
        }
    }

    var disclosure: String {
        switch self {
        case .cloudAI: return AIPrivacyNotice.summary
        }
    }
}

/// 一行提示：一句说明 + 「去开启 ›」，点开是同一张授权页（FeatureAuthorizationSheet）。
/// 授权的正式决定在引导第 4 步「智能功能」和「设置 › 权限管理」里做；
/// 其余页面只给一个入口，不再各自摆整块按钮（原来是 54pt 全宽胶囊，到处撑破布局）。
struct FeatureAuthorizationNotice: View {
    let topic: OptionalFeatureAuthorization
    var detail: String? = nil
    @State private var showingOptions = false

    var body: some View {
        Button { showingOptions = true } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(detail ?? topic.title + "未开启")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                HStack(spacing: 2) {
                    Text("去开启")
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold))
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(BojiColor.actionBlue)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.bojiTap)
        .accessibilityLabel(topic.actionTitle)
        .sheet(isPresented: $showingOptions) { FeatureAuthorizationSheet(topic: topic) }
    }
}

struct FeatureAuthorizationState {
    let enabled: Bool
    let pending: Bool
    let saving: Bool
    let error: String?

    var headline: String {
        if pending { return saving ? "正在保存…" : "待同步" }
        return enabled ? "已开启" : "未开启"
    }
}

/// 云端 AI 3 条结构化极简合规要点（引导页第 4 步与全局半屏弹窗共用，确保口径与审美 100% 统一）。
struct CloudAIConsentBulletsView: View {
    var onShowFullNotice: (() -> Void)? = nil

    private struct Item: Identifiable {
        let id: Int
        let icon: String
        let title: String
        let detail: String
    }

    private let items: [Item] = [
        Item(id: 0, icon: "tray.and.arrow.up", title: "发送内容",
             detail: "你提交的餐食描述或照片、训练记录、目标资料，以及已授权的 Apple 健康汇总（步数、睡眠、活动能量、心率与体重等）。"),
        Item(id: 1, icon: "cpu", title: "合作模型",
             detail: "经薄肌加密传至腾讯云 TokenHub（腾讯混元、小米 MiMo、深度求索 DeepSeek）。原厂直供模型可能由原厂处理输入。服务异常时可能由另一模型重试。不用于广告，不出售。"),
        Item(id: 2, icon: "hand.raised", title: "随时可控",
             detail: "默认关闭，可随时在设置关闭或单独停用健康汇总；手动记录与已生成报告不受影响。")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(items) { item in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: item.icon)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(BojiColor.textSecondary)
                        .frame(width: 28, height: 28)
                        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                        Text(item.detail)
                            .font(.footnote)
                            .foregroundStyle(BojiColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if let onShowFullNotice {
                Button(action: onShowFullNotice) {
                    HStack(spacing: 4) {
                        Text("查看完整 AI 服务说明")
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(BojiColor.textSecondary)
                }
                .buttonStyle(.plain)
                .padding(.top, 2)
            }
        }
    }
}

/// 引导「智能功能」页的授权卡（BOJI v3.1 单卡 27pt 圆角，克制简洁，不与底部按钮竞争）。
struct OptionalFeatureConsentCard: View {
    let topic: OptionalFeatureAuthorization
    let icon: String
    let tint: Color
    let facts: [String]
    let accessibilityID: String
    var onShowFullNotice: (() -> Void)? = nil

    @EnvironmentObject private var account: AccountService
    @EnvironmentObject private var ai: AIService
    @EnvironmentObject private var health: HealthDataService
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let state = topic.state(account: account, ai: ai, health: health)
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(state.enabled ? BojiColor.emerald.opacity(0.14) : tint.opacity(0.12))
                    Image(systemName: state.enabled ? "checkmark" : icon)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(state.enabled ? BojiColor.emerald : tint)
                }
                .frame(width: 42, height: 42)
                VStack(alignment: .leading, spacing: 2) {
                    Text(topic.title)
                        .font(.headline)
                        .foregroundStyle(BojiColor.textPrimary)
                    Text("识餐估算、训练计划与日/周深度复盘")
                        .font(.footnote)
                        .foregroundStyle(BojiColor.textSecondary)
                }
                Spacer(minLength: 8)
                if state.enabled {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark.circle.fill")
                        Text("已开启")
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(BojiColor.emerald)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(BojiColor.emerald.opacity(0.12), in: Capsule())
                }
            }

            Rectangle()
                .fill(BojiColor.outline.opacity(0.6))
                .frame(height: 0.5)

            CloudAIConsentBulletsView(onShowFullNotice: onShowFullNotice)

            if let error = state.error {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.circle.fill")
                    Text(error)
                }
                .font(.footnote)
                .foregroundStyle(BojiSemantic.warning)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(BojiSemantic.warning.opacity(0.10), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }

            actionRow(state)
        }
        .padding(20)
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: BojiDS3.Radius.card, style: .continuous))
        .overlay {
            if colorScheme == .dark || state.enabled {
                RoundedRectangle(cornerRadius: BojiDS3.Radius.card, style: .continuous)
                    .stroke(state.enabled ? BojiColor.emerald.opacity(0.45) : Color.white.opacity(0.06), lineWidth: state.enabled ? 1 : 0.5)
            }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func actionRow(_ state: FeatureAuthorizationState) -> some View {
        if state.enabled {
            HStack {
                Spacer()
                Button("暂先关闭") { topic.disable(account: account, ai: ai, health: health) }
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(BojiColor.textSecondary)
                    .buttonStyle(.plain)
            }
        } else if state.pending {
            Button(state.saving ? "正在保存…" : "重试保存") { topic.retry(account: account, health: health) }
                .buttonStyle(SecondaryButton())
                .disabled(state.saving)
        } else {
            Button("同意并开启") { topic.enable(account: account, ai: ai, health: health) }
                .buttonStyle(PrimaryButton())
                .disabled(account.user == nil || account.isPreviewAccount)
                .accessibilityIdentifier(accessibilityID)
        }
    }
}

struct FeatureAuthorizationSettingsRow: View {
    let topic: OptionalFeatureAuthorization
    var showsDisclosure = true
    @EnvironmentObject private var account: AccountService
    @EnvironmentObject private var ai: AIService
    @EnvironmentObject private var health: HealthDataService
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showOptions = false

    var body: some View {
        let state = topic.state(account: account, ai: ai, health: health)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(topic.title).font(.subheadline.weight(.semibold))
                    if !showsDisclosure { Text(topic.benefit).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
                Button(state.pending ? (state.saving ? state.headline : "重试") :
                    (state.enabled ? "关闭" : "设置")) {
                    if state.pending { topic.retry(account: account, health: health) }
                    else if state.enabled { topic.disable(account: account, ai: ai, health: health) }
                    else { showOptions = true }
                }
                .buttonStyle(.bordered)
                .disabled(state.pending && state.saving)
                .accessibilityLabel(topic.title + " " + state.headline)
            }
            if showsDisclosure { Text(topic.disclosure).font(.footnote).foregroundStyle(.secondary) }
            if state.enabled {
                Label(state.headline, systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(BojiColor.emerald)
            } else if state.pending {
                Text(state.error ?? state.headline).font(.caption).foregroundStyle(.secondary)
            } else if let error = state.error {
                Text(error).font(.caption).foregroundStyle(.secondary)
            }
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : .snappy, value: state.enabled)
        .bojiOnChange(of: state.enabled) { _, enabled in if enabled { BojiHaptics.success() } }
        .sheet(isPresented: $showOptions) { FeatureAuthorizationSheet(topic: topic) }
    }
}

/// 云端 AI 开启提醒页（BOJI v3.1 统一半屏知情同意 Sheet，替代旧版原生 Form 列表）。
struct FeatureAuthorizationSheet: View {
    let topic: OptionalFeatureAuthorization
    @EnvironmentObject private var account: AccountService
    @EnvironmentObject private var ai: AIService
    @EnvironmentObject private var health: HealthDataService
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var showFullNotice = false

    var body: some View {
        let state = topic.state(account: account, ai: ai, health: health)
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(BojiColor.textSecondary)
                        .frame(width: 32, height: 32)
                        .background(Color(.tertiarySystemFill), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭")
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)

            ScrollView(showsIndicators: false) {
                VStack(spacing: 20) {
                    VStack(spacing: 10) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(BojiColor.aiViolet.opacity(0.12))
                            Image(systemName: "sparkles")
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundStyle(BojiColor.aiViolet)
                        }
                        .frame(width: 52, height: 52)

                        Text("开启\(topic.title)")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(BojiColor.textPrimary)

                        Text("按需开启，默认关闭，随时可在设置停用")
                            .font(.subheadline)
                            .foregroundStyle(BojiColor.textSecondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.top, 2)

                    CloudAIConsentBulletsView(onShowFullNotice: { showFullNotice = true })
                        .padding(20)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: BojiDS3.Radius.card, style: .continuous))
                        .overlay {
                            if colorScheme == .dark {
                                RoundedRectangle(cornerRadius: BojiDS3.Radius.card, style: .continuous)
                                    .stroke(Color.white.opacity(0.06), lineWidth: 0.5)
                            }
                        }

                    if let error = state.error {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.circle.fill")
                            Text(error)
                        }
                        .font(.footnote)
                        .foregroundStyle(BojiSemantic.warning)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(BojiSemantic.warning.opacity(0.10), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
            }
            .bojiScrollBounce()

            VStack(spacing: 10) {
                if state.enabled {
                    Button("完成") { dismiss() }
                        .buttonStyle(PrimaryButton())
                } else {
                    Button {
                        if state.pending { topic.retry(account: account, health: health) }
                        else { topic.enable(account: account, ai: ai, health: health) }
                    } label: {
                        HStack(spacing: 8) {
                            if state.saving {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(BojiColor.invertedInk)
                            }
                            Text(state.pending ? (state.saving ? "正在保存…" : "重试保存") : "同意并开启")
                        }
                    }
                    .buttonStyle(PrimaryButton())
                    .disabled(state.saving || account.user == nil || account.isPreviewAccount)

                    Button {
                        dismiss()
                    } label: {
                        Text(state.pending ? "返回" : "暂不开启")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
                            .background(Color(.secondarySystemFill), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, 16)
        }
        .background(BojiColor.pageBackground.ignoresSafeArea())
        .presentationDetents([.height(540), .large])
        .presentationDragIndicator(.visible)
        .sheet(isPresented: $showFullNotice) { LegalDocumentView(document: .aiNotice) }
        .bojiOnChange(of: state.enabled) { _, enabled in if enabled { dismiss() } }
    }
}

@MainActor extension OptionalFeatureAuthorization {
    func state(account: AccountService, ai: AIService, health: HealthDataService) -> FeatureAuthorizationState {
        switch self {
        case .cloudAI:
            let pending = account.user.map { CloudAnalysisConsent.pending(accountID: $0.id) } ?? false
            return .init(enabled: ai.routingConsentGranted, pending: pending,
                         saving: account.aiConsentRequestInFlight, error: pending ? account.aiConsentError : nil)
        }
    }

    func retry(account: AccountService, health: HealthDataService) {
        guard let owner = account.user?.id, !account.isPreviewAccount else { return }
        Task { try? await account.syncAIConsentDecision(owner: owner) }
    }

    func enable(account: AccountService, ai: AIService, health: HealthDataService) {
        ai.acceptRoutingConsent()
    }

    func disable(account: AccountService, ai: AIService, health: HealthDataService) {
        ai.revokeRoutingConsent()
    }
}

extension AccountService {
    @MainActor func setCloudAIConsent(_ allowed: Bool, owner: Int) {
        guard user?.id == owner, !isPreviewAccount else { return }
        CloudAnalysisConsent.set(allowed, accountID: owner)
        aiConsentError = nil
        aiConsentRevision &+= 1
        Task { try? await syncAIConsentDecision(owner: owner) }
    }

    @MainActor func syncAIConsentDecision(owner: Int, refresh: Bool = false) async throws {
        let defaults = UserDefaults.standard
        let key = CloudAnalysisConsent.key(accountID: owner)
        guard user?.id == owner, refresh || CloudAnalysisConsent.pending(accountID: owner) else { return }
        while aiConsentRequestInFlight {
            try await Task.sleep(for: .milliseconds(100))
            guard user?.id == owner, !Task.isCancelled else { throw CancellationError() }
        }
        let pending = CloudAnalysisConsent.pending(accountID: owner)
        guard refresh || pending else { return }
        let mutation = defaults.string(forKey: key + ".mutation")
        let allowed = CloudAnalysisConsent.allowed(accountID: owner)
        aiConsentRequestInFlight = true
        defer { aiConsentRequestInFlight = false }
        do {
            let pendingNotice = defaults.string(forKey: key + ".notice-version") ?? AIPrivacyNotice.version
            let value = JSONValue.object(["allowed": .bool(allowed), "notice_version": .string(pendingNotice)])
            let response = try await cloudRequest(path: "/me/ai/consent", method: pending ? "POST" : "GET",
                body: pending ? JSONEncoder().encode(value) : nil, expectedUserID: owner)
            guard response.statusCode == 200 else {
                throw AIClientError.message("云端 AI 设置尚未同步，请重试。（\(response.statusCode)）")
            }
            struct Decision: Decodable { let allowed: Bool; let notice_version: String }
            let decision = try JSONDecoder().decode(Decision.self, from: response.data)
            guard AIPrivacyNotice.supports(decision.notice_version) else {
                throw AIClientError.message("云端 AI 授权说明已更新，请稍后重试。")
            }
            guard user?.id == owner, defaults.string(forKey: key + ".mutation") == mutation,
                  CloudAnalysisConsent.pending(accountID: owner) == pending else { return }
            let changed = pending || CloudAnalysisConsent.confirmed(accountID: owner) != decision.allowed
            CloudAnalysisConsent.updateFromServer(decision.allowed, accountID: owner, notice: decision.notice_version)
            aiConsentError = nil
            if changed { aiConsentRevision &+= 1 }
        } catch {
            if pending, user?.id == owner, defaults.string(forKey: key + ".mutation") == mutation,
               !Task.isCancelled {
                aiConsentError = AppErrorText.message(error)
            }
            throw error
        }
    }
}

// MARK: - Workout Feedback & Diagnostics Stores

struct ClubWorkoutFeedbackEntry: Codable, Equatable {
    var dateKey: String
    var choice: String
    var note: String
    var savedAt: Date
    var effortRating: Int? = nil
}

enum ClubWorkoutFeedbackStore {
    private static func key(owner: Int, session: String) -> String { "workout.feedback.v1.\(owner).\(session.lowercased())" }
    static func save(_ entry: ClubWorkoutFeedbackEntry, owner: Int, session: UUID) {
        guard owner > 0, let data = try? JSONEncoder().encode(entry) else { return }
        UserDefaults.standard.set(data, forKey: key(owner: owner, session: session.uuidString))
    }
    static func load(owner: Int, session: UUID) -> ClubWorkoutFeedbackEntry? {
        guard owner > 0, let data = UserDefaults.standard.data(forKey: key(owner: owner, session: session.uuidString)) else { return nil }
        return try? JSONDecoder().decode(ClubWorkoutFeedbackEntry.self, from: data)
    }
    static func erase(owner: Int) {
        let prefix = "workout.feedback.v1.\(owner)."
        for key in UserDefaults.standard.dictionaryRepresentation().keys where key.hasPrefix(prefix) {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }
}

@MainActor enum AccountDiagnostics130 {
    private static var owner: Int?
    static func activate(_ id: Int) { owner = id }
    private static var key: String { "boji.diagnostics130.\(owner.map(String.init) ?? "device")" }
    static func record(_ event: String, detail: String = "") {
        var entries = UserDefaults.standard.stringArray(forKey: key) ?? []
        entries.append(BojiDiagnosticsClock.iso.string(from: Date()) + " | " + event + " | " + String(detail.prefix(100)))
        UserDefaults.standard.set(Array(entries.suffix(40)), forKey: key)
    }
    static var entries: [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }
    static func clear() { UserDefaults.standard.removeObject(forKey: key) }
    static func erase(owner id: Int) { UserDefaults.standard.removeObject(forKey: "boji.diagnostics130.\(id)") }
}

@MainActor enum MutationReceipts130 {
    static var pending: [Int: [JSONValue]] = [:]
    static func capture(_ data: Data, owner: Int) {
        guard let receipt = try? JSONDecoder().decode(JSONValue.self, from: data),
              receipt.object?["status"]?.string == "succeeded",
              receipt.object?["diff"]?.object != nil else { return }
        pending[owner, default: []].append(receipt)
    }
}

struct DiagnosticsView130: View {
    @EnvironmentObject private var account: AccountService
    @EnvironmentObject private var store: AppStore
    @State private var events = AccountDiagnostics130.entries
    private static var appVersionText: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }
    var body: some View {
        List {
            Section {
                LabeledContent("版本", value: Self.appVersionText)
                LabeledContent("账号", value: account.user == nil ? "未登录" : "已登录")
                CloudSyncStatusView(monitor: store.syncStatusMonitor) { status in
                    Text(status.label)
                }
                Button("重新同步记录") { Task { await store.syncNow(); events = AccountDiagnostics130.entries } }
            }
            Section("诊断记录") {
                Text("只包含运行状态，不包含登录凭证、记录内容或照片。").font(.caption).foregroundStyle(.secondary)
                ForEach(Array(events.reversed().enumerated()), id: \.offset) { _, value in Text(value).font(.caption.monospaced()) }
                ShareLink(item: events.joined(separator: "\n")) { Label("分享诊断记录", systemImage: "square.and.arrow.up") }
                Button("清空诊断记录") { AccountDiagnostics130.clear(); events = [] }
            }
        }
        .clubManagementList132()
        .navigationTitle("同步与诊断")
    }
}

// MARK: - Weekly Plan Recurrence & Creator

struct WeeklyRecurrence130: Codable, Equatable {
    var enabled: Bool
    var start: String
    var days: [ManualPlanDay]
    var valid: Bool {
        days.count == 7
        && ClubDates.date(fromKey: start) != nil
        && days.allSatisfy { $0.movements.count <= 30 && $0.movements.allSatisfy(\.valid) }
    }
}

enum WeeklyPlanRules130 {
    static func index(_ date: Date) -> Int { (ClubDates.calendar.component(.weekday, from: date) + 5) % 7 }
    static func draft(days: [ManualPlanDay], start: Date, title: String, id: UUID = UUID()) -> ManualPlanDraft {
        var draft = ManualPlanDraft()
        draft.id = id
        draft.title = title
        draft.start = ClubDates.key(start)
        draft.duration = 28
        for offset in 0..<28 {
            if let date = ClubDates.calendar.date(byAdding: .day, value: offset, to: start), days.count == 7 {
                draft.days[offset] = days[index(date)]
            }
        }
        return draft
    }
}

struct WeeklyPlanDraft130: Codable {
    var days: [ManualPlanDay]
    var start: Date
    var title: String
    var repeats: Bool
    var identity: UUID
}

@MainActor enum WeeklyPlanDraftStore130 {
    private static func url(owner: Int, template: UUID?) -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("weekly130-\(owner)-\(template?.uuidString ?? "new").json")
    }
    static func load(owner: Int, template: UUID?) throws -> WeeklyPlanDraft130? {
        let path = url(owner: owner, template: template)
        guard FileManager.default.fileExists(atPath: path.path) else { return nil }
        let value = try JSONDecoder().decode(WeeklyPlanDraft130.self, from: Data(contentsOf: path))
        guard value.days.count == 7 else { throw CocoaError(.fileReadCorruptFile) }
        return value
    }
    static func save(_ value: WeeklyPlanDraft130, owner: Int, template: UUID?) throws {
        let path = url(owner: owner, template: template)
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(value).write(to: path, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
    static func remove(owner: Int, template: UUID?) { try? FileManager.default.removeItem(at: url(owner: owner, template: template)) }
    @discardableResult static func erase(owner: Int) -> Bool {
        let directory = url(owner: owner, template: nil).deletingLastPathComponent()
        guard FileManager.default.fileExists(atPath: directory.path) else { return true }
        do {
            for path in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                where path.lastPathComponent.hasPrefix("weekly130-\(owner)-") {
                try FileManager.default.removeItem(at: path)
            }
            return true
        } catch { return false }
    }
}

struct WeeklyPlanCreator130: View {
    var startDate = Date()
    var initialTemplate: ManualPlanTemplate? = nil
    var onSaved: (() -> Void)? = nil
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    // BUILD197-v13-fix：这一页只会被 push 进来（没有 sheet 过），系统已经有返回箭头；
    // 原来「取消」无条件显示，和返回箭头在左上角重叠成两个按钮。
    @Environment(\.clubPushed132) private var pushed197
    @State private var committed = false
    @State private var days = Array(repeating: ManualPlanDay(), count: 7)
    @State private var start = Date()
    @State private var title = "我的每周训练"
    @State private var repeats = true
    @State private var owner: Int?
    @State private var identity = UUID()
    @State private var loaded = false
    @State private var conflict = false
    @State private var conflictDates: [String] = []
    @State private var baseline: [String: DayLog] = [:]
    @State private var error: String?
    @State private var packPickerDayIndex: Int?
    @State private var editingDayIndex: Int?
    @State private var showCalendarPreview = false

    private let weekdays = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]
    private let shortWeekdays = ["一", "二", "三", "四", "五", "六", "日"]
    private var draft: ManualPlanDraft { WeeklyPlanRules130.draft(days: days, start: start, title: title, id: identity) }
    private var allPacks: [ManualPlanTemplate] {
        store.syncedPlanTemplates().filter { BojiPlanPackEngine.isPack($0) }
    }
    private var trainingDayCount: Int {
        days.filter { !$0.movements.isEmpty }.count
    }

    /// BUILD185 #21：下面那张单日卡当前看的是哪一天（0 = 周一）。
    @State private var focusedDay = 0
    /// BUILD185 #21：保存成功后先给看一眼排好的 4 周，再关页。
    @State private var savedPreview = false

    // BUILD185 #21：重做。原来底部两个按钮「日历预览」「下一步：预览并保存」点了都是同一个预览页，
    // 上面一张设置大卡、一排「一键套用常见分化（可再微调）」小胶囊、7 张一样高的星期卡（每张三个按钮），整页很长。
    // 现在从上到下：
    // ① 名字（大号输入）+ 一行「11月30日开始  每周循环 ●」；
    // ② 常用安排：推拉腿 / 上下肢 / 全身，三张等宽小卡，点一下铺满一周；
    // ③ 7 格周条：一格一天，练的天是墨色、休息是浅灰，格子里写部位；
    // ④ 选中那天的卡：部位 + 动作清单，「选训练包」「编辑动作」「设为休息」三个按钮横排；
    // ⑤ 底部一行「每周 3 练，先排 4 周」+ 右上角「保存」——保存前不再强制看预览页（右上「⋯」里仍能看 4 周日历）。
    var body: some View {
        ClubNavigationStack132 {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 24) {
                    settingsBlock
                    presetsBlock
                    weekStrip
                    focusedDayCard
                    if let error {
                        Text(error)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.red)
                            .padding(.horizontal, 4)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 40)
            }
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle(initialTemplate == nil ? "编排计划" : "修改计划")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { if !pushed197 { Button("取消") { dismiss() } } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        BojiHaptics.tick()
                        prepare()
                    }
                    .fontWeight(.semibold)
                    .disabled(trainingDayCount == 0)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { showCalendarPreview = true } label: { Label("看 4 周日历", systemImage: "calendar") }
                        Button(role: .destructive) {
                            withAnimation(.bojiFluid) { days = Array(repeating: ManualPlanDay(), count: 7) }
                            BojiHaptics.tick()
                        } label: { Label("全部清空", systemImage: "arrow.counterclockwise") }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("更多")
                }
            }
            .safeAreaInset(edge: .bottom) {
                Text(trainingDayCount == 0 ? "还没有训练日" : "每周 \(trainingDayCount) 练，先排 4 周" + (repeats ? "，之后每周自动续上" : ""))
                    .font(.system(size: 13))
                    .foregroundStyle(BojiColor.textSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(.regularMaterial)
            }
            .sheet(item: Binding(get: { packPickerDayIndex.map { DayIndexRoute(index: $0) } }, set: { packPickerDayIndex = $0?.index })) { route in
                NavigationStack {
                    ScrollView {
                        VStack(spacing: 12) {
                            ForEach(allPacks) { pack in
                                Button {
                                    days[route.index] = BojiPlanPackEngine.planDay(from: pack)
                                    BojiHaptics.success()
                                    packPickerDayIndex = nil
                                } label: {
                                    let count = BojiPlanPackEngine.movements(from: pack).count
                                    BojiGlassCard(radius: 18, padding: 14) {
                                        HStack(spacing: 12) {
                                            VStack(alignment: .leading, spacing: 4) {
                                                HStack(spacing: 6) {
                                                    Text(pack.draft.title)
                                                        .font(.headline)
                                                        .foregroundStyle(BojiColor.textPrimary)
                                                    if BojiPlanPackEngine.isPreset(pack) {
                                                        Text("精选")
                                                            .font(.caption2.weight(.bold))
                                                            .padding(.horizontal, 6)
                                                            .padding(.vertical, 2)
                                                            .background(BojiColor.subtleSurface, in: Capsule())
                                                    }
                                                }
                                                Text("\(BojiPlanPackEngine.muscleParts(pack.draft.planIntent ?? "综合").joined(separator: "、"))，\(count) 个动作")
                                                    .font(.caption)
                                                    .foregroundStyle(BojiColor.textSecondary)
                                            }
                                            Spacer()
                                            Image(systemName: "plus.circle.fill")
                                                .font(.title3)
                                                .foregroundStyle(BojiColor.inkPrimary)
                                        }
                                    }
                                }
                                .buttonStyle(.bojiTap)
                            }
                        }
                        .padding(16)
                    }
                    .background(Color.appBackground.ignoresSafeArea())
                    .navigationTitle("为\(weekdays[route.index])选训练包")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("取消") { packPickerDayIndex = nil }
                        }
                    }
                    .clubKeyboardDone()
                }
            }
            .sheet(item: Binding(get: { editingDayIndex.map { DayIndexRoute(index: $0) } }, set: { editingDayIndex = $0?.index })) { route in
                NavigationStack {
                    WeeklyDayEditorView(day: $days[route.index], title: weekdays[route.index])
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("完成") { editingDayIndex = nil }
                            }
                        }
                }
            }
            .sheet(isPresented: $showCalendarPreview, onDismiss: {
                if savedPreview { savedPreview = false; onSaved?(); dismiss() }
            }) {
                weeklyCalendarPreviewSheet
            }
            .onAppear {
                store.ensurePresetPlanPacks()
                guard !loaded else { return }; loaded = true; owner = store.editingAccountID
                start = max(ClubDates.calendar.startOfDay(for: Date()), startDate)
                if let template = initialTemplate, let recurrence = template.recurrence130, recurrence.valid {
                    days = recurrence.days; title = template.draft.title; repeats = recurrence.enabled
                }
                if let owner {
                    do {
                        if let saved = try WeeklyPlanDraftStore130.load(owner: owner, template: initialTemplate?.id) {
                            days = saved.days; title = saved.title; repeats = saved.repeats; identity = saved.identity
                            start = max(ClubDates.calendar.startOfDay(for: Date()), saved.start)
                        }
                    } catch { self.error = "上次草稿暂时无法读取，请核对后重新保存。" }
                }
            }
            .bojiOnChange(of: days) { _, _ in preserveDraft() }
            .bojiOnChange(of: start) { _, _ in preserveDraft() }
            .bojiOnChange(of: title) { _, _ in preserveDraft() }
            .bojiOnChange(of: repeats) { _, _ in preserveDraft() }
            .bojiOnChange(of: scenePhase) { _, phase in if phase != .active { preserveDraft() } }
            .onDisappear { preserveDraft() }
            .bojiOnChange(of: store.editingAccountID) { _, value in if value != owner { dismiss() } }
            .confirmationDialog("替换这些日期的未开始安排？", isPresented: $conflict, titleVisibility: .visible) {
                Button("替换并保存", role: .destructive) { commit() }
                Button("返回修改日期", role: .cancel) { }
            } message: { Text(conflictDates.joined(separator: "、") + "。已开始和已完成的训练会保留。") }
        }
    }

    // MARK: BUILD185 #21：分块

    private var settingsBlock: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("", text: $title, prompt: Text("计划名字").foregroundColor(BojiColor.textTertiary))
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(BojiColor.textPrimary)
                .submitLabel(.done)
            HStack(spacing: 10) {
                DatePicker("开始", selection: $start, in: ClubDates.calendar.startOfDay(for: Date())..., displayedComponents: .date)
                    .labelsHidden()
                    .fixedSize()
                Text("开始").font(.system(size: 15)).foregroundStyle(BojiColor.textSecondary)
                Spacer(minLength: 8)
                Toggle(isOn: $repeats) {
                    Text("每周循环").font(.system(size: 15)).foregroundStyle(BojiColor.textSecondary)
                }
                .fixedSize()
                .tint(BojiColor.emerald)
            }
        }
    }

    private var presetsBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("常用安排")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(BojiColor.textPrimary)
            HStack(spacing: 10) {
                presetCard("推拉腿", cells: ["推", "", "拉", "", "腿", "", ""]) { applyQuickSplit(.ppl3) }
                presetCard("上下肢", cells: ["上", "下", "", "上", "下", "", ""]) { applyQuickSplit(.upperLower4) }
                presetCard("全身", cells: ["全", "", "全", "", "全", "", ""]) { applyQuickSplit(.fullBody3) }
            }
        }
    }

    /// 一张常用安排小卡：名字 + 一行 7 格预览（练的天墨色小格，休息浅灰）。
    private func presetCard(_ title: String, cells: [String], action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(BojiColor.textPrimary)
                HStack(spacing: 2) {
                    ForEach(Array(cells.enumerated()), id: \.offset) { _, cell in
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                            .fill(cell.isEmpty ? BojiColor.textPrimary.opacity(0.1) : BojiColor.inkPrimary)
                            .frame(height: 12)
                    }
                }
                .accessibilityHidden(true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.bojiTap)
    }

    /// 7 格周条：练的天墨色，休息浅灰；选中那天下面一条短横线。
    private var weekStrip: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("一周")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(BojiColor.textPrimary)
            HStack(spacing: 6) {
                ForEach(0..<7, id: \.self) { index in
                    let day = days[index]
                    let active = !day.movements.isEmpty
                    let selected = focusedDay == index
                    Button {
                        BojiHaptics.selection()
                        withAnimation(.snappy(duration: 0.22)) { focusedDay = index }
                    } label: {
                        VStack(spacing: 6) {
                            Text(shortWeekdays[index])
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(active ? BojiColor.invertedInk.opacity(0.7) : BojiColor.textTertiary)
                            Text(active ? String(dayFocus(day).prefix(2)) : "休")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(active ? BojiColor.invertedInk : BojiColor.textSecondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                        .frame(maxWidth: .infinity, minHeight: 62)
                        .background(active ? BojiColor.inkPrimary : BojiColor.subtleSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(alignment: .bottom) {
                            Capsule()
                                .fill(BojiColor.textPrimary)
                                .frame(width: 16, height: 3)
                                .offset(y: 9)
                                .opacity(selected ? 1 : 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.bojiTap)
                    .accessibilityLabel(weekdays[index] + (active ? dayFocus(day) : "休息"))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.bottom, 8)
        }
    }

    private func dayFocus(_ day: ManualPlanDay) -> String {
        if !day.title.isEmpty { return day.title }
        var seen: [String] = []
        for m in day.movements where !m.muscle.isEmpty && !seen.contains(m.muscle) { seen.append(m.muscle) }
        return seen.isEmpty ? "训练" : seen.prefix(2).joined(separator: "、")
    }

    /// 选中那天：部位 + 动作清单 + 三个按钮。
    private var focusedDayCard: some View {
        let index = focusedDay
        let day = days[index]
        let isRest = day.movements.isEmpty
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(weekdays[index])
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(BojiColor.textSecondary)
                Text(isRest ? "休息" : dayFocus(day))
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if !isRest {
                    Text("\(day.movements.count) 个动作")
                        .font(.system(size: 13))
                        .foregroundStyle(BojiColor.textSecondary)
                }
            }
            if !isRest {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(day.movements.prefix(6)) { movement in
                        HStack {
                            Text(movement.name)
                                .font(.system(size: 15))
                                .foregroundStyle(BojiColor.textPrimary)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            Text(BojiPackMovementTuner.summary(movement))
                                .font(.system(size: 13).monospacedDigit())
                                .foregroundStyle(BojiColor.textSecondary)
                                .lineLimit(1)
                        }
                    }
                    if day.movements.count > 6 {
                        Text("还有 \(day.movements.count - 6) 个")
                            .font(.system(size: 13))
                            .foregroundStyle(BojiColor.textTertiary)
                    }
                }
            }
            HStack(spacing: 8) {
                dayAction("选训练包", symbol: "square.stack.3d.up") { packPickerDayIndex = index }
                dayAction(isRest ? "挑动作" : "编辑动作", symbol: "slider.horizontal.3") { editingDayIndex = index }
                if !isRest {
                    dayAction("设为休息", symbol: "moon.zzz") {
                        withAnimation(.bojiFluid) { days[index] = ManualPlanDay() }
                    }
                } else {
                    Menu {
                        ForEach((0..<7).filter { $0 != index && !days[$0].movements.isEmpty }, id: \.self) { source in
                            Button("和\(weekdays[source])一样") {
                                var copy = days[source]
                                for i in copy.movements.indices { copy.movements[i].id = UUID() }
                                withAnimation(.bojiFluid) { days[index] = copy }
                                BojiHaptics.tick()
                            }
                        }
                    } label: {
                        dayActionLabel("照搬", symbol: "doc.on.doc")
                    }
                    .disabled(trainingDayCount == 0)
                }
            }
        }
        .padding(16)
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .animation(.snappy(duration: 0.22), value: focusedDay)
    }

    private func dayAction(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button {
            BojiHaptics.tick()
            action()
        } label: {
            dayActionLabel(title, symbol: symbol)
        }
        .buttonStyle(.bojiTap)
    }

    private func dayActionLabel(_ title: String, symbol: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
            Text(title).font(.system(size: 13, weight: .semibold))
        }
        .foregroundStyle(BojiColor.textPrimary)
        .frame(maxWidth: .infinity, minHeight: 38)
        .background(BojiColor.subtleSurface, in: Capsule())
        .contentShape(Capsule())
    }

    private struct DayIndexRoute: Identifiable {
        let index: Int
        var id: Int { index }
    }

    private enum QuickSplitKind { case ppl3, upperLower4, fullBody3 }

    private func applyQuickSplit(_ kind: QuickSplitKind) {
        BojiHaptics.selection()
        let presets = allPacks
        func packMatching(_ keyword: String) -> ManualPlanDay {
            if let found = presets.first(where: { $0.draft.title.contains(keyword) || ($0.draft.planIntent ?? "").contains(keyword) }) {
                return BojiPlanPackEngine.planDay(from: found)
            }
            return ManualPlanDay()
        }
        var next = Array(repeating: ManualPlanDay(), count: 7)
        switch kind {
        case .ppl3:
            next[0] = packMatching("胸")
            next[2] = packMatching("背")
            next[4] = packMatching("腿")
        case .upperLower4:
            next[0] = packMatching("胸")
            next[1] = packMatching("腿")
            next[3] = packMatching("背")
            next[4] = packMatching("肩")
        case .fullBody3:
            next[0] = packMatching("全身")
            next[2] = packMatching("全身")
            next[4] = packMatching("全身")
        }
        withAnimation(.bojiFluid) { days = next }
    }

    /// 保存前最终 4 周可视化日历网格预览
    private var weeklyCalendarPreviewSheet: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    BojiGlassCard(radius: 22, padding: 16) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "我的每周训练" : title)
                                .font(.title3.weight(.bold))
                            Text("\(ClubDates.label(start, format: "M月d日"))开始，每周 \(trainingDayCount) 练" + (repeats ? "，之后每周自动续上" : "，4 周后结束"))
                                .font(.caption)
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                    }

                    BojiGlassCard(radius: 22, padding: 14) {
                        VStack(spacing: 10) {
                            HStack(spacing: 6) {
                                ForEach(shortWeekdays, id: \.self) { w in
                                    Text("周\(w)")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(BojiColor.textTertiary)
                                        .frame(maxWidth: .infinity)
                                }
                            }
                            let leadingOffset = WeeklyPlanRules130.index(start)
                            let totalSlots = leadingOffset + 28
                            let rows = Int(ceil(Double(totalSlots) / 7.0))
                            ForEach(0..<rows, id: \.self) { row in
                                HStack(spacing: 6) {
                                    ForEach(0..<7, id: \.self) { col in
                                        let slot = row * 7 + col
                                        let offset = slot - leadingOffset
                                        if offset >= 0 && offset < 28,
                                           let date = ClubDates.calendar.date(byAdding: .day, value: offset, to: start) {
                                            let d = days[WeeklyPlanRules130.index(date)]
                                            let active = !d.movements.isEmpty
                                            VStack(spacing: 3) {
                                                Text("\(ClubDates.calendar.component(.day, from: date))")
                                                    .font(.system(size: 13, weight: active ? .bold : .medium, design: .rounded).monospacedDigit())
                                                    .foregroundStyle(active ? BojiColor.invertedInk : BojiColor.textSecondary)
                                                Text(active ? String((d.title.isEmpty ? "训练" : d.title).prefix(2)) : "休")
                                                    .font(.system(size: 9, weight: .semibold))
                                                    .foregroundStyle(active ? BojiColor.invertedInk.opacity(0.85) : BojiColor.textTertiary)
                                                    .lineLimit(1)
                                            }
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 7)
                                            .background(
                                                active ? BojiColor.inkPrimary : BojiColor.subtleSurface,
                                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            )
                                        } else {
                                            Color.clear.frame(maxWidth: .infinity, minHeight: 42)
                                        }
                                    }
                                }
                            }
                        }
                    }

                    if let error {
                        Text(error).font(.caption).foregroundStyle(.red)
                    }
                }
                .padding(16)
            }
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle(savedPreview ? "已排好" : "4 周日历")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { showCalendarPreview = false }
                }
            }

        }
    }

    private func preserveDraft() {
        guard loaded, !committed, let owner, owner == store.editingAccountID else { return }
        do { try WeeklyPlanDraftStore130.save(.init(days: days, start: start, title: title, repeats: repeats, identity: identity), owner: owner, template: initialTemplate?.id) }
        catch { self.error = "草稿尚未保存，请保持此页并重试。" }
    }

    private func prepare() {
        guard owner == store.editingAccountID else { return }
        if let problem = draft.validation() { error = problem; return }
        baseline = Dictionary(uniqueKeysWithValues: (0..<28).compactMap { offset in draft.dateKey(offset: offset).map { ($0, store.state.days[$0] ?? DayLog()) } })
        conflictDates = baseline.keys.filter { key in
            let day = baseline[key] ?? DayLog()
            return (!day.exercises.isEmpty || day.planCycle != nil) && !PlanAdoptionRules.isProtected(day)
        }.sorted()
        if conflictDates.isEmpty { commit() } else { conflict = true }
    }

    private func commit() {
        guard owner == store.editingAccountID else { return }
        guard store.saveWeeklyPlan130(draft: draft, weekdays: days, repeats: repeats, baseline: baseline, replacing: initialTemplate?.id) else {
            error = store.takeMessage(); return
        }
        committed = true
        if let owner { WeeklyPlanDraftStore130.remove(owner: owner, template: initialTemplate?.id) }
        BojiHaptics.success()
        savedPreview = true
        showCalendarPreview = true
    }
}

struct WeeklyDayEditorView: View {
    @Binding var day: ManualPlanDay
    let title: String
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var library = false
    @State private var showPacks = false
    @State private var selection: [LibraryExercise] = []

    private var totalSets: Int {
        day.movements.reduce(0) { $0 + max(1, $1.count) }
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 14) {
                // 1. 当日主题与状态卡
                BojiGlassCard(radius: 20, padding: 16) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Label(day.movements.isEmpty ? "当前为休息日" : "训练日  \(day.movements.count) 个动作  \(totalSets) 组", systemImage: day.movements.isEmpty ? "moon.zzz.fill" : "figure.strengthtraining.traditional")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(day.movements.isEmpty ? BojiColor.textSecondary : BojiColor.emerald)
                            Spacer()
                            if !day.movements.isEmpty {
                                Button(role: .destructive) {
                                    BojiHaptics.tick()
                                    withAnimation(.snappy) { day = ManualPlanDay() }
                                } label: {
                                    Text("改为休息日")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.red)
                                }
                                .buttonStyle(.bojiTap)
                            }
                        }

                        TextField("输入当日训练主题（例如：推胸与肩、下肢力量）", text: $day.title)
                            .font(.body.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(BojiColor.subtleSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }

                // 2. 快捷操作条：从动作库添加 / 套用训练包
                HStack(spacing: 10) {
                    Button {
                        BojiHaptics.tick()
                        selection = []
                        library = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "plus.circle.fill")
                            Text("添加动作")
                        }
                    }
                    .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .regular, fillsWidth: true))
                    .disabled(day.movements.count >= 30)

                    Button {
                        BojiHaptics.tick()
                        showPacks = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "square.stack.3d.up")
                            Text("套用训练包")
                        }
                    }
                    .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .regular, fillsWidth: true))
                }

                // 3. 动作明细列表
                if day.movements.isEmpty {
                    BojiGlassCard(radius: 20, padding: 24) {
                        VStack(spacing: 8) {
                            Image(systemName: "moon.stars")
                                .font(.system(size: 28))
                                .foregroundStyle(BojiColor.textTertiary)
                            Text("这一天目前安排为休息日")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(BojiColor.textPrimary)
                            Text("点击上方「添加动作」或直接「套用训练包」，修改会实时同步回周计划。")
                                .font(.caption)
                                .foregroundStyle(BojiColor.textSecondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                    }
                } else {
                    ForEach(Array($day.movements.enumerated()), id: \.element.id) { idx, $movement in
                        BojiGlassCard(radius: 20, padding: 14) {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text("动作 \(idx + 1)")
                                        .font(.caption2.weight(.bold).monospacedDigit())
                                        .foregroundStyle(BojiColor.textTertiary)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2.5)
                                        .background(BojiColor.subtleSurface, in: Capsule())
                                    if !movement.muscle.isEmpty {
                                        Text(movement.muscle)
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(BojiColor.textSecondary)
                                    }
                                    Spacer()
                                }
                                ManualMovementEditor(
                                    movement: $movement,
                                    moveUp: {
                                        BojiHaptics.tick()
                                        withAnimation(.snappy) { move(movement.id, by: -1) }
                                    },
                                    moveDown: {
                                        BojiHaptics.tick()
                                        withAnimation(.snappy) { move(movement.id, by: 1) }
                                    },
                                    remove: {
                                        BojiHaptics.tick()
                                        withAnimation(.snappy) { day.movements.removeAll { $0.id == movement.id } }
                                    }
                                )
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 36)
        }
        .background(Color.appBackground.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("完成") {
                    BojiHaptics.success()
                    dismiss()
                }
                .fontWeight(.semibold)
            }
        }
        .sheet(isPresented: $showPacks) {
            NavigationStack {
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 12) {
                        let packs = store.syncedPlanTemplates().filter { BojiPlanPackEngine.isPack($0) }
                        if packs.isEmpty {
                            Text("还没有可用的训练包，可以先在训练页创建一个。")
                                .font(.subheadline)
                                .foregroundStyle(BojiColor.textSecondary)
                                .padding(.top, 40)
                        } else {
                            ForEach(packs) { pack in
                                let moves = BojiPlanPackEngine.movements(from: pack)
                                Button {
                                    day = BojiPlanPackEngine.planDay(from: pack)
                                    showPacks = false
                                    BojiHaptics.success()
                                } label: {
                                    HStack(spacing: 12) {
                                        VStack(alignment: .leading, spacing: 5) {
                                            HStack(spacing: 6) {
                                                Text(pack.draft.title)
                                                    .font(.subheadline.weight(.bold))
                                                    .foregroundStyle(BojiColor.textPrimary)
                                                if BojiPlanPackEngine.isPreset(pack) {
                                                    Text("精选")
                                                        .font(.system(size: 11, weight: .bold))
                                                        .foregroundStyle(BojiColor.emerald)
                                                        .padding(.horizontal, 6)
                                                        .padding(.vertical, 2)
                                                        .background(BojiColor.emerald.opacity(0.12), in: Capsule())
                                                }
                                            }
                                            Text("\(BojiPlanPackEngine.muscleParts(pack.draft.planIntent ?? "综合").joined(separator: "、"))，\(moves.count) 个动作")
                                                .font(.caption)
                                                .foregroundStyle(BojiColor.textSecondary)
                                            if !moves.isEmpty {
                                                Text(moves.prefix(3).map(\.name).joined(separator: " / "))
                                                    .font(.caption2)
                                                    .foregroundStyle(BojiColor.textTertiary)
                                                    .lineLimit(1)
                                            }
                                        }
                                        Spacer()
                                        Text("套用")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(BojiColor.invertedInk)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 6)
                                            .bojiProminentGlass(in: Capsule(), interactive: true)
                                    }
                                    .padding(14)
                                    .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: ListMetrics.cardCornerRadius, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(BojiColor.borderHairline, lineWidth: 0.6))
                                }
                                .buttonStyle(.bojiTap)
                            }
                        }
                    }
                    .padding(16)
                }
                .background(Color.appBackground.ignoresSafeArea())
                .navigationTitle("选择训练包填入")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { showPacks = false }
                    }
                }
                .clubKeyboardDone()
            }
            .presentationDetents([.medium, .large])
        }
        .fullScreenCover(isPresented: $library) {
            NavigationStack {
                ExerciseLibraryView(date: Date(), selectionAction: { item in
                    BojiHaptics.light()
                    if let index = selection.firstIndex(where: { $0.id == item.id }) { selection.remove(at: index) }
                    else if selection.count + day.movements.count < 30 { selection.append(item) }
                }, selectedIDs: Set(selection.map(\.id)), added: {})
                .navigationTitle("选择动作")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { library = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(selection.isEmpty ? "完成" : "添加 \(selection.count) 个") { add() }
                            .disabled(selection.isEmpty)
                    }
                }
            }
        }
    }

    private func move(_ id: UUID, by offset: Int) {
        guard let i = day.movements.firstIndex(where: { $0.id == id }), day.movements.indices.contains(i + offset) else { return }
        day.movements.swapAt(i, i + offset)
    }

    private func add() {
        for item in selection {
            let sets = item.customID.flatMap { id in store.customExercises.first(where: { $0.id == id })?.exercise().sets }
                ?? ExerciseMeasurement.initialSets(name: item.displayName, query: item.name, recordingUnit: item.suggestedRecordingUnit, trainingType: item.trainingTypeZH)
            let first = sets.first ?? TrainingSet()
            day.movements.append(ManualPlanMovement(name: item.displayName, muscle: item.muscleLabel, query: item.customID == nil ? item.name : nil, libraryID: item.customID == nil ? item.id : nil, customID: item.customID, unit: first.durationSeconds == nil ? "次" : "秒", count: sets.count, weight: first.weight, reps: first.reps, seconds: first.durationSeconds ?? 30))
        }
        day.placeholder = nil; library = false
    }
}

// MARK: - Numeric Entry Controls & Guides

struct ClubNumericKeypad: View {
    @Binding var value: String
    var decimal: Bool
    var next: (() -> Void)?
    var body: some View {
        VStack(spacing: 8) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(["1","2","3","4","5","6","7","8","9",".","0","⌫"], id: \.self) { key in
                    Button {
                        BojiHaptics.tick()
                        if key == "⌫" { if !value.isEmpty { value.removeLast() } }
                        else if key == "." { if decimal && !value.contains(".") { value += value.isEmpty ? "0." : "." } }
                        else if value.count < 8 { value += key }
                    } label: { Text(key).font(.title2.monospacedDigit()).frame(maxWidth: .infinity, minHeight: 46) }
                    .buttonStyle(.bordered).tint(.primary)
                    .disabled(key == "." && !decimal)
                    .accessibilityLabel(key == "⌫" ? "删除一位" : key == "." ? "小数点" : key)
                }
            }
            if let next {
                Button("下一项", action: next)
                    .buttonStyle(BojiButtonStyle(kind: .primary))
            }
        }.padding(.vertical, 8)
    }
}

struct ClubNumericField: View {
    @Binding var value: String
    let placeholder: String
    let decimal: Bool
    let selected: Bool
    let select: () -> Void
    var body: some View {
        Button(action: select) {
            Text(value.isEmpty ? placeholder : value)
                .font(.title3.monospacedDigit())
                .foregroundStyle(value.isEmpty ? .secondary : .primary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .padding(.horizontal, 8)
                .background(selected ? Color.primary.opacity(0.10) : BojiColor.inputSurface, in: RoundedRectangle(cornerRadius: 10))
                .overlay {
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(selected ? Color.primary.opacity(0.4) : Color.clear, lineWidth: 1)
                }
        }
        .buttonStyle(.bojiTap)
        .accessibilityRepresentation { TextField(placeholder, text: $value).keyboardType(decimal ? .decimalPad : .numberPad) }
    }
}

struct ClubInlineGuide: View {
    let step: String
    let message: String
    @EnvironmentObject private var store: AppStore
    @State private var hidden = false
    /// BUILD182 #7：「已完成」标记只在页面出现时读一次。原来做完第一组就标记完成，引导条当场消失，
    /// 下面所有动作卡一起往上跳一下；现在本次停留期间保持不动，下次进来才不再显示。
    @State private var seenAtAppear: Bool?
    private func seen(_ owner: Int) -> Bool { UserDefaults.standard.bool(forKey: "club.guide123.\(owner).\(step)") }
    var body: some View {
        Group {
            if let owner = store.editingAccountID, !hidden, !(seenAtAppear ?? seen(owner)) {
                HStack(alignment: .center, spacing: 8) {
                    Image(systemName: "hand.point.up.left")
                    Text(message).font(.footnote).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("知道了") { UserDefaults.standard.set(true, forKey: "club.guide123.\(owner).\(step)"); hidden = true }
                        .font(.caption.weight(.medium))
                        .frame(minHeight: 36)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .clubGlassEffect(in: RoundedRectangle(cornerRadius: ListMetrics.cardCornerRadius, style: .continuous))
                .onAppear {
                    if seenAtAppear == nil { seenAtAppear = seen(owner) }
                }
            }
        }
    }
    static func complete(_ step: String, owner: Int?) {
        if let owner { UserDefaults.standard.set(true, forKey: "club.guide123.\(owner).\(step)") }
    }
}

struct PlanMissingConditions131: View {
    var onReady: () -> Void
    @EnvironmentObject private var account: AccountService
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var editor = ProfileFactsEditor()
    @State private var editing: ProfileFactEditTarget?
    @State private var owner: Int?
    @State private var loading = true
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(store.state.profile.canPrepareTrainingPlan ? "训练条件已齐全，可以制定计划。" : "补充以下项目即可制定计划，已有资料会保留。")
                    ForEach(store.state.profile.missingPlanFields131, id: \.self) { field in
                        Button {
                            guard let revision = editor.facts?.revision else { return }
                            editing = .init(field: field, value: editor.facts?.facts[field.apiKey]?.value, revision: revision)
                        } label: {
                            HStack { Text(field.title); Spacer(); Text("补充").foregroundStyle(.secondary); Image(systemName: "chevron.right").font(.caption) }
                        }.foregroundStyle(.primary).disabled(editor.facts == nil || editor.busy)
                    }
                    if !loading && !store.state.profile.canPrepareTrainingPlan && store.state.profile.missingPlanFields131.isEmpty {
                        Button("刷新资料状态") { Task { await reload() } }
                            .foregroundStyle(.primary)
                    }
                }
                if let error = editor.error { Section { Text(error); Button("重新读取") { Task { await reload() } } } }
                if loading { ProgressView("正在读取资料…") }
            }.clubSettingsListChrome()
            .navigationTitle("补充训练条件").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("稍后") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("继续生成") { guard owner == store.editingAccountID else { return }; dismiss(); onReady() }
                        .disabled(loading || !store.state.profile.canPrepareTrainingPlan)
                }
            }
            .task { owner = store.editingAccountID; await reload() }
            .bojiOnChange(of: store.editingAccountID) { _, value in if value != owner { dismiss() } }
            .sheet(item: $editing) { target in
                ProfileFactEditView(target: target, editor: editor, account: account) { Task { await reload() } }
            }
        }
    }
    private func reload() async {
        loading = true; defer { loading = false }
        await editor.load(account: account)
        guard owner == store.editingAccountID, owner == account.user?.id, let document = editor.facts else { return }
        store.applyV2ProfileFacts(document.facts.mapValues(\.value), meta: document.facts.mapValues {
            ProfileFactMeta(sourceKind: $0.sourceKind ?? "legacy_recorded", confirmedAt: nil, revision: document.revision)
        })
    }
}

#if DEBUG
enum BojiAuditFixtures {
    static let libraryExercise = LibraryExercise(id: "0025", name: "dumbbell bench press", bodyPart: "chest", equipment: "dumbbell", target: "pectorals", muscleGroup: "胸", secondaryMuscles: ["肱三头肌"], imageURL: nil, gifURL: nil, nameZH: "哑铃卧推")
    static func sessions(date: Date) -> [AIPlanSession] {
        [AIPlanSession(date: ClubDates.key(date), label: "上肢力量", exercises: [AIPlanExercise(name: "哑铃卧推", muscle: "胸", sets: (0..<3).map { _ in AIPlanSet(weight: 20, reps: 10) }, library_query: nil, library_id: "0025")])]
    }
    static func review(date: Date) -> WeeklyReview {
        WeeklyReview(id: UUID(uuidString: "00000000-0000-0000-0000-000000000099")!, date: ClubDates.key(date), status: "succeeded", result: WeeklyResult(kind: "weekly", summary: "训练记录正在建立，先保持当前节奏。", training: "本周已确认一次训练；单次样本不足以判断长期力量变化。", nutrition: "餐次记录仍不完整，暂不评价全天营养。", recovery: "结合实际疲劳感安排恢复，避免把未记录误当作未休息。", appearance: "没有用于比较的体态照片。", photoFeedback: [], decision: "保持", reason: "已有数据不足以支持大幅调整。", notes: ["本页为本地审计样本，不是个人训练建议。"], sessions: sessions(date: date)))
    }
    static func report(date: Date) -> AILocalJob {
        AILocalJob(id: "audit-daily-report", digest: "audit", request: AIRequest(id: "audit-daily-report", kind: "report", date: ClubDates.key(date), payload: [:]), status: "succeeded", result: AIResult(kind: "report", notes: ["本地审计样本"], summary: "训练已经确认，下一步是补齐今天的餐次记录。", training: "已确认的数据来自实际完成组，不把计划组计算为完成。", nutrition: "只汇总已保存的一餐或多餐；记录不完整时，不评价全天摄入。", recovery: "按实际疲劳与日程安排恢复。样本不足时继续记录。"))
    }
    static func version(date: Date) -> ClubPlanVersion {
        ClubPlanVersion(id: "audit-plan-version", recordedAt: date, source: "manual", title: "上肢力量计划", start: ClubDates.key(date), duration: 7, sessions: sessions(date: date), requestedProfile: MemberProfile(), adoptedProfile: MemberProfile(), nutrition: .estimate(MemberProfile()), previousIDs: [], scopeDates: [ClubDates.key(date)], retainedDates: [])
    }
    static func phase(date: Date) -> PhaseReport {
        PhaseReport(id: "audit-phase", start: ClubDates.key(date.addingTimeInterval(-27*86400)), end: ClubDates.key(date), generatedAt: date, daysCovered: 12, daysTotal: 28, trainingDaysPlanned: 12, trainingDaysCompleted: 8, confirmedSets: 64, measuredDays: 4, weightFirstKg: 71.1, weightLastKg: 70, trends: [], plateauNote: nil, hasPreviousPhase: false, summary: "本地审计样本：训练节奏已建立，继续积累可比记录。", notes: ["此数据仅用于页面布局审计，不代表当前会员记录。"])
    }
}

struct BojiAuditHost: View {
    let initialScreen: String
    @EnvironmentObject private var ai: AIService
    @EnvironmentObject private var weekly: WeeklyReviewService
    @EnvironmentObject private var store: AppStore

    var body: some View {
        switch initialScreen {
        case "daily_report_reader":
            if let jobID = ai.jobs.first(where: { $0.request.kind == "report" && $0.status == "succeeded" })?.id {
                NavigationStack {
                    AIReportReaderView(jobID: jobID)
                }
            } else {
                DailyReportPage(dateKey: ClubDates.key(Date()))
            }
        case "weekly_review_reader":
            if let review = WeeklyVersions.visible(days: store.state.days, local: weekly.reviews, deletedJobIDs: []).first {
                NavigationStack {
                    WeeklyReviewHistoryDetail(review: review)
                }
            } else {
                WeeklyReportPage(weekEndingKey: ClubDates.key(WeeklyReportWindow.previous().end))
            }
        case "run_launch":
            BojiRunLaunchSheet(targetDate: Date())
        case "run_summary":
            BojiRunSummaryAuditWrapper()
        case "records_running":
            BojiRecordsRunningAuditWrapper()
        case "clean_cardio":
            BojiCleanCardioAuditWrapper()
        default:
            BojiStudioRoot(
                selectedDate: .constant(Date()),
                calendarExpanded: .constant(false),
                trainingScrollAnchor: .constant(nil),
                recordsCategory: .constant("训练"),
                tab: .constant(.home),
                activeWorkout: nil,
                onStartToday: {},
                onOpenWorkout: {},
                onResumeWorkout: {},
                onRecordMeal: { _, _ in },
                onOpenBody: {}
            )
        }
    }
}

private struct BojiRunSummaryAuditWrapper: View {
    @EnvironmentObject private var store: AppStore
    @State private var record: BojiRunRecord?

    var body: some View {
        Group {
            if let record {
                BojiRunSummaryView(record: record)
            } else {
                ProgressView()
                    .onAppear {
                        let rec = BojiRunEngine.shared.seedAuditPreviewRun(store: store)
                        _ = store.commitCompletedRunRecord(rec, on: Date())
                        record = rec
                    }
            }
        }
    }
}

private struct BojiRecordsRunningAuditWrapper: View {
    @EnvironmentObject private var store: AppStore
    @State private var seeded = false

    var body: some View {
        NavigationStack {
            BojiRecordsDashboard(category: .constant("训练"), onRecordMeal: { _ in }, onOpenBody: {})
        }
        .onAppear {
            guard !seeded else { return }
            seeded = true
            let r1 = BojiRunEngine.shared.seedAuditPreviewRun(store: store, date: Date())
            _ = store.commitCompletedRunRecord(r1, on: Date())
            var r2 = r1
            r2.id = UUID(uuidString: "00000000-0000-4000-8000-000000000315")!
            r2.dateKey = ClubDates.key(Date().addingTimeInterval(-2 * 86400))
            r2.exerciseName = "室内跑步机 3K"
            r2.mode = .treadmill
            r2.distanceKM = 3.15
            r2.durationSeconds = 980
            r2.avgPaceSeconds = 311
            BojiRunTrackStore.shared.saveRecord(r2)
        }
    }
}

private struct BojiCleanCardioAuditWrapper: View {
    @EnvironmentObject private var store: AppStore
    @State private var selectedDate = Date()
    @State private var ready = false

    var body: some View {
        Group {
            if ready {
                NavigationStack {
                    WorkoutView(selectedDate: $selectedDate)
                }
            } else {
                ProgressView()
                    .onAppear {
                        for ex in store.log(for: selectedDate).exercises {
                            _ = store.removeExercise(ex.id, on: selectedDate)
                        }
                        let r1 = BojiRunEngine.shared.seedAuditPreviewRun(store: store, date: selectedDate)
                        _ = store.commitCompletedRunRecord(r1, on: selectedDate)
                        _ = store.addQuickCardioExercise(name: "动感单车 / 骑行", minutes: 20, on: selectedDate)
                        ready = true
                    }
            }
        }
    }
}
#endif


enum BojiDiagnosticsClock {
    static let iso = ISO8601DateFormatter()
}

/// 统一降采样图片缓存管线（NSCache + ImageIO 硬件降采样）。
/// 避免直接 `UIImage(contentsOfFile:)` 把 1200 万像素拍照原图全尺寸解码进主线程内存，
/// 同时为饮食时间轴、日报海报、分享页提供 0ms 内存热命中与低内存自动释放。
final class BojiImagePipeline: @unchecked Sendable {
    static let shared = BojiImagePipeline()

    private let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 180
        c.totalCostLimit = 40 * 1024 * 1024 // 40 MB 软上限
        return c
    }()

    private init() {
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.cache.removeAllObjects()
        }
    }

    private func cacheKey(url: URL, maxPixelSize: Int) -> NSString {
        let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970) ?? 0
        return "\(url.path)#\(maxPixelSize)#\(Int(mtime))" as NSString
    }

    func cachedThumbnail(at url: URL, maxPixelSize: CGFloat) -> UIImage? {
        cache.object(forKey: cacheKey(url: url, maxPixelSize: max(32, Int(maxPixelSize.rounded()))))
    }

    func thumbnailSync(at url: URL, maxPixelSize: CGFloat) -> UIImage? {
        let px = max(32, Int(maxPixelSize.rounded()))
        let key = cacheKey(url: url, maxPixelSize: px)
        if let hit = cache.object(forKey: key) { return hit }
        let sourceOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOpts as CFDictionary) else {
            return nil
        }
        let thumbOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: px
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary) else {
            return nil
        }
        let image = UIImage(cgImage: cg)
        let cost = cg.bytesPerRow * cg.height
        cache.setObject(image, forKey: key, cost: cost)
        return image
    }

    func thumbnail(at url: URL, maxPixelSize: CGFloat) async -> UIImage? {
        if let hit = cachedThumbnail(at: url, maxPixelSize: maxPixelSize) {
            return hit
        }
        return await Task.detached(priority: .utility) { [self] in
            self.thumbnailSync(at: url, maxPixelSize: maxPixelSize)
        }.value
    }

    func clearCache() {
        cache.removeAllObjects()
    }
}

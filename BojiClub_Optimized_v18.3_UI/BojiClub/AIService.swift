import Foundation
import Combine
import CryptoKit

extension DietSchedule218 {
    @MainActor func reportFacts218(on date: Date) -> [String: JSONValue] {
        var facts: [String: JSONValue] = [:]
        if let total = days[ClubDates.key(date)]?.diet218?.total, total > 0 {
            facts["water_ml"] = .number(Double(total))
        }
        let target = plan(date).goal
        if target > 0 { facts["goal_ml"] = .number(Double(target)) }
        if let active = slot(date) {
            facts["start_minute"] = .number(Double(active.start))
            facts["end_minute"] = .number(Double(active.end))
        }
        return facts
    }
}

enum JSONValue: Codable, Equatable {
    case string(String), number(Double), bool(Bool), object([String: JSONValue]), array([JSONValue]), null
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([String: JSONValue].self) { self = .object(v) }
        else { self = .array(try c.decode([JSONValue].self)) }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .bool(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .null: try c.encodeNil()
        }
    }
    var object: [String: JSONValue]? { if case .object(let value) = self { return value }; return nil }
    var array: [JSONValue]? { if case .array(let value) = self { return value }; return nil }
    var string: String? { if case .string(let v) = self { return v }; return nil }
    static func encode<T: Encodable>(_ value: T) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(value))
    }
}

struct AIInput: Codable, Equatable {
    var kind: String
    var date: String
    var payload: [String: JSONValue]
}

struct AIRequest: Codable, Equatable {
    var id: String
    var kind: String
    var date: String
    var payload: [String: JSONValue]
    /// Server-owned onboarding binding. The purpose itself is derived server-side.
    var onboardingSessionID: String? = nil
    var contextSource: JSONValue? = nil
    enum CodingKeys: String, CodingKey {
        case id, kind, date, payload
        case onboardingSessionID = "onboarding_session_id"
        case contextSource = "context_source"
    }
}

struct AIPlanSet: Codable, Equatable { var weight: Double?; var reps: Int; var durationSeconds: Int? = nil
    var repetitionLabel: String { durationSeconds.map { "\($0) 秒" } ?? "\(reps) 次" }
}
struct AIPlanExercise: Codable, Equatable { var name: String; var muscle: String; var sets: [AIPlanSet]; var library_query: String?; var library_id: String? = nil; var custom_id: UUID? = nil; var custom_unit: String? = nil; var rest_seconds: Int? = nil }
extension AIPlanExercise {
    var displayName: String { custom_id != nil ? name : ExerciseNames.display(name, id: library_id, query: library_query) }
    /// 和 Exercise 共用同一个分类器，计划页不再自己按部位猜。
    var isCardioExercise: Bool {
        BojiExerciseClassifier.isCardioIdentity(libraryID: library_id, name: displayName, muscle: muscle)
    }

    /// 计划页一行摘要。有氧给总时长，力量给组数 × 次数，
    /// 不再让有氧动作也显示成「3 组 · 10 次」。
    var summaryLine: String {
        guard isCardioExercise else {
            return "\(muscle)  \(sets.count) 组  \(sets.first?.repetitionLabel ?? "10次")"
        }
        let total = sets.reduce(0) { $0 + ($1.durationSeconds ?? 0) }
        guard total > 0 else { return "\(muscle)  有氧" }
        let minutes = total / 60
        let seconds = total % 60
        let duration = seconds == 0 ? "\(minutes) 分钟" : "\(minutes)分\(seconds)秒"
        return "\(muscle)  有氧 \(duration)"
    }
}
struct AIPlanSession: Codable, Equatable { var date: String; var label: String; var exercises: [AIPlanExercise] }

struct AIPlanReason: Codable, Equatable, Identifiable {
    var id: String
    var title: String
    var basis: String
    var detail: String
}
struct AIPlanPurpose: Codable, Equatable, Identifiable {
    var date: String
    var purpose: String
    var id: String { date }
}
struct AIPlanExplanation: Codable, Equatable {
    var version: Int
    var summary: [String]
    var sections: [AIPlanReason]
    var sessions: [AIPlanPurpose]
}

struct ClubNutritionTargetProposal: Codable, Equatable {
    var caloriesMin: Double
    var caloriesMax: Double
    var proteinMin: Double
    var proteinMax: Double
    var fatMin: Double
    var fatMax: Double
    var reason: String
}

struct AIResult: Codable, Equatable {
    var coach: ClubCoachAnswer? = nil
    var kind: String
    var notes: [String]
    var title: String?
    var sessions: [AIPlanSession]?
    var name: String?
    var is_food: Bool?
    var components: [FoodComponent]?
    var consumed_fraction: Double? = nil
    var estimated: Bool?
    var calories: Double?
    var protein: Double?
    var carbs: Double?
    var fat: Double?
    var summary: String?
    var training: String?
    var nutrition: String?
    var recovery: String?
    /// 综合分析：联动今日全维数据、昨日表现、明日计划与近期趋势的全局综合评价（可选，旧报告自动降级）。
    var comprehensive: String? = nil
    var meals: [AIBatchMeal]? = nil
    var explanation: AIPlanExplanation? = nil
    var training_feedback: TrainingFeedback? = nil
    var plan_days: Int? = nil
    var plan_adjustment: AIPlanAdjustment? = nil
    // 自由计划采用时随版本保存的上下文（可选：AI/旧版本结果没有这些键）。
    var plan_description: String? = nil
    var plan_intent: String? = nil
    var plan_pattern: String? = nil
    var nutrition_proposal: ClubNutritionTargetProposal? = nil
    // 日报 v3 结构化字段（服务端新提示词输出；旧报告没有这些键，界面自动降级）。
    /// 一句 ≤16 字的标题，例如「推力日，卧推破纪录」。
    var headline: String? = nil
    /// 今日综合分 0–100（训练执行 40 + 饮食 35 + 恢复 25）。
    var score: Int? = nil
    /// 3–5 条最值得看的结论，带图标与语气。
    var highlights: [AIReportHighlight]? = nil
    /// 明天最重要的 1–3 件事，每条 ≤24 字、可执行。
    var tomorrow: [String]? = nil
    // BUILD178c：日报 v4。明日行动（带时段）、正文加粗短语、专业词通俗解释。均可选，旧报告自动降级。
    var actions: [AIReportAction]? = nil
    var emphasis: [String]? = nil
    var glossary: [AIReportTerm]? = nil
    /// BUILD178f：文献依据。服务端只允许引用内置文献库，出处与结论由服务端按编号填写，模型无法编造。
    var references: [AIReportReference]? = nil
    /// BUILD188 #10：训练后手表记组复核（`sense_review` 任务）。旧服务端 / 其它任务没有这个键。
    var sense_review: AISenseReview? = nil
    /// 日报每日总热量消耗预估（由 AI 结合基础代谢、训练与日常活动综合估算；旧报告自动忽略）。
    var daily_expenditure: AIReportExpenditure? = nil
}

struct AIReportExpenditure: Codable, Equatable {
    var total_kcal: Int
    var base_kcal: Int? = nil
    var activity_kcal: Int? = nil
    var balance_kcal: Int? = nil
    var basis: String? = nil
}

/// BUILD188 #10：大模型复核结果。服务端必须只引用请求里出现过的 set_id；客户端还会再校验一遍。
struct AISenseReview: Codable, Equatable {
    struct Issue: Codable, Equatable {
        var set_id: String
        var reason: String
        var suggested_reps: Int?
        var confidence: Double?
    }
    var issues: [Issue]
}

struct AIReportReference: Codable, Equatable, Identifiable {
    var id: String
    var title: String
    var source: String
    var finding: String
    var why: String?
}

struct AIReportAction: Codable, Equatable, Identifiable {
    var when: String
    var title: String
    var detail: String
    var id: String { when + title }
}

struct AIReportTerm: Codable, Equatable, Identifiable {
    var term: String
    var plain: String
    var id: String { term }
}

struct AIReportHighlight: Codable, Equatable, Identifiable {
    /// 取值：training / pr / nutrition / protein / recovery / sleep / weight / steps / warning
    var icon: String
    var title: String
    var detail: String
    /// good / warn / info
    var tone: String
    var id: String { icon + title }
    var symbol: String {
        switch icon {
        case "training": return "dumbbell.fill"
        case "pr": return "trophy.fill"
        case "nutrition": return "fork.knife"
        case "protein": return "fish.fill"
        case "recovery": return "heart.fill"
        case "sleep": return "bed.double.fill"
        case "weight": return "scalemass.fill"
        case "steps": return "figure.walk"
        case "warning": return "exclamationmark.triangle.fill"
        default: return "sparkles"
        }
    }
}

struct AIJobResponse: Codable {
    var id: String
    var status: String
    var result: AIResult?
    var provider: String?
    var model: String?
    var error_code: String?
    var error_message: String?
    var source_status: String? = nil
    var source_revision: String? = nil
}

struct AILocalJob: Identifiable, Codable, Equatable {
    var id: String
    var digest: String
    var request: AIRequest
    var status = "pending"
    var result: AIResult?
    var error: String?
    var provider: String?
    var model: String?
    var created = Date()
    var consumed = false
    var errorCode: String?
    /// Phase 2: server trace when the turn arrived over a durable run.
    var traceID: String? = nil
    var replacementID: String?
    var retryAfter: Date? = nil
    var quickSent215: Date? = nil
    var connectionFailures: Int? = nil
    var isWaiting: Bool { ["waiting_connection", "waiting_service"].contains(status) }
    var isTerminal: Bool { ["succeeded", "failed", "deleted", "expired", "rejected", "discarded"].contains(status) }
}

enum AIClientError: LocalizedError {
    case message(String)
    case http(Int, String?, String)
    case deferred(Int, String?, String, Date)
    var errorDescription: String? {
        switch self { case .message(let text): return text; case .http(_, _, let text): return text; case .deferred(_, _, let text, _): return text }
    }
}

struct AIRetryDecision {
    var status: String
    var code: String? = nil
    var after: Date
    var failures: Int
}

enum AIRetryPolicy {
    static func isDue(_ after: Date?, now: Date = Date()) -> Bool { after.map { $0 <= now } ?? true }

    /// 仅当系统明确处于无网/不可路由状态时判定为断网，5G 波动断流、超时或 5xx 一律归为服务端等待。
    static func isConnectivityError(_ error: Error) -> Bool {
        let ns = error as NSError
        guard ns.domain == NSURLErrorDomain else { return false }
        let offlineCodes: Set<Int> = [
            URLError.notConnectedToInternet.rawValue,
            URLError.dataNotAllowed.rawValue,
            URLError.internationalRoamingOff.rawValue
        ]
        return offlineCodes.contains(ns.code)
    }

    static func decision(_ error: Error, previousFailures: Int?, now: Date = Date()) -> AIRetryDecision {
        let failures = min(9, max(0, previousFailures ?? 0)) + 1
        let offline = isConnectivityError(error)
        let backoff = offline
            ? min(300, 30 * pow(2, Double(failures - 1)))
            : min(60, 6 * pow(2, Double(failures - 1)))
        var result = AIRetryDecision(
            status: offline ? "waiting_connection" : "waiting_service",
            after: now.addingTimeInterval(backoff),
            failures: failures
        )
        switch error {
        case AIClientError.deferred(_, let code, _, let after):
            result.after = max(now.addingTimeInterval(min(30, backoff)), after)
            result.code = code
            result.status = ["quota_exceeded", "daily_capacity"].contains(code ?? "") ? "failed" : "waiting_service"
        case AIClientError.http(let status, let code, _):
            result.code = code
            if [400, 403, 404, 409, 410, 413, 422].contains(status) || code == "input_expired" {
                result.status = code == "input_expired" ? "expired" : "rejected"
            } else {
                result.status = "waiting_service"
            }
        default:
            break
        }
        return result
    }
}

/// Background polling failures are de-duplicated per account and reason. The
/// gate is intentionally independent from user-initiated errors.
struct BackgroundRecoveryNoticeGate {
    private(set) var key: String?
    mutating func shouldPresent(accountID: Int) -> Bool {
        let next = "\(accountID)-background-recovery"
        guard key != next else { return false }
        key = next
        return true
    }
    mutating func reset() { key = nil }
}

@MainActor
final class AIService: ObservableObject {
    @Published private(set) var jobs: [AILocalJob] = [] {
        // BUILD178g：给界面层的缓存做失效判断用（不发布）。
        didSet { jobsRevision &+= 1 }
    }
    private(set) var jobsRevision = 0
    @Published private(set) var cloudChangeID = 0
    @Published var notice: String?
    /// 服务端首页洞察（§2.5/D-09）；nil = 服务端无事实或本次未取到 → 客户端本地兜底。
    @Published private(set) var homeInsight: ClubServerInsight?
    /// 后台恢复失败的非阻塞状态；不进入全局模态，同账号同原因只提示一次。
    @Published private(set) var recoveryNotice: String?
    private var recoveryGate = BackgroundRecoveryNoticeGate()
    func dismissRecoveryNotice() { recoveryNotice = nil }
    var memberAIAllowed = true
    @Published var requiresRoutingConsent = false
    var routingConsentGranted: Bool { activeAccountID != nil && cloudRoutingAllowed }
    /// 开发预览账号只产生本地确定性结果，数据不出设备，因此无需云端分析授权；
    /// 真实账号仍然必须逐账号显式同意（CloudAnalysisConsent）。
    private var cloudRoutingAllowed: Bool {
        if accountService?.isPreviewAccount == true { return true }
        return hasRoutingConsent
    }
    private var hasRoutingConsent: Bool { CloudAnalysisConsent.confirmed(accountID: activeAccountID) }
    private let jobDisk = AIJobDiskStore()
    private var storageURL: URL
    private let storageDirectory: URL
    private var activeAccountID: Int?
    private weak var accountService: AccountService?
    private var consentObservation: AnyCancellable?
    private var workers: [String: Task<Void, Never>] = [:]
    private var storageAvailable = true
    var canSyncJobs: Bool { storageAvailable }
    private var workerGeneration = UUID()
    private var retryTimer130: Task<Void, Never>?
    private var foreground130 = true
    private var refreshingMealBatchKeys: Set<String> = []
    private var pendingWorkers: [(id: String, retry: Bool)] = []
    private let maximumWorkers = 3

    private let intelligenceTransport: ((Int, String) async throws -> Data)?

    init(intelligenceTransport: ((Int, String) async throws -> Data)? = nil) {
        self.intelligenceTransport = intelligenceTransport
        storageDirectory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("BojiClub")
        storageURL = storageDirectory.appendingPathComponent("ai-tasks-v1.json")
        do {
            try FileManager.default.createDirectory(at: storageDirectory, withIntermediateDirectories: true)
            try loadCurrentJobs()
        } catch {
            storageAvailable = false
            notice = "AI 任务记录读取失败，原文件已保留。"
        }
    }

    func activateAccount(_ id: Int, account: AccountService) {
        guard activeAccountID != id else { return }
        hasMoreTaskHistory = false
        recoveryCursor = nil; recoveryBusy = false; recoveryGeneration = UUID()
        workerGeneration = UUID(); pendingWorkers.removeAll()
        workers.values.forEach { $0.cancel() }
        workers.removeAll()
        requiresRoutingConsent = false
        resetPersonalIntelligenceCache()
        activeAccountID = id
        accountService = account
        consentObservation = account.$aiConsentRevision.dropFirst().sink { [weak self] _ in
            Task { @MainActor in
                guard let self, self.activeAccountID == id else { return }
                self.objectWillChange.send()
                if self.routingConsentGranted { self.resume() }
                else { self.pause() }
            }
        }
        storageURL = storageDirectory.appendingPathComponent("ai-tasks-user-\(id)-v1.json")
        jobs = []
        storageAvailable = true
        do { try loadCurrentJobs() }
        catch { storageAvailable = false; notice = "这个账号的 AI 任务记录读取失败，原文件已保留。" }
        #if DEBUG
        if account.isPreviewAccount, ProcessInfo.processInfo.environment["BOJI_AUDIT_SCREEN"] != nil {
            jobs = [BojiAuditFixtures.report(date: Date())]
        }
        #endif
    }

    func deactivateAccount() {
        hasMoreTaskHistory = false
        recoveryCursor = nil; recoveryBusy = false; recoveryGeneration = UUID()
        consentObservation?.cancel(); consentObservation = nil
        retryTimer130?.cancel(); retryTimer130 = nil
        workerGeneration = UUID(); pendingWorkers.removeAll()
        workers.values.forEach { $0.cancel() }
        workers.removeAll()
        requiresRoutingConsent = false
        resetPersonalIntelligenceCache()
        activeAccountID = nil
        accountService = nil
        storageURL = storageDirectory.appendingPathComponent("ai-tasks-v1.json")
        jobs = []
        jobDisk.reset()
        storageAvailable = true
    }

    @discardableResult
    func eraseAccountData(_ id: Int) -> Bool {
        if activeAccountID == id { workerGeneration = UUID(); pendingWorkers.removeAll(); workers.values.forEach { $0.cancel() }; workers.removeAll() }
        let file = storageDirectory.appendingPathComponent("ai-tasks-user-\(id)-v1.json")
        do {
            let savedJobs = FileManager.default.fileExists(atPath: file.path) ? try AIJobDiskStore().load(file) : []
            for job in savedJobs { UserDefaults.standard.removeObject(forKey: "plan.preview.\(job.id)") }
            for key in UserDefaults.standard.dictionaryRepresentation().keys where key.hasPrefix("plan.preview.user-\(id).") {
                UserDefaults.standard.removeObject(forKey: key)
            }
        } catch {
            for key in UserDefaults.standard.dictionaryRepresentation().keys where key.hasPrefix("plan.preview.") { UserDefaults.standard.removeObject(forKey: key) }
        }
        AIRunResumeStore.erase(owner: id)
        AIRunPendingStore.erase(owner: id)
        do {
            for target in [file, file.appendingPathExtension("parts"), file.appendingPathExtension("legacy")] where FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
        } catch { return false }
        if activeAccountID == id {
            resetPersonalIntelligenceCache()
            jobs = []
            jobDisk.reset()
            cloudChangeID &+= 1
        }
        return true
    }

    private func loadCurrentJobs() throws {
        jobs = try jobDisk.load(storageURL)
        if !jobDisk.unreadableJobIDs.isEmpty {
            storageAvailable = false
            notice = "有 \(jobDisk.unreadableJobIDs.count) 份任务暂时无法读取，其余报告可查看。原文件已保留，云同步已暂停，避免覆盖报告。"
            return
        }
        try expirePhotoInputs()
    }

    /// Completed/failed recognition inputs need not keep full photos indefinitely.
    private func expirePhotoInputs() throws {
        let cutoff = Date().addingTimeInterval(-7 * 86400)
        let succeededCutoff = Date().addingTimeInterval(-86400)
        let previous = jobs
        var changed = false
        for index in jobs.indices where jobs[index].request.payload["image_base64"] != nil || jobs[index].request.payload["images"]?.array?.contains(where: { $0.object?["data_base64"] != nil }) == true {
            let shouldExpire = jobs[index].consumed
                || (jobs[index].status == "succeeded" && ((jobs[index].request.kind != "food" && jobs[index].request.kind != "coach") || jobs[index].created < succeededCutoff))
                || (jobs[index].isTerminal && jobs[index].created < cutoff)
            if shouldExpire {
                jobs[index].request.payload.removeValue(forKey: "image_base64")
                if let images = jobs[index].request.payload["images"]?.array {
                    jobs[index].request.payload["images"] = .array(images.map { item in
                        var fields = item.object ?? [:]; fields.removeValue(forKey: "data_base64"); return .object(fields)
                    })
                }
                changed = true
            }
        }
        if changed {
            do { try persist() } catch { jobs = previous; throw error }
        }
    }

    func job(_ id: String?) -> AILocalJob? {
        var current = id
        for _ in 0..<32 {
            guard let item = jobs.first(where: { $0.id == current }) else { return nil }
            guard let replacement = item.replacementID else { return item }
            current = replacement
        }
        return nil
    }
    func latest(kind: String, date: Date) -> AILocalJob? {
        // BUILD181：原来只对 food 校验 status，parse_plan 等类型会把 failed / expired /
        // deleted 的任务也当成「最新可用」返回，调用方（PlanView）拿失败任务 id 去做采用，
        // 导致把无效结果当有效结果使用。统一排除失败终态。
        let deadStatuses: Set<String> = ["failed", "deleted", "expired", "rejected", "discarded", "cancelled"]
        return jobs.first {
            $0.request.payload["operation"]?.string != "notes_only" && $0.result?.kind != "plan_notes"
                && !(kind == "parse_plan" && $0.digest.hasPrefix("recovered/") && $0.result == nil)
                && $0.request.kind == kind && $0.request.date == ClubDates.key(date)
                && !$0.consumed && $0.replacementID == nil
                && (kind != "food" || $0.status == "succeeded")
                && !deadStatuses.contains($0.status)
        }
    }

    var canIncludeDiet218: Bool { cloudRoutingAllowed && currentObservationDimensions.nutrition }
    private var currentObservationDimensions: ClubObservationDimensions {
        guard let owner = activeAccountID,
              let settings = try? ClubAutomationSettings.load(owner: owner) else {
            return .all
        }
        return settings.observationDimensions
    }

    func reportInput(date: Date, log sourceLog: DayLog, dietSchedule218: DietSchedule218? = nil, nutritionTarget: NutritionTarget? = nil, weightHistory: [BodyWeightPoint] = [], goalContext: ClubAIContext? = nil, allowEmpty: Bool = false, dimensions: ClubObservationDimensions? = nil, recentDays: [(date: Date, log: DayLog)] = [], tomorrowPlan: (date: Date, log: DayLog)? = nil) throws -> AIInput {
        let log = sourceLog.withoutReportPrivateHealth
        guard !ClubDates.isFuture(date) else { throw AIClientError.message("未来日期还没有实际记录，到了当天才能生成日报。") }
        guard allowEmpty || DailyReportEligibility.hasRecords(log) else { throw AIClientError.message(DailyReportEligibility.missingMessage) }
        guard log.exercises.count <= 30, log.meals.count <= 50, log.exercises.allSatisfy({ $0.sets.count <= 50 }) else {
            throw AIClientError.message("这一天的记录超过分析范围（30 个动作、每动作 50 组、50 餐），请精简重复记录后再生成。")
        }
        let dims = dimensions ?? currentObservationDimensions
        let exercises: [JSONValue] = dims.training ? log.exercises.map { exercise in
            var fields: [String: JSONValue] = ["name": .string(String(exercise.displayName.prefix(100))), "exercise_id": .string(exercise.id.uuidString.lowercased()), "session_id": exercise.workoutSessionID.map { .string($0.uuidString.lowercased()) } ?? .null, "is_cardio": .bool(exercise.isCardioExercise), "sets": .array(exercise.sets.map {
                let done = $0.validCompletion
                var obj: [String: JSONValue] = ["id": .string($0.id.uuidString.lowercased()), "weight": .number($0.weight), "reps": .number(Double($0.reps)), "completed": .bool(done), "durationSeconds": $0.durationSeconds.map { .number(Double($0)) } ?? .null]
                if let km = $0.distanceKM, km > 0 { obj["distanceKM"] = .number(km) }
                if let elev = $0.elevationGainMeters, elev > 0 { obj["elevationGainMeters"] = .number(elev) }
                if let kcal = $0.cardioCalories, kcal > 0 { obj["cardioCalories"] = .number(kcal) }
                if let spd = $0.speedKMH, spd > 0 { obj["speedKMH"] = .number(spd) }
                if let inc = $0.inclinePercent, inc > 0 { obj["inclinePercent"] = .number(inc) }
                if let m = $0.cardioMachine { obj["cardioMachine"] = .string(m) }
                // BUILD169：组类型也交给日报 / 周报分析（热身不计训练量、力竭 / 递减组占比）。
                if let kind = $0.setKind, kind != .working { obj["set_kind"] = .string(kind.rawValue) }
                if let rest = $0.actualRestSeconds, rest > 0 { obj["actual_rest_seconds"] = .number(Double(rest)) }
                if let work = $0.activeWorkSeconds, work > 0 { obj["active_work_seconds"] = .number(Double(work)) }
                if let tempo = $0.tempoSecondsPerRep, tempo > 0 { obj["tempo_s_per_rep"] = .number(tempo) }
                if let vl = $0.velocityLossRatio, vl >= 0 { obj["velocity_loss_ratio"] = .number(vl) }
                if $0.isNearFailure == true { obj["near_failure"] = .bool(true) }
                if let cons = $0.repConsistencyScore, cons > 0 { obj["rep_consistency"] = .number(cons) }
                if done { obj["record_status"] = .string("已完成") }
                return .object(obj)
            })]
            if let id = exercise.libraryID { fields["library_id"] = .string(id) }
            if let id = exercise.customExerciseID { fields["custom_id"] = .string(id.uuidString.lowercased()); fields["is_custom"] = .bool(true) }
            if exercise.effectivePerSideLoad || exercise.effectiveUnilateral { fields["weight_basis"] = .string("per_side") }
            if let unit = exercise.weightUnit { fields["weight_unit"] = .string(unit.rawValue) }
            return .object(fields)
        } : []
        let meals: [JSONValue] = dims.nutrition ? log.meals.map {
            .object(["name": .string(String($0.name.prefix(100))), "category": .string($0.category), "nutrition_known": .bool($0.hasNutrition), "estimated": .bool($0.estimated == true), "portion": .string(String(($0.portion ?? "").prefix(40))), "calories": .number($0.calories), "protein": .number($0.protein),
                     "carbs": .number($0.carbs), "fat": .number($0.fat)])
        } : []
        var payload: [String: JSONValue] = ["exercises": .array(exercises), "meals": .array(meals)]
        if dims.training, let sessions = log.workoutSessions, !sessions.isEmpty { payload["workout_sessions"] = try .encode(sessions) }
        if dims.healthRecovery, let entry = log.bodyWeight, entry.isValid {
            if let kg = entry.kilograms, (30.0...250.0).contains(kg) { payload["body_weight_kg"] = .number(kg) }
            if let fat = entry.bodyFatPercentage, (3.0...65.0).contains(fat) { payload["body_fat_percentage"] = .number(fat) }
            if let waist = entry.waistCircumferenceCM, (40.0...200.0).contains(waist) { payload["waist_circumference_cm"] = .number(waist) }
            if let recorded = entry.recordedAt { payload["body_measurement_recorded_at"] = .number(recorded.timeIntervalSinceReferenceDate) }
            if let source = entry.source { payload["body_measurement_source"] = .string(source) }
        }
        if dims.healthRecovery, !weightHistory.isEmpty {
            let cleanHistory = weightHistory.filter { (30.0...250.0).contains($0.kilograms) }
            if !cleanHistory.isEmpty {
                // BUILD178：服务端要求每天只有一条体重、当天那条与 body_weight_kg 一致；同一天多次测量（手动 + Apple 健康）只取最后一次。
                var byDay: [String: Double] = [:]
                for point in cleanHistory { byDay[ClubDates.key(point.date)] = point.kilograms }
                if case let .number(todayKG)? = payload["body_weight_kg"], byDay[ClubDates.key(date)] != nil { byDay[ClubDates.key(date)] = todayKG }
                let dayKeys = byDay.keys.filter { $0 <= ClubDates.key(date) }.sorted().suffix(30)
                payload["body_weight_history"] = .array(dayKeys.map { key in
                    .object(["date": .string(key), "kilograms": .number(byDay[key] ?? 0)])
                })
            }
        }
        // 云端 AI 已同意、「健康与手表」范围没关：把当天的 Apple 健康汇总一并交给日报 / 周报分析。
        // 同意只有一个——云端 AI 开关；服务端送模型前也会再核对一次同一个同意。
        if dims.healthRecovery, cloudRoutingAllowed, let shared = sourceLog.health?.aiSummary,
           shared.date == ClubDates.key(date), shared.hasAIData {
            payload["health"] = try .encode(shared)
        }
        let historicalTarget = log.nutritionTarget
        let target: NutritionTarget?
        if historicalTarget?.generalGuidanceOnly == true { target = historicalTarget }
        else if nutritionTarget?.generalGuidanceOnly == true { target = nutritionTarget }
        else { target = historicalTarget ?? nutritionTarget }
        if dims.nutrition, let target {
            if target.generalGuidanceOnly == true {
                payload["nutritionTarget"] = .object(["generalGuidanceOnly": .bool(true)])
            } else {
                payload["nutritionTarget"] = try .encode(target)
                // BUILD170：告诉模型目标方向（缺口/盈余/维持）与当天按方向的判断，避免对增肌用户说「超标」。
                payload["nutrition_direction"] = .string(target.direction.rawValue)
                if let planned = target.plannedBalance { payload["nutrition_planned_balance_kcal"] = .number(planned) }
                payload["nutrition_energy_status"] = .string(target.energyStatus(intake: log.calories, dayIsOver: !ClubDates.calendar.isDateInToday(date)).line)
            }
        }
        if let goalContext { payload["goal_context"] = try .encode(goalContext) }
        if dims.nutrition, cloudRoutingAllowed, let schedule = dietSchedule218 {
            let facts = schedule.reportFacts218(on: date)
            if !facts.isEmpty { payload["diet_summary218"] = .object(facts) }
        }
        payload["observation_dimensions"] = try JSONValue.encode(dims)
        payload["include_adjustment_proposals"] = .bool(dims.adjustmentProposals)
        payload["coaching_version"] = .number(1)
        // BUILD178：对应维度关闭时不发送确认标记（否则「饮食已记全」却没有餐食，服务端会判为格式错误）。
        payload["meals_complete"] = .bool(dims.nutrition && log.mealsComplete && !meals.isEmpty)
        payload["training_confirmed"] = .bool(dims.training && log.isTrainingConfirmed && !exercises.isEmpty)
        payload["analysis_version"] = .number(2)
        payload["training_feedback_version"] = .number(1)
        if let cycle = log.planCycle, cycle.dates.contains(ClubDates.key(date)) {
            payload["planned_training_day"] = .bool(cycle.plannedDates.contains(ClubDates.key(date)))
        }
        // 语义基线：生成这一刻，训练/饮食/健康/目标分别是什么样。
        // 以后判断「记录有没有变」就只比这组事实，不再比整个 payload 的哈希 ——
        // payload 每加一个字段就会让所有历史日报看起来都过期。
        // 前缀带下划线，`ClubReviewRevision.fingerprint` 会把它排掉，提交指纹不受影响。
        payload["_source_facts"] = DailyReportSourceFacts.snapshot(
            DailyReportSourceFacts.collect(
                log: log,
                target: target,
                goal: goalContext,
                dietSlot: dietSchedule218?.slot(date)
            )
        )
        // 近期上下文：前两日 + 明日安排 + 7 日节奏。
        // 日报以前只把「今天」发上去，模型自然只能就今天流水账，谈不上结合你的节奏。
        // 键名同样带下划线：补上下文不该让一份历史日报突然显示「记录已更新」。
        let allowHealthContext = dims.healthRecovery && cloudRoutingAllowed
        let manualRecentDays = recentDays.map { (date: $0.date, log: $0.log.reportLog(includeHealth: allowHealthContext)) }
        let manualTomorrow = tomorrowPlan.map { (date: $0.date, log: $0.log.withoutReportPrivateHealth) }
        if let recent = ReportRecentContext.build(recentDays: manualRecentDays, tomorrow: manualTomorrow,
                                                  target: target,
                                                  goalText: goalContext?.days.last?.profile?.goal) {
            payload["_recent_context"] = recent
        }
        // BOJI Q1.0 运动遥测摘要（下划线前缀，不改变历史日报提交指纹；供 Club AI 日报/周报识别真实末段掉速与近力竭刺激）。
        if dims.training {
            var q1TrackedSets = 0
            var q1NearFailureSets = 0
            var q1TempoSum = 0.0
            var q1TempoCount = 0
            var q1Notable: [JSONValue] = []
            for ex in log.exercises where !ex.isCardioExercise {
                let completedSets = ex.sets.filter(\.validCompletion)
                let withTempo = completedSets.compactMap(\.tempoSecondsPerRep).filter { $0 > 0 }
                let nearSets = completedSets.filter { $0.isNearFailure == true || ($0.velocityLossRatio ?? 0) >= 0.25 }
                if !withTempo.isEmpty || !nearSets.isEmpty {
                    q1TrackedSets += max(withTempo.count, nearSets.count)
                    q1NearFailureSets += nearSets.count
                    q1TempoSum += withTempo.reduce(0, +)
                    q1TempoCount += withTempo.count
                    let peakLoss = completedSets.compactMap(\.velocityLossRatio).max()
                    if let peakLoss, peakLoss >= 0.22 {
                        q1Notable.append(.object([
                            "exercise": .string(String(ex.displayName.prefix(40))),
                            "near_failure_sets": .number(Double(nearSets.count)),
                            "peak_velocity_loss_pct": .number((peakLoss * 100).rounded())
                        ]))
                    }
                }
            }
            if q1TrackedSets > 0 {
                var q1Summary: [String: JSONValue] = [
                    "model": .string(BojiQ1ModelIdentity.shortTitle),
                    "tracked_sets": .number(Double(q1TrackedSets)),
                    "near_failure_sets": .number(Double(q1NearFailureSets))
                ]
                if q1TempoCount > 0 {
                    q1Summary["avg_tempo_s_per_rep"] = .number(((q1TempoSum / Double(q1TempoCount)) * 10).rounded() / 10)
                }
                if !q1Notable.isEmpty {
                    q1Summary["notable_fatigue_exercises"] = .array(Array(q1Notable.prefix(5)))
                }
                payload["_boji_q1_telemetry"] = .object(q1Summary)
            }
        }
        return AIInput(kind: "report", date: ClubDates.key(date), payload: payload)
    }

    func matching(_ input: AIInput) -> AILocalJob? {
        guard let digest = try? digestFor(input) else { return nil }
        return jobs.first { $0.digest == digest }
    }

    func planExercisesInput(_ log: DayLog) throws -> [JSONValue] {
        guard log.exercises.count <= 30, log.exercises.allSatisfy({$0.sets.count <= 50}) else {
            throw AIClientError.message("计划超过 30 个动作或每动作 50 组，请精简后生成日报。")
        }
        return log.exercises.map { exercise in
            var fields: [String: JSONValue] = ["name":.string(String(exercise.displayName.prefix(100))),"sets":.array(exercise.sets.map {
                .object(["weight":.number($0.weight),"reps":.number(Double($0.reps)),"completed":.bool(false),"durationSeconds":$0.durationSeconds.map{.number(Double($0))} ?? .null])
            })]
            if exercise.customExerciseID != nil { fields["is_custom"] = .bool(true) }
            return .object(fields)
        }
    }

    func submit(_ input: AIInput, forceNew: Bool = false, submissionID: String? = nil, onboardingSessionID: String? = nil) throws -> String {
        guard cloudRoutingAllowed else {
            requiresRoutingConsent = true
            throw AIClientError.message("请先开启云端 AI 分析。")
        }
        if onboardingSessionID == nil, !memberAIAllowed {
            EnvelopePresenter.shared.arm(Self.memberFeature(for: input)) {}
            throw AIClientError.message("拆开这封信之后，就可以继续。")
        }
        var effectiveSubmissionID = submissionID
        if let submissionID {
            guard UUID(uuidString: submissionID) != nil else { throw AIClientError.message("任务编号不正确。") }
            if let existing = jobs.first(where: { $0.id == submissionID }) {
                // v28: Allow explicit regeneration (forceNew) or retry after failure/expiry by minting a fresh job ID.
                if forceNew || ["failed", "expired", "deleted", "rejected", "discarded"].contains(existing.status) {
                    if existing.status == "failed", let after = existing.retryAfter, after > Date() {
                        throw AIClientError.message(existing.error ?? "服务暂时繁忙，请稍后再试。")
                    }
                    effectiveSubmissionID = UUID().uuidString.lowercased()
                } else {
                    if !existing.isTerminal { launch(existing.id) }
                    return existing.id
                }
            }
        }
        if input.kind == "generate_plan", !NewPlanDateRules.isValidStart(input.date) {
            throw AIClientError.message("新训练计划请从今天或之后开始。")
        }
        if ["report", "food", "coach"].contains(input.kind), let date = ClubDates.date(fromKey: input.date), ClubDates.isFuture(date) {
            throw AIClientError.message("未来日期不能记录餐食或生成日报。")
        }
        let digest = try digestFor(input)
        if !forceNew, let previous = jobs.first(where: { $0.digest == digest && $0.replacementID == nil && !["deleted", "expired", "rejected", "discarded"].contains($0.status) }) {
            if previous.status == "failed" {
                // BUILD170：失败的同内容任务不再沿用。原来这里直接返回它的 id、什么都不发，
                // 界面又只看成功的日报，表现就是「点生成日报没反应」。现在按同样的内容新建一个任务；
                // 服务器要求稍后再试时，把原因直接抛给界面。
                if let after = previous.retryAfter, after > Date() {
                    throw AIClientError.message(previous.error ?? "服务暂时繁忙，请稍后再试。")
                }
            } else {
                if !previous.isTerminal { launch(previous.id) }
                return previous.id
            }
        }
        let id = effectiveSubmissionID ?? UUID().uuidString.lowercased()
        var payload = planExplanationInput(input).payload
        if ["food", "generate_plan", "report"].contains(input.kind) {
            payload["timeZone"] = .string(TimeZone.current.identifier)
        }
        if input.kind == "food" {
            if payload["mode"]?.string == "multiple", payload["reference_date"] == nil {
                payload["reference_date"] = .string(ClubDates.key(Date()))
            }
        }
        payload["_routing_version"] = .number(Double(CloudAnalysisConsent.routerVersion(accountID: activeAccountID)))
        var body = AIRequest(id: id, kind: input.kind, date: input.date, payload: payload)
        body.onboardingSessionID = onboardingSessionID ?? input.payload["_onboarding_session_id"]?.string
        body.contextSource = input.payload["context_source"]
        if let photo = input.payload["image_base64"]?.string {
            try expirePhotoInputs()
            let retained = jobs.reduce(0) { $0 + ($1.request.payload["image_base64"]?.string?.utf8.count ?? 0) }
            guard photo.utf8.count + retained <= 24 * 1024 * 1024 else {
                throw AIClientError.message("本机待处理照片较多，请先保存需要的识别结果，或删除不需要的任务后再拍照。")
            }
        }
        jobs.insert(AILocalJob(id: id, digest: digest, request: body), at: 0)
        do { try persist() } catch { jobs.removeAll { $0.id == id }; throw error }
        launch(id)
        return id
    }

    /// Phase 2: a completed SSE run becomes a normal local turn so every
    /// existing renderer, history rule and card router keeps working unchanged.
    /// No cloud submit happens here — the server already persisted this turn.
    func importStreamedCoach(_ completion: AIRunCompletion, input: AIInput) throws {
        if let index = jobs.firstIndex(where: { $0.id == completion.messageID }), jobs[index].status == "succeeded", jobs[index].result?.coach != nil { return }
        var payload = input.payload
        payload["_routing_version"] = .number(Double(CloudAnalysisConsent.routerVersion(accountID: activeAccountID)))
        let request = AIRequest(id: completion.messageID, kind: input.kind, date: input.date, payload: payload)
        var result = AIResult(kind: "coach", notes: [])
        result.coach = completion.coach
        let digest = (try? digestFor(input)) ?? completion.messageID
        var job = AILocalJob(id: completion.messageID, digest: digest, request: request)
        job.status = "succeeded"
        job.result = result
        job.traceID = completion.traceID
        let previous = jobs
        if let index = jobs.firstIndex(where: { $0.id == job.id }) { jobs[index] = job } else { jobs.insert(job, at: 0) }
        do { try persist() } catch { jobs = previous; throw error }
    }

    private var recoveryCursor: String?
    @Published private(set) var hasMoreTaskHistory = false
    private var recoveryBusy = false
    private var recoveryGeneration = UUID()
    struct RecoveredTask: Decodable { var id: String; var kind: String; var date: String; var status: String; var created: Double; var purpose: String? = nil }
    func recoverTasks(account: AccountService, weekly: WeeklyReviewService, store: AppStore, targetID: String? = nil) async {
        guard let user = activeAccountID, account.user?.id == user, storageAvailable, !account.isPreviewAccount, !recoveryBusy else { return }
        if let targetID, UUID(uuidString: targetID) == nil { return }
        let recoveryTicket = recoveryGeneration
        recoveryBusy = true
        defer { if recoveryTicket == recoveryGeneration { recoveryBusy = false } }
        do {
            struct List: Decodable { var items: [RecoveredTask]; var next_cursor: String? = nil }
            // Resume from the next cursor on later foreground passes. This is
            // a per-pass budget, never a limit on recoverable account history.
            for _ in 0..<(targetID == nil ? 4 : 1) {
                let suffix = targetID.map { "?id=" + $0.lowercased() } ?? recoveryCursor.map { "?cursor=" + $0 } ?? ""
                let response = try await account.cloudRequest(path: "/me/ai/tasks" + suffix, expectedUserID: user)
                guard recoveryTicket == recoveryGeneration, activeAccountID == user, account.user?.id == user, !Task.isCancelled else { return }
                guard response.statusCode == 200 else { throw AIClientError.message("任务列表暂不可用，稍后继续恢复。") }
                let page = try JSONDecoder().decode(List.self, from: response.data)
                let previous = jobs
                for item in page.items where ClubDates.date(fromKey: item.date) != nil {
                    if item.kind == "weekly_review" { weekly.recoverTask(item, store: store); continue }
                    if item.kind == "food", store.hasAppliedAIJob(item.id) { continue }
                    guard !(store.state.deletedAIJobIDs ?? []).contains(item.id), !jobs.contains(where: { $0.id == item.id }) else { continue }
                    jobs.append(AILocalJob(id: item.id, digest: "recovered/"+item.id, request: AIRequest(id: item.id, kind: item.kind, date: item.date, payload: item.purpose.map { ["purpose": .string($0)] } ?? [:]), status: "pending", created: Date(timeIntervalSince1970: item.created)))
                }
                if jobs.count != previous.count { do { try persist() } catch { jobs = previous; throw error } }
                if targetID == nil { recoveryCursor = page.next_cursor; hasMoreTaskHistory = page.next_cursor != nil }
                resume()
                if targetID != nil || page.next_cursor == nil { break }
            }
            // A completed pass proves the connection recovered; clear stale status.
            if recoveryTicket == recoveryGeneration, activeAccountID == user {
                recoveryNotice = nil
                recoveryGate.reset()
            }
        } catch {
            if recoveryTicket == recoveryGeneration, activeAccountID == user {
                // AUD-022/FIX-022：后台恢复是轮询行为，不能每 30 秒抢全局模态。
                // 状态放到任务/同步提示，按账号与原因去重；用户主动请求的错误仍走 notice。
                if recoveryGate.shouldPresent(accountID: user) {
                    recoveryNotice = "后台任务暂未恢复，联网后会从已保存的进度继续。手动记录不受影响。"
                }
            }
        }
    }

    private static func memberFeature(for input: AIInput) -> MemberFeature {
        switch input.kind {
        case "food": return .logMeal
        case "report": return .generateReport
        case "generate_plan", "parse_plan": return .generatePlan
        case "coach": return input.payload["purpose"]?.string == "weekly" ? .generateWeekly : .askCoach
        default: return .askCoach
        }
    }

    func pause() {
        foreground130 = false; retryTimer130?.cancel(); retryTimer130 = nil
        workerGeneration = UUID(); pendingWorkers.removeAll()
        workers.values.forEach { $0.cancel() }; workers.removeAll()
    }

    func resume() {
        foreground130 = true
        defer { scheduleRetry130() }
        if !storageAvailable {
            // Protected files may become readable after the phone is unlocked.
            // Recheck the original files; never replace an unreadable index.
            storageAvailable = true
            do { try loadCurrentJobs() } catch { storageAvailable = false }
        }
        guard storageAvailable else { return }
        for job in jobs.sorted(by: { $0.created > $1.created }) where !job.isTerminal && job.replacementID == nil && !(job.request.kind == "food" && job.consumed) && AIRetryPolicy.isDue(job.retryAfter) { launch(job.id) }
    }

    func retry(_ id: String, manual: Bool = false) {
        guard let local = job(id), local.status != "succeeded", workers[local.id] == nil else { return }
        if local.request.kind == "generate_plan", !NewPlanDateRules.isValidStart(local.request.date) {
            notice = "原计划的起始日已过去，请选择今天或之后的日期重新制定。"; return
        }
        guard storageAvailable else { notice = "任务文件尚未恢复，已暂停提交，原记录保留。"; return }
        if !manual, let after = local.retryAfter, after > Date() { notice = local.error ?? "服务尚未恢复，请稍后重试。"; return }
        if manual, let index = jobs.firstIndex(where: { $0.id == local.id }) {
            jobs[index].retryAfter = nil
            jobs[index].error = nil
            notice = nil
        }
        guard local.status != "discarded", !(local.request.kind == "food" && local.consumed) else { return }
        if local.request.kind == "food", local.request.payload["image_base64"] == nil, local.request.payload["description"] == nil,
           local.created < Date().addingTimeInterval(-7 * 86400) || ["deleted", "expired", "rejected"].contains(local.status) {
            notice = "原照片已过保留期或不在这台手机上，请回到饮食页面重新拍照或选图。"; return
        }
        if local.digest.hasPrefix("recovered/"), ["deleted", "expired", "rejected"].contains(local.status) {
            notice = "原输入只保存在提交时的手机，请回到对应页面重新填写或选图。"; return
        }
        if ["deleted", "expired", "rejected"].contains(local.status) {
            do {
                let input = AIInput(kind: local.request.kind, date: local.request.date, payload: local.request.payload)
                let replacement = try submit(input, forceNew: true)
                if let index = jobs.firstIndex(where: { $0.id == local.id }) { jobs[index].replacementID = replacement; try persist() }
            } catch { notice = AppErrorText.message(error) }
            return
        }
        if manual, local.request.kind == "generate_plan", local.isWaiting,
           let index = jobs.firstIndex(where: { $0.id == local.id }) {
            jobs[index].status = "retrying"
            jobs[index].errorCode = nil
        }
        enqueue(local.id, retry: true)
    }

    func markConsumed(_ id: String) {
        guard let resolved = job(id)?.id, let index = jobs.firstIndex(where: { $0.id == resolved }) else { return }
        jobs[index].consumed = true
        if jobs[index].request.kind == "food", !jobs[index].isTerminal {
            jobs[index].status = "discarded"
            workers.removeValue(forKey: resolved)?.cancel()
            pendingWorkers.removeAll { $0.id == resolved }
        }
        jobs[index].request.payload.removeValue(forKey: "image_base64")
        do { try persist() } catch { notice = AppErrorText.message(error) }
    }

    /// BUILD168 P0-3：用户主动放弃一份 AI 计划（已生成或仍在生成）。
    /// 只标记任务，不碰日历与已采用的计划；进行中的任务同时取消后台 worker。
    func discardPlanJob(_ id: String) {
        guard let resolved = job(id)?.id, let index = jobs.firstIndex(where: { $0.id == resolved }) else { return }
        jobs[index].consumed = true
        if !jobs[index].isTerminal {
            jobs[index].status = "discarded"
            workers.removeValue(forKey: resolved)?.cancel()
            pendingWorkers.removeAll { $0.id == resolved }
        }
        do { try persist() } catch { notice = AppErrorText.message(error) }
    }

    func settlePlanCandidates(adopted id: String) {
        guard let chosen = job(id), chosen.request.kind == "generate_plan" else { return }
        func range(_ item: AILocalJob) -> DateInterval? {
            guard let start = ClubDates.date(fromKey: item.request.date) else { return nil }
            var length = 7
            if case .number(let value)? = item.request.payload["plan_days"], [7.0,14.0,28.0].contains(value) { length = Int(value) }
            guard let end = ClubDates.calendar.date(byAdding: .day, value: length, to: start) else { return nil }
            return DateInterval(start: start, end: end)
        }
        guard let selected = range(chosen) else { return }
        let before = jobs
        var changed = false
        for index in jobs.indices {
            let item = jobs[index]
            guard item.id != chosen.id, item.request.kind == "generate_plan", !item.consumed,
                  item.replacementID == nil, item.created <= chosen.created, let interval = range(item),
                  interval.start < selected.end, selected.start < interval.end else { continue }
            // Retain the old candidate data; only stop presenting it as a
            // second outstanding plan after the user adopted its replacement.
            jobs[index].replacementID = chosen.id; changed = true
        }
        guard changed else { return }
        do { try persist() } catch { jobs = before; notice = AppErrorText.message(error) }
    }

    func cloudJobs() -> [AILocalJob] {
        jobs.compactMap { job in
            guard job.result != nil else { return nil }
            var clean = job
            clean.request.payload.removeValue(forKey: "image_base64")
            if let images = clean.request.payload["images"]?.array {
                clean.request.payload["images"] = .array(images.map { item in
                    var fields = item.object ?? [:]; fields.removeValue(forKey: "data_base64"); return .object(fields)
                })
            }
            if clean.status == "succeeded", clean.consumed {
                let retained = Set(["description", "profile", "operation", "reference_date", "_routing_version", "weight_reference"])
                clean.request.payload = clean.request.payload.filter { retained.contains($0.key) }
            }
            return clean
        }
    }

    @discardableResult
    func replaceCloudJobs(_ cloudJobs: [AILocalJob]) -> Bool {
        guard storageAvailable else { return false }
        var byID: [String: AILocalJob] = [:]
        for job in jobs { byID[job.id] = job }
        for var job in cloudJobs {
            if let local = byID[job.id] {
                // A sync snapshot taken before completion must not erase a durable result.
                if local.status == "succeeded", !job.isTerminal, job.status != "cancelled" { continue }
                job.consumed = job.consumed || local.consumed
                if !job.consumed, job.request.payload["image_base64"] == nil {
                    job.request.payload["image_base64"] = local.request.payload["image_base64"]
                }
            }
            if job.consumed { job.request.payload.removeValue(forKey: "image_base64") }
            byID[job.id] = job
        }
        let merged = byID.values.sorted { $0.created > $1.created }
        guard jobs != merged else { return true }
        let previous = jobs; jobs = merged
        do { try persist(notifyCloud: false); return true } catch { jobs = previous; notice = AppErrorText.message(error); return false }
    }

    func pruneArchivedJobs(_ ids: Set<String>) {
        guard storageAvailable, jobs.contains(where: { ids.contains($0.id) }) else { return }
        let previous = jobs
        jobs.removeAll { ids.contains($0.id) }
        do {
            try persist(notifyCloud: false)
            pendingWorkers.removeAll { ids.contains($0.id) }
            for id in ids { workers[id]?.cancel() }
        } catch { jobs = previous; notice = "归档记录已保存，本机报告缓存尚未清理，将在下次同步继续处理。" }
    }

    private func digestFor(_ input: AIInput) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return SHA256.hash(data: try encoder.encode(planExplanationInput(input))).map { String(format: "%02x", $0) }.joined()
    }

    private func planExplanationInput(_ input: AIInput) -> AIInput {
        var value = input
        if value.kind == "generate_plan", value.payload["_v2_profile"]?.boolValue != true {
            value.payload["plan_explanation_version"] = .number(1)
        }
        return value
    }

    private func launch(_ id: String) { enqueue(id, retry: false) }

    private func enqueue(_ id: String, retry: Bool) {
        guard storageAvailable, activeAccountID != nil, workers[id] == nil else { return }
        if let index = pendingWorkers.firstIndex(where: { $0.id == id }) {
            pendingWorkers[index].retry = pendingWorkers[index].retry || retry
        } else { pendingWorkers.append((id, retry)) }
        drainWorkers()
    }

    private func drainWorkers() {
        while workers.count < maximumWorkers && !pendingWorkers.isEmpty {
            let next = pendingWorkers.firstIndex { job($0.id)?.request.kind == "food" } ?? pendingWorkers.startIndex
            let item = pendingWorkers.remove(at: next)
            guard let local = job(item.id), item.retry || !local.isTerminal else { continue }
            guard !(local.request.kind == "food" && local.consumed) else { continue }
            if !cloudRoutingAllowed {
                requiresRoutingConsent = true
                continue
            }
            let ticket = workerGeneration
            workers[item.id] = Task { [weak self] in
                guard let self else { return }
                defer {
                    if ticket == self.workerGeneration {
                        self.workers[item.id] = nil
                        self.drainWorkers()
                    }
                }
                guard ticket == self.workerGeneration, !Task.isCancelled else { return }
                if item.retry && local.quickSent215 == nil {
                    do {
                        let current = try await self.request(path: "/jobs/\(item.id)")
                        let status = try JSONDecoder().decode(AIJobResponse.self, from: current).status
                        let raw: Data
                        if status == "failed" { raw = try await self.request(path: "/jobs/\(item.id)/retry", method: "POST", body: Data("{}".utf8)) }
                        else { raw = current }
                        guard ticket == self.workerGeneration, !Task.isCancelled else { return }
                        self.update(try JSONDecoder().decode(AIJobResponse.self, from: raw))
                    } catch AIClientError.http(let status, let code, let message) {
                        guard ticket == self.workerGeneration, !Task.isCancelled else { return }
                        if code == "input_expired", let index = self.jobs.firstIndex(where: { $0.id == item.id }) {
                            self.jobs[index].status = "expired"; self.jobs[index].errorCode = code
                            self.jobs[index].error = "服务器输入已过期，可使用本机保留的输入重新生成。"
                            do { try self.persist() } catch { self.notice = AppErrorText.message(error) }
                            return
                        }
                        if status != 404 { self.recordFailure(AIClientError.http(status, code, message), id: item.id); return }
                    } catch {
                        if ticket == self.workerGeneration, !Task.isCancelled { self.recordFailure(error, id: item.id) }
                        return
                    }
                }
                await self.process(item.id, ticket: ticket)
            }
        }
    }

    private func process(_ id: String, ticket: UUID) async {
        guard ticket == workerGeneration, !Task.isCancelled, let local = job(id) else { return }
        #if DEBUG
        if accountService?.isPreviewAccount == true {
            guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
            do {
                jobs[index].result = try previewResult(for: local.request)
                jobs[index].status = "succeeded"
                jobs[index].provider = "开发预览"
                jobs[index].model = "offline"
                jobs[index].error = nil
            } catch {
                jobs[index].status = "failed"
                jobs[index].error = AppErrorText.message(error)
            }
            do { try persist() } catch { notice = AppErrorText.message(error) }
            return
        }
        #endif
        do {
            var data: Data
            let isBrandNewLocalJob = !id.hasPrefix("a170da11-")
                && !local.digest.hasPrefix("recovered/")
                && (local.connectionFailures ?? 0) == 0
            // BUILD179 #16：识餐（拍照 / 文字 / 语音 / 修正 / 一次记多餐）走快速通道——一次请求直接拿结果，不入队、不轮询。
            // 服务器还没部署新接口（404/405）时自动退回原来的任务队列，不影响使用。
            if (isBrandNewLocalJob || local.quickSent215 != nil), local.request.kind == "food",
               local.request.payload["image_base64"]?.string != nil || local.request.payload["source"]?.string == "text" {
                if let quick = try await quickFood(id: id, request: local.request) {
                    guard ticket == workerGeneration, !Task.isCancelled else { return }
                    update(quick)
                    return
                }
                guard ticket == workerGeneration, !Task.isCancelled else { return }
            }
            if isBrandNewLocalJob {
                do {
                    data = try await request(path: "/jobs", method: "POST", body: JSONEncoder().encode(local.request))
                } catch AIClientError.http(_, let code, _) where code == "id_conflict" {
                    data = try await request(path: "/jobs/\(id)")
                }
            } else {
                do {
                    data = try await request(path: "/jobs/\(id)")
                    guard ticket == workerGeneration, !Task.isCancelled else { return }
                    if id.hasPrefix("a170da11-"), ["pending", "waiting_connection", "waiting_service"].contains(local.status),
                       let index = jobs.firstIndex(where: { $0.id == id }) {
                        jobs[index].digest = "recovered/" + id; jobs[index].request.payload = jobs[index].request.payload["purpose"].map { ["purpose": $0] } ?? [:]
                    }
                }
                catch AIClientError.http(let status, _, _) where status == 404 {
                    guard ticket == workerGeneration, !Task.isCancelled else { return }
                    guard !local.digest.hasPrefix("recovered/") else { throw AIClientError.http(404, "input_expired", "原任务已清除，请重新填写或选图后提交。") }
                    do { data = try await request(path: "/jobs", method: "POST", body: JSONEncoder().encode(local.request)) }
                    catch AIClientError.http(_, let code, _) where id.hasPrefix("a170da11-") && code == "id_conflict" {
                        data = try await request(path: "/jobs/\(id)")
                        guard ticket == workerGeneration, !Task.isCancelled else { return }
                        if let index = jobs.firstIndex(where: { $0.id == id }) { jobs[index].digest = "recovered/" + id; jobs[index].request.payload = jobs[index].request.payload["purpose"].map { ["purpose": $0] } ?? [:] }
                    }
                }
            }
            guard ticket == workerGeneration, !Task.isCancelled else { return }
            let deadline = Date().addingTimeInterval(local.request.kind == "generate_plan" ? 95 : 600)
            let isFood = local.request.kind == "food"
            let isInteractive = ["food", "coach", "report", "generate_plan", "parse_plan"].contains(local.request.kind)
            var pollDelay: UInt64 = isFood ? 280_000_000 : (isInteractive ? 450_000_000 : 800_000_000)
            let maxPollDelay: UInt64 = isFood ? 800_000_000 : (isInteractive ? 1_000_000_000 : 3_000_000_000)
            let pollStep: UInt64 = isFood ? 120_000_000 : (isInteractive ? 150_000_000 : 600_000_000)
            while !Task.isCancelled && ticket == workerGeneration {
                let response = try JSONDecoder().decode(AIJobResponse.self, from: data)
                guard response.id == id else { throw AIClientError.message("任务编号不匹配，请重试。") }
                update(response)
                if ["succeeded", "failed", "deleted", "expired"].contains(response.status) { return }
                if Date() > deadline {
                    if local.request.kind == "generate_plan" {
                        throw AIClientError.http(504, "task_timeout", "AI 排课响应超时，请稍后重试。")
                    }
                    throw AIClientError.deferred(503, "processing_later", "后台仍在处理，输入已保存，可稍后继续查看。", Date().addingTimeInterval(60))
                }
                try await Task.sleep(nanoseconds: pollDelay)
                pollDelay = min(maxPollDelay, pollDelay + pollStep)
                guard ticket == workerGeneration, !Task.isCancelled else { return }
                data = try await request(path: "/jobs/\(id)")
            }
        } catch {
            if Task.isCancelled || ticket != workerGeneration { return }
            recordFailure(error, id: id)
        }
    }

    /// BUILD179 #16：识餐快速通道。请求体和原来提交任务时完全一样（id / date / payload）。
    /// 返回 nil 表示服务器没有这个接口，调用方改走原任务队列。
    private func quickFood(id: String, request local: AIRequest) async throws -> AIJobResponse? {
        let body = JSONValue.object(["id": .string(id), "date": .string(local.date), "payload": .object(local.payload)])
        let data: Data
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { throw CancellationError() }
        if let sent = jobs[index].quickSent215 {
            data = try await recover215(id, sent: sent)
        } else {
            let start = Date()
            Timing215.log("food-queue",jobs[index].created)
            let encoded = try JSONEncoder().encode(body)
            jobs[index].quickSent215 = start
            do { try persist() } catch { jobs[index].quickSent215 = nil; throw error }
            do {
                data = try await request(path: "/food/quick", method: "POST", body: encoded)
            } catch AIClientError.http(let status, _, _) where status == 404 || status == 405 {
                if let i = jobs.firstIndex(where: { $0.id == id }) { jobs[i].quickSent215 = nil; try persist() }
                return nil
            } catch AIClientError.http(let status, let code, let message) where status != 409 {
                if let i = jobs.firstIndex(where: { $0.id == id }) { jobs[i].quickSent215 = nil; try persist() }
                throw AIClientError.http(status,code,message)
            } catch AIClientError.deferred(let status,let code,let message,let after) where status == 429 {
                if let i = jobs.firstIndex(where: { $0.id == id }) { jobs[i].quickSent215 = nil; try persist() }
                throw AIClientError.deferred(status,code,message,after)
            } catch let error as URLError where Routes215.beforeSend(error) || error.code == .notConnectedToInternet {
                if let i = jobs.firstIndex(where: { $0.id == id }) { jobs[i].quickSent215 = nil; try persist() }
                throw error
            } catch let error as URLError where [.timedOut,.networkConnectionLost,.badServerResponse].contains(error.code) {
                data = try await recover215(id, sent:start)
            } catch AIClientError.http(409,"quick_pending",_) {
                data = try await recover215(id, sent:start)
            } catch AIClientError.deferred(let status, _, _, _) where [502,503,504].contains(status) {
                data = try await recover215(id, sent:start)
            }
        }
        let response = try JSONDecoder().decode(AIJobResponse.self, from: data)
        guard response.id == id, response.status == "succeeded", response.result != nil else {
            if let reason = response.error_message?.trimmingCharacters(in: .whitespacesAndNewlines),
               !reason.isEmpty {
                throw AIClientError.message(reason)
            }
            throw AIClientError.message("识别结果不完整，请重拍一张试试。")
        }
        return response
    }

    private func recover215(_ id: String, sent: Date) async throws -> Data {
        guard Date().timeIntervalSince(sent) < 180 else {
            throw AIClientError.http(410,"input_expired","上次识别结果已过期，请确认后重新识别。")
        }
        for attempt in 0...3 {
            try Task.checkCancellation()
            if attempt > 0 { try await Task.sleep(for: .seconds(attempt)) }
            do { return try await request(path: "/food/quick/" + id) }
            catch AIClientError.http(let code, _, _) where code == 404 || code == 409 { continue }
        }
        throw AIClientError.deferred(503,"quick_pending","暂未取回结果，稍后会再查询，不会重复上传。",Date().addingTimeInterval(12))
    }

    private func recordFailure(_ error: Error, id: String) {
        guard let index = jobs.firstIndex(where: { $0.id == id }), !jobs[index].consumed, jobs[index].status != "succeeded" else { return }
        let decision = AIRetryPolicy.decision(error, previousFailures: jobs[index].connectionFailures)
        jobs[index].connectionFailures = decision.failures
        jobs[index].status = decision.status
        jobs[index].retryAfter = decision.after
        jobs[index].errorCode = decision.code
        jobs[index].error = AppErrorText.message(error)
        do { try persist() } catch { notice = "任务状态保存失败，输入仍在本次运行中保留。" }
    }

    func refreshMealBatch(_ id: String) async {
        let owner = activeAccountID
        let generation = workerGeneration
        let key = generation.uuidString + "/" + id
        guard let local = job(id), !local.consumed, local.request.payload["mode"]?.string == "multiple",
              !refreshingMealBatchKeys.contains(key) else { return }
        // BUILD179 #16：快速通道的结果直接存在本机，服务器上没有这个任务；已经拿到分餐结果就不用再去刷新。
        if local.status == "succeeded", local.result?.meals?.isEmpty == false { return }
        refreshingMealBatchKeys.insert(key)
        defer { refreshingMealBatchKeys.remove(key) }
        do {
            let data = try await request(path: "/jobs/\(id)")
            guard activeAccountID == owner, workerGeneration == generation, !Task.isCancelled else { return }
            let response = try JSONDecoder().decode(AIJobResponse.self, from: data)
            guard response.id == id else { return }
            update(response)
        } catch { if activeAccountID == owner, workerGeneration == generation, !Task.isCancelled { notice = "分餐结果暂未刷新，本机内容保留；联网后可以重试。" } }
    }

    private func update(_ response: AIJobResponse) {
        guard let index = jobs.firstIndex(where: { $0.id == response.id }) else { return }
        guard jobs[index].status != "discarded", !(jobs[index].request.kind == "food" && jobs[index].consumed) else { return }
        guard jobs[index].status != response.status || jobs[index].error != response.error_message ||
                (response.result?.kind == "meal_batch" && jobs[index].result?.meals == nil) else { return }
        jobs[index].status = response.status
        jobs[index].result = response.result
        jobs[index].provider = response.provider
        jobs[index].model = response.model
        jobs[index].error = response.status == "deleted" ? "此任务已过期或被删除，点击重新生成可创建新任务。" : AIVisibleError.message(code: response.error_code, fallback: response.error_message)
        jobs[index].errorCode = response.error_code
        jobs[index].retryAfter = nil
        jobs[index].connectionFailures = nil
        if response.status == "succeeded", (jobs[index].request.kind != "food" || jobs[index].consumed) {
            jobs[index].request.payload.removeValue(forKey: "image_base64")
        }
        if response.status == "succeeded", response.result?.kind == "report" {
            // 日报无论走远程推送还是本地通知，只要已写好就立刻撤掉当日「待生成」和「日报前晚餐」提醒。
            if let owner = activeAccountID {
                ClubReportScheduler.cancelReminder(owner: owner, dateKey: jobs[index].request.date)
            }
            if !ClubPushService.shared.ready {
                AppNotificationService.notifyDailyReportReady(date: ClubDates.date(fromKey: jobs[index].request.date) ?? jobs[index].created, accountID: activeAccountID)
            }
        }
        if response.status == "succeeded", !ClubPushService.shared.ready, let purpose = response.result?.coach?.purpose, ["weekly","workout"].contains(purpose) {
            AppNotificationService.notifyClubFollowupReady(date: ClubDates.date(fromKey: jobs[index].request.date) ?? jobs[index].created, weekly: purpose == "weekly", jobID: jobs[index].id, accountID: activeAccountID)
        }
        do { try persist() } catch { notice = AppErrorText.message(error) }
    }

    #if DEBUG
    /// Deterministic offline content for DEBUG preview accounts only.
    private func previewResult(for request: AIRequest) throws -> AIResult {
        if request.payload["operation"]?.string == "notes_only" {
            throw AIClientError.message("开发预览不提供真实翻译。请用联网账号整理旧计划提醒。")
        }
        switch request.kind {
        case "generate_plan", "parse_plan":
            let profileData = try JSONEncoder().encode(request.payload["profile"] ?? .object([:]))
            let profile = try JSONDecoder().decode(MemberProfile.self, from: profileData)
            let start = ClubDates.date(fromKey: request.date) ?? Date()
            let weekdays = (profile.trainingDays ?? []).isEmpty ? [1, 3, 5] : Array((profile.trainingDays ?? []).prefix(7))
            let focusParts = AIPlanFocusFilter.parseParts(from: profile.focus)
            func sessionDate(weekday: Int) -> Date {
                for offset in 0..<8 {
                    let candidate = ClubDates.calendar.date(byAdding: .day, value: offset, to: start) ?? start
                    if (ClubDates.calendar.component(.weekday, from: candidate) + 5) % 7 + 1 == weekday { return candidate }
                }
                return start
            }
            var sessions: [AIPlanSession] = weekdays.enumerated().map { index, weekday in
                let home: Bool
                if profile.venue == "在家" {
                    home = true
                } else if profile.venue == "健身房" {
                    home = false
                } else if let homeDays = profile.homeTrainingDays, !homeDays.isEmpty {
                    home = homeDays.contains(weekday)
                } else {
                    home = index % 2 == 0
                }
                let templates = AIPlanFocusFilter.templates(
                    forFocusParts: focusParts,
                    home: home,
                    goal: profile.goal,
                    experience: profile.experience
                )
                let chosen = templates[index % templates.count]
                return AIPlanSession(
                    date: ClubDates.key(sessionDate(weekday: weekday)),
                    label: chosen.label,
                    exercises: chosen.exercises
                )
            }
            sessions.sort { $0.date < $1.date }
            return AIResult(
                kind: "plan",
                notes: [focusParts.isEmpty ? "开发预览方案，仅用于测试操作流程。" : "已按重点部位「\(focusParts.joined(separator: "、"))」生成开发预览方案。"],
                title: "专属训练计划",
                sessions: sessions,
                name: nil, is_food: nil, components: nil, estimated: nil, calories: nil,
                protein: nil, carbs: nil, fat: nil, summary: nil, training: nil, nutrition: nil, recovery: nil
            )
        case "food":
            let item = FoodComponent(
                name: "鸡胸肉藜麦碗", amount: 1, unit: "份", calories: 520, protein: 38,
                carbs: 58, fat: 14, basis: "visible", details: ["开发预览估算", "请按实际份量调整"]
            )
            return AIResult(
                kind: "meal", notes: ["这是开发预览餐食，不代表真实图像识别。"], title: nil, sessions: nil,
                name: "鸡胸肉藜麦碗", is_food: true, components: [item], estimated: true,
                calories: 520, protein: 38, carbs: 58, fat: 14,
                summary: nil, training: nil, nutrition: nil, recovery: nil
            )
        case "report":
            return AIResult(
                kind: "report", notes: ["开发预览日报，仅用于测试展示。"], title: nil, sessions: nil,
                name: nil, is_food: nil, components: nil, estimated: nil, calories: nil,
                protein: nil, carbs: nil, fat: nil,
                summary: "今天完成了训练与记录，正在形成稳定节奏。",
                training: "动作完成情况整体良好；下一次训练优先保持动作稳定，再逐步增加负荷。",
                nutrition: "记录已保存。开发预览不会读取真实餐食，请以实际摄入为准。",
                recovery: "注意睡眠和训练后的放松；如有持续疼痛请停止训练并寻求专业帮助。",
                training_feedback: .preview
            )
        case "coach":
            return try previewCoachResult(for: request)
        default:
            throw AIClientError.message("开发预览暂不支持此 AI 功能。")
        }
    }

    /// 开发预览对话：镜像服务端 card_composer 的确定性组装——今天的安排来自请求上下文
    /// 的 days[today]（upcoming 只含未来 1-7 天），无数据返回空态卡，绝不编造。
    private func previewCoachResult(for request: AIRequest) throws -> AIResult {
        var todayExercises: [JSONValue] = []
        if case .array(let days)? = request.payload["days"] {
            for day in days {
                guard case .object(let dayObject) = day, dayObject["date"]?.string == request.date,
                      case .object(let payload)? = dayObject["payload"],
                      case .array(let exercises)? = payload["exercises"] else { continue }
                todayExercises = exercises
            }
        }
        var totalSets = 0
        for exercise in todayExercises {
            if case .object(let fields) = exercise, case .array(let sets)? = fields["sets"] {
                totalSets += sets.count
            }
        }
        let card: AICardEnvelope
        if todayExercises.isEmpty {
            card = AICardEnvelope(
                card_id: "card-preview-today-training", card_type: "today_training", schema_version: 1,
                title: "今日训练",
                payload: .object(["date": .string(request.date), "empty": .bool(true),
                                  "reason": .string("no_planned_session"),
                                  "hint": .string("今天没有已安排的训练。可以安排一次，或把今天留给恢复。")]),
                actions: [AICardAction(action_id: "create_plan", label: "创建安排", kind: "navigate")],
                evidence_refs: [], created_at: nil, expires_at: nil)
        } else {
            let minutes = max(15, min(150, totalSets * 3))
            card = AICardEnvelope(
                card_id: "card-preview-today-training", card_type: "today_training", schema_version: 1,
                title: "今日训练",
                payload: .object(["date": .string(request.date),
                                  "display_name": .string("今日训练安排"),
                                  "exercise_count": .number(Double(todayExercises.count)),
                                  "total_sets": .number(Double(totalSets)),
                                  "estimated_minutes": .number(Double(minutes)),
                                  "estimation_basis": .string("按 \(totalSets) 组、每组约 3 分钟估算")]),
                actions: [AICardAction(action_id: "start_training", label: "开始训练", kind: "navigate"),
                          AICardAction(action_id: "view_plan", label: "查看计划", kind: "navigate")],
                evidence_refs: ["day/" + request.date], created_at: nil, expires_at: nil)
        }
        var answer = todayExercises.isEmpty
            ? "开发预览：今天还没有安排好的训练。可以点下方卡片创建一次安排，或把今天留给恢复。真实环境的回答会结合你的近期记录给出建议。"
            : "开发预览：今天的安排在下方卡片里，共 \(todayExercises.count) 个动作、\(totalSets) 组。点「开始训练」即可进入训练页。真实环境的回答会结合你的近期记录给出建议。"
        // Synthetic display fixture, compiled only in DEBUG; no real records or model response.
        if ProcessInfo.processInfo.environment["BOJI_UI_TEST_LONG_CHAT"] == "1" {
            answer = (1...28).map { "第\($0)段：这是一条用于检查长对话滚动和输入框避让的开发预览文字。" }.joined(separator: "\n\n") + "\n\n长回复末尾可见检查127"
        }
        return AIResult(
            coach: ClubCoachAnswer(answer: answer, sources: [], actions: [], cards: ProcessInfo.processInfo.environment["BOJI_UI_TEST_LONG_CHAT"] == "1" ? [] : [card]),
            kind: "coach", notes: ["开发预览对话，仅用于测试卡片流程。"], title: nil, sessions: nil,
            name: nil, is_food: nil, components: nil, estimated: nil,
            calories: nil, protein: nil, carbs: nil, fat: nil,
            summary: nil, training: nil, nutrition: nil, recovery: nil)
    }

    #endif

    private var intelligenceGeneration = UUID()
    private var homeInsightAttemptedDay: Set<String> = []

    private var domainRefreshTask: Task<Void, Never>?
    func invalidateDomainQueries(refresh: Bool = false) {
        // BUILD178f #1：记录一变就把首页洞察清空、1 秒后再拉回来，首页 Club AI 卡片那一行会
        // 「有 → 没有 → 有」来回跳。现在只作废缓存、保留旧文字，新结果到了再替换（同一账号内）。
        domainRefreshTask?.cancel(); domainRefreshTask = nil
        intelligenceGeneration = UUID()
        homeInsightAttemptedDay = []
        guard refresh else { return }
        let ticket = intelligenceGeneration
        domainRefreshTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            guard let self, self.intelligenceGeneration == ticket, !Task.isCancelled else { return }
            await self.refreshHomeInsightIfNeeded()
        }
    }

    private func resetPersonalIntelligenceCache() {
        domainRefreshTask?.cancel(); domainRefreshTask = nil
        intelligenceGeneration = UUID()
        homeInsight = nil; homeInsightAttemptedDay = []
    }

    func refreshHomeInsightIfNeeded(today: Date = Date()) async {
        guard let owner = activeAccountID, accountService?.isPreviewAccount == false else { return }
        let dayKey = ClubDates.key(today)
        guard !homeInsightAttemptedDay.contains(dayKey) else { return }
        let ticket = intelligenceGeneration
        do {
            let data = try await intelligenceData(owner: owner, path: "/insights/home")
            let response = try JSONDecoder().decode(ClubServerInsightResponse.self, from: data)
            guard activeAccountID == owner, intelligenceGeneration == ticket, !Task.isCancelled else { return }
            if homeInsight != response.insight { homeInsight = response.insight }
            homeInsightAttemptedDay.insert(dayKey)
        } catch { /* A failed attempt must remain retryable. */ }
    }

    private func intelligenceData(owner: Int, path: String) async throws -> Data {
        if let intelligenceTransport { return try await intelligenceTransport(owner, path) }
        return try await request(path: path)
    }

    func planAdjustment(
        instruction: String,
        exerciseNames: [String],
        sessions: [AIPlanSession] = [],
        profile: MemberProfile? = nil,
        history: [(isUser: Bool, text: String)] = []
    ) async throws -> AIPlanAdjustment {
        guard cloudRoutingAllowed, let owner = activeAccountID else {
            throw AIClientError.message("请先开启云端 AI 分析。")
        }
        guard memberAIAllowed else {
            throw AIClientError.message("此账户暂时无法使用 AI 调整。")
        }
        try Task.checkCancellation()
        let id = UUID().uuidString.lowercased()
        var payload: [String: JSONValue] = [
            "operation": .string("adjust_intent"),
            "instruction": .string(instruction),
            "exercises": .array(exerciseNames.map { .string($0) }),
            "_routing_version": .number(Double(CloudAnalysisConsent.routerVersion(accountID: owner)))
        ]
        if !sessions.isEmpty {
            let venueIsHome = profile?.venue == "在家"
            let sessionValues: [JSONValue] = sessions.prefix(28).map { sess in
                let isHome = venueIsHome || sess.label.contains("居家") || sess.label.contains("在家")
                let exValues: [JSONValue] = sess.exercises.prefix(16).map { ex in
                    var obj: [String: JSONValue] = [
                        "name": .string(ex.displayName),
                        "muscle": .string(ex.muscle),
                        "sets": .number(Double(max(1, ex.sets.count)))
                    ]
                    if let first = ex.sets.first {
                        if let sec = first.durationSeconds, sec > 0 {
                            obj["durationSeconds"] = .number(Double(sec))
                            obj["timed"] = .bool(true)
                        } else if first.reps > 0 {
                            obj["reps"] = .number(Double(first.reps))
                        }
                    }
                    return .object(obj)
                }
                return .object([
                    "date": .string(sess.date),
                    "label": .string(sess.label),
                    "home": .bool(isHome),
                    "exercises": .array(exValues)
                ])
            }
            payload["sessions"] = .array(sessionValues)
        }
        if let profile {
            var profObj: [String: JSONValue] = [
                "goal": .string(profile.goal),
                "level": .string(profile.experience),
                "venue": .string(profile.venue),
                "focus": .string(profile.focus)
            ]
            let equipParts = [profile.equipment, profile.equipmentOther]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if !equipParts.isEmpty {
                profObj["equipment"] = .string(equipParts.joined(separator: "、"))
            }
            if let limits = profile.limitations?.trimmingCharacters(in: .whitespacesAndNewlines), !limits.isEmpty {
                profObj["limitations"] = .string(limits)
            }
            payload["profile"] = .object(profObj)
        }
        if !history.isEmpty {
            let histValues: [JSONValue] = history.suffix(6).map { turn in
                .object([
                    "role": .string(turn.isUser ? "user" : "assistant"),
                    "text": .string(String(turn.text.prefix(320)))
                ])
            }
            payload["history"] = .array(histValues)
        }
        let body = AIRequest(id: id, kind: "parse_plan", date: ClubDates.key(Date()), payload: payload)
        var data = try await request(path: "/jobs", method: "POST", body: JSONEncoder().encode(body))
        let deadline = Date().addingTimeInterval(95)
        while Date() < deadline {
            try Task.checkCancellation()
            guard owner == activeAccountID, cloudRoutingAllowed else { throw CancellationError() }
            let state = try JSONDecoder().decode(AIJobResponse.self, from: data)
            guard state.id == id else { throw AIClientError.message("任务编号不匹配，请重试。") }
            switch state.status {
            case "succeeded":
                guard let adjustment = state.result?.plan_adjustment else {
                    throw AIClientError.message("没有收到可预览的调整，请重试。")
                }
                return adjustment
            case "failed", "deleted", "expired", "rejected":
                let detail = state.error_code == "invalid_output"
                    ? "这次没能整理出可用的调整，可以换个说法再试。"
                    : AIVisibleError.message(code: state.error_code, fallback: state.error_message)
                throw AIClientError.message(detail ?? "暂时无法处理这条调整，请重试。")
            default:
                try await Task.sleep(for: .seconds(1.5))
                guard owner == activeAccountID, cloudRoutingAllowed else { throw CancellationError() }
                data = try await request(path: "/jobs/\(id)")
            }
        }
        throw AIClientError.message("AI 响应时间较长，请稍后再试。")
    }

    private func request(path: String, method: String = "GET", body: Data? = nil) async throws -> Data {
        guard let account = accountService, let userID = activeAccountID else { throw AIClientError.message("请先登录薄肌俱乐部。") }
        if method == "POST" {
            // BUILD179 #5：原来这里另起一个 Task 去同步「同意云端分析」，和下面的任务请求同时发出，
            // 任务常常先到服务器 → 服务器里还是旧版同意记录 → 403「请先核对并同意新版云端分析说明」。
            // 现在先等同意记录写进服务器再提交任务（没有待同步的决定时这里直接返回，不多一次请求）。
            try await account.syncAIConsentDecision(owner: userID)
        }
        let response = try await account.cloudRequest(path: "/me/ai" + path, method: method, body: body, expectedUserID: userID)
        if response.statusCode == 401 { throw AccountError.unauthorized }
        guard (200..<300).contains(response.statusCode) else {
            struct ErrorBody: Decodable { let error: String; let code: String?; let error_code: String?; let retry_after: Int?; let reason: String? }
            let details = try? JSONDecoder().decode(ErrorBody.self, from: response.data)
            let message = details?.error ?? "暂时无法完成分析，请稍后重试。"
            let code = details?.code ?? details?.error_code
            if response.statusCode == 429 || (500..<600).contains(response.statusCode) {
                let wait = max(30, min(86400, details?.retry_after ?? 60))
                throw AIClientError.deferred(response.statusCode, code, AIVisibleError.message(code: code, fallback: message) ?? message, Date().addingTimeInterval(Double(wait)))
            }
            // v11 #3：不向用户暴露后端开发者原因码，统一使用通俗易懂的中文说明。
            let visible = AIVisibleError.message(code: code, fallback: message) ?? "分析暂未完成，请稍后重试。"
            throw AIClientError.http(response.statusCode, code, visible)
        }
        return response.data
    }

    private func scheduleRetry130() {
        retryTimer130?.cancel(); retryTimer130 = nil
        guard foreground130, hasRoutingConsent, let owner = activeAccountID else { return }
        let future = jobs.filter { !$0.isTerminal && $0.replacementID == nil }.compactMap(\.retryAfter).filter { $0 > Date() }
        guard let date = future.min() else { return }
        let ticket = workerGeneration
        retryTimer130 = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(max(1, date.timeIntervalSinceNow))) } catch { return }
            guard let self, !Task.isCancelled, self.foreground130, self.activeAccountID == owner, self.workerGeneration == ticket else { return }
            self.resume()
        }
    }

    private func persist(notifyCloud: Bool = true) throws {
        guard storageAvailable else { throw AIClientError.message("AI 本地任务存储不可用，请先备份检查原文件。") }
        var folder = storageURL.deletingLastPathComponent(); var values = URLResourceValues(); values.isExcludedFromBackup = true; try folder.setResourceValues(values)
        try jobDisk.save(jobs, to: storageURL)
        if notifyCloud { cloudChangeID &+= 1 }
        scheduleRetry130()
    }
}


extension AIService {
    func acceptRoutingConsent() {
        guard let accountID = activeAccountID, let account = accountService else { return }
        account.setCloudAIConsent(true, owner: accountID)
    }
    func revokeRoutingConsent() {
        guard let accountID = activeAccountID else { return }
        if let account = accountService { account.setCloudAIConsent(false, owner: accountID) }
        pause()
        declineRoutingConsent()
    }
    func declineRoutingConsent() {
        let previous = jobs
        for index in jobs.indices where !jobs[index].isTerminal && [.number(2), .number(3)].contains(jobs[index].request.payload["_routing_version"] ?? .null) {
            jobs[index].status = "discarded"
            jobs[index].error = "未开启云端分析，原记录与照片仍可手动编辑。"
        }
        do { try persist() } catch { jobs = previous; notice = AppErrorText.message(error); return }
        requiresRoutingConsent = false
    }
}


extension AIService {
    func updateActionDraftHash(id: String, hash: String) {
        guard let i = jobs.firstIndex(where: { $0.id == id }) else { return }
        jobs[i].request.payload["action_draft_hash"] = .string(hash)
        do { try persist() } catch { notice = AppErrorText.message(error) }
    }
    func importActionDraft(_ remote: ClubRemoteActionDraft, owner: Int) throws {
        guard activeAccountID == owner, storageAvailable else { throw AIClientError.message("账号已变化或本机存储不可用。") }
        var request = remote.request; request.id = remote.draft_id
        request.payload["action_draft_id"] = .string(remote.draft_id)
        request.payload["action_draft_hash"] = .string(remote.hash)
        var record = AILocalJob(id: remote.draft_id, digest: "action/" + remote.draft_id, request: request)
        record.status = "succeeded"; record.result = remote.result
        let before = jobs; jobs.removeAll { $0.id == record.id }; jobs.insert(record, at: 0)
        do { try persist() } catch { jobs = before; throw error }
    }
}

// MARK: - 日报的近期上下文
//
// 日报以前只把「今天」发给模型，所以它只能把今天的数据换几种说法重写一遍 ——
// 这就是「流水账、不懂我」的技术原因，不是模型能力问题。
// 这里补上三样它自己看不到的东西：前两天做了什么、明天已经排了什么、近七日的节奏。

enum ReportRecentContext {
    /// - Parameters:
    ///   - recentDays: 往前若干天的记录（按调用方给的顺序无所谓，内部会排序）。传 7 天可同时得到近七日节奏。
    ///   - tomorrow: 明天的记录。里面是计划中、尚未完成的动作。
    ///   - target: 生效的营养目标。
    ///   - goalText: 当天快照下来的训练目标。
    static func build(recentDays: [(date: Date, log: DayLog)],
                      tomorrow: (date: Date, log: DayLog)?,
                      target: NutritionTarget?,
                      goalText: String?) -> JSONValue? {
        var root: [String: JSONValue] = [:]

        let ordered = recentDays.sorted { $0.date < $1.date }

        // 前两天逐日写清做了什么，模型才谈得上「昨天练了腿，今天别接着压」。
        let previous = ordered.suffix(2).compactMap { item -> JSONValue? in
            var row: [String: JSONValue] = ["日期": .string(ClubDates.key(item.date))]
            if let training = trainingLine(item.log) { row["训练"] = .string(training) }
            if !item.log.meals.isEmpty {
                row["饮食"] = .string("\(item.log.meals.count) 餐  \(Int(item.log.calories.rounded())) kcal  蛋白 \(Int(item.log.protein.rounded())) g")
            }
            if let health = healthLine(item.log.health) { row["健康"] = .string(health) }
            // 只留「日期」那种空行没有信息量，不如不传。
            return row.count > 1 ? .object(row) : nil
        }
        if !previous.isEmpty { root["前两天"] = .array(previous) }

        if ordered.count >= 3 {
            let trained = ordered.filter { $0.log.confirmedTraining.completedSets > 0 }.count
            // 仅用含已知营养的日期作分母，避免未填营养的餐食把日均拉向 0。
            let withKnownMeals = ordered.filter { $0.log.meals.contains(where: { $0.nutritionKnown != false }) }
            var week: [String: JSONValue] = [
                "统计天数": .number(Double(ordered.count)),
                "有训练的天数": .number(Double(trained))
            ]
            if !withKnownMeals.isEmpty {
                let calories = withKnownMeals.reduce(0.0) { $0 + $1.log.calories } / Double(withKnownMeals.count)
                let protein = withKnownMeals.reduce(0.0) { $0 + $1.log.protein } / Double(withKnownMeals.count)
                week["日均热量"] = .number(calories.rounded())
                week["日均蛋白"] = .number(protein.rounded())
            }
            var muscleSets: [String: Int] = [:]
            for item in ordered.suffix(7) {
                for ex in item.log.exercises {
                    let c = ex.sets.filter(\.validCompletion).count
                    if c > 0 {
                        let m = ex.muscle.trimmingCharacters(in: .whitespacesAndNewlines)
                        muscleSets[m.isEmpty ? "其他" : m, default: 0] += c
                    }
                }
            }
            if !muscleSets.isEmpty {
                let top = muscleSets.sorted { $0.value > $1.value }.prefix(6).map { "\($0.key)\($0.value)组" }
                week["近7日肌群组数"] = .string(top.joined(separator: "、"))
            }
            let sleeps = ordered.compactMap { $0.log.health?.nightSleep?.value ?? $0.log.health?.sleep?.value }.filter { $0 > 0 }
            if sleeps.count >= 2 {
                week["近期均睡眠"] = .string(String(format: "%.1f小时", sleeps.reduce(0, +) / Double(sleeps.count)))
            }
            let rhrs = ordered.compactMap { $0.log.health?.restingHeartRate?.value }.filter { $0 > 0 }
            if rhrs.count >= 2 {
                week["近期均静息心率"] = .string("\(Int((rhrs.reduce(0, +) / Double(rhrs.count)).rounded()))bpm")
            }
            root["近七日"] = .object(week)
        }

        // 合并手动体重与可信 Apple 健康体重，避免手动称重用户丢失体重趋势；仅两次以上测量才谈趋势。
        let masses = ordered.compactMap { item -> Double? in
            if let manual = item.log.bodyWeight?.measuredKilograms, manual > 20, manual < 400 { return manual }
            if let hk = item.log.health?.bodyMass?.value, hk > 20, hk < 400 { return hk }
            return nil
        }
        if masses.count >= 2, let first = masses.first, let last = masses.last {
            root["体重趋势"] = .string("\(number(first)) → \(number(last)) kg（\(masses.count) 次测量）")
        }

        // 明天的安排：这是「按计划提醒」的前提，否则模型只能泛泛说「明天继续加油」。
        if let tomorrow, !tomorrow.log.exercises.isEmpty {
            let planned = tomorrow.log.exercises.prefix(6).map { exercise -> JSONValue in
                let sets = max(1, exercise.sets.count)
                let reps = exercise.sets.first?.reps ?? 0
                return .string(reps > 0 ? "\(exercise.displayName) \(sets) 组 × \(reps) 次" : "\(exercise.displayName) \(sets) 组")
            }
            root["明日安排"] = .object([
                "日期": .string(ClubDates.key(tomorrow.date)),
                "计划": .array(planned)
            ])
        }

        if let target, target.generalGuidanceOnly != true {
            root["饮食目标"] = .object([
                "热量上限": .number(target.caloriesMax.rounded()),
                "蛋白质下限": .number(target.proteinMin.rounded())
            ])
        }
        if let goalText, !goalText.trimmingCharacters(in: .whitespaces).isEmpty {
            root["训练目标"] = .string(goalText)
        }

        return root.isEmpty ? nil : .object(root)
    }

    private static func trainingLine(_ log: DayLog) -> String? {
        let rows = log.exercises.compactMap { exercise -> String? in
            let done = exercise.sets.filter(\.validCompletion)
            guard !done.isEmpty else { return nil }
            // 只报最大重量，够模型判断强度，也不会把一串组数据灌进去。
            let top = done.map(\.weight).filter { $0 > 0 }.max()
            let weight = top.map { " \(number($0))kg" } ?? ""
            return "\(exercise.displayName) \(done.count) 组\(weight)"
        }
        return rows.isEmpty ? nil : rows.prefix(6).joined(separator: "、")
    }

    private static func healthLine(_ health: HealthDay?) -> String? {
        guard let health else { return nil }
        var parts: [String] = []
        if let sleep = health.nightSleep?.value ?? health.sleep?.value, sleep > 0 {
            parts.append("睡眠 \(String(format: "%.1f", sleep)) 小时")
        }
        if let steps = health.steps?.value, steps > 0 { parts.append("步数 \(Int(steps.rounded()))") }
        if let rhr = health.restingHeartRate?.value, rhr > 0 { parts.append("静息心率 \(Int(rhr.rounded())) bpm") }
        if let active = health.activeEnergy?.value, active > 0 { parts.append("活动消耗 \(Int(active.rounded())) kcal") }
        if let mass = health.bodyMass?.value, mass > 0 { parts.append("体重 \(number(mass)) kg") }
        return parts.isEmpty ? nil : parts.joined(separator: "  ")
    }

    private static func number(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value.rounded())) : String(format: "%.1f", value)
    }
}

// MARK: - AI 计划重点部位严格过滤与对话微调引擎

enum AIPlanFocusFilter {
    static let standardParts = ["胸", "背", "肩", "臀腿", "手臂", "核心"]

    static func parseParts(from raw: String) -> [String] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "全身均衡", trimmed != "全身" else { return [] }
        let tokens = trimmed
            .split(whereSeparator: { ["、", ",", "，", " ", "/", "|", "+"].contains($0) })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != "全身均衡" && $0 != "全身" }
        var matched: [String] = []
        for token in tokens {
            let explicit = standardParts.filter { token.contains($0) }
            let parts = explicit.isEmpty ? canonicalPart(for: token).map { [$0] } ?? [] : explicit
            for part in parts where !matched.contains(part) { matched.append(part) }
        }
        return matched
    }

    static func canonicalPart(for muscle: String, exerciseName: String = "") -> String? {
        let m = muscle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let n = exerciseName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        func check(_ text: String) -> String? {
            guard !text.isEmpty else { return nil }
            if standardParts.contains(text) { return text }
            if ["卷腹", "悬垂举腿", "平板支撑", "死虫", "反向卷腹", "side plank"].contains(where: text.contains) { return "核心" }
            if ["反向飞鸟", "侧平举", "前平举", "面拉", "overhead press", "lateral raise", "face pull"].contains(where: text.contains) { return "肩" }
            if ["腿", "臀", "股", "腘", "小腿", "深蹲", "倒蹬", "腿举", "腿弯举", "腿屈伸", "硬拉", "分腿蹲", "箭步", "弓步", "hip", "glute", "leg", "quad", "ham", "calf", "squat", "lunge", "deadlift"]
                .contains(where: { text.contains($0) }) { return "臀腿" }
            if ["胸", "卧推", "飞鸟", "夹胸", "俯卧撑", "chest", "pec", "bench press", "push up", "push-up", "fly"]
                .contains(where: { text.contains($0) }) { return "胸" }
            if ["背", "划船", "下拉", "引体", "直臂下压", "背阔", "斜方", "山羊挺身", "back", "lat pulldown", "row", "pull up", "pulldown", "pullover"]
                .contains(where: { text.contains($0) }) { return "背" }
            if ["肩", "三角", "推举", "侧平举", "前平举", "面拉", "shoulder", "delt", "lateral raise", "overhead press"]
                .contains(where: { text.contains($0) }) { return "肩" }
            if ["手臂", "二头", "三头", "肱二", "肱三", "弯举", "臂屈伸", "绳索下压", "前臂", "arm", "bicep", "tricep", "curl", "extension", "dip"]
                .contains(where: { text.contains($0) }) { return "手臂" }
            if ["核心", "腹", "腰腹", "平板支撑", "卷腹", "举腿", "死虫", "俄式转体", "core", "abs", "plank", "crunch"]
                .contains(where: { text.contains($0) }) { return "核心" }
            return nil
        }
        if ["深蹲", "倒蹬", "腿举", "腿弯举", "腿屈伸", "硬拉", "箭步蹲", "弓步", "squat", "lunge", "deadlift"].contains(where: n.contains) {
            return "臀腿"
        }
        return check(m) ?? check(n)
    }

    static func matches(_ exercise: AIPlanExercise, parts: [String]) -> Bool {
        guard !parts.isEmpty else { return true }
        guard let part = canonicalPart(for: exercise.muscle, exerciseName: exercise.displayName) else { return false }
        return parts.contains(part)
    }

    struct SessionTemplate {
        let part: String
        let label: String
        let exercises: [AIPlanExercise]
    }

    static func templates(forFocusParts parts: [String], home: Bool, goal: String, experience: String) -> [SessionTemplate] {
        let isCut = goal.contains("减脂")
        let repsMain = isCut ? 12 : 10
        let repsIso = isCut ? 15 : 12
        let setsMain = experience.contains("新手") ? 3 : 4

        func makeSets(_ count: Int, reps: Int) -> [AIPlanSet] {
            (0..<count).map { _ in AIPlanSet(weight: nil, reps: reps) }
        }
        func ex(_ name: String, _ muscle: String, sets: Int, reps: Int, rest: Int, query: String? = nil) -> AIPlanExercise {
            AIPlanExercise(name: name, muscle: muscle, sets: makeSets(sets, reps: reps), library_query: query ?? name, rest_seconds: rest)
        }

        let byPart: [String: SessionTemplate] = home ? [
            "胸": SessionTemplate(part: "胸", label: "居家胸部重点", exercises: [
                ex("标准俯卧撑", "胸", sets: setsMain, reps: repsMain, rest: 75, query: "俯卧撑"),
                ex("哑铃地板卧推", "胸", sets: setsMain, reps: repsMain, rest: 90, query: "哑铃卧推"),
                ex("哑铃上斜飞鸟", "胸", sets: 3, reps: repsIso, rest: 60, query: "哑铃飞鸟"),
                ex("窄距俯卧撑", "胸", sets: 3, reps: repsIso, rest: 60, query: "俯卧撑")
            ]),
            "背": SessionTemplate(part: "背", label: "居家背部重点", exercises: [
                ex("单臂哑铃划船", "背", sets: setsMain, reps: repsMain, rest: 90, query: "哑铃划船"),
                ex("俯身哑铃划船", "背", sets: setsMain, reps: repsMain, rest: 90, query: "俯身划船"),
                ex("哑铃仰卧直臂上拉", "背", sets: 3, reps: repsIso, rest: 75, query: "直臂上拉"),
                ex("超人背伸展", "背", sets: 3, reps: repsIso, rest: 45, query: "超人")
            ]),
            "肩": SessionTemplate(part: "肩", label: "居家肩部重点", exercises: [
                ex("坐姿哑铃推举", "肩", sets: setsMain, reps: repsMain, rest: 90, query: "哑铃推举"),
                ex("哑铃侧平举", "肩", sets: 4, reps: repsIso, rest: 60, query: "侧平举"),
                ex("俯身哑铃反向飞鸟", "肩", sets: 3, reps: repsIso, rest: 60, query: "反向飞鸟"),
                ex("哑铃前平举", "肩", sets: 3, reps: repsIso, rest: 60, query: "前平举")
            ]),
            "臀腿": SessionTemplate(part: "臀腿", label: "居家臀腿重点", exercises: [
                ex("哑铃高脚杯深蹲", "臀腿", sets: setsMain, reps: repsMain, rest: 90, query: "高脚杯深蹲"),
                ex("哑铃罗马尼亚硬拉", "臀腿", sets: setsMain, reps: repsMain, rest: 90, query: "罗马尼亚硬拉"),
                ex("保加利亚分腿蹲", "臀腿", sets: 3, reps: repsMain, rest: 75, query: "分腿蹲"),
                ex("负重臀桥", "臀腿", sets: 3, reps: repsIso, rest: 60, query: "臀桥")
            ]),
            "手臂": SessionTemplate(part: "手臂", label: "居家手臂重点", exercises: [
                ex("站姿哑铃弯举", "手臂", sets: setsMain, reps: repsIso, rest: 60, query: "哑铃弯举"),
                ex("哑铃锤式弯举", "手臂", sets: 3, reps: repsIso, rest: 60, query: "锤式弯举"),
                ex("哑铃颈后臂屈伸", "手臂", sets: setsMain, reps: repsIso, rest: 60, query: "臂屈伸"),
                ex("板凳臂屈伸", "手臂", sets: 3, reps: repsIso, rest: 60, query: "臂屈伸")
            ]),
            "核心": SessionTemplate(part: "核心", label: "居家核心重点", exercises: [
                AIPlanExercise(name: "平板支撑", muscle: "核心", sets: (0..<3).map { _ in AIPlanSet(weight: nil, reps: 0, durationSeconds: 60) }, library_query: "平板支撑", rest_seconds: 45),
                ex("仰卧卷腹", "核心", sets: 3, reps: 15, rest: 45, query: "卷腹"),
                ex("死虫式核心控制", "核心", sets: 3, reps: 12, rest: 45, query: "死虫"),
                ex("俄罗斯转体", "核心", sets: 3, reps: 16, rest: 45, query: "俄罗斯转体")
            ])
        ] : [
            "胸": SessionTemplate(part: "胸", label: "胸部重点分化", exercises: [
                ex("平板杠铃卧推", "胸", sets: setsMain, reps: repsMain, rest: 120, query: "杠铃卧推"),
                ex("上斜哑铃卧推", "胸", sets: setsMain, reps: repsMain, rest: 90, query: "上斜哑铃卧推"),
                ex("蝴蝶机夹胸", "胸", sets: 3, reps: repsIso, rest: 60, query: "蝴蝶机夹胸"),
                ex("双杠臂屈伸（偏胸）", "胸", sets: 3, reps: repsMain, rest: 75, query: "双杠臂屈伸")
            ]),
            "背": SessionTemplate(part: "背", label: "背部重点分化", exercises: [
                ex("高位下拉", "背", sets: setsMain, reps: repsMain, rest: 90, query: "高位下拉"),
                ex("坐姿绳索划船", "背", sets: setsMain, reps: repsMain, rest: 90, query: "坐姿划船"),
                ex("单臂哑铃划船", "背", sets: 3, reps: repsMain, rest: 75, query: "哑铃划船"),
                ex("直臂绳索下压", "背", sets: 3, reps: repsIso, rest: 60, query: "直臂下压")
            ]),
            "肩": SessionTemplate(part: "肩", label: "肩部重点分化", exercises: [
                ex("坐姿哑铃推举", "肩", sets: setsMain, reps: repsMain, rest: 90, query: "哑铃推举"),
                ex("哑铃侧平举", "肩", sets: 4, reps: repsIso, rest: 60, query: "侧平举"),
                ex("绳索面拉", "肩", sets: 3, reps: repsIso, rest: 60, query: "面拉"),
                ex("器械反向飞鸟", "肩", sets: 3, reps: repsIso, rest: 60, query: "反向飞鸟")
            ]),
            "臀腿": SessionTemplate(part: "臀腿", label: "臀腿重点分化", exercises: [
                ex("杠铃深蹲", "臀腿", sets: setsMain, reps: repsMain, rest: 120, query: "深蹲"),
                ex("器械倒蹬", "臀腿", sets: setsMain, reps: repsMain, rest: 90, query: "倒蹬"),
                ex("坐姿腿弯举", "臀腿", sets: 3, reps: repsIso, rest: 60, query: "腿弯举"),
                ex("坐姿腿屈伸", "臀腿", sets: 3, reps: repsIso, rest: 60, query: "腿屈伸")
            ]),
            "手臂": SessionTemplate(part: "手臂", label: "手臂重点分化", exercises: [
                ex("杠铃弯举", "手臂", sets: setsMain, reps: repsMain, rest: 75, query: "杠铃弯举"),
                ex("哑铃锤式弯举", "手臂", sets: 3, reps: repsIso, rest: 60, query: "锤式弯举"),
                ex("龙门架绳索下压", "手臂", sets: setsMain, reps: repsIso, rest: 60, query: "绳索下压"),
                ex("绳索过顶臂屈伸", "手臂", sets: 3, reps: repsIso, rest: 60, query: "过顶臂屈伸")
            ]),
            "核心": SessionTemplate(part: "核心", label: "核心重点分化", exercises: [
                ex("悬垂举腿", "核心", sets: 3, reps: 12, rest: 60, query: "举腿"),
                ex("绳索跪姿卷腹", "核心", sets: 3, reps: 15, rest: 60, query: "绳索卷腹"),
                AIPlanExercise(name: "平板支撑", muscle: "核心", sets: (0..<3).map { _ in AIPlanSet(weight: nil, reps: 0, durationSeconds: 60) }, library_query: "平板支撑", rest_seconds: 45),
                ex("罗马椅侧屈", "核心", sets: 3, reps: 15, rest: 45, query: "侧屈")
            ])
        ]

        let ordered = parts.isEmpty ? ["胸", "背", "臀腿", "肩"] : parts
        return ordered.compactMap { byPart[$0] }
    }

    static func enforceIfNeeded(_ result: AIResult, focus: String, venue: String, goal: String, experience: String) -> AIResult {
        let parts = parseParts(from: focus)
        guard !parts.isEmpty, let existing = result.sessions, !existing.isEmpty else { return result }
        var updated = result
        var cursor = 0
        updated.sessions = existing.map { session in
            let kept = session.exercises.filter { matches($0, parts: parts) }
            if !kept.isEmpty {
                var next = session
                if kept.count != session.exercises.count {
                    let keptParts = parts.filter { part in kept.contains { matches($0, parts: [part]) } }
                    let venueSuffix = session.label.contains("居家") || session.label.contains("在家") ? "（居家）" : ""
                    next.label = keptParts.joined(separator: "、") + "训练" + venueSuffix
                }
                next.exercises = kept
                return next
            }
            let isHome = session.label.contains("居家") || session.label.contains("在家") || venue == "在家"
            let pool = templates(forFocusParts: parts, home: isHome, goal: goal, experience: experience)
            let tpl = pool[cursor % pool.count]
            cursor += 1
            return AIPlanSession(date: session.date, label: tpl.label, exercises: tpl.exercises)
        }
        if updated.sessions != result.sessions {
            updated.explanation = nil
            updated.notes = ["本方案只安排「\(parts.joined(separator: "、"))」的动作。"]
        }
        return updated
    }
}

struct AIPlanAdjustment: Codable, Equatable {
    struct Replacement: Codable, Equatable {
        var exercise: String
        var name: String
        var query: String
        var library_id: String
        var muscle: String
        var timed: Bool
        var date: String? = nil
    }

    struct Addition: Codable, Equatable {
        var date: String? = nil
        var name: String
        var query: String
        var library_id: String
        var muscle: String
        var sets: Int
        var reps: Int
        var durationSeconds: Int? = nil
        var timed: Bool
    }

    struct SetUpdate: Codable, Equatable {
        var exercise: String
        var date: String? = nil
        var sets: Int? = nil
        var reps: Int? = nil
        var durationSeconds: Int? = nil
    }

    var reply: String
    var exclude_parts: [String]
    var remove_dates: [String]
    var remove_exercises: [String]
    var replacements: [Replacement]
    var additions: [Addition]
    var set_updates: [SetUpdate]
    var max_sets: Int?
    var max_exercises: Int?

    var hasProposedChanges: Bool {
        !exclude_parts.isEmpty || !remove_dates.isEmpty || !remove_exercises.isEmpty
            || !replacements.isEmpty || !additions.isEmpty || !set_updates.isEmpty
            || max_sets != nil || max_exercises != nil
    }

    enum CodingKeys: String, CodingKey {
        case reply, exclude_parts, remove_dates, remove_exercises, replacements, additions, set_updates, max_sets, max_exercises
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        reply = try c.decodeIfPresent(String.self, forKey: .reply) ?? ""
        exclude_parts = try c.decodeIfPresent([String].self, forKey: .exclude_parts) ?? []
        remove_dates = try c.decodeIfPresent([String].self, forKey: .remove_dates) ?? []
        remove_exercises = try c.decodeIfPresent([String].self, forKey: .remove_exercises) ?? []
        replacements = try c.decodeIfPresent([Replacement].self, forKey: .replacements) ?? []
        additions = try c.decodeIfPresent([Addition].self, forKey: .additions) ?? []
        set_updates = try c.decodeIfPresent([SetUpdate].self, forKey: .set_updates) ?? []
        max_sets = try c.decodeIfPresent(Int.self, forKey: .max_sets)
        max_exercises = try c.decodeIfPresent(Int.self, forKey: .max_exercises)
    }

    private static func matchesName(_ lhs: String, _ rhs: String) -> Bool {
        let a = lhs.trimmingCharacters(in: .whitespacesAndNewlines)
        let b = rhs.trimmingCharacters(in: .whitespacesAndNewlines)
        if a.isEmpty || b.isEmpty { return false }
        return a == b || a.caseInsensitiveCompare(b) == .orderedSame
    }

    func preview(for current: AIResult, profile: MemberProfile) -> AIResult? {
        let original = current.sessions ?? []
        let excluded = Set(exclude_parts)
        let droppedDates = Set(remove_dates)
        var sessions: [AIPlanSession] = []

        for var session in original {
            if droppedDates.contains(session.date) { continue }
            let home = isHome(session, profile: profile)
            var exercises: [AIPlanExercise] = []
            for var exercise in session.exercises {
                let part = AIPlanFocusFilter.canonicalPart(for: exercise.muscle, exerciseName: exercise.displayName)
                let shouldRemove = remove_exercises.contains { Self.matchesName($0, exercise.displayName) }
                guard !shouldRemove, !excluded.contains(part ?? "") else { continue }

                if let change = replacements.first(where: {
                    Self.matchesName($0.exercise, exercise.displayName)
                        && ($0.date == nil || $0.date == session.date)
                }) {
                    let replacementPart = AIPlanFocusFilter.canonicalPart(for: change.muscle, exerciseName: change.name)
                    if !excluded.contains(replacementPart ?? ""),
                       !(exercise.library_id == change.library_id && Self.matchesName(exercise.displayName, change.name)) {
                        exercise.name = change.name
                        exercise.muscle = change.muscle
                        exercise.library_query = change.query
                        exercise.library_id = change.library_id
                        exercise.custom_id = nil
                        exercise.custom_unit = nil
                        exercise.sets = exercise.sets.map { set in
                            change.timed
                                ? AIPlanSet(weight: nil, reps: 0, durationSeconds: set.durationSeconds ?? 30)
                                : AIPlanSet(weight: nil, reps: set.reps > 0 ? set.reps : 10)
                        }
                    }
                }

                if let upd = set_updates.first(where: {
                    Self.matchesName($0.exercise, exercise.displayName)
                        && ($0.date == nil || $0.date == session.date)
                }) {
                    let currentCount = max(1, exercise.sets.count)
                    let targetCount = max(1, min(10, upd.sets ?? currentCount))
                    let template = exercise.sets.first ?? AIPlanSet(weight: nil, reps: 10)
                    let updatedReps = upd.reps ?? (template.reps > 0 ? template.reps : 10)
                    let updatedDur = upd.durationSeconds ?? template.durationSeconds
                    if targetCount < exercise.sets.count {
                        exercise.sets = Array(exercise.sets.prefix(targetCount))
                    } else if targetCount > exercise.sets.count {
                        let extra = targetCount - exercise.sets.count
                        for _ in 0..<extra {
                            exercise.sets.append(AIPlanSet(weight: template.weight, reps: template.reps, durationSeconds: template.durationSeconds))
                        }
                    }
                    if upd.reps != nil || upd.durationSeconds != nil {
                        exercise.sets = exercise.sets.map { set in
                            if let dur = updatedDur, dur > 0 {
                                return AIPlanSet(weight: set.weight, reps: 0, durationSeconds: dur)
                            } else {
                                return AIPlanSet(weight: set.weight, reps: max(1, updatedReps), durationSeconds: nil)
                            }
                        }
                    }
                }

                if let max_sets, max_sets > 0 {
                    exercise.sets = Array(exercise.sets.prefix(max_sets))
                }
                exercises.append(exercise)
            }

            // 加入指定到当天的 additions
            for add in additions where add.date == session.date {
                let alreadyInDay = exercises.contains { $0.library_id == add.library_id || Self.matchesName($0.displayName, add.name) }
                guard !alreadyInDay else { continue }
                let setCount = max(1, min(8, add.sets))
                let sets: [AIPlanSet] = (0..<setCount).map { _ in
                    add.timed
                        ? AIPlanSet(weight: nil, reps: 0, durationSeconds: max(15, add.durationSeconds ?? 45))
                        : AIPlanSet(weight: nil, reps: max(1, add.reps > 0 ? add.reps : 10))
                }
                exercises.append(AIPlanExercise(
                    name: add.name,
                    muscle: add.muscle,
                    sets: sets,
                    library_query: add.query,
                    library_id: add.library_id
                ))
            }

            if let max_exercises, max_exercises > 0 {
                exercises = Array(exercises.prefix(max_exercises))
            }
            guard !exercises.isEmpty else { continue }
            session.exercises = exercises
            sessions.append(session)
        }

        // 未指定 date 的 additions：自动分配到最契合部位或动作数较少的训练日
        let unassignedAdditions = additions.filter { add in
            guard let d = add.date, !d.isEmpty else { return true }
            return !sessions.contains { $0.date == d }
        }
        for add in unassignedAdditions where !sessions.isEmpty {
            let addPart = AIPlanFocusFilter.canonicalPart(for: add.muscle, exerciseName: add.name)
            let candidateIndices = sessions.indices.filter { idx in
                !sessions[idx].exercises.contains { $0.library_id == add.library_id || Self.matchesName($0.displayName, add.name) }
            }
            guard !candidateIndices.isEmpty else { continue }
            let bestIdx = candidateIndices.min { a, b in
                let aMatch = sessions[a].exercises.contains { AIPlanFocusFilter.canonicalPart(for: $0.muscle, exerciseName: $0.displayName) == addPart }
                let bMatch = sessions[b].exercises.contains { AIPlanFocusFilter.canonicalPart(for: $0.muscle, exerciseName: $0.displayName) == addPart }
                if aMatch != bMatch { return aMatch }
                return sessions[a].exercises.count < sessions[b].exercises.count
            } ?? candidateIndices[0]
            let setCount = max(1, min(8, add.sets))
            let sets: [AIPlanSet] = (0..<setCount).map { _ in
                add.timed
                    ? AIPlanSet(weight: nil, reps: 0, durationSeconds: max(15, add.durationSeconds ?? 45))
                    : AIPlanSet(weight: nil, reps: max(1, add.reps > 0 ? add.reps : 10))
            }
            sessions[bestIdx].exercises.append(AIPlanExercise(
                name: add.name,
                muscle: add.muscle,
                sets: sets,
                library_query: add.query,
                library_id: add.library_id
            ))
        }

        // 更新发生变化的训练日标题
        let originalByDate = Dictionary(original.map { ($0.date, $0) }, uniquingKeysWith: { first, _ in first })
        for idx in sessions.indices {
            if let before = originalByDate[sessions[idx].date], before.exercises != sessions[idx].exercises {
                let home = isHome(before, profile: profile)
                let parts = Set(sessions[idx].exercises.compactMap {
                    AIPlanFocusFilter.canonicalPart(for: $0.muscle, exerciseName: $0.displayName)
                })
                let ordered = AIPlanFocusFilter.standardParts.filter { parts.contains($0) }
                let title = ordered.isEmpty ? "当日训练" : ordered.joined(separator: "、") + "训练"
                sessions[idx].label = home ? title + "（居家）" : title
            }
        }

        guard !sessions.isEmpty, sessions != original else { return nil }
        var result = current
        result.sessions = sessions
        result.explanation = nil
        result.notes = ["已按本次对话调整训练动作或组次。"]
        return result
    }

    private func isHome(_ session: AIPlanSession, profile: MemberProfile) -> Bool {
        profile.venue == "在家" || session.label.contains("居家") || session.label.contains("在家")
    }
}


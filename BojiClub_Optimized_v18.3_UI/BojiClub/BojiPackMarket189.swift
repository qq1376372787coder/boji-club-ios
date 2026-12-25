import SwiftUI
import UIKit

// MARK: - BUILD189 #2b：训练包市场 / 作者主页 / 评论 / 练完上报
//
// 网络请求沿用 BojiSocialAPI189：接口没上线（404/405/501/503）时显示「即将开放」，不报错、不崩溃。
// 排序只看真实使用数据（练完人数、练完率、复练率），不显示点赞数和粉丝数。
// 评论的举报 / 申诉走审核服务的 /moderation/report、/moderation/appeal（content_type = pack_comment）。

// MARK: 数据

struct BojiMarketAuthor189: Decodable, Equatable {
    let id: Int
    let name: String
}

struct BojiMarketPack189: Decodable, Identifiable, Equatable {
    let id: String
    /// 分享码：存下后靠它检查作者更新。
    let code: String?
    let author: BojiMarketAuthor189
    let completions: Int
    let completionRate: Double?
    let repeatRate: Double?
    let avgMinutes: Int?
    let official: Bool?
    let pack: BojiSharedPack189

    enum CodingKeys: String, CodingKey {
        case id, code, author, completions, official, pack
        case completionRate = "completion_rate"
        case repeatRate = "repeat_rate"
        case avgMinutes = "avg_minutes"
    }
}

struct BojiPackCompletionBody189: Encodable {
    let sessionID: String
    let date: String
    let completedSets: Int
    let totalSets: Int
    let minutes: Int?
    enum CodingKeys: String, CodingKey {
        case date, minutes
        case sessionID = "session_id"
        case completedSets = "completed_sets"
        case totalSets = "total_sets"
    }
}

enum BojiMarketText189 {
    static func stats(_ item: BojiMarketPack189) -> String {
        var parts = ["\(item.completions) 人练完"]
        if let minutes = item.avgMinutes, minutes > 0 { parts.append("平均 \(minutes) 分钟") }
        return parts.joined(separator: "  ")
    }

    static func percent(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "—" }
        return "\(Int((min(max(value, 0), 1) * 100).rounded()))%"
    }

    static func pathID(_ id: String) -> String {
        id.addingPercentEncoding(withAllowedCharacters: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))) ?? id
    }

    static func containsLink(_ text: String) -> Bool {
        let lowered = text.lowercased()
        if lowered.contains("http") || lowered.contains("www.") || lowered.contains("://") { return true }
        return lowered.range(of: "[a-z0-9-]+\\.(com|cn|net|org|app|io|top|xyz|cc|me|vip|club)\\b", options: .regularExpression) != nil
    }
}

// MARK: 公开状态（只存本机，按训练包 id）

struct BojiPackPublishRecord189: Codable, Equatable {
    var marketID: String?
    var status: String
    var reasonCategory: String?
    var appealStatus: String?
    /// 提交时训练包的版本：之后改过动作，要重新提交。
    var revision: Int

    var moderation: BojiModeration189 {
        BojiModeration189(status: status, reasonCategory: reasonCategory, appealStatus: appealStatus)
    }
}

enum BojiPackPublishStore189 {
    private static let key = "boji.packPublish189"

    static func all() -> [String: BojiPackPublishRecord189] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let value = try? JSONDecoder().decode([String: BojiPackPublishRecord189].self, from: data) else { return [:] }
        return value
    }

    static func record(for templateID: UUID) -> BojiPackPublishRecord189? {
        all()[templateID.uuidString.lowercased()]
    }

    static func set(_ record: BojiPackPublishRecord189?, for templateID: UUID) {
        var map = all()
        map[templateID.uuidString.lowercased()] = record
        if let data = try? JSONEncoder().encode(map) { UserDefaults.standard.set(data, forKey: key) }
    }
}

// MARK: 练完上报（训练完成页自动调用；服务端按完成 ≥70% 的组算「练过」，并按 session_id 去重）

@MainActor
enum BojiPackCompletionReporter189 {
    private static let key = "boji.packCompletionsReported189"

    static func report(store: AppStore, account: AccountService, date: Date, sessionID: UUID) {
        guard account.user != nil else { return }
        let log = store.log(for: date)
        let exercises = log.exercises.filter {
            ($0.workoutSessionID == nil || $0.workoutSessionID == sessionID) && ($0.planID ?? "").hasPrefix("pack-")
        }
        guard !exercises.isEmpty else { return }
        var groups: [String: [Exercise]] = [:]
        for exercise in exercises {
            guard let planID = exercise.planID else { continue }
            groups[String(planID.dropFirst(5)), default: []].append(exercise)
        }
        var minutes: Int? = nil
        if let session = log.workoutSessions?.first(where: { $0.id == sessionID }),
           let start = session.startedAt, let end = session.endedAt, end > start {
            minutes = Int(end.timeIntervalSince(start) / 60)
        }
        let sessionKey = sessionID.uuidString.lowercased()
        let reported = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        for (templateKey, list) in groups {
            guard let templateID = UUID(uuidString: templateKey) else { continue }
            let marketID = BojiPackPublishStore189.record(for: templateID)?.marketID
                ?? BojiPackOriginStore189.origin(for: templateID)?.marketID
            guard let marketID, !marketID.isEmpty else { continue }
            let tag = sessionKey + "|" + marketID
            guard !reported.contains(tag) else { continue }
            let total = list.reduce(0) { $0 + $1.sets.count }
            let completed = list.reduce(0) { $0 + $1.sets.filter { $0.completed }.count }
            guard total > 0, completed > 0 else { continue }
            let body = BojiPackCompletionBody189(sessionID: sessionKey, date: ClubDates.key(date),
                                                 completedSets: completed, totalSets: total, minutes: minutes)
            Task { @MainActor in
                let result = await BojiSocialAPI189.send(BojiOK189.self, account: account,
                                                         path: "/packs/\(BojiMarketText189.pathID(marketID))/completions",
                                                         method: "POST", body: BojiSocialAPI189.encode(body))
                if case .ok = result {
                    var done = UserDefaults.standard.stringArray(forKey: key) ?? []
                    done.append(tag)
                    UserDefaults.standard.set(Array(done.suffix(400)), forKey: key)
                }
            }
        }
    }
}

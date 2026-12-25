import Foundation
import Combine
import CryptoKit
import Security

actor ClubDiskCache {
    static let shared=ClubDiskCache()
    private var keys: [Int:SymmetricKey]=[:]
    private var erasedOwners: Set<Int>=[]
    private func folder(_ owner: Int) -> URL {
        FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("BojiClub/keepsake-cache/user-\(owner)",isDirectory:true)
    }
    private func hash(_ value: String) -> String { SHA256.hash(data:Data(value.utf8)).map{String(format:"%02x",$0)}.joined() }
    private func encryptionKey(_ owner: Int, create: Bool) throws -> SymmetricKey? {
        if let key=keys[owner] { return key }
        let query: [String:Any]=[kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:"com.bojiclub.keepsake-cache",kSecAttrAccount as String:String(owner)]
        var read=query;read[kSecReturnData as String]=true;read[kSecMatchLimit as String]=kSecMatchLimitOne
        var result: CFTypeRef?;let status=SecItemCopyMatching(read as CFDictionary,&result)
        if status == errSecSuccess, let data=result as? Data, data.count == 32 {
            let key=SymmetricKey(data:data);keys[owner]=key;return key
        }
        guard status == errSecItemNotFound else { throw AccountError.message("本机收藏缓存暂不可读取。") }
        guard create else { return nil }
        let key=SymmetricKey(size:.bits256)
        var item=query;item[kSecValueData as String]=key.withUnsafeBytes{Data($0)}
        item[kSecAttrAccessible as String]=kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(item as CFDictionary,nil) == errSecSuccess else { throw AccountError.message("本机收藏缓存暂不可保存。") }
        keys[owner]=key;return key
    }
    func load(_ name: String, owner: Int) -> Data? {
        guard !erasedOwners.contains(owner) else { return nil }
        do {
            guard let key=try encryptionKey(owner,create:false) else { return nil }
            for prefix in ["p-","n-"] {
                let file=folder(owner).appendingPathComponent(prefix+hash(name)+".bin")
                if let data=try? Data(contentsOf:file) {
                    let box=try AES.GCM.SealedBox(combined:data)
                    let value=try AES.GCM.open(box,using:key,authenticating:Data("\(owner):\(name)".utf8))
                    try? FileManager.default.setAttributes([.modificationDate:Date()],ofItemAtPath:file.path)
                    return value
                }
            }
        } catch { }
        return nil
    }
    func save(_ data: Data, name: String, owner: Int, retained: Bool = false) {
        guard !erasedOwners.contains(owner), data.count <= 4*1024*1024 else { return }
        do {
            guard let key=try encryptionKey(owner,create:true) else { return }
            var location=folder(owner)
            try FileManager.default.createDirectory(at:location,withIntermediateDirectories:true,attributes:[.protectionKey:FileProtectionType.complete])
            var values=URLResourceValues();values.isExcludedFromBackup=true;try location.setResourceValues(values)
            let digest=hash(name)
            let pinned=location.appendingPathComponent("p-"+digest+".bin")
            let keep=retained || FileManager.default.fileExists(atPath:pinned.path)
            let file=location.appendingPathComponent((keep ? "p-" : "n-")+digest+".bin")
            guard let sealed=try AES.GCM.seal(data,using:key,authenticating:Data("\(owner):\(name)".utf8)).combined else { return }
            try sealed.write(to:file,options:[.atomic,.completeFileProtection])
            if keep { try? FileManager.default.removeItem(at:location.appendingPathComponent("n-"+digest+".bin")) }
            let files=try FileManager.default.contentsOfDirectory(at:location,includingPropertiesForKeys:[.fileSizeKey,.contentModificationDateKey])
            let ordered=files.sorted {
                let left=$0.lastPathComponent.hasPrefix("p-");let right=$1.lastPathComponent.hasPrefix("p-")
                if left != right { return !left }
                return ((try? $0.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate) ?? .distantPast) < ((try? $1.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
            }
            var total=files.reduce(0){$0+((try? $1.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0)}
            for old in ordered where total > 64*1024*1024 && old != file {
                let size=(try? old.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0
                try FileManager.default.removeItem(at:old);total-=size
            }
        } catch { }
    }
    func erase(_ owner: Int) -> Bool {
        erasedOwners.insert(owner)
        do {
            let location=folder(owner)
            if FileManager.default.fileExists(atPath:location.path) { try FileManager.default.removeItem(at:location) }
            let query: [String:Any]=[kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:"com.bojiclub.keepsake-cache",kSecAttrAccount as String:String(owner)]
            let status=SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { return false }
            keys.removeValue(forKey:owner);return true
        } catch { return false }
    }
}

struct ClubSeason: Decodable, Identifiable {
    let id: Int
    let slug: String
    let title: String
    let subtitle: String
    let officialNote: String
    let rules: String
    let startsOn: String
    let endsOn: String
    let joinDeadline: String
    let accessMode: String
    /// BUILD194：赛季主题色（奖牌缎带），十六进制。老服务端没有。
    var accent: String? = nil

    enum CodingKeys: String, CodingKey {
        case id, slug, title, subtitle, rules, accent
        case officialNote = "official_note"
        case startsOn = "starts_on"
        case endsOn = "ends_on"
        case joinDeadline = "join_deadline"
        case accessMode = "access_mode"
    }
}

struct ClubSeasonTask: Decodable, Identifiable {
    let id: Int
    let title: String
    let detail: String
    let metric: String
    let target: Int
    let current: Int
    let completed: Bool
    /// BUILD191 #9：单位（天 / 组 / 次…）和分组（训练 / 饮食 / 复盘 / 分享 / 俱乐部）。老服务端没有，可空。
    var unit: String? = nil
    var group: String? = nil
    /// BUILD194：奖牌材质（bronze / silver / gold）和完成时间（奖牌背面刻的日期）。老服务端没有，可空。
    var tier: String? = nil
    var completedAt: String? = nil

    enum CodingKeys: String, CodingKey {
        case id, title, detail, metric, target, current, completed, unit, group, tier
        case completedAt = "completed_at"
    }
}

struct ClubSeasonReward: Decodable, Identifiable {
    let id: Int
    let title: String
    let detail: String
    let type: String
    let icon: String
    let unlocked: Bool
    let claimStatus: String?
    let trackingCompany: String?
    let trackingNumber: String?
    var taskID: Int? = nil
    var unlockScope: String? = nil
    var shippedAt: String? = nil
    var imagePath: String? = nil
    var imageVersion: String? = nil
    var imageSHA256: String? = nil
    var thumbnailSHA256: String? = nil
    var artworkRevision: ClubArtworkRevision? {
        guard imageVersion != nil || imageSHA256 != nil || thumbnailSHA256 != nil else { return nil }
        return ClubArtworkRevision(version:imageVersion,fullSHA256:imageSHA256,thumbnailSHA256:thumbnailSHA256)
    }
    var claimDeadline: String? = nil
    var maxPerUser: Int? = nil
    var blockedByOtherClaim: Bool? = nil
    var typeLabel: String {
        switch type { case "physical": return "实物纪念品"; case "title": return "成员称号"; default: return "电子徽章" }
    }
    var canClaim: Bool {
        type == "physical" && unlocked && blockedByOtherClaim != true && (claimStatus == nil || claimStatus == "cancelled") && (claimDeadline == nil || ClubDates.key(Date()) <= claimDeadline!)
    }

    enum CodingKeys: String, CodingKey {
        case id, title, detail, type, icon, unlocked
        case taskID = "task_id", unlockScope = "unlock_scope"
        case claimStatus = "claim_status"
        case trackingCompany = "tracking_company"
        case trackingNumber = "tracking_number"
        case shippedAt = "shipped_at"
        case blockedByOtherClaim = "blocked_by_other_claim"
        case imagePath = "image_path", claimDeadline = "claim_deadline", maxPerUser = "max_per_user"
        case imageVersion = "image_version", imageSHA256 = "image_sha256", thumbnailSHA256 = "thumbnail_sha256"
    }
}

struct ClubSeasonEnvelope: Decodable {
    let season: ClubSeason?
    let joined: Bool?
    let joinedAt: String?
    let tasks: [ClubSeasonTask]?
    let rewards: [ClubSeasonReward]?
    let announcements: [ClubAnnouncement]?
    let memberCount: Int?
    /// BUILD190：本周一（北京时间）、赛季周任务（本周进度）、每季请假条。旧服务端没有这些字段，全部可空。
    var weekStart: String? = nil
    var weeklyQuests: [ClubSeasonTask]? = nil
    var leaveSlips: Int? = nil
    var leaves: [String]? = nil
    var leavesLeft: Int? = nil

    enum CodingKeys: String, CodingKey {
        case season, joined, tasks, rewards, announcements, leaves
        case joinedAt = "joined_at"
        case memberCount = "member_count"
        case weekStart = "week_start", weeklyQuests = "weekly_quests", leaveSlips = "leave_slips", leavesLeft = "leaves_left"
    }
}

struct ClubAnnouncement: Decodable, Identifiable {
    let id: Int
    let title: String
    let body: String
    let publishedAt: String

    enum CodingKeys: String, CodingKey {
        case id, title, body
        case publishedAt = "published_at"
    }
}

struct RewardClaimDraft {
    var recipient = ""
    var phone = ""
    var region = ""
    var address = ""
    var size = ""
}

extension ClubSeasonEnvelope {
    static func debugPreview(joined: Bool = false) -> ClubSeasonEnvelope {
        let season = ClubSeason(
            id: -1001,
            slug: "debug-club-season",
            title: "十月成长季",
            subtitle: "认真完成这一期，解锁属于你的 俱乐部奖励。",
            officialNote: "这是 Debug 预览数据，不连接真实账号服务器。",
            rules: "任务进度只用于界面演示，不代表真实云端记录。",
            startsOn: "2026-09-30",
            endsOn: "2026-10-30",
            joinDeadline: "2026-10-07",
            accessMode: "included"
        )
        return ClubSeasonEnvelope(
            season: season,
            joined: joined,
            joinedAt: joined ? "2026-09-30" : nil,
            tasks: [
                ClubSeasonTask(id: -1, title: "完成 3 个训练日", detail: "完成真实训练，让节奏稳定下来。", metric: "training_days", target: 3, current: 1, completed: false),
                ClubSeasonTask(id: -2, title: "记录 5 个饮食日", detail: "每天至少记录一餐，让饮食和训练互相印证。", metric: "meal_days", target: 5, current: 2, completed: false),
                ClubSeasonTask(id: -3, title: "完成一次每周回顾", detail: "结合训练、饮食和身体感受看看这一周发生了什么。", metric: "weekly_reviews", target: 1, current: 0, completed: false),
            ],
            rewards: [
                ClubSeasonReward(id: -1, title: "First Light", detail: "俱乐部奖励", type: "badge", icon: "sparkles", unlocked: false, claimStatus: nil, trackingCompany: nil, trackingNumber: nil, taskID: -1, unlockScope: "task"),
                ClubSeasonReward(id: -2, title: "Iron Oath", detail: "俱乐部奖励", type: "badge", icon: "seal", unlocked: false, claimStatus: nil, trackingCompany: nil, trackingNumber: nil, taskID: -2, unlockScope: "task"),
                ClubSeasonReward(id: -3, title: "俱乐部奖励", detail: "本期实体纪念礼", type: "physical", icon: "gift", unlocked: false, claimStatus: nil, trackingCompany: nil, trackingNumber: nil, taskID: -3, unlockScope: "season"),
            ],
            announcements: [
                ClubAnnouncement(id: -1, title: "欢迎来到成长季", body: "完成真实记录，解锁你的 俱乐部奖励。", publishedAt: "2026-09-30")
            ],
            memberCount: 1
        )
    }
}


// MARK: - BUILD196 #2：成长季只留个人任务

extension ClubSeasonEnvelope {
    static let socialMetrics196: Set<String> = ["works_shared", "pack_shares", "squad_checkins", "squad_cheers", "squad_joined", "drift_entries", "drift_replies"]

    var hasSocialTasks196: Bool {
        ((tasks ?? []) + (weeklyQuests ?? [])).contains { Self.socialMetrics196.contains($0.metric) }
    }

    var withoutSocialTasks196: ClubSeasonEnvelope {
        let removed = Set(((tasks ?? []) + (weeklyQuests ?? [])).filter { Self.socialMetrics196.contains($0.metric) }.map(\.id))
        var copy = ClubSeasonEnvelope(
            season: season,
            joined: joined,
            joinedAt: joinedAt,
            tasks: tasks?.filter { !removed.contains($0.id) },
            rewards: rewards?.filter { reward in reward.taskID.map { !removed.contains($0) } ?? true },
            announcements: announcements,
            memberCount: memberCount
        )
        copy.weekStart = weekStart
        copy.weeklyQuests = weeklyQuests?.filter { !removed.contains($0.id) }
        copy.leaveSlips = leaveSlips
        copy.leaves = leaves
        copy.leavesLeft = leavesLeft
        return copy
    }
}

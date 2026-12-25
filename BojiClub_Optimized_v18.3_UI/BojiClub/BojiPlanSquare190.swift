import SwiftUI
import UIKit
import PhotosUI

// MARK: - BUILD190 #1：计划广场（成套计划 = 分化方式 + 周期 + 每周循环 + 加重规则）
//
// 一节训练没有借鉴价值，一套「几分化 + 练几周」的计划才有。服务端接口见 public/social190.php：
//   GET /plans（筛选） · GET /plans/{id} · POST /plans（发布，走审核） · GET /plans/mine · DELETE /plans/{id}
//   POST|DELETE /plans/{id}/follow（跟练人数）
// 训练日沿用 BUILD189 训练包的短键格式（BojiSharedPack189）；单个训练包的分享 / 市场保留，用来「只抄这一天」。
// 套用：从开始日起按周一~周日的循环，把接下来 N 周的动作逐天写进日程（不受计划草稿 28 天的限制）。

// MARK: 模型

enum BojiPlanSplit190: String, CaseIterable, Identifiable, Codable {
    case full, upperLower = "upper_lower", ppl, split3, split4, split5
    var id: String { rawValue }
    var label: String {
        switch self {
        case .full: return "全身"
        case .upperLower: return "上下肢"
        case .ppl: return "推拉腿"
        case .split3: return "三分化"
        case .split4: return "四分化"
        case .split5: return "五分化"
        }
    }
    /// 每个训练日的建议名字，发布时帮作者起名。
    var dayNames: [String] {
        switch self {
        case .full: return ["全身 A", "全身 B", "全身 C"]
        case .upperLower: return ["上肢", "下肢"]
        case .ppl: return ["推", "拉", "腿"]
        case .split3: return ["胸 + 三头", "背 + 二头", "腿 + 肩"]
        case .split4: return ["胸", "背", "腿", "肩 + 手臂"]
        case .split5: return ["胸", "背", "腿", "肩", "手臂"]
        }
    }
    /// 默认每周循环（周一 ~ 周日，nil = 休息）。
    var defaultCycle: [Int?] {
        switch self {
        case .full: return [0, nil, 1, nil, 2, nil, nil]
        case .upperLower: return [0, 1, nil, 0, 1, nil, nil]
        case .ppl: return [0, 1, 2, nil, 0, 1, nil]
        case .split3: return [0, 1, 2, nil, nil, nil, nil]
        case .split4: return [0, 1, nil, 2, 3, nil, nil]
        case .split5: return [0, 1, 2, 3, 4, nil, nil]
        }
    }
}

/// 线上字段 `level` 的取值。BUILD197-v13 起界面不再让用户选「新手 / 进阶 / 老手」（没人能给自己的计划准确定级，
/// 也没有任何筛选在用它），发布时固定写 beginner；枚举保留是为了线上数据兼容。
enum BojiPlanLevel190: String, CaseIterable, Identifiable {
    case beginner, intermediate, advanced
    var id: String { rawValue }
    var label: String {
        switch self { case .beginner: return "新手"; case .intermediate: return "进阶"; case .advanced: return "老手" }
    }
}

struct BojiPlanProgression190: Codable, Equatable {
    /// none / weight（每周 +d kg）/ reps（每周 +d 次）
    var type: String = "none"
    var delta: Double = 0
    enum CodingKeys: String, CodingKey { case type = "t", delta = "d" }

    var label: String {
        switch type {
        case "weight": return "每周 +\(BojiPlanText190.number(delta)) kg"
        case "reps": return "每周每组 +\(Int(delta)) 次"
        default: return "按自己的节奏加重"
        }
    }
}

struct BojiSharedPlan190: Codable, Equatable {
    var version = 1
    var sourcePlanID: String
    var title: String
    var notes: String = ""
    var split: String
    var weeks: Int
    var goal: String = "综合"
    var level: String = "beginner"
    /// 周一 ~ 周日，元素是 packs 的下标，nil = 休息（按星期计划为主数据，循环计划为 7 天兼容预览）。
    var cycle: [Int?]
    var progression = BojiPlanProgression190()
    var packs: [BojiSharedPack189]
    /// v28：节奏模式（"weekdays" 按星期 | "loop" 练几休几循环）。旧数据缺省为 nil（等同按星期）。
    var rhythmMode: String? = nil
    /// v28：练几休几模式的一轮真实顺序（如练 2 休 1 = [0, 1, nil]；练 3 休 1 = [0, 1, 2, nil]）。
    var loopSequence: [Int?]? = nil
    /// v28：自动识别的节奏文案（如「练 2 休 1」「每周 4 练」）。
    var rhythmLabel: String? = nil

    enum CodingKeys: String, CodingKey {
        case version = "v", sourcePlanID = "p", title = "ti", notes = "nt", split = "sp", weeks = "wk"
        case goal = "gl", level = "lv", cycle = "cy", progression = "pg", packs = "pk"
        case rhythmMode = "rm", loopSequence = "ls", rhythmLabel = "rl"
    }

    var splitKind: BojiPlanSplit190? { BojiPlanSplit190(rawValue: split) }
    var isLoop: Bool {
        rhythmMode == "loop" && (loopSequence?.count ?? 0) >= 2 && (loopSequence?.contains(where: { $0 != nil }) ?? false)
    }
    var effectiveLoopSequence: [Int?] {
        if let seq = loopSequence, seq.count >= 2, seq.contains(where: { $0 != nil }) { return seq }
        return cycle
    }
    var regular215: (Int,Int)? {
        let seq = effectiveLoopSequence
        let n = seq.prefix { $0 != nil }.count
        let r = seq.dropFirst(n).prefix { $0 == nil }.count
        guard n > 0, seq.count % (n+r) == 0, seq.indices.allSatisfy({ (seq[$0] != nil) == ($0 % (n+r) < n) }) else { return nil }
        return (n,r)
    }
    var loopTrainCount: Int { regular215?.0 ?? 0 }
    var loopRestCount: Int { regular215?.1 ?? 0 }
    var span215: String { isLoop ? "\(weeks * 7) 天" : "\(weeks) 周" }
    func rhythm215(_ n: Int, _ rest: Int) -> Self {
        guard isLoop, (1...6).contains(n), (1...3).contains(rest), (1...7).contains(packs.count) else { return self }
        var next = self
        var sequence = [Int?]()
        var k = 0
        repeat {
            for _ in 0..<n { sequence.append(k); k = (k+1) % packs.count }
            sequence += [Int?](repeating: nil, count: rest)
        } while k != 0
        guard sequence.count <= 63 else { return self }
        next.loopSequence = sequence
        next.cycle = Self.compatWeeklyCycle(from: sequence)
        next.rhythmLabel = "练 \(n) 休 \(rest)"
        return next
    }
    var trainingDays: Int {
        if isLoop {
            let seq = effectiveLoopSequence
            return max(1, min(7, Int((Double(seq.compactMap { $0 }.count) / Double(max(1, seq.count)) * 7.0).rounded())))
        }
        return cycle.compactMap { $0 }.count
    }

    /// 简短节奏标签：如「练 2 休 1」「每周 4 练」。
    var detectedRhythmShort: String {
        if isLoop && regular215 == nil { return "\(effectiveLoopSequence.count) 天组合循环" }
        if !isLoop, let rl = rhythmLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !rl.isEmpty {
            return rl
        }
        if isLoop {
            return loopRestCount > 0 ? "练 \(loopTrainCount) 休 \(loopRestCount)" : "每天循环（\(loopTrainCount) 日轮换）"
        }
        let d = cycle.compactMap { $0 }.count
        return "每周 \(max(1, d)) 练"
    }

    /// 详细节奏说明：用于发布页与详情页自动展示，替代晦涩的手动分化选择。
    var detectedRhythmDetail: String {
        if isLoop {
            return "\(detectedRhythmShort)，\(packs.count) 个训练日，\(effectiveLoopSequence.count) 天一轮"
        }
        let names = cycle.enumerated().compactMap { idx, slot -> String? in
            guard slot != nil, BojiPlanText190.weekdays.indices.contains(idx) else { return nil }
            return "周" + BojiPlanText190.weekdays[idx]
        }
        if names.isEmpty { return detectedRhythmShort }
        return "\(detectedRhythmShort)  " + names.joined(separator: "、")
    }

    /// 筛选用的标准节奏键（如 "loop_2_1"、"loop_3_1"、"loop_1_1"、"week_3" 等）。
    var rhythmFilterKey: String {
        if isLoop { return "loop_\(loopTrainCount)_\(loopRestCount)" }
        return "week_\(cycle.compactMap { $0 }.count)"
    }

    /// 从任意循环序列生成合法的 7 天兼容 cycle（确保每个 pack 至少出现一次，且尽量不把同一训练日背靠背堆在周末）。
    static func compatWeeklyCycle(from loop: [Int?]) -> [Int?] {
        guard !loop.isEmpty else { return Array(repeating: nil, count: 7) }
        var out: [Int?] = []
        out.reserveCapacity(7)
        for i in 0..<7 {
            out.append(loop[i % loop.count])
        }
        // 如果第 7 天恰好和第 1 天同一训练日（如 3 天循环的 [0,1,nil,0,1,nil,0] 跨周连练 3 天），
        // 兼容预览把周日置休，避免旧版周历把周日也错排成连续训练日。
        if loop.count < 7, let first = out.first ?? nil, let last = out.last ?? nil, first == last {
            let otherCount = out.dropLast().compactMap { $0 }.filter { $0 == last }.count
            if otherCount > 0 { out[6] = nil }
        }
        return out
    }
}

extension BojiSharedPlan190 {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        sourcePlanID = try c.decodeIfPresent(String.self, forKey: .sourcePlanID) ?? ""
        title = try c.decode(String.self, forKey: .title)
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        split = try c.decodeIfPresent(String.self, forKey: .split) ?? "full"
        weeks = try c.decodeIfPresent(Int.self, forKey: .weeks) ?? 4
        goal = try c.decodeIfPresent(String.self, forKey: .goal) ?? "综合"
        level = try c.decodeIfPresent(String.self, forKey: .level) ?? "beginner"
        var raw = try c.decodeIfPresent([Int?].self, forKey: .cycle) ?? []
        if raw.count < 7 { raw += Array(repeating: nil, count: 7 - raw.count) }
        cycle = Array(raw.prefix(7))
        progression = try c.decodeIfPresent(BojiPlanProgression190.self, forKey: .progression) ?? BojiPlanProgression190()
        packs = try c.decodeIfPresent([BojiSharedPack189].self, forKey: .packs) ?? []
        rhythmMode = try c.decodeIfPresent(String.self, forKey: .rhythmMode)
        loopSequence = try c.decodeIfPresent([Int?].self, forKey: .loopSequence)
        rhythmLabel = try c.decodeIfPresent(String.self, forKey: .rhythmLabel)
    }
}

struct BojiPlanCard190: Decodable, Identifiable, Equatable {
    struct Author: Decodable, Equatable { let id: Int; let name: String }
    let id: String
    let title: String
    let split: String
    let splitLabel: String?
    let weeks: Int
    let daysPerWeek: Int
    let goal: String
    let level: String
    let estMinutes: Int
    let equipment: [String]
    let official: Bool
    let author: Author
    let followers: Int
    let myStartedOn: String?
    let plan: BojiSharedPlan190
    let moderation: BojiModeration189?
    let publishedAt: String?
    let likes: Int?
    let myLiked: Bool?
    let commentsCount: Int?
    let coverStyle: String?
    let coverPhotoURL: String?

    enum CodingKeys: String, CodingKey {
        case id, title, split, weeks, goal, level, equipment, official, author, followers, plan, moderation, likes
        case splitLabel = "split_label", daysPerWeek = "days_per_week", estMinutes = "est_minutes", myStartedOn = "my_started_on"
        case publishedAt = "published_at", myLiked = "my_liked", commentsCount = "comments_count"
        case coverStyle = "cover_style", coverPhotoURL = "cover_photo_url"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        split = try c.decode(String.self, forKey: .split)
        splitLabel = try c.decodeIfPresent(String.self, forKey: .splitLabel)
        weeks = try c.decode(Int.self, forKey: .weeks)
        daysPerWeek = try c.decode(Int.self, forKey: .daysPerWeek)
        goal = try c.decode(String.self, forKey: .goal)
        level = try c.decode(String.self, forKey: .level)
        estMinutes = try c.decode(Int.self, forKey: .estMinutes)
        equipment = try c.decodeIfPresent([String].self, forKey: .equipment) ?? []
        official = try c.decodeIfPresent(Bool.self, forKey: .official) ?? false
        author = try c.decode(Author.self, forKey: .author)
        followers = try c.decodeIfPresent(Int.self, forKey: .followers) ?? 0
        myStartedOn = try c.decodeIfPresent(String.self, forKey: .myStartedOn)
        plan = try c.decode(BojiSharedPlan190.self, forKey: .plan)
        moderation = try c.decodeIfPresent(BojiModeration189.self, forKey: .moderation)
        publishedAt = try c.decodeIfPresent(String.self, forKey: .publishedAt)
        likes = try c.decodeIfPresent(Int.self, forKey: .likes)
        myLiked = try c.decodeIfPresent(Bool.self, forKey: .myLiked)
        commentsCount = try c.decodeIfPresent(Int.self, forKey: .commentsCount)
        coverStyle = try c.decodeIfPresent(String.self, forKey: .coverStyle)
        coverPhotoURL = try c.decodeIfPresent(String.self, forKey: .coverPhotoURL)
    }

    var equipmentLabel: String { equipment.isEmpty ? "徒手" : equipment.prefix(3).joined(separator: "、") + (equipment.count > 3 ? " 等" : "") }

    /// 社区榜单综合热度分（真实跟练人数 + 点赞数）。
    var hotScore: Int { followers * 3 + (likes ?? 0) }

    /// 「你已跟练到第 X 周」：从开始日算，超过周期就封顶。
    var myWeek: Int? {
        guard let key = myStartedOn, let start = ClubDates.date(fromKey: key) else { return nil }
        let calendar = ClubDates.calendar
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: start), to: calendar.startOfDay(for: Date())).day ?? 0
        guard days >= 0 else { return nil }
        return min(weeks, days / 7 + 1)
    }
}

struct BojiPlanList190: Decodable { let plans: [BojiPlanCard190] }
struct BojiPlanDetail190: Decodable { let plan: BojiPlanCard190 }
struct BojiPlanPublishBody190: Encodable {
    let plan: BojiSharedPlan190
    var coverStyle: String? = nil
    var coverImageBase64: String? = nil
    enum CodingKeys: String, CodingKey {
        case plan
        case coverStyle = "cover_style"
        case coverImageBase64 = "cover_image_base64"
    }
}
struct BojiPlanPublishResult190: Decodable {
    let planID: String
    let status: String?
    let coverStyle: String?
    let coverPhotoURL: String?
    enum CodingKeys: String, CodingKey {
        case status
        case planID = "plan_id"
        case coverStyle = "cover_style"
        case coverPhotoURL = "cover_photo_url"
    }
}
struct BojiPlanFollowBody190: Encodable {
    let startedOn: String
    enum CodingKeys: String, CodingKey { case startedOn = "started_on" }
}
struct BojiPlanFollowResult190: Decodable { let followers: Int? }
struct BojiPlanLikeResult197: Decodable { let ok: Bool?; let likes: Int?; let liked: Bool? }

struct BojiPlanComment197: Decodable, Identifiable, Equatable {
    struct Author: Decodable, Equatable { let id: Int; let name: String }
    let id: String
    let planID: String
    let author: Author
    let body: String
    let createdAt: String?
    let isMine: Bool
    let isPlanAuthor: Bool
    let isFollowing: Bool
    let moderation: BojiModeration189?

    enum CodingKeys: String, CodingKey {
        case id, author, body, moderation
        case planID = "plan_id"
        case createdAt = "created_at"
        case isMine = "is_mine"
        case isPlanAuthor = "is_plan_author"
        case isFollowing = "is_following"
    }
}
struct BojiPlanCommentList197: Decodable { let comments: [BojiPlanComment197]; let total: Int? }
struct BojiPlanCommentCreateBody197: Encodable { let body: String }
struct BojiPlanCommentCreateResult197: Decodable {
    let comment: BojiPlanComment197
    let status: String?
    let reasonCategory: String?
    enum CodingKeys: String, CodingKey {
        case comment, status
        case reasonCategory = "reason_category"
    }
}

enum BojiPlanText190 {
    static let weekdays = ["一", "二", "三", "四", "五", "六", "日"]
    static let goals = ["增肌", "减脂", "力量", "塑形", "综合"]
    static let weekOptions = [4, 6, 8, 12]

    static func number(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value)
    }

    /// 周一 = 0 … 周日 = 6
    static func weekdayIndex(_ date: Date) -> Int {
        (ClubDates.calendar.component(.weekday, from: date) + 5) % 7
    }

    /// 周历 / 循环格子里显示的短名：智能提取 1–2 字核心分化标签，避免出现「推·」「胸与」「背与」等生硬截断。
    static func short(_ title: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "练" }

        let punctuation = CharacterSet(charactersIn: "·•｜|:：/—-()（）[]【】、，,。. ")
        // 1. 优先识别显式前置分隔符（如「推 · 胸肩三头」→「推」，「Day 1 · 胸肩」→「胸肩」）
        let prefixDelimiters = CharacterSet(charactersIn: "·•｜|:：/—-")
        let prefixParts = trimmed
            .components(separatedBy: prefixDelimiters)
            .map { $0.trimmingCharacters(in: punctuation) }
            .filter { !$0.isEmpty }
        if prefixParts.count >= 2 {
            let first = prefixParts[0]
            let isDayMarker = first.lowercased().hasPrefix("day")
                || (first.lowercased().hasPrefix("d") && !first.dropFirst().isEmpty && first.dropFirst().allSatisfy(\.isNumber))
                || (first.hasPrefix("第") && first.hasSuffix("天"))
            let chosen = isDayMarker ? prefixParts[1] : first
            if chosen.count <= 2 { return chosen }
            return compactSegment(chosen, punctuation: punctuation)
        }

        return compactSegment(trimmed, punctuation: punctuation)
    }

    private static func compactSegment(_ raw: String, punctuation: CharacterSet) -> String {
        // 2. 识别连接词（「胸与三头」→「胸三」，「背与二头」→「背二」，「下肢+核心」→「下肢」）
        let joinSeparators = ["与", "和", "及", "+", "＋", "&", "、"]
        for sep in joinSeparators where raw.contains(sep) {
            let parts = raw
                .components(separatedBy: sep)
                .map { $0.trimmingCharacters(in: punctuation) }
                .filter { !$0.isEmpty }
            if parts.count >= 2 {
                if parts[0].count == 1 {
                    return parts[0] + String(parts[1].prefix(1))
                }
                return String(parts[0].prefix(2))
            }
        }
        let cleaned = raw.unicodeScalars.filter { !punctuation.contains($0) }
        let text = String(String.UnicodeScalarView(cleaned))
        return text.isEmpty ? "练" : String(text.prefix(2))
    }

}

// MARK: 分化周历（列表、详情、分享卡共用）

struct BojiPlanWeekGrid190: View {
    let plan: BojiSharedPlan190
    var cellHeight: CGFloat = 44
    var showWeekdays = true

    var body: some View {
        Group {
            if plan.isLoop {
                let seq = plan.effectiveLoopSequence
                VStack(alignment: .leading, spacing: 8) {
                    if seq.count <= 7 {
                        HStack(spacing: 6) {
                            ForEach(Array(seq.enumerated()), id: \.offset) { idx, slot in
                                VStack(spacing: 5) {
                                    if showWeekdays {
                                        Text("第\(idx + 1)天")
                                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                                            .foregroundStyle(BojiColor.textTertiary)
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.8)
                                    }
                                    cell(slot)
                                }
                                .frame(maxWidth: .infinity)
                            }
                        }
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 48))], spacing: 6) {
                            ForEach(Array(seq.enumerated()), id: \.offset) { idx, slot in
                                VStack(spacing: 5) {
                                    if showWeekdays {
                                        Text("第\(idx + 1)天")
                                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                                            .foregroundStyle(BojiColor.textTertiary)
                                            .lineLimit(1)
                                    }
                                    cell(slot)
                                }
                                .frame(maxWidth: .infinity)
                            }
                        }
                    }
                    if showWeekdays {
                        Text("按「\(plan.detectedRhythmShort)」顺序循环，不受固定星期限制")
                            .font(.caption)
                            .foregroundStyle(BojiColor.textTertiary)
                    }
                }
            } else {
                HStack(spacing: 6) {
                    ForEach(0..<7, id: \.self) { day in
                        let slot = plan.cycle.indices.contains(day) ? plan.cycle[day] : nil
                        VStack(spacing: 5) {
                            if showWeekdays {
                                Text(BojiPlanText190.weekdays[day])
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(BojiColor.textTertiary)
                            }
                            cell(slot)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibility)
    }

    @ViewBuilder private func cell(_ slot: Int?) -> some View {
        if let slot, plan.packs.indices.contains(slot) {
            Text(BojiPlanText190.short(plan.packs[slot].title))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(BojiColor.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity, minHeight: cellHeight)
                .background(
                    BojiColor.inkPrimary.opacity(0.08),
                    in: RoundedRectangle(cornerRadius: BojiDS3.Radius.small, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: BojiDS3.Radius.small, style: .continuous)
                        .strokeBorder(BojiColor.inkPrimary.opacity(0.16), lineWidth: 0.5)
                )
        } else {
            Text("休")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(BojiColor.textTertiary)
                .frame(maxWidth: .infinity, minHeight: cellHeight)
                .background(
                    BojiColor.subtleSurface.opacity(0.65),
                    in: RoundedRectangle(cornerRadius: BojiDS3.Radius.small, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: BojiDS3.Radius.small, style: .continuous)
                        .strokeBorder(BojiColor.listDivider, lineWidth: 0.5)
                )
        }
    }

    private var accessibility: String {
        if plan.isLoop {
            return plan.effectiveLoopSequence.enumerated().map { idx, slot in
                let name = slot.flatMap { plan.packs.indices.contains($0) ? plan.packs[$0].title : nil } ?? "休息"
                return "第\(idx + 1)天 \(name)"
            }.joined(separator: "，")
        }
        return (0..<7).map { day -> String in
            let slot = plan.cycle.indices.contains(day) ? plan.cycle[day] : nil
            let name = slot.flatMap { plan.packs.indices.contains($0) ? plan.packs[$0].title : nil } ?? "休息"
            return "周\(BojiPlanText190.weekdays[day]) \(name)"
        }.joined(separator: "，")
    }
}

// MARK: 套用（一键生成接下来几周的日程）

@MainActor
enum BojiPlanApplier190 {
    struct Result { let trainingDays: Int; let skipped: Int }

    static func planTag(_ id: String) -> String { "plan190-" + id.lowercased() }

    /// BUILD216 #4：每次加入 / 重新应用广场计划生成独立实例 ID，避免旧实例的 `planActions(ended)` 污染新加入的计划变成僵尸计划。
    static func instanceTag(_ id: String) -> String {
        planTag(id) + "/" + UUID().uuidString.prefix(8).lowercased()
    }

    /// 判断某条本地 ManagedPlan.id 是否属于指定的广场计划 cardID（兼容旧版无后缀 ID 与新版 `/xxxx` 实例 ID）。
    static func matchesPlan(_ managedID: String, cardID: String) -> Bool {
        let base = planTag(cardID)
        let lower = managedID.lowercased()
        return lower == base || lower.hasPrefix(base + "/")
    }

    /// 从本地 ManagedPlan.id 反解广场计划原始 cardID（用于结束计划时同步取消服务端跟练态）。
    static func squareCardID(from managedID: String) -> String? {
        let lower = managedID.lowercased()
        guard lower.hasPrefix("plan190-") else { return nil }
        let body = String(managedID.dropFirst("plan190-".count))
        let cardID = body.split(separator: "/", maxSplits: 1).first.map(String.init) ?? body
        return cardID.isEmpty ? nil : cardID
    }

    struct Slot215: Identifiable {
        let id: String
        let offset: Int
        let pack: Int?
        let busy: Bool
    }
    struct Schedule215 {
        var rows = [Slot215]()
        var remove = Set<String>()
        var complete = false
        var failureReason: String? = nil
    }
    static func schedule215(_ plan: BojiSharedPlan190, id: String, start: Date, delay: Bool, replace: Bool, store: AppStore) -> Schedule215 {
        var result = Schedule215()
        let calendar = ClubDates.calendar
        let first = calendar.startOfDay(for: start)
        let today = calendar.startOfDay(for: Date())
        guard first >= today else {
            result.failureReason = "开始日期早于今天，请重新选择今天或之后的日期。"
            return result
        }
        guard plan.isLoop, (1...7).contains(plan.packs.count), plan.effectiveLoopSequence.count <= 63 else {
            result.failureReason = "这份循环计划的节奏配置异常，暂时无法排入日历。"
            return result
        }
        let seq = plan.effectiveLoopSequence
        var known = [String: [AIPlanExercise]]()
        let firstKey = ClubDates.key(first)
        for active in store.managedPlans where (matchesPlan(active.id, cardID: id) || replace) && !store.planIsEnded(active.id) && !store.planIsArchived(active.id) {
            for session in active.version.sessions where session.date >= firstKey {
                guard let day = store.state.days[session.date], !day.exercises.isEmpty,
                      day.exercises.allSatisfy({ $0.planID == active.id && !$0.sets.contains(where: { $0.actualEntered == true }) }),
                      !PlanAdoptionRules.isProtected(day), !day.hasUnconfirmedTraining,
                      day.movedFromDate == nil, day.plannedMoveDestination == nil,
                      ClubPlanChangeRules.snapshot(day.exercises) == session.exercises else { continue }
                known[session.date] = session.exercises
            }
        }
        result.remove = Set(known.keys)
        var offset = 0
        let length = min(12, max(1, plan.weeks)) * 7
        // BUILD216 #4：取消 84 天硬扫描死上限（原逻辑 12 周计划遇任意 1 个忙碌日即必败）；允许顺延最多额外 42 天（上限 126 天）。
        let maxHorizon = min(126, length + 42)
        for n in 0..<maxHorizon {
            guard offset < length, let date = calendar.date(byAdding: .day, value: n, to: first) else { break }
            let day = store.log(for: date)
            let key = ClubDates.key(date)
            let slot = seq[offset % seq.count]
            // BUILD216 #4：用 WorkoutSessions.hasLiveSession 替代 workoutSessions?.isEmpty == false，不再把空壳场次误判为忙碌。
            let busy = known[key] == nil && (!day.exercises.isEmpty || PlanAdoptionRules.isProtected(day) || WorkoutSessions.hasLiveSession(day) || day.plannedMoveDestination != nil || day.movedFromDate != nil)
            result.rows.append(Slot215(id: key, offset: offset, pack: busy ? nil : slot, busy: busy))
            if !(delay && busy && slot != nil) { offset += 1 }
        }
        result.complete = offset == length
        if !result.complete {
            result.failureReason = "接下来已有较多日程安排，整体顺延已超出最大跨度。建议开启「替换当前计划」或改选「仅跳过当天」。"
        }
        return result
    }

    static func commit215(_ plan: BojiSharedPlan190, id: String, start: Date, schedule: Schedule215, store: AppStore, replaceExisting: Bool = false) -> Bool {
        commit215WithReason(plan, id: id, start: start, schedule: schedule, store: store, replaceExisting: replaceExisting).ok
    }

    static func commit215WithReason(_ plan: BojiSharedPlan190, id: String, start: Date, schedule: Schedule215, store: AppStore, replaceExisting: Bool = false) -> (ok: Bool, reason: String?) {
        guard schedule.complete else {
            return (false, schedule.failureReason ?? "顺延后超出可用日期范围，请调整开始日期或改选「仅跳过当天」。")
        }
        guard store.canSave else {
            return (false, "当前账号暂不可写入日历，请先检查登录或会员状态。")
        }
        let newTag = instanceTag(id)
        var changes = [String: [Exercise]]()
        var customMaps: [Int: [String: UUID]] = [:]
        var baseMoves: [Int: [ManualPlanMovement]] = [:]
        for row in schedule.rows {
            guard let slot = row.pack else { continue }
            guard plan.packs.indices.contains(slot) else {
                return (false, "计划训练日索引异常，请刷新后重试。")
            }
            let pack = plan.packs[slot]
            if customMaps[slot] == nil {
                customMaps[slot] = BojiPackImporter189.ensureCustoms(pack, store: store)
            }
            if baseMoves[slot] == nil {
                baseMoves[slot] = BojiPackImporter189.movements(pack, customMap: customMaps[slot] ?? [:], store: store, fillWeights: true)
            }
            let list = BojiPlanPackEngine.exercises(from: progressed(baseMoves[slot] ?? [], week: row.offset / 7, rule: plan.progression), sessionID: nil, planID: newTag).map { item -> Exercise in
                var copy = item; copy.origin = .plan; return copy
            }
            guard !list.isEmpty, list.count <= 30 else {
                return (false, "「\(pack.title)」暂无可写入的有效动作（或超过单日 30 个动作上限）。")
            }
            changes[row.id] = list
        }
        guard !changes.isEmpty else {
            return (false, "所选区间内每天都已有训练安排，没有写入新日程。建议选择替换现有计划或换一个开始日期。")
        }
        // BUILD216 #4：先落盘新实例，再结束旧实例（若选择替换当前计划，则结束全部其它活跃计划；否则仅结束同一广场计划的旧活跃实例，避免双活跃计划并存）。
        let saved = store.recordSquarePlan195(
            versionID: newTag,
            title: plan.title,
            start: start,
            weeks: plan.weeks,
            notes: plan.detectedRhythmDetail + "，" + plan.progression.label,
            schedule215: schedule,
            entries215: changes
        )
        guard saved else {
            return (false, store.takeMessage(fallback: "排期未能写入日历，请稍后重试。"))
        }
        if replaceExisting {
            store.endOtherPlans195(except: newTag)
        } else {
            let todayKey = ClubDates.key(Date())
            for active in store.managedPlans where active.id != newTag && matchesPlan(active.id, cardID: id) && !store.planIsEnded(active.id) && !store.planIsArchived(active.id) {
                if active.dates.contains(where: { $0 >= todayKey }) {
                    _ = store.managePlan(active.id, action: "ended")
                }
            }
        }
        return (true, nil)
    }

    /// 从 start 开始，按「练几休几循环」或「周一 ~ 周日」逐天写入 weeks 周的训练（v28：同步支持 loopSequence）。
    /// skipBusy = true 时，已经有动作的日子保持原样（不覆盖自己排好的训练）。
    static func apply(_ plan: BojiSharedPlan190, id: String, start: Date, skipBusy: Bool, store: AppStore, versionID: String? = nil) -> Result {
        let calendar = ClubDates.calendar
        let first = calendar.startOfDay(for: start)
        let tag = versionID ?? planTag(id)
        var customMaps: [Int: [String: UUID]] = [:]
        var baseMoves: [Int: [ManualPlanMovement]] = [:]
        var written = 0
        var skipped = 0
        let totalDays = max(1, min(plan.weeks, 12)) * 7
        let loopSeq = plan.isLoop ? plan.effectiveLoopSequence : nil
        for offset in 0..<totalDays {
            guard let date = calendar.date(byAdding: .day, value: offset, to: first) else { continue }
            let slot: Int?
            if let loopSeq, !loopSeq.isEmpty {
                slot = loopSeq[offset % loopSeq.count]
            } else {
                let weekday = BojiPlanText190.weekdayIndex(date)
                slot = plan.cycle.indices.contains(weekday) ? plan.cycle[weekday] : nil
            }
            guard let slot, plan.packs.indices.contains(slot) else { continue }
            if PlanAdoptionRules.isProtected(store.log(for: date)) || (skipBusy && !store.log(for: date).exercises.isEmpty) { skipped += 1; continue }
            let pack = plan.packs[slot]
            if customMaps[slot] == nil { customMaps[slot] = BojiPackImporter189.ensureCustoms(pack, store: store) }
            if baseMoves[slot] == nil {
                baseMoves[slot] = BojiPackImporter189.movements(pack, customMap: customMaps[slot] ?? [:], store: store, fillWeights: true)
            }
            let week = offset / 7
            let moves = progressed(baseMoves[slot] ?? [], week: week, rule: plan.progression)
            // BUILD196-fix 问题6(a)：计划广场套用同样是「来自计划」，显式打 origin = .plan，与临时训练/训练包区分。
            let exercises = BojiPlanPackEngine.exercises(from: moves, sessionID: nil, planID: tag).map { exercise -> Exercise in
                var copy = exercise
                copy.origin = .plan
                return copy
            }
            guard !exercises.isEmpty else { continue }
            if store.applyPlanPackDraft(exercises, on: date, mode: .replace) { written += 1 }
        }
        return Result(trainingDays: written, skipped: skipped)
    }

    /// 加重规则：第 week 周（从 0 起）在第 0 周基础上累加。
    static func progressed(_ moves: [ManualPlanMovement], week: Int, rule: BojiPlanProgression190) -> [ManualPlanMovement] {
        guard week > 0, rule.delta > 0 else { return moves }
        return moves.map { move in
            var copy = move
            guard copy.unit != "秒" else { return copy }
            switch rule.type {
            case "weight" where copy.weight > 0:
                copy.weight = min(Double(RecordLimits.maximumWeight), copy.weight + rule.delta * Double(week))
            case "reps":
                copy.reps = min(Int(RecordLimits.maximumReps), copy.reps + Int(rule.delta) * week)
            default:
                break
            }
            return copy
        }
    }
}

// MARK: 列表与筛选

@MainActor
final class BojiPlanSquareModel190: ObservableObject {
    enum Phase: Equatable { case idle, loading, ready, unavailable, failed(String) }
    @Published var phase: Phase = .idle
    @Published var plans: [BojiPlanCard190] = []
    @Published var goal = ""
    @Published var days = 0
    @Published var equipment = ""
    @Published var split = ""

    var query: String {
        var items: [String] = []
        if !goal.isEmpty { items.append("goal=" + (goal.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")) }
        if days > 0 { items.append("days=\(days)") }
        if !equipment.isEmpty { items.append("equipment=" + equipment) }
        if !split.isEmpty { items.append("split=" + split) }
        return items.isEmpty ? "" : "?" + items.joined(separator: "&")
    }

    func load(account: AccountService) async {
        if plans.isEmpty { phase = .loading }
        switch await BojiSocialAPI189.send(BojiPlanList190.self, account: account, path: "/plans" + query) {
        case .ok(let value): plans = value.plans; phase = .ready
        case .unavailable: phase = .unavailable
        case .failed(let message): phase = message.isEmpty ? .ready : .failed(message)
        }
    }
}

struct BojiPlanSquareView190: View {
    @EnvironmentObject private var account: AccountService
    @StateObject private var model = BojiPlanSquareModel190()
    @State private var composing = false

    var body: some View {
        if BojiRedesign194.enabled {
            // BUILD195 #3：计划广场（精致原生：筛选胶囊 + 大封面卡片流）。
            BojiPlanSquareFeed195(model: model, composing: $composing)
                .bojiPush(isPresented: $composing) {
                    BojiPlanComposer190()
                }
                .bojiOnChange(of: composing) { _, shown in if !shown { Task { await model.load(account: account) } } }
                .refreshable { await model.load(account: account) }
                .task { if model.phase == .idle { await model.load(account: account) } }
                .bojiOnChange(of: model.query) { _, _ in Task { await model.load(account: account) } }
        } else {
            legacyBody
        }
    }

    private var legacyBody: some View {
        BojiGrowthPage189(title: "计划广场") {
            filters
            switch model.phase {
            case .loading:
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40)
            case .unavailable:
                BojiComingSoon189(symbol: "calendar.badge.clock", title: "计划广场即将开放", detail: "成套的分化计划：练几天、练什么、练几周，一眼看清，一键排进日程。")
            case .failed(let message):
                BojiComingSoon189(symbol: "wifi.exclamationmark", title: "没加载出来", detail: message)
            default:
                if model.plans.isEmpty {
                    BojiComingSoon189(symbol: "line.3.horizontal.decrease.circle", title: "没有符合条件的计划", detail: "换个筛选条件，或者把你自己的计划发布出来。")
                } else {
                    let official = model.plans.filter { $0.official }
                    if !official.isEmpty { section("官方计划", official) }
                    let community = model.plans.filter { !$0.official }
                    if !community.isEmpty { section("大家在练", community) }
                }
            }
            // BUILD195 #11：「看单个训练包」（训练包市场）入口下线。
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { composing = true } label: { Label("发布我的计划", systemImage: "square.and.arrow.up") }
                    NavigationLink {
                        BojiMyPlansView190()
                            .clubPushDestination132()
                            .toolbar(.hidden, for: .tabBar)
                    } label: { Label("我发布的", systemImage: "tray.full") }
                } label: {
                    Image(systemName: "plus.circle")
                }
                .accessibilityLabel("发布与管理计划")
            }
        }
        .sheet(isPresented: $composing, onDismiss: { Task { await model.load(account: account) } }) {
            // BUILD197-v13-fix：这条是旧版（BojiRedesign194 关掉）才走的分支，但这个分支本身仍被外层
            // push 过（NativeInterface132 的 BojiPlanSquareView190().clubPushDestination132()），
            // 环境值会一路带进来，BojiPlanComposer190 里的 ClubNavigationStack132 会以为自己已经在导航栈里，
            // 不会再建导航栏——整页会没有标题和按钮。这里显式复位。
            BojiPlanComposer190()
                .environment(\.clubEmbeddedNavigation132, false)
                .environment(\.clubPushed132, false)
        }
        .refreshable { await model.load(account: account) }
        .task { if model.phase == .idle { await model.load(account: account) } }
        .bojiOnChange(of: model.query) { _, _ in Task { await model.load(account: account) } }
    }

    // BUILD196-fix: 筛选胶囊改用「计划广场」与 Feed 共用的 PlanSquareFilterBar196（同一种胶囊样式）。
    private var filters: some View { PlanSquareFilterBar196(model: model) }

    private func section(_ title: String, _ items: [BojiPlanCard190]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.system(size: BojiDS.Size.headline, weight: .semibold))
                .foregroundStyle(BojiColor.textPrimary)
                .padding(.bottom, 8)
            ForEach(Array(items.enumerated()), id: \.element.id) { index, card in
                NavigationLink {
                    BojiPlanDetailView190(card: card)
                        .clubPushDestination132()
                        .toolbar(.hidden, for: .tabBar)
                } label: {
                    BojiPlanRow190(card: card)
                }
                .buttonStyle(.plain)
                .overlay(alignment: .bottom) { if index < items.count - 1 { ListRowHairline() } }
            }
        }
    }
}

/// BUILD196-fix: 去掉大卡片 + 彩色周历块，改用「可比较的数字化列表行」（计划名、三数字、周节奏、作者/来源）。
struct BojiPlanRow190: View {
    let card: BojiPlanCard190

    var body: some View {
        PlanListRow196(card: card, trailing: card.myWeek.map { "第 \($0) 周" })
    }
}

// MARK: 详情 + 一键套用

struct BojiPlanDetailView190: View {
    let card: BojiPlanCard190
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var account: AccountService
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var applying = false
    @State private var startDate = ClubDates.calendar.startOfDay(for: Date())
    @State private var skipBusy = true
    /// BUILD216 #4：同一时间只有一个进行中的计划。默认 true（替换当前进行中计划未改动的安排），避免冲突阻塞。
    @State private var replaceCurrent = true
    @State private var delay215 = true
    @State private var selected215: Int = 0
    @State private var expandPreview215 = false
    @State private var notesExpanded = false
    @State private var showPlanBoard = false
    @State private var result: String?
    @State private var followers: Int?
    @State private var showShareSheet197 = false
    @State private var expandedPackIndices: Set<Int> = []
    @State private var comments: [BojiPlanComment197] = []
    @State private var commentsLoading = true
    @State private var commentDraft = ""
    @State private var commentSending = false
    @State private var commentError: String?
    @State private var reportingComment: BojiPlanComment197?
    @State private var confirmingBlockComment: BojiPlanComment197?
    /// v18.3：评论全部列表（半屏，输入框贴着键盘）。
    @State private var showAllComments = false
    @State private var likeBounce = 0
    @ObservedObject private var planVault197 = BojiPlanPackVault197.shared

    private var plan: BojiSharedPlan190 {
        guard selected215 != 0 else { return card.plan }
        var v = card.plan.rhythm215(selected215 / 10, selected215 % 10)
        v.notes = v.notes.replacingOccurrences(of: card.plan.detectedRhythmShort, with: v.detectedRhythmShort)
        v.notes = v.notes.replacingOccurrences(of: "每两练休一天，15 天完整轮换两遍。", with: "按所选节奏轮换。")
        return v
    }

    /// BUILD216 #4：以本地真实未结束的 ManagedPlan 为准，避免在「我的计划」结束计划后，详情页仍错误显示「正在跟练」。
    private var localActivePlan: ManagedPlan? {
        let today = ClubDates.key(Date())
        return store.managedPlans.first {
            BojiPlanApplier190.matchesPlan($0.id, cardID: card.id)
                && !store.planIsEnded($0.id)
                && !store.planIsArchived($0.id)
                && $0.dates.contains { $0 >= today }
        }
    }

    /// 每次时长优先与下方训练日估算保持一致，消除信息条和训练日时长矛盾。
    private var resolvedEstMinutes: Int {
        let packMins = plan.packs.map(\.estimatedMinutes197).filter { $0 > 0 }
        if !packMins.isEmpty {
            return Int((Double(packMins.reduce(0, +)) / Double(packMins.count)).rounded())
        }
        return max(1, card.estMinutes)
    }

    private var schedule215: BojiPlanApplier190.Schedule215 {
        BojiPlanApplier190.schedule215(plan, id: card.id, start: startDate, delay: delay215, replace: replaceCurrent, store: store)
    }

    private func firstMonth215(_ draft: BojiPlanApplier190.Schedule215) -> String {
        var counts = [String: Int]()
        for row in draft.rows.prefix(28) {
            guard let i = row.pack, plan.packs.indices.contains(i) else { continue }
            for move in plan.packs[i].moves {
                counts[move.muscle, default: 0] += move.count
            }
        }
        let sorted = counts.keys.sorted().map { key in "\(key) \(counts[key] ?? 0) 组" }
        return sorted.isEmpty ? "暂无新增部位组数" : sorted.joined(separator: "、")
    }

    private var preview215: some View {
        let draft = schedule215
        let trainDays = draft.rows.compactMap(\.pack).count
        let visibleRows = expandPreview215 ? draft.rows : Array(draft.rows.prefix(14))
        return VStack(alignment: .leading, spacing: 10) {
            BojiSectionLabel(title: "日历排期预览")
            BojiCard(padding: 14) {
                VStack(alignment: .leading, spacing: 12) {
                    Picker("遇到已有训练", selection: $delay215) {
                        Text("整体顺延").tag(true)
                        Text("仅跳过当天").tag(false)
                    }
                    .pickerStyle(.segmented)

                    Text("保留已开始、补记和手动调换的训练；同计划未开始的旧安排将从开始日起自动更新。")
                        .font(.footnote)
                        .foregroundStyle(BojiColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if !draft.remove.isEmpty {
                        Label("将替换 \(draft.remove.count) 天未开始的旧安排", systemImage: "arrow.triangle.2.circlepath")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(BojiSemantic.warning)
                    }
                    if !draft.complete {
                        Label(draft.failureReason ?? "顺延超出可用跨度，请换开始日或选择「仅跳过当天」。", systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(BojiSemantic.warning)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Rectangle().fill(hairline).frame(height: hairlineHeight)

                    HStack(alignment: .firstTextBaseline) {
                        Text("共 \(draft.rows.count) 天，\(trainDays) 个训练日")
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .foregroundStyle(BojiColor.textPrimary)
                        Spacer(minLength: 8)
                        if draft.rows.count > 14 {
                            Button(expandPreview215 ? "收起" : "展开全部") {
                                BojiHaptics.selection()
                                withAnimation(BojiDS3.Motion.quick(reduceMotion)) {
                                    expandPreview215.toggle()
                                }
                            }
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(BojiColor.textSecondary)
                        }
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text("前 28 天主部位训练量")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(BojiColor.textTertiary)
                        Text(firstMonth215(draft))
                            .font(.footnote)
                            .foregroundStyle(BojiColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 6)], spacing: 6) {
                        ForEach(visibleRows) { row in
                            let label: String = {
                                if row.busy { return "已有安排" }
                                if let idx = row.pack, plan.packs.indices.contains(idx) {
                                    return BojiPlanText190.short(plan.packs[idx].title)
                                }
                                return "休息"
                            }()
                            let isTrain = !row.busy && row.pack != nil
                            VStack(spacing: 4) {
                                Text(String(row.id.suffix(5)))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(BojiColor.textTertiary)
                                Text(label)
                                    .font(.system(size: 13, weight: isTrain ? .semibold : .regular))
                                    .foregroundStyle(row.busy ? BojiSemantic.warning : (isTrain ? BojiColor.textPrimary : BojiColor.textTertiary))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                            }
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .padding(.horizontal, 4)
                            .background(
                                isTrain ? BojiColor.inkPrimary.opacity(0.08) : BojiColor.subtleSurface.opacity(0.7),
                                in: RoundedRectangle(cornerRadius: BojiDS3.Radius.small, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: BojiDS3.Radius.small, style: .continuous)
                                    .strokeBorder(isTrain ? BojiColor.inkPrimary.opacity(0.16) : BojiColor.listDivider, lineWidth: 0.5)
                            )
                        }
                    }
                }
            }
        }
    }

    private var hairline: Color { Color(uiColor: .separator) }
    private var hairlineHeight: CGFloat { 1 / UIScreen.main.scale }

    private var allPacksExpanded: Bool {
        !plan.packs.isEmpty && expandedPackIndices.count >= plan.packs.count
    }

    private func openApplySheet() {
        let today = ClubDates.calendar.startOfDay(for: Date())
        if startDate < today { startDate = today }
        replaceCurrent = true
        expandPreview215 = false
        BojiHaptics.latch()
        applying = true
    }

    // BUILD216 #8：按 Boji Design System v3.1 重构计划详情页：
    // 紧凑横排 Hero → 4 格统一指标 BojiCard → 节奏+规格统一 BojiCard → 可全展训练日 BojiCard → 自适应纵向评论卡 + 底部 BojiBottomBar。
    var body: some View {
        let liked = planVault197.isLiked(card: card)
        let saved = planVault197.contains(sourceID: card.id)

        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 20) {
                detailHeroHeader
                metricsCard
                scheduleAndSpecsSection
                dayListSection
                commentsSection(liked: liked)
            }
            .padding(.horizontal, BojiDS3.Space.page)
            .padding(.top, 12)
            .padding(.bottom, 28)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color.appBackground.ignoresSafeArea())
        .navigationTitle("计划详情")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    BojiHaptics.selection()
                    if !saved {
                        planVault197.saveFromSquare(card: card, chosen215: plan)
                        BojiToastCenter.shared.show("已存进「我的计划包」")
                    } else {
                        BojiToastCenter.shared.show("已在「我的计划包」中", kind: .info)
                    }
                } label: {
                    Image(systemName: saved ? "bookmark.fill" : "bookmark")
                }
                .accessibilityLabel(saved ? "已存为计划包" : "存为计划包")

                Button {
                    BojiHaptics.tick()
                    showShareSheet197 = true
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel("分享计划")

                if !card.official {
                    BojiReportButton189(contentType: "plan", contentID: card.id)
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            BojiBottomBar(title: localActivePlan == nil ? "开始这个计划" : "重新排期") {
                openApplySheet()
            }
        }
        .bojiPush(isPresented: $showPlanBoard) {
            TrainingPlansView(focusDate: Date())
        }
        .sheet(isPresented: $showAllComments) { allCommentsSheet }
        .sheet(isPresented: $applying) { applySheet }
        .sheet(isPresented: $showShareSheet197) {
            BojiPlanShareSheet197(
                title: card.title,
                planID: selected215 == 0 ? card.id : "local",
                sharedPlan: plan,
                authorName: card.official ? "薄肌俱乐部官方" : card.author.name,
                coverPhotoURL: card.coverPhotoURL
            )
        }
        .alert("计划安排", isPresented: Binding(get: { result != nil }, set: { if !$0 { result = nil } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(result ?? "")
        }
        .confirmationDialog(
            "举报这条评论",
            // 「全部评论」半屏开着时由半屏自己弹（被盖住的页面弹不出来）。
            isPresented: Binding(get: { reportingComment != nil && !showAllComments }, set: { if !$0 { reportingComment = nil } }),
            titleVisibility: .visible,
            presenting: reportingComment
        ) { target in
            ForEach(BojiReportReason189.all) { reason in
                Button(reason.title) {
                    reportingComment = nil
                    Task { await reportComment(target, reason: reason.code) }
                }
            }
            Button("取消", role: .cancel) { reportingComment = nil }
        } message: { _ in
            Text("选择举报原因，评论将进入后台审核队列由管理员核查处理。")
        }
        .alert(
            "拉黑这位成员？",
            isPresented: Binding(get: { confirmingBlockComment != nil && !showAllComments }, set: { if !$0 { confirmingBlockComment = nil } }),
            presenting: confirmingBlockComment
        ) { target in
            Button("拉黑", role: .destructive) {
                confirmingBlockComment = nil
                Task { await blockCommentAuthor(target) }
            }
            Button("取消", role: .cancel) { confirmingBlockComment = nil }
        } message: { _ in
            Text("拉黑后，你和对方在计划广场和评论区都将互不可见。")
        }
        .onAppear {
            planVault197.syncServerLike(card: card)
        }
        .task(id: card.id) {
            await loadComments()
        }
    }

    // MARK: ① 紧凑横排头部（精巧缩略封面 + 标题 + 作者 + 可点击跟练状态 + 可折叠简介）

    private var detailHeroHeader: some View {
        let trimmedNotes = plan.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        let isLongNotes = trimmedNotes.count > 68
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                BojiPlanPoster197(card: card, overridePlan: plan, compact: true, mini: false)
                    .frame(width: 84, height: 108)

                VStack(alignment: .leading, spacing: 8) {
                    Text(card.title)
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 6) {
                        Text(String((card.official ? "薄" : card.author.name).prefix(1)))
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(BojiColor.invertedInk)
                            .frame(width: 20, height: 20)
                            .background(BojiColor.inkPrimary, in: Circle())
                        Text(card.official ? "薄肌俱乐部官方" : card.author.name)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(BojiColor.textSecondary)
                            .lineLimit(1)
                        if card.official {
                            Image(systemName: "checkmark.seal.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(BojiColor.textPrimary)
                        }
                    }

                    if localActivePlan != nil {
                        Button {
                            BojiHaptics.tick()
                            showPlanBoard = true
                        } label: {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(BojiSemantic.success)
                                    .frame(width: 6, height: 6)
                                Text(plan.isLoop ? "正在跟练，查看日历" : (currentWeek.map { "跟练第 \($0) 周，查看日历" } ?? "正在跟练，查看日历"))
                                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            .foregroundStyle(BojiSemantic.success)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(BojiSemantic.success.opacity(0.10), in: Capsule())
                        }
                        .buttonStyle(.bojiTap)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if !trimmedNotes.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(trimmedNotes)
                        .font(.system(size: 15))
                        .foregroundStyle(BojiColor.textSecondary)
                        .lineSpacing(4)
                        .lineLimit(notesExpanded ? nil : 3)
                        .fixedSize(horizontal: false, vertical: true)
                    if isLongNotes {
                        Button(notesExpanded ? "收起简介" : "展开全文") {
                            BojiHaptics.selection()
                            withAnimation(BojiDS3.Motion.quick(reduceMotion)) {
                                notesExpanded.toggle()
                            }
                        }
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(BojiColor.textTertiary)
                    }
                }
            }
        }
    }

    // MARK: ①-B 四列等宽指标卡（周期 | 节奏 | 每次 | 适合，统一基线、零截断）

    private static func compactCount(_ n: Int) -> String {
        n >= 10_000 ? String(format: "%.1f万", Double(n) / 10_000) : (n >= 1000 ? String(format: "%.1fk", Double(n) / 1000) : "\(n)")
    }

    private var metricsCard: some View {
        let levelLabel = BojiPlanLevel190(rawValue: card.level)?.label ?? (card.level.isEmpty ? "通用" : card.level)
        let audience = [card.goal.isEmpty ? nil : card.goal, levelLabel].compactMap { $0 }.joined(separator: " / ")
        let items: [(title: String, value: String)] = [
            ("周期", plan.span215),
            ("节奏", plan.detectedRhythmShort),
            ("每次", "约 \(resolvedEstMinutes) 分"),
            ("适合", audience.isEmpty ? "通用" : audience)
        ]
        return BojiCard(padding: 14) {
            HStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    VStack(spacing: 5) {
                        Text(item.title)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(BojiColor.textTertiary)
                        Text(item.value)
                            .font(BojiType.metric(17, .bold))
                            .foregroundStyle(BojiColor.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 4)

                    if index < items.count - 1 {
                        Rectangle()
                            .fill(BojiColor.listDivider)
                            .frame(width: ListMetrics.hairline, height: 28)
                    }
                }
            }
        }
    }

    // MARK: ② 训练节奏与规格（合并为单张 BojiCard）

    private var scheduleAndSpecsSection: some View {
        let splitText = card.splitLabel ?? plan.splitKind?.label ?? "标准分化"
        let rhythmSubtitle = plan.isLoop
            ? "\(plan.packs.count) 个训练日，\(plan.effectiveLoopSequence.count) 天一轮"
            : "每周固定循环"
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("训练节奏")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(BojiColor.textPrimary)
                    Text(rhythmSubtitle)
                        .font(.system(size: 13).monospacedDigit())
                        .foregroundStyle(BojiColor.textSecondary)
                }
                Spacer(minLength: 8)
                if plan.isLoop && card.official {
                    Menu {
                        Button {
                            BojiHaptics.selection()
                            selected215 = 0
                        } label: {
                            if selected215 == 0 {
                                Label("推荐 \(card.plan.detectedRhythmShort)", systemImage: "checkmark")
                            } else {
                                Text("推荐 \(card.plan.detectedRhythmShort)")
                            }
                        }
                        Divider()
                        ForEach(1...6, id: \.self) { n in
                            ForEach(1...3, id: \.self) { r in
                                let tag = n * 10 + r
                                Button {
                                    BojiHaptics.selection()
                                    selected215 = tag
                                } label: {
                                    if selected215 == tag {
                                        Label("练 \(n) 休 \(r)", systemImage: "checkmark")
                                    } else {
                                        Text("练 \(n) 休 \(r)")
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(selected215 == 0 ? "推荐 \(plan.detectedRhythmShort)" : plan.detectedRhythmShort)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(BojiColor.textPrimary)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(BojiColor.textTertiary)
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .background(BojiColor.cardSurface, in: Capsule())
                        .overlay(Capsule().strokeBorder(BojiColor.outline, lineWidth: 0.5))
                    }
                    .accessibilityLabel("切换训练节奏")
                }
            }

            BojiCard(padding: 16) {
                VStack(alignment: .leading, spacing: 14) {
                    BojiPlanWeekGrid190(plan: plan, cellHeight: 42)
                    Rectangle().fill(hairline).frame(height: hairlineHeight)
                    VStack(spacing: 0) {
                        detailFactRow("分化结构", splitText)
                        Rectangle().fill(hairline).frame(height: hairlineHeight)
                        detailFactRow("适用器械", card.equipmentLabel.isEmpty ? "常规健身房" : card.equipmentLabel)
                        Rectangle().fill(hairline).frame(height: hairlineHeight)
                        detailFactRow("进阶方式", plan.progression.label)
                    }
                }
            }
        }
    }

    private func detailFactRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(BojiColor.textSecondary)
            Spacer(minLength: 12)
            Text(value)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(BojiColor.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(minHeight: 38)
    }

    /// 跟练中时，今天在周期里对应哪个训练日（nil = 今天休息，或者还没跟练）。
    private var todayPackIndex: Int? {
        guard localActivePlan != nil else { return nil }
        if plan.isLoop {
            let ids = store.log(for: Date()).exercises
                .filter { BojiPlanApplier190.matchesPlan($0.planID ?? "", cardID: card.id) }
                .compactMap(\.libraryID)
            guard !ids.isEmpty else { return nil }
            return plan.packs.firstIndex { $0.moves.compactMap(\.libraryID) == ids }
        }
        let weekday = BojiPlanText190.weekdayIndex(Date())
        guard plan.cycle.indices.contains(weekday), let slot = plan.cycle[weekday], plan.packs.indices.contains(slot) else { return nil }
        return slot
    }

    private var currentWeek: Int? {
        guard let active = localActivePlan,
              let firstKey = active.dates.min(),
              let start = ClubDates.date(fromKey: firstKey) else { return nil }
        let calendar = ClubDates.calendar
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: start), to: calendar.startOfDay(for: Date())).day ?? 0
        return days < 0 ? nil : min(max(1, plan.weeks), days / 7 + 1)
    }

    // MARK: ③ 训练日安排（可逐项或一键展开，动作列表内嵌浅底容器）

    private var dayListSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("训练日")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(BojiColor.textPrimary)
                    Text("共 \(plan.packs.count) 套")
                        .font(.system(size: 13).monospacedDigit())
                        .foregroundStyle(BojiColor.textSecondary)
                }
                Spacer()
                if !plan.packs.isEmpty {
                    Button(allPacksExpanded ? "收起全部" : "展开全部") {
                        BojiHaptics.selection()
                        withAnimation(BojiDS3.Motion.quick(reduceMotion)) {
                            if allPacksExpanded {
                                expandedPackIndices.removeAll()
                            } else {
                                expandedPackIndices = Set(plan.packs.indices)
                            }
                        }
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(BojiColor.textSecondary)
                }
            }

            BojiCard(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(plan.packs.enumerated()), id: \.offset) { index, pack in
                        dayRow(index, pack)
                        if index < plan.packs.count - 1 {
                            Rectangle()
                                .fill(hairline)
                                .frame(height: hairlineHeight)
                                .padding(.leading, 48)
                        }
                    }
                }
            }

            Text("重量按你的历史记录自动匹配，没练过的动作首练时再定。")
                .font(.system(size: 13))
                .foregroundStyle(BojiColor.textTertiary)
                .padding(.horizontal, 4)
        }
    }

    private func dayRow(_ index: Int, _ pack: BojiSharedPack189) -> some View {
        let isToday = todayPackIndex == index
        let expanded = expandedPackIndices.contains(index)
        let minutes = pack.estimatedMinutes197
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                BojiHaptics.selection()
                withAnimation(BojiDS3.Motion.quick(reduceMotion)) {
                    if expanded {
                        expandedPackIndices.remove(index)
                    } else {
                        expandedPackIndices.insert(index)
                    }
                }
            } label: {
                HStack(spacing: 12) {
                    Text("\(index + 1)")
                        .font(BojiType.metric(15, .semibold))
                        .foregroundStyle(BojiColor.textTertiary)
                        .frame(width: 24, height: 24)
                        .background(BojiColor.subtleSurface, in: Circle())
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(pack.title)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(BojiColor.textPrimary)
                                .lineLimit(1)
                            if isToday {
                                Text("今天")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(BojiSemantic.success)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(BojiSemantic.success.opacity(0.12), in: Capsule())
                            }
                        }
                        Text("\(pack.moves.count) 个动作  约 \(minutes) 分钟")
                            .font(.system(size: 13).monospacedDigit())
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(BojiColor.textTertiary)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint(expanded ? "收起" : "展开看这天的动作")

            if expanded {
                VStack(spacing: 0) {
                    ForEach(Array(pack.moves.enumerated()), id: \.offset) { moveIndex, move in
                        HStack(spacing: 10) {
                            Text("\(moveIndex + 1)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(BojiColor.textTertiary)
                                .frame(width: 18, alignment: .leading)
                            Text(move.name)
                                .font(.system(size: 15))
                                .foregroundStyle(BojiColor.textPrimary)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            Text(move.unit == "秒" ? "\(move.count) × \(move.seconds)s" : "\(move.count) × \(move.reps) 次")
                                .font(.system(size: 13, weight: .medium).monospacedDigit())
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        if moveIndex < pack.moves.count - 1 {
                            Rectangle()
                                .fill(hairline)
                                .frame(height: hairlineHeight)
                                .padding(.leading, 40)
                        }
                    }
                }
                .background(
                    BojiColor.subtleSurface,
                    in: RoundedRectangle(cornerRadius: BojiDS3.Radius.row, style: .continuous)
                )
                .padding(.horizontal, 14)
                .padding(.bottom, 14)
                .transition(.opacity)
            }
        }
    }

    // MARK: ④ 评论区（自适应高度纵向 BojiCard，取消大块留白的横向卡片）

    private func commentsSection(liked: Bool) -> some View {
        let published = comments
        let totalComments = max(published.count, card.commentsCount ?? 0)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("评论")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(BojiColor.textPrimary)
                Spacer()
                Button(totalComments > 0 ? "查看全部（\(totalComments)）" : "写评论") {
                    BojiHaptics.tick()
                    showAllComments = true
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(BojiColor.textSecondary)
            }

            // 紧凑互动汇总条
            HStack(spacing: 14) {
                Button {
                    BojiHaptics.selection()
                    planVault197.toggleLike(card: card, account: account)
                    likeBounce += 1
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: liked ? "heart.fill" : "heart")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(liked ? BojiSemantic.danger : BojiColor.textPrimary)
                            .bojiBounce(likeBounce)
                            .contentTransition(.bojiReplace)
                        Text("\(planVault197.likeCount(for: card))")
                            .font(BojiType.metric(15, .semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                            .contentTransition(.numericText())
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 34)
                    .bojiControlGlass(in: Capsule(), interactive: true)
                }
                .buttonStyle(.plain)
                .animation(.snappy, value: planVault197.likeCount(for: card))
                .accessibilityLabel(liked ? "取消点赞" : "点赞")

                Label("\(totalComments)", systemImage: "bubble.left")
                    .font(BojiType.metric(13, .medium))
                    .foregroundStyle(BojiColor.textSecondary)

                Label(Self.compactCount(followers ?? card.followers) + " 人在练", systemImage: "figure.strengthtraining.traditional")
                    .font(.system(size: 13, weight: .medium).monospacedDigit())
                    .foregroundStyle(BojiColor.textSecondary)
                    .lineLimit(1)

                Spacer(minLength: 0)
            }

            if commentsLoading {
                BojiCard(padding: 16) {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
            } else if published.isEmpty {
                Button {
                    BojiHaptics.tick()
                    showAllComments = true
                } label: {
                    BojiCard(padding: 16) {
                        HStack(spacing: 12) {
                            Image(systemName: "bubble.left.and.bubble.right")
                                .font(.system(size: 17))
                                .foregroundStyle(BojiColor.textTertiary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("还没有评论")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(BojiColor.textPrimary)
                                Text("练过之后来说说体感")
                                    .font(.system(size: 13))
                                    .foregroundStyle(BojiColor.textSecondary)
                            }
                            Spacer()
                            Text("写评论")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(BojiColor.textPrimary)
                        }
                    }
                }
                .buttonStyle(.bojiTap)
            } else {
                let previewItems = Array(published.prefix(3))
                BojiCard(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(Array(previewItems.enumerated()), id: \.element.id) { idx, item in
                            Button {
                                BojiHaptics.tick()
                                showAllComments = true
                            } label: {
                                commentPreviewRow(item)
                            }
                            .buttonStyle(.plain)
                            if idx < previewItems.count - 1 {
                                Rectangle()
                                    .fill(hairline)
                                    .frame(height: hairlineHeight)
                                    .padding(.leading, 16)
                            }
                        }
                        Rectangle()
                            .fill(hairline)
                            .frame(height: hairlineHeight)
                        Button {
                            BojiHaptics.tick()
                            showAllComments = true
                        } label: {
                            HStack {
                                Text(published.count > 3 ? "查看全部 \(totalComments) 条评论" : "写一条评论")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(BojiColor.textSecondary)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(BojiColor.textTertiary)
                            }
                            .padding(.horizontal, 16)
                            .frame(minHeight: 42)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    /// 自适应高度纵向评论预览行：紧贴实际内容，告别空白盒子。
    private func commentPreviewRow(_ item: BojiPlanComment197) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(item.author.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .lineLimit(1)
                if item.isPlanAuthor {
                    Text("作者")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(BojiColor.invertedInk)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(BojiColor.inkPrimary, in: Capsule())
                } else if item.isFollowing {
                    Text("跟练中")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(BojiSemantic.success)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(BojiSemantic.success.opacity(0.12), in: Capsule())
                }
                Spacer(minLength: 4)
                Text(relativeCommentTime(item.createdAt))
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(BojiColor.textTertiary)
            }
            Text(item.body)
                .font(.system(size: 15))
                .foregroundStyle(BojiColor.textPrimary)
                .lineSpacing(3)
                .lineLimit(3)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    /// 全部评论：列表 + 底部贴着键盘的输入条（像 iMessage）。
    private var allCommentsSheet: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if comments.isEmpty && !commentsLoading {
                        Text("还没有评论。发出的评论会经过内容审核，通过后对大家展示。")
                            .font(.system(size: 15))
                            .foregroundStyle(BojiColor.textSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 40)
                    }
                    ForEach(Array(comments.enumerated()), id: \.element.id) { idx, item in
                        commentRow(item)
                        if idx < comments.count - 1 {
                            Rectangle().fill(hairline).frame(height: hairlineHeight)
                        }
                    }
                }
                .padding(.horizontal, BojiDS3.Space.page)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle("评论 \(comments.count)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                        showAllComments = false
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                BojiPlanCommentComposerBar190(
                    draft: $commentDraft,
                    error: commentError,
                    sending: commentSending,
                    onSend: { Task { await sendComment() } }
                )
            }
        }
        .confirmationDialog(
            "举报这条评论",
            isPresented: Binding(get: { reportingComment != nil && showAllComments }, set: { if !$0 { reportingComment = nil } }),
            titleVisibility: .visible,
            presenting: reportingComment
        ) { target in
            ForEach(BojiReportReason189.all) { reason in
                Button(reason.title) {
                    reportingComment = nil
                    Task { await reportComment(target, reason: reason.code) }
                }
            }
            Button("取消", role: .cancel) { reportingComment = nil }
        } message: { _ in
            Text("选择举报原因，评论将进入后台审核队列由管理员核查处理。")
        }
        .alert(
            "拉黑这位成员？",
            isPresented: Binding(get: { confirmingBlockComment != nil && showAllComments }, set: { if !$0 { confirmingBlockComment = nil } }),
            presenting: confirmingBlockComment
        ) { target in
            Button("拉黑", role: .destructive) {
                confirmingBlockComment = nil
                Task { await blockCommentAuthor(target) }
            }
            Button("取消", role: .cancel) { confirmingBlockComment = nil }
        } message: { _ in
            Text("拉黑后，你和对方在计划广场和评论区都将互不可见。")
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func commentRow(_ item: BojiPlanComment197) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 6) {
                Text(item.author.name)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .lineLimit(1)

                if item.isPlanAuthor {
                    Text("作者")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(BojiColor.invertedInk)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(BojiColor.inkPrimary, in: Capsule())
                } else if item.isFollowing {
                    Text("跟练中")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(BojiSemantic.success)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(BojiSemantic.success.opacity(0.12), in: Capsule())
                }

                if let mod = item.moderation, mod.status != "published" {
                    Text(mod.status == "blocked" ? "审核未通过" : "审核中  仅自己可见")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(mod.status == "blocked" ? BojiSemantic.danger : BojiColor.textSecondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(BojiColor.brandMist, in: Capsule())
                }

                Spacer(minLength: 4)

                Text(relativeCommentTime(item.createdAt))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(BojiColor.textTertiary)

                // v22 #5：统一清晰的评论操作菜单（自己可删除 / 他人可举报与拉黑，并同步支持长按评论菜单）
                Menu {
                    if item.isMine {
                        Button(role: .destructive) {
                            Task { await deleteComment(item) }
                        } label: {
                            Label("删除这条评论", systemImage: "trash")
                        }
                    } else {
                        Button {
                            BojiHaptics.tick()
                            reportingComment = item
                        } label: {
                            Label("举报这条评论", systemImage: "exclamationmark.bubble")
                        }
                        Button(role: .destructive) {
                            BojiHaptics.warning()
                            confirmingBlockComment = item
                        } label: {
                            Label("拉黑该用户", systemImage: "hand.raised")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(BojiColor.textSecondary)
                        .frame(width: 32, height: 28)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(item.isMine ? "管理我的评论" : "举报或拉黑")
            }

            Text(item.body)
                .font(.system(size: 15))
                .foregroundStyle(BojiColor.textPrimary)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 14)
        .contextMenu {
            if item.isMine {
                Button(role: .destructive) {
                    Task { await deleteComment(item) }
                } label: {
                    Label("删除这条评论", systemImage: "trash")
                }
            } else {
                Button {
                    reportingComment = item
                } label: {
                    Label("举报这条评论", systemImage: "exclamationmark.bubble")
                }
                Button(role: .destructive) {
                    confirmingBlockComment = item
                } label: {
                    Label("拉黑该用户", systemImage: "hand.raised")
                }
            }
        }
    }

    private static let commentISOFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let commentISOBasic = ISO8601DateFormatter()

    private func relativeCommentTime(_ iso: String?) -> String {
        guard let iso, !iso.isEmpty else { return "" }
        let date = Self.commentISOFractional.date(from: iso) ?? Self.commentISOBasic.date(from: iso)
        guard let date else { return "" }
        let secs = max(0, Int(Date().timeIntervalSince(date)))
        if secs < 60 { return "刚刚" }
        if secs < 3600 { return "\(secs / 60) 分钟前" }
        if secs < 86400 { return "\(secs / 3600) 小时前" }
        if secs < 86400 * 7 { return "\(secs / 86400) 天前" }
        return ClubDates.label(date, format: "M月d日")
    }

    private func loadComments() async {
        commentsLoading = true
        defer { commentsLoading = false }
        if case .ok(let res) = await BojiSocialAPI189.send(BojiPlanCommentList197.self, account: account, path: "/plans/\(card.id)/comments") {
            comments = res.comments
        }
    }

    private func sendComment() async {
        let trimmed = commentDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !commentSending else { return }
        commentSending = true
        commentError = nil
        defer { commentSending = false }
        guard let body = BojiSocialAPI189.encode(BojiPlanCommentCreateBody197(body: String(trimmed.prefix(300)))) else { return }
        switch await BojiSocialAPI189.send(
            BojiPlanCommentCreateResult197.self,
            account: account,
            path: "/plans/\(card.id)/comments",
            method: "POST",
            body: body
        ) {
        case .ok(let res):
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            commentDraft = ""
            comments.insert(res.comment, at: 0)
            BojiHaptics.success()
            if res.status == "published" {
                BojiToastCenter.shared.show("审核通过，评论已发布")
            } else if res.status == "blocked" {
                commentError = "评论未通过内容审核，仅自己可见。"
            } else {
                BojiToastCenter.shared.show("评论已提交审核", detail: "审核通过后将对大家展示")
            }
        case .unavailable:
            commentError = "评论服务暂未开放，请稍后再试。"
        case .failed(let msg):
            commentError = msg.isEmpty ? "发送失败，请稍后重试。" : msg
        }
    }

    private func deleteComment(_ item: BojiPlanComment197) async {
        BojiHaptics.tick()
        if case .ok = await BojiSocialAPI189.send(
            BojiOK189.self,
            account: account,
            path: "/plans/\(card.id)/comments/\(item.id)",
            method: "DELETE"
        ) {
            comments.removeAll { $0.id == item.id }
            BojiToastCenter.shared.show("已删除评论")
        }
    }

    private func reportComment(_ item: BojiPlanComment197, reason: String) async {
        let body = BojiModerationTarget189(contentType: "plan_comment", contentID: item.id, reason: reason)
        switch await BojiSocialAPI189.send(
            BojiOK189.self,
            account: account,
            path: "/moderation/report",
            method: "POST",
            body: BojiSocialAPI189.encode(body)
        ) {
        case .ok:
            BojiHaptics.success()
            BojiToastCenter.shared.show("已收到举报", detail: "我们会尽快核查处理")
        case .unavailable:
            BojiToastCenter.shared.show("举报服务暂不可用", kind: .warning)
        case .failed(let msg):
            BojiToastCenter.shared.show(msg.isEmpty ? "举报未能提交，请稍后再试" : msg, kind: .warning)
        }
    }

    private func blockCommentAuthor(_ item: BojiPlanComment197) async {
        struct BlockReq: Encodable {
            let contentType: String
            let contentID: String
            enum CodingKeys: String, CodingKey { case contentType = "content_type"; case contentID = "content_id" }
        }
        let body = BlockReq(contentType: "plan_comment", contentID: item.id)
        if case .ok = await BojiSocialAPI189.send(
            BojiOK189.self,
            account: account,
            path: "/blocks",
            method: "POST",
            body: BojiSocialAPI189.encode(body)
        ) {
            BojiHaptics.success()
            comments.removeAll { $0.author.id == item.author.id }
            NotificationCenter.default.post(name: BojiBlockList189.changed, object: nil)
            BojiToastCenter.shared.show("已拉黑该用户")
        }
    }

    /// 「从哪天开始」的三个快捷选项：今天 / 明天 / 下周一（再多就用右边的日期选择）。
    private var startOptions: [(title: String, date: Date)] {
        let calendar = ClubDates.calendar
        let today = calendar.startOfDay(for: Date())
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? today
        let toNextMonday = 7 - BojiPlanText190.weekdayIndex(today)
        let nextMonday = calendar.date(byAdding: .day, value: toNextMonday, to: today) ?? today
        return [("今天", today), ("明天", tomorrow), ("下周一", nextMonday)]
    }

    private func choiceRow(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            BojiHaptics.selection()
            action()
        } label: {
            HStack {
                Text(title)
                    .font(.body)
                    .foregroundStyle(BojiColor.textPrimary)
                Spacer()
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22))
                    .foregroundStyle(selected ? BojiColor.textPrimary : BojiColor.textTertiary)
            }
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// BUILD216 #4/#8：「加入我的计划」半屏。使用 ClubDates.calendar 统一日期边界，并在循环计划下接入带具体原因的排期写入。
    private var applySheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 10) {
                        BojiSectionLabel(title: "从哪天开始")
                        HStack(spacing: 8) {
                            ForEach(startOptions, id: \.title) { option in
                                Button(option.title) {
                                    BojiHaptics.selection()
                                    startDate = option.date
                                }
                                .buttonStyle(BojiPlanPillStyle196(filled: ClubDates.calendar.isDate(startDate, inSameDayAs: option.date)))
                            }
                            Spacer(minLength: 0)
                            DatePicker("开始日期", selection: $startDate, in: ClubDates.calendar.startOfDay(for: Date())..., displayedComponents: .date)
                                .labelsHidden()
                                .tint(BojiColor.textPrimary)
                        }
                    }
                    if hasCurrentPlan {
                        VStack(alignment: .leading, spacing: 10) {
                            BojiSectionLabel(title: "你现在有一份进行中的计划")
                            VStack(spacing: 0) {
                                choiceRow(plan.isLoop ? "替换这天起未改动的计划训练" : "从这天起换成这份", selected: replaceCurrent) { replaceCurrent = true }
                                ListRowHairline()
                                choiceRow("只填空着的日子", selected: !replaceCurrent) { replaceCurrent = false }
                            }
                            .padding(.horizontal, 16)
                            .bojiDS3Card()
                        }
                    } else if !plan.isLoop {
                        Toggle("跳过已经排了训练的日子", isOn: $skipBusy)
                            .tint(BojiColor.textPrimary)
                            .padding(.horizontal, 16)
                            .frame(minHeight: 52)
                            .bojiDS3Card()
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        BojiSectionLabel(title: plan.isLoop ? "循环安排（\(plan.detectedRhythmShort)）" : "每周安排")
                        BojiCard(padding: 14) {
                            BojiPlanWeekGrid190(plan: plan, cellHeight: 40)
                        }
                    }
                    if plan.isLoop { preview215 }
                    Text(plan.isLoop
                         ? "会把接下来 \(plan.span215) 按「\(plan.detectedRhythmShort)」顺序排进日程。\(plan.progression.type == "none" ? "" : "重量 / 次数按「\(plan.progression.label)」逐周递增。")"
                         : "会把接下来 \(card.weeks) 周、共约 \(card.weeks * card.daysPerWeek) 天的训练写进日程，按周一到周日的循环排。\(plan.progression.type == "none" ? "" : "重量 / 次数按「\(plan.progression.label)」逐周递增。")")
                        .font(.footnote)
                        .foregroundStyle(BojiColor.textSecondary)
                        .padding(.horizontal, 4)
                }
                .padding(.horizontal, BojiDS3.Space.page)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle(localActivePlan == nil ? "加入我的计划" : "重新排期")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { applying = false } }
                ToolbarItem(placement: .confirmationAction) { Button(localActivePlan == nil ? "加入" : "确认") { apply() }.fontWeight(.semibold) }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .bojiSheetBackground(Color.appBackground)
    }

    private var hasCurrentPlan: Bool {
        let today = ClubDates.key(Date())
        return store.managedPlans.contains {
            !BojiPlanApplier190.matchesPlan($0.id, cardID: card.id)
                && !store.planIsEnded($0.id)
                && !store.planIsArchived($0.id)
                && $0.dates.contains { $0 >= today }
        }
    }

    private func apply() {
        let replacing = hasCurrentPlan && replaceCurrent
        let outcome: BojiPlanApplier190.Result
        if plan.isLoop {
            let draft = schedule215
            let res = BojiPlanApplier190.commit215WithReason(plan, id: card.id, start: startDate, schedule: draft, store: store, replaceExisting: replacing)
            guard res.ok else {
                applying = false
                result = res.reason ?? "未写入日历，请稍后重试。"
                return
            }
            outcome = .init(trainingDays: draft.rows.compactMap { $0.pack }.count, skipped: draft.rows.filter { $0.busy }.count)
        } else {
            let instanceTag = BojiPlanApplier190.instanceTag(card.id)
            if replacing {
                store.endOtherPlans195(except: instanceTag)
            } else if let oldSame = localActivePlan {
                _ = store.managePlan(oldSame.id, action: "ended")
            }
            outcome = BojiPlanApplier190.apply(
                plan,
                id: card.id,
                start: startDate,
                skipBusy: hasCurrentPlan ? !replaceCurrent : skipBusy,
                store: store,
                versionID: instanceTag
            )
            if outcome.trainingDays > 0 {
                _ = store.recordSquarePlan195(
                    versionID: instanceTag,
                    title: card.title,
                    start: startDate,
                    weeks: card.weeks,
                    notes: plan.progression.type == "none" ? nil : "加重：" + plan.progression.label
                )
            }
        }
        applying = false
        guard outcome.trainingDays > 0 else {
            result = outcome.skipped > 0 ? "这段时间每天都已经排了训练，没有改动。可以关掉「跳过已经排了训练的日子」再试。" : "计划里没有可以排进去的动作。"
            return
        }
        planVault197.saveFromSquare(card: card, chosen215: plan)
        BojiHaptics.success()
        let key = ClubDates.key(startDate)
        result = "「\(card.title)」已经是你的计划了，排好 \(outcome.trainingDays) 天训练" + (outcome.skipped > 0 ? "，保留了 \(outcome.skipped) 天已有安排。" : "。") + "在「我的计划」里能看到进度、改日子、结束。"
        Task {
            guard let body = BojiSocialAPI189.encode(BojiPlanFollowBody190(startedOn: key)) else { return }
            if case .ok(let value) = await BojiSocialAPI189.send(BojiPlanFollowResult190.self, account: account, path: "/plans/\(card.id)/follow", method: "POST", body: body) {
                followers = value.followers
            }
        }
    }
}

/// 分享卡：主视觉是一张分化周历，一眼看出练几天、每天练什么。
struct BojiPlanShareCard190: View {
    let card: BojiPlanCard190

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("薄肌俱乐部  计划广场")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.black.opacity(0.5))
                Spacer()
                Text("\(card.plan.span215)")
                    .font(.system(size: 13, weight: .heavy, design: .rounded))
                    .foregroundStyle(Color.black.opacity(0.5))
            }
            Text(card.title)
                .font(.system(size: 28, weight: .heavy, design: .rounded))
                .foregroundStyle(Color.black)
                .lineLimit(2)
            BojiPlanWeekGrid190(plan: card.plan, cellHeight: 64)
            HStack(spacing: 18) {
                stat(card.splitLabel ?? card.plan.splitKind?.label ?? "", "分化")
                stat(card.plan.detectedRhythmShort, "节奏")
                stat("\(card.estMinutes) 分", "每次")
                stat(card.goal, "目标")
            }
            Text("器械：" + card.equipmentLabel)
                .font(.system(size: 13))
                .foregroundStyle(Color.black.opacity(0.6))
        }
        .padding(24)
        .frame(width: 360)
        .background(Color(red: 0.97, green: 0.96, blue: 0.93))
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 17, weight: .bold, design: .rounded)).foregroundStyle(Color.black)
            Text(label).font(.system(size: 11)).foregroundStyle(Color.black.opacity(0.5))
        }
    }
}

// MARK: - v21：从进行中计划提取可分享/可发布的标准 BojiSharedPlan190

@MainActor
enum BojiPlanExtractHelper197 {
    /// 将 ManagedPlan 提取为合法的 BojiSharedPlan190（v28：真实识别「练几休几」循环 vs「每周几练」+ 训练日去重 + 保留计时动作单位与真实周数）。
    static func sharedPlan(from plan: ManagedPlan, store: AppStore) -> BojiSharedPlan190? {
        let nowSec = Int(Date().timeIntervalSince1970)
        let author = store.state.profile.nickname.isEmpty ? "薄肌成员" : store.state.profile.nickname
        let expected = PlanEditRules126.expectedIDs(for: plan)

        // 构建从首个有动作日期起的全量连续日历序列（最多取前 28 天识别真实周期）
        let sortedDates = plan.dates.sorted()
        guard let firstTrainingKey = sortedDates.first(where: { key in
            guard let day = store.state.days[key] else { return false }
            return !store.exercises(in: day, ownedBy: plan, expected: expected).isEmpty
        }), let firstDate = ClubDates.date(fromKey: firstTrainingKey) else { return nil }
        let lastDate = sortedDates.last.flatMap(ClubDates.date(fromKey:)) ?? firstDate
        let spanDays = max(1, (ClubDates.calendar.dateComponents([.day], from: firstDate, to: lastDate).day ?? 0) + 1)
        let probeDays = min(spanDays, 84)

        func makePack(_ exs: [Exercise]) -> BojiSharedPack189 {
            let moves = exs.map { ex -> BojiSharedMove189 in
                let isCardio = ex.isCardioExercise
                let timedSeconds = isCardio ? (ex.cardioDurationSeconds ?? 1_200) : ex.sets.first?.durationSeconds
                let unit = timedSeconds == nil ? "次" : "秒"
                let reps = timedSeconds == nil ? max(1, ex.sets.first?.reps ?? 10) : 0
                let seconds = max(5, timedSeconds ?? 30)
                return BojiSharedMove189(
                    name: ex.displayName,
                    muscle: ex.muscle,
                    libraryID: ex.libraryID,
                    query: ex.libraryQuery,
                    unit: unit,
                    count: isCardio ? 1 : max(1, ex.sets.count),
                    reps: reps,
                    seconds: seconds,
                    weight: nil
                )
            }
            let focus = BojiMagnetTone195.focus(exs)
            return BojiSharedPack189(
                sourcePackID: UUID().uuidString.lowercased(),
                title: String(focus.prefix(24)),
                muscleTag: focus,
                revision: nowSec,
                authorName: author,
                includesWeight: false,
                moves: moves
            )
        }

        func signature(of exs: [Exercise]) -> String {
            exs.map { ($0.libraryID ?? $0.displayName) + "#\($0.sets.count)" }.joined(separator: ",")
        }

        // 逐天扫描并去重训练日
        var packs: [BojiSharedPack189] = []
        var sigToIndex: [String: Int] = [:]
        var timeline: [Int?] = []
        timeline.reserveCapacity(probeDays)
        for offset in 0..<probeDays {
            guard let d = ClubDates.calendar.date(byAdding: .day, value: offset, to: firstDate) else { continue }
            let key = ClubDates.key(d)
            let exs = store.state.days[key].map { store.exercises(in: $0, ownedBy: plan, expected: expected) } ?? []
            if exs.isEmpty {
                timeline.append(nil)
            } else {
                let sig = signature(of: exs)
                if let existing = sigToIndex[sig] {
                    timeline.append(existing)
                } else {
                    let idx = packs.count
                    sigToIndex[sig] = idx
                    packs.append(makePack(exs))
                    timeline.append(idx)
                }
            }
        }
        guard !packs.isEmpty else { return nil }

        // 自动检测是否为「练几休几」非 7 天循环（优先匹配最小周期 2...6，且验证全序列匹配率 ≥ 85%）
        let matchedTemplate = store.syncedPlanTemplates().first { $0.draft.operationID == plan.id }
        let templateLabel = matchedTemplate?.draft.planPatternLabel ?? ""
        let explicitLoopHint = (templateLabel.contains("练") && templateLabel.contains("休")) || (plan.version.planPattern == "square" && plan.version.notes?.first?.contains("天一轮") == true)
        var detectedLoop: [Int?]? = nil
        if timeline.count >= 4 {
            for period in 2...min(63, max(2,timeline.count / 2)) {
                let unit = Array(timeline.prefix(period))
                guard unit.contains(where: { $0 != nil }) else { continue }
                var exactHits = 0
                for i in 0..<timeline.count {
                    if timeline[i] == unit[i % period] { exactHits += 1 }
                }
                let ratio = Double(exactHits) / Double(timeline.count)
                if ratio >= (period > 6 ? 1.0 : 0.85) {
                    // 仅当不是「恰好 7 天固定星期」时认定为循环；或有明确练几休几标签
                    var weekHits = 0
                    if timeline.count >= 14 {
                        for i in 0..<timeline.count {
                            if timeline[i] == timeline[i % 7] { weekHits += 1 }
                        }
                    }
                    let weekRatio = timeline.count >= 14 ? Double(weekHits) / Double(timeline.count) : 0
                    if explicitLoopHint || ratio > weekRatio {
                        detectedLoop = unit
                        break
                    }
                }
            }
        }

        // 只保留实际引用到的 packs，重新压紧下标（避免冗余/上限超 7）
        func compact(sequence: [Int?]) -> (packs: [BojiSharedPack189], seq: [Int?]) {
            var newPacks: [BojiSharedPack189] = []
            var map: [Int: Int] = [:]
            let mapped = sequence.map { slot -> Int? in
                guard let slot, packs.indices.contains(slot) else { return nil }
                if let m = map[slot] { return m }
                guard newPacks.count < 7 else { return map.values.first }
                let next = newPacks.count
                map[slot] = next
                newPacks.append(packs[slot])
                return next
            }
            return (newPacks, mapped)
        }

        let finalPacks: [BojiSharedPack189]
        let cycle: [Int?]
        let rhythmMode: String?
        let loopSequence: [Int?]?
        let rhythmLabel: String

        if let loop = detectedLoop {
            let compacted = compact(sequence: loop)
            finalPacks = compacted.packs
            loopSequence = compacted.seq
            cycle = BojiSharedPlan190.compatWeeklyCycle(from: compacted.seq)
            rhythmMode = "loop"
            let trains = compacted.seq.prefix { $0 != nil }.count
            let rests = compacted.seq.dropFirst(trains).prefix { $0 == nil }.count
            rhythmLabel = rests > 0 ? "练 \(trains) 休 \(rests)" : "每天循环"
        } else {
            // 按星期模式：取从 firstDate 起的 7 天映射到周一~周日（并去重相同训练日）
            var weekSlots: [Int?] = Array(repeating: nil, count: 7)
            for offset in 0..<min(7, timeline.count) {
                guard let d = ClubDates.calendar.date(byAdding: .day, value: offset, to: firstDate) else { continue }
                let wd = BojiPlanText190.weekdayIndex(d)
                if (0..<7).contains(wd), weekSlots[wd] == nil {
                    weekSlots[wd] = timeline[offset]
                }
            }
            let compacted = compact(sequence: weekSlots)
            finalPacks = compacted.packs
            cycle = compacted.seq
            rhythmMode = "weekdays"
            loopSequence = nil
            rhythmLabel = "每周 \(max(1, compacted.seq.compactMap { $0 }.count)) 练"
        }
        guard !finalPacks.isEmpty else { return nil }

        let rawWeeks = max(1, Int(ceil(Double(max(1, spanDays)) / 7.0)))
        let validWeeks = BojiPlanText190.weekOptions.min(by: { abs($0 - rawWeeks) < abs($1 - rawWeeks) }) ?? 4
        let inferredSplit: BojiPlanSplit190 = {
            switch finalPacks.count {
            case 1: return .full
            case 2: return .upperLower
            case 3: return .ppl
            case 4: return .split4
            default: return .split5
            }
        }()
        let userGoal: String = {
            let g = store.state.profile.goal
            if g.contains("增肌") { return "增肌" }
            if g.contains("减脂") { return "减脂" }
            if g.contains("力量") { return "力量" }
            if g.contains("塑形") || g.contains("紧致") { return "塑形" }
            return "综合"
        }()
        return BojiSharedPlan190(
            sourcePlanID: plan.id,
            title: String(plan.version.title.prefix(80)),
            notes: "",
            split: inferredSplit.rawValue,
            weeks: validWeeks,
            goal: userGoal,
            level: BojiPlanLevel190.beginner.rawValue,
            cycle: cycle,
            progression: BojiPlanProgression190(),
            packs: finalPacks,
            rhythmMode: rhythmMode,
            loopSequence: loopSequence,
            rhythmLabel: rhythmLabel
        )
    }

    /// 压缩用户选中的封面照片（最长边 ≤ 1200px，JPEG 0.78，输出 base64 供服务端审核与落盘）。
    static func compressCoverBase64(_ image: UIImage) -> String? {
        let maxSide: CGFloat = 1200
        let size = image.size
        let scale = min(1, maxSide / max(1, max(size.width, size.height)))
        let target = CGSize(width: max(1, (size.width * scale).rounded()), height: max(1, (size.height * scale).rounded()))
        let renderer = UIGraphicsImageRenderer(size: target)
        let resized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        guard let jpeg = resized.jpegData(compressionQuality: 0.78) else { return nil }
        return jpeg.base64EncodedString()
    }
}

// MARK: 发布计划（v21 高审美原生工作台：一键带入已有计划 + 3+1 封面定制 + 无需重填动作）

struct BojiPlanComposer190: View {
    /// 传入已有计划时（如从「我的计划」直接点发布），所有训练日与周期自动预填，直接挑封面即可发布！
    var sourcePlan: BojiSharedPlan190? = nil

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var account: AccountService
    @Environment(\.dismiss) private var dismiss
    @Environment(\.clubPushed132) private var pushed197
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var planVault = BojiPlanPackVault197.shared

    @State private var initialized = false
    @State private var sourcePlanID = UUID().uuidString.lowercased()
    @State private var title = ""
    @State private var notes = ""
    @State private var split: BojiPlanSplit190 = .ppl
    @State private var weeks = 8
    @State private var goal = "增肌"
    @State private var progression = "none"
    @State private var delta: Double = 2.5

    /// 预填后的训练日数据（来自进行中计划或计划包），有数据时不再强制从训练包重选。
    @State private var importedPacks: [BojiSharedPack189] = []
    @State private var importedCycle: [Int?] = Array(repeating: nil, count: 7)
    @State private var importedRhythmMode: String? = nil
    @State private var importedLoopSequence: [Int?]? = nil
    @State private var importedRhythmLabel: String? = nil
    /// 从零手动拼装时使用的训练包映射（备选模式）。
    @State private var manualCycle: [UUID?] = Array(repeating: nil, count: 7)
    @State private var expandManualEditor = false

    /// 封面定制（3 套实体器物模板 + 自定义照片）
    @State private var coverStyle: BojiPlanCoverStyle197 = .riso
    @State private var coverPhoto: UIImage? = nil

    @State private var busy = false
    @State private var message: String?

    private var templates: [ManualPlanTemplate] { store.syncedPlanTemplates() }
    private var hairline: Color { Color(uiColor: .separator) }
    private var hairlineH: CGFloat { 1 / UIScreen.main.scale }

    private var activeManagedPlans: [ManagedPlan] {
        store.managedPlans.filter { !store.planIsEnded($0.id) && !store.planIsArchived($0.id) }
    }

    private var hasImportedSchedule: Bool {
        !importedPacks.isEmpty && importedCycle.contains(where: { $0 != nil })
    }

    private var previewDays: [BojiPlanDay197] {
        if let d = draft() { return d.days197 }
        return BojiPlanCard190.demo197(split: split.label, daysPerWeek: max(3, split.dayNames.count), seed: sourcePlanID)
    }

    var body: some View {
        ClubNavigationStack132 {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    if sourcePlan == nil && (!activeManagedPlans.isEmpty || !planVault.packs.isEmpty) {
                        quickImportSection
                    }
                    coverStudioSection
                    basicInfoSection
                    scheduleSection
                    progressionSection

                    if let message {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(BojiSemantic.danger)
                            .padding(.horizontal, 4)
                    }

                    Text("发布后会经过内容与图片审核，通过后公开展示在计划广场。系统会自动移除你的个人训练重量。")
                        .font(.caption)
                        .foregroundStyle(BojiColor.textTertiary)
                        .padding(.horizontal, 4)
                }
                .padding(.horizontal, BojiDS3.Space.page)
                .padding(.top, 10)
                .padding(.bottom, 108)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle("发布到计划广场")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if !pushed197 { Button("取消") { dismiss() }.disabled(busy) }
                }
            }
            .safeAreaInset(edge: .bottom) {
                BojiBottomBar(
                    title: busy ? "提交审核中…" : "提交审核并发布",
                    enabled: !busy && draft() != nil
                ) {
                    EmptyView()
                } action: {
                    Task { await publish() }
                }
            }
            .onAppear {
                guard !initialized else { return }
                initialized = true
                if let src = sourcePlan {
                    applySourcePlan(src)
                } else if let current = activeManagedPlans.first,
                          let extracted = BojiPlanExtractHelper197.sharedPlan(from: current, store: store) {
                    applySourcePlan(extracted)
                } else if let firstPack = planVault.packs.first {
                    applySourcePlan(firstPack.sharedPlan)
                } else if title.isEmpty {
                    title = split.label + " \(weeks) 周"
                    expandManualEditor = true
                }
            }
            .bojiOnChange(of: progression) { _, value in delta = value == "reps" ? 1 : 2.5 }
            .interactiveDismissDisabled(busy)
        }
    }

    // MARK: 一键选择已有计划（免重填）

    private var quickImportSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            BojiSectionLabel(title: "选择要发布的计划")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(activeManagedPlans) { plan in
                        let selected = sourcePlanID == plan.id && hasImportedSchedule
                        Button {
                            BojiHaptics.selection()
                            if let extracted = BojiPlanExtractHelper197.sharedPlan(from: plan, store: store) {
                                withAnimation(BojiDS3.Motion.quick(reduceMotion)) {
                                    applySourcePlan(extracted)
                                }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "calendar")
                                    .font(.caption.weight(.semibold))
                                Text(plan.version.title)
                                    .font(.footnote.weight(selected ? .semibold : .medium))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(selected ? BojiColor.invertedInk : BojiColor.textPrimary)
                            .padding(.horizontal, 14)
                            .frame(height: 36)
                            .background(selected ? BojiColor.inkPrimary : BojiColor.cardSurface, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    ForEach(planVault.packs) { pack in
                        let selected = sourcePlanID == pack.sharedPlan.sourcePlanID && hasImportedSchedule
                        Button {
                            BojiHaptics.selection()
                            withAnimation(BojiDS3.Motion.quick(reduceMotion)) {
                                applySourcePlan(pack.sharedPlan)
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "square.stack")
                                    .font(.caption.weight(.semibold))
                                Text(pack.title)
                                    .font(.footnote.weight(selected ? .semibold : .medium))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(selected ? BojiColor.invertedInk : BojiColor.textPrimary)
                            .padding(.horizontal, 14)
                            .frame(height: 36)
                            .background(selected ? BojiColor.inkPrimary : BojiColor.cardSurface, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: 封面定制台（3 套实体风格实时小样 + 自定义照片）

    private var coverStudioSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                BojiSectionLabel(title: "计划封面")
                Spacer()
                Text(coverStyle == .photo && coverPhoto != nil ? "自定义照片" : coverStyle.label)
                    .font(.caption)
                    .foregroundStyle(BojiColor.textTertiary)
                    .padding(.trailing, 4)
            }

            BojiPlanCoverStudioCard197(
                title: title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "我的训练计划" : title,
                subtitle: "\(draft()?.detectedRhythmShort ?? "每周 \(max(1, manualCycle.compactMap { $0 }.count)) 练")  \(goal)",
                weeks: weeks,
                days: previewDays,
                seed: sourcePlanID,
                coverStyle: $coverStyle,
                coverPhoto: $coverPhoto,
                compactPreview: false
            )
        }
    }

    // MARK: 基本信息卡

    private var basicInfoSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            BojiSectionLabel(title: "计划信息")
            BojiCard(padding: BojiDS3.Space.card) {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("计划名称")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(BojiColor.textSecondary)
                        TextField("例如：推拉腿 8 周增肌", text: $title)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                    }

                    Rectangle().fill(hairline).frame(height: hairlineH)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("一句话简介（选填）")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(BojiColor.textSecondary)
                        TextField("介绍适合人群、训练特点或注意点", text: $notes, axis: .vertical)
                            .lineLimit(2...4)
                            .font(.subheadline)
                            .foregroundStyle(BojiColor.textPrimary)
                    }

                    Rectangle().fill(hairline).frame(height: hairlineH)

                    HStack {
                        Text("训练目标")
                            .font(.subheadline)
                            .foregroundStyle(BojiColor.textSecondary)
                        Spacer()
                        Picker("目标", selection: $goal) {
                            ForEach(BojiPlanText190.goals, id: \.self) { Text($0).tag($0) }
                        }
                        .pickerStyle(.menu)
                        .tint(BojiColor.textPrimary)
                    }

                    Rectangle().fill(hairline).frame(height: hairlineH)

                    HStack(spacing: 10) {
                        Text("训练节奏")
                            .font(.subheadline)
                            .foregroundStyle(BojiColor.textSecondary)
                        Spacer()
                        Text(draft()?.detectedRhythmDetail ?? "根据排课自动识别")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(BojiColor.textPrimary)
                            .multilineTextAlignment(.trailing)
                            .lineLimit(2)
                    }

                    Rectangle().fill(hairline).frame(height: hairlineH)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("计划周期")
                            .font(.subheadline)
                            .foregroundStyle(BojiColor.textSecondary)
                        HStack(spacing: 8) {
                            ForEach(BojiPlanText190.weekOptions, id: \.self) { w in
                                let on = weeks == w
                                Button {
                                    BojiHaptics.selection()
                                    weeks = w
                                } label: {
                                    Text("\(w) 周")
                                        .font(.footnote.weight(on ? .semibold : .regular).monospacedDigit())
                                        .foregroundStyle(on ? BojiColor.invertedInk : BojiColor.textPrimary)
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 32)
                                        .background(on ? BojiColor.inkPrimary : BojiColor.brandMist, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: 已带入的排课预览（无需重填，也可按需微调）

    private var scheduleSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                BojiSectionLabel(title: "训练日安排")
                Spacer()
                if hasImportedSchedule {
                    Text("已自动带入 \(importedPacks.count) 个训练日")
                        .font(.caption)
                        .foregroundStyle(BojiSemantic.success)
                        .padding(.trailing, 4)
                }
            }

            BojiCard(padding: BojiDS3.Space.card) {
                VStack(alignment: .leading, spacing: 14) {
                    if let d = draft() {
                        BojiPlanWeekGrid190(plan: d, cellHeight: 38)
                        Rectangle().fill(hairline).frame(height: hairlineH)
                        VStack(spacing: 0) {
                            ForEach(Array(d.packs.enumerated()), id: \.offset) { idx, pk in
                                HStack(spacing: 10) {
                                    Text("\(idx + 1)")
                                        .font(BojiType.metric(17, .medium))
                                        .foregroundStyle(BojiColor.textTertiary)
                                        .frame(width: 20)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(pk.title)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(BojiColor.textPrimary)
                                            .lineLimit(1)
                                        Text(pk.moves.prefix(4).map(\.name).joined(separator: "、"))
                                            .font(.caption)
                                            .foregroundStyle(BojiColor.textSecondary)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 6)
                                    Text("\(pk.moves.count) 动作")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(BojiColor.textTertiary)
                                }
                                .padding(.vertical, 9)
                                if idx < d.packs.count - 1 {
                                    Rectangle().fill(hairline).frame(height: hairlineH)
                                }
                            }
                        }
                    } else {
                        Text("还没有训练日内容。可以从上方一键选已有计划，或展开下方从训练包组合。")
                            .font(.footnote)
                            .foregroundStyle(BojiColor.textSecondary)
                    }

                    if !templates.isEmpty {
                        Rectangle().fill(hairline).frame(height: hairlineH)
                        Button {
                            BojiHaptics.selection()
                            withAnimation(BojiDS3.Motion.quick(reduceMotion)) {
                                expandManualEditor.toggle()
                            }
                        } label: {
                            HStack {
                                Text(expandManualEditor ? "收起手动调整" : "改用本地训练包重新组合")
                                    .font(.footnote.weight(.medium))
                                    .foregroundStyle(BojiColor.textSecondary)
                                Spacer()
                                Image(systemName: expandManualEditor ? "chevron.up" : "chevron.down")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(BojiColor.textTertiary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if expandManualEditor {
                            VStack(spacing: 0) {
                                ForEach(0..<7, id: \.self) { day in
                                    HStack {
                                        Text("周" + BojiPlanText190.weekdays[day])
                                            .font(.subheadline)
                                            .foregroundStyle(BojiColor.textPrimary)
                                        Spacer()
                                        Picker("周\(day)", selection: Binding(
                                            get: { manualCycle[day] },
                                            set: { next in
                                                manualCycle[day] = next
                                                importedPacks = []
                                                importedCycle = Array(repeating: nil, count: 7)
                                                importedRhythmMode = nil
                                                importedLoopSequence = nil
                                                importedRhythmLabel = nil
                                            }
                                        )) {
                                            Text("休息").tag(UUID?.none)
                                            ForEach(templates) { t in
                                                Text(t.draft.title).tag(UUID?.some(t.id))
                                            }
                                        }
                                        .pickerStyle(.menu)
                                        .tint(BojiColor.textSecondary)
                                    }
                                    .frame(minHeight: 40)
                                    if day < 6 {
                                        Rectangle().fill(hairline).frame(height: hairlineH)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: 进阶规则卡

    private var progressionSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            BojiSectionLabel(title: "进阶方式")
            BojiCard(padding: BojiDS3.Space.card) {
                VStack(spacing: 12) {
                    HStack {
                        Text("加重规则")
                            .font(.subheadline)
                            .foregroundStyle(BojiColor.textSecondary)
                        Spacer()
                        Picker("规则", selection: $progression) {
                            Text("按自己节奏").tag("none")
                            Text("每周加重量").tag("weight")
                            Text("每周加次数").tag("reps")
                        }
                        .pickerStyle(.menu)
                        .tint(BojiColor.textPrimary)
                    }
                    if progression == "weight" {
                        Rectangle().fill(hairline).frame(height: hairlineH)
                        Stepper("每周 +\(BojiPlanText190.number(delta)) kg", value: $delta, in: 0.5...10, step: 0.5)
                    } else if progression == "reps" {
                        Rectangle().fill(hairline).frame(height: hairlineH)
                        Stepper("每周每组 +\(Int(max(1, delta))) 次", value: $delta, in: 1...5, step: 1)
                    }
                }
            }
        }
    }

    private func applySourcePlan(_ src: BojiSharedPlan190) {
        sourcePlanID = src.sourcePlanID.isEmpty ? UUID().uuidString.lowercased() : src.sourcePlanID
        title = src.title
        notes = src.notes
        split = BojiPlanSplit190(rawValue: src.split) ?? .ppl
        weeks = BojiPlanText190.weekOptions.contains(src.weeks) ? src.weeks : 4
        goal = BojiPlanText190.goals.contains(src.goal) ? src.goal : "增肌"
        progression = src.progression.type
        delta = src.progression.delta > 0 ? src.progression.delta : (progression == "reps" ? 1 : 2.5)
        importedPacks = src.packs
        importedCycle = src.cycle.count == 7 ? src.cycle : Array((src.cycle + Array(repeating: nil, count: 7)).prefix(7))
        importedRhythmMode = src.rhythmMode
        importedLoopSequence = src.loopSequence
        importedRhythmLabel = src.rhythmLabel
        // v23：如果该计划包本地已选过封面风格或自定义照片，发布到广场时自动继承
        if let matched = planVault.packs.first(where: { $0.id == sourcePlanID || $0.sharedPlan.sourcePlanID == sourcePlanID }) {
            if let localImg = BojiPlanLocalCoverStore197.shared.image(for: matched.id) {
                coverPhoto = localImg
                coverStyle = .photo
            } else if let remote = BojiRemoteCoverCache197.shared.image(for: matched.coverPhotoURL) {
                coverPhoto = remote
                coverStyle = .photo
            } else if let raw = matched.coverStyle, let parsed = BojiPlanCoverStyle197(rawValue: raw) {
                coverPhoto = nil
                coverStyle = parsed == .photo ? .riso : parsed
            }
        }
    }

    private func draft() -> BojiSharedPlan190? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if hasImportedSchedule {
            let cleanedPacks = importedPacks.map { pk -> BojiSharedPack189 in
                var copy = pk
                copy.includesWeight = false
                copy.moves = pk.moves.map { mv in
                    var m = mv
                    m.weight = nil
                    return m
                }
                return copy
            }
            let autoSplit: BojiPlanSplit190 = {
                switch cleanedPacks.count {
                case 1: return .full
                case 2: return .upperLower
                case 3: return .ppl
                case 4: return .split4
                default: return .split5
                }
            }()
            return BojiSharedPlan190(
                sourcePlanID: sourcePlanID,
                title: String(trimmed.prefix(80)),
                notes: String(notes.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300)),
                split: autoSplit.rawValue,
                weeks: weeks,
                goal: goal,
                level: BojiPlanLevel190.beginner.rawValue,
                cycle: importedCycle,
                progression: BojiPlanProgression190(type: progression, delta: progression == "none" ? 0 : delta),
                packs: cleanedPacks,
                rhythmMode: importedRhythmMode,
                loopSequence: importedLoopSequence,
                rhythmLabel: importedRhythmLabel
            )
        }
        var order: [UUID] = []
        for id in manualCycle.compactMap({ $0 }) where !order.contains(id) { order.append(id) }
        guard !order.isEmpty else { return nil }
        let byID = Dictionary(uniqueKeysWithValues: templates.map { ($0.id, $0) })
        var packs: [BojiSharedPack189] = []
        var indexOf: [UUID: Int] = [:]
        for id in order {
            guard let template = byID[id] else { continue }
            let pack = BojiPackShareBuilder189.payload(for: template, store: store, includeWeight: false)
            guard !pack.moves.isEmpty else { continue }
            indexOf[id] = packs.count
            packs.append(pack)
        }
        guard !packs.isEmpty else { return nil }
        let slots: [Int?] = manualCycle.map { $0.flatMap { indexOf[$0] } }
        guard slots.contains(where: { $0 != nil }) else { return nil }
        let autoSplit: BojiPlanSplit190 = {
            switch packs.count {
            case 1: return .full
            case 2: return .upperLower
            case 3: return .ppl
            case 4: return .split4
            default: return .split5
            }
        }()
        return BojiSharedPlan190(
            sourcePlanID: sourcePlanID,
            title: String(trimmed.prefix(80)),
            notes: String(notes.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300)),
            split: autoSplit.rawValue,
            weeks: weeks,
            goal: goal,
            level: BojiPlanLevel190.beginner.rawValue,
            cycle: slots,
            progression: BojiPlanProgression190(type: progression, delta: progression == "none" ? 0 : delta),
            packs: packs,
            rhythmMode: "weekdays",
            loopSequence: nil,
            rhythmLabel: "每周 \(slots.compactMap { $0 }.count) 练"
        )
    }

    private func publish() async {
        guard let plan = draft() else { return }
        busy = true
        message = nil
        defer { busy = false }
        let photoB64: String? = (coverStyle == .photo && coverPhoto != nil) ? coverPhoto.flatMap(BojiPlanExtractHelper197.compressCoverBase64) : nil
        let payload = BojiPlanPublishBody190(
            plan: plan,
            coverStyle: (coverStyle == .photo && photoB64 == nil) ? BojiPlanCoverStyle197.riso.rawValue : coverStyle.rawValue,
            coverImageBase64: photoB64
        )
        guard let body = BojiSocialAPI189.encode(payload) else { return }
        switch await BojiSocialAPI189.send(BojiPlanPublishResult190.self, account: account, path: "/plans", method: "POST", body: body) {
        case .ok(let value):
            BojiHaptics.success()
            if value.status == "blocked" {
                message = "没有通过审核，可以在「我发布的」里查看原因。"
                return
            }
            BojiToastCenter.shared.show(
                value.status == "published" ? "计划已发布到广场" : "已提交审核",
                detail: value.status == "published" ? nil : "审核通过后将在计划广场展示"
            )
            dismiss()
        case .unavailable:
            message = "计划广场暂未开放。"
        case .failed(let text):
            message = text.isEmpty ? "发布失败，请稍后重试。" : text
        }
    }
}

// MARK: 我发布的

struct BojiMyPlansView190: View {
    @EnvironmentObject private var account: AccountService
    @State private var plans: [BojiPlanCard190] = []
    @State private var loading = true

    var body: some View {
        List {
            if !loading && plans.isEmpty {
                Text("还没有发布过计划。").foregroundStyle(.secondary)
            }
            ForEach(plans) { card in
                HStack(spacing: 12) {
                    BojiPlanPoster197(card: card, compact: true, mini: true)
                        .frame(width: 54, height: 70)
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(card.title).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                            Spacer()
                            Text(status(card)).font(.caption.weight(.semibold)).foregroundStyle(statusColor(card))
                        }
                        Text("\(card.plan.span215)  \(card.plan.detectedRhythmShort)  \(card.followers) 人在练  \(card.likes ?? 0) 赞")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
                .swipeActions {
                    Button("下架", role: .destructive) { Task { await unpublish(card) } }
                }
            }
        }
        .overlay { if loading { ProgressView() } }
        .navigationTitle("我发布的计划")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
    }

    private func status(_ card: BojiPlanCard190) -> String {
        switch card.moderation?.status ?? "pending" {
        case "published": return "已公开"
        case "blocked": return "未通过"
        default: return "审核中"
        }
    }

    private func statusColor(_ card: BojiPlanCard190) -> Color {
        switch card.moderation?.status ?? "pending" {
        case "published": return BojiColor.emerald
        case "blocked": return BojiColor.actionRed
        default: return BojiColor.warningAmber
        }
    }

    private func load() async {
        if case .ok(let value) = await BojiSocialAPI189.send(BojiPlanList190.self, account: account, path: "/plans/mine") { plans = value.plans }
        loading = false
    }

    private func unpublish(_ card: BojiPlanCard190) async {
        if case .ok = await BojiSocialAPI189.send(BojiOK189.self, account: account, path: "/plans/\(card.id)", method: "DELETE") {
            plans.removeAll { $0.id == card.id }
        }
    }
}

// MARK: - 计划包本地资产库 + 真实服务端点赞同步

struct BojiPlanPack197: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var title: String
    var goal: String
    var splitLabel: String
    var weeks: Int
    var coverStyleIndex: Int
    /// 来源：自建 / AI 生成 / 计划广场 / 扫码导入
    var source: String
    var sourceID: String? = nil
    var sharedPlan: BojiSharedPlan190
    var createdAt: Date = Date()
    var coverStyle: String? = nil
    var coverPhotoURL: String? = nil

    var daysPerWeek: Int { max(1, sharedPlan.trainingDays) }
    var rhythm: [Bool] { (0..<7).map { sharedPlan.cycle.indices.contains($0) ? sharedPlan.cycle[$0] != nil : false } }
}

@MainActor
final class BojiPlanPackVault197: ObservableObject {
    static let shared = BojiPlanPackVault197()

    private let legacyPacksKey = "boji.planpacks.vault.v1"
    private let legacyLikesKey = "boji.planpacks.likes.v1"
    private var activeAccountID: Int?

    private var packsKey: String {
        if let id = activeAccountID { return "boji.planpacks.vault.v1.\(id)" }
        return legacyPacksKey
    }
    private var likesKey: String {
        if let id = activeAccountID { return "boji.planpacks.likes.v1.\(id)" }
        return legacyLikesKey
    }

    @Published private(set) var packs: [BojiPlanPack197] = []
    @Published private(set) var likedIDs: Set<String> = []
    @Published private(set) var serverLikeCounts: [String: Int] = [:]
    private var pendingLikes: [String: UUID] = [:]

    private init() {
        load()
    }

    /// v28: Scope saved plan packs and likes per account to prevent cross-account data leaks.
    func activate(accountID: Int?) {
        guard activeAccountID != accountID else { return }
        activeAccountID = accountID
        pendingLikes.removeAll()
        packs = []
        likedIDs = []
        serverLikeCounts = [:]
        guard let id = accountID else { return }
        let scopedPacksKey = "boji.planpacks.vault.v1.\(id)"
        let scopedLikesKey = "boji.planpacks.likes.v1.\(id)"
        let defaults = UserDefaults.standard
        // One-time migration for single-account legacy users upgrading to v28.
        if defaults.data(forKey: scopedPacksKey) == nil, let legacy = defaults.data(forKey: legacyPacksKey) {
            defaults.set(legacy, forKey: scopedPacksKey)
            defaults.removeObject(forKey: legacyPacksKey)
        }
        if defaults.stringArray(forKey: scopedLikesKey) == nil, let legacy = defaults.stringArray(forKey: legacyLikesKey) {
            defaults.set(legacy, forKey: scopedLikesKey)
            defaults.removeObject(forKey: legacyLikesKey)
        }
        load()
    }

    func erase(accountID: Int) {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: "boji.planpacks.vault.v1.\(accountID)")
        defaults.removeObject(forKey: "boji.planpacks.likes.v1.\(accountID)")
        if activeAccountID == accountID {
            packs = []
            likedIDs = []
            serverLikeCounts = [:]
        }
    }

    func load() {
        if let data = UserDefaults.standard.data(forKey: packsKey),
           let decoded = try? JSONDecoder().decode([BojiPlanPack197].self, from: data) {
            packs = decoded
        } else {
            packs = []
        }
        if let arr = UserDefaults.standard.stringArray(forKey: likesKey) {
            likedIDs = Set(arr)
        } else {
            likedIDs = []
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(packs) {
            UserDefaults.standard.set(data, forKey: packsKey)
        }
        UserDefaults.standard.set(Array(likedIDs), forKey: likesKey)
    }

    func save(_ pack: BojiPlanPack197) {
        if let idx = packs.firstIndex(where: { $0.id == pack.id }) {
            packs[idx] = pack
        } else {
            packs.insert(pack, at: 0)
        }
        persist()
    }

    func updateCover(id: String, style: BojiPlanCoverStyle197, photo: UIImage?) {
        guard let idx = packs.firstIndex(where: { $0.id == id }) else { return }
        let usePhoto = (style == .photo && photo != nil)
        BojiPlanLocalCoverStore197.shared.save(usePhoto ? photo : nil, for: id)
        packs[idx].coverStyle = usePhoto ? BojiPlanCoverStyle197.photo.rawValue : (style == .photo ? BojiPlanCoverStyle197.riso.rawValue : style.rawValue)
        if !usePhoto { packs[idx].coverPhotoURL = nil }
        persist()
    }

    func delete(id: String) {
        packs.removeAll { $0.id == id }
        BojiPlanLocalCoverStore197.shared.save(nil, for: id)
        persist()
    }

    func contains(sourceID: String) -> Bool {
        packs.contains { $0.sourceID == sourceID || $0.id == sourceID }
    }

    func saveFromSquare(card: BojiPlanCard190, chosen215: BojiSharedPlan190? = nil) {
        guard !contains(sourceID: card.id) else { return }
        let pack = BojiPlanPack197(
            id: UUID().uuidString,
            title: card.title,
            goal: card.goal,
            splitLabel: card.splitLabel ?? card.plan.splitKind?.label ?? "分化",
            weeks: card.weeks,
            coverStyleIndex: BojiStableHash197.index(card.id, mod: 6),
            source: card.official ? "官方精选" : "计划广场",
            sourceID: card.id,
            sharedPlan: chosen215 ?? card.plan,
            coverStyle: card.coverStyle,
            coverPhotoURL: card.coverPhotoURL
        )
        save(pack)
    }

    func syncServerLike(card: BojiPlanCard190) {
        if let count = card.likes {
            serverLikeCounts[card.id] = count
        }
        if let mine = card.myLiked {
            if mine { likedIDs.insert(card.id) } else { likedIDs.remove(card.id) }
            persist()
        }
    }

    func isLiked(planID: String) -> Bool {
        likedIDs.contains(planID)
    }

    func isLiked(card: BojiPlanCard190) -> Bool {
        if serverLikeCounts[card.id] != nil { return likedIDs.contains(card.id) }
        return card.myLiked ?? likedIDs.contains(card.id)
    }

    func likeCount(for card: BojiPlanCard190) -> Int {
        if let live = serverLikeCounts[card.id] {
            return max(0, live)
        }
        if let serverCount = card.likes {
            return max(0, serverCount)
        }
        return likedIDs.contains(card.id) ? 1 : 0
    }

    func toggleLike(card: BojiPlanCard190, account: AccountService) {
        guard let owner = activeAccountID, owner == account.user?.id,
              pendingLikes[card.id] == nil else { return }
        let planID = card.id
        let target = !isLiked(card: card)
        let ticket = UUID()
        pendingLikes[planID] = ticket
        Task {
            let result = await BojiSocialAPI189.send(
                BojiPlanLikeResult197.self, account: account,
                path: "/plans/\(planID)/like", method: target ? "POST" : "DELETE"
            )
            guard pendingLikes[planID] == ticket else { return }
            pendingLikes.removeValue(forKey: planID)
            guard activeAccountID == owner, account.user?.id == owner else { return }
            switch result {
            case .ok(let response):
                guard let total = response.likes, let liked = response.liked else {
                    BojiToastCenter.shared.show("点赞状态暂时无法确认", kind: .warning)
                    return
                }
                if liked { likedIDs.insert(planID) } else { likedIDs.remove(planID) }
                serverLikeCounts[planID] = total
                persist()
            case .unavailable:
                BojiToastCenter.shared.show("计划广场暂不可用", kind: .warning)
            case .failed(let message):
                BojiToastCenter.shared.show(message.isEmpty ? "点赞未保存，请重试" : message, kind: .warning)
            }
        }
    }
}

// MARK: - v21 #4：双轨免备案计划深链 / 二维码 / 口令编解码（bojiclub://plan/ + #d= + IP H5 + #BJPLAN:#）

struct BojiPlanLink197: Identifiable, Equatable {
    let id = UUID()
    let planID: String?
    let inlinePlan: BojiSharedPlan190?
    let rawText: String
}

enum BojiPlanShareCodec197 {
    static let h5BaseURL = "https://api.bojiclub.fun/p/"

    static func isServerPlanID(_ id: String) -> Bool {
        let lower = id.lowercased()
        guard lower.count == 32 else { return false }
        return lower.allSatisfy { ("0"..."9").contains($0) || ("a"..."f").contains($0) }
    }

    static func inlineToken(_ plan: BojiSharedPlan190) -> String? {
        var compact = plan
        compact.notes = String(plan.notes.prefix(80))
        compact.packs = plan.packs.map { pk in
            var copy = pk
            copy.includesWeight = false
            copy.moves = pk.moves.map { mv in
                var m = mv
                m.weight = nil
                m.query = nil
                return m
            }
            return copy
        }
        guard let json = try? JSONEncoder().encode(compact),
              let zipped = try? (json as NSData).compressed(using: .zlib) as Data else { return nil }
        return zipped.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func decodeInline(_ token: String) -> BojiSharedPlan190? {
        guard !token.isEmpty, token.count <= 8000 else { return nil }
        var text = token.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while text.count % 4 != 0 { text += "=" }
        guard let zipped = Data(base64Encoded: text),
              let json = try? (zipped as NSData).decompressed(using: .zlib) as Data,
              json.count <= 128 * 1024 else { return nil }
        return try? JSONDecoder().decode(BojiSharedPlan190.self, from: json)
    }

    static func shareURLString(planID: String, title: String) -> String {
        isServerPlanID(planID) ? "bojiclub://plan/\(planID.lowercased())" : "bojiclub://plan/local"
    }

    static func h5URLString(planID: String) -> String? {
        isServerPlanID(planID) ? (h5BaseURL + planID.lowercased()) : nil
    }

    static func qrPayload(planID: String, sharedPlan: BojiSharedPlan190) -> String {
        if isServerPlanID(planID) {
            return "bojiclub://plan/\(planID.lowercased())"
        }
        if let token = inlineToken(sharedPlan), token.count <= 2100 {
            return "bojiclub://plan/local#d=\(token)"
        }
        return "bojiclub://plan/\(planID)"
    }

    static func commandToken(planID: String, sharedPlan: BojiSharedPlan190) -> String {
        if isServerPlanID(planID) {
            return "#BJPLAN:\(planID.lowercased())#"
        }
        if let token = inlineToken(sharedPlan) {
            return "#BJPLAN:d:\(token)#"
        }
        return "#BJPLAN:\(planID)#"
    }

    static func socialCopyText(title: String, weeks: Int, daysPerWeek: Int, planID: String) -> String {
        let token = "#BJPLAN:\(planID)#"
        let h5 = h5URLString(planID: planID).map { "\n预览页：\($0)" } ?? ""
        return "我在薄肌俱乐部发现了一套训练计划「\(title)」（\(weeks) 周  每周 \(daysPerWeek) 练），复制口令打开薄肌俱乐部一键导入：\(token)\(h5)"
    }

    static func socialCopyText(title: String, weeks: Int, daysPerWeek: Int, planID: String, sharedPlan: BojiSharedPlan190) -> String {
        let token = commandToken(planID: planID, sharedPlan: sharedPlan)
        let h5 = h5URLString(planID: planID).map { "\n浏览器预览：\($0)" } ?? ""
        return "我在薄肌俱乐部整理了一套训练计划「\(title)」（\(sharedPlan.span215)  \(sharedPlan.detectedRhythmShort)），复制整段口令打开薄肌俱乐部（扫一扫 → 粘贴口令）一键跟练：\n\(token)\(h5)"
    }

    static func qrImage(planID: String, title: String) -> UIImage? {
        BojiPackCodec189.qrImage(shareURLString(planID: planID, title: title), side: 480)
    }

    static func qrImage(planID: String, sharedPlan: BojiSharedPlan190) -> UIImage? {
        BojiPackCodec189.qrImage(qrPayload(planID: planID, sharedPlan: sharedPlan), side: 560)
    }

    static func parse(_ url: URL) -> BojiPlanLink197? {
        parse(url.absoluteString)
    }

    /// 统一解析 4 种形式：bojiclub://plan/{id}、bojiclub://plan/local#d=…、https://api.bojiclub.fun/p/{id}、#BJPLAN:…# 口令。
    static func parse(_ raw: String) -> BojiPlanLink197? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        // 1. 口令形式 #BJPLAN:d:<base64url># 或 #BJPLAN:<32hex>#
        if let start = text.range(of: "#BJPLAN:") {
            let rest = text[start.upperBound...]
            if let end = rest.firstIndex(of: "#") {
                let body = String(rest[..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
                if body.hasPrefix("d:") {
                    let token = String(body.dropFirst(2))
                    if let decoded = decodeInline(token) {
                        return BojiPlanLink197(planID: nil, inlinePlan: decoded, rawText: text)
                    }
                } else if isServerPlanID(body) {
                    return BojiPlanLink197(planID: body.lowercased(), inlinePlan: nil, rawText: text)
                }
            }
        }

        // 2. bojiclub://plan/... 链接（可能夹杂在一段文字中）
        if let range = text.range(of: "bojiclub://plan/", options: .caseInsensitive) {
            let tail = String(text[range.lowerBound...]).components(separatedBy: .whitespacesAndNewlines).first ?? ""
            if let url = URL(string: tail) {
                let pathID = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                var inline: BojiSharedPlan190? = nil
                if let frag = url.fragment, frag.hasPrefix("d=") {
                    inline = decodeInline(String(frag.dropFirst(2)))
                }
                if inline != nil || isServerPlanID(pathID) {
                    return BojiPlanLink197(
                        planID: isServerPlanID(pathID) ? pathID.lowercased() : nil,
                        inlinePlan: inline,
                        rawText: tail
                    )
                }
            }
        }

        // 3. HTTPS 预览页 https://api.bojiclub.fun/p/{32hex} 或 https://bojiclub.fun/p/{32hex}
        if let range = text.range(of: "/p/") {
            let after = String(text[range.upperBound...])
            let candidate = String(after.prefix(32))
            if isServerPlanID(candidate) {
                return BojiPlanLink197(planID: candidate.lowercased(), inlinePlan: nil, rawText: text)
            }
        }

        return nil
    }
}

// MARK: - v18.3：计划分享海报（1080×1350）3 套新模板，和计划封面同一套视觉
//
// 原来：杂志封面（深色渐变 + 一个黄色大数字）、训练小票（拟物锯齿）、瑞士网格（常见套路），切换用黑色胶囊、预览只有 300pt。
// 现在：
//   · 大字（number）：整张封面底色，一个超大「3×」从右下角出血裁切，标题压左下，底部 7 个节奏点 + 小二维码；
//   · 课表（lineup）：音乐节阵容海报式，一行一天「周一  推 · 胸肩三头」超粗字排满，休息日只留淡色描边感的字；
//   · 照片（photo）：训练照满版 + 双色调（封面底色上色），标题镂空透出照片，数据压在底部一条。
// 底色 6 选 1（和计划封面同一套 BojiTypeCoverTone）。

enum BojiPlanShareTemplate197: String, CaseIterable, Identifiable {
    case number = "大字"
    case lineup = "课表"
    case photo = "照片"

    var id: String { rawValue }
    var supportsPhoto: Bool { self == .photo }
}

struct BojiPlanSharePosterView197: View {
    let title: String
    let planID: String
    let sharedPlan: BojiSharedPlan190
    let authorName: String
    var template: BojiPlanShareTemplate197 = .number
    var photo: UIImage? = nil
    /// BojiTypeCoverTone.all 的下标；nil = 按计划 id 稳定取色（和计划封面一致）。
    var toneIndex: Int? = nil

    private var tone: BojiTypeCoverTone {
        if let toneIndex, BojiTypeCoverTone.all.indices.contains(toneIndex) { return BojiTypeCoverTone.all[toneIndex] }
        return BojiTypeCoverTone.tone(seed: planID)
    }
    private var days: [BojiPlanDay197] { sharedPlan.days197 }
    private var trainingDays: Int { max(1, sharedPlan.trainingDays) }
    private var qrImage: UIImage? { BojiPlanShareCodec197.qrImage(planID: planID, sharedPlan: sharedPlan) }
    private var splitLabel: String { sharedPlan.splitKind?.label ?? sharedPlan.split }
    private var cleanTitle: String {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? "训练计划" : t
    }

    var body: some View {
        Group {
            switch template {
            case .number: numberTemplate
            case .lineup: lineupTemplate
            case .photo: photoTemplate
            }
        }
        .frame(width: 1080, height: 1350)
        .clipped()
        .environment(\.colorScheme, .light)
    }

    // MARK: 共用小件

    private var brandLine: some View {
        HStack {
            Text("BOJI CLUB")
                .font(.system(size: 30, weight: .heavy))
                .tracking(6)
            Spacer()
            Text("训练计划")
                .font(.system(size: 30, weight: .semibold))
        }
        .foregroundStyle(tone.muted)
    }

    private func rhythmDots(size: CGFloat, ink: Color, muted: Color) -> some View {
        let count = sharedPlan.isLoop ? sharedPlan.effectiveLoopSequence.count : 7
        let side = min(size, 260 / CGFloat(max(1, count)))
        return HStack(spacing: side * 0.7) {
            ForEach(0..<count, id: \.self) { i in
                let on = sharedPlan.isLoop ? sharedPlan.effectiveLoopSequence[i] != nil : (days.indices.contains(i) && days[i].family != nil)
                Circle()
                    .fill(on ? ink : muted.opacity(0.6))
                    .frame(width: on ? side : side * 0.45, height: on ? side : side * 0.45)
                    .frame(width: side, height: side)
            }
        }
    }

    @ViewBuilder
    private func qr(_ side: CGFloat) -> some View {
        if let qrImage {
            Image(uiImage: qrImage)
                .interpolation(.none)
                .resizable()
                .frame(width: side, height: side)
                .padding(14)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    // MARK: 模板 1 · 大字

    private var numberTemplate: some View {
        // 大数字只占上面 800pt 的区域，从顶部和右边出血；标题、信息、二维码在下面单独一块，两者不重叠。
        VStack(alignment: .leading, spacing: 0) {
            // 用 overlay 放大数字：overlay 不参与尺寸计算，超大字号不会把这块撑高。
            Color.clear
                .frame(width: 1080, height: 790)
                .overlay(alignment: .topTrailing) {
                    Text("\(trainingDays)×")
                        .font(.system(size: 860, weight: .black, design: .rounded).width(.compressed))
                        .tracking(-30)
                        .foregroundStyle(tone.ink)
                        .fixedSize()
                        .offset(x: 70, y: -110)
                }
                .overlay(alignment: .topLeading) {
                    Text("BOJI CLUB")
                        .font(.system(size: 30, weight: .heavy))
                        .tracking(6)
                        .foregroundStyle(tone.muted)
                        .padding(80)
                }
                .clipped()
            VStack(alignment: .leading, spacing: 0) {
                Text("\(sharedPlan.detectedRhythmShort)  \(sharedPlan.span215)")
                    .font(.system(size: 38, weight: .semibold))
                    .foregroundStyle(tone.muted)
                Text(cleanTitle)
                    .font(.system(size: 100, weight: .heavy))
                    .foregroundStyle(tone.ink)
                    .lineLimit(2)
                    .minimumScaleFactor(0.55)
                    .padding(.top, 6)
                Spacer(minLength: 20)
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 22) {
                        Text("\(splitLabel)  \(authorName)")
                            .font(.system(size: 32, weight: .medium))
                            .foregroundStyle(tone.muted)
                            .lineLimit(1)
                        rhythmDots(size: 30, ink: tone.ink, muted: tone.muted)
                    }
                    Spacer()
                    qr(140)
                }
            }
            .padding(.horizontal, 80)
            .padding(.bottom, 80)
            .frame(width: 1080, height: 560, alignment: .topLeading)
        }
        .background(tone.ground)
    }

    // MARK: 模板 2 · 课表（音乐节阵容式）

    private var lineup215: some View {
        let seq = sharedPlan.effectiveLoopSequence
        let columns = seq.count <= 8 ? 1 : (seq.count <= 16 ? 2 : (seq.count <= 32 ? 4 : 7))
        let height: CGFloat = 640 / CGFloat(max(1, (seq.count + columns - 1) / columns))
        return LazyVGrid(columns:Array(repeating:GridItem(.flexible(), spacing:16),count:columns), spacing:4) {
            ForEach(seq.indices,id:\.self) { i in
                let pack = seq[i].flatMap { sharedPlan.packs.indices.contains($0) ? sharedPlan.packs[$0] : nil }
                Text("D\(i+1)  " + (pack?.title ?? "休息"))
                    .font(.system(size: columns > 2 ? 26 : 38,weight:.bold))
                    .lineLimit(1).minimumScaleFactor(0.45)
                    .foregroundStyle(pack == nil ? tone.muted : tone.ink)
                    .frame(maxWidth:.infinity,minHeight:min(100,height),alignment:.leading)
            }
        }
    }

    private var lineupTemplate: some View {
        let names = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]
        return ZStack(alignment: .topLeading) {
            tone.ground
            VStack(alignment: .leading, spacing: 0) {
                brandLine
                Text(cleanTitle)
                    .font(.system(size: 76, weight: .heavy))
                    .foregroundStyle(tone.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .padding(.top, 34)
                Text("\(sharedPlan.span215)  \(sharedPlan.detectedRhythmShort)  \(splitLabel)")
                    .font(.system(size: 34, weight: .medium))
                    .foregroundStyle(tone.muted)
                    .padding(.top, 6)
                Rectangle().fill(tone.ink).frame(height: 6).padding(.vertical, 36)
                if sharedPlan.isLoop {
                    lineup215
                } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(0..<7, id: \.self) { i in
                        let slot = (sharedPlan.cycle.indices.contains(i) ? sharedPlan.cycle[i] : nil)
                        let pack: BojiSharedPack189? = slot.flatMap { sharedPlan.packs.indices.contains($0) ? sharedPlan.packs[$0] : nil }
                        HStack(alignment: .firstTextBaseline, spacing: 28) {
                            Text(names[i])
                                .font(.system(size: 30, weight: .bold))
                                .foregroundStyle(tone.muted)
                                .frame(width: 96, alignment: .leading)
                            if let pack {
                                Text(pack.family197.glyph197)
                                    .font(.system(size: 64, weight: .black))
                                    .foregroundStyle(tone.ink)
                                Text(pack.title)
                                    .font(.system(size: 46, weight: .heavy))
                                    .foregroundStyle(tone.ink)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.5)
                            } else {
                                Text("休息")
                                    .font(.system(size: 64, weight: .black))
                                    .foregroundStyle(tone.ink.opacity(0.16))
                            }
                        }
                    }
                }
                }
                Spacer(minLength: 20)
                HStack(alignment: .bottom) {
                    Text("扫码导入  " + authorName)
                        .font(.system(size: 30, weight: .medium))
                        .foregroundStyle(tone.muted)
                    Spacer()
                    qr(130)
                }
            }
            .padding(80)
        }
    }

    // MARK: 模板 3 · 照片（双色调 + 镂空标题）

    private var photoTemplate: some View {
        ZStack(alignment: .bottomLeading) {
            tone.ground
            if let photo {
                Image(uiImage: photo)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 1080, height: 1350)
                    .clipped()
                    .grayscale(1)
                    .contrast(1.15)
                    // 双色调：保留照片明暗，色相换成底色。
                    .overlay { Rectangle().fill(tone.ground.opacity(0.9)).blendMode(BlendMode.color) }
                    .overlay(tone.ground.opacity(0.12))
            } else {
                LinearGradient(colors: [tone.ground, tone.ink.opacity(0.35)], startPoint: .top, endPoint: .bottom)
                Image(systemName: "figure.strengthtraining.traditional")
                    .font(.system(size: 520, weight: .ultraLight))
                    .foregroundStyle(tone.ink.opacity(0.12))
                    .frame(width: 1080, height: 1100)
            }
            VStack(alignment: .leading, spacing: 0) {
                brandLine.padding(80)
                Spacer()
                // 镂空标题：实色带上把字挖掉，透出下面的照片。
                ZStack(alignment: .leading) {
                    Rectangle().fill(tone.ink)
                    Text(cleanTitle)
                        .font(.system(size: 150, weight: .black).width(.compressed))
                        .lineLimit(1)
                        .minimumScaleFactor(0.4)
                        .padding(.horizontal, 70)
                        .blendMode(.destinationOut)
                }
                .compositingGroup()
                .frame(height: 230)
                HStack(alignment: .center, spacing: 28) {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("\(sharedPlan.span215)  \(sharedPlan.detectedRhythmShort)  \(splitLabel)")
                            .font(.system(size: 36, weight: .semibold))
                            .foregroundStyle(tone.ink)
                            .lineLimit(1)
                        rhythmDots(size: 26, ink: tone.ink, muted: tone.muted)
                    }
                    Spacer()
                    qr(120)
                }
                .padding(.horizontal, 80)
                .frame(height: 230)
                .background(tone.ground)
            }
        }
    }
}

// MARK: - v18.3：分享页（整屏宽预览，左右滑换模板，底色 6 选 1，底部一条玻璃操作栏）

struct BojiPlanShareSheet197: View {
    let title: String
    let planID: String
    let sharedPlan: BojiSharedPlan190
    let authorName: String
    var coverPhotoURL: String? = nil
    var initialPhoto: UIImage? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var template: BojiPlanShareTemplate197 = .number
    @State private var toneIndex: Int? = nil
    @State private var customPhoto: UIImage? = nil
    @State private var photoPickerItem: PhotosPickerItem? = nil
    @State private var renderedPoster: Image? = nil
    @State private var renderedUIImage: UIImage? = nil

    private var shareText: String {
        BojiPlanShareCodec197.socialCopyText(
            title: title,
            weeks: sharedPlan.weeks,
            daysPerWeek: max(1, sharedPlan.trainingDays),
            planID: planID,
            sharedPlan: sharedPlan
        )
    }

    private var resolvedToneIndex: Int {
        toneIndex ?? (BojiTypeCoverTone.all.firstIndex(of: BojiTypeCoverTone.tone(seed: planID)) ?? 0)
    }

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                let previewW = max(1, geo.size.width - 40)
                let previewH = previewW * 1350 / 1080
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 18) {
                        TabView(selection: $template) {
                            ForEach(BojiPlanShareTemplate197.allCases) { item in
                                BojiPlanSharePosterView197(
                                    title: title, planID: planID, sharedPlan: sharedPlan, authorName: authorName,
                                    template: item, photo: customPhoto, toneIndex: resolvedToneIndex
                                )
                                .scaleEffect(previewW / 1080, anchor: .topLeading)
                                .frame(width: previewW, height: previewH, alignment: .topLeading)
                                .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                                .tag(item)
                            }
                        }
                        .tabViewStyle(.page(indexDisplayMode: .never))
                        .frame(height: previewH)
                        .bojiOnChange(of: template) { _, _ in BojiHaptics.selection() }

                        // 模板名（当前那个加粗）
                        HStack(spacing: 18) {
                            ForEach(BojiPlanShareTemplate197.allCases) { item in
                                Button {
                                    withAnimation(.snappy) { template = item }
                                } label: {
                                    Text(item.rawValue)
                                        .font(.system(size: 15, weight: template == item ? .bold : .regular))
                                        .foregroundStyle(template == item ? BojiColor.textPrimary : BojiColor.textTertiary)
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        // 底色
                        HStack(spacing: 14) {
                            ForEach(Array(BojiTypeCoverTone.all.enumerated()), id: \.offset) { index, tone in
                                Button {
                                    BojiHaptics.selection()
                                    toneIndex = index
                                } label: {
                                    Circle()
                                        .fill(tone.ground)
                                        .frame(width: 30, height: 30)
                                        .overlay(Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
                                        .padding(3)
                                        .overlay(Circle().strokeBorder(resolvedToneIndex == index ? BojiColor.textPrimary : Color.clear, lineWidth: 2))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("底色 \(index + 1)")
                            }
                        }

                        if template.supportsPhoto {
                            HStack(spacing: 14) {
                                PhotosPicker(selection: $photoPickerItem, matching: .images) {
                                    Label(customPhoto == nil ? "选一张训练照" : "换一张照片", systemImage: "photo")
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(BojiColor.textPrimary)
                                        .padding(.horizontal, 16)
                                        .frame(height: 40)
                                        .bojiLiquidGlass(in: Capsule(), interactive: true)
                                }
                                if customPhoto != nil {
                                    Button("去掉照片") {
                                        BojiHaptics.tick()
                                        customPhoto = nil
                                    }
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(BojiColor.textSecondary)
                                }
                            }
                        }

                        Text(BojiPlanShareCodec197.isServerPlanID(planID)
                             ? "好友可以扫码、相册识码或粘贴口令导入。"
                             : "完整课表已经编码进二维码和口令，不用发布也能分享给好友导入。")
                            .font(.system(size: 13))
                            .foregroundStyle(BojiColor.textTertiary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 6)
                    .padding(.bottom, 24)
                }
            }
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle("分享训练计划")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) { actionBar }
            .onAppear {
                if customPhoto == nil {
                    customPhoto = initialPhoto
                        ?? BojiPlanLocalCoverStore197.shared.image(for: planID)
                        ?? BojiPlanLocalCoverStore197.shared.image(for: sharedPlan.sourcePlanID)
                        ?? BojiRemoteCoverCache197.shared.image(for: coverPhotoURL)
                }
                rerender()
            }
            .bojiOnChange(of: template) { _, _ in rerender() }
            .bojiOnChange(of: toneIndex) { _, _ in rerender() }
            .bojiOnChange(of: customPhoto) { _, _ in rerender() }
            .bojiOnChange(of: photoPickerItem) { _, item in
                guard let item else { return }
                Task {
                    defer { photoPickerItem = nil }
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let img = UIImage(data: data) {
                        customPhoto = img
                        template = .photo
                        BojiHaptics.success()
                    }
                }
            }
        }
        .presentationDetents([.large])
    }

    /// 底部玻璃操作栏：存图 · 分享 · 复制口令。
    private var actionBar: some View {
        HStack(spacing: 10) {
            barButton("arrow.down.to.line", "存图") {
                guard let renderedUIImage else { return }
                UIImageWriteToSavedPhotosAlbum(renderedUIImage, nil, nil, nil)
                BojiHaptics.success()
                BojiToastCenter.shared.show("已保存到相册")
            }
            if let renderedPoster {
                ShareLink(item: renderedPoster, preview: SharePreview(title, image: renderedPoster)) {
                    Label("分享", systemImage: "square.and.arrow.up")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(BojiColor.invertedInk)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(BojiColor.textPrimary, in: Capsule())
                }
            }
            barButton("doc.on.doc", "口令") {
                UIPasteboard.general.string = shareText
                BojiHaptics.success()
                BojiToastCenter.shared.show("已复制计划口令", detail: "好友粘贴即可导入")
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background {
            LinearGradient(colors: [Color.appBackground.opacity(0), Color.appBackground.opacity(0.95)], startPoint: .top, endPoint: .center)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
    }

    private func barButton(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol).font(.system(size: 17, weight: .semibold))
                Text(title).font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(BojiColor.textPrimary)
            .frame(width: 64, height: 52)
            .bojiLiquidGlass(in: Capsule(), interactive: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private func rerender() {
        let view = BojiPlanSharePosterView197(
            title: title,
            planID: planID,
            sharedPlan: sharedPlan,
            authorName: authorName,
            template: template,
            photo: customPhoto,
            toneIndex: resolvedToneIndex
        )
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1.0
        if let ui = renderer.uiImage {
            renderedUIImage = ui
            renderedPoster = Image(uiImage: ui)
        }
    }
}

// MARK: - v21 #4：扫码 / 口令 / 深链 计划导入预览弹窗

struct BojiPlanImportSheet197: View {
    let link: BojiPlanLink197
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var account: AccountService
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var planVault = BojiPlanPackVault197.shared

    @State private var loading = false
    @State private var error: String?
    @State private var resolvedCard: BojiPlanCard190?
    @State private var resolvedPlan: BojiSharedPlan190?

    private var displayTitle: String { resolvedCard?.title ?? resolvedPlan?.title ?? "训练计划" }
    private var displayWeeks: Int { resolvedCard?.weeks ?? resolvedPlan?.weeks ?? 4 }
    private var displayGoal: String { resolvedCard?.goal ?? resolvedPlan?.goal ?? "综合" }
    private var displaySplit: String { resolvedCard?.splitLabel ?? resolvedPlan?.splitKind?.label ?? "分化" }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    if loading {
                        VStack(spacing: 12) {
                            ProgressView()
                            Text("正在读取训练计划…")
                                .font(.footnote)
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 60)
                    } else if let error {
                        PlanNoticeBlock196(title: "无法读取计划", subtitle: error)
                    } else if let plan = resolvedPlan {
                        BojiCard(padding: BojiDS3.Space.card) {
                            VStack(alignment: .leading, spacing: 14) {
                                HStack(alignment: .top, spacing: 14) {
                                    BojiPlanPoster197(
                                        title: displayTitle,
                                        subtitle: "\(displaySplit)  \(displayGoal)",
                                        weeks: displayWeeks,
                                        days: plan.days197,
                                        seed: resolvedCard?.id ?? plan.sourcePlanID,
                                        compact: true,
                                        mini: true,
                                        coverStyle: resolvedCard?.coverStyle,
                                        coverPhotoURL: resolvedCard?.coverPhotoURL
                                    )
                                    .frame(width: 78, height: 102)

                                    VStack(alignment: .leading, spacing: 6) {
                                        Text(displayTitle)
                                            .font(.title3.weight(.bold))
                                            .foregroundStyle(BojiColor.textPrimary)
                                            .lineLimit(2)
                                        Text(resolvedCard.map { $0.official ? "薄肌俱乐部官方" : "作者：\($0.author.name)" } ?? "好友分享计划")
                                            .font(.footnote)
                                            .foregroundStyle(BojiColor.textSecondary)
                                        Text("\(plan.span215)  \(plan.detectedRhythmShort)  \(displayGoal)")
                                            .font(.caption.weight(.medium).monospacedDigit())
                                            .foregroundStyle(BojiColor.textTertiary)
                                    }
                                    Spacer(minLength: 0)
                                }

                                BojiPlanWeekGrid190(plan: plan, cellHeight: 38)
                            }
                        }

                        VStack(alignment: .leading, spacing: 10) {
                            BojiSectionLabel(title: "包含 \(plan.packs.count) 个训练日")
                            BojiCard(padding: 0) {
                                VStack(spacing: 0) {
                                    ForEach(Array(plan.packs.enumerated()), id: \.offset) { idx, pk in
                                        HStack(spacing: 12) {
                                            Text("\(idx + 1)")
                                        .font(BojiType.metric(17, .medium))
                                        .foregroundStyle(BojiColor.textTertiary)
                                        .frame(width: 20)
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(pk.title)
                                                    .font(.subheadline.weight(.semibold))
                                                    .foregroundStyle(BojiColor.textPrimary)
                                                Text(pk.moves.prefix(4).map(\.name).joined(separator: "、"))
                                                    .font(.caption)
                                                    .foregroundStyle(BojiColor.textSecondary)
                                                    .lineLimit(1)
                                            }
                                            Spacer()
                                            Text("\(pk.moves.count) 动作")
                                                .font(.caption.monospacedDigit())
                                                .foregroundStyle(BojiColor.textTertiary)
                                        }
                                        .padding(.horizontal, 16)
                                        .padding(.vertical, 12)
                                        if idx < plan.packs.count - 1 {
                                            ListRowHairline().padding(.leading, 16)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, BojiDS3.Space.page)
                .padding(.top, 12)
                .padding(.bottom, 108)
            }
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle("导入训练计划")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let plan = resolvedPlan {
                    HStack(spacing: 10) {
                        Button {
                            saveToVault(plan)
                            BojiHaptics.success()
                            BojiToastCenter.shared.show("已存进「我的计划包」")
                            dismiss()
                        } label: {
                            Text("存为计划包")
                        }
                        .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .large, fillsWidth: true))

                        Button {
                            applyImportedPlan(plan)
                        } label: {
                            Text("应用到日历")
                        }
                        .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .large, fillsWidth: true))
                    }
                    .clubGlassGroup(spacing: 10)
                    .padding(.horizontal, BojiDS3.Space.page)
                    .padding(.top, 10)
                    .padding(.bottom, 8)
                    .background(Color.appBackground.opacity(0.95).ignoresSafeArea())
                }
            }
            .task {
                if let inline = link.inlinePlan {
                    resolvedPlan = inline
                    return
                }
                guard let id = link.planID else {
                    error = "链接或口令格式不正确。"
                    return
                }
                loading = true
                defer { loading = false }
                switch await BojiSocialAPI189.send(BojiPlanDetail190.self, account: account, path: "/plans/\(id)") {
                case .ok(let res):
                    resolvedCard = res.plan
                    resolvedPlan = res.plan.plan
                case .unavailable:
                    error = "计划服务暂不可用，请稍后再试。"
                case .failed(let msg):
                    error = msg.isEmpty ? "这份计划可能已下架或不存在。" : msg
                }
            }
        }
        .presentationDetents([.large])
    }

    private func saveToVault(_ plan: BojiSharedPlan190) {
        let pack = BojiPlanPack197(
            id: UUID().uuidString,
            title: displayTitle,
            goal: displayGoal,
            splitLabel: displaySplit,
            weeks: displayWeeks,
            coverStyleIndex: BojiStableHash197.index(displayTitle, mod: 6),
            source: "扫码导入",
            sourceID: resolvedCard?.id ?? plan.sourcePlanID,
            sharedPlan: plan,
            coverStyle: resolvedCard?.coverStyle,
            coverPhotoURL: resolvedCard?.coverPhotoURL
        )
        planVault.save(pack)
    }

    private func applyImportedPlan(_ plan: BojiSharedPlan190) {
        saveToVault(plan)
        let id = resolvedCard?.id ?? (plan.sourcePlanID.isEmpty ? UUID().uuidString : plan.sourcePlanID)
        let start = ClubDates.calendar.startOfDay(for: Date())
        let success: Bool
        var failReason: String?
        if plan.isLoop {
            let draft = BojiPlanApplier190.schedule215(plan, id: id, start: start, delay: true, replace: true, store: store)
            let committed = BojiPlanApplier190.commit215WithReason(plan, id: id, start: start, schedule: draft, store: store, replaceExisting: true)
            success = committed.ok
            failReason = committed.reason
        } else {
            let tag = BojiPlanApplier190.instanceTag(id)
            store.endOtherPlans195(except: tag)
            let outcome = BojiPlanApplier190.apply(plan, id: id, start: start, skipBusy: true, store: store, versionID: tag)
            success = outcome.trainingDays > 0 && store.recordSquarePlan195(versionID: tag, title: displayTitle, start: start, weeks: displayWeeks, notes: nil)
            if !success {
                failReason = store.takeMessage(fallback: "计划里没有可排的训练动作")
            }
        }
        if success {
            if let serverID = resolvedCard?.id {
                let key = ClubDates.key(Date())
                Task {
                    if let body = BojiSocialAPI189.encode(BojiPlanFollowBody190(startedOn: key)) {
                        _ = await BojiSocialAPI189.send(BojiPlanFollowResult190.self, account: account, path: "/plans/\(serverID)/follow", method: "POST", body: body)
                    }
                }
            }
            BojiHaptics.success()
            BojiToastCenter.shared.show("已将「\(displayTitle)」应用到训练日历")
            dismiss()
        } else {
            BojiToastCenter.shared.show(failReason ?? "计划未能写入日历", kind: .warning)
        }
    }
}

/// 统一「扫一扫 / 相册识码 / 粘贴口令」修饰器：自动区分训练计划码与训练包码并弹出对应导入预览。
struct BojiUniversalScanModifier197: ViewModifier {
    @Binding var isPresented: Bool
    @State private var foundPlan: BojiPlanLink197?
    @State private var foundPack: BojiPackLink189?

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $isPresented) {
                BojiPackScanSheet189 { raw in
                    isPresented = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                        if let pLink = BojiPlanShareCodec197.parse(raw) {
                            foundPlan = pLink
                        } else if let pkLink = BojiPackLink189.find(in: raw) {
                            foundPack = pkLink
                        } else {
                            BojiHaptics.warning()
                            BojiToastCenter.shared.show("未识别到有效的薄肌计划码或口令", kind: .warning)
                        }
                    }
                }
            }
            .sheet(item: $foundPlan) { link in BojiPlanImportSheet197(link: link) }
            .sheet(item: $foundPack) { link in BojiPackLinkSheet189(link: link) }
    }
}

extension View {
    func bojiUniversalScanSheet(isPresented: Binding<Bool>) -> some View {
        modifier(BojiUniversalScanModifier197(isPresented: isPresented))
    }
}

/// 评论半屏底部输入条（独立持有 @FocusState，避免跨 .sheet 共用父视图焦点导致状态警告或键盘收不回）。
private struct BojiPlanCommentComposerBar190: View {
    @Binding var draft: String
    let error: String?
    let sending: Bool
    let onSend: () -> Void
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let error {
                Text(error)
                    .font(.system(size: 13))
                    .foregroundStyle(BojiSemantic.danger)
            }
            HStack(alignment: .bottom, spacing: 10) {
                TextField("聊聊这份计划的体感或问题…", text: $draft, axis: .vertical)
                    .focused($isFocused)
                    .lineLimit(1...4)
                    .font(.system(size: 17))
                    .foregroundStyle(BojiColor.textPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(BojiColor.brandMist, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .disabled(sending)

                Button {
                    isFocused = false
                    onSend()
                } label: {
                    Group {
                        if sending {
                            ProgressView().controlSize(.small).tint(BojiColor.invertedInk)
                        } else {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(BojiColor.invertedInk)
                        }
                    }
                    .frame(width: 36, height: 36)
                    .background(
                        draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || sending
                            ? BojiColor.textTertiary.opacity(0.35)
                            : BojiColor.inkPrimary,
                        in: Circle()
                    )
                }
                .buttonStyle(.plain)
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || sending)
                .accessibilityLabel("发送评论")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }
}

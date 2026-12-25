import SwiftUI
import UIKit

// MARK: - BUILD189 #4 ①②：勋章册（永久）+ 周目标（核心玩法）
//
// 规则全部按本机记录计算（训练、饮食都在 store.state.days 里），服务端只同步结果，
// 并回传只有服务端知道的计数（训练包被别人练完的次数、雨天户外跑复核）。
// 本地持久化沿用「key.\(owner)」按账号区分的 UserDefaults 写法。

// MARK: 周目标

struct BojiWeekStatus189: Identifiable, Equatable {
    let weekStart: Date
    /// 这一周周一的 yyyy-MM-dd。
    let key: String
    let trainedDays: Int
    let target: Int
    let leave: Bool
    var id: String { key }
    var achieved: Bool { trainedDays >= target }
    /// 达成或用了请假条：连续周数不断。
    var kept: Bool { achieved || leave }
    var label: String { ClubDates.label(weekStart, format: "M.d") }
}

struct BojiWeeklyGoalSnapshot189: Equatable {
    let target: Int
    let current: BojiWeekStatus189
    /// 从旧到新，含本周。
    let weeks: [BojiWeekStatus189]
    let currentStreak: Int
    let longestStreak: Int
    let leavesLeftThisMonth: Int
}

enum BojiWeeklyGoal189 {
    static func targetKey(_ owner: Int) -> String { "boji.weekly-goal189.target.\(owner)" }
    static func leavesKey(_ owner: Int) -> String { "boji.weekly-goal189.leaves.\(owner)" }
    static let leavesPerMonth = 1

    /// 默认按计划的训练天数；没设过训练日就用「每周几练」。
    static func defaultTarget(_ profile: MemberProfile) -> Int {
        let planned = profile.trainingDays?.count ?? 0
        return min(7, max(1, planned > 0 ? planned : profile.daysPerWeek))
    }

    static func target(owner: Int?, profile: MemberProfile) -> Int {
        guard let owner else { return defaultTarget(profile) }
        let saved = UserDefaults.standard.integer(forKey: targetKey(owner))
        return (1...7).contains(saved) ? saved : defaultTarget(profile)
    }

    static func setTarget(_ value: Int, owner: Int) {
        UserDefaults.standard.set(min(7, max(1, value)), forKey: targetKey(owner))
    }

    static func leaves(owner: Int?) -> Set<String> {
        guard let owner else { return [] }
        return Set(UserDefaults.standard.stringArray(forKey: leavesKey(owner)) ?? [])
    }

    static func weekStart(_ date: Date) -> Date {
        let calendar = ClubDates.calendar
        return calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
    }

    /// 请假条按「那一周周一所在的月份」计数，每月 1 张。
    static func leavesUsed(inMonthOf date: Date, leaves: Set<String>) -> Int {
        let month = String(ClubDates.key(date).prefix(7))
        return leaves.filter { $0.hasPrefix(month) }.count
    }

    static func canTakeLeave(for week: BojiWeekStatus189, owner: Int?) -> Bool {
        guard owner != nil, !week.achieved, !week.leave else { return false }
        return leavesUsed(inMonthOf: week.weekStart, leaves: leaves(owner: owner)) < leavesPerMonth
    }

    static func takeLeave(for week: BojiWeekStatus189, owner: Int) {
        var set = Self.leaves(owner: owner)
        set.insert(week.key)
        UserDefaults.standard.set(Array(set).sorted(), forKey: leavesKey(owner))
    }

    static func cancelLeave(for week: BojiWeekStatus189, owner: Int) {
        var set = Self.leaves(owner: owner)
        set.remove(week.key)
        UserDefaults.standard.set(Array(set).sorted(), forKey: leavesKey(owner))
    }

    /// 一周里练了几天（同一天练两场只算一次，周目标按「次」= 训练日）。
    static func snapshot(trainedDayKeys: Set<String>, owner: Int?, profile: MemberProfile, extraLeaves: Set<String> = [], now: Date = Date(), weeksBack: Int = 110) -> BojiWeeklyGoalSnapshot189 {
        let calendar = ClubDates.calendar
        let target = Self.target(owner: owner, profile: profile)
        // BUILD190：本机旧请假条（每月 1 张，只读）+ 成长季服务端记的请假周（每季 N 张）。
        let leaves = Self.leaves(owner: owner).union(extraLeaves)
        let thisWeek = weekStart(now)
        var counts: [String: Int] = [:]
        for key in trainedDayKeys {
            guard let day = ClubDates.date(fromKey: key), day <= now else { continue }
            counts[ClubDates.key(weekStart(day)), default: 0] += 1
        }
        var weeks: [BojiWeekStatus189] = []
        for offset in stride(from: weeksBack - 1, through: 0, by: -1) {
            guard let start = calendar.date(byAdding: .weekOfYear, value: -offset, to: thisWeek) else { continue }
            let key = ClubDates.key(start)
            weeks.append(BojiWeekStatus189(weekStart: start, key: key, trainedDays: min(7, counts[key] ?? 0), target: target, leave: leaves.contains(key)))
        }
        let current = weeks.last ?? BojiWeekStatus189(weekStart: thisWeek, key: ClubDates.key(thisWeek), trainedDays: 0, target: target, leave: false)
        // 本周还没结束：没达成也不算断，从上周往前数。
        var streak = 0
        var index = weeks.count - 1
        if index >= 0, !weeks[index].kept { index -= 1 }
        while index >= 0, weeks[index].kept { streak += 1; index -= 1 }
        var longest = 0
        var run = 0
        for week in weeks {
            if week.kept { run += 1; longest = max(longest, run) } else { run = 0 }
        }
        let left = max(0, leavesPerMonth - leavesUsed(inMonthOf: now, leaves: leaves))
        return BojiWeeklyGoalSnapshot189(target: target, current: current, weeks: weeks, currentStreak: streak, longestStreak: max(longest, streak), leavesLeftThisMonth: left)
    }
}

// MARK: 勋章

enum BojiBadgeCategory189: String, CaseIterable, Identifiable {
    case streak, milestone, strength, diet, explore, creator, hidden
    var id: String { rawValue }
    var title: String {
        switch self {
        case .streak: return "坚持"
        case .milestone: return "里程碑"
        case .strength: return "力量"
        case .diet: return "饮食"
        case .explore: return "探索"
        case .creator: return "创作"
        case .hidden: return "隐藏彩蛋"
        }
    }
    var tint: Color {
        switch self {
        case .streak: return BojiColor.warningAmber
        case .milestone: return BojiColor.actionBlue
        case .strength: return BojiColor.actionRed
        case .diet: return BojiColor.emerald
        case .explore: return BojiColor.aiVioletDeep
        case .creator: return BojiColor.aiEmber
        case .hidden: return BojiColor.aiMagenta
        }
    }
}

struct BojiBadge189: Identifiable, Equatable {
    let id: String
    let category: BojiBadgeCategory189
    let title: String
    let detail: String
    let symbol: String
    let glyph: BojiMuscleGlyph?
    let progress: Double
    let progressText: String
    let unlocked: Bool
    let hidden: Bool

    static func make(_ id: String, _ category: BojiBadgeCategory189, _ title: String, _ detail: String,
                     symbol: String, glyph: BojiMuscleGlyph? = nil, value: Double, goal: Double, unit: String, hidden: Bool = false) -> BojiBadge189 {
        let progress = goal > 0 ? min(1, max(0, value / goal)) : 0
        let clamped = min(value, goal)
        let shown = clamped == clamped.rounded() ? "\(Int(clamped))" : String(format: "%.1f", clamped)
        let goalText = goal == goal.rounded() ? "\(Int(goal))" : String(format: "%.1f", goal)
        return BojiBadge189(id: id, category: category, title: title, detail: detail, symbol: symbol, glyph: glyph,
                            progress: progress, progressText: "\(shown) / \(goalText) \(unit)", unlocked: goal > 0 && value >= goal, hidden: hidden)
    }
}

struct BojiBadgeStats189 {
    var trainedDays = 0
    /// 累计训练量（kg）。
    var tonnage: Double = 0
    var benchRatio: Double = 0
    var prsLastYear = 0
    var proteinDays = 0
    var journalPages = 0
    var distinctPlans = 0
    var longestOutdoorRunKM: Double = 0
    var earlyBird = false
    var newYearEve = false
    var longestStreak = 0
    /// 服务端回传的计数：pack_completions（你的训练包被别人练完的次数）、rain_run（雨天户外跑复核次数）。
    var remote: [String: Int] = [:]
}

enum BojiBadgeRules189 {
    /// 扫一遍全部记录。只认保存过的训练（confirmedTraining），和记录页、周报同一口径。
    static func stats(state: SavedState, weight: Double, now: Date = Date()) -> BojiBadgeStats189 {
        var stats = BojiBadgeStats189()
        let fallbackTarget = state.nutritionTarget ?? NutritionTarget.estimate(state.profile)
        let calendar = ClubDates.calendar
        let chinese = Calendar(identifier: .chinese)
        let yearAgo = ClubDates.key(calendar.date(byAdding: .day, value: -365, to: now) ?? now)
        var plans = Set<String>()
        var best: [String: Double] = [:]
        for key in state.days.keys.sorted() {
            guard let log = state.days[key] else { continue }
            if !log.meals.isEmpty { stats.journalPages += 1 }
            let target = log.nutritionTarget ?? fallbackTarget
            if !log.knownMeals.isEmpty, target.proteinMin > 0, log.protein >= target.proteinMin { stats.proteinDays += 1 }
            let confirmed = log.confirmedTraining
            guard confirmed.hasTraining else { continue }
            stats.tonnage += confirmed.volume
            for exercise in confirmed.exercises {
                if let plan = exercise.planID, !plan.isEmpty { plans.insert(plan) }
                let done = exercise.sets.filter(\.validCompletion)
                guard !done.isEmpty else { continue }
                if exercise.isRunningExercise {
                    // 有 GPS 轨迹的才算户外跑。
                    let km = done.filter { $0.runTrackID != nil }.reduce(0.0) { $0 + ($1.distanceKM ?? 0) }
                    stats.longestOutdoorRunKM = max(stats.longestOutdoorRunKM, km)
                }
                guard !exercise.isCardioExercise else { continue }
                let top = done.filter { $0.setKind != .warmup }.map(\.weight).max() ?? 0
                guard top > 0 else { continue }
                let name = exercise.displayName
                if name.contains("卧推"), weight > 0 { stats.benchRatio = max(stats.benchRatio, top / weight) }
                if let previous = best[name] {
                    if top > previous {
                        if key >= yearAgo { stats.prsLastYear += 1 }
                        best[name] = top
                    }
                } else {
                    best[name] = top
                }
            }
            let sessionEnds = (log.workoutSessions ?? []).filter { $0.savedAt != nil && $0.cancelledAt == nil }.compactMap(\.endedAt)
            let ends = sessionEnds + [log.workoutEndedAt].compactMap { $0 }
            if ends.contains(where: { calendar.component(.hour, from: $0) < 6 }) { stats.earlyBird = true }
            if let day = ClubDates.date(fromKey: key), let next = calendar.date(byAdding: .day, value: 1, to: day) {
                let parts = chinese.dateComponents([.month, .day], from: next)
                if parts.month == 1, parts.day == 1 { stats.newYearEve = true }
            }
        }
        stats.distinctPlans = plans.count
        return stats
    }

    static func badges(_ s: BojiBadgeStats189) -> [BojiBadge189] {
        var out: [BojiBadge189] = []
        for weeks in [4, 12, 26, 52] {
            out.append(.make("streak-\(weeks)w", .streak, "连续 \(weeks) 周", "连续 \(weeks) 周达成周目标，请假条不算断。",
                             symbol: "calendar.badge.checkmark", value: Double(s.longestStreak), goal: Double(weeks), unit: "周"))
        }
        for count in [10, 50, 100, 365] {
            out.append(.make("workouts-\(count)", .milestone, "第 \(count) 次训练", "累计完成 \(count) 天训练。",
                             symbol: "figure.strengthtraining.traditional", value: Double(s.trainedDays), goal: Double(count), unit: "次"))
        }
        for tons in [10, 100, 1000] {
            out.append(.make("tonnage-\(tons)t", .milestone, "举起 \(tons) 吨", "所有正式组的重量 × 次数加起来达到 \(tons) 吨。",
                             symbol: "scalemass.fill", glyph: .fullBody, value: s.tonnage / 1000, goal: Double(tons), unit: "吨"))
        }
        out.append(.make("bench-1x", .strength, "卧推一倍体重", "卧推任意一组的重量达到你的体重。",
                         symbol: "dumbbell.fill", glyph: .chest, value: s.benchRatio, goal: 1, unit: "倍体重"))
        out.append(.make("pr-20-year", .strength, "一年破 20 个纪录", "最近 365 天里，动作最大重量被你刷新 20 次。",
                         symbol: "trophy.fill", value: Double(s.prsLastYear), goal: 20, unit: "个"))
        out.append(.make("protein-30", .diet, "蛋白达标 30 天", "有 30 天的蛋白质吃够了当天目标的下限。",
                         symbol: "fork.knife", value: Double(s.proteinDays), goal: 30, unit: "天"))
        out.append(.make("journal-100", .diet, "手账收满 100 页", "有 100 天记过饮食（一天一页）。",
                         symbol: "book.closed.fill", value: Double(s.journalPages), goal: 100, unit: "页"))
        out.append(.make("packs-5", .explore, "练完 5 个训练包", "练过 5 个不同的训练包或计划。",
                         symbol: "square.stack.3d.up.fill", value: Double(s.distinctPlans), goal: 5, unit: "个"))
        out.append(.make("outdoor-5k", .explore, "户外跑 5 公里", "一次户外跑（有轨迹）跑满 5 公里。",
                         symbol: "figure.run", glyph: .cardio, value: s.longestOutdoorRunKM, goal: 5, unit: "公里"))
        for people in [10, 100] {
            out.append(.make("creator-\(people)", .creator, "被 \(people) 人练完", "你分享的训练包被 \(people) 个人练完（由服务端统计）。",
                             symbol: "person.3.fill", value: Double(s.remote["pack_completions"] ?? 0), goal: Double(people), unit: "人"))
        }
        out.append(.make("early-bird", .hidden, "早起的人", "早上 6 点前练完一场。",
                         symbol: "sunrise.fill", value: s.earlyBird ? 1 : 0, goal: 1, unit: "场", hidden: true))
        out.append(.make("new-year-eve", .hidden, "除夕也练了", "除夕当天完成一场训练。",
                         symbol: "fireworks", value: s.newYearEve ? 1 : 0, goal: 1, unit: "场", hidden: true))
        out.append(.make("rain-run", .hidden, "雨中跑者", "下雨天完成一次户外跑（天气由服务端复核）。",
                         symbol: "cloud.rain.fill", value: Double(min(1, s.remote["rain_run"] ?? 0)), goal: 1, unit: "次", hidden: true))
        return out
    }
}

/// 解锁台账：记录每枚勋章哪天解锁，用来判断「新解锁」和给手账自动贴勋章。
enum BojiBadgeLedger189 {
    static func unlockedKey(_ owner: Int) -> String { "boji.badges189.unlocked.\(owner)" }
    static func remoteKey(_ owner: Int) -> String { "boji.badges189.remote.\(owner)" }

    static func unlockedOn(owner: Int) -> [String: String] {
        (UserDefaults.standard.dictionary(forKey: unlockedKey(owner)) as? [String: String]) ?? [:]
    }

    /// 返回这次新解锁的勋章。第一次建账（升级后首次打开）静默记账，不一次撒十几次彩纸。
    static func record(_ badges: [BojiBadge189], owner: Int, today: String) -> [BojiBadge189] {
        let defaults = UserDefaults.standard
        let firstRun = defaults.object(forKey: unlockedKey(owner)) == nil
        var map = unlockedOn(owner: owner)
        var fresh: [BojiBadge189] = []
        for badge in badges where badge.unlocked && map[badge.id] == nil {
            map[badge.id] = today
            fresh.append(badge)
        }
        guard firstRun || !fresh.isEmpty else { return [] }
        defaults.set(map, forKey: unlockedKey(owner))
        return firstRun ? [] : fresh
    }

    /// 给饮食手账（BojiDietJournal189）用：某天解锁的勋章 ID，自动贴进当天那一页。
    static func badgeIDs(unlockedOn dayKey: String, owner: Int) -> [String] {
        unlockedOn(owner: owner).filter { $0.value == dayKey }.map(\.key).sorted()
    }

    static func remoteCounts(owner: Int?) -> [String: Int] {
        guard let owner else { return [:] }
        return (UserDefaults.standard.dictionary(forKey: remoteKey(owner)) as? [String: Int]) ?? [:]
    }

    static func saveRemoteCounts(_ counts: [String: Int], owner: Int) {
        UserDefaults.standard.set(counts, forKey: remoteKey(owner))
    }
}

// MARK: 同步（只上传结果）

struct BojiBadgeSyncBody189: Encodable {
    struct Badge: Encodable {
        let id: String
        let unlockedOn: String
        enum CodingKeys: String, CodingKey { case id; case unlockedOn = "unlocked_on" }
    }
    struct Week: Encodable {
        let week: String
        let trainedDays: Int
        let leave: Bool
        enum CodingKeys: String, CodingKey { case week, leave; case trainedDays = "trained_days" }
    }
    struct Weekly: Encodable {
        let target: Int
        let currentStreak: Int
        let longestStreak: Int
        let weeks: [Week]
        enum CodingKeys: String, CodingKey { case target, weeks; case currentStreak = "current_streak"; case longestStreak = "longest_streak" }
    }
    let badges: [Badge]
    let weeklyGoal: Weekly
    enum CodingKeys: String, CodingKey { case badges; case weeklyGoal = "weekly_goal" }
}

struct BojiBadgeSyncResponse189: Decodable {
    let remoteCounts: [String: Int]?
    enum CodingKeys: String, CodingKey { case remoteCounts = "remote_counts" }
}

@MainActor
final class BojiGrowthModel189: ObservableObject {
    static let shared = BojiGrowthModel189()
    @Published private(set) var weekly: BojiWeeklyGoalSnapshot189?
    @Published private(set) var badges: [BojiBadge189] = []
    @Published var celebrating: BojiBadge189?
    private var fingerprint = ""
    /// BUILD190：成长季服务端记的请假周，按「账号 → 赛季 id → 周一」存在本机，往季用过的请假条也继续算进连胜。
    private static func seasonLeavesKey(_ owner: Int) -> String { "boji.season-leaves190.\(owner)" }

    static func storedSeasonLeaves(owner: Int?) -> Set<String> {
        guard let owner, let map = UserDefaults.standard.dictionary(forKey: seasonLeavesKey(owner)) as? [String: [String]] else { return [] }
        return Set(map.values.flatMap { $0 })
    }

    /// 成长季接口每次返回后调用：把这一季的请假周写进本机，变了就重算连胜。
    func applySeason(seasonID: Int?, leaves: [String], store: AppStore, account: AccountService) {
        guard let owner = account.user?.id, let seasonID else { return }
        let key = Self.seasonLeavesKey(owner)
        var map = UserDefaults.standard.dictionary(forKey: key) as? [String: [String]] ?? [:]
        let next = leaves.sorted()
        guard map[String(seasonID)] != next else { return }
        map[String(seasonID)] = next
        UserDefaults.standard.set(map, forKey: key)
        refresh(store: store, account: account, force: true)
    }
    private var syncedFingerprint = ""
    private var syncing = false

    var unlockedCount: Int { badges.filter(\.unlocked).count }

    func refresh(store: AppStore, account: AccountService, force: Bool = false) {
        let owner = account.user?.id
        let profile = store.state.profile
        let target = BojiWeeklyGoal189.target(owner: owner, profile: profile)
        let leaves = BojiWeeklyGoal189.leaves(owner: owner).union(Self.storedSeasonLeaves(owner: owner)).sorted().joined(separator: ",")
        let remote = BojiBadgeLedger189.remoteCounts(owner: owner)
        let remoteStamp = remote.keys.sorted().map { "\($0)=\(remote[$0] ?? 0)" }.joined(separator: ",")
        let derived = store.derived
        let stamp = "\(owner ?? -1)|\(derived.version)|\(target)|\(leaves)|\(ClubDates.key(Date()))|\(remoteStamp)"
        guard force || stamp != fingerprint else { return }
        fingerprint = stamp
        let snapshot = BojiWeeklyGoal189.snapshot(trainedDayKeys: derived.trainedDayKeys, owner: owner, profile: profile, extraLeaves: Self.storedSeasonLeaves(owner: owner))
        let weight = store.effectiveWeightKilograms() ?? profile.weight
        var stats = BojiBadgeRules189.stats(state: store.state, weight: weight)
        stats.trainedDays = derived.trainedDayKeys.count
        stats.longestStreak = snapshot.longestStreak
        stats.remote = remote
        let list = BojiBadgeRules189.badges(stats)
        weekly = snapshot
        badges = list
        guard let owner else { return }
        let fresh = BojiBadgeLedger189.record(list, owner: owner, today: ClubDates.key(Date()))
        if let first = fresh.first {
            celebrating = first
            BojiPRCenter.shared.celebrateFinish(accent: first.category.tint)
        }
        sync(account: account, owner: owner, snapshot: snapshot)
    }

    private func sync(account: AccountService, owner: Int, snapshot: BojiWeeklyGoalSnapshot189) {
        let unlocked = BojiBadgeLedger189.unlockedOn(owner: owner)
        let stamp = "\(owner)|\(unlocked.count)|\(snapshot.currentStreak)|\(snapshot.current.trainedDays)|\(snapshot.target)|\(snapshot.current.leave)"
        guard stamp != syncedFingerprint, !syncing, !account.isPreviewAccount else { return }
        syncing = true
        let body = BojiBadgeSyncBody189(
            badges: unlocked.keys.sorted().map { BojiBadgeSyncBody189.Badge(id: $0, unlockedOn: unlocked[$0] ?? "") },
            weeklyGoal: .init(target: snapshot.target, currentStreak: snapshot.currentStreak, longestStreak: snapshot.longestStreak,
                              weeks: snapshot.weeks.suffix(12).map { BojiBadgeSyncBody189.Week(week: $0.key, trainedDays: $0.trainedDays, leave: $0.leave) })
        )
        Task { @MainActor in
            defer { self.syncing = false }
            let result = await BojiSocialAPI189.send(BojiBadgeSyncResponse189.self, account: account, path: "/me/badges/sync", method: "POST", body: BojiSocialAPI189.encode(body))
            switch result {
            case .ok(let value):
                self.syncedFingerprint = stamp
                if let counts = value.remoteCounts, counts != BojiBadgeLedger189.remoteCounts(owner: owner) {
                    BojiBadgeLedger189.saveRemoteCounts(counts, owner: owner)
                }
            case .unavailable:
                // 接口还没上线：这次会话里不再重复请求。
                self.syncedFingerprint = stamp
            case .failed:
                break
            }
        }
    }
}

// MARK: - 共用小组件

/// 「我的」页入口行：和其他行同一套尺寸（图标 18 / 列宽 24 / 标题 17 / 带副标题行高 64）。
struct BojiMeEntryLabel189<Leading: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder var leading: () -> Leading

    var body: some View {
        HStack(alignment: .center, spacing: ListMetrics.iconTitleSpacing) {
            leading()
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: ListMetrics.titleFontSize, weight: .regular))
                    .foregroundStyle(BojiColor.textPrimary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(BojiColor.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
        }
        .frame(minHeight: ListMetrics.rowHeightWithSubtitle)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct BojiMeEntryIcon189: View {
    let symbol: String
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: ListMetrics.iconSize, weight: .medium))
            .foregroundStyle(BojiColor.textPrimary)
            .frame(width: ListMetrics.iconColumnWidth, height: ListMetrics.iconColumnWidth)
            .accessibilityHidden(true)
    }
}

/// 二级页统一外壳：灰底 + 卡片纵向排列。
struct BojiGrowthPage189<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                content()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Color.appBackground.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 接口没上线 / 没有数据时的空状态。
struct BojiComingSoon189: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        BojiGlassCard {
            VStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 30, weight: .medium))
                    .foregroundStyle(BojiColor.textTertiary)
                Text(title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                Text(detail)
                    .font(.system(size: 13))
                    .foregroundStyle(BojiColor.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        }
    }
}

struct BojiSectionTitle189: View {
    let title: String
    var trailing: String? = nil
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(BojiColor.textPrimary)
            Spacer(minLength: 8)
            if let trailing {
                Text(trailing)
                    .font(.system(size: 13))
                    .foregroundStyle(BojiColor.textSecondary)
            }
        }
    }
}

// MARK: 周目标环

struct BojiWeekRing189: View {
    let done: Int
    let target: Int
    var size: CGFloat = 44
    var lineWidth: CGFloat = 5

    var body: some View {
        let progress = target > 0 ? min(1, Double(done) / Double(target)) : 0
        ZStack {
            Circle()
                .stroke(BojiColor.subtleSurface, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(done >= target ? BojiColor.emerald : BojiColor.textPrimary, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(done)/\(target)")
                .font(.system(size: size * 0.26, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(BojiColor.textPrimary)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
                .padding(.horizontal, lineWidth)
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("本周目标 \(done) / \(target) 次")
    }
}

// MARK: 勋章图形（珐琅徽章 + 邮票齿孔，图形用 BUILD189 #1 的肌肉几何或 SF Symbols）

struct BojiBadgeMedal189: View {
    let badge: BojiBadge189
    var size: CGFloat = 76

    private var foreground: Color { badge.unlocked ? .white : BojiColor.textTertiary }

    var body: some View {
        let tint = badge.category.tint
        ZStack {
            Circle()
                .stroke(style: StrokeStyle(lineWidth: size * 0.05, lineCap: .round, dash: [0.1, size * 0.085]))
                .foregroundStyle(badge.unlocked ? tint.opacity(0.55) : BojiColor.outline)
            Circle()
                .fill(badge.unlocked
                      ? AnyShapeStyle(LinearGradient(colors: [tint, tint.opacity(0.72)], startPoint: .topLeading, endPoint: .bottomTrailing))
                      : AnyShapeStyle(BojiColor.subtleSurface))
                .padding(size * 0.08)
            Circle()
                .strokeBorder(Color.white.opacity(badge.unlocked ? 0.55 : 0), lineWidth: max(1, size * 0.025))
                .padding(size * 0.14)
            icon
            if !badge.unlocked {
                Image(systemName: "lock.fill")
                    .font(.system(size: size * 0.13, weight: .bold))
                    .foregroundStyle(BojiColor.textTertiary)
                    .offset(x: size * 0.3, y: size * 0.3)
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(badge.hidden && !badge.unlocked ? "隐藏勋章" : badge.title + (badge.unlocked ? "，已解锁" : "，未解锁"))
    }

    @ViewBuilder private var icon: some View {
        if badge.hidden && !badge.unlocked {
            Image(systemName: "questionmark")
                .font(.system(size: size * 0.3, weight: .bold))
                .foregroundStyle(foreground)
        } else if let glyph = badge.glyph {
            BojiMuscleGlyphShape(glyph: glyph)
                .fill(foreground, style: FillStyle(eoFill: glyph.usesEvenOdd))
                .frame(width: size * 0.42, height: size * 0.42)
        } else {
            Image(systemName: badge.symbol)
                .font(.system(size: size * 0.3, weight: .semibold))
                .foregroundStyle(foreground)
        }
    }
}

// MARK: 「我的」页入口：本周目标

// BUILD190：「周目标」「勋章册」两个旧页面已合并进「成长季」（BojiGrowthClub190.swift），这里只保留数据和共用组件。

struct BojiBadgeDetailSheet189: View {
    let badge: BojiBadge189
    var isNew = false
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var account: AccountService
    @Environment(\.dismiss) private var dismiss
    @State private var poster: UIImage?

    private var unlockedDay: String? {
        guard let owner = account.user?.id else { return nil }
        return BojiBadgeLedger189.unlockedOn(owner: owner)[badge.id]
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    if isNew {
                        Text("解锁新勋章")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(badge.category.tint)
                    }
                    BojiBadgeMedal189(badge: badge, size: 150)
                        .padding(.top, 8)
                    Text(badge.hidden && !badge.unlocked ? "隐藏勋章" : badge.title)
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(BojiColor.textPrimary)
                    Text(badge.hidden && !badge.unlocked ? "完成某件特别的事就会解锁。" : badge.detail)
                        .font(.system(size: 15))
                        .foregroundStyle(BojiColor.textSecondary)
                        .multilineTextAlignment(.center)
                    if badge.unlocked {
                        if let day = unlockedDay, let date = ClubDates.date(fromKey: day) {
                            Text("\(ClubDates.label(date, format: "yyyy年M月d日")) 解锁")
                                .font(.system(size: 13))
                                .foregroundStyle(BojiColor.textTertiary)
                        }
                        if let poster {
                            ShareLink(item: Image(uiImage: poster), preview: SharePreview(badge.title, image: Image(uiImage: poster))) {
                                Label("分享成海报", systemImage: "square.and.arrow.up")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(BojiColor.invertedInk)
                                    .frame(maxWidth: .infinity, minHeight: 48)
                                    .background(BojiColor.textPrimary, in: Capsule())
                            }
                            .padding(.top, 8)
                        }
                    } else if !badge.hidden {
                        ProgressView(value: badge.progress)
                            .tint(badge.category.tint)
                        Text(badge.progressText)
                            .font(.system(size: 13))
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                }
                .padding(24)
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear { renderPoster() }
    }

    @MainActor
    private func renderPoster() {
        guard badge.unlocked, poster == nil else { return }
        let name = store.state.profile.nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        let renderer = ImageRenderer(content: BojiBadgePoster189(badge: badge, name: name.isEmpty ? "薄肌成员" : name, day: unlockedDay ?? ClubDates.key(Date())))
        renderer.scale = 3
        poster = renderer.uiImage
    }
}

/// 分享海报（固定浅色纸底，渲染成图片）。
struct BojiBadgePoster189: View {
    let badge: BojiBadge189
    let name: String
    let day: String

    var body: some View {
        VStack(spacing: 18) {
            Text("BOJI CLUB  勋章")
                .font(.system(size: 13, weight: .bold))
                .tracking(2)
                .foregroundStyle(Color.black.opacity(0.55))
            BojiBadgeMedal189(badge: badge, size: 180)
            Text(badge.title)
                .font(.system(size: 30, weight: .bold, design: .serif))
                .foregroundStyle(Color.black)
            Text(badge.detail)
                .font(.system(size: 14))
                .foregroundStyle(Color.black.opacity(0.6))
                .multilineTextAlignment(.center)
            Spacer(minLength: 0)
            HStack {
                Text(name)
                Spacer()
                Text(day)
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Color.black.opacity(0.55))
        }
        .padding(28)
        .frame(width: 360, height: 480)
        .background(Color(red: 0.98, green: 0.96, blue: 0.92))
        .environment(\.colorScheme, .light)
    }
}

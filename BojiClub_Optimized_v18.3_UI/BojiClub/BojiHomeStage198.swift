import SwiftUI
import UIKit

// MARK: - v18.11：首页舞台 5 个 + 常驻 / 画廊 / 智能切换
//
// v18.4 的「本周杠铃 / 摇摇杯 / 年轮」下线（全靠代码画器物，质感粗糙，一眼看不出是干什么的）。
// 换成一个「纪录柜」：一排 4 格老式健身房烤漆钢柜，每个主项动作一格，最好成绩锁在里面。
//   · 关着：名牌卡写动作名和最好成绩；7 天内破过纪录挂红色「NEW」牌、百叶缝透暖光；
//     6 周以上没破贴黄色便利贴「卡住 6 周」；没练过挂一把挂锁。柜子上方一行本月汇总。
//   · 点一格：柜门绕铰链转开（开柜音效 + 锁扣震动），里面挂着刻了成绩的奖牌；
//     旁边几格前面挂出一块小黑板：近 12 周最好成绩粉笔折线（破纪录那周画圈）、上次破纪录、「下次挑战」便利贴。
//   · 长按一格：换成别的动作。
// 柜门、柜内、奖牌、挂锁是渲染级图片素材（Assets：BojiLockerDoor / BojiLockerInterior / BojiLockerMedal / BojiLockerPadlock），
// 代码只负责叠数字、开门动画和光影。
// 舞台 rawValue：旧存档 board / barbell → 纪录柜、scale / shaker → 冰箱门、battery / rings → 恢复地图、radio → 黑胶（见 BojiStageStorage.legacy）。

enum BojiStagePins {
    static let key = "home.stage.pins.v1"
    static let smartKey = "home.stage.smart.v1"
    static let leftAtKey = "home.stage.leftAt.v1"
    private static let v1814MigratedKey = "home.stage.pins.migrated.v1814"
    static let defaultPins: [BojiStageMode] = [.vinyl, .recovery, .fridge, .canvas]

    static func decode(_ raw: String) -> [BojiStageMode] {
        var out: [BojiStageMode] = []
        for part in raw.split(separator: ",") {
            if let mode = BojiStageStorage.legacy(String(part)), !out.contains(mode) { out.append(mode) }
        }
        return out.count >= 1 ? out : defaultPins
    }

    static func encode(_ modes: [BojiStageMode]) -> String { modes.map(\.rawValue).joined(separator: ",") }

    /// 当前常驻（= 首页左右滑动的那几页，按顺序）。分页滚动时每帧都会读，按原始字符串缓存一份。
    private static var cachedRaw: String?
    private static var cachedModes: [BojiStageMode] = defaultPins
    static var current: [BojiStageMode] {
        let raw = UserDefaults.standard.string(forKey: key) ?? ""
        if raw != cachedRaw {
            cachedRaw = raw
            cachedModes = decode(raw)
        }
        return cachedModes
    }

    static func save(_ modes: [BojiStageMode]) {
        UserDefaults.standard.set(encode(modes.isEmpty ? defaultPins : modes), forKey: key)
    }

    /// 选中一个没钉住的舞台时自动钉住（加在末尾），保证当前舞台一定在分页里。
    static func ensurePinned(_ mode: BojiStageMode) {
        var pins = current
        guard !pins.contains(mode) else { return }
        pins.append(mode)
        save(pins)
    }

    /// 首次升级：把默认常驻对齐为「黑胶唱机 - 恢复地图 - 冰箱门 - 我的画面」，把纪录柜放到舞台画廊里面；
    /// 若是从 v18.11/v18.12 升级且仍保持旧默认顺序（未手动改过且当前未停在纪录柜），自动平滑切回新默认，不覆盖用户自定义排序。
    static func migrateIfNeeded(currentRaw: String) {
        let defaults = UserDefaults.standard
        if let existing = defaults.string(forKey: key) {
            if !defaults.bool(forKey: v1814MigratedKey) {
                defaults.set(true, forKey: v1814MigratedKey)
                let mode = BojiStageStorage.resolve(currentRaw)
                if existing == "vinyl,locker,recovery,fridge", mode != .locker {
                    save(defaultPins)
                }
            }
            return
        }
        defaults.set(true, forKey: v1814MigratedKey)
        var pins = defaultPins
        let mode = BojiStageStorage.resolve(currentRaw)
        if !pins.contains(mode) { pins.append(mode) }
        save(pins)
    }

    /// 智能切换：按情境挑一个（只在常驻里挑；没有合适的返回 nil）。
    static func smartPick(_ snap: BojiHomeStageSnapshot, now: Date = Date()) -> BojiStageMode? {
        let pins = current
        let hour = ClubDates.calendar.component(.hour, from: now)
        var wishes: [BojiStageMode] = []
        if snap.inWorkout { wishes.append(.vinyl) }
        // 24 小时内破了纪录：回来先看纪录柜。
        if snap.lockers.contains(where: { $0.lastPRDate.map { now.timeIntervalSince($0) < 86_400 } ?? false }) { wishes.append(.locker) }
        if (11...14).contains(hour) || (17...21).contains(hour), !snap.meals.isEmpty { wishes.append(.fridge) }
        if hour < 11 { wishes.append(.recovery) }
        return wishes.first { pins.contains($0) }
    }
}

// MARK: - 纪录柜：数据

/// 一个动作的纪录档案（全部来自已确认的训练记录）。
struct BojiLockerRecord: Identifiable, Equatable {
    enum Kind: Equatable {
        /// 负重：按估算 1RM 比。
        case load
        /// 自重：按单组最多次数比。
        case reps
        /// 计时（平板支撑等）：按单组最长时间比。
        case time
    }

    let id: String
    let name: String
    let kind: Kind
    /// 比较用的值：估算 1RM（kg）/ 次数 / 秒。
    let best: Double
    /// 最好那一组本身。
    let bestWeight: Double
    let bestReps: Int
    let bestSeconds: Int
    let bestDate: Date
    /// 最近一次破纪录（第一次练不算）的日期，以及破之前的纪录。
    let lastPRDate: Date?
    let previousBest: Double?
    /// 近 30 天破了几次纪录。
    let prCount30: Int
    /// 近 12 周每周最好值（最早在前，最后一格 = 本周；没练 = nil）。
    let weekly: [Double?]
    /// 哪几周破了纪录（和 weekly 同下标）。
    let prWeeks: [Bool]
    /// 近 90 天做了多少组（选默认放哪 4 个动作）。
    let recentSets: Int
    let lastTrained: Date

    static func formatKG(_ value: Double) -> String {
        let rounded = (value * 2).rounded() / 2
        return rounded.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(rounded))" : String(format: "%.1f", rounded)
    }

    /// 名牌卡上的大字。
    var headline: String {
        switch kind {
        case .load: return Self.formatKG(bestWeight)
        case .reps: return "\(bestReps)"
        case .time: return "\(bestSeconds)"
        }
    }

    var headlineUnit: String {
        switch kind {
        case .load: return "kg"
        case .reps: return "次"
        case .time: return "秒"
        }
    }

    /// 最好那一组的完整写法。
    var bestSetText: String {
        switch kind {
        case .load: return "\(Self.formatKG(bestWeight)) kg × \(bestReps)"
        case .reps: return "\(bestReps) 次"
        case .time: return "\(bestSeconds) 秒"
        }
    }

    /// 破纪录提升了多少。
    var gainText: String? {
        guard let previousBest, best > previousBest else { return nil }
        switch kind {
        case .load: return "+" + Self.formatKG(best - previousBest) + " kg"
        case .reps: return "+\(Int((best - previousBest).rounded())) 次"
        case .time: return "+\(Int((best - previousBest).rounded())) 秒"
        }
    }

    /// 下次挑战：重量 ≤ 5 次的加 2.5 kg，次数多的同重量多做 1 次；自重多 1 次；计时多 10 秒。
    var nextTarget: String {
        switch kind {
        case .load:
            if bestReps <= 5 { return "\(Self.formatKG(bestWeight + 2.5)) kg × \(max(1, bestReps))" }
            return "\(Self.formatKG(bestWeight)) kg × \(bestReps + 1)"
        case .reps: return "\(bestReps + 1) 次"
        case .time: return "\(bestSeconds + 10) 秒"
        }
    }

    func daysSincePR(_ now: Date = Date()) -> Int? {
        lastPRDate.map { max(0, ClubDates.calendar.dateComponents([.day], from: ClubDates.calendar.startOfDay(for: $0), to: ClubDates.calendar.startOfDay(for: now)).day ?? 0) }
    }

    /// 7 天内破过纪录。
    func isFresh(_ now: Date = Date()) -> Bool { (daysSincePR(now) ?? 99) <= 7 }

    /// 6 周以上没有破纪录（从最近一次破纪录算；从没破过就从第一次练的那天的最好成绩算）。
    func stalledWeeks(_ now: Date = Date()) -> Int? {
        let since = lastPRDate ?? bestDate
        let days = ClubDates.calendar.dateComponents([.day], from: since, to: now).day ?? 0
        let weeks = days / 7
        return weeks >= 6 ? weeks : nil
    }
}

@MainActor
enum BojiLockerRecords {
    /// 新用户 / 练过的动作不够 4 个时，空位按这几个放（挂锁）。
    nonisolated static let defaultNames = ["卧推", "深蹲", "硬拉", "推举"]
    nonisolated static let slotsKey = "home.stage.locker.slots.v1"

    private static var cacheKey: String?
    private static var cacheValue: [BojiLockerRecord] = []

    /// 按记录版本缓存（首页每次刷新都会读，原始计算要扫全部历史）。
    static func cached(store: AppStore, now: Date = Date()) -> [BojiLockerRecord] {
        let key = "\(store.editingAccountID ?? -1)|\(store.stateVersion)|\(ClubDates.key(now))"
        if key == cacheKey { return cacheValue }
        let value = compute(days: store.state.days, now: now)
        cacheKey = key
        cacheValue = value
        return value
    }

    nonisolated static func movementKey(_ exercise: Exercise) -> String {
        if let id = exercise.libraryID, !id.isEmpty { return "lib:" + id }
        if let id = exercise.customExerciseID { return "custom:" + id.uuidString }
        return "name:" + exercise.displayName
    }

    /// 算出所有练过的力量动作的纪录档案，按近 90 天组数从多到少排。
    nonisolated static func compute(days: [String: DayLog], now: Date = Date()) -> [BojiLockerRecord] {
        let calendar = ClubDates.calendar
        let today = calendar.startOfDay(for: now)
        let weekdayIndex = (calendar.component(.weekday, from: today) + 5) % 7
        let monday = calendar.date(byAdding: .day, value: -weekdayIndex, to: today) ?? today
        let firstWeek = calendar.date(byAdding: .day, value: -77, to: monday) ?? monday
        let since90 = calendar.date(byAdding: .day, value: -90, to: today) ?? today
        let since30 = calendar.date(byAdding: .day, value: -30, to: today) ?? today

        struct Point { let date: Date; let value: Double; let weight: Double; let reps: Int; let seconds: Int }
        struct Acc {
            var name = ""
            var load: [Point] = []
            var reps: [Point] = []
            var time: [Point] = []
            var recentSets = 0
            var lastTrained = Date.distantPast
        }
        var map: [String: Acc] = [:]

        for key in days.keys.sorted() {
            guard let date = ClubDates.date(fromKey: key), date <= now, let log = days[key] else { continue }
            for exercise in log.confirmedTraining.exercises where !exercise.isCardioExercise && exercise.loadMode != .assisted {
                let sets = exercise.sets.filter { set in
                    set.validCompletion && set.setKind != .warmup && set.distanceKM == nil && set.cardioMachine == nil && set.floors == nil
                }
                guard !sets.isEmpty else { continue }
                let id = movementKey(exercise)
                var acc = map[id] ?? Acc()
                acc.name = exercise.displayName
                if date >= since90 { acc.recentSets += sets.count }
                acc.lastTrained = max(acc.lastTrained, date)
                var bestLoad: Point?
                var bestReps: Point?
                var bestTime: Point?
                for set in sets {
                    if let seconds = set.durationSeconds, seconds > 0 {
                        if seconds > (bestTime?.seconds ?? 0) { bestTime = Point(date: date, value: Double(seconds), weight: 0, reps: 0, seconds: seconds) }
                    } else if set.effectiveWeight > 0, set.effectiveReps > 0 {
                        let value = BojiPersonalRecords.e1rm(weight: set.effectiveWeight, reps: set.effectiveReps)
                        if value > (bestLoad?.value ?? 0) { bestLoad = Point(date: date, value: value, weight: set.effectiveWeight, reps: set.effectiveReps, seconds: 0) }
                    } else if set.effectiveReps > 0 {
                        if set.effectiveReps > (bestReps?.reps ?? 0) { bestReps = Point(date: date, value: Double(set.effectiveReps), weight: 0, reps: set.effectiveReps, seconds: 0) }
                    }
                }
                if let bestLoad { acc.load.append(bestLoad) }
                if let bestReps { acc.reps.append(bestReps) }
                if let bestTime { acc.time.append(bestTime) }
                map[id] = acc
            }
        }

        var out: [BojiLockerRecord] = []
        for (id, acc) in map {
            let kind: BojiLockerRecord.Kind
            let points: [Point]
            if !acc.load.isEmpty { kind = .load; points = acc.load }
            else if !acc.time.isEmpty { kind = .time; points = acc.time }
            else if !acc.reps.isEmpty { kind = .reps; points = acc.reps }
            else { continue }

            var running: Point?
            var lastPR: (date: Date, previous: Double)?
            var prDates: [Date] = []
            for point in points {
                if let current = running {
                    // 负重差 0.5 kg 以上才算破纪录（和训练中的庆祝口径一致）。
                    let epsilon = kind == .load ? 0.5 : 0.001
                    if point.value > current.value + epsilon {
                        lastPR = (point.date, current.value)
                        prDates.append(point.date)
                        running = point
                    }
                } else {
                    running = point
                }
            }
            guard let best = running else { continue }

            var weekly: [Double?] = Array(repeating: nil, count: 12)
            var prWeeks = Array(repeating: false, count: 12)
            for point in points where point.date >= firstWeek {
                let index = min(11, max(0, (calendar.dateComponents([.day], from: firstWeek, to: point.date).day ?? 0) / 7))
                weekly[index] = max(weekly[index] ?? 0, point.value)
            }
            for date in prDates where date >= firstWeek {
                let index = min(11, max(0, (calendar.dateComponents([.day], from: firstWeek, to: date).day ?? 0) / 7))
                prWeeks[index] = true
            }

            out.append(BojiLockerRecord(
                id: id, name: acc.name, kind: kind, best: best.value,
                bestWeight: best.weight, bestReps: best.reps, bestSeconds: best.seconds, bestDate: best.date,
                lastPRDate: lastPR?.date, previousBest: lastPR?.previous,
                prCount30: prDates.filter { $0 >= since30 }.count,
                weekly: weekly, prWeeks: prWeeks,
                recentSets: acc.recentSets, lastTrained: acc.lastTrained
            ))
        }
        return out.sorted { $0.recentSets != $1.recentSets ? $0.recentSets > $1.recentSets : $0.lastTrained > $1.lastTrained }
    }

    /// 柜子里的一格：有纪录的动作，或者一个还没练过的空柜（挂锁）。
    enum Slot: Equatable, Identifiable {
        case record(BojiLockerRecord)
        case locked(String)
        var id: String {
            switch self {
            case .record(let r): return r.id
            case .locked(let name): return "locked:" + name
            }
        }
        var name: String {
            switch self {
            case .record(let r): return r.name
            case .locked(let name): return name
            }
        }
        var record: BojiLockerRecord? {
            if case .record(let r) = self { return r }
            return nil
        }
    }

    /// 4 格放什么：用户长按换过的格子优先；其余按近 90 天最常练的补；还不够就放挂锁空柜。
    nonisolated static func slots(raw: String, candidates: [BojiLockerRecord]) -> [Slot] {
        let chosen = raw.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        var used = Set<String>()
        var out: [Slot?] = Array(repeating: nil, count: 4)
        for index in 0..<4 where chosen.indices.contains(index) {
            let key = chosen[index]
            if let record = candidates.first(where: { $0.id == key }), !used.contains(record.id) {
                out[index] = .record(record)
                used.insert(record.id)
            }
        }
        var pool = candidates.filter { !used.contains($0.id) }.makeIterator()
        for index in 0..<4 where out[index] == nil {
            if let next = pool.next() {
                out[index] = .record(next)
                used.insert(next.id)
            }
        }
        let names = Set(out.compactMap { $0?.name })
        var defaults = defaultNames.filter { !names.contains($0) }.makeIterator()
        return out.map { $0 ?? .locked(defaults.next() ?? "新动作") }
    }
}

// MARK: - 纪录柜：舞台

struct BojiLockerStage: View {
    let snapshot: BojiHomeStageSnapshot
    let palette: BojiThemePalette
    let size: CGSize
    let active: Bool
    let onOpenTraining: () -> Void
    let onOpenRecords: () -> Void

    @AppStorage(BojiLockerRecords.slotsKey) private var slotsRaw = ""
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var opened: Int?
    @State private var replacing: Int?
    @State private var glow = false
    @State private var rattle = 0
    @State private var lockRattle = 0

    private var slots: [BojiLockerRecords.Slot] { BojiLockerRecords.slots(raw: slotsRaw, candidates: snapshot.lockers) }

    private var summary: String {
        let monthStart = ClubDates.calendar.dateInterval(of: .month, for: Date())?.start ?? Date()
        let monthPRs = snapshot.lockers.filter { ($0.lastPRDate ?? .distantPast) >= monthStart }.count
        guard let latest = snapshot.lockers.filter({ $0.lastPRDate != nil }).max(by: { ($0.lastPRDate ?? .distantPast) < ($1.lastPRDate ?? .distantPast) }),
              let days = latest.daysSincePR() else {
            return snapshot.lockers.isEmpty ? "练一次，就有第一格纪录" : "还没有破过纪录，下一次就是"
        }
        let when = days == 0 ? "今天" : (days == 1 ? "昨天" : "\(days) 天前")
        return "本月 \(monthPRs) 项新纪录   最近 \(latest.name) \(latest.bestSetText)  \(when)"
    }

    var body: some View {
        let compact = size.height < 230
        let summaryH: CGFloat = compact ? 20 : 26
        let bankW = min(size.width - 28, 440)
        let frame: CGFloat = 5
        let gap: CGFloat = 3
        let doorW = (bankW - frame * 2 - gap * 3) / 4
        let doorH = max(doorW * 1.9, min(size.height - summaryH - 22, doorW * 2.7))
        let list = slots
        VStack(spacing: compact ? 6 : 10) {
            Text(summary)
                .font(.system(size: compact ? 11 : 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(BojiColor.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(width: bankW, height: summaryH, alignment: .leading)

            ZStack(alignment: .topLeading) {
                // 柜体：深色钢框 + 顶盖高光 + 底座
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(LinearGradient(colors: [Color(red: 0.36, green: 0.40, blue: 0.36), Color(red: 0.22, green: 0.25, blue: 0.22)],
                                         startPoint: .top, endPoint: .bottom))
                    .overlay(alignment: .top) {
                        Rectangle().fill(Color.white.opacity(0.22)).frame(height: 1)
                    }
                    .shadow(color: .black.opacity(scheme == .dark ? 0.55 : 0.22), radius: 14, y: 10)

                HStack(spacing: gap) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { index, slot in
                        lockerCell(slot, index: index, w: doorW, h: doorH)
                            .zIndex(opened == index ? 2 : 0)
                    }
                }
                .padding(frame)

                if let opened, list.indices.contains(opened) {
                    chalkboard(list[opened], openedIndex: opened, doorW: doorW, doorH: doorH, gap: gap, frame: frame)
                        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
                        .zIndex(3)
                }
            }
            .frame(width: bankW, height: doorH + frame * 2)
            // 底座踢脚
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(Color(red: 0.16, green: 0.18, blue: 0.16))
                    .frame(width: bankW - 6, height: 5)
                    .offset(y: 5)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .contentShape(Rectangle())
        .onTapGesture { close() }
        .onAppear { appear() }
        .bojiOnChange(of: active) { _, isActive in
            if !isActive { opened = nil } else { appear() }
        }
        .confirmationDialog("这一格放哪个动作", isPresented: Binding(get: { replacing != nil }, set: { if !$0 { replacing = nil } }), titleVisibility: .visible) {
            replaceButtons
        }
    }

    // MARK: 一格

    @ViewBuilder
    private func lockerCell(_ slot: BojiLockerRecords.Slot, index: Int, w: CGFloat, h: CGFloat) -> some View {
        let isOpen = opened == index
        ZStack(alignment: .top) {
            interior(slot, w: w, h: h)
            door(slot, index: index, w: w, h: h)
                .rotation3DEffect(.degrees(isOpen ? -78 : 0), axis: (x: 0, y: 1, z: 0), anchor: .trailing, perspective: 0.55)
                .shadow(color: .black.opacity(isOpen ? 0.35 : 0), radius: 6, x: -3)
        }
        .frame(width: w, height: h)
        .clipped()
        .contentShape(Rectangle())
        .onTapGesture { toggle(index, slot: slot) }
        .onLongPressGesture(minimumDuration: 0.45) {
            BojiHaptics.latch()
            replacing = index
        }
        // 打开一格时其它几格压暗（小黑板挂在它们前面）
        .overlay(Color.black.opacity(opened != nil && !isOpen ? 0.38 : 0).allowsHitTesting(false))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(cellAccessibility(slot))
        .accessibilityHint("轻点打开，长按换动作")
        .accessibilityAddTraits(.isButton)
    }

    private func door(_ slot: BojiLockerRecords.Slot, index: Int, w: CGFloat, h: CGFloat) -> some View {
        let record = slot.record
        let fresh = record?.isFresh() ?? false
        return ZStack(alignment: .topLeading) {
            Image("BojiLockerDoor")
                .resizable()
                .scaledToFill()
                .frame(width: w, height: h, alignment: .top)
                .clipped()
                // 每格颜色略有出入，像不同批次补过漆
                .hueRotation(.degrees([0, -6, 4, -2][index % 4]))
                .brightness([0, 0.02, -0.02, 0.01][index % 4])

            // 百叶缝透光：7 天内破过纪录
            if fresh {
                ForEach([0.225, 0.425, 0.635, 0.84], id: \.self) { y in
                    Capsule()
                        .fill(Color(red: 1.0, green: 0.78, blue: 0.45))
                        .frame(width: w * 0.5, height: max(1.5, w * 0.022))
                        .blur(radius: 1.5)
                        .opacity(glow ? 0.95 : 0.55)
                        .position(x: w * 0.5, y: w * CGFloat(y) + w * 0.01)
                        .blendMode(.screen)
                }
            }

            // 黄铜号牌（盖住素材原来的号牌）
            Text(String(format: "%02d", index + 1))
                .font(.system(size: max(7, w * 0.075), weight: .heavy).monospacedDigit())
                .tracking(1)
                .foregroundStyle(BojiMaterial194.brassInk)
                .frame(width: w * 0.36, height: w * 0.1)
                .background(LinearGradient(colors: BojiMaterial194.brass, startPoint: .top, endPoint: .bottom), in: RoundedRectangle(cornerRadius: 1.5, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 1.5, style: .continuous).strokeBorder(Color.black.opacity(0.25), lineWidth: 0.5))
                .position(x: w * 0.5, y: w * 0.1)

            nameCard(slot, w: w)
                .position(x: w * 0.53, y: w * 1.14)

            statusMark(slot, w: w, h: h)

            if scheme == .dark {
                Rectangle().fill(Color.black.opacity(0.22)).allowsHitTesting(false)
            }
        }
        .frame(width: w, height: h)
        .modifier(BojiLockerRattle(shakes: CGFloat(record == nil ? lockRattle : (fresh ? rattle : 0))))
    }

    /// 插卡式名牌：钢边框 + 一张米白卡片。
    private func nameCard(_ slot: BojiLockerRecords.Slot, w: CGFloat) -> some View {
        let ink = Color(red: 0.18, green: 0.17, blue: 0.15)
        return VStack(spacing: w * 0.02) {
            Text(slot.name)
                .font(.system(size: max(9, w * 0.13), weight: .bold))
                .foregroundStyle(ink)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if let record = slot.record {
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text(record.headline)
                        .font(.system(size: max(12, w * 0.2), weight: .heavy, design: .rounded).monospacedDigit())
                    Text(record.headlineUnit)
                        .font(.system(size: max(7, w * 0.085), weight: .semibold))
                }
                .foregroundStyle(ink)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            } else {
                Text("—")
                    .font(.system(size: max(12, w * 0.2), weight: .heavy, design: .rounded))
                    .foregroundStyle(ink.opacity(0.35))
            }
        }
        .padding(.horizontal, w * 0.05)
        .padding(.vertical, w * 0.04)
        .frame(width: w * 0.7, height: w * 0.46)
        .background(Color(red: 0.96, green: 0.94, blue: 0.88), in: RoundedRectangle(cornerRadius: 1, style: .continuous))
        .padding(w * 0.025)
        .background(LinearGradient(colors: [Color(white: 0.86), Color(white: 0.6)], startPoint: .top, endPoint: .bottom),
                    in: RoundedRectangle(cornerRadius: 2, style: .continuous))
        .shadow(color: .black.opacity(0.25), radius: 1, y: 1)
    }

    @ViewBuilder
    private func statusMark(_ slot: BojiLockerRecords.Slot, w: CGFloat, h: CGFloat) -> some View {
        let latch = CGPoint(x: w * 0.18, y: w * 1.62)
        switch slot {
        case .locked:
            Image("BojiLockerPadlock")
                .resizable()
                .scaledToFit()
                .frame(width: w * 0.3)
                .shadow(color: .black.opacity(0.35), radius: 2, y: 2)
                .position(x: latch.x + w * 0.02, y: latch.y + w * 0.2)
            Text("练一次\n就能解锁")
                .font(BojiHand194.font(max(8, w * 0.1)))
                .multilineTextAlignment(.leading)
                .foregroundStyle(Color(red: 0.25, green: 0.23, blue: 0.2))
                .padding(w * 0.04)
                .background(Color(red: 0.95, green: 0.92, blue: 0.84), in: RoundedRectangle(cornerRadius: 1.5))
                .rotationEffect(.degrees(4))
                .shadow(color: .black.opacity(0.2), radius: 1, y: 1)
                .position(x: w * 0.62, y: min(h - w * 0.32, w * 2.0))
        case .record(let record):
            if record.isFresh() {
                // 红色「NEW」挂牌，挂在门把手上
                VStack(spacing: 0) {
                    Rectangle().fill(Color(white: 0.85)).frame(width: 0.8, height: w * 0.14)
                    VStack(spacing: 0) {
                        Text("NEW")
                            .font(.system(size: max(8, w * 0.12), weight: .black))
                            .tracking(0.6)
                        if let gain = record.gainText {
                            Text(gain)
                                .font(.system(size: max(6.5, w * 0.075), weight: .bold).monospacedDigit())
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                    }
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, w * 0.06)
                    .padding(.vertical, w * 0.035)
                    .background(Color(red: 0.72, green: 0.22, blue: 0.19), in: RoundedRectangle(cornerRadius: 2, style: .continuous))
                }
                .rotationEffect(.degrees(-7), anchor: .top)
                .shadow(color: .black.opacity(0.3), radius: 1.5, y: 1.5)
                .position(x: latch.x + w * 0.12, y: latch.y + w * 0.33)
            } else if let weeks = record.stalledWeeks() {
                Text("卡住\n\(weeks) 周")
                    .font(BojiHand194.font(max(8, w * 0.11)))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Color(red: 0.3, green: 0.26, blue: 0.12))
                    .frame(width: w * 0.42, height: w * 0.38)
                    .background(Color(red: 0.97, green: 0.88, blue: 0.52), in: Rectangle())
                    .rotationEffect(.degrees(-5))
                    .shadow(color: .black.opacity(0.22), radius: 1.2, y: 1.2)
                    .position(x: w * 0.64, y: min(h - w * 0.3, w * 2.0))
            }
        }
    }

    /// 柜内：素材 + 挂在横杆上的奖牌（刻着成绩）。
    private func interior(_ slot: BojiLockerRecords.Slot, w: CGFloat, h: CGFloat) -> some View {
        ZStack(alignment: .top) {
            Image("BojiLockerInterior")
                .resizable()
                .scaledToFill()
                .frame(width: w, height: h, alignment: .top)
                .clipped()
            if let record = slot.record {
                Button {
                    BojiHaptics.tick()
                    BojiSound194.play(.clinkSoft)
                    onOpenRecords()
                } label: {
                    ZStack {
                        Image("BojiLockerMedal")
                            .resizable()
                            .scaledToFit()
                            .frame(width: w * 0.56)
                        VStack(spacing: 0) {
                            Text(record.headline)
                                .font(.system(size: max(10, w * 0.15), weight: .heavy, design: .rounded).monospacedDigit())
                            Text(record.headlineUnit.uppercased())
                                .font(.system(size: max(6, w * 0.06), weight: .bold))
                                .tracking(1)
                        }
                        .foregroundStyle(Color(red: 0.33, green: 0.25, blue: 0.12).opacity(0.85))
                        .shadow(color: Color.white.opacity(0.35), radius: 0, y: 0.6)
                        // 奖牌素材 185×420，圆盘中心在高度 78% 处
                        .offset(y: w * 0.56 * (420.0 / 185.0) * 0.28)
                    }
                    .shadow(color: .black.opacity(0.35), radius: 3, y: 3)
                }
                .buttonStyle(.plain)
                .padding(.top, w * 0.68)
                .accessibilityLabel("\(record.name) 最好成绩 \(record.bestSetText)，查看训练记录")
            } else {
                Text("还空着")
                    .font(BojiHand194.font(max(9, w * 0.12)))
                    .foregroundStyle(Color.white.opacity(0.5))
                    .padding(.top, w * 1.2)
            }
        }
        .frame(width: w, height: h)
    }

    // MARK: 小黑板（打开一格时挂在其它几格前面）

    private func chalkboard(_ slot: BojiLockerRecords.Slot, openedIndex: Int, doorW: CGFloat, doorH: CGFloat, gap: CGFloat, frame: CGFloat) -> some View {
        let width = doorW * 3 + gap * 2 - 6
        let height = min(doorH - 10, max(doorW * 1.9, width * 0.72))
        let x = openedIndex == 0 ? frame + doorW + gap + 3 : frame + 3
        return BojiLockerChalkboard(slot: slot, width: width, height: height, onStart: onOpenTraining)
            .frame(width: width, height: height)
            .offset(x: x, y: frame + 6)
            .onTapGesture { close() }
    }

    // MARK: 交互

    private func toggle(_ index: Int, slot: BojiLockerRecords.Slot) {
        if opened == index { close(); return }
        if case .locked = slot {
            // 空柜：晃一下锁，提示去练
            BojiHaptics.warning()
            withAnimation(.linear(duration: 0.4)) { lockRattle += 1 }
            return
        }
        BojiHaptics.latch()
        BojiSound194.play(.locker)
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.48, dampingFraction: 0.78)) { opened = index }
    }

    private func close() {
        guard opened != nil else { return }
        BojiHaptics.tick()
        BojiSound194.play(.clinkSoft)
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.4, dampingFraction: 0.86)) { opened = nil }
    }

    private func appear() {
        guard active, !reduceMotion else { return }
        if !glow {
            withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true)) { glow = true }
        }
        // 刚破纪录的那格：柜门轻轻震两下
        if slots.contains(where: { $0.record?.isFresh() == true }) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                withAnimation(.linear(duration: 0.45)) { rattle += 1 }
                BojiHaptics.tick()
            }
        }
    }

    @ViewBuilder
    private var replaceButtons: some View {
        let current = Set(slots.compactMap { $0.record?.id })
        ForEach(snapshot.lockers.filter { !current.contains($0.id) }.prefix(10)) { record in
            Button(record.name + "  " + record.bestSetText) { assign(record.id) }
        }
        Button("恢复默认（最常练的 4 个）") {
            slotsRaw = ""
            replacing = nil
        }
        Button("取消", role: .cancel) { replacing = nil }
    }

    private func assign(_ key: String) {
        guard let index = replacing else { return }
        var keys = slots.map { $0.record?.id ?? "" }
        while keys.count < 4 { keys.append("") }
        keys[index] = key
        slotsRaw = keys.joined(separator: ",")
        replacing = nil
        BojiHaptics.success()
    }

    private func cellAccessibility(_ slot: BojiLockerRecords.Slot) -> String {
        switch slot {
        case .locked(let name): return "\(name)，还没有纪录"
        case .record(let r):
            var text = "\(r.name)，最好成绩 \(r.bestSetText)"
            if r.isFresh() { text += "，最近刚破纪录" }
            else if let weeks = r.stalledWeeks() { text += "，已经 \(weeks) 周没破纪录" }
            return text
        }
    }
}

/// 柜门左右轻震（破纪录 / 点空柜）。
private struct BojiLockerRattle: GeometryEffect {
    var shakes: CGFloat
    var animatableData: CGFloat {
        get { shakes }
        set { shakes = newValue }
    }
    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 2.2 * sin(shakes * .pi * 4), y: 0))
    }
}

/// 小黑板：近 12 周最好成绩粉笔折线 + 最好一组 + 上次破纪录 + 「下次挑战」便利贴。
struct BojiLockerChalkboard: View {
    let slot: BojiLockerRecords.Slot
    let width: CGFloat
    let height: CGFloat
    let onStart: () -> Void

    private let chalk = Color(red: 0.94, green: 0.94, blue: 0.9)

    var body: some View {
        let u = width / 24
        let record = slot.record
        ZStack(alignment: .topLeading) {
            // 木框 + 石板
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.55, green: 0.40, blue: 0.27), Color(red: 0.40, green: 0.28, blue: 0.18)],
                                     startPoint: .top, endPoint: .bottom))
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(RadialGradient(colors: [Color(red: 0.20, green: 0.25, blue: 0.23), Color(red: 0.13, green: 0.16, blue: 0.15)],
                                     center: .init(x: 0.4, y: 0.3), startRadius: 4, endRadius: width * 0.9))
                .overlay(BojiPaperGrainLayer().opacity(0.6).blendMode(.screen))
                .overlay(
                    // 没擦干净的粉笔灰
                    Ellipse().fill(chalk.opacity(0.05)).frame(width: width * 0.6, height: height * 0.3).blur(radius: 8)
                        .offset(x: width * 0.1, y: height * 0.15)
                )
                .padding(u * 0.55)

            VStack(alignment: .leading, spacing: u * 0.35) {
                Text((record?.name ?? slot.name) + "  最好成绩")
                    .font(BojiHand194.font(u * 1.05))
                    .foregroundStyle(chalk.opacity(0.75))
                if let record {
                    Text(record.bestSetText)
                        .font(.system(size: u * 2.1, weight: .heavy, design: .rounded).monospacedDigit())
                        .foregroundStyle(chalk)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    if record.kind == .load {
                        Text("估算 1RM  " + BojiLockerRecord.formatKG(record.best) + " kg")
                            .font(BojiHand194.font(u * 0.85))
                            .foregroundStyle(chalk.opacity(0.65))
                    }
                    BojiChalkSparkline(values: record.weekly, marks: record.prWeeks, chalk: chalk)
                        .frame(height: max(20, height * 0.26))
                        .padding(.top, u * 0.2)
                    HStack(spacing: u * 0.5) {
                        Text(prLine(record))
                            .font(BojiHand194.font(u * 0.82))
                            .foregroundStyle(chalk.opacity(0.75))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        Spacer(minLength: 0)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, u * 1.5)
            .padding(.top, u * 1.3)
            .padding(.bottom, u * 1.0)
            .frame(width: width, height: height, alignment: .topLeading)

            if let record {
                // 「下次挑战」便利贴
                Button {
                    BojiHaptics.tick()
                    onStart()
                } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("下次挑战")
                            .font(BojiHand194.font(u * 0.8))
                        Text(record.nextTarget)
                            .font(.system(size: u * 1.05, weight: .heavy, design: .rounded).monospacedDigit())
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .foregroundStyle(Color(red: 0.3, green: 0.25, blue: 0.1))
                    .padding(u * 0.55)
                    .frame(width: width * 0.4, alignment: .leading)
                    .background(Color(red: 0.98, green: 0.88, blue: 0.5))
                    .overlay(alignment: .top) {
                        // 一截半透明胶带
                        Rectangle().fill(Color.white.opacity(0.45)).frame(width: width * 0.14, height: u * 0.55).offset(y: -u * 0.3)
                    }
                    .rotationEffect(.degrees(3.5))
                    .shadow(color: .black.opacity(0.35), radius: 2, y: 2)
                }
                .buttonStyle(.plain)
                .position(x: width - width * 0.23, y: height - u * 1.9)
                .accessibilityLabel("下次挑战 \(record.nextTarget)，去训练")
            }
        }
        .shadow(color: .black.opacity(0.4), radius: 8, y: 5)
    }

    private func prLine(_ record: BojiLockerRecord) -> String {
        if let days = record.daysSincePR() {
            let when = days == 0 ? "今天" : (days == 1 ? "昨天" : "\(days) 天前")
            return "上次破纪录 " + when + (record.gainText.map { "  " + $0 } ?? "")
        }
        return "还没破过纪录"
    }
}

/// 粉笔折线：手抖一点的线 + 破纪录那周画个圈。
struct BojiChalkSparkline: View {
    let values: [Double?]
    let marks: [Bool]
    let chalk: Color

    var body: some View {
        Canvas { ctx, size in
            let present = values.compactMap { $0 }
            guard let lo = present.min(), let hi = present.max() else {
                ctx.draw(Text("近 12 周还没练").font(BojiHand194.font(11)).foregroundColor(chalk.opacity(0.5)),
                         at: CGPoint(x: size.width / 2, y: size.height / 2))
                return
            }
            let span = max(1, hi - lo)
            let step = size.width / CGFloat(max(1, values.count - 1))
            var points: [(Int, CGPoint)] = []
            for (i, v) in values.enumerated() {
                guard let v else { continue }
                let y = size.height * 0.85 - CGFloat((v - lo) / span) * size.height * 0.7
                points.append((i, CGPoint(x: CGFloat(i) * step, y: y)))
            }
            // 底线
            var base = Path()
            base.move(to: CGPoint(x: 0, y: size.height - 1))
            base.addLine(to: CGPoint(x: size.width, y: size.height - 1))
            ctx.stroke(base, with: .color(chalk.opacity(0.25)), style: StrokeStyle(lineWidth: 0.8, dash: [2, 3]))
            // 两遍略错开的线，像粉笔
            for (offset, alpha) in [(CGFloat(0), 0.85), (CGFloat(0.8), 0.35)] {
                var path = Path()
                for (k, item) in points.enumerated() {
                    let p = CGPoint(x: item.1.x + offset, y: item.1.y + (k % 2 == 0 ? offset : -offset))
                    if k == 0 { path.move(to: p) } else { path.addLine(to: p) }
                }
                ctx.stroke(path, with: .color(chalk.opacity(alpha)), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
            }
            for (i, p) in points {
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - 1.6, y: p.y - 1.6, width: 3.2, height: 3.2)), with: .color(chalk))
                if marks.indices.contains(i), marks[i] {
                    let r: CGFloat = 6
                    ctx.stroke(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r * 0.85, width: r * 2, height: r * 1.7)),
                               with: .color(Color(red: 1.0, green: 0.82, blue: 0.5).opacity(0.9)), lineWidth: 1.2)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - 缩略图（舞台画廊 / 设置页）

enum BojiStageThumbArt {
    @ViewBuilder
    static func view(_ mode: BojiStageMode, w: CGFloat, h: CGFloat) -> some View {
        switch mode {
        case .locker:
            HStack(spacing: 1.5) {
                ForEach(0..<4, id: \.self) { i in
                    Image("BojiLockerDoor")
                        .resizable()
                        .scaledToFill()
                        .frame(width: w * 0.19, height: w * 0.52, alignment: .top)
                        .clipped()
                        .hueRotation(.degrees([0, -6, 4, -2][i]))
                }
            }
            .padding(2)
            .background(Color(red: 0.24, green: 0.27, blue: 0.24), in: RoundedRectangle(cornerRadius: 2))
            .position(x: w / 2, y: h * 0.44)
        default:
            EmptyView()
        }
    }
}

// MARK: - 舞台画廊

struct BojiStageGallerySheet: View {
    let palette: BojiThemePalette
    let onSelect: (BojiStageMode) -> Void
    @AppStorage(BojiStageStorage.key) private var stageRaw = ""
    @AppStorage(BojiStagePins.key) private var pinsRaw = ""
    @AppStorage(BojiStagePins.smartKey) private var smart = false
    @Environment(\.dismiss) private var dismiss
    @State private var focused: BojiStageMode?
    @State private var editing = false

    private var current: BojiStageMode { BojiStageStorage.resolve(stageRaw) }
    private var pins: [BojiStageMode] { BojiStagePins.decode(pinsRaw) }
    private var others: [BojiStageMode] { BojiStageMode.allCases.filter { !pins.contains($0) } }

    var body: some View {
        NavigationStack {
            Group {
                if editing { editList } else { gallery }
            }
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle(editing ? "编辑常驻舞台" : "舞台画廊")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(editing ? "完成" : "关闭") {
                        if editing { withAnimation(.snappy) { editing = false } } else { dismiss() }
                    }
                }
                if !editing {
                    ToolbarItem(placement: .primaryAction) {
                        Button("编辑") { withAnimation(.snappy) { editing = true } }
                    }
                }
            }
        }
    }

    private var gallery: some View {
        VStack(spacing: 18) {
            Group {
                if #available(iOS 17.0, *) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 16) {
                            ForEach(BojiStageMode.allCases) { mode in
                                galleryCard(mode)
                                    .id(mode)
                                    .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                                        content.scaleEffect(1 - abs(phase.value) * 0.1).opacity(1 - abs(phase.value) * 0.35)
                                    }
                            }
                        }
                        .scrollTargetLayout()
                        .padding(.horizontal, 60)
                    }
                    .scrollTargetBehavior(.viewAligned)
                    .scrollPosition(id: $focused)
                    .onAppear { focused = current }
                } else {
                    BojiCardStrip16(selected: $focused, spacing: 16, inset: 60, initialID: current) {
                        ForEach(BojiStageMode.allCases) { mode in
                            galleryCard(mode).bojiCardID(mode)
                        }
                    }.onAppear { focused = current }
                }
            }

            let mode = focused ?? current
            VStack(spacing: 4) {
                Text(mode.title).font(.system(size: 22, weight: .bold)).foregroundStyle(BojiColor.textPrimary)
                Text(mode.subtitle).font(.system(size: 15)).foregroundStyle(BojiColor.textSecondary)
            }
            .animation(.snappy, value: focused)

            Button {
                BojiHaptics.success()
                BojiStagePins.ensurePinned(mode)
                pinsRaw = UserDefaults.standard.string(forKey: BojiStagePins.key) ?? pinsRaw
                onSelect(mode)
                dismiss()
            } label: {
                Text(mode == current ? "正在使用" : (pins.contains(mode) ? "切换到这个舞台" : "钉住并切换"))
            }
            .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .large, fillsWidth: true))
            .disabled(mode == current)
            .padding(.horizontal, 24)

            Toggle(isOn: $smart) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("智能切换").font(.system(size: 15, weight: .semibold))
                    Text("打开 App 或离开 30 分钟后回来时，按时段和今天的数据挑一个常驻舞台")
                        .font(.system(size: 13)).foregroundStyle(BojiColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .tint(BojiColor.emerald)
            .padding(16)
            .bojiDS3Card()
            .padding(.horizontal, 20)
            Spacer(minLength: 0)
        }
        .padding(.top, 12)
    }

    private func galleryCard(_ mode: BojiStageMode) -> some View {
        let on = mode == current
        return Button {
            withAnimation(.snappy) { focused = mode }
        } label: {
            BojiStageThumbnail(mode: mode, palette: palette)
                .frame(width: 180, height: 320)
                .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous)
                    .strokeBorder(on ? BojiColor.textPrimary : BojiColor.borderHairline, lineWidth: on ? 2.5 : 0.6))
                .overlay(alignment: .topTrailing) {
                    if pins.contains(mode) {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(BojiColor.textPrimary)
                            .frame(width: 26, height: 26)
                            .bojiLiquidGlass(in: Circle())
                            .padding(10)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(mode.title + (pins.contains(mode) ? "，已常驻" : ""))
    }

    private var editList: some View {
        List {
            Section {
                ForEach(pins) { mode in
                    HStack(spacing: 12) {
                        Image(systemName: mode.symbol).frame(width: 24).foregroundStyle(BojiColor.textPrimary)
                        Text(mode.title)
                        Spacer()
                        if mode == current { Text("使用中").font(.system(size: 13)).foregroundStyle(BojiColor.textSecondary) }
                    }
                }
                .onMove { from, to in
                    var next = pins
                    next.move(fromOffsets: from, toOffset: to)
                    pinsRaw = BojiStagePins.encode(next)
                }
                .onDelete { offsets in
                    var next = pins
                    let removing = offsets.map { next[$0] }
                    guard next.count - offsets.count >= 2, !removing.contains(current) else {
                        BojiToastCenter.shared.show(removing.contains(current) ? "正在使用的舞台不能取消常驻" : "至少保留 2 个常驻舞台", kind: .warning)
                        return
                    }
                    next.remove(atOffsets: offsets)
                    pinsRaw = BojiStagePins.encode(next)
                }
            } header: {
                Text("常驻  首页左右滑动的顺序")
            } footer: {
                Text("拖动右边的把手排序，左滑取消常驻。")
            }
            if !others.isEmpty {
                Section("更多舞台") {
                    ForEach(others) { mode in
                        Button {
                            BojiHaptics.selection()
                            pinsRaw = BojiStagePins.encode(pins + [mode])
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: mode.symbol).frame(width: 24).foregroundStyle(BojiColor.textPrimary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(mode.title).foregroundStyle(BojiColor.textPrimary)
                                    Text(mode.subtitle).font(.system(size: 13)).foregroundStyle(BojiColor.textSecondary)
                                }
                                Spacer()
                                Image(systemName: "plus.circle.fill").font(.system(size: 22)).foregroundStyle(BojiSemantic.success)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
        }
        .environment(\.editMode, .constant(.active))
    }
}

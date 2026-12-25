import Foundation

/// 保存实际时间和录入时的本地日期。跨时区浏览不重排历史日期。
struct Water218: Codable, Equatable, Identifiable {
    var id = UUID()
    var ml: Int
    var time: Date
    var zone = TimeZone.current.identifier
    var updated = Date()
    var revision = UUID()
    var deleted = false

    func valid(_ key: String) -> Bool {
        guard (1...9999).contains(ml), time.timeIntervalSince1970.isFinite,
              updated.timeIntervalSince1970.isFinite, let z = TimeZone(identifier: zone) else { return false }
        var c = Calendar(identifier: .gregorian)
        c.timeZone = z
        let parts = c.dateComponents([.year, .month, .day], from: time)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0) == key
    }
}

struct EatingSlot218: Codable, Equatable {
    var start = 720
    var end = 1200
    var valid: Bool { (0..<1440).contains(start) && (0..<1440).contains(end) && start != end }
    var label: String { DietClock218.label(start) + " – " + (start > end ? "次日 " : "") + DietClock218.label(end) }
    var durationMinutes: Int {
        guard valid else { return 0 }
        return end > start ? (end - start) : (1440 - start + end)
    }
    var fastingMinutes: Int {
        guard valid else { return 0 }
        return max(0, 1440 - durationMinutes)
    }
    var ratioTag: String? {
        guard valid, durationMinutes % 60 == 0, fastingMinutes % 60 == 0 else { return nil }
        return "\(fastingMinutes / 60):\(durationMinutes / 60)"
    }
    var planTitle: String {
        switch (fastingMinutes, durationMinutes) {
        case (960, 480): return "16:8 轻断食"
        case (840, 600): return "14:10 温和断食"
        case (720, 720): return "12:12 规律进食"
        default:
            if let ratio = ratioTag { return "\(ratio) 进食计划" }
            return "自定义进食计划"
        }
    }
    var durationSummary: String {
        guard valid else { return "时间未设置" }
        return "进食 \(Self.formatHours(durationMinutes))，空腹 \(Self.formatHours(fastingMinutes))"
    }
    private static func formatHours(_ minutes: Int) -> String {
        let h = minutes / 60
        let m = minutes % 60
        if m == 0 { return "\(h) 小时" }
        if m == 30 { return "\(h).5 小时" }
        return h > 0 ? "\(h) 小时 \(m) 分" : "\(m) 分钟"
    }
}

struct DietPlan218: Codable, Equatable {
    enum Mode: String, Codable, CaseIterable {
        case daily = "每天相同", weekend = "工作日与周末", weekly = "按星期", training = "训练与休息日"
    }
    var updated = Date()
    var revision = UUID()
    var zone = TimeZone.current.identifier
    var enabled = false
    var paused = false
    var mode = Mode.daily
    var normal = EatingSlot218()
    var alternate = EatingSlot218(start: 600, end: 1200)
    var week = Array(repeating: EatingSlot218(), count: 7)
    var goal = 0
    var cup = 250
    var showWater = true
    var showWindow = true
    var remindStart = false
    var remindEnd = false
    var remindWater = false
    var reminderMinute = 900
    var valid: Bool {
        (0...99999).contains(goal) && (1...9999).contains(cup) &&
        (0..<1440).contains(reminderMinute) && normal.valid && alternate.valid &&
        week.count == 7 && week.allSatisfy(\.valid) && TimeZone(identifier: zone) != nil
    }
    func slot(weekday: Int, training: Bool) -> EatingSlot218? {
        guard enabled, !paused, valid, (1...7).contains(weekday) else { return nil }
        switch mode {
        case .daily: return normal
        case .weekend: return weekday == 7 || weekday == 1 ? alternate : normal
        case .weekly: return week[(weekday + 5) % 7]
        case .training: return training ? normal : alternate
        }
    }

    enum Preset218: String, CaseIterable, Identifiable {
        case free, fast168, fast1410, regular1212
        var id: String { rawValue }
        var title: String {
            switch self {
            case .free: return "自由饮食"
            case .fast168: return "16:8 轻断食"
            case .fast1410: return "14:10 温和断食"
            case .regular1212: return "12:12 规律作息"
            }
        }
        var badge: String {
            switch self {
            case .free: return "不限时间"
            case .fast168: return "经典控脂"
            case .fast1410: return "新手友好"
            case .regular1212: return "三餐规律"
            }
        }
        var subtitle: String {
            switch self {
            case .free: return "只记录三餐与饮水，不设进食时段"
            case .fast168: return "12:00 – 20:00 进食，其余时段只喝水"
            case .fast1410: return "10:00 – 20:00 进食，兼顾早餐与晚训"
            case .regular1212: return "08:00 – 20:00 进食，睡前减少夜宵"
            }
        }
        var slot: EatingSlot218? {
            switch self {
            case .free: return nil
            case .fast168: return EatingSlot218(start: 720, end: 1200)
            case .fast1410: return EatingSlot218(start: 600, end: 1200)
            case .regular1212: return EatingSlot218(start: 480, end: 1200)
            }
        }
    }

    /// 根据体重估算日常建议饮水量（约 35 ml/kg，四舍五入至整百并限制在 1500–3500 ml）。
    static func recommendedWaterGoal(weightKg: Double?) -> Int {
        guard let weightKg, weightKg.isFinite, weightKg >= 30, weightKg <= 250 else { return 2000 }
        let raw = Int((weightKg * 35.0 / 100.0).rounded()) * 100
        return min(3500, max(1500, raw))
    }
}

struct DietDay218: Codable, Equatable {
    var entries: [Water218] = []
    var plan: DietPlan218?
    var live: [Water218] { entries.filter { !$0.deleted } }
    var total: Int { live.reduce(0) { $0 + $1.ml } }
    func valid(_ key: String) -> Bool {
        plan?.valid != false && Set(entries.map(\.id)).count == entries.count && entries.allSatisfy { $0.valid(key) }
    }
    /// 删除标记只作用于当前杯。计划和饮水分别合并，避免旧端缺字段时清空整个日期。
    static func merged(_ input: [DietDay218?], key: String) -> DietDay218? {
        var cups: [UUID: Water218] = [:]
        var plan: DietPlan218?
        for day in input.compactMap({ $0 }) {
            if let p = day.plan, p.valid {
                if let old = plan {
                    if (old.updated, old.revision.uuidString) < (p.updated, p.revision.uuidString) { plan = p }
                } else { plan = p }
            }
            for entry in day.entries where entry.valid(key) {
                if let old = cups[entry.id] {
                    if old.deleted != entry.deleted {
                        if old.deleted { continue }
                    } else if (old.updated, old.revision.uuidString) >= (entry.updated, entry.revision.uuidString) { continue }
                }
                cups[entry.id] = entry
            }
        }
        guard plan != nil || !cups.isEmpty else { return nil }
        return DietDay218(entries: cups.values.sorted { $0.id.uuidString < $1.id.uuidString }, plan: plan)
    }
}

enum DietClock218 {
    static func minute(_ date: Date, calendar: Calendar = ClubDates.calendar) -> Int {
        calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
    }
    static func label(_ minutes: Int) -> String { String(format: "%02d:%02d", minutes / 60, minutes % 60) }
    static func time(_ minutes: Int, on day: Date, calendar: Calendar = ClubDates.calendar) -> Date? {
        guard (0..<1440).contains(minutes),
              let result = calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0,
                of: day, matchingPolicy: .nextTime, repeatedTimePolicy: .first, direction: .forward),
              calendar.isDate(day, inSameDayAs: result) else { return nil }
        return result
    }
    static func interval(_ slot: EatingSlot218?, on day: Date, calendar: Calendar = ClubDates.calendar) -> DateInterval? {
        guard let slot, slot.valid,
              let endDay = calendar.date(byAdding: .day, value: slot.end < slot.start ? 1 : 0, to: day),
              let start = time(slot.start, on: day, calendar: calendar),
              let end = time(slot.end, on: endDay, calendar: calendar), end > start else { return nil }
        return DateInterval(start: start, end: end)
    }

    static func combined(_ intervals: [DateInterval]) -> [DateInterval] {
        var result: [DateInterval] = []
        for entry in intervals.sorted(by: { $0.start < $1.start }) {
            if let last = result.last, entry.start <= last.end {
                result[result.count - 1] = DateInterval(start: last.start, end: max(last.end, entry.end))
            } else { result.append(entry) }
        }
        return result
    }

    static func status(_ intervals: [DateInterval], now: Date) -> String {
        guard let slot = combined(intervals).first(where: { $0.end > now }) else { return "暂无后续窗口" }
        let inside = now >= slot.start
        let left = max(1, Int(ceil((inside ? slot.end : slot.start).timeIntervalSince(now) / 60)))
        return (inside ? "窗口内，距结束 " : "距开始 ") +
            (left >= 60 ? "\(left / 60) 小时 " : "") + "\(left % 60) 分"
    }

    struct WindowProgress: Equatable {
        let isInside: Bool
        let progress: Double
        let stateLabel: String
        let detailText: String
        let remainingMinutes: Int
    }

    static func windowProgress(_ intervals: [DateInterval], now: Date) -> WindowProgress {
        let merged = combined(intervals)
        guard let next = merged.first(where: { $0.end > now }) else {
            return WindowProgress(isInside: false, progress: 0, stateLabel: "暂无计划", detailText: "暂无后续窗口", remainingMinutes: 0)
        }
        let inside = now >= next.start
        if inside {
            let total = max(60, next.duration)
            let elapsed = max(0, now.timeIntervalSince(next.start))
            let left = max(1, Int(ceil(next.end.timeIntervalSince(now) / 60)))
            return WindowProgress(
                isInside: true,
                progress: min(1, max(0, elapsed / total)),
                stateLabel: "进食中",
                detailText: "距结束 " + formatRemaining(left),
                remainingMinutes: left
            )
        } else {
            let previousEnd = merged.last(where: { $0.end <= now })?.end
            let fastStart = previousEnd ?? next.start.addingTimeInterval(-16 * 3600)
            let total = max(60, next.start.timeIntervalSince(fastStart))
            let elapsed = max(0, now.timeIntervalSince(fastStart))
            let left = max(1, Int(ceil(next.start.timeIntervalSince(now) / 60)))
            return WindowProgress(
                isInside: false,
                progress: min(1, max(0, elapsed / total)),
                stateLabel: "空腹期",
                detailText: "距开始 " + formatRemaining(left),
                remainingMinutes: left
            )
        }
    }

    private static func formatRemaining(_ minutes: Int) -> String {
        if minutes >= 60 {
            let h = minutes / 60
            let m = minutes % 60
            return m == 0 ? "\(h) 小时" : "\(h) 小时 \(m) 分"
        }
        return "\(minutes) 分钟"
    }
}

struct DietSchedule218 {
    let days: [String: DayLog]
    private let versions: [(String, DietPlan218)]
    init(_ days: [String: DayLog]) {
        self.days = days
        versions = days.compactMap { k, day -> (String, DietPlan218)? in
            guard let p = day.diet218?.plan, p.valid else { return nil }
            return (k,p)
        }.sorted { $0.0 > $1.0 }
    }
    func plan(_ date: Date) -> DietPlan218 {
        let key = ClubDates.key(date)
        return versions.first { $0.0 <= key }?.1 ?? DietPlan218()
    }
    func slot(_ date: Date) -> EatingSlot218? {
        let log = days[ClubDates.key(date)] ?? DayLog()
        let training = log.hasConfirmedTraining || !PlanCalendarDay.liveExercises(log).isEmpty
        return plan(date).slot(weekday: ClubDates.calendar.component(.weekday, from: date), training: training)
    }
    func intervals(from date: Date, through offset: Int) -> [DateInterval] {
        let c = ClubDates.calendar
        let p = plan(date)
        guard p.enabled && !p.paused else { return [] }
        return DietClock218.combined((-1...max(1,offset)).compactMap { n in
            guard let d = c.date(byAdding: .day, value: n, to: c.startOfDay(for: date)) else { return nil }
            return DietClock218.interval(slot(d), on: d)
        })
    }
}

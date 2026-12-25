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
    /// 可选来源标签（例如随餐联动记入的「冰美式」「冰拿铁」），兼容旧版云同步协议。
    var sourceLabel: String? = nil

    static func derivedID(forMealID mealID: UUID) -> UUID {
        BojiStableID.uuid(for: "meal-water/\(mealID.uuidString.lowercased())")
    }

    static func sanitizedLabel(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .unicodeScalars
            .filter { $0.value >= 0x20 && $0.value != 0x7F }
        let text = String(String.UnicodeScalarView(cleaned)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        return String(text.prefix(40))
    }

    func valid(_ key: String) -> Bool {
        guard (1...9999).contains(ml), time.timeIntervalSince1970.isFinite,
              updated.timeIntervalSince1970.isFinite, let z = TimeZone(identifier: zone) else { return false }
        if let label = sourceLabel {
            guard label.count <= 40, !label.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else { return false }
        }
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

// MARK: - BUILD219：拍照 / 文字 / 语音记餐中的饮品识别与补水率折算引擎

enum MealBeverageHydration219 {
    enum Category: String, Equatable {
        case pureWater
        case teaAndElectrolyte
        case coffee
        case dairyAndProtein
        case sugaryDrink

        /// 净补水率（用户选定默认策略：纯水/无糖茶 100%，奶饮/蛋白饮 90%，咖啡类 85%，含糖饮料 75%）。
        var hydrationFactor: Double {
            switch self {
            case .pureWater, .teaAndElectrolyte: return 1.00
            case .dairyAndProtein: return 0.90
            case .coffee: return 0.85
            case .sugaryDrink: return 0.75
            }
        }

        var factorPercent: Int { Int((hydrationFactor * 100).rounded()) }

        /// 含糖奶茶/汽水/果汁默认关闭开关（不强凑饮水达标），其余饮品默认开启。
        var defaultEnabled: Bool {
            self != .sugaryDrink
        }
    }

    struct ItemMatch: Equatable {
        let name: String
        let category: Category
        let rawVolumeML: Int
        let effectiveML: Int
    }

    struct Estimate: Equatable {
        let items: [ItemMatch]
        let rawVolumeML: Int
        let effectiveML: Int
        let sourceLabel: String
        let defaultEnabled: Bool
        /// 是否整条记录仅包含纯水 / 矿泉水 / 气泡水且热量极低（≤ 5 kcal），可一键直达仅记饮水。
        let isPureWaterOnly: Bool

        var breakdownText: String {
            if items.count == 1, let only = items.first {
                if only.category.factorPercent < 100 {
                    return "\(only.name) \(only.rawVolumeML) ml，按 \(only.category.factorPercent)% 补水率折算"
                }
                return "\(only.name) \(only.rawVolumeML) ml（100% 补水）"
            }
            if rawVolumeML != effectiveML {
                return "\(sourceLabel) 共 \(rawVolumeML) ml，已按饮品补水率折算"
            }
            return "\(sourceLabel) 共 \(rawVolumeML) ml"
        }
    }

    /// 检测过去 10 分钟内该日是否已有手动饮水记录（排除已删或来自同一餐的记录），避免用户刚点过 +250ml 又拍咖啡造成重复记水。
    static func hasRecentManualWater(in day: DietDay218?, now: Date = Date(), within seconds: TimeInterval = 600) -> Bool {
        guard let day else { return false }
        return day.live.contains { entry in
            entry.sourceLabel == nil && abs(now.timeIntervalSince(entry.time)) <= seconds
        }
    }

    /// 综合分析一餐的 `components`（或回退到 `mealName`），提取其中全部可计入饮水的液态饮品并按补水率折算。
    static func estimate(
        mealName: String,
        components: [FoodComponent],
        fraction: Double,
        totalCalories: Double
    ) -> Estimate? {
        let safeFraction = (fraction.isFinite && fraction > 0) ? min(5.0, fraction) : 1.0
        var matches: [ItemMatch] = []

        if !components.isEmpty {
            for comp in components {
                guard let cat = classify(name: comp.name, unit: comp.unit, calories: comp.calories * safeFraction) else { continue }
                let raw = extractVolumeML(for: comp) * safeFraction
                guard raw >= 20 else { continue }
                let rawRounded = roundTo5(raw)
                let effRounded = max(10, min(5000, roundTo5(raw * cat.hydrationFactor)))
                let shortName = shortBeverageName(comp.name)
                matches.append(ItemMatch(name: shortName, category: cat, rawVolumeML: rawRounded, effectiveML: effRounded))
            }
        } else {
            let trimmed = mealName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, trimmed != "识别中…",
               let cat = classify(name: trimmed, unit: "", calories: totalCalories) {
                let raw = extractVolumeFromNameOnly(trimmed, category: cat) * safeFraction
                if raw >= 20 {
                    let rawRounded = roundTo5(raw)
                    let effRounded = max(10, min(5000, roundTo5(raw * cat.hydrationFactor)))
                    matches.append(ItemMatch(name: shortBeverageName(trimmed), category: cat, rawVolumeML: rawRounded, effectiveML: effRounded))
                }
            }
        }

        guard !matches.isEmpty else { return nil }
        let totalRaw = matches.reduce(0) { $0 + $1.rawVolumeML }
        let totalEff = max(10, min(5000, matches.reduce(0) { $0 + $1.effectiveML }))
        let uniqueNames = matches.reduce(into: [String]()) { acc, item in
            if !acc.contains(item.name) { acc.append(item.name) }
        }
        let labelRaw = uniqueNames.count <= 2 ? uniqueNames.joined(separator: "、") : "\(uniqueNames[0])等饮品"
        let label = Water218.sanitizedLabel(labelRaw) ?? "饮品"
        let defaultOn = matches.contains { $0.category.defaultEnabled }
        let onlyPureWater: Bool = {
            guard totalCalories <= 5 else { return false }
            let allPure = matches.allSatisfy { $0.category == .pureWater }
            if !components.isEmpty {
                return allPure && matches.count == components.count
            }
            return allPure
        }()

        return Estimate(
            items: matches,
            rawVolumeML: totalRaw,
            effectiveML: totalEff,
            sourceLabel: label,
            defaultEnabled: defaultOn,
            isPureWaterOnly: onlyPureWater
        )
    }

    // MARK: 饮品分类器（严格排除酒类、汤粥与含饮品词的固体食物）

    private static let alcoholKeywords = [
        "啤酒", "红酒", "白酒", "黄酒", "米酒", "清酒", "梅酒", "果酒", "葡萄酒", "洋酒",
        "威士忌", "伏特加", "朗姆", "鸡尾酒", "莫吉托", "起泡酒", "香槟", "精酿", "料酒",
        "beer", "wine", "whiskey", "whisky", "vodka", "cocktail", "sake", "champagne", "rum", "gin", "tequila"
    ]

    private static let solidGuardKeywords = [
        "蛋糕", "饼干", "面包", "吐司", "曲奇", "布丁", "慕斯", "果冻", "奶冻", "茶冻",
        "泡芙", "大福", "麻薯", "可颂", "贝果", "华夫", "松饼", "月饼", "蛋挞", "芝士派",
        "双皮奶", "姜撞奶", "椰汁糕", "抹茶糕", "绿茶饼", "冰沙", "绵绵冰", "刨冰",
        "希腊酸奶", "老酸奶", "稠酸奶", "凝固型酸奶", "干噎酸奶",
        "糖果", "奶糖", "咖啡糖", "巧克力", "冰淇淋", "雪糕", "冰激凌", "冰棍", "甜筒",
        "沙拉", "茶叶蛋", "茶鸡蛋", "茶干", "茶树菇", "油条", "包子", "馒头", "花卷",
        "奶酪", "芝士", "黄油", "奶油", "炼乳", "酸奶碗", "麦片碗",
        "鸡胸", "牛肉", "猪肉", "鱼肉", "虾仁", "炒饭", "盖饭", "拌饭", "拉面", "面条",
        "米粉", "米线", "螺蛳粉", "酸辣粉", "汤圆", "馄饨", "饺子", "水饺", "火锅", "麻辣烫",
        "关东煮", "冒菜", "汉堡", "三明治", "卷饼", "披萨", "水果", "果盘", "水煮", "口水",
        "水晶", "水蒸蛋", "炖汤", "鸡汤", "排骨汤", "牛肉汤", "蛋花汤", "紫菜汤", "味噌汤",
        "鱼汤", "骨头汤", "蔬菜汤", "番茄汤", "老鸭汤", "白粥", "皮蛋瘦肉粥", "八宝粥",
        "小米粥", "燕麦粥", "南瓜粥", "银耳羹", "鸡蛋羹", "黑芝麻糊", "藕粉", "提拉米苏",
        "cake", "cookie", "bread", "toast", "biscuit", "pudding", "ice cream", "salad",
        "soup", "porridge", "cheese", "butter", "tiramisu", "pastry", "muffin", "donut", "waffle", "greek yogurt"
    ]

    private static let sugaryKeywords = [
        "奶茶", "珍珠", "波霸", "果茶", "水果茶", "柠檬茶", "杨枝甘露", "烧仙草", "芋泥波波",
        "霸王茶姬", "喜茶", "奈雪", "蜜雪", "茶百道", "古茗", "一点点", "瑞纳冰", "星冰乐",
        "可乐", "雪碧", "芬达", "七喜", "美年达", "汽水", "碳酸饮料", "果汁", "橙汁", "苹果汁",
        "西瓜汁", "芒果汁", "葡萄汁", "桃汁", "柠檬汁", "冰红茶", "冰绿茶", "茶π", "阿萨姆",
        "酸梅汤", "凉茶", "王老吉", "加多宝", "红牛", "东鹏", "乐虎", "魔爪", "战马", "功能饮料",
        "奶盖", "芝芝", "多肉葡萄", "甘露", "养乐多", "乳酸菌", "旺仔牛奶", "营养快线",
        "cola", "coke", "sprite", "fanta", "soda", "juice", "milk tea", "boba", "frappuccino", "energy drink"
    ]

    private static let dairyAndProteinKeywords = [
        "抹茶拿铁", "红茶拿铁", "乌龙拿铁", "焙茶拿铁",
        "牛奶", "纯牛奶", "脱脂奶", "低脂奶", "全脂奶", "鲜奶", "巴氏奶", "高钙奶", "舒化奶",
        "燕麦奶", "杏仁奶", "椰奶", "厚椰乳", "椰汁", "豆浆", "豆奶", "维他奶", "黑豆浆",
        "蛋白奶昔", "蛋白饮", "乳清蛋白", "蛋白粉", "代餐奶昔", "奶昔", "椰子水", "饮用酸奶", "酸奶饮",
        "milk", "soy milk", "oat milk", "almond milk", "protein shake", "whey", "smoothie", "coconut water", "kefir"
    ]

    private static let coffeeKeywords = [
        "咖啡", "美式", "冰美式", "热美式", "冷萃", "手冲", "意式", "浓缩", "拿铁", "澳白",
        "卡布奇诺", "摩卡", "玛奇朵", "馥芮白", "dirty", "生椰拿铁", "丝绒拿铁", "燕麦拿铁",
        "瑞幸", "星巴克", "库迪", "manner", "seesaw", "tims",
        "coffee", "americano", "latte", "espresso", "cappuccino", "cold brew", "flat white", "mocha", "macchiato"
    ]

    private static let teaAndElectrolyteKeywords = [
        "绿茶", "红茶", "乌龙茶", "白茶", "黑茶", "普洱", "铁观音", "龙井", "大红袍", "茉莉花茶",
        "花茶", "菊花茶", "大麦茶", "荞麦茶", "养生茶", "青柑", "东方树叶", "三得利", "无糖茶",
        "纯茶", "清茶", "冷泡茶", "热茶", "茶水", "红豆薏米水", "玉米须茶",
        "电解质水", "电解质", "宝矿力", "外星人", "尖叫", "脉动", "佳得乐", "运动饮料",
        "green tea", "black tea", "oolong", "herbal tea", "tea", "electrolyte", "pocari", "gatorade"
    ]

    private static let pureWaterKeywords = [
        "白开水", "温开水", "凉白开", "温水", "热水", "冰水", "冷水", "饮用水", "纯净水",
        "矿泉水", "山泉水", "直饮水", "白水", "苏打水", "气泡水", "柠檬水", "依云",
        "农夫山泉", "怡宝", "百岁山", "昆仑山", "冰露", "娃哈哈纯净水", "元气森林",
        "sparkling water", "mineral water", "tap water", "plain water", "drinking water"
    ]

    static func classify(name: String, unit: String, calories: Double) -> Category? {
        let lower = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return nil }
        let unitLower = unit.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        // 1. 严格排除酒类与固体/汤粥类
        if alcoholKeywords.contains(where: { lower.contains($0) }) { return nil }
        if solidGuardKeywords.contains(where: { lower.contains($0) }) { return nil }
        // 「汤」「粥」「饼」「糕」「派」「挞」兜底（排除「酸梅汤」饮品）
        if (lower.hasSuffix("汤") && !lower.contains("酸梅汤"))
            || lower.hasSuffix("粥")
            || lower.hasSuffix("饼")
            || lower.hasSuffix("糕")
            || lower.hasSuffix("派")
            || lower.hasSuffix("挞") {
            return nil
        }

        // 2. 含糖饮料 / 奶茶 / 果汁优先于基础茶词（防止「冰红茶」「奶茶」「柠檬茶」被误归进无糖茶）
        if sugaryKeywords.contains(where: { lower.contains($0) }) {
            return .sugaryDrink
        }

        // 3. 奶饮 / 蛋白饮优先检查「抹茶拿铁」「红茶拿铁」等无咖啡因拿铁
        if ["抹茶拿铁", "红茶拿铁", "乌龙拿铁", "焙茶拿铁"].contains(where: { lower.contains($0) }) {
            return .dairyAndProtein
        }

        // 4. 咖啡类（黑咖啡、美式、拿铁、澳白等均含咖啡因，按 85% 折算）
        if coffeeKeywords.contains(where: { lower.contains($0) }) {
            return .coffee
        }

        // 5. 奶饮 / 蛋白饮（90%）
        if dairyAndProteinKeywords.contains(where: { lower.contains($0) }) {
            // 干吃一勺未冲泡的「蛋白粉 30g」不算饮水；有液体单位或包含奶昔/饮/冲才算
            if lower.contains("蛋白粉") && !lower.contains("奶昔") && !lower.contains("冲") && !lower.contains("饮")
                && !["ml", "毫升", "l", "升", "杯", "瓶", "摇摇杯"].contains(unitLower) {
                return nil
            }
            return .dairyAndProtein
        }
        // 液态酸奶（仅当单位明确为饮品容器时算 90% 奶饮，普通盒装勺吃酸奶不算）
        if lower.contains("酸奶") && ["ml", "毫升", "瓶", "杯"].contains(unitLower) {
            return .dairyAndProtein
        }

        // 6. 无糖茶 / 电解质水（100%）
        if teaAndElectrolyteKeywords.contains(where: { lower.contains($0) }) {
            return .teaAndElectrolyte
        }

        // 7. 纯水 / 苏打水 / 气泡水（100%）
        if lower == "水" || lower == "water" || pureWaterKeywords.contains(where: { lower.contains($0) }) {
            // 蜂蜜柠檬水等含热量柠檬水归入含糖饮料，避免误当纯水
            if lower.contains("柠檬水") && calories > 15 { return .sugaryDrink }
            return .pureWater
        }

        return nil
    }

    private static func extractVolumeML(for comp: FoodComponent) -> Double {
        let u = comp.unit.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let amt = max(0, comp.amount)
        if u == "ml" || u == "毫升" { return amt }
        if u == "l" || u == "升" { return amt * 1000 }
        if u == "g" || u == "克" { return amt } // 常见饮品密度约 1 g/ml

        // 优先从名称解析显式 ml/L；再检查 details，跳过「每100ml」「/100ml」营养参考标注避免误抓
        if let explicit = parseExplicitML(from: comp.name) {
            return explicit * max(0.1, amt)
        }
        if let explicitDetail = parseExplicitML(from: comp.details.joined(separator: " ")) {
            return explicitDetail * max(0.1, amt)
        }
        if let edible = comp.edibleGrams, edible >= 30, edible <= 2500 {
            return edible
        }
        return defaultContainerML(name: comp.name, unit: u) * max(0.1, amt)
    }

    private static func extractVolumeFromNameOnly(_ name: String, category: Category) -> Double {
        if let explicit = parseExplicitML(from: name) { return explicit }
        if name.contains("半瓶") { return 250 }
        if name.contains("半杯") { return 175 }
        if name.contains("两瓶") || name.contains("2瓶") { return 1000 }
        if name.contains("两杯") || name.contains("2杯") { return 700 }
        if name.contains("瓶") { return defaultContainerML(name: name, unit: "瓶") }
        if name.contains("罐") || name.contains("听") { return 330 }
        if name.contains("盒") { return 250 }
        if category == .pureWater { return 300 }
        return defaultContainerML(name: name, unit: "杯")
    }

    private static func parseExplicitML(from text: String) -> Double? {
        // 先剔除「每100ml」「每 100 毫升」「/100ml」这类营养表基准说明，避免把基准值误当整杯容量
        let sanitized: String
        if let refRegex = try? NSRegularExpression(pattern: #"(每|/|／)\s*\d+(?:\.\d+)?\s*(ml|mL|ML|毫升|L|l|升)"#) {
            sanitized = refRegex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: "")
        } else {
            sanitized = text
        }
        let ns = sanitized as NSString
        let range = NSRange(location: 0, length: ns.length)
        if let regex = try? NSRegularExpression(pattern: #"(\d+(?:\.\d+)?)\s*(ml|mL|ML|毫升)"#),
           let m = regex.firstMatch(in: sanitized, range: range),
           let val = Double(ns.substring(with: m.range(at: 1))), val >= 20, val <= 5000 {
            return val
        }
        if let regex = try? NSRegularExpression(pattern: #"(\d+(?:\.\d+)?)\s*(L|l|升)"#),
           let m = regex.firstMatch(in: sanitized, range: range),
           let val = Double(ns.substring(with: m.range(at: 1))), val >= 0.05, val <= 5 {
            return val * 1000
        }
        return nil
    }

    private static func defaultContainerML(name: String, unit: String) -> Double {
        let lower = name.lowercased()
        if lower.contains("浓缩") || lower.contains("espresso") { return 60 }
        if lower.contains("超大杯") || lower.contains("venti") { return 590 }
        if lower.contains("大杯") || lower.contains("grande") { return 450 }
        if lower.contains("小杯") || lower.contains("short") { return 240 }
        switch unit {
        case "瓶": return (lower.contains("酸奶") || lower.contains("养乐多")) ? 200 : 500
        case "罐", "听": return 330
        case "盒": return 250
        case "袋": return 220
        default:
            if lower.contains("牛奶") || lower.contains("豆浆") { return 250 }
            return 350
        }
    }

    private static func roundTo5(_ value: Double) -> Int {
        max(5, Int((value / 5.0).rounded()) * 5)
    }

    private static func shortBeverageName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count <= 14 ? trimmed : String(trimmed.prefix(14))
    }
}

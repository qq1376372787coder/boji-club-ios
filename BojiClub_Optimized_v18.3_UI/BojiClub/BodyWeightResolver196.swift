import Foundation

// MARK: - BUILD196 #1：体重只有一个读法
//
// 原来三处各读各的：卡片、周期汇总、effectiveWeightKilograms。
// 而且「当天最后一条测量」可能只有体脂 / 腰围，没有 kg，于是体重被顶掉，回退到 Apple 健康里
// 很久以前、来源不明的样本（截图里的 25 kg）。现在：
// 1. 体重只看「带 kg 的那条」（DayLog.weighIn），体脂、腰围各取各的最新值；
// 2. Apple 健康的体重只认 30 天内、且和近期实测差距在 max(5 kg, 8%) 以内的；
// 3. 差距过大的那条不显示、不进营养计算，卡片上让用户确认一次（记为实测 / 不是我）。

extension DayLog {
    private func aliveMeasurements() -> [BodyWeightEntry] {
        let deleted = Set((deletedBodyMeasurementIDs ?? []).map { $0.lowercased() })
        let rows = bodyMeasurements ?? [bodyWeight].compactMap { $0 }
        return rows.filter { !($0.id.map { deleted.contains($0.uuidString.lowercased()) } ?? false) }
    }

    private static func stamp(_ e: BodyWeightEntry) -> Date { e.recordedAt ?? e.updatedAt }

    /// 当天所有带体重的测量（含从 Apple 健康并进来的），按时间先后。
    var weightMeasurements: [BodyWeightEntry] {
        var rows = aliveMeasurements().filter { $0.measuredKilograms != nil }
        if rows.isEmpty, let legacy = bodyWeight, legacy.measuredKilograms != nil {
            let deleted = Set((deletedBodyMeasurementIDs ?? []).map { $0.lowercased() })
            let isDeleted = legacy.id.map { deleted.contains($0.uuidString.lowercased()) } ?? false
            if !isDeleted && bodyMeasurements == nil {
                rows = [legacy]
            }
        }
        return rows.sorted { Self.stamp($0) < Self.stamp($1) }
    }

    /// 当天最后一条「带体重」的测量。只记体脂 / 腰围的记录不会把体重顶掉。
    /// 从 Apple 健康并进来、但和近期实测差距过大的那条不算（见 BodyWeightResolver）。
    var weighIn: BodyWeightEntry? {
        let rows = weightMeasurements
        let reference = BodyWeightResolver.cachedReference
        if let trusted = rows.last(where: { BodyWeightResolver.trusted($0, dayKey: nil, reference: reference) }) { return trusted }
        return nil
    }

    /// 当天最后一条带体脂率的测量。
    var bodyFatEntry: BodyWeightEntry? {
        aliveMeasurements().filter { $0.isValid && $0.bodyFatPercentage != nil }.max(by: { Self.stamp($0) < Self.stamp($1) })
    }

    /// 当天最后一条带腰围的测量。
    var waistEntry: BodyWeightEntry? {
        aliveMeasurements().filter { $0.isValid && $0.waistCircumferenceCM != nil }.max(by: { Self.stamp($0) < Self.stamp($1) })
    }
}

enum BodyWeightResolver {
    enum Origin: Equatable { case manual, health, profile }

    struct Reading: Equatable {
        let kilograms: Double
        let date: Date
        let origin: Origin
        let sourceName: String

        /// 卡片大数字下面那行小字。
        var caption: String {
            let when = ClubDates.calendar.isDateInToday(date) ? ClubDates.label(date, format: "今天 HH:mm") : ClubDates.label(date, format: "M/d HH:mm")
            switch origin {
            case .manual: return when
            case .health: return sourceName + "  " + when
            case .profile: return "资料体重"
            }
        }
    }

    /// 一条和近期实测差距过大的健康体重，等用户确认。
    struct Suspect: Equatable, Identifiable {
        let dayKey: String
        let kilograms: Double
        let sourceName: String
        let reference: Double
        var id: String { dayKey + "|" + String(format: "%.1f", kilograms) }
    }

    static let healthWindowDays = 30

    /// 最近一次算出的参照值（AppStore 每次状态变化后刷新），给不方便拿到整份 state 的地方用。
    nonisolated(unsafe) static var cachedReference: Double?

    static func refreshCache(days: [String: DayLog]) {
        cachedReference = manualReference(days: days, through: Date())
    }

    /// 两份记录里的身体测量是否一样（只比最近 30 天，够判断要不要重算参照值）。
    static func sameBody(_ a: [String: DayLog], _ b: [String: DayLog]) -> Bool {
        let cutoff = ClubDates.key(ClubDates.calendar.date(byAdding: .day, value: -30, to: Date()) ?? Date())
        let keys = Set(a.keys.filter { $0 >= cutoff }).union(b.keys.filter { $0 >= cutoff })
        for key in keys where a[key]?.bodyMeasurements != b[key]?.bodyMeasurements || a[key]?.bodyWeight != b[key]?.bodyWeight {
            return false
        }
        return true
    }

    /// 手动记录的那条一律可信；从 Apple 健康并进来的那条要过异常值检查，且没有被用户标成「不是我」。
    static func trusted(_ entry: BodyWeightEntry, dayKey: String?, reference: Double?) -> Bool {
        guard let kg = entry.measuredKilograms else { return false }
        guard entry.source == "healthkit" else { return true }
        if let dayKey, ignored(dayKey: dayKey, kilograms: kg) { return false }
        if ignoredAnyDay(kilograms: kg, at: entry.recordedAt) { return false }
        return plausible(kg, reference: reference)
    }

    /// 只用手动记录算参照（最近 14 天，不够就取最近 5 次）。
    static func manualReference(days: [String: DayLog], through date: Date) -> Double? {
        let end = ClubDates.key(date)
        let cal = ClubDates.calendar
        let cutoff = cal.date(byAdding: .day, value: -14, to: cal.startOfDay(for: date)) ?? date
        var rows: [(Date, Double)] = []
        for key in days.keys where key <= end {
            guard let day = days[key], let d = ClubDates.date(fromKey: key) else { continue }
            for e in day.weightMeasurements where e.source != "healthkit" {
                if let kg = e.measuredKilograms { rows.append((e.recordedAt ?? d, kg)) }
            }
        }
        rows.sort { $0.0 < $1.0 }
        var values = rows.filter { $0.0 >= cutoff }.map { $0.1 }
        if values.count < 2 { values = rows.suffix(5).map { $0.1 } }
        return median(values)
    }

    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        return sorted.count % 2 == 0 ? (sorted[mid - 1] + sorted[mid]) / 2 : sorted[mid]
    }

    /// 近期实测的中位数，作为判断异常值的参照（只用手动记录，不会被异常的健康样本带偏）。
    static func reference(days: [String: DayLog], through date: Date) -> Double? {
        manualReference(days: days, through: date)
    }

    /// 和参照值相差不超过 max(5 kg, 8%) 才算可信；没有参照时只做范围检查。
    static func plausible(_ kg: Double, reference: Double?) -> Bool {
        guard kg.isFinite, (20...400).contains(kg) else { return false }
        guard let reference, reference > 0 else { return true }
        return abs(kg - reference) <= max(5, reference * 0.08)
    }

    /// Apple 健康当天的体重：在 30 天窗口内、且可信时才返回。
    static func healthKilograms(_ health: HealthDay?, on date: Date, reference: Double?) -> Double? {
        guard let metric = health?.bodyMass, plausible(metric.value, reference: reference) else { return nil }
        if ignored(dayKey: ClubDates.key(date), kilograms: metric.value) { return nil }
        if let recorded = metric.recordedAt,
           let limit = ClubDates.calendar.date(byAdding: .day, value: -healthWindowDays, to: date), recorded < limit { return nil }
        return metric.value
    }

    /// 某一天的体重：本 App 实测 > 可信的健康体重。
    static func kilograms(log: DayLog?, health: HealthDay?, on date: Date, reference: Double?) -> Double? {
        if let row = log?.weightMeasurements.last(where: { trusted($0, dayKey: ClubDates.key(date), reference: reference) }),
           let kg = row.measuredKilograms { return kg }
        return healthKilograms(health ?? log?.health, on: date, reference: reference)
    }

    /// 当前体重（带来源）：最近一次实测 → 30 天内可信的健康体重 → 资料体重。
    static func current(state: SavedState, healthDays: [String: HealthDay], through date: Date = Date()) -> Reading? {
        let ref = reference(days: state.days, through: date)
        let cal = ClubDates.calendar
        let manual = BodyWeightHistory.points(days: state.days, through: date, limit: 1).last
        var health: Reading?
        for offset in 0..<healthWindowDays {
            guard let d = cal.date(byAdding: .day, value: -offset, to: cal.startOfDay(for: date)) else { continue }
            let key = ClubDates.key(d)
            let hd = healthDays[key] ?? state.days[key]?.health
            if let kg = healthKilograms(hd, on: d, reference: ref), let metric = hd?.bodyMass {
                health = Reading(kilograms: kg, date: metric.recordedAt ?? d, origin: .health, sourceName: metric.source.name.isEmpty ? "Apple 健康" : metric.source.name)
                break
            }
        }
        if let manual {
            let isHK = manual.source == "healthkit"
            let reading = Reading(
                kilograms: manual.kilograms,
                date: manual.date,
                origin: isHK ? .health : .manual,
                sourceName: isHK ? "Apple 健康" : "手动记录"
            )
            // 用户在 App 内手动填写/记录的体重优先于 Apple 健康历史值；仅当同一天之后 Apple 健康有更新的称重才参考。
            if !isHK {
                if let health, health.date > manual.date.addingTimeInterval(300) { return health }
                return reading
            }
            if let health, health.date > manual.date { return health }
            return reading
        }
        // 新手引导刚填写过资料体重时，以用户填写的资料体重为准，不被 Apple 健康旧记录自动覆盖。
        let w = state.profile.weight
        if w > 0 { return Reading(kilograms: w, date: date, origin: .profile, sourceName: "资料") }
        if let health { return health }
        return nil
    }

    /// 最近 30 天里第一条「差距过大」的健康体重（还没被用户处理过）。
    static func suspect(state: SavedState, healthDays: [String: HealthDay], through date: Date = Date()) -> Suspect? {
        guard let ref = reference(days: state.days, through: date) else { return nil }
        let cal = ClubDates.calendar
        for offset in 0..<healthWindowDays {
            guard let d = cal.date(byAdding: .day, value: -offset, to: cal.startOfDay(for: date)) else { continue }
            let key = ClubDates.key(d)
            // 已经并进当天测量里的健康样本
            if let row = state.days[key]?.weightMeasurements.last(where: { $0.source == "healthkit" }), let kg = row.measuredKilograms,
               !trusted(row, dayKey: key, reference: ref), !ignored(dayKey: key, kilograms: kg) {
                return Suspect(dayKey: key, kilograms: kg, sourceName: "Apple 健康", reference: ref)
            }
            if state.days[key]?.weighIn != nil { continue }
            guard let metric = (healthDays[key] ?? state.days[key]?.health)?.bodyMass else { continue }
            if let recorded = metric.recordedAt, recorded < (cal.date(byAdding: .day, value: -healthWindowDays, to: date) ?? date) { continue }
            if !plausible(metric.value, reference: ref), (20...400).contains(metric.value), !ignored(dayKey: key, kilograms: metric.value) {
                return Suspect(dayKey: key, kilograms: metric.value, sourceName: metric.source.name.isEmpty ? "Apple 健康" : metric.source.name, reference: ref)
            }
        }
        return nil
    }

    // MARK: 用户点了「不是我」的样本（v28：按账号隔离）

    nonisolated(unsafe) static var activeAccountID: Int?

    static func activate(accountID: Int?) {
        activeAccountID = accountID
        cachedReference = nil
    }

    static func erase(accountID: Int) {
        UserDefaults.standard.removeObject(forKey: "boji.body196.ignoredHealthWeights.\(accountID)")
    }

    private static var ignoredKey: String {
        if let owner = activeAccountID {
            return "boji.body196.ignoredHealthWeights.\(owner)"
        }
        return "boji.body196.ignoredHealthWeights"
    }

    static func ignored(dayKey: String, kilograms: Double) -> Bool {
        let list = UserDefaults.standard.stringArray(forKey: ignoredKey) ?? []
        return list.contains(dayKey + "|" + String(format: "%.1f", kilograms))
    }

    static func ignoredAnyDay(kilograms: Double, at date: Date?) -> Bool {
        guard let date else { return false }
        return ignored(dayKey: ClubDates.key(date), kilograms: kilograms)
    }

    static func ignore(_ suspect: Suspect) {
        var list = UserDefaults.standard.stringArray(forKey: ignoredKey) ?? []
        guard !list.contains(suspect.id) else { return }
        list.append(suspect.id)
        UserDefaults.standard.set(Array(list.suffix(200)), forKey: ignoredKey)
    }

    /// 截取一段时间的体重序列：每天取当天最后一条可信体重（实测优先，其次可信的健康体重）。
    static func series(state: SavedState, healthDays: [String: HealthDay], dates: [Date]) -> [BojiChartDatum] {
        let ref = reference(days: state.days, through: dates.last ?? Date())
        return dates.compactMap { d in
            let key = ClubDates.key(d)
            guard let kg = kilograms(log: state.days[key], health: healthDays[key] ?? state.days[key]?.health, on: d, reference: ref) else { return nil }
            return BojiChartDatum(date: d, label: ClubDates.label(d, format: "M/d"), value: kg)
        }
    }
}

import Foundation

// MARK: - BUILD178d 力量训练消耗估算
// 规则（参考 Fitbod / Hevy 的做法）：
// 1. 这段训练时间里，Apple 健康已经有手表等设备的实测消耗 → 只用实测，不估、不写，避免重复计算。
// 2. 没有实测 → 按「代谢当量（MET）× 体重 × 实际训练时长」估算，并标注为「估算」。
// 3. 设置允许时，把估算值随训练写进 Apple 健康（只写这一种情况）。
// 活动能量（Active Energy）不含基础代谢，所以用 (MET − 1) 计算，和 Apple 健康口径一致。

enum BojiEnergySource: String, Codable, Equatable {
    case measured      // 手表等设备实测
    case estimated     // App 估算，未写入 Apple 健康
    case written       // App 估算，已写入 Apple 健康（已包含在健康的当日总数里）
}

struct BojiStrengthEnergyEstimate: Equatable, Identifiable {
    let sessionID: UUID
    let kcal: Double
    let minutes: Int
    let met: Double
    let intensity: String
    var source: BojiEnergySource = .estimated
    var measuredKcal: Double? = nil
    var id: UUID { sessionID }

    /// 界面显示的数值：实测优先。
    var shownKcal: Double { source == .measured ? (measuredKcal ?? kcal) : kcal }
    var label: String {
        switch source {
        case .measured: return "手表实测"
        case .estimated: return "估算"
        case .written: return "估算  已写入健康"
        }
    }
}

struct BojiDayEnergy: Equatable {
    /// Apple 健康当天的活动能量（可能为 nil：没连接或没授权）。
    let healthKcal: Double?
    /// 健康里还没有、由 App 补上的力量训练估算。
    let addedEstimateKcal: Double
    let sessions: [BojiStrengthEnergyEstimate]
    var totalKcal: Double? {
        if healthKcal == nil && addedEstimateKcal <= 0 { return nil }
        return (healthKcal ?? 0) + addedEstimateKcal
    }
    var includesEstimate: Bool { addedEstimateKcal > 0 || sessions.contains { $0.source == .written } }
}

enum BojiStrengthEnergy {
    static let writeSettingKey = "boji.health.writeStrengthEnergy"
    /// 默认开启（与 Hevy 一致）。
    static var writeEnabled: Bool {
        UserDefaults.standard.object(forKey: writeSettingKey) as? Bool ?? true
    }

    // MARK: 单场估算

    /// - Parameters:
    ///   - exercises: 这一场的动作（有氧动作会被排除：有氧有自己的消耗记录）。
    ///   - session: 这一场的会话（取开始 / 结束 / 暂停）。
    ///   - bodyKG: 体重；没有时按 65 kg。
    static func estimate(sessionID: UUID, exercises: [Exercise], session: WorkoutSession?,
                         fallbackStart: Date? = nil, fallbackEnd: Date? = nil, bodyKG: Double?) -> BojiStrengthEnergyEstimate? {
        let strength = exercises.filter { !$0.isCardioExercise && !$0.isRunningExercise }
        let done = strength.flatMap(\.sets).filter(\.validCompletion)
        guard !done.isEmpty else { return nil }
        let working = done.filter { $0.setKind != .warmup }
        let sets = max(1, working.count)
        let volume = strength.reduce(0.0) { $0 + $1.totalVolume }

        // 实际训练时长：开始到结束减去暂停；时间缺失或明显不合理时按「每组约 2.5 分钟（含组间休息）」估。
        var minutes = Double(sets) * 2.5
        let start = session?.startedAt ?? fallbackStart
        let end = session?.endedAt ?? session?.savedAt ?? fallbackEnd
        // 混合场次里有氧段有自己的消耗记录，从时长里扣掉，避免重复。
        let cardioSeconds = exercises.filter { $0.isCardioExercise || $0.isRunningExercise }
            .flatMap(\.sets).filter(\.validCompletion).reduce(0) { $0 + Double($1.durationSeconds ?? 0) }
        if let start, let end, end > start {
            let paused = session?.pausedSeconds(through: end) ?? 0
            let active = (end.timeIntervalSince(start) - paused - cardioSeconds) / 60
            if active >= 3 { minutes = min(active, Double(sets) * 8) }   // 忘记点结束时，不让时长无限拉长
        }
        minutes = max(5, min(180, minutes))

        // 强度：每分钟完成的组数 + 每分钟训练容量。
        let density = Double(sets) / minutes
        let volumeRate = volume / minutes
        var met: Double
        var intensity: String
        if density < 0.18 { met = 3.5; intensity = "轻松" }
        else if density < 0.32 { met = 5.0; intensity = "中等" }
        else { met = 6.0; intensity = "高强度" }
        if volumeRate > 250 { met += 0.5; if intensity == "中等" { intensity = "中高强度" } }
        met = min(met, 6.5)

        let kg = (bodyKG.flatMap { (30...250).contains($0) ? $0 : nil }) ?? 65
        let kcal = ((met - 1) * kg * minutes / 60 / 5).rounded() * 5
        guard kcal >= 5 else { return nil }
        return BojiStrengthEnergyEstimate(sessionID: sessionID, kcal: kcal, minutes: Int(minutes.rounded()), met: met, intensity: intensity)
    }

    // MARK: 是否已有设备实测

    /// Apple 健康里与这场训练时间重叠一半以上、且带消耗的设备训练（不含本 App 手机端写入的）。
    static func deviceMeasuredKcal(start: Date?, end: Date?, health: HealthDay?) -> Double? {
        guard let start, let end, end > start, let workouts = health?.workouts, !workouts.isEmpty else { return nil }
        let ownBundle = Bundle.main.bundleIdentifier ?? "com.bojiclub.app"
        let span = end.timeIntervalSince(start)
        let matches = workouts.filter { workout in
            guard workout.source.id != ownBundle, let kcal = workout.calories, kcal > 0 else { return false }
            let overlap = min(end, workout.end).timeIntervalSince(max(start, workout.start))
            return overlap > 0 && overlap >= 0.5 * min(span, workout.end.timeIntervalSince(workout.start))
        }
        let total = matches.compactMap(\.calories).reduce(0, +)
        return total > 0 ? total : nil
    }

    // MARK: 一天合计

    /// - Parameter written: 已把估算写入 Apple 健康的训练（这些已含在健康当日总数里，不再重复加）。
    static func day(log: DayLog, health: HealthDay?, bodyKG: Double?, written: Set<UUID>) -> BojiDayEnergy {
        var items: [BojiStrengthEnergyEstimate] = []
        if let sessions = log.workoutSessions, !sessions.isEmpty {
            for session in sessions where session.savedAt != nil && session.cancelledAt == nil {
                let exercises = log.exercises.filter { $0.workoutSessionID == session.id }
                guard var item = estimate(sessionID: session.id, exercises: exercises, session: session, bodyKG: bodyKG) else { continue }
                if session.importedHealthWorkoutID != nil {
                    // BUILD216：来自 Apple 健康导入的外部运动本身已计入 Apple 健康活动消耗，直接按实测标记，绝不重复叠加估算消耗。
                    item.source = .measured
                    item.measuredKcal = deviceMeasuredKcal(start: session.startedAt, end: session.endedAt ?? session.savedAt, health: health) ?? item.kcal
                } else if let measured = deviceMeasuredKcal(start: session.startedAt, end: session.endedAt ?? session.savedAt, health: health) {
                    item.source = .measured; item.measuredKcal = measured
                } else if written.contains(session.id) {
                    item.source = .written
                }
                items.append(item)
            }
        } else if log.workoutSavedAt != nil, let identity = log.exercises.first?.id,
                  var item = estimate(sessionID: identity, exercises: log.exercises, session: nil,
                                      fallbackStart: log.workoutStartedAt, fallbackEnd: log.workoutEndedAt ?? log.workoutSavedAt, bodyKG: bodyKG) {
            if let measured = deviceMeasuredKcal(start: log.workoutStartedAt, end: log.workoutEndedAt ?? log.workoutSavedAt, health: health) {
                item.source = .measured; item.measuredKcal = measured
            } else if written.contains(identity) { item.source = .written }
            items.append(item)
        }
        let healthKcal = health?.activeEnergy?.value
        let ownBundle = Bundle.main.bundleIdentifier ?? "com.bojiclub.app"
        let hasOwnWorkoutInHealth = health?.workouts.contains(where: { $0.source.id.hasPrefix(ownBundle) }) == true
        // 已写入健康但健康还没刷新到（或健康当日仅含晨起零星步数，尚未包含本次训练消耗）时，避免提前归零。
        let added = items.reduce(0.0) { sum, item in
            switch item.source {
            case .measured: return sum
            case .written:
                let reflected = hasOwnWorkoutInHealth || ((healthKcal ?? 0) >= item.kcal * 0.85)
                return reflected ? sum : sum + item.kcal
            case .estimated: return sum + item.kcal
            }
        }
        return BojiDayEnergy(healthKcal: healthKcal, addedEstimateKcal: added, sessions: items)
    }

    /// 当前登录账号（由 AppStore 在切换账号时设置），供没有 store 的统计函数使用。
    nonisolated(unsafe) static var activeOwner: Int?

    /// 已写入估算消耗的训练（按账号保存在本机）。
    static func writtenSessions(owner: Int?) -> Set<UUID> {
        guard let owner else { return [] }
        let raw = UserDefaults.standard.stringArray(forKey: "boji.health.energyWritten.\(owner)") ?? []
        return Set(raw.compactMap(UUID.init(uuidString:)))
    }
    static func markWritten(_ session: UUID, owner: Int?) {
        guard let owner else { return }
        var set = writtenSessions(owner: owner); set.insert(session)
        UserDefaults.standard.set(set.map(\.uuidString), forKey: "boji.health.energyWritten.\(owner)")
    }
}

@MainActor
extension AppStore {
    /// 当天活动能量：Apple 健康的数 + 健康里还没有的 App 力量训练估算。
    func dayActiveEnergy(on date: Date, health: HealthDay?) -> BojiDayEnergy {
        BojiStrengthEnergy.activeOwner = editingAccountID
        return BojiStrengthEnergy.day(log: log(for: date), health: health,
                                      bodyKG: effectiveWeightKilograms(for: date) ?? state.profile.weight,
                                      written: BojiStrengthEnergy.writtenSessions(owner: editingAccountID))
    }
}

import Foundation

/// 记录看板时间维度。
enum BojiTimeScope: String, CaseIterable, Identifiable {
    case day = "单日"
    case week = "本周"
    case month = "本月"
    case year = "本年"
    case custom = "区间"

    var id: String { rawValue }

    struct DateRange {
        let start: Date
        let end: Date
        let keys: [String]
        let dates: [Date]
        let label: String
    }

    func resolve(anchor: Date, customStart: Date, customEnd: Date) -> DateRange {
        let cal = ClubDates.calendar
        let anchorDay = cal.startOfDay(for: anchor)
        let start: Date
        let end: Date

        switch self {
        case .day:
            start = anchorDay
            end = anchorDay
        case .week:
            let weekday = cal.component(.weekday, from: anchorDay)
            // ISO Monday = 2 -> offset 0; Sunday = 1 -> offset -6
            let offsetFromMonday = (weekday + 5) % 7
            start = cal.date(byAdding: .day, value: -offsetFromMonday, to: anchorDay) ?? anchorDay
            end = cal.date(byAdding: .day, value: 6, to: start) ?? start
        case .month:
            let comps = cal.dateComponents([.year, .month], from: anchorDay)
            start = cal.date(from: comps) ?? anchorDay
            let nextMonth = cal.date(byAdding: .month, value: 1, to: start) ?? start
            end = cal.date(byAdding: .day, value: -1, to: nextMonth) ?? start
        case .year:
            let year = cal.component(.year, from: anchorDay)
            start = cal.date(from: DateComponents(year: year, month: 1, day: 1)) ?? anchorDay
            end = cal.date(from: DateComponents(year: year, month: 12, day: 31)) ?? anchorDay
        case .custom:
            let s = cal.startOfDay(for: customStart)
            let e = cal.startOfDay(for: customEnd)
            start = min(s, e)
            end = max(s, e)
        }

        var dates: [Date] = []
        var cursor = start
        while cursor <= end && dates.count < 400 {
            dates.append(cursor)
            guard let next = cal.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
        }
        let keys = dates.map(ClubDates.key)
        let label = Self.formatLabel(scope: self, start: start, end: end)
        return DateRange(start: start, end: end, keys: keys, dates: dates, label: label)
    }

    func shiftedAnchor(_ anchor: Date, by step: Int) -> Date {
        let cal = ClubDates.calendar
        switch self {
        case .day: return cal.date(byAdding: .day, value: step, to: anchor) ?? anchor
        case .week: return cal.date(byAdding: .day, value: step * 7, to: anchor) ?? anchor
        case .month: return cal.date(byAdding: .month, value: step, to: anchor) ?? anchor
        case .year: return cal.date(byAdding: .year, value: step, to: anchor) ?? anchor
        case .custom: return cal.date(byAdding: .day, value: step * 7, to: anchor) ?? anchor
        }
    }

    func canStepForward(from anchor: Date) -> Bool {
        let cal = ClubDates.calendar
        let today = cal.startOfDay(for: Date())
        let next = cal.startOfDay(for: shiftedAnchor(anchor, by: 1))
        switch self {
        case .day:
            return next <= today
        case .week, .month, .year:
            return resolve(anchor: next, customStart: today, customEnd: today).start <= today
        case .custom:
            return false
        }
    }

    private static func formatLabel(scope: BojiTimeScope, start: Date, end: Date) -> String {
        switch scope {
        case .day:
            let cal = ClubDates.calendar
            if cal.isDateInToday(start) { return "今天  \(ClubDates.label(start, format: "M月d日"))" }
            if cal.isDateInYesterday(start) { return "昨天  \(ClubDates.label(start, format: "M月d日"))" }
            return ClubDates.label(start, format: "M月d日 EEE")
        case .week:
            return "\(ClubDates.label(start, format: "M/d")) - \(ClubDates.label(end, format: "M/d"))"
        case .month:
            return ClubDates.label(start, format: "yyyy年M月")
        case .year:
            return ClubDates.label(start, format: "yyyy年")
        case .custom:
            return "\(ClubDates.label(start, format: "M/d")) - \(ClubDates.label(end, format: "M/d"))"
        }
    }
}

/// 训练期统计汇总（覆盖单日 / 本周 / 本月 / 本年 / 区间）。
struct BojiTrainingPeriodSummary {
    struct MuscleSlice: Identifiable {
        let muscle: String
        let sets: Int
        let volumeKG: Double
        let reps: Int
        var id: String { muscle }
    }

    struct ExercisePerformance: Identifiable {
        struct SessionEntry: Identifiable {
            let id = UUID()
            let date: Date
            let sets: Int
            let reps: Int
            let bestWeight: Double
            let volumeKG: Double
            let estimated1RM: Double?
        }

        let name: String
        let muscle: String
        let sets: Int
        let reps: Int
        let volumeKG: Double
        let bestWeight: Double
        let estimated1RM: Double?
        let isAllTimePR: Bool
        let history: [SessionEntry]
        /// v11 #15：单组最高次数（供自重动作在动作进步列表展示）与助力器械标记。
        var maxSetReps: Int = 0
        var isAssisted: Bool = false
        var id: String { "\(name)#\(muscle)" }
    }

    enum TrendMetric: String, CaseIterable, Identifiable {
        case volume = "容量"
        case sets = "组数"
        case duration = "时长"
        case sessions = "次数"
        var id: String { rawValue }
        var unit: String {
            switch self {
            case .volume: return "kg"
            case .sets: return "组"
            case .duration: return "分钟"
            case .sessions: return "次"
            }
        }
    }

    let trainingDays: Int
    let sessionCount: Int
    let totalVolumeKG: Double
    let totalDurationMinutes: Int
    let totalCardioMinutes: Int
    let totalDistanceKM: Double
    let totalFloors: Int
    let completedSets: Int
    let plannedSets: Int
    /// 组类型分布（只统计有效完成组；热身组也算完成组，但不计入训练量）。
    let warmupSets: Int
    let failureSets: Int
    let dropSets: Int
    let completionRate: Double
    let prCount: Int
    let streakWeeks: Int
    let muscles: [MuscleSlice]
    let exercises: [ExercisePerformance]

    private struct SessionSlice {
        let exercises: [Exercise]
        let workoutStartedAt: Date?
        let workoutEndedAt: Date?
        let pauseIntervals: [WorkoutPauseInterval]?
    }

    private static func netSessionMinutes(_ slice: SessionSlice) -> Double? {
        guard let s = slice.workoutStartedAt, let e = slice.workoutEndedAt, e > s else { return nil }
        let paused = WorkoutSession(
            id: UUID(),
            startedAt: s,
            endedAt: e,
            pauseIntervals: slice.pauseIntervals
        ).pausedSeconds(through: e)
        let activeSecs = max(0, e.timeIntervalSince(s) - paused)
        return min(activeSecs / 60.0, 360)
    }

    static func compute(state: SavedState, range: BojiTimeScope.DateRange) -> BojiTrainingPeriodSummary {
        let allTimeBest = computeAllTimeBestWeights(state: state)
        var trainingDays = 0
        var sessionCount = 0
        var totalVolume = 0.0
        var totalMinutes = 0.0
        var totalCardioSecs = 0
        var totalDistanceKM = 0.0
        var totalFloors = 0
        var completedSets = 0
        var plannedSets = 0
        var warmupSets = 0
        var failureSets = 0
        var dropSets = 0
        var muscleAccum: [String: (sets: Int, vol: Double, reps: Int)] = [:]
        var exAccum: [String: (name: String, muscle: String, sets: Int, reps: Int, vol: Double, best: Double, maxReps: Int, assisted: Bool, e1rm: Double?, history: [ExercisePerformance.SessionEntry])] = [:]

        for (index, key) in range.keys.enumerated() {
            let date = range.dates[index]
            guard let log = state.days[key] else { continue }
            let sessions = allSessions(for: log)
            var dayHadCompleted = false
            var dayHadSessionDuration = false
            var dayCardioSecs = 0

            for session in sessions {
                let setsDone = session.exercises.flatMap(\.sets).filter(\.validCompletion)
                let setsAll = session.exercises.flatMap(\.sets)
                plannedSets += setsAll.count
                if !setsDone.isEmpty {
                    dayHadCompleted = true
                    sessionCount += 1
                }
                completedSets += setsDone.count
                for set in setsDone {
                    switch set.setKind ?? .working {
                    case .warmup: warmupSets += 1
                    case .failure: failureSets += 1
                    case .dropSet: dropSets += 1
                    case .working: break
                    }
                }

                if let netMins = netSessionMinutes(session) {
                    totalMinutes += netMins
                    dayHadSessionDuration = true
                }

                for ex in session.exercises {
                    let doneSets = ex.sets.filter(\.validCompletion)
                    guard !doneSets.isEmpty else { continue }
                    let vol = doneSets.reduce(0.0) { $0 + ex.setVolume($1) }
                    let cardioSecs = doneSets.compactMap(\.durationSeconds).reduce(0, +)
                    let dist = doneSets.compactMap(\.distanceKM).reduce(0, +)
                    let fl = doneSets.compactMap(\.floors).reduce(0, +)
                    if ex.isCardioExercise || dist > 0 || fl > 0 {
                        totalCardioSecs += cardioSecs
                        dayCardioSecs += cardioSecs
                    }
                    totalDistanceKM += dist
                    totalFloors += fl
                    let workingDone = doneSets.filter { $0.setKind != .warmup }
                    let reps = doneSets.reduce(0) { $0 + $1.effectiveReps }
                    let bestW = workingDone.compactMap { $0.isTimedOrCardio ? nil : $0.effectiveWeight }.max() ?? 0
                    let e1rm = workingDone.compactMap { set -> Double? in
                        guard !set.isTimedOrCardio, set.effectiveWeight > 0, set.effectiveReps > 0 else { return nil }
                        let val = BojiPersonalRecords.e1rm(weight: set.effectiveWeight, reps: set.effectiveReps)
                        return val > 0 ? val : nil
                    }.max()
                    totalVolume += vol

                    let m = ex.muscle.isEmpty ? (ex.isCardioExercise ? "有氧" : "综合") : ex.muscle
                    // v28 P1-4：肌群热力图与首页严格统一，排除有氧动作与热身组，只统计力量正式组。
                    if !ex.isCardioExercise && !workingDone.isEmpty {
                        var prevM = muscleAccum[m] ?? (0, 0, 0)
                        prevM.sets += workingDone.count
                        prevM.vol += vol
                        prevM.reps += workingDone.reduce(0) { $0 + $1.effectiveReps }
                        muscleAccum[m] = prevM
                    }

                    // v11 #15：动作进步仅统计力量与徒手动作，彻底排除跑步机/有氧等器械（避免出现「跑步机 1组 · 0次 · 容量 0 kg」）。
                    if !ex.isCardioExercise {
                        let maxSingleSetReps = workingDone.compactMap { $0.isTimedOrCardio ? nil : $0.effectiveReps }.max()
                            ?? doneSets.compactMap { $0.isTimedOrCardio ? nil : $0.effectiveReps }.max() ?? 0
                        let isAssistedEx = ex.loadMode == .assisted
                        let exKey = "\(ex.displayName)#\(m)"
                        var prevE = exAccum[exKey] ?? (ex.displayName, m, 0, 0, 0, 0, 0, isAssistedEx, nil, [])
                        prevE.sets += doneSets.count
                        prevE.reps += reps
                        prevE.vol += vol
                        prevE.best = max(prevE.best, bestW)
                        prevE.maxReps = max(prevE.maxReps, maxSingleSetReps)
                        prevE.assisted = prevE.assisted || isAssistedEx
                        if !isAssistedEx, let e1rm { prevE.e1rm = max(prevE.e1rm ?? 0, e1rm) }
                        prevE.history.append(.init(date: date, sets: doneSets.count, reps: reps, bestWeight: bestW, volumeKG: vol, estimated1RM: isAssistedEx ? nil : e1rm))
                        exAccum[exKey] = prevE
                    }
                }
            }

            if !dayHadSessionDuration, dayCardioSecs > 0 {
                totalMinutes += Double(dayCardioSecs) / 60.0
                dayHadSessionDuration = true
            }
            if !dayHadSessionDuration, let workouts = log.health?.workouts, !workouts.isEmpty {
                let deviceMins = workouts.reduce(0.0) { $0 + $1.minutes }
                if deviceMins > 0 { totalMinutes += deviceMins }
            }
            if dayHadCompleted { trainingDays += 1 }
        }

        let resolvedTotalMinutes = max(Int(totalMinutes.rounded()), totalCardioSecs / 60)

        let muscles = muscleAccum.map { MuscleSlice(muscle: $0.key, sets: $0.value.sets, volumeKG: $0.value.vol, reps: $0.value.reps) }
            .sorted { $0.volumeKG == $1.volumeKG ? $0.sets > $1.sets : $0.volumeKG > $1.volumeKG }

        let exercises: [ExercisePerformance] = exAccum.values.map { item in
            let allTime = allTimeBest[bestWeightKey(name: item.name, muscle: item.muscle)] ?? 0
            // v11 #13/#15：助力器械不计负重 PR（配重越大越省力）。
            let isPR = !item.assisted && item.best > 0 && item.best + 0.01 >= allTime && allTime > 0
            return ExercisePerformance(
                name: item.name,
                muscle: item.muscle,
                sets: item.sets,
                reps: item.reps,
                volumeKG: item.vol,
                bestWeight: item.best,
                estimated1RM: item.e1rm,
                isAllTimePR: isPR,
                history: item.history.sorted { $0.date > $1.date },
                maxSetReps: item.maxReps,
                isAssisted: item.assisted
            )
        }.sorted { $0.volumeKG == $1.volumeKG ? $0.sets > $1.sets : $0.volumeKG > $1.volumeKG }

        let prCount = exercises.filter(\.isAllTimePR).count
        let rate = plannedSets > 0 ? Double(completedSets) / Double(plannedSets) : (completedSets > 0 ? 1.0 : 0.0)
        return BojiTrainingPeriodSummary(
            trainingDays: trainingDays,
            sessionCount: sessionCount,
            totalVolumeKG: totalVolume,
            totalDurationMinutes: resolvedTotalMinutes,
            totalCardioMinutes: totalCardioSecs / 60,
            totalDistanceKM: totalDistanceKM,
            totalFloors: totalFloors,
            completedSets: completedSets,
            plannedSets: plannedSets,
            warmupSets: warmupSets,
            failureSets: failureSets,
            dropSets: dropSets,
            completionRate: rate,
            prCount: prCount,
            streakWeeks: computeStreakWeeks(state: state),
            muscles: muscles,
            exercises: exercises
        )
    }

    static func series(state: SavedState, scope: BojiTimeScope, range: BojiTimeScope.DateRange, metric: TrendMetric) -> [BojiChartDatum] {
        let cal = ClubDates.calendar
        if scope == .day {
            // 单日模式下展示近7天趋势，当前选中日作为终点
            let end = range.end
            return (0..<7).reversed().map { offset in
                let d = cal.date(byAdding: .day, value: -offset, to: end) ?? end
                let key = ClubDates.key(d)
                let val = value(for: [key], state: state, metric: metric)
                return BojiChartDatum(date: d, label: ClubDates.label(d, format: "M/d"), value: val)
            }
        }
        if scope == .year || range.dates.count > 45 {
            // 按月聚合
            var buckets: [(label: String, date: Date, keys: [String])] = []
            var currentMonth: Int?
            var currentYear: Int?
            for (i, d) in range.dates.enumerated() {
                let y = cal.component(.year, from: d)
                let m = cal.component(.month, from: d)
                if y != currentYear || m != currentMonth {
                    currentYear = y; currentMonth = m
                    buckets.append(("\(m)月", d, [range.keys[i]]))
                } else {
                    buckets[buckets.count - 1].keys.append(range.keys[i])
                }
            }
            return buckets.map { bucket in
                BojiChartDatum(
                    date: bucket.date,
                    label: bucket.label,
                    value: value(for: bucket.keys, state: state, metric: metric)
                )
            }
        }
        // 本周 / 本月 / <=45天区间：按天展示
        return zip(range.dates, range.keys).map { date, key in
            BojiChartDatum(
                date: date,
                label: scope == .week ? ClubDates.label(date, format: "EEE") : ClubDates.label(date, format: "d"),
                value: value(for: [key], state: state, metric: metric)
            )
        }
    }

    private static func value(for keys: [String], state: SavedState, metric: TrendMetric) -> Double {
        var total = 0.0
        for key in keys {
            guard let log = state.days[key] else { continue }
            for session in allSessions(for: log) {
                let done = session.exercises.flatMap(\.sets).filter(\.validCompletion)
                switch metric {
                case .volume:
                    total += done.reduce(0.0) { $0 + ($1.durationSeconds == nil && $1.setKind != .warmup ? $1.weight * Double($1.reps) : 0) }
                case .sets:
                    total += Double(done.count)
                case .duration:
                    if let netMins = netSessionMinutes(session) {
                        total += netMins
                    } else {
                        let cardioSecs = session.exercises.filter(\.isCardioExercise)
                            .flatMap(\.sets)
                            .filter(\.validCompletion)
                            .compactMap(\.durationSeconds)
                            .reduce(0, +)
                        if cardioSecs > 0 { total += Double(cardioSecs) / 60.0 }
                    }
                case .sessions:
                    if !done.isEmpty { total += 1 }
                }
            }
            if metric == .duration, allSessions(for: log).allSatisfy({ $0.workoutEndedAt == nil }), let workouts = log.health?.workouts {
                total += workouts.reduce(0.0) { $0 + $1.minutes }
            }
        }
        return total
    }

    private static func allSessions(for log: DayLog) -> [SessionSlice] {
        // BUILD181：训练分析/趋势/历史最好统一用「已保存」口径（与 confirmedTraining 一致）。
        // 原来只过滤 cancelledAt，未点保存的场次也被算进统计，导致分析页与趋势页数字对不上。
        let activeSessions = (log.workoutSessions ?? []).filter { $0.cancelledAt == nil && $0.savedAt != nil }
        guard !activeSessions.isEmpty else {
            // 老数据没有分场次字段时，用 workoutSavedAt 判定是否已确认。
            guard log.workoutSavedAt != nil else { return [] }
            return [SessionSlice(exercises: log.exercises, workoutStartedAt: log.workoutStartedAt, workoutEndedAt: log.workoutEndedAt, pauseIntervals: nil)]
        }
        let allSessionIDs = Set((log.workoutSessions ?? []).map(\.id))
        var slices = activeSessions.map { session in
            SessionSlice(
                exercises: log.exercises.filter { $0.workoutSessionID == session.id },
                workoutStartedAt: session.startedAt,
                workoutEndedAt: session.endedAt,
                pauseIntervals: session.pauseIntervals
            )
        }
        // v28 P0-5：只收真正没有归属场次的旧孤儿动作（workoutSessionID == nil），绝不把已取消或未保存场次的动作当成孤儿计入！
        let orphans = log.exercises.filter { ex in
            guard let id = ex.workoutSessionID else { return log.workoutSavedAt != nil }
            return !allSessionIDs.contains(id) && log.workoutSavedAt != nil
        }
        if !orphans.isEmpty {
            slices.append(SessionSlice(exercises: orphans, workoutStartedAt: log.workoutStartedAt, workoutEndedAt: log.workoutEndedAt, pauseIntervals: nil))
        }
        return slices
    }

    private static func bestWeightKey(name: String, muscle: String) -> String {
        let normName = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normMuscle = muscle.isEmpty ? "综合" : muscle.trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(normName)#\(normMuscle)"
    }

    private static func computeAllTimeBestWeights(state: SavedState) -> [String: Double] {
        var result: [String: Double] = [:]
        for log in state.days.values {
            for session in allSessions(for: log) {
                for ex in session.exercises {
                    let k = bestWeightKey(name: ex.displayName, muscle: ex.muscle)
                    // 热身组不计入历史最佳（PR 基线），与训练量 / 1RM 口径一致。
                    let best = ex.sets.filter {
                        $0.validCompletion && !$0.isTimedOrCardio && $0.setKind != .warmup
                    }.map(\.effectiveWeight).max() ?? 0
                    if best > (result[k] ?? 0) { result[k] = best }
                }
            }
        }
        return result
    }

    private static func computeStreakWeeks(state: SavedState) -> Int {
        let iso = Calendar(identifier: .iso8601)
        let activeWeeks: Set<String> = Set(state.days.compactMap { key, log in
            guard allSessions(for: log).contains(where: { $0.exercises.flatMap(\.sets).contains(where: \.validCompletion) }),
                  let date = ClubDates.date(fromKey: key) else { return nil }
            let comps = iso.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
            return "\(comps.yearForWeekOfYear ?? 0)-W\(comps.weekOfYear ?? 0)"
        })
        guard !activeWeeks.isEmpty else { return 0 }
        var cursor = Date()
        var comps = iso.dateComponents([.yearForWeekOfYear, .weekOfYear], from: cursor)
        var token = "\(comps.yearForWeekOfYear ?? 0)-W\(comps.weekOfYear ?? 0)"
        if !activeWeeks.contains(token), let prev = iso.date(byAdding: .weekOfYear, value: -1, to: cursor) {
            cursor = prev
            comps = iso.dateComponents([.yearForWeekOfYear, .weekOfYear], from: cursor)
            token = "\(comps.yearForWeekOfYear ?? 0)-W\(comps.weekOfYear ?? 0)"
        }
        var streak = 0
        while activeWeeks.contains(token) {
            streak += 1
            guard let prev = iso.date(byAdding: .weekOfYear, value: -1, to: cursor) else { break }
            cursor = prev
            comps = iso.dateComponents([.yearForWeekOfYear, .weekOfYear], from: cursor)
            token = "\(comps.yearForWeekOfYear ?? 0)-W\(comps.weekOfYear ?? 0)"
        }
        return streak
    }
}

/// 饮食期统计汇总。
struct BojiDietPeriodSummary {
    let recordedDays: Int
    let mealCount: Int
    let avgCalories: Int
    let avgProtein: Double
    let avgCarbs: Double
    let avgFat: Double
    let adherenceRate: Double

    static func compute(state: SavedState, range: BojiTimeScope.DateRange) -> BojiDietPeriodSummary {
        var daysWithMeals = 0
        var mealCount = 0
        var sumCal = 0.0
        var sumP = 0.0
        var sumC = 0.0
        var sumF = 0.0
        var onTargetDays = 0

        for key in range.keys {
            // v28: Exclude nutritionKnown == false meals from daily average divisor so averages aren't diluted.
            guard let log = state.days[key], !log.knownMeals.isEmpty else { continue }
            daysWithMeals += 1
            mealCount += log.knownMeals.count
            let cal = log.calories
            sumCal += cal
            sumP += log.protein
            sumC += log.carbs
            sumF += log.fat
            var resolvedTarget = log.nutritionTarget ?? state.nutritionTarget ?? NutritionTarget.estimate(state.profile)
            if NutritionTarget.carbCyclingEnabled, resolvedTarget.generalGuidanceOnly != true {
                let isTrainingDay = log.exercises.contains { !$0.isCardioExercise }
                resolvedTarget = resolvedTarget.carbCycled(trainingDay: isTrainingDay)
            }
            let target = resolvedTarget.generalGuidanceOnly == true ? 0 : resolvedTarget.targetCaloriesMid
            if target > 0 && abs(cal - target) / target <= 0.15 {
                onTargetDays += 1
            }
        }
        let divisor = Double(max(1, daysWithMeals))
        return BojiDietPeriodSummary(
            recordedDays: daysWithMeals,
            mealCount: mealCount,
            avgCalories: daysWithMeals > 0 ? Int((sumCal / divisor).rounded()) : 0,
            avgProtein: daysWithMeals > 0 ? sumP / divisor : 0,
            avgCarbs: daysWithMeals > 0 ? sumC / divisor : 0,
            avgFat: daysWithMeals > 0 ? sumF / divisor : 0,
            adherenceRate: daysWithMeals > 0 ? Double(onTargetDays) / divisor : 0
        )
    }

    enum DietMetric: String, CaseIterable, Identifiable {
        case calories = "热量"
        case protein = "蛋白"
        case carbs = "碳水"
        case fat = "脂肪"
        var id: String { rawValue }
        var unit: String { self == .calories ? "kcal" : "g" }
    }

    struct MealCategoryCount: Identifiable {
        var id: String { category }
        let category: String
        let calories: Double
        let mealCount: Int
    }

    static func mealCategoryBreakdown(state: SavedState, range: BojiTimeScope.DateRange) -> [MealCategoryCount] {
        var map: [String: (cal: Double, count: Int)] = [:]
        for key in range.keys {
            guard let log = state.days[key] else { continue }
            for meal in log.meals {
                let rawCat = meal.category.trimmingCharacters(in: .whitespacesAndNewlines)
                let cat = rawCat.isEmpty ? "正餐" : rawCat
                let cur = map[cat] ?? (0, 0)
                map[cat] = (cur.cal + max(0, meal.calories), cur.count + 1)
            }
        }
        return map.map { MealCategoryCount(category: $0.key, calories: $0.value.cal, mealCount: $0.value.count) }
            .sorted { $0.calories > $1.calories }
    }

    static func calorieSeries(state: SavedState, scope: BojiTimeScope, range: BojiTimeScope.DateRange) -> [BojiChartDatum] {
        metricSeries(state: state, scope: scope, range: range, metric: .calories)
    }

    static func metricSeries(state: SavedState, scope: BojiTimeScope, range: BojiTimeScope.DateRange, metric: DietMetric) -> [BojiChartDatum] {
        func extract(_ log: DayLog?) -> Double {
            guard let log else { return 0 }
            switch metric {
            case .calories: return log.calories
            case .protein: return log.protein
            case .carbs: return log.carbs
            case .fat: return log.fat
            }
        }
        let cal = ClubDates.calendar
        if scope == .day {
            let end = range.end
            return (0..<7).reversed().map { offset in
                let d = cal.date(byAdding: .day, value: -offset, to: end) ?? end
                let key = ClubDates.key(d)
                return BojiChartDatum(date: d, label: ClubDates.label(d, format: "M/d"), value: extract(state.days[key]))
            }
        }
        if scope == .year || range.dates.count > 45 {
            var buckets: [(label: String, date: Date, keys: [String])] = []
            var curY: Int?; var curM: Int?
            for (i, d) in range.dates.enumerated() {
                let y = cal.component(.year, from: d); let m = cal.component(.month, from: d)
                if y != curY || m != curM { curY = y; curM = m; buckets.append(("\(m)月", d, [range.keys[i]])) }
                else { buckets[buckets.count - 1].keys.append(range.keys[i]) }
            }
            return buckets.map { b in
                let vals = b.keys.compactMap { k -> Double? in
                    guard let log = state.days[k], !log.meals.isEmpty else { return nil }
                    return extract(log)
                }
                let avg = vals.isEmpty ? 0 : vals.reduce(0, +) / Double(vals.count)
                return BojiChartDatum(date: b.date, label: b.label, value: avg)
            }
        }
        return zip(range.dates, range.keys).map { d, key in
            BojiChartDatum(date: d, label: scope == .week ? ClubDates.label(d, format: "EEE") : ClubDates.label(d, format: "d"), value: extract(state.days[key]))
        }
    }
}

/// 身体与 Apple 健康期统计汇总。
struct BojiBodyPeriodSummary {
    let latestWeightKG: Double?
    let weightDeltaKG: Double?
    let latestBodyFat: Double?
    let latestLeanBodyMassKG: Double?
    let latestBMI: Double?
    let latestWaistCM: Double?
    let heightCM: Double?
    let avgSteps: Int?
    let avgActiveCalories: Int?
    let avgBasalCalories: Int?
    let avgTDEE: Int?
    let avgSleepHours: Double?
    let sleepDeepMinutes: Double?
    let sleepCoreMinutes: Double?
    let sleepREMMinutes: Double?
    let avgRestingHR: Double?
    let latestHRV: Double?
    let latestVO2Max: Double?
    let latestSpO2: Double?
    let latestRespRate: Double?
    let latestHRRecovery: Double?
    let totalExerciseMinutes: Int?
    let totalDistanceKM: Double?
    let totalFlights: Int?
    let weightPoints: [BojiChartDatum]

    static func compute(state: SavedState, healthDays: [String: HealthDay], range: BojiTimeScope.DateRange) -> BojiBodyPeriodSummary {
        var weights: [(date: Date, key: String, kg: Double)] = []
        var fats: [Double] = []
        var leans: [Double] = []
        var bmis: [Double] = []
        var waists: [Double] = []
        var heights: [Double] = []
        var steps: [Double] = []
        var actives: [Double] = []
        var basals: [Double] = []
        var tdees: [Double] = []
        var sleeps: [Double] = []
        var deeps: [Double] = []
        var cores: [Double] = []
        var rems: [Double] = []
        var rhrs: [Double] = []
        var hrvs: [Double] = []
        var vo2s: [Double] = []
        var spo2s: [Double] = []
        var resps: [Double] = []
        var hrRecs: [Double] = []
        var exMins: [Double] = []
        var dists: [Double] = []
        var flights: [Double] = []

        // BUILD196 #1：体重统一走 BodyWeightResolver（实测优先，健康体重要 30 天内且和近期实测差距不大）。
        let weightReference = BodyWeightResolver.reference(days: state.days, through: range.end)
        for (idx, key) in range.keys.enumerated() {
            let d = range.dates[idx]
            let log = state.days[key]
            let hd = healthDays[key] ?? log?.health

            if let w = BodyWeightResolver.kilograms(log: log, health: hd, on: d, reference: weightReference) {
                weights.append((d, key, w))
            }
            // 体脂 / 腰围：手动记录优先，其次 Apple 健康。
            if let f = log?.bodyFatEntry?.bodyFatPercentage ?? hd?.bodyFatPercentage?.value ?? (range.keys.count == 1 ? hd?.recentBodyFatPercentage?.value : nil) { fats.append(f) }
            if let l = hd?.leanBodyMass?.value { leans.append(l) }
            if let b = hd?.bodyMassIndex?.value { bmis.append(b) }
            if let wc = log?.waistEntry?.waistCircumferenceCM ?? hd?.waistCircumference?.value ?? (range.keys.count == 1 ? hd?.recentWaistCircumference?.value : nil) { waists.append(wc) }
            if let h = hd?.height?.value { heights.append(h) }
            if let s = hd?.steps?.value { steps.append(s) }
            // BUILD178d：活动能量 = Apple 健康 + 健康里还没有的 App 力量训练估算（有手表实测的场次不重复加）。
            let strengthExtra: Double = log.map {
                BojiStrengthEnergy.day(log: $0, health: hd, bodyKG: $0.weighIn?.measuredKilograms ?? state.profile.weight,
                                       written: BojiStrengthEnergy.writtenSessions(owner: BojiStrengthEnergy.activeOwner)).addedEstimateKcal
            } ?? 0
            if let a = hd?.activeEnergy?.value { actives.append(a + strengthExtra) } else if strengthExtra > 0 { actives.append(strengthExtra) }
            if let b = hd?.basalEnergy?.value { basals.append(b) }
            if let t = hd?.totalEnergyBurned { tdees.append(t + strengthExtra) }
            if let sl = hd?.nightSleep?.value ?? hd?.sleep?.value { sleeps.append(sl) }
            if let dp = hd?.sleepDeepMinutes { deeps.append(dp) }
            if let cr = hd?.sleepCoreMinutes { cores.append(cr) }
            if let rm = hd?.sleepREMMinutes { rems.append(rm) }
            if let r = hd?.restingHeartRate?.value { rhrs.append(r) }
            if let hrv = hd?.hrvSDNN?.value { hrvs.append(hrv) }
            if let v = hd?.vo2Max?.value { vo2s.append(v) }
            if let o = hd?.oxygenSaturation?.value { spo2s.append(o) }
            if let rr = hd?.respiratoryRate?.value { resps.append(rr) }
            if let hrr = hd?.heartRateRecovery?.value { hrRecs.append(hrr) }
            if let em = hd?.exerciseMinutes?.value { exMins.append(em) }
            if let dk = hd?.distanceKM?.value { dists.append(dk) }
            if let fl = hd?.flightsClimbed?.value { flights.append(fl) }
        }

        // 单日无区间体重时，补一条近14天曲线方便查看趋势
        let chartWeights: [BojiChartDatum]
        if range.keys.count == 1 {
            let anchor = range.end
            let dates = (0..<14).reversed().compactMap { ClubDates.calendar.date(byAdding: .day, value: -$0, to: anchor) }
            chartWeights = BodyWeightResolver.series(state: state, healthDays: healthDays, dates: dates)
        } else {
            chartWeights = weights.map { BojiChartDatum(date: $0.date, label: ClubDates.label($0.date, format: "M/d"), value: $0.kg) }
        }

        let latestLoggedW = BodyWeightHistory.points(days: state.days, through: range.end, limit: 1).last?.kilograms
        let latestW = weights.last?.kg ?? chartWeights.last?.value ?? latestLoggedW
        let deltaW: Double?
        if chartWeights.count >= 2, let first = chartWeights.first?.value, let last = chartWeights.last?.value {
            deltaW = last - first
        } else {
            deltaW = nil
        }

        let resolvedHeight = heights.last ?? (state.profile.height > 50 ? state.profile.height : nil)
        let computedBMI: Double? = bmis.last ?? {
            guard let w = latestW, let h = resolvedHeight, h > 50 else { return nil }
            let m = h / 100.0
            return w / (m * m)
        }()

        func avg(_ arr: [Double]) -> Double? { arr.isEmpty ? nil : arr.reduce(0, +) / Double(arr.count) }

        return BojiBodyPeriodSummary(
            latestWeightKG: latestW,
            weightDeltaKG: deltaW,
            latestBodyFat: fats.last,
            latestLeanBodyMassKG: leans.last,
            latestBMI: computedBMI,
            latestWaistCM: waists.last,
            heightCM: resolvedHeight,
            avgSteps: avg(steps).map { Int($0.rounded()) },
            avgActiveCalories: avg(actives).map { Int($0.rounded()) },
            avgBasalCalories: avg(basals).map { Int($0.rounded()) },
            avgTDEE: avg(tdees).map { Int($0.rounded()) },
            avgSleepHours: avg(sleeps),
            sleepDeepMinutes: avg(deeps),
            sleepCoreMinutes: avg(cores),
            sleepREMMinutes: avg(rems),
            avgRestingHR: avg(rhrs),
            latestHRV: hrvs.last,
            latestVO2Max: vo2s.last,
            latestSpO2: spo2s.last,
            latestRespRate: resps.last,
            latestHRRecovery: hrRecs.last,
            totalExerciseMinutes: exMins.isEmpty ? nil : Int(exMins.reduce(0, +).rounded()),
            totalDistanceKM: dists.isEmpty ? nil : dists.reduce(0, +),
            totalFlights: flights.isEmpty ? nil : Int(flights.reduce(0, +).rounded()),
            weightPoints: chartWeights
        )
    }
}

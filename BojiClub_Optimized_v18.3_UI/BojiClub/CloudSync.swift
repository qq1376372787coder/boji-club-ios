import Foundation
import Combine
import CryptoKit

@MainActor
final class CloudSyncStatusMonitor: ObservableObject {
    @Published var status: CloudSyncStatus = .idle
}

enum CloudSyncStatus: Equatable {
    case idle, pending, syncing, synced(Date), waiting, waitingService, failed(String)

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    var label: String {
        switch self {
        case .idle: return "已保存在本机，等待同步"
        case .pending: return "记录已保存在本机，等待同步"
        case .syncing: return "正在同步云端记录…"
        case .synced(let date):
            return "已同步  \(Self.timeFormatter.string(from: date))"
        case .waiting: return "离线记录已保留，联网后自动同步"
        case .waitingService: return "云端繁忙，正在等待自动同步"
        case .failed(let reason): return reason.isEmpty ? "同步失败，记录已保存在本机" : "同步失败：\(reason)"
        }
    }
}

struct CloudState: Codable {
    var version = 1
    var emptySessionDeletionVersion: Int? = 1
    var experienceVersion: Int? = 1
    var customExerciseVersion: Int? = 1
    var recordIntegrityVersion: Int? = 1
    var customExercises: [CustomExercise]? = nil
    var deletedCustomExerciseIDs: [String]? = nil
    var days: [String: DayLog]
    var profile: MemberProfile
    var drafts: [PostDraft]
    var importedPlan: String
    var appliedAIJobs: [String]?
    var deletedExerciseIDs: [String]?
    var deletedMealIDs: [String]?
    var deletedMediaIDs: [String]?
    var deletedAIJobIDs: [String]?
    var nutritionTarget: NutritionTarget?
    var aiJobs: [AILocalJob]?
    var actionStates: [ClubActionRecord]? = nil
    var planDrafts: [ManualPlanDraft]? = nil
    var planTemplates: [ManualPlanTemplate]? = nil
    var deletedPlanDraftIDs: [String]? = nil
    var deletedPlanTemplateIDs: [String]? = nil
    var syncSchemaVersion: Int? = 2

    /// includeHealth：云端 AI 已同意时，把 Apple 健康汇总一并同步，自动日报 / 周报才读得到。
    init(_ state: SavedState, aiJobs: [AILocalJob] = [], includeHealth: Bool = false) {
        customExercises = state.customExercises
        deletedCustomExerciseIDs = state.deletedCustomExerciseIDs
        days = state.days.mapValues { $0.reportLog(includeHealth: includeHealth) }
        profile = state.profile
        nutritionTarget = state.nutritionTarget
        drafts = state.drafts
        importedPlan = state.importedPlan
        appliedAIJobs = state.appliedAIJobs
        deletedExerciseIDs = state.deletedExerciseIDs
        deletedMealIDs = state.deletedMealIDs
        deletedMediaIDs = state.deletedMediaIDs
        deletedAIJobIDs = state.deletedAIJobIDs
        actionStates = state.actionStates
        planDrafts = state.planDrafts
        planTemplates = state.planTemplates
        deletedPlanDraftIDs = state.deletedPlanDraftIDs
        deletedPlanTemplateIDs = state.deletedPlanTemplateIDs
        syncSchemaVersion = state.syncSchemaVersion ?? 2
        self.aiJobs = aiJobs
    }

    func savedState() -> SavedState {
        var value = SavedState(version: 1, days: days, profile: profile, drafts: drafts, importedPlan: importedPlan, appliedAIJobs: appliedAIJobs, deletedExerciseIDs: deletedExerciseIDs, deletedMealIDs: deletedMealIDs, deletedMediaIDs: deletedMediaIDs, deletedAIJobIDs: deletedAIJobIDs, nutritionTarget: nutritionTarget, customExercises: customExercises, deletedCustomExerciseIDs: deletedCustomExerciseIDs)
        value.actionStates = actionStates
        value.planDrafts = planDrafts
        value.planTemplates = planTemplates
        value.deletedPlanDraftIDs = deletedPlanDraftIDs
        value.deletedPlanTemplateIDs = deletedPlanTemplateIDs
        value.syncSchemaVersion = syncSchemaVersion ?? 2
        return value
    }
}

struct CloudStateEnvelope: Codable {
    let revision: Int
    let state: CloudState?
    var unchanged: Bool?
    var media_cleanup_pending: Int?
    init(revision: Int, state: CloudState?, unchanged: Bool? = nil, media_cleanup_pending: Int? = nil) {
        self.revision = revision; self.state = state; self.unchanged = unchanged; self.media_cleanup_pending = media_cleanup_pending
    }
}

struct CloudErrorEnvelope: Decodable {
    let error: String
}

struct LocalSyncEnvelope: Codable {
    var state: SavedState
    var base: CloudState?
    var cloudRevision: Int? = nil
    var journalSequence: Int? = nil
}

// Compare against the last cloud snapshot, so unchanged stale local values cannot
// overwrite edits made on another device. Concurrent edits of one field keep local.
enum CloudMerge {
    private static func makeCanonicalEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return encoder
    }

    private static func dayBytes(_ day: DayLog?, using encoder: JSONEncoder) throws -> Data? {
        guard let day else { return nil }
        return try encoder.encode(day)
    }

    static func merge(local: CloudState, remote: CloudState, base: CloudState?) throws -> CloudState {
        // 性能优化：按日快速路径（线程安全，每次调用独占一个本地 encoder/decoder）。
        // 99% 历史日未发生双端并发冲突，直接走字节比对透传，
        // 只对真正存在双端分歧的极少数日期执行 JSONValue 三方 AST 合并与重建，大幅降低同步 CPU 与内存峰值。
        let canonicalEncoder = makeCanonicalEncoder()
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        let allDayKeys = Set(local.days.keys).union(remote.days.keys).union(base?.days.keys.map { $0 } ?? [])
        var fastDays: [String: DayLog] = [:]
        var conflictKeys: Set<String> = []
        fastDays.reserveCapacity(allDayKeys.count)
        for key in allDayKeys {
            let lDay = local.days[key]
            let rDay = remote.days[key]
            let bDay = base?.days[key]
            let lData = try dayBytes(lDay, using: canonicalEncoder)
            let rData = try dayBytes(rDay, using: canonicalEncoder)
            if lData == rData {
                if let lDay { fastDays[key] = lDay }
                continue
            }
            if base != nil {
                let bData = try dayBytes(bDay, using: canonicalEncoder)
                if lData == bData {
                    if let rDay { fastDays[key] = rDay }
                    continue
                }
                if rData == bData {
                    if let lDay { fastDays[key] = lDay }
                    continue
                }
            }
            conflictKeys.insert(key)
        }

        var slimLocal = local
        slimLocal.days = conflictKeys.isEmpty ? [:] : local.days.filter { conflictKeys.contains($0.key) }
        var slimRemote = remote
        slimRemote.days = conflictKeys.isEmpty ? [:] : remote.days.filter { conflictKeys.contains($0.key) }
        var slimBase = base
        if slimBase != nil {
            slimBase?.days = conflictKeys.isEmpty ? [:] : (base?.days.filter { conflictKeys.contains($0.key) } ?? [:])
        }

        let localValue = try JSONValue.encode(slimLocal)
        let remoteValue = try JSONValue.encode(slimRemote)
        let baseValue = try slimBase.map { try JSONValue.encode($0) }
        let combined = mergeValue(localValue, remoteValue, baseValue) ?? remoteValue
        var result = try decoder.decode(CloudState.self, from: encoder.encode(combined))
        for (key, day) in fastDays {
            result.days[key] = day
        }
        // 旧客户端可能回传整日但缺少新字段，不能据此删除饮水。
        let dietKeys = Set(local.days.keys).union(remote.days.keys).union(base?.days.keys.map { $0 } ?? [])
        for key in dietKeys {
            let candidates = [local.days[key]?.diet218, remote.days[key]?.diet218, base?.days[key]?.diet218]
            guard candidates.contains(where: { $0 != nil }) else { continue }
            if let merged = DietDay218.merged(candidates, key: key) {
                result.days[key, default: DayLog()].diet218 = merged
            } else { result.days[key]?.diet218 = nil }
        }
        let deletedCustom = Set((result.deletedCustomExerciseIDs ?? []).map { $0.uppercased() })
        result.customExercises?.removeAll { deletedCustom.contains($0.id.uuidString.uppercased()) }
        let deletedExercises = Set((result.deletedExerciseIDs ?? []).map { $0.uppercased() })
        let deletedMeals = Set((result.deletedMealIDs ?? []).map { $0.uppercased() })
        for date in Array(result.days.keys) {
            result.days[date]?.exercises.removeAll { deletedExercises.contains($0.id.uuidString.uppercased()) }
            result.days[date]?.meals.removeAll { deletedMeals.contains($0.id.uuidString) }
            if var day = result.days[date] {
                for index in day.exercises.indices {
                    let deleted = Set((day.exercises[index].deletedSetIDs ?? []).map { $0.uppercased() })
                    day.exercises[index].sets.removeAll { deleted.contains($0.id.uuidString) }
                }
                if day.bodyMeasurements != nil || !(day.deletedBodyMeasurementIDs ?? []).isEmpty {
                    let deletedBody = Set((day.deletedBodyMeasurementIDs ?? []).map { $0.lowercased() })
                    day.bodyMeasurements?.removeAll { entry in
                        let resolvedID = (entry.id ?? BodyMeasurementIdentity.legacy(entry, date: date)).uuidString.lowercased()
                        return deletedBody.contains(resolvedID)
                    }
                    if let bodyMeasurements = day.bodyMeasurements {
                        day.bodyWeight = bodyMeasurements.sorted { ($0.recordedAt ?? $0.updatedAt) < ($1.recordedAt ?? $1.updatedAt) }.last
                    }
                }
                // A filename without a remote ID is meaningful only on its own device.
                let localMeals: [UUID: Meal] = Dictionary(local.days[date]?.meals.map { ($0.id, $0) } ?? [], uniquingKeysWith: { first, _ in first })
                for index in day.meals.indices where day.meals[index].photoRemoteID == nil {
                    day.meals[index].photoFilename = localMeals[day.meals[index].id]?.photoFilename
                }
                if day.completedSets == 0 { day.linkedDeviceWorkoutID = nil }
                if let linked = day.linkedDeviceWorkoutID,
                   day.workoutSessions?.contains(where: { $0.importedHealthWorkoutID == linked }) != true,
                   day.health?.workouts.contains(where: { $0.id == linked }) != true {
                    day.linkedDeviceWorkoutID = nil
                }
                // A deleted session stays deleted, including one that already had sets.
                // A newer session id from another device can still merge in below.
                let deletedSessionIDs = Set((day.deletedWorkoutSessionIDs ?? []).map { $0.lowercased() })
                if !deletedSessionIDs.isEmpty {
                    day.workoutSessions?.removeAll { deletedSessionIDs.contains($0.id.uuidString.lowercased()) }
                    day.exercises.removeAll { exercise in
                        guard let sessionID = exercise.workoutSessionID else { return false }
                        return deletedSessionIDs.contains(sessionID.uuidString.lowercased())
                    }
                }
                for source in [local.days[date], remote.days[date]].compactMap({ $0 }) {
                    for session in source.workoutSessions ?? [] where day.workoutSessions?.contains(where: { $0.id == session.id }) != true {
                        if deletedSessionIDs.contains(session.id.uuidString.lowercased()) { continue }
                        if !EmptyWorkoutSessionRules.canRemove(session.id, from: source) {
                            day.workoutSessions = (day.workoutSessions ?? []) + [session]
                        }
                    }
                }
                if let activeID = day.activeWorkoutSessionID,
                   day.workoutSessions?.contains(where: { $0.id == activeID }) != true {
                    day.activeWorkoutSessionID = day.workoutSessions?.last?.id
                }
                // R01: Mutually exclusive schedule replacement resolution.
                // When both devices replaced an unstarted schedule from base with disjoint sets of movements,
                // do not union them into a dual schedule; retain local replacement to avoid double training.
                if let baseDay = base?.days[date], let localDay = local.days[date], let remoteDay = remote.days[date] {
                    let baseUnstarted = (baseDay.workoutStartedAt == nil && baseDay.completedSets == 0 && baseDay.workoutSavedAt == nil)
                    let localUnstarted = (localDay.workoutStartedAt == nil && localDay.completedSets == 0 && localDay.workoutSavedAt == nil)
                    let remoteUnstarted = (remoteDay.workoutStartedAt == nil && remoteDay.completedSets == 0 && remoteDay.workoutSavedAt == nil)
                    if baseUnstarted && localUnstarted && remoteUnstarted && !baseDay.exercises.isEmpty {
                        let baseIDs = Set(baseDay.exercises.map(\.id))
                        let localIDs = Set(localDay.exercises.map(\.id))
                        let remoteIDs = Set(remoteDay.exercises.map(\.id))
                        let localReplaced = localIDs.isDisjoint(with: baseIDs) && !localIDs.isEmpty
                        let remoteReplaced = remoteIDs.isDisjoint(with: baseIDs) && !remoteIDs.isEmpty
                        if localReplaced && remoteReplaced && localIDs.isDisjoint(with: remoteIDs) {
                            day.exercises = localDay.exercises
                            if let localSessions = localDay.workoutSessions, !localSessions.isEmpty {
                                let keptIDs = Set(localSessions.map { $0.id.uuidString.lowercased() })
                                let droppedRemoteIDs = (remoteDay.workoutSessions ?? [])
                                    .map { $0.id.uuidString.lowercased() }
                                    .filter { !keptIDs.contains($0) }
                                if !droppedRemoteIDs.isEmpty {
                                    day.deletedWorkoutSessionIDs = Array(Set((day.deletedWorkoutSessionIDs ?? []) + droppedRemoteIDs)).sorted()
                                }
                                day.workoutSessions = localSessions
                            }
                        }
                    }
                }
                TrainingExecutionCapture.reconcile(&day, base: base?.days[date], local: local.days[date], remote: remote.days[date])
                PlanManagementRules.restoreConcurrentExecution(&day, sources: [local.days[date], remote.days[date]].compactMap { $0 })
                day.exercises.removeAll { deletedExercises.contains($0.id.uuidString.uppercased()) }
                let latestTrainingActivity: (DayLog?) -> Date = { candidate in
                    guard let candidate else { return .distantPast }
                    var latest = candidate.workoutSavedAt ?? candidate.workoutEndedAt ?? candidate.workoutStartedAt ?? .distantPast
                    for session in candidate.workoutSessions ?? [] {
                        for stamp in [session.savedAt, session.endedAt, session.startedAt].compactMap({ $0 }) {
                            if stamp > latest { latest = stamp }
                        }
                    }
                    return latest
                }
                let baseCleared = base?.days[date]?.trainingClearedAt ?? .distantPast
                let localCleared = local.days[date]?.trainingClearedAt
                let remoteCleared = remote.days[date]?.trainingClearedAt
                let applyClear: (DayLog, Date) -> Void = { sourceDay, cleared in
                    let keptIDs = Set((sourceDay.workoutSessions ?? []).map { $0.id.uuidString.lowercased() })
                    let otherSessionIDs = ((local.days[date]?.workoutSessions ?? []) + (remote.days[date]?.workoutSessions ?? []))
                        .map { $0.id.uuidString.lowercased() }
                        .filter { !keptIDs.contains($0) }
                    let mergedTombstones = Array(Set((day.deletedWorkoutSessionIDs ?? []) + (sourceDay.deletedWorkoutSessionIDs ?? []) + otherSessionIDs)).sorted()
                    day.exercises = sourceDay.exercises
                    day.workoutSessions = sourceDay.workoutSessions
                    day.deletedWorkoutSessionIDs = mergedTombstones.isEmpty ? nil : mergedTombstones
                    day.planCycle = sourceDay.planCycle
                    day.activeWorkoutSessionID = sourceDay.activeWorkoutSessionID
                    day.workoutStartedAt = sourceDay.workoutStartedAt
                    day.workoutEndedAt = sourceDay.workoutEndedAt
                    day.workoutSavedAt = sourceDay.workoutSavedAt
                    day.workoutTitle = sourceDay.workoutTitle
                    day.linkedDeviceWorkoutID = sourceDay.linkedDeviceWorkoutID
                    day.trainingClearedAt = cleared
                }
                if let lCleared = localCleared,
                   lCleared > baseCleared,
                   lCleared >= (remoteCleared ?? .distantPast),
                   lCleared > latestTrainingActivity(remote.days[date]),
                   let localDay = local.days[date] {
                    applyClear(localDay, lCleared)
                } else if let rCleared = remoteCleared,
                          rCleared > baseCleared,
                          rCleared > (localCleared ?? .distantPast),
                          rCleared > latestTrainingActivity(local.days[date]),
                          let remoteDay = remote.days[date] {
                    applyClear(remoteDay, rCleared)
                }
                PlanManagementRules.reconcile(&day)
                result.days[date] = day
                if day.workoutSessions?.isEmpty == false {
                    WorkoutSessions.restoreActiveFields(&day)
                    WorkoutSessions.synchronize(&day)
                }
                try RecordIntegrity.validateConfirmation(&day, local: local.days[date], remote: remote.days[date])
                // Concurrent new reports can have different IDs. Retain both observations,
                // including the former latest; explicit tombstones decide deletion.
                day.weeklyReviewHistory = (day.weeklyReviewHistory ?? []) +
                    (local.days[date]?.weeklyReviews ?? []) + (remote.days[date]?.weeklyReviews ?? [])
                WeeklyVersions.reconcile(&day)
                PlanManagementRules.reconcile(&day)
                result.days[date] = day
            }
        }
        let archivedJobs = Set(result.deletedAIJobIDs ?? [])
        result.aiJobs?.removeAll { archivedJobs.contains($0.id) }
        MealPlacement.reconcile(days: &result.days, base: base?.days ?? [:])
        return result
    }

    static func conflictCount(local: CloudState, remote: CloudState, base: CloudState?) throws -> Int {
        guard let base else { return 0 }
        let canonicalEncoder = makeCanonicalEncoder()
        let allDayKeys = Set(local.days.keys).union(remote.days.keys).union(base.days.keys)
        var conflictKeys: Set<String> = []
        for key in allDayKeys {
            let lData = try dayBytes(local.days[key], using: canonicalEncoder)
            let rData = try dayBytes(remote.days[key], using: canonicalEncoder)
            if lData == rData { continue }
            let bData = try dayBytes(base.days[key], using: canonicalEncoder)
            if lData == bData || rData == bData { continue }
            conflictKeys.insert(key)
        }
        var slimLocal = local
        slimLocal.days = conflictKeys.isEmpty ? [:] : local.days.filter { conflictKeys.contains($0.key) }
        var slimRemote = remote
        slimRemote.days = conflictKeys.isEmpty ? [:] : remote.days.filter { conflictKeys.contains($0.key) }
        var slimBase = base
        slimBase.days = conflictKeys.isEmpty ? [:] : base.days.filter { conflictKeys.contains($0.key) }

        func count(_ l: JSONValue?, _ r: JSONValue?, _ b: JSONValue?, key: String = "") -> Int {
            if l == r || l == b || r == b || key.hasPrefix("deleted") || key == "appliedAIJobs" || key == "aiJobs" { return 0 }
            if case .object(let left)? = l, case .object(let right)? = r {
                let baseline: [String: JSONValue]; if case .object(let value)? = b { baseline = value } else { baseline = [:] }
                return Set(left.keys).union(right.keys).reduce(0) { $0 + count(left[$1], right[$1], baseline[$1], key: $1) }
            }
            if ["exercises","sets","meals","drafts","workoutSessions","customExercises"].contains(key), case .array(let left)? = l, case .array(let right)? = r {
                let baseline: [JSONValue]; if case .array(let value)? = b { baseline = value } else { baseline = [] }
                let lm = indexed(left), rm = indexed(right), bm = indexed(baseline)
                return Set(lm.keys).union(rm.keys).reduce(0) { $0 + count(lm[$1],rm[$1],bm[$1]) }
            }
            return 1
        }
        return count(try JSONValue.encode(slimLocal), try JSONValue.encode(slimRemote), try JSONValue.encode(slimBase))
    }

    static func same<T: Encodable>(_ left: T, _ right: T) throws -> Bool {
        try JSONValue.encode(left) == JSONValue.encode(right)
    }

    private static func mergeValue(_ local: JSONValue?, _ remote: JSONValue?, _ base: JSONValue?, key: String = "") -> JSONValue? {
        if key == "coach" {
            // A finished task's response is immutable. Old readers omit this field.
            if let base { return base }
            return remote ?? local
        }
        if ["planActions", "goalVersions", "planVersions", "insightEvents", "insightFeedback", "planShifts", "phaseReports"].contains(key) {
            func values(_ item: JSONValue?) -> [JSONValue] { if case .array(let items)? = item { return items }; return [] }
            var records: [String: JSONValue] = [:]
            for value in values(base) + values(remote) + values(local) {
                guard let id = id(value)?.lowercased() else { continue }
                if records[id] == nil { records[id] = value; continue }
                // 顺延记录不可变；新版本补充的可选溯源字段（sourceCycles/effectScope/reason）
                // 不应因为基线里已有同 ID 的旧记录而丢失。
                if key == "planShifts", case .object(var existing)? = records[id], case .object(let incoming) = value {
                    for (field, fieldValue) in incoming where existing[field] == nil { existing[field] = fieldValue }
                    records[id] = .object(existing)
                }
            }
            return records.isEmpty && local == nil && remote == nil && base == nil ? nil : .array(records.keys.sorted().compactMap { records[$0] })
        }
        // 行动状态与计划草稿/模板会变化：同 ID 取 updatedAt 最新的一条（现有可靠冲突机制——
        // 同一观察取最新，不冻结首次状态、不丢最新稿）。
        if ["bodyMeasurements", "actionStates", "planDrafts", "planTemplates"].contains(key) {
            func values(_ item: JSONValue?) -> [JSONValue] { if case .array(let items)? = item { return items }; return [] }
            func stamp(_ value: JSONValue) -> Double {
                if case .object(let o) = value, case .number(let t)? = o["updatedAt"] { return t }
                return -1
            }
            var records: [String: JSONValue] = [:]
            for value in values(base) + values(remote) + values(local) {
                guard let id = id(value)?.lowercased() else { continue }
                if let existing = records[id], stamp(existing) >= stamp(value) { continue }
                records[id] = value
            }
            return records.isEmpty && local == nil && remote == nil && base == nil ? nil : .array(records.keys.sorted().compactMap { records[$0] })
        }
        let unions = ["appliedAIJobs", "deletedExerciseIDs", "deletedMealIDs", "deletedMediaIDs", "deletedAIJobIDs", "deletedSetIDs", "deletedCustomExerciseIDs", "deletedWeeklyReviewIDs", "deletedPlanDraftIDs", "deletedPlanTemplateIDs", "deletedBodyMeasurementIDs", "deletedWorkoutSessionIDs"]
        if unions.contains(key) {
            let l = strings(local); let r = strings(remote)
            return .array(Array(Set(l + r)).sorted().map { .string($0) })
        }
        // Never let a one-sided edit or an old client's omission rewrite a committed start target.
        if key == "executionBaseline" {
            if let base, case .object = base { return base }
            if case .object(let l)? = local, case .object(let r)? = remote {
                if case .number(let lt)? = l["capturedAt"], case .number(let rt)? = r["capturedAt"] { return lt <= rt ? local : remote }
            }
            return local ?? remote
        }
        if local == remote { return local }
        if local == base { return remote }
        if remote == base { return local }
        // Health summaries are indivisible observations, never merge metric fragments.
        if ["health", "weeklyReview", "bodyWeight", "mealCompletion", "planCycle", "nutritionTarget"].contains(key), case .object(let l)? = local, case .object(let r)? = remote {
            let lt: Double? = if case .number(let n)? = l["updatedAt"] { n } else { nil }
            let rt: Double? = if case .number(let n)? = r["updatedAt"] { n } else { nil }
            if let lt, let rt { return lt >= rt ? local : remote }
            if lt != nil { return local }
            if rt != nil { return remote }
            return local
        }
        if case .object(let l)? = local, case .object(let r)? = remote, l["unit"] != nil, r["unit"] != nil, l["updatedAt"] != nil, r["updatedAt"] != nil {
            if case .number(let lt)? = l["updatedAt"], case .number(let rt)? = r["updatedAt"] { return lt >= rt ? local : remote }
            return local
        }
        if case .object(let l)? = local, case .object(let r)? = remote, l["survey"] != nil, r["survey"] != nil {
            if case .number(let lt)? = l["updatedAt"], case .number(let rt)? = r["updatedAt"] { return lt >= rt ? local : remote }
            return local
        }
        if case .object(let l)? = local, case .object(let r)? = remote {
            let b: [String: JSONValue]
            if case .object(let values)? = base { b = values } else { b = [:] }
            var output: [String: JSONValue] = [:]
            for field in Set(l.keys).union(r.keys).union(b.keys) {
                output[field] = mergeValue(l[field], r[field], b[field], key: field)
            }
            // An avatar choice is one observation. Do not combine a new
            // default avatar with an old uploaded photo from another device.
            if l["nickname"] != nil && r["nickname"] != nil {
                let avatarKeys = ["avatarID", "avatarImage", "identityVersion"]
                let source = avatarKeys.allSatisfy { l[$0] == b[$0] } ? r : l
                for field in avatarKeys { output[field] = source[field] }
            }
            // Keep the same nutrition conflict policy as the meal editor.
            if l["category"] != nil, l["calories"] != nil {
                // Known/unknown belongs to the same observation as its nutrient values.
                let structureKeys = ["components", "consumedFraction", "nutritionKnown"]
                let nutritionKeys = structureKeys + ["calories", "protein", "carbs", "fat"]
                let source = MealNutritionMerge.nutritionSource(
                    editedStructureChanged: structureKeys.contains { l[$0] != b[$0] },
                    currentStructureChanged: structureKeys.contains { r[$0] != b[$0] },
                    editedNutritionChanged: nutritionKeys.contains { l[$0] != b[$0] })
                switch source {
                case .edited: for field in nutritionKeys { output[field] = l[field] }
                case .current: for field in nutritionKeys { output[field] = r[field] }
                case .independent: break
                }
                let placementKeys = ["placementConfirmedAt", "placementConflictDates"]
                let placementSource = placementKeys.allSatisfy { l[$0] == b[$0] } ? r : l
                for field in placementKeys { output[field] = placementSource[field] }
            }
            return .object(output)
        }
        if ["exercises", "sets", "meals", "drafts", "aiJobs", "workoutSessions", "customExercises", "weeklyReviewHistory"].contains(key),
           case .array(let l)? = local, case .array(let r)? = remote {
            let b: [JSONValue]
            if case .array(let values)? = base { b = values } else { b = [] }
            let lm = indexed(l), rm = indexed(r), bm = indexed(b)
            var seen = Set<String>()
            let order = (r + l + b).compactMap(id).filter { seen.insert($0).inserted }
            return .array(order.compactMap { mergeValue(lm[$0], rm[$0], bm[$0]) })
        }
        // Deletion wins when the record was present at the common baseline.
        if base != nil && (local == nil || remote == nil) { return nil }
        return local ?? remote
    }

    private static func id(_ value: JSONValue) -> String? {
        guard case .object(let fields) = value else { return nil }
        return fields["id"]?.string
    }
    private static func indexed(_ values: [JSONValue]) -> [String: JSONValue] {
        var result: [String: JSONValue] = [:]
        for value in values { if let key = id(value) { result[key] = value } }
        return result
    }
    private static func strings(_ value: JSONValue?) -> [String] {
        guard case .array(let values)? = value else { return [] }
        return values.compactMap(\.string)
    }
}

enum CloudSyncError: LocalizedError {
    case message(String), busy(String)
    case incompletePartition
    var errorDescription: String? {
        switch self {
        case .message(let text), .busy(let text): return text
        case .incompletePartition: return "云端资料重新读取后仍不完整，本机记录已保留。"
        }
    }
}

@MainActor
final class CloudPartitionCache {
    var hashes: [String: String] = [:]
    var values: [String: JSONValue] = [:]
}

enum CloudPartitionUnits {
    static func jobKey(_ id: String) -> String {
        "j/" + SHA256.hash(data: Data(id.lowercased().utf8)).map { String(format: "%02x", $0) }.joined()
    }
    static func split(_ state: CloudState) throws -> [String: JSONValue] {
        guard case .object(var meta) = try JSONValue.encode(state) else {
            throw CloudSyncError.message("记录格式不正确，本机原记录保留。")
        }
        var parts: [String: JSONValue] = [:]
        if case .object(let days)? = meta.removeValue(forKey: "days") {
            for (date, day) in days { parts["d/" + date] = day }
        }
        if case .array(let jobs)? = meta.removeValue(forKey: "aiJobs") {
            for job in jobs {
                guard case .object(let item) = job, let id = item["id"]?.string else {
                    throw CloudSyncError.message("分析记录编号不完整，本机原记录保留。")
                }
                parts[jobKey(id)] = job
            }
        }
        parts["meta"] = .object(meta)
        return parts
    }
    static func combine(_ parts: [String: JSONValue]) throws -> CloudState? {
        if parts.isEmpty { return nil }
        guard case .object(var meta)? = parts["meta"] else {
            throw CloudSyncError.incompletePartition
        }
        var days: [String: JSONValue] = [:]
        var jobs: [JSONValue] = []
        for key in parts.keys.sorted() {
            if key.hasPrefix("d/"), let value = parts[key] { days[String(key.dropFirst(2))] = value }
            if key.hasPrefix("j/"), let value = parts[key] { jobs.append(value) }
        }
        meta["days"] = .object(days); meta["aiJobs"] = .array(jobs)
        return try JSONDecoder().decode(CloudState.self, from: JSONEncoder().encode(CloudWireValue(value: .object(meta))))
    }
}

private struct CloudPartDescriptor: Decodable { let key: String; let hash: String }
private struct CloudPartManifest: Decodable {
    let revision: Int
    var unchanged: Bool?
    var parts: [CloudPartDescriptor]?
    var next: String?
}
private struct CloudPartPayload: Decodable { let key: String; let json: String; let hash: String }
private struct CloudPartRead: Decodable { let revision: Int; let parts: [CloudPartPayload] }
private struct CloudPartReadRequest: Encodable { let revision: Int; let keys: [String] }
// JSONValue stores all numbers as Double. Emit mathematically whole values as
// integers for the PHP schema's version/count fields; preserve real fractions.
private struct CloudWireValue: Encodable {
    let value: JSONValue
    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch value {
        case .number(let number):
            if number.isFinite, number.rounded(.towardZero) == number,
               number >= Double(Int64.min), number < 9_223_372_036_854_775_808 {
                try container.encode(Int64(number))
            } else { try container.encode(number) }
        case .object(let fields): try container.encode(fields.mapValues { CloudWireValue(value: $0) })
        case .array(let values): try container.encode(values.map { CloudWireValue(value: $0) })
        case .string(let text): try container.encode(text)
        case .bool(let flag): try container.encode(flag)
        case .null: try container.encodeNil()
        }
    }
}
private struct CloudPartChange: Encodable {
    let key: String
    let value: JSONValue
    private enum CodingKeys: String, CodingKey { case key, value }
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(key, forKey: .key)
        try container.encode(CloudWireValue(value: value), forKey: .value)
    }
}
private struct CloudPartUploadRequest: Encodable { let parts: [CloudPartChange] }
private struct CloudPartBegin: Encodable { let id: String; let base_revision: Int; let part_count: Int }
private struct CloudPartAck: Decodable { let accepted: Int }
private struct CloudPartCommitAck: Decodable {
    let revision: Int
    var media_cleanup_pending: Int?
}

struct CloudPartitionResponse {
    let http: AccountRawResponse
    let envelope: CloudStateEnvelope?
    var statusCode: Int { http.statusCode }
    init(_ http: AccountRawResponse, envelope: CloudStateEnvelope? = nil) {
        self.http = http; self.envelope = envelope
    }
}

@MainActor
enum CloudPartitionClient {
    private static func checked(_ response: AccountRawResponse) throws {
        if response.statusCode == 429 || response.statusCode == 503 {
            throw CloudSyncError.busy("云端暂时繁忙，本机记录保留，稍后自动重试。")
        }
    }
    static func read(account: AccountService, userID: Int, knownRevision: Int?, cache: CloudPartitionCache, deadline: Date? = nil) async throws -> CloudPartitionResponse {
        do {
            return try await readOnce(account: account, userID: userID, knownRevision: knownRevision, cache: cache, deadline: deadline)
        } catch CloudSyncError.incompletePartition {
            try Task.checkCancellation()
            // Retry from the server without publishing a partial snapshot or reusing its chunks.
            let fresh = CloudPartitionCache()
            let result = try await readOnce(account: account, userID: userID, knownRevision: nil, cache: fresh, deadline: deadline)
            if result.envelope != nil {
                cache.values = fresh.values
                cache.hashes = fresh.hashes
            }
            return result
        }
    }

    private static func readOnce(account: AccountService, userID: Int, knownRevision: Int?, cache: CloudPartitionCache, deadline: Date?) async throws -> CloudPartitionResponse {
        let query = knownRevision.map { "?known_revision=\($0)" } ?? ""
        let first = try await account.cloudRequest(path: "/me/sync" + query, expectedUserID: userID, deadline: deadline)
        try checked(first)
        guard first.statusCode == 200 else { return CloudPartitionResponse(first) }
        let initial = try JSONDecoder().decode(CloudPartManifest.self, from: first.data)
        if initial.unchanged == true { return CloudPartitionResponse(first, envelope: CloudStateEnvelope(revision: initial.revision, state: nil, unchanged: true, media_cleanup_pending: nil)) }
        var descriptors = initial.parts ?? []
        var next = initial.next
        while let cursor = next {
            let response = try await account.cloudRequest(path: "/me/sync?revision=\(initial.revision)&after=\(cursor)", expectedUserID: userID, deadline: deadline)
            try checked(response); guard response.statusCode == 200 else { return CloudPartitionResponse(response) }
            let page = try JSONDecoder().decode(CloudPartManifest.self, from: response.data)
            guard page.revision == initial.revision, page.next != cursor else { throw CloudSyncError.message("云端目录读取异常，请重试。") }
            descriptors.append(contentsOf: page.parts ?? []); next = page.next
        }
        let validKeys = Set(descriptors.map(\.key))
        guard validKeys.count == descriptors.count,
              validKeys.contains("meta") || (validKeys.isEmpty && initial.revision == 0) else {
            throw CloudSyncError.incompletePartition
        }
        let expectedHashes = Dictionary(uniqueKeysWithValues: descriptors.map { ($0.key, $0.hash) })
        var values = cache.values.filter { validKeys.contains($0.key) }
        var hashes = cache.hashes.filter { validKeys.contains($0.key) }
        var pending = descriptors.filter { hashes[$0.key] != $0.hash || values[$0.key] == nil }.map(\.key)
        while !pending.isEmpty {
            let keys = Array(pending.prefix(64))
            let data = try JSONEncoder().encode(CloudPartReadRequest(revision: initial.revision, keys: keys))
            let response = try await account.cloudRequest(path: "/me/sync/read", method: "POST", body: data, expectedUserID: userID, deadline: deadline)
            try checked(response); guard response.statusCode == 200 else { return CloudPartitionResponse(response) }
            let decoded = try await CloudBackgroundWork.decodeReadBatch(.init(
                rawResponse: response.data,
                expectedRevision: initial.revision,
                keys: keys,
                expectedHashes: expectedHashes
            ))
            for item in decoded.items {
                values[item.key] = item.value; hashes[item.key] = item.hash
            }
            pending.removeFirst(decoded.items.count)
            // Validated chunks can be reused after an interrupted large restore.
            // Never publish a partial CloudState to the app or upload it.
            cache.values = values; cache.hashes = hashes
        }
        let state = try await CloudBackgroundWork.combinePartitions(.init(parts: values))
        let envelope = CloudStateEnvelope(revision: initial.revision, state: state, unchanged: false, media_cleanup_pending: nil)
        cache.values = values; cache.hashes = hashes
        return CloudPartitionResponse(AccountRawResponse(statusCode: 200, data: Data()), envelope: envelope)
    }
    static func write(account: AccountService, userID: Int, baseRevision: Int, state: CloudState, base: CloudState?, cache: CloudPartitionCache, deadline: Date? = nil) async throws -> CloudPartitionResponse {
        let id = UUID().uuidString.lowercased()
        let prepared = try await CloudBackgroundWork.preparePartitionUpload(.init(
            uploadID: id,
            baseRevision: baseRevision,
            state: state,
            base: base
        ))
        // BUILD219：没有任何分片实质变动时直接收敛，不空跑一次 uploads/commit 浪费 revision 与流量。
        if prepared.partCount == 0 {
            let envelope = CloudStateEnvelope(revision: baseRevision, state: state, unchanged: true, media_cleanup_pending: nil)
            return CloudPartitionResponse(AccountRawResponse(statusCode: 200, data: Data()), envelope: envelope)
        }
        let start = try await account.cloudRequest(path: "/me/sync/uploads", method: "POST", body: prepared.beginBody, expectedUserID: userID, deadline: deadline)
        try checked(start); guard start.statusCode == 200 else { return CloudPartitionResponse(start) }
        for batch in prepared.batches {
            let response = try await account.cloudRequest(path: "/me/sync/uploads/" + id, method: "POST", body: batch.body, expectedUserID: userID, deadline: deadline)
            try checked(response); guard response.statusCode == 200 else { return CloudPartitionResponse(response) }
            guard try JSONDecoder().decode(CloudPartAck.self, from: response.data).accepted == batch.count else { throw CloudSyncError.message("这批记录未收到完整确认，原记录保留，请重试。") }
        }
        let committed = try await account.cloudRequest(path: "/me/sync/uploads/" + id + "/commit", method: "POST", body: Data("{}".utf8), expectedUserID: userID, deadline: deadline)
        try checked(committed); guard committed.statusCode == 200 else { return CloudPartitionResponse(committed) }
        // BUILD219：commit 走 base_revision 乐观锁事务，返回 200 和新 revision 即代表服务端已完整提交本批改动；
        // 直接复用本机已提交快照，省掉 commit 后多余的全量 GET /me/sync + POST /me/sync/read 回读。
        if let ack = try? JSONDecoder().decode(CloudPartCommitAck.self, from: committed.data), ack.revision > 0 {
            let envelope = CloudStateEnvelope(revision: ack.revision, state: state, unchanged: false, media_cleanup_pending: ack.media_cleanup_pending)
            return CloudPartitionResponse(committed, envelope: envelope)
        }
        return try await read(account: account, userID: userID, knownRevision: nil, cache: cache, deadline: deadline)
    }
}


// These immutable containers hold copies of Codable value types only. The worker
// never receives AppStore, AccountService, or references to mutable UI state.
struct CloudMergeWork: @unchecked Sendable {
    let local: CloudState
    let remote: CloudState
    let base: CloudState?
}
struct CloudMergeComputation: @unchecked Sendable {
    let state: CloudState
    let conflictBackup: Data?
    let conflicts: Int
}
struct CloudComparisonWork: @unchecked Sendable {
    let left: CloudState
    let right: CloudState
}
struct CloudReadBatchWork: @unchecked Sendable {
    let rawResponse: Data
    let expectedRevision: Int
    let keys: [String]
    let expectedHashes: [String: String]
}
struct CloudDecodedPart: @unchecked Sendable {
    let key: String
    let value: JSONValue
    let hash: String
}
struct CloudReadBatchResult: @unchecked Sendable {
    let items: [CloudDecodedPart]
}
struct CloudCombineWork: @unchecked Sendable {
    let parts: [String: JSONValue]
}
struct CloudCombineResult: @unchecked Sendable {
    let state: CloudState?
}
struct CloudUploadPrepareWork: @unchecked Sendable {
    let uploadID: String
    let baseRevision: Int
    let state: CloudState
    let base: CloudState?
}
struct CloudEncodedBatch: @unchecked Sendable {
    let count: Int
    let body: Data
}
struct CloudUploadPrepareResult: @unchecked Sendable {
    let beginBody: Data
    let batches: [CloudEncodedBatch]
    let partCount: Int
}
enum CloudBackgroundWork {
    static func decodeReadBatch(_ input: CloudReadBatchWork) async throws -> CloudReadBatchResult {
        let worker = Task.detached(priority: .utility) {
            try Task.checkCancellation()
            let page = try JSONDecoder().decode(CloudPartRead.self, from: input.rawResponse)
            guard page.revision == input.expectedRevision, !page.parts.isEmpty, page.parts.count <= input.keys.count else {
                throw CloudSyncError.incompletePartition
            }
            var items: [CloudDecodedPart] = []
            items.reserveCapacity(page.parts.count)
            for (index, part) in page.parts.enumerated() {
                try Task.checkCancellation()
                let raw = Data(part.json.utf8)
                let digest = SHA256.hash(data: raw).map { String(format: "%02x", $0) }.joined()
                guard input.keys[index] == part.key, digest == part.hash, input.expectedHashes[part.key] == part.hash else {
                    throw CloudSyncError.incompletePartition
                }
                let decoded = try JSONDecoder().decode(JSONValue.self, from: raw)
                items.append(CloudDecodedPart(key: part.key, value: decoded, hash: part.hash))
            }
            return CloudReadBatchResult(items: items)
        }
        return try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
    }
    static func combinePartitions(_ input: CloudCombineWork) async throws -> CloudState? {
        let worker = Task.detached(priority: .utility) {
            try Task.checkCancellation()
            let state = try CloudPartitionUnits.combine(input.parts)
            try Task.checkCancellation()
            return CloudCombineResult(state: state)
        }
        return try await withTaskCancellationHandler(operation: { (try await worker.value).state }, onCancel: { worker.cancel() })
    }
    static func preparePartitionUpload(_ input: CloudUploadPrepareWork) async throws -> CloudUploadPrepareResult {
        let worker = Task.detached(priority: .utility) {
            try Task.checkCancellation()
            let sent = try CloudPartitionUnits.split(input.state)
            try Task.checkCancellation()
            let previous = try input.base.map(CloudPartitionUnits.split) ?? [:]
            let keys = Set(sent.keys).union(previous.keys).sorted()
            let changes = keys.compactMap { key -> CloudPartChange? in
                guard sent[key] != previous[key] else { return nil }
                return CloudPartChange(key: key, value: sent[key] ?? .null)
            }
            for change in changes {
                try Task.checkCancellation()
                guard try JSONEncoder().encode(change.value).count <= 4 * 1024 * 1024 else {
                    throw CloudSyncError.message("单日记录或单份分析超过4MiB，请联系支持；本机和云端原记录保留。")
                }
            }
            let begin = try JSONEncoder().encode(CloudPartBegin(id: input.uploadID, base_revision: input.baseRevision, part_count: changes.count))
            var batches: [CloudEncodedBatch] = []
            var index = 0
            while index < changes.count {
                try Task.checkCancellation()
                var count = min(64, changes.count - index)
                var body = try JSONEncoder().encode(CloudPartUploadRequest(parts: Array(changes[index..<(index + count)])))
                while body.count > 2 * 1024 * 1024 && count > 1 {
                    count = max(1, count / 2)
                    body = try JSONEncoder().encode(CloudPartUploadRequest(parts: Array(changes[index..<(index + count)])))
                }
                batches.append(CloudEncodedBatch(count: count, body: body))
                index += count
            }
            return CloudUploadPrepareResult(beginBody: begin, batches: batches, partCount: changes.count)
        }
        return try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
    }
    static func merge(_ input: CloudMergeWork) async throws -> CloudMergeComputation {
        let worker = Task.detached(priority: .utility) {
            try Task.checkCancellation()
            let count = try CloudMerge.conflictCount(local: input.local, remote: input.remote, base: input.base)
            let merged = try CloudMerge.merge(local: input.local, remote: input.remote, base: input.base)
            let backup: Data?
            if count > 0 { backup = try JSONEncoder().encode(input.remote) } else { backup = nil }
            try Task.checkCancellation()
            return CloudMergeComputation(state: merged, conflictBackup: backup, conflicts: count)
        }
        return try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
    }
    static func same(_ input: CloudComparisonWork) async throws -> Bool {
        let worker = Task.detached(priority: .utility) {
            try Task.checkCancellation()
            let result = try CloudMerge.same(input.left, input.right)
            try Task.checkCancellation()
            return result
        }
        return try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
    }
}

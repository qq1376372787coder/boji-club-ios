import SwiftUI
import UIKit

// MARK: - BUILD188 #10：手表识别质量中心
//
// 手机这边把每一组手表识别的结果（确认 / 改了次数 / 取消）记下来，用来：
// 1. 决定每个动作的识别档位：服务端规则 > 个人校准 > 内置规则（有氧永远是有氧）；
// 2. 训练后挑出可能记错的组让用户改（本机规则，服务端打开 sense_review_v1 后再叠一层大模型复核）；
// 3. 用户同意后把结果（可选带 6 秒 IMU 窗口）上传给服务端，用来评测准确率、扩充自动计次白名单、训练分段模型。
// 数据按账号分文件存在本机 Application Support 里。

@MainActor
final class BojiSenseQualityCenter: ObservableObject {
    static let shared = BojiSenseQualityCenter()

    enum Source: String { case builtin, remote, personal }

    struct Resolution: Equatable {
        var tier: BojiSenseTier
        var source: Source
        /// 内置 / 服务端规则给的档位（个人校准之前）。
        var baseTier: BojiSenseTier
        var parameters: BojiRepCounterParameters?
        var evidence: String?
    }

    @Published private(set) var outcomes: [BojiSenseOutcome] = []
    @Published private(set) var remoteRules: BojiSenseTierRules?
    /// 用户同意「帮助改进手表识别」后才上传。默认关。
    @Published var uploadConsent: Bool {
        didSet { UserDefaults.standard.set(uploadConsent, forKey: Self.consentKey) }
    }
    /// 上传时附带识别那 6 秒的手腕传感器数据（评测计次、训练分段模型要用）。默认关。
    @Published var includeSamples: Bool {
        didSet { UserDefaults.standard.set(includeSamples, forKey: Self.samplesKey) }
    }
    @Published private(set) var lastUploadAt: Date?
    @Published private(set) var lastUploadNote: String?
    /// BOJI Q1.0 个人发力指纹变化信号，供 Apple Watch 模型页实时刷新。
    @Published private(set) var q1TemplateRevision = UUID()

    private static let consentKey = "boji.sense.quality.uploadConsent"
    private static let samplesKey = "boji.sense.quality.includeSamples"
    private static let rulesKey = "boji.sense.quality.remoteRules"
    private static let maxOutcomes = 3000
    private static let maxWithSamples = 200

    private var owner: Int?
    /// 用户在「识别准确率」里重置过的动作：只用重置之后的记录做个人校准。
    private var resetAt: [String: Date] = [:]
    private var rulesFetchedAt: Date?
    private var uploading = false
    private var cachedStats: [String: BojiSenseExerciseStats]?

    private init() {
        uploadConsent = UserDefaults.standard.bool(forKey: Self.consentKey)
        includeSamples = UserDefaults.standard.bool(forKey: Self.samplesKey)
        if let data = UserDefaults.standard.data(forKey: Self.rulesKey),
           let rules = try? JSONDecoder().decode(BojiSenseTierRules.self, from: data), rules.isValid {
            remoteRules = rules
        }
    }

    // MARK: 账号

    func bind(owner: Int?) {
        BojiQ1PersonalTemplateStore.shared.bind(owner: owner)
        guard owner != self.owner else { return }
        self.owner = owner
        q1TemplateRevision = UUID()
        outcomes = []
        resetAt = [:]
        cachedStats = nil
        guard let owner, let url = fileURL(owner),
              let data = try? Data(contentsOf: url),
              let saved = try? JSONDecoder().decode(Persisted.self, from: data) else { return }
        outcomes = saved.outcomes
        resetAt = saved.resetAt
        lastUploadAt = saved.lastUploadAt
    }

    private struct Persisted: Codable {
        var outcomes: [BojiSenseOutcome]
        var resetAt: [String: Date]
        var lastUploadAt: Date?
    }

    private func fileURL(_ owner: Int) -> URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("boji_sense_quality_\(owner).json")
    }

    private func save() {
        cachedStats = nil
        guard let owner, let url = fileURL(owner) else { return }
        if outcomes.count > Self.maxOutcomes {
            outcomes = Array(outcomes.sorted { $0.detectedAt > $1.detectedAt }.prefix(Self.maxOutcomes))
        }
        // 带 IMU 窗口的只留最近 200 组（还没上传的），免得文件越来越大。
        let withSamples = outcomes.enumerated().filter { $0.element.samples != nil }.sorted { $0.element.detectedAt > $1.element.detectedAt }
        if withSamples.count > Self.maxWithSamples {
            for (index, _) in withSamples.dropFirst(Self.maxWithSamples) { outcomes[index].samples = nil }
        }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(Persisted(outcomes: outcomes, resetAt: resetAt, lastUploadAt: lastUploadAt))
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            // 统计数据丢了不影响记录本身。
        }
    }

    // MARK: 档位

    func resolve(_ exercise: Exercise) -> Resolution {
        resolve(name: exercise.displayName, libraryID: exercise.libraryID, muscle: exercise.muscle, isCardio: exercise.isCardioExercise)
    }

    func resolve(name: String, libraryID: String?, muscle: String, isCardio: Bool) -> Resolution {
        let builtin = BojiSenseTier.tier(exerciseName: name, muscle: muscle, isCardio: isCardio)
        if builtin == .cardio { return Resolution(tier: .cardio, source: .builtin, baseTier: .cardio) }
        var base = builtin
        var source: Source = .builtin
        var parameters: BojiRepCounterParameters?
        var evidence: String?
        if let rule = remoteRules?.rule(libraryID: libraryID, name: name, build: ClubRemoteConfig.currentBuild()),
           rule.tier != .cardio {
            base = rule.tier
            source = .remote
            parameters = rule.repCounter?.sanitized
            evidence = rule.evidence
        }
        let key = BojiSenseExerciseKey.make(libraryID: libraryID, name: name)
        if let adjusted = BojiSensePersonalCalibration.adjusted(base: base, stats: stats(forKey: key)) {
            return Resolution(tier: adjusted, source: .personal, baseTier: base, parameters: parameters, evidence: evidence)
        }
        return Resolution(tier: base, source: source, baseTier: base, parameters: parameters, evidence: evidence)
    }

    // MARK: 统计

    private var statsByKey: [String: BojiSenseExerciseStats] {
        if let cachedStats { return cachedStats }
        let usable = outcomes.filter { outcome in
            guard let reset = resetAt[outcome.exerciseKey] else { return true }
            return outcome.detectedAt > reset
        }
        let value = BojiSenseExerciseStats.aggregate(usable)
        cachedStats = value
        return value
    }

    func stats(forKey key: String) -> BojiSenseExerciseStats? { statsByKey[key] }

    var allStats: [BojiSenseExerciseStats] {
        statsByKey.values.sorted { $0.detections > $1.detections }
    }

    /// 个人校准从头再来（比如换了戴法），同时清除该动作的 BOJI Q1.0 个人发力指纹。
    func resetPersonal(key: String) {
        resetAt[key] = Date()
        BojiQ1PersonalTemplateStore.shared.remove(forKey: key)
        q1TemplateRevision = UUID()
        save()
        objectWillChange.send()
    }

    func notifyQ1TemplateChanged() {
        q1TemplateRevision = UUID()
        objectWillChange.send()
    }

    func resetQ1Template(key: String) {
        BojiQ1PersonalTemplateStore.shared.remove(forKey: key)
        q1TemplateRevision = UUID()
        objectWillChange.send()
    }

    func resetAllQ1Templates() {
        BojiQ1PersonalTemplateStore.shared.removeAll()
        q1TemplateRevision = UUID()
        objectWillChange.send()
    }

    // MARK: 记录

    /// 手表发来的识别 / 确认 / 取消事件。手表上手动点「完成本组」的事件（没有 proposedReps）不算识别，忽略。
    func record(event: BojiWatchSetEvent, exercise: Exercise, plannedReps: Int, owner: Int?, samples: [BojiSenseMotionSample]) {
        bind(owner: owner)
        guard self.owner != nil else { return }
        let index = outcomes.firstIndex { $0.id == event.setID }
        switch event.kind {
        case .autoDetectedSet:
            if let index {
                // 重复投递：已经确认 / 取消过就不覆盖。
                guard outcomes[index].result == .pending else { return }
                outcomes[index].detectedReps = event.detectedReps ?? outcomes[index].detectedReps
            } else {
                outcomes.append(makeOutcome(event, exercise: exercise, plannedReps: plannedReps, result: .pending, samples: samples))
            }
        case .confirmedSet, .adjustedSet:
            let adjusted = event.kind == .adjustedSet || (event.proposedReps.map { $0 != event.reps } ?? false)
            if let index {
                outcomes[index].result = adjusted ? .adjusted : .confirmed
                outcomes[index].confirmedReps = event.reps
                outcomes[index].proposedReps = event.proposedReps ?? outcomes[index].proposedReps
                outcomes[index].detectedReps = event.detectedReps ?? outcomes[index].detectedReps
                outcomes[index].resolvedAt = Date()
                if outcomes[index].samples == nil, !samples.isEmpty, shouldKeepSamples { outcomes[index].samples = Self.pack(samples) }
            } else {
                guard event.proposedReps != nil else { return }
                var outcome = makeOutcome(event, exercise: exercise, plannedReps: plannedReps, result: adjusted ? .adjusted : .confirmed, samples: samples)
                outcome.confirmedReps = event.reps
                outcome.resolvedAt = Date()
                outcomes.append(outcome)
            }
        case .rejectedSet:
            if let index {
                outcomes[index].result = .rejected
                outcomes[index].confirmedReps = 0
                outcomes[index].resolvedAt = Date()
            } else {
                guard event.proposedReps != nil else { return }
                var outcome = makeOutcome(event, exercise: exercise, plannedReps: plannedReps, result: .rejected, samples: samples)
                outcome.confirmedReps = 0
                outcome.resolvedAt = Date()
                outcomes.append(outcome)
            }
        default:
            return
        }
        save()
    }

    /// AirPods 点头确认 / 摇头取消（手表的识别事件在手机上确认）。
    func resolveFromPhone(setID: UUID, reps: Int?, owner: Int?) {
        bind(owner: owner)
        guard let index = outcomes.firstIndex(where: { $0.id == setID }), outcomes[index].result == .pending else { return }
        if let reps {
            outcomes[index].result = (outcomes[index].proposedReps.map { $0 != reps } ?? false) ? .adjusted : .confirmed
            outcomes[index].confirmedReps = reps
        } else {
            outcomes[index].result = .rejected
            outcomes[index].confirmedReps = 0
        }
        outcomes[index].resolvedAt = Date()
        save()
    }

    /// 训练后复核里改了次数：这才是真值，统计按它算。
    func correct(setID: UUID, reps: Int) {
        guard let index = outcomes.firstIndex(where: { $0.id == setID }) else { return }
        outcomes[index].confirmedReps = reps
        outcomes[index].correctedInReview = true
        outcomes[index].reviewedAt = Date()
        if outcomes[index].result == .confirmed, outcomes[index].proposedReps != reps { outcomes[index].result = .adjusted }
        // 改过的要重新上传。
        outcomes[index].uploaded = nil
        save()
    }

    func markReviewed(setID: UUID) {
        guard let index = outcomes.firstIndex(where: { $0.id == setID }) else { return }
        outcomes[index].reviewedAt = Date()
        save()
    }

    func outcome(for setID: UUID) -> BojiSenseOutcome? { outcomes.first { $0.id == setID } }

    private var shouldKeepSamples: Bool { uploadConsent && includeSamples }

    private func makeOutcome(_ event: BojiWatchSetEvent, exercise: Exercise, plannedReps: Int,
                             result: BojiSenseOutcome.Result, samples: [BojiSenseMotionSample]) -> BojiSenseOutcome {
        BojiSenseOutcome(
            id: event.setID,
            exerciseID: event.exerciseID,
            dateKey: event.dateKey,
            exerciseKey: BojiSenseExerciseKey.make(libraryID: exercise.libraryID, name: exercise.displayName),
            exerciseName: exercise.displayName,
            libraryID: exercise.libraryID,
            tier: event.senseTier ?? resolve(exercise).tier,
            result: result,
            detectedReps: event.detectedReps,
            repConfidence: event.repConfidence,
            proposedReps: event.proposedReps,
            confirmedReps: nil,
            plannedReps: plannedReps > 0 ? plannedReps : nil,
            tempoSecondsPerRep: event.tempoSecondsPerRep,
            activeSeconds: event.activeSeconds,
            detectedAt: event.createdAt,
            resolvedAt: nil,
            correctedInReview: nil,
            reviewedAt: nil,
            uploaded: nil,
            samples: shouldKeepSamples && !samples.isEmpty ? Self.pack(samples) : nil
        )
    }

    private static func pack(_ samples: [BojiSenseMotionSample]) -> [[Double]] {
        let base = samples.first?.t ?? 0
        func r(_ v: Double, _ scale: Double) -> Double { (v * scale).rounded() / scale }
        return samples.suffix(300).map { [r($0.t - base, 1000), r($0.ax, 10000), r($0.ay, 10000), r($0.az, 10000),
                                         r($0.gx, 10000), r($0.gy, 10000), r($0.gz, 10000)] }
    }

    // MARK: 训练后复核

    func reviewSets(day: DayLog, sessionID: UUID?) -> [BojiSenseReview.SetInfo] {
        var result: [BojiSenseReview.SetInfo] = []
        for exercise in day.exercises where !exercise.isCardioExercise {
            if let sessionID, let owner = exercise.workoutSessionID, owner != sessionID { continue }
            for (index, set) in exercise.sets.enumerated() where set.validCompletion && set.durationSeconds == nil {
                let outcome = outcome(for: set.id)
                result.append(BojiSenseReview.SetInfo(
                    setID: set.id, exerciseID: exercise.id, exerciseName: exercise.displayName,
                    setNumber: index + 1, recordedReps: set.reps,
                    plannedReps: outcome?.plannedReps ?? set.reps, outcome: outcome
                ))
            }
        }
        return result
    }

    // MARK: 联网

    /// 拉服务端档位规则：最多 6 小时一次；远程配置里的版本号变了立刻拉。
    func refreshRulesIfNeeded(account: AccountService, force: Bool = false) async {
        let remoteVersion = account.remoteConfig?.config.senseTiersVersion
        let versionChanged = remoteVersion.map { $0 != (remoteRules?.version ?? -1) } ?? false
        if !force, !versionChanged, let fetched = rulesFetchedAt, Date().timeIntervalSince(fetched) < 6 * 3600 { return }
        rulesFetchedAt = Date()
        guard let rules = await account.fetchSenseTierRules() else { return }
        // 只接受不比现在旧的版本。
        if let current = remoteRules, rules.version < current.version { return }
        remoteRules = rules
        cachedStats = nil
        if let data = try? JSONEncoder().encode(rules) { UserDefaults.standard.set(data, forKey: Self.rulesKey) }
    }

    /// 同意上传时，把已经确认超过 30 分钟（复核过的时间窗口）的结果分批上传：最多 2 小时一次、一次最多 3 批 × 200 组。
    func uploadIfNeeded(account: AccountService, force: Bool = false) async {
        guard uploadConsent, !uploading, owner != nil, account.user?.id == owner else { return }
        if !force, let last = lastUploadAt, Date().timeIntervalSince(last) < 2 * 3600 { return }
        uploading = true
        defer { uploading = false }
        let cutoff = Date().addingTimeInterval(-30 * 60)
        let formatter = ISO8601DateFormatter()
        var uploadedCount = 0
        for _ in 0..<3 {
            let batch = outcomes.filter { $0.result != .pending && $0.uploaded != true && ($0.resolvedAt ?? $0.detectedAt) < cutoff }
                .sorted { $0.detectedAt < $1.detectedAt }
                .prefix(200)
            guard !batch.isEmpty else { break }
            let body = BojiSenseUploadBody(
                appBuild: ClubRemoteConfig.currentBuild(),
                wristSide: nil,
                items: batch.map { item in
                    BojiSenseUploadBody.Item(
                        id: item.id.uuidString.lowercased(), exerciseKey: item.exerciseKey, exerciseName: item.exerciseName,
                        libraryID: item.libraryID, tier: item.tier.rawValue, result: item.result.rawValue,
                        detectedReps: item.detectedReps, proposedReps: item.proposedReps, confirmedReps: item.confirmedReps,
                        plannedReps: item.plannedReps, repConfidence: item.repConfidence,
                        tempoSecondsPerRep: item.tempoSecondsPerRep, activeSeconds: item.activeSeconds,
                        correctedInReview: item.correctedInReview, detectedAt: formatter.string(from: item.detectedAt),
                        samples: item.samples
                    )
                }
            )
            do {
                let response = try await account.uploadSenseOutcomes(body)
                let accepted = Set(response.accepted.map { $0.lowercased() })
                guard account.user?.id == owner else { return }
                for index in outcomes.indices where accepted.contains(outcomes[index].id.uuidString.lowercased()) {
                    outcomes[index].uploaded = true
                    outcomes[index].samples = nil
                }
                uploadedCount += accepted.count
                save()
                if accepted.isEmpty { break }
            } catch {
                lastUploadNote = "上传没成功，下次联网再试"
                return
            }
        }
        lastUploadAt = Date()
        lastUploadNote = uploadedCount > 0 ? "已上传 \(uploadedCount) 组" : "没有新的数据"
        save()
    }

    /// 导出成评测脚本能读的 JSON Lines（只有带 IMU 窗口、确认过次数的组；没有窗口的导出统计）。
    func exportForEvaluation() -> URL? {
        let rows = outcomes.filter { $0.result == .confirmed || $0.result == .adjusted }
        guard !rows.isEmpty else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var lines: [String] = []
        // 受试者编号：账号 id 的 FNV-1a 哈希（稳定、不直接暴露账号）。
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in "boji-sense-\(owner ?? 0)".utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        let subject = "boji-" + String(hash % 1_000_000_007, radix: 36)
        for row in rows {
            guard let truth = row.confirmedReps, truth > 0 else { continue }
            let samples: [BojiSenseMotionSample] = (row.samples ?? []).compactMap { v in
                v.count == 7 ? BojiSenseMotionSample(t: v[0], ax: v[1], ay: v[2], az: v[3], gx: v[4], gy: v[5], gz: v[6]) : nil
            }
            guard !samples.isEmpty else { continue }
            let set = BojiSenseLabeledSet(id: row.id.uuidString.lowercased(), subject: subject, exerciseName: row.exerciseName,
                                          libraryID: row.libraryID, trueReps: truth, sampleRateHz: 50, samples: samples, source: "boji")
            if let data = try? encoder.encode(set) { lines.append(String(decoding: data, as: UTF8.self)) }
        }
        let summary = allStats.compactMap { try? encoder.encode($0) }.map { String(decoding: $0, as: UTF8.self) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("BojiSenseEval_\(Int(Date().timeIntervalSince1970))", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try lines.joined(separator: "\n").write(to: folder.appendingPathComponent("labeled_sets.jsonl"), atomically: true, encoding: .utf8)
            try summary.joined(separator: "\n").write(to: folder.appendingPathComponent("exercise_stats.jsonl"), atomically: true, encoding: .utf8)
            return folder
        } catch {
            return nil
        }
    }
}

// MARK: - 训练完成页：手表记组复核

struct BojiSenseReviewCard: View {
    let date: Date
    let sessionID: UUID

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var ai: AIService
    @EnvironmentObject private var account: AccountService
    @ObservedObject private var center = BojiSenseQualityCenter.shared
    @State private var issues: [BojiSenseReviewIssue] = []
    @State private var edits: [UUID: Int] = [:]
    @State private var aiChecking = false
    @State private var canOfferAIReview = false

    var body: some View {
        Group {
            if !issues.isEmpty || (canOfferAIReview && !ai.routingConsentGranted) {
                VStack(alignment: .leading, spacing: 12) {
                    if canOfferAIReview && !ai.routingConsentGranted {
                        FeatureAuthorizationNotice(topic: .cloudAI, detail: "开启云端 AI，可以帮你复核这次手表记的组数。")
                    }
                    if !issues.isEmpty {
                        HStack(spacing: 8) {
                            Image(systemName: "applewatch")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(BojiColor.textPrimary)
                            Text("手表记的这几组可能不准")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(BojiColor.textPrimary)
                            Spacer(minLength: 0)
                            if aiChecking {
                                ProgressView().controlSize(.mini)
                            }
                        }
                        Text("改一下或点「没问题」，手表会按你的确认越记越准。")
                            .font(.system(size: 13))
                            .foregroundStyle(BojiColor.textSecondary)
                        ForEach(issues) { issue in
                            issueRow(issue)
                            if issue.id != issues.last?.id {
                                Rectangle().fill(BojiColor.divider).frame(height: 0.5)
                            }
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: ListMetrics.cardCornerRadius, style: .continuous))
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: issues.map(\.id))
        .task(id: sessionID) { await load() }
        .bojiOnChange(of: ai.routingConsentGranted) { _, allowed in
            if allowed && canOfferAIReview {
                Task {
                    let sets = center.reviewSets(day: store.log(for: date), sessionID: sessionID)
                    await requestAIReviewIfEnabled(sets: sets)
                }
            }
        }
    }

    private func issueRow(_ issue: BojiSenseReviewIssue) -> some View {
        let value = edits[issue.id] ?? issue.suggestedReps ?? issue.recordedReps
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(issue.exerciseName)  第 \(issue.setNumber) 组")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 6)
                Text("记了 \(issue.recordedReps) 次")
                    .font(.system(size: 13).monospacedDigit())
                    .foregroundStyle(BojiColor.textSecondary)
            }
            Text(issue.reason)
                .font(.system(size: 13))
                .foregroundStyle(BojiColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Stepper(value: Binding(get: { value }, set: { edits[issue.id] = max(1, min(100, $0)) }), in: 1...100) {
                    Text("\(value) 次")
                        .font(.system(size: 15, weight: .semibold).monospacedDigit())
                        .foregroundStyle(BojiColor.textPrimary)
                }
                .fixedSize()
                Spacer(minLength: 0)
                Button("没问题") {
                    BojiHaptics.tick()
                    center.markReviewed(setID: issue.id)
                    remove(issue)
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(BojiColor.textSecondary)
                .buttonStyle(.bojiTap)
                Button("改成 \(value) 次") {
                    apply(issue, reps: value)
                }
                .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .small))
                .disabled(value == issue.recordedReps)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func remove(_ issue: BojiSenseReviewIssue) {
        issues.removeAll { $0.id == issue.id }
        edits[issue.id] = nil
    }

    private func apply(_ issue: BojiSenseReviewIssue, reps: Int) {
        guard let exercise = store.log(for: date).trainingLog.exercises.first(where: { $0.id == issue.exerciseID }),
              var set = exercise.sets.first(where: { $0.id == issue.id }) else {
            remove(issue)
            return
        }
        set.reps = reps
        set.actualEntered = true
        if store.updateSet(set, exerciseID: exercise.id, on: date) {
            BojiHaptics.success()
            center.correct(setID: issue.id, reps: reps)
            remove(issue)
        }
    }

    private func load() async {
        center.bind(owner: store.editingAccountID)
        let day = store.log(for: date)
        let sets = center.reviewSets(day: day, sessionID: sessionID)
        issues = BojiSenseReview.issues(for: sets)
        await requestAIReviewIfEnabled(sets: sets)
        // 训练刚结束是上传、更新规则的好时机（都有节流）。
        await center.refreshRulesIfNeeded(account: account)
        await center.uploadIfNeeded(account: account)
    }

    /// 服务端打开 sense_review_v1、而且是会员时，把这场手表记的组发给大模型复核，补充本机规则没发现的问题。
    private func requestAIReviewIfEnabled(sets: [BojiSenseReview.SetInfo]) async {
        let watched = sets.filter { $0.outcome != nil }
        canOfferAIReview = account.remoteConfig?.config.senseReviewV1 == true && ai.memberAIAllowed && watched.count >= 3
        guard canOfferAIReview, ai.routingConsentGranted, !aiChecking else { return }
        let ordered = watched.sorted { ($0.outcome?.detectedAt ?? .distantPast) < ($1.outcome?.detectedAt ?? .distantPast) }
        var previousByExercise: [UUID: Date] = [:]
        var rows: [JSONValue] = []
        for info in ordered {
            guard let outcome = info.outcome else { continue }
            var row: [String: JSONValue] = [
                "set_id": .string(info.setID.uuidString.lowercased()),
                "exercise": .string(info.exerciseName),
                "set_number": .number(Double(info.setNumber)),
                "recorded_reps": .number(Double(info.recordedReps)),
                "planned_reps": .number(Double(info.plannedReps)),
                "tier": .string(outcome.tier.rawValue),
                "result": .string(outcome.result.rawValue)
            ]
            if let v = outcome.detectedReps { row["detected_reps"] = .number(Double(v)) }
            if let v = outcome.proposedReps { row["proposed_reps"] = .number(Double(v)) }
            if let v = outcome.repConfidence { row["rep_confidence"] = .number((v * 100).rounded() / 100) }
            if let v = outcome.tempoSecondsPerRep { row["tempo_s_per_rep"] = .number((v * 10).rounded() / 10) }
            if let v = outcome.activeSeconds { row["active_s"] = .number(v.rounded()) }
            if let previous = previousByExercise[info.exerciseID] {
                row["seconds_since_previous_set"] = .number(outcome.detectedAt.timeIntervalSince(previous).rounded())
            }
            previousByExercise[info.exerciseID] = outcome.detectedAt
            rows.append(.object(row))
        }
        let local: [JSONValue] = issues.map { .object(["set_id": .string($0.id.uuidString.lowercased()), "reason": .string($0.reason)]) }
        let payload: [String: JSONValue] = [
            "session_id": .string(sessionID.uuidString.lowercased()),
            "sets": .array(rows),
            "local_issues": .array(local),
            "prompt_version": .string("boji.sense_review.v1")
        ]
        aiChecking = true
        defer { aiChecking = false }
        guard let id = try? ai.submit(AIInput(kind: "sense_review", date: ClubDates.key(date), payload: payload)) else { return }
        let deadline = Date().addingTimeInterval(60)
        while Date() < deadline, !Task.isCancelled {
            if let job = ai.job(id) {
                if job.status == "succeeded" {
                    if let review = job.result?.sense_review { merge(review, sets: sets) }
                    ai.markConsumed(id)
                    return
                }
                if job.isTerminal { return }
            }
            try? await Task.sleep(for: .seconds(1))
        }
    }

    /// 只接受请求里出现过、本机还没提示过、也没复核过的组；建议次数限制在 1–100；把握不到 0.5 的不要。
    private func merge(_ review: AISenseReview, sets: [BojiSenseReview.SetInfo]) {
        let byID = Dictionary(uniqueKeysWithValues: sets.map { ($0.setID.uuidString.lowercased(), $0) })
        var added: [BojiSenseReviewIssue] = []
        for item in review.issues.prefix(8) {
            guard let info = byID[item.set_id.lowercased()], info.outcome?.reviewedAt == nil,
                  !issues.contains(where: { $0.id == info.setID }), !added.contains(where: { $0.id == info.setID }),
                  (item.confidence ?? 1) >= 0.5 else { continue }
            let reason = item.reason.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !reason.isEmpty else { continue }
            let suggested = item.suggested_reps.flatMap { (1...100).contains($0) && $0 != info.recordedReps ? $0 : nil }
            added.append(BojiSenseReviewIssue(id: info.setID, exerciseID: info.exerciseID, exerciseName: info.exerciseName,
                                              setNumber: info.setNumber, recordedReps: info.recordedReps,
                                              suggestedReps: suggested, reason: String(reason.prefix(60)), source: "ai"))
        }
        guard !added.isEmpty else { return }
        issues = Array((issues + added).prefix(BojiSenseReview.maximumIssues))
    }
}

// MARK: - 已学习的动作与识别记录（从 Apple Watch › 已学习的动作 进入，不含重复开关）

struct BojiSenseAccuracyView: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var account: AccountService
    @EnvironmentObject private var watchSync: BojiWatchSyncService
    @ObservedObject private var center = BojiSenseQualityCenter.shared
    @State private var exported: URL?
    @State private var confirmReset: BojiSenseExerciseStats?
    @State private var confirmResetTemplate: BojiQ1PersonalTemplate?

    private var templates: [BojiQ1PersonalTemplate] {
        _ = center.q1TemplateRevision
        return BojiQ1PersonalTemplateStore.shared.allTemplates()
    }

    var body: some View {
        List {
            if !templates.isEmpty {
                Section {
                    ForEach(Array(templates.enumerated()), id: \.element.id) { index, tpl in
                        templateRow(tpl)
                            .swipeActions(edge: .trailing) {
                                Button("重置", role: .destructive) { confirmResetTemplate = tpl }
                            }
                            .clubSettingsRowChrome()
                            .modifier(ConditionalSettingsRowDivider(shows: index < templates.count - 1))
                    }
                } header: {
                    Text("已记住的动作节奏")
                        .font(.footnote)
                        .foregroundStyle(BojiColor.textSecondary)
                        .textCase(nil)
                } footer: {
                    Text("左滑任意动作可清除并重新学习。")
                        .font(.footnote)
                        .foregroundStyle(BojiColor.textTertiary)
                }
            }

            Section {
                if center.allStats.isEmpty {
                    Text("戴着手表完成并确认几组后，这里会汇总各动作的识别准确度。")
                        .font(.subheadline)
                        .foregroundStyle(BojiColor.textSecondary)
                        .padding(.vertical, 8)
                        .clubSettingsRowChrome()
                        .listRowSeparator(.hidden)
                }
                ForEach(Array(center.allStats.enumerated()), id: \.element.key) { index, stats in
                    statsRow(stats)
                        .swipeActions(edge: .trailing) {
                            Button("重置", role: .destructive) { confirmReset = stats }
                        }
                        .clubSettingsRowChrome()
                        .modifier(ConditionalSettingsRowDivider(shows: index < center.allStats.count - 1))
                }
            } header: {
                Text("识别记录")
                    .font(.footnote)
                    .foregroundStyle(BojiColor.textSecondary)
                    .textCase(nil)
            }

            #if DEBUG || BOJI_TESTFLIGHT
            Section {
                Button("导出评测数据") {
                    exported = center.exportForEvaluation()
                }
                .disabled(center.outcomes.isEmpty)
                .clubSettingsRowChrome()
                .listRowSeparator(.hidden)
            } header: {
                Text("开发工具")
                    .font(.footnote)
                    .foregroundStyle(BojiColor.textSecondary)
                    .textCase(nil)
            }
            #endif
        }
        .clubSettingsListChrome()
        .listRowSeparator(.hidden)
        .navigationTitle("已学习的动作")
        .navigationBarTitleDisplayMode(.inline)
        .modifier(SoftTopScrollEdge())
        .onAppear { center.bind(owner: store.editingAccountID) }
        .task { await center.refreshRulesIfNeeded(account: account) }
        .sheet(item: Binding(get: { exported.map { BojiSenseExportItem(url: $0) } }, set: { if $0 == nil { exported = nil } })) { item in
            ShareSheet(items: [item.url])
        }
        .confirmationDialog("重置这个动作的识别记录？", isPresented: Binding(get: { confirmReset != nil }, set: { if !$0 { confirmReset = nil } }), titleVisibility: .visible) {
            Button("重置并重新学习", role: .destructive) {
                if let key = confirmReset?.key { center.resetPersonal(key: key) }
                confirmReset = nil
            }
            Button("取消", role: .cancel) { confirmReset = nil }
        } message: {
            Text("下次佩戴手表训练时会重新记录该动作的节奏。")
        }
        .confirmationDialog("清除这个动作的节奏记忆？", isPresented: Binding(get: { confirmResetTemplate != nil }, set: { if !$0 { confirmResetTemplate = nil } }), titleVisibility: .visible) {
            Button("清除并重新学习", role: .destructive) {
                if let key = confirmResetTemplate?.exerciseKey {
                    center.resetQ1Template(key: key)
                    watchSync.syncPlan(from: store, on: Date())
                }
                confirmResetTemplate = nil
            }
            Button("取消", role: .cancel) { confirmResetTemplate = nil }
        } message: {
            Text("清除后，下次确认该动作时将重新学习你的节奏。")
        }
    }

    private func templateRow(_ tpl: BojiQ1PersonalTemplate) -> some View {
        let tint: Color = tpl.familiarity == .locked ? BojiColor.timerAccent : BojiColor.textSecondary
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(tpl.exerciseName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                Text(String(format: "已学 %d 组  平均 %.1f 秒/次", tpl.sampleCount, tpl.medianCycleSeconds))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(BojiColor.textSecondary)
            }
            Spacer(minLength: 8)
            Text(tpl.familiarity.title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(tint)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(tint.opacity(0.12), in: Capsule())
        }
        .padding(.vertical, 4)
    }

    private func statsRow(_ stats: BojiSenseExerciseStats) -> some View {
        let resolution = center.resolve(name: stats.name, libraryID: stats.key.hasPrefix("lib:") ? String(stats.key.dropFirst(4)) : nil,
                                        muscle: "", isCardio: false)
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(stats.name).font(.subheadline.weight(.semibold))
                Spacer()
                Text(resolution.tier.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(resolution.tier == .autoCount ? BojiColor.emerald : BojiColor.textSecondary)
            }
            HStack(spacing: 12) {
                Text("识别 \(stats.detections) 组")
                if let precision = stats.precision { Text(String(format: "确认 %.0f%%", precision * 100)) }
                if let rate = stats.within1Rate { Text(String(format: "误差 ±1 内 %.0f%%", rate * 100)) }
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(BojiColor.textSecondary)
        }
        .padding(.vertical, 4)
    }
}

private struct BojiSenseExportItem: Identifiable {
    let url: URL
    var id: String { url.path }
}

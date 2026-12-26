import Foundation

// MARK: - BUILD188 #10：手表识别的「评测 → 定档 → 下发 → 复核」闭环（纯 Foundation，App 和命令行评测脚本共用）
//
// · BojiSenseTierRules：服务端下发的识别档位规则（哪些动作自动计次 / 只分组 / 不支持，以及按动作调好的计次参数）。
// · BojiSenseOutcome / BojiSenseExerciseStats：App 里每一组手表识别的结果（确认 / 改了次数 / 取消），按动作统计准确率。
// · BojiSensePersonalCalibration：按这个人自己的确认记录微调档位（数得准就升级，老是数错就降级）。
// · BojiSenseReview：训练结束后挑出可能记错的组（规则版；联网后可以再叠一层大模型复核）。
// · BojiSenseEvaluator：拿带真值的数据集（RecoFit / MM-Fit / 自己采的）离线评测计次和分组，搜计次参数，产出档位规则。

// MARK: 动作的统计键（BojiSenseExerciseKey 已迁至全 Target 共用的 BojiSenseContracts.swift，避免 watchOS 缺失符号）

// MARK: 服务端下发的档位规则

struct BojiSenseTierRules: Codable, Equatable, Sendable {
    struct Rule: Codable, Equatable, Sendable {
        /// 精确匹配动作库 id（优先）。
        var libraryID: String?
        /// 动作名包含这个关键字就命中（libraryID 没命中时用；最长的关键字优先）。
        var keyword: String?
        var tier: BojiSenseTier
        /// 按这个动作调好的计次参数（可选）。
        var repCounter: BojiRepCounterParameters?
        /// 低于这个构建号的客户端忽略这条规则（可选）。
        var minBuild: Int?
        /// 评测依据，只用于展示 / 排查（例如「12 人 41 组，±1 次 93%」）。
        var evidence: String?

        enum CodingKeys: String, CodingKey {
            case libraryID = "library_id", keyword, tier, repCounter = "rep_counter", minBuild = "min_build", evidence
        }
    }

    var version: Int
    var publishedAt: String?
    var rules: [Rule]

    enum CodingKeys: String, CodingKey { case version, publishedAt = "published_at", rules }

    /// 这个动作命中的规则。`build` 是客户端构建号。
    func rule(libraryID: String?, name: String, build: Int) -> Rule? {
        let usable = rules.filter { ($0.minBuild ?? 0) <= build }
        if let libraryID, !libraryID.isEmpty, let hit = usable.first(where: { $0.libraryID == libraryID }) { return hit }
        let lower = name.lowercased()
        return usable
            .filter { rule in
                guard rule.libraryID == nil, let keyword = rule.keyword?.lowercased(), !keyword.isEmpty else { return false }
                return lower.contains(keyword)
            }
            .max { ($0.keyword?.count ?? 0) < ($1.keyword?.count ?? 0) }
    }

    /// 基本校验：版本号非负、规则不超过 5000 条、每条至少有 id 或关键字。不合格整份丢弃，继续用内置规则。
    /// （单条规则解析不了——比如以后加了新档位——只跳过那一条，见下面的扩展。）
    var isValid: Bool {
        version >= 0 && rules.count <= 5000 && rules.allSatisfy { ($0.libraryID?.isEmpty == false) || ($0.keyword?.isEmpty == false) }
    }
}

extension BojiSenseTierRules {
    private struct Skip: Decodable { init(from decoder: Decoder) throws {} }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var list: [Rule] = []
        if c.contains(.rules) {
            var items = try c.nestedUnkeyedContainer(forKey: .rules)
            while !items.isAtEnd {
                if let rule = try? items.decode(Rule.self) {
                    list.append(rule)
                } else {
                    _ = try? items.decode(Skip.self)
                }
            }
        }
        self.init(version: try c.decode(Int.self, forKey: .version),
                  publishedAt: try c.decodeIfPresent(String.self, forKey: .publishedAt),
                  rules: list)
    }
}

// MARK: 每一组手表识别的结果

struct BojiSenseOutcome: Codable, Identifiable, Equatable, Sendable {
    enum Result: String, Codable, Sendable {
        /// 手表识别到了，还没确认。
        case pending
        /// 原样确认。
        case confirmed
        /// 改了次数再确认。
        case adjusted
        /// 取消（不是一组）。
        case rejected
    }

    /// = 这一组的 setID。
    var id: UUID
    var exerciseID: UUID
    var dateKey: String
    var exerciseKey: String
    var exerciseName: String
    var libraryID: String?
    var tier: BojiSenseTier
    var result: Result
    /// 手表数到的次数（自动分组档也会带，作「旁听」数据）。
    var detectedReps: Int?
    var repConfidence: Double?
    /// 确认卡上一开始写的次数。
    var proposedReps: Int?
    /// 最终记下的次数（确认 / 修改后；之后在复核里改过会更新）。
    var confirmedReps: Int?
    /// 计划次数。
    var plannedReps: Int?
    var tempoSecondsPerRep: Double?
    var activeSeconds: Double?
    var detectedAt: Date
    var resolvedAt: Date?
    /// 训练后在复核里改过次数。
    var correctedInReview: Bool?
    /// 训练后复核里点过「没问题」（或改过）的时间，之后不再提示这一组。
    var reviewedAt: Date?
    var uploaded: Bool?
    /// 识别那一刻的 IMU 窗口（每个点 [t, ax, ay, az, gx, gy, gz]），只在用户同意上传、也打开了动作数据采集时临时保存，上传后清掉。
    var samples: [[Double]]?

    /// 这一组能拿来评测「手表数得准不准」：有手表数到的次数，也有用户最终确认的次数。
    var countable: Bool {
        guard result == .confirmed || result == .adjusted, let detectedReps, let confirmedReps else { return false }
        return detectedReps > 0 && confirmedReps > 0
    }
}

struct BojiSenseExerciseStats: Codable, Equatable, Sendable {
    var key: String
    var name: String
    /// 手表识别出的组数（含取消）。
    var detections = 0
    var accepted = 0
    var rejected = 0
    /// 能评测次数的组。
    var counted = 0
    var exact = 0
    var within1 = 0
    var absErrorSum = 0

    var precision: Double? { accepted + rejected > 0 ? Double(accepted) / Double(accepted + rejected) : nil }
    var within1Rate: Double? { counted > 0 ? Double(within1) / Double(counted) : nil }
    var exactRate: Double? { counted > 0 ? Double(exact) / Double(counted) : nil }
    var meanAbsError: Double? { counted > 0 ? Double(absErrorSum) / Double(counted) : nil }

    /// 按动作汇总，每个动作只看最近 `recent` 组（老数据不代表现在的戴法 / 动作习惯）。
    static func aggregate(_ outcomes: [BojiSenseOutcome], recent: Int = 40) -> [String: BojiSenseExerciseStats] {
        var grouped: [String: [BojiSenseOutcome]] = [:]
        for outcome in outcomes where outcome.result != .pending {
            grouped[outcome.exerciseKey, default: []].append(outcome)
        }
        var out: [String: BojiSenseExerciseStats] = [:]
        for (key, items) in grouped {
            let latest = items.sorted { $0.detectedAt > $1.detectedAt }.prefix(recent)
            var stats = BojiSenseExerciseStats(key: key, name: latest.first?.exerciseName ?? key)
            for item in latest {
                stats.detections += 1
                if item.result == .rejected { stats.rejected += 1 } else { stats.accepted += 1 }
                if item.countable, let detected = item.detectedReps, let truth = item.confirmedReps {
                    let error = abs(detected - truth)
                    stats.counted += 1
                    stats.absErrorSum += error
                    if error == 0 { stats.exact += 1 }
                    if error <= 1 { stats.within1 += 1 }
                }
            }
            out[key] = stats
        }
        return out
    }
}

// MARK: 个人校准

enum BojiSensePersonalCalibration {
    /// 自动计次 → 只分组：最近至少 10 组里 ±1 次以内不到 70%。
    static let demoteMinCounted = 10
    static let demoteWithin1 = 0.7
    /// 只分组 → 自动计次：最近至少 15 组「旁听」数据里 ±1 次以内 ≥ 90%。
    static let promoteMinCounted = 15
    static let promoteWithin1 = 0.9
    /// 只分组 → 请手动记录：最近至少 10 次识别里一半以上被取消（误报太多）。
    static let noisyMinDetections = 10
    static let noisyPrecision = 0.5

    /// 按个人记录调整后的档位；nil = 不调整。有氧和「请手动记录」不会被调整（后者手表不再识别，也就没有新数据）。
    static func adjusted(base: BojiSenseTier, stats: BojiSenseExerciseStats?) -> BojiSenseTier? {
        guard let stats else { return nil }
        switch base {
        case .cardio, .unsupported:
            return nil
        case .autoCount:
            if stats.counted >= demoteMinCounted, let rate = stats.within1Rate, rate < demoteWithin1 { return .autoSet }
            return nil
        case .autoSet:
            if stats.detections >= noisyMinDetections, let precision = stats.precision, precision < noisyPrecision { return .unsupported }
            if stats.counted >= promoteMinCounted, let rate = stats.within1Rate, rate >= promoteWithin1 { return .autoCount }
            return nil
        }
    }
}

// MARK: 训练后复核

struct BojiSenseReviewIssue: Codable, Identifiable, Equatable, Sendable {
    /// = setID。
    var id: UUID
    var exerciseID: UUID
    var exerciseName: String
    var setNumber: Int
    var recordedReps: Int
    var suggestedReps: Int?
    var reason: String
    /// "rules" 本机规则 / "ai" 大模型复核。
    var source: String
}

enum BojiSenseReview {
    struct SetInfo: Sendable {
        var setID: UUID
        var exerciseID: UUID
        var exerciseName: String
        var setNumber: Int
        var recordedReps: Int
        var plannedReps: Int
        var outcome: BojiSenseOutcome?
    }

    static let maximumIssues = 8

    /// 只看手表记下的组（有识别结果、已确认）。每组最多一条原因，按严重程度取第一条。
    static func issues(for sets: [SetInfo]) -> [BojiSenseReviewIssue] {
        let watched = sets.filter { info in
            guard let outcome = info.outcome else { return false }
            return outcome.result == .confirmed || outcome.result == .adjusted
        }
        guard !watched.isEmpty else { return [] }
        let byExercise = Dictionary(grouping: watched, by: \.exerciseID)
        var issues: [BojiSenseReviewIssue] = []
        for info in watched.sorted(by: { ($0.outcome?.detectedAt ?? .distantPast) < ($1.outcome?.detectedAt ?? .distantPast) }) {
            guard let outcome = info.outcome, outcome.correctedInReview != true, outcome.reviewedAt == nil else { continue }
            let siblings = byExercise[info.exerciseID] ?? []
            if let issue = firstIssue(info, outcome: outcome, siblings: siblings) {
                issues.append(issue)
                if issues.count >= maximumIssues { break }
            }
        }
        return issues
    }

    private static func firstIssue(_ info: SetInfo, outcome: BojiSenseOutcome, siblings: [SetInfo]) -> BojiSenseReviewIssue? {
        func make(_ reason: String, suggested: Int?) -> BojiSenseReviewIssue {
            let suggestion = suggested.flatMap { $0 != info.recordedReps && (1...100).contains($0) ? $0 : nil }
            return BojiSenseReviewIssue(id: info.setID, exerciseID: info.exerciseID, exerciseName: info.exerciseName,
                                        setNumber: info.setNumber, recordedReps: info.recordedReps,
                                        suggestedReps: suggestion, reason: reason, source: "rules")
        }
        let usedDetection = outcome.tier == .autoCount && outcome.detectedReps == info.recordedReps && outcome.result == .confirmed
        let planned = info.plannedReps

        // 1. 两次识别间隔太短：多半是一组被切成了两组。
        if let previous = siblings.compactMap(\.outcome).filter({ $0.id != outcome.id && $0.detectedAt < outcome.detectedAt })
            .max(by: { $0.detectedAt < $1.detectedAt }) {
            let gap = outcome.detectedAt.timeIntervalSince(previous.detectedAt)
            if gap < 25 {
                return make("和上一组只隔了 \(Int(gap.rounded())) 秒，可能是一组被拆成了两组", suggested: nil)
            }
        }
        guard usedDetection else { return nil }
        // 2. 手表自己都不太确定，用户也没改。
        if let confidence = outcome.repConfidence, confidence < 0.7 {
            return make("手表这组数得不太确定，确认一下次数", suggested: planned > 0 ? planned : nil)
        }
        // 3. 节奏不像正常动作。
        if let tempo = outcome.tempoSecondsPerRep, tempo < 0.8 || tempo > 6 {
            return make(String(format: "每次动作约 %.1f 秒，不太像正常节奏，次数可能多数或少数", tempo), suggested: planned > 0 ? planned : nil)
        }
        // 4. 和同动作其它组差很多。
        let others = siblings.filter { $0.setID != info.setID }.map(\.recordedReps).sorted()
        if others.count >= 2 {
            let median = others[others.count / 2]
            let gap = abs(info.recordedReps - median)
            if median > 0, gap >= max(3, Int((Double(median) * 0.4).rounded())) {
                return make("和这个动作的其它组（大多 \(median) 次）差得比较多", suggested: median)
            }
        }
        // 5. 和计划差很多。
        if planned >= 3 {
            let gap = abs(info.recordedReps - planned)
            if gap >= max(3, Int((Double(planned) * 0.4).rounded())) {
                return make(info.recordedReps < planned ? "比计划少了 \(gap) 次" : "比计划多了 \(gap) 次", suggested: planned)
            }
        }
        return nil
    }
}

// MARK: - 离线评测

/// 一组带真值的数据（评测用）。离线数据集先切成「一组一条」再喂进来。
struct BojiSenseLabeledSet: Codable, Sendable {
    var id: String
    /// 受试者匿名编号（统计「多少人」）。
    var subject: String
    var exerciseName: String
    var libraryID: String?
    var trueReps: Int
    var sampleRateHz: Double
    /// 单位：加速度 g（含重力），角速度 rad/s，设备坐标系。
    var samples: [BojiSenseMotionSample]
    /// recofit / mmfit / boji。
    var source: String

    enum CodingKeys: String, CodingKey {
        case id, subject, exerciseName = "exercise_name", libraryID = "library_id", trueReps = "true_reps"
        case sampleRateHz = "sample_rate_hz", samples, source
    }
}

struct BojiSenseEvaluationRow: Codable, Sendable {
    var key: String
    var exerciseName: String
    var libraryID: String?
    var sets: Int
    var subjects: Int
    var within1: Int
    var exact: Int
    var absErrorSum: Int
    /// 识别器在这一组结束后发出了「一组完成」的比例（分组能力）。
    var detectorFired: Int
    var tunedWithin1: Int?
    var tunedParameters: BojiRepCounterParameters?
    var currentTier: BojiSenseTier
    var recommendedTier: BojiSenseTier
    var note: String

    var within1Rate: Double { sets > 0 ? Double(within1) / Double(sets) : 0 }
    var firedRate: Double { sets > 0 ? Double(detectorFired) / Double(sets) : 0 }

    enum CodingKeys: String, CodingKey {
        case key, exerciseName = "exercise_name", libraryID = "library_id", sets, subjects, within1, exact
        case absErrorSum = "abs_error_sum", detectorFired = "detector_fired", tunedWithin1 = "tuned_within1"
        case tunedParameters = "tuned_parameters", currentTier = "current_tier", recommendedTier = "recommended_tier", note
    }
}

struct BojiSenseEvaluationReport: Codable, Sendable {
    var generatedAt: String
    var totalSets: Int
    var rows: [BojiSenseEvaluationRow]

    enum CodingKeys: String, CodingKey { case generatedAt = "generated_at", totalSets = "total_sets", rows }
}

enum BojiSenseEvaluator {
    /// 放进「自动计次」的门槛：至少 30 组、10 个人，±1 次以内 ≥ 90%，而且分组也稳（识别器发出完成 ≥ 90%）。
    static let minSets = 30
    static let minSubjects = 10
    static let countThreshold = 0.9
    static let firedForCount = 0.9
    /// 放进「自动分组」的门槛：识别器发出完成 ≥ 85%。
    static let firedForSet = 0.85

    static func evaluate(_ sets: [BojiSenseLabeledSet], tune: Bool = true) -> BojiSenseEvaluationReport {
        let prepared = sets.compactMap { set -> BojiSenseLabeledSet? in
            guard set.trueReps > 0, set.samples.count >= 20 else { return nil }
            var copy = set
            copy.samples = resample(set.samples, from: set.sampleRateHz, to: 50)
            copy.sampleRateHz = 50
            return copy
        }
        let grouped = Dictionary(grouping: prepared) { BojiSenseExerciseKey.make(libraryID: $0.libraryID, name: $0.exerciseName) }
        var rows: [BojiSenseEvaluationRow] = []
        for (key, items) in grouped {
            let name = items[0].exerciseName
            let current = BojiSenseTier.tier(exerciseName: name, muscle: "", isCardio: false)
            let family = BojiMotionFamily.infer(exerciseName: name, muscle: "", isCardio: false)
            let evalContext = BojiExerciseKinematicContext.infer(
                exerciseName: name,
                muscle: "",
                targetWeightKg: 0,
                targetReps: 10,
                expectedFamily: family
            )
            let standard = BojiRepCounter(kinematicContext: evalContext)
            var within1 = 0, exact = 0, absError = 0, fired = 0
            for item in items {
                let counted = standard.countReps(samples: item.samples, sampleRateHz: 50).reps
                let error = abs(counted - item.trueReps)
                absError += error
                if error == 0 { exact += 1 }
                if error <= 1 { within1 += 1 }
                if detectorFires(item, name: name) { fired += 1 }
            }
            var row = BojiSenseEvaluationRow(
                key: key, exerciseName: name, libraryID: items[0].libraryID, sets: items.count,
                subjects: Set(items.map(\.subject)).count, within1: within1, exact: exact, absErrorSum: absError,
                detectorFired: fired, tunedWithin1: nil, tunedParameters: nil,
                currentTier: current, recommendedTier: current, note: ""
            )
            if tune, items.count >= 10 {
                let (parameters, best) = tuneParameters(items)
                if best > within1 {
                    row.tunedWithin1 = best
                    row.tunedParameters = parameters
                }
            }
            recommend(&row)
            rows.append(row)
        }
        rows.sort { $0.sets > $1.sets }
        return BojiSenseEvaluationReport(generatedAt: ISO8601DateFormatter().string(from: Date()), totalSets: prepared.count, rows: rows)
    }

    private static func recommend(_ row: inout BojiSenseEvaluationRow) {
        guard row.currentTier != .cardio else { row.recommendedTier = .cardio; row.note = "有氧不靠手腕记组"; return }
        guard row.sets >= minSets, row.subjects >= minSubjects else {
            row.recommendedTier = row.currentTier
            row.note = "数据不够（\(row.subjects) 人 \(row.sets) 组，需要 \(minSubjects) 人 \(minSets) 组），维持现状"
            return
        }
        let bestWithin1 = max(row.within1, row.tunedWithin1 ?? 0)
        let countRate = Double(bestWithin1) / Double(row.sets)
        if countRate >= countThreshold, row.firedRate >= firedForCount {
            row.recommendedTier = .autoCount
            row.note = String(format: "±1 次 %.0f%%，分组 %.0f%%", countRate * 100, row.firedRate * 100)
        } else if row.firedRate >= firedForSet {
            row.recommendedTier = .autoSet
            row.note = String(format: "分组 %.0f%%，计次 ±1 只有 %.0f%%", row.firedRate * 100, countRate * 100)
        } else {
            row.recommendedTier = .unsupported
            row.note = String(format: "分组只有 %.0f%%", row.firedRate * 100)
        }
    }

    /// 评测共用一个分类器（App 里会加载 Core ML 模型，命令行里没有模型就走规则）。
    private static let sharedClassifier = BojiMotionFamilyClassifier()

    /// 把一组动作前后各垫 4 秒「静止」喂给识别器，看它会不会发出「一组完成」。
    static func detectorFires(_ set: BojiSenseLabeledSet, name: String) -> Bool {
        let samples = set.samples
        guard let first = samples.first, let last = samples.last else { return false }
        let n = Double(samples.count)
        var gx = samples.reduce(0) { $0 + $1.ax } / n
        var gy = samples.reduce(0) { $0 + $1.ay } / n
        var gz = samples.reduce(0) { $0 + $1.az } / n
        let norm = max(1e-6, sqrt(gx * gx + gy * gy + gz * gz))
        gx /= norm; gy /= norm; gz /= norm
        let dt = 1.0 / 50.0
        let pad = 200
        var stream: [BojiSenseMotionSample] = []
        for i in 0..<pad {
            stream.append(BojiSenseMotionSample(t: first.t - Double(pad - i) * dt, ax: gx, ay: gy, az: gz, gx: 0, gy: 0, gz: 0))
        }
        stream.append(contentsOf: samples)
        for i in 1...pad {
            stream.append(BojiSenseMotionSample(t: last.t + Double(i) * dt, ax: gx, ay: gy, az: gz, gx: 0, gy: 0, gz: 0))
        }
        let family = BojiMotionFamily.infer(exerciseName: name, muscle: "", isCardio: false)
        let evalContext = BojiExerciseKinematicContext.infer(
            exerciseName: name,
            muscle: "",
            targetWeightKg: 0,
            targetReps: set.trueReps,
            expectedFamily: family
        )
        let detector = WatchSetMotionDetector(
            expectedFamily: family,
            sampleRateHz: 50,
            classifier: sharedClassifier,
            kinematicContext: evalContext
        )
        var completed = 0
        for sample in stream where detector.ingest(sample).phase == .setCompleted { completed += 1 }
        // 只发出一次才算分组对了（发两次 = 一组被切成两组）。
        return completed == 1
    }

    /// 小网格搜计次参数，返回 ±1 次以内组数最多的那组参数。
    static func tuneParameters(_ sets: [BojiSenseLabeledSet]) -> (BojiRepCounterParameters, Int) {
        var best = BojiRepCounterParameters.standard
        var bestScore = -1
        let sampleName = sets.first?.exerciseName ?? ""
        let family = BojiMotionFamily.infer(exerciseName: sampleName, muscle: "", isCardio: false)
        let evalContext = BojiExerciseKinematicContext.infer(
            exerciseName: sampleName,
            muscle: "",
            targetWeightKg: 0,
            targetReps: 10,
            expectedFamily: family
        )
        for smoothing in [0.05, 0.08, 0.12] {
            for prominence in [0.22, 0.27, 0.32, 0.38] {
                for extrema in [0.25, 0.35, 0.5] {
                    for minCycle in [0.5, 0.7, 1.0] {
                        var p = BojiRepCounterParameters.standard
                        p.smoothingSeconds = smoothing
                        p.prominenceRatio = prominence
                        p.minExtremaSeconds = extrema
                        p.minCycleSeconds = minCycle
                        let counter = BojiRepCounter(parameters: p, kinematicContext: evalContext)
                        var score = 0
                        for set in sets where abs(counter.countReps(samples: set.samples, sampleRateHz: 50).reps - set.trueReps) <= 1 {
                            score += 1
                        }
                        if score > bestScore { bestScore = score; best = p }
                    }
                }
            }
        }
        return (best, max(0, bestScore))
    }

    /// 线性插值重采样到目标频率（数据集是 100Hz / 25Hz 时用）。
    static func resample(_ samples: [BojiSenseMotionSample], from source: Double, to target: Double) -> [BojiSenseMotionSample] {
        guard samples.count >= 2, source > 0, abs(source - target) > 0.5 else { return samples }
        let start = samples[0].t
        let end = samples[samples.count - 1].t
        guard end > start else { return samples }
        let step = 1.0 / target
        var out: [BojiSenseMotionSample] = []
        var j = 0
        var t = start
        while t <= end {
            while j < samples.count - 2 && samples[j + 1].t < t { j += 1 }
            let a = samples[j], b = samples[j + 1]
            let span = max(1e-9, b.t - a.t)
            let k = max(0, min(1, (t - a.t) / span))
            func mix(_ x: Double, _ y: Double) -> Double { x + (y - x) * k }
            let ux = (a.ux != nil && b.ux != nil) ? mix(a.ux!, b.ux!) : nil
            let uy = (a.uy != nil && b.uy != nil) ? mix(a.uy!, b.uy!) : nil
            let uz = (a.uz != nil && b.uz != nil) ? mix(a.uz!, b.uz!) : nil
            out.append(BojiSenseMotionSample(t: t, ax: mix(a.ax, b.ax), ay: mix(a.ay, b.ay), az: mix(a.az, b.az),
                                             gx: mix(a.gx, b.gx), gy: mix(a.gy, b.gy), gz: mix(a.gz, b.gz),
                                             ux: ux, uy: uy, uz: uz))
            t += step
        }
        return out
    }

    /// 评测报告 → 档位规则（只收录数据够的动作；计次参数只在自动计次档、而且调参后更好时带上）。
    static func tierRules(from report: BojiSenseEvaluationReport, version: Int, minBuild: Int = 188) -> BojiSenseTierRules {
        let rules = report.rows.compactMap { row -> BojiSenseTierRules.Rule? in
            guard row.sets >= minSets, row.subjects >= minSubjects, row.recommendedTier != .cardio else { return nil }
            let evidence = "\(row.subjects) 人 \(row.sets) 组：" + row.note
            return BojiSenseTierRules.Rule(
                libraryID: row.libraryID,
                keyword: row.libraryID == nil ? row.exerciseName : nil,
                tier: row.recommendedTier,
                repCounter: row.recommendedTier == .autoCount ? row.tunedParameters : nil,
                minBuild: minBuild,
                evidence: evidence
            )
        }
        return BojiSenseTierRules(version: version, publishedAt: ISO8601DateFormatter().string(from: Date()), rules: rules)
    }
}

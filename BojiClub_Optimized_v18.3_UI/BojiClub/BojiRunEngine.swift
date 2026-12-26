import Foundation
import SwiftUI
import UIKit
import CoreLocation
import CoreMotion
import AVFoundation
import Combine

// MARK: - 跑步模式、目标与轨迹模型

enum BojiRunMode: String, Codable, CaseIterable, Identifiable {
    case outdoor = "outdoor"
    case treadmill = "treadmill"

    /// #4：从「选择有氧」点了跑步机 / 户外跑步后，下一次打开的跑步工作台直接进对应模式并锁定，
    /// 不再让用户在工作台里再选一遍（原来两个入口都叫「跑步」，进去还要切换，经常选错）。
    @MainActor static var requestedLaunchMode: BojiRunMode?

    var id: String { rawValue }
    var title: String {
        switch self {
        case .outdoor: return "户外跑步"
        case .treadmill: return "跑步机"
        }
    }
    var badge: String {
        switch self {
        case .outdoor: return "户外 GPS"
        case .treadmill: return "室内跑步机"
        }
    }
    var icon: String {
        switch self {
        case .outdoor: return "figure.run"
        case .treadmill: return "figure.run.treadmill"
        }
    }
}

enum BojiRunGoal: Equatable, Codable {
    case free
    case distanceKM(Double)
    case durationMinutes(Int)
    case targetPaceSeconds(Int)

    var title: String {
        switch self {
        case .free: return "自由跑"
        case .distanceKM(let km): return "\(km.formatted(.number.precision(.fractionLength(0...1)))) km"
        case .durationMinutes(let mins): return "\(mins) 分钟"
        case .targetPaceSeconds(let sec): return "目标配速 \(BojiRunMath.paceLabel(secondsPerKM: sec))"
        }
    }

    func progress(elapsedSeconds: Int, distanceKM: Double) -> Double? {
        switch self {
        case .free, .targetPaceSeconds:
            return nil
        case .distanceKM(let target) where target > 0:
            return min(1.0, max(0.0, distanceKM / target))
        case .durationMinutes(let mins) where mins > 0:
            return min(1.0, max(0.0, Double(elapsedSeconds) / Double(mins * 60)))
        default:
            return nil
        }
    }
}

enum BojiRunGPSSignal: Equatable {
    case unknown
    case denied
    case searching
    case fair(Double)
    case strong(Double)

    var label: String {
        switch self {
        case .unknown: return "准备定位"
        case .denied: return "定位权限未开启"
        case .searching: return "正在搜星定位…"
        case .fair(let acc): return "GPS 信号一般 (±\(Int(acc.rounded()))m)"
        case .strong(let acc): return "GPS 信号良好 (±\(Int(acc.rounded()))m)"
        }
    }

    var tint: Color {
        switch self {
        case .strong: return BojiColor.emerald
        case .fair, .searching: return .orange
        case .denied: return .red
        case .unknown: return BojiColor.textSecondary
        }
    }

    var bars: Int {
        switch self {
        case .strong: return 3
        case .fair: return 2
        case .searching: return 1
        case .unknown, .denied: return 0
        }
    }
}

struct RunTrackPoint: Codable, Equatable, Identifiable {
    var id: TimeInterval { timestamp }
    var timestamp: TimeInterval
    var latitude: Double
    var longitude: Double
    var altitude: Double
    var speedMPS: Double
    var paceSecondsPerKM: Int?
    var heartRate: Int?
    var cadenceSPM: Int?
    var distanceKM: Double

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

struct BojiRunRecord: Codable, Identifiable, Equatable {
    var id: UUID
    var accountID: Int
    var dateKey: String
    var exerciseID: UUID?
    var exerciseName: String
    var mode: BojiRunMode
    var startedAt: Date
    var endedAt: Date
    var durationSeconds: Int
    var pausedSeconds: Int
    var distanceKM: Double
    var calories: Double
    var avgPaceSeconds: Int
    var bestPaceSeconds: Int
    var avgHeartRate: Int?
    var maxHeartRate: Int?
    var avgCadenceSPM: Int?
    var elevationGainMeters: Double
    var elevationLossMeters: Double
    var splits: [RunSplitRecord]
    var points: [RunTrackPoint]
    var source: String
    var watchHealthWorkoutID: UUID? = nil
}

struct BojiRunDraft: Codable, Equatable {
    var id: UUID
    var accountID: Int
    var dateKey: String
    var exerciseID: UUID?
    var exerciseName: String
    var mode: BojiRunMode
    var goal: BojiRunGoal
    var startedAt: Date
    var accumulatedActiveSeconds: TimeInterval
    var runningSince: Date?
    var pausedSeconds: TimeInterval
    var isPaused: Bool
    var distanceKM: Double
    var elevationGainMeters: Double
    var elevationLossMeters: Double
    var points: [RunTrackPoint]
    var splits: [RunSplitRecord]
    var updatedAt: Date
}

// MARK: - 跑步数学、轨迹滤噪与分段计算

enum BojiRunMath {
    static func haversineMeters(lat1: Double, lon1: Double, lat2: Double, lon2: Double) -> Double {
        let r = 6_371_000.0
        let dLat = (lat2 - lat1) * .pi / 180.0
        let dLon = (lon2 - lon1) * .pi / 180.0
        let a = sin(dLat / 2) * sin(dLat / 2)
            + cos(lat1 * .pi / 180.0) * cos(lat2 * .pi / 180.0) * sin(dLon / 2) * sin(dLon / 2)
        let c = 2 * atan2(sqrt(a), sqrt(max(0, 1 - a)))
        return r * c
    }

    /// 过滤精度过差（>28m）与 GPS 瞬移跳点（>11.5 m/s）。
    static func shouldAcceptLocation(_ location: CLLocation, previous: CLLocation?) -> Bool {
        guard location.horizontalAccuracy >= 0, location.horizontalAccuracy <= 28 else { return false }
        guard CLLocationCoordinate2DIsValid(location.coordinate) else { return false }
        guard let previous else { return true }
        let dt = location.timestamp.timeIntervalSince(previous.timestamp)
        guard dt >= 0.35 else { return false }
        let dist = location.distance(from: previous)
        if dist < 1.2 { return false }
        let impliedSpeed = dist / dt
        return impliedSpeed <= 11.5
    }

    static func estimateCalories(bodyWeightKG: Double, distanceKM: Double, durationSeconds: Int) -> Double {
        let weight = (bodyWeightKG >= 35 && bodyWeightKG <= 200) ? bodyWeightKG : 65.0
        if distanceKM > 0.05 {
            return (weight * distanceKM * 1.036).rounded()
        }
        let hours = max(0, Double(durationSeconds)) / 3600.0
        return (weight * 8.5 * hours).rounded()
    }

    static func paceSecondsPerKM(durationSeconds: Int, distanceKM: Double) -> Int? {
        guard durationSeconds > 0, distanceKM >= 0.03 else { return nil }
        let raw = Double(durationSeconds) / distanceKM
        guard raw.isFinite, raw >= 90, raw <= 2400 else { return nil }
        return Int(raw.rounded())
    }

    static func paceLabel(secondsPerKM: Int?) -> String {
        guard let secondsPerKM, secondsPerKM > 0 else { return "—" }
        let clamped = min(3599, max(60, secondsPerKM))
        return String(format: "%d'%02d\"", clamped / 60, clamped % 60)
    }

    static func clockLabel(seconds: Int) -> String {
        let safe = max(0, seconds)
        let h = safe / 3600
        let m = (safe % 3600) / 60
        let s = safe % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    static func paceTint(paceSeconds: Int?, averagePace: Int) -> Color {
        guard let pace = paceSeconds, averagePace > 0 else { return BojiColor.emerald }
        let diff = pace - averagePace
        if diff <= -10 { return BojiColor.emerald }
        if diff <= 15 { return Color(red: 0.14, green: 0.58, blue: 0.96) }
        return .orange
    }

    /// 降采样轨迹点，避免 MapPolyline 与 Swift Charts 因上千个点阻塞主线程。
    static func downsamplePoints(_ points: [RunTrackPoint], maxCount: Int) -> [RunTrackPoint] {
        guard points.count > maxCount, maxCount >= 2 else { return points }
        var result: [RunTrackPoint] = []
        result.reserveCapacity(maxCount)
        let step = Double(points.count - 1) / Double(maxCount - 1)
        for i in 0..<maxCount {
            let idx = min(points.count - 1, Int((Double(i) * step).rounded()))
            result.append(points[idx])
        }
        return result
    }

    /// 由轨迹点按整公里切片；无轨迹时按均速回推室内分段。
    static func computeSplits(
        from points: [RunTrackPoint],
        totalDurationSeconds: Int,
        totalDistanceKM: Double
    ) -> [RunSplitRecord] {
        guard totalDistanceKM >= 0.1, totalDurationSeconds > 0 else { return [] }
        if points.count >= 2 {
            var splits: [RunSplitRecord] = []
            var nextKM = 1.0
            var segStartIndex = 0
            for idx in 1..<points.count {
                let pt = points[idx]
                if pt.distanceKM >= nextKM {
                    let startPt = points[segStartIndex]
                    let segDist = max(0.05, pt.distanceKM - startPt.distanceKM)
                    let segSecs = max(1, Int((pt.timestamp - startPt.timestamp).rounded()))
                    let pace = paceSecondsPerKM(durationSeconds: segSecs, distanceKM: segDist) ?? Int((Double(segSecs) / segDist).rounded())
                    let hrs = points[segStartIndex...idx].compactMap(\.heartRate)
                    let cads = points[segStartIndex...idx].compactMap(\.cadenceSPM)
                    let elev = pt.altitude - startPt.altitude
                    splits.append(RunSplitRecord(
                        kmIndex: splits.count + 1,
                        durationSeconds: segSecs,
                        distanceKM: (segDist * 100).rounded() / 100,
                        paceSecondsPerKM: pace,
                        elevationDeltaMeters: elev.isFinite ? (elev * 10).rounded() / 10 : nil,
                        avgHeartRate: hrs.isEmpty ? nil : hrs.reduce(0, +) / hrs.count,
                        avgCadenceSPM: cads.isEmpty ? nil : cads.reduce(0, +) / cads.count
                    ))
                    segStartIndex = idx
                    nextKM += 1.0
                }
            }
            if let last = points.last {
                let startPt = points[segStartIndex]
                let remDist = last.distanceKM - startPt.distanceKM
                if remDist >= 0.08 {
                    let remSecs = max(1, Int((last.timestamp - startPt.timestamp).rounded()))
                    let pace = paceSecondsPerKM(durationSeconds: remSecs, distanceKM: remDist) ?? Int((Double(remSecs) / remDist).rounded())
                    let hrs = points[segStartIndex...].compactMap(\.heartRate)
                    let cads = points[segStartIndex...].compactMap(\.cadenceSPM)
                    splits.append(RunSplitRecord(
                        kmIndex: splits.count + 1,
                        durationSeconds: remSecs,
                        distanceKM: (remDist * 100).rounded() / 100,
                        paceSecondsPerKM: pace,
                        elevationDeltaMeters: ((last.altitude - startPt.altitude) * 10).rounded() / 10,
                        avgHeartRate: hrs.isEmpty ? nil : hrs.reduce(0, +) / hrs.count,
                        avgCadenceSPM: cads.isEmpty ? nil : cads.reduce(0, +) / cads.count
                    ))
                }
            }
            if !splits.isEmpty { return splits }
        }

        let avgPace = paceSecondsPerKM(durationSeconds: totalDurationSeconds, distanceKM: totalDistanceKM) ?? 360
        let fullKM = Int(floor(totalDistanceKM))
        var synthetic: [RunSplitRecord] = []
        if fullKM >= 1 {
            for km in 1...fullKM {
                synthetic.append(RunSplitRecord(
                    kmIndex: km,
                    durationSeconds: avgPace,
                    distanceKM: 1.0,
                    paceSecondsPerKM: avgPace
                ))
            }
        }
        let remainder = totalDistanceKM - Double(fullKM)
        if remainder >= 0.08 {
            let secs = max(1, Int((Double(avgPace) * remainder).rounded()))
            synthetic.append(RunSplitRecord(
                kmIndex: fullKM + 1,
                durationSeconds: secs,
                distanceKM: (remainder * 100).rounded() / 100,
                paceSecondsPerKM: avgPace
            ))
        }
        return synthetic
    }
}

// MARK: - 本地轨迹存储（应用支持目录加密保护）

@MainActor
final class BojiRunTrackStore: ObservableObject {
    static let shared = BojiRunTrackStore()

    @Published private(set) var records: [BojiRunRecord] = []
    @Published private(set) var pendingDraft: BojiRunDraft?
    private(set) var accountID: Int?
    var memberWritesAllowed = true

    private init() {}

    func activate(accountID: Int?) {
        guard self.accountID != accountID else { return }
        self.accountID = accountID
        load()
    }

    func saveRecord(_ record: BojiRunRecord) {
        guard memberWritesAllowed else {
            let record = record
            Task { @MainActor in
                EnvelopePresenter.shared.arm(.saveRun) { BojiRunTrackStore.shared.saveRecord(record) }
            }
            return
        }
        _ = writeRecord(record)
    }

    func importWatchRecord(_ record: BojiRunRecord) -> Bool {
        guard memberWritesAllowed, accountID == record.accountID else { return false }
        if let saved = records.first(where: { $0.id == record.id }) {
            // A delivery retry must not undo a later treadmill calibration on iPhone.
            if saved.watchHealthWorkoutID == nil, let healthID = record.watchHealthWorkoutID {
                var updated = saved
                updated.watchHealthWorkoutID = healthID
                return writeRecord(updated)
            }
            return true
        }
        return writeRecord(record)
    }

    private func writeRecord(_ record: BojiRunRecord) -> Bool {
        let before = records
        if let index = records.firstIndex(where: { $0.id == record.id }) { records[index] = record }
        else { records.append(record) }
        records.sort { $0.startedAt > $1.startedAt }
        if records.count > 400 { records = Array(records.prefix(400)) }
        guard persistRecords() else { records = before; return false }
        return true
    }

    func deleteRecord(id: UUID) {
        records.removeAll { $0.id == id }
        persistRecords()
    }

    func record(id: UUID?) -> BojiRunRecord? {
        guard let id else { return nil }
        return records.first { $0.id == id }
    }

    func record(for exerciseID: UUID, dateKey: String) -> BojiRunRecord? {
        records.first { $0.exerciseID == exerciseID && $0.dateKey == dateKey }
    }

    func records(in dateKeys: Set<String>) -> [BojiRunRecord] {
        records.filter { dateKeys.contains($0.dateKey) }.sorted { $0.startedAt > $1.startedAt }
    }

    func saveDraft(_ draft: BojiRunDraft?) {
        pendingDraft = draft
        guard let url = draftURL() else { return }
        if let draft {
            try? ensureFolder(url)
            if let data = try? JSONEncoder().encode(draft) {
                try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            }
        } else {
            try? FileManager.default.removeItem(at: url)
        }
    }

    @discardableResult
    func eraseAccountData(_ targetID: Int) -> Bool {
        let base = folderURL()
        let recFile = base?.appendingPathComponent("run_records_\(targetID).json")
        let draftFile = base?.appendingPathComponent("run_draft_\(targetID).json")
        if let recFile { try? FileManager.default.removeItem(at: recFile) }
        if let draftFile { try? FileManager.default.removeItem(at: draftFile) }
        if accountID == targetID {
            records = []
            pendingDraft = nil
        }
        return true
    }

    private func load() {
        guard let recURL = recordsURL() else {
            records = []
            pendingDraft = nil
            return
        }
        if let data = try? Data(contentsOf: recURL),
           let decoded = try? JSONDecoder().decode([BojiRunRecord].self, from: data) {
            records = decoded.sorted { $0.startedAt > $1.startedAt }
        } else {
            records = []
        }
        if let dURL = draftURL(),
           let data = try? Data(contentsOf: dURL),
           let decoded = try? JSONDecoder().decode(BojiRunDraft.self, from: data) {
            pendingDraft = decoded
            if let current = (try? FileManager.default.attributesOfItem(atPath: dURL.path)[.protectionKey]) as? FileProtectionType,
               current == .complete {
                try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: dURL.path)
            }
        } else {
            pendingDraft = nil
        }
    }

    @discardableResult
    private func persistRecords() -> Bool {
        guard let url = recordsURL() else { return false }
        do {
            try ensureFolder(url)
            let data = try JSONEncoder().encode(records)
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return true
        } catch {
            return false
        }
    }

    private func ensureFolder(_ fileURL: URL) throws {
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutableDir = dir
        try? mutableDir.setResourceValues(values)
    }

    private func folderURL() -> URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("BojiClub/Running", isDirectory: true)
    }

    private func recordsURL() -> URL? {
        guard let accountID else { return nil }
        return folderURL()?.appendingPathComponent("run_records_\(accountID).json")
    }

    private func draftURL() -> URL? {
        guard let accountID else { return nil }
        return folderURL()?.appendingPathComponent("run_draft_\(accountID).json")
    }
}

// MARK: - 实时跑步驾驶舱引擎

@MainActor
final class BojiRunEngine: NSObject, ObservableObject, CLLocationManagerDelegate {
    enum RunPhase: Equatable {
        case idle
        case countdown(Int)
        case running
        case paused(auto: Bool)
        case finishing
    }

    static let shared = BojiRunEngine()

    @Published var isPresentingCockpit = false
    /// BUILD170：驾驶舱被意外收起（上层页面被关掉、呈现失败）但跑步仍在进行时为 true，
    /// 由首页顶部横幅提供「回到跑步」，不再在下次启动时突然弹出。
    @Published private(set) var cockpitMinimized = false
    @Published private(set) var phase: RunPhase = .idle
    /// 地图用的轨迹。精度放宽，不计入里程。
    @Published private(set) var routeCoordinates: [CLLocationCoordinate2D] = []
    private var countdownArmed = false
    @Published private(set) var mode: BojiRunMode = .outdoor
    @Published private(set) var goal: BojiRunGoal = .free
    @Published var autoPauseEnabled: Bool = true
    @Published var voiceCoachEnabled: Bool = true
    @Published var airpodsAssistEnabled: Bool = false
    @Published var isLocked: Bool = false

    @Published private(set) var gpsSignal: BojiRunGPSSignal = .unknown
    @Published private(set) var authorizationStatus: CLAuthorizationStatus = .notDetermined
    @Published private(set) var elapsedSeconds: Int = 0
    @Published private(set) var pausedSeconds: Int = 0
    @Published private(set) var distanceKM: Double = 0
    @Published private(set) var currentPaceSeconds: Int? = nil
    @Published private(set) var averagePaceSeconds: Int? = nil
    @Published private(set) var currentHeartRate: Int = 0
    /// BUILD188 #12：手表已配对、装了 App，但开跑 10 秒后还没收到手表数据。
    @Published private(set) var watchHeartRateSilent = false
    @Published private(set) var currentCadenceSPM: Int = 0
    @Published private(set) var calories: Double = 0
    @Published private(set) var elevationGainMeters: Double = 0
    @Published private(set) var elevationLossMeters: Double = 0
    @Published private(set) var points: [RunTrackPoint] = []
    @Published private(set) var splits: [RunSplitRecord] = []
    @Published private(set) var completedRecordForSummary: BojiRunRecord? = nil
    @Published private(set) var needsTreadmillCalibration: BojiRunRecord? = nil
    /// 这场跑步是 Apple Watch 发起的：手机只镜像手表的实时数据，不采集定位 / 计步，暂停和结束都在手表上操作。
    @Published private(set) var isWatchDriven = false
    /// 手表发起的跑步：手表的实时数据是否还在来（超过 12 秒没更新算断开）。
    @Published private(set) var watchLinkFresh = false

    private let locationManager = CLLocationManager()
    private let pedometer = CMPedometer()
    private let speechQueue = DispatchQueue(label: "com.bojiclub.run.speech", qos: .utility)
    nonisolated(unsafe) private let synthesizer = AVSpeechSynthesizer()
    nonisolated(unsafe) private let speechDelegate = RunSpeechSessionDelegate()
    nonisolated(unsafe) private let zhVoice = AVSpeechSynthesisVoice(language: "zh-CN")

    private var activeRunID = UUID()
    /// 手表发起的那一场跑步的 id；nil 表示当前不是手表发起的跑步。
    private var watchDrivenRunID: UUID?
    /// 手机是什么时候接入手表这场跑步的。只认这之后到达的手表遥测，避免把上一场留下的旧数据当成这一场的。
    private var watchAdoptedAt = Date.distantPast
    private var watchStaleSince = Date.distantPast
    private var targetDate = Date()
    private var linkedExerciseID: UUID?
    private var exerciseName = "户外跑步"
    private var startedAt = Date()
    private var accumulatedActive: TimeInterval = 0
    private var runningSince: Date?
    private var pauseBeganAt: Date?
    private var accumulatedPaused: TimeInterval = 0
    private var lastLocation: CLLocation?
    private var latestUserCoordinate: CLLocationCoordinate2D?
    private var stationaryBeganAt: Date?
    private var resumedMovementCount = 0
    private var lastAnnouncedKM = 0
    private var goalReachedAnnounced = false
    private var heartRateSamples: [Int] = []
    private var cadenceSamples: [Int] = []
    private var bodyWeightKG: Double = 65.0
    private var lastLiveActivityPush = Date.distantPast
    private var lastDraftPersist = Date.distantPast
    private var lastPedometerCadenceAt = Date.distantPast
    /// BUILD188 #12 R2 / R5：计步器给的步频（不混 AirPods 的），用来判断「真停下了」和「又跑起来了」。
    private var lastPedometerCadenceSPM = 0
    /// 这次跑步计步器是否给过数据（没有运动权限 / 设备不支持时不能用它判断）。
    private var pedometerSeenThisRun = false
    /// R5：自动暂停中连续几秒步频达标。
    private var pausedCadenceStreak = 0
    /// R5：自动暂停中第一次检测到在移动的位置。
    private var resumeAnchor: CLLocation?
    private var didDisableIdleTimer = false
    private var isPrewarming = false

    private var timerTask: Task<Void, Never>?
    private var countdownTask: Task<Void, Never>?

    private weak var boundStore: AppStore?
    private weak var boundWatch: BojiWatchSyncService?
    private weak var boundAirPods: BojiAirPodsMotionService?

    var isRunActiveOrPaused: Bool {
        switch phase {
        case .running, .paused, .countdown: return true
        default: return false
        }
    }

    var latestCoordinate: CLLocationCoordinate2D? {
        points.last?.coordinate ?? latestUserCoordinate
    }

    override init() {
        super.init()
        locationManager.delegate = self
        locationManager.activityType = .fitness
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
        locationManager.distanceFilter = 5
        locationManager.pausesLocationUpdatesAutomatically = false
        authorizationStatus = locationManager.authorizationStatus
        refreshInitialSignal()
    }

    // MARK: - 预热定位与权限

    func prewarmLocation() {
        authorizationStatus = locationManager.authorizationStatus
        switch authorizationStatus {
        case .notDetermined:
            gpsSignal = .unknown
        case .authorizedWhenInUse, .authorizedAlways:
            isPrewarming = true
            gpsSignal = .searching
            locationManager.startUpdatingLocation()
        case .denied, .restricted:
            gpsSignal = .denied
        @unknown default:
            gpsSignal = .unknown
        }
    }

    func stopPrewarmIfIdle() {
        guard !isRunActiveOrPaused else { return }
        isPrewarming = false
        locationManager.allowsBackgroundLocationUpdates = false
        locationManager.stopUpdatingLocation()
    }

    func requestLocationPermission() {
        if locationManager.authorizationStatus == .notDetermined {
            locationManager.requestWhenInUseAuthorization()
        } else if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    // MARK: - 启动、暂停、恢复与结束

    func startRun(
        date: Date = Date(),
        exerciseID: UUID? = nil,
        exerciseName: String? = nil,
        mode: BojiRunMode,
        goal: BojiRunGoal,
        autoPause: Bool,
        voiceCoach: Bool,
        airpodsAssist: Bool,
        store: AppStore,
        watchSync: BojiWatchSyncService,
        airpods: BojiAirPodsMotionService,
        bodyWeightKG: Double
    ) {
        self.boundStore = store
        self.boundWatch = watchSync
        self.boundAirPods = airpods
        self.bodyWeightKG = (bodyWeightKG >= 35 && bodyWeightKG <= 200) ? bodyWeightKG : 65.0
        // 用户在手机上明确开了一场新的跑步：不再跟着手表上那一场走（否则这一场的暂停 / 结束都会被当成手表驱动而忽略）。
        clearWatchDrivenRun()
        timerTask?.cancel()

        self.activeRunID = UUID()
        self.targetDate = date
        self.linkedExerciseID = exerciseID
        self.exerciseName = exerciseName ?? mode.title
        self.mode = mode
        self.goal = goal
        self.autoPauseEnabled = autoPause
        self.voiceCoachEnabled = voiceCoach
        self.airpodsAssistEnabled = airpodsAssist
        self.isLocked = false

        self.elapsedSeconds = 0
        self.pausedSeconds = 0
        self.distanceKM = 0
        self.currentPaceSeconds = nil
        self.averagePaceSeconds = nil
        self.currentHeartRate = watchSync.liveHeartRateBPM
        self.currentCadenceSPM = 0
        self.calories = 0
        self.elevationGainMeters = 0
        self.elevationLossMeters = 0
        self.points = []
        self.routeCoordinates = []
        self.splits = []
        self.completedRecordForSummary = nil
        self.needsTreadmillCalibration = nil
        self.lastLocation = nil
        self.stationaryBeganAt = nil
        self.resumedMovementCount = 0
        self.lastPedometerCadenceSPM = 0
        self.lastPedometerCadenceAt = .distantPast
        self.pedometerSeenThisRun = false
        self.pausedCadenceStreak = 0
        self.lastAnnouncedKM = 0
        self.goalReachedAnnounced = false
        self.heartRateSamples = []
        self.cadenceSamples = []
        self.accumulatedActive = 0
        self.accumulatedPaused = 0
        self.pauseBeganAt = nil
        self.runningSince = nil

        self.phase = .countdown(3)
        self.countdownArmed = true
        self.cockpitMinimized = false
        self.isPresentingCockpit = true
    }

    /// 跑步页真正出现后再倒计时和播报，避免半屏还没收起时语音先响、页面出不来。
    func noteCockpitAppeared() {
        // 手表发起的跑步距离由手表测量，手机这边不开定位（否则会和手表的距离、配速互相覆盖）。
        if mode == .outdoor, !isWatchDriven { prewarmLocation() }
        guard countdownArmed else { return }
        countdownArmed = false
        startCountdown()
    }

    func skipCountdownAndBegin() {
        countdownArmed = false
        countdownTask?.cancel()
        BojiAppModel.shared.watchSync.cancelStartCountdown()
        beginActiveCollection()
    }

    func togglePause(manual: Bool = true) {
        // 手表发起的跑步：暂停 / 继续在手表上操作，手机这边只跟着显示。
        guard watchDrivenRunID == nil else { return }
        let now = Date()
        switch phase {
        case .running:
            if let since = runningSince {
                accumulatedActive += max(0, now.timeIntervalSince(since))
            }
            runningSince = nil
            pauseBeganAt = now
            phase = .paused(auto: !manual)
            if manual { BojiHaptics.latch() }
            if voiceCoachEnabled {
                speak(manual ? "跑步已暂停" : "已自动暂停")
            }
            pushLiveActivity(force: true)
            persistDraft(now: now)
            // BUILD188 #12：手表的健康记录跟着暂停。
            boundWatch?.setActiveBlock(currentWatchBlock, store: boundStore, date: targetDate)
        case .paused(let wasAuto):
            if let pauseStart = pauseBeganAt {
                accumulatedPaused += max(0, now.timeIntervalSince(pauseStart))
            }
            pauseBeganAt = nil
            runningSince = now
            stationaryBeganAt = nil
            resumedMovementCount = 0
            pausedCadenceStreak = 0
            // BUILD188 #12 R1：暂停期间走的路不算。原来恢复后第一个定位点直接和暂停前的点连起来算距离，
            // 暂停时走了 200 米，这 200 米也会被算进里程（隐含速度很低，跳点过滤拦不住）。
            lastLocation = nil
            phase = .running
            BojiHaptics.success()
            if voiceCoachEnabled {
                speak(wasAuto && !manual ? "检测到继续移动，已恢复计时" : "继续跑步")
            }
            pushLiveActivity(force: true)
            persistDraft(now: now)
            boundWatch?.setActiveBlock(currentWatchBlock, store: boundStore, date: targetDate)
        default:
            break
        }
    }

    func addManualLap() {
        // 手表发起的跑步：分段由手表记录，手机上不手动计圈。
        guard watchDrivenRunID == nil else { return }
        let idx = splits.count + 1
        let prevDist = splits.reduce(0.0) { $0 + $1.distanceKM }
        let prevSecs = splits.reduce(0) { $0 + $1.durationSeconds }
        let lapDist = max(0.01, distanceKM - prevDist)
        let lapSecs = max(1, elapsedSeconds - prevSecs)
        let pace = BojiRunMath.paceSecondsPerKM(durationSeconds: lapSecs, distanceKM: lapDist) ?? (averagePaceSeconds ?? 360)
        splits.append(RunSplitRecord(
            kmIndex: idx,
            durationSeconds: lapSecs,
            distanceKM: (lapDist * 100).rounded() / 100,
            paceSecondsPerKM: pace,
            avgHeartRate: currentHeartRate > 0 ? currentHeartRate : nil,
            avgCadenceSPM: currentCadenceSPM > 0 ? currentCadenceSPM : nil
        ))
        BojiHaptics.tick()
    }

    func finishRun() {
        // 手表发起的跑步：结束在手表上操作，手机等手表回传结果（见 finishWatchRun）。
        guard watchDrivenRunID == nil else { return }
        let now = Date()
        countdownTask?.cancel()
        timerTask?.cancel()

        if case .running = phase, let since = runningSince {
            accumulatedActive += max(0, now.timeIntervalSince(since))
        } else if case .paused = phase, let pauseStart = pauseBeganAt {
            accumulatedPaused += max(0, now.timeIntervalSince(pauseStart))
        }
        runningSince = nil
        pauseBeganAt = nil
        phase = .finishing

        stopSensors()
        BojiRunTrackStore.shared.saveDraft(nil)

        let totalDuration = max(1, Int(accumulatedActive.rounded()))
        let resolvedDistance = (distanceKM * 100).rounded() / 100
        // v28 P0-7：如果用户手动点了「计圈」（!self.splits.isEmpty），保留用户计圈结果，不再被自动公里分段覆盖丢弃！
        let finalSplits = !self.splits.isEmpty
            ? self.splits
            : BojiRunMath.computeSplits(from: points, totalDurationSeconds: totalDuration, totalDistanceKM: resolvedDistance)
        let avgPace = BojiRunMath.paceSecondsPerKM(durationSeconds: totalDuration, distanceKM: resolvedDistance) ?? 0
        let bestSplitPace = finalSplits.map(\.paceSecondsPerKM).filter { $0 > 0 }.min() ?? avgPace
        let avgHR = heartRateSamples.isEmpty ? (currentHeartRate > 0 ? currentHeartRate : nil) : (heartRateSamples.reduce(0, +) / heartRateSamples.count)
        let maxHR = heartRateSamples.max()
        let avgCadence = cadenceSamples.isEmpty ? (currentCadenceSPM > 0 ? currentCadenceSPM : nil) : (cadenceSamples.reduce(0, +) / cadenceSamples.count)
        let finalCalories = BojiRunMath.estimateCalories(bodyWeightKG: bodyWeightKG, distanceKM: resolvedDistance, durationSeconds: totalDuration)

        if airpodsAssistEnabled, boundAirPods?.activeRunExerciseID != nil {
            if let posture = boundAirPods?.stopAndFinalizeRunReport() {
                _ = boundStore?.saveAirPodsPostureReport(posture, on: targetDate)
            }
        }

        let record = BojiRunRecord(
            id: activeRunID,
            accountID: boundStore?.editingAccountID ?? 0,
            dateKey: ClubDates.key(targetDate),
            exerciseID: linkedExerciseID,
            exerciseName: exerciseName,
            mode: mode,
            startedAt: startedAt,
            endedAt: now,
            durationSeconds: totalDuration,
            pausedSeconds: Int(accumulatedPaused.rounded()),
            distanceKM: resolvedDistance,
            calories: finalCalories,
            avgPaceSeconds: avgPace,
            bestPaceSeconds: bestSplitPace,
            avgHeartRate: avgHR,
            maxHeartRate: maxHR,
            avgCadenceSPM: avgCadence,
            elevationGainMeters: elevationGainMeters.rounded(),
            elevationLossMeters: elevationLossMeters.rounded(),
            splits: finalSplits,
            points: points,
            source: mode == .outdoor ? "boji_gps" : "boji_treadmill"
        )

        BojiRunTrackStore.shared.saveRecord(record)
        persistIntoStore(record)

        if voiceCoachEnabled {
            let paceText = BojiRunMath.paceLabel(secondsPerKM: avgPace > 0 ? avgPace : nil)
            speak("跑步已完成，总距离 \(String(format: "%.2f", resolvedDistance)) 公里，用时 \(BojiRunMath.clockLabel(seconds: totalDuration))，平均配速 \(paceText)")
        }

        // BUILD185 #12：跑步结束交还实时活动（力量训练还在进行的话会重新同步）。
        TrainingActivityService.shared.endExclusive()
        phase = .idle

        if mode == .treadmill {
            needsTreadmillCalibration = record
        } else {
            completedRecordForSummary = record
        }
        BojiHaptics.success()
    }

    func updateTreadmillDistance(_ calibratedKM: Double, for record: BojiRunRecord, in store: AppStore) {
        let cleanKM = min(300, max(0, (calibratedKM * 100).rounded() / 100))
        var updated = record
        let oldDist = record.distanceKM
        updated.distanceKM = cleanKM
        updated.calories = BojiRunMath.estimateCalories(bodyWeightKG: bodyWeightKG, distanceKM: cleanKM, durationSeconds: updated.durationSeconds)
        updated.avgPaceSeconds = BojiRunMath.paceSecondsPerKM(durationSeconds: updated.durationSeconds, distanceKM: cleanKM) ?? 0
        // v28 P0-7：优先按比例校准已有分段（保留心率/步频/爬升遥测），仅无分段时重算；并切回 record.dateKey 对应日期，避免把历史校准错写到今天！
        if !record.splits.isEmpty, oldDist > 0.01, cleanKM > 0.01 {
            let scale = cleanKM / oldDist
            updated.splits = record.splits.map { sp in
                var copy = sp
                copy.distanceKM = (sp.distanceKM * scale * 100).rounded() / 100
                if copy.distanceKM > 0.01 {
                    copy.paceSecondsPerKM = Int((Double(sp.durationSeconds) / copy.distanceKM).rounded())
                }
                return copy
            }
        } else {
            updated.splits = BojiRunMath.computeSplits(from: record.points, totalDurationSeconds: updated.durationSeconds, totalDistanceKM: cleanKM)
        }
        updated.bestPaceSeconds = updated.splits.map(\.paceSecondsPerKM).filter { $0 > 0 }.min() ?? updated.avgPaceSeconds
        BojiRunTrackStore.shared.saveRecord(updated)
        boundStore = store
        if let recordDate = ClubDates.date(fromKey: updated.dateKey) {
            self.targetDate = recordDate
        }
        persistIntoStore(updated)
        needsTreadmillCalibration = nil
        completedRecordForSummary = updated
    }

    /// airpods 允许为空：RootView 走的是不订阅 objectWillChange 的普通 Environment 值，
    /// 拿不到时退化为「本次跑步不带耳机姿态辅助」，不影响恢复草稿本身。
    func resumeDraft(_ draft: BojiRunDraft, store: AppStore, watchSync: BojiWatchSyncService?, airpods: BojiAirPodsMotionService?, bodyWeightKG: Double) {
        self.boundStore = store
        self.boundWatch = watchSync
        self.boundAirPods = airpods
        self.bodyWeightKG = (bodyWeightKG >= 35 && bodyWeightKG <= 200) ? bodyWeightKG : 65.0
        // 同 startRun：恢复一场手机跑步时不再跟着手表上那一场走。
        clearWatchDrivenRun()

        self.activeRunID = draft.id
        self.targetDate = ClubDates.date(fromKey: draft.dateKey) ?? Date()
        self.linkedExerciseID = draft.exerciseID
        self.exerciseName = draft.exerciseName
        self.mode = draft.mode
        self.goal = draft.goal
        self.startedAt = draft.startedAt
        self.accumulatedActive = draft.accumulatedActiveSeconds
        self.accumulatedPaused = draft.pausedSeconds
        self.distanceKM = draft.distanceKM
        self.elevationGainMeters = draft.elevationGainMeters
        self.elevationLossMeters = draft.elevationLossMeters
        self.points = draft.points
        self.splits = draft.splits
        self.elapsedSeconds = Int(draft.accumulatedActiveSeconds.rounded())
        self.pausedSeconds = Int(draft.pausedSeconds.rounded())
        self.averagePaceSeconds = BojiRunMath.paceSecondsPerKM(durationSeconds: elapsedSeconds, distanceKM: distanceKM)
        self.calories = BojiRunMath.estimateCalories(bodyWeightKG: self.bodyWeightKG, distanceKM: distanceKM, durationSeconds: elapsedSeconds)
        self.isPresentingCockpit = true
        self.phase = .paused(auto: false)
        self.pauseBeganAt = Date()
        startCollectionInfrastructure()
        watchSync?.setActiveBlock(currentWatchBlock, store: store, date: targetDate)
    }

    /// 手表上发起了跑步：手机端进入跑步界面，实时镜像手表的心率 / 距离 / 消耗 / 用时 / 暂停。
    /// 手机自己不开定位、计步、语音；暂停和结束都在手表上操作，结束后由手表回传的结果出总结。
    /// 原来这里没有这条路：手表开跑后手机最多打开力量记录页并多一行占位，看起来就是「没反应」。
    func adoptWatchRun(
        id: UUID,
        mode: BojiRunMode,
        startedAt: Date,
        elapsedSeconds: Int,
        exerciseName: String,
        store: AppStore,
        watchSync: BojiWatchSyncService
    ) {
        // 手机自己正在跑（倒计时 / 跑 / 暂停）时不抢；已经是同一场则只确保界面在。
        if watchDrivenRunID == id, isRunActiveOrPaused {
            isPresentingCockpit = true
            cockpitMinimized = false
            return
        }
        guard !isRunActiveOrPaused else { return }
        countdownTask?.cancel()
        boundStore = store
        boundWatch = watchSync
        boundAirPods = nil
        // 距离由手表测量：把可能正在预热的手机定位关掉，省电，也避免手表之外的数据混进这场。
        isPrewarming = false
        locationManager.allowsBackgroundLocationUpdates = false
        locationManager.stopUpdatingLocation()
        activeRunID = id
        targetDate = ClubDates.date(fromKey: ClubDates.key(startedAt)) ?? startedAt
        linkedExerciseID = nil
        self.exerciseName = exerciseName.isEmpty ? mode.title : exerciseName
        self.mode = mode
        goal = .free
        autoPauseEnabled = false
        voiceCoachEnabled = false
        airpodsAssistEnabled = false
        isLocked = false
        self.startedAt = startedAt
        accumulatedActive = TimeInterval(max(0, elapsedSeconds))
        accumulatedPaused = 0
        runningSince = nil
        pauseBeganAt = nil
        self.elapsedSeconds = max(0, elapsedSeconds)
        pausedSeconds = 0
        distanceKM = 0
        currentPaceSeconds = nil
        averagePaceSeconds = nil
        currentHeartRate = 0
        currentCadenceSPM = 0
        calories = 0
        elevationGainMeters = 0
        elevationLossMeters = 0
        points = []
        routeCoordinates = []
        splits = []
        completedRecordForSummary = nil
        needsTreadmillCalibration = nil
        heartRateSamples = []
        cadenceSamples = []
        watchHeartRateSilent = false
        watchDrivenRunID = id
        watchAdoptedAt = Date()
        watchStaleSince = .distantPast
        isWatchDriven = true
        watchLinkFresh = false
        phase = .running
        cockpitMinimized = false
        isPresentingCockpit = true
        startTickLoop()
    }

    /// 手表把这场跑步的结果回传、并且手机已经保存好了：手机端跑步界面切到结果总结。
    func finishWatchRun(_ record: BojiRunRecord) {
        guard watchDrivenRunID == record.id else { return }
        timerTask?.cancel()
        distanceKM = record.distanceKM
        elapsedSeconds = record.durationSeconds
        pausedSeconds = record.pausedSeconds
        phase = .finishing
        TrainingActivityService.shared.endExclusive()
        phase = .idle
        clearWatchDrivenRun()
        stopPrewarmIfIdle()
        // 距离是手表量的，不需要再校准跑步机。
        completedRecordForSummary = record
    }

    /// BUILD199：手表上发起的这场跑步被舍弃（手机或手表上点了舍弃）：收起镜像界面、关掉实时活动，不出总结。
    func abandonWatchRun(id: UUID) {
        guard watchDrivenRunID == id else { return }
        timerTask?.cancel()
        clearWatchDrivenRun()
        phase = .idle
        isPresentingCockpit = false
        TrainingActivityService.shared.endExclusive()
        stopPrewarmIfIdle()
    }

    /// BUILD199：手表上发起的跑步，在手机上点暂停 / 继续：转发给手表执行（暂停状态随手表遥测回来）。
    func requestWatchPause(_ pause: Bool) {
        guard let id = watchDrivenRunID else { return }
        boundWatch?.sendWatchControl(pause ? .pause : .resume, sessionID: id, dateKey: ClubDates.key(targetDate))
        BojiHaptics.selection()
    }

    /// BUILD199：手表上发起的跑步，在手机上点结束：手表结束并保存，结果回传后手机出总结。
    func requestWatchFinish() {
        guard let id = watchDrivenRunID else { return }
        boundWatch?.sendWatchControl(.end, sessionID: id, dateKey: ClubDates.key(targetDate))
        BojiHaptics.success()
    }

    /// 不再把当前这场当成「手表驱动」。手表驱动的跑步从头到尾不写跑步草稿，所以这里也不动草稿文件：
    /// 草稿只属于被中断的手机跑步，删了用户就没法恢复那一场。
    private func clearWatchDrivenRun() {
        watchDrivenRunID = nil
        isWatchDriven = false
        watchLinkFresh = false
        watchStaleSince = .distantPast
    }

    func discardPendingDraft() {
        BojiRunTrackStore.shared.saveDraft(nil)
    }

    func closeCockpitAndClearSummary() {
        completedRecordForSummary = nil
        needsTreadmillCalibration = nil
        cockpitMinimized = false
        isPresentingCockpit = false
    }

    /// 跑步仍在进行（倒计时 / 跑 / 暂停）。
    var isRunActive: Bool {
        switch phase {
        case .countdown, .running, .paused: return true
        case .idle, .finishing: return false
        }
    }

    /// 驾驶舱不是由引擎主动关闭的：跑步在进行就转成「最小化」，否则收尾。
    func handleCockpitDismissedExternally() {
        guard isPresentingCockpit else { return }
        if isRunActive {
            cockpitMinimized = true
            isPresentingCockpit = false
        } else {
            closeCockpitAndClearSummary()
        }
    }

    func minimizeCockpit() {
        guard isRunActive else { return }
        cockpitMinimized = true
        isPresentingCockpit = false
    }

    func restoreCockpit() {
        guard isRunActive || completedRecordForSummary != nil || needsTreadmillCalibration != nil else {
            cockpitMinimized = false
            return
        }
        cockpitMinimized = false
        isPresentingCockpit = true
    }

    // MARK: - 内部采集、倒计时与自动暂停

    private func startCountdown() {
        countdownTask?.cancel()
        // BUILD182 #20：倒计时和力量训练同一套声音 / 触感（预先合成，零延迟）。
        // 语音「准备出发」原来和数字抢着说，改成 GO 之后由 beginActiveCollection 播「出发」。
        BojiCountdownSound.shared.prepare()
        BojiCountdownHaptics.shared.prepare()
        BojiAppModel.shared.watchSync.sendStartCountdown(goAt: Date().addingTimeInterval(2.85), dateKey: ClubDates.key(targetDate))
        countdownTask = Task { @MainActor [weak self] in
            for count in stride(from: 3, through: 1, by: -1) {
                guard !Task.isCancelled, let self else { return }
                self.phase = .countdown(count)
                BojiCountdownSound.shared.play(count)
                BojiCountdownHaptics.shared.beat()
                try? await Task.sleep(for: .seconds(0.95))
            }
            guard !Task.isCancelled, let self else { return }
            // GO：路线闭合、小圆点起跑的那一下（0.55 秒）再进入驾驶舱。
            self.phase = .countdown(0)
            BojiCountdownSound.shared.play(0)
            BojiCountdownHaptics.shared.go()
            try? await Task.sleep(for: .seconds(0.55))
            guard !Task.isCancelled else { return }
            self.beginActiveCollection()
        }
    }

    private func beginActiveCollection() {
        let now = Date()
        startedAt = now
        runningSince = now
        phase = .running
        // BUILD182 #20：GO 那一下已经给过触感；倒计时结束后才说「出发」，不和 3-2-1 抢。
        if voiceCoachEnabled {
            speak("出发")
        }
        startCollectionInfrastructure()
        persistDraft(now: now)
        // BUILD170：跑步是独立的运动块。开跑时**不再**调用 beginWorkout、也不往当天训练里预插一行——
        // 原来这两步会把当天的力量计划一起「开始」，ClubAIShell 随即把记录组数页弹出来和驾驶舱抢位，
        // 跑完后力量场次还一直挂在「进行中」，重进 App 又被拉回去。现在只在结束保存时写入一条完成记录。
        // BUILD170：告诉手表「跑步段开始了」——手表据此开启心率，并把健康记录切成跑步类型。
        boundWatch?.setActiveBlock(currentWatchBlock, store: boundStore, date: targetDate)
        pushLiveActivity(force: true)
    }

    private var phaseIsPaused: Bool {
        if case .paused = phase { return true }
        return false
    }

    /// 这次跑步在手表那边对应的一段。
    private var currentWatchBlock: BojiWatchActiveBlock {
        BojiWatchActiveBlock(id: linkedExerciseID ?? activeRunID, name: exerciseName, outdoor: mode == .outdoor, startedAt: startedAt,
                             paused: phaseIsPaused)
    }

    private func startCollectionInfrastructure() {
        isPrewarming = false
        if mode == .outdoor {
            if locationManager.authorizationStatus == .notDetermined {
                locationManager.requestWhenInUseAuthorization()
            }
            if locationManager.authorizationStatus == .authorizedWhenInUse || locationManager.authorizationStatus == .authorizedAlways {
                locationManager.allowsBackgroundLocationUpdates = true
                locationManager.showsBackgroundLocationIndicator = true
                locationManager.startUpdatingLocation()
            }
        }
        if CMPedometer.isStepCountingAvailable() || CMPedometer.isCadenceAvailable() {
            pedometer.startUpdates(from: Date()) { [weak self] data, _ in
                guard let self, let data else { return }
                Task { @MainActor in
                    self.ingestPedometer(data)
                }
            }
        }
        if airpodsAssistEnabled, let airpods = boundAirPods {
            let exID = linkedExerciseID ?? activeRunID
            airpods.startRunningMonitor(exerciseID: exID, exerciseName: exerciseName)
        }
        if mode == .treadmill {
            #if canImport(UIKit)
            if !UIApplication.shared.isIdleTimerDisabled {
                UIApplication.shared.isIdleTimerDisabled = true
                didDisableIdleTimer = true
            }
            #endif
        }
        startTickLoop()
    }

    private func stopSensors() {
        locationManager.allowsBackgroundLocationUpdates = false
        locationManager.showsBackgroundLocationIndicator = false
        locationManager.stopUpdatingLocation()
        if CMPedometer.isStepCountingAvailable() || CMPedometer.isCadenceAvailable() {
            pedometer.stopUpdates()
        }
        #if canImport(UIKit)
        if didDisableIdleTimer {
            UIApplication.shared.isIdleTimerDisabled = false
            didDisableIdleTimer = false
        }
        #endif
    }

    private func startTickLoop() {
        timerTask?.cancel()
        timerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self else { break }
                self.tick(now: Date())
            }
        }
    }

    private func tick(now: Date) {
        if watchDrivenRunID != nil {
            tickFromWatch(now: now)
            return
        }
        switch phase {
        case .running:
            let active = accumulatedActive + (runningSince.map { max(0, now.timeIntervalSince($0)) } ?? 0)
            elapsedSeconds = Int(active.rounded())
            if let watch = boundWatch,
               let updated = watch.liveTelemetryUpdatedAt,
               now.timeIntervalSince(updated) < 12,
               (31...240).contains(watch.liveHeartRateBPM) {
                currentHeartRate = watch.liveHeartRateBPM
                heartRateSamples.append(watch.liveHeartRateBPM)
            } else if currentHeartRate != 0 {
                // BUILD188 #12：手表断开 / 摘下 12 秒后不再显示最后一个心率。
                currentHeartRate = 0
            }
            let silent: Bool = {
                guard let watch = boundWatch, watch.isPaired, watch.isWatchAppInstalled, elapsedSeconds >= 10 else { return false }
                guard let updated = watch.liveTelemetryUpdatedAt else { return true }
                return now.timeIntervalSince(updated) >= 12
            }()
            if silent != watchHeartRateSilent { watchHeartRateSilent = silent }
            if mode == .treadmill, let watch = boundWatch, watch.liveDistanceKM > distanceKM {
                distanceKM = watch.liveDistanceKM
            }
            averagePaceSeconds = BojiRunMath.paceSecondsPerKM(durationSeconds: elapsedSeconds, distanceKM: distanceKM)
            calories = BojiRunMath.estimateCalories(bodyWeightKG: bodyWeightKG, distanceKM: distanceKM, durationSeconds: elapsedSeconds)

            let pedometerFresh = now.timeIntervalSince(lastPedometerCadenceAt) < 8
            let airpodsCadenceIsReal = boundAirPods?.isSimulatorPreviewActive != true
            if !pedometerFresh, airpodsCadenceIsReal, let c = boundAirPods?.liveCadenceSPM, c > 0 {
                currentCadenceSPM = c
                cadenceSamples.append(c)
            }

            checkAutoPauseIfNeeded(now: now)
            checkGoalCompletion()
        case .paused(let auto):
            let p = accumulatedPaused + (pauseBeganAt.map { max(0, now.timeIntervalSince($0)) } ?? 0)
            pausedSeconds = Int(p.rounded())
            // R5：自动暂停中，计步器连续 2 秒步频 ≥ 120 就恢复（不用等 GPS 连着两个点都过 1.15 m/s）。
            if auto, autoPauseEnabled, mode == .outdoor {
                let fresh = now.timeIntervalSince(lastPedometerCadenceAt) < 3
                pausedCadenceStreak = fresh && lastPedometerCadenceSPM >= 120 ? pausedCadenceStreak + 1 : 0
                if pausedCadenceStreak >= 2 { togglePause(manual: false) }
            }
        default:
            break
        }

        if now.timeIntervalSince(lastLiveActivityPush) >= 3.0 {
            pushLiveActivity(force: false)
        }
        if now.timeIntervalSince(lastDraftPersist) >= 5.0 {
            persistDraft(now: now)
        }
    }

    /// 手表发起的跑步：每一秒从手表的实时遥测取数，暂停 / 继续跟着手表（遥测里的 active）。
    /// 只认接入手表这场之后到达的遥测；手表数据断开超过 90 秒就收起界面，数据恢复后会自动再接回来。
    private func tickFromWatch(now: Date) {
        guard let watch = boundWatch else { return }
        let updated = watch.liveTelemetryUpdatedAt
        // 只认属于这一场的遥测：手表上换了另一场训练后，旧的那场不能借别人的心率 / 距离「假装还在跑」。
        let belongsToRun = watch.liveWatchSessionID == nil || watch.liveWatchSessionID == watchDrivenRunID
        let hasData = belongsToRun && (updated.map { $0 >= watchAdoptedAt } ?? false)
        let fresh = hasData && (updated.map { now.timeIntervalSince($0) < 12 } ?? false)
        // 还没收到这一场的任何遥测时先按「在跑」显示，别一接进来就跳成暂停。
        let watchRunning = hasData ? watch.watchSessionRunning : true
        if fresh != watchLinkFresh { watchLinkFresh = fresh }
        if fresh {
            watchStaleSince = .distantPast
        } else if watchStaleSince == .distantPast {
            watchStaleSince = now
        } else if now.timeIntervalSince(watchStaleSince) > 90 {
            // 手表长时间没有数据（摘表 / 出了范围 / 手表上已经结束但结果没到）：收起界面。
            timerTask?.cancel()
            clearWatchDrivenRun()
            phase = .idle
            isPresentingCockpit = false
            TrainingActivityService.shared.endExclusive()
            stopPrewarmIfIdle()
            return
        }
        switch phase {
        case .running where !watchRunning:
            runningSince = nil
            pauseBeganAt = now
            phase = .paused(auto: false)
        case .paused where watchRunning:
            if let pauseStart = pauseBeganAt {
                accumulatedPaused += max(0, now.timeIntervalSince(pauseStart))
            }
            pauseBeganAt = nil
            runningSince = nil
            phase = .running
        default:
            break
        }
        if case .paused = phase {
            pausedSeconds = Int((accumulatedPaused + (pauseBeganAt.map { max(0, now.timeIntervalSince($0)) } ?? 0)).rounded())
        }
        if fresh {
            // 用时只增不减：乱序或迟到的旧遥测不会把时间拉回去。
            elapsedSeconds = max(elapsedSeconds, watch.liveElapsedSeconds)
            if watch.liveDistanceKM > 0 { distanceKM = watch.liveDistanceKM }
            if watch.liveActiveEnergyKcal > 0 { calories = watch.liveActiveEnergyKcal }
        }
        if fresh, (31...240).contains(watch.liveHeartRateBPM) {
            currentHeartRate = watch.liveHeartRateBPM
            heartRateSamples.append(watch.liveHeartRateBPM)
        } else {
            currentHeartRate = 0
        }
        averagePaceSeconds = BojiRunMath.paceSecondsPerKM(durationSeconds: elapsedSeconds, distanceKM: distanceKM)
        // 手表不单独给实时配速，界面上的「实时配速」用平均配速。
        currentPaceSeconds = averagePaceSeconds
        if now.timeIntervalSince(lastLiveActivityPush) >= 3.0 {
            pushLiveActivity(force: false)
        }
    }

    private func ingestPedometer(_ data: CMPedometerData) {
        // R5：自动暂停中也要读步频，才能在 GPS 还没跟上时靠步子判断「又跑起来了」。
        if case .paused(let auto) = phase, auto {
            if let cad = data.currentCadence?.doubleValue, cad.isFinite, cad > 0 {
                lastPedometerCadenceSPM = min(240, max(60, Int((cad * 60.0).rounded())))
                lastPedometerCadenceAt = Date()
                pedometerSeenThisRun = true
            }
            return
        }
        guard case .running = phase else { return }
        if let cad = data.currentCadence?.doubleValue, cad.isFinite, cad > 0 {
            let spm = min(240, max(60, Int((cad * 60.0).rounded())))
            currentCadenceSPM = spm
            cadenceSamples.append(spm)
            lastPedometerCadenceAt = Date()
            lastPedometerCadenceSPM = spm
            pedometerSeenThisRun = true
            boundAirPods?.updatePedometerCadenceReference(spm)
        }
        if mode == .treadmill, let distMeters = data.distance?.doubleValue, distMeters.isFinite, distMeters > 0 {
            let km = distMeters / 1000.0
            if km > distanceKM {
                distanceKM = km
                let offset = accumulatedActive + (runningSince.map { max(0, Date().timeIntervalSince($0)) } ?? 0)
                let rawPacePerMeter = data.currentPace?.doubleValue
                let curPace: Int? = rawPacePerMeter.flatMap { $0.isFinite && $0 > 0 ? Int(($0 * 1000.0).rounded()) : nil }
                currentPaceSeconds = curPace ?? BojiRunMath.paceSecondsPerKM(durationSeconds: elapsedSeconds, distanceKM: distanceKM)
                let instantSpeed = rawPacePerMeter.map { $0 > 0 ? 1.0 / $0 : 0 } ?? 0
                points.append(RunTrackPoint(
                    timestamp: offset,
                    latitude: 0,
                    longitude: 0,
                    altitude: 0,
                    speedMPS: instantSpeed,
                    paceSecondsPerKM: currentPaceSeconds,
                    heartRate: currentHeartRate > 0 ? currentHeartRate : nil,
                    cadenceSPM: currentCadenceSPM > 0 ? currentCadenceSPM : nil,
                    distanceKM: km
                ))
            }
        }
    }

    private func checkAutoPauseIfNeeded(now: Date) {
        guard autoPauseEnabled, mode == .outdoor else { return }
        // BUILD188 #12 R2：原来「速度 < 0.55」或「最后一个被接受的点超过 6 秒」就算停下。树下、高楼间信号差时
        // 定位点被精度过滤掉、`lastLocation` 不更新，跑着跑着就自动暂停了，这段里程丢失。
        // 现在：GPS 给出有效的低速，并且计步器也说没在迈步，才算停下；信号差但步子还在迈，照常计时。
        let staleSeconds = lastLocation.map { now.timeIntervalSince($0.timestamp) } ?? 99
        let speed = lastLocation?.speed ?? -1
        let gpsValid = lastLocation != nil && staleSeconds < 6.0 && speed >= 0
        let gpsSaysStill = gpsValid && speed < 0.6
        let looksStationary: Bool
        if pedometerSeenThisRun {
            let stepping = now.timeIntervalSince(lastPedometerCadenceAt) < 6 && lastPedometerCadenceSPM >= 40
            looksStationary = !stepping && (gpsSaysStill || !gpsValid)
        } else {
            // 没有计步器数据（没给运动权限）：站着不动时定位不再更新（distanceFilter 5 米），只能靠「很久没有新点」判断；
            // 门槛从 6 秒放宽到 12 秒，减少信号差时误停。
            looksStationary = gpsSaysStill || staleSeconds >= 12.0
        }
        if looksStationary {
            if stationaryBeganAt == nil { stationaryBeganAt = now }
            if let began = stationaryBeganAt, now.timeIntervalSince(began) >= 5.0, elapsedSeconds >= 8 {
                togglePause(manual: false)
            }
        } else {
            stationaryBeganAt = nil
        }
    }

    private func checkGoalCompletion() {
        guard !goalReachedAnnounced, voiceCoachEnabled else { return }
        switch goal {
        case .distanceKM(let target) where target > 0 && distanceKM >= target:
            goalReachedAnnounced = true
            speak("恭喜达成 \(target.formatted(.number.precision(.fractionLength(0...1)))) 公里跑步目标")
            BojiHaptics.success()
        case .durationMinutes(let mins) where mins > 0 && elapsedSeconds >= mins * 60:
            goalReachedAnnounced = true
            speak("恭喜达成 \(mins) 分钟时长目标")
            BojiHaptics.success()
        default:
            break
        }
    }

    private func persistDraft(now: Date) {
        lastDraftPersist = now
        let draft = BojiRunDraft(
            id: activeRunID,
            accountID: boundStore?.editingAccountID ?? 0,
            dateKey: ClubDates.key(targetDate),
            exerciseID: linkedExerciseID,
            exerciseName: exerciseName,
            mode: mode,
            goal: goal,
            startedAt: startedAt,
            accumulatedActiveSeconds: accumulatedActive + (runningSince.map { max(0, now.timeIntervalSince($0)) } ?? 0),
            runningSince: runningSince,
            pausedSeconds: accumulatedPaused,
            isPaused: { if case .paused = phase { return true }; return false }(),
            distanceKM: distanceKM,
            elevationGainMeters: elevationGainMeters,
            elevationLossMeters: elevationLossMeters,
            points: points,
            splits: splits,
            updatedAt: now
        )
        BojiRunTrackStore.shared.saveDraft(draft)
    }

    private func pushLiveActivity(force: Bool) {
        lastLiveActivityPush = Date()
        let isPaused: Bool
        let autoPaused: Bool
        switch phase {
        case .paused(let auto):
            isPaused = true
            autoPaused = auto
        case .running:
            isPaused = false
            autoPaused = false
        default:
            if force { TrainingActivityService.shared.endExclusive() }
            return
        }
        TrainingActivityService.shared.syncRunning(
            workoutName: mode.title,
            startedAt: startedAt,
            dateKey: ClubDates.key(targetDate),
            elapsedSeconds: elapsedSeconds,
            distanceKM: distanceKM,
            paceLabel: BojiRunMath.paceLabel(secondsPerKM: currentPaceSeconds ?? averagePaceSeconds),
            heartRateBPM: currentHeartRate,
            isPaused: isPaused,
            autoPaused: autoPaused
        )
    }

    private func persistIntoStore(_ record: BojiRunRecord) {
        guard let store = boundStore else {
            boundWatch?.setActiveBlock(nil, store: nil, date: targetDate)
            return
        }
        _ = store.commitCompletedRunRecord(record, on: targetDate)
        // 跑步段结束：手表收尾这一段，有力量训练在进行就切回力量，否则结束手表记录。
        boundWatch?.setActiveBlock(nil, store: store, date: targetDate)
        boundWatch?.syncPlan(from: store, on: targetDate)
    }

    /// 异步后台播报语音，避免 AVAudioSession.setActive 与 AVSpeechSynthesizer 阻塞主线程动画；
    /// 播报结束后自动释放 .duckOthers，确保背景音乐音量恢复，且不与 AirPods 跑姿语音抢麦。
    private func speak(_ text: String) {
        if BojiAppModel.shared.airpods.isSpeakingVoiceCue { return }
        speechQueue.async { [weak self] in
            guard let self, !self.synthesizer.isSpeaking else { return }
            if self.synthesizer.delegate == nil {
                self.synthesizer.delegate = self.speechDelegate
            }
            let session = AVAudioSession.sharedInstance()
            try? session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers, .mixWithOthers])
            try? session.setActive(true)
            let utterance = AVSpeechUtterance(string: text)
            utterance.voice = self.zhVoice
            utterance.rate = 0.52
            utterance.volume = 0.78
            self.synthesizer.speak(utterance)
        }
    }

    private func refreshInitialSignal() {
        switch authorizationStatus {
        case .denied, .restricted:
            gpsSignal = .denied
        case .authorizedWhenInUse, .authorizedAlways:
            gpsSignal = .searching
        default:
            gpsSignal = .unknown
        }
    }

    // MARK: - CLLocationManagerDelegate

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.authorizationStatus = status
            self.refreshInitialSignal()
            if (status == .authorizedWhenInUse || status == .authorizedAlways),
               (self.isPrewarming || (self.isRunActiveOrPaused && self.mode == .outdoor && self.watchDrivenRunID == nil)) {
                manager.startUpdatingLocation()
                if self.isRunActiveOrPaused && self.mode == .outdoor && self.watchDrivenRunID == nil {
                    manager.allowsBackgroundLocationUpdates = true
                    manager.showsBackgroundLocationIndicator = true
                }
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard !locations.isEmpty else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            for loc in locations {
                self.handleIncomingLocation(loc)
            }
        }
    }

    private func recordRoutePreview(_ loc: CLLocation) {
        guard mode == .outdoor else { return }
        guard loc.horizontalAccuracy <= 80, CLLocationCoordinate2DIsValid(loc.coordinate) else { return }
        if let last = routeCoordinates.last {
            let previous = CLLocation(latitude: last.latitude, longitude: last.longitude)
            if loc.distance(from: previous) < 0.4 { return }
        }
        routeCoordinates.append(loc.coordinate)
        if routeCoordinates.count > 2000 {
            routeCoordinates.removeFirst(routeCoordinates.count - 2000)
        }
    }

    private func handleIncomingLocation(_ loc: CLLocation) {
        // 手表发起的跑步：距离 / 配速 / 海拔全部以手表为准，手机定位的数据一律不进这场。
        guard watchDrivenRunID == nil else { return }
        guard loc.horizontalAccuracy >= 0 else { return }
        latestUserCoordinate = loc.coordinate
        recordRoutePreview(loc)
        if loc.horizontalAccuracy <= 12 {
            gpsSignal = .strong(loc.horizontalAccuracy)
        } else if loc.horizontalAccuracy <= 30 {
            gpsSignal = .fair(loc.horizontalAccuracy)
        } else {
            gpsSignal = .searching
        }

        guard mode == .outdoor else { return }

        if case .paused(let auto) = phase, auto, autoPauseEnabled {
            if loc.speed >= 1.0 && loc.horizontalAccuracy <= 30 {
                if resumedMovementCount == 0 { resumeAnchor = loc }
                resumedMovementCount += 1
                guard resumedMovementCount >= 2 else { return }
                let anchor = resumeAnchor
                togglePause(manual: false)
                // R5：从「开始动起来」的那个点算起，恢复前这几秒的距离补回来；这个点接着按运行中处理。
                lastLocation = anchor
                resumeAnchor = nil
            } else {
                resumedMovementCount = 0
                resumeAnchor = nil
                return
            }
        }

        guard case .running = phase else { return }
        guard BojiRunMath.shouldAcceptLocation(loc, previous: lastLocation) else { return }

        if let prev = lastLocation {
            let deltaMeters = loc.distance(from: prev)
            distanceKM += deltaMeters / 1000.0
            let elevDelta = loc.altitude - prev.altitude
            if loc.verticalAccuracy >= 0 && loc.verticalAccuracy <= 20 && abs(elevDelta) >= 1.2 && abs(elevDelta) <= 25 {
                if elevDelta > 0 { elevationGainMeters += elevDelta }
                else { elevationLossMeters += abs(elevDelta) }
            }
        }
        lastLocation = loc
        stationaryBeganAt = nil

        let speed = loc.speed > 0.35 ? loc.speed : 0
        let instantPace: Int? = speed > 0.5 ? min(2400, max(90, Int((1000.0 / speed).rounded()))) : nil
        currentPaceSeconds = instantPace ?? averagePaceSeconds

        let now = Date()
        let activeSecs = accumulatedActive + (runningSince.map { max(0, now.timeIntervalSince($0)) } ?? 0)
        let trackPoint = RunTrackPoint(
            timestamp: activeSecs,
            latitude: loc.coordinate.latitude,
            longitude: loc.coordinate.longitude,
            altitude: loc.altitude,
            speedMPS: speed,
            paceSecondsPerKM: instantPace,
            heartRate: currentHeartRate > 0 ? currentHeartRate : nil,
            cadenceSPM: currentCadenceSPM > 0 ? currentCadenceSPM : nil,
            distanceKM: distanceKM
        )
        points.append(trackPoint)

        let wholeKM = Int(floor(distanceKM))
        if wholeKM > lastAnnouncedKM && wholeKM >= 1 {
            lastAnnouncedKM = wholeKM
            splits = BojiRunMath.computeSplits(from: points, totalDurationSeconds: max(1, Int(activeSecs.rounded())), totalDistanceKM: distanceKM)
            BojiHaptics.success()
            if voiceCoachEnabled, let latestSplit = splits.last {
                speak("已完成第 \(wholeKM) 公里，本公里配速 \(BojiRunMath.paceLabel(secondsPerKM: latestSplit.paceSecondsPerKM))")
            }
        }
    }

    #if DEBUG
    func seedAuditPreviewRun(store: AppStore, date: Date = Date()) -> BojiRunRecord {
        let baseLat = 31.2304
        let baseLon = 121.4737
        var pts: [RunTrackPoint] = []
        let totalPts = 48
        let totalSecs = 1640
        let totalDist = 5.18
        for i in 0...totalPts {
            let t = Double(i) / Double(totalPts)
            let angle = t * .pi * 1.65
            let lat = baseLat + sin(angle) * 0.0068 + t * 0.0012
            let lon = baseLon + cos(angle) * 0.0085 - 0.0085
            let pace = 305 + Int(sin(t * .pi * 3) * 24)
            let hr = 148 + Int(t * 22 + sin(t * 6) * 4)
            pts.append(RunTrackPoint(
                timestamp: t * Double(totalSecs),
                latitude: lat,
                longitude: lon,
                altitude: 12 + sin(t * .pi * 2) * 14,
                speedMPS: 1000.0 / Double(pace),
                paceSecondsPerKM: pace,
                heartRate: hr,
                cadenceSPM: 174 + (i % 5),
                distanceKM: t * totalDist
            ))
        }
        let computedSplits = BojiRunMath.computeSplits(from: pts, totalDurationSeconds: totalSecs, totalDistanceKM: totalDist)
        let rec = BojiRunRecord(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000518")!,
            accountID: store.editingAccountID ?? 1,
            dateKey: ClubDates.key(date),
            exerciseID: nil,
            exerciseName: "滨江 5K 节奏跑",
            mode: .outdoor,
            startedAt: date.addingTimeInterval(-1700),
            endedAt: date,
            durationSeconds: totalSecs,
            pausedSeconds: 24,
            distanceKM: totalDist,
            calories: 368,
            avgPaceSeconds: 317,
            bestPaceSeconds: computedSplits.map(\.paceSecondsPerKM).min() ?? 294,
            avgHeartRate: 158,
            maxHeartRate: 174,
            avgCadenceSPM: 176,
            elevationGainMeters: 34,
            elevationLossMeters: 32,
            splits: computedSplits,
            points: pts,
            source: "boji_gps"
        )
        BojiRunTrackStore.shared.saveRecord(rec)
        return rec
    }
    #endif
}

/// 语音播报结束后自动撤回 .duckOthers，确保用户背景音乐立即恢复正常音量。
private final class RunSpeechSessionDelegate: NSObject, AVSpeechSynthesizerDelegate {
    private func restoreAudioSession() {
        Task { @MainActor in
            let session = AVAudioSession.sharedInstance()
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        restoreAudioSession()
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        restoreAudioSession()
    }
}

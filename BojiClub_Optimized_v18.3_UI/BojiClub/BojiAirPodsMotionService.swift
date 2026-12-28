import Foundation
import SwiftUI
import CoreMotion
import AVFoundation

/// Boji Sense AirPods 运动感知与语音哨兵服务（纯本地 CoreMotion + AVSpeechSynthesizer）
enum BojiAirPodsLinkState: String, Equatable {
    case unsupported
    case unauthorized
    case waitingForDevice
    case streaming
}

private final class HeadphoneMotionDelegateProxy: NSObject, CMHeadphoneMotionManagerDelegate {
    var onConnect: (@Sendable () -> Void)?
    var onDisconnect: (@Sendable () -> Void)?

    func headphoneMotionManagerDidConnect(_ manager: CMHeadphoneMotionManager) {
        onConnect?()
    }

    func headphoneMotionManagerDidDisconnect(_ manager: CMHeadphoneMotionManager) {
        onDisconnect?()
    }
}

@MainActor
final class BojiAirPodsMotionService: ObservableObject {
    struct PendingConfirmation: Identifiable {
        let id = UUID()
        let title: String
        let subtitle: String
        let exerciseID: UUID
        let setID: UUID
        let date: Date
        let targetReps: Int
        let targetWeight: Double
        let durationSeconds: Int?
        let openedAt: Date
        let expiresAt: Date
        let sourceBadge: String
        let onConfirm: @MainActor () -> Void
        let onReject: @MainActor () -> Void
    }

    @Published var headDownAlertEnabled: Bool {
        didSet { UserDefaults.standard.set(headDownAlertEnabled, forKey: "boji.sense.airpods.headDownAlert") }
    }
    @Published var fatigueAlertEnabled: Bool {
        didSet { UserDefaults.standard.set(fatigueAlertEnabled, forKey: "boji.sense.airpods.fatigueAlert") }
    }
    @Published var nodConfirmEnabled: Bool {
        didSet {
            UserDefaults.standard.set(nodConfirmEnabled, forKey: "boji.sense.airpods.nodConfirm")
            syncWorkoutStandbyState()
        }
    }

    private static let keepaliveLock = NSLock()
    /// 后台线程（休息提醒音效）会读，读写都在 keepaliveLock 里，所以标成 nonisolated(unsafe)。
    private nonisolated(unsafe) static var keepaliveFlag = false

    /// 供休息提醒音效引擎等后台线程安全查询：训练保活开启期间不要调用 AVAudioSession.setActive(false)。
    nonisolated static var isBackgroundAudioKeepaliveActive: Bool {
        keepaliveLock.lock()
        defer { keepaliveLock.unlock() }
        return keepaliveFlag
    }

    private static func setKeepaliveFlag(_ active: Bool) {
        keepaliveLock.lock()
        keepaliveFlag = active
        keepaliveLock.unlock()
    }

    /// 力量训练进行中且戴着 AirPods 时，维持静音后台音频会话与预热头部姿态流，确保锁屏放兜里也能及时收到手表事件并播报/识别点头。
    private var workoutStandbyRequested = false
    private(set) var isWorkoutStandbyActive = false
    private var silentKeepalivePlayer: AVAudioPlayer?
    private var interruptionObserverToken: NSObjectProtocol?

    @Published private(set) var isHardwareAvailable: Bool = false
    /// 这台 iPhone 本身支不支持耳机头部运动（CMHeadphoneMotionManager 的设备能力）。
    /// 和「这副耳机连没连」是两件事，不能混着用。
    @Published private(set) var deviceSupportsHeadphoneMotion: Bool = false
    @Published private(set) var linkState: BojiAirPodsLinkState = .waitingForDevice
    @Published private(set) var authorizationDenied = false
    /// 确认门是否已经过了 8 秒窗口（过了仍然可以点确认，不自动丢弃这一组）。
    @Published private(set) var pendingConfirmationExpired = false
    @Published private(set) var isStreamingHeadMotion = false
    @Published private(set) var isSimulatorPreviewActive = false
    /// 耳机是否作为「当前音频路由」接入。
    ///
    /// 这是「耳机已连接」的唯一权威来源，与「姿态流是否在跑」完全解耦：
    /// 耳机连着、但没人在做姿态检测时，这里依然为 true。
    /// 旧实现只用 `linkState == .streaming` 表示已连接，而 `.streaming` 必须等真实姿态帧到达才会被置位，
    /// 于是「连着耳机但没点开始读取」永远显示「等待连接」。
    @Published private(set) var isHeadphoneRouteActive: Bool = false
    /// 当前接入的耳机是否经 CoreMotion 实测确认支持头部姿态追踪（AirPods Pro / Max / 3 / 4）。
    /// 仅由 CMHeadphoneMotionManagerDelegate.didConnect 或真实姿态帧置 true，断开/切换路由即复位，
    /// 彻底区分「普通蓝牙/有线耳机」与「支持空间头部追踪的 AirPods」。
    @Published private(set) var isMotionHeadphoneConnected: Bool = false
    /// 当前音频路由已接入耳机，但探测超时未收到头部姿态连接事件/数据帧（即普通蓝牙/有线耳机）。
    @Published private(set) var hasConfirmedNonMotionHeadphone: Bool = false

    /// 耳机是否已连接。音频路由是权威来源；正在收姿态帧说明耳机一定在，作为兜底。
    var isHeadphoneConnected: Bool { isHeadphoneRouteActive || isStreamingHeadMotion }
    /// BUILD221：力量训练已升级为「耳机语音教练」联动自动识别与智能休息，不再使用点头记组（跑步姿态追踪仍保留）。
    var canDetectHeadGestures: Bool { false }
    /// 耳机实测采样率（Hz）：由 CMDeviceMotion.timestamp 相邻差分估算，只用于 DEBUG 观测，
    /// 没有任何 UI 读取，所以不做 @Published（原来每 0.5s 白白让整条视图链失效一次）。
    private(set) var measuredSampleRateHz: Double?

    /// 姿态角是 25–50Hz 的高频数据，绝不能挂在 @Published 上。
    /// @Published 在 willSet 就发 objectWillChange，哪怕赋的是同一个值；
    /// 而 RootView / 首页 / 「我的」页都订阅了本服务，逐帧发布会让整条页面链每帧重算，
    /// 表现就是「很多页面上下滑动掉帧」（BojiRunViews.swift:274 的注释记过同一个坑）。
    /// 需要跟随角度刷新的 UI 一律用 TimelineView 自己按帧读取（见 BojiSenseHubView）。
    private(set) var currentPitchDeg: Double = 0
    private(set) var currentRollDeg: Double = 0
    private(set) var currentYawDeg: Double = 0
    @Published private(set) var calibration = AirPodsCalibrationProfile()

    // 跑步实时状态
    @Published private(set) var activeRunExerciseID: UUID?
    @Published private(set) var activeRunName: String?
    @Published private(set) var activeRunStartedAt: Date?
    @Published private(set) var liveCadenceSPM: Int = 0
    @Published private(set) var liveStabilityScore: Int = 100
    @Published private(set) var lastCueText: String?

    // 8 秒限时点头/摇头确认门控
    @Published private(set) var pendingConfirmation: PendingConfirmation?
    private var pendingQueue: [PendingConfirmation] = []
    @Published private(set) var lastGestureStatus: String?

    private let motionManager = CMHeadphoneMotionManager()
    private let motionProxy = HeadphoneMotionDelegateProxy()
    private let motionQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "com.bojiclub.airpods.motion"
        q.maxConcurrentOperationCount = 1
        q.qualityOfService = .userInteractive
        return q
    }()
    private let synthesizer = AVSpeechSynthesizer()
    private let speechDelegate = SpeechSessionDelegate()
    private var postureAnalyzer: RunningPostureAnalyzer?
    private var gestureGate = HeadGestureConfirmationGate()
    private var simTask: Task<Void, Never>?
    private var gateExpiryTask: Task<Void, Never>?
    private var previewTick: Double = 0
    private var lastLiveMetricsRefresh = Date.distantPast
    private var audioSessionConfigured = false
    private var lastSampleAt: Date?
    /// 本次跑步真正喂进姿态分析器的帧数；为 0 表示没有任何数据，不产出跑姿报告
    private var analyzerFrameCount: Int = 0
    /// 最近一次手机计步器步频，分析器延迟创建时补灌八度修正参考
    private var lastPedometerReferenceSPM: Int?
    /// 采样率估算：相邻帧间隔滑动窗口 + EMA 平滑
    private var sampleIntervals: [TimeInterval] = []
    private var lastMotionTimestamp: TimeInterval?
    private var smoothedSampleRateHz: Double?
    private var lastSampleRatePublishAt: Date = .distantPast
    private var linkWatchdogTask: Task<Void, Never>?
    private var capabilityProbeTask: Task<Void, Never>?
    private var isProbingCapability = false
    private var isHeadPreviewRequested = false
    private var lastProbedRouteSignature: String = ""
    private var routeObserverToken: NSObjectProtocol?
    private var foregroundObserverToken: NSObjectProtocol?

    private static let motionUIDCacheKey = "boji.sense.airpods.knownMotionUIDs"
    private static let nonMotionUIDCacheKey = "boji.sense.airpods.knownNonMotionUIDs"

    /// 视为「耳机已接入」的输出端口。蓝牙 A2DP / HFP / LE 覆盖 AirPods 与绝大多数蓝牙耳机，
    /// 有线/USB 耳机同样算「耳机在」，确保力量训练语音教练全耳机即插即用。
    private static let headphonePortTypes: Set<AVAudioSession.Port> = [
        .bluetoothA2DP, .bluetoothHFP, .bluetoothLE, .headphones, .headsetMic, .usbAudio
    ]

    init() {
        self.headDownAlertEnabled = UserDefaults.standard.object(forKey: "boji.sense.airpods.headDownAlert") as? Bool ?? true
        self.fatigueAlertEnabled = UserDefaults.standard.object(forKey: "boji.sense.airpods.fatigueAlert") as? Bool ?? true
        self.nodConfirmEnabled = UserDefaults.standard.object(forKey: "boji.sense.airpods.nodConfirm") as? Bool ?? false
        self.isHardwareAvailable = motionManager.isDeviceMotionAvailable
        self.deviceSupportsHeadphoneMotion = motionManager.isDeviceMotionAvailable
        // 不再按「打开 App 那一刻有没有耳机」一次性定论：默认等设备，
        // 真正的连接状态交给音频路由持续刷新（耳机中途连上/断开都能跟上）。
        self.linkState = .waitingForDevice
        if let data = UserDefaults.standard.data(forKey: "boji.sense.airpods.calibration"),
           let decoded = try? JSONDecoder().decode(AirPodsCalibrationProfile.self, from: data) {
            calibration = decoded
        }
        self.motionManager.delegate = motionProxy
        self.motionProxy.onConnect = { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                let wasProbing = self.isProbingCapability
                self.isProbingCapability = false
                self.capabilityProbeTask?.cancel()
                self.capabilityProbeTask = nil
                self.isMotionHeadphoneConnected = true
                self.hasConfirmedNonMotionHeadphone = false
                self.refreshAudioRoute(triggerProbe: false)
                self.recordMotionCapability(uid: self.lastProbedRouteSignature, supported: true)
                // 耳机中途戴上时重新接管：补开真实 CoreMotion 流
                self.resumeRealMotionAfterHeadphoneConnect()
                if wasProbing {
                    self.stopMotionIfOnlyProbing()
                }
            }
        }
        self.motionProxy.onDisconnect = { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.isMotionHeadphoneConnected = false
                self.isStreamingHeadMotion = false
                if self.linkState == .streaming { self.linkState = .waitingForDevice }
                self.refreshAudioRoute(triggerProbe: false)
                self.syncWorkoutStandbyState()
            }
        }
        self.synthesizer.delegate = speechDelegate
        self.speechDelegate.onDidFinish = { [weak self] in
            self?.deactivateAudioSessionIfIdle()
        }
        // 一启动就跟音频路由：耳机连着就必须立刻显示「已连接」，
        // 不能等用户手动点「开始读取」才有帧、才更新状态。
        self.startAudioRouteMonitoring()
    }

    // MARK: - 实时读取与角度校准

    func startHeadPreview(allowSimulatorFallback: Bool = true) {
        isHeadPreviewRequested = true
        // 权限可能刚被放开，先按系统当前值校正一次。
        syncAuthorizationState()
        if motionManager.isDeviceMotionAvailable {
            isHardwareAvailable = true
            deviceSupportsHeadphoneMotion = true
            startRealCoreMotionIfNeeded()
        } else {
            isHardwareAvailable = false
            deviceSupportsHeadphoneMotion = false
            #if targetEnvironment(simulator)
            // 模拟器：保留预览数据，仅用于演示
            if allowSimulatorFallback {
                startSimulatorPreviewLoop()
            }
            #else
            // 真机没有耳机：绝不伪造任何数据，等用户戴上 AirPods 后由代理接管
            enterWaitingForDeviceState()
            #endif
        }
    }

    func stopHeadPreviewIfIdle() {
        isHeadPreviewRequested = false
        guard activeRunExerciseID == nil, pendingConfirmation == nil, !isWorkoutStandbyActive, !isCollectingCalibration, capabilityProbeTask == nil else { return }
        stopAllMotionFeeds()
    }

    private func stopMotionIfOnlyProbing() {
        guard activeRunExerciseID == nil, pendingConfirmation == nil, !isWorkoutStandbyActive, !isCollectingCalibration, !isHeadPreviewRequested else { return }
        stopAllMotionFeeds()
    }

    /// 训练生命周期调用：力量训练进行中（未暂停/未结束）传 true，暂停/结束/登出传 false。
    /// BUILD221：只要连接任意耳机且开启了语音教练，就开启超轻量静音音频保活（不启 50Hz 头部传感器，零额外耗电），
    /// 确保手机锁屏放兜里时，BOJI Q 自动识别与智能休息倒计时语音也能准时在耳机内播报。
    func setWorkoutStandby(_ active: Bool) {
        let changed = (workoutStandbyRequested != active)
        workoutStandbyRequested = active
        if changed || active {
            syncWorkoutStandbyState()
        }
    }

    /// 供 `BojiVoiceCoach221` 开关变动时即时同步力量训练音频保活状态。
    func refreshVoiceCoachStandby() {
        syncWorkoutStandbyState()
    }

    /// 供 `BojiVoiceCoach221` 播报完解除音频闪避后确认静音保活继续运行。
    func ensureSilentKeepalivePlayingIfNeeded() {
        guard isWorkoutStandbyActive else { return }
        if silentKeepalivePlayer?.isPlaying != true {
            silentKeepalivePlayer?.play()
        }
        Self.setKeepaliveFlag(silentKeepalivePlayer?.isPlaying == true)
    }

    /// 供手表事件刚抵达时即时刷新一次路由与权限快照，避免后台挂起期间状态陈旧。
    func refreshAudioRouteNow() {
        refreshAudioRoute(triggerProbe: true)
    }

    /// 对当前音频路由上的耳机做一次最多 2.5 秒的轻量能力探测：
    /// 若是 AirPods Pro / Max / 3 / 4，约 0.2s 内即收到 didConnect 或首帧并立刻确认；
    /// 若是普通蓝牙/有线耳机，2.5s 后干净停流并缓存为非头部追踪耳机，不再空耗电或误开点头门控。
    private func probeMotionHeadphoneCapability(force: Bool = false) {
        guard !isProbingCapability,
              capabilityProbeTask == nil,
              isHeadphoneRouteActive,
              motionManager.isDeviceMotionAvailable,
              !authorizationDenied,
              !isMotionHeadphoneConnected,
              !isStreamingHeadMotion else { return }
        let authStatus = CMHeadphoneMotionManager.authorizationStatus()
        // 非用户主动场景下仅在已授权时静默探测，避免冷启动弹出系统运动权限弹窗
        guard force || authStatus == .authorized else { return }

        let probingSignature = lastProbedRouteSignature
        isProbingCapability = true
        // 先启动定时任务再起流，确保完全不可重入
        capabilityProbeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(2500))
            guard !Task.isCancelled, let self else { return }
            self.capabilityProbeTask = nil
            self.isProbingCapability = false
            if !self.isMotionHeadphoneConnected && !self.isStreamingHeadMotion {
                if self.isHeadphoneRouteActive && self.lastProbedRouteSignature == probingSignature {
                    self.hasConfirmedNonMotionHeadphone = true
                    self.recordMotionCapability(uid: probingSignature, supported: false)
                }
                self.stopMotionIfOnlyProbing()
            } else {
                self.syncWorkoutStandbyState()
                self.stopMotionIfOnlyProbing()
            }
        }
        startRealCoreMotionIfNeeded()
    }

    /// 持久化按物理耳机 UID 缓存头部追踪能力，确保同一副 AirPods Pro 在锁屏后台冷唤醒或切换 A2DP/HFP 时 0ms 识别可用。
    private func cachedMotionCapability(for signature: String) -> Bool? {
        guard !signature.isEmpty else { return nil }
        let motionUIDs = UserDefaults.standard.stringArray(forKey: Self.motionUIDCacheKey) ?? []
        if motionUIDs.contains(signature) { return true }
        let nonMotionUIDs = UserDefaults.standard.stringArray(forKey: Self.nonMotionUIDCacheKey) ?? []
        if nonMotionUIDs.contains(signature) { return false }
        return nil
    }

    private func recordMotionCapability(uid signature: String, supported: Bool) {
        guard !signature.isEmpty else { return }
        var motionUIDs = UserDefaults.standard.stringArray(forKey: Self.motionUIDCacheKey) ?? []
        var nonMotionUIDs = UserDefaults.standard.stringArray(forKey: Self.nonMotionUIDCacheKey) ?? []
        motionUIDs.removeAll { $0 == signature }
        nonMotionUIDs.removeAll { $0 == signature }
        if supported {
            motionUIDs.append(signature)
            if motionUIDs.count > 24 { motionUIDs.removeFirst(motionUIDs.count - 24) }
        } else {
            nonMotionUIDs.append(signature)
            if nonMotionUIDs.count > 24 { nonMotionUIDs.removeFirst(nonMotionUIDs.count - 24) }
        }
        UserDefaults.standard.set(motionUIDs, forKey: Self.motionUIDCacheKey)
        UserDefaults.standard.set(nonMotionUIDs, forKey: Self.nonMotionUIDCacheKey)
    }

    private func syncWorkoutStandbyState() {
        let wasActive = isWorkoutStandbyActive
        let shouldBeActive = workoutStandbyRequested
            && isHeadphoneRouteActive
            && BojiVoiceCoach221.shared.voiceCoachEnabled
        if shouldBeActive {
            if !isWorkoutStandbyActive {
                isWorkoutStandbyActive = true
            }
            startSilentAudioKeepaliveIfNeeded()
        } else if isWorkoutStandbyActive {
            isWorkoutStandbyActive = false
            stopSilentAudioKeepalive()
            stopHeadPreviewIfIdle()
        }
        if wasActive != isWorkoutStandbyActive {
            BojiAppModel.shared.notifications.refreshRestNotificationSoundIfNeeded()
        }
    }

    private func startSilentAudioKeepaliveIfNeeded() {
        let session = AVAudioSession.sharedInstance()
        if !synthesizer.isSpeaking {
            try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try? session.setActive(true)
        }
        if silentKeepalivePlayer == nil {
            let wav = Self.makeSilentWAVData(sampleRate: 8000, durationSeconds: 1)
            if let player = try? AVAudioPlayer(data: wav, fileTypeHint: AVFileType.wav.rawValue) {
                player.numberOfLoops = -1
                player.volume = 0.01
                player.prepareToPlay()
                silentKeepalivePlayer = player
            }
        }
        if silentKeepalivePlayer?.isPlaying != true {
            silentKeepalivePlayer?.play()
        }
        Self.setKeepaliveFlag(silentKeepalivePlayer?.isPlaying == true)
    }

    private func stopSilentAudioKeepalive() {
        silentKeepalivePlayer?.stop()
        silentKeepalivePlayer = nil
        Self.setKeepaliveFlag(false)
        if !synthesizer.isSpeaking, activeRunExerciseID == nil {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            audioSessionConfigured = false
        }
    }

    private static func makeSilentWAVData(sampleRate: UInt32, durationSeconds: UInt32) -> Data {
        let channels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let bytesPerSample = UInt32(bitsPerSample / 8)
        let dataSize = sampleRate * durationSeconds * UInt32(channels) * bytesPerSample
        let byteRate = sampleRate * UInt32(channels) * bytesPerSample
        let blockAlign = channels * (bitsPerSample / 8)
        let chunkSize = 36 + dataSize

        var data = Data()
        data.reserveCapacity(Int(44 + dataSize))
        data.append(contentsOf: [0x52, 0x49, 0x46, 0x46]) // "RIFF"
        withUnsafeBytes(of: chunkSize.littleEndian) { data.append(contentsOf: $0) }
        data.append(contentsOf: [0x57, 0x41, 0x56, 0x45]) // "WAVE"
        data.append(contentsOf: [0x66, 0x6D, 0x74, 0x20]) // "fmt "
        withUnsafeBytes(of: UInt32(16).littleEndian) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt16(1).littleEndian) { data.append(contentsOf: $0) } // PCM
        withUnsafeBytes(of: channels.littleEndian) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: sampleRate.littleEndian) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: byteRate.littleEndian) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: blockAlign.littleEndian) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: bitsPerSample.littleEndian) { data.append(contentsOf: $0) }
        data.append(contentsOf: [0x64, 0x61, 0x74, 0x61]) // "data"
        withUnsafeBytes(of: dataSize.littleEndian) { data.append(contentsOf: $0) }
        data.append(Data(count: Int(dataSize)))
        return data
    }

    private var calibrationTask: Task<Void, Never>?
    private var calibrationPitchBuffer: [Double] = []
    private var calibrationRollBuffer: [Double] = []
    private var isCollectingCalibration = false

    func calibrateNeutralBaseline() {
        calibrationTask?.cancel()
        calibrationPitchBuffer.removeAll()
        calibrationRollBuffer.removeAll()
        isCollectingCalibration = true
        if !isStreamingHeadMotion {
            startHeadPreview(allowSimulatorFallback: true)
        }
        // 等待 1.4 秒采集真实多帧头部姿态取中位数，避免点击瞬间尚未收到第一帧就把 0.0° 存为基准。
        calibrationTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1400))
            guard !Task.isCancelled, let self else { return }
            self.isCollectingCalibration = false
            let pitchSamples = self.calibrationPitchBuffer
            let rollSamples = self.calibrationRollBuffer
            self.calibrationPitchBuffer.removeAll()
            self.calibrationRollBuffer.removeAll()
            guard !pitchSamples.isEmpty || self.isStreamingHeadMotion else {
                self.lastGestureStatus = "未收到耳机姿态数据，请戴稳 AirPods 后再试"
                return
            }
            let medianPitch: Double = {
                guard !pitchSamples.isEmpty else { return self.currentPitchDeg }
                let s = pitchSamples.sorted()
                return s[s.count / 2]
            }()
            let medianRoll: Double = {
                guard !rollSamples.isEmpty else { return self.currentRollDeg }
                let s = rollSamples.sorted()
                return s[s.count / 2]
            }()
            var profile = self.calibration
            profile.neutralPitchDeg = (medianPitch * 10).rounded() / 10
            profile.neutralRollDeg = (medianRoll * 10).rounded() / 10
            profile.calibratedAt = Date()
            profile.isCalibrated = true
            self.calibration = profile
            if let data = try? JSONEncoder().encode(profile) {
                UserDefaults.standard.set(data, forKey: "boji.sense.airpods.calibration")
            }
            BojiHaptics.success()
            self.speakCue("头部基准角度已校准")
            self.stopHeadPreviewIfIdle()
        }
    }

    // MARK: - 跑步/爬楼姿态哨兵

    func startRunningMonitor(exerciseID: UUID, exerciseName: String) {
        activeRunExerciseID = exerciseID
        activeRunName = exerciseName
        activeRunStartedAt = Date()
        lastCueText = nil
        liveCadenceSPM = 0
        liveStabilityScore = 100
        // 每次跑步重新计数；姿态分析器等第一帧数据到达时再建（没戴耳机就一直是 nil）
        postureAnalyzer = nil
        analyzerFrameCount = 0

        if motionManager.isDeviceMotionAvailable {
            isHardwareAvailable = true
            startRealCoreMotionIfNeeded()
        } else {
            isHardwareAvailable = false
            #if targetEnvironment(simulator)
            // 模拟器：保留预览数据，仅用于演示
            startSimulatorPreviewLoop()
            #else
            // 真机没有耳机：不造任何数据，等用户戴上 AirPods 后由代理接管
            enterWaitingForDeviceState()
            postureAnalyzer = nil
            analyzerFrameCount = 0
            #endif
        }
        BojiHaptics.light()
    }

    func stopAndFinalizeRunReport() -> AirPodsRunPostureReport? {
        guard let name = activeRunName else { return nil }
        // 没有真实样本（没戴耳机 / 一帧都没收到）就不产出报告，避免「0 分报告」污染训练数据
        guard let analyzer = postureAnalyzer, analyzerFrameCount > 0 else {
            clearRunMonitorState()
            return nil
        }
        let report = analyzer.finalizeReport(exerciseName: name, endedAt: Date())
        clearRunMonitorState()
        if audioSessionConfigured {
            if !isWorkoutStandbyActive {
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            }
            audioSessionConfigured = false
        }
        BojiHaptics.success()
        return report
    }

    /// 结束本次跑步监测的会话状态（没有样本时也要清理，避免残留成下一次跑步的脏状态）。
    private func clearRunMonitorState() {
        activeRunExerciseID = nil
        activeRunName = nil
        activeRunStartedAt = nil
        postureAnalyzer = nil
        analyzerFrameCount = 0
        stopHeadPreviewIfIdle()
    }

    /// 真机没有耳机时的安全状态：不产数据、不造预览，等待 AirPods 接入。
    private func enterWaitingForDeviceState() {
        syncAuthorizationState()
        // 权限被拒是更硬的状态，不能被「等设备」盖掉。
        if !authorizationDenied { linkState = .waitingForDevice }
        isStreamingHeadMotion = false
        isSimulatorPreviewActive = false
        liveCadenceSPM = 0
        // 耳机可能已经连着，只是这轮没起流——交给路由把状态点刷新成真实值
        refreshAudioRoute()
    }

    /// 按当前敏感度设置构造跑步姿态分析器（开始跑步时和第一帧数据到达时共用同一套阈值）。
    private func makeRunPostureAnalyzer() -> RunningPostureAnalyzer {
        let sensitivity = UserDefaults.standard.object(forKey: "boji.sense.airpods.headDownSensitivity") as? Int ?? 1
        let (enterDeg, sustain): (Double, TimeInterval) = {
            switch sensitivity {
            case 0: return (-12, 4)
            case 2: return (-20, 8)
            default: return (-16, 6)
            }
        }()
        let skipHeadDownOnTreadmill = UserDefaults.standard.object(forKey: "boji.sense.airpods.treadmillSkipHeadDown") as? Bool ?? true
        let effectiveHeadDown = headDownAlertEnabled && !(skipHeadDownOnTreadmill && (activeRunName ?? "").contains("跑步机"))
        return RunningPostureAnalyzer(
            calibration: calibration,
            headDownThresholdDeg: enterDeg,
            headDownSustainSeconds: sustain,
            headDownEnabled: effectiveHeadDown,
            fatigueEnabled: fatigueAlertEnabled
        )
    }

    /// 耳机中途接入后重新接管：仅在跑步姿态监测或平视校准进行中时补开真实 CoreMotion 流，力量训练只维持语音保活不空跑 50Hz 传感器。
    private func resumeRealMotionAfterHeadphoneConnect() {
        guard motionManager.isDeviceMotionAvailable else { return }
        isHardwareAvailable = true
        deviceSupportsHeadphoneMotion = true
        syncWorkoutStandbyState()
        guard activeRunExerciseID != nil || isCollectingCalibration else { return }
        startRealCoreMotionIfNeeded()
    }

    // MARK: - 音频路由（「耳机已连接」的唯一权威来源）

    /// 起 App 即开始监听音频路由。只读探测，不抢音频焦点。
    private func startAudioRouteMonitoring() {
        // .ambient + mixWithOthers：不打断用户正在播放的音乐，也不会把别人的音频压下去。
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
        try? session.setActive(true)

        routeObserverToken = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: session,
            queue: .main
        ) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            let reason = raw.flatMap { AVAudioSession.RouteChangeReason(rawValue: $0) }
            Task { @MainActor [weak self] in
                self?.handleAudioRouteChange(reason)
            }
        }

        // 后台期间耳机可能连上/断开，权限也可能刚在系统设置里放开，回前台统统重读一遍。
        foregroundObserverToken = NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.recoverAfterPermissionChange()
            }
        }

        // 通话或系统打断结束时恢复训练期静音保活与头部姿态流，避免中途接电话后锁屏点头失效。
        interruptionObserverToken = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: session,
            queue: .main
        ) { [weak self] note in
            let typeRaw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let type = typeRaw.flatMap { AVAudioSession.InterruptionType(rawValue: $0) }
            Task { @MainActor [weak self] in
                self?.handleAudioSessionInterruption(type)
            }
        }

        refreshAudioRoute(triggerProbe: true)
    }

    private func handleAudioSessionInterruption(_ type: AVAudioSession.InterruptionType?) {
        guard let type else { return }
        switch type {
        case .began:
            silentKeepalivePlayer?.pause()
            Self.setKeepaliveFlag(false)
        case .ended:
            if isWorkoutStandbyActive {
                startSilentAudioKeepaliveIfNeeded()
            }
            if activeRunExerciseID != nil {
                startRealCoreMotionIfNeeded()
            }
        @unknown default:
            break
        }
    }

    private func handleAudioRouteChange(_ reason: AVAudioSession.RouteChangeReason?) {
        refreshAudioRoute(triggerProbe: true)
        syncWorkoutStandbyState()
        BojiAppModel.shared.notifications.refreshRestNotificationSoundIfNeeded()
        // 跑步中途重新戴上支持头部追踪的耳机时自动恢复姿态流。
        if isHeadphoneConnected, activeRunExerciseID != nil {
            startRealCoreMotionIfNeeded()
        }
        #if DEBUG
        if let reason {
            print("[AirPods] 音频路由变化 reason=\(reason.rawValue)")
        }
        #endif
    }

    /// 重新读取当前音频路由，刷新「耳机已连接」与耳机硬件能力。
    /// 这是唯一写 `isHeadphoneRouteActive` 的地方，避免多处状态互相覆盖。
    /// `triggerProbe` 默认为 false：在起流 / 停流内部调用时绝不重入探测，防止递归调用栈溢出。
    private func refreshAudioRoute(triggerProbe: Bool = false) {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        let headphoneOutputs = outputs.filter { Self.headphonePortTypes.contains($0.portType) }
        let routed = !headphoneOutputs.isEmpty
        // 仅按物理耳机 UID（回退 portName）标识同一副耳机，不包含 A2DP/HFP 等瞬态 portType，
        // 避免播报语音或来电切换协议时把同一副 AirPods Pro 的头部追踪状态误清空。
        let routeSignature = Array(Set(headphoneOutputs.map { out in
            let id = out.uid.trimmingCharacters(in: .whitespacesAndNewlines)
            return id.isEmpty ? out.portName : id
        })).sorted().joined(separator: "|")

        if isHeadphoneRouteActive != routed {
            isHeadphoneRouteActive = routed
            #if DEBUG
            let names = outputs.map { "\($0.portType.rawValue)/\($0.portName)" }.joined(separator: ",")
            print("[AirPods] 音频路由 → \(routed ? "耳机已接入" : "无耳机") [\(names)]")
            #endif
        }
        BojiVoiceCoach221.shared.syncHeadphoneRouteState(routed)

        // 耳机拔出或切换了另一副物理耳机时，刷新头部追踪能力结论（优先命中本地 UID 缓存实现 0ms 恢复）
        if !routed {
            capabilityProbeTask?.cancel()
            capabilityProbeTask = nil
            isProbingCapability = false
            lastProbedRouteSignature = ""
            if isMotionHeadphoneConnected { isMotionHeadphoneConnected = false }
            if hasConfirmedNonMotionHeadphone { hasConfirmedNonMotionHeadphone = false }
        } else if routeSignature != lastProbedRouteSignature {
            lastProbedRouteSignature = routeSignature
            capabilityProbeTask?.cancel()
            capabilityProbeTask = nil
            isProbingCapability = false
            if isStreamingHeadMotion {
                isMotionHeadphoneConnected = true
                hasConfirmedNonMotionHeadphone = false
            } else if let cached = cachedMotionCapability(for: routeSignature) {
                isMotionHeadphoneConnected = cached
                hasConfirmedNonMotionHeadphone = !cached
            } else {
                isMotionHeadphoneConnected = false
                hasConfirmedNonMotionHeadphone = false
            }
        }

        // init 时的一次性能力快照会过期：耳机换了、连上或断开都要重读
        let available = motionManager.isDeviceMotionAvailable
        if isHardwareAvailable != available { isHardwareAvailable = available }
        if deviceSupportsHeadphoneMotion != available { deviceSupportsHeadphoneMotion = available }

        // 耳机已经不在路由上，姿态流不可能还在送帧
        if !routed, !motionManager.isDeviceMotionActive, isStreamingHeadMotion {
            isStreamingHeadMotion = false
            if linkState == .streaming { linkState = .waitingForDevice }
        }

        // 权限会变（用户去设置里放开、或换了受管设备），每次都按系统当前值同步，
        // 不允许 `.unauthorized` 变成再也出不去的一潭死水。
        syncAuthorizationState()
        guard !authorizationDenied else { return }

        if !available {
            // 这台 iPhone 本身不支持耳机动作，跟戴的是哪副耳机无关。
            if linkState != .unsupported { linkState = .unsupported }
        } else if linkState == .unsupported {
            if !isStreamingHeadMotion { linkState = .waitingForDevice }
        }

        // 仅在外部路由事件 / 冷启动 / 回前台时，对尚未缓存过的新耳机触发一次 2.5s 静默探测（仅服务跑步姿态）
        if triggerProbe && routed && available && !isMotionHeadphoneConnected && !hasConfirmedNonMotionHeadphone {
            probeMotionHeadphoneCapability(force: activeRunExerciseID != nil)
        }
    }

    /// 把系统权威权限读回来，并且只在真的变化时改发布值，避免无意义刷新。
    private func syncAuthorizationState() {
        let status = CMHeadphoneMotionManager.authorizationStatus()
        let denied = (status == .denied || status == .restricted)
        if authorizationDenied != denied { authorizationDenied = denied }
        if denied {
            if linkState != .unauthorized { linkState = .unauthorized }
            if isStreamingHeadMotion { isStreamingHeadMotion = false }
            return
        }
        if linkState == .unauthorized {
            linkState = isStreamingHeadMotion ? .streaming : .waitingForDevice
        }
    }

    /// 回前台时调用：权限刚刚被放开的话，状态要自己恢复，不能让用户重进 App。
    private func recoverAfterPermissionChange() {
        let wasDenied = authorizationDenied
        refreshAudioRoute(triggerProbe: true)
        syncWorkoutStandbyState()
        guard wasDenied, !authorizationDenied else { return }
        isHardwareAvailable = motionManager.isDeviceMotionAvailable
        // 权限放开后如果耳机就在路由上，直接把真实数据流接回来。
        if isHeadphoneRouteActive { startRealCoreMotionIfNeeded() }
    }

    // MARK: - 10 秒点头/摇头确认门控

    func openConfirmationGate(
        title: String,
        subtitle: String,
        exerciseID: UUID,
        setID: UUID,
        date: Date,
        reps: Int,
        weight: Double,
        durationSeconds: Int? = nil,
        sourceBadge: String = "手表识别",
        duration: TimeInterval = 10.0,
        onConfirm: @escaping @MainActor () -> Void,
        onReject: @escaping @MainActor () -> Void
    ) {
        let now = Date()
        let item = PendingConfirmation(
            title: title,
            subtitle: subtitle,
            exerciseID: exerciseID,
            setID: setID,
            date: date,
            targetReps: reps,
            targetWeight: weight,
            durationSeconds: durationSeconds,
            openedAt: now,
            expiresAt: now.addingTimeInterval(duration),
            sourceBadge: sourceBadge,
            onConfirm: onConfirm,
            onReject: onReject
        )
        if pendingConfirmation != nil {
            if pendingConfirmation?.setID != setID && !pendingQueue.contains(where: { $0.setID == setID }) {
                pendingQueue.append(item)
            }
            return
        }
        activateConfirmation(item, duration: duration)
    }

    private func activateConfirmation(_ item: PendingConfirmation, duration: TimeInterval) {
        let now = Date()
        refreshAudioRoute()
        pendingConfirmation = item
        pendingConfirmationExpired = false
        gestureGate.open(at: now, duration: duration)

        // 仅在真正支持头部姿态且未拒权时提示「点头确认」，避免普通蓝牙/有线耳机误导用户。
        let canNod = canDetectHeadGestures
        if canNod {
            lastGestureStatus = "轻点一次头确认本组，摇头取消（低头看表不误触）"
            startHeadPreview(allowSimulatorFallback: false)
            // 极简播报（~1 秒说完），不抢占确认窗口
            let prompt: String = {
                if let sec = item.durationSeconds, sec > 0 {
                    return "\(sec)秒，点头确认"
                }
                if item.targetReps > 0 {
                    return "\(item.targetReps)次，点头确认"
                }
                return "完成一组，点头确认"
            }()
            speakCue(prompt, interrupt: true)
        } else if nodConfirmEnabled && authorizationDenied {
            lastGestureStatus = "未开启运动与健身权限，点下面的「立即确认完成」记入"
        } else if nodConfirmEnabled && isHeadphoneRouteActive && !hasConfirmedNonMotionHeadphone && deviceSupportsHeadphoneMotion {
            // 新接入耳机尚在探测首帧期间，仍主动起流兜底，收到首帧即可立刻支持点头
            lastGestureStatus = "正在连接耳机头部传感器，也可直接点下方确认"
            startHeadPreview(allowSimulatorFallback: false)
        } else if nodConfirmEnabled && isHeadphoneRouteActive {
            lastGestureStatus = "当前耳机不支持头部追踪，点下面的「立即确认完成」记入"
        } else if nodConfirmEnabled {
            lastGestureStatus = "未佩戴支持头部追踪的 AirPods，点「立即确认完成」记入"
        } else {
            lastGestureStatus = "点「立即确认完成」记入，点「修改数值」自己改"
        }

        gateExpiryTask?.cancel()
        gateExpiryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled, let self, self.pendingConfirmation?.id == item.id else { return }
            self.gestureGate.close()
            if self.activeRunExerciseID == nil && !self.isWorkoutStandbyActive {
                self.stopAllMotionFeeds()
            }
            // 超时保留这一组，绝不自动替用户记入或丢弃
            self.pendingConfirmationExpired = true
            self.lastGestureStatus = "没有确认，这一组不会自动记上"
        }
    }

    private func advancePendingQueueIfNeeded() {
        guard pendingConfirmation == nil, !pendingQueue.isEmpty else {
            stopHeadPreviewIfIdle()
            return
        }
        let next = pendingQueue.removeFirst()
        let duration = max(4.0, next.expiresAt.timeIntervalSince(next.openedAt))
        activateConfirmation(next, duration: duration)
    }

    /// 切换账号或退出登录时清空全部未确认门控，避免跨账号串写。
    func clearPendingConfirmations() {
        gateExpiryTask?.cancel()
        gateExpiryTask = nil
        gestureGate.close()
        pendingConfirmation = nil
        pendingQueue.removeAll()
        pendingConfirmationExpired = false
        lastGestureStatus = nil
        stopHeadPreviewIfIdle()
    }

    /// 设置页自检：不绑定真实训练组，只拉起同一套点头/摇头确认。确认回调里不会写训练记录。
    func presentSetConfirmation(
        title: String,
        subtitle: String,
        sourceBadge: String,
        onConfirm: @escaping @MainActor () -> Void,
        onReject: @escaping @MainActor () -> Void
    ) {
        openConfirmationGate(
            title: title,
            subtitle: subtitle,
            exerciseID: UUID(),
            setID: UUID(),
            date: Date(),
            reps: 0,
            weight: 0,
            sourceBadge: sourceBadge,
            onConfirm: onConfirm,
            onReject: onReject
        )
    }

    func dismissPendingConfirmation(for setID: UUID) {
        pendingQueue.removeAll { $0.setID == setID }
        guard pendingConfirmation?.setID == setID else { return }
        gateExpiryTask?.cancel()
        gateExpiryTask = nil
        gestureGate.close()
        pendingConfirmation = nil
        pendingConfirmationExpired = false
        lastGestureStatus = nil
        advancePendingQueueIfNeeded()
    }

    func confirmPendingNow(viaHeadGesture: Bool = false) {
        guard let item = pendingConfirmation else { return }
        gateExpiryTask?.cancel()
        gestureGate.close()
        pendingConfirmation = nil
        pendingConfirmationExpired = false
        lastGestureStatus = "已确认记录本组"
        BojiHaptics.success()
        if viaHeadGesture {
            speakCue("已记入", interrupt: true)
        }
        item.onConfirm()
        advancePendingQueueIfNeeded()
    }

    func rejectPendingNow(viaHeadGesture: Bool = false) {
        guard let item = pendingConfirmation else { return }
        gateExpiryTask?.cancel()
        gestureGate.close()
        pendingConfirmation = nil
        pendingConfirmationExpired = false
        lastGestureStatus = "已留待手动修改次数/重量"
        BojiHaptics.light()
        if viaHeadGesture {
            speakCue("已取消", interrupt: true)
        }
        item.onReject()
        advancePendingQueueIfNeeded()
    }

    // MARK: - 底层 CoreMotion 接收与 TTS 语音

    private func startRealCoreMotionIfNeeded() {
        // 每次起流前都重读一遍路由与硬件能力，避免用着手机换来换去之后状态还停在旧值
        refreshAudioRoute()
        guard !motionManager.isDeviceMotionActive else {
            // 已经在送流：isStreamingHeadMotion 由真实帧到达时置位，这里不预置
            return
        }
        let status = CMHeadphoneMotionManager.authorizationStatus()
        if status == .denied || status == .restricted {
            authorizationDenied = true
            linkState = .unauthorized
            isStreamingHeadMotion = false
            return
        }

        if linkState != .streaming {
            linkState = .waitingForDevice
        }
        // 重开真实数据流：采样率估算窗口重新开始
        lastSampleAt = nil
        lastMotionTimestamp = nil
        sampleIntervals.removeAll()
        smoothedSampleRateHz = nil
        measuredSampleRateHz = nil
        startLinkWatchdog()
        motionManager.startDeviceMotionUpdates(to: motionQueue) { [weak self] motion, error in
            guard let self else { return }
            if let error {
                let nsErr = error as NSError
                Task { @MainActor in
                    if nsErr.code == Int(CMErrorMotionActivityNotAuthorized.rawValue) {
                        self.authorizationDenied = true
                        self.linkState = .unauthorized
                    }
                }
                return
            }
            guard let motion else { return }
            let t = motion.timestamp
            let pitchDeg = motion.attitude.pitch * 180.0 / .pi
            let rollDeg = motion.attitude.roll * 180.0 / .pi
            let yawDeg = motion.attitude.yaw * 180.0 / .pi
            // rotationRate 为耳机机身坐标系，随耳道斜角与 AirPods Pro/Max 佩戴结构偏转；
            // 取旋转不变的三轴合角速度模长，避免单轴映射在部分耳型上误杀真实点头/摇头。
            let rx = motion.rotationRate.x, ry = motion.rotationRate.y, rz = motion.rotationRate.z
            let totalGyroSpeedRadS = sqrt(rx * rx + ry * ry + rz * rz)
            // 保留重力方向有符号竖直加速度（避免 abs() 全波整流导致步频翻倍）
            let gx = motion.gravity.x, gy = motion.gravity.y, gz = motion.gravity.z
            let gNorm = max(0.001, sqrt(gx * gx + gy * gy + gz * gz))
            let verticalG = (motion.userAcceleration.x * gx + motion.userAcceleration.y * gy + motion.userAcceleration.z * gz) / gNorm
            Task { @MainActor [weak self] in
                guard let self else { return }
                // 这两项在起流后每帧都是同一个值，只在真正发生状态跃迁时写。
                if self.linkState != .streaming { self.linkState = .streaming }
                if !self.isStreamingHeadMotion { self.isStreamingHeadMotion = true }
                if !self.isMotionHeadphoneConnected {
                    let wasProbing = self.isProbingCapability
                    self.isProbingCapability = false
                    self.isMotionHeadphoneConnected = true
                    self.hasConfirmedNonMotionHeadphone = false
                    self.capabilityProbeTask?.cancel()
                    self.capabilityProbeTask = nil
                    self.recordMotionCapability(uid: self.lastProbedRouteSignature, supported: true)
                    self.syncWorkoutStandbyState()
                    if wasProbing {
                        self.stopMotionIfOnlyProbing()
                    }
                }
                self.lastSampleAt = Date()
                self.updateMeasuredSampleRate(withMotionTimestamp: t)
                self.ingestMotionSample(
                    t: t,
                    pitchDeg: pitchDeg,
                    rollDeg: rollDeg,
                    yawDeg: yawDeg,
                    verticalAccelG: verticalG,
                    pitchRateRadS: totalGyroSpeedRadS,
                    yawRateRadS: totalGyroSpeedRadS
                )
            }
        }
    }

    /// 用 CMDeviceMotion.timestamp（秒）的相邻差分估算耳机真实采样率：滑动窗口中位数 + EMA 平滑。
    /// 只用于观测，不参与任何算法阈值。
    private func updateMeasuredSampleRate(withMotionTimestamp ts: TimeInterval) {
        defer { lastMotionTimestamp = ts }
        guard let last = lastMotionTimestamp else { return }
        let dt = ts - last
        guard dt > 0.0005, dt < 1.0 else { return }   // 过滤异常间隔
        sampleIntervals.append(dt)
        if sampleIntervals.count > 30 { sampleIntervals.removeFirst(sampleIntervals.count - 30) }
        guard sampleIntervals.count >= 5 else { return }
        let sorted = sampleIntervals.sorted()
        let median = sorted[sorted.count / 2]
        guard median > 0 else { return }
        let instant = 1.0 / median
        if let smoothed = smoothedSampleRateHz {
            smoothedSampleRateHz = smoothed + (instant - smoothed) * 0.2
        } else {
            smoothedSampleRateHz = instant
        }
        // 0.5s 节流：这个值只用于 DEBUG 打印，不再触发 SwiftUI 刷新
        let now = Date()
        guard now.timeIntervalSince(lastSampleRatePublishAt) >= 0.5 else { return }
        lastSampleRatePublishAt = now
        measuredSampleRateHz = smoothedSampleRateHz
        #if DEBUG
        print("[AirPods] 耳机实测采样率 ≈ \(String(format: "%.1f", smoothedSampleRateHz ?? 0)) Hz")
        #endif
    }

    private func startLinkWatchdog() {
        linkWatchdogTask?.cancel()
        linkWatchdogTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self else { break }
                if self.authorizationDenied {
                    self.syncAuthorizationState()
                    if self.authorizationDenied { continue }
                }
                if !self.motionManager.isDeviceMotionAvailable {
                    // 设备能力不足才叫不支持；耳机没连是另一回事，交给音频路由。
                    if self.linkState != .unauthorized, self.linkState != .unsupported {
                        self.linkState = .unsupported
                    }
                    continue
                }
                if self.motionManager.isDeviceMotionActive {
                    // 3 秒内没有新帧（含一帧都没收到）：姿态流断了。
                    // 注意这只说明「没有姿态数据」，不等于「耳机断开」——连接状态由音频路由负责。
                    let lastSampleAge = self.lastSampleAt.map { Date().timeIntervalSince($0) } ?? .infinity
                    if lastSampleAge > 3 {
                        self.isStreamingHeadMotion = false
                        if self.linkState == .streaming { self.linkState = .waitingForDevice }
                        self.refreshAudioRoute()
                    }
                }
            }
        }
    }

    /// 供跑步引擎注入手机计步器步频，做八度修正。
    func updatePedometerCadenceReference(_ spm: Int) {
        lastPedometerReferenceSPM = spm
        postureAnalyzer?.updatePedometerReference(spm)
    }

    /// 模拟器预览数据：只有模拟器才编译这段代码，真机永远不会伪造步频/跑姿。
    private func startSimulatorPreviewLoop() {
        #if targetEnvironment(simulator)
        guard simTask == nil else { return }
        isSimulatorPreviewActive = true
        isStreamingHeadMotion = true
        simTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                self.previewTick += 0.1
                let t = self.previewTick
                let pitch = sin(t * 1.4) * 3.5 + self.calibration.neutralPitchDeg
                let roll = sin(t * 2.8) * 2.2
                let yaw = cos(t * 0.8) * 3.0
                let accel = abs(sin(t * 9.0)) * 0.45
                self.ingestMotionSample(
                    t: t,
                    pitchDeg: pitch,
                    rollDeg: roll,
                    yawDeg: yaw,
                    verticalAccelG: accel
                )
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        #endif
    }

    private func stopAllMotionFeeds() {
        if motionManager.isDeviceMotionActive {
            motionManager.stopDeviceMotionUpdates()
        }
        linkWatchdogTask?.cancel()
        linkWatchdogTask = nil
        simTask?.cancel()
        simTask = nil
        isSimulatorPreviewActive = false
        isStreamingHeadMotion = false
        measuredSampleRateHz = nil
        smoothedSampleRateHz = nil
        lastMotionTimestamp = nil
        sampleIntervals.removeAll()
        if linkState == .streaming {
            linkState = .waitingForDevice
        }
        // 流停了但耳机还在：状态点必须继续显示「已连接」，不能跟着退成「等待连接」
        refreshAudioRoute()
    }

    private func ingestMotionSample(
        t: TimeInterval,
        pitchDeg: Double,
        rollDeg: Double,
        yawDeg: Double,
        verticalAccelG: Double,
        pitchRateRadS: Double? = nil,
        yawRateRadS: Double? = nil
    ) {
        // 全采样率写入普通属性：算法、校准、TimelineView 都读这里，但不会发布 objectWillChange。
        currentPitchDeg = pitchDeg
        currentRollDeg = rollDeg
        currentYawDeg = yawDeg
        if isCollectingCalibration {
            calibrationPitchBuffer.append(pitchDeg)
            calibrationRollBuffer.append(rollDeg)
        }

        // 姿态分析器等第一帧数据到达才创建：没戴耳机时 postureAnalyzer 一直是 nil，
        // 也就不会有「0 分跑姿报告」落库。
        if activeRunExerciseID != nil, postureAnalyzer == nil {
            let analyzer = makeRunPostureAnalyzer()
            if let ref = lastPedometerReferenceSPM {
                analyzer.updatePedometerReference(ref)
            }
            postureAnalyzer = analyzer
        }

        if let analyzer = postureAnalyzer {
            analyzerFrameCount += 1
            let alert = analyzer.process(
                HeadPostureFrame(
                    t: t,
                    pitchDeg: pitchDeg,
                    rollDeg: rollDeg,
                    yawDeg: yawDeg,
                    verticalAccelG: verticalAccelG
                )
            )
            let now = Date()
            if now.timeIntervalSince(lastLiveMetricsRefresh) >= 0.5 || alert != nil {
                lastLiveMetricsRefresh = now
                let live = analyzer.liveMetrics()
                if liveStabilityScore != live.stabilityScore { liveStabilityScore = live.stabilityScore }
                if liveCadenceSPM != live.averageCadenceSPM { liveCadenceSPM = live.averageCadenceSPM }
            }

            if let alert {
                let skipHeadDownOnTreadmill = UserDefaults.standard.object(forKey: "boji.sense.airpods.treadmillSkipHeadDown") as? Bool ?? true
                let shouldSpeak: Bool = {
                    switch alert {
                    case .headDown:
                        if skipHeadDownOnTreadmill,
                           (activeRunName ?? "").contains("跑步机") {
                            return false
                        }
                        return headDownAlertEnabled
                    case .fatigueDrift: return fatigueAlertEnabled
                    }
                }()
                if shouldSpeak {
                    lastCueText = alert.spokenPrompt
                    speakCue(alert.spokenPrompt)
                }
            }
        }

        if nodConfirmEnabled, let pending = pendingConfirmation {
            let now = Date()
            let totalWindow = pending.expiresAt.timeIntervalSince(pending.openedAt)
            // 门控开启后前 0.25s 忽略放下器械的余震，不污染点头静止基准
            if totalWindow < 2.0 || now.timeIntervalSince(pending.openedAt) >= 0.25 {
                let decision = gestureGate.ingest(
                    pitchDeg: pitchDeg,
                    yawDeg: yawDeg,
                    pitchRateRadS: pitchRateRadS,
                    yawRateRadS: yawRateRadS,
                    at: now
                )
                switch decision {
                case .nodConfirm: confirmPendingNow(viaHeadGesture: true)
                case .shakeReject: rejectPendingNow(viaHeadGesture: true)
                case .none: break
                }
            }
        }
    }

    private func configureAudioSessionForVoicePrompt() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers, .mixWithOthers])
        try? session.setActive(true)
        audioSessionConfigured = true
    }

    private func deactivateAudioSessionIfIdle() {
        guard !synthesizer.isSpeaking, audioSessionConfigured else { return }
        audioSessionConfigured = false
        let session = AVAudioSession.sharedInstance()
        if isWorkoutStandbyActive {
            // 训练保活开启中：立即恢复外部音乐音量（去掉 duckOthers），但保持会话活跃以维持锁屏接收与点头流。
            try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try? session.setActive(true)
            if silentKeepalivePlayer?.isPlaying != true {
                silentKeepalivePlayer?.play()
            }
            Self.setKeepaliveFlag(silentKeepalivePlayer?.isPlaying == true)
            return
        }
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        // 会话停用后路由查询可能失真，立刻补读一次，避免状态点闪成「未连接」
        refreshAudioRoute()
    }

    var isSpeakingVoiceCue: Bool { synthesizer.isSpeaking }

    private func speakCue(_ text: String, interrupt: Bool = false) {
        if synthesizer.isSpeaking {
            if interrupt {
                synthesizer.stopSpeaking(at: .immediate)
            } else {
                return
            }
        }
        configureAudioSessionForVoicePrompt()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = BojiVoiceCoach221.preferredTaiwanFemaleVoice()
        utterance.rate = 0.51
        utterance.pitchMultiplier = 1.04
        utterance.volume = 0.88
        synthesizer.speak(utterance)
    }
}

private final class SpeechSessionDelegate: NSObject, AVSpeechSynthesizerDelegate {
    var onDidFinish: (@MainActor () -> Void)?

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let handler = onDidFinish
        Task { @MainActor in handler?() }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let handler = onDidFinish
        Task { @MainActor in handler?() }
    }
}

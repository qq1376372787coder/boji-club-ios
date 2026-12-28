import Foundation
import SwiftUI
import AVFoundation

// MARK: - BUILD221：耳机智能语音教练（台湾温柔女声工作室语音包 + zh-TW 本地兜底 + 仅耳机播放防社死）

/// 力量训练耳机智能语音教练。
///
/// 职责：
/// 1. 严格遵循「仅连接耳机时播报」原则（内置扬声器绝不出声，设置页「试听」按钮除外），自动压低背景音乐并在播完后恢复。
/// 2. 优先无缝串播内置台湾女声工作室语音包（`VoiceCoachTW/*.m4a`，78 条覆盖 28 类 BOJI Q2.0 标准动作、组数、次数、智能休息与提前提醒）；
///    遇到动作库冷门动作或非常规次数时，自动回退 iOS 原生 `zh-TW` 女声（美佳），保证任何动作都能自然播报。
/// 3. 与既有 `BojiRestAlertEngine`（`training.rest.preAlertSeconds` 预设 + 短休息折算）和 `AppNotificationService` 协同，
///    耳机连接时由语音教练无缝接管播报，不重复响蜂鸣或叠音；拔下耳机自动退回既有提示音与系统通知。
@MainActor
final class BojiVoiceCoach221: ObservableObject {
    static let shared = BojiVoiceCoach221()

    static let enabledKey = "boji.voiceCoach.enabled"
    static let autoDetectKey = "boji.voiceCoach.autoDetect"
    static let restTimerKey = "boji.voiceCoach.restTimer"
    static let conciseKey = "boji.voiceCoach.concise"

    /// 音频路由被视为「已连接耳机」的端口集合（所有 AirPods、蓝牙耳机、有线/USB 耳机均支持，无需头部追踪传感器）。
    static let headphonePortTypes: Set<AVAudioSession.Port> = [
        .bluetoothA2DP, .bluetoothHFP, .bluetoothLE, .headphones, .headsetMic, .usbAudio
    ]

    // MARK: - 线程安全状态快照（供后台线程 / UNUserNotificationCenterDelegate.willPresent 无锁阻塞读取）

    private static let stateLock = NSLock()
    private nonisolated(unsafe) static var _enabledFlag = true
    private nonisolated(unsafe) static var _restTimerFlag = true
    private nonisolated(unsafe) static var _headphoneRouteFlag = false
    private nonisolated(unsafe) static var _isSpeakingFlag = false

    /// 供 `AppNotificationService.willPresent` 线程安全判断：当前是否已由耳机语音教练接管组间休息播报。
    nonisolated static var isRestVoiceHandlingActive: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _enabledFlag && _restTimerFlag && _headphoneRouteFlag
    }

    nonisolated static var isSpeakingThreadSafe: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _isSpeakingFlag
    }

    private static func syncFlags(enabled: Bool? = nil, restTimer: Bool? = nil, headphone: Bool? = nil, speaking: Bool? = nil) {
        stateLock.lock()
        if let enabled { _enabledFlag = enabled }
        if let restTimer { _restTimerFlag = restTimer }
        if let headphone { _headphoneRouteFlag = headphone }
        if let speaking { _isSpeakingFlag = speaking }
        stateLock.unlock()
    }

    // MARK: - 持久化偏好

    /// 总开关：力量训练耳机语音播报（默认开启，仅连接耳机时发声）。
    @Published var voiceCoachEnabled: Bool {
        didSet {
            UserDefaults.standard.set(voiceCoachEnabled, forKey: Self.enabledKey)
            Self.syncFlags(enabled: voiceCoachEnabled)
            if !voiceCoachEnabled { stopAll() }
            BojiAppModel.shared.airpods.refreshVoiceCoachStandby()
        }
    }

    /// 联动 BOJI Q 自动识别：识别到动作与记组确认时语音反馈。
    @Published var announceAutoDetect: Bool {
        didSet { UserDefaults.standard.set(announceAutoDetect, forKey: Self.autoDetectKey) }
    }

    /// 联动智能组间休息：同步既有提前提醒秒数、休息结束与心率回落语音提醒。
    @Published var announceRestTimer: Bool {
        didSet {
            UserDefaults.standard.set(announceRestTimer, forKey: Self.restTimerKey)
            Self.syncFlags(restTimer: announceRestTimer)
        }
    }

    /// 极简播报风格：省略智能休息原因等补充语句，只报核心动作、组数与倒计时。
    @Published var conciseMode: Bool {
        didSet { UserDefaults.standard.set(conciseMode, forKey: Self.conciseKey) }
    }

    @Published private(set) var isSpeaking: Bool = false
    @Published private(set) var lastAnnouncement: String?

    // MARK: - 播放引擎内部状态

    private enum QueueSegment {
        case clip(String)
        case tts(String)
    }

    private var queue: [QueueSegment] = []
    private var currentPlayer: AVAudioPlayer?
    private let playerDelegate = VoiceClipDelegate()
    private let synthesizer = AVSpeechSynthesizer()
    private let speechDelegate = VoiceSpeechFallbackDelegate()
    private var playbackGeneration: UInt64 = 0
    private var audioSessionDucked = false
    private var lastSpokenKey: String = ""
    private var lastSpokenAt: Date = .distantPast
    private var recentConfirmedSetIDs: [UUID: Date] = [:]

    private init() {
        let enabled = UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true
        let autoDetect = UserDefaults.standard.object(forKey: Self.autoDetectKey) as? Bool ?? true
        let restTimer = UserDefaults.standard.object(forKey: Self.restTimerKey) as? Bool ?? true
        let concise = UserDefaults.standard.object(forKey: Self.conciseKey) as? Bool ?? false
        self.voiceCoachEnabled = enabled
        self.announceAutoDetect = autoDetect
        self.announceRestTimer = restTimer
        self.conciseMode = concise
        let routed = Self.queryHeadphoneRouteActive()
        Self.syncFlags(enabled: enabled, restTimer: restTimer, headphone: routed, speaking: false)

        playerDelegate.onFinish = { [weak self] token in
            self?.handleSegmentFinished(expectedToken: token)
        }
        speechDelegate.onFinish = { [weak self] token in
            self?.handleSegmentFinished(expectedToken: token)
        }
        synthesizer.delegate = speechDelegate
    }

    // MARK: - 耳机路由检测（防外放社死）

    /// 实时查询系统音频输出路由是否为耳机（蓝牙/AirPods/有线/USB）。
    static func queryHeadphoneRouteActive() -> Bool {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        return outputs.contains { headphonePortTypes.contains($0.portType) }
    }

    /// 供 `BojiAirPodsMotionService` 路由变更时同步最新耳机状态。
    func syncHeadphoneRouteState(_ connected: Bool) {
        Self.syncFlags(headphone: connected)
        if !connected && isSpeaking {
            // 耳机中途拔下：立即停止播报，绝不切到手机外放继续念
            stopAll()
        }
    }

    /// 当前是否满足「耳机已连接 + 语音教练已开启」。
    var isReadyForHeadphoneVoice: Bool {
        let routed = Self.queryHeadphoneRouteActive()
        Self.syncFlags(headphone: routed)
        return voiceCoachEnabled && routed
    }

    /// 当前是否由语音教练接管组间休息播报。
    var canDeliverRestVoice: Bool {
        isReadyForHeadphoneVoice && announceRestTimer
    }

    // MARK: - 1. 组间休息联动（对接 BojiRestAlertEngine 既有提前量与倒计时）

    /// 组间休息提前提醒（由 `BojiRestAlertEngine` 按既有 `training.rest.preAlertSeconds` 精确触发）。
    /// 返回 `true` 表示语音教练已接管音频播报，调用方跳过原始蜂鸣提示音（保留触感）；返回 `false` 时自动回退既有提示音。
    @discardableResult
    func announceRestPreAlert(remainingSeconds: Int) -> Bool {
        guard canDeliverRestVoice else { return false }
        let clipKey: String = {
            switch remainingSeconds {
            case ...7: return "vc_rest_pre_5"
            case 8...12: return "vc_rest_pre_10"
            case 13...17: return "vc_rest_pre_15"
            case 18...24: return "vc_rest_pre_20"
            case 25...29: return "vc_rest_pre_29"
            case 30...36: return "vc_rest_pre_30"
            case 37...55: return "vc_rest_pre_45"
            default: return "vc_rest_pre_generic"
            }
        }()
        let preview = "休息还剩 \(remainingSeconds) 秒，准备下一组啰"
        enqueue([.clip(clipKey)], previewText: preview, dedupKey: "rest_pre_\(remainingSeconds)", interrupt: true)
        return true
    }

    /// 组间休息结束提醒（由 `BojiRestAlertEngine` 精确触发）。
    /// 返回 `true` 表示语音教练已接管音频播报，跳过原始三连铃。
    @discardableResult
    func announceRestFinished() -> Bool {
        guard canDeliverRestVoice else { return false }
        enqueue(
            [.clip("vc_rest_done")],
            previewText: "休息结束啰，开始下一组吧",
            dedupKey: "rest_done",
            interrupt: true
        )
        return true
    }

    /// 心率回落至目标区间，可以提前开练。
    func announceHeartRateReady() {
        guard canDeliverRestVoice else { return }
        enqueue(
            [.clip("vc_rest_hr_ready")],
            previewText: "心率恢复得不错，可以开始下一组啰",
            dedupKey: "rest_hr_ready",
            interrupt: false
        )
    }

    // MARK: - 2. BOJI Q 自动识别 & 记组确认联动

    /// 手表 BOJI Q 识别到一组完成（含计划动作与空白模板自由识别），耳机立刻语音确认识别内容。
    func announceAutoDetectedSet(
        exerciseName: String,
        canonicalClassRaw: String? = nil,
        reps: Int? = nil,
        durationSeconds: Int? = nil
    ) {
        guard isReadyForHeadphoneVoice, announceAutoDetect else { return }

        let resolvedClass: BojiQ2CanonicalClass? = {
            if let raw = canonicalClassRaw, let parsed = BojiQ2CanonicalClass(rawValue: raw), !parsed.isNegative {
                return parsed
            }
            return BojiQ2Taxonomy.canonicalClass(forExerciseName: exerciseName)
        }()

        var segments: [QueueSegment] = []
        var previewParts: [String] = []

        if let canonical = resolvedClass, Self.clipURL(for: "vc_det_\(canonical.rawValue)") != nil {
            segments.append(.clip("vc_det_\(canonical.rawValue)"))
            previewParts.append("已识别\(canonical.defaultExerciseName)")
        } else {
            let cleanName = Self.spokenShortName(exerciseName)
            if !conciseMode, !cleanName.isEmpty {
                segments.append(.tts("已识别\(cleanName)"))
                previewParts.append("已识别\(cleanName)")
            } else {
                segments.append(.clip("vc_det_generic"))
                previewParts.append("已识别完成一组")
            }
        }

        if let sec = durationSeconds, sec > 0 {
            segments.append(.tts("\(sec)秒"))
            previewParts.append("\(sec)秒")
        } else if let reps, reps > 0 {
            let repKey = "vc_reps_\(reps)"
            if Self.clipURL(for: repKey) != nil {
                segments.append(.clip(repKey))
            } else if reps <= 60 {
                segments.append(.tts("\(reps)次"))
            }
            previewParts.append("\(reps)次")
        }

        let preview = previewParts.joined(separator: "，")
        enqueue(segments, previewText: preview, dedupKey: "det_\(exerciseName)_\(reps ?? 0)", interrupt: true)
    }

    /// 组数确认入账后（手表确认或手机点击完成本组），语音播报第几组、动作完成 / 新纪录、以及智能休息时长与原因。
    func announceSetConfirmed(
        setID: UUID? = nil,
        exerciseName: String,
        completedSetNumber: Int,
        totalSets: Int,
        restSeconds: Int,
        smartRestReason: String? = nil,
        isNewPR: Bool = false
    ) {
        guard isReadyForHeadphoneVoice, (announceAutoDetect || announceRestTimer) else { return }

        if let setID {
            let now = Date()
            recentConfirmedSetIDs = recentConfirmedSetIDs.filter { now.timeIntervalSince($0.value) < 6 }
            if recentConfirmedSetIDs[setID] != nil { return }
            recentConfirmedSetIDs[setID] = now
        }

        var segments: [QueueSegment] = []
        var previewParts: [String] = []

        if (1...10).contains(completedSetNumber) {
            segments.append(.clip("vc_set_\(completedSetNumber)"))
            previewParts.append("第\(completedSetNumber)组已记入")
        } else {
            segments.append(.clip("vc_set_generic"))
            previewParts.append("这一组已记入")
        }

        if isNewPR {
            segments.append(.clip("vc_pr_new"))
            previewParts.append("破新纪录啰")
        }

        let exerciseFinished = totalSets > 0 && completedSetNumber >= totalSets
        if exerciseFinished {
            segments.append(.clip("vc_ex_done"))
            previewParts.append("这个动作全部完成啰")
        } else if announceRestTimer, restSeconds >= 15 {
            if let durKey = Self.nearestRestDurationClip(for: restSeconds) {
                segments.append(.clip(durKey.key))
                previewParts.append(durKey.label)
            }
            if !conciseMode, let reason = smartRestReason, !reason.isEmpty {
                if reason.contains("心率") {
                    segments.append(.clip("vc_reason_hr"))
                    previewParts.append("心率偏高，多缓一下哦")
                } else if reason.contains("力竭") || reason.contains("掉速") || reason.contains("掉次") || reason.contains("疲劳") {
                    segments.append(.clip("vc_reason_fatigue"))
                    previewParts.append("动作有点掉速，好好休息哦")
                }
            }
        }

        let preview = previewParts.joined(separator: "，")
        enqueue(segments, previewText: preview, dedupKey: "confirm_\(exerciseName)_\(completedSetNumber)", interrupt: true)
    }

    // MARK: - 3. 设置页试听（唯一允许未戴耳机时试听的入口）

    func playPreviewSample() {
        enqueue(
            [.clip("vc_preview")],
            previewText: "嗨，我是你的薄肌语音教练。第3组已记入，休息还剩15秒，准备开始下一组啰。",
            dedupKey: "preview_\(UUID().uuidString)",
            interrupt: true,
            bypassHeadphoneCheck: true
        )
    }

    // MARK: - 4. 统一台湾女声选声工具（同步赋能跑步姿态提醒，保持全 App 人格一致）

    /// 优先选用系统已下载的台湾中文女声（美佳 Premium / Enhanced / 默认 zh-TW），兜底 zh-CN。
    static func preferredTaiwanFemaleVoice() -> AVSpeechSynthesisVoice? {
        let twVoices = AVSpeechSynthesisVoice.speechVoices().filter {
            $0.language.lowercased().hasPrefix("zh-tw")
        }
        if let premium = twVoices.first(where: { $0.quality == .premium && $0.gender == .female }) {
            return premium
        }
        if let enhanced = twVoices.first(where: { $0.quality == .enhanced && $0.gender == .female }) {
            return enhanced
        }
        if let female = twVoices.first(where: { $0.gender == .female }) {
            return female
        }
        if let anyTW = twVoices.first ?? AVSpeechSynthesisVoice(language: "zh-TW") {
            return anyTW
        }
        return AVSpeechSynthesisVoice(language: "zh-CN")
    }

    func stopAll() {
        playbackGeneration &+= 1
        queue.removeAll()
        currentPlayer?.stop()
        currentPlayer = nil
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        isSpeaking = false
        Self.syncFlags(speaking: false)
        restoreAudioSessionAfterVoice()
    }

    // MARK: - 队列调度与音频会话管理

    private func enqueue(
        _ segments: [QueueSegment],
        previewText: String,
        dedupKey: String,
        interrupt: Bool,
        bypassHeadphoneCheck: Bool = false
    ) {
        guard !segments.isEmpty else { return }
        if !bypassHeadphoneCheck {
            guard isReadyForHeadphoneVoice else { return }
        }
        let now = Date()
        if !bypassHeadphoneCheck, dedupKey == lastSpokenKey, now.timeIntervalSince(lastSpokenAt) < 2.0 {
            return
        }
        lastSpokenKey = dedupKey
        lastSpokenAt = now
        lastAnnouncement = previewText

        if interrupt {
            playbackGeneration &+= 1
            queue.removeAll()
            currentPlayer?.stop()
            currentPlayer = nil
            if synthesizer.isSpeaking {
                synthesizer.stopSpeaking(at: .immediate)
            }
        } else if isSpeaking && queue.count >= 4 {
            // 防止后台堆积陈旧提示
            return
        }

        queue.append(contentsOf: segments)
        if !isSpeaking || interrupt {
            activateAudioSessionForVoice()
            playNextSegment()
        }
    }

    private func playNextSegment() {
        guard !queue.isEmpty else {
            finishQueue()
            return
        }
        let next = queue.removeFirst()
        playbackGeneration &+= 1
        let token = playbackGeneration
        isSpeaking = true
        Self.syncFlags(speaking: true)

        switch next {
        case .clip(let key):
            if let url = Self.clipURL(for: key),
               let player = try? AVAudioPlayer(contentsOf: url) {
                currentPlayer = player
                playerDelegate.activeToken = token
                player.delegate = playerDelegate
                player.volume = 0.96
                player.prepareToPlay()
                if player.play() {
                    return
                }
            }
            // 极端情况下音频文件无法打开，自动跳过到下一段，绝不卡死队列
            playNextSegment()

        case .tts(let text):
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                playNextSegment()
                return
            }
            speechDelegate.activeToken = token
            let utterance = AVSpeechUtterance(string: trimmed)
            utterance.voice = Self.preferredTaiwanFemaleVoice()
            utterance.rate = 0.51
            utterance.pitchMultiplier = 1.04
            utterance.volume = 0.92
            synthesizer.speak(utterance)
        }
    }

    private func handleSegmentFinished(expectedToken: UInt64) {
        guard expectedToken == playbackGeneration else { return }
        currentPlayer = nil
        if queue.isEmpty {
            finishQueue()
        } else {
            playNextSegment()
        }
    }

    private func finishQueue() {
        currentPlayer = nil
        isSpeaking = false
        Self.syncFlags(speaking: false)
        restoreAudioSessionAfterVoice()
    }

    private func activateAudioSessionForVoice() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers, .mixWithOthers])
        try? session.setActive(true)
        audioSessionDucked = true
    }

    private func restoreAudioSessionAfterVoice() {
        guard audioSessionDucked else { return }
        audioSessionDucked = false
        let session = AVAudioSession.sharedInstance()
        // 立刻解除 duckOthers，让 Apple Music / QQ 音乐 / 网易云音乐平滑恢复正常音量
        try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        if BojiAirPodsMotionService.isBackgroundAudioKeepaliveActive {
            try? session.setActive(true)
            BojiAppModel.shared.airpods.ensureSilentKeepalivePlayingIfNeeded()
        } else {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    // MARK: - 语音包资源查找与辅助映射

    static func clipURL(for key: String) -> URL? {
        if let url = Bundle.main.url(forResource: key, withExtension: "m4a", subdirectory: "VoiceCoachTW") {
            return url
        }
        return Bundle.main.url(forResource: key, withExtension: "m4a")
    }

    private static func nearestRestDurationClip(for seconds: Int) -> (key: String, label: String)? {
        let anchors: [(sec: Int, key: String, label: String)] = [
            (30, "vc_dur_30", "休息30秒"),
            (45, "vc_dur_45", "休息45秒"),
            (60, "vc_dur_60", "休息60秒"),
            (75, "vc_dur_75", "休息75秒"),
            (90, "vc_dur_90", "休息90秒"),
            (120, "vc_dur_120", "休息2分钟"),
            (150, "vc_dur_150", "休息2分半"),
            (180, "vc_dur_180", "休息3分钟")
        ]
        guard let best = anchors.min(by: { abs($0.sec - seconds) < abs($1.sec - seconds) }) else {
            return nil
        }
        return (best.key, best.label)
    }

    private static func spokenShortName(_ raw: String) -> String {
        let cleaned = raw
            .replacingOccurrences(of: "（.*?）", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\\(.*?\\)", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(cleaned.prefix(10))
    }
}

private final class VoiceClipDelegate: NSObject, AVAudioPlayerDelegate {
    var activeToken: UInt64 = 0
    var onFinish: (@MainActor (UInt64) -> Void)?

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let token = activeToken
        let handler = onFinish
        Task { @MainActor in handler?(token) }
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        let token = activeToken
        let handler = onFinish
        Task { @MainActor in handler?(token) }
    }
}

private final class VoiceSpeechFallbackDelegate: NSObject, AVSpeechSynthesizerDelegate {
    var activeToken: UInt64 = 0
    var onFinish: (@MainActor (UInt64) -> Void)?

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let token = activeToken
        let handler = onFinish
        Task { @MainActor in handler?(token) }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let token = activeToken
        let handler = onFinish
        Task { @MainActor in handler?(token) }
    }
}

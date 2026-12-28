import Combine
import CoreMotion
import Foundation
import WatchConnectivity
import WatchKit

// MARK: - Apple Watch 硬件步态屏蔽器（CMMotionActivityManager）

/// 实时监听 Apple Watch 硬件活动识别（走路 / 跑步 / 乘车），彻底屏蔽健身房走动摆臂导致的误识别。
final class WatchHardwareActivityGuard {
    static let shared = WatchHardwareActivityGuard()

    private let manager = CMMotionActivityManager()
    private let queue: OperationQueue = {
        let q = OperationQueue()
        q.name = "com.bojiclub.watch.activity"
        q.maxConcurrentOperationCount = 1
        q.qualityOfService = .utility
        return q
    }()
    private let lock = NSLock()
    private var running = false
    private var walkingDetected = false
    private var lastWalkingDate = Date.distantPast

    private init() {}

    var isWalkingBlocked: Bool {
        lock.lock()
        let active = walkingDetected || Date().timeIntervalSince(lastWalkingDate) <= 2.8
        lock.unlock()
        return active
    }

    func startIfNeeded() {
        guard CMMotionActivityManager.isActivityAvailable() else { return }
        lock.lock()
        if running {
            lock.unlock()
            return
        }
        running = true
        lock.unlock()
        manager.startActivityUpdates(to: queue) { [weak self] activity in
            guard let self, let activity else { return }
            let isWalk = (activity.walking || activity.running || activity.automotive)
                && activity.confidence != .low
            self.lock.lock()
            self.walkingDetected = isWalk
            if isWalk { self.lastWalkingDate = Date() }
            self.lock.unlock()
        }
    }

    func stop() {
        lock.lock()
        guard running else {
            lock.unlock()
            return
        }
        running = false
        walkingDetected = false
        lock.unlock()
        manager.stopActivityUpdates()
    }
}

// MARK: - Watch Pro Collector（BOJI Q2.0 开发者/种子采集器 + 无损 50Hz 文件传输管线）

@MainActor
final class WatchQ2ProCollector: ObservableObject {
    static let shared = WatchQ2ProCollector()

    enum Mode: String, Equatable {
        case idle
        case continuousIdle = "continuous_idle"
        case continuousSet = "continuous_set"
        case negativeBurst = "negative_burst"
    }

    @Published private(set) var mode: Mode = .idle
    @Published private(set) var activeClass: BojiQ2CanonicalClass = .chestFlatPress
    @Published private(set) var activeExerciseName: String = BojiQ2CanonicalClass.chestFlatPress.defaultExerciseName
    @Published private(set) var activeEquipment: String = ""
    @Published private(set) var activeWeightKg: Double = 0
    @Published private(set) var countdownSeconds: Int = 0
    @Published private(set) var elapsedSeconds: Int = 0
    @Published private(set) var capturedSetsCount: Int = 0
    @Published private(set) var capturedNegClipsCount: Int = 0
    @Published private(set) var statusBanner: String? = nil

    var isActive: Bool { mode != .idle }

    private let motionManager = CMMotionManager()
    private let motionQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "com.bojiclub.watch.q2collector"
        q.maxConcurrentOperationCount = 1
        q.qualityOfService = .userInteractive
        return q
    }()
    private let bufferLock = NSLock()
    private var _rawMode: Mode = .idle
    private var activeSetBuffer: [BojiSenseMotionSample] = []
    private var intersetBuffer: [BojiSenseMotionSample] = []
    private var negativeBurstBuffer: [BojiSenseMotionSample] = []
    private var intersetSawWalking = false
    private var sessionUUID = UUID().uuidString
    private var modeStartedAt = Date()
    private var tickerTask: Task<Void, Never>?
    private var countdownTask: Task<Void, Never>?
    private var burstTargetSeconds: Int = 180

    private init() {}

    static var currentWristSide: String {
        WKInterfaceDevice.current().wristLocation == .right ? "right" : "left"
    }

    static var currentCrownSide: String {
        WKInterfaceDevice.current().crownOrientation == .left ? "left" : "right"
    }

    static var currentWatchModel: String {
        var sysinfo = utsname()
        uname(&sysinfo)
        let mirror = Mirror(reflecting: sysinfo.machine)
        let id = mirror.children.reduce("") { acc, el in
            guard let v = el.value as? Int8, v != 0 else { return acc }
            return acc + String(UnicodeScalar(UInt8(v)))
        }
        return id.isEmpty ? WKInterfaceDevice.current().model : id
    }

    static var currentAppBuild: Int {
        Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 219
    }

    static func makeCanonicalSample(from motion: CMDeviceMotion, isRightWrist: Bool, crownOnLeft: Bool) -> BojiSenseMotionSample {
        let norm = BojiQ2AnatomicalNormalizer.normalize(
            ux: motion.userAcceleration.x,
            uy: motion.userAcceleration.y,
            uz: motion.userAcceleration.z,
            gx: motion.rotationRate.x,
            gy: motion.rotationRate.y,
            gz: motion.rotationRate.z,
            gravX: motion.gravity.x,
            gravY: motion.gravity.y,
            gravZ: motion.gravity.z,
            isRightWrist: isRightWrist,
            crownOnLeft: crownOnLeft
        )
        let q = motion.attitude.quaternion
        let w = BojiQ1MotionTransform.rotateToWorld(
            ux: motion.userAcceleration.x,
            uy: motion.userAcceleration.y,
            uz: motion.userAcceleration.z,
            qx: q.x, qy: q.y, qz: q.z, qw: q.w
        )
        return BojiSenseMotionSample(
            t: motion.timestamp,
            ax: norm.u.0 + norm.g.0,
            ay: norm.u.1 + norm.g.1,
            az: norm.u.2 + norm.g.2,
            gx: norm.r.0,
            gy: norm.r.1,
            gz: norm.r.2,
            ux: norm.u.0,
            uy: norm.u.1,
            uz: norm.u.2,
            gvx: norm.g.0,
            gvy: norm.g.1,
            gvz: norm.g.2,
            wx: w.wx,
            wy: w.wy,
            wz: w.wz
        )
    }

    // MARK: - 远控指令入口（来自 iPhone BOJI Q2.0 采集工作室）

    func handleControlMessage(_ cmd: BojiQ2CollectorControlMessage) {
        switch cmd.action {
        case .startContinuous:
            startContinuousMode()
        case .markSetStart:
            let cls = cmd.canonicalClass.flatMap(BojiQ2CanonicalClass.init(rawValue:)) ?? activeClass
            let name = (cmd.exerciseName?.isEmpty == false ? cmd.exerciseName : nil) ?? cls.defaultExerciseName
            markSetStart(canonicalClass: cls, exerciseName: name, equipment: cmd.equipment ?? "", weightKg: cmd.weightKg ?? 0)
        case .markSetEnd:
            markSetEnd(trueReps: max(1, cmd.trueReps ?? 10), weightKg: cmd.weightKg ?? activeWeightKg)
        case .startNegativeBurst:
            let neg = cmd.canonicalClass.flatMap(BojiQ2CanonicalClass.init(rawValue:)) ?? .negWalking
            startNegativeBurst(negClass: neg.isNegative ? neg : .negWalking, durationSec: cmd.burstDurationSec ?? 180)
        case .stopCollector:
            stopCollector()
        case .pingStatus:
            broadcastStatus()
        }
    }

    private func setMode(_ next: Mode) {
        bufferLock.lock()
        _rawMode = next
        bufferLock.unlock()
        mode = next
    }

    // MARK: - 模式 A：整场连续采录（组间自动切负样本）

    func startContinuousMode() {
        countdownTask?.cancel()
        sessionUUID = UUID().uuidString
        capturedSetsCount = 0
        capturedNegClipsCount = 0
        clearBuffers()
        setMode(.continuousIdle)
        modeStartedAt = Date()
        elapsedSeconds = 0
        statusBanner = "连续采录已开启：组间自动切负样本"
        WatchHardwareActivityGuard.shared.startIfNeeded()
        startCollectorIMU()
        startTicker()
        WKInterfaceDevice.current().play(.start)
        broadcastStatus()
    }

    func markSetStart(
        canonicalClass: BojiQ2CanonicalClass,
        exerciseName: String,
        equipment: String = "",
        weightKg: Double = 0
    ) {
        if mode == .idle {
            startContinuousMode()
        }
        // 先把刚刚组间休息阶段自动录下的真实健身房活动切成干净的 5 秒负样本片段！
        flushIntersetNegatives()

        activeClass = canonicalClass
        activeExerciseName = exerciseName.isEmpty ? canonicalClass.defaultExerciseName : exerciseName
        activeEquipment = equipment
        activeWeightKg = weightKg

        countdownTask?.cancel()
        countdownSeconds = 2
        statusBanner = "准备：\(activeExerciseName)"
        WKInterfaceDevice.current().play(.click)
        countdownTask = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self.countdownSeconds = 1
            WKInterfaceDevice.current().play(.click)
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self.countdownSeconds = 0
            self.bufferLock.lock()
            self.activeSetBuffer.removeAll(keepingCapacity: true)
            self._rawMode = .continuousSet
            self.bufferLock.unlock()
            self.mode = .continuousSet
            self.modeStartedAt = Date()
            self.elapsedSeconds = 0
            self.statusBanner = "正在采组：\(self.activeExerciseName)"
            WKInterfaceDevice.current().play(.start)
            self.broadcastStatus()
        }
    }

    func markSetEnd(trueReps: Int, weightKg: Double) {
        countdownTask?.cancel()
        countdownSeconds = 0
        guard mode == .continuousSet else { return }

        bufferLock.lock()
        let samples = activeSetBuffer
        activeSetBuffer.removeAll(keepingCapacity: true)
        intersetBuffer.removeAll(keepingCapacity: true)
        intersetSawWalking = false
        _rawMode = .continuousIdle
        bufferLock.unlock()

        mode = .continuousIdle
        modeStartedAt = Date()
        elapsedSeconds = 0

        if samples.count >= 100 {
            let dur = max(1.0, (samples.last?.t ?? 0) - (samples.first?.t ?? 0))
            let record = buildCaptureRecord(
                samples: samples,
                collectorSource: .seedCollector,
                canonicalClass: activeClass.rawValue,
                libraryID: nil,
                exerciseName: activeExerciseName,
                equipment: activeEquipment.isEmpty ? nil : activeEquipment,
                weightKg: weightKg > 0 ? weightKg : nil,
                trueReps: max(1, trueReps),
                predictedClass: nil,
                predictedReps: nil,
                repConfidence: nil,
                durationSec: dur
            )
            enqueueCaptureRecord(record)
            capturedSetsCount += 1
            statusBanner = "已存 \(activeExerciseName) \(trueReps) 次（第 \(capturedSetsCount) 组）"
            WKInterfaceDevice.current().play(.success)
        } else {
            statusBanner = "时长不足 2 秒，未保存"
            WKInterfaceDevice.current().play(.failure)
        }
        broadcastStatus()
    }

    // MARK: - 模式 B：专项负样本连录（每 5 秒自动切片上传）

    func startNegativeBurst(negClass: BojiQ2CanonicalClass, durationSec: Int = 180) {
        countdownTask?.cancel()
        countdownSeconds = 0
        clearBuffers()
        activeClass = negClass.isNegative ? negClass : .negWalking
        activeExerciseName = activeClass.displayName
        burstTargetSeconds = max(15, min(900, durationSec))
        setMode(.negativeBurst)
        modeStartedAt = Date()
        elapsedSeconds = 0
        statusBanner = "负样本连录：\(activeClass.displayName)"
        WatchHardwareActivityGuard.shared.startIfNeeded()
        startCollectorIMU()
        startTicker()
        WKInterfaceDevice.current().play(.start)
        broadcastStatus()
    }

    func stopCollector() {
        countdownTask?.cancel()
        countdownTask = nil
        countdownSeconds = 0
        tickerTask?.cancel()
        tickerTask = nil
        if mode == .continuousIdle {
            flushIntersetNegatives()
        } else if mode == .negativeBurst {
            flushNegativeBurstSlice(minFrames: 150)
        }
        motionManager.stopDeviceMotionUpdates()
        WatchHardwareActivityGuard.shared.stop()
        clearBuffers()
        setMode(.idle)
        elapsedSeconds = 0
        statusBanner = nil
        WKInterfaceDevice.current().play(.stop)
        broadcastStatus()
    }

    // MARK: - 通用无损 50Hz 样本入队与 WCSession 文件回传

    func buildCaptureRecord(
        samples: [BojiSenseMotionSample],
        collectorSource: BojiQ2CaptureRecord.CollectorSource,
        canonicalClass: String,
        libraryID: String?,
        exerciseName: String,
        equipment: String?,
        weightKg: Double?,
        trueReps: Int,
        predictedClass: String?,
        predictedReps: Int?,
        repConfidence: Double?,
        durationSec: Double,
        avgHR: Int? = nil,
        peakHR: Int? = nil
    ) -> BojiQ2CaptureRecord {
        let compressed = BojiQ2LosslessCodec.encode(samples)
        return BojiQ2CaptureRecord(
            collectorSource: collectorSource,
            wristSide: Self.currentWristSide,
            crownSide: Self.currentCrownSide,
            watchModel: Self.currentWatchModel,
            watchOSVersion: WKInterfaceDevice.current().systemVersion,
            appBuild: Self.currentAppBuild,
            canonicalClass: canonicalClass,
            libraryID: libraryID,
            exerciseName: exerciseName,
            equipment: equipment,
            weightKg: weightKg,
            trueReps: trueReps,
            predictedClass: predictedClass,
            predictedReps: predictedReps,
            repConfidence: repConfidence,
            sessionUUID: sessionUUID,
            avgHR: avgHR,
            peakHR: peakHR,
            durationSec: durationSec,
            sampleRateHz: 50.0,
            sampleCount: samples.count,
            imuBinaryBase64: compressed.base64EncodedString()
        )
    }

    /// 将无损 50Hz 样本落盘为临时文件并通过 `WCSession.transferFile` 可靠传输到 iPhone。
    func enqueueCaptureRecord(_ record: BojiQ2CaptureRecord) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        guard let data = try? JSONEncoder().encode(record) else { return }
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let folder = dir.appendingPathComponent("boji_q2_outbox", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fileURL = folder.appendingPathComponent("q2_\(record.id.uuidString).json")
        do {
            try data.write(to: fileURL, options: [.atomic])
            WCSession.default.transferFile(fileURL, metadata: [
                "boji_q2_capture_file": true,
                "recordID": record.id.uuidString
            ])
        } catch {
            // 磁盘异常时静默跳过，不干扰训练主流程
        }
    }

    func broadcastStatus() {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        let msg = BojiQ2CollectorStatusMessage(
            isActive: isActive,
            mode: mode.rawValue,
            activeClass: activeClass.rawValue,
            activeExerciseName: activeExerciseName,
            elapsedSec: elapsedSeconds,
            capturedSetsCount: capturedSetsCount,
            capturedNegClipsCount: capturedNegClipsCount,
            installedModelVersion: BojiQ2CoreModelRunner.shared.installedModelVersion
        )
        guard let data = try? JSONEncoder().encode(msg) else { return }
        let payload: [String: Any] = [BojiQ2CollectorStatusMessage.messageKey: data]
        if WCSession.default.isReachable {
            WCSession.default.sendMessage(payload, replyHandler: nil, errorHandler: nil)
        } else {
            WCSession.default.transferUserInfo(payload)
        }
    }

    // MARK: - 内部采样与自动切片

    private func startCollectorIMU() {
        guard motionManager.isDeviceMotionAvailable else { return }
        let isRightWrist = WKInterfaceDevice.current().wristLocation == .right
        let crownOnLeft = WKInterfaceDevice.current().crownOrientation == .left
        motionManager.deviceMotionUpdateInterval = 1.0 / 50.0
        motionManager.startDeviceMotionUpdates(to: motionQueue) { [weak self] motion, _ in
            guard let self, let motion else { return }
            let sample = Self.makeCanonicalSample(from: motion, isRightWrist: isRightWrist, crownOnLeft: crownOnLeft)
            let walkingNow = WatchHardwareActivityGuard.shared.isWalkingBlocked
            var shouldFlushBurst = false
            self.bufferLock.lock()
            let currentMode = self._rawMode
            switch currentMode {
            case .continuousSet:
                self.activeSetBuffer.append(sample)
                if self.activeSetBuffer.count > 4500 {
                    self.activeSetBuffer.removeFirst(self.activeSetBuffer.count - 4500)
                }
            case .continuousIdle:
                self.intersetBuffer.append(sample)
                if walkingNow { self.intersetSawWalking = true }
                // 最长保留最近 3 分钟组间缓冲，防长休息爆内存
                if self.intersetBuffer.count > 9000 {
                    self.intersetBuffer.removeFirst(self.intersetBuffer.count - 9000)
                }
            case .negativeBurst:
                self.negativeBurstBuffer.append(sample)
                if self.negativeBurstBuffer.count >= 250 { // 每 5 秒切一段
                    shouldFlushBurst = true
                }
            case .idle:
                break
            }
            self.bufferLock.unlock()
            if shouldFlushBurst {
                Task { @MainActor [weak self] in
                    self?.flushNegativeBurstSlice(minFrames: 200)
                }
            }
        }
    }

    private func flushIntersetNegatives() {
        bufferLock.lock()
        let raw = intersetBuffer
        let sawWalking = intersetSawWalking
        intersetBuffer.removeAll(keepingCapacity: true)
        intersetSawWalking = false
        bufferLock.unlock()

        // 掐头去尾各 1.5 秒（75 帧）避开刚放下/刚拿起器械边界，中间按 5 秒（250 帧）均匀切片
        let trim = 75
        guard raw.count > trim * 2 + 200 else { return }
        let clean = Array(raw[trim..<(raw.count - trim)])
        let clipLen = 250
        var idx = 0
        var saved = 0
        while idx + clipLen <= clean.count && saved < 10 {
            let slice = Array(clean[idx..<(idx + clipLen)])
            let walkingClip = sawWalking && BojiQ2AntiFalsePositiveGate.isLikelyWalkingMotion(samples: slice, sampleRateHz: 50.0)
            let cls: BojiQ2CanonicalClass = walkingClip ? .negWalking : .negRandomFidget
            let dur = max(1.0, (slice.last?.t ?? 0) - (slice.first?.t ?? 0))
            let record = buildCaptureRecord(
                samples: slice,
                collectorSource: .seedIntersetAuto,
                canonicalClass: cls.rawValue,
                libraryID: nil,
                exerciseName: "组间自动负样本",
                equipment: nil,
                weightKg: nil,
                trueReps: 0,
                predictedClass: nil,
                predictedReps: nil,
                repConfidence: nil,
                durationSec: dur
            )
            enqueueCaptureRecord(record)
            capturedNegClipsCount += 1
            saved += 1
            idx += clipLen
        }
    }

    private func flushNegativeBurstSlice(minFrames: Int) {
        bufferLock.lock()
        guard negativeBurstBuffer.count >= minFrames else {
            bufferLock.unlock()
            return
        }
        let slice = negativeBurstBuffer
        negativeBurstBuffer.removeAll(keepingCapacity: true)
        bufferLock.unlock()

        let dur = max(1.0, (slice.last?.t ?? 0) - (slice.first?.t ?? 0))
        let record = buildCaptureRecord(
            samples: slice,
            collectorSource: .seedNegativeBurst,
            canonicalClass: activeClass.rawValue,
            libraryID: nil,
            exerciseName: activeClass.displayName,
            equipment: nil,
            weightKg: nil,
            trueReps: 0,
            predictedClass: nil,
            predictedReps: nil,
            repConfidence: nil,
            durationSec: dur
        )
        enqueueCaptureRecord(record)
        capturedNegClipsCount += 1
        broadcastStatus()
    }

    private func startTicker() {
        tickerTask?.cancel()
        tickerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled, self.isActive else { break }
                self.elapsedSeconds = max(0, Int(Date().timeIntervalSince(self.modeStartedAt)))
                if self.mode == .negativeBurst && self.elapsedSeconds >= self.burstTargetSeconds {
                    self.stopCollector()
                    break
                }
            }
        }
    }

    private func clearBuffers() {
        bufferLock.lock()
        activeSetBuffer.removeAll()
        intersetBuffer.removeAll()
        negativeBurstBuffer.removeAll()
        intersetSawWalking = false
        bufferLock.unlock()
    }
}

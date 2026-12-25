import SwiftUI
import AVFoundation
import UIKit

enum MealCameraFlashMode: String, CaseIterable, Equatable {
    case off, auto, on

    var next: MealCameraFlashMode {
        switch self {
        case .off: return .auto
        case .auto: return .on
        case .on: return .off
        }
    }

    var symbolName: String {
        switch self {
        case .off: return "bolt.slash.fill"
        case .auto: return "bolt.badge.a.fill"
        case .on: return "bolt.fill"
        }
    }

    var label: String {
        switch self {
        case .off: return "闪光灯关"
        case .auto: return "自动闪光"
        case .on: return "闪光灯开"
        }
    }

    var avFlashMode: AVCaptureDevice.FlashMode {
        switch self {
        case .off: return .off
        case .auto: return .auto
        case .on: return .on
        }
    }
}

enum MealCameraStatus: Equatable {
    case preparing, ready, denied, unavailable, interrupted, failed
    var message: String {
        switch self {
        case .preparing: return "正在打开相机…"
        case .ready: return "让餐食完整入镜"
        case .denied: return "相机权限未开启。可以选择照片或手动记录。"
        case .unavailable: return "当前设备没有可用相机。可以选择照片或手动记录。"
        case .interrupted: return "相机暂时被占用，请稍后重试或选择照片。"
        case .failed: return "相机暂未准备好，可以重试或选择照片。"
        }
    }
}

struct MealCameraPreview: UIViewRepresentable {
    let active: Bool
    let captureID: Int
    var flashMode: MealCameraFlashMode = .off
    let receive: (UIImage) -> Void
    let status: (MealCameraStatus) -> Void
    let captureFinished: (String?) -> Void

    func makeCoordinator() -> MealCaptureDriver {
        let driver = MealCaptureDriver()
        driver.lastCaptureID = captureID
        return driver
    }

    func makeUIView(context: Context) -> MealPreviewSurface {
        let view = MealPreviewSurface()
        view.preview.videoGravity = .resizeAspectFill
        view.preview.session = context.coordinator.session
        view.observeSessionStart(context.coordinator.session)
        let driver = context.coordinator
        view.onCaptureAngleChange = { [weak driver] angle in driver?.setCaptureRotationAngle(angle) }
        // BUILD184 #3：相机配置完成后为镜头绑定旋转协调器，并兜底摆正一次。
        driver.deviceReady = { [weak view] device in view?.bind(device: device) }
        return view
    }

    func updateUIView(_ view: MealPreviewSurface, context: Context) {
        view.applyRotation()
        let driver = context.coordinator
        driver.receive = receive
        driver.status = status
        driver.captureFinished = captureFinished
        driver.setFlashMode(flashMode)
        driver.setActive(active)
        if captureID != driver.lastCaptureID {
            driver.lastCaptureID = captureID
            if active { driver.capture() }
        }
    }

    static func dismantleUIView(_ view: MealPreviewSurface, coordinator: MealCaptureDriver) {
        // 不在主线程同步将 view.preview.session 置 nil，避免与 club.meal-camera 串行队列中的 startRunning/stopRunning 发生互斥锁死锁
        coordinator.close()
    }
}

/// 取景画面图层。「记一餐」相机、「我的画面」相机、海报相机共用。
///
/// BUILD184 #3：原来把画面方向写死成 90°，而且只在「视图布局时 / 换镜头后」设置。
/// 但预览连接是在后台线程里、相机配置好之后才创建的，可能晚于这几个时机；
/// 分享相机全屏、打开后尺寸不再变化，不会再触发布局，于是画面一直停在传感器本身的方向（横的）。
/// 「记一餐」在半屏弹窗里，弹窗展开时会重新布局，碰巧被摆正了。
///
/// 现在改用 iOS 17 的 `AVCaptureDevice.RotationCoordinator`：按手机实际朝向给出预览 / 拍照各自该用的角度，
/// 朝向变化时 KVO 通知；另外在「相机配置完成（绑定镜头）」和 `didStartRunningNotification` 时各兜底摆正一次。
final class MealPreviewSurface: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }

    /// 拍照该用的角度（随手机实际朝向变化）。驱动拿到后在拍照时写到照片输出的连接上。
    var onCaptureAngleChange: ((CGFloat) -> Void)?

    private var storedCoordinator: AnyObject?
    @available(iOS 17.0, *)
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator? {
        get { storedCoordinator as? AVCaptureDevice.RotationCoordinator }
        set { storedCoordinator = newValue }
    }
    private var previewAngleObservation: NSKeyValueObservation?
    private var captureAngleObservation: NSKeyValueObservation?
    private var sessionStartObserver: NSObjectProtocol?
    private weak var observedSession: AVCaptureSession?

    deinit {
        if let sessionStartObserver { NotificationCenter.default.removeObserver(sessionStartObserver) }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        applyRotation()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        applyRotation()
    }

    /// 相机会话开始运行时再摆正一次（预览连接此时一定已经建好）。
    func observeSessionStart(_ session: AVCaptureSession) {
        guard observedSession !== session else { return }
        if let sessionStartObserver { NotificationCenter.default.removeObserver(sessionStartObserver) }
        observedSession = session
        sessionStartObserver = NotificationCenter.default.addObserver(
            forName: AVCaptureSession.didStartRunningNotification, object: session, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyRotation() }
        }
    }

    /// 相机配置完成 / 换镜头后调用：为当前镜头建一个旋转协调器。
    func bind(device: AVCaptureDevice) {
        guard #available(iOS 17.0, *) else { applyRotation(); return }
        if let current = rotationCoordinator?.device, current == device {
            applyRotation()
            return
        }
        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: preview)
        rotationCoordinator = coordinator
        previewAngleObservation = coordinator.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.applyRotation() }
        }
        captureAngleObservation = coordinator.observe(\.videoRotationAngleForHorizonLevelCapture, options: [.initial, .new]) { [weak self] observed, _ in
            let angle = observed.videoRotationAngleForHorizonLevelCapture
            Task { @MainActor [weak self] in self?.onCaptureAngleChange?(angle) }
        }
        applyRotation()
    }

    /// 摆正取景画面。还没有协调器时（镜头没绑定上）先按竖屏 90° 处理。
    func applyRotation() {
        guard let connection = preview.connection else { return }
        guard #available(iOS 17.0, *) else {
            let angle: CGFloat
            switch window?.windowScene?.interfaceOrientation {
            case .landscapeLeft: angle = 180
            case .landscapeRight: angle = 0
            case .portraitUpsideDown: angle = 270
            default: angle = 90
            }
            bojiApplyCameraAngle(angle, to: connection)
            onCaptureAngleChange?(angle)
            return
        }
        let angle = rotationCoordinator?.videoRotationAngleForHorizonLevelPreview ?? 90
        if connection.isVideoRotationAngleSupported(angle), connection.videoRotationAngle != angle {
            connection.videoRotationAngle = angle
        }
    }

    /// 兼容旧调用名。
    func applyPortraitRotation() { applyRotation() }
}

final class MealCaptureDriver: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "club.meal-camera", qos: .userInitiated)
    private var configured = false
    private var permissionRequested = false
    private var requestedActive = false
    private var closed = false
    private var capturing = false
    private var preferredFlashMode: MealCameraFlashMode = .off
    private var observers: [NSObjectProtocol] = []
    /// BUILD184 #3：拍照角度来自旋转协调器（只在相机队列里读写），不再写死 90°。
    private var captureRotationAngle: CGFloat = 90

    func setFlashMode(_ mode: MealCameraFlashMode) {
        queue.async { [weak self] in
            self?.preferredFlashMode = mode
        }
    }

    func setCaptureRotationAngle(_ angle: CGFloat) {
        queue.async { [weak self] in self?.captureRotationAngle = angle }
    }
    /// 相机配置完成（镜头确定）后在主线程回调。
    @MainActor var deviceReady: ((AVCaptureDevice) -> Void)?
    @MainActor var lastCaptureID = 0
    @MainActor var receive: ((UIImage) -> Void)?
    @MainActor var status: ((MealCameraStatus) -> Void)?
    @MainActor var captureFinished: ((String?) -> Void)?

    override init() {
        super.init()
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: nil) { [weak self] _ in self?.publish(.interrupted) })
        observers.append(center.addObserver(forName: AVCaptureSession.interruptionEndedNotification, object: session, queue: nil) { [weak self] _ in self?.resume() })
        observers.append(center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil) { [weak self] _ in self?.publish(.failed) })
    }

    deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func setActive(_ active: Bool) {
        queue.async { [weak self] in
            guard let self, !self.closed else { return }
            self.requestedActive = active
            guard active else {
                if self.session.isRunning { self.session.stopRunning() }
                return
            }
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized:
                self.start()
            case .notDetermined:
                guard !self.permissionRequested else { return }
                self.permissionRequested = true
                AVCaptureDevice.requestAccess(for: .video) { [weak self] allowed in
                    guard let self else { return }
                    self.queue.async {
                        guard !self.closed else { return }
                        if allowed, self.requestedActive { self.start() }
                        else if !allowed { self.publish(.denied) }
                    }
                }
            default:
                self.publish(.denied)
            }
        }
    }

    private func start() {
        guard requestedActive, !closed else { return }
        if !configured {
            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
                ?? AVCaptureDevice.default(for: .video) else {
                publish(.unavailable)
                return
            }
            do {
                let input = try AVCaptureDeviceInput(device: device)
                session.beginConfiguration()
                session.sessionPreset = .photo
                guard session.canAddInput(input), session.canAddOutput(output) else {
                    session.commitConfiguration()
                    publish(.unavailable)
                    return
                }
                session.addInput(input)
                session.addOutput(output)
                session.commitConfiguration()
                configured = true
                DispatchQueue.main.async { [weak self] in self?.deviceReady?(device) }
            } catch {
                publish(.failed)
                return
            }
        }
        if !session.isRunning {
            session.startRunning()
        }
        publish(session.isRunning && !session.isInterrupted ? .ready : .interrupted)
    }

    private func resume() {
        queue.async { [weak self] in self?.start() }
    }

    func capture() {
        queue.async { [weak self] in
            guard let self, !self.closed, self.requestedActive, self.session.isRunning, !self.session.isInterrupted, !self.capturing else {
                self?.finish("相机尚未准备好，请稍后重试。")
                return
            }
            self.capturing = true
            let settings = AVCapturePhotoSettings()
            let desired = self.preferredFlashMode.avFlashMode
            if self.output.supportedFlashModes.contains(desired) {
                settings.flashMode = desired
            } else {
                settings.flashMode = .off
            }
            let angle = self.captureRotationAngle
            if let connection = self.output.connection(with: .video) {
                bojiApplyCameraAngle(angle, to: connection)
            }
            self.output.capturePhoto(with: settings, delegate: self)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let data = error == nil ? photo.fileDataRepresentation() : nil
        queue.async { [weak self] in
            guard let self, !self.closed else { return }
            self.capturing = false
            guard self.requestedActive else { self.finish(nil); return }
            guard let data else { self.finish("拍照失败，请重试。"); return }
            Task { @MainActor [weak self] in
                let image = await ClubImage.preview(data, pixels: 1400)
                guard let self, self.receive != nil else { return }
                if let image {
                    self.receive?(image)
                    self.captureFinished?(nil)
                } else {
                    self.captureFinished?("无法处理这张照片，请重试。")
                }
            }
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        guard error != nil else { return }
        queue.async { [weak self] in
            guard let self, !self.closed, self.capturing else { return }
            self.capturing = false
            self.finish("拍照中断，请重试或选择照片。")
        }
    }

    private func publish(_ value: MealCameraStatus) {
        DispatchQueue.main.async { [weak self] in self?.status?(value) }
    }

    private func finish(_ message: String?) {
        DispatchQueue.main.async { [weak self] in self?.captureFinished?(message) }
    }

    @MainActor func close() {
        receive = nil
        status = nil
        captureFinished = nil
        deviceReady = nil
        queue.async { [weak self] in
            guard let self else { return }
            self.closed = true
            self.requestedActive = false
            if self.session.isRunning {
                self.session.stopRunning()
            }
        }
    }
}

func bojiApplyCameraAngle(_ angle: CGFloat, to connection: AVCaptureConnection) {
    if #available(iOS 17.0, *) {
        if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
    } else if connection.isVideoOrientationSupported {
        switch angle {
        case 0: connection.videoOrientation = .landscapeRight
        case 180: connection.videoOrientation = .landscapeLeft
        case 270: connection.videoOrientation = .portraitUpsideDown
        default: connection.videoOrientation = .portrait
        }
    }
}

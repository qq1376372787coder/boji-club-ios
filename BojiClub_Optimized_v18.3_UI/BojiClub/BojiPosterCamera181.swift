import SwiftUI
import AVFoundation
import UIKit
import PhotosUI

// MARK: - BUILD181 #4：分享海报「拍一张」
//
// 原来海报里放照片只能从相册选。刚在健身房练完的人，最想要的是「现在拍一张」。
// 这里是一台专门给海报用的取景器：
// · 取景框就是海报里照片位的比例（贴纸 / 封面 4:5、拍立得 / 专辑 1:1），拍到的就是导出后的构图；
// · 「透明贴纸」把本场训练数字实时叠在取景画面上（像 Strava 的叠加相机），所见即所得；
// · 前后摄像头可切换：照镜子用后置，自拍用前置（前置按你看到的样子镜像保存）；
// · 3 秒 / 10 秒倒计时，方便把手机架在器械上拍全身；后置可开闪光灯；
// · 拍完先预览，「重拍」或「用这张」；也可以直接从相册选。
//
// 相机驱动和「记一餐」相机（MealCamera.swift）分开写，互不影响；线程模型、权限、中断处理沿用同一套已验证的写法。

enum BojiPosterCameraTimer: Int, CaseIterable {
    case off = 0, three = 3, ten = 10

    var next: BojiPosterCameraTimer {
        switch self {
        case .off: return .three
        case .three: return .ten
        case .ten: return .off
        }
    }

    var badge: String { self == .off ? "" : "\(rawValue)s" }
    var label: String { self == .off ? "倒计时关" : "\(rawValue) 秒倒计时" }
}

final class BojiPosterCaptureDriver: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "club.poster-camera", qos: .userInitiated)
    private var input: AVCaptureDeviceInput?
    private var configured = false
    private var permissionRequested = false
    private var requestedActive = false
    private var closed = false
    private var capturing = false
    private var position: AVCaptureDevice.Position
    private var preferredFlashMode: MealCameraFlashMode = .off
    private var observers: [NSObjectProtocol] = []

    @MainActor var lastCaptureID = 0
    @MainActor var lastSwitchID = 0
    @MainActor var receive: ((UIImage) -> Void)?
    @MainActor var status: ((MealCameraStatus) -> Void)?
    @MainActor var captureFinished: ((String?) -> Void)?
    /// (是否前置, 当前镜头有没有闪光灯)
    @MainActor var deviceChanged: ((Bool, Bool) -> Void)?
    /// BUILD184 #3：相机配置完成 / 换镜头后，把当前镜头交给取景图层绑定旋转协调器。
    @MainActor var deviceReady: ((AVCaptureDevice) -> Void)?
    /// BUILD184 #3：拍照角度来自旋转协调器（只在相机队列里读写），不再写死 90°。
    private var captureRotationAngle: CGFloat = 90

    func setCaptureRotationAngle(_ angle: CGFloat) {
        queue.async { [weak self] in self?.captureRotationAngle = angle }
    }

    init(front: Bool) {
        position = front ? .front : .back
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

    func setFlashMode(_ mode: MealCameraFlashMode) {
        queue.async { [weak self] in self?.preferredFlashMode = mode }
    }

    func setActive(_ active: Bool) {
        queue.async { [weak self] in
            guard let self, !self.closed else { return }
            guard self.requestedActive != active || (active && !self.session.isRunning) else { return }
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

    private static func device(for position: AVCaptureDevice.Position) -> AVCaptureDevice? {
        AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position)
    }

    private func start() {
        guard requestedActive, !closed else { return }
        if !configured {
            guard let device = Self.device(for: position) ?? Self.device(for: position == .back ? .front : .back) ?? AVCaptureDevice.default(for: .video) else {
                publish(.unavailable)
                return
            }
            do {
                let newInput = try AVCaptureDeviceInput(device: device)
                session.beginConfiguration()
                session.sessionPreset = .photo
                guard session.canAddInput(newInput), session.canAddOutput(output) else {
                    session.commitConfiguration()
                    publish(.unavailable)
                    return
                }
                session.addInput(newInput)
                session.addOutput(output)
                session.commitConfiguration()
                input = newInput
                position = device.position == .front ? .front : .back
                configured = true
                publishDevice()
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

    /// 前后摄像头互换。拍照进行中不切，换不过去时保持原镜头。
    func switchCamera() {
        queue.async { [weak self] in
            guard let self, self.configured, !self.closed, !self.capturing else { return }
            let target: AVCaptureDevice.Position = self.position == .back ? .front : .back
            guard let device = Self.device(for: target), let newInput = try? AVCaptureDeviceInput(device: device) else { return }
            self.session.beginConfiguration()
            if let old = self.input { self.session.removeInput(old) }
            if self.session.canAddInput(newInput) {
                self.session.addInput(newInput)
                self.input = newInput
                self.position = target
            } else if let old = self.input, self.session.canAddInput(old) {
                self.session.addInput(old)
            }
            self.session.commitConfiguration()
            self.publishDevice()
        }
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
            if self.position == .back, self.input?.device.hasFlash == true, self.output.supportedFlashModes.contains(desired) {
                settings.flashMode = desired
            } else {
                settings.flashMode = .off
            }
            if let connection = self.output.connection(with: .video) {
                let angle = self.captureRotationAngle
                bojiApplyCameraAngle(angle, to: connection)
                // 前置按取景里看到的样子（镜像）保存，自拍不会「左右反了」。
                if connection.isVideoMirroringSupported {
                    connection.automaticallyAdjustsVideoMirroring = false
                    connection.isVideoMirrored = self.position == .front
                }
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
                // 海报 1080×1350，长边 2400 足够清晰，又不会让导出变慢。
                let image = await ClubImage.preview(data, pixels: 2400)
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
            self.finish("拍照中断，请重试或从相册选。")
        }
    }

    private func publish(_ value: MealCameraStatus) {
        DispatchQueue.main.async { [weak self] in self?.status?(value) }
    }

    private func publishDevice() {
        let front = position == .front
        let flash = input?.device.hasFlash ?? false
        let device = input?.device
        DispatchQueue.main.async { [weak self] in
            self?.deviceChanged?(front, flash)
            if let device { self?.deviceReady?(device) }
        }
    }

    private func finish(_ message: String?) {
        DispatchQueue.main.async { [weak self] in self?.captureFinished?(message) }
    }

    @MainActor func close() {
        receive = nil
        status = nil
        captureFinished = nil
        deviceChanged = nil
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

/// 取景画面。驱动是 Coordinator：随取景视图一起创建 / 销毁，不会因为 SwiftUI 重建结构体而多开相机会话。
struct BojiPosterCameraPreview: UIViewRepresentable {
    let active: Bool
    let captureID: Int
    let switchID: Int
    let flashMode: MealCameraFlashMode
    let initialFront: Bool
    let receive: (UIImage) -> Void
    let status: (MealCameraStatus) -> Void
    let captureFinished: (String?) -> Void
    let deviceChanged: (Bool, Bool) -> Void

    func makeCoordinator() -> BojiPosterCaptureDriver {
        let driver = BojiPosterCaptureDriver(front: initialFront)
        driver.lastCaptureID = captureID
        driver.lastSwitchID = switchID
        return driver
    }

    func makeUIView(context: Context) -> MealPreviewSurface {
        let view = MealPreviewSurface()
        view.preview.videoGravity = .resizeAspectFill
        view.preview.session = context.coordinator.session
        // BUILD184 #3：会话开始运行时兜底摆正；镜头确定后绑定旋转协调器（换镜头时会重新绑定）。
        view.observeSessionStart(context.coordinator.session)
        let driver = context.coordinator
        view.onCaptureAngleChange = { [weak driver] angle in driver?.setCaptureRotationAngle(angle) }
        driver.deviceReady = { [weak view] device in view?.bind(device: device) }
        return view
    }

    func updateUIView(_ view: MealPreviewSurface, context: Context) {
        let driver = context.coordinator
        driver.receive = receive
        driver.status = status
        driver.captureFinished = captureFinished
        driver.deviceChanged = { front, flash in
            deviceChanged(front, flash)
            // 换镜头后预览连接是新的，要重新摆正方向（deviceReady 会为新镜头重新绑定协调器）。
            DispatchQueue.main.async { [weak view] in view?.applyRotation() }
        }
        view.applyRotation()
        driver.setFlashMode(flashMode)
        driver.setActive(active)
        if switchID != driver.lastSwitchID {
            driver.lastSwitchID = switchID
            driver.switchCamera()
        }
        if captureID != driver.lastCaptureID {
            driver.lastCaptureID = captureID
            if active { driver.capture() }
        }
    }

    static func dismantleUIView(_ view: MealPreviewSurface, coordinator: BojiPosterCaptureDriver) {
        coordinator.close()
    }
}

/// 分享用取景器（全屏）。训练海报、跑步海报、日报分享卡、自由海报编辑器共用。
/// `onUse` 拿到的是已经摆正、前置已镜像、长边 ≤ 2400 的照片。
struct BojiShareCameraSheet: View {
    /// 顶部胶囊里的名字（模板名）。
    let title: String
    /// 取景框宽高比，和照片在海报里的位置一致。
    var aspect: CGFloat = 1080.0 / 1350.0
    /// 实时叠在取景画面上的东西（透明贴纸的数字）；nil = 只显示三分线和取景角标。
    var liveOverlay: AnyView? = nil
    /// BUILD183 #12：叠了 liveOverlay 也保留四角括号和三分线（「我的画面」叠的是首页结构示意，不是海报）。
    var guidesWithOverlay = false
    let onUse: (UIImage) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("poster.camera.front") private var preferFront = false
    @AppStorage("poster.camera.timer") private var timerRaw = 0
    @AppStorage("poster.camera.flash") private var flashRaw = MealCameraFlashMode.off.rawValue

    @State private var status: MealCameraStatus = .preparing
    @State private var captureID = 0
    @State private var switchID = 0
    @State private var front = false
    @State private var hasFlash = false
    @State private var countdown: Int?
    @State private var countdownTask: Task<Void, Never>?
    @State private var capturing = false
    @State private var shot: UIImage?
    @State private var message: String?
    @State private var flipBlur = false
    @State private var flashVeil = false
    @State private var photoItem: PhotosPickerItem?
    @State private var showLibrary = false
    @State private var loadingLibrary = false

    private var timer: BojiPosterCameraTimer { BojiPosterCameraTimer(rawValue: timerRaw) ?? .off }
    private var flash: MealCameraFlashMode { MealCameraFlashMode(rawValue: flashRaw) ?? .off }
    private var cameraLive: Bool { shot == nil && scenePhase == .active && !loadingLibrary }

    var body: some View {
        GeometryReader { geo in
            // BUILD183 #12：「我的画面」是整屏比例（约 0.46），下限放到 0.4。
            let aspect = max(0.4, min(1.5, self.aspect))
            let maxWidth = geo.size.width - 24
            let maxHeight = max(200, geo.size.height - 236)
            let height = min(maxWidth / aspect, maxHeight)
            let width = height * aspect
            VStack(spacing: 0) {
                topBar
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                Spacer(minLength: 10)
                viewport(width: width, height: height)
                Text(hintText)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.62))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .frame(height: 38)
                    .padding(.horizontal, 28)
                    .padding(.top, 12)
                    .contentTransition(.opacity)
                    .animation(.easeOut(duration: 0.2), value: hintText)
                Spacer(minLength: 8)
                bottomBar
                    .padding(.horizontal, 26)
                    .padding(.bottom, 18)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .background(Color.black.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .photosPicker(isPresented: $showLibrary, selection: $photoItem, matching: .images)
        .onAppear { front = preferFront }
        .bojiOnChange(of: photoItem) { _, item in
            guard let item else { return }
            loadingLibrary = true
            Task { @MainActor in
                defer { loadingLibrary = false; photoItem = nil }
                guard let raw = try? await item.loadTransferable(type: Data.self),
                      let image = await ClubImage.preview(raw, pixels: 2400) else {
                    message = "这张照片读不出来，换一张试试。"
                    return
                }
                BojiHaptics.success()
                onUse(image)
                dismiss()
            }
        }
        .bojiOnChange(of: scenePhase) { _, phase in
            if phase != .active { cancelCountdown() }
        }
        .onDisappear { cancelCountdown() }
    }

    // MARK: 顶栏

    private var topBar: some View {
        HStack(spacing: 10) {
            glassCircle(symbol: "xmark", label: "关闭") {
                cancelCountdown()
                dismiss()
            }
            Spacer(minLength: 6)
            HStack(spacing: 6) {
                Image(systemName: liveOverlay != nil ? "square.on.square.dashed" : "camera.aperture")
                    .font(.system(size: 12, weight: .semibold))
                Text(liveOverlay != nil && !guidesWithOverlay ? "\(title)  实时预览" : title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(.white.opacity(0.92))
            .padding(.horizontal, 14)
            .frame(height: 34)
            .b180Control(Capsule())
            Spacer(minLength: 6)
            if hasFlash && !front && shot == nil {
                glassCircle(symbol: flash.symbolName, label: flash.label, tint: flash == .off ? .white : Color(red: 1, green: 0.82, blue: 0.25)) {
                    BojiHaptics.selection()
                    flashRaw = flash.next.rawValue
                }
                .transition(.scale.combined(with: .opacity))
            }
            if shot == nil {
                Button {
                    BojiHaptics.selection()
                    timerRaw = timer.next.rawValue
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "timer")
                            .font(.system(size: 15, weight: .semibold))
                        if timer != .off {
                            Text(timer.badge)
                                .font(.system(size: 13, weight: .bold).monospacedDigit())
                        }
                    }
                    .foregroundStyle(timer == .off ? Color.white : Color(red: 1, green: 0.82, blue: 0.25))
                    .padding(.horizontal, timer == .off ? 0 : 12)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Capsule())
                    .b180Control(Capsule())
                }
                .buttonStyle(.bojiTap)
                .accessibilityLabel(timer.label)
                .accessibilityHint("点按切换：关、3 秒、10 秒")
            }
        }
        .animation(.snappy(duration: 0.24), value: hasFlash && !front && shot == nil)
        .animation(.snappy(duration: 0.24), value: timer)
    }

    // MARK: 取景框

    private func viewport(width: CGFloat, height: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: 30, style: .continuous)
        return ZStack {
            Color(white: 0.08)
            // 取景画面一直挂着（拍好预览时只是暂停），「重拍」不用重新开相机。
            BojiPosterCameraPreview(
                    active: cameraLive,
                    captureID: captureID,
                    switchID: switchID,
                    flashMode: flash,
                    initialFront: preferFront,
                    receive: { image in
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) { shot = image }
                        BojiHaptics.latch()
                    },
                    status: { value in status = value },
                    captureFinished: { error in
                        capturing = false
                        if let error { message = error }
                    },
                    deviceChanged: { isFront, flashAvailable in
                        front = isFront
                        hasFlash = flashAvailable
                        withAnimation(.easeOut(duration: 0.3)) { flipBlur = false }
                    }
                )
                .frame(width: width, height: height)
                // 换镜头时画面先蒙一层毛玻璃，新镜头出画后再清晰（和系统相机一样）。
                // 相机画面是 UIKit 图层，SwiftUI 的 .blur 作用不到，所以用材质叠层。
                .overlay {
                    Rectangle().fill(.ultraThinMaterial)
                        .opacity(flipBlur ? 1 : 0)
                        .allowsHitTesting(false)
                }

            if let shot {
                Image(uiImage: shot)
                    .resizable()
                    .scaledToFill()
                    .frame(width: width, height: height)
                    .clipped()
                    .transition(.opacity)
            }

            if let liveOverlay {
                if guidesWithOverlay, shot == nil { compositionGuides }
                liveOverlay
                    .frame(width: width, height: height)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            } else if shot == nil {
                compositionGuides
            }

            if shot == nil, status != .ready, status != .preparing {
                statusPanel
            } else if shot == nil, status == .preparing {
                ProgressView().tint(.white)
            }

            if let countdown {
                Text("\(countdown)")
                    .font(.system(size: 132, weight: .thin, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.45), radius: 18)
                    .contentTransition(.numericText(countsDown: true))
                    .animation(.snappy(duration: 0.3), value: countdown)
                    .accessibilityLabel("\(countdown) 秒后拍摄")
            }

            if let message, shot == nil {
                VStack {
                    Spacer()
                    Label(message, systemImage: "exclamationmark.circle.fill")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(Color.black.opacity(0.55), in: Capsule())
                        .padding(.bottom, 16)
                }
                .transition(.opacity)
                .task(id: message) {
                    try? await Task.sleep(for: .seconds(3))
                    if !Task.isCancelled { withAnimation { self.message = nil } }
                }
            }

            // 快门白闪
            Color.white.opacity(flashVeil ? 0.85 : 0).allowsHitTesting(false)
        }
        .frame(width: width, height: height)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(0.14), lineWidth: 1).allowsHitTesting(false))
        .shadow(color: .black.opacity(0.5), radius: 30, y: 12)
        .contentShape(shape)
        .onTapGesture(count: 2) { if shot == nil { flipCamera() } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(shot == nil ? "取景框" : "拍好的照片")
    }

    /// 三分线 + 四角取景标记：不叠模板的海报也知道最后裁成什么样。BUILD183 #13：改用公共取景器零件。
    private var compositionGuides: some View { BojiViewfinderGuides() }

    private var statusPanel: some View {
        VStack(spacing: 14) {
            Image(systemName: status == .denied ? "camera.badge.ellipsis" : "camera.fill")
                .font(.system(size: 30, weight: .regular))
                .foregroundStyle(.white.opacity(0.8))
            Text(status == .denied ? "相机权限没开，开了就能直接拍" : status.message)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white.opacity(0.85))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            HStack(spacing: 10) {
                if status == .denied, let url = URL(string: UIApplication.openSettingsURLString) {
                    Button("去设置") { UIApplication.shared.open(url) }
                        .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .regular))
                }
                Button("从相册选") { showLibrary = true }
                    .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .regular))
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.55))
    }

    // MARK: 底栏

    @ViewBuilder private var bottomBar: some View {
        if shot != nil {
            HStack(spacing: 14) {
                Button {
                    BojiHaptics.tick()
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { shot = nil }
                } label: {
                    Label("重拍", systemImage: "arrow.counterclockwise")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .contentShape(Capsule())
                        .b180Control(Capsule())
                }
                .buttonStyle(.bojiTap)
                Button {
                    guard let shot else { return }
                    BojiHaptics.success()
                    onUse(shot)
                    dismiss()
                } label: {
                    Label("用这张", systemImage: "checkmark")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(Color.white, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.bojiTap)
            }
            .transition(.opacity)
        } else {
            HStack {
                glassCircle(symbol: "photo.on.rectangle", label: "从相册选", size: 56) {
                    cancelCountdown()
                    showLibrary = true
                }
                Spacer()
                shutterButton
                Spacer()
                glassCircle(symbol: "arrow.triangle.2.circlepath.camera", label: front ? "切换到后置摄像头" : "切换到前置摄像头", size: 56) {
                    flipCamera()
                }
                .disabled(countdown != nil || capturing)
                .opacity(countdown != nil || capturing ? 0.4 : 1)
            }
            .transition(.opacity)
        }
    }

    private var shutterButton: some View {
        let counting = countdown != nil
        return BojiViewfinderShutter(enabled: status == .ready && !capturing, counting: counting, action: shutter)
            .accessibilityLabel(counting ? "取消倒计时" : (timer == .off ? "拍照" : "\(timer.rawValue) 秒后拍照"))
    }

    private func glassCircle(symbol: String, label: String, size: CGFloat = 44, tint: Color = .white, action: @escaping () -> Void) -> some View {
        BojiViewfinderGlassButton(symbol: symbol, label: label, size: size, tint: tint, action: action)
    }

    private var hintText: String {
        if shot != nil {
            if guidesWithOverlay { return "虚线以下会被首页的底部面板盖住" }
            return liveOverlay != nil ? "数字会这样压在照片上导出" : "满意就用这张，不满意重拍"
        }
        if countdown != nil { return "再点一次快门可以取消" }
        if front { return "前置自拍，按你看到的样子保存" }
        return "照镜子拍用后置，手机架在器械上可开 10 秒倒计时，双击取景框换镜头"
    }

    // MARK: 动作

    private func flipCamera() {
        guard countdown == nil, !capturing, status == .ready else { return }
        BojiHaptics.selection()
        if !reduceMotion { withAnimation(.easeIn(duration: 0.15)) { flipBlur = true } }
        switchID += 1
        preferFront.toggle()
        // 兜底：镜头没换成功（没有前置等）也要恢复清晰。
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(900))
            if flipBlur { withAnimation(.easeOut(duration: 0.3)) { flipBlur = false } }
        }
    }

    private func shutter() {
        if countdown != nil { cancelCountdown(); BojiHaptics.tick(); return }
        guard status == .ready, !capturing else { return }
        if timer == .off { fire() } else { startCountdown(timer.rawValue) }
    }

    private func startCountdown(_ seconds: Int) {
        countdownTask?.cancel()
        countdown = seconds
        BojiHaptics.tick()
        countdownTask = Task { @MainActor in
            var left = seconds
            while left > 0 {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
                left -= 1
                if left > 0 {
                    countdown = left
                    if left <= 3 { BojiHaptics.tick() }
                }
            }
            countdown = nil
            countdownTask = nil
            fire()
        }
    }

    private func cancelCountdown() {
        countdownTask?.cancel()
        countdownTask = nil
        countdown = nil
    }

    private func fire() {
        guard status == .ready, !capturing, shot == nil else { return }
        capturing = true
        captureID += 1
        if !reduceMotion {
            flashVeil = true
            DispatchQueue.main.async {
                withAnimation(.easeOut(duration: 0.35)) { flashVeil = false }
            }
        }
    }
}

extension BojiShareCameraSheet {
    /// 训练分享海报：取景比例跟模板走；「透明贴纸」把本场数字实时叠在画面上。
    init(data: BojiWorkoutPosterData, template: BojiPosterTemplate, showNames: Bool = true, onUse: @escaping (UIImage) -> Void) {
        self.init(
            title: template.rawValue,
            aspect: template.photoAspect,
            liveOverlay: template.liveCameraOverlay
                ? AnyView(BojiPosterLiveOverlay(data: data, template: template, showNames: showNames))
                : nil,
            onUse: onUse
        )
    }
}

/// 把 1080×1350 的海报按取景框宽度缩放后叠上去。
private struct BojiPosterLiveOverlay: View {
    let data: BojiWorkoutPosterData
    let template: BojiPosterTemplate
    let showNames: Bool
    var body: some View {
        GeometryReader { geo in
            let scale = geo.size.width / 1080
            BojiWorkoutPoster(data: data, template: template, photo: nil, showNames: showNames)
                .scaleEffect(scale)
                .frame(width: 1080 * scale, height: 1350 * scale)
                .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}

/// BUILD181 #4：分享页通用的「拍一张 | 相册」胶囊。`cameraFirst` = 刚练完时拍照放前面。
struct BojiPhotoSourceCapsule: View {
    var hasPhoto: Bool
    var cameraFirst: Bool = true
    var compact: Bool = false
    let onCamera: () -> Void
    let onLibrary: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            if cameraFirst { cameraButton; divider; libraryButton } else { libraryButton; divider; cameraButton }
        }
        .foregroundStyle(BojiColor.textPrimary)
        .b180Control(Capsule())
    }

    private var divider: some View {
        Rectangle().fill(BojiColor.textPrimary.opacity(0.12)).frame(width: 0.6, height: compact ? 16 : 22)
    }

    private var cameraButton: some View {
        Button {
            BojiHaptics.tick()
            onCamera()
        } label: {
            Label(hasPhoto ? "重拍" : "拍一张", systemImage: "camera.fill")
                .font(.system(size: compact ? 12 : 15, weight: .semibold))
                .lineLimit(1)
                .padding(.horizontal, compact ? 11 : 14)
                .frame(height: compact ? 32 : 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.bojiTap)
        .accessibilityLabel(hasPhoto ? "重新拍一张" : "拍一张照片")
    }

    private var libraryButton: some View {
        Button {
            BojiHaptics.tick()
            onLibrary()
        } label: {
            Label("相册", systemImage: "photo.on.rectangle")
                .font(.system(size: compact ? 12 : 15, weight: .semibold))
                .lineLimit(1)
                .padding(.horizontal, compact ? 11 : 14)
                .frame(height: compact ? 32 : 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.bojiTap)
        .accessibilityLabel(hasPhoto ? "从相册换一张" : "从相册选照片")
    }
}

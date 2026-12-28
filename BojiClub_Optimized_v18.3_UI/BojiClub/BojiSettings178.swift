import SwiftUI
import AVFoundation
import Photos
import Speech
import CoreLocation
import CoreMotion
import HealthKit
import UserNotifications

// MARK: - BUILD178f #8 #9 #10：设置页、权限页、打开系统 App 的统一入口

/// 打开系统 App / 系统设置。
enum BojiSystemLinks {
    /// 系统「设置」里薄肌俱乐部自己的那一页（所有权限开关都在这里）。
    static func openAppSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    /// iPhone 上的「Watch」App。没有配对过手表的手机上系统也会装着它，打不开时退回 App 设置页。
    static func openWatchApp() {
        for raw in ["itms-watchs://", "itms-watch://"] {
            if let url = URL(string: raw), UIApplication.shared.canOpenURL(url) {
                UIApplication.shared.open(url)
                return
            }
        }
        if let url = URL(string: "itms-watchs://") {
            UIApplication.shared.open(url, options: [:]) { ok in if !ok { openAppSettings() } }
        }
    }

    /// 「健康」App（健康的读写权限只能在健康 App →「共享」→「App」里改）。
    static func openHealthApp() {
        guard let url = URL(string: "x-apple-health://") else { return }
        UIApplication.shared.open(url, options: [:]) { ok in if !ok { openAppSettings() } }
    }
}

// MARK: 权限页

enum BojiPermissionState: Equatable {
    case granted, limited, denied, notDetermined, partial(String)

    var label: String {
        switch self {
        case .granted: return "已允许"
        case .limited: return "部分允许"
        case .denied: return "已拒绝"
        case .notDetermined: return "未询问"
        case .partial(let text): return text
        }
    }
    var color: Color {
        switch self {
        case .granted: return BojiColor.emerald
        case .limited, .partial: return Color.orange
        case .denied: return Color.red
        case .notDetermined: return BojiColor.textTertiary
        }
    }
}

enum BojiPermissionKind: String, CaseIterable, Identifiable {
    case notifications, health, camera, photos, microphone, speech, location, runningMotion, motion
    var id: String { rawValue }

    var title: String {
        switch self {
        case .notifications: return "通知"
        case .health: return "Apple 健康"
        case .camera: return "相机"
        case .photos: return "照片"
        case .microphone: return "麦克风"
        case .speech: return "语音识别"
        case .location: return "定位"
        case .runningMotion: return "运动与健身（跑步）"
        case .motion: return "运动与健身（AirPods 姿态）"
        }
    }
    var symbol: String {
        switch self {
        case .notifications: return "bell.badge.fill"
        case .health: return "heart.fill"
        case .camera: return "camera.fill"
        case .photos: return "photo.on.rectangle"
        case .microphone: return "mic.fill"
        case .speech: return "waveform"
        case .location: return "location.fill"
        case .runningMotion: return "figure.run"
        case .motion: return "airpodspro"
        }
    }
    var purpose: String {
        switch self {
        case .notifications: return "训练提醒、三餐提醒、日报周报写好时通知你"
        case .health: return "读取步数、心率、睡眠、体重；写入训练记录与消耗"
        case .camera: return "拍照记一餐、拍身体照片"
        case .photos: return "从相册选餐食照片、训练包封面"
        case .microphone: return "语音记一餐（录音不保存、不上传）"
        case .speech: return "把语音在手机本地转成文字"
        case .location: return "户外跑步记录轨迹、距离、配速（只在跑步时）"
        case .runningMotion: return "跑步计步、步频与辅助自动暂停"
        case .motion: return "跑步低头提醒与跑姿疲劳监测"
        }
    }
}

@MainActor
final class BojiPermissionCenter: ObservableObject {
    @Published private(set) var states: [BojiPermissionKind: BojiPermissionState] = [:]
    private let healthStore = HKHealthStore()
    /// 定位授权弹窗需要一个活着的 manager。
    private var locationManager: CLLocationManager?

    static var runningMotionAvailable: Bool {
        CMPedometer.isStepCountingAvailable() || CMPedometer.isCadenceAvailable()
    }

    static func requestRunningMotion() async {
        guard runningMotionAvailable else { return }
        guard CMPedometer.authorizationStatus() == .notDetermined else { return }
        let pedometer = CMPedometer()
        defer { withExtendedLifetime(pedometer) {} }
        let now = Date()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            pedometer.queryPedometerData(from: now.addingTimeInterval(-1), to: now) { _, _ in
                continuation.resume()
            }
        }
    }

    func refresh() async {
        var next: [BojiPermissionKind: BojiPermissionState] = [:]
        let notification = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        switch notification {
        case .authorized: next[.notifications] = .granted
        case .provisional, .ephemeral: next[.notifications] = .limited
        case .denied: next[.notifications] = .denied
        default: next[.notifications] = .notDetermined
        }

        if HKHealthStore.isHealthDataAvailable() {
            switch healthStore.authorizationStatus(for: HKObjectType.workoutType()) {
            case .sharingAuthorized: next[.health] = .granted
            case .sharingDenied: next[.health] = .partial("写入已关")
            default: next[.health] = .notDetermined
            }
        } else {
            next[.health] = .partial("本机不支持")
        }

        next[.camera] = Self.av(AVCaptureDevice.authorizationStatus(for: .video))

        switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
        case .authorized: next[.photos] = .granted
        case .limited: next[.photos] = .limited
        case .denied, .restricted: next[.photos] = .denied
        default: next[.photos] = .notDetermined
        }

        if #available(iOS 17.0, *) {
            switch AVAudioApplication.shared.recordPermission {
            case .granted: next[.microphone] = .granted
            case .denied: next[.microphone] = .denied
            default: next[.microphone] = .notDetermined
            }
        } else {
            switch AVAudioSession.sharedInstance().recordPermission {
            case .granted: next[.microphone] = .granted
            case .denied: next[.microphone] = .denied
            default: next[.microphone] = .notDetermined
            }
        }

        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: next[.speech] = .granted
        case .denied, .restricted: next[.speech] = .denied
        default: next[.speech] = .notDetermined
        }

        switch CLLocationManager().authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse: next[.location] = .granted
        case .denied, .restricted: next[.location] = .denied
        default: next[.location] = .notDetermined
        }

        if Self.runningMotionAvailable {
            switch CMPedometer.authorizationStatus() {
            case .authorized: next[.runningMotion] = .granted
            case .denied, .restricted: next[.runningMotion] = .denied
            default: next[.runningMotion] = .notDetermined
            }
        } else {
            next[.runningMotion] = .partial("本机不支持")
        }

        switch CMHeadphoneMotionManager.authorizationStatus() {
        case .authorized: next[.motion] = .granted
        case .denied, .restricted: next[.motion] = .denied
        default: next[.motion] = .notDetermined
        }
        states = next
    }

    private static func av(_ status: AVAuthorizationStatus) -> BojiPermissionState {
        switch status {
        case .authorized: return .granted
        case .denied, .restricted: return .denied
        default: return .notDetermined
        }
    }

    /// 没问过的就在 App 里直接弹系统授权；已经拒绝的系统不会再弹，只能去设置里改。
    func request(_ kind: BojiPermissionKind, notifications: AppNotificationService, health: HealthDataService) async {
        let state = states[kind] ?? .notDetermined
        guard state == .notDetermined else {
            if kind == .health { BojiSystemLinks.openHealthApp() } else { BojiSystemLinks.openAppSettings() }
            return
        }
        switch kind {
        case .notifications: await notifications.requestAuthorization()
        case .health: await health.connect(on: Date())
        case .camera: _ = await AVCaptureDevice.requestAccess(for: .video)
        case .photos: _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        case .microphone:
            _ = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                BojiMicrophone.request { continuation.resume(returning: $0) }
            }
        case .speech:
            _ = await withCheckedContinuation { (continuation: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
            }
        case .location:
            let manager = CLLocationManager()
            locationManager = manager
            manager.requestWhenInUseAuthorization()
            try? await Task.sleep(for: .seconds(1.5))
        case .runningMotion: await Self.requestRunningMotion()
        case .motion:
            // 系统没有单独的申请接口：第一次在跑步里用 AirPods 姿态时才会弹。
            BojiSystemLinks.openAppSettings()
        }
        await refresh()
    }
}

struct BojiPermissionsView: View {
    @EnvironmentObject private var account: AccountService
    @EnvironmentObject private var notifications: AppNotificationService
    @EnvironmentObject private var health: HealthDataService
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var center = BojiPermissionCenter()

    /// BUILD180：和「我的」页同款原生分组列表。按用途分组，用途说明放到每组下方的灰字里。
    private static let groups: [B180PermissionGroup] = [
        B180PermissionGroup(title: "训练与健康", kinds: [.health, .location, .runningMotion, .motion],
                            footer: "健康：读取步数、心率、睡眠、体重，写入训练记录与消耗。定位：只在户外跑步时记录轨迹、距离与配速。运动与健身：跑步计步和步频。AirPods 姿态：跑步低头与疲劳提醒。"),
        B180PermissionGroup(title: "拍照与语音", kinds: [.camera, .photos, .microphone, .speech],
                            footer: "拍照记一餐、从相册选餐食照片和训练包封面；语音记一餐时在手机本地转成文字，录音不保存、不上传。"),
        B180PermissionGroup(title: "提醒", kinds: [.notifications],
                            footer: "训练提醒、三餐提醒，以及日报、周报写好时通知你。")
    ]

    var body: some View {
        List {
            if account.user != nil, !account.isPreviewAccount {
                Section("智能功能") {
                    FeatureAuthorizationSettingsRow(topic: .cloudAI, showsDisclosure: false)
                }
            }
            ForEach(Self.groups, id: \.title) { group in
                Section {
                    ForEach(Array(group.kinds.enumerated()), id: \.element) { index, kind in
                        Button {
                            BojiHaptics.tick()
                            Task { await center.request(kind, notifications: notifications, health: health) }
                        } label: {
                            row(kind)
                        }
                        .buttonStyle(.bojiTapRow)
                        .clubSettingsRowChrome()
                        .b180SettingsRowDivider(index < group.kinds.count - 1)
                    }
                } header: {
                    Text(group.title).textCase(nil)
                } footer: {
                    Text(group.footer)
                }
            }

            Section {
                Button {
                    BojiHaptics.tick()
                    BojiSystemLinks.openAppSettings()
                } label: {
                    AppListRow(symbol: "gearshape", title: "在系统设置中管理", showsChevron: false) { externalMark }
                }
                .buttonStyle(.bojiTapRow)
                .clubSettingsRowChrome()
                .clubSettingsRowDivider()

                Button {
                    BojiHaptics.tick()
                    BojiSystemLinks.openHealthApp()
                } label: {
                    AppListRow(symbol: "heart.text.square", title: "在「健康」App 中管理", showsChevron: false) { externalMark }
                }
                .buttonStyle(.bojiTapRow)
                .clubSettingsRowChrome()
                .listRowSeparator(.hidden)
            } footer: {
                Text("Apple 健康的「读取」权限出于隐私，系统不会告诉 App，这里只能显示「写入训练记录」是否允许。要看具体读了哪些数据：健康 App → 右上角头像 → App → 薄肌俱乐部。")
            }
        }
        .clubSettingsListChrome()
        .listRowSeparator(.hidden)
        .navigationTitle("权限管理")
        .navigationBarTitleDisplayMode(.inline)
        .task { await center.refresh() }
        // 从系统设置改完回来，自动刷新状态。
        .bojiOnChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await center.refresh() } }
        }
    }

    private var externalMark: some View {
        Image(systemName: "arrow.up.right")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(BojiColor.textTertiary)
            .accessibilityHidden(true)
    }

    /// 行右侧状态：灰色小字；没开的权限前面一枚小红点（和「我的」页「同步」行的状态写法一致）。
    private func statusText(_ state: BojiPermissionState) -> String {
        switch state {
        case .granted: return "已允许"
        case .limited: return "部分允许"
        case .denied: return "未授权"
        case .notDetermined: return "去授权"
        case .partial(let text): return text
        }
    }

    private func row(_ kind: BojiPermissionKind) -> some View {
        let state = center.states[kind] ?? .notDetermined
        let needsAttention = state == .denied
        return AppListRow(symbol: kind.b180LineSymbol,
                          title: kind.title,
                          showsChevron: true,
                          statusText: statusText(state),
                          statusDotColor: needsAttention ? Color.red : nil)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(kind.title)，\(statusText(state))")
            .accessibilityHint(state == .notDetermined ? "请求授权" : "打开系统设置修改")
    }
}

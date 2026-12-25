import SwiftUI
import UIKit

// MARK: - BUILD178g：卡顿监测（排查用）
// 用 CADisplayLink 逐帧量帧间隔，帧间隔超过理想值 1.5 倍就记一次「掉帧」，屏幕角落显示实时帧率，
// 并能复制一份汇总（含时间点、持续时长、当时的内存）。不依赖电脑，用户在真机上就能拿到数据。
// 默认关闭，不影响正常使用；入口：设置 → 隐私 → 卡顿监测。

@MainActor
final class BojiHitchMonitor: NSObject, ObservableObject {
    static let shared = BojiHitchMonitor()

    struct Hitch: Identifiable {
        let id = UUID()
        let at: Date
        let milliseconds: Int
        let dropped: Int
        let screen: String
    }

    @Published private(set) var isRunning = false
    @Published private(set) var fps = 0
    @Published private(set) var hitches: [Hitch] = []
    @Published private(set) var worstMS = 0

    private var totalFrames = 0
    private var pendingHitches: [Hitch] = []
    private var pendingWorstMS = 0

    private var link: CADisplayLink?
    private var lastTimestamp: CFTimeInterval = 0
    private var windowStart: CFTimeInterval = 0
    private var windowFrames = 0
    private var window: UIWindow?
    private var hudLabel: UILabel?
    private var startedAt = Date()

    /// 当前最上层页面的标题（导航标题优先，其次标签页名）。拿不到就写「—」。
    var screenName: @MainActor () -> String = {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState == .foregroundActive }),
              let root = (scene.windows.first(where: \.isKeyWindow) ?? scene.windows.first)?.rootViewController else { return "—" }
        func title(of vc: UIViewController) -> String? {
            if let presented = vc.presentedViewController { return title(of: presented) ?? vc.title }
            if let tab = vc as? UITabBarController, let selected = tab.selectedViewController {
                return title(of: selected) ?? selected.tabBarItem.title
            }
            if let nav = vc as? UINavigationController, let top = nav.topViewController {
                return title(of: top) ?? top.navigationItem.title ?? top.title
            }
            for child in vc.children.reversed() { if let found = title(of: child) { return found } }
            if let own = vc.navigationItem.title ?? vc.title, !own.isEmpty { return own }
            return nil
        }
        return title(of: root) ?? "—"
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        hitches = []; pendingHitches = []; totalFrames = 0; worstMS = 0; pendingWorstMS = 0; startedAt = Date()
        lastTimestamp = 0; windowStart = 0; windowFrames = 0
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
        showHUD()
    }

    func stop() {
        link?.invalidate(); link = nil
        if !pendingHitches.isEmpty || pendingWorstMS != worstMS {
            hitches = pendingHitches
            worstMS = pendingWorstMS
        }
        isRunning = false
        window?.isHidden = true; window = nil; hudLabel = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = link.timestamp
        defer { lastTimestamp = now }
        guard lastTimestamp > 0 else { windowStart = now; return }
        let interval = now - lastTimestamp
        let ideal = max(link.duration, 1.0 / 120.0)
        totalFrames += 1
        windowFrames += 1
        if interval > ideal * 1.5, interval < 2.0 {
            let ms = Int((interval * 1000).rounded())
            let dropped = max(1, Int((interval / ideal).rounded()) - 1)
            pendingWorstMS = max(pendingWorstMS, ms)
            pendingHitches.append(Hitch(at: Date(), milliseconds: ms, dropped: dropped, screen: screenName()))
            if pendingHitches.count > 400 { pendingHitches.removeFirst(100) }
        }
        if now - windowStart >= 1 {
            fps = Int((Double(windowFrames) / (now - windowStart)).rounded())
            if hitches.count != pendingHitches.count { hitches = pendingHitches }
            if worstMS != pendingWorstMS { worstMS = pendingWorstMS }
            windowFrames = 0; windowStart = now
            let recent = pendingHitches.filter { Date().timeIntervalSince($0.at) < 5 }
            hudLabel?.text = " \(fps) fps  近5秒掉帧 \(recent.count) 次  最长 \(recent.map(\.milliseconds).max() ?? 0)ms "
            hudLabel?.backgroundColor = (recent.count > 3 ? UIColor.systemRed : recent.isEmpty ? UIColor.systemGreen : UIColor.systemOrange).withAlphaComponent(0.88)
        }
    }

    private func showHUD() {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState == .foregroundActive }) else { return }
        let w = BojiPassthroughWindow(windowScene: scene)
        w.windowLevel = .alert + 2
        w.backgroundColor = .clear
        let vc = UIViewController(); vc.view.backgroundColor = .clear
        let label = UILabel()
        label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        label.textColor = .white
        label.layer.cornerRadius = 8; label.layer.masksToBounds = true
        label.text = " 测量中… "
        label.translatesAutoresizingMaskIntoConstraints = false
        vc.view.addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: vc.view.safeAreaLayoutGuide.topAnchor, constant: 2),
            label.centerXAnchor.constraint(equalTo: vc.view.centerXAnchor)
        ])
        w.rootViewController = vc
        w.isHidden = false
        window = w; hudLabel = label
    }

    /// 汇总文字：用户直接发给开发者。
    func report() -> String {
        let seconds = Int(Date().timeIntervalSince(startedAt))
        let device = UIDevice.current
        var info = utsname(); uname(&info)
        let model = withUnsafePointer(to: &info.machine) { $0.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) } }
        let bundle = Bundle.main.infoDictionary ?? [:]
        let slow = hitches.filter { $0.milliseconds >= 50 }
        let formatter = DateFormatter(); formatter.dateFormat = "HH:mm:ss"
        var lines = [
            "BojiClub 卡顿报告",
            "机型 \(model)  iOS \(device.systemVersion)  App \(bundle["CFBundleShortVersionString"] as? String ?? "?")(\(bundle["CFBundleVersion"] as? String ?? "?"))",
            "构建 \(Self.buildKind)  低电量模式 \(ProcessInfo.processInfo.isLowPowerModeEnabled ? "开" : "关")  热状态 \(Self.thermal)",
            "监测 \(seconds) 秒  共 \(totalFrames) 帧  掉帧 \(hitches.count) 次（其中 ≥50ms 的 \(slow.count) 次）最长 \(worstMS)ms  内存 \(Self.memoryMB)MB",
            "—— 最近 40 次掉帧（时间  帧间隔  掉了几帧  当时页面）——"
        ]
        for h in hitches.suffix(40) { lines.append("\(formatter.string(from: h.at))  \(h.milliseconds)ms  掉 \(h.dropped) 帧  \(h.screen)") }
        return lines.joined(separator: "\n")
    }

    static var buildKind: String {
        #if DEBUG
        return "Debug（未优化，帧率会明显偏低）"
        #elseif BOJI_TESTFLIGHT
        return "TestFlight/Release"
        #else
        return "Release"
        #endif
    }
    private static var thermal: String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "正常"
        case .fair: return "偏热"
        case .serious: return "过热"
        case .critical: return "严重过热"
        @unknown default: return "?"
        }
    }
    private static var memoryMB: Int {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Int(info.resident_size / 1_048_576) : 0
    }
}

struct BojiHitchMonitorView: View {
    @ObservedObject private var monitor = BojiHitchMonitor.shared
    @State private var copied = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("开启后屏幕顶部会显示实时帧率（绿色流畅、橙色偶尔掉帧、红色明显卡）。回到「我的」「记录」「训练」各页上下滑动一会儿，再回到这里点「复制卡顿报告」，发给开发者就能精确定位是哪一页、卡多久。")
                    .font(.subheadline)
                    .foregroundStyle(BojiColor.textSecondary)
                Toggle("开启卡顿监测", isOn: Binding(
                    get: { monitor.isRunning },
                    set: { $0 ? monitor.start() : monitor.stop() }
                ))
                .font(.headline)
                .padding(16)
                .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                if monitor.isRunning || !monitor.hitches.isEmpty {
                    HStack(spacing: 8) {
                        stat("帧率", "\(monitor.fps)")
                        stat("掉帧次数", "\(monitor.hitches.count)")
                        stat("最长", "\(monitor.worstMS)ms")
                    }
                    Button {
                        UIPasteboard.general.string = monitor.report()
                        BojiHaptics.success()
                        copied = true
                    } label: {
                        Label(copied ? "已复制，去粘贴给开发者" : "复制卡顿报告", systemImage: copied ? "checkmark.circle.fill" : "doc.on.doc")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .foregroundStyle(BojiColor.invertedInk)
                            .background(BojiColor.inkPrimary, in: Capsule())
                    }
                    .buttonStyle(.bojiTap)
                }
                Text("当前构建：" + BojiHitchMonitor.buildKind)
                    .font(.caption)
                    .foregroundStyle(BojiColor.textTertiary)
            }
            .padding(16)
        }
        .background(Color.appBackground.ignoresSafeArea())
        .navigationTitle("卡顿监测")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2).foregroundStyle(BojiColor.textTertiary)
            Text(value).font(.title3.weight(.bold).monospacedDigit()).foregroundStyle(BojiColor.textPrimary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

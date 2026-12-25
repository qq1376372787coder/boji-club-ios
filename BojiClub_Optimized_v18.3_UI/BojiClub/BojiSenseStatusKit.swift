import SwiftUI

/// 智能识别相关的硬件状态判定，全 App 共用唯一一份实现。
///
/// 复用点：
/// - Club AI 页：智能识别分区的连接状态行
/// - `BojiStudioV3`：我的页的 Apple Watch / AirPods 状态行
/// - `BojiRunViews`：跑步页的 AirPods / Watch 状态行
/// - `BojiSenseCards183`：实验室 Apple Watch 设备卡（BUILD184 起不再自带判断）
///
/// 规则：状态永远「圆点 + 文字」成对出现，颜色不单独表意（无障碍要求）。
@MainActor
enum BojiSenseStatusKit {

    // MARK: - Apple Watch

    /// BUILD184 #2：按「能不能用」分状态，而不是按「此刻有没有在实时通信」。
    ///
    /// `isReachable` 只有手表上的薄肌 App 正在前台时才是 true；手表抬腕看表盘、App 在后台都是 false。
    /// 旧规则把「已配对 + 已安装 + 不可达」显示成橙色「已配对」，于是装好的用户 99% 的时间看到的都是橙点。
    enum WatchState: Equatable {
        /// 刚启动、WCSession 还没激活完。灰，不闪。
        case checking
        /// 这台 iPhone 不支持 WatchConnectivity。灰。
        case unsupported
        /// 没有配对手表。灰。
        case unpaired
        /// 已配对，手表上没装薄肌。橙。
        case appNotInstalled
        /// 已配对 + 已安装，手表 App 在后台。绿。
        case ready
        /// 已配对 + 已安装 + 手表 App 正在前台（可实时通信）。绿 + 呼吸光。
        case live
    }

    static func watchState(_ sync: BojiWatchSyncService) -> WatchState {
        if !sync.isSupported { return .unsupported }
        if !sync.activationCompleted { return .checking }
        if !sync.isPaired { return .unpaired }
        if !sync.isWatchAppInstalled { return .appNotInstalled }
        if sync.isReachable { return .live }
        return .ready
    }

    static func watchText(_ sync: BojiWatchSyncService) -> String {
        watchText(watchState(sync))
    }

    static func watchText(_ state: WatchState) -> String {
        switch state {
        case .checking: return "检测中"
        case .unsupported: return "不支持"
        case .unpaired: return "未配对"
        case .appNotInstalled: return "手表未安装 App"
        case .ready: return "已就绪"
        case .live: return "实时连接"
        }
    }

    /// 绿 = 能用（已就绪 / 实时连接）；橙 = 已配对但手表上没装 App；灰 = 未配对 / 不支持 / 检测中。
    /// 红色只留给真正需要用户处理的情况，目前没有，所以手表状态不再出现红色。
    static func watchColor(_ sync: BojiWatchSyncService) -> Color {
        watchColor(watchState(sync))
    }

    static func watchColor(_ state: WatchState) -> Color {
        switch state {
        case .live, .ready: return BojiColor.emerald
        case .appNotInstalled: return .orange
        case .checking, .unsupported, .unpaired: return BojiColor.textTertiary
        }
    }

    /// 只有「实时连接」才带一圈呼吸光。
    static func watchIsLive(_ sync: BojiWatchSyncService) -> Bool {
        watchState(sync) == .live
    }

    /// 能不能用：已就绪或实时连接。实验室设备卡、「我的」页摘要都用这一个判断。
    static func watchUsable(_ sync: BojiWatchSyncService) -> Bool {
        let state = watchState(sync)
        return state == .ready || state == .live
    }

    // MARK: - AirPods

    static func airpodsText(_ state: BojiAirPodsLinkState) -> String {
        switch state {
        case .unsupported: return "不支持"
        case .unauthorized: return "需要权限"
        case .waitingForDevice: return "等待连接"
        case .streaming: return "已连接"
        }
    }

    /// 绿 = 已连接；黄 = 等待连接；红 = 不支持或需要权限。
    static func airpodsColor(_ state: BojiAirPodsLinkState) -> Color {
        switch state {
        case .streaming: return BojiColor.emerald
        case .waitingForDevice: return .orange
        case .unsupported, .unauthorized: return .red
        }
    }

    // MARK: - AirPods（按服务实例，区分「连接」与「姿态流」）

    /// 「耳机状态」区分支持头部追踪的 AirPods 与普通蓝牙/有线耳机，避免非空间音频耳机误报可用。
    static func airpodsText(_ service: BojiAirPodsMotionService) -> String {
        if service.authorizationDenied || service.linkState == .unauthorized { return "需要权限" }
        if service.isMotionHeadphoneConnected || service.isStreamingHeadMotion { return "已连接" }
        if service.isHeadphoneRouteActive && service.hasConfirmedNonMotionHeadphone { return "普通耳机" }
        if service.isHeadphoneRouteActive { return "已连接" }
        return "未连接"
    }

    static func airpodsColor(_ service: BojiAirPodsMotionService) -> Color {
        if service.authorizationDenied || service.linkState == .unauthorized { return .red }
        if service.isMotionHeadphoneConnected || service.isStreamingHeadMotion { return BojiColor.emerald }
        if service.isHeadphoneRouteActive && service.hasConfirmedNonMotionHeadphone { return .orange }
        if service.isHeadphoneRouteActive { return BojiColor.emerald }
        return .orange
    }

    /// 姿态检测状态单独一行：清晰区分「正在追踪 / 支持且就绪 / 普通耳机不支持 / 未佩戴」。
    static func airpodsMotionText(_ service: BojiAirPodsMotionService) -> String {
        if service.isStreamingHeadMotion { return "姿态追踪进行中" }
        if service.authorizationDenied || service.linkState == .unauthorized { return "需要「运动与健身」权限" }
        // `.unsupported` 指的是这台 iPhone 不支持耳机头部运动，不是「这副耳机不行」。
        if service.linkState == .unsupported { return "此 iPhone 不支持头部追踪" }
        if service.isMotionHeadphoneConnected { return "支持头部追踪，已就绪" }
        if service.isHeadphoneRouteActive && service.hasConfirmedNonMotionHeadphone { return "当前耳机不支持头部追踪" }
        if service.isHeadphoneRouteActive { return "耳机已连接，检测传感器中" }
        return "戴上支持的 AirPods 后可用"
    }
}

/// 8pt 圆点 + 文字。必须与文字同时出现，不允许只表意颜色。
struct BojiStatusDot: View {
    let text: String
    let color: Color
    /// BUILD184 #2：「实时连接」时圆点外带一圈呼吸光。
    var pulsing: Bool = false

    var body: some View {
        HStack(spacing: 6) {
            BojiStatusDotMark(color: color, pulsing: pulsing)
            Text(text)
                .font(.caption)
                .foregroundStyle(BojiColor.textSecondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(text)
    }
}

/// 单独的圆点（带可选呼吸光），给只要圆点、文字自己排版的地方用。
struct BojiStatusDotMark: View {
    let color: Color
    var pulsing: Bool = false
    var size: CGFloat = 8
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathe = false

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .background {
                if pulsing {
                    Circle()
                        .fill(color.opacity(0.35))
                        .frame(width: size, height: size)
                        .scaleEffect(reduceMotion ? 1.6 : (breathe ? 2.2 : 1.2))
                        .opacity(reduceMotion ? 0.6 : (breathe ? 0 : 0.8))
                        .animation(reduceMotion ? nil : .easeOut(duration: 1.6).repeatForever(autoreverses: false), value: breathe)
                }
            }
            .onAppear { if pulsing { breathe = true } }
            .bojiOnChange(of: pulsing) { _, now in breathe = now }
            .accessibilityHidden(true)
    }
}

/// Apple Watch 状态点：全 App 统一入口（首页底部、我的页、实验室设备卡、跑步页）。
struct BojiWatchStatusDot: View {
    @EnvironmentObject private var watchSync: BojiWatchSyncService
    var prefix: String = ""

    var body: some View {
        let state = BojiSenseStatusKit.watchState(watchSync)
        BojiStatusDot(
            text: prefix + BojiSenseStatusKit.watchText(state),
            color: BojiSenseStatusKit.watchColor(state),
            pulsing: state == .live
        )
    }
}

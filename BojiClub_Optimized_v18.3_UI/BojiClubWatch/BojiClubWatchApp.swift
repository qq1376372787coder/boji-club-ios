import SwiftUI
import WatchKit
import HealthKit

@main
struct BojiClubWatchApp: App {
    // BUILD178e：系统从 iPhone 拉起手表训练时，委托要拿到同一个训练管理器，所以用共享实例。
    @WKApplicationDelegateAdaptor(BojiWatchAppDelegate.self) private var appDelegate
    @StateObject private var manager = WatchWorkoutManager.shared

    var body: some Scene {
        WindowGroup {
            WatchSessionView()
                .environmentObject(manager)
        }
    }
}

/// iPhone 调用 `HKHealthStore.startWatchApp(with:)` 后，watchOS 会启动（或唤醒）本 App 并回调这里，
/// 手表不用手动打开，直接进入训练、开始记心率与自动记组。
final class BojiWatchAppDelegate: NSObject, WKApplicationDelegate {
    func handle(_ workoutConfiguration: HKWorkoutConfiguration) {
        Task { @MainActor in WatchWorkoutManager.shared.startFromPhone(workoutConfiguration) }
    }

    /// BUILD178i：训练进行中 App 被系统结束后，系统重新拉起时回调这里，把会话接回来。
    func handleActiveWorkoutRecovery() {
        Task { @MainActor in await WatchWorkoutManager.shared.recoverActiveSessionIfNeeded() }
    }
}

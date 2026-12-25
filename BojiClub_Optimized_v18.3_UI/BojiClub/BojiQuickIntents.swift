import AppIntents
import Foundation

// MARK: - BUILD178c #14：饮食记录的系统级入口
// 「记一餐」是一天里最高频的动作，不该只能从 App 里两层深处进入。
// 这些快捷指令会自动出现在：Siri（「用薄肌俱乐部记一餐」）、Spotlight 搜索、「快捷指令」App、
// iPhone 15 Pro 及以上的操作按钮、iOS 18 控制中心（添加控制 → 快捷指令），以及锁屏。

extension Notification.Name {
    static let bojiQuickRoute = Notification.Name("bojiQuickRoute")
}

/// App Intent 在 App 进程里执行，把要去的页面记下来并通知界面。界面启动/回到前台时也会补取一次。
@MainActor
enum BojiQuickRoute {
    private static let key = "boji.quickRoute.pending"
    static func request(_ route: String) {
        UserDefaults.standard.set(route, forKey: key)
        NotificationCenter.default.post(name: .bojiQuickRoute, object: nil, userInfo: ["route": route])
    }
    /// 取出并清空。
    static func take() -> String? {
        guard let route = UserDefaults.standard.string(forKey: key) else { return nil }
        UserDefaults.standard.removeObject(forKey: key)
        return route
    }
}

struct BojiLogMealPhotoIntent: AppIntent {
    static var title: LocalizedStringResource = "拍照记一餐"
    static var description = IntentDescription("打开相机，拍下这一餐自动识别热量和营养。")
    static var openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult {
        BojiQuickRoute.request("meal-camera")
        return .result()
    }
}

struct BojiLogMealVoiceIntent: AppIntent {
    static var title: LocalizedStringResource = "说一句记一餐"
    static var description = IntentDescription("用语音说出吃了什么，自动拆分并估算营养。")
    static var openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult {
        BojiQuickRoute.request("meal-voice")
        return .result()
    }
}

struct BojiStartTrainingIntent: AppIntent {
    static var title: LocalizedStringResource = "开始今天的训练"
    static var description = IntentDescription("打开今天的训练。")
    static var openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult {
        BojiQuickRoute.request("training")
        return .result()
    }
}

struct BojiClubShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: BojiLogMealPhotoIntent(),
                    phrases: ["用\(.applicationName)记一餐", "\(.applicationName)拍照记餐", "在\(.applicationName)记录饮食"],
                    shortTitle: "拍照记一餐", systemImageName: "camera.fill")
        AppShortcut(intent: BojiLogMealVoiceIntent(),
                    phrases: ["用\(.applicationName)语音记餐", "\(.applicationName)说一句记一餐"],
                    shortTitle: "语音记一餐", systemImageName: "mic.fill")
        AppShortcut(intent: BojiStartTrainingIntent(),
                    phrases: ["用\(.applicationName)开始训练", "\(.applicationName)开始今天的训练"],
                    shortTitle: "开始训练", systemImageName: "figure.strengthtraining.traditional")
    }
}

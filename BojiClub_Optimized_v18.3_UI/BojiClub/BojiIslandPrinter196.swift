import SwiftUI
import UIKit

// 旧版灵动岛卡片滑落容器已移除，保留轻触感扩展供引导页步进使用。

extension BojiHaptics {
    /// 步骤切换与轻落位时的克制触感。
    static func soft196() {
        let generator = UIImpactFeedbackGenerator(style: .soft)
        generator.impactOccurred(intensity: 0.55)
    }
}

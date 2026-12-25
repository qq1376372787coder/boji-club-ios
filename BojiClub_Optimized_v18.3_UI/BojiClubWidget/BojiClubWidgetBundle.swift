import SwiftUI
import WidgetKit

@main
struct BojiClubWidgetBundle: WidgetBundle {
    var body: some Widget {
        // BUILD185 #11：合并成 4 个（今天 / 本周 / 饮食 / 锁屏），样式统一。
        TodayTrainingWidget()
        WeeklyRhythmWidget()
        DietMacrosWidget()
        LockScreenStatusWidget()
        if #available(iOS 16.1, *) { TrainingLiveActivityWidget() }
    }
}

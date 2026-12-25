import SwiftUI


struct TrainingPlansView: View {
    let focusDate: Date
    var initialCycleStart: String? = nil
    var body: some View {
        // BUILD195 #3：「我的计划」换成磁性周计划板；开关关掉时回到原来的列表。
        if BojiRedesign194.enabled {
            BojiPlanBoardView195(focusDate: focusDate, initialCycleStart: initialCycleStart)
        } else {
            ManagedPlanList(focusDate: focusDate, initialCycleStart: initialCycleStart)
        }
    }
}

struct DismissButton: View {
    @Environment(\.clubPushed132) private var pushed
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        if !pushed { Button("关闭") { BojiHaptics.tick(); dismiss() } }
    }
}


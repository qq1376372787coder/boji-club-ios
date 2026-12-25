import SwiftUI

// MARK: - BUILD196 #3：开训一条线
//
// 长按开始 → 3-2-1 → GO：倒计时还盖在最上面时，ClubAIShell 把下面整条呈现链（训练包列表、训前准备、我的计划……）
// 一次性无动画收掉，再无动画盖上记录组数页；记录页顶上这层「倒计时底色」再淡出。
// 用户看到的只有：GO 溶解 → 记录页浮现。原来要等下面的 sheet 一层层带动画退场，就是「一页一页往回退」。

extension Notification.Name {
    /// 训练页已经无动画盖上来：其它页面把自己持有的 sheet 状态清掉（界面已经被收掉了，状态要跟上）。
    static let bojiTrainingFlowDidCover196 = Notification.Name("bojiTrainingFlowDidCover196")
}

/// 记录组数页顶上的一层「倒计时底色」，与 BojiCountdownCeremony 溶解后的纯深色底无缝衔接，
/// 先给记录页留出首帧排版窗口，再以纯 opacity 顺滑淡出（去掉重绘大光晕与 scaleEffect，消除最后一帧掉帧）。
struct BojiCountdownRevealVeil196: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var gone = false

    private let stageBackdrop = Color(red: 0.055, green: 0.063, blue: 0.075)

    var body: some View {
        stageBackdrop
            .ignoresSafeArea()
            .opacity(gone ? 0 : 1)
            .allowsHitTesting(!gone)
            .accessibilityHidden(true)
            .onAppear {
                withAnimation(.easeOut(duration: reduceMotion ? 0.16 : 0.28).delay(0.10)) {
                    gone = true
                }
            }
    }
}

extension View {
    /// 页面自己持有的 sheet：训练页盖上来以后把状态清掉（无动画）。
    func bojiResetOnTrainingCover(_ reset: @escaping () -> Void) -> some View {
        onReceive(NotificationCenter.default.publisher(for: .bojiTrainingFlowDidCover196)) { _ in
            var plain = Transaction()
            plain.disablesAnimations = true
            withTransaction(plain) { reset() }
        }
    }
}

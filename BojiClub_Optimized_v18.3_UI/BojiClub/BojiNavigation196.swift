import SwiftUI

// MARK: - BUILD196 #11：浏览 / 编辑类页面统一 push
//
// 规则（写进 docs/BojiDesignSystem.md）：
// A 浏览 / 编辑页 → push（所在 Tab 的 NavigationStack）；
// B 沉浸流程（开训、记一餐、会员）→ 最上层全屏；
// C 一个输入、马上回去 → 半屏 sheet，sheet 里不再开 sheet。
// navigationDestination(item:) 需要 Hashable，这里给只有 Identifiable 的路由补上按 id 判等。

extension BojiTrainingPeriodSummary.ExercisePerformance: Hashable {
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// 只在以 sheet 呈现时出现的左上角「关闭 / 取消」。同一个页面改成 push 以后，系统返回键就够了，顶栏不再多一个按钮。
struct SheetOnlyDismissButton: View {
    var title: String = "关闭"
    @Environment(\.clubPushed132) private var pushed
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if !pushed {
            Button(title) {
                BojiHaptics.tick()
                dismiss()
            }
            .fontWeight(title == "完成" ? .semibold : .regular)
        }
    }
}

extension ClubSeasonTask: Hashable {
    static func == (lhs: ClubSeasonTask, rhs: ClubSeasonTask) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

// MARK: push 助手：把原来的 .sheet(item:) / .sheet(isPresented:) 一行换成 push。
// 退场动画期间保留最后一次的内容，返回时页面不会先变空白。

struct BojiPushItem196<Item: Identifiable, Destination: View>: ViewModifier {
    @Binding var item: Item?
    let destination: (Item) -> Destination
    @State private var shown: Item?
    @State private var clearTask: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .navigationDestination(isPresented: Binding(get: { item != nil }, set: { if !$0 { item = nil } })) {
                if let value = item ?? shown {
                    destination(value)
                        .clubPushDestination132()
                        .toolbar(.hidden, for: .tabBar)
                } else {
                    Color.appBackground.ignoresSafeArea()
                }
            }
            .bojiOnChange(of: item?.id) { _, _ in
                clearTask?.cancel()
                if let item {
                    shown = item
                } else {
                    clearTask = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(450))
                        guard !Task.isCancelled, item == nil else { return }
                        shown = nil
                    }
                }
            }
            .onDisappear { clearTask?.cancel() }
    }
}

struct BojiPushFlag196<Destination: View>: ViewModifier {
    @Binding var isPresented: Bool
    let destination: () -> Destination

    func body(content: Content) -> some View {
        content
            .navigationDestination(isPresented: $isPresented) {
                destination()
                    .clubPushDestination132()
                    .toolbar(.hidden, for: .tabBar)
            }
    }
}

extension View {
    /// BUILD196 #11：浏览 / 编辑页改为 push（替代 `.sheet(item:)`）。
    func bojiPush<Item: Identifiable, Destination: View>(item: Binding<Item?>, @ViewBuilder destination: @escaping (Item) -> Destination) -> some View {
        modifier(BojiPushItem196(item: item, destination: destination))
    }

    /// BUILD196 #11：浏览 / 编辑页改为 push（替代 `.sheet(isPresented:)`）。
    func bojiPush<Destination: View>(isPresented: Binding<Bool>, @ViewBuilder destination: @escaping () -> Destination) -> some View {
        modifier(BojiPushFlag196(isPresented: isPresented, destination: destination))
    }
}

import SwiftUI
import UIKit

// MARK: - BUILD181 · 新手短片「薄肌的一天」：播放器
//
// · 注册完第一次进首页自动放一次；「我的」和「设置」里可以再看。
// · 轻点画面暂停 / 继续；切到后台自动暂停；右上角「跳过」直接到片尾。
// · 开了「减弱动态效果」或旁白（VoiceOver）时，换成可以左右滑的静态卡片，文案一样。
// · 片尾「开始第一练」：短片先淡出、露出首页，再由首页打开训练（不会和别的弹层打架）。

struct BojiDayFilmView: View {
    let content: BojiDayFilmContent
    let onFinish: (BojiDayFilmAction) -> Void

    @StateObject private var engine = BojiFilmEngine()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @State private var leaving = false
    @State private var appeared = false
    @State private var useCards = false

    /// 刘海 / 底部横条的高度。整个短片铺满全屏（包括安全区），所以直接从窗口读。
    private static var windowInsets: UIEdgeInsets {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)?.safeAreaInsets ?? .zero
    }

    private var lines: [BojiFilmLine] { BojiFilmScript.lines(goal: content.goal) }

    private var actions: BojiFilmEndActions {
        BojiFilmEndActions(
            primaryTitle: content.workoutIsToday ? "开始第一练" : "看看\(content.workoutDay)的第一练",
            onPrimary: { finish(content.workoutIsToday ? .startTraining : .openTraining) },
            onClose: { finish(.close) }
        )
    }

    var body: some View {
        GeometryReader { geo in
            let insets = Self.windowInsets
            Group {
                if useCards {
                    BojiDayFilmCards(content: content, size: geo.size, safeTop: insets.top, safeBottom: insets.bottom, actions: actions)
                } else {
                    player(size: geo.size, safeTop: insets.top, safeBottom: insets.bottom)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea()
        .background((useCards ? Color.appBackground : BojiFilmPalette.night).ignoresSafeArea())
        // 进场：从首页上淡入；收场：淡出露出首页（呈现层的底是透明的）。
        .opacity(leaving ? 0 : (appeared ? 1 : 0))
        .statusBarHidden(!useCards)
        .persistentSystemOverlays(.hidden)
        .onAppear {
            useCards = reduceMotion || UIAccessibility.isVoiceOverRunning
            withAnimation(.easeOut(duration: 0.35)) { appeared = true }
        }
        .task {
            // 不依赖 onAppear 的先后顺序，这里自己再判断一次。
            guard !(reduceMotion || UIAccessibility.isVoiceOverRunning) else { return }
            await engine.prepare(goal: content.goal)
            engine.start()
        }
        .bojiOnChange(of: scenePhase) { _, phase in
            if phase != .active { engine.pause() }
        }
        .onDisappear { engine.stop() }
    }

    // MARK: 播放器

    private func player(size: CGSize, safeTop: CGFloat, safeBottom: CGFloat) -> some View {
        let t = engine.time
        let f = BojiFilmFrame(t: t, size: size, safeTop: safeTop, safeBottom: safeBottom, content: content)
        let dark = BojiFilmScenes.isDark(t, scheme: scheme)
        let ink: Color = dark ? .white : BojiFilmPalette.ink
        let atEnd = t >= BojiFilmScript.endCard
        return ZStack {
            BojiFilmScenes(f: f, actions: actions)
                .contentShape(Rectangle())
                .onTapGesture {
                    guard engine.started, !atEnd else { return }
                    engine.togglePause()
                }
                // 片子本身是画面，读屏只读字幕；到片尾卡时按钮要能被读到。
                .accessibilityHidden(!atEnd)

            subtitle(t: t, f: f, ink: ink)

            // 顶部：进度条 + 静音 + 跳过（片尾只留静音键）
            VStack(spacing: 12) {
                GeometryReader { bar in
                    ZStack(alignment: .leading) {
                        Capsule().fill(ink.opacity(0.18))
                        Capsule().fill(ink.opacity(0.85))
                            .frame(width: bar.size.width * CGFloat(BF.clamp(t / BojiFilmScript.endCard)))
                    }
                }
                .frame(height: 2.5)
                .opacity(atEnd ? 0 : 1)
                HStack {
                    chromeButton(symbol: engine.muted ? "speaker.slash.fill" : "speaker.wave.2.fill", ink: ink, label: engine.muted ? "打开声音" : "静音") {
                        engine.muted.toggle()
                    }
                    Spacer()
                    if !atEnd {
                        Button {
                            BojiHaptics.tick()
                            engine.skipToEnd()
                        } label: {
                            Text("跳过")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(ink)
                                .padding(.horizontal, 16)
                                .frame(height: 34)
                                .contentShape(Capsule())
                                .b180Control(Capsule())
                        }
                        .buttonStyle(.bojiTap)
                        .environment(\.colorScheme, dark ? .dark : .light)
                        .transition(.opacity)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, safeTop + 6)
            .frame(width: size.width, height: size.height, alignment: .top)
            .animation(.easeOut(duration: 0.25), value: atEnd)

            if engine.paused {
                ZStack {
                    Color.black.opacity(0.28)
                    VStack(spacing: 10) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 30, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 72, height: 72)
                            .b180Control(Circle())
                        Text("轻点继续").font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.85))
                    }
                    .environment(\.colorScheme, .dark)
                }
                .contentShape(Rectangle())
                .onTapGesture { engine.resume() }
                .transition(.opacity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("已暂停，轻点继续")
                .accessibilityAddTraits(.isButton)
            }
        }
        .frame(width: size.width, height: size.height)
        .animation(.easeOut(duration: 0.2), value: engine.paused)
    }

    private func chromeButton(symbol: String, ink: Color, label: String, action: @escaping () -> Void) -> some View {
        Button {
            BojiHaptics.tick()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(ink)
                .frame(width: 34, height: 34)
                .contentShape(Circle())
                .b180Control(Circle())
        }
        .buttonStyle(.bojiTap)
        .environment(\.colorScheme, ink == .white ? .dark : .light)
        .accessibilityLabel(label)
    }

    /// 字幕：底部居中，配合配音出现；深色画面白字、浅色画面墨色字。
    @ViewBuilder
    private func subtitle(t: Double, f: BojiFilmFrame, ink: Color) -> some View {
        if let line = lines.first(where: { t >= $0.start && t <= $0.end }) {
            let alpha = BF.window(t, line.start, line.end, fade: 0.22)
            Text(line.text)
                .font(.system(size: 18 * f.u, weight: .semibold))
                .foregroundStyle(ink)
                .multilineTextAlignment(.center)
                .shadow(color: (ink == .white ? Color.black : Color.white).opacity(0.35), radius: 8)
                .padding(.horizontal, 32)
                .opacity(alpha)
                .offset(y: 6 * CGFloat(1 - alpha))
                .frame(width: f.w)
                .position(x: f.w / 2, y: f.h - f.safeBottom - 58 * f.u)
                .allowsHitTesting(false)
                .id(line.start)
        }
    }

    private func finish(_ action: BojiDayFilmAction) {
        guard !leaving else { return }
        BojiHaptics.tick()
        engine.stop()
        // 先整体淡出（短片的底是透明的，首页会从后面露出来），再不带动画地收起。
        withAnimation(.easeOut(duration: 0.42)) { leaving = true }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(440))
            onFinish(action)
        }
    }
}

// MARK: 静态卡片版（减弱动态效果 / 旁白）

struct BojiDayFilmCards: View {
    let content: BojiDayFilmContent
    let size: CGSize
    let safeTop: CGFloat
    let safeBottom: CGFloat
    let actions: BojiFilmEndActions

    @State private var page = 0

    /// 每一幕取最有代表性的一刻做静帧。
    private var pages: [(t: Double, text: String, detail: String)] {
        [
            (2.4, "嗨，\(content.nickname)，欢迎来到薄肌。", "开场"),
            (8.6, "今天练什么，已经替你排好了。", "早上：\(content.workoutDay)的训练是 \(content.workoutTitle)，\(content.moveCount) 个动作。AI 计划、训练包、有氧都能排进日历。"),
            (14.4, "早餐拍一张，剩下的交给我。", "拍下一餐，食物会被抠成贴纸，热量和三大营养素自动算好。"),
            (19.3, "举起，放下。", "健身房：做完一组点一下就记好，休息时间按强度算好。"),
            (24.0, "手表帮你数，耳机帮你看。", "戴着 Apple Watch 会自动记组、看心率；AirPods 跑步时会提醒你抬头。"),
            (32.6, "晚饭也贴上冰箱门。", "今天吃的每一餐都贴在冰箱门上。"),
            (39.4, "今天的你，被认真写下来了。", "每晚 22 点，今日日报写好后会通知你：训练、饮食、明天练什么。"),
            (44.6, "每周一，看看自己走了多远。", "每周一，上周复盘自动生成。"),
            (51.4, content.goal.endingLine, "第 1 周、第 4 周、第 12 周，看着自己一点点变化。"),
            (BojiFilmScript.duration, "从今天的第一组，开始吧。", "")
        ]
    }

    var body: some View {
        ZStack(alignment: .top) {
            TabView(selection: $page) {
                ForEach(Array(pages.enumerated()), id: \.offset) { index, item in
                    let f = BojiFilmFrame(t: item.t, size: size, safeTop: safeTop, safeBottom: safeBottom, content: content)
                    ZStack {
                        BojiFilmScenes(f: f, actions: actions)
                            .accessibilityHidden(index != pages.count - 1)
                        if index < pages.count - 1 {
                            VStack(spacing: 10) {
                                Text(item.text)
                                    .font(.system(size: 19, weight: .semibold))
                                    .multilineTextAlignment(.center)
                                Text(item.detail)
                                    .font(.system(size: 14))
                                    .multilineTextAlignment(.center)
                                    .opacity(0.7)
                            }
                            .foregroundStyle(BojiColor.textPrimary)
                            .padding(18)
                            .frame(maxWidth: size.width - 40)
                            .b180Card(RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: false)
                            .frame(width: size.width, height: size.height, alignment: .bottom)
                            .padding(.bottom, safeBottom + 54)
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .always))

            HStack {
                Text("薄肌的一天  \(page + 1)/\(pages.count)")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(BojiColor.textSecondary)
                Spacer()
                if page < pages.count - 1 {
                    Button("跳过") { page = pages.count - 1 }
                        .font(.system(size: 14, weight: .semibold))
                        .buttonStyle(.bojiTap)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .b180Card(Capsule(), interactive: false)
            .padding(.horizontal, 16)
            .padding(.top, safeTop + 6)
        }
        .frame(width: size.width, height: size.height)
    }
}

// MARK: 呈现：挂在任意页面上，把 trigger 置为 true 就播放

struct BojiDayFilmPresenter: ViewModifier {
    @Binding var trigger: Bool
    @EnvironmentObject private var store: AppStore
    @Environment(\.bojiBackgroundServices) private var services
    @Environment(\.bojiTheme) private var theme
    @State private var item: BojiDayFilmItem?
    @State private var pendingAction: BojiDayFilmAction = .close

    func body(content: Content) -> some View {
        content
            .background {
                Color.clear
                    .fullScreenCover(item: $item, onDismiss: {
                        // 短片完全收起之后再让首页去开训练页。
                        let action = pendingAction
                        pendingAction = .close
                        action.post()
                    }) { film in
                        BojiDayFilmView(content: film.content) { action in
                            pendingAction = action
                            var transaction = Transaction()
                            transaction.disablesAnimations = true
                            withTransaction(transaction) { item = nil }
                        }
                        .bojiSheetBackground(.clear)
                        .interactiveDismissDisabled()
                    }
            }
            .bojiOnChange(of: trigger) { _, value in
                guard value else { return }
                trigger = false
                guard item == nil else { return }
                let film = BojiDayFilmItem(content: BojiDayFilmContent.make(
                    store: store,
                    watchPaired: services.watchSync?.isPaired == true,
                    palette: theme
                ))
                // 不要系统的从下往上滑：短片自己从首页上淡入。
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) { item = film }
            }
    }
}

struct BojiDayFilmItem: Identifiable {
    let id = UUID()
    let content: BojiDayFilmContent
}

extension View {
    /// 把 `trigger` 置为 true 播放「薄肌的一天」。
    func bojiDayFilm(trigger: Binding<Bool>) -> some View {
        modifier(BojiDayFilmPresenter(trigger: trigger))
    }
}

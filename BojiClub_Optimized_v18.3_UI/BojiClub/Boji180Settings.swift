import SwiftUI
import UIKit
import CoreMotion

// BUILD180 · Settings：订阅页沉浸式重设计、权限页分组、触感强度设置、致谢与素材授权。
// 只放视图与小组件；购买 / 恢复 / 授权等业务逻辑仍在原文件里，一行没动。

// MARK: - 订阅页：滚动位置

/// 订阅页头图在滚动容器里的 minY（原始值，页面里再减去静止时的基线）。
struct B180ProScrollOffsetKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

// MARK: - 订阅页：沉浸式头图
//
// BUILD182 #13：原来是一段金属圆环的品牌视频（BojiProHero.mov，素材里还带着「Pro」字样，和页面标题重复），和产品本身没关系。
// 现在：四条品牌色带依次从屏幕外划进来，每条带出一个 Pro 能力的真实界面片段（拍照记餐 / 手表记组 / 每日简报 / AI 排课），
// 最后四条带收拢拼成 B 定格。全程约 4.2 秒，只播一次；「减弱动态效果」时直接显示最后一帧。
// 视频文件和播放器已删除（安装包小 3.4 MB）。

private enum B182ProBeat: Int, CaseIterable {
    case meal, watch, report, plan

    var layer: BojiLogoGeometry.Layer {
        switch self {
        case .meal: return .stem
        case .watch: return .cap
        case .report: return .bowl
        case .plan: return .ribbon
        }
    }

    var color: Color {
        switch self {
        case .meal: return Color(red: 0.46, green: 0.50, blue: 0.57)
        case .watch: return Color(red: 0.86, green: 0.89, blue: 0.94)
        case .report: return Color(red: 0.58, green: 0.70, blue: 0.86)
        case .plan: return Color(red: 0.45, green: 0.61, blue: 0.80)
        }
    }

    var title: String {
        switch self {
        case .meal: return "拍照记餐"
        case .watch: return "手表记组"
        case .report: return "每日简报"
        case .plan: return "AI 排课"
        }
    }

    /// 色带划进来的角度（度）。
    var angle: Double {
        switch self {
        case .meal: return -18
        case .watch: return 14
        case .report: return -8
        case .plan: return 22
        }
    }
}

/// 一个能力的界面片段（真实界面的简化版，不是插画）。
private struct B182ProSnippet: View {
    let beat: B182ProBeat

    var body: some View {
        Group {
            switch beat {
            case .meal:
                HStack(spacing: 10) {
                    Circle().fill(Color(red: 0.95, green: 0.72, blue: 0.42))
                        .overlay(Image(systemName: "fork.knife").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white))
                        .frame(width: 38, height: 38)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("鸡胸肉沙拉").font(.system(size: 15, weight: .semibold))
                        Text("486 kcal  蛋白 42 g").font(.system(size: 11).monospacedDigit()).opacity(0.7)
                    }
                }
            case .watch:
                HStack(spacing: 10) {
                    Image(systemName: "applewatch").font(.system(size: 28, weight: .medium))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("卧推  第 3 组").font(.system(size: 15, weight: .semibold))
                        Text("60 kg × 8  ✓ 自动记下").font(.system(size: 11).monospacedDigit()).opacity(0.7)
                    }
                }
            case .report:
                HStack(spacing: 10) {
                    Text("86")
                        .font(.system(size: 28, weight: .semibold, design: .rounded).monospacedDigit())
                    VStack(alignment: .leading, spacing: 2) {
                        Text("今日指数").font(.system(size: 15, weight: .semibold))
                        Text("22:00  推力日，卧推破纪录").font(.system(size: 11)).opacity(0.7)
                    }
                }
            case .plan:
                HStack(spacing: 4) {
                    ForEach(0..<7, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(Color.white.opacity([0, 2, 4].contains(i) ? 0.95 : 0.22))
                            .frame(width: 14, height: 22)
                    }
                    Text("4 周  12 练").font(.system(size: 13, weight: .semibold)).padding(.leading, 6)
                }
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .frame(height: 56)
        .background(Color.black.opacity(0.28), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8))
    }
}

/// 颗粒层：没有任何输入，滚动时不会重画（Equatable + 光栅化一次）。
private struct B182GrainLayer: View, Equatable {
    var body: some View {
        Canvas { context, size in
            let step: CGFloat = 4
            var y: CGFloat = 0
            var row = 0
            while y < size.height {
                var x: CGFloat = row % 2 == 0 ? 0 : step
                while x < size.width {
                    context.fill(Path(CGRect(x: x, y: y, width: 0.8, height: 0.8)), with: .color(.white.opacity(0.035)))
                    x += step * 2
                }
                y += step
                row += 1
            }
        }
        .drawingGroup()
    }
}

/// 黑色舞台 + 四条色带的品牌短片。
/// 下拉时舞台跟着拉长，上滑时背景以 0.45 倍速度滞后（视差），标题同时淡出。
struct B180ProHeroStage: View {
    let headline: String
    let subline: String
    /// 相对静止位置的滚动量：下拉为正，上滑为负。
    let scrollOffset: CGFloat
    var height: CGFloat = 360

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 0…4：第 n 条色带已经划过；4 之后色带收拢成 B。
    @State private var beat: Int = -1
    @State private var assembled = false
    @State private var started = false
    /// 定格后 logo 背后一圈 6 秒一次的呼吸光。
    @State private var breathe = false
    @State private var playTask: Task<Void, Never>?

    var body: some View {
        let pull = max(0, scrollOffset)
        let push = max(0, -scrollOffset)
        let fade = 1 - min(1, push / 200)

        ZStack(alignment: .bottomLeading) {
            Color.clear
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    BojiBrandMark(size: 24, style: .onDark)
                    Text("BOJI CLUB")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .tracking(2.6)
                        .foregroundStyle(Color.white.opacity(0.72))
                    Text("Pro")
                        .font(BojiEditorialFont.englishScript(size: 22))
                        .foregroundStyle(Color.white)
                }
                Text(headline)
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(Color.white)
                    .fixedSize(horizontal: false, vertical: true)
                Text(subline)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.68))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 96)
            .opacity(fade)
            .offset(y: reduceMotion ? 0 : push * 0.25)
        }
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .background(alignment: .bottom) {
            backdrop
                // 多出来的 260 盖住导航栏和状态栏区域；下拉时继续拉长，不露底。
                .frame(height: height + 260 + pull)
                .offset(y: reduceMotion ? 0 : push * 0.45)
        }
        .contentShape(Rectangle())
        // 想再看一次：轻点头图重播。
        .onTapGesture { replay() }
        .onAppear {
            guard !started else { return }
            started = true
            playTask = Task { await play() }
        }
        .onDisappear {
            playTask?.cancel()
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) { breathe = false }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "重播") { replay() }
    }

    private func replay() {
        guard !reduceMotion else { return }
        playTask?.cancel()
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) {
            beat = -1
            assembled = false
            breathe = false
        }
        playTask = Task { await play() }
    }

    /// 0.0 第一条带进来（拍照记餐）→ 0.85 第二条 → 1.7 第三条 → 2.55 第四条 → 3.4 收拢成 B → 4.2 定格。
    @MainActor
    private func play() async {
        if reduceMotion {
            beat = B182ProBeat.allCases.count
            assembled = true
            return
        }
        try? await Task.sleep(for: .milliseconds(250))
        for i in 0..<B182ProBeat.allCases.count {
            withAnimation(.spring(response: 0.62, dampingFraction: 0.84)) { beat = i }
            try? await Task.sleep(for: .milliseconds(850))
            if Task.isCancelled { return }
        }
        withAnimation(.spring(response: 0.7, dampingFraction: 0.8)) {
            beat = B182ProBeat.allCases.count
            assembled = true
        }
        try? await Task.sleep(for: .milliseconds(800))
        guard !Task.isCancelled else { return }
        withAnimation(.easeInOut(duration: 3).repeatForever(autoreverses: true)) { breathe = true }
    }

    private var backdrop: some View {
        ZStack(alignment: .bottom) {
            // 深石墨底 #121417 + 极淡的颗粒（规则点阵，不用随机数，每次渲染一致）。
            Color(red: 0.071, green: 0.078, blue: 0.090)
            B182GrainLayer()
                .equatable()
                .allowsHitTesting(false)
            GeometryReader { geo in
                let w = geo.size.width
                // 舞台区：去掉底部文字区后剩下的上半部分。
                let stageH = max(160, height - 170)
                let stageTop = geo.size.height - height
                ZStack {
                    ForEach(B182ProBeat.allCases, id: \.rawValue) { item in
                        ribbon(item, width: w, stageTop: stageTop, stageH: stageH)
                    }
                    // 最后：四条带收拢成的 B（在舞台正中）。
                    ZStack {
                        ForEach(B182ProBeat.allCases, id: \.rawValue) { item in
                            BojiLogoPiece(layer: item.layer)
                                .fill(item.color)
                                .opacity(assembled ? 1 : 0)
                                .scaleEffect(assembled ? 1 : 1.8)
                                .offset(x: assembled ? 0 : CGFloat(item.rawValue - 2) * 60,
                                        y: assembled ? 0 : CGFloat(item.rawValue % 2 == 0 ? -40 : 40))
                        }
                    }
                    .aspectRatio(BojiLogoGeometry.canvas.width / BojiLogoGeometry.canvas.height, contentMode: .fit)
                    .frame(height: min(130, stageH * 0.62))
                    .position(x: w * 0.72, y: stageTop + stageH * 0.48)
                    .shadow(color: Color(red: 0.58, green: 0.70, blue: 0.86).opacity(assembled ? (breathe ? 0.6 : 0.25) : 0),
                            radius: breathe ? 38 : 22)
                }
            }
            .accessibilityHidden(true)
            // 文字所在的下半部压暗，保证白字清楚。
            LinearGradient(colors: [Color.black.opacity(0), Color.black.opacity(0.62)],
                           startPoint: .center, endPoint: .bottom)
            // 最底部渐隐到页面底色，和下面的会员卡自然衔接。
            LinearGradient(stops: [
                .init(color: Color.appBackground.opacity(0), location: 0),
                .init(color: Color.appBackground.opacity(0.85), location: 0.72),
                .init(color: Color.appBackground, location: 1)
            ], startPoint: .top, endPoint: .bottom)
            .frame(height: 140)
        }
        .clipped()
        .allowsHitTesting(false)
    }

    /// 一条色带：当前这一拍从左边斜着划进来、带着界面片段停在舞台上；下一拍它往右上退开并变细；
    /// 收拢时全部淡出（由 B 接替）。
    @ViewBuilder
    private func ribbon(_ item: B182ProBeat, width w: CGFloat, stageTop: CGFloat, stageH: CGFloat) -> some View {
        // 下拉页面时，退到后面的细线跟着被拉长（橡皮筋）。
        let stretch = 1 + min(0.6, max(0, scrollOffset) / 320)
        let index = item.rawValue
        let state: Int = beat < index ? 0 : (beat == index ? 1 : 2) // 0 未进场 1 当前 2 已过
        let y = stageTop + stageH * (0.22 + 0.18 * CGFloat(index))
        ZStack(alignment: .leading) {
            Capsule()
                .fill(item.color)
                .frame(width: w * 1.6, height: state == 1 ? 74 : 18)
            if state == 1 {
                HStack(spacing: 10) {
                    Text(item.title)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(item == .watch ? Color.black.opacity(0.75) : .white)
                    B182ProSnippet(beat: item)
                }
                .padding(.leading, w * 0.35)
                .transition(.opacity.combined(with: .move(edge: .leading)))
            }
        }
        .frame(width: w * 1.6, alignment: .leading)
        .scaleEffect(x: state == 2 ? stretch : 1, y: 1, anchor: .leading)
        .rotationEffect(.degrees(item.angle * (state == 1 ? 0.35 : 1)))
        .position(x: state == 0 ? -w : (state == 1 ? w * 0.5 + w * 0.3 : w * 1.25), y: y)
        // 收拢成 B 后，四条细线留一点点影子在后面（下拉时会被拉长）。
        .opacity(assembled ? 0.14 : (state == 2 ? 0.35 : 1))
    }
}

// MARK: - 订阅页：会员卡（倾斜高光）

/// 读取手机姿态，换算成 -1…1 的倾斜量（以第一次读数为基准，怎么拿着手机都从居中开始）。
final class B180TiltMotion: ObservableObject {
    @Published var x: Double = 0
    @Published var y: Double = 0
    private let manager = CMMotionManager()
    private var baseRoll: Double?
    private var basePitch: Double?

    func start() {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        baseRoll = nil
        basePitch = nil
        manager.deviceMotionUpdateInterval = 1.0 / 30.0
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let attitude = motion?.attitude else { return }
            if self.baseRoll == nil { self.baseRoll = attitude.roll; self.basePitch = attitude.pitch }
            let roll0 = self.baseRoll ?? attitude.roll
            let pitch0 = self.basePitch ?? attitude.pitch
            let tx = max(-1, min(1, (attitude.roll - roll0) / 0.45))
            let ty = max(-1, min(1, (attitude.pitch - pitch0) / 0.45))
            // 一阶低通，去掉手抖。
            self.x += (tx - self.x) * 0.18
            self.y += (ty - self.y) * 0.18
        }
    }

    func stop() {
        if manager.isDeviceMotionActive { manager.stopDeviceMotionUpdates() }
        x = 0
        y = 0
    }

    deinit {
        manager.stopDeviceMotionUpdates()
    }
}

/// BUILD182 #13：价格卡做成「会员票根」：主票（年度会员 + 大号价格 + 说明 + 四色带细条）和副票（每天约多少钱 · ADMIT ONE）
/// 之间一条打孔虚线，右边缘是票根锯齿。浅色是暖白纸色 + 石板灰字，深色是石墨 + 雾蓝字。去掉了皇冠、彩色胶囊和玻璃高光。
struct B180ProMemberCard: View {
    let price: String
    let isPriceLoaded: Bool
    let dailyPriceText: String?
    let priceAnchorText: String?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme

    private var paper: Color { scheme == .dark ? Color(red: 0.110, green: 0.118, blue: 0.133) : Color(red: 0.969, green: 0.961, blue: 0.941) }
    private var ink: Color { scheme == .dark ? Color(red: 0.71, green: 0.78, blue: 0.88) : Color(red: 0.306, green: 0.333, blue: 0.388) }
    private static let bands: [Color] = [
        Color(red: 0.306, green: 0.333, blue: 0.388), Color(red: 0.831, green: 0.847, blue: 0.875),
        Color(red: 0.706, green: 0.776, blue: 0.878), Color(red: 0.863, green: 0.902, blue: 0.953)
    ]

    /// 「每天不到 ¥0.03」这类文案里拆出金额，副票上大字显示金额。
    private var dailyAmount: String? {
        guard let text = dailyPriceText, let range = text.range(of: #"[¥￥$€£]\s?[0-9.,]+"#, options: .regularExpression) else { return nil }
        return String(text[range]).replacingOccurrences(of: " ", with: "")
    }

    var body: some View {
        HStack(spacing: 0) {
            mainStub
            perforation
            sideStub
        }
        .background(paper)
        .clipShape(B182TicketShape(notchRadius: 9, notchX: 0.73, toothRadius: 3.2))
        .overlay {
            B182TicketShape(notchRadius: 9, notchX: 0.73, toothRadius: 3.2)
                .stroke(ink.opacity(scheme == .dark ? 0.25 : 0.14), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
        .shadow(color: Color.black.opacity(scheme == .dark ? 0.45 : 0.10), radius: 20, y: 10)
        .accessibilityElement(children: .combine)
    }

    private var mainStub: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("ANNUAL MEMBERSHIP")
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .tracking(1.6)
                .foregroundStyle(ink.opacity(0.7))
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(price)
                    .font(.system(size: isPriceLoaded ? 56 : 30, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(ink)
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                    .contentTransition(.numericText())
                if isPriceLoaded {
                    Text("/ 年")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(ink.opacity(0.7))
                }
            }
            .animation(reduceMotion ? nil : .bojiSpring, value: price)
            Text(priceAnchorText ?? "随时可取消，数据归你")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(ink.opacity(0.75))
                .lineLimit(2)
                .minimumScaleFactor(0.8)
            HStack(spacing: 3) {
                ForEach(0..<4, id: \.self) { i in
                    Capsule().fill(Self.bands[i]).frame(height: 4)
                }
            }
            .frame(width: 120)
            .padding(.top, 4)
            .accessibilityHidden(true)
        }
        .padding(.vertical, 20)
        .padding(.leading, 22)
        .padding(.trailing, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var perforation: some View {
        Rectangle()
            .stroke(ink.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
            .frame(width: 1)
            .padding(.vertical, 14)
            .accessibilityHidden(true)
    }

    private var sideStub: some View {
        VStack(spacing: 6) {
            Text("每天约")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(ink.opacity(0.7))
            Text(dailyAmount ?? "—")
                .font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(ink)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Spacer(minLength: 4)
            Text("ADMIT ONE")
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .tracking(1.4)
                .foregroundStyle(ink.opacity(0.55))
                .fixedSize()
                .rotationEffect(.degrees(-90))
                .frame(width: 18, height: 70)
        }
        .padding(.vertical, 18)
        .frame(width: 86)
    }
}

/// 票根轮廓：主票和副票之间上下各一个半圆缺口，右边缘一排小锯齿。
struct B182TicketShape: Shape {
    var notchRadius: CGFloat
    /// 缺口在宽度的哪个位置（0…1）。
    var notchX: CGFloat
    var toothRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let r: CGFloat = 18
        let nx = rect.minX + rect.width * notchX
        let teethTop = rect.minY + r
        let teethBottom = rect.maxY - r
        p.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
        p.addLine(to: CGPoint(x: nx - notchRadius, y: rect.minY))
        p.addArc(center: CGPoint(x: nx, y: rect.minY), radius: notchRadius, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: true)
        p.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        p.addArc(center: CGPoint(x: rect.maxX - r, y: rect.minY + r), radius: r, startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
        // 右边缘锯齿
        var y = teethTop
        let step = toothRadius * 2.6
        while y + step <= teethBottom {
            p.addLine(to: CGPoint(x: rect.maxX, y: y))
            p.addArc(center: CGPoint(x: rect.maxX, y: y + toothRadius), radius: toothRadius, startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: true)
            y += step
        }
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        p.addArc(center: CGPoint(x: rect.maxX - r, y: rect.maxY - r), radius: r, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        p.addLine(to: CGPoint(x: nx + notchRadius, y: rect.maxY))
        p.addArc(center: CGPoint(x: nx, y: rect.maxY), radius: notchRadius, startAngle: .degrees(0), endAngle: .degrees(180), clockwise: true)
        p.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        p.addArc(center: CGPoint(x: rect.minX + r, y: rect.maxY - r), radius: r, startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        p.addArc(center: CGPoint(x: rect.minX + r, y: rect.minY + r), radius: r, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        p.closeSubpath()
        return p
    }
}


// MARK: - 订阅页：购买按钮上掠过的流光

/// 每 3.6 秒一道斜向流光从左扫到右（1.1 秒），其余时间静止；只在可见且没开「减弱动态效果」时运行。
struct B180SheenSweep: View {
    var active: Bool
    var period: Double = 3.6
    var duration: Double = 1.1
    /// BUILD182 #13：最亮处的不透明度（订阅页购买按钮降到一半）。
    var peak: Double = 0.32

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !active)) { context in
            GeometryReader { geo in
                let t = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period)
                let p = min(1, t / duration)
                let w = geo.size.width
                LinearGradient(colors: [Color.white.opacity(0), Color.white.opacity(peak), Color.white.opacity(0)],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: max(40, w * 0.32), height: geo.size.height * 2.2)
                    .rotationEffect(.degrees(20))
                    .position(x: -w * 0.25 + w * 1.5 * CGFloat(p), y: geo.size.height / 2)
                    .opacity(active && t < duration ? 1 : 0)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - 订阅页：会员权益横滑卡片

struct B180ProPerkCarousel: View {
    private struct Perk: Identifiable {
        let id: Int
        let scene: String
        let title: String
        let detail: String
    }

    private let perks: [Perk] = [
        Perk(id: 0, scene: "吃饭的时候", title: "拍一张，就记好", detail: "热量和三大营养素自动估算，你只需要核对。"),
        Perk(id: 1, scene: "练的时候", title: "手表自动数次数", detail: "一组做完点一下确认，组数自动记入。"),
        Perk(id: 2, scene: "每天晚上", title: "日报自动写好", detail: "每晚一页总结，周一再送一份上周复盘。"),
        Perk(id: 3, scene: "不知道练什么", title: "AI 排好一周", detail: "按目标、场地和恢复节奏排课，随时微调。")
    ]
    @State private var current: Int? = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("会员可以")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(BojiColor.textSecondary)
                .padding(.horizontal, 22)

            Group {
                if #available(iOS 17.0, *) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 12) {
                            ForEach(perks) { perk in
                                B180ProPerkCard(index: perk.id, scene: perk.scene, title: perk.title, detail: perk.detail)
                                    .containerRelativeFrame(.horizontal) { length, _ in min(300, length * 0.78) }
                                    .scrollTransition(axis: .horizontal) { content, phase in
                                        content
                                            .scaleEffect(phase.isIdentity ? 1 : 0.94)
                                            .opacity(phase.isIdentity ? 1 : 0.55)
                                    }
                                    .id(perk.id)
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .contentMargins(.horizontal, 18, for: .scrollContent)
                    .scrollTargetBehavior(.viewAligned)
                    .scrollPosition(id: $current)
                    .scrollClipDisabled()
                } else {
                    BojiCardStrip16(selected: $current, spacing: 12, inset: 18) {
                        ForEach(perks) { perk in
                            B180ProPerkCard(index: perk.id, scene: perk.scene, title: perk.title, detail: perk.detail)
                                .frame(width: min(300, UIScreen.main.bounds.width * 0.78))
                                .bojiCardID(perk.id)
                        }
                    }
                }
            }
            .bojiOnChange(of: current) { _, _ in BojiHaptics.selection() }

            HStack(spacing: 6) {
                ForEach(perks) { perk in
                    Capsule()
                        .fill(perk.id == (current ?? 0) ? BojiColor.textPrimary : BojiColor.textTertiary.opacity(0.35))
                        .frame(width: perk.id == (current ?? 0) ? 18 : 6, height: 6)
                }
            }
            .frame(maxWidth: .infinity)
            .animation(.snappy(duration: 0.25), value: current)
            .accessibilityHidden(true)

            Text("无广告，无排行，数据始终属于你")
                .font(.caption2)
                .foregroundStyle(BojiColor.textTertiary)
                .padding(.horizontal, 22)
        }
    }
}

private struct B180ProPerkCard: View {
    let index: Int
    let scene: String
    let title: String
    let detail: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var visible = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !visible || reduceMotion || scenePhase != .active)) { context in
                // 4 秒一个循环；减弱动态效果时直接停在最终画面。
                let t = reduceMotion ? 3.5 : context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 4.0)
                B180ProPerkDemo(index: index, t: t)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 140)
            .background(BojiColor.subtleSurface.opacity(0.8), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(scene)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(BojiColor.textTertiary)
                Text(title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(BojiColor.textSecondary)
                    .lineLimit(2, reservesSpace: true)
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 4)
        }
        .padding(12)
        .clubFloatingGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .accessibilityElement(children: .combine)
    }
}

/// 四段 SwiftUI 自绘的小演示，`t` 为 0…4 秒的循环时间。
private struct B180ProPerkDemo: View {
    let index: Int
    let t: Double

    private func seg(_ a: Double, _ b: Double) -> Double { min(1, max(0, (t - a) / (b - a))) }
    private func ease(_ x: Double) -> Double { 1 - pow(1 - x, 3) }

    var body: some View {
        switch index {
        case 0: meal
        case 1: watch
        case 2: report
        default: plan
        }
    }

    // 拍照 → 扫描线 → 营养数字滚出来
    private var meal: some View {
        let scan = seg(0.2, 1.3)
        let count = ease(seg(1.3, 2.2))
        let chipsIn = seg(1.15, 1.5)
        return HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(BojiColor.cardSurface)
                Image("BojiCutApple")
                    .resizable()
                    .scaledToFit()
                    .frame(height: 58)
                Rectangle()
                    .fill(LinearGradient(colors: [BojiColor.brandAccent.opacity(0), BojiColor.brandAccent.opacity(0.9), BojiColor.brandAccent.opacity(0)],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(height: 2)
                    .offset(y: -40 + 80 * CGFloat(scan))
                    .opacity(scan > 0 && scan < 1 ? 1 : 0)
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(BojiColor.brandAccent.opacity(0.25 + 0.5 * (1 - abs(scan - 0.5) * 2)), lineWidth: 1)
                    .opacity(scan > 0 && scan < 1 ? 1 : 0.35)
            }
            .frame(width: 92, height: 92)

            VStack(alignment: .leading, spacing: 6) {
                macroChip("\(Int(486 * count))", "kcal")
                macroChip("\(Int(32 * count))", "蛋白 g")
                macroChip("\(Int(51 * count))", "碳水 g")
            }
            .opacity(chipsIn)
            .offset(x: 8 * CGFloat(1 - chipsIn))
        }
    }

    private func macroChip(_ value: String, _ unit: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(value)
                .font(.system(size: 15, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(BojiColor.textPrimary)
            Text(unit)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(BojiColor.textSecondary)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(BojiColor.cardSurface, in: Capsule())
    }

    // 手表：圆环推进、次数从 1 数到 10，最后打勾
    private var watch: some View {
        let progress = seg(0.2, 2.6)
        let reps = 1 + Int(9 * progress)
        let done = t >= 2.7
        return HStack(spacing: 16) {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color.black)
                .frame(width: 84, height: 100)
                .overlay {
                    ZStack {
                        Circle()
                            .stroke(Color.white.opacity(0.14), lineWidth: 5)
                        Circle()
                            .trim(from: 0, to: CGFloat(progress))
                            .stroke(BojiColor.emerald, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        if done {
                            Image(systemName: "checkmark")
                                .font(.system(size: 22, weight: .bold))
                                .foregroundStyle(BojiColor.emerald)
                        } else {
                            Text("\(reps)")
                                .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(Color.white)
                        }
                    }
                    .frame(width: 56, height: 56)
                }
            VStack(alignment: .leading, spacing: 4) {
                Text("杠铃卧推")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                Text("60 kg × \(reps)")
                    .font(.system(size: 13, weight: .medium).monospacedDigit())
                    .foregroundStyle(BojiColor.textSecondary)
                Text(done ? "第 3 组已记入" : "识别中…")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(done ? BojiColor.emerald : BojiColor.textTertiary)
            }
        }
    }

    // 日报：三行依次写出，最后盖上「已写好」
    private var report: some View {
        let widths: [CGFloat] = [140, 112, 128]
        let labels = ["训练", "饮食", "恢复"]
        let stamped = t >= 2.3
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("今日日报")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(BojiColor.textPrimary)
                Spacer(minLength: 8)
                Label("已写好", systemImage: "checkmark.seal.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(BojiColor.emerald)
                    .opacity(stamped ? 1 : 0)
                    .scaleEffect(stamped ? 1 : 0.8)
            }
            ForEach(0..<3, id: \.self) { i in
                let p = ease(seg(0.3 + 0.55 * Double(i), 0.85 + 0.55 * Double(i)))
                HStack(spacing: 8) {
                    Text(labels[i])
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(BojiColor.textTertiary)
                        .frame(width: 26, alignment: .leading)
                    Capsule()
                        .fill(BojiColor.textPrimary.opacity(0.16))
                        .frame(width: widths[i] * CGFloat(p), height: 6)
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(14)
        .frame(width: 210)
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // AI 排课：一周七天，推 / 拉 / 腿依次落位
    private var plan: some View {
        let days = ["一", "二", "三", "四", "五", "六", "日"]
        let slots: [Int: (order: Int, label: String)] = [0: (0, "推"), 2: (1, "拉"), 4: (2, "腿")]
        return HStack(spacing: 6) {
            ForEach(0..<7, id: \.self) { i in
                let slot = slots[i]
                let p = slot.map { ease(seg(0.3 + 0.45 * Double($0.order), 0.75 + 0.45 * Double($0.order))) } ?? 0
                VStack(spacing: 6) {
                    Text(days[i])
                        .font(.system(size: 11))
                        .foregroundStyle(BojiColor.textTertiary)
                    ZStack {
                        Circle().fill(Color.primary.opacity(0.06))
                        Circle()
                            .fill(BojiColor.brandAccent.opacity(0.9))
                            .scaleEffect(CGFloat(p))
                        Text(slot?.label ?? "休")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(p > 0.5 ? Color.white : BojiColor.textTertiary)
                    }
                    .frame(width: 30, height: 30)
                }
            }
        }
    }
}

// MARK: - 设置：触感强度

/// 「通知与提醒」页里的触感强度（强 / 标准 / 关），绑定 `BojiHaptics.strengthKey`。
/// 改完立即按新强度震一下示范。
struct B180HapticStrengthCard: View {
    @AppStorage(BojiHaptics.strengthKey) private var strength: Int = 1

    private var caption: String {
        switch strength {
        case 2: return "点按、切换和完成都会更明显"
        case 0: return "已关闭全部触感反馈"
        default: return "适合大多数人的力度"
        }
    }

    var body: some View {
        AppListCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: ListMetrics.iconTitleSpacing) {
                    ClubAIIconTile(symbol: "hand.tap")
                    VStack(alignment: .leading, spacing: 2) {
                        Text("触感反馈")
                            .font(.system(size: ListMetrics.titleFontSize, weight: .regular))
                            .foregroundStyle(BojiColor.textPrimary)
                        Text(caption)
                            .font(.system(size: ListMetrics.subtitleFontSize))
                            .foregroundStyle(BojiColor.textSecondary)
                            .contentTransition(.opacity)
                    }
                    Spacer(minLength: 0)
                }
                BojiGlassSegmentedBar(
                    selection: $strength,
                    options: [(2, "强"), (1, "标准"), (0, "关")],
                    height: 38
                )
            }
            .padding(.horizontal, ListMetrics.horizontalPadding)
            .padding(.vertical, 14)
        }
        .animation(.snappy(duration: 0.2), value: strength)
        .bojiOnChange(of: strength) { _, newValue in
            if newValue > 0 { BojiHaptics.tick() }
        }
        .accessibilityElement(children: .contain)
    }
}

// MARK: - 设置：原生 List 行的分隔线（最后一行不画）

// MARK: - 设置：权限页的线条图标（和「我的」页同一套单色线条，不用实心 / 底块）

struct B180PermissionGroup {
    let title: String
    let kinds: [BojiPermissionKind]
    let footer: String
}

extension BojiPermissionKind {
    var b180LineSymbol: String {
        switch self {
        case .notifications: return "bell"
        case .health: return "heart"
        case .camera: return "camera"
        case .photos: return "photo"
        case .microphone: return "mic"
        case .speech: return "waveform"
        case .location: return "location"
        case .runningMotion: return "figure.run"
        case .motion: return "airpodspro"
        }
    }
}

extension View {
    @ViewBuilder
    func b180SettingsRowDivider(_ show: Bool) -> some View {
        if show {
            self.clubSettingsRowDivider()
        } else {
            self.listRowSeparator(.hidden)
        }
    }
}

// MARK: - 设置：致谢与素材授权

/// 列出 App 里用到的第三方素材、字体与开源库。CC0 素材本不要求署名，这里仍然注明来源。
struct B180CreditsView: View {
    private struct Credit: Identifiable {
        let id: String
        let symbol: String
        let name: String
        let detail: String
        let url: String
    }

    private let assets: [Credit] = [
        Credit(id: "dicebear-thumbs", symbol: "face.smiling", name: "默认头像 DiceBear「Thumbs」",
               detail: "作者 DiceBear，CC0 1.0，已统一改为品牌配色", url: "https://www.dicebear.com/styles/thumbs/"),
        Credit(id: "zcool-kuaile", symbol: "textformat", name: "站酷快乐体 ZCOOL KuaiLe",
               detail: "ZCOOL KuaiLe Project Authors  SIL OFL 1.1", url: "https://github.com/googlefonts/zcool-kuaile")
    ]

    private let libraries: [Credit] = [
        Credit(id: "revenuecat", symbol: "shippingbox", name: "RevenueCat purchases-ios",
               detail: "RevenueCat  MIT License", url: "https://github.com/RevenueCat/purchases-ios"),
        Credit(id: "lottie", symbol: "shippingbox", name: "Lottie for iOS",
               detail: "Airbnb  Apache License 2.0", url: "https://github.com/airbnb/lottie-ios"),
        Credit(id: "motion", symbol: "shippingbox", name: "Motion",
               detail: "Adam Bell  许可证见其开源仓库", url: "https://github.com/b3ll/Motion"),
        Credit(id: "swift-numerics", symbol: "shippingbox", name: "Swift Numerics",
               detail: "Apple  Apache License 2.0", url: "https://github.com/apple/swift-numerics")
    ]

    var body: some View {
        List {
            Section {
                rows(assets)
            } header: {
                Text("素材与字体").textCase(nil)
            } footer: {
                Text("DiceBear 头像为 CC0 公有领域作品，可商用且不要求署名，我们仍在这里注明来源；注明来源不代表作者对本产品的认可。")
            }

            Section {
                rows(libraries)
            } header: {
                Text("开源组件").textCase(nil)
            } footer: {
                Text("感谢以上项目的作者与贡献者。点任意一行可以查看项目主页与完整许可证。")
            }
        }
        .clubSettingsListChrome()
        .listRowSeparator(.hidden)
        .navigationTitle("致谢与素材授权")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func rows(_ items: [Credit]) -> some View {
        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
            Group {
                if let url = URL(string: item.url) {
                    Link(destination: url) {
                        AppListRow(symbol: item.symbol, title: item.name, subtitle: item.detail, showsChevron: false) {
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(BojiColor.textTertiary)
                                .accessibilityHidden(true)
                        }
                    }
                } else {
                    AppListRow(symbol: item.symbol, title: item.name, subtitle: item.detail, showsChevron: false)
                }
            }
            .clubSettingsRowChrome()
            .b180SettingsRowDivider(index < items.count - 1)
            .accessibilityHint("打开项目主页")
        }
    }
}

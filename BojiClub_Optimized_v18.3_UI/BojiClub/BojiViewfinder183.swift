import SwiftUI

// MARK: - BUILD183 #13：公共取景器外观
//
// 分享海报、我的画面、饮食识别三处的相机原来是两套东西（饮食那页是全黑底 + 虚线圆角框 + 三颗半透明黑按钮）。
// 现在共用同一套外观：四角括号 + 三分线、顶部 / 底部的玻璃圆按钮、白色快门环、中心一行淡出提示、模式拨盘。
// 各页面只组合这些零件，相机本身（拍摄、权限、闪光）还是各自原来的实现。

enum BojiViewfinderChrome {
    static let cornerRadius: CGFloat = 30
}

/// 三分线 + 四角取景括号。
struct BojiViewfinderGuides: View {
    var showsThirds = true

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            if showsThirds {
                Path { p in
                    for i in 1...2 {
                        let x = w * CGFloat(i) / 3, y = h * CGFloat(i) / 3
                        p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: h))
                        p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: w, y: y))
                    }
                }
                .stroke(Color.white.opacity(0.22), lineWidth: 0.7)
            }
            Path { p in
                let l: CGFloat = 22, inset: CGFloat = 16
                let corners: [(CGPoint, CGFloat, CGFloat)] = [
                    (CGPoint(x: inset, y: inset), 1, 1), (CGPoint(x: w - inset, y: inset), -1, 1),
                    (CGPoint(x: inset, y: h - inset), 1, -1), (CGPoint(x: w - inset, y: h - inset), -1, -1)
                ]
                for (c, dx, dy) in corners {
                    p.move(to: CGPoint(x: c.x, y: c.y + dy * l)); p.addLine(to: c); p.addLine(to: CGPoint(x: c.x + dx * l, y: c.y))
                }
            }
            .stroke(Color.white.opacity(0.7), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 玻璃圆按钮（取景器上的关闭 / 闪光 / 相册 / 翻转）。
struct BojiViewfinderGlassButton: View {
    let symbol: String
    let label: String
    var size: CGFloat = 44
    var tint: Color = .white
    var caption: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol)
                    .font(.system(size: size > 48 ? 20 : 15, weight: .semibold))
                if let caption {
                    Text(caption).font(.system(size: 9.5, weight: .semibold))
                }
            }
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .contentShape(Circle())
            .b180Control(Circle())
        }
        .buttonStyle(.bojiTap)
        .accessibilityLabel(label)
    }
}

/// 白色快门环：忙的时候中间换成转圈。
struct BojiViewfinderShutter: View {
    var busy = false
    var enabled = true
    var counting = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .strokeBorder(Color.white, lineWidth: 4)
                    .frame(width: 80, height: 80)
                if busy {
                    ProgressView().tint(.white)
                } else {
                    RoundedRectangle(cornerRadius: counting ? 8 : 32, style: .continuous)
                        .fill(counting ? Color(red: 1, green: 0.27, blue: 0.27) : Color.white)
                        .frame(width: counting ? 30 : 64, height: counting ? 30 : 64)
                        .animation(.spring(response: 0.3, dampingFraction: 0.75), value: counting)
                }
            }
            .frame(width: 84, height: 84)
            .contentShape(Circle())
            .opacity(enabled ? 1 : 0.45)
        }
        .buttonStyle(BojiPressableButtonStyle(scale: 0.92, haptic: {}))
        .disabled(!enabled)
    }
}

/// 取景框中心的一行淡字：出现 1 秒后淡出（对准后不挡画面）。
struct BojiViewfinderHint: View {
    let text: String
    @State private var shown = true

    var body: some View {
        Text(text)
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(Color.white.opacity(0.75))
            .shadow(color: .black.opacity(0.35), radius: 6)
            .opacity(shown ? 1 : 0)
            .task(id: text) {
                shown = true
                try? await Task.sleep(for: .seconds(1.6))
                if !Task.isCancelled { withAnimation(.easeOut(duration: 0.6)) { shown = false } }
            }
            .allowsHitTesting(false)
    }
}

/// 和系统相机一样的模式拨盘：选中的白色、其余半透明；左右滑也能切换。
struct BojiViewfinderModeDial<Mode: Hashable>: View {
    let modes: [(Mode, String)]
    @Binding var selection: Mode

    var body: some View {
        HStack(spacing: 22) {
            ForEach(Array(modes.enumerated()), id: \.offset) { _, item in
                let (mode, title) = item
                let on = mode == selection
                Button {
                    guard !on else { return }
                    BojiHaptics.selection()
                    withAnimation(.snappy(duration: 0.25)) { selection = mode }
                } label: {
                    Text(title)
                        .font(.system(size: 13, weight: on ? .bold : .semibold))
                        .tracking(0.6)
                        .foregroundStyle(on ? Color(red: 1, green: 0.84, blue: 0.25) : Color.white.opacity(0.6))
                        .frame(minHeight: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 24).onEnded { value in
            guard let index = modes.firstIndex(where: { $0.0 == selection }) else { return }
            let next = value.translation.width < 0 ? index + 1 : index - 1
            guard modes.indices.contains(next) else { return }
            BojiHaptics.selection()
            withAnimation(.snappy(duration: 0.25)) { selection = modes[next].0 }
        })
    }
}

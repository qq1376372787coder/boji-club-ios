import SwiftUI

// MARK: - BUILD195 饮食页重排（#5 #6 #7 #8 #13）
//
// 原来第一眼是一条输入栏 + 手账横条 + 「今日营养目标」单独一条 + 一张写满公式的热量卡 + 三张「82 / 140 g」，
// 首屏 15 个以上数字，没有一个东西能一眼看懂。现在：
// 1. 顶部是「今天吃得怎么样」：一句人话（「蛋白质还差 32 克，大约一块鸡胸肉」）+ 三个状态胶囊（BUILD197-v13 起在 BojiDietCards197.swift）；
// 2. 饮食手账：一张液态玻璃卡，日期 + 今天的餐食抠图贴纸一行，点开是手账；
// 3. 热量卡只留一个数字 + 一根条 + 一行「已吃 / 预算」，营养目标并进标题右边的小胶囊；
// 4. 记一餐只有一个入口：屏幕底部拇指区的玻璃胶囊（点文字 / 相机，按住说话）。

// MARK: 按住说话 → 编辑页

/// BUILD196-fix 问题7：录音转写不再靠这个全局静态变量串页（曾经有竞态：sheet 未弹出/被拦截时文字会错塞进下一次打开的编辑页）。
/// 转写文本现在通过 `BojiMealCapsule195.onVoice(String)` 回调直接带给调用方；这里只保留给 Siri「meal-voice」这类
/// 不经过胶囊、需要老式「打开编辑页再录音」入口的极少数路径使用，并加了 5 秒过期，避免再被跨页误用。
enum BojiMealVoicePrefill195 {
    private static var pending: String?
    private static var stampedAt: Date?
    static func put(_ text: String) { pending = text; stampedAt = Date() }
    static func take() -> String? {
        defer { pending = nil; stampedAt = nil }
        guard let stampedAt, Date().timeIntervalSince(stampedAt) < 5 else { return nil }
        return pending
    }
}

// MARK: - 饮食手账（一张液态玻璃卡）

struct BojiJournalNotebook195: View {
    let date: Date
    let files: [URL]
    let mealsCount: Int
    let calories: Int
    /// 18:00 以后晚餐还没记时的一行提示。
    var note: String?
    var onCamera: (() -> Void)?
    var onOpen: () -> Void

    @Environment(\.colorScheme) private var scheme

    private var isToday: Bool { ClubDates.calendar.isDateInToday(date) }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: BojiDS3.Radius.card, style: .continuous) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(ClubDates.label(date, format: "d"))
                        .font(.system(size: 34, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(BojiColor.textPrimary)
                    Text(ClubDates.label(date, format: "M月 EEE"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(BojiColor.textSecondary)
                        .fixedSize()
                }
                .frame(minWidth: 52, alignment: .leading)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Image(systemName: "book.closed.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(BojiPalette195.sand)
                        Text("饮食手账")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                    }
                    Text(mealsCount == 0 ? (isToday ? "拍下一餐，它会变成贴纸贴进来" : "暂无记录") : "\(mealsCount) 页  \(calories.formatted()) 千卡")
                        .font(.system(size: 13).monospacedDigit())
                        .foregroundStyle(BojiColor.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(BojiColor.textTertiary)
            }
            stickers
            if let note {
                Label(note, systemImage: "moon.stars")
                    .font(.system(size: 13))
                    .foregroundStyle(BojiColor.textSecondary)
            }
        }
        .padding(16)
        .background {
            shape.fill(LinearGradient(colors: [Color.white.opacity(scheme == .dark ? 0.06 : 0.35), Color.white.opacity(0)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
        }
        .clubGlassEffect(in: shape)
        .overlay { shape.strokeBorder(Color.white.opacity(scheme == .dark ? 0.10 : 0.55), lineWidth: 0.7) }
        .contentShape(shape)
        .onTapGesture {
            BojiHaptics.tick()
            onOpen()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(mealsCount == 0 ? "饮食手账，\(isToday ? "今天" : "这天")还没有记录" : "饮食手账，\(mealsCount) 页，\(calories) 千卡")
        .accessibilityHint("打开手账")
        .accessibilityAddTraits(.isButton)
    }

    /// 今天的餐食抠图贴纸排成一行，轻微错落；空的时候是一个虚线框 + 相机按钮。
    @ViewBuilder private var stickers: some View {
        if files.isEmpty {
            if isToday, let onCamera {
                Button {
                    BojiHaptics.tick()
                    onCamera()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "camera.fill")
                            .font(.system(size: 15, weight: .semibold))
                        Text("拍第一餐")
                            .font(.system(size: 15, weight: .medium))
                    }
                    .foregroundStyle(BojiColor.textPrimary)
                    .frame(maxWidth: .infinity, minHeight: 64)
                    .overlay {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(BojiColor.outline, style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                    }
                }
                .buttonStyle(.bojiTap)
                .accessibilityLabel("拍照记一餐")
            }
        } else {
            HStack(spacing: -8) {
                ForEach(Array(files.prefix(5).enumerated()), id: \.offset) { index, url in
                    BojiMealCutoutThumbView(fileURL: url, size: 64)
                        .rotationEffect(.degrees([-5.0, 4.0, -2.0, 5.0, -3.0][index]))
                        .shadow(color: .black.opacity(scheme == .dark ? 0.35 : 0.12), radius: 4, y: 2)
                        .zIndex(Double(index))
                }
                if mealsCount > files.count {
                    Text("+\(mealsCount - files.count)")
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .foregroundStyle(BojiColor.textSecondary)
                        .padding(.leading, 16)
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, 4)
        }
    }
}

// MARK: - 底部「记一餐」胶囊（拇指区）

/// BUILD196-fix 问题7（根因见 workspace/tmp/analysis/meal_flow.md §3.1）：
/// 原来是 `LongPressGesture(0.35s).sequenced(before: DragGesture)` + 单独的 `onTapGesture` 两套手势挂在同一个
/// 区域上抢指；且没有上滑取消、没有独立录音浮层、松手后固定盲等 0.7 秒再回调。现在改成单一 `DragGesture(minimumDistance: 0)`
/// 状态机：抬手早于 0.3s 且没有上滑 = 点击（文字记一餐）；超过 0.3s 才算「按住说话」；上滑超过 80pt 进入取消态；
/// 松手后不再固定等 0.7s，改为轮询 `speech.isFinishing` 最长 1.8s；转写不足 2 个字只弹 Toast，不打开任何页面。
enum BojiMealVoiceState196: Equatable { case idle, recording, willCancel, finishing }

/// v18：语音记餐条是否已经放进了系统 Tab 栏附件位（iOS 26）。为 true 时饮食页不再自己画浮条。
private struct BojiMealBarInAccessoryKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var bojiMealBarInAccessory: Bool {
        get { self[BojiMealBarInAccessoryKey.self] }
        set { self[BojiMealBarInAccessoryKey.self] = newValue }
    }
}

struct BojiMealCapsule195: View {
    var compact = false
    /// v18：放在 `tabViewBottomAccessory` 里时为 true——外壳的玻璃由系统给，自己不再画底和阴影。
    var inAccessory = false
    let onText: () -> Void
    let onCamera: () -> Void
    /// BUILD196-fix：转写文本直接通过回调带出去，不再借全局静态变量在页面之间倒手。
    /// 注意：参数名特意保持 `onVoice`（类型从 `() -> Void` 改为 `(String) -> Void`），
    /// 这样挂载处仍写 `onVoice: { onRecordMeal("语音") }` 也能通过编译（Swift 允许闭包不使用参数）；
    /// 但要让转写文本真正被上层消费，挂载处（BojiRecordsDashboard.swift:806-817）需要改成
    /// `onVoice: { text in onRecordMeal(text.isEmpty ? "语音" : "语音:\(text)") }`，这一步本次未执行，见改动日志。
    let onVoice: (String) -> Void

    @StateObject private var speech = MealSpeechInput()
    @State private var voiceState: BojiMealVoiceState196 = .idle
    @State private var pressBeganAt: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var holding: Bool { voiceState == .recording || voiceState == .willCancel }

    var body: some View {
        HStack(spacing: 6) {
            if !compact {
                HStack(spacing: 10) {
                    Image(systemName: holding ? "waveform" : "fork.knife")
                        .font(.system(size: 15, weight: .medium))
                        .bojiVariableColor(holding && !reduceMotion)
                        .foregroundStyle(voiceState == .willCancel ? BojiSemantic.danger : BojiColor.textPrimary)
                    Text(capsuleLabel)
                        .font(.system(size: 15, weight: holding ? .semibold : .regular))
                        .foregroundStyle(holding ? BojiColor.textPrimary : BojiColor.textSecondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.leading, 16)
                .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                .contentShape(Rectangle())
                .gesture(holdGesture)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("文字记一餐，按住说话")
                .accessibilityValue(holding ? "录音中" : "")
                .accessibilityAction(named: "语音记一餐") { if voiceState == .idle { beginHold() } }
                .accessibilityAction(named: "取消录音") { if holding { cancelHold(haptic: true) } }
            }
            Button {
                BojiHaptics.tick()
                onCamera()
            } label: {
                Image(systemName: "camera.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .frame(width: inAccessory ? 40 : 46, height: inAccessory ? 40 : 46)
                    .modifier(BojiMealCameraChrome(inAccessory: inAccessory))
            }
            .buttonStyle(.bojiTap)
            .accessibilityLabel("拍照记一餐")
            .accessibilityIdentifier("records_diet_add_meal_button")
        }
        .padding(inAccessory ? 0 : 4)
        .padding(.trailing, inAccessory ? 6 : 0)
        .frame(maxWidth: inAccessory ? .infinity : (compact ? 54 : 360))
        .modifier(BojiMealCapsuleChrome(inAccessory: inAccessory, holding: holding))
        .scaleEffect(holding && !inAccessory ? 1.02 : 1)
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.75), value: compact)
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: voiceState)
        .overlay(alignment: .bottom) {
            // 附件位里空间只有一行，录音浮层会被系统裁掉；那里只靠胶囊里的实时转写和波形图标反馈。
            if voiceState != .idle && !inAccessory {
                BojiVoiceHoldOverlay196(speech: speech, state: voiceState)
                    .offset(y: -66)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                    .allowsHitTesting(false)
            }
        }
    }

    private var capsuleLabel: String {
        switch voiceState {
        case .idle: return "按住说话记一餐"
        case .willCancel: return "松手取消"
        case .finishing: return "整理中…"
        case .recording: return speech.transcript.isEmpty ? "在听，松手结束" : String(speech.transcript.suffix(18))
        }
    }

    /// 单一状态机：抬手时长 < 0.3s 且没有明显上滑，判定为「点击」走文字入口；否则就是一次真正的按住说话。
    private var holdGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if voiceState == .idle { beginHold() }
                guard voiceState == .recording || voiceState == .willCancel else { return }
                let shouldCancel = value.translation.height < -80
                if shouldCancel != (voiceState == .willCancel) {
                    BojiHaptics.selection()
                    voiceState = shouldCancel ? .willCancel : .recording
                }
            }
            .onEnded { value in
                guard voiceState != .idle, voiceState != .finishing else { return }
                let duration = Date().timeIntervalSince(pressBeganAt ?? Date())
                if duration < 0.3 && value.translation.height > -80 {
                    // 抬手很快、也没有上滑：当作一次点击，走文字记一餐，不启动识别、不弹确认卡。
                    cancelHold()
                    BojiHaptics.tick()
                    onText()
                    return
                }
                if voiceState == .willCancel {
                    cancelHold(haptic: true)
                } else {
                    finishHold()
                }
            }
    }

    private func beginHold() {
        pressBeganAt = Date()
        voiceState = .recording
        BojiHaptics.latch()
        Task { await speech.start() }
    }

    private func cancelHold(haptic: Bool = false) {
        speech.stop()
        voiceState = .idle
        pressBeganAt = nil
        if haptic { BojiHaptics.warning() }
    }

    /// 松手发送：不再固定盲等 0.7s，改为等最后一句识别完成（最长 1.8s）；转写少于 2 个字只提示，不弹页。
    private func finishHold() {
        voiceState = .finishing
        speech.finishRecording()
        BojiHaptics.tick()
        Task { @MainActor in
            let deadline = Date().addingTimeInterval(1.8)
            while speech.isFinishing, Date() < deadline {
                try? await Task.sleep(for: .milliseconds(60))
            }
            let text = speech.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            let fallbackMessage = speech.message
            speech.stop()
            voiceState = .idle
            pressBeganAt = nil
            guard text.count >= 2 else {
                BojiToastCenter.shared.show(fallbackMessage ?? "没听清，再说一次", kind: .warning, duration: fallbackMessage == nil ? 2.6 : 4.5)
                return
            }
            onVoice(text)
        }
    }
}

/// v18：浮在页面上时自己画玻璃底；放进系统附件位时什么都不加。
private struct BojiMealCapsuleChrome: ViewModifier {
    let inAccessory: Bool
    let holding: Bool
    func body(content: Content) -> some View {
        if inAccessory {
            content.contentShape(Capsule())
        } else {
            content
                .background {
                    Capsule().fill(BojiColor.cardSurface.opacity(holding ? 0.94 : 0.72))
                }
                .clubFloatingGlass(in: Capsule())
        }
    }
}

private struct BojiMealCameraChrome: ViewModifier {
    let inAccessory: Bool
    func body(content: Content) -> some View {
        if inAccessory {
            content.contentShape(Circle())
        } else {
            content.bojiControlGlass(in: Circle(), interactive: true)
        }
    }
}

/// BUILD196：按住说话的录音浮层——计时、波形（用 `speech.audioLevel` 自绘，不依赖沉浸编辑页里的 B183LiveWaveform）、
/// 实时转写、「松手发送，上滑取消」提示；取消态整体变红并轻微上移+缩小给出明确反馈。
struct BojiVoiceHoldOverlay196: View {
    @ObservedObject var speech: MealSpeechInput
    let state: BojiMealVoiceState196
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var now = Date()

    private var elapsedText: String {
        guard let startedAt = speech.startedAt else { return "00:00" }
        let seconds = max(0, Int(now.timeIntervalSince(startedAt)))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    private var tint: Color { state == .willCancel ? BojiSemantic.danger : BojiColor.textPrimary }

    var body: some View {
        // BUILD197-v9：纤细原生液态玻璃实时转写条，替代挡屏灰白大方盒
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "waveform")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(state == .willCancel ? BojiSemantic.danger : BojiColor.emerald)
                    .bojiVariableColor(state == .recording, repeats: true)
                Text(state == .finishing ? "整理中…" : (state == .willCancel ? "松手取消" : "松手发送  上滑取消"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
                Spacer(minLength: 6)
                Text(elapsedText)
                    .font(.system(size: 13, weight: .medium).monospacedDigit())
                    .foregroundStyle(BojiColor.textTertiary)
            }
            if !speech.transcript.isEmpty {
                Text(speech.transcript)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(BojiColor.textPrimary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("直接说吃了什么，如「午饭一碗米饭一份鸡胸肉」")
                    .font(.system(size: 13))
                    .foregroundStyle(BojiColor.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(width: 312, alignment: .leading)
        .background(BojiColor.cardSurface.opacity(0.88), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .clubFloatingGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .scaleEffect(state == .willCancel ? 0.96 : 1)
        .offset(y: state == .willCancel ? -6 : 0)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("录音中 \(elapsedText)")
        .onReceive(Timer.publish(every: 0.2, on: .main, in: .common).autoconnect()) { value in now = value }
    }

    @ViewBuilder private var waveform: some View {
        if reduceMotion {
            RoundedRectangle(cornerRadius: 2).fill(tint.opacity(0.5)).frame(height: 3)
        } else {
            HStack(spacing: 3) {
                ForEach(0..<24, id: \.self) { index in
                    let phase = Double(index) / 24
                    let wobble = 0.35 + 0.65 * abs(sin(phase * 7 + now.timeIntervalSinceReferenceDate * 6))
                    let height = state == .finishing ? 6 : max(4, CGFloat(min(1, Double(speech.audioLevel) * wobble + 0.08)) * 36)
                    RoundedRectangle(cornerRadius: 2)
                        .fill(tint.opacity(0.85))
                        .frame(width: 3, height: height)
                }
            }
            .frame(height: 36)
            .animation(.easeOut(duration: 0.12), value: speech.audioLevel)
        }
    }
}

/// 竖向滚动方向：往下滑（内容往上走）超过一点就报 true，往上滑报 false。iOS 18 起可用，iOS 17 不做收缩。
struct BojiScrollDirectionReader195: ViewModifier {
    let enabled: Bool
    let onChange: (Bool) -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *), enabled {
            // 按 28pt 粗粒度分桶，避免 120Hz 滑动每像素触发一次 SwiftUI action 回调。
            content.onScrollGeometryChange(for: Int.self, of: { Int(($0.contentOffset.y / 28).rounded()) }) { old, new in
                if new > old, new >= 4 { onChange(true) }
                else if new < old || new <= 2 { onChange(false) }
            }
        } else {
            content
        }
    }
}

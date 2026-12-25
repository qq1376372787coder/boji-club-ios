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
    /// v18.5：当前饮食页选中的日期，供快捷喝水动作联动。
    var date: Date = Date()
    let onText: () -> Void
    let onCamera: () -> Void
    /// BUILD196-fix：转写文本直接通过回调带出去，不再借全局静态变量在页面之间倒手。
    let onVoice: (String) -> Void
    /// v18.5：长按饮水快捷钮（或非今日轻点）打开当日饮水明细半屏。
    var onOpenWater: (() -> Void)? = nil

    @EnvironmentObject private var store: AppStore
    @StateObject private var speech = MealSpeechInput()
    @State private var voiceState: BojiMealVoiceState196 = .idle
    @State private var pressBeganAt: Date?
    @State private var holdStartTask: Task<Void, Never>?
    @State private var lastWaterTap = Date.distantPast
    @State private var waterPulse = false
    @State private var waterRippleScale: CGFloat = 0.45
    @State private var waterRippleOpacity: Double = 0
    @State private var recentWaterMl: Int? = nil
    @State private var recentWaterGoalHit = false
    @State private var waterFeedbackTask: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme

    private var holding: Bool { voiceState == .recording || voiceState == .willCancel }
    private var isVoiceActive: Bool { voiceState != .idle }

    var body: some View {
        let schedule = DietSchedule218(store.state.days)
        let plan = schedule.plan(date)
        let waterTotal = store.log(for: date).diet218?.total ?? 0

        HStack(spacing: 6) {
            if !compact {
                ZStack(alignment: .leading) {
                    // 方案 1A：去冗余统计，只留直觉动作——左「轻点打字 / 按住说话」、中「极简 +杯量 喝水钮」、右「相机」。
                    // 录音时仅淡出而不卸载，保证 DragGesture 不断裂。
                    HStack(spacing: 6) {
                        mealInputSegment
                            .opacity(isVoiceActive ? 0 : 1)
                            .gesture(holdGesture)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("记一餐，轻点文字输入，按住说话语音记餐")
                            .accessibilityValue(holding ? "录音中" : "")
                            .accessibilityAction(named: "文字记一餐") { onText() }
                            .accessibilityAction(named: "语音记一餐") { if voiceState == .idle { beginHold() } }
                            .accessibilityAction(named: "取消录音") { if holding { cancelHold(haptic: true) } }

                        waterQuickButton(plan: plan, total: waterTotal)
                            .opacity(isVoiceActive ? 0 : 1)
                            .allowsHitTesting(!isVoiceActive)
                    }

                    if isVoiceActive {
                        HStack(spacing: 10) {
                            Image(systemName: "waveform")
                                .font(.system(size: 15, weight: .medium))
                                .bojiVariableColor(holding && !reduceMotion)
                                .foregroundStyle(voiceState == .willCancel ? BojiSemantic.danger : BojiColor.emerald)
                            Text(capsuleLabel)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(voiceState == .willCancel ? BojiSemantic.danger : BojiColor.textPrimary)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.leading, 14)
                        .frame(maxWidth: .infinity, minHeight: inAccessory ? 42 : 48, alignment: .leading)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity)
            }

            Button {
                BojiHaptics.tick()
                onCamera()
            } label: {
                Image(systemName: "camera.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .frame(width: inAccessory ? 38 : 44, height: inAccessory ? 38 : 44)
                    .modifier(BojiMealCameraChrome(inAccessory: inAccessory))
            }
            .buttonStyle(.bojiTap)
            .disabled(isVoiceActive)
            .opacity(isVoiceActive ? 0.35 : 1)
            .contextMenu {
                Button { onCamera() } label: { Label("拍照记一餐", systemImage: "camera.fill") }
                Button { onText() } label: { Label("文字记一餐", systemImage: "keyboard") }
                Button { onVoice("") } label: { Label("语音记一餐", systemImage: "mic.fill") }
                if let onOpenWater {
                    let isToday = ClubDates.calendar.isDateInToday(date)
                    Button { onOpenWater() } label: { Label(isToday ? "今日饮水明细" : "当日饮水明细", systemImage: "drop.fill") }
                }
            }
            .accessibilityLabel("拍照记一餐")
            .accessibilityHint("长按可选择文字记餐、语音记餐或查看饮水明细")
            .accessibilityIdentifier("records_diet_add_meal_button")
        }
        .padding(inAccessory ? 0 : 4)
        .padding(.trailing, inAccessory ? 6 : 0)
        .frame(maxWidth: inAccessory ? .infinity : (compact ? 54 : 368))
        .modifier(BojiMealCapsuleChrome(inAccessory: inAccessory, holding: holding))
        .scaleEffect(holding && !inAccessory ? 1.02 : 1)
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.75), value: compact)
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: voiceState)
        .onDisappear {
            holdStartTask?.cancel()
            holdStartTask = nil
            waterFeedbackTask?.cancel()
            waterFeedbackTask = nil
            if voiceState != .idle { cancelHold() }
        }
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

    private var mealInputSegment: some View {
        HStack(spacing: 8) {
            Image(systemName: "mic.fill")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(BojiColor.textPrimary)
            Text("点此打字，或按住说话")
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(BojiColor.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Spacer(minLength: 0)
        }
        .padding(.leading, inAccessory ? 14 : 16)
        .padding(.trailing, 2)
        .frame(maxWidth: .infinity, minHeight: inAccessory ? 42 : 48, alignment: .leading)
        .contentShape(Rectangle())
    }

    private static let waterQuickPresets: [(ml: Int, title: String, symbol: String)] = [
        (150, "一小口 150 ml", "drop"),
        (250, "标准杯 250 ml", "drop.fill"),
        (350, "大水杯 350 ml", "drop.circle"),
        (500, "运动瓶 500 ml", "drop.circle.fill")
    ]

    private func waterQuickButton(plan: DietPlan218, total: Int) -> some View {
        let isToday = ClubDates.calendar.isDateInToday(date) && !ClubDates.isFuture(date)
        let referenceGoal = plan.goal > 0 ? plan.goal : 2000
        let progress = min(1.0, max(0.0, Double(total) / Double(max(1, referenceGoal))))
        let reached = plan.goal > 0 && total >= plan.goal
        let ringTint = (recentWaterGoalHit || reached) ? BojiColor.emerald : BojiColor.timerAccent
        let pillFillTint = recentWaterGoalHit ? BojiColor.emerald : BojiColor.timerAccentSoft

        return Menu {
            if isToday {
                Section("选择杯量立刻记录（并设为默认）") {
                    ForEach(Self.waterQuickPresets, id: \.ml) { preset in
                        Button {
                            logWater(ml: preset.ml, plan: plan, rememberDefault: true)
                        } label: {
                            if plan.cup == preset.ml {
                                Label(preset.title + "（当前）", systemImage: "checkmark")
                            } else {
                                Label(preset.title, systemImage: preset.symbol)
                            }
                        }
                    }
                }
                Divider()
            }
            if let onOpenWater {
                Button {
                    BojiHaptics.tick()
                    onOpenWater()
                } label: {
                    Label(isToday ? "自定义容量与今日明细" : "查看或补记当日饮水", systemImage: "list.bullet.rectangle")
                }
            }
        } label: {
            ZStack {
                if !reduceMotion && waterRippleOpacity > 0.01 {
                    Circle()
                        .fill(pillFillTint.opacity(waterRippleOpacity))
                        .frame(width: 28, height: 28)
                        .scaleEffect(waterRippleScale)
                        .allowsHitTesting(false)
                }

                HStack(spacing: 5) {
                    // 始终保留蓝色水滴图标（达标时外环变绿 + 右下角微徽章），一眼认出是饮水按钮
                    ZStack {
                        Circle()
                            .stroke(ringTint.opacity(scheme == .dark ? 0.28 : 0.20), lineWidth: 1.8)
                        if total > 0 {
                            Circle()
                                .trim(from: 0, to: progress)
                                .stroke(ringTint, style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                                .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.76), value: total)
                        }
                        Image(systemName: recentWaterGoalHit ? "checkmark" : "drop.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(recentWaterGoalHit ? BojiColor.emerald : BojiColor.timerAccent)
                            .scaleEffect(waterPulse ? 1.32 : 1.0)
                            .rotationEffect(.degrees(waterPulse ? -10 : 0))
                    }
                    .frame(width: 22, height: 22)
                    .overlay(alignment: .bottomTrailing) {
                        if reached && !recentWaterGoalHit {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(BojiColor.emerald)
                                .background(Circle().fill(scheme == .dark ? Color.black : Color.white).padding(1))
                                .scaleEffect(0.82)
                                .offset(x: 3, y: 3)
                                .accessibilityHidden(true)
                        }
                    }

                    if let logged = recentWaterMl {
                        Text(recentWaterGoalHit ? "已达标" : "+\(logged)")
                            .font(.system(size: 13, weight: .bold).monospacedDigit())
                            .foregroundStyle(recentWaterGoalHit ? BojiColor.emerald : BojiColor.timerAccent)
                            .contentTransition(.numericText())
                            .fixedSize()
                    } else if isToday {
                        HStack(alignment: .firstTextBaseline, spacing: 1) {
                            Text("+\(plan.cup)")
                                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                                .foregroundStyle(BojiColor.textPrimary)
                                .contentTransition(.numericText())
                            Text("ml")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(BojiColor.textSecondary)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(BojiColor.textTertiary)
                                .scaleEffect(0.68)
                                .padding(.leading, 1)
                        }
                        .fixedSize()
                    } else {
                        Text("饮水")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                            .fixedSize()
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: inAccessory ? 34 : 36)
            }
            .background(pillFillTint.opacity(scheme == .dark ? (waterPulse ? 0.30 : 0.18) : (waterPulse ? 0.22 : 0.11)), in: Capsule())
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(pillFillTint.opacity(scheme == .dark ? 0.32 : 0.24), lineWidth: 0.6)
                    .allowsHitTesting(false)
            )
            .scaleEffect(waterPulse ? 1.07 : 1.0)
            .padding(.vertical, 4)
            .contentShape(Capsule())
        } primaryAction: {
            logWater(ml: plan.cup, plan: plan, rememberDefault: false)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel({
            let dayPrefix = ClubDates.calendar.isDateInToday(date) ? "今日" : "当日"
            return total > 0
                ? "\(dayPrefix)已饮水 \(total) 毫升" + (plan.goal > 0 ? "，目标 \(plan.goal) 毫升" : "")
                : "快捷记饮水，\(dayPrefix)暂未记录"
        }())
        .accessibilityHint("轻点快速加 \(plan.cup) 毫升，长按切换杯量或查看明细")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: "查看饮水明细") { onOpenWater?() }
    }

    private func logWater(ml: Int, plan: DietPlan218, rememberDefault: Bool) {
        let isToday = ClubDates.calendar.isDateInToday(date) && !ClubDates.isFuture(date)
        guard isToday, let owner = store.editingAccountID else {
            BojiHaptics.tick()
            onOpenWater?()
            return
        }
        let now = Date()
        guard abs(now.timeIntervalSince(lastWaterTap)) > 0.38 else { return }
        lastWaterTap = now
        let previousTotal = store.log(for: date).diet218?.total ?? 0
        let cup = Water218(ml: ml, time: now)
        if store.recordWater218(cup, on: date, owner: owner) {
            if rememberDefault && ml != plan.cup {
                _ = store.updateDefaultWaterCup218(ml, owner: owner)
            }
            let newTotal = store.log(for: date).diet218?.total ?? (previousTotal + ml)
            let justReached = plan.goal > 0 && previousTotal < plan.goal && newTotal >= plan.goal
            BojiHaptics.waterDrop(reachedGoal: justReached)

            waterFeedbackTask?.cancel()
            withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.56)) {
                recentWaterMl = ml
                recentWaterGoalHit = justReached
                waterPulse = !reduceMotion
            }
            if !reduceMotion {
                waterRippleScale = 0.45
                waterRippleOpacity = 0.48
                withAnimation(.easeOut(duration: 0.46)) {
                    waterRippleScale = 2.8
                    waterRippleOpacity = 0
                }
            }
            waterFeedbackTask = Task { @MainActor in
                if !reduceMotion {
                    try? await Task.sleep(for: .milliseconds(210))
                    guard !Task.isCancelled else { return }
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.72)) {
                        waterPulse = false
                    }
                }
                try? await Task.sleep(for: .milliseconds(820))
                guard !Task.isCancelled else { return }
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
                    recentWaterMl = nil
                    recentWaterGoalHit = false
                }
            }

            let targetText = plan.goal > 0 ? "今日 \(newTotal) / \(plan.goal) ml" : "今日共 \(newTotal) ml"
            let day = date
            BojiToastCenter.shared.show(
                justReached ? "饮水达标！+\(ml) ml" : "已记饮水 +\(ml) ml",
                detail: rememberDefault && ml != plan.cup ? "\(targetText)，默认已切至 \(ml) ml" : targetText,
                kind: .success,
                duration: 3.0,
                actionTitle: "撤销",
                action: { [weak store] in
                    Task { @MainActor in
                        guard let store else { return }
                        var removed = cup
                        removed.deleted = true
                        if store.recordWater218(removed, on: day, owner: owner, replacing: cup) {
                            BojiHaptics.selection()
                        }
                    }
                }
            )
        } else {
            BojiToastCenter.shared.show(store.message ?? "记录饮水失败，请重试", kind: .warning)
        }
    }

    private var capsuleLabel: String {
        switch voiceState {
        case .idle: return "点此打字，或按住说话"
        case .willCancel: return "松手取消"
        case .finishing: return "整理中…"
        case .recording: return speech.transcript.isEmpty ? "在听，松手结束" : String(speech.transcript.suffix(18))
        }
    }

    /// 单一状态机：按下不足 0.28s 抬手 = 轻点走文字记一餐（不启动麦克风）；按住满 0.28s 进入实时语音记餐，上滑取消。
    private var holdGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if pressBeganAt == nil && voiceState == .idle {
                    pressBeganAt = Date()
                    holdStartTask?.cancel()
                    holdStartTask = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(280))
                        guard !Task.isCancelled, pressBeganAt != nil, voiceState == .idle else { return }
                        beginHold()
                    }
                }
                guard voiceState == .recording || voiceState == .willCancel else { return }
                let shouldCancel = value.translation.height < -80
                if shouldCancel != (voiceState == .willCancel) {
                    BojiHaptics.selection()
                    voiceState = shouldCancel ? .willCancel : .recording
                }
            }
            .onEnded { value in
                holdStartTask?.cancel()
                holdStartTask = nil
                if voiceState == .idle {
                    pressBeganAt = nil
                    if abs(value.translation.width) < 28 && abs(value.translation.height) < 28 {
                        BojiHaptics.tick()
                        onText()
                    }
                    return
                }
                guard voiceState != .finishing else { return }
                if voiceState == .willCancel {
                    cancelHold(haptic: true)
                } else {
                    finishHold()
                }
            }
    }

    private func beginHold() {
        voiceState = .recording
        BojiHaptics.latch()
        Task { await speech.start() }
    }

    private func cancelHold(haptic: Bool = false) {
        holdStartTask?.cancel()
        holdStartTask = nil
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

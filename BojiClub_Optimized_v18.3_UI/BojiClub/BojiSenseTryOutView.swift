import SwiftUI

/// 「体验一下」：经 WCSession 驱动手表真实 IMU 计次，不写训练记录。
struct BojiSenseTryOutView: View {
    @EnvironmentObject private var watchSync: BojiWatchSyncService
    @EnvironmentObject private var flywheel: BojiIMUFlywheelStore
    @Environment(\.dismiss) private var dismiss

    @State private var selectedExercise = "哑铃弯举"
    @State private var targetReps = 10
    @State private var phase: Phase = .select
    @State private var sessionID = UUID()
    @State private var liveReps = 0
    @State private var countdown: Int?
    @State private var resultReps: Int?
    @State private var resultConfidence: Double?
    @State private var resultDuration: Int?
    @State private var resultTemplate: BojiQ1PersonalTemplate?
    @State private var correctedReps = 10
    @State private var errorMessage: String?
    @State private var waitTask: Task<Void, Never>?

    private let repOptions = [5, 8, 10, 12]
    private let exercises = ["哑铃弯举", "哑铃推肩", "杠铃卧推", "高位下拉", "坐姿划船", "深蹲", "俯卧撑"]

    private enum Phase {
        case select, waiting, active, result
    }

    var body: some View {
        ZStack {
            if phase == .result {
                // 结果页用普通页面底色承载 Club AI 玻璃卡。
                BojiColor.pageBackground.ignoresSafeArea()
            } else {
                immersiveBackground
            }

            Group {
                switch phase {
                case .select: selectionView
                case .waiting, .active: liveView
                case .result: resultView
                }
            }
        }
        .navigationTitle("\(BojiQ1ModelIdentity.shortTitle) 动作校准")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbarColorScheme(navBarColorScheme, for: .navigationBar)
        .bojiOnChange(of: watchSync.tryOutMessage) { _, _ in
            handleIncoming()
        }
        .onDisappear {
            waitTask?.cancel()
            if phase == .waiting || phase == .active {
                watchSync.cancelTryOut(id: sessionID)
            }
        }
    }

    /// 导航栏配色：沉浸页用深色（白字），结果页跟随系统（黑字）。
    private var navBarColorScheme: ColorScheme? {
        phase == .result ? nil : .dark
    }

    /// BOJI Q1.0 校准舞台底色：单色曜石黑 + 品牌雾蓝极克制径向光晕，与全局苹果原生视觉语言一致。
    private var immersiveBackground: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.06, green: 0.08, blue: 0.12),
                    Color(red: 0.09, green: 0.12, blue: 0.18),
                    Color(red: 0.05, green: 0.06, blue: 0.09)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            RadialGradient(
                colors: [BojiColor.timerAccent.opacity(0.28), Color.clear],
                center: .top,
                startRadius: 20,
                endRadius: 360
            )
        }
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea()
    }

    private var selectionView: some View {
        ScrollView {
            VStack(spacing: BojiSpace.showcase) {
                tryOutHeader
                exerciseCards
                repPicker
                if let errorMessage {
                    errorBanner(errorMessage)
                }
                startButton
                skipButton
            }
            .padding(.horizontal, BojiSpace.cardInset)
            .padding(.top, BojiSpace.showcase)
            .padding(.bottom, BojiSpace.showcase)
        }
        .scrollIndicators(.hidden)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var tryOutHeader: some View {
        VStack(spacing: BojiSpace.general) {
            ZStack {
                Circle()
                    .fill(BojiColor.timerAccent.opacity(0.2))
                    .frame(width: 68, height: 68)
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(BojiColor.timerAccent)
            }
            Text("校准 \(BojiQ1ModelIdentity.shortTitle) 发力指纹")
                .font(.title2.weight(.bold))
                .foregroundStyle(.white)
            Text("戴好 Apple Watch 选一个常用动作做 1 组，\(BojiQ1ModelIdentity.shortTitle) 会记住你的手腕朝向与发力节奏，之后训练更准。")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.84))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var exerciseCards: some View {
        VStack(spacing: BojiSpace.general) {
            ForEach(exercises, id: \.self) { name in
                Button {
                    selectedExercise = name
                    BojiHaptics.tick()
                } label: {
                    HStack(spacing: BojiSpace.general) {
                        Text(name)
                            .font(.title3.weight(.bold))
                            .foregroundStyle(.white)
                        Spacer(minLength: BojiSpace.tight)
                        Image(systemName: selectedExercise == name ? "checkmark.circle.fill" : "circle")
                            .font(.title2)
                            .foregroundStyle(selectedExercise == name ? .white : .white.opacity(0.7))
                    }
                    .padding(.horizontal, BojiSpace.cardInset)
                    .padding(.vertical, BojiSpace.general)
                    .frame(maxWidth: .infinity)
                    .background(
                        Color.white.opacity(0.16),
                        in: RoundedRectangle(cornerRadius: 22, style: .continuous)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .strokeBorder(
                                selectedExercise == name ? Color.white.opacity(0.9) : Color.white.opacity(0.35),
                                lineWidth: selectedExercise == name ? 2 : 1
                            )
                    }
                }
                .buttonStyle(.bojiTap)
                .accessibilityAddTraits(selectedExercise == name ? .isSelected : [])
            }
        }
    }

    private var repPicker: some View {
        VStack(spacing: BojiSpace.general) {
            Text("做几个")
                .font(.headline)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: BojiSpace.tightRow) {
                ForEach(repOptions, id: \.self) { count in
                    Button {
                        targetReps = count
                    } label: {
                        Text("\(count)")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(targetReps == count ? Color.black.opacity(0.85) : Color.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, BojiSpace.general)
                            .background(
                                targetReps == count ? Color.white : Color.white.opacity(0.18),
                                in: Capsule()
                            )
                            .overlay {
                                if targetReps != count {
                                    Capsule().strokeBorder(Color.white.opacity(0.45), lineWidth: 1)
                                }
                            }
                    }
                    .buttonStyle(.bojiTap)
                    .accessibilityAddTraits(targetReps == count ? .isSelected : [])
                    .accessibilityLabel("\(count) 次")
                }
            }
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: BojiSpace.tightRow) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
            Text(message)
                .font(.caption)
                .foregroundStyle(.white)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(BojiSpace.general)
        .background(
            Color.white.opacity(0.16),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
    }

    private var startButton: some View {
        Button {
            startTryOut()
        } label: {
            Text("开始")
                .font(.headline)
                .foregroundStyle(Color.black.opacity(0.85))
                .frame(maxWidth: .infinity)
                .padding(.vertical, BojiSpace.general + 4)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.bojiTap)
    }

    private var skipButton: some View {
        Button {
            dismiss()
        } label: {
            Text("跳过")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, BojiSpace.general)
                .background(Color.white.opacity(0.16), in: Capsule())
                .overlay {
                    Capsule().strokeBorder(Color.white.opacity(0.5), lineWidth: 1)
                }
        }
        .buttonStyle(.bojiTap)
    }

    private var liveView: some View {
        VStack(spacing: 24) {
            Spacer()
            if let countdown, countdown > 0 {
                // 和训前 3-2-1 用同一个舞台，只是没有进度来源，所以圆环保持整圈。
                BojiCountdownStage(
                    value: countdown,
                    isGo: false,
                    ringProgress: 1.0,
                    ripple: false,
                    subtitle: "请看手表倒计时…",
                    diameter: 168,
                    showsBackdrop: false
                )
            } else {
                Text("\(liveReps)")
                    .font(.system(size: 72, weight: .black, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                Text("目标 \(targetReps) 次  \(selectedExercise)")
                    .foregroundStyle(.white.opacity(0.9))
                if liveReps == 0 {
                    Text("做满 2 次后自动锁定计次")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.68))
                }
                ProgressView(value: Double(liveReps), total: Double(max(1, targetReps)))
                    .tint(.white)
                    .padding(.horizontal, 40)
            }
            Spacer()
            Button {
                waitTask?.cancel()
                watchSync.cancelTryOut(id: sessionID)
                phase = .select
            } label: {
                Text("退出体验")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, BojiSpace.showcase)
                    .padding(.vertical, BojiSpace.general)
                    .background(Color.white.opacity(0.16), in: Capsule())
                    .overlay {
                        Capsule().strokeBorder(Color.white.opacity(0.5), lineWidth: 1)
                    }
            }
            .buttonStyle(.bojiTap)
            .padding(.bottom, 32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var resultView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                BojiGlassCard {
                    Text(resultHeadline)
                        .font(.title3.weight(.bold))
                    if let duration = resultDuration {
                        Text("用时 \(duration) 秒  把握度：\(confidenceLabel)")
                            .font(.subheadline)
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    ClubAISectionHeader(title: "核对次数")
                    BojiGlassCard {
                        Stepper("实际 \(correctedReps) 次", value: $correctedReps, in: 1...60)
                        ClubAIRowDivider()
                        Button {
                            finishFeedback(correct: true)
                        } label: {
                            ClubInlineActionLabel(title: "数对了", symbol: "checkmark")
                        }
                        .buttonStyle(.bojiTap)
                        ClubAIRowDivider()
                        Button {
                            finishFeedback(correct: false)
                        } label: {
                            ClubInlineActionLabel(title: "数错了，按上面次数提交", symbol: "arrow.counterclockwise")
                        }
                        .buttonStyle(.bojiTap)
                    }
                }

                BojiGlassCard {
                    Button {
                        phase = .select
                        errorMessage = nil
                    } label: {
                        ClubInlineActionLabel(title: "再试一次", symbol: "arrow.clockwise")
                    }
                    .buttonStyle(.bojiTap)
                    ClubAIRowDivider()
                    Button {
                        dismiss()
                    } label: {
                        ClubInlineActionLabel(title: "完成", symbol: "checkmark")
                    }
                    .buttonStyle(.bojiTap)
                }
            }
            .padding(16)
        }
        .background(Color.appBackground.ignoresSafeArea())
    }

    private var resultHeadline: String {
        if let reps = resultReps {
            return "识别到 \(reps) 次"
        }
        return "没数清楚，请对照实际次数"
    }

    private var confidenceLabel: String {
        guard let c = resultConfidence else { return "一般" }
        if c >= 0.75 { return "高" }
        if c >= 0.55 { return "中" }
        return "低"
    }

    private func startTryOut() {
        errorMessage = nil
        guard watchSync.isPaired, watchSync.isWatchAppInstalled else {
            errorMessage = "请先安装并打开手表上的 App"
            return
        }
        guard watchSync.isReachable else {
            errorMessage = "请先打开手表上的 App，保持两机靠近"
            return
        }

        sessionID = UUID()
        liveReps = 0
        countdown = 3
        phase = .waiting
        let family = BojiMotionFamily.infer(
            exerciseName: selectedExercise,
            muscle: selectedExercise.contains("划船") ? "背" : (selectedExercise.contains("蹲") ? "腿" : "胸"),
            isCardio: false
        )
        let ok = watchSync.sendTryOutRequest(
            id: sessionID,
            exerciseName: selectedExercise,
            family: family,
            targetReps: targetReps
        )
        guard ok else {
            phase = .select
            errorMessage = "手表暂时连不上，请打开手表 App 再试"
            return
        }

        waitTask?.cancel()
        waitTask = Task {
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled else { return }
            if phase == .waiting {
                errorMessage = "手表没有响应，请确认手表 App 已打开"
                phase = .select
            }
        }
    }

    private func handleIncoming() {
        guard let msg = watchSync.tryOutMessage, msg.id == sessionID else { return }
        switch msg.stage {
        case .countdown:
            phase = .waiting
            countdown = msg.countdownValue
            waitTask?.cancel()
        case .active:
            phase = .active
            countdown = nil
            liveReps = msg.detectedReps ?? liveReps
            waitTask?.cancel()
        case .result:
            phase = .result
            resultReps = msg.detectedReps
            correctedReps = msg.detectedReps ?? targetReps
            resultConfidence = msg.confidence
            resultDuration = msg.durationSeconds
            resultTemplate = msg.learnedTemplate
            waitTask?.cancel()
            BojiHaptics.success()
        case .failed:
            phase = .select
            errorMessage = failureCopy(msg.failureReason)
            waitTask?.cancel()
        case .cancelled:
            phase = .select
            waitTask?.cancel()
        case .request:
            break
        }
    }

    private func failureCopy(_ reason: String?) -> String {
        switch reason {
        case "motion_not_detected": return "没检测到动作，试试抬高手腕或调整戴法"
        case "not_reachable": return "手表连不上，请打开手表 App"
        case "permission": return "请在手表授予运动与健康权限"
        default: return "体验失败，请稍后再试"
        }
    }

    private func finishFeedback(correct: Bool) {
        let detected = resultReps
        let confirmed = correct ? (detected ?? correctedReps) : correctedReps
        let exKey = BojiSenseExerciseKey.make(libraryID: nil, name: selectedExercise)
        let existing = BojiQ1PersonalTemplateStore.shared.template(forKey: exKey)
        if var tpl = resultTemplate ?? existing {
            if let det = detected, det > 0, det != confirmed {
                let factor = det > confirmed ? 1.08 : 0.92
                tpl.prominenceCalibration = max(0.65, min(1.45, tpl.prominenceCalibration * factor))
            }
            if let dur = resultDuration, dur > 0, confirmed > 0 {
                let measuredCycle = max(0.55, min(7.5, Double(dur) / Double(confirmed)))
                tpl.medianCycleSeconds = (measuredCycle * 100).rounded() / 100
                tpl.minCycleSeconds = max(0.45, (measuredCycle * 0.50 * 100).rounded() / 100)
                tpl.maxCycleSeconds = min(8.5, (measuredCycle * 2.25 * 100).rounded() / 100)
            }
            tpl.updatedAt = Date()
            BojiQ1PersonalTemplateStore.shared.upsert(tpl)
            BojiSenseQualityCenter.shared.notifyQ1TemplateChanged()
            BojiToastCenter.shared.show("\(BojiQ1ModelIdentity.shortTitle) 已写入个人发力指纹", detail: "\(selectedExercise) 已学 \(tpl.sampleCount) 组")
        }
        if flywheel.collectionEnabled {
            flywheel.appendTryOutLabel(
                exerciseName: selectedExercise,
                family: BojiMotionFamily.infer(
                    exerciseName: selectedExercise,
                    muscle: selectedExercise.contains("划船") || selectedExercise.contains("下拉") ? "背" : (selectedExercise.contains("蹲") ? "腿" : "胸"),
                    isCardio: false
                ),
                detectedReps: detected,
                confirmedReps: confirmed
            )
        }
        dismiss()
    }
}

import SwiftUI
import UIKit
import CoreHaptics

// MARK: - BUILD178f #12：突破个人纪录的仪式感（参考 Hevy：记组时破纪录 → 连续强震 + 撒花；保存后完成页展示本场所有新纪录）

/// 一次新纪录。
struct BojiPREvent: Identifiable, Equatable {
    enum Kind: String { case weight, estimated1RM, reps }
    let id = UUID()
    let exerciseName: String
    let kind: Kind
    let weight: Double
    let reps: Int
    /// 之前这一项的最佳值（重量 kg / 估算 1RM kg / 次数）。
    let previous: Double
    let value: Double
    let setID: UUID
    var isUnilateral: Bool = false

    var title: String {
        switch kind {
        case .weight: return "重量新纪录"
        case .estimated1RM: return "力量新纪录"
        case .reps: return "次数新纪录"
        }
    }
    var setText: String {
        let prefix = isUnilateral ? "单侧 " : ""
        return weight > 0 ? "\(prefix)\(Self.kg(weight)) kg × \(reps)" : "\(prefix)自重 × \(reps)"
    }
    var gainText: String {
        switch kind {
        case .weight: return "比之前最重 +\(Self.kg(value - previous)) kg"
        case .estimated1RM: return "估算 1RM \(Self.kg(value)) kg（+\(Self.kg(value - previous))）"
        case .reps: return "比之前最多 +\(Int((value - previous).rounded())) 次"
        }
    }
    static func kg(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(0...2))) }
}

enum BojiPersonalRecords {
    /// Epley 公式；超过 12 次时误差很大，按 12 次封顶。
    static func e1rm(weight: Double, reps: Int) -> Double {
        guard weight > 0, reps > 0 else { return 0 }
        return reps == 1 ? weight : weight * (1 + Double(min(reps, 12)) / 30)
    }

    static func sameMovement(_ a: Exercise, _ b: Exercise) -> Bool {
        if let id = a.libraryID, !id.isEmpty, let other = b.libraryID, !other.isEmpty { return id == other }
        if let id = a.customExerciseID, let other = b.customExerciseID { return id == other }
        return a.displayName == b.displayName
    }

    private static func countable(_ set: TrainingSet) -> Bool {
        set.validCompletion && !set.isTimedOrCardio && set.setKind != .warmup
    }

    struct Baseline {
        var sets: [TrainingSet] = []
        var maxWeight: Double { sets.map(\.effectiveWeight).max() ?? 0 }
        var maxE1RM: Double { sets.map { BojiPersonalRecords.e1rm(weight: $0.effectiveWeight, reps: $0.effectiveReps) }.max() ?? 0 }
        func maxReps(atLeast weight: Double) -> Int? {
            let pool = sets.filter { $0.effectiveWeight + 0.001 >= weight }
            return pool.isEmpty ? nil : pool.map(\.effectiveReps).max()
        }
    }

    /// 之前所有日期里同一动作的正式组（不含热身、计时、有氧）。
    static func baseline(state: SavedState, exercise: Exercise, before dateKey: String) -> Baseline {
        var result = Baseline()
        for (key, log) in state.days where key < dateKey {
            // BUILD181：PR 基线原来用 log.exercises，包含未保存 / 已取消场次的组。
            // 用户勾了组触发庆祝但没点保存时，第二天这条不存在的记录会进入「最好成绩」，
            // 与统计页、趋势页（都用 confirmedTraining）对不上。统一改用已确认场次。
            for ex in log.confirmedTraining.exercises where sameMovement(ex, exercise) {
                result.sets += ex.sets.filter(countable)
            }
        }
        return result
    }

    /// 判断刚完成的一组是不是新纪录。基线 = 以前所有日期 + 今天已经完成的其他组（同一个重量做 5 组只庆祝第一组）。
    /// 以前从没练过这个动作时不算纪录（第一次做什么都是「最好」，庆祝就不值钱了）。
    static func evaluate(state: SavedState, date: Date, exerciseID: UUID, setID: UUID) -> BojiPREvent? {
        let key = ClubDates.key(date)
        guard let day = state.days[key],
              let exercise = day.exercises.first(where: { $0.id == exerciseID }),
              !exercise.isCardioExercise,
              exercise.loadMode != .assisted,
              let set = exercise.sets.first(where: { $0.id == setID }), countable(set) else { return nil }
        var base = baseline(state: state, exercise: exercise, before: key)
        guard !base.sets.isEmpty else { return nil }
        for ex in day.exercises where sameMovement(ex, exercise) {
            base.sets += ex.sets.filter { $0.id != setID && countable($0) }
        }
        return classify(set, base: base, name: exercise.displayName, isUnilateral: exercise.effectiveUnilateral)
    }

    private static func classify(_ set: TrainingSet, base: Baseline, name: String, isUnilateral: Bool = false) -> BojiPREvent? {
        let w = set.effectiveWeight
        let r = set.effectiveReps
        if w > 0 {
            if w > base.maxWeight + 0.001 {
                return BojiPREvent(exerciseName: name, kind: .weight, weight: w, reps: r, previous: base.maxWeight, value: w, setID: set.id, isUnilateral: isUnilateral)
            }
            let value = e1rm(weight: w, reps: r)
            if value > base.maxE1RM + 0.5 {
                return BojiPREvent(exerciseName: name, kind: .estimated1RM, weight: w, reps: r, previous: base.maxE1RM, value: value, setID: set.id, isUnilateral: isUnilateral)
            }
            if let reps = base.maxReps(atLeast: w), r > reps {
                return BojiPREvent(exerciseName: name, kind: .reps, weight: w, reps: r, previous: Double(reps), value: Double(r), setID: set.id, isUnilateral: isUnilateral)
            }
            return nil
        }
        let bodyweight = base.sets.filter { $0.effectiveWeight <= 0 }
        guard let best = bodyweight.map(\.effectiveReps).max(), r > best else { return nil }
        return BojiPREvent(exerciseName: name, kind: .reps, weight: 0, reps: r, previous: Double(best), value: Double(r), setID: set.id, isUnilateral: isUnilateral)
    }

    /// 完成页用：这一场每个动作里最亮眼的一项新纪录（和以前的日期比，不和本场其他组比）。
    static func sessionRecords(state: SavedState, date: Date, sessionID: UUID?) -> [BojiPREvent] {
        let key = ClubDates.key(date)
        guard let day = state.days[key] else { return [] }
        let exercises = day.exercises.filter { sessionID == nil || $0.workoutSessionID == sessionID || $0.workoutSessionID == nil }
        var result: [BojiPREvent] = []
        for exercise in exercises where !exercise.isCardioExercise && exercise.loadMode != .assisted {
            let base = baseline(state: state, exercise: exercise, before: key)
            guard !base.sets.isEmpty else { continue }
            let candidates = exercise.sets.filter(countable).compactMap { classify($0, base: base, name: exercise.displayName, isUnilateral: exercise.effectiveUnilateral) }
            let order: [BojiPREvent.Kind] = [.weight, .estimated1RM, .reps]
            if let best = candidates.min(by: { lhs, rhs in
                let l = order.firstIndex(of: lhs.kind) ?? 9, r = order.firstIndex(of: rhs.kind) ?? 9
                return l == r ? (lhs.value - lhs.previous) > (rhs.value - rhs.previous) : l < r
            }) {
                result.append(best)
            }
        }
        return result
    }
}

// MARK: 震动

/// 「疯狂震动」：先一串由弱到强的连击，再一记重锤 + 余震。不支持 Core Haptics 的机型退回 UIKit 震动。
@MainActor
enum BojiCelebrationHaptics {
    private static var engine: CHHapticEngine?

    /// BUILD187 #8：结束训练的「收官」震动：重重一下，接着三下渐弱，约 0.9 秒。
    static func finish() {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics, BojiHaptics.strength > 0 else { BojiHaptics.heavyDrop(); return }
        do {
            if engine == nil { engine = try CHHapticEngine(); engine?.isAutoShutdownEnabled = true }
            try engine?.start()
            var events: [CHHapticEvent] = [
                CHHapticEvent(eventType: .hapticTransient, parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: 1.0),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.55)
                ], relativeTime: 0),
                CHHapticEvent(eventType: .hapticContinuous, parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.5),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.2)
                ], relativeTime: 0.01, duration: 0.16)
            ]
            for (i, level) in [0.62, 0.42, 0.26].enumerated() {
                events.append(CHHapticEvent(eventType: .hapticTransient, parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: Float(level)),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.75)
                ], relativeTime: 0.34 + Double(i) * 0.19))
            }
            let player = try engine?.makePlayer(with: try CHHapticPattern(events: events, parameters: []))
            try player?.start(atTime: 0)
        } catch {
            BojiHaptics.heavyDrop()
        }
    }

    static func recordBreak(big: Bool = true) {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics, BojiHaptics.strength > 0 else { BojiHaptics.success(); return }
        do {
            if engine == nil { engine = try CHHapticEngine(); engine?.isAutoShutdownEnabled = true }
            try engine?.start()
            var events: [CHHapticEvent] = []
            let taps = big ? 10 : 5
            for i in 0..<taps {
                let progress = Float(i) / Float(max(1, taps - 1))
                events.append(CHHapticEvent(eventType: .hapticTransient, parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.35 + 0.6 * progress),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.5 + 0.4 * progress)
                ], relativeTime: Double(i) * 0.055))
            }
            let boom = Double(taps) * 0.055 + 0.05
            events.append(CHHapticEvent(eventType: .hapticTransient, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 1.0),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 1.0)
            ], relativeTime: boom))
            events.append(CHHapticEvent(eventType: .hapticContinuous, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.8),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.3)
            ], relativeTime: boom + 0.02, duration: big ? 0.45 : 0.25))
            for j in 0..<3 {
                events.append(CHHapticEvent(eventType: .hapticTransient, parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.7 - Float(j) * 0.2),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.6)
                ], relativeTime: boom + 0.55 + Double(j) * 0.12))
            }
            let player = try engine?.makePlayer(with: try CHHapticPattern(events: events, parameters: []))
            try player?.start(atTime: 0)
        } catch {
            BojiHaptics.success()
        }
    }
}

// MARK: 全局庆祝层（独立窗口，训练页是全屏也能盖在最上面，不挡操作）
//
// BUILD196 #4：原来是全屏变暗 + 金色渐变奖杯 + 140 片彩虹彩纸，完成训练再来 220 片礼炮。
// 现在：破纪录那一组行内出现一枚墨色「PR」，顶部浮一条玻璃提示（2.4 秒，可上划关掉），触感一次；
// 完成训练不再放彩纸，由完成页的「灵动岛打印训练小票」接住这一刻。

/// 刚刚破纪录的组（记录页行内显示「PR」徽标用）。
@MainActor
final class BojiPRMarks196: ObservableObject {
    static let shared = BojiPRMarks196()
    @Published private(set) var setIDs: Set<UUID> = []
    func mark(_ id: UUID) { setIDs.insert(id) }
    func contains(_ id: UUID) -> Bool { setIDs.contains(id) }
}

/// 行内的「PR」徽标：金色微光胶囊，破纪录瞬间弹性弹出。
struct BojiPRInlineBadge196: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false
    var body: some View {
        Text("PR")
            .font(.system(size: 11, weight: .bold, design: .rounded))
            .foregroundStyle(BojiColor.prOnAccent)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                LinearGradient(
                    colors: [BojiColor.prGoldLight, BojiColor.prGoldDeep],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: Capsule()
            )
            .scaleEffect(shown || reduceMotion ? 1 : 0.35)
            .opacity(shown || reduceMotion ? 1 : 0)
            .onAppear { withAnimation(.spring(duration: 0.4, bounce: 0.5)) { shown = true } }
            .accessibilityLabel("个人纪录")
    }
}

/// v11 #21：轻量金色星芒粒子层（高帧率 Canvas，纯装饰且不拦截操作，遵守系统减弱动态效果）。
struct BojiPRSparkleBurst: View {
    let particleCount: Int
    let originY: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var startDate = Date()
    @State private var finished = false

    private struct Particle {
        let angle: Double
        let speed: Double
        let size: CGFloat
        let tint: Color
        let spin: Double
        let isCapsule: Bool
    }

    private let particles: [Particle]

    init(particleCount: Int = 28, originY: CGFloat = 68) {
        self.particleCount = particleCount
        self.originY = originY
        let palette: [Color] = [
            BojiColor.prGoldLight,
            BojiColor.prGoldDeep,
            BojiColor.emerald,
            BojiColor.prGoldSoft,
            BojiColor.prOnAccent.opacity(0.92)
        ]
        var list: [Particle] = []
        for i in 0..<particleCount {
            let frac = Double(i) / Double(max(1, particleCount))
            let spread = -Double.pi * 0.12 + Double.pi * 1.24 * frac
            let jitter = Double((i * 37) % 19 - 9) * 0.03
            list.append(Particle(
                angle: spread + jitter,
                speed: 95 + Double((i * 53) % 130),
                size: CGFloat(4.5 + Double((i * 29) % 5)),
                tint: palette[i % palette.count],
                spin: Double((i * 41) % 360) * .pi / 180,
                isCapsule: i % 2 == 0
            ))
        }
        self.particles = list
    }

    var body: some View {
        if reduceMotion || finished {
            EmptyView()
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: scenePhase != .active)) { context in
                let elapsed = max(0, context.date.timeIntervalSince(startDate))
                Canvas { ctx, size in
                    guard elapsed < 1.9 else { return }
                    let t = elapsed
                    let alpha = max(0, 1.0 - max(0, (t - 0.85) / 1.0))
                    let cx = size.width / 2
                    let cy = originY
                    for p in particles {
                        let dx = cos(p.angle) * p.speed * t
                        let dy = sin(p.angle) * p.speed * 0.65 * t + 165 * t * t
                        let x = cx + dx
                        let y = cy + dy
                        var sub = ctx
                        sub.opacity = alpha
                        sub.translateBy(x: x, y: y)
                        sub.rotate(by: .radians(p.spin + t * 5.2))
                        if p.isCapsule {
                            let rect = CGRect(x: -p.size * 0.9, y: -p.size * 0.38, width: p.size * 1.8, height: p.size * 0.76)
                            sub.fill(Path(roundedRect: rect, cornerRadius: p.size * 0.35), with: .color(p.tint))
                        } else {
                            let rect = CGRect(x: -p.size * 0.5, y: -p.size * 0.5, width: p.size, height: p.size)
                            sub.fill(Path(ellipseIn: rect), with: .color(p.tint))
                        }
                    }
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .task {
                try? await Task.sleep(for: .seconds(2.0))
                finished = true
            }
        }
    }
}

/// 顶部玻璃提示条：「新纪录 · 卧推 62.5 kg × 8」+「比上次 +2.5 kg」，附轻量金色星芒与真实上划收起。
struct BojiPRToast196: View {
    let event: BojiPREvent
    var onDismiss: (() -> Void)? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false
    @State private var dragY: CGFloat = 0

    var body: some View {
        ZStack(alignment: .top) {
            BojiPRSparkleBurst(particleCount: 24, originY: 64)
            VStack {
                HStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [BojiColor.prGoldLight, BojiColor.prGoldDeep],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 36, height: 36)
                        Image(systemName: "trophy.fill")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(BojiColor.prOnAccent)
                    }
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text("突破新纪录  \(event.exerciseName)")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(BojiColor.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                        Text("\(event.setText)   \(event.gainText)")
                            .font(.system(size: 13, weight: .medium).monospacedDigit())
                            .foregroundStyle(BojiColor.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, 10)
                .padding(.trailing, 18)
                .padding(.vertical, 10)
                .bojiControlGlass(in: Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(BojiColor.prGoldDeep.opacity(0.45), lineWidth: 1)
                )
                .shadow(color: BojiColor.textPrimary.opacity(0.10), radius: 14, y: 6)
                .padding(.horizontal, 16)
                .offset(y: (shown || reduceMotion ? 0 : -96) + min(0, dragY))
                .opacity(shown ? 1 : 0)
                .gesture(
                    DragGesture(minimumDistance: 8)
                        .onChanged { value in
                            if value.translation.height < 0 { dragY = value.translation.height }
                        }
                        .onEnded { value in
                            if value.translation.height < -24 {
                                withAnimation(.easeOut(duration: 0.2)) { shown = false }
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { onDismiss?() }
                            } else {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { dragY = 0 }
                            }
                        }
                )
                Spacer()
            }
            .padding(.top, 8)
        }
        .onAppear {
            withAnimation(.spring(duration: 0.45, bounce: 0.28)) { shown = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.8) {
                withAnimation(.easeIn(duration: 0.28)) { shown = false }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// v11 #21：完成页本场破纪录庆祝层（轻量金色粒子礼花 + 顶部荣誉横幅，不遮挡操作）。
struct BojiSessionPRCelebrationOverlay: View {
    let records: [BojiPREvent]
    var onDismiss: (() -> Void)? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    var body: some View {
        ZStack(alignment: .top) {
            BojiPRSparkleBurst(particleCount: 44, originY: 110)
            VStack {
                HStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [BojiColor.prGoldLight, BojiColor.prGoldDeep],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 38, height: 38)
                        Image(systemName: "crown.fill")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(BojiColor.prOnAccent)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("本场突破 \(records.count) 项个人纪录")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(BojiColor.textPrimary)
                        if let first = records.first {
                            Text(records.count == 1 ? "\(first.exerciseName) \(first.setText)  \(first.gainText)" : "\(first.exerciseName) 等 \(records.count) 个动作刷新最好成绩")
                                .font(.system(size: 13, weight: .medium).monospacedDigit())
                                .foregroundStyle(BojiColor.textSecondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, 11)
                .padding(.trailing, 18)
                .padding(.vertical, 11)
                .background {
                    BojiBrandMosaicStage(mode: .celebration, transparentBase: true, compact: true)
                        .opacity(0.45)
                        .clipShape(Capsule())
                }
                .bojiControlGlass(in: Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(BojiColor.prGoldDeep.opacity(0.55), lineWidth: 1)
                )
                .shadow(color: BojiColor.textPrimary.opacity(0.12), radius: 16, y: 7)
                .padding(.horizontal, 16)
                .scaleEffect(shown || reduceMotion ? 1 : 0.88)
                .offset(y: shown || reduceMotion ? 0 : -80)
                .opacity(shown ? 1 : 0)
                .onTapGesture {
                    withAnimation(.easeOut(duration: 0.2)) { shown = false }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { onDismiss?() }
                }
                Spacer()
            }
            .padding(.top, 10)
        }
        .onAppear {
            withAnimation(.spring(duration: 0.5, bounce: 0.3)) { shown = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.8) {
                withAnimation(.easeIn(duration: 0.3)) { shown = false }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

@MainActor
final class BojiPRCenter {
    static let shared = BojiPRCenter()
    private var window: UIWindow?
    private var celebrated: Set<UUID> = []
    private var dismissWork: DispatchWorkItem?

    /// 记组时破纪录。同一组反复勾选只庆祝一次，触发 Core Haptics 连击震动与金色星芒提示。
    func celebrate(_ event: BojiPREvent) {
        guard celebrated.insert(event.setID).inserted else { return }
        BojiPRMarks196.shared.mark(event.setID)
        BojiCelebrationHaptics.recordBreak(big: false)
        present(
            BojiPRToast196(event: event) { [weak self] in self?.hideOverlay() },
            duration: 3.3,
            interactiveTopHeight: 112
        )
    }

    /// 完成页破纪录庆祝：触发完整连击强震 + 顶部礼花荣誉横幅。
    func celebrateSession(_ events: [BojiPREvent]) {
        guard !events.isEmpty else { return }
        BojiCelebrationHaptics.recordBreak(big: true)
        present(
            BojiSessionPRCelebrationOverlay(records: events) { [weak self] in self?.hideOverlay() },
            duration: 3.4,
            interactiveTopHeight: 120
        )
    }

    /// 确认结束训练 / 解锁勋章：只给一组「一重三轻」的触感。
    func celebrateFinish(accent: Color) {
        BojiCelebrationHaptics.finish()
    }

    private func hideOverlay() {
        dismissWork?.cancel()
        dismissWork = nil
        window?.isHidden = true
        window = nil
    }

    private func present<V: View>(_ view: V, duration: TimeInterval, interactiveTopHeight: CGFloat = 0) {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }) else { return }
        dismissWork?.cancel()
        window?.isHidden = true
        let host = UIHostingController(rootView: view)
        host.view.backgroundColor = .clear
        let overlay = BojiPassthroughWindow(windowScene: scene)
        overlay.interactiveTopHeight = interactiveTopHeight
        overlay.windowLevel = .alert + 1
        overlay.backgroundColor = .clear
        overlay.rootViewController = host
        overlay.isHidden = false
        window = overlay
        let work = DispatchWorkItem { [weak self] in
            self?.window?.isHidden = true
            self?.window = nil
        }
        dismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }
}

/// 仅顶部横幅区域响应上划/点按收起，其余屏幕区域完全穿透触摸：庆祝时照样能继续记组、点休息。
final class BojiPassthroughWindow: UIWindow {
    var interactiveTopHeight: CGFloat = 0
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard interactiveTopHeight > 0, point.y <= safeAreaInsets.top + interactiveTopHeight else { return nil }
        return super.hitTest(point, with: event)
    }
}

// MARK: 完成页「本场新纪录」卡片

struct BojiSessionRecordsCard: View {
    let records: [BojiPREvent]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var revealed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [BojiColor.prGoldLight, BojiColor.prGoldDeep],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 30, height: 30)
                    Image(systemName: "trophy.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(BojiColor.prOnAccent)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("本场 \(records.count) 项个人纪录")
                        .font(.headline)
                        .foregroundStyle(BojiColor.textPrimary)
                    Text("和你以前所有训练比，热身组不算")
                        .font(.footnote)
                        .foregroundStyle(BojiColor.textSecondary)
                }
            }
            .padding(.bottom, 10)
            ForEach(Array(records.enumerated()), id: \.element.id) { index, record in
                HStack(alignment: .center, spacing: 12) {
                    Text("PR")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(BojiColor.prOnAccent)
                        .padding(.horizontal, 7).padding(.vertical, 2.5)
                        .background(
                            LinearGradient(
                                colors: [BojiColor.prGoldLight, BojiColor.prGoldDeep],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            in: Capsule()
                        )
                    VStack(alignment: .leading, spacing: 1) {
                        Text(record.exerciseName)
                            .font(.body)
                            .foregroundStyle(BojiColor.textPrimary)
                            .lineLimit(1)
                        Text(record.gainText)
                            .font(.footnote)
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                    Spacer(minLength: 6)
                    Text(record.setText)
                        .font(.system(.body, design: .rounded).weight(.semibold).monospacedDigit())
                        .foregroundStyle(BojiColor.textPrimary)
                }
                .frame(minHeight: 52)
                .opacity(revealed || reduceMotion ? 1 : 0)
                .offset(y: revealed || reduceMotion ? 0 : 8)
                .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.82).delay(Double(index) * 0.06), value: revealed)
                .overlay(alignment: .bottom) {
                    if index < records.count - 1 { ListRowHairline() }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .bojiDS3Card()
        .onAppear { revealed = true }
    }
}

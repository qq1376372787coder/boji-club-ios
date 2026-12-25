import SwiftUI
import UIKit
import MapKit
import CoreLocation
import HealthKit

// MARK: - 为耗能评级 (Apple Fitness 风格 RPE 努力程度 1-10 阶梯评级抽屉)

/// #13：耗能评级配色随档位变化（与 Apple 健身一致的四档：轻松→适中→吃力→极限），不再永远是绿色。
enum BojiEffortPalette {
    /// 抽屉背景渐变（深色，保证白字可读）。
    static func background(_ score: Int) -> [Color] {
        switch score {
        case ...2: return [Color(red: 0.07, green: 0.20, blue: 0.27), Color(red: 0.04, green: 0.12, blue: 0.17)]   // 蓝：极轻松
        case 3...5: return [Color(red: 0.08, green: 0.22, blue: 0.17), Color(red: 0.04, green: 0.13, blue: 0.10)]  // 绿：轻松/适中
        case 6...7: return [Color(red: 0.27, green: 0.20, blue: 0.05), Color(red: 0.16, green: 0.11, blue: 0.03)]  // 琥珀：较吃力
        case 8...9: return [Color(red: 0.30, green: 0.12, blue: 0.05), Color(red: 0.18, green: 0.07, blue: 0.03)]  // 橙：很吃力
        default:    return [Color(red: 0.32, green: 0.06, blue: 0.09), Color(red: 0.19, green: 0.03, blue: 0.05)]  // 红：极限
        }
    }
    /// 强调色：按钮、阶梯条、卡片底色。
    static func accent(_ score: Int) -> Color {
        switch score {
        case ...2: return Color(red: 0.30, green: 0.72, blue: 0.95)
        case 3...5: return Color(red: 0.22, green: 0.85, blue: 0.58)
        case 6...7: return Color(red: 0.98, green: 0.77, blue: 0.22)
        case 8...9: return Color(red: 0.99, green: 0.55, blue: 0.20)
        default:    return Color(red: 0.98, green: 0.30, blue: 0.32)
        }
    }
}

struct BojiWorkoutEffortRatingSheet: View {
    let workoutTitle: String
    @Binding var currentRating: Int?
    var onSave: (Int) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var selectedScore: Int = 7
    @State private var dragLocationX: CGFloat? = nil

    private let effortLabels: [Int: String] = [
        1: "极轻松", 2: "极轻微",
        3: "轻松", 4: "轻度用力",
        5: "适中发力", 6: "中度偏上",
        7: "较吃力", 8: "很吃力",
        9: "极度吃力", 10: "极限突破"
    ]

    var body: some View {
        ZStack {
            LinearGradient(
                colors: BojiEffortPalette.background(selectedScore),
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
            .animation(.easeInOut(duration: 0.35), value: selectedScore)

            VStack(spacing: 18) {
                // Header
                VStack(spacing: 6) {
                    Text("为本场训练耗能评级")
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Text(workoutTitle)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.75))
                        .lineLimit(1)
                }
                .padding(.top, 36)

                // 4 级阶梯条形指示器 (对标 Apple Fitness 原生 4 块阶梯与 2+3+2+3=10 刻度)
                GeometryReader { geo in
                    let totalWidth = geo.size.width
                    let stepCount = 4
                    let spacing: CGFloat = 10
                    let stepWidth = (totalWidth - spacing * CGFloat(stepCount - 1)) / CGFloat(stepCount)

                    let stepScores: [[Int]] = [
                        [1, 2],
                        [3, 4, 5],
                        [6, 7],
                        [8, 9, 10]
                    ]

                    HStack(alignment: .bottom, spacing: spacing) {
                        ForEach(0..<stepCount, id: \.self) { stepIndex in
                            let stepHeight: CGFloat = 62 + CGFloat(stepIndex) * 36
                            let scores = stepScores[stepIndex]
                            let containsSelected = scores.contains(selectedScore)

                            ZStack(alignment: .bottom) {
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .fill(containsSelected ? Color.white.opacity(0.20) : Color.white.opacity(0.10))
                                    .frame(width: stepWidth, height: stepHeight)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                                            .stroke(containsSelected ? Color.white.opacity(0.35) : Color.clear, lineWidth: 1.5)
                                    )

                                HStack(spacing: 0) {
                                    ForEach(scores, id: \.self) { sc in
                                        pointSlot(score: sc, stepWidth: stepWidth / CGFloat(scores.count))
                                    }
                                }
                                .padding(.bottom, 14)
                            }
                            .contentShape(Rectangle())
                            .onTapGesture {
                                let midIndex = scores.count / 2
                                updateScore(scores[midIndex])
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                let clampedX = max(0, min(totalWidth - 1, value.location.x))
                                let ratio = clampedX / totalWidth
                                let score = max(1, min(10, Int(ratio * 10.0) + 1))
                                if score != selectedScore {
                                    updateScore(score)
                                }
                            }
                    )
                }
                .frame(height: 185)
                .padding(.horizontal, 20)

                // 底部动态提示胶囊
                HStack(spacing: 8) {
                    Image(systemName: "hand.tap.fill")
                        .font(.footnote)
                    Text("\(selectedScore)  \(effortLabels[selectedScore] ?? "")  拖动或点按阶梯，选这次练得有多累")
                        .font(.subheadline.weight(.medium))
                }
                .foregroundStyle(.white.opacity(0.92))
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .background(Color.white.opacity(0.16), in: Capsule())

                Spacer(minLength: 10)

                // 确定按钮
                Button {
                    BojiHaptics.success()
                    onSave(selectedScore)
                    dismiss()
                } label: {
                    Text("保存评级")
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(Color.black.opacity(0.82))
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(BojiEffortPalette.accent(selectedScore), in: Capsule())
                        .animation(.easeInOut(duration: 0.3), value: selectedScore)
                }
                .buttonStyle(.bojiTap)
                .padding(.horizontal, 24)
                .padding(.bottom, 36)
            }
        }
        .presentationDetents([.height(500), .medium])
        .presentationDragIndicator(.visible)
        .onAppear {
            if let current = currentRating, current >= 1, current <= 10 {
                selectedScore = current
            }
        }
    }

    private func updateScore(_ score: Int) {
        if selectedScore != score {
            BojiHaptics.tick()
            withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) {
                selectedScore = score
            }
        }
    }

    @ViewBuilder
    private func pointSlot(score: Int, stepWidth: CGFloat) -> some View {
        let isSelected = selectedScore == score
        ZStack {
            if isSelected {
                Circle()
                    .fill(Color.white)
                    .frame(width: 22, height: 22)
                    .shadow(color: .black.opacity(0.35), radius: 4, y: 2)
            } else {
                Circle()
                    .fill(Color.white.opacity(0.45))
                    .frame(width: 5, height: 5)
            }
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .onTapGesture {
            updateScore(score)
        }
    }
}

// MARK: - Apple 健身级双环形动态进度指示器

struct AppleFitnessDualRingsView: View {
    let outerProgress: Double // 完成度百分比 (0.0 ... 1.0)
    let innerProgress: Double // 时长或容量比例 (0.0 ... 1.0)
    var size: CGFloat = 110

    var body: some View {
        ZStack {
            // Outer Ring Background
            Circle()
                .stroke(Color.primary.opacity(0.08), lineWidth: 12)
                .frame(width: size, height: size)

            // Outer Ring Progress
            Circle()
                .trim(from: 0, to: max(0.02, min(1.0, outerProgress)))
                .stroke(
                    AngularGradient(
                        colors: [Color(red: 0.16, green: 0.84, blue: 0.53), Color(red: 0.12, green: 0.72, blue: 0.88), Color(red: 0.16, green: 0.84, blue: 0.53)],
                        center: .center
                    ),
                    style: StrokeStyle(lineWidth: 12, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .frame(width: size, height: size)

            // Inner Ring Background
            Circle()
                .stroke(Color.primary.opacity(0.08), lineWidth: 10)
                .frame(width: size - 30, height: size - 30)

            // Inner Ring Progress
            Circle()
                .trim(from: 0, to: max(0.02, min(1.0, innerProgress)))
                .stroke(
                    AngularGradient(
                        colors: [Color(red: 0.52, green: 0.55, blue: 0.60), Color(red: 0.25, green: 0.27, blue: 0.31), Color(red: 0.52, green: 0.55, blue: 0.60)],
                        center: .center
                    ),
                    style: StrokeStyle(lineWidth: 10, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .frame(width: size - 30, height: size - 30)

            Circle()
                .fill(Color.primary.opacity(0.55))
                .frame(width: 10, height: 10)
                .offset(y: -(size - 30) * 0.5)
        }
    }
}

// MARK: - 单次训练位置快照缓存（仅在已授权定位时低功耗采集，杜绝虚假坐标）

struct BojiWorkoutLocationSnapshot: Codable, Equatable {
    var latitude: Double
    var longitude: Double
    var placeName: String
}

@MainActor
final class BojiWorkoutLocationCapture: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = BojiWorkoutLocationCapture()
    private let manager = CLLocationManager()
    private var activeSessionID: UUID?
    @Published private(set) var lastUpdatedSessionID: UUID?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    func snapshot(for sessionID: UUID) -> BojiWorkoutLocationSnapshot? {
        guard let data = UserDefaults.standard.data(forKey: storageKey(sessionID)),
              let decoded = try? JSONDecoder().decode(BojiWorkoutLocationSnapshot.self, from: data) else {
            return nil
        }
        return decoded
    }

    func captureIfAuthorized(for sessionID: UUID) {
        if snapshot(for: sessionID) != nil { return }
        let status = manager.authorizationStatus
        guard status == .authorizedWhenInUse || status == .authorizedAlways else { return }
        activeSessionID = sessionID
        if let loc = manager.location, abs(loc.timestamp.timeIntervalSinceNow) < 1800 {
            saveLocation(loc, for: sessionID)
        } else {
            manager.requestLocation()
        }
    }

    func requestPermissionAndCapture(for sessionID: UUID) {
        activeSessionID = sessionID
        let status = manager.authorizationStatus
        if status == .notDetermined {
            manager.requestWhenInUseAuthorization()
        } else if status == .authorizedWhenInUse || status == .authorizedAlways {
            manager.requestLocation()
        } else if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    private func storageKey(_ sessionID: UUID) -> String {
        "boji.workout.location.v1.\(sessionID.uuidString.lowercased())"
    }

    private func saveLocation(_ location: CLLocation, for sessionID: UUID) {
        let initial = BojiWorkoutLocationSnapshot(
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude,
            placeName: "训练地点"
        )
        if let data = try? JSONEncoder().encode(initial) {
            UserDefaults.standard.set(data, forKey: storageKey(sessionID))
            lastUpdatedSessionID = sessionID
        }
        CLGeocoder().reverseGeocodeLocation(location) { [weak self] placemarks, _ in
            guard let place = placemarks?.first else { return }
            let parts = [place.locality, place.subLocality, place.name].compactMap { $0 }.filter { !$0.isEmpty }
            let label = Array(parts.prefix(2)).joined(separator: "  ")
            guard !label.isEmpty else { return }
            Task { @MainActor in
                guard let self else { return }
                let enriched = BojiWorkoutLocationSnapshot(
                    latitude: location.coordinate.latitude,
                    longitude: location.coordinate.longitude,
                    placeName: label
                )
                if let data = try? JSONEncoder().encode(enriched) {
                    UserDefaults.standard.set(data, forKey: self.storageKey(sessionID))
                    self.lastUpdatedSessionID = sessionID
                }
            }
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        guard status == .authorizedWhenInUse || status == .authorizedAlways else { return }
        Task { @MainActor in
            if self.activeSessionID != nil {
                self.manager.requestLocation()
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        Task { @MainActor in
            guard let sid = self.activeSessionID else { return }
            self.saveLocation(loc, for: sid)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}

// MARK: - 统一训练复盘与完成页 (全屏渐变地图 + 自动耗能评级 + 单通道 Sheet 杜绝串台)

struct ClubWorkoutSummaryView: View {
    private enum SummaryActiveSheet: Identifiable {
        case effort
        case share(ShareDraft)
        case poster(BojiWorkoutPosterData)
        case savePack
        case runRecord(BojiRunRecord)
        case postCardio

        var id: String {
            switch self {
            case .effort: return "effort"
            case .share(let d): return "share-\(d.id.uuidString)"
            case .poster(let d): return "poster-\(d.issue)"
            case .savePack: return "savePack"
            case .runRecord(let r): return "run-\(r.id.uuidString)"
            case .postCardio: return "postCardio"
            }
        }
    }

    let date: Date
    let sessionID: UUID
    var isFreshFinish: Bool = false
    @State private var didCelebrateRecords = false
    var onEditWorkout: (() -> Void)? = nil
    var onCloseWorkout: (() -> Void)? = nil

    @EnvironmentObject private var store: AppStore
    @Environment(\.bojiTheme) private var theme
    @EnvironmentObject private var ai: AIService
    @EnvironmentObject private var health: HealthDataService
    @EnvironmentObject private var automation: ClubAutomationService
    @EnvironmentObject private var account: AccountService
    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale
    @ObservedObject private var locationCapture = BojiWorkoutLocationCapture.shared

    @State private var ownerID: Int?
    @State private var effortRating: Int?
    @State private var activeSheet: SummaryActiveSheet?
    @State private var didAutoPromptEffort = false
    @State private var effortNudge = false
    @State private var cachedSummary: ClubWorkoutSummary?
    @State private var mapSnapshotImage: UIImage?
    /// BUILD178d：训练时段内手表等设备的实测消耗（有则优先显示）。
    @State private var strengthMeasuredKcal: Double?
    @State private var energyRefreshTick = 0
    // BUILD180 #13：分段、吸顶、逐组明细折叠。
    @State private var b180Tab: B180SummaryTab = .overview
    @State private var b180SegmentPinned = false
    @State private var b180TopBarMaxY: CGFloat = 0
    @State private var b180ScrollRequest = 0
    @State private var b180ExpandedExercises: Set<UUID> = []
    @State private var didInitExpandedExercises = false

    private var summary: ClubWorkoutSummary? {
        cachedSummary ?? ClubWorkoutSummaryRules.make(state: store.state, date: date, sessionID: sessionID)
    }

    private var sessionRecord: WorkoutSession? {
        store.log(for: date).workoutSessions?.first(where: { $0.id == sessionID })
    }

    private var sessionCardioDetail: CardioSessionDetail? {
        sessionRecord?.cardioDetail
    }

    private var sessionExercises: [Exercise] {
        store.log(for: date).exercises.filter { $0.workoutSessionID == sessionID }
    }

    /// v13 #6 & #13：严格限定在当前场次内的动作清单（仅在旧版单场无 workoutSessions 时回落整天，绝不串入同日其它/已取消场次）。
    private var scopedSessionExercises: [Exercise] {
        let day = store.log(for: date)
        let exact = day.exercises.filter { $0.workoutSessionID == sessionID }
        if !exact.isEmpty { return exact }
        if (day.workoutSessions ?? []).isEmpty { return day.exercises }
        return []
    }

    private struct SessionRhythmMetrics {
        let totalSeconds: Int
        let workSeconds: Int
        let restSeconds: Int
        let avgRestSeconds: Int?
        let isEstimated: Bool
        let exerciseAvgRest: [UUID: Int]
        let exerciseRestRows: [(id: UUID, name: String, avgRestSeconds: Int)]
    }

    /// v13 #6：计算本场「做组时间 vs 组间休息时间」及每个动作的平均休息时长（有实测优先用实测，历史旧场次标注估算）。
    private var sessionRhythm: SessionRhythmMetrics {
        let exercises = scopedSessionExercises
        let strength = exercises.filter { !$0.isCardioExercise }
        var totalCompletedStrength = 0
        var measuredWorkTotal = 0
        var allRestSamples: [Int] = []
        var perExerciseAvg: [UUID: Int] = [:]
        var restRows: [(id: UUID, name: String, avgRestSeconds: Int)] = []

        for ex in strength {
            let done = ex.sets.filter(\.validCompletion)
            guard !done.isEmpty else { continue }
            totalCompletedStrength += done.count
            for set in done {
                let w = set.activeWorkSeconds ?? set.durationSeconds ?? max(15, min(90, set.effectiveReps * 3))
                measuredWorkTotal += w
            }
            var exRests = done.compactMap { $0.actualRestSeconds }.filter { $0 >= 5 && $0 <= 1800 }
            if exRests.isEmpty, done.count >= 2 {
                for idx in 1..<done.count {
                    if let t0 = done[idx - 1].completedAt, let t1 = done[idx].completedAt {
                        let work = done[idx].activeWorkSeconds ?? done[idx].durationSeconds ?? max(15, min(90, done[idx].effectiveReps * 3))
                        let gap = Int(t1.timeIntervalSince(t0).rounded()) - work
                        if gap >= 5 && gap <= 900 {
                            exRests.append(gap)
                        }
                    }
                }
            }
            if !exRests.isEmpty {
                let avg = exRests.reduce(0, +) / exRests.count
                perExerciseAvg[ex.id] = avg
                restRows.append((id: ex.id, name: ex.displayName, avgRestSeconds: avg))
                allRestSamples.append(contentsOf: exRests)
            }
        }

        let cardioWork = exercises.filter(\.isCardioExercise).flatMap(\.sets).filter(\.validCompletion).reduce(0) { $0 + ($1.durationSeconds ?? 0) }
        measuredWorkTotal += cardioWork

        let totalSec = max(durationSecondsValue, measuredWorkTotal)
        let hasReliableRealRest = !allRestSamples.isEmpty && allRestSamples.count >= max(1, totalCompletedStrength / 2)
        if hasReliableRealRest {
            let sumRest = allRestSamples.reduce(0, +)
            let clampedRest = totalSec > 0 ? min(max(0, totalSec - max(30, totalCompletedStrength * 12)), sumRest) : sumRest
            let workSec = max(0, totalSec - clampedRest)
            let avg = sumRest / allRestSamples.count
            return SessionRhythmMetrics(
                totalSeconds: totalSec,
                workSeconds: workSec,
                restSeconds: clampedRest,
                avgRestSeconds: avg,
                isEstimated: false,
                exerciseAvgRest: perExerciseAvg,
                exerciseRestRows: restRows
            )
        } else {
            let workSec = min(totalSec, measuredWorkTotal)
            let restSec = max(0, totalSec - workSec)
            let estAvg: Int? = totalCompletedStrength > 1 && restSec > 0 ? max(15, restSec / (totalCompletedStrength - 1)) : nil
            return SessionRhythmMetrics(
                totalSeconds: totalSec,
                workSeconds: workSec,
                restSeconds: restSec,
                avgRestSeconds: estAvg,
                isEstimated: true,
                exerciseAvgRest: perExerciseAvg,
                exerciseRestRows: restRows
            )
        }
    }

    private static func formatRhythmClock(_ seconds: Int) -> String {
        let s = max(0, seconds)
        if s >= 3600 {
            return String(format: "%d小时%d分", s / 3600, (s % 3600) / 60)
        }
        let m = s / 60
        let r = s % 60
        return m > 0 ? (r == 0 ? "\(m)分钟" : "\(m)分\(r)秒") : "\(r)秒"
    }

    private static func formatRestShort(_ seconds: Int) -> String {
        let s = max(0, seconds)
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    /// 这一场力量部分的消耗估算（纯有氧场次为 nil）。
    private var strengthEnergyEstimate: BojiStrengthEnergyEstimate? {
        let day = store.log(for: date)
        let exercises = sessionExercises.isEmpty ? day.exercises : sessionExercises
        return BojiStrengthEnergy.estimate(sessionID: sessionID, exercises: exercises, session: sessionRecord,
                                           fallbackStart: day.workoutStartedAt, fallbackEnd: day.workoutEndedAt ?? day.workoutSavedAt,
                                           bodyKG: store.effectiveWeightKilograms(for: date) ?? store.state.profile.weight)
    }

    /// 力量训练消耗卡：手表实测优先；没有就显示估算，并说明怎么算、有没有写进 Apple 健康。
    @ViewBuilder private var strengthEnergyCard: some View {
        if !isCardioOnlySession, let estimate = strengthEnergyEstimate {
            let deviceKcal = strengthMeasuredKcal ?? BojiStrengthEnergy.deviceMeasuredKcal(
                start: sessionRecord?.startedAt, end: sessionRecord?.endedAt ?? sessionRecord?.savedAt, health: health.summary(for: date))
            let written = BojiStrengthEnergy.writtenSessions(owner: ownerID).contains(sessionID)
            let _ = energyRefreshTick
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: "flame.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .frame(width: 40, height: 40)
                    .background(BojiColor.subtleSurface, in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(deviceKcal != nil ? "\(Int((deviceKcal ?? 0).rounded()))" : "约 \(Int(estimate.kcal))")
                            .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(BojiColor.textPrimary)
                        Text("千卡").font(.system(size: 13, weight: .semibold)).foregroundStyle(BojiColor.textSecondary)
                        Text(deviceKcal != nil ? "手表实测" : (written ? "估算  已写入健康" : "估算"))
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(deviceKcal != nil ? BojiColor.emerald : BojiColor.textSecondary)
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background((deviceKcal != nil ? BojiColor.emerald.opacity(0.12) : BojiColor.subtleSurface), in: Capsule())
                    }
                    // BUILD187 #9：这张是热量（千卡），和上面的耗能评级不是一回事，标题写明，说明缩短。
                    Text(deviceKcal != nil
                         ? "Apple Watch 实测"
                         : "按 \(estimate.minutes) 分钟估算")
                        .font(.system(size: 13))
                        .foregroundStyle(BojiColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .bojiDS3Card()
        }
    }

    /// BUILD178f #12：这一场打破的个人纪录（和以前的日期比）。
    private var sessionRecords: [BojiPREvent] {
        BojiPersonalRecords.sessionRecords(state: store.state, date: date, sessionID: sessionID)
    }

    private var isCardioOnlySession: Bool {
        // BUILD170：力量 + 有氧的混合场次，有氧保存时也会写 cardioDetail；
        // 只要这一场里有力量动作，就不是「纯有氧」，力量组明细必须照常展示。
        let dayEx = sessionExercises
        if dayEx.contains(where: { !$0.isCardioExercise }) { return false }
        if sessionCardioDetail != nil || realRunRecord != nil || sessionRecord?.sessionKind == .indoorCardio || sessionRecord?.sessionKind == .outdoorRun {
            return true
        }
        return !dayEx.isEmpty && dayEx.allSatisfy(\.isCardioExercise)
    }

    /// 混合场次里的有氧 / 跑步块，单独列一张卡。
    @ViewBuilder private var mixedCardioBlocksCard: some View {
        let blocks = sessionExercises.filter(\.isCardioExercise)
        if !isCardioOnlySession && !blocks.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("有氧")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                ForEach(blocks) { block in
                    let done = block.sets.filter(\.validCompletion)
                    let seconds = done.reduce(0) { $0 + ($1.durationSeconds ?? 0) }
                    let km = done.reduce(0.0) { $0 + ($1.distanceKM ?? 0) }
                    let kcal = done.reduce(0.0) { $0 + ($1.cardioCalories ?? 0) }
                    HStack(spacing: 16) {
                        Image(systemName: block.isRunningExercise ? "figure.run" : BojiCardioMachineKind.infer(from: block.displayName).symbol)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(done.isEmpty ? BojiColor.textTertiary : BojiColor.emerald)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(block.displayName)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(BojiColor.textPrimary)
                            Text(done.isEmpty ? "这一场没有做" : [
                                seconds > 0 ? BojiCardioMath.clockLabel(seconds: seconds) : nil,
                                km > 0 ? String(format: "%.2f km", km) : nil,
                                kcal > 0 ? "\(Int(kcal.rounded())) kcal" : nil
                            ].compactMap { $0 }.joined(separator: "  "))
                                .font(.system(size: 13).monospacedDigit())
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                        Spacer()
                    }
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .bojiDS3Card()
        }
    }

    private var workoutTitle: String {
        let dayRecord = store.log(for: date)
        if let custom = dayRecord.workoutSessions?.first(where: { $0.id == sessionID })?.customTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
           !custom.isEmpty {
            return custom
        }
        if let custom = dayRecord.workoutTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
           !custom.isEmpty {
            return custom
        }
        if let detail = sessionCardioDetail {
            return detail.displayTitle
        }
        let exercises = summary?.exercises ?? []
        if let first = exercises.first?.name, !first.isEmpty {
            return exercises.count > 1 ? "\(first)等\(exercises.count)个动作" : first
        }
        let dayExercises = store.log(for: date).trainingLog.exercises.filter { $0.workoutSessionID == sessionID }
        if let first = dayExercises.first?.displayName, !first.isEmpty {
            return dayExercises.count > 1 ? "\(first)等\(dayExercises.count)个动作" : first
        }
        return "体能训练"
    }

    private var realRunRecord: BojiRunRecord? {
        if let summary {
            for ex in summary.exercises {
                for s in ex.sets {
                    if let tid = s.runTrackID,
                       let rec = BojiRunTrackStore.shared.record(id: tid) {
                        return rec
                    }
                }
            }
        }
        return nil
    }

    private var cachedIndoorLocation: BojiWorkoutLocationSnapshot? {
        _ = locationCapture.lastUpdatedSessionID
        return locationCapture.snapshot(for: sessionID)
    }

    private var resolvedCoordinate: CLLocationCoordinate2D? {
        if let pt = realRunRecord?.points.first {
            return CLLocationCoordinate2D(latitude: pt.latitude, longitude: pt.longitude)
        }
        if let snap = cachedIndoorLocation {
            return CLLocationCoordinate2D(latitude: snap.latitude, longitude: snap.longitude)
        }
        return nil
    }

    private var runPolylineCoordinates: [CLLocationCoordinate2D] {
        (realRunRecord?.points ?? []).map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
    }

    private var locationLabel: String {
        if let rec = realRunRecord { return rec.points.isEmpty ? "跑步机 / 室内跑" : "户外 GPS 轨迹" }
        if let name = cachedIndoorLocation?.placeName, !name.isEmpty { return name }
        return "室内力量训练"
    }

    var body: some View {
        ZStack(alignment: .top) {
            BojiColor.pageBackground.ignoresSafeArea()

            ScrollViewReader { b180Proxy in
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ambientHeaderSection

                    // BUILD180 #13：地图下方「成绩单」→ 分段（概览 / 逐组明细 / 历史对比）→ 操作区。
                    // 原来所有卡片一路往下堆，一场训练动作多时整页非常长。
                    // 这里用 VStack（不是 Lazy），保证分段控件一直在布局里，吸顶判断不会因为被回收而失灵。
                    VStack(alignment: .leading, spacing: 18) {
                        if !isCardioOnlySession, !sessionRecords.isEmpty {
                            // BUILD178f #12：本场新纪录放在最上面。
                            BojiSessionRecordsCard(records: sessionRecords)
                        }
                        b180ScoreCard

                        if b180ShowsTabs {
                            B180SummarySegmentBar(selection: $b180Tab, onChange: { _ in b180TabChanged() })
                                .id("b180-summary-segment")
                                .background {
                                    GeometryReader { geo in
                                        Color.clear.preference(key: B180SummarySegmentMinYKey.self, value: geo.frame(in: .global).minY)
                                    }
                                }
                                .opacity(b180SegmentPinned ? 0 : 1)
                        }

                        Group {
                            switch b180ShowsTabs ? b180Tab : .overview {
                            case .overview:
                                b180OverviewContent
                            case .sets:
                                if let summary { detailedSetsCard(summary) }
                            case .history:
                                if let summary { comparisonSection(summary) }
                            }
                        }
                        .transition(.opacity.combined(with: .offset(y: 6)))
                        .id(b180Tab)

                        if Calendar.current.isDateInToday(date) && !isCardioOnlySession {
                            VStack(spacing: 10) {
                                Button {
                                    BojiHaptics.selection()
                                    activeSheet = .postCardio
                                } label: {
                                    Label("新增有氧（爬坡机 / 跑步机 / 单车）", systemImage: "plus")
                                }
                                .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .regular, fillsWidth: true))

                                Button {
                                    BojiHaptics.tick()
                                    if store.reopenWorkoutSession(sessionID: sessionID, on: date) {
                                        // BUILD181 #3：由上层接管时只交给上层换内容；原来先 dismiss() 会把整个全屏页收掉再重开。
                                        if let onEditWorkout { onEditWorkout() } else { dismiss() }
                                    }
                                } label: {
                                    Label("点错了？继续本场训练", systemImage: "arrow.uturn.backward.circle")
                                }
                                .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .regular, fillsWidth: true))
                            }
                        }

                        if Calendar.current.isDateInToday(date) {
                            tonightReportFootnote
                        }

                        Spacer().frame(height: 24)
                    }
                    .padding(.horizontal, 16)
                }
            }
            .ignoresSafeArea(edges: .top)
            .bojiOnChange(of: b180ScrollRequest) { _, _ in
                withAnimation(.spring(response: 0.4, dampingFraction: 0.9)) {
                    b180Proxy.scrollTo("b180-summary-segment", anchor: .top)
                }
            }
            }
            .onPreferenceChange(B180SummarySegmentMinYKey.self) { minY in
                let pinned = b180ShowsTabs && minY < b180TopBarMaxY + 6
                if pinned != b180SegmentPinned { b180SegmentPinned = pinned }
            }

            VStack(spacing: 8) {
                floatingTopBar
                    .background {
                        GeometryReader { geo in
                            Color.clear.preference(key: B180SummaryTopBarMaxYKey.self, value: geo.frame(in: .global).maxY)
                        }
                    }
                if b180SegmentPinned {
                    // 吸顶副本：滚过分段控件后出现在顶栏下面，切换内容不用再滚回去。
                    B180SummarySegmentBar(selection: $b180Tab, onChange: { _ in b180TabChanged() })
                        .padding(.horizontal, 16)
                        .shadow(color: Color.black.opacity(0.08), radius: 12, y: 4)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .padding(.bottom, b180SegmentPinned ? 10 : 0)
            .background {
                if b180SegmentPinned {
                    BojiProgressiveTopFade()
                        .padding(.bottom, -12)
                        .transition(.opacity)
                }
            }
            .animation(.spring(response: 0.3, dampingFraction: 0.86), value: b180SegmentPinned)
            .onPreferenceChange(B180SummaryTopBarMaxYKey.self) { maxY in
                if abs(maxY - b180TopBarMaxY) > 0.5 { b180TopBarMaxY = maxY }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        // BUILD196（用户反馈）：去掉「灵动岛打印训练小票」，完成训练直接显示这一页本身，不再加一层打印动画。
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .effort:
                BojiWorkoutEffortRatingSheet(
                    workoutTitle: workoutTitle,
                    currentRating: $effortRating,
                    onSave: { score in
                        effortRating = score
                        if let ownerID {
                            var entry = ClubWorkoutFeedbackStore.load(owner: ownerID, session: sessionID)
                                ?? ClubWorkoutFeedbackEntry(dateKey: ClubDates.key(date), choice: "", note: "", savedAt: Date())
                            entry.effortRating = score
                            entry.savedAt = Date()
                            ClubWorkoutFeedbackStore.save(entry, owner: ownerID, session: sessionID)
                        }
                    }
                )
            case .share(let draft):
                ShareCardPreview(draft: draft)
            case .poster(let data):
                BojiWorkoutPosterStudio(data: data)
            case .savePack:
                SavePlanPackSheet(date: date, sessionID: sessionID) {
                    BojiToastCenter.shared.show("已存为训练包")
                }
            case .runRecord(let rec):
                BojiRunSummaryView(record: rec)
            case .postCardio:
                AddCardioSheet(date: date, onAdded: {
                    activeSheet = nil
                })
            }
        }
        .task(id: sessionID) {
            cachedSummary = ClubWorkoutSummaryRules.make(state: store.state, date: date, sessionID: sessionID)
            await renderStaticMapSnapshot()
        }
        .bojiOnChange(of: locationCapture.lastUpdatedSessionID) { _, updated in
            guard updated == sessionID else { return }
            Task { await renderStaticMapSnapshot() }
        }
        .onAppear {
            ownerID = store.editingAccountID
            // BUILD189 #2b：练的是市场上的训练包 → 上报练完（按 session 去重，服务端按完成 ≥70% 的组算「练过」）。
            if isFreshFinish {
                BojiPackCompletionReporter189.report(store: store, account: account, date: date, sessionID: sessionID)
            }
            if cachedSummary == nil {
                cachedSummary = ClubWorkoutSummaryRules.make(state: store.state, date: date, sessionID: sessionID)
            }
            if !didInitExpandedExercises, let current = summary {
                didInitExpandedExercises = true
                // 动作 ≤ 6 个时默认展开全部逐组明细；超过 6 个时默认展开前 3 个，兼顾一眼看清与页面长度。
                let initial = current.exercises.count <= 6 ? current.exercises : Array(current.exercises.prefix(3))
                b180ExpandedExercises = Set(initial.map(\.id))
            }
            locationCapture.captureIfAuthorized(for: sessionID)
            if let ownerID, let saved = ClubWorkoutFeedbackStore.load(owner: ownerID, session: sessionID) {
                effortRating = saved.effortRating
            }
            // BUILD178f #12：刚结束训练、本场有新纪录 → 完成页再来一次全屏庆祝。
            if isFreshFinish && !didCelebrateRecords {
                didCelebrateRecords = true
                let records = sessionRecords
                if !records.isEmpty {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { BojiPRCenter.shared.celebrateSession(records) }
                }
            }
            if isFreshFinish && effortRating == nil && !didAutoPromptEffort {
                didAutoPromptEffort = true
                // 力量与室内有氧结束后自动弹出耗能评级抽屉（有破纪录庆祝时延后至 1.35s 避免重叠）
                let hasPR = !isCardioOnlySession && !sessionRecords.isEmpty
                let delaySeconds: Double = hasPR ? 1.35 : 0.55
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(delaySeconds))
                    guard effortRating == nil, activeSheet == nil else { return }
                    activeSheet = .effort
                }
            }
            if isFreshFinish && health.writeWorkoutsEnabled, let ownerID,
               sessionRecord?.importedHealthWorkoutID == nil,
               !store.watchOwnsHealthWorkout(on: date, sessionID: sessionID), realRunRecord?.source != "watch" {
                if let snapshot = ConfirmedWorkoutSnapshot.make(owner: ownerID, date: date, sessionID: sessionID, day: store.log(for: date)),
                   let start = snapshot.startedAt, let end = snapshot.endedAt {
                    // BUILD178f #11：混合场次（力量 + 一段跑步机）保存有氧时也会写 cardioDetail，
                    // 原来只要有 cardioDetail 就整场写成「跑步 / 椭圆机」，力量训练在健身 App 里变成了一场跑步。
                    // 现在只有纯有氧场次才用有氧类型；含力量动作一律记为「传统力量训练」。
                    let cardioOnly = isCardioOnlySession
                    let hkType: HKWorkoutActivityType = {
                        guard cardioOnly else { return .traditionalStrengthTraining }
                        if let detail = sessionCardioDetail { return HealthDataService.activityType(for: detail.machine) }
                        if realRunRecord != nil { return .running }
                        return .traditionalStrengthTraining
                    }()
                    let indoorFlag = realRunRecord?.mode == .outdoor ? false : true
                    let distKM = sessionCardioDetail?.distanceKM ?? realRunRecord?.distanceKM
                    let cardioKcal = sessionCardioDetail?.estimatedCalories ?? realRunRecord?.calories
                    let floors = sessionCardioDetail?.floors
                    let strengthEstimate = strengthEnergyEstimate
                    // BUILD178i：这场训练手表在实时记录（有心率回传）→ 手表会在收到「已结束」后自己写入健康（含真实心率和消耗）。
                    // 原来手机这里立刻再写一条，健康里同一场出现两条、卡路里重复。现在等手表写完（最多约 60 秒）再写：
                    // 到时候手机写入前的查重会发现手表那条，就不再重复创建；手表没写成功时手机这条照常补上。
                    let watchSync = BojiAppModel.shared.watchSync
                    let watchLastSeen = watchSync.lastWatchActivityAt ?? watchSync.liveTelemetryUpdatedAt
                    let watchTracked = watchLastSeen.map { $0 >= start.addingTimeInterval(-60) } ?? false
                    Task {
                        if watchTracked { try? await Task.sleep(for: .seconds(60)) }
                        // BUILD178d：力量部分只在「这段时间没有手表实测」时写入估算消耗，避免和手表重复计算。
                        // BUILD178f #11：有氧器械的估算消耗原来不管手表有没有实测都写，戴着手表上跑步机会重复计算。
                        let measured = await health.measuredActiveEnergy(start: start, end: end)
                        var kcal: Double? = nil
                        if let cardio = cardioKcal, cardio > 1, measured < cardio * 0.5 { kcal = cardio }
                        if let estimate = strengthEstimate, !cardioOnly, BojiStrengthEnergy.writeEnabled {
                            if measured < estimate.kcal * 0.5 { kcal = (kcal ?? 0) + estimate.kcal }
                            strengthMeasuredKcal = measured >= estimate.kcal * 0.5 ? measured : nil
                        }
                        _ = try? await health.writeConfirmedWorkout(
                            sessionID: snapshot.sessionID,
                            start: start,
                            end: end,
                            completedSets: snapshot.completedSets,
                            expectedOwner: snapshot.ownerID,
                            pauseIntervals: snapshot.pauseIntervals ?? [],
                            activityType: hkType,
                            isIndoor: indoorFlag,
                            totalDistanceKM: distKM,
                            totalEnergyKcal: kcal,
                            totalFloors: floors
                        )
                        energyRefreshTick += 1
                    }
                }
            }
        }
    }

    // MARK: - BUILD180 #13：成绩单 / 分段 / 概览

    /// 纯有氧场次没有逐组和同动作对比，不出分段，概览直接平铺。
    private var b180ShowsTabs: Bool { !isCardioOnlySession && summary != nil }

    private func b180TabChanged() {
        // 已经吸顶时切换：把内容顶部滚到分段下面，从头开始看。
        if b180SegmentPinned { b180ScrollRequest += 1 }
    }

    private var b180EffortText: String {
        if let effortRating { return "耗能 \(effortRating)/10" }
        return "评个耗能"
    }

    @ViewBuilder private var b180ScoreCard: some View {
        if isCardioOnlySession {
            // 有氧的核心数字（距离 / 时长 / 配速 / 爬升）沿用原来的有氧看板。
            cardioSummaryMetricsCard
            // BUILD187 #9：原来这里还有一张只放「耗能」胶囊的卡，和下面的耗能卡重复，去掉。
        } else if let summary {
            let volume = scopedSessionExercises.reduce(0.0) { $0 + $1.totalVolume }
            let target = max(1, summary.targetSets ?? summary.completedSets)
            // BUILD187 #9：顶部已经有大号用时，这里第一格改成动作数；右上角的「耗能」胶囊去掉（下面有耗能卡）。
            let movesDone = summary.exercises.filter { $0.sets.contains(where: \.validCompletion) }.count
            B180SummaryScoreCard(
                title: "本场成绩",
                items: [
                    B180ScoreItem(label: "动作", value: "\(movesDone)", unit: "个"),
                    B180ScoreItem(label: "训练容量", value: volume > 0 ? Int(volume.rounded()).formatted(.number.grouping(.automatic)) : "—",
                                  unit: volume > 0 ? "kg" : ""),
                    B180ScoreItem(label: "完成组数", value: "\(summary.completedSets)", unit: "/ \(target)")
                ],
                effortText: "",
                effortRated: effortRating != nil,
                onEffort: { activeSheet = .effort }
            ) {
                AppleFitnessDualRingsView(
                    outerProgress: Double(summary.completedSets) / Double(target),
                    innerProgress: min(1.0, Double(durationSecondsValue) / 3600.0),
                    size: 64
                )
                .accessibilityHidden(true)
            }
        } else {
            fitnessRingDetailCard
        }
    }

    @ViewBuilder private var b180OverviewContent: some View {
        VStack(alignment: .leading, spacing: 18) {
            // v13 #6：训练完成页新增「训练肌群分布图」与「做组 vs 休息节奏卡」，直观看清本场练到了哪、节奏如何。
            sessionMuscleMapCard
            trainingRhythmCard
            effortRatingCard
            // BUILD188 #10：手表记的组里可能记错的，训练完马上让用户改（改过的会让手表越记越准）。
            BojiSenseReviewCard(date: date, sessionID: sessionID)
            mixedCardioBlocksCard
            strengthEnergyCard
        }
    }

    /// 紧凑单行日报提示，替代原来冗重的「今晚的日报」独立白卡。
    private var tonightReportFootnote: some View {
        let copy: String = {
            guard ai.routingConsentGranted else {
                return "开启云端 AI 后，本场训练会自动汇总进今日日报"
            }
            if automation.settings.dailyEnabled {
                let dayWord = automation.settings.dayShift215 == 1 ? "次日" : "今晚"
                let clock = BojiReportDiscovery.hourText(automation.settings.dailyHour)
                return "本场训练将自动写进\(dayWord) \(clock) 的 AI 日报"
            }
            return "本场训练已计入今日记录，将在生成今日 AI 日报时一并复盘"
        }()
        return HStack(spacing: 6) {
            Image(systemName: "sparkles")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(BojiColor.textTertiary)
            Text(copy)
                .font(.system(size: 13))
                .foregroundStyle(BojiColor.textTertiary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.top, 2)
    }

    /// v13 #6：本场训练肌群分布卡（正背面肌群热力图 + 有效正式组数排行）。
    @ViewBuilder private var sessionMuscleMapCard: some View {
        let muscleSets = B180MuscleHeatMap.sets(from: scopedSessionExercises)
        let ranked = B180HeatMuscle.ranked(muscleSets)
        if !isCardioOnlySession && !ranked.isEmpty {
            let peak = max(1, ranked.first?.sets ?? 1)
            let totalWorking = ranked.reduce(0) { $0 + $1.sets }
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    Text("训练肌群分布")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(BojiColor.textPrimary)
                    Spacer()
                    Text("\(totalWorking) 正式组")
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .foregroundStyle(BojiColor.textSecondary)
                }

                HStack(alignment: .center, spacing: 16) {
                    B180MuscleHeatMap(sets: muscleSets, tint: theme.accent, showsBack: true, animated: false)
                        .frame(width: 152, height: 148)

                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(ranked.prefix(5))) { entry in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(entry.muscle.rawValue)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(BojiColor.textPrimary)
                                    Spacer()
                                    Text("\(entry.sets) 组")
                                        .font(.system(size: 13, weight: .medium).monospacedDigit())
                                        .foregroundStyle(BojiColor.textSecondary)
                                }
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(BojiColor.subtleSurface)
                                        Capsule()
                                            .fill(theme.accent.opacity(0.35 + 0.65 * Double(entry.sets) / Double(peak)))
                                            .frame(width: max(8, geo.size.width * CGFloat(entry.sets) / CGFloat(peak)))
                                    }
                                }
                                .frame(height: 6)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .bojiDS3Card()
        }
    }

    /// v13 #6：训练节奏卡（有效做组时间 vs 组间休息时间 + 平均休息 + 各动作均休一览）。
    @ViewBuilder private var trainingRhythmCard: some View {
        let rhythm = sessionRhythm
        if !isCardioOnlySession && rhythm.totalSeconds >= 60 {
            let denom = max(1, rhythm.workSeconds + rhythm.restSeconds)
            let workPct = Int((Double(rhythm.workSeconds) / Double(denom) * 100).rounded())
            let restPct = max(0, 100 - workPct)
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center) {
                    Text("训练节奏")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(BojiColor.textPrimary)
                    Spacer()
                    Text(rhythm.isEstimated ? "按组数估算" : "实测节奏")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(rhythm.isEstimated ? BojiColor.textSecondary : BojiColor.emerald)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(rhythm.isEstimated ? BojiColor.subtleSurface : BojiColor.emerald.opacity(0.12), in: Capsule())
                }

                // 做组 vs 休息堆叠进度条
                GeometryReader { geo in
                    let workW = geo.size.width * CGFloat(rhythm.workSeconds) / CGFloat(denom)
                    HStack(spacing: 3) {
                        Capsule()
                            .fill(BojiColor.emerald)
                            .frame(width: max(rhythm.workSeconds > 0 ? 12 : 0, workW - 1.5))
                        Capsule()
                            .fill(BojiColor.actionBlue.opacity(0.70))
                            .frame(maxWidth: .infinity)
                    }
                }
                .frame(height: 10)

                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            Circle().fill(BojiColor.emerald).frame(width: 7, height: 7)
                            Text("做组时间")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(Self.formatRhythmClock(rhythm.workSeconds))
                                .font(.system(size: 17, weight: .bold).monospacedDigit())
                                .foregroundStyle(BojiColor.textPrimary)
                            Text("\(workPct)%")
                                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                                .foregroundStyle(BojiColor.emerald)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            Circle().fill(BojiColor.actionBlue.opacity(0.70)).frame(width: 7, height: 7)
                            Text("组间休息")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(Self.formatRhythmClock(rhythm.restSeconds))
                                .font(.system(size: 17, weight: .bold).monospacedDigit())
                                .foregroundStyle(BojiColor.textPrimary)
                            Text("\(restPct)%")
                                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                                .foregroundStyle(BojiColor.actionBlue)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                if let avgRest = rhythm.avgRestSeconds, avgRest > 0 {
                    Rectangle().fill(BojiColor.divider).frame(height: 0.5)
                    HStack {
                        Text("平均组间休息")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(BojiColor.textSecondary)
                        Spacer()
                        Text(Self.formatRestShort(avgRest))
                            .font(.system(size: 15, weight: .bold).monospacedDigit())
                            .foregroundStyle(BojiColor.textPrimary)
                    }
                }

                if !rhythm.exerciseRestRows.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(rhythm.exerciseRestRows.prefix(5), id: \.id) { row in
                            HStack(spacing: 8) {
                                Text(row.name)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(BojiColor.textSecondary)
                                    .lineLimit(1)
                                Spacer(minLength: 8)
                                Text("均休 \(Self.formatRestShort(row.avgRestSeconds))")
                                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(BojiColor.textPrimary)
                            }
                        }
                    }
                    .padding(12)
                    .background(BojiColor.subtleSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .bojiDS3Card()
        }
    }

    // MARK: - 顶部悬浮玻璃操作栏

    private var floatingTopBar: some View {
        HStack(alignment: .center) {
            Button {
                BojiHaptics.tick()
                if let onCloseWorkout {
                    onCloseWorkout()
                } else {
                    dismiss()
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .frame(width: 44, height: 44)
                    .bojiControlGlass(in: Circle(), interactive: true)
            }
            .buttonStyle(.bojiTap)
            .accessibilityLabel("关闭总结")

            Spacer()

            HStack(spacing: 0) {
                Button {
                    BojiHaptics.tick()
                    openShareSheet()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 13, weight: .semibold))
                        Text("分享")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(BojiColor.textPrimary)
                    .padding(.horizontal, 14)
                    .frame(height: 42)
                }
                .buttonStyle(.bojiTap)

                Rectangle()
                    .fill(Color.primary.opacity(0.12))
                    .frame(width: 0.8, height: 20)

                Button {
                    BojiHaptics.tick()
                    activeSheet = .savePack
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "square.and.arrow.down")
                            .font(.system(size: 13, weight: .semibold))
                        Text("存训练包")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(BojiColor.textPrimary)
                    .padding(.horizontal, 14)
                    .frame(height: 42)
                }
                .buttonStyle(.bojiTap)
            }
            .padding(.horizontal, 4)
            .bojiControlGlass(in: Capsule())
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private func openShareSheet() {
        // BUILD178c #5：训练完成分享改用新的海报工作台（巨幅数字 / 杂志封面 / 训练小票 / 瑞士网格 / 透明贴纸）。
        if let data = posterData() { activeSheet = .poster(data); return }
        if let summary {
            let totalVolume = summary.exercises.reduce(0.0) { $0 + $1.asExerciseStub.totalVolume }
            let draft = buildShareDraft(summary, volume: totalVolume, km: realRunRecord?.distanceKM ?? 0, floors: 0)
            activeSheet = .share(draft)
            return
        }
        let dayEx = store.log(for: date).exercises
        let doneSets = dayEx.flatMap(\.sets).filter(\.validCompletion)
        let totalVolume = dayEx.reduce(0.0) { $0 + $1.totalVolume }
        let fallback = ClubWorkoutSummary(
            date: ClubDates.key(date),
            sessionID: sessionID,
            completedSets: doneSets.count,
            timedSeconds: doneSets.reduce(0) { $0 + ($1.durationSeconds ?? 0) },
            targetSets: dayEx.reduce(0) { $0 + $1.sets.count },
            originalCompletedSets: nil,
            changedTargetSets: nil,
            restSeconds: nil,
            comparisons: [],
            limitations: [],
            exercises: dayEx.map {
                ClubWorkoutLoggedExercise(
                    id: $0.id, name: $0.displayName, libraryID: $0.libraryID, customID: $0.customExerciseID, sets: $0.sets,
                    muscle: $0.muscle, equipment: $0.equipment, imageURL: $0.imageURL, gifURL: $0.gifURL,
                    isUnilateral: $0.isUnilateral, splitSides: $0.splitSides, weightUnit: $0.weightUnit, weightBasis: $0.weightBasis
                )
            },
            baseline: nil
        )
        let draft = buildShareDraft(fallback, volume: totalVolume, km: realRunRecord?.distanceKM ?? 0, floors: 0)
        activeSheet = .share(draft)
    }

    // MARK: - 1. 顶部视觉舞台（户外跑步展示完整轨迹；室内已授定位展示真实场馆地图；未授权提供一键开启入口）

    private var ambientHeaderSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .bottom) {
                if resolvedCoordinate != nil {
                    ZStack {
                        if let snap = mapSnapshotImage {
                            Image(uiImage: snap)
                                .resizable()
                                .scaledToFill()
                                .frame(maxWidth: .infinity, minHeight: 270, maxHeight: 270)
                                .clipped()
                        } else {
                            LinearGradient(
                                colors: [Color(red: 0.89, green: 0.92, blue: 0.95), BojiColor.pageBackground],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                            .frame(height: 270)
                        }
                        ZStack(alignment: .bottomTrailing) {
                            ZStack {
                                Circle()
                                    .fill(Color.white)
                                    .frame(width: 52, height: 52)
                                    .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
                                ClubAvatarView(profile: store.state.profile, size: 46, ringOpacity: 0, ringWidth: 0)
                            }
                            ZStack {
                                Circle()
                                    .fill(Color.white)
                                    .frame(width: 21, height: 21)
                                Circle()
                                    .fill(realRunRecord != nil ? BojiColor.emerald : BojiColor.inkPrimary)
                                    .frame(width: 17, height: 17)
                                Image(systemName: realRunRecord != nil ? "figure.run" : "dumbbell.fill")
                                    .font(.system(size: 8.5, weight: .bold))
                                    .foregroundStyle(.white)
                            }
                            .offset(x: 3, y: 3)
                        }
                    }
                    .frame(height: 270)
                    .clipped()
                    .allowsHitTesting(false)
                } else {
                    ZStack {
                        LinearGradient(
                            colors: [
                                Color(red: 0.90, green: 0.92, blue: 0.95),
                                BojiColor.pageBackground
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        VStack(spacing: 10) {
                            Spacer(minLength: 66)
                            ZStack {
                                Circle()
                                    .fill(BojiColor.cardSurface)
                                    .frame(width: 68, height: 68)
                                    .overlay(Circle().stroke(BojiColor.outline.opacity(0.6), lineWidth: 0.6))
                                BojiBrandMark(size: 38)
                            }
                            // BUILD187 #9：原来是英文花体「Session Complete」。
                            Text("练完了")
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundStyle(BojiColor.textPrimary.opacity(0.84))
                            Button {
                                BojiHaptics.tick()
                                locationCapture.requestPermissionAndCapture(for: sessionID)
                            } label: {
                                Label("开启定位显示训练地点地图", systemImage: "location")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(BojiColor.textPrimary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(BojiColor.cardSurface.opacity(0.9), in: Capsule())
                            }
                            .buttonStyle(.bojiTap)
                            Spacer(minLength: 14)
                        }
                    }
                    .frame(height: 225)
                }

                VStack(spacing: 0) {
                    LinearGradient(
                        colors: [
                            BojiColor.pageBackground.opacity(0.45),
                            BojiColor.pageBackground.opacity(0.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 75)

                    Spacer()

                    LinearGradient(
                        colors: [
                            BojiColor.pageBackground.opacity(0.0),
                            BojiColor.pageBackground.opacity(0.65),
                            BojiColor.pageBackground.opacity(0.95),
                            BojiColor.pageBackground
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 100)
                }
                .frame(height: resolvedCoordinate != nil ? 270 : 225)
                .allowsHitTesting(false)
            }

            VStack(alignment: .leading, spacing: 10) {
                // 地理位置
                HStack(spacing: 5) {
                    Image(systemName: "location.fill")
                        .font(.caption2)
                        .foregroundStyle(BojiColor.textSecondary)
                    Text(locationLabel)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(BojiColor.textSecondary)
                }

                // 训练大标题
                Text(workoutTitle)
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(BojiColor.textPrimary)

                // 日期与设备
                HStack(spacing: 8) {
                    Text(ClubDates.label(date, format: "yyyy年M月d日"))
                    Text(timeRangeLabel)
                    // BUILD214：事后补记的训练标一下，时间是用户估的、没有实时计时。
                    if store.isBackfilledSession(on: date, sessionID: sessionID) {
                        Text("补记")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(BojiColor.textPrimary.opacity(0.08), in: Capsule())
                    } else {
                        HStack(spacing: 4) {
                            Image(systemName: "iphone")
                            Text("iPhone")
                        }
                    }
                }
                .font(.caption)
                .foregroundStyle(BojiColor.textSecondary)

                // BUILD182 #14：时长换成计时器字形（细体 + 窄字宽 + 等宽数字），实色，不再用 Black 圆体 + 灰色渐变。
                VStack(alignment: .leading, spacing: 2) {
                    Text("用时")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(BojiColor.textTertiary)
                    // BUILD187 #9：时长换成和成绩单、首页大数字同一套字形（New York Semibold），
                    // 写成「52 分 18 秒」：数字大、单位小，底部对齐。原来是 68pt 细体窄字宽的秒表字形。
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        ForEach(Array(durationParts.enumerated()), id: \.offset) { _, part in
                            Text(part.value)
                                .font(.system(size: 56, weight: .semibold, design: .rounded).monospacedDigit())
                                .foregroundStyle(BojiColor.textPrimary)
                            Text(part.unit)
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(BojiColor.textSecondary)
                                .padding(.trailing, 6)
                        }
                        Spacer(minLength: 0)
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("训练时长 \(durationHeroText)")
                .padding(.top, 4)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
    }

    /// 本场训练的起止与暂停：优先取本场记录，没有就用当天的开始/结束。
    private var sessionTiming: (start: Date, end: Date, paused: TimeInterval)? {
        let day = store.log(for: date)
        let session = day.workoutSessions?.first(where: { $0.id == sessionID })
        guard let start = session?.startedAt ?? day.workoutStartedAt,
              let end = session?.endedAt ?? day.workoutEndedAt, end >= start else { return nil }
        return (start, end, session?.pausedSeconds(through: end) ?? 0)
    }

    private var durationSecondsValue: Int {
        guard let timing = sessionTiming else { return 0 }
        let seconds = Int(max(1, timing.end.timeIntervalSince(timing.start) - timing.paused))
        return min(seconds, 12 * 60 * 60)
    }

    /// BUILD182 #14：计时器写法，不足 1 小时 mm:ss，超过 h:mm:ss；未计时返回 "—"。
    private var durationClockText: String {
        let seconds = durationSecondsValue
        guard seconds > 0 else { return "—" }
        let h = seconds / 3600, m = (seconds % 3600) / 60, s = seconds % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }

    /// 整场用时（扣除暂停），给读屏用。
    private var durationHeroText: String {
        durationParts.map { $0.unit.isEmpty ? $0.value : ($0.value + " " + $0.unit) }.joined(separator: " ")
    }

    /// BUILD187 #9：「52 分 18 秒」；超过 1 小时「1 小时 12 分」（不显示秒）；不足 1 分钟「45 秒」；未计时「未计时」。
    private var durationParts: [(value: String, unit: String)] {
        let seconds = durationSecondsValue
        guard seconds > 0 else { return [("未计时", "")] }
        let h = seconds / 3600, m = (seconds % 3600) / 60, s = seconds % 60
        if h > 0 { return m > 0 ? [("\(h)", "小时"), ("\(m)", "分")] : [("\(h)", "小时")] }
        if m == 0 { return [("\(s)", "秒")] }
        return s > 0 ? [("\(m)", "分"), ("\(s)", "秒")] : [("\(m)", "分钟")]
    }

    private static let hhmmFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    private var timeRangeLabel: String {
        guard let timing = sessionTiming else { return "时间未记录" }
        return "\(Self.hhmmFormatter.string(from: timing.start))–\(Self.hhmmFormatter.string(from: timing.end))"
    }

    // MARK: - 2A. 有氧专属核心数据看板（告别“1/1组”，展示爬升/距离/千卡/速度/坡度/分段）

    private var cardioSummaryMetricsCard: some View {
        let detail = sessionCardioDetail
        let run = realRunRecord
        let cardioSets = (summary?.exercises ?? []).flatMap(\.sets).filter(\.validCompletion)
        let setElev = cardioSets.compactMap(\.elevationGainMeters).reduce(0, +)
        let setDist = cardioSets.compactMap(\.distanceKM).reduce(0, +)
        let setKcal = cardioSets.compactMap(\.cardioCalories).reduce(0, +)
        let elev = detail?.elevationGainMeters ?? run?.elevationGainMeters ?? setElev
        let dist = detail?.distanceKM ?? run?.distanceKM ?? setDist
        let kcal = detail?.estimatedCalories ?? run?.calories ?? setKcal
        let avgHR = detail?.avgHeartRate ?? run?.avgHeartRate
        let avgSpeed = detail?.avgSpeedKMH ?? 0
        let avgIncline = detail?.avgInclinePercent ?? 0
        let machine = detail?.machine
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: machine?.symbol ?? "figure.mixed.cardio")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(BojiColor.emerald)
                Text(detail != nil ? "\(detail!.displayTitle)  有氧核心数据" : "有氧训练核心数据")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(BojiColor.textPrimary)
            }

            ClubCard {
                VStack(alignment: .leading, spacing: 14) {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                        if elev >= 1 || machine?.usesElevationPrimary == true {
                            cardioMetricTile(title: "累计爬升", value: "\(Int(elev.rounded()))", unit: "m")
                        } else if dist > 0 {
                            cardioMetricTile(title: "累计距离", value: String(format: "%.2f", dist), unit: "km")
                        } else {
                            cardioMetricTile(title: "训练时长", value: durationHeroText, unit: "")
                        }
                        cardioMetricTile(title: detail?.caloriesMeasuredByWatch == true ? "手表消耗" : "估算消耗", value: kcal >= 1 ? "\(Int(kcal.rounded()))" : "—", unit: "kcal")
                        cardioMetricTile(title: "平均心率", value: avgHR.map { "\($0)" } ?? "—", unit: avgHR != nil ? "bpm" : "")
                        if let maxHR = detail?.maxHeartRate ?? run?.maxHeartRate {
                            cardioMetricTile(title: "最高心率", value: "\(maxHR)", unit: "bpm")
                        }
                        if avgSpeed > 0 {
                            cardioMetricTile(title: "平均速度", value: String(format: "%.1f", avgSpeed), unit: "km/h")
                        }
                        if avgIncline > 0, let m = machine {
                            let metricTitle = m.secondaryControlLabel.replacingOccurrences(of: " %", with: "")
                            if m.usesIntensityPicker {
                                cardioMetricTile(title: metricTitle, value: m.intensityLabel(for: avgIncline), unit: "")
                            } else if m.secondaryUnit == "%" {
                                cardioMetricTile(title: metricTitle, value: String(format: "%.1f", avgIncline), unit: m.secondaryUnit)
                            } else {
                                cardioMetricTile(title: metricTitle, value: "\(Int(avgIncline.rounded()))", unit: m.secondaryUnit)
                            }
                        }
                        if dist > 0 && (elev >= 1 || machine?.usesElevationPrimary == true) {
                            cardioMetricTile(title: "等效距离", value: String(format: "%.2f", dist), unit: "km")
                        }
                    }

                    if let segments = detail?.segments, segments.count > 1 {
                        Divider().overlay(BojiColor.divider)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(Self.cardioSegmentsHeader(machine: machine, count: segments.count))
                                .font(.caption.weight(.bold))
                                .foregroundStyle(BojiColor.textSecondary)
                            ForEach(Array(segments.prefix(8).enumerated()), id: \.element.id) { idx, seg in
                                let dur = max(1, seg.endSecond - seg.startSecond)
                                HStack {
                                    Text("第 \(idx + 1) 段  \(BojiCardioMath.clockLabel(seconds: dur))")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(BojiColor.textSecondary)
                                    Spacer()
                                    Text(Self.cardioSegmentDetail(machine: machine, segment: seg))
                                        .font(.caption.weight(.semibold).monospacedDigit())
                                        .foregroundStyle(BojiColor.textPrimary)
                                }
                            }
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private static func cardioSegmentsHeader(machine: BojiCardioMachineKind?, count: Int) -> String {
        guard let m = machine else { return "速度 / 坡度分段记录（\(count) 段）" }
        let secTitle = m.secondaryControlLabel.replacingOccurrences(of: " %", with: "")
        if m.supportsSpeed && m.supportsIncline { return "速度 / \(secTitle)分段记录（\(count) 段）" }
        if m.supportsIncline { return "\(secTitle)分段记录（\(count) 段）" }
        return "分段记录（\(count) 段）"
    }

    private static func cardioSegmentDetail(machine: BojiCardioMachineKind?, segment seg: CardioIntervalSegment) -> String {
        guard let m = machine else {
            return String(format: "%.1f km/h，坡度 %.1f%%", seg.speedKMH, seg.inclinePercent)
        }
        var items: [String] = []
        if m.supportsSpeed && seg.speedKMH > 0 {
            items.append(m == .cycling ? "\(Int(seg.speedKMH.rounded())) km/h" : String(format: "%.1f km/h", seg.speedKMH))
        }
        if m.supportsIncline {
            let secTitle = m.secondaryControlLabel.replacingOccurrences(of: " %", with: "")
            if m.secondaryUnit == "%" {
                items.append("\(secTitle) " + String(format: "%.1f%%", seg.inclinePercent))
            } else {
                let cleanLabel = secTitle.hasSuffix(m.secondaryUnit) ? String(secTitle.dropLast(m.secondaryUnit.count)) : secTitle
                items.append("\(cleanLabel) \(Int(seg.inclinePercent.rounded())) \(m.secondaryUnit)")
            }
        } else if m.usesIntensityPicker {
            items.append(m.intensityLabel(for: seg.inclinePercent))
        }
        return items.joined(separator: "，")
    }

    private func cardioMetricTile(title: String, value: String, unit: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(BojiColor.textSecondary)
            HStack(alignment: .lastTextBaseline, spacing: 2) {
                Text(value)
                    .font(.system(size: 22, weight: .black, design: .rounded).monospacedDigit())
                    .foregroundStyle(BojiColor.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if !unit.isEmpty {
                    Text(unit)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(BojiColor.textSecondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(BojiColor.subtleSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: - 2B. 力量训练详细信息圆环看板 (对标 IMG_2497.jpg)

    private var fitnessRingDetailCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 4) {
                Text("体能训练详细信息")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(BojiColor.textPrimary)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(BojiColor.textSecondary)
            }

            ClubCard {
                HStack(alignment: .center, spacing: 16) {
                    VStack(alignment: .leading, spacing: 14) {
                        if let summary {
                            let completed = summary.completedSets
                            let target = summary.targetSets ?? completed
                            let total = max(1, target)
                            let ratio = Int((Double(completed) / Double(total) * 100).rounded())

                            VStack(alignment: .leading, spacing: 3) {
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Circle()
                                        .stroke(Color.primary.opacity(0.75), lineWidth: 2.5)
                                        .frame(width: 9, height: 9)
                                    Text("\(completed)/\(total)")
                                        .font(.system(size: 28, weight: .black, design: .rounded).monospacedDigit())
                                        .foregroundStyle(BojiColor.textPrimary)
                                }
                                Text("完成 \(ratio)%")
                                    .font(.caption.weight(.bold).monospacedDigit())
                                    .foregroundStyle(BojiColor.textPrimary)
                                Text("完成动作与组数")
                                    .font(.caption2)
                                    .foregroundStyle(BojiColor.textSecondary)
                            }

                            let timeRatio = min(100, Int((Double(durationSecondsValue) / 3600.0 * 100.0).rounded()))
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Circle()
                                        .stroke(Color.primary.opacity(0.55), lineWidth: 2.5)
                                        .frame(width: 9, height: 9)
                                    Text(durationHeroText)
                                        .font(.system(size: 22, weight: .black, design: .rounded).monospacedDigit())
                                        .foregroundStyle(BojiColor.textSecondary)
                                }
                                Text("时长 \(timeRatio)%")
                                    .font(.caption.weight(.bold).monospacedDigit())
                                    .foregroundStyle(BojiColor.textPrimary)
                                Text("按 60 分钟算")
                                    .font(.caption2)
                                    .foregroundStyle(BojiColor.textSecondary)
                            }
                        }
                    }

                    Spacer()

                    if let summary {
                        let totalTarget = max(1, summary.targetSets ?? summary.completedSets)
                        let completedRatio = Double(summary.completedSets) / Double(totalTarget)
                        let timeRatio = min(1.0, Double(durationSecondsValue) / 3600.0)
                        AppleFitnessDualRingsView(
                            outerProgress: completedRatio,
                            innerProgress: timeRatio,
                            size: 118
                        )
                    }
                }
                .padding(.vertical, 6)
            }
        }
    }

    // MARK: - 3. 耗能 ⓘ 与 Apple 健身评级卡片

    private var effortRatingCard: some View {
        Button {
            BojiHaptics.tick()
            activeSheet = .effort
        } label: {
            ClubCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("耗能")
                            .font(.headline.weight(.bold))
                            .foregroundStyle(BojiColor.textPrimary)
                        Spacer()
                        if health.writeWorkoutsEnabled || health.hasWrittenWorkout(sessionID) {
                            HStack(spacing: 4) {
                                Image(systemName: "heart.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.red)
                                Text("已同步 Apple 健身")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(BojiColor.textSecondary)
                            }
                        }
                    }

                    HStack(alignment: .bottom, spacing: 14) {
                        VStack(alignment: .leading, spacing: 4) {
                            if let rating = effortRating {
                                HStack(spacing: 6) {
                                    Text("\(rating)")
                                        .font(.system(size: 28, weight: .black, design: .rounded).monospacedDigit())
                                        .foregroundStyle(BojiColor.textPrimary)
                                    Text(effortRatingLabel(rating))
                                        .font(.headline.weight(.semibold))
                                        .foregroundStyle(BojiColor.textPrimary)
                                }
                                Text("点按可重新调整本次训练耗能感受")
                                    .font(.caption)
                                    .foregroundStyle(BojiColor.textSecondary)
                            } else {
                                HStack(spacing: 6) {
                                    Image(systemName: "plus.circle")
                                        .font(.title3.weight(.semibold))
                                    Text("添加耗能")
                                        .font(.title3.weight(.semibold))
                                }
                                .foregroundStyle(BojiColor.textSecondary)
                                Text("记录这次练得有多累，自动校准训练负荷")
                                    .font(.caption)
                                    .foregroundStyle(BojiColor.textTertiary)
                            }
                        }

                        Spacer()

                        // 右侧阶梯条形图 (对标 IMG_2497.jpg)
                        HStack(alignment: .bottom, spacing: 5) {
                            ForEach(0..<6, id: \.self) { idx in
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(effortBarColor(idx))
                                    .frame(width: 9, height: CGFloat(14 + idx * 7))
                            }
                        }
                        .frame(height: 52, alignment: .bottom)
                    }
                }
                .padding(.vertical, 4)
            }
            // #13：已评级时卡片底色跟随档位（轻柔的同色系底，不影响文字可读性）。
            // ClubCard 自带不透明底，所以用叠加层上色。
            .overlay {
                if let rating = effortRating {
                    RoundedRectangle(cornerRadius: ClubUI.cardRadius, style: .continuous)
                        .fill(BojiEffortPalette.accent(rating).opacity(0.13))
                        .overlay(RoundedRectangle(cornerRadius: ClubUI.cardRadius, style: .continuous)
                            .stroke(BojiEffortPalette.accent(rating).opacity(0.35), lineWidth: 1))
                        .allowsHitTesting(false)
                }
            }
            .animation(.easeInOut(duration: 0.3), value: effortRating)
            // BUILD187 #9：刚结束时不再自动弹出评级（会打断撒花），只让这张卡描边轻轻亮两下提示。
            .overlay {
                RoundedRectangle(cornerRadius: ClubUI.cardRadius, style: .continuous)
                    .stroke(BojiColor.textPrimary.opacity(effortNudge ? 0.35 : 0), lineWidth: 1.5)
                    .allowsHitTesting(false)
            }
        }
        .buttonStyle(.bojiTap)
    }

    private func effortBarColor(_ index: Int) -> Color {
        guard let rating = effortRating else { return Color.primary.opacity(0.14) }
        let activeBars = max(1, Int((Double(rating) / 10.0 * 6.0).rounded()))
        return index < activeBars ? BojiEffortPalette.accent(rating) : Color.primary.opacity(0.14)
    }

    private func effortRatingLabel(_ score: Int) -> String {
        switch score {
        case 1...2: return "极轻松"
        case 3...4: return "轻松"
        case 5...6: return "适中"
        case 7...8: return "较吃力"
        case 9...10: return "极度吃力"
        default: return "未评级"
        }
    }

    // MARK: - 4. 逐组实际记录与动作列表

    private func setKindInsight(working: Int, warmups: Int, failures: Int, drops: Int) -> String {
        var parts: [String] = ["有效组 \(working) 组"]
        if warmups > 0 { parts.append("热身 \(warmups) 组不计入训练量和个人纪录") }
        if failures > 0, working > 0 {
            let ratio = Int((Double(failures) / Double(working) * 100).rounded())
            parts.append(ratio >= 40 ? "力竭组占 \(ratio)%，偏多，下次留 1–2 次余力更利于恢复" : "力竭组占 \(ratio)%")
        }
        if drops > 0 { parts.append("递减 \(drops) 组增加了累积负荷") }
        return parts.joined(separator: "；") + "。"
    }

    private func detailedSetsCard(_ summary: ClubWorkoutSummary) -> some View {
        let allExpanded = !summary.exercises.isEmpty && summary.exercises.allSatisfy { b180ExpandedExercises.contains($0.id) }
        return ClubCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Text("逐组记录明细")
                        .font(.headline)
                        .foregroundStyle(BojiColor.textPrimary)
                    Text("\(summary.exercises.count) 项")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(BojiColor.textSecondary)
                    Spacer()
                    if !summary.exercises.isEmpty {
                        Button {
                            BojiHaptics.tick()
                            withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                                if allExpanded {
                                    b180ExpandedExercises.removeAll()
                                } else {
                                    b180ExpandedExercises = Set(summary.exercises.map(\.id))
                                }
                            }
                        } label: {
                            Text(allExpanded ? "全部收起" : "全部展开")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(BojiColor.actionBlue)
                        }
                        .buttonStyle(.bojiTap)
                    }
                }

                // 组类型分布：让热身 / 力竭 / 递减的选择在结束页也能看到。
                let completed = summary.exercises.flatMap(\.sets).filter(\.validCompletion)
                let working = completed.filter { ($0.setKind ?? .working) != .warmup }
                let warmups = completed.count - working.count
                let failures = working.filter { $0.setKind == .failure }.count
                let drops = working.filter { $0.setKind == .dropSet }.count
                if warmups + failures + drops > 0 {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            let kindCounts: [(kind: TrainingSetKind, count: Int)] = [(.warmup, warmups), (.failure, failures), (.dropSet, drops)].filter { $0.count > 0 }
                            ForEach(Array(kindCounts.enumerated()), id: \.offset) { _, item in
                                let kind = item.kind
                                let count = item.count
                                HStack(spacing: 4) {
                                    Text(kind.letter).font(.caption2.weight(.heavy))
                                    Text("\(kind.title) \(count)").font(.caption2.weight(.semibold))
                                }
                                .foregroundStyle(kind.tint)
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(kind.tint.opacity(0.12), in: Capsule())
                            }
                            Spacer(minLength: 0)
                        }
                        Text(setKindInsight(working: working.count, warmups: warmups, failures: failures, drops: drops))
                            .font(.caption)
                            .foregroundStyle(BojiColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(12)
                    .background(BojiColor.subtleSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }

                let rhythmRestMap = sessionRhythm.exerciseAvgRest
                ForEach(summary.exercises) { exercise in
                    let stub = exercise.asExerciseStub
                    let expanded = b180ExpandedExercises.contains(exercise.id)
                    let avgRest = rhythmRestMap[exercise.id]
                    let statusTag = exerciseStatusTag(for: exercise.id, in: summary.comparisons)
                    VStack(alignment: .leading, spacing: 10) {
                        exerciseDetailHeader(
                            exercise: exercise,
                            stub: stub,
                            expanded: expanded,
                            avgRest: avgRest,
                            statusTag: statusTag
                        )

                        if expanded {
                            VStack(spacing: 6) {
                                ForEach(Array(exercise.sets.enumerated()), id: \.element.id) { index, set in
                                    exerciseDetailSetRow(index: index, set: set, stub: stub)
                                }
                            }
                            .padding(.leading, 54)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                        }
                    }
                    .padding(.vertical, 4)

                    if exercise.id != summary.exercises.last?.id {
                        Divider().overlay(BojiColor.divider)
                    }
                }
            }
        }
    }

    private func exerciseStatusTag(for exerciseID: UUID, in comparisons: [ClubWorkoutComparison]) -> (text: String, tint: Color)? {
        let matched = comparisons.filter { $0.exerciseID == exerciseID && $0.comparable && $0.priorValue > 0 }
        guard !matched.isEmpty else { return nil }
        let curr = matched.reduce(0) { $0 + $1.currentValue }
        let prev = matched.reduce(0) { $0 + $1.priorValue }
        guard prev > 0 else { return nil }
        let deltaPct = Int(((Double(curr - prev) / Double(prev)) * 100.0).rounded())
        if deltaPct >= 3 { return ("+\(deltaPct)%", BojiColor.emerald) }
        if deltaPct <= -5 { return ("\(deltaPct)%", BojiColor.textSecondary) }
        return ("正常", Color.orange)
    }

    private func formatExerciseVolume(_ kg: Double) -> String {
        if kg >= 10000 {
            return (kg / 1000.0).formatted(.number.precision(.fractionLength(1))) + " 吨"
        }
        let rounded1 = (kg * 10.0).rounded() / 10.0
        if abs(rounded1 - rounded1.rounded()) < 0.05 {
            return "\(Int(rounded1.rounded())) kg 容量"
        }
        return "\(rounded1.formatted(.number.grouping(.never).precision(.fractionLength(1)))) kg 容量"
    }

    private func formatRestClock(_ seconds: Int) -> String {
        let s = max(0, seconds)
        return String(format: "%02d:%02d", s / 60, s % 60)
    }

    private func exerciseDetailHeader(
        exercise: ClubWorkoutLoggedExercise,
        stub: Exercise,
        expanded: Bool,
        avgRest: Int?,
        statusTag: (text: String, tint: Color)?
    ) -> some View {
        let volume = stub.totalVolume
        let unit = stub.effectiveWeightUnit
        let perSide = stub.effectivePerSideLoad || stub.effectiveUnilateral
        let doneCount = exercise.sets.filter(\.validCompletion).count
        return Button {
            BojiHaptics.tick()
            withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                if expanded { b180ExpandedExercises.remove(exercise.id) } else { b180ExpandedExercises.insert(exercise.id) }
            }
        } label: {
            HStack(alignment: .center, spacing: 10) {
                BojiExerciseThumb(exercise: stub, side: 44)
                    .clipShape(Circle())
                    .overlay(Circle().strokeBorder(BojiColor.borderHairline, lineWidth: 0.5))

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(exercise.name)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(BojiColor.textPrimary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text("\(doneCount)/\(exercise.sets.count) 组")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(BojiColor.textTertiary)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(BojiColor.textTertiary)
                            .rotationEffect(.degrees(expanded ? 180 : 0))
                    }

                    HStack(spacing: 8) {
                        if volume > 0 {
                            Text(formatExerciseVolume(volume))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(BojiColor.textSecondary)
                        } else if !expanded {
                            Text(B180SummaryText.collapsedLine(exercise.sets, unit: unit, perSide: perSide))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(BojiColor.textSecondary)
                                .lineLimit(1)
                        }
                        if let statusTag {
                            Text(statusTag.text)
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(statusTag.tint)
                        }
                        if !expanded, volume > 0 {
                            Text("\(B180SummaryText.collapsedLine(exercise.sets, unit: unit, perSide: perSide))")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(BojiColor.textTertiary)
                                .lineLimit(1)
                        } else if let avgRest, avgRest > 0, !expanded {
                            Text("均休 \(Self.formatRestShort(avgRest))")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(BojiColor.actionBlue)
                        }
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.bojiTapRow)
        .accessibilityHint(expanded ? "收起每组明细" : "展开每组明细")
    }

    private func exerciseDetailSetRow(index: Int, set: TrainingSet, stub: Exercise) -> some View {
        let kind = set.setKind ?? .working
        return HStack(alignment: .center, spacing: 8) {
            Text(kind == .working ? "\(index + 1)" : kind.letter)
                .font(.caption.weight(kind == .working ? .medium : .bold).monospacedDigit())
                .foregroundStyle(kind == .working ? BojiColor.textTertiary : kind.tint)
                .frame(width: 20, alignment: .leading)

            if set.validCompletion {
                if let trackID = set.runTrackID, let runRec = BojiRunTrackStore.shared.record(id: trackID) {
                    Button {
                        activeSheet = .runRecord(runRec)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "figure.run")
                            Text(set.cardioSummaryLabel.isEmpty ? "\(runRec.distanceKM.formatted(.number.precision(.fractionLength(2)))) km" : set.cardioSummaryLabel)
                                .monospacedDigit()
                        }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(BojiColor.emerald)
                    }
                    .buttonStyle(.bojiTap)
                } else if set.hasCardioMetrics || (set.durationSeconds != nil && !set.cardioSummaryLabel.isEmpty) {
                    Text(set.cardioSummaryLabel.isEmpty ? "\(set.durationSeconds ?? 0) 秒" : set.cardioSummaryLabel)
                        .font(.subheadline.weight(.medium).monospacedDigit())
                        .foregroundStyle(BojiColor.textPrimary)
                } else {
                    styledSetWeightText(set: set, stub: stub)
                }

                Spacer(minLength: 6)

                Image(systemName: "checkmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(ClubBrand.accent)

                Group {
                    if let restSec = set.actualRestSeconds, restSec >= 1 {
                        Text(formatRestClock(restSec))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(BojiColor.textSecondary)
                    } else {
                        Text("")
                    }
                }
                .frame(width: 44, alignment: .trailing)
            } else {
                Text("未完成")
                    .font(.caption)
                    .foregroundStyle(BojiColor.textTertiary)
                Spacer()
            }
        }
        .padding(.vertical, 2)
    }

    /// 「(左 20 + 右 20) kg × 10」这类粗细混排：每段先定成 Text 再逐段拼。
    /// 原来 6 段 `Text + Text` 写在一个表达式里，编译器类型推断超时；
    /// 着色用 foregroundColor —— 返回 Text 的 foregroundStyle 要 iOS 17，部署目标是 16。
    private func setWeightLine(_ parts: [(String, Bool)]) -> Text {
        var line = Text(verbatim: "")
        for (content, strong) in parts {
            let piece: Text
            if strong {
                piece = Text(verbatim: content)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(BojiColor.textPrimary)
            } else {
                piece = Text(verbatim: content)
                    .font(.caption)
                    .foregroundColor(BojiColor.textSecondary)
            }
            line = line + piece
        }
        return line
    }

    @ViewBuilder
    private func styledSetWeightText(set: TrainingSet, stub: Exercise) -> some View {
        let unit = stub.effectiveWeightUnit
        if let sec = set.durationSeconds {
            Text("\(sec) 秒")
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(BojiColor.textPrimary)
        } else if set.isSplitSides {
            let lw = unit.formatDisplay(set.leftWeight ?? set.weight)
            let rw = unit.formatDisplay(set.rightWeight ?? set.weight)
            let lr = set.leftReps ?? set.reps
            let rr = set.rightReps ?? set.reps
            if (set.leftWeight ?? set.weight) <= 0 && (set.rightWeight ?? set.weight) <= 0 {
                Text(lr == rr ? "左/右各 \(lr) 次" : "左 \(lr) + 右 \(rr) 次")
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(BojiColor.textPrimary)
            } else if lr == rr {
                setWeightLine([("(左", false), (lw, true), ("+右", false), (rw, true), (") \(unit.label) × ", false), ("\(lr)", true)])
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            } else {
                Text("(左\(lw)×\(lr) + 右\(rw)×\(rr)) \(unit.label)")
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(BojiColor.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        } else if set.weight > 0 {
            let w = unit.formatDisplay(set.weight)
            if stub.effectivePerSideLoad || stub.effectiveUnilateral {
                setWeightLine([("(左", false), (w, true), ("+右", false), (w, true), (") \(unit.label) × ", false), ("\(set.reps)", true)])
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            } else {
                setWeightLine([(w, true), (" \(unit.label) × ", false), ("\(set.reps)", true)])
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
        } else {
            Text("\(set.reps) 次")
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(BojiColor.textPrimary)
        }
    }

    // MARK: - 5. 历史对比

    private func comparisonSection(_ summary: ClubWorkoutSummary) -> some View {
        let comparisons = summary.comparisons
        return BojiCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    Text("与上次同动作比较")
                        .font(.headline)
                        .foregroundStyle(BojiColor.textPrimary)
                    if !comparisons.isEmpty {
                        Text("\(comparisons.count) 项")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                    Spacer()
                }

                if comparisons.isEmpty {
                    Text("暂无同动作的历史对比数据，完成下一次同类训练后这里会自动呈现进步幅度。")
                        .font(.subheadline)
                        .foregroundStyle(BojiColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, 6)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(comparisons) { item in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(item.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(BojiColor.textPrimary)
                                    Spacer()
                                    let diff = item.currentValue - item.priorValue
                                    Text("较上次 \(diff >= 0 ? "+" : "")\(diff) \(item.unit)")
                                        .font(.caption.weight(.semibold).monospacedDigit())
                                        .foregroundStyle(diff >= 0 ? BojiColor.emerald : Color.orange)
                                }
                                Text("上次记录于 \(item.priorDate)  \(item.priorSets) 组")
                                    .font(.caption2)
                                    .foregroundStyle(BojiColor.textTertiary)
                            }
                            .padding(.vertical, 4)
                            if item.id != comparisons.last?.id {
                                Divider().overlay(BojiColor.divider)
                            }
                        }
                    }
                }
            }
        }
    }

    private func posterData() -> BojiWorkoutPosterData? {
        let day = store.log(for: date)
        // v13 #13：严格限定当前场次动作（绝不串入同日其它/已取消场次）。
        // v18.12：海报数据全面核对——
        //   · 只有热身组的动作不算一个动作（原来会多出一个「动作」，组数还把热身组算进去）；
        //   · 同一个动作在这一场里出现两次（换动作又换回来、手表同步补了一条、加了两遍）合并成一项，组数相加；
        //   · 力量和有氧分开：海报上「N 个动作 / MOVES」只数力量动作，有氧单独显示，不再把一段热身跑步也算成一个动作。
        let exercises = scopedSessionExercises
        struct PosterGroup { var exercise: Exercise; var sets: [TrainingSet] }
        var strength: [PosterGroup] = []
        var cardio: [Exercise] = []
        for exercise in exercises {
            let validSets = exercise.sets.filter(\.validCompletion)
            guard !validSets.isEmpty else { continue }
            if exercise.isCardioExercise {
                cardio.append(exercise)
                continue
            }
            let working = validSets.filter { $0.setKind != .warmup }
            guard !working.isEmpty else { continue }
            let key = ClubExerciseIdentity.of(exercise) ?? ("name/" + exercise.displayName)
            if let index = strength.firstIndex(where: { (ClubExerciseIdentity.of($0.exercise) ?? ("name/" + $0.exercise.displayName)) == key }) {
                strength[index].sets += working
            } else {
                strength.append(PosterGroup(exercise: exercise, sets: working))
            }
        }
        guard !strength.isEmpty || !cardio.isEmpty else { return nil }
        var items: [BojiWorkoutPosterData.Item] = strength.map { group in
            let exercise = group.exercise
            return BojiWorkoutPosterData.Item(
                name: exercise.effectiveUnilateral ? "\(exercise.displayName)（单侧）" : exercise.displayName,
                sets: group.sets.count,
                best: Self.posterBestSet(group.sets, unilateral: exercise.effectiveUnilateral, unit: exercise.effectiveWeightUnit, perSide: exercise.effectivePerSideLoad),
                isCardio: false
            )
        }
        items += cardio.map { exercise in
            let validSets = exercise.sets.filter(\.validCompletion)
            let cardioBest: String = {
                if let part = B180SessionDescriptor.cardioParts([exercise]).first {
                    let text = B180SessionDescriptor.fullText(part, includeTitle: false)
                    if !text.isEmpty { return text }
                }
                let labels = validSets.map(\.cardioSummaryLabel).filter { !$0.isEmpty }
                if !labels.isEmpty { return labels.joined(separator: " ") }
                let secs = validSets.compactMap(\.durationSeconds).reduce(0, +)
                return secs >= 60 ? "\(secs / 60)分钟" : (secs > 0 ? "\(secs)秒" : "已完成")
            }()
            return BojiWorkoutPosterData.Item(name: exercise.displayName, sets: 0, best: cardioBest, isCardio: true)
        }
        let strengthTotalSets = strength.reduce(0) { $0 + $1.sets.count }
        let volume = exercises.filter { !$0.isCardioExercise }.reduce(0.0) { $0 + $1.totalVolume }
        var minutes: Int?
        if let session = sessionRecord, let start = session.startedAt {
            let end = session.endedAt ?? session.savedAt ?? Date()
            let clampedSecs = min(12 * 60 * 60, max(60, Int(end.timeIntervalSince(start) - session.pausedSeconds(through: end))))
            minutes = max(1, clampedSecs / 60)
        } else if let start = day.workoutStartedAt {
            let clampedSecs = min(12 * 60 * 60, max(60, Int((day.workoutEndedAt ?? day.workoutSavedAt ?? Date()).timeIntervalSince(start))))
            minutes = max(1, clampedSecs / 60)
        }
        // 标题按组数最多的部位排（原来按动作出现顺序，第一个动作是热身的小部位时标题就不对）。
        var muscleCount: [String: Int] = [:]
        for group in strength where !group.exercise.muscle.isEmpty && group.exercise.muscle != "有氧" {
            muscleCount[group.exercise.muscle, default: 0] += group.sets.count
        }
        let muscles = muscleCount.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map(\.key)
        let title: String
        if muscles.isEmpty { title = strength.isEmpty ? "有氧训练" : "力量训练" }
        else { title = muscles.prefix(3).joined(separator: "、") + "日" }
        // v28 P1-4：海报 PR 数量与完成页顶部 BojiSessionRecordsCard 统一（均取 sessionRecords.count）。
        let prs = sessionRecords.count
        // 第几场：之前每天确认过的场次 + 今天这一场排第几（原来按「有训练的天数」算，一天练两场编号会重复）。
        let today = ClubDates.key(date)
        var sessionNumber = 0
        for (key, value) in store.state.days where key < today && value.hasConfirmedTraining {
            sessionNumber += max(1, (value.workoutSessions ?? []).filter { $0.savedAt != nil && $0.cancelledAt == nil }.count)
        }
        let todaySessions = (day.workoutSessions ?? [])
            .filter { ($0.savedAt != nil && $0.cancelledAt == nil) || $0.id == sessionID }
            .sorted { ($0.startedAt ?? .distantPast) < ($1.startedAt ?? .distantPast) }
        sessionNumber += (todaySessions.firstIndex { $0.id == sessionID } ?? max(0, todaySessions.count - 1)) + 1
        let nickname = store.state.profile.nickname
        let posterKM = realRunRecord?.distanceKM ?? {
            let d = cardio.flatMap(\.sets).filter(\.validCompletion).compactMap(\.distanceKM).reduce(0, +)
            return d > 0 ? d : nil
        }()
        return BojiWorkoutPosterData(date: date, title: title, durationMinutes: minutes, sets: strengthTotalSets,
                                     volumeKG: volume, items: items, km: posterKM, prCount: prs,
                                     sessionNumber: sessionNumber, nickname: nickname.isEmpty ? nil : nickname,
                                     muscleSets: B180MuscleHeatMap.sets(from: exercises),
                                     finishedAt: sessionRecord?.endedAt ?? sessionRecord?.savedAt ?? day.workoutEndedAt ?? day.workoutSavedAt,
                                     soundtrack: BojiSessionSoundtrack.titles(for: sessionID))
    }

    private static func posterBestSet(_ sets: [TrainingSet], unilateral: Bool = false, unit: ExerciseWeightUnit = .kg, perSide: Bool = false) -> String {
        if !sets.isEmpty, sets.allSatisfy({ $0.durationSeconds != nil }), let timed = sets.compactMap(\.durationSeconds).max() {
            return timed >= 60 ? "\(timed / 60)分\(timed % 60 == 0 ? "" : "\(timed % 60)秒")" : "\(timed)秒"
        }
        if let cardioLabel = sets.first(where: { !$0.cardioSummaryLabel.isEmpty })?.cardioSummaryLabel, sets.allSatisfy(\.isTimedOrCardio) {
            return cardioLabel
        }
        guard let top = sets.max(by: { $0.effectiveWeight == $1.effectiveWeight ? $0.effectiveReps < $1.effectiveReps : $0.effectiveWeight < $1.effectiveWeight }) else { return "" }
        if top.effectiveWeight > 0 {
            let w = unit.formatDisplay(top.effectiveWeight)
            if perSide || unilateral {
                return "\(w)+\(w)\(unit.label)×\(top.effectiveReps)"
            }
            return "\(w)\(unit.label)×\(top.effectiveReps)"
        }
        return (unilateral ? "单侧 " : "") + String(top.effectiveReps) + "次"
    }

    private func buildShareDraft(_ summary: ClubWorkoutSummary, volume: Double, km: Double, floors: Int) -> ShareDraft {
        let strengthExercises = scopedSessionExercises.filter { !$0.isCardioExercise && $0.sets.contains(where: \.validCompletion) }
        let workingSets = strengthExercises.reduce(0) { acc, ex in
            let w = ex.sets.filter { $0.validCompletion && $0.setKind != .warmup }.count
            return acc + (w > 0 ? w : ex.sets.filter(\.validCompletion).count)
        }
        let totalVolume = scopedSessionExercises.reduce(0.0) { $0 + $1.totalVolume }
        let resolvedVolume = totalVolume > 0 ? totalVolume : volume
        var stats: [String] = []
        if workingSets > 0 {
            stats.append("完成 \(workingSets) 组，\(summary.exercises.count) 个动作")
        } else {
            stats.append("完成 \(summary.exercises.count) 项有氧训练")
        }
        if resolvedVolume > 0 { stats.append("总容量 \(Int(resolvedVolume.rounded())) kg") }
        if km > 0 { stats.append("有氧 \(String(format: "%.2f", km)) km") }
        let lines = summary.exercises.prefix(6).map { ex in
            let done = ex.sets.filter(\.validCompletion)
            let working = done.filter { $0.setKind != .warmup }
            let count = working.isEmpty ? done.count : working.count
            return "• \(ex.name)：完成 \(count) 组"
        }
        return ShareDraft(
            card: ShareCardView(
                title: "训练记录  \(summary.date)",
                headline: lines.joined(separator: "\n"),
                stats: stats,
                tagline: "BOJI CLUB",
                identity: store.state.profile,
                brandSymbol: "figure.strengthtraining.traditional",
                footerLabel: "BOJI CLUB  已确认记录",
                themeBadge: theme.badgeSymbol,
                themeTint: theme.accent
            ),
            ownerID: store.editingAccountID
        )
    }

    private func renderStaticMapSnapshot() async {
        guard let coord = resolvedCoordinate else { return }
        let coords = runPolylineCoordinates
        let options = MKMapSnapshotter.Options()
        options.region = MKCoordinateRegion(
            center: coord,
            span: MKCoordinateSpan(
                latitudeDelta: coords.count > 1 ? 0.012 : 0.006,
                longitudeDelta: coords.count > 1 ? 0.012 : 0.006
            )
        )
        options.size = CGSize(width: 430, height: 270)
        options.scale = max(2.0, displayScale)
        options.pointOfInterestFilter = .excludingAll
        options.showsBuildings = false
        let snapshotter = MKMapSnapshotter(options: options)
        guard let snapshot = try? await snapshotter.start() else { return }
        guard !Task.isCancelled else { return }
        if coords.count >= 2 {
            let renderer = UIGraphicsImageRenderer(size: options.size)
            let rendered = renderer.image { _ in
                snapshot.image.draw(at: .zero)
                let path = UIBezierPath()
                for (idx, pt) in coords.enumerated() {
                    let point = snapshot.point(for: pt)
                    if idx == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
                UIColor(red: 0.16, green: 0.84, blue: 0.53, alpha: 1.0).setStroke()
                path.lineWidth = 4.5
                path.lineCapStyle = .round
                path.lineJoinStyle = .round
                path.stroke()
            }
            mapSnapshotImage = rendered
        } else {
            mapSnapshotImage = snapshot.image
        }
    }
}

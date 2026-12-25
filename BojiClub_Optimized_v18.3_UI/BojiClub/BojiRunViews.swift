import SwiftUI
import MapKit
import Charts
import CoreLocation
import UniformTypeIdentifiers

// MARK: - 矢量轨迹缩略图与海报轨迹绘制

struct RunRouteShape: Shape {
    let points: [RunTrackPoint]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let sampled = BojiRunMath.downsamplePoints(points, maxCount: 120)
        guard sampled.count >= 2 else { return path }
        let lats = sampled.map(\.latitude)
        let lons = sampled.map(\.longitude)
        guard let minLat = lats.min(), let maxLat = lats.max(),
              let minLon = lons.min(), let maxLon = lons.max() else { return path }

        let latSpan = max(0.0004, maxLat - minLat)
        let lonSpan = max(0.0004, maxLon - minLon)
        let inset: CGFloat = 10
        let drawW = max(1, rect.width - inset * 2)
        let drawH = max(1, rect.height - inset * 2)
        let scale = min(drawW / lonSpan, drawH / latSpan)
        let xOffset = inset + (drawW - lonSpan * scale) / 2
        let yOffset = inset + (drawH - latSpan * scale) / 2

        for (idx, pt) in sampled.enumerated() {
            let x = xOffset + (pt.longitude - minLon) * scale
            let y = rect.height - (yOffset + (pt.latitude - minLat) * scale)
            let p = CGPoint(x: x, y: y)
            if idx == 0 {
                path.move(to: p)
            } else {
                path.addLine(to: p)
            }
        }
        return path
    }
}

struct RunRoutePreviewCanvas: View {
    let record: BojiRunRecord
    var compact: Bool = false

    private var sampledPoints: [RunTrackPoint] {
        BojiRunMath.downsamplePoints(record.points, maxCount: 100)
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: compact ? 14 : 18, style: .continuous)
                .fill(BojiColor.subtleSurface)

            if sampledPoints.count >= 2 {
                GeometryReader { geo in
                    let coords = normalizedPoints(in: geo.size)
                    ZStack {
                        RunRouteShape(points: sampledPoints)
                            .stroke(BojiColor.emerald.opacity(0.22), style: StrokeStyle(lineWidth: compact ? 6 : 9, lineCap: .round, lineJoin: .round))
                        RunRouteShape(points: sampledPoints)
                            .stroke(
                                LinearGradient(
                                    colors: [BojiColor.emerald, ClubBrand.accent, .orange],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                ),
                                style: StrokeStyle(lineWidth: compact ? 2.5 : 3.5, lineCap: .round, lineJoin: .round)
                            )
                        if let first = coords.first {
                            Circle()
                                .fill(BojiColor.emerald)
                                .frame(width: compact ? 6 : 8, height: compact ? 6 : 8)
                                .position(first)
                        }
                        if let last = coords.last {
                            Circle()
                                .fill(Color.orange)
                                .overlay(Circle().stroke(.white, lineWidth: 1.5))
                                .frame(width: compact ? 7 : 9, height: compact ? 7 : 9)
                                .position(last)
                        }
                    }
                }
                .padding(compact ? 6 : 12)
            } else {
                VStack(spacing: 4) {
                    Image(systemName: record.mode.icon)
                        .font(compact ? .title3 : .title2)
                        .foregroundStyle(BojiColor.textPrimary)
                    if !compact {
                        Text(record.mode == .treadmill ? "室内跑步机里程记录" : "暂无 GPS 轨迹路线")
                            .font(.caption2)
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                }
            }
        }
    }

    private func normalizedPoints(in size: CGSize) -> [CGPoint] {
        guard sampledPoints.count >= 2 else { return [] }
        let lats = sampledPoints.map(\.latitude)
        let lons = sampledPoints.map(\.longitude)
        guard let minLat = lats.min(), let maxLat = lats.max(),
              let minLon = lons.min(), let maxLon = lons.max() else { return [] }
        let latSpan = max(0.0004, maxLat - minLat)
        let lonSpan = max(0.0004, maxLon - minLon)
        let inset: CGFloat = 10
        let drawW = max(1, size.width - inset * 2)
        let drawH = max(1, size.height - inset * 2)
        let scale = min(drawW / lonSpan, drawH / latSpan)
        let xOffset = inset + (drawW - lonSpan * scale) / 2
        let yOffset = inset + (drawH - latSpan * scale) / 2
        return sampledPoints.map { pt in
            CGPoint(
                x: xOffset + (pt.longitude - minLon) * scale,
                y: size.height - (yOffset + (pt.latitude - minLat) * scale)
            )
        }
    }
}

@MainActor
private func renderRunPosterArtwork(record: BojiRunRecord) -> UIImage? {
    let artwork = ZStack(alignment: .bottomLeading) {
        RunRoutePreviewCanvas(record: record, compact: false)
            .frame(width: 880, height: 300)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        HStack(spacing: 16) {
            Label(record.mode.badge, systemImage: record.mode.icon)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .clubFloatingGlass(in: Capsule())
            Text("\(record.distanceKM.formatted(.number.precision(.fractionLength(2)))) km")
                .font(.headline.monospacedDigit())
            Text(BojiRunMath.paceLabel(secondsPerKM: record.avgPaceSeconds))
                .font(.headline.monospacedDigit())
        }
        .foregroundStyle(BojiColor.textPrimary)
        .padding(18)
    }
    .frame(width: 880, height: 300)

    let renderer = ImageRenderer(content: artwork)
    renderer.scale = 2
    return renderer.uiImage
}

// MARK: - 1. 跑步启动台 (零延迟进入跑步驾驶舱)

private struct PendingRunLaunch {
    let date: Date
    let exerciseID: UUID?
    let title: String
    let mode: BojiRunMode
    let goal: BojiRunGoal
    let autoPause: Bool
    let voiceCoach: Bool
    let airpodsAssist: Bool
    let weightKG: Double
    let store: AppStore
    let watchSync: BojiWatchSyncService
    let airpods: BojiAirPodsMotionService
}

struct BojiRunLaunchSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var health: HealthDataService
    @EnvironmentObject private var watchSync: BojiWatchSyncService
    @EnvironmentObject private var airpods: BojiAirPodsMotionService
    @ObservedObject private var runEngine = BojiRunEngine.shared

    var targetDate: Date = Date()
    var existingExerciseID: UUID? = nil
    var existingExerciseName: String? = nil
    /// #4：指定后进入即为该模式，并隐藏模式切换（从「室内有氧 → 跑步机」或「户外 → 户外跑步」进来）。
    var initialMode: BojiRunMode? = nil

    @State private var selectedMode: BojiRunMode = .outdoor
    @State private var lockedMode: BojiRunMode?
    @State private var selectedGoalKey: String = "free"
    @State private var customDistanceKM: Double = 5.0
    @State private var customMinutes: Int = 30
    @State private var customPaceSec: Int = 330
    @State private var autoPause: Bool = true
    @State private var voiceCoach: Bool = true
    @State private var airpodsAssist: Bool = true
    @State private var showingManualEntry = false
    @State private var showingTCXImporter = false
    @State private var isStartingRun = false
    @State private var pendingLaunch: PendingRunLaunch?
    /// BUILD182 #16：目标滚轮当前停在哪一项、背景地图镜头。
    @State private var goalWheelKey: String?
    @State private var launchMapPositionStorage: Any?
    @available(iOS 17.0, *)
    private var launchMapPosition: Binding<MapCameraPosition> {
        Binding(get: { launchMapPositionStorage as? MapCameraPosition ?? .userLocation(fallback: .automatic) },
                set: { launchMapPositionStorage = $0 })
    }

    private var resolvedGoal: BojiRunGoal {
        switch selectedGoalKey {
        case "3k": return .distanceKM(3)
        case "5k": return .distanceKM(5)
        case "10k": return .distanceKM(10)
        case "30m": return .durationMinutes(30)
        case "custom_dist": return .distanceKM(customDistanceKM)
        case "custom_pace": return .targetPaceSeconds(customPaceSec)
        default: return .free
        }
    }

    private var defaultRunTitle: String {
        if let existingExerciseName, !existingExerciseName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return existingExerciseName
        }
        return selectedMode.title
    }

    var body: some View {
        NavigationStack {
            // BUILD182 #16：重做——实时地图铺满全屏（跑步机是深色跑带），下面一块浮动玻璃面板：
            // 模式 → 横向滚轮选目标（选中项放大）→ 上次这一类跑步 → 三个辅助开关胶囊 → 圆形 GO 键。
            // 原来是「我的」页那种一张张白卡片 + 每个开关一段说明。补录 / 导入仍在右上角菜单。
            ZStack(alignment: .bottom) {
                launchBackdrop
                    .ignoresSafeArea()
                launchPanel
                    .padding(.horizontal, 12)
                    .padding(.bottom, 6)
            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .onDisappear {
                guard let launch = pendingLaunch else { return }
                pendingLaunch = nil
                BojiRunEngine.shared.startRun(
                    date: launch.date,
                    exerciseID: launch.exerciseID,
                    exerciseName: launch.title,
                    mode: launch.mode,
                    goal: launch.goal,
                    autoPause: launch.autoPause,
                    voiceCoach: launch.voiceCoach,
                    airpodsAssist: launch.airpodsAssist,
                    store: launch.store,
                    watchSync: launch.watchSync,
                    airpods: launch.airpods,
                    bodyWeightKG: launch.weightKG
                )
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(BojiColor.textPrimary)
                            .frame(width: 34, height: 34)
                            .b180Control(Circle())
                    }
                    .accessibilityLabel("关闭")
                }
                ToolbarItem(placement: .principal) {
                    if selectedMode == .outdoor {
                        gpsSignalPill(signal: runEngine.gpsSignal)
                    } else {
                        Text("跑步机")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .frame(height: 28)
                            .background(.black.opacity(0.55), in: Capsule())
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    secondaryActionsMenu
                }
            }
            .onAppear {
                goalWheelKey = selectedGoalKey
                // #4：入口指定了模式就直接用；计划里的「跑步机」动作也自动进跑步机模式。
                let requested = initialMode ?? BojiRunMode.requestedLaunchMode
                    ?? (existingExerciseName.map { $0.contains("跑步机") || $0.contains("跑台") } == true ? .treadmill : nil)
                BojiRunMode.requestedLaunchMode = nil
                if let requested { selectedMode = requested; lockedMode = requested }
                airpods.startHeadPreview(allowSimulatorFallback: false)
                // 只有「耳机接上了 + 这台耳机支持头部姿态」才把跑姿辅助置为可用，
                // 不再用 linkState != .unsupported 猜（起流前那个值还没定论）
                airpodsAssist = airpods.isHeadphoneRouteActive && airpods.isHardwareAvailable
                if selectedMode == .outdoor {
                    runEngine.prewarmLocation()
                }
            }
            .onDisappear {
                if !isStartingRun {
                    runEngine.stopPrewarmIfIdle()
                }
                // onAppear 里启动的耳机姿态流必须在这里收掉。
                // 漏掉这一步时，只要打开过一次本页，之后耳机每采样一帧都会在主线程
                // 刷新多个 @Published，让首页、训练页、根视图持续重算，表现为全局掉帧。
                airpods.stopHeadPreviewIfIdle()
            }
            .bojiOnChange(of: selectedMode) { _, mode in
                BojiHaptics.selection()
                if mode == .outdoor {
                    runEngine.prewarmLocation()
                } else {
                    runEngine.stopPrewarmIfIdle()
                }
            }
            .sheet(isPresented: $showingManualEntry) {
                BojiManualRunEntrySheet(
                    targetDate: targetDate,
                    existingExerciseID: existingExerciseID,
                    defaultMode: selectedMode,
                    onSaved: { _ in
                        dismiss()
                    }
                )
            }
            .fileImporter(isPresented: $showingTCXImporter, allowedContentTypes: [UTType(filenameExtension: "tcx") ?? .xml]) { result in
                if case .success(let url) = result {
                    do {
                        _ = try health.importTCX(url)
                        BojiToastCenter.shared.show("已导入 TCX 跑步文件")
                    } catch {
                        BojiToastCenter.shared.show(error.localizedDescription, kind: .warning)
                    }
                }
            }
        }
    }

    // MARK: BUILD182 #16：地图全屏 + 浮动玻璃面板

    private static let goalChips: [(String, String)] = [
        ("free", "自由"), ("3k", "3K"), ("5k", "5K"), ("10k", "10K"),
        ("30m", "30 分"), ("custom_dist", "自定距离"), ("custom_pace", "配速")
    ]

    @ViewBuilder
    private var launchBackdrop: some View {
        if selectedMode == .outdoor {
            ZStack {
                Group {
                    if #available(iOS 17.0, *) {
                        Map(position: launchMapPosition) {
                            UserAnnotation()
                        }
                        .mapStyle(.standard(elevation: .realistic, pointsOfInterest: .excludingAll))
                    } else {
                        BojiRouteMap16()
                    }
                }
                .allowsHitTesting(false)
                LinearGradient(colors: [Color.black.opacity(0.25), .clear, .clear, Color.black.opacity(0.35)],
                               startPoint: .top, endPoint: .bottom)
                    .allowsHitTesting(false)
                if runEngine.gpsSignal == .denied || runEngine.gpsSignal == .unknown {
                    VStack(spacing: 10) {
                        Image(systemName: runEngine.gpsSignal == .denied ? "location.slash.fill" : "location.north.circle.fill")
                            .font(.system(size: 28))
                            .foregroundStyle(.white)
                        Button("开启定位权限") { runEngine.requestLocationPermission() }
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(BojiColor.invertedInk)
                            .padding(.horizontal, 16)
                            .frame(height: 36)
                            .bojiProminentGlass(in: Capsule(), interactive: true)
                    }
                    .padding(.bottom, 260)
                }
            }
        } else {
            // 跑步机：深色背景 + 一条往后滚的跑带。
            ZStack {
                Color(red: 0.07, green: 0.08, blue: 0.10)
                VStack(spacing: 18) {
                    ForEach(0..<14, id: \.self) { i in
                        Capsule()
                            .fill(Color.white.opacity(0.05 + Double(i) * 0.004))
                            .frame(width: 140 + CGFloat(i) * 16, height: 3)
                    }
                }
                .rotation3DEffect(.degrees(58), axis: (x: 1, y: 0, z: 0), perspective: 0.7)
                .offset(y: -150)
                Image(systemName: "figure.run.treadmill")
                    .font(.system(size: 54, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.8))
                    .offset(y: -250)
            }
        }
    }

    private var launchPanel: some View {
        VStack(alignment: .leading, spacing: 16) {
            if lockedMode == nil { modeSegmentCard }

            // 目标滚轮：停在中间的那项放大加粗，其它渐隐；滚动换一项就轻震一下。
            Group {
                if #available(iOS 17.0, *) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 6) {
                            ForEach(Self.goalChips, id: \.0) { key, label in
                                let on = (goalWheelKey ?? selectedGoalKey) == key
                                Button {
                                    withAnimation(.smooth(duration: 0.3)) { goalWheelKey = key }
                                } label: {
                                    Text(label)
                                        .font(.system(size: on ? 30 : 17, weight: on ? .bold : .semibold, design: .rounded).monospacedDigit())
                                        .foregroundStyle(on ? BojiColor.textPrimary : BojiColor.textTertiary)
                                        .padding(.horizontal, 10)
                                        .frame(height: 46)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .id(key)
                                .accessibilityAddTraits(on ? .isSelected : [])
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .contentMargins(.horizontal, 120, for: .scrollContent)
                    .scrollTargetBehavior(.viewAligned)
                    .scrollPosition(id: $goalWheelKey, anchor: .center)
                    .frame(height: 50)
                    .mask(LinearGradient(colors: [.clear, .black, .black, .clear], startPoint: .leading, endPoint: .trailing))
                } else {
                    Picker("跑步目标", selection: Binding(
                        get: { goalWheelKey ?? selectedGoalKey }, set: { goalWheelKey = $0 }
                    )) {
                        ForEach(Self.goalChips, id: \.0) { key, label in
                            Text(label).tag(key)
                        }
                    }.pickerStyle(.menu)
                }
            }
            .bojiOnChange(of: goalWheelKey) { _, key in
                guard let key, key != selectedGoalKey else { return }
                BojiHaptics.selection()
                selectedGoalKey = key
            }

            Text(resolvedGoal.title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(BojiColor.textSecondary)
                .frame(maxWidth: .infinity)
                .padding(.top, -10)

            if selectedGoalKey == "custom_dist" {
                Stepper(value: $customDistanceKM, in: 0.5...42.2, step: 0.5) {
                    Text("目标距离 \(customDistanceKM.formatted(.number.precision(.fractionLength(1)))) km")
                        .font(.system(size: 15, weight: .medium).monospacedDigit())
                }
            } else if selectedGoalKey == "custom_pace" {
                Stepper(value: $customPaceSec, in: 180...600, step: 10) {
                    Text("目标配速 \(BojiRunMath.paceLabel(secondsPerKM: customPaceSec)) /km")
                        .font(.system(size: 15, weight: .medium).monospacedDigit())
                }
            }

            if let last = lastRunLine {
                Label(last, systemImage: "clock.arrow.circlepath")
                    .font(.system(size: 13).monospacedDigit())
                    .foregroundStyle(BojiColor.textSecondary)
                    .lineLimit(1)
            }

            HStack(spacing: 8) {
                launchAssistChip("语音播报", symbol: "speaker.wave.2.fill", isOn: $voiceCoach, available: true)
                if selectedMode == .outdoor {
                    launchAssistChip("自动暂停", symbol: "pause.circle.fill", isOn: $autoPause, available: true)
                }
                launchAssistChip("耳机跑姿", symbol: "airpodspro", isOn: $airpodsAssist,
                                 available: airpods.isHardwareAvailable && airpods.linkState != .unauthorized)
            }

            HStack {
                Spacer()
                goButton
                Spacer()
            }
            .padding(.top, 2)
        }
        .padding(18)
        .b180Card(RoundedRectangle(cornerRadius: 30, style: .continuous), interactive: false)
    }

    /// 上次同一模式的跑步：「上次 5.02 km · 5'31" /km · 3 天前」。
    private var lastRunLine: String? {
        guard let last = BojiRunTrackStore.shared.records.first(where: { $0.mode == selectedMode && $0.distanceKM > 0.05 }) else { return nil }
        let days = ClubDates.calendar.dateComponents([.day], from: ClubDates.calendar.startOfDay(for: last.startedAt), to: ClubDates.calendar.startOfDay(for: Date())).day ?? 0
        let ago = days <= 0 ? "今天" : days == 1 ? "昨天" : "\(days) 天前"
        return "上次 \(last.distanceKM.formatted(.number.precision(.fractionLength(2)))) km  \(BojiRunMath.paceLabel(secondsPerKM: last.avgPaceSeconds)) /km  \(ago)"
    }

    private func launchAssistChip(_ title: String, symbol: String, isOn: Binding<Bool>, available: Bool) -> some View {
        Button {
            guard available else {
                BojiHaptics.warning()
                if airpods.linkState == .unauthorized, let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
                return
            }
            BojiHaptics.selection()
            isOn.wrappedValue.toggle()
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(available ? (isOn.wrappedValue ? BojiColor.emerald : BojiColor.textTertiary.opacity(0.5)) : Color.orange)
                    .frame(width: 6, height: 6)
                Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
                Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
            }
            .foregroundStyle(available ? BojiColor.textPrimary : BojiColor.textTertiary)
            .padding(.horizontal, 11)
            .frame(height: 32)
            .background(Color.primary.opacity(isOn.wrappedValue && available ? 0.10 : 0.04), in: Capsule())
        }
        .buttonStyle(.bojiTap)
        .accessibilityLabel(title)
        .accessibilityValue(available ? (isOn.wrappedValue ? "已开启" : "已关闭") : "不可用")
    }

    /// 96pt 圆形 GO 键；户外 GPS 还没就绪时外圈转动显示「定位中」（仍可以直接开跑）。
    private var goButton: some View {
        let locating = selectedMode == .outdoor && (runEngine.gpsSignal == .searching || runEngine.gpsSignal == .unknown)
        return Button {
            startRun()
        } label: {
            ZStack {
                Color.clear
                    .bojiProminentGlass(in: Circle(), interactive: true)
                if locating {
                    TimelineView(.animation(minimumInterval: 1.0 / 30, paused: scenePhase != .active || reduceMotion)) { context in
                        let t = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.4) / 1.4
                        Circle()
                            .trim(from: 0, to: 0.25)
                            .stroke(BojiColor.emerald, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                            .rotationEffect(.degrees(t * 360))
                            .padding(-6)
                    }
                }
                VStack(spacing: 0) {
                    Text("GO")
                        .font(.system(size: 28, weight: .heavy))
                    if locating {
                        Text("定位中").font(.system(size: 11, weight: .semibold))
                    }
                }
                .foregroundStyle(BojiColor.invertedInk)
            }
            .frame(width: 96, height: 96)
        }
        .buttonStyle(.bojiTap)
        .disabled(isStartingRun)
        .accessibilityLabel(selectedMode == .outdoor ? "开始户外跑步" : "开始跑步机")
    }

    private var modeSegmentCard: some View {
        Picker("模式", selection: $selectedMode) {
            ForEach(BojiRunMode.allCases, id: \.self) { item in
                Label(item.title, systemImage: item.icon).tag(item)
            }
        }
        .pickerStyle(.segmented)
    }

    private func launchSectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(BojiColor.textSecondary)
            .padding(.leading, 4)
            .padding(.bottom, -12)
    }

    private func launchCard<Content: View>(padding: CGFloat = 16, @ViewBuilder _ content: () -> Content) -> some View {
        content()
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: ListMetrics.cardCornerRadius, style: .continuous))
    }

    private var heroPreviewCard: some View {
        launchCard(padding: 0) {
            if selectedMode == .outdoor {
                ZStack(alignment: .bottomLeading) {
                    if let coord = runEngine.latestCoordinate {
                        Group {
                            if #available(iOS 17.0, *) {
                                Map(initialPosition: .region(MKCoordinateRegion(
                                    center: coord,
                                    span: MKCoordinateSpan(latitudeDelta: 0.008, longitudeDelta: 0.008)
                                ))) {
                                    UserAnnotation()
                                }
                            } else {
                                BojiRouteMap16(center: coord)
                            }
                        }
                        .frame(height: 176)
                        .allowsHitTesting(false)
                    } else {
                        ZStack {
                            BojiColor.subtleSurface
                            VStack(spacing: 8) {
                                Image(systemName: runEngine.gpsSignal == .denied ? "location.slash.fill" : "location.north.circle.fill")
                                    .font(.system(size: 34))
                                    .foregroundStyle(runEngine.gpsSignal.tint)
                                Text(runEngine.gpsSignal.label)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(BojiColor.textSecondary)
                            }
                        }
                        .frame(height: 176)
                    }

                    HStack(spacing: 10) {
                        gpsSignalPill(signal: runEngine.gpsSignal)
                        Spacer()
                        if runEngine.gpsSignal == .denied || runEngine.gpsSignal == .unknown {
                            Button("开启定位权限") {
                                runEngine.requestLocationPermission()
                            }
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .foregroundStyle(BojiColor.invertedInk)
                            .bojiProminentGlass(in: Capsule(), interactive: true)
                        }
                    }
                    .padding(12)
                }
                .clipShape(RoundedRectangle(cornerRadius: ListMetrics.cardCornerRadius, style: .continuous))
            } else {
                HStack(spacing: 14) {
                    ZStack {
                        Circle()
                            .fill(BojiColor.subtleSurface)
                            .frame(width: 54, height: 54)
                        Image(systemName: "figure.run.treadmill")
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("室内跑步机模式")
                            .font(.headline)
                        Text("跑完可以按跑台公里数校准")
                            .font(.caption)
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                }
                .padding(16)
            }
        }
    }

    private var goalPickerCard: some View {
        launchCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(resolvedGoal.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                    Spacer()
                }

                let chips: [(String, String)] = [
                    ("free", "自由跑"),
                    ("3k", "3 公里"),
                    ("5k", "5 公里"),
                    ("10k", "10 公里"),
                    ("30m", "30 分钟"),
                    ("custom_dist", "自定义距离"),
                    ("custom_pace", "配速目标")
                ]

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(chips, id: \.0) { key, label in
                            let selected = selectedGoalKey == key
                            Button {
                                BojiHaptics.selection()
                                selectedGoalKey = key
                            } label: {
                                Text(label)
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .foregroundStyle(selected ? BojiColor.actionBlue : BojiColor.textPrimary)
                                    .background(selected ? BojiColor.actionBlue.opacity(0.13) : BojiColor.inputSurface, in: Capsule())
                                    .overlay(Capsule().strokeBorder(selected ? BojiColor.actionBlue.opacity(0.32) : Color.clear, lineWidth: 0.8))
                            }
                            .buttonStyle(.bojiTap)
                        }
                    }
                }

                if selectedGoalKey == "custom_dist" {
                    Stepper(value: $customDistanceKM, in: 0.5...42.2, step: 0.5) {
                        Text("目标距离：\(customDistanceKM.formatted(.number.precision(.fractionLength(1)))) km")
                            .font(.caption.monospacedDigit())
                    }
                } else if selectedGoalKey == "custom_pace" {
                    Stepper(value: $customPaceSec, in: 180...600, step: 10) {
                        Text("目标配速：\(BojiRunMath.paceLabel(secondsPerKM: customPaceSec)) /km")
                            .font(.caption.monospacedDigit())
                    }
                }
            }
        }
    }

    private var smartAssistsCard: some View {
        launchCard {
            VStack(spacing: 12) {
                if selectedMode == .outdoor {
                    Toggle(isOn: $autoPause) {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("等红灯自动暂停").font(.subheadline.weight(.medium))
                                Text("速度下降停步时自动挂起计时，恢复奔跑后自动续跑").font(.caption2).foregroundStyle(BojiColor.textSecondary)
                            }
                        } icon: {
                            Image(systemName: "pause.circle.fill").foregroundStyle(BojiColor.textPrimary)
                        }
                    }
                    Divider()
                }

                Toggle(isOn: $voiceCoach) {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("语音公里播报").font(.subheadline.weight(.medium))
                            Text("每公里自动播报当前配速与达成进度").font(.caption2).foregroundStyle(BojiColor.textSecondary)
                        }
                    } icon: {
                        Image(systemName: "speaker.wave.2.fill").foregroundStyle(BojiColor.emerald)
                    }
                }

                Divider()

                Toggle(isOn: $airpodsAssist) {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("AirPods 步频与跑姿监测").font(.subheadline.weight(.medium))
                            Text(airpodsLinkSubtitle).font(.caption2).foregroundStyle(BojiColor.textSecondary)
                        }
                    } icon: {
                        Image(systemName: "airpodspro").foregroundStyle(BojiColor.brandAccent)
                    }
                }
                .disabled(!airpods.isHardwareAvailable || airpods.linkState == .unauthorized)

                if airpods.linkState == .unauthorized {
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text("需要运动权限，去设置").font(.caption.weight(.medium))
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
                        }
                        .foregroundStyle(BojiColor.brandAccent)
                    }
                    .buttonStyle(.bojiTap)
                }

                Divider()

                HStack {
                    BojiStatusDotMark(color: BojiSenseStatusKit.watchColor(watchSync),
                                      pulsing: BojiSenseStatusKit.watchIsLive(watchSync))
                    Image(systemName: "applewatch")
                        .foregroundStyle(BojiSenseStatusKit.watchUsable(watchSync) ? BojiColor.emerald : BojiColor.textTertiary)
                    Text("Apple Watch 心率联动")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    Text(BojiSenseStatusKit.watchUsable(watchSync)
                         ? BojiSenseStatusKit.watchText(watchSync)
                         : BojiSenseStatusKit.watchText(watchSync) + "（使用传感器/估算）")
                        .font(.caption2)
                        .foregroundStyle(BojiColor.textSecondary)
                }
            }
        }
    }

    private var airpodsLinkSubtitle: String {
        switch airpods.linkState {
        case .unsupported: return "此耳机不支持头部姿态"
        case .unauthorized: return "需要运动权限"
        case .waitingForDevice: return airpods.isHeadphoneRouteActive ? "已连接，未开始监测" : "等待连接 AirPods"
        case .streaming: return "已连接 AirPods"
        }
    }

    private func startRun() {
        guard !isStartingRun else { return }
        isStartingRun = true
        BojiHaptics.success()

        let date = targetDate
        let exID = existingExerciseID
        let title = defaultRunTitle
        let mode = selectedMode
        let goal = resolvedGoal
        let autoP = autoPause
        let voiceC = voiceCoach
        let apAssist = airpodsAssist && airpods.isHardwareAvailable && airpods.linkState != .unauthorized
        let weightKG = store.effectiveWeightKilograms(for: targetDate) ?? store.state.profile.weight
        pendingLaunch = PendingRunLaunch(
            date: date,
            exerciseID: exID,
            title: title,
            mode: mode,
            goal: goal,
            autoPause: autoP,
            voiceCoach: voiceC,
            airpodsAssist: apAssist,
            weightKG: weightKG,
            store: store,
            watchSync: watchSync,
            airpods: airpods
        )
        dismiss()
    }

    /// BUILD170：补录与导入是低频操作，收进导航栏菜单，页面只留一个主按钮。
    private var secondaryActionsMenu: some View {
        Menu {

                Button {
                    BojiHaptics.tick()
                    showingManualEntry = true
                } label: {
                    Label("补录已跑的记录", systemImage: "square.and.pencil")
                }

                Button {
                    BojiHaptics.tick()
                    Task {
                        await health.refresh(targetDate, force: true)
                        let dayWorkouts = health.summary(for: targetDate)?.workouts ?? store.log(for: targetDate).health?.workouts ?? []
                        if let imported = latestRunningWorkout(from: dayWorkouts, date: targetDate) {
                            let record = convertDeviceWorkoutToRunRecord(imported, date: targetDate, accountID: store.editingAccountID ?? 0, exerciseID: existingExerciseID)
                            BojiRunTrackStore.shared.saveRecord(record)
                            _ = store.commitCompletedRunRecord(record, on: targetDate)
                            BojiToastCenter.shared.show("已同步 Apple 健康", detail: "\(imported.name)  \(record.distanceKM.formatted(.number.precision(.fractionLength(2)))) km")
                        } else {
                            showingTCXImporter = true
                        }
                    }
                } label: {
                    Label("从 Apple 健康 / TCX 导入", systemImage: "heart.text.square")
                }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .accessibilityLabel("更多")
    }
}

private func gpsSignalPill(signal: BojiRunGPSSignal) -> some View {
    HStack(spacing: 6) {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(0..<3, id: \.self) { idx in
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(idx < signal.bars ? signal.tint : Color.white.opacity(0.28))
                    .frame(width: 3, height: CGFloat(5 + idx * 3))
            }
        }
        Text(signal.label)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.white)
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 5)
    .background(.black.opacity(0.55), in: Capsule())
}

// MARK: - 2. 全屏跑步驾驶舱 (Keep 地图 + Sigma 数据仪表双屏)

struct BojiRunCockpitRootView: View {
    @ObservedObject private var runEngine = BojiRunEngine.shared
    @EnvironmentObject private var store: AppStore

    var body: some View {
        Group {
            if let summary = runEngine.completedRecordForSummary {
                BojiRunSummaryView(record: summary, isFreshFinish: true) {
                    runEngine.closeCockpitAndClearSummary()
                }
            } else {
                BojiRunCockpitView()
            }
        }
        // BUILD168 P0-2：校准 sheet 原来挂在总结页上，但跑步机结束时 completedRecordForSummary 还是 nil
        // （要等校准完才赋值），总结页根本不存在，sheet 永远弹不出来，人停在空闲驾驶舱。
        // 挂到 Group 上；下滑关闭 = 保留估算距离（原来 set 是空实现，状态会卡住）。
        .sheet(
            isPresented: Binding(
                get: { runEngine.needsTreadmillCalibration != nil },
                set: { presented in
                    guard !presented, let target = runEngine.needsTreadmillCalibration else { return }
                    runEngine.updateTreadmillDistance(target.distanceKM, for: target, in: store)
                }
            )
        ) {
            if let target = runEngine.needsTreadmillCalibration {
                BojiTreadmillCalibrationSheet(record: target) { calibratedKM in
                    runEngine.updateTreadmillDistance(calibratedKM, for: target, in: store)
                } onKeepEstimated: {
                    runEngine.updateTreadmillDistance(target.distanceKM, for: target, in: store)
                }
                .presentationDetents([.medium])
            }
        }
    }
}

struct BojiRunCockpitView: View {
    @ObservedObject private var runEngine = BojiRunEngine.shared
    @EnvironmentObject private var airpods: BojiAirPodsMotionService

    @State private var selectedPage: Int = 0
    @State private var mapCameraPositionStorage: Any?
    @available(iOS 17.0, *)
    private var mapCameraPosition: Binding<MapCameraPosition> {
        Binding(get: { mapCameraPositionStorage as? MapCameraPosition ?? .userLocation(fallback: .automatic) },
                set: { mapCameraPositionStorage = $0 })
    }
    /// BUILD170：地图卡可上拉放大（次指标收起一行），下拉还原。
    @State private var mapExpanded = false
    /// BUILD199：手表发起的跑步，在手机上点「结束」前的确认。
    @State private var confirmWatchFinish = false

    var body: some View {
        ZStack {
            BojiColor.pageBackground.ignoresSafeArea()

            if case .countdown(let number) = runEngine.phase {
                ZStack {
                    // 跑步版倒计时：背后是压暗的实时地图（户外），跑步机是纯深色。
                    if runEngine.mode == .outdoor {
                        Group {
                            if #available(iOS 17.0, *) {
                                Map(position: mapCameraPosition) { UserAnnotation() }
                                    .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
                            } else {
                                BojiRouteMap16()
                            }
                        }
                            .allowsHitTesting(false)
                            .ignoresSafeArea()
                    }
                    countdownOverlay(number: number)
                }
            } else {
                activeCockpitBody
            }

            if runEngine.isLocked {
                lockScreenOverlay
            }
        }
        .interactiveDismissDisabled()
        .onAppear { runEngine.noteCockpitAppeared() }
    }

    /// BUILD182 #20：跑步版倒计时——路线 3 / 2 / 1 每拍画出一段，GO（number == 0）时首尾闭合、小圆点开始跑。轻点任意位置立即开始。
    private func countdownOverlay(number: Int) -> some View {
        BojiCountdownCeremony(
            value: number > 0 ? number : nil,
            isGo: number == 0,
            style: .run,
            accent: BojiColor.emerald,
            title: runEngine.mode.title,
            subtitle: number == 0 ? "出发" : "专注呼吸，准备出发",
            onSkip: number > 0 ? { runEngine.skipCountdownAndBegin() } : nil
        )
        .ignoresSafeArea()
    }

    /// BUILD170：跑步页与室内有氧实时页同一套结构——顶栏（项目 · 计时 · 菜单）、
    /// 超大主数字、两行三列次指标、中部地图/分段卡、底部「暂停/继续」+ 滑动结束。
    /// 不再是两页横滑 + 蓝色圆钮 + 红色大按钮那一套，和 App 其他页面一个气质。
    private var activeCockpitBody: some View {
        VStack(spacing: 0) {
            runTopBar
                .padding(.horizontal, 18)
                .padding(.top, 14)

            if let progress = runEngine.goal.progress(elapsedSeconds: runEngine.elapsedSeconds, distanceKM: runEngine.distanceKM) {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: progress)
                        .tint(BojiColor.inkPrimary)
                    Text("目标 \(runEngine.goal.title)  \(Int((progress * 100).rounded()))%")
                        .font(.system(size: 13, weight: .medium).monospacedDigit())
                        .foregroundStyle(BojiColor.textSecondary)
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
            }

            Spacer(minLength: 14)

            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .lastTextBaseline, spacing: 8) {
                        Text(runEngine.distanceKM.formatted(.number.precision(.fractionLength(2))))
                            .font(.system(size: 80, weight: .black, design: .rounded).monospacedDigit())
                            .foregroundStyle(BojiColor.textPrimary)
                            .minimumScaleFactor(0.6)
                            .lineLimit(1)
                            .contentTransition(.numericText())
                        Text("km")
                            .font(.system(size: 28, weight: .bold))
                            .foregroundStyle(BojiColor.textPrimary)
                    }
                    Text("累计距离")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(BojiColor.textSecondary)
                }
                HStack(alignment: .top, spacing: 12) {
                    runMetric(BojiRunMath.paceLabel(secondsPerKM: runEngine.currentPaceSeconds), "", "实时配速")
                    runMetric("\(Int(runEngine.calories.rounded()))", "", "千卡")
                    runMetric(runEngine.currentHeartRate > 0 ? "\(runEngine.currentHeartRate)" : "--", runEngine.currentHeartRate > 0 ? "bpm" : "", "心率")
                }
                if !mapExpanded {
                HStack(alignment: .top, spacing: 12) {
                    runMetric(BojiRunMath.paceLabel(secondsPerKM: runEngine.averagePaceSeconds), "", "平均配速")
                    runMetric(runEngine.currentCadenceSPM > 0 ? "\(runEngine.currentCadenceSPM)" : "--", runEngine.currentCadenceSPM > 0 ? "spm" : "", "步频")
                    if runEngine.mode == .outdoor {
                        runMetric("+\(Int(runEngine.elevationGainMeters.rounded()))", "m", "爬升")
                    } else {
                        runMetric("\(runEngine.splits.count)", "段", "分段")
                    }
                }
                .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24)

            Spacer(minLength: 14)

            runMiddleCard
                .padding(.horizontal, 18)

            if runEngine.airpodsAssistEnabled {
                HStack(spacing: 8) {
                    Image(systemName: "airpodspro")
                    Text(airpods.lastCueText ?? (airpods.isStreamingHeadMotion ? "AirPods 跑姿稳定度 \(airpods.liveStabilityScore)%" : "等待 AirPods"))
                        .lineLimit(1)
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(BojiColor.textSecondary)
                .padding(.top, 10)
            }

            runBottomDeck
                .padding(.horizontal, 22)
                .padding(.top, 16)
                .padding(.bottom, 20)
        }
    }

    private var runTopBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                ZStack {
                    Circle()
                        .stroke(BojiColor.textPrimary.opacity(0.28), lineWidth: 1.5)
                        .frame(width: 34, height: 34)
                    Image(systemName: runEngine.mode.icon)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(BojiColor.textPrimary)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(runEngine.mode.title)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(BojiColor.textPrimary)
                    HStack(spacing: 4) {
                        Circle().fill(runStatusTint).frame(width: 6, height: 6)
                        Text(runStatusText)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(runStatusTint)
                    }
                }
            }

            Spacer()

            Text(BojiRunMath.clockLabel(seconds: runEngine.elapsedSeconds))
                .font(.system(size: 22, weight: .heavy, design: .rounded).monospacedDigit())
                .foregroundStyle(BojiColor.textPrimary)

            Spacer()

            // 手表发起的跑步没有手机定位，顶栏用「手表记录中」替代 GPS 信号。
            if runEngine.isWatchDriven {
                watchDrivenPill
            } else if runEngine.mode == .outdoor {
                gpsSignalPill(signal: runEngine.gpsSignal)
            }

            Menu {
                Button {
                    runEngine.minimizeCockpit()
                } label: { Label("收起，回到 App", systemImage: "chevron.down") }
                Button {
                    BojiHaptics.tick()
                    runEngine.isLocked = true
                } label: { Label("锁定屏幕", systemImage: "lock.fill") }
                Toggle("语音播报", isOn: $runEngine.voiceCoachEnabled)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .frame(width: 36, height: 36)
                    .background(BojiColor.textPrimary.opacity(0.10), in: Circle())
            }
        }
    }

    private var runStatusText: String {
        switch runEngine.phase {
        case .paused(let auto): return auto ? "自动暂停" : "已暂停"
        case .running: return "记录中"
        case .countdown: return "准备"
        case .finishing: return "保存中"
        case .idle: return "已结束"
        }
    }

    private var runStatusTint: Color {
        if case .paused = runEngine.phase { return .orange }
        return BojiColor.emerald
    }

    private func runMetric(_ value: String, _ unit: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .lastTextBaseline, spacing: 3) {
                Text(value)
                    .font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(BojiColor.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if !unit.isEmpty {
                    Text(unit)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(BojiColor.textPrimary.opacity(0.75))
                }
            }
            Text(label)
                .font(.caption)
                .foregroundStyle(BojiColor.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var runMiddleCard: some View {
        if runEngine.isWatchDriven {
            // 手表发起的跑步：手机上没有轨迹，这一块显示手表连接状态。
            watchDrivenCard
        } else if runEngine.mode == .outdoor {
            let sampled = runEngine.routeCoordinates
            ZStack(alignment: .bottomLeading) {
                Group {
                    if #available(iOS 17.0, *) {
                        Map(position: mapCameraPosition) {
                            UserAnnotation()
                            if sampled.count >= 2 {
                                MapPolyline(coordinates: sampled)
                                    .stroke(BojiColor.inkPrimary, lineWidth: 5)
                            }
                        }
                        .mapControls { }
                    } else {
                        BojiRouteMap16(points: sampled, tint: BojiColor.inkPrimary)
                    }
                }
                if sampled.count < 2 {
                    Text(runEngine.gpsSignal == .denied ? "定位未授权，无法绘制轨迹" : "正在定位，走出几步后显示轨迹")
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .clubFloatingGlass(in: Capsule())
                        .padding(12)
                }
            }
            .frame(height: mapExpanded ? 380 : 170)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(alignment: .top) {
                // 抓手：上拉放大、下拉还原，轻点切换。
                Capsule()
                    .fill(.white.opacity(0.85))
                    .frame(width: 36, height: 5)
                    .shadow(color: .black.opacity(0.2), radius: 2)
                    .padding(.top, 8)
                    .frame(maxWidth: .infinity, minHeight: 30, alignment: .top)
                    .contentShape(Rectangle())
                    .onTapGesture { toggleMap(!mapExpanded) }
                    .gesture(
                        DragGesture(minimumDistance: 8)
                            .onEnded { value in
                                if value.translation.height < -24 { toggleMap(true) }
                                else if value.translation.height > 24 { toggleMap(false) }
                            }
                    )
                    .accessibilityLabel(mapExpanded ? "收起地图" : "放大地图")
                    .accessibilityAddTraits(.isButton)
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("分段")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(BojiColor.textSecondary)
                if runEngine.splits.isEmpty {
                    Text("每跑满 1 公里或点「计圈」记一段")
                        .font(.system(size: 13))
                        .foregroundStyle(BojiColor.textTertiary)
                } else {
                    ForEach(runEngine.splits.suffix(3)) { split in
                        HStack {
                            Text("第 \(split.kmIndex) 段")
                            Spacer()
                            Text(BojiRunMath.paceLabel(secondsPerKM: split.paceSecondsPerKM))
                                .fontWeight(.bold)
                        }
                        .font(.system(size: 15, weight: .medium).monospacedDigit())
                        .foregroundStyle(BojiColor.textPrimary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
    }

    private func toggleMap(_ expand: Bool) {
        guard expand != mapExpanded else { return }
        BojiHaptics.selection()
        withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) { mapExpanded = expand }
    }

    private var runBottomDeck: some View {
        VStack(spacing: 14) {
            if runEngine.isWatchDriven {
                // 手表发起的跑步：暂停 / 结束都在手表上，手机只留一个「收起」。
                watchDrivenDeck
            } else {
            HStack(spacing: 14) {
                roundDeckButton("lock.fill", "锁屏") {
                    BojiHaptics.tick()
                    runEngine.isLocked = true
                }
                Button {
                    runEngine.togglePause(manual: true)
                } label: {
                    if case .paused = runEngine.phase {
                        Label("继续", systemImage: "play.fill")
                    } else {
                        Label("暂停", systemImage: "pause.fill")
                    }
                }
                .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .large, fillsWidth: true))
                roundDeckButton("flag.fill", "计圈") {
                    runEngine.addManualLap()
                }
            }
            BojiSlideActionTrack(title: "滑动结束并保存", symbol: "stop.fill", accent: BojiColor.actionBlue, tone: .solid) {
                runEngine.finishRun()
            }
            }
        }
    }

    /// 手表发起的跑步：顶栏的状态胶囊（替代 GPS 信号）。
    private var watchDrivenPill: some View {
        HStack(spacing: 5) {
            Image(systemName: "applewatch.radiowaves.left.and.right")
            Text(runEngine.watchLinkFresh ? "手表记录中" : "等待手表数据")
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(runEngine.watchLinkFresh ? BojiColor.emerald : BojiColor.textSecondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            (runEngine.watchLinkFresh ? BojiColor.emerald : BojiColor.textSecondary).opacity(0.12),
            in: Capsule()
        )
    }

    /// 手表发起的跑步：中部的连接状态卡（替代地图 / 分段）。
    private var watchDrivenCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(runEngine.watchLinkFresh ? "Apple Watch 正在记录心率和距离" : "正在等待 Apple Watch 的数据…")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(BojiColor.textPrimary)
            Text("可以在这里或手表上暂停、结束，结果会自动同步到这里。")
                .font(.system(size: 13))
                .foregroundStyle(BojiColor.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    /// 手表发起的跑步：暂停 / 继续、结束都转发给手表执行；下面留「收起」。
    private var watchDrivenDeck: some View {
        let paused: Bool = {
            if case .paused = runEngine.phase { return true }
            return false
        }()
        return VStack(spacing: 12) {
            HStack(spacing: 12) {
                Button {
                    runEngine.requestWatchPause(!paused)
                } label: {
                    Label(paused ? "继续" : "暂停", systemImage: paused ? "play.fill" : "pause.fill")
                }
                .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .large, fillsWidth: true))
                Button {
                    confirmWatchFinish = true
                } label: {
                    Label("结束", systemImage: "stop.fill")
                }
                .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .large, fillsWidth: true))
            }
            Button {
                runEngine.minimizeCockpit()
            } label: {
                Label("收起，回到 App", systemImage: "chevron.down")
            }
            .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .regular, fillsWidth: true))
        }
        .alert("结束这次跑步？", isPresented: $confirmWatchFinish) {
            Button("结束并保存") { runEngine.requestWatchFinish() }
            Button("继续跑", role: .cancel) {}
        } message: {
            Text("手表会结束记录并把结果同步到 iPhone。")
        }
    }

    private func roundDeckButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(BojiColor.textPrimary)
                .frame(width: 52, height: 52)
                .background(Color(uiColor: .tertiarySystemFill), in: Circle())
        }
        .buttonStyle(.bojiTap)
        .accessibilityLabel(label)
    }

    private var topStatusBar: some View {
        VStack(spacing: 10) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: runEngine.mode.icon)
                    Text(runEngine.mode.badge)
                }
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(BojiColor.subtleSurface, in: Capsule())
                .foregroundStyle(BojiColor.textPrimary)

                if runEngine.mode == .outdoor {
                    gpsSignalPill(signal: runEngine.gpsSignal)
                }

                Spacer()

                if case .paused(let isAuto) = runEngine.phase {
                    Text(isAuto ? "已自动暂停" : "已暂停")
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.orange.opacity(0.18), in: Capsule())
                        .foregroundStyle(Color.orange)
                } else {
                    HStack(spacing: 5) {
                        Circle().fill(BojiColor.emerald).frame(width: 7, height: 7)
                        Text("记录中")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(BojiColor.emerald)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(BojiColor.emerald.opacity(0.12), in: Capsule())
                }
            }

            if let progress = runEngine.goal.progress(elapsedSeconds: runEngine.elapsedSeconds, distanceKM: runEngine.distanceKM) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("目标：\(runEngine.goal.title)")
                        Spacer()
                        Text("\(Int((progress * 100).rounded()))%")
                            .monospacedDigit()
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(BojiColor.textSecondary)

                    ProgressView(value: progress)
                        .tint(BojiColor.emerald)
                }
            }
        }
    }

    private var telemetrySigmaPage: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 18) {
                VStack(spacing: 4) {
                    Text("累计距离")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BojiColor.textSecondary)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(runEngine.distanceKM.formatted(.number.precision(.fractionLength(2))))
                            .font(.system(size: 70, weight: .black, design: .rounded).monospacedDigit())
                            .foregroundStyle(BojiColor.textPrimary)
                        Text("km")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                }
                .padding(.top, 6)

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    telemetryCell(
                        title: "净运动时长",
                        value: BojiRunMath.clockLabel(seconds: runEngine.elapsedSeconds),
                        icon: "timer",
                        tint: BojiColor.textPrimary
                    )
                    telemetryCell(
                        title: "实时配速",
                        value: BojiRunMath.paceLabel(secondsPerKM: runEngine.currentPaceSeconds),
                        icon: "speedometer",
                        tint: BojiColor.emerald
                    )
                    telemetryCell(
                        title: "平均配速",
                        value: BojiRunMath.paceLabel(secondsPerKM: runEngine.averagePaceSeconds),
                        icon: "gauge.medium",
                        tint: BojiColor.textPrimary
                    )
                    telemetryCell(
                        title: "实时心率",
                        value: runEngine.currentHeartRate > 0 ? "\(runEngine.currentHeartRate) bpm" : (runEngine.watchHeartRateSilent ? "手表没响应" : "未连接手表"),
                        icon: "heart.fill",
                        tint: .pink
                    )
                    telemetryCell(
                        title: "平均步频",
                        value: runEngine.currentCadenceSPM > 0 ? "\(runEngine.currentCadenceSPM) spm" : "—",
                        icon: "shoeprints.fill",
                        tint: .blue
                    )
                    telemetryCell(
                        title: runEngine.mode == .outdoor ? "累计爬升" : "估算热量",
                        value: runEngine.mode == .outdoor
                            ? "+\(Int(runEngine.elevationGainMeters.rounded())) m"
                            : "\(Int(runEngine.calories.rounded())) kcal",
                        icon: runEngine.mode == .outdoor ? "mountain.2.fill" : "flame.fill",
                        tint: .orange
                    )
                }

                if runEngine.airpodsAssistEnabled {
                    BojiGlassCard(radius: 16, padding: 12) {
                        HStack(spacing: 10) {
                            Image(systemName: "airpodspro")
                                .foregroundStyle(BojiColor.brandAccent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(airpods.isStreamingHeadMotion ? "AirPods 跑姿监测中" : "等待 AirPods")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(BojiColor.textPrimary)
                                Text(airpods.lastCueText ?? (airpods.isStreamingHeadMotion
                                    ? "姿态稳定度 \(airpods.liveStabilityScore)%，保持自然挺胸平视"
                                    : "戴上支持头部动作的 AirPods 后开始监测"))
                                    .font(.caption2)
                                    .foregroundStyle(BojiColor.textSecondary)
                            }
                            Spacer()
                            if airpods.isStreamingHeadMotion, airpods.liveCadenceSPM > 0 {
                                Text("\(airpods.liveCadenceSPM) spm")
                                    .font(.caption.weight(.bold).monospacedDigit())
                                    .foregroundStyle(BojiColor.brandAccent)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 18)
        }
    }

    private func telemetryCell(title: String, value: String, icon: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .foregroundStyle(tint)
                Text(title)
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(BojiColor.textSecondary)

            Text(value)
                .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(BojiColor.textPrimary)
                .minimumScaleFactor(0.72)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: ListMetrics.cardCornerRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(BojiColor.borderHairline, lineWidth: 1))
    }

    private var secondaryCockpitPage: some View {
        Group {
            if runEngine.mode == .outdoor {
                let sampled = runEngine.routeCoordinates
                ZStack(alignment: .top) {
                    Group {
                        if #available(iOS 17.0, *) {
                            Map(position: mapCameraPosition) {
                                UserAnnotation()
                                if sampled.count >= 2 {
                                    MapPolyline(coordinates: sampled)
                                        .stroke(BojiColor.emerald, lineWidth: 5)
                                }
                                if let first = sampled.first {
                                    Annotation("起点", coordinate: first) {
                                        Circle()
                                            .fill(BojiColor.emerald)
                                            .frame(width: 12, height: 12)
                                            .overlay(Circle().stroke(.white, lineWidth: 2))
                                    }
                                }
                            }
                        } else {
                            BojiRouteMap16(points: sampled, markers: true)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .padding(.horizontal, 16)

                    HStack(spacing: 14) {
                        Text("\(runEngine.distanceKM.formatted(.number.precision(.fractionLength(2)))) km")
                            .fontWeight(.bold)
                        Text(BojiRunMath.paceLabel(secondsPerKM: runEngine.currentPaceSeconds ?? runEngine.averagePaceSeconds))
                        Text(BojiRunMath.clockLabel(seconds: runEngine.elapsedSeconds))
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(BojiColor.textPrimary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .clubFloatingGlass(in: Capsule())
                    .padding(.top, 12)

                    if sampled.count < 2 {
                        Text(runEngine.gpsSignal == .denied ? "定位未授权，轨迹无法绘制" : "正在定位，走出几步后显示轨迹")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .clubFloatingGlass(in: Capsule())
                            .padding(.top, 56)
                    }
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("已计分分段")
                            .font(.headline)
                            .foregroundStyle(BojiColor.textPrimary)
                        if runEngine.splits.isEmpty {
                            Text("每完成 1 公里或点击底部「计圈」按钮，会在此实时记录分段配速。")
                                .font(.caption)
                                .foregroundStyle(BojiColor.textSecondary)
                                .padding(.top, 6)
                        } else {
                            ForEach(runEngine.splits) { split in
                                HStack {
                                    Text("第 \(split.kmIndex) 圈")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(BojiColor.textPrimary)
                                    Spacer()
                                    Text("\(split.distanceKM.formatted(.number.precision(.fractionLength(2)))) km")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(BojiColor.textSecondary)
                                    Text(BojiRunMath.paceLabel(secondsPerKM: split.paceSecondsPerKM))
                                        .font(.subheadline.weight(.bold).monospacedDigit())
                                        .foregroundStyle(BojiColor.emerald)
                                }
                                .padding(12)
                                .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(BojiColor.borderHairline, lineWidth: 1))
                            }
                        }
                    }
                    .padding(18)
                }
            }
        }
    }

    private func pagePill(title: String, index: Int) -> some View {
        Button {
            BojiHaptics.selection()
            withAnimation(.snappy(duration: 0.22)) { selectedPage = index }
        } label: {
            Text(title)
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .foregroundStyle(selectedPage == index ? BojiColor.actionBlue : BojiColor.textSecondary)
                .background(selectedPage == index ? BojiColor.actionBlue.opacity(0.13) : BojiColor.subtleSurface, in: Capsule())
                .overlay(Capsule().strokeBorder(selectedPage == index ? BojiColor.actionBlue.opacity(0.32) : Color.clear, lineWidth: 0.8))
        }
        .buttonStyle(.bojiTap)
    }

    private var bottomControlDeck: some View {
        HStack(spacing: 18) {
            if case .paused = runEngine.phase {
                Button {
                    runEngine.togglePause(manual: true)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "play.fill")
                        Text("继续")
                    }
                    .font(.headline.weight(.bold))
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .foregroundStyle(BojiColor.invertedInk)
                    .bojiProminentGlass(in: Capsule(), interactive: true)
                }
                .buttonStyle(.bojiTap)

                Button {
                    runEngine.finishRun()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "stop.fill")
                        Text("结束并保存")
                    }
                    .font(.headline.weight(.bold))
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(Color.red, in: Capsule())
                    .foregroundStyle(.white)
                }
                .buttonStyle(.bojiTap)
            } else {
                Button {
                    BojiHaptics.tick()
                    runEngine.isLocked = true
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "lock.fill")
                            .font(.title3)
                        Text("锁屏")
                            .font(.caption2)
                    }
                    .frame(width: 62, height: 62)
                    .background(BojiColor.cardSurface, in: Circle())
                    .overlay(Circle().strokeBorder(BojiColor.borderHairline, lineWidth: 1))
                    .foregroundStyle(BojiColor.textPrimary)
                }
                .buttonStyle(.bojiTap)

                Button {
                    runEngine.togglePause(manual: true)
                } label: {
                    Image(systemName: "pause.fill")
                        .font(.title.weight(.bold))
                        .frame(width: 78, height: 78)
                        .foregroundStyle(BojiColor.invertedInk)
                        .bojiProminentGlass(in: Circle(), interactive: true)
                }
                .buttonStyle(.bojiTap)

                Button {
                    runEngine.addManualLap()
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "flag.fill")
                            .font(.title3)
                        Text("计圈")
                            .font(.caption2)
                    }
                    .frame(width: 62, height: 62)
                    .background(BojiColor.cardSurface, in: Circle())
                    .overlay(Circle().strokeBorder(BojiColor.borderHairline, lineWidth: 1))
                    .foregroundStyle(BojiColor.textPrimary)
                }
                .buttonStyle(.bojiTap)
            }
        }
    }

    private var lockScreenOverlay: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial).ignoresSafeArea()
            VStack(spacing: 18) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 46))
                    .foregroundStyle(BojiColor.textPrimary)
                Text("防误触屏幕已锁定")
                    .font(.headline)
                    .foregroundStyle(BojiColor.textPrimary)
                Text("跑步计时与传感器持续运行中")
                    .font(.caption)
                    .foregroundStyle(BojiColor.textSecondary)

                Button {
                    BojiHaptics.success()
                    runEngine.isLocked = false
                } label: {
                    Text("点击解锁屏幕")
                        .frame(width: 210)
                }
                .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .regular))
            }
        }
    }
}

// MARK: - 3. 跑步记录战报页重构 (无框渐变地图 + 轨迹降采样零卡顿 + 全站统一黑白灰视觉)

struct BojiRunSummaryView: View {
    let record: BojiRunRecord
    var isFreshFinish: Bool = false
    var onDone: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var health: HealthDataService

    @State private var selectedSplitKM: Int? = nil
    @State private var shareDraft: ShareDraft?
    /// BUILD179 #12：跑步分享改用专门的跑步海报工作台。
    @State private var runPoster: BojiRunPosterData?
    @State private var showingCalibrationSheet = false
    @State private var confirmDeleteRun = false
    @State private var healthSyncStatus: String?
    @State private var syncedHealthUUID: String?
    @State private var currentRecord: BojiRunRecord?
    @State private var effortRating: Int?
    @State private var showEffortSheet = false
    @State private var didAutoPromptEffort = false

    private var shownRecord: BojiRunRecord {
        currentRecord ?? record
    }

    /// 降采样到最多 160 个轨迹点，彻底杜绝 1500+ 个 2 点 MapPolyline 造成的全屏卡死
    private var sampledRoutePoints: [RunTrackPoint] {
        BojiRunMath.downsamplePoints(shownRecord.points.filter {
            abs($0.latitude) > 0.001 || abs($0.longitude) > 0.001
        }, maxCount: 160)
    }

    private var defaultCoordinate: CLLocationCoordinate2D {
        sampledRoutePoints.first?.coordinate ?? CLLocationCoordinate2D(latitude: 34.7486, longitude: 113.6012)
    }

    var body: some View {
        ZStack(alignment: .top) {
            BojiColor.pageBackground.ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    // 1. 顶部无框全幅渐变地图 + 金属质感大字距离 (与训练复盘页语言完全统一)
                    ambientRunHeaderSection

                    VStack(alignment: .leading, spacing: 16) {
                        // 2. 四项核心指标总览条
                        primaryStatsCard

                        // 2.5 耗能评级入口（支持完成后自动弹出与随时点击修改）
                        runEffortRatingRow

                        // 3. 详细生理与高阶指标 Bento 矩阵
                        metricsBentoGrid

                        // 4. 每公里分段配速列表 + 进度条
                        if !shownRecord.splits.isEmpty {
                            splitsBarSection
                        }

                        // 5. 降采样平滑配速与心率曲线
                        if shownRecord.points.count >= 4 {
                            telemetryChartsSection
                        }

                        // 6. AirPods 跑姿报告
                        if let posture = matchingPostureReport {
                            BojiRunPostureReportCard(report: posture)
                        }

                        // 7. 底部操作区（同步健康、跑步机校准、生成海报、删除记录）
                        actionButtonsSection
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 36)
                }
            }
            .ignoresSafeArea(edges: .top)

            // 顶部悬浮玻璃导航栏
            floatingTopBar
        }
        .toolbar(.hidden, for: .navigationBar)
        .sheet(item: $runPoster) { data in
            BojiRunPosterStudio(data: data)
        }
        .sheet(item: $shareDraft) { draft in
            ShareCardPreview(draft: draft)
        }
        .sheet(isPresented: $showingCalibrationSheet) {
            BojiTreadmillCalibrationSheet(record: shownRecord) { calibratedKM in
                BojiRunEngine.shared.updateTreadmillDistance(calibratedKM, for: shownRecord, in: store)
                if let updated = BojiRunTrackStore.shared.record(id: shownRecord.id) {
                    currentRecord = updated
                }
                showingCalibrationSheet = false
            } onKeepEstimated: {
                showingCalibrationSheet = false
            }
            .presentationDetents([.medium])
        }
        .sheet(isPresented: $showEffortSheet) {
            BojiWorkoutEffortRatingSheet(
                workoutTitle: shownRecord.mode.title,
                currentRating: $effortRating,
                onSave: { score in
                    effortRating = score
                    if let ownerID = store.editingAccountID {
                        var entry = ClubWorkoutFeedbackStore.load(owner: ownerID, session: shownRecord.id)
                            ?? ClubWorkoutFeedbackEntry(dateKey: shownRecord.dateKey, choice: "", note: "", savedAt: Date())
                        entry.effortRating = score
                        entry.savedAt = Date()
                        ClubWorkoutFeedbackStore.save(entry, owner: ownerID, session: shownRecord.id)
                    }
                }
            )
        }
        .onAppear {
            if let ownerID = store.editingAccountID,
               let saved = ClubWorkoutFeedbackStore.load(owner: ownerID, session: shownRecord.id) {
                effortRating = saved.effortRating
            }
            if isFreshFinish && effortRating == nil && !didAutoPromptEffort {
                didAutoPromptEffort = true
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(0.55))
                    guard effortRating == nil, !showingCalibrationSheet else { return }
                    showEffortSheet = true
                }
            }
        }
        .confirmationDialog("删除这条跑步记录？", isPresented: $confirmDeleteRun, titleVisibility: .visible) {
            Button("确认删除", role: .destructive) {
                BojiRunTrackStore.shared.deleteRecord(id: shownRecord.id)
                _ = store.removeRunTrackReference(runID: shownRecord.id, dateKey: shownRecord.dateKey)
                BojiHaptics.success()
                if let onDone { onDone() } else { dismiss() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("轨迹、分段和这天的有氧记录会一起删除。")
        }
    }

    private var runEffortRatingRow: some View {
        let score = effortRating
        let accent = score.map { BojiEffortPalette.accent($0) } ?? BojiColor.textSecondary
        return Button {
            BojiHaptics.selection()
            showEffortSheet = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "gauge.with.dots.needle.67percent")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 38, height: 38)
                    .background(accent.opacity(0.12), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text("耗能评级")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                    Text(score.map { "RPE \($0) / 10" } ?? "选择 1–10 分用力程度")
                        .font(.footnote)
                        .foregroundStyle(BojiColor.textSecondary)
                }
                Spacer()
                if let score {
                    Text("\(score)")
                        .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(accent)
                } else {
                    Text("去评级")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(BojiColor.actionBlue)
                }
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(BojiColor.textTertiary)
            }
            .padding(16)
            .bojiDS3Card()
        }
        .buttonStyle(.plain)
    }

    // MARK: - 顶部悬浮玻璃导航栏

    private var floatingTopBar: some View {
        HStack {
            Button {
                BojiHaptics.tick()
                if let onDone { onDone() } else { dismiss() }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .frame(width: 44, height: 44)
                    .clubFloatingGlass(in: Circle())
            }
            .buttonStyle(.bojiTap)
            .accessibilityLabel("关闭跑步战报")

            Spacer()

            HStack(spacing: 0) {
                Button {
                    BojiHaptics.tick()
                    openRunPoster()
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 13, weight: .semibold))
                        Text("分享")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(BojiColor.textPrimary)
                    .frame(width: 58, height: 44)
                }
                .buttonStyle(.bojiTap)

                Rectangle()
                    .fill(Color.primary.opacity(0.12))
                    .frame(width: 0.8, height: 22)

                Menu {
                    if shownRecord.mode == .treadmill {
                        Button {
                            showingCalibrationSheet = true
                        } label: {
                            Label("校准跑步机里程", systemImage: "slider.horizontal.3")
                        }
                    }
                    Button(role: .destructive) {
                        confirmDeleteRun = true
                    } label: {
                        Label("删除此条跑步记录", systemImage: "trash")
                    }
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 13, weight: .semibold))
                        Text("更多")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(BojiColor.textPrimary)
                    .frame(width: 54, height: 44)
                }
            }
            .padding(.horizontal, 4)
            .clubFloatingGlass(in: Capsule())
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    /// 是否采到了真实轨迹。没有轨迹就不该画地图——室内跑步机、传感器没拿到点、
    /// 权限被拒都属于这类，画出来的只会是一张和本人无关的假地图。
    private var hasRealRoute: Bool { sampledRoutePoints.count >= 2 }

    /// 没有 GPS 轨迹时的头图：同一块高度做成室内质感，不出现任何地理位置。
    private var indoorHeaderBackdrop: some View {
        ZStack {
            LinearGradient(
                colors: [
                    BojiColor.inkPrimary.opacity(0.92),
                    BojiColor.inkPrimary.opacity(0.72),
                    BojiColor.inkPrimary.opacity(0.94)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            RadialGradient(
                colors: [BojiColor.emerald.opacity(0.30), .clear],
                center: .init(x: 0.5, y: 0.42),
                startRadius: 4,
                endRadius: 190
            )
            VStack(spacing: 10) {
                Image(systemName: shownRecord.mode.icon)
                    .font(.system(size: 40, weight: .semibold))
                    .foregroundStyle(BojiColor.invertedInk.opacity(0.94))
                Text(shownRecord.mode == .treadmill ? "室内跑步机，无 GPS 轨迹" : "本次未采到 GPS 轨迹")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(BojiColor.invertedInk.opacity(0.78))
            }
            .padding(.bottom, 26)
        }
    }

    // MARK: - 1. 顶部无框全幅渐变地图与大字里程

    private var ambientRunHeaderSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .bottom) {
                // 只有真的采到轨迹点才画地图。
                // 之前这里无条件渲染 Map，室内跑步机记录没有 GPS 点，
                // 就退到写死的兜底坐标（郑州 34.7486/113.6012），画出一张"不是真实位置"的地图。
                if hasRealRoute {
                    Group {
                        if #available(iOS 17.0, *) {
                            Map(initialPosition: routeCameraPosition) {
                                MapPolyline(coordinates: sampledRoutePoints.map(\.coordinate))
                                    .stroke(
                                        LinearGradient(
                                            colors: [BojiColor.emerald, Color(red: 0.14, green: 0.58, blue: 0.96), .orange],
                                            startPoint: .leading,
                                            endPoint: .trailing
                                        ),
                                        style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round)
                                    )
                                if let start = sampledRoutePoints.first?.coordinate {
                                    Annotation("起点", coordinate: start) {
                                        Circle()
                                            .fill(BojiColor.emerald)
                                            .frame(width: 13, height: 13)
                                            .overlay(Circle().stroke(.white, lineWidth: 2.5))
                                            .shadow(radius: 3)
                                    }
                                }
                                if let end = sampledRoutePoints.last?.coordinate {
                                    Annotation("终点", coordinate: end) {
                                        Circle()
                                            .fill(Color.orange)
                                            .frame(width: 13, height: 13)
                                            .overlay(Circle().stroke(.white, lineWidth: 2.5))
                                            .shadow(radius: 3)
                                    }
                                }
                            }
                            .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
                        } else {
                            BojiRouteMap16(points: sampledRoutePoints.map(\.coordinate), live: false, markers: true)
                        }
                    }
                    .frame(height: 295)
                } else {
                    indoorHeaderBackdrop
                        .frame(height: 295)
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
                    .frame(height: 115)
                }
                .frame(height: 295)
                .allowsHitTesting(false)
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Label(shownRecord.mode.badge, systemImage: shownRecord.mode.icon)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(BojiColor.subtleSurface, in: Capsule())
                        .foregroundStyle(BojiColor.textPrimary)

                    Text("\(ClubDates.label(shownRecord.startedAt, format: "yyyy年M月d日 HH:mm"))")
                        .font(.caption)
                        .foregroundStyle(BojiColor.textSecondary)
                }

                Text(shownRecord.exerciseName)
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(BojiColor.textPrimary)

                HStack(alignment: .lastTextBaseline) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(shownRecord.distanceKM.formatted(.number.precision(.fractionLength(2))))
                            .font(.system(size: 62, weight: .black, design: .rounded).monospacedDigit())
                            .foregroundStyle(
                                LinearGradient(
                                    colors: [Color.primary.opacity(0.45), Color.primary.opacity(0.90)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                        Text("KM")
                            .font(.system(size: 22, weight: .black, design: .rounded))
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                    Spacer()
                    Text("累计里程")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(BojiColor.textSecondary)
                        .padding(.bottom, 8)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
    }

    @available(iOS 17.0, *)
    private var routeCameraPosition: MapCameraPosition {
        let pts = sampledRoutePoints
        guard pts.count >= 2 else {
            return .region(MKCoordinateRegion(
                center: defaultCoordinate,
                span: MKCoordinateSpan(latitudeDelta: 0.008, longitudeDelta: 0.008)
            ))
        }
        let lats = pts.map(\.latitude)
        let lons = pts.map(\.longitude)
        guard let minLat = lats.min(), let maxLat = lats.max(),
              let minLon = lons.min(), let maxLon = lons.max() else {
            return .automatic
        }
        let center = CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLon + maxLon) / 2)
        let span = MKCoordinateSpan(
            latitudeDelta: max(0.004, (maxLat - minLat) * 1.45),
            longitudeDelta: max(0.004, (maxLon - minLon) * 1.45)
        )
        return .region(MKCoordinateRegion(center: center, span: span))
    }

    // MARK: - 2. 四项核心指标总览条

    private var primaryStatsCard: some View {
        ClubCard {
            HStack(spacing: 0) {
                primaryStatCell(title: "运动时长", value: BojiRunMath.clockLabel(seconds: shownRecord.durationSeconds))
                Rectangle().fill(BojiColor.divider).frame(width: 1, height: 32)
                primaryStatCell(title: "平均配速", value: BojiRunMath.paceLabel(secondsPerKM: shownRecord.avgPaceSeconds))
                Rectangle().fill(BojiColor.divider).frame(width: 1, height: 32)
                primaryStatCell(title: "最佳配速", value: BojiRunMath.paceLabel(secondsPerKM: shownRecord.bestPaceSeconds))
                Rectangle().fill(BojiColor.divider).frame(width: 1, height: 32)
                primaryStatCell(title: "消耗热量", value: "\(Int(shownRecord.calories.rounded())) kcal")
            }
            .padding(.vertical, 4)
        }
    }

    private func primaryStatCell(title: String, value: String) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.system(size: 17, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(BojiColor.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(title)
                .font(.caption2)
                .foregroundStyle(BojiColor.textSecondary)
        }
        .frame(maxWidth: .infinity)
    }

    private var matchingPostureReport: AirPodsRunPostureReport? {
        guard let date = ClubDates.date(fromKey: shownRecord.dateKey),
              let reports = store.log(for: date).airpodsPostureReports, !reports.isEmpty else { return nil }
        // 按结束时间就近匹配（10 分钟窗口内），避免一天跑两次时串报告。
        let closest = reports.min {
            abs($0.recordedAt.timeIntervalSince(shownRecord.endedAt)) < abs($1.recordedAt.timeIntervalSince(shownRecord.endedAt))
        }
        if let closest, abs(closest.recordedAt.timeIntervalSince(shownRecord.endedAt)) <= 600 {
            return closest
        }
        return reports.first(where: { $0.exerciseName == shownRecord.exerciseName }) ?? reports.last
    }

    // MARK: - 3. 详细指标 Bento 矩阵

    private var metricsBentoGrid: some View {
        let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        return LazyVGrid(columns: columns, spacing: 10) {
            metricTile(label: "平均心率", value: shownRecord.avgHeartRate.map { "\($0) bpm" } ?? "—", icon: "heart.fill")
            metricTile(label: "最高心率", value: shownRecord.maxHeartRate.map { "\($0) bpm" } ?? "—", icon: "waveform.path.ecg")
            metricTile(label: "平均步频", value: shownRecord.avgCadenceSPM.map { "\($0) spm" } ?? "—", icon: "shoeprints.fill")
            metricTile(label: "累计爬升", value: "+\(Int(shownRecord.elevationGainMeters.rounded())) m", icon: "mountain.2.fill")
            metricTile(label: "累计下降", value: "-\(Int(shownRecord.elevationLossMeters.rounded())) m", icon: "arrow.down.right")
            metricTile(label: "暂停耗时", value: "\(shownRecord.pausedSeconds) 秒", icon: "pause.circle")
        }
    }

    private func metricTile(label: String, value: String, icon: String) -> some View {
        ClubCard {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: icon)
                        .foregroundStyle(BojiColor.textSecondary)
                    Text(label)
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(BojiColor.textSecondary)

                Text(value)
                    .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(BojiColor.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - 4. 每公里分段配速 (Splits 进度条列表)

    private var splitsBarSection: some View {
        let validPaces = shownRecord.splits.map(\.paceSecondsPerKM).filter { $0 > 0 }
        let fastest = validPaces.min() ?? shownRecord.avgPaceSeconds
        let slowest = max(fastest + 30, validPaces.max() ?? (shownRecord.avgPaceSeconds + 60))

        return ClubCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("每公里分段配速")
                        .font(.headline)
                        .foregroundStyle(BojiColor.textPrimary)
                    Spacer()
                    Text("最快 \(BojiRunMath.paceLabel(secondsPerKM: fastest))")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(BojiColor.emerald)
                }

                VStack(spacing: 8) {
                    ForEach(shownRecord.splits) { split in
                        let isFastest = split.paceSecondsPerKM == fastest && shownRecord.splits.count > 1
                        let ratio: Double = {
                            guard slowest > fastest else { return 0.78 }
                            let normalized = 1.0 - Double(split.paceSecondsPerKM - fastest) / Double(slowest - fastest)
                            return min(1.0, max(0.28, normalized))
                        }()

                        Button {
                            BojiHaptics.selection()
                            selectedSplitKM = selectedSplitKM == split.kmIndex ? nil : split.kmIndex
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 10) {
                                    Text("\(split.kmIndex) km")
                                        .font(.caption.weight(.bold).monospacedDigit())
                                        .foregroundStyle(BojiColor.textPrimary)
                                        .frame(width: 44, alignment: .leading)

                                    GeometryReader { geo in
                                        ZStack(alignment: .leading) {
                                            Capsule()
                                                .fill(Color.primary.opacity(0.06))
                                            Capsule()
                                                .fill(isFastest ? BojiColor.emerald : Color.primary.opacity(0.72))
                                                .frame(width: geo.size.width * ratio)
                                        }
                                    }
                                    .frame(height: 8)

                                    if let hr = split.avgHeartRate {
                                        Text("\(hr) bpm")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(BojiColor.textSecondary)
                                            .frame(width: 52, alignment: .trailing)
                                    }

                                    Text(BojiRunMath.paceLabel(secondsPerKM: split.paceSecondsPerKM))
                                        .font(.subheadline.weight(.bold).monospacedDigit())
                                        .foregroundStyle(isFastest ? BojiColor.emerald : BojiColor.textPrimary)
                                        .frame(width: 56, alignment: .trailing)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        .buttonStyle(.bojiTap)
                    }
                }
            }
        }
    }

    // MARK: - 5. 降采样配速与心率曲线

    private var telemetryChartsSection: some View {
        let validPacePts = BojiRunMath.downsamplePoints(
            shownRecord.points.filter { ($0.paceSecondsPerKM ?? 0) > 0 },
            maxCount: 60
        )
        let validHRPts = BojiRunMath.downsamplePoints(
            shownRecord.points.filter { ($0.heartRate ?? 0) > 0 },
            maxCount: 60
        )

        return ClubCard {
            VStack(alignment: .leading, spacing: 14) {
                Text("配速与心率趋势")
                    .font(.headline)
                    .foregroundStyle(BojiColor.textPrimary)

                if !validPacePts.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("配速曲线")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(BojiColor.textSecondary)
                        Chart(validPacePts) { pt in
                            AreaMark(
                                x: .value("距离", pt.distanceKM),
                                y: .value("配速", pt.paceSecondsPerKM ?? 360)
                            )
                            .foregroundStyle(BojiColor.emerald.opacity(0.15))
                            LineMark(
                                x: .value("距离", pt.distanceKM),
                                y: .value("配速", pt.paceSecondsPerKM ?? 360)
                            )
                            .foregroundStyle(BojiColor.emerald)
                            .interpolationMethod(.catmullRom)
                        }
                        .frame(height: 120)
                        .chartYAxis {
                            AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { v in
                                AxisGridLine().foregroundStyle(Color.primary.opacity(0.08))
                                if let sec = v.as(Int.self) {
                                    AxisValueLabel {
                                        Text(BojiRunMath.paceLabel(secondsPerKM: sec))
                                            .font(.caption2.monospacedDigit())
                                    }
                                }
                            }
                        }
                    }
                }

                if !validHRPts.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("心率曲线 (bpm)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(BojiColor.textSecondary)
                        Chart(validHRPts) { pt in
                            AreaMark(
                                x: .value("距离", pt.distanceKM),
                                y: .value("心率", pt.heartRate ?? 140)
                            )
                            .foregroundStyle(Color.pink.opacity(0.14))
                            LineMark(
                                x: .value("距离", pt.distanceKM),
                                y: .value("心率", pt.heartRate ?? 140)
                            )
                            .foregroundStyle(Color.pink)
                            .interpolationMethod(.catmullRom)
                        }
                        .frame(height: 110)
                        .chartYAxis {
                            AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { v in
                                AxisGridLine().foregroundStyle(Color.primary.opacity(0.08))
                                if let hr = v.as(Int.self) {
                                    AxisValueLabel {
                                        Text("\(hr)")
                                            .font(.caption2.monospacedDigit())
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - 6. 底部操作按钮区

    private var actionButtonsSection: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: syncedHealthUUID != nil ? "checkmark.circle.fill" : (health.enabled ? "arrow.triangle.2.circlepath" : "heart.text.square"))
                    .font(.caption)
                    .foregroundStyle(syncedHealthUUID != nil ? BojiColor.emerald : BojiColor.textSecondary)
                Text(healthSyncStatus ?? (shownRecord.source == "watch" ? "Apple 健康由手表写入" :
                    (health.enabled ? "已开启自动写入 Apple 健康" : "连接 Apple 健康后将自动写入跑步记录")))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(BojiColor.textSecondary)
                Spacer()
            }
            .padding(.horizontal, 4)

            Button {
                openRunPoster()
            } label: {
                Label("生成跑步海报", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(PrimaryButton())

            if shownRecord.mode == .treadmill {
                Button {
                    showingCalibrationSheet = true
                } label: {
                    Label("校准跑步机显示里程", systemImage: "slider.horizontal.3")
                }
                .buttonStyle(SecondaryButton())
            }
        }
        .onAppear {
            if shownRecord.source == "watch" {
                syncedHealthUUID = shownRecord.watchHealthWorkoutID?.uuidString
                healthSyncStatus = syncedHealthUUID == nil ? "Apple 健康写入状态请在手表查看" : "手表已写入 Apple 健康"
            } else if health.enabled && syncedHealthUUID == nil {
                syncToAppleHealth()
            }
        }
    }

    private func syncToAppleHealth() {
        Task {
            do {
                let route = sampledRoutePoints.map {
                    CLLocation(
                        coordinate: $0.coordinate,
                        altitude: $0.altitude,
                        horizontalAccuracy: 8,
                        verticalAccuracy: 8,
                        timestamp: shownRecord.startedAt.addingTimeInterval($0.timestamp)
                    )
                }
                let uid = try await health.writeConfirmedRunWorkout(
                    runID: shownRecord.id,
                    start: shownRecord.startedAt,
                    end: shownRecord.endedAt,
                    distanceKM: shownRecord.distanceKM,
                    isOutdoor: shownRecord.mode == .outdoor,
                    routeLocations: route,
                    energyKcal: shownRecord.calories
                )
                syncedHealthUUID = uid
                healthSyncStatus = uid
                BojiHaptics.success()
            } catch {
                healthSyncStatus = error.localizedDescription
            }
        }
    }

    private func openRunPoster() {
        // BUILD179 #12：原来是通用分享卡（标题 + 一段话 + 四行数字），和训练海报差距很大。
        runPoster = BojiRunPosterData(record: shownRecord, nickname: store.state.profile.nickname)
    }
}

// MARK: - 4. 跑步机结束里程校准 & 训练页专卡 & 补录弹窗

struct BojiTreadmillCalibrationSheet: View {
    let record: BojiRunRecord
    var onApply: (Double) -> Void
    var onKeepEstimated: () -> Void

    @State private var kmText: String = ""

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text("系统按步频与传感器估算本次约 \(record.distanceKM.formatted(.number.precision(.fractionLength(2)))) 公里。如果跑步机屏幕显示不同，请填入跑台实际公里数以重算平均配速：")
                    .font(.subheadline)
                    .foregroundStyle(BojiColor.textSecondary)

                HStack {
                    TextField("例如 5.20", text: $kmText)
                        .keyboardType(.decimalPad)
                        .font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit())
                        .padding(12)
                        .background(BojiColor.inputSurface, in: RoundedRectangle(cornerRadius: 16))
                    Text("km")
                        .font(.headline)
                        .foregroundStyle(BojiColor.textSecondary)
                }

                Spacer()

                HStack(spacing: 12) {
                    Button("保留估算值") { onKeepEstimated() }
                        .buttonStyle(SecondaryButton())

                    Button("应用校准里程") {
                        let parsed = Double(kmText.replacingOccurrences(of: ",", with: ".")) ?? record.distanceKM
                        onApply(max(0.05, min(200, parsed)))
                    }
                    .buttonStyle(PrimaryButton())
                }
            }
            .padding(20)
            .navigationTitle("校准跑步机里程")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                kmText = record.distanceKM.formatted(.number.precision(.fractionLength(2)))
            }
            .clubKeyboardDone()
        }
    }
}

struct BojiRunWorkoutRowCard: View {
    let exercise: Exercise
    let date: Date

    @ObservedObject private var runTrackStore = BojiRunTrackStore.shared
    @State private var showingLaunchSheet = false
    @State private var showingManualEntry = false
    @State private var selectedRunRecord: BojiRunRecord?

    private var dateKey: String { ClubDates.key(date) }

    private var matchedRecord: BojiRunRecord? {
        if let trackID = exercise.sets.compactMap(\.runTrackID).first,
           let direct = runTrackStore.record(id: trackID) {
            return direct
        }
        return runTrackStore.record(for: exercise.id, dateKey: dateKey)
    }

    private var completedSets: [TrainingSet] {
        exercise.sets.filter(\.validCompletion)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                if let rec = matchedRecord, rec.points.count >= 2 {
                    RunRoutePreviewCanvas(record: rec, compact: true)
                        .frame(width: 68, height: 52)
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(BojiColor.subtleSurface)
                        Image(systemName: exercise.sets.first?.runMode == BojiRunMode.treadmill.rawValue ? "figure.run.treadmill" : "figure.run")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                    }
                    .frame(width: 52, height: 52)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(matchedRecord?.mode.badge ?? exercise.equipment ?? "户外 GPS / 跑步机")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                        if let rec = matchedRecord {
                            Text("\(rec.splits.count) 分段  \(Int(rec.calories.rounded())) kcal")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                    }
                    Text(summarySubtitle)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(completedSets.isEmpty ? BojiColor.textSecondary : BojiColor.emerald)
                }

                Spacer()

                if !completedSets.isEmpty {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(BojiColor.emerald)
                }
            }

            HStack(spacing: 10) {
                if let rec = matchedRecord {
                    Button {
                        BojiHaptics.tick()
                        selectedRunRecord = rec
                    } label: {
                        Label("查看轨迹与分段战报", systemImage: "map.fill")
                    }
                    .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .small, fillsWidth: true))

                    Button {
                        BojiHaptics.tick()
                        showingLaunchSheet = true
                    } label: {
                        Label("再跑一段", systemImage: "play.fill")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 14)
                            .frame(minHeight: 38)
                            .background(BojiColor.inputSurface, in: Capsule())
                    }
                    .buttonStyle(.bojiTap)
                } else {
                    Button {
                        BojiHaptics.tick()
                        showingLaunchSheet = true
                    } label: {
                        Label("打开跑步", systemImage: "figure.run")
                    }
                    .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .small, fillsWidth: true))

                    Button {
                        BojiHaptics.tick()
                        showingManualEntry = true
                    } label: {
                        Label("补录", systemImage: "square.and.pencil")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 14)
                            .frame(minHeight: 38)
                            .background(BojiColor.inputSurface, in: Capsule())
                    }
                    .buttonStyle(.bojiTap)
                }
            }
        }
        .sheet(isPresented: $showingLaunchSheet) {
            BojiRunLaunchSheet(
                targetDate: date,
                existingExerciseID: exercise.id,
                existingExerciseName: exercise.displayName
            )
        }
        .sheet(isPresented: $showingManualEntry) {
            BojiManualRunEntrySheet(
                targetDate: date,
                existingExerciseID: exercise.id,
                defaultMode: exercise.sets.first?.runMode == BojiRunMode.treadmill.rawValue ? .treadmill : .outdoor,
                onSaved: { rec in selectedRunRecord = rec }
            )
        }
        .fullScreenCover(item: $selectedRunRecord) { rec in
            BojiRunSummaryView(record: rec)
        }
    }

    private var summarySubtitle: String {
        if let rec = matchedRecord {
            return "\(rec.distanceKM.formatted(.number.precision(.fractionLength(2)))) km  \(BojiRunMath.clockLabel(seconds: rec.durationSeconds))  配速 \(BojiRunMath.paceLabel(secondsPerKM: rec.avgPaceSeconds))"
        }
        if let done = completedSets.last {
            return done.cardioSummaryLabel.isEmpty ? "已完成记录" : done.cardioSummaryLabel
        }
        if let targetMins = exercise.sets.first?.durationSeconds {
            return "目标 \(max(1, targetMins / 60)) 分钟"
        }
        return "户外 GPS 或跑步机模式"
    }
}

struct BojiManualRunEntrySheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: AppStore

    let targetDate: Date
    var existingExerciseID: UUID? = nil
    var defaultMode: BojiRunMode = .outdoor
    var onSaved: ((BojiRunRecord) -> Void)? = nil

    @State private var mode: BojiRunMode = .outdoor
    @State private var distanceText: String = "5.00"
    @State private var minutes: Int = 30
    @State private var seconds: Int = 0
    @State private var heartRateText: String = ""
    @State private var elevationText: String = ""

    var body: some View {
        NavigationStack {
            Form {
                Picker("模式", selection: $mode) {
                    ForEach(BojiRunMode.allCases, id: \.self) { item in
                        Text(item.title).tag(item)
                    }
                }
                Section("核心指标") {
                    HStack {
                        Text("距离 (km)")
                        Spacer()
                        TextField("5.00", text: $distanceText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                    }
                    Stepper("时长（分钟）：\(minutes)", value: $minutes, in: 1...360)
                    Stepper("秒数：\(seconds)", value: $seconds, in: 0...59)
                }
                Section("可选生理指标") {
                    HStack {
                        Text("平均心率 (bpm)")
                        Spacer()
                        TextField("可留空", text: $heartRateText)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                    }
                    HStack {
                        Text("累计爬升 (m)")
                        Spacer()
                        TextField("0", text: $elevationText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                    }
                }
            }.clubSettingsListChrome()
            .navigationTitle("补录跑步记录")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { mode = defaultMode }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let dist = max(0.05, min(200, Double(distanceText.replacingOccurrences(of: ",", with: ".")) ?? 3.0))
                        let totalSecs = max(30, minutes * 60 + seconds)
                        let hr = Int(heartRateText)
                        let elev = max(0, Double(elevationText) ?? 0)
                        let avgPace = BojiRunMath.paceSecondsPerKM(durationSeconds: totalSecs, distanceKM: dist) ?? 0
                        let splits = BojiRunMath.computeSplits(from: [], totalDurationSeconds: totalSecs, totalDistanceKM: dist)
                        let now = Date()
                        let effectiveWeight = store.effectiveWeightKilograms(for: targetDate) ?? store.state.profile.weight
                        let record = BojiRunRecord(
                            id: UUID(),
                            accountID: store.editingAccountID ?? 0,
                            dateKey: ClubDates.key(targetDate),
                            exerciseID: existingExerciseID,
                            exerciseName: mode.title,
                            mode: mode,
                            startedAt: now.addingTimeInterval(-TimeInterval(totalSecs)),
                            endedAt: now,
                            durationSeconds: totalSecs,
                            pausedSeconds: 0,
                            distanceKM: (dist * 100).rounded() / 100,
                            calories: BojiRunMath.estimateCalories(bodyWeightKG: effectiveWeight, distanceKM: dist, durationSeconds: totalSecs),
                            avgPaceSeconds: avgPace,
                            bestPaceSeconds: splits.map(\.paceSecondsPerKM).min() ?? avgPace,
                            avgHeartRate: hr,
                            maxHeartRate: hr,
                            avgCadenceSPM: nil,
                            elevationGainMeters: elev,
                            elevationLossMeters: 0,
                            splits: splits,
                            points: [],
                            source: "manual_log"
                        )
                        BojiRunTrackStore.shared.saveRecord(record)
                        _ = store.commitCompletedRunRecord(record, on: targetDate)
                        BojiHaptics.success()
                        dismiss()
                        onSaved?(record)
                    }
                    .fontWeight(.semibold)
                }
            }
            .clubKeyboardDone()
        }
    }
}

private func latestRunningWorkout(from workouts: [DeviceWorkout], date: Date) -> DeviceWorkout? {
    let cal = Calendar.current
    return workouts
        .filter { cal.isDate($0.start, inSameDayAs: date) && ($0.name.contains("跑") || ($0.distanceKM ?? 0) > 0.2) }
        .sorted { $0.start > $1.start }
        .first
}

private func convertDeviceWorkoutToRunRecord(
    _ workout: DeviceWorkout,
    date: Date,
    accountID: Int,
    exerciseID: UUID?
) -> BojiRunRecord {
    let totalSecs = max(60, Int((workout.minutes * 60).rounded()))
    let dist = max(0.1, workout.distanceKM ?? 0)
    let avgPace = BojiRunMath.paceSecondsPerKM(durationSeconds: totalSecs, distanceKM: dist) ?? 0
    let splits = BojiRunMath.computeSplits(from: [], totalDurationSeconds: totalSecs, totalDistanceKM: dist)
    return BojiRunRecord(
        id: UUID(),
        accountID: accountID,
        dateKey: ClubDates.key(date),
        exerciseID: exerciseID,
        exerciseName: workout.name,
        mode: workout.name.contains("室内") || workout.name.contains("跑步机") ? .treadmill : .outdoor,
        startedAt: workout.start,
        endedAt: workout.end,
        durationSeconds: totalSecs,
        pausedSeconds: 0,
        distanceKM: (dist * 100).rounded() / 100,
        calories: workout.calories ?? BojiRunMath.estimateCalories(bodyWeightKG: 65, distanceKM: dist, durationSeconds: totalSecs),
        avgPaceSeconds: avgPace,
        bestPaceSeconds: splits.map(\.paceSecondsPerKM).min() ?? avgPace,
        avgHeartRate: workout.averageHeartRate.map { Int($0.rounded()) },
        maxHeartRate: nil,
        avgCadenceSPM: nil,
        elevationGainMeters: workout.elevationGainMeters ?? 0,
        elevationLossMeters: 0,
        splits: splits,
        points: [],
        source: "apple_health"
    )
}

// MARK: - 室内器械有氧全屏准备页 + 实时仪表盘（爬坡机 / 跑步机 / 楼梯机 / 动感单车 / 椭圆机 / 划船机 / 跳绳）

struct BojiCardioCoursePreset: Identifiable, Equatable {
    let id: String
    let title: String
    let subtitle: String
    let speedDelta: Double
    let inclineDelta: Double

    static let presets: [BojiCardioCoursePreset] = [
        .init(id: "none", title: "不用", subtitle: "按固定速度与坡度，随时手动加减", speedDelta: 0, inclineDelta: 0),
        .init(id: "12_3_30", title: "12-3-30 经典爬坡", subtitle: "坡度 12%  速度 4.8 km/h  30 分钟", speedDelta: 0, inclineDelta: 0),
        .init(id: "hiit_wave", title: "HIIT 波浪变速", subtitle: "每 2 分钟交替提速/降速，燃脂拉满", speedDelta: 1.5, inclineDelta: 2.0),
        .init(id: "pyramid", title: "阶梯递增爬升", subtitle: "每 5 分钟坡度递升 2%，稳步突破", speedDelta: 0.4, inclineDelta: 2.0)
    ]
}

/// 滑动条的配色环境：深色底（运动中仪表盘）与跟随主题（准备页）。
enum BojiSlideActionTone {
    case dark
    case adaptive
    /// BUILD170：结束类操作专用。实心墨色滑块 + 系统填充轨道，浅色/深色背景下对比度都 ≥ 4.5:1。
    /// 原来的「滑动结束」用 .dark（白色 10% 轨道 + 金色细边），有氧页跟随系统浅色后几乎看不见。
    case solid
}

struct BojiSlideActionTrack: View {
    let title: String
    let symbol: String
    var accent: Color = Color(red: 0.86, green: 0.98, blue: 0.24)
    /// 原来只有一套白色半透明轨道，压在浅色背景上基本看不见，所以补一个跟随主题的档位。
    var tone: BojiSlideActionTone = .dark
    let onComplete: () -> Void

    @State private var dragX: CGFloat = 0
    @State private var triggered = false

    private var trackFill: Color {
        switch tone {
        case .dark: return Color.white.opacity(0.10)
        case .adaptive: return BojiColor.subtleSurface
        case .solid: return Color(uiColor: .tertiarySystemFill)
        }
    }

    private var trackStroke: Color {
        switch tone {
        case .dark: return Color.white.opacity(0.16)
        case .adaptive: return BojiColor.outline
        case .solid: return Color(uiColor: .separator)
        }
    }

    private var knobFill: Color {
        switch tone {
        case .dark: return Color.white.opacity(0.16)
        case .adaptive: return BojiColor.cardSurface
        case .solid: return BojiColor.inkPrimary
        }
    }

    private var iconColor: Color {
        switch tone {
        case .dark: return .white
        case .adaptive: return accent
        case .solid: return BojiColor.invertedInk
        }
    }

    private func labelColor(_ progress: CGFloat) -> Color {
        switch tone {
        case .dark: return Color.white.opacity(max(0.2, 0.82 - progress * 0.6))
        case .adaptive: return BojiColor.textSecondary.opacity(max(0.35, 1 - progress * 0.5))
        case .solid: return BojiColor.textPrimary.opacity(max(0.3, 1 - progress * 0.7))
        }
    }

    var body: some View {
        GeometryReader { geo in
            let knobSize: CGFloat = 58
            let inset: CGFloat = 5
            let maxDrag = max(1, geo.size.width - knobSize - inset * 2)
            let progress = min(1, max(0, dragX / maxDrag))

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(trackFill)
                    .overlay(
                        Capsule()
                            .stroke(trackStroke, lineWidth: 1)
                    )

                // 滑动填充光轨
                Capsule()
                    .fill(accent.opacity(0.22 * progress))
                    .frame(width: min(geo.size.width, knobSize + inset * 2 + dragX))

                Text(title)
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                    .foregroundStyle(labelColor(progress))
                    .frame(maxWidth: .infinity)

                Circle()
                    .fill(knobFill)
                    .frame(width: knobSize, height: knobSize)
                    .overlay(
                        Circle()
                            .stroke(accent.opacity(0.55 + progress * 0.45), lineWidth: 1.8)
                    )
                    .overlay(
                        Image(systemName: symbol)
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(iconColor)
                    )
                    .offset(x: inset + dragX)
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                guard !triggered else { return }
                                dragX = min(maxDrag, max(0, value.translation.width))
                            }
                            .onEnded { _ in
                                guard !triggered else { return }
                                if dragX >= maxDrag * 0.72 {
                                    triggered = true
                                    BojiHaptics.success()
                                    withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                                        dragX = maxDrag
                                    }
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
                                        onComplete()
                                    }
                                } else {
                                    BojiHaptics.tick()
                                    withAnimation(.spring(response: 0.34, dampingFraction: 0.76)) {
                                        dragX = 0
                                    }
                                }
                            }
                    )
            }
        }
        .frame(height: 68)
    }
}

// MARK: - 室内有氧全局引擎与磁盘草稿持久化（彻底解决回桌面 / 切后台终止消失）

struct BojiCardioDraft: Codable, Equatable {
    var accountID: Int
    var machine: BojiCardioMachineKind
    var dateKey: String
    var targetExerciseID: UUID?
    var targetMinutes: Int
    var speedKMH: Double
    var inclinePercent: Double
    var courseID: String
    var keepScreenAwake: Bool
    var watchHeartRateEnabled: Bool
    var watchBlockID: UUID
    var startedAt: Date
    var elapsedSeconds: Int
    var pausedAccumulated: TimeInterval
    var pauseBeganAt: Date?
    var isPaused: Bool
    var totalElevationMeters: Double
    var totalDistanceKM: Double
    var totalCalories: Double
    var segments: [CardioIntervalSegment]
    var currentSegmentStart: Int
    var heartRateSamples: [Int]
    var watchEnergyBaseline: Double?
    var updatedAt: Date
}

@MainActor
final class BojiCardioEngine: ObservableObject {
    static let shared = BojiCardioEngine()

    enum Phase: Equatable {
        case idle
        case running
        case paused
    }

    @Published private(set) var phase: Phase = .idle
    @Published var isPresentingCockpit: Bool = false
    @Published var cockpitMinimized: Bool = false
    @Published private(set) var pendingDraft: BojiCardioDraft?

    @Published var machine: BojiCardioMachineKind = .treadmill
    @Published var date: Date = Date()
    @Published var targetExerciseID: UUID?
    @Published var targetMinutes: Int = 0
    @Published var speedKMH: Double = 8.0
    @Published var inclinePercent: Double = 1.0
    @Published var selectedCourse: BojiCardioCoursePreset = BojiCardioCoursePreset.presets[0]
    @Published var keepScreenAwake: Bool = true {
        didSet {
            if isSessionActive && isPresentingCockpit {
                UIApplication.shared.isIdleTimerDisabled = keepScreenAwake
            }
        }
    }
    @Published var watchHeartRateEnabled: Bool = true

    @Published private(set) var startedAt: Date?
    @Published private(set) var elapsedSeconds: Int = 0
    @Published private(set) var totalElevationMeters: Double = 0
    @Published private(set) var totalDistanceKM: Double = 0
    @Published private(set) var totalCalories: Double = 0
    @Published private(set) var segments: [CardioIntervalSegment] = []
    @Published private(set) var heartRateSamples: [Int] = []
    @Published private(set) var watchSilentHint: Bool = false
    @Published private(set) var lastValidHeartRate: Int?
    @Published private(set) var lastHeartRateAt: Date?
    @Published var finishedSessionID: UUID?

    var isSessionActive: Bool { phase != .idle }
    var isPaused: Bool { phase == .paused }

    private var accountID: Int?
    private weak var boundStore: AppStore?
    private weak var boundWatchSync: BojiWatchSyncService?
    private weak var boundHealth: HealthDataService?
    private var onFinishedCallback: ((UUID) -> Void)?

    private var watchBlockID = UUID()
    private var currentSegmentStart: Int = 0
    private var targetReachedNotified = false
    private var pausedAccumulated: TimeInterval = 0
    private var pauseBeganAt: Date?
    private var watchEnergyBaseline: Double?
    private var tickTimer: Timer?
    private var lastDraftPersistAt: Date = .distantPast
    private var didFinishOnce = false

    private init() {}

    // MARK: 账号与草稿磁盘读写

    func activate(accountID: Int?) {
        if self.accountID == accountID { return }
        if isSessionActive {
            persistDraft(force: true)
            stopTimerOnly()
            resetInMemoryState()
        }
        self.accountID = accountID
        loadPendingDraft()
    }

    private func draftURL(for accountID: Int) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("BojiClub", isDirectory: true)
        return dir.appendingPathComponent("cardio_active_draft_\(accountID).json")
    }

    private func loadPendingDraft() {
        guard let accountID else { pendingDraft = nil; return }
        let url = draftURL(for: accountID)
        guard let data = try? Data(contentsOf: url),
              let draft = try? JSONDecoder().decode(BojiCardioDraft.self, from: data) else {
            pendingDraft = nil
            return
        }
        // 超过 12 小时未更新的孤儿草稿自动丢弃，避免陈旧干扰。
        if Date().timeIntervalSince(draft.updatedAt) > 12 * 3600 {
            try? FileManager.default.removeItem(at: url)
            pendingDraft = nil
            return
        }
        pendingDraft = draft
    }

    func persistDraft(force: Bool = false) {
        guard isSessionActive, let startedAt, let accountID = accountID ?? boundStore?.editingAccountID else { return }
        let now = Date()
        if !force, now.timeIntervalSince(lastDraftPersistAt) < 8 { return }
        lastDraftPersistAt = now
        let draft = BojiCardioDraft(
            accountID: accountID,
            machine: machine,
            dateKey: ClubDates.key(date),
            targetExerciseID: targetExerciseID,
            targetMinutes: targetMinutes,
            speedKMH: speedKMH,
            inclinePercent: inclinePercent,
            courseID: selectedCourse.id,
            keepScreenAwake: keepScreenAwake,
            watchHeartRateEnabled: watchHeartRateEnabled,
            watchBlockID: watchBlockID,
            startedAt: startedAt,
            elapsedSeconds: elapsedSeconds,
            pausedAccumulated: pausedAccumulated,
            pauseBeganAt: pauseBeganAt,
            isPaused: isPaused,
            totalElevationMeters: totalElevationMeters,
            totalDistanceKM: totalDistanceKM,
            totalCalories: totalCalories,
            segments: segments,
            currentSegmentStart: currentSegmentStart,
            heartRateSamples: Array(heartRateSamples.suffix(1800)),
            watchEnergyBaseline: watchEnergyBaseline,
            updatedAt: now
        )
        let url = draftURL(for: accountID)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(draft) {
            try? data.write(to: url, options: [.atomic])
        }
    }

    private func clearDraft() {
        pendingDraft = nil
        guard let accountID = accountID ?? boundStore?.editingAccountID else { return }
        try? FileManager.default.removeItem(at: draftURL(for: accountID))
    }

    func discardPendingDraft() {
        clearDraft()
    }

    // MARK: 实时计算属性

    var userWeightKG: Double {
        let w = boundStore?.effectiveWeightKilograms(for: date) ?? boundStore?.state.profile.weight ?? 68.0
        return w > 25 ? w : 68.0
    }

    private var userAge: Int {
        let a = boundStore?.state.profile.age ?? 28
        return a > 0 ? a : 28
    }

    private var userIsMale: Bool {
        let g = (boundStore?.state.profile.gender ?? "").lowercased()
        return !(g.contains("女") || g == "female" || g == "f")
    }

    var currentClimbRateMH: Int {
        let mps = BojiCardioPhysics.elevationMetersPerSecond(machine: machine, speedKMH: speedKMH, inclinePercent: inclinePercent)
        return Int((mps * 3600.0).rounded())
    }

    /// 0–15 秒内视为实时新鲜心率。
    var watchTelemetryFresh: Bool {
        guard let updated = boundWatchSync?.liveTelemetryUpdatedAt else { return false }
        return Date().timeIntervalSince(updated) < 15
    }

    /// 15–45 秒视为短暂延迟（保留显示上次心率但标注延迟提示）。
    var watchTelemetryDelayed: Bool {
        guard let updated = lastHeartRateAt else { return false }
        let age = Date().timeIntervalSince(updated)
        return age >= 15 && age < 45
    }

    var liveHeartRate: Int? {
        guard watchHeartRateEnabled else { return nil }
        if let watchSync = boundWatchSync, watchTelemetryFresh, (31...240).contains(watchSync.liveHeartRateBPM) {
            return watchSync.liveHeartRateBPM
        }
        if watchTelemetryDelayed, let cached = lastValidHeartRate {
            return cached
        }
        return nil
    }

    /// 手表实测净活动能量；满 120 秒且数据新鲜时启用，120–150 秒做平滑过渡避免数值跳变。
    var watchMeasuredCalories: Double? {
        guard watchHeartRateEnabled, watchTelemetryFresh,
              let watchSync = boundWatchSync,
              let base = watchEnergyBaseline,
              elapsedSeconds >= 120 else { return nil }
        let delta = watchSync.liveActiveEnergyKcal - base
        return delta > 1 ? delta : nil
    }

    var displayCalories: Double {
        guard let measured = watchMeasuredCalories else { return totalCalories }
        if elapsedSeconds < 150 {
            let blend = Double(elapsedSeconds - 120) / 30.0
            return totalCalories * (1.0 - blend) + measured * blend
        }
        return measured
    }

    var caloriesLabel: String {
        if watchMeasuredCalories != nil { return "千卡  手表" }
        if liveHeartRate != nil { return "千卡  心率校准" }
        return "千卡  净消耗"
    }

    var heartRateStatusText: String? {
        guard watchHeartRateEnabled else { return nil }
        if let watchSync = boundWatchSync {
            if watchSync.watchHeartRateAuthorized == false {
                return "请在 Apple Watch 的健康权限中开启心率读取"
            }
            if liveHeartRate != nil {
                return watchTelemetryDelayed ? "手表心率同步稍有延迟，稍后自动恢复" : nil
            }
            if let notice = watchSync.watchLaunchNotice { return notice }
            if !watchSync.isPaired { return "未配对 Apple Watch，当前使用器械公式估算" }
            if !watchSync.isWatchAppInstalled { return "请先在 Watch App 中安装薄肌俱乐部" }
        }
        if watchSilentHint { return "等待手表回传心率，请抬腕确认表端薄肌俱乐部已打开" }
        return nil
    }

    private var currentWatchBlock: BojiWatchActiveBlock {
        BojiWatchActiveBlock(
            id: targetExerciseID ?? watchBlockID,
            name: machine.title,
            outdoor: false,
            startedAt: startedAt ?? Date(),
            paused: isPaused
        )
    }

    // MARK: 生命周期控制

    func startSession(
        machine: BojiCardioMachineKind,
        date: Date,
        targetExerciseID: UUID?,
        targetMinutes: Int,
        speedKMH: Double,
        inclinePercent: Double,
        course: BojiCardioCoursePreset,
        keepScreenAwake: Bool,
        watchHeartRateEnabled: Bool,
        store: AppStore,
        watchSync: BojiWatchSyncService,
        health: HealthDataService,
        onFinished: ((UUID) -> Void)?
    ) {
        self.boundStore = store
        self.boundWatchSync = watchSync
        self.boundHealth = health
        self.accountID = store.editingAccountID
        self.onFinishedCallback = onFinished

        self.machine = machine
        self.date = date
        self.targetExerciseID = targetExerciseID
        self.targetMinutes = targetMinutes
        self.speedKMH = speedKMH
        self.inclinePercent = inclinePercent
        self.selectedCourse = course
        self.keepScreenAwake = keepScreenAwake
        self.watchHeartRateEnabled = watchHeartRateEnabled
        self.watchBlockID = UUID()

        self.startedAt = Date()
        self.elapsedSeconds = 0
        self.totalElevationMeters = 0
        self.totalDistanceKM = 0
        self.totalCalories = 0
        self.segments = []
        self.currentSegmentStart = 0
        self.targetReachedNotified = false
        self.pausedAccumulated = 0
        self.pauseBeganAt = nil
        self.heartRateSamples = []
        self.watchEnergyBaseline = nil
        self.watchSilentHint = false
        self.lastValidHeartRate = nil
        self.lastHeartRateAt = nil
        self.finishedSessionID = nil
        self.didFinishOnce = false
        self.pendingDraft = nil

        self.phase = .running
        self.cockpitMinimized = false
        self.isPresentingCockpit = true

        UIApplication.shared.isIdleTimerDisabled = keepScreenAwake
        if watchHeartRateEnabled && watchSync.isSupported && watchSync.isPaired && watchSync.isWatchAppInstalled {
            watchSync.setActiveBlock(currentWatchBlock, store: store, date: date, forceLaunchWatch: true)
        }
        startTickTimer()
        pushCardioActivity()
        persistDraft(force: true)
    }

    func resumeDraft(_ draft: BojiCardioDraft, store: AppStore, watchSync: BojiWatchSyncService?, health: HealthDataService?) {
        self.boundStore = store
        self.boundWatchSync = watchSync
        self.boundHealth = health
        self.accountID = draft.accountID
        self.onFinishedCallback = nil

        self.machine = draft.machine
        self.date = ClubDates.date(fromKey: draft.dateKey) ?? Date()
        self.targetExerciseID = draft.targetExerciseID
        self.targetMinutes = draft.targetMinutes
        self.speedKMH = draft.speedKMH
        self.inclinePercent = draft.inclinePercent
        self.selectedCourse = BojiCardioCoursePreset.presets.first(where: { $0.id == draft.courseID }) ?? BojiCardioCoursePreset.presets[0]
        self.keepScreenAwake = draft.keepScreenAwake
        self.watchHeartRateEnabled = draft.watchHeartRateEnabled
        self.watchBlockID = draft.watchBlockID

        self.startedAt = draft.startedAt
        self.elapsedSeconds = draft.elapsedSeconds
        self.pausedAccumulated = draft.pausedAccumulated
        self.pauseBeganAt = draft.pauseBeganAt
        self.totalElevationMeters = draft.totalElevationMeters
        self.totalDistanceKM = draft.totalDistanceKM
        self.totalCalories = draft.totalCalories
        self.segments = draft.segments
        self.currentSegmentStart = draft.currentSegmentStart
        self.heartRateSamples = draft.heartRateSamples
        self.watchEnergyBaseline = draft.watchEnergyBaseline
        self.targetReachedNotified = draft.targetMinutes > 0 && draft.elapsedSeconds >= draft.targetMinutes * 60
        self.watchSilentHint = false
        self.finishedSessionID = nil
        self.didFinishOnce = false
        self.pendingDraft = nil

        // v28 P0-7：杀进程恢复草稿时默认进入暂停态（与 BojiRunEngine 一致），并把离线时间计入 pauseBeganAt，
        // 绝不把关掉 App 的离线时间按 6 小时直接算成幽灵里程、爬升和热量！
        let now = Date()
        let activeAtSave = TimeInterval(max(0, draft.elapsedSeconds))
        let totalSinceStart = max(0, now.timeIntervalSince(draft.startedAt))
        self.pausedAccumulated = max(draft.pausedAccumulated, max(0, totalSinceStart - activeAtSave))
        self.pauseBeganAt = now
        self.phase = .paused
        self.cockpitMinimized = false
        self.isPresentingCockpit = true

        UIApplication.shared.isIdleTimerDisabled = keepScreenAwake
        if watchHeartRateEnabled {
            watchSync?.setActiveBlock(currentWatchBlock, store: store, date: date, forceLaunchWatch: true)
        }
        startTickTimer()
        pushCardioActivity()
        persistDraft(force: true)
    }

    func handleBackgroundSuspend() {
        guard isSessionActive else { return }
        if !isPaused { tick() }
        persistDraft(force: true)
        pushCardioActivity()
    }

    func handleForegroundResume() {
        guard isSessionActive else { return }
        if tickTimer == nil { startTickTimer() }
        tick()
        pushCardioActivity()
        if isPresentingCockpit {
            UIApplication.shared.isIdleTimerDisabled = keepScreenAwake
        }
    }

    func minimizeCockpit() {
        guard isSessionActive else { return }
        cockpitMinimized = true
        isPresentingCockpit = false
        UIApplication.shared.isIdleTimerDisabled = false
        persistDraft(force: true)
    }

    func restoreCockpit() {
        guard isSessionActive else { return }
        cockpitMinimized = false
        isPresentingCockpit = true
        UIApplication.shared.isIdleTimerDisabled = keepScreenAwake
        tick()
    }

    func handleCockpitDismissedExternally() {
        if isSessionActive && finishedSessionID == nil {
            cockpitMinimized = true
            isPresentingCockpit = false
            UIApplication.shared.isIdleTimerDisabled = false
            persistDraft(force: true)
        } else {
            isPresentingCockpit = false
            cockpitMinimized = false
        }
    }

    func togglePause() {
        guard isSessionActive else { return }
        let now = Date()
        if isPaused {
            if let began = pauseBeganAt { pausedAccumulated += max(0, now.timeIntervalSince(began)) }
            pauseBeganAt = nil
            phase = .running
        } else {
            tick()
            pauseBeganAt = now
            phase = .paused
        }
        if watchHeartRateEnabled, let store = boundStore {
            boundWatchSync?.setActiveBlock(currentWatchBlock, store: store, date: date, forceLaunchWatch: false)
        }
        pushCardioActivity()
        persistDraft(force: true)
    }

    func adjustParameters(newSpeed: Double, newIncline: Double) {
        let clampedSpeed = machine.supportsSpeed ? max(machine.minSpeedKMH, min(machine.maxSpeedKMH, (newSpeed * 10).rounded() / 10)) : speedKMH
        let clampedIncline = machine.supportsIncline || machine == .jumpRope || machine == .swimming
            ? max(machine.minInclineOrLevel, min(machine.maxInclineOrLevel, (newIncline * 10).rounded() / 10))
            : inclinePercent
        if elapsedSeconds > currentSegmentStart {
            segments.append(CardioIntervalSegment(startSecond: currentSegmentStart, endSecond: elapsedSeconds, speedKMH: speedKMH, inclinePercent: inclinePercent))
            currentSegmentStart = elapsedSeconds
        }
        speedKMH = clampedSpeed
        inclinePercent = clampedIncline
        persistDraft(force: true)
    }

    func abandonSession() {
        stopTimerOnly()
        TrainingActivityService.shared.endExclusive()
        UIApplication.shared.isIdleTimerDisabled = false
        if let store = boundStore {
            boundWatchSync?.setActiveBlock(nil, store: store, date: date)
        }
        clearDraft()
        resetInMemoryState()
    }

    func finishSession() {
        guard isSessionActive else { return }
        if !isPaused { tick() }
        let measuredCalories = watchMeasuredCalories
        let samples = heartRateSamples
        let start = startedAt ?? Date().addingTimeInterval(-TimeInterval(max(1, elapsedSeconds)))
        let end = Date()
        stopTimerOnly()
        TrainingActivityService.shared.endExclusive()
        UIApplication.shared.isIdleTimerDisabled = false
        if let store = boundStore {
            boundWatchSync?.setActiveBlock(nil, store: store, date: date)
        }
        if elapsedSeconds > currentSegmentStart {
            segments.append(CardioIntervalSegment(startSecond: currentSegmentStart, endSecond: elapsedSeconds, speedKMH: speedKMH, inclinePercent: inclinePercent))
        }
        let totalDur = max(1, elapsedSeconds)
        let avgSpeed: Double
        let avgIncline: Double
        if !segments.isEmpty {
            let weightedSpeed = segments.reduce(0.0) { $0 + $1.speedKMH * Double(max(1, $1.endSecond - $1.startSecond)) }
            let weightedInc = segments.reduce(0.0) { $0 + $1.inclinePercent * Double(max(1, $1.endSecond - $1.startSecond)) }
            let segSum = Double(max(1, segments.reduce(0) { $0 + max(1, $1.endSecond - $1.startSecond) }))
            avgSpeed = weightedSpeed / segSum
            avgIncline = weightedInc / segSum
        } else {
            avgSpeed = speedKMH
            avgIncline = inclinePercent
        }
        let floorsEst = machine.usesElevationPrimary ? Int((totalElevationMeters / 3.0).rounded()) : 0
        let finalKcal = measuredCalories ?? totalCalories
        let detail = CardioSessionDetail(
            machine: machine,
            targetMinutes: targetMinutes > 0 ? targetMinutes : nil,
            elapsedSeconds: totalDur,
            distanceKM: totalDistanceKM,
            elevationGainMeters: totalElevationMeters,
            floors: floorsEst,
            avgSpeedKMH: avgSpeed,
            avgInclinePercent: avgIncline,
            estimatedCalories: finalKcal,
            avgHeartRate: samples.isEmpty ? nil : samples.reduce(0, +) / samples.count,
            courseName: selectedCourse.id == "none" ? nil : selectedCourse.title,
            segments: segments,
            maxHeartRate: samples.max(),
            heartRateSeries: Self.heartRateSeries(samples),
            caloriesMeasuredByWatch: measuredCalories != nil ? true : nil
        )
        clearDraft()
        phase = .idle
        cockpitMinimized = false
        let totalPaused = pausedAccumulated + (pauseBeganAt.map { max(0, end.timeIntervalSince($0)) } ?? 0)
        if let store = boundStore,
           let sid = store.saveIndoorCardioSession(detail, startedAt: start, endedAt: end, pausedSeconds: totalPaused, on: date, targetExerciseID: targetExerciseID) {
            if targetExerciseID != nil {
                onFinishedCallback?(sid)
                onFinishedCallback = nil
                isPresentingCockpit = false
            } else {
                finishedSessionID = sid
            }
        } else {
            isPresentingCockpit = false
        }
    }

    func closeAfterFinish(_ id: UUID) {
        guard !didFinishOnce else { return }
        didFinishOnce = true
        finishedSessionID = nil
        UIApplication.shared.isIdleTimerDisabled = false
        onFinishedCallback?(id)
        onFinishedCallback = nil
        isPresentingCockpit = false
        cockpitMinimized = false
    }

    // MARK: 定时补算

    private func startTickTimer() {
        stopTimerOnly()
        let timer = Timer(timeInterval: 1.0, repeats: true) { _ in
            Task { @MainActor in BojiCardioEngine.shared.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer
    }

    private func stopTimerOnly() {
        tickTimer?.invalidate()
        tickTimer = nil
    }

    private func resetInMemoryState() {
        phase = .idle
        isPresentingCockpit = false
        cockpitMinimized = false
        startedAt = nil
        elapsedSeconds = 0
        totalElevationMeters = 0
        totalDistanceKM = 0
        totalCalories = 0
        segments = []
        currentSegmentStart = 0
        heartRateSamples = []
        watchEnergyBaseline = nil
        watchSilentHint = false
        lastValidHeartRate = nil
        lastHeartRateAt = nil
        finishedSessionID = nil
        onFinishedCallback = nil
    }

    private func activeSeconds(at now: Date) -> Int {
        guard let startedAt else { return elapsedSeconds }
        let paused = pausedAccumulated + (pauseBeganAt.map { max(0, now.timeIntervalSince($0)) } ?? 0)
        return max(0, Int((now.timeIntervalSince(startedAt) - paused).rounded(.down)))
    }

    func tick() {
        guard isSessionActive else { return }
        let now = Date()
        if watchHeartRateEnabled, let watchSync = boundWatchSync {
            if watchTelemetryFresh, (31...240).contains(watchSync.liveHeartRateBPM) {
                lastValidHeartRate = watchSync.liveHeartRateBPM
                lastHeartRateAt = watchSync.liveTelemetryUpdatedAt ?? now
                if !isPaused {
                    heartRateSamples.append(watchSync.liveHeartRateBPM)
                    if heartRateSamples.count > 6 * 3600 {
                        heartRateSamples.removeFirst(heartRateSamples.count - 6 * 3600)
                    }
                }
                watchSilentHint = false
            }
            if watchTelemetryFresh, watchEnergyBaseline == nil {
                watchEnergyBaseline = watchSync.liveActiveEnergyKcal
            }
            if !watchTelemetryFresh, !watchSilentHint,
               let startedAt, now.timeIntervalSince(startedAt) >= 12,
               watchSync.isPaired, watchSync.isWatchAppInstalled {
                watchSilentHint = true
            }
        }
        guard !isPaused else { return }
        let target = activeSeconds(at: now)
        let delta = target - elapsedSeconds
        guard delta > 0 else { return }
        let steps = min(delta, 6 * 3600)
        let elevation = BojiCardioPhysics.elevationMetersPerSecond(machine: machine, speedKMH: speedKMH, inclinePercent: inclinePercent)
        let distance = BojiCardioPhysics.distanceKMPerSecond(machine: machine, speedKMH: speedKMH)
        let formulaKcal = BojiCardioPhysics.kcalPerSecond(machine: machine, speedKMH: speedKMH, inclineOrLevel: inclinePercent, weightKG: userWeightKG)
        let kcalPerSec: Double = {
            if let hr = liveHeartRate,
               let hrKcal = BojiCardioPhysics.keytelNetKcalPerSecond(heartRateBPM: hr, weightKG: userWeightKG, age: userAge, isMale: userIsMale) {
                // 心率 70% + 器械物理公式 30% 融合，既响应心率真实强度又防止心率瞬时抖动。
                return hrKcal * 0.70 + formulaKcal * 0.30
            }
            return formulaKcal
        }()
        let previous = elapsedSeconds
        elapsedSeconds += steps
        totalElevationMeters += elevation * Double(steps)
        totalDistanceKM += distance * Double(steps)
        totalCalories += kcalPerSec * Double(steps)
        // v11 #7：已移除经典变速课程自动调速逻辑，速度与坡度完全由用户自由控制。
        if targetMinutes > 0, !targetReachedNotified, elapsedSeconds >= targetMinutes * 60 {
            targetReachedNotified = true
            BojiHaptics.success()
        }
        if elapsedSeconds / 5 != previous / 5 { pushCardioActivity() }
        if elapsedSeconds / 10 != previous / 10 { persistDraft() }
    }

    private func pushCardioActivity() {
        guard isSessionActive else { return }
        TrainingActivityService.shared.syncCardio(
            machine: machine.title,
            startedAt: startedAt ?? Date(),
            dateKey: ClubDates.key(date),
            elapsedSeconds: elapsedSeconds,
            distanceKM: machine.usesElevationPrimary ? nil : totalDistanceKM,
            calories: Int(displayCalories.rounded()),
            heartRateBPM: liveHeartRate,
            isPaused: isPaused
        )
    }

    private static func heartRateSeries(_ samples: [Int]) -> [Int]? {
        guard samples.count >= 30 else { return samples.isEmpty ? nil : [samples.reduce(0, +) / samples.count] }
        var out: [Int] = []
        var index = 0
        while index < samples.count, out.count < 720 {
            let chunk = samples[index..<min(samples.count, index + 30)]
            out.append(chunk.reduce(0, +) / chunk.count)
            index += 30
        }
        return out
    }
}

// MARK: - 长按连发加速步进按钮 + 精密调参半屏

private struct BojiRepeatStepButton<Label: View>: View {
    let action: () -> Void
    @ViewBuilder var label: () -> Label

    @State private var pressing = false
    @State private var repeatTask: Task<Void, Never>?
    @State private var didRepeat = false

    var body: some View {
        label()
            .contentShape(Rectangle())
            .scaleEffect(pressing ? 0.94 : 1.0)
            .animation(.easeOut(duration: 0.12), value: pressing)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard !pressing else { return }
                        pressing = true
                        didRepeat = false
                        repeatTask?.cancel()
                        repeatTask = Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(340))
                            var ticks = 0
                            while !Task.isCancelled && pressing {
                                didRepeat = true
                                BojiHaptics.tick()
                                action()
                                ticks += 1
                                let interval = ticks > 8 ? 70 : 120
                                try? await Task.sleep(for: .milliseconds(interval))
                            }
                        }
                    }
                    .onEnded { _ in
                        let hadRepeated = didRepeat
                        pressing = false
                        repeatTask?.cancel()
                        repeatTask = nil
                        if !hadRepeated {
                            BojiHaptics.tick()
                            action()
                        }
                    }
            )
            .onDisappear {
                pressing = false
                repeatTask?.cancel()
                repeatTask = nil
            }
    }
}

private struct BojiCardioQuickTuneSheet: View {
    let title: String
    let unit: String
    let range: ClosedRange<Double>
    let fineStep: Double
    let presets: [Double]
    let isInteger: Bool
    @Binding var value: Double
    var onCommit: (Double) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var draft: Double
    @State private var inputText: String
    @FocusState private var textFocused: Bool

    init(title: String, unit: String, range: ClosedRange<Double>, fineStep: Double, presets: [Double], isInteger: Bool, value: Binding<Double>, onCommit: @escaping (Double) -> Void) {
        self.title = title
        self.unit = unit
        self.range = range
        self.fineStep = fineStep
        self.presets = presets
        self.isInteger = isInteger
        self._value = value
        self.onCommit = onCommit
        self._draft = State(initialValue: value.wrappedValue)
        self._inputText = State(initialValue: isInteger ? "\(Int(value.wrappedValue.rounded()))" : String(format: "%.1f", value.wrappedValue))
    }

    private func formatted(_ v: Double) -> String {
        isInteger ? "\(Int(v.rounded()))" : String(format: "%.1f", v)
    }

    private func apply(_ next: Double) {
        let clamped = max(range.lowerBound, min(range.upperBound, (next * 10).rounded() / 10))
        draft = clamped
        inputText = formatted(clamped)
        value = clamped
        onCommit(clamped)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    TextField("", text: $inputText)
                        .keyboardType(isInteger ? .numberPad : .decimalPad)
                        .focused($textFocused)
                        .multilineTextAlignment(.center)
                        .font(.system(size: 48, weight: .bold, design: .rounded).monospacedDigit())
                        .frame(maxWidth: 160)
                        .bojiOnChange(of: inputText) { _, newText in
                            if let parsed = Double(newText.replacingOccurrences(of: ",", with: ".")) {
                                let clamped = max(range.lowerBound, min(range.upperBound, (parsed * 10).rounded() / 10))
                                draft = clamped
                                value = clamped
                                onCommit(clamped)
                            }
                        }
                    Text(unit)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(BojiColor.textSecondary)
                }
                .padding(.top, 8)

                VStack(spacing: 8) {
                    Slider(
                        value: Binding(
                            get: { draft },
                            set: { next in
                                let snapped = ((next / fineStep).rounded() * fineStep * 10).rounded() / 10
                                if abs(snapped - draft) >= 0.01 { BojiHaptics.tick() }
                                apply(snapped)
                            }
                        ),
                        in: range
                    )
                    .tint(BojiColor.inkPrimary)
                    HStack {
                        Text("\(formatted(range.lowerBound)) \(unit)")
                        Spacer()
                        Text("精细步进 \(isInteger ? "1" : String(format: "%.1f", fineStep))")
                        Spacer()
                        Text("\(formatted(range.upperBound)) \(unit)")
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(BojiColor.textTertiary)
                }

                if !presets.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("常用快捷档")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(BojiColor.textSecondary)
                        HStack(spacing: 8) {
                            ForEach(presets, id: \.self) { p in
                                let on = abs(draft - p) < 0.05
                                Button {
                                    textFocused = false
                                    BojiHaptics.selection()
                                    apply(p)
                                } label: {
                                    Text(formatted(p))
                                        .font(.system(size: 15, weight: .semibold, design: .rounded).monospacedDigit())
                                        .foregroundStyle(on ? BojiColor.invertedInk : BojiColor.textPrimary)
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 40)
                                        .background(on ? BojiColor.inkPrimary : BojiColor.subtleSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                                .buttonStyle(.bojiTap)
                            }
                        }
                    }
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .navigationTitle("调整\(title)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        textFocused = false
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.height(330)])
        .presentationDragIndicator(.visible)
    }
}

// MARK: - 室内有氧准备页（点击开始后将仪表盘交由顶层 BojiFlowPresenter 托管）

struct BojiCardioSessionSheet: View {
    let initialMachine: BojiCardioMachineKind
    let date: Date
    var targetExerciseID: UUID? = nil
    var onFinished: ((UUID) -> Void)? = nil

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var watchSync: BojiWatchSyncService
    @EnvironmentObject private var health: HealthDataService
    @Environment(\.dismiss) private var dismiss

    @State private var machine: BojiCardioMachineKind
    @State private var targetMinutes: Int = 0
    @State private var speedKMH: Double
    @State private var inclinePercent: Double
    @State private var keepScreenAwake = true
    @State private var watchHeartRateEnabled = false
    @State private var showInfoAlert = false
    @State private var tuningTarget: TuneField?
    @AppStorage("workout.live.alwaysDark") private var liveAlwaysDark = false

    private enum TuneField: String, Identifiable {
        case speed, incline
        var id: String { rawValue }
    }

    init(initialMachine: BojiCardioMachineKind, date: Date, targetExerciseID: UUID? = nil, onFinished: ((UUID) -> Void)? = nil) {
        self.initialMachine = initialMachine
        self.date = date
        self.targetExerciseID = targetExerciseID
        self.onFinished = onFinished
        _machine = State(initialValue: initialMachine)
        _speedKMH = State(initialValue: initialMachine.defaultSpeedKMH)
        _inclinePercent = State(initialValue: initialMachine.defaultInclinePercent)
    }

    private var userWeightKG: Double {
        let w = store.effectiveWeightKilograms(for: date) ?? store.state.profile.weight
        return w > 25 ? w : 68.0
    }

    /// v11 #8：仅在设备支持、已配对、已安装 Watch 端薄肌且未拒绝心率权限时允许开启实时心率。
    private var canUseWatchHR: Bool {
        watchSync.isSupported && watchSync.isPaired && watchSync.isWatchAppInstalled && watchSync.watchHeartRateAuthorized != false
    }

    private var watchStatusBanner: (text: String, ok: Bool) {
        if !watchSync.isSupported { return ("此设备不支持 Apple Watch 联动，将使用器械物理公式估算", false) }
        if !watchSync.activationCompleted { return ("正在检测 Apple Watch 连接状态…", true) }
        if !watchSync.isPaired { return ("未配对 Apple Watch，将使用器械物理公式估算", false) }
        if !watchSync.isWatchAppInstalled { return ("未安装 Watch 端薄肌俱乐部，请先在「Watch」App 安装", false) }
        if watchSync.watchHeartRateAuthorized == false { return ("手表健康心率权限未开启，请在手表「设置→健康」允许", false) }
        if !watchHeartRateEnabled { return ("已手动关闭手表心率，将使用器械物理公式估算", false) }
        return ("Apple Watch 已就绪，开练时自动拉起表端实时心率", true)
    }

    var body: some View {
        ZStack {
            BojiColor.pageBackground.ignoresSafeArea()
            preparationStage
        }
        .onAppear {
            watchHeartRateEnabled = canUseWatchHR
        }
        .bojiOnChange(of: canUseWatchHR) { _, available in
            watchHeartRateEnabled = available
        }
        .alert("热量与爬升估算说明", isPresented: $showInfoAlert) {
            Button("知道了", role: .cancel) { }
        } message: {
            Text("采用修正 ACSM 净活动代谢公式（已扣除基础代谢，与 Apple Watch 活动能量同口径），结合你的体重（\(Int(userWeightKG.rounded())) kg）、速度与坡度/档位按秒积分；连上 Apple Watch 后自动融合心率与实测活动能量。")
        }
        .sheet(item: $tuningTarget) { field in
            switch field {
            case .speed:
                BojiCardioQuickTuneSheet(
                    title: "速度",
                    unit: "km/h",
                    range: machine.minSpeedKMH...machine.maxSpeedKMH,
                    fineStep: machine.speedFineStep,
                    presets: machine.speedPresets,
                    isInteger: machine == .cycling,
                    value: $speedKMH,
                    onCommit: { _ in }
                )
            case .incline:
                BojiCardioQuickTuneSheet(
                    title: machine.secondaryControlLabel.replacingOccurrences(of: " %", with: ""),
                    unit: machine.secondaryUnit,
                    range: machine.minInclineOrLevel...machine.maxInclineOrLevel,
                    fineStep: machine.inclineFineStep,
                    presets: machine.inclinePresets,
                    isInteger: machine.secondaryUnit != "%",
                    value: $inclinePercent,
                    onCommit: { _ in }
                )
            }
        }
    }

    private var preparationStage: some View {
        VStack(spacing: 0) {
            HStack {
                Button {
                    BojiHaptics.tick()
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.primary)
                        .frame(width: 42, height: 42)
                        .background(Color.primary.opacity(0.10), in: Circle())
                }
                .buttonStyle(.bojiTap)

                Spacer()

                Menu {
                    ForEach(BojiCardioMachineKind.allCases) { item in
                        Button {
                            BojiHaptics.selection()
                            machine = item
                            speedKMH = item.defaultSpeedKMH
                            inclinePercent = item.defaultInclinePercent
                        } label: {
                            Label(item.title, systemImage: item.symbol)
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(machine.title)
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(.primary)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.primary.opacity(0.65))
                    }
                }

                Spacer()

                Button {
                    BojiHaptics.tick()
                    showInfoAlert = true
                } label: {
                    Image(systemName: "info")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.primary)
                        .frame(width: 42, height: 42)
                        .background(Color.primary.opacity(0.10), in: Circle())
                }
                .buttonStyle(.bojiTap)
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .padding(.bottom, 12)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    // 1. 目标时长（快捷胶囊 + 步进）
                    VStack(alignment: .leading, spacing: 8) {
                        Text("目标时长")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary.opacity(0.55))
                            .padding(.horizontal, 6)

                        VStack(spacing: 12) {
                            HStack(spacing: 12) {
                                Image(systemName: "target")
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundStyle(.primary)
                                    .frame(width: 24)
                                Text(targetMinutes == 0 ? "自由时长" : "\(targetMinutes) 分钟")
                                    .font(.system(size: 17, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(.primary)
                                Spacer()
                                BojiRepeatStepButton {
                                    targetMinutes = max(0, targetMinutes - 5)
                                } label: { roundStepIcon("minus") }
                                BojiRepeatStepButton {
                                    targetMinutes = min(180, targetMinutes == 0 ? 20 : targetMinutes + 5)
                                } label: { roundStepIcon("plus") }
                            }
                            HStack(spacing: 6) {
                                ForEach([0, 15, 20, 30, 45, 60], id: \.self) { m in
                                    let on = targetMinutes == m
                                    Button {
                                        BojiHaptics.selection()
                                        targetMinutes = m
                                    } label: {
                                        Text(m == 0 ? "不设" : "\(m)分")
                                            .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                                            .foregroundStyle(on ? BojiColor.invertedInk : BojiColor.textSecondary)
                                            .frame(maxWidth: .infinity)
                                            .frame(height: 30)
                                            .background(on ? BojiColor.inkPrimary : BojiColor.subtleSurface, in: Capsule())
                                    }
                                    .buttonStyle(.bojiTap)
                                }
                            }
                        }
                        .padding(16)
                        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    }

                    // 2. 机器参数（支持滑块 + 快捷档位 + 点击直输 + 长按加速）
                    if machine.supportsSpeed || machine.supportsIncline || machine == .jumpRope || machine == .swimming {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("机器参数")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary.opacity(0.55))
                                .padding(.horizontal, 6)

                            VStack(spacing: 0) {
                                if machine.supportsSpeed {
                                    prepParameterBlock(
                                        icon: "gauge.with.needle",
                                        title: "速度",
                                        valueText: machine == .cycling ? "\(Int(speedKMH.rounded())) km/h" : String(format: "%.1f km/h", speedKMH),
                                        value: $speedKMH,
                                        range: machine.minSpeedKMH...machine.maxSpeedKMH,
                                        fineStep: machine.speedFineStep,
                                        buttonStep: machine.speedStep,
                                        presets: machine.speedPresets,
                                        isInteger: machine == .cycling,
                                        onTapValue: { tuningTarget = .speed }
                                    )
                                    Divider().overlay(Color.primary.opacity(0.08)).padding(.leading, 16)
                                }

                                if machine.supportsIncline {
                                    let isPct = machine.secondaryUnit == "%"
                                    prepParameterBlock(
                                        icon: "arrow.up.right",
                                        title: machine.secondaryControlLabel.replacingOccurrences(of: " %", with: ""),
                                        valueText: isPct ? String(format: "%.1f %%", inclinePercent) : "\(Int(inclinePercent.rounded())) \(machine.secondaryUnit)",
                                        value: $inclinePercent,
                                        range: machine.minInclineOrLevel...machine.maxInclineOrLevel,
                                        fineStep: machine.inclineFineStep,
                                        buttonStep: machine.inclineStep,
                                        presets: machine.inclinePresets,
                                        isInteger: !isPct,
                                        onTapValue: { tuningTarget = .incline }
                                    )
                                    if machine == .inclineWalker || machine == .treadmill {
                                        Divider().overlay(Color.primary.opacity(0.08)).padding(.leading, 16)
                                    }
                                }

                                if machine == .jumpRope || machine == .swimming {
                                    HStack(spacing: 10) {
                                        Image(systemName: machine == .swimming ? "figure.pool.swim" : "flame")
                                            .font(.system(size: 17, weight: .semibold))
                                            .foregroundStyle(.primary)
                                            .frame(width: 24)
                                        Text(machine == .swimming ? "游泳强度" : "跳绳强度")
                                            .font(.body.weight(.semibold))
                                        Spacer()
                                        ForEach([(1.0, "轻度"), (2.0, "标准"), (3.0, "高强度")], id: \.0) { item in
                                            let on = Int(inclinePercent.rounded()) == Int(item.0)
                                            Button {
                                                BojiHaptics.selection()
                                                inclinePercent = item.0
                                            } label: {
                                                Text(item.1)
                                                    .font(.caption.weight(.semibold))
                                                    .foregroundStyle(on ? Color.white : BojiColor.textPrimary)
                                                    .padding(.horizontal, 12)
                                                    .frame(height: 32)
                                                    .background(on ? BojiColor.actionBlue : BojiColor.subtleSurface, in: Capsule())
                                            }
                                            .buttonStyle(.bojiTap)
                                        }
                                    }
                                    .padding(16)
                                }
                            }
                            .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))

                            Text("点击数值可精确输入，拖动滑块或点快捷档快速到位，运动中可随时调。")
                                .font(.caption)
                                .foregroundStyle(.primary.opacity(0.45))
                                .padding(.horizontal, 6)
                        }
                    }

                    // 3. 设备与 Apple Watch 心率联动状态
                    VStack(alignment: .leading, spacing: 8) {
                        Text("设备与心率")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary.opacity(0.55))
                            .padding(.horizontal, 6)

                        VStack(spacing: 0) {
                            ClubListToggleRow(symbol: "sun.max", title: "屏幕常亮", isOn: $keepScreenAwake)
                            Divider().overlay(Color.primary.opacity(0.08)).padding(.leading, 56)
                            ClubListToggleRow(symbol: "moon", title: "运动中深色界面", isOn: $liveAlwaysDark)
                            Divider().overlay(Color.primary.opacity(0.08)).padding(.leading, 56)
                            ClubListToggleRow(
                                symbol: "applewatch",
                                title: "Apple Watch 实时心率",
                                isOn: Binding(
                                    get: { canUseWatchHR && watchHeartRateEnabled },
                                    set: { newVal in
                                        guard canUseWatchHR else { watchHeartRateEnabled = false; return }
                                        watchHeartRateEnabled = newVal
                                    }
                                )
                            )
                            .disabled(!canUseWatchHR)
                            .opacity(canUseWatchHR ? 1 : 0.45)
                        }
                        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))

                        let status = watchStatusBanner
                        HStack(spacing: 6) {
                            Circle()
                                .fill(status.ok ? BojiColor.emerald : BojiSemantic.warning)
                                .frame(width: 6, height: 6)
                            Text(status.text)
                                .font(.caption)
                                .foregroundStyle(.primary.opacity(0.55))
                        }
                        .padding(.horizontal, 6)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 24)
            }

            BojiSlideActionTrack(title: "滑动开始", symbol: "play.fill", accent: BojiColor.emerald, tone: .adaptive) {
                launchEngineAndDismiss()
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 18)
        }
    }

    private func prepParameterBlock(
        icon: String,
        title: String,
        valueText: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        fineStep: Double,
        buttonStep: Double,
        presets: [Double],
        isInteger: Bool,
        onTapValue: @escaping () -> Void
    ) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 24)
                Text(title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer()
                BojiRepeatStepButton {
                    let next = max(range.lowerBound, ((value.wrappedValue - buttonStep) * 10).rounded() / 10)
                    value.wrappedValue = next
                } label: { roundStepIcon("minus") }

                Button {
                    BojiHaptics.tick()
                    onTapValue()
                } label: {
                    Text(valueText)
                        .font(.system(size: 17, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 10)
                        .frame(minWidth: 88, minHeight: 32)
                        .background(BojiColor.subtleSurface, in: Capsule())
                }
                .buttonStyle(.bojiTap)

                BojiRepeatStepButton {
                    let next = min(range.upperBound, ((value.wrappedValue + buttonStep) * 10).rounded() / 10)
                    value.wrappedValue = next
                } label: { roundStepIcon("plus") }
            }

            Slider(
                value: Binding(
                    get: { value.wrappedValue },
                    set: { next in
                        let snapped = ((next / fineStep).rounded() * fineStep * 10).rounded() / 10
                        value.wrappedValue = max(range.lowerBound, min(range.upperBound, snapped))
                    }
                ),
                in: range
            )
            .tint(BojiColor.inkPrimary)

            if !presets.isEmpty {
                HStack(spacing: 6) {
                    ForEach(presets, id: \.self) { p in
                        let on = abs(value.wrappedValue - p) < 0.05
                        Button {
                            BojiHaptics.selection()
                            value.wrappedValue = p
                        } label: {
                            Text(isInteger ? "\(Int(p.rounded()))" : String(format: p.truncatingRemainder(dividingBy: 1) == 0 ? "%.0f" : "%.1f", p))
                                .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                                .foregroundStyle(on ? BojiColor.invertedInk : BojiColor.textSecondary)
                                .frame(maxWidth: .infinity)
                                .frame(height: 28)
                                .background(on ? BojiColor.inkPrimary : BojiColor.subtleSurface, in: Capsule())
                        }
                        .buttonStyle(.bojiTap)
                    }
                }
            }
        }
        .padding(16)
    }

    private func roundStepIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(BojiColor.textPrimary)
            .frame(width: 32, height: 32)
            .background(BojiColor.textPrimary.opacity(0.12), in: Circle())
    }

    private func launchEngineAndDismiss() {
        let m = machine
        let d = date
        let exID = targetExerciseID
        let mins = targetMinutes
        let spd = speedKMH
        let inc = inclinePercent
        let course = BojiCardioCoursePreset.presets[0]
        let awake = keepScreenAwake
        let watchHR = canUseWatchHR && watchHeartRateEnabled
        let cb = onFinished
        // 必须在 dismiss() 之前捕获 EnvironmentObject 引用，避免退场后访问环境崩溃。
        let capturedStore = store
        let capturedWatchSync = watchSync
        let capturedHealth = health
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            BojiCardioEngine.shared.startSession(
                machine: m,
                date: d,
                targetExerciseID: exID,
                targetMinutes: mins,
                speedKMH: spd,
                inclinePercent: inc,
                course: course,
                keepScreenAwake: awake,
                watchHeartRateEnabled: watchHR,
                store: capturedStore,
                watchSync: capturedWatchSync,
                health: capturedHealth,
                onFinished: cb
            )
        }
    }
}

// MARK: - 顶层托管的室内有氧进行中仪表盘（BojiFlowPresenter）

struct BojiCardioCockpitRootView: View {
    @ObservedObject private var engine = BojiCardioEngine.shared
    @Environment(\.colorScheme) private var systemColorScheme
    @AppStorage("workout.live.alwaysDark") private var liveAlwaysDark = false
    @State private var confirmCancel = false
    @State private var fineMode = false
    @State private var tuningTarget: LiveTuneField?

    private enum LiveTuneField: String, Identifiable {
        case speed, incline
        var id: String { rawValue }
    }

    private var effectiveScheme: ColorScheme { liveAlwaysDark ? .dark : systemColorScheme }
    private var goldNumber: Color { effectiveScheme == .dark ? Color(red: 0.98, green: 0.78, blue: 0.18) : Color(red: 0.80, green: 0.50, blue: 0.02) }

    var body: some View {
        ZStack {
            if liveAlwaysDark {
                LinearGradient(
                    colors: [Color(red: 0.05, green: 0.06, blue: 0.07), Color.black, Color(red: 0.03, green: 0.03, blue: 0.04)],
                    startPoint: .top, endPoint: .bottom
                )
                .ignoresSafeArea()
                dashboardBody
                    .environment(\.colorScheme, .dark)
            } else {
                BojiColor.pageBackground.ignoresSafeArea()
                dashboardBody
            }
        }
        .statusBarHidden(true)
        .confirmationDialog("放弃本次有氧训练？", isPresented: $confirmCancel, titleVisibility: .visible) {
            Button("放弃并退出", role: .destructive) {
                engine.abandonSession()
            }
            Button("继续训练", role: .cancel) { }
        }
        .sheet(item: $tuningTarget) { field in
            switch field {
            case .speed:
                BojiCardioQuickTuneSheet(
                    title: "速度",
                    unit: "km/h",
                    range: engine.machine.minSpeedKMH...engine.machine.maxSpeedKMH,
                    fineStep: engine.machine.speedFineStep,
                    presets: engine.machine.speedPresets,
                    isInteger: engine.machine == .cycling,
                    value: Binding(get: { engine.speedKMH }, set: { engine.adjustParameters(newSpeed: $0, newIncline: engine.inclinePercent) }),
                    onCommit: { engine.adjustParameters(newSpeed: $0, newIncline: engine.inclinePercent) }
                )
            case .incline:
                BojiCardioQuickTuneSheet(
                    title: engine.machine.secondaryControlLabel.replacingOccurrences(of: " %", with: ""),
                    unit: engine.machine.secondaryUnit,
                    range: engine.machine.minInclineOrLevel...engine.machine.maxInclineOrLevel,
                    fineStep: engine.machine.inclineFineStep,
                    presets: engine.machine.inclinePresets,
                    isInteger: engine.machine.secondaryUnit != "%",
                    value: Binding(get: { engine.inclinePercent }, set: { engine.adjustParameters(newSpeed: engine.speedKMH, newIncline: $0) }),
                    onCommit: { engine.adjustParameters(newSpeed: engine.speedKMH, newIncline: $0) }
                )
            }
        }
        .fullScreenCover(item: Binding(
            get: { engine.finishedSessionID.map { IdentifiableUUID(id: $0) } },
            set: { if $0 == nil, let id = engine.finishedSessionID { engine.closeAfterFinish(id) } }
        )) { wrapped in
            NavigationStack {
                ClubWorkoutSummaryView(
                    date: engine.date,
                    sessionID: wrapped.id,
                    isFreshFinish: true,
                    onCloseWorkout: { engine.closeAfterFinish(wrapped.id) }
                )
            }
        }
    }

    private var dashboardBody: some View {
        VStack(spacing: 0) {
            // 顶部栏：收起按钮 + 器械名 + 计时 + 菜单 + 暂停
            HStack(spacing: 10) {
                Button {
                    BojiHaptics.tick()
                    engine.minimizeCockpit()
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .frame(width: 34, height: 34)
                        .background(BojiColor.textPrimary.opacity(0.12), in: Circle())
                }
                .buttonStyle(.bojiTap)
                .accessibilityLabel("收起到后台继续计时")

                Text(engine.machine.title)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .lineLimit(1)

                Spacer()

                Text(BojiCardioMath.clockLabel(seconds: engine.elapsedSeconds))
                    .font(.system(size: 22, weight: .heavy, design: .rounded).monospacedDigit())
                    .foregroundStyle(goldNumber)

                Spacer()

                Menu {
                    Toggle("屏幕常亮", isOn: $engine.keepScreenAwake)
                    Toggle("精细调节模式（0.1 / 0.5）", isOn: $fineMode)
                    Button("放弃本次训练", role: .destructive) {
                        confirmCancel = true
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .frame(width: 34, height: 34)
                        .background(BojiColor.textPrimary.opacity(0.12), in: Circle())
                }

                Button {
                    BojiHaptics.selection()
                    engine.togglePause()
                } label: {
                    Text(engine.isPaused ? "继续" : "暂停")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 15)
                        .frame(height: 34)
                        .background(engine.isPaused ? BojiColor.emerald : Color(red: 0.08, green: 0.52, blue: 1.0), in: Capsule())
                }
                .buttonStyle(.bojiTap)
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)

            if engine.targetMinutes > 0 {
                let targetSecs = engine.targetMinutes * 60
                let ratio = min(1.0, Double(engine.elapsedSeconds) / Double(max(1, targetSecs)))
                ProgressView(value: ratio)
                    .tint(goldNumber)
                    .padding(.horizontal, 18)
                    .padding(.top, 12)
            }

            Spacer(minLength: 16)

            // 核心超大指标区
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .lastTextBaseline, spacing: 8) {
                        if engine.machine.usesElevationPrimary {
                            Text("\(Int(engine.totalElevationMeters.rounded()))")
                                .font(.system(size: 82, weight: .black, design: .rounded).monospacedDigit())
                                .foregroundStyle(goldNumber)
                            Text("米")
                                .font(.system(size: 28, weight: .bold))
                                .foregroundStyle(BojiColor.textPrimary)
                        } else if engine.machine == .jumpRope {
                            Text("\(Int(engine.displayCalories.rounded()))")
                                .font(.system(size: 82, weight: .black, design: .rounded).monospacedDigit())
                                .foregroundStyle(goldNumber)
                            Text("千卡")
                                .font(.system(size: 28, weight: .bold))
                                .foregroundStyle(BojiColor.textPrimary)
                        } else {
                            Text(String(format: "%.2f", engine.totalDistanceKM))
                                .font(.system(size: 74, weight: .black, design: .rounded).monospacedDigit())
                                .foregroundStyle(goldNumber)
                            Text("km")
                                .font(.system(size: 28, weight: .bold))
                                .foregroundStyle(BojiColor.textPrimary)
                        }
                    }
                    Text(engine.machine.usesElevationPrimary ? "累计爬升" : (engine.machine == .jumpRope ? "累计净消耗" : "累计距离"))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(BojiColor.textPrimary.opacity(0.6))
                }

                HStack(alignment: .top, spacing: 12) {
                    if engine.machine.usesElevationPrimary {
                        liveMetricColumn(value: "\(engine.currentClimbRateMH)", unit: "m/h", label: "爬升")
                    } else if engine.machine != .jumpRope {
                        liveMetricColumn(
                            value: BojiCardioMath.paceLabel(durationSeconds: engine.elapsedSeconds, distanceKM: engine.totalDistanceKM),
                            unit: "",
                            label: "配速"
                        )
                    } else {
                        liveMetricColumn(value: "\(engine.elapsedSeconds / 60)", unit: "分", label: "时长")
                    }

                    liveMetricColumn(value: "\(Int(engine.displayCalories.rounded()))", unit: "", label: engine.caloriesLabel)
                    liveMetricColumn(value: engine.liveHeartRate.map { "\($0)" } ?? "--", unit: engine.liveHeartRate != nil ? "bpm" : "", label: "心率")
                }

                if let statusText = engine.heartRateStatusText {
                    Label(statusText, systemImage: engine.liveHeartRate != nil ? "applewatch.radiowaves.left.and.right" : "applewatch.slash")
                        .font(.caption)
                        .foregroundStyle(BojiColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24)

            Spacer(minLength: 18)

            // 运动中单手快捷调节区（点击数字弹滑块/直输 + 快捷预设条 + 长按加速步进）
            if engine.machine.supportsSpeed || engine.machine.supportsIncline {
                VStack(spacing: 10) {
                    HStack {
                        Text("点数字精确输入  长按加减快速连续调整")
                            .font(.caption2)
                            .foregroundStyle(BojiColor.textPrimary.opacity(0.45))
                        Spacer()
                        Button {
                            BojiHaptics.selection()
                            fineMode.toggle()
                        } label: {
                            Text(fineMode ? "精细 ±0.1" : "常规步进")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(fineMode ? BojiColor.invertedInk : BojiColor.textPrimary.opacity(0.8))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(fineMode ? BojiColor.inkPrimary : BojiColor.textPrimary.opacity(0.10), in: Capsule())
                        }
                        .buttonStyle(.bojiTap)
                    }
                    .padding(.horizontal, 22)

                    HStack(spacing: 14) {
                        if engine.machine.supportsIncline {
                            liveControlColumn(
                                icon: "arrow.up.right",
                                label: engine.machine.secondaryControlLabel,
                                valueText: engine.machine.secondaryUnit == "%"
                                    ? (engine.inclinePercent.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(engine.inclinePercent))" : String(format: "%.1f", engine.inclinePercent))
                                    : "\(Int(engine.inclinePercent.rounded()))",
                                presets: Array(engine.machine.inclinePresets.prefix(4)),
                                isInteger: engine.machine.secondaryUnit != "%",
                                current: engine.inclinePercent,
                                onTapValue: { tuningTarget = .incline },
                                onSelectPreset: { engine.adjustParameters(newSpeed: engine.speedKMH, newIncline: $0) },
                                onMinus: {
                                    let step = fineMode ? engine.machine.inclineFineStep : engine.machine.inclineStep
                                    engine.adjustParameters(newSpeed: engine.speedKMH, newIncline: engine.inclinePercent - step)
                                },
                                onPlus: {
                                    let step = fineMode ? engine.machine.inclineFineStep : engine.machine.inclineStep
                                    engine.adjustParameters(newSpeed: engine.speedKMH, newIncline: engine.inclinePercent + step)
                                }
                            )
                        }

                        if engine.machine.supportsSpeed {
                            liveControlColumn(
                                icon: "gauge.with.needle",
                                label: "速度 km/h",
                                valueText: engine.machine == .cycling ? "\(Int(engine.speedKMH.rounded()))" : String(format: "%.1f", engine.speedKMH),
                                presets: Array(engine.machine.speedPresets.prefix(4)),
                                isInteger: engine.machine == .cycling,
                                current: engine.speedKMH,
                                onTapValue: { tuningTarget = .speed },
                                onSelectPreset: { engine.adjustParameters(newSpeed: $0, newIncline: engine.inclinePercent) },
                                onMinus: {
                                    let step = fineMode ? engine.machine.speedFineStep : engine.machine.speedStep
                                    engine.adjustParameters(newSpeed: engine.speedKMH - step, newIncline: engine.inclinePercent)
                                },
                                onPlus: {
                                    let step = fineMode ? engine.machine.speedFineStep : engine.machine.speedStep
                                    engine.adjustParameters(newSpeed: engine.speedKMH + step, newIncline: engine.inclinePercent)
                                }
                            )
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .padding(.bottom, 22)
            }

            BojiSlideActionTrack(title: "滑动结束", symbol: "stop.fill", accent: BojiColor.actionBlue, tone: .solid) {
                engine.finishSession()
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 20)
        }
    }

    private func liveControlColumn(
        icon: String,
        label: String,
        valueText: String,
        presets: [Double],
        isInteger: Bool,
        current: Double,
        onTapValue: @escaping () -> Void,
        onSelectPreset: @escaping (Double) -> Void,
        onMinus: @escaping () -> Void,
        onPlus: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(label, systemImage: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(BojiColor.textPrimary.opacity(0.6))

            Button {
                BojiHaptics.tick()
                onTapValue()
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(valueText)
                        .font(.system(size: 42, weight: .black, design: .rounded).monospacedDigit())
                        .foregroundStyle(BojiColor.textPrimary)
                    Image(systemName: "slider.horizontal.3")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(BojiColor.textPrimary.opacity(0.35))
                }
            }
            .buttonStyle(.plain)

            if !presets.isEmpty {
                HStack(spacing: 4) {
                    ForEach(presets, id: \.self) { p in
                        let on = abs(current - p) < 0.05
                        Button {
                            BojiHaptics.selection()
                            onSelectPreset(p)
                        } label: {
                            Text(isInteger ? "\(Int(p.rounded()))" : String(format: p.truncatingRemainder(dividingBy: 1) == 0 ? "%.0f" : "%.1f", p))
                                .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                                .foregroundStyle(on ? BojiColor.invertedInk : BojiColor.textPrimary.opacity(0.75))
                                .frame(maxWidth: .infinity)
                                .frame(height: 24)
                                .background(on ? BojiColor.inkPrimary : BojiColor.textPrimary.opacity(0.08), in: Capsule())
                        }
                        .buttonStyle(.bojiTap)
                    }
                }
            }

            pillAdjustControl(onMinus: onMinus, onPlus: onPlus)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func liveMetricColumn(value: String, unit: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .lastTextBaseline, spacing: 3) {
                Text(value)
                    .font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(BojiColor.textPrimary)
                if !unit.isEmpty {
                    Text(unit)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(BojiColor.textPrimary.opacity(0.75))
                }
            }
            Text(label)
                .font(.caption)
                .foregroundStyle(BojiColor.textPrimary.opacity(0.5))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func pillAdjustControl(onMinus: @escaping () -> Void, onPlus: @escaping () -> Void) -> some View {
        HStack(spacing: 0) {
            BojiRepeatStepButton(action: onMinus) {
                Image(systemName: "minus")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .frame(maxWidth: .infinity, minHeight: 52)
            }

            Rectangle()
                .fill(BojiColor.textPrimary.opacity(0.14))
                .frame(width: 1, height: 24)

            BojiRepeatStepButton(action: onPlus) {
                Image(systemName: "plus")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .frame(maxWidth: .infinity, minHeight: 52)
            }
        }
        .background(BojiColor.textPrimary.opacity(0.10), in: Capsule())
        .overlay(Capsule().stroke(BojiColor.textPrimary.opacity(0.16), lineWidth: 0.9))
    }
}

private struct IdentifiableUUID: Identifiable {
    let id: UUID
}

// MARK: - BUILD170：跑步最小化横幅


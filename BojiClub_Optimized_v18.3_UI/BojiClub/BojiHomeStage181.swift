import SwiftUI
import UIKit
import MusicKit
import AVFoundation

// MARK: - BUILD181 #1：首页舞台
//
// 首页上半屏左右滑动切换舞台：
//   · 黑胶唱机：唱片纹路 = 今天的组，完成一组亮一圈；唱针停在「现在这一组」那一圈；
//     连上 Apple Music 后点唱片播放 / 暂停、搓碟切歌、拖唱臂上下唱片；双击翻到 B 面看今天吃了什么。
//   · 身体电台：Braun / Teenage Engineering 风格模拟调频收音机；拧动金属旋钮搜台，
//     5 个真实频段覆盖睡眠恢复、体重均线（支持旋钮/步进直接落盘）、热量账本、力量频段与 Club AI 语音播报。
//   · 恢复地图：每块肌肉按最近一次练它的时间上色，告诉你今天练哪里最合适。
//   · 冰箱门：今天每一餐的抠图贴纸贴在冰箱门上，训练是一张拍立得，体重是一排字母磁贴。
//   · 我的画面：用户自己的照片 + 景深 + 视差。
//
// 性能：唱片旋转交给 Core Animation（系统图层动画），不经过 SwiftUI 每帧重算；
// 离开首页、首页弹出面板、开了「减弱动态效果」时唱片停转。

enum BojiStageMode: String, CaseIterable, Identifiable {
    /// v18.14：5 个舞台。默认常驻「黑胶唱机 - 恢复地图 - 冰箱门 - 我的画面（自定义照片）」，纪录柜收纳在舞台画廊内可随时钉住切换。
    /// 保存的是 rawValue，换顺序不影响已保存的舞台；首页左右滑的顺序看 BojiStagePins（常驻）。
    case vinyl, recovery, fridge, canvas, locker

    var id: String { rawValue }

    var title: String {
        switch self {
        case .vinyl: return "黑胶唱机"
        case .locker: return "纪录柜"
        case .recovery: return "恢复地图"
        case .fridge: return "冰箱门"
        case .canvas: return "我的画面"
        }
    }

    /// BUILD183 #15：每个舞台一句说明，8 个字以内，格式一致。
    var subtitle: String {
        switch self {
        case .vinyl: return "放歌也看组数"
        case .locker: return "最好成绩锁在里面"
        case .recovery: return "练哪儿看颜色"
        case .fridge: return "每一餐贴上门"
        case .canvas: return "你的照片做背景"
        }
    }

    var symbol: String {
        switch self {
        case .vinyl: return "opticaldisc"
        case .locker: return "trophy"
        case .recovery: return "figure.arms.open"
        case .fridge: return "refrigerator"
        case .canvas: return "photo.on.rectangle.angled"
        }
    }

    func shifted(by step: Int) -> BojiStageMode {
        let all = BojiStagePins.current
        let index = all.firstIndex(of: self) ?? 0
        return all[(index + step + all.count) % all.count]
    }
}

enum BojiStageStorage {
    static let key = "home.stage.mode.v1"

    /// 没选过或已下线的舞台统一回落到黑胶唱机。
    static func resolve(_ raw: String, theme: BojiThemeKind = .minimalLab) -> BojiStageMode {
        legacy(raw) ?? .vinyl
    }

    /// 已下线舞台的去处：翻页信息牌 / 本周杠铃 → 纪录柜（都是训练成绩）、体重秤 / 摇摇杯 → 冰箱门（饮食与体重），
    /// 身体电量 / 年轮 → 恢复地图、身体电台 → 黑胶。认不出的返回 nil。
    static func legacy(_ raw: String) -> BojiStageMode? {
        switch raw {
        case "board", "barbell": return .locker
        case "scale", "shaker": return .fridge
        case "battery", "rings": return .recovery
        case "radio", "classic": return .vinyl
        default: return BojiStageMode(rawValue: raw)
        }
    }
}

// MARK: - 舞台用到的数据快照（首页算好传进来，舞台自己不订阅 store）

struct BojiStageMeal: Identifiable, Equatable {
    let id: UUID
    let category: String
    let calories: Double
    let photo: URL?
}

struct BojiHomeStageSnapshot: Equatable {
    var setsDone = 0
    var setsTotal = 0
    var exerciseCount = 0
    var focus = ""
    var inWorkout = false
    var finished = false
    var meals: [BojiStageMeal] = []
    var calories: Double = 0
    var calorieTarget: Double = 0
    var weightKG: Double?
    /// 最近 7 天内练过的肌群 → 距离上次练过去了多少小时。没出现的 = 7 天内没练。
    var recoveryHours: [B180HeatMuscle: Double] = [:]
    /// 最近 7 天内练过（含协同肌群与有氧下肢负荷）的肌群 → 当前恢复度百分比 (0.0...1.0)。
    var muscleRecoveryPercent: [B180HeatMuscle: Double] = [:]
    /// 身体页 HRV / 静息心率 / 睡眠综合恢复分（1–99），用于修正全局结论。
    var bodyRecoveryScore: Int? = nil
    // 身体电台（Boji FM）扩展数据
    var protein: Double = 0
    var proteinTarget: Double = 0
    var sleepHours: Double? = nil
    var hrvMS: Double? = nil
    var restingHR: Int? = nil
    var steps: Int? = nil
    var recentWeights: [Double] = []
    var weightDeltaLabel: String = ""
    var weekTrainedDays: Int = 0
    var weekTargetDays: Int = 4
    var weekFlags: [Bool] = [false, false, false, false, false, false, false]
    var todayWeekdayIndex: Int = 0
    var weekVolumeKG: Double = 0
    var aiHeadline: String = ""
    var aiSummary: String = ""
    var aiBroadcastScript: String = ""
    /// v18.11 纪录柜：所有练过的力量动作的纪录档案（按近 90 天组数排）。
    var lockers: [BojiLockerRecord] = []

    var trainingDay: Bool { setsTotal > 0 || exerciseCount > 0 }
    var progress: Double { setsTotal > 0 ? min(1, Double(setsDone) / Double(setsTotal)) : 0 }
}

// MARK: - 舞台容器

/// 唱机 / 身体电台 / 恢复地图 / 冰箱门舞台的内容。
/// BUILD182 #2：切换舞台交给首页的分页 ScrollView（跟手、回弹、按速度翻页），这里不再自己挂横滑手势。
struct BojiHomeStageContent: View {
    let mode: BojiStageMode
    let snapshot: BojiHomeStageSnapshot
    let palette: BojiThemePalette
    let size: CGSize
    let active: Bool
    let onOpenTraining: () -> Void
    let onOpenRecords: () -> Void
    let onOpenBody: () -> Void
    var onOpenBodyRecords: () -> Void = {}
    var onOpenTrainingRecords: () -> Void = {}
    var onOpenTodayReport: () -> Void = {}
    var onSaveWeight: (Double) -> Void = { _ in }
    let onPlanPacks: () -> Void
    let onQuickMeal: () -> Void

    var body: some View {
        ZStack {
            switch mode {
            case .vinyl:
                BojiVinylStage(snapshot: snapshot, palette: palette, size: size, active: active, onOpenTraining: onOpenTraining)
            case .locker:
                BojiLockerStage(snapshot: snapshot, palette: palette, size: size, active: active,
                                onOpenTraining: onOpenTraining, onOpenRecords: onOpenTrainingRecords)
            case .recovery:
                BojiRecoveryStage(snapshot: snapshot, palette: palette, size: size, onPlanPacks: onPlanPacks)
            case .fridge:
                BojiFridgeStage(snapshot: snapshot, palette: palette, size: size, onOpenTraining: onOpenTraining, onOpenRecords: onOpenRecords, onOpenBody: onOpenBody, onQuickMeal: onQuickMeal)
            case .canvas:
                // 「我的画面」铺满全屏（画在顶栏后面），由首页单独画背景层。
                EmptyView()
            }
        }
        .frame(width: size.width, height: size.height)
        .contentShape(Rectangle())
    }
}

/// 舞台页码点 + 切换时短暂出现的名字。
/// BUILD182 #2：页码胶囊的宽度跟着滑动进度连续变化（iOS 18+），不是翻完页才跳。
struct BojiStageModeIndicator: View {
    let mode: BojiStageMode
    @ObservedObject var progress: BojiStageProgress
    let showName: Bool
    let onSelect: (BojiStageMode) -> Void
    /// v18.3：打开舞台画廊（页码点右边的小方格 / 长按页码点）。
    var onOpenGallery: () -> Void = {}
    @AppStorage(BojiStagePins.key) private var stagePinsRaw = ""

    var body: some View {
        HStack(spacing: 5) {
                ForEach(BojiStagePins.decode(stagePinsRaw)) { item in
                    // BUILD184 #1：环形距离，跨过首尾时胶囊在两头之间淡出淡入。
                    let closeness = max(0, 1 - abs(item.ringDelta(to: progress.value)))
                    Button {
                        guard item != mode else { return }
                        onSelect(item)
                    } label: {
                        Capsule()
                            .fill(Color.primary.opacity(0.16 + 0.39 * closeness))
                            .frame(width: 5 + 11 * closeness, height: 5)
                            .padding(.vertical, 8)
                            .padding(.horizontal, 2)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.title)
                    .accessibilityAddTraits(item == mode ? .isSelected : [])
                }
                Button {
                    BojiHaptics.tick()
                    onOpenGallery()
                } label: {
                    Image(systemName: "square.grid.2x2")
                        .font(.system(size: 11, weight: .bold))
                        .imageScale(.small)
                        .foregroundStyle(Color.primary.opacity(0.45))
                        .padding(.vertical, 6)
                        .padding(.horizontal, 4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("舞台画廊")
            }
        .onLongPressGesture(minimumDuration: 0.4) {
            BojiHaptics.latch()
            onOpenGallery()
        }
        // BUILD219：舞台名浮标改挂在 overlay 上并用普通 ultraThinMaterial，避免 iOS 26 液态玻璃淡出时在黑胶 12 点位置残留空暗胶囊，且圆点行不再上下跳动。
        .overlay(alignment: .top) {
            if showName {
                HStack(spacing: 6) {
                    Image(systemName: mode.symbol).font(.system(size: 11, weight: .semibold))
                    Text(mode.title).font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(BojiColor.textPrimary)
                .padding(.horizontal, 12)
                .frame(height: 26)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(BojiColor.borderHairline, lineWidth: 0.6))
                .fixedSize()
                .offset(y: 26)
                .transition(.opacity.combined(with: .scale(scale: 0.92)))
                .allowsHitTesting(false)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("首页舞台：\(mode.title)")
        // BUILD182 #2：开着旁白时不显示手势指引浮层，改由这里读出。
        .accessibilityHint("轻点圆点换舞台，长按或点小方格打开舞台画廊")
    }
}

// MARK: - 1. 黑胶唱机

enum BojiVinylSide { case a, b }

/// 唱机的几何：唱片圆心、半径、唱臂支点与长度，以及「唱针落在半径 r 处」需要的唱臂角度。
struct BojiVinylLayout {
    let discR: CGFloat
    let center: CGPoint
    let pivot: CGPoint
    let armLength: CGFloat
    let showsCapsule: Bool
    let capsuleCenterY: CGFloat

    init(size: CGSize) {
        showsCapsule = size.height >= 196
        let capsuleGap: CGFloat = size.height >= 260 ? 18 : 14
        let capsuleSpace: CGFloat = showsCapsule ? (capsuleGap + 44) : 0
        let maxD = min(size.height - capsuleSpace - 12, size.width * 0.68)
        discR = max(46, maxD / 2)
        let totalContentHeight = discR * 2 + capsuleSpace
        let topOffset = max(6, (size.height - totalContentHeight) * 0.46)
        center = CGPoint(x: size.width / 2 - discR * 0.14, y: topOffset + discR)
        pivot = CGPoint(x: center.x + discR * 1.04, y: center.y - discR * 0.78)
        armLength = discR * 1.46
        capsuleCenterY = center.y + discR + capsuleGap + 22
    }

    /// 唱臂从「竖直向下」顺时针转 phi 度时，唱针的位置。
    func stylus(_ phi: Double) -> CGPoint {
        let r = phi * .pi / 180
        return CGPoint(x: pivot.x - armLength * CGFloat(sin(r)), y: pivot.y + armLength * CGFloat(cos(r)))
    }

    func distance(_ phi: Double) -> CGFloat {
        let s = stylus(phi)
        return hypot(s.x - center.x, s.y - center.y)
    }

    /// 唱针落到半径 target 处的角度（取唱臂由外往里摆的第一个交点）。
    func phi(forRadius target: CGFloat) -> Double {
        var closest = 0.0
        var minDistance = CGFloat.greatestFiniteMagnitude
        var phi = 0.0
        while phi <= 80 {
            let d = distance(phi)
            if d < minDistance { minDistance = d; closest = phi }
            phi += 0.5
        }
        var best = 0.0
        var bestErr = CGFloat.greatestFiniteMagnitude
        phi = 0
        while phi <= closest {
            let err = abs(distance(phi) - target)
            if err < bestErr { bestErr = err; best = phi }
            phi += 0.25
        }
        return best
    }

    var outerGroove: CGFloat { discR * 0.95 }
    var innerGroove: CGFloat { discR * 0.44 }
}

struct BojiVinylStage: View {
    let snapshot: BojiHomeStageSnapshot
    let palette: BojiThemePalette
    let size: CGSize
    let active: Bool
    let onOpenTraining: () -> Void

    @ObservedObject private var music = BojiMusicCenter.shared
    /// BUILD196 #10：封面真实主色算好后，纹路发光色跟着更新。
    @ObservedObject private var artPalette196 = BojiArtworkPalette196.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var side: BojiVinylSide = .a
    @State private var flipScale: CGFloat = 1
    @State private var showConnect = false
    /// BUILD187 #6：App 内选歌页。
    @State private var showPicker = false
    @State private var armDrag: Double?
    @State private var flipping = false

    private var layout: BojiVinylLayout { BojiVinylLayout(size: size) }

    /// 极简黑白主题的强调色是黑色，压在黑胶上看不见：改用 logo 里的雾蓝。
    /// BUILD182 #1：正在放歌时，亮起的纹路换成专辑封面的主色（提亮后），和背后的封面氛围光是一个颜色。
    private var glow: Color {
        // BUILD197：有封面时发光色只会是「封面主色」或中性白，不再回落到雾蓝——
        // 原来封面主色异步算好之前、或封面是灰度图时，已完成的纹路会先显示雾蓝，算好后又变成封面色（蓝↔彩色来回跳）。
        // 算的过程中沿用上一首的主色，算完直接换；灰度封面用中性暖白。
        if side == .a, let art = music.artwork {
            if artPalette196.isPending(art), let last = artPalette196.lastTone { return last }
            return BojiVinylTone.artworkTone(art) ?? Color(white: 0.68)
        }
        return palette.kind == .minimalLab ? Color(red: 0.58, green: 0.70, blue: 0.86) : palette.accent
    }

    /// BUILD185 #7：氛围光的内容变化时才上报（避免每帧发布）。
    private var ambienceKey: String {
        let track = side == .a ? (music.title ?? "") + "|" + (music.artist ?? "") : "side-b"
        return track + "|" + (side == .a && music.artwork != nil ? "art" + (BojiArtworkPalette196.key(for: music.artwork) ?? "") : "tint") + "|\(snapshot.trainingDay)|\(palette.kind)|\(artPalette196.revision)"
    }

    private func publishAmbience() {
        if side == .a, let artwork = music.artwork { BojiArtworkPalette196.shared.prepare(artwork) }
        BojiVinylAmbienceCenter.shared.update(
            artwork: side == .a ? music.artwork : nil,
            trackKey: (music.title ?? "") + (music.artist ?? "") + (side == .a ? "" : "-b"),
            tint: ambienceTint,
            animate: active && !reduceMotion
        )
    }

    /// 没有专辑封面时的氛围色：B 面（饮食）营养绿，训练日主题强调色，休息日雾蓝。
    private var ambienceTint: Color {
        if side == .a, let tone = BojiVinylTone.artworkTone(music.artwork) { return tone }
        if side == .b { return Color(red: 0.36, green: 0.72, blue: 0.48) }
        if snapshot.trainingDay { return palette.kind == .minimalLab ? Color(red: 0.47, green: 0.58, blue: 0.72) : palette.accent }
        return Color(red: 0.71, green: 0.78, blue: 0.88)
    }

    private var playingSomething: Bool { music.isPlaying || snapshot.inWorkout }
    private var spinning: Bool { active && !reduceMotion && playingSomething && armDrag == nil }
    /// BUILD182 #1：原来按真唱机转速 45 / 33⅓ rpm（1.3 / 1.8 秒一圈），纹路、标签、封面一起「飞」。
    /// 铭牌上照样写 45 / 33⅓（装饰），实际视觉转速：训练中 6 秒一圈、放歌 7 秒（休息日 9 秒）一圈。
    private var secondsPerRev: Double {
        if snapshot.inWorkout { return 6 }
        return snapshot.trainingDay ? 7 : 9
    }

    /// 唱针该停的半径：没开练在最外圈，练完在最里圈（走到头），中间按完成比例往里走。
    private var stylusRadius: CGFloat {
        let l = layout
        guard snapshot.setsTotal > 0 else { return l.outerGroove }
        if snapshot.finished || snapshot.setsDone >= snapshot.setsTotal { return l.innerGroove - l.discR * 0.02 }
        let p = CGFloat(snapshot.progress)
        return l.outerGroove - (l.outerGroove - l.innerGroove) * p
    }

    private var restPhi: Double { -5 }
    private var edgePhi: Double { layout.phi(forRadius: layout.discR * 0.99) }
    private var armPhi: Double {
        if let armDrag { return armDrag }
        return playingSomething || (snapshot.setsDone > 0 && reduceMotion) ? layout.phi(forRadius: stylusRadius) : restPhi
    }

    private var grooveCount: Int {
        switch side {
        case .a:
            // v13 #15 (方案 A)：固定合理轨道密度区间（12~24 轨），彻底消除 1 组有氧变一条粗带或 18 组全亮成一堆亮线的问题。
            guard snapshot.setsTotal > 0 else { return 18 }
            return max(12, min(24, snapshot.setsTotal >= 4 ? snapshot.setsTotal : 18))
        case .b: return 12
        }
    }

    private var litCount: Int {
        switch side {
        case .a:
            guard snapshot.setsTotal > 0, snapshot.setsDone > 0 else { return 0 }
            let totalTracks = grooveCount
            if snapshot.setsDone >= snapshot.setsTotal { return totalTracks }
            let ratio = min(1.0, max(0.0, Double(snapshot.setsDone) / Double(snapshot.setsTotal)))
            return max(1, min(totalTracks, Int((ratio * Double(totalTracks)).rounded(.down))))
        case .b:
            guard snapshot.calorieTarget > 0 else { return snapshot.meals.isEmpty ? 0 : min(12, snapshot.meals.count * 3) }
            return min(12, Int((snapshot.calories / snapshot.calorieTarget * 12).rounded()))
        }
    }

    private var labelTitle: String {
        switch side {
        // BUILD185 #4 #8：唱片标签也不用英文、不用「·」拼接。
        case .a:
            if snapshot.finished { return "A 面  今天练完了" }
            if !snapshot.trainingDay { return "A 面  休息日" }
            let focus = snapshot.focus.isEmpty ? "训练" : snapshot.focus
            return "A 面  \(focus)  \(snapshot.exerciseCount) 个动作"
        case .b:
            return "B 面  今天吃了 \(snapshot.meals.count) 餐"
        }
    }

    private var labelCaption: String {
        switch side {
        case .a: return snapshot.setsTotal > 0 ? "\(snapshot.setsDone) / \(snapshot.setsTotal) 组" : "休息日"
        case .b: return snapshot.calories > 0 ? "\(Int(snapshot.calories.rounded())) kcal" : "还没记"
        }
    }

    var body: some View {
        let l = layout
        ZStack(alignment: .topLeading) {
            // BUILD185 #7：专辑封面氛围光不再画在这一页里——这一页的高度只到标题上沿，分页的模糊转场会按页面边框
            // 栅格化，超出的光被齐齐切掉（标题上方那道硬边）。现在由首页画成铺满全屏的背景层（BojiVinylAmbienceCenter），
            // 跟着分页一起左右移；这里只把「当前要显示什么」报上去。
            Color.clear
                .frame(width: 1, height: 1)
                // 循环分页有替身页（同一个舞台画两份），只让当前在前台的那一份上报；
                // 第一次（还没有任何内容时）也上报一次，避免刚进首页时背景是空的。
                .onAppear { if active || BojiVinylAmbienceCenter.shared.trackKey.isEmpty { publishAmbience() } }
                .bojiOnChange(of: ambienceKey) { _, _ in if active { publishAmbience() } }
                .bojiOnChange(of: active) { _, _ in publishAmbience() }

            // BUILD183 #3：唱片后面的长方形玻璃底座去掉（位置也不对）。只保留背后的封面色氛围光。

            // 唱盘金属沿 + 黑胶唱片 + 固定反光统一放进同一个居中 ZStack，彻底锁死同心几何，杜绝切页/尺寸微调时黑胶偏心错位。
            ZStack(alignment: .center) {
                Circle()
                    .fill(LinearGradient(colors: [Color(white: scheme == .dark ? 0.34 : 0.88), Color(white: scheme == .dark ? 0.18 : 0.72)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: l.discR * 2 + 10, height: l.discR * 2 + 10)
                    .shadow(color: .black.opacity(scheme == .dark ? 0.5 : 0.22), radius: l.discR * 0.16, x: l.discR * 0.04, y: l.discR * 0.12)
                    .allowsHitTesting(false)

                BojiVinylSpinHost(
                    diameter: l.discR * 2,
                    face: AnyView(face(diameter: l.discR * 2)),
                    spinning: spinning,
                    secondsPerRev: secondsPerRev,
                    accessibilityValue: labelCaption,
                    onTap: tapDisc,
                    onDoubleTap: flip,
                    onScratch: scratch
                )
                .frame(width: l.discR * 2, height: l.discR * 2)
                .scaleEffect(x: flipScale, y: 1)

                // 固定不转的反光：只有唱片在转，高光不动，才像真的。
                Circle()
                    .fill(AngularGradient(colors: [.clear, .white.opacity(0.13), .clear, .clear, .clear, .white.opacity(0.09), .clear, .clear], center: .center, angle: .degrees(-30)))
                    .frame(width: l.discR * 2, height: l.discR * 2)
                    .scaleEffect(x: flipScale, y: 1)
                    .allowsHitTesting(false)
            }
            .frame(width: l.discR * 2 + 10, height: l.discR * 2 + 10)
            .position(l.center)

            speedPlate(l)

            BojiTonearm(
                layout: l,
                phi: armPhi,
                restPhi: restPhi,
                edgePhi: edgePhi,
                onDrag: { armDrag = $0 },
                onRelease: releaseArm,
                onTap: tapDisc
            )

            if l.showsCapsule {
                BojiNowPlayingCapsule(
                    music: music,
                    side: side,
                    snapshot: snapshot,
                    accent: glow,
                    onConnect: { showConnect = true },
                    onOpenTraining: onOpenTraining,
                    onOpenPicker: { showPicker = true }
                )
                .frame(width: min(size.width - 40, 300))
                .position(x: size.width / 2, y: l.capsuleCenterY)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .coordinateSpace(name: "boji.vinyl")
        // 唱臂落下 / 抬起用弹簧；手指拖着的时候直接跟手。
        .animation(reduceMotion || armDrag != nil ? nil : .spring(response: 0.55, dampingFraction: 0.78), value: armPhi)
        .sheet(isPresented: $showConnect) { BojiMusicConnectSheet() }
        .sheet(isPresented: $showPicker) { BojiMusicPickerSheet() }
        .onAppear { music.start() }
        // 在「音乐」App 里换了歌 / 暂停，回到薄肌时唱片马上对上。
        .bojiOnChange(of: scenePhase) { _, phase in if phase == .active { music.start() } }
    }

    private func face(diameter: CGFloat) -> some View {
        BojiVinylFace(
            side: side,
            diameter: diameter,
            grooves: grooveCount,
            lit: litCount,
            glow: side == .a ? glow : palette.nutrition,
            labelTitle: labelTitle,
            labelCaption: labelCaption,
            artwork: side == .a ? music.artwork : nil,
            mealPhoto: side == .b ? snapshot.meals.last(where: { $0.photo != nil })?.photo : nil,
            scheme: scheme
        )
    }

    /// 支点下方的转速铭牌：33⅓ / 45，正在转时亮灯。
    private func speedPlate(_ l: BojiVinylLayout) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(spinning ? Color(red: 0.36, green: 0.85, blue: 0.55) : Color.primary.opacity(0.18))
                .frame(width: 5, height: 5)
                .shadow(color: spinning ? Color.green.opacity(0.6) : .clear, radius: 3)
            Text(snapshot.trainingDay ? "45" : "33⅓")
                .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
            Text("RPM").font(.system(size: 7.5, weight: .semibold)).opacity(0.6)
        }
        .foregroundStyle(BojiColor.textSecondary)
        .position(x: l.pivot.x + l.discR * 0.06, y: l.center.y + l.discR * 0.97)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: 交互

    private func tapDisc() {
        BojiHaptics.tick()
        guard music.authorized else { showConnect = true; return }
        // BUILD187 #6：播放队列是空的：在 App 里选歌（原来会跳去「音乐」App）。
        guard music.hasTrack || music.isPlaying else { showPicker = true; return }
        Task { await music.togglePlay() }
    }

    private func flip() {
        guard !flipping else { return }
        flipping = true
        BojiHaptics.selection()
        if reduceMotion {
            side = side == .a ? .b : .a
            flipping = false
            return
        }
        withAnimation(.easeIn(duration: 0.16)) { flipScale = 0.02 }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(170))
            side = side == .a ? .b : .a
            withAnimation(.spring(response: 0.34, dampingFraction: 0.72)) { flipScale = 1 }
            try? await Task.sleep(for: .milliseconds(300))
            flipping = false
        }
    }

    private func scratch(_ direction: Int) {
        guard music.authorized, music.hasTrack else {
            BojiHaptics.warning()
            if !music.authorized { music.notice = "连上 Apple Music，搓碟就能切歌" }
            return
        }
        BojiHaptics.heavyDrop()
        Task { if direction > 0 { await music.next() } else { await music.previous() } }
    }

    private func releaseArm(_ phi: Double) {
        armDrag = nil
        let onRecord = phi >= edgePhi - 1
        if onRecord {
            BojiHaptics.latch()
            if !music.authorized { showConnect = true }
            else if !music.hasTrack { showPicker = true }
            else { Task { await music.play() } }
        } else {
            BojiHaptics.tick()
            music.pause()
        }
    }
}

/// 唱片面：纹路（一组一圈，完成的那圈亮起来）+ 中间的标签。画在嵌套的宿主里，整体交给系统图层去转。
struct BojiVinylFace: View {
    let side: BojiVinylSide
    let diameter: CGFloat
    let grooves: Int
    let lit: Int
    let glow: Color
    let labelTitle: String
    let labelCaption: String
    let artwork: Artwork?
    let mealPhoto: URL?
    let scheme: ColorScheme

    var body: some View {
        ZStack {
            Canvas { ctx, size in
                let radius = min(size.width, size.height) / 2
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                func ring(_ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)) }
                ctx.fill(ring(radius), with: .radialGradient(Gradient(colors: [Color(white: 0.14), Color(white: 0.06), Color(white: 0.025)]), center: c, startRadius: radius * 0.4, endRadius: radius))
                let outer = radius * 0.95, inner = radius * 0.44
                let span = max(1, outer - inner)

                // v13 #15 (方案 A)：1) 恒定密度的真实黑胶细纹，与当天组数彻底解耦，永远呈现细腻唱片质感。
                let microStep: CGFloat = 2.2
                var microR = outer
                while microR > inner {
                    ctx.stroke(ring(microR), with: .color(.white.opacity(0.042)), lineWidth: 0.55)
                    microR -= microStep
                }

                // 2) 进度轨道：已完成区域用克制的暗色微光勾勒，仅当前进度最前沿（lit - 1）点亮一条清晰单线，线宽严格封顶。
                let n = max(12, min(24, grooves))
                let clampedLit = max(0, min(n, lit))
                let band = span / CGFloat(n)
                if clampedLit > 0 {
                    for i in 0..<clampedLit {
                        let mid = outer - (CGFloat(i) + 0.5) * band
                        if i == clampedLit - 1 {
                            ctx.stroke(ring(mid), with: .color(glow.opacity(0.20)), lineWidth: 2.0)
                            ctx.stroke(ring(mid), with: .color(glow.opacity(0.86)), lineWidth: 1.0)
                        } else {
                            ctx.stroke(ring(mid), with: .color(glow.opacity(0.22)), lineWidth: 0.72)
                        }
                    }
                }
                ctx.stroke(ring(outer + radius * 0.025), with: .color(.white.opacity(0.10)), lineWidth: 1)
                ctx.stroke(ring(inner - radius * 0.02), with: .color(.white.opacity(0.08)), lineWidth: 0.8)
            }
            label
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .environment(\.colorScheme, scheme)
        .accessibilityHidden(true)
    }

    private var labelD: CGFloat { diameter * 0.40 }

    @ViewBuilder private var label: some View {
        let paper = side == .a ? Color(red: 0.95, green: 0.93, blue: 0.88) : Color(red: 0.97, green: 0.94, blue: 0.90)
        let ring = side == .a ? Color(red: 0.475, green: 0.580, blue: 0.722) : Color(red: 0.12, green: 0.55, blue: 0.32)
        let ink = Color(red: 0.26, green: 0.28, blue: 0.32)
        ZStack {
            if let artwork {
                ArtworkImage(artwork, width: labelD, height: labelD)
                    .clipShape(Circle())
                Circle().strokeBorder(Color.black.opacity(0.25), lineWidth: 1)
            } else {
                Circle().fill(paper)
                // BUILD197（用户反馈：唱片中间的蓝圈时有时无）：A 面原来在没有封面时画一圈雾蓝粗描边，有封面就没有，
                // 封面状态一抖，蓝圈就忽隐忽现。现在 A 面无封面时和有封面时用同一条 1pt 深色细边，外轮廓一致；
                // 只有 B 面（饮食）保留绿色环，用来区分正反面。
                if side == .a {
                    Circle().strokeBorder(Color.black.opacity(0.25), lineWidth: 1)
                } else {
                    Circle().strokeBorder(ring, lineWidth: max(2, labelD * 0.05))
                }
                BojiCircularText(text: labelTitle, radius: labelD * 0.385, size: max(5, labelD * 0.072), color: ink)
                if let mealPhoto {
                    BojiMealCutoutThumbView(fileURL: mealPhoto, size: labelD * 0.56)
                        .offset(y: labelD * 0.01)
                } else {
                    BojiBrandMark(size: labelD * 0.30)
                        .offset(y: -labelD * 0.05)
                        .environment(\.colorScheme, .light)
                }
                Text(labelCaption)
                    .font(.system(size: max(6, labelD * 0.085), weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(ink)
                    .offset(y: labelD * 0.22)
            }
            Circle()
                .fill(LinearGradient(colors: [Color(white: 0.85), Color(white: 0.55)], startPoint: .top, endPoint: .bottom))
                .frame(width: max(4, labelD * 0.07), height: max(4, labelD * 0.07))
        }
        .frame(width: labelD, height: labelD)
    }
}

/// 沿圆排的文字（唱片标签上那一圈）。按字宽逐字摆，中文和英文混排也均匀。
struct BojiCircularText: View {
    let text: String
    let radius: CGFloat
    let size: CGFloat
    let color: Color

    private var glyphs: [(String, Double)] {
        let chars = Array(text).map(String.init)
        let widths = chars.map { ch -> Double in
            let ascii = ch.unicodeScalars.allSatisfy { $0.isASCII }
            return Double(size) * (ch == " " ? 0.32 : (ascii ? 0.62 : 1.02))
        }
        let total = widths.reduce(0, +)
        // 最多占上半圈多一点，太长就压缩字距。
        let maxArc = Double(radius) * .pi * 1.15
        let squeeze = total > maxArc ? maxArc / total : 1
        let arcDegrees = total * squeeze / Double(radius) * 180 / .pi
        var cursor = -arcDegrees / 2
        var out: [(String, Double)] = []
        for (index, ch) in chars.enumerated() {
            let w = widths[index] * squeeze / Double(radius) * 180 / .pi
            out.append((ch, cursor + w / 2))
            cursor += w
        }
        return out
    }

    var body: some View {
        ZStack {
            ForEach(Array(glyphs.enumerated()), id: \.offset) { _, glyph in
                Text(glyph.0)
                    .font(.system(size: size, weight: .bold))
                    .foregroundStyle(color)
                    .offset(y: -radius)
                    .rotationEffect(.degrees(glyph.1))
            }
        }
        .frame(width: radius * 2, height: radius * 2)
    }
}

/// 唱臂：支点 + 拉丝金属臂 + 唱头 + 配重。可以点（播放 / 暂停）也可以拖（放到唱片上就播放，抬起来就暂停）。
struct BojiTonearm: View {
    let layout: BojiVinylLayout
    let phi: Double
    let restPhi: Double
    let edgePhi: Double
    let onDrag: (Double) -> Void
    let onRelease: (Double) -> Void
    let onTap: () -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var dragging = false
    @State private var lastPhi: Double = 0

    var body: some View {
        let l = layout
        let base = l.discR * 0.15
        let metal = LinearGradient(colors: [Color(white: scheme == .dark ? 0.78 : 0.93), Color(white: scheme == .dark ? 0.52 : 0.70)], startPoint: .leading, endPoint: .trailing)
        ZStack(alignment: .topLeading) {
            // 支点底座
            ZStack {
                Circle().fill(Color(white: scheme == .dark ? 0.30 : 0.86))
                    .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
                Circle().fill(metal).padding(base * 0.28)
                Circle().fill(Color(white: 0.45)).padding(base * 0.62)
            }
            .frame(width: base * 2, height: base * 2)
            .position(l.pivot)
            .allowsHitTesting(false)

            // 臂：先按「从支点竖直向下」画在下半格里（支点 = 外框中心），再绕中心转 phi 度。
            // 手势挂在旋转之前：可点区域只是这条臂本身，不会盖住唱片。
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: base * 0.25, style: .continuous)
                    .fill(Color(white: scheme == .dark ? 0.42 : 0.55))
                    .frame(width: base * 0.95, height: base * 0.85)
                    .offset(y: -base * 1.45)
                Capsule()
                    .fill(metal)
                    .frame(width: max(3, l.discR * 0.035), height: l.armLength * 0.92)
                    .shadow(color: .black.opacity(0.22), radius: 2.5, x: 1.5, y: 2)
                RoundedRectangle(cornerRadius: base * 0.18, style: .continuous)
                    .fill(Color(red: 0.26, green: 0.28, blue: 0.32))
                    .frame(width: base * 0.75, height: base * 1.05)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(Color(white: 0.85)).frame(width: 1.2, height: base * 0.22).offset(y: base * 0.12)
                    }
                    .rotationEffect(.degrees(-18))
                    .offset(x: -base * 0.12, y: l.armLength * 0.90)
                    .shadow(color: .black.opacity(0.25), radius: 2, y: 2)
            }
            .frame(width: base * 2.4, height: l.armLength, alignment: .top)
            .contentShape(Rectangle())
            .gesture(drag)
            .simultaneousGesture(TapGesture().onEnded { onTap() })
            .accessibilityElement()
            .accessibilityLabel("唱臂")
            .accessibilityHint("轻点播放或暂停，拖到唱片上开始播放")
            .accessibilityAddTraits(.isButton)
            .frame(width: base * 2.4, height: l.armLength * 2, alignment: .bottom)
            .rotationEffect(.degrees(phi), anchor: .center)
            .position(l.pivot)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named("boji.vinyl"))
            .onChanged { value in
                let dx = value.location.x - layout.pivot.x
                let dy = value.location.y - layout.pivot.y
                guard dy > 0 else { return }
                var angle = atan2(-Double(dx), Double(dy)) * 180 / .pi
                angle = max(restPhi - 3, min(layout.phi(forRadius: layout.innerGroove), angle))
                if !dragging { dragging = true; lastPhi = angle; BojiHaptics.tick() }
                // 越过唱片边缘时「咔哒」一下。
                if (lastPhi < edgePhi) != (angle < edgePhi) { BojiHaptics.selection() }
                lastPhi = angle
                onDrag(angle)
            }
            .onEnded { _ in
                dragging = false
                onRelease(lastPhi)
            }
    }
}

/// 唱机下方的玻璃胶囊：在放什么 + 上一首 / 播放 / 下一首；没连 Apple Music 时是一个连接入口。
struct BojiNowPlayingCapsule: View {
    @ObservedObject var music: BojiMusicCenter
    let side: BojiVinylSide
    let snapshot: BojiHomeStageSnapshot
    let accent: Color
    let onConnect: () -> Void
    let onOpenTraining: () -> Void
    /// BUILD187 #6：点封面 / 歌名打开 App 内选歌页。
    var onOpenPicker: () -> Void = {}

    var body: some View {
        Group {
            if music.authorized {
                connected
            } else {
                Button(action: onConnect) {
                    HStack(spacing: 10) {
                        Image(systemName: "music.note")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(accent)
                            .frame(width: 30, height: 30)
                            .background(accent.opacity(0.16), in: Circle())
                        VStack(alignment: .leading, spacing: 1) {
                            Text("让唱片转起来").font(.system(size: 13.5, weight: .semibold)).foregroundStyle(BojiColor.textPrimary)
                            Text(hint).font(.system(size: 11)).foregroundStyle(BojiColor.textSecondary).lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Text("连接").font(.system(size: 12, weight: .semibold)).foregroundStyle(BojiColor.textPrimary)
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(BojiColor.textTertiary)
                    }
                    .padding(.leading, 6).padding(.trailing, 14)
                    .frame(height: 44)
                    .contentShape(Capsule())
                }
                .buttonStyle(.bojiTap)
                .accessibilityLabel("连接音乐")
            }
        }
        .b180Control(Capsule())
        .overlay(alignment: .top) {
            if let notice = music.notice {
                Text(notice)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(BojiColor.textPrimary)
                    .padding(.horizontal, 10).frame(height: 24)
                    .b180Control(Capsule())
                    .offset(y: -30)
                    .transition(.opacity)
                    .task(id: notice) {
                        try? await Task.sleep(for: .seconds(2.6))
                        if !Task.isCancelled { withAnimation { music.notice = nil } }
                    }
            }
        }
        .animation(.easeOut(duration: 0.2), value: music.notice)
    }

    private var hint: String {
        if side == .b { return "双击唱片翻回 A 面" }
        if snapshot.setsTotal > 0 { return "今天 \(snapshot.setsTotal) 组 = \(min(40, snapshot.setsTotal)) 圈纹路，双击看 B 面" }
        return "Apple Music，QQ 音乐，网易云"
    }

    private var connected: some View {
        HStack(spacing: 10) {
            // BUILD187 #6：封面 + 歌名是一个按钮，点开 App 内选歌页（歌单、最近播放、推荐、搜索）。
            Button {
                BojiHaptics.tick()
                onOpenPicker()
            } label: {
            HStack(spacing: 10) {
            Group {
                if let artwork = music.artwork {
                    ArtworkImage(artwork, width: 30, height: 30)
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                } else {
                    Image(systemName: "music.note")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(accent)
                        .frame(width: 30, height: 30)
                        .background(accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(music.title ?? "Apple Music 已连接")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .lineLimit(1)
                Text(music.artist ?? (music.hasTrack ? "" : "点这里选歌"))
                    .font(.system(size: 11))
                    .foregroundStyle(BojiColor.textSecondary)
                    .lineLimit(1)
            }
            .transaction { $0.animation = nil }
            Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            }
            .buttonStyle(.bojiTap)
            .accessibilityLabel("选择音乐")
            .accessibilityHint("打开歌单、最近播放和搜索")
            Spacer(minLength: 2)
            control("backward.fill", label: "上一首", enabled: music.hasTrack) { Task { await music.previous() } }
            control(music.isPlaying ? "pause.fill" : "play.fill", label: music.isPlaying ? "暂停" : "播放", enabled: true, big: true) {
                if music.hasTrack || music.isPlaying { Task { await music.togglePlay() } } else { onOpenPicker() }
            }
            control("forward.fill", label: "下一首", enabled: music.hasTrack) { Task { await music.next() } }
        }
        .padding(.leading, 6).padding(.trailing, 8)
        .frame(height: 44)
    }

    private func control(_ symbol: String, label: String, enabled: Bool, big: Bool = false, action: @escaping () -> Void) -> some View {
        Button {
            BojiHaptics.tick()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: big ? 16 : 12, weight: .semibold))
                .foregroundStyle(BojiColor.textPrimary.opacity(enabled ? 1 : 0.3))
                .contentTransition(.bojiReplace)
                .frame(width: big ? 34 : 28, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.bojiTap)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}

/// 连接音乐：Apple Music 走系统授权；QQ 音乐 / 网易云只能一键打开（iOS 不开放读取它们的播放状态）。
struct BojiMusicConnectSheet: View {
    @ObservedObject private var music = BojiMusicCenter.shared
    @Environment(\.dismiss) private var dismiss
    @State private var connecting = false

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("让首页唱片转起来")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(BojiColor.textPrimary)
                    Text("连上 Apple Music：点唱片播放，搓碟切歌")
                        .font(.subheadline)
                        .foregroundStyle(BojiColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button {
                    connecting = true
                    Task {
                        await music.connect()
                        connecting = false
                        if music.authorized { BojiHaptics.success(); dismiss() }
                    }
                } label: {
                    HStack(spacing: 8) {
                        if connecting { ProgressView().tint(BojiColor.invertedInk) } else { Image(systemName: "applelogo") }
                        Text(music.authorized ? "Apple Music 已连接" : "连接 Apple Music")
                    }
                }
                .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .large, fillsWidth: true))
                .disabled(connecting || music.authorized)

                VStack(alignment: .leading, spacing: 10) {
                    Text("用别的音乐 App")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(BojiColor.textSecondary)
                    HStack(spacing: 10) {
                        ForEach([BojiMusicLinks.Service.qqMusic, .netease]) { service in
                            Button { BojiMusicLinks.open(service) } label: {
                                Label("打开 " + service.name, systemImage: "arrow.up.forward.app")
                            }
                            .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .regular, fillsWidth: true))
                        }
                    }
                    Text("QQ 音乐、网易云在它们自己的 App 里控制")
                        .font(.caption)
                        .foregroundStyle(BojiColor.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Label("不会上传你的音乐数据；「本场原声带」只存在这台手机上。", systemImage: "lock.fill")
                    .font(.caption)
                    .foregroundStyle(BojiColor.textTertiary)
            }
            .padding(22)
            .background(Color.appBackground.ignoresSafeArea())
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: 唱片的系统图层宿主：旋转、搓碟、单击 / 双击都在 UIKit 里处理，不触发 SwiftUI 每帧重算。

struct BojiVinylSpinHost: UIViewRepresentable {
    let diameter: CGFloat
    let face: AnyView
    let spinning: Bool
    /// 视觉转速：几秒转一圈。
    let secondsPerRev: Double
    let accessibilityValue: String
    let onTap: () -> Void
    let onDoubleTap: () -> Void
    let onScratch: (Int) -> Void

    func makeUIView(context: Context) -> BojiVinylSpinView {
        let view = BojiVinylSpinView()
        view.host.rootView = face
        view.syncHostGeometry(explicitDiameter: diameter)
        return view
    }

    func updateUIView(_ view: BojiVinylSpinView, context: Context) {
        view.host.rootView = face
        view.onTap = onTap
        view.onDoubleTap = onDoubleTap
        view.onScratch = onScratch
        view.accessibilityValue = accessibilityValue
        view.syncHostGeometry(explicitDiameter: diameter)
        view.setSpinning(spinning, secondsPerRev: secondsPerRev)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: BojiVinylSpinView, context: Context) -> CGSize? {
        let d = max(1, diameter)
        return CGSize(width: d, height: d)
    }

    static func dismantleUIView(_ view: BojiVinylSpinView, coordinator: ()) {
        view.motor.invalidate()
    }
}

/// BUILD182 #1：唱盘电机。原来用 CABasicAnimation 一圈一圈地转，起转 / 停转都是瞬间的（像被人一把按住）。
/// 现在按角速度积分：起转约 1.5 秒加速到目标转速，停转约 2 秒滑停；搓碟松手后按手速继续转、再慢慢回到目标转速。
/// 只改一个图层的 transform，不经过 SwiftUI；不转的时候显示链接停掉，不占 CPU。
final class BojiVinylMotor: NSObject {
    private var link: CADisplayLink?
    var angle: CGFloat = 0
    private(set) var omega: CGFloat = 0
    private var target: CGFloat = 0
    var apply: ((CGFloat) -> Void)?

    /// nil = 停（滑停）。
    func spin(secondsPerRev: Double?) {
        target = secondsPerRev.map { CGFloat(2 * Double.pi / max(1, $0)) } ?? 0
        if target == 0, omega == 0 { stopLink(); return }
        startLink()
    }

    /// 搓碟松手时的手速（弧度 / 秒）。
    func fling(_ velocity: CGFloat) {
        omega = max(-24, min(24, velocity))
        startLink()
    }

    /// 手指按住唱片：立刻停住，角度交给手指。
    func hold() {
        omega = 0
        stopLink()
    }

    /// 离开窗口：停掉显示链接，但记住角速度，回来接着转。
    func suspend() { stopLink() }
    func resume() { if target != 0 || omega != 0 { startLink() } }

    func invalidate() {
        stopLink()
        apply = nil
    }

    private func startLink() {
        guard link == nil else { return }
        let l = CADisplayLink(target: self, selector: #selector(step(_:)))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        l.add(to: .main, forMode: .common)
        link = l
    }

    private func stopLink() {
        link?.invalidate()
        link = nil
    }

    @objc private func step(_ l: CADisplayLink) {
        let dt = CGFloat(max(0, min(0.05, l.targetTimestamp - l.timestamp)))
        // 起转快一点、停转慢一点（唱盘有惯性）。
        let k: CGFloat = abs(target) > abs(omega) ? 1.9 : 1.15
        omega += (target - omega) * min(1, k * dt)
        angle = (angle + omega * dt).truncatingRemainder(dividingBy: 2 * .pi)
        apply?(angle)
        if target == 0, abs(omega) < 0.01 {
            omega = 0
            stopLink()
        }
    }
}

final class BojiVinylSpinView: UIView, UIGestureRecognizerDelegate {
    /// 纯 UIKit 旋转容器：只旋转这一层的 layer，避免 UIHostingController 在旋转坐标系下重算 frame 引发黑胶偏心错位。
    private let rotatorView = UIView()
    let host = UIHostingController(rootView: AnyView(EmptyView()))
    let motor = BojiVinylMotor()
    var onTap: (() -> Void)?
    var onDoubleTap: (() -> Void)?
    var onScratch: ((Int) -> Void)?

    private var spinning = false
    private var secondsPerRev: Double = 9
    private var lastTouchAngle: CGFloat = 0
    private var accumulated: CGFloat = 0
    private var lastTick: CGFloat = 0
    private var scratching = false
    private let selection = UISelectionFeedbackGenerator()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        rotatorView.backgroundColor = .clear
        rotatorView.autoresizingMask = []
        rotatorView.isUserInteractionEnabled = false
        addSubview(rotatorView)

        host.view.backgroundColor = .clear
        host.view.autoresizingMask = []
        host.sizingOptions = []
        // 唱片不该受安全区影响（否则靠近屏幕顶部时内容会被往下挤）。
        if #available(iOS 16.4, *) { host.safeAreaRegions = [] }
        rotatorView.addSubview(host.view)
        motor.apply = { [weak self] value in self?.setModelAngle(value) }

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        addGestureRecognizer(pan)
        let double = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap))
        double.numberOfTapsRequired = 2
        addGestureRecognizer(double)
        let single = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        single.require(toFail: double)
        addGestureRecognizer(single)

        isAccessibilityElement = true
        accessibilityTraits = [.button]
        accessibilityLabel = "唱片"
        accessibilityHint = "轻点播放或暂停，双击翻面"
        accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: "翻到另一面") { [weak self] _ in self?.onDoubleTap?(); return true },
            UIAccessibilityCustomAction(name: "下一首") { [weak self] _ in self?.onScratch?(1); return true },
            UIAccessibilityCustomAction(name: "上一首") { [weak self] _ in self?.onScratch?(-1); return true }
        ]
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit { motor.invalidate() }

    override func layoutSubviews() {
        super.layoutSubviews()
        syncHostGeometry()
    }

    func syncHostGeometry(explicitDiameter: CGFloat? = nil) {
        let width = bounds.width > 0 ? bounds.width : (explicitDiameter ?? 0)
        let height = bounds.height > 0 ? bounds.height : (explicitDiameter ?? 0)
        guard width > 0, height > 0 else { return }
        let targetBounds = CGRect(origin: .zero, size: CGSize(width: width, height: height))
        let targetCenter = CGPoint(x: bounds.width > 0 ? bounds.midX : width / 2,
                                   y: bounds.height > 0 ? bounds.midY : height / 2)
        let sizeChanged = rotatorView.bounds.size != targetBounds.size || host.view.bounds.size != targetBounds.size
        // 关闭隐式 CoreAnimation 过渡，防止旋转中的 rotatorView 在尺寸变化时 bounds/center 滞后引发黑胶偏心错位。
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if rotatorView.layer.anchorPoint != CGPoint(x: 0.5, y: 0.5) {
            rotatorView.layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        }
        if rotatorView.bounds != targetBounds {
            rotatorView.bounds = targetBounds
        }
        if rotatorView.center != targetCenter {
            rotatorView.center = targetCenter
        }
        // host.view 相对 rotatorView 始终为单位矩阵，显式同步 bounds + center + layoutIfNeeded 杜绝脱离 VC 后的左上角偏心。
        if host.view.transform != .identity {
            host.view.transform = .identity
        }
        if host.view.bounds != targetBounds {
            host.view.bounds = targetBounds
        }
        let hostCenter = CGPoint(x: targetBounds.midX, y: targetBounds.midY)
        if host.view.center != hostCenter {
            host.view.center = hostCenter
        }
        CATransaction.commit()
        if sizeChanged {
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { motor.suspend() } else if !scratching { motor.resume() }
    }

    override func accessibilityActivate() -> Bool {
        onTap?()
        return true
    }

    /// 只有按在唱片圆面上才响应（四个角不算）。
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        let r = min(bounds.width, bounds.height) / 2
        return hypot(point.x - bounds.midX, point.y - bounds.midY) <= r
    }

    func setSpinning(_ on: Bool, secondsPerRev newValue: Double) {
        let changed = on != spinning || abs(newValue - secondsPerRev) > 0.01
        spinning = on
        secondsPerRev = newValue
        guard changed, !scratching else { return }
        motor.spin(secondsPerRev: on ? newValue : nil)
    }

    private func setModelAngle(_ value: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rotatorView.layer.setValue(value, forKeyPath: "transform.rotation.z")
        CATransaction.commit()
    }

    @objc private func handleTap() { onTap?() }
    @objc private func handleDoubleTap() { onDoubleTap?() }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        let c = CGPoint(x: bounds.midX, y: bounds.midY)
        let p = gesture.location(in: self)
        let a = atan2(p.y - c.y, p.x - c.x)
        switch gesture.state {
        case .began:
            scratching = true
            motor.hold()
            lastTouchAngle = a
            accumulated = 0
            lastTick = 0
            selection.prepare()
        case .changed:
            var d = a - lastTouchAngle
            if d > .pi { d -= .pi * 2 } else if d < -.pi { d += .pi * 2 }
            lastTouchAngle = a
            accumulated += d
            motor.angle = (motor.angle + d).truncatingRemainder(dividingBy: .pi * 2)
            setModelAngle(motor.angle)
            // 每转过约 25° 给一下触感，像搓碟时的颗粒感。
            if abs(accumulated - lastTick) > .pi / 7 {
                selection.selectionChanged()
                lastTick = accumulated
            }
        case .ended, .cancelled, .failed:
            scratching = false
            if gesture.state == .ended, abs(accumulated) > .pi * 0.7 {
                onScratch?(accumulated > 0 ? 1 : -1)
            }
            // 松手时的切向手速 → 角速度，唱片按惯性继续转，再慢慢回到目标转速（或滑停）。
            let v = gesture.velocity(in: self)
            let r = CGVector(dx: p.x - c.x, dy: p.y - c.y)
            let r2 = max(1, r.dx * r.dx + r.dy * r.dy)
            let angular = gesture.state == .ended ? (r.dx * v.y - r.dy * v.x) / r2 : 0
            motor.spin(secondsPerRev: spinning ? secondsPerRev : nil)
            if abs(angular) > 0.3 { motor.fling(angular) }
        default:
            break
        }
    }

    /// 离圆心太近（标签中间）不算搓碟，留给点按。
    /// BUILD182 #2：横穿唱片的滑动（径向）交给舞台翻页，只有绕着圆心画圈（切向）才算搓碟。
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return true }
        let p = pan.location(in: self)
        let r = min(bounds.width, bounds.height) / 2
        let dx = p.x - bounds.midX, dy = p.y - bounds.midY
        guard hypot(dx, dy) > r * 0.25 else { return false }
        let v = pan.velocity(in: self)
        let speed = hypot(v.x, v.y)
        guard speed > 1 else { return true }
        // 速度方向和半径方向夹角的余弦：接近 1 = 沿半径（横穿），接近 0 = 沿切线（绕圈）。
        let cosine = abs(v.x * dx + v.y * dy) / (speed * hypot(dx, dy) + 0.001)
        let horizontal = abs(v.x) > abs(v.y) * 1.4
        return !(horizontal && cosine > 0.55)
    }
}

// MARK: BUILD182 #1：氛围光 + 玻璃底座

enum BojiVinylTone {
    /// 专辑封面主色，提亮到在黑胶上看得见。
    /// BUILD196 #10：原来取 `artwork.backgroundColor`——那是 MusicKit 给的设计底色，不是封面真实的主色，
    /// 电台、合辑封面上经常对不上。现在用真实封面缩到 64px 取的平均色（BojiArtworkPalette196，按封面地址缓存）；
    /// 还没算好时才临时用 backgroundColor。
    @MainActor static func artworkTone(_ artwork: Artwork?) -> Color? {
        guard let artwork else { return nil }
        if let tone = BojiArtworkPalette196.shared.tone(for: artwork) { return tone }
        guard let cg = artwork.backgroundColor else { return nil }
        return BojiArtworkPalette196.lift(UIColor(cgColor: cg))
    }
}

/// BUILD185 #7：黑胶舞台把「氛围光要显示什么」报到这里，首页把它画成铺满全屏、跟着分页移动的背景层。
@MainActor
final class BojiVinylAmbienceCenter: ObservableObject {
    static let shared = BojiVinylAmbienceCenter()
    @Published private(set) var artwork: Artwork?
    @Published private(set) var trackKey = ""
    @Published private(set) var tint = Color(red: 0.71, green: 0.78, blue: 0.88)
    @Published private(set) var animate = false

    func update(artwork: Artwork?, trackKey: String, tint: Color, animate: Bool) {
        // BUILD196 #10：以封面地址为准。原来只在「歌名 + 歌手」变了才换图——电台、合辑歌名不变封面在变，背景就停在上一张。
        let artKey = BojiArtworkPalette196.key(for: artwork) ?? ""
        let trackKey = (trackKey.isEmpty ? "-" : trackKey) + "|" + artKey
        if self.trackKey != trackKey || (self.artwork == nil) != (artwork == nil) {
            self.artwork = artwork
            self.trackKey = trackKey
            if let artwork { BojiArtworkPalette196.shared.prepare(artwork) }
        }
        if self.tint != tint { self.tint = tint }
        if self.animate != animate { self.animate = animate }
    }
}

/// 首页用：订阅氛围光中心，画出背景层。
struct BojiVinylAmbienceLayer: View {
    let size: CGSize
    @ObservedObject private var center = BojiVinylAmbienceCenter.shared

    var body: some View {
        BojiVinylAmbience(artwork: center.artwork, trackKey: center.trackKey, tint: center.tint, size: size, animate: center.animate)
    }
}

/// 舞台背后的氛围光：有专辑封面时是放大、模糊、提饱和后的封面；没有时是主题色的柔和渐变。
/// 只在内容（封面）变化时重新栅格化，缓慢漂移只改外层变换，不每帧重算模糊。
struct BojiVinylAmbience: View {
    let artwork: Artwork?
    let trackKey: String
    let tint: Color
    let size: CGSize
    let animate: Bool

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme
    @State private var drift = false
    @ObservedObject private var palette = BojiArtworkPalette196.shared

    var body: some View {
        let w = size.width * 1.5
        let h = size.height * 1.9
        // BUILD196 #10：画布比可见区域大 40%，旋转 ±6° 时四角也一直有画面；
        // 模糊在 Core Image 里一次做好（BojiArtworkPalette196.backdrop），这里不再 clipped() 出一块硬边矩形再去转。
        let canvasW = w * 1.4
        let canvasH = h * 1.4
        Group {
            if reduceTransparency {
                Color.clear
            } else {
                ZStack {
                    if let artwork, let image = palette.backdrop(for: artwork) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .saturation(1.35)
                            .frame(width: canvasW, height: canvasH)
                            .id(BojiArtworkPalette196.key(for: artwork) ?? trackKey)
                            .transition(.opacity)
                    } else if let artwork, palette.failedToLoad(artwork) {
                        // 资料库里的歌：封面地址只有 ArtworkImage 认得。照样画大一圈、不裁切，旋转时不露边。
                        ArtworkImage(artwork, width: 160, height: 160)
                            .scaleEffect(max(canvasW, canvasH) / 160 * 1.1)
                            .saturation(1.35)
                            .blur(radius: 48)
                            .frame(width: canvasW, height: canvasH)
                            .id(trackKey)
                            .transition(.opacity)
                    } else if artwork != nil, let previous = palette.lastBackdrop {
                        // 新封面还没算好：先留着上一张，不闪纯色块。
                        Image(uiImage: previous)
                            .resizable()
                            .scaledToFill()
                            .saturation(1.35)
                            .frame(width: canvasW, height: canvasH)
                    } else {
                        fallback(width: canvasW, height: canvasH)
                            .transition(.opacity)
                    }
                }
                .animation(.easeInOut(duration: 0.8), value: palette.revision)
                .animation(.easeInOut(duration: 0.8), value: trackKey)
                .frame(width: canvasW, height: canvasH)
                .rotationEffect(.degrees(drift ? 6 : -6))
                .scaleEffect(drift ? 1.06 : 1)
                .frame(width: w, height: h)
                .opacity(scheme == .dark ? 0.72 : 0.5)
                // BUILD185 #7：原来是圆形渐隐（半径 = 长边的一半），宽度方向没渐隐完就到了外框，旋转后外框的直边露出来
                // （截图右下角那道斜边）。改成贴合外框的椭圆渐隐，四边都在外框以内淡到 0。
                .mask {
                    EllipticalGradient(colors: [.black, .black.opacity(0.75), .black.opacity(0.25), .clear],
                                       center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5)
                }
            }
        }
        .frame(width: w, height: h)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { setDrift(animate) }
        .bojiOnChange(of: animate) { _, on in setDrift(on) }
    }

    private func setDrift(_ on: Bool) {
        if on {
            withAnimation(.easeInOut(duration: 20).repeatForever(autoreverses: true)) { drift = true }
        } else {
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) { drift = false }
        }
    }

    @ViewBuilder
    private func fallback(width w: CGFloat, height h: CGFloat) -> some View {
        let mist = Color(red: 0.71, green: 0.78, blue: 0.88)
        if #available(iOS 18.0, *) {
            MeshGradient(
                width: 3, height: 3,
                points: [
                    [0, 0], [0.5, 0], [1, 0],
                    [0, 0.5], [0.58, 0.42], [1, 0.5],
                    [0, 1], [0.5, 1], [1, 1]
                ],
                colors: [
                    mist.opacity(0.0), tint.opacity(0.35), mist.opacity(0.0),
                    mist.opacity(0.45), tint.opacity(0.85), mist.opacity(0.4),
                    mist.opacity(0.0), tint.opacity(0.3), mist.opacity(0.0)
                ]
            )
            .frame(width: w, height: h)
            .drawingGroup()
        } else {
            ZStack {
                Circle().fill(tint.opacity(0.75)).frame(width: w * 0.55).offset(x: w * 0.06, y: -h * 0.06)
                Circle().fill(mist.opacity(0.6)).frame(width: w * 0.42).offset(x: -w * 0.18, y: h * 0.08)
            }
            .blur(radius: 36)
            .frame(width: w, height: h)
            .drawingGroup()
        }
    }
}


// MARK: - 2. 恢复地图

struct BojiRecoveryStage: View {
    let snapshot: BojiHomeStageSnapshot
    let palette: BojiThemePalette
    let size: CGSize
    let onPlanPacks: () -> Void

    @State private var inspectedMuscle: B180HeatMuscle?

    static let tired = Color(red: 0.92, green: 0.34, blue: 0.32)
    static let warm = Color(red: 0.96, green: 0.60, blue: 0.22)
    static let easing = Color(red: 0.93, green: 0.78, blue: 0.30)
    static let fresh = Color(red: 0.22, green: 0.74, blue: 0.56)
    static let idle = Color.primary.opacity(0.14)

    static func tone(percent: Double?) -> Color {
        guard let percent else { return idle }
        switch percent {
        case ..<0.45: return tired
        case ..<0.75: return warm
        case ..<0.90: return easing
        default: return fresh
        }
    }

    static func tone(_ hours: Double?) -> Color {
        guard let hours else { return idle }
        return tone(percent: min(1.0, max(0.0, hours / 72.0)))
    }

    private func percent(for muscle: B180HeatMuscle) -> Double? {
        if let pct = snapshot.muscleRecoveryPercent[muscle] { return pct }
        if let h = snapshot.recoveryHours[muscle] { return min(1.0, max(0.0, h / 72.0)) }
        return nil
    }

    /// 仍在恢复中（恢复度 < 85%）的肌群，按最疲劳排前面。
    private var recovering: [B180HeatMuscle] {
        B180HeatMuscle.allCases
            .compactMap { m -> (B180HeatMuscle, Double)? in
                guard let p = percent(for: m), p < 0.85 else { return nil }
                return (m, p)
            }
            .sorted { $0.1 < $1.1 }
            .map(\.0)
    }

    /// 已恢复（恢复度 ≥ 85% 或近 7 天未练）的大肌群，按休息最久优先。
    private var ready: [B180HeatMuscle] {
        let big: [B180HeatMuscle] = [.back, .chest, .thighs, .glutes, .shoulders, .arms, .core]
        return big
            .filter { (percent(for: $0) ?? 1.0) >= 0.85 }
            .sorted { (snapshot.recoveryHours[$0] ?? .infinity) > (snapshot.recoveryHours[$1] ?? .infinity) }
    }

    private var hasRecentTraining: Bool {
        !snapshot.muscleRecoveryPercent.isEmpty || !snapshot.recoveryHours.isEmpty
    }

    private var lowBodyRecovery: Bool {
        if let score = snapshot.bodyRecoveryScore, score < 50 { return true }
        return false
    }

    private var statusDotColor: Color {
        if lowBodyRecovery { return Self.tired }
        if let first = recovering.first, let p = percent(for: first) {
            return p < 0.45 ? Self.tired : Self.warm
        }
        return Self.fresh
    }

    var body: some View {
        let bottomSpace: CGFloat = size.height >= 196 ? 66 : 40
        let figureHeight = max(80, size.height - bottomSpace)
        VStack(spacing: 8) {
            HStack(alignment: .center, spacing: 22) {
                figure(.front, caption: "正面")
                figure(.back, caption: "背面")
            }
            .frame(height: figureHeight)

            Button(action: onPlanPacks) {
                HStack(spacing: 8) {
                    Circle().fill(statusDotColor).frame(width: 7, height: 7)
                    Text(readyText)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Spacer(minLength: 4)
                    Text(actionHint)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(BojiColor.textSecondary)
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(BojiColor.textTertiary)
                }
                .padding(.horizontal, 16)
                .frame(height: size.height >= 196 ? 44 : 34)
                .contentShape(Capsule())
                .b180Control(Capsule())
            }
            .buttonStyle(.bojiTap)
            .frame(width: min(size.width - 40, 326))
            .accessibilityLabel(readyText)
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .overlay(alignment: .topLeading) { legend.padding(.leading, 18).padding(.top, 6) }
        .overlay(alignment: .topTrailing) {
            if let inspectedMuscle {
                inspectedBadge(inspectedMuscle)
                    .padding(.trailing, 16)
                    .padding(.top, 6)
                    .transition(.opacity.combined(with: .scale(scale: 0.94)))
            } else if let score = snapshot.bodyRecoveryScore {
                bodyScorePill(score)
                    .padding(.trailing, 16)
                    .padding(.top, 6)
            }
        }
    }

    private var actionHint: String {
        if lowBodyRecovery { return "建议轻训" }
        if ready.isEmpty { return "看看有氧" }
        return "今天练这里"
    }

    private var readyText: String {
        if let score = snapshot.bodyRecoveryScore, score < 50 {
            return "整体较疲劳（恢复分 \(score)）"
        }
        if !hasRecentTraining {
            return "近 7 天暂无训练  全身可练"
        }
        if recovering.isEmpty {
            return "全身都已恢复好"
        }
        if ready.isEmpty {
            return "大肌群都还在恢复"
        }
        let recNames = recovering.prefix(2).map(\.rawValue).joined(separator: "、")
        let recPct = Int(((percent(for: recovering[0]) ?? 0) * 100).rounded())
        let nextNames = ready.prefix(2).map(\.rawValue).joined(separator: "、")
        return "\(recNames)恢复 \(recPct)%  可练\(nextNames)"
    }

    private func bodyScorePill(_ score: Int) -> some View {
        let tint = B180BodyPalette.recoveryTint(score)
        return HStack(spacing: 4) {
            Circle().fill(tint).frame(width: 5.5, height: 5.5)
            Text("状态 \(score)")
                .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(BojiColor.textSecondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(BojiColor.cardSurface.opacity(0.82), in: Capsule())
    }

    private func inspectedBadge(_ muscle: B180HeatMuscle) -> some View {
        let p = percent(for: muscle)
        let detail: String = {
            guard let p else { return "近 7 天未练" }
            let pct = Int((p * 100).rounded())
            if let h = snapshot.recoveryHours[muscle] {
                return "恢复 \(pct)%  \(Int(h.rounded()))h 前"
            }
            return "恢复 \(pct)%"
        }()
        return Button {
            withAnimation(.easeOut(duration: 0.18)) { inspectedMuscle = nil }
        } label: {
            VStack(alignment: .trailing, spacing: 1) {
                Text(muscle.rawValue)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(BojiColor.textPrimary)
                Text(detail)
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(BojiColor.textSecondary)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(BojiColor.cardSurface.opacity(0.92), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 4) {
            legendRow(Self.tired, "疲劳")
            legendRow(Self.warm, "恢复中")
            legendRow(Self.fresh, "已恢复")
            legendRow(Self.idle, "未练")
        }
        .padding(.top, 4)
        .accessibilityHidden(true)
    }

    private func legendRow(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text).font(.system(size: 9.5, weight: .medium)).foregroundStyle(BojiColor.textTertiary)
        }
    }

    private func figure(_ side: B180AnatomySide, caption: String) -> some View {
        VStack(spacing: 4) {
            ZStack {
                B180AnatomyShape(elements: B180AnatomyGeometry.silhouette)
                    .fill(Color.primary.opacity(0.055))
                ForEach(B180AnatomyGeometry.visibleMuscles(on: side), id: \.self) { muscle in
                    let p = percent(for: muscle)
                    let selected = inspectedMuscle == muscle
                    let shape = B180AnatomyShape(elements: B180AnatomyGeometry.elements(for: muscle, side: side))
                    shape
                        .fill(Self.tone(percent: p).opacity(p == nil ? 1.0 : 0.88))
                        .overlay {
                            shape.stroke(selected ? BojiColor.textPrimary : Color.white.opacity(0.35), lineWidth: selected ? 1.4 : 0.6)
                        }
                        .contentShape(shape)
                        .onTapGesture {
                            BojiHaptics.tick()
                            withAnimation(.easeOut(duration: 0.18)) {
                                inspectedMuscle = inspectedMuscle == muscle ? nil : muscle
                            }
                        }
                }
            }
            .aspectRatio(B180AnatomyGeometry.designSize.width / B180AnatomyGeometry.designSize.height, contentMode: .fit)
            Text(caption).font(.caption2).foregroundStyle(BojiColor.textTertiary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(caption + "恢复情况：" + accessibilityText)
    }

    private var accessibilityText: String {
        B180HeatMuscle.allCases.map { muscle in
            guard let p = percent(for: muscle) else { return muscle.rawValue + "近期未练" }
            let pct = Int((p * 100).rounded())
            return muscle.rawValue + (pct >= 85 ? "已恢复" : "恢复百分之\(pct)")
        }.joined(separator: "，")
    }
}

// MARK: - 3. 冰箱门

struct BojiFridgeStage: View {
    let snapshot: BojiHomeStageSnapshot
    let palette: BojiThemePalette
    let size: CGSize
    let onOpenTraining: () -> Void
    let onOpenRecords: () -> Void
    let onOpenBody: () -> Void
    let onQuickMeal: () -> Void

    @Environment(\.colorScheme) private var scheme

    private var doorSize: CGSize {
        let h = max(120, size.height - 6)
        return CGSize(width: min(size.width - 44, h * 1.08), height: h)
    }

    /// 餐食磁贴的位置（相对门板，0–1），按顺序填。
    private static let mealSlots: [CGPoint] = [
        CGPoint(x: 0.22, y: 0.18), CGPoint(x: 0.50, y: 0.15), CGPoint(x: 0.78, y: 0.20),
        CGPoint(x: 0.33, y: 0.45), CGPoint(x: 0.66, y: 0.44)
    ]

    var body: some View {
        let door = doorSize
        let enamelTop = scheme == .dark ? Color(white: 0.22) : Color(red: 0.97, green: 0.965, blue: 0.95)
        let enamelBottom = scheme == .dark ? Color(white: 0.15) : Color(red: 0.91, green: 0.905, blue: 0.885)
        ZStack(alignment: .topLeading) {
            // 门板（珐琅）+ 冷冻室分缝 + 镀铬把手
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(LinearGradient(colors: [enamelTop, enamelBottom], startPoint: .top, endPoint: .bottom))
                .overlay(
                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .strokeBorder(LinearGradient(colors: [.white.opacity(scheme == .dark ? 0.12 : 0.9), .black.opacity(0.06)], startPoint: .top, endPoint: .bottom), lineWidth: 1.2)
                )
                .overlay(alignment: .top) {
                    Rectangle().fill(Color.black.opacity(scheme == .dark ? 0.35 : 0.08)).frame(height: 1.2).offset(y: door.height * 0.30)
                }
                .overlay(alignment: .trailing) {
                    VStack(spacing: door.height * 0.12) {
                        handle(height: door.height * 0.14)
                        handle(height: door.height * 0.34)
                    }
                    .padding(.trailing, 10)
                    .offset(y: -door.height * 0.04)
                }
                .shadow(color: .black.opacity(scheme == .dark ? 0.45 : 0.12), radius: 18, y: 10)
                .frame(width: door.width, height: door.height)

            if snapshot.meals.isEmpty && !snapshot.trainingDay {
                emptyMagnets(door)
            } else {
                ForEach(Array(snapshot.meals.prefix(Self.mealSlots.count).enumerated()), id: \.element.id) { index, meal in
                    mealMagnet(meal, index: index, door: door)
                        .position(x: Self.mealSlots[index].x * door.width, y: Self.mealSlots[index].y * door.height)
                }
                if snapshot.meals.count > Self.mealSlots.count {
                    Text("+\(snapshot.meals.count - Self.mealSlots.count)")
                        .font(.system(size: 13, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(Color(red: 0.93, green: 0.36, blue: 0.30), in: Circle())
                        .shadow(color: .black.opacity(0.2), radius: 2, y: 2)
                        .position(x: door.width * 0.88, y: door.height * 0.36)
                }
                if snapshot.meals.isEmpty {
                    addMealMagnet
                        .position(x: door.width * 0.42, y: door.height * 0.20)
                }
                polaroid(door)
                    .position(x: door.width * 0.27, y: door.height * 0.76)
                weightLetters(door)
                    .position(x: door.width * 0.66, y: door.height * 0.80)
            }
        }
        .frame(width: door.width, height: door.height)
        .frame(width: size.width, height: size.height, alignment: .top)
    }

    private func handle(height: CGFloat) -> some View {
        Capsule()
            .fill(LinearGradient(colors: [Color(white: 0.98), Color(white: 0.70), Color(white: 0.92)], startPoint: .leading, endPoint: .trailing))
            .frame(width: 7, height: height)
            .shadow(color: .black.opacity(0.18), radius: 2, x: 1, y: 1)
    }

    private func tilt(_ id: UUID) -> Double {
        let seed = id.uuidString.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        return Double(seed % 15) - 7
    }

    @ViewBuilder
    private func mealMagnet(_ meal: BojiStageMeal, index: Int, door: CGSize) -> some View {
        let magnet = min(76, door.height * 0.27)
        Button(action: onOpenRecords) {
            VStack(spacing: 2) {
                if let photo = meal.photo {
                    BojiMealCutoutThumbView(fileURL: photo, size: magnet)
                } else {
                    Image(systemName: "fork.knife")
                        .font(.system(size: magnet * 0.28, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: magnet * 0.72, height: magnet * 0.72)
                        .background(Self.magnetColors[index % Self.magnetColors.count], in: Circle())
                        .shadow(color: .black.opacity(0.22), radius: 2, y: 2)
                }
                Text(meal.category.isEmpty ? "\(Int(meal.calories.rounded()))" : "\(meal.category) \(Int(meal.calories.rounded()))")
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(Color(red: 0.25, green: 0.25, blue: 0.28))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Color(red: 1.0, green: 0.95, blue: 0.70).opacity(0.92))
                    .rotationEffect(.degrees(-tilt(meal.id) * 0.4))
            }
            .rotationEffect(.degrees(tilt(meal.id)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.bojiTap)
        .accessibilityLabel("\(meal.category.isEmpty ? "一餐" : meal.category)，\(Int(meal.calories.rounded())) 千卡")
    }

    private var addMealMagnet: some View {
        Button(action: onQuickMeal) {
            VStack(spacing: 4) {
                Image(systemName: "camera.fill").font(.system(size: 15, weight: .semibold))
                Text("拍一餐").font(.system(size: 11, weight: .bold))
            }
            .foregroundStyle(Color(red: 0.25, green: 0.25, blue: 0.28))
            .frame(width: 66, height: 58)
            .background(Color(red: 1.0, green: 0.95, blue: 0.70), in: RoundedRectangle(cornerRadius: 6))
            .shadow(color: .black.opacity(0.15), radius: 2, y: 2)
            .rotationEffect(.degrees(-4))
        }
        .buttonStyle(.bojiTap)
    }

    private static let magnetColors: [Color] = [
        Color(red: 0.93, green: 0.36, blue: 0.30), Color(red: 0.98, green: 0.76, blue: 0.20),
        Color(red: 0.24, green: 0.52, blue: 0.90), Color(red: 0.30, green: 0.70, blue: 0.45),
        Color(red: 0.96, green: 0.52, blue: 0.20)
    ]

    /// 训练：一张拍立得磁贴（手写体），点开去训练。
    private func polaroid(_ door: CGSize) -> some View {
        let w = min(96, door.width * 0.34)
        let hand: (CGFloat) -> Font = { .custom("ZCOOLKuaiLe-Regular", size: $0) }
        return Button(action: onOpenTraining) {
            VStack(spacing: 4) {
                ZStack {
                    LinearGradient(colors: [Color(red: 0.26, green: 0.28, blue: 0.32), Color(red: 0.12, green: 0.13, blue: 0.16)], startPoint: .top, endPoint: .bottom)
                    if snapshot.setsTotal > 0 {
                        VStack(spacing: 0) {
                            Text("\(snapshot.setsDone)")
                                .font(.system(size: w * 0.30, weight: .black, design: .rounded).monospacedDigit())
                            Text("/ \(snapshot.setsTotal) 组")
                                .font(.system(size: w * 0.11, weight: .semibold))
                                .opacity(0.7)
                        }
                        .foregroundStyle(.white)
                    } else {
                        Image(systemName: "figure.strengthtraining.traditional")
                            .font(.system(size: w * 0.28))
                            .foregroundStyle(.white.opacity(0.85))
                    }
                }
                .frame(width: w * 0.86, height: w * 0.70)
                Text(snapshot.finished ? "练完啦" : (snapshot.trainingDay ? "今天练 \(snapshot.focus.isEmpty ? "力量" : snapshot.focus)" : "休息日"))
                    .font(hand(w * 0.13))
                    .foregroundStyle(Color(red: 0.2, green: 0.2, blue: 0.24))
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .frame(width: w * 0.86)
            }
            .padding(.top, w * 0.07).padding(.bottom, w * 0.09)
            .background(Color(red: 0.99, green: 0.985, blue: 0.97))
            .shadow(color: .black.opacity(0.18), radius: 3, y: 3)
            .overlay(alignment: .top) {
                Circle().fill(Color(red: 0.93, green: 0.36, blue: 0.30)).frame(width: 12, height: 12)
                    .shadow(color: .black.opacity(0.25), radius: 1.5, y: 1.5).offset(y: -4)
            }
            .rotationEffect(.degrees(-5))
        }
        .buttonStyle(.bojiTap)
        .accessibilityLabel(snapshot.setsTotal > 0 ? "今天训练 \(snapshot.setsDone) / \(snapshot.setsTotal) 组" : "今天没安排训练")
    }

    /// 体重：一排彩色字母磁贴。
    private func weightLetters(_ door: CGSize) -> some View {
        let text = snapshot.weightKG.map { String(format: "%.1f", $0) } ?? "KG?"
        let glyph = min(34, door.height * 0.13)
        return Button(action: onOpenBody) {
            HStack(spacing: -1) {
                ForEach(Array(text.enumerated()), id: \.offset) { index, ch in
                    Text(String(ch))
                        .font(.system(size: glyph, weight: .black, design: .rounded))
                        .foregroundStyle(Self.magnetColors[index % Self.magnetColors.count])
                        .shadow(color: .black.opacity(0.28), radius: 1, x: 0.5, y: 2)
                        .rotationEffect(.degrees(Double((index * 37) % 13) - 6))
                }
                if snapshot.weightKG != nil {
                    Text("kg")
                        .font(.system(size: glyph * 0.42, weight: .black, design: .rounded))
                        .foregroundStyle(Color(red: 0.3, green: 0.3, blue: 0.34))
                        .padding(.leading, 3)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.bojiTap)
        .accessibilityLabel(snapshot.weightKG.map { "体重 \(String(format: "%.1f", $0)) 千克" } ?? "记录体重")
    }

    private func emptyMagnets(_ door: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            HStack(spacing: 0) {
                ForEach(Array("EAT".enumerated()), id: \.offset) { index, ch in
                    Text(String(ch))
                        .font(.system(size: min(44, door.height * 0.17), weight: .black, design: .rounded))
                        .foregroundStyle(Self.magnetColors[index])
                        .shadow(color: .black.opacity(0.28), radius: 1, x: 0.5, y: 2)
                        .rotationEffect(.degrees(Double(index * 5) - 5))
                }
            }
            .position(x: door.width * 0.36, y: door.height * 0.18)
            addMealMagnet
                .position(x: door.width * 0.68, y: door.height * 0.20)
            Text("冰箱门还空着：拍下第一餐，它就会被抠成贴纸贴上来")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(BojiColor.textSecondary)
                .multilineTextAlignment(.center)
                .frame(width: door.width * 0.72)
                .position(x: door.width * 0.45, y: door.height * 0.62)
        }
        .frame(width: door.width, height: door.height)
    }
}

// MARK: - 2. 身体电台（Boji FM）

enum BojiFMChannel: Int, CaseIterable, Identifiable {
    case sleep = 0
    case weight = 1
    case energy = 2
    case strength = 3
    case ai = 4

    var id: Int { rawValue }

    var frequency: Double {
        switch self {
        case .sleep: return 88.5
        case .weight: return 93.2
        case .energy: return 98.6
        case .strength: return 103.5
        case .ai: return 108.0
        }
    }

    var title: String {
        switch self {
        case .sleep: return "睡眠恢复"
        case .weight: return "体重均线"
        case .energy: return "热量账本"
        case .strength: return "力量频段"
        case .ai: return "AI 简报"
        }
    }

    var shortLabel: String {
        switch self {
        case .sleep: return "睡眠"
        case .weight: return "体重"
        case .energy: return "热量"
        case .strength: return "力量"
        case .ai: return "AI"
        }
    }

    var accent: Color {
        switch self {
        case .sleep: return Color(red: 0.44, green: 0.65, blue: 0.92)
        case .weight: return Color(red: 0.87, green: 0.68, blue: 0.36)
        case .energy: return Color(red: 0.22, green: 0.74, blue: 0.48)
        case .strength: return Color(red: 0.45, green: 0.63, blue: 0.88)
        case .ai: return Color(red: 0.92, green: 0.42, blue: 0.31)
        }
    }

    static let minFrequency: Double = 87.5
    static let maxFrequency: Double = 109.0

    static func nearest(to frequency: Double) -> BojiFMChannel {
        allCases.min(by: { abs($0.frequency - frequency) < abs($1.frequency - frequency) }) ?? .sleep
    }

    func next() -> BojiFMChannel {
        let all = Self.allCases
        let idx = all.firstIndex(of: self) ?? 0
        return all[(idx + 1) % all.count]
    }
}

/// 身体电台 ON AIR 语音播报器（Club AI 晨晚电台简报）。
@MainActor
final class BojiRadioAnnouncer: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    static let shared = BojiRadioAnnouncer()
    @Published private(set) var isSpeaking = false
    private let synthesizer = AVSpeechSynthesizer()

    private override init() {
        super.init()
        synthesizer.delegate = self
    }

    func toggle(script: String) {
        if isSpeaking {
            stop()
            return
        }
        let cleaned = script.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [.duckOthers, .mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true, options: [])
        synthesizer.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: cleaned)
        utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        utterance.rate = 0.51
        utterance.pitchMultiplier = 1.0
        isSpeaking = true
        synthesizer.speak(utterance)
    }

    func stop() {
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        isSpeaking = false
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.isSpeaking = false }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.isSpeaking = false }
    }
}

/// Braun / Teenage Engineering 风格模拟调频收音机：拧动金属旋钮在 5 个身体频段间搜台，支持原地记体重与 ON AIR 播报。
struct BojiRadioStage: View {
    let snapshot: BojiHomeStageSnapshot
    let palette: BojiThemePalette
    let size: CGSize
    let active: Bool
    let onOpenBodyRecords: () -> Void
    let onOpenBody: () -> Void
    let onSaveWeight: (Double) -> Void
    let onQuickMeal: () -> Void
    let onOpenTraining: () -> Void
    let onOpenTodayReport: () -> Void

    @AppStorage("home.stage.radio.channel.v1") private var savedChannelRaw = BojiFMChannel.sleep.rawValue
    @ObservedObject private var announcer = BojiRadioAnnouncer.shared
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var frequency: Double = BojiFMChannel.sleep.frequency
    @State private var isTuning = false
    @State private var knobAngle: Double = 0
    @State private var lastTickFreq: Double = BojiFMChannel.sleep.frequency
    @State private var draftWeightKG: Double? = nil
    @State private var weightSavedFlash = false

    private var tunedChannel: BojiFMChannel { BojiFMChannel.nearest(to: frequency) }
    private var lockProximity: Double {
        let dist = abs(frequency - tunedChannel.frequency)
        return max(0, 1 - dist / 1.1)
    }
    private var isLocked: Bool { lockProximity > 0.45 }

    private var radioSize: CGSize {
        let w = min(max(240, size.width - 34), 348)
        let h = min(max(168, size.height - 14), 244)
        return CGSize(width: w, height: h)
    }

    private var compact: Bool { radioSize.height < 204 }

    var body: some View {
        let box = radioSize
        ZStack {
            // 阳极氧化金属机身（浅色 Braun 暖银灰 / 深色磨砂钛黑）
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: scheme == .dark
                            ? [Color(red: 0.16, green: 0.165, blue: 0.18), Color(red: 0.10, green: 0.105, blue: 0.12)]
                            : [Color(red: 0.945, green: 0.942, blue: 0.928), Color(red: 0.875, green: 0.870, blue: 0.852)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(scheme == .dark ? 0.16 : 0.85),
                                    Color.black.opacity(scheme == .dark ? 0.45 : 0.12)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 1
                        )
                }
                .shadow(color: .black.opacity(scheme == .dark ? 0.48 : 0.16), radius: 18, x: 0, y: 10)
                .shadow(color: .black.opacity(scheme == .dark ? 0.25 : 0.06), radius: 3, x: 0, y: 1)

            VStack(spacing: compact ? 8 : 11) {
                frequencyGlassWindow(width: box.width - 24)
                HStack(spacing: compact ? 10 : 12) {
                    channelReadoutPanel
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    rightHardwareColumn(compact: compact)
                        .frame(width: compact ? 82 : 92)
                }
            }
            .padding(12)
        }
        .frame(width: box.width, height: box.height)
        .onAppear {
            let initial = BojiFMChannel(rawValue: savedChannelRaw) ?? .sleep
            frequency = initial.frequency
            lastTickFreq = initial.frequency
            knobAngle = Double(initial.rawValue) * 48
        }
        .bojiOnChange(of: active) { _, live in
            if !live && announcer.isSpeaking { announcer.stop() }
        }
        .onDisappear {
            if announcer.isSpeaking { announcer.stop() }
        }
    }

    // MARK: 顶部玻璃模拟调频窗

    private func frequencyGlassWindow(width: CGFloat) -> some View {
        let windowH: CGFloat = compact ? 44 : 52
        return ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(red: 0.075, green: 0.082, blue: 0.095))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.8)
                }
                // 玻璃顶沿柔反光
                .overlay(alignment: .top) {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(LinearGradient(colors: [Color.white.opacity(0.10), .clear], startPoint: .top, endPoint: .bottom))
                        .frame(height: windowH * 0.42)
                        .allowsHitTesting(false)
                }

            VStack(spacing: 4) {
                // 上排：STEREO 锁台灯 + FM 频率 + 右侧频段名 / ON AIR
                HStack(spacing: 6) {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(isLocked ? Color(red: 0.24, green: 0.86, blue: 0.54) : Color(red: 0.95, green: 0.68, blue: 0.24))
                            .frame(width: 5.5, height: 5.5)
                            .shadow(color: (isLocked ? Color.green : Color.orange).opacity(0.75), radius: 3)
                        Text(isLocked ? "LOCK" : "SCAN")
                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(isLocked ? Color(red: 0.45, green: 0.92, blue: 0.68) : Color.orange.opacity(0.85))
                    }
                    Text(String(format: "FM %.1f", frequency))
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced).monospacedDigit())
                        .foregroundStyle(Color.white.opacity(0.88))
                    Spacer(minLength: 4)
                    if announcer.isSpeaking {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(Color(red: 0.96, green: 0.30, blue: 0.22))
                                .frame(width: 5, height: 5)
                            Text("ON AIR")
                                .font(.system(size: 8.5, weight: .heavy, design: .monospaced))
                                .foregroundStyle(Color(red: 1.0, green: 0.48, blue: 0.38))
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color(red: 0.96, green: 0.30, blue: 0.22).opacity(0.18), in: Capsule())
                    } else {
                        Text(isLocked ? tunedChannel.title : "调频中")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(isLocked ? tunedChannel.accent : Color.white.opacity(0.45))
                    }
                }
                .padding(.horizontal, 10)

                // 下排：精密刻度尺 + 5 频点 + 红针
                GeometryReader { geo in
                    let w = geo.size.width
                    let h = geo.size.height
                    let pad: CGFloat = 10
                    let span = max(1, w - pad * 2)
                    let norm = CGFloat((frequency - BojiFMChannel.minFrequency) / (BojiFMChannel.maxFrequency - BojiFMChannel.minFrequency))
                    let needleX = pad + min(1, max(0, norm)) * span

                    ZStack(alignment: .leading) {
                        Canvas { ctx, sz in
                            let tickCount = 42
                            for i in 0...tickCount {
                                let t = CGFloat(i) / CGFloat(tickCount)
                                let x = pad + t * span
                                let major = i % 7 == 0
                                let tickH: CGFloat = major ? 8 : 4.5
                                let rect = CGRect(x: x - 0.5, y: sz.height - tickH - 1, width: major ? 1.2 : 0.8, height: tickH)
                                ctx.fill(Path(rect), with: .color(Color.white.opacity(major ? 0.38 : 0.16)))
                            }
                            // 5 个电台频点标记
                            for ch in BojiFMChannel.allCases {
                                let cn = CGFloat((ch.frequency - BojiFMChannel.minFrequency) / (BojiFMChannel.maxFrequency - BojiFMChannel.minFrequency))
                                let cx = pad + cn * span
                                let selected = isLocked && ch == tunedChannel
                                let dotR: CGFloat = selected ? 3.2 : 2.1
                                let dotRect = CGRect(x: cx - dotR, y: 2.5 - dotR + 2, width: dotR * 2, height: dotR * 2)
                                ctx.fill(Path(ellipseIn: dotRect), with: .color(selected ? ch.accent : Color.white.opacity(0.35)))
                            }
                        }

                        // 红色调频指针
                        Capsule()
                            .fill(Color(red: 0.94, green: 0.30, blue: 0.22))
                            .frame(width: 2.2, height: h - 1)
                            .shadow(color: Color(red: 0.94, green: 0.30, blue: 0.22).opacity(0.75), radius: 3)
                            .position(x: needleX, y: h / 2)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { location in
                        let frac = Double(min(1, max(0, (location.x - pad) / span)))
                        let targetFreq = BojiFMChannel.minFrequency + frac * (BojiFMChannel.maxFrequency - BojiFMChannel.minFrequency)
                        snap(to: BojiFMChannel.nearest(to: targetFreq))
                    }
                }
                .frame(height: compact ? 16 : 20)
            }
            .padding(.vertical, 5)
        }
        .frame(width: width, height: windowH)
    }

    // MARK: 左侧 VFD / OLED 频道信息屏

    private var channelReadoutPanel: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(red: 0.085, green: 0.092, blue: 0.106))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.07), lineWidth: 0.8)
                }

            if !isLocked {
                scanningStaticView
            } else {
                Group {
                    switch tunedChannel {
                    case .sleep: sleepChannelView
                    case .weight: weightChannelView
                    case .energy: energyChannelView
                    case .strength: strengthChannelView
                    case .ai: aiChannelView
                    }
                }
                .id(tunedChannel)
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.16), value: tunedChannel)
        .animation(.easeOut(duration: 0.12), value: isLocked)
    }

    private var scanningStaticView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                ForEach(0..<14, id: \.self) { i in
                    let h = CGFloat(6 + ((Int(frequency * 17) + i * 13) % 18))
                    Capsule()
                        .fill(Color.white.opacity(0.22))
                        .frame(width: 3, height: h)
                }
            }
            .frame(height: 26, alignment: .center)
            Spacer(minLength: 2)
            Text(String(format: "%.1f MHz", frequency))
                .font(.system(size: 19, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(Color.white.opacity(0.65))
            Text("继续拧动旋钮锁定频段")
                .font(.system(size: 10.5))
                .foregroundStyle(Color.white.opacity(0.38))
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // 88.5 睡眠与恢复
    private var sleepChannelView: some View {
        let score = snapshot.bodyRecoveryScore
        let sleepText = snapshot.sleepHours.map { String(format: "%.1f h", $0) }
        let heroText = sleepText ?? (score.map { "\($0) 分" } ?? "待同步")
        let level = min(1.0, max(0.08, Double(score ?? (snapshot.sleepHours.map { Int(min(99, $0 / 8.0 * 90)) } ?? 40)) / 100.0))

        return VStack(alignment: .leading, spacing: compact ? 5 : 7) {
            HStack(alignment: .firstTextBaseline) {
                Text(heroText)
                    .font(.system(size: compact ? 22 : 25, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 4)
                if let score {
                    Text("恢复 \(score)")
                        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(BojiFMChannel.sleep.accent)
                }
            }

            // 信号强度恢复条
            HStack(spacing: 3) {
                let bars = 12
                let lit = Int((level * Double(bars)).rounded())
                ForEach(0..<bars, id: \.self) { i in
                    Capsule()
                        .fill(i < lit ? BojiFMChannel.sleep.accent : Color.white.opacity(0.12))
                        .frame(height: 4.5)
                }
            }

            HStack(spacing: 8) {
                if let hrv = snapshot.hrvMS {
                    fmMicroTag("HRV", "\(Int(hrv.rounded()))ms")
                }
                if let rhr = snapshot.restingHR {
                    fmMicroTag("静息", "\(rhr)")
                }
                if let steps = snapshot.steps, steps > 0 {
                    fmMicroTag("步数", steps >= 1000 ? String(format: "%.1fk", Double(steps) / 1000.0) : "\(steps)")
                }
                if snapshot.hrvMS == nil && snapshot.restingHR == nil && (snapshot.steps ?? 0) == 0 {
                    Text("开启 Apple 健康查看恢复信号")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.white.opacity(0.45))
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 2)
            HStack {
                Spacer()
                fmActionButton("看身体", tint: BojiFMChannel.sleep.accent, action: onOpenBodyRecords)
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // 93.2 体重均线（支持原地 0.1kg 微调并一键保存）
    private var weightChannelView: some View {
        let baseWeight = snapshot.weightKG ?? 65.0
        let shownWeight = draftWeightKG ?? snapshot.weightKG
        let isEditing = draftWeightKG != nil

        return VStack(alignment: .leading, spacing: compact ? 5 : 7) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(shownWeight.map { String(format: "%.1f", $0) } ?? "—")
                    .font(.system(size: compact ? 22 : 25, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                Text("kg")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.5))
                Spacer(minLength: 2)
                if weightSavedFlash {
                    Text("已记下")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color(red: 0.30, green: 0.88, blue: 0.56))
                } else if !snapshot.weightDeltaLabel.isEmpty {
                    Text(snapshot.weightDeltaLabel)
                        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(BojiFMChannel.weight.accent)
                }
            }

            // 14 天体重趋势折线
            weightSparkline(values: snapshot.recentWeights, accent: BojiFMChannel.weight.accent)
                .frame(height: compact ? 24 : 30)

            Spacer(minLength: 2)
            HStack(spacing: 6) {
                // 原地 0.1kg 微调按钮
                Button {
                    BojiHaptics.tick()
                    let cur = draftWeightKG ?? baseWeight
                    draftWeightKG = max(25, ((cur - 0.1) * 10).rounded() / 10)
                } label: {
                    Image(systemName: "minus")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: 24, height: 24)
                        .background(Color.white.opacity(0.11), in: Circle())
                }
                .buttonStyle(.plain)

                Button {
                    BojiHaptics.tick()
                    let cur = draftWeightKG ?? baseWeight
                    draftWeightKG = min(300, ((cur + 0.1) * 10).rounded() / 10)
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: 24, height: 24)
                        .background(Color.white.opacity(0.11), in: Circle())
                }
                .buttonStyle(.plain)

                Spacer(minLength: 4)
                if isEditing, let val = draftWeightKG {
                    fmActionButton(String(format: "存 %.1f", val), tint: Color(red: 0.22, green: 0.78, blue: 0.48), prominent: true) {
                        BojiHaptics.success()
                        onSaveWeight(val)
                        draftWeightKG = nil
                        weightSavedFlash = true
                        Task { @MainActor in
                            try? await Task.sleep(for: .seconds(1.5))
                            weightSavedFlash = false
                        }
                    }
                } else {
                    fmActionButton("记体重", tint: BojiFMChannel.weight.accent, action: onOpenBody)
                }
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // 98.6 热量账本
    private var energyChannelView: some View {
        let budget = max(1, snapshot.calorieTarget)
        let intake = max(0, snapshot.calories)
        let diff = budget - intake
        let over = diff < 0
        let accent = over ? Color(red: 0.94, green: 0.42, blue: 0.36) : BojiFMChannel.energy.accent
        let headline: String = {
            if intake <= 0 { return "余 \(Int(budget.rounded()))" }
            return over ? "超 \(Int(abs(diff).rounded()))" : "余 \(Int(diff.rounded()))"
        }()
        let calProgress = min(1, intake / budget)
        let proteinText: String = {
            let p = Int(snapshot.protein.rounded())
            let pt = Int(snapshot.proteinTarget.rounded())
            return pt > 0 ? "蛋白 \(p)/\(pt)g" : "蛋白 \(p)g"
        }()

        return VStack(alignment: .leading, spacing: compact ? 5 : 7) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(headline)
                    .font(.system(size: compact ? 22 : 25, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                Text("kcal")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.5))
                Spacer(minLength: 4)
                Text("\(snapshot.meals.count) 餐")
                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(accent)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.12))
                    Capsule().fill(accent)
                        .frame(width: max(calProgress > 0 ? 6 : 0, geo.size.width * calProgress))
                }
            }
            .frame(height: 5)

            Text(proteinText)
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(Color.white.opacity(0.68))

            Spacer(minLength: 2)
            HStack {
                Spacer()
                fmActionButton("记一餐", tint: accent, action: onQuickMeal)
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // 103.5 力量频段
    private var strengthChannelView: some View {
        let daysLabel = ["一", "二", "三", "四", "五", "六", "日"]
        let volText: String = {
            let v = snapshot.weekVolumeKG
            if v >= 1000 { return String(format: "%.1f 吨", v / 1000.0) }
            if v > 0 { return "\(Int(v.rounded())) kg" }
            return "本周待开练"
        }()

        return VStack(alignment: .leading, spacing: compact ? 5 : 7) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("\(snapshot.weekTrainedDays)/\(max(1, snapshot.weekTargetDays))")
                    .font(.system(size: compact ? 22 : 25, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                Text("本周")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.5))
                Spacer(minLength: 4)
                Text(volText)
                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(BojiFMChannel.strength.accent)
            }

            // 周一到周日 7 颗 LED 出勤灯
            HStack(spacing: 0) {
                ForEach(0..<7, id: \.self) { idx in
                    let done = idx < snapshot.weekFlags.count && snapshot.weekFlags[idx]
                    let isToday = idx == snapshot.todayWeekdayIndex
                    VStack(spacing: 3) {
                        Circle()
                            .fill(done ? BojiFMChannel.strength.accent : Color.white.opacity(0.14))
                            .frame(width: 7, height: 7)
                            .overlay {
                                if isToday {
                                    Circle().stroke(Color.white.opacity(0.85), lineWidth: 1.2).padding(-2)
                                }
                            }
                            .shadow(color: done ? BojiFMChannel.strength.accent.opacity(0.6) : .clear, radius: 3)
                        Text(daysLabel[idx])
                            .font(.system(size: 8.5, weight: isToday ? .bold : .medium))
                            .foregroundStyle(isToday ? .white : Color.white.opacity(0.45))
                    }
                    .frame(maxWidth: .infinity)
                }
            }

            Spacer(minLength: 2)
            HStack {
                Text(snapshot.setsTotal > 0 ? "今日 \(snapshot.setsDone)/\(snapshot.setsTotal) 组" : "今日休息")
                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(Color.white.opacity(0.55))
                Spacer()
                fmActionButton(snapshot.inWorkout ? "继续练" : "去训练", tint: BojiFMChannel.strength.accent, action: onOpenTraining)
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // 108.0 CLUB AI 语音播报简报
    private var aiChannelView: some View {
        let quote = !snapshot.aiHeadline.isEmpty
            ? snapshot.aiHeadline
            : (!snapshot.aiSummary.isEmpty ? snapshot.aiSummary : "点击 ON AIR，收听薄肌电台为你播报今日训练与恢复简报。")

        return VStack(alignment: .leading, spacing: compact ? 5 : 7) {
            TimelineView(.animation(minimumInterval: 1.0 / 24, paused: !announcer.isSpeaking || !active || reduceMotion)) { ctx in
                let t = ctx.date.timeIntervalSinceReferenceDate
                HStack(spacing: 3) {
                    ForEach(0..<14, id: \.self) { i in
                        let wave = announcer.isSpeaking
                            ? (0.3 + 0.7 * abs(sin(t * 5.2 + Double(i) * 0.65)))
                            : 0.22
                        Capsule()
                            .fill(announcer.isSpeaking ? BojiFMChannel.ai.accent : Color.white.opacity(0.20))
                            .frame(width: 3, height: max(3, CGFloat(wave) * 16))
                    }
                    Spacer()
                }
                .frame(height: 16)
            }

            Text(quote)
                .font(.system(size: compact ? 11.5 : 12.5, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.90))
                .lineLimit(compact ? 2 : 3)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 2)
            HStack(spacing: 6) {
                fmActionButton(
                    announcer.isSpeaking ? "停止" : "ON AIR",
                    tint: BojiFMChannel.ai.accent,
                    prominent: announcer.isSpeaking
                ) {
                    BojiHaptics.latch()
                    let script = snapshot.aiBroadcastScript.isEmpty ? quote : snapshot.aiBroadcastScript
                    announcer.toggle(script: script)
                }
                Spacer(minLength: 2)
                fmActionButton("看日报", tint: Color.white.opacity(0.75), action: onOpenTodayReport)
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: 右侧滚花金属大旋钮 + 扬声器点阵孔

    private func rightHardwareColumn(compact: Bool) -> some View {
        let knobSize: CGFloat = compact ? 64 : 74
        return VStack(spacing: compact ? 8 : 12) {
            BojiRadioKnob(
                size: knobSize,
                angle: knobAngle,
                accent: isLocked ? tunedChannel.accent : Color.white.opacity(0.5),
                onRotateDelta: { degDelta in
                    isTuning = true
                    knobAngle += degDelta
                    // 每转 180° 扫过全部 5 个频段（21.5 MHz）
                    let freqDelta = degDelta * 0.115
                    let nextFreq = min(BojiFMChannel.maxFrequency, max(BojiFMChannel.minFrequency, frequency + freqDelta))
                    frequency = nextFreq
                    if abs(nextFreq - lastTickFreq) >= 0.45 {
                        lastTickFreq = nextFreq
                        BojiHaptics.tick()
                    }
                },
                onRelease: {
                    isTuning = false
                    snap(to: BojiFMChannel.nearest(to: frequency))
                },
                onTap: {
                    snap(to: tunedChannel.next())
                }
            )

            // Dieter Rams 穿孔扬声器网
            speakerGrille
                .frame(maxWidth: .infinity)
        }
        .frame(maxHeight: .infinity, alignment: .center)
    }

    private var speakerGrille: some View {
        ZStack {
            if announcer.isSpeaking {
                Capsule()
                    .fill(BojiFMChannel.ai.accent.opacity(0.22))
                    .blur(radius: 6)
                    .frame(height: 18)
            }
            VStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { _ in
                    HStack(spacing: 5) {
                        ForEach(0..<6, id: \.self) { _ in
                            Circle()
                                .fill(Color.black.opacity(scheme == .dark ? 0.65 : 0.28))
                                .frame(width: 3.4, height: 3.4)
                        }
                    }
                }
            }
        }
        .padding(.vertical, 2)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: 子组件与调频吸附

    private func snap(to channel: BojiFMChannel) {
        BojiHaptics.latch()
        savedChannelRaw = channel.rawValue
        draftWeightKG = nil
        if channel != .ai && announcer.isSpeaking {
            announcer.stop()
        }
        withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.78)) {
            frequency = channel.frequency
            knobAngle = Double(channel.rawValue) * 48
        }
        lastTickFreq = channel.frequency
    }

    private func fmMicroTag(_ key: String, _ val: String) -> some View {
        HStack(spacing: 3) {
            Text(key)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.45))
            Text(val)
                .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(Color.white.opacity(0.88))
        }
    }

    private func fmActionButton(_ title: String, tint: Color, prominent: Bool = false, action: @escaping () -> Void) -> some View {
        Button {
            BojiHaptics.tick()
            action()
        } label: {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(prominent ? Color.white : tint)
                .padding(.horizontal, 9)
                .frame(height: 24)
                .background(
                    prominent ? tint : tint.opacity(0.16),
                    in: Capsule()
                )
                .overlay {
                    Capsule().strokeBorder(tint.opacity(prominent ? 0 : 0.35), lineWidth: 0.6)
                }
        }
        .buttonStyle(.bojiTap)
    }

    private func weightSparkline(values: [Double], accent: Color) -> some View {
        Canvas { ctx, sz in
            guard values.count >= 2 else {
                let y = sz.height * 0.55
                var line = Path()
                line.move(to: CGPoint(x: 2, y: y))
                line.addLine(to: CGPoint(x: sz.width - 2, y: y))
                ctx.stroke(line, with: .color(Color.white.opacity(0.16)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                return
            }
            let minV = (values.min() ?? 0) - 0.3
            let maxV = (values.max() ?? 1) + 0.3
            let range = max(0.6, maxV - minV)
            let pts: [CGPoint] = values.enumerated().map { idx, v in
                let x = 3 + (sz.width - 6) * CGFloat(idx) / CGFloat(max(1, values.count - 1))
                let y = sz.height - 4 - (sz.height - 8) * CGFloat((v - minV) / range)
                return CGPoint(x: x, y: y)
            }
            var path = Path()
            for (i, pt) in pts.enumerated() {
                if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
            }
            ctx.stroke(path, with: .color(accent.opacity(0.85)), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
            if let last = pts.last {
                let dot = CGRect(x: last.x - 3, y: last.y - 3, width: 6, height: 6)
                ctx.fill(Path(ellipseIn: dot), with: .color(accent))
            }
        }
    }
}

/// 精密滚花金属旋钮：支持圆周拧动或拇指顺滑滚拨，轻点切换下一频道。
private struct BojiRadioKnob: View {
    let size: CGFloat
    let angle: Double
    let accent: Color
    let onRotateDelta: (Double) -> Void
    let onRelease: () -> Void
    let onTap: () -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var lastDragAngle: Double? = nil
    @State private var lastTranslationY: CGFloat = 0

    var body: some View {
        ZStack {
            // 外圈滚花刻槽
            Canvas { ctx, sz in
                let c = CGPoint(x: sz.width / 2, y: sz.height / 2)
                let outerR = sz.width / 2
                let innerR = outerR - 4.5
                let ticks = 36
                for i in 0..<ticks {
                    let a = Double(i) * (2 * .pi / Double(ticks)) + angle * .pi / 180
                    var p = Path()
                    p.move(to: CGPoint(x: c.x + CGFloat(cos(a)) * innerR, y: c.y + CGFloat(sin(a)) * innerR))
                    p.addLine(to: CGPoint(x: c.x + CGFloat(cos(a)) * outerR, y: c.y + CGFloat(sin(a)) * outerR))
                    ctx.stroke(p, with: .color(Color.primary.opacity(scheme == .dark ? 0.25 : 0.20)), lineWidth: 1.1)
                }
            }
            .frame(width: size + 8, height: size + 8)

            // 金属旋钮本体
            Circle()
                .fill(
                    LinearGradient(
                        colors: scheme == .dark
                            ? [Color(white: 0.34), Color(white: 0.16)]
                            : [Color(white: 0.96), Color(white: 0.76)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: size, height: size)
                .overlay {
                    Circle()
                        .strokeBorder(Color.white.opacity(scheme == .dark ? 0.18 : 0.85), lineWidth: 1)
                }
                .shadow(color: .black.opacity(scheme == .dark ? 0.55 : 0.24), radius: 7, x: 0, y: 4)

            // 内圈拉丝帽与旋转指窝
            Circle()
                .fill(
                    AngularGradient(
                        colors: scheme == .dark
                            ? [Color(white: 0.26), Color(white: 0.36), Color(white: 0.22), Color(white: 0.34), Color(white: 0.26)]
                            : [Color(white: 0.88), Color(white: 0.97), Color(white: 0.80), Color(white: 0.94), Color(white: 0.88)],
                        center: .center
                    )
                )
                .frame(width: size * 0.78, height: size * 0.78)
                .overlay(alignment: .top) {
                    Circle()
                        .fill(accent)
                        .frame(width: 6.5, height: 6.5)
                        .shadow(color: accent.opacity(0.6), radius: 2)
                        .padding(.top, 7)
                }
                .rotationEffect(.degrees(angle))
        }
        .frame(width: size + 10, height: size + 10)
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 2)
                .onChanged { value in
                    let center = CGPoint(x: (size + 10) / 2, y: (size + 10) / 2)
                    let dx = value.location.x - center.x
                    let dy = value.location.y - center.y
                    let dist = hypot(dx, dy)
                    if dist > 12 {
                        let currentAngle = atan2(Double(dy), Double(dx)) * 180 / .pi
                        if let prev = lastDragAngle {
                            var delta = currentAngle - prev
                            if delta > 180 { delta -= 360 }
                            if delta < -180 { delta += 360 }
                            onRotateDelta(delta)
                        }
                        lastDragAngle = currentAngle
                    } else {
                        let dyStep = value.translation.height - lastTranslationY
                        onRotateDelta(Double(-dyStep) * 1.4)
                    }
                    lastTranslationY = value.translation.height
                }
                .onEnded { _ in
                    lastDragAngle = nil
                    lastTranslationY = 0
                    onRelease()
                }
        )
        .simultaneousGesture(TapGesture().onEnded { onTap() })
        .accessibilityElement()
        .accessibilityLabel("调频旋钮")
        .accessibilityHint("轻点或旋转切换身体电台频道")
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - 舞台设置里的「首页舞台」

/// 舞台缩略图（约 108 × 190，首页上半屏的样子）。静态画法、不跑动画；「我的画面」显示用户自己的照片。
struct BojiStageThumbnail: View {
    let mode: BojiStageMode
    let palette: BojiThemePalette
    @ObservedObject private var canvas = BojiCanvasStore.shared
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack {
                background
                switch mode {
                case .vinyl:
                    vinyl(size: w * 0.78)
                        .position(x: w / 2, y: h * 0.42)
                case .locker:
                    BojiStageThumbArt.view(mode, w: w, h: h)
                case .recovery:
                    B180MuscleHeatMap(sets: ["胸": 6, "肩": 3, "背": 1], tint: palette.accent, showsBack: false, animated: false)
                        .frame(width: w * 0.55, height: h * 0.62)
                        .position(x: w / 2, y: h * 0.44)
                case .fridge:
                    fridge(w: w, h: h)
                case .canvas:
                    if let image = canvas.background {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: w, height: h)
                            .clipped()
                    } else {
                        VStack(spacing: 6) {
                            Image(systemName: "photo.badge.plus")
                                .font(.system(size: 22, weight: .regular))
                            Text("你的照片")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .foregroundStyle(BojiColor.textTertiary)
                    }
                }
                // 首页顶栏与标题的示意（两道细线）
                VStack(alignment: .leading, spacing: 0) {
                    Capsule().fill(BojiColor.textPrimary.opacity(0.35)).frame(width: w * 0.36, height: 3)
                        .padding(.top, 12)
                    Spacer()
                    Capsule().fill(BojiColor.textPrimary.opacity(0.55)).frame(width: w * 0.5, height: 5)
                        .padding(.bottom, h * 0.16)
                }
                .frame(width: w, height: h, alignment: .leading)
                .padding(.leading, 12)
                // 底部面板示意
                VStack {
                    Spacer()
                    UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: 0, bottomTrailingRadius: 0, topTrailingRadius: 12, style: .continuous)
                        .fill(.ultraThinMaterial)
                        .frame(height: h * 0.11)
                }
            }
            .frame(width: w, height: h)
        }
        .accessibilityHidden(true)
    }

    private var background: some View {
        LinearGradient(colors: [palette.stageTop, palette.stageBottom], startPoint: .top, endPoint: .bottom)
    }

    private func vinyl(size: CGFloat) -> some View {
        ZStack {
            Circle().fill(Color(white: 0.08))
            ForEach(0..<6, id: \.self) { ring in
                Circle()
                    .stroke(Color.white.opacity(ring < 3 ? 0.30 : 0.10), lineWidth: 0.8)
                    .padding(size * (0.08 + CGFloat(ring) * 0.055))
            }
            Circle().fill(palette.accent).frame(width: size * 0.3, height: size * 0.3)
            Circle().fill(Color.black).frame(width: size * 0.04, height: size * 0.04)
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
    }

    private func fridge(w: CGFloat, h: CGFloat) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(scheme == .dark ? Color(white: 0.2) : Color(white: 0.94))
                .frame(width: w * 0.74, height: h * 0.6)
            RoundedRectangle(cornerRadius: 3).fill(Color.white).frame(width: w * 0.3, height: w * 0.34)
                .shadow(color: .black.opacity(0.15), radius: 2, y: 1)
                .rotationEffect(.degrees(-6))
                .offset(x: -w * 0.12, y: -h * 0.08)
            Circle().fill(Color.orange.opacity(0.85)).frame(width: w * 0.2)
                .offset(x: w * 0.15, y: -h * 0.12)
            Circle().fill(BojiColor.emerald.opacity(0.85)).frame(width: w * 0.16)
                .offset(x: w * 0.1, y: h * 0.06)
            HStack(spacing: 2) {
                ForEach(["6", "8", ".", "2"], id: \.self) { ch in
                    Text(ch).font(.system(size: 9, weight: .heavy)).foregroundStyle(palette.accent)
                }
            }
            .offset(y: h * 0.2)
        }
        .position(x: w / 2, y: h * 0.44)
    }

    private func radio(w: CGFloat, h: CGFloat) -> some View {
        let rw = w * 0.80
        let rh = rw * 0.72
        return ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(scheme == .dark ? Color(white: 0.16) : Color(red: 0.91, green: 0.905, blue: 0.89))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.6)
                }
                .shadow(color: .black.opacity(0.16), radius: 5, y: 3)
            VStack(spacing: 5) {
                // 顶部模拟频段窗
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color(white: 0.08))
                    Rectangle()
                        .fill(Color(red: 0.94, green: 0.30, blue: 0.22))
                        .frame(width: 1.5, height: 10)
                        .offset(x: rw * 0.36)
                }
                .frame(height: 12)
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Color(white: 0.10))
                    Circle()
                        .fill(scheme == .dark ? Color(white: 0.30) : Color(white: 0.80))
                        .frame(width: rw * 0.26, height: rw * 0.26)
                        .overlay(alignment: .top) {
                            Circle()
                                .fill(Color(red: 0.94, green: 0.30, blue: 0.22))
                                .frame(width: 3, height: 3)
                                .padding(.top, 3)
                        }
                }
            }
            .padding(6)
        }
        .frame(width: rw, height: rh)
        .position(x: w / 2, y: h * 0.44)
    }
}

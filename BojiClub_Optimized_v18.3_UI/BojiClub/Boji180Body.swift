import SwiftUI
import UIKit
import Charts
import HealthKit

// BUILD180 · Body：记录—身体 Tab 新增的五张卡片
//   body_recovery 今日恢复度（HRV / 静息心率对比个人 30 天基线 + 昨夜睡眠，估算 0–100）
//   body_sleep    睡眠（分期时间线 + 近 7 晚作息规律度）
//   body_rings    活动圆环（HKActivitySummary，只读）
//   body_cardio   心肺适能（VO₂max 长期趋势）
//   body_more     更多指标（呼吸频率 / 血氧 / 心率恢复 / 手腕温度 / 站立 / 步行心率 / 日照）
// 数据全部来自 `HealthDataService.b180Insights(endingOn:)`（HealthData.swift 末尾），只在本机展示。
// 没有数据的卡片整张不渲染（返回空），不占位。

// MARK: - 数据模型

struct B180DayValue: Equatable, Identifiable {
    let date: Date
    let value: Double
    var id: Date { date }
}

struct B180SleepSegment: Equatable, Identifiable {
    /// rawValue 同时是分期时间线里的行号：清醒在最上，深睡在最下（与「健康」App 一致）。
    enum Stage: Int, CaseIterable {
        case awake = 0, rem, core, deep

        init?(sleepValue: Int) {
            switch sleepValue {
            case HKCategoryValueSleepAnalysis.awake.rawValue: self = .awake
            case HKCategoryValueSleepAnalysis.asleepREM.rawValue: self = .rem
            case HKCategoryValueSleepAnalysis.asleepCore.rawValue,
                 HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue: self = .core
            case HKCategoryValueSleepAnalysis.asleepDeep.rawValue: self = .deep
            default: return nil
            }
        }

        var title: String {
            switch self {
            case .awake: return "清醒"
            case .rem: return "快速眼动"
            case .core: return "核心"
            case .deep: return "深度"
            }
        }

        var color: Color {
            switch self {
            case .awake: return B180BodyPalette.sleepAwake
            case .rem: return B180BodyPalette.sleepREM
            case .core: return B180BodyPalette.sleepCore
            case .deep: return B180BodyPalette.sleepDeep
            }
        }
    }

    let stage: Stage
    let start: Date
    let end: Date
    var id: String { "\(stage.rawValue)-\(start.timeIntervalSince1970)" }

    static func minutes(_ segments: [B180SleepSegment], stage: Stage) -> Double {
        // v28: Merge overlapping intervals before summing so multi-source HealthKit samples never double-count.
        let filtered = segments
            .filter { $0.stage == stage && $0.end > $0.start }
            .sorted { $0.start < $1.start }
        var merged: [(start: Date, end: Date)] = []
        for seg in filtered {
            if let last = merged.last, seg.start <= last.end {
                merged[merged.count - 1].end = max(last.end, seg.end)
            } else {
                merged.append((seg.start, seg.end))
            }
        }
        return merged.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) } / 60
    }
}

struct B180SleepNight: Equatable, Identifiable {
    /// 醒来那天的 0 点。
    let date: Date
    let start: Date
    let end: Date
    let asleepHours: Double
    var id: Date { date }
}

struct B180ActivityRings: Equatable, Identifiable {
    let date: Date
    let move: Double
    let moveGoal: Double
    /// true = 活动环按「活动时间（分钟）」计（Apple Watch 的儿童 / 轮椅模式），否则按千卡。
    let moveInMinutes: Bool
    let exercise: Double
    let exerciseGoal: Double
    let stand: Double
    let standGoal: Double
    var id: Date { date }

    var moveProgress: Double { moveGoal > 0 ? move / moveGoal : 0 }
    var exerciseProgress: Double { exerciseGoal > 0 ? exercise / exerciseGoal : 0 }
    var standProgress: Double { standGoal > 0 ? stand / standGoal : 0 }
}

enum B180ExtraMetric: String, CaseIterable {
    case respiratory, oxygen, hrRecovery, wristTemperature, standTime, walkingHeartRate, daylight

    var title: String {
        switch self {
        case .respiratory: return "呼吸频率"
        case .oxygen: return "血氧"
        case .hrRecovery: return "心率恢复"
        case .wristTemperature: return "睡眠手腕温度"
        case .standTime: return "站立时间"
        case .walkingHeartRate: return "步行平均心率"
        case .daylight: return "日照时间"
        }
    }

    var symbol: String {
        switch self {
        case .respiratory: return "lungs.fill"
        case .oxygen: return "drop.fill"
        case .hrRecovery: return "heart.circle.fill"
        case .wristTemperature: return "thermometer.medium"
        case .standTime: return "figure.stand"
        case .walkingHeartRate: return "figure.walk"
        case .daylight: return "sun.max.fill"
        }
    }

    var unit: String {
        switch self {
        case .respiratory: return "次/分"
        case .oxygen: return "%"
        case .hrRecovery: return "次/分"
        case .wristTemperature: return "°C"
        case .standTime: return "分钟"
        case .walkingHeartRate: return "次/分"
        case .daylight: return "分钟"
        }
    }

    var tint: Color {
        switch self {
        case .respiratory: return B180BodyPalette.teal
        case .oxygen: return B180BodyPalette.coral
        case .hrRecovery: return B180BodyPalette.coral
        case .wristTemperature: return B180BodyPalette.amber
        case .standTime: return B180BodyPalette.stand
        case .walkingHeartRate: return B180BodyPalette.coral
        case .daylight: return B180BodyPalette.amber
        }
    }

    /// 点一下小格翻面看到的解释。
    var explanation: String {
        switch self {
        case .respiratory: return "睡眠时每分钟呼吸次数。长期稳定为好，连续偏高可能是疲劳或身体不适的信号。"
        case .oxygen: return "血液中氧气的饱和程度，多数人在 95% 以上。偶尔一次偏低不必在意。"
        case .hrRecovery: return "运动结束后 1 分钟心率下降了多少，降得越多说明心肺恢复能力越好。"
        case .wristTemperature: return "与你个人基线相比的夜间手腕温度变化。睡眠、饮酒、生病都会让它波动。"
        case .standTime: return "今天站立与走动的累计时间。久坐超过 1 小时，起身活动几分钟就很好。"
        case .walkingHeartRate: return "日常步行时的平均心率。同样的步速下心率越低，说明有氧基础越好。"
        case .daylight: return "在户外光照下的累计时间。白天多晒太阳有助于稳定作息、改善睡眠。"
        }
    }

    func format(_ value: Double) -> String {
        switch self {
        case .respiratory: return String(format: "%.1f", value)
        case .wristTemperature: return String(format: "%+.1f", value)
        default: return String(format: "%.0f", value)
        }
    }

    /// 累计型（站立、日照）：最后一点是「今天到目前为止」。
    var isCumulative: Bool { self == .standTime || self == .daylight }
}

struct B180BodyInsights: Equatable {
    var date: Date
    var loaded = false
    /// 本机不支持 / 未登录 / 健康存储不可用：整组新卡片都不显示（区别于「还在加载」）。
    var unavailable = false
    var hrvDaily: [B180DayValue] = []
    var rhrDaily: [B180DayValue] = []
    var lastNightHRV: Double?
    var sleepNights: [B180SleepNight] = []
    var lastNight: B180SleepNight?
    var sleepSegments: [B180SleepSegment] = []
    var ringsWeek: [B180ActivityRings] = []
    var vo2History: [B180DayValue] = []
    var extras: [String: [B180DayValue]] = [:]

    init(date: Date) { self.date = date }
}

// MARK: - 恢复度估算

struct B180Recovery: Equatable {
    enum Status: Equatable {
        case score(Int)
        /// 个人基线不够 7 晚：还差几晚。
        case needsNights(Int)
        /// 有基线，但今天还没有夜间 HRV。
        case awaitingToday
    }

    static let requiredNights = 7

    var state: Status = .awaitingToday
    var hrvToday: Double?
    var hrvBaseline: Double?
    var rhrToday: Double?
    var rhrBaseline: Double?
    var sleepHours: Double?

    var score: Int? {
        if case .score(let value) = state { return value }
        return nil
    }

    /// 算法（只用于个人纵向对比，不和他人比较）：
    /// 1. HRV 取对数后与近 30 天个人基线做 z 分数（HRV 右偏，取对数更稳），权重 0.55；
    /// 2. 静息心率与基线的 z 分数取反（越低越好），权重 0.30；
    /// 3. 昨夜睡眠时长相对 7 小时的偏离，权重 0.15；
    /// 缺哪项就把剩余权重重新归一，再经 logistic 映射到 1–99（基线水平 ≈ 62）。
    static func compute(_ insights: B180BodyInsights) -> B180Recovery {
        let cal = ClubDates.calendar
        let dayStart = cal.startOfDay(for: insights.date)
        let hrvBase = insights.hrvDaily.filter { $0.date < dayStart }.suffix(30).map(\.value)
        let rhrBase = insights.rhrDaily.filter { $0.date < dayStart }.suffix(30).map(\.value)
        let night = insights.lastNight.flatMap { cal.isDate($0.date, inSameDayAs: dayStart) ? $0 : nil }
        let hrvDailyToday = insights.hrvDaily.first { cal.isDate($0.date, inSameDayAs: dayStart) }?.value
        let hrvNow = (night != nil ? insights.lastNightHRV : nil) ?? hrvDailyToday
        let rhrNow = insights.rhrDaily.first { cal.isDate($0.date, inSameDayAs: dayStart) }?.value

        var result = B180Recovery()
        result.hrvToday = hrvNow
        result.hrvBaseline = hrvBase.isEmpty ? nil : hrvBase.reduce(0, +) / Double(hrvBase.count)
        result.rhrToday = rhrNow
        result.rhrBaseline = rhrBase.isEmpty ? nil : rhrBase.reduce(0, +) / Double(rhrBase.count)
        result.sleepHours = night?.asleepHours

        guard hrvBase.count >= requiredNights else {
            result.state = .needsNights(requiredNights - hrvBase.count)
            return result
        }
        guard let hrvValue = hrvNow, hrvValue > 0 else {
            result.state = .awaitingToday
            return result
        }

        let logs = hrvBase.map { log(max($0, 1)) }
        let logMean = logs.reduce(0, +) / Double(logs.count)
        let logSD = max(0.08, sqrt(logs.map { ($0 - logMean) * ($0 - logMean) }.reduce(0, +) / Double(logs.count)))
        let hrvZ = max(-3, min(3, (log(max(hrvValue, 1)) - logMean) / logSD))
        var weighted = 0.55 * hrvZ
        var weights = 0.55

        if let rhrValue = rhrNow, rhrBase.count >= 5 {
            let mean = rhrBase.reduce(0, +) / Double(rhrBase.count)
            let sd = max(1.5, sqrt(rhrBase.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(rhrBase.count)))
            let z = max(-3, min(3, (rhrValue - mean) / sd))
            weighted += 0.30 * (-z)
            weights += 0.30
        }
        if let hours = night?.asleepHours, hours > 0 {
            let z = max(-2, min(1.5, (hours - 7.0) / 1.0))
            weighted += 0.15 * z
            weights += 0.15
        }

        let z = weighted / weights
        let raw = 100 / (1 + exp(-(z * 1.1 + 0.5)))
        result.state = .score(Int(max(1, min(99, raw.rounded()))))
        return result
    }
}

// MARK: - 数据仓库（身体 Tab 五张卡共用一份）

@MainActor
final class B180BodyInsightsStore: ObservableObject {
    static let shared = B180BodyInsightsStore()

    @Published private(set) var insights: B180BodyInsights?
    @Published private(set) var needsReadPrompt = false
    @Published private(set) var requesting = false

    private var inFlightKey: String?
    private var requestedKey: String?
    private var loadedAt: Date?
    private var loadedAccountID: Int?
    private var loadGeneration: Int = 0

    private init() {}

    /// v28: Clear cached HealthKit body insights on account switch or sign-out.
    func reset() {
        loadGeneration += 1
        insights = nil
        needsReadPrompt = false
        requesting = false
        inFlightKey = nil
        requestedKey = nil
        loadedAt = nil
        loadedAccountID = nil
    }

    func insights(for date: Date) -> B180BodyInsights? {
        guard let insights, insights.loaded, ClubDates.key(insights.date) == ClubDates.key(date) else { return nil }
        return insights
    }

    /// 多张卡同时 `.task` 调用时只会真正拉一次；同一天 90 秒内不重复拉。
    func load(health: HealthDataService, date: Date, force: Bool = false) async {
        let key = ClubDates.key(date)
        let owner = health.currentAccountID
        guard health.enabled else {
            insights = nil
            needsReadPrompt = false
            return
        }
        if !force, loadedAccountID == owner, let current = insights, ClubDates.key(current.date) == key,
           let loadedAt, Date().timeIntervalSince(loadedAt) < 90 { return }
        if inFlightKey == key, loadedAccountID == owner, !force { return }
        loadGeneration += 1
        let ticket = loadGeneration
        inFlightKey = key
        requestedKey = key
        defer { if inFlightKey == key && loadGeneration == ticket { inFlightKey = nil } }

        let prompt = await health.b180NeedsReadPrompt()
        let fresh = await health.b180Insights(endingOn: date)
        // 拉取途中切到了别的日期或切换了账号：丢掉旧结果，免得卡片闪回上一天或串号。
        guard loadGeneration == ticket, requestedKey == key, health.currentAccountID == owner else { return }
        loadedAccountID = owner
        needsReadPrompt = prompt
        insights = fresh
        loadedAt = Date()
    }

    /// 老用户补弹一次授权（新增的活动圆环 / 站立 / 手腕温度 / 日照 / 步行心率）。
    func requestNewReadTypes(health: HealthDataService, date: Date) async {
        guard !requesting else { return }
        requesting = true
        _ = await health.repairReadAuthorization(on: date)
        requesting = false
        needsReadPrompt = false
        BojiHaptics.success()
        await load(health: health, date: date, force: true)
    }
}

// MARK: - 身体 Tab 接入（卡片 id、旧顺序迁移、是否有内容）

enum B180BodyCardID {
    static let recovery = "body_recovery"
    static let sleep = "body_sleep"
    static let rings = "body_rings"
    static let cardio = "body_cardio"
    static let more = "body_more"
    static let all: Set<String> = [recovery, sleep, rings, cardio, more]
}

extension BojiRecordsLayoutStore {
    /// 身体 Tab 的顺序合并：
    /// - 新用户直接用默认顺序（恢复度在最上）；
    /// - 老用户保留自己排过的顺序，去掉已下线的卡；新增的「今日恢复度」插到最前面，
    ///   其余新增卡片追加到末尾，任何一张都不会丢。
    static func b180ReconcileBody(saved: [String]?, defaults: [String]) -> [String] {
        guard let saved, !saved.isEmpty else { return defaults }
        var list: [String] = []
        for id in saved where defaults.contains(id) && !list.contains(id) { list.append(id) }
        if !list.contains(B180BodyCardID.recovery), defaults.contains(B180BodyCardID.recovery) {
            list.insert(B180BodyCardID.recovery, at: 0)
        }
        // BUILD183 #6 #8：拆出来的指标小卡插到原来「更多指标」的位置（没有就放在能量卡后面），
        // 其余没见过的新卡照旧追加到末尾。BUILD182 的「四张方卡合成一组」(body_b182_grid) 不在默认列表里，会被丢掉。
        let metricIDs = Set(B183BodyMetric.tileMetrics.map(\.cardID))
        var anchor: Int?
        if let moreIndex = saved.firstIndex(of: "body_more") {
            anchor = saved[..<moreIndex].filter { list.contains($0) }.count
        } else if let vitals = list.firstIndex(of: "body_vitals") {
            anchor = vitals + 1
        }
        if var insertAt = anchor {
            for id in defaults where metricIDs.contains(id) && !list.contains(id) {
                list.insert(id, at: min(insertAt, list.count))
                insertAt += 1
            }
        }
        for id in defaults where !list.contains(id) { list.append(id) }
        return list
    }
}

@MainActor
enum B180BodyCards {
    /// 新卡片在没有数据时整张不渲染；排列容器用它把空卡过滤掉，免得留下空位或拖拽时出现看不见的格子。
    /// 旧卡片一律返回 true（保持原有显示逻辑）。
    static func hasContent(_ id: String, date: Date, healthEnabled: Bool, health: HealthDataService? = nil) -> Bool {
        // BUILD183 #8：拆出来的指标小卡没有数据时整张不出现。
        if let metric = B183BodyMetric.tile(cardID: id) {
            guard healthEnabled, ClubDates.calendar.startOfDay(for: date) <= Date() else { return false }
            let insights = B180BodyInsightsStore.shared.insights(for: date)
            if metric == .exercise {
                guard let health else { return false }
                return B183MetricTile.reading(metric, date: date, insights: insights, health: health) != nil
            }
            guard let insights, !insights.unavailable, let health else { return false }
            return B183MetricTile.reading(metric, date: date, insights: insights, health: health) != nil
        }
        guard B180BodyCardID.all.contains(id) else { return true }
        // BUILD197-fix：用户在自定义卡片中开启「活动圆环」后始终展示（无权限/无数据时显示空环引导态），不再静默消失。
        if id == B180BodyCardID.rings { return ClubDates.calendar.startOfDay(for: date) <= Date() }
        guard healthEnabled, ClubDates.calendar.startOfDay(for: date) <= Date() else { return false }
        let loaded = B180BodyInsightsStore.shared.insights(for: date)
        // 恢复度卡在加载中也要占住第一位（显示骨架），只有确定本机不可用时才隐藏。
        if id == B180BodyCardID.recovery { return loaded?.unavailable != true }
        guard let insights = loaded, !insights.unavailable else { return false }
        switch id {
        case B180BodyCardID.sleep: return insights.lastNight != nil
        case B180BodyCardID.rings: return true
        case B180BodyCardID.cardio: return insights.vo2History.last != nil
        case B180BodyCardID.more: return !B180MoreMetricsCard.tiles(insights).isEmpty
        default: return true
        }
    }

    /// 「亮点」卡里的心肺适能 / 睡眠两行，在对应的独立大卡已经显示时不再重复出现。
    static func dedicatedCardShowing(_ id: String, date: Date, healthEnabled: Bool, hidden: Bool) -> Bool {
        !hidden && hasContent(id, date: date, healthEnabled: healthEnabled)
    }
}

// MARK: - 视觉基础

enum B180BodyPalette {
    static func adaptive(_ light: (Double, Double, Double), _ dark: (Double, Double, Double)) -> Color {
        Color(uiColor: UIColor { traits in
            let c = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: c.0 / 255, green: c.1 / 255, blue: c.2 / 255, alpha: 1)
        })
    }

    // 活动圆环：与 Apple Watch 同色相，浅色模式略压暗，白底上不刺眼。
    static let move = adaptive((236, 22, 78), (250, 17, 79))
    static let exercise = adaptive((92, 186, 18), (166, 255, 0))
    static let stand = adaptive((0, 168, 196), (0, 228, 245))

    // 睡眠分期：与「健康」App 同一套色相。
    static let sleepAwake = adaptive((250, 122, 92), (255, 140, 110))
    static let sleepREM = adaptive((58, 170, 238), (96, 192, 255))
    static let sleepCore = adaptive((38, 112, 228), (64, 134, 255))
    static let sleepDeep = adaptive((58, 52, 168), (112, 102, 232))

    static let coral = adaptive((222, 84, 72), (255, 112, 98))
    static let amber = adaptive((214, 140, 24), (246, 184, 74))
    static let teal = adaptive((18, 150, 150), (64, 210, 200))

    static func recoveryTint(_ score: Int?) -> Color {
        guard let score else { return BojiColor.textTertiary }
        if score >= 75 { return BojiColor.emerald }
        if score >= 50 { return amber }
        return coral
    }
}

/// 卡片内容直接稳态展示（避免切换 Tab 或数据刷新时整卡淡入闪烁）。
struct B180AppearModifier: ViewModifier {
    var delay: Double = 0

    func body(content: Content) -> some View {
        content
    }
}

extension View {
    func b180Appear(delay: Double = 0) -> some View { modifier(B180AppearModifier(delay: delay)) }
}

struct B180CardHeader<Trailing: View>: View {
    let title: String
    let symbol: String
    let tint: Color
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        BojiRecordCardHeader(title: title, symbol: symbol, tint: tint, trailing: trailing)
    }
}

extension B180CardHeader where Trailing == EmptyView {
    init(title: String, symbol: String, tint: Color) {
        self.init(title: title, symbol: symbol, tint: tint, trailing: { EmptyView() })
    }
}

struct B180DetailButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 2) {
                Text("详情")
                Image(systemName: "chevron.right").font(.caption2.weight(.bold))
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(BojiColor.textTertiary)
            .padding(.vertical, 6)
            .padding(.leading, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.bojiTap)
        .accessibilityLabel("查看详情")
    }
}

enum B180BodyFormat {
    static func hoursMinutes(_ minutes: Double) -> String {
        let m = max(0, Int(minutes.rounded()))
        if m >= 60 { return m % 60 == 0 ? "\(m / 60)小时" : "\(m / 60)小时\(m % 60)分" }
        return "\(m)分"
    }

    static func clock(_ date: Date) -> String { ClubDates.label(date, format: "HH:mm") }
}

/// 270° 弧形仪表（恢复度用），自带首次入场与数值平滑过渡动画。
struct B180ArcGauge: View {
    private static let revealKey = "records.body.arcGauge"

    var progress: Double
    var tint: Color
    var lineWidth: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.bojiPageRevealToken) private var revealToken
    @State private var appeared: Bool

    init(progress: Double, tint: Color, lineWidth: CGFloat = 12) {
        self.progress = progress
        self.tint = tint
        self.lineWidth = lineWidth
        _appeared = State(initialValue: BojiRecordsRevealSession.shared.hasRevealed(Self.revealKey))
    }

    private func triggerArc(replay: Bool) {
        guard !appeared else { return }
        if reduceMotion || revealToken < 0 {
            appeared = true
            return
        }
        guard revealToken > 0 else { return }
        if BojiRecordsRevealSession.shared.hasRevealed(Self.revealKey) {
            appeared = true
            return
        }
        BojiRecordsRevealSession.shared.markRevealed(Self.revealKey)
        withAnimation(.easeOut(duration: 0.42)) { appeared = true }
    }

    var body: some View {
        let target = max(0, min(1, progress))
        let shown = (appeared || reduceMotion || revealToken < 0) ? target : 0
        ZStack {
            Circle()
                .trim(from: 0, to: 0.75)
                .stroke(tint.opacity(0.15), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(135))
            Circle()
                .trim(from: 0, to: 0.75 * shown)
                .stroke(
                    AngularGradient(colors: [tint.opacity(0.55), tint], center: .center,
                                    startAngle: .degrees(0), endAngle: .degrees(270)),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(135))
                .animation(reduceMotion ? nil : .easeOut(duration: 0.34), value: target)
        }
        .padding(lineWidth / 2)
        .onAppear { triggerArc(replay: false) }
        .bojiOnChange(of: revealToken) { _, _ in triggerArc(replay: true) }
    }
}

// MARK: - 1. 今日恢复度

struct B180RecoveryCard: View {
    let date: Date
    var standaloneInSheet: Bool = false
    @EnvironmentObject private var health: HealthDataService
    @ObservedObject private var store = B180BodyInsightsStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shownScore: Double = 0
    @State private var expanded = false

    private var insights: B180BodyInsights? { store.insights(for: date) }
    private var recovery: B180Recovery? { insights.map(B180Recovery.compute) }
    private var isToday: Bool { ClubDates.calendar.isDateInToday(date) }

    var body: some View {
        Group {
            if health.enabled, insights?.unavailable != true, ClubDates.calendar.startOfDay(for: date) <= Date() {
                card
                    .b180Appear()
                    .onAppear { animateScore() }
                    .bojiOnChange(of: recovery?.score) { _, _ in animateScore() }
            } else if standaloneInSheet {
                BojiCard(padding: 18) {
                    VStack(alignment: .leading, spacing: 12) {
                        B180CardHeader(title: "今日恢复度", symbol: "bolt.heart.fill", tint: B180BodyPalette.recoveryTint(nil))
                        Text(health.enabled ? "正在读取 Apple 健康中的睡眠与 HRV 数据，佩戴 Apple Watch 睡眠几晚后会自动计算恢复度。" : "连接 Apple 健康并授权睡眠、心率变异性（HRV）与静息心率后，即可查看每日恢复度。")
                            .font(.subheadline)
                            .foregroundStyle(BojiColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if !health.enabled {
                            Button("连接 Apple 健康") {
                                Task {
                                    await health.connect(on: date)
                                    await store.load(health: health, date: date, force: true)
                                }
                            }
                            .buttonStyle(.bojiPrimary)
                        }
                    }
                }
            }
        }
        .task(id: ClubDates.key(date)) {
            if health.enabled { await store.load(health: health, date: date) }
        }
    }

    private func animateScore() {
        let target = Double(recovery?.score ?? 0)
        withAnimation(reduceMotion ? nil : .spring(response: 0.9, dampingFraction: 0.86)) { shownScore = target }
    }

    private var card: some View {
        let tint = B180BodyPalette.recoveryTint(recovery?.score)
        return BojiGlassCard(radius: 20, padding: 14) {
            B180CardHeader(title: isToday ? "今日恢复度" : "\(ClubDates.label(date)) 恢复度",
                           symbol: "bolt.heart.fill", tint: tint) {
                if recovery?.score != nil {
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(BojiColor.textTertiary)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                        .accessibilityHidden(true)
                }
            }

            HStack(alignment: .center, spacing: 18) {
                gauge(tint: tint)
                    .frame(width: 118, height: 118)
                statusColumn
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                guard recovery?.score != nil else { return }
                BojiHaptics.tick()
                withAnimation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.84)) { expanded.toggle() }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(recovery?.score != nil ? .isButton : [])
            .accessibilityHint(recovery?.score != nil ? (expanded ? "收起近 14 天趋势" : "展开近 14 天趋势") : "")

            if expanded, let insights, recovery?.score != nil {
                trends(insights, tint: tint)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if store.needsReadPrompt {
                readPromptRow
            }

            Text("基于 HRV、静息心率与睡眠的估算，非医疗诊断")
                .font(.caption2)
                .foregroundStyle(BojiColor.textTertiary)
        }
    }

    // 仪表中心：分数 / 锁 / 破折号
    @ViewBuilder
    private func gauge(tint: Color) -> some View {
        let state = recovery?.state
        ZStack {
            B180ArcGauge(progress: shownScore / 100, tint: tint, lineWidth: 11)
            VStack(spacing: 0) {
                switch state {
                case .score:
                    Text("\(Int(shownScore.rounded()))")
                        .font(.system(size: 38, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(BojiColor.textPrimary)
                        .contentTransition(.bojiNumeric(value: shownScore))
                    Text("/ 100")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(BojiColor.textTertiary)
                case .needsNights:
                    Image(systemName: "lock.fill")
                        .font(.system(size: 22, weight: .semibold))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(BojiColor.textTertiary)
                case .awaitingToday:
                    Text("—")
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .foregroundStyle(BojiColor.zeroValueInk)
                case nil:
                    ProgressView().controlSize(.small)
                }
            }
        }
    }

    @ViewBuilder
    private var statusColumn: some View {
        if let recovery {
            switch recovery.state {
            case .score(let score):
                VStack(alignment: .leading, spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(Self.title(score))
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(BojiColor.textPrimary)
                        Text(Self.advice(score))
                            .font(.footnote)
                            .foregroundStyle(BojiColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        if let hrv = recovery.hrvToday {
                            factorRow(symbol: "waveform.path.ecg", title: "HRV", value: "\(Int(hrv.rounded())) ms",
                                      delta: recovery.hrvBaseline.map { Self.percentDelta(hrv, $0) },
                                      good: recovery.hrvBaseline.map { hrv >= $0 })
                        }
                        if let rhr = recovery.rhrToday {
                            factorRow(symbol: "heart.fill", title: "静息心率", value: "\(Int(rhr.rounded()))",
                                      delta: recovery.rhrBaseline.map { Self.bpmDelta(rhr, $0) },
                                      good: recovery.rhrBaseline.map { rhr <= $0 + 0.5 })
                        }
                        if let hours = recovery.sleepHours {
                            factorRow(symbol: "bed.double.fill", title: "睡眠", value: B180BodyFormat.hoursMinutes(hours * 60),
                                      delta: nil, good: nil)
                        }
                    }
                }
            case .needsNights(let nights):
                VStack(alignment: .leading, spacing: 6) {
                    Text("再佩戴 \(nights) 晚即可解锁")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(BojiColor.textPrimary)
                    Text("恢复度需要至少 \(B180Recovery.requiredNights) 晚的心率变异性（HRV）作为你的个人基线。")
                        .font(.footnote)
                        .foregroundStyle(BojiColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 4) {
                        ForEach(0..<B180Recovery.requiredNights, id: \.self) { index in
                            Capsule()
                                .fill(index < B180Recovery.requiredNights - nights ? BojiColor.emerald : BojiColor.textTertiary.opacity(0.25))
                                .frame(width: 14, height: 4)
                        }
                    }
                    .accessibilityHidden(true)
                }
            case .awaitingToday:
                VStack(alignment: .leading, spacing: 6) {
                    Text(isToday ? "今天还没有夜间数据" : "这一天没有夜间数据")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(BojiColor.textPrimary)
                    Text("佩戴 Apple Watch 入睡，醒来后会根据夜间 HRV 自动更新。")
                        .font(.footnote)
                        .foregroundStyle(BojiColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let base = recovery.hrvBaseline {
                        Text("个人 HRV 基线 \(Int(base.rounded())) ms")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(BojiColor.textTertiary)
                    }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("恢复充分").font(.system(size: 17, weight: .bold))
                Text("正在读取夜间心率变异性与睡眠数据").font(.footnote)
                Text("HRV 00 ms").font(.caption)
            }
            .redacted(reason: .placeholder)
        }
    }

    private func factorRow(symbol: String, title: String, value: String, delta: String?, good: Bool?) -> some View {
        let deltaColor: Color = {
            guard let good else { return BojiColor.textTertiary }
            return good ? BojiColor.emerald : B180BodyPalette.coral
        }()
        return HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.caption2.weight(.semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(BojiColor.textSecondary)
                .frame(width: 14)
            Text(title)
                .font(.caption)
                .foregroundStyle(BojiColor.textSecondary)
            Spacer(minLength: 4)
            Text(value)
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(BojiColor.textPrimary)
            if let delta {
                Text(delta)
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .foregroundStyle(deltaColor)
            }
        }
    }

    private func trends(_ insights: B180BodyInsights, tint: Color) -> some View {
        let hrvPoints = insights.hrvDaily.suffix(14).map(\.value)
        let rhrPoints = insights.rhrDaily.suffix(14).map(\.value)
        return VStack(alignment: .leading, spacing: 12) {
            Divider().overlay(BojiColor.divider)
            if hrvPoints.count >= 2 {
                trendRow(title: "HRV 近 14 天", detail: recovery?.hrvBaseline.map { "基线 \(Int($0.rounded())) ms" },
                         points: hrvPoints, tint: tint)
            }
            if rhrPoints.count >= 2 {
                trendRow(title: "静息心率 近 14 天", detail: recovery?.rhrBaseline.map { "基线 \(Int($0.rounded()))" },
                         points: rhrPoints, tint: B180BodyPalette.coral)
            }
            Text("HRV 高、静息心率低，说明恢复得好")
                .font(.caption2)
                .foregroundStyle(BojiColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func trendRow(title: String, detail: String?, points: [Double], tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(BojiColor.textSecondary)
                Spacer()
                if let detail {
                    Text(detail).font(.caption2.monospacedDigit()).foregroundStyle(BojiColor.textTertiary)
                }
            }
            BojiSparkline(points: points, tint: tint, filled: true)
                .frame(height: 34)
        }
    }

    private var readPromptRow: some View {
        Button {
            Task { await store.requestNewReadTypes(health: health, date: date) }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "heart.text.square.fill")
                    .font(.title3)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Color.red)
                VStack(alignment: .leading, spacing: 2) {
                    Text("允许读取更多健康数据")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                    Text("活动圆环、站立、步行心率、手腕温度与日照时间")
                        .font(.caption2)
                        .foregroundStyle(BojiColor.textSecondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 6)
                if store.requesting {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(BojiColor.textTertiary)
                }
            }
            .padding(12)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.bojiTapRow)
        .disabled(store.requesting)
        .accessibilityHint("打开系统健康授权")
    }

    private static func title(_ score: Int) -> String {
        if score >= 75 { return "恢复充分" }
        if score >= 50 { return "状态正常" }
        return "恢复不足"
    }

    private static func advice(_ score: Int) -> String {
        if score >= 75 { return "适合高强度训练，可以冲一冲重量或间歇。" }
        if score >= 50 { return "正常训练即可，按计划完成。" }
        return "建议主动恢复：低强度有氧、拉伸或休息。"
    }

    private static func percentDelta(_ value: Double, _ base: Double) -> String {
        guard base > 0 else { return "" }
        let pct = Int(((value / base - 1) * 100).rounded())
        return pct == 0 ? "持平" : (pct > 0 ? "+\(pct)%" : "\(pct)%")
    }

    private static func bpmDelta(_ value: Double, _ base: Double) -> String {
        let delta = Int((value - base).rounded())
        return delta == 0 ? "持平" : (delta > 0 ? "+\(delta)" : "\(delta)")
    }
}

// MARK: - 2. 睡眠

struct B180SleepCard: View {
    let date: Date
    var onOpenDetail: () -> Void
    @EnvironmentObject private var health: HealthDataService
    @ObservedObject private var store = B180BodyInsightsStore.shared

    var body: some View {
        if health.enabled, let insights = store.insights(for: date), let night = insights.lastNight {
            card(insights, night: night)
                .b180Appear()
                .task(id: ClubDates.key(date)) { await store.load(health: health, date: date) }
        }
    }

    private func card(_ insights: B180BodyInsights, night: B180SleepNight) -> some View {
        let cal = ClubDates.calendar
        let isLastNight = cal.isDate(night.date, inSameDayAs: date)
        let segments = insights.sleepSegments
        let totalMinutes = night.asleepHours * 60
        return BojiGlassCard(radius: 20, padding: 14) {
            B180CardHeader(title: "睡眠", symbol: "bed.double.fill", tint: B180BodyPalette.sleepCore) {
                B180DetailButton(action: onOpenDetail)
            }

            HStack(alignment: .lastTextBaseline) {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    let m = max(0, Int(totalMinutes.rounded()))
                    Text("\(m / 60)")
                        .font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit())
                        .contentTransition(.numericText())
                    Text("小时").font(.footnote.weight(.semibold)).foregroundStyle(BojiColor.textSecondary)
                    Text("\(m % 60)")
                        .font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit())
                        .contentTransition(.numericText())
                    Text("分").font(.footnote.weight(.semibold)).foregroundStyle(BojiColor.textSecondary)
                }
                .foregroundStyle(BojiColor.textPrimary)
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    Text("\(B180BodyFormat.clock(night.start)) – \(B180BodyFormat.clock(night.end))")
                        .font(.footnote.weight(.semibold).monospacedDigit())
                        .foregroundStyle(BojiColor.textPrimary)
                    Text(isLastNight ? "昨夜实际睡着" : "\(ClubDates.label(night.date))  最近一晚")
                        .font(.caption2)
                        .foregroundStyle(BojiColor.textTertiary)
                }
            }
            .accessibilityElement(children: .combine)

            sleepWeekMoonStrip(insights.sleepNights)

            if !segments.isEmpty {
                B180Hypnogram(segments: segments, start: night.start, end: night.end)
                    .frame(height: 118)
                stageLegend(segments)
            }

            if insights.sleepNights.count >= 2 {
                Divider().overlay(BojiColor.divider)
                scheduleSection(insights.sleepNights)
            }
        }
    }

    /// 近 7 天睡眠月相圆环条（深蓝夜色月相风格，直观展示一周睡眠时长达标情况）。
    private func sleepWeekMoonStrip(_ nights: [B180SleepNight]) -> some View {
        let cal = ClubDates.calendar
        let week = BojiWorkoutRecordCollector219.mondayWeek(containing: date)
        let weekdays = ["一", "二", "三", "四", "五", "六", "日"]
        let byDay: [String: B180SleepNight] = Dictionary(
            nights.map { (ClubDates.key($0.date), $0) },
            uniquingKeysWith: { a, b in a.asleepHours >= b.asleepHours ? a : b }
        )

        return HStack(spacing: 4) {
            ForEach(Array(week.enumerated()), id: \.offset) { idx, day in
                let key = ClubDates.key(day)
                let night = byDay[key]
                let isSelected = cal.isDate(day, inSameDayAs: date)
                let hours = night?.asleepHours ?? 0
                let ratio = min(1.0, max(0.0, hours / 8.0))
                VStack(spacing: 4) {
                    ZStack {
                        Circle()
                            .fill(Color(red: 0.12, green: 0.14, blue: 0.25).opacity(hours > 0 ? 0.92 : 0.16))
                        if hours > 0 {
                            Circle()
                                .trim(from: 0, to: ratio)
                                .stroke(B180BodyPalette.sleepCore, style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                                .padding(1.5)
                            Text(String(format: "%.0f", hours.rounded()))
                                .font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(.white)
                        } else {
                            Image(systemName: "moon.fill")
                                .font(.system(size: 9))
                                .foregroundStyle(BojiColor.textTertiary.opacity(0.6))
                        }
                    }
                    .frame(width: 30, height: 30)
                    .overlay {
                        if isSelected {
                            Circle()
                                .stroke(BojiColor.timerAccent, lineWidth: 1.5)
                                .padding(-2.5)
                        }
                    }
                    Text(weekdays[idx % 7])
                        .font(.system(size: 10, weight: isSelected ? .bold : .medium))
                        .foregroundStyle(isSelected ? BojiColor.timerAccent : BojiColor.textTertiary)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.vertical, 2)
    }

    private func stageLegend(_ segments: [B180SleepSegment]) -> some View {
        let stages = B180SleepSegment.Stage.allCases
        // v28: Sleep stage percentages (REM/Core/Deep) divide by asleep duration (excluding .awake), matching Apple Health.
        let asleepTotal = max(1, [B180SleepSegment.Stage.rem, .core, .deep].reduce(0) { $0 + B180SleepSegment.minutes(segments, stage: $1) })
        let totalAll = max(1, stages.reduce(0) { $0 + B180SleepSegment.minutes(segments, stage: $1) })
        return HStack(alignment: .top, spacing: 0) {
            ForEach(stages, id: \.self) { stage in
                let minutes = B180SleepSegment.minutes(segments, stage: stage)
                let denom = stage == .awake ? totalAll : asleepTotal
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 4) {
                        Circle().fill(stage.color).frame(width: 7, height: 7)
                        Text(stage.title).font(.caption2.weight(.semibold)).foregroundStyle(BojiColor.textSecondary)
                    }
                    Text(minutes > 0 ? B180BodyFormat.hoursMinutes(minutes) : "—")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(BojiColor.textPrimary)
                    Text(minutes > 0 ? "\(Int((minutes / denom * 100).rounded()))%" : "—")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(BojiColor.textTertiary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func scheduleSection(_ nights: [B180SleepNight]) -> some View {
        let regularity = Self.regularity(nights)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("近 \(nights.count) 晚作息")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(BojiColor.textSecondary)
                Spacer()
                if let regularity {
                    Text("入睡波动 ±\(regularity.bedMinutes) 分钟  \(regularity.label)")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(regularity.bedMinutes <= 30 ? BojiColor.emerald : BojiColor.textSecondary)
                }
            }
            B180SleepScheduleChart(nights: nights)
                .frame(height: 118)
        }
    }

    struct Regularity { let bedMinutes: Int; let label: String }

    /// 作息规律度：入睡 / 起床时间的标准差取较大者。入睡时间以傍晚 18:00 为起点计算，跨零点不会算错。
    static func regularity(_ nights: [B180SleepNight]) -> Regularity? {
        guard nights.count >= 3 else { return nil }
        let bed = nights.map { B180SleepScheduleChart.minutesSinceEvening($0.start) }
        let wake = nights.map { B180SleepScheduleChart.minutesSinceEvening($0.start) + $0.end.timeIntervalSince($0.start) / 60 }
        func sd(_ values: [Double]) -> Double {
            let mean = values.reduce(0, +) / Double(values.count)
            return sqrt(values.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(values.count))
        }
        let bedSD = sd(bed)
        let worst = max(bedSD, sd(wake))
        let label = worst <= 30 ? "很规律" : (worst <= 60 ? "较规律" : "不太规律")
        return Regularity(bedMinutes: Int(bedSD.rounded()), label: label)
    }
}

/// 睡眠分期时间线：四行（清醒 / 快速眼动 / 核心 / 深度），从左到右是时间。出现时从左往右展开。
struct B180Hypnogram: View {
    private static let revealKey = "records.body.hypnogram"

    let segments: [B180SleepSegment]
    let start: Date
    let end: Date
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.bojiPageRevealToken) private var revealToken
    @State private var reveal: CGFloat

    init(segments: [B180SleepSegment], start: Date, end: Date) {
        self.segments = segments
        self.start = start
        self.end = end
        _reveal = State(initialValue: BojiRecordsRevealSession.shared.hasRevealed(Self.revealKey) ? 1 : 0)
    }

    private func triggerHypno(replay: Bool) {
        guard reveal < 1 else { return }
        if reduceMotion || revealToken < 0 {
            reveal = 1
            return
        }
        guard revealToken > 0 else { return }
        if BojiRecordsRevealSession.shared.hasRevealed(Self.revealKey) {
            reveal = 1
            return
        }
        BojiRecordsRevealSession.shared.markRevealed(Self.revealKey)
        withAnimation(.easeOut(duration: 0.45)) { reveal = 1 }
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                VStack(alignment: .trailing, spacing: 0) {
                    ForEach(B180SleepSegment.Stage.allCases, id: \.self) { stage in
                        Text(stage.title)
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(BojiColor.textTertiary)
                            .frame(maxHeight: .infinity)
                    }
                }
                .frame(width: 44)
                GeometryReader { geo in
                    let total = max(1, end.timeIntervalSince(start))
                    let rowHeight = geo.size.height / CGFloat(B180SleepSegment.Stage.allCases.count)
                    ZStack(alignment: .topLeading) {
                        ForEach(B180SleepSegment.Stage.allCases, id: \.self) { stage in
                            Rectangle()
                                .fill(BojiColor.divider)
                                .frame(width: geo.size.width, height: 0.5)
                                .offset(y: rowHeight * (CGFloat(stage.rawValue) + 0.5))
                        }
                        ForEach(segments) { segment in
                            let x = CGFloat(segment.start.timeIntervalSince(start) / total) * geo.size.width
                            let width = max(2, CGFloat(segment.end.timeIntervalSince(segment.start) / total) * geo.size.width)
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(segment.stage.color)
                                .frame(width: width, height: rowHeight * 0.6)
                                .offset(x: x, y: rowHeight * CGFloat(segment.stage.rawValue) + rowHeight * 0.2)
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                    .mask(alignment: .leading) {
                        Rectangle().frame(width: max(0, geo.size.width * reveal))
                    }
                }
            }
            HStack {
                Text(B180BodyFormat.clock(start))
                Spacer()
                Text(B180BodyFormat.clock(end))
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(BojiColor.textTertiary)
            .padding(.leading, 52)
        }
        .onAppear { triggerHypno(replay: false) }
        .bojiOnChange(of: revealToken) { _, _ in triggerHypno(replay: true) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("睡眠分期，\(B180BodyFormat.clock(start)) 到 \(B180BodyFormat.clock(end))")
        .accessibilityValue(B180SleepSegment.Stage.allCases.map {
            "\($0.title) \(B180BodyFormat.hoursMinutes(B180SleepSegment.minutes(segments, stage: $0)))"
        }.joined(separator: "，"))
    }
}

/// 近 7 晚作息：每晚一根竖条，从入睡到醒来；纵轴是钟点，越往下越晚。最后一晚高亮。
struct B180SleepScheduleChart: View {
    private static let revealKey = "records.body.sleepSchedule"

    let nights: [B180SleepNight]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.bojiPageRevealToken) private var revealToken
    @State private var grown: CGFloat

    init(nights: [B180SleepNight]) {
        self.nights = nights
        _grown = State(initialValue: BojiRecordsRevealSession.shared.hasRevealed(Self.revealKey) ? 1 : 0)
    }

    static func minutesSinceEvening(_ date: Date) -> Double {
        let comps = ClubDates.calendar.dateComponents([.hour, .minute], from: date)
        var minutes = Double((comps.hour ?? 0) * 60 + (comps.minute ?? 0)) - 18 * 60
        if minutes < 0 { minutes += 24 * 60 }
        return minutes
    }

    private static func label(forEveningMinutes minutes: Double) -> String {
        let total = (Int(minutes.rounded()) + 18 * 60) % (24 * 60)
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    var body: some View {
        let bars = nights.map { night -> (night: B180SleepNight, top: Double, bottom: Double) in
            let top = Self.minutesSinceEvening(night.start)
            return (night, top, top + night.end.timeIntervalSince(night.start) / 60)
        }
        let rawLow = bars.map(\.top).min() ?? 0
        let rawHigh = bars.map(\.bottom).max() ?? 600
        let low = floor(rawLow / 60) * 60
        let high = max(low + 240, ceil(rawHigh / 60) * 60)
        let span = max(1, high - low)

        return HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .trailing) {
                Text(Self.label(forEveningMinutes: low))
                Spacer()
                Text(Self.label(forEveningMinutes: high))
            }
            .font(.system(size: 9, weight: .semibold).monospacedDigit())
            .foregroundStyle(BojiColor.textTertiary)
            .frame(width: 34)
            .padding(.bottom, 16)

            HStack(alignment: .top, spacing: 0) {
                ForEach(Array(bars.enumerated()), id: \.element.night.id) { index, bar in
                    let isLast = index == bars.count - 1
                    VStack(spacing: 4) {
                        GeometryReader { geo in
                            let y = CGFloat((bar.top - low) / span) * geo.size.height
                            let h = max(4, CGFloat((bar.bottom - bar.top) / span) * geo.size.height)
                            Capsule()
                                .fill(B180BodyPalette.sleepCore.opacity(isLast ? 1 : 0.38))
                                .frame(width: 10, height: h * grown)
                                .frame(maxWidth: .infinity)
                                .offset(y: y)
                        }
                        Text(ClubDates.label(bar.night.date, format: "EEEEE"))
                            .font(.system(size: 11, weight: isLast ? .bold : .medium))
                            .foregroundStyle(isLast ? BojiColor.textPrimary : BojiColor.textTertiary)
                            .frame(height: 12)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(ClubDates.label(bar.night.date))，\(B180BodyFormat.clock(bar.night.start)) 入睡，\(B180BodyFormat.clock(bar.night.end)) 醒来")
                }
            }
        }
        .onAppear {
            guard grown < 1 else { return }
            if reduceMotion || revealToken < 0 || BojiRecordsRevealSession.shared.hasRevealed(Self.revealKey) {
                grown = 1
            } else {
                BojiRecordsRevealSession.shared.markRevealed(Self.revealKey)
                withAnimation(.easeOut(duration: 0.42)) { grown = 1 }
            }
        }
    }
}

// MARK: - 3. 活动圆环

struct B180ActivityRingsView: View {
    private static let revealKey = "records.body.activityRings"

    let rings: B180ActivityRings?
    var size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.bojiPageRevealToken) private var revealToken
    @State private var drawnOuter: Double
    @State private var drawnMid: Double
    @State private var drawnInner: Double

    init(rings: B180ActivityRings?, size: CGFloat) {
        self.rings = rings
        self.size = size
        let done: Double = BojiRecordsRevealSession.shared.hasRevealed(Self.revealKey) ? 1 : 0
        _drawnOuter = State(initialValue: done)
        _drawnMid = State(initialValue: done)
        _drawnInner = State(initialValue: done)
    }

    private func triggerRings(replay: Bool) {
        guard drawnOuter < 1 else { return }
        if reduceMotion || revealToken < 0 {
            drawnOuter = 1; drawnMid = 1; drawnInner = 1
            return
        }
        guard revealToken > 0 else { return }
        if BojiRecordsRevealSession.shared.hasRevealed(Self.revealKey) {
            drawnOuter = 1; drawnMid = 1; drawnInner = 1
            return
        }
        BojiRecordsRevealSession.shared.markRevealed(Self.revealKey)
        withAnimation(.easeOut(duration: 0.44)) { drawnOuter = 1 }
        withAnimation(.easeOut(duration: 0.44).delay(0.035)) { drawnMid = 1 }
        withAnimation(.easeOut(duration: 0.44).delay(0.07)) { drawnInner = 1 }
    }

    var body: some View {
        let lineWidth = size * 0.115
        let gap = lineWidth * 0.22
        let full = reduceMotion || revealToken < 0
        ZStack {
            ring((rings?.moveProgress ?? 0) * (full ? 1 : drawnOuter), color: B180BodyPalette.move, diameter: size, lineWidth: lineWidth)
            ring((rings?.exerciseProgress ?? 0) * (full ? 1 : drawnMid), color: B180BodyPalette.exercise, diameter: size - 2 * (lineWidth + gap), lineWidth: lineWidth)
            ring((rings?.standProgress ?? 0) * (full ? 1 : drawnInner), color: B180BodyPalette.stand, diameter: size - 4 * (lineWidth + gap), lineWidth: lineWidth)
        }
        .frame(width: size, height: size)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.36), value: rings?.moveProgress)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.36), value: rings?.exerciseProgress)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.36), value: rings?.standProgress)
        .onAppear { triggerRings(replay: false) }
        .bojiOnChange(of: revealToken) { _, _ in triggerRings(replay: true) }
        .accessibilityHidden(true)
    }

    private func ring(_ progress: Double, color: Color, diameter: CGFloat, lineWidth: CGFloat) -> some View {
        let p = max(0, progress)
        let style = StrokeStyle(lineWidth: lineWidth, lineCap: .round)
        return ZStack {
            Circle().stroke(color.opacity(0.18), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(p, 1))
                .stroke(color, style: style)
                .rotationEffect(.degrees(-90))
            if p > 1 {
                // 超过目标：像手表一样再绕第二圈，末端加一点阴影区分。
                Circle()
                    .trim(from: 0, to: min(p - 1, 1))
                    .stroke(color, style: style)
                    .rotationEffect(.degrees(-90))
                    .shadow(color: Color.black.opacity(0.28), radius: lineWidth * 0.18)
            }
        }
        .frame(width: max(1, diameter - lineWidth), height: max(1, diameter - lineWidth))
    }
}

struct B180ActivityRingsCard: View {
    let date: Date
    var standaloneInSheet: Bool = false
    @EnvironmentObject private var health: HealthDataService
    @ObservedObject private var store = B180BodyInsightsStore.shared
    @State private var selectedDay: Date?
    @State private var requestingAuth = false

    private var insights: B180BodyInsights? { store.insights(for: date) }

    var body: some View {
        Group {
            if health.enabled, let insights, !insights.ringsWeek.isEmpty {
                card(insights.ringsWeek)
                    .b180Appear()
            } else if standaloneInSheet {
                // 弹窗打开时绝不空白：区分未连接健康 / 加载中 / 暂无手表圆环数据三种状态
                if !health.enabled {
                    emptyRingsCard(
                        headline: "尚未连接 Apple 健康",
                        detail: "授权读取 Apple 健康中的「健身记录」后，即可查看每日活动、锻炼与站立圆环。",
                        buttonTitle: requestingAuth ? "正在请求授权…" : "连接 Apple 健康"
                    ) {
                        guard !requestingAuth else { return }
                        requestingAuth = true
                        Task {
                            await health.connect(on: date)
                            await store.requestNewReadTypes(health: health, date: date)
                            await store.load(health: health, date: date, force: true)
                            requestingAuth = false
                        }
                    }
                } else if insights == nil {
                    BojiCard(padding: 20) {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text("正在读取近 7 天活动圆环…")
                                .font(.subheadline)
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    card([])
                }
            }
        }
        .task(id: ClubDates.key(date)) {
            if health.enabled {
                await store.load(health: health, date: date, force: standaloneInSheet)
            } else {
                await health.probeAndRefreshIfAuthorized(date)
                if health.enabled {
                    await store.load(health: health, date: date, force: true)
                }
            }
        }
        .bojiOnChange(of: ClubDates.key(date)) { _, _ in selectedDay = nil }
    }

    private func emptyRingsCard(headline: String, detail: String, buttonTitle: String, action: @escaping () -> Void) -> some View {
        BojiCard(padding: 18) {
            VStack(alignment: .leading, spacing: 14) {
                B180CardHeader(title: "活动圆环", symbol: "circle.circle", tint: B180BodyPalette.move)
                HStack(spacing: 18) {
                    B180ActivityRingsView(rings: nil, size: 84)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(headline)
                            .font(.headline)
                            .foregroundStyle(BojiColor.textPrimary)
                        Text(detail)
                            .font(.footnote)
                            .foregroundStyle(BojiColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Button(buttonTitle, action: action)
                    .buttonStyle(.bojiPrimary)
                    .disabled(requestingAuth)
            }
        }
    }

    private func card(_ week: [B180ActivityRings]) -> some View {
        let cal = ClubDates.calendar
        let anchor = cal.startOfDay(for: date)
        let focus = selectedDay ?? anchor
        let current = week.first { cal.isDate($0.date, inSameDayAs: focus) }
        let days: [Date] = (0..<7).reversed().compactMap { cal.date(byAdding: .day, value: -$0, to: anchor) }
        return BojiGlassCard(radius: 20, padding: 14) {
            B180CardHeader(title: "活动圆环", symbol: "circle.circle", tint: B180BodyPalette.move) {
                Text(cal.isDateInToday(focus) ? "今天" : ClubDates.label(focus, format: "M月d日 EEEE"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(BojiColor.textTertiary)
                    .contentTransition(.opacity)
            }

            HStack(alignment: .center, spacing: 20) {
                B180ActivityRingsView(rings: current, size: 118)
                VStack(alignment: .leading, spacing: 10) {
                    ringStat(color: B180BodyPalette.move, title: "活动",
                             value: current?.move, goal: current?.moveGoal,
                             unit: (current?.moveInMinutes ?? false) ? "分钟" : "千卡")
                    ringStat(color: B180BodyPalette.exercise, title: "锻炼",
                             value: current?.exercise, goal: current?.exerciseGoal, unit: "分钟")
                    ringStat(color: B180BodyPalette.stand, title: "站立",
                             value: current?.stand, goal: current?.standGoal, unit: "小时")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(spacing: 0) {
                ForEach(days, id: \.self) { day in
                    let rings = week.first { cal.isDate($0.date, inSameDayAs: day) }
                    let isSelected = cal.isDate(day, inSameDayAs: focus)
                    Button {
                        guard !isSelected else { return }
                        BojiHaptics.selection()
                        withAnimation(.spring(response: 0.5, dampingFraction: 0.82)) { selectedDay = day }
                    } label: {
                        VStack(spacing: 5) {
                            B180ActivityRingsView(rings: rings, size: 30)
                                .opacity(rings == nil ? 0.45 : 1)
                            Text(ClubDates.label(day, format: "EEEEE"))
                                .font(.system(size: 11, weight: isSelected ? .bold : .medium))
                                .foregroundStyle(isSelected ? BojiColor.textPrimary : BojiColor.textTertiary)
                            Circle()
                                .fill(isSelected ? BojiColor.textPrimary : Color.clear)
                                .frame(width: 4, height: 4)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.bojiTap)
                    .accessibilityLabel(ClubDates.label(day, format: "M月d日 EEEE"))
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }

            Text(week.isEmpty ? "近 7 天暂无 Apple Watch 活动圆环数据" : "来自 Apple Watch")
                .font(.caption2)
                .foregroundStyle(BojiColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            if week.isEmpty {
                Button {
                    guard !requestingAuth else { return }
                    requestingAuth = true
                    Task {
                        await store.requestNewReadTypes(health: health, date: date)
                        await store.load(health: health, date: date, force: true)
                        requestingAuth = false
                    }
                } label: {
                    Text(requestingAuth ? "正在刷新…" : "重新授权并刷新")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(BojiColor.actionBlue)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func ringStat(color: Color, title: String, value: Double?, goal: Double?, unit: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
                .alignmentGuide(.firstTextBaseline) { d in d[.bottom] - 1 }
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(BojiColor.textSecondary)
            Spacer(minLength: 4)
            if let value {
                Text("\(Int(value.rounded()))")
                    .font(.system(size: 17, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(BojiColor.textPrimary)
                    .contentTransition(.bojiNumeric(value: value))
                Text("/\(Int((goal ?? 0).rounded())) \(unit)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(BojiColor.textTertiary)
            } else {
                Text("—")
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundStyle(BojiColor.zeroValueInk)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - 4. 心肺适能

struct B180CardioFitnessCard: View {
    let date: Date
    var onOpenDetail: () -> Void
    @EnvironmentObject private var health: HealthDataService
    @ObservedObject private var store = B180BodyInsightsStore.shared
    @State private var rangeDays = 180
    @Namespace private var rangeNamespace

    private static let ranges: [(days: Int, title: String)] = [(90, "3 个月"), (180, "6 个月"), (365, "1 年")]

    var body: some View {
        if health.enabled, let insights = store.insights(for: date), let latest = insights.vo2History.last {
            card(insights.vo2History, latest: latest)
                .b180Appear()
                .task(id: ClubDates.key(date)) { await store.load(health: health, date: date) }
        }
    }

    private func card(_ history: [B180DayValue], latest: B180DayValue) -> some View {
        let tint = B180BodyPalette.coral
        let cutoff = ClubDates.calendar.date(byAdding: .day, value: -rangeDays, to: ClubDates.calendar.startOfDay(for: date)) ?? .distantPast
        let points = history.filter { $0.date >= cutoff }
        let shown = points.isEmpty ? [latest] : points
        let low = floor((shown.map(\.value).min() ?? latest.value) - 2)
        let high = ceil((shown.map(\.value).max() ?? latest.value) + 2)
        let delta: Double? = shown.count >= 2 ? (shown.last?.value ?? 0) - (shown.first?.value ?? 0) : nil

        return BojiGlassCard(radius: 20, padding: 14) {
            B180CardHeader(title: "心肺适能 VO₂max", symbol: "heart.circle.fill", tint: tint) {
                B180DetailButton(action: onOpenDetail)
            }

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(String(format: "%.1f", latest.value))
                    .font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(BojiColor.textPrimary)
                Text("ml/kg/min")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(BojiColor.textSecondary)
                Spacer(minLength: 6)
                if let delta {
                    Text(abs(delta) < 0.05 ? "持平" : String(format: "%+.1f", delta))
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(delta >= 0 ? BojiColor.emerald : tint)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background((delta >= 0 ? BojiColor.emerald : tint).opacity(0.12), in: Capsule())
                        .contentTransition(.bojiNumeric(value: delta))
                }
            }
            Text("最近一次测得：\(ClubDates.label(latest.date))")
                .font(.caption2)
                .foregroundStyle(BojiColor.textTertiary)

            Chart(shown) { point in
                AreaMark(
                    x: .value("日期", point.date),
                    yStart: .value("下限", low),
                    yEnd: .value("VO₂max", point.value)
                )
                .interpolationMethod(.catmullRom)
                .foregroundStyle(LinearGradient(colors: [tint.opacity(0.22), tint.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("日期", point.date), y: .value("VO₂max", point.value))
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(tint)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                if point.id == shown.last?.id {
                    PointMark(x: .value("日期", point.date), y: .value("VO₂max", point.value))
                        .foregroundStyle(tint)
                        .symbolSize(44)
                }
            }
            .chartYScale(domain: low...high)
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisValueLabel(format: .dateTime.month(.defaultDigits).day())
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
                    AxisValueLabel()
                }
            }
            .frame(height: 140)
            .accessibilityLabel("心肺适能趋势")

            HStack(spacing: 4) {
                ForEach(Self.ranges, id: \.days) { option in
                    let isOn = option.days == rangeDays
                    Button {
                        guard !isOn else { return }
                        BojiHaptics.selection()
                        withAnimation(.spring(response: 0.42, dampingFraction: 0.84)) { rangeDays = option.days }
                    } label: {
                        Text(option.title)
                            .font(.caption.weight(isOn ? .semibold : .medium))
                            .foregroundStyle(isOn ? tint : BojiColor.textSecondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background {
                                if isOn {
                                    Capsule()
                                        .fill(tint.opacity(0.12))
                                        .matchedGeometryEffect(id: "b180-vo2-range", in: rangeNamespace)
                                }
                            }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.bojiTap)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
                Spacer(minLength: 0)
            }

            Text("仅户外步行、跑步或徒步并佩戴 Apple Watch 时更新")
                .font(.caption2)
                .foregroundStyle(BojiColor.textTertiary)
        }
    }
}

// MARK: - 5. 更多指标

struct B180MoreMetricsCard: View {
    let date: Date
    @EnvironmentObject private var health: HealthDataService
    @ObservedObject private var store = B180BodyInsightsStore.shared
    @State private var flipped: Set<String> = []

    struct Tile: Identifiable {
        let metric: B180ExtraMetric
        let value: String
        let points: [Double]
        let caption: String
        var id: String { metric.rawValue }
    }

    var body: some View {
        if health.enabled, let insights = store.insights(for: date) {
            let tiles = Self.tiles(insights)
            if !tiles.isEmpty {
                card(tiles)
                    .b180Appear()
                    .task(id: ClubDates.key(date)) { await store.load(health: health, date: date) }
            }
        }
    }

    static func tiles(_ insights: B180BodyInsights) -> [Tile] {
        let cal = ClubDates.calendar
        return B180ExtraMetric.allCases.compactMap { metric -> Tile? in
            if #unavailable(iOS 17.0) { if metric == .daylight { return nil } }
            guard let series = insights.extras[metric.rawValue], let last = series.last else { return nil }
            if metric == .wristTemperature {
                // 手腕温度只看相对个人基线的偏离；基线不足 5 晚时先提示在建立中。
                let history = series.dropLast().map(\.value)
                guard history.count >= 5 else {
                    return Tile(metric: metric, value: "—", points: [], caption: "建立基线中 \(history.count)/5 晚")
                }
                let baseline = history.reduce(0, +) / Double(history.count)
                let deviations = series.suffix(7).map { $0.value - baseline }
                return Tile(metric: metric, value: metric.format(last.value - baseline),
                            points: deviations, caption: "较个人基线")
            }
            let recent = series.suffix(7).map(\.value)
            let caption: String
            if metric.isCumulative, cal.isDateInToday(last.date) {
                caption = "今天"
            } else if recent.count >= 2 {
                caption = "7 日均 \(metric.format(recent.reduce(0, +) / Double(recent.count)))"
            } else {
                caption = ClubDates.label(last.date)
            }
            return Tile(metric: metric, value: metric.format(last.value), points: recent, caption: caption)
        }
    }

    private func card(_ tiles: [Tile]) -> some View {
        BojiGlassCard(radius: 20, padding: 14) {
            B180CardHeader(title: "更多指标", symbol: "square.grid.2x2.fill", tint: BojiColor.textSecondary) {
                Text("轻点查看说明")
                    .font(.caption2)
                    .foregroundStyle(BojiColor.textTertiary)
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(tiles) { tile in
                    tileView(tile)
                }
            }
        }
    }

    private func tileView(_ tile: Tile) -> some View {
        let isFlipped = flipped.contains(tile.id)
        return Button {
            BojiHaptics.tick()
            withAnimation(.spring(response: 0.38, dampingFraction: 0.84)) {
                if isFlipped { flipped.remove(tile.id) } else { flipped.insert(tile.id) }
            }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: tile.metric.symbol)
                        .font(.caption.weight(.semibold))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(tile.metric.tint)
                    Text(tile.metric.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BojiColor.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                if isFlipped {
                    Text(tile.metric.explanation)
                        .font(.caption2)
                        .foregroundStyle(BojiColor.textSecondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: 66, alignment: .topLeading)
                        .transition(.opacity)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 3) {
                            Text(tile.value)
                                .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(tile.value == "—" ? BojiColor.zeroValueInk : BojiColor.textPrimary)
                                .contentTransition(.numericText())
                            Text(tile.metric.unit)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(BojiColor.textTertiary)
                        }
                        Group {
                            if tile.points.count >= 2 {
                                BojiSparkline(points: tile.points, tint: tile.metric.tint, filled: true)
                            } else {
                                Color.clear
                            }
                        }
                        .frame(height: 20)
                        Text(tile.caption)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(BojiColor.textTertiary)
                            .lineLimit(1)
                    }
                    .transition(.opacity)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.bojiTap)
        .accessibilityElement(children: .combine)
        .accessibilityHint(isFlipped ? "显示数值" : "显示说明")
    }
}


// MARK: - BUILD182 #10：身体页「恢复度 / 活动圆环 / 睡眠 / 心肺适能」改成 2 列半宽方卡
//
// 原来这四张都是全宽大卡（118pt 的仪表、两张 118pt 的图），一屏只看得到两张。
// 现在每张只放「一个大数字 + 一个小图 + 一个状态词」，两两并排，四张只占原来一张的高度；
// 恢复度、活动圆环点开是原来的完整大卡（在面板里），睡眠、心肺适能点开是原来的详情页。
// 方格之间的顺序跟着「整理卡片」里的顺序走；整组可以和其它卡片一起长按拖动。

enum B180BodyBento {
    /// BUILD182 的「四张方卡合成一组」用过的 ID（BUILD183 起不再使用；不会出现在已保存的顺序里）。
    static let gridID = "body_b182_grid"
    /// 半宽方卡（恢复度、活动圆环、睡眠、心肺适能 + BUILD183 新拆出来的指标小卡）。
    static var tileIDs: Set<String> {
        Set([B180BodyCardID.recovery, B180BodyCardID.rings, B180BodyCardID.sleep, B180BodyCardID.cardio])
            .union(B183BodyMetric.tileMetrics.map(\.cardID))
    }
}

private struct B180BentoSheetItem: Identifiable {
    let id: String
}

/// BUILD183 #6：原来四张方卡装在一个 LazyVGrid 里当成一张卡排序（只能整组拖）。
/// 现在每张方卡都是独立的一项，由记录页的混排排序容器（B183ReorderableBento）摆成两列。
struct B180BodyTile: View {
    let id: String
    let date: Date
    let onOpenSleep: () -> Void
    let onOpenCardio: () -> Void
    @EnvironmentObject private var health: HealthDataService
    @ObservedObject private var store = B180BodyInsightsStore.shared
    @State private var sheet: B180BentoSheetItem?

    private var insights: B180BodyInsights? { store.insights(for: date) }

    var body: some View {
        tile(id)
        .task(id: ClubDates.key(date)) { if health.enabled { await store.load(health: health, date: date) } }
        .sheet(item: $sheet) { item in
            NavigationStack {
                ScrollView {
                    Group {
                        if item.id == B180BodyCardID.recovery {
                            B180RecoveryCard(date: date, standaloneInSheet: true)
                        } else {
                            B180ActivityRingsCard(date: date, standaloneInSheet: true)
                        }
                    }
                    .padding(16)
                }
                .background(Color.appBackground.ignoresSafeArea())
                .navigationTitle(item.id == B180BodyCardID.recovery ? "恢复度" : "活动圆环")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { sheet = nil } } }
            }
            .presentationDetents([.medium, .large])
        }
    }

    @ViewBuilder
    private func tile(_ id: String) -> some View {
        switch id {
        case B180BodyCardID.recovery: recoveryTile
        case B180BodyCardID.rings: ringsTile
        case B180BodyCardID.sleep: sleepTile
        case B180BodyCardID.cardio: cardioTile
        default: EmptyView()
        }
    }

    // v18：四张方卡和指标小卡一样改成健康摘要行（BojiHealthSummaryRow198），整宽一行一个。

    // MARK: 恢复度

    private var recoveryTile: some View {
        let recovery = insights.map(B180Recovery.compute)
        let score = recovery?.score
        let tint = B180BodyPalette.recoveryTint(score)
        let word: String = {
            guard let recovery else { return "读取中" }
            switch recovery.state {
            case .score(let v): return v >= 75 ? "可以练" : (v >= 50 ? "适度练" : "多休息")
            case .needsNights(let n): return "还差 \(n) 晚"
            case .awaitingToday: return "等今晚数据"
            }
        }()
        return BojiHealthSummaryRow198(
            title: "恢复度", symbol: "bolt.heart.fill", tint: tint,
            caption: score == nil ? word : "",
            action: { BojiHaptics.tick(); sheet = B180BentoSheetItem(id: B180BodyCardID.recovery) }
        ) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(score.map(String.init) ?? "—")
                    .font(BojiType.metric(28))
                    .foregroundStyle(score == nil ? BojiColor.zeroValueInk : BojiColor.textPrimary)
                if score != nil {
                    Text(word)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(tint)
                }
            }
        } trailing: {
            B180ArcGauge(progress: Double(score ?? 0) / 100, tint: tint, lineWidth: 4)
                .frame(width: 30, height: 30)
        }
    }

    // MARK: 活动圆环

    private var ringsTile: some View {
        let cal = ClubDates.calendar
        let today = insights?.ringsWeek.first { cal.isDate($0.date, inSameDayAs: date) }
        return BojiHealthSummaryRow198(
            title: "活动圆环", symbol: "circle.circle", tint: B180BodyPalette.move,
            action: { BojiHaptics.tick(); sheet = B180BentoSheetItem(id: B180BodyCardID.rings) }
        ) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                ringLine(today.map { "\(Int($0.move.rounded()))" } ?? "—", today?.moveInMinutes == true ? "分" : "千卡", B180BodyPalette.move)
                ringLine(today.map { "\(Int($0.exercise.rounded()))" } ?? "—", "分钟", B180BodyPalette.exercise)
                ringLine(today.map { "\(Int($0.stand.rounded()))" } ?? "—", "小时", B180BodyPalette.stand)
            }
        } trailing: {
            B180ActivityRingsView(rings: today, size: 36)
        }
    }

    private func ringLine(_ value: String, _ unit: String, _ tint: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            Text(value)
                .font(BojiType.metric(22))
                .foregroundStyle(tint)
            Text(unit)
                .font(BojiType.unit)
                .foregroundStyle(BojiColor.textSecondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }

    // MARK: 睡眠

    private var sleepTile: some View {
        let night = insights?.lastNight
        let minutes = max(0, Int(((night?.asleepHours ?? 0) * 60).rounded()))
        let window: String = {
            guard let night else { return "昨晚没有记录" }
            return "\(B180BodyFormat.clock(night.start))–\(B180BodyFormat.clock(night.end))"
        }()
        return BojiHealthSummaryRow198(
            title: "睡眠", symbol: "bed.double.fill", tint: B180BodyPalette.sleepCore,
            caption: window,
            action: onOpenSleep
        ) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(night == nil ? "—" : "\(minutes / 60)")
                    .font(BojiType.metric(28))
                if night != nil {
                    Text("小时").font(BojiType.unit).foregroundStyle(BojiColor.textSecondary)
                    Text("\(minutes % 60)")
                        .font(BojiType.metric(28))
                        .padding(.leading, 4)
                    Text("分钟").font(BojiType.unit).foregroundStyle(BojiColor.textSecondary)
                }
            }
            .foregroundStyle(night == nil ? BojiColor.zeroValueInk : BojiColor.textPrimary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        } trailing: {
            sleepStageBar(insights?.sleepSegments ?? [])
                .frame(width: 76)
        }
    }

    /// 迷你睡眠阶段条：一整晚按时间从左到右，每段按阶段上色（和「健康」App 同色）。
    @ViewBuilder
    private func sleepStageBar(_ segments: [B180SleepSegment]) -> some View {
        if let first = segments.map(\.start).min(), let last = segments.map(\.end).max(), last > first {
            let total = last.timeIntervalSince(first)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.06))
                    ForEach(segments) { seg in
                        Rectangle()
                            .fill(seg.stage.color)
                            .frame(width: max(1, geo.size.width * seg.end.timeIntervalSince(seg.start) / total))
                            .offset(x: geo.size.width * seg.start.timeIntervalSince(first) / total)
                    }
                }
                .clipShape(Capsule())
            }
            .frame(height: 8)
            .accessibilityHidden(true)
        }
    }

    // MARK: 心肺适能

    private var cardioTile: some View {
        let history = insights?.vo2History ?? []
        let latest = history.last
        let cutoff = ClubDates.calendar.date(byAdding: .day, value: -90, to: ClubDates.calendar.startOfDay(for: date)) ?? .distantPast
        let recent = history.filter { $0.date >= cutoff }
        let delta: Double? = recent.count >= 2 ? (recent.last?.value ?? 0) - (recent.first?.value ?? 0) : nil
        let caption: String = {
            guard let delta else { return latest == nil ? "戴手表户外走跑会更新" : "" }
            return String(format: "近 3 个月 %@%.1f", delta >= 0 ? "+" : "−", abs(delta))
        }()
        return BojiHealthSummaryRow198(
            title: "心肺适能", symbol: "heart.circle.fill", tint: B180BodyPalette.coral,
            caption: caption,
            action: onOpenCardio
        ) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(latest.map { String(format: "%.1f", $0.value) } ?? "—")
                    .font(BojiType.metric(28))
                    .foregroundStyle(latest == nil ? BojiColor.zeroValueInk : BojiColor.textPrimary)
                Text("VO₂max")
                    .font(BojiType.unit)
                    .foregroundStyle(BojiColor.textSecondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        } trailing: {
            BojiSparkline198(values: recent.suffix(7).map(\.value), tint: B180BodyPalette.coral)
                .frame(width: 76, height: 30)
        }
    }
}

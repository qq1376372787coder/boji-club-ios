import ActivityKit
import SwiftUI
import UIKit
import WidgetKit
import AppIntents

// MARK: - BUILD185 #12：锁屏 / 灵动岛重做
//
// 原来：力量、跑步、室内有氧共用一套「Label + 小字 + 系统进度条」，室内有氧显示成「1/1 组」；
// 灵动岛收起时只有一个哑铃图标和「9/22」，休息倒计时要展开才看得到；锁屏背景写死浅灰，深色模式下也不变。
//
// 现在三种模式各自一套，同一种视觉语言：
// · 数字一律 New York 等宽数字，只有进度和完成用主题色；不堆图标、不写口号。
// · 力量：动作名 + 「第 3 组」+ 大号「24 kg × 8」+ 每组一段的分段条 +「完成」；休息时整行换成大号倒计时 + 一圈进度、「+30 秒」「跳过」。
// · 跑步：大号距离 + 配速 / 心率 / 用时。
// · 室内有氧：器械名 + 大号时长 + 心率 / 千卡（/ 距离）。
// · 灵动岛收起：左边进度环（休息时是休息环），右边平时「9/22」，休息时是主题色倒计时。

@available(iOS 16.1, *)
private func bojiStale(_ context: ActivityViewContext<TrainingActivityAttributes>) -> Bool {
    if #available(iOS 16.2, *) { return context.isStale }
    return false
}

@available(iOS 16.1, *)
struct TrainingLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TrainingActivityAttributes.self) { context in
            BojiLiveLockScreenView(state: context.state, isStale: bojiStale(context))
                // 跟随系统浅色 / 深色（原来写死浅灰）。
                .activityBackgroundTint(Color(uiColor: .systemBackground).opacity(0.9))
                .activitySystemActionForegroundColor(Color.primary)
                .widgetURL(liveActivityURL(mode: context.state.activityMode, dateKey: context.attributes.dateKey))
        } dynamicIsland: { context in
            let state = context.state
            let stale = bojiStale(context)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    BojiLiveIslandTitle(state: state)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    BojiLiveElapsed(state: state)
                        .font(BojiLiveFont.number(15))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: 72, alignment: .trailing)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    BojiLiveIslandBottom(state: state, isStale: stale)
                        .padding(.horizontal, 4)
                        .padding(.top, 2)
                }
            } compactLeading: {
                BojiLiveCompactLeading(state: state, isStale: stale)
            } compactTrailing: {
                BojiLiveCompactTrailing(state: state, isStale: stale)
            } minimal: {
                BojiLiveCompactLeading(state: state, isStale: stale)
            }
            .widgetURL(liveActivityURL(mode: state.activityMode, dateKey: context.attributes.dateKey))
        }
    }
}

// MARK: - 共用

enum BojiLiveFont {
    /// New York 等宽数字。
    static func number(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .serif).monospacedDigit()
    }
}

enum BojiLivePalette {
    /// 主题色（和小组件同一处读取）。极简主题的强调色是墨色，在灵动岛黑底上看不见，用 logo 里的雾蓝。
    static var accent: Color {
        let kind = BojiWidgetTheme.themeKind()
        if ["cat", "dog", "octopus"].contains(kind) { return BojiWidgetTheme.accent(for: kind, scheme: .light) }
        return Color(red: 0.42, green: 0.58, blue: 0.82)
    }
    /// 休息倒计时：品牌 Logo 钢雾蓝（浅色 #4B6D9B / 深色 #8FAED6，与训练页及迷你条一致）。
    static let rest = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 143 / 255, green: 174 / 255, blue: 214 / 255, alpha: 1)
            : UIColor(red: 75 / 255, green: 109 / 255, blue: 155 / 255, alpha: 1)
    })
}

/// 已用时：系统计时器连续走（App 挂起也走）；暂停时停在暂停那一刻。
struct BojiLiveElapsed: View {
    let state: TrainingActivityAttributes.ContentState

    var body: some View {
        if state.isPaused {
            Text(clock(state.pausedElapsedSeconds ?? state.elapsedSeconds ?? state.remainingSeconds))
        } else if let reference = state.elapsedClockStart {
            Text(timerInterval: reference...reference.addingTimeInterval(86_400), countsDown: false)
                .multilineTextAlignment(.trailing)
        } else {
            Text(clock(state.elapsedSeconds ?? state.remainingSeconds))
        }
    }

    private func clock(_ seconds: Int) -> String {
        let s = max(0, seconds)
        if s >= 3600 { return String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60) }
        return String(format: "%02d:%02d", s / 60, s % 60)
    }
}

/// 每组一段的分段条（组数多时退成一整条）。
struct BojiLiveSegmentBar: View {
    let done: Int
    let total: Int
    var height: CGFloat = 4

    var body: some View {
        let accent = BojiLivePalette.accent
        if total > 0 && total <= 30 {
            HStack(spacing: 2) {
                ForEach(0..<total, id: \.self) { index in
                    Capsule()
                        .fill(index < done ? accent : Color.primary.opacity(0.12))
                        .frame(height: height)
                }
            }
        } else {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.12))
                    Capsule().fill(accent)
                        .frame(width: geo.size.width * CGFloat(total > 0 ? min(1, Double(done) / Double(total)) : 0))
                }
            }
            .frame(height: height)
        }
    }
}

/// 休息进度环（系统驱动，锁屏上会自己走）。
struct BojiLiveRestRing: View {
    let start: Date
    let end: Date
    var lineWidth: CGFloat = 3

    var body: some View {
        ProgressView(timerInterval: min(start, end)...end, countsDown: true) {
            EmptyView()
        } currentValueLabel: {
            EmptyView()
        }
        .progressViewStyle(.circular)
        .tint(BojiLivePalette.rest)
    }
}

private func restStart(_ state: TrainingActivityAttributes.ContentState, end: Date) -> Date {
    if let start = state.restStartedAt, start < end { return start }
    return end.addingTimeInterval(-Double(max(1, state.restSeconds)))
}

private func cardioSymbol(_ machine: String?) -> String {
    let name = machine ?? ""
    if name.contains("单车") || name.contains("骑行") { return "figure.indoor.cycle" }
    if name.contains("椭圆") { return "figure.elliptical" }
    if name.contains("划船") { return "figure.rower" }
    if name.contains("滑雪") { return "figure.skiing.crosscountry" }
    if name.contains("楼梯") || name.contains("爬楼") { return "figure.stair.stepper" }
    if name.contains("跳绳") { return "figure.jumprope" }
    if name.contains("泳") { return "figure.pool.swim" }
    if name.contains("跑步") || name.contains("跑台") || name.contains("慢跑") || name.contains("室内跑") || name.contains("户外跑") || name.contains("爬坡") { return "figure.walk.treadmill" }
    return "figure.mixed.cardio"
}

private func liveActivityURL(mode: TrainingActivityAttributes.ContentState.Mode, dateKey: String?) -> URL? {
    var components = URLComponents()
    components.scheme = "bojiclub"
    switch mode {
    case .cardio:
        components.host = "cardio"
    case .run:
        components.host = "run"
    case .strength:
        components.host = "training"
        if let dateKey { components.queryItems = [URLQueryItem(name: "date", value: dateKey)] }
    }
    return components.url
}

private func trainingURL(_ dateKey: String?) -> URL? {
    var components = URLComponents()
    components.scheme = "bojiclub"
    components.host = "training"
    if let dateKey { components.queryItems = [URLQueryItem(name: "date", value: dateKey)] }
    return components.url
}

/// 小号标签 + 大号数字。
private struct BojiLiveStat: View {
    let label: String
    let value: String
    var unit: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value).font(BojiLiveFont.number(18))
                if !unit.isEmpty {
                    Text(unit).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
    }
}

/// 深 / 浅都清楚的小胶囊按钮（锁屏、灵动岛共用）。
private struct BojiLivePillLabel: View {
    let title: String
    var prominent = false

    var body: some View {
        Text(title)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(prominent ? Color(uiColor: .systemBackground) : Color.primary)
            .padding(.horizontal, 14)
            .frame(height: 34)
            .background(prominent ? Color.primary : Color.primary.opacity(0.1), in: Capsule())
    }
}

// MARK: - 锁屏

struct BojiLiveLockScreenView: View {
    let state: TrainingActivityAttributes.ContentState
    var isStale: Bool = false

    private var restJustEnded: Bool {
        state.restEndsAt != nil && (isStale || !state.isResting())
    }

    var body: some View {
        Group {
            switch state.activityMode {
            case .strength: strength
            case .run: run
            case .cardio: cardio
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
    }

    // 力量
    private var strength: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(state.currentExerciseName ?? state.workoutName)
                    .font(.system(size: 17, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 8)
                if state.isPaused {
                    Text("已暂停").font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
                }
                BojiLiveElapsed(state: state)
                    .font(BojiLiveFont.number(15))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: 70, alignment: .trailing)
            }

            if !isStale, let end = state.restEndsAt, state.isResting() {
                HStack(spacing: 14) {
                    BojiLiveRestRing(start: restStart(state, end: end), end: end)
                        .frame(width: 34, height: 34)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("休息").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                        Text(timerInterval: Date()...end, countsDown: true)
                            .font(BojiLiveFont.number(30))
                            .foregroundStyle(BojiLivePalette.rest)
                    }
                    Spacer(minLength: 6)
                    if #available(iOS 17.0, *) {
                        Button(intent: ExtendRestIntent()) { BojiLivePillLabel(title: "+30 秒") }
                            .buttonStyle(.plain)
                        Button(intent: SkipRestIntent()) { BojiLivePillLabel(title: "跳过") }
                            .buttonStyle(.plain)
                    } else {
                        Text("打开训练").font(.caption).foregroundStyle(.secondary)
                    }
                }
            } else if let paused = state.restPausedRemaining {
                HStack {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("休息已暂停").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                        Text(String(format: "%02d:%02d", paused / 60, paused % 60))
                            .font(BojiLiveFont.number(30))
                            .foregroundStyle(BojiLivePalette.rest)
                    }
                    Spacer()
                }
            } else {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 0) {
                        if let set = state.currentSetNumber {
                            Text(restJustEnded ? "休息结束  第 \(set) 组" : "第 \(set) 组")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(restJustEnded ? BojiLivePalette.accent : .secondary)
                        } else if restJustEnded {
                            Text("休息结束")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(BojiLivePalette.accent)
                        }
                        Text(targetText)
                            .font(BojiLiveFont.number(26))
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                    }
                    Spacer(minLength: 6)
                    if #available(iOS 17.0, *) {
                        if let key = state.currentSetKey, !state.isPaused {
                            Button(intent: CompleteCurrentSetIntent(setKey: key)) {
                                BojiLivePillLabel(title: "完成", prominent: true)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("完成这一组")
                        }
                    } else {
                        if !state.isPaused { Text("打开训练").font(.caption).foregroundStyle(.secondary) }
                    }
                }
            }

            HStack(spacing: 10) {
                BojiLiveSegmentBar(done: state.completedSets, total: state.totalSets)
                Text("\(state.completedSets)/\(state.totalSets)")
                    .font(BojiLiveFont.number(13))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var targetText: String {
        guard let text = state.currentTargetText, !text.isEmpty else { return "\(state.completedSets) / \(state.totalSets) 组" }
        // 「24 kg × 8 次」→「24 kg × 8」：大号数字后面不再拖一个「次」。
        return text.hasSuffix(" 次") && text.contains("×") ? String(text.dropLast(2)) : text
    }

    // 跑步
    private var run: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "figure.run").font(.system(size: 14, weight: .semibold)).foregroundStyle(BojiLivePalette.accent)
                Text(state.runAutoPaused == true ? "自动暂停" : (state.isPaused ? "已暂停" : state.workoutName))
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                Spacer()
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(String(format: "%.2f", state.runDistanceKM ?? 0))
                    .font(BojiLiveFont.number(38))
                Text("公里").font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary)
            }
            HStack(spacing: 22) {
                BojiLiveStat(label: "配速", value: state.runPaceLabel ?? "—")
                BojiLiveStat(label: "心率", value: (state.runHeartRate ?? 0) > 0 ? "\(state.runHeartRate!)" : "—")
                VStack(alignment: .leading, spacing: 1) {
                    Text("用时").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    BojiLiveElapsed(state: state).font(BojiLiveFont.number(18))
                }
                Spacer(minLength: 0)
            }
        }
    }

    // 室内有氧
    private var cardio: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: cardioSymbol(state.cardioMachine))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(BojiLivePalette.accent)
                Text(state.cardioMachine ?? state.workoutName)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                if state.isPaused {
                    Text("已暂停").font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
                }
                Spacer()
            }
            BojiLiveElapsed(state: state)
                .font(BojiLiveFont.number(38))
            HStack(spacing: 22) {
                BojiLiveStat(label: "心率", value: state.cardioHeartRate.map { "\($0)" } ?? "—")
                BojiLiveStat(label: "千卡", value: "\(state.cardioCalories ?? 0)")
                if let km = state.cardioDistanceKM {
                    BojiLiveStat(label: "距离", value: String(format: "%.2f", km), unit: "公里")
                }
                Spacer(minLength: 0)
            }
        }
    }
}

// MARK: - 灵动岛

struct BojiLiveIslandTitle: View {
    let state: TrainingActivityAttributes.ContentState

    var body: some View {
        HStack(spacing: 6) {
            switch state.activityMode {
            case .strength:
                Text(state.currentExerciseName ?? state.workoutName)
            case .run:
                Image(systemName: "figure.run").foregroundStyle(BojiLivePalette.accent)
                Text(state.isPaused ? "已暂停" : "跑步")
            case .cardio:
                Image(systemName: cardioSymbol(state.cardioMachine)).foregroundStyle(BojiLivePalette.accent)
                Text(state.cardioMachine ?? state.workoutName)
            }
        }
        .font(.system(size: 15, weight: .semibold))
        .lineLimit(1)
    }
}

struct BojiLiveIslandBottom: View {
    let state: TrainingActivityAttributes.ContentState
    var isStale: Bool = false

    private var restJustEnded: Bool {
        state.restEndsAt != nil && (isStale || !state.isResting())
    }

    var body: some View {
        switch state.activityMode {
        case .strength:
            VStack(alignment: .leading, spacing: 8) {
                if !isStale, let end = state.restEndsAt, state.isResting() {
                    HStack(spacing: 12) {
                        BojiLiveRestRing(start: restStart(state, end: end), end: end)
                            .frame(width: 28, height: 28)
                        Text(timerInterval: Date()...end, countsDown: true)
                            .font(BojiLiveFont.number(28))
                            .foregroundStyle(BojiLivePalette.rest)
                        Spacer(minLength: 4)
                        if #available(iOS 17.0, *) {
                            Button(intent: ExtendRestIntent()) { BojiLivePillLabel(title: "+30 秒") }.buttonStyle(.plain)
                            Button(intent: SkipRestIntent()) { BojiLivePillLabel(title: "跳过") }.buttonStyle(.plain)
                        } else {
                            Text("打开训练").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                } else {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 0) {
                            if let set = state.currentSetNumber {
                                Text(restJustEnded ? "休息结束  第 \(set) 组" : "第 \(set) 组")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(restJustEnded ? BojiLivePalette.accent : .secondary)
                            } else if restJustEnded {
                                Text("休息结束")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(BojiLivePalette.accent)
                            }
                            Text(target)
                                .font(BojiLiveFont.number(24))
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                        }
                        Spacer(minLength: 4)
                        if #available(iOS 17.0, *) {
                            if let key = state.currentSetKey, !state.isPaused {
                                Button(intent: CompleteCurrentSetIntent(setKey: key)) {
                                    BojiLivePillLabel(title: "完成", prominent: true)
                                }
                                .buttonStyle(.plain)
                            }
                        } else {
                            if !state.isPaused { Text("打开训练").font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
                BojiLiveSegmentBar(done: state.completedSets, total: state.totalSets, height: 3)
            }
        case .run:
            HStack(spacing: 18) {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(String(format: "%.2f", state.runDistanceKM ?? 0)).font(BojiLiveFont.number(28))
                    Text("公里").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                BojiLiveStat(label: "配速", value: state.runPaceLabel ?? "—")
                BojiLiveStat(label: "心率", value: (state.runHeartRate ?? 0) > 0 ? "\(state.runHeartRate!)" : "—")
            }
        case .cardio:
            HStack(spacing: 18) {
                BojiLiveElapsed(state: state).font(BojiLiveFont.number(28))
                Spacer(minLength: 4)
                BojiLiveStat(label: "心率", value: state.cardioHeartRate.map { "\($0)" } ?? "—")
                BojiLiveStat(label: "千卡", value: "\(state.cardioCalories ?? 0)")
            }
        }
    }

    private var target: String {
        guard let text = state.currentTargetText, !text.isEmpty else { return "\(state.completedSets) / \(state.totalSets) 组" }
        return text.hasSuffix(" 次") && text.contains("×") ? String(text.dropLast(2)) : text
    }
}

/// 收起 / 最小态左边：力量是组数环（休息时换成休息环），跑步 / 有氧是图标。
struct BojiLiveCompactLeading: View {
    let state: TrainingActivityAttributes.ContentState
    var isStale: Bool = false

    var body: some View {
        switch state.activityMode {
        case .strength:
            if !isStale, let end = state.restEndsAt, state.isResting() {
                BojiLiveRestRing(start: restStart(state, end: end), end: end)
                    .frame(width: 18, height: 18)
            } else {
                ProgressView(value: state.totalSets > 0 ? min(1, Double(state.completedSets) / Double(state.totalSets)) : 0)
                    .progressViewStyle(.circular)
                    .tint(BojiLivePalette.accent)
                    .frame(width: 18, height: 18)
            }
        case .run:
            Image(systemName: "figure.run").foregroundStyle(BojiLivePalette.accent)
        case .cardio:
            Image(systemName: cardioSymbol(state.cardioMachine)).foregroundStyle(BojiLivePalette.accent)
        }
    }
}

/// 收起时右边：力量平时「9/22」、休息时主题色倒计时；跑步是距离；有氧是时长。
struct BojiLiveCompactTrailing: View {
    let state: TrainingActivityAttributes.ContentState
    var isStale: Bool = false

    var body: some View {
        Group {
            switch state.activityMode {
            case .strength:
                if !isStale, let end = state.restEndsAt, state.isResting() {
                    Text(timerInterval: Date()...end, countsDown: true)
                        .foregroundStyle(BojiLivePalette.accent)
                        .multilineTextAlignment(.trailing)
                } else {
                    Text("\(state.completedSets)/\(state.totalSets)")
                }
            case .run:
                Text(String(format: "%.2f", state.runDistanceKM ?? 0))
            case .cardio:
                BojiLiveElapsed(state: state)
            }
        }
        .font(BojiLiveFont.number(14))
        .frame(maxWidth: 52, alignment: .trailing)
    }
}

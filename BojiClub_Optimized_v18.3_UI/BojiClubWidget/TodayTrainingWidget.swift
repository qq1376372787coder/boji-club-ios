import UIKit
import SwiftUI
import WidgetKit

// MARK: - Provider & Entry

struct TrainingWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: TrainingWidgetSnapshot
}

struct TrainingWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> TrainingWidgetEntry {
        TrainingWidgetEntry(date: .now, snapshot: Self.sampleSnapshot)
    }

    func getSnapshot(in context: Context, completion: @escaping (TrainingWidgetEntry) -> Void) {
        completion(TrainingWidgetEntry(date: .now, snapshot: context.isPreview ? Self.sampleSnapshot : Self.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TrainingWidgetEntry>) -> Void) {
        let now = Date()
        let saved = Self.snapshots()
        var entries = [TrainingWidgetEntry(date: now, snapshot: Self.load())]
        for value in saved {
            if let date = TrainingWidgetDates.date(value.date), date > now {
                entries.append(TrainingWidgetEntry(date: date, snapshot: value))
            }
        }
        entries.sort { $0.date < $1.date }
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(15 * 60))))
    }

    private static var sampleSnapshot: TrainingWidgetSnapshot {
        TrainingWidgetSnapshot(
            date: TrainingWidgetDates.key(Date()),
            workoutName: "胸与三头力量",
            completedSets: 8,
            totalSets: 16,
            calories: 1380,
            protein: 96,
            mealCount: 2,
            updatedAt: Date(),
            knownMealCount: 2,
            carbs: 152,
            fat: 42,
            calorieTarget: 2100,
            proteinTarget: 135,
            carbsTarget: 230,
            fatTarget: 65,
            weeklyTrainedDays: 3,
            weeklyTargetDays: 4,
            weeklyFlags: [true, false, true, true, false, false, false],
            streakDays: 5,
            exerciseNames: ["平板哑铃卧推", "上斜哑铃卧推", "绳索夹胸", "绳索下压"],
            steps: 7840,
            sleepHours: 7.4
        )
    }

    private static func snapshots() -> [TrainingWidgetSnapshot] {
        let shared = UserDefaults(suiteName: "group.com.bojiclub.shared")
        if let data = shared?.data(forKey: "training.snapshots.v2"),
           let cache = try? JSONDecoder().decode(TrainingWidgetCache.self, from: data) {
            return cache.snapshots
        }
        if let data = shared?.data(forKey: "training.snapshot"),
           let value = try? JSONDecoder().decode(TrainingWidgetSnapshot.self, from: data) {
            return [value]
        }
        return []
    }

    private static func load() -> TrainingWidgetSnapshot {
        let key = TrainingWidgetDates.key(Date())
        return snapshots().first(where: { $0.date == key }) ?? TrainingWidgetSnapshot(date: key, workoutName: "打开 App 更新今日记录")
    }
}

// MARK: - 共享视觉与深链工具

enum BojiWidgetURL {
    static let training = URL(string: "bojiclub://training")!
    static let mealCamera = URL(string: "bojiclub://meal-camera")!
    static let meal = URL(string: "bojiclub://meal")!
    static let records = URL(string: "bojiclub://records")!
}

enum BojiWidgetTheme {
    static let emerald = Color(red: 0.10, green: 0.68, blue: 0.44)
    static let amber = Color(red: 0.90, green: 0.56, blue: 0.14)
    static let slateBlue = Color(red: 0.25, green: 0.50, blue: 0.88)

    static let accent = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 0.94, alpha: 1) : UIColor(white: 0.10, alpha: 1)
    })

    static func surface(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(white: 0.10) : Color(uiColor: .secondarySystemGroupedBackground)
    }

    static func subtle(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(white: 0.17) : Color(uiColor: .tertiarySystemGroupedBackground)
    }

    static func accent(for kind: String, scheme: ColorScheme) -> Color {
        switch kind {
        case "cat": return Color(red: 0.957, green: 0.561, blue: 0.694)
        case "dog": return Color(red: 0.961, green: 0.620, blue: 0.259)
        case "octopus": return Color(red: 0.486, green: 0.549, blue: 0.973)
        default: return scheme == .dark ? Color(white: 0.95) : Color(white: 0.10)
        }
    }

    static func badge(for kind: String) -> String {
        switch kind {
        case "cat": return "pawprint.fill"
        case "dog": return "dog.fill"
        case "octopus": return "drop.fill"
        default: return "circle.grid.cross"
        }
    }

    static func themeKind() -> String {
        UserDefaults(suiteName: "group.com.bojiclub.shared")?.string(forKey: "boji.theme.kind.v1") ?? "minimalLab"
    }
}

// MARK: - BUILD185 #11：小组件重新设计
//
// 原来 7 个组件各是各的样式：渐变、双圆环、图标堆叠、一行一行的说明文字。
// 现在 4 个，同一套语言：系统背景（深色 / 着色模式自动适配），只有两种字——New York 大数字 + 系统小字；
// 主题色只用在进度和「今天」上（`.widgetAccentable()`，着色模式下也看得出主次）。
// · 今天（小 / 中）：大号「9/22」组 + 分段进度条；中号右半是接下来的动作，日报写好时右下角一行「日报已写好」。
// · 本周（中 / 大）：7 根柱子（高度 = 当天容量），今天一根用主题色；大号加本周容量、连续天数。
// · 饮食（小 / 中）：大号「还能吃 820」千卡 + 蛋白、碳水、脂肪三条细进度。
// · 锁屏（圆形 / 矩形 / 单行）：组数环；「胸、三头 9/22 组」+ 进度条；「今天 9/22 组」。

enum BojiWidgetFont {
    static func number(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .serif).monospacedDigit()
    }
    static let label = Font.system(size: 12, weight: .medium)
}

/// 「周三」。
private func widgetWeekday(_ date: Date) -> String {
    let labels = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
    let weekday = TrainingWidgetDates.calendar.component(.weekday, from: date)
    return labels[max(0, min(6, weekday - 1))]
}

private func widgetAccent(_ scheme: ColorScheme) -> Color {
    let kind = BojiWidgetTheme.themeKind()
    if ["cat", "dog", "octopus"].contains(kind) { return BojiWidgetTheme.accent(for: kind, scheme: scheme) }
    // 极简主题的强调色是墨色，和文字分不开：用 logo 里的雾蓝。
    return scheme == .dark ? Color(red: 0.58, green: 0.70, blue: 0.86) : Color(red: 0.36, green: 0.50, blue: 0.72)
}

/// 每组一段的分段条；组数太多时退成一整条。
private struct WidgetSegmentBar: View {
    let done: Int
    let total: Int
    let accent: Color
    var height: CGFloat = 4

    var body: some View {
        if total > 0 && total <= 24 {
            HStack(spacing: 2) {
                ForEach(0..<total, id: \.self) { index in
                    if index < done {
                        Capsule().fill(accent).frame(height: height).widgetAccentable()
                    } else {
                        Capsule().fill(Color.primary.opacity(0.12)).frame(height: height)
                    }
                }
            }
        } else {
            WidgetLineBar(progress: total > 0 ? Double(done) / Double(total) : 0, accent: accent, height: height)
        }
    }
}

private struct WidgetLineBar: View {
    let progress: Double
    let accent: Color
    var height: CGFloat = 4

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.12))
                Capsule().fill(accent)
                    .frame(width: max(progress > 0 ? height : 0, geo.size.width * CGFloat(min(1, max(0, progress)))))
                    .widgetAccentable()
            }
        }
        .frame(height: height)
    }
}

/// 今天的主数字：力量「9/22 组」；纯有氧「30 分钟」；休息日「休息」；没安排「—」。
private struct WidgetTodayHero: View {
    let snapshot: TrainingWidgetSnapshot
    let date: Date
    let accent: Color
    var big: CGFloat = 40

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(widgetWeekday(date)).font(BojiWidgetFont.label).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if snapshot.strengthTotal > 0 && snapshot.strengthCompleted >= snapshot.strengthTotal {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(accent)
                        .widgetAccentable()
                }
            }
            Spacer(minLength: 0)
            if snapshot.strengthTotal > 0 {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text("\(snapshot.strengthCompleted)").font(BojiWidgetFont.number(big))
                    Text("/\(snapshot.strengthTotal) 组").font(BojiWidgetFont.number(big * 0.42, weight: .regular)).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            } else if snapshot.isCardioOnlyDay {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text("\(snapshot.cardioMinutes ?? 0)").font(BojiWidgetFont.number(big))
                    Text("分钟").font(BojiWidgetFont.label).foregroundStyle(.secondary)
                }
            } else if snapshot.isRestDay == true {
                Text("休息").font(BojiWidgetFont.number(big * 0.8))
            } else {
                Text("—").font(BojiWidgetFont.number(big * 0.8)).foregroundStyle(.secondary)
            }
            Text(subtitle)
                .font(BojiWidgetFont.label)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            if snapshot.strengthTotal > 0 {
                WidgetSegmentBar(done: snapshot.strengthCompleted, total: snapshot.strengthTotal, accent: accent)
            } else if snapshot.isCardioOnlyDay {
                WidgetLineBar(progress: 1, accent: accent)
            }
        }
    }

    private var subtitle: String {
        if let focus = snapshot.focusTitle, !focus.isEmpty { return focus }
        if snapshot.isCardioOnlyDay { return "有氧" }
        if snapshot.isRestDay == true { return "好好恢复" }
        return "今天没有安排"
    }
}

struct TodayTrainingWidgetView: View {
    let entry: TrainingWidgetEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme

    private var brief: BojiReportBrief? {
        guard let value = BojiReportBriefStore.load(), value.date == TrainingWidgetDates.key(entry.date), !value.headline.isEmpty else { return nil }
        return value
    }

    var body: some View {
        let accent = widgetAccent(scheme)
        Group {
            if family == .systemMedium {
                HStack(alignment: .top, spacing: 16) {
                    WidgetTodayHero(snapshot: entry.snapshot, date: entry.date, accent: accent, big: 40)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    exerciseList(accent: accent)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                WidgetTodayHero(snapshot: entry.snapshot, date: entry.date, accent: accent, big: 38)
            }
        }
        .bojiWidgetBackground()
        .widgetURL(BojiWidgetURL.training)
    }

    @ViewBuilder
    private func exerciseList(accent: Color) -> some View {
        let names = entry.snapshot.exerciseNames ?? []
        VStack(alignment: .leading, spacing: 7) {
            if names.isEmpty {
                Spacer(minLength: 0)
                Text(entry.snapshot.isRestDay == true ? "今天休息" : "打开薄肌排一练")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(names.prefix(brief == nil ? 4 : 3).enumerated()), id: \.offset) { index, name in
                    let done = entry.snapshot.exerciseDone?[safe: index] ?? 0
                    let total = entry.snapshot.exerciseTotal?[safe: index] ?? 0
                    HStack(spacing: 6) {
                        Text(name)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(total > 0 && done >= total ? .secondary : .primary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if total > 0 && done >= total {
                            Image(systemName: "checkmark")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(accent)
                                .widgetAccentable()
                        } else if total > 0 {
                            Text("\(done)/\(total)")
                                .font(BojiWidgetFont.number(12, weight: .regular))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Spacer(minLength: 0)
            if brief != nil {
                Text("日报已写好")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accent)
                    .widgetAccentable()
            }
        }
    }
}

struct TodayTrainingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "BojiClubTodayTraining", provider: TrainingWidgetProvider()) { entry in
            TodayTrainingWidgetView(entry: entry)
        }
        .configurationDisplayName("今天")
        .description("今天练了几组，接下来练什么。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: 本周

struct WeeklyRhythmWidgetView: View {
    let entry: TrainingWidgetEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme

    private static let labels = ["一", "二", "三", "四", "五", "六", "日"]

    var body: some View {
        let accent = widgetAccent(scheme)
        let snapshot = entry.snapshot
        let flags = snapshot.weeklyFlags ?? Array(repeating: false, count: 7)
        let volumes = snapshot.weeklyVolumes ?? flags.map { $0 ? 1 : 0 }
        let peak = max(1, volumes.max() ?? 1)
        let todayIndex = (TrainingWidgetDates.calendar.component(.weekday, from: entry.date) + 5) % 7
        let large = family == .systemLarge
        VStack(alignment: .leading, spacing: large ? 14 : 10) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("本周").font(BojiWidgetFont.label).foregroundStyle(.secondary)
                Text("\(snapshot.weeklyTrainedDays ?? flags.filter { $0 }.count)").font(BojiWidgetFont.number(large ? 34 : 28))
                Text("练").font(BojiWidgetFont.label).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if let target = snapshot.weeklyTargetDays {
                    Text("目标 \(target) 练").font(BojiWidgetFont.label).foregroundStyle(.secondary)
                }
            }
            HStack(alignment: .bottom, spacing: large ? 12 : 8) {
                ForEach(0..<7, id: \.self) { index in
                    let value = index < volumes.count ? volumes[index] : 0
                    let isToday = index == todayIndex
                    VStack(spacing: 5) {
                        GeometryReader { geo in
                            VStack {
                                Spacer(minLength: 0)
                                if value > 0 {
                                    let bar = RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    if isToday {
                                        bar.fill(accent).frame(height: max(6, geo.size.height * CGFloat(value / peak))).widgetAccentable()
                                    } else {
                                        bar.fill(Color.primary.opacity(0.75)).frame(height: max(6, geo.size.height * CGFloat(value / peak)))
                                    }
                                } else {
                                    Capsule().fill(Color.primary.opacity(isToday ? 0.3 : 0.12)).frame(height: 3)
                                }
                            }
                        }
                        Text(Self.labels[index])
                            .font(.system(size: 11, weight: isToday ? .semibold : .medium))
                            .foregroundStyle(isToday ? Color.primary : Color.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            if large {
                let total = volumes.reduce(0, +)
                HStack(spacing: 22) {
                    stat("本周容量", total >= 1000 ? String(format: "%.1f", total / 1000) : "\(Int(total))", unit: total >= 1000 ? "吨" : "kg")
                    stat("连续", "\(snapshot.streakDays ?? 0)", unit: "天")
                    if let steps = snapshot.steps { stat("今天步数", steps.formatted(), unit: "") }
                    Spacer(minLength: 0)
                }
            }
        }
        .bojiWidgetBackground()
        .widgetURL(BojiWidgetURL.records)
    }

    private func stat(_ label: String, _ value: String, unit: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value).font(BojiWidgetFont.number(20))
                if !unit.isEmpty { Text(unit).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary) }
            }
        }
    }
}

struct WeeklyRhythmWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "BojiClubWeeklyRhythm", provider: TrainingWidgetProvider()) { entry in
            WeeklyRhythmWidgetView(entry: entry)
        }
        .configurationDisplayName("本周")
        .description("这一周每天练了多少。")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

// MARK: 饮食

struct DietMacrosWidgetView: View {
    let entry: TrainingWidgetEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let accent = widgetAccent(scheme)
        let s = entry.snapshot
        let target = s.calorieTarget ?? 2000
        let left = Int((target - s.calories).rounded())
        let macros: [(String, Double, Double)] = [
            ("蛋白", s.protein, s.proteinTarget ?? 0),
            ("碳水", s.carbs ?? 0, s.carbsTarget ?? 0),
            ("脂肪", s.fat ?? 0, s.fatTarget ?? 0)
        ]
        HStack(alignment: .top, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text(left >= 0 ? "还能吃" : "超出").font(BojiWidgetFont.label).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text("\(abs(left))").font(BojiWidgetFont.number(family == .systemSmall ? 34 : 38))
                    Text("千卡").font(BojiWidgetFont.label).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                WidgetLineBar(progress: s.calorieProgress, accent: accent)
                if family == .systemSmall {
                    HStack(spacing: 6) {
                        ForEach(macros.indices, id: \.self) { i in
                            let item = macros[i]
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.0).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                                WidgetLineBar(progress: item.2 > 0 ? item.1 / item.2 : 0, accent: Color.primary.opacity(0.7), height: 3)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if family == .systemMedium {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(macros.indices, id: \.self) { i in
                        let item = macros[i]
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(item.0).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                                Spacer(minLength: 4)
                                Text("\(Int(item.1.rounded()))").font(BojiWidgetFont.number(15))
                                if item.2 > 0 {
                                    Text("/\(Int(item.2.rounded())) g").font(.system(size: 11)).foregroundStyle(.secondary)
                                }
                            }
                            WidgetLineBar(progress: item.2 > 0 ? item.1 / item.2 : 0, accent: Color.primary.opacity(0.7), height: 3)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .bojiWidgetBackground()
        .widgetURL(BojiWidgetURL.meal)
    }
}

struct DietMacrosWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "BojiClubDietMacros", provider: TrainingWidgetProvider()) { entry in
            DietMacrosWidgetView(entry: entry)
        }
        .configurationDisplayName("饮食")
        .description("今天还能吃多少，蛋白够不够。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: 锁屏

struct LockScreenStatusWidgetView: View {
    let entry: TrainingWidgetEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let s = entry.snapshot
        let progress = s.strengthTotal > 0 ? Double(s.strengthCompleted) / Double(s.strengthTotal) : (s.isCardioOnlyDay ? 1 : 0)
        Group {
            switch family {
            case .accessoryCircular:
                Gauge(value: min(1, max(0, progress))) {
                    EmptyView()
                } currentValueLabel: {
                    Text(s.strengthTotal > 0 ? "\(s.strengthCompleted)" : (s.isRestDay == true ? "休" : "—"))
                        .font(BojiWidgetFont.number(16))
                }
                .gaugeStyle(.accessoryCircularCapacity)
                .widgetAccentable()
            case .accessoryInline:
                if s.strengthTotal > 0 {
                    Text("今天 \(s.strengthCompleted)/\(s.strengthTotal) 组")
                } else if s.isCardioOnlyDay {
                    Text("今天有氧 \(s.cardioMinutes ?? 0) 分钟")
                } else {
                    Text(s.isRestDay == true ? "今天休息" : "今天还没安排")
                }
            default:
                VStack(alignment: .leading, spacing: 3) {
                    Text(s.focusTitle ?? (s.isRestDay == true ? "休息日" : "今天"))
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        if s.strengthTotal > 0 {
                            Text("\(s.strengthCompleted)").font(BojiWidgetFont.number(22))
                            Text("/\(s.strengthTotal) 组").font(.system(size: 12, weight: .medium))
                        } else if s.isCardioOnlyDay {
                            Text("\(s.cardioMinutes ?? 0)").font(BojiWidgetFont.number(22))
                            Text("分钟").font(.system(size: 12, weight: .medium))
                        } else {
                            Text("—").font(BojiWidgetFont.number(22))
                        }
                    }
                    Gauge(value: min(1, max(0, progress))) { EmptyView() }
                        .gaugeStyle(.accessoryLinearCapacity)
                        .widgetAccentable()
                }
            }
        }
        .bojiWidgetBackground(accessory: true)
        .widgetURL(BojiWidgetURL.training)
    }
}

struct LockScreenStatusWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "BojiClubLockStatus", provider: TrainingWidgetProvider()) { entry in
            LockScreenStatusWidgetView(entry: entry)
        }
        .configurationDisplayName("今天的训练")
        .description("在锁屏上看今天练了几组。")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

private extension View {
    @ViewBuilder func bojiWidgetBackground(accessory: Bool = false) -> some View {
        if #available(iOS 17, *) {
            if accessory { containerBackground(.fill.tertiary, for: .widget) }
            else { containerBackground(for: .widget) { Color(uiColor: .systemBackground) } }
        } else if accessory {
            self
        } else {
            padding().frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(uiColor: .systemBackground))
        }
    }
}

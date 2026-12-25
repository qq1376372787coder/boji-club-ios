import SwiftUI
import UIKit
import CoreText

// MARK: - BUILD189 #5：饮食手账（书签细卡 + 一天一页的今天 / 这一周 / 这个月）
//
// 从 BojiRecordsDashboard.swift 拆出来。几处共用的小部件仍留在原文件：
// BojiMealCutoutThumbView、BojiMealCutoutImageCache、BojiWashiTape、BojiMealTint、BojiJournalGrain、
// BojiPageCurlView、BojiEditorialFont 和三套食光海报模板。

// MARK: - 手写体：缺字整句换楷体

extension BojiEditorialFont {
    /// 手账里的手写字。站酷快乐体有缺字（比如「腩」），系统只会把缺的那一个字换成别的字体，一句话两种字很突兀。
    /// 先查这句话里每个字在快乐体里有没有字形；只要缺一个，整句换成楷体（沿用 chineseHandwritten 的兜底顺序）。
    /// 结果按字符串缓存。
    static func handwritten(_ text: String, size: CGFloat) -> Font {
        if BojiHandwrittenCoverage.shared.covers(text) {
            return .custom(BojiHandwrittenCoverage.fontName, size: size)
        }
        return chineseHandwritten(size: size)
    }
}

/// 「快乐体能不能把这句话完整写出来」的判断与缓存。
final class BojiHandwrittenCoverage {
    static let shared = BojiHandwrittenCoverage()
    static let fontName = "ZCOOLKuaiLe-Regular"
    private static let ignored = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)

    private let lock = NSLock()
    private var cache: [String: Bool] = [:]
    private var font: CTFont?
    private var fontResolved = false

    func covers(_ text: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if let hit = cache[text] { return hit }
        if !fontResolved {
            fontResolved = true
            if let ui = UIFont(name: Self.fontName, size: 17) {
                font = CTFontCreateWithName(ui.fontName as CFString, 17, nil)
            }
        }
        let result: Bool
        if let font {
            var units: [UniChar] = []
            // 空白和标点不算：标点缺字形时系统回退影响很小，不值得为一个逗号把整句换成楷体。
            for scalar in text.unicodeScalars where !Self.ignored.contains(scalar) {
                units.append(contentsOf: String(scalar).utf16)
            }
            if units.isEmpty {
                result = true
            } else {
                var glyphs = [CGGlyph](repeating: 0, count: units.count)
                result = CTFontGetGlyphsForCharacters(font, units, &glyphs, units.count)
            }
        } else {
            // 没打包快乐体：整句用楷体兜底。
            result = false
        }
        if cache.count > 600 { cache.removeAll() }
        cache[text] = result
        return result
    }
}

// MARK: - 书名

enum BojiDietJournalTitleStore {
    private static let key = "boji.diet.journal.customTitle.v1"
    static func resolvedTitle(nickname: String) -> String {
        if let custom = UserDefaults.standard.string(forKey: key)?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            return custom
        }
        let clean = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? "我的食光图册" : "\(clean)的食光图册"
    }
    static func save(_ title: String) {
        UserDefaults.standard.set(title, forKey: key)
    }
    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}

// MARK: - 饮食页卡片：书签（约 78pt）

/// BUILD191 #4：今天的手账卡改成系统玻璃材质（iOS 26 液态玻璃，低版本 ultraThinMaterial），去掉纸渐变、纸纹、红丝带和邮戳。
/// 左：大号圆体日期「26」+「十一月 · 周四」；中：空状态 3 枚浮动的玻璃圆片 / 有照片时 3 张抠图贴纸叠放（带透视和阴影）；
/// 右：「今天收了 3 页 · 1,240 千卡」，空状态是「拍下第一餐，开始今天的手账」+ 玻璃相机按钮（直接拍照）。
/// 整张卡点开就是手账。深色模式下玻璃自动变暗，不另写一套。
struct BojiDietJournalBookmarkCard: View {
    let date: Date
    let dayLog: DayLog
    let target: NutritionTarget
    /// 空状态右边的相机按钮：直接拍照记一餐。nil 时不显示按钮（只读场景）。
    var onCamera: (() -> Void)? = nil
    var onOpen: () -> Void
    @EnvironmentObject private var store: AppStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(date: Date, dayLog: DayLog, target: NutritionTarget, onCamera: (() -> Void)? = nil, onOpen: @escaping () -> Void) {
        self.date = date
        self.dayLog = dayLog
        self.target = target
        self.onCamera = onCamera
        self.onOpen = onOpen
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 22, style: .continuous) }

    var body: some View {
        let files = Array(dayLog.meals.compactMap { meal -> URL? in
            meal.photoFilename == nil ? nil : store.photoFile(for: meal)
        }.prefix(3))
        let isEmpty = dayLog.meals.isEmpty
        let isToday = ClubDates.calendar.isDateInToday(date)
        let dayWord = isToday ? "今天" : "这天"
        let headline = isEmpty
            ? (isToday ? "拍下第一餐" : "这天没有记录")
            : "\(dayWord)收了 \(dayLog.meals.count) 页"
        let kcal = Int(dayLog.calories.rounded())
        let proteinOK = dayLog.protein > 0 && dayLog.protein >= target.targetProteinGrams * 0.85
        let detail = isEmpty
            ? (isToday ? "开始今天的手账" : "点开看看其它天")
            : "\(kcal.formatted()) 千卡" + (proteinOK ? "  蛋白够了" : "")

        HStack(spacing: 14) {
            dateBlock
            stickerStack(files)
            VStack(alignment: .leading, spacing: 3) {
                Text(headline)
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .foregroundStyle(BojiColor.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text(detail)
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(BojiColor.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Spacer(minLength: 4)
            if isEmpty, isToday, let onCamera {
                Button {
                    BojiHaptics.tick()
                    onCamera()
                } label: {
                    Image(systemName: "camera.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .frame(width: 40, height: 40)
                        .clubGlassEffect(in: Circle())
                }
                .buttonStyle(.bojiTap)
                .accessibilityLabel("拍照记一餐")
            } else {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(BojiColor.textTertiary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 14)
        .frame(maxWidth: .infinity, minHeight: 84, maxHeight: 84, alignment: .leading)
        .background {
            // 玻璃上叠一层很淡的高光，让卡片在白底和深色底上都有边界感。
            shape.fill(
                LinearGradient(colors: [Color.white.opacity(colorScheme == .dark ? 0.06 : 0.35), Color.white.opacity(0)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            )
        }
        .clubGlassEffect(in: shape)
        .overlay {
            shape.strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.10 : 0.55), lineWidth: 0.7)
        }
        .contentShape(shape)
        .onTapGesture { onOpen() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(headline)，\(detail)")
        .accessibilityHint("打开饮食手账")
        .accessibilityAddTraits(.isButton)
    }

    /// 日期：大号圆体「26」+ 一行小字「十一月 · 周四」。
    private var dateBlock: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(ClubDates.label(date, format: "d"))
                .font(.system(size: 30, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(BojiColor.textPrimary)
            Text(ClubDates.label(date, format: "MMMM") + "  " + ClubDates.label(date, format: "EEE"))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(BojiColor.textSecondary)
                .lineLimit(1)
                .fixedSize()
        }
        .frame(minWidth: 48, alignment: .leading)
        .accessibilityHidden(true)
    }

    private func stickerStack(_ files: [URL]) -> some View {
        ZStack(alignment: .leading) {
            if files.isEmpty {
                ForEach(0..<3, id: \.self) { index in
                    BojiJournalGlassOrb191(index: index, animated: !reduceMotion)
                        .offset(x: CGFloat(index) * 22)
                }
            } else {
                ForEach(Array(files.enumerated()), id: \.offset) { index, url in
                    BojiMealCutoutThumbView(fileURL: url, size: 48)
                        .rotation3DEffect(.degrees(Double(index - 1) * -10), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
                        .rotationEffect(.degrees(Double(index - 1) * 6))
                        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.35 : 0.14), radius: 5, y: 3)
                        .offset(x: CGFloat(index) * 22)
                        .zIndex(Double(index))
                }
            }
        }
        .frame(width: 92, height: 60, alignment: .leading)
        .accessibilityHidden(true)
    }
}

/// BUILD191 #4：空手账里的玻璃圆片，轻轻上下浮动（三片错开相位）。开了「减弱动态效果」就静止。
private struct BojiJournalGlassOrb191: View {
    let index: Int
    let animated: Bool

    var body: some View {
        let orb = Circle()
            .fill(Color.white.opacity(0.001))
            .frame(width: 36, height: 36)
            .clubGlassEffect(in: Circle())
            .overlay(Circle().strokeBorder(Color.white.opacity(0.45), lineWidth: 0.6))
            .overlay(alignment: .topLeading) {
                Circle().fill(Color.white.opacity(0.55)).frame(width: 7, height: 7).offset(x: 8, y: 7).blur(radius: 1)
            }
        if animated {
            if #available(iOS 17.0, *) {
                orb.phaseAnimator([0.0, 1.0]) { content, phase in
                    content.offset(y: phase == 0 ? -2.5 : 2.5)
                } animation: { _ in
                    .easeInOut(duration: 1.6 + Double(index) * 0.35)
                }
            } else {
                orb
            }
        } else {
            orb
        }
    }
}

// MARK: - 手账本：一天一页

struct BojiDietJournalBookSheet: View {
    enum BookPeriod: String, CaseIterable, Identifiable {
        case today = "今天"
        case week = "这一周"
        case month = "这个月"
        var id: String { rawValue }
        var daysCount: Int {
            switch self {
            case .today: return 1
            case .week: return 7
            case .month: return 30
            }
        }
    }

    private struct JournalEntry: Identifiable {
        let id: UUID
        let date: Date
        let dateKey: String
        let meal: Meal
    }

    /// 今天 = 封面 + 当天一页；这一周 = 封面 + 7 天 + 本周之最 + 封底；这个月 = 封面 + 日历目录 + 每周一个跨页 + 封底。
    private enum JournalPage {
        case cover
        case day(Date)
        case best
        case calendar
        case week(number: Int, dates: [Date])
        case back
    }

    private struct ExportedPosterItem: Identifiable {
        let id = UUID()
        let image: UIImage
    }

    let anchorDate: Date
    var onRecordMeal: () -> Void
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @State private var period: BookPeriod = .today
    @State private var currentPage = 0
    @State private var exportedPoster: ExportedPosterItem?
    @State private var exportingPoster = false
    @State private var journalTitle = ""
    @State private var showRenameAlert = false
    @State private var renameDraft = ""
    /// BUILD169：分享海报模板。
    @State private var posterTemplate: PosterTemplate = .polaroid

    enum PosterTemplate: String, CaseIterable, Identifiable {
        case polaroid = "拍立得"
        case editorial = "杂志"
        case story = "竖版故事"
        var id: String { rawValue }
    }

    private var resolvedTitle: String {
        let t = journalTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? BojiDietJournalTitleStore.resolvedTitle(nickname: store.state.profile.nickname) : t
    }

    private var periodWord: String { period.rawValue }

    private let emptyCoverText = "拍下一餐，它会变成贴纸，贴在今天这一页"

    private var periodDates: [Date] {
        let cal = ClubDates.calendar
        let end = cal.startOfDay(for: anchorDate)
        return (0..<period.daysCount).reversed().compactMap { cal.date(byAdding: .day, value: -$0, to: end) }
    }

    private var entries: [JournalEntry] {
        var list: [JournalEntry] = []
        for d in periodDates {
            let key = ClubDates.key(d)
            for m in store.log(for: d).meals {
                list.append(JournalEntry(id: m.id, date: d, dateKey: key, meal: m))
            }
        }
        return list
    }

    private var target: NutritionTarget {
        store.reportNutritionTarget(on: anchorDate) ?? NutritionTarget.estimate(store.state.profile)
    }

    private var recordedDaysCount: Int {
        periodDates.filter { !store.log(for: $0).meals.isEmpty }.count
    }

    private var proteinGoalDaysCount: Int {
        periodDates.filter {
            let log = store.log(for: $0)
            return !log.meals.isEmpty && log.protein >= target.targetProteinGrams * 0.85
        }.count
    }

    private var avgDailyCalories: Int {
        let activeDays = periodDates.filter { !store.log(for: $0).meals.isEmpty }
        guard !activeDays.isEmpty else { return 0 }
        let sum = activeDays.reduce(0.0) { $0 + store.log(for: $1).calories }
        return Int((sum / Double(activeDays.count)).rounded())
    }

    private var dateRangeText: String {
        guard let first = periodDates.first, let last = periodDates.last else { return "" }
        if period == .today { return ClubDates.label(last, format: "yyyy年M月d日 EEEE") }
        return "\(ClubDates.label(first, format: "M月d日")) — \(ClubDates.label(last, format: "M月d日"))"
    }

    private var journalPages: [JournalPage] {
        let dates = periodDates
        var list: [JournalPage] = [.cover]
        switch period {
        case .today:
            list.append(.day(dates.last ?? anchorDate))
        case .week:
            for d in dates { list.append(.day(d)) }
            list.append(.best)
            list.append(.back)
        case .month:
            list.append(.calendar)
            var start = 0
            var number = 1
            while start < dates.count {
                let end = min(dates.count, start + 7)
                list.append(.week(number: number, dates: Array(dates[start..<end])))
                start = end
                number += 1
            }
            list.append(.back)
        }
        return list
    }

    private func pageView(_ page: JournalPage, index: Int) -> AnyView {
        switch page {
        case .cover: return AnyView(bookCoverPage)
        case .day(let date): return AnyView(dayPage(date: date, pageNumber: index))
        case .best: return AnyView(bestOfPage)
        case .calendar: return AnyView(calendarIndexPage)
        case .week(let number, let dates): return AnyView(weekSpreadPage(number: number, dates: dates))
        case .back: return AnyView(backCoverPage)
        }
    }

    var body: some View {
        let bookPages = journalPages
        return NavigationStack {
            VStack(spacing: 14) {
                Picker("手账周期", selection: $period) {
                    ForEach(BookPeriod.allCases) { p in
                        Text(p.rawValue).tag(p)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 18)
                .bojiOnChange(of: period) { _, _ in
                    currentPage = 0
                    BojiHaptics.selection()
                }

                // BUILD169：系统卷页翻页（UIPageViewController.pageCurl）；页面按需创建。
                BojiPageCurlView(pageCount: bookPages.count, current: $currentPage) { index -> AnyView in
                    guard bookPages.indices.contains(index) else { return AnyView(Color.clear) }
                    return pageView(bookPages[index], index: index)
                }
                .id(period)

                HStack(spacing: 6) {
                    ForEach(0..<bookPages.count, id: \.self) { index in
                        Capsule()
                            .fill(index == currentPage ? BojiColor.textPrimary : BojiColor.textTertiary.opacity(0.35))
                            .frame(width: index == currentPage ? 16 : 5, height: 5)
                    }
                }
                .animation(.snappy(duration: 0.2), value: currentPage)

                HStack(spacing: 12) {
                    Button {
                        BojiHaptics.light()
                        onRecordMeal()
                    } label: {
                        Label("再记一餐", systemImage: "camera.fill")
                    }
                    .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .regular, fillsWidth: true))

                    Button {
                        guard !exportingPoster else { return }
                        BojiHaptics.tick()
                        Task { await exportBookPosterAsync() }
                    } label: {
                        HStack(spacing: 6) {
                            if exportingPoster {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(BojiColor.invertedInk)
                                Text("正在贴贴纸…")
                            } else {
                                Image(systemName: "square.and.arrow.up")
                                Text("分享这一期")
                            }
                        }
                    }
                    .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .regular, fillsWidth: true))
                    .disabled(exportingPoster)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 12)
            }
            // BUILD170：整页铺一层暖色的桌面底 + 纸纹，翻开就像摊开一本手账。
            .background {
                ZStack {
                    LinearGradient(
                        colors: colorScheme == .dark
                            ? [Color(red: 0.11, green: 0.10, blue: 0.095), Color(red: 0.07, green: 0.065, blue: 0.06)]
                            : [Color(red: 0.958, green: 0.932, blue: 0.892), Color(red: 0.925, green: 0.892, blue: 0.846)],
                        startPoint: .top, endPoint: .bottom
                    )
                    BojiJournalGrain(seed: 3, intensity: 0.8)
                }
                .ignoresSafeArea()
            }
            .navigationTitle(resolvedTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        renameDraft = resolvedTitle
                        showRenameAlert = true
                    } label: {
                        Image(systemName: "pencil")
                            .font(.subheadline.weight(.semibold))
                    }
                    .accessibilityLabel("修改手账标题")
                }
            }
            .onAppear {
                journalTitle = BojiDietJournalTitleStore.resolvedTitle(nickname: store.state.profile.nickname)
            }
            .alert("给手账起个名字", isPresented: $showRenameAlert) {
                TextField("输入你喜欢的书名", text: $renameDraft)
                Button("保存") {
                    let clean = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !clean.isEmpty {
                        BojiDietJournalTitleStore.save(clean)
                        journalTitle = clean
                        BojiHaptics.success()
                    }
                }
                Button("恢复默认") {
                    BojiDietJournalTitleStore.clear()
                    journalTitle = BojiDietJournalTitleStore.resolvedTitle(nickname: store.state.profile.nickname)
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("书名会显示在手账封面和分享海报上。")
            }
            .sheet(item: $exportedPoster) { item in
                NavigationStack {
                    VStack(spacing: 16) {
                        Picker("海报模板", selection: $posterTemplate) {
                            ForEach(PosterTemplate.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .padding(.horizontal, 20)
                        .padding(.top, 8)
                        .bojiOnChange(of: posterTemplate) { _, _ in
                            BojiHaptics.selection()
                            Task { await exportBookPosterAsync() }
                        }
                        ScrollView {
                            Image(uiImage: item.image)
                                .resizable()
                                .scaledToFit()
                                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                                .shadow(color: .black.opacity(0.14), radius: 16, y: 8)
                                .padding(18)
                        }
                        ShareLink(
                            item: Image(uiImage: item.image),
                            preview: SharePreview("\(resolvedTitle)  \(period.rawValue)", image: Image(uiImage: item.image))
                        ) {
                            Label("保存或分享海报", systemImage: "square.and.arrow.up")
                                .font(.system(size: 16, weight: .semibold))
                                .frame(maxWidth: .infinity, minHeight: 52)
                                .foregroundStyle(BojiColor.invertedInk)
                                .bojiProminentGlass(in: Capsule(), interactive: true)
                        }
                        .padding(.horizontal, 20)
                        .padding(.bottom, 16)
                    }
                    .background(Color.appBackground.ignoresSafeArea())
                    .navigationTitle("海报预览")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { exportedPoster = nil }
                        }
                    }
                }
            }
            .clubKeyboardDone()
        }
    }

    // MARK: 数据小工具

    private func displayName(_ meal: Meal) -> String {
        let n = meal.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return n.isEmpty ? meal.category : n
    }

    private func photoURL(_ meal: Meal) -> URL? {
        guard meal.photoFilename != nil else { return nil }
        return store.photoFile(for: meal)
    }

    /// 登记时刻落在这一天才算真实时间。
    private func loggedMinutes(_ meal: Meal, on date: Date) -> Int? {
        if let actual = meal.eatenMinute218, (0..<1440).contains(actual) { return actual }
        let cal = ClubDates.calendar
        guard let at = meal.loggedAt, cal.isDate(at, inSameDayAs: date) else { return nil }
        let c = cal.dateComponents([.hour, .minute], from: at)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    /// 没有登记时刻的旧记录按餐别估计（只用于「吃得最晚」排序）。
    private func mealMinutes(_ meal: Meal, on date: Date) -> Int {
        if let minutes = loggedMinutes(meal, on: date) { return minutes }
        switch meal.category {
        case "早餐": return 8 * 60
        case "午餐": return 12 * 60 + 30
        case "晚餐": return 19 * 60
        case "加餐": return 15 * 60 + 30
        default: return 12 * 60
        }
    }

    private func mealTimeText(_ meal: Meal, on date: Date) -> String {
        guard let minutes = loggedMinutes(meal, on: date) else { return meal.category }
        return String(format: "%02d:%02d", minutes / 60, minutes % 60) + "  " + meal.category
    }

    /// 「第 N 天」：和「陪伴第 N 天」同一个起点（最早一条记录）；拿不到起点时用当年第几天。
    private func journeyDay(for date: Date) -> Int {
        let cal = ClubDates.calendar
        let keys: [String] = store.derived.earliestDayKey.map { [$0] } ?? []
        if let start = BojiCompanionMilestone.startDate(dayKeys: keys, accountCreated: nil) {
            let days = BojiCompanionMilestone.inclusiveDays(from: start, to: date, calendar: cal)
            if days > 0 { return days }
        }
        return cal.ordinality(of: .day, in: .year, for: date) ?? 1
    }

    /// 训练印章：这天练了什么就盖什么（部位摘要用 B184DayFocus），没练且不是未来的日子盖「休息日」。
    private func trainingStamp(for log: DayLog, date: Date) -> (text: String, isRest: Bool)? {
        let training = log.confirmedTraining
        if training.hasTraining {
            let done = training.exercises.filter { exercise in
                exercise.sets.contains { $0.validCompletion }
            }
            let list = done.isEmpty ? training.exercises : done
            let focus = B184DayFocus.title(list)
            if focus.isEmpty || focus == "训练" {
                return ("练了 \(list.count) 个动作", false)
            }
            return ("练了\(focus)  \(list.count) 个动作", false)
        }
        let cal = ClubDates.calendar
        if cal.startOfDay(for: date) > cal.startOfDay(for: Date()) { return nil }
        // 今天排了训练但还没保存：先不盖章，免得练之前就被盖成「休息日」。
        if cal.isDateInToday(date) && !log.exercises.isEmpty { return nil }
        return ("休息日", true)
    }

    // 封面页
    /// BUILD169：封面自动挑「本期最好看的一餐」：有照片的餐里，蛋白质供能占比最高、热量适中（150–900 kcal）的那一餐。
    private var coverEntry: JournalEntry? {
        let photoEntries = entries.filter { $0.meal.photoFilename != nil }
        func score(_ meal: Meal) -> Double {
            let kcal = max(1, meal.calories)
            let proteinShare = meal.protein * 4 / kcal
            let moderate = (150...900).contains(meal.calories) ? 1.0 : 0.6
            let named = meal.name.trimmingCharacters(in: .whitespaces).isEmpty ? 0.9 : 1.0
            return proteinShare * moderate * named
        }
        return photoEntries.max { score($0.meal) < score($1.meal) }
    }

    /// 最爱的一餐：这一期出现次数最多的菜；都只吃过一次时用封面那一餐。
    private var favorite: (entry: JournalEntry, count: Int)? {
        let list = entries
        guard !list.isEmpty else { return nil }
        var counts: [String: Int] = [:]
        for item in list { counts[displayName(item.meal), default: 0] += 1 }
        let top = counts.values.max() ?? 1
        if top <= 1, let cover = coverEntry { return (cover, 1) }
        let candidates = list.filter { counts[displayName($0.meal)] == top }
        guard let first = candidates.first else { return nil }
        let pick = candidates.first(where: { $0.meal.photoFilename != nil }) ?? first
        return (pick, top)
    }

    /// 期号：按收录的最后一天在一年中的第几天算（只是装饰用的小编号）。
    private var issueNumber: Int {
        ClubDates.calendar.ordinality(of: .day, in: .year, for: periodDates.last ?? anchorDate) ?? 1
    }

    private let tapeColors: [Color] = [
        Color(red: 0.93, green: 0.78, blue: 0.70),
        Color(red: 0.76, green: 0.85, blue: 0.80),
        Color(red: 0.83, green: 0.80, blue: 0.92),
        Color(red: 0.95, green: 0.88, blue: 0.68)
    ]

    /// 封面底部一行：「19 餐  5 天蛋白够了  最爱：鸡胸饭」。
    private var coverStatsLine: String {
        var parts: [String] = ["\(entries.count) 餐"]
        if period == .today {
            if proteinGoalDaysCount > 0 { parts.append("蛋白够了") }
        } else {
            parts.append("\(proteinGoalDaysCount) 天蛋白够了")
            if let fav = favorite { parts.append("最爱：\(displayName(fav.entry.meal))") }
        }
        return parts.joined(separator: "  ")
    }

    // BUILD189 #5：封面——深蓝布纹 + 烫金细框，「这一周 / 吃了什么」，中间本期贴纸拼贴压一条和纸胶带，底部一行数字和书名。
    private var bookCoverPage: some View {
        let photoEntries = Array(entries.filter { $0.meal.photoFilename != nil }.prefix(5))
        let hero = coverEntry ?? photoEntries.first
        let heroFile = hero.flatMap { photoURL($0.meal) }
        let others = Array(photoEntries.filter { $0.id != hero?.id }.prefix(4))
        return BojiJournalClothCover(seed: 11) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text("No.\(issueNumber)")
                    Spacer(minLength: 8)
                    Text(dateRangeText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .font(.system(size: 11, weight: .semibold, design: .serif).monospacedDigit())
                .foregroundStyle(BojiJournalCloth.gold.opacity(0.9))

                VStack(alignment: .leading, spacing: 2) {
                    Text(periodWord)
                    Text("吃了什么")
                }
                .font(.system(size: 36, weight: .semibold, design: .serif))
                .foregroundStyle(BojiJournalCloth.cream)
                .padding(.top, 18)

                Spacer(minLength: 8)

                if let heroFile {
                    ZStack {
                        ForEach(Array(others.enumerated()), id: \.element.id) { index, item in
                            if let small = photoURL(item.meal) {
                                BojiMealCutoutThumbView(fileURL: small, size: 74)
                                    .rotationEffect(.degrees([8.0, -10.0, 6.0, -5.0][index % 4]))
                                    .offset(x: [-92.0, 94.0, 84.0, -84.0][index % 4], y: [58.0, 50.0, -64.0, -60.0][index % 4])
                            }
                        }
                        BojiMealCutoutThumbView(fileURL: heroFile, size: 168)
                            .rotationEffect(.degrees(-3))
                            .overlay(alignment: .top) {
                                BojiWashiTape(color: tapeColors[0], width: 70)
                                    .rotationEffect(.degrees(-6))
                                    .offset(y: -4)
                            }
                    }
                    .frame(maxWidth: .infinity, minHeight: 210)
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "camera")
                            .font(.system(size: 26, weight: .light))
                        Text(emptyCoverText)
                            .font(BojiEditorialFont.handwritten(emptyCoverText, size: 16))
                            .multilineTextAlignment(.center)
                    }
                    .foregroundStyle(BojiJournalCloth.cream.opacity(0.75))
                    .frame(maxWidth: .infinity, minHeight: 210)
                }

                Spacer(minLength: 8)

                Rectangle().fill(BojiJournalCloth.gold.opacity(0.55)).frame(height: 0.6)
                Text(coverStatsLine)
                    .font(.system(size: 13, weight: .medium, design: .serif).monospacedDigit())
                    .foregroundStyle(BojiJournalCloth.cream.opacity(0.92))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .padding(.top, 10)
                Button {
                    renameDraft = resolvedTitle
                    showRenameAlert = true
                } label: {
                    Text(resolvedTitle)
                        .font(.system(size: 15, weight: .semibold, design: .serif))
                        .foregroundStyle(BojiJournalCloth.gold)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .buttonStyle(.bojiTap)
                .padding(.top, 6)
                Text("往左翻")
                    .font(.system(size: 11))
                    .foregroundStyle(BojiJournalCloth.cream.opacity(0.5))
                    .frame(maxWidth: .infinity)
                    .padding(.top, 10)
            }
        }
    }

    // BUILD189 #5：一天一页——左上衬线大字日期、右上训练印章、中间三餐贴纸左右交错、底部「今天的一句」。
    private func dayPage(date: Date, pageNumber: Int) -> some View {
        let log = store.log(for: date)
        let meals = log.meals
        let shown = Array(meals.prefix(3))
        let stamp = trainingStamp(for: log, date: date)
        let isToday = ClubDates.calendar.isDateInToday(date)
        let key = ClubDates.key(date)
        return bookPageFrame(seed: UInt64(20 + pageNumber)) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(ClubDates.label(date, format: "M.d"))
                            .font(BojiEditorialFont.editorialSerif(size: 40))
                            .foregroundStyle(BojiColor.textPrimary)
                        Text("\(ClubDates.label(date, format: "EEEE"))  第 \(journeyDay(for: date)) 天")
                            .font(.system(size: 12, weight: .medium).monospacedDigit())
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                    Spacer(minLength: 8)
                    if let stamp {
                        BojiJournalTrainingStamp(text: stamp.text, isRest: stamp.isRest)
                            .padding(.top, 8)
                    }
                }

                if shown.isEmpty {
                    emptyDayStickers(isToday: isToday)
                        .padding(.top, 22)
                } else {
                    VStack(spacing: 8) {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { index, meal in
                            dayMealRow(meal: meal, date: date, index: index, seed: pageNumber)
                        }
                    }
                    .padding(.top, 14)
                    if meals.count > shown.count {
                        Text("还有 \(meals.count - shown.count) 餐夹在这一页后面")
                            .font(.system(size: 11))
                            .foregroundStyle(BojiColor.textTertiary)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 4)
                    }
                }

                Spacer(minLength: 10)

                BojiJournalDayLineField(dateKey: key, legacyMeals: meals.map { ($0.id, $0.name) })
                    .id(key)
            }
        }
    }

    private func dayMealRow(meal: Meal, date: Date, index: Int, seed: Int) -> some View {
        let leading = index.isMultiple(of: 2)
        let sticker = BojiJournalTapedSticker(
            fileURL: photoURL(meal),
            size: 92,
            fallbackTape: tapeColors[(index + seed) % tapeColors.count],
            tilt: leading ? -4 : 4,
            tapeOnLeading: leading
        )
        let caption = dayMealCaption(meal: meal, date: date, leading: leading)
        return HStack(spacing: 12) {
            if leading {
                sticker
                caption
                Spacer(minLength: 0)
            } else {
                Spacer(minLength: 0)
                caption
                sticker
            }
        }
    }

    private func dayMealCaption(meal: Meal, date: Date, leading: Bool) -> some View {
        let name = displayName(meal)
        return VStack(alignment: leading ? .leading : .trailing, spacing: 3) {
            Text(name)
                .font(BojiEditorialFont.handwritten(name, size: 21))
                .foregroundStyle(BojiColor.textPrimary)
                .lineLimit(2)
                .multilineTextAlignment(leading ? .leading : .trailing)
            Text(mealTimeText(meal, on: date))
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(BojiColor.textSecondary)
            Text(meal.hasNutrition ? "\(Int(meal.calories.rounded())) 千卡" : "热量未知")
                .font(.system(size: 15, weight: .semibold, design: .serif).monospacedDigit())
                .foregroundStyle(BojiColor.textPrimary)
        }
    }

    private func emptyDayStickers(isToday: Bool) -> some View {
        let text = isToday ? emptyCoverText : "这一天没有贴纸"
        return VStack(spacing: 12) {
            HStack(spacing: 18) {
                ForEach(0..<3, id: \.self) { _ in
                    Circle()
                        .stroke(BojiColor.textTertiary.opacity(0.55), style: StrokeStyle(lineWidth: 1.2, dash: [4, 4]))
                        .frame(width: 70, height: 70)
                }
            }
            Text(text)
                .font(BojiEditorialFont.handwritten(text, size: 16))
                .foregroundStyle(BojiColor.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }

    // 「本周之最」：最爱的一餐、蛋白最高的一餐、吃得最晚的一餐。
    private var bestOfPage: some View {
        let list = entries
        let fav = favorite
        let protein = list.filter { $0.meal.hasNutrition && $0.meal.protein > 0 }.max { $0.meal.protein < $1.meal.protein }
        let latest = list.max { mealMinutes($0.meal, on: $0.date) < mealMinutes($1.meal, on: $1.date) }
        let favDetail = (fav?.count ?? 0) > 1 ? "吃了 \(fav?.count ?? 0) 次" : "这一周最好看的一餐"
        let proteinDetail = protein.map { "蛋白 \(Int($0.meal.protein.rounded())) 克" } ?? ""
        let latestDetail = latest.map { mealTimeText($0.meal, on: $0.date) } ?? ""
        let emptyText = "这一周还没有贴纸。"
        return bookPageFrame(seed: 77) {
            VStack(alignment: .leading, spacing: 0) {
                Text("本周之最")
                    .font(.system(size: 24, weight: .semibold, design: .serif))
                    .foregroundStyle(BojiColor.textPrimary)
                Text(dateRangeText)
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(BojiColor.textSecondary)
                    .padding(.top, 4)
                if list.isEmpty {
                    Text(emptyText)
                        .font(BojiEditorialFont.handwritten(emptyText, size: 18))
                        .foregroundStyle(BojiColor.textSecondary)
                        .padding(.top, 30)
                } else {
                    VStack(spacing: 16) {
                        bestRow(title: "最爱的一餐", entry: fav?.entry, detail: favDetail, index: 0)
                        bestRow(title: "蛋白最高的一餐", entry: protein, detail: proteinDetail, index: 1)
                        bestRow(title: "吃得最晚的一餐", entry: latest, detail: latestDetail, index: 2)
                    }
                    .padding(.top, 22)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func bestRow(title: String, entry: JournalEntry?, detail: String, index: Int) -> some View {
        let file: URL? = entry.flatMap { photoURL($0.meal) }
        let name = entry.map { displayName($0.meal) } ?? "—"
        let line = entry.map { "\(ClubDates.label($0.date, format: "M.d EEE"))  \(detail)" } ?? detail
        return HStack(spacing: 14) {
            BojiJournalTapedSticker(
                fileURL: file,
                size: 76,
                fallbackTape: tapeColors[index % tapeColors.count],
                tilt: index.isMultiple(of: 2) ? -5 : 5,
                tapeOnLeading: index.isMultiple(of: 2)
            )
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 11, weight: .semibold, design: .serif))
                    .tracking(1)
                    .foregroundStyle(BojiColor.textTertiary)
                Text(name)
                    .font(BojiEditorialFont.handwritten(name, size: 20))
                    .foregroundStyle(BojiColor.textPrimary)
                    .lineLimit(1)
                Text(line)
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(BojiColor.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Spacer(minLength: 0)
        }
    }

    // 月刊「日历目录」：每天一格，放当天的一枚小贴纸，没记录的是空格；点一格翻到那一周。
    private var calendarIndexPage: some View {
        let dates = periodDates
        let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 7)
        return bookPageFrame(seed: 61) {
            VStack(alignment: .leading, spacing: 0) {
                Text("日历目录")
                    .font(.system(size: 24, weight: .semibold, design: .serif))
                    .foregroundStyle(BojiColor.textPrimary)
                Text(dateRangeText)
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(BojiColor.textSecondary)
                    .padding(.top, 4)
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(Array(dates.enumerated()), id: \.offset) { index, day in
                        calendarCell(day, index: index)
                    }
                }
                .padding(.top, 16)
                Spacer(minLength: 0)
                Text("点一格，翻到那一周")
                    .font(.system(size: 11))
                    .foregroundStyle(BojiColor.textTertiary)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private func calendarCell(_ day: Date, index: Int) -> some View {
        let log = store.log(for: day)
        let photo = log.meals.compactMap { photoURL($0) }.first
        let recorded = !log.meals.isEmpty
        return Button {
            BojiHaptics.selection()
            // 页序：封面 0、日历目录 1、第 1 周 2 ……
            currentPage = 2 + index / 7
        } label: {
            VStack(spacing: 2) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(BojiColor.textTertiary.opacity(recorded ? 0.25 : 0.4), style: StrokeStyle(lineWidth: 0.8, dash: recorded ? [] : [3, 3]))
                    if let photo {
                        BojiMealCutoutThumbView(fileURL: photo, size: 34)
                    } else if recorded {
                        Image(systemName: "fork.knife")
                            .font(.system(size: 12, weight: .light))
                            .foregroundStyle(BojiColor.textTertiary)
                    }
                }
                .frame(height: 40)
                Text(ClubDates.label(day, format: "d"))
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(BojiColor.textSecondary)
            }
        }
        .buttonStyle(.bojiTap)
        .accessibilityLabel(ClubDates.label(day, format: "M月d日") + (recorded ? "，有记录" : "，没有记录"))
    }

    // 月刊每周一个跨页：左右两页摊开，左页前四天、右页后三天 + 本周小结。
    private func weekSpreadPage(number: Int, dates: [Date]) -> some View {
        let range: String
        if let first = dates.first, let last = dates.last {
            range = "\(ClubDates.label(first, format: "M.d")) — \(ClubDates.label(last, format: "M.d"))"
        } else {
            range = ""
        }
        return bookPageFrame(seed: UInt64(40 + number)) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text("第 \(number) 周")
                        .font(.system(size: 24, weight: .semibold, design: .serif))
                        .foregroundStyle(BojiColor.textPrimary)
                    Spacer(minLength: 8)
                    Text(range)
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(BojiColor.textSecondary)
                }
                // BUILD189 #5：左右两页摊开——左页前四天，右页后三天 + 本周小结，中间一道装订折痕。
                HStack(alignment: .top, spacing: 0) {
                    VStack(spacing: 0) {
                        ForEach(Array(dates.prefix(4)), id: \.self) { day in
                            weekSpreadCell(day)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .top)
                    LinearGradient(colors: [Color.black.opacity(0), Color.black.opacity(colorScheme == .dark ? 0.35 : 0.10), Color.black.opacity(0)],
                                   startPoint: .leading, endPoint: .trailing)
                        .frame(width: 14)
                        .padding(.horizontal, 4)
                    VStack(spacing: 0) {
                        ForEach(Array(dates.dropFirst(4)), id: \.self) { day in
                            weekSpreadCell(day)
                        }
                        weekSpreadSummary(dates)
                            .padding(.top, 8)
                    }
                    .frame(maxWidth: .infinity, alignment: .top)
                }
                .padding(.top, 14)
                Spacer(minLength: 0)
            }
        }
    }

    /// 跨页里的一天：日期一行，下面一排小贴纸，再下面热量和「蛋白够了」。
    private func weekSpreadCell(_ day: Date) -> some View {
        let log = store.log(for: day)
        let files = Array(log.meals.compactMap { photoURL($0) }.prefix(3))
        let proteinOK = !log.meals.isEmpty && log.protein >= target.targetProteinGrams * 0.85
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(ClubDates.label(day, format: "M.d"))
                    .font(.system(size: 15, weight: .semibold, design: .serif).monospacedDigit())
                    .foregroundStyle(BojiColor.textPrimary)
                Text(ClubDates.label(day, format: "EEE"))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(BojiColor.textTertiary)
                Spacer(minLength: 0)
            }
            ZStack(alignment: .leading) {
                if files.isEmpty {
                    Circle()
                        .stroke(BojiColor.textTertiary.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        .frame(width: 24, height: 24)
                } else {
                    ForEach(Array(files.enumerated()), id: \.offset) { index, url in
                        BojiMealCutoutThumbView(fileURL: url, size: 30)
                            .rotationEffect(.degrees(Double(index - 1) * 7))
                            .offset(x: CGFloat(index) * 16)
                    }
                }
            }
            .frame(height: 32, alignment: .leading)
            HStack(spacing: 6) {
                Text(log.meals.isEmpty ? "没记" : "\(Int(log.calories.rounded())) 千卡")
                    .font(.system(size: 12, weight: .semibold, design: .serif).monospacedDigit())
                    .foregroundStyle(log.meals.isEmpty ? BojiColor.textTertiary : BojiColor.textPrimary)
                if proteinOK {
                    Text("蛋白够了")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(BojiColor.emerald)
                }
            }
            Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.6).padding(.top, 2)
        }
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// 右页最后的本周小结：记了几天、几餐、蛋白够了几天。
    private func weekSpreadSummary(_ dates: [Date]) -> some View {
        let logs = dates.map { store.log(for: $0) }
        let recorded = logs.filter { !$0.meals.isEmpty }.count
        let meals = logs.reduce(0) { $0 + $1.meals.count }
        let protein = logs.filter { !$0.meals.isEmpty && $0.protein >= target.targetProteinGrams * 0.85 }.count
        let line = recorded == 0 ? "这一周还空着" : "这周记了 \(recorded) 天、\(meals) 餐"
        return VStack(alignment: .leading, spacing: 4) {
            Text(line)
                .font(BojiEditorialFont.handwritten(line, size: 15))
                .foregroundStyle(BojiColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            if protein > 0 {
                Text("蛋白够了 \(protein) 天")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(BojiColor.emerald)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func weekRow(_ day: Date) -> some View {
        let log = store.log(for: day)
        let files = Array(log.meals.compactMap { photoURL($0) }.prefix(3))
        let proteinOK = !log.meals.isEmpty && log.protein >= target.targetProteinGrams * 0.85
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(ClubDates.label(day, format: "M.d"))
                        .font(.system(size: 17, weight: .semibold, design: .serif).monospacedDigit())
                        .foregroundStyle(BojiColor.textPrimary)
                    Text(ClubDates.label(day, format: "EEE"))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(BojiColor.textTertiary)
                }
                .frame(width: 46, alignment: .leading)
                ZStack(alignment: .leading) {
                    if files.isEmpty {
                        Circle()
                            .stroke(BojiColor.textTertiary.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                            .frame(width: 30, height: 30)
                    } else {
                        ForEach(Array(files.enumerated()), id: \.offset) { index, url in
                            BojiMealCutoutThumbView(fileURL: url, size: 38)
                                .rotationEffect(.degrees(Double(index - 1) * 7))
                                .offset(x: CGFloat(index) * 20)
                        }
                    }
                }
                .frame(width: 80, height: 40, alignment: .leading)
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(log.meals.isEmpty ? "没记" : "\(Int(log.calories.rounded())) 千卡")
                        .font(.system(size: 14, weight: .semibold, design: .serif).monospacedDigit())
                        .foregroundStyle(log.meals.isEmpty ? BojiColor.textTertiary : BojiColor.textPrimary)
                    if proteinOK {
                        Text("蛋白够了")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(BojiColor.emerald)
                    }
                }
            }
            .padding(.vertical, 7)
            Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.6)
        }
    }

    // 封底：「这一周，你认真吃了 19 顿饭。」+ 几行数字 + 落款（昵称，没有就用书名）。
    private var backCoverPage: some View {
        let count = entries.count
        let sentence = count > 0 ? "\(periodWord)，你认真吃了 \(count) 顿饭。" : "\(periodWord)还没有记下一顿饭。"
        let nickname = store.state.profile.nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        let signature = "—— " + (nickname.isEmpty ? resolvedTitle : nickname)
        return bookPageFrame(seed: 99) {
            VStack(alignment: .leading, spacing: 0) {
                Text(sentence)
                    .font(BojiEditorialFont.handwritten(sentence, size: 26))
                    .foregroundStyle(BojiColor.textPrimary)
                    .lineSpacing(8)
                    .padding(.top, 18)

                VStack(spacing: 0) {
                    summaryLine("统计周期", value: dateRangeText)
                    summaryLine("记录天数", value: "\(recordedDaysCount) / \(period.daysCount) 天")
                    summaryLine("收录", value: "\(count) 餐")
                    summaryLine("日均摄入", value: avgDailyCalories > 0 ? "\(avgDailyCalories) 千卡" : "—")
                    summaryLine("蛋白够了", value: "\(proteinGoalDaysCount) 天")
                }
                .padding(.top, 26)

                Spacer()

                HStack {
                    Spacer()
                    Text(signature)
                        .font(BojiEditorialFont.handwritten(signature, size: 18))
                        .foregroundStyle(BojiColor.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
        }
    }

    private var paperColors: (top: Color, bottom: Color) {
        colorScheme == .dark
            ? (Color(red: 0.16, green: 0.15, blue: 0.14), Color(red: 0.12, green: 0.115, blue: 0.11))
            : (Color(red: 0.990, green: 0.979, blue: 0.957), Color(red: 0.962, green: 0.946, blue: 0.914))
    }

    // BUILD170：纸页——暖白渐变 + 纸纹 + 左侧装订阴影与缝线，四周轻投影。
    private func bookPageFrame<Content: View>(seed: UInt64 = 1, @ViewBuilder content: () -> Content) -> some View {
        let paper = paperColors
        return ZStack(alignment: .leading) {
            LinearGradient(colors: [paper.top, paper.bottom], startPoint: .topLeading, endPoint: .bottomTrailing)
            BojiJournalGrain(seed: seed, intensity: colorScheme == .dark ? 0.6 : 1)
            HStack(spacing: 0) {
                LinearGradient(colors: [Color.black.opacity(colorScheme == .dark ? 0.28 : 0.09), .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: 22)
                Spacer()
            }
            // 装订缝线
            Canvas { ctx, size in
                var y: CGFloat = 10
                while y < size.height - 10 {
                    ctx.fill(Path(roundedRect: CGRect(x: 12, y: y, width: 1, height: 5), cornerRadius: 0.5),
                             with: .color(.primary.opacity(0.10)))
                    y += 12
                }
            }
            .allowsHitTesting(false)
            content()
                .padding(.leading, 30)
                .padding(.trailing, 22)
                .padding(.vertical, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.4 : 0.10), radius: 18, y: 10)
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
    }

    private func summaryLine(_ title: String, value: String) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.system(size: 14)).foregroundStyle(BojiColor.textSecondary)
                Spacer()
                Text(value).font(.system(size: 15, weight: .semibold, design: .serif).monospacedDigit()).foregroundStyle(BojiColor.textPrimary)
            }
            .padding(.vertical, 11)
            Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.6)
        }
    }

    private func exportBookPosterAsync() async {
        exportingPoster = true
        defer { exportingPoster = false }

        // BUILD170：先把要用的贴纸准备好（抠不出来的用原图，模板会换成照片的排法）。
        let photoEntries = Array(entries.filter { store.photoFile(for: $0.meal) != nil }.prefix(4))
        var art: [BojiPosterArt] = []
        for item in photoEntries {
            guard let url = store.photoFile(for: item.meal),
                  let result = await BojiMealCutoutImageCache.shared.posterImage(for: url) else { continue }
            art.append(BojiPosterArt(
                image: result.image,
                isCutout: result.isCutout,
                tint: result.isCutout ? BojiMealTint.pastel(of: result.image) : Color(red: 0.975, green: 0.958, blue: 0.928),
                caption: "\(ClubDates.label(item.date, format: "M/d")) \(item.meal.category)",
                name: item.meal.name.isEmpty ? item.meal.category : item.meal.name
            ))
        }

        let info = BojiPosterInfo(
            title: resolvedTitle,
            periodLabel: period.rawValue,
            range: dateRangeText,
            issue: issueNumber,
            endDate: periodDates.last ?? anchorDate,
            meals: entries.count,
            avgKcal: avgDailyCalories,
            proteinDays: proteinGoalDaysCount,
            lines: Array(entries.prefix(6)).map { ($0.meal.category, $0.meal.name.isEmpty ? $0.meal.category : $0.meal.name, Int($0.meal.calories.rounded())) }
        )

        let rendered: AnyView
        switch posterTemplate {
        case .polaroid: rendered = AnyView(BojiFoodPolaroidPoster(info: info, art: art))
        case .editorial: rendered = AnyView(BojiFoodMagazinePoster(info: info, art: art))
        case .story: rendered = AnyView(BojiFoodStoryPoster(info: info, art: art))
        }

        let renderer = ImageRenderer(content: rendered.environment(\.colorScheme, .light))
        renderer.scale = 3.0
        if let uiImage = renderer.uiImage {
            BojiHaptics.success()
            exportedPoster = ExportedPosterItem(image: uiImage)
        }
    }
}

// MARK: - 手账专用小部件

/// 封面布面配色：深蓝布 + 烫金 + 米白字。两种外观下都一样（封面本身就是深色）。
private enum BojiJournalCloth {
    static let navyTop = Color(red: 0.133, green: 0.180, blue: 0.290)
    static let navyBottom = Color(red: 0.082, green: 0.114, blue: 0.196)
    static let gold = Color(red: 0.851, green: 0.722, blue: 0.459)
    static let cream = Color(red: 0.965, green: 0.937, blue: 0.882)
}

/// 深蓝布纹封面 + 两道烫金细框。
private struct BojiJournalClothCover<Content: View>: View {
    let seed: UInt64
    let content: Content
    @Environment(\.colorScheme) private var colorScheme

    init(seed: UInt64 = 7, @ViewBuilder content: () -> Content) {
        self.seed = seed
        self.content = content()
    }

    var body: some View {
        ZStack {
            LinearGradient(colors: [BojiJournalCloth.navyTop, BojiJournalCloth.navyBottom], startPoint: .topLeading, endPoint: .bottomTrailing)
            // 布纹：细密的经纬线。
            Canvas { ctx, size in
                var x: CGFloat = 0
                while x < size.width {
                    ctx.fill(Path(CGRect(x: x, y: 0, width: 0.6, height: size.height)), with: .color(.white.opacity(0.035)))
                    x += 3
                }
                var y: CGFloat = 0
                while y < size.height {
                    ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 0.6)), with: .color(.black.opacity(0.08)))
                    y += 3
                }
            }
            .allowsHitTesting(false)
            BojiJournalGrain(seed: seed, intensity: 1.2)
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(BojiJournalCloth.gold.opacity(0.85), lineWidth: 1)
                .padding(14)
                .allowsHitTesting(false)
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(BojiJournalCloth.gold.opacity(0.4), lineWidth: 0.5)
                .padding(19)
                .allowsHitTesting(false)
            content
                .padding(.horizontal, 34)
                .padding(.vertical, 36)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.45 : 0.18), radius: 18, y: 10)
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
    }
}

/// 训练印章：练了就盖红章，休息日盖灰章。
private struct BojiJournalTrainingStamp: View {
    let text: String
    let isRest: Bool

    var body: some View {
        let ink = isRest ? BojiColor.textTertiary : BojiColor.actionRed
        Text(text)
            .font(.system(size: 12, weight: .bold, design: .serif))
            .foregroundStyle(ink)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .overlay {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(ink.opacity(0.85), lineWidth: 1.4)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .stroke(ink.opacity(0.35), lineWidth: 0.6)
                    .padding(3)
            }
            .rotationEffect(.degrees(-6))
            .opacity(0.9)
            .accessibilityLabel(text)
    }
}

/// 胶带颜色缓存（按照片路径）。
private enum BojiJournalTapeTintCache {
    private static var storage: [String: Color] = [:]
    static func tint(for key: String) -> Color? { storage[key] }
    static func store(_ tint: Color, for key: String) {
        if storage.count > 80 { storage.removeAll() }
        storage[key] = tint
    }
}

/// 一枚压着和纸胶带的贴纸；胶带颜色取自食物本身（BojiMealTint），取不到时用备用色。
private struct BojiJournalTapedSticker: View {
    let fileURL: URL?
    let size: CGFloat
    let fallbackTape: Color
    let tilt: Double
    let tapeOnLeading: Bool
    @State private var tape: Color?

    var body: some View {
        ZStack {
            if let fileURL {
                BojiMealCutoutThumbView(fileURL: fileURL, size: size)
            } else {
                Circle()
                    .stroke(BojiColor.textTertiary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .frame(width: size * 0.78, height: size * 0.78)
                    .overlay {
                        Image(systemName: "fork.knife")
                            .font(.system(size: size * 0.22, weight: .light))
                            .foregroundStyle(BojiColor.textTertiary)
                    }
            }
        }
        .frame(width: size, height: size)
        .rotationEffect(.degrees(tilt))
        .overlay(alignment: tapeOnLeading ? .topLeading : .topTrailing) {
            BojiWashiTape(color: tape ?? fallbackTape, width: size * 0.5, height: 14)
                .rotationEffect(.degrees(tapeOnLeading ? -28 : 28))
                .offset(x: tapeOnLeading ? -4 : 4, y: 8)
        }
        .task(id: fileURL?.path ?? "") {
            guard let fileURL else { return }
            if let cached = BojiJournalTapeTintCache.tint(for: fileURL.path) {
                tape = cached
                return
            }
            guard let sticker = await BojiMealCutoutImageCache.shared.cutoutImage(for: fileURL) else { return }
            let tint = BojiMealTint.pastel(of: sticker, mix: 0.62)
            BojiJournalTapeTintCache.store(tint, for: fileURL.path)
            guard !Task.isCancelled else { return }
            tape = tint
        }
        .accessibilityHidden(true)
    }
}

/// v28: Account-scoped owner tracking for diet journal dayline notes (prevents cross-account leaks).
enum BojiJournalDayLineOwner189 {
    nonisolated(unsafe) static var activeAccountID: Int?
    static func erase(accountID: Int) {
        let prefix = "boji.diet.journal.dayline.v2.\(accountID)."
        let defaults = UserDefaults.standard
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(prefix) {
            defaults.removeObject(forKey: key)
        }
    }
}

/// 「今天的一句」：横线信笺 + 手写字，一天一句。
/// 存在 boji.diet.journal.dayline.v2.<账号>.<日期>（无账号时兜底 v1），默认空着。
/// 旧版每餐「小记」（boji.diet.journal.note.<餐 id>）原样保留、不删除，全部列在「今天的一句」下面，带上是哪一餐。
private struct BojiJournalDayLineField: View {
    let dateKey: String
    let legacyMeals: [(id: UUID, name: String)]
    @State private var line = ""
    @State private var loaded = false

    static func storageKey(_ dateKey: String) -> String {
        if let owner = BojiJournalDayLineOwner189.activeAccountID {
            return "boji.diet.journal.dayline.v2.\(owner).\(dateKey)"
        }
        return "boji.diet.journal.dayline.v1.\(dateKey)"
    }
    static func legacyKey(_ id: UUID) -> String { "boji.diet.journal.note.\(id.uuidString.lowercased())" }

    static func saved(dateKey: String) -> String {
        let key = storageKey(dateKey)
        if let val = UserDefaults.standard.string(forKey: key) { return val }
        return ""
    }

    /// 这一天每一餐的旧小记（空的跳过），按餐的顺序。
    static func legacyNotes(_ meals: [(id: UUID, name: String)]) -> [(meal: String, note: String)] {
        let defaults = UserDefaults.standard
        return meals.compactMap { meal in
            let old = (defaults.string(forKey: legacyKey(meal.id)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !old.isEmpty else { return nil }
            let name = meal.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return (name.isEmpty ? "这一餐" : name, old)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("今天的一句")
                .font(.system(size: 12, weight: .semibold, design: .serif))
                .foregroundStyle(BojiColor.textTertiary)
            TextField("写一句今天吃得怎么样…", text: $line, axis: .vertical)
                .font(BojiEditorialFont.handwritten(line, size: 18))
                .lineSpacing(9)
                .lineLimit(1...2)
                .padding(.vertical, 6)
                .background(alignment: .top) {
                    VStack(spacing: 0) {
                        ForEach(0..<2, id: \.self) { _ in
                            Spacer().frame(height: 31)
                            Rectangle().fill(Color.primary.opacity(0.10)).frame(height: 0.6)
                        }
                    }
                }
                .bojiOnChange(of: line) { _, value in
                    // 只在用户真的改了时保存；打开页面时把已存的内容填回来不算修改。
                    guard loaded, value != Self.saved(dateKey: dateKey) else { return }
                    UserDefaults.standard.set(value, forKey: Self.storageKey(dateKey))
                }
            let notes = Self.legacyNotes(legacyMeals)
            if !notes.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(notes.enumerated()), id: \.offset) { _, item in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(item.meal)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(BojiColor.textTertiary)
                                .lineLimit(1)
                            Text(item.note)
                                .font(BojiEditorialFont.handwritten(item.note, size: 14))
                                .foregroundStyle(BojiColor.textSecondary)
                                .lineLimit(2)
                        }
                    }
                }
                .padding(.top, 2)
            }
        }
        .onAppear {
            guard !loaded else { return }
            line = Self.saved(dateKey: dateKey)
            loaded = true
        }
    }
}

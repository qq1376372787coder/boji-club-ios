import SwiftUI
import Charts
import UIKit
import ImageIO
import CoreImage
import HealthKit

/// 后台异步降采样并缓存餐食缩略图（NSCache 内存缓存，彻底消除主线程同步 Data(contentsOf:) 导致的滑动掉帧）
final class BojiMealThumbCache {
    static let shared = BojiMealThumbCache()
    private let cache = NSCache<NSString, UIImage>()
    private init() {
        cache.countLimit = 80
        cache.totalCostLimit = 24 * 1024 * 1024
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.cache.removeAllObjects()
        }
    }
    func cached(for key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }
    func store(_ image: UIImage, for key: String) {
        let cost = image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
        cache.setObject(image, forKey: key as NSString, cost: cost)
    }
    static func downsample(fileURL: URL, maxPixelSize: CGFloat) -> UIImage? {
        BojiImagePipeline.shared.thumbnailSync(at: fileURL, maxPixelSize: maxPixelSize)
    }
}

struct BojiAsyncMealThumbView: View {
    let fileURL: URL
    var size: CGFloat = 52
    var cornerRadius: CGFloat = 14
    @Environment(\.displayScale) private var displayScale
    @State private var image: UIImage?

    var body: some View {
        let cacheKey = "\(fileURL.path)#\(Int(size))@\(Int(displayScale))"
        Group {
            if let img = image ?? BojiMealThumbCache.shared.cached(for: cacheKey) {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
            } else {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(BojiColor.cardSurface)
                    .overlay {
                        Image(systemName: "fork.knife")
                            .font(.system(size: size * 0.32))
                            .foregroundStyle(BojiColor.textTertiary)
                    }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(BojiColor.outline.opacity(0.6), lineWidth: 0.5)
        }
        .task(id: cacheKey) {
            if let hit = BojiMealThumbCache.shared.cached(for: cacheKey) {
                image = hit
                return
            }
            let targetPx = size * max(1, displayScale)
            let loaded = await Task.detached(priority: .userInitiated) {
                BojiMealThumbCache.downsample(fileURL: fileURL, maxPixelSize: targetPx)
            }.value
            if let loaded {
                BojiMealThumbCache.shared.store(loaded, for: cacheKey)
                image = loaded
            }
        }
    }
}

// MARK: - 记录页卡片顺序与显隐自定义存储（支持长按拖拽排序、隐藏、恢复默认，持久化至 UserDefaults）

@MainActor
final class BojiRecordsLayoutStore: ObservableObject {
    static let shared = BojiRecordsLayoutStore()

    enum Section: String, CaseIterable {
        case training = "训练"
        case diet = "饮食"
        case body = "身体"
    }

    struct CardMeta: Identifiable, Hashable {
        let id: String
        let title: String
        let icon: String
    }

    // BUILD169：默认顺序按「先看全局 → 再看部位 → 最后看单个动作」排，负荷与跑步放后面。
    // 用户自己拖过顺序的不受影响（reconcile 保留已保存的顺序）。
    static let defaultTraining: [CardMeta] = [
        // BUILD180 #5：「训练总览」和「训练量趋势」合并成一张（点指标格切换下方趋势）；
        // train_trend 不在默认列表里，reconcile 会自动从老用户保存的顺序里去掉，不会留空卡。
        .init(id: "train_overview", title: "训练总览与趋势", icon: "square.grid.2x2"),
        .init(id: "train_muscles", title: "练到了哪些部位", icon: "figure.strengthtraining.traditional"),
        .init(id: "train_exercises", title: "动作进步", icon: "dumbbell"),
        .init(id: "train_load", title: "训练负荷", icon: "waveform.path.ecg"),
        .init(id: "train_running", title: "跑步", icon: "figure.run")
    ]

    /// BUILD195 #5 #7 #13：营养环在最上面，营养目标并进热量卡，三张「xx g」小卡由营养环代替。
    static var defaultDiet: [CardMeta] { BojiRedesign194.enabled ? defaultDiet195 : defaultDiet191 }
    /// BUILD196 #7：「饮食手账」不再是一张单独的卡（和餐盘、时间轴展示的是同一批餐食，看着重复），
    /// 改成时间轴卡上的一种视图：「时间轴 | 手账」切换；周 / 月手账从日期行的书本图标进入全屏。
    static let defaultDiet195: [CardMeta] = [
        .init(id: "diet_plate", title: "营养素", icon: "square.split.2x1"),
        .init(id: "diet_calories", title: "热量", icon: "flame"),
        .init(id: "diet_water218", title: "今日饮水", icon: "drop.fill"),
        .init(id: "diet_plan218", title: "饮食计划", icon: "timer"),
        .init(id: "diet_timeline", title: "饮食记录", icon: "clock")
    ]
    static let defaultDiet191: [CardMeta] = [
        .init(id: "diet_journal", title: "饮食手账", icon: "book.closed"),
        // BUILD185 #16：热量 / 蛋白质 / 碳水 / 脂肪原来是 diet_macros 一张卡里的四格，排序只认外面那张，拖不动。
        // 现在拆成四张独立的半宽卡；diet_macros 只留标题行（目标方向、调整目标、晚餐提醒）。
        .init(id: "diet_macros", title: "营养目标", icon: "fork.knife"),
        .init(id: "diet_calories", title: "热量", icon: "flame"),
        .init(id: "diet_protein", title: "蛋白质", icon: "circle.fill"),
        .init(id: "diet_carbs", title: "碳水", icon: "circle.fill"),
        .init(id: "diet_fat", title: "脂肪", icon: "circle.fill"),
        .init(id: "diet_water218", title: "今日饮水", icon: "drop.fill"),
        .init(id: "diet_plan218", title: "饮食计划", icon: "timer"),
        .init(id: "diet_timeline", title: "今天的时间轴", icon: "clock")
    ]

    /// BUILD185 #16：四张营养半宽卡。
    static let dietMacroTileIDs: [String] = ["diet_calories", "diet_protein", "diet_carbs", "diet_fat"]

    static let defaultBody: [CardMeta] = [
        // BUILD179 #17：「体重趋势」和下面「体重 / 体脂率 & 腰围」两格内容重复，合并成一张「体重与体成分」。
        // 旧的 body_bento 不在默认列表里，reconcile 时会自动从用户保存的顺序中去掉。
        // BUILD180：恢复度放最上；睡眠 / 活动圆环 / 心肺适能 / 更多指标是新卡（Boji180Body.swift），
        // 老用户的已存顺序由 b180ReconcileBody 迁移：恢复度插到最前，其余新卡追加到末尾。
        // BUILD183 #6 #8：恢复度 / 睡眠 / 活动圆环 / 心肺适能 / 静息心率 / HRV / 运动时长 / 站立时间……都是独立的半宽小卡，
        // 「更多指标」整张卡拆掉（body_more 不在默认列表里，reconcile 会从老用户的顺序里去掉）。
        // 默认只显示前 8 张小卡，后 6 张默认隐藏（见 defaultHiddenBody），在「整理卡片」里打开。
        .init(id: "body_recovery", title: "今日恢复度", icon: "bolt.heart.fill"),
        .init(id: "body_sleep", title: "睡眠", icon: "bed.double"),
        .init(id: "body_rings", title: "活动圆环", icon: "circle.circle"),
        .init(id: "body_cardio", title: "心肺适能", icon: "heart.circle"),
        .init(id: "body_curve", title: "体重与体成分", icon: "chart.xyaxis.line"),
        .init(id: "body_vitals", title: "能量账本", icon: "flame"),
        .init(id: "body_rhr", title: "静息心率", icon: "heart"),
        .init(id: "body_hrv", title: "心率变异性", icon: "waveform.path.ecg"),
        .init(id: "body_exercise", title: "运动时长", icon: "figure.run"),
        .init(id: "body_x_standTime", title: "站立时间", icon: "figure.stand"),
        .init(id: "body_x_walkingHeartRate", title: "步行平均心率", icon: "figure.walk"),
        .init(id: "body_x_daylight", title: "日照时间", icon: "sun.max"),
        .init(id: "body_x_respiratory", title: "呼吸频率", icon: "lungs"),
        .init(id: "body_x_oxygen", title: "血氧", icon: "drop"),
        .init(id: "body_x_hrRecovery", title: "心率恢复", icon: "heart.circle"),
        .init(id: "body_x_wristTemperature", title: "睡眠手腕温度", icon: "thermometer.medium"),
        .init(id: "body_highlights", title: "Apple 健康亮点", icon: "heart.text.square")
    ]

    /// BUILD183 #8：默认隐藏的 6 张指标小卡（新用户、以及老用户第一次升级上来时）。
    static let defaultHiddenBody: Set<String> = [
        "body_x_walkingHeartRate", "body_x_daylight", "body_x_respiratory",
        "body_x_oxygen", "body_x_hrRecovery", "body_x_wristTemperature"
    ]

    @Published var trainingOrder: [String]
    @Published var dietOrder: [String]
    @Published var bodyOrder: [String]
    @Published var hiddenIDs: Set<String>

    private let prefix = "boji.records.layout.v1."

    private init() {
        let ud = UserDefaults.standard
        self.trainingOrder = Self.reconcile(saved: ud.stringArray(forKey: prefix + "training"), defaults: Self.defaultTraining.map(\.id))
        self.dietOrder = Self.reconcileDiet(saved: ud.stringArray(forKey: prefix + "diet"), defaults: Self.defaultDiet.map(\.id))
        let savedBody = ud.stringArray(forKey: prefix + "body")
        self.bodyOrder = Self.b180ReconcileBody(saved: savedBody, defaults: Self.defaultBody.map(\.id))
        var hidden = Set(ud.stringArray(forKey: prefix + "hidden") ?? [])
        // BUILD183 #8：新增的指标小卡第一次出现时按默认隐藏规则处理（只做一次，之后尊重用户自己的开关）。
        let migrationKey = prefix + "b183.migrated"
        if !ud.bool(forKey: migrationKey) {
            hidden.formUnion(Self.defaultHiddenBody)
            // 原来把「更多指标」整张藏起来的老用户：拆出来的 7 张也一起藏（站立时间原本在「更多指标」里）。
            if hidden.contains("body_more") { hidden.insert("body_x_standTime") }
            hidden.remove("body_more")
            ud.set(true, forKey: migrationKey)
            ud.set(Array(hidden), forKey: prefix + "hidden")
        }
        // BUILD185 #16：原来把营养卡整张藏起来的老用户，拆出来的四张也一起藏（只做一次）。
        let dietMigrationKey = prefix + "b185.diet.migrated"
        if !ud.bool(forKey: dietMigrationKey) {
            if hidden.contains("diet_macros") { hidden.formUnion(Self.dietMacroTileIDs) }
            ud.set(true, forKey: dietMigrationKey)
            ud.set(Array(hidden), forKey: prefix + "hidden")
        }
        // BUILD219：旧的合并卡 diet_rhythm218 拆分为两张独立半宽卡（饮水 + 饮食计划），迁移显隐状态（只做一次）。
        let dietSplitKey = prefix + "b219.dietSplit.migrated"
        if !ud.bool(forKey: dietSplitKey) {
            if hidden.contains("diet_rhythm218") {
                hidden.formUnion(Self.dietHalfTileIDs)
            }
            hidden.remove("diet_rhythm218")
            ud.set(true, forKey: dietSplitKey)
            ud.set(Array(hidden), forKey: prefix + "hidden")
        }
        self.hiddenIDs = hidden
    }

    /// BUILD185 #16：老用户保存的饮食顺序里没有四张新卡——插到「营养目标」后面，而不是追加到最后。
    /// BUILD219：旧版合并卡 `diet_rhythm218` 原位拆分为独立可拖动的 `diet_water218` + `diet_plan218`。
    static func reconcileDiet(saved: [String]?, defaults: [String]) -> [String] {
        guard let saved, !saved.isEmpty else { return defaults }
        var expanded: [String] = []
        for id in saved {
            if id == "diet_rhythm218" {
                for splitID in dietHalfTileIDs where !expanded.contains(splitID) {
                    expanded.append(splitID)
                }
            } else if !expanded.contains(id) {
                expanded.append(id)
            }
        }
        if defaults.contains("diet_plate") {
            // BUILD195：老顺序里的营养目标 / 蛋白质 / 碳水 / 脂肪都不在了；餐盘第一次出现时放到最前面。
            var list = expanded.filter { defaults.contains($0) }
            if !list.contains("diet_plate") { list.insert("diet_plate", at: 0) }
            let missingRhythm = dietHalfTileIDs.filter { defaults.contains($0) && !list.contains($0) }
            if !missingRhythm.isEmpty {
                let anchor = list.firstIndex(of: "diet_timeline") ?? list.count
                list.insert(contentsOf: missingRhythm, at: anchor)
            }
            for id in defaults where !list.contains(id) { list.append(id) }
            return list
        }
        var list = expanded.filter { defaults.contains($0) }
        let missingTiles = dietMacroTileIDs.filter { !list.contains($0) }
        if !missingTiles.isEmpty {
            let at = list.firstIndex(of: "diet_macros").map { $0 + 1 } ?? list.count
            list.insert(contentsOf: missingTiles, at: min(at, list.count))
        }
        for id in defaults where !list.contains(id) { list.append(id) }
        return normalizeDietB191(list)
    }

    /// BUILD191 #3：热量卡改成整行主卡，蛋白质 / 碳水 / 脂肪是下一行三等分的小卡。
    static let dietThirdTileIDs: [String] = ["diet_protein", "diet_carbs", "diet_fat"]
    /// BUILD219：今日饮水 & 饮食计划为两张独立半宽卡（相邻时自动并排，分开拖到别处时自动铺满整行）。
    static let dietHalfTileIDs: [String] = ["diet_water218", "diet_plan218"]

    /// 饮食页每张卡的宽度：三大营养素三分之一，饮水/饮食计划半宽，其余整行。
    static func dietSpan(_ id: String) -> Int {
        if dietThirdTileIDs.contains(id) { return B183BentoLayout.third }
        if dietHalfTileIDs.contains(id) { return B183BentoLayout.half }
        return B183BentoLayout.full
    }

    /// BUILD191 #3：老用户存的顺序是按「四张半宽卡」排的（例如 热量、蛋白质 / 碳水、脂肪 两行），
    /// 换成「热量整行 + 三张小卡一行」后，三张小卡要挨在一起、紧跟在热量后面，否则会被拆成好几行、宽度不齐。
    /// 只调整这四张卡的相对位置，其它卡的顺序不动。
    static func normalizeDietB191(_ input: [String]) -> [String] {
        var list = input
        let thirds = dietThirdTileIDs.filter { list.contains($0) }
        guard !thirds.isEmpty else { return list }
        // 三张小卡按用户原来的先后顺序保留。
        let orderedThirds = list.filter { thirds.contains($0) }
        list.removeAll { thirds.contains($0) }
        let anchor: Int = {
            if let calories = list.firstIndex(of: "diet_calories") { return calories + 1 }
            if let macros = list.firstIndex(of: "diet_macros") { return macros + 1 }
            return list.count
        }()
        list.insert(contentsOf: orderedThirds, at: min(anchor, list.count))
        return list
    }

    private static func reconcile(saved: [String]?, defaults: [String]) -> [String] {
        guard let saved, !saved.isEmpty else { return defaults }
        var list = saved.filter { defaults.contains($0) }
        for id in defaults where !list.contains(id) { list.append(id) }
        return list
    }

    func defaultMetas(for section: Section) -> [CardMeta] {
        switch section {
        case .training: return Self.defaultTraining
        case .diet: return Self.defaultDiet
        case .body: return Self.defaultBody
        }
    }

    func meta(for id: String, in section: Section) -> CardMeta? {
        defaultMetas(for: section).first { $0.id == id }
    }

    func order(for section: Section) -> [String] {
        switch section {
        case .training: return trainingOrder
        case .diet: return dietOrder
        case .body: return bodyOrder
        }
    }

    func visibleOrder(for section: Section) -> [String] {
        order(for: section).filter { !hiddenIDs.contains($0) }
    }

    func isHidden(_ id: String) -> Bool {
        hiddenIDs.contains(id)
    }

    func setHidden(_ hidden: Bool, for id: String, in section: Section) {
        if hidden { hiddenIDs.insert(id) } else { hiddenIDs.remove(id) }
        persist()
    }

    func move(from source: IndexSet, to destination: Int, in section: Section) {
        var arr = order(for: section)
        arr.move(fromOffsets: source, toOffset: destination)
        setOrder(arr, for: section)
    }

    func moveCard(id dragged: String, beforeOrSwap target: String, in section: Section) {
        var arr = order(for: section)
        guard let fromIdx = arr.firstIndex(of: dragged), let toIdx = arr.firstIndex(of: target), fromIdx != toIdx else { return }
        let item = arr.remove(at: fromIdx)
        arr.insert(item, at: toIdx)
        setOrder(arr, for: section)
    }

    /// BUILD180：拖拽排序只改「当前看得见」的卡片之间的相对顺序；隐藏的、暂时没数据的卡片留在原来的位置。
    func setVisibleOrder(_ visible: [String], in section: Section) {
        let full = order(for: section)
        let movable = Set(visible)
        var queue = visible.makeIterator()
        var next = full.map { id -> String in
            guard movable.contains(id) else { return id }
            return queue.next() ?? id
        }
        // BUILD191 #3：饮食页三张营养小卡始终挨在一起、紧跟热量卡（它们之间可以互换顺序）。
        if section == .diet { next = Self.normalizeDietB191(next) }
        guard next != full, Set(next) == Set(full) else { return }
        setOrder(next, for: section)
    }

    func stepCard(id: String, delta: Int, in section: Section) {
        var arr = order(for: section)
        guard let idx = arr.firstIndex(of: id) else { return }
        let target = max(0, min(arr.count - 1, idx + delta))
        guard target != idx else { return }
        arr.swapAt(idx, target)
        setOrder(arr, for: section)
    }

    func reset(section: Section) {
        let defaults = defaultMetas(for: section).map(\.id)
        for id in defaults { hiddenIDs.remove(id) }
        // BUILD183 #8：恢复默认时，后 6 张指标小卡回到默认隐藏。
        if section == .body { hiddenIDs.formUnion(Self.defaultHiddenBody) }
        setOrder(defaults, for: section)
    }

    private func setOrder(_ arr: [String], for section: Section) {
        switch section {
        case .training: trainingOrder = arr
        case .diet: dietOrder = arr
        case .body: bodyOrder = arr
        }
        persist()
    }

    private func persist() {
        let ud = UserDefaults.standard
        ud.set(trainingOrder, forKey: prefix + "training")
        ud.set(dietOrder, forKey: prefix + "diet")
        ud.set(bodyOrder, forKey: prefix + "body")
        ud.set(Array(hiddenIDs), forKey: prefix + "hidden")
    }
}

/// BUILD183 #5：记录页横向分页的连续进度（0…2）。iOS 17 没有这个 API，由翻页完成时写入。
/// BUILD184 #1：`loopCount > 0` 时首尾有替身页，偏移换算成环形进度 [0, loopCount)。
struct BojiRecordsPageProgressReader: ViewModifier {
    /// BUILD187 #5：进度写进一个单独的引用对象，只有顶部分类标题订阅它。
    /// 原来写的是记录页自己的 @State：滑动时每一帧整个记录页（三个看板 + 两张替身页）都要重算一遍，这就是掉帧的主因。
    let progress: BojiRecordsPagerProgress
    var loopCount: Int = 0

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: CGFloat.self) { geo in
                let raw = geo.contentOffset.x / max(1, geo.containerSize.width)
                return loopCount > 0 ? BojiLoopPaging.ringProgress(slotOffset: raw, count: loopCount) : raw
            } action: { _, value in
                if abs(value - progress.value) > 0.002 { progress.value = value }
            }
        } else {
            content
        }
    }
}

/// BUILD187 #5：记录页横向分页的连续进度（0…2，环形）。只给顶部分类标题用。
final class BojiRecordsPagerProgress: ObservableObject {
    @Published var value: CGFloat = 0
}

/// BUILD187 #5：滑动时会高频变化、但不需要触发记录页重算的值，放在不被观察的引用里。
final class BojiRecordsPagerBox {
    /// 横向分页是否停稳（iOS 18）。
    var idle = true
    /// 每个分类的竖向滚动位置（替身页和真页共用）。
    var verticalOffsets: [String: CGFloat] = [:]
}

/// BUILD187 #5：顶部「训练 饮食 身体」。只有它订阅分页进度。
/// 字号变化改成缩放（统一按 28pt 排一次版），宽度按缩放比例给，滑动时不重新排字。
struct BojiRecordsCategoryTabs: View {
    let categories: [String]
    let selected: String
    @ObservedObject var progress: BojiRecordsPagerProgress
    let onSelect: (String) -> Void
    @State private var naturalWidths: [String: CGFloat] = [:]

    private static let fullSize: CGFloat = 28
    private static let smallSize: CGFloat = 17

    var body: some View {
        HStack(alignment: .bottom, spacing: 18) {
            ForEach(Array(categories.enumerated()), id: \.element) { index, item in
                // 环形距离：从「身体」滑到「训练」时，「身体」变小、「训练」变大，短横线不会横穿整行。
                let closeness = max(0, 1 - abs(BojiLoopPaging.ringDelta(CGFloat(index), progress.value, count: categories.count)))
                let scale = (Self.smallSize + (Self.fullSize - Self.smallSize) * closeness) / Self.fullSize
                Button {
                    onSelect(item)
                } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(item)
                            .font(.system(size: Self.fullSize, weight: .bold))
                            .foregroundStyle(BojiColor.textPrimary)
                            .fixedSize()
                            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { naturalWidths[item] = $0 }
                            .scaleEffect(scale, anchor: .bottomLeading)
                            .frame(width: (naturalWidths[item] ?? Self.fullSize * CGFloat(item.count)) * scale,
                                   height: 34, alignment: .bottomLeading)
                            .opacity(0.32 + 0.68 * closeness)
                        Capsule()
                            .fill(BojiColor.textPrimary)
                            .frame(width: 18, height: 3)
                            .scaleEffect(x: max(0.001, closeness), y: 1, anchor: .leading)
                            .opacity(closeness)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item)
                .accessibilityAddTraits(item == selected ? .isSelected : [])
                .accessibilityIdentifier("records_category_\(item)")
            }
        }
    }
}

/// 独立隔离的页头滚动状态：宿主视图只持有非 Observable 的 BojiHeaderScrollBox，
/// 只有 44pt 顶栏订阅内部 state，滚过 8pt 时绝不触发整棵训练页 / 我的页大树重绘。
final class BojiHeaderScrollState: ObservableObject {
    @Published var scrolled = false
}

final class BojiHeaderScrollBox {
    let state = BojiHeaderScrollState()
}

struct BojiObservedTabHeader<Trailing: View>: View {
    let title: String
    @ObservedObject var scrollState: BojiHeaderScrollState
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        BojiTabHeader(title: title, scrolled: scrollState.scrolled, trailing: trailing)
    }
}

struct BojiScrolledPastHeaderState: ViewModifier {
    let threshold: CGFloat
    let state: BojiHeaderScrollState

    private func update(_ value: Bool) {
        guard value != state.scrolled else { return }
        withAnimation(.easeOut(duration: 0.2)) { state.scrolled = value }
    }

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: Bool.self) { geo in
                geo.contentOffset.y + geo.contentInsets.top > threshold
            } action: { _, past in
                update(past)
            }
        } else {
            content.coordinateSpace(name: "boji.legacyScroll").onPreferenceChange(BojiScrollProbeKey.self) { minY in
                update(minY < -threshold)
            }
        }
    }
}

/// BUILD182 #4：外层 ScrollView 滚过多少就算「滚过头部」。iOS 18 直接读滚动偏移；
/// iOS 17 没有这个 API，用一个放在内容顶端的 0 高度探针量它离开视口的距离。
struct BojiScrolledPastHeader: ViewModifier {
    let threshold: CGFloat
    @Binding var scrolledPast: Bool

    private func update(_ value: Bool) {
        guard value != scrolledPast else { return }
        withAnimation(.easeOut(duration: 0.2)) { scrolledPast = value }
    }

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: Bool.self) { geo in
                geo.contentOffset.y + geo.contentInsets.top > threshold
            } action: { _, past in
                update(past)
            }
        } else {
            // iOS 17：内容顶端放了一个探针（BojiScrollProbe），这里接它上报的位置。
            content.coordinateSpace(name: "boji.legacyScroll").onPreferenceChange(BojiScrollProbeKey.self) { minY in
                update(minY < -threshold)
            }
        }
    }
}

struct BojiScrollProbeKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

/// 放在 ScrollView 内容最顶端：报告自己在滚动视图里的 minY（iOS 17 用）。
struct BojiScrollProbe: View {
    var body: some View {
        if #available(iOS 18.0, *) {
            Color.clear.frame(height: 0)
        } else {
            GeometryReader { geo in
                if #available(iOS 17.0, *) {
                    Color.clear.preference(key: BojiScrollProbeKey.self, value: geo.frame(in: .scrollView).minY)
                } else {
                    Color.clear.preference(key: BojiScrollProbeKey.self, value: geo.frame(in: .named("boji.legacyScroll")).minY)
                }
            }
            .frame(height: 0)
        }
    }
}

private struct BojiRecordsLayoutEditorSheet: View {
    let category: String
    @ObservedObject var layoutStore: BojiRecordsLayoutStore
    @Environment(\.dismiss) private var dismiss
    @State private var activeSection: BojiRecordsLayoutStore.Section = .training

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("分类", selection: $activeSection) {
                        ForEach(BojiRecordsLayoutStore.Section.allCases, id: \.self) { sec in
                            Text(sec.rawValue).tag(sec)
                        }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                }

                Section {
                    ForEach(layoutStore.order(for: activeSection), id: \.self) { cardID in
                        if let meta = layoutStore.meta(for: cardID, in: activeSection) {
                            HStack(spacing: 12) {
                                Image(systemName: meta.icon)
                                    .font(.system(size: 17, weight: .medium))
                                    .foregroundStyle(BojiColor.textPrimary)
                                    .frame(width: 24)
                                Text(meta.title)
                                    .font(.body)
                                Spacer()
                                Toggle("", isOn: Binding(
                                    get: { !layoutStore.isHidden(cardID) },
                                    set: { show in
                                        BojiHaptics.selection()
                                        layoutStore.setHidden(!show, for: cardID, in: activeSection)
                                    }
                                ))
                                .labelsHidden()
                            }
                        }
                    }
                    .onMove { source, destination in
                        BojiHaptics.selection()
                        layoutStore.move(from: source, to: destination, in: activeSection)
                    }
                } header: { 
                    Text("拖动右侧手柄排序，开关控制显示")
                } footer: {
                    Text("在记录页（训练、饮食、身体）中也可以直接长按任意卡片，自由拖拽调整顺序；需要显示或隐藏卡片时可在此页开关。")
                }

                Section {
                    Button("恢复「\(activeSection.rawValue)」默认布局", role: .destructive) {
                        BojiHaptics.selection()
                        layoutStore.reset(section: activeSection)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .environment(\.editMode, .constant(.active))
            .navigationTitle("自定义记录卡片")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear {
                activeSection = BojiRecordsLayoutStore.Section(rawValue: category) ?? .training
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// 全新记录 Tab 看板（训练 / 饮食 / 身体 三大板块全量数据直出，120Hz 滚动预计算缓存 + 悬浮玻璃日历 + 原创餐盘贴纸画廊 + 抠图时间轴 + 卡片长按自定义）。
struct BojiRecordsDashboard: View {
    @Binding var category: String
    var onRecordMeal: (String) -> Void
    var onOpenBody: () -> Void
    /// v18：训练空状态里的「去训练」按钮（为 nil 时不显示按钮）。
    var onStartTraining: (() -> Void)? = nil
    /// v18.4：同步当前选中的记录日期给外层（保证「记录 → 饮食」含 iOS 26 底部附件位记餐时自动带入选中日期，补记昨天/前天不再默认今天）。
    var onSelectedDateChange: ((Date) -> Void)? = nil

    @EnvironmentObject private var store: AppStore
    @Environment(\.bojiMealBarInAccessory) private var mealBarInAccessory
    @EnvironmentObject private var ai: AIService
    @EnvironmentObject private var membership: MembershipService
    @EnvironmentObject private var health: HealthDataService
    // 性能优化：仅在饮食提醒文案里读取 automation.settings，改走无订阅引用，
    // 避免后台自动日报轮询 status/probe 频繁刷新整张 9,800 行记录仪表盘。
    private var automation: ClubAutomationService { BojiAppModel.shared.automation }
    @Environment(\.bojiTheme) private var theme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    /// BUILD170：记录页里直接打开某天的日报 / 周报。
    @State private var recordsReport: RecordsReportRoute?

    private var chartAccent: Color { theme.kind == .minimalLab ? BojiColor.timerAccent : theme.accent }

    private struct RecordsReportRoute: Identifiable, Hashable {
        enum Kind { case daily, weekly }
        let id = UUID()
        let kind: Kind
        let key: String
    }

    /// 这一天已经生成好的日报。
    private var selectedDayReport: AILocalJob? {
        ReportHistory.visible(ai.jobs, dateKey: ClubDates.key(selectedDate), deleted: Set(store.state.deletedAIJobIDs ?? []))
            .first { $0.status == "succeeded" }
    }

    private var dinnerLogged: Bool {
        dayLog.meals.contains { $0.category == "晚餐" }
    }

    /// BUILD170：饮食 → 日报联动的一句提示。
    private var dietReportNudge: String? {
        guard isToday, timeScope == .day, ai.routingConsentGranted, automation.settings.dailyEnabled else { return nil }
        let hour = ClubDates.calendar.component(.hour, from: Date())
        let at = automation.settings.timeText215
        if dinnerLogged { return "今天的三餐记全了，\(at) 的日报会更准。" }
        if hour >= 17 { return "还没记晚餐——记上，\(at) 的日报才算得准。" }
        return nil
    }

    @State private var selectedDate: Date = Date()
    @State private var today218 = ClubDates.key(Date())
    /// BUILD195 #8：饮食页往下滑时，底部胶囊缩成相机圆钮。
    @State private var mealCapsuleCompact195 = false
    @State private var timeScope: BojiTimeScope = .day
    @State private var customStartDate: Date = ClubDates.calendar.date(byAdding: .day, value: -6, to: Date()) ?? Date()
    @State private var customEndDate: Date = Date()
    @State private var showCustomRangeSheet = false
    @State private var trainingTrendMetric: BojiTrainingPeriodSummary.TrendMetric = .volume
    @State private var dietTrendMetric: BojiDietPeriodSummary.DietMetric = .calories

    @State private var editingMeal: MealNutritionEditRequest?
    @State private var pendingBatch: AILocalJob?
    @State private var showQuickWeight = false
    /// BUILD196 #1：用户处理过「可疑体重」后刷新卡片。
    @State private var weightSuspectTick = 0
    @State private var showWeightHistory196 = false
    @State private var showHealthConnections = false
    @State private var dietFocus: DietTargetFocus?
    @State private var activeNutrientDetail: BojiNutrientMetricKind? = nil
    @State private var showProfileArchive = false
    @State private var showEnergyExplain = false
    @State private var selectedSession: UUID?
    @State private var inspectedExercise: BojiTrainingPeriodSummary.ExercisePerformance?
    @State private var selectedRunRecord: BojiRunRecord?
    @State private var showingRunLaunchFromRecords = false
    @State private var showTrainingVolumeDetail = false
    @State private var trainingDetailFocus: BojiTrainingDetailFocus = .overview
    @State private var trainingDetailInitialTab: Int = 0
    @State private var showTrainingLoadDetail = false
    @State private var activeHealthMetricDetail: BojiHealthMetricDetailKind? = nil
    @State private var showTrainingTrendDetail = false
    @State private var showTrainingMuscleDetail = false
    @State private var showTrainingPRDetail = false
    @State private var showDietCaloriesDetail = false
    @State private var showDietMacrosDetail = false
    @State private var showDietMealsDetail = false
    @State private var showDietJournalBook = false
    @State private var showWaterSheet218 = false
    @State private var showBodyCircumferenceDetail = false
    // BUILD196 #1：体脂率 / 腰围各自独立的半屏快速录入入口；体重仍走 showQuickWeight。
    @State private var quickEntryMetric: BodyMetric?
    // BUILD196 #1：详情/趋势页从哪个指标进入，决定分段控件默认选中哪个 tab。
    @State private var circumferenceFocus: BodyMetric = .bodyFat
    @State private var showDatePickerSheet = false
    /// BUILD214 #5：「补记」入口（补记训练 / 补记身体数据）。
    @State private var backfillRoute: BojiBackfillRoute?
    @State private var bodyBackfillRoute: BojiBackfillRoute?
    @AppStorage(BojiExternalWorkouts.hiddenKindsKey) private var hiddenHealthKinds = ""
    @AppStorage(BojiExternalWorkouts.hiddenIDsKey) private var hiddenHealthIDs = ""
    /// BUILD168 P1-2：日历条选中圆点的位置，单独做动画，不带动整页。
    @State private var recordsSelectionMarker: Date?
    @Namespace private var recordsCalendarNS
    @State private var isCalendarExpanded = false
    @Environment(\.colorScheme) private var recordsScheme
    /// BUILD178f #5：时间轴超过 3 条时默认收起，只显示最近 3 条。
    @State private var dietTimelineExpanded = false
    /// BUILD196 #7：时间轴卡的显示方式（0 = 时间轴，1 = 手账），记住上次的选择。
    @AppStorage("boji.diet196.timelineMode") private var dietTimelineMode196 = 0
    @State private var isMonthCalendar = false

    // 120Hz 滚动帧率优化缓存（避免每次滑动在视图 body 内重复扫描 28 天/14 天字典）
    @State private var cachedTrainingSummary: BojiTrainingPeriodSummary?
    @State private var cachedDietSummary: BojiDietPeriodSummary?
    @State private var cachedDietSchedule: DietSchedule218?
    @State private var cachedBodySummary: BojiBodyPeriodSummary?
    @State private var cachedLoad7Summary: BojiTrainingPeriodSummary?
    @State private var cachedLoad28Summary: BojiTrainingPeriodSummary?
    @State private var cachedStepsComparison: (Double, Double) = (0, 0)
    @State private var cachedDistanceComparison: (Double, Double) = (0, 0)
    @State private var cachedFlightsComparison: (Double, Double) = (0, 0)
    @State private var cachedFrequentMealsList: [Meal] = []
    @State private var cachedSummaryKey: String = ""
    @ObservedObject private var runTrackStore = BojiRunTrackStore.shared
    @ObservedObject private var layoutStore = BojiRecordsLayoutStore.shared
    /// BUILD180：身体 Tab 新卡片（恢复度 / 睡眠 / 活动圆环 / 心肺适能 / 更多指标）共用的数据。
    @ObservedObject private var b180BodyStore = B180BodyInsightsStore.shared
    @State private var showLayoutEditor = false
    /// BUILD182 #9：卡片拖动排序进行中（由 B180ReorderableStack 上报）。
    @State private var reorderingCards = false
    @State private var showRecordsDragCoach = false
    @State private var recordsCoachNudge = false
    @State private var recordsDragCoachTask: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var dashboardReduceMotion
    /// BUILD182 #10：训练总览卡底部「组类型 / 场次」是否展开。
    @State private var overviewDetailsExpanded = false
    /// BUILD183 #7 #8：打开的指标详情页。
    @State private var metricDetail: B183MetricDetailRoute?
    /// BUILD183 #5：横向分页停在哪一页、连续的滑动进度（0 训练 / 1 饮食 / 2 身体）。
    @State private var pagedCategory: String?
    @State private var pagerProgress = BojiRecordsPagerProgress()
    @State private var pagerBox = BojiRecordsPagerBox()
    /// BUILD187 #5：替身页只在它旁边那一页停稳后才建（停稳后空闲时建，滑过去时已经在了）。
    @State private var warmSlot: BojiLoopSlot<String>?
    /// 进入记录页先只建当前页，260ms 后预热其余真页，650ms 空闲后再懒建替身页。
    @State private var pagesWarm = false
    @State private var ghostsWarm = false
    @State private var warmTask: Task<Void, Never>?
    @State private var summaryRefreshTask: Task<Void, Never>?
    @State private var inFlightSummaryKey = ""
    /// BUILD184 #1：循环分页实际停在哪个位置（含首尾替身页）；`pagedCategory` 只跟着真页走。
    @State private var pagedSlot: BojiLoopSlot<String>?
    @State private var recordsLoopTask: Task<Void, Never>?
    // BUILD187 #5：「是否停稳」和每页竖向位置挪进 pagerBox（原来是 @State，上下滚动每 0.5pt 就让整页重算一次）。
    /// BUILD184 #1：iOS 17 跨过首尾后让真页回到顶部（替身页本来就在顶部）。
    @State private var recordsTopResetToken = 0
    /// BUILD179 #1：身体页「活动能量 · 未授权」点了去开启。
    @State private var showHealthGuide179 = false
    /// v22 #3：每页可见入场生长令牌（仅在切到该分页时自增，后台预热页保持 0 等待可见后再播放生长动效）。
    @State private var pageRevealTick: [String: Int] = [:]

    private var summaryCacheKey: String {
        let t = target
        return "\(activeRange.label)|\(timeScope.rawValue)|\(ClubDates.key(selectedDate))|\(store.editingAccountID ?? -1)|\(store.stateVersion)|\(store.state.days.count)|\(dayLog.completedSets)|\(dayLog.knownMeals.count)|\(Int(dayLog.calories.rounded()))|\(health.daysRevision)|\(bodyDataFingerprint)|\(store.state.profile.normalizedGoal)|\(Int(t.targetCaloriesMid.rounded()))|\(t.direction.rawValue)|\(BojiEnergyAddBack.current.rawValue)|\(NutritionTarget.carbCyclingEnabled)"
    }

    /// 身体数据（体重/体脂/围度）改动时让缓存键失效，否则在「记录-身体」页改完体重，卡片仍读旧缓存。
    private var bodyDataFingerprint: String { store.derived.bodyFingerprint }

    private struct SummaryComputeWork: @unchecked Sendable {
        let state: SavedState
        let healthDays: [String: HealthDay]
        let range: BojiTimeScope.DateRange
        let range7: BojiTimeScope.DateRange
        let range28: BojiTimeScope.DateRange
        let anchorDay: Date
    }
    private struct SummaryComputeResult: @unchecked Sendable {
        let training: BojiTrainingPeriodSummary
        let diet: BojiDietPeriodSummary
        let dietSchedule: DietSchedule218
        let load7: BojiTrainingPeriodSummary
        let load28: BojiTrainingPeriodSummary
        let stepsComparison: (Double, Double)
        let distanceComparison: (Double, Double)
        let flightsComparison: (Double, Double)
        let frequentMeals: [Meal]
    }

    private static func computeRolling7Day(state: SavedState, healthDays: [String: HealthDay], anchor: Date, _ extractor: (HealthDay?) -> Double?) -> (Double, Double) {
        let cal = ClubDates.calendar
        var recentSum = 0.0; var recentCount = 0
        var priorSum = 0.0; var priorCount = 0
        for offset in 0..<7 {
            if let d = cal.date(byAdding: .day, value: -offset, to: anchor) {
                let k = ClubDates.key(d)
                if let val = extractor(healthDays[k] ?? state.days[k]?.health), val > 0 {
                    recentSum += val; recentCount += 1
                }
            }
            if let dPrior = cal.date(byAdding: .day, value: -(offset + 7), to: anchor) {
                let k = ClubDates.key(dPrior)
                if let val = extractor(healthDays[k] ?? state.days[k]?.health), val > 0 {
                    priorSum += val; priorCount += 1
                }
            }
        }
        return (recentCount > 0 ? recentSum / Double(recentCount) : 0, priorCount > 0 ? priorSum / Double(priorCount) : 0)
    }

    private static func computeFrequentMeals(from days: [String: DayLog]) -> [Meal] {
        var counts: [String: (count: Int, meal: Meal)] = [:]
        for day in days.values {
            for meal in day.meals {
                let k = meal.name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !k.isEmpty else { continue }
                let cur = counts[k]
                counts[k] = ((cur?.count ?? 0) + 1, cur?.meal ?? meal)
            }
        }
        return counts.values
            .sorted { $0.count == $1.count ? $0.meal.calories > $1.meal.calories : $0.count > $1.count }
            .prefix(5)
            .map(\.meal)
    }

    private func refreshCachedSummaries() {
        let key = summaryCacheKey
        guard key != cachedSummaryKey && key != inFlightSummaryKey else { return }
        inFlightSummaryKey = key
        let range = activeRange
        let cal = ClubDates.calendar
        let anchorDay = cal.startOfDay(for: selectedDate)
        let start7 = cal.date(byAdding: .day, value: -6, to: anchorDay) ?? anchorDay
        let start28 = cal.date(byAdding: .day, value: -27, to: anchorDay) ?? anchorDay
        let range7 = BojiTimeScope.custom.resolve(anchor: anchorDay, customStart: start7, customEnd: anchorDay)
        let range28 = BojiTimeScope.custom.resolve(anchor: anchorDay, customStart: start28, customEnd: anchorDay)

        // BUILD219 性能优化：重型多日训练/饮食/健康汇总改到后台线程计算，
        // 切入记录页、切换日期或同步落库瞬间不再在主线程阻塞 6 次全历史扫描。
        let work = SummaryComputeWork(
            state: store.state,
            healthDays: health.days,
            range: range,
            range7: range7,
            range28: range28,
            anchorDay: anchorDay
        )
        summaryRefreshTask?.cancel()
        summaryRefreshTask = Task { @MainActor in
            let result = await Task.detached(priority: .userInitiated) {
                SummaryComputeResult(
                    training: BojiTrainingPeriodSummary.compute(state: work.state, range: work.range),
                    diet: BojiDietPeriodSummary.compute(state: work.state, range: work.range),
                    dietSchedule: DietSchedule218(work.state.days),
                    load7: BojiTrainingPeriodSummary.compute(state: work.state, range: work.range7),
                    load28: BojiTrainingPeriodSummary.compute(state: work.state, range: work.range28),
                    stepsComparison: Self.computeRolling7Day(state: work.state, healthDays: work.healthDays, anchor: work.anchorDay) { $0?.steps?.value },
                    distanceComparison: Self.computeRolling7Day(state: work.state, healthDays: work.healthDays, anchor: work.anchorDay) { $0?.distanceKM?.value },
                    flightsComparison: Self.computeRolling7Day(state: work.state, healthDays: work.healthDays, anchor: work.anchorDay) { $0?.flightsClimbed?.value },
                    frequentMeals: Self.computeFrequentMeals(from: work.state.days)
                )
            }.value
            guard !Task.isCancelled, inFlightSummaryKey == key else { return }
            var plain = Transaction(); plain.disablesAnimations = true
            withTransaction(plain) {
                cachedSummaryKey = key
                inFlightSummaryKey = ""
                cachedTrainingSummary = result.training
                cachedDietSummary = result.diet
                cachedDietSchedule = result.dietSchedule
                cachedLoad7Summary = result.load7
                cachedLoad28Summary = result.load28
                cachedStepsComparison = result.stepsComparison
                cachedDistanceComparison = result.distanceComparison
                cachedFlightsComparison = result.flightsComparison
                cachedFrequentMealsList = result.frequentMeals
                // BodyWeightResolver 共享主线程缓存，留到主线程下一轮计算避免数据竞争。
                cachedBodySummary = BojiBodyPeriodSummary.compute(state: store.state, healthDays: health.days, range: range)
            }
        }
    }

    private var activeRange: BojiTimeScope.DateRange {
        timeScope.resolve(anchor: selectedDate, customStart: customStartDate, customEnd: customEndDate)
    }

    private var resolvedExercisesRange: BojiTimeScope.DateRange {
        let base = cachedTrainingSummary ?? BojiTrainingPeriodSummary.compute(state: store.state, range: activeRange)
        if !base.exercises.isEmpty || timeScope != .day { return activeRange }
        let weekRange = BojiTimeScope.week.resolve(anchor: selectedDate, customStart: customStartDate, customEnd: customEndDate)
        let load7 = cachedLoad7Summary ?? BojiTrainingPeriodSummary.compute(state: store.state, range: weekRange)
        if !load7.exercises.isEmpty { return weekRange }
        let monthRange = BojiTimeScope.month.resolve(anchor: selectedDate, customStart: customStartDate, customEnd: customEndDate)
        return monthRange
    }

    private var resolvedExercisesSummary: BojiTrainingPeriodSummary {
        let base = cachedTrainingSummary ?? BojiTrainingPeriodSummary.compute(state: store.state, range: activeRange)
        if !base.exercises.isEmpty || timeScope != .day { return base }
        let weekRange = BojiTimeScope.week.resolve(anchor: selectedDate, customStart: customStartDate, customEnd: customEndDate)
        let load7 = cachedLoad7Summary ?? BojiTrainingPeriodSummary.compute(state: store.state, range: weekRange)
        if !load7.exercises.isEmpty { return load7 }
        if let load28 = cachedLoad28Summary, !load28.exercises.isEmpty { return load28 }
        return BojiTrainingPeriodSummary.compute(state: store.state, range: resolvedExercisesRange)
    }

    private var resolvedMusclesRange: BojiTimeScope.DateRange {
        let base = cachedTrainingSummary ?? BojiTrainingPeriodSummary.compute(state: store.state, range: activeRange)
        if !base.muscles.isEmpty || timeScope != .day { return activeRange }
        let weekRange = BojiTimeScope.week.resolve(anchor: selectedDate, customStart: customStartDate, customEnd: customEndDate)
        let load7 = cachedLoad7Summary ?? BojiTrainingPeriodSummary.compute(state: store.state, range: weekRange)
        if !load7.muscles.isEmpty { return weekRange }
        return BojiTimeScope.month.resolve(anchor: selectedDate, customStart: customStartDate, customEnd: customEndDate)
    }

    private var resolvedMusclesSummary: BojiTrainingPeriodSummary {
        let base = cachedTrainingSummary ?? BojiTrainingPeriodSummary.compute(state: store.state, range: activeRange)
        if !base.muscles.isEmpty || timeScope != .day { return base }
        let weekRange = BojiTimeScope.week.resolve(anchor: selectedDate, customStart: customStartDate, customEnd: customEndDate)
        let load7 = cachedLoad7Summary ?? BojiTrainingPeriodSummary.compute(state: store.state, range: weekRange)
        if !load7.muscles.isEmpty { return load7 }
        if let load28 = cachedLoad28Summary, !load28.muscles.isEmpty { return load28 }
        return BojiTrainingPeriodSummary.compute(state: store.state, range: resolvedMusclesRange)
    }

    private var dateKey: String { ClubDates.key(selectedDate) }
    private var dayLog: DayLog { store.log(for: selectedDate) }
    private var trainingLog: DayLog { dayLog.trainingLog }
    private var healthSummary: HealthDay? { health.summary(for: selectedDate) ?? dayLog.health }
    private var target: NutritionTarget { store.reportNutritionTarget(on: selectedDate) ?? NutritionTarget.estimate(store.state.profile) }
    private var isToday: Bool { today218 == dateKey && ClubDates.calendar.isDateInToday(selectedDate) }
    private var activeRangeContainsToday: Bool {
        let calendar = ClubDates.calendar
        let today = calendar.startOfDay(for: Date())
        return today >= calendar.startOfDay(for: activeRange.start) && today <= calendar.startOfDay(for: activeRange.end)
    }

    private var pendingBatches: [AILocalJob] {
        ai.jobs.filter { job in
            job.request.kind == "food"
                && job.request.payload["mode"]?.string == "multiple"
                && job.status == "succeeded"
                && !job.consumed
                && !store.hasAppliedAIJob(job.id)
                && job.result?.meals?.isEmpty != true
        }
    }

    var body: some View {
        // BUILD219：顶栏改为 ZStack 悬浮渐隐毛玻璃叠加在分页之上，三页卡片上滑时自然穿过顶部毛玻璃，不再被实心栏一刀切半。
        ZStack(alignment: .top) {
            Group {
                if #available(iOS 17.0, *) {
                    ScrollView(.horizontal) {
                        // BUILD187 #5：HStack（不是 Lazy）：三页真页提前建好，第一次滑过去不再临时创建十几张卡和图表。
                        // 替身页只在旁边那页停稳后才建（见 shouldBuild）。
                        HStack(spacing: 0) {
                            // BUILD184 #1：[身体′] 训练 饮食 身体 [训练′]，停稳在替身页时瞬间跳回真页。
                            ForEach(BojiLoopPaging.slots(Self.categories), id: \.self) { slot in
                                Group {
                                    if shouldBuild(slot) {
                                        dashboardPage(slot.page, slot: slot)
                                    } else {
                                        Color.appBackground
                                    }
                                }
                                .allowsHitTesting(!slot.isGhost)
                                .accessibilityHidden(slot.isGhost)
                                .bojiRelativeFrame(.horizontal)
                                .id(slot)
                            }
                        }
                        .bojiScrollTargets()
                    }
                    .scrollTargetBehavior(.paging)
                    .scrollPosition(id: $pagedSlot)
                    .scrollIndicators(.hidden)
                    // 卡片拖动排序进行中不能翻页。
                    .scrollDisabled(reorderingCards)
                    .modifier(BojiRecordsPageProgressReader(progress: pagerProgress, loopCount: Self.categories.count))
                    .modifier(BojiLoopSettleReader { idle in
                        pagerBox.idle = idle
                        if idle {
                            settleRecordsLoop()
                            // 停稳了才把分类同步出去（外层重算、触感都在这一刻），滑到一半不再惊动外层。
                            if let slot = pagedSlot, !slot.isGhost, pagedCategory != slot.page { pagedCategory = slot.page }
                            warmSlot = pagedSlot?.resolved
                        }
                    })
                } else {
                    TabView(selection: Binding(
                        get: { pagedSlot ?? .real(pagedCategory ?? category) },
                        set: { if !reorderingCards { pagedSlot = $0 } }
                    )) {
                        ForEach(BojiLoopPaging.slots(Self.categories), id: \.self) { slot in
                            dashboardPage(slot.page, slot: slot)
                                .allowsHitTesting(!slot.isGhost)
                                .accessibilityHidden(slot.isGhost)
                                .tag(slot)
                        }
                    }.tabViewStyle(.page(indexDisplayMode: .never))
                }
            }
            .onPreferenceChange(B180ReorderingKey.self) { value in
                if value != reorderingCards { reorderingCards = value }
                if value {
                    BojiCoachRules.complete(.recordsDrag, owner: store.editingAccountID)
                    if showRecordsDragCoach {
                        recordsDragCoachTask?.cancel()
                        withAnimation(.easeOut(duration: 0.22)) { showRecordsDragCoach = false }
                    }
                }
            }
            .scaleEffect(recordsCoachNudge && !dashboardReduceMotion ? 1.012 : 1.0)
            .offset(y: recordsCoachNudge && !dashboardReduceMotion ? -5 : 0)
            .animation(.spring(response: 0.42, dampingFraction: 0.66), value: recordsCoachNudge)
            .overlay {
                if showRecordsDragCoach {
                    BojiCoachMarkView(step: .recordsDrag)
                        .transition(.opacity.combined(with: .scale(scale: 0.94)))
                        .background {
                            BojiAnyTapObserver {
                                recordsDragCoachTask?.cancel()
                                withAnimation(.easeOut(duration: 0.25)) { showRecordsDragCoach = false }
                            }
                        }
                }
            }
            .overlay { recordsPanelScrim }
            // BUILD219：底部柔和渐隐雾化底，防止时间轴美食照片与卡片滚过悬浮记餐条和 Tab 栏时透叠杂乱。
            .overlay(alignment: .bottom) {
                BojiProgressiveBottomFade()
                    .frame(height: category == "饮食" ? 132 : 92)
            }
            // BUILD195 #8：饮食页的「记一餐」浮在拇指区；往下滑时缩成一个相机圆钮。
            .overlay(alignment: .bottom) {
                // v18：iOS 26 上这条已经放进系统 Tab 栏附件位（BojiStudioV3 的 BojiTrainingCapsuleHost），这里就不再叠一层。
                if BojiRedesign194.enabled, category == "饮食", !mealBarInAccessory {
                    BojiMealCapsule195(compact: mealCapsuleCompact195,
                                       date: selectedDate,
                                       onText: { onRecordMeal("文字") },
                                       onCamera: { onRecordMeal("照片") },
                                       // BUILD197：松手后把转写文本一起带出去，外层据此弹半屏确认卡（不再打开 .large 长页面）。
                                       onVoice: { text in onRecordMeal(text.isEmpty ? "语音" : "语音:" + text) },
                                       onOpenWater: { showWaterSheet218 = true })
                        .frame(maxWidth: .infinity, alignment: mealCapsuleCompact195 ? .trailing : .center)
                        .padding(.horizontal, 18)
                        .padding(.bottom, 10)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }

            pinnedTopHeader
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 16)
                .bojiDuoReadableWidth(820)
                .frame(maxWidth: .infinity)
                .background {
                    BojiProgressiveTopFade()
                        .padding(.bottom, -10)
                }
                // 时间面板浮在卡片上面（不推动下面的内容），头部要画在分页之上。
                .zIndex(2)
        }
        .onAppear {
            onSelectedDateChange?(selectedDate)
            if pagedCategory == nil { pagedCategory = category }
            if pagedSlot == nil { pagedSlot = .real(category) }
            if warmSlot == nil { warmSlot = .real(category) }
            scheduleRecordsDragCoachIfNeeded()
            if pageRevealTick[category] == nil {
                pageRevealTick[category] = BojiRecordsRevealSession.shared.hasRevealedPage(category) ? -1 : 1
                BojiRecordsRevealSession.shared.markPageRevealed(category)
            }
            pagerProgress.value = CGFloat(Self.categories.firstIndex(of: category) ?? 0)
            // 分两阶段延迟预热：首帧零阻塞；260ms 后预热其余真页（不耽误快速横滑），650ms 空闲后再懒建最重的替身页。
            if !pagesWarm || !ghostsWarm {
                warmTask?.cancel()
                warmTask = Task { @MainActor in
                    if !pagesWarm {
                        try? await Task.sleep(for: .milliseconds(260))
                        guard !Task.isCancelled else { return }
                        var plain = Transaction(); plain.disablesAnimations = true
                        withTransaction(plain) { pagesWarm = true }
                    }
                    if !ghostsWarm {
                        try? await Task.sleep(for: .milliseconds(900))
                        guard !Task.isCancelled else { return }
                        var plain = Transaction(); plain.disablesAnimations = true
                        withTransaction(plain) { ghostsWarm = true }
                    }
                }
            }
        }
        .onDisappear {
            warmTask?.cancel()
            warmTask = nil
            summaryRefreshTask?.cancel()
            summaryRefreshTask = nil
            inFlightSummaryKey = ""
        }
        .bojiOnChange(of: selectedDate) { _, newDate in
            onSelectedDateChange?(newDate)
        }
        .bojiOnChange(of: pagedSlot) { _, slot in
            // BUILD184 #1：真页 → 同步 pagedCategory；替身页 → 等停稳再跳回真页。
            // BUILD187 #5：iOS 18 滑动途中不同步（停稳时由 BojiLoopSettleReader 同步）。
            guard let slot else { return }
            if slot.isGhost {
                scheduleRecordsLoopSettle()
            } else if pagedCategory != slot.page {
                if #available(iOS 18.0, *) {
                    if pagerBox.idle { pagedCategory = slot.page; warmSlot = slot }
                } else {
                    pagedCategory = slot.page
                    scheduleWarm(slot)
                }
            }
        }
        .bojiOnChange(of: pagedCategory) { _, value in
            // 翻页停下：同步到外部的分类（首页「看数据」、深链接都用它）。
            guard let value, value != category else { return }
            var plain = Transaction(); plain.disablesAnimations = true
            withTransaction(plain) { category = value }
            if #unavailable(iOS 18.0) {
                let index = CGFloat(Self.categories.firstIndex(of: value) ?? 0)
                let target = BojiLoopPaging.nearestProgress(to: index, from: pagerProgress.value, count: Self.categories.count)
                withAnimation(.snappy(duration: 0.26)) { pagerProgress.value = target }
            }
        }
        .bojiOnChange(of: category) { _, value in
            // 点标题 / 外部切换分类：滚到那一页。
            guard pagedCategory != value else { return }
            pagedCategory = value
            warmSlot = .real(value)
            withAnimation(.smooth(duration: 0.35)) { pagedSlot = .real(value) }
        }
        .background(Color.appBackground.ignoresSafeArea())
        .navigationTitle("记录")
        .navigationBarTitleDisplayMode(.inline)
        .bojiOnChange(of: category) { _, newValue in
            BojiHaptics.selection()
            // v26：会话级锁定——每个子页仅在首次可见时触发一次轻盈入场动效，之后无论切页/切 Tab/重建视图均保持稳态。
            if pageRevealTick[newValue] == nil {
                pageRevealTick[newValue] = BojiRecordsRevealSession.shared.hasRevealedPage(newValue) ? -1 : 1
                BojiRecordsRevealSession.shared.markPageRevealed(newValue)
            }
        }
        .sheet(isPresented: $showHealthGuide179) {
            BojiHealthAccessGuideSheet(metricName: "活动能量")
        }
        .sheet(isPresented: $showWaterSheet218) {
            if let owner = store.editingAccountID {
                NavigationStack {
                    WaterDay218(owner: owner, date: selectedDate)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("关闭") { showWaterSheet218 = false }
                            }
                        }
                }
                .environmentObject(store)
                .environment(\.clubEmbeddedNavigation132, false)
                .environment(\.clubPushed132, false)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }
        }
        .onAppear { refreshCachedSummaries() }
        .bojiOnChange(of: summaryCacheKey) { _, _ in refreshCachedSummaries() }
        // BUILD182 #4：右上角的日期胶囊 / 日周月菜单 / 布局按钮都收进页面里的「分类 + 日期」一行，导航栏整条隐藏。
        .toolbar(.hidden, for: .navigationBar)
        .task(id: selectedDate) {
            if health.enabled {
                let missing = health.summary(for: selectedDate)?.hasData != true
                await health.refresh(selectedDate, force: missing)
                if let h = health.summary(for: selectedDate) {
                    _ = store.saveHealthIfChanged(h, on: selectedDate)
                }
                // BUILD180：身体页新卡片的数据跟着日期一起拉（任何一张新卡被隐藏也不影响其它卡）。
                await b180BodyStore.load(health: health, date: selectedDate)
            }
        }
        .sheet(item: $editingMeal) { request in
            MealNutritionEditor(date: request.date, meal: request.meal)
        }
        .bojiPush(item: $backfillRoute) { route in BojiBackfillWorkoutView(date: route.date) }
        .bojiPush(item: $bodyBackfillRoute) { route in BojiBodyBackfillView(endDate: route.date) }
        // BUILD196 #11：日报 / 周报、各项明细都是浏览页，改为 push（返回一步到位，不再一层层下滑关闭）。
        // 都挂在页面根上（不放进懒加载的卡片里，否则 navigationDestination 会被忽略）。
        .bojiDestination(item: $metricDetail) { route in
            B183MetricDetailPage(
                metric: route.metric,
                date: selectedDate,
                extraLink: route.metric == .sleep
                    ? B183MetricDetailLink(title: "睡眠分期与时间线") { activeHealthMetricDetail = .sleep }
                    : (route.metric == .cardio ? B183MetricDetailLink(title: "心肺适能分级与历史") { activeHealthMetricDetail = .vo2Max } : nil)
            )
            .clubPushDestination132()
            .toolbar(.hidden, for: .tabBar)
        }
        .bojiDestination(item: $recordsReport) { route in
            Group {
                switch route.kind {
                case .daily: DailyReportPage(dateKey: route.key)
                case .weekly: WeeklyReportPage(weekEndingKey: route.key)
                }
            }
            .clubPushDestination132()
            .toolbar(.hidden, for: .tabBar)
        }
        .sheet(item: $pendingBatch) { job in
            MealBatchReviewView(jobID: job.id)
        }
        .sheet(isPresented: $showQuickWeight) {
            BojiQuickWeightSheet(date: selectedDate)
        }
        .sheet(item: $quickEntryMetric) { metric in
            // BUILD196 #1：体脂率 / 腰围点哪个进哪个的半屏录入，不再先跳详情页再点「登记/修改」。
            BodyMetricQuickEntrySheet(metric: metric, date: selectedDate)
        }
        .navigationDestination(isPresented: $showHealthConnections) {
            HealthConnectionsView(date: selectedDate, embeddedInNavigation: true)
                .clubPushDestination132()
                .toolbar(.hidden, for: .tabBar)
        }
        .sheet(item: $dietFocus) { focus in
            BojiDietTargetModal(focus: focus)
        }
        .bojiDestination(item: $activeNutrientDetail) { metric in
            Group {
                BojiNutrientDetailSheet(
                    metric: metric,
                    anchorDate: selectedDate,
                    onRecordMeal: { mode in
                        activeNutrientDetail = nil
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                            onRecordMeal(mode)
                        }
                    },
                    onEditTarget: {
                        let focus = metric.targetFocus
                        activeNutrientDetail = nil
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                            EnvelopePresenter.shared.requireAccess(.logMeal, hasAccess: membership.hasMemberAccess) {
                                dietFocus = focus
                            }
                        }
                    }
                )
            }
            .clubPushDestination132()
            .toolbar(.hidden, for: .tabBar)
        }
        .navigationDestination(isPresented: $showWeightHistory196) {
            BojiWeightHistoryPage196(initialDate: selectedDate)
                .clubPushDestination132()
                .toolbar(.hidden, for: .tabBar)
        }
        .navigationDestination(isPresented: $showProfileArchive) {
            BojiProfileAndGoalsView()
                .clubPushDestination132()
                .toolbar(.hidden, for: .tabBar)
        }
        .sheet(isPresented: $showCustomRangeSheet) {
            BojiCustomRangePickerSheet(
                startDate: $customStartDate,
                endDate: $customEndDate,
                onApply: {
                    timeScope = .custom
                    showCustomRangeSheet = false
                }
            )
            .presentationDetents([.medium])
        }
        .bojiDestination(item: $inspectedExercise) { perf in
            BojiExercisePerformanceSheet(performance: perf, scopeLabel: activeRange.label)
                .clubPushDestination132()
                .toolbar(.hidden, for: .tabBar)
        }
        .fullScreenCover(item: $selectedRunRecord) { rec in
            BojiRunSummaryView(record: rec)
        }
        .sheet(isPresented: $showingRunLaunchFromRecords) {
            BojiRunLaunchSheet(targetDate: selectedDate, initialMode: .outdoor)
        }
        .navigationDestination(isPresented: $showTrainingVolumeDetail) {
            Group {
                BojiTrainingVolumeSheet(
                    summary: cachedTrainingSummary ?? BojiTrainingPeriodSummary.compute(state: store.state, range: activeRange),
                    range: activeRange,
                    timeScope: timeScope,
                    dayLog: dayLog,
                    selectedDate: selectedDate,
                    initialFocus: trainingDetailFocus,
                    initialTab: trainingDetailInitialTab
                )
            }
            .clubPushDestination132()
            .toolbar(.hidden, for: .tabBar)
        }
        .navigationDestination(isPresented: $showTrainingLoadDetail) {
            Group {
                BojiTrainingLoadDetailSheet(anchorDate: selectedDate)
            }
            .clubPushDestination132()
            .toolbar(.hidden, for: .tabBar)
        }
        .bojiDestination(item: $activeHealthMetricDetail) { kind in
            Group {
                if kind == .vo2Max {
                    BojiVO2MaxDetailSheet(anchorDate: selectedDate)
                } else {
                    BojiHealthMetricDetailSheet(kind: kind, anchorDate: selectedDate)
                }
            }
            .clubPushDestination132()
            .toolbar(.hidden, for: .tabBar)
        }
        .navigationDestination(isPresented: $showTrainingTrendDetail) {
            Group {
                BojiTrainingTrendSheet(range: activeRange, timeScope: timeScope, accent: chartAccent)
            }
            .clubPushDestination132()
            .toolbar(.hidden, for: .tabBar)
        }
        .navigationDestination(isPresented: $showTrainingMuscleDetail) {
            Group {
                BojiTrainingMuscleSheet(
                    summary: resolvedMusclesSummary,
                    activeRange: resolvedMusclesRange,
                    anchorDate: selectedDate,
                    chartAccent: chartAccent
                )
            }
            .clubPushDestination132()
            .toolbar(.hidden, for: .tabBar)
        }
        .navigationDestination(isPresented: $showTrainingPRDetail) {
            Group {
                BojiTrainingPRSheet(
                    summary: resolvedExercisesSummary,
                    activeRange: resolvedExercisesRange,
                    anchorDate: selectedDate
                )
            }
            .clubPushDestination132()
            .toolbar(.hidden, for: .tabBar)
        }
        .navigationDestination(isPresented: $showDietCaloriesDetail) {
            Group {
                BojiDietCaloriesSheet(dayLog: dayLog, target: target, timeScope: timeScope, summary: cachedDietSummary ?? BojiDietPeriodSummary.compute(state: store.state, range: activeRange), selectedDate: selectedDate)
            }
            .clubPushDestination132()
            .toolbar(.hidden, for: .tabBar)
        }
        .navigationDestination(isPresented: $showDietMacrosDetail) {
            Group {
                BojiDietMacrosSheet(dayLog: dayLog, target: target, timeScope: timeScope, summary: cachedDietSummary ?? BojiDietPeriodSummary.compute(state: store.state, range: activeRange))
            }
            .clubPushDestination132()
            .toolbar(.hidden, for: .tabBar)
        }
        .navigationDestination(isPresented: $showDietMealsDetail) {
            Group {
                BojiDietMealsSheet(date: selectedDate, dayLog: dayLog, onEditMeal: { editingMeal = $0 })
            }
            .clubPushDestination132()
            .toolbar(.hidden, for: .tabBar)
        }
        .fullScreenCover(isPresented: $showDietJournalBook) {
            BojiDietJournalBookSheet(
                anchorDate: selectedDate,
                onRecordMeal: {
                    showDietJournalBook = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                        onRecordMeal("照片")
                    }
                }
            )
        }
        .navigationDestination(isPresented: $showBodyCircumferenceDetail) {
            Group {
                // BUILD196 #1：带上 focus，让详情页分段控件默认停在用户点进来的那个指标上。
                BojiBodyCircumferenceSheet(date: selectedDate, focus: circumferenceFocus, startEditing: false)
            }
            .clubPushDestination132()
            .toolbar(.hidden, for: .tabBar)
        }
        .sheet(isPresented: $showDatePickerSheet) {
            // 原来直接丢一个 `.graphical` DatePicker：系统会给每格套灰底，也没法显示训练/饮食角标。
            ClubMonthCalendarSheet(selectedDate: $selectedDate)
                .presentationDetents([.fraction(0.66), .large])
                .presentationDragIndicator(.visible)
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showLayoutEditor) {
            BojiRecordsLayoutEditorSheet(category: category, layoutStore: layoutStore)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            today218 = ClubDates.key(Date())
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            let key = ClubDates.key(Date())
            if today218 != key { today218 = key }
        }
        .bojiOnChange(of: dateKey) { _, _ in
            selectedSession = dayLog.activeWorkoutSessionID
        }
    }

    @ViewBuilder
    private func customizableCard<Content: View>(
        id: String,
        section: BojiRecordsLayoutStore.Section,
        @ViewBuilder content: () -> Content
    ) -> some View {
        // BUILD180 #9：长按直接拖动排序（B180ReorderableStack），不再弹「上移 / 下移」菜单。
        // 隐藏卡片、恢复默认放到右上角的布局设置里。
        content()
    }

    private func hiddenAllCardsPlaceholder(section: BojiRecordsLayoutStore.Section) -> some View {
        BojiGlassCard(radius: 22, padding: 18) {
            VStack(spacing: 10) {
                Text("当前分类卡片已全部隐藏")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                Button {
                    BojiHaptics.selection()
                    withAnimation(BojiMotion.smoothSpring()) {
                        layoutStore.reset(section: section)
                    }
                } label: {
                    Text("恢复默认卡片")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(BojiColor.invertedInk)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .bojiProminentGlass(in: Capsule(), interactive: true)
                }
                .buttonStyle(.bojiTap)
            }
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: - BUILD183 #5：分页里的一页

    // MARK: BUILD184 #1：循环滑动

    private func scheduleRecordsLoopSettle() {
        if #available(iOS 18.0, *) {
            if pagerBox.idle { settleRecordsLoop() }
        } else {
            recordsLoopTask?.cancel()
            recordsLoopTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(380))
                guard !Task.isCancelled else { return }
                settleRecordsLoop()
            }
        }
    }

    private func settleRecordsLoop() {
        guard let slot = pagedSlot, slot.isGhost else { return }
        var plain = Transaction(); plain.disablesAnimations = true
        withTransaction(plain) { pagedSlot = slot.resolved }
        // iOS 17 不同步竖向位置：替身页和真页都回到顶部。
        if #unavailable(iOS 18.0) { recordsTopResetToken += 1; scheduleWarm(slot.resolved) }
    }

    /// BUILD187 #5 + BUILD219 性能优化：
    /// 首帧只建当前可见真页；260ms 后预热其余真页（防快速横滑闪底色）；650ms 空闲后再懒建相邻替身页。
    private func shouldBuild(_ slot: BojiLoopSlot<String>) -> Bool {
        let slots = BojiLoopPaging.slots(Self.categories)
        let current = warmSlot ?? .real(category)
        if !slot.isGhost { return pagesWarm || slot.page == current.page || slot == pagedSlot }
        guard ghostsWarm || slot == pagedSlot else { return false }
        guard let index = slots.firstIndex(of: slot), let center = slots.firstIndex(of: current.resolved) else { return false }
        return abs(index - center) <= 1
    }

    /// iOS 17 没有滚动阶段：翻页后稍等再把新的相邻替身页建好。
    private func scheduleWarm(_ slot: BojiLoopSlot<String>) {
        warmTask?.cancel()
        warmTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            warmSlot = slot.resolved
            if !pagesWarm { pagesWarm = true }
            if !ghostsWarm { ghostsWarm = true }
        }
    }

    @ViewBuilder
    private func dashboardPage(_ item: String, slot: BojiLoopSlot<String>) -> some View {
        let isCurrentReal = !slot.isGhost && pagedSlot == slot
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 14) {
                    Color.clear.frame(height: 52).id("records-top-\(item)").accessibilityHidden(true)

                    if timeScope == .day {
                        BojiRecordsWeekQuickStrip219(category: item, selectedDate: $selectedDate, target: target)
                    }

                    switch item {
                    case "训练":
                        trainingDashboard
                        // BUILD216：Apple 健康里其他 App / 手表自带「体能训练」记的运动，支持一键或自动计入当日运动。
                        if timeScope == .day {
                            BojiExternalWorkoutRows(date: selectedDate, asCard: true)
                        }
                    case "饮食":
                        dietDashboard
                    default:
                        bodyDashboard
                    }

                    // 「显示 / 隐藏卡片」在页面底部；排序直接长按卡片拖动。
                    Button {
                        BojiHaptics.tick()
                        showLayoutEditor = true
                    } label: {
                        Label("整理卡片", systemImage: "slider.horizontal.3")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(BojiColor.textSecondary)
                            .padding(.horizontal, 14)
                            .frame(height: 34)
                            .background(BojiColor.subtleSurface, in: Capsule())
                    }
                    .buttonStyle(.bojiTap)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 4)
                    .accessibilityLabel("显示或隐藏卡片")
                }
                .bojiDuoReadableWidth(820)
                .padding(.horizontal, 16)
                .padding(.bottom, item == "饮食" && BojiRedesign194.enabled ? 96 : 36)
            }
            .modifier(BojiScrollDirectionReader195(enabled: item == "饮食" && isCurrentReal) { down in
                guard pagerBox.idle else { return }
                if down != mealCapsuleCompact195 { withAnimation(.snappy) { mealCapsuleCompact195 = down } }
            })
            // 拖动排序进行中锁住这一页的竖向滚动（按住之前完全不影响滚动）。
            .scrollDisabled(reorderingCards)
            // BUILD184 #1 + v19：真页不绑 ScrollPosition（彻底消除切页下拉震动），仅替身页同步位置。
            .modifier(BojiLoopVerticalSync(
                offset: Binding(get: { pagerBox.verticalOffsets[item] ?? 0 }, set: { pagerBox.verticalOffsets[item] = $0 }),
                reports: isCurrentReal,
                isGhost: slot.isGhost
            ))
            .bojiOnChange(of: recordsTopResetToken) { _, _ in
                proxy.scrollTo("records-top-\(item)", anchor: .top)
            }
            // 卡片拖到屏幕上下边缘时，排序容器用它自动滚动。
            .environment(\.b180ScrollProxy, proxy)
            .environment(\.b180OrganizeCards, { showLayoutEditor = true })
            .environment(\.bojiPageRevealToken, slot.isGhost ? -1 : (pageRevealTick[item] ?? (BojiRecordsRevealSession.shared.hasRevealedPage(item) ? -1 : 0)))
        }
    }

    // MARK: - BUILD182 #4：头部 = 「训练  饮食  身体 ………… 今天 ▾」一行
    //
    // 原来一进来要看 5 层控件才知道自己在看哪天的什么：导航大标题「记录」+ 右上角三个控件（日期胶囊 / 日周月菜单 / 布局按钮）
    // + 分段控件 + 非今天时的「当前查看」横幅 + 展开的日历卡。现在：三个分类做成大号文字 Tab（选中 28pt，其它 17pt 灰），
    // 右边只留一个日期胶囊；点它原地展开时间面板（日 / 周 / 月 / 自定义 + 周历条），面板浮在卡片上面、不推动内容。

    private static let categories = ["训练", "饮食", "身体"]

    private var dateChipTitle: String {
        if timeScope == .day { return isToday ? "今天" : ClubDates.label(selectedDate, format: "M月d日") }
        return activeRange.label
    }

    private var pinnedTopHeader: some View {
        HStack(alignment: .bottom, spacing: 18) {
            // BUILD187 #5：标题行单独成一个视图，只有它跟着滑动进度刷新；记录页本身滑动时不重算。
            BojiRecordsCategoryTabs(categories: Self.categories, selected: category, progress: pagerProgress) { item in
                guard item != category else { return }
                // 点标题：翻到那一页（分页停下时再同步 category，触感由 onChange(category) 统一给）。
                withAnimation(.smooth(duration: 0.35)) { pagedSlot = .real(item) }
            }
            Spacer(minLength: 8)
            dateChip
                .padding(.bottom, 6)
        }
        .padding(.top, 6)
        .accessibilityIdentifier("records_category_picker")
        .accessibilityHint("也可以在下面的卡片区左右滑动切换")
        .overlay(alignment: .topLeading) {
            if isCalendarExpanded {
                timePanel
                    .padding(.top, 58)
                    .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .topTrailing)))
            }
        }
    }

    private var dateChip: some View {
        HStack(spacing: 6) {
            if !(isToday && timeScope == .day) {
                // 不是今天：左边一个小「今」，点一下回到今天（代替原来的「当前查看」横幅和「回到今天」按钮）。
                Button {
                    BojiHaptics.selection()
                    var plain = Transaction(); plain.disablesAnimations = true
                    withTransaction(plain) {
                        selectedDate = Date()
                        timeScope = .day
                    }
                } label: {
                    Text("今")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(BojiColor.invertedInk)
                        .frame(width: 26, height: 26)
                        .background(BojiColor.inkPrimary, in: Circle())
                }
                .buttonStyle(.bojiTap)
                .accessibilityLabel("回到今天")
            }
            Button {
                BojiHaptics.tick()
                withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) { isCalendarExpanded.toggle() }
            } label: {
                HStack(spacing: 4) {
                    Text(dateChipTitle)
                        .font(.system(size: 15, weight: .semibold).monospacedDigit())
                        .lineLimit(1)
                    Image(systemName: isCalendarExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(BojiColor.textTertiary)
                }
                .foregroundStyle(BojiColor.textPrimary)
                .padding(.horizontal, 12)
                .frame(height: 32)
                .b180Control(Capsule())
            }
            .buttonStyle(.bojiTap)
            .accessibilityIdentifier("records_calendar_toggle_pill")
            .accessibilityLabel("查看日期：\(dateChipTitle)")
        }
        .fixedSize()
    }

    /// BUILD185 #1：时间面板展开时，下面的卡片区垫一层轻遮罩（浅色黑 8%，深色黑 30%），点一下收起。
    @ViewBuilder private var recordsPanelScrim: some View {
        if isCalendarExpanded {
            Color.black.opacity(recordsScheme == .dark ? 0.30 : 0.08)
                .ignoresSafeArea(edges: .bottom)
                .contentShape(Rectangle())
                .onTapGesture {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) { isCalendarExpanded = false }
                }
                .transition(.opacity)
                .accessibilityLabel("收起时间面板")
                .accessibilityAddTraits(.isButton)
        }
    }

    /// 时间面板：第一行日 / 周 / 月 / 自定义，下面是周历条（左右箭头换周）、月历入口。
    private var timePanel: some View {
        VStack(spacing: 10) {
            Picker("时间范围", selection: Binding(get: { timeScope }, set: { scope in
                BojiHaptics.selection()
                if scope == .custom {
                    showCustomRangeSheet = true
                } else {
                    var plain = Transaction(); plain.disablesAnimations = true
                    withTransaction(plain) { timeScope = scope }
                }
            })) {
                ForEach(BojiTimeScope.allCases) { scope in
                    Text(scope.rawValue).tag(scope)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("records_scope_menu")
            recordsCalendarFloatingCard
                // 周历条左右滑换周（日 / 周模式）或换月（月模式）；只认明显的横滑，不影响页面上下滚。
                .simultaneousGesture(
                    DragGesture(minimumDistance: 24)
                        .onEnded { value in
                            let dx = value.translation.width, dy = value.translation.height
                            guard abs(dx) > 50, abs(dx) > abs(dy) * 1.6, timeScope != .custom else { return }
                            let step = dx < 0 ? 1 : -1
                            if step > 0 {
                                guard timeScope.canStepForward(from: selectedDate) else { return }
                            }
                            BojiHaptics.selection()
                            var plain = Transaction(); plain.disablesAnimations = true
                            withTransaction(plain) {
                                let today = ClubDates.calendar.startOfDay(for: Date())
                                let candidate: Date
                                if timeScope == .day {
                                    candidate = ClubDates.calendar.date(byAdding: .day, value: 7 * step, to: selectedDate) ?? selectedDate
                                } else {
                                    candidate = timeScope.shiftedAnchor(selectedDate, by: step)
                                }
                                selectedDate = ClubDates.isFuture(candidate) ? today : candidate
                            }
                        }
                )
        }
        // BUILD185 #1：原来面板是玻璃材质，浮在卡片上时后面的文字透出来、看不清。
        // 改成实色卡片（浅色白 / 深色 #1C1C1E）+ 发丝线 + 阴影；后面再垫一层轻遮罩（recordsPanelScrim）。
        .padding(14)
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(BojiColor.outline, lineWidth: 0.5))
        .shadow(color: .black.opacity(0.14), radius: 24, y: 10)
    }


    /// 悬浮白底毛玻璃日历卡片（带浅灰内嵌槽位、前/后周期切换、训练绿点+饮食橙点状态及选日期入口）
    private var recordsCalendarFloatingCard: some View {
        let dates = CalendarWindow.dates(centeredOn: selectedDate)
        let selectedLog = store.log(for: selectedDate)
        let trainedSets = selectedLog.trainingLog.completedSets
        let mealKcal = Int(selectedLog.calories.rounded())
        let canForward = timeScope.canStepForward(from: selectedDate)

        return BojiPlainPanel(padding: 0) {
            VStack(spacing: 10) {
                // 顶栏：前移 / 当前日期标签 / 后移 + 回今天 + 月历选择
                HStack(spacing: 8) {
                    Button {
                        BojiHaptics.tick()
                        // BUILD182 #4：日期驱动整个看板，不做动画（掉帧）。
                        var plain = Transaction(); plain.disablesAnimations = true
                        withTransaction(plain) { selectedDate = timeScope.shiftedAnchor(selectedDate, by: -1) }
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(BojiColor.textPrimary)
                            .frame(width: 28, height: 28)
                            .background(BojiColor.subtleSurface, in: Circle())
                    }
                    .buttonStyle(.bojiTap)

                    Text(ClubDates.label(selectedDate, format: "yyyy年M月d日 EEE"))
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .foregroundStyle(BojiColor.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)

                    Button {
                        BojiHaptics.tick()
                        var plain = Transaction(); plain.disablesAnimations = true
                        withTransaction(plain) {
                            let candidate = timeScope.shiftedAnchor(selectedDate, by: 1)
                            let today = ClubDates.calendar.startOfDay(for: Date())
                            selectedDate = ClubDates.isFuture(candidate) ? today : candidate
                        }
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(canForward ? BojiColor.textPrimary : BojiColor.textTertiary)
                            .frame(width: 28, height: 28)
                            .background(BojiColor.subtleSurface, in: Circle())
                    }
                    .buttonStyle(.bojiTap)
                    .disabled(!canForward)

                    Spacer(minLength: 4)

                    if !isToday {
                        Button {
                            BojiHaptics.selection()
                            var plain = Transaction(); plain.disablesAnimations = true
                            withTransaction(plain) { selectedDate = Date() }
                        } label: {
                            Text("今天")
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(BojiColor.actionBlue.opacity(0.14), in: Capsule())
                                .foregroundStyle(BojiColor.actionBlue)
                        }
                        .buttonStyle(.bojiTap)
                    }

                    Button {
                        BojiHaptics.tick()
                        showDatePickerSheet = true
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "calendar")
                            Text("月历")
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(BojiColor.actionBlue)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(BojiColor.actionBlue.opacity(0.10), in: Capsule())
                    }
                    .buttonStyle(.bojiTap)

                    // BUILD214 #5：手动补记以前的训练和身体数据，统一放在这里。
                    Menu {
                        if !isToday {
                            Button {
                                let saved = store.log(for: selectedDate).trainingLog.workoutSavedAt != nil
                                backfillRoute = BojiBackfillRoute(date: selectedDate, startsNewSession: saved)
                            } label: {
                                Label("补记\(ClubDates.label(selectedDate))的训练", systemImage: "dumbbell")
                            }
                        }
                        Button { bodyBackfillRoute = BojiBackfillRoute(date: selectedDate) } label: {
                            Label("补记身体数据", systemImage: "scalemass")
                        }
                        if !hiddenHealthKinds.isEmpty || !hiddenHealthIDs.isEmpty {
                            Section {
                                Button {
                                    hiddenHealthKinds = ""
                                    hiddenHealthIDs = ""
                                    BojiToastCenter.shared.show("已恢复显示 Apple 健康里的运动")
                                } label: {
                                    Label("恢复显示隐藏的健康运动", systemImage: "eye")
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "plus")
                            Text("补记")
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(BojiColor.textPrimary.opacity(0.08), in: Capsule())
                    }
                    .accessibilityLabel("补记训练或身体数据")
                }

                // 7 日内嵌浅灰槽位日历条。
                // 状态先算好再进 ForEach：原来每格 body 里都取一次 log，滑动时会被反复重算。
                let dayCells = dates.map { date -> RecordsWeekCell in
                    let log = store.log(for: date)
                    return RecordsWeekCell(
                        id: date,
                        dayNum: ClubDates.calendar.component(.day, from: date),
                        weekday: ClubDates.label(date, format: "EEE").replacingOccurrences(of: "周", with: ""),
                        trained: log.hasConfirmedTraining || log.trainingLog.completedSets > 0,
                        diet: !log.meals.isEmpty)
                }
                HStack(spacing: 4) {
                    ForEach(dayCells) { cell in
                        let isSelected = ClubDates.calendar.isDate(cell.id, inSameDayAs: selectedDate)
                        let isTodayCell = ClubDates.calendar.isDateInToday(cell.id)
                        let isFutureCell = ClubDates.isFuture(cell.id)

                        Button {
                            guard !isSelected && !isFutureCell else { return }
                            BojiHaptics.selection()
                            // BUILD168 P1-2：selectedDate 驱动整个记录页，原来包在弹簧动画里，
                            // 点一下日期整页 7000 行的看板一起做弹簧插值，就是「掉帧」的来源。
                            // 现在只有选中圆点做 matchedGeometryEffect，页面数据直接切换。
                            withAnimation(.snappy(duration: 0.22)) { recordsSelectionMarker = cell.id }
                            var plain = Transaction(); plain.disablesAnimations = true
                            withTransaction(plain) {
                                selectedDate = cell.id
                                if timeScope != .day { timeScope = .day }
                            }
                        } label: {
                            VStack(spacing: 4) {
                                Text(cell.weekday)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(isFutureCell ? BojiColor.textTertiary.opacity(0.42) : (isSelected || isTodayCell ? BojiColor.actionBlue : BojiColor.textTertiary))
                                Text("\(cell.dayNum)")
                                    .font(.system(size: 15, weight: isSelected || isTodayCell ? .bold : .medium, design: .rounded).monospacedDigit())
                                    .foregroundStyle(isFutureCell ? BojiColor.textTertiary.opacity(0.42) : (isSelected || isTodayCell ? BojiColor.actionBlue : BojiColor.textPrimary))
                                // 角标保留语义色，不再随选中反白：反白后绿点橙点都看不出区别。
                                HStack(spacing: 3) {
                                    Circle()
                                        .fill(cell.trained ? BojiColor.emerald : Color.clear)
                                        .frame(width: 5, height: 5)
                                    Circle()
                                        .fill(cell.diet ? Color.orange : Color.clear)
                                        .frame(width: 5, height: 5)
                                }
                                .frame(height: 5)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background {
                                // 选中：强调色浅底胶囊（原来是 inkPrimary 近黑实心块）；今天：只把数字标成强调色。
                                if ClubDates.calendar.isDate(cell.id, inSameDayAs: recordsSelectionMarker ?? selectedDate) {
                                    Capsule(style: .continuous)
                                        .fill(BojiColor.actionBlue.opacity(0.14))
                                        .matchedGeometryEffect(id: "records-day-marker", in: recordsCalendarNS)
                                }
                            }
                        }
                        .buttonStyle(BojiRowPressStylePublic())
                        .disabled(isFutureCell)
                        .accessibilityLabel("\(cell.weekday) \(cell.dayNum)\(isTodayCell ? "，今天" : (isFutureCell ? "，未来日期不可选" : ""))")
                    }
                }
                .padding(.vertical, 2)
                .bojiOnChange(of: selectedDate) { _, date in
                    // 外部（左右箭头 / 月历 / 回今天）改了日期时，选中圆点跟上。
                    if let marker = recordsSelectionMarker, ClubDates.calendar.isDate(marker, inSameDayAs: date) { return }
                    recordsSelectionMarker = date
                }

                // 底部当日摘要状态行
                HStack(spacing: 10) {
                    HStack(spacing: 4) {
                        Circle().fill(BojiColor.emerald).frame(width: 6, height: 6)
                        Text(trainedSets > 0 ? "训练 \(trainedSets) 组" : "未训练")
                    }
                    Text(" ")
                    HStack(spacing: 4) {
                        Circle().fill(Color.orange).frame(width: 6, height: 6)
                        Text(mealKcal > 0 ? "饮食 \(mealKcal) kcal" : "未记饮食")
                    }
                    Spacer()
                    Button {
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                            isCalendarExpanded = false
                        }
                    } label: {
                        Text("收起日历")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                    .buttonStyle(.bojiTap)
                }
                .font(.caption2.weight(.medium))
                .foregroundStyle(BojiColor.textSecondary)
                .padding(.horizontal, 4)
            }
        }
    }

    // MARK: - 1. 训练看板

    /// 首次进入记录页（训练/饮食/身体任一页）时，复用首页同源引导手势提示「长按卡片，自由拖动排序」。
    private func scheduleRecordsDragCoachIfNeeded() {
        let owner = store.editingAccountID
        guard owner != nil,
              !UIAccessibility.isVoiceOverRunning,
              !BojiCoachRules.done(.recordsDrag, owner: owner),
              BojiCoachRules.recordsSessions(owner: owner) < 2,
              !showRecordsDragCoach else { return }
        recordsDragCoachTask?.cancel()
        recordsDragCoachTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled, BojiCoachRules.nothingPresented, !reorderingCards else { return }
            BojiCoachRules.noteRecordsSession(owner: owner)
            withAnimation(.easeOut(duration: 0.3)) { showRecordsDragCoach = true }
            if !dashboardReduceMotion {
                try? await Task.sleep(for: .milliseconds(450))
                if !Task.isCancelled && showRecordsDragCoach {
                    recordsCoachNudge = true
                    try? await Task.sleep(for: .milliseconds(380))
                    recordsCoachNudge = false
                }
            }
            try? await Task.sleep(for: .milliseconds(5200))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.35)) { showRecordsDragCoach = false }
            if BojiCoachRules.recordsSessions(owner: owner) >= 2 {
                BojiCoachRules.complete(.recordsDrag, owner: owner)
            }
        }
    }

    @ViewBuilder
    private var trainingDashboard: some View {
        let range = activeRange
        let summary = cachedTrainingSummary ?? BojiTrainingPeriodSummary.compute(state: store.state, range: range)
        let allVisible = layoutStore.visibleOrder(for: .training)
        // v18：近 28 天一次都没练时，「部位 / 动作进步 / 负荷」三张卡都只会写「暂无」。
        // 合成一张「练过之后解锁」卡（占在部位卡的位置），另外两张临时不排进来；拖动排序时把它们原样接回去，不丢顺序。
        let collapsedIDs: [String] = (trainingInsightsCollapsed && allVisible.contains("train_muscles"))
            ? allVisible.filter { $0 == "train_exercises" || $0 == "train_load" }
            : []
        let visible = allVisible.filter { !collapsedIDs.contains($0) }
        if visible.isEmpty {
            hiddenAllCardsPlaceholder(section: .training)
        } else {
            B183ReorderableBento(ids: visible, spacing: 10, span: { _ in 2 }, onCommit: { order in
                var restored = order
                if !collapsedIDs.isEmpty, let at = restored.firstIndex(of: "train_muscles") {
                    restored.insert(contentsOf: collapsedIDs, at: at + 1)
                } else {
                    restored += collapsedIDs
                }
                layoutStore.setVisibleOrder(restored, in: .training)
            }) { cardID in
                customizableCard(id: cardID, section: .training) {
                    trainingCard(for: cardID, range: range, summary: summary)
                }
            }
        }
        // BUILD180 #5：日视图的场次记录已并入「训练总览与趋势」卡底部；只有那张卡被隐藏时才单独显示。
        if timeScope == .day, dayLog.hasConfirmedTraining, !visible.contains("train_overview") {
            todaySessionList
        }
        // BUILD219：训练一级页新增「耗能分布条」与「近 14 周打卡热力墙」，轻点直达三视图训练明细工作台。
        if !trainingInsightsCollapsed {
            let effortRange = timeScope == .day
                ? BojiTimeScope.week.resolve(anchor: selectedDate, customStart: customStartDate, customEnd: customEndDate)
                : range
            let effortItems = BojiWorkoutRecordCollector219.collect(store: store, keys: effortRange.keys)
            if !effortItems.isEmpty {
                Button {
                    BojiHaptics.tick()
                    trainingDetailFocus = .overview
                    trainingDetailInitialTab = 1
                    showTrainingVolumeDetail = true
                } label: {
                    BojiTrainingEffortBar219(items: effortItems, title: timeScope == .day ? "本周耗能分布" : "耗能分布")
                }
                .buttonStyle(.bojiTap)
            }
            BojiTrainingHeatmap14WCard219(store: store, anchorDate: selectedDate) {
                trainingDetailFocus = .overview
                trainingDetailInitialTab = 2
                showTrainingVolumeDetail = true
            }
        }
    }

    @ViewBuilder
    private func trainingCard(for cardID: String, range: BojiTimeScope.DateRange, summary: BojiTrainingPeriodSummary) -> some View {
        switch cardID {
        case "train_load":
            Button {
                BojiHaptics.tick()
                showTrainingLoadDetail = true
            } label: {
                trainingLoadHighlightCard
            }
            .buttonStyle(.bojiTap)
        case "train_overview":
            // BUILD180 #5：总览与趋势合并成一张。
            b180OverviewTrendCard(range: range, summary: summary)
        case "train_trend":
            // 旧 id：已并入 train_overview（reconcile 会去掉它，这里兜底不渲染）。
            EmptyView()
        case "train_muscles":
            if trainingInsightsCollapsed {
                trainingInsightsLockedCard
            } else {
                trainingMusclesCard(range: range, summary: summary)
            }
        case "train_exercises":
            trainingExercisesCard(range: range, summary: summary)
        case "train_running":
            runningEnduranceSection(range: range)
        default:
            EmptyView()
        }
    }

    /// v18：近 28 天没有任何完成组，且部位分布也是空的。
    private var trainingInsightsCollapsed: Bool {
        resolvedMusclesSummary.muscles.isEmpty && (cachedLoad28Summary?.completedSets ?? 0) == 0
    }

    private var trainingInsightsLockedCard: some View {
        BojiCard {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("练过之后，这里会长出更多")
                        .font(BojiType.headline)
                        .foregroundStyle(BojiColor.textPrimary)
                    Text("完成 1 次训练就能看到")
                        .font(BojiType.caption)
                        .foregroundStyle(BojiColor.textSecondary)
                }
                HStack(spacing: 10) {
                    trainingLockedTile("figure.strengthtraining.traditional", "部位分布")
                    trainingLockedTile("chart.line.uptrend.xyaxis", "动作进步")
                    trainingLockedTile("waveform.path.ecg", "训练负荷")
                }
                if let onStartTraining {
                    Button {
                        BojiHaptics.light()
                        onStartTraining()
                    } label: {
                        Label("开始第一练", systemImage: "figure.strengthtraining.traditional")
                    }
                    .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .regular, fillsWidth: true))
                }
            }
        }
    }

    private func trainingLockedTile(_ symbol: String, _ title: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(BojiColor.textTertiary)
            Text(title)
                .font(BojiType.caption)
                .foregroundStyle(BojiColor.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    /// 组类型分布条：热身 / 力竭 / 递减选过之后，在「记录 → 训练」总览里也能看到结果。
    @ViewBuilder
    private func setKindStrip(_ summary: BojiTrainingPeriodSummary) -> some View {
        let items: [(TrainingSetKind, Int)] = [
            (.warmup, summary.warmupSets),
            (.failure, summary.failureSets),
            (.dropSet, summary.dropSets)
        ].filter { $0.1 > 0 }
        if !items.isEmpty {
            // BUILD169：除了个数，再给出「有效组」和力竭占比，让组类型的选择看得到结果。
            let effective = max(0, summary.completedSets - summary.warmupSets)
            let failureRatio = effective > 0 ? Double(summary.failureSets) / Double(effective) : 0
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                        let kind = item.0
                        HStack(spacing: 3) {
                            Text(kind.letter).font(.caption2.weight(.bold))
                            Text("\(kind.title) \(item.1) 组").font(.caption2.weight(.medium))
                        }
                        .foregroundStyle(kind.tint)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(kind.tint.opacity(0.12), in: Capsule())
                    }
                    Spacer(minLength: 0)
                }
                Text("有效组 \(effective) 组" + (summary.warmupSets > 0 ? "（不含热身）" : "")
                     + (summary.failureSets > 0 ? "  力竭占 \(Int((failureRatio * 100).rounded()))%" + (failureRatio >= 0.4 ? "，偏多，注意恢复" : "") : ""))
                    .font(.caption2)
                    .foregroundStyle(failureRatio >= 0.4 ? Color.orange : BojiColor.textSecondary)
            }
        }
    }

    /// BUILD180 #5：「训练总览」+「训练量趋势」合并。
    /// 上面 4 个指标格（次数 / 时长 / 组数 / 容量），点哪个格，下面的柱状图就切到哪个指标；
    /// 计划完成率作为一行小字；PR 只留在「动作表现」卡里；日视图底部附当天场次时间轴。
    @ViewBuilder
    private func b180OverviewTrendCard(range: BojiTimeScope.DateRange, summary: BojiTrainingPeriodSummary) -> some View {
        let trendScope: BojiTimeScope = timeScope == .day ? .week : timeScope
        let trendRange = trendScope.resolve(anchor: selectedDate, customStart: customStartDate, customEnd: customEndDate)
        let tiles: [B180MetricTile] = [
            B180MetricTile(metric: .sessions, title: "次数", value: "\(summary.sessionCount)", unit: ""),
            B180MetricTile(metric: .duration, title: "时长", value: "\(summary.totalDurationMinutes)", unit: "分"),
            B180MetricTile(metric: .sets, title: "组数", value: "\(summary.completedSets)", unit: ""),
            B180MetricTile(metric: .volume, title: "容量",
                           value: summary.totalVolumeKG >= 10000
                               ? (summary.totalVolumeKG / 1000).formatted(.number.precision(.fractionLength(1)))
                               : Int(summary.totalVolumeKG.rounded()).formatted(.number.grouping(.automatic)),
                           unit: summary.totalVolumeKG >= 10000 ? "吨" : "kg")
        ]
        // BUILD182 #10：卡片高度从 380–520 收到约 220：图表 150 → 88（点「明细」看大图），
        // 组类型分布和当天场次时间线收进底部一行「展开」。
        let sessions = (timeScope == .day && dayLog.hasConfirmedTraining) ? (dayLog.workoutSessions ?? []).filter { $0.cancelledAt == nil } : []
        let hasKinds = summary.warmupSets + summary.failureSets + summary.dropSets > 0
        BojiCard {
            VStack(alignment: .leading, spacing: 12) {
                BojiRecordCardHeader(
                    title: "训练总览",
                    symbol: "square.grid.2x2.fill",
                    tint: chartAccent,
                    subtitle: summary.plannedSets > 0
                        ? "\(range.label)  已完成 \(Int((summary.completionRate * 100).rounded()))%"
                        : (summary.trainingDays > 0 ? "\(range.label)  \(summary.trainingDays) 个训练日" : range.label)
                ) {
                    Button {
                        BojiHaptics.tick()
                        trainingDetailFocus = .overview
                        trainingDetailInitialTab = 0
                        showTrainingVolumeDetail = true
                    } label: {
                        HStack(spacing: 3) {
                            Text("明细")
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(BojiColor.textSecondary)
                    }
                    .buttonStyle(.bojiTap)
                }

                // v18：先给一个大数字（当前选中的指标），四个小格只做切换；原来四个灰格同权重并排，眼睛不知道看哪里。
                let selectedTile = tiles.first { $0.metric == trainingTrendMetric } ?? tiles[0]
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(selectedTile.value)
                            .font(BojiType.hero)
                            .foregroundStyle(summary.sessionCount == 0 ? BojiColor.zeroValueInk : BojiColor.textPrimary)
                            .contentTransition(.numericText())
                        Text(Self.heroUnit(for: selectedTile))
                            .font(BojiType.unit)
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                    .animation(.snappy(duration: 0.25), value: trainingTrendMetric)
                }

                B180MetricSelector(tiles: tiles, selection: $trainingTrendMetric, tint: chartAccent)

                VStack(alignment: .leading, spacing: 6) {
                    Text(trainingTrendMetric.rawValue + "趋势  " + trendRange.label)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(BojiColor.textTertiary)
                    BojiScrubbableBarChart(
                        points: BojiTrainingPeriodSummary.series(
                            state: store.state,
                            scope: trendScope,
                            range: trendRange,
                            metric: trainingTrendMetric
                        ),
                        unit: trainingTrendMetric.unit,
                        accent: chartAccent,
                        height: 88
                    )
                    // 切换指标时柱子从底部重新长出来。
                    .modifier(B180GrowFromBottom())
                    .id(trainingTrendMetric)
                }

                if !sessions.isEmpty || hasKinds {
                    Button {
                        BojiHaptics.tick()
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) { overviewDetailsExpanded.toggle() }
                    } label: {
                        HStack(spacing: 6) {
                            Text(sessions.isEmpty ? "组类型分布" : "今天 \(sessions.count) 场" + (hasKinds ? "  组类型" : ""))
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(BojiColor.textSecondary)
                            Spacer()
                            Text(overviewDetailsExpanded ? "收起" : "展开")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(BojiColor.textTertiary)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(BojiColor.textTertiary)
                                .rotationEffect(.degrees(overviewDetailsExpanded ? 180 : 0))
                        }
                        .frame(height: 28)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.bojiTap)
                }

                if overviewDetailsExpanded {
                    setKindStrip(summary)
                    if !sessions.isEmpty {
                        Divider().overlay(BojiColor.divider)
                        B180SessionTimeline(
                            rows: sessions.map { session in
                                let exercises = dayLog.exercises.filter { $0.workoutSessionID == session.id }
                                return B180SessionTimelineRow(
                                    id: session.id,
                                    time: sessionTimeLabel(session),
                                    symbol: B180SessionDescriptor.symbol(exercises: exercises, session: session),
                                    title: B180SessionDescriptor.typeTitle(exercises: exercises, session: session),
                                    summary: B180SessionDescriptor.summary(exercises: exercises, session: session)
                                )
                            },
                            destination: { id in AnyView(ClubWorkoutSummaryView(date: selectedDate, sessionID: id)) }
                        )
                    }
                }
            }
        }
    }

    /// 总览大数字后面跟的单位词。
    private static func heroUnit(for tile: B180MetricTile) -> String {
        switch tile.metric {
        case .sessions: return "次训练"
        case .duration: return "分钟"
        case .sets: return "组"
        case .volume: return tile.unit + " 容量"
        }
    }

    @ViewBuilder
    private func trainingOverviewCard(range: BojiTimeScope.DateRange, summary: BojiTrainingPeriodSummary) -> some View {
        BojiGlassCard(radius: 20, padding: 14) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(range.label)  训练核心总览")
                            .font(.headline.weight(.bold))
                        Text("点击任意指标可查看逐组明细")
                            .font(.caption2)
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                    Spacer()
                    Button {
                        BojiHaptics.tick()
                        trainingDetailFocus = .overview
                        trainingDetailInitialTab = 0
                        showTrainingVolumeDetail = true
                    } label: {
                        HStack(spacing: 3) {
                            Text("详细报表")
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .bold))
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BojiColor.actionBlue)
                    }
                    .buttonStyle(.bojiTap)
                }

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                    Button {
                        BojiHaptics.tick()
                        trainingDetailFocus = .overview
                        trainingDetailInitialTab = 0
                        showTrainingVolumeDetail = true
                    } label: {
                        BojiBentoMetricCell(
                            title: "训练次数/天数",
                            value: "\(summary.sessionCount)次 / \(summary.trainingDays)天",
                            highlight: summary.sessionCount > 0
                        )
                    }
                    .buttonStyle(.bojiTap)

                    Button {
                        BojiHaptics.tick()
                        trainingDetailFocus = .overview
                        trainingDetailInitialTab = 0
                        showTrainingVolumeDetail = true
                    } label: {
                        BojiBentoMetricCell(
                            title: "训练时长",
                            value: summary.totalDurationMinutes > 0 ? "\(summary.totalDurationMinutes)" : "0",
                            unit: "分钟"
                        )
                    }
                    .buttonStyle(.bojiTap)

                    Button {
                        BojiHaptics.tick()
                        trainingDetailFocus = .sets
                        showTrainingVolumeDetail = true
                    } label: {
                        BojiBentoMetricCell(
                            title: "完成组数",
                            value: "\(summary.completedSets)",
                            unit: summary.plannedSets > 0 ? "/\(summary.plannedSets)组" : "组"
                        )
                    }
                    .buttonStyle(.bojiTap)

                    Button {
                        BojiHaptics.tick()
                        trainingDetailFocus = .muscles
                        showTrainingVolumeDetail = true
                    } label: {
                        BojiBentoMetricCell(
                            title: "训练总容量",
                            value: Int(summary.totalVolumeKG.rounded()).formatted(.number.grouping(.automatic)),
                            unit: "kg"
                        )
                    }
                    .buttonStyle(.bojiTap)

                    Button {
                        BojiHaptics.tick()
                        trainingDetailFocus = .sets
                        showTrainingVolumeDetail = true
                    } label: {
                        BojiBentoMetricCell(
                            title: "计划完成率",
                            value: summary.plannedSets > 0 ? "\(Int((summary.completionRate * 100).rounded()))%" : "—"
                        )
                    }
                    .buttonStyle(.bojiTap)

                    Button {
                        BojiHaptics.tick()
                        trainingDetailFocus = .pr
                        showTrainingVolumeDetail = true
                    } label: {
                        BojiBentoMetricCell(
                            title: "突破 PR",
                            value: "\(summary.prCount)",
                            unit: "项",
                            highlight: summary.prCount > 0
                        )
                    }
                    .buttonStyle(.bojiTap)
                }

                setKindStrip(summary)
            }
        }
    }

    @ViewBuilder
    private func trainingTrendCard(range: BojiTimeScope.DateRange) -> some View {
        let trendScope: BojiTimeScope = timeScope == .day ? .week : timeScope
        let trendRange = trendScope.resolve(anchor: selectedDate, customStart: customStartDate, customEnd: customEndDate)
        BojiGlassCard(radius: 20, padding: 14) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("容量与训练趋势")
                            .font(.headline.weight(.bold))
                        Text(trendRange.label)
                            .font(.caption2)
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                    Spacer()
                    Picker("趋势指标", selection: Binding(
                        get: { trainingTrendMetric },
                        set: { next in
                            BojiHaptics.selection()
                            withAnimation(BojiMotion.smoothSpring()) { trainingTrendMetric = next }
                        }
                    )) {
                        ForEach(BojiTrainingPeriodSummary.TrendMetric.allCases) { m in
                            Text(m.rawValue).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(maxWidth: 168)
                }

                BojiScrubbableBarChart(
                    points: BojiTrainingPeriodSummary.series(
                        state: store.state,
                        scope: trendScope,
                        range: trendRange,
                        metric: trainingTrendMetric
                    ),
                    unit: trainingTrendMetric.unit,
                    accent: chartAccent,
                    height: 165
                )
            }
        }

    }

    @ViewBuilder
    private func trainingMusclesCard(range: BojiTimeScope.DateRange, summary: BojiTrainingPeriodSummary) -> some View {
        let muscleSummary = resolvedMusclesSummary
        let scopeTitle = summary.muscles.isEmpty && timeScope == .day ? "近 7 天" : range.label
        BojiCard {
            VStack(alignment: .leading, spacing: 14) {
                BojiRecordCardHeader(
                    title: "肌群分布",
                    symbol: "figure.strengthtraining.traditional",
                    tint: chartAccent
                ) {
                    if !muscleSummary.muscles.isEmpty {
                        Button {
                            BojiHaptics.tick()
                            showTrainingMuscleDetail = true
                        } label: {
                            HStack(spacing: 3) {
                                Text("明细")
                                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                            }
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(BojiColor.textSecondary)
                        }
                        .buttonStyle(.bojiTap)
                    } else {
                        Text("\(scopeTitle)部位占比")
                            .font(.system(size: 11))
                            .foregroundStyle(BojiColor.textTertiary)
                    }
                }

                if muscleSummary.muscles.isEmpty {
                    Text("暂无训练数据")
                        .font(.caption)
                        .foregroundStyle(BojiColor.textSecondary)
                        .padding(.vertical, 6)
                } else {
                    Button {
                        BojiHaptics.tick()
                        showTrainingMuscleDetail = true
                    } label: {
                        VStack(alignment: .leading, spacing: 14) {
                            B180MuscleHeatMap(
                                sets: Dictionary(muscleSummary.muscles.map { ($0.muscle, $0.sets) }, uniquingKeysWith: +),
                                tint: chartAccent,
                                showsBack: true
                            )
                            .frame(maxHeight: 180)

                            Divider().overlay(BojiColor.divider)

                            let maxSets = muscleSummary.muscles.map(\.sets).max() ?? 1
                            let totalSets = max(1, muscleSummary.muscles.reduce(0) { $0 + $1.sets })
                            VStack(spacing: 8) {
                                ForEach(Array(muscleSummary.muscles.prefix(3).enumerated()), id: \.element.id) { idx, item in
                                    muscleRow(item, maxSets: maxSets, totalSets: totalSets, delay: Double(idx) * 0.05)
                                }
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("查看肌群分布明细")
                }
            }
        }
    }

    @ViewBuilder
    private func trainingExercisesCard(range: BojiTimeScope.DateRange, summary: BojiTrainingPeriodSummary) -> some View {
        let trendScope: BojiTimeScope = timeScope == .day ? .week : timeScope
        let trendRange = trendScope.resolve(anchor: selectedDate, customStart: customStartDate, customEnd: customEndDate)
        let fallback7 = cachedLoad7Summary ?? BojiTrainingPeriodSummary.compute(state: store.state, range: trendRange)
        let exSummary = summary.exercises.isEmpty && timeScope == .day
            ? fallback7
            : summary
        // BUILD185 #17：「动作表现与重量档案」改名「动作进步」，一行一个动作：名字 + 最佳重量 + 近 8 次的小折线 + 变化。
        // 原来每行左边一个字母方块、中间「x 组 · y 次 · 容量 z kg」、右边 1RM 小字，信息重复、看不出进步。
        BojiCard {
            BojiRecordCardHeader(
                title: "动作进步",
                symbol: "dumbbell.fill",
                tint: chartAccent
            ) {
                if !exSummary.exercises.isEmpty {
                    Button {
                        BojiHaptics.tick()
                        showTrainingPRDetail = true
                    } label: {
                        HStack(spacing: 3) {
                            Text("全部")
                            Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                        }
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(BojiColor.textSecondary)
                    }
                    .buttonStyle(.bojiTap)
                }
            }

            if exSummary.exercises.isEmpty {
                Text("暂无动作记录")
                    .font(.system(size: 15))
                    .foregroundStyle(BojiColor.textSecondary)
            } else {
                let rows = Array(exSummary.exercises.filter { $0.bestWeight > 0 || $0.reps > 0 }.prefix(5))
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { idx, ex in
                        Button {
                            BojiHaptics.tick()
                            inspectedExercise = ex
                        } label: {
                            exerciseProgressRow(ex, index: idx)
                        }
                        .buttonStyle(.bojiTap)
                        if idx < rows.count - 1 {
                            Rectangle().fill(BojiColor.divider).frame(height: 0.5)
                        }
                    }
                }
            }
        }
    }

    /// 一行：名字（+ 新纪录小绿点）/ 最佳表现 / 近 8 次折线 / 和最早那次比的变化（自重动作自动按次数走势）。
    private func exerciseProgressRow(_ ex: BojiTrainingPeriodSummary.ExercisePerformance, index: Int = 0) -> some View {
        let history = Array(ex.history.sorted { $0.date < $1.date }.suffix(8))
        let isBodyweight = ex.bestWeight <= 0
        let deltaWeight: Double? = (!isBodyweight && history.count >= 2) ? (history.last!.bestWeight - history.first!.bestWeight) : nil
        let deltaReps: Int? = (isBodyweight && history.count >= 2) ? (history.last!.reps - history.first!.reps) : nil
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(ex.name)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(BojiColor.textPrimary)
                        .lineLimit(1)
                    if ex.isAllTimePR {
                        Circle().fill(BojiColor.emerald).frame(width: 6, height: 6)
                            .accessibilityLabel("新纪录")
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    if ex.bestWeight > 0 {
                        Text(ex.bestWeight.formatted(.number.precision(.fractionLength(0...1))))
                            .font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(BojiColor.textPrimary)
                        Text(ex.isAssisted ? "辅助 kg" : "kg").font(.system(size: 11)).foregroundStyle(BojiColor.textSecondary)
                    } else {
                        Text("\(max(ex.maxSetReps, ex.reps))")
                            .font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(BojiColor.textPrimary)
                        Text("次  自重").font(.system(size: 11)).foregroundStyle(BojiColor.textSecondary)
                    }
                }
            }
            Spacer(minLength: 8)
            if history.count >= 2 {
                BojiAnimatedRevealMask197(delay: Double(index) * 0.045) {
                    Chart(Array(history.enumerated()), id: \.offset) { item in
                        LineMark(
                            x: .value("次", item.offset),
                            y: .value(isBodyweight ? "次数" : "重量", isBodyweight ? Double(item.element.reps) : item.element.bestWeight)
                        )
                        .interpolationMethod(.monotone)
                        .foregroundStyle(BojiColor.textPrimary.opacity(0.7))
                        .lineStyle(StrokeStyle(lineWidth: 1.6, lineCap: .round))
                    }
                    .chartXAxis(.hidden)
                    .chartYAxis(.hidden)
                    .chartYScale(domain: .automatic(includesZero: false))
                }
                .frame(width: 64, height: 26)
                .accessibilityHidden(true)
            }
            let deltaLabel: String = {
                if let dw = deltaWeight {
                    return abs(dw) < 0.05 ? "持平" : (dw > 0 ? "+" : "−") + abs(dw).formatted(.number.precision(.fractionLength(0...1))) + " kg"
                }
                if let dr = deltaReps {
                    return dr == 0 ? "持平" : (dr > 0 ? "+\(dr) 次" : "−\(abs(dr)) 次")
                }
                return "第一次"
            }()
            let improved = (deltaWeight ?? 0) > 0.05 || (deltaReps ?? 0) > 0
            Text(deltaLabel)
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .foregroundStyle(improved ? BojiColor.emerald : BojiColor.textSecondary)
                .frame(width: 62, alignment: .trailing)
        }
        .frame(minHeight: 60)
        .contentShape(Rectangle())
    }

    // MARK: - 训练负荷亮点卡（使用预计算缓存，保证滑动 120Hz 零掉帧）

    private var trainingLoadHighlightCard: some View {
        let sum7 = cachedLoad7Summary
        let sum28 = cachedLoad28Summary
        let sets7 = sum7?.completedSets ?? 0
        let sets28 = sum28?.completedSets ?? 0
        let vol7 = sum7?.totalVolumeKG ?? 0
        let vol28 = sum28?.totalVolumeKG ?? 0

        let avg7 = (vol7 + Double(sets7 * 80)) / 7.0
        let avg28 = max(1.0, (vol28 + Double(sets28 * 80)) / 28.0)
        let ratioPct = sets28 > 0 ? Int(((avg7 / avg28) * 100).rounded()) : (sets7 > 0 ? 100 : 0)
        let hasData = sets7 > 0 || sets28 > 0
        let zone: (title: String, tint: Color) = {
            if ratioPct < 65 { return ("低于平时", BojiColor.textSecondary) }
            if ratioPct <= 125 { return ("负荷稳定", BojiSemantic.success) }
            return ("高于平时", BojiSemantic.warning)
        }()

        // v18：大半圆仪表 + 一整句「负荷稳定 近 7 天为 28 天日均的 xx%」换成：大数字 + 状态词 + 一根三段横条。
        return BojiCard {
            VStack(alignment: .leading, spacing: 12) {
                BojiRecordCardHeader(
                    title: "训练负荷",
                    symbol: "waveform.path.ecg",
                    tint: chartAccent
                ) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(BojiColor.textTertiary)
                }

                if hasData {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(ratioPct)%")
                            .font(BojiType.hero)
                            .foregroundStyle(BojiColor.textPrimary)
                            .contentTransition(.numericText())
                        Text(zone.title)
                            .font(BojiType.headline)
                            .foregroundStyle(zone.tint)
                    }
                    B180LoadZoneBar(ratioPercent: ratioPct)
                    Text("近 7 天日均 ÷ 近 28 天日均")
                        .font(BojiType.caption)
                        .foregroundStyle(BojiColor.textTertiary)
                } else {
                    Text("练满几次后显示和平时比的负荷变化")
                        .font(BojiType.secondary)
                        .foregroundStyle(BojiColor.textSecondary)
                }
            }
        }
    }

    private var todaySessionList: some View {
        let sessions = (dayLog.workoutSessions ?? []).filter { $0.cancelledAt == nil }
        return VStack(alignment: .leading, spacing: 8) {
            Text("今日训练场次记录")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(BojiColor.textSecondary)
            ForEach(Array(sessions.enumerated()), id: \.element.id) { index, session in
                let completed = ClubWorkoutSummaryRules.make(state: store.state, date: selectedDate, sessionID: session.id)?
                    .exercises.flatMap(\.sets).filter(\.validCompletion).count ?? 0
                let rpeScore = store.editingAccountID.flatMap { ClubWorkoutFeedbackStore.load(owner: $0, session: session.id)?.effortRating }
                NavigationLink {
                    ClubWorkoutSummaryView(date: selectedDate, sessionID: session.id)
                } label: {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text("第 \(index + 1) 场训练").font(.subheadline.weight(.semibold))
                                if let rpe = rpeScore, (1...10).contains(rpe) {
                                    let badge = effortBadgeStyle(rpe)
                                    Text("耗能 \(rpe)  \(badge.label)")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(badge.color)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(badge.color.opacity(0.14), in: Capsule())
                                }
                            }
                            Text(sessionTimeLabel(session)).font(.caption).foregroundStyle(BojiColor.textSecondary)
                        }
                        Spacer()
                        let sessionExercises = dayLog.exercises.filter { $0.workoutSessionID == session.id }
                        Text(B180SessionDescriptor.kind(exercises: sessionExercises, session: session) == .strength
                             ? "\(completed) 组"
                             : B180SessionDescriptor.compactSummary(exercises: sessionExercises, session: session))
                            .font(.subheadline.monospacedDigit())
                            .lineLimit(1)
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(BojiColor.textPrimary)
                    .padding(14)
                    .clubGlassEffect(in: RoundedRectangle(cornerRadius: ListMetrics.cardCornerRadius, style: .continuous))
                }
                .buttonStyle(.bojiTap)
            }
        }
    }

    private func effortBadgeStyle(_ score: Int) -> (label: String, color: Color) {
        switch score {
        case 1...2: return ("极轻松", .green)
        case 3...4: return ("轻松", BojiColor.emerald)
        case 5...6: return ("适中", Color(red: 0.25, green: 0.52, blue: 0.94))
        case 7...8: return ("较吃力", .orange)
        default: return ("极度吃力", .red)
        }
    }

    private func sessionTimeLabel(_ session: WorkoutSession) -> String {
        guard let start = session.startedAt else { return "时间未记录" }
        let startText = start.formatted(date: .omitted, time: .shortened)
        guard let end = session.endedAt else { return "开始 \(startText)" }
        return "\(startText)–\(end.formatted(date: .omitted, time: .shortened))"
    }

    @ViewBuilder
    private func runningEnduranceSection(range: BojiTimeScope.DateRange) -> some View {
        let records = runTrackStore.records(in: Set(range.keys))
        let totalDistanceKM = records.reduce(0.0) { $0 + $1.distanceKM }
        let totalDurationSec = records.reduce(0) { $0 + $1.durationSeconds }

        // BUILD185 #17：「跑步与耐力档案」改名「跑步」：大号总距离 + 近 6 周每周距离柱 + 最快配速 / 最长距离 + 最近 3 次。
        // 原来是四个彩色小胶囊（累计跑量 / 配速 / 时长 / 爬升）+ 6 行带徽章的记录，信息平铺、没有重点。
        let fastest = records.map(\.avgPaceSeconds).filter { $0 > 0 }.min()
        let longest = records.map(\.distanceKM).max() ?? 0
        let weeks = runWeeklyDistances(endingAt: range.end)
        let weekPeak = max(0.1, weeks.map(\.km).max() ?? 0.1)
        BojiCard {
            BojiRecordCardHeader(
                title: "跑步",
                symbol: "figure.run",
                tint: BojiPalette195.mist
            ) {
                Button {
                    BojiHaptics.tick()
                    EnvelopePresenter.shared.requireAccess(.saveRun, hasAccess: membership.hasMemberAccess) {
                        showingRunLaunchFromRecords = true
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "figure.run")
                        Text("去跑步")
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .bojiControlGlass(in: Capsule(), interactive: true)
                }
                .buttonStyle(.bojiTap)
            }

            if records.isEmpty {
                Text("跑步机和户外跑都会记在这里")
                    .font(.system(size: 15))
                    .foregroundStyle(BojiColor.textSecondary)
            } else {
                HStack(alignment: .bottom, spacing: 16) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: 3) {
                            Text(totalDistanceKM.formatted(.number.precision(.fractionLength(1))))
                                .font(.system(size: 34, weight: .semibold, design: .rounded).monospacedDigit())
                                .foregroundStyle(BojiColor.textPrimary)
                            Text("公里").font(.system(size: 13)).foregroundStyle(BojiColor.textSecondary)
                        }
                        Text("\(range.label)，\(records.count) 次")
                            .font(.system(size: 13))
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                    Spacer(minLength: 8)
                    // 近 6 周每周距离：最后一根是这一周，入场时自底错峰生长。
                    BojiAnimatedRunWeeks197(values: weeks.map(\.km), peak: weekPeak)
                        .frame(height: 44, alignment: .bottom)
                        .accessibilityLabel("近 6 周每周跑量")
                }

                HStack(spacing: 28) {
                    runFact("最快配速", fastest.map { BojiRunMath.paceLabel(secondsPerKM: $0) } ?? "—", unit: fastest == nil ? "" : "/公里")
                    runFact("最长一次", longest.formatted(.number.precision(.fractionLength(1))), unit: "公里")
                    runFact("总用时", BojiRunMath.clockLabel(seconds: totalDurationSec), unit: "")
                    Spacer(minLength: 0)
                }

                VStack(spacing: 0) {
                    ForEach(Array(records.prefix(3).enumerated()), id: \.element.id) { index, rec in
                        Button {
                            BojiHaptics.tick()
                            selectedRunRecord = rec
                        } label: {
                            HStack(spacing: 12) {
                                RunRoutePreviewCanvas(record: rec, compact: true)
                                    .frame(width: 44, height: 36)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(ClubDates.date(fromKey: rec.dateKey).map { ClubDates.label($0, format: "M月d日 EEEE") } ?? rec.dateKey)
                                        .font(.system(size: 15, weight: .medium))
                                        .foregroundStyle(BojiColor.textPrimary)
                                    Text("\(rec.mode.badge)，配速 \(BojiRunMath.paceLabel(secondsPerKM: rec.avgPaceSeconds))")
                                        .font(.system(size: 13).monospacedDigit())
                                        .foregroundStyle(BojiColor.textSecondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                HStack(alignment: .firstTextBaseline, spacing: 2) {
                                    Text(rec.distanceKM.formatted(.number.precision(.fractionLength(2))))
                                        .font(.system(size: 17, weight: .semibold, design: .rounded).monospacedDigit())
                                        .foregroundStyle(BojiColor.textPrimary)
                                    Text("公里").font(.system(size: 11)).foregroundStyle(BojiColor.textSecondary)
                                }
                            }
                            .frame(minHeight: 52)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.bojiTap)
                        if index < min(2, records.count - 1) {
                            Rectangle().fill(BojiColor.divider).frame(height: 0.5).padding(.leading, 56)
                        }
                    }
                }
            }
        }
        .accessibilityIdentifier("records_running_card")
    }

    /// 截至某一天的近 6 周（周一到周日）每周跑量。
    private func runWeeklyDistances(endingAt end: Date) -> [(start: Date, km: Double)] {
        let cal = ClubDates.calendar
        let day = cal.startOfDay(for: end)
        let offset = (cal.component(.weekday, from: day) + 5) % 7
        guard let thisMonday = cal.date(byAdding: .day, value: -offset, to: day) else { return [] }
        return (0..<6).reversed().compactMap { back -> (Date, Double)? in
            guard let start = cal.date(byAdding: .day, value: -7 * back, to: thisMonday) else { return nil }
            let keys = Set((0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: start) }.map(ClubDates.key))
            return (start, runTrackStore.records(in: keys).reduce(0) { $0 + $1.distanceKM })
        }
    }

    private func runFact(_ label: String, _ value: String, unit: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.system(size: 11, weight: .medium)).foregroundStyle(BojiColor.textSecondary)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value).font(.system(size: 17, weight: .semibold, design: .rounded).monospacedDigit()).foregroundStyle(BojiColor.textPrimary)
                if !unit.isEmpty { Text(unit).font(.system(size: 11)).foregroundStyle(BojiColor.textSecondary) }
            }
        }
    }

    private func runSummaryPill(title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(BojiColor.textSecondary)
            Text(value)
                .font(.subheadline.weight(.bold).monospacedDigit())
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(BojiColor.inputSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: - 2. 饮食看板（原创《今日餐盘贴纸画廊》+ Bento 宏量卡片 + 抠图版「今天的时间轴」）

    @ViewBuilder
    private var dietDashboard: some View {
        let range = activeRange
        let dietSummary = cachedDietSummary ?? BojiDietPeriodSummary.compute(state: store.state, range: range)

        // BUILD195 #8：记一餐的入口挪到屏幕底部的胶囊（见 body 的 overlay），顶部这一条不再出现。
        if !BojiRedesign194.enabled { dietQuickRecordBar }

        if !pendingBatches.isEmpty {
            BojiGlassCard {
                Text("识别完成，待确认保存").font(.subheadline.weight(.semibold))
                ForEach(pendingBatches) { job in
                    Button { pendingBatch = job } label: {
                        HStack {
                            Image(systemName: "sparkles")
                            Text(pendingBatchTitle(job)).font(.subheadline)
                            Spacer()
                            Text("核对").font(.caption.weight(.semibold))
                            Image(systemName: "chevron.right").font(.caption)
                        }
                        .foregroundStyle(BojiColor.textPrimary)
                        .padding(10)
                        .background(BojiColor.inputSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.bojiTap)
                }
            }
        }

        let allDietVisible = layoutStore.visibleOrder(for: .diet)
        // v18：日视图里「营养素」和「热量」两张卡合成一张「今日营养」：显示在两者中靠前的那个位置，另一张暂不排进来；
        // 拖动排序后把它接回合并卡的后面，用户保存的顺序和显隐都不变。
        let mergedDietPair = dietMergeActive && allDietVisible.contains("diet_plate") && allDietVisible.contains("diet_calories")
        let dietLead = allDietVisible.first { $0 == "diet_plate" || $0 == "diet_calories" }
        let dietTrail: String? = mergedDietPair ? (dietLead == "diet_plate" ? "diet_calories" : "diet_plate") : nil
        // BUILD219：日视图里「今日饮水」和「饮食计划」是两张独立半宽卡，可自由拖拽上下挪动；
        // 周 / 月视图下如两者均可见，则聚合为一张整宽趋势卡避免重复。
        let mergedRhythmTrend = timeScope != .day && allDietVisible.contains("diet_water218") && allDietVisible.contains("diet_plan218")
        let rhythmLead = allDietVisible.first { $0 == "diet_water218" || $0 == "diet_plan218" }
        let rhythmTrail: String? = mergedRhythmTrend ? (rhythmLead == "diet_water218" ? "diet_plan218" : "diet_water218") : nil
        let visible = allDietVisible.filter { $0 != dietTrail && $0 != rhythmTrail }
        if visible.isEmpty {
            hiddenAllCardsPlaceholder(section: .diet)
        } else {
            B183ReorderableBento(ids: visible, spacing: 10,
                                 // BUILD191 #3 + BUILD219：热量整行，三大营养素三分之一，今日饮水/饮食计划日视图独立半宽（周月聚合整宽）。
                                 span: { id in
                                     if timeScope != .day && BojiRecordsLayoutStore.dietHalfTileIDs.contains(id) {
                                         return B183BentoLayout.full
                                     }
                                     return BojiRecordsLayoutStore.dietSpan(id)
                                 },
                                 onCommit: { order in
                                     var restored = order
                                     if let dietTrail, let lead = dietLead, let at = restored.firstIndex(of: lead) {
                                         restored.insert(dietTrail, at: at + 1)
                                     }
                                     if let rhythmTrail, let lead = rhythmLead, let at = restored.firstIndex(of: lead) {
                                         restored.insert(rhythmTrail, at: at + 1)
                                     }
                                     layoutStore.setVisibleOrder(restored, in: .diet)
                                 }) { cardID in
                customizableCard(id: cardID, section: .diet) {
                    dietCard(for: cardID, dietSummary: dietSummary)
                }
            }
        }

        // BUILD178f #5：「添加记录」原来在饮食页最底部，记得多时要翻很久；已移到饮食页最上方（dietQuickRecordBar）。
    }

    /// BUILD178f #5：饮食页顶部的记录入口：拍照 / 语音 两个主按钮，进页面就能点。
    private var dietQuickRecordBar: some View {
        // BUILD180 #6：一黑一白两个大按钮 → 一条玻璃输入栏：点文字区直接文字记，右边相机 / 麦克风。
        B180DietInputBar(
            onText: { onRecordMeal("文字") },
            onCamera: { onRecordMeal("照片") },
            onVoice: { onRecordMeal("语音") }
        )
    }

    /// v18：只有日视图 + 新版饮食卡时合并「营养素」「热量」。
    private var dietMergeActive: Bool { timeScope == .day && BojiRedesign194.enabled }

    /// v18：「今日营养」= 热量（上）+ 三大营养素（下），一张卡、一条分隔线。
    private func dietMergedNutritionCard(dietSummary: BojiDietPeriodSummary) -> some View {
        VStack(spacing: 0) {
            BojiEnergyCard197(target: target, date: selectedDate, action: { activeNutrientDetail = .calories }, onGoal: {
                EnvelopePresenter.shared.requireAccess(.logMeal, hasAccess: membership.hasMemberAccess) {
                    dietFocus = .calories
                }
            }, embedded: true)
            Rectangle()
                .fill(BojiColor.listDivider)
                .frame(height: ListMetrics.hairline)
                .padding(.horizontal, 18)
            dietPlateCard(dietSummary: dietSummary, embedded: true)
        }
        .bojiDS3Card()
        .clipShape(RoundedRectangle(cornerRadius: BojiDS3.Radius.card, style: .continuous))
    }

    private func dietPlateCard(dietSummary: BojiDietPeriodSummary, embedded: Bool) -> some View {
        BojiNutritionPlate197(
            protein: timeScope == .day ? dayLog.protein : dietSummary.avgProtein,
            carbs: timeScope == .day ? dayLog.carbs : dietSummary.avgCarbs,
            fat: timeScope == .day ? dayLog.fat : dietSummary.avgFat,
            target: target,
            mealsCount: timeScope == .day ? dayLog.knownMeals.count : dietSummary.recordedDays,
            averaged: timeScope != .day,
            isToday: isToday,
            calories: timeScope == .day ? dayLog.calories : Double(dietSummary.avgCalories),
            calorieGoal: timeScope == .day
            ? BojiEnergyLedgerEngine.ledger(store: store, health: health, target: target, date: selectedDate).budget
            : target.targetCaloriesMid,
            embedded: embedded,
            onTap: { nutrient in
                switch nutrient {
                case .protein: activeNutrientDetail = .protein
                case .carbs: activeNutrientDetail = .carbs
                case .fat: activeNutrientDetail = .fat
                }
            }
        )
    }

    @ViewBuilder
    private func dietCard(for cardID: String, dietSummary: BojiDietPeriodSummary) -> some View {
        let mergedHere = dietMergeActive
            && layoutStore.visibleOrder(for: .diet).contains("diet_plate")
            && layoutStore.visibleOrder(for: .diet).contains("diet_calories")
        switch cardID {
        case "diet_plate" where mergedHere, "diet_calories" where mergedHere:
            dietMergedNutritionCard(dietSummary: dietSummary)
        case "diet_plate":
            // BUILD196-fix 问题3：营养素卡（周 / 月视图、或热量卡被隐藏时单独显示）。
            dietPlateCard(dietSummary: dietSummary, embedded: false)
        case "diet_journal":
            // BUILD196 #7：老用户保存的顺序里还有这张卡时不再单独显示（已并进时间轴卡的「手账」视图）。
            if BojiRedesign194.enabled { EmptyView() } else { dietJournalBookGlassCard }
        case "diet_macros":
            // BUILD185 #16：只留标题行；四格各自是独立的半宽卡（下面的 diet_calories … diet_fat）。
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center) {
                    Text(timeScope == .day ? "今日营养目标" : "日均营养目标")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(BojiColor.textPrimary)
                    Text(target.directionBadge)
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(BojiColor.textSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(BojiColor.subtleSurface, in: Capsule())
                    Spacer(minLength: 8)
                    Button {
                        BojiHaptics.tick()
                        EnvelopePresenter.shared.requireAccess(.logMeal, hasAccess: membership.hasMemberAccess) {
                            dietFocus = .calories
                        }
                    } label: {
                        Label("调整目标", systemImage: "slider.horizontal.3")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(BojiColor.cardSurface, in: Capsule())
                            .overlay(Capsule().stroke(BojiColor.borderHairline, lineWidth: 0.6))
                    }
                    .buttonStyle(.bojiTap)
                }
                .padding(.horizontal, 4)
                if let nudge = dietReportNudge {
                    HStack(spacing: 8) {
                        Image(systemName: dinnerLogged ? "checkmark.circle.fill" : "moon.stars")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(dinnerLogged ? BojiColor.emerald : Color.orange)
                        Text(nudge)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(BojiColor.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
        case "diet_calories":
            // BUILD189 #3：当天看「今天的热量」预算卡（静息 + 活动 ± 目标），周 / 月仍看日均
            if timeScope == .day {
                // BUILD197-v13：热量卡换成「余额曲线」（BojiDietCards197.swift）；关掉 BojiRedesign194 时仍用旧卡。
                if BojiRedesign194.enabled {
                    BojiEnergyCard197(target: target, date: selectedDate, action: { activeNutrientDetail = .calories }, onGoal: {
                        EnvelopePresenter.shared.requireAccess(.logMeal, hasAccess: membership.hasMemberAccess) {
                            dietFocus = .calories
                        }
                    })
                } else {
                    BojiEnergyBudgetCard189(target: target, date: selectedDate, action: { activeNutrientDetail = .calories }, onGoal: {
                        EnvelopePresenter.shared.requireAccess(.logMeal, hasAccess: membership.hasMemberAccess) {
                            dietFocus = .calories
                        }
                    })
                }
            } else {
                let calActual = timeScope == .day ? dayLog.calories : Double(dietSummary.avgCalories)
                dietMacroProgressCard(
                    title: "热量",
                    icon: "flame.fill",
                    actual: Int(calActual.rounded()),
                    goal: Int(target.targetCaloriesMid.rounded()),
                    unit: "kcal",
                    tint: Color.orange,
                    style: .continuousBar,
                    energy: target.energyStatus(intake: calActual, dayIsOver: timeScope != .day || !isToday),
                    action: { activeNutrientDetail = .calories }
                )
            }
        case "diet_protein":
            dietMacroCompactCard(
                title: "蛋白质",
                actual: Int((timeScope == .day ? dayLog.protein : dietSummary.avgProtein).rounded()),
                goal: Int(target.targetProteinGrams.rounded()),
                tint: BojiColor.macroProtein,
                action: { activeNutrientDetail = .protein }
            )
        case "diet_carbs":
            dietMacroCompactCard(
                title: "碳水",
                actual: Int((timeScope == .day ? dayLog.carbs : dietSummary.avgCarbs).rounded()),
                goal: Int(target.targetCarbsGrams.rounded()),
                tint: BojiColor.macroCarbs,
                action: { activeNutrientDetail = .carbs }
            )
        case "diet_fat":
            dietMacroCompactCard(
                title: "脂肪",
                actual: Int((timeScope == .day ? dayLog.fat : dietSummary.avgFat).rounded()),
                goal: Int(target.targetFatGrams.rounded()),
                tint: BojiColor.macroFat,
                action: { activeNutrientDetail = .fat }
            )
        case "diet_water218":
            if let owner = store.editingAccountID {
                let schedule = cachedDietSchedule ?? DietSchedule218(store.state.days)
                if timeScope == .day {
                    DietWaterCard218(date: selectedDate, owner: owner, schedule: schedule)
                        .id("water-\(owner)-\(ClubDates.key(selectedDate))")
                } else {
                    DietTrendCard218(date: selectedDate, owner: owner, range: activeRange, schedule: schedule)
                        .id("trend-\(owner)-\(ClubDates.key(selectedDate))-\(timeScope.rawValue)")
                }
            }
        case "diet_plan218":
            if let owner = store.editingAccountID {
                let schedule = cachedDietSchedule ?? DietSchedule218(store.state.days)
                if timeScope == .day {
                    DietPlanCard218(date: selectedDate, owner: owner, schedule: schedule)
                        .id("plan-\(owner)-\(ClubDates.key(selectedDate))")
                } else {
                    DietTrendCard218(date: selectedDate, owner: owner, range: activeRange, schedule: schedule)
                        .id("trend-\(owner)-\(ClubDates.key(selectedDate))-\(timeScope.rawValue)")
                }
            }
        case "diet_timeline":
            if BojiRedesign194.enabled {
                VStack(alignment: .leading, spacing: 10) {
                    // 原生分段双切（时间轴 / 手账）+ 清晰语义「手账本」液态玻璃胶囊
                    HStack(spacing: 10) {
                        Picker("饮食视图", selection: Binding(
                            get: { dietTimelineMode196 },
                            set: { next in
                                guard dietTimelineMode196 != next else { return }
                                BojiHaptics.selection()
                                withAnimation(.snappy(duration: 0.24)) {
                                    dietTimelineMode196 = next
                                }
                            }
                        )) {
                            Text("时间轴").tag(0)
                            Text("手账").tag(1)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 146)

                        Spacer(minLength: 0)

                        Button {
                            BojiHaptics.tick()
                            showDietJournalBook = true
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "book.closed")
                                    .font(.system(size: 13, weight: .semibold))
                                Text("手账本")
                                    .font(.footnote.weight(.medium))
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(BojiColor.textTertiary)
                            }
                            .foregroundStyle(BojiColor.textPrimary)
                            .padding(.horizontal, 12)
                            .frame(height: 34)
                            .background(BojiColor.cardSurface, in: Capsule())
                            .overlay(
                                Capsule().strokeBorder(BojiColor.borderHairline, lineWidth: 0.5)
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("翻看这一周 / 这个月的手账本")
                    }
                    .padding(.horizontal, 2)
                    Group {
                        if dietTimelineMode196 == 1 {
                            dietJournalBookGlassCard
                        } else {
                            dietTimelineSection
                        }
                    }
                    .transition(.opacity)
                    .animation(.easeInOut(duration: 0.25), value: dietTimelineMode196)
                }
            } else {
                dietTimelineSection
            }
        default:
            EmptyView()
        }
    }

    private func dietModePill(title: String, symbol: String, tag: Int) -> some View {
        let on = dietTimelineMode196 == tag
        return Button {
            guard dietTimelineMode196 != tag else { return }
            BojiHaptics.selection()
            withAnimation(.snappy(duration: 0.24)) {
                dietTimelineMode196 = tag
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.footnote.weight(on ? .semibold : .medium))
            }
            .foregroundStyle(on ? BojiColor.invertedInk : BojiColor.textSecondary)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(on ? BojiColor.inkPrimary : Color.clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private enum DietBentoVisualStyle {
        case continuousBar
        case miniBars
    }

    /// BUILD191 #3：三分之一宽的营养小卡（蛋白质 / 碳水 / 脂肪）。一个数字 + 一根进度条，高度固定，
    /// 文字全部单行，不会再把同一行的卡片撑高。
    private func dietMacroCompactCard(
        title: String,
        actual: Int,
        goal: Int,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        let ratio = min(1.0, max(0.0, Double(actual) / Double(max(1, goal))))
        let isZero = actual <= 0
        let over = goal > 0 && actual > goal
        return Button {
            BojiHaptics.selection()
            action()
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Circle().fill(tint).frame(width: 7, height: 7)
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(BojiColor.textSecondary)
                        .lineLimit(1)
                }
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text("\(actual)")
                        .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(isZero ? BojiColor.zeroValueInk : BojiColor.textPrimary)
                        .contentTransition(.numericText())
                    Text("g")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(BojiColor.textSecondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                Text(goal > 0 ? (over ? "超 \(actual - goal) g" : "目标 \(goal) g") : "未设目标")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(over ? Color.orange : BojiColor.textTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(BojiColor.inputSurface)
                        if ratio > 0 {
                            Capsule()
                                .fill(over ? Color.orange : tint)
                                .frame(width: max(6, geo.size.width * ratio))
                        }
                    }
                }
                .frame(height: 6)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 112, maxHeight: 112, alignment: .topLeading)
            .clubGlassEffect(in: RoundedRectangle(cornerRadius: ListMetrics.cardCornerRadius, style: .continuous))
        }
        .buttonStyle(.bojiTap)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title) \(actual) 克，目标 \(goal) 克")
    }

    /// BUILD189 #5：饮食手账书签细卡（约 78pt，见 BojiDietJournal189.swift）。整张卡点开就是手账；拍照入口用右上角的「+」。
    @ViewBuilder private var dietJournalBookGlassCard: some View {
        if BojiRedesign194.enabled {
            // BUILD195 #6：一本液态玻璃封面的手账本，透过封面看到今天的贴纸；18:00 后没记晚餐时夹一张便签。
            BojiJournalNotebook195(
                date: selectedDate,
                files: Array(dayLog.meals.compactMap { meal -> URL? in meal.photoFilename == nil ? nil : store.photoFile(for: meal) }.prefix(4)),
                mealsCount: dayLog.meals.count,
                calories: Int(dayLog.calories.rounded()),
                note: dinnerLogged ? nil : dietReportNudge.map { _ in "晚餐还没记，\(automation.settings.timeText215) 写日报" },
                onCamera: { onRecordMeal("照片") }
            ) {
                showDietJournalBook = true
            }
        } else {
            legacyJournalCard
        }
    }

    private var legacyJournalCard: some View {
        // BUILD191 #4：玻璃手账卡；空状态的相机按钮直接拍照记一餐（不用再去右上角找）。
        BojiDietJournalBookmarkCard(date: selectedDate, dayLog: dayLog, target: target, onCamera: {
            onRecordMeal("照片")
        }) {
            BojiHaptics.tick()
            showDietJournalBook = true
        }
    }

    private func glassMacroSlimBar(title: String, actual: Double, goal: Double, tint: Color) -> some View {
        let ratio = min(1.0, max(0.0, actual / max(1.0, goal)))
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(BojiColor.textSecondary)
                Spacer()
                Text("\(Int(actual.rounded())) / \(Int(goal.rounded())) g")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(BojiColor.textPrimary)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule()
                        .fill(tint)
                        .frame(width: ratio > 0 ? max(6, geo.size.width * ratio) : 0)
                }
            }
            .frame(height: 6)
        }
    }

    private func dietMacroProgressCard(
        title: String,
        icon: String,
        actual: Int,
        goal: Int,
        unit: String,
        tint: Color,
        style: DietBentoVisualStyle,
        energy: NutritionEnergyStatus? = nil,
        action: @escaping () -> Void
    ) -> some View {
        let diff = goal - actual
        let ratio = min(1.0, max(0.0, Double(actual) / Double(max(1, goal))))
        let isZero = actual <= 0

        return Button {
            BojiHaptics.selection()
            action()
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                BojiRecordCardHeader(title: title, symbol: icon, tint: tint)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text("\(actual)")
                            .font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(isZero ? BojiColor.zeroValueInk : BojiColor.textPrimary)
                        Text("/ \(goal.formatted(.number.grouping(.automatic))) \(unit == "kcal" ? "" : unit)")
                            .font(.subheadline.weight(.medium).monospacedDigit())
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                    // BUILD170：热量按目标方向说话（缺口/盈余/维持），不再对增肌的人说「已超」。
                    Text(energy?.line ?? (diff >= 0 ? (unit == "kcal" ? "还可以吃 \(diff.formatted(.number.grouping(.automatic)))" : "还差 \(diff) 克") : "已超 \(abs(diff)) \(unit == "kcal" ? "千卡" : "克")"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(energy?.tone == .warn ? Color.orange : (energy?.tone == .good ? BojiColor.emerald : BojiColor.textSecondary))
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                }

                Spacer(minLength: 2)

                if style == .continuousBar {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(BojiColor.inputSurface)
                            if ratio > 0 {
                                Capsule()
                                    .fill(
                                        LinearGradient(
                                            colors: [tint.opacity(0.85), tint],
                                            startPoint: .leading,
                                            endPoint: .trailing
                                        )
                                    )
                                    .frame(width: max(8, geo.size.width * ratio))
                            }
                        }
                    }
                    .frame(height: 7)
                } else {
                    HStack(alignment: .bottom, spacing: 5) {
                        ForEach(0..<6, id: \.self) { idx in
                            let sampleHeights: [CGFloat] = [4, 4, 4, ratio > 0 ? max(10, 26 * ratio) : 18, ratio > 0 ? max(8, 18 * ratio) : 12, 4]
                            let isHighlight = idx == 3 || idx == 4
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(isHighlight ? tint.opacity(isZero ? 0.35 : 0.85) : BojiColor.inputSurface)
                                .frame(maxWidth: .infinity)
                                .frame(height: sampleHeights[idx])
                        }
                    }
                    .frame(height: 26, alignment: .bottom)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 146, alignment: .topLeading)
            .clubGlassEffect(in: RoundedRectangle(cornerRadius: ListMetrics.cardCornerRadius, style: .continuous))
        }
        .buttonStyle(.bojiTap)
    }

    // MARK: - 今天的时间轴卡片（修复问题 20：所有餐食缩略图统一使用 AI 抠图后的透明贴纸展示）

    private var dietTimelineSection: some View {
        let meals = dayLog.meals
        let frequent = cachedFrequentMealsList

        return BojiCard {
            VStack(alignment: .leading, spacing: 14) {
                let dietSchedule218 = DietSchedule218(store.state.days)
                let dietSlot218 = dietSchedule218.slot(selectedDate)
                let waterTotal218 = dayLog.diet218?.total ?? 0
                BojiRecordCardHeader(
                    title: isToday ? "今天的时间轴" : "\(ClubDates.label(selectedDate, format: "M月d日"))的时间轴",
                    symbol: "clock.fill",
                    tint: BojiPalette195.slate
                ) {
                    HStack(spacing: 6) {
                        if waterTotal218 > 0 {
                            Button {
                                BojiHaptics.tick()
                                showWaterSheet218 = true
                            } label: {
                                HStack(spacing: 3) {
                                    Image(systemName: "drop.fill")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(BojiColor.water)
                                    Text("\(waterTotal218)ml")
                                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                        .foregroundStyle(BojiColor.textSecondary)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(BojiColor.water.opacity(0.10), in: Capsule())
                            }
                            .buttonStyle(.bojiTap)
                            .accessibilityLabel("当日已饮水 \(waterTotal218) 毫升，点此查看明细")
                        }
                        if meals.count > Self.timelineCollapsedLimit {
                            Button {
                                BojiHaptics.tick()
                                withAnimation(.bojiFluid) { dietTimelineExpanded.toggle() }
                            } label: {
                                HStack(spacing: 4) {
                                    Text("\(meals.count) 条")
                                        .monospacedDigit()
                                    Image(systemName: dietTimelineExpanded ? "chevron.up" : "chevron.down")
                                        .font(.system(size: 9, weight: .bold))
                                }
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(BojiColor.textSecondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(BojiColor.subtleSurface, in: Capsule())
                            }
                            .buttonStyle(.bojiTap)
                            .accessibilityLabel(dietTimelineExpanded ? "收起时间轴" : "展开全部 \(meals.count) 条")
                        } else {
                            Text("\(meals.count) 条")
                                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                .foregroundStyle(BojiColor.textSecondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(BojiColor.subtleSurface, in: Capsule())
                        }
                    }
                }


                HStack(alignment: .top, spacing: 8) {
                    Text(isToday ? Date().formatted(date: .omitted, time: .shortened) : ClubDates.label(selectedDate, format: "M/d"))
                        .font(.system(size: 11, weight: .bold).monospacedDigit())
                        .foregroundStyle(Color(red: 0.88, green: 0.34, blue: 0.32))
                        .frame(width: 42, alignment: .trailing)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .padding(.top, 3)

                    VStack(spacing: 0) {
                        ZStack {
                            Circle()
                                .fill(Color(red: 0.88, green: 0.34, blue: 0.32).opacity(0.18))
                                .frame(width: 20, height: 20)
                            Circle()
                                .fill(Color(red: 0.88, green: 0.34, blue: 0.32))
                                .frame(width: 8, height: 8)
                        }
                        Rectangle()
                            .fill(Color(red: 0.90, green: 0.68, blue: 0.54).opacity(0.55))
                            .frame(width: 1.5)
                            .frame(minHeight: meals.isEmpty ? 22 : 40)
                    }
                    .frame(width: 20)

                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Text(isToday ? "现在" : "补记这一天")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(Color(red: 0.88, green: 0.34, blue: 0.32))
                            if let dietSlot218 {
                                let windowBadge: (String, Color) = {
                                    if isToday {
                                        let prog = DietClock218.windowProgress(dietSchedule218.intervals(from: selectedDate, through: 2), now: Date())
                                        let prefix = dietSlot218.ratioTag ?? "窗口"
                                        return ("\(prefix)  \(prog.stateLabel)", prog.isInside ? BojiColor.macroProtein : BojiColor.aiViolet)
                                    }
                                    return ("\(dietSlot218.ratioTag ?? "窗口") \(dietSlot218.label)", BojiColor.textSecondary)
                                }()
                                Text(windowBadge.0)
                                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(windowBadge.1)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 2)
                                    .background(windowBadge.1.opacity(0.12), in: Capsule())
                                    .lineLimit(1)
                            }
                            Rectangle()
                                .fill(Color(red: 0.88, green: 0.34, blue: 0.32).opacity(0.18))
                                .frame(height: 1)
                        }
                        .padding(.top, 4)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                Button {
                                    BojiHaptics.tick()
                                    onRecordMeal("照片")
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "plus")
                                            .font(.caption2.weight(.bold))
                                        Text("记一餐")
                                            .font(.caption.weight(.bold))
                                    }
                                    .foregroundStyle(BojiColor.textPrimary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(BojiColor.subtleSurface, in: Capsule())
                                }
                                .buttonStyle(.bojiTap)

                                ForEach(frequent.prefix(4), id: \.id) { item in
                                    Button {
                                        EnvelopePresenter.shared.requireAccess(.logMeal, hasAccess: membership.hasMemberAccess) {
                                            quickLogFrequentMeal(item)
                                        }
                                    } label: {
                                        Text("+ \(item.name)")
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(BojiColor.textSecondary)
                                            .lineLimit(1)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 7)
                                            .background(BojiColor.subtleSurface, in: Capsule())
                                    }
                                    .buttonStyle(.bojiTap)
                                }
                            }
                        }
                    }
                }

                if meals.isEmpty {
                    HStack(spacing: 8) {
                        Text("—:—")
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(BojiColor.textTertiary)
                            .frame(width: 42, alignment: .trailing)

                        Circle()
                            .fill(BojiColor.subtleSurface)
                            .frame(width: 20, height: 20)
                            .overlay {
                                Image(systemName: "fork.knife")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(BojiColor.textTertiary)
                            }

                        Text("暂无记录")
                            .font(.caption)
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                    .padding(.vertical, 6)
                } else {
                    let placements = BojiMealClock197.place(meals, on: selectedDate)
                    let grouped = Dictionary(meals.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                    let ordered = placements.reversed().compactMap { grouped[$0.id] }
                    let collapsed = !dietTimelineExpanded && ordered.count > Self.timelineCollapsedLimit
                    // v18.12：ordered 是「最近的在上」，收起时保留最上面（最新）的 3 条，把最早的折进下面的「还有 N 条更早的」。
                    // 原来取的是 suffix，等于把最新那条折起来了，提示又写「更早的」，正好反了。
                    let shown = collapsed ? Array(ordered.prefix(Self.timelineCollapsedLimit)) : ordered
                    ForEach(Array(shown.enumerated()), id: \.element.id) { idx, meal in
                        HStack(alignment: .top, spacing: 8) {
                            let position = placements[placements.count - 1 - idx]
                            Text((position.estimated ? "约" : "") + DietClock218.label(position.minutes))
                                .font(.system(size: 11, weight: .medium).monospacedDigit())
                                .foregroundStyle(BojiColor.textSecondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.82)
                                .frame(width: 42, alignment: .trailing)
                                .padding(.top, 14)

                            VStack(spacing: 0) {
                                Circle()
                                    .fill(Color.orange.opacity(0.14))
                                    .frame(width: 20, height: 20)
                                    .overlay {
                                        Image(systemName: "fork.knife")
                                            .font(.system(size: 11, weight: .bold))
                                            .foregroundStyle(Color.orange)
                                    }
                                    .padding(.top, 11)
                                if idx < shown.count - 1 {
                                    Rectangle()
                                        .fill(BojiColor.listDivider)
                                        .frame(width: 1)
                                        .frame(maxHeight: .infinity)
                                        .padding(.top, 4)
                                        .padding(.bottom, -21)
                                }
                            }
                            .frame(width: 20)

                            Button {
                                BojiHaptics.tick()
                                editingMeal = MealNutritionEditRequest(date: selectedDate, meal: meal)
                            } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack(alignment: .center, spacing: 10) {
                                        mealThumbnailView(for: meal)

                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(meal.name.isEmpty ? meal.category : meal.name)
                                                .font(.system(size: 15, weight: .semibold))
                                                .foregroundStyle(BojiColor.textPrimary)
                                                .lineLimit(2)
                                                .multilineTextAlignment(.leading)
                                                .fixedSize(horizontal: false, vertical: true)

                                            Text(meal.category)
                                                .font(.system(size: 11, weight: .medium))
                                                .foregroundStyle(BojiColor.textTertiary)
                                                .lineLimit(1)
                                        }

                                        Spacer(minLength: 4)

                                        VStack(alignment: .trailing, spacing: 1) {
                                            Text("\(Int(meal.calories.rounded()))")
                                                .font(BojiType.inline)
                                                .foregroundStyle(BojiColor.textPrimary)
                                                .fixedSize(horizontal: true, vertical: false)
                                            Text("kcal")
                                                .font(.system(size: 11))
                                                .foregroundStyle(BojiColor.textTertiary)
                                        }
                                    }

                                    Rectangle()
                                        .fill(BojiColor.listDivider)
                                        .frame(height: ListMetrics.hairline)

                                    // 通栏清晰三大营养素条：明确中文名 + 克数，长菜名与三位数克重均不截断
                                    HStack(spacing: 8) {
                                        mealMacroDot(BojiColor.macroProtein, "蛋白", meal.protein)
                                        Spacer(minLength: 2)
                                        mealMacroDot(BojiColor.macroCarbs, "碳水", meal.carbs)
                                        Spacer(minLength: 2)
                                        mealMacroDot(BojiColor.macroFat, "脂肪", meal.fat)
                                    }
                                    .accessibilityElement(children: .ignore)
                                    .accessibilityLabel("蛋白质 \(Int(meal.protein.rounded())) 克，碳水 \(Int(meal.carbs.rounded())) 克，脂肪 \(Int(meal.fat.rounded())) 克")
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(BojiColor.subtleSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            }
                            .buttonStyle(.bojiTap)
                            .contextMenu {
                                Button {
                                    editingMeal = MealNutritionEditRequest(date: selectedDate, meal: meal)
                                } label: {
                                    Label("编辑此餐", systemImage: "pencil")
                                }
                                Button(role: .destructive) {
                                    BojiHaptics.warning()
                                    // BUILD197：原来点了就直接删、没有任何后悔药。现在删完给 6 秒「撤销」，撤销时把这一餐原样放回去。
                                    let removed = meal
                                    let removedDate = selectedDate
                                    let removedPhoto: Data? = store.photoFile(for: removed).flatMap { try? Data(contentsOf: $0) }
                                    store.removeMeal(removed.id, on: removedDate)
                                    BojiToastCenter.shared.show("已删除 \(removed.name)", kind: .record, duration: 6, actionTitle: "撤销") {
                                        var restored = removed
                                        restored.photoFilename = nil
                                        restored.photoRemoteID = nil
                                        _ = store.restoreMeal197(restored, photo: removedPhoto, on: removedDate)
                                    }
                                } label: {
                                    Label("删除此餐", systemImage: "trash")
                                }
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    if collapsed {
                        timelineToggleRow(title: "还有 \(ordered.count - shown.count) 条更早的记录，展开查看", expanded: false)
                    } else if dietTimelineExpanded && ordered.count > Self.timelineCollapsedLimit {
                        timelineToggleRow(title: "收起时间轴", expanded: true)
                    }
                }
            }
        }
    }

    private static let timelineCollapsedLimit = 3

    private func timelineToggleRow(title: String, expanded: Bool) -> some View {
        Button {
            BojiHaptics.tick()
            withAnimation(.bojiFluid) { dietTimelineExpanded.toggle() }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: expanded ? "chevron.up" : "chevron.down")
                    .font(.system(size: 11, weight: .bold))
                Text(title)
                    .font(.caption.weight(.semibold))
                Spacer(minLength: 0)
            }
            .foregroundStyle(BojiColor.textSecondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity)
            .background(BojiColor.subtleSurface.opacity(0.7), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.bojiTap)
        .padding(.leading, 56)
    }

    private func timelineMiniRingPill(
        title: String,
        value: String,
        goal: String,
        progress: Double,
        tint: Color
    ) -> some View {
        let clamped = min(1.0, max(0.0, progress))
        return HStack(spacing: 8) {
            ZStack {
                Circle()
                    .stroke(Color.primary.opacity(0.08), lineWidth: 4)
                Circle()
                    .trim(from: 0, to: max(0.02, clamped))
                    .stroke(tint, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 26, height: 26)

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(tint)
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text(value)
                        .font(.system(size: 13, weight: .black, design: .rounded).monospacedDigit())
                        .foregroundStyle(BojiColor.textPrimary)
                    Text(goal)
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(BojiColor.textSecondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(BojiColor.subtleSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    /// 修复问题 20：时间轴中的餐饮缩略图统一使用 AI 抠图后的透明贴纸渲染，带精致白瓷餐盘光晕
    @ViewBuilder
    private func mealThumbnailView(for meal: Meal) -> some View {
        if let file = store.photoFile(for: meal) {
            // BUILD170：时间轴也用抠好的贴纸（原来是原图缩略图）。
            BojiMealCutoutThumbView(fileURL: file, size: 46)
        } else {
            Circle()
                .fill(BojiColor.cardSurface)
                .frame(width: 44, height: 44)
                .overlay {
                    Image(systemName: "takeoutbag.and.cup.and.straw.fill")
                        .font(.system(size: 17))
                        .foregroundStyle(BojiColor.textSecondary)
                }
                .shadow(color: Color.black.opacity(0.04), radius: 4, x: 0, y: 2)
        }
    }

    private func computeFrequentMeals() -> [Meal] {
        var counts: [String: (count: Int, meal: Meal)] = [:]
        for day in store.state.days.values {
            for meal in day.meals {
                let k = meal.name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !k.isEmpty else { continue }
                let cur = counts[k]
                counts[k] = ((cur?.count ?? 0) + 1, cur?.meal ?? meal)
            }
        }
        return counts.values
            .sorted { $0.count == $1.count ? $0.meal.calories > $1.meal.calories : $0.count > $1.count }
            .prefix(5)
            .map(\.meal)
    }

    private func quickLogFrequentMeal(_ source: Meal) {
        var copy = source
        copy.id = UUID()
        copy.photoFilename = nil
        copy.photoRemoteID = nil
        copy.sourceAIJobID = nil
        copy.loggedAt = Date()
        copy.eatenAt218 = nil
        copy.eatenMinute218 = nil
        if store.addMeal(copy, photo: nil, on: selectedDate) {
            BojiHaptics.success()
            // v18.3：页面里的白色提示块改成全局液态玻璃提示。
            BojiToastCenter.shared.show("已记入「\(copy.name)」", detail: "\(Int(copy.calories.rounded())) kcal", kind: .record)
        }
    }

    // MARK: - 3. 身体与 Apple 健康全面亮点看板

    @ViewBuilder
    private var bodyDashboard: some View {
        let range = activeRange
        let bodySummary = cachedBodySummary ?? BojiBodyPeriodSummary.compute(state: store.state, healthDays: health.days, range: range)
        let currentDayIntake = timeScope == .day ? Int(dayLog.calories.rounded()) : (cachedDietSummary?.avgCalories ?? 0)
        let visible = layoutStore.visibleOrder(for: .body)
        if visible.isEmpty {
            hiddenAllCardsPlaceholder(section: .body)
        } else {
            // BUILD180：新卡片没有数据时整张不渲染，这里先过滤掉，不留空位（b180BodyStore 更新会触发重算）。
            // BUILD219：当日活动圆环全为「—」无实际数据时，不霸占首屏第一张，自动退后让「体重 / 能量账本 / 心肺适能」先展示。
            let shownBase = visible.filter {
                B180BodyCards.hasContent($0, date: selectedDate, healthEnabled: health.enabled, health: health)
            }
            let ringsHasTodayData: Bool = {
                guard let week = B180BodyInsightsStore.shared.insights(for: selectedDate)?.ringsWeek else { return false }
                if let today = week.first(where: { ClubDates.calendar.isDate($0.date, inSameDayAs: selectedDate) }) {
                    return today.move > 0 || today.exercise > 0 || today.stand > 0
                }
                return false
            }()
            let ringsOriginalIndex = shownBase.firstIndex(of: "body_rings")
            let ringsDemoted = !ringsHasTodayData && (ringsOriginalIndex ?? 99) < 2 && shownBase.count > 2
            let shown: [String] = {
                guard ringsDemoted, let idx = ringsOriginalIndex else {
                    return shownBase
                }
                var reordered = shownBase
                reordered.remove(at: idx)
                reordered.append("body_rings")
                return reordered
            }()
            // BUILD183 #6：每张小卡都是独立的一项，整宽 / 半宽混排（两列流式），每张都能单独长按拖动。
            B183ReorderableBento(
                ids: shown,
                spacing: 10,
                // v18：方卡全部改成健康摘要行（整宽一行一个），不再两列混排。
                span: { _ in 2 },
                onCommit: { committed in
                    var restored = committed
                    if ringsDemoted, let origIdx = ringsOriginalIndex, restored.last == "body_rings" {
                        restored.removeLast()
                        restored.insert("body_rings", at: min(origIdx, restored.count))
                    }
                    layoutStore.setVisibleOrder(restored, in: .body)
                }
            ) { cardID in
                if B180BodyBento.tileIDs.contains(cardID) {
                    if let metric = B183BodyMetric.tile(cardID: cardID) {
                        B183MetricTile(metric: metric, date: selectedDate) {
                            metricDetail = B183MetricDetailRoute(metric: metric)
                        }
                    } else {
                        // BUILD183 #7：睡眠、心肺适能也进通用详情页（睡眠原来的分期时间线在详情页底部的入口里）。
                        B180BodyTile(
                            id: cardID,
                            date: selectedDate,
                            onOpenSleep: { BojiHaptics.tick(); metricDetail = B183MetricDetailRoute(metric: .sleep) },
                            onOpenCardio: { BojiHaptics.tick(); metricDetail = B183MetricDetailRoute(metric: .cardio) }
                        )
                    }
                } else {
                    customizableCard(id: cardID, section: .body) {
                        bodyCard(for: cardID, bodySummary: bodySummary, currentDayIntake: currentDayIntake)
                    }
                }
            }
            .task(id: "\(ClubDates.key(selectedDate))-\(health.enabled)") {
                if health.enabled {
                    await B180BodyInsightsStore.shared.load(health: health, date: selectedDate)
                }
            }
        }
    }

    @ViewBuilder
    private func bodyCard(for cardID: String, bodySummary: BojiBodyPeriodSummary, currentDayIntake: Int) -> some View {
        switch cardID {
        case "body_bento":
            bodyTopBentoCard(bodySummary: bodySummary)
        case "body_curve":
            bodyWeightCurveCard(bodySummary: bodySummary)
        case "body_highlights":
            bodyHighlightsSection(bodySummary: bodySummary)
        case "body_vitals":
            vitalsAndEnergyCard(bodySummary: bodySummary, currentDayIntake: currentDayIntake)
        // BUILD180 新卡片（实现见 Boji180Body.swift）
        case "body_recovery":
            B180RecoveryCard(date: selectedDate)
        case "body_sleep":
            B180SleepCard(date: selectedDate) { BojiHaptics.tick(); activeHealthMetricDetail = .sleep }
        case "body_rings":
            B180ActivityRingsCard(date: selectedDate)
        case "body_cardio":
            B180CardioFitnessCard(date: selectedDate) { BojiHaptics.tick(); activeHealthMetricDetail = .vo2Max }
        case "body_more":
            B180MoreMetricsCard(date: selectedDate)
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private func bodyTopBentoCard(bodySummary: BojiBodyPeriodSummary) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            Button {
                BojiHaptics.selection()
                EnvelopePresenter.shared.requireAccess(.logBody, hasAccess: membership.hasMemberAccess) {
                    showQuickWeight = true
                }
            } label: {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: "scalemass.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(BojiColor.actionBlue)
                        Text("体重")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(BojiColor.textSecondary)
                        Spacer()
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline, spacing: 3) {
                            Text(bodySummary.latestWeightKG.map { String(format: "%.1f", $0) } ?? "—")
                                .font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(bodySummary.latestWeightKG == nil ? BojiColor.zeroValueInk : BojiColor.textPrimary)
                            Text("公斤")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                        Text(bodySummary.weightDeltaKG.map { "变化 \($0 > 0 ? "+" : "")\(String(format: "%.1f", $0)) kg" } ?? "最新一次")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                    Spacer(minLength: 2)
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(BojiColor.actionBlue.opacity(0.45))
                            .frame(height: 8)
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(BojiColor.actionBlue.opacity(0.55))
                            .frame(height: 8)
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(BojiColor.actionBlue)
                            .frame(height: 8)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, minHeight: 146, alignment: .topLeading)
                .clubGlassEffect(in: RoundedRectangle(cornerRadius: ListMetrics.cardCornerRadius, style: .continuous))
            }
            .buttonStyle(.bojiTap)

            // BUILD196 #1：体脂率 / 腰围各自独立可点，不再共用一个 Bool 跳到同一个详情页。
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "figure.arms.open")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(BojiColor.emerald)
                    Text("体脂率 & 腰围")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(BojiColor.textSecondary)
                    Spacer()
                }
                let fatVal = bodySummary.latestBodyFat
                let waistVal = bodySummary.latestWaistCM
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Button {
                        BojiHaptics.selection()
                        EnvelopePresenter.shared.requireAccess(.logBody, hasAccess: membership.hasMemberAccess) {
                            quickEntryMetric = .bodyFat
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(alignment: .firstTextBaseline, spacing: 2) {
                                Text(fatVal.map { String(format: "%.1f", $0) } ?? "—")
                                    .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(fatVal == nil ? BojiColor.zeroValueInk : BojiColor.textPrimary)
                                Text("%")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(BojiColor.textSecondary)
                            }
                            Text(fatVal == nil ? "点击记录体脂" : "体脂率")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(BojiColor.textSecondary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.bojiTap)
                    .accessibilityLabel("体脂率")
                    .accessibilityHint(fatVal == nil ? "点击记录体脂率" : "点击修改体脂率")

                    Divider().frame(height: 30)

                    Button {
                        BojiHaptics.selection()
                        EnvelopePresenter.shared.requireAccess(.logBody, hasAccess: membership.hasMemberAccess) {
                            quickEntryMetric = .waist
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(alignment: .firstTextBaseline, spacing: 2) {
                                Text(waistVal.map { String(format: "%.1f", $0) } ?? "—")
                                    .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(waistVal == nil ? BojiColor.zeroValueInk : BojiColor.textPrimary)
                                Text("cm")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(BojiColor.textSecondary)
                            }
                            Text(waistVal == nil ? "点击记录腰围" : "腰围")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(BojiColor.textSecondary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.bojiTap)
                    .accessibilityLabel("腰围")
                    .accessibilityHint(waistVal == nil ? "点击记录腰围" : "点击修改腰围")
                }
                Spacer(minLength: 2)
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(BojiColor.emerald.opacity(0.35))
                        .frame(height: 8)
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(BojiColor.emerald.opacity(0.65))
                        .frame(height: 8)
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(BojiColor.emerald)
                        .frame(height: 8)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 146, alignment: .topLeading)
            .clubGlassEffect(in: RoundedRectangle(cornerRadius: ListMetrics.cardCornerRadius, style: .continuous))
        }

    }

    /// BUILD179 #17：体重趋势「看不到趋势」的原因：单日视图只取这 14 天里 App 记录 / 健康同步的体重，
    /// 大多数人不是天天称，14 天里不足 2 次就什么线都不画。现在：区间内不足 2 次时，往前补最近 30 天的每日体重，
    /// 仍不足再取最近 30 次实测，保证只要记过两次就有趋势线。
    private func weightTrendPoints(bodySummary: BojiBodyPeriodSummary) -> [BojiChartDatum] {
        if timeScope != .day, bodySummary.weightPoints.count >= 2 { return bodySummary.weightPoints }
        var byDay: [String: BojiChartDatum] = [:]
        for point in bodySummary.weightPoints { byDay[ClubDates.key(point.date)] = point }
        let cal = ClubDates.calendar
        let anchor = cal.startOfDay(for: activeRange.end)
        // BUILD196 #1：和周期汇总同一个读法（实测优先，健康体重要可信）。
        let dates = (0..<30).compactMap { cal.date(byAdding: .day, value: -$0, to: anchor) }
        for point in BodyWeightResolver.series(state: store.state, healthDays: health.days, dates: dates) {
            byDay[ClubDates.key(point.date)] = point
        }
        if byDay.count < 2 {
            for point in store.bodyWeightPoints(through: activeRange.end, limit: 30) {
                let key = point.dayKey ?? ClubDates.key(point.date)
                byDay[key] = BojiChartDatum(date: point.date, label: ClubDates.label(point.date, format: "M/d"), value: point.kilograms)
            }
        }
        return Array(byDay.values.sorted { $0.date < $1.date }.suffix(30))
    }

    /// BUILD179 #17：「体重趋势」+「体重 / 体脂率 & 腰围」合成一张：大号当前体重 + 变化 + 趋势线 + 体成分刻度。
    @ViewBuilder
    private func bodyWeightCurveCard(bodySummary: BojiBodyPeriodSummary) -> some View {
        let points = weightTrendPoints(bodySummary: bodySummary)
        let latest = points.last?.value ?? bodySummary.latestWeightKG
        let target = store.state.profile.targetWeightKg
        let _ = weightSuspectTick
        let reading = BodyWeightResolver.current(state: store.state, healthDays: health.days, through: activeRange.end)
        let suspect = BodyWeightResolver.suspect(state: store.state, healthDays: health.days, through: activeRange.end)
        let delta: Double? = points.count >= 2 ? (points.last!.value - points.first!.value) : nil
        let span: Int? = {
            guard let first = points.first?.date, let last = points.last?.date, points.count >= 2 else { return nil }
            return max(1, ClubDates.calendar.dateComponents([.day], from: first, to: last).day ?? 1)
        }()
        BojiCard {
            VStack(alignment: .leading, spacing: 11) {
                BojiRecordCardHeader(
                    title: "体重与体成分",
                    symbol: "scalemass.fill",
                    tint: BojiColor.actionBlue
                ) {
                    Button {
                        BojiHaptics.tick()
                        EnvelopePresenter.shared.requireAccess(.logBody, hasAccess: membership.hasMemberAccess) {
                            showQuickWeight = true
                        }
                    } label: {
                        Label("记体重", systemImage: "plus")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                            .padding(.horizontal, 12)
                            .frame(height: 30)
                            .bojiControlGlass(in: Capsule(), interactive: true)
                    }
                    .buttonStyle(.bojiTap)
                }

                Button {
                    BojiHaptics.selection()
                    showWeightHistory196 = true
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            HStack(alignment: .firstTextBaseline, spacing: 3) {
                                Text(latest.map { String(format: "%.1f", $0) } ?? "—")
                                    .font(.system(size: 36, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(latest == nil ? BojiColor.zeroValueInk : BojiColor.textPrimary)
                                    .contentTransition(.numericText())
                                Text("kg")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(BojiColor.textSecondary)
                            }
                            if let delta {
                                let down = delta < -0.05, up = delta > 0.05
                                Label((delta > 0 ? "+" : "") + String(format: "%.1f kg", delta), systemImage: down ? "arrow.down.right" : up ? "arrow.up.right" : "arrow.right")
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(BojiColor.textPrimary)
                                    .padding(.horizontal, 8).padding(.vertical, 3)
                                    .background(BojiColor.subtleSurface, in: Capsule())
                            }
                            Spacer(minLength: 0)
                            if let span, delta != nil {
                                Text("近 \(span) 天")
                                    .font(.caption)
                                    .foregroundStyle(BojiColor.textTertiary)
                            }
                        }

                        HStack(spacing: 3) {
                            Text(reading?.caption ?? (latest == nil ? "还没有体重记录，点此查看体重档案" : "查看体重趋势与明细"))
                                .lineLimit(1)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9.5, weight: .semibold))
                        }
                        .font(.caption)
                        .foregroundStyle(BojiColor.timerAccent)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("查看体重趋势与全部记录")
                if let suspect {
                    weightSuspectRow(suspect)
                }

                if points.count >= 2 {
                    BojiScrubbableLineChart(
                        points: points,
                        unit: "kg",
                        targetValue: target,
                        accent: chartAccent,
                        height: 112
                    )
                    if let target, target > 0, let latest {
                        let gap = latest - target
                        HStack(spacing: 5) {
                            Image(systemName: "flag.checkered").font(.caption2.weight(.bold))
                            Text(abs(gap) < 0.25 ? "已达目标体重 \(String(format: "%.1f", target)) kg" : "距目标 \(String(format: "%.1f", target)) kg 差 \(String(format: "%.1f", abs(gap))) kg")
                                .font(.caption.weight(.medium))
                        }
                        .foregroundStyle(BojiColor.textSecondary)
                    }
} else if latest != nil {
                    // v18：虚线占位框去掉，只留一行小字。
                    Text("再记一次体重，就能看到趋势线")
                        .font(BojiType.caption)
                        .foregroundStyle(BojiColor.textTertiary)
                }

                Divider().overlay(BojiColor.divider)

                // 体脂率、腰围各自独立入口；BMI 是推算值，不可点。
                HStack(alignment: .top, spacing: 14) {
                    compositionButton(.bodyFat, value: bodySummary.latestBodyFat,
                                       marker: BojiRangeMarker(value: bodySummary.latestBodyFat, range: 5...40))
                    compositionButton(.waist, value: bodySummary.latestWaistCM,
                                       marker: BojiRangeMarker(value: bodySummary.latestWaistCM, range: 55...110))
                    compositionStat("BMI", bodySummary.latestBMI.map { String(format: "%.1f", $0) }, "",
                                    marker: BojiRangeMarker(value: bodySummary.latestBMI, range: 15...35),
                                    hint: "自动推算",
                                    showsMarker: false)
                        .accessibilityLabel("BMI")
                        .accessibilityHint("由体重与身高推算，不可记录")
                }
            }
        }
    }

    /// BUILD196 #1：和近期实测差距过大的健康体重——不显示、不进计算，让用户确认一次。
    private func weightSuspectRow(_ suspect: BodyWeightResolver.Suspect) -> some View {
        let day = ClubDates.date(fromKey: suspect.dayKey) ?? Date()
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("检测到一条 \(String(format: "%.1f", suspect.kilograms)) kg")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                    Text("\(ClubDates.label(day, format: "M月d日")) 来自\(suspect.sourceName)，和你近期的 \(String(format: "%.1f", suspect.reference)) kg 差距较大，暂时没有计入。")
                        .font(.caption)
                        .foregroundStyle(BojiColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 8) {
                Button {
                    BojiHaptics.tick()
                    BodyWeightResolver.ignore(suspect)
                    withAnimation(BojiMotion.smoothSpring()) { weightSuspectTick += 1 }
                } label: {
                    Text("不是我")
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .background(BojiColor.subtleSurface, in: Capsule())
                        .foregroundStyle(BojiColor.textPrimary)
                }
                .buttonStyle(.bojiTap)
                Button {
                    BojiHaptics.success()
                    if store.saveBodyMeasurements(kilograms: suspect.kilograms, bodyFatPercentage: nil, waistCircumferenceCM: nil, on: day, measuredAt: day) {
                        withAnimation(BojiMotion.smoothSpring()) { weightSuspectTick += 1 }
                    }
                } label: {
                    Text("是我的体重")
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .foregroundStyle(BojiColor.invertedInk)
                        .bojiProminentGlass(in: Capsule(), interactive: true)
                }
                .buttonStyle(.bojiTap)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BojiColor.subtleSurface.opacity(0.6), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func compositionStat(_ title: String, _ value: String?, _ unit: String, marker: BojiRangeMarker, hint: String? = nil, showsMarker: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(BojiColor.textSecondary)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value ?? "—")
                    .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(value == nil ? BojiColor.zeroValueInk : BojiColor.textPrimary)
                if value != nil && !unit.isEmpty {
                    Text(unit).font(.caption2.weight(.semibold)).foregroundStyle(BojiColor.textTertiary)
                }
            }
            // v18：没数据时不画四色刻度条（一排彩条配一个「—」只是噪音）。
            if value != nil && showsMarker { marker }
            // BUILD196 #1：hint 由调用方传入——有数据显示「上次 M/d」，无数据显示「点击记录」（蓝字，可点）；
            // BMI 这类不可点的指标传自定义说明文案（灰字，仅说明来源，不是引导点击）。
            if let hint {
                if hint == "点击记录" {
                    Label("记录", systemImage: "plus")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(BojiColor.textSecondary)
                } else {
                    Text(hint)
                        .font(.caption2)
                        .foregroundStyle(BojiColor.textTertiary)
                }
            } else if value == nil {
                Label("记录", systemImage: "plus")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(BojiColor.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// BUILD196 #1：体脂率 / 腰围各自的可点格子，点哪个进哪个的半屏录入。
    private func compositionButton(_ metric: BodyMetric, value: Double?, marker: BojiRangeMarker) -> some View {
        Button {
            BojiHaptics.selection()
            EnvelopePresenter.shared.requireAccess(.logBody, hasAccess: membership.hasMemberAccess) {
                quickEntryMetric = metric
            }
        } label: {
            compositionStat(metric.title, value.map { String(format: "%.1f", $0) }, metric.unit, marker: marker,
                             hint: value == nil ? "点击记录" : "上次 \(lastMetricDateLabel(metric))")
        }
        .buttonStyle(.bojiTap)
        .accessibilityLabel(metric.title)
        .accessibilityHint(value == nil ? "点击记录\(metric.title)" : "点击修改\(metric.title)")
    }

    /// 某指标最近一次记录的日期，格式「M/d」，找不到时退回「点击记录」。
    private func lastMetricDateLabel(_ metric: BodyMetric) -> String {
        guard let last = store.lastBodyMetric(metric, through: selectedDate) else { return "" }
        return ClubDates.label(last.date, format: "M/d")
    }

    @ViewBuilder
    private func bodyHighlightsSection(bodySummary: BojiBodyPeriodSummary) -> some View {
        VStack(alignment: .leading, spacing: 12) {
        if !health.enabled {
            BojiCard {
                HStack(spacing: 12) {
                    Image(systemName: "heart.text.square.fill")
                        .font(.title2)
                        .foregroundStyle(.red)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("连接 Apple 健康")
                            .font(.subheadline.weight(.bold))
                        Text("同步步数、睡眠与心率指标")
                            .font(.caption2)
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                    Spacer()
                    Button("连接") {
                        BojiHaptics.tick()
                        Task { await health.connect(on: selectedDate) }
                    }
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .foregroundStyle(BojiColor.invertedInk)
                    .bojiProminentGlass(in: Capsule(), interactive: true)
                }
            }
        } else if let message = health.message, !message.isEmpty {
            Text(message)
                .font(.caption)
                .foregroundStyle(BojiColor.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }

        VStack(alignment: .leading, spacing: 12) {
            BojiCard {
                BojiRecordCardHeader(
                    title: "Apple 健康亮点",
                    symbol: "heart.text.square.fill",
                    tint: BojiPalette195.coral
                ) {
                    Text("近 7 天对比")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(BojiColor.textTertiary)
                }
                Rectangle().fill(BojiColor.divider).frame(height: 0.5)
                VStack(alignment: .leading, spacing: 18) {
                    Button { BojiHaptics.tick(); activeHealthMetricDetail = .steps } label: {
                        stepsHighlightCard(bodySummary: bodySummary)
                            .overlay(alignment: .topTrailing) {
                                Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(BojiColor.textTertiary)
                            }
                    }
                    .buttonStyle(.bojiTap)
                    Rectangle().fill(BojiColor.divider).frame(height: 0.5)
                    Button { BojiHaptics.tick(); activeHealthMetricDetail = .distance } label: {
                        distanceComparisonHighlightCard
                            .overlay(alignment: .topTrailing) {
                                Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(BojiColor.textTertiary)
                            }
                    }
                    .buttonStyle(.bojiTap)
                    // BUILD180：身体页已经有独立的「心肺适能」「睡眠」大卡在显示时，亮点里不再重复这两行。
                    let b180CardioShown = B180BodyCards.dedicatedCardShowing("body_cardio", date: selectedDate, healthEnabled: health.enabled,
                                                                             hidden: layoutStore.isHidden("body_cardio"))
                    let b180SleepShown = B180BodyCards.dedicatedCardShowing("body_sleep", date: selectedDate, healthEnabled: health.enabled,
                                                                            hidden: layoutStore.isHidden("body_sleep"))
                    if !b180CardioShown {
                        Rectangle().fill(BojiColor.divider).frame(height: 0.5)
                        Button { BojiHaptics.tick(); activeHealthMetricDetail = .vo2Max } label: {
                            vo2MaxHighlightCard(bodySummary: bodySummary)
                                .overlay(alignment: .topTrailing) {
                                    Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(BojiColor.textTertiary)
                                }
                        }
                        .buttonStyle(.bojiTap)
                    }
                    Rectangle().fill(BojiColor.divider).frame(height: 0.5)
                    Button { BojiHaptics.tick(); activeHealthMetricDetail = .flights } label: {
                        flightsClimbedHighlightCard
                            .overlay(alignment: .topTrailing) {
                                Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(BojiColor.textTertiary)
                            }
                    }
                    .buttonStyle(.bojiTap)
                    if !b180SleepShown {
                        Rectangle().fill(BojiColor.divider).frame(height: 0.5)
                        Button { BojiHaptics.tick(); activeHealthMetricDetail = .sleep } label: {
                            sleepHighlightCard(bodySummary: bodySummary)
                                .overlay(alignment: .topTrailing) {
                                    Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(BojiColor.textTertiary)
                                }
                        }
                        .buttonStyle(.bojiTap)
                    }
                }
            }
        }

        }
    }

    private func stepsHighlightCard(bodySummary: BojiBodyPeriodSummary) -> some View {
        let (recentAvgStepsD, priorAvgStepsD) = cachedStepsComparison
        let todaySteps = Int((healthSummary?.steps?.value ?? 0).rounded())
        let avg7Steps = bodySummary.avgSteps ?? (recentAvgStepsD > 0 ? Int(recentAvgStepsD.rounded()) : todaySteps)
        let prior7Steps = Int(priorAvgStepsD.rounded())
        let displaySteps = avg7Steps > 0 ? avg7Steps : todaySteps
        let filledFootprints = min(10, max(0, Int((Double(displaySteps) / 1000.0).rounded(.down))))
        let partialFill = max(0.0, min(1.0, (Double(displaySteps).truncatingRemainder(dividingBy: 1000.0)) / 1000.0))

        let headlineText: String = {
            guard displaySteps > 0 else {
                return "连接 Apple 健康或佩戴设备行走后，将在此实时点亮每日万步脚印。"
            }
            if prior7Steps > 0 {
                let pct = Int((((Double(displaySteps - prior7Steps)) / Double(max(1, prior7Steps))) * 100.0).rounded())
                if pct > 0 {
                    return "过去 7 天步数的日均为 \(displaySteps.formatted(.number.grouping(.automatic))) 步，比之前 7 天多 \(pct)%。"
                } else if pct < 0 {
                    return "过去 7 天步数的日均为 \(displaySteps.formatted(.number.grouping(.automatic))) 步，比之前 7 天少 \(abs(pct))%。"
                }
            }
            return "过去 7 天步数的日均为 \(displaySteps.formatted(.number.grouping(.automatic))) 步，今日累计 \(todaySteps.formatted(.number.grouping(.automatic))) 步。"
        }()

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 5) {
                Image(systemName: "figure.walk")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(BojiColor.emerald)
                Text("步数")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(BojiColor.textSecondary)
            }

            Text(headlineText)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(BojiColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 0) {
                ForEach(0..<10, id: \.self) { idx in
                    let isFull = idx < filledFootprints
                    let isPartial = idx == filledFootprints && partialFill > 0.15
                    Image(systemName: "shoeprints.fill")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(
                            isFull
                            ? BojiColor.emerald
                            : (isPartial ? BojiColor.emerald.opacity(0.48) : Color.primary.opacity(0.10))
                        )
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, 4)

            HStack {
                Text("1 个脚印 = 1000 步")
                Spacer()
                Text("10,000")
                    .monospacedDigit()
            }
            .font(.caption)
            .foregroundStyle(BojiColor.textSecondary)
        }
    }

    private func sleepHighlightCard(bodySummary: BojiBodyPeriodSummary) -> some View {
        let nightHours = (healthSummary?.nightSleep ?? healthSummary?.sleep)?.value ?? bodySummary.avgSleepHours ?? 0
        let deepMin = healthSummary?.sleepDeepMinutes ?? bodySummary.sleepDeepMinutes ?? 0
        let coreMin = healthSummary?.sleepCoreMinutes ?? bodySummary.sleepCoreMinutes ?? 0
        let remMin = healthSummary?.sleepREMMinutes ?? bodySummary.sleepREMMinutes ?? 0
        let deepH = deepMin / 60.0
        let coreH = coreMin / 60.0
        let remH = remMin / 60.0
        let stageSum = max(0.1, deepH + coreH + remH)

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                HStack(spacing: 5) {
                    Image(systemName: "bed.double.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color(red: 0.32, green: 0.54, blue: 0.94))
                    Text("睡眠")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(BojiColor.textSecondary)
                }
                Spacer()
                if let avg = bodySummary.avgSleepHours {
                    Text("日均 \(String(format: "%.1f", avg)) 小时")
                        .font(.caption.weight(.medium).monospacedDigit())
                        .foregroundStyle(BojiColor.textSecondary)
                }
            }

            Text(nightHours > 0
                 ? "最近记录睡眠 \(String(format: "%.1f", nightHours)) 小时，充足睡眠有助于肌肉合成与神经恢复。"
                 : "暂未读取到当晚 Apple 健康睡眠记录，佩戴 Apple Watch 入睡后自动同步。")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(BojiColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            if deepH + coreH + remH > 0 {
                GeometryReader { geo in
                    let w = geo.size.width
                    HStack(spacing: 3) {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Color(red: 0.24, green: 0.34, blue: 0.78))
                            .frame(width: max(8, w * (deepH / stageSum)))
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Color(red: 0.34, green: 0.62, blue: 0.94))
                            .frame(width: max(8, w * (coreH / stageSum)))
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Color(red: 0.54, green: 0.78, blue: 0.98))
                            .frame(width: max(8, w * (remH / stageSum)))
                    }
                }
                .frame(height: 10)
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                BojiBentoMetricCell(title: "深睡", value: deepMin > 0 ? String(format: "%.0f", deepMin) : "—", unit: deepMin > 0 ? "分钟" : "")
                BojiBentoMetricCell(title: "核心睡眠", value: coreMin > 0 ? String(format: "%.0f", coreMin) : "—", unit: coreMin > 0 ? "分钟" : "")
                BojiBentoMetricCell(title: "快速眼动 REM", value: remMin > 0 ? String(format: "%.0f", remMin) : "—", unit: remMin > 0 ? "分钟" : "")
            }
        }
    }

    private var distanceComparisonHighlightCard: some View {
        let (recentAvg, priorAvg) = cachedDistanceComparison
        let maxVal = max(0.5, max(recentAvg, priorAvg))
        let diffText: String = {
            if recentAvg <= 0 && priorAvg <= 0 {
                return "过去 7 天步行 + 跑步距离的日均为 0.00 公里，等待 Apple 健康同步。"
            }
            if priorAvg > 0.05 {
                let pct = Int((((recentAvg - priorAvg) / priorAvg) * 100.0).rounded())
                if pct > 0 {
                    return "过去 7 天步行 + 跑步距离的日均为 \(String(format: "%.2f", recentAvg)) 公里，比之前 7 天多 \(pct)%。"
                } else if pct < 0 {
                    return "过去 7 天步行 + 跑步距离的日均为 \(String(format: "%.2f", recentAvg)) 公里，比之前 7 天少 \(abs(pct))%。"
                }
            }
            return "过去 7 天步行 + 跑步距离的日均为 \(String(format: "%.2f", recentAvg)) 公里，和之前 7 天基本持平。"
        }()

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 5) {
                Image(systemName: "figure.run")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.orange)
                Text("步行 + 跑步距离")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(BojiColor.textSecondary)
            }

            Text(diffText)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(BojiColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            comparisonBarRow(
                icon: "figure.walk",
                ratio: recentAvg / maxVal,
                label: "\(String(format: "%.2f", recentAvg)) 公里  过去 7 天",
                tint: Color.orange
            )
            comparisonBarRow(
                icon: "figure.walk",
                ratio: priorAvg / maxVal,
                label: "\(String(format: "%.2f", priorAvg)) 公里  之前 7 天",
                tint: Color(red: 0.75, green: 0.76, blue: 0.79)
            )
        }
    }

    private var flightsClimbedHighlightCard: some View {
        let (recentAvg, priorAvg) = cachedFlightsComparison
        let recentFloors = Int(recentAvg.rounded())
        let priorFloors = Int(priorAvg.rounded())
        let maxVal = Double(max(1, max(recentFloors, priorFloors)))
        let diffText: String = {
            if priorFloors > 0 {
                let pct = Int((((Double(recentFloors - priorFloors)) / Double(priorFloors)) * 100.0).rounded())
                if pct > 0 {
                    return "过去 7 天爬楼的日均为 \(recentFloors) 层，比之前 7 天多 \(pct)%。"
                } else if pct < 0 {
                    return "过去 7 天爬楼的日均为 \(recentFloors) 层，比之前 7 天少 \(abs(pct))%。"
                }
            }
            return "过去 7 天爬楼的日均为 \(recentFloors) 层，之前 7 天日均为 \(priorFloors) 层。"
        }()

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 5) {
                Image(systemName: "figure.stairs")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.orange)
                Text("爬楼")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(BojiColor.textSecondary)
            }

            Text(diffText)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(BojiColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            comparisonBarRow(
                icon: "figure.stairs",
                ratio: Double(recentFloors) / maxVal,
                label: "\(recentFloors) 层  过去 7 天",
                tint: Color.orange
            )
            comparisonBarRow(
                icon: "figure.stairs",
                ratio: Double(priorFloors) / maxVal,
                label: "\(priorFloors) 层  之前 7 天",
                tint: Color(red: 0.75, green: 0.76, blue: 0.79)
            )
        }
    }

    private func comparisonBarRow(icon: String, ratio: Double, label: String, tint: Color) -> some View {
        let clamped = min(1.0, max(0.08, ratio))
        return HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.caption.weight(.bold))
                .foregroundStyle(tint)
                .frame(width: 16)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(BojiColor.inputSurface)
                    Capsule()
                        .fill(tint)
                        .frame(width: geo.size.width * clamped)
                }
            }
            .frame(height: 14)

            Text(label)
                .font(.footnote.monospacedDigit())
                .foregroundStyle(BojiColor.textSecondary)
                .frame(width: 132, alignment: .trailing)
        }
    }

    private func vo2MaxHighlightCard(bodySummary: BojiBodyPeriodSummary) -> some View {
        let vo2 = healthSummary?.vo2Max?.value ?? bodySummary.latestVO2Max
        let normalizedPin: Double = {
            guard let v = vo2 else { return 0.55 }
            return min(0.96, max(0.04, (v - 20.0) / 40.0))
        }()
        let dateLabel = ClubDates.label(selectedDate, format: "M月d日")

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 5) {
                Image(systemName: "heart.circle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(red: 0.90, green: 0.32, blue: 0.32))
                Text("心肺适能")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(BojiColor.textSecondary)
            }

            Text(vo2.map { "最近一次心肺适能是 \(String(format: "%.1f", $0)) ml/kg/min (\(dateLabel))。" }
                 ?? "进行户外步行或跑步并佩戴 Apple Watch 后，将自动评估心肺适能 (VO2Max)。")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(BojiColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            GeometryReader { geo in
                let w = geo.size.width
                ZStack(alignment: .leading) {
                    HStack(spacing: 4) {
                        ForEach(0..<5, id: \.self) { idx in
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(Color(red: 0.92, green: 0.32, blue: 0.32).opacity(0.22 + Double(idx) * 0.18))
                                .frame(height: 11)
                        }
                    }
                    if vo2 != nil {
                        Rectangle()
                            .fill(BojiColor.textPrimary)
                            .frame(width: 2.5, height: 22)
                            .offset(x: w * normalizedPin)
                    }
                }
            }
            .frame(height: 22)

            HStack {
                Text("20")
                Spacer()
                Text("30")
                Spacer()
                Text("40")
                Spacer()
                Text("50")
                Spacer()
                Text("60")
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(BojiColor.textSecondary)
        }
    }

    /// BUILD179 #17：原来是 6 个一模一样的小灰格子数字。改成两段图形：
    /// ① 能量收支条：静息 + 活动 = 总消耗，下面一条摄入，同一比例尺，缺口 / 盈余一眼可见；
    /// ② 三个环形仪表：静息心率、HRV、运动时长。
    private func vitalsAndEnergyCard(bodySummary: BojiBodyPeriodSummary, currentDayIntake: Int) -> some View {
        let dayLedger = timeScope == .day ? BojiEnergyLedgerEngine.ledger(store: store, health: health, target: target, date: selectedDate) : nil
        let isTodayDayScope = timeScope == .day && ClubDates.calendar.isDateInToday(selectedDate)
        let dayEnergy = timeScope == .day ? store.dayActiveEnergy(on: selectedDate, health: healthSummary) : nil
        let rawActiveCal = Int((dayEnergy?.totalKcal ?? healthSummary?.activeEnergy?.value ?? Double(bodySummary.avgActiveCalories ?? 0)).rounded())
        // v28: Use dayLedger consistently across all .day scopes (today AND past days) so diet & body match.
        let basalCal: Int = {
            if let l = dayLedger { return Int(l.resting.rounded()) }
            return Int((healthSummary?.basalEnergy?.value ?? Double(bodySummary.avgBasalCalories ?? 0)).rounded())
        }()
        let activeDenied = rawActiveCal <= 0 && health.activeEnergyLikelyDenied(on: selectedDate)
        let burned: Int = {
            if let l = dayLedger {
                if isTodayDayScope || !l.usualFromHealth {
                    return Int(l.fullDayBurn.rounded())
                }
                return Int((l.resting + max(0, l.todayActive)).rounded())
            }
            return basalCal + max(0, rawActiveCal) > 0 ? basalCal + max(0, rawActiveCal) : (bodySummary.avgTDEE ?? 0)
        }()
        let activeCal = (timeScope == .day && burned > 0) ? max(0, burned - basalCal) : rawActiveCal
        let goalBudget: Int = {
            if let l = dayLedger { return Int(l.budget.rounded()) }
            return Int(target.targetCaloriesMid.rounded())
        }()
        let goalDirLabel: String = {
            let dir = dayLedger?.direction ?? target.direction
            switch dir {
            case .deficit: return "减脂"
            case .surplus: return "增肌"
            case .maintain: return "维持"
            }
        }()
        let scale = Double(max(1, max(burned, currentDayIntake, goalBudget)))
        let net = currentDayIntake - burned
        let estimated = (dayEnergy?.addedEstimateKcal ?? 0) > 0 || (dayLedger != nil && dayLedger?.usualFromHealth == false)
        let maintenance = timeScope != .day ? BojiEnergyLedgerEngine.measuredMaintenance(store: store, health: health, endingOn: selectedDate) : nil

        // BUILD183 #7 + v19：同步饮食页的能量目标预算与目标刻度线，改目标后身体页实时联动。
        return BojiCard {
            VStack(alignment: .leading, spacing: 14) {
                BojiRecordCardHeader(
                    title: "能量账本",
                    symbol: "flame.fill",
                    tint: Color.orange
                ) {
                    HStack(spacing: 3) {
                        Text("详情")
                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(BojiColor.textSecondary)
                }

                // ① 能量收支
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(burned > 0 ? "\(burned)" : "—")
                            .font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(burned > 0 ? BojiColor.textPrimary : BojiColor.zeroValueInk)
                            .contentTransition(.numericText())
                        Text(isTodayDayScope ? "kcal 预计全天消耗" : (timeScope == .day ? "kcal 总消耗" : "kcal 日均消耗"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(BojiColor.textSecondary)
                        Spacer()
                        if isTodayDayScope, let l = dayLedger, goalBudget > 0 {
                            let rem = Int(l.remaining.rounded())
                            let pill: (text: String, color: Color) = {
                                if currentDayIntake <= 0 {
                                    return ("待摄入 \(goalBudget)", BojiColor.textSecondary)
                                }
                                if abs(rem) <= 40 {
                                    return ("已达今日目标", BojiColor.emerald)
                                }
                                if rem < -40 {
                                    return ("超出预算 \(abs(rem))", Color(red: 0.90, green: 0.28, blue: 0.28))
                                }
                                switch l.direction {
                                case .deficit:
                                    return ("还可摄入 \(rem)", BojiColor.emerald)
                                case .surplus:
                                    return ("距目标还差 \(rem)", Color.orange)
                                case .maintain:
                                    return ("距目标还差 \(rem)", BojiColor.actionBlue)
                                }
                            }()
                            Text(pill.text)
                                .font(.caption.weight(.bold).monospacedDigit())
                                .foregroundStyle(pill.color)
                                .padding(.horizontal, 9).padding(.vertical, 4)
                                .background(pill.color.opacity(0.12), in: Capsule())
                        } else if burned > 0 && currentDayIntake > 0 {
                            let dir = dayLedger?.direction ?? target.direction
                            let alignedGood: Bool = {
                                switch dir {
                                case .deficit: return net <= 0
                                case .surplus: return net >= 0
                                case .maintain: return abs(net) <= 100
                                }
                            }()
                            let pillColor = alignedGood ? BojiColor.emerald : Color.orange
                            Text(net <= 0 ? "缺口 \(abs(net))" : "盈余 +\(net)")
                                .font(.caption.weight(.bold).monospacedDigit())
                                .foregroundStyle(pillColor)
                                .padding(.horizontal, 9).padding(.vertical, 4)
                                .background(pillColor.opacity(0.12), in: Capsule())
                        }
                    }
                    BojiAnimatedEnergyBars197(
                        basalCal: basalCal,
                        activeCal: activeCal,
                        intake: currentDayIntake,
                        goalBudget: goalBudget,
                        scale: scale
                    )
                    .frame(height: 29)
                    HStack(spacing: 12) {
                        energyLegend(Color.primary.opacity(0.16), "静息", basalCal > 0 ? "\(basalCal)" : "—")
                        if activeDenied {
                            Button {
                                BojiHaptics.tick()
                                Task {
                                    let stillDenied = await health.repairReadAuthorization(on: selectedDate)
                                    if stillDenied { showHealthGuide179 = true }
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Circle().fill(Color.orange).frame(width: 7, height: 7)
                                    Text("活动未授权，去开启").font(.caption.weight(.semibold)).foregroundStyle(Color.orange)
                                }
                            }
                            .buttonStyle(.bojiTap)
                        } else {
                            energyLegend(Color.orange, estimated ? "活动(估)" : "活动", activeCal > 0 ? "\(activeCal)" : "—")
                        }
                        energyLegend(BojiColor.emerald, "摄入", currentDayIntake > 0 ? "\(currentDayIntake)" : "—")
                        // v18：「目标」图例去掉（目标已经是条上的竖线），底部两行注释也去掉，细账放进详情页。
                    }
                    if let maintenance, !isTodayDayScope {
                        Text("近 21 天实测维持热量约 \(Int(maintenance.kcal.rounded())) kcal")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(BojiColor.emerald)
                    }
                }

            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .onTapGesture {
            BojiHaptics.tick()
            metricDetail = B183MetricDetailRoute(metric: .energy)
        }
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("轻点查看能量详情")
        .accessibilityValue(goalBudget > 0 ? "\(goalDirLabel)，预算 \(goalBudget) 千卡" : "")
        .sheet(isPresented: $showEnergyExplain) {
            BojiEnergyExplainSheet(tdee: bodySummary.avgTDEE, intake: currentDayIntake, isDay: timeScope == .day)
        }
    }

    private func energyLegend(_ color: Color, _ title: String, _ value: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(title).font(.caption).foregroundStyle(BojiColor.textSecondary)
            Text(value).font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(BojiColor.textPrimary)
        }
    }

    private func computeRolling7DayComparison(_ extractor: (HealthDay?) -> Double?) -> (Double, Double) {
        let cal = ClubDates.calendar
        let anchor = cal.startOfDay(for: selectedDate)
        var recentSum = 0.0
        var recentCount = 0
        var priorSum = 0.0
        var priorCount = 0

        for offset in 0..<7 {
            if let d = cal.date(byAdding: .day, value: -offset, to: anchor) {
                let k = ClubDates.key(d)
                let h = health.days[k] ?? store.state.days[k]?.health
                if let val = extractor(h), val > 0 {
                    recentSum += val
                    recentCount += 1
                }
            }
            if let dPrior = cal.date(byAdding: .day, value: -(offset + 7), to: anchor) {
                let k = ClubDates.key(dPrior)
                let h = health.days[k] ?? store.state.days[k]?.health
                if let val = extractor(h), val > 0 {
                    priorSum += val
                    priorCount += 1
                }
            }
        }
        let rAvg = recentCount > 0 ? recentSum / Double(recentCount) : 0
        let pAvg = priorCount > 0 ? priorSum / Double(priorCount) : 0
        return (rAvg, pAvg)
    }

    private func muscleRow(_ item: BojiTrainingPeriodSummary.MuscleSlice, maxSets: Int, totalSets: Int, delay: Double = 0) -> some View {
        let pct = Int((Double(item.sets) / Double(totalSets) * 100).rounded())
        let volText = item.volumeKG > 0 ? "  \(Int(item.volumeKG.rounded())) kg" : ""
        let fraction = CGFloat(item.sets) / CGFloat(max(1, maxSets))
        return VStack(spacing: 5) {
            HStack {
                Text(item.muscle)
                    .font(.caption.weight(.semibold))
                Spacer()
                Text("\(item.sets) 组 (\(pct)%)\(volText)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(BojiColor.textSecondary)
            }
            BojiAnimatedProgressBar197(fraction: fraction, tint: BojiColor.inkPrimary.opacity(0.85), delay: delay)
                .frame(height: 6)
        }
    }

    /// 餐食时间轴通栏营养素项：语义微色点 + 明确中文简称 + 克重（永不折叠、一看就懂）。
    private func mealMacroDot(_ tint: Color, _ label: String, _ grams: Double) -> some View {
        HStack(spacing: 4) {
            Circle().fill(tint).frame(width: 5, height: 5)
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(BojiColor.textSecondary)
            Text("\(Int(grams.rounded()))g")
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .foregroundStyle(BojiColor.textPrimary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.85)
    }

    private func pendingBatchTitle(_ job: AILocalJob) -> String {
        let items = job.result?.meals ?? []
        if !items.isEmpty {
            return "\(items.count) 餐已识别完成（\(items.map(\.name).prefix(2).joined(separator: "、"))）"
        }
        return "待确认饮食记录"
    }
}

// MARK: - v25 #1：记录页克制动效组件（配角微图保持静稳，仅主角「能量账本」首次可见平滑展开一次）

private struct BojiAnimatedProgressBar197: View {
    let fraction: CGFloat
    let tint: Color
    var delay: Double = 0

    var body: some View {
        let clamped = min(1, max(0, fraction))
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(BojiColor.inputSurface)
                Capsule()
                    .fill(tint)
                    .frame(width: max(8, geo.size.width * clamped))
                    .animation(.easeOut(duration: 0.26), value: clamped)
            }
        }
    }
}

private struct BojiAnimatedRunWeeks197: View {
    let values: [Double]
    let peak: Double

    var body: some View {
        HStack(alignment: .bottom, spacing: 5) {
            ForEach(Array(values.enumerated()), id: \.offset) { index, km in
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(index == values.count - 1 ? BojiColor.emerald : BojiColor.textPrimary.opacity(km > 0 ? 0.55 : 0.12))
                    .frame(width: 9, height: max(3, 44 * CGFloat(km / max(0.1, peak))))
            }
        }
    }
}

private struct BojiAnimatedRevealMask197<Content: View>: View {
    var delay: Double = 0
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
    }
}

private struct BojiAnimatedEnergyBars197: View {
    private static let revealKey = "records.body.energyBars"

    let basalCal: Int
    let activeCal: Int
    let intake: Int
    let goalBudget: Int
    let scale: Double

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.bojiPageRevealToken) private var revealToken
    @State private var appeared: Bool

    init(basalCal: Int, activeCal: Int, intake: Int, goalBudget: Int, scale: Double) {
        self.basalCal = basalCal
        self.activeCal = activeCal
        self.intake = intake
        self.goalBudget = goalBudget
        self.scale = scale
        _appeared = State(initialValue: BojiRecordsRevealSession.shared.hasRevealed(Self.revealKey))
    }

    private func triggerOnce() {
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

    // v18：原来是「消耗」「摄入」上下两根条 + 一根目标竖线，灰条压满整宽、橙色只露一个头。
    // 现在一根条：静息（浅灰）+ 活动（橙）叠起来 = 消耗；条上方一个绿点 = 已摄入的位置；竖线 = 目标。
    var body: some View {
        let active = appeared || reduceMotion || revealToken < 0
        let safeScale = max(1.0, scale)
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            let goalX = min(max(1, w * Double(goalBudget) / safeScale), w - 1)
            let basalW = active ? w * Double(max(0, basalCal)) / safeScale : 0
            let activeW = active ? max(activeCal > 0 ? 4 : 0, w * Double(max(0, activeCal)) / safeScale) : 0
            let intakeX = min(max(5, w * Double(max(0, intake)) / safeScale), w - 5)

            ZStack(alignment: .topLeading) {
                // 摄入位置
                if intake > 0 {
                    Circle()
                        .fill(BojiColor.emerald)
                        .frame(width: 9, height: 9)
                        .offset(x: intakeX - 4.5, y: 0)
                        .opacity(active ? 1 : 0)
                }
                // 消耗：静息 + 活动
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.05))
                    HStack(spacing: 0) {
                        Rectangle().fill(Color.primary.opacity(0.16)).frame(width: basalW)
                        Rectangle().fill(Color.orange).frame(width: activeW)
                        Spacer(minLength: 0)
                    }
                    .clipShape(Capsule())
                }
                .frame(height: 10)
                .offset(y: 14)
                // 目标
                if goalBudget > 0 {
                    Capsule()
                        .fill(BojiColor.textPrimary)
                        .frame(width: 2, height: 18)
                        .offset(x: goalX - 1, y: 10)
                        .opacity(active ? 1 : 0)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.32), value: intake)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.32), value: goalBudget)
        }
        .onAppear { triggerOnce() }
        .bojiOnChange(of: revealToken) { _, _ in triggerOnce() }
        .accessibilityHidden(true)
    }
}

struct BojiEnergyExplainSheet: View {
    let tdee: Int?
    let intake: Int
    let isDay: Bool
    @Environment(\.dismiss) private var dismiss

    private var net: Int? { tdee.map { intake - $0 } }

    var body: some View {
        NavigationStack {
            List {
                Section(isDay ? "今天的数字" : "这段时间的数字") {
                    LabeledContent("总消耗", value: tdee.map { "\($0) kcal" } ?? "未记录")
                    LabeledContent("饮食摄入", value: intake > 0 ? "\(intake) kcal" : "未记录")
                    if let net {
                        LabeledContent("差值", value: net <= 0 ? "缺口 \(abs(net)) kcal" : "盈余 +\(net) kcal")
                    }
                }
                Section("数字从哪来") {
                    Text("总消耗 = 静息代谢 + 活动能量，来自 Apple 健康。")
                    Text("活动能量以 Apple 健康为准（手表、iPhone 实测）。在 App 里记的力量训练，如果那段时间没有手表实测，会按训练时长、强度和体重估算后补进来，标为「含估算」；有手表实测的那一场不会重复加。估算误差可能达 30%。")
                    Text("摄入只算已记的餐，记全了差值才准")
                }
            }.clubSettingsListChrome()
            .navigationTitle("消耗与摄入")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
        .presentationDetents([.medium])
    }
}

struct BojiBentoMetricCell: View {
    let title: String
    let value: String
    var unit: String = ""
    var highlight: Bool = false
    @Environment(\.bojiTheme) private var theme
    private var highlightTint: Color { theme.kind == .minimalLab ? BojiColor.emerald : theme.accent }

    private var isZeroOrEmpty: Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed == "0" || trimmed == "—" || trimmed == "--" || trimmed == "0次 / 0天"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption2.weight(.medium))
                .foregroundStyle(BojiColor.textSecondary)
                .lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value)
                    .font(.system(size: 17, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(highlight ? highlightTint : (isZeroOrEmpty ? BojiColor.zeroValueInk : BojiColor.textPrimary))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                if !unit.isEmpty {
                    Text(unit)
                        .font(.caption2)
                        .foregroundStyle(BojiColor.textTertiary)
                        .lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(BojiColor.subtleSurface.opacity(0.65), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

private struct BojiCustomRangePickerSheet: View {
    @Binding var startDate: Date
    @Binding var endDate: Date
    var onApply: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                BojiGlassCard {
                    DatePicker("开始日期", selection: $startDate, in: ...Date(), displayedComponents: .date)
                    Divider()
                    DatePicker("结束日期", selection: $endDate, in: ...Date(), displayedComponents: .date)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        presetChip("近 7 天", days: 6)
                        presetChip("近 14 天", days: 13)
                        presetChip("近 30 天", days: 29)
                        presetChip("近 90 天", days: 89)
                    }
                }

                Spacer()

                Button {
                    if endDate < startDate { swap(&startDate, &endDate) }
                    onApply()
                } label: {
                    Text("应用时间区间")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .foregroundStyle(BojiColor.invertedInk)
                        .bojiProminentGlass(in: Capsule(), interactive: true)
                }
                .buttonStyle(.bojiTap)
            }
            .padding(18)
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle("选择统计区间")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }

    private func presetChip(_ title: String, days: Int) -> some View {
        Button(title) {
            let today = ClubDates.calendar.startOfDay(for: Date())
            endDate = today
            startDate = ClubDates.calendar.date(byAdding: .day, value: -days, to: today) ?? today
            BojiHaptics.selection()
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(BojiColor.cardSurface, in: Capsule())
        .overlay(Capsule().strokeBorder(BojiColor.borderHairline, lineWidth: 1))
        .buttonStyle(.bojiTap)
    }
}

private struct BojiExercisePerformanceSheet: View {
    let performance: BojiTrainingPeriodSummary.ExercisePerformance
    let scopeLabel: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ClubNavigationStack132 {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    BojiGlassCard {
                        HStack(spacing: 12) {
                            Image(systemName: "dumbbell.fill")
                                .font(.system(size: 22))
                                .foregroundStyle(BojiColor.brandAccent)
                                .frame(width: 40, height: 40)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(performance.name).font(.title3.weight(.bold))
                                    if performance.isAllTimePR {
                                        Text("历史 PR")
                                            .font(.caption2.weight(.bold))
                                            .foregroundStyle(BojiColor.emerald)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .background(BojiColor.emerald.opacity(0.14), in: Capsule())
                                    }
                                }
                                Text("\(performance.muscle)  \(scopeLabel)")
                                    .font(.caption)
                                    .foregroundStyle(BojiColor.textSecondary)
                            }
                            Spacer()
                        }

                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                            BojiBentoMetricCell(title: "累计组数", value: "\(performance.sets)", unit: "组")
                            BojiBentoMetricCell(title: "总次数", value: "\(performance.reps)", unit: "次")
                            if performance.bestWeight > 0 {
                                BojiBentoMetricCell(
                                    title: performance.isAssisted ? "辅助配重" : "最高负重",
                                    value: performance.bestWeight.formatted(.number.precision(.fractionLength(0...1))),
                                    unit: "kg"
                                )
                                BojiBentoMetricCell(
                                    title: "估算 1RM",
                                    value: performance.estimated1RM.map { $0.formatted(.number.precision(.fractionLength(0...1))) } ?? "—",
                                    unit: performance.estimated1RM != nil ? "kg" : ""
                                )
                            } else {
                                BojiBentoMetricCell(
                                    title: "单组最高",
                                    value: performance.maxSetReps > 0 ? "\(performance.maxSetReps)" : "\(performance.reps)",
                                    unit: "次"
                                )
                                BojiBentoMetricCell(title: "负重方式", value: "自重", unit: "")
                            }
                        }
                    }

                    BojiGlassCard {
                        Text("历次训练记录")
                            .font(.headline.weight(.semibold))
                        ForEach(performance.history) { entry in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(ClubDates.label(entry.date, format: "yyyy年M月d日"))
                                        .font(.subheadline.weight(.semibold))
                                    Text(entry.volumeKG > 0
                                         ? "\(entry.sets) 组  \(entry.reps) 次  容量 \(Int(entry.volumeKG.rounded())) kg"
                                         : "\(entry.sets) 组  \(entry.reps) 次  自重")
                                        .font(.caption)
                                        .foregroundStyle(BojiColor.textSecondary)
                                }
                                Spacer()
                                if entry.bestWeight > 0 {
                                    VStack(alignment: .trailing, spacing: 2) {
                                        Text((performance.isAssisted ? "辅助 " : "") + "\(entry.bestWeight.formatted(.number.precision(.fractionLength(0...1)))) kg")
                                            .font(.subheadline.bold().monospacedDigit())
                                        if let e1 = entry.estimated1RM {
                                            Text("e1RM \(e1.formatted(.number.precision(.fractionLength(0...1))))")
                                                .font(.caption2.monospacedDigit())
                                                .foregroundStyle(BojiColor.textTertiary)
                                        }
                                    }
                                } else {
                                    Text("\(entry.reps) 次")
                                        .font(.subheadline.bold().monospacedDigit())
                                        .foregroundStyle(BojiColor.textPrimary)
                                }
                            }
                            .padding(.vertical, 4)
                            if entry.id != performance.history.last?.id { Divider() }
                        }
                    }
                }
                .padding(16)
            }
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle("动作进步")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetOnlyDismissButton()
                }
            }
        }
    }
}

// MARK: - 记体重弹窗

struct BodyWeightEntrySheet: View {
    let date: Date
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var health: HealthDataService
    @Environment(\.dismiss) private var dismiss

    @State private var weightKG: Double = 65.0
    @State private var bodyFatText: String = ""
    @State private var saveError: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Text(ClubDates.label(date, format: "yyyy年M月d日 EEE"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(BojiColor.textSecondary)
                    .padding(.top, 6)

                BojiHapticRuler(value: $weightKG, range: 35...180, step: 0.1, unit: "kg")
                    .padding(.horizontal, 16)

                HStack {
                    Text("体脂率（可选）")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    TextField("例如 15.5", text: $bodyFatText)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .frame(width: 90)
                    Text("%")
                        .font(.subheadline)
                        .foregroundStyle(BojiColor.textSecondary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13)
                .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: ListMetrics.cardCornerRadius, style: .continuous))
                .padding(.horizontal, 20)

                if let saveError {
                    Text(saveError)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 20)
                }

                Spacer(minLength: 4)

                Button {
                    saveError = nil
                    let fat = Double(bodyFatText.replacingOccurrences(of: ",", with: "."))
                    if store.saveBodyMeasurements(
                        kilograms: weightKG,
                        bodyFatPercentage: fat,
                        waistCircumferenceCM: nil,
                        on: date
                    ) {
                        // BUILD197：体重和这次一起填的体脂率一并写入 Apple 健康（各自按开关与授权判断）。
                        if let entry = store.log(for: date).bodyWeight {
                            Task { await health.writeBodyMeasurements(entry) }
                        }
                        if fat != nil, let fatEntry = store.log(for: date).bodyFatEntry, fatEntry.id != store.log(for: date).bodyWeight?.id {
                            Task { await health.writeBodyMeasurements(fatEntry) }
                        }
                        BojiHaptics.success()
                        dismiss()
                    } else {
                        saveError = store.message ?? "体重或体脂率数值无效，请检查后重试。"
                    }
                } label: {
                    Text("保存体重")
                }
                .buttonStyle(PrimaryButton())
                .padding(.horizontal, 20)
                .padding(.bottom, 16)
            }
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle("记录体重")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .onAppear {
                weightKG = store.effectiveWeightKilograms(for: date) ?? 65.0
                if let fat = store.log(for: date).bodyFatEntry?.bodyFatPercentage {
                    bodyFatText = fat.formatted(.number.precision(.fractionLength(1)))
                }
            }
        }
        .presentationDetents([.height(390), .medium])
        .presentationDragIndicator(.visible)
    }
}

typealias BojiQuickWeightSheet = BodyWeightEntrySheet

// MARK: - 2x2 Bento 核心卡片组件

struct BentoSquareMetricCard: View {
    let title: String
    let value: String
    var unit: String = ""
    let subtitle: String
    let icon: String
    var tint: Color = BojiColor.emerald
    var badge: String? = nil
    let action: () -> Void

    @State private var isPressed: Bool = false

    var body: some View {
        Button {
            BojiHaptics.selection()
            action()
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: 6) {
                    Image(systemName: icon)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(tint)
                        .frame(width: 26, height: 26)
                        .background(tint.opacity(0.14), in: Circle())

                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(BojiColor.textSecondary)
                        .lineLimit(1)

                    Spacer(minLength: 2)

                    if let badge {
                        Text(badge)
                            .font(.system(size: 9, weight: .heavy))
                            .foregroundStyle(BojiColor.invertedInk)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(tint, in: Capsule())
                    } else {
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(BojiColor.textTertiary)
                    }
                }

                Spacer(minLength: 6)

                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    let isZero = value == "0" || value == "—" || value == "--" || value == "0.0"
                    Text(value)
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .foregroundStyle(isZero ? BojiColor.zeroValueInk : BojiColor.textPrimary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)

                    if !unit.isEmpty {
                        Text(unit)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(BojiColor.textSecondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                Text(subtitle)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(BojiColor.textTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .aspectRatio(1, contentMode: .fit)
            .clubGlassEffect(in: RoundedRectangle(cornerRadius: ListMetrics.cardCornerRadius, style: .continuous))
            .scaleEffect(isPressed ? 0.96 : 1.0)
            .animation(BojiMotion.interactiveSpring(), value: isPressed)
        }
        .buttonStyle(BentoCardPressStyle(isPressed: $isPressed))
        .accessibilityLabel("\(title), \(value) \(unit), \(subtitle)")
    }
}

private struct BentoCardPressStyle: ButtonStyle {
    @Binding var isPressed: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .bojiOnChange(of: configuration.isPressed) { _, pressed in
                isPressed = pressed
            }
    }
}

// MARK: - 抽屉详情弹层

enum BojiTrainingDetailFocus: String, CaseIterable, Identifiable {
    case overview = "场次总览"
    case sets = "逐组明细"
    case muscles = "肌群占比"
    case pr = "动作表现"
    var id: String { rawValue }
}

struct BojiTrainingVolumeSheet: View {
    let summary: BojiTrainingPeriodSummary
    let range: BojiTimeScope.DateRange
    let timeScope: BojiTimeScope
    let dayLog: DayLog
    let selectedDate: Date
    let initialFocus: BojiTrainingDetailFocus
    var initialTab: Int = 0
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var health: HealthDataService
    @Environment(\.dismiss) private var dismiss
    @State private var focus: BojiTrainingDetailFocus = .overview

    private struct DetailedExerciseRecord: Identifiable {
        let id = UUID()
        let dateKey: String
        let exercise: Exercise
        let completedSets: [TrainingSet]
        let volumeKG: Double
    }

    private struct DailySessionRecord: Identifiable {
        let id: String
        let dateKey: String
        let sessionsCount: Int
        let durationMinutes: Int
        let completedSets: Int
        let volumeKG: Double
    }

    private var dailySessions: [DailySessionRecord] {
        range.keys.sorted(by: >).compactMap { key -> DailySessionRecord? in
            guard let d = store.state.days[key] else { return nil }
            // v28: Read confirmedTraining & confirmedWorkoutSessions across all sessions, subtracting pauses and honoring unilateral volume.
            let confirmed = d.confirmedTraining
            let sets = confirmed.completedSets
            let sessions = d.confirmedWorkoutSessions.filter { session in
                d.exercises.contains { $0.workoutSessionID == session.id && $0.sets.contains(where: \.validCompletion) }
            }
            guard sets > 0 || !sessions.isEmpty else { return nil }
            let vol = confirmed.exercises.reduce(0.0) { $0 + $1.totalVolume }
            let mins: Int = {
                if !sessions.isEmpty {
                    let sec = sessions.reduce(0.0) { sAcc, s in
                        guard let st = s.startedAt, let en = s.endedAt, en > st else { return sAcc }
                        let raw = en.timeIntervalSince(st) - s.pausedSeconds(through: en)
                        return sAcc + max(0, min(raw, 12 * 3600))
                    }
                    if sec > 0 { return max(1, Int((sec / 60.0).rounded())) }
                }
                let t = d.trainingLog
                if let st = t.workoutStartedAt, let en = t.workoutEndedAt, en > st {
                    let raw = en.timeIntervalSince(st)
                    return max(1, Int((max(0, min(raw, 12 * 3600)) / 60.0).rounded()))
                }
                return 0
            }()
            return DailySessionRecord(id: key, dateKey: key, sessionsCount: max(1, sessions.count), durationMinutes: mins, completedSets: sets, volumeKG: vol)
        }
    }

    private var detailedExercises: [DetailedExerciseRecord] {
        var rows: [DetailedExerciseRecord] = []
        for key in range.keys.sorted(by: >) {
            guard let d = store.state.days[key] else { continue }
            for ex in d.confirmedTraining.exercises {
                let done = ex.sets.filter(\.validCompletion)
                guard !done.isEmpty else { continue }
                let vol = ex.totalVolume
                rows.append(DetailedExerciseRecord(dateKey: key, exercise: ex, completedSets: done, volumeKG: vol))
            }
        }
        return rows
    }

    // MARK: BUILD185 #17：训练详细页重做
    //
    // 原来：分段控件 + 「训练深度报表」玻璃卡（36pt 圆体数字 + 六格小方块）+ 四种列表来回切，
    // 每一块都是同一种玻璃卡，文字里塞满「·」，看不出重点。
    // 现在一页从上往下读：大数字（当前指标）+ 一行和上一期比 → 指标切换 → 一张可按住拖动的柱状图
    // → 练到的肌群（人形热力图 + 前三个部位）→ 练得最多 → 新纪录（有才显示）→ 每天的记录。
    // 只用一种浅色卡片（cardSurface），标题统一中文 17pt，不加英文、不加「·」。

    @State private var metric: BojiTrainingPeriodSummary.TrendMetric = .volume
    @State private var scrubbed: Date?

    private var points: [BojiChartDatum] {
        BojiTrainingPeriodSummary.series(state: store.state, scope: timeScope, range: range, metric: metric)
    }

    private func total(for metric: BojiTrainingPeriodSummary.TrendMetric, in summary: BojiTrainingPeriodSummary) -> Double {
        switch metric {
        case .volume: return summary.totalVolumeKG
        case .sets: return Double(summary.completedSets)
        case .duration: return Double(summary.totalDurationMinutes)
        case .sessions: return Double(summary.sessionCount)
        }
    }

    /// 上一期（上一周 / 上个月 / 前一天……）同口径汇总；自定义区间不比较。
    private var previousSummary: BojiTrainingPeriodSummary? {
        guard timeScope != .custom else { return nil }
        let anchor = timeScope.shiftedAnchor(selectedDate, by: -1)
        let previous = timeScope.resolve(anchor: anchor, customStart: anchor, customEnd: anchor)
        return BojiTrainingPeriodSummary.compute(state: store.state, range: previous)
    }

    private func format(_ value: Double, _ metric: BojiTrainingPeriodSummary.TrendMetric) -> String {
        switch metric {
        case .volume: return value.formatted(.number.precision(.fractionLength(0)))
        default: return "\(Int(value.rounded()))"
        }
    }

    private var periodWord: String {
        switch timeScope {
        case .day: return "前一天"
        case .week: return "上周"
        case .month: return "上个月"
        case .year: return "去年"
        case .custom: return ""
        }
    }

    private var comparisonLine: String? {
        guard let previousSummary else { return nil }
        let now = total(for: metric, in: summary)
        let before = total(for: metric, in: previousSummary)
        guard now > 0 || before > 0 else { return nil }
        let diff = now - before
        if abs(diff) < 0.5 { return "和\(periodWord)一样" }
        return "比\(periodWord)\(diff > 0 ? "多" : "少") \(format(abs(diff), metric)) \(metric.unit)"
    }

    private enum TrainingWorkbenchMode219: Int, CaseIterable, Identifiable {
        case overview = 0
        case timeline = 1
        case calendar = 2
        var id: Int { rawValue }
        var symbol: String {
            switch self {
            case .overview: return "square.grid.2x2"
            case .timeline: return "list.bullet.below.rectangle"
            case .calendar: return "calendar"
            }
        }
        var label: String {
            switch self {
            case .overview: return "统计总览"
            case .timeline: return "时间轴"
            case .calendar: return "月历"
            }
        }
    }

    @State private var workbenchMode: TrainingWorkbenchMode219 = .overview
    @State private var timelineAnchor: Date = Date()
    @State private var calendarDate: Date = Date()
    @State private var showSearch = false
    @State private var searchQuery = ""
    @State private var inspectedSession: BojiWorkoutRecordItem219?

    var body: some View {
        ZStack(alignment: .bottom) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if showSearch && workbenchMode != .calendar {
                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(BojiColor.textSecondary)
                            TextField("搜索动作部位、训练名称或地点…", text: $searchQuery)
                                .font(.subheadline)
                            if !searchQuery.isEmpty {
                                Button {
                                    searchQuery = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.caption)
                                        .foregroundStyle(BojiColor.textTertiary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(BojiColor.borderHairline, lineWidth: 0.6)
                        )
                    }

                    switch workbenchMode {
                    case .overview:
                        overviewContent
                    case .timeline:
                        BojiTrainingTimelineView219(
                            anchorDate: $timelineAnchor,
                            searchQuery: searchQuery,
                            onSelectSession: { inspectedSession = $0 }
                        )
                    case .calendar:
                        BojiTrainingEffortCalendarView219(
                            selectedDate: $calendarDate,
                            onSelectSession: { inspectedSession = $0 }
                        )
                    }

                    Color.clear.frame(height: 122).accessibilityHidden(true)
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
            }
            .modifier(SoftTopScrollEdge())

            // 底部柔和渐隐衬底 + 悬浮液态玻璃操作台与三视图切换栏
            BojiProgressiveBottomFade()
                .frame(height: 126)

            workbenchBottomDock
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
        }
        .background(Color.appBackground.ignoresSafeArea())
        .navigationTitle("训练记录")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            focus = initialFocus
            timelineAnchor = selectedDate
            calendarDate = selectedDate
            workbenchMode = TrainingWorkbenchMode219(rawValue: initialTab) ?? .overview
            if initialFocus == .sets { metric = .sets }
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                SheetOnlyDismissButton()
            }
        }
        .fullScreenCover(item: $inspectedSession, onDismiss: {
            BojiWorkoutRecordCollector219.invalidate()
        }) { item in
            ClubWorkoutSummaryView(
                date: item.date,
                sessionID: item.sessionID,
                isFreshFinish: false,
                onEditWorkout: nil,
                onCloseWorkout: { inspectedSession = nil }
            )
        }
    }

    @ViewBuilder
    private var overviewContent: some View {
        let periodItems = BojiWorkoutRecordCollector219.collect(store: store, keys: range.keys)
        let recentAll = BojiWorkoutRecordCollector219.collect(store: store)
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filteredRecent = q.isEmpty
            ? Array(recentAll.prefix(6))
            : recentAll.filter { $0.title.lowercased().contains(q) || $0.shortTag.lowercased().contains(q) }

        if q.isEmpty {
            headline
            chartSection
            BojiTrainingEffortBar219(items: periodItems, title: "耗能分布")
            BojiTrainingHeatmap14WCard219(store: store, anchorDate: selectedDate) {
                withAnimation(.snappy(duration: 0.25)) { workbenchMode = .calendar }
            }
            muscleSection
            topExercisesSection
            newRecordsSection
        }

        if !filteredRecent.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    sectionTitle(q.isEmpty ? "最近训练" : "搜索结果")
                    Spacer()
                    if q.isEmpty {
                        Button("全部时间轴") {
                            BojiHaptics.selection()
                            withAnimation(.snappy(duration: 0.25)) { workbenchMode = .timeline }
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BojiColor.timerAccent)
                    }
                }
                VStack(spacing: 10) {
                    ForEach(filteredRecent) { item in
                        Button {
                            BojiHaptics.tick()
                            inspectedSession = item
                        } label: {
                            HStack(spacing: 12) {
                                Capsule()
                                    .fill(item.effortTier.color)
                                    .frame(width: 4, height: 34)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.title)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(BojiColor.textPrimary)
                                        .lineLimit(1)
                                    HStack(spacing: 8) {
                                        Text(ClubDates.calendar.isDateInToday(item.date) ? "今天" : ClubDates.label(item.date, format: "M月d日"))
                                        Text("\(item.durationMinutes) 分钟")
                                        if item.volumeKG > 0 {
                                            Text("\(Int(item.volumeKG.rounded())) kg")
                                        } else {
                                            Text("\(item.calories) 千卡")
                                        }
                                    }
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(BojiColor.textSecondary)
                                }
                                Spacer(minLength: 6)
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(BojiColor.textTertiary)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .strokeBorder(BojiColor.borderHairline, lineWidth: 0.6)
                            )
                        }
                        .buttonStyle(.bojiTap)
                    }
                }
            }
        }
    }

    private var workbenchBottomDock: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                if workbenchMode == .calendar {
                    Button {
                        BojiHaptics.selection()
                        withAnimation(.snappy(duration: 0.25)) { calendarDate = Date() }
                    } label: {
                        Label("回到今天", systemImage: "calendar.circle")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                            .padding(.horizontal, 16)
                            .frame(height: 40)
                            .bojiLiquidGlass(in: Capsule(), interactive: true)
                    }
                    .buttonStyle(.bojiTap)
                } else {
                    Button {
                        BojiHaptics.selection()
                        withAnimation(.snappy(duration: 0.22)) {
                            showSearch.toggle()
                            if !showSearch { searchQuery = "" }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: showSearch ? "xmark" : "magnifyingglass")
                                .font(.system(size: 13, weight: .semibold))
                            Text(showSearch ? "收起搜索" : "搜索训练")
                                .font(.system(size: 13.5, weight: .semibold))
                        }
                        .foregroundStyle(showSearch ? BojiColor.timerAccent : BojiColor.textPrimary)
                        .padding(.horizontal, 16)
                        .frame(height: 40)
                        .bojiLiquidGlass(in: Capsule(), interactive: true)
                    }
                    .buttonStyle(.bojiTap)
                }
            }

            HStack(spacing: 6) {
                ForEach(TrainingWorkbenchMode219.allCases) { mode in
                    let active = workbenchMode == mode
                    Button {
                        guard workbenchMode != mode else { return }
                        BojiHaptics.selection()
                        withAnimation(.snappy(duration: 0.26)) { workbenchMode = mode }
                    } label: {
                        Image(systemName: mode.symbol)
                            .font(.system(size: 16, weight: active ? .bold : .medium))
                            .foregroundStyle(active ? BojiColor.timerAccent : BojiColor.textSecondary)
                            .frame(width: 58, height: 38)
                            .background(active ? BojiColor.timerAccent.opacity(0.14) : Color.clear, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(mode.label)
                }
            }
            .padding(4)
            .bojiLiquidGlass(in: Capsule(), interactive: true)
        }
    }

    /// 大数字：按住图表时显示那一天 / 那个月的数，松手回到整期合计。
    private var headline: some View {
        let selected = scrubbed.flatMap { date in points.first { ClubDates.calendar.isDate($0.date, inSameDayAs: date) } }
        return VStack(alignment: .leading, spacing: 6) {
            Text(selected.map { scope in timeScope == .year || range.dates.count > 45 ? ClubDates.label(scope.date, format: "yyyy年M月") : ClubDates.label(scope.date, format: "M月d日 EEEE") } ?? range.label)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(BojiColor.textSecondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(format(selected?.value ?? total(for: metric, in: summary), metric))
                    .font(.system(size: 40, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(BojiColor.textPrimary)
                    .contentTransition(.numericText())
                Text(metric.unit)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(BojiColor.textSecondary)
            }
            Text(selected == nil ? (comparisonLine ?? " ") : " ")
                .font(.system(size: 15))
                .foregroundStyle(BojiColor.textSecondary)
            Picker("指标", selection: $metric) {
                ForEach(BojiTrainingPeriodSummary.TrendMetric.allCases) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .padding(.top, 6)
            .bojiOnChange(of: metric) { _, _ in BojiHaptics.selection(); scrubbed = nil }
        }
        .animation(.snappy(duration: 0.2), value: metric)
    }

    private var chartSection: some View {
        let data = points
        let peak = max(1, data.map(\.value).max() ?? 1)
        return Chart(data) { point in
            BarMark(
                x: .value("日期", point.date, unit: timeScope == .year || range.dates.count > 45 ? .month : .day),
                y: .value(metric.rawValue, point.value)
            )
            .cornerRadius(3)
            .foregroundStyle(scrubbed.map { ClubDates.calendar.isDate($0, equalTo: point.date, toGranularity: timeScope == .year || range.dates.count > 45 ? .month : .day) } ?? true
                             ? BojiColor.timerAccent : BojiColor.timerAccent.opacity(0.25))
        }
        .chartYScale(domain: 0...(peak * 1.15))
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                AxisGridLine().foregroundStyle(BojiColor.divider)
                AxisValueLabel().font(.system(size: 11)).foregroundStyle(BojiColor.textTertiary)
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 7)) { _ in
                AxisValueLabel(format: timeScope == .year || range.dates.count > 45 ? .dateTime.month(.defaultDigits) : .dateTime.day())
                    .font(.system(size: 11))
                    .foregroundStyle(BojiColor.textTertiary)
            }
        }
        .bojiChartSelection(value: $scrubbed)
        .frame(height: 180)
        .bojiOnChange(of: scrubbed) { old, new in if new != nil && old == nil { BojiHaptics.tick() } }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(BojiColor.textPrimary)
    }

    @ViewBuilder
    private var muscleSection: some View {
        if !summary.muscles.isEmpty {
            let sets = Dictionary(summary.muscles.map { ($0.muscle, $0.sets) }, uniquingKeysWith: +)
            let top = summary.muscles.sorted { $0.sets > $1.sets }.prefix(3)
            VStack(alignment: .leading, spacing: 12) {
                sectionTitle("练到的肌群")
                HStack(alignment: .center, spacing: 20) {
                    B180MuscleHeatMap(sets: sets, tint: BojiColor.timerAccent, showsBack: true, animated: false)
                        .frame(width: 150, height: 150)
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(Array(top), id: \.muscle) { item in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.muscle)
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(BojiColor.textSecondary)
                                HStack(alignment: .firstTextBaseline, spacing: 2) {
                                    Text("\(item.sets)").font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
                                    Text("组").font(.system(size: 13)).foregroundStyle(BojiColor.textSecondary)
                                }
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(16)
                .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
        }
    }

    @ViewBuilder
    private var topExercisesSection: some View {
        let top = summary.exercises.sorted { $0.sets != $1.sets ? $0.sets > $1.sets : $0.volumeKG > $1.volumeKG }.prefix(5)
        if !top.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                sectionTitle("练得最多")
                VStack(spacing: 0) {
                    ForEach(Array(top.enumerated()), id: \.element.id) { index, ex in
                        HStack(spacing: 12) {
                            Text("\(index + 1)")
                                .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                                .foregroundStyle(BojiColor.textTertiary)
                                .frame(width: 16)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(ex.name).font(.system(size: 15, weight: .medium)).foregroundStyle(BojiColor.textPrimary).lineLimit(1)
                                Text("\(ex.sets) 组").font(.system(size: 13)).foregroundStyle(BojiColor.textSecondary)
                            }
                            Spacer(minLength: 8)
                            if ex.bestWeight > 0 {
                                HStack(alignment: .firstTextBaseline, spacing: 2) {
                                    Text(ex.bestWeight.formatted(.number.precision(.fractionLength(0...1))))
                                        .font(.system(size: 17, weight: .semibold, design: .rounded).monospacedDigit())
                                    Text("kg").font(.system(size: 11)).foregroundStyle(BojiColor.textSecondary)
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 56)
                        if index < top.count - 1 {
                            Rectangle().fill(BojiColor.divider).frame(height: 0.5).padding(.leading, 44)
                        }
                    }
                }
                .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
        }
    }

    @ViewBuilder
    private var newRecordsSection: some View {
        let records = summary.exercises.filter(\.isAllTimePR)
        if !records.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                sectionTitle("新纪录")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(records) { ex in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(ex.name).font(.system(size: 13, weight: .medium)).foregroundStyle(BojiColor.textSecondary).lineLimit(1)
                                HStack(alignment: .firstTextBaseline, spacing: 2) {
                                    Text(ex.bestWeight.formatted(.number.precision(.fractionLength(0...1))))
                                        .font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
                                    Text("kg").font(.system(size: 13)).foregroundStyle(BojiColor.textSecondary)
                                }
                            }
                            .padding(14)
                            .frame(width: 140, alignment: .leading)
                            .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                    }
                }
                .bojiMargins(.horizontal, 0)
            }
        }
    }

    @ViewBuilder
    private var dailySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                sectionTitle("每天")
                Spacer()
                if !detailedExercises.isEmpty {
                    NavigationLink {
                        ScrollView {
                            VStack(spacing: 12) { perSetBreakdownSection }
                                .padding(16)
                        }
                        .background(Color.appBackground.ignoresSafeArea())
                        .navigationTitle("每一组")
                        .navigationBarTitleDisplayMode(.inline)
                    } label: {
                        HStack(spacing: 2) {
                            Text("每一组")
                            Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold))
                        }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(BojiColor.textSecondary)
                    }
                }
            }
            if dailySessions.isEmpty {
                Text("这段时间还没有练过")
                    .font(.system(size: 15))
                    .foregroundStyle(BojiColor.textSecondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(dailySessions) { item in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(ClubDates.date(fromKey: item.dateKey).map { ClubDates.label($0, format: "M月d日 EEEE") } ?? item.dateKey)
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(BojiColor.textPrimary)
                                Text(dayLine(item))
                                    .font(.system(size: 13))
                                    .foregroundStyle(BojiColor.textSecondary)
                            }
                            Spacer()
                            HStack(alignment: .firstTextBaseline, spacing: 2) {
                                Text("\(Int(item.volumeKG.rounded()))")
                                    .font(.system(size: 17, weight: .semibold, design: .rounded).monospacedDigit())
                                Text("kg").font(.system(size: 11)).foregroundStyle(BojiColor.textSecondary)
                            }
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 56)
                        if item.id != dailySessions.last?.id {
                            Rectangle().fill(BojiColor.divider).frame(height: 0.5).padding(.leading, 16)
                        }
                    }
                }
                .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
        }
    }

    private func dayLine(_ item: DailySessionRecord) -> String {
        var parts = ["\(item.completedSets) 组"]
        if item.durationMinutes > 0 { parts.append("\(item.durationMinutes) 分钟") }
        if item.sessionsCount > 1 { parts.append("\(item.sessionsCount) 场") }
        return parts.joined(separator: "，")
    }

    @ViewBuilder
    private var perSetBreakdownSection: some View {
        if detailedExercises.isEmpty {
            BojiSolidCard {
                Text("这段时间还没有记录")
                    .font(.caption)
                    .foregroundStyle(BojiColor.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            ForEach(detailedExercises) { item in
                BojiSolidCard {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.exercise.displayName)
                                    .font(.subheadline.weight(.bold))
                                Text((ClubDates.date(fromKey: item.dateKey).map { ClubDates.label($0, format: "M月d日") } ?? item.dateKey) + "，\(item.completedSets.count) 组")
                                    .font(.caption2)
                                    .foregroundStyle(BojiColor.textSecondary)
                            }
                            Spacer()
                            if item.volumeKG > 0 {
                                Text("\(Int(item.volumeKG.rounded())) kg")
                                    .font(.caption.weight(.bold).monospacedDigit())
                                    .foregroundStyle(BojiColor.emerald)
                            }
                        }
                        Divider()
                        ForEach(Array(item.completedSets.enumerated()), id: \.element.id) { idx, set in
                            let kind = set.setKind ?? .working
                            let metricText: String = {
                                if item.exercise.isCardioExercise {
                                    return set.cardioSummaryLabel.isEmpty ? "已完成" : set.cardioSummaryLabel
                                }
                                return item.exercise.formattedSetLine(set)
                            }()
                            HStack(spacing: 10) {
                                HStack(spacing: 3) {
                                    if kind != .working {
                                        Text(kind.letter)
                                            .font(.caption2.weight(.bold))
                                            .foregroundStyle(kind.tint)
                                    }
                                    Text(kind == .working ? "第 \(idx + 1) 组" : kind.title)
                                        .font(.caption.weight(.bold).monospacedDigit())
                                        .foregroundStyle(kind == .working ? BojiColor.textSecondary : kind.tint)
                                }
                                .frame(width: 62, alignment: .leading)
                                Text(metricText)
                                    .font(.subheadline.weight(.semibold).monospacedDigit())
                                Spacer()
                                let setVol = item.exercise.setVolume(set)
                                if !item.exercise.isCardioExercise && (setVol > 0 || (kind == .warmup && set.weight > 0)) {
                                    Text(kind == .warmup ? "不计容量" : "\(Int(setVol.rounded())) kg")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(BojiColor.textSecondary)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
            }
        }
    }

}

struct BojiTrainingTrendSheet: View {
    let range: BojiTimeScope.DateRange
    let timeScope: BojiTimeScope
    let accent: Color
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var health: HealthDataService
    @Environment(\.dismiss) private var dismiss
    @State private var metric: BojiTrainingPeriodSummary.TrendMetric = .volume

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                BojiGlassCard {
                    HStack(spacing: 8) {
                        Text("\(timeScope.rawValue)训练趋势")
                            .font(.headline.weight(.semibold))
                        Spacer()
                        HStack(spacing: 4) {
                            ForEach(BojiTrainingPeriodSummary.TrendMetric.allCases) { m in
                                let on = metric == m
                                Button {
                                    withAnimation(BojiMotion.smoothSpring()) { metric = m }
                                    BojiHaptics.selection()
                                } label: {
                                    Text(m.rawValue)
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .foregroundStyle(on ? BojiColor.invertedInk : BojiColor.textSecondary)
                                        .background(on ? BojiColor.inkPrimary : Color.clear, in: Capsule())
                                }
                                .buttonStyle(.bojiTap)
                            }
                        }
                        .padding(2)
                        .background(BojiColor.inputSurface, in: Capsule())
                    }

                    BojiScrubbableBarChart(
                        points: BojiTrainingPeriodSummary.series(state: store.state, scope: timeScope, range: range, metric: metric),
                        unit: metric.unit,
                        accent: accent,
                        height: 180
                    )
                }
            }
            .padding(16)
        }
        .background(Color.appBackground.ignoresSafeArea())
        .navigationTitle("训练趋势")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                SheetOnlyDismissButton()
            }
        }
    }
}

/// v11 #18：肌群分布完整详情页——周期切换、大图肌群热力图、推拉/上下肢均衡分析、全量部位排名及展开查看对应动作。
struct BojiTrainingMuscleSheet: View {
    let summary: BojiTrainingPeriodSummary
    var activeRange: BojiTimeScope.DateRange? = nil
    var anchorDate: Date = Date()
    let chartAccent: Color
    @EnvironmentObject private var store: AppStore
    @Environment(\.bojiTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    private enum MuscleWindow: String, CaseIterable, Identifiable {
        case current = "当前周期"
        case month = "近 30 天"
        case all = "全部历史"
        var id: String { rawValue }
    }

    @State private var window: MuscleWindow = .current
    @State private var expandedMuscle: String? = nil

    private var effectiveRange: BojiTimeScope.DateRange {
        let cal = ClubDates.calendar
        let end = cal.startOfDay(for: anchorDate)
        switch window {
        case .current:
            return activeRange ?? BojiTimeScope.week.resolve(anchor: end, customStart: end, customEnd: end)
        case .month:
            let start = cal.date(byAdding: .day, value: -29, to: end) ?? end
            return BojiTimeScope.custom.resolve(anchor: end, customStart: start, customEnd: end)
        case .all:
            let earliest = store.derived.earliestDayKey.flatMap(ClubDates.date(fromKey:)) ?? (cal.date(byAdding: .day, value: -364, to: end) ?? end)
            return BojiTimeScope.custom.resolve(anchor: end, customStart: min(earliest, end), customEnd: end)
        }
    }

    private var effectiveSummary: BojiTrainingPeriodSummary {
        switch window {
        case .current: return summary
        case .month, .all: return BojiTrainingPeriodSummary.compute(state: store.state, range: effectiveRange)
        }
    }

    private var pushPullCounts: (push: Int, pull: Int) {
        var push = 0, pull = 0
        for item in effectiveSummary.muscles {
            let m = item.muscle
            if m.contains("胸") || m.contains("肩") || m.contains("三头") { push += item.sets }
            else if m.contains("背") || m.contains("二头") || m.contains("斜方") { pull += item.sets }
        }
        return (push, pull)
    }

    private var upperLowerCounts: (upper: Int, lower: Int) {
        var upper = 0, lower = 0
        for item in effectiveSummary.muscles {
            let m = item.muscle
            if m.contains("腿") || m.contains("臀") || m.contains("股") || m.contains("小腿") { lower += item.sets }
            else if m.contains("胸") || m.contains("背") || m.contains("肩") || m.contains("臂") || m.contains("二头") || m.contains("三头") { upper += item.sets }
        }
        return (upper, lower)
    }

    private var balanceNote: String {
        let pp = pushPullCounts
        let ul = upperLowerCounts
        if pp.push + pp.pull >= 4 {
            let pushRatio = Double(pp.push) / Double(pp.push + pp.pull)
            if pushRatio > 0.65 { return "近期推类动作偏多，建议补充划船或下拉类背部动作平衡肩关节。" }
            if pushRatio < 0.35 { return "近期拉类动作偏多，可适当增加卧推或推举保持推拉均衡。" }
        }
        if ul.upper + ul.lower >= 6 {
            let lowerRatio = Double(ul.lower) / Double(ul.upper + ul.lower)
            if lowerRatio < 0.22 { return "下肢训练组数偏少，每周安排 1–2 次蹲/髋铰链能提升整体代谢与力量底座。" }
        }
        return "推拉与上下肢分布整体较均衡，保持循序渐进即可。"
    }

    var body: some View {
        let current = effectiveSummary
        let totalSets = max(1, current.muscles.reduce(0) { $0 + $1.sets })
        let maxSets = current.muscles.map(\.sets).max() ?? 1

        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                Picker("时间范围", selection: $window) {
                    ForEach(MuscleWindow.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .bojiOnChange(of: window) { _, _ in BojiHaptics.selection() }

                if current.muscles.isEmpty {
                    BojiCard(padding: 24) {
                        VStack(spacing: 8) {
                            Image(systemName: "figure.strengthtraining.traditional")
                                .font(.system(size: 28))
                                .foregroundStyle(BojiColor.textTertiary)
                            Text("该范围内暂无力量肌群记录")
                                .font(.headline)
                                .foregroundStyle(BojiColor.textPrimary)
                            Text("可切换「近 30 天」或「全部历史」查看累计肌群分布。")
                                .font(.footnote)
                                .foregroundStyle(BojiColor.textSecondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                    }
                } else {
                    // 1. 大图肌群热力图 + 核心摘要
                    BojiCard(padding: 18) {
                        VStack(alignment: .leading, spacing: 14) {
                            HStack {
                                Text("全身肌群热力图")
                                    .font(.headline)
                                    .foregroundStyle(BojiColor.textPrimary)
                                Spacer()
                                Text(effectiveRange.label)
                                    .font(.caption)
                                    .foregroundStyle(BojiColor.textSecondary)
                            }
                            B180MuscleHeatMap(
                                sets: Dictionary(current.muscles.map { ($0.muscle, $0.sets) }, uniquingKeysWith: +),
                                tint: chartAccent,
                                showsBack: true
                            )
                            .frame(height: 220)

                            Divider().overlay(BojiColor.divider)

                            HStack(spacing: 10) {
                                muscleStatBox(label: "力量正式组", value: "\(current.muscles.reduce(0) { $0 + $1.sets })", unit: "组")
                                muscleStatBox(label: "覆盖部位", value: "\(current.muscles.count)", unit: "个")
                                muscleStatBox(label: "总训练容量", value: "\(Int(current.totalVolumeKG.rounded()))", unit: "kg")
                            }
                        }
                    }

                    // 2. 推拉 & 上下肢均衡度
                    let pp = pushPullCounts
                    let ul = upperLowerCounts
                    if pp.push + pp.pull > 0 || ul.upper + ul.lower > 0 {
                        BojiCard(padding: 18) {
                            VStack(alignment: .leading, spacing: 12) {
                                Text("结构均衡度")
                                    .font(.headline)
                                    .foregroundStyle(BojiColor.textPrimary)
                                if pp.push + pp.pull > 0 {
                                    balanceDualBar(leftTitle: "推（胸/肩/三头）", leftValue: pp.push, rightTitle: "拉（背/二头）", rightValue: pp.pull)
                                }
                                if ul.upper + ul.lower > 0 {
                                    balanceDualBar(leftTitle: "上肢", leftValue: ul.upper, rightTitle: "下肢", rightValue: ul.lower)
                                }
                                Text(balanceNote)
                                    .font(.footnote)
                                    .foregroundStyle(BojiColor.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }

                    // 3. 全部位明细与动作下钻
                    BojiSectionLabel(title: "部位明细  点部位查看训练动作")
                    BojiCard(padding: 0) {
                        VStack(spacing: 0) {
                            ForEach(Array(current.muscles.enumerated()), id: \.element.id) { idx, item in
                                let pct = Int((Double(item.sets) / Double(totalSets) * 100).rounded())
                                let ratio = CGFloat(item.sets) / CGFloat(max(1, maxSets))
                                let isExpanded = expandedMuscle == item.muscle
                                let related = current.exercises.filter { $0.muscle == item.muscle }

                                VStack(spacing: 0) {
                                    Button {
                                        BojiHaptics.selection()
                                        withAnimation(.snappy(duration: 0.24)) {
                                            expandedMuscle = isExpanded ? nil : item.muscle
                                        }
                                    } label: {
                                        VStack(alignment: .leading, spacing: 8) {
                                            HStack(spacing: 8) {
                                                if let glyph = BojiMuscleGlyph.of(item.muscle) {
                                                    BojiGlyphPrint(glyph: glyph, color: chartAccent)
                                                        .frame(width: 16, height: 16)
                                                        .frame(width: 28, height: 28)
                                                        .background(BojiColor.subtleSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                                }
                                                Text(item.muscle)
                                                    .font(.body.weight(.semibold))
                                                    .foregroundStyle(BojiColor.textPrimary)
                                                Text("\(pct)%")
                                                    .font(.caption.weight(.semibold).monospacedDigit())
                                                    .foregroundStyle(BojiColor.textSecondary)
                                                    .padding(.horizontal, 7)
                                                    .padding(.vertical, 2)
                                                    .background(BojiColor.subtleSurface, in: Capsule())
                                                Spacer()
                                                Text("\(item.sets) 组")
                                                    .font(.subheadline.weight(.semibold).monospacedDigit())
                                                    .foregroundStyle(BojiColor.textPrimary)
                                                if item.volumeKG > 0 {
                                                    Text("\(Int(item.volumeKG.rounded())) kg")
                                                        .font(.caption.monospacedDigit())
                                                        .foregroundStyle(BojiColor.textSecondary)
                                                }
                                                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                                    .font(.system(size: 11, weight: .semibold))
                                                    .foregroundStyle(BojiColor.textTertiary)
                                            }
                                            GeometryReader { geo in
                                                ZStack(alignment: .leading) {
                                                    Capsule().fill(BojiColor.subtleSurface)
                                                    Capsule()
                                                        .fill(chartAccent)
                                                        .frame(width: max(8, geo.size.width * ratio))
                                                }
                                            }
                                            .frame(height: 6)
                                        }
                                        .padding(.horizontal, 16)
                                        .padding(.vertical, 13)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)

                                    if isExpanded && !related.isEmpty {
                                        VStack(spacing: 0) {
                                            ForEach(related) { ex in
                                                NavigationLink {
                                                    BojiExercisePerformanceSheet(performance: ex, scopeLabel: effectiveRange.label)
                                                        .clubPushDestination132()
                                                        .toolbar(.hidden, for: .tabBar)
                                                } label: {
                                                    HStack(spacing: 8) {
                                                        Text(ex.name)
                                                            .font(.subheadline)
                                                            .foregroundStyle(BojiColor.textPrimary)
                                                            .lineLimit(1)
                                                        Spacer()
                                                        Text(ex.bestWeight > 0
                                                             ? "\(ex.sets)组  最佳 \(ex.bestWeight.formatted(.number.precision(.fractionLength(0...1)))) kg"
                                                             : "\(ex.sets)组  \(ex.reps)次")
                                                            .font(.caption.monospacedDigit())
                                                            .foregroundStyle(BojiColor.textSecondary)
                                                        Image(systemName: "chevron.right")
                                                            .font(.system(size: 11, weight: .semibold))
                                                            .foregroundStyle(BojiColor.textTertiary)
                                                    }
                                                    .padding(.horizontal, 16)
                                                    .padding(.vertical, 10)
                                                    .background(BojiColor.subtleSurface.opacity(0.6))
                                                }
                                                .buttonStyle(.plain)
                                            }
                                        }
                                    }
                                }
                                if idx < current.muscles.count - 1 {
                                    Divider().overlay(BojiColor.divider).padding(.leading, 16)
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, BojiDS3.Space.page)
            .padding(.top, 10)
            .padding(.bottom, 40)
        }
        .background(Color.appBackground.ignoresSafeArea())
        .navigationTitle("肌群分布")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                SheetOnlyDismissButton()
            }
        }
    }

    private func muscleStatBox(label: String, value: String, unit: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption2).foregroundStyle(BojiColor.textTertiary)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value).font(.system(size: 17, weight: .bold, design: .rounded).monospacedDigit()).foregroundStyle(BojiColor.textPrimary)
                Text(unit).font(.caption2).foregroundStyle(BojiColor.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(BojiColor.subtleSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func balanceDualBar(leftTitle: String, leftValue: Int, rightTitle: String, rightValue: Int) -> some View {
        let total = max(1, leftValue + rightValue)
        let leftRatio = CGFloat(leftValue) / CGFloat(total)
        let leftPct = Int((Double(leftValue) / Double(total) * 100).rounded())
        let rightPct = 100 - leftPct
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("\(leftTitle) \(leftPct)%（\(leftValue)组）")
                    .font(.caption.weight(.medium).monospacedDigit())
                    .foregroundStyle(BojiColor.textPrimary)
                Spacer()
                Text("\(rightTitle) \(rightPct)%（\(rightValue)组）")
                    .font(.caption.weight(.medium).monospacedDigit())
                    .foregroundStyle(BojiColor.textSecondary)
            }
            GeometryReader { geo in
                HStack(spacing: 3) {
                    Capsule()
                        .fill(chartAccent)
                        .frame(width: max(6, (geo.size.width - 3) * leftRatio))
                    Capsule()
                        .fill(BojiColor.textPrimary.opacity(0.22))
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 7)
        }
    }
}

/// v11 #15：动作进步完整页——支持时间范围切换、动作搜索、肌群分类筛选、仅看 PR 筛选与多维排序。
struct BojiTrainingPRSheet: View {
    let summary: BojiTrainingPeriodSummary
    let activeRange: BojiTimeScope.DateRange
    var anchorDate: Date = Date()
    var onInspect: ((BojiTrainingPeriodSummary.ExercisePerformance) -> Void)? = nil
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    private enum ScopeOption: String, CaseIterable, Identifiable {
        case current = "当前周期"
        case month = "近 30 天"
        case all = "全部历史"
        var id: String { rawValue }
    }

    private enum SortOption: String, CaseIterable, Identifiable {
        case volume = "按总容量"
        case weight = "按最大重量"
        case sets = "按训练组数"
        case recent = "最近训练"
        case prFirst = "PR 优先"
        var id: String { rawValue }
    }

    @State private var scopeOption: ScopeOption
    @State private var searchText = ""
    @State private var selectedMuscle: String? = nil
    @State private var onlyPR = false
    @State private var sortOption: SortOption = .volume

    init(
        summary: BojiTrainingPeriodSummary,
        activeRange: BojiTimeScope.DateRange,
        anchorDate: Date = Date(),
        onInspect: ((BojiTrainingPeriodSummary.ExercisePerformance) -> Void)? = nil
    ) {
        self.summary = summary
        self.activeRange = activeRange
        self.anchorDate = anchorDate
        self.onInspect = onInspect
        // v11 #15：从「单日」入口点进「动作进步」时，默认切到「近 30 天」以便直接看到多日对比曲线。
        _scopeOption = State(initialValue: activeRange.keys.count <= 1 ? .month : .current)
    }

    private var hairline: Color { Color(uiColor: .separator) }
    private var hairlineHeight: CGFloat { 1 / UIScreen.main.scale }

    private var effectiveRange: BojiTimeScope.DateRange {
        let cal = ClubDates.calendar
        let end = cal.startOfDay(for: anchorDate)
        switch scopeOption {
        case .current: return activeRange
        case .month:
            let start = cal.date(byAdding: .day, value: -29, to: end) ?? end
            return BojiTimeScope.custom.resolve(anchor: end, customStart: start, customEnd: end)
        case .all:
            let earliest = store.derived.earliestDayKey.flatMap(ClubDates.date(fromKey:)) ?? (cal.date(byAdding: .day, value: -364, to: end) ?? end)
            return BojiTimeScope.custom.resolve(anchor: end, customStart: min(earliest, end), customEnd: end)
        }
    }

    private var effectiveSummary: BojiTrainingPeriodSummary {
        switch scopeOption {
        case .current: return summary
        case .month, .all: return BojiTrainingPeriodSummary.compute(state: store.state, range: effectiveRange)
        }
    }

    private var availableMuscles: [String] {
        var seen = Set<String>()
        var ordered: [String] = []
        for ex in effectiveSummary.exercises {
            if !ex.muscle.isEmpty && seen.insert(ex.muscle).inserted {
                ordered.append(ex.muscle)
            }
        }
        return ordered
    }

    private var filteredExercises: [BojiTrainingPeriodSummary.ExercisePerformance] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let base = effectiveSummary.exercises.filter { ex in
            if let m = selectedMuscle, ex.muscle != m { return false }
            if onlyPR && !ex.isAllTimePR { return false }
            if !q.isEmpty {
                return ex.name.lowercased().contains(q) || ex.muscle.lowercased().contains(q)
            }
            return true
        }
        switch sortOption {
        case .volume:
            return base.sorted { $0.volumeKG == $1.volumeKG ? $0.sets > $1.sets : $0.volumeKG > $1.volumeKG }
        case .weight:
            return base.sorted { $0.bestWeight == $1.bestWeight ? $0.maxSetReps > $1.maxSetReps : $0.bestWeight > $1.bestWeight }
        case .sets:
            return base.sorted { $0.sets == $1.sets ? $0.reps > $1.reps : $0.sets > $1.sets }
        case .recent:
            return base.sorted {
                let da = $0.history.first?.date ?? .distantPast
                let db = $1.history.first?.date ?? .distantPast
                return da == db ? $0.volumeKG > $1.volumeKG : da > db
            }
        case .prFirst:
            return base.sorted {
                if $0.isAllTimePR != $1.isAllTimePR { return $0.isAllTimePR }
                return $0.volumeKG == $1.volumeKG ? $0.bestWeight > $1.bestWeight : $0.volumeKG > $1.volumeKG
            }
        }
    }

    var body: some View {
        let list = filteredExercises
        let prTotal = effectiveSummary.exercises.filter(\.isAllTimePR).count

        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 12) {
                // 1. 时间维度切换
                Picker("时间范围", selection: $scopeOption) {
                    ForEach(ScopeOption.allCases) { opt in
                        Text(opt.rawValue).tag(opt)
                    }
                }
                .pickerStyle(.segmented)
                .bojiOnChange(of: scopeOption) { _, _ in
                    BojiHaptics.selection()
                    if let m = selectedMuscle, !availableMuscles.contains(m) { selectedMuscle = nil }
                }

                // 2. 搜索栏
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(BojiColor.textTertiary)
                    TextField("搜索动作名称或部位", text: $searchText)
                        .font(.subheadline)
                        .foregroundStyle(BojiColor.textPrimary)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if !searchText.isEmpty {
                        Button {
                            searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 15))
                                .foregroundStyle(BojiColor.textTertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(BojiColor.subtleSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                // 3. 部位分类与 PR 筛选胶囊
                if !availableMuscles.isEmpty || prTotal > 0 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            filterPill("全部", active: selectedMuscle == nil && !onlyPR) {
                                selectedMuscle = nil
                                onlyPR = false
                            }
                            if prTotal > 0 {
                                filterPill("仅看 PR (\(prTotal))", active: onlyPR, accent: BojiSemantic.success) {
                                    onlyPR.toggle()
                                }
                            }
                            ForEach(availableMuscles, id: \.self) { muscle in
                                filterPill(muscle, active: selectedMuscle == muscle) {
                                    selectedMuscle = (selectedMuscle == muscle) ? nil : muscle
                                }
                            }
                        }
                    }
                }

                // 4. 列表计数与排序菜单
                HStack {
                    BojiSectionLabel(title: "\(effectiveRange.label)  \(list.count) 个动作")
                    Spacer()
                    Menu {
                        ForEach(SortOption.allCases) { opt in
                            Button {
                                BojiHaptics.selection()
                                sortOption = opt
                            } label: {
                                if sortOption == opt {
                                    Label(opt.rawValue, systemImage: "checkmark")
                                } else {
                                    Text(opt.rawValue)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.up.arrow.down")
                                .font(.system(size: 11, weight: .semibold))
                            Text(sortOption.rawValue)
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(BojiColor.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(BojiColor.subtleSurface, in: Capsule())
                    }
                }

                // 5. 动作列表 / 空态
                if list.isEmpty {
                    BojiCard(padding: 24) {
                        VStack(spacing: 8) {
                            Image(systemName: "dumbbell")
                                .font(.system(size: 28, weight: .regular))
                                .foregroundStyle(BojiColor.textTertiary)
                            Text(effectiveSummary.exercises.isEmpty ? "暂无动作进步记录" : "没有符合筛选条件的动作")
                                .font(.headline)
                                .foregroundStyle(BojiColor.textPrimary)
                            Text(effectiveSummary.exercises.isEmpty
                                 ? "完成力量或徒手训练后，这里会汇总所有动作的最佳表现与进步曲线。"
                                 : "试试清空搜索关键词、切回「全部」部位，或切换更长的时间范围。")
                                .font(.footnote)
                                .foregroundStyle(BojiColor.textSecondary)
                                .multilineTextAlignment(.center)
                            if !effectiveSummary.exercises.isEmpty {
                                Button("重置筛选") {
                                    searchText = ""
                                    selectedMuscle = nil
                                    onlyPR = false
                                }
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(BojiColor.actionBlue)
                                .padding(.top, 4)
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                } else {
                    BojiCard(padding: 0) {
                        VStack(spacing: 0) {
                            ForEach(Array(list.enumerated()), id: \.element.id) { idx, ex in
                                NavigationLink {
                                    BojiExercisePerformanceSheet(performance: ex, scopeLabel: effectiveRange.label)
                                        .clubPushDestination132()
                                        .toolbar(.hidden, for: .tabBar)
                                } label: {
                                    HStack(spacing: 12) {
                                        VStack(alignment: .leading, spacing: 4) {
                                            HStack(spacing: 6) {
                                                Text(ex.name)
                                                    .font(.body.weight(.medium))
                                                    .foregroundStyle(BojiColor.textPrimary)
                                                    .lineLimit(1)
                                                Text(ex.muscle)
                                                    .font(.system(size: 11, weight: .medium))
                                                    .foregroundStyle(BojiColor.textSecondary)
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 2)
                                                    .background(BojiColor.subtleSurface, in: Capsule())
                                                    .fixedSize()
                                                if ex.isAllTimePR {
                                                    Text("PR")
                                                        .font(.system(size: 11, weight: .bold))
                                                        .foregroundStyle(BojiSemantic.success)
                                                        .padding(.horizontal, 6)
                                                        .padding(.vertical, 2)
                                                        .background(BojiSemantic.success.opacity(0.12), in: Capsule())
                                                        .fixedSize()
                                                }
                                            }
                                            Text(ex.volumeKG > 0
                                                 ? "\(ex.sets) 组  \(ex.reps) 次  容量 \(Int(ex.volumeKG.rounded())) kg"
                                                 : "\(ex.sets) 组  \(ex.reps) 次  自重")
                                                .font(.footnote.monospacedDigit())
                                                .foregroundStyle(BojiColor.textSecondary)
                                        }
                                        Spacer(minLength: 8)
                                        if ex.bestWeight > 0 {
                                            Text(ex.isAssisted
                                                 ? "辅助 \(ex.bestWeight.formatted(.number.precision(.fractionLength(0...1)))) kg"
                                                 : "\(ex.bestWeight.formatted(.number.precision(.fractionLength(0...1)))) kg")
                                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                                .foregroundStyle(BojiColor.textPrimary)
                                        } else if ex.maxSetReps > 0 || ex.reps > 0 {
                                            Text("\(max(ex.maxSetReps, ex.reps)) 次")
                                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                                .foregroundStyle(BojiColor.textPrimary)
                                        }
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(BojiColor.textTertiary)
                                    }
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 13)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                if idx < list.count - 1 {
                                    Rectangle()
                                        .fill(hairline)
                                        .frame(height: hairlineHeight)
                                        .padding(.leading, 16)
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, BojiDS3.Space.page)
            .padding(.top, 10)
            .padding(.bottom, 40)
        }
        .background(Color.appBackground.ignoresSafeArea())
        .navigationTitle("动作进步")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                SheetOnlyDismissButton()
            }
        }
    }

    private func filterPill(_ title: String, active: Bool, accent: Color? = nil, action: @escaping () -> Void) -> some View {
        Button {
            BojiHaptics.selection()
            withAnimation(.snappy(duration: 0.2)) { action() }
        } label: {
            Text(title)
                .font(.system(size: 13, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? (accent != nil ? BojiColor.prOnAccent : BojiColor.invertedInk) : BojiColor.textPrimary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    active ? (accent ?? BojiColor.inkPrimary) : BojiColor.subtleSurface,
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
    }
}

struct BojiDietCaloriesSheet: View {
    let dayLog: DayLog
    let target: NutritionTarget
    let timeScope: BojiTimeScope
    let summary: BojiDietPeriodSummary
    var selectedDate: Date = Date()
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var health: HealthDataService
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let ledger = BojiEnergyLedgerEngine.ledger(store: store, health: health, target: target, date: selectedDate)
        let budget = timeScope == .day ? Int(ledger.budget.rounded()) : Int(target.targetCaloriesMid.rounded())
        let intake = timeScope == .day ? Int(ledger.intake.rounded()) : summary.avgCalories
        let rem = budget - intake
        ScrollView {
            VStack(spacing: 16) {
                BojiCard(padding: BojiDS3.Space.card) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(timeScope == .day ? "今日热量预算" : "日均热量执行")
                            .font(.headline)
                        Text("已摄入 \(intake.formatted()) / 预算 \(budget.formatted()) kcal")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(BojiColor.textSecondary)
                        Text(rem >= 0 ? "还可摄入 \(rem.formatted()) kcal" : "已超出 \(abs(rem).formatted()) kcal")
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(rem >= 0 ? BojiColor.textSecondary : BojiSemantic.warning)
                    }
                }
            }
            .padding(BojiDS3.Space.page)
        }
        .background(Color.appBackground.ignoresSafeArea())
        .navigationTitle("热量明细")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                SheetOnlyDismissButton()
            }
        }
    }
}

struct BojiDietMacrosSheet: View {
    let dayLog: DayLog
    let target: NutritionTarget
    let timeScope: BojiTimeScope
    let summary: BojiDietPeriodSummary
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                let macroP = timeScope == .day ? dayLog.protein : summary.avgProtein
                let macroC = timeScope == .day ? dayLog.carbs : summary.avgCarbs
                let macroF = timeScope == .day ? dayLog.fat : summary.avgFat
                let macroKcal = max(0, macroP * 4 + macroC * 4 + macroF * 9)

                BojiGlassCard {
                    Text("供能比例")
                        .font(.headline.weight(.semibold))

                    let macroSlices: [BojiDonutSlice] = [
                        BojiDonutSlice(title: "蛋白质", value: macroP * 4, tint: BojiColor.macroProtein, subtitle: "\(Int(macroP.rounded()))g"),
                        BojiDonutSlice(title: "碳水化合物", value: macroC * 4, tint: BojiColor.macroCarbs, subtitle: "\(Int(macroC.rounded()))g"),
                        BojiDonutSlice(title: "脂肪", value: macroF * 9, tint: BojiColor.macroFat, subtitle: "\(Int(macroF.rounded()))g")
                    ]

                    BojiDonutChart(
                        slices: macroSlices,
                        centerValue: macroKcal > 0 ? "\(Int(macroKcal.rounded()))" : "0",
                        centerLabel: "供能 kcal",
                        size: 140
                    )
                }
            }
            .padding(16)
        }
        .background(Color.appBackground.ignoresSafeArea())
        .navigationTitle("营养素配比明细")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                SheetOnlyDismissButton()
            }
        }
    }
}

struct BojiDietMealsSheet: View {
    let date: Date
    let dayLog: DayLog
    let onEditMeal: (MealNutritionEditRequest) -> Void
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var health: HealthDataService
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 14) {
                ForEach(dayLog.meals) { meal in
                    BojiGlassCard {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(meal.name).font(.subheadline.weight(.semibold))
                                Text("\(Int(meal.calories.rounded())) kcal  蛋 \(Int(meal.protein.rounded()))g / 碳 \(Int(meal.carbs.rounded()))g / 脂 \(Int(meal.fat.rounded()))g")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(BojiColor.textSecondary)
                            }
                            Spacer()
                            Button("编辑") {
                                onEditMeal(MealNutritionEditRequest(date: date, meal: meal))
                            }
                            .font(.caption.weight(.semibold))
                        }
                    }
                }
            }
            .padding(16)
        }
        .background(Color.appBackground.ignoresSafeArea())
        .navigationTitle("今日餐次记录")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                SheetOnlyDismissButton()
            }
        }
    }
}

struct BojiBodyCircumferenceSheet: View {
    private enum MetricTab: String, CaseIterable, Identifiable { case bodyFat = "体脂率", waist = "腰围"; var id: String { rawValue } }
    private enum TrendRange: String, CaseIterable, Identifiable {
        case month = "1月", halfYear = "6个月", year = "1年"
        var id: String { rawValue }
        var days: Int { self == .month ? 30 : (self == .halfYear ? 180 : 365) }
    }
    private struct MeasurePoint: Identifiable {
        let id: String
        let date: Date
        let value: Double
    }

    let date: Date
    /// BUILD196 #1：从哪个入口进来——决定分段控件默认停在哪个 tab。旧调用不传时默认体脂率，不影响已有调用点。
    var focus: BodyMetric = .bodyFat
    /// BUILD196 #1：为 true 时直接进入编辑态并聚焦输入框，不需要再点一次「登记/修改」。
    var startEditing: Bool = false
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var health: HealthDataService
    @Environment(\.dismiss) private var dismiss
    @State private var newFatText: String = ""
    @State private var newWaistText: String = ""
    @State private var isEditing: Bool
    @State private var selectedTab: MetricTab
    @State private var range: TrendRange = .halfYear
    @FocusState private var focusedField: MetricTab?

    init(date: Date, focus: BodyMetric = .bodyFat, startEditing: Bool = false) {
        self.date = date
        self.focus = focus
        self.startEditing = startEditing
        _selectedTab = State(initialValue: focus == .waist ? .waist : .bodyFat)
        _isEditing = State(initialValue: startEditing)
    }

    private var historyPoints: [MeasurePoint] {
        let cal = ClubDates.calendar
        let cutoff = cal.date(byAdding: .day, value: -range.days, to: date) ?? date
        return store.state.days.compactMap { key, log -> MeasurePoint? in
            guard let d = ClubDates.date(fromKey: key), d >= cutoff, d <= date else { return nil }
            let val = selectedTab == .bodyFat ? log.bodyFatEntry?.bodyFatPercentage : log.waistEntry?.waistCircumferenceCM
            guard let val, val > 0 else { return nil }
            return MeasurePoint(id: key, date: d, value: val)
        }.sorted { $0.date < $1.date }
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 16) {
                let log = store.log(for: date)
                BojiGlassCard(radius: 22, padding: 16) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("体脂率与腰围")
                                .font(.headline.weight(.bold))
                                .foregroundStyle(BojiColor.textPrimary)
                            Text(ClubDates.label(date, format: "yyyy年M月d日"))
                                .font(.caption)
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                        Spacer()
                        // BUILD196 #1：文案从「登记 / 修改」改成「记录 / 保存」，少一层「登记是什么意思」的理解成本。
                        Button(isEditing ? "保存" : "记录") {
                            if isEditing {
                                let fatVal = Double(newFatText.replacingOccurrences(of: ",", with: "."))
                                let waistVal = Double(newWaistText.replacingOccurrences(of: ",", with: "."))
                                // BUILD196 #1：只记体脂 / 腰围，不带体重——原来把当天体重一起写进新的一条，
                                // 当天没称重时这条就成了「没有 kg 的最新记录」，把体重顶掉。
                                let finalFat = newFatText.trimmingCharacters(in: .whitespaces).isEmpty ? nil : fatVal
                                let finalWaist = newWaistText.trimmingCharacters(in: .whitespaces).isEmpty ? nil : waistVal
                                if finalFat == nil && finalWaist == nil {
                                    // 两项都没填：什么也不写（空提交在 saveBodyMeasurements 里是「删除」）。
                                } else if store.saveBodyMeasurements(
                                    kilograms: nil,
                                    bodyFatPercentage: finalFat,
                                    waistCircumferenceCM: finalWaist,
                                    on: date
                                ) {
                                    BojiHaptics.success()
                                }
                                focusedField = nil
                            } else {
                                newFatText = log.bodyFatEntry?.bodyFatPercentage.map { String(format: "%.1f", $0) } ?? ""
                                newWaistText = log.waistEntry?.waistCircumferenceCM.map { String(format: "%.1f", $0) } ?? ""
                            }
                            withAnimation(BojiMotion.smoothSpring()) {
                                isEditing.toggle()
                            }
                            if isEditing { focusedField = selectedTab }
                        }
                        .font(.caption.weight(.bold))
                        .foregroundStyle(isEditing ? BojiColor.actionBlue : BojiColor.textPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(isEditing ? BojiColor.actionBlue.opacity(0.14) : BojiColor.subtleSurface, in: Capsule())
                    }

                    if isEditing {
                        VStack(spacing: 10) {
                            HStack {
                                Text("体脂率 (%)")
                                    .font(.subheadline)
                                    .foregroundStyle(BojiColor.textPrimary)
                                Spacer()
                                TextField("例如 18.5", text: $newFatText)
                                    .keyboardType(.decimalPad)
                                    .multilineTextAlignment(.trailing)
                                    .frame(width: 90)
                                    .focused($focusedField, equals: .bodyFat)
                                Text("%")
                                    .font(.subheadline)
                                    .foregroundStyle(BojiColor.textSecondary)
                            }
                            .padding(12)
                            .background(BojiColor.inputSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                            HStack {
                                Text("腰围 (cm)")
                                    .font(.subheadline)
                                    .foregroundStyle(BojiColor.textPrimary)
                                Spacer()
                                TextField("例如 76.5", text: $newWaistText)
                                    .keyboardType(.decimalPad)
                                    .multilineTextAlignment(.trailing)
                                    .frame(width: 90)
                                    .focused($focusedField, equals: .waist)
                                Text("cm")
                                    .font(.subheadline)
                                    .foregroundStyle(BojiColor.textSecondary)
                            }
                            .padding(12)
                            .background(BojiColor.inputSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }

                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                        BojiBentoMetricCell(
                            title: "体脂率",
                            value: log.bodyFatEntry?.bodyFatPercentage.map { $0.formatted(.number.precision(.fractionLength(1))) } ?? "—",
                            unit: log.bodyFatEntry?.bodyFatPercentage != nil ? "%" : ""
                        )
                        BojiBentoMetricCell(
                            title: "腰围",
                            value: log.waistEntry?.waistCircumferenceCM.map { $0.formatted(.number.precision(.fractionLength(1))) } ?? "—",
                            unit: log.waistEntry?.waistCircumferenceCM != nil ? "cm" : ""
                        )
                        BojiBentoMetricCell(
                            title: "体重",
                            value: log.weighIn?.measuredKilograms.map { $0.formatted(.number.precision(.fractionLength(1))) } ?? "—",
                            unit: "kg"
                        )
                        let bmr = NutritionTarget.breakdown(for: store.state.profile).bmr
                        BojiBentoMetricCell(
                            title: "基础代谢 (推算)",
                            value: bmr > 0 ? "\(Int(bmr.rounded()))" : "—",
                            unit: bmr > 0 ? "kcal" : ""
                        )
                    }
                }

                // 趋势折线图卡
                BojiGlassCard(radius: 22, padding: 16) {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Picker("指标", selection: $selectedTab) {
                                ForEach(MetricTab.allCases) { Text($0.rawValue).tag($0) }
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 156)
                            Spacer()
                            HStack(spacing: 4) {
                                ForEach(TrendRange.allCases) { r in
                                    Button(r.rawValue) {
                                        BojiHaptics.selection()
                                        range = r
                                    }
                                    .font(.caption2.weight(range == r ? .bold : .medium))
                                    .foregroundStyle(range == r ? BojiColor.invertedInk : BojiColor.textSecondary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(range == r ? BojiColor.inkPrimary : BojiColor.subtleSurface, in: Capsule())
                                    .buttonStyle(.bojiTap)
                                }
                            }
                        }

                        let points = historyPoints
                        let unit = selectedTab == .bodyFat ? "%" : "cm"
                        let accent = selectedTab == .bodyFat ? BojiColor.actionBlue : BojiColor.emerald

                        if points.isEmpty {
                            VStack(spacing: 8) {
                                Image(systemName: "chart.xyaxis.line")
                                    .font(.title2)
                                    .foregroundStyle(BojiColor.textTertiary)
                                Text("暂无\(selectedTab.rawValue)趋势记录")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(BojiColor.textSecondary)
                                // BUILD196 #1：空状态直接给一个「记录」按钮进编辑态，不必再去卡片顶部找「登记/修改」。
                                Button("记录\(selectedTab.rawValue)") {
                                    BojiHaptics.selection()
                                    newFatText = log.bodyFatEntry?.bodyFatPercentage.map { String(format: "%.1f", $0) } ?? ""
                                    newWaistText = log.waistEntry?.waistCircumferenceCM.map { String(format: "%.1f", $0) } ?? ""
                                    withAnimation(BojiMotion.smoothSpring()) { isEditing = true }
                                    focusedField = selectedTab
                                }
                                .font(.caption.weight(.bold))
                                .foregroundStyle(BojiColor.invertedInk)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7)
                                .background(BojiColor.inkPrimary, in: Capsule())
                                .buttonStyle(.bojiTap)
                            }
                            .frame(maxWidth: .infinity, minHeight: 150)
                        } else {
                            let values = points.map(\.value)
                            let avg = values.reduce(0, +) / Double(values.count)
                            let minV = values.min() ?? 0
                            let maxV = values.max() ?? 0

                            Chart(points) { pt in
                                AreaMark(
                                    x: .value("日期", pt.date),
                                    y: .value(selectedTab.rawValue, pt.value)
                                )
                                .interpolationMethod(.catmullRom)
                                .foregroundStyle(LinearGradient(colors: [accent.opacity(0.22), accent.opacity(0.0)], startPoint: .top, endPoint: .bottom))

                                LineMark(
                                    x: .value("日期", pt.date),
                                    y: .value(selectedTab.rawValue, pt.value)
                                )
                                .interpolationMethod(.catmullRom)
                                .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                                .foregroundStyle(accent)

                                PointMark(
                                    x: .value("日期", pt.date),
                                    y: .value(selectedTab.rawValue, pt.value)
                                )
                                .symbolSize(28)
                                .foregroundStyle(accent)
                            }
                            .chartYScale(domain: max(0, minV - 2)...(maxV + 2))
                            .frame(height: 170)

                            HStack(spacing: 10) { 
                                trendStatBox("平均", value: String(format: "%.1f %@", avg, unit))
                                trendStatBox("最低", value: String(format: "%.1f %@", minV, unit))
                                trendStatBox("最高", value: String(format: "%.1f %@", maxV, unit))
                            }
                        }
                    }
                }

                // 最近记录列表
                if !historyPoints.isEmpty {
                    BojiGlassCard(radius: 22, padding: 16) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("最近\(selectedTab.rawValue)记录")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(BojiColor.textPrimary)
                            ForEach(historyPoints.reversed().prefix(8)) { pt in
                                HStack {
                                    Text(ClubDates.label(pt.date, format: "yyyy年M月d日"))
                                        .font(.caption)
                                        .foregroundStyle(BojiColor.textSecondary)
                                    Spacer()
                                    Text(String(format: "%.1f %@", pt.value, selectedTab == .bodyFat ? "%" : "cm"))
                                        .font(.subheadline.weight(.semibold).monospacedDigit())
                                        .foregroundStyle(BojiColor.textPrimary)
                                }
                                if pt.id != historyPoints.reversed().prefix(8).last?.id {
                                    Divider().overlay(BojiColor.divider)
                                }
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
        .background(Color.appBackground.ignoresSafeArea())
        .navigationTitle("体脂率与腰围")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                SheetOnlyDismissButton()
            }
        }
        .onAppear {
            // BUILD196 #1：从快速入口带 startEditing 进来时，直接进编辑态并聚焦对应输入框，
            // 不需要再点一次「记录」。
            guard startEditing else { return }
            let log = store.log(for: date)
            newFatText = log.bodyFatEntry?.bodyFatPercentage.map { String(format: "%.1f", $0) } ?? ""
            newWaistText = log.waistEntry?.waistCircumferenceCM.map { String(format: "%.1f", $0) } ?? ""
            isEditing = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { focusedField = selectedTab }
        }
    }

    private func trendStatBox(_ label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption2).foregroundStyle(BojiColor.textSecondary)
            Text(value).font(.subheadline.weight(.bold).monospacedDigit()).foregroundStyle(BojiColor.textPrimary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(BojiColor.subtleSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

// MARK: - 记录页苹果健康风详情页（训练负荷 / 步数 / 距离 / 爬楼 / 睡眠 / 心肺适能）

enum BojiHealthMetricDetailKind: String, Identifiable {
    case steps
    case distance
    case flights
    case sleep
    case vo2Max

    var id: String { rawValue }

    var categoryLabel: String {
        switch self {
        case .steps, .distance, .flights: return "活动"
        case .sleep: return "睡眠"
        case .vo2Max: return "心脏"
        }
    }

    var title: String {
        switch self {
        case .steps: return "步数"
        case .distance: return "步行 + 跑步距离"
        case .flights: return "爬楼"
        case .sleep: return "睡眠"
        case .vo2Max: return "心肺适能"
        }
    }

    var unit: String {
        switch self {
        case .steps: return "步"
        case .distance: return "公里"
        case .flights: return "层"
        case .sleep: return "小时"
        case .vo2Max: return "ml/kg/min"
        }
    }

    var barTint: Color {
        switch self {
        case .steps, .distance, .flights:
            return Color(red: 0.92, green: 0.34, blue: 0.16)
        case .sleep:
            return Color(red: 0.28, green: 0.56, blue: 0.94)
        case .vo2Max:
            return Color(red: 0.88, green: 0.20, blue: 0.30)
        }
    }
}

struct BojiTrainingLoadDetailSheet: View {
    let anchorDate: Date
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var health: HealthDataService
    @Environment(\.dismiss) private var dismiss

    enum FilterKind: String, CaseIterable, Identifiable {
        case all = "全部体能训练"
        case strength = "力量训练"
        case running = "跑步"
        case cardio = "有氧"
        var id: String { rawValue }
    }

    private struct DailyLoadPoint: Identifiable {
        let id: String
        let date: Date
        let dailyLoad: Double
        let rolling7Avg: Double
        let stableLow: Double
        let stableHigh: Double
    }

    private struct RecentSessionRow: Identifiable {
        let id: String
        let title: String
        let date: Date
        let durationSeconds: Int
        let estimatedLoad: Int
        let intensityLevel: Int
        let category: FilterKind
        let effortRating: Int?

        var intensityLabel: String {
            switch intensityLevel {
            case 1: return "轻度"
            case 2: return "中等"
            case 3: return "高强度"
            default: return "极限"
            }
        }

        var intensityColor: Color {
            switch intensityLevel {
            case 1: return BojiColor.emerald
            case 2: return Color(red: 0.22, green: 0.54, blue: 0.94)
            case 3: return Color.orange
            default: return Color(red: 0.90, green: 0.27, blue: 0.27)
            }
        }

        var categorySymbol: String {
            switch category {
            case .strength: return "dumbbell.fill"
            case .running: return "figure.run"
            case .cardio: return "figure.mixed.cardio"
            case .all: return "bolt.fill"
            }
        }
    }

    private static func intensityLevelFor(load: Double, kind: FilterKind, rpe: Int?) -> Int {
        if let rpe, (1...10).contains(rpe) {
            switch rpe {
            case 1...3: return 1
            case 4...5: return 2
            case 6...8: return 3
            default: return 4
            }
        }
        switch kind {
        case .strength:
            if load < 45 { return 1 }
            if load < 95 { return 2 }
            if load < 155 { return 3 }
            return 4
        case .running:
            if load < 45 { return 1 }
            if load < 95 { return 2 }
            if load < 160 { return 3 }
            return 4
        case .cardio, .all:
            if load < 35 { return 1 }
            if load < 75 { return 2 }
            if load < 130 { return 3 }
            return 4
        }
    }

    @State private var filter: FilterKind = .all
    @State private var showInfoAlert = false

    private var computed: (points: [DailyLoadPoint], load7: Int, avg28: Int, todayLoad: Int, ratio: Double, recent: [RecentSessionRow]) {
        let cal = ClubDates.calendar
        let anchor = cal.startOfDay(for: anchorDate)
        let owner = store.editingAccountID
        var dayLoads: [(date: Date, key: String, load: Double)] = []
        var recentRows: [RecentSessionRow] = []

        for offset in stride(from: -34, through: 0, by: 1) {
            guard let d = cal.date(byAdding: .day, value: offset, to: anchor) else { continue }
            let k = ClubDates.key(d)
            let log = store.state.days[k]
            var dayLoad = 0.0

            if let day = log {
                let confirmed = day.confirmedTraining
                let t = day.trainingLog
                let sourceExercises = confirmed.completedSets > 0 ? confirmed.exercises : (cal.isDateInToday(d) ? t.exercises : [])
                let completedExercises = sourceExercises.filter { $0.sets.contains(where: \.validCompletion) }
                let strengthEx = completedExercises.filter { !$0.isCardioExercise && !$0.isRunningExercise }
                let runEx = completedExercises.filter { $0.isRunningExercise }
                let cardioEx = completedExercises.filter { $0.isCardioExercise && !$0.isRunningExercise }

                let strengthSets = strengthEx.flatMap(\.sets).filter(\.validCompletion)
                let strengthVol = strengthEx.reduce(0.0) { $0 + $1.totalVolume }
                let strengthLoad = Double(strengthSets.count) * 8.0 + strengthVol / 250.0

                let runMins = runEx.flatMap(\.sets).filter(\.validCompletion).reduce(0.0) { $0 + Double($1.durationSeconds ?? 0) / 60.0 }
                let runLoad = runMins * 3.5

                let cardioMins = cardioEx.flatMap(\.sets).filter(\.validCompletion).reduce(0.0) { $0 + Double($1.durationSeconds ?? 0) / 60.0 }
                let cardioLoad = cardioMins * 2.8

                switch filter {
                case .all: dayLoad += strengthLoad + runLoad + cardioLoad
                case .strength: dayLoad += strengthLoad
                case .running: dayLoad += runLoad
                case .cardio: dayLoad += cardioLoad
                }

                if offset >= -13 {
                    let activeSessionIDs = (day.workoutSessions ?? []).filter { $0.cancelledAt == nil }.map(\.id)
                    let resolveRPE: ([Exercise]) -> Int? = { exList in
                        guard let owner else { return nil }
                        let matchedIDs = Set(exList.compactMap(\.workoutSessionID))
                        let idsToCheck = matchedIDs.isEmpty ? activeSessionIDs : Array(matchedIDs)
                        return idsToCheck.compactMap { ClubWorkoutFeedbackStore.load(owner: owner, session: $0)?.effortRating }.max()
                    }
                    let durSec: Int = {
                        let confirmedSessions = day.confirmedWorkoutSessions
                        if !confirmedSessions.isEmpty {
                            let sec = confirmedSessions.reduce(0.0) { acc, s in
                                guard let st = s.startedAt, let en = s.endedAt, en > st else { return acc }
                                return acc + max(0, min(en.timeIntervalSince(st) - s.pausedSeconds(through: en), 12 * 3600))
                            }
                            if sec > 0 { return max(30, Int(sec.rounded())) }
                        }
                        if let st = t.workoutStartedAt, let en = t.workoutEndedAt, en > st {
                            let raw = min(en.timeIntervalSince(st), 12 * 3600)
                            return max(30, Int(raw.rounded()))
                        }
                        return max(60, completedExercises.flatMap(\.sets).filter(\.validCompletion).count * 120)
                    }()
                    if strengthLoad > 0, filter == .all || filter == .strength {
                        let rpe = resolveRPE(strengthEx)
                        let lvl = Self.intensityLevelFor(load: strengthLoad, kind: .strength, rpe: rpe)
                        recentRows.append(RecentSessionRow(
                            id: "\(k)-strength",
                            title: "力量训练",
                            date: d,
                            durationSeconds: durSec,
                            estimatedLoad: max(5, Int(strengthLoad.rounded())),
                            intensityLevel: lvl,
                            category: .strength,
                            effortRating: rpe
                        ))
                    }
                    if runLoad > 0, filter == .all || filter == .running {
                        let rpe = resolveRPE(runEx)
                        let lvl = Self.intensityLevelFor(load: runLoad, kind: .running, rpe: rpe)
                        recentRows.append(RecentSessionRow(
                            id: "\(k)-run",
                            title: "跑步",
                            date: d,
                            durationSeconds: max(60, Int((runMins * 60).rounded())),
                            estimatedLoad: max(5, Int(runLoad.rounded())),
                            intensityLevel: lvl,
                            category: .running,
                            effortRating: rpe
                        ))
                    }
                    if cardioLoad > 0, filter == .all || filter == .cardio {
                        let rpe = resolveRPE(cardioEx)
                        let lvl = Self.intensityLevelFor(load: cardioLoad, kind: .cardio, rpe: rpe)
                        recentRows.append(RecentSessionRow(
                            id: "\(k)-cardio",
                            title: cardioEx.first?.displayName ?? "有氧训练",
                            date: d,
                            durationSeconds: max(60, Int((cardioMins * 60).rounded())),
                            estimatedLoad: max(5, Int(cardioLoad.rounded())),
                            intensityLevel: lvl,
                            category: .cardio,
                            effortRating: rpe
                        ))
                    }
                }
            }

            if let hw = (health.days[k] ?? log?.health)?.workouts, !hw.isEmpty {
                for w in hw {
                    let kind: FilterKind = {
                        switch w.comparableKind {
                        case "running": return .running
                        case "strength": return .strength
                        default: return .cardio
                        }
                    }()
                    let wLoad = max(5.0, w.minutes * (kind == .running ? 3.5 : 2.5))
                    if filter == .all || filter == kind {
                        let dedupSuffix = kind == .running ? "run" : (kind == .strength ? "strength" : "cardio")
                        if dayLoad == 0 { dayLoad += wLoad }
                        if offset >= -13 && !recentRows.contains(where: { $0.id == "\(k)-\(dedupSuffix)" }) {
                            recentRows.append(RecentSessionRow(
                                id: "hk-\(w.id)",
                                title: w.name,
                                date: w.start,
                                durationSeconds: max(30, Int((w.minutes * 60).rounded())),
                                estimatedLoad: max(5, Int(wLoad.rounded())),
                                intensityLevel: Self.intensityLevelFor(load: wLoad, kind: kind, rpe: nil),
                                category: kind,
                                effortRating: nil
                            ))
                        }
                    }
                }
            }

            dayLoads.append((date: d, key: k, load: dayLoad))
        }

        let last28 = dayLoads.suffix(28)
        let last7 = dayLoads.suffix(7)
        let sum7 = last7.reduce(0.0) { $0 + $1.load }
        let sum28 = last28.reduce(0.0) { $0 + $1.load }
        let avg7 = sum7 / 7.0
        let avg28 = sum28 / 28.0
        let ratio = avg28 > 0.1 ? (avg7 / avg28) : (avg7 > 0 ? 1.0 : 0.0)
        let todayLoad = Int((dayLoads.last?.load ?? 0).rounded())

        var chartPoints: [DailyLoadPoint] = []
        let startIdx = max(0, dayLoads.count - 28)
        for i in startIdx..<dayLoads.count {
            let winStart = max(0, i - 6)
            let winSlice = dayLoads[winStart...i]
            let r7 = winSlice.reduce(0.0) { $0 + $1.load } / Double(winSlice.count)
            chartPoints.append(DailyLoadPoint(
                id: dayLoads[i].key,
                date: dayLoads[i].date,
                dailyLoad: dayLoads[i].load,
                rolling7Avg: r7,
                stableLow: avg28 * 0.8,
                stableHigh: avg28 * 1.25
            ))
        }

        return (
            points: chartPoints,
            load7: Int(sum7.rounded()),
            avg28: Int(avg28.rounded()),
            todayLoad: todayLoad,
            ratio: ratio,
            recent: recentRows.sorted { $0.date > $1.date }
        )
    }

    var body: some View {
        let data = computed
        let diffPct = Int(((data.ratio - 1.0) * 100.0).rounded())
        let status: (title: String, dot: Color, subtitle: String) = {
            if data.load7 == 0 && data.avg28 == 0 {
                return ("暂无训练负荷", .secondary, "完成任意力量或有氧训练后，自动计算 7 天与 28 天负荷比值。")
            } else if data.ratio < 0.65 {
                return ("显著低于平时", Color(red: 0.42, green: 0.40, blue: 0.90), "近 7 天的日均负荷比 28 天日均低 \(abs(diffPct))%。")
            } else if data.ratio < 0.85 {
                return ("低于平时", Color(red: 0.30, green: 0.56, blue: 0.92), "近 7 天的日均负荷比 28 天日均低 \(abs(diffPct))%。")
            } else if data.ratio <= 1.25 {
                return ("稳定", BojiColor.emerald, "近 7 天的日均负荷处于 28 天基线的稳定推进区间。")
            } else {
                return ("高于平时", Color.orange, "近 7 天的日均负荷比 28 天日均高 \(abs(diffPct))%，注意恢复。")
            }
        }()
        let clampedPin = min(0.96, max(0.04, data.ratio / 1.6))

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                BojiGlassCard(radius: 24, padding: 16) {
                    VStack(alignment: .leading, spacing: 14) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(FilterKind.allCases) { item in
                                    let on = filter == item
                                    Button {
                                        BojiHaptics.selection()
                                        withAnimation(BojiMotion.smoothSpring()) { filter = item }
                                    } label: {
                                        Text(item.rawValue)
                                            .font(.caption.weight(.semibold))
                                            .padding(.horizontal, 13)
                                            .padding(.vertical, 8)
                                            .foregroundStyle(on ? BojiColor.invertedInk : BojiColor.textPrimary)
                                            .background(on ? BojiColor.inkPrimary : BojiColor.subtleSurface, in: Capsule())
                                    }
                                    .buttonStyle(.bojiTap)
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Circle().fill(status.dot).frame(width: 9, height: 9)
                                Text(status.title)
                                    .font(.title3.weight(.bold))
                            }
                            Text(status.subtitle)
                                .font(.caption)
                                .foregroundStyle(BojiColor.textSecondary)
                        }

                        Chart {
                            ForEach(data.points) { pt in
                                if pt.stableHigh > 0 {
                                    AreaMark(
                                        x: .value("日期", pt.date, unit: .day),
                                        yStart: .value("下限", pt.stableLow),
                                        yEnd: .value("上限", pt.stableHigh)
                                    )
                                    .foregroundStyle(BojiColor.emerald.opacity(0.16))
                                }
                                BarMark(
                                    x: .value("日期", pt.date, unit: .day),
                                    y: .value("每日负荷", pt.dailyLoad),
                                    width: .fixed(6)
                                )
                                .foregroundStyle(Color.primary.opacity(0.22))
                                .cornerRadius(3)

                                LineMark(
                                    x: .value("日期", pt.date, unit: .day),
                                    y: .value("7 天日均", pt.rolling7Avg)
                                )
                                .foregroundStyle(BojiColor.textPrimary)
                                .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                                .interpolationMethod(.catmullRom)
                            }
                        }
                        .chartXAxis {
                            AxisMarks(values: .stride(by: .day, count: 7)) { value in
                                AxisValueLabel {
                                    if let d = value.as(Date.self) {
                                        Text(ClubDates.calendar.isDate(d, inSameDayAs: anchorDate) ? "今天" : ClubDates.label(d, format: "M/d"))
                                            .font(.caption2)
                                    }
                                }
                            }
                        }
                        .chartYAxis {
                            AxisMarks(position: .leading) { _ in
                                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                                    .foregroundStyle(Color.primary.opacity(0.08))
                            }
                        }
                        .frame(height: 170)

                        HStack(spacing: 16) {
                            HStack(spacing: 5) {
                                RoundedRectangle(cornerRadius: 2).fill(Color.primary.opacity(0.25)).frame(width: 4, height: 11)
                                Text("每日负荷")
                            }
                            HStack(spacing: 5) {
                                Capsule().fill(BojiColor.textPrimary).frame(width: 12, height: 2.5)
                                Text("7 天日均")
                            }
                            HStack(spacing: 5) {
                                RoundedRectangle(cornerRadius: 3).fill(BojiColor.emerald.opacity(0.32)).frame(width: 12, height: 8)
                                Text("稳定区间")
                            }
                        }
                        .font(.caption2)
                        .foregroundStyle(BojiColor.textSecondary)

                        VStack(spacing: 8) {
                            HStack {
                                Text("7 天 ÷ 28 天")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(BojiColor.textSecondary)
                                Spacer()
                                Text(String(format: "%.2f×", data.ratio))
                                    .font(.caption.weight(.bold).monospacedDigit())
                            }
                            GeometryReader { geo in
                                let w = geo.size.width
                                ZStack(alignment: .leading) {
                                    HStack(spacing: 4) {
                                        Capsule().fill(Color(red: 0.44, green: 0.38, blue: 0.88).opacity(0.85)).frame(height: 6)
                                        Capsule().fill(Color(red: 0.30, green: 0.56, blue: 0.92).opacity(0.45)).frame(height: 6)
                                        Capsule().fill(BojiColor.emerald.opacity(0.45)).frame(height: 6)
                                        Capsule().fill(Color.orange.opacity(0.45)).frame(height: 6)
                                        Capsule().fill(Color.red.opacity(0.45)).frame(height: 6)
                                    }
                                    Circle()
                                        .fill(BojiColor.cardSurface)
                                        .frame(width: 14, height: 14)
                                        .overlay { Circle().stroke(BojiColor.textPrimary, lineWidth: 2.5) }
                                        .offset(x: max(0, min(w - 14, w * clampedPin - 7)))
                                }
                            }
                            .frame(height: 16)
                            HStack {
                                Text("偏低")
                                Spacer()
                                Text("稳定")
                                Spacer()
                                Text("偏高")
                            }
                            .font(.caption2)
                            .foregroundStyle(BojiColor.textTertiary)
                        }

                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                            BojiBentoMetricCell(title: "近 7 天负荷", value: "\(data.load7)")
                            BojiBentoMetricCell(title: "28 天日均", value: "\(data.avg28)")
                            BojiBentoMetricCell(title: "今日", value: "\(data.todayLoad)")
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("近日体能训练")
                        .font(.headline.weight(.bold))
                        .padding(.horizontal, 4)

                    if data.recent.isEmpty {
                        BojiGlassCard {
                            Text("近 14 天暂无符合筛选条件的训练记录。")
                                .font(.caption)
                                .foregroundStyle(BojiColor.textSecondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } else {
                        ForEach(data.recent.prefix(12)) { row in
                            let tone = row.intensityColor
                            BojiGlassCard(radius: 18, padding: 14) {
                                HStack(spacing: 12) {
                                    VStack(spacing: 3) {
                                        HStack(alignment: .bottom, spacing: 2.5) {
                                            ForEach(1...4, id: \.self) { idx in
                                                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                                    .fill(idx <= row.intensityLevel ? tone : tone.opacity(0.18))
                                                    .frame(width: 3.5, height: CGFloat(5 + idx * 3))
                                            }
                                        }
                                        Text("≈\(row.estimatedLoad)")
                                            .font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
                                            .foregroundStyle(tone)
                                    }
                                    .frame(width: 44, height: 44)
                                    .background(tone.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack(spacing: 6) {
                                            Text(row.title)
                                                .font(.subheadline.weight(.bold))
                                                .foregroundStyle(BojiColor.textPrimary)
                                                .lineLimit(1)
                                            Text(row.intensityLabel)
                                                .font(.system(size: 11, weight: .semibold))
                                                .foregroundStyle(tone)
                                                .padding(.horizontal, 6.5)
                                                .padding(.vertical, 2)
                                                .background(tone.opacity(0.12), in: Capsule())
                                        }
                                        HStack(spacing: 5) {
                                            Image(systemName: row.categorySymbol)
                                                .font(.system(size: 11, weight: .semibold))
                                            Text(row.category.rawValue)
                                            if let rpe = row.effortRating {
                                                Text("耗能 \(rpe)/10")
                                            }
                                        }
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(BojiColor.textSecondary)
                                    }

                                    Spacer()

                                    VStack(alignment: .trailing, spacing: 3) {
                                        Text(formatClock(row.durationSeconds))
                                            .font(.subheadline.weight(.bold).monospacedDigit())
                                            .foregroundStyle(BojiColor.textPrimary)
                                        Text(relativeDayLabel(row.date))
                                            .font(.caption2)
                                            .foregroundStyle(BojiColor.textSecondary)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
        .background(Color.appBackground.ignoresSafeArea())
        .navigationTitle("训练负荷")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showInfoAlert = true
                } label: {
                    Image(systemName: "info.circle")
                }
            }
            ToolbarItem(placement: .cancellationAction) {
                SheetOnlyDismissButton()
            }
        }
        .alert("关于训练负荷", isPresented: $showInfoAlert) {
            Button("知道了", role: .cancel) { }
        } message: {
            Text("近 7 天和近 28 天的训练量对比")
        }
    }

    private func formatClock(_ seconds: Int) -> String {
        let h = seconds / 3600
        let m = (seconds % 3600) / 60
        let s = seconds % 60
        return String(format: "%d:%02d:%02d", h, m, s)
    }

    private func relativeDayLabel(_ date: Date) -> String {
        if ClubDates.calendar.isDateInToday(date) { return "今天" }
        if ClubDates.calendar.isDateInYesterday(date) { return "昨天" }
        return ClubDates.label(date, format: "M月d日")
    }
}

struct BojiHealthMetricDetailSheet: View {
    let kind: BojiHealthMetricDetailKind
    let anchorDate: Date
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var health: HealthDataService
    @Environment(\.dismiss) private var dismiss

    enum RangeScope: String, CaseIterable, Identifiable {
        case day = "日"
        case week = "周"
        case month = "月"
        case sixMonths = "6个月"
        case year = "年"
        var id: String { rawValue }
    }

    private struct ChartBar: Identifiable {
        let id: String
        let label: String
        let index: Int
        let value: Double
    }

    @State private var scope: RangeScope = .day
    @State private var bars: [ChartBar] = []
    @State private var loading = false

    private var totalValue: Double { bars.reduce(0) { $0 + $1.value } }
    private var activeBars: [ChartBar] { bars.filter { $0.value > 0.0001 } }
    private var displayHeadlineValue: Double {
        if scope == .day { return totalValue }
        return activeBars.isEmpty ? 0 : totalValue / Double(activeBars.count)
    }
    private var maxBarValue: Double { bars.map(\.value).max() ?? 0 }

    private var rolling7Comparison: (recent: Double, prior: Double) {
        let cal = ClubDates.calendar
        let anchor = cal.startOfDay(for: anchorDate)
        func extract(_ h: HealthDay?) -> Double? {
            switch kind {
            case .steps: return h?.steps?.value
            case .distance: return h?.distanceKM?.value
            case .flights: return h?.flightsClimbed?.value
            case .sleep: return (h?.nightSleep ?? h?.sleep)?.value
            case .vo2Max: return h?.vo2Max?.value
            }
        }
        var rSum = 0.0, rCnt = 0, pSum = 0.0, pCnt = 0
        for i in 0..<7 {
            if let d = cal.date(byAdding: .day, value: -i, to: anchor) {
                let k = ClubDates.key(d)
                if let v = extract(health.days[k] ?? store.state.days[k]?.health), v > 0 { rSum += v; rCnt += 1 }
            }
            if let d = cal.date(byAdding: .day, value: -(i + 7), to: anchor) {
                let k = ClubDates.key(d)
                if let v = extract(health.days[k] ?? store.state.days[k]?.health), v > 0 { pSum += v; pCnt += 1 }
            }
        }
        return (rCnt > 0 ? rSum / Double(rCnt) : 0, pCnt > 0 ? pSum / Double(pCnt) : 0)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(kind.categoryLabel)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BojiColor.textSecondary)
                    Text(kind.title)
                        .font(.largeTitle.weight(.bold))
                }
                .padding(.horizontal, 4)

                Picker("范围", selection: $scope) {
                    ForEach(RangeScope.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)

                BojiGlassCard(radius: 24, padding: 16) {
                    VStack(alignment: .leading, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(scope == .day ? "总计" : "日均")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(BojiColor.textSecondary)
                            HStack(alignment: .firstTextBaseline, spacing: 4) {
                                Text(formatValue(displayHeadlineValue))
                                    .font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit())
                                Text(kind.unit)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(BojiColor.textSecondary)
                            }
                            Text(dateRangeLabel)
                                .font(.caption)
                                .foregroundStyle(BojiColor.textSecondary)
                        }

                        if loading {
                            ProgressView()
                                .frame(maxWidth: .infinity, minHeight: 190)
                        } else {
                            Chart(bars) { item in
                                BarMark(
                                    x: .value("时间", item.index),
                                    y: .value(kind.title, item.value),
                                    width: scope == .day ? .fixed(6) : .automatic
                                )
                                .foregroundStyle(kind.barTint)
                                .cornerRadius(3)
                            }
                            .chartXScale(domain: 0...max(1, bars.count - 1))
                            .chartXAxis {
                                if scope == .day {
                                    AxisMarks(values: [0, 6, 12, 18]) { val in
                                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 2]))
                                            .foregroundStyle(Color.primary.opacity(0.10))
                                        AxisValueLabel {
                                            if let hr = val.as(Int.self) {
                                                Text("\(hr)时").font(.caption2)
                                            }
                                        }
                                    }
                                } else {
                                    AxisMarks(values: .automatic(desiredCount: 5)) { val in
                                        AxisValueLabel {
                                            if let idx = val.as(Int.self), bars.indices.contains(idx) {
                                                Text(bars[idx].label).font(.caption2)
                                            }
                                        }
                                    }
                                }
                            }
                            .chartYAxis {
                                AxisMarks(position: .trailing) { _ in
                                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                                        .foregroundStyle(Color.primary.opacity(0.08))
                                    AxisValueLabel()
                                }
                            }
                            .frame(height: 195)
                        }
                    }
                }

                BojiGlassCard(radius: 20, padding: 16) {
                    VStack(spacing: 12) {
                        summaryRow(title: scope == .day ? "总计" : "区间日均", value: "\(formatValue(displayHeadlineValue)) \(kind.unit)")
                        Divider()
                        summaryRow(title: scope == .day ? "最高的一小时" : "最高的一天", value: "\(formatValue(maxBarValue)) \(kind.unit)")
                        Divider()
                        summaryRow(title: "有记录", value: scope == .day ? "\(activeBars.count) 小时" : "\(activeBars.count) 天")
                    }
                }

                let comp = rolling7Comparison
                VStack(alignment: .leading, spacing: 10) {
                    Text("亮点")
                        .font(.title3.weight(.bold))
                        .padding(.horizontal, 4)
                    BojiGlassCard(radius: 20, padding: 16) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("过去 7 天\(kind.title)的日均为 \(formatValue(comp.recent)) \(kind.unit)，" + (comp.prior > 0.01 ? "之前 7 天为 \(formatValue(comp.prior)) \(kind.unit)。" : "持续记录将自动生成趋势对比。"))
                                .font(.subheadline.weight(.bold))
                                .fixedSize(horizontal: false, vertical: true)
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text("\(formatValue(comp.recent)) \(kind.unit)")
                                    .font(.headline.weight(.bold).monospacedDigit())
                                Text("过去 7 天")
                                    .font(.caption)
                                    .foregroundStyle(BojiColor.textSecondary)
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
        .background(Color.appBackground.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                SheetOnlyDismissButton()
            }
        }
        .task(id: scope) {
            await loadSeries()
        }
    }

    private var dateRangeLabel: String {
        if scope == .day {
            return ClubDates.calendar.isDateInToday(anchorDate) ? "今天" : ClubDates.label(anchorDate, format: "yyyy年M月d日")
        }
        let days = scope == .week ? 7 : (scope == .month ? 30 : (scope == .sixMonths ? 180 : 365))
        let start = ClubDates.calendar.date(byAdding: .day, value: -(days - 1), to: anchorDate) ?? anchorDate
        return "\(ClubDates.label(start, format: "M月d日")) – \(ClubDates.label(anchorDate, format: "M月d日"))"
    }

    private func summaryRow(title: String, value: String) -> some View {
        HStack {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(BojiColor.textPrimary)
            Spacer()
            Text(value)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(BojiColor.textSecondary)
        }
    }

    private func formatValue(_ val: Double) -> String {
        switch kind {
        case .steps: return Int(val.rounded()).formatted(.number.grouping(.automatic))
        case .distance: return String(format: "%.2f", val)
        case .flights: return "\(Int(val.rounded()))"
        case .sleep: return String(format: "%.1f", val)
        case .vo2Max: return String(format: "%.1f", val)
        }
    }

    private func loadSeries() async {
        loading = true
        defer { loading = false }

        if kind == .sleep {
            let days = scope == .day ? 7 : (scope == .week ? 7 : (scope == .month ? 30 : (scope == .sixMonths ? 90 : 180)))
            let cal = ClubDates.calendar
            let anchor = cal.startOfDay(for: anchorDate)
            var result: [ChartBar] = []
            for offset in stride(from: -(days - 1), through: 0, by: 1) {
                guard let d = cal.date(byAdding: .day, value: offset, to: anchor) else { continue }
                let k = ClubDates.key(d)
                let h = health.days[k] ?? store.state.days[k]?.health
                let v = (h?.nightSleep ?? h?.sleep)?.value ?? 0
                result.append(ChartBar(id: k, label: ClubDates.label(d, format: "M/d"), index: result.count, value: v))
            }
            bars = result
            return
        }

        let hkID: HKQuantityTypeIdentifier
        let unit: HKUnit
        switch kind {
        case .steps:
            hkID = .stepCount; unit = .count()
        case .distance:
            hkID = .distanceWalkingRunning; unit = .meterUnit(with: .kilo)
        case .flights:
            hkID = .flightsClimbed; unit = .count()
        default:
            return
        }

        if scope == .day {
            let hourly = await health.hourlySeries(for: hkID, unit: unit, on: anchorDate)
            if !hourly.isEmpty {
                var byHour: [Int: Double] = [:]
                for item in hourly { byHour[item.hour] = item.value }
                bars = (0..<24).map { hr in
                    ChartBar(id: "h-\(hr)", label: "\(hr)时", index: hr, value: byHour[hr] ?? 0)
                }
            } else {
                let k = ClubDates.key(anchorDate)
                let h = health.days[k] ?? store.state.days[k]?.health
                let fallbackTotal: Double = {
                    switch kind {
                    case .steps: return h?.steps?.value ?? 0
                    case .distance: return h?.distanceKM?.value ?? 0
                    case .flights: return h?.flightsClimbed?.value ?? 0
                    default: return 0
                    }
                }()
                let currentHour = min(23, max(0, ClubDates.calendar.component(.hour, from: Date())))
                bars = (0..<24).map { hr in
                    ChartBar(id: "h-\(hr)", label: "\(hr)时", index: hr, value: hr == currentHour ? fallbackTotal : 0)
                }
            }
        } else {
            let daysCount = scope == .week ? 7 : (scope == .month ? 30 : (scope == .sixMonths ? 180 : 365))
            let daily = await health.dailySeries(for: hkID, unit: unit, days: daysCount, endingOn: anchorDate)
            if !daily.isEmpty {
                bars = daily.enumerated().map { idx, pt in
                    ChartBar(id: "d-\(idx)", label: ClubDates.label(pt.date, format: daysCount > 60 ? "M月" : "M/d"), index: idx, value: pt.value)
                }
            } else {
                let cal = ClubDates.calendar
                let anchor = cal.startOfDay(for: anchorDate)
                var fallback: [ChartBar] = []
                for offset in stride(from: -(min(daysCount, 30) - 1), through: 0, by: 1) {
                    guard let d = cal.date(byAdding: .day, value: offset, to: anchor) else { continue }
                    let k = ClubDates.key(d)
                    let h = health.days[k] ?? store.state.days[k]?.health
                    let v: Double = {
                        switch kind {
                        case .steps: return h?.steps?.value ?? 0
                        case .distance: return h?.distanceKM?.value ?? 0
                        case .flights: return h?.flightsClimbed?.value ?? 0
                        default: return 0
                        }
                    }()
                    fallback.append(ChartBar(id: k, label: ClubDates.label(d, format: "M/d"), index: fallback.count, value: v))
                }
                bars = fallback
            }
        }
    }
}

struct BojiVO2MaxDetailSheet: View {
    let anchorDate: Date
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var health: HealthDataService
    @Environment(\.dismiss) private var dismiss

    enum RangeScope: String, CaseIterable, Identifiable {
        case month = "月"
        case sixMonths = "6个月"
        case year = "年"
        var id: String { rawValue }
        var days: Int {
            switch self {
            case .month: return 30
            case .sixMonths: return 180
            case .year: return 365
            }
        }
    }

    private struct VO2Point: Identifiable {
        let id = UUID()
        let date: Date
        let value: Double
    }

    @State private var scope: RangeScope = .sixMonths
    @State private var points: [VO2Point] = []
    @State private var loading = false

    private var avgVal: Double? {
        guard !points.isEmpty else { return nil }
        return points.reduce(0.0) { $0 + $1.value } / Double(points.count)
    }
    private var maxVal: Double? { points.map(\.value).max() }
    private var minVal: Double? { points.map(\.value).min() }

    var body: some View {
        let startDate = ClubDates.calendar.date(byAdding: .day, value: -scope.days, to: anchorDate) ?? anchorDate
        let redTint = Color(red: 0.88, green: 0.16, blue: 0.28)

        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("心脏")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BojiColor.textSecondary)
                    Text("心肺适能")
                        .font(.largeTitle.weight(.bold))
                }
                .padding(.horizontal, 4)

                Picker("范围", selection: $scope) {
                    ForEach(RangeScope.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)

                BojiGlassCard(radius: 24, padding: 16) {
                    VStack(alignment: .leading, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("平均")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(BojiColor.textSecondary)
                            HStack(alignment: .firstTextBaseline, spacing: 4) {
                                Text(avgVal.map { String(format: "%.1f", $0) } ?? "—")
                                    .font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit())
                                Text("ml/kg/min")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(BojiColor.textSecondary)
                            }
                            Text("\(ClubDates.label(startDate, format: "M月d日")) – \(ClubDates.label(anchorDate, format: "M月d日"))")
                                .font(.caption)
                                .foregroundStyle(BojiColor.textSecondary)
                        }

                        if loading {
                            ProgressView()
                                .frame(maxWidth: .infinity, minHeight: 200)
                        } else if points.isEmpty {
                            Text("戴 Apple Watch 户外走或跑后会自动估算")
                                .font(.caption)
                                .foregroundStyle(BojiColor.textSecondary)
                                .frame(maxWidth: .infinity, minHeight: 140, alignment: .center)
                        } else {
                            let yLow = max(15.0, ((minVal ?? 30) - 2).rounded(.down))
                            let yHigh = min(90.0, ((maxVal ?? 50) + 2).rounded(.up))
                            Chart(points) { pt in
                                LineMark(
                                    x: .value("日期", pt.date),
                                    y: .value("VO2Max", pt.value)
                                )
                                .foregroundStyle(redTint)
                                .lineStyle(StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
                                .interpolationMethod(.catmullRom)

                                PointMark(
                                    x: .value("日期", pt.date),
                                    y: .value("VO2Max", pt.value)
                                )
                                .foregroundStyle(redTint)
                                .symbolSize(24)
                            }
                            .chartYScale(domain: yLow...yHigh)
                            .chartXAxis {
                                AxisMarks(values: .automatic(desiredCount: 5)) { value in
                                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 2]))
                                        .foregroundStyle(Color.primary.opacity(0.08))
                                    AxisValueLabel {
                                        if let d = value.as(Date.self) {
                                            Text(ClubDates.label(d, format: scope == .month ? "M/d" : "M月")).font(.caption2)
                                        }
                                    }
                                }
                            }
                            .chartYAxis {
                                AxisMarks(position: .trailing) { _ in
                                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                                        .foregroundStyle(Color.primary.opacity(0.08))
                                    AxisValueLabel()
                                }
                            }
                            .frame(height: 205)
                        }
                    }
                }

                BojiGlassCard(radius: 20, padding: 16) {
                    VStack(spacing: 12) {
                        statRow("平均", value: avgVal)
                        Divider()
                        statRow("最高", value: maxVal)
                        Divider()
                        statRow("最低", value: minVal)
                    }
                }

                BojiGlassCard(radius: 20, padding: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("关于心肺适能")
                            .font(.headline.weight(.bold))
                        Text("最大摄氧量，越高心肺越好")
                            .font(.subheadline)
                            .foregroundStyle(BojiColor.textPrimary)
                        Text("数据来自「健康」App。这里只呈现记录的数值，不作医学判断。")
                            .font(.caption)
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                }
            }
            .padding(16)
        }
        .background(Color.appBackground.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                SheetOnlyDismissButton()
            }
        }
        .task(id: scope) {
            await loadVO2()
        }
    }

    private func statRow(_ title: String, value: Double?) -> some View {
        HStack {
            Text(title).font(.subheadline)
            Spacer()
            Text(value.map { String(format: "%.1f ml/kg/min", $0) } ?? "—")
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(BojiColor.textSecondary)
        }
    }

    private func loadVO2() async {
        loading = true
        defer { loading = false }
        let fetched = await health.vo2MaxHistory(days: scope.days, endingOn: anchorDate)
        if !fetched.isEmpty {
            points = fetched.map { VO2Point(date: $0.date, value: $0.value) }
        } else if let latest = (health.summary(for: anchorDate) ?? store.log(for: anchorDate).health)?.vo2Max?.value {
            points = [VO2Point(date: anchorDate, value: latest)]
        } else {
            points = []
        }
    }
}

// MARK: - 饮食四项独立详情页（热量 / 蛋白质 / 碳水 / 脂肪，对标原生逐时/逐日柱图 + 主要来源 + 近 7 天摘要）

enum BojiNutrientMetricKind: String, Identifiable {
    case calories, protein, carbs, fat
    var id: String { rawValue }

    var title: String {
        switch self {
        case .calories: return "饮食热量"
        case .protein: return "蛋白质"
        case .carbs: return "碳水"
        case .fat: return "脂肪"
        }
    }

    var unit: String {
        self == .calories ? "kcal" : "g"
    }

    var tint: Color {
        switch self {
        case .calories: return Color(red: 0.22, green: 0.72, blue: 0.38)
        case .protein: return BojiColor.macroProtein
        case .carbs: return BojiColor.macroCarbs
        case .fat: return BojiColor.macroFat
        }
    }

    var targetFocus: DietTargetFocus {
        switch self {
        case .calories: return .calories
        case .protein: return .protein
        case .carbs: return .carbs
        case .fat: return .fat
        }
    }

    func value(for meal: Meal) -> Double {
        switch self {
        case .calories: return meal.calories
        case .protein: return meal.protein
        case .carbs: return meal.carbs
        case .fat: return meal.fat
        }
    }

    func dayValue(for log: DayLog) -> Double {
        switch self {
        case .calories: return log.calories
        case .protein: return log.protein
        case .carbs: return log.carbs
        case .fat: return log.fat
        }
    }

    func goal(from target: NutritionTarget) -> Double {
        switch self {
        case .calories: return target.targetCaloriesMid
        case .protein: return target.targetProteinGrams
        case .carbs: return target.targetCarbsGrams
        case .fat: return target.targetFatGrams
        }
    }
}

struct BojiNutrientDetailSheet: View {
    let metric: BojiNutrientMetricKind
    let anchorDate: Date
    let onRecordMeal: (String) -> Void
    let onEditTarget: () -> Void

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var health: HealthDataService
    @Environment(\.dismiss) private var dismiss

    enum Scope: String, CaseIterable, Identifiable {
        case day = "日"
        case week = "周"
        case month = "月"
        var id: String { rawValue }
    }

    private struct BarBucket: Identifiable {
        let id: String
        let index: Int
        let label: String
        let value: Double
    }

    private struct MealContribution: Identifiable {
        let id: UUID
        let date: Date
        let meal: Meal
        let amount: Double
    }

    @State private var scope: Scope = .day
    @State private var activeDate: Date
    @State private var showDatePicker = false
    @State private var editingMeal: MealNutritionEditRequest? = nil

    init(metric: BojiNutrientMetricKind, anchorDate: Date, onRecordMeal: @escaping (String) -> Void, onEditTarget: @escaping () -> Void) {
        self.metric = metric
        self.anchorDate = anchorDate
        self.onRecordMeal = onRecordMeal
        self.onEditTarget = onEditTarget
        self._activeDate = State(initialValue: anchorDate)
    }

    private var target: NutritionTarget {
        store.reportNutritionTarget(on: activeDate) ?? NutritionTarget.estimate(store.state.profile)
    }

    private var dayLedger: BojiEnergyLedger? {
        guard metric == .calories, scope == .day else { return nil }
        return BojiEnergyLedgerEngine.ledger(store: store, health: health, target: target, date: activeDate)
    }

    private var goalValue: Double {
        if let dayLedger { return max(1, dayLedger.budget) }
        return max(1, metric.goal(from: target))
    }

    private var periodDates: [Date] {
        let cal = ClubDates.calendar
        let anchor = cal.startOfDay(for: activeDate)
        let count = scope == .day ? 1 : (scope == .week ? 7 : 30)
        return (0..<count).reversed().compactMap { cal.date(byAdding: .day, value: -$0, to: anchor) }
    }

    private var periodMeals: [MealContribution] {
        var list: [MealContribution] = []
        for d in periodDates {
            let log = store.log(for: d)
            for m in log.knownMeals {
                list.append(MealContribution(id: m.id, date: d, meal: m, amount: metric.value(for: m)))
            }
        }
        return list
    }

    private var headlineValue: Double {
        if scope == .day {
            return metric.dayValue(for: store.log(for: activeDate))
        }
        let activeDays = periodDates.filter { !store.log(for: $0).knownMeals.isEmpty }
        guard !activeDays.isEmpty else { return 0 }
        let total = activeDays.reduce(0.0) { $0 + metric.dayValue(for: store.log(for: $1)) }
        return total / Double(activeDays.count)
    }

    private var completionPercent: Int? {
        guard headlineValue > 0 else { return nil }
        return Int(((headlineValue / goalValue) * 100.0).rounded())
    }

    private var buckets: [BarBucket] {
        if scope == .day {
            var hourTotals: [Int: Double] = [:]
            for m in store.log(for: activeDate).knownMeals {
                let hr = estimatedHour(for: m.category)
                hourTotals[hr, default: 0] += metric.value(for: m)
            }
            return (0..<24).map { hr in
                BarBucket(id: "h-\(hr)", index: hr, label: "\(hr)", value: hourTotals[hr] ?? 0)
            }
        } else {
            return periodDates.enumerated().map { idx, d in
                let val = metric.dayValue(for: store.log(for: d))
                return BarBucket(id: "d-\(idx)", index: idx, label: ClubDates.label(d, format: "M/d"), value: val)
            }
        }
    }

    private var topSources: [MealContribution] {
        Array(periodMeals.filter { $0.amount > 0 }.sorted { $0.amount > $1.amount }.prefix(3))
    }

    private var rolling7SummaryText: String {
        let cal = ClubDates.calendar
        let anchor = cal.startOfDay(for: activeDate)
        var recordedDays = 0
        var total = 0.0
        var nearGoalDays = 0
        for offset in 0..<7 {
            guard let d = cal.date(byAdding: .day, value: -offset, to: anchor) else { continue }
            let log = store.log(for: d)
            guard !log.knownMeals.isEmpty else { continue }
            let val = metric.dayValue(for: log)
            recordedDays += 1
            total += val
            let ratio = val / goalValue
            if ratio >= 0.85 && ratio <= 1.15 { nearGoalDays += 1 }
        }
        let avg = recordedDays > 0 ? Int((total / Double(recordedDays)).rounded()) : 0
        return "近 7 天记录了 \(recordedDays) 天，日均 \(avg) \(metric.unit)，\(nearGoalDays) 天在目标附近。"
    }

    private var periodLabel: String {
        if scope == .day {
            return ClubDates.calendar.isDateInToday(activeDate) ? "今天" : ClubDates.label(activeDate, format: "M月d日")
        }
        return scope == .week ? "近 7 天日均" : "近 30 天日均"
    }

    var body: some View {
        let goalInt = Int(goalValue.rounded())
        let actualInt = Int(headlineValue.rounded())
        let diff = goalInt - actualInt
        let ratio = min(1.0, max(0.0, headlineValue / goalValue))
        let monthTitle = ClubDates.label(activeDate, format: "M月")

        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                Picker("周期", selection: $scope) {
                    ForEach(Scope.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)

                // 大数字 + 细进度条 + 目标/差值
                VStack(alignment: .leading, spacing: 8) {
                    Text(periodLabel)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(BojiColor.textSecondary)
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(actualInt > 0 ? actualInt.formatted(.number.grouping(.automatic)) : "--")
                            .font(.system(size: 36, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(actualInt > 0 ? BojiColor.textPrimary : BojiColor.zeroValueInk)
                        Text(metric.unit)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(BojiColor.textSecondary)
                        Spacer()
                        Button("调整目标", action: onEditTarget)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(BojiColor.actionBlue)
                    }

                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.primary.opacity(0.08))
                            if ratio > 0 {
                                Capsule()
                                    .fill(metric.tint)
                                    .frame(width: max(8, geo.size.width * ratio))
                            }
                        }
                    }
                    .frame(height: 6)

                    Text(diff >= 0 ? "目标 \(goalInt) \(metric.unit)  还差 \(diff) \(metric.unit)" : "目标 \(goalInt) \(metric.unit)  已超 \(abs(diff)) \(metric.unit)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(BojiColor.textSecondary)
                }
                .padding(.horizontal, 4)

                // 逐时 / 逐日柱状图卡片
                BojiGlassCard(radius: 22, padding: 16) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(scope == .day ? "逐时" : "逐日")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(BojiColor.textPrimary)

                        Chart(buckets) { bucket in
                            BarMark(
                                x: .value("时间", bucket.index),
                                y: .value(metric.title, max(bucket.value, 0)),
                                width: scope == .day ? .fixed(7) : .automatic
                            )
                            .foregroundStyle(bucket.value > 0 ? metric.tint : Color.primary.opacity(0.10))
                            .cornerRadius(3)
                        }
                        .chartXScale(domain: 0...max(1, buckets.count - 1))
                        .chartXAxis {
                            if scope == .day {
                                AxisMarks(values: [0, 6, 12, 18, 23]) { val in
                                    AxisValueLabel {
                                        if let hr = val.as(Int.self) {
                                            Text(hr == 23 ? "24" : "\(hr)").font(.caption2)
                                        }
                                    }
                                }
                            } else {
                                AxisMarks(values: .automatic(desiredCount: 5)) { val in
                                    AxisValueLabel {
                                        if let idx = val.as(Int.self), buckets.indices.contains(idx) {
                                            Text(buckets[idx].label).font(.caption2)
                                        }
                                    }
                                }
                            }
                        }
                        .chartYAxis(.hidden)
                        .frame(height: 150)
                    }
                }

                // 3 项 KPI 卡片：预算 / 完成度 / 记录
                HStack(spacing: 10) {
                    kpiCard(title: dayLedger != nil ? "今日预算" : "目标", value: "\(goalInt)", unit: metric.unit)
                    kpiCard(title: "完成度", value: completionPercent.map { "\($0)" } ?? "--", unit: "%")
                    kpiCard(title: "记录", value: "\(periodMeals.count)", unit: "条")
                }

                // 日视图热量预算构成透明拆解（原主卡里冗余的三栏账本移入详情页，让主卡极致干净）
                if let ledger = dayLedger {
                    BojiCard(padding: BojiDS3.Space.card) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("预算构成")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(BojiColor.textPrimary)
                            HStack(spacing: 0) {
                                ledgerDetailCol(title: "静息代谢", value: "\(Int(ledger.resting.rounded()))", note: ledger.restingFromHealth ? "健康均值" : "公式估算")
                                ledgerDetailCol(title: "日常活动", value: "\(Int(ledger.usualActive.rounded()))", note: ledger.addedBack > 0 ? "多动 +\(Int(ledger.addedBack.rounded()))" : (ledger.usualFromHealth ? "近14天中位" : "公式估算"))
                                ledgerDetailCol(title: "预计消耗", value: "\(Int(ledger.fullDayBurn.rounded()))", note: "kcal")
                            }
                            if !ledger.usualFromHealth {
                                Text("未检测到完整手表活动记录，日常活动已按个人体型公式估算，与饮食预算保持同一口径。")
                                    .font(.caption2)
                                    .foregroundStyle(BojiColor.textTertiary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }

                // 主要来源卡片
                BojiGlassCard(radius: 22, padding: 16) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("主要来源")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(BojiColor.textPrimary)
                        if topSources.isEmpty {
                            Text("这一天还没有记录")
                                .font(.caption)
                                .foregroundStyle(BojiColor.textSecondary)
                        } else {
                            let totalAmount = max(1, periodMeals.reduce(0.0) { $0 + $1.amount })
                            ForEach(topSources) { item in
                                let share = Int(((item.amount / totalAmount) * 100.0).rounded())
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.meal.name.isEmpty ? item.meal.category : item.meal.name)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(BojiColor.textPrimary)
                                        Text(item.meal.category)
                                            .font(.caption2)
                                            .foregroundStyle(BojiColor.textSecondary)
                                    }
                                    Spacer()
                                    Text("\(Int(item.amount.rounded())) \(metric.unit)  \(share)%")
                                        .font(.caption.weight(.semibold).monospacedDigit())
                                        .foregroundStyle(metric.tint)
                                }
                                if item.id != topSources.last?.id {
                                    Divider().overlay(BojiColor.divider)
                                }
                            }
                        }
                    }
                }

                // 近 7 天摘要条
                HStack(spacing: 10) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(BojiColor.actionBlue)
                    Text(rolling7SummaryText)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(BojiColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(14)
                .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: ListMetrics.cardCornerRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(BojiColor.outline, lineWidth: 0.5)
                }

                // 底部记录列表
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("记录")
                            .font(.headline.weight(.bold))
                            .foregroundStyle(BojiColor.textPrimary)
                        Spacer()
                        Text(periodLabel)
                            .font(.caption)
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                    .padding(.horizontal, 4)

                    if periodMeals.isEmpty {
                        Text("这一天还没有记录")
                            .font(.subheadline)
                            .foregroundStyle(BojiColor.textSecondary)
                            .padding(.horizontal, 4)
                    } else {
                        BojiGlassCard(radius: 22, padding: 14) {
                            VStack(spacing: 10) {
                                ForEach(periodMeals.reversed()) { item in
                                    Button {
                                        editingMeal = MealNutritionEditRequest(date: item.date, meal: item.meal)
                                    } label: {
                                        HStack {
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(item.meal.name.isEmpty ? item.meal.category : item.meal.name)
                                                    .font(.subheadline.weight(.semibold))
                                                    .foregroundStyle(BojiColor.textPrimary)
                                                Text("\(ClubDates.label(item.date, format: "M月d日"))  \(item.meal.category)")
                                                    .font(.caption2)
                                                    .foregroundStyle(BojiColor.textSecondary)
                                            }
                                            Spacer()
                                            Text("\(Int(item.amount.rounded())) \(metric.unit)")
                                                .font(.subheadline.weight(.bold).monospacedDigit())
                                                .foregroundStyle(BojiColor.textPrimary)
                                        }
                                        .padding(.vertical, 2)
                                    }
                                    .buttonStyle(.bojiTap)
                                    if item.id != periodMeals.first?.id {
                                        Divider().overlay(BojiColor.divider)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(16)
            .padding(.bottom, 24)
        }
        .background(Color.appBackground.ignoresSafeArea())
        .navigationTitle(metric.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                SheetOnlyDismissButton(title: "关闭")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    BojiHaptics.tick()
                    showDatePicker = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "calendar")
                            .font(.caption.weight(.bold))
                        Text(monthTitle)
                            .font(.caption.weight(.bold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color(red: 0.92, green: 0.34, blue: 0.22), in: Capsule())
                }
                .buttonStyle(.bojiTap)
            }
        }
        .sheet(isPresented: $showDatePicker) {
            NavigationStack {
                VStack {
                    DatePicker("选择日期", selection: $activeDate, in: ...Date(), displayedComponents: [.date])
                        .datePickerStyle(.graphical)
                        .padding()
                    Spacer()
                }
                .navigationTitle("选择日期")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("今天") { activeDate = Date(); showDatePicker = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { showDatePicker = false }
                    }
                }
            }
            .presentationDetents([.medium])
        }
        .sheet(item: $editingMeal) { req in
            MealNutritionEditor(date: req.date, meal: req.meal)
        }
    }

    private func ledgerDetailCol(title: String, value: String, note: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(BojiColor.textTertiary)
            Text(value)
                .font(.system(size: 17, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(BojiColor.textPrimary)
            Text(note)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(BojiColor.textSecondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func kpiCard(title: String, value: String, unit: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption)
                .foregroundStyle(BojiColor.textSecondary)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value)
                    .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(value == "--" ? BojiColor.zeroValueInk : BojiColor.textPrimary)
                Text(unit)
                    .font(.caption)
                    .foregroundStyle(BojiColor.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: ListMetrics.cardCornerRadius, style: .continuous))
    }

    private func estimatedHour(for category: String) -> Int {
        switch category {
        case "早餐": return 8
        case "午餐": return 12
        case "晚餐": return 18
        default: return 15
        }
    }
}

// MARK: - 手账与分享专用花体/手写字体引擎（优先加载包内 SIL OFL 可商用字体，优雅回退系统手写/楷体）

enum BojiEditorialFont {
    static func englishScript(size: CGFloat) -> Font {
        for name in ["DancingScript-Bold", "Caveat-Bold", "SnellRoundhand-Bold", "SnellRoundhand"] {
            if UIFont(name: name, size: size) != nil {
                return .custom(name, size: size)
            }
        }
        return .system(size: size, weight: .semibold, design: .serif).italic()
    }

    static func chineseHandwritten(size: CGFloat) -> Font {
        // 顺序说明：
        // 1) 霞鹜文楷 / 马善政：工程里若日后打包了 SIL OFL 字体，会自动优先命中；
        // 2) 手札体 / 翩翩体：iOS 自带的两种中文手写体，这才是真机上真正会命中的字面，
        //    之前只列了楷体与宋体，iOS 默认并不预装楷体，实际会退成系统字体，看起来完全不像手写；
        // 3) 楷体 / 宋体：兜底；
        // 4) 最后才是系统衬线体。
        // BUILD169：不再用马善政毛笔字（小字号下又粗又乱，不像自然手写）。
        // 打包了霞鹜文楷时用它；否则用系统衬线（中文落到宋体），干净、有书卷气。
        for name in ["LXGWWenKaiLite-Regular", "LXGWWenKai-Regular"] {
            if UIFont(name: name, size: size) != nil {
                return .custom(name, size: size)
            }
        }
        return .system(size: size, weight: .medium, design: .serif)
    }

    /// BUILD170：手账便签、拍立得手写注用站酷快乐体（和信封同一套，字体里没有的字系统自动回退）。
    static func journalHand(size: CGFloat) -> Font {
        if UIFont(name: "ZCOOLKuaiLe-Regular", size: size) != nil {
            return .custom("ZCOOLKuaiLe-Regular", size: size)
        }
        return .system(size: size, weight: .medium, design: .serif)
    }

    static func editorialSerif(size: CGFloat) -> Font {
        for name in ["CormorantGaramond-Bold", "Georgia-Bold", "TimesNewRomanPS-BoldMT"] {
            if UIFont(name: name, size: size) != nil {
                return .custom(name, size: size)
            }
        }
        return .system(size: size, weight: .bold, design: .serif)
    }
}

// MARK: - 饮食手账（BojiDietJournalBookSheet、书签卡片、书名）已拆到 BojiDietJournal189.swift

/// BUILD170：餐食贴纸（抠图 + 白边）的持久缓存。
///
/// 原来的问题：
/// 1. 只存在内存里，每次打开 App 都要重新抠，图册里一次要抠十几张；
/// 2. 十几张同时丢给 Vision，内存吃紧时会失败，失败后直接把**原图**当成结果缓存下来——所以图册里看到的是没抠过的照片；
/// 3. 今天的时间轴干脆用的是原图缩略图。
/// 现在：抠好的贴纸写到 Caches（和原照片一样加完整文件保护），一张一张排队抠；失败不缓存原图，下次再试。
actor BojiMealCutoutImageCache {
    static let shared = BojiMealCutoutImageCache()

    private var memory: [String: UIImage] = [:]
    private var order: [String] = []
    private var failedThisLaunch: Set<String> = []
    private var inflight: [String: Task<UIImage?, Never>] = [:]
    private var chain: Task<Void, Never>?

    private static let folder: URL? = {
        guard let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let dir = base.appendingPathComponent("BojiMealStickers", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private static func diskURL(for fileURL: URL) -> URL? {
        folder?.appendingPathComponent(fileURL.deletingPathExtension().lastPathComponent + ".sticker2.png")
    }

    func cached(for key: String) -> UIImage? { memory[key] }

    /// 只返回真正抠好的贴纸；抠不出来（比如模拟器、照片里没有可识别的主体）返回 nil。
    func cutoutImage(for fileURL: URL) async -> UIImage? {
        let key = fileURL.path
        if let hit = memory[key] { return hit }
        if let disk = Self.diskURL(for: fileURL), let data = try? Data(contentsOf: disk), let image = UIImage(data: data) {
            let shown = Self.displayCopy(image)
            remember(shown, for: key)
            return shown
        }
        if failedThisLaunch.contains(key) { return nil }
        if let running = inflight[key] { return await running.value }
        let previous = chain
        let task = Task<UIImage?, Never> {
            // 一张一张抠：Vision 同时跑十几张会因为内存不足失败。
            await previous?.value
            guard let data = try? Data(contentsOf: fileURL),
                  let png = await FoodCutout.make(data),
                  let image = UIImage(data: png) else { return nil }
            if let disk = Self.diskURL(for: fileURL) {
                try? png.write(to: disk, options: [.atomic, .completeFileProtection])
            }
            return Self.displayCopy(image)
        }
        chain = Task { _ = await task.value }
        inflight[key] = task
        let result = await task.value
        inflight[key] = nil
        if let result { remember(result, for: key) } else { failedThisLaunch.insert(key) }
        return result
    }

    /// 海报用：有贴纸用贴纸，没有就用原图（再标记一下，让模板换一种排法）。
    func posterImage(for fileURL: URL) async -> (image: UIImage, isCutout: Bool)? {
        if let sticker = await cutoutImage(for: fileURL) { return (sticker, true) }
        guard let original = BojiMealThumbCache.downsample(fileURL: fileURL, maxPixelSize: 900) else { return nil }
        return (original, false)
    }

    private static func displayCopy(_ image: UIImage) -> UIImage {
        let longest = max(image.size.width, image.size.height) * image.scale
        guard longest > 720 else { return image }
        let ratio = 720 / longest
        let size = CGSize(width: image.size.width * image.scale * ratio, height: image.size.height * image.scale * ratio)
        return image.preparingThumbnail(of: size) ?? image
    }

    private func remember(_ image: UIImage, for key: String) {
        memory[key] = image
        order.removeAll { $0 == key }
        order.append(key)
        while order.count > 40 {
            memory.removeValue(forKey: order.removeFirst())
        }
    }
}

/// BUILD170：餐食贴纸缩略图。先显示原图的小相片（白边 + 圆角），抠好后淡入贴纸；抠不出来就保留小相片，不再显示一块灰底转圈。
struct BojiMealCutoutThumbView: View {
    let fileURL: URL
    var size: CGFloat = 80
    @State private var sticker: UIImage?
    @State private var photo: UIImage?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let sticker {
                Image(uiImage: sticker)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: size, maxHeight: size)
                    .shadow(color: Color.black.opacity(0.16), radius: size * 0.08, y: size * 0.05)
                    .transition(.opacity.combined(with: .scale(scale: 0.94)))
            } else if let photo {
                Image(uiImage: photo)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size * 0.78, height: size * 0.78)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.14, style: .continuous))
                    .padding(max(2, size * 0.035))
                    .background(Color.white, in: RoundedRectangle(cornerRadius: size * 0.17, style: .continuous))
                    .shadow(color: Color.black.opacity(0.12), radius: size * 0.06, y: size * 0.04)
            } else {
                RoundedRectangle(cornerRadius: size * 0.17, style: .continuous)
                    .fill(BojiColor.subtleSurface.opacity(0.6))
                    .frame(width: size * 0.82, height: size * 0.82)
            }
        }
        .frame(width: size, height: size)
        .task(id: fileURL.path) {
            if let hit = await BojiMealCutoutImageCache.shared.cached(for: fileURL.path) {
                guard !Task.isCancelled else { return }
                sticker = hit
                photo = nil
                return
            }
            sticker = nil
            photo = nil
            let url = fileURL
            let px = size * 3
            let decodedPhoto = await Task.detached(priority: .userInitiated) {
                BojiMealThumbCache.downsample(fileURL: url, maxPixelSize: px)
            }.value
            guard !Task.isCancelled else { return }
            photo = decodedPhoto
            let result = await BojiMealCutoutImageCache.shared.cutoutImage(for: url)
            guard !Task.isCancelled, let result else { return }
            withAnimation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.78)) {
                sticker = result
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - BUILD170：手账氛围小部件（纸纹、和纸胶带、取色）

/// 确定性的纸张细纹：细噪点 + 少量纤维。导出海报时也能渲染（Canvas）。
struct BojiJournalGrain: View {
    var seed: UInt64 = 1
    var intensity: Double = 1
    var body: some View {
        Canvas { ctx, size in
            var state = seed &* 6364136223846793005 &+ 1442695040888963407
            func next() -> Double {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                return Double(state >> 33) / Double(1 << 31)
            }
            let count = Int(size.width * size.height / 70)
            for _ in 0..<count {
                let x = next() * size.width, y = next() * size.height
                let d = 0.5 + next() * 0.9
                ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: d, height: d)),
                         with: .color(.black.opacity((0.018 + next() * 0.028) * intensity)))
            }
            for _ in 0..<Int(size.width / 14) {
                var path = Path()
                let x = next() * size.width, y = next() * size.height
                path.move(to: CGPoint(x: x, y: y))
                path.addQuadCurve(to: CGPoint(x: x + 12 + next() * 22, y: y + next() * 6 - 3),
                                  control: CGPoint(x: x + 8, y: y + next() * 8 - 4))
                ctx.stroke(path, with: .color(.black.opacity(0.03 * intensity)), lineWidth: 0.5)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 一小段和纸胶带：半透明、带细斜纹，两端微微斜切。
struct BojiWashiTape: View {
    var color: Color
    var width: CGFloat = 58
    var height: CGFloat = 17
    var body: some View {
        ZStack {
            Rectangle().fill(color.opacity(0.62))
            Canvas { ctx, size in
                var x: CGFloat = -size.height
                while x < size.width {
                    var p = Path()
                    p.move(to: CGPoint(x: x, y: size.height))
                    p.addLine(to: CGPoint(x: x + size.height, y: 0))
                    ctx.stroke(p, with: .color(.white.opacity(0.28)), lineWidth: 1.2)
                    x += 6
                }
            }
        }
        .frame(width: width, height: height)
        .mask(TapeShape())
        .shadow(color: .black.opacity(0.06), radius: 1, y: 0.5)
        .accessibilityHidden(true)
    }

    private struct TapeShape: Shape {
        func path(in rect: CGRect) -> Path {
            var p = Path()
            let notch = rect.height * 0.22
            p.move(to: CGPoint(x: rect.minX + notch, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX - notch, y: rect.midY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.minX + notch, y: rect.midY))
            p.closeSubpath()
            return p
        }
    }
}

enum BojiMealTint {
    /// 贴纸的平均色，和奶油色混合成柔和的底色（拍立得相片底、杂志底色用）。
    static func pastel(of image: UIImage, mix: Double = 0.32) -> Color {
        let cream = (r: 0.975, g: 0.958, b: 0.928)
        guard let ci = CIImage(image: image),
              let filter = CIFilter(name: "CIAreaAverage", parameters: [kCIInputImageKey: ci, kCIInputExtentKey: CIVector(cgRect: ci.extent)]),
              let output = filter.outputImage else {
            return Color(red: cream.r, green: cream.g, blue: cream.b)
        }
        var px = [UInt8](repeating: 0, count: 4)
        CIContext(options: [.workingColorSpace: NSNull()]).render(output, toBitmap: &px, rowBytes: 4,
                                                                  bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                                                                  format: .RGBA8, colorSpace: nil)
        let a = max(1, Double(px[3]))
        let r = min(1, Double(px[0]) / a), g = min(1, Double(px[1]) / a), b = min(1, Double(px[2]) / a)
        return Color(red: cream.r * (1 - mix) + r * mix, green: cream.g * (1 - mix) + g * mix, blue: cream.b * (1 - mix) + b * mix)
    }
}


// MARK: - 自绘月历（替换系统 .graphical DatePicker）

/// 周条日历里提前算好的一格状态，避免在 ForEach 的 body 里反复取日志。
private struct RecordsWeekCell: Identifiable {
    let id: Date
    let dayNum: Int
    let weekday: String
    let trained: Bool
    let diet: Bool
}

/// 系统 `.graphical` 的 DatePicker 会给每个日期格套一层灰底，且无法表达训练/饮食状态，
/// 所以这里自己排网格：今天描边、选中实心、格下角标，整体跟周条日历用同一套视觉。
struct ClubMonthCalendarSheet: View {
    @Binding var selectedDate: Date
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var ai: AIService
    @Environment(\.dismiss) private var dismiss

    /// 当前翻到的月份（该月 1 号）。
    @State private var monthAnchor: Date

    private let weekdaySymbols = ["一", "二", "三", "四", "五", "六", "日"]

    init(selectedDate: Binding<Date>) {
        _selectedDate = selectedDate
        let cal = ClubDates.calendar
        let comps = cal.dateComponents([.year, .month], from: selectedDate.wrappedValue)
        _monthAnchor = State(initialValue: cal.date(from: comps) ?? selectedDate.wrappedValue)
    }

    private var calendar: Calendar { ClubDates.calendar }
    private var today: Date { calendar.startOfDay(for: Date()) }
    private var reportKeys: Set<String> {
        let deleted = Set(store.state.deletedAIJobIDs ?? [])
        return Set(ai.jobs.filter { $0.request.kind == "report" && $0.status == "succeeded" && !deleted.contains($0.id) }.map(\.request.date))
    }

    /// 本月 1 号相对周一的偏移，用来补前排空格。
    private var leadingBlanks: Int {
        let weekday = calendar.component(.weekday, from: monthAnchor) // 1 = 周日
        return (weekday + 5) % 7
    }

    private var monthDayCount: Int {
        calendar.range(of: .day, in: .month, for: monthAnchor)?.count ?? 30
    }

    private struct MonthCell: Identifiable {
        let id: Int
        let date: Date?
    }

    private var cells: [MonthCell] {
        let total = leadingBlanks + monthDayCount
        let rows = Int(ceil(Double(total) / 7.0))
        return (0..<(rows * 7)).map { index in
            let dayOffset = index - leadingBlanks
            guard dayOffset >= 0, dayOffset < monthDayCount else { return MonthCell(id: index, date: nil) }
            return MonthCell(id: index, date: calendar.date(byAdding: .day, value: dayOffset, to: monthAnchor))
        }
    }

    private var monthTitle: String {
        ClubDates.label(monthAnchor, format: "yyyy年M月")
    }

    private var canGoForward: Bool {
        guard let next = calendar.date(byAdding: .month, value: 1, to: monthAnchor) else { return false }
        let comps = calendar.dateComponents([.year, .month], from: next)
        guard let nextStart = calendar.date(from: comps) else { return false }
        return nextStart <= today
    }

    var body: some View {
        // BUILD168 P1-2：换成系统 UICalendarView（左右滑动翻月、原生选中动画、无灰块）。
        // 原来的手写网格（header / weekdayRow / grid）保留在下方作为参考，不再使用。
        ScrollView {
            VStack(spacing: 12) {
                BojiNativeMonthCalendar(
                    selectedDate: $selectedDate,
                    selectableRange: Date.distantPast...(calendar.date(byAdding: .day, value: 1, to: today)?.addingTimeInterval(-1) ?? Date()),
                    dots: { date in
                        let log = store.log(for: date)
                        var colors: [UIColor] = []
                        if log.hasConfirmedTraining || log.trainingLog.completedSets > 0 { colors.append(UIColor(BojiColor.emerald)) }
                        if !log.meals.isEmpty { colors.append(UIColor.systemOrange) }
                        // BUILD170：有日报的日子多一个紫点。
                        if reportKeys.contains(ClubDates.key(date)) { colors.append(UIColor.systemPurple) }
                        return colors
                    },
                    onSelect: { _ in
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(180))
                            dismiss()
                        }
                    }
                )
                .frame(maxWidth: .infinity)
                footer
                    .padding(.horizontal, 8)
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .background(Color.appBackground.ignoresSafeArea())
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button {
                BojiHaptics.tick()
                withAnimation(BojiMotion.smoothSpring()) {
                    monthAnchor = calendar.date(byAdding: .month, value: -1, to: monthAnchor) ?? monthAnchor
                }
            } label: {
                Image(systemName: "chevron.left")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .frame(width: 30, height: 30)
                    .background(BojiColor.subtleSurface, in: Circle())
            }
            .buttonStyle(.bojiTap)
            .accessibilityLabel("上个月")

            Text(monthTitle)
                .font(.headline.weight(.bold).monospacedDigit())
                .foregroundStyle(BojiColor.textPrimary)
                .frame(maxWidth: .infinity)

            Button {
                BojiHaptics.tick()
                withAnimation(BojiMotion.smoothSpring()) {
                    monthAnchor = calendar.date(byAdding: .month, value: 1, to: monthAnchor) ?? monthAnchor
                }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(canGoForward ? BojiColor.textPrimary : BojiColor.textTertiary)
                    .frame(width: 30, height: 30)
                    .background(BojiColor.subtleSurface, in: Circle())
            }
            .buttonStyle(.bojiTap)
            .disabled(!canGoForward)
            .accessibilityLabel("下个月")
        }
    }

    private var weekdayRow: some View {
        HStack(spacing: 0) {
            ForEach(weekdaySymbols, id: \.self) { symbol in
                Text(symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(BojiColor.textTertiary)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private var grid: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)
        return LazyVGrid(columns: columns, spacing: 4) {
            ForEach(cells) { cell in
                if let date = cell.date {
                    dayCell(date)
                } else {
                    Color.clear.frame(height: 46)
                }
            }
        }
    }

    private func dayCell(_ date: Date) -> some View {
        let isSelected = calendar.isDate(date, inSameDayAs: selectedDate)
        let isToday = calendar.isDateInToday(date)
        let isFuture = date > today
        let log = store.log(for: date)
        let trained = log.hasConfirmedTraining || log.trainingLog.completedSets > 0
        let hasDiet = !log.meals.isEmpty

        return Button {
            guard !isFuture else { return }
            BojiHaptics.selection()
            selectedDate = date
            dismiss()
        } label: {
            VStack(spacing: 3) {
                Text("\(calendar.component(.day, from: date))")
                    .font(.system(size: 15, weight: isSelected ? .bold : .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(textColor(isSelected: isSelected, isFuture: isFuture))
                HStack(spacing: 3) {
                    Circle()
                        .fill(trained ? BojiColor.emerald : Color.clear)
                        .frame(width: 4.5, height: 4.5)
                    Circle()
                        .fill(hasDiet ? Color.orange : Color.clear)
                        .frame(width: 4.5, height: 4.5)
                }
                .frame(height: 4.5)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(BojiColor.inkPrimary)
                } else if isToday {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(BojiColor.inkPrimary.opacity(0.28), lineWidth: 1.2)
                }
            }
        }
        .buttonStyle(.bojiTap)
        .disabled(isFuture)
        .accessibilityLabel("\(calendar.component(.day, from: date))日\(isToday ? "，今天" : "")")
    }

    private func textColor(isSelected: Bool, isFuture: Bool) -> Color {
        if isSelected { return BojiColor.invertedInk }
        return isFuture ? BojiColor.textTertiary.opacity(0.45) : BojiColor.textPrimary
    }

    private var footer: some View {
        HStack(spacing: 14) {
            HStack(spacing: 5) {
                Circle().fill(BojiColor.emerald).frame(width: 5, height: 5)
                Text("训练")
            }
            HStack(spacing: 5) {
                Circle().fill(Color.orange).frame(width: 5, height: 5)
                Text("饮食")
            }
            HStack(spacing: 5) {
                Circle().fill(Color.purple).frame(width: 5, height: 5)
                Text("日报")
            }
            Spacer()
            Button {
                BojiHaptics.selection()
                selectedDate = Date()
                let comps = calendar.dateComponents([.year, .month], from: Date())
                monthAnchor = calendar.date(from: comps) ?? monthAnchor
                dismiss()
            } label: {
                Text("回到今天")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(BojiColor.actionBlue)
            }
            .buttonStyle(.bojiTap)
        }
        .font(.caption2.weight(.medium))
        .foregroundStyle(BojiColor.textSecondary)
        .padding(.top, 2)
    }
}


// MARK: - BUILD170：食光海报模板（按名字做：拍立得是真的相纸，杂志是封面，竖版故事是一天的时间线）

struct BojiPosterArt {
    let image: UIImage
    let isCutout: Bool
    let tint: Color
    let caption: String
    let name: String
}

struct BojiPosterInfo {
    let title: String
    let periodLabel: String
    let range: String
    let issue: Int
    let endDate: Date
    let meals: Int
    let avgKcal: Int
    let proteinDays: Int
    let lines: [(String, String, Int)]
}

private enum BojiFoodPosterInk {
    static let ink = Color(red: 0.14, green: 0.12, blue: 0.11)
    static let muted = Color(red: 0.46, green: 0.42, blue: 0.38)
    static let tape: [Color] = [
        Color(red: 0.93, green: 0.78, blue: 0.70),
        Color(red: 0.76, green: 0.85, blue: 0.80),
        Color(red: 0.83, green: 0.80, blue: 0.92),
        Color(red: 0.95, green: 0.88, blue: 0.68)
    ]
}

/// 一张拍立得：白色相纸、底边加宽写手写注，相片区是贴纸 + 从食物取的柔和底色（抠不出来时直接是照片）。
private struct BojiPolaroidCard: View {
    let art: BojiPosterArt
    var width: CGFloat = 156
    var tape: Color

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                if art.isCutout {
                    LinearGradient(colors: [art.tint, art.tint.opacity(0.75)], startPoint: .top, endPoint: .bottom)
                    Image(uiImage: art.image)
                        .resizable()
                        .scaledToFit()
                        .padding(width * 0.08)
                        .shadow(color: .black.opacity(0.18), radius: 6, y: 4)
                } else {
                    Image(uiImage: art.image)
                        .resizable()
                        .scaledToFill()
                }
            }
            .frame(width: width - 16, height: width - 16)
            .clipped()
            Text(art.caption)
                .font(BojiEditorialFont.journalHand(size: width * 0.095))
                .foregroundStyle(BojiFoodPosterInk.ink.opacity(0.78))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 10)
                .padding(.bottom, 14)
                .padding(.horizontal, 2)
        }
        .padding(.horizontal, 8)
        .padding(.top, 8)
        .background(Color(red: 0.995, green: 0.993, blue: 0.985))
        .shadow(color: .black.opacity(0.18), radius: 7, x: 0, y: 5)
        .overlay(alignment: .top) {
            BojiWashiTape(color: tape, width: width * 0.38, height: 15)
                .rotationEffect(.degrees(-4))
                .offset(y: -7)
        }
    }
}

/// 拍立得：几张相纸错落贴在亚麻色桌面上。
struct BojiFoodPolaroidPoster: View {
    let info: BojiPosterInfo
    let art: [BojiPosterArt]

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.925, green: 0.890, blue: 0.835), Color(red: 0.880, green: 0.836, blue: 0.772)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            BojiJournalGrain(seed: 41, intensity: 1.4)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text(info.periodLabel)
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Text(info.range)
                        .font(.system(size: 13).monospacedDigit())
                }
                .foregroundStyle(BojiFoodPosterInk.muted)
                Text(info.title)
                    .font(.system(size: 28, weight: .semibold, design: .serif))
                    .foregroundStyle(BojiFoodPosterInk.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.top, 8)

                Spacer(minLength: 8)
                ZStack {
                    if art.isEmpty {
                        Text("这一期还没有带照片的餐")
                            .font(BojiEditorialFont.journalHand(size: 18))
                            .foregroundStyle(BojiFoodPosterInk.muted)
                    } else if art.count == 1 {
                        BojiPolaroidCard(art: art[0], width: 250, tape: BojiFoodPosterInk.tape[0])
                            .rotationEffect(.degrees(-3))
                    } else {
                        ForEach(Array(art.prefix(4).enumerated()), id: \.offset) { index, item in
                            BojiPolaroidCard(art: item, width: art.count == 2 ? 178 : 152, tape: BojiFoodPosterInk.tape[index % 4])
                                .rotationEffect(.degrees([-6.0, 5.0, 4.0, -5.0][index]))
                                .offset(polaroidOffset(index: index, count: min(4, art.count)))
                        }
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 360)
                Spacer(minLength: 8)

                HStack(alignment: .bottom, spacing: 18) {
                    stat("\(info.meals)", "餐")
                    stat(info.avgKcal > 0 ? "\(info.avgKcal)" : "—", "日均 kcal")
                    stat("\(info.proteinDays)", "天蛋白达标")
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        BojiBrandMark(size: 22)
                        Text("BOJI CLUB")
                            .font(.system(size: 8, weight: .semibold, design: .serif))
                            .tracking(1.8)
                            .foregroundStyle(BojiFoodPosterInk.muted)
                    }
                }
            }
            .padding(26)
        }
        .frame(width: 390, height: 600)
    }

    private func polaroidOffset(index: Int, count: Int) -> CGSize {
        switch count {
        case 2: return [CGSize(width: -62, height: -34), CGSize(width: 64, height: 46)][index]
        case 3: return [CGSize(width: -74, height: -78), CGSize(width: 76, height: -40), CGSize(width: -10, height: 92)][index]
        default: return [CGSize(width: -78, height: -88), CGSize(width: 80, height: -72), CGSize(width: -74, height: 92), CGSize(width: 82, height: 104)][index]
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 22, weight: .semibold, design: .serif).monospacedDigit()).foregroundStyle(BojiFoodPosterInk.ink)
            Text(label).font(.system(size: 11)).foregroundStyle(BojiFoodPosterInk.muted)
        }
    }
}

/// 杂志：一本美食杂志的封面——超大刊头、期号、主图贴纸压住刊头，左侧三条封面要点，右下条形码。
struct BojiFoodMagazinePoster: View {
    let info: BojiPosterInfo
    let art: [BojiPosterArt]

    private var hero: BojiPosterArt? { art.first }
    private var background: Color { hero?.tint ?? Color(red: 0.975, green: 0.958, blue: 0.928) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            background
            BojiJournalGrain(seed: 52, intensity: 0.7)
            // 刊头
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("NO.\(info.issue)")
                    Spacer()
                    Text(ClubDates.label(info.endDate, format: "yyyy.MM"))
                }
                .font(.system(size: 11, weight: .semibold, design: .serif))
                .tracking(1.6)
                .foregroundStyle(BojiFoodPosterInk.ink.opacity(0.7))
                Text("BOJI")
                    .font(.system(size: 112, weight: .black, design: .serif))
                    .tracking(-4)
                    .foregroundStyle(BojiFoodPosterInk.ink)
                    .padding(.top, -6)
                Text("FOOD ISSUE  食光特辑")
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(2.4)
                    .foregroundStyle(BojiFoodPosterInk.ink.opacity(0.7))
                    .padding(.top, -10)
            }
            .padding(.horizontal, 26)
            .padding(.top, 26)

            // 主图：压住刊头下半部分
            Group {
                if let hero {
                    if hero.isCutout {
                        Image(uiImage: hero.image)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 300, height: 300)
                            .shadow(color: .black.opacity(0.22), radius: 18, y: 14)
                    } else {
                        Image(uiImage: hero.image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 270, height: 270)
                            .clipShape(Circle())
                            .overlay(Circle().stroke(Color.white, lineWidth: 6))
                            .shadow(color: .black.opacity(0.18), radius: 14, y: 10)
                    }
                }
            }
            .rotationEffect(.degrees(-4))
            .position(x: 228, y: 300)

            // 封面要点
            VStack(alignment: .leading, spacing: 14) {
                coverLine("\(info.meals)", "餐", "本期收录")
                coverLine(info.avgKcal > 0 ? "\(info.avgKcal)" : "—", "kcal", "日均摄入")
                coverLine("\(info.proteinDays)", "天", "蛋白达标")
            }
            .padding(.leading, 26)
            .padding(.top, 220)

            // 底部：标题 + 条形码
            VStack(alignment: .leading, spacing: 0) {
                Spacer()
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(hero?.name ?? info.periodLabel)
                            .font(BojiEditorialFont.journalHand(size: 18))
                            .foregroundStyle(BojiFoodPosterInk.ink.opacity(0.8))
                            .lineLimit(1)
                        Text(info.title)
                            .font(.system(size: 22, weight: .semibold, design: .serif))
                            .foregroundStyle(BojiFoodPosterInk.ink)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        Text(info.range)
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(BojiFoodPosterInk.ink.opacity(0.6))
                    }
                    Spacer(minLength: 12)
                    barcode
                }
            }
            .padding(26)
        }
        .frame(width: 390, height: 600)
        .clipped()
    }

    private func coverLine(_ value: String, _ unit: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value).font(.system(size: 28, weight: .bold, design: .serif).monospacedDigit())
                Text(unit).font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(BojiFoodPosterInk.ink)
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(BojiFoodPosterInk.ink.opacity(0.65))
        }
    }

    private var barcode: some View {
        let widths: [CGFloat] = [1, 2, 1, 1, 3, 1, 2, 1, 1, 2, 3, 1, 1, 2, 1, 3, 1, 1, 2, 1, 2, 1]
        return VStack(spacing: 3) {
            HStack(spacing: 1.2) {
                ForEach(Array(widths.enumerated()), id: \.offset) { _, w in
                    Rectangle().fill(BojiFoodPosterInk.ink).frame(width: w, height: 34)
                }
            }
            Text(String(format: "%03d", info.issue % 1000) + " BOJI")
                .font(.system(size: 7, weight: .semibold, design: .monospaced))
                .foregroundStyle(BojiFoodPosterInk.ink)
        }
        .padding(6)
        .background(Color.white)
    }
}

/// 竖版故事（9:16）：大号日期、主图贴纸带柔光、手写一句、当天每一餐的时间线。
struct BojiFoodStoryPoster: View {
    let info: BojiPosterInfo
    let art: [BojiPosterArt]

    private var tint: Color { art.first?.tint ?? Color(red: 0.975, green: 0.958, blue: 0.928) }

    var body: some View {
        ZStack {
            LinearGradient(colors: [tint, Color(red: 0.985, green: 0.975, blue: 0.955)], startPoint: .top, endPoint: .bottom)
            BojiJournalGrain(seed: 63, intensity: 0.8)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text(ClubDates.label(info.endDate, format: "M.d"))
                        .font(.system(size: 56, weight: .semibold, design: .serif).monospacedDigit())
                        .foregroundStyle(BojiFoodPosterInk.ink)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ClubDates.label(info.endDate, format: "EEEE"))
                        Text(info.periodLabel)
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(BojiFoodPosterInk.muted)
                    Spacer()
                }

                ZStack {
                    Circle()
                        .fill(RadialGradient(colors: [Color.white.opacity(0.85), Color.white.opacity(0)], center: .center, startRadius: 10, endRadius: 150))
                        .frame(width: 300, height: 300)
                    if let hero = art.first {
                        if hero.isCutout {
                            Image(uiImage: hero.image)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 250, height: 250)
                                .shadow(color: .black.opacity(0.2), radius: 16, y: 12)
                        } else {
                            Image(uiImage: hero.image)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 230, height: 230)
                                .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
                                .shadow(color: .black.opacity(0.18), radius: 14, y: 10)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 270)
                .padding(.top, 6)

                Text("今天吃了 \(info.meals) 餐，好好吃饭也是训练。")
                    .font(BojiEditorialFont.journalHand(size: 18))
                    .foregroundStyle(BojiFoodPosterInk.ink.opacity(0.85))
                    .lineLimit(2)
                    .padding(.top, 4)

                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(info.lines.prefix(5).enumerated()), id: \.offset) { index, line in
                        HStack(alignment: .center, spacing: 12) {
                            VStack(spacing: 0) {
                                Rectangle().fill(BojiFoodPosterInk.ink.opacity(index == 0 ? 0 : 0.15)).frame(width: 1, height: 10)
                                Circle().fill(BojiFoodPosterInk.ink.opacity(0.75)).frame(width: 7, height: 7)
                                Rectangle().fill(BojiFoodPosterInk.ink.opacity(index == min(4, info.lines.count - 1) ? 0 : 0.15)).frame(width: 1, height: 10)
                            }
                            Text(line.0)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(BojiFoodPosterInk.muted)
                                .frame(width: 34, alignment: .leading)
                            Text(line.1)
                                .font(.system(size: 15, weight: .medium, design: .serif))
                                .foregroundStyle(BojiFoodPosterInk.ink)
                                .lineLimit(1)
                            Spacer(minLength: 6)
                            Text("\(line.2)")
                                .font(.system(size: 13, weight: .semibold, design: .serif).monospacedDigit())
                                .foregroundStyle(BojiFoodPosterInk.ink.opacity(0.8))
                        }
                    }
                }
                .padding(.top, 16)

                Spacer(minLength: 0)

                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(info.title)
                            .font(.system(size: 15, weight: .semibold, design: .serif))
                            .foregroundStyle(BojiFoodPosterInk.ink)
                        Text(info.avgKcal > 0 ? "日均 \(info.avgKcal) kcal  蛋白达标 \(info.proteinDays) 天" : "蛋白达标 \(info.proteinDays) 天")
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(BojiFoodPosterInk.muted)
                    }
                    Spacer()
                    BojiBrandMark(size: 24)
                }
            }
            .padding(28)
        }
        .frame(width: 360, height: 640)
    }
}

// MARK: - BUILD169：卷页翻页容器
/// 包一层 UIPageViewController(.pageCurl)。页面按需创建，翻页时同步 `current`。
struct BojiPageCurlView: UIViewControllerRepresentable {
    let pageCount: Int
    @Binding var current: Int
    let page: (Int) -> AnyView

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIViewController(context: Context) -> UIPageViewController {
        let controller = UIPageViewController(transitionStyle: .pageCurl, navigationOrientation: .horizontal,
                                              options: [.spineLocation: UIPageViewController.SpineLocation.min.rawValue])
        controller.isDoubleSided = false
        controller.dataSource = context.coordinator
        controller.delegate = context.coordinator
        controller.view.backgroundColor = .clear
        let start = min(max(0, current), max(0, pageCount - 1))
        controller.setViewControllers([context.coordinator.controller(at: start)], direction: .forward, animated: false)
        return controller
    }

    func updateUIViewController(_ controller: UIPageViewController, context: Context) {
        context.coordinator.parent = self
        guard let visible = controller.viewControllers?.first as? PageHost, visible.index != current,
              (0..<pageCount).contains(current) else { return }
        controller.setViewControllers([context.coordinator.controller(at: current)],
                                      direction: current > visible.index ? .forward : .reverse, animated: true)
    }

    final class PageHost: UIHostingController<AnyView> {
        var index = 0
    }

    final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
        var parent: BojiPageCurlView
        init(parent: BojiPageCurlView) { self.parent = parent }

        func controller(at index: Int) -> PageHost {
            let host = PageHost(rootView: parent.page(index))
            host.index = index
            host.view.backgroundColor = UIColor(Color.appBackground)
            return host
        }

        func pageViewController(_ pageViewController: UIPageViewController, viewControllerBefore viewController: UIViewController) -> UIViewController? {
            guard let host = viewController as? PageHost, host.index > 0 else { return nil }
            return controller(at: host.index - 1)
        }

        func pageViewController(_ pageViewController: UIPageViewController, viewControllerAfter viewController: UIViewController) -> UIViewController? {
            guard let host = viewController as? PageHost, host.index + 1 < parent.pageCount else { return nil }
            return controller(at: host.index + 1)
        }

        func pageViewController(_ pageViewController: UIPageViewController, didFinishAnimating finished: Bool,
                                previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
            guard completed, let host = pageViewController.viewControllers?.first as? PageHost else { return }
            BojiHaptics.tick()
            parent.current = host.index
        }
    }
}

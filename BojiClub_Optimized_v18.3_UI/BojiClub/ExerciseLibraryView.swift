import CryptoKit
import SwiftUI
import UIKit
import ImageIO

struct LibraryExercise: Identifiable, Codable, Hashable {
    let id: String
    let name: String
    let bodyPart: String
    let equipment: String
    let target: String
    let muscleGroup: String
    let secondaryMuscles: [String]
    let imageURL: String?
    let gifURL: String?
    var phonetic215: String? = nil
    var trainingTypeZH: String? = nil
    var suggestedRecordingUnit: String? = nil
    var nameZH: String? = nil
    var isUnilateral: Bool? = nil
    var searchAliasesZH: [String]? = nil
    var customID: UUID? { id.hasPrefix("custom-") ? UUID(uuidString: String(id.dropFirst(7))) : nil }
    var displayName: String { nameZH?.isEmpty == false ? nameZH! : ExerciseNames.display(name, id: id) }
    var equipmentZH: String? = nil
    var equipmentLabel: String { equipmentZH ?? equipmentName(equipment) }
    var muscleLabel: String { trainingTypeZH == "有氧" ? "心肺耐力" : muscleName(target.isEmpty ? bodyPart : target) }

    enum CodingKeys: String, CodingKey {
        case id, name, equipment, target, phonetic215
        case trainingTypeZH = "training_type_zh"
        case suggestedRecordingUnit = "suggested_recording_unit"
        case equipmentZH = "equipment_zh"
        case nameZH = "name_zh"
        case isUnilateral = "is_unilateral"
        case searchAliasesZH = "search_aliases_zh"
        case bodyPart = "body_part"
        case muscleGroup = "muscle_group"
        case secondaryMuscles = "secondary_muscles"
        case imageURL = "image_url"
        case gifURL = "gif_url"
    }
}

struct LibraryExerciseDetail: Codable {
    let id: String
    let catalogVisible: Bool
    let name: String
    let bodyPart: String
    let equipment: String
    let target: String
    let muscleGroup: String
    let secondaryMuscles: [String]
    let imageURL: String?
    let gifURL: String?
    let instructions: String
    let instructionSteps: [String]
    var trainingTypeZH: String? = nil
    var suggestedRecordingUnit: String? = nil
    var nameZH: String? = nil
    var isUnilateral: Bool? = nil
    var searchAliasesZH: [String]? = nil
    var copyReviewNeeded: Bool? = nil
    var equipmentZH: String? = nil

    enum CodingKeys: String, CodingKey {
        case id, name, equipment, target
        case trainingTypeZH = "training_type_zh"
        case suggestedRecordingUnit = "suggested_recording_unit"
        case catalogVisible = "catalog_visible"
        case nameZH = "name_zh", instructions
        case isUnilateral = "is_unilateral"
        case searchAliasesZH = "search_aliases_zh"
        case copyReviewNeeded = "copy_review_needed"
        case equipmentZH = "equipment_zh"
        case bodyPart = "body_part"
        case muscleGroup = "muscle_group"
        case secondaryMuscles = "secondary_muscles"
        case imageURL = "image_url"
        case gifURL = "gif_url"
        case instructionSteps = "instruction_steps"
    }
}

fileprivate struct LibraryPage: Decodable {
    let total: Int
    let items: [LibraryExercise]
}

enum ExerciseLibraryAPI {
    private static let base: URL? = {
        #if DEBUG
        if let override = ProcessInfo.processInfo.environment["BOJI_EXERCISE_BASE_URL"], let url = URL(string: override), ["https", "http"].contains(url.scheme ?? "") { return url }
        #endif
        if let configured = Bundle.main.object(forInfoDictionaryKey: "ExerciseAPIBaseURL") as? String, let url = URL(string: configured), url.scheme == "https" { return url }
        return URL(string: "https://api.bojiclub.fun")
    }()
    static func mediaURL(_ value: String?) -> URL? {
        guard let value, let url = URL(string: value) else { return nil }
        if ["dongzuo.gongxiang.cloud", Routes215.address, Routes215.domain].contains(url.host ?? ""), url.path.hasPrefix("/media/"), let base {
            var mapped = URLComponents(url: base, resolvingAgainstBaseURL: false)
            let original = URLComponents(url: url, resolvingAgainstBaseURL: false)
            mapped?.percentEncodedPath = original?.percentEncodedPath ?? url.path
            mapped?.percentEncodedQuery = original?.percentEncodedQuery
            return mapped?.url
        }
        return url
    }

    private static let aliases: [String: String] = [
        "杠铃深蹲": "barbell squat",
        "深蹲": "squat",
        "徒手深蹲": "bodyweight squat",
        "自重深蹲": "bodyweight squat",
        "高脚杯深蹲": "goblet squat",
        "杠铃卧推": "barbell bench press",
        "卧推": "bench press",
        "哑铃卧推": "dumbbell bench press",
        "上斜哑铃卧推": "incline dumbbell bench press",
        "跪姿俯卧撑": "knee push up",
        "俯卧撑": "push up",
        "坐姿划船": "seated cable row",
        "划船": "row",
        "单臂哑铃划船": "one arm dumbbell row",
        "哑铃划船": "dumbbell row",
        "罗马尼亚硬拉": "romanian deadlift",
        "硬拉": "deadlift",
        "哑铃推举": "dumbbell shoulder press",
        "肩推": "shoulder press",
        "哑铃弯举": "dumbbell curl",
        "弯举": "curl",
        "平板支撑": "plank",
        "臀桥": "glute bridge",
        "弓步蹲": "lunge",
        "卷腹": "crunch",
    ]

    static func lookupQueries(for value: String) -> [String] {
        let raw = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return [""] }
        // v28：服务端已上线 1337 动作混合模糊搜索引擎（俗称 + 错别字 + 拼音/首字母 + 多词乱序 + 主流动作提权），
        // 优先把原词直接发给服务端，再用本地民间词表做补充兜底。
        var candidates: [String] = [raw]
        if let local = ExerciseAliases.catalogName(for: raw), local != raw, !raw.allSatisfy({ $0.isASCII }) {
            candidates.append(local)
        }
        if raw.allSatisfy({ $0.isASCII }) {
            let key = ExerciseAliases.normalized(raw)
            if let official = ExerciseAliases.canonical.first(where: { ExerciseAliases.normalized($0.key) == key })?.value {
                candidates.append(official)
                if let en = aliases[official] { candidates.append(en) }
            }
        } else {
            for chinese in ExerciseAliases.expandedChinese(for: raw) {
                candidates.append(chinese)
                if let english = aliases[chinese] { candidates.append(english) }
            }
            if let alias = aliases[raw] { candidates.append(alias) }
        }
        var seen = Set<String>()
        return candidates.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    static func preferredQuery(for value: String) -> String {
        lookupQueries(for: value).first ?? value
    }

    fileprivate static func page(_ query: String, bodyPart: String = "", limit: Int = 40, offset: Int = 0, trainingType: String = "") async throws -> LibraryPage {
        let local = try? await Catalog215.shared.page(lookupQueries(for: query), part: bodyPart, type: trainingType, equipment: "", limit: limit, offset: offset)
        if let local, local.total > 0 || query.isEmpty { return local }
        return try await remote215(query, bodyPart: bodyPart, limit: limit, offset: offset, trainingType: trainingType)
    }
    fileprivate static func remote215(_ query: String, bodyPart: String, limit: Int, offset: Int, trainingType: String) async throws -> LibraryPage {
        guard let base,
              var components = URLComponents(url: base.appending(path: "/api/v1/exercises"), resolvingAgainstBaseURL: false) else {
            throw URLError(.badURL)
        }
        components.queryItems = [URLQueryItem(name: "q", value: query), URLQueryItem(name: "limit", value: String(limit)), URLQueryItem(name: "offset", value: String(offset))]
        for alias in lookupQueries(for: query).dropFirst().prefix(5) { components.queryItems?.append(URLQueryItem(name: "alias", value: alias)) }
        if !bodyPart.isEmpty { components.queryItems?.append(URLQueryItem(name: "body_part", value: bodyPart)) }
        if !trainingType.isEmpty { components.queryItems?.append(URLQueryItem(name: "training_type", value: trainingType)) }
        guard let url = components.url else { throw URLError(.badURL) }
        let page: LibraryPage = try await get(url)
        return page
    }

    static func search(_ query: String, bodyPart: String = "", limit: Int = 40) async throws -> [LibraryExercise] {
        try await page(query, bodyPart: bodyPart, limit: limit).items
    }

    static func resolve(_ value: String, bodyPart: String = "", limit: Int = 40) async throws -> [LibraryExercise] {
        try await search(value, bodyPart: bodyPart, limit: limit)
    }

    static func verifiedMovement(_ query: String) async throws -> LibraryExercise? {
        struct Resolution: Decodable { let item: LibraryExercise? }
        guard let base,
              var components = URLComponents(url: base.appending(path: "/api/v1/resolve"), resolvingAgainstBaseURL: false) else {
            throw URLError(.badURL)
        }
        components.queryItems = [URLQueryItem(name: "q", value: query)]
        guard let url = components.url else { throw URLError(.badURL) }
        let response: Resolution = try await get(url)
        return response.item
    }

    static func local215(_ id: String) async -> LibraryExercise? {
        try? await Catalog215.shared.item(id)
    }
    static func detail(_ id: String) async throws -> LibraryExerciseDetail {
        guard id.range(of: #"^[0-9A-Za-z_-]{1,64}$"#, options: .regularExpression) != nil else {
            throw URLError(.badURL)
        }
        guard let base,
              var components = URLComponents(url: base.appending(path: "/api/v1/exercises/\(id)"), resolvingAgainstBaseURL: false) else {
            throw URLError(.badURL)
        }
        components.queryItems = [URLQueryItem(name: "lang", value: "zh")]
        guard let url = components.url else { throw URLError(.badURL) }
        return try await get(url)
    }

    private static func get<T: Decodable>(_ url: URL) async throws -> T {
        let data = try await LibraryMedia215.shared.bytes(url, persist: url.path.hasPrefix("/api/v1/exercises/"))
        return try JSONDecoder().decode(T.self, from: data)
    }
}

extension CustomExercise {
    var libraryItem: LibraryExercise {
        LibraryExercise(id: "custom-" + id.uuidString.lowercased(), name: name, bodyPart: bodyPart, equipment: equipment, target: muscle, muscleGroup: muscle, secondaryMuscles: [], imageURL: nil, gifURL: nil, nameZH: name, equipmentZH: equipment.isEmpty ? "器械未指定" : equipment)
    }
}

/// BUILD183 #16：动作库底部托盘的提交按钮。
struct B183LibraryCommit {
    let title: String
    let action: () -> Void
}

struct ExerciseLibraryView: View {
    @EnvironmentObject private var store: AppStore
    let date: Date
    let added: () -> Void
    let selectionAction: ((LibraryExercise) -> Void)?
    /// 独立页面/弹层自带纵向滚动；被父级 ScrollView 复用时关闭，避免双滚动。
    let embedded: Bool
    var selectedIDs: Set<String> = []
    /// BUILD183 #16：底部「已选」托盘右边的提交按钮（例如「加入训练 →」）；nil 时托盘只显示「清空」。
    var trayCommit: B183LibraryCommit? = nil
    @State private var query = ""

    init(date: Date, selectionAction: ((LibraryExercise) -> Void)? = nil, initialQuery: String = "", embedded: Bool = false, selectedIDs: Set<String> = [], trayCommit: B183LibraryCommit? = nil, added: @escaping () -> Void) {
        self.date = date; self.added = added; self.selectionAction = selectionAction
        self.embedded = embedded; self.selectedIDs = selectedIDs; self.trayCommit = trayCommit
        _query = State(initialValue: initialQuery)
    }
    @State private var bodyPart = ""
    @State private var trainingType = ""
    @State private var equipmentFilter = ""
    @State private var section = "推荐动作"
    @State private var customEditor: CustomExercise?
    @State private var creating = false
    @State private var pendingCustom: CustomExercise?
    @State private var deletingCustom: CustomExercise?
    @State private var confirmingDelete = false
    @State private var owner: Int?
    @State private var items: [LibraryExercise] = []
    @State private var total = 0
    // 联想词的结果可能与主查询重合，下一页只按主查询已读取的条数偏移。
    @State private var primaryOffset = 0
    @State private var queryTicket = UUID()
    @State private var loadedQueryKey: String? = nil
    @State private var cachedPickerGroups: [PickerGroup] = []
    @State private var selected: LibraryExercise?
    @State private var loading = false
    @State private var error: String?
    @State private var showFilterSheet = false
    /// #6：选动作模式（训练中加动作 / 训练包选动作 / 建训选动作）用新的「左侧部位栏 + 双列大图」布局。
    @State private var pickerCategory = "推荐"
    @State private var pickedCache: [String: LibraryExercise] = [:]
    /// BUILD169：收藏的动作（按动作库 ID 存在本机）。
    @AppStorage("boji.library.favorites.v1") private var favoritesRaw = ""
    private var favoriteIDs: Set<String> { Set(favoritesRaw.split(separator: "|").map(String.init)) }
    private func toggleFavorite(_ item: LibraryExercise) {
        var ids = favoriteIDs
        if ids.contains(item.id) { ids.remove(item.id) } else { ids.insert(item.id) }
        favoritesRaw = ids.sorted().joined(separator: "|")
        BojiHaptics.selection()
    }

    private var currentQueryKey: String {
        section + "|" + query + "|" + bodyPart + "|" + trainingType + "|" + equipmentFilter
    }

    private var activeFilterCount: Int {
        var count = 0
        if !bodyPart.isEmpty { count += 1 }
        if !equipmentFilter.isEmpty { count += 1 }
        if !trainingType.isEmpty { count += 1 }
        return count
    }

    private let parts = ["", "chest", "back", "shoulders", "upper arms", "upper legs", "glutes", "lower legs", "waist", "cardio"]
    private let equipmentOptions = ["", "杠铃", "哑铃", "固定器械", "拉力器", "徒手", "壶铃"]

    var body: some View {
        presentedLibrary
            .clubKeyboardDone()
            .bojiOnChange(of: store.stateVersion, initial: true) { _, _ in rebuildExerciseStats() }
        .bojiOnChange(of: pickerGroupVersionKey, initial: true) { _, _ in rebuildPickerGroups() }
    }

    private var pickerGroupVersionKey: String {
        "\(section)|\(pickerCategory)|\(bodyPart)|\(equipmentFilter)|\(query)|\(favoritesRaw)|\(items.count)|\(total)|\(loadedQueryKey ?? "")|\(store.stateVersion)"
    }

    private var libraryContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            BojiGlassSegmentedBar(
                selection: $section,
                options: [("推荐动作", "推荐动作库"), ("我的动作", "我的自建")]
            )

            if embedded {
                HStack(spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(BojiColor.textSecondary)
                        TextField("搜索动作、肌群或器械…", text: $query)
                            .font(.subheadline)
                            .accessibilityIdentifier("exercise-search")
                        if !query.isEmpty {
                            Button {
                                query = ""
                                BojiHaptics.light()
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(BojiColor.textTertiary)
                            }
                            .buttonStyle(.bojiTap)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                    Button {
                        creating = true
                        customEditor = CustomExercise(name: query.trimmingCharacters(in: .whitespacesAndNewlines))
                    } label: {
                        Image(systemName: "plus")
                            .font(.subheadline.weight(.semibold))
                            .frame(width: 36, height: 36)
                            .foregroundStyle(BojiColor.invertedInk)
                            .background(BojiColor.inkPrimary, in: Circle())
                    }
                    .buttonStyle(.bojiTap)
                    .accessibilityLabel("创建我的动作")
                    .accessibilityIdentifier("exercise-create-custom")
                }
            }

            if section == "我的动作" {
                personalList
            } else {
                recommendedList
            }
        }
    }

    private var filteredItems: [LibraryExercise] {
        guard !equipmentFilter.isEmpty else { return items }
        return items.filter { $0.equipmentLabel.localizedCaseInsensitiveContains(equipmentFilter) }
    }

    // BUILD181 #4：这两个统计原来每次 body 求值都遍历全部历史日（全表扫描），
    // 历史记录多时进页面/滚动都会卡主线程。改为按 stateVersion 缓存，数据未变直接复用。
    /// BUILD185 #20：一起记下这个动作最近一次的记录（带 libraryID / 图片），卡片才能显示动作图。
    @State private var cachedRecentFrequent: [(name: String, muscle: String, bestWeight: Double, exercise: Exercise)] = []
    @State private var cachedAllTimeBest: [String: Double] = [:]
    private var recentFrequentExercises: [(name: String, muscle: String, bestWeight: Double, exercise: Exercise)] { cachedRecentFrequent }
    private var allTimeBestWeightByName: [String: Double] { cachedAllTimeBest }

    private func rebuildExerciseStats() {
        var counts: [String: (count: Int, name: String, muscle: String, best: Double, exercise: Exercise, key: String)] = [:]
        var bestByName: [String: Double] = [:]
        for (dayKey, day) in store.state.days {
            for ex in day.exercises {
                let done = ex.sets.filter(\.validCompletion)
                if !done.isEmpty {
                    let best = done.map(\.weight).max() ?? 0
                    let cur = counts[ex.displayName]
                    // 代表记录：优先有图片 / libraryID 的，同等条件取日期最近的。
                    func score(_ e: Exercise) -> Int { ((e.imageURL ?? e.gifURL) != nil ? 2 : 0) + (e.libraryID != nil ? 1 : 0) }
                    let keep: (Exercise, String) = {
                        guard let cur else { return (ex, dayKey) }
                        if score(ex) != score(cur.exercise) { return score(ex) > score(cur.exercise) ? (ex, dayKey) : (cur.exercise, cur.key) }
                        return dayKey > cur.key ? (ex, dayKey) : (cur.exercise, cur.key)
                    }()
                    counts[ex.displayName] = ((cur?.count ?? 0) + 1, ex.displayName, ex.muscle.isEmpty ? "综合" : ex.muscle, max(cur?.best ?? 0, best), keep.0, keep.1)
                }
                let timedBest = ex.sets.filter { $0.validCompletion && $0.durationSeconds == nil }.map(\.weight).max() ?? 0
                if timedBest > (bestByName[ex.displayName] ?? 0) { bestByName[ex.displayName] = timedBest }
            }
        }
        cachedRecentFrequent = counts.values.sorted { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }
            .prefix(6).map { ($0.name, $0.muscle, $0.best, $0.exercise) }
        cachedAllTimeBest = bestByName
    }

    @ViewBuilder private var recommendedList: some View {
        // 最近常练快捷栏
        let recent = recentFrequentExercises
        if !recent.isEmpty && query.isEmpty && bodyPart.isEmpty && equipmentFilter.isEmpty && trainingType.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("最近常练")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(BojiColor.textSecondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(recent, id: \.name) { entry in
                            let isOn = selecting && isRecentSelected(entry.exercise)
                            Button {
                                // BUILD191 #2：直接选中这个动作，不再填进搜索框。
                                pickRecent(entry)
                            } label: {
                                HStack(spacing: 6) {
                                    Text(entry.name)
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(BojiColor.textPrimary)
                                    if entry.bestWeight > 0 {
                                        Text("\(entry.bestWeight.formatted(.number.precision(.fractionLength(0...1))))kg")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(BojiColor.emerald)
                                    }
                                    if isOn {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.caption)
                                            .foregroundStyle(BojiColor.textPrimary)
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(isOn ? BojiColor.textPrimary : BojiColor.borderHairline, lineWidth: isOn ? 1.5 : 1))
                            }
                            .buttonStyle(.bojiTap)
                            .accessibilityValue(selecting ? (isOn ? "已选择" : "未选择") : "")
                        }
                    }
                }
            }
        }

        HStack {
            Text("动作库（\(filteredItems.count) / \(total)）")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(BojiColor.textTertiary)
            Spacer()
            if activeFilterCount > 0 || !query.isEmpty {
                Button("重置筛选") {
                    query = ""; bodyPart = ""; trainingType = ""; equipmentFilter = ""
                    BojiHaptics.light()
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(BojiColor.textPrimary)
            }
        }

        if loading && items.isEmpty {
            ClubLoadingSkeleton(title: "正在加载动作库…", rows: 3)
        } else if loading {
            ClubLoadingCard(title: "正在加载更多动作…")
        }
        if let error {
            Text(error).font(.caption).foregroundStyle(BojiColor.textSecondary)
        }
        if !loading && error == nil && filteredItems.isEmpty {
            BojiGlassCard {
                HStack(spacing: 12) {
                    BojiLottieBadge(asset: .emptyOrbit, size: 46)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("没有找到符合条件的动作")
                            .font(.subheadline.weight(.semibold))
                        Text("试试更短的关键词，或点击下方清除筛选条件。")
                            .font(.caption)
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                }
                if !query.isEmpty || !bodyPart.isEmpty || !trainingType.isEmpty || !equipmentFilter.isEmpty {
                    Button("清除搜索与筛选") {
                        query = ""; bodyPart = ""; trainingType = ""; equipmentFilter = ""
                    }
                    .buttonStyle(SecondaryButton())
                }
            }
        }

        let bestWeights = allTimeBestWeightByName
        // BUILD169：没有搜索和筛选时，收藏的动作排在最前面。
        let favorites = favoriteIDs
        let ordered = (query.isEmpty && activeFilterCount == 0)
            ? filteredItems.filter { favorites.contains($0.id) } + filteredItems.filter { !favorites.contains($0.id) }
            : filteredItems
        LazyVStack(spacing: 8) {
            ForEach(ordered) { item in
                recommendedRow(item, bestWeight: bestWeights[item.displayName])
            }
        }

        if items.count < total {
            Button(loading ? "加载中…" : "加载更多动作 (\(total - items.count))") {
                Task { await fetchPage(reset: false) }
            }
            .buttonStyle(SecondaryButton())
            .disabled(loading)
        }
        if error != nil {
            Button("重新加载") { Task { await fetchPage(reset: true) } }
                .buttonStyle(SecondaryButton())
                .disabled(loading)
        }
    }

    private func recommendedRow(_ item: LibraryExercise, bestWeight: Double?) -> some View {
        HStack(spacing: 10) {
            Button {
                if let selectionAction { selectionAction(item) } else { selected = item }
                BojiHaptics.light()
            } label: {
                HStack(spacing: 12) {
                    if ExerciseMediaPolicy.thirdPartyDemoEnabled, let imageURL = item.imageURL, !imageURL.isEmpty {
                        BojiThumbImage(urlString: imageURL, fallback: item.displayName)
                            .frame(width: 40, height: 40)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(item.displayName)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(BojiColor.textPrimary)
                                .lineLimit(1)
                            if let bestWeight, bestWeight > 0 {
                                Text("PR \(bestWeight.formatted(.number.precision(.fractionLength(0...1))))kg")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(BojiColor.emerald)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(BojiColor.emerald.opacity(0.12), in: Capsule())
                            }
                        }
                        Text(partName(item.bodyPart) + "  " + item.equipmentLabel + (item.trainingTypeZH.map { "  \($0)" } ?? ""))
                            .font(.caption2)
                            .foregroundStyle(BojiColor.textSecondary)
                            .lineLimit(1)
                        // #8：备注国内常用叫法，方便认出动作。
                        let nick = ExerciseAliases.nicknames(for: item.displayName)
                        if !nick.isEmpty {
                            Text("又叫 " + nick.joined(separator: " / "))
                                .font(.caption2)
                                .foregroundStyle(BojiColor.textTertiary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                    if favoriteIDs.contains(item.id) {
                        Image(systemName: "star.fill")
                            .font(.caption)
                            .foregroundStyle(Color.orange)
                            .accessibilityLabel("已收藏")
                    }
                    if selectionAction != nil {
                        Image(systemName: selectedIDs.contains(item.id) ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(selectedIDs.contains(item.id) ? BojiColor.emerald : BojiColor.textTertiary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.bojiTap)

            if selectionAction == nil {
                Button {
                    if store.addExercise(item, on: date) {
                        BojiHaptics.success()
                        added()
                    } else {
                        error = store.takeMessage(fallback: "加入失败，请重试")
                    }
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.title3)
                        .foregroundStyle(BojiColor.inkPrimary)
                        .frame(width: 34, height: 34)
                }
                .buttonStyle(.bojiTap)
                .accessibilityLabel("加入 \(item.displayName)")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: ListMetrics.cardCornerRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(BojiColor.borderHairline, lineWidth: 1))
        .contextMenu {
            Button { toggleFavorite(item) } label: {
                Label(favoriteIDs.contains(item.id) ? "取消收藏" : "收藏这个动作", systemImage: favoriteIDs.contains(item.id) ? "star.slash" : "star")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("library-exercise-" + item.id)
        .accessibilityValue(selectedIDs.contains(item.id) ? "已选择" : "未选择")
    }

    private var presentedLibrary: some View {
        Group {
            if pickerMode {
                pickerLayout
            } else if embedded {
                LazyVStack(spacing: 12) { libraryContent }
            } else {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        libraryContent
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 28)
                }
                .scrollDismissesKeyboard(.interactively)
                .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索动作、肌群或器械…")
            }
        }
        .background(Color.appBackground.ignoresSafeArea())
        .toolbar {
            if !embedded && !pickerMode {
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 8) {
                        Button {
                            showFilterSheet = true
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: activeFilterCount > 0 ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                                if activeFilterCount > 0 {
                                    Text("\(activeFilterCount)")
                                        .font(.caption2.bold())
                                }
                            }
                        }
                        .accessibilityLabel("动作筛选")

                        Button {
                            creating = true
                            customEditor = CustomExercise(name: query.trimmingCharacters(in: .whitespacesAndNewlines))
                        } label: {
                            Image(systemName: "plus")
                        }
                        .accessibilityLabel("创建我的动作")
                        .accessibilityIdentifier("exercise-create-custom")
                    }
                }
            }
        }
        // BUILD197-v13-fix：ExerciseLibraryView 被用在很多地方，有的调用方自己是被 push 的
        // （比如 BojiPlanWorkbench197 → WeeklyDayEditorView → 这里），即使这些调用方外层用的是普通
        // NavigationStack 包这一页（NavigationStack 不认识项目自己定义的环境值，只会原样往下传），
        // 这两个环境值也会一路传到这个筛选弹窗，让它的 ClubNavigationStack132 以为自己已经在导航栈里，
        // 建不出自己的导航栏——筛选弹窗会没有标题和「关闭」按钮。在这唯一的调用点统一复位，
        // 不用去逐个修外层那些调用方。
        .sheet(isPresented: $showFilterSheet) {
            ExerciseFilterSheet(
                bodyPart: $bodyPart,
                equipmentFilter: $equipmentFilter,
                trainingType: $trainingType,
                parts: parts,
                equipmentOptions: equipmentOptions,
                partName: partName
            )
            .environment(\.clubEmbeddedNavigation132, false)
            .environment(\.clubPushed132, false)
        }
        .onAppear { if owner == nil { owner = store.editingAccountID } }
        .bojiOnChange(of: store.editingAccountID) { _, id in if owner != id { customEditor = nil; pendingCustom = nil; selected = nil; deletingCustom = nil; error = "账号已变化，请重新打开动作库。" } }
        .task(id: currentQueryKey) {
            let key = currentQueryKey
            guard section == "推荐动作" else { queryTicket = UUID(); loading = false; error = nil; return }
            // v28-fix：从动作详情返回时 SwiftUI 会重新触发 .task(id:)，条件未变且已加载过则直接复用当前列表，
            // 不清空 items，避免 ScrollView 高度归零跳回顶部并丢失已翻页内容。
            if loadedQueryKey == key && error == nil { return }
            do {
                if loadedQueryKey != nil && !query.isEmpty { try await Task.sleep(for: .milliseconds(65)) }
                await fetchPage(reset: true)
            } catch { }
        }
        .sheet(item: $customEditor, onDismiss: { if let item = pendingCustom { pendingCustom = nil; useCustom(item) } }) { item in
            CustomExerciseEditor(initial: item, owner: owner) { saved in if creating { pendingCustom = saved }; section = "我的动作"; query = "" }
        }
        .confirmationDialog("从我的动作中删除？", isPresented: $confirmingDelete, titleVisibility: .visible, presenting: deletingCustom) { item in
            Button("删除个人动作", role: .destructive) { guard owner != nil, owner == store.editingAccountID else { error = "账号已变化。"; return }; if !store.deleteCustomExercise(item.id) { error = store.takeMessage() } }
            Button("取消", role: .cancel) { }
        } message: { _ in Text("已经加入计划或训练记录的动作会保留。") }
        // BUILD196 #11：动作详情改为 push。
        .bojiPush(item: $selected) { item in
            LibraryExerciseDetailView(item: item, date: date) { added() }
        }
    }


    // MARK: - #6 选动作新布局
    // 参考截图取其精华：左侧部位栏（一级部位一眼可见、单手可点）+ 顶部器械胶囊 + 双列大图卡（看图认动作）
    // + 卡片右上角勾选、左上角 ⓘ 看要领 + 顶部「已选」托盘（点一下即可移除）。
    // 去其糟粕：不做右侧字母索引（中文动作名按器械分组意义不大）、不做多级子部位（服务端没有可靠的细分字段）。

    /// 独立页面一律用新布局：选动作模式点卡片=勾选；浏览模式（训练页「动作库」）点卡片=看详情 / 加入训练。
    private var pickerMode: Bool { !embedded }
    private var selecting: Bool { selectionAction != nil }

    private let pickerCategories: [(title: String, part: String)] = [
        ("推荐", ""), ("收藏", "favorites"), ("胸", "chest"), ("背", "back"), ("肩", "shoulders"),
        ("手臂", "upper arms"), ("大腿", "upper legs"), ("臀", "glutes"), ("小腿", "lower legs"),
        ("核心", "waist"), ("有氧", "cardio"), ("我的", "mine")
    ]

    private func selectCategory(_ category: (title: String, part: String)) {
        guard pickerCategory != category.title else { return }
        BojiHaptics.selection()
        pickerCategory = category.title
        switch category.part {
        case "mine": section = "我的动作"; bodyPart = ""
        case "favorites": section = "推荐动作"; bodyPart = ""
        default: section = "推荐动作"; bodyPart = category.part
        }
    }

    /// BUILD191 #2：「最近常练」里的一条记录 → 动作库里的动作。优先用已加载的列表项（信息最全），
    /// 其次按记录里的 libraryID / 自建动作 ID 还原。两者都没有（旧数据、动作已删除）时返回 nil。
    private func libraryItem(forRecent exercise: Exercise) -> LibraryExercise? {
        if let customID = exercise.customExerciseID {
            return store.customExercises.first(where: { $0.id == customID })?.libraryItem
        }
        guard let libraryID = exercise.libraryID, !libraryID.isEmpty else { return nil }
        if let loaded = items.first(where: { $0.id == libraryID }) ?? pickedCache[libraryID] { return loaded }
        return LibraryExercise(id: libraryID, name: exercise.libraryQuery ?? exercise.name, bodyPart: "",
                               equipment: exercise.equipment ?? "", target: exercise.muscle, muscleGroup: exercise.muscle,
                               secondaryMuscles: [], imageURL: exercise.imageURL, gifURL: exercise.gifURL,
                               nameZH: exercise.displayName, equipmentZH: exercise.equipment)
    }

    /// BUILD191 #2：点「最近常练」= 直接选中 / 取消这个动作（浏览模式下打开动作详情），不再把名字填进搜索框。
    /// 只有动作库里已经找不到原动作时才退回搜索，并说明原因。
    private func pickRecent(_ entry: (name: String, muscle: String, bestWeight: Double, exercise: Exercise)) {
        if let item = libraryItem(forRecent: entry.exercise) {
            BojiHaptics.light()
            pick(item)
        } else {
            BojiHaptics.selection()
            query = entry.name
            store.message = "没找到原动作，已帮你搜索「\(entry.name)」"
        }
    }

    private func isRecentSelected(_ exercise: Exercise) -> Bool {
        if let customID = exercise.customExerciseID { return selectedIDs.contains("custom-" + customID.uuidString.lowercased()) }
        guard let id = exercise.libraryID else { return false }
        return selectedIDs.contains(id)
    }

    private func pick(_ item: LibraryExercise) {
        guard selecting else {
            if let id = item.customID, let custom = store.customExercises.first(where: { $0.id == id }) { useCustom(custom) }
            else { selected = item }
            return
        }
        pickedCache[item.id] = item
        selectionAction?(item)
    }

    // MARK: - BUILD183 #16：动作库重做（大标题 + 原生搜索 + 可点的人形 + 两列大图卡 + 底部浮动「已选」托盘）
    // 选择逻辑（pick / selectionAction / selectedIDs）、自建动作编辑一行不改，只换视图层。

    @AppStorage("boji.library.layout.v183") private var layoutRaw = "grid"
    private var listLayout: Bool { layoutRaw == "list" }

    private var partTitle: String {
        pickerCategory == "推荐" ? "全部动作" : pickerCategory
    }

    private var pickerLayout: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16, pinnedViews: [.sectionHeaders]) {
                libraryHeader
                bodyFilterRow
                if section == "推荐动作" { equipmentRow }
                if query.isEmpty, pickerCategory == "推荐", !recentFrequentExercises.isEmpty {
                    recentStrip
                }
                ForEach(cachedPickerGroups, id: \.title) { group in
                    Section {
                        if listLayout {
                            LazyVStack(spacing: 8) {
                                ForEach(group.items) { item in pickerRow(item) }
                            }
                        } else {
                            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 16) {
                                ForEach(group.items) { item in pickerCard(item) }
                            }
                        }
                    } header: {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(group.title)
                                .font(.system(size: 17, weight: .bold))
                            Text("\(group.count)")
                                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                                .foregroundStyle(BojiColor.textTertiary)
                            Spacer()
                        }
                        .foregroundStyle(BojiColor.textPrimary)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background {
                            ZStack {
                                Rectangle()
                                    .fill(.ultraThinMaterial)
                                    .mask(
                                        LinearGradient(
                                            stops: [
                                                .init(color: .black, location: 0.0),
                                                .init(color: .black, location: 0.72),
                                                .init(color: .clear, location: 1.0)
                                            ],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        )
                                    )
                                LinearGradient(
                                    stops: [
                                        .init(color: Color.appBackground.opacity(0.86), location: 0.0),
                                        .init(color: Color.appBackground.opacity(0.58), location: 0.72),
                                        .init(color: Color.appBackground.opacity(0.0), location: 1.0)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            }
                            .padding(.horizontal, -18)
                            .padding(.bottom, -8)
                            .allowsHitTesting(false)
                        }
                    }
                }
                pickerStatus
            }
            .padding(.horizontal, 18)
            .padding(.bottom, selecting && !selectedIDs.isEmpty ? 110 : 28)
        }
        .modifier(SoftTopScrollEdge())
        .scrollDismissesKeyboard(.immediately)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜动作、肌群、器械")
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if selecting && !selectedIDs.isEmpty {
                selectedTray
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.28), value: selectedIDs.isEmpty)
        .background(Color.appBackground.ignoresSafeArea())
    }

    private var libraryHeader: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(section == "我的动作" ? "我的动作" : "动作库")
                .font(.system(size: 34, weight: .heavy))
                .foregroundStyle(BojiColor.textPrimary)
            Spacer()
            Menu {
                Picker("来源", selection: Binding(get: { section == "我的动作" ? "mine" : "all" }, set: { value in
                    BojiHaptics.selection()
                    if value == "mine" { pickerCategory = "我的"; section = "我的动作"; bodyPart = "" }
                    else { pickerCategory = "推荐"; section = "推荐动作"; bodyPart = "" }
                })) {
                    Label("推荐动作库", systemImage: "square.grid.2x2").tag("all")
                    Label("我的自建", systemImage: "person.crop.square").tag("mine")
                }
                Picker("显示方式", selection: $layoutRaw) {
                    Label("大图网格", systemImage: "square.grid.2x2").tag("grid")
                    Label("列表", systemImage: "list.bullet").tag("list")
                }
                Divider()
                Button {
                    creating = true
                    customEditor = CustomExercise(name: query.trimmingCharacters(in: .whitespacesAndNewlines))
                } label: { Label("创建我的动作", systemImage: "plus") }
            } label: {
                HStack(spacing: 3) {
                    Text(section == "我的动作" ? "我的" : "推荐")
                    Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold))
                }
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(BojiColor.textSecondary)
                .padding(.horizontal, 12)
                .frame(height: 32)
                .b180Control(Capsule())
            }
            .accessibilityIdentifier("exercise-create-custom")
        }
        .padding(.top, 4)
    }

    /// 左边小人形可点（点哪块筛哪块，再点取消），右边是当前部位名 + 一排部位文字。
    private var bodyFilterRow: some View {
        HStack(alignment: .center, spacing: 14) {
            B183LibraryBodyFilter(selectedPart: section == "我的动作" ? "" : bodyPart) { part in
                if bodyPart == part {
                    selectCategory(pickerCategories[0])
                } else if let category = pickerCategories.first(where: { $0.part == part }) {
                    selectCategory(category)
                }
            }
            .frame(width: 92, height: 112)
            VStack(alignment: .leading, spacing: 8) {
                Text(partTitle)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .contentTransition(.opacity)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        ForEach(pickerCategories.filter { $0.part != "mine" }, id: \.title) { category in
                            let on = pickerCategory == category.title
                            Button { selectCategory(category) } label: {
                                Text(category.title == "推荐" ? "全部" : category.title)
                                    .font(.system(size: 15, weight: on ? .bold : .medium))
                                    .foregroundStyle(on ? BojiColor.textPrimary : BojiColor.textTertiary)
                                    .padding(.vertical, 4)
                                    .overlay(alignment: .bottom) {
                                        if on { Capsule().fill(BojiColor.textPrimary).frame(width: 12, height: 2).offset(y: 3) }
                                    }
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                }
            }
        }
    }

    private var equipmentRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Text("器械")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(BojiColor.textTertiary)
                ForEach(equipmentOptions, id: \.self) { option in
                    let on = equipmentFilter == option
                    Button {
                        BojiHaptics.selection()
                        equipmentFilter = option
                    } label: {
                        Text(option.isEmpty ? "全部" : option)
                            .font(.system(size: 13, weight: on ? .bold : .medium))
                            .foregroundStyle(on ? BojiColor.actionBlue : BojiColor.textPrimary)
                            .padding(.horizontal, 13)
                            .frame(height: 32)
                            .background(on ? BojiColor.actionBlue.opacity(0.13) : BojiColor.cardSurface, in: Capsule())
                            .overlay(Capsule().strokeBorder(on ? BojiColor.actionBlue.opacity(0.32) : BojiColor.borderHairline, lineWidth: on ? 0.9 : 0.5))
                    }
                    .buttonStyle(.bojiTap)
                }
            }
        }
    }

    /// 最近常练：160pt 宽的大图卡（带最佳重量）。BUILD191 #2：点一下直接选中（和下面网格一致），长按看动作预览。
    private var recentStrip: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("最近常练")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(BojiColor.textPrimary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(recentFrequentExercises, id: \.name) { entry in
                        let isOn = selecting && isRecentSelected(entry.exercise)
                        let item = libraryItem(forRecent: entry.exercise)
                        Button {
                            pickRecent(entry)
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                BojiRecentExerciseArt(exercise: entry.exercise)
                                    .frame(width: 160, height: 100)
                                    .background(BojiColor.subtleSurface)
                                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                                            .strokeBorder(isOn ? BojiColor.actionBlue : .clear, lineWidth: 2)
                                    }
                                    .overlay(alignment: .topTrailing) {
                                        if selecting {
                                            ZStack {
                                                Circle().fill(isOn ? BojiColor.actionBlue : Color.black.opacity(0.18)).frame(width: 24, height: 24)
                                                Image(systemName: "checkmark").font(.system(size: 11, weight: .bold))
                                                    .foregroundStyle(.white).opacity(isOn ? 1 : 0.85)
                                            }
                                            .padding(7)
                                        }
                                    }
                                Text(entry.name)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(BojiColor.textPrimary)
                                    .lineLimit(1)
                                Text(entry.bestWeight > 0
                                     ? "最佳 \(entry.bestWeight.formatted(.number.precision(.fractionLength(0...1)))) kg"
                                     : (entry.muscle.isEmpty ? " " : entry.muscle))
                                    .font(.system(size: 13, weight: .medium).monospacedDigit())
                                    .foregroundStyle(entry.bestWeight > 0 ? BojiColor.emerald : BojiColor.textTertiary)
                            }
                            .frame(width: 160, alignment: .leading)
                        }
                        .buttonStyle(.bojiTap)
                        // BUILD191 #2：长按和下面网格一致：动作要领 / 收藏 / 选择。
                        .contextMenu { if let item { cardMenu(item) } }
                        .accessibilityValue(selecting ? (isOn ? "已选择" : "未选择") : "")
                    }
                }
            }
            .padding(.horizontal, -18)
            .bojiMargins(.horizontal, 18)
        }
    }

    private struct PickerGroup {
        let title: String
        let count: Int
        let items: [LibraryExercise]
    }

    private static let canonicalGroupOrder = ["收藏", "胸", "背", "肩", "手臂", "大腿", "臀", "小腿", "核心", "有氧"]

    /// 按部位分组并缓存（避免每次点选动作勾选都重算全量 1,337 条分组）。
    private func rebuildPickerGroups() {
        let favorites = favoriteIDs
        let list: [LibraryExercise] = {
            if section == "我的动作" { return personalItems.map(\.libraryItem) }
            if pickerCategory == "收藏" { return filteredItems.filter { favorites.contains($0.id) } }
            return query.isEmpty
                ? filteredItems.filter { favorites.contains($0.id) } + filteredItems.filter { !favorites.contains($0.id) }
                : filteredItems
        }()
        guard !list.isEmpty else { cachedPickerGroups = []; return }
        if section == "我的动作" { cachedPickerGroups = [PickerGroup(title: "我的自建", count: list.count, items: list)]; return }
        if pickerCategory == "收藏" { cachedPickerGroups = [PickerGroup(title: "收藏", count: list.count, items: list)]; return }
        if !query.isEmpty { cachedPickerGroups = [PickerGroup(title: "搜索结果", count: list.count, items: list)]; return }
        if !bodyPart.isEmpty { cachedPickerGroups = [PickerGroup(title: partTitle, count: max(total, list.count), items: list)]; return }
        var buckets: [String: [LibraryExercise]] = [:]
        var extraOrder: [String] = []
        for item in list {
            let key = favorites.contains(item.id) ? "收藏" : partName(item.bodyPart)
            if buckets[key] == nil && !Self.canonicalGroupOrder.contains(key) { extraOrder.append(key) }
            buckets[key, default: []].append(item)
        }
        let orderedKeys = (Self.canonicalGroupOrder + extraOrder).filter { buckets[$0] != nil }
        cachedPickerGroups = orderedKeys.map { PickerGroup(title: $0, count: buckets[$0]?.count ?? 0, items: buckets[$0] ?? []) }
    }

    @ViewBuilder private var pickerStatus: some View {
        let isEmptyList = cachedPickerGroups.isEmpty
        if loading && isEmptyList && section == "推荐动作" {
            ClubLoadingSkeleton(title: "正在加载动作…", rows: 3).padding(.top, 8)
        }
        if let error, section == "推荐动作" {
            VStack(spacing: 10) {
                Text(error).font(.caption).foregroundStyle(BojiColor.textSecondary)
                Button("重新加载") { Task { await fetchPage(reset: true) } }.buttonStyle(SecondaryButton())
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 20)
        }
        if !loading && error == nil && isEmptyList {
            VStack(spacing: 10) {
                Image(systemName: pickerCategory == "收藏" ? "star" : "magnifyingglass")
                    .font(.system(size: 28)).foregroundStyle(BojiColor.textTertiary)
                Text(pickerCategory == "收藏" ? "长按动作卡片可收藏，常用动作会出现在这里" :
                        section == "我的动作" ? "右上角菜单里「创建我的动作」" : "没找到，换个叫法试试；也可以在右上角菜单里自建")
                    .font(.footnote).foregroundStyle(BojiColor.textSecondary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 40)
        }
        if section == "推荐动作", items.count < total {
            Button(loading ? "加载中…" : "加载更多") { Task { await fetchPage(reset: false) } }
                .buttonStyle(SecondaryButton())
                .disabled(loading)
                .frame(maxWidth: .infinity)
                .padding(.top, 12)
                .onAppear { if !loading { Task { await fetchPage(reset: false) } } }
        }
    }

    /// 两列大图卡：图占 60%，名字 15pt + 一行「哑铃 · 胸大肌」；选中右上角勾 + 描边。
    /// 点 = 选中；长按 = 动作详情预览（GIF 大图、要点、我的历史最佳）+ 收藏 / 动作要领。
    private func pickerCard(_ item: LibraryExercise) -> some View {
        let isOn = selectedIDs.contains(item.id)
        return Button {
            BojiHaptics.light()
            pick(item)
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                BojiThumbImage(urlString: ExerciseMediaPolicy.thirdPartyDemoEnabled ? item.imageURL : nil,
                               fallback: item.displayName, isCardio: item.trainingTypeZH == "有氧")
                    .frame(maxWidth: .infinity)
                    .aspectRatio(1.05, contentMode: .fit)
                    .background(Color.white)
                    .clipped()
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.displayName)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    Text(item.equipmentLabel + "  " + item.muscleLabel)
                        .font(.system(size: 13))
                        .foregroundStyle(BojiColor.textTertiary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(BojiColor.cardSurface)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(isOn ? BojiColor.actionBlue : BojiColor.borderHairline, lineWidth: isOn ? 2 : 0.6)
            }
            .overlay(alignment: .topTrailing) {
                if selecting {
                    ZStack {
                        Circle().fill(isOn ? BojiColor.actionBlue : Color.black.opacity(0.18)).frame(width: 26, height: 26)
                        Image(systemName: "checkmark").font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white).opacity(isOn ? 1 : 0.85)
                    }
                    .padding(8)
                }
            }
            .overlay(alignment: .topLeading) {
                if favoriteIDs.contains(item.id) {
                    Image(systemName: "star.fill").font(.caption2).foregroundStyle(.orange).padding(10)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(BojiPressableButtonStyle(scale: 0.97))
        .contextMenu { cardMenu(item) } preview: { B183LibraryPreview(item: item, best: allTimeBestWeightByName[item.displayName]) }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("library-exercise-" + item.id)
        .accessibilityValue(isOn ? "已选择" : "未选择")
        .accessibilityAction(named: "动作要领") { if item.customID == nil { selected = item } }
    }

    /// 列表模式：64pt 高的行。
    private func pickerRow(_ item: LibraryExercise) -> some View {
        let isOn = selectedIDs.contains(item.id)
        return Button {
            BojiHaptics.light()
            pick(item)
        } label: {
            HStack(spacing: 12) {
                BojiThumbImage(urlString: ExerciseMediaPolicy.thirdPartyDemoEnabled ? item.imageURL : nil,
                               fallback: item.displayName, isCardio: item.trainingTypeZH == "有氧")
                    .frame(width: 48, height: 48)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.displayName)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    Text(item.equipmentLabel + "  " + item.muscleLabel)
                        .font(.system(size: 13))
                        .foregroundStyle(BojiColor.textTertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                if favoriteIDs.contains(item.id) {
                    Image(systemName: "star.fill").font(.caption).foregroundStyle(.orange)
                }
                if selecting {
                    Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 22))
                        .foregroundStyle(isOn ? BojiColor.textPrimary : BojiColor.textTertiary)
                }
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 64)
            .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(isOn ? BojiColor.textPrimary : Color.clear, lineWidth: 1.5))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(BojiPressableButtonStyle(scale: 0.98))
        .contextMenu { cardMenu(item) } preview: { B183LibraryPreview(item: item, best: allTimeBestWeightByName[item.displayName]) }
        .accessibilityIdentifier("library-exercise-" + item.id)
        .accessibilityValue(isOn ? "已选择" : "未选择")
    }

    @ViewBuilder private func cardMenu(_ item: LibraryExercise) -> some View {
        if item.customID == nil {
            Button { selected = item } label: { Label("动作要领", systemImage: "info.circle") }
        }
        Button { toggleFavorite(item) } label: {
            Label(favoriteIDs.contains(item.id) ? "取消收藏" : "收藏这个动作", systemImage: favoriteIDs.contains(item.id) ? "star.slash" : "star")
        }
        if selecting {
            Button { BojiHaptics.light(); pick(item) } label: {
                Label(selectedIDs.contains(item.id) ? "取消选择" : "选择", systemImage: selectedIDs.contains(item.id) ? "minus.circle" : "checkmark.circle")
            }
        }
    }

    /// 底部浮动玻璃托盘：「已选 3」+ 选中动作的缩略图排一排（点一下移除）+「加入训练 →」。
    private var selectedTray: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                Text("已选")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(BojiColor.textTertiary)
                Text("\(selectedIDs.count)")
                    .font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(BojiColor.textPrimary)
                    .contentTransition(.numericText())
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(selectedIDs.sorted(), id: \.self) { id in
                        if let item = pickedCache[id] {
                            Button { BojiHaptics.tick(); pick(item) } label: {
                                BojiThumbImage(urlString: ExerciseMediaPolicy.thirdPartyDemoEnabled ? item.imageURL : nil,
                                               fallback: item.displayName, isCardio: item.trainingTypeZH == "有氧")
                                    .frame(width: 40, height: 40)
                                    .background(Color.white)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    .overlay(alignment: .topTrailing) {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.system(size: 13))
                                            .symbolRenderingMode(.palette)
                                            .foregroundStyle(.white, Color.black.opacity(0.55))
                                            .offset(x: 4, y: -4)
                                    }
                            }
                            .buttonStyle(.bojiTap)
                            .accessibilityLabel("移除 \(item.displayName)")
                        }
                    }
                }
                .padding(.vertical, 4)
                .padding(.trailing, 4)
            }
            if let trayCommit {
                Button {
                    BojiHaptics.latch()
                    trayCommit.action()
                } label: {
                    HStack(spacing: 4) {
                        Text(trayCommit.title)
                        Image(systemName: "arrow.right").font(.system(size: 13, weight: .bold))
                    }
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(BojiColor.invertedInk)
                    .padding(.horizontal, 16)
                    .frame(height: 46)
                    .bojiProminentGlass(in: Capsule(), interactive: true)
                }
                .buttonStyle(.bojiTap)
            } else {
                Button("清空") {
                    BojiHaptics.tick()
                    for id in selectedIDs { if let item = pickedCache[id] { selectionAction?(item) } }
                }
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(BojiColor.textSecondary)
            }
        }
        .padding(.leading, 18)
        .padding(.trailing, 10)
        .padding(.vertical, 10)
        .b180Card(RoundedRectangle(cornerRadius: 30, style: .continuous), interactive: false)
        .shadow(color: .black.opacity(0.14), radius: 20, y: 8)
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
    }

    private var personalItems: [CustomExercise] {
        store.customExercises.filter {
            query.isEmpty || ($0.name + " " + $0.muscle + " " + $0.equipment).localizedCaseInsensitiveContains(query.trimmingCharacters(in: .whitespacesAndNewlines))
                || !ExerciseAliases.matches(query, in: [$0.name]).isEmpty
        }
    }
    private var personalList: some View {
        VStack(spacing: 10) {
            Text("仅你可见，保存到账号")
                .font(.caption)
                .foregroundStyle(BojiColor.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            if personalItems.isEmpty {
                BojiGlassCard {
                    Text(store.customExercises.isEmpty ? "这里是你的个人自建动作库" : "没有找到符合搜索的自建动作")
                        .font(.subheadline.weight(.semibold))
                    Text(store.customExercises.isEmpty ? "点击右上角「+」输入名称，选按次数或时长即可创建。" : "试试较短的动作名称，或清除搜索条件。")
                        .font(.caption)
                        .foregroundStyle(BojiColor.textSecondary)
                }
                if !query.isEmpty { Button("清除搜索") { query = "" }.buttonStyle(SecondaryButton()) }
            }
            ForEach(personalItems) { item in
                BojiGlassCard(radius: 16, padding: 12) {
                    HStack(spacing: 12) {
                        Button { useCustom(item) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: item.unit == "秒" ? "timer" : "dumbbell")
                                    .font(.title3)
                                    .frame(width: 38, height: 38)
                                    .background(BojiColor.inputSurface, in: RoundedRectangle(cornerRadius: 10))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.name).font(.subheadline.weight(.semibold)).foregroundStyle(BojiColor.textPrimary)
                                    Text((item.unit == "秒" ? "按时长" : "按次数") + (item.muscle.isEmpty ? "" : "  " + item.muscle))
                                        .font(.caption2).foregroundStyle(BojiColor.textSecondary)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: selectionAction == nil ? "plus.circle.fill" : "arrow.triangle.2.circlepath")
                                    .foregroundStyle(BojiColor.inkPrimary)
                            }
                        }
                        .buttonStyle(.bojiTap)
                        Menu {
                            Button("编辑") { creating = false; customEditor = item }
                            Button("删除", role: .destructive) { deletingCustom = item; confirmingDelete = true }
                        } label: {
                            Image(systemName: "ellipsis")
                                .padding(8)
                                .foregroundStyle(BojiColor.textSecondary)
                                .accessibilityLabel("管理" + item.name)
                        }
                    }
                }
            }
            if let error { Text(error).font(.footnote).foregroundStyle(.red) }
        }
    }
    private func useCustom(_ item: CustomExercise) {
        guard owner != nil, owner == store.editingAccountID else { error = "账号已变化，请重新打开动作库。"; return }
        if let selectionAction { selectionAction(item.libraryItem) }
        else if store.addCustomExercise(item.id, on: date) { error = nil; added() }
        else { error = store.takeMessage() }
    }
    private func fetchPage(reset: Bool) async {
        let selectedKey = currentQueryKey
        if !reset && (loading || loadedQueryKey != selectedKey) { return }
        if reset { queryTicket = UUID(); loadedQueryKey = nil; primaryOffset = 0 }
        let ticket = queryTicket
        let start = Date()
        loading = true; error = nil
        defer { if ticket == queryTicket { loading = false } }
        let words = ExerciseLibraryAPI.lookupQueries(for: query)
        let offset = reset ? 0 : primaryOffset
        // BUILD219：全部 1,337 个动作已打包在本机 Catalog215 内存中，直接一次取全量匹配结果（由 LazyVGrid 虚拟化懒渲染），
        // 彻底避免只取前 40 条再按部位拆分导致「核心只显示 3 个」以及「收藏漏显示」的假象；仅在退回远程接口时分页。
        let local = try? await Catalog215.shared.page(words, part: bodyPart, type: trainingType, equipment: equipmentFilter, limit: 10_000, offset: offset)
        guard ticket == queryTicket, selectedKey == currentQueryKey, !Task.isCancelled else { return }
        var result = local
        if local == nil || (local?.total == 0 && !query.isEmpty && equipmentFilter.isEmpty) {
            let remote = try? await ExerciseLibraryAPI.remote215(query, bodyPart: bodyPart, limit: 40, offset: offset, trainingType: trainingType)
            result = remote ?? local
        }
        guard ticket == queryTicket, selectedKey == currentQueryKey, !Task.isCancelled else { return }
        guard let page = result else {
            if reset { items = []; total = 0; rebuildPickerGroups() }
            error = "动作库暂时无法连接，请重试。"
            return
        }
        if reset {
            var seen = Set<String>()
            items = page.items.filter { seen.insert($0.id).inserted }
            primaryOffset = page.items.count
            total = max(items.count, page.total)
        } else {
            var seen = Set(items.map(\.id))
            items.append(contentsOf: page.items.filter { seen.insert($0.id).inserted })
            primaryOffset += page.items.count
            total = items.count + (page.items.isEmpty ? 0 : max(0, page.total - primaryOffset))
        }
        loadedQueryKey = selectedKey
        rebuildPickerGroups()
        Timing215.log("library",start)
        Task(priority: .utility) { await Catalog215.shared.refresh() }
    }

}

/// BUILD185 #20：「最近常练」大图卡的动作图。记录里有图直接用；没有就按 libraryID / 动作名去动作库查；
/// 真的查不到才显示占位图标。
private struct BojiRecentExerciseArt: View {
    let exercise: Exercise
    @State private var resolved: String?

    var body: some View {
        BojiThumbImage(urlString: resolved ?? exercise.imageURL,
                       fallback: exercise.displayName, isCardio: exercise.isCardioExercise)
            .task(id: "\(exercise.customExerciseID?.uuidString ?? "")|\(exercise.libraryID ?? "")|\(exercise.displayName)") {
                guard exercise.customExerciseID == nil, ExerciseMediaPolicy.thirdPartyDemoEnabled else {
                    resolved = nil
                    return
                }
                if let existing = exercise.imageURL, !existing.isEmpty { resolved = existing; return }
                resolved = nil
                let fetched = await ExerciseMediaRepository.shared.thumbnail(for: exercise)
                guard !Task.isCancelled else { return }
                resolved = fetched
            }
    }
}

enum ExerciseMediaPolicy {
    static var thirdPartyDemoEnabled: Bool { true }
    static let pendingNotice = "这项动作暂无演示素材，可查看下方动作要领。"
}

private struct ExerciseLibraryThumbnail: View {
    let item: LibraryExercise
    var body: some View {
        if ExerciseMediaPolicy.thirdPartyDemoEnabled, let url = ExerciseLibraryAPI.mediaURL(item.imageURL) {
            BojiThumbImage(urlString:url.absoluteString,fallback:item.displayName,isCardio:item.trainingTypeZH == "有氧")
        } else {
            Image(systemName: item.trainingTypeZH == "有氧" ? "figure.walk" : "figure.strengthtraining.traditional")
                .font(.title2).foregroundStyle(.secondary)
        }
    }
}

struct ExerciseDemoButton: View {
    let exercise: Exercise
    /// v11 #17：在训练卡片「0/3 组」同行中以轻量可点击文字呈现，不占额外行高与胶囊视觉重量。
    var inlineTextStyle: Bool = false
    @State private var selected: LibraryExercise?
    @State private var loading = false
    @State private var unavailable = false
    @State private var showUnavailable = false
    @State private var failed = false
    @State private var hiddenLegacy = false

    private var labelTitle: String {
        exercise.customExerciseID != nil ? "个人动作" : loading ? "查找中…" : unavailable ? "暂无演示" : failed ? "重试" : "动作要领"
    }

    var body: some View {
        Button {
            guard exercise.customExerciseID == nil else { unavailable = true; showUnavailable = true; return }
            loading = true; hiddenLegacy = false
            Task {
                defer { loading = false }
                do {
                    if let id = exercise.libraryID {
                        if let row = await ExerciseLibraryAPI.local215(id) { selected = row; return }
                        let detail = try await ExerciseLibraryAPI.detail(id)
                        if detail.catalogVisible {
                            selected = LibraryExercise(id: detail.id, name: detail.name, bodyPart: detail.bodyPart,
                                                       equipment: detail.equipment, target: detail.target,
                                                       muscleGroup: detail.muscleGroup, secondaryMuscles: detail.secondaryMuscles,
                                                       imageURL: detail.imageURL, gifURL: detail.gifURL, trainingTypeZH: detail.trainingTypeZH, suggestedRecordingUnit: detail.suggestedRecordingUnit, nameZH: detail.nameZH, equipmentZH: detail.equipmentZH)
                        } else {
                            selected = nil; hiddenLegacy = true
                        }
                    } else {
                        let lookup = ExerciseLibraryAPI.preferredQuery(for: exercise.libraryQuery ?? exercise.name)
                        selected = try await ExerciseLibraryAPI.verifiedMovement(lookup)
                    }
                    unavailable = selected == nil; showUnavailable = unavailable; failed = false
                } catch { failed = true }
            }
        } label: {
            if inlineTextStyle {
                HStack(spacing: 4) {
                    if loading { ClubActivityMark(size: 11) }
                    Text(labelTitle)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(BojiColor.textSecondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(BojiColor.subtleSurface, in: Capsule())
                .fixedSize(horizontal: true, vertical: false)
                .contentShape(Capsule())
            } else {
                HStack(spacing: 8) {
                    if loading { ClubActivityMark(size: 16) }
                    Label(labelTitle, systemImage: "play.rectangle")
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(BojiColor.textPrimary)
                .padding(.horizontal, 10)
                .frame(minHeight: 28)
                .background(BojiColor.textPrimary.opacity(0.06), in: Capsule())
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("查看动作演示与要领")
        .disabled(loading)
        .alert("暂无经过核对的匹配演示", isPresented: $showUnavailable) {
            Button("知道了", role: .cancel) { }
        } message: { Text(exercise.customExerciseID != nil ? "自建动作没有演示图" : hiddenLegacy ? "这是旧动作，记录保留，不能再添加" : "动作库里没找到对应的演示") }
        .sheet(item: $selected) { LibraryExerciseDetailView(item: $0, date: nil, added: nil) }
    }
}

struct ExerciseAnatomyGuideCard: View {
    let item: LibraryExercise
    let detail: LibraryExerciseDetail?

    private var primaryMuscleText: String {
        let raw = detail?.target ?? item.target
        return raw.isEmpty ? partName(item.bodyPart) : muscleName(raw)
    }

    private var secondaryMusclesText: [String] {
        let list = detail?.secondaryMuscles ?? item.secondaryMuscles
        return list.prefix(3).map { muscleName($0) }
    }

    private var tempoGuide: String {
        if item.trainingTypeZH == "有氧" {
            return "均匀步频，稳定心率区间，鼻吸口呼"
        }
        if item.suggestedRecordingUnit == "time" {
            return "核心收紧，保持骨盆中立，均匀呼吸不憋气"
        }
        return "离心下放 2s，底部停顿 1s，向心发力 1s"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(BojiColor.accentBrand.opacity(0.14))
                        .frame(width: 52, height: 52)
                    Image(systemName: item.trainingTypeZH == "有氧" ? "heart.circle.fill" : "figure.strengthtraining.traditional")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(BojiColor.accentBrand)
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text("目标肌群与发力节奏")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(BojiColor.accentBrand)
                        Text(partName(item.bodyPart))
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, BojiSpace.tightRow)
                            .padding(.vertical, 2)
                            .background(BojiColor.subtleSurface, in: Capsule())
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                    Text("主发力：\(primaryMuscleText)")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(BojiColor.textPrimary)
                }
                Spacer(minLength: 0)
            }

            if !secondaryMusclesText.isEmpty {
                HStack(spacing: 6) {
                    Text("协同肌群：")
                        .font(.caption)
                        .foregroundStyle(BojiColor.textSecondary)
                    ForEach(secondaryMusclesText, id: \.self) { sec in
                        Text(sec)
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, BojiSpace.tightRow)
                            .padding(.vertical, 3)
                            .background(BojiColor.subtleSurface, in: Capsule())
                            .foregroundStyle(BojiColor.textPrimary)
                    }
                }
            }

            HStack(spacing: 8) {
                Image(systemName: "metronome.fill")
                    .font(.caption)
                    .foregroundStyle(BojiColor.aiGold)
                Text("动作要领以核对后的具体说明为准")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(BojiColor.textPrimary)
            }
            .padding(.horizontal, BojiSpace.general)
            .padding(.vertical, BojiSpace.tightRow)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(BojiColor.subtleSurface, in: RoundedRectangle(cornerRadius: BojiRadius.inner, style: .continuous))
        }
        .padding(ClubUI.cardInset)
        .background(ClubUI.surface, in: RoundedRectangle(cornerRadius: ClubUI.cardRadius, style: .continuous))
        .bojiSpecularBorder(cornerRadius: ClubUI.cardRadius)
    }
}

struct LibraryExerciseDetailView: View {
    let item: LibraryExercise
    let date: Date?
    let added: (() -> Void)?
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var detail: LibraryExerciseDetail?
    @State private var error: String?

    var body: some View {
        ClubNavigationStack132 {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if ExerciseMediaPolicy.thirdPartyDemoEnabled, item.gifURL != nil {
                        AnimatedGIFView(url: ExerciseLibraryAPI.mediaURL(item.gifURL))
                            .frame(maxWidth: .infinity).frame(height: 260)
                            .background(ClubUI.surface, in: RoundedRectangle(cornerRadius: ClubUI.cardRadius, style: .continuous))
                    } else {
                        ExerciseAnatomyGuideCard(item: item, detail: detail)
                        EmptyNote(title: "文字要领", detail: ExerciseMediaPolicy.pendingNotice)
                    }
                    HStack {
                        Label(partName(item.bodyPart), systemImage: "figure.strengthtraining.traditional")
                        Spacer()
                        Label(item.equipmentLabel, systemImage: "dumbbell")
                    }.font(.caption).foregroundStyle(.secondary)
                    if let detail {
                        Text("动作要领").bojiFont(.cardTitle).foregroundStyle(BojiColor.textPrimary)
                        if detail.copyReviewNeeded == true {
                            Text("这个动作的文字说明正在核对，可先选择其他熟悉的动作。")
                                .font(.subheadline).foregroundStyle(.secondary)
                        } else if detail.instructionSteps.isEmpty { Text(detail.instructions).font(.subheadline) }
                        else {
                            ForEach(Array(detail.instructionSteps.enumerated()), id: \.offset) { index, step in
                                HStack(alignment: .top) {
                                    Text("\(index + 1)").font(.caption.bold()).frame(width: 24, height: 24).background(BojiColor.inkPrimary, in: Circle()).foregroundStyle(BojiColor.invertedInk)
                                    Text(step).font(.subheadline)
                                }
                            }
                        }
                    } else if let error { Text(error).foregroundStyle(.secondary) }
                    else { ClubLoadingCard(title: "正在加载动作说明…") }
                    if let date, let added {
                        Button("加入 \(ClubDates.label(date)) 的训练") {
                            guard store.addExercise(item, on: date) else { error = store.takeMessage(fallback: "本机保存失败，请重试。"); return }
                            added()
                            dismiss()
                        }.buttonStyle(PrimaryButton())
                    }
                }.padding(ClubUI.pageInset)
            }
            .background { ClubBackground() }
            .navigationTitle(item.displayName).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
            .task {
                do { detail = try await ExerciseLibraryAPI.detail(item.id) }
                catch { self.error = "动作说明加载失败，请稍后重试。" }
            }
        }
    }
}

@MainActor
private final class GIFLoader: ObservableObject {
    @Published var image: GIFAnimation?
    @Published var error: String?
    @Published var loading = false
    private var task: Task<Void, Never>?
    func cancel() { task?.cancel(); task = nil; loading = false }
    func load(_ url: URL?) {
        task?.cancel(); image = nil; error = nil; loading = true
        guard let url else { loading = false; error = "暂无动态演示，请参考下面的动作要领。"; return }
        if let cached = Self.cache.object(forKey: url.absoluteString as NSString) {
            image = cached; loading = false; return
        }
        task = Task {
            do {
                let data = try await LibraryMedia215.shared.bytes(url, gif: true)
                try Task.checkCancellation()
                let animated = try await Self.decodeGate.decode(data)
                try Task.checkCancellation()
                guard let animated else { throw URLError(.cannotDecodeContentData) }
                Self.cache.setObject(animated, forKey: url.absoluteString as NSString, cost: animated.cost)
                image = animated; loading = false
            } catch { if !Task.isCancelled { loading = false; self.error = "演示加载失败或图片过大，可以重试或查看动作要领。" } }
        }
    }
    deinit { task?.cancel() }
    private static let decodeGate = GIFDecodeGate()
    private static let cache: NSCache<NSString, GIFAnimation> = {
        let cache = NSCache<NSString, GIFAnimation>(); cache.totalCostLimit = 64 * 1024 * 1024; cache.countLimit = 8
        return cache
    }()
    nonisolated fileprivate static func animatedImage(_ data: Data) -> GIFAnimation? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let count = CGImageSourceGetCount(source)
        guard count > 0, count <= 240 else { return nil }
        var frames: [UIImage] = []; var delays: [Double] = []; var bytes = 0
        // Bound the entire decoded animation, not just each frame. A longer
        // demonstration uses smaller thumbnails instead of failing halfway.
        let memoryBudget = 48 * 1024 * 1024
        let pixelLimit = min(600, max(1, Int(sqrt(Double(memoryBudget) / Double(count * 4)) * 0.90)))
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: pixelLimit, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true]
        for index in 0..<count {
            guard !Task.isCancelled else { return nil }
            guard let cg = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary) else { return nil }
            bytes += cg.bytesPerRow * cg.height
            guard bytes <= memoryBudget else { return nil }
            frames.append(UIImage(cgImage: cg))
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            let delay = (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? NSNumber)?.doubleValue
                ?? (gif?[kCGImagePropertyGIFDelayTime] as? NSNumber)?.doubleValue ?? 0.08
            // Preserve valid source timings, including deliberate holds.
            // Only malformed/zero delays use a fallback to avoid a busy loop.
            delays.append(delay.isFinite && delay > 0 ? delay : 0.10)
        }
        return GIFAnimation(frames: frames, delays: delays, cost: bytes)
    }
}

// Bound concurrent decoding across pages. Awaiting a slot releases the actor;
// cancellation stops both waiting and the per-frame worker.
private actor GIFDecodeGate {
    private var running = 0
    func decode(_ data: Data) async throws -> GIFAnimation? {
        while running >= 2 { try await Task.sleep(for: .milliseconds(20)) }
        try Task.checkCancellation()
        running += 1; defer { running -= 1 }
        let worker = Task.detached(priority: .userInitiated) { GIFLoader.animatedImage(data) }
        return try await withTaskCancellationHandler(operation: {
            let result = await worker.value
            try Task.checkCancellation()
            return result
        }, onCancel: { worker.cancel() })
    }
}

// URLSession delivers chunks, avoiding millions of individual byte appends.
// Every mutable field is protected by lock; finish resumes exactly once.
private final class GIFDownload: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()
    private var continuation: CheckedContinuation<Data, Error>?
    private var session: URLSession?
    private var request: URLSessionDataTask?
    private var cancelled = false
    private var finished = false
    private let maximum = 8_000_000
    private static let sharedConfiguration: URLSessionConfiguration = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 30
        config.httpMaximumConnectionsPerHost = 4
        return config
    }()

    func fetch(_ url: URL) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            if cancelled { lock.unlock(); continuation.resume(throwing: CancellationError()); return }
            self.continuation = continuation
            let configuration = Self.sharedConfiguration
            let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
            let request = session.dataTask(with: url)
            self.session = session; self.request = request
            lock.unlock()
            request.resume()
        }
    }
    func cancel() {
        lock.lock(); cancelled = true; lock.unlock()
        finish(.failure(CancellationError()))
    }
    private func finish(_ result: Result<Data, Error>) {
        lock.lock()
        guard !finished, let continuation else { lock.unlock(); return }
        finished = true; self.continuation = nil
        let session = self.session; self.session = nil; request = nil; buffer = Data()
        lock.unlock()
        session?.invalidateAndCancel()
        continuation.resume(with: result)
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, response.expectedContentLength <= maximum else {
            finish(.failure(URLError(.badServerResponse))); completionHandler(.cancel); return
        }
        completionHandler(.allow)
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        guard !finished else { lock.unlock(); return }
        guard data.count <= maximum - buffer.count else { lock.unlock(); finish(.failure(URLError(.dataLengthExceedsMaximum))); return }
        buffer.append(data); lock.unlock()
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(.failure(error)); return }
        lock.lock(); let data = buffer; lock.unlock()
        finish(.success(data))
    }
}

// Immutable decoded frames are produced off the main thread. Playback state
// and UIImageView mutations are confined to the main actor.
private final class GIFAnimation: NSObject, @unchecked Sendable {
    let frames: [UIImage]
    let delays: [Double]
    let cost: Int
    var duration: Double { delays.reduce(0, +) }
    init(frames: [UIImage], delays: [Double], cost: Int) {
        self.frames = frames; self.delays = delays; self.cost = cost
    }
}

@MainActor
private final class GIFTickTarget: NSObject {
    weak var player: GIFPlaybackView?
    @objc func tick(_ link: CADisplayLink) { player?.tick(link) }
}

@MainActor
private final class GIFPlaybackView: UIImageView {
    private var animation: GIFAnimation?
    private var displayLink: CADisplayLink?
    private let tickTarget = GIFTickTarget()
    private var frameIndex = 0
    private var elapsed = 0.0
    private var lastTimestamp = 0.0
    private var paused = false
    func configure(_ value: GIFAnimation, paused: Bool) {
        if animation !== value {
            animation = value; frameIndex = 0; elapsed = 0; lastTimestamp = 0
            image = value.frames.first
        }
        self.paused = paused
        updatePlayback()
    }
    override func didMoveToWindow() { super.didMoveToWindow(); updatePlayback() }
    private func updatePlayback() {
        let shouldPlay = window != nil && !paused && (animation?.frames.count ?? 0) > 1
        if shouldPlay, displayLink == nil {
            tickTarget.player = self
            let link = CADisplayLink(target: tickTarget, selector: #selector(GIFTickTarget.tick(_:)))
            link.preferredFramesPerSecond = 60
            link.add(to: .main, forMode: .common); displayLink = link; lastTimestamp = 0
        } else if !shouldPlay { stopPlayback() }
    }
    func stopPlayback() { displayLink?.invalidate(); displayLink = nil; lastTimestamp = 0 }
    func tick(_ link: CADisplayLink) {
        guard let animation, animation.frames.count > 1 else { return }
        defer { lastTimestamp = link.timestamp }
        guard lastTimestamp > 0 else { return }
        let previousIndex = frameIndex
        elapsed += max(0, link.timestamp - lastTimestamp)
        if elapsed >= animation.duration { elapsed.formTruncatingRemainder(dividingBy: animation.duration) }
        while elapsed >= animation.delays[frameIndex] {
            elapsed -= animation.delays[frameIndex]
            frameIndex = (frameIndex + 1) % animation.frames.count
        }
        if frameIndex != previousIndex {
            let next = animation.frames[frameIndex]
            self.image = next
        }
    }
}

private struct GIFImageView: UIViewRepresentable {
    let image: GIFAnimation
    let paused: Bool
    func makeUIView(context: Context) -> GIFPlaybackView {
        let view = GIFPlaybackView(); view.contentMode = .scaleAspectFit
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        return view
    }
    func updateUIView(_ view: GIFPlaybackView, context: Context) { view.configure(image, paused: paused) }
    static func dismantleUIView(_ view: GIFPlaybackView, coordinator: ()) { view.stopPlayback(); view.image = nil }
}

private struct AnimatedGIFView: View {
    let url: URL?
    @StateObject private var loader = GIFLoader()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var allowsMotion = false
    @State private var paused = false
    var body: some View {
        Group {
            if let image = loader.image {
                VStack(spacing: 8) {
                    GIFImageView(image: image, paused: paused || (reduceMotion && !allowsMotion) || scenePhase != .active)
                    Button(paused || (reduceMotion && !allowsMotion) ? "播放演示" : "暂停演示", systemImage: paused || (reduceMotion && !allowsMotion) ? "play.circle" : "pause.circle") {
                        if reduceMotion && !allowsMotion { allowsMotion = true; paused = false }
                        else { paused.toggle() }
                    }
                        .font(.caption).buttonStyle(ClubMotionButton())
                }
            }
            else if let error = loader.error {
                VStack { Text(error).font(.caption); if url != nil { Button("重试") { loader.load(url) }.buttonStyle(SecondaryButton()) } }
            } else { ClubLoadingCard(title: "正在加载动作演示…") }
        }.task(id: url) { loader.load(url) }
            .onDisappear { loader.cancel() }
    }
}

private func partName(_ value: String) -> String {
    ["": "全部", "chest": "胸部", "back": "背部", "shoulders": "肩部", "upper arms": "手臂",
     "upper legs": "大腿", "glutes": "臀部", "lower legs": "小腿", "lower arms": "前臂", "neck": "颈部", "waist": "核心", "cardio": "有氧"][value.lowercased()] ?? value
}

private func equipmentName(_ value: String) -> String {
    ["body weight": "徒手", "dumbbell": "哑铃", "barbell": "杠铃", "cable": "拉力器",
     "band": "弹力带", "resistance band": "弹力带", "kettlebell": "壶铃", "smith machine": "史密斯机",
     "assisted": "辅助器械", "bosu ball": "半圆平衡球", "elliptical machine": "椭圆机",
     "ez barbell": "曲杆杠铃", "hammer": "训练锤", "leverage machine": "固定器械",
     "medicine ball": "药球", "olympic barbell": "奥林匹克杠铃", "roller": "滚筒",
     "rope": "训练绳", "skierg machine": "滑雪训练机", "sled machine": "雪橇训练器械",
     "stability ball": "健身球", "stationary bike": "健身车", "stepmill machine": "登阶机",
     "tire": "轮胎", "trap bar": "六角杠铃", "upper body ergometer": "上肢功率训练器",
     "weighted": "额外负重", "wheel roller": "健腹轮"][value.lowercased()] ?? value
}


private func muscleName(_ value: String) -> String {
    ["abductors": "髋外展肌群", "abs": "腹肌", "adductors": "髋内收肌群", "biceps": "肱二头肌",
     "calves": "小腿肌群", "cardiovascular system": "心肺", "delts": "三角肌", "forearms": "前臂",
     "glutes": "臀肌", "hamstrings": "大腿后侧肌群", "lats": "背阔肌", "levator scapulae": "肩胛提肌",
     "pectorals": "胸肌", "quads": "股四头肌", "serratus anterior": "前锯肌", "spine": "背部肌群",
     "traps": "斜方肌", "triceps": "肱三头肌", "upper back": "上背部"][value.lowercased()] ?? partName(value)
}



private struct CustomExerciseEditor: View {
    let initial: CustomExercise
    let owner: Int?
    let saved: (CustomExercise) -> Void
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft = CustomExercise()
    @State private var loaded = false
    @State private var error: String?
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    BojiGlassCard {
                        Text("动作名称").font(.headline.weight(.semibold))
                        TextField("例如：弹力带侧向走", text: $draft.name)
                            .padding(12)
                            .background(BojiColor.inputSurface, in: RoundedRectangle(cornerRadius: 10))
                        Text("1–60 字，使用你自己能辨认的名称。").font(.caption).foregroundStyle(BojiColor.textSecondary)
                    }
                    BojiGlassCard {
                        Text("记录方式").font(.headline.weight(.semibold))
                        BojiGlassSegmentedBar(
                            selection: $draft.unit,
                            options: [("次", "按次数"), ("秒", "按时长")]
                        )
                        Text(draft.unit == "秒" ? "每组填写持续秒数，例如平板支撑。" : "每组填写实际次数与可选重量；徒手动作保持 0。")
                            .font(.caption).foregroundStyle(BojiColor.textSecondary)
                    }
                    BojiGlassCard {
                        DisclosureGroup("补充肌群与器械（可选）") {
                            VStack(spacing: 12) {
                                Picker("主要部位", selection: $draft.muscle) {
                                    Text("未指定").tag("")
                                    ForEach(CustomExercise.muscles, id: \.self) { Text($0).tag($0) }
                                }
                                TextField("器械，例如弹力带、哑铃", text: $draft.equipment)
                                    .padding(10)
                                    .background(BojiColor.inputSurface, in: RoundedRectangle(cornerRadius: 10))
                            }
                            .padding(.top, 8)
                        }
                        .tint(BojiColor.inkPrimary)
                    }
                    if let error {
                        Text(error).font(.caption).foregroundStyle(.red).padding(.horizontal, 4)
                    }
                }
                .padding(16)
            }
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle("我的动作").navigationBarTitleDisplayMode(.inline)
            .onAppear { if !loaded { draft = initial; loaded = true } }
            .bojiOnChange(of: store.editingAccountID) { _, id in if owner != id { dismiss() } }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("保存") {
                    guard owner != nil, owner == store.editingAccountID else { error = "账号已变化，请重新打开。"; return }
                    if store.saveCustomExercise(draft), let actual = store.customExercises.first(where: { $0.id == draft.id }) { saved(actual); dismiss() }
                    else { error = store.takeMessage() }
                }.disabled(!loaded) }
            }
        }
        .clubKeyboardDone()
    }
}

struct ExerciseFilterSheet: View {
    @Binding var bodyPart: String
    @Binding var equipmentFilter: String
    @Binding var trainingType: String
    let parts: [String]
    let equipmentOptions: [String]
    let partName: (String) -> String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ClubNavigationStack132 {
            Form {
                Section("训练部位") {
                    Picker("部位", selection: $bodyPart) {
                        ForEach(parts, id: \.self) { part in
                            Text(part.isEmpty ? "全部部位" : partName(part)).tag(part)
                        }
                    }
                }

                Section("所需器械") {
                    Picker("器械", selection: $equipmentFilter) {
                        ForEach(equipmentOptions, id: \.self) { eq in
                            Text(eq.isEmpty ? "全部器械" : eq).tag(eq)
                        }
                    }
                }

                Section("训练类型") {
                    Picker("类型", selection: $trainingType) {
                        ForEach(["", "力量／稳定性", "有氧", "体能／全身", "拉伸／活动度"], id: \.self) { type in
                            Text(type.isEmpty ? "全部类型" : type).tag(type)
                        }
                    }
                }

                if !bodyPart.isEmpty || !equipmentFilter.isEmpty || !trainingType.isEmpty {
                    Section {
                        Button("重置所有筛选", role: .destructive) {
                            bodyPart = ""
                            equipmentFilter = ""
                            trainingType = ""
                        }
                    }
                }
            }.clubSettingsListChrome()
            .navigationTitle("动作筛选")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

#if DEBUG
#endif

// MARK: - 民间叫法（第 9 项：动作库语义搜索扩充）
//
// 与线上目录同步。保留原高频词表优先级，动作 ID 用于区分同名变式。
enum ExerciseAliases {
    /// 官方中文名 → 民间叫法。
    /// 官方中文名 → 民间叫法 / 常用名 / 英文缩写（#8：扩充到常见健身房叫法）。
    static let folkNames: [String: [String]] = [
        "杠铃卧推": ["卧推", "平板卧推", "平卧推", "推胸", "大卧推", "BP", "bench"],
        "上斜杠铃卧推": ["上斜卧推", "上斜推", "上胸推", "斜推"],
        "下斜杠铃卧推": ["下斜卧推", "下斜推", "下胸推"],
        "哑铃卧推": ["哑铃推胸", "DB卧推", "哑铃平推"],
        "上斜哑铃卧推": ["上斜哑铃", "上斜", "上胸", "哑铃上斜"],
        "哑铃飞鸟": ["飞鸟", "平板飞鸟", "夹胸飞鸟", "哑铃夹胸"],
        "上斜哑铃飞鸟": ["上斜飞鸟"],
        "坐姿推胸": ["器械推胸", "推胸机", "坐推"],
        "蝴蝶机夹胸": ["夹胸", "蝴蝶机", "蝴蝶夹胸", "器械夹胸", "PEC DECK"],
        "绳索夹胸": ["龙门夹胸", "十字夹胸", "龙门架夹胸", "拉力器夹胸", "cable fly"],
        "俯卧撑": ["俯撑", "撑地", "pushup", "push up"],
        "跪姿俯卧撑": ["跪撑", "女式俯卧撑", "跪姿俯撑"],
        "双杠臂屈伸": ["双杠", "臂屈伸", "双杠撑", "dips", "撑双杠"],
        "史密斯卧推": ["史密斯推胸", "史密斯平推"],
        "引体向上": ["引体", "拉杠", "单杠", "正手引体", "pull up", "引体上拉"],
        "反手引体向上": ["反手引体", "反握引体", "chin up"],
        "辅助引体向上": ["助力引体", "辅助引体", "器械引体"],
        "高位下拉": ["下拉", "颈前下拉", "背阔下拉", "宽握下拉", "lat pulldown"],
        "窄握高位下拉": ["窄握下拉", "V把下拉"],
        "坐姿划船": ["坐姿拉背", "拉力器划船", "绳索划船", "低位划船", "坐姿绳索划船"],
        "杠铃划船": ["划船", "俯身划船", "杠铃俯身划船", "BOR", "弯腰划船"],
        "单臂哑铃划船": ["单臂划船", "哑铃划船", "锯木式划船", "跪凳划船"],
        "T杠划船": ["T杠", "T型划船", "地雷管划船"],
        "硬拉": ["传统硬拉", "DL", "死举", "传统拉"],
        "相扑硬拉": ["相扑拉", "宽站硬拉", "sumo"],
        "罗马尼亚硬拉": ["罗马尼亚", "RDL", "罗马硬拉", "罗马"],
        "直腿硬拉": ["直腿拉", "SLDL"],
        "山羊挺身": ["背起", "罗马椅挺身", "挺身", "超人背起", "45度挺身"],
        "直臂下压": ["直臂下拉", "直臂压", "绳索直臂下压"],
        "面拉": ["绳索面拉", "拉面", "face pull"],
        "耸肩": ["哑铃耸肩", "杠铃耸肩", "练斜方"],
        "哑铃推举": ["肩推", "推肩", "哑铃肩推", "坐姿推举"],
        "杠铃推举": ["站姿推举", "实力推", "OHP", "颈前推举", "军推"],
        "阿诺德推举": ["阿诺德", "阿诺推举", "旋转推举"],
        "器械推肩": ["坐姿推肩", "推肩机"],
        "侧平举": ["侧平", "侧举", "哑铃侧平举", "飞鸟侧平", "练中束"],
        "绳索侧平举": ["单臂绳索侧平举", "拉力器侧平举"],
        "前平举": ["前举", "哑铃前平举", "练前束"],
        "俯身飞鸟": ["反向飞鸟", "俯身侧平举", "练后束", "后束飞鸟"],
        "反向蝴蝶机": ["反飞鸟", "蝴蝶机后束", "器械反飞鸟"],
        "直立划船": ["提拉", "杠铃提拉", "站姿提拉"],
        "哑铃弯举": ["二头弯举", "弯举", "哑铃二头", "练二头"],
        "杠铃弯举": ["杠铃二头", "站姿弯举"],
        "锤式弯举": ["锤弯", "锤式", "对握弯举"],
        "牧师凳弯举": ["牧师椅弯举", "斜托弯举", "托臂弯举"],
        "集中弯举": ["坐姿集中弯举", "单臂集中"],
        "绳索下压": ["下压", "三头下压", "绳索臂屈伸", "直杆下压", "pushdown"],
        "仰卧臂屈伸": ["碎颅者", "颅骨粉碎者", "skull crusher", "仰卧三头"],
        "哑铃颈后臂屈伸": ["颈后臂屈伸", "颈后三头", "过顶臂屈伸", "法式推举"],
        "窄距卧推": ["窄卧推", "窄握卧推", "三头卧推"],
        "凳上臂屈伸": ["板凳臂屈伸", "椅子撑", "反向撑"],
        "腕弯举": ["练前臂", "手腕弯举"],
        "杠铃深蹲": ["深蹲", "后蹲", "颈后深蹲", "背蹲", "蹲", "SQ"],
        "杠铃前蹲": ["前蹲", "颈前深蹲"],
        "高脚杯深蹲": ["高脚杯", "杯式深蹲", "哑铃高脚杯"],
        "徒手深蹲": ["空手蹲", "自重深蹲", "空蹲"],
        "史密斯深蹲": ["史密斯蹲", "史密斯机深蹲"],
        "哈克深蹲": ["哈克", "哈克机", "斜蹲"],
        "腿举": ["倒蹬", "蹬腿", "腿推", "45度腿举", "倒蹬机"],
        "腿屈伸": ["前踢", "伸腿", "坐姿伸腿", "踢腿", "股四头伸展"],
        "腿弯举": ["后勾", "勾腿", "俯卧腿弯举", "坐姿腿弯举", "腘绳肌弯举"],
        "保加利亚分腿蹲": ["保加利亚", "分腿蹲", "保加利亚蹲", "单腿蹲"],
        "弓步蹲": ["弓步", "箭步蹲", "箭步", "弓箭步", "行进弓步"],
        "臀桥": ["桥式", "臀桥起"],
        "杠铃臀推": ["臀推", "臀冲", "hip thrust", "杠铃臀冲"],
        "髋外展": ["臀外展", "坐姿外展", "夹腿机外开", "蚌式开合"],
        "髋内收": ["内收", "坐姿内收", "夹腿"],
        "站姿提踵": ["提踵", "踮脚", "练小腿", "小腿提踵"],
        "坐姿提踵": ["坐姿踮脚"],
        "壶铃摇摆": ["壶铃", "摇摆", "KB摆", "甩壶"],
        "箱式跳": ["跳箱", "跳台阶"],
        "平板支撑": ["平板", "支撑", "肘撑", "plank"],
        "侧平板支撑": ["侧撑", "侧平板"],
        "卷腹": ["仰卧起坐", "卷腹起", "练腹肌", "crunch"],
        "悬垂举腿": ["悬垂", "举腿", "吊杠举腿", "挂杠举腿"],
        "仰卧举腿": ["躺姿举腿", "平躺举腿"],
        "俄罗斯转体": ["转体", "俄式转体", "坐姿转体"],
        "死虫式": ["死虫", "死虫子"],
        "健腹轮": ["腹肌轮", "健腹轮滚动", "滚轮"],
        "登山跑": ["登山者", "爬山跑", "mountain climber"],
        "绳索卷腹": ["跪姿绳索卷腹", "跪姿卷腹"],
        "波比跳": ["波比", "burpee", "立卧撑跳"],
        "开合跳": ["开合", "jumping jack"],
        "农夫行走": ["农夫走", "提重走", "农夫"],
        "跳绳": ["跳绳子", "rope"],
        "划船机": ["划船器", "测功仪划船"],
        "动感单车": ["单车", "骑车", "室内单车", "健身车"],
        "椭圆机": ["椭圆", "漫步机"],
        "爬楼机": ["楼梯机", "登山机", "爬楼"],
        "自由泳": ["游泳", "泳池", "游泳馆", "swim", "swimming"],
        "蛙泳": ["游泳", "泳池"]
    ]

    /// 别名 → 官方中文名。多个别名指向同一官方名。
    static let canonical: [String: String] = {
        var map: [String: String] = [:]
        for (official, nicknames) in folkNames {
            for nickname in nicknames { map[nickname] = official }
        }
        return map
    }()

    /// #8 模糊搜索：统一大小写、去空格和符号，纠正常见错别字 / 口语后缀。
    static func normalized(_ raw: String) -> String {
        var text = raw.lowercased()
            .replacingOccurrences(of: "　", with: "")
            .components(separatedBy: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "·・-_/、，,.()（）"))).joined()
        let fixes: [(String, String)] = [
            ("双立臂", "双力臂"), ("双力壁", "双力臂"), ("倒立称", "倒立撑"),
            ("哥撒克", "哥萨克"), ("健复轮", "健腹轮"), ("碎卢者", "碎颅者"),
            ("瑜珈球", "瑜伽球"), ("壶玲", "壶铃"), ("俯卧称", "俯卧撑"),
            ("哑玲", "哑铃"), ("亚铃", "哑铃"), ("哑林", "哑铃"), ("压铃", "哑铃"), ("雅铃", "哑铃"),
            ("杠玲", "杠铃"), ("缸铃", "杠铃"), ("干铃", "杠铃"), ("钢铃", "杠铃"),
            ("壸铃", "壶铃"), ("湖铃", "壶铃"), ("史密丝", "史密斯"), ("史米斯", "史密斯"),
            ("胡蝶机", "蝴蝶机"), ("绳所", "绳索"), ("钢线", "绳索"),
            ("二头肌", "二头"), ("三头肌", "三头"), ("肱二头", "二头"), ("肱三头", "三头"),
            ("胸肌", "胸"), ("背肌", "背"), ("腹肌", "腹"), ("臀肌", "臀"), ("三角肌", "肩"),
            ("卧堆", "卧推"), ("卧退", "卧推"), ("我推", "卧推"),
            ("深吨", "深蹲"), ("深顿", "深蹲"), ("硬啦", "硬拉"), ("划传", "划船"), ("弯局", "弯举"), ("引休", "引体"),
            ("飞肩", "侧平举"), ("推肩", "肩推"), ("大飞鸟", "蝴蝶机夹胸"), ("倒蹬", "腿举"), ("臀推", "臀桥"),
            ("顶髋", "臀桥"), ("踢腿机", "腿屈伸"), ("勾腿", "腿弯举"), ("单手", "单臂"), ("单脚", "单腿"),
            ("的动作", ""), ("动作", "")
        ]
        for (wrong, right) in fixes { text = text.replacingOccurrences(of: wrong, with: right) }
        return text
    }

    /// 去掉器械 / 姿势前缀后的「核心动作词」，用于搜不到时降级重试（「坐姿哑铃推举」→「推举」）。
    static func coreTerms(_ raw: String) -> [String] {
        let prefixes = ["杠铃", "哑铃", "壶铃", "绳索", "器械", "史密斯", "拉力器", "龙门架", "坐姿", "站姿", "俯身", "仰卧", "俯卧",
                        "上斜", "下斜", "平板", "单臂", "双臂", "单腿", "窄握", "宽握", "反握", "正握", "对握", "交替", "自重", "徒手"]
        var core = normalized(raw)
        var changed = true
        while changed {
            changed = false
            for p in prefixes where core.hasPrefix(p) && core.count > p.count + 1 {
                core = String(core.dropFirst(p.count)); changed = true
            }
        }
        var out: [String] = []
        if core != normalized(raw), core.count >= 2 { out.append(core) }
        // 最后再退一步：取后两个字（多数中文动作名以「推/拉/蹲/举/划船/弯举」结尾）。
        if core.count > 2 { out.append(String(core.suffix(2))) }
        return out
    }

    /// 把输入展开成候选中文名：官方名优先 → 别名互相包含 / 官方名包含 → 原样 → 核心词降级。
    static func expandedChinese(for raw: String) -> [String] {
        let key = normalized(raw)
        var out: [String] = []
        if let official = canonical[raw] ?? canonical[key] { out.append(official) }
        if key.count >= 1 {
            for (nickname, official) in canonical {
                let nick = normalized(nickname)
                if nick == key || (key.count >= 2 && (nick.hasPrefix(key) || nick.contains(key))) || (nick.count >= 2 && key.contains(nick)) {
                    out.append(official)
                }
            }
            for official in folkNames.keys where key.count >= 2 && normalized(official).contains(key) {
                out.append(official)
            }
        }
        out.append(raw)
        if key != raw { out.append(key) }
        var seen = Set<String>()
        // 官方名越短越可能是用户要的「基础动作」，排在前面；原样输入保持在官方名之后。
        let officials = out.dropLast(key != raw ? 2 : 1).sorted { $0.count < $1.count }
        return (officials + [raw, key]).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// 动作的民间叫法（展示在动作名下方，最多 3 个）。
    static func nicknames(for displayName: String) -> [String] {
        let aliases = folkNames[displayName] ?? CatalogTerms.byName[displayName] ?? []
        return Array(aliases.filter { $0.unicodeScalars.contains { $0.value > 0x2E80 } }.prefix(3))
    }

    /// 本地联想：在给定名称集合里按「官方名 / 别名 / 模糊」命中。
    static func matches(_ query: String, in names: [String]) -> [String] {
        let raw = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard raw.count >= 1 else { return names }
        let key = normalized(raw)
        let expanded = Set(expandedChinese(for: raw))
        let exact = catalogName(for: raw)
        return names.filter { name in
            let n = normalized(name)
            if n.contains(key) { return true }
            if expanded.contains(name) || name == exact { return true }
            if let terms = CatalogTerms.byName[name], terms.contains(where: { $0.localizedCaseInsensitiveContains(raw) }) { return true }
            if (folkNames[name] ?? []).contains(where: { normalized($0).contains(key) }) { return true }
            // 字符级模糊：输入的每个字都按顺序出现在名称里（「哑卧」→「哑铃卧推」）。
            return key.count >= 2 && isSubsequence(key, of: n)
        }
    }

    static func isSubsequence(_ needle: String, of haystack: String) -> Bool {
        var it = haystack.makeIterator()
        for ch in needle {
            var found = false
            while let next = it.next() { if next == ch { found = true; break } }
            if !found { return false }
        }
        return true
    }
}


// MARK: - BUILD183 #16：动作库的小人形筛选 + 长按预览

/// 动作库左上的小人形（正面 + 背面）：点哪块就筛哪块（单选，再点同一块取消）。
struct B183LibraryBodyFilter: View {
    /// 当前筛选的动作库部位（chest / back / shoulders / upper arms / upper legs / glutes / lower legs / waist）。
    let selectedPart: String
    let onSelect: (String) -> Void
    @Environment(\.bojiTheme) private var theme

    static func part(for muscle: B180HeatMuscle) -> String {
        switch muscle {
        case .chest: return "chest"
        case .back: return "back"
        case .shoulders: return "shoulders"
        case .arms: return "upper arms"
        case .core: return "waist"
        case .glutes: return "glutes"
        case .thighs: return "upper legs"
        case .calves: return "lower legs"
        }
    }

    var body: some View {
        HStack(spacing: 4) {
            figure(.front)
            figure(.back)
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.75), value: selectedPart)
    }

    private func figure(_ side: B180AnatomySide) -> some View {
        ZStack {
            B180AnatomyShape(elements: B180AnatomyGeometry.silhouette)
                .fill(BojiColor.textTertiary.opacity(0.10))
            ForEach(B180AnatomyGeometry.visibleMuscles(on: side), id: \.self) { muscle in
                let part = Self.part(for: muscle)
                let on = selectedPart == part
                let shape = B180AnatomyShape(elements: B180AnatomyGeometry.elements(for: muscle, side: side))
                shape
                    .fill(on ? theme.accent : BojiColor.textTertiary.opacity(0.26))
                    .contentShape(shape)
                    .onTapGesture {
                        BojiHaptics.selection()
                        onSelect(part)
                    }
                    .accessibilityElement()
                    .accessibilityLabel(muscle.rawValue)
                    .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction { onSelect(part) }
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// 长按动作卡片的预览：大图、名字、器械 · 肌群、我的历史最佳。
struct B183LibraryPreview: View {
    let item: LibraryExercise
    let best: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            BojiThumbImage(urlString: ExerciseMediaPolicy.thirdPartyDemoEnabled ? item.imageURL : nil,
                           fallback: item.displayName, isCardio: item.trainingTypeZH == "有氧")
                .frame(width: 300, height: 240)
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(item.displayName)
                    .font(.system(size: 22, weight: .bold))
                Text(item.equipmentLabel + "  " + item.muscleLabel)
                    .font(.system(size: 15))
                    .foregroundStyle(BojiColor.textSecondary)
                if let best, best > 0 {
                    Text("我的最佳 \(best.formatted(.number.precision(.fractionLength(0...1)))) kg")
                        .font(.system(size: 15, weight: .semibold).monospacedDigit())
                        .foregroundStyle(BojiColor.emerald)
                }
                let nick = ExerciseAliases.nicknames(for: item.displayName)
                if !nick.isEmpty {
                    Text("又叫 " + nick.prefix(3).joined(separator: " / "))
                        .font(.system(size: 13))
                        .foregroundStyle(BojiColor.textTertiary)
                }
            }
            .padding(.horizontal, 4)
        }
        .padding(16)
        .frame(width: 332)
        .background(BojiColor.cardSurface)
    }
}

// 每行依次为动作 ID、正式名称、别名、英文和拼音检索词。仅在本地搜索时解析一次。
private enum CatalogTerms {
    private static let source = """
        0652|引体向上|引体;正手引体;宽握引体;拉单杠;单杠引体|pull-up;yintixiangshang;ytxs;yinti;yt;zhengshouyinti;zsyt;kuanwoyinti;kwyt;ladangang;ldg;dangangyinti;dgyt
        1429|宽握引体向上||wide grip pull-up;kuanwoyintixiangshang;kwytxs
        1326|反手引体向上|反握引体;反手引体;二头引体|chin-up;fanshouyintixiangshang;fsytxs;fanwoyinti;fwyt;fanshouyinti;fsyt;ertouyinti;etyt
        0651|对握引体向上||pull up (neutral grip);duiwoyintixiangshang;dwytxs
        0253|窄距对握引体向上||chin-ups (narrow parallel grip);zhaijuduiwoyintixiangshang;zjdwytxs
        0017|助力引体向上|辅助引体;助力引体;器械引体;新手引体|assisted pull-up;zhuliyintixiangshang;zlytxs;fuzhuyinti;fzyt;zhuliyinti;zlyt;qixieyinti;qxyt;xinshouyinti;xsyt
        0015|助力对握引体向上||assisted parallel close grip pull-up;zhuliduiwoyintixiangshang;zldwytxs
        0970|弹力带辅助引体向上||band assisted pull-up;tanlidaifuzhuyintixiangshang;tldfzytxs
        0841|负重引体向上||weighted pull-up;fuzhongyintixiangshang;fzytxs
        0499|反向划船||inverted row;fanxianghuachuan;fxhc
        2300|屈膝反向划船||inverted row bent knees;quxifanxianghuachuan;qxfxhc
        0808|悬挂训练带划船||suspended row;xuanguaxunliandaihuachuan;xgxldhc
        0688|肩胛引体向上||scapular pull-up;jianjiayintixiangshang;jjytxs
        0027|杠铃俯身划船|杠铃划船;俯身划船;练背划船|barbell bent over row;ganglingfushenhuachuan;glfshc;ganglinghuachuan;glhc;fushenhuachuan;fshc;lianbeihuachuan;lbhc
        0118|反握杠铃俯身划船||barbell reverse grip bent over row;fanwoganglingfushenhuachuan;fwglfshc
        3017|潘德雷划船||barbell pendlay row;pandeleihuachuan;pdlhc
        0074|杠铃架上硬拉||barbell rack pull;ganglingjiashangyingla;gljsyl
        0293|双臂哑铃俯身划船|哑铃俯身划船;双臂哑铃划船;双哑铃划船|dumbbell bent over row;shuangbiyalingfushenhuachuan;sbylfshc;yalingfushenhuachuan;ylfshc;shuangbiyalinghuachuan;sbylhc;shuangyalinghuachuan;sylhc
        0292|单臂哑铃划船|单臂哑铃俯身划船;哑铃单臂划船;单手哑铃划船;哑铃划船;单臂划船;锯木划船|dumbbell one arm bent-over row;danbiyalinghuachuan;dbylhc;danbiyalingfushenhuachuan;dbylfshc;yalingdanbihuachuan;yldbhc;danshouyalinghuachuan;dsylhc;yalinghuachuan;ylhc;danbihuachuan;dbhc;jumuhuachuan;jmhc
        0327|上斜凳哑铃划船||dumbbell incline row;shangxiedengyalinghuachuan;sxdylhc
        3541|上斜凳哑铃Y字举||dumbbell incline y-raise;shangxiedengyalingyziju;sxdylyzj
        0150|宽握高位下拉|宽握下拉;高位下拉;拉背;龙门架下拉;背阔肌下拉;下拉;宽握拉背;龙门架拉背|cable bar lateral pulldown;kuanwogaoweixiala;kwgwxl;kuanwoxiala;kwxl;gaoweixiala;gwxl;labei;lb;longmenjiaxiala;lmjxl;beikuojixiala;bkjxl;xiala;xl;kuanwolabei;kwlb;longmenjialabei;lmjlb
        2616|V把高位下拉|窄握高位下拉;V把下拉;对握高位下拉;窄距下拉;V字把下拉;V把拉背|cable lateral pulldown with v-bar;vbagaoweixiala;vbgwxl;zhaiwogaoweixiala;zwgwxl;vbaxiala;vbxl;duiwogaoweixiala;dwgwxl;zhaijuxiala;zjxl;vzibaxiala;vzbxl;vbalabei;vblb
        0245|反握高位下拉|反手高位下拉;反握下拉;窄反握下拉;反握拉背|cable underhand pulldown;fanwogaoweixiala;fwgwxl;fanshougaoweixiala;fsgwxl;fanwoxiala;fwxl;zhaifanwoxiala;zfwxl;fanwolabei;fwlb
        0818|对握高位下拉|对握拉背|twin handle parallel grip lat pulldown;duiwogaoweixiala;dwgwxl;duiwolabei;dwlb
        3563|单臂高位下拉|单手高位下拉;单臂下拉;单侧下拉;单臂拉背|cable one arm pulldown;danbigaoweixiala;dbgwxl;danshougaoweixiala;dsgwxl;danbixiala;dbxl;dancexiala;dcxl;danbilabei;dblb
        0238|直臂下拉|绳索直臂下压;直臂下压;龙门架直臂下拉;直臂下拉背阔;龙门架拉背|cable straight arm pulldown;zhibixiala;zbxl;shengsuozhibixiaya;sszbxy;zhibixiaya;zbxy;longmenjiazhibixiala;lmjzbxl;zhibixialabeikuo;zbxlbk;longmenjialabei;lmjlb
        0237|绳索直臂下拉|直臂下压;龙门架直臂下压;绳索直臂下压;龙门架直臂下拉;龙门架拉背|cable straight arm pulldown (with rope);shengsuozhibixiala;sszbxl;zhibixiaya;zbxy;longmenjiazhibixiaya;lmjzbxy;shengsuozhibixiaya;sszbxy;longmenjiazhibixiala;lmjzbxl;longmenjialabei;lmjlb
        0861|绳索坐姿划船|坐姿划船;低位划船;坐姿绳索划船;龙门架坐姿划船;坐姿拉背|cable seated row;shengsuozuozihuachuan;sszzhc;zuozihuachuan;zzhc;diweihuachuan;dwhc;zuozishengsuohuachuan;zzsshc;longmenjiazuozihuachuan;lmjzzhc;zuozilabei;zzlb
        0218|宽握绳索坐姿划船|宽握坐姿划船;宽距划船;上背划船;宽握龙门架坐姿划船|cable seated wide-grip row;kuanwoshengsuozuozihuachuan;kwsszzhc;kuanwozuozihuachuan;kwzzhc;kuanjuhuachuan;kjhc;shangbeihuachuan;sbhc;kuanwolongmenjiazuozihuachuan;kwlmjzzhc
        0214|绳索坐姿交替单臂划船|龙门架坐姿交替单臂划船;绳索坐姿交替单手划船|cable seated one arm alternate row;shengsuozuozijiaotidanbihuachuan;sszzjtdbhc;longmenjiazuozijiaotidanbihuachuan;lmjzzjtdbhc;shengsuozuozijiaotidanshouhuachuan;sszzjtdshc
        0189|绳索单臂俯身划船|龙门架单臂俯身划船;绳索单手俯身划船|cable one arm bent over row;shengsuodanbifushenhuachuan;ssdbfshc;longmenjiadanbifushenhuachuan;lmjdbfshc;shengsuodanshoufushenhuachuan;ssdsfshc
        0579|器械高位下拉|器械拉背|lever front pulldown;qixiegaoweixiala;qxgwxl;qixielabei;qxlb
        0581|器械高位划船||lever high row;qixiegaoweihuachuan;qxgwhc
        0588|器械窄握坐姿划船||lever narrow grip seated row;qixiezhaiwozuozihuachuan;qxzwzzhc
        1350|器械坐姿划船|固定器械划船;器械划船;坐姿器械划船;划船机划船|lever seated row;qixiezuozihuachuan;qxzzhc;gudingqixiehuachuan;gdqxhc;qixiehuachuan;qxhc;zuoziqixiehuachuan;zzqxhc;huachuanjihuachuan;hcjhc
        1313|器械单臂划船|器械单手划船|lever unilateral row;qixiedanbihuachuan;qxdbhc;qixiedanshouhuachuan;qxdshc
        0606|T杠划船|地雷管划船;T把划船|lever t bar row;tganghuachuan;tghc;dileiguanhuachuan;dlghc;tbahuachuan;tbhc
        3200|T杠划船（V把）|T杠划船|lever bent-over row with v-bar;tganghuachuanvba;tghcvb;tganghuachuan;tghc
        1359|史密斯俯身划船||smith bent over row;shimisifushenhuachuan;smsfshc
        1361|反握史密斯俯身划船||smith reverse grip bent over row;fanwoshimisifushenhuachuan;fwsmsfshc
        0541|壶铃单臂划船|壶铃单手划船|kettlebell one arm row;hulingdanbihuachuan;hldbhc;hulingdanshouhuachuan;hldshc
        1345|壶铃双臂划船||kettlebell two arm row;hulingshuangbihuachuan;hlsbhc
        3144|弹力带坐姿划船||resistance band seated straight back row;tanlidaizuozihuachuan;tldzzhc
        0974|弹力带窄握下拉||band close-grip pulldown;tanlidaizhaiwoxiala;tldzwxl
        0983|弹力带跪姿单臂下拉|弹力带跪姿单手下拉|band kneeling one arm pulldown;tanlidaiguizidanbixiala;tldgzdbxl;tanlidaiguizidanshouxiala;tldgzdsxl
        0489|罗马椅背伸|山羊挺身;背部挺身;罗马椅;下背挺身;练臀山羊挺身|hyperextension;luomayibeishen;lmybs;shanyangtingshen;syts;beibutingshen;bbts;luomayi;lmy;xiabeitingshen;xbts;liantunshanyangtingshen;ltsyts
        0573|器械背伸||lever back extension;qixiebeishen;qxbs
        1346|跪姿背阔肌拉伸||kneeling lat stretch;guizibeikuojilashen;gzbkjls
        1365|上背部拉伸||upper back stretch;shangbeibulashen;sbbls
        0043|杠铃深蹲|杠铃后蹲;后蹲;深蹲;三大项深蹲;颈后深蹲;自由深蹲|barbell full squat;ganglingshendun;glsd;ganglinghoudun;glhd;houdun;hd;shendun;sd;sandaxiangshendun;sdxsd;jinghoushendun;jhsd;ziyoushendun;zysd
        1436|高杠深蹲||barbell high bar squat;gaogangshendun;ggsd
        1435|低杠深蹲||barbell low bar squat;digangshendun;dgsd
        0042|杠铃前蹲|颈前深蹲;前蹲|barbell front squat;ganglingqiandun;glqd;jingqianshendun;jqsd;qiandun;qd
        0026|杠铃箱式深蹲||barbell bench squat;ganglingxiangshishendun;glxssd
        0054|杠铃弓步蹲|杠铃箭步蹲|barbell lunge;ganglinggongbudun;glgbd;ganglingjianbudun;gljbd
        0078|杠铃后撤弓步蹲|杠铃后撤箭步蹲|barbell rear lunge;ganglinghouchegongbudun;glhcgbd;ganglinghouchejianbudun;glhcjbd
        0099|杠铃分腿蹲|杠铃保加利亚|barbell single leg split squat;ganglingfentuidun;glftd;ganglingbaojialiya;glbjly
        0114|杠铃登阶||barbell step-up;ganglingdengjie;gldj
        1760|哑铃高脚杯深蹲|高脚杯深蹲;哑铃高脚杯;杯式深蹲|dumbbell goblet squat;yalinggaojiaobeishendun;ylgjbsd;gaojiaobeishendun;gjbsd;yalinggaojiaobei;ylgjb;beishishendun;bssd
        0413|哑铃深蹲||dumbbell squat;yalingshendun;ylsd
        0336|哑铃弓步蹲|哑铃弓步;哑铃箭步蹲;箭步蹲;弓箭步|dumbbell lunge;yalinggongbudun;ylgbd;yalinggongbu;ylgb;yalingjianbudun;yljbd;jianbudun;jbd;gongjianbu;gjb
        0381|哑铃后撤弓步蹲|哑铃后撤箭步蹲|dumbbell rear lunge;yalinghouchegongbudun;ylhcgbd;yalinghouchejianbudun;ylhcjbd
        0410|哑铃保加利亚分腿蹲|哑铃后脚抬高分腿蹲;保加利亚蹲;保加利亚分腿蹲;单腿蹲;哑铃保加利亚;翘臀神动作;哑铃保加利亚保加利亚|dumbbell single leg split squat;yalingbaojialiyafentuidun;ylbjlyftd;yalinghoujiaotaigaofentuidun;ylhjtgftd;baojialiyadun;bjlyd;baojialiyafentuidun;bjlyftd;dantuidun;dtd;yalingbaojialiya;ylbjly;qiaotunshendongzuo;qtsdz;yalingbaojialiyabaojialiya;ylbjlybjly
        0431|哑铃登阶||dumbbell step-up;yalingdengjie;yldj
        0534|壶铃高脚杯深蹲||kettlebell goblet squat;hulinggaojiaobeishendun;hlgjbsd
        0533|壶铃前蹲||kettlebell front squat;hulingqiandun;hlqd
        2368|徒手分腿蹲|徒手保加利亚|split squats;tushoufentuidun;tsftd;tushoubaojialiya;tsbjly
        3470|徒手前弓步蹲|徒手前箭步蹲|forward lunge (male);tushouqiangongbudun;tsqgbd;tushouqianjianbudun;tsqjbd
        1460|行走弓步蹲|行进弓步蹲;箭步走;弓步走;行走箭步蹲|walking lunge;xingzougongbudun;xzgbd;xingjingongbudun;xjgbd;jianbuzou;jbz;gongbuzou;gbz;xingzoujianbudun;xzjbd
        3769|交叉后撤弓步蹲|交叉后撤箭步蹲|curtsey squat;jiaochahouchegongbudun;jchcgbd;jiaochahouchejianbudun;jchcjbd
        0514|深蹲跳||jump squat;shenduntiao;sdt
        3582|交替弓步跳||lunge with jump;jiaotigongbutiao;jtgbt
        1759|手枪深蹲||single leg squat (pistol) male;shouqiangshendun;sqsd
        1004|弹力带深蹲||band squat;tanlidaishendun;tldsd
        1001|弹力带分腿蹲|弹力带保加利亚|band single leg split squat;tanlidaifentuidun;tldftd;tanlidaibaojialiya;tldbjly
        0770|史密斯深蹲|史密斯后蹲|smith squat;shimisishendun;smssd;shimisihoudun;smshd
        1433|史密斯前蹲||smith front squat (clean grip);shimisiqiandun;smsqd
        0750|史密斯箱式深蹲||smith chair squat;shimisixiangshishendun;smsxssd
        0768|史密斯保加利亚分腿蹲|史密斯后脚抬高分腿蹲;史密斯保加利亚;史密斯分腿蹲;史密斯保加利亚保加利亚|smith single leg split squat;shimisibaojialiyafentuidun;smsbjlyftd;shimisihoujiaotaigaofentuidun;smshjtgftd;shimisibaojialiya;smsbjly;shimisifentuidun;smsftd;shimisibaojialiyabaojialiya;smsbjlybjly
        3142|史密斯相扑深蹲||smith sumo squat;shimisixiangpushendun;smsxpsd
        0743|哈克深蹲机深蹲|哈克深蹲;哈克机;哈克机深蹲;固定深蹲|sled hack squat;hakeshendunjishendun;hksdjsd;hakeshendun;hksd;hakeji;hkj;hakejishendun;hkjsd;gudingshendun;gdsd
        0739|45度腿举|腿举;倒蹬机;倒蹬;腿举机;45度倒蹬;器械腿举|sled 45в° leg press;45dutuiju;45dtj;tuiju;tj;daodengji;ddj;daodeng;dd;tuijuji;tjj;45dudaodeng;45ddd;qixietuiju;qxtj
        0740|宽站距45度腿举|宽距倒蹬;宽站距腿举;宽距腿举;宽站距45度倒蹬|sled 45в° leg wide press;kuanzhanju45dutuiju;kzj45dtj;kuanjudaodeng;kjdd;kuanzhanjutuiju;kzjtj;kuanjutuiju;kjtj;kuanzhanju45dudaodeng;kzj45ddd
        1425|单腿45度腿举|单腿倒蹬;单腿腿举;单腿45度倒蹬|sled 45 degrees one leg press;dantui45dutuiju;dt45dtj;dantuidaodeng;dtdd;dantuituiju;dttj;dantui45dudaodeng;dt45ddd
        0585|坐姿腿屈伸|腿屈伸;腿伸展;踢腿机;股四头肌器械;坐姿踢腿|lever leg extension;zuozituiqushen;zztqs;tuiqushen;tqs;tuishenzhan;tsz;tituiji;ttj;gusitoujiqixie;gstjqx;zuozititui;zztt
        3007|弹力带腿屈伸||resistance band leg extension;tanlidaituiqushen;tldtqs
        0586|俯卧腿弯举|卧姿腿弯举;俯卧勾腿;趴姿勾腿;大腿后侧弯举|lever lying leg curl;fuwotuiwanju;fwtwj;wozituiwanju;wztwj;fuwogoutui;fwgt;pazigoutui;pzgt;datuihoucewanju;dthcwj
        0599|坐姿腿弯举|腿弯举;坐姿勾腿;勾腿机|lever seated leg curl;zuozituiwanju;zztwj;tuiwanju;twj;zuozigoutui;zzgt;goutuiji;gtj
        0582|跪姿单腿腿弯举||lever kneeling leg curl;guizidantuituiwanju;gzdttwj
        0339|俯卧哑铃腿弯举||dumbbell lying femoral;fuwoyalingtuiwanju;fwyltwj
        3193|臀腿挺身||glute-ham raise;tuntuitingshen;ttts
        0496|北欧腿弯举（凳上固定）|北欧腿弯举|inverse leg curl (bench support);beioutuiwanjudengshangguding;botwjdsgd;beioutuiwanju;botwj
        0696|自助北欧腿弯举（地面）|自助北欧腿弯举|self assisted inverse leg curl (on floor);zizhubeioutuiwanjudimian;zzbotwjdm;zizhubeioutuiwanju;zzbotwj
        0598|坐姿髋内收|坐姿内收;夹腿机;髋内收;内收机;练大腿内侧|lever seated hip adduction;zuozikuanneishou;zzkns;zuozineishou;zzns;jiatuiji;jtj;kuanneishou;kns;neishouji;nsj;liandatuineice;ldtnc
        0168|绳索髋内收|龙门架髋内收|cable hip adduction;shengsuokuanneishou;sskns;longmenjiakuanneishou;lmjkns
        3667|侧卧髋内收||side lying hip adduction (male);cewokuanneishou;cwkns
        1511|腘绳肌拉伸||hamstring stretch;guoshengjilashen;gsjls
        0613|侧卧股四头肌拉伸||lying (side) quads stretch;cewogusitoujilashen;cwgstjls
        1494|蝴蝶式内收肌拉伸||butterfly yoga pose;hudieshineishoujilashen;hdsnsjls
        1604|世界上最棒的拉伸||world greatest stretch;shijieshangzuibangdelashen;sjszbdls
        1576|仰卧抬腿腘绳肌拉伸||leg up hamstring stretch;yangwotaituiguoshengjilashen;ywttgsjls
        0274|卷腹|仰卧卷腹;练腹肌;腹肌卷腹|crunch floor;juanfu;jf;yangwojuanfu;ywjf;lianfuji;lfj;fujijuanfu;fjjf
        0735|仰卧起坐||sit-up v. 2;yangwoqizuo;ywqz
        0282|下斜仰卧起坐||decline sit-up;xiaxieyangwoqizuo;xxywqz
        0271|健身球卷腹||crunch (on stability ball);jianshenqiujuanfu;jsqjf
        0262|交叉卷腹||cross body crunch;jiaochajuanfu;jcjf
        0635|侧卧卷腹||oblique crunches floor;cewojuanfu;cwjf
        0006|仰卧交替摸脚跟||alternate heel touchers;yangwojiaotimojiaogen;ywjtmjg
        0003|仰卧自行车卷腹|空中脚踏车;自行车卷腹;单车卷腹;踩单车|air bike;yangwozixingchejuanfu;ywzxcjf;kongzhongjiaotache;kzjtc;zixingchejuanfu;zxcjf;danchejuanfu;dcjf;caidanche;cdc
        0872|反向卷腹||reverse crunch;fanxiangjuanfu;fxjf
        0871|团身卷腹||tuck crunch;tuanshenjuanfu;tsjf
        0507|V字两头起|两头起;V字卷腹;仰卧两头起|jackknife sit-up;vziliangtouqi;vzltq;liangtouqi;ltq;vzijuanfu;vzjf;yangwoliangtouqi;ywltq
        0459|仰卧交替打腿||flutter kicks;yangwojiaotidatui;ywjtdt
        0011|助力悬垂提膝||assisted hanging knee raise;zhulixuanchuitixi;zlxctx
        0475|悬垂直腿举腿|悬垂直倒蹬腿|hanging straight leg raise;xuanchuizhituijutui;xcztjt;xuanchuizhidaodengtui;xczddt
        1761|悬垂侧向提膝||hanging oblique knee raise;xuanchuicexiangtixi;xccxtx
        2963|队长椅直腿举腿|队长椅直倒蹬腿|captains chair straight leg raise;duichangyizhituijutui;dcyztjt;duichangyizhidaodengtui;dcyzddt
        0620|凳上仰卧举腿||lying leg raise flat bench;dengshangyangwojutui;dsywjt
        0865|仰卧举腿抬髋||lying leg-hip raise;yangwojutuitaikuan;ywjttk
        0689|坐姿举腿||seated leg raise;zuozijutui;zzjt
        0276|死虫式|Dead Bug;死虫;核心稳定|dead bug;sichongshi;scs;deadbug;sichong;sc;hexinwending;hxwd
        0687|俄罗斯转体|俄式转体;转体练侧腹|russian twist;eluosizhuanti;elszt;eshizhuanti;eszt;zhuantiliancefu;ztlcf
        0846|负重俄罗斯转体||weighted russian twist;fuzhongeluosizhuanti;fzelszt
        0845|悬腿负重俄罗斯转体||weighted russian twist (legs up);xuantuifuzhongeluosizhuanti;xtfzelszt
        0832|负重卷腹||weighted crunch;fuzhongjuanfu;fzjf
        2135|负重平板支撑||weighted front plank;fuzhongpingbanzhicheng;fzpbzc
        0464|高位平板支撑转体||front plank with twist;gaoweipingbanzhichengzhuanti;gwpbzczt
        3699|高位平板支撑交替拍肩||shoulder tap;gaoweipingbanzhichengjiaotipaijian;gwpbzcjtpj
        3239|跪姿平板支撑拍肩||kneeling plank tap shoulder (male);guizipingbanzhichengpaijian;gzpbzcpj
        0705|侧桥|侧平板支撑;侧平板;侧支撑|side bridge v. 2;ceqiao;cq;cepingbanzhicheng;cpbzc;cepingban;cpb;cezhicheng;czc
        3663|反向平板支撑抬腿||reverse plank with leg lift;fanxiangpingbanzhichengtaitui;fxpbzctt
        0857|跪姿健腹轮|健腹轮;腹肌轮|wheel rollerout;guizijianfulun;gzjfl;jianfulun;jfl;fujilun;fjl
        0650|健身球收膝||pull-in (on stability ball);jianshenqiushouxi;jsqsx
        0807|悬挂训练带收膝||suspended reverse crunch;xuanguaxunliandaishouxi;xgxldsx
        0805|悬挂训练带前伸||suspended abdominal fallout;xuanguaxunliandaiqianshen;xgxldqs
        0175|绳索跪姿卷腹|龙门架卷腹;绳索卷腹;跪姿卷腹;跪姿绳索卷腹;磕头卷腹;龙门架跪姿卷腹|cable kneeling crunch;shengsuoguizijuanfu;ssgzjf;longmenjiajuanfu;lmjjf;shengsuojuanfu;ssjf;guizijuanfu;gzjf;guizishengsuojuanfu;gzssjf;ketoujuanfu;ktjf;longmenjiaguizijuanfu;lmjgzjf
        0862|绳索伐木式转体（高位向低位）|龙门架伐木式转体（高位向低位）;绳索伐木式转体|cable twist (up-down);shengsuofamushizhuantigaoweixiangdiwei;ssfmsztgwxdw;longmenjiafamushizhuantigaoweixiangdiwei;lmjfmsztgwxdw;shengsuofamushizhuanti;ssfmszt
        0230|绳索斜向上提拉|龙门架斜向上提拉|cable standing lift;shengsuoxiexiangshangtila;ssxxstl;longmenjiaxiexiangshangtila;lmjxxstl
        0243|绳索水平转体|龙门架水平转体|cable twist;shengsuoshuipingzhuanti;ssspzt;longmenjiashuipingzhuanti;lmjspzt
        0979|弹力带帕洛夫推||band horizontal pallof press;tanlidaipaluofutui;tldplft
        1005|弹力带站姿卷腹||band standing crunch;tanlidaizhanzijuanfu;tldzzjf
        0407|哑铃侧屈||dumbbell side bend;yalingcequ;ylcq
        1452|器械坐姿卷腹||lever seated crunch;qixiezuozijuanfu;qxzzjf
        3147|骨盆后倾练习||pelvic tilt;gupenhouqinglianxi;gphqlx
        1471|毛毛虫爬行||inchworm;maomaochongpaxing;mmcpx
        0426|站姿哑铃肩推|哑铃推举;站姿肩推;站姿哑铃推举;站姿推肩;哑铃站姿肩推;站姿哑铃推肩|dumbbell standing overhead press;zhanziyalingjiantui;zzyljt;yalingtuiju;yltj;zhanzijiantui;zzjt;zhanziyalingtuiju;zzyltj;zhanzituijian;zztj;yalingzhanzijiantui;ylzzjt;zhanziyalingtuijian
        0405|坐姿哑铃肩推|哑铃坐姿推举;坐姿肩推;哑铃推举;坐姿哑铃推举;哑铃推肩;坐姿推肩;推肩;坐姿哑铃推肩|dumbbell seated shoulder press;zuoziyalingjiantui;zzyljt;yalingzuozituiju;ylzztj;zuozijiantui;zzjt;yalingtuiju;yltj;zuoziyalingtuiju;zzyltj;yalingtuijian;zuozituijian;zztj;tuijian;tj;zuoziyalingtuijian
        0404|坐姿对握哑铃肩推|坐姿对握哑铃推肩|dumbbell seated shoulder press (parallel grip);zuoziduiwoyalingjiantui;zzdwyljt;zuoziduiwoyalingtuijian;zzdwyltj
        0427|站姿对握哑铃肩推|站姿对握哑铃推肩|dumbbell standing palms in press;zhanziduiwoyalingjiantui;zzdwyljt;zhanziduiwoyalingtuijian;zzdwyltj
        0361|单臂哑铃肩推|单臂哑铃推肩;单手哑铃肩推|dumbbell one arm shoulder press;danbiyalingjiantui;dbyljt;danbiyalingtuijian;dbyltj;danshouyalingjiantui;dsyljt
        2137|阿诺德推举|阿诺德肩推;哑铃阿诺德;旋转推肩;阿诺德推肩|dumbbell arnold press;anuodetuiju;andtj;anuodejiantui;andjt;yalinganuode;yland;xuanzhuantuijian;xztj;anuodetuijian
        1700|哑铃借力推举|哑铃借力推肩|dumbbell push press;yalingjielituiju;yljltj;yalingjielituijian
        0334|哑铃侧平举|侧平举;飞肩;练肩中束;肩侧平举;哑铃飞肩|dumbbell lateral raise;yalingcepingju;ylcpj;cepingju;cpj;feijian;fj;lianjianzhongshu;ljzs;jiancepingju;jcpj;yalingfeijian;ylfj
        0396|坐姿哑铃侧平举|坐姿侧平举;坐姿哑铃飞肩|dumbbell seated lateral raise;zuoziyalingcepingju;zzylcpj;zuozicepingju;zzcpj;zuoziyalingfeijian;zzylfj
        0356|扶撑单臂哑铃侧平举|扶撑单手哑铃侧平举;扶撑单臂哑铃飞肩|dumbbell one arm lateral raise with support;fuchengdanbiyalingcepingju;fcdbylcpj;fuchengdanshouyalingcepingju;fcdsylcpj;fuchengdanbiyalingfeijian;fcdbylfj
        0310|哑铃前平举|前平举;练前束|dumbbell front raise;yalingqianpingju;ylqpj;qianpingju;qpj;lianqianshu;lqs
        0392|坐姿哑铃前平举||dumbbell seated front raise;zuoziyalingqianpingju;zzylqpj
        0383|哑铃俯身反向飞鸟||dumbbell reverse fly;yalingfushenfanxiangfeiniao;ylfsfxfn
        0326|上斜凳哑铃反向飞鸟||dumbbell incline rear lateral raise;shangxiedengyalingfanxiangfeiniao;sxdylfxfn
        0377|哑铃后束划船||dumbbell rear delt row_shoulder;yalinghoushuhuachuan;ylhshc
        0437|哑铃直立划船||dumbbell upright row;yalingzhilihuachuan;ylzlhc
        0863|侧卧哑铃肩外旋||dumbbell lying external shoulder rotation;cewoyalingjianwaixuan;cwyljwx
        0864|哑铃肩外旋||dumbbell upright shoulder external rotation;yalingjianwaixuan;yljwx
        0091|坐姿杠铃肩推|杠铃推举;杠铃推肩;坐姿杠铃推举;推肩;OHP;坐姿杠铃推肩|barbell seated overhead press;zuoziganglingjiantui;zzgljt;ganglingtuiju;gltj;ganglingtuijian;zuoziganglingtuiju;zzgltj;tuijian;tj;ohp;zuoziganglingtuijian
        1456|窄握站姿杠铃肩推|站姿杠铃推举;站姿推肩;军事推举;OHP;窄握站姿杠铃推肩|barbell standing close grip military press;zhaiwozhanziganglingjiantui;zwzzgljt;zhanziganglingtuiju;zzgltj;zhanzituijian;zztj;junshituiju;jstj;ohp;zhaiwozhanziganglingtuijian;zwzzgltj
        0123|宽握杠铃直立划船||barbell wide-grip upright row;kuanwoganglingzhilihuachuan;kwglzlhc
        0178|绳索侧平举|龙门架侧平举;单臂绳索侧平举;绳索飞肩|cable lateral raise;shengsuocepingju;sscpj;longmenjiacepingju;lmjcpj;danbishengsuocepingju;dbsscpj;shengsuofeijian;ssfj
        0192|单臂绳索侧平举|龙门架单臂侧平举;单手绳索侧平举;绳索侧平举;单臂龙门架侧平举;单臂绳索飞肩|cable one arm lateral raise;danbishengsuocepingju;dbsscpj;longmenjiadanbicepingju;lmjdbcpj;danshoushengsuocepingju;dssscpj;shengsuocepingju;sscpj;danbilongmenjiacepingju;dblmjcpj;danbishengsuofeijian;dbssfj
        0162|绳索前平举|龙门架前平举|cable front raise;shengsuoqianpingju;ssqpj;longmenjiaqianpingju;lmjqpj
        0154|绳索交叉反向飞鸟|龙门架交叉反向飞鸟|cable cross-over revers fly;shengsuojiaochafanxiangfeiniao;ssjcfxfn;longmenjiajiaochafanxiangfeiniao;lmjjcfxfn
        0203|绳索俯身后束划船（绳把）|面拉;脸拉;绳索面拉;龙门架面拉;后束划船;龙门架俯身后束划船（绳把）;绳索俯身后束划船|cable rear delt row (with rope);shengsuofushenhoushuhuachuanshengba;ssfshshcsb;mianla;ml;lianla;ll;shengsuomianla;ssml;longmenjiamianla;lmjml;houshuhuachuan;hshc;longmenjiafushenhoushuhuachuanshengba;lmjfshshcsb;shengsuofushenhoushuhuachuan;ssfshshc
        0235|绳索肩外旋|龙门架肩外旋|cable standing shoulder external rotation;shengsuojianwaixuan;ssjwx;longmenjiajianwaixuan;lmjjwx
        0246|绳索直立划船|龙门架直立划船|cable upright row;shengsuozhilihuachuan;sszlhc;longmenjiazhilihuachuan;lmjzlhc
        0603|器械肩推|器械推肩;固定推肩;坐姿推肩机;肩推机|lever shoulder press;qixiejiantui;qxjt;qixietuijian;qxtj;gudingtuijian;gdtj;zuozituijianji;zztjj;jiantuiji;jtj
        0584|器械侧平举|固定侧平举;侧平举机;器械飞肩|lever lateral raise;qixiecepingju;qxcpj;gudingcepingju;gdcpj;cepingjuji;cpjj;qixiefeijian;qxfj
        0602|反向蝴蝶机|反向飞鸟机;蝴蝶机反向飞鸟;反向飞鸟;蝴蝶机后束;器械后束|lever seated reverse fly;fanxianghudieji;fxhdj;fanxiangfeiniaoji;fxfnj;hudiejifanxiangfeiniao;hdjfxfn;fanxiangfeiniao;fxfn;hudiejihoushu;hdjhs;qixiehoushu;qxhs
        0601|对握反向蝴蝶机|对握蝴蝶机后束|lever seated reverse fly (parallel grip);duiwofanxianghudieji;dwfxhdj;duiwohudiejihoushu;dwhdjhs
        0765|坐姿史密斯肩推|史密斯推肩;史密斯肩推;坐姿史密斯推举;坐姿史密斯推肩|smith seated shoulder press;zuozishimisijiantui;zzsmsjt;shimisituijian;smstj;shimisijiantui;smsjt;zuozishimisituiju;zzsmstj;zuozishimisituijian
        0774|站姿史密斯肩推|站姿史密斯推肩|smith standing military press;zhanzishimisijiantui;zzsmsjt;zhanzishimisituijian;zzsmstj
        0997|弹力带肩推|弹力带推肩|band shoulder press;tanlidaijiantui;tldjt;tanlidaituijian;tldtj
        0978|弹力带前平举||band front raise;tanlidaiqianpingju;tldqpj
        0993|弹力带反向飞鸟||band reverse fly;tanlidaifanxiangfeiniao;tldfxfn
        1017|弹力带Y字举||band y-raise;tanlidaiyziju;tldyzj
        0553|双壶铃肩推|双壶铃推肩|kettlebell two arm military press;shuanghulingjiantui;shljt;shuanghulingtuijian;shltj
        0546|坐姿壶铃肩推|坐姿壶铃推肩|kettlebell seated press;zuozihulingjiantui;zzhljt;zuozihulingtuijian;zzhltj
        0669|肩后侧拉伸||rear deltoid stretch;jianhoucelashen;jhcls
        1403|颈侧拉伸||neck side stretch;jingcelashen;jcls
        0031|杠铃弯举|杠铃二头弯举;直杆弯举|barbell curl;ganglingwanju;glwj;ganglingertouwanju;gletwj;zhiganwanju;zgwj
        0080|反握杠铃弯举||barbell reverse curl;fanwoganglingwanju;fwglwj
        0070|杠铃牧师凳弯举|杠铃托臂弯举;杠铃斜板弯举|barbell preacher curl;ganglingmushidengwanju;glmsdwj;ganglingtuobiwanju;gltbwj;ganglingxiebanwanju;glxbwj
        0447|曲杠弯举|曲杆弯举;EZ杠弯举;W杆弯举;曲杠二头弯举|ez barbell curl;qugangwanju;qgwj;quganwanju;ezgangwanju;ezgwj;wganwanju;wgwj;qugangertouwanju;qgetwj
        0451|反握曲杠弯举|反握曲杆弯举|ez barbell reverse grip curl;fanwoqugangwanju;fwqgwj;fanwoquganwanju
        0454|曲杠蜘蛛弯举|曲杆蜘蛛弯举|ez barbell spider curl;qugangzhizhuwanju;qgzzwj;quganzhizhuwanju
        0294|哑铃弯举|二头弯举;哑铃二头弯举;站姿弯举;练二头|dumbbell biceps curl;yalingwanju;ylwj;ertouwanju;etwj;yalingertouwanju;yletwj;zhanziwanju;zzwj;lianertou;let
        0285|哑铃交替弯举|交替哑铃弯举;哑铃交替二头弯举;交替弯举|dumbbell alternate biceps curl;yalingjiaotiwanju;yljtwj;jiaotiyalingwanju;jtylwj;yalingjiaotiertouwanju;yljtetwj;jiaotiwanju;jtwj
        0313|哑铃锤式弯举|锤式弯举;锤举;哑铃锤举;哑铃锤式;练肱肌|dumbbell hammer curl;yalingchuishiwanju;ylcswj;chuishiwanju;cswj;chuiju;cj;yalingchuiju;ylcj;yalingchuishi;ylcs;liangongji;lgj
        0298|哑铃交叉锤式弯举||dumbbell cross body hammer curl;yalingjiaochachuishiwanju;yljccswj
        0297|哑铃集中弯举|专注弯举;集中弯举;哑铃集中二头弯举;坐姿集中弯举|dumbbell concentration curl;yalingjizhongwanju;yljzwj;zhuanzhuwanju;zzwj;jizhongwanju;jzwj;yalingjizhongertouwanju;yljzetwj;zuozijizhongwanju;zzjzwj
        0315|上斜凳哑铃弯举|上斜哑铃弯举;上斜二头弯举;上斜弯举|dumbbell incline biceps curl;shangxiedengyalingwanju;sxdylwj;shangxieyalingwanju;sxylwj;shangxieertouwanju;sxetwj;shangxiewanju;sxwj
        0320|上斜凳哑铃锤式弯举||dumbbell incline hammer curl;shangxiedengyalingchuishiwanju;sxdylcswj
        0391|坐姿哑铃弯举||dumbbell seated curl;zuoziyalingwanju;zzylwj
        1678|坐姿哑铃锤式弯举||dumbbell seated hammer curl;zuoziyalingchuishiwanju;zzylcswj
        0372|哑铃牧师凳弯举|哑铃托臂弯举;哑铃斜板弯举;牧师凳弯举;哑铃牧师凳;斜托弯举|dumbbell preacher curl;yalingmushidengwanju;ylmsdwj;yalingtuobiwanju;yltbwj;yalingxiebanwanju;ylxbwj;mushidengwanju;msdwj;yalingmushideng;ylmsd;xietuowanju;xtwj
        0439|佐特曼弯举||dumbbell zottman curl;zuotemanwanju;ztmwj
        0868|绳索弯举|龙门架弯举;绳索二头弯举;低位绳索弯举|cable curl;shengsuowanju;sswj;longmenjiawanju;lmjwj;shengsuoertouwanju;ssetwj;diweishengsuowanju;dwsswj
        0165|绳索锤式弯举|龙门架锤式弯举|cable hammer curl (with rope);shengsuochuishiwanju;sscswj;longmenjiachuishiwanju;lmjcswj
        0190|单臂绳索弯举|单臂龙门架弯举;单手绳索弯举|cable one arm curl;danbishengsuowanju;dbsswj;danbilongmenjiawanju;dblmjwj;danshoushengsuowanju;dssswj
        0195|绳索牧师凳弯举|龙门架牧师凳弯举|cable preacher curl;shengsuomushidengwanju;ssmsdwj;longmenjiamushidengwanju;lmjmsdwj
        0206|反握绳索弯举|反握龙门架弯举|cable reverse curl;fanwoshengsuowanju;fwsswj;fanwolongmenjiawanju;fwlmjwj
        0575|器械弯举||lever bicep curl;qixiewanju;qxwj
        0592|器械牧师凳弯举|器械牧师凳;器械二头弯举;二头机|lever preacher curl;qixiemushidengwanju;qxmsdwj;qixiemushideng;qxmsd;qixieertouwanju;qxetwj;ertouji;etj
        0968|弹力带交替弯举||band alternating biceps curl;tanlidaijiaotiwanju;tldjtwj
        0030|窄握杠铃卧推|窄距卧推;窄卧推;三头卧推;窄握杠铃推胸|barbell close-grip bench press;zhaiwoganglingwotui;zwglwt;zhaijuwotui;zjwt;zhaiwotui;zwt;santouwotui;stwt;zhaiwoganglingtuixiong;zwgltx
        0060|杠铃仰卧臂屈伸（额前）|碎颅式;杠铃仰卧肱三头肌伸展;杠铃碎颅者;仰卧臂屈伸;额前臂屈伸;杠铃仰卧臂屈伸|barbell lying triceps extension skull crusher;ganglingyangwobiqusheneqian;glywbqseq;suilushi;sls;ganglingyangwogongsantoujishenzhan;glywgstjsz;ganglingsuiluzhe;glslz;yangwobiqushen;ywbqs;eqianbiqushen;eqbqs;ganglingyangwobiqushen;glywbqs
        0092|坐姿杠铃颈后臂屈伸||barbell seated overhead triceps extension;zuoziganglingjinghoubiqushen;zzgljhbqs
        0453|坐姿曲杠颈后臂屈伸|坐姿曲杆颈后臂屈伸|ez barbell seated triceps extension;zuoziqugangjinghoubiqushen;zzqgjhbqs;zuoziquganjinghoubiqushen
        0351|哑铃仰卧臂屈伸|碎颅者;哑铃碎颅者|dumbbell lying triceps extension;yalingyangwobiqushen;ylywbqs;suiluzhe;slz;yalingsuiluzhe;ylslz
        0430|站姿哑铃颈后臂屈伸||dumbbell standing triceps extension;zhanziyalingjinghoubiqushen;zzyljhbqs
        0389|坐姿哑铃颈后臂屈伸|哑铃颈后臂屈伸;哑铃过顶臂屈伸;单哑铃颈后臂屈伸;坐姿颈后臂屈伸|dumbbell seated bench extension;zuoziyalingjinghoubiqushen;zzyljhbqs;yalingjinghoubiqushen;yljhbqs;yalingguodingbiqushen;ylgdbqs;danyalingjinghoubiqushen;dyljhbqs;zuozijinghoubiqushen;zzjhbqs
        0333|哑铃俯身臂屈伸||dumbbell kickback;yalingfushenbiqushen;ylfsbqs
        0201|直杆绳索下压|直杆下压;直杆三头下压;龙门架直杆下压;直杆龙门架下压;直杆绳索三头下压|cable pushdown;zhiganshengsuoxiaya;zgssxy;zhiganxiaya;zgxy;zhigansantouxiaya;zgstxy;longmenjiazhiganxiaya;lmjzgxy;zhiganlongmenjiaxiaya;zglmjxy;zhiganshengsuosantouxiaya;zgssstxy
        0200|绳索下压（绳把）|绳索肱三头肌下压;绳索下压;三头下压;龙门架下压;龙门架三头下压;绳索三头下压;练三头;龙门架下压（绳把）;绳索三头下压（绳把）|cable pushdown (with rope attachment);shengsuoxiayashengba;ssxysb;shengsuogongsantoujixiaya;ssgstjxy;shengsuoxiaya;ssxy;santouxiaya;stxy;longmenjiaxiaya;lmjxy;longmenjiasantouxiaya;lmjstxy;shengsuosantouxiaya;ssstxy;liansantou;lst;longmenjiaxiayashengba;lmjxysb;shengsuosantouxiayashengba;ssstxysb
        0241|绳索下压（V把）|V把下压;V字把三头下压;龙门架V把下压;龙门架下压（V把）;绳索下压;绳索三头下压（V把）|cable triceps pushdown (v-bar);shengsuoxiayavba;ssxyvb;vbaxiaya;vbxy;vzibasantouxiaya;vzbstxy;longmenjiavbaxiaya;lmjvbxy;longmenjiaxiayavba;lmjxyvb;shengsuoxiaya;ssxy;shengsuosantouxiayavba;ssstxyvb
        0207|反握绳索下压|反握龙门架下压;反握绳索三头下压|cable reverse-grip pushdown;fanwoshengsuoxiaya;fwssxy;fanwolongmenjiaxiaya;fwlmjxy;fanwoshengsuosantouxiaya;fwssstxy
        1723|单臂绳索下压|单臂龙门架下压;单手绳索下压;单臂绳索三头下压|cable one arm tricep pushdown;danbishengsuoxiaya;dbssxy;danbilongmenjiaxiaya;dblmjxy;danshoushengsuoxiaya;dsssxy;danbishengsuosantouxiaya;dbssstxy
        0194|绳索过顶臂屈伸（绳把）|绳索过顶臂屈伸;龙门架过顶臂屈伸;绳索颈后臂屈伸;过顶三头;龙门架过顶臂屈伸（绳把）|cable overhead triceps extension (rope attachment);shengsuoguodingbiqushenshengba;ssgdbqssb;shengsuoguodingbiqushen;ssgdbqs;longmenjiaguodingbiqushen;lmjgdbqs;shengsuojinghoubiqushen;ssjhbqs;guodingsantou;gdst;longmenjiaguodingbiqushenshengba;lmjgdbqssb
        0607|器械臂屈伸||lever triceps extension;qixiebiqushen;qxbqs
        1451|器械坐姿下压|器械坐姿三头下压|lever seated dip;qixiezuozixiaya;qxzzxy;qixiezuozisantouxiaya;qxzzstxy
        0751|窄握史密斯卧推|窄握史密斯推胸|smith close-grip bench press;zhaiwoshimisiwotui;zwsmswt;zhaiwoshimisituixiong;zwsmstx
        0814|双杠臂屈伸|双杠撑|triceps dip;shuanggangbiqushen;sgbqs;shuanggangcheng;sgc
        0019|助力双杠臂屈伸|助力双杠撑|assisted triceps dip (kneeling);zhulishuanggangbiqushen;zlsgbqs;zhulishuanggangcheng;zlsgc
        1755|负重双杠臂屈伸|负重双杠撑|weighted tricep dips;fuzhongshuanggangbiqushen;fzsgbqs;fuzhongshuanggangcheng;fzsgc
        0129|屈膝凳上臂屈伸|凳上臂屈伸;板凳臂屈伸;居家练三头|bench dip (knees bent);quxidengshangbiqushen;qxdsbqs;dengshangbiqushen;dsbqs;bandengbiqushen;bdbqs;jujialiansantou;jjlst
        0283|钻石俯卧撑|窄距俯卧撑;三角俯卧撑;钻石撑|diamond push-up;zuanshifuwocheng;zsfwc;zhaijufuwocheng;zjfwc;sanjiaofuwocheng;sjfwc;zuanshicheng;zsc
        2398|跪姿窄距俯卧撑||close-grip push-up (on knees);guizizhaijufuwocheng;gzzjfwc
        0259|窄距俯卧撑||close-grip push-up;zhaijufuwocheng;zjfwc
        0126|杠铃腕弯举||barbell wrist curl;ganglingwanwanju;glwwj
        0082|杠铃反向腕弯举||barbell reverse wrist curl;ganglingfanxiangwanwanju;glfxwwj
        0369|哑铃腕弯举||dumbbell over bench wrist curl;yalingwanwanju;ylwwj
        0247|绳索腕弯举|龙门架腕弯举|cable wrist curl;shengsuowanwanju;sswwj;longmenjiawanwanju;lmjwwj
        0859|卷腕器卷腕||wrist rollerer;juanwanqijuanwan;jwqjw
        0643|肱三头肌过顶拉伸|三头过顶拉伸|overhead triceps stretch;gongsantoujiguodinglashen;gstjgdls;santouguodinglashen;stgdls
        0721|手腕拉伸||side wrist pull stretch;shouwanlashen;swls
        1428|手腕环绕||wrist circles;shouwanhuanrao;swhr
        0032|杠铃硬拉|传统硬拉;硬拉;三大项硬拉;常规硬拉;DL|barbell deadlift;ganglingyingla;glyl;chuantongyingla;ctyl;yingla;yl;sandaxiangyingla;sdxyl;changguiyingla;cgyl;dl
        0085|杠铃罗马尼亚硬拉|罗马尼亚硬拉;RDL;杠铃RDL;直腿硬拉;练臀硬拉;后链硬拉|barbell romanian deadlift;ganglingluomaniyayingla;gllmnyyl;luomaniyayingla;lmnyyl;rdl;ganglingrdl;glrdl;zhituiyingla;ztyl;liantunyingla;ltyl;houlianyingla;hlyl
        0117|杠铃相扑硬拉|相扑硬拉;宽站距硬拉;宽距硬拉|barbell sumo deadlift;ganglingxiangpuyingla;glxpyl;xiangpuyingla;xpyl;kuanzhanjuyingla;kzjyl;kuanjuyingla;kjyl
        0116|杠铃直腿硬拉||barbell straight leg deadlift;ganglingzhituiyingla;glztyl
        1756|杠铃单腿硬拉||barbell single leg deadlift;ganglingdantuiyingla;gldtyl
        0044|杠铃早安式||barbell good morning;ganglingzaoanshi;glzas
        1409|杠铃臀桥|臀推;杠铃臀推;顶髋;杠铃顶髋;臀桥;练臀王牌|barbell glute bridge;ganglingtunqiao;gltq;tuntui;tt;ganglingtuntui;gltt;dingkuan;dk;ganglingdingkuan;gldk;tunqiao;tq;liantunwangpai;ltwp
        0095|杠铃耸肩|练斜方肌;耸肩|barbell shrug;ganglingsongjian;glsj;lianxiefangji;lxfj;songjian;sj
        0300|哑铃硬拉||dumbbell deadlift;yalingyingla;ylyl
        1459|哑铃罗马尼亚硬拉|哑铃RDL;哑铃罗马尼亚;哑铃直腿硬拉;居家臀腿硬拉|dumbbell romanian deadlift;yalingluomaniyayingla;yllmnyyl;yalingrdl;ylrdl;yalingluomaniya;yllmny;yalingzhituiyingla;ylztyl;jujiatuntuiyingla;jjttyl
        1757|哑铃单腿硬拉||dumbbell single leg deadlift;yalingdantuiyingla;yldtyl
        3013|徒手臀桥|臀桥;自重臀桥;仰卧顶髋;徒手臀推|low glute bridge on floor;tushoutunqiao;tstq;tunqiao;tq;zizhongtunqiao;zztq;yangwodingkuan;ywdk;tushoutuntui;tstt
        3645|单腿臀桥|单脚臀桥;单腿臀推|single leg bridge with outstretched leg;dantuitunqiao;dttq;danjiaotunqiao;djtq;dantuituntui;dttt
        3561|臀桥交替抬腿|臀推交替抬腿|glute bridge march;tunqiaojiaotitaitui;tqjttt;tuntuijiaotitaitui;ttjttt
        3523|双脚放凳臀桥|双脚放凳臀推|glute bridge two legs on bench (male);shuangjiaofangdengtunqiao;sjfdtq;shuangjiaofangdengtuntui;sjfdtt
        1423|凳上反向背伸||reverse hyper on flat bench;dengshangfanxiangbeishen;dsfxbs
        0593|器械反向背伸||lever reverse hyperextension;qixiefanxiangbeishen;qxfxbs
        0597|坐姿髋外展|坐姿外展;开腿机;髋外展;夹腿机外展;外展机;练臀中肌|lever seated hip abduction;zuozikuanwaizhan;zzkwz;zuoziwaizhan;zzwz;kaituiji;ktj;kuanwaizhan;kwz;jiatuijiwaizhan;jtjwz;waizhanji;wzj;liantunzhongji;ltzj
        2286|器械髋后伸||lever hip extension v. 2;qixiekuanhoushen;qxkhs
        0228|绳索站姿后踢腿|龙门架后踢;绳索后踢腿;龙门架踢臀;后踢腿练臀;龙门架站姿后踢腿|cable standing hip extension;shengsuozhanzihoutitui;sszzhtt;longmenjiahouti;lmjht;shengsuohoutitui;sshtt;longmenjiatitun;lmjtt;houtituiliantun;httlt;longmenjiazhanzihoutitui;lmjzzhtt
        0196|绳索胯下拉|龙门架胯下拉|cable pull through (with rope);shengsuokuaxiala;sskxl;longmenjiakuaxiala;lmjkxl
        3006|弹力带坐姿髋外展||resistance band seated hip abduction;tanlidaizuozikuanwaizhan;tldzzkwz
        0980|弹力带俯身后踢腿||band bent-over hip extension;tanlidaifushenhoutitui;tldfshtt
        1408|弹力带臀桥|弹力带臀推|band hip lift;tanlidaitunqiao;tldtq;tanlidaituntui;tldtt
        0628|弹力带怪兽走||monster walk;tanlidaiguaishouzou;tldgsz
        0710|侧卧抬腿||side hip abduction;cewotaitui;cwtt
        1774|侧桥抬腿||side bridge hip abduction;ceqiaotaitui;cqtt
        0549|壶铃摆荡|壶铃摇摆;壶铃甩|kettlebell swing;hulingbaidang;hlbd;hulingyaobai;hlyb;hulingshuai;hls
        0811|六角杠硬拉||trap bar deadlift;liujiaogangyingla;ljgyl
        0752|史密斯硬拉||smith deadlift;shimisiyingla;smsyl
        1424|坐姿臀部拉伸||seated glute stretch;zuozitunbulashen;zztbls
        2567|坐姿梨状肌拉伸||seated piriformis stretch;zuozilizhuangjilashen;zzlzjls
        2571|青蛙式拉伸||rocking frog stretch;qingwashilashen;qwsls
        0025|平板杠铃卧推|杠铃卧推;平卧推;卧推;平板卧推;杠铃平推;推胸;BP;三大项卧推;自由卧推;杠铃平板卧推;平板杠铃推胸|barbell bench press;pingbanganglingwotui;pbglwt;ganglingwotui;glwt;pingwotui;pwt;wotui;wt;pingbanwotui;pbwt;ganglingpingtui;glpt;tuixiong;tx;bp;sandaxiangwotui;sdxwt;ziyouwotui;zywt;ganglingpingbanwotui;glpbwt;pingbanganglingtuixiong;pbgltx
        0047|上斜杠铃卧推|上斜卧推;上斜杠铃;杠铃上斜卧推;上胸卧推;上斜推胸;上斜杠铃推胸|barbell incline bench press;shangxieganglingwotui;sxglwt;shangxiewotui;sxwt;shangxiegangling;sxgl;ganglingshangxiewotui;glsxwt;shangxiongwotui;shangxietuixiong;sxtx;shangxieganglingtuixiong;sxgltx
        0033|下斜杠铃卧推|下斜卧推;下胸卧推;杠铃下斜;杠铃下斜卧推;下斜杠铃推胸|barbell decline bench press;xiaxieganglingwotui;xxglwt;xiaxiewotui;xxwt;xiaxiongwotui;ganglingxiaxie;glxx;ganglingxiaxiewotui;glxxwt;xiaxieganglingtuixiong;xxgltx
        0289|平板哑铃卧推|哑铃卧推;平躺哑铃卧推;哑铃平推;哑铃推胸;哑铃平板卧推;平板哑铃推胸|dumbbell bench press;pingbanyalingwotui;pbylwt;yalingwotui;ylwt;pingtangyalingwotui;ptylwt;yalingpingtui;ylpt;yalingtuixiong;yltx;yalingpingbanwotui;ylpbwt;pingbanyalingtuixiong;pbyltx
        0314|上斜哑铃卧推|哑铃上斜卧推;上斜哑铃;上斜哑铃推胸;上胸哑铃|dumbbell incline bench press;shangxieyalingwotui;sxylwt;yalingshangxiewotui;ylsxwt;shangxieyaling;sxyl;shangxieyalingtuixiong;sxyltx;shangxiongyaling
        0301|下斜哑铃卧推|哑铃下斜卧推;下斜哑铃;下斜哑铃推胸|dumbbell decline bench press;xiaxieyalingwotui;xxylwt;yalingxiaxiewotui;ylxxwt;xiaxieyaling;xxyl;xiaxieyalingtuixiong;xxyltx
        0340|对握哑铃卧推|对握哑铃推胸|dumbbell lying hammer press;duiwoyalingwotui;dwylwt;duiwoyalingtuixiong;dwyltx
        0321|上斜对握哑铃卧推|上斜对握哑铃推胸|dumbbell incline hammer press;shangxieduiwoyalingwotui;sxdwylwt;shangxieduiwoyalingtuixiong;sxdwyltx
        0308|平板哑铃飞鸟|哑铃飞鸟;平躺飞鸟;平板飞鸟;哑铃夹胸;哑铃平板飞鸟|dumbbell fly;pingbanyalingfeiniao;pbylfn;yalingfeiniao;ylfn;pingtangfeiniao;ptfn;pingbanfeiniao;pbfn;yalingjiaxiong;yljx;yalingpingbanfeiniao;ylpbfn
        0319|上斜哑铃飞鸟|哑铃上斜飞鸟;上斜飞鸟;上斜哑铃夹胸|dumbbell incline fly;shangxieyalingfeiniao;sxylfn;yalingshangxiefeiniao;ylsxfn;shangxiefeiniao;sxfn;shangxieyalingjiaxiong;sxyljx
        0375|哑铃上拉||dumbbell pullover;yalingshangla;ylsl
        0662|标准俯卧撑|俯卧撑;常规俯卧撑;徒手俯卧撑;撑地|push-up;biaozhunfuwocheng;bzfwc;fuwocheng;fwc;changguifuwocheng;cgfwc;tushoufuwocheng;tsfwc;chengdi;cd
        3211|跪姿俯卧撑|跪姿撑;新手俯卧撑;女生俯卧撑|kneeling push-up (male);guizifuwocheng;gzfwc;guizicheng;gzc;xinshoufuwocheng;xsfwc;nvshengfuwocheng;nsfwc
        0659|墙壁俯卧撑||push-up (wall);qiangbifuwocheng;qbfwc
        0493|上斜俯卧撑||incline push-up;shangxiefuwocheng;sxfwc
        0279|下斜俯卧撑||decline push-up;xiaxiefuwocheng;xxfwc
        1311|宽距俯卧撑||wide hand push up;kuanjufuwocheng;kjfwc
        3021|肩胛俯卧撑||scapula push-up;jianjiafuwocheng;jjfwc
        1273|击掌俯卧撑||clap push up;jizhangfuwocheng;jzfwc
        0806|悬挂训练带俯卧撑||suspended push-up;xuanguaxunliandaifuwocheng;xgxldfwc
        0251|双杠撑胸|双杠臂屈伸;双杠撑;双杠下胸;臂屈伸练胸;双杠|chest dip;shuanggangchengxiong;sgcx;shuanggangbiqushen;sgbqs;shuanggangcheng;sgc;shuanggangxiaxiong;sgxx;biqushenlianxiong;bqslx;shuanggang;sg
        0009|助力双杠撑胸|助力双杠臂屈伸|assisted chest dip (kneeling);zhulishuanggangchengxiong;zlsgcx;zhulishuanggangbiqushen;zlsgbqs
        0188|中位绳索夹胸|龙门架夹胸;绳索夹胸;龙门架飞鸟;龙门架中位夹胸;钢线夹胸;十字夹胸;中位龙门架夹胸|cable middle fly;zhongweishengsuojiaxiong;zwssjx;longmenjiajiaxiong;lmjjx;shengsuojiaxiong;ssjx;longmenjiafeiniao;lmjfn;longmenjiazhongweijiaxiong;lmjzwjx;gangxianjiaxiong;gxjx;shizijiaxiong;szjx;zhongweilongmenjiajiaxiong;zwlmjjx
        0179|低位绳索夹胸|龙门架低位夹胸;低位龙门架夹胸;龙门架上胸夹胸;钢线低位夹胸;绳索上胸夹胸|cable low fly;diweishengsuojiaxiong;dwssjx;longmenjiadiweijiaxiong;lmjdwjx;diweilongmenjiajiaxiong;dwlmjjx;longmenjiashangxiongjiaxiong;lmjsxjx;gangxiandiweijiaxiong;gxdwjx;shengsuoshangxiongjiaxiong;sssxjx
        0158|下斜绳索飞鸟|龙门架高位夹胸;高位龙门架夹胸;绳索下胸夹胸;龙门架下胸;下斜龙门架飞鸟|cable decline fly;xiaxieshengsuofeiniao;xxssfn;longmenjiagaoweijiaxiong;lmjgwjx;gaoweilongmenjiajiaxiong;gwlmjjx;shengsuoxiaxiongjiaxiong;ssxxjx;longmenjiaxiaxiong;lmjxx;xiaxielongmenjiafeiniao;xxlmjfn
        0171|上斜绳索飞鸟|上斜龙门架飞鸟|cable incline fly;shangxieshengsuofeiniao;sxssfn;shangxielongmenjiafeiniao;sxlmjfn
        2144|坐姿绳索推胸|坐姿龙门架推胸|cable seated chest press;zuozishengsuotuixiong;zzsstx;zuozilongmenjiatuixiong;zzlmjtx
        0577|器械推胸|坐姿推胸;固定推胸;推胸机;器械卧推;胸推机|lever chest press;qixietuixiong;qxtx;zuozituixiong;zztx;gudingtuixiong;gdtx;tuixiongji;txj;qixiewotui;qxwt;xiongtuiji;xtj
        1299|器械上斜推胸|上斜推胸机;固定上斜推胸|lever incline chest press;qixieshangxietuixiong;qxsxtx;shangxietuixiongji;sxtxj;gudingshangxietuixiong;gdsxtx
        1300|器械下斜推胸||lever decline chest press;qixiexiaxietuixiong;qxxxtx
        0596|蝴蝶机夹胸|器械夹胸;大飞鸟;坐姿夹胸;蝴蝶机;蝶机夹胸;器械飞鸟|lever seated fly;hudiejijiaxiong;hdjjx;qixiejiaxiong;qxjx;dafeiniao;dfn;zuozijiaxiong;zzjx;hudieji;hdj;diejijiaxiong;djjx;qixiefeiniao;qxfn
        0748|平板史密斯卧推|史密斯卧推;史密斯平板卧推;史密斯推胸;平板史密斯推胸|smith bench press;pingbanshimisiwotui;pbsmswt;shimisiwotui;smswt;shimisipingbanwotui;smspbwt;shimisituixiong;smstx;pingbanshimisituixiong;pbsmstx
        0757|上斜史密斯卧推|史密斯上斜卧推;史密斯上斜;上斜史密斯;史密斯上胸;上斜史密斯推胸|smith incline bench press;shangxieshimisiwotui;sxsmswt;shimisishangxiewotui;smssxwt;shimisishangxie;smssx;shangxieshimisi;sxsms;shimisishangxiong;shangxieshimisituixiong;sxsmstx
        0753|下斜史密斯卧推|史密斯下斜卧推;下斜史密斯推胸|smith decline bench press;xiaxieshimisiwotui;xxsmswt;shimisixiaxiewotui;smsxxwt;xiaxieshimisituixiong;xxsmstx
        1254|弹力带卧推|弹力带推胸|band bench press;tanlidaiwotui;tldwt;tanlidaituixiong;tldtx
        3124|弹力带坐姿推胸||resistance band seated chest press;tanlidaizuozituixiong;tldzztx
        0856|杠铃片夹胸推|斯文德推举;Svend Press|weighted svend press;ganglingpianjiaxiongtui;glpjxt;siwendetuiju;swdtj;svendpress
        1271|胸肌与肩前侧拉伸||chest and front of shoulder stretch;xiongjiyujianqiancelashen;xjyjqcls
        1167|动态扩胸||dynamic chest stretch (male);dongtaikuoxiong;dtkx
        1373|徒手站姿提踵|徒手提踵;踮脚;提踵|bodyweight standing calf raise;tushouzhanzitizhong;tszztz;tushoutizhong;tstz;dianjiao;dj;tizhong;tz
        1387|徒手单腿提踵||one leg floor calf raise;tushoudantuitizhong;tsdttz
        1490|台阶提踵||standing calf raise (on a staircase);taijietizhong;tjtz
        0417|哑铃站姿提踵||dumbbell standing calf raise;yalingzhanzitizhong;ylzztz
        0409|哑铃单腿提踵||dumbbell single leg calf raise;yalingdantuitizhong;yldttz
        1379|哑铃坐姿提踵||dumbbell seated calf raise;yalingzuozitizhong;ylzztz
        1372|杠铃站姿提踵||barbell standing calf raise;ganglingzhanzitizhong;glzztz
        0605|器械站姿提踵|站姿提踵;器械提踵;提踵;练小腿|lever standing calf raise;qixiezhanzitizhong;qxzztz;zhanzitizhong;zztz;qixietizhong;qxtz;tizhong;tz;lianxiaotui;lxt
        0594|器械坐姿提踵|坐姿提踵;提踵机|lever seated calf raise;qixiezuozitizhong;qxzztz;zuozitizhong;zztz;tizhongji;tzj
        0738|45度腿举机提踵|45度倒蹬机提踵|sled 45в° calf press;45dutuijujitizhong;45dtjjtz;45dudaodengjitizhong;45dddjtz
        1392|腿举机单腿提踵|倒蹬机单腿提踵|sled one leg calf press on leg press;tuijujidantuitizhong;tjjdttz;daodengjidantuitizhong;ddjdttz
        0773|史密斯站姿提踵|史密斯提踵|smith standing leg calf raise;shimisizhanzitizhong;smszztz;shimisitizhong;smstz
        0999|弹力带单腿提踵||band single leg calf raise;tanlidaidantuitizhong;tlddttz
        1377|靠墙小腿拉伸||calf stretch with hands against wall;kaoqiangxiaotuilashen;kqxtls
        1390|坐姿小腿拉伸||seated calf stretch (male);zuozixiaotuilashen;zzxtls
        1368|脚踝环绕||ankle circles;jiaohuaihuanrao;jhhr
        0685|跑步|户外跑;慢跑;有氧跑|run;paobu;pb;huwaipao;hwp;manpao;mp;youyangpao;yyp
        0684|跑步机跑步|跑步机;跑步机跑;爬坡;12-3-30;室内跑|run (equipment);paobujipaobu;pbjpb;paobuji;pbj;paobujipao;pbjp;papo;pp;12330;shineipao;snp
        3666|跑步机爬坡走||walking on incline treadmill;paobujipapozou;pbjppz
        2141|椭圆机||walk elliptical cross trainer;tuoyuanji;tyj
        2138|固定单车骑行||stationary bike run v. 3;gudingdancheqixing;gddcqx
        2311|楼梯机||walking on stepmill;loutiji;ltj
        2612|跳绳|有氧跳绳;燃脂跳绳|jump rope;tiaosheng;ts;youyangtiaosheng;yyts;ranzhitiaosheng;rzts
        1160|波比跳|波比;Burpee;立卧撑跳;燃脂波比|burpee;bobitiao;bbt;bobi;bb;liwochengtiao;lwct;ranzhibobi;rzbb
        0630|登山跑|爬山跑;高抬腿登山;帕梅拉登山跑|mountain climber;dengshanpao;dsp;pashanpao;psp;gaotaituidengshan;gttds;pameiladengshanpao;pmldsp
        3224|开合跳|Jumping Jack;热身开合跳;原地开合跳|jack jump (male);kaihetiao;kht;jumpingjack;reshenkaihetiao;rskht;yuandikaihetiao;ydkht
        3361|滑冰跳||skater hops;huabingtiao;hbt
        3360|熊爬||bear crawl;xiongpa;xp
        0128|战绳||battling ropes;zhansheng;zs
        2133|农夫行走|农夫走;负重行走;提重物走|farmers walk;nongfuxingzou;nfxz;nongfuzou;nfz;fuzhongxingzou;fzxz;tizhongwuzou;tzwz
        1354|药球砸地||medicine ball overhead slam;yaoqiuzadi;yqzd
        3305|杠铃深蹲推举|杠铃深蹲推肩|barbell thruster;ganglingshenduntuiju;glsdtj;ganglingshenduntuijian
        0550|壶铃深蹲推举|壶铃深蹲推肩|kettlebell thruster;hulingshenduntuiju;hlsdtj;hulingshenduntuijian
        0007|交替高位下拉|交替拉背|alternate lateral pulldown;jiaotigaoweixiala;jtgwxl;jiaotilabei;jtlb
        1431|助力反手引体向上||assisted standing chin-up;zhulifanshouyintixiangshang;zlfsytxs
        1314|健身球背部挺身||back extension on exercise ball;jianshenqiubeibutingshen;jsqbbts
        0988|弹力带站姿单臂低位划船|弹力带站姿单手低位划船|band one arm standing low row;tanlidaizhanzidanbidiweihuachuan;tldzzdbdwhc;tanlidaizhanzidanshoudiweihuachuan;tldzzdsdwhc
        0990|弹力带坐姿单臂转体划船|弹力带坐姿单手转体划船|band one arm twisting seated row;tanlidaizuozidanbizhuantihuachuan;tldzzdbzthc;tanlidaizuozidanshouzhuantihuachuan;tldzzdszthc
        1316|杠铃屈臂上拉||barbell bent arm pullover;ganglingqubishangla;glqbsl
        0049|上斜凳杠铃划船||barbell incline row;shangxiedengganglinghuachuan;sxdglhc
        0073|杠铃直臂上拉||barbell pullover;ganglingzhibishangla;glzbsl
        1317|上斜凳杠铃反握划船||barbell reverse grip incline bench row;shangxiedengganglingfanwohuachuan;sxdglfwhc
        0160|绳索地面坐姿宽握划船|龙门架地面坐姿宽握划船|cable floor seated wide-grip row;shengsuodimianzuozikuanwohuachuan;ssdmzzkwhc;longmenjiadimianzuozikuanwohuachuan;lmjdmzzkwhc
        0167|跪姿绳索高位划船|跪姿龙门架高位划船|cable high row (kneeling);guizishengsuogaoweihuachuan;gzssgwhc;guizilongmenjiagaoweihuachuan;gzlmjgwhc
        1318|上斜凳绳索划船|上斜凳龙门架划船|cable incline bench row;shangxiedengshengsuohuachuan;sxdsshc;shangxiedenglongmenjiahuachuan;sxdlmjhc
        0177|绳索高位下拉（绳把）|龙门架高位下拉（绳把）;绳索拉背（绳把）;绳索高位下拉;龙门架拉背|cable lateral pulldown (with rope attachment);shengsuogaoweixialashengba;ssgwxlsb;longmenjiagaoweixialashengba;lmjgwxlsb;shengsuolabeishengba;sslbsb;shengsuogaoweixiala;ssgwxl;longmenjialabei;lmjlb
        0184|仰卧绳索上拉（绳把）|仰卧龙门架上拉（绳把）;仰卧绳索上拉;龙门架拉背|cable lying extension pullover (with rope attachment);yangwoshengsuoshanglashengba;ywssslsb;yangwolongmenjiashanglashengba;ywlmjslsb;yangwoshengsuoshangla;ywsssl;longmenjialabei;lmjlb
        0193|跪姿绳索单臂高位划船|跪姿龙门架单臂高位划船;跪姿绳索单手高位划船|cable one arm straight back high row (kneeling);guizishengsuodanbigaoweihuachuan;gzssdbgwhc;guizilongmenjiadanbigaoweihuachuan;gzlmjdbgwhc;guizishengsuodanshougaoweihuachuan;gzssdsgwhc
        0208|反握坐姿绳索高位划船|反握坐姿龙门架高位划船|cable reverse-grip straight back seated high row;fanwozuozishengsuogaoweihuachuan;fwzzssgwhc;fanwozuozilongmenjiagaoweihuachuan;fwzzlmjgwhc
        1323|坐姿绳索划船（绳把）|坐姿划船;绳把坐姿划船;龙门架划船;坐姿龙门架划船（绳把）;坐姿绳索划船|cable rope seated row;zuozishengsuohuachuanshengba;zzsshcsb;zuozihuachuan;zzhc;shengbazuozihuachuan;sbzzhc;longmenjiahuachuan;lmjhc;zuozilongmenjiahuachuanshengba;zzlmjhcsb;zuozishengsuohuachuan;zzsshc
        0220|绳索耸肩|龙门架耸肩|cable shrug;shengsuosongjian;sssj;longmenjiasongjian;lmjsj
        1717|绳索深蹲划船|龙门架深蹲划船|cable squat row (with rope attachment);shengsuoshendunhuachuan;sssdhc;longmenjiashendunhuachuan;lmjsdhc
        0234|站姿绳索划船（窄握把）|站姿龙门架划船（窄握把）;站姿绳索划船|cable standing row (v-bar);zhanzishengsuohuachuanzhaiwoba;zzsshczwb;zhanzilongmenjiahuachuanzhaiwoba;zzlmjhczwb;zhanzishengsuohuachuan;zzsshc
        1327|窄握反手引体向上||close grip chin-up;zhaiwofanshouyintixiangshang;zwfsytxs
        0329|上斜凳哑铃耸肩||dumbbell incline shrug;shangxiedengyalingsongjian;sxdylsj
        1328|哑铃俯卧后束划船||dumbbell lying rear delt row;yalingfuwohoushuhuachuan;ylfwhshc
        1329|哑铃旋握俯身划船||dumbbell palm rotational bent over row;yalingxuanwofushenhuachuan;ylxwfshc
        1331|上斜凳哑铃双臂反握划船||dumbbell reverse grip incline bench two arm row;shangxiedengyalingshuangbifanwohuachuan;sxdylsbfwhc
        1339|健身球背阔肌拉伸||exercise ball lat stretch;jianshenqiubeikuojilashen;jsqbkjls
        3010|曲杠屈臂上拉|曲杆屈臂上拉|ez bar lying bent arms pullover;qugangqubishangla;qgqbsl;quganqubishangla
        0488|凳上背部挺身||hyperextension (on bench);dengshangbeibutingshen;dsbbts
        0498|悬挂带反向划船||inverted row with straps;xuanguadaifanxianghuachuan;xgdfxhc
        0521|壶铃交替支撑划船||kettlebell alternating renegade row;hulingjiaotizhichenghuachuan;hljtzchc
        0522|壶铃交替俯身划船||kettlebell alternating row;hulingjiaotifushenhuachuan;hljtfshc
        0571|器械交替窄握划船||lever alternating narrow grip seated row;qixiejiaotizhaiwohuachuan;qxjtzwhc
        1356|器械单臂高位划船|器械单手高位划船|lever one arm lateral high row;qixiedanbigaoweihuachuan;qxdbgwhc;qixiedanshougaoweihuachuan;qxdsgwhc
        1347|器械单臂宽握下拉|器械单手宽握下拉|lever one arm lateral wide pulldown;qixiedanbikuanwoxiala;qxdbkwxl;qixiedanshoukuanwoxiala;qxdskwxl
        2285|器械上拉||lever pullover;qixieshangla;qxsl
        2736|器械反握高位下拉|器械反握拉背|lever reverse grip lateral pulldown;qixiefanwogaoweixiala;qxfwgwxl;qixiefanwolabei;qxfwlb
        1348|器械反握划船||lever reverse grip vertical row;qixiefanwohuachuan;qxfwhc
        1351|器械反握杠杆划船||lever t-bar reverse grip row;qixiefanwogangganhuachuan;qxfwgghc
        0604|器械耸肩||lever shrug;qixiesongjian;qxsj
        2208|泡沫轴背部放松||roller back stretch;paomozhoubeibufangsong;pmzbbfs
        0690|坐姿下背部拉伸||seated lower back stretch;zuozixiabeibulashen;zzxbbls
        0761|史密斯窄握划船||smith narrow row;shimisizhaiwohuachuan;smszwhc
        1360|史密斯单臂划船|史密斯单手划船|smith one arm row;shimisidanbihuachuan;smsdbhc;shimisidanshouhuachuan;smsdshc
        0767|史密斯耸肩||smith shrug;shimisisongjian;smssj
        1362|俯卧前臂撑起（斯芬克斯式）|俯卧前臂撑起|sphinx;fuwoqianbichengqisifenkesishi;fwqbcqsfkss;fuwoqianbichengqi;fwqbcq
        0794|站姿侧屈拉伸||standing lateral stretch;zhanzicequlashen;zzcqls
        1366|上犬式伸展||upward facing dog;shangquanshishenzhan;sqssz
        3294|射手俯卧撑||archer push up;sheshoufuwocheng;ssfwc
        0989|弹力带单臂转体推胸|弹力带单手转体推胸|band one arm twisting chest press;tanlidaidanbizhuantituixiong;tlddbzttx;tanlidaidanshouzhuantituixiong;tlddszttx
        0122|平板杠铃宽握卧推|杠铃平板宽握卧推;平板杠铃宽握推胸|barbell wide bench press;pingbanganglingkuanwowotui;pbglkwwt;ganglingpingbankuanwowotui;glpbkwwt;pingbanganglingkuanwotuixiong;pbglkwtx
        0151|平板绳索卧推|平板龙门架卧推;平板绳索推胸|cable bench press;pingbanshengsuowotui;pbsswt;pingbanlongmenjiawotui;pblmjwt;pingbanshengsuotuixiong;pbsstx
        1261|下斜绳索双臂推胸|下斜龙门架双臂推胸|cable decline press;xiaxieshengsuoshuangbituixiong;xxsssbtx;xiaxielongmenjiashuangbituixiong;xxlmjsbtx
        0169|上斜绳索卧推|上斜龙门架卧推;上斜绳索推胸|cable incline bench press;shangxieshengsuowotui;sxsswt;shangxielongmenjiawotui;sxlmjwt;shangxieshengsuotuixiong;sxsstx
        0185|仰卧绳索飞鸟|仰卧龙门架飞鸟|cable lying fly;yangwoshengsuofeiniao;ywssfn;yangwolongmenjiafeiniao;ywlmjfn
        1265|上斜绳索单臂推胸|上斜龙门架单臂推胸;上斜绳索单手推胸|cable one arm incline press;shangxieshengsuodanbituixiong;sxssdbtx;shangxielongmenjiadanbituixiong;sxlmjdbtx;shangxieshengsuodanshoutuixiong;sxssdstx
        1272|健身球胸肌拉伸||chest stretch with exercise ball;jianshenqiuxiongjilashen;jsqxjls
        1274|哑铃支撑深度俯卧撑||deep push up;yalingzhichengshendufuwocheng;ylzcsdfwc
        1275|释手俯卧撑||drop push up;shishoufuwocheng;ssfwc
        0302|下斜哑铃飞鸟|哑铃下斜飞鸟|dumbbell decline fly;xiaxieyalingfeiniao;xxylfn;yalingxiaxiefeiniao;ylxxfn
        0303|下斜哑铃对握卧推|哑铃下斜对握卧推;下斜哑铃对握推胸|dumbbell decline hammer press;xiaxieyalingduiwowotui;xxyldwwt;yalingxiaxieduiwowotui;ylxxdwwt;xiaxieyalingduiwotuixiong;xxyldwtx
        3545|上斜哑铃交替卧推|哑铃上斜交替卧推;上斜哑铃交替推胸|dumbbell incline alternate press;shangxieyalingjiaotiwotui;sxyljtwt;yalingshangxiejiaotiwotui;ylsxjtwt;shangxieyalingjiaotituixiong;sxyljttx
        1281|上斜哑铃单臂卧推|上斜哑铃单手卧推;哑铃上斜单臂卧推;上斜哑铃单臂推胸|dumbbell incline one arm press;shangxieyalingdanbiwotui;sxyldbwt;shangxieyalingdanshouwotui;sxyldswt;yalingshangxiedanbiwotui;ylsxdbwt;shangxieyalingdanbituixiong;sxyldbtx
        3011|上斜肩胛俯卧撑||incline scapula push up;shangxiejianjiafuwocheng;sxjjfwc
        1297|胸前等长挤压||isometric chest squeeze;xiongqiandengchangjiya;xqdcjy
        0519|壶铃交替地板卧推|壶铃交替地板推胸|kettlebell alternating press on floor;hulingjiaotidibanwotui;hljtdbwt;hulingjiaotidibantuixiong;hljtdbtx
        1298|壶铃单臂地板卧推|壶铃单手地板卧推;壶铃单臂地板推胸|kettlebell one arm floor press;hulingdanbidibanwotui;hldbdbwt;hulingdanshoudibanwotui;hldsdbwt;hulingdanbidibantuixiong;hldbdbtx
        1302|药球胸前传球||medicine ball chest pass;yaoqiuxiongqianchuanqiu;yqxqcq
        1306|爆发俯卧撑||plyo push up;baofafuwocheng;bffwc
        0663|药球支撑俯卧撑||push-up medicine ball;yaoqiuzhichengfuwocheng;yqzcfwc
        3145|俯卧撑加肩胛前伸||push-up plus;fuwochengjiajianjiaqianshen;fwcjjjqs
        0699|拍肩俯卧撑||shoulder tap push-up;paijianfuwocheng;pjfwc
        0764|平板史密斯反握卧推|史密斯平板反握卧推;平板史密斯反握推胸|smith reverse-grip press;pingbanshimisifanwowotui;pbsmsfwwt;shimisipingbanfanwowotui;smspbfwwt;pingbanshimisifanwotuixiong;pbsmsfwtx
        0994|弹力带反向腕弯举||band reverse wrist curl;tanlidaifanxiangwanwanju;tldfxwwj
        1016|弹力带腕弯举||band wrist curl;tanlidaiwanwanju;tldwwj
        0104|杠铃背后腕弯举||barbell standing back wrist curl;ganglingbeihouwanwanju;glbhwwj
        0210|绳索反向腕弯举|龙门架反向腕弯举|cable reverse wrist curl;shengsuofanxiangwanwanju;ssfxwwj;longmenjiafanxiangwanwanju;lmjfxwwj
        1437|哑铃手指弯举||dumbbell finger curls;yalingshouzhiwanju;ylszwj
        0358|哑铃单臂反向腕弯举|哑铃单手反向腕弯举|dumbbell one arm reverse wrist curl;yalingdanbifanxiangwanwanju;yldbfxwwj;yalingdanshoufanxiangwanwanju;yldsfxwwj
        1415|坐姿哑铃单臂中立握腕弯举|坐姿哑铃单手中立握腕弯举|dumbbell one arm seated neutral wrist curl;zuoziyalingdanbizhongliwowanwanju;zzyldbzlwwwj;zuoziyalingdanshouzhongliwowanwanju;zzyldszlwwwj
        0364|哑铃单臂腕弯举|哑铃单手腕弯举|dumbbell one arm wrist curl;yalingdanbiwanwanju;yldbwwj;yalingdanshouwanwanju;yldswwj
        0399|坐姿哑铃前臂旋转||dumbbell seated one arm rotate;zuoziyalingqianbixuanzhuan;zzylqbxz
        0455|杠铃手指弯举||finger curls;ganglingshouzhiwanju;glszwj
        2288|器械握力训练||lever gripper hands;qixiewolixunlian;qxwlxl
        0975|弹力带窄距俯卧撑||band close-grip push-up;tanlidaizhaijufuwocheng;tldzjfwc
        0976|弹力带集中弯举||band concentration curl;tanlidaijizhongwanju;tldjzwj
        0998|弹力带侧向臂屈伸||band side triceps extension;tanlidaicexiangbiqushen;tldcxbqs
        0038|杠铃拖拽弯举||barbell drag curl;ganglingtuozhuaiwanju;gltzwj
        1719|上斜杠铃窄握卧推|杠铃上斜窄握卧推;上斜杠铃窄握推胸|barbell incline close grip bench press;shangxieganglingzhaiwowotui;sxglzwwt;ganglingshangxiezhaiwowotui;glsxzwwt;shangxieganglingzhaiwotuixiong;sxglzwtx
        1751|杠铃架上卧推|杠铃架上推胸|barbell pin presses;ganglingjiashangwotui;gljswt;ganglingjiashangtuixiong;gljstx
        0072|俯卧上斜杠铃弯举|俯卧杠铃上斜弯举|barbell prone incline curl;fuwoshangxieganglingwanju;fwsxglwj;fuwoganglingshangxiewanju;fwglsxwj
        0081|杠铃反握牧师凳弯举||barbell reverse preacher curl;ganglingfanwomushidengwanju;glfwmsdwj
        0106|杠铃窄握弯举||barbell standing close grip curl;ganglingzhaiwowanju;glzwwj
        0113|杠铃宽握弯举||barbell standing wide-grip curl;ganglingkuanwowanju;glkwwj
        1771|跪姿徒手臂屈伸||bodyweight kneeling triceps extension;guizitushoubiqushen;gztsbqs
        1630|绳索窄握弯举|龙门架窄握弯举|cable close grip curl;shengsuozhaiwowanju;sszwwj;longmenjiazhaiwowanju;lmjzwwj
        1631|绳索集中弯举|龙门架集中弯举|cable concentration curl;shengsuojizhongwanju;ssjzwj;longmenjiajizhongwanju;lmjjzwj
        1632|绳索拖拽弯举|龙门架拖拽弯举|cable drag curl;shengsuotuozhuaiwanju;sstzwj;longmenjiatuozhuaiwanju;lmjtzwj
        1722|高位绳索过顶臂屈伸（杆把）|高位龙门架过顶臂屈伸（杆把）;高位绳索过顶臂屈伸|cable high pulley overhead tricep extension;gaoweishengsuoguodingbiqushenganba;gwssgdbqsgb;gaoweilongmenjiaguodingbiqushenganba;gwlmjgdbqsgb;gaoweishengsuoguodingbiqushen;gwssgdbqs
        0173|上斜绳索臂屈伸|上斜龙门架臂屈伸|cable incline triceps extension;shangxieshengsuobiqushen;sxssbqs;shangxielongmenjiabiqushen;sxlmjbqs
        0860|绳索俯身臂屈伸|龙门架俯身臂屈伸|cable kickback;shengsuofushenbiqushen;ssfsbqs;longmenjiafushenbiqushen;lmjfsbqs
        1634|仰卧绳索弯举|仰卧龙门架弯举|cable lying bicep curl;yangwoshengsuowanju;ywsswj;yangwolongmenjiawanju;ywlmjwj
        1633|绳索单臂牧师凳弯举|龙门架单臂牧师凳弯举;绳索单手牧师凳弯举|cable one arm preacher curl;shengsuodanbimushidengwanju;ssdbmsdwj;longmenjiadanbimushidengwanju;lmjdbmsdwj;shengsuodanshoumushidengwanju;ssdsmsdwj
        1636|双高位绳索弯举|双高位龙门架弯举|cable overhead curl;shuanggaoweishengsuowanju;sgwsswj;shuanggaoweilongmenjiawanju;sgwlmjwj
        1413|绳索单臂反握弯举|龙门架单臂反握弯举;绳索单手反握弯举|cable reverse one arm curl;shengsuodanbifanwowanju;ssdbfwwj;longmenjiadanbifanwowanju;lmjdbfwwj;shengsuodanshoufanwowanju;ssdsfwwj
        0209|绳索反握牧师凳弯举|龙门架反握牧师凳弯举|cable reverse preacher curl;shengsuofanwomushidengwanju;ssfwmsdwj;longmenjiafanwomushidengwanju;lmjfwmsdwj
        1639|绳索锤式牧师凳弯举（绳把）|龙门架锤式牧师凳弯举（绳把）;绳索锤式牧师凳弯举|cable rope hammer preacher curl;shengsuochuishimushidengwanjushengba;sscsmsdwjsb;longmenjiachuishimushidengwanjushengba;lmjcsmsdwjsb;shengsuochuishimushidengwanju;sscsmsdwj
        1724|高位绳索过顶臂屈伸（绳把）|高位龙门架过顶臂屈伸（绳把）;高位绳索过顶臂屈伸|cable rope high pulley overhead tricep extension;gaoweishengsuoguodingbiqushenshengba;gwssgdbqssb;gaoweilongmenjiaguodingbiqushenshengba;gwlmjgdbqssb;gaoweishengsuoguodingbiqushen;gwssgdbqs
        1726|地板绳索臂屈伸（绳把）|地板龙门架臂屈伸（绳把）;地板绳索臂屈伸|cable rope lying on floor tricep extension;dibanshengsuobiqushenshengba;dbssbqssb;dibanlongmenjiabiqushenshengba;dblmjbqssb;dibanshengsuobiqushen;dbssbqs
        1641|坐姿绳索弯举|坐姿龙门架弯举|cable seated curl;zuozishengsuowanju;zzsswj;zuozilongmenjiawanju;zzlmjwj
        1728|绳索双臂俯身臂屈伸|龙门架双臂俯身臂屈伸|cable two arm tricep kickback;shengsuoshuangbifushenbiqushen;sssbfsbqs;longmenjiashuangbifushenbiqushen;lmjsbfsbqs
        0330|上斜哑铃臂屈伸|哑铃上斜臂屈伸|dumbbell incline triceps extension;shangxieyalingbiqushen;sxylbqs;yalingshangxiebiqushen;ylsxbqs
        1729|仰卧哑铃交替臂屈伸||dumbbell lying alternate extension;yangwoyalingjiaotibiqushen;ywyljtbqs
        0344|仰卧哑铃单臂正握臂屈伸|仰卧哑铃单手正握臂屈伸|dumbbell lying one arm pronated triceps extension;yangwoyalingdanbizhengwobiqushen;ywyldbzwbqs;yangwoyalingdanshouzhengwobiqushen;ywyldszwbqs
        1663|哑铃单臂锤式牧师凳弯举|哑铃单手锤式牧师凳弯举|dumbbell one arm hammer preacher curl;yalingdanbichuishimushidengwanju;yldbcsmsdwj;yalingdanshouchuishimushidengwanju;yldscsmsdwj
        1669|坐姿哑铃单臂锤式弯举|坐姿哑铃单手锤式弯举|dumbbell one arm seated hammer curl;zuoziyalingdanbichuishiwanju;zzyldbcswj;zuoziyalingdanshouchuishiwanju;zzyldscswj
        1674|俯卧上斜哑铃锤式弯举|俯卧哑铃上斜锤式弯举|dumbbell prone incline hammer curl;fuwoshangxieyalingchuishiwanju;fwsxylcswj;fuwoyalingshangxiechuishiwanju;fwylsxcswj
        0384|哑铃反握牧师凳弯举||dumbbell reverse preacher curl;yalingfanwomushidengwanju;ylfwmsdwj
        0398|坐姿哑铃单臂俯身臂屈伸|坐姿哑铃单手俯身臂屈伸|dumbbell seated one arm kickback;zuoziyalingdanbifushenbiqushen;zzyldbfsbqs;zuoziyalingdanshoufushenbiqushen;zzyldsfsbqs
        0425|站姿哑铃单臂反握弯举|站姿哑铃单手反握弯举|dumbbell standing one arm reverse curl;zhanziyalingdanbifanwowanju;zzyldbfwwj;zhanziyalingdanshoufanwowanju;zzyldsfwwj
        5201|哑铃侍者弯举||dumbbell waiter biceps curl;yalingshizhewanju;ylszwj
        1748|曲杠仰卧头后臂屈伸|曲杆仰卧头后臂屈伸|ez bar lying close grip triceps extension behind head;qugangyangwotouhoubiqushen;qgywthbqs;quganyangwotouhoubiqushen
        1749|曲杠站姿过顶臂屈伸|曲杆站姿过顶臂屈伸|ez bar standing french press;qugangzhanziguodingbiqushen;qgzzgdbqs;quganzhanziguodingbiqushen
        0446|曲杠窄握弯举|曲杆窄握弯举|ez barbell close-grip curl;qugangzhaiwowanju;qgzwwj;quganzhaiwowanju
        2186|下斜曲杠臂屈伸|下斜曲杆臂屈伸|ez barbell decline triceps extension;xiaxiequgangbiqushen;xxqgbqs;xiaxiequganbiqushen
        0449|上斜曲杠臂屈伸|上斜曲杆臂屈伸|ez barbell incline triceps extension;shangxiequgangbiqushen;sxqgbqs;shangxiequganbiqushen
        0452|曲杠反握牧师凳弯举|曲杆反握牧师凳弯举|ez barbell reverse grip preacher curl;qugangfanwomushidengwanju;qgfwmsdwj;quganfanwomushidengwanju
        1458|坐姿曲杠弯举|坐姿曲杆弯举|ez barbell seated curls;zuoziqugangwanju;zzqgwj;zuoziquganwanju
        2741|曲杠宽握弯举|曲杆宽握弯举|ez-barbell standing wide grip biceps curl;qugangkuanwowanju;qgkwwj;qugankuanwowanju
        0490|上斜窄距俯卧撑||incline close-grip push-up;shangxiezhaijufuwocheng;sxzjfwc
        1615|器械锤式牧师凳弯举||lever hammer grip preacher curl;qixiechuishimushidengwanju;qxcsmsdwj
        0660|哑铃支撑窄距俯卧撑||push-up close-grip off dumbbell;yalingzhichengzhaijufuwocheng;ylzczjfwc
        3123|坐姿弹力带弯举||resistance band seated biceps curl;zuozitanlidaiwanju;zztldwj
        0677|吊环臂屈伸||ring dips;diaohuanbiqushen;dhbqs
        0717|侧卧单臂推起|侧卧单手推起|side push-up;cewodanbituiqi;cwdbtq;cewodanshoutuiqi;cwdstq
        0812|凳上臂屈伸（双腿抬高）|凳上臂屈伸|triceps dip (bench leg);dengshangbiqushenshuangtuitaigao;dsbqssttg;dengshangbiqushen;dsbqs
        0815|地面反向臂屈伸||triceps dips floor;dimianfanxiangbiqushen;dmfxbqs
        0830|负重凳上臂屈伸||weighted bench dip;fuzhongdengshangbiqushen;fzdsbqs
        1022|弹力带站姿后束划船||band standing rear delt row;tanlidaizhanzihoushuhuachuan;tldzzhshc
        0041|杠铃前平举||barbell front raise;ganglingqianpingju;glqpj
        0076|杠铃后束划船||barbell rear delt row;ganglinghoushuhuachuan;glhshc
        0120|杠铃直立划船||barbell upright row;ganglingzhilihuachuan;glzlhc
        0202|绳索后束划船（双拉环）|龙门架后束划船（双拉环）;绳索后束划船|cable rear delt row (stirrups);shengsuohoushuhuachuanshuanglahuan;sshshcslh;longmenjiahoushuhuachuanshuanglahuan;lmjhshcslh;shengsuohoushuhuachuan;sshshc
        0215|坐姿绳索反向飞鸟|坐姿龙门架反向飞鸟|cable seated rear lateral raise;zuozishengsuofanxiangfeiniao;zzssfxfn;zuozilongmenjiafanxiangfeiniao;zzlmjfxfn
        0216|坐姿绳索肩内旋|坐姿龙门架肩内旋|cable seated shoulder internal rotation;zuozishengsuojianneixuan;zzssjnx;zuozilongmenjiajianneixuan;zzlmjjnx
        0219|绳索肩推|龙门架肩推;绳索推肩|cable shoulder press;shengsuojiantui;ssjt;longmenjiajiantui;lmjjt;shengsuotuijian;sstj
        0225|高位绳索反向飞鸟|高位龙门架反向飞鸟|cable standing cross-over high reverse fly;gaoweishengsuofanxiangfeiniao;gwssfxfn;gaoweilongmenjiafanxiangfeiniao;gwlmjfxfn
        0233|站姿绳索后束划船（绳把）|面拉;脸拉;站姿面拉;绳索脸拉;后束面拉;站姿龙门架后束划船（绳把）;站姿绳索后束划船|cable standing rear delt row (with rope);zhanzishengsuohoushuhuachuanshengba;zzsshshcsb;mianla;ml;lianla;ll;zhanzimianla;zzml;shengsuolianla;ssll;houshumianla;hsml;zhanzilongmenjiahoushuhuachuanshengba;zzlmjhshcsb;zhanzishengsuohoushuhuachuan;zzsshshc
        0299|哑铃古巴推举|哑铃古巴推肩|dumbbell cuban press;yalinggubatuiju;ylgbtj;yalinggubatuijian
        0323|上斜侧卧哑铃单臂侧平举|上斜侧卧哑铃单手侧平举;上斜侧卧哑铃单臂飞肩|dumbbell incline one arm lateral raise;shangxiecewoyalingdanbicepingju;sxcwyldbcpj;shangxiecewoyalingdanshoucepingju;sxcwyldscpj;shangxiecewoyalingdanbifeijian;sxcwyldbfj
        0355|哑铃单臂侧平举|哑铃单手侧平举;哑铃单臂飞肩|dumbbell one arm lateral raise;yalingdanbicepingju;yldbcpj;yalingdanshoucepingju;yldscpj;yalingdanbifeijian;yldbfj
        0359|支撑哑铃单臂反向飞鸟|支撑哑铃单手反向飞鸟|dumbbell one arm reverse fly (with support);zhichengyalingdanbifanxiangfeiniao;zcyldbfxfn;zhichengyalingdanshoufanxiangfeiniao;zcyldsfxfn
        0387|坐姿哑铃交替前平举||dumbbell seated alternate front raise;zuoziyalingjiaotiqianpingju;zzyljtqpj
        0388|坐姿哑铃交替肩推|坐姿哑铃交替推肩|dumbbell seated alternate press;zuoziyalingjiaotijiantui;zzyljtjt;zuoziyalingjiaotituijian;zzyljttj
        2317|坐姿哑铃屈臂侧平举|坐姿哑铃屈臂飞肩|dumbbell seated bent arm lateral raise;zuoziyalingqubicepingju;zzylqbcpj;zuoziyalingqubifeijian;zzylqbfj
        3548|哑铃单臂过顶行走|哑铃单手过顶行走|dumbbell single arm overhead carry;yalingdanbiguodingxingzou;yldbgdxz;yalingdanshouguodingxingzou;yldsgdxz
        0414|站姿哑铃交替肩推|站姿哑铃交替推肩|dumbbell standing alternate overhead press;zhanziyalingjiaotijiantui;zzyljtjt;zhanziyalingjiaotituijian;zzyljttj
        0520|壶铃交替肩推|壶铃交替推肩|kettlebell alternating press;hulingjiaotijiantui;hljtjt;hulingjiaotituijian;hljttj
        0528|双壶铃借力推举|双壶铃借力推肩|kettlebell double push press;shuanghulingjielituiju;shljltj;shuanghulingjielituijian
        0537|壶铃单臂翻挺|壶铃单手翻挺|kettlebell one arm clean and jerk;hulingdanbifanting;hldbft;hulingdanshoufanting;hldsft
        0540|壶铃单臂借力推举|壶铃单臂借力推肩;壶铃单手借力推举|kettlebell one arm push press;hulingdanbijielituiju;hldbjltj;hulingdanbijielituijian;hulingdanshoujielituiju;hldsjltj
        0542|壶铃单臂抓举|壶铃单手抓举|kettlebell one arm snatch;hulingdanbizhuaju;hldbzj;hulingdanshouzhuaju;hldszj
        0552|双壶铃高翻||kettlebell two arm clean;shuanghulinggaofan;shlgf
        3237|杠铃地雷侧平举|杠铃地雷飞肩|landmine lateral raise;ganglingdileicepingju;gldlcpj;ganglingdileifeijian;gldlfj
        0590|器械单臂肩推|器械单臂推肩;器械单手肩推|lever one arm shoulder press;qixiedanbijiantui;qxdbjt;qixiedanbituijian;qxdbtj;qixiedanshoujiantui;qxdsjt
        3122|坐姿弹力带肩推|坐姿弹力带推肩|resistance band seated shoulder press;zuozitanlidaijiantui;zztldjt;zuozitanlidaituijian;zztldtj
        0762|史密斯后束划船||smith rear delt row;shimisihoushuhuachuan;smshshc
        0775|史密斯直立划船||smith upright row;shimisizhilihuachuan;smszlhc
        0834|杠铃片前平举||weighted front raise;ganglingpianqianpingju;glpqpj
        1000|弹力带单腿抬脚尖||band single leg reverse calf raise;tanlidaidantuitaijiaojian;tlddttjj
        0088|坐姿杠铃提踵||barbell seated calf raise;zuoziganglingtizhong;zzgltz
        1375|站姿绳索提踵|站姿龙门架提踵|cable standing calf raise;zhanzishengsuotizhong;zzsstz;zhanzilongmenjiatizhong;zzlmjtz
        1376|站姿绳索单腿提踵|站姿龙门架单腿提踵|cable standing one leg calf raise;zhanzishengsuodantuitizhong;zzssdttz;zhanzilongmenjiadantuitizhong;zzlmjdttz
        1407|屈膝扶墙小腿拉伸||calf push stretch with hands against wall;quxifuqiangxiaotuilashen;qxfqxtls
        1378|拉伸带小腿拉伸||calf stretch with rope;lashendaixiaotuilashen;lsdxtls
        0284|徒手驴式提踵||donkey calf raise;tushoulvshitizhong;tslstz
        0400|坐姿哑铃单腿提踵||dumbbell seated one leg calf raise;zuoziyalingdantuitizhong;zzyldttz
        1383|哈克机提踵||hack calf raise;hakejitizhong;hkjtz
        1384|哈克机单腿提踵||hack one leg calf raise;hakejidantuitizhong;hkjdttz
        1253|器械驴式提踵||lever donkey calf raise;qixielvshitizhong;qxlstz
        1393|史密斯单腿提踵||smith one leg floor calf raise;shimisidantuitizhong;smsdttz
        0763|史密斯反向提踵||smith reverse calf raises;shimisifanxiangtizhong;smsfxtz
        1396|史密斯抬脚尖||smith toe raise;shimisitaijiaojian;smstjj
        0833|负重驴式提踵||weighted donkey calf raise;fuzhonglvshitizhong;fzlstz
        1512|四足跪姿股四头肌拉伸||all fours squad stretch;sizuguizigusitoujilashen;szgzgstjls
        0016|辅助俯卧大腿后侧拉伸||assisted prone hamstring;fuzhufuwodatuihoucelashen;fzfwdthcls
        1713|辅助俯卧股四头肌拉伸||assisted prone lying quads stretch;fuzhufuwogusitoujilashen;fzfwgstjls
        1712|辅助侧卧大腿内侧拉伸||assisted side lying adductor stretch;fuzhucewodatuineicelashen;fzcwdtncls
        0024|杠铃箱式前蹲||barbell bench front squat;ganglingxiangshiqiandun;glxsqd
        1410|杠铃侧弓步蹲|杠铃侧箭步蹲|barbell lateral lunge;ganglingcegongbudun;glcgbd;ganglingcejianbudun;glcjbd
        0063|杠铃窄站距深蹲||barbell narrow stance squat;ganglingzhaizhanjushendun;glzzjsd
        0069|杠铃过顶深蹲||barbell overhead squat;ganglingguodingshendun;glgdsd
        0098|杠铃侧分腿蹲|杠铃侧保加利亚|barbell side split squat;ganglingcefentuidun;glcftd;ganglingcebaojialiya;glcbjly
        0124|杠铃宽站距深蹲||barbell wide squat;ganglingkuanzhanjushendun;glkzjsd
        1548|坐姿伸腿拉伸||chair leg extended stretch;zuozishentuilashen;zzstls
        0291|哑铃箱式深蹲||dumbbell bench squat;yalingxiangshishendun;ylxssd
        3635|哑铃对侧负重前弓步蹲|哑铃对侧负重前箭步蹲|dumbbell contralateral forward lunge;yalingduicefuzhongqiangongbudun;yldcfzqgbd;yalingduicefuzhongqianjianbudun;yldcfzqjbd
        2805|哑铃单腿硬拉（台阶支撑）|哑铃单腿硬拉|dumbbell single leg deadlift with stepbox support;yalingdantuiyinglataijiezhicheng;yldtyltjzc;yalingdantuiyingla;yldtyl
        0411|哑铃单腿深蹲||dumbbell single leg squat;yalingdantuishendun;yldtsd
        2796|哑铃登台阶接弓步蹲|哑铃登台阶接箭步蹲|dumbbell step-up lunge;yalingdengtaijiejiegongbudun;yldtjjgbd;yalingdengtaijiejiejianbudun;yldtjjjbd
        2803|哑铃扶持深蹲||dumbbell supported squat;yalingfuchishendun;ylfcsd
        1560|健身球坐姿大腿后侧拉伸||exercise ball seated hamstring stretch;jianshenqiuzuozidatuihoucelashen;jsqzzdthcls
        2400|辅助北欧腿弯举（器械支撑）|辅助北欧腿弯举|inverse leg curl (on pull-up cable machine);fuzhubeioutuiwanjuqixiezhicheng;fzbotwjqxzc;fuzhubeioutuiwanju;fzbotwj
        3195|器械双腿抬起单腿下放腿弯举||lever lying two-one leg curl;qixieshuangtuitaiqidantuixiafangtuiwanju;qxsttqdtxftwj
        3132|扶持深蹲活动度练习||potty squat with support;fuchishendunhuodongdulianxi;fcsdhddlx
        1582|仰卧拉伸带大腿后侧拉伸||reclining big toe pose with rope;yangwolashendaidatuihoucelashen;ywlsddthcls
        1585|跑者弓步拉伸||runners stretch;paozhegongbulashen;pzgbls
        1587|坐姿宽距前屈伸展||seated wide angle pose sequence;zuozikuanjuqianqushenzhan;zzkjqqsz
        0730|滑行盘单腿腿弯举||single leg platform slide;huaxingpandantuituiwanju;hxpdttwj
        1489|徒手西西深蹲||sissy squat;tushouxixishendun;tsxxsd
        0741|哈克机窄站距深蹲||sled closer hack squat;hakejizhaizhanjushendun;hkjzzjsd
        0744|卧式蹬腿机深蹲||sled lying squat;woshidengtuijishendun;wsdtjsd
        0755|史密斯哈克深蹲||smith hack squat;shimisihakeshendun;smshksd
        1434|史密斯低杠深蹲||smith low bar squat;shimisidigangshendun;smsdgsd
        1705|波速球深蹲||squat on bosu ball;bosuqiushendun;bsqsd
        1599|拉伸带站姿大腿后侧与小腿拉伸||standing hamstring and calf stretch with strap;lashendaizhanzidatuihouceyuxiaotuilashen;lsdzzdthcyxtls
        0795|站姿单腿腿弯举||standing single leg curl;zhanzidantuituiwanju;zzdttwj
        0809|悬挂带分腿蹲|悬挂带保加利亚|suspended split squat;xuanguadaifentuidun;xgdftd;xuanguadaibaojialiya;xgdbjly
        1709|辅助仰卧臀部拉伸||assisted lying glutes stretch;fuzhuyangwotunbulashen;fzywtbls
        1710|辅助仰卧梨状肌拉伸||assisted lying gluteus and piriformis stretch;fuzhuyangwolizhuangjilashen;fzywlzjls
        0984|弹力带仰卧髋内旋||band lying hip internal rotation;tanlidaiyangwokuanneixuan;tldywknx
        0991|弹力带穿腿拉||band pull through;tanlidaichuantuila;tldctl
        1008|弹力带登台阶||band step-up;tanlidaidengtaijie;tlddtj
        1009|弹力带直腿硬拉（臀部）|弹力带直腿硬拉|band stiff leg deadlift;tanlidaizhituiyinglatunbu;tldztyltb;tanlidaizhituiyingla;tldztyl
        1418|仰卧抱膝拉伸||hug keens to chest;yangwobaoxilashen;ywbxls
        1419|仰卧交叉转体拉伸||iron cross stretch;yangwojiaochazhuantilashen;ywjcztls
        0578|器械硬拉||lever deadlift;qixieyingla;qxyl
        2611|水平腿举机单腿腿举|水平倒蹬机单腿倒蹬|lever horizontal one leg press;shuipingtuijujidantuituiju;sptjjdttj;shuipingdaodengjidantuidaodeng;spddjdtdd
        3759|器械坐姿早安式||lever seated good morning;qixiezuozizaoanshi;qxzzzas
        1422|骨盆后倾接臀桥|骨盆后倾接臀推|pelvic tilt into bridge;gupenhouqingjietunqiao;gphqjtq;gupenhouqingjietuntui;gphqjtt
        3236|弹力带跪姿髋推||resistance band hip thrusts on knees (female);tanlidaiguizikuantui;tldgzkt
        0675|健身球反向挺身||reverse hyper extension (on stability ball);jianshenqiufanxiangtingshen;jsqfxts
        2202|泡沫轴臀部放松||roller hip stretch;paomozhoutunbufangsong;pmztbfs
        0756|史密斯仰卧抬髋||smith hip raise;shimisiyangwotaikuan;smsywtk
        1427|站姿直腿髋外展||straight leg outer hip abductor;zhanzizhituikuanwaizhan;zzztkwz
        0001|四分之三仰卧起坐||3/4 sit-up;sifenzhisanyangwoqizuo;sfzsywqz
        0002|斜凳侧屈||45° side bend;xiedengcequ;xdcq
        2355|臂套悬垂提膝||arm slingers hanging bent knee legs;bitaoxuanchuitixi;btxctx
        2333|臂套悬垂举腿||arm slingers hanging straight legs;bitaoxuanchuijutui;btxcjt
        1758|辅助仰卧起坐||assisted sit-up;fuzhuyangwoqizuo;fzywqz
        0969|弹力带交替两头起||band alternating v-up;tanlidaijiaotiliangtouqi;tldjtltq
        0971|弹力带辅助健腹轮||band assisted wheel rollerout;tanlidaifuzhujianfulun;tldfzjfl
        0972|弹力带自行车卷腹||band bicycle crunch;tanlidaizixingchejuanfu;tldzxcjf
        0985|弹力带跪姿转体卷腹||band kneeling twisting crunch;tanlidaiguizizhuantijuanfu;tldgzztjf
        1002|弹力带仰卧直腿举腿|弹力带仰卧直倒蹬腿|band lying straight leg raise;tanlidaiyangwozhituijutui;tldywztjt;tanlidaiyangwozhidaodengtui;tldywzddt
        1011|弹力带坐姿转体||band seated twist;tanlidaizuozizhuanti;tldzzzt
        1007|弹力带站姿转体卷腹||band standing twisting crunch;tanlidaizhanzizhuantijuanfu;tldzzztjf
        1015|弹力带过顶抗旋转推举|弹力带过顶抗旋转推肩|band vertical pallof press;tanlidaiguodingkangxuanzhuantuiju;tldgdkxztj;tanlidaiguodingkangxuanzhuantuijian
        0084|杠铃滚轮健腹||barbell rollerout;ganglinggunlunjianfu;glgljf
        0094|杠铃坐姿转体||barbell seated twist;ganglingzuozizhuanti;glzzzt
        2799|杠铃坐姿交替举腿||barbell sitted alternate leg raise;ganglingzuozijiaotijutui;glzzjtjt
        3544|上斜侧平板支撑||bodyweight incline side plank;shangxiecepingbanzhicheng;sxcpbzc
        0873|绳索反向卷腹|龙门架反向卷腹|cable reverse crunch;shengsuofanxiangjuanfu;ssfxjf;longmenjiafanxiangjuanfu;lmjfxjf
        0212|坐姿绳索卷腹|坐姿龙门架卷腹|cable seated crunch;zuozishengsuojuanfu;zzssjf;zuozilongmenjiajuanfu;zzlmjjf
        2399|坐姿绳索转体|坐姿龙门架转体|cable seated twist;zuozishengsuozhuanti;zzsszt;zuozilongmenjiazhuanti;zzlmjzt
        0222|绳索侧屈|龙门架侧屈|cable side bend;shengsuocequ;sscq;longmenjiacequ;lmjcq
        0223|绳索侧卷腹|龙门架侧卷腹|cable side crunch;shengsuocejuanfu;sscjf;longmenjiacejuanfu;lmjcjf
        0226|站姿绳索卷腹（杆把）|站姿龙门架卷腹（杆把）;站姿绳索卷腹|cable standing crunch;zhanzishengsuojuanfuganba;zzssjfgb;zhanzilongmenjiajuanfuganba;zzlmjjfgb;zhanzishengsuojuanfu;zzssjf
        0874|站姿绳索卷腹（绳把）|站姿龙门架卷腹（绳把）;站姿绳索卷腹|cable standing crunch (with rope attachment);zhanzishengsuojuanfushengba;zzssjfsb;zhanzilongmenjiajuanfushengba;zzlmjjfsb;zhanzishengsuojuanfu;zzssjf
        0242|绳索收膝反向卷腹|龙门架收膝反向卷腹|cable tuck reverse crunch;shengsuoshouxifanxiangjuanfu;sssxfxjf;longmenjiashouxifanxiangjuanfu;lmjsxfxjf
        0260|收膝两头起||cocoons;shouxiliangtouqi;sxltq
        1468|蟹式转体触脚尖||crab twist toe touch;xieshizhuantichujiaojian;xsztcjj
        0267|双手过顶卷腹||crunch (hands overhead);shuangshouguodingjuanfu;ssgdjf
        0272|健身球直臂卷腹||crunch (on stability ball, arms straight);jianshenqiuzhibijuanfu;jsqzbjf
        0277|下斜卷腹||decline crunch;xiaxiejuanfu;xxjf
        0443|仰卧肘触膝||elbow-to-knee;yangwozhouchuxi;ywzcx
        2429|蛙式卷腹||frog crunch;washijuanfu;wsjf
        3202|半仰卧起坐||half sit-up (male);banyangwoqizuo;bywqz
        1764|悬垂屈腿抬髋||hanging leg hip raise;xuanchuiqutuitaikuan;xcqttk
        0474|悬垂直腿抬髋||hanging straight leg hip raise;xuanchuizhituitaikuan;xczttk
        0476|悬垂转体举腿||hanging straight twisting leg hip raise;xuanchuizhuantijutui;xcztjt
        0491|上斜凳直腿抬髋||incline leg hip raise (leg straight);shangxiedengzhituitaikuan;sxdzttk
        0495|上斜凳转体仰卧起坐||incline twisting sit-up;shangxiedengzhuantiyangwoqizuo;sxdztywqz
        0532|壶铃绕胯||kettlebell figure 8;hulingraokua;hlrk
        0554|壶铃风车||kettlebell windmill;hulingfengche;hlfc
        3640|触膝卷腹||knee touch crunch;chuxijuanfu;cxjf
        0562|杠铃地雷转体||landmine 180;ganglingdileizhuanti;gldlzt
        0570|平凳收膝||leg pull in flat bench;pingdengshouxi;pdsx
        0583|器械跪姿转体||lever kneeling twist;qixieguizizhuanti;qxgzzt
        0595|胸垫式器械卷腹||lever seated crunch (chest pad);xiongdianshiqixiejuanfu;xdsqxjf
        0600|器械举腿卷腹||lever seated leg raise crunch;qixiejutuijuanfu;qxjtjf
        1688|弓步蹲接转体|箭步蹲接转体|lunge with twist;gongbudunjiezhuanti;gbdjzt;jianbudunjiezhuanti;jbdjzt
        0634|离心卷腹||negative crunch;lixinjuanfu;lxjf
        0641|负重仰卧起坐||otis up;fuzhongyangwoqizuo;fzywqz
        1687|后撤步接过顶伸展||posterior step to overhead reach;houchebujieguodingshenzhan;hcbjgdsz
        0664|俯卧撑接侧支撑||push-up to side plank;fuwochengjiecezhicheng;fwcjczc
        2204|滑动支撑前后移||roller body saw;huadongzhichengqianhouyi;hdzcqhy
        0691|靠墙坐姿侧卷腹||seated side crunch (wall);kaoqiangzuozicejuanfu;kqzzcjf
        3213|左右交替触脚尖||side-to-side toe touch (male);zuoyoujiaotichujiaojian;zyjtcjj
        3679|双手抱胸仰卧起坐||sit-up with arms on chest;shuangshoubaoxiongyangwoqizuo;ssbxywqz
        2329|坐姿脊柱转体||spine twist;zuozijizhuzhuanti;zzjzzt
        2802|转体举腿||twisted leg raise;zhuantijutui;ztjt
        0826|双杠支撑举腿||vertical leg raise (on parallel bars);shuanggangzhichengjutui;sgzcjt
        3670|负重下斜仰卧起坐||weighted decline sit-up;fuzhongxiaxieyangwoqizuo;fzxxywqz
        0866|负重悬垂抬髋||weighted hanging leg-hip raise;fuzhongxuanchuitaikuan;fzxctk
        3220|跨步开合跳||astride jumps (male);kuabukaihetiao;kbkht
        3672|前后踏步||back and forth step;qianhoutabu;qhtb
        1201|哑铃波比跳||dumbbell burpee;yalingbobitiao;ylbbt
        3636|靠墙高抬腿||high knee against wall;kaoqianggaotaitui;kqgtt
        0501|开合波比跳||jack burpee;kaihebobitiao;khbbt
        3638|前倾加速跑||push to run;qianqingjiasupao;qqjsp
        3219|剪刀跳||scissor jumps (male);jiandaotiao;jdt
        3222|半蹲跳||semi squat jump (male);banduntiao;bdt
        3656|小步跑||short stride run;xiaobupao;xbp
        3671|滑雪步||ski step;huaxuebu;hxb
        3223|星形跳||star jump (male);xingxingtiao;xxt
        3655|行走高抬腿弓步||walking high knees lunge;xingzougaotaituigongbu;xzgttgb
        2139|手摇功率车||hands bike;shouyaogonglvche;syglc
        2142|滑雪机||ski ergometer;huaxueji;hxj
        3552|原地快速碎步||quick feet v. 2;yuandikuaisusuibu;ydkssb
        0858|原地冲刺跑||wind sprints;yuandichongcipao;ydccp
        1472|立定跳远||forward jump;lidingtiaoyuan;ldty
        1353|药球接球过顶抛||medicine ball catch and overhead throw;yaoqiujieqiuguodingpao;yqjqgdp
        0640|药球单臂砸地|药球单手砸地|one arm slam (with medicine ball);yaoqiudanbizadi;yqdbzd;yaoqiudanshouzadi;yqdszd
        1496|大锤砸轮胎||sledge hammer;dachuizaluntai;dczlt
        2459|翻轮胎||tire flip;fanluntai;flt
        boji-cardio-walk|快走|健走;户外快走|brisk walking;kuaizou;kz;jianzou;jz;huwaikuaizou;hwkz
        boji-cardio-cycle|户外骑行|骑车;自行车|outdoor cycling;huwaiqixing;hwqx;qiche;qc;zixingche;zxc
        boji-cardio-row|划船机|划船器;划船测功仪|rowing machine;huachuanji;hcj;huachuanqi;hcq;huachuancegongyi;hccgy
        boji-cardio-swim-free|自由泳|游泳;泳池|freestyle swimming;ziyouyong;zyy;youyong;yy;yongchi;yc
        boji-cardio-swim-breast|蛙泳|游泳;泳池|breaststroke swimming;wayong;wy;youyong;yy;yongchi;yc
        boji-cardio-stairs|爬楼梯|爬楼;楼梯|stair climbing;palouti;plt;palou;pl;louti;lt
        boji-cardio-march|原地踏步|原地走;室内走路|marching in place;yuanditabu;ydtb;yuandizou;ydz;shineizoulu;snzl
        boji-cardio-dance|健身操|跳操;有氧操|aerobic dance;jianshencao;jsc;tiaocao;tc;youyangcao;yyc
        boji-cardio-step-jack|低冲击开合步|无跳跃开合;低冲击有氧|low impact step jack;dichongjikaihebu;dcjkhb;wutiaoyuekaihe;wtykh;dichongjiyouyang;dcjyy
        boji-basic-squat|徒手深蹲|自重深蹲;深蹲;无器械深蹲|bodyweight squat;tushoushendun;tssd;zizhongshendun;zzsd;shendun;sd;wuqixieshendun;wqxsd
        boji-basic-plank|前臂平板支撑|标准平板支撑;平板支撑;平板撑;棒式;核心支撑;plank|forearm plank;qianbipingbanzhicheng;qbpbzc;biaozhunpingbanzhicheng;bzpbzc;pingbanzhicheng;pbzc;pingbancheng;pbc;bangshi;bs;hexinzhicheng;hxzc;plank
        boji-basic-bird-dog|鸟狗式|四点支撑对侧伸展|bird dog;niaogoushi;ngs;sidianzhichengduiceshenzhan;sdzcdcsz
        boji-basic-wall-sit|靠墙静蹲|靠墙蹲;静蹲|wall sit;kaoqiangjingdun;kqjd;kaoqiangdun;kqd;jingdun;jd
        0305|哑铃下斜耸肩||dumbbell decline shrug;yalingxiaxiesongjian;ylxxsj
        0306|哑铃下斜三头肌臂屈伸||dumbbell decline triceps extension;yalingxiaxiesantoujibiqushen;ylxxstjbqs
        0307|哑铃下斜转体飞鸟||dumbbell decline twist fly;yalingxiaxiezhuantifeiniao;ylxxztfn
        0311|哑铃全罐侧平举|哑铃全罐飞肩|dumbbell full can lateral raise;yalingquanguancepingju;ylqgcpj;yalingquanguanfeijian;ylqgfj
        0316|哑铃上斜推胸||dumbbell incline breeding;yalingshangxietuixiong;ylsxtx
        0318|哑铃上斜弯举||dumbbell incline curl;yalingshangxiewanju;ylsxwj
        0322|哑铃上斜内侧二头弯举|哑铃上斜内侧弯举|dumbbell incline inner biceps curl;yalingshangxieneiceertouwanju;ylsxncetwj;yalingshangxieneicewanju;ylsxncwj
        0324|哑铃上斜对握卧推|哑铃上斜对握推胸|dumbbell incline palm-in press;yalingshangxieduiwowotui;ylsxdwwt;yalingshangxieduiwotuixiong;ylsxdwtx
        0331|哑铃上斜旋转飞鸟||dumbbell incline twisted flyes;yalingshangxiexuanzhuanfeiniao;ylsxxzfn
        0335|哑铃侧转前平举||dumbbell lateral to front raise;yalingcezhuanqianpingju;ylczqpj
        0337|哑铃卧姿臂屈伸（横过面部）|哑铃卧姿臂屈伸|dumbbell lying extension (across face);yalingwozibiqushenhengguomianbu;ylwzbqshgmb;yalingwozibiqushen;ylwzbqs
        0343|哑铃卧姿单臂卧推|哑铃卧姿单手卧推;哑铃卧姿单臂推胸|dumbbell lying one arm press;yalingwozidanbiwotui;ylwzdbwt;yalingwozidanshouwotui;ylwzdswt;yalingwozidanbituixiong;ylwzdbtx
        0345|哑铃卧姿单臂俯身侧平举|哑铃卧姿单手俯身侧平举;哑铃卧姿单臂俯身飞肩|dumbbell lying one arm rear lateral raise;yalingwozidanbifushencepingju;ylwzdbfscpj;yalingwozidanshoufushencepingju;ylwzdsfscpj;yalingwozidanbifushenfeijian;ylwzdbfsfj
        0346|哑铃卧姿单臂旋后臂屈伸|哑铃卧姿单手旋后臂屈伸|dumbbell lying one arm supinated triceps extension;yalingwozidanbixuanhoubiqushen;ylwzdbxhbqs;yalingwozidanshouxuanhoubiqushen;ylwzdsxhbqs
        0348|哑铃卧姿俯身侧平举|哑铃卧姿俯身飞肩|dumbbell lying rear lateral raise;yalingwozifushencepingju;ylwzfscpj;yalingwozifushenfeijian;ylwzfsfj
        0349|哑铃卧姿旋后弯举||dumbbell lying supination;yalingwozixuanhouwanju;ylwzxhwj
        0350|哑铃仰卧弯举||dumbbell lying supine curl;yalingyangwowanju;ylywwj
        0352|哑铃对握卧推|哑铃对握推胸|dumbbell neutral grip bench press;yalingduiwowotui;yldwwt;yalingduiwotuixiong;yldwtx
        0354|哑铃单臂臂屈伸后踢|哑铃单手臂屈伸后踢|dumbbell one arm kickback;yalingdanbibiqushenhouti;yldbbqsht;yalingdanshoubiqushenhouti;yldsbqsht
        0362|哑铃单臂凳上臂屈伸|哑铃单手凳上臂屈伸|dumbbell one arm triceps extension (on bench);yalingdanbidengshangbiqushen;yldbdsbqs;yalingdanshoudengshangbiqushen;yldsdsbqs
        0363|哑铃单臂直立划船|哑铃单手直立划船|dumbbell one arm upright row;yalingdanbizhilihuachuan;yldbzlhc;yalingdanshouzhilihuachuan;yldszlhc
        0365|凳上哑铃中立腕弯举||dumbbell over bench neutral wrist curl;dengshangyalingzhongliwanwanju;dsylzlwwj
        0366|凳上哑铃单臂中立腕弯举|凳上哑铃单手中立腕弯举|dumbbell over bench one arm neutral wrist curl;dengshangyalingdanbizhongliwanwanju;dsyldbzlwwj;dengshangyalingdanshouzhongliwanwanju;dsyldszlwwj
        0367|凳上哑铃单臂腕弯举|凳上哑铃单手腕弯举|dumbbell over bench one arm wrist curl;dengshangyalingdanbiwanwanju;dsyldbwwj;dengshangyalingdanshouwanwanju;dsyldswwj
        0368|凳上哑铃反向腕弯举||dumbbell over bench revers wrist curl;dengshangyalingfanxiangwanwanju;dsylfxwwj
        0370|哑铃牧师凳锤式弯举||dumbbell peacher hammer curl;yalingmushidengchuishiwanju;ylmsdcswj
        0371|哑铃增强式深蹲||dumbbell plyo squat;yalingzengqiangshishendun;ylzqssd
        0373|哑铃旋前握法肱三头肌臂屈伸|哑铃旋前握法三头臂屈伸|dumbbell pronate-grip triceps extension;yalingxuanqianwofagongsantoujibiqushen;ylxqwfgstjbqs;yalingxuanqianwofasantoubiqushen;ylxqwfstbqs
        0374|哑铃俯身上斜弯举||dumbbell prone incline curl;yalingfushenshangxiewanju;ylfssxwj
        0379|哑铃俯身侧平举（头部支撑）|哑铃俯身飞肩（头部支撑）;哑铃俯身侧平举|dumbbell rear lateral raise (support head);yalingfushencepingjutoubuzhicheng;ylfscpjtbzc;yalingfushenfeijiantoubuzhicheng;ylfsfjtbzc;yalingfushencepingju;ylfscpj
        0380|哑铃俯身侧平举|哑铃俯身飞肩|dumbbell rear lateral raise;yalingfushencepingju;ylfscpj;yalingfushenfeijian;ylfsfj
        0382|哑铃反握二头弯举|哑铃反握弯举|dumbbell revers grip biceps curl;yalingfanwoertouwanju;ylfwetwj;yalingfanwowanju;ylfwwj
        0385|哑铃反向腕弯举||dumbbell reverse wrist curl;yalingfanxiangwanwanju;ylfxwwj
        0386|哑铃旋体反向飞鸟||dumbbell rotation reverse fly;yalingxuantifanxiangfeiniao;ylxtfxfn
        0393|坐姿哑铃内侧二头弯举|坐姿哑铃内侧弯举|dumbbell seated inner biceps curl;zuoziyalingneiceertouwanju;zzylncetwj;zuoziyalingneicewanju;zzylncwj
        0394|坐姿哑铃臂屈伸||dumbbell seated kickback;zuoziyalingbiqushen;zzylbqs
        0397|坐姿哑铃中立握腕弯举||dumbbell seated neutral wrist curl;zuoziyalingzhongliwowanwanju;zzylzlwwwj
        0401|坐姿哑铃掌心朝上腕弯举||dumbbell seated palms up wrist curl;zuoziyalingzhangxinchaoshangwanwanju;zzylzxcswwj
        0402|坐姿哑铃牧师凳弯举||dumbbell seated preacher curl;zuoziyalingmushidengwanju;zzylmsdwj
        0403|坐姿哑铃反握集中弯举||dumbbell seated revers grip concentration curl;zuoziyalingfanwojizhongwanju;zzylfwjzwj
        0406|哑铃耸肩|斜方肌耸肩;耸肩|dumbbell shrug;yalingsongjian;ylsj;xiefangjisongjian;xfjsj;songjian;sj
        0416|站姿哑铃二头弯举|站姿哑铃弯举|dumbbell standing biceps curl;zhanziyalingertouwanju;zzyletwj;zhanziyalingwanju;zzylwj
        0418|站姿哑铃集中弯举||dumbbell standing concentration curl;zhanziyalingjizhongwanju;zzyljzwj
        0419|站姿哑铃前平举过顶||dumbbell standing front raise above head;zhanziyalingqianpingjuguoding;zzylqpjgd
        0420|站姿哑铃臂屈伸||dumbbell standing kickback;zhanziyalingbiqushen;zzylbqs
        0421|站姿哑铃单臂集中弯举|站姿哑铃单手集中弯举|dumbbell standing one arm concentration curl;zhanziyalingdanbijizhongwanju;zzyldbjzwj;zhanziyalingdanshoujizhongwanju;zzyldsjzwj
        0422|站姿哑铃单臂弯举（上斜凳上方）|站姿哑铃单手弯举（上斜凳上方）;站姿哑铃单臂弯举|dumbbell standing one arm curl (over incline bench);zhanziyalingdanbiwanjushangxiedengshangfang;zzyldbwjsxdsf;zhanziyalingdanshouwanjushangxiedengshangfang;zzyldswjsxdsf;zhanziyalingdanbiwanju;zzyldbwj
        0428|哑铃站姿牧师弯举||dumbbell standing preacher curl;yalingzhanzimushiwanju;ylzzmswj
        0429|哑铃站姿反弯举||dumbbell standing reverse curl;yalingzhanzifanwanju;ylzzfwj
        0432|哑铃直腿硬拉||dumbbell stiff leg deadlift;yalingzhituiyingla;ylztyl
        0434|哑铃直腿硬拉||dumbbell straight leg deadlift;yalingzhituiyingla;ylztyl
        0727|单腿提踵（踩哑铃）|单腿提踵|single leg calf raise (on a dumbbell);dantuitizhongcaiyaling;dttzcyl;dantuitizhong;dttz
        1276|哑铃下斜单臂飞鸟|哑铃下斜单手飞鸟|dumbbell decline one arm fly;yalingxiaxiedanbifeiniao;ylxxdbfn;yalingxiaxiedanshoufeiniao;ylxxdsfn
        1279|哑铃上斜单臂飞鸟|哑铃上斜单手飞鸟|dumbbell incline one arm fly;yalingshangxiedanbifeiniao;ylsxdbfn;yalingshangxiedanshoufeiniao;ylsxdsfn
        1285|哑铃单臂卧推飞鸟|哑铃单手卧推飞鸟;哑铃单臂推胸飞鸟|dumbbell one arm bench fly;yalingdanbiwotuifeiniao;yldbwtfn;yalingdanshouwotuifeiniao;yldswtfn;yalingdanbituixiongfeiniao;yldbtxfn
        1330|哑铃反握上斜凳单臂划船|哑铃反握上斜凳单手划船|dumbbell reverse grip incline bench one arm row;yalingfanwoshangxiedengdanbihuachuan;ylfwsxddbhc;yalingfanwoshangxiedengdanshouhuachuan;ylfwsxddshc
        1380|坐姿哑铃单腿提踵 - 锤式握法||dumbbell seated one leg calf raise - hammer grip;zuoziyalingdantuitizhongchuishiwofa;zzyldttzcswf
        1381|坐姿哑铃单腿提踵 - 掌心朝上||dumbbell seated one leg calf raise - palm up;zuoziyalingdantuitizhongzhangxinchaoshang;zzyldttzzxcs
        1414|哑铃单臂反握牧师凳弯举|哑铃单手反握牧师凳弯举|dumbbell one arm reverse preacher curl;yalingdanbifanwomushidengwanju;yldbfwmsdwj;yalingdanshoufanwomushidengwanju;yldsfwmsdwj
        1441|凳上哑铃单臂反向腕弯举|凳上哑铃单手反向腕弯举|dumbbell over bench one arm reverse wrist curl;dengshangyalingdanbifanxiangwanwanju;dsyldbfxwwj;dengshangyalingdanshoufanxiangwanwanju;dsyldsfxwwj
        1619|哑铃上斜单臂锤式卧推|哑铃上斜单手锤式卧推;哑铃上斜单臂锤式推胸|dumbbell incline one arm hammer press;yalingshangxiedanbichuishiwotui;ylsxdbcswt;yalingshangxiedanshouchuishiwotui;ylsxdscswt;yalingshangxiedanbichuishituixiong;ylsxdbcstx
        1623|哑铃对握上斜卧推|哑铃对握上斜推胸|dumbbell palms in incline bench press;yalingduiwoshangxiewotui;yldwsxwt;yalingduiwoshangxietuixiong;yldwsxtx
        1624|哑铃反握卧推|哑铃反握推胸|dumbbell reverse bench press;yalingfanwowotui;ylfwwt;yalingfanwotuixiong;ylfwtx
        1646|哑铃交替锤式牧师凳弯举||dumbbell alternate hammer preacher curl;yalingjiaotichuishimushidengwanju;yljtcsmsdwj
        1647|哑铃交替牧师凳弯举||dumbbell alternate preacher curl;yalingjiaotimushidengwanju;yljtmsdwj
        1648|哑铃交替坐姿锤式弯举||dumbbell alternate seated hammer curl;yalingjiaotizuozichuishiwanju;yljtzzcswj
        1654|哑铃反握弯举||dumbbell biceps curl reverse;yalingfanwowanju;ylfwwj
        1655|哑铃深蹲弯举||dumbbell biceps curl squat;yalingshendunwanju;ylsdwj
        1658|哑铃弓步蹲接二头弯举|哑铃箭步蹲接二头弯举;哑铃弓步蹲接弯举|dumbbell lunge with bicep curl;yalinggongbudunjieertouwanju;ylgbdjetwj;yalingjianbudunjieertouwanju;yljbdjetwj;yalinggongbudunjiewanju;ylgbdjwj
        1661|哑铃仰卧二头弯举|哑铃仰卧弯举|dumbbell lying supine biceps curl;yalingyangwoertouwanju;ylywetwj;yalingyangwowanju;ylywwj
        1662|哑铃卧姿宽距弯举||dumbbell lying wide curl;yalingwozikuanjuwanju;ylwzkjwj
        1664|哑铃高位弯举||dumbbell high curl;yalinggaoweiwanju;ylgwwj
        1665|哑铃单臂俯卧弯举|哑铃单手俯卧弯举|dumbbell one arm prone curl;yalingdanbifuwowanju;yldbfwwj;yalingdanshoufuwowanju;yldsfwwj
        1666|哑铃单臂俯卧锤式弯举|哑铃单手俯卧锤式弯举|dumbbell one arm prone hammer curl;yalingdanbifuwochuishiwanju;yldbfwcswj;yalingdanshoufuwochuishiwanju;yldsfwcswj
        1667|哑铃单臂反向蜘蛛弯举|哑铃单手反向蜘蛛弯举|dumbbell one arm reverse spider curl;yalingdanbifanxiangzhizhuwanju;yldbfxzzwj;yalingdanshoufanxiangzhizhuwanju;yldsfxzzwj
        1670|哑铃单臂站姿弯举|哑铃单手站姿弯举|dumbbell one arm standing curl;yalingdanbizhanziwanju;yldbzzwj;yalingdanshouzhanziwanju;yldszzwj
        1671|哑铃单臂站姿锤式弯举|哑铃单手站姿锤式弯举|dumbbell one arm standing hammer curl;yalingdanbizhanzichuishiwanju;yldbzzcswj;yalingdanshouzhanzichuishiwanju;yldszzcswj
        1672|哑铃单臂佐特曼牧师凳弯举|哑铃单手佐特曼牧师凳弯举|dumbbell one arm zottman preacher curl;yalingdanbizuotemanmushidengwanju;yldbztmmsdwj;yalingdanshouzuotemanmushidengwanju;yldsztmmsdwj
        1675|哑铃反向蜘蛛弯举||dumbbell reverse spider curl;yalingfanxiangzhizhuwanju;ylfxzzwj
        1677|哑铃坐姿二头弯举|哑铃坐姿弯举|dumbbell seated bicep curl;yalingzuoziertouwanju;ylzzetwj;yalingzuoziwanju;ylzzwj
        1680|站姿哑铃单臂上斜凳弯举|站姿哑铃单手上斜凳弯举|dumbbell standing one arm curl over incline bench;zhanziyalingdanbishangxiedengwanju;zzyldbsxdwj;zhanziyalingdanshoushangxiedengwanju;zzyldssxdwj
        1684|哑铃单腿平衡登台阶弯举||dumbbell step up single leg balance with bicep curl;yalingdantuipinghengdengtaijiewanju;yldtphdtjwj
        1730|哑铃坐姿俯身交替臂屈伸||dumbbell seated bent over alternate kickback;yalingzuozifushenjiaotibiqushen;ylzzfsjtbqs
        1732|哑铃前弓步三头肌臂屈伸||dumbbell forward lunge triceps extension;yalingqiangongbusantoujibiqushen;ylqgbstjbqs
        1733|哑铃上斜双臂臂屈伸||dumbbell incline two arm extension;yalingshangxieshuangbibiqushen;ylsxsbbqs
        1735|哑铃卧姿单侧臂屈伸||dumbbell lying single extension;yalingwozidancebiqushen;ylwzdcbqs
        1738|坐姿哑铃反握单臂过顶臂屈伸|坐姿哑铃反握单手过顶臂屈伸|dumbbell seated reverse grip one arm overhead tricep extension;zuoziyalingfanwodanbiguodingbiqushen;zzylfwdbgdbqs;zuoziyalingfanwodanshouguodingbiqushen;zzylfwdsgdbqs
        2812|哑铃登台阶分腿蹲|哑铃登台阶保加利亚|dumbbell step-up split squat;yalingdengtaijiefentuidun;yldtjftd;yalingdengtaijiebaojialiya;yldtjbjly
        3234|海特哑铃飞鸟||hyght dumbbell fly;haiteyalingfeiniao;htylfn
        3546|哑铃坐姿交替肩推|哑铃坐姿交替推肩|dumbbell seated alternate shoulder;yalingzuozijiaotijiantui;ylzzjtjt;yalingzuozijiaotituijian;ylzzjttj
        3664|哑铃侧平板支撑反向飞鸟||dumbbell side plank with rear fly;yalingcepingbanzhichengfanxiangfeiniao;ylcpbzcfxfn
        0040|杠铃前平举上拉||barbell front raise and pullover;ganglingqianpingjushangla;glqpjsl
        0045|杠铃断头台卧推|杠铃断头台推胸|barbell guillotine bench press;ganglingduantoutaiwotui;gldttwt;ganglingduantoutaituixiong;gldtttx
        0046|杠铃哈克深蹲||barbell hack squat;ganglinghakeshendun;glhksd
        0050|杠铃上斜肩部前平举||barbell incline shoulder raise;ganglingshangxiejianbuqianpingju;glsxjbqpj
        0051|杠铃杰弗逊深蹲||barbell jefferson squat;ganglingjiefuxunshendun;gljfxsd
        0053|杠铃深蹲跳||barbell jump squat;ganglingshenduntiao;glsdt
        0064|杠铃单臂俯身划船|杠铃单手俯身划船|barbell one arm bent over row;ganglingdanbifushenhuachuan;gldbfshc;ganglingdanshoufushenhuachuan;gldsfshc
        0066|杠铃单臂侧向硬拉|杠铃单手侧向硬拉|barbell one arm side deadlift;ganglingdanbicexiangyingla;gldbcxyl;ganglingdanshoucexiangyingla;gldscxyl
        0068|杠铃单腿深蹲||barbell one leg squat;ganglingdantuishendun;gldtsd
        0101|杠铃快速深蹲||barbell speed squat;ganglingkuaisushendun;glkssd
        0102|杠铃深蹲（跪姿）|杠铃深蹲|barbell squat (on knees);ganglingshendunguizi;glsdgz;ganglingshendun;glsd
        0107|杠铃站姿前平举过头||barbell standing front raise over head;ganglingzhanziqianpingjuguotou;glzzqpjgt
        0108|杠铃站姿腿举提踵|杠铃站姿倒蹬提踵|barbell standing leg calf raise;ganglingzhanzituijutizhong;glzztjtz;ganglingzhanzidaodengtizhong;glzzddtz
        0111|杠铃站姿摇摆提踵||barbell standing rocking leg calf raise;ganglingzhanziyaobaitizhong;glzzybtz
        0127|杠铃泽奇深蹲||barbell zercher squat;ganglingzeqishendun;glzqsd
        0148|拉力器交替肩推|龙门架交替肩推;绳索交替肩推;拉力器交替推肩|cable alternate shoulder press;laliqijiaotijiantui;llqjtjt;longmenjiajiaotijiantui;lmjjtjt;shengsuojiaotijiantui;ssjtjt;laliqijiaotituijian;llqjttj
        0153|拉力器交叉高位下拉|龙门架交叉高位下拉;绳索交叉高位下拉;拉力器交叉拉背;龙门架拉背|cable cross-over lateral pulldown;laliqijiaochagaoweixiala;llqjcgwxl;longmenjiajiaochagaoweixiala;lmjjcgwxl;shengsuojiaochagaoweixiala;ssjcgwxl;laliqijiaochalabei;llqjclb;longmenjialabei;lmjlb
        0157|拉力器硬拉|龙门架硬拉;绳索硬拉|cable deadlift;laliqiyingla;llqyl;longmenjiayingla;lmjyl;shengsuoyingla;ssyl
        0159|拉力器下斜坐姿宽距划船|龙门架下斜坐姿宽距划船;绳索下斜坐姿宽距划船;龙门架拉背|cable decline seated wide-grip row;laliqixiaxiezuozikuanjuhuachuan;llqxxzzkjhc;longmenjiaxiaxiezuozikuanjuhuachuan;lmjxxzzkjhc;shengsuoxiaxiezuozikuanjuhuachuan;ssxxzzkjhc;longmenjialabei;lmjlb
        0161|拉力器前平举|龙门架前平举;绳索前平举|cable forward raise;laliqiqianpingju;llqqpj;longmenjiaqianpingju;lmjqpj;shengsuoqianpingju;ssqpj
        0164|拉力器肩前平举|龙门架肩前平举;绳索肩前平举|cable front shoulder raise;laliqijianqianpingju;llqjqpj;longmenjiajianqianpingju;lmjjqpj;shengsuojianqianpingju;ssjqpj
        0172|拉力器上斜下压|龙门架上斜下压;绳索上斜下压;龙门架拉背|cable incline pushdown;laliqishangxiexiaya;llqsxxy;longmenjiashangxiexiaya;lmjsxxy;shengsuoshangxiexiaya;sssxxy;longmenjialabei;lmjlb
        0180|拉力器低位坐姿划船|龙门架低位坐姿划船;绳索低位坐姿划船;龙门架拉背|cable low seated row;laliqidiweizuozihuachuan;llqdwzzhc;longmenjiadiweizuozihuachuan;lmjdwzzhc;shengsuodiweizuozihuachuan;ssdwzzhc;longmenjialabei;lmjlb
        0197|拉力器下拉（专业长杠）|龙门架下拉（专业长杠）;绳索下拉（专业长杠）;拉力器下拉;龙门架拉背|cable pulldown (pro lat bar);laliqixialazhuanyechanggang;llqxlzycg;longmenjiaxialazhuanyechanggang;lmjxlzycg;shengsuoxialazhuanyechanggang;ssxlzycg;laliqixiala;llqxl;longmenjialabei;lmjlb
        0198|拉力器下拉|龙门架下拉;绳索下拉;龙门架拉背|cable pulldown;laliqixiala;llqxl;longmenjiaxiala;lmjxl;shengsuoxiala;ssxl;longmenjialabei;lmjlb
        0205|拉力器后下拉|龙门架后下拉;绳索后下拉;龙门架拉背|cable rear pulldown;laliqihouxiala;llqhxl;longmenjiahouxiala;lmjhxl;shengsuohouxiala;sshxl;longmenjialabei;lmjlb
        0213|拉力器坐姿高位划船（V把）|龙门架坐姿高位划船（V把）;绳索坐姿高位划船（V把）;拉力器坐姿高位划船;龙门架拉背|cable seated high row (v-bar);laliqizuozigaoweihuachuanvba;llqzzgwhcvb;longmenjiazuozigaoweihuachuanvba;lmjzzgwhcvb;shengsuozuozigaoweihuachuanvba;sszzgwhcvb;laliqizuozigaoweihuachuan;llqzzgwhc;longmenjialabei;lmjlb
        0227|拉力器站姿飞鸟|龙门架站姿飞鸟;绳索站姿飞鸟|cable standing fly;laliqizhanzifeiniao;llqzzfn;longmenjiazhanzifeiniao;lmjzzfn;shengsuozhanzifeiniao;sszzfn
        0236|拉力器站姿转体划船（V把）|龙门架站姿转体划船（V把）;绳索站姿转体划船（V把）;拉力器站姿转体划船;龙门架拉背|cable standing twist row (v-bar);laliqizhanzizhuantihuachuanvba;llqzzzthcvb;longmenjiazhanzizhuantihuachuanvba;lmjzzzthcvb;shengsuozhanzizhuantihuachuanvba;sszzzthcvb;laliqizhanzizhuantihuachuan;llqzzzthc;longmenjialabei;lmjlb
        0239|拉力器直背坐姿划船|龙门架直背坐姿划船;绳索直背坐姿划船;龙门架拉背|cable straight back seated row;laliqizhibeizuozihuachuan;llqzbzzhc;longmenjiazhibeizuozihuachuan;lmjzbzzhc;shengsuozhibeizuozihuachuan;sszbzzhc;longmenjialabei;lmjlb
        0240|拉力器仰卧反向飞鸟|龙门架仰卧反向飞鸟;绳索仰卧反向飞鸟|cable supine reverse fly;laliqiyangwofanxiangfeiniao;llqywfxfn;longmenjiayangwofanxiangfeiniao;lmjywfxfn;shengsuoyangwofanxiangfeiniao;ssywfxfn
        0248|曲杆杠铃卧姿划船|EZ杠杠铃卧姿划船|cambered bar lying row;quganganglingwozihuachuan;qgglwzhc;ezgangganglingwozihuachuan;ezgglwzhc
        0458|杠铃地面飞鸟||floor fly (with barbell);ganglingdimianfeiniao;gldmfn
        0574|杠杆俯身划船||lever bent over row;gangganfushenhuachuan;ggfshc
        0589|杠杆单臂俯身划船|杠杆单手俯身划船|lever one arm bent over row;ganggandanbifushenhuachuan;ggdbfshc;ganggandanshoufushenhuachuan;ggdsfshc
        0786|深蹲挺举||squat jerk;shenduntingju;sdtj
        1256|杠铃反握下斜卧推|杠铃反握下斜推胸|barbell reverse grip decline bench press;ganglingfanwoxiaxiewotui;glfwxxwt;ganglingfanwoxiaxietuixiong;glfwxxtx
        1257|杠铃反握上斜卧推|杠铃反握上斜推胸|barbell reverse grip incline bench press;ganglingfanwoshangxiewotui;glfwsxwt;ganglingfanwoshangxietuixiong;glfwsxtx
        1258|杠铃宽握反握卧推|杠铃宽握反握推胸|barbell wide reverse grip bench press;ganglingkuanwofanwowotui;glkwfwwt;ganglingkuanwofanwotuixiong;glkwfwtx
        1260|拉力器下斜单臂卧推|龙门架下斜单臂卧推;绳索下斜单臂卧推;拉力器下斜单手卧推;拉力器下斜单臂推胸|cable decline one arm press;laliqixiaxiedanbiwotui;llqxxdbwt;longmenjiaxiaxiedanbiwotui;lmjxxdbwt;shengsuoxiaxiedanbiwotui;ssxxdbwt;laliqixiaxiedanshouwotui;llqxxdswt;laliqixiaxiedanbituixiong;llqxxdbtx
        1262|拉力器单臂下斜胸飞鸟|龙门架单臂下斜胸飞鸟;绳索单臂下斜胸飞鸟;拉力器单手下斜胸飞鸟|cable one arm decline chest fly;laliqidanbixiaxiexiongfeiniao;llqdbxxxfn;longmenjiadanbixiaxiexiongfeiniao;lmjdbxxxfn;shengsuodanbixiaxiexiongfeiniao;ssdbxxxfn;laliqidanshouxiaxiexiongfeiniao;llqdsxxxfn
        1269|拉力器站姿直立交叉夹胸|龙门架站姿直立交叉夹胸;绳索站姿直立交叉夹胸|cable standing up straight crossovers;laliqizhanzizhilijiaochajiaxiong;llqzzzljcjx;longmenjiazhanzizhilijiaochajiaxiong;lmjzzzljcjx;shengsuozhanzizhilijiaochajiaxiong;sszzzljcjx
        1270|拉力器上胸交叉夹胸|龙门架上胸交叉夹胸;绳索上胸交叉夹胸|cable upper chest crossovers;laliqishangxiongjiaochajiaxiong;llqsxjcjx;longmenjiashangxiongjiaochajiaxiong;lmjsxjcjx;shengsuoshangxiongjiaochajiaxiong;sssxjcjx
        1319|拉力器掌心旋转划船|龙门架掌心旋转划船;绳索掌心旋转划船;龙门架拉背|cable palm rotational row;laliqizhangxinxuanzhuanhuachuan;llqzxxzhc;longmenjiazhangxinxuanzhuanhuachuan;lmjzxxzhc;shengsuozhangxinxuanzhuanhuachuan;sszxxzhc;longmenjialabei;lmjlb
        1320|拉力器绳索交叉坐姿划船|龙门架绳索交叉坐姿划船;绳索绳索交叉坐姿划船;拉力器龙门架交叉坐姿划船;龙门架拉背|cable rope crossover seated row;laliqishengsuojiaochazuozihuachuan;llqssjczzhc;longmenjiashengsuojiaochazuozihuachuan;lmjssjczzhc;shengsuoshengsuojiaochazuozihuachuan;ssssjczzhc;laliqilongmenjiajiaochazuozihuachuan;llqlmjjczzhc;longmenjialabei;lmjlb
        1321|拉力器绳索高位坐姿划船|龙门架绳索高位坐姿划船;绳索绳索高位坐姿划船;拉力器龙门架高位坐姿划船;龙门架拉背|cable rope elevated seated row;laliqishengsuogaoweizuozihuachuan;llqssgwzzhc;longmenjiashengsuogaoweizuozihuachuan;lmjssgwzzhc;shengsuoshengsuogaoweizuozihuachuan;ssssgwzzhc;laliqilongmenjiagaoweizuozihuachuan;llqlmjgwzzhc;longmenjialabei;lmjlb
        1322|拉力器绳索上斜卧推式划船|龙门架绳索上斜卧推式划船;绳索绳索上斜卧推式划船;拉力器龙门架上斜卧推式划船;拉力器绳索上斜推胸式划船;龙门架拉背|cable rope extension incline bench row;laliqishengsuoshangxiewotuishihuachuan;llqsssxwtshc;longmenjiashengsuoshangxiewotuishihuachuan;lmjsssxwtshc;shengsuoshengsuoshangxiewotuishihuachuan;sssssxwtshc;laliqilongmenjiashangxiewotuishihuachuan;llqlmjsxwtshc;laliqishengsuoshangxietuixiongshihuachuan;llqsssxtxshc;longmenjialabei;lmjlb
        1324|拉力器高位划船|龙门架高位划船;绳索高位划船;龙门架拉背|cable upper row;laliqigaoweihuachuan;llqgwhc;longmenjiagaoweihuachuan;lmjgwhc;shengsuogaoweihuachuan;ssgwhc;longmenjialabei;lmjlb
        1325|拉力器宽握颈后下拉|龙门架宽握颈后下拉;绳索宽握颈后下拉;龙门架拉背|cable wide grip rear pulldown behind neck;laliqikuanwojinghouxiala;llqkwjhxl;longmenjiakuanwojinghouxiala;lmjkwjhxl;shengsuokuanwojinghouxiala;sskwjhxl;longmenjialabei;lmjlb
        1370|杠铃站姿地面提踵||barbell floor calf raise;ganglingzhanzidimiantizhong;glzzdmtz
        1371|杠铃坐姿提踵||barbell seated calf raise;ganglingzuozitizhong;glzztz
        1420|跪姿跳箱深蹲||kneeling jump squat;guizitiaoxiangshendun;gztxsd
        1545|杠铃泽奇深蹲||barbell full zercher squat;ganglingzeqishendun;glzqsd
        2330|拉力器全幅度高位下拉|龙门架全幅度高位下拉;绳索全幅度高位下拉;拉力器全幅度拉背;龙门架拉背|cable lat pulldown full range of motion;laliqiquanfudugaoweixiala;llqqfdgwxl;longmenjiaquanfudugaoweixiala;lmjqfdgwxl;shengsuoquanfudugaoweixiala;ssqfdgwxl;laliqiquanfudulabei;llqqfdlb;longmenjialabei;lmjlb
        2798|杠铃深蹲跳接后撤箭步蹲|杠铃深蹲跳接后撤弓步蹲|barbell squat jump step rear lunge;ganglingshenduntiaojiehouchejianbudun;glsdtjhcjbd;ganglingshenduntiaojiehouchegongbudun;glsdtjhcgbd
        3194|科学怪人深蹲||frankenstein squat;kexueguairenshendun;kxgrsd
        3235|拉力器辅助反向腿弯举|龙门架辅助反向腿弯举;绳索辅助反向腿弯举|cable assisted inverse leg curl;laliqifuzhufanxiangtuiwanju;llqfzfxtwj;longmenjiafuzhufanxiangtuiwanju;lmjfzfxtwj;shengsuofuzhufanxiangtuiwanju;ssfzfxtwj
        0572|固定器械辅助引体向上|器械辅助引体向上|lever assisted chin-up;gudingqixiefuzhuyintixiangshang;gdqxfzytxs;qixiefuzhuyintixiangshang;qxfzytxs
        0576|固定器械卧推|器械卧推;固定器械推胸|lever chest press;gudingqixiewotui;gdqxwt;qixiewotui;qxwt;gudingqixietuixiong;gdqxtx
        0580|固定器械免握耸肩|器械免握耸肩|lever gripless shrug;gudingqixiemianwosongjian;gdqxmwsj;qixiemianwosongjian;qxmwsj
        0587|固定器械肩推|固定器械推肩;器械肩推|lever military press;gudingqixiejiantui;gdqxjt;gudingqixietuijian;gdqxtj;qixiejiantui;qxjt
        0673|反握固定器械高位下拉|反握器械高位下拉;反握固定器械拉背|reverse grip machine lat pulldown;fanwogudingqixiegaoweixiala;fwgdqxgwxl;fanwoqixiegaoweixiala;fwqxgwxl;fanwogudingqixielabei;fwgdqxlb
        1349|固定器械反向T杠划船|器械反向T杠划船|lever reverse t-bar row;gudingqixiefanxiangtganghuachuan;gdqxfxtghc;qixiefanxiangtganghuachuan;qxfxtghc
        1385|固定器械腿举机坐姿提踵|固定器械倒蹬机坐姿提踵;器械腿举机坐姿提踵|lever seated squat calf raise on leg press machine;gudingqixietuijujizuozitizhong;gdqxtjjzztz;gudingqixiedaodengjizuozitizhong;gdqxddjzztz;qixietuijujizuozitizhong;qxtjjzztz
        1432|助力站姿引体向上（固定器械）|助力站姿引体向上（器械）;助力站姿引体向上|assisted standing pull-up;zhulizhanziyintixiangshanggudingqixie;zlzzytxsgdqx;zhulizhanziyintixiangshangqixie;zlzzytxsqx;zhulizhanziyintixiangshang;zlzzytxs
        2287|固定器械交替腿举|固定器械交替倒蹬;器械交替腿举|lever alternate leg press;gudingqixiejiaotituiju;gdqxjttj;gudingqixiejiaotidaodeng;gdqxjtdd;qixiejiaotituiju;qxjttj
        2315|固定器械旋转提踵|器械旋转提踵|lever rotary calf;gudingqixiexuanzhuantizhong;gdqxxztz;qixiexuanzhuantizhong;qxxztz
        0746|史密斯机背后耸肩||smith back shrug;shimisijibeihousongjian;smsjbhsj
        0760|史密斯机腿举|史密斯机倒蹬|smith leg press;shimisijituiju;smsjtj;shimisijidaodeng;smsjdd
        0766|史密斯机肩推|史密斯机推肩|smith shoulder press;shimisijijiantui;smsjjt;shimisijituijian;smsjtj
        0769|史密斯机冲刺弓步||smith sprint lunge;shimisijichongcigongbu;smsjccgb
        1308|史密斯机宽握卧推|史密斯机宽握推胸|smith wide grip bench press;shimisijikuanwowotui;smsjkwwt;shimisijikuanwotuixiong;smsjkwtx
        1309|史密斯机宽握下斜卧推|史密斯机宽握下斜推胸|smith wide grip decline bench press;shimisijikuanwoxiaxiewotui;smsjkwxxwt;shimisijikuanwoxiaxietuixiong;smsjkwxxtx
        1394|史密斯机反向提踵||smith reverse calf raises;shimisijifanxiangtizhong;smsjfxtz
        1395|史密斯机坐姿单腿提踵||smith seated one leg calf raise;shimisijizuozidantuitizhong;smsjzzdttz
        1626|史密斯机反向下斜窄距卧推|史密斯机反向下斜窄距推胸|smith machine reverse decline close grip bench press;shimisijifanxiangxiaxiezhaijuwotui;smsjfxxxzjwt;shimisijifanxiangxiaxiezhaijutuixiong;smsjfxxxzjtx
        0258|时钟俯卧撑||clock push-up;shizhongfuwocheng;szfwc
        0456|屈膝举腿仰卧起坐||flexion leg sit up (bent knee);quxijutuiyangwoqizuo;qxjtywqz
        0457|直臂举腿仰卧起坐||flexion leg sit up (straight arm);zhibijutuiyangwoqizuo;zbjtywqz
        0466|吉龙达胸骨引体||gironda sternum chin;jilongdaxiongguyinti;jldxgyt
        0467|大猩猩引体||gorilla chin;daxingxingyinti;dxxyt
        0469|腹股沟卷腹||groin crunch;fugugoujuanfu;fggjf
        0472|悬垂举腿|单杠举腿;吊杠举腿;练下腹|hanging leg raise;xuanchuijutui;xcjt;dangangjutui;dgjt;diaogangjutui;lianxiafu;lxf
        0492|上斜俯卧撑深度跳||incline push up depth jump;shangxiefuwochengshendutiao;sxfwcsdt
        0494|上斜反握俯卧撑||incline reverse grip push-up;shangxiefanwofuwocheng;sxfwfwc
        0558|摆浪引体上拉||kipping muscle up;bailangyintishangla;blytsl
        0627|正反握引体向上||mixed grip chin-up;zhengfanwoyintixiangshang;zfwytxs
        0638|单臂引体向上|单手引体向上|one arm chin-up;danbiyintixiangshang;dbytxs;danshouyintixiangshang;dsytxs
        0642|外侧踢腿俯卧撑||outside leg kick push-up;waicetituifuwocheng;wcttfwc
        0661|俯卧撑内侧踢腿||push-up inside leg kick;fuwochengneicetitui;fwcnctt
        0666|单臂抬高俯卧撑|单手抬高俯卧撑|raise single arm push-up;danbitaigaofuwocheng;dbtgfwc;danshoutaigaofuwocheng;dstgfwc
        0670|后引体向上||rear pull-up;houyintixiangshang;hytxs
        0674|反握引体向上||reverse grip pull-up;fanwoyintixiangshang;fwytxs
        0678|Rocky引体下拉||rocky pull-up pulldown;rockyyintixiala;rockyytxl
        0697|自辅助反向腿弯举||self assisted inverse leg curl;zifuzhufanxiangtuiwanju;zfzfxtwj
        0720|左右引体||side-to-side chin;zuoyouyinti;zyyt
        0725|单臂俯卧撑|单手俯卧撑|single arm push-up;danbifuwocheng;dbfwc;danshoufuwocheng;dsfwc
        0778|蜘蛛爬俯卧撑||spider crawl push up;zhizhupafuwocheng;zzpfwc
        0803|超人俯卧撑||superman push-up;chaorenfuwocheng;crfwc
        1355|单臂贴墙划船|单手贴墙划船|one arm against wall;danbitieqianghuachuan;dbtqhc;danshoutieqianghuachuan;dstqhc
        1367|宽距后仰引体向上||wide grip rear pull-up;kuanjuhouyangyintixiangshang;kjhyytxs
        1386|单腿驴式提踵||one leg donkey calf raise;dantuilvshitizhong;dtlstz
        1430|双杠臂屈伸（综合训练架）|双杠撑（综合训练架）;双杠臂屈伸|chest dip (on dip-pull-up cage);shuanggangbiqushenzonghexunlianjia;sgbqszhxlj;shuanggangchengzonghexunlianjia;sgczhxlj;shuanggangbiqushen;sgbqs
        1685|深蹲上举过头||squat to overhead reach;shendunshangjuguotou;sdsjgt
        1686|深蹲上举过头加转体||squat to overhead reach with twist;shendunshangjuguotoujiazhuanti;sdsjgtjzt
        1766|自辅助反向腿弯举||self assisted inverse leg curl;zifuzhufanxiangtuiwanju;zfzfxtwj
        1772|肘部抬起反向俯卧撑||elbow lift - reverse push-up;zhoubutaiqifanxiangfuwocheng;zbtqfxfwc
        2298|反向划船（凳上）|反向划船|inverted row on bench;fanxianghuachuandengshang;fxhcds;fanxianghuachuan;fxhc
        2462|直杆双杠臂屈伸|直杆双杠撑|chest dip on straight bar;zhiganshuanggangbiqushen;zgsgbqs;zhiganshuanggangcheng;zgsgc
        3012|肩胛臂屈伸||scapula dips;jianjiabiqushen;jjbqs
        3019|凳上引体向上||bench pull-ups;dengshangyintixiangshang;dsytxs
        3156|徒手站姿窄距单臂划船|徒手站姿窄距单手划船|bodyweight standing close-grip one arm row;tushouzhanzizhaijudanbihuachuan;tszzzjdbhc;tushouzhanzizhaijudanshouhuachuan;tszzzjdshc
        3158|徒手站姿窄距划船||bodyweight standing close-grip row;tushouzhanzizhaijuhuachuan;tszzzjhc
        3162|徒手站姿单臂划船|徒手站姿单手划船|bodyweight standing one arm row;tushouzhanzidanbihuachuan;tszzdbhc;tushouzhanzidanshouhuachuan;tszzdshc
        3166|徒手站姿划船||bodyweight standing row;tushouzhanzihuachuan;tszzhc
        3168|徒手蹲姿划船||bodyweight squatting row;tushoudunzihuachuan;tsdzhc
        3288|韩式臂屈伸||korean dips;hanshibiqushen;hsbqs
        3293|引体向上（射手式）|引体向上|archer pull up;yintixiangshangsheshoushi;ytxssss;yintixiangshang;ytxs
        3327|全水平支撑俯卧撑||full planche push-up;quanshuipingzhichengfuwocheng;qspzcfwc
        3418|L形引体向上||l-pull-up;lxingyintixiangshang;lxytxs
        3543|徒手深蹲跳下||bodyweight drop jump squat;tushoushenduntiaoxia;tssdtx
        3662|折刀式接眼镜蛇式俯卧撑||pike-to-cobra push-up;zhedaoshijieyanjingsheshifuwocheng;zdsjyjssfwc
        3785|上斜俯卧撑（箱上）|上斜俯卧撑|incline push-up (on box);shangxiefuwochengxiangshang;sxfwcxs;shangxiefuwocheng;sxfwc
        0545|壶铃爆发俯卧撑||kettlebell plyo push-up;hulingbaofafuwocheng;hlbffwc
        0742|前倾角度雪橇提踵||sled forward angled calf raise;qianqingjiaoduxueqiaotizhong;qqjdxqtz
        1344|曲杆反握俯身划船|EZ杠反握俯身划船|ez bar reverse grip bent over row;quganfanwofushenhuachuan;qgfwfshc;ezgangfanwofushenhuachuan;ezgfwfshc
        1391|雪橇机腿举位提踵|雪橇机倒蹬位提踵|sled calf press on leg press;xueqiaojituijuweitizhong;xqjtjwtz;xueqiaojidaodengweitizhong;xqjddwtz
        2364|助力跪姿宽距胸推（双杠臂屈伸，固定器械）|助力跪姿宽距胸推（双杠臂屈伸，器械）;助力跪姿宽距胸推（双杠撑，固定器械）;助力跪姿宽距胸推|assisted wide-grip chest dip (kneeling);zhuliguizikuanjuxiongtuishuanggangbiqushengudingqixie;zlgzkjxtsgbqsgdqx;zhuliguizikuanjuxiongtuishuanggangbiqushenqixie;zlgzkjxtsgbqsqx;zhuliguizikuanjuxiongtuishuanggangchenggudingqixie;zlgzkjxtsgcgdqx;zhuliguizikuanjuxiongtui;zlgzkjxt
        0851|负重西斯深蹲||weighted sissy squat;fuzhongxisishendun;fzxssd
        1310|负重释手俯卧撑||weighted drop push up;fuzhongshishoufuwocheng;fzssfwc
        2987|负重窄握引体向上（臂屈伸架）|负重窄握引体向上|weighted close grip chin-up on dip cage;fuzhongzhaiwoyintixiangshangbiqushenjia;fzzwytxsbqsj;fuzhongzhaiwoyintixiangshang;fzzwytxs
        3290|负重单臂引体向上|负重单手引体向上|weighted one hand pull up;fuzhongdanbiyintixiangshang;fzdbytxs;fuzhongdanshouyintixiangshang;fzdsytxs
        3313|负重直杆臂屈伸||weighted straight bar dip;fuzhongzhiganbiqushen;fzzgbqs
        0286|哑铃交替侧推||dumbbell alternate side press;yalingjiaoticetui;yljtct
        0288|哑铃绕头上拉||dumbbell around pullover;yalingraotoushangla;ylrtsl
        0290|哑铃坐姿推举|哑铃坐姿推肩|dumbbell bench seated press;yalingzuozituiju;ylzztj;yalingzuozituijian
        0325|哑铃上斜上举||dumbbell incline raise;yalingshangxieshangju;ylsxsj
        0328|哑铃上斜肩上举||dumbbell incline shoulder raise;yalingshangxiejianshangju;ylsxjsj
        0332|哑铃十字举||dumbbell iron cross;yalingshiziju;ylszj
        0341|哑铃卧姿单臂后束平举|哑铃卧姿单手后束平举|dumbbell lying one arm deltoid rear;yalingwozidanbihoushupingju;ylwzdbhspj;yalingwozidanshouhoushupingju;ylwzdshspj
        0376|哑铃抬举||dumbbell raise;yalingtaiju;yltj
        0408|哑铃侧卧单手上举||dumbbell side lying one hand raise;yalingcewodanshoushangju;ylcwdssj
        0415|站姿哑铃交替平举||dumbbell standing alternate raise;zhanziyalingjiaotipingju;zzyljtpj
        0424|站姿哑铃单臂掌心向内推举|站姿哑铃单臂掌心向内推肩;站姿哑铃单手掌心向内推举|dumbbell standing one arm palm in press;zhanziyalingdanbizhangxinxiangneituiju;zzyldbzxxntj;zhanziyalingdanbizhangxinxiangneituijian;zhanziyalingdanshouzhangxinxiangneituiju;zzyldszxxntj
        0433|哑铃直臂上拉||dumbbell straight arm pullover;yalingzhibishangla;ylzbsl
        0438|哑铃W推举|哑铃W推肩|dumbbell w-press;yalingwtuiju;ylwtj;yalingwtuijian
        0977|弹力带前侧平举|弹力带前飞肩|band front lateral raise;tanlidaiqiancepingju;tldqcpj;tanlidaiqianfeijian;tldqfj
        0987|弹力带单臂单腿分腿蹲|弹力带单手单腿分腿蹲;弹力带单臂单腿保加利亚|band one arm single leg split squat;tanlidaidanbidantuifentuidun;tlddbdtftd;tanlidaidanshoudantuifentuidun;tlddsdtftd;tanlidaidanbidantuibaojialiya;tlddbdtbjly
        1010|弹力带直腿硬拉||band straight leg deadlift;tanlidaizhituiyingla;tldztyl
        1013|弹力带反手下拉||band underhand pulldown;tanlidaifanshouxiala;tldfsxl
        1018|弹力带耸肩||band shrug;tanlidaisongjian;tldsj
        1287|哑铃单臂下斜胸推|哑铃单手下斜胸推|dumbbell one arm decline chest press;yalingdanbixiaxiexiongtui;yldbxxxt;yalingdanshouxiaxiexiongtui;yldsxxxt
        1289|哑铃单臂上斜胸推|哑铃单手上斜胸推|dumbbell one arm incline chest press;yalingdanbishangxiexiongtui;yldbsxxt;yalingdanshoushangxiexiongtui;yldssxxt
        1622|哑铃单臂反握推举|哑铃单臂反握推肩;哑铃单手反握推举|dumbbell one arm reverse grip press;yalingdanbifanwotuiju;yldbfwtj;yalingdanbifanwotuijian;yalingdanshoufanwotuiju;yldsfwtj
        2143|站姿哑铃绕环||dumbbell standing around world;zhanziyalingraohuan;zzylrh
        2292|哑铃肩后束平举||dumbbell rear delt raise;yalingjianhoushupingju;yljhspj
        2397|哑铃斯科特推举|哑铃斯科特推肩|dumbbell scott press;yalingsiketetuiju;ylskttj;yalingsiketetuijian
        2470|哑铃卧姿地面肩后束平举||dumbbell lying on floor rear delt raise;yalingwozidimianjianhoushupingju;ylwzdmjhspj
        3542|哑铃上斜T字平举||dumbbell incline t-raise;yalingshangxietzipingju;ylsxtzpj
        0028|杠铃高翻推举|杠铃高翻推肩|barbell clean and press;ganglinggaofantuiju;glgftj;ganglinggaofantuijian
        0036|杠铃下斜宽距推举|杠铃下斜宽距推肩|barbell decline wide-grip press;ganglingxiaxiekuanjutuiju;glxxkjtj;ganglingxiaxiekuanjutuijian
        0067|杠铃单臂抓举|杠铃单手抓举|barbell one arm snatch;ganglingdanbizhuaju;gldbzj;ganglingdanshouzhuaju;gldszj
        0071|杠铃负重仰卧起坐||barbell press sit-up;ganglingfuzhongyangwoqizuo;glfzywqz
        0075|杠铃肩后束平举||barbell rear delt raise;ganglingjianhoushupingju;gljhspj
        0083|杠铃凳上滚轮健腹||barbell rollerout from bench;ganglingdengshanggunlunjianfu;gldsgljf
        0086|杠铃坐姿颈后推举|杠铃坐姿颈后推肩|barbell seated behind head military press;ganglingzuozijinghoutuiju;glzzjhtj;ganglingzuozijinghoutuijian
        0087|杠铃坐姿布拉德福德推举|杠铃坐姿布拉德福德推肩|barbell seated bradford rocky press;ganglingzuozibuladefudetuiju;glzzbldfdtj;ganglingzuozibuladefudetuijian
        0100|杠铃滑雪式摆举||barbell skier;ganglinghuaxueshibaiju;glhxsbj
        0103|杠铃站姿健腹轮滚动||barbell standing ab rollerout;ganglingzhanzijianfulungundong;glzzjflgd
        0105|杠铃站姿布拉德福德推举|杠铃站姿布拉德福德推肩|barbell standing bradford press;ganglingzhanzibuladefudetuiju;glzzbldfdtj;ganglingzhanzibuladefudetuijian
        0112|杠铃站姿转体||barbell standing twist;ganglingzhanzizhuanti;glzzzt
        0155|拉力器交叉变式|龙门架交叉变式;绳索交叉变式|cable cross-over variation;laliqijiaochabianshi;llqjcbs;longmenjiajiaochabianshi;lmjjcbs;shengsuojiaochabianshi;ssjcbs
        0174|拉力器柔道翻|龙门架柔道翻;绳索柔道翻|cable judo flip;laliqiroudaofan;llqrdf;longmenjiaroudaofan;lmjrdf;shengsuoroudaofan;ssrdf
        0191|拉力器单臂侧向俯身平举|龙门架单臂侧向俯身平举;绳索单臂侧向俯身平举;拉力器单手侧向俯身平举|cable one arm lateral bent-over;laliqidanbicexiangfushenpingju;llqdbcxfspj;longmenjiadanbicexiangfushenpingju;lmjdbcxfspj;shengsuodanbicexiangfushenpingju;ssdbcxfspj;laliqidanshoucexiangfushenpingju;llqdscxfspj
        0648|高翻||power clean;gaofan;gf
        0776|抓举拉||snatch pull;zhuajula;zjl
        0788|站姿颈后推举|站姿颈后推肩|standing behind neck press;zhanzijinghoutuiju;zzjhtj;zhanzijinghoutuijian
        1255|杠铃下斜上拉||barbell decline pullover;ganglingxiaxieshangla;glxxsl
        1457|杠铃站姿宽握军事推举|杠铃站姿宽握军事推肩|barbell standing wide military press;ganglingzhanzikuanwojunshituiju;glzzkwjstj;ganglingzhanzikuanwojunshituijian
        0309|哑铃前平举 v. 2||dumbbell front raise v. 2;yalingqianpingjuv2;ylqpjv2
        0360|哑铃单臂肩推 V. 2|哑铃单臂推肩 V. 2;哑铃单手肩推 V. 2|dumbbell one arm shoulder press v. 2;yalingdanbijiantuiv2;yldbjtv2;yalingdanbituijianv2;yldbtjv2;yalingdanshoujiantuiv2;yldsjtv2
        0395|坐姿哑铃侧平举 v. 2|坐姿哑铃飞肩 v. 2|dumbbell seated lateral raise v. 2;zuoziyalingcepingjuv2;zzylcpjv2;zuoziyalingfeijianv2;zzylfjv2
        0798|动感单车走||stationary bike walk;donggandanchezou;dgdcz
        1301|固定器械内侧胸推|器械内侧胸推|machine inner chest press;gudingqixieneicexiongtui;gdqxncxt;qixieneicexiongtui;qxncxt
        2289|固定器械小腿推举|固定器械小腿推肩;器械小腿推举|lever calf press;gudingqixiexiaotuituiju;gdqxxttj;gudingqixiexiaotuituijian;qixiexiaotuituiju;qxxttj
        2331|健身车椭圆机|椭圆机;太空漫步机;椭圆仪|cycle cross trainer;jianshenchetuoyuanji;jsctyj;tuoyuanji;tyj;taikongmanbuji;tkmbj;tuoyuanyi;tyy
        2335|固定器械坐姿小腿推举|固定器械坐姿小腿推肩;器械坐姿小腿推举|lever seated calf press;gudingqixiezuozixiaotuituiju;gdqxzzxttj;gudingqixiezuozixiaotuituijian;qixiezuozixiaotuituiju;qxzzxttj
        3758|固定器械站姿胸推|器械站姿胸推|lever standing chest press;gudingqixiezhanzixiongtui;gdqxzzxt;qixiezhanzixiongtui;qxzzxt
        0097|杠铃侧分腿蹲 v. 2|杠铃侧保加利亚 v. 2|barbell side split squat v. 2;ganglingcefentuidunv2;glcftdv2;ganglingcebaojialiyav2;glcbjlyv2
        0170|拉力器上斜飞鸟（健身球上）|龙门架上斜飞鸟（健身球上）;绳索上斜飞鸟（健身球上）;拉力器上斜飞鸟|cable incline fly (on stability ball);laliqishangxiefeiniaojianshenqiushang;llqsxfnjsqs;longmenjiashangxiefeiniaojianshenqiushang;lmjsxfnjsqs;shengsuoshangxiefeiniaojianshenqiushang;sssxfnjsqs;laliqishangxiefeiniao;llqsxfn
        0655|俯卧撑（瑜伽球）|俯卧撑|push-up (on stability ball);fuwochengyujiaqiu;fwcyjq;fuwocheng;fwc
        2297|瑞士球卷腹（全范围双手抱头）|瑞士球卷腹|stability ball crunch (full range hands behind head);ruishiqiujuanfuquanfanweishuangshoubaotou;rsqjfqfwssbt;ruishiqiujuanfu;rsqjf
        2810|杠铃分腿蹲 v. 2|杠铃保加利亚 v. 2|barbell split squat v. 2;ganglingfentuidunv2;glftdv2;ganglingbaojialiyav2;glbjlyv2
        0020|平衡板||balance board;pinghengban;phb
        0138|倒立支撑||bottoms-up;daolizhicheng;dlzc
        0473|悬垂屈体||hanging pike;xuanchuiquti;xcqt
        0484|屈膝抬髋||hip raise (bent knee);quxitaikuan;qxtk
        0508|Janda仰卧起坐||janda sit-up;jandayangwoqizuo;jandaywqz
        0555|踢腿坐姿收腹||kick out sit;tituizuozishoufu;ttzzsf
        0709|侧髋（双杠上）|侧髋|side hip (on parallel bars);cekuanshuanggangshang;cksgs;cekuan;ck
        0870|仰卧抬臀||butt-ups;yangwotaitun;ywtt
        1473|向后跳||backward jump;xianghoutiao;xht
        1775|侧支撑髋内收||side plank hip adduction;cezhichengkuanneishou;czckns
        2312|卧姿肘触膝||lying elbow to knee;wozizhouchuxi;wzzcx
        2466|桥式登山者（交叉）|桥式登山者|bridge - mountain climber (cross body);qiaoshidengshanzhejiaocha;qsdszjc;qiaoshidengshanzhe;qsdsz
        3201|四分之一仰卧起坐||quarter sit-up;sifenzhiyiyangwoqizuo;sfzyywqz
        3296|前水平||front lever;qianshuiping;qsp
        3298|分腿水平支撑||straddle planche;fentuishuipingzhicheng;ftspzc
        3299|全水平支撑||full planche;quanshuipingzhicheng;qspzc
        3300|前倾俄式挺身||lean planche;qianqingeshitingshen;qqests
        3301|蛙式水平支撑||frog planche;washishuipingzhicheng;wsspzc
        3303|人体旗帜||flag;rentiqizhi;rtqz
        3314|分腿马耳他||straddle maltese;fentuimaerta;ftmet
        3315|全十字支撑||full maltese;quanshizizhicheng;qszzc
        3318|摆荡360||swing 360;baidang360;bd360
        3419|地面L支撑||l-sit on floor;dimianlzhicheng;dmlzc
        3420|地面V字支撑||v-sit on floor;dimianvzizhicheng;dmvzzc
        3533|股四头肌训练||quads;gusitoujixunlian;gstjxl
        3637|健腹轮跑||wheel run;jianfulunpao;jflp
        3665|高位平板支撑||power point plank;gaoweipingbanzhicheng;gwpbzc
        0517|壶铃进阶风车||kettlebell advanced windmill;hulingjinjiefengche;hljjfc
        0524|壶铃屈体推举|壶铃屈体推肩|kettlebell bent press;hulingqutituiju;hlqttj;hulingqutituijian
        0530|壶铃双臂风车||kettlebell double windmill;hulingshuangbifengche;hlsbfc
        0535|壶铃悬垂翻||kettlebell hang clean;hulingxuanchuifan;hlxcf
        1564|中级髋屈肌与股四头肌拉伸||intermediate hip flexor and quad stretch;zhongjikuanqujiyugusitoujilashen;zjkqjygstjls
        1742|哑铃单腿支撑俯身臂屈伸||dumbbell tricep kickback with stork stance;yalingdantuizhichengfushenbiqushen;yldtzcfsbqs
        1743|哑铃转腕卧推|哑铃转腕推胸|dumbbell twisting bench press;yalingzhuanwanwotui;ylzwwt;yalingzhuanwantuixiong;ylzwtx
        2189|哑铃坐姿臂屈伸||dumbbells seated triceps extension;yalingzuozibiqushen;ylzzbqs
        2293|哑铃站姿佐特曼牧师弯举||dumbbell standing zottman preacher curl;yalingzhanzizuotemanmushiwanju;ylzzztmmswj
        2294|哑铃佐特曼牧师弯举||dumbbell zottman preacher curl;yalingzuotemanmushiwanju;ylztmmswj
        2401|哑铃弯举（带臂托）|哑铃弯举|dumbbell biceps curl (with arm blaster);yalingwanjudaibituo;ylwjdbt;yalingwanju;ylwj
        3117|弹力带窄握高位下拉|弹力绳窄距下拉;窄握弹力带拉背;固定式窄握下拉;弹力带固定背部窄距下拉;弹力绳窄握高位下拉|band fixed back close grip pulldown;tanlidaizhaiwogaoweixiala;tldzwgwxl;tanlishengzhaijuxiala;tlszjxl;zhaiwotanlidailabei;zwtldlb;gudingshizhaiwoxiala;gdszwxl;tanlidaigudingbeibuzhaijuxiala;tldgdbbzjxl;tanlishengzhaiwogaoweixiala;tlszwgwxl
        3116|弹力带反握高位下拉|反手弹力带下拉;弹力绳反握拉背;掌心向上弹力带下拉;弹力带固定背部反手下拉;弹力带反手高位下拉;弹力绳反握高位下拉|band fixed back underhand pulldown;tanlidaifanwogaoweixiala;tldfwgwxl;fanshoutanlidaixiala;fstldxl;tanlishengfanwolabei;tlsfwlb;zhangxinxiangshangtanlidaixiala;zxxstldxl;tanlidaigudingbeibufanshouxiala;tldgdbbfsxl;tanlidaifanshougaoweixiala;tldfsgwxl;tanlishengfanwogaoweixiala;tlsfwgwxl
        0034|下斜杠铃屈臂上拉|下斜曲臂上拉;下斜杠铃屈臂过顶拉;杠铃下斜屈臂上拉|barbell decline bent arm pullover;xiaxieganglingqubishangla;xxglqbsl;xiaxiequbishangla;xxqbsl;xiaxieganglingqubiguodingla;xxglqbgdl;ganglingxiaxiequbishangla;glxxqbsl
        0037|下斜杠铃宽握上拉|下斜宽距杠铃上拉;宽握下斜仰卧上拉;杠铃下斜宽距上拉|barbell decline wide-grip pullover;xiaxieganglingkuanwoshangla;xxglkwsl;xiaxiekuanjuganglingshangla;xxkjglsl;kuanwoxiaxieyangwoshangla;kwxxywsl;ganglingxiaxiekuanjushangla;glxxkjsl
        0022|杠铃仰卧上拉接卧推|杠铃上拉推胸;杠铃上拉加卧推;杠铃仰卧上拉接推举|barbell pullover to press;ganglingyangwoshanglajiewotui;glywsljwt;ganglingshanglatuixiong;glsltx;ganglingshanglajiawotui;glsljwt;ganglingyangwoshanglajietuiju;glywsljtj
        3297|后水平|后水平支撑;街健后水平;后水平静止;后水平定杠;backlever;街头健身后水平;后水平静力|back lever;houshuiping;hsp;houshuipingzhicheng;hspzc;jiejianhoushuiping;jjhsp;houshuipingjingzhi;hspjz;houshuipingdinggang;hspdg;backlever;jietoujianshenhoushuiping;jtjshsp;houshuipingjingli;hspjl
        1405|站姿胸背拉伸|交叉手臂拉背;扩胸拉背;胸背伸展;背部胸肌拉伸|back pec stretch;zhanzixiongbeilashen;zzxbls;jiaochashoubilabei;jcsblb;kuoxionglabei;kxlb;xiongbeishenzhan;xbsz;beibuxiongjilashen;bbxjls
        3167|毛巾深蹲划船|毛巾蹲姿划船;下蹲毛巾拉背;徒手蹲姿划船（用毛巾）;毛巾蹲起划船|bodyweight squatting row (with towel);maojinshendunhuachuan;mjsdhc;maojindunzihuachuan;mjdzhc;xiadunmaojinlabei;xdmjlb;tushoudunzihuachuanyongmaojin;tsdzhcymj;maojindunqihuachuan;mjdqhc
        3161|站姿单臂毛巾划船|单手毛巾站姿拉背;站立单侧毛巾划船;徒手站姿单臂划船（用毛巾）;站姿单手毛巾划船|bodyweight standing one arm row (with towel);zhanzidanbimaojinhuachuan;zzdbmjhc;danshoumaojinzhanzilabei;dsmjzzlb;zhanlidancemaojinhuachuan;zldcmjhc;tushouzhanzidanbihuachuanyongmaojin;tszzdbhcymj;zhanzidanshoumaojinhuachuan;zzdsmjhc
        3165|站姿毛巾划船|毛巾站姿拉背;双手毛巾划船;徒手站姿划船（用毛巾）|bodyweight standing row (with towel);zhanzimaojinhuachuan;zzmjhc;maojinzhanzilabei;mjzzlb;shuangshoumaojinhuachuan;ssmjhc;tushouzhanzihuachuanyongmaojin;tszzhcymj
        3292|站姿俯身起立|徒手早安式;徒手体前屈起身;升降式体前屈;升降式俯身|elevator;zhanzifushenqili;zzfsql;tushouzaoanshi;tszas;tushoutiqianquqishen;tstqqqs;shengjiangshitiqianqu;sjstqq;shengjiangshifushen;sjsfs
        3295|动态前水平|前水平起落;前水平拉起;前水平重复;前水平训练;frontlever;动态前水;前水平（重复练习）|front lever reps;dongtaiqianshuiping;dtqsp;qianshuipingqiluo;qspql;qianshuipinglaqi;qsplq;qianshuipingzhongfu;qspzf;qianshuipingxunlian;qspxl;frontlever;dongtaiqianshui;dtqs;qianshuipingzhongfulianxi;qspzflx
        0497|反向划船（变式）|澳式引体变式;斜身引体变式;水平引体变式;反式划船;反向划船 第2版|inverted row v. 2;fanxianghuachuanbianshi;fxhcbs;aoshiyintibianshi;asytbs;xieshenyintibianshi;xsytbs;shuipingyintibianshi;spytbs;fanshihuachuan;fshc;fanxianghuachuandi2ban;fxhcd2b
        1352|俯卧背伸|俯卧挺身;俯卧抬胸;徒手小燕飞;下背挺身;下背卷曲|lower back curl;fuwobeishen;fwbs;fuwotingshen;fwts;fuwotaixiong;fwtx;tushouxiaoyanfei;tsxyf;xiabeitingshen;xbts;xiabeijuanqu;xbjq
        0631|单杠双力臂|双力臂;暴力上杠;单杠上杠;肌肉上杠;街健双力臂;muscleup;大力上;暴力上;双力臂上杠|muscle up;dangangshuanglibi;dgslb;shuanglibi;slb;baolishanggang;blsg;dangangshanggang;dgsg;jiroushanggang;jrsg;jiejianshuanglibi;jjslb;muscleup;dalishang;dls;baolishang;bls;shuanglibishanggang;slbsg
        1401|竖杆双力臂|立杆双力臂;竖杠上杠;竖杆暴力上;双力臂（竖杆）|muscle-up (on vertical bar);shuganshuanglibi;sgslb;liganshuanglibi;lgslb;shugangshanggang;sgsg;shuganbaolishang;sgbls;shuanglibishugan;slbsg
        1773|单臂毛巾划船|单手毛巾划船;毛巾单侧拉背|one arm towel row;danbimaojinhuachuan;dbmjhc;danshoumaojinhuachuan;dsmjhc;maojindancelabei;mjdclb
        1763|与肩同宽正握引体向上|肩宽引体;正手肩宽引体;标准肩宽引体|shoulder grip pull-up;yujiantongkuanzhengwoyintixiangshang;yjtkzwytxs;jiankuanyinti;jkyt;zhengshoujiankuanyinti;zsjkyt;biaozhunjiankuanyinti;bzjkyt
        1358|侧卧背部拉伸|侧躺拉背;地面侧卧拉伸;侧卧地板拉伸|side lying floor stretch;cewobeibulashen;cwbbls;cetanglabei;ctlb;dimiancewolashen;dmcwls;cewodibanlashen;cwdbls
        3304|悬垂翻转|德式悬垂翻转;剥皮猫;猫翻身;肩绕环翻转;skinthecat;德式翻转;绕肩翻转;翻转身体（skin the cat）|skin the cat;xuanchuifanzhuan;xcfz;deshixuanchuifanzhuan;dsxcfz;bopimao;bpm;maofanshen;mfs;jianraohuanfanzhuan;jrhfz;skinthecat;deshifanzhuan;dsfz;raojianfanzhuan;rjfz;fanzhuanshentiskinthecat;fzstskinthecat
        1363|脊柱伸展|脊椎拉伸;脊柱舒展;拉伸脊背;脊柱拉伸|spine stretch;jizhushenzhan;jzsz;jichuilashen;jcls;jizhushuzhan;lashenjibei;lsjb;jizhulashen;jzls
        3669|站姿弓箭手拉背|站姿拉弓;射箭式拉背;站立弓手|standing archer;zhanzigongjianshoulabei;zzgjslb;zhanzilagong;zzlg;shejianshilabei;sjslb;zhanligongshou;zlgs
        1364|站姿骨盆前后倾|骨盆翻转;站立骨盆摆动;骨盆前倾后倾;站姿骨盆倾斜|standing pelvic tilt;zhanzigupenqianhouqing;zzgpqhq;gupenfanzhuan;gpfz;zhanligupenbaidong;zlgpbd;gupenqianqinghouqing;gpqqhq;zhanzigupenqingxie;zzgpqx
        3231|站姿体前屈触脚尖|双手摸脚尖;站立触趾;双手碰脚尖;双脚触趾（男）|two toe touch (male);zhanzitiqianquchujiaojian;zztqqcjj;shuangshoumojiaojian;ssmjj;zhanlichuzhi;zlcz;shuangshoupengjiaojian;sspjj;shuangjiaochuzhinan;sjczn
        0199|绳索直臂下压（直杆变式）|龙门架直臂下拉;直杆直臂压背;直臂下压直杆;直臂下拉变式;拉力器直臂下压 v.2;龙门架直臂下压（直杆变式）;拉力器直臂下压（直杆变式）|cable pushdown (straight arm) v. 2;shengsuozhibixiayazhiganbianshi;sszbxyzgbs;longmenjiazhibixiala;lmjzbxl;zhiganzhibiyabei;zgzbyb;zhibixiayazhigan;zbxyzg;zhibixialabianshi;zbxlbs;laliqizhibixiayav2;llqzbxyv2;longmenjiazhibixiayazhiganbianshi;lmjzbxyzgbs;laliqizhibixiayazhiganbianshi;llqzbxyzgbs
        2464|绳索皮划艇划船|皮划艇划船;划皮艇;龙门架划桨;绳索划桨式下拉;皮艇划船;皮划艇下拉;背阔肌划艇;拉力器皮划艇式划船（Thibaudeau）;龙门架皮划艇划船;拉力器皮划艇划船|cable thibaudeau kayak row;shengsuopihuatinghuachuan;ssphthc;pihuatinghuachuan;phthc;huapiting;hpt;longmenjiahuajiang;lmjhj;shengsuohuajiangshixiala;sshjsxl;pitinghuachuan;pthc;pihuatingxiala;phtxl;beikuojihuating;bkjht;laliqipihuatingshihuachuanthibaudeau;llqphtshcthibaudeau;longmenjiapihuatinghuachuan;lmjphthc;laliqipihuatinghuachuan;llqphthc
        0244|绳索转体拉背|龙门架转身划船;转体绳索划船;旋转拉背;拉力器转体拉背;龙门架转体拉背|cable twisting pull;shengsuozhuantilabei;ssztlb;longmenjiazhuanshenhuachuan;lmjzshc;zhuantishengsuohuachuan;ztsshc;xuanzhuanlabei;xzlb;laliqizhuantilabei;llqztlb;longmenjiazhuantilabei;lmjztlb
        0304|下斜哑铃耸肩（变式）|下斜凳耸肩;哑铃下斜练斜方;哑铃下斜耸肩 v. 2|dumbbell decline shrug v. 2;xiaxieyalingsongjianbianshi;xxylsjbs;xiaxiedengsongjian;xxdsj;yalingxiaxielianxiefang;ylxxlxf;yalingxiaxiesongjianv2;ylxxsjv2
        2327|反握哑铃俯身划船|掌心向前哑铃划船;反手哑铃划船;女式反握划船;哑铃反握划船（女）;反手哑铃俯身划船|dumbbell reverse grip row (female);fanwoyalingfushenhuachuan;fwylfshc;zhangxinxiangqianyalinghuachuan;zxxqylhc;fanshouyalinghuachuan;fsylhc;nvshifanwohuachuan;nsfwhc;yalingfanwohuachuannv;ylfwhcn;fanshouyalingfushenhuachuan;fsylfshc
        0548|壶铃相扑高拉|壶铃宽站距高拉;相扑壶铃提拉;壶铃相扑硬拉高拉|kettlebell sumo high pull;hulingxiangpugaola;hlxpgl;hulingkuanzhanjugaola;hlkzjgl;xiangpuhulingtila;xphltl;hulingxiangpuyinglagaola;hlxpylgl
        1439|器械免握耸肩（变式）|无握把耸肩;免抓握耸肩;器械练斜方肌;固定器械免握耸肩 第二版|lever gripless shrug v. 2;qixiemianwosongjianbianshi;qxmwsjbs;wuwobasongjian;wwbsj;mianzhuawosongjian;mzwsj;qixielianxiefangji;qxlxfj;gudingqixiemianwosongjiandierban;gdqxmwsjdeb
        2207|滚轮侧向背阔肌拉伸|侧向滚轮拉背;滚轮侧屈拉伸;背阔肌侧拉|roller side lat stretch;gunluncexiangbeikuojilashen;glcxbkjls;cexianggunlunlabei;cxgllb;gunluncequlashen;glcqls;beikuojicela;bkjcl
        0609|绳索伦敦桥划船|伦敦桥拉背;爬绳伦敦桥;绳子划船;伦敦桥;龙门架伦敦桥划船;拉力器伦敦桥划船|london bridge;shengsuolundunqiaohuachuan;ssldqhc;lundunqiaolabei;ldqlb;pashenglundunqiao;psldq;shengzihuachuan;szhc;lundunqiao;ldq;longmenjialundunqiaohuachuan;lmjldqhc;laliqilundunqiaohuachuan;llqldqhc
        0680|爬绳|绳索攀爬;攀绳;徒手爬大绳;爬麻绳;爬大绳|rope climb;pasheng;ps;shengsuopanpa;sspp;pansheng;tushoupadasheng;tspds;pamasheng;pms;padasheng;pds
        1332|瑜伽球交替抬臂|瑞士球交替举手;健身球轮流抬手;健身球交替抬臂;瑞士球交替抬臂|exercise ball alternating arm ups;yujiaqiujiaotitaibi;yjqjttb;ruishiqiujiaotijushou;rsqjtjs;jianshenqiulunliutaishou;jsqllts;jianshenqiujiaotitaibi;jsqjttb;ruishiqiujiaotitaibi;rsqjttb
        1333|瑜伽球直臂背伸|瑞士球伸臂挺身;瑜伽球直臂山羊挺身;健身球背伸展（双臂伸直）;健身球直臂背伸;瑞士球直臂背伸|exercise ball back extension with arms extended;yujiaqiuzhibibeishen;yjqzbbs;ruishiqiushenbitingshen;rsqsbts;yujiaqiuzhibishanyangtingshen;yjqzbsyts;jianshenqiubeishenzhanshuangbishenzhi;jsqbszsbsz;jianshenqiuzhibibeishen;jsqzbbs;ruishiqiuzhibibeishen;rsqzbbs
        1334|瑜伽球抱头背伸|健身球抱头挺身;瑞士球抱头山羊挺身;健身球背伸展（双手抱头）;健身球抱头背伸;瑞士球抱头背伸|exercise ball back extension with hands behind head;yujiaqiubaotoubeishen;yjqbtbs;jianshenqiubaotoutingshen;jsqbtts;ruishiqiubaotoushanyangtingshen;rsqbtsyts;jianshenqiubeishenzhanshuangshoubaotou;jsqbszssbt;jianshenqiubaotoubeishen;jsqbtbs;ruishiqiubaotoubeishen;rsqbtbs
        1335|瑜伽球离膝背伸|瑜伽球膝盖离地挺身;瑞士球离膝背屈伸;健身球背伸展（膝离地）;健身球离膝背伸;瑞士球离膝背伸|exercise ball back extension with knees off ground;yujiaqiulixibeishen;yjqlxbs;yujiaqiuxigailiditingshen;yjqxgldts;ruishiqiulixibeiqushen;rsqlxbqs;jianshenqiubeishenzhanxilidi;jsqbszxld;jianshenqiulixibeishen;jsqlxbs;ruishiqiulixibeishen;rsqlxbs
        1336|瑜伽球转体背伸|瑜伽球旋转挺身;瑞士球转体山羊挺身;健身球背伸展（加旋转）;健身球转体背伸;瑞士球转体背伸|exercise ball back extension with rotation;yujiaqiuzhuantibeishen;yjqztbs;yujiaqiuxuanzhuantingshen;yjqxzts;ruishiqiuzhuantishanyangtingshen;rsqztsyts;jianshenqiubeishenzhanjiaxuanzhuan;jsqbszjxz;jianshenqiuzhuantibeishen;jsqztbs;ruishiqiuzhuantibeishen;rsqztbs
        1338|抱球背部拉伸|瑜伽球抱球放松;抱瑞士球拉背;健身球拥抱|exercise ball hug;baoqiubeibulashen;bqbbls;yujiaqiubaoqiufangsong;yjqbqfs;baoruishiqiulabei;brsqlb;jianshenqiuyongbao;jsqyb
        1341|瑜伽球金字塔式下背拉伸|金字塔拉腰;健身球腰背放松;健身球下背拉伸（金字塔式）;健身球金字塔式下背拉伸;瑞士球金字塔式下背拉伸|exercise ball lower back stretch (pyramid);yujiaqiujinzitashixiabeilashen;yjqjztsxbls;jinzitalayao;jztly;jianshenqiuyaobeifangsong;jsqybfs;jianshenqiuxiabeilashenjinzitashi;jsqxblsjzts;jianshenqiujinzitashixiabeilashen;jsqjztsxbls;ruishiqiujinzitashixiabeilashen;rsqjztsxbls
        1342|瑜伽球侧卧背阔肌拉伸|侧躺瑜伽球拉背;瑞士球侧卧拉伸;健身球侧卧背阔肌拉伸;瑞士球侧卧背阔肌拉伸|exercise ball lying side lat stretch;yujiaqiucewobeikuojilashen;yjqcwbkjls;cetangyujiaqiulabei;ctyjqlb;ruishiqiucewolashen;rsqcwls;jianshenqiucewobeikuojilashen;jsqcwbkjls;ruishiqiucewobeikuojilashen;rsqcwbkjls
        1343|瑜伽球俯卧后抬腿|瑜伽球反向挺身;健身球俯卧举腿;健身球俯卧抬腿;健身球俯卧后抬腿;瑞士球俯卧后抬腿|exercise ball prone leg raise;yujiaqiufuwohoutaitui;yjqfwhtt;yujiaqiufanxiangtingshen;yjqfxts;jianshenqiufuwojutui;jsqfwjt;jianshenqiufuwotaitui;jsqfwtt;jianshenqiufuwohoutaitui;jsqfwhtt;ruishiqiufuwohoutaitui;rsqfwhtt
        0835|瑜伽球负重背伸|负重瑞士球挺身;瑜伽球负重山羊挺身;负重背伸（健身球上）;健身球负重背伸;瑞士球负重背伸|weighted hyperextension (on stability ball);yujiaqiufuzhongbeishen;yjqfzbs;fuzhongruishiqiutingshen;fzrsqts;yujiaqiufuzhongshanyangtingshen;yjqfzsyts;fuzhongbeishenjianshenqiushang;fzbsjsqs;jianshenqiufuzhongbeishen;jsqfzbs;ruishiqiufuzhongbeishen;rsqfzbs
        3286|负重双力臂|加重双力臂;负重暴力上;负重肌肉上杠|weighted muscle up;fuzhongshuanglibi;fzslb;jiazhongshuanglibi;jzslb;fuzhongbaolishang;fzbls;fuzhongjiroushanggang;fzjrsg
        3312|单杠负重双力臂|单杠加重双力臂;单杠负重上杠;负重双力臂（单杠）|weighted muscle up (on bar);dangangfuzhongshuanglibi;dgfzslb;dangangjiazhongshuanglibi;dgjzslb;dangangfuzhongshanggang;dgfzsg;fuzhongshuanglibidangang;fzslbdg
        3221|徒手半蹲|自重半蹲;半程深蹲;半蹲训练;半蹲（男）|half knee bends (male);tushoubandun;tsbd;zizhongbandun;zzbd;banchengshendun;bcsd;bandunxunlian;bdxl;bandunnan;bdn
        1716|瑜伽球坐姿辅助拉胸|双人瑜伽球拉胸;健身球胸大肌伸展;助力坐姿胸大肌拉伸（健身球）;健身球坐姿辅助拉胸;瑞士球坐姿辅助拉胸|assisted seated pectoralis major stretch with stability ball;yujiaqiuzuozifuzhulaxiong;yjqzzfzlx;shuangrenyujiaqiulaxiong;sryjqlx;jianshenqiuxiongdajishenzhan;jsqxdjsz;zhulizuozixiongdajilashenjianshenqiu;zlzzxdjlsjsq;jianshenqiuzuozifuzhulaxiong;jsqzzfzlx;ruishiqiuzuozifuzhulaxiong;rsqzzfzlx
        1259|辅助抱头拉胸|双人开胸;抱头扩胸拉伸;颈后开胸;辅助过头胸肌拉伸|behind head chest stretch;fuzhubaotoulaxiong;fzbtlx;shuangrenkaixiong;srkx;baotoukuoxionglashen;btkxls;jinghoukaixiong;jhkx;fuzhuguotouxiongjilashen;fzgtxjls
        3216|拍胸俯卧撑|摸胸俯卧撑;击胸俯卧撑;触胸俯卧撑;触胸俯卧撑（男）;拍胸伏地挺身|chest tap push-up (male);paixiongfuwocheng;pxfwc;moxiongfuwocheng;mxfwc;jixiongfuwocheng;jxfwc;chuxiongfuwocheng;cxfwc;chuxiongfuwochengnan;cxfwcn;paixiongfuditingshen;pxfdts
        0500|仰卧直腿雨刷|仰卧雨刮器;仰卧左右摆腿;地板雨刷;等长雨刷;等长雨刷式|isometric wipers;yangwozhituiyushua;ywztys;yangwoyuguaqi;ywygq;yangwozuoyoubaitui;ywzybt;dibanyushua;dbys;dengchangyushua;dcys;dengchangyushuashi;dcyss
        3217|改良印度俯卧撑|简化印度式俯卧撑;改良俯冲俯卧撑;印度式伏地挺身变式;改良版印度俯卧撑（男）;改良印度伏地挺身|modified hindu push-up (male);gailiangyindufuwocheng;glydfwc;jianhuayindushifuwocheng;jhydsfwc;gailiangfuchongfuwocheng;glfcfwc;yindushifuditingshenbianshi;ydsfdtsbs;gailiangbanyindufuwochengnan;glbydfwcn;gailiangyindufuditingshen;glydfdts
        1689|徒手推拉俯卧撑|推拉式俯卧撑;自重推拉;推拉伏地挺身;徒手推拉;徒手推拉伏地挺身|push and pull bodyweight;tushoutuilafuwocheng;tstlfwc;tuilashifuwocheng;tlsfwc;zizhongtuila;zztl;tuilafuditingshen;tlfdts;tushoutuila;tstl;tushoutuilafuditingshen;tstlfdts
        0658|靠墙俯卧撑（变式）|墙壁俯卧撑变式;站立推墙;推墙俯卧撑;俯卧撑（墙壁）v.2;靠墙伏地挺身（变式）|push-up (wall) v. 2;kaoqiangfuwochengbianshi;kqfwcbs;qiangbifuwochengbianshi;qbfwcbs;zhanlituiqiang;zltq;tuiqiangfuwocheng;tqfwc;fuwochengqiangbiv2;fwcqbv2;kaoqiangfuditingshenbianshi;kqfdtsbs
        2363|高双杠宽距臂屈伸|宽距双杠练胸;双杠屈臂撑下胸;宽握双杠撑胸;宽距双杠臂屈伸;双杠下胸;宽距高双杠胸推;高双杠宽距屈臂伸|wide-grip chest dip on high parallel bars;gaoshuanggangkuanjubiqushen;gsgkjbqs;kuanjushuangganglianxiong;kjsglx;shuanggangqubichengxiaxiong;sgqbcxx;kuanwoshuanggangchengxiong;kwsgcx;kuanjushuanggangbiqushen;kjsgbqs;shuanggangxiaxiong;sgxx;kuanjugaoshuanggangxiongtui;kjgsgxt;gaoshuanggangkuanjuqubishen;gsgkjqbs
        1307|波速球俯卧撑|半球俯卧撑;BOSU俯卧撑;波塑球伏地挺身;波速球伏地挺身|push up on bosu ball;bosuqiufuwocheng;bsqfwc;banqiufuwocheng;bqfwc;bosufuwocheng;bosufwc;bosuqiufuditingshen;bsqfdts
        0653|波速球俯卧撑（变式）|波速球伏地挺身变式;BOSU俯卧撑变式;半球俯卧撑变式;俯卧撑（波速球）;波速球伏地挺身（变式）|push-up (bosu ball);bosuqiufuwochengbianshi;bsqfwcbs;bosuqiufuditingshenbianshi;bsqfdtsbs;bosufuwochengbianshi;bosufwcbs;banqiufuwochengbianshi;bqfwcbs;fuwochengbosuqiu;fwcbsq
        1263|瑜伽球单臂绳索飞鸟|瑜伽球龙门架单手夹胸;瑞士球单边绳索夹胸;拉力器单臂健身球飞鸟;健身球单臂绳索飞鸟;瑞士球单臂绳索飞鸟;瑜伽球单臂龙门架飞鸟;瑜伽球单臂拉力器飞鸟;瑜伽球单手绳索飞鸟|cable one arm fly on exercise ball;yujiaqiudanbishengsuofeiniao;yjqdbssfn;yujiaqiulongmenjiadanshoujiaxiong;yjqlmjdsjx;ruishiqiudanbianshengsuojiaxiong;rsqdbssjx;laliqidanbijianshenqiufeiniao;llqdbjsqfn;jianshenqiudanbishengsuofeiniao;jsqdbssfn;ruishiqiudanbishengsuofeiniao;rsqdbssfn;yujiaqiudanbilongmenjiafeiniao;yjqdblmjfn;yujiaqiudanbilaliqifeiniao;yjqdbllqfn;yujiaqiudanshoushengsuofeiniao;yjqdsssfn
        1264|瑜伽球上斜单臂绳索飞鸟|上斜单手绳索夹胸瑜伽球;瑞士球单臂上胸夹胸;拉力器单臂健身球上斜飞鸟;健身球上斜单臂绳索飞鸟;瑞士球上斜单臂绳索飞鸟;瑜伽球上斜单臂龙门架飞鸟;瑜伽球上斜单臂拉力器飞鸟;瑜伽球上斜单手绳索飞鸟|cable one arm incline fly on exercise ball;yujiaqiushangxiedanbishengsuofeiniao;yjqsxdbssfn;shangxiedanshoushengsuojiaxiongyujiaqiu;sxdsssjxyjq;ruishiqiudanbishangxiongjiaxiong;rsqdbsxjx;laliqidanbijianshenqiushangxiefeiniao;llqdbjsqsxfn;jianshenqiushangxiedanbishengsuofeiniao;jsqsxdbssfn;ruishiqiushangxiedanbishengsuofeiniao;rsqsxdbssfn;yujiaqiushangxiedanbilongmenjiafeiniao;yjqsxdblmjfn;yujiaqiushangxiedanbilaliqifeiniao;yjqsxdbllqfn;yujiaqiushangxiedanshoushengsuofeiniao;yjqsxdsssfn
        1266|瑜伽球上斜单臂绳索卧推|瑞士球单手绳索上斜推胸;瑜伽球龙门架单侧推上胸;拉力器单臂健身球上斜卧推;健身球上斜单臂绳索卧推;瑞士球上斜单臂绳索卧推;瑜伽球上斜单臂龙门架卧推;瑜伽球上斜单臂拉力器卧推;瑜伽球上斜单手绳索卧推|cable one arm incline press on exercise ball;yujiaqiushangxiedanbishengsuowotui;yjqsxdbsswt;ruishiqiudanshoushengsuoshangxietuixiong;rsqdssssxtx;yujiaqiulongmenjiadancetuishangxiong;yjqlmjdctsx;laliqidanbijianshenqiushangxiewotui;llqdbjsqsxwt;jianshenqiushangxiedanbishengsuowotui;jsqsxdbsswt;ruishiqiushangxiedanbishengsuowotui;rsqsxdbsswt;yujiaqiushangxiedanbilongmenjiawotui;yjqsxdblmjwt;yujiaqiushangxiedanbilaliqiwotui;yjqsxdbllqwt;yujiaqiushangxiedanshoushengsuowotui;yjqsxdssswt
        1267|瑜伽球单臂绳索卧推|瑞士球单手拉力器推胸;瑜伽球单侧绳索推胸;拉力器单臂健身球卧推;健身球单臂绳索卧推;瑞士球单臂绳索卧推;瑜伽球单臂龙门架卧推;瑜伽球单臂拉力器卧推;瑜伽球单手绳索卧推|cable one arm press on exercise ball;yujiaqiudanbishengsuowotui;yjqdbsswt;ruishiqiudanshoulaliqituixiong;rsqdsllqtx;yujiaqiudanceshengsuotuixiong;yjqdcsstx;laliqidanbijianshenqiuwotui;llqdbjsqwt;jianshenqiudanbishengsuowotui;jsqdbsswt;ruishiqiudanbishengsuowotui;rsqdbsswt;yujiaqiudanbilongmenjiawotui;yjqdblmjwt;yujiaqiudanbilaliqiwotui;yjqdbllqwt;yujiaqiudanshoushengsuowotui;yjqdssswt
        1268|瑜伽球绳索卧推|健身球龙门架推胸;瑞士球绳索推胸;拉力器健身球卧推;健身球绳索卧推;瑞士球绳索卧推;瑜伽球龙门架卧推;瑜伽球拉力器卧推|cable press on exercise ball;yujiaqiushengsuowotui;yjqsswt;jianshenqiulongmenjiatuixiong;jsqlmjtx;ruishiqiushengsuotuixiong;rsqsstx;laliqijianshenqiuwotui;llqjsqwt;jianshenqiushengsuowotui;jsqsswt;ruishiqiushengsuowotui;rsqsswt;yujiaqiulongmenjiawotui;yjqlmjwt;yujiaqiulaliqiwotui;yjqllqwt
        1277|瑜伽球哑铃飞鸟|瑞士球哑铃夹胸;健身球哑铃开合飞鸟;哑铃健身球飞鸟;健身球哑铃飞鸟;瑞士球哑铃飞鸟|dumbbell fly on exercise ball;yujiaqiuyalingfeiniao;yjqylfn;ruishiqiuyalingjiaxiong;rsqyljx;jianshenqiuyalingkaihefeiniao;jsqylkhfn;yalingjianshenqiufeiniao;yljsqfn;jianshenqiuyalingfeiniao;jsqylfn;ruishiqiuyalingfeiniao;rsqylfn
        1278|瑜伽球上斜哑铃飞鸟|瑞士球上斜哑铃夹胸;瑜伽球哑铃上胸飞鸟;哑铃上斜健身球飞鸟;健身球上斜哑铃飞鸟;瑞士球上斜哑铃飞鸟|dumbbell incline fly on exercise ball;yujiaqiushangxieyalingfeiniao;yjqsxylfn;ruishiqiushangxieyalingjiaxiong;rsqsxyljx;yujiaqiuyalingshangxiongfeiniao;yjqylsxfn;yalingshangxiejianshenqiufeiniao;ylsxjsqfn;jianshenqiushangxieyalingfeiniao;jsqsxylfn;ruishiqiushangxieyalingfeiniao;rsqsxylfn
        1280|瑜伽球上斜单臂哑铃飞鸟|瑞士球上斜单手飞鸟;瑜伽球单边上胸夹胸;健身球上哑铃上斜单臂飞鸟;健身球上斜单臂哑铃飞鸟;瑞士球上斜单臂哑铃飞鸟;瑜伽球上斜单手哑铃飞鸟|dumbbell incline one arm fly on exercise ball;yujiaqiushangxiedanbiyalingfeiniao;yjqsxdbylfn;ruishiqiushangxiedanshoufeiniao;rsqsxdsfn;yujiaqiudanbianshangxiongjiaxiong;yjqdbsxjx;jianshenqiushangyalingshangxiedanbifeiniao;jsqsylsxdbfn;jianshenqiushangxiedanbiyalingfeiniao;jsqsxdbylfn;ruishiqiushangxiedanbiyalingfeiniao;rsqsxdbylfn;yujiaqiushangxiedanshouyalingfeiniao;yjqsxdsylfn
        1282|瑜伽球上斜单臂哑铃卧推|瑞士球单手上斜哑铃推胸;瑜伽球单边哑铃推上胸;健身球上哑铃上斜单臂卧推;健身球上斜单臂哑铃卧推;瑞士球上斜单臂哑铃卧推;瑜伽球上斜单手哑铃卧推|dumbbell incline one arm press on exercise ball;yujiaqiushangxiedanbiyalingwotui;yjqsxdbylwt;ruishiqiudanshoushangxieyalingtuixiong;rsqdssxyltx;yujiaqiudanbianyalingtuishangxiong;yjqdbyltsx;jianshenqiushangyalingshangxiedanbiwotui;jsqsylsxdbwt;jianshenqiushangxiedanbiyalingwotui;jsqsxdbylwt;ruishiqiushangxiedanbiyalingwotui;rsqsxdbylwt;yujiaqiushangxiedanshouyalingwotui;yjqsxdsylwt
        1283|瑜伽球上斜哑铃卧推|瑞士球上斜哑铃推胸;瑜伽球哑铃推上胸;健身球上哑铃上斜卧推;健身球上斜哑铃卧推;瑞士球上斜哑铃卧推|dumbbell incline press on exercise ball;yujiaqiushangxieyalingwotui;yjqsxylwt;ruishiqiushangxieyalingtuixiong;rsqsxyltx;yujiaqiuyalingtuishangxiong;yjqyltsx;jianshenqiushangyalingshangxiewotui;jsqsylsxwt;jianshenqiushangxieyalingwotui;jsqsxylwt;ruishiqiushangxieyalingwotui;rsqsxylwt
        0342|单臂哑铃卧推（变式）|单手哑铃卧推变式;哑铃单边推胸;哑铃卧姿单臂卧推 版本2;单手哑铃卧推（变式）|dumbbell lying one arm press v. 2;danbiyalingwotuibianshi;dbylwtbs;danshouyalingwotuibianshi;dsylwtbs;yalingdanbiantuixiong;yldbtx;yalingwozidanbiwotuibanben2;ylwzdbwtbb2
        1284|瑜伽球仰卧哑铃上拉|健身球仰卧哑铃过顶拉;瑞士球卧姿哑铃上拉;健身球上哑铃卧姿上拉;健身球仰卧哑铃上拉;瑞士球仰卧哑铃上拉|dumbbell lying pullover on exercise ball;yujiaqiuyangwoyalingshangla;yjqywylsl;jianshenqiuyangwoyalingguodingla;jsqywylgdl;ruishiqiuwoziyalingshangla;rsqwzylsl;jianshenqiushangyalingwozishangla;jsqsylwzsl;jianshenqiuyangwoyalingshangla;jsqywylsl;ruishiqiuyangwoyalingshangla;rsqywylsl
        1286|瑜伽球单臂哑铃飞鸟|瑞士球单手哑铃夹胸;瑜伽球哑铃单边飞鸟;健身球哑铃单臂胸部飞鸟;健身球单臂哑铃飞鸟;瑞士球单臂哑铃飞鸟;瑜伽球单手哑铃飞鸟|dumbbell one arm chest fly on exercise ball;yujiaqiudanbiyalingfeiniao;yjqdbylfn;ruishiqiudanshouyalingjiaxiong;rsqdsyljx;yujiaqiuyalingdanbianfeiniao;yjqyldbfn;jianshenqiuyalingdanbixiongbufeiniao;jsqyldbxbfn;jianshenqiudanbiyalingfeiniao;jsqdbylfn;ruishiqiudanbiyalingfeiniao;rsqdbylfn;yujiaqiudanshouyalingfeiniao;yjqdsylfn
        1288|瑜伽球单臂哑铃飞鸟（变式）|瑞士球单臂哑铃飞鸟变式;单边瑜伽球夹胸变式;健身球哑铃单臂飞鸟;健身球单臂哑铃飞鸟（变式）;瑞士球单臂哑铃飞鸟（变式）;瑜伽球单手哑铃飞鸟（变式）|dumbbell one arm fly on exercise ball;yujiaqiudanbiyalingfeiniaobianshi;yjqdbylfnbs;ruishiqiudanbiyalingfeiniaobianshi;rsqdbylfnbs;danbianyujiaqiujiaxiongbianshi;dbyjqjxbs;jianshenqiuyalingdanbifeiniao;jsqyldbfn;jianshenqiudanbiyalingfeiniaobianshi;jsqdbylfnbs;yujiaqiudanshouyalingfeiniaobianshi;yjqdsylfnbs
        1290|瑜伽球单臂哑铃卧推|瑞士球单手哑铃推胸;球上单边哑铃卧推;健身球哑铃单臂推举;健身球单臂哑铃卧推;瑞士球单臂哑铃卧推;瑜伽球单手哑铃卧推|dumbbell one arm press on exercise ball;yujiaqiudanbiyalingwotui;yjqdbylwt;ruishiqiudanshouyalingtuixiong;rsqdsyltx;qiushangdanbianyalingwotui;qsdbylwt;jianshenqiuyalingdanbituiju;jsqyldbtj;jianshenqiudanbiyalingwotui;jsqdbylwt;ruishiqiudanbiyalingwotui;rsqdbylwt;yujiaqiudanshouyalingwotui;yjqdsylwt
        1291|瑜伽球单臂哑铃上拉|瑞士球单手哑铃过顶拉;瑜伽球单边仰卧上拉;健身球哑铃单臂仰卧上拉;健身球单臂哑铃上拉;瑞士球单臂哑铃上拉;瑜伽球单手哑铃上拉|dumbbell one arm pullover on exercise ball;yujiaqiudanbiyalingshangla;yjqdbylsl;ruishiqiudanshouyalingguodingla;rsqdsylgdl;yujiaqiudanbianyangwoshangla;yjqdbywsl;jianshenqiuyalingdanbiyangwoshangla;jsqyldbywsl;jianshenqiudanbiyalingshangla;jsqdbylsl;ruishiqiudanbiyalingshangla;rsqdbylsl;yujiaqiudanshouyalingshangla;yjqdsylsl
        1292|瑜伽球单腿哑铃飞鸟|单脚支撑哑铃飞鸟;瑞士球单腿哑铃夹胸;健身球单腿哑铃飞鸟;瑞士球单腿哑铃飞鸟;瑜伽球单脚哑铃飞鸟|dumbbell one leg fly on exercise ball;yujiaqiudantuiyalingfeiniao;yjqdtylfn;danjiaozhichengyalingfeiniao;djzcylfn;ruishiqiudantuiyalingjiaxiong;rsqdtyljx;jianshenqiudantuiyalingfeiniao;jsqdtylfn;ruishiqiudantuiyalingfeiniao;rsqdtylfn;yujiaqiudanjiaoyalingfeiniao;yjqdjylfn
        1293|瑜伽球哑铃卧推|瑞士球哑铃推胸;球上哑铃平推;健身球上哑铃卧推;健身球哑铃卧推;瑞士球哑铃卧推|dumbbell press on exercise ball;yujiaqiuyalingwotui;yjqylwt;ruishiqiuyalingtuixiong;rsqyltx;qiushangyalingpingtui;qsylpt;jianshenqiushangyalingwotui;jsqsylwt;jianshenqiuyalingwotui;jsqylwt;ruishiqiuyalingwotui;rsqylwt
        1294|瑜伽球哑铃上拉接挺髋|瑞士球哑铃上拉臀桥;瑜伽球上拉接伸髋;健身球上哑铃仰卧上拉髋部伸展;健身球哑铃上拉接挺髋;瑞士球哑铃上拉接挺髋|dumbbell pullover hip extension on exercise ball;yujiaqiuyalingshanglajietingkuan;yjqylsljtk;ruishiqiuyalingshanglatunqiao;rsqylsltq;yujiaqiushanglajieshenkuan;yjqsljsk;jianshenqiushangyalingyangwoshanglakuanbushenzhan;jsqsylywslkbsz;jianshenqiuyalingshanglajietingkuan;jsqylsljtk;ruishiqiuyalingshanglajietingkuan;rsqylsljtk
        1295|瑜伽球哑铃上拉|瑞士球哑铃过顶拉;瑜伽球哑铃拉举;健身球上哑铃仰卧上拉;健身球哑铃上拉;瑞士球哑铃上拉|dumbbell pullover on exercise ball;yujiaqiuyalingshangla;yjqylsl;ruishiqiuyalingguodingla;rsqylgdl;yujiaqiuyalinglaju;yjqyllj;jianshenqiushangyalingyangwoshangla;jsqsylywsl;jianshenqiuyalingshangla;jsqylsl;ruishiqiuyalingshangla;rsqylsl
        0531|壶铃单臂地板卧推（加长行程）|壶铃单手地推;加长行程壶铃卧推;单臂壶铃地板推胸;壶铃地面加长行程单臂推举;壶铃单手地板卧推（加长行程）|kettlebell extended range one arm press on floor;hulingdanbidibanwotuijiachangxingcheng;hldbdbwtjcxc;hulingdanshouditui;hldsdt;jiachangxingchenghulingwotui;jcxchlwt;danbihulingdibantuixiong;dbhldbtx;hulingdimianjiachangxingchengdanbituiju;hldmjcxcdbtj;hulingdanshoudibanwotuijiachangxingcheng;hldsdbwtjcxc
        1479|器械上斜推胸（变式）|上斜器械卧推变式;上胸推胸机;固定上斜推胸机;固定器械上斜卧推 第二版|lever incline chest press v. 2;qixieshangxietuixiongbianshi;qxsxtxbs;shangxieqixiewotuibianshi;sxqxwtbs;shangxiongtuixiongji;sxtxj;gudingshangxietuixiongji;gdsxtxj;gudingqixieshangxiewotuidierban;gdqxsxwtdeb
        1303|三点支撑药球胸前推抛|三点式药球胸推;三点支撑实心球前抛;三点支撑药球胸前推;三点支撑实心球胸前推抛|medicine ball chest push from 3 point stance;sandianzhichengyaoqiuxiongqiantuipao;sdzcyqxqtp;sandianshiyaoqiuxiongtui;sdsyqxt;sandianzhichengshixinqiuqianpao;sdzcsxqqp;sandianzhichengyaoqiuxiongqiantui;sdzcyqxqt;sandianzhichengshixinqiuxiongqiantuipao;sdzcsxqxqtp
        1304|药球连续胸前推抛|连续药球胸传;实心球连续胸前推;药球胸前推多次抛出;实心球连续胸前推抛|medicine ball chest push multiple response;yaoqiulianxuxiongqiantuipao;yqlxxqtp;lianxuyaoqiuxiongchuan;lxyqxc;shixinqiulianxuxiongqiantui;sxqlxxqt;yaoqiuxiongqiantuiduocipaochu;yqxqtdcpc;shixinqiulianxuxiongqiantuipao;sxqlxxqtp
        1305|药球单次胸前推抛|单次药球胸传;实心球单次胸前推;药球胸前推单次抛出;实心球单次胸前推抛|medicine ball chest push single response;yaoqiudancixiongqiantuipao;yqdcxqtp;danciyaoqiuxiongchuan;dcyqxc;shixinqiudancixiongqiantui;sxqdcxqt;yaoqiuxiongqiantuidancipaochu;yqxqtdcpc;shixinqiudancixiongqiantuipao;sxqdcxqtp
        1312|助跑药球胸前推抛|跑动药球胸传;助跑实心球前推;药球跑动胸前推抛;助跑实心球胸前推抛|medicine ball chest push with run release;zhupaoyaoqiuxiongqiantuipao;zpyqxqtp;paodongyaoqiuxiongchuan;pdyqxc;zhupaoshixinqiuqiantui;zpsxqqt;yaoqiupaodongxiongqiantuipao;yqpdxqtp;zhupaoshixinqiuxiongqiantuipao;zpsxqxqtp
        2203|坐姿滚轮肩部下压后收|坐姿滚轮开胸;坐姿滚轮肩胛下沉后缩|roller seated shoulder flexor depresor retractor;zuozigunlunjianbuxiayahoushou;zzgljbxyhs;zuozigunlunkaixiong;zzglkx;zuozigunlunjianjiaxiachenhousuo;zzgljjxchs
        2209|坐姿单腿滚轮肩部下压后收|单腿坐姿滚轮开胸;单腿滚轮肩胛下沉后缩;坐姿单脚滚轮肩部下压后收|roller seated single leg shoulder flexor depresor retractor;zuozidantuigunlunjianbuxiayahoushou;zzdtgljbxyhs;dantuizuozigunlunkaixiong;dtzzglkx;dantuigunlunjianjiaxiachenhousuo;dtgljjxchs;zuozidanjiaogunlunjianbuxiayahoushou;zzdjgljbxyhs
        0754|史密斯下斜反握卧推|史密斯反手下斜推胸;史密斯机下斜反手卧推;史密斯机下斜反握推举;史密斯下斜反手卧推|smith decline reverse-grip press;shimisixiaxiefanwowotui;smsxxfwwt;shimisifanshouxiaxietuixiong;smsfsxxtx;shimisijixiaxiefanshouwotui;smsjxxfswt;shimisijixiaxiefanwotuiju;smsjxxfwtj;shimisixiaxiefanshouwotui;smsxxfswt
        0758|史密斯上斜反握卧推|史密斯反手上斜推胸;史密斯机上斜反手卧推;史密斯机上斜反握推举;史密斯上斜反手卧推|smith incline reverse-grip press;shimisishangxiefanwowotui;smssxfwwt;shimisifanshoushangxietuixiong;smsfssxtx;shimisijishangxiefanshouwotui;smsjsxfswt;shimisijishangxiefanwotuiju;smsjsxfwtj;shimisishangxiefanshouwotui;smssxfswt
        0759|史密斯上斜肩胛前伸|史密斯前锯肌推;史密斯上斜耸肩;史密斯肩胛推;前锯肌上斜推|smith incline shoulder raises;shimisishangxiejianjiaqianshen;smssxjjqs;shimisiqianjujitui;smsqjjt;shimisishangxiesongjian;smssxsj;shimisijianjiatui;smsjjt;qianjujishangxietui;qjjsxt
        1296|瑜伽球屈体俯卧撑|瑜伽球折刀俯卧撑;瑞士球派克俯卧撑;瑜伽球屈髋俯卧撑;健身球屈体俯卧撑;瑞士球屈体俯卧撑;瑜伽球屈体伏地挺身|exercise ball pike push up;yujiaqiuqutifuwocheng;yjqqtfwc;yujiaqiuzhedaofuwocheng;yjqzdfwc;ruishiqiupaikefuwocheng;rsqpkfwc;yujiaqiuqukuanfuwocheng;yjqqkfwc;jianshenqiuqutifuwocheng;jsqqtfwc;ruishiqiuqutifuwocheng;rsqqtfwc;yujiaqiuqutifuditingshen;yjqqtfdts
        0656|瑜伽球俯卧撑（变式）|瑞士球俯卧撑变式;健身球伏地挺身;健身球俯卧撑（变式）;瑞士球俯卧撑（变式）;瑜伽球伏地挺身（变式）|push-up (on stability ball);yujiaqiufuwochengbianshi;yjqfwcbs;ruishiqiufuwochengbianshi;rsqfwcbs;jianshenqiufuditingshen;jsqfdts;jianshenqiufuwochengbianshi;jsqfwcbs;yujiaqiufuditingshenbianshi;yjqfdtsbs
        1411|俯握杠铃凳上腕弯举|凳上杠铃反腕弯举;正手凳上卷腕;杠铃掌心向下凳上腕弯举|barbell palms down wrist curl over a bench;fuwoganglingdengshangwanwanju;fwgldswwj;dengshangganglingfanwanwanju;dsglfwwj;zhengshoudengshangjuanwan;zsdsjw;ganglingzhangxinxiangxiadengshangwanwanju;glzxxxdswwj
        1412|仰握杠铃凳上腕弯举|凳上杠铃正腕弯举;反手凳上卷腕;杠铃掌心向上凳上腕弯举|barbell palms up wrist curl over a bench;yangwoganglingdengshangwanwanju;ywgldswwj;dengshangganglingzhengwanwanju;dsglzwwj;fanshoudengshangjuanwan;fsdsjw;ganglingzhangxinxiangshangdengshangwanwanju;glzxxsdswwj
        0079|杠铃反向腕弯举（变式）|杠铃反卷腕;杠铃腕背伸变式;杠铃反向腕弯举 v.2|barbell revers wrist curl v. 2;ganglingfanxiangwanwanjubianshi;glfxwwjbs;ganglingfanjuanwan;glfjw;ganglingwanbeishenbianshi;glwbsbs;ganglingfanxiangwanwanjuv2;glfxwwjv2
        0125|杠铃腕弯举（变式）|杠铃卷腕变式;杠铃屈腕变式;杠铃腕弯举 v. 2|barbell wrist curl v. 2;ganglingwanwanjubianshi;glwwjbs;ganglingjuanwanbianshi;gljwbs;ganglingquwanbianshi;glqwbs;ganglingwanwanjuv2;glwwjv2
        1421|前臂支撑俯卧撑（改良式）|改良肘撑俯卧撑;小臂俯卧撑变式;前臂支撑改良俯卧撑;前臂支撑伏地挺身（改良式）|modified push up to lower arms;qianbizhichengfuwochenggailiangshi;qbzcfwcgls;gailiangzhouchengfuwocheng;glzcfwc;xiaobifuwochengbianshi;xbfwcbs;qianbizhichenggailiangfuwocheng;qbzcglfwc;qianbizhichengfuditingshengailiangshi;qbzcfdtsgls
        0224|站姿绳索背后腕弯举|龙门架背后卷腕;绳索背后屈腕;拉力器站姿后腕弯举;站姿龙门架背后腕弯举;站姿拉力器背后腕弯举|cable standing back wrist curl;zhanzishengsuobeihouwanwanju;zzssbhwwj;longmenjiabeihoujuanwan;lmjbhjw;shengsuobeihouquwan;ssbhqw;laliqizhanzihouwanwanju;llqzzhwwj;zhanzilongmenjiabeihouwanwanju;zzlmjbhwwj;zhanzilaliqibeihouwanwanju;zzllqbhwwj
        0347|侧卧哑铃前臂旋前|卧姿哑铃小臂内旋;哑铃翻腕旋前;哑铃卧姿前臂旋前|dumbbell lying pronation;cewoyalingqianbixuanqian;cwylqbxq;woziyalingxiaobineixuan;wzylxbnx;yalingfanwanxuanqian;ylfwxq;yalingwoziqianbixuanqian;ylwzqbxq
        2705|地板侧卧哑铃前臂旋前|地面哑铃小臂内旋;地板哑铃旋前翻腕;地面哑铃卧姿前臂旋前|dumbbell lying pronation on floor;dibancewoyalingqianbixuanqian;dbcwylqbxq;dimianyalingxiaobineixuan;dmylxbnx;dibanyalingxuanqianfanwan;dbylxqfw;dimianyalingwoziqianbixuanqian;dmylwzqbxq
        2706|地板侧卧哑铃前臂旋后|地面哑铃小臂外旋;地板哑铃旋后翻腕|dumbbell lying supination on floor;dibancewoyalingqianbixuanhou;dbcwylqbxh;dimianyalingxiaobiwaixuan;dmylxbwx;dibanyalingxuanhoufanwan;dbylxhfw
        0518|壶铃交替悬垂高翻|壶铃交替上翻;壶铃交替翻铃;壶铃交替悬垂翻|kettlebell alternating hang clean;hulingjiaotixuanchuigaofan;hljtxcgf;hulingjiaotishangfan;hljtsf;hulingjiaotifanling;hljtfl;hulingjiaotixuanchuifan;hljtxcf
        1426|史密斯坐姿腕弯举|史密斯坐姿卷腕;史密斯机坐姿屈腕;史密斯机坐姿腕弯举|smith seated wrist curl;shimisizuoziwanwanju;smszzwwj;shimisizuozijuanwan;smszzjw;shimisijizuoziquwan;smsjzzqw;shimisijizuoziwanwanju;smsjzzwwj
        0771|史密斯站姿背后腕弯举|史密斯背后卷腕;史密斯背后屈腕;史密斯机站姿背后腕弯举|smith standing back wrist curl;shimisizhanzibeihouwanwanju;smszzbhwwj;shimisibeihoujuanwan;smsbhjw;shimisibeihouquwan;smsbhqw;shimisijizhanzibeihouwanwanju;smsjzzbhwwj
        0854|站姿负重抓握|负重握力训练;站姿握力练习;负重捏握;负重站姿握挤|weighted standing hand squeeze;zhanzifuzhongzhuawo;zzfzzw;fuzhongwolixunlian;fzwlxl;zhanziwolilianxi;zzwllx;fuzhongniewo;fznw;fuzhongzhanziwoji;fzzzwj
        1708|辅助仰卧小腿拉伸|双人躺姿拉小腿;搭档辅助拉伸小腿;助力卧姿小腿拉伸|assisted lying calves stretch;fuzhuyangwoxiaotuilashen;fzywxtls;shuangrentangzilaxiaotui;srtzlxt;dadangfuzhulashenxiaotui;ddfzlsxt;zhuliwozixiaotuilashen;zlwzxtls
        1369|脚踩弹力带双腿提踵|弹力绳双脚踮脚;脚踩弹力带练小腿;弹力带双腿提踵 -（弹力带置于双腿下）v.2;脚踩弹力绳双腿提踵|band two legs calf raise - (band under both legs) v. 2;jiaocaitanlidaishuangtuitizhong;jctldsttz;tanlishengshuangjiaodianjiao;tlssjdj;jiaocaitanlidailianxiaotui;jctldlxt;tanlidaishuangtuitizhongtanlidaizhiyushuangtuixiav2;tldsttztldzystxv2;jiaocaitanlishengshuangtuitizhong;jctlssttz
        1374|跳箱下落单腿站稳|单腿落地跳深;单脚落地稳定;箱上跳下单腿平衡;单腿落地箱跳稳定;跳箱下落单脚站稳|box jump down with one leg stabilization;tiaoxiangxialuodantuizhanwen;txxldtzw;dantuiluoditiaoshen;dtldts;danjiaoluodiwending;djldwd;xiangshangtiaoxiadantuipingheng;xstxdtph;dantuiluodixiangtiaowending;dtldxtwd;tiaoxiangxialuodanjiaozhanwen;txxldjzw
        0257|膝关节绕环|绕膝;膝盖画圈;膝关节环绕热身;绕膝小腿拉伸|circles knee stretch;xiguanjieraohuan;xgjrh;raoxi;rx;xigaihuaquan;xghq;xiguanjiehuanraoreshen;xgjhrrs;raoxixiaotuilashen;rxxtls
        1397|站姿自重提踵（变式）|站姿踮脚;自重提踵;站立踮脚尖;站立提踵变式|standing calves;zhanzizizhongtizhongbianshi;zzzztzbs;zhanzidianjiao;zzdj;zizhongtizhong;zztz;zhanlidianjiaojian;zldjj;zhanlitizhongbianshi;zltzbs
        1398|站立小腿拉伸|站姿拉小腿;站姿腓肠肌拉伸;站姿小腿拉伸|standing calves calf stretch;zhanlixiaotuilashen;zlxtls;zhanzilaxiaotui;zzlxt;zhanzifeichangjilashen;zzfcjls;zhanzixiaotuilashen;zzxtls
        1382|瑜伽球靠墙提踵|瑞士球贴墙踮脚;瑜伽球提踵靠墙;健身球靠墙提踵;瑞士球靠墙提踵|exercise ball on the wall calf raise;yujiaqiukaoqiangtizhong;yjqkqtz;ruishiqiutieqiangdianjiao;rsqtqdj;yujiaqiutizhongkaoqiang;yjqtzkq;jianshenqiukaoqiangtizhong;jsqkqtz;ruishiqiukaoqiangtizhong;rsqkqtz
        3241|瑜伽球靠墙提踵（脚踝夹球）|脚踝夹网球踮脚;踝间夹球靠墙提踵;健身球靠墙提踵（踝间夹网球）;健身球靠墙提踵（脚踝夹球）;瑞士球靠墙提踵（脚踝夹球）|exercise ball on the wall calf raise (tennis ball between ankles);yujiaqiukaoqiangtizhongjiaohuaijiaqiu;yjqkqtzjhjq;jiaohuaijiawangqiudianjiao;jhjwqdj;huaijianjiaqiukaoqiangtizhong;hjjqkqtz;jianshenqiukaoqiangtizhonghuaijianjiawangqiu;jsqkqtzhjjwq;jianshenqiukaoqiangtizhongjiaohuaijiaqiu;jsqkqtzjhjq;ruishiqiukaoqiangtizhongjiaohuaijiaqiu;rsqkqtzjhjq
        3240|瑜伽球靠墙提踵（双膝夹球）|膝盖夹网球踮脚;膝间夹球靠墙提踵;健身球靠墙提踵（膝间夹网球）;健身球靠墙提踵（双膝夹球）;瑞士球靠墙提踵（双膝夹球）|exercise ball on the wall calf raise (tennis ball between knees);yujiaqiukaoqiangtizhongshuangxijiaqiu;yjqkqtzsxjq;xigaijiawangqiudianjiao;xgjwqdj;xijianjiaqiukaoqiangtizhong;xjjqkqtz;jianshenqiukaoqiangtizhongxijianjiawangqiu;jsqkqtzxjjwq;jianshenqiukaoqiangtizhongshuangxijiaqiu;jsqkqtzsxjq;ruishiqiukaoqiangtizhongshuangxijiaqiu;rsqkqtzsxjq
        1388|绳辅助腓骨肌拉伸|小腿外侧拉伸;拉伸带腓骨肌放松;腓骨肌拉伸|peroneals stretch;shengfuzhufeigujilashen;sfzfgjls;xiaotuiwaicelashen;xtwcls;lashendaifeigujifangsong;lsdfgjfs;feigujilashen;fgjls
        1389|绳辅助胫骨后肌拉伸|小腿内侧拉伸;拉伸带胫后肌放松;胫骨后肌拉伸|posterior tibialis stretch;shengfuzhujingguhoujilashen;sfzjghjls;xiaotuineicelashen;xtncls;lashendaijinghoujifangsong;lsdjhjfs;jingguhoujilashen;jghjls
        2334|卧式腿举机提踵|倒蹬机练小腿;躺姿蹬腿机提踵;卧式倒蹬提踵;雪橇机卧式小腿推举|sled lying calf press;woshituijujitizhong;wstjjtz;daodengjilianxiaotui;ddjlxt;tangzidengtuijitizhong;tzdtjtz;woshidaodengtizhong;wsddtz;xueqiaojiwoshixiaotuituiju;xqjwsxttj
        0716|颈部侧屈拉伸|侧压颈拉伸;肩颈侧拉;拉伸脖子侧面;提肩胛肌拉伸;侧推颈部拉伸|side push neck stretch;jingbucequlashen;jbcqls;ceyajinglashen;cyjls;jianjingcela;jjcl;lashenbozicemian;lsbzcm;tijianjiajilashen;tjjjls;cetuijingbulashen;ctjbls
        1012|弹力带转体推肩|弹力绳旋转肩推;转身弹力带推举;弹力带转体过头推举;弹力绳转体推肩|band twisting overhead press;tanlidaizhuantituijian;tldzttj;tanlishengxuanzhuanjiantui;tlsxzjt;zhuanshentanlidaituiju;zstldtj;tanlidaizhuantiguotoutuiju;tldztgttj;tanlishengzhuantituijian;tlszttj
        0119|杠铃直立划船（变式二）|杠铃直立提拉二式;杠铃提铃到胸变式二;杠铃直立划船 v. 2|barbell upright row v. 2;ganglingzhilihuachuanbianshier;glzlhcbse;ganglingzhilitilaershi;glzltles;ganglingtilingdaoxiongbianshier;gltldxbse;ganglingzhilihuachuanv2;glzlhcv2
        0121|杠铃直立划船（变式三）|杠铃直立提拉三式;杠铃提铃到胸变式三;杠铃直立划船 v. 3|barbell upright row v. 3;ganglingzhilihuachuanbianshisan;glzlhcbss;ganglingzhilitilasanshi;glzltlss;ganglingtilingdaoxiongbianshisan;gltldxbss;ganglingzhilihuachuanv3;glzlhcv3
        2271|拳击左勾拳|左钩拳;拳击左摆勾;左勾拳训练;左勾拳·拳击|left hook. boxing;quanjizuogouquan;qjzgq;zuogouquan;zgq;quanjizuobaigou;qjzbg;zuogouquanxunlian;zgqxl;zuogouquanquanji;zgqqj
        3697|跪姿绳索后束划船|跪姿面拉;跪姿绳索面拉;跪姿龙门架拉后束;跪姿脸拉;跪姿拉脸;拉力器跪姿肩后束划船（绳索）（男）;跪姿龙门架后束划船;跪姿拉力器后束划船|cable kneeling rear delt row (with rope) (male);guizishengsuohoushuhuachuan;gzsshshc;guizimianla;gzml;guizishengsuomianla;gzssml;guizilongmenjialahoushu;gzlmjlhs;guizilianla;gzll;guizilalian;laliqiguizijianhoushuhuachuanshengsuonan;llqgzjhshcssn;guizilongmenjiahoushuhuachuan;gzlmjhshc;guizilaliqihoushuhuachuan;gzllqhshc
        0287|哑铃阿诺德推举（变式）|阿诺推举变式;阿诺德肩推变式;哑铃旋转推肩;哑铃阿诺德推举 v.2|dumbbell arnold press v. 2;yalinganuodetuijubianshi;ylandtjbs;anuotuijubianshi;antjbs;anuodejiantuibianshi;andjtbs;yalingxuanzhuantuijian;ylxztj;yalinganuodetuijuv2;ylandtjv2
        2136|哑铃古巴推举（变式）|古巴肩推变式;古巴推变式;哑铃古巴旋转推;哑铃古巴推举 v. 2|dumbbell cuban press v. 2;yalinggubatuijubianshi;ylgbtjbs;gubajiantuibianshi;gbjtbs;gubatuibianshi;gbtbs;yalinggubaxuanzhuantui;ylgbxzt;yalinggubatuijuv2;ylgbtjv2
        0378|俯身哑铃后束飞鸟|俯身反飞鸟;哑铃后束飞鸟;俯身哑铃反向飞鸟;哑铃反飞;俯身飞鸟练后束|dumbbell rear fly;fushenyalinghoushufeiniao;fsylhsfn;fushenfanfeiniao;fsffn;yalinghoushufeiniao;ylhsfn;fushenyalingfanxiangfeiniao;fsylfxfn;yalingfanfei;ylff;fushenfeiniaolianhoushu;fsfnlhs
        1765|哑铃直立划船（背面）|哑铃直立提拉背面;哑铃提铃背面视角;哑铃直立划船（背面视角）|dumbbell upright row (back pov);yalingzhilihuachuanbeimian;ylzlhcbm;yalingzhilitilabeimian;ylzltlbm;yalingtilingbeimianshijiao;yltlbmsj;yalingzhilihuachuanbeimianshijiao;ylzlhcbmsj
        0445|EZ杠反重力推举|曲杆反重力肩推;曲杠俯卧推举;抗重力推举;曲杆反重力推举;曲杠反重力推举|ez barbell anti gravity press;ezgangfanzhonglituiju;ezgfzltj;quganfanzhonglijiantui;qgfzljt;qugangfuwotuiju;qgfwtj;kangzhonglituiju;kzltj;quganfanzhonglituiju;qgfzltj;qugangfanzhonglituiju
        0523|壶铃阿诺德推举|壶铃阿诺推;壶铃旋转肩推|kettlebell arnold press;hulinganuodetuiju;hlandtj;hulinganuotui;hlant;hulingxuanzhuanjiantui;hlxzjt
        0527|双壶铃挺举|双壶铃上挺;双手壶铃挺举;壶铃双臂挺举|kettlebell double jerk;shuanghulingtingju;shltj;shuanghulingshangting;shlst;shuangshouhulingtingju;sshltj;hulingshuangbitingju;hlsbtj
        0529|双壶铃抓举|双手壶铃抓举;双壶铃抓举过头;壶铃双臂抓举|kettlebell double snatch;shuanghulingzhuaju;shlzj;shuangshouhulingzhuaju;sshlzj;shuanghulingzhuajuguotou;shlzjgt;hulingshuangbizhuaju;hlsbzj
        0538|单臂壶铃挺举|单手壶铃上挺;单边壶铃挺举;壶铃单臂挺举;单手壶铃挺举|kettlebell one arm jerk;danbihulingtingju;dbhltj;danshouhulingshangting;dshlst;danbianhulingtingju;hulingdanbitingju;hldbtj;danshouhulingtingju;dshltj
        0539|单臂壶铃侧向推举|壶铃单手侧推;单臂壶铃侧向肩推;壶铃单臂侧向军式推举;单手壶铃侧向推举|kettlebell one arm military press to the side;danbihulingcexiangtuiju;dbhlcxtj;hulingdanshoucetui;hldsct;danbihulingcexiangjiantui;dbhlcxjt;hulingdanbicexiangjunshituiju;hldbcxjstj;danshouhulingcexiangtuiju;dshlcxtj
        0543|壶铃海盗式推举|海盗推;壶铃海盗肩推;壶铃海盗式上举|kettlebell pirate supper legs;hulinghaidaoshituiju;hlhdstj;haidaotui;hdt;hulinghaidaojiantui;hlhdjt;hulinghaidaoshishangju;hlhdssj
        1438|坐姿双壶铃肩推|坐姿壶铃双臂推举;坐姿双壶铃严格推;壶铃坐姿双臂军式推举|kettlebell seated two arm military press;zuozishuanghulingjiantui;zzshljt;zuozihulingshuangbituiju;zzhlsbtj;zuozishuanghulingyangetui;zzshlygt;hulingzuozishuangbijunshituiju;hlzzsbjstj
        0547|壶铃跷跷板推举|壶铃交替推举;壶铃翘翘板推举|kettlebell seesaw press;hulingqiaoqiaobantuiju;hlqqbtj;hulingjiaotituiju;hljttj
        0869|器械肩推（变式二）|推肩机二式;固定器械推肩变式二;固定器械肩推 v.2|lever shoulder press v. 2;qixiejiantuibianshier;qxjtbse;tuijianjiershi;tjjes;gudingqixietuijianbianshier;gdqxtjbse;gudingqixiejiantuiv2;gdqxjtv2
        2318|器械肩推（变式三）|推肩机三式;固定器械推肩变式三;固定器械肩推 v.3|lever shoulder press v. 3;qixiejiantuibianshisan;qxjtbss;tuijianjisanshi;tjjss;gudingqixietuijianbianshisan;gdqxtjbss;gudingqixiejiantuiv3;gdqxjtv3
        0747|史密斯颈后推举|史密斯颈后肩推;史密斯机脑后推肩;史密斯机颈后推举|smith behind neck press;shimisijinghoutuiju;smsjhtj;shimisijinghoujiantui;smsjhjt;shimisijinaohoutuijian;smsjnhtj;shimisijijinghoutuiju;smsjjhtj
        0772|站姿史密斯颈后推举|史密斯站姿脑后肩推;站姿史密斯颈后推肩;史密斯机站姿颈后军式推举|smith standing behind head military press;zhanzishimisijinghoutuiju;zzsmsjhtj;shimisizhanzinaohoujiantui;smszznhjt;zhanzishimisijinghoutuijian;shimisijizhanzijinghoujunshituiju;smsjzzjhjstj
        3641|负重跪姿摆臂上步|跪姿上步摆举;负重跪姿摆动上步;负重跪姿摆荡上步|weighted kneeling step with swing;fuzhongguizibaibishangbu;fzgzbbsb;guizishangbubaiju;gzsbbj;fuzhongguizibaidongshangbu;fzgzbdsb;fuzhongguizibaidangshangbu
        0844|负重手臂绕环|负重绕肩;负重手臂画圈;负重绕臂|weighted round arm;fuzhongshoubiraohuan;fzsbrh;fuzhongraojian;fzrj;fuzhongshoubihuaquan;fzsbhq;fuzhongraobi;fzrb
        0018|毛巾辅助站姿臂屈伸|毛巾三头伸展;站姿毛巾过顶臂屈伸;助力站姿肱三头肌伸展（毛巾）;毛巾辅助站姿屈臂伸|assisted standing triceps extension (with towel);maojinfuzhuzhanzibiqushen;mjfzzzbqs;maojinsantoushenzhan;mjstsz;zhanzimaojinguodingbiqushen;zzmjgdbqs;zhulizhanzigongsantoujishenzhanmaojin;zlzzgstjszmj;maojinfuzhuzhanziqubishen;mjfzzzqbs
        0986|弹力带单臂高位弯举|单手弹力绳过顶弯举;弹力带单边秀二头;弹力带单臂过头二头弯举;弹力带单手高位弯举;弹力绳单臂高位弯举|band one arm overhead biceps curl;tanlidaidanbigaoweiwanju;tlddbgwwj;danshoutanlishengguodingwanju;dstlsgdwj;tanlidaidanbianxiuertou;tlddbxet;tanlidaidanbiguotouertouwanju;tlddbgtetwj;tanlidaidanshougaoweiwanju;tlddsgwwj;tanlishengdanbigaoweiwanju;tlsdbgwwj
        0023|杠铃交替二头弯举|交替杠铃弯举;杠铃轮流弯举;杠铃交替弯举|barbell alternate biceps curl;ganglingjiaotiertouwanju;gljtetwj;jiaotiganglingwanju;jtglwj;ganglinglunliuwanju;glllwj;ganglingjiaotiwanju;gljtwj
        2407|臂托板杠铃弯举|杠铃臂托弯举;二头板杠铃弯举;阿诺德弯举板杠铃;杠铃弯举（臂力板）|barbell biceps curl (with arm blaster);bituobanganglingwanju;btbglwj;ganglingbituowanju;glbtwj;ertoubanganglingwanju;etbglwj;anuodewanjubangangling;andwjbgl;ganglingwanjubiliban;glwjblb
        0035|下斜杠铃窄握碎颅推|下斜杠铃碎颅者;下斜窄距臂屈伸接卧推;杠铃下斜窄距颅骨粉碎者推举|barbell decline close grip to skull press;xiaxieganglingzhaiwosuilutui;xxglzwslt;xiaxieganglingsuiluzhe;xxglslz;xiaxiezhaijubiqushenjiewotui;xxzjbqsjwt;ganglingxiaxiezhaijulugufensuizhetuiju;glxxzjlgfsztj
        0048|上斜杠铃反握卧推|反手上斜杠铃推胸;杠铃上斜反握推举;上斜杠铃反手卧推|barbell incline reverse-grip press;shangxieganglingfanwowotui;sxglfwwt;fanshoushangxieganglingtuixiong;fssxgltx;ganglingshangxiefanwotuiju;glsxfwtj;shangxieganglingfanshouwotui;sxglfswt
        0052|杠铃JM卧推|JM推;JM卧推;杠铃JM推;JMpress;三头JM推;JM推举|barbell jm bench press;ganglingjmwotui;gljmwt;jmtui;jmt;jmwotui;jmwt;ganglingjmtui;gljmt;jmpress;santoujmtui;stjmt;jmtuiju;jmtj
        1720|杠铃仰卧颈后臂屈伸|杠铃仰卧过顶臂屈伸;颈后碎颅者;杠铃卧姿颈后肱三头肌伸展;杠铃仰卧颈后屈臂伸|barbell lying back of the head tricep extension;ganglingyangwojinghoubiqushen;glywjhbqs;ganglingyangwoguodingbiqushen;glywgdbqs;jinghousuiluzhe;jhslz;ganglingwozijinghougongsantoujishenzhan;glwzjhgstjsz;ganglingyangwojinghouqubishen;glywjhqbs
        0055|杠铃仰卧窄握推举|窄距杠铃卧推;三头窄推;杠铃窄握推胸;杠铃卧姿窄距推举|barbell lying close-grip press;ganglingyangwozhaiwotuiju;glywzwtj;zhaijuganglingwotui;zjglwt;santouzhaitui;stzt;ganglingzhaiwotuixiong;glzwtx;ganglingwozizhaijutuiju;glwzzjtj
        0056|杠铃仰卧窄握臂屈伸|窄握碎颅者;窄距杠铃仰卧臂屈伸;杠铃卧姿窄距肱三头肌伸展;杠铃仰卧窄握屈臂伸|barbell lying close-grip triceps extension;ganglingyangwozhaiwobiqushen;glywzwbqs;zhaiwosuiluzhe;zwslz;zhaijuganglingyangwobiqushen;zjglywbqs;ganglingwozizhaijugongsantoujishenzhan;glwzzjgstjsz;ganglingyangwozhaiwoqubishen;glywzwqbs
        0057|杠铃卧姿臂屈伸|仰卧杠铃屈臂伸;杠铃卧式三头伸展;杠铃卧姿屈臂伸|barbell lying extension;ganglingwozibiqushen;glwzbqs;yangwoganglingqubishen;ywglqbs;ganglingwoshisantoushenzhan;glwsstsz;ganglingwoziqubishen;glwzqbs
        0059|俯卧杠铃牧师凳弯举|趴姿杠铃托臂弯举;俯卧杠铃传教士弯举;杠铃卧姿牧师凳弯举|barbell lying preacher curl;fuwoganglingmushidengwanju;fwglmsdwj;paziganglingtuobiwanju;pzgltbwj;fuwoganglingchuanjiaoshiwanju;fwglcjswj;ganglingwozimushidengwanju;glwzmsdwj
        0061|仰卧杠铃臂屈伸|杠铃碎颅者;碎颅者;断头台臂屈伸;法式卧推;杠铃仰卧三头臂屈伸;skullcrusher;杠铃碎头者;杠铃卧姿肱三头肌屈伸;仰卧杠铃屈臂伸|barbell lying triceps extension;yangwoganglingbiqushen;ywglbqs;ganglingsuiluzhe;glslz;suiluzhe;slz;duantoutaibiqushen;dttbqs;fashiwotui;fswt;ganglingyangwosantoubiqushen;glywstbqs;skullcrusher;ganglingsuitouzhe;glstz;ganglingwozigongsantoujiqushen;glwzgstjqs;yangwoganglingqubishen;ywglqbs
        0065|单臂杠铃地板卧推|单手杠铃地推;杠铃单边地板推胸;杠铃单臂地板卧推;单手杠铃地板卧推|barbell one arm floor press;danbiganglingdibanwotui;dbgldbwt;danshouganglingditui;dsgldt;ganglingdanbiandibantuixiong;gldbdbtx;ganglingdanbidibanwotui;gldbdbwt;danshouganglingdibanwotui;dsgldbwt
        2187|反握窄距杠铃卧推|杠铃反手窄推;窄握反手卧推;杠铃反握窄距卧推;反手窄距杠铃卧推|barbell reverse close-grip bench press;fanwozhaijuganglingwotui;fwzjglwt;ganglingfanshouzhaitui;glfszt;zhaiwofanshouwotui;zwfswt;ganglingfanwozhaijuwotui;glfwzjwt;fanshouzhaijuganglingwotui;fszjglwt
        1721|杠铃反握仰卧臂屈伸|反握碎颅者;反手碎颅者;反握法式卧推;反握碎头者;杠铃反握碎颅者;杠铃反手仰卧臂屈伸;杠铃反握仰卧屈臂伸|barbell reverse grip skullcrusher;ganglingfanwoyangwobiqushen;glfwywbqs;fanwosuiluzhe;fwslz;fanshousuiluzhe;fsslz;fanwofashiwotui;fwfswt;fanwosuitouzhe;fwstz;ganglingfanwosuiluzhe;glfwslz;ganglingfanshouyangwobiqushen;glfsywbqs;ganglingfanwoyangwoqubishen;glfwywqbs
        1718|坐姿杠铃窄握颈后臂屈伸|坐姿窄握杠铃过顶臂屈伸;坐姿窄距杠铃法式推举;杠铃坐姿窄握颈后肱三头肌屈伸;坐姿杠铃窄握颈后屈臂伸|barbell seated close grip behind neck triceps extension;zuoziganglingzhaiwojinghoubiqushen;zzglzwjhbqs;zuozizhaiwoganglingguodingbiqushen;zzzwglgdbqs;zuozizhaijuganglingfashituiju;zzzjglfstj;ganglingzuozizhaiwojinghougongsantoujiqushen;glzzzwjhgstjqs;zuoziganglingzhaiwojinghouqubishen;zzglzwjhqbs
        0089|坐姿杠铃窄握集中弯举|坐姿窄距杠铃专注弯举;坐姿窄握杠铃二头弯举;杠铃坐姿窄距集中弯举|barbell seated close-grip concentration curl;zuoziganglingzhaiwojizhongwanju;zzglzwjzwj;zuozizhaijuganglingzhuanzhuwanju;zzzjglzzwj;zuozizhaiwoganglingertouwanju;zzzwgletwj;ganglingzuozizhaijujizhongwanju;glzzzjjzwj
        2414|站姿杠铃集中弯举|站立杠铃专注弯举;站姿杠铃集中二头;杠铃站姿集中弯举|barbell standing concentration curl;zhanziganglingjizhongwanju;zzgljzwj;zhanliganglingzhuanzhuwanju;zlglzzwj;zhanziganglingjizhongertou;zzgljzet;ganglingzhanzijizhongwanju;glzzjzwj
        0109|站姿杠铃过顶臂屈伸|站姿杠铃颈后臂屈伸;站立杠铃法式推举;站姿杠铃过头三头伸展;杠铃站姿过头臂屈伸;站姿杠铃过顶屈臂伸|barbell standing overhead triceps extension;zhanziganglingguodingbiqushen;zzglgdbqs;zhanziganglingjinghoubiqushen;zzgljhbqs;zhanliganglingfashituiju;zlglfstj;zhanziganglingguotousantoushenzhan;zzglgtstsz;ganglingzhanziguotoubiqushen;glzzgtbqs;zhanziganglingguodingqubishen;zzglgdqbs
        0110|站姿杠铃反握弯举|杠铃正手弯举;杠铃反向弯举;反手杠铃弯举;杠铃站姿反握弯举;站姿杠铃反手弯举|barbell standing reverse grip curl;zhanziganglingfanwowanju;zzglfwwj;ganglingzhengshouwanju;glzswj;ganglingfanxiangwanju;glfxwj;fanshouganglingwanju;fsglwj;ganglingzhanzifanwowanju;glzzfwwj;zhanziganglingfanshouwanju;zzglfswj
        1629|站姿杠铃宽握弯举|杠铃宽距弯举;宽握杠铃练二头;杠铃站姿宽握二头弯举|barbell standing wide grip biceps curl;zhanziganglingkuanwowanju;zzglkwwj;ganglingkuanjuwanju;glkjwj;kuanwoganglinglianertou;kwgllet;ganglingzhanzikuanwoertouwanju;glzzkwetwj
        1399|脚踩地凳上臂屈伸|凳上反撑;双脚落地凳上臂屈伸;椅子反撑;地面凳上臂屈伸;脚踩地凳上屈臂伸|bench dip on floor;jiaocaididengshangbiqushen;jcddsbqs;dengshangfancheng;dsfc;shuangjiaoluodidengshangbiqushen;sjlddsbqs;yizifancheng;yzfc;dimiandengshangbiqushen;dmdsbqs;jiaocaididengshangqubishen;jcddsqbs
        1770|腿作阻力集中弯举|用腿练二头;自重抬腿弯举;腿阻力弯举;腿部集中二头弯举|biceps leg concentration curl;tuizuozulijizhongwanju;tzzljzwj;yongtuilianertou;ytlet;zizhongtaituiwanju;zzttwj;tuizuliwanju;tzlwj;tuibujizhongertouwanju;tbjzetwj
        0139|窄握二头引体向上|窄距二头引体;窄握引体练二头;窄距二头引体向上|biceps narrow pull-ups;zhaiwoertouyintixiangshang;zwetytxs;zhaijuertouyinti;zjetyt;zhaiwoyintilianertou;zwytlet;zhaijuertouyintixiangshang;zjetytxs
        0140|二头肌引体向上|二头引体;引体向上练二头;二头引体向上|biceps pull-up;ertoujiyintixiangshang;etjytxs;ertouyinti;etyt;yintixiangshanglianertou;ytxslet;ertouyintixiangshang;etytxs
        0137|自重支撑臂屈伸|徒手身体上推;自重三头撑;bodyup;身体上推;自重支撑屈臂伸|body-up;zizhongzhichengbiqushen;zzzcbqs;tushoushentishangtui;tsstst;zizhongsantoucheng;zzstc;bodyup;shentishangtui;stst;zizhongzhichengqubishen;zzzcqbs
        1769|侧卧自重弯举|侧躺练二头;侧卧自重二头弯举;侧卧徒手二头弯举|bodyweight side lying biceps curl;cewozizhongwanju;cwzzwj;cetanglianertou;ctlet;cewozizhongertouwanju;cwzzetwj;cewotushouertouwanju;cwtsetwj
        3287|肘撑臂屈伸|肘屈伸;肘撑双杠;肘部屈伸;肘部臂屈伸;肘撑屈臂伸|elbow dips;zhouchengbiqushen;zcbqs;zhouqushen;zqs;zhouchengshuanggang;zcsg;zhoubuqushen;zbqs;zhoububiqushen;zbbqs;zhouchengqubishen;zcqbs
        3302|手倒立|倒立;直臂倒立;双手倒立;街健倒立;handstand;徒手倒立|handstand;shoudaoli;sdl;daoli;dl;zhibidaoli;zbdl;shuangshoudaoli;ssdl;jiejiandaoli;jjdl;tushoudaoli;tsdl
        0471|倒立撑|倒立俯卧撑;倒立推肩;倒立下压;倒立俯撑;HSPU;倒立俯卧推|handstand push-up;daolicheng;dlc;daolifuwocheng;dlfwc;daolituijian;dltj;daolixiaya;dlxy;daolifucheng;dlfc;hspu;daolifuwotui;dlfwt
        3289|双杠不可能臂屈伸|不可能撑;不可能双杠臂屈伸;不可能屈臂撑;impossibledip;不可能臂屈伸;双杠不可能屈臂伸|impossible dips;shuanggangbukenengbiqushen;sgbknbqs;bukenengcheng;bknc;bukenengshuanggangbiqushen;bknsgbqs;bukenengqubicheng;bknqbc;impossibledip;bukenengbiqushen;bknbqs;shuanggangbukenengqubishen;sgbknqbs
        0639|单臂臂屈伸|单手臂屈伸;单臂撑体;单边臂屈伸;单臂屈臂伸|one arm dip;danbibiqushen;dbbqs;danshoubiqushen;dsbqs;danbichengti;dbct;danbianbiqushen;danbiqubishen;dbqbs
        1467|前臂俯卧撑|肘撑俯卧撑;小臂俯卧撑;斯芬克斯俯卧撑;狮身人面俯卧撑;前臂伏地挺身|push-up on lower arms;qianbifuwocheng;qbfwc;zhouchengfuwocheng;zcfwc;xiaobifuwocheng;xbfwc;sifenkesifuwocheng;sfksfwc;shishenrenmianfuwocheng;ssrmfwc;qianbifuditingshen;qbfdts
        0672|反向双杠臂屈伸|反向撑体;反向双杠撑;反向臂屈伸;反向双杠屈臂伸|reverse dip;fanxiangshuanggangbiqushen;fxsgbqs;fanxiangchengti;fxct;fanxiangshuanggangcheng;fxsgc;fanxiangbiqushen;fxbqs;fanxiangshuanggangqubishen;fxsgqbs
        3291|分腿慢起倒立|分腿压上倒立;斯塔尔德倒立;斯塔尔德推起;stalderpress;分腿起倒立;施塔尔德推|stalder press;fentuimanqidaoli;ftmqdl;fentuiyashangdaoli;ftysdl;sitaerdedaoli;steddl;sitaerdetuiqi;stedtq;stalderpress;fentuiqidaoli;ftqdl;shitaerdetui;stedt
        1753|三凳臂屈伸|三凳反撑;三张凳子臂屈伸;三凳屈臂伸|three bench dip;sandengbiqushen;sdbqs;sandengfancheng;sdfc;sanzhangdengzibiqushen;szdzbqs;sandengqubishen;sdqbs
        0813|双凳臂屈伸|凳间臂屈伸;双凳反撑;双凳练三头;肱三头肌臂屈伸（双凳之间）;双凳屈臂伸|triceps dip (between benches);shuangdengbiqushen;sdbqs;dengjianbiqushen;djbqs;shuangdengfancheng;sdfc;shuangdengliansantou;sdlst;gongsantoujibiqushenshuangdengzhijian;gstjbqssdzj;shuangdengqubishen;sdqbs
        0816|徒手三头推伸|自重三头推;徒手肱三头肌伸展;肱三头肌推举|triceps press;tushousantoutuishen;tsstts;zizhongsantoutui;zzstt;tushougongsantoujishenzhan;tsgstjsz;gongsantoujituiju;gstjtj
        0817|过头肱三头肌拉伸|三头肌拉伸;拉伸三头;手臂后侧拉伸;拜拜肉拉伸;肱三头肌拉伸|triceps stretch;guotougongsantoujilashen;gtgstjls;santoujilashen;stjls;lashensantou;lsst;shoubihoucelashen;sbhcls;baibairoulashen;bbrls;gongsantoujilashen;gstjls
        0149|绳索交替臂屈伸|龙门架交替三头伸展;绳索交替练三头;拉力器交替肱三头肌伸展;龙门架交替臂屈伸;拉力器交替臂屈伸;绳索交替屈臂伸|cable alternate triceps extension;shengsuojiaotibiqushen;ssjtbqs;longmenjiajiaotisantoushenzhan;lmjjtstsz;shengsuojiaotiliansantou;ssjtlst;laliqijiaotigongsantoujishenzhan;llqjtgstjsz;longmenjiajiaotibiqushen;lmjjtbqs;laliqijiaotibiqushen;llqjtbqs;shengsuojiaotiqubishen;ssjtqbs
        0152|膝上绳索集中臂屈伸|膝上绳索三头伸展;龙门架托膝臂屈伸;拉力器集中伸展（膝上）;膝上龙门架集中臂屈伸;膝上拉力器集中臂屈伸;膝上绳索集中屈臂伸|cable concentration extension (on knee);xishangshengsuojizhongbiqushen;xsssjzbqs;xishangshengsuosantoushenzhan;xsssstsz;longmenjiatuoxibiqushen;lmjtxbqs;laliqijizhongshenzhanxishang;llqjzszxs;xishanglongmenjiajizhongbiqushen;xslmjjzbqs;xishanglaliqijizhongbiqushen;xsllqjzbqs;xishangshengsuojizhongqubishen;xsssjzqbs
        0176|跪姿绳索臂屈伸|跪姿龙门架练三头;跪姿拉力器三头伸展;拉力器跪姿臂屈伸;跪姿龙门架臂屈伸;跪姿拉力器臂屈伸;跪姿绳索屈臂伸|cable kneeling triceps extension;guizishengsuobiqushen;gzssbqs;guizilongmenjialiansantou;gzlmjlst;guizilaliqisantoushenzhan;gzllqstsz;laliqiguizibiqushen;llqgzbqs;guizilongmenjiabiqushen;gzlmjbqs;guizilaliqibiqushen;gzllqbqs;guizishengsuoqubishen;gzssqbs
        0182|仰卧绳索窄握弯举|躺姿龙门架窄距弯举;绳索卧姿窄握二头;拉力器卧姿窄距弯举;仰卧龙门架窄握弯举;仰卧拉力器窄握弯举|cable lying close-grip curl;yangwoshengsuozhaiwowanju;ywsszwwj;tangzilongmenjiazhaijuwanju;tzlmjzjwj;shengsuowozizhaiwoertou;sswzzwet;laliqiwozizhaijuwanju;llqwzzjwj;yangwolongmenjiazhaiwowanju;ywlmjzwwj;yangwolaliqizhaiwowanju;ywllqzwwj
        0186|仰卧绳索臂屈伸（变式）|绳索碎颅者变式;龙门架卧姿三头伸展;拉力器卧姿臂屈伸 v. 2;仰卧龙门架臂屈伸（变式）;仰卧拉力器臂屈伸（变式）;仰卧绳索屈臂伸（变式）|cable lying triceps extension v. 2;yangwoshengsuobiqushenbianshi;ywssbqsbs;shengsuosuiluzhebianshi;ssslzbs;longmenjiawozisantoushenzhan;lmjwzstsz;laliqiwozibiqushenv2;llqwzbqsv2;yangwolongmenjiabiqushenbianshi;ywlmjbqsbs;yangwolaliqibiqushenbianshi;ywllqbqsbs;yangwoshengsuoqubishenbianshi;ywssqbsbs
        1635|绳索单臂反握牧师凳弯举|单手绳索反向托臂弯举;龙门架单臂反握传教士弯举;拉力器单臂反握牧师凳弯举;龙门架单臂反握牧师凳弯举;绳索单手反握牧师凳弯举;绳索单臂反手牧师凳弯举;绳索单臂反握传教士弯举|cable one arm reverse preacher curl;shengsuodanbifanwomushidengwanju;ssdbfwmsdwj;danshoushengsuofanxiangtuobiwanju;dsssfxtbwj;longmenjiadanbifanwochuanjiaoshiwanju;lmjdbfwcjswj;laliqidanbifanwomushidengwanju;llqdbfwmsdwj;longmenjiadanbifanwomushidengwanju;lmjdbfwmsdwj;shengsuodanshoufanwomushidengwanju;ssdsfwmsdwj;shengsuodanbifanshoumushidengwanju;ssdbfsmsdwj;shengsuodanbifanwochuanjiaoshiwanju;ssdbfwcjswj
        1637|瑜伽球绳索过顶弯举|瑞士球高位绳索弯举;瑜伽球龙门架过头弯举;拉力器健身球过顶弯举;健身球绳索过顶弯举;瑞士球绳索过顶弯举;瑜伽球龙门架过顶弯举;瑜伽球拉力器过顶弯举|cable overhead curl on exercise ball;yujiaqiushengsuoguodingwanju;yjqssgdwj;ruishiqiugaoweishengsuowanju;rsqgwsswj;yujiaqiulongmenjiaguotouwanju;yjqlmjgtwj;laliqijianshenqiuguodingwanju;llqjsqgdwj;jianshenqiushengsuoguodingwanju;jsqssgdwj;ruishiqiushengsuoguodingwanju;rsqssgdwj;yujiaqiulongmenjiaguodingwanju;yjqlmjgdwj;yujiaqiulaliqiguodingwanju;yjqllqgdwj
        1638|绳索下拉弯举|龙门架高位下拉弯举;高位下拉练二头;拉力器下拉二头弯举;龙门架下拉弯举;拉力器下拉弯举|cable pulldown bicep curl;shengsuoxialawanju;ssxlwj;longmenjiagaoweixialawanju;lmjgwxlwj;gaoweixialalianertou;gwxllet;laliqixialaertouwanju;llqxletwj;longmenjiaxialawanju;lmjxlwj;laliqixialawanju;llqxlwj
        0204|绳索后推|龙门架向后推;绳索三头后推;拉力器后推;龙门架后推|cable rear drive;shengsuohoutui;ssht;longmenjiaxianghoutui;lmjxht;shengsuosantouhoutui;ssstht;laliqihoutui;llqht;longmenjiahoutui;lmjht
        2406|臂托曲杠反握绳索下压|曲杆反手三头下压带臂托;臂托板反握曲杠下压;拉力器反握三头下压（Z杠）（配臂托）;臂托曲杠反握龙门架下压;臂托曲杠反握拉力器下压;臂托曲杠反手绳索下压|cable reverse grip triceps pushdown (sz-bar) (with arm blaster);bituoqugangfanwoshengsuoxiaya;btqgfwssxy;quganfanshousantouxiayadaibituo;qgfsstxydbt;bituobanfanwoqugangxiaya;btbfwqgxy;laliqifanwosantouxiayazgangpeibituo;llqfwstxyzgpbt;bituoqugangfanwolongmenjiaxiaya;btqgfwlmjxy;bituoqugangfanwolaliqixiaya;btqgfwllqxy;bituoqugangfanshoushengsuoxiaya;btqgfsssxy
        1725|上斜双头绳臂屈伸|上斜凳绳索三头伸展;上斜龙门架臂屈伸;上斜绳索三头臂屈伸;拉力器绳索上斜三头臂屈伸;上斜双头绳屈臂伸|cable rope incline tricep extension;shangxieshuangtoushengbiqushen;sxstsbqs;shangxiedengshengsuosantoushenzhan;sxdssstsz;shangxielongmenjiabiqushen;sxlmjbqs;shangxieshengsuosantoubiqushen;sxssstbqs;laliqishengsuoshangxiesantoubiqushen;llqsssxstbqs;shangxieshuangtoushengqubishen;sxstsqbs
        1640|单臂绳索锤式牧师凳弯举|单手绳索锤式托臂弯举;单臂龙门架传教士锤举;拉力器绳索单臂锤式牧师弯举;单臂龙门架锤式牧师凳弯举;单臂拉力器锤式牧师凳弯举;单手绳索锤式牧师凳弯举;单臂绳索锤式传教士弯举|cable rope one arm hammer preacher curl;danbishengsuochuishimushidengwanju;dbsscsmsdwj;danshoushengsuochuishituobiwanju;dssscstbwj;danbilongmenjiachuanjiaoshichuiju;dblmjcjscj;laliqishengsuodanbichuishimushiwanju;llqssdbcsmswj;danbilongmenjiachuishimushidengwanju;dblmjcsmsdwj;danbilaliqichuishimushidengwanju;dbllqcsmsdwj;danshoushengsuochuishimushidengwanju;dssscsmsdwj;danbishengsuochuishichuanjiaoshiwanju;dbsscscjswj
        1642|坐姿单臂绳索集中弯举|坐姿单手绳索专注弯举;坐姿龙门架单边集中弯举;拉力器坐姿单臂集中弯举;坐姿单臂龙门架集中弯举;坐姿单臂拉力器集中弯举;坐姿单手绳索集中弯举|cable seated one arm concentration curl;zuozidanbishengsuojizhongwanju;zzdbssjzwj;zuozidanshoushengsuozhuanzhuwanju;zzdssszzwj;zuozilongmenjiadanbianjizhongwanju;zzlmjdbjzwj;laliqizuozidanbijizhongwanju;llqzzdbjzwj;zuozidanbilongmenjiajizhongwanju;zzdblmjjzwj;zuozidanbilaliqijizhongwanju;zzdbllqjzwj;zuozidanshoushengsuojizhongwanju;zzdsssjzwj
        1643|坐姿绳索过顶弯举|坐姿龙门架高位弯举;坐姿绳索过头二头弯举;拉力器坐姿过顶弯举;坐姿龙门架过顶弯举;坐姿拉力器过顶弯举|cable seated overhead curl;zuozishengsuoguodingwanju;zzssgdwj;zuozilongmenjiagaoweiwanju;zzlmjgwwj;zuozishengsuoguotouertouwanju;zzssgtetwj;laliqizuoziguodingwanju;llqzzgdwj;zuozilongmenjiaguodingwanju;zzlmjgdwj;zuozilaliqiguodingwanju;zzllqgdwj
        1644|蹲姿绳索弯举|深蹲绳索弯举;龙门架蹲姿练二头;拉力器蹲姿弯举;蹲姿龙门架弯举;蹲姿拉力器弯举|cable squatting curl;dunzishengsuowanju;dzsswj;shendunshengsuowanju;sdsswj;longmenjiadunzilianertou;lmjdzlet;laliqidunziwanju;llqdzwj;dunzilongmenjiawanju;dzlmjwj;dunzilaliqiwanju;dzllqwj
        0229|站姿绳索内侧弯举|站立拉力器内弯举;龙门架内侧二头弯举;拉力器站姿内侧弯举;站姿龙门架内侧弯举;站姿拉力器内侧弯举|cable standing inner curl;zhanzishengsuoneicewanju;zzssncwj;zhanlilaliqineiwanju;zlllqnwj;longmenjianeiceertouwanju;lmjncetwj;laliqizhanzineicewanju;llqzzncwj;zhanzilongmenjianeicewanju;zzlmjncwj;zhanzilaliqineicewanju;zzllqncwj
        0231|站姿单臂绳索下压|单手绳索三头下压;龙门架单臂下压;单边绳索下压;拉力器站姿单臂肱三头肌下压;站姿单臂龙门架下压;站姿单臂拉力器下压;站姿单手绳索下压|cable standing one arm triceps extension;zhanzidanbishengsuoxiaya;zzdbssxy;danshoushengsuosantouxiaya;dsssstxy;longmenjiadanbixiaya;lmjdbxy;danbianshengsuoxiaya;dbssxy;laliqizhanzidanbigongsantoujixiaya;llqzzdbgstjxy;zhanzidanbilongmenjiaxiaya;zzdblmjxy;zhanzidanbilaliqixiaya;zzdbllqxy;zhanzidanshoushengsuoxiaya;zzdsssxy
        0232|站姿双头绳下拉|龙门架双头绳下拉;站姿绳索下拉;拉力器站姿下拉（绳索手柄）|cable standing pulldown (with rope);zhanzishuangtoushengxiala;zzstsxl;longmenjiashuangtoushengxiala;lmjstsxl;zhanzishengsuoxiala;zzssxl;laliqizhanzixialashengsuoshoubing;llqzzxlsssb
        1727|站姿单臂反握绳索过顶臂屈伸|反手单边绳索颈后臂屈伸;龙门架单手反握过头三头伸展;拉力器站姿反握单臂过顶肱三头肌伸展;站姿单臂反握龙门架过顶臂屈伸;站姿单臂反握拉力器过顶臂屈伸;站姿单手反握绳索过顶臂屈伸;站姿单臂反手绳索过顶臂屈伸;站姿单臂反握绳索过顶屈臂伸|cable standing reverse grip one arm overhead tricep extension;zhanzidanbifanwoshengsuoguodingbiqushen;zzdbfwssgdbqs;fanshoudanbianshengsuojinghoubiqushen;fsdbssjhbqs;longmenjiadanshoufanwoguotousantoushenzhan;lmjdsfwgtstsz;laliqizhanzifanwodanbiguodinggongsantoujishenzhan;llqzzfwdbgdgstjsz;zhanzidanbifanwolongmenjiaguodingbiqushen;zzdbfwlmjgdbqs;zhanzidanbifanwolaliqiguodingbiqushen;zzdbfwllqgdbqs;zhanzidanshoufanwoshengsuoguodingbiqushen;zzdsfwssgdbqs;zhanzidanbifanshoushengsuoguodingbiqushen;zzdbfsssgdbqs;zhanzidanbifanwoshengsuoguodingqubishen;zzdbfwssgdqbs
        2405|臂托V把绳索下压|V杆三头下压带臂托;V型把手下压臂托板;拉力器肱三头肌下压（V把）（配臂托板）;臂托V把龙门架下压;臂托V把拉力器下压|cable triceps pushdown (v-bar) (with arm blaster);bituovbashengsuoxiaya;btvbssxy;vgansantouxiayadaibituo;vgstxydbt;vxingbashouxiayabituoban;vxbsxybtb;laliqigongsantoujixiayavbapeibituoban;llqgstjxyvbpbtb;bituovbalongmenjiaxiaya;btvblmjxy;bituovbalaliqixiaya;btvbllqxy
        1645|上斜凳双臂绳索弯举|上斜龙门架双手弯举;斜板绳索练二头;拉力器上斜双臂弯举;上斜凳双臂龙门架弯举;上斜凳双臂拉力器弯举|cable two arm curl on incline bench;shangxiedengshuangbishengsuowanju;sxdsbsswj;shangxielongmenjiashuangshouwanju;sxlmjsswj;xiebanshengsuolianertou;xbsslet;laliqishangxieshuangbiwanju;llqsxsbwj;shangxiedengshuangbilongmenjiawanju;sxdsblmjwj;shangxiedengshuangbilaliqiwanju;sxdsbllqwj
        2403|臂托板哑铃交替弯举|臂托哑铃轮流弯举;二头板哑铃交替弯举;哑铃交替二头弯举（使用手臂训练板）|dumbbell alternate biceps curl (with arm blaster);bituobanyalingjiaotiwanju;btbyljtwj;bituoyalinglunliuwanju;btylllwj;ertoubanyalingjiaotiwanju;etbyljtwj;yalingjiaotiertouwanjushiyongshoubixunlianban;yljtetwjsysbxlb
        1649|瑜伽球抬腿哑铃交替弯举|瑞士球抬腿交替弯举;健身球单腿哑铃轮流弯举;哑铃交替二头弯举（健身球上抬腿）;健身球抬腿哑铃交替弯举;瑞士球抬腿哑铃交替弯举|dumbbell alternating bicep curl with leg raised on exercise ball;yujiaqiutaituiyalingjiaotiwanju;yjqttyljtwj;ruishiqiutaituijiaotiwanju;rsqttjtwj;jianshenqiudantuiyalinglunliuwanju;jsqdtylllwj;yalingjiaotiertouwanjujianshenqiushangtaitui;yljtetwjjsqstt;jianshenqiutaituiyalingjiaotiwanju;jsqttyljtwj;ruishiqiutaituiyalingjiaotiwanju;rsqttyljtwj
        1650|瑜伽球坐姿哑铃交替弯举|瑞士球坐姿交替弯举;健身球哑铃轮流弯举;哑铃健身球坐姿交替二头弯举;健身球坐姿哑铃交替弯举;瑞士球坐姿哑铃交替弯举|dumbbell alternating seated bicep curl on exercise ball;yujiaqiuzuoziyalingjiaotiwanju;yjqzzyljtwj;ruishiqiuzuozijiaotiwanju;rsqzzjtwj;jianshenqiuyalinglunliuwanju;jsqylllwj;yalingjianshenqiuzuozijiaotiertouwanju;yljsqzzjtetwj;jianshenqiuzuoziyalingjiaotiwanju;jsqzzyljtwj;ruishiqiuzuoziyalingjiaotiwanju;rsqzzyljtwj
        1651|保龄球式哑铃弓步弯举|哑铃箭步蹲弯举;保龄球弯举;哑铃二头弯举弓步（保龄球动作）|dumbbell bicep curl lunge with bowling motion;baolingqiushiyalinggongbuwanju;blqsylgbwj;yalingjianbudunwanju;yljbdwj;baolingqiuwanju;blqwj;yalingertouwanjugongbubaolingqiudongzuo;yletwjgbblqdz
        1652|瑜伽球抬腿哑铃弯举|瑞士球单脚支撑哑铃弯举;健身球抬腿练二头;哑铃健身球二头弯举（抬腿）;健身球抬腿哑铃弯举;瑞士球抬腿哑铃弯举|dumbbell bicep curl on exercise ball with leg raised;yujiaqiutaituiyalingwanju;yjqttylwj;ruishiqiudanjiaozhichengyalingwanju;rsqdjzcylwj;jianshenqiutaituilianertou;jsqttlet;yalingjianshenqiuertouwanjutaitui;yljsqetwjtt;jianshenqiutaituiyalingwanju;jsqttylwj;ruishiqiutaituiyalingwanju;rsqttylwj
        1653|单腿站姿哑铃弯举|金鸡独立弯举;鹤式弯举;单脚哑铃弯举;单腿平衡弯举;哑铃鹤立二头弯举;单脚站姿哑铃弯举|dumbbell bicep curl with stork stance;dantuizhanziyalingwanju;dtzzylwj;jinjiduliwanju;jjdlwj;heshiwanju;hswj;danjiaoyalingwanju;djylwj;dantuipinghengwanju;dtphwj;yalingheliertouwanju;ylhletwj;danjiaozhanziyalingwanju;djzzylwj
        1656|波速球V字坐姿哑铃弯举|BOSU球V坐弯举;半球V字弯举;哑铃V坐波速球弯举|dumbbell biceps curl v sit on bosu ball;bosuqiuvzizuoziyalingwanju;bsqvzzzylwj;bosuqiuvzuowanju;bosuqvzwj;banqiuvziwanju;bqvzwj;yalingvzuobosuqiuwanju;ylvzbsqwj
        1731|窄距哑铃卧推|哑铃窄推;窄握哑铃推胸;哑铃窄距练三头;哑铃窄距推举|dumbbell close grip press;zhaijuyalingwotui;zjylwt;yalingzhaitui;ylzt;zhaiwoyalingtuixiong;zwyltx;yalingzhaijuliansantou;ylzjlst;yalingzhaijutuiju;ylzjtj
        0296|窄距哑铃卧推（变式）|哑铃窄推变式;哑铃窄握卧推变式;哑铃窄距推举|dumbbell close-grip press;zhaijuyalingwotuibianshi;zjylwtbs;yalingzhaituibianshi;ylztbs;yalingzhaiwowotuibianshi;ylzwwtbs;yalingzhaijutuiju;ylzjtj
        1657|哑铃交叉锤式弯举（变式）|哑铃跨体锤举;对侧锤式弯举;交叉锤弯举变式;哑铃交叉锤式弯举 v. 2;哑铃交叉锤举（变式）|dumbbell cross body hammer curl v. 2;yalingjiaochachuishiwanjubianshi;yljccswjbs;yalingkuatichuiju;ylktcj;duicechuishiwanju;dccswj;jiaochachuiwanjubianshi;jccwjbs;yalingjiaochachuishiwanjuv2;yljccswjv2;yalingjiaochachuijubianshi;yljccjbs
        1617|下斜单臂哑铃对握卧推|下斜哑铃单手锤式卧推;下斜单边中立握推胸;哑铃下斜单臂锤式推举;下斜单手哑铃对握卧推|dumbbell decline one arm hammer press;xiaxiedanbiyalingduiwowotui;xxdbyldwwt;xiaxieyalingdanshouchuishiwotui;xxyldscswt;xiaxiedanbianzhongliwotuixiong;xxdbzlwtx;yalingxiaxiedanbichuishituiju;ylxxdbcstj;xiaxiedanshouyalingduiwowotui;xxdsyldwwt
        1659|瑜伽球哑铃锤式弯举|瑞士球哑铃锤举;瑜伽球对握弯举;哑铃健身球锤式弯举;健身球哑铃锤式弯举;瑞士球哑铃锤式弯举;瑜伽球哑铃锤举|dumbbell hammer curl on exercise ball;yujiaqiuyalingchuishiwanju;yjqylcswj;ruishiqiuyalingchuiju;rsqylcj;yujiaqiuduiwowanju;yjqdwwj;yalingjianshenqiuchuishiwanju;yljsqcswj;jianshenqiuyalingchuishiwanju;jsqylcswj;ruishiqiuyalingchuishiwanju;rsqylcswj;yujiaqiuyalingchuiju;yjqylcj
        0312|哑铃锤式弯举（变式）|哑铃锤弯举变式;哑铃锤举变式;哑铃锤子弯举;哑铃锤式弯举 v. 2;哑铃锤举（变式）|dumbbell hammer curl v. 2;yalingchuishiwanjubianshi;ylcswjbs;yalingchuiwanjubianshi;ylcwjbs;yalingchuijubianshi;ylcjbs;yalingchuiziwanju;ylczwj;yalingchuishiwanjuv2;ylcswjv2
        2402|臂托板哑铃锤式弯举|哑铃臂托锤举;二头板对握弯举;哑铃锤式弯举（带臂托）;臂托板哑铃锤举|dumbbell hammer curls (with arm blaster);bituobanyalingchuishiwanju;btbylcswj;yalingbituochuiju;ylbtcj;ertoubanduiwowanju;etbdwwj;yalingchuishiwanjudaibituo;ylcswjdbt;bituobanyalingchuiju;btbylcj
        0317|上斜哑铃弯举（变式）|斜板哑铃弯举变式;上斜凳哑铃二头弯举;哑铃上斜弯举 v. 2|dumbbell incline curl v. 2;shangxieyalingwanjubianshi;sxylwjbs;xiebanyalingwanjubianshi;xbylwjbs;shangxiedengyalingertouwanju;sxdyletwj;yalingshangxiewanjuv2;ylsxwjv2
        1618|瑜伽球上斜哑铃对握卧推|瑞士球上斜哑铃锤式卧推;健身球上斜中立握推胸;健身球上哑铃上斜锤式卧推;健身球上斜哑铃对握卧推;瑞士球上斜哑铃对握卧推|dumbbell incline hammer press on exercise ball;yujiaqiushangxieyalingduiwowotui;yjqsxyldwwt;ruishiqiushangxieyalingchuishiwotui;rsqsxylcswt;jianshenqiushangxiezhongliwotuixiong;jsqsxzlwtx;jianshenqiushangyalingshangxiechuishiwotui;jsqsylsxcswt;jianshenqiushangxieyalingduiwowotui;jsqsxyldwwt;ruishiqiushangxieyalingduiwowotui;rsqsxyldwwt
        1620|瑜伽球上斜单臂哑铃对握卧推|瑞士球单手上斜锤式卧推;健身球单边上斜对握推胸;健身球上哑铃上斜单臂锤式卧推;健身球上斜单臂哑铃对握卧推;瑞士球上斜单臂哑铃对握卧推;瑜伽球上斜单手哑铃对握卧推|dumbbell incline one arm hammer press on exercise ball;yujiaqiushangxiedanbiyalingduiwowotui;yjqsxdbyldwwt;ruishiqiudanshoushangxiechuishiwotui;rsqdssxcswt;jianshenqiudanbianshangxieduiwotuixiong;jsqdbsxdwtx;jianshenqiushangyalingshangxiedanbichuishiwotui;jsqsylsxdbcswt;jianshenqiushangxiedanbiyalingduiwowotui;jsqsxdbyldwwt;ruishiqiushangxiedanbiyalingduiwowotui;rsqsxdbyldwwt;yujiaqiushangxiedanshouyalingduiwowotui;yjqsxdsyldwwt
        1734|瑜伽球哑铃俯身臂屈伸|瑜伽球三头后踢;瑞士球哑铃后摆臂屈伸;健身球上哑铃俯身臂屈伸;健身球哑铃俯身臂屈伸;瑞士球哑铃俯身臂屈伸;瑜伽球哑铃俯身屈臂伸|dumbbell kickbacks on exercise ball;yujiaqiuyalingfushenbiqushen;yjqylfsbqs;yujiaqiusantouhouti;yjqstht;ruishiqiuyalinghoubaibiqushen;rsqylhbbqs;jianshenqiushangyalingfushenbiqushen;jsqsylfsbqs;jianshenqiuyalingfushenbiqushen;jsqylfsbqs;ruishiqiuyalingfushenbiqushen;rsqylfsbqs;yujiaqiuyalingfushenqubishen;yjqylfsqbs
        1660|瑜伽球跪姿哑铃弯举|瑞士球跪姿练二头;跪姿健身球弯举;健身球上跪姿哑铃二头弯举;健身球跪姿哑铃弯举;瑞士球跪姿哑铃弯举|dumbbell kneeling bicep curl exercise ball;yujiaqiuguiziyalingwanju;yjqgzylwj;ruishiqiuguizilianertou;rsqgzlet;guizijianshenqiuwanju;gzjsqwj;jianshenqiushangguiziyalingertouwanju;jsqsgzyletwj;jianshenqiuguiziyalingwanju;jsqgzylwj;ruishiqiuguiziyalingwanju;rsqgzylwj
        0338|哑铃仰卧肘推|哑铃卧姿肘部推举;仰卧哑铃三头肘推;哑铃卧姿肘推|dumbbell lying elbow press;yalingyangwozhoutui;ylywzt;yalingwozizhoubutuiju;ylwzzbtj;yangwoyalingsantouzhoutui;ywylstzt;yalingwozizhoutui;ylwzzt
        0353|瑜伽球单臂哑铃集中弯举|瑞士球单手专注弯举;健身球单边集中弯举;健身球哑铃单臂集中弯举;健身球单臂哑铃集中弯举;瑞士球单臂哑铃集中弯举;瑜伽球单手哑铃集中弯举|dumbbell one arm concentration curl (on stability ball);yujiaqiudanbiyalingjizhongwanju;yjqdbyljzwj;ruishiqiudanshouzhuanzhuwanju;rsqdszzwj;jianshenqiudanbianjizhongwanju;jsqdbjzwj;jianshenqiuyalingdanbijizhongwanju;jsqyldbjzwj;jianshenqiudanbiyalingjizhongwanju;jsqdbyljzwj;ruishiqiudanbiyalingjizhongwanju;rsqdbyljzwj;yujiaqiudanshouyalingjizhongwanju;yjqdsyljzwj
        1736|瑜伽球单臂哑铃法式推举|瑞士球单手颈后臂屈伸;瑜伽球单臂哑铃过顶臂屈伸;健身球哑铃单臂法式推举;健身球单臂哑铃法式推举;瑞士球单臂哑铃法式推举;瑜伽球单手哑铃法式推举|dumbbell one arm french press on exercise ball;yujiaqiudanbiyalingfashituiju;yjqdbylfstj;ruishiqiudanshoujinghoubiqushen;rsqdsjhbqs;yujiaqiudanbiyalingguodingbiqushen;yjqdbylgdbqs;jianshenqiuyalingdanbifashituiju;jsqyldbfstj;jianshenqiudanbiyalingfashituiju;jsqdbylfstj;ruishiqiudanbiyalingfashituiju;rsqdbylfstj;yujiaqiudanshouyalingfashituiju;yjqdsylfstj
        1621|瑜伽球单臂哑铃对握卧推|瑞士球单手哑铃锤式卧推;健身球单边中立握推胸;健身球哑铃单臂锤式推举;健身球单臂哑铃对握卧推;瑞士球单臂哑铃对握卧推;瑜伽球单手哑铃对握卧推|dumbbell one arm hammer press on exercise ball;yujiaqiudanbiyalingduiwowotui;yjqdbyldwwt;ruishiqiudanshouyalingchuishiwotui;rsqdsylcswt;jianshenqiudanbianzhongliwotuixiong;jsqdbzlwtx;jianshenqiuyalingdanbichuishituiju;jsqyldbcstj;jianshenqiudanbiyalingduiwowotui;jsqdbyldwwt;ruishiqiudanbiyalingduiwowotui;rsqdbyldwwt;yujiaqiudanshouyalingduiwowotui;yjqdsyldwwt
        1668|瑜伽球坐姿单臂哑铃弯举|瑞士球坐姿单手弯举;健身球单侧二头弯举;健身球哑铃单臂坐姿二头弯举;健身球坐姿单臂哑铃弯举;瑞士球坐姿单臂哑铃弯举;瑜伽球坐姿单手哑铃弯举|dumbbell one arm seated bicep curl on exercise ball;yujiaqiuzuozidanbiyalingwanju;yjqzzdbylwj;ruishiqiuzuozidanshouwanju;rsqzzdswj;jianshenqiudanceertouwanju;jsqdcetwj;jianshenqiuyalingdanbizuoziertouwanju;jsqyldbzzetwj;jianshenqiuzuozidanbiyalingwanju;jsqzzdbylwj;ruishiqiuzuozidanbiyalingwanju;rsqzzdbylwj;yujiaqiuzuozidanshouyalingwanju;yjqzzdsylwj
        1673|瑜伽球哑铃托臂弯举|瑞士球哑铃牧师弯举;瑜伽球传教士弯举;健身球上哑铃牧师凳弯举;健身球哑铃托臂弯举;瑞士球哑铃托臂弯举|dumbbell preacher curl over exercise ball;yujiaqiuyalingtuobiwanju;yjqyltbwj;ruishiqiuyalingmushiwanju;rsqylmswj;yujiaqiuchuanjiaoshiwanju;yjqcjswj;jianshenqiushangyalingmushidengwanju;jsqsylmsdwj;jianshenqiuyalingtuobiwanju;jsqyltbwj;ruishiqiuyalingtuobiwanju;rsqyltbwj
        1676|瑜伽球坐姿交替锤式弯举|瑞士球交替哑铃锤举;健身球坐姿交替对握弯举;健身球上哑铃坐姿交替锤式弯举;健身球坐姿交替锤式弯举;瑞士球坐姿交替锤式弯举;瑜伽球坐姿交替锤举|dumbbell seated alternate hammer curl on exercise ball;yujiaqiuzuozijiaotichuishiwanju;yjqzzjtcswj;ruishiqiujiaotiyalingchuiju;rsqjtylcj;jianshenqiuzuozijiaotiduiwowanju;jsqzzjtdwwj;jianshenqiushangyalingzuozijiaotichuishiwanju;jsqsylzzjtcswj;jianshenqiuzuozijiaotichuishiwanju;jsqzzjtcswj;ruishiqiuzuozijiaotichuishiwanju;rsqzzjtcswj;yujiaqiuzuozijiaotichuiju;yjqzzjtcj
        1737|坐姿哑铃俯身臂屈伸|坐姿哑铃三头后踢;坐姿俯身哑铃后摆;哑铃坐姿俯身肱三头肌伸展;坐姿哑铃俯身屈臂伸|dumbbell seated bent over triceps extension;zuoziyalingfushenbiqushen;zzylfsbqs;zuoziyalingsantouhouti;zzylstht;zuozifushenyalinghoubai;zzfsylhb;yalingzuozifushengongsantoujishenzhan;ylzzfsgstjsz;zuoziyalingfushenqubishen;zzylfsqbs
        0390|瑜伽球坐姿哑铃弯举|瑞士球坐姿二头弯举;坐球哑铃弯举;哑铃坐姿二头弯举（健身球上）;健身球坐姿哑铃弯举;瑞士球坐姿哑铃弯举|dumbbell seated biceps curl (on stability ball);yujiaqiuzuoziyalingwanju;yjqzzylwj;ruishiqiuzuoziertouwanju;rsqzzetwj;zuoqiuyalingwanju;zqylwj;yalingzuoziertouwanjujianshenqiushang;ylzzetwjjsqs;jianshenqiuzuoziyalingwanju;jsqzzylwj;ruishiqiuzuoziyalingwanju;rsqzzylwj
        3547|坐姿哑铃弯举接推肩|坐姿哑铃弯举推举;坐姿二头弯举加肩推;哑铃坐姿二头弯举接肩推|dumbbell seated biceps curl to shoulder press;zuoziyalingwanjujietuijian;zzylwjjtj;zuoziyalingwanjutuiju;zzylwjtj;zuoziertouwanjujiajiantui;zzetwjjjt;yalingzuoziertouwanjujiejiantui;ylzzetwjjjt
        1679|瑜伽球坐姿抬腿单臂哑铃弯举|瑞士球单手抬腿弯举;坐姿单腿支撑单边弯举;健身球上抬腿坐姿哑铃单臂二头弯举;健身球坐姿抬腿单臂哑铃弯举;瑞士球坐姿抬腿单臂哑铃弯举;瑜伽球坐姿抬腿单手哑铃弯举|dumbbell seated one arm bicep curl on exercise ball with leg raised;yujiaqiuzuozitaituidanbiyalingwanju;yjqzzttdbylwj;ruishiqiudanshoutaituiwanju;rsqdsttwj;zuozidantuizhichengdanbianwanju;zzdtzcdbwj;jianshenqiushangtaituizuoziyalingdanbiertouwanju;jsqsttzzyldbetwj;jianshenqiuzuozitaituidanbiyalingwanju;jsqzzttdbylwj;ruishiqiuzuozitaituidanbiyalingwanju;rsqzzttdbylwj;yujiaqiuzuozitaituidanshouyalingwanju;yjqzzttdsylwj
        2188|坐姿双手哑铃颈后臂屈伸|坐姿哑铃过顶臂屈伸;坐姿单哑铃法式推举;坐姿双手托铃练三头;坐姿哑铃肱三头肌伸展;坐姿双手哑铃颈后屈臂伸|dumbbell seated triceps extension;zuozishuangshouyalingjinghoubiqushen;zzssyljhbqs;zuoziyalingguodingbiqushen;zzylgdbqs;zuozidanyalingfashituiju;zzdylfstj;zuozishuangshoutuolingliansantou;zzsstllst;zuoziyalinggongsantoujishenzhan;zzylgstjsz;zuozishuangshouyalingjinghouqubishen;zzssyljhqbs
        3560|站姿交替锤式弯举接推举|交替锤举加肩推;站姿哑铃锤式弯举推肩;站姿哑铃交替锤式弯举加推举;站姿交替锤举接推举|dumbbell standing alternate hammer curl and press;zhanzijiaotichuishiwanjujietuiju;zzjtcswjjtj;jiaotichuijujiajiantui;jtcjjjt;zhanziyalingchuishiwanjutuijian;zzylcswjtj;zhanziyalingjiaotichuishiwanjujiatuiju;zzyljtcswjjtj;zhanzijiaotichuijujietuiju;zzjtcjjtj
        1739|站姿哑铃交替后踢臂屈伸|哑铃交替三头后踢;交替哑铃后摆臂屈伸;站姿哑铃交替肱三头肌后撑;站姿哑铃交替后踢屈臂伸|dumbbell standing alternating tricep kickback;zhanziyalingjiaotihoutibiqushen;zzyljthtbqs;yalingjiaotisantouhouti;yljtstht;jiaotiyalinghoubaibiqushen;jtylhbbqs;zhanziyalingjiaotigongsantoujihoucheng;zzyljtgstjhc;zhanziyalingjiaotihoutiqubishen;zzyljthtqbs
        1740|站姿单臂哑铃俯身臂屈伸|单手哑铃三头后踢;单臂俯身哑铃后摆;单边哑铃后屈伸;站姿俯身哑铃单臂肱三头肌伸展;站姿单手哑铃俯身臂屈伸;站姿单臂哑铃俯身屈臂伸|dumbbell standing bent over one arm triceps extension;zhanzidanbiyalingfushenbiqushen;zzdbylfsbqs;danshouyalingsantouhouti;dsylstht;danbifushenyalinghoubai;dbfsylhb;danbianyalinghouqushen;dbylhqs;zhanzifushenyalingdanbigongsantoujishenzhan;zzfsyldbgstjsz;zhanzidanshouyalingfushenbiqushen;zzdsylfsbqs;zhanzidanbiyalingfushenqubishen;zzdbylfsqbs
        1741|站姿双臂哑铃俯身臂屈伸|双手哑铃三头后踢;俯身双臂哑铃后摆;站姿俯身哑铃双臂肱三头肌伸展;站姿双臂哑铃俯身屈臂伸|dumbbell standing bent over two arm triceps extension;zhanzishuangbiyalingfushenbiqushen;zzsbylfsbqs;shuangshouyalingsantouhouti;ssylstht;fushenshuangbiyalinghoubai;fssbylhb;zhanzifushenyalingshuangbigongsantoujishenzhan;zzfsylsbgstjsz;zhanzishuangbiyalingfushenqubishen;zzsbylfsqbs
        2321|站姿哑铃内侧弯举（变式）|哑铃内弯举变式;站立内侧二头弯举;站姿哑铃内侧二头弯举 v. 2|dumbbell standing inner biceps curl v. 2;zhanziyalingneicewanjubianshi;zzylncwjbs;yalingneiwanjubianshi;ylnwjbs;zhanlineiceertouwanju;zlncetwj;zhanziyalingneiceertouwanjuv2;zzylncetwjv2
        0423|站姿单臂哑铃颈后臂屈伸|站姿单手哑铃过顶臂屈伸;单臂哑铃法式推举;单手哑铃颈后练三头;站姿哑铃单臂伸展;站姿单手哑铃颈后臂屈伸;站姿单臂哑铃颈后屈臂伸|dumbbell standing one arm extension;zhanzidanbiyalingjinghoubiqushen;zzdbyljhbqs;zhanzidanshouyalingguodingbiqushen;zzdsylgdbqs;danbiyalingfashituiju;dbylfstj;danshouyalingjinghouliansantou;dsyljhlst;zhanziyalingdanbishenzhan;zzyldbsz;zhanzidanshouyalingjinghoubiqushen;zzdsyljhbqs;zhanzidanbiyalingjinghouqubishen;zzdbyljhqbs
        0436|哑铃泰特推举|泰特推;泰特卧推;哑铃泰特臂屈伸;TatePress;塔特推举|dumbbell tate press;yalingtaitetuiju;yltttj;taitetui;ttt;taitewotui;ttwt;yalingtaitebiqushen;ylttbqs;tatepress;tatetuiju;tttj
        1746|瑜伽球仰卧哑铃臂屈伸|瑞士球哑铃碎颅者;健身球卧姿哑铃三头伸展;仰卧健身球哑铃肱三头肌臂屈伸;健身球仰卧哑铃臂屈伸;瑞士球仰卧哑铃臂屈伸;瑜伽球仰卧哑铃屈臂伸|exercise ball supine triceps extension;yujiaqiuyangwoyalingbiqushen;yjqywylbqs;ruishiqiuyalingsuiluzhe;rsqylslz;jianshenqiuwoziyalingsantoushenzhan;jsqwzylstsz;yangwojianshenqiuyalinggongsantoujibiqushen;ywjsqylgstjbqs;jianshenqiuyangwoyalingbiqushen;jsqywylbqs;ruishiqiuyangwoyalingbiqushen;rsqywylbqs;yujiaqiuyangwoyalingqubishen;yjqywylqbs
        1747|瑜伽球EZ杠法式推举|瑜伽球曲杠臂屈伸;瑞士球曲杆碎颅者;健身球曲杆仰卧臂屈伸;健身球EZ杠法式推举;瑞士球EZ杠法式推举;瑜伽球曲杠法式推举;瑜伽球曲杆法式推举|ez bar french press on exercise ball;yujiaqiuezgangfashituiju;yjqezgfstj;yujiaqiuqugangbiqushen;yjqqgbqs;ruishiqiuqugansuiluzhe;rsqqgslz;jianshenqiuquganyangwobiqushen;jsqqgywbqs;jianshenqiuezgangfashituiju;jsqezgfstj;ruishiqiuezgangfashituiju;rsqezgfstj;yujiaqiuqugangfashituiju;yjqqgfstj;yujiaqiuquganfashituiju
        1682|坐姿EZ杠窄握集中弯举|坐姿曲杆窄距专注弯举;曲杠坐姿窄握弯举;曲杆坐姿窄握集中弯举;坐姿曲杠窄握集中弯举;坐姿曲杆窄握集中弯举|ez bar seated close grip concentration curl;zuoziezgangzhaiwojizhongwanju;zzezgzwjzwj;zuoziquganzhaijuzhuanzhuwanju;zzqgzjzzwj;qugangzuozizhaiwowanju;qgzzzwwj;quganzuozizhaiwojizhongwanju;qgzzzwjzwj;zuoziqugangzhaiwojizhongwanju;zzqgzwjzwj;zuoziquganzhaiwojizhongwanju
        1627|EZ杠窄握牧师凳弯举|曲杠窄距托臂弯举;曲杆窄握传教士弯举;窄距曲杠牧师弯举;曲杆窄握牧师凳弯举;曲杠窄握牧师凳弯举;EZ杠窄握传教士弯举|ez barbell close grip preacher curl;ezgangzhaiwomushidengwanju;ezgzwmsdwj;qugangzhaijutuobiwanju;qgzjtbwj;quganzhaiwochuanjiaoshiwanju;qgzwcjswj;zhaijuqugangmushiwanju;zjqgmswj;quganzhaiwomushidengwanju;qgzwmsdwj;qugangzhaiwomushidengwanju;ezgangzhaiwochuanjiaoshiwanju;ezgzwcjswj
        0448|下斜EZ杠窄握面部推举|下斜曲杆窄距碎颅推;下斜曲杠面推;曲杆下斜窄握面部推举;下斜曲杠窄握面部推举;下斜曲杆窄握面部推举|ez barbell decline close grip face press;xiaxieezgangzhaiwomianbutuiju;xxezgzwmbtj;xiaxiequganzhaijusuilutui;xxqgzjslt;xiaxiequgangmiantui;xxqgmt;quganxiaxiezhaiwomianbutuiju;qgxxzwmbtj;xiaxiequgangzhaiwomianbutuiju;xxqgzwmbtj;xiaxiequganzhaiwomianbutuiju
        0450|EZ杠JM卧推|曲杠JM推;曲杆JM卧推;EZ杠JMpress;曲杆JM推举;曲杠JM卧推|ez barbell jm bench press;ezgangjmwotui;ezgjmwt;qugangjmtui;qgjmt;quganjmwotui;qgjmwt;ezgangjmpress;ezgjmpress;quganjmtuiju;qgjmtj;qugangjmwotui
        1628|EZ杠蜘蛛弯举|曲杆蜘蛛弯举;俯卧曲杠弯举;斜板趴姿EZ杠弯举;EZ杆蜘蛛弯举;曲杆俯身弯举|ez barbell spider curl;ezgangzhizhuwanju;ezgzzwj;quganzhizhuwanju;qgzzwj;fuwoqugangwanju;fwqgwj;xiebanpaziezgangwanju;xbpzezgwj;ezganzhizhuwanju;quganfushenwanju;qgfswj
        2404|臂托板EZ杠弯举|曲杠臂托弯举;二头板曲杆弯举;曲杆二头弯举（带手臂训练板）;臂托板曲杠弯举;臂托板曲杆弯举|ez-bar biceps curl (with arm blaster);bituobanezgangwanju;btbezgwj;qugangbituowanju;qgbtwj;ertoubanquganwanju;etbqgwj;quganertouwanjudaishoubixunlianban;qgetwjdsbxlb;bituobanqugangwanju;btbqgwj;bituobanquganwanju
        2432|EZ杠窄距卧推|曲杆窄推;曲杠窄握推胸;曲杆窄握卧推;曲杠窄距卧推;曲杆窄距卧推|ez-bar close-grip bench press;ezgangzhaijuwotui;ezgzjwt;quganzhaitui;qgzt;qugangzhaiwotuixiong;qgzwtx;quganzhaiwowotui;qgzwwt;qugangzhaijuwotui;qgzjwt;quganzhaijuwotui
        0525|壶铃悬垂底朝上翻举|倒壶铃高翻;壶铃底朝天上翻;壶铃倒立翻;壶铃悬垂位底朝上翻|kettlebell bottoms up clean from the hang position;hulingxuanchuidichaoshangfanju;hlxcdcsfj;daohulinggaofan;dhlgf;hulingdichaotianshangfan;hldctsf;hulingdaolifan;hldlf;hulingxuanchuiweidichaoshangfan;hlxcwdcsf
        0526|双壶铃交替悬垂高翻|双壶铃交替上翻;双壶铃交替翻铃;壶铃双交替悬垂翻|kettlebell double alternating hang clean;shuanghulingjiaotixuanchuigaofan;shljtxcgf;shuanghulingjiaotishangfan;shljtsf;shuanghulingjiaotifanling;shljtfl;hulingshuangjiaotixuanchuifan;hlsjtxcf
        0591|正握器械臂屈伸|器械正握下压;坐姿臂屈伸机正握;固定器械正握臂屈伸;正握器械屈臂伸|lever overhand triceps dip;zhengwoqixiebiqushen;zwqxbqs;qixiezhengwoxiaya;qxzwxy;zuozibiqushenjizhengwo;zzbqsjzw;gudingqixiezhengwobiqushen;gdqxzwbqs;zhengwoqixiequbishen;zwqxqbs
        1614|器械牧师凳弯举（变式）|牧师椅弯举机;器械托臂弯举变式;固定器械传教士弯举;固定器械牧师凳弯举 v.2;器械传教士弯举（变式）|lever preacher curl v. 2;qixiemushidengwanjubianshi;qxmsdwjbs;mushiyiwanjuji;msywjj;qixietuobiwanjubianshi;qxtbwjbs;gudingqixiechuanjiaoshiwanju;gdqxcjswj;gudingqixiemushidengwanjuv2;gdqxmsdwjv2;qixiechuanjiaoshiwanjubianshi;qxcjswjbs
        1616|器械反握牧师凳弯举|反握托臂弯举机;器械反向传教士弯举;固定器械反握牧师凳弯举;器械反手牧师凳弯举;器械反握传教士弯举|lever reverse grip preacher curl;qixiefanwomushidengwanju;qxfwmsdwj;fanwotuobiwanjuji;fwtbwjj;qixiefanxiangchuanjiaoshiwanju;qxfxcjswj;gudingqixiefanwomushidengwanju;gdqxfwmsdwj;qixiefanshoumushidengwanju;qxfsmsdwj;qixiefanwochuanjiaoshiwanju;qxfwcjswj
        1701|药球窄距俯卧撑|实心球窄距俯卧撑;药球窄手伏地挺身;药球窄距伏地挺身|medicine ball close grip push up;yaoqiuzhaijufuwocheng;yqzjfwc;shixinqiuzhaijufuwocheng;sxqzjfwc;yaoqiuzhaishoufuditingshen;yqzsfdts;yaoqiuzhaijufuditingshen;yqzjfdts
        1750|仰卧药球胸前上抛|仰卧实心球上抛;躺姿药球胸推抛;仰卧药球胸上抛;仰卧实心球胸前上抛|medicine ball supine chest throw;yangwoyaoqiuxiongqianshangpao;ywyqxqsp;yangwoshixinqiushangpao;ywsxqsp;tangziyaoqiuxiongtuipao;tzyqxtp;yangwoyaoqiuxiongshangpao;ywyqxsp;yangwoshixinqiuxiongqianshangpao;ywsxqxqsp
        0847|瑜伽球坐姿药球弯举|瑞士球药球二头弯举;健身球坐姿实心球弯举;药球坐姿二头弯举（健身球上）;健身球坐姿药球弯举;瑞士球坐姿药球弯举;瑜伽球坐姿实心球弯举|weighted seated bicep curl (on stability ball);yujiaqiuzuoziyaoqiuwanju;yjqzzyqwj;ruishiqiuyaoqiuertouwanju;rsqyqetwj;jianshenqiuzuozishixinqiuwanju;jsqzzsxqwj;yaoqiuzuoziertouwanjujianshenqiushang;yqzzetwjjsqs;jianshenqiuzuoziyaoqiuwanju;jsqzzyqwj;ruishiqiuzuoziyaoqiuwanju;rsqzzyqwj;yujiaqiuzuozishixinqiuwanju;yjqzzsxqwj
        0636|奥杆锤式弯举|奥杠锤举;奥林匹克杠铃对握弯举;奥林匹克杠铃锤式弯举;奥杆锤举|olympic barbell hammer curl;aoganchuishiwanju;agcswj;aogangchuiju;agcj;aolinpikeganglingduiwowanju;alpkgldwwj;aolinpikeganglingchuishiwanju;alpkglcswj;aoganchuiju
        0637|奥杆臂屈伸|奥杠三头伸展;奥林匹克杠铃练三头;奥林匹克杠铃臂屈伸;奥杆屈臂伸|olympic barbell triceps extension;aoganbiqushen;agbqs;aogangsantoushenzhan;agstsz;aolinpikeganglingliansantou;alpkgllst;aolinpikeganglingbiqushen;alpkglbqs;aoganqubishen;agqbs
        1683|史密斯杠铃弯举|史密斯练二头;史密斯机弯举;史密斯机二头弯举|smith machine bicep curl;shimisiganglingwanju;smsglwj;shimisilianertou;smslet;shimisijiwanju;smsjwj;shimisijiertouwanju;smsjetwj
        1625|史密斯下斜窄距卧推|史密斯下斜窄推;下斜史密斯窄握推胸;史密斯机下斜窄距卧推|smith machine decline close grip bench press;shimisixiaxiezhaijuwotui;smsxxzjwt;shimisixiaxiezhaitui;smsxxzt;xiaxieshimisizhaiwotuixiong;xxsmszwtx;shimisijixiaxiezhaijuwotui;smsjxxzjwt
        1752|史密斯上斜臂屈伸|上斜史密斯三头伸展;史密斯上斜碎颅者;史密斯机上斜肱三头肌伸展;史密斯上斜屈臂伸|smith machine incline tricep extension;shimisishangxiebiqushen;smssxbqs;shangxieshimisisantoushenzhan;sxsmsstsz;shimisishangxiesuiluzhe;smssxslz;shimisijishangxiegongsantoujishenzhan;smsjsxgstjsz;shimisishangxiequbishen;smssxqbs
        1744|瑜伽球臂屈伸|健身球反撑;瑞士球臂屈伸;健身球臂屈伸;瑜伽球屈臂伸|exercise ball dip;yujiaqiubiqushen;yjqbqs;jianshenqiufancheng;jsqfc;ruishiqiubiqushen;rsqbqs;jianshenqiubiqushen;jsqbqs;yujiaqiuqubishen;yjqqbs
        1745|瑜伽球坐姿三头肌拉伸|瑞士球坐姿手臂后侧拉伸;健身球坐姿拉三头;健身球坐姿肱三头肌拉伸;健身球坐姿三头肌拉伸;瑞士球坐姿三头肌拉伸|exercise ball seated triceps stretch;yujiaqiuzuozisantoujilashen;yjqzzstjls;ruishiqiuzuozishoubihoucelashen;rsqzzsbhcls;jianshenqiuzuozilasantou;jsqzzlst;jianshenqiuzuozigongsantoujilashen;jsqzzgstjls;jianshenqiuzuozisantoujilashen;jsqzzstjls;ruishiqiuzuozisantoujilashen;rsqzzstjls
        2328|瑜伽球窄距俯卧撑|瑞士球窄手伏地挺身;健身球窄距俯卧撑;瑞士球窄距俯卧撑;瑜伽球窄距伏地挺身|narrow push-up on exercise ball;yujiaqiuzhaijufuwocheng;yjqzjfwc;ruishiqiuzhaishoufuditingshen;rsqzsfdts;jianshenqiuzhaijufuwocheng;jsqzjfwc;ruishiqiuzhaijufuwocheng;rsqzjfwc;yujiaqiuzhaijufuditingshen;yjqzjfdts
        0853|站姿负重弯举|站立负重练二头;站立负重二头弯举;负重站姿弯举|weighted standing curl;zhanzifuzhongwanju;zzfzwj;zhanlifuzhonglianertou;zlfzlet;zhanlifuzhongertouwanju;zlfzetwj;fuzhongzhanziwanju;fzzzwj
        1754|负重三凳臂屈伸|负重三凳反撑;三张凳子负重臂屈伸;负重三凳屈臂伸|weighted three bench dips;fuzhongsandengbiqushen;fzsdbqs;fuzhongsandengfancheng;fzsdfc;sanzhangdengzifuzhongbiqushen;szdzfzbqs;fuzhongsandengqubishen;fzsdqbs
        1767|负重高双杠臂屈伸|负重双杠撑;加重双杠臂屈伸;双杠负重练三头;负重高双杠肱三头肌臂屈伸;负重高双杠屈臂伸|weighted triceps dip on high parallel bars;fuzhonggaoshuanggangbiqushen;fzgsgbqs;fuzhongshuanggangcheng;fzsgc;jiazhongshuanggangbiqushen;jzsgbqs;shuanggangfuzhongliansantou;sgfzlst;fuzhonggaoshuangganggongsantoujibiqushen;fzgsggstjbqs;fuzhonggaoshuanggangqubishen;fzgsgqbs
        0996|坐姿弹力带髋内旋|坐姿弹力绳髋关节内旋;弹力带坐姿转髋;弹力带坐姿髋内旋;坐姿弹力绳髋内旋|band seated hip internal rotation;zuozitanlidaikuanneixuan;zztldknx;zuozitanlishengkuanguanjieneixuan;zztlskgjnx;tanlidaizuozizhuankuan;tldzzzk;tanlidaizuozikuanneixuan;tldzzknx;zuozitanlishengkuanneixuan;zztlsknx
        1003|弹力带深蹲接划船|弹力绳蹲拉;深蹲弹力带拉背;弹力带深蹲划船;弹力带蹲起接划船;弹力绳深蹲接划船|band squat row;tanlidaishendunjiehuachuan;tldsdjhc;tanlishengdunla;tlsdl;shenduntanlidailabei;sdtldlb;tanlidaishendunhuachuan;tldsdhc;tanlidaidunqijiehuachuan;tlddqjhc;tanlishengshendunjiehuachuan;tlssdjhc
        1023|直背弹力带直腿硬拉|弹力绳直腿硬拉;弹力带直膝硬拉;弹力带直腿硬拉变式;弹力带直背直腿硬拉;直背弹力绳直腿硬拉|band straight back stiff leg deadlift;zhibeitanlidaizhituiyingla;zbtldztyl;tanlishengzhituiyingla;tlsztyl;tanlidaizhixiyingla;tldzxyl;tanlidaizhituiyinglabianshi;tldztylbs;tanlidaizhibeizhituiyingla;tldzbztyl;zhibeitanlishengzhituiyingla;zbtlsztyl
        0029|杠铃前蹲（举重握法）|翻腕前蹲;高翻握前蹲;举重式颈前深蹲;杠铃翻握前蹲|barbell clean-grip front squat;ganglingqiandunjuzhongwofa;glqdjzwf;fanwanqiandun;fwqd;gaofanwoqiandun;gfwqd;juzhongshijingqianshendun;jzsjqsd;ganglingfanwoqiandun;glfwqd
        0039|杠铃胸前深蹲|杠铃颈前深蹲;前置杠铃深蹲;前架深蹲;杠铃胸前前蹲;杠铃胸前蹲起|barbell front chest squat;ganglingxiongqianshendun;glxqsd;ganglingjingqianshendun;gljqsd;qianzhiganglingshendun;qzglsd;qianjiashendun;qjsd;ganglingxiongqianqiandun;glxqqd;ganglingxiongqiandunqi;glxqdq
        1461|杠铃全蹲（背面）|杠铃深蹲背面;深蹲后视角;全蹲背视图;杠铃深蹲（全蹲，背面视角）|barbell full squat (back pov);ganglingquandunbeimian;glqdbm;ganglingshendunbeimian;glsdbm;shendunhoushijiao;sdhsj;quandunbeishitu;qdbst;ganglingshendunquandunbeimianshijiao;glsdqdbmsj
        1462|杠铃全蹲（侧面）|杠铃深蹲侧面;深蹲侧视角;全蹲侧视图;杠铃深蹲（全蹲，侧面视角）|barbell full squat (side pov);ganglingquanduncemian;glqdcm;ganglingshenduncemian;glsdcm;shendunceshijiao;sdcsj;quandunceshitu;qdcst;ganglingshendunquanduncemianshijiao;glsdqdcmsj
        3562|凳上双腿杠铃臀桥|双脚架高杠铃臀桥;凳上杠铃臀推;杠铃双腿凳上臀桥（男）|barbell glute bridge two legs on bench (male);dengshangshuangtuiganglingtunqiao;dsstgltq;shuangjiaojiagaoganglingtunqiao;sjjggltq;dengshangganglingtuntui;dsgltt;ganglingshuangtuidengshangtunqiaonan;glstdstqn
        0058|仰卧杠铃挺髋|杠铃挺胯;仰卧杠铃顶髋;杠铃仰卧臀推;杠铃卧姿髋部上挺|barbell lying lifting (on hip);yangwoganglingtingkuan;ywgltk;ganglingtingkua;gltk;yangwoganglingdingkuan;ywgldk;ganglingyangwotuntui;glywtt;ganglingwozikuanbushangting;glwzkbst
        0077|杠铃后撤箭步蹲（变式）|杠铃反向弓步蹲变式;杠铃后退弓箭步;杠铃后弓步 v.2;杠铃后撤弓步蹲（变式）|barbell rear lunge v. 2;ganglinghouchejianbudunbianshi;glhcjbdbs;ganglingfanxianggongbudunbianshi;glfxgbdbs;ganglinghoutuigongjianbu;glhtgjb;ganglinghougongbuv2;glhgbv2;ganglinghouchegongbudunbianshi;glhcgbdbs
        0090|坐姿杠铃早安式|坐姿早安体前屈;坐姿杠铃鞠躬;坐姿早安躬身;坐姿早安式;杠铃坐姿早安式|barbell seated good morning;zuoziganglingzaoanshi;zzglzas;zuozizaoantiqianqu;zzzatqq;zuoziganglingjugong;zzgljg;zuozizaoangongshen;zzzags;zuozizaoanshi;zzzas;ganglingzuozizaoanshi;glzzzas
        0115|直腿杠铃早安式|直膝早安式;杠铃直腿躬身;直腿负重体前屈;杠铃直腿早安式|barbell stiff leg good morning;zhituiganglingzaoanshi;ztglzas;zhixizaoanshi;zxzas;ganglingzhituigongshen;glztgs;zhituifuzhongtiqianqu;ztfztqq;ganglingzhituizaoanshi;glztzas
        3214|双臂展开绕环触脚尖|展臂绕圈摸脚;体前屈展臂绕环;双臂张开环形触趾（男）|arms apart circular toe touch (male);shuangbizhankairaohuanchujiaojian;sbzkrhcjj;zhanbiraoquanmojiao;zbrqmj;tiqianquzhanbiraohuan;tqqzbrh;shuangbizhangkaihuanxingchuzhinan;sbzkhxczn
        3212|站立体前屈摸脚尖|站姿摸脚;直腿触脚尖;徒手触趾;基础触趾（男性）|basic toe touch (male);zhanlitiqianqumojiaojian;zltqqmjj;zhanzimojiao;zzmj;zhituichujiaojian;ztcjj;tushouchuzhi;tscz;jichuchuzhinanxing;jccznx
        0130|凳上伸髋|凳上抬髋;凳上臀部伸展;凳上髋伸展|bench hip extension;dengshangshenkuan;dssk;dengshangtaikuan;dstk;dengshangtunbushenzhan;dstbsz;dengshangkuanshenzhan;dsksz
        3639|仰卧屈膝扭转|躺姿屈膝转髋;仰卧屈膝左右摆腿;屈膝卧姿扭转（男）|bent knee lying twist (male);yangwoquxiniuzhuan;ywqxnz;tangziquxizhuankuan;tzqxzk;yangwoquxizuoyoubaitui;ywqxzybt;quxiwoziniuzhuannan;qxwznzn
        3218|双手相扣绕环触脚尖|十指相扣绕圈摸脚;扣手环形触趾;十指相扣环形触趾（男）|hands clasped circular toe touch (male);shuangshouxiangkouraohuanchujiaojian;ssxkrhcjj;shizhixiangkouraoquanmojiao;szxkrqmj;koushouhuanxingchuzhi;kshxcz;shizhixiangkouhuanxingchuzhinan;szxkhxczn
        3215|双手反扣绕环触脚尖|反扣手绕圈摸脚;反握环形触趾;反握相扣环形触趾（男）|hands reversed clasped circular toe touch (male);shuangshoufankouraohuanchujiaojian;ssfkrhcjj;fankoushouraoquanmojiao;fksrqmj;fanwohuanxingchuzhi;fwhxcz;fanwoxiangkouhuanxingchuzhinan;fwxkhxczn
        0513|跳跃深蹲（变式）|蹲跳变式;深蹲起跳;深蹲跳第二式;深蹲跳 V.2;跳跃蹲起（变式）|jump squat v. 2;tiaoyueshendunbianshi;tysdbs;duntiaobianshi;dtbs;shendunqitiao;sdqt;shenduntiaodiershi;sdtdes;shenduntiaov2;sdtv2;tiaoyuedunqibianshi;tydqbs
        0624|靠墙静蹲交替抬腿|靠墙坐高抬腿;靠墙静蹲踏步;靠墙静蹲抬膝;靠墙高抬腿坐|march sit (wall);kaoqiangjingdunjiaotitaitui;kqjdjttt;kaoqiangzuogaotaitui;kqzgtt;kaoqiangjingduntabu;kqjdtb;kaoqiangjingduntaixi;kqjdtx;kaoqianggaotaituizuo;kqgttz
        1476|徒手单腿深蹲|单脚深蹲;徒手手枪蹲;单腿蹲;自重手枪深蹲;手枪蹲;徒手单脚深蹲;徒手单腿蹲起|one leg squat;tushoudantuishendun;tsdtsd;danjiaoshendun;djsd;tushoushouqiangdun;tssqd;dantuidun;dtd;zizhongshouqiangshendun;zzsqsd;shouqiangdun;sqd;tushoudanjiaoshendun;tsdjsd;tushoudantuidunqi;tsdtdq
        0668|下斜臀桥|反向下斜桥;下斜挺髋;后下斜桥|rear decline bridge;xiaxietunqiao;xxtq;fanxiangxiaxieqiao;fxxxq;xiaxietingkuan;xxtk;houxiaxieqiao;hxxq
        3433|俯卧游泳打腿（变式）|游泳式交替踢腿;俯卧交替打水腿;游泳式踢腿 v.2（男）|swimmer kicks v. 2 (male);fuwoyouyongdatuibianshi;fwyydtbs;youyongshijiaotititui;yysjttt;fuwojiaotidashuitui;fwjtdst;youyongshitituiv2nan;yysttv2n
        1466|转体提髋|扭髋上提;旋转抬髋|twist hip lift;zhuantitikuan;zttk;niukuanshangti;nkst;xuanzhuantaikuan;xztk
        0295|哑铃高翻|哑铃上翻;哑铃翻至肩;哑铃翻铃|dumbbell clean;yalinggaofan;ylgf;yalingshangfan;ylsf;yalingfanzhijian;ylfzj;yalingfanling;ylfl
        3888|单臂哑铃抓举|单手哑铃抓举;单边哑铃抓举;哑铃一把抓;哑铃单臂抓举|dumbbell one arm snatch;danbiyalingzhuaju;dbylzj;danshouyalingzhuaju;dsylzj;danbianyalingzhuaju;yalingyibazhua;ylybz;yalingdanbizhuaju;yldbzj
        2808|哑铃相扑胯下拉|哑铃宽距胯下拉;相扑站姿哑铃穿胯;哑铃相扑拉过|dumbbell sumo pull through;yalingxiangpukuaxiala;ylxpkxl;yalingkuanjukuaxiala;ylkjkxl;xiangpuzhanziyalingchuankua;xpzzylck;yalingxiangpulaguo;ylxplg
        0536|壶铃箭步蹲胯下传递|壶铃弓步穿胯;壶铃弓箭步绕腿;壶铃弓步换手;壶铃弓步蹲胯下传递|kettlebell lunge pass through;hulingjianbudunkuaxiachuandi;hljbdkxcd;hulinggongbuchuankua;hlgbck;hulinggongjianburaotui;hlgjbrt;hulinggongbuhuanshou;hlgbhs;hulinggongbudunkuaxiachuandi;hlgbdkxcd
        0544|壶铃手枪蹲|壶铃单腿深蹲;壶铃单脚蹲;壶铃手枪式深蹲;壶铃手枪深蹲|kettlebell pistol squat;hulingshouqiangdun;hlsqd;hulingdantuishendun;hldtsd;hulingdanjiaodun;hldjd;hulingshouqiangshishendun;hlsqssd;hulingshouqiangshendun;hlsqsd
        0551|壶铃土耳其起立（深蹲式）|深蹲式土耳其起身;土耳其起立深蹲版;深蹲式TGU;壶铃土起深蹲式;土耳其起立深蹲式;壶铃土耳其起立（蹲起式）|kettlebell turkish get up (squat style);hulingtuerqiqilishendunshi;hlteqqlsds;shendunshituerqiqishen;sdsteqqs;tuerqiqilishendunban;teqqlsdb;shendunshitgu;sdstgu;hulingtuqishendunshi;hltqsds;tuerqiqilishendunshi;teqqlsds;hulingtuerqiqilidunqishi;hlteqqldqs
        2205|滚轮髋部及背阔肌拉伸|泡沫轴拉髋背;滚轮髋背拉伸;泡沫轴髋背阔肌拉伸|roller hip lat stretch;gunlunkuanbujibeikuojilashen;glkbjbkjls;paomozhoulakuanbei;pmzlkb;gunlunkuanbeilashen;glkbls;paomozhoukuanbeikuojilashen;pmzkbkjls
        1463|45度腿举（侧面）|斜板倒蹬侧面;45度倒蹬侧视角;侧面蹬腿机;45度雪橇机腿举（侧面视角）|sled 45° leg press (side pov);45dutuijucemian;45dtjcm;xiebandaodengcemian;xbddcm;45dudaodengceshijiao;45dddcsj;cemiandengtuiji;cmdtj;45duxueqiaojituijucemianshijiao;45dxqjtjcmsj
        1464|45度腿举（背面）|斜板倒蹬背面;45度倒蹬后视角;背面蹬腿机;45度雪橇机腿举（背面视角）|sled 45в° leg press (back pov);45dutuijubeimian;45dtjbm;xiebandaodengbeimian;xbddbm;45dudaodenghoushijiao;45dddhsj;beimiandengtuiji;bmdtj;45duxueqiaojituijubeimianshijiao;45dxqjtjbmsj
        0749|史密斯屈膝早安式|史密斯屈腿鞠躬;史密斯屈膝体前屈;史密斯机屈膝早安式|smith bent knee good morning;shimisiquxizaoanshi;smsqxzas;shimisiqutuijugong;smsqtjg;shimisiquxitiqianqu;smsqxtqq;shimisijiquxizaoanshi;smsjqxzas
        3281|史密斯全蹲|史密斯全程深蹲;史密斯机蹲到底;史密斯深蹲全幅;史密斯机全蹲|smith full squat;shimisiquandun;smsqd;shimisiquanchengshendun;smsqcsd;shimisijidundaodi;smsjddd;shimisishendunquanfu;smssdqf;shimisijiquandun;smsjqd
        1559|瑜伽球髋屈肌拉伸|瑞士球拉伸髂腰肌;瑜伽球髋前侧拉伸;健身球髋屈肌拉伸;瑞士球髋屈肌拉伸|exercise ball hip flexor stretch;yujiaqiukuanqujilashen;yjqkqjls;ruishiqiulashenqiayaoji;rsqlsqyj;yujiaqiukuanqiancelashen;yjqkqcls;jianshenqiukuanqujilashen;jsqkqjls;ruishiqiukuanqujilashen;rsqkqjls
        1416|瑜伽球俯卧单腿转髋|瑞士球单腿转体;健身球俯卧单脚旋转;健身球单腿俯卧下肢旋转;健身球俯卧单腿转髋;瑞士球俯卧单腿转髋;瑜伽球俯卧单脚转髋|exercise ball one leg prone lower body rotation;yujiaqiufuwodantuizhuankuan;yjqfwdtzk;ruishiqiudantuizhuanti;rsqdtzt;jianshenqiufuwodanjiaoxuanzhuan;jsqfwdjxz;jianshenqiudantuifuwoxiazhixuanzhuan;jsqdtfwxzxz;jianshenqiufuwodantuizhuankuan;jsqfwdtzk;ruishiqiufuwodantuizhuankuan;rsqfwdtzk;yujiaqiufuwodanjiaozhuankuan;yjqfwdjzk
        1417|瑜伽球单腿斜向腿弯举|瑞士球单脚斜向勾腿;健身球单腿对角屈膝;健身球单腿对角踢腘绳肌弯举;健身球单腿斜向腿弯举;瑞士球单腿斜向腿弯举;瑜伽球单脚斜向腿弯举|exercise ball one legged diagonal kick hamstring curl;yujiaqiudantuixiexiangtuiwanju;yjqdtxxtwj;ruishiqiudanjiaoxiexianggoutui;rsqdjxxgt;jianshenqiudantuiduijiaoquxi;jsqdtdjqx;jianshenqiudantuiduijiaotiguoshengjiwanju;jsqdtdjtgsjwj;jianshenqiudantuixiexiangtuiwanju;jsqdtxxtwj;ruishiqiudantuixiexiangtuiwanju;rsqdtxxtwj;yujiaqiudanjiaoxiexiangtuiwanju;yjqdjxxtwj
        3643|负重哥萨克深蹲|负重哥萨克蹲;负重侧向深蹲;负重哥撒克深蹲;负重侧弓步蹲;负重哥萨克蹲式;负重哥萨克深蹲（男）;负重哥萨克蹲起|weighted cossack squats (male);fuzhonggesakeshendun;fzgsksd;fuzhonggesakedun;fzgskd;fuzhongcexiangshendun;fzcxsd;fuzhongcegongbudun;fzcgbd;fuzhonggesakedunshi;fzgskds;fuzhonggesakeshendunnan;fzgsksdn;fuzhonggesakedunqi;fzgskdq
        3644|负重摆臂箭步蹲|负重摆动弓步蹲;负重弓箭步摆臂;负重摆荡箭步蹲;负重摆臂弓步蹲|weighted lunge with swing;fuzhongbaibijianbudun;fzbbjbd;fuzhongbaidonggongbudun;fzbdgbd;fuzhonggongjianbubaibi;fzgjbbb;fuzhongbaidangjianbudun;fzbdjbd;fuzhongbaibigongbudun;fzbbgbd
        0852|负重深蹲|负重蹲;负重下蹲;加重深蹲;负重蹲起|weighted squat;fuzhongshendun;fzsd;fuzhongdun;fzd;fuzhongxiadun;fzxd;jiazhongshendun;jzsd;fuzhongdunqi;fzdq
        3642|负重伸展箭步蹲|负重弓步拉伸;负重弓箭步伸展;负重伸展弓步;负重伸展弓步蹲|weighted stretch lunge;fuzhongshenzhanjianbudun;fzszjbd;fuzhonggongbulashen;fzgbls;fuzhonggongjianbushenzhan;fzgjbsz;fuzhongshenzhangongbu;fzszgb;fuzhongshenzhangongbudun;fzszgbd
        0010|双人悬垂举膝下压|搭档悬挂抬膝下推;辅助悬垂提膝下甩;助力悬垂举膝下甩|assisted hanging knee raise with throw down;shuangrenxuanchuijuxixiaya;srxcjxxy;dadangxuanguataixixiatui;ddxgtxxt;fuzhuxuanchuitixixiashuai;fzxctxxs;zhulixuanchuijuxixiashuai;zlxcjxxs
        0012|双人仰卧举腿侧推|搭档侧向甩腿;仰卧举腿左右下压;助力卧姿举腿侧向下甩|assisted lying leg raise with lateral throw down;shuangrenyangwojutuicetui;srywjtct;dadangcexiangshuaitui;ddcxst;yangwojutuizuoyouxiaya;ywjtzyxy;zhuliwozijutuicexiangxiashuai;zlwzjtcxxs
        0013|双人仰卧举腿下压|搭档推腿;双人甩腿;仰卧抬腿下推;助力卧姿举腿下甩|assisted lying leg raise with throw down;shuangrenyangwojutuixiaya;srywjtxy;dadangtuitui;ddtt;shuangrenshuaitui;srst;yangwotaituixiatui;ywttxt;zhuliwozijutuixiashuai;zlwzjtxs
        1714|俯卧辅助股直肌拉伸|双人俯卧拉大腿前侧;辅助趴姿股四头肌拉伸;助力俯卧股直肌拉伸|assisted prone rectus femoris stretch;fuwofuzhuguzhijilashen;fwfzgzjls;shuangrenfuwoladatuiqiance;srfwldtqc;fuzhupazigusitoujilashen;fzpzgstjls;zhulifuwoguzhijilashen;zlfwgzjls
        0981|弹力带折刀卷腹|弹力绳折叠仰卧起坐;弹力带折刀两头起;弹力带折刀仰卧起坐;弹力绳折刀卷腹|band jack knife sit-up;tanlidaizhedaojuanfu;tldzdjf;tanlishengzhedieyangwoqizuo;tlszdywqz;tanlidaizhedaoliangtouqi;tldzdltq;tanlidaizhedaoyangwoqizuo;tldzdywqz;tanlishengzhedaojuanfu;tlszdjf
        0992|弹力带推举起坐|弹力绳仰卧起坐接推举;弹力带推举卷腹;弹力带推举仰卧起坐;弹力绳推举起坐|band push sit-up;tanlidaituijuqizuo;tldtjqz;tanlishengyangwoqizuojietuiju;tlsywqzjtj;tanlidaituijujuanfu;tldtjjf;tanlidaituijuyangwoqizuo;tldtjywqz;tanlishengtuijuqizuo;tlstjqz
        1014|弹力带V字两头起|弹力绳V字卷腹;弹力带两头起;弹力带V起;弹力绳V字两头起|band v-up;tanlidaivziliangtouqi;tldvzltq;tanlishengvzijuanfu;tlsvzjf;tanlidailiangtouqi;tldltq;tanlidaivqi;tldvq;tanlishengvziliangtouqi;tlsvzltq
        0096|杠铃体侧屈（变式）|杠铃侧弯变式;杠铃侧屈练侧腹;杠铃侧屈 v. 2|barbell side bent v. 2;ganglingticequbianshi;gltcqbs;ganglingcewanbianshi;glcwbs;ganglingcequliancefu;glcqlcf;ganglingcequv2;glcqv2
        2800|坐姿杠铃交替抬腿|坐姿杠铃交替抬脚;杠铃坐姿轮流抬腿;杠铃坐姿交替抬腿（女性）|barbell sitted alternate leg raise (female);zuoziganglingjiaotitaitui;zzgljttt;zuoziganglingjiaotitaijiao;zzgljttj;ganglingzuozilunliutaitui;glzzlltt;ganglingzuozijiaotitaituinvxing;glzzjtttnx
        3204|直臂过头仰卧起坐|双臂上举起坐;双手过头全程仰卧起坐;双臂上举全仰卧起坐（男）|arms overhead full sit-up (male);zhibiguotouyangwoqizuo;zbgtywqz;shuangbishangjuqizuo;sbsjqz;shuangshouguotouquanchengyangwoqizuo;ssgtqcywqz;shuangbishangjuquanyangwoqizuonan;sbsjqywqzn
        3016|仰卧屈膝卷腹（变式）|屈膝卷腹;基础卷腹;腹部卷起;仰卧屈膝卷腹变式|curl-up;yangwoquxijuanfubianshi;ywqxjfbs;quxijuanfu;qxjf;jichujuanfu;jcjf;fubujuanqi;fbjq
        3698|毛毛虫爬（变式）|尺蠖爬行变式;毛虫爬行;虫式走;毛毛虫爬 第2版|inchworm v. 2;maomaochongpabianshi;mmcpbs;chihuopaxingbianshi;chpxbs;maochongpaxing;mcpx;chongshizou;csz;maomaochongpadi2ban;mmcpd2b
        1495|侧向卷腹（变式）|侧腹卷腹变式;腹斜肌卷腹变式;侧卷腹二式;侧腹卷腹 第2版|oblique crunch v. 2;cexiangjuanfubianshi;cxjfbs;cefujuanfubianshi;cfjfbs;fuxiejijuanfubianshi;fxjjfbs;cejuanfuershi;cjfes;cefujuanfudi2ban;cfjfd2b
        3119|徒手蹲坐式深蹲|蹲便式下蹲;如厕蹲;厕所蹲;蹲便深蹲;徒手蹲坐式蹲起|potty squat;tushoudunzuoshishendun;tsdzssd;dunbianshixiadun;dbsxd;rucedun;rcd;cesuodun;csd;dunbianshendun;dbsd;tushoudunzuoshidunqi;tsdzsdq
        3203|抱头半程仰卧起坐|囚徒卷腹;抱头半起坐;囚徒式半程起坐;囚徒半仰卧起坐（男）|prisoner half sit-up (male);baotoubanchengyangwoqizuo;btbcywqz;qiutujuanfu;qtjf;baotoubanqizuo;btbqz;qiutushibanchengqizuo;qtsbcqz;qiutubanyangwoqizuonan;qtbywqzn
        2801|扭转举腿|转体抬腿;扭腰举腿;旋转举腿;转体举腿（女）|twisted leg raise (female);niuzhuanjutui;nzjt;zhuantitaitui;zttt;niuyaojutui;nyjt;xuanzhuanjutui;xzjt;zhuantijutuinv;ztjtn
        0211|瑜伽球绳索俄罗斯转体|瑞士球绳索俄转;健身球龙门架俄式转体;拉力器俄罗斯转体（健身球上）;健身球绳索俄罗斯转体;瑞士球绳索俄罗斯转体;瑜伽球龙门架俄罗斯转体;瑜伽球拉力器俄罗斯转体|cable russian twists (on stability ball);yujiaqiushengsuoeluosizhuanti;yjqsselszt;ruishiqiushengsuoezhuan;rsqssez;jianshenqiulongmenjiaeshizhuanti;jsqlmjeszt;laliqieluosizhuantijianshenqiushang;llqelsztjsqs;jianshenqiushengsuoeluosizhuanti;jsqsselszt;ruishiqiushengsuoeluosizhuanti;rsqsselszt;yujiaqiulongmenjiaeluosizhuanti;yjqlmjelszt;yujiaqiulaliqieluosizhuanti;yjqllqelszt
        0221|波速球绳索侧卷腹|BOSU球绳索侧屈;半球拉力器侧腹卷腹;拉力器侧弯卷腹（波速球）;波速球龙门架侧卷腹;波速球拉力器侧卷腹|cable side bend crunch (bosu ball);bosuqiushengsuocejuanfu;bsqsscjf;bosuqiushengsuocequ;bosuqsscq;banqiulaliqicefujuanfu;bqllqcfjf;laliqicewanjuanfubosuqiu;llqcwjfbsq;bosuqiulongmenjiacejuanfu;bsqlmjcjf;bosuqiulaliqicejuanfu;bsqllqcjf
        0777|哑铃交替转体|哑铃施法者;哑铃施法转体;哑铃左右挥摆;spellcaster;哑铃交替转体（施法者）|spell caster;yalingjiaotizhuanti;yljtzt;yalingshifazhe;ylsfz;yalingshifazhuanti;ylsfzt;yalingzuoyouhuibai;ylzyhb;spellcaster;yalingjiaotizhuantishifazhe;yljtztsfz
        3760|器械坐姿卷腹（变式）|坐姿卷腹机变式;固定器械收腹变式;固定器械坐姿卷腹 v.2|lever seated crunch v. 2;qixiezuozijuanfubianshi;qxzzjfbs;zuozijuanfujibianshi;zzjfjbs;gudingqixieshoufubianshi;gdqxsfbs;gudingqixiezuozijuanfuv2;gdqxzzjfv2
        0014|双人药球俄罗斯转体|搭档药球俄转;辅助药球俄式转体;助力俄式转体（药球）;双人实心球俄罗斯转体|assisted motion russian twist;shuangrenyaoqiueluosizhuanti;sryqelszt;dadangyaoqiuezhuan;ddyqez;fuzhuyaoqiueshizhuanti;fzyqeszt;zhulieshizhuantiyaoqiu;zlesztyq;shuangrenshixinqiueluosizhuanti;srsxqelszt
        2206|滚轮反向卷腹|夹滚轮反卷腹;滚轮反向收腹|roller reverse crunch;gunlunfanxiangjuanfu;glfxjf;jiagunlunfanjuanfu;jglfjf;gunlunfanxiangshoufu;glfxsf
        1707|瑜伽球俯卧转体|瑞士球俯卧扭腰;俯撑瑜伽球转髋;俯卧瑜伽球转体;健身球俯卧转体;瑞士球俯卧转体|prone twist on stability ball;yujiaqiufuwozhuanti;yjqfwzt;ruishiqiufuwoniuyao;rsqfwny;fuchengyujiaqiuzhuankuan;fcyjqzk;fuwoyujiaqiuzhuanti;fwyjqzt;jianshenqiufuwozhuanti;jsqfwzt;ruishiqiufuwozhuanti;rsqfwzt
        0840|瑜伽球过顶负重卷腹|瑞士球负重过头卷腹;瑜伽球举重卷腹;负重过顶卷腹（健身球上）;健身球过顶负重卷腹;瑞士球过顶负重卷腹|weighted overhead crunch (on stability ball);yujiaqiuguodingfuzhongjuanfu;yjqgdfzjf;ruishiqiufuzhongguotoujuanfu;rsqfzgtjf;yujiaqiujuzhongjuanfu;yjqjzjf;fuzhongguodingjuanfujianshenqiushang;fzgdjfjsqs;jianshenqiuguodingfuzhongjuanfu;jsqgdfzjf;ruishiqiuguodingfuzhongjuanfu;rsqgdfzjf
        2371|负重俄罗斯转体（变式）|负重俄转变式;加重俄式转体;负重俄罗斯扭腰;负重俄罗斯转体 v.2|weighted russian twist v. 2;fuzhongeluosizhuantibianshi;fzelsztbs;fuzhongezhuanbianshi;fzezbs;jiazhongeshizhuanti;jzeszt;fuzhongeluosiniuyao;fzelsny;fuzhongeluosizhuantiv2;fzelsztv2
        0849|瑜伽球坐姿负重转体|坐球负重扭腰;瑞士球坐姿负重旋转;负重坐姿转体（健身球上）;健身球坐姿负重转体;瑞士球坐姿负重转体|weighted seated twist (on stability ball);yujiaqiuzuozifuzhongzhuanti;yjqzzfzzt;zuoqiufuzhongniuyao;zqfzny;ruishiqiuzuozifuzhongxuanzhuan;rsqzzfzxz;fuzhongzuozizhuantijianshenqiushang;fzzzztjsqs;jianshenqiuzuozifuzhongzhuanti;jsqzzfzzt;ruishiqiuzuozifuzhongzhuanti;rsqzzfzzt
        0850|瑜伽球负重侧屈|瑞士球负重侧弯;健身球负重练侧腹;负重侧屈（健身球上）;健身球负重侧屈;瑞士球负重侧屈|weighted side bend (on stability ball);yujiaqiufuzhongcequ;yjqfzcq;ruishiqiufuzhongcewan;rsqfzcw;jianshenqiufuzhongliancefu;jsqfzlcf;fuzhongcequjianshenqiushang;fzcqjsqs;jianshenqiufuzhongcequ;jsqfzcq;ruishiqiufuzhongcequ;rsqfzcq
        0796|站姿健腹轮|站姿腹肌轮;站立健腹轮;站姿滚轮;站姿推轮;站姿健腹轮推滚;站姿腹轮;站立腹肌轮;rollout;站姿健腹轮滚动|standing wheel rollerout;zhanzijianfulun;zzjfl;zhanzifujilun;zzfjl;zhanlijianfulun;zljfl;zhanzigunlun;zzgl;zhanzituilun;zztl;zhanzijianfuluntuigun;zzjfltg;zhanzifulun;zzfl;zhanlifujilun;zlfjl;rollout;zhanzijianfulungundong;zzjflgd
        """

    struct Index {
        var byName: [String: [String]] = [:]
        var byID: [String: String] = [:]
        var exact: [String: String] = [:]

        init() {
            for line in CatalogTerms.source.split(separator: "\n") {
                let parts = line.split(separator: "|", omittingEmptySubsequences: false)
                guard parts.count == 4 else { continue }
                let name = String(parts[1])
                let aliases = parts[2].split(separator: ";").map { String($0) }
                byName[name] = aliases
                byID[String(parts[0])] = line.lowercased()
                let tokens = parts[3].split(separator: ";").map { String($0) }
                for term in [name] + aliases + tokens {
                    let key = term.lowercased()
                    if exact[key] == nil { exact[key] = name }
                }
            }
            for entry in ExerciseVisibleCatalog.entries { exact[entry.name.lowercased()] = entry.name }
        }
    }
    static let index = Index()
    static var byName: [String: [String]] { index.byName }
}

extension ExerciseAliases {
    static func catalogName(for raw: String) -> String? {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return CatalogTerms.index.exact[key] ?? CatalogTerms.index.exact[normalized(key)]
    }

    static func catalogMatches(id: String, tokens: [String]) -> Bool {
        guard let text = CatalogTerms.index.byID[id], !tokens.isEmpty else { return false }
        return tokens.allSatisfy { text.contains($0) }
    }
}

private actor Catalog215 {
    static let shared = Catalog215()
    struct Patch: Codable {
        let version: String
        let changed: [LibraryExercise]
        let removed: [String]
    }
    private var base = [LibraryExercise]()
    private var rows = [LibraryExercise]()
    private var index = [String]()
    private var next = Date.distantPast
    private var version = "3d7bad33bc6ff2787a74e52ec198bb9cf75ee871ae1b8225010da9d7abed7cb8"
    private let file = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("catalog215.patch")
    private func install(_ patch: Patch) -> Bool {
        guard patch.version.count == 64, patch.changed.count < 10000 else { return false }
        var lookup = [String:LibraryExercise]()
        for row in base { lookup[row.id] = row }
        for id in patch.removed { lookup[id] = nil }
        for row in patch.changed {
            guard row.id.range(of: #"^[0-9A-Za-z_-]{1,64}$"#, options:.regularExpression) != nil else { return false }
            lookup[row.id] = row
        }
        guard !lookup.isEmpty else { return false }
        var merged = base.compactMap { lookup.removeValue(forKey: $0.id) }
        merged.append(contentsOf:lookup.values.sorted { $0.id < $1.id })
        rows = merged; index.removeAll(); version = patch.version
        return true
    }
    private func open() throws {
        guard rows.isEmpty else { return }
        guard let url = Bundle.main.url(forResource:"TrainingCatalog215",withExtension:"json") else { throw URLError(.fileDoesNotExist) }
        base = try JSONDecoder().decode([LibraryExercise].self,from:Data(contentsOf:url))
        rows = base
        if let bytes = try? Data(contentsOf:file), let patch = try? JSONDecoder().decode(Patch.self,from:bytes) { _ = install(patch) }
    }
    func item(_ id: String) throws -> LibraryExercise? {
        try open()
        return rows.first { $0.id == id }
    }
    func refresh() async {
        guard next < Date(), !base.isEmpty else { return }
        next = Date().addingTimeInterval(120)
        await LibraryMedia215.shared.setVersion(version)
        guard let url = URL(string:"https://api.bojiclub.fun/api/v1/catalog215?version=" + version),
              let data = try? await LibraryMedia215.shared.bytes(url,persist:false),
              let patch = try? JSONDecoder().decode(Patch.self, from:data) else { return }
        next = Date().addingTimeInterval(21600)
        guard patch.version != version, install(patch) else { return }
        try? data.write(to:file,options:.atomic)
        await LibraryMedia215.shared.setVersion(version)
    }
    private static func norm(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }
    func page(_ queries: [String], part: String, type: String, equipment: String, limit: Int, offset: Int) throws -> LibraryPage {
        try open()
        let words = queries.prefix(8).map(Self.norm).filter { !$0.isEmpty }
        if !words.isEmpty && index.isEmpty {
            index = rows.map { r in
                let names = [r.id,r.displayName,r.name,r.equipmentLabel,r.bodyPart,r.target,r.muscleLabel] + (r.searchAliasesZH ?? [])
                return names.map(Self.norm).joined(separator:" ") + " " + (r.phonetic215 ?? "")
            }
        }
        let tokens = (queries.first ?? "").split(whereSeparator: { $0.isWhitespace }).map { Self.norm(String($0)) }
        var matches = [(Int,Int)]()
        for (i,item) in rows.enumerated() {
            if !part.isEmpty && item.bodyPart != part { continue }
            if !type.isEmpty && item.trainingTypeZH != type { continue }
            if !equipment.isEmpty && !item.equipmentLabel.localizedCaseInsensitiveContains(equipment) { continue }
            if words.isEmpty { matches.append((i,0)); continue }
            let flat = index[i]
            if let k = words.firstIndex(where: { flat.contains($0) }) {
                let exact = Self.norm(item.displayName) == words[k] || item.id == words[k]
                matches.append((i, exact ? 0 : k+1))
            } else if tokens.count > 1 && tokens.allSatisfy({flat.contains($0)}) { matches.append((i,9)) }
        }
        if !words.isEmpty { matches.sort { ($0.1,$0.0) < ($1.1,$1.0) } }
        let list = matches.dropFirst(max(0,offset)).prefix(max(0,limit)).map { rows[$0.0] }
        return LibraryPage(total:matches.count,items:list)
    }
}

actor LibraryMedia215 {
    static let shared = LibraryMedia215()
    private let dir = FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0].appendingPathComponent("library215",isDirectory:true)
    private var pending = [String:Task<Data,Error>]()
    private var version = "3d7bad33bc6ff2787a74e52ec198bb9cf75ee871ae1b8225010da9d7abed7cb8"
    private var count = 0
    func setVersion(_ value: String) { version = value }
    private func trim() {
        guard let files = try? FileManager.default.contentsOfDirectory(at:dir,includingPropertiesForKeys:[.contentModificationDateKey,.fileSizeKey]) else { return }
        var sizes = [(URL,Date,Int)]()
        for f in files {
            if let meta = try? f.resourceValues(forKeys:[.contentModificationDateKey,.fileSizeKey]) {
                sizes.append((f,meta.contentModificationDate ?? .distantPast,meta.fileSize ?? 0))
            }
        }
        var sum = 0
        for entry in sizes.sorted(by: { $0.1 > $1.1 }) {
            sum += entry.2
            if sum > 150_000_000 { try? FileManager.default.removeItem(at:entry.0) }
        }
    }
    func bytes(_ url: URL, gif: Bool = false, persist: Bool = true) async throws -> Data {
        let key = SHA256.hash(data:Data((version + url.absoluteString).utf8)).map { String(format:"%02x",$0) }.joined()
        let file = dir.appendingPathComponent(key)
        if persist, let date = try? file.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate,
           Date().timeIntervalSince(date) < 30*86400, let data = try? Data(contentsOf:file), !data.isEmpty { return data }
        if let active = pending[key] { return try await active.value }
        try Task.checkCancellation()
        let task = Task<Data,Error> {
            let request = URLRequest(url:url,timeoutInterval:gif ? 25 : 8)
            let chosen = await Routes215.shared.choose(request,ai:false)
            do { return try await Self.fetch(chosen,gif:gif) }
            catch {
                guard url != chosen.url else { throw error }
                await Routes215.shared.pause(ai:false)
                return try await Self.fetch(request,gif:gif)
            }
        }
        pending[key] = task
        defer { pending[key] = nil }
        let data = try await task.value
        if persist {
            try? FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
            try? data.write(to:file,options:.atomic)
            count += 1
            if count % 12 == 1 { trim() }
        }
        return data
    }
    private static func fetch(_ request: URLRequest,gif: Bool) async throws -> Data {
        if gif, let url = request.url {
            let loader = GIFDownload()
            return try await withTaskCancellationHandler(operation:{ try await loader.fetch(url) },onCancel:{ loader.cancel() })
        }
        let (data,raw) = try await URLSession.shared.data(for:request)
        guard let http = raw as? HTTPURLResponse,http.statusCode == 200,!data.isEmpty,data.count <= 2_000_000 else { throw URLError(.badServerResponse) }
        if request.url?.path.hasPrefix("/api/") == true {
            guard (try? JSONSerialization.jsonObject(with:data)) != nil else { throw URLError(.cannotParseResponse) }
        } else if CGImageSourceCreateWithData(data as CFData,nil) == nil { throw URLError(.cannotDecodeContentData) }
        return data
    }
}

import SwiftUI

/// BUILD188 #10：支持的动作改成按「三档」展示，宁可少而准。
/// 原来把动作库里所有动作按名字归进 6 个动作族，看起来「什么都能识别」，实际上大部分动作手表认不准。
/// 现在：自动计次（少数白名单动作，手表数次数）/ 自动分组（只判断一组开始和结束，次数按计划）/ 请手动记录（手腕几乎不动）。
struct BojiSenseSupportedExercisesView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var quality = BojiSenseQualityCenter.shared
    @State private var selectedTier: BojiSenseTier = .autoCount
    @State private var searchText = ""

    private struct Row: Identifiable, Sendable {
        let id: String
        let name: String
        let part: String
        let tier: BojiSenseTier
    }

    private static let tiers: [BojiSenseTier] = [.autoCount, .autoSet, .unsupported]

    /// BUILD188 #10：档位按「服务端规则 > 个人校准 > 内置规则」算（和发给手表的一致）。算一次缓存起来，规则版本变了再算。
    @State private var allRows: [Row] = []

    private func rebuildRows() {
        allRows = ExerciseVisibleCatalog.entries.map { entry in
            Row(
                id: entry.id,
                name: entry.name,
                part: entry.part,
                tier: quality.resolve(name: entry.name, libraryID: entry.id, muscle: entry.part, isCardio: entry.isCardio).tier
            )
        }
    }

    private func count(_ tier: BojiSenseTier) -> Int {
        allRows.filter { $0.tier == tier }.count
    }

    private var plannedToday: (ids: Set<String>, names: Set<String>) {
        let exercises = store.log(for: Date()).trainingLog.exercises
        var ids: Set<String> = []
        var names: Set<String> = []
        for exercise in exercises {
            names.insert(exercise.displayName)
            if let libraryID = exercise.libraryID { ids.insert(libraryID) }
        }
        return (ids, names)
    }

    private func isPlannedToday(_ row: Row) -> Bool {
        let planned = plannedToday
        return planned.ids.contains(row.id) || planned.names.contains(row.name)
    }

    private var filtered: [Row] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        // 搜索时跨三档找（用户想知道「我这个动作属于哪一档」）；不搜时只看选中的那一档。
        guard q.isEmpty else {
            let tokens = q.split(whereSeparator: { $0.isWhitespace }).map { String($0) }
            let exact = ExerciseAliases.catalogName(for: q)
            return allRows.filter { row in
                row.tier != .cardio && (row.name == exact || row.part.lowercased().contains(q)
                    || ExerciseAliases.catalogMatches(id: row.id, tokens: tokens))
            }
        }
        return allRows.filter { $0.tier == selectedTier }
    }

    private var grouped: [(part: String, items: [Row])] {
        let dict = Dictionary(grouping: filtered, by: \.part)
        return ExerciseVisibleCatalog.groupedByPart.compactMap { group in
            guard let items = dict[group.part]?.sorted(by: { $0.name < $1.name }), !items.isEmpty else { return nil }
            return (group.part, items)
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                overviewCard
                tierFilterSection
                if grouped.isEmpty {
                    Text(searchText.isEmpty ? "这一档暂时没有动作。" : "没有找到这个动作。")
                        .font(.subheadline)
                        .foregroundStyle(BojiColor.textSecondary)
                        .padding(.top, 8)
                }
                ForEach(grouped, id: \.part) { group in
                    partSection(group)
                }
            }
            .padding(16)
        }
        .background(Color.appBackground.ignoresSafeArea())
        .searchable(text: $searchText, prompt: "搜索动作，看看手表能不能自动记")
        .task(id: quality.remoteRules?.version ?? -1) {
            quality.bind(owner: store.editingAccountID)
            rebuildRows()
        }
        .navigationTitle("支持的动作")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - 顶部说明

    private var overviewCard: some View {
        BojiGlassCard(radius: 22, padding: 16) {
            HStack(alignment: .top, spacing: 12) {
                ClubAIIconTile(symbol: "waveform.path.ecg")
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(BojiQ1ModelIdentity.displayTitle) 三档支持")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(BojiColor.textPrimary)
                    Text("\(BojiQ1ModelIdentity.shortTitle) 通过 50Hz 重力对齐坐标系与个人发力指纹识别每组节奏和次数。弯举、推肩、高位下拉、坐姿划船等手腕大幅运动类支持高精度自动计次；卧推、深蹲、划船等提供参考计次并随确认自动学习专属指纹；腹部、腿部器械、静力支撑等手腕静止类如实标记为手动记录，绝不乱弹误报。")
                        .font(.caption)
                        .foregroundStyle(BojiColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            ClubAIRowDivider()

            HStack(spacing: 10) {
                ForEach(Self.tiers, id: \.self) { tier in
                    summaryBadge(title: tier.title, value: "\(count(tier)) 个", tier: tier)
                }
            }
        }
    }

    private func summaryBadge(title: String, value: String, tier: BojiSenseTier) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value)
                .font(.subheadline.weight(.bold).monospacedDigit())
                .foregroundStyle(tierColor(tier))
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(BojiColor.textPrimary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func tierColor(_ tier: BojiSenseTier) -> Color {
        switch tier {
        case .autoCount: return BojiColor.emerald
        case .autoSet: return BojiColor.textPrimary
        case .unsupported, .cardio: return BojiColor.textTertiary
        }
    }

    private func tierSymbol(_ tier: BojiSenseTier) -> String {
        switch tier {
        case .autoCount: return "number.circle.fill"
        case .autoSet: return "checkmark.circle"
        case .unsupported: return "hand.raised.circle"
        case .cardio: return "heart.circle"
        }
    }

    private var tierFilterSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("识别档位", selection: Binding(
                get: { selectedTier },
                set: { next in
                    BojiHaptics.selection()
                    withAnimation(.bojiSnappy) { selectedTier = next }
                }
            )) {
                ForEach(Self.tiers, id: \.self) { tier in
                    Text(tier.title).tag(tier)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .disabled(!searchText.isEmpty)
            Text(searchText.isEmpty ? selectedTier.detail : "搜索结果包含三档，右边标着每个动作属于哪一档。")
                .font(.caption)
                .foregroundStyle(BojiColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func partSection(_ group: (part: String, items: [Row])) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ClubAISectionHeader(title: "\(group.part)（\(group.items.count) 个）")
            BojiGlassCard {
                VStack(spacing: 0) {
                    ForEach(group.items.indices, id: \.self) { index in
                        exerciseRow(group.items[index])
                        if index < group.items.count - 1 {
                            ClubAIRowDivider()
                        }
                    }
                }
            }
        }
    }

    private func exerciseRow(_ row: Row) -> some View {
        HStack(spacing: 12) {
            ClubAIIconTile(symbol: tierSymbol(row.tier))
            Text(row.name)
                .font(.subheadline)
                .foregroundStyle(BojiColor.textPrimary)
            if isPlannedToday(row) {
                Text("今日计划")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(BojiColor.emerald)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(BojiColor.cardSurface, in: Capsule())
            }
            Spacer(minLength: 8)
            Text(row.tier.title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(tierColor(row.tier))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(BojiColor.cardSurface, in: Capsule())
        }
        .frame(minHeight: 44)
    }
}

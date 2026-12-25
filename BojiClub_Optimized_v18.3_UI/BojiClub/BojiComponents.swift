import SwiftUI
import ImageIO

// 公共组合组件：各页面从这里取用，禁止每页复制颜色与阴影代码。

// MARK: - 动作缩略图

/// 动作缩略图。自动按 libraryID / 动作名解析静态图或 GIF 首帧，避免出现黄色点阵占位。
struct BojiExerciseThumb: View {
    let exercise: Exercise
    var side: CGFloat = 64
    @State private var resolvedURL: String?
    var body: some View {
        BojiThumbImage(
            urlString: resolvedURL ?? exercise.imageURL,
            fallback: exercise.displayName,
            isCardio: exercise.isCardioExercise
        )
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: BojiRadius.image * side / 88, style: .continuous))
        .task(id: "\(exercise.customExerciseID?.uuidString ?? "")|\(exercise.libraryID ?? "")|\(exercise.displayName)") {
            guard exercise.customExerciseID == nil else {
                resolvedURL = nil
                return
            }
            if let existing = exercise.imageURL, !existing.isEmpty {
                resolvedURL = existing
                return
            }
            resolvedURL = nil
            let fetched = await ExerciseMediaRepository.shared.thumbnail(for: exercise)
            guard !Task.isCancelled else { return }
            resolvedURL = fetched
        }
    }
}

actor ExerciseMediaRepository {
    static let shared = ExerciseMediaRepository()
    private var cache: [String: String] = [:]
    private var nameToIDCache: [String: String] = [:]
    private var pending: [String: Task<String?, Never>] = [:]

    private static let catalogIDByName: [String: String] = Dictionary(
        ExerciseVisibleCatalog.entries.map { ($0.name, $0.id) },
        uniquingKeysWith: { first, _ in first }
    )

    func thumbnail(id: String) async throws -> String? {
        if let value = cache[id] { return value }
        if let task = pending[id] { return await task.value }
        let task = Task<String?, Never> {
            if let local = await ExerciseLibraryAPI.local215(id) { return local.imageURL }
            guard let detail = try? await ExerciseLibraryAPI.detail(id) else { return nil }
            return detail.imageURL
        }
        pending[id] = task
        defer { pending[id] = nil }
        let value = await task.value
        if let value { cache[id] = value }
        return value
    }

    func thumbnail(for exercise: Exercise) async -> String? {
        if let id = exercise.libraryID, !id.isEmpty, !id.hasPrefix("boji-cardio-") {
            if let url = try? await thumbnail(id: id) { return url }
        }
        let cleanName = exercise.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        if let catID = Self.catalogIDByName[cleanName] ?? nameToIDCache[cleanName] {
            if let url = try? await thumbnail(id: catID) { return url }
        }
        let lookup = ExerciseLibraryAPI.preferredQuery(for: exercise.libraryQuery ?? cleanName)
        if let matched = try? await ExerciseLibraryAPI.verifiedMovement(lookup) {
            nameToIDCache[cleanName] = matched.id
            if let url = matched.imageURL {
                cache[matched.id] = url
                return url
            }
        }
        return nil
    }
}

/// 静态缩略图源：兼容 PNG/JPG 与 GIF 首帧解码，无图时使用清爽矢量图标，不再显示黄色点阵。
struct BojiThumbImage: View {
    let urlString: String?
    let fallback: String
    var isCardio: Bool = false
    var body: some View {
        if let urlString, let url = ExerciseLibraryAPI.mediaURL(urlString), !url.path.hasPrefix("/media/videos/") {
            BojiCachedThumb(url: url, fallback: fallback, isCardio: isCardio)
        } else {
            BojiCleanExercisePlaceholder(isCardio: isCardio)
        }
    }
}

private struct BojiCleanExercisePlaceholder: View {
    var isCardio: Bool = false
    var body: some View {
        ZStack {
            BojiColor.subtleSurface
            Image(systemName: isCardio ? "figure.run" : "figure.strengthtraining.traditional")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(BojiColor.textSecondary)
        }
    }
}

private final class BojiThumbImageCache {
    static let shared = BojiThumbImageCache()
    private let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 200
        return c
    }()
    func image(for key: String) -> UIImage? { cache.object(forKey: key as NSString) }
    func set(_ image: UIImage, for key: String) { cache.setObject(image, forKey: key as NSString) }
}

private struct BojiCachedThumb: View {
    let url: URL
    let fallback: String
    var isCardio: Bool = false
    @State private var loadedImage: UIImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let loadedImage {
                Image(uiImage: loadedImage)
                    .resizable()
                    .scaledToFill()
            } else if failed {
                BojiCleanExercisePlaceholder(isCardio: isCardio)
            } else {
                BojiColor.inputSurface
            }
        }
        .task(id: url) {
            let key = url.absoluteString
            if let cached = BojiThumbImageCache.shared.image(for: key) {
                loadedImage = cached
                failed = false
                return
            }
            loadedImage = nil
            failed = false
            do {
                let data: Data
                if let mapped = ExerciseLibraryAPI.mediaURL(url.absoluteString), mapped.host == Routes215.domain, mapped.path.hasPrefix("/media/") {
                    data = try await LibraryMedia215.shared.bytes(mapped)
                } else {
                    let (bytes, raw) = try await URLSession.shared.data(from: url)
                    guard let http = raw as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw URLError(.badServerResponse) }
                    data = bytes
                }
                guard !Task.isCancelled else { return }
                guard !data.isEmpty else {
                    failed = true
                    return
                }
                let decoded: UIImage? = await Task.detached(priority: .utility) {
                    if let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 {
                        let opts: [CFString: Any] = [
                            kCGImageSourceCreateThumbnailFromImageAlways: true,
                            kCGImageSourceThumbnailMaxPixelSize: 180,
                            kCGImageSourceCreateThumbnailWithTransform: true
                        ]
                        if let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary) {
                            return UIImage(cgImage: cg)
                        }
                    }
                    return UIImage(data: data)
                }.value
                guard !Task.isCancelled else { return }
                if let decoded {
                    BojiThumbImageCache.shared.set(decoded, for: key)
                    loadedImage = decoded
                } else {
                    failed = true
                }
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }
}

// MARK: - BOJI 专用封面图形

/// 沙金点阵封面：无照片素材时的自有图形封面（不裁剪竞品截图）。
struct BojiCoverGraphic: View {
    let title: String
    var compact = false
    var body: some View {
        ZStack {
            LinearGradient(colors: [BojiColor.inputSurface, BojiColor.subtleSurface],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            GeometryReader { proxy in
                let cell = proxy.size.width / (compact ? 10 : 16)
                VStack(spacing: cell * 0.45) {
                    ForEach(0..<(compact ? 5 : 8), id: \.self) { row in
                        HStack(spacing: cell * 0.45) {
                            ForEach(0..<(compact ? 10 : 16), id: \.self) { col in
                                Circle()
                                    .fill(BojiColor.coverSand.opacity(dotOpacity(row: row, col: col)))
                                    .frame(width: cell * 0.55, height: cell * 0.55)
                            }
                        }
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .center)
            }
            if !compact {
                VStack {
                    Spacer()
                    HStack {
                        Text(title).bojiFont(.cardTitle)
                            .foregroundStyle(BojiColor.textPrimary)
                            .lineLimit(1)
                        Spacer()
                    }
                }
                .padding(BojiSpace.general)
            }
        }
        .allowsHitTesting(false)
    }

    /// 同心圆渐隐点阵，形成中心亮、边缘淡的沙金纹理。
    private func dotOpacity(row: Int, col: Int) -> Double {
        let rows = compact ? 5 : 8, cols = compact ? 10 : 16
        let dx = Double(col) / Double(cols - 1) - 0.5
        let dy = Double(row) / Double(rows - 1) - 0.5
        let distance = (dx * dx + dy * dy).squareRoot()
        return max(0.12, 0.75 - distance * 1.1)
    }
}

// MARK: - 提示带

/// 浅灰提示带：训练建议等轻量信息；没有证据时不显示，不制造建议。
#if DEBUG
struct BojiTipBand: View {
    let text: String
    var systemImage: String = "info.circle"
    var body: some View {
        HStack(spacing: BojiSpace.tightRow) {
            Image(systemName: systemImage).font(.footnote)
            Text(text).bojiFont(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .foregroundStyle(BojiColor.textSecondary)
        .padding(.horizontal, BojiSpace.general)
        .padding(.vertical, 10)
        .bojiInset(cornerRadius: BojiRadius.input, background: BojiColor.subtleSurface)
    }
}

// MARK: - 页面入口行

/// 图标＋文字＋右箭头，整行可点击。
#endif

struct BojiEntryRow: View {
    let title: String
    let symbol: String
    var detail: String? = nil
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: BojiSpace.general) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .frame(width: 32, height: 32)
                    .background(BojiColor.subtleSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(BojiColor.outline, lineWidth: 0.5)
                    }
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).bojiFont(.body).foregroundStyle(BojiColor.textPrimary)
                    if let detail {
                        Text(detail).bojiFont(.secondary).foregroundStyle(BojiColor.textSecondary)
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(BojiColor.textTertiary)
            }
            .frame(minHeight: BojiSize.minimumTap)
            .contentShape(Rectangle())
        }
        .buttonStyle(BojiRowPressStyle())
    }
}

private struct BojiRowPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.72 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .animation(reduceMotion ? nil : .bojiSnappy, value: configuration.isPressed)
            .bojiOnChange(of: configuration.isPressed) { _, pressed in
                if pressed { BojiHaptics.tick() }
            }
    }
}

// MARK: - 分段进度

/// 分段进度：一格代表一组，完成格实心。收起动作卡与详情共用。
struct BojiSegmentedProgress: View {
    let total: Int
    let completed: Int
    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<max(total, 1), id: \.self) { index in
                Capsule()
                    .fill(index < completed ? BojiColor.emeraldAccent : BojiColor.inputSurface)
                    .frame(height: 6)
                    .animation(.bojiSnappy, value: completed)
            }
        }
        .accessibilityLabel("已完成 \(completed) 组，共 \(total) 组")
    }
}

// MARK: - 组次表骨架

/// 组次表列宽：组号 28pt、完成列 60pt，其余给数值列。
enum BojiSetTable {
    static let numberColumn: CGFloat = 28
    static let previousColumn: CGFloat = 64
    static let completeColumn: CGFloat = 44
    static let rowMinHeight: CGFloat = 48
    static let rowSpacing: CGFloat = 8
}

/// 页内次级操作的统一外观（训练页、首页、计划页共用）：不占整行，高度与字号一致。
/// 只提供外观；调用方用 Button 或 NavigationLink 包住，并加 `.buttonStyle(.bojiTap)`。
struct ClubInlineActionLabel: View {
    let title: String
    var symbol: String? = nil
    var prominent = false

    var body: some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol).font(.caption.weight(.semibold)) }
            Text(title).font(.subheadline.weight(.semibold))
        }
        .foregroundStyle(prominent ? BojiColor.invertedInk : BojiColor.textPrimary)
        .padding(.horizontal, 14)
        .frame(minHeight: 36)
        .background(prominent ? BojiColor.textPrimary : BojiColor.textPrimary.opacity(0.06), in: Capsule())
    }
}

/// 数值格：支持行内快调高亮态与原生数字翻牌过渡。
struct BojiSetNumberCell: View {
    let text: String
    var placeholder: String = "—"
    var isEditing: Bool = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(text.isEmpty ? placeholder : text)
                .bojiFont(.setNumber)
                .contentTransition(.numericText())
                .foregroundStyle(text.isEmpty ? BojiColor.textTertiary : BojiColor.textPrimary)
                .frame(maxWidth: .infinity, minHeight: max(44, BojiSetTable.rowMinHeight - 8))
                .background(
                    isEditing ? BojiColor.timerAccent.opacity(0.14) : BojiColor.inputSurface,
                    in: RoundedRectangle(cornerRadius: BojiRadius.input, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: BojiRadius.input, style: .continuous)
                        .stroke(isEditing ? BojiColor.timerAccent : Color.clear, lineWidth: 1.5)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(BojiRowPressStyle())
        .accessibilityLabel(text.isEmpty ? placeholder : text)
    }
}

// MARK: - 磁吸滑动筛选胶囊 (MatchedGeometry Sliding Chip Row)

/// Native filters use a segmented picker when compact, and a menu for longer lists or large text.
struct BojiChipRow: View {
    let items: [String]
    @Binding var selection: String
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        Group {
            if items.count <= 4, !typeSize.isAccessibilitySize {
                BojiGlassSegmentedBar(selection: $selection, titles: items)
            } else {
                Picker("筛选", selection: $selection) { options }.pickerStyle(.menu)
            }
        }
        .frame(minHeight: 44)
    }
    private var options: some View {
        ForEach(items, id: \.self) { Text($0).tag($0) }
    }
}

#if DEBUG
// MARK: - 布局组件模式库 (LAYOUT_PATTERN_LIBRARY.md 落地)

/// Pattern 1: Asymmetric Hero Banner (非对称视觉主图卡)
struct BojiHeroBanner<Background: View, Action: View>: View {
    let title: String
    let subtitle: String
    var badge: String? = nil
    var aspectRatio: CGFloat = 2.1
    @ViewBuilder let background: () -> Background
    @ViewBuilder let action: () -> Action

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            background()
                .aspectRatio(aspectRatio, contentMode: .fill)
                .clipped()
            LinearGradient(
                colors: [.clear, .black.opacity(0.18), .black.opacity(0.72)],
                startPoint: .center,
                endPoint: .bottom
            )
            VStack(alignment: .leading, spacing: 12) {
                if let badge {
                    Text(badge)
                        .font(.caption2.weight(.bold))
                        .tracking(1.2)
                        .padding(.horizontal, BojiSpace.tightRow)
                        .padding(.vertical, 4)
                        .background(.ultraThinMaterial, in: Capsule())
                        .foregroundStyle(.white)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.85))
                    Text(title)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(.white)
                }
                action()
            }
            .padding(BojiSpace.cardInset)
        }
        .clipShape(RoundedRectangle(cornerRadius: BojiRadius.cover, style: .continuous))
    }
}

/// Pattern 3: Compact Metric Band (紧凑型关键指标带)
struct BojiMetricItem: Identifiable {
    let id = UUID()
    let title: String
    let value: String
    let unit: String
    var note: String? = nil
}

struct BojiMetricBand: View {
    let items: [BojiMetricItem]
    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title)
                        .bojiFont(.label)
                        .foregroundStyle(BojiColor.textSecondary)
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text(item.value)
                            .bojiFont(.setNumber, monospacedDigits: true)
                            .foregroundStyle(BojiColor.textPrimary)
                        if !item.unit.isEmpty {
                            Text(item.unit)
                                .bojiFont(.label)
                                .foregroundStyle(BojiColor.textTertiary)
                        }
                    }
                    if let note = item.note {
                        Text(note)
                            .font(.system(size: 11))
                            .foregroundStyle(BojiColor.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if index < items.count - 1 {
                    Divider()
                        .frame(height: 24)
                        .padding(.horizontal, BojiSpace.tight)
                        .overlay(BojiColor.divider)
                }
            }
        }
        .padding(.horizontal, BojiSpace.cardInset)
        .padding(.vertical, BojiSpace.general)
        .bojiDS3Card()
    }
}

/// Pattern 4: Bento Dual-Column Metric Grid (便当双列数据网格)
struct BojiBentoDualGrid<Left: View, Right: View>: View {
    @ViewBuilder let left: () -> Left
    @ViewBuilder let right: () -> Right
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: 12) {
                    left()
                    right()
                }
            } else {
                HStack(alignment: .top, spacing: 12) {
                    left()
                        .frame(maxWidth: .infinity, alignment: .leading)
                    right()
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

/// Pattern 5: Unified Container Compact List (单容器紧凑列表)
struct BojiUnifiedContainer<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(spacing: 0) {
            content()
        }
        .bojiCard(padding: 0)
    }
}

/// Pattern 6: Progressive Disclosure Section (渐进式折叠面板)
struct BojiProgressiveDisclosure<Summary: View, Detail: View>: View {
    let title: String
    var isExpanded: Binding<Bool>? = nil
    @State private var internalExpanded = false
    @ViewBuilder let summary: () -> Summary
    @ViewBuilder let detail: () -> Detail
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var expanded: Binding<Bool> {
        isExpanded ?? $internalExpanded
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(BojiMotion.cardExpand(reduceMotion: reduceMotion)) {
                    expanded.wrappedValue.toggle()
                }
            } label: {
                HStack {
                    summary()
                    Spacer()
                    Image(systemName: expanded.wrappedValue ? "chevron.up" : "chevron.down")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(BojiColor.textTertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.bojiTap)

            if expanded.wrappedValue {
                Divider().overlay(BojiColor.divider)
                detail()
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .bojiCard()
    }
}



#endif

/// Pair related content at normal sizes; keep every label and action readable at accessibility sizes.
struct BojiAdaptiveGroup<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    var spacing: CGFloat = 12
    @ViewBuilder let content: () -> Content
    private var layout: AnyLayout {
        typeSize >= .xxxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: spacing))
            : AnyLayout(HStackLayout(alignment: .center, spacing: spacing))
    }
    var body: some View { layout { content() } }
}

// MARK: - 统一存为训练包表单 Sheet (第 9 点)

struct SavePlanPackSheet: View {
    let date: Date
    var sessionID: UUID? = nil
    var onSaved: (() -> Void)? = nil

    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var packName: String = ""
    @State private var muscleTag: String = ""
    @State private var errorMessage: String?
    @FocusState private var nameFocused: Bool
    @State private var nameMissing = false

    private var targetExercises: [Exercise] {
        let day = store.log(for: date)
        if let sessionID {
            let sessionExercises = day.exercises.filter { $0.workoutSessionID == sessionID }
            if !sessionExercises.isEmpty { return sessionExercises }
        }
        if !day.trainingLog.exercises.isEmpty {
            return day.trainingLog.exercises
        }
        return day.exercises
    }

    private var totalSetsCount: Int {
        targetExercises.reduce(0) { $0 + $1.sets.count }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("例如：胸背日", text: $packName)
                        .focused($nameFocused)
                        .submitLabel(.done)
                        .onSubmit { nameFocused = false }
                        .bojiOnChange(of: packName) { _, v in
                            if !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { nameMissing = false }
                        }
                    if nameMissing {
                        BojiInlineFieldError(text: "先给训练包起个名字，才能保存")
                            .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                    }
                } header: {
                    Text("训练包名称")
                }

                Section {
                    LabeledContent("动作数量", value: "\(targetExercises.count) 个动作")
                    LabeledContent("总组数", value: "\(totalSetsCount) 组")
                    if !targetExercises.isEmpty {
                        Text(targetExercises.map(\.displayName).joined(separator: "、"))
                            .font(.caption)
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                } header: {
                    Text("内容")
                } footer: {
                    Text("保存后可在训练页套用，动作与组数会一并保存。")
                }

                if let errorMessage {
                    Section {
                        BojiInlineFieldError(text: errorMessage)
                    }
                }
            }.clubSettingsListChrome()
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("存为训练包")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    // BUILD178f #2：不再把按钮置灰（用户不知道为什么点不了），点了直接标出缺什么。
                    Button("保存") {
                        save()
                    }
                }
            }
            .onAppear {
                if let firstMuscle = targetExercises.first?.muscle, !firstMuscle.isEmpty {
                    muscleTag = firstMuscle
                }
                if packName.isEmpty {
                    let prime = !muscleTag.isEmpty ? muscleTag : "综合"
                    packName = "\(ClubDates.label(date, format: "M月d日")) \(prime)训练"
                }
            }
            .clubKeyboardDone()
        }
        .presentationDetents([.medium])
    }

    private func save() {
        let trimmed = packName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            BojiHaptics.warning()
            withAnimation(.bojiSnappy) { nameMissing = true }
            nameFocused = true
            return
        }
        let ok: Bool
        if let sessionID {
            ok = store.saveSessionAsPlanPack(sessionID: sessionID, name: trimmed, muscleTag: muscleTag, on: date)
        } else {
            ok = store.saveDayAsPlanPack(name: trimmed, muscleTag: muscleTag, on: date)
        }
        if ok {
            BojiHaptics.success()
            onSaved?()
            dismiss()
        } else {
            errorMessage = store.takeMessage(fallback: "未能保存训练包，请重试。")
        }
    }
}

// MARK: - 统一添加有氧 Sheet（原生分组快选，一屏直达，区别于开始训练页）

struct AddCardioSheet: View {
    let date: Date
    var onRunSelected: (() -> Void)? = nil
    var onAdded: (() -> Void)? = nil

    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var activeMachine: BojiCardioMachineKind?
    /// 选了跑步但还没打开跑步工作台。留到本页消失后再回调，
    /// 避免和 sheet 退场动画抢同一个呈现位。
    @State private var pendingRunSelection = false
    /// #4：本页内部直接打开跑步工作台（没有外部回调时用，例如训练完成页「顺手来段有氧」）。
    @State private var internalRunMode: BojiRunMode?

    private var isFuture: Bool { ClubDates.isFuture(date) }

    private func startRun(_ mode: BojiRunMode) {
        BojiHaptics.selection()
        if isFuture {
            if store.addQuickCardioExercise(name: mode.title, minutes: mode == .treadmill ? 30 : 20, on: date) {
                onAdded?(); dismiss()
            }
            return
        }
        BojiRunMode.requestedLaunchMode = mode
        if onRunSelected != nil {
            pendingRunSelection = true
            dismiss()
        } else {
            internalRunMode = mode
        }
    }

    private func selectMachine(_ machine: BojiCardioMachineKind) {
        BojiHaptics.selection()
        if isFuture {
            if store.addQuickCardioExercise(name: machine.title, minutes: 20, on: date) {
                onAdded?()
                dismiss()
            }
        } else {
            activeMachine = machine
        }
    }

    private static let primaryIndoorSet: Set<BojiCardioMachineKind> = [
        .treadmill, .inclineWalker, .stairClimber, .cycling, .elliptical, .rowing
    ]

    var body: some View {
        let primaryIndoor = BojiCardioMachineKind.indoorMenu.filter { Self.primaryIndoorSet.contains($0) }
        let otherIndoor = BojiCardioMachineKind.indoorMenu.filter { !Self.primaryIndoorSet.contains($0) }

        NavigationStack {
            List {
                // 1. 户外运动
                Section {
                    Button {
                        startRun(.outdoor)
                    } label: {
                        AppListRow(
                            symbol: "figure.run",
                            title: "户外跑步",
                            subtitle: isFuture ? "加入当天户外跑计划，默认 20 分钟" : "GPS 轨迹记录与实时每公里配速",
                            showsChevron: false
                        ) {
                            Image(systemName: isFuture ? "plus" : "chevron.right")
                                .font(.system(size: ListMetrics.chevronSize, weight: .semibold))
                                .foregroundStyle(BojiColor.textTertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.bojiTapRow)
                    .clubSettingsRowChrome()
                    .listRowSeparator(.hidden)
                } header: {
                    Text("户外运动").textCase(nil)
                } footer: {
                    if isFuture {
                        Text("将添加到 \(ClubDates.label(date, format: "M月d日")) 训练安排（默认 20 分钟）")
                    }
                }

                // 2. 常用室内器械（Apple Fitness 单色原生分组列表，告别花花绿绿 AI 方块网格）
                Section {
                    ForEach(Array(primaryIndoor.enumerated()), id: \.element.id) { idx, machine in
                        indoorMachineRow(machine)
                            .b180SettingsRowDivider(idx < primaryIndoor.count - 1)
                    }
                } header: {
                    Text("常用室内器械").textCase(nil)
                }

                // 3. 其他有氧
                Section {
                    ForEach(Array(otherIndoor.enumerated()), id: \.element.id) { idx, machine in
                        indoorMachineRow(machine)
                            .b180SettingsRowDivider(idx < otherIndoor.count - 1)
                    }
                } header: {
                    Text("其他有氧").textCase(nil)
                }
            }
            .clubSettingsListChrome()
            .listRowSeparator(.hidden)
            .navigationTitle(isFuture ? "安排有氧训练" : "选择有氧训练")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        BojiHaptics.tick()
                        dismiss()
                    }
                }
            }
            .fullScreenCover(item: $activeMachine, onDismiss: {
                if BojiCardioEngine.shared.isSessionActive {
                    dismiss()
                }
            }) { machine in
                BojiCardioSessionSheet(initialMachine: machine, date: date) { _ in
                    onAdded?()
                    dismiss()
                }
            }
            .sheet(item: $internalRunMode, onDismiss: { onAdded?() }) { mode in
                BojiRunLaunchSheet(targetDate: date, initialMode: mode)
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .onDisappear {
            guard pendingRunSelection else { return }
            pendingRunSelection = false
            onRunSelected?()
        }
    }

    private func indoorMachineRow(_ machine: BojiCardioMachineKind) -> some View {
        Button {
            selectMachine(machine)
        } label: {
            AppListRow(
                symbol: machine.symbol,
                title: machine.title,
                subtitle: machineShortTag(machine),
                showsChevron: false
            ) {
                Image(systemName: isFuture ? "plus" : "chevron.right")
                    .font(.system(size: ListMetrics.chevronSize, weight: .semibold))
                    .foregroundStyle(BojiColor.textTertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.bojiTapRow)
        .clubSettingsRowChrome()
    }

    private func machineShortTag(_ machine: BojiCardioMachineKind) -> String {
        switch machine {
        case .inclineWalker: return "速度与坡度爬升"
        case .treadmill: return "速度坡度与跑台配速"
        case .stairClimber: return "爬升米数与楼层"
        case .cycling: return "阻力档位与骑行距离"
        case .elliptical: return "低冲击全身有氧"
        case .rowing: return "阻尼档位与划船距离"
        case .skiErg: return "阻尼档位与拉引燃脂"
        case .jumpRope: return "高强度燃脂计时"
        case .swimming: return "泳池距离与强度"
        case .general: return "自由强度与心率计时"
        }
    }
}




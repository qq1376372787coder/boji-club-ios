import SwiftUI
import UIKit
import PhotosUI

// MARK: - v18：计划封面 = 字体封面（数字 / 标题 / 节奏）+ 自定义照片。旧的拟物模板（打卡卡 / 黑胶套 / 活页本）已下线，
// rawValue（riso / plate / ticket / photo）保持不变，服务端与已存计划包无需迁移。
// 以下为旧注释，仅留档：
// v23：计划专属 3+1 实体器物封面系统
//
// 三套材质、底色、核心器物与情绪完全截然不同的实体计划封面 + 自定义照片：
//   · riso   → 「打卡卡」（Vintage Punch Timecard）：复古暖黄卡纸 + 顶部真实黄铜气眼挂孔 + 7 日物理穿孔槽 + 倾斜红/蓝橡皮印章
//   · plate  → 「黑胶套」（Vinyl Record Sleeve）：曜石深黑底 + 右侧半抽出的反光黑胶碟与高饱和撞色碟心 + 左侧哑光纸套投影
//   · ticket → 「活页本」（Swiss Spiral Manual）：冷灰工程毫米方格纸 + 左侧 3D 金属双线圈活页环 + 倾斜 Dymo 贴纸标签 + 瑞士数字标尺
//   · photo  → 「自定义照片」（Editorial Film Print）：满版实拍照片 + 暗角胶片编排 + 思源黑体 Heavy 压印
// 注：保留 rawValue（riso / plate / ticket / photo）100% 兼容服务端数据库与既有计划包持久化。

enum BojiPlanCoverStyle197: String, CaseIterable, Identifiable, Codable {
    case riso = "riso"
    case plate = "plate"
    case ticket = "ticket"
    case photo = "photo"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .riso: return "巨数"
        case .plate: return "质感"
        case .ticket: return "小票"
        case .photo: return "自定义照片"
        }
    }

    static var templateCases: [BojiPlanCoverStyle197] { [.riso, .plate, .ticket] }

    var packStyle: BojiPackCoverStyle {
        switch self {
        case .plate: return .plate
        case .ticket: return .ticket
        default: return .riso
        }
    }
}

// MARK: - 本地计划自定义封面照片持久化（Documents/BojiPlanCovers/<id>.jpg）

final class BojiPlanLocalCoverStore197: ObservableObject {
    static let shared = BojiPlanLocalCoverStore197()

    @Published private(set) var revision = UUID()
    private let cache = NSCache<NSString, UIImage>()
    private let folderURL: URL

    private init() {
        cache.countLimit = 48
        cache.totalCostLimit = 24 * 1024 * 1024
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        folderURL = docs.appendingPathComponent("BojiPlanCovers", isDirectory: true)
        try? FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        // 观察者要等所有存储属性都初始化完再注册：早于 folderURL 赋值捕获 self，
        // Xcode 26 会报 "variable 'self.folderURL' used before being initialized"。
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.cache.removeAllObjects()
        }
    }

    private func sanitizedKey(_ id: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let cleaned = id.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        let s = String(cleaned)
        return s.isEmpty ? "plan" : s
    }

    private func fileURL(for id: String) -> URL {
        folderURL.appendingPathComponent(sanitizedKey(id) + ".jpg")
    }

    func image(for planID: String) -> UIImage? {
        let key = sanitizedKey(planID) as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let url = fileURL(for: planID)
        guard let img = BojiImagePipeline.shared.thumbnailSync(at: url, maxPixelSize: 960) else { return nil }
        let cost = img.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
        cache.setObject(img, forKey: key, cost: cost)
        return img
    }

    func save(_ image: UIImage?, for planID: String) {
        let key = sanitizedKey(planID) as NSString
        let url = fileURL(for: planID)
        if let image {
            let resized = Self.downscale(image, maxDimension: 1080)
            if let data = resized.jpegData(compressionQuality: 0.84) {
                try? FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
                try? data.write(to: url, options: .atomic)
            }
            cache.setObject(resized, forKey: key)
        } else {
            try? FileManager.default.removeItem(at: url)
            cache.removeObject(forKey: key)
        }
        DispatchQueue.main.async {
            self.revision = UUID()
        }
    }

    private static func downscale(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let size = image.size
        let longest = max(size.width, size.height)
        guard longest > maxDimension, longest > 0 else { return image }
        let ratio = maxDimension / longest
        let target = CGSize(width: round(size.width * ratio), height: round(size.height * ratio))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }
}

/// 轻量级远程封面图内存缓存（避免列表滚动重复拉取或闪烁）。
@MainActor
final class BojiRemoteCoverCache197: ObservableObject {
    static let shared = BojiRemoteCoverCache197()
    private let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 48
        c.totalCostLimit = 24 * 1024 * 1024
        return c
    }()
    private var inflight: Set<String> = []
    @Published private(set) var tick: Int = 0

    private init() {
        cache.countLimit = 80
    }

    func image(for urlString: String?) -> UIImage? {
        guard let urlString, !urlString.isEmpty else { return nil }
        return cache.object(forKey: urlString as NSString)
    }

    func loadIfNeeded(_ urlString: String?) {
        guard let urlString, !urlString.isEmpty,
              cache.object(forKey: urlString as NSString) == nil,
              !inflight.contains(urlString),
              let url = URL(string: urlString) else { return }
        inflight.insert(urlString)
        Task {
            defer { inflight.remove(urlString) }
            var req = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 15)
            req.httpMethod = "GET"
            guard let (data, resp) = try? await URLSession.shared.data(for: req),
                  let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let img = UIImage(data: data) else { return }
            cache.setObject(img, forKey: urlString as NSString)
            tick &+= 1
        }
    }
}

/// 稳定哈希：String.hashValue 每次启动都不同，不能用来选颜色 / 编号 / 点赞基数。
enum BojiStableHash197 {
    static func fnv(_ text: String) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        for byte in text.utf8 {
            h ^= UInt64(byte)
            h = h &* 0x100000001b3
        }
        return h
    }

    static func index(_ text: String, mod: Int) -> Int {
        Int(fnv(text) % UInt64(max(1, mod)))
    }

    static func uuid(_ text: String) -> UUID {
        let a = fnv(text)
        let b = fnv(text + "#boji197")
        var bytes = [UInt8](repeating: 0, count: 16)
        for i in 0..<8 {
            bytes[i] = UInt8(truncatingIfNeeded: a >> UInt64(8 * i))
            bytes[8 + i] = UInt8(truncatingIfNeeded: b >> UInt64(8 * i))
        }
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}

/// 封面上的一天。family == nil 表示休息日。
struct BojiPlanDay197: Equatable {
    let family: BojiPackFamily?
    let moves: Int
}

extension BojiPackFamily {
    /// 克制低饱和的部位色（浅色沉稳、深色通透）。
    func ink197(dark: Bool) -> Color {
        switch self {
        case .push:
            return dark
                ? Color(red: 0.90, green: 0.48, blue: 0.42)
                : Color(red: 0.72, green: 0.30, blue: 0.25)
        case .pull:
            return dark
                ? Color(red: 0.48, green: 0.68, blue: 0.92)
                : Color(red: 0.22, green: 0.42, blue: 0.66)
        case .legs:
            return dark
                ? Color(red: 0.85, green: 0.68, blue: 0.36)
                : Color(red: 0.66, green: 0.48, blue: 0.16)
        case .core:
            return dark
                ? Color(red: 0.48, green: 0.76, blue: 0.62)
                : Color(red: 0.22, green: 0.50, blue: 0.38)
        case .cardio:
            return dark
                ? Color(red: 0.54, green: 0.76, blue: 0.84)
                : Color(red: 0.24, green: 0.50, blue: 0.60)
        }
    }

    var glyph197: String {
        switch self {
        case .push: return "推"
        case .pull: return "拉"
        case .legs: return "腿"
        case .core: return "核"
        case .cardio: return "氧"
        }
    }

    var symbol197: String {
        switch self {
        case .push: return "figure.strengthtraining.traditional"
        case .pull: return "figure.rowing"
        case .legs: return "figure.walk"
        case .core: return "figure.core.training"
        case .cardio: return "figure.run"
        }
    }
}

extension BojiSharedPack189 {
    /// 训练包一天大约练多久：和 WorkoutDurationEstimate 同一口径
    /// （力量组 次数×3 秒 + 组间休息；计时组按秒数；每换动作 +60 秒；开头热身 5 分钟），默认休息 60 秒。
    var estimatedMinutes197: Int {
        guard !moves.isEmpty else { return 0 }
        var seconds = 5.0 * 60
        for (index, move) in moves.enumerated() {
            let sets = max(1, move.count)
            let rest = Double(move.rest ?? 60)
            let work = move.unit == "秒" ? Double(max(1, move.seconds)) : Double(max(1, move.reps)) * 3
            seconds += work * Double(sets) + rest * Double(sets - 1)
            if index < moves.count - 1 { seconds += 60 }
        }
        return max(10, Int((seconds / 60).rounded()))
    }

    var family197: BojiPackFamily {
        let parts = BojiPlanPackEngine.muscleParts(muscleTag)
        return BojiPackFamily.of(parts: parts.isEmpty ? [title] : parts)
    }
}

extension BojiSharedPlan190 {
    var days197: [BojiPlanDay197] {
        let slots = isLoop ? Array(effectiveLoopSequence.prefix(7)) : cycle
        return (0..<7).map { index in
            guard slots.indices.contains(index), let packIndex = slots[index], packs.indices.contains(packIndex) else {
                return BojiPlanDay197(family: nil, moves: 0)
            }
            let pack = packs[packIndex]
            return BojiPlanDay197(family: pack.family197, moves: max(1, pack.moves.count))
        }
    }
}

extension BojiPlanCard190 {
    static func demo197(split: String?, daysPerWeek: Int, seed: String) -> [BojiPlanDay197] {
        let count = min(6, max(2, daysPerWeek))
        let pattern: [BojiPackFamily] = {
            let text = (split ?? "").lowercased()
            if text.contains("推") && text.contains("拉") { return [.push, .pull, .legs] }
            if text.contains("上下") { return [.push, .legs, .pull, .legs] }
            if text.contains("五") || text.contains("胸") { return [.push, .pull, .legs, .push, .core] }
            if text.contains("有氧") || text.contains("减脂") { return [.push, .cardio, .legs, .cardio, .pull] }
            if text.contains("全身") { return [.push, .legs, .pull] }
            switch count {
            case 2: return [.push, .legs]
            case 3: return [.push, .pull, .legs]
            case 4: return [.push, .legs, .pull, .legs]
            case 5: return [.push, .pull, .legs, .push, .core]
            default: return [.push, .pull, .legs, .push, .pull, .legs]
            }
        }()
        let slots: [Int] = {
            switch count {
            case 2: return [0, 3]
            case 3: return [0, 2, 4]
            case 4: return [0, 1, 3, 4]
            case 5: return [0, 1, 2, 4, 5]
            default: return [0, 1, 2, 3, 4, 5]
            }
        }()
        let baseHash = BojiStableHash197.fnv(seed)
        return (0..<7).map { day in
            guard let pos = slots.firstIndex(of: day) else { return BojiPlanDay197(family: nil, moves: 0) }
            let moves = 4 + Int((baseHash >> UInt64((pos % 4) * 8)) % 3)
            return BojiPlanDay197(family: pattern[pos % pattern.count], moves: moves)
        }
    }

    var demoPerWeek197: Int {
        if daysPerWeek > 0 { return daysPerWeek }
        let s = splitLabel ?? ""
        if s.contains("五") { return 5 }
        if s.contains("四") || s.contains("上下") { return 4 }
        if s.contains("六") { return 6 }
        return 3
    }

    var days197: [BojiPlanDay197] {
        let actual = plan.days197
        if actual.contains(where: { $0.family != nil }) { return actual }
        return Self.demo197(split: splitLabel, daysPerWeek: demoPerWeek197, seed: id)
    }
}

// MARK: - 计划封面主视图（3 套实体器物 + 自定义照片）

struct BojiPlanPoster197: View {
    let title: String
    let subtitle: String
    let weeks: Int
    let days: [BojiPlanDay197]
    let seed: String
    var compact: Bool = false
    var mini: Bool = false
    var badge: String? = nil
    var coverStyle: String? = nil
    var coverPhotoURL: String? = nil
    var localPhoto: UIImage? = nil

    @Environment(\.colorScheme) private var scheme
    @ObservedObject private var coverCache = BojiRemoteCoverCache197.shared
    @ObservedObject private var localCoverStore = BojiPlanLocalCoverStore197.shared

    init(
        title: String,
        subtitle: String,
        weeks: Int,
        days: [BojiPlanDay197],
        seed: String,
        compact: Bool = false,
        mini: Bool = false,
        badge: String? = nil,
        coverStyle: String? = nil,
        coverPhotoURL: String? = nil,
        localPhoto: UIImage? = nil
    ) {
        self.title = title
        self.subtitle = subtitle
        self.weeks = weeks
        self.days = days
        self.seed = seed
        self.compact = compact
        self.mini = mini
        self.badge = badge
        self.coverStyle = coverStyle
        self.coverPhotoURL = coverPhotoURL
        self.localPhoto = localPhoto
    }

    private var loop215: BojiSharedPlan190? = nil
    init(card: BojiPlanCard190, overridePlan: BojiSharedPlan190? = nil, compact: Bool = false, mini: Bool = false) {
        let effectivePlan = overridePlan ?? card.plan
        self.title = card.title
        self.subtitle = [card.splitLabel, card.goal].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "  ")
        self.weeks = effectivePlan.weeks > 0 ? effectivePlan.weeks : card.weeks
        self.days = overridePlan != nil ? effectivePlan.days197 : card.days197
        self.loop215 = effectivePlan.isLoop ? effectivePlan : nil
        self.seed = card.id
        self.compact = compact
        self.mini = mini
        self.badge = card.official ? "官方" : nil
        self.coverStyle = card.coverStyle
        self.coverPhotoURL = card.coverPhotoURL
        self.localPhoto = nil
    }

    init(pack: BojiPlanPack197, compact: Bool = false) {
        self.title = pack.title
        self.subtitle = [pack.splitLabel, pack.goal].filter { !$0.isEmpty }.joined(separator: "  ")
        self.weeks = pack.weeks
        self.days = pack.sharedPlan.days197
        self.loop215 = pack.sharedPlan.isLoop ? pack.sharedPlan : nil
        self.seed = pack.id
        self.compact = compact
        self.mini = false
        self.badge = nil
        self.coverStyle = pack.coverStyle
        self.coverPhotoURL = pack.coverPhotoURL
        self.localPhoto = nil
    }

    init(title: String, weeks: Int, daysPerWeek: Int, minutes: Int? = nil, days: [BojiPlanDay197], seed: String, compact: Bool = false, showsWeekdays: Bool = true, demo: Bool = false) {
        self.title = title
        self.subtitle = minutes.map { "约 \($0) 分钟/练" } ?? ""
        self.weeks = weeks
        self.days = days
        self.seed = seed
        self.compact = compact
        self.mini = false
        self.badge = demo ? "示范" : nil
        self.coverStyle = nil
        self.coverPhotoURL = nil
        self.localPhoto = nil
    }

    private var trainingDaysCount: Int { max(1, days.filter { $0.family != nil }.count) }
    private var cornerRadius: CGFloat { mini ? BojiDS3.Radius.small : BojiDS3.Radius.media }
    private var issueNumber: Int { 1 + BojiStableHash197.index(seed + "#issue", mod: 99) }
    private var cleanTitle: String {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? "训练计划" : t
    }
    private var shortTag: String {
        let first = subtitle.components(separatedBy: "  ").first.map { $0.replacingOccurrences(of: "·", with: "").trimmingCharacters(in: .whitespaces) } ?? ""
        return first.isEmpty ? "\(trainingDaysCount) 练/周" : first
    }

    private var wantsPhoto: Bool {
        if localPhoto != nil { return true }
        if coverStyle == BojiPlanCoverStyle197.photo.rawValue { return true }
        if coverStyle == nil, let url = coverPhotoURL, !url.isEmpty { return true }
        if coverStyle == nil, localCoverStore.image(for: seed) != nil { return true }
        return false
    }

    private var resolvedPhoto: UIImage? {
        _ = localCoverStore.revision
        guard wantsPhoto else { return nil }
        return localPhoto ?? localCoverStore.image(for: seed) ?? coverCache.image(for: coverPhotoURL)
    }

    private var resolvedStyle: BojiPlanCoverStyle197 {
        if let raw = coverStyle, let parsed = BojiPlanCoverStyle197(rawValue: raw), parsed != .photo {
            return parsed
        }
        let all = BojiPlanCoverStyle197.templateCases
        return all[BojiStableHash197.index(seed, mod: all.count)]
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            let h = max(1, geo.size.height)
            Group {
                if let img = resolvedPhoto {
                    photoCover(img, w: w, h: h)
                } else {
                    typeCover(w: w, h: h)
                }
            }
            .frame(width: w, height: h)
            .clipped()
        }
        .clipShape(shape)
        .overlay(
            shape.strokeBorder(
                scheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08),
                lineWidth: 0.5
            )
            .allowsHitTesting(false)
        )
        .onAppear { coverCache.loadIfNeeded(coverPhotoURL) }
        .bojiOnChange(of: coverPhotoURL) { _, next in coverCache.loadIfNeeded(next) }
    }

    // MARK: - 自定义照片封面（胶片印相质感）

    private func photoCover(_ photo: UIImage, w: CGFloat, h: CGFloat) -> some View {
        let isTiny = mini || w < 86
        let pad = isTiny ? 6.0 : max(11.0, min(w, h) * 0.072)
        return ZStack(alignment: .topLeading) {
            Color.black
            Image(uiImage: photo)
                .resizable()
                .scaledToFill()
                .frame(width: w, height: h)
                .clipped()

            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.32), location: 0),
                    .init(color: .black.opacity(0.03), location: 0.36),
                    .init(color: .black.opacity(0.80), location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center) {
                    if let badge, !badge.isEmpty, !isTiny {
                        Text(badge)
                            .font(.system(size: max(8.5, w * 0.045), weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(.ultraThinMaterial, in: Capsule())
                    }
                    Spacer(minLength: 0)
                    // v18.5：右上角固定是类型标识（周数已经写在底部那行里）。
                    BojiCoverKindBadge(kind: .plan, look: .photo, coverWidth: w)
                }

                Spacer(minLength: 0)

                if !isTiny {
                    Text(cleanTitle)
                        .font(BojiPosterFont.heavy(max(13, min(22, min(w * 0.105, h * 0.135)))))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .minimumScaleFactor(0.72)

                    HStack(spacing: 6) {
                        Text(loop215.map { $0.span215 + "  " + $0.detectedRhythmShort } ?? "\(weeks) 周  \(trainingDaysCount) 练/周")
                            .font(.system(size: max(9, min(11, w * 0.052)), weight: .semibold))
                            .foregroundStyle(.white.opacity(0.80))
                        Spacer(minLength: 4)
                        let barFlags: [Bool] = {
                            if let lp = loop215 {
                                return Array(lp.effectiveLoopSequence.prefix(8)).map { $0 != nil }
                            }
                            return (0..<7).map { days.indices.contains($0) && days[$0].family != nil }
                        }()
                        HStack(spacing: 3) {
                            ForEach(Array(barFlags.enumerated()), id: \.offset) { _, on in
                                Capsule()
                                    .fill(on ? Color.white : Color.white.opacity(0.28))
                                    .frame(width: on ? 6 : 3, height: 3)
                            }
                        }
                    }
                    .padding(.top, 5)
                }
            }
            .padding(pad)
        }
    }

    // MARK: - v18：字体封面（替代原来的打卡卡 / 黑胶套 / 活页本三套拟物模板）

    private var coverLayout: BojiTypeCoverLayout {
        switch resolvedStyle {
        case .riso, .photo: return .number
        case .plate: return .glass
        case .ticket: return .receipt
        }
    }

    /// 这份计划练得最多的部位家族（质感封面的图标用）。
    private var dominantSymbol: String {
        var counts: [String: Int] = [:]
        for day in days { if let family = day.family { counts[family.symbol197, default: 0] += 1 } }
        return counts.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }?.key ?? "calendar"
    }

    private func typeCover(w: CGFloat, h: CGFloat) -> some View {
        let coverDays: [Bool] = {
            if let lp = loop215 {
                let seq = Array(lp.effectiveLoopSequence.prefix(8))
                return seq.isEmpty ? [true, false] : seq.map { $0 != nil }
            }
            return (0..<7).map { days.indices.contains($0) && days[$0].family != nil }
        }()
        let coverGlyphs: [String?] = {
            if let lp = loop215 {
                return Array(lp.effectiveLoopSequence.prefix(8)).map { slot in
                    slot.flatMap { lp.packs.indices.contains($0) ? lp.packs[$0].family197.glyph197 : nil }
                }
            }
            return (0..<7).map { days.indices.contains($0) ? days[$0].family?.glyph197 : nil }
        }()
        return BojiTypeCover(
            title: cleanTitle,
            kicker: loop215?.detectedRhythmShort ?? (weeks > 0 ? "\(weeks) 周  \(shortTag)" : shortTag),
            bigNumber: loop215.map { String($0.weeks * 7) } ?? "\(trainingDaysCount)",
            unit: loop215 == nil ? "练/周" : "天",
            days: coverDays,
            dayGlyphs: coverGlyphs,
            isLoop: loop215 != nil,
            lines: [
                BojiCoverLine(label: "周期", value: loop215?.span215 ?? "\(max(1, weeks)) 周"),
                BojiCoverLine(label: "节奏", value: loop215?.detectedRhythmShort ?? "\(trainingDaysCount) 练/周"),
                BojiCoverLine(label: "类型", value: shortTag)
            ],
            symbol: dominantSymbol,
            badge: mini ? nil : badge,
            kind: .plan,
            layout: coverLayout,
            tone: BojiTypeCoverTone.tone(seed: seed),
            cornerRadius: 0,
            seed: seed
        )
        .frame(width: w, height: h)
    }
}

// MARK: - 通用计划封面制作台（新建计划 / 发布到广场 / 更换计划包封面 共用）

/// 对标训练包制作台的「切割垫实时封面台 + 3 风格实时缩略小样 + 相册照片」，零文字胶囊敷衍。
struct BojiPlanCoverStudioCard197: View {
    let title: String
    let subtitle: String
    let weeks: Int
    let days: [BojiPlanDay197]
    let seed: String
    @Binding var coverStyle: BojiPlanCoverStyle197
    @Binding var coverPhoto: UIImage?
    var compactPreview: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pickerItem: PhotosPickerItem?

    private var hasPhoto: Bool { coverStyle == .photo && coverPhoto != nil }
    private var resolvedTitle: String {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? "我的训练计划" : t
    }

    var body: some View {
        let previewW: CGFloat = compactPreview ? 142 : 162
        let previewH: CGFloat = compactPreview ? 188 : 216

        VStack(spacing: 16) {
            // 中央实时大封面 + 右下角换照片/还原悬浮圆钮
            ZStack(alignment: .bottomTrailing) {
                BojiPlanPoster197(
                    title: resolvedTitle,
                    subtitle: subtitle,
                    weeks: weeks,
                    days: days,
                    seed: seed,
                    compact: false,
                    coverStyle: coverStyle.rawValue,
                    localPhoto: hasPhoto ? coverPhoto : nil
                )
                .frame(width: previewW, height: previewH)
                .id(hasPhoto ? "photo-\(coverPhoto?.hashValue ?? 0)" : coverStyle.rawValue)
                .transition(
                    reduceMotion
                        ? .opacity
                        : .asymmetric(insertion: .scale(scale: 0.92).combined(with: .opacity), removal: .opacity)
                )
                .accessibilityLabel("计划封面预览")

                HStack(spacing: 8) {
                    if hasPhoto {
                        Button {
                            BojiHaptics.tick()
                            withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.36, dampingFraction: 0.78)) {
                                coverPhoto = nil
                                coverStyle = .riso
                            }
                        } label: {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.system(size: 13, weight: .bold))
                                .frame(width: 34, height: 34)
                                .background(.regularMaterial, in: Circle())
                        }
                        .buttonStyle(.bojiTap)
                        .accessibilityLabel("改回模板封面")
                    }

                    PhotosPicker(selection: $pickerItem, matching: .images) {
                        Image(systemName: hasPhoto ? "photo.on.rectangle" : "camera.fill")
                            .font(.system(size: 13, weight: .bold))
                            .frame(width: 34, height: 34)
                            .background(.regularMaterial, in: Circle())
                    }
                    .buttonStyle(.bojiTap)
                    .accessibilityLabel(hasPhoto ? "更换封面照片" : "从相册上传封面照片")
                }
                .foregroundStyle(BojiColor.textPrimary)
                .offset(x: 12, y: 10)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 4)
            .animation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.40, dampingFraction: 0.74), value: coverStyle)
            .animation(.easeInOut(duration: 0.2), value: hasPhoto)

            // 下方 4 格：数字 / 标题 / 节奏 三种字体封面 + 上传照片
            HStack(alignment: .top, spacing: 10) {
                ForEach(BojiPlanCoverStyle197.templateCases) { style in
                    let selected = !hasPhoto && coverStyle == style
                    Button {
                        guard !selected else { return }
                        BojiHaptics.selection()
                        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.36, dampingFraction: 0.76)) {
                            coverStyle = style
                        }
                    } label: {
                        VStack(spacing: 6) {
                            BojiPlanPoster197(
                                title: resolvedTitle,
                                subtitle: subtitle,
                                weeks: weeks,
                                days: days,
                                seed: seed,
                                compact: true,
                                mini: true,
                                coverStyle: style.rawValue,
                                localPhoto: nil
                            )
                            .frame(maxWidth: .infinity)
                            .aspectRatio(3.0 / 4.0, contentMode: .fit)
                            .overlay(
                                RoundedRectangle(cornerRadius: BojiDS3.Radius.small, style: .continuous)
                                    .strokeBorder(selected ? BojiColor.textPrimary : Color.clear, lineWidth: 2)
                                .padding(-3)
                            )

                            Text(style.label)
                                .font(.system(size: 13, weight: selected ? .semibold : .regular))
                                .foregroundStyle(selected ? BojiColor.textPrimary : BojiColor.textSecondary)
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(.bojiTap)
                    .accessibilityLabel("封面风格 \(style.label)")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }

                // 第 4 格：相册照片选择器（已选照片时实时显示照片缩略图）
                PhotosPicker(selection: $pickerItem, matching: .images) {
                    VStack(spacing: 6) {
                        ZStack {
                            if let photo = coverPhoto {
                                Image(uiImage: photo)
                                    .resizable()
                                    .scaledToFill()
                            } else {
                                BojiColor.cardSurface
                                VStack(spacing: 4) {
                                    Image(systemName: "photo.badge.plus")
                                        .font(.system(size: 18, weight: .semibold))
                                        .foregroundStyle(BojiColor.textPrimary)
                                    Text("相册")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(BojiColor.textSecondary)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .aspectRatio(3.0 / 4.0, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: BojiDS3.Radius.small, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: BojiDS3.Radius.small, style: .continuous)
                                .strokeBorder(
                                    hasPhoto ? BojiColor.textPrimary : BojiColor.outline,
                                    style: StrokeStyle(lineWidth: hasPhoto ? 2 : 1, dash: hasPhoto ? [] : [4, 3])
                                )
                        )

                        Text(hasPhoto ? "换照片" : "照片")
                            .font(.system(size: 13, weight: hasPhoto ? .semibold : .regular))
                            .foregroundStyle(hasPhoto ? BojiColor.textPrimary : BojiColor.textSecondary)
                            .lineLimit(1)
                    }
                }
                .buttonStyle(.bojiTap)
                .accessibilityLabel(hasPhoto ? "更换自定义照片" : "上传自定义封面照片")
            }
            .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: coverStyle)
        }
        .padding(.vertical, 18)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: BojiDS3.Radius.card, style: .continuous))
        .bojiOnChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task {
                defer { pickerItem = nil }
                if let data = try? await item.loadTransferable(type: Data.self),
                   let img = UIImage(data: data) {
                    await MainActor.run {
                        coverPhoto = img
                        coverStyle = .photo
                        BojiHaptics.success()
                    }
                }
            }
        }
    }
}

/// v21 #6：纤细状态竖条 + 等宽序标（D1 / D2），替代旧的单字色块。
struct BojiPlanDayStripe197: View {
    let index: Int
    let family: BojiPackFamily?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let tint = family?.ink197(dark: scheme == .dark) ?? BojiColor.textTertiary
        HStack(spacing: 8) {
            Capsule()
                .fill(tint)
                .frame(width: 3, height: 26)
            Text(String(format: "D%d", index + 1))
                .font(.system(size: 13, weight: .semibold, design: .monospaced).monospacedDigit())
                .foregroundStyle(BojiColor.textSecondary)
                .frame(width: 24, alignment: .leading)
        }
    }
}

/// 保留旧类型签名兼容历史引用。
struct BojiFamilyBadge197: View {
    let family: BojiPackFamily?
    var size: CGFloat = 34
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let tint = family?.ink197(dark: scheme == .dark) ?? BojiColor.textTertiary
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(family != nil ? tint.opacity(scheme == .dark ? 0.18 : 0.10) : BojiColor.brandMist)
            if let family {
                Text(family.glyph197)
                    .font(.system(size: size * 0.42, weight: .semibold))
                    .foregroundStyle(tint)
            } else {
                Text("休")
                    .font(.system(size: size * 0.38, weight: .medium))
                    .foregroundStyle(BojiColor.textTertiary)
            }
        }
        .frame(width: size, height: size)
    }
}

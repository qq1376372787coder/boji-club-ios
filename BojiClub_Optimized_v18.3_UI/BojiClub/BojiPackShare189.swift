import SwiftUI
import UIKit
import PhotosUI
import CoreImage
import CoreImage.CIFilterBuiltins
import VisionKit

// MARK: - BUILD189 #2a：训练包分享 / 导入 / 链接 / 扫码
//
// 分享卡 = 封面 + 动作清单 + 二维码。二维码里是 bojiclub://pack/{code}#d=…（App 自己的链接，不需要域名），
// # 后面是压缩过的精简数据：离线、或者分享服务还没上线时，也能看到动作清单并导入。
// 网络请求沿用 BojiSocialAPI189（AccountService.cloudRequest 同一套鉴权和错误处理）。

// MARK: 分享数据（Codable，带版本号；键名缩短，二维码里装得下）

struct BojiSharedMove189: Codable, Equatable {
    var name: String
    var muscle: String
    var libraryID: String? = nil
    var query: String? = nil
    /// 自定义动作：指向 BojiSharedPack189.customs 里的 key。
    var customKey: String? = nil
    var unit: String = "次"
    var count: Int = 3
    var reps: Int = 10
    var seconds: Int = 30
    var rest: Int? = nil
    /// 分享时勾了「带上我的重量」才有。
    var weight: Double? = nil

    enum CodingKeys: String, CodingKey {
        case name = "n", muscle = "m", libraryID = "l", query = "q", customKey = "c"
        case unit = "u", count = "k", reps = "r", seconds = "s", rest = "t", weight = "w"
    }
}

extension BojiSharedMove189 {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        muscle = try c.decodeIfPresent(String.self, forKey: .muscle) ?? ""
        libraryID = try c.decodeIfPresent(String.self, forKey: .libraryID)
        query = try c.decodeIfPresent(String.self, forKey: .query)
        customKey = try c.decodeIfPresent(String.self, forKey: .customKey)
        unit = try c.decodeIfPresent(String.self, forKey: .unit) ?? "次"
        count = try c.decodeIfPresent(Int.self, forKey: .count) ?? 3
        reps = try c.decodeIfPresent(Int.self, forKey: .reps) ?? 10
        seconds = try c.decodeIfPresent(Int.self, forKey: .seconds) ?? 30
        rest = try c.decodeIfPresent(Int.self, forKey: .rest)
        weight = try c.decodeIfPresent(Double.self, forKey: .weight)
    }
}

/// 包里用到的自定义动作定义：导入时自动建成对方的自定义动作。
struct BojiSharedCustom189: Codable, Equatable {
    var key: String
    var name: String
    var muscle: String
    var equipment: String
    var unit: String

    enum CodingKeys: String, CodingKey {
        case key = "id", name = "n", muscle = "m", equipment = "e", unit = "u"
    }
}

struct BojiSharedPack189: Codable, Equatable {
    static let currentVersion = 1
    var version: Int = BojiSharedPack189.currentVersion
    /// 作者那边训练包的 id（小写 UUID）。
    var sourcePackID: String
    var title: String
    var muscleTag: String
    /// 作者版本：作者那边训练包的修改时间（秒）。导入方据此判断「作者更新了」。
    var revision: Int
    var authorName: String? = nil
    var includesWeight: Bool = false
    var moves: [BojiSharedMove189]
    var customs: [BojiSharedCustom189] = []

    enum CodingKeys: String, CodingKey {
        case version = "v", sourcePackID = "p", title = "ti", muscleTag = "tg", revision = "rv"
        case authorName = "a", includesWeight = "iw", moves = "mv", customs = "cx"
    }
}

extension BojiSharedPack189 {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        sourcePackID = try c.decodeIfPresent(String.self, forKey: .sourcePackID) ?? ""
        title = try c.decode(String.self, forKey: .title)
        muscleTag = try c.decodeIfPresent(String.self, forKey: .muscleTag) ?? "综合"
        revision = try c.decodeIfPresent(Int.self, forKey: .revision) ?? 0
        authorName = try c.decodeIfPresent(String.self, forKey: .authorName)
        includesWeight = try c.decodeIfPresent(Bool.self, forKey: .includesWeight) ?? false
        moves = try c.decodeIfPresent([BojiSharedMove189].self, forKey: .moves) ?? []
        customs = try c.decodeIfPresent([BojiSharedCustom189].self, forKey: .customs) ?? []
    }
}

// MARK: 链接 / 二维码编解码（不依赖 store，任何线程都能用）

enum BojiPackCodec189 {
    static let scheme = "bojiclub"
    static let packHost = "pack"
    /// 以后有了自己的已备案域名再填（比如 "example.com"），同时在 entitlements 加 applinks:域名、服务器放
    /// apple-app-site-association 和 /p/{code} 落地页。nil = 只用 App 自己的 bojiclub:// 链接。
    static let webHost: String? = nil
    /// 分享服务没开通时用的占位 code：只能靠链接 # 后面的精简数据导入。
    static let localCode = "local"
    /// 二维码 L 级纠错最多约 2900 字节，留余量。
    static let maxInlineLength = 2200

    static func inlineToken(_ pack: BojiSharedPack189) -> String? {
        guard let json = try? JSONEncoder().encode(pack),
              let zipped = try? (json as NSData).compressed(using: .zlib) as Data else { return nil }
        return zipped.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func decodeInline(_ token: String) -> BojiSharedPack189? {
        guard !token.isEmpty, token.count <= 4000 else { return nil }
        var text = token.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while text.count % 4 != 0 { text += "=" }
        guard let zipped = Data(base64Encoded: text),
              let json = try? (zipped as NSData).decompressed(using: .zlib) as Data,
              json.count <= 64 * 1024 else { return nil }
        return try? JSONDecoder().decode(BojiSharedPack189.self, from: json)
    }

    static func codeURL(_ code: String) -> URL? {
        let safe = code.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? code
        if let webHost { return URL(string: "https://" + webHost + "/p/" + safe) }
        return URL(string: scheme + "://" + packHost + "/" + safe)
    }

    /// 带精简数据的完整链接（二维码用）。太长时先去掉自定义动作定义，还装不下就只放短链接。
    static func fullURL(code: String, pack: BojiSharedPack189) -> URL? {
        guard let base = codeURL(code) else { return nil }
        var token = inlineToken(pack) ?? ""
        if token.count > maxInlineLength {
            var slim = pack
            slim.customs = []
            token = inlineToken(slim) ?? ""
        }
        guard !token.isEmpty, token.count <= maxInlineLength else { return base }
        return URL(string: base.absoluteString + "#d=" + token) ?? base
    }

    static func qrImage(_ text: String, side: CGFloat = 720) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = text.utf8.count > 1200 ? "L" : "M"
        guard let output = filter.outputImage, output.extent.width > 0 else { return nil }
        let scale = max(1, (side / output.extent.width).rounded(.down))
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let cg = CIContext().createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

/// 打开的分享链接 / 扫到的二维码。
struct BojiPackLink189: Identifiable, Equatable {
    let id = UUID()
    let code: String
    let inline: BojiSharedPack189?

    /// 认 bojiclub://pack/{code}；配了 webHost 时也认 https://{webHost}/p/{code}。都可带 #d= 精简数据。
    static func parse(_ url: URL) -> BojiPackLink189? {
        let scheme = url.scheme?.lowercased()
        let host = url.host?.lowercased()
        let parts = url.path.split(separator: "/").map(String.init)
        let code: String
        if scheme == BojiPackCodec189.scheme, host == BojiPackCodec189.packHost, let first = parts.first {
            code = first
        } else if scheme == "https", let web = BojiPackCodec189.webHost?.lowercased(),
                  host == web || host == "www." + web, parts.count >= 2, parts[0] == "p" {
            code = parts[1]
        } else {
            return nil
        }
        guard !code.isEmpty, code.count <= 64,
              code.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else { return nil }
        var inline: BojiSharedPack189? = nil
        if let fragment = url.fragment, fragment.hasPrefix("d=") {
            inline = BojiPackCodec189.decodeInline(String(fragment.dropFirst(2)))
        }
        return BojiPackLink189(code: code, inline: inline)
    }

    /// 从一段文字里找训练包链接（朋友发来的整段消息、剪贴板）。
    static func find(in text: String) -> BojiPackLink189? {
        let tokens = text.split(whereSeparator: { $0.isWhitespace || "，。：「」“”\"'".contains($0) })
        for token in tokens {
            if let url = URL(string: String(token)), let link = parse(url) { return link }
        }
        return nil
    }
}

// MARK: 导入来源（作者、版本）：只存本机，不进同步数据

struct BojiPackOrigin189: Codable, Equatable {
    var code: String
    var sourcePackID: String
    var authorName: String?
    var revision: Int
    var moveNames: [String]
    /// 用户点过「先不同步」的作者版本，同一版本不再提示。
    var dismissedRevision: Int? = nil
    /// BUILD189 #2b：从训练包市场存下的包，练完时按这个 id 上报。
    var marketID: String? = nil
}

enum BojiPackOriginStore189 {
    private static let key = "boji.packOrigins189"

    /// 键 = 导入后本机训练包 id（小写 UUID）。
    static func all() -> [String: BojiPackOrigin189] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let value = try? JSONDecoder().decode([String: BojiPackOrigin189].self, from: data) else { return [:] }
        return value
    }

    static func origin(for templateID: UUID) -> BojiPackOrigin189? {
        all()[templateID.uuidString.lowercased()]
    }

    static func set(_ origin: BojiPackOrigin189?, for templateID: UUID) {
        var map = all()
        map[templateID.uuidString.lowercased()] = origin
        if let data = try? JSONEncoder().encode(map) { UserDefaults.standard.set(data, forKey: key) }
    }
}

// MARK: 打包（分享方）

@MainActor
enum BojiPackShareBuilder189 {
    static let maxMoves = 30

    static func revision(of template: ManualPlanTemplate) -> Int {
        Int((template.draft.updatedAt ?? template.updatedAt ?? template.createdAt).timeIntervalSince1970)
    }

    static func payload(for template: ManualPlanTemplate, store: AppStore, includeWeight: Bool) -> BojiSharedPack189 {
        let movements = Array(BojiPlanPackEngine.movements(from: template).prefix(maxMoves))
        var definitions: [UUID: CustomExercise] = [:]
        for item in store.customExercises { definitions[item.id] = item }
        var customs: [BojiSharedCustom189] = []
        var seen = Set<UUID>()
        var moves: [BojiSharedMove189] = []
        for movement in movements {
            var key: String? = nil
            if let customID = movement.customID, let definition = definitions[customID] {
                let customKey = customID.uuidString.lowercased()
                key = customKey
                if !seen.contains(customID) {
                    seen.insert(customID)
                    customs.append(BojiSharedCustom189(key: customKey, name: definition.name, muscle: definition.muscle,
                                                       equipment: definition.equipment, unit: definition.unit))
                }
            }
            let sets = movement.effectiveSets
            let heaviest = sets.compactMap { $0.weight }.max() ?? movement.weight
            moves.append(BojiSharedMove189(
                name: movement.name,
                muscle: movement.muscle,
                libraryID: movement.libraryID,
                query: movement.query,
                customKey: key,
                unit: movement.unit,
                count: max(1, sets.count),
                reps: sets.first?.reps ?? movement.reps,
                seconds: sets.first?.durationSeconds ?? movement.seconds,
                rest: movement.restSeconds,
                weight: includeWeight && movement.unit != "秒" && heaviest > 0 ? heaviest : nil
            ))
        }
        return BojiSharedPack189(
            sourcePackID: template.id.uuidString.lowercased(),
            title: template.draft.title,
            muscleTag: template.draft.planIntent ?? "综合",
            revision: revision(of: template),
            includesWeight: includeWeight,
            moves: moves,
            customs: customs
        )
    }
}

// MARK: 导入（接收方）

@MainActor
enum BojiPackImporter189 {
    /// 导入者自己练过的重量：同一个库动作 → 同名动作 → 同类动作（同一个动作库检索词），都没有就空着。
    static func lastWeight(store: AppStore, libraryID: String?, query: String?, name: String) -> Double? {
        let lowered = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var tests: [(Exercise) -> Bool] = []
        if let libraryID, !libraryID.isEmpty { tests.append { $0.libraryID == libraryID } }
        if !lowered.isEmpty { tests.append { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == lowered } }
        if let query, !query.isEmpty {
            let q = query.lowercased()
            tests.append { ($0.libraryQuery ?? "").lowercased() == q }
        }
        let days = store.state.days
        let keys = days.keys.sorted(by: >)
        for test in tests {
            for key in keys {
                guard let log = days[key] else { continue }
                for exercise in log.exercises where test(exercise) {
                    if let weight = exercise.sets.filter({ $0.completed && $0.weight > 0 }).map({ $0.weight }).max() {
                        return weight
                    }
                }
            }
        }
        return nil
    }

    /// 自定义动作：已有同名的直接用，没有就新建。返回 分享 key → 本机自定义动作 id。
    static func ensureCustoms(_ shared: BojiSharedPack189, store: AppStore) -> [String: UUID] {
        var map: [String: UUID] = [:]
        for custom in shared.customs {
            let probe = CustomExercise(name: custom.name)
            guard !probe.normalizedName.isEmpty else { continue }
            if let existing = store.customExercises.first(where: { $0.normalizedName == probe.normalizedName }) {
                map[custom.key] = existing.id
                continue
            }
            let definition = CustomExercise(
                name: String(custom.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60)),
                muscle: CustomExercise.muscles.contains(custom.muscle) ? custom.muscle : "",
                equipment: String(custom.equipment.prefix(60)),
                unit: custom.unit == "秒" ? "秒" : "次"
            )
            if store.saveCustomExercise(definition) { map[custom.key] = definition.id }
        }
        return map
    }

    static func movements(_ shared: BojiSharedPack189, customMap: [String: UUID], store: AppStore, fillWeights: Bool) -> [ManualPlanMovement] {
        let maxWeight = Double(RecordLimits.maximumWeight)
        let maxReps = Int(RecordLimits.maximumReps)
        let maxSeconds = Int(RecordLimits.maximumSeconds)
        var result: [ManualPlanMovement] = []
        for move in shared.moves.prefix(BojiPackShareBuilder189.maxMoves) {
            let name = String(move.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(100))
            guard !name.isEmpty else { continue }
            let unit = move.unit == "秒" ? "秒" : "次"
            let customID = move.customKey.flatMap { customMap[$0] }
            var weight: Double = 0
            if unit != "秒" {
                let mine = fillWeights ? lastWeight(store: store, libraryID: move.libraryID, query: move.query, name: name) : nil
                weight = min(max(mine ?? move.weight ?? 0, 0), maxWeight)
            }
            let muscle = move.muscle.trimmingCharacters(in: .whitespacesAndNewlines)
            result.append(ManualPlanMovement(
                name: name,
                muscle: muscle.isEmpty ? "未指定" : String(muscle.prefix(40)),
                query: move.query,
                libraryID: move.libraryID,
                customID: customID,
                unit: unit,
                count: min(max(move.count, 1), 50),
                weight: weight,
                reps: min(max(move.reps, 1), maxReps),
                seconds: min(max(move.seconds, 1), maxSeconds),
                restSeconds: move.rest.map { min(max($0, 0), 3600) }
            ))
        }
        return result
    }

    private static func blueprint(_ shared: BojiSharedPack189, moves: [ManualPlanMovement]) -> BojiPlanPackBlueprint {
        let title = shared.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let tag = shared.muscleTag.trimmingCharacters(in: .whitespacesAndNewlines)
        return BojiPlanPackBlueprint(
            stableID: UUID(),
            name: String((title.isEmpty ? "朋友分享的训练包" : title).prefix(80)),
            muscleTag: String((tag.isEmpty ? "综合" : tag).prefix(40)),
            systemPreset: false,
            movements: moves
        )
    }

    /// 预览用：不建自定义动作、不查历史重量、不保存。
    static func previewTemplate(_ shared: BojiSharedPack189, store: AppStore) -> ManualPlanTemplate {
        BojiPlanPackEngine.template(from: blueprint(shared, moves: movements(shared, customMap: [:], store: store, fillWeights: false)))
    }

    /// 存到我的训练包，并记下来源（作者、版本）。
    static func importPack(_ shared: BojiSharedPack189, code: String, store: AppStore) -> ManualPlanTemplate? {
        let customMap = ensureCustoms(shared, store: store)
        let moves = movements(shared, customMap: customMap, store: store, fillWeights: true)
        guard !moves.isEmpty else { return nil }
        let template = BojiPlanPackEngine.template(from: blueprint(shared, moves: moves))
        guard store.saveSyncedPlanTemplate(template) else { return nil }
        BojiPackOriginStore189.set(BojiPackOrigin189(code: code, sourcePackID: shared.sourcePackID, authorName: shared.authorName,
                                                     revision: shared.revision, moveNames: moves.map { $0.name }), for: template.id)
        return template
    }

    /// 作者更新后同步：动作换成作者的新版本（重量仍按导入者自己的历史填）。
    static func applyUpdate(_ shared: BojiSharedPack189, to template: ManualPlanTemplate, code: String, store: AppStore) -> Bool {
        let customMap = ensureCustoms(shared, store: store)
        let moves = movements(shared, customMap: customMap, store: store, fillWeights: true)
        guard !moves.isEmpty else { return false }
        let updated = BojiPlanPackEngine.replacingMovements(template, movements: moves, title: shared.title, muscleTag: shared.muscleTag)
        guard store.saveSyncedPlanTemplate(updated) else { return false }
        BojiPackOriginStore189.set(BojiPackOrigin189(code: code, sourcePackID: shared.sourcePackID, authorName: shared.authorName,
                                                     revision: shared.revision, moveNames: moves.map { $0.name }), for: template.id)
        return true
    }

    nonisolated static func changeSummary(old: [String], new: [String]) -> String {
        let added = new.filter { !old.contains($0) }.count
        let removed = old.filter { !new.contains($0) }.count
        if added > 0 && removed > 0 { return "加了 \(added) 个动作，去掉了 \(removed) 个" }
        if added > 0 { return "加了 \(added) 个动作" }
        if removed > 0 { return "去掉了 \(removed) 个动作" }
        return "调整了组数和次数"
    }
}

// MARK: - 接口（服务端按这些结构实现）

struct BojiPackShareRequest189: Encodable {
    let source_pack_id: String
    let revision: Int
    let includes_weight: Bool
    let pack: BojiSharedPack189
}

struct BojiPackShareResponse189: Decodable {
    let code: String
    let url: String?
    let qr_payload: String?
}

struct BojiPackFetchResponse189: Decodable {
    struct Author: Decodable {
        let id: Int?
        let name: String?
    }
    let code: String?
    let pack: BojiSharedPack189
    let author: Author?
}

struct BojiPackUpdateRequest189: Encodable {
    struct Item: Encodable {
        let code: String
        let revision: Int
    }
    let items: [Item]
}

struct BojiPackUpdateResponse189: Decodable {
    struct Update: Decodable {
        let code: String
        let revision: Int
        let pack: BojiSharedPack189
    }
    let updates: [Update]
}

@MainActor
enum BojiPackShareText189 {
    static func name(_ move: BojiSharedMove189) -> String {
        move.customKey == nil ? ExerciseNames.display(move.name, id: move.libraryID, query: move.query) : move.name
    }

    static func dose(_ move: BojiSharedMove189) -> String {
        let base = move.unit == "秒" ? "\(move.count) 组 × \(move.seconds) 秒" : "\(move.count) 组 × \(move.reps) 次"
        guard let weight = move.weight, weight > 0 else { return base }
        let text = weight.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(weight)) : String(format: "%.1f", weight)
        return base + "  " + text + " kg"
    }

    static func validCode(_ code: String) -> Bool {
        !code.isEmpty && code.count <= 64 && code.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }
}

// MARK: - 分享卡（固定浅色，保存成图片也好看）

@MainActor
struct BojiPackShareCard189: View {
    let template: ManualPlanTemplate
    let shared: BojiSharedPack189
    let qr: UIImage?
    let linkText: String?
    let cover: UIImage?

    private let ink = Color.black
    private let muted = Color(white: 0.42)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BojiPackPoster(template: template, photo: cover)
                .frame(width: 360)
                .clipped()
            VStack(alignment: .leading, spacing: 8) {
                Text(shared.title)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(ink)
                    .lineLimit(2)
                Text("\(shared.moves.count) 个动作  \(shared.moves.reduce(0) { $0 + $1.count }) 组")
                    .font(.system(size: 13))
                    .foregroundStyle(muted)
                ForEach(Array(shared.moves.enumerated()), id: \.offset) { index, move in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(index + 1)")
                            .monospacedDigit()
                            .foregroundStyle(muted)
                            .frame(width: 20, alignment: .leading)
                        Text(BojiPackShareText189.name(move))
                            .foregroundStyle(ink)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Text(BojiPackShareText189.dose(move))
                            .foregroundStyle(muted)
                            .lineLimit(1)
                    }
                    .font(.system(size: 14))
                }
                Rectangle().fill(Color(white: 0.88)).frame(height: 0.5).padding(.vertical, 6)
                HStack(spacing: 14) {
                    if let qr {
                        Image(uiImage: qr)
                            .interpolation(.none)
                            .resizable()
                            .frame(width: 92, height: 92)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("扫码导入这个训练包")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(ink)
                        Text(shared.includesWeight ? "带着我的重量，你练过的动作按你自己的填" : "重量按你自己练过的填")
                            .font(.system(size: 12))
                            .foregroundStyle(muted)
                        if let linkText {
                            Text(linkText)
                                .font(.system(size: 11))
                                .foregroundStyle(muted)
                                .lineLimit(1)
                        }
                    }
                }
            }
            .padding(20)
        }
        .frame(width: 360)
        .background(Color.white)
    }
}

// MARK: - 分享面板：训练包「⋯」→「分享」

@MainActor
struct BojiPackShareSheet189: View {
    let pack: ManualPlanTemplate
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var account: AccountService
    @Environment(\.dismiss) private var dismiss
    @State private var includeWeight = false
    @State private var code = BojiPackCodec189.localCode
    @State private var serverReady = false
    @State private var loading = true
    @State private var notice: String?
    @State private var rendered: UIImage?

    private var shared: BojiSharedPack189 {
        BojiPackShareBuilder189.payload(for: pack, store: store, includeWeight: includeWeight)
    }
    private var qrText: String {
        (BojiPackCodec189.fullURL(code: code, pack: shared) ?? BojiPackCodec189.codeURL(code))?.absoluteString ?? ""
    }
    private var shortLink: String? {
        serverReady ? BojiPackCodec189.codeURL(code)?.absoluteString : nil
    }

    private func card() -> BojiPackShareCard189 {
        BojiPackShareCard189(template: pack, shared: shared, qr: BojiPackCodec189.qrImage(qrText),
                             linkText: shortLink, cover: BojiPackCoverStore.shared.image(for: pack.id))
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 16) {
                    card()
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(BojiColor.outline, lineWidth: 0.5))
                        .shadow(color: .black.opacity(0.12), radius: 16, y: 6)
                        .padding(.top, 8)
                    Toggle("带上我的重量", isOn: $includeWeight)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .padding(.horizontal, 4)
                    Text("默认不带重量：朋友导入后，每个动作按他自己练过的重量填。")
                        .font(.system(size: 12))
                        .foregroundStyle(BojiColor.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                    if !loading && !serverReady {
                        Text("分享链接服务还没开通。二维码里带着整份动作清单，朋友扫码照样能导入。")
                            .font(.system(size: 12))
                            .foregroundStyle(BojiColor.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 4)
                    }
                    actions
                    if let notice {
                        Text(notice)
                            .font(.system(size: 13))
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 28)
            }
            .navigationTitle("分享训练包")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .task { await register() }
            .bojiOnChange(of: includeWeight) { _, _ in
                Task { await register() }
            }
        }
    }

    private var actions: some View {
        VStack(spacing: 10) {
            if let rendered {
                ShareLink(item: Image(uiImage: rendered), preview: SharePreview(pack.draft.title, image: Image(uiImage: rendered))) {
                    Label("发给朋友", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .regular))
            } else {
                ProgressView().frame(height: 44)
            }
            HStack(spacing: 10) {
                Button { saveImage() } label: {
                    Label("保存图片", systemImage: "square.and.arrow.down").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(rendered == nil)
                Button { copyLink() } label: {
                    Label("复制链接", systemImage: "link").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private func register() async {
        loading = true
        let payload = shared
        if account.user != nil {
            let body = BojiPackShareRequest189(source_pack_id: payload.sourcePackID, revision: payload.revision,
                                               includes_weight: includeWeight, pack: payload)
            switch await BojiSocialAPI189.send(BojiPackShareResponse189.self, account: account, path: "/packs/share", method: "POST", body: BojiSocialAPI189.encode(body)) {
            case .ok(let response):
                if BojiPackShareText189.validCode(response.code) {
                    code = response.code
                    serverReady = true
                } else {
                    code = BojiPackCodec189.localCode
                    serverReady = false
                }
            case .unavailable:
                code = BojiPackCodec189.localCode
                serverReady = false
            case .failed(let message):
                code = BojiPackCodec189.localCode
                serverReady = false
                if !message.isEmpty { notice = message }
            }
        }
        loading = false
        refreshImage()
    }

    private func refreshImage() {
        let renderer = ImageRenderer(content: card())
        renderer.scale = 3
        renderer.proposedSize = ProposedViewSize(width: 360, height: nil)
        rendered = renderer.uiImage
    }

    private func saveImage() {
        guard let rendered else { return }
        UIImageWriteToSavedPhotosAlbum(rendered, nil, nil, nil)
        BojiHaptics.success()
        BojiToastCenter.shared.show("已保存到相册")
    }

    private func copyLink() {
        let link = shortLink ?? qrText
        UIPasteboard.general.string = "「" + pack.draft.title + "」薄肌俱乐部训练包。复制这段话，打开薄肌俱乐部 › 训练包 › 扫一扫 › 粘贴导入：" + link
        BojiHaptics.success()
        BojiToastCenter.shared.show("链接已复制")
    }
}

// MARK: - 打开链接 / 扫码后的预览

@MainActor
struct BojiPackLinkSheet189: View {
    let link: BojiPackLink189
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var account: AccountService
    @Environment(\.dismiss) private var dismiss
    @State private var shared: BojiSharedPack189?
    @State private var authorName: String?
    @State private var loading = true
    @State private var failure: String?
    @State private var imported: ManualPlanTemplate?
    @State private var note: String?

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    content
                }
                .padding(20)
            }
            .navigationTitle("朋友分享的训练包")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
            .task { await load() }
        }
    }

    @ViewBuilder private var content: some View {
        if let shared {
            let preview = BojiPackImporter189.previewTemplate(shared, store: store)
            HStack(alignment: .top, spacing: 14) {
                BojiPackPoster(template: preview)
                    .frame(width: 120)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 6) {
                    Text(preview.draft.title)
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(BojiColor.textPrimary)
                    if let authorName, !authorName.isEmpty {
                        Text("来自 " + authorName)
                            .font(.system(size: 13))
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                    Text("\(shared.moves.count) 个动作  约 \(WorkoutDurationEstimate.minutes(movements: BojiPlanPackEngine.movements(from: preview), defaultRest: 60)) 分钟")
                        .font(.system(size: 13))
                        .foregroundStyle(BojiColor.textSecondary)
                }
            }
            Text(shared.includesWeight ? "带着作者的重量。存下后，你练过的动作换成你自己的重量。" : "重量按你自己练过的填，没练过的空着。")
                .font(.system(size: 12))
                .foregroundStyle(BojiColor.textSecondary)
            BojiGlassCard {
                ForEach(Array(shared.moves.enumerated()), id: \.offset) { index, move in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(index + 1)")
                            .monospacedDigit()
                            .foregroundStyle(BojiColor.textSecondary)
                            .frame(width: 20, alignment: .leading)
                        Text(BojiPackShareText189.name(move))
                            .foregroundStyle(BojiColor.textPrimary)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Text(BojiPackShareText189.dose(move))
                            .foregroundStyle(BojiColor.textSecondary)
                            .lineLimit(1)
                    }
                    .font(.system(size: 14))
                }
            }
            if let note {
                Text(note)
                    .font(.system(size: 13))
                    .foregroundStyle(BojiColor.textSecondary)
            }
            Button { trainToday() } label: {
                Text("今天就练这个").frame(maxWidth: .infinity)
            }
            .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .regular))
            Button { save() } label: {
                Text(imported == nil ? "存到我的训练包" : "已存到我的训练包").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .disabled(imported != nil)
        } else if loading {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.top, 60)
        } else {
            VStack(spacing: 10) {
                Image(systemName: "link.badge.plus")
                    .font(.system(size: 36))
                    .foregroundStyle(BojiColor.textSecondary)
                Text(failure ?? "这个分享链接打不开了。")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .multilineTextAlignment(.center)
                Text("可以让朋友重新分享一次，或者直接扫他分享卡上的二维码。")
                    .font(.system(size: 13))
                    .foregroundStyle(BojiColor.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 60)
        }
    }

    private func load() async {
        defer { loading = false }
        if link.code != BojiPackCodec189.localCode, account.user != nil {
            switch await BojiSocialAPI189.send(BojiPackFetchResponse189.self, account: account, path: "/packs/s/" + link.code) {
            case .ok(let response):
                shared = response.pack
                authorName = response.author?.name ?? response.pack.authorName
                return
            case .unavailable:
                break
            case .failed(let message):
                if link.inline == nil, !message.isEmpty { failure = message }
            }
        }
        if let inline = link.inline {
            shared = inline
            authorName = inline.authorName
            return
        }
        if account.user == nil {
            failure = "登录后才能打开这个训练包。"
        } else if failure == nil {
            failure = "这个分享链接打不开了。"
        }
    }

    private func save() {
        guard imported == nil, let shared else { return }
        if let template = BojiPackImporter189.importPack(shared, code: link.code, store: store) {
            imported = template
            note = "已存到「我的训练包」。"
            BojiHaptics.success()
        } else {
            note = store.message ?? "没存上，稍后再试。"
        }
    }

    private func trainToday() {
        guard let shared else { return }
        guard store.requireMemberWrite(.addToPlan, retry: {}) else { return }
        let template: ManualPlanTemplate
        if let imported {
            template = imported
        } else {
            guard let made = BojiPackImporter189.importPack(shared, code: link.code, store: store) else {
                note = store.message ?? "没存上，稍后再试。"
                return
            }
            imported = made
            template = made
        }
        guard store.applyPlanPack(template, on: Date(), mode: .append) else {
            note = store.message ?? "没能加到今天的训练。"
            return
        }
        BojiHaptics.success()
        dismiss()
        let key = ClubDates.key(Date())
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            NotificationCenter.default.post(name: .clubAIStartTraining, object: nil, userInfo: ["date": key])
        }
    }
}

// MARK: - 扫一扫（VisionKit；不支持的设备给降级提示）

@MainActor
struct BojiPackScanner189: UIViewControllerRepresentable {
    let onFound: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFound: onFound) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let controller = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])],
            qualityLevel: .balanced,
            recognizesMultipleItems: false,
            isHighFrameRateTrackingEnabled: false,
            isHighlightingEnabled: true
        )
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {
        if !controller.isScanning { try? controller.startScanning() }
    }

    static func dismantleUIViewController(_ controller: DataScannerViewController, coordinator: Coordinator) {
        controller.stopScanning()
    }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onFound: (String) -> Void
        private var fired = false

        init(onFound: @escaping (String) -> Void) { self.onFound = onFound }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            guard !fired else { return }
            for item in addedItems {
                if case .barcode(let barcode) = item, let text = barcode.payloadStringValue, !text.isEmpty {
                    fired = true
                    dataScanner.stopScanning()
                    BojiHaptics.success()
                    onFound(text)
                    return
                }
            }
        }
    }
}

@MainActor
struct BojiPackScanSheet189: View {
    let onFound: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var pickedPhoto: PhotosPickerItem?
    @State private var scanError: String?

    var body: some View {
        NavigationStack {
            Group {
                if DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
                    BojiPackScanner189(onFound: onFound)
                        .ignoresSafeArea()
                        .overlay(alignment: .bottom) {
                            VStack(spacing: 12) {
                                if let scanError {
                                    Text(scanError)
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 8)
                                        .background(.red.opacity(0.82), in: Capsule())
                                }
                                Text("对准分享海报二维码，或从相册选图 / 粘贴口令")
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 9)
                                    .background(.black.opacity(0.55), in: Capsule())

                                HStack(spacing: 12) {
                                    PhotosPicker(selection: $pickedPhoto, matching: .images) {
                                        Label("相册识码", systemImage: "photo.on.rectangle")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 16)
                                            .frame(height: 40)
                                            .background(.ultraThinMaterial, in: Capsule())
                                    }

                                    Button {
                                        let text = UIPasteboard.general.string ?? ""
                                        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                            scanError = "剪贴板里还没有计划口令或链接"
                                            BojiHaptics.warning()
                                        } else {
                                            BojiHaptics.selection()
                                            onFound(text)
                                        }
                                    } label: {
                                        Label("粘贴口令", systemImage: "doc.on.clipboard")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 16)
                                            .frame(height: 40)
                                            .background(.ultraThinMaterial, in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.bottom, 36)
                        }
                } else {
                    VStack(spacing: 16) {
                        Image(systemName: "qrcode.viewfinder")
                            .font(.system(size: 42))
                            .foregroundStyle(BojiColor.textSecondary)
                        Text("扫码或导入计划")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                        Text("当前设备暂不支持实时相机扫码，你可以从相册选择分享海报识别二维码，或复制口令后直接粘贴导入。")
                            .font(.system(size: 13.5))
                            .foregroundStyle(BojiColor.textSecondary)
                            .multilineTextAlignment(.center)
                        if let scanError {
                            Text(scanError)
                                .font(.footnote)
                                .foregroundStyle(BojiSemantic.danger)
                        }
                        HStack(spacing: 10) {
                            PhotosPicker(selection: $pickedPhoto, matching: .images) {
                                Label("相册选图识码", systemImage: "photo")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(BojiColor.textPrimary)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 46)
                                    .clubFloatingGlass(in: Capsule())
                            }
                            Button {
                                onFound(UIPasteboard.general.string ?? "")
                            } label: {
                                Label("粘贴口令", systemImage: "doc.on.clipboard")
                            }
                            .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .regular, fillsWidth: true))
                        }
                        .padding(.top, 4)
                    }
                    .padding(28)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.appBackground.ignoresSafeArea())
                }
            }
            .navigationTitle("扫一扫")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("粘贴导入") { onFound(UIPasteboard.general.string ?? "") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
            .bojiOnChange(of: pickedPhoto) { _, item in
                guard let item else { return }
                Task {
                    defer { pickedPhoto = nil }
                    guard let data = try? await item.loadTransferable(type: Data.self),
                          let ui = UIImage(data: data),
                          let payload = Self.decodeQRCode(from: ui) else {
                        BojiHaptics.warning()
                        scanError = "未在这张图片里识别到有效二维码"
                        return
                    }
                    BojiHaptics.success()
                    scanError = nil
                    onFound(payload)
                }
            }
        }
    }

    private static func decodeQRCode(from image: UIImage) -> String? {
        let ciImage: CIImage? = {
            if let existing = image.ciImage { return existing }
            if let cg = image.cgImage { return CIImage(cgImage: cg) }
            return nil
        }()
        guard let ciImage else { return nil }
        let detector = CIDetector(
            ofType: CIDetectorTypeQRCode,
            context: nil,
            options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]
        )
        let features = detector?.features(in: ciImage) as? [CIQRCodeFeature] ?? []
        return features.compactMap(\.messageString).first(where: { !$0.isEmpty })
    }
}

// MARK: - 作者更新提示

struct BojiPackUpdate189: Identifiable, Equatable {
    /// 本机训练包 id。
    let id: UUID
    let title: String
    let code: String
    let pack: BojiSharedPack189
    let summary: String
}

@MainActor
final class BojiPackUpdateCenter189: ObservableObject {
    static let shared = BojiPackUpdateCenter189()
    @Published private(set) var pending: [BojiPackUpdate189] = []
    private var lastCheck: Date?

    func check(account: AccountService, store: AppStore) async {
        guard account.user != nil else { return }
        if let lastCheck, Date().timeIntervalSince(lastCheck) < 600 { return }
        let origins = BojiPackOriginStore189.all()
        var byCode: [String: (templateID: UUID, origin: BojiPackOrigin189, title: String)] = [:]
        for template in store.syncedPlanTemplates() {
            guard let origin = origins[template.id.uuidString.lowercased()], origin.code != BojiPackCodec189.localCode else { continue }
            byCode[origin.code] = (template.id, origin, template.draft.title)
        }
        guard !byCode.isEmpty else { return }
        lastCheck = Date()
        let body = BojiPackUpdateRequest189(items: byCode.map { BojiPackUpdateRequest189.Item(code: $0.key, revision: $0.value.origin.revision) })
        guard case .ok(let response) = await BojiSocialAPI189.send(BojiPackUpdateResponse189.self, account: account, path: "/packs/updates", method: "POST", body: BojiSocialAPI189.encode(body)) else { return }
        var found: [BojiPackUpdate189] = []
        for update in response.updates {
            guard let entry = byCode[update.code], update.revision > entry.origin.revision,
                  update.revision != entry.origin.dismissedRevision else { continue }
            let summary = BojiPackImporter189.changeSummary(old: entry.origin.moveNames, new: update.pack.moves.map { $0.name })
            found.append(BojiPackUpdate189(id: entry.templateID, title: entry.title, code: update.code, pack: update.pack, summary: summary))
        }
        pending = found
    }

    func dismiss(_ item: BojiPackUpdate189) {
        if var origin = BojiPackOriginStore189.origin(for: item.id) {
            origin.dismissedRevision = item.pack.revision
            BojiPackOriginStore189.set(origin, for: item.id)
        }
        pending.removeAll { $0.id == item.id }
    }

    @discardableResult
    func sync(_ item: BojiPackUpdate189, store: AppStore) -> Bool {
        defer { pending.removeAll { $0.id == item.id } }
        guard let template = store.syncedPlanTemplates().first(where: { $0.id == item.id }) else { return false }
        let ok = BojiPackImporter189.applyUpdate(item.pack, to: template, code: item.code, store: store)
        if ok { BojiHaptics.success() }
        return ok
    }
}

// MARK: - 挂在训练包列表上：分享面板、扫一扫、链接预览、作者更新提示

@MainActor
struct BojiPackShareHost189: ViewModifier {
    @Binding var sharingPack: ManualPlanTemplate?
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var account: AccountService
    @ObservedObject private var updates = BojiPackUpdateCenter189.shared
    @State private var scanning = false
    @State private var link: BojiPackLink189?
    @State private var scanError: String?
    @State private var showingMarket = false

    func body(content: Content) -> some View {
        // BUILD195 #11：左上角的「扫一扫」和「训练包市场」下线（训练包分享走「分享」按钮，市场已并进计划广场）。
        // 朋友发来的训练包链接仍由 App 根部打开预览，不受影响。
        content
            .sheet(item: $sharingPack) { pack in
                BojiPackShareSheet189(pack: pack)
            }
            .sheet(item: $link) { item in
                BojiPackLinkSheet189(link: item)
            }
            .task { await updates.check(account: account, store: store) }
            .alert("作者更新了这个训练包", isPresented: Binding(get: { updates.pending.first != nil }, set: { _ in }), presenting: updates.pending.first) { item in
                Button("同步") { updates.sync(item, store: store) }
                Button("先不同步", role: .cancel) { updates.dismiss(item) }
            } message: { item in
                Text("「" + item.title + "」" + item.summary + "。同步后动作换成作者的新版本，重量仍按你自己练过的填。")
            }
            .alert("扫不出来", isPresented: Binding(get: { scanError != nil }, set: { if !$0 { scanError = nil } })) {
                Button("好", role: .cancel) { scanError = nil }
            } message: {
                Text(scanError ?? "")
            }
    }

    private func handleScan(_ text: String) {
        scanning = false
        let parsed = BojiPackLink189.find(in: text)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            if let parsed {
                link = parsed
            } else {
                scanError = "没找到薄肌俱乐部训练包的二维码或链接。"
            }
        }
    }
}

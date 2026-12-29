import Foundation
import SwiftUI
import WatchConnectivity

// MARK: - BOJI Q2.0 iPhone 端统一管理器（OTA 模型热更新 + 无损 50Hz 数据湖队列 + 手表采集远控 + Q 标动态驱动）

struct BojiQ2IngestBody: Encodable {
    var records: [BojiQ2CaptureRecord]
}

struct BojiQ2IngestResponse: Decodable {
    var accepted: [String]
    var totalStored: Int?

    enum CodingKeys: String, CodingKey {
        case accepted
        case totalStored = "total_stored"
    }
}

@MainActor
final class BojiQ2ModelManager: ObservableObject {
    static let shared = BojiQ2ModelManager()

    @Published private(set) var activeManifest: BojiQ2ModelManifest = .builtinFallback
    @Published private(set) var installedModelVersion: String = BojiQ2CoreModelRunner.shared.installedModelVersion
    @Published private(set) var isSyncingModel = false
    @Published private(set) var lastModelSyncNote: String? = nil

    @Published private(set) var localRecords: [BojiQ2CaptureRecord] = []
    @Published private(set) var isUploadingCaptures = false
    @Published private(set) var lastUploadNote: String? = nil
    @Published var watchCollectorStatus: BojiQ2CollectorStatusMessage? = nil

    /// 动作库左上角 `Q` 标动态允许集合（随 OTA Manifest 热更新实时扩容）。
    var supportedClasses: Set<String> {
        let list = activeManifest.supportedClasses
        return list.isEmpty ? BojiQ2Taxonomy.allPositiveRawIDs : Set(list)
    }

    var pendingUploadCount: Int {
        localRecords.filter { !$0.uploaded }.count
    }

    var countsByClass: [String: Int] {
        var map: [String: Int] = [:]
        for r in localRecords {
            map[r.canonicalClass, default: 0] += 1
        }
        return map
    }

    var totalPositiveSets: Int {
        localRecords.filter {
            guard let c = BojiQ2CanonicalClass(rawValue: $0.canonicalClass) else { return false }
            return !c.isNegative
        }.count
    }

    var totalNegativeClips: Int {
        localRecords.filter {
            guard let c = BojiQ2CanonicalClass(rawValue: $0.canonicalClass) else { return false }
            return c.isNegative
        }.count
    }

    var totalNegativeMinutes: Double {
        let sec = localRecords.filter {
            guard let c = BojiQ2CanonicalClass(rawValue: $0.canonicalClass) else { return false }
            return c.isNegative
        }.reduce(0.0) { $0 + $1.durationSec }
        return sec / 60.0
    }

    private let manifestCacheKey = "boji.q2.manifest.cache.v1"
    private let lastManifestCheckKey = "boji.q2.manifest.lastCheck.v1"
    private let capturesDirURL: URL

    private init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.capturesDirURL = support.appendingPathComponent("boji_q2_captures", isDirectory: true)
        loadCachedManifest()
        loadLocalCaptures()
        installedModelVersion = BojiQ2CoreModelRunner.shared.installedModelVersion
    }

    /// 动作库左上角 `Q` 标统一查询接口（O(1) 字符串匹配，滚动 120Hz 零开销）。
    func isExerciseSupported(name: String, bodyPart: String? = nil, isCardio: Bool = false) -> Bool {
        BojiQ2Taxonomy.isAutoDetectSupported(
            exerciseName: name,
            bodyPart: bodyPart,
            isCardio: isCardio,
            allowedClasses: supportedClasses
        )
    }

    // MARK: - 无损 50Hz 手表传输文件入库 & 云端上传

    /// 接收 Apple Watch 通过 `WCSession.transferFile` 传来的无损 50Hz 样本文件。
    func ingestTransferredWatchFile(url: URL, account: AccountService? = nil) {
        guard let data = try? Data(contentsOf: url),
              let record = try? JSONDecoder().decode(BojiQ2CaptureRecord.self, from: data) else {
            return
        }
        guard !localRecords.contains(where: { $0.id == record.id }) else { return }
        localRecords.insert(record, at: 0)
        // 本地最多保留 1500 条（未上传的优先保留，已上传的超限淘汰）
        if localRecords.count > 1500 {
            if let dropIdx = localRecords.lastIndex(where: { $0.uploaded }) {
                localRecords.remove(at: dropIdx)
            } else {
                localRecords.removeLast()
            }
        }
        saveLocalCaptures()

        if let account {
            Task { [weak self] in
                _ = await self?.uploadPendingCaptures(account: account, force: false)
            }
        }
    }

    @discardableResult
    func uploadPendingCaptures(account: AccountService, force: Bool = false) async -> Int {
        guard !isUploadingCaptures else { return 0 }
        let pending = localRecords.filter { !$0.uploaded }
        guard !pending.isEmpty else {
            if force { lastUploadNote = "所有样本均已同步" }
            return 0
        }
        isUploadingCaptures = true
        defer { isUploadingCaptures = false }

        var totalAccepted = 0
        let batchSize = 10
        var idx = 0
        while idx < pending.count {
            let slice = Array(pending[idx..<min(pending.count, idx + batchSize)])
            do {
                let res = try await account.uploadQ2Captures(slice)
                let acceptedSet = Set(res.accepted.map { $0.lowercased() })
                for i in localRecords.indices {
                    if acceptedSet.contains(localRecords[i].id.uuidString.lowercased()) {
                        localRecords[i].uploaded = true
                    }
                }
                totalAccepted += acceptedSet.count
            } catch {
                lastUploadNote = "上传中断：\(error.localizedDescription)"
                break
            }
            idx += batchSize
        }
        saveLocalCaptures()
        if totalAccepted > 0 {
            lastUploadNote = "已上传 \(totalAccepted) 条无损 50Hz 样本"
        }
        return totalAccepted
    }

    /// 导出本地全部无损 50Hz 样本为 JSONL 文件（供无网健身房离线 AirDrop 导出训练）。
    func exportLocalDatasetJSONL() -> URL? {
        guard !localRecords.isEmpty else { return nil }
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let fileURL = dir.appendingPathComponent("BojiQ2_50Hz_Dataset_\(Int(Date().timeIntervalSince1970)).jsonl")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var lines = Data()
        for rec in localRecords {
            if let row = try? encoder.encode(rec) {
                lines.append(row)
                lines.append(0x0A)
            }
        }
        do {
            try lines.write(to: fileURL, options: [.atomic])
            return fileURL
        } catch {
            return nil
        }
    }

    func clearUploadedLocalCache() {
        localRecords.removeAll { $0.uploaded }
        saveLocalCaptures()
    }

    // MARK: - Core ML 模型 OTA 清单检查 + SHA-256 校验 + 推送到 Apple Watch 热更新

    func refreshManifestAndSyncModel(account: AccountService, force: Bool = false) async {
        guard !isSyncingModel else { return }
        if !force {
            let last = UserDefaults.standard.double(forKey: lastManifestCheckKey)
            if Date().timeIntervalSince1970 - last < 6 * 3600 { return }
        }
        isSyncingModel = true
        defer { isSyncingModel = false }

        guard let manifest = await account.fetchQ2ModelManifest() else {
            if force { lastModelSyncNote = "拉取模型清单失败，沿用当前版本" }
            return
        }
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: lastManifestCheckKey)
        activeManifest = manifest
        saveCachedManifest()

        let currentBuild = Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 219
        guard currentBuild >= manifest.minAppBuild else {
            lastModelSyncNote = "新模型需 App 构建号 ≥ \(manifest.minAppBuild)"
            return
        }
        guard let urlStr = manifest.downloadURL, !urlStr.isEmpty, let dlURL = URL(string: urlStr) else {
            lastModelSyncNote = "已是最新清单（\(manifest.modelVersion)）"
            return
        }
        if !force && manifest.modelVersion == BojiQ2CoreModelRunner.shared.installedModelVersion {
            lastModelSyncNote = "已是最新模型 \(manifest.modelVersion)"
            return
        }

        do {
            let (tempFile, response) = try await URLSession.shared.download(from: dlURL)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                lastModelSyncNote = "模型下载失败"
                return
            }
            let rawData = try Data(contentsOf: tempFile)
            if let expected = manifest.sha256?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !expected.isEmpty {
                let actual = BojiQ2CoreModelRunner.sha256Hex(of: rawData)
                guard actual == expected else {
                    lastModelSyncNote = "模型 SHA-256 校验未通过，已拒绝安装"
                    return
                }
            }
            try FileManager.default.createDirectory(at: BojiQ2CoreModelRunner.modelsDirectoryURL, withIntermediateDirectories: true)
            let stagedModelURL = BojiQ2CoreModelRunner.modelsDirectoryURL.appendingPathComponent("BojiQ2Core_staged.mlmodel")
            try rawData.write(to: stagedModelURL, options: [.atomic])

            let compiledOK = BojiQ2CoreModelRunner.shared.installAndCompileModel(from: stagedModelURL, manifest: manifest)
            installedModelVersion = BojiQ2CoreModelRunner.shared.installedModelVersion

            // 同步推送 iPhone 预编译好的 `.q2bundle` 到 Apple Watch，手表直接解包原子切换（无需 watchOS 编译）
            if compiledOK {
                if let watchBundleURL = BojiQ2CoreModelRunner.shared.exportCompiledBundleForWatch() {
                    pushStagedModelToWatch(fileURL: watchBundleURL, manifest: manifest)
                    lastModelSyncNote = "已安装 \(manifest.modelVersion) 并推送至手表"
                } else {
                    lastModelSyncNote = "已在手机安装 \(manifest.modelVersion)"
                }
            } else {
                lastModelSyncNote = "模型结构校验未通过"
            }
        } catch {
            lastModelSyncNote = "模型同步失败：\(error.localizedDescription)"
        }
    }

    func pushStagedModelToWatch(fileURL: URL, manifest: BojiQ2ModelManifest) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated,
              WCSession.default.isPaired, WCSession.default.isWatchAppInstalled else { return }
        guard let manifestData = try? JSONEncoder().encode(manifest) else { return }
        WCSession.default.transferFile(fileURL, metadata: [
            "boji_q2_model_file": true,
            "manifest": manifestData
        ])
    }

    // MARK: - 远控手表 Pro 采集器

    func sendCollectorCommand(_ cmd: BojiQ2CollectorControlMessage) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        guard let data = try? JSONEncoder().encode(cmd) else { return }
        let payload: [String: Any] = [BojiQ2CollectorControlMessage.messageKey: data]
        if WCSession.default.isReachable {
            WCSession.default.sendMessage(payload, replyHandler: nil) { _ in
                if WCSession.default.activationState == .activated {
                    WCSession.default.transferUserInfo(payload)
                }
            }
        } else {
            WCSession.default.transferUserInfo(payload)
        }
    }

    // MARK: - 持久化

    private func loadCachedManifest() {
        guard let data = UserDefaults.standard.data(forKey: manifestCacheKey),
              let decoded = try? JSONDecoder().decode(BojiQ2ModelManifest.self, from: data) else { return }
        activeManifest = decoded
    }

    private func saveCachedManifest() {
        if let data = try? JSONEncoder().encode(activeManifest) {
            UserDefaults.standard.set(data, forKey: manifestCacheKey)
        }
    }

    private func loadLocalCaptures() {
        let indexURL = capturesDirURL.appendingPathComponent("records_v2.json")
        guard let data = try? Data(contentsOf: indexURL),
              let decoded = try? JSONDecoder().decode([BojiQ2CaptureRecord].self, from: data) else { return }
        localRecords = decoded
    }

    private func saveLocalCaptures() {
        do {
            try FileManager.default.createDirectory(at: capturesDirURL, withIntermediateDirectories: true)
            let indexURL = capturesDirURL.appendingPathComponent("records_v2.json")
            let data = try JSONEncoder().encode(localRecords)
            try data.write(to: indexURL, options: [.atomic])
        } catch {
            // Non-fatal persistence skip
        }
    }
}

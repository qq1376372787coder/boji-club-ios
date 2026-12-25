import Foundation

/// Phase 3：50Hz IMU 动作样本本地飞轮管理器（支持 Create ML Activity Classifier 目录格式导出）
@MainActor
final class BojiIMUFlywheelStore: ObservableObject {
    @Published var collectionEnabled: Bool {
        didSet { UserDefaults.standard.set(collectionEnabled, forKey: "boji.sense.flywheel.enabled") }
    }
    @Published private(set) var records: [BojiIMUFlywheelRecord] = []
    @Published private(set) var lastExportPath: String?

    private let fileURL: URL

    init(fileURL: URL? = nil) {
        self.collectionEnabled = UserDefaults.standard.object(forKey: "boji.sense.flywheel.enabled") as? Bool ?? false
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.fileURL = support.appendingPathComponent("boji_imu_flywheel.json")
        }
        loadFromDisk()
    }

    var estimatedByteCount: Int {
        records.reduce(0) { $0 + $1.samples.count * 56 }
    }

    var formattedSizeLabel: String {
        let kb = max(records.isEmpty ? 0 : 1, estimatedByteCount / 1024)
        return "\(records.count) 组  \(kb) KB"
    }

    func appendRecord(
        exerciseName: String,
        family: BojiMotionFamily,
        labelSource: BojiIMUFlywheelRecord.LabelSource,
        reps: Int,
        weight: Double,
        samples: [BojiSenseMotionSample],
        forceRecord: Bool = false,
        detectedReps: Int? = nil,
        confirmedReps: Int? = nil,
        wristSide: String? = nil,
        cadenceSPM: Int? = nil
    ) {
        guard forceRecord || collectionEnabled else { return }
        guard !samples.isEmpty || detectedReps != nil || confirmedReps != nil else { return }
        let record = BojiIMUFlywheelRecord(
            exerciseName: exerciseName,
            family: labelSource == .falsePositiveNoise ? .nonExerciseRest : family,
            labelSource: labelSource,
            reps: reps,
            weight: weight,
            samples: Array(samples.suffix(300)),
            uploaded: false,
            detectedReps: detectedReps,
            confirmedReps: confirmedReps,
            wristSide: wristSide,
            cadenceSPM: cadenceSPM
        )
        records.insert(record, at: 0)
        if records.count > 120 { records.removeLast(records.count - 120) }
        saveToDisk()
    }

    func appendTryOutLabel(
        exerciseName: String,
        family: BojiMotionFamily,
        detectedReps: Int?,
        confirmedReps: Int
    ) {
        appendRecord(
            exerciseName: exerciseName,
            family: family,
            labelSource: .manualLabeled,
            reps: confirmedReps,
            weight: 0,
            samples: [],
            forceRecord: false,
            detectedReps: detectedReps,
            confirmedReps: confirmedReps
        )
    }

    /// 用户主动导出 JSON（系统分享面板），不恢复后台上传。
    @discardableResult
    func exportJSONPackage(to baseDirectory: URL? = nil) -> URL? {
        guard !records.isEmpty else { return nil }
        let root = (baseDirectory ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
                    ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent("BojiSenseSamples_\(Int(Date().timeIntervalSince1970)).json")
        do {
            let data = try JSONEncoder().encode(records)
            try data.write(to: root, options: [.atomic])
            lastExportPath = root.path
            return root
        } catch {
            return nil
        }
    }

    func clearAll() {
        records.removeAll()
        saveToDisk()
    }

    /// 按 Xcode Create ML `Activity Classifier` 的文件夹分类格式导出 CSV 训练集。
    @discardableResult
    func exportCreateMLDataset(to baseDirectory: URL? = nil) -> URL? {
        guard !records.isEmpty else { return nil }
        let root = (baseDirectory ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
                    ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent("BojiCreateMLDataset_\(Int(Date().timeIntervalSince1970))")
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            for (idx, record) in records.enumerated() {
                let classDir = root.appendingPathComponent(record.family.rawValue)
                try FileManager.default.createDirectory(at: classDir, withIntermediateDirectories: true)
                var csv = "ax,ay,az,gx,gy,gz\n"
                for s in record.samples {
                    csv += String(format: "%.4f,%.4f,%.4f,%.4f,%.4f,%.4f\n", s.ax, s.ay, s.az, s.gx, s.gy, s.gz)
                }
                let file = classDir.appendingPathComponent("sample_\(idx)_\(record.id.uuidString.prefix(6)).csv")
                try csv.write(to: file, atomically: true, encoding: .utf8)
            }
            lastExportPath = root.path
            return root
        } catch {
            return nil
        }
    }

    private func loadFromDisk() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([BojiIMUFlywheelRecord].self, from: data) else {
            return
        }
        records = decoded
    }

    private func saveToDisk() {
        do {
            let parent = fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(records)
            try data.write(to: fileURL, options: [.atomic])
        } catch {
            // Silent ignore on non-fatal flywheel archival
        }
    }
}

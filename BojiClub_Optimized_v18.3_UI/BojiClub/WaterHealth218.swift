import Foundation
import HealthKit
import Combine
import CryptoKit

/// 外部样本只在内存中按天显示。写入权限单独打开，仅同步当前账号明确记录的水。
@MainActor
final class WaterHealth218: ObservableObject {
    static let shared = WaterHealth218()
    private let health = HKHealthStore()
    private let type = HKQuantityType(.dietaryWater)
    private let unit = HKUnit.literUnit(with: .milli)
    private var owner: Int?
    private var worker: Task<Void, Never>?
    private var ticket = UUID()
    private var retry = false
    @Published private(set) var external: [String: Int] = [:]
    @Published private(set) var status = ""
    @Published private(set) var working = false
    @Published private(set) var authorizing = false

    private func key(_ id: Int, _ kind: String) -> String { "boji.water218.\(id).\(kind)" }
    func enabled(_ id: Int, write: Bool) -> Bool {
        UserDefaults.standard.bool(forKey: key(id,write ? "write" : "read"))
    }
    func amount(_ date: Date, id: Int) -> Int {
        owner == id && enabled(id, write: false) ? external[ClubDates.key(date)] ?? 0 : 0
    }
    func detach() {
        worker?.cancel()
        worker = nil; ticket = UUID(); retry = false
        owner = nil; external = [:]; status = ""; working = false; authorizing = false
    }
    func stop(_ id: Int) {
        if owner == id { detach() }
        for part in ["read","write"] { UserDefaults.standard.removeObject(forKey: key(id,part)) }
    }
    func erase(_ id: Int) {
        if owner == id { detach() }
        for part in ["read","write","receipts"] { UserDefaults.standard.removeObject(forKey: key(id,part)) }
    }
    func configure(_ store: AppStore, id: Int, write: Bool, on: Bool) async {
        guard store.editingAccountID == id, !authorizing else { return }
        if owner != id { detach(); owner = id }
        let context = ticket
        authorizing = true
        defer { if ticket == context { authorizing = false } }
        if on {
            guard HKHealthStore.isHealthDataAvailable() else { status = "当前设备不支持 Apple 健康。"; return }
            do {
                try await health.requestAuthorization(toShare: write ? [type] : [], read: write ? [] : [type])
                guard ticket == context, store.editingAccountID == id else { return }
                if write && health.authorizationStatus(for: type) != .sharingAuthorized {
                    status = "未获饮水写入权限，手动记录仍保存在 App 内。"
                    return
                }
            } catch {
                if ticket == context { status = "未能开启权限。可在健康 App 中检查饮水权限。" }
                return
            }
        }
        guard ticket == context, store.editingAccountID == id else { return }
        UserDefaults.standard.set(on, forKey: key(id, write ? "write" : "read"))
        if !write && !on { external = [:] }
        status = ""
        refresh(store)
    }

    func refresh(_ store: AppStore) {
        guard let id = store.editingAccountID else { detach(); return }
        if owner != id { detach(); owner = id }
        guard enabled(id, write: false) || enabled(id, write: true) else { return }
        if worker != nil { retry = true; return }
        let context = ticket
        working = true
        worker = Task { [weak self, weak store] in
            guard let self, let store else { return }
            defer {
                if self.ticket == context { self.worker = nil; self.working = false }
            }
            repeat {
                guard self.ticket == context, store.editingAccountID == id else { return }
                self.retry = false
                var messages = [String]()
                if self.enabled(id, write: false) {
                    do {
                        let totals = try await self.readRecent()
                        guard self.ticket == context, store.editingAccountID == id else { return }
                        if self.enabled(id, write: false) {
                            self.external = totals
                            if totals.isEmpty { messages.append("最近 30 天暂无可读取的其他来源饮水。") }
                        }
                    } catch {
                        guard self.ticket == context else { return }
                        self.external = [:]
                        messages.append("健康读取暂不可用。")
                    }
                }
                if self.enabled(id, write: true) {
                    do { try await self.export(store, id: id, context: context) }
                    catch { messages.append("有饮水尚未写入健康，请检查权限后重试。") }
                }
                guard self.ticket == context, store.editingAccountID == id else { return }
                self.status = messages.joined(separator: " ")
            } while self.retry && !Task.isCancelled
        }
    }
    private func readRecent() async throws -> [String:Int] {
        let now = Date(), c = ClubDates.calendar
        let start = c.date(byAdding: .day, value: -29, to: c.startOfDay(for: now)) ?? now
        let predicate = HKQuery.predicateForSamples(withStart: start, end: now, options: .strictStartDate)
        let samples: [HKQuantitySample] = try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(sampleType: type, predicate: predicate, limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, items, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume(returning: items as? [HKQuantitySample] ?? []) }
            }
            health.execute(query)
        }
        var totals: [String:Int] = [:]
        var seen = Set<UUID>()
        for sample in samples {
            let identifier = sample.metadata?[HKMetadataKeySyncIdentifier] as? String
            guard sample.sourceRevision.source.bundleIdentifier != Bundle.main.bundleIdentifier,
                  identifier?.hasPrefix("boji.water218.") != true, seen.insert(sample.uuid).inserted else { continue }
            let value = sample.quantity.doubleValue(for: unit)
            if value.isFinite && value > 0 && value <= 99999 {
                totals[ClubDates.key(sample.startDate), default: 0] += Int(value.rounded())
            }
        }
        return totals
    }

    private func export(_ store: AppStore, id: Int, context: UUID) async throws {
        guard health.authorizationStatus(for: type) == .sharingAuthorized else { throw CancellationError() }
        let defaults = UserDefaults.standard
        let storage = key(id,"receipts")
        var receipts = defaults.dictionary(forKey: storage) as? [String:String] ?? [:]
        let prefix = SHA256.hash(data: Data("boji.water218.\(id)".utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        let pending = store.state.days.compactMap { pair -> DietDay218? in
            guard let diet = pair.value.diet218, diet.valid(pair.key) else { return nil }
            return diet
        }.flatMap(\.entries).filter {
            receipts[$0.id.uuidString] != $0.revision.uuidString
        }
        for entry in pending {
            guard !Task.isCancelled, context == ticket, store.editingAccountID == id, enabled(id, write: true) else { return }
            let sync = "boji.water218.\(prefix).\(entry.id.uuidString)"
            if entry.deleted {
                let filter = HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeySyncIdentifier, allowedValues: [sync])
                try await removeOwned(filter)
            } else {
                let stamp = entry.updated.timeIntervalSince1970 * 1000
                guard (0.0...253402300799999.0).contains(stamp), entry.time <= Date(), (1...9999).contains(entry.ml) else { continue }
                let sample = HKQuantitySample(type: type, quantity: HKQuantity(unit: unit, doubleValue: Double(entry.ml)),
                                              start: entry.time, end: entry.time,
                                              metadata: [HKMetadataKeySyncIdentifier: sync, HKMetadataKeySyncVersion: Int(stamp)])
                try await health.save(sample)
            }
            guard ticket == context, store.editingAccountID == id else { return }
            receipts[entry.id.uuidString] = entry.revision.uuidString
            defaults.set(receipts, forKey: storage)
        }
    }
    private func removeOwned(_ predicate: NSPredicate) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            health.deleteObjects(of: type, predicate: predicate) { ok, _, error in
                if let error { continuation.resume(throwing: error) }
                else if ok { continuation.resume(returning: ()) }
                else { continuation.resume(throwing: CancellationError()) }
            }
        }
    }
}

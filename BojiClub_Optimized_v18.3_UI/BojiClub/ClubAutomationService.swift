import SwiftUI
import Combine
import UserNotifications
import CryptoKit
import BackgroundTasks
#if canImport(UIKit)
import UIKit
#endif

@MainActor
final class ClubAutomationService: ObservableObject {
    @Published private(set) var settings = ClubAutomationSettings()
    @Published private(set) var status = "自动分析尚未开启"
    @Published private(set) var error: String?
    @Published private(set) var serverStatus = "服务器跟进尚未连接"
    @Published private(set) var serverConflict = false
    private var lastServerProbe = Date.distantPast
    private var serverVersion: Int?
    private var serverDigest: String?
    private var serverCoverageDeferred = false
    private var pendingServerSync = false
    private var serverBusy = false
    private var owner: Int?
    private var readable = true
    #if canImport(UIKit)
    private var backgroundSyncTaskID: UIBackgroundTaskIdentifier = .invalid
    #endif

    func activate(_ id: Int?) {
        guard owner != id else { return }
        owner = id; serverConflict = false; settings = ClubAutomationSettings(); error = nil; readable = true; lastServerProbe = .distantPast; serverVersion = nil; serverDigest = nil; serverCoverageDeferred = false; pendingServerSync = false; serverBusy = false; serverStatus = "等待核对服务器设置"
        guard let id else { status = "请先登录"; return }
        do {
            settings = try ClubAutomationSettings.load(owner: id)
            if settings.serverEnabled != settings.anyAutomatic {
                settings.serverEnabled = settings.anyAutomatic
                try? settings.save(owner: id)
            }
            // BUILD191 #6：周报默认开启（老数据 nil 也按开启），但「开启时间」只在用户手动打开开关时才写，
            // 没动过开关的用户 enabledAt 是 nil → 发给服务器的 enabled_at 是 0 → 服务器按「设置不正确」拒收，
            // club_automation 一直是 enabled=0，到点不生成、也不推送。这里补上开启时间，让服务器真正接管。
            if settings.anyAutomatic, settings.enabledAt == nil || settings.enabledFrom == nil {
                settings.enabledAt = settings.enabledAt ?? Date()
                settings.enabledFrom = settings.enabledFrom ?? ClubDates.key(Date())
                try? settings.save(owner: id)
            }
            status = settings.anyAutomatic ? "等待检查记录" : "自动分析尚未开启"
            AppNotificationService.syncAnalysisSchedule(settings: settings, accountID: id)
        }
        catch { readable = false; self.error = AppErrorText.message(error); status = "设置待核对，自动提交已暂停" }
    }
    func update(_ value: ClubAutomationSettings, expectedOwner: Int) {
        guard expectedOwner == owner else { return }
        var value = value
        let wantsServer = value.anyAutomatic
        let serverChanged = value.automaticDaily != settings.automaticDaily || value.weeklyEnabled != settings.weeklyEnabled || value.workoutEnabled != settings.workoutEnabled || value.serverEnabled != wantsServer || value.includePartial != settings.includePartial || value.dailyChoice215 != settings.dailyChoice215 || value.weeklyHour != settings.weeklyHour
        value.serverEnabled = wantsServer
        if serverChanged { serverVersion = nil; serverDigest = nil; value.serverZone = nil }
        if value.anyAutomatic && (!settings.anyAutomatic || value.enabledFrom == nil || value.enabledAt == nil) { value.enabledFrom = ClubDates.key(Date()); value.enabledAt = Date() }
        do {
            try value.save(owner: expectedOwner); settings = value; readable = true; error = nil
            status = value.anyAutomatic ? (value.serverEnabled ? "设置已保存，记录同步后由服务器跟进" : "设置已保存，将在使用 App 时检查") : "自动分析已关闭，已提交任务和报告保留"
            // Re-evaluate deferred reminders instead of silently deleting them.
            Task {
                guard owner == expectedOwner else { return }
                await AppNotificationService.refreshPendingAnalysis(accountID: expectedOwner)
                AppNotificationService.syncAnalysisSchedule(settings: value, accountID: expectedOwner)
            }
        } catch { self.error = AppErrorText.message(error) }
    }
    #if canImport(UIKit)
    private func beginBackgroundSyncTask() {
        guard backgroundSyncTaskID == .invalid else { return }
        backgroundSyncTaskID = UIApplication.shared.beginBackgroundTask(withName: "boji.automation.sync") { [weak self] in
            Task { @MainActor [weak self] in
                self?.endBackgroundSyncTask()
            }
        }
    }
    private func endBackgroundSyncTask() {
        guard backgroundSyncTaskID != .invalid else { return }
        let taskID = backgroundSyncTaskID
        backgroundSyncTaskID = .invalid
        UIApplication.shared.endBackgroundTask(taskID)
    }
    #endif

    func syncServer(account: AccountService, ai: AIService, store: AppStore) async {
        guard let owner, owner == account.user?.id, !account.isPreviewAccount, readable else { return }
        if serverBusy {
            pendingServerSync = true
            return
        }
        guard settings.serverAutomation != nil || !ai.routingConsentGranted else {
            await refreshServerStatus(account: account, expectedOwner: owner)
            if self.owner == owner, pendingServerSync {
                pendingServerSync = false
                await syncServer(account: account, ai: ai, store: store)
            }
            if serverStatus.isEmpty { serverStatus = "尚未在本设备设置服务器跟进" }
            return
        }
        guard !serverConflict else { return }
        let submittedSettings = settings
        let isSynced: Bool = {
            if case .synced = store.syncStatus { return true }
            return false
        }()
        struct ObservationDimensionsPayload: Encodable {
            let training: Bool
            let nutrition: Bool
            let health_recovery: Bool
            let proposals: Bool
        }
        struct Preferences: Encodable {
            let version = 1
            let enabled: Bool
            let daily: Bool
            let weekly: Bool
            let workout: Bool
            let partial: Bool
            let hour: Int
            let daily_day_offset: Int
            /// BUILD169：周报时间（周一几点）也交给服务器，服务器才能按用户设置生成周报。
            let weekly_hour: Int
            let zone: String
            let enabled_at: Double
            let cloud_revision: Int
            let coverage: [String: Bool]
            let observation_dimensions: ObservationDimensionsPayload
        }
        let dims = settings.observationDimensions
        let value = Preferences(enabled: settings.serverEnabled && settings.anyAutomatic,
            daily: settings.automaticDaily, weekly: settings.weeklyEnabled, workout: settings.workoutEnabled,
            partial: settings.includePartial, hour: settings.dailyHour, daily_day_offset: settings.dayShift215, weekly_hour: settings.weeklyHour, zone: TimeZone.current.identifier,
            enabled_at: settings.enabledAt?.timeIntervalSince1970 ?? 0,
            cloud_revision: store.automationRevision,
            coverage: Dictionary(uniqueKeysWithValues: (0..<14).compactMap { offset -> (String, Bool)? in
                guard let date = ClubDates.calendar.date(byAdding: .day, value: -offset, to: Date()) else { return nil }
                return (ClubDates.key(date), store.log(for: date).mealsComplete)
            }),
            observation_dimensions: ObservationDimensionsPayload(
                training: dims.training,
                nutrition: dims.nutrition,
                health_recovery: dims.healthRecovery,
                proposals: dims.adjustmentProposals
            ))
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(value), let digest = String(data: data, encoding: .utf8) else { return }
        if digest == serverDigest && !(serverCoverageDeferred && isSynced) {
            await refreshServerStatus(account: account, expectedOwner: owner)
            if self.owner == owner, pendingServerSync {
                pendingServerSync = false
                await syncServer(account: account, ai: ai, store: store)
            }
            return
        }
        // An untouched device must not disable another device's account-wide opt-in.
        guard settings.serverAutomation != nil || !ai.routingConsentGranted else {
            await refreshServerStatus(account: account, expectedOwner: owner)
            if serverStatus.isEmpty { serverStatus = "尚未在本设备设置服务器跟进" }
            return
        }
        serverBusy = true
        pendingServerSync = false
        #if canImport(UIKit)
        beginBackgroundSyncTask()
        #endif
        var shouldFollowUp = false
        defer {
            if self.owner == owner { serverBusy = false }
            #if canImport(UIKit)
            endBackgroundSyncTask()
            #endif
        }
        do {
            // 不再因云端记录仍在同步中而拦截日报时间/开关保存：立即上报设置，
            // 若云同步尚未完成，服务端先保存偏好并标记 coverage_deferred，待 .synced 后再补刷饮食完整度。
            struct Clock215: Decodable { let hour: Int; let daily_day_offset: Int? }
            struct Version: Decodable { let revision: Int; let coverage_deferred: Bool?; let preferences: Clock215? }
            if serverVersion == nil {
                let existing = try await account.cloudRequest(path: "/me/automation", expectedUserID: owner)
                guard self.owner == owner else { return }
                guard existing.statusCode == 200 else { throw AIClientError.message("暂时无法读取服务器跟进设置。") }
                let remote = try JSONDecoder().decode(Version.self, from: existing.data)
                serverVersion = remote.revision
                if let pref = remote.preferences, (0...23).contains(pref.hour),
                   settings.editedHour215 != true, submittedSettings == settings,
                   (pref.daily_day_offset == 1 || settings.dayShift215 == 1),
                   pref.hour != settings.dailyHour || (pref.daily_day_offset ?? 0) != settings.dayShift215 {
                    settings.dailyHour = pref.hour; settings.dailyOffset215 = pref.daily_day_offset ?? 0
                    try settings.save(owner:owner)
                    serverBusy = false
                    await syncServer(account:account, ai:ai, store:store)
                    return
                }
            }
            guard self.owner == owner else { return }
            var object = try JSONDecoder().decode([String: JSONValue].self, from: data)
            object["expected_revision"] = .number(Double(serverVersion ?? 0))
            let response = try await account.cloudRequest(path: "/me/automation", method: "PUT", body: JSONEncoder().encode(object), expectedUserID: owner)
            guard self.owner == owner, account.user?.id == owner else { return }
            if response.statusCode == 409 {
                let detail = try? JSONDecoder().decode([String: JSONValue].self, from: response.data)
                if detail?["code"]?.string == "record_conflict" {
                    serverDigest = nil
                    serverStatus = "记录已更新，正在重新同步跟进设置…"
                    serverBusy = false
                    await store.syncNow()
                    if self.owner == owner {
                        await syncServer(account: account, ai: ai, store: store)
                    }
                    return
                }
                // settings_conflict：拉取服务端最新 revision 后自动用当前用户配置重提一次，避免静默永久卡死。
                serverVersion = nil
                serverDigest = nil
                if !serverConflict {
                    serverConflict = true
                    serverBusy = false
                    await resolveServerConflict(useAccount: false, account: account, ai: ai, store: store)
                    return
                }
                serverStatus = "另一台设备已更新自动跟进设置，稍后将重试同步。"
                return
            }
            guard response.statusCode == 200 else {
                let body = try? JSONDecoder().decode([String: JSONValue].self, from: response.data)
                let message = body?["error"]?.string
                throw AIClientError.message(message ?? "服务器跟进设置未保存，请联网重试。")
            }
            let receipt = try JSONDecoder().decode(Version.self, from: response.data)
            if settings == submittedSettings && settings.editedHour215 == true { settings.editedHour215 = nil; try settings.save(owner:owner) }
            serverVersion = receipt.revision
            serverCoverageDeferred = (receipt.coverage_deferred == true) || !isSynced
            serverConflict = false; serverDigest = digest; serverStatus = value.enabled ? "服务器跟进已启用，持续检查已同步记录" : "服务器跟进已关闭，已有报告保留"
            shouldFollowUp = (submittedSettings != settings) || pendingServerSync
        } catch {
            if self.owner == owner { serverStatus = AppErrorText.message(error) }
            shouldFollowUp = (submittedSettings != settings) || pendingServerSync
        }
        if shouldFollowUp, self.owner == owner {
            serverBusy = false
            pendingServerSync = false
            await syncServer(account: account, ai: ai, store: store)
        }
    }
    func resolveServerConflict(useAccount: Bool, account: AccountService, ai: AIService, store: AppStore) async {
        guard let owner, owner == account.user?.id, !serverBusy else { return }
        if !useAccount {
            serverConflict = false; serverVersion = nil; serverDigest = nil
            await store.syncNow()
            guard self.owner == owner else { return }
            await syncServer(account: account, ai: ai, store: store)
            return
        }
        struct Preferences: Decodable {
            let enabled: Bool; let daily: Bool; let weekly: Bool; let workout: Bool
            let partial: Bool; let hour: Int; let zone: String; let enabled_at: Double
            let daily_day_offset: Int?
            let weekly_hour: Int?
        }
        struct Receipt: Decodable { let revision: Int; let preferences: Preferences? }
        serverBusy = true
        defer { if self.owner == owner { serverBusy = false } }
        do {
            let response = try await account.cloudRequest(path: "/me/automation", expectedUserID: owner)
            guard self.owner == owner else { return }
            guard response.statusCode == 200 else { throw AIClientError.message("暂时无法读取账号设置，请联网重试。") }
            let receipt = try JSONDecoder().decode(Receipt.self, from: response.data)
            guard let value = receipt.preferences else { throw AIClientError.message("账号暂无已保存的跟进设置，可使用本机选择。") }
            var copy = settings
            copy.automaticDaily = value.daily; copy.weeklyEnabled = value.weekly; copy.workoutEnabled = value.workout
            copy.serverEnabled = value.enabled; copy.includePartial = value.partial; copy.dailyHour = value.hour; copy.dailyOffset215 = value.daily_day_offset ?? 0; copy.editedHour215 = nil; copy.serverZone = value.zone
            if let weekly = value.weekly_hour, (0...23).contains(weekly) { copy.weeklyHour = weekly }
            copy.enabledAt = value.enabled_at > 0 ? Date(timeIntervalSince1970: value.enabled_at) : nil
            copy.enabledFrom = copy.enabledAt.map(ClubDates.key)
            try copy.save(owner: owner)
            settings = copy; serverVersion = receipt.revision; serverDigest = nil; serverConflict = false; error = nil
            serverStatus = "已读取账号最新设置；本机免打扰设置保留。"
        } catch { if self.owner == owner { serverStatus = AppErrorText.message(error) } }
    }
    private func refreshServerStatus(account: AccountService, expectedOwner: Int) async {
        guard owner == expectedOwner, !serverBusy, Date().timeIntervalSince(lastServerProbe) >= 30 else { return }
        lastServerProbe = Date(); serverBusy = true
        defer { if owner == expectedOwner { serverBusy = false } }
        do {
            struct Receipt: Decodable { let enabled: Bool; let status: String? }
            let response = try await account.cloudRequest(path: "/me/automation", expectedUserID: expectedOwner)
            guard owner == expectedOwner, response.statusCode == 200 else { return }
            let value = try JSONDecoder().decode(Receipt.self, from: response.data)
            if !value.enabled { serverStatus = "账号的服务器跟进已关闭；已有报告保留"; return }
            switch value.status {
            case "provider_consent_required": serverStatus = "云端 AI 已关闭，自动日报和周报已暂停"
            case "membership_required": serverStatus = "会员状态就绪后继续自动跟进"
            case "retry_pending": serverStatus = "自动跟进暂未提交，稍后会重试；原记录保留"
            case "pending_training": serverStatus = "检测到今天还有未结束训练，训练保存后会自动生成日报"
            case "needs_record_check": serverStatus = "有部分记录暂无法分析，请进入对应日期核对；原记录保留"
            case "submitted": serverStatus = "已提交自动分析，可以在报告中查看进度"
            default: serverStatus = "服务器已检查，等待合适时刻与足够记录"
            }
        } catch { if owner == expectedOwner { serverStatus = "暂时无法核对服务器状态，设置与记录仍保留" } }
    }
    private func evaluateCoach(store: AppStore, ai: AIService, now: Date) {
        guard let owner, let first = settings.enabledFrom else { return }
        // BUILD185 #19：训练后自动总结已去掉，这里不再提交 mode: "workout" 的任务。
        if settings.weeklyEnabled {
            let weekdayIndex = ClubDates.calendar.component(.weekday, from: now)
            let hour = ClubDates.calendar.component(.hour, from: now)
            // 周一 weeklyHour 之前不生成上周周报；周二及以后补生成。
            if weekdayIndex == 2 && hour < settings.weeklyHour { return }
            let today = ClubDates.calendar.startOfDay(for: now)
            let weekday = (ClubDates.calendar.component(.weekday, from: today) + 5) % 7
            guard let end = ClubDates.calendar.date(byAdding: .day, value: -weekday-1, to: today),
                  let start = ClubDates.calendar.date(byAdding: .day, value: -6, to: end), ClubDates.key(start) >= first else { return }
            let days = (0..<7).compactMap { ClubDates.calendar.date(byAdding: .day, value: $0, to: start) }.map { store.log(for: $0) }
            guard ClubAutomationRules.weeklyHasEnough(days) else { return }
            let endKey = ClubDates.key(end)
            let id = ClubAutomaticReports.jobID(owner: owner, mode: "weekly", key: endKey)
            guard ai.job(id) == nil else { return }
            let existingWeekly = BojiReportDiscovery.weeklyJobs(for: endKey, ai: ai, store: store)
            guard !existingWeekly.contains(where: { $0.status == "succeeded" || !$0.isTerminal }) else { return }
            do {
                var input = try ai.coachInput(question: "生成截至请求日期这七天的记录成长报告：训练执行（容量、频率、主项进步）、饮食（热量方向、蛋白达标天数）、身体测量趋势、最值得真心表扬的一件事、最需要严厉指出的一个问题、下一周只改一件事，并引用一到两条研究依据讲清原理。此前额外七天仅作为上一周对照，缺少可比数据时说明，不合并成两周评价。专业、有干货、敢锐评也敢夸，用贴切的比喻让人记住；不代填感受，不把缺记录当未完成，不评价身材。", conversation: id, history: [], through: end, contextDays: 14, store: store, contextPurpose: .weekly)
                input.payload["purpose"] = .string("weekly")
                input.payload["review_scope"] = try JSONValue.encode(ClubReviewScope(kind: .completedCalendarWeek, from: ClubDates.key(start), to: ClubDates.key(end), timeZone: ClubDates.calendar.timeZone.identifier))
                _ = try ai.submit(input, submissionID: id)
                // #7 bug：原来「刚提交」就发「上周周报已生成」，此时还没生成（失败了也照发）。
                // 生成完成后 AIService 会发 notifyClubFollowupReady(weekly:)，这里不再提前通知。
            } catch { self.error = AppErrorText.message(error) }
        }
    }
    @available(*, deprecated, message: "#7：周报完成通知统一由 AIService 在生成成功后发送")
    private func notifyWeeklyReportReady(owner: Int, end: Date, jobID: String) {
        guard ClubAnalysisNotifications.enabled(kind: "weekly_review", owner: owner) else { return }
        let content = UNMutableNotificationContent()
        content.title = "本周复盘已生成"
        content.body = "上周训练完成度与下周调整建议已就绪，点击查看。"
        content.sound = .default
        content.userInfo = ["boji_kind": "club_weekly", "boji_date": ClubDates.key(end), "boji_account": owner, "boji_job": jobID]
        let request = UNNotificationRequest(identifier: "boji.weekly.ready.\(jobID)", content: content, trigger: UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false))
        Task { try? await UNUserNotificationCenter.current().add(request) }
    }
    func evaluate(store: AppStore, ai: AIService, account: AccountService, membership: MembershipService, now: Date = Date()) {
        guard let owner, owner == store.editingAccountID, owner == account.user?.id else { return }
        guard readable else { return }
        guard settings.anyAutomatic else { status = "自动分析尚未开启"; return }
        guard case .ready = account.phase, membership.hasMemberAccess, !account.isPreviewAccount else { status = "会员与账号就绪后再检查"; return }
        guard ai.routingConsentGranted else {
            status = "云端 AI 已关闭，自动日报和周报已暂停"
            return
        }
        guard store.canAnalyzeRecords, ai.canSyncJobs else { status = "本机记录需要恢复，未提交自动分析"; return }
        // Do not analyze a stale local snapshot while another device is uploading.
        guard case .synced = store.syncStatus else { status = "联网同步完成后检查，不会丢失记录"; return }
        let serverOwns = settings.serverEnabled && ai.routingConsentGranted
        // v28: Do not double-submit weekly coach reports from the device when server automation is active.
        if !serverOwns {
            evaluateCoach(store: store, ai: ai, now: now)
        }
        guard settings.automaticDaily else {
            if serverOwns { status = "服务器会在设定时间生成周报，写完后通知你" }
            return
        }
        // BUILD195 #2：服务器跟进开着时，日报只由服务器生成。原来手机这里照样提交，
        // 和服务器各生成一份，记录一变两边又各出一份新版本（22:00 后一晚上好几份、好几条推送）。
        if serverOwns {
            status = "服务器会在 \(settings.timeText215) 后生成日报，写完后通知你"
            return
        }
        let dates = ClubAutomationRules.candidates(settings: settings, now: now)
        guard !dates.isEmpty else {
            status = "到 \(settings.timeText215) 后，在使用 App 时检查；未打开时下次补查"
            return
        }
        for key in dates.reversed() {
            guard let date = ClubDates.date(fromKey: key), let id = ClubAutomationRules.jobID(owner: owner, date: key) else { continue }
            let reports = ai.jobs.filter { $0.request.kind == "report" && $0.request.date == key && $0.replacementID == nil && !["deleted", "discarded", "expired", "rejected"].contains($0.status) }
            guard !reports.contains(where: { !$0.isTerminal }) else { status = "\(key) 已有分析进行中，不重复提交"; continue }
            // BUILD195 #2：自动日报一天只出一份。这一天已经有日报（自动或手动都算）就不再自动生成；
            // 记录后来变了，日报页会显示「记录有更新」，由用户自己点重新生成。
            guard !reports.contains(where: { $0.status == "succeeded" }) else { status = "\(key) 的日报已经写好"; continue }
            if ClubAutomaticDailyLedger.submitted(owner: owner, dateKey: key) { status = "\(key) 今天已经自动生成过"; continue }
            let day = store.log(for: date)
            guard ClubAutomationRules.eligible(day, partialAllowed: settings.includePartial,
                                               isPastDay: !ClubDates.calendar.isDateInToday(date)) else {
                status = "\(key) 记录不足或训练尚未确认，暂不自动分析"; continue
            }
            do {
                var input = try ai.reportInput(date: date, log: day, dietSchedule218: DietSchedule218(store.state.days), nutritionTarget: store.reportNutritionTarget(on: date),
                    weightHistory: store.manualReportWeightPoints(through: date), goalContext: ClubAIContext.make(state: store.state, start: date, end: date),
                    recentDays: recentReportDays(store: store, before: date),
                    tomorrowPlan: tomorrowReportDay(store: store, after: date))
                let revision = ClubReviewRevision.fingerprint(input.payload)
                guard !reports.contains(where: { ($0.request.payload["_automatic_source_hash"]?.string ?? ClubReviewRevision.fingerprint($0.request.payload)) == revision }) else {
                    status = "\(key) 记录版本已有分析；失败任务请手动恢复"; continue
                }
                input.payload["_automatic_source_hash"] = .string(revision)
                let identity = reports.isEmpty ? id : ClubAutomaticReports.jobID(owner: owner, mode: "daily_revision", key: key + "/" + revision)
                guard ai.job(identity) == nil else { continue }
                _ = try ai.submit(input, submissionID: identity)
                ClubAutomaticDailyLedger.mark(owner: owner, dateKey: key)
                status = "\(key) 已提交自动分析，可以继续使用 App"; error = nil
            } catch { self.error = AppErrorText.message(error); status = "自动分析未提交，原记录保留" }
            return
        }
    }
}


/// BUILD195 #2：记下哪些日期已经自动提交过日报（失败了也不再自动重提，由用户在日报页手动重试）。
enum ClubAutomaticDailyLedger {
    private static func key(_ owner: Int) -> String { "boji.autoDaily195.\(owner)" }
    static func submitted(owner: Int, dateKey: String) -> Bool {
        (UserDefaults.standard.stringArray(forKey: key(owner)) ?? []).contains(dateKey)
    }
    static func mark(owner: Int, dateKey: String) {
        var list = UserDefaults.standard.stringArray(forKey: key(owner)) ?? []
        guard !list.contains(dateKey) else { return }
        list.append(dateKey)
        UserDefaults.standard.set(Array(list.suffix(40)), forKey: key(owner))
    }
}

enum ClubReviewRevision {
    static func fingerprint(_ payload: [String: JSONValue]) -> String {
        let fields = payload.filter { !$0.key.hasPrefix("_") && !["conversation_id", "history", "question"].contains($0.key) }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let data = (try? encoder.encode(fields)) ?? Data()
        return SHA256.hash(data: data).prefix(16).map { String(format: "%02x", $0) }.joined()
    }
}


// MARK: - BUILD169 P0：日报 / 周报到点生成与提醒
/// 原来只在「打开 App 且已过设定时间」时才检查生成；远程推送默认没编进来、服务器跟进默认关闭，
/// 所以用户不打开 App 就永远不会到点生成，也收不到通知。现在补两条路：
/// 1. 后台刷新任务（BGAppRefreshTask）：系统允许时在设定时间之后拉起 App，同步记录并提交生成；
///    生成完成后由 AIService 原有逻辑发「已写好」通知。系统不保证准点，所以还有第 2 条。
/// 2. 推送没就绪时的兜底：设定时间之后提醒打开 App，由本机补写。报告已经生成就不再发。
///    推送就绪时不发这条，避免和「已经写好」重复。
@MainActor
enum ClubReportScheduler {
    static let taskID = "com.bojiclub.app.reports"
    /// 由 App 在界面就绪后注入：同步记录 → 检查并提交日报 / 周报。
    static var handler: (@MainActor () async -> Void)?

    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: taskID, using: nil) { task in
            Task { @MainActor in
                guard let refresh = task as? BGAppRefreshTask else { task.setTaskCompleted(success: false); return }
                let work = Task { @MainActor in
                    if let handler { await handler() }
                }
                refresh.expirationHandler = { work.cancel() }
                await work.value
                refresh.setTaskCompleted(success: !work.isCancelled)
                if let owner = lastOwner, let settings = try? ClubAutomationSettings.load(owner: owner) {
                    scheduleNext(settings: settings)
                }
            }
        }
    }

    private static var lastOwner: Int?

    /// 下一次「设定时间」：今天还没到就是今天，过了就是明天；周报取下一个周一的周报时间，两者取早。
    static func nextDue(settings: ClubAutomationSettings, after now: Date = Date()) -> Date? {
        let calendar = ClubDates.calendar
        var candidates: [Date] = []
        if settings.automaticDaily, let today = calendar.date(bySettingHour: settings.dailyHour, minute: 5, second: 0, of: now) {
            candidates.append(today > now ? today : (calendar.date(byAdding: .day, value: 1, to: today) ?? today))
        }
        if settings.weeklyEnabled {
            var components = DateComponents(); components.weekday = 2; components.hour = settings.weeklyHour; components.minute = 5
            if let monday = calendar.nextDate(after: now, matching: components, matchingPolicy: .nextTime) { candidates.append(monday) }
        }
        return candidates.min()
    }

    static func scheduleNext(settings: ClubAutomationSettings) {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: taskID)
        guard settings.anyAutomatic, let due = nextDue(settings: settings) else { return }
        let request = BGAppRefreshTaskRequest(identifier: taskID)
        request.earliestBeginDate = due
        try? BGTaskScheduler.shared.submit(request)
    }

    static func reminderID(owner: Int, dateKey: String) -> String { "boji.report.reminder.\(owner).\(dateKey)" }

    /// 进入后台时调用：安排下一次到点提醒（今天的已生成就排明天）。
    static func scheduleReminder(settings: ClubAutomationSettings, owner: Int?, allowsAI: Bool, reportExists: (String) -> Bool, weeklyExists: @escaping (String) -> Bool = { _ in false }, now: Date = Date()) {
        guard let owner else { return }
        lastOwner = owner
        let center = UNUserNotificationCenter.current()
        // #7 bug：开了「服务器跟进」就不排本地提醒；但远程推送未就绪（证书/服务端 key 未配置、用户未授权）时，
        // 服务器生成了也推不到手机 → 用户什么都收不到。现在只有推送真的就绪才交给服务器，否则保留本地兜底提醒。
        let serverWillPush = settings.serverEnabled && ClubPushService.shared.ready
        let enabled = allowsAI && settings.valid && settings.automaticDaily && !serverWillPush
            && ClubAnalysisNotifications.enabled(kind: "report", owner: owner)
        let weeklyEnabled = allowsAI && settings.valid && settings.weeklyEnabled && !serverWillPush
            && ClubAnalysisNotifications.enabled(kind: "weekly_review", owner: owner)
        let calendar = ClubDates.calendar
        let today = calendar.startOfDay(for: now)
        // 先在这里把「今天 / 明天」是否已有日报算好，闭包不能带进异步任务。
        let slots: [(day: Date, key: String, exists: Bool)] = [-1,0,1].compactMap { calendar.date(byAdding: .day, value: $0, to: today) }.map {
            ($0, ClubDates.key($0), reportExists(ClubDates.key($0)))
        }
        Task {
            let pending = await center.pendingNotificationRequests()
            let stale = pending.map(\.identifier).filter { $0.hasPrefix("boji.report.reminder.\(owner).") || $0.hasPrefix("boji.weekly.reminder.\(owner).") }
            center.removePendingNotificationRequests(withIdentifiers: stale)
            // #7：周报此前没有任何兜底提醒；后台刷新没被系统拉起时，用户周一完全不知道。
            if weeklyEnabled {
                var components = DateComponents(); components.weekday = 2; components.hour = settings.weeklyHour; components.minute = 20
                if let fire = calendar.nextDate(after: now, matching: components, matchingPolicy: .nextTime) {
                    let content = UNMutableNotificationContent()
                    content.title = "本周复盘待生成"
                    content.body = "打开薄肌俱乐部后将按已有记录自动生成。"
                    content.sound = .default
                    let key = ClubDates.key(calendar.date(byAdding: .day, value: -1, to: fire) ?? fire)
                    if !weeklyExists(key) {
                        content.userInfo = ["boji_kind": "weekly_center", "boji_date": key, "boji_account": owner]
                        let trigger = UNCalendarNotificationTrigger(dateMatching: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fire), repeats: false)
                        try? await center.add(UNNotificationRequest(identifier: "boji.weekly.reminder.\(owner).\(key)", content: content, trigger: trigger))
                    }
                }
            }
            guard enabled else { return }
            for slot in slots {
                let fire = settings.due215(slot.day, minute: 15, calendar: calendar)
                let key = slot.key
                if fire > now, !slot.exists {
                    let content = UNMutableNotificationContent()
                    content.title = settings.dayShift215 == 1 ? "昨日日报待生成" : "今日日报待生成"
                    content.body = "打开薄肌俱乐部后将按已有记录自动生成。"
                    content.sound = .default
                    content.userInfo = ["boji_kind": "report", "boji_date": key, "boji_account": owner]
                    let trigger = UNCalendarNotificationTrigger(dateMatching: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fire), repeats: false)
                    try? await center.add(UNNotificationRequest(identifier: reminderID(owner: owner, dateKey: key), content: content, trigger: trigger))
                    return
                }
            }
        }
    }

    static func dinnerNudgeID(owner: Int, dateKey: String) -> String { "boji.report.dinner.\(owner).\(dateKey)" }

    /// BUILD170：生成日报前 1 小时，今天还没记晚餐就提醒一次（每天最多一次，记了或已生成日报就撤掉）。
    static func scheduleDinnerNudge(settings: ClubAutomationSettings, owner: Int?, allowsAI: Bool, dinnerLogged: Bool, reportExists: Bool, now: Date = Date()) {
        let center = UNUserNotificationCenter.current()
        let calendar = ClubDates.calendar
        let key = ClubDates.key(now)
        // 先清掉本机残留的所有旧晚餐提醒（含改时间前的旧记录、跨日残留或切换测试账号遗留的通知）。
        Task {
            let pending = await center.pendingNotificationRequests()
            let staleDinner = pending.map(\.identifier).filter { $0.hasPrefix("boji.report.dinner.") }
            if !staleDinner.isEmpty {
                center.removePendingNotificationRequests(withIdentifiers: staleDinner)
            }
            guard let owner else { return }
            let id = dinnerNudgeID(owner: owner, dateKey: key)
            // 若用户已在通知设置里开启「晚餐提醒」，避免同一晚发出两条重复的晚餐通知。
            let dinnerReminderOn: Bool = {
                guard let data = UserDefaults.standard.data(forKey: "notifications.meal.reminders"),
                      let meal = try? JSONDecoder().decode(MealReminderSettings.self, from: data) else { return false }
                return meal.dinner.enabled
            }()
            let enabled = allowsAI && settings.valid && settings.automaticDaily && !dinnerReminderOn
                && ClubAnalysisNotifications.enabled(kind: "report", owner: owner)
            guard enabled, !dinnerLogged, !reportExists,
                  let fire = calendar.date(bySettingHour: settings.dayShift215 == 1 ? 21 : max(0, settings.dailyHour - 1), minute: 0, second: 0, of: now),
                  fire > now else { return }
            let content = UNMutableNotificationContent()
            content.title = "晚餐记录提醒"
            content.body = "\(settings.timeText215) 将生成今日日报，先补上晚餐数据更准确。"
            content.sound = .default
            content.userInfo = ["boji_kind": "meal", "boji_date": key, "boji_account": owner]
            let trigger = UNCalendarNotificationTrigger(dateMatching: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fire), repeats: false)
            try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
        }
    }

    /// 日报「已写好」时，撤掉同一天的到点提醒和日报前晚餐提醒（无论是否走远程推送）。
    static func cancelReminder(owner: Int, dateKey: String) {
        let ids = [reminderID(owner: owner, dateKey: dateKey), dinnerNudgeID(owner: owner, dateKey: dateKey)]
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids)
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids)
    }

    /// 退出登录或切换账号时，撤掉不属于当前账号的本地日报/周报/晚餐提醒，防止旧账号的通知继续弹出。
    static func cancelAllScheduled(exceptOwner activeOwner: Int? = nil) {
        let center = UNUserNotificationCenter.current()
        Task {
            let pending = await center.pendingNotificationRequests()
            let ids = pending.map(\.identifier).filter { id in
                let isClub = id.hasPrefix("boji.report.dinner.")
                    || id.hasPrefix("boji.report.reminder.")
                    || id.hasPrefix("boji.weekly.reminder.")
                guard isClub else { return false }
                guard let activeOwner else { return true }
                return !id.hasPrefix("boji.report.dinner.\(activeOwner).")
                    && !id.hasPrefix("boji.report.reminder.\(activeOwner).")
                    && !id.hasPrefix("boji.weekly.reminder.\(activeOwner).")
            }
            if !ids.isEmpty {
                center.removePendingNotificationRequests(withIdentifiers: ids)
            }
        }
    }
}

import Foundation
import SwiftUI
import Combine
import Network
import CryptoKit
import UserNotifications
import WidgetKit
import ImageIO
import UIKit


struct ClubNotificationRoute: Identifiable, Equatable {
    let id = UUID()
    let kind: String
    let date: String
    let accountID: Int
    var jobID: String? = nil
}

/// A5：三餐登记提醒设置。默认全关；文案「尚未看到记录」，不认定用户没吃。
struct MealReminderSettings: Codable, Equatable {
    struct Slot: Codable, Equatable {
        var category: String
        var enabled: Bool = false
        var hour: Int = 8
        var minute: Int = 0
    }
    var breakfast = Slot(category: "早餐", hour: 8)
    var lunch = Slot(category: "午餐", hour: 12)
    var dinner = Slot(category: "晚餐", hour: 18)
    var slots: [Slot] { [breakfast, lunch, dinner] }
    var anyEnabled: Bool { slots.contains { $0.enabled } }
}


@MainActor
final class AppNotificationService: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    @Published var route: ClubNotificationRoute?
    private var accountID: Int?
    private static var activeAnalysisOwner: Int?
    private var pendingRoute: ClubNotificationRoute?
    private var restRequestID: String?
    private var restPreAlertRequestID: String?
    private var restGeneration = UUID()
    func cancelRestReminder() {
        restGeneration = UUID()
        var ids: [String] = []
        if let id = restRequestID { ids.append(id) }
        if let id = restPreAlertRequestID { ids.append(id) }
        if !ids.isEmpty { center.removePendingNotificationRequests(withIdentifiers: ids) }
        restRequestID = nil
        restPreAlertRequestID = nil
        lastScheduledRestEnd = nil
        lastScheduledRestPlannedSeconds = 0
        lastScheduledRestDate = nil
    }
    func cancelRestPreAlert() {
        if let id = restPreAlertRequestID { center.removePendingNotificationRequests(withIdentifiers: [id]) }
        restPreAlertRequestID = nil
    }
    private static func restNotificationSound(named filename: String) -> UNNotificationSound {
        let base = (filename as NSString).deletingPathExtension
        let ext = (filename as NSString).pathExtension
        if !base.isEmpty, Bundle.main.url(forResource: base, withExtension: ext.isEmpty ? nil : ext) != nil {
            return UNNotificationSound(named: UNNotificationSoundName(filename))
        }
        return .default
    }
    private var lastScheduledRestEnd: Date?
    private var lastScheduledRestPlannedSeconds: Int = 0
    private var lastScheduledRestDate: Date?

    /// 耳机在组间休息中途接入或拔出时刷新系统通知铃声：
    /// 耳机语音教练在保活期间会直接用台湾女声播报，此时静默通知铃声避免和语音叠音；拔下耳机则自动恢复原有提示音。
    func refreshRestNotificationSoundIfNeeded() {
        guard let end = lastScheduledRestEnd, end > Date().addingTimeInterval(1.5),
              let date = lastScheduledRestDate else { return }
        scheduleRestReminder(until: end, on: date)
        if lastScheduledRestPlannedSeconds > 0 {
            scheduleRestPreAlert(until: end, plannedSeconds: lastScheduledRestPlannedSeconds, on: date)
        }
    }

    /// 组间休息剩 `preAlertSeconds` 秒时先响一次，别让人一直盯着表。
    /// 短休息（总时长不到提前量的两倍）时按一半折算，否则一开始就响，等于没提醒。
    func scheduleRestPreAlert(until end: Date, plannedSeconds: Int, on date: Date) {
        cancelRestPreAlert()
        lastScheduledRestEnd = end
        lastScheduledRestPlannedSeconds = plannedSeconds
        lastScheduledRestDate = date
        guard let owner = accountID, end > Date(), plannedSeconds > 0 else { return }
        let configured = min(90, max(5, UserDefaults.standard.object(forKey: "training.rest.preAlertSeconds") as? Int ?? 29))
        let lead = min(configured, max(5, plannedSeconds / 2))
        let fireIn = end.timeIntervalSinceNow - Double(lead)
        guard fireIn > 1 else { return }
        let ticket = restGeneration
        let identifier = "boji.rest.pre.\(owner).\(ticket.uuidString)"
        restPreAlertRequestID = identifier
        let handledByHeadphoneVoice = BojiVoiceCoach221.shared.canDeliverRestVoice
            && BojiAirPodsMotionService.isBackgroundAudioKeepaliveActive
        Task {
            let settings = await center.notificationSettings()
            guard restGeneration == ticket, accountID == owner,
                  [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus) else { return }
            let content = UNMutableNotificationContent()
            content.title = "休息还剩 \(lead) 秒"
            content.body = "准备下一组。"
            content.sound = handledByHeadphoneVoice ? nil : Self.restNotificationSound(named: "boji_rest_pre.wav")
            content.interruptionLevel = .active
            content.relevanceScore = 0.9
            content.userInfo = ["boji_kind": "training", "boji_date": ClubDates.key(date), "boji_account": owner]
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: fireIn, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
            if restGeneration != ticket || accountID != owner { center.removePendingNotificationRequests(withIdentifiers: [identifier]) }
        }
    }
    func scheduleRestReminder(until end: Date, on date: Date) {
        cancelRestReminder()
        lastScheduledRestEnd = end
        lastScheduledRestDate = date
        guard let owner = accountID, end > Date() else { return }
        let ticket = restGeneration
        let identifier = "boji.rest.\(owner).\(ticket.uuidString)"
        restRequestID = identifier
        let handledByHeadphoneVoice = BojiVoiceCoach221.shared.canDeliverRestVoice
            && BojiAirPodsMotionService.isBackgroundAudioKeepaliveActive
        Task {
            let settings = await center.notificationSettings()
            guard restGeneration == ticket, accountID == owner,
                  [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus), end > Date() else { return }
            let content = UNMutableNotificationContent()
            content.title = "组间休息结束"
            content.body = "可以开始下一组。"
            content.sound = handledByHeadphoneVoice ? nil : Self.restNotificationSound(named: "boji_rest_done.wav")
            content.interruptionLevel = .active
            content.relevanceScore = 1.0
            content.userInfo = ["boji_kind": "training", "boji_date": ClubDates.key(date), "boji_account": owner]
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, end.timeIntervalSinceNow), repeats: false)
            try? await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
            if restGeneration != ticket || accountID != owner { center.removePendingNotificationRequests(withIdentifiers: [identifier]) }
        }
    }
    func activate(_ id: Int?) {
        if accountID != id {
            cancelRestReminder()
            habitLogs = [:]
            habitPlans = [:]
            habitProfile = nil
            lastHabitSignature = nil
        }
        accountID = id
        Self.activeAnalysisOwner = id
        if let id {
            ClubAnalysisNotifications.migrateLegacy(owner: id)
            dailyReportEnabled = ClubAnalysisNotifications.enabled(kind: "report", owner: id)
            weeklyReviewEnabled = ClubAnalysisNotifications.enabled(kind: "weekly_review", owner: id)
        } else {
            dailyReportEnabled = false
            weeklyReviewEnabled = false
        }
        Task {
            let pending = await center.pendingNotificationRequests()
            guard accountID == id else { return }
            center.removePendingNotificationRequests(withIdentifiers: pending.filter {
                $0.identifier.hasPrefix("boji.analysis.") && $0.content.userInfo["boji_account"] as? Int != id
            }.map(\.identifier))
        }
        if let pending = pendingRoute, let id {
            if pending.accountID == id { route = pending }
            pendingRoute = nil
        }
        if route?.accountID != id { route = nil }
        rebuildHabitReminders()
    }
    /// BUILD169：App 在前台时也显示通知横幅（原来没实现这个回调，前台收到的日报 / 周报 / 远程推送全部被系统吞掉）。
    /// 组间休息提醒在训练页前台时由页面自己震动提示，不再重复弹横幅。
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let identifier = notification.request.identifier
        if identifier.hasPrefix("boji.rest.") {
            // v13 #5：前台由 BojiRestAlertEngine 托管强触感 + 压低音乐提示音；锁屏或引擎未托管时放行系统通知与提示音。
            if BojiRestAlertEngine.isManagingForegroundAlert {
                completionHandler([])
            } else {
                completionHandler([.banner, .list, .sound])
            }
        } else {
            completionHandler([.banner, .list, .sound])
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        let kind = info["boji_kind"] as? String
        let providedDate = info["boji_date"] as? String
        let owner: Int? = (info["boji_account"] as? Int)
            ?? (info["boji_account"] as? String).flatMap { Int($0) }
            ?? (info["boji_account"] as? NSNumber)?.intValue
        let jobID = info["boji_job"] as? String
        completionHandler()
        guard let kind, let owner, let date = ClubNotificationRouting.dateKey(kind: kind, provided: providedDate) else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let target = ClubNotificationRoute(kind: kind, date: date, accountID: owner, jobID: jobID)
            if self.accountID == owner { self.route = target }
            else if self.accountID == nil { self.pendingRoute = target }
        }
    }
    @Published private(set) var authorizationStatus: UNAuthorizationStatus = .notDetermined
    @Published var trainingRemindersEnabled: Bool {
        didSet { UserDefaults.standard.set(trainingRemindersEnabled, forKey: "notifications.training") }
    }
    // A4：训练提醒时间用户可设（默认 19:30，沿用历史行为）；时区变化由签名重算。
    @Published var trainingReminderHour: Int {
        didSet { UserDefaults.standard.set(trainingReminderHour, forKey: "notifications.training.hour"); timeRevision &+= 1 }
    }
    @Published var trainingReminderMinute: Int {
        didSet { UserDefaults.standard.set(trainingReminderMinute, forKey: "notifications.training.minute"); timeRevision &+= 1 }
    }
    /// 通知设置变更的统一修订号；BojiClubApp 监听它触发重新排程。
    @Published private(set) var timeRevision = 0
    // A5：早/午/晚三餐登记提醒，分别设置；文案只说「尚未看到记录」。
    @Published var mealReminders: MealReminderSettings {
        didSet {
            if let data = try? JSONEncoder().encode(mealReminders) {
                UserDefaults.standard.set(data, forKey: "notifications.meal.reminders")
            }
            timeRevision &+= 1
        }
    }
    @Published var dailyReportEnabled: Bool {
        didSet {
            if let accountID {
                UserDefaults.standard.set(dailyReportEnabled, forKey: ClubAnalysisNotifications.key(kind: "report", owner: accountID))
                Task { await Self.refreshPendingAnalysis(accountID: accountID) }
            }
        }
    }
    @Published var weeklyReviewEnabled: Bool {
        didSet {
            if let accountID {
                UserDefaults.standard.set(weeklyReviewEnabled, forKey: ClubAnalysisNotifications.key(kind: "weekly_review", owner: accountID))
                Task { await Self.refreshPendingAnalysis(accountID: accountID) }
            }
        }
    }

    var habitRemindersAllowed = true
    private let center = UNUserNotificationCenter.current()
    private var habitProfile: MemberProfile?
    private var habitPlans: [String: DayLog] = [:]
    private var habitLogs: [String: DayLog] = [:]
    private var lastHabitSignature: String?
    private var habitGeneration = UUID()

    override init() {
        let defaults = UserDefaults.standard
        trainingRemindersEnabled = (defaults.object(forKey: "notifications.training") as? Bool) ?? true
        trainingReminderHour = (defaults.object(forKey: "notifications.training.hour") as? Int) ?? 19
        trainingReminderMinute = (defaults.object(forKey: "notifications.training.minute") as? Int) ?? 30
        mealReminders = (defaults.data(forKey: "notifications.meal.reminders").flatMap { try? JSONDecoder().decode(MealReminderSettings.self, from: $0) }) ?? MealReminderSettings()
        dailyReportEnabled = (defaults.object(forKey: "notifications.daily_report") as? Bool) ?? true
        weeklyReviewEnabled = (defaults.object(forKey: "notifications.weekly_review") as? Bool) ?? true
        super.init()
        center.delegate = self
        Task { await refreshAuthorizationStatus() }
    }

    private var hasAutoPromptedRestPermission = false

    func refreshAuthorizationStatus() async {
        let settings = await center.notificationSettings()
        authorizationStatus = settings.authorizationStatus
    }

    func requestAuthorization() async {
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        await refreshAuthorizationStatus()
    }

    /// 首次开启组间休息时若尚未向系统申请通知权限，主动申请一次并在授权后立即补排当前休息提醒，避免熄屏静默。
    func ensureRestNotificationPermissionIfNeeded(reScheduleEnd end: Date, plannedSeconds: Int, on date: Date) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.refreshAuthorizationStatus()
            if self.authorizationStatus == .notDetermined, !self.hasAutoPromptedRestPermission {
                self.hasAutoPromptedRestPermission = true
                await self.requestAuthorization()
                if [.authorized, .provisional, .ephemeral].contains(self.authorizationStatus), end > Date() {
                    self.scheduleRestReminder(until: end, on: date)
                    self.scheduleRestPreAlert(until: end, plannedSeconds: plannedSeconds, on: date)
                }
            }
        }
    }

    func syncTrainingReminders(profile: MemberProfile?, plannedDays: [String: DayLog] = [:]) {
        habitProfile = profile
        habitPlans = plannedDays
        rebuildHabitReminders()
    }

    func syncMealReminders(days: [String: DayLog]) {
        habitLogs = days
        rebuildHabitReminders()
    }

    private struct HabitNote {
        enum Kind: Int { case training = 0, dinner = 1, breakfast = 2, lunch = 3, water218 = 4, start218 = 5, end218 = 6 }
        var kind: Kind
        var fire: Date
        var title: String
        var body: String
        var route: String
    }

    private func rebuildHabitReminders() {
        let calendar = ClubDates.calendar
        let now = Date()
        let hour = min(max(trainingReminderHour, 0), 23), minute = min(max(trainingReminderMinute, 0), 59)
        let authorized = [.authorized, .provisional, .ephemeral].contains(authorizationStatus)
        let trainingOn = habitRemindersAllowed && trainingRemindersEnabled && habitProfile != nil && authorized
        let mealsOn = habitRemindersAllowed && mealReminders.anyEnabled && accountID != nil && authorized
        var notes: [HabitNote] = []
        if trainingOn {
            for key in habitPlans.keys.sorted() {
                guard !(habitPlans[key]?.exercises.isEmpty ?? true), habitPlans[key]?.workoutSavedAt == nil,
                      let day = ClubDates.date(fromKey: key),
                      let fire = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day),
                      fire > now, fire.timeIntervalSince(now) < 28 * 86400 else { continue }
                let copy = ClubNoteCopy.training(on: day, actions: habitPlans[key]?.exercises.count ?? 0)
                notes.append(HabitNote(kind: .training, fire: fire, title: copy.0, body: copy.1, route: "training"))
            }
        }
        if mealsOn {
            let logs = habitLogs.isEmpty ? habitPlans : habitLogs
            for dayOffset in 0..<7 {
                guard let day = calendar.date(byAdding: .day, value: dayOffset, to: calendar.startOfDay(for: now)) else { continue }
                let key = ClubDates.key(day)
                for slot in mealReminders.slots where slot.enabled {
                    guard let fire = calendar.date(bySettingHour: slot.hour, minute: slot.minute, second: 0, of: day),
                          fire > now, fire.timeIntervalSince(now) < 7 * 86400 else { continue }
                    let recorded = (logs[key]?.meals ?? []).contains { $0.category == slot.category }
                    if recorded { continue }
                    let kind: HabitNote.Kind = slot.category == "晚餐" ? .dinner : (slot.category == "午餐" ? .lunch : .breakfast)
                    let copy = ClubNoteCopy.meal(slot.category, on: day)
                    notes.append(HabitNote(kind: kind, fire: fire, title: copy.0, body: copy.1, route: "meal"))
                }
            }
        }
        let cap = dailyReportEnabled ? 2 : 3
        var kept = Self.budget(notes, cap: cap)
        if authorized && accountID != nil && habitRemindersAllowed {
            let logs = habitLogs.isEmpty ? habitPlans : habitLogs
            let schedule = DietSchedule218(logs)
            let plan = schedule.plan(now)
            let today = calendar.startOfDay(for: now)
            let limit = calendar.date(byAdding: .day, value: 7, to: today) ?? now
            func appendDiet(_ kind: HabitNote.Kind, _ fire: Date, _ title: String, _ body: String) {
                guard fire > now, fire < limit,
                      !kept.contains(where: { abs($0.fire.timeIntervalSince(fire)) < 600 }) else { return }
                kept.append(HabitNote(kind: kind, fire: fire, title: title, body: body, route: "diet218"))
            }
            if plan.remindStart || plan.remindEnd {
                for interval in schedule.intervals(from: today, through: 7) {
                    if plan.remindStart { appendDiet(.start218, interval.start, "进食窗口开始", "可在饮食页查看今天的时间安排。") }
                    if plan.remindEnd { appendDiet(.end218, interval.end, "进食窗口结束", "如有需要，仍可正常记录餐食。") }
                }
            }
            if plan.remindWater {
                for index in 0..<7 {
                    guard let day = calendar.date(byAdding: .day, value: index, to: today),
                          let fire = DietClock218.time(plan.reminderMinute, on: day) else { continue }
                    let total = logs[ClubDates.key(day)]?.diet218?.total ?? 0
                    if plan.goal == 0 || total < plan.goal {
                        appendDiet(.water218, fire, "饮水提醒", "点这里查看或记录饮水。")
                    }
                }
            }
            kept.sort { $0.fire < $1.fire }
        }
        let scheduled218 = Array(kept.prefix(40))
        let owner = accountID
        let signature = "\(owner ?? 0):\(trainingOn):\(mealsOn):\(cap):\(TimeZone.current.identifier):\(kept.map { "\($0.kind.rawValue)@\($0.fire.timeIntervalSince1970)" }.joined(separator: ","))"
        guard signature != lastHabitSignature else { return }
        lastHabitSignature = signature
        habitGeneration = UUID()
        let ticket = habitGeneration
        let legacyIDs = (1...7).map { "boji.training.\($0)" } + (0..<28).map { "boji.training.date.\($0)" }
        Task {
            let pending = await center.pendingNotificationRequests()
            guard ticket == habitGeneration else { return }
            let stale = pending.map(\.identifier).filter { $0.hasPrefix("boji.training.gen.") || ($0.hasPrefix("boji.meal.gen.") || $0.hasPrefix("boji.diet218.gen.")) }
            center.removePendingNotificationRequests(withIdentifiers: legacyIDs + stale)
            guard !scheduled218.isEmpty else { return }
            for (index, note) in scheduled218.enumerated() {
                guard ticket == habitGeneration else { return }
                let id = "boji.\(note.route).gen.\(ticket.uuidString).\(index)"
                let content = UNMutableNotificationContent()
                content.title = note.title
                content.body = note.body
                content.sound = .default
                if let owner { content.userInfo = ["boji_kind": note.route, "boji_date": ClubDates.key(note.fire), "boji_account": owner] }
                let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: note.fire)
                do { try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false))) }
                catch { if ticket == habitGeneration { lastHabitSignature = nil } }
                if ticket != habitGeneration { center.removePendingNotificationRequests(withIdentifiers: [id]); return }
            }
        }
    }

    private static func budget(_ notes: [HabitNote], cap: Int, gap: TimeInterval = 3600) -> [HabitNote] {
        let calendar = ClubDates.calendar
        let grouped = Dictionary(grouping: notes) { calendar.startOfDay(for: $0.fire) }
        var kept: [HabitNote] = []
        for dayNotes in grouped.values {
            let sorted = dayNotes.sorted {
                if $0.kind.rawValue != $1.kind.rawValue { return $0.kind.rawValue < $1.kind.rawValue }
                return $0.fire < $1.fire
            }
            var dayKept: [HabitNote] = []
            for note in sorted {
                if dayKept.count >= cap { break }
                if dayKept.contains(where: { abs($0.fire.timeIntervalSince(note.fire)) < gap }) { continue }
                dayKept.append(note)
            }
            kept.append(contentsOf: dayKept)
        }
        return kept.sorted { $0.fire < $1.fire }
    }

    private static func deliverAnalysis(title: String, body: String, kind: String, date: Date, accountID: Int?, jobID: String? = nil) {
        guard let accountID, activeAnalysisOwner == accountID else { return }
        guard ClubAnalysisNotifications.enabled(kind: kind, owner: accountID),
              let settings = try? ClubAutomationSettings.load(owner: accountID) else { return }
        let content = UNMutableNotificationContent(); content.title = title; content.body = body; content.sound = .default
        content.userInfo = ["boji_kind": kind, "boji_date": ClubDates.key(date), "boji_account": accountID]
        if let jobID { content.userInfo["boji_job"] = jobID }
        // BUILD169：已经写好了，就不再发「可以生成了」的到点提醒。
        if kind == "report" { ClubReportScheduler.cancelReminder(owner: accountID, dateKey: ClubDates.key(date)) }
        let now = Date(); let allowed = settings.nextAllowedNotification(after: now)
        let trigger: UNNotificationTrigger? = allowed > now ? UNCalendarNotificationTrigger(
            dateMatching: ClubDates.calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: allowed), repeats: false) : nil
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "boji.analysis.\(accountID).\(kind).\(ClubDates.key(date))", content: content, trigger: trigger))
    }
    static func refreshPendingAnalysis(accountID: Int) async {
        guard activeAnalysisOwner == accountID else { return }
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        guard activeAnalysisOwner == accountID else { return }
        for request in pending where request.identifier.hasPrefix("boji.analysis.\(accountID).") {
            guard let kind = request.content.userInfo["boji_kind"] as? String,
                  let settings = try? ClubAutomationSettings.load(owner: accountID),
                  ClubAnalysisNotifications.enabled(kind: kind, owner: accountID) else {
                center.removePendingNotificationRequests(withIdentifiers: [request.identifier]); continue
            }
            let now = Date(); let allowed = settings.nextAllowedNotification(after: now)
            let trigger: UNNotificationTrigger? = allowed > now ? UNCalendarNotificationTrigger(
                dateMatching: ClubDates.calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: allowed), repeats: false) : nil
            try? await center.add(UNNotificationRequest(identifier: request.identifier, content: request.content, trigger: trigger))
            if activeAnalysisOwner != accountID { center.removePendingNotificationRequests(withIdentifiers: [request.identifier]); return }
        }
    }
    static func notifyClubFollowupReady(date: Date, weekly: Bool, jobID: String, accountID: Int?) {
        // #7：周报已经真正写好时，撤掉同一周的「可以看了」兜底提醒，避免重复打扰；服务器推送已就绪时由服务器发。
        if weekly, let accountID {
            let id = "boji.weekly.reminder.\(accountID).\(ClubDates.key(date))"
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id])
        }
        guard !ClubPushService.shared.ready else { return }
        let copy = weekly ? ClubNoteCopy.weeklyReady(on: date) : ClubNoteCopy.workoutReady()
        deliverAnalysis(title: copy.0, body: copy.1, kind: weekly ? "club_weekly" : "club_workout", date: date, accountID: accountID, jobID: jobID)
    }
    static func notifyDailyReportReady(date: Date, accountID: Int?) {
        guard !ClubPushService.shared.ready else { return }
        // BUILD195 #2：同一天的日报只通知一次（重新生成的版本不再弹）。
        let ledgerKey = "boji.reportNotified195.\(accountID ?? 0)"
        let dateKey = ClubDates.key(date)
        var notified = UserDefaults.standard.stringArray(forKey: ledgerKey) ?? []
        guard !notified.contains(dateKey) else { return }
        notified.append(dateKey)
        UserDefaults.standard.set(Array(notified.suffix(40)), forKey: ledgerKey)
        let copy = ClubNoteCopy.dailyReady(on: date)
        deliverAnalysis(title: copy.0, body: copy.1, kind: "report", date: date, accountID: accountID)
    }
    func notifyDailyReportReady(date: Date) { Self.notifyDailyReportReady(date: date, accountID: accountID) }
    static func notifyWeeklyReviewReady(date: Date, accountID: Int?) {
        guard !ClubPushService.shared.ready else { return }
        let copy = ClubNoteCopy.weeklyReady(on: date)
        deliverAnalysis(title: copy.0, body: copy.1, kind: "weekly_review", date: date, accountID: accountID)
    }
    func notifyWeeklyReviewReady(date: Date) { Self.notifyWeeklyReviewReady(date: date, accountID: accountID) }

    /// Drops the old "preparing" alarms. A summary notifies only after it has actually been written.
    static func syncAnalysisSchedule(settings: ClubAutomationSettings, accountID: Int?) {
        guard let accountID, activeAnalysisOwner == accountID else { return }
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ["boji.schedule.daily.\(accountID)", "boji.schedule.weekly.\(accountID)"])
        _ = settings
    }

    func syncOccasionNotes(owner: Int?, member: Bool, createdAt: Date?, trialEnds: Date?, days: [String: DayLog]) {
        let prefixes = ["boji.envelope.", "boji.trial.", "boji.milestone.", "boji.lapse."]
        Task {
            let settings = await center.notificationSettings()
            let pending = await center.pendingNotificationRequests()
            let stale = pending.map(\.identifier).filter { id in prefixes.contains { id.hasPrefix($0) } }
            center.removePendingNotificationRequests(withIdentifiers: stale)
            guard let owner, [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus) else { return }
            let calendar = ClubDates.calendar
            let now = Date()
            func atTen(_ day: Date) -> Date? {
                calendar.date(bySettingHour: 10, minute: 0, second: 0, of: calendar.startOfDay(for: day))
            }
            if !member, let createdAt {
                for offset in [1, 4] {
                    guard let day = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: createdAt)),
                          let fire = atTen(day), fire > now else { continue }
                    let copy = ClubNoteCopy.envelope(day: offset)
                    await addOccasion(id: "boji.envelope.\(owner).\(offset)", title: copy.0, body: copy.1, fire: fire, kind: "task", owner: owner)
                }
                return
            }
            guard member else { return }
            if let trialEnds {
                let fire = trialEnds.addingTimeInterval(-24 * 3600)
                if fire > now {
                    let copy = ClubNoteCopy.trialEnding()
                    await addOccasion(id: "boji.trial.\(owner)", title: copy.0, body: copy.1, fire: fire, kind: "task", owner: owner)
                }
            }
            let streak = Self.recordStreak(days: days, now: now)
            for length in [7, 30, 100] where streak >= length {
                let key = "boji.note.milestone.\(owner).\(length)"
                if UserDefaults.standard.bool(forKey: key) { continue }
                UserDefaults.standard.set(true, forKey: key)
                let copy = ClubNoteCopy.milestone(length)
                let fire = now.addingTimeInterval(3)
                await addOccasion(id: "boji.milestone.\(owner).\(length)", title: copy.0, body: copy.1, fire: fire, kind: "task", owner: owner)
                break
            }
            if let last = Self.lastRecordedDay(days: days, now: now) {
                let quiet = calendar.dateComponents([.day], from: calendar.startOfDay(for: last), to: calendar.startOfDay(for: now)).day ?? 0
                let step: Int? = quiet >= 14 && quiet < 21 ? 14 : (quiet >= 7 && quiet < 14 ? 7 : (quiet >= 3 && quiet < 7 ? 3 : nil))
                if let step {
                    let sentKey = "boji.note.lapse.\(owner).\(step).\(ClubDates.key(last))"
                    if !UserDefaults.standard.bool(forKey: sentKey), let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), let fire = atTen(now > (atTen(now) ?? now) ? tomorrow : now), fire > now {
                        UserDefaults.standard.set(true, forKey: sentKey)
                        let copy = ClubNoteCopy.lapse(step)
                        await addOccasion(id: "boji.lapse.\(owner).\(step)", title: copy.0, body: copy.1, fire: fire, kind: "task", owner: owner)
                    }
                }
            }
        }
    }

    private func addOccasion(id: String, title: String, body: String, fire: Date, kind: String, owner: Int) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = ["boji_kind": kind, "boji_date": ClubDates.key(fire), "boji_account": owner]
        let trigger = UNCalendarNotificationTrigger(dateMatching: ClubDates.calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fire), repeats: false)
        try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    private static func lastRecordedDay(days: [String: DayLog], now: Date) -> Date? {
        days.compactMap { key, log -> Date? in
            guard HistoryVisibility.hasRecordedActivity(log), let date = ClubDates.date(fromKey: key), date <= now else { return nil }
            return date
        }.max()
    }

    private static func recordStreak(days: [String: DayLog], now: Date) -> Int {
        let calendar = ClubDates.calendar
        var cursor = calendar.startOfDay(for: now)
        if !HistoryVisibility.hasRecordedActivity(days[ClubDates.key(cursor)] ?? DayLog()) {
            cursor = calendar.date(byAdding: .day, value: -1, to: cursor) ?? cursor
        }
        var count = 0
        while HistoryVisibility.hasRecordedActivity(days[ClubDates.key(cursor)] ?? DayLog()) {
            count += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = previous
            if count > 400 { break }
        }
        return count
    }
}

private enum ClubNoteCopy {
    static func training(on date: Date, actions: Int) -> (String, String) {
        let body = actions > 0
            ? "今天安排了 \(actions) 个动作，有空随时开始。"
            : "今天有待完成的训练安排，准备好随时开始。"
        return ("今日训练提醒", body)
    }
    static func meal(_ category: String, on date: Date) -> (String, String) {
        switch category {
        case "午餐":
            return ("午餐记录提醒", "还没记录午餐，记个大概就行。")
        case "晚餐":
            return ("晚餐记录提醒", "还没记录晚餐，补上后今日热量和蛋白更准确。")
        default:
            return ("早餐记录提醒", "还没记录早餐，顺手记一笔更准确。")
        }
    }
    static func dailyReady(on date: Date) -> (String, String) {
        ("今日日报已生成", "今天的训练、饮食与恢复小结已整理好。")
    }
    static func weeklyReady(on date: Date) -> (String, String) {
        ("本周复盘已生成", "上周训练完成度与下周调整建议已准备好。")
    }
    static func workoutReady() -> (String, String) {
        ("本次训练分析已生成", "打开查看本次动作表现与恢复建议。")
    }
    static func envelope(day: Int) -> (String, String) {
        if day == 1 {
            return ("薄肌俱乐部入门指南", "完善目标后即可开启智能计划与每日复盘。")
        }
        return ("开启个性化训练体验", "随时打开查看你的专属计划与自动复盘。")
    }
    static func trialEnding() -> (String, String) {
        ("试用明天到期", "到期后将按年自动续订，如需取消可在 Apple 订阅中关闭。")
    }
    static func milestone(_ days: Int) -> (String, String) {
        switch days {
        case 30: return ("连续记录 30 天", "已坚持记录满一个月，打开看看这个月的变化。")
        case 100: return ("连续记录 100 天", "累计连续打卡 100 天，训练节奏已经稳固。")
        default: return ("连续记录 7 天", "已坚持打卡一周，继续保持训练节奏。")
        }
    }
    static func lapse(_ days: Int) -> (String, String) {
        switch days {
        case 7: return ("一周未记录训练", "随时从轻松的一组重新开始，历史记录都保留着。")
        case 14: return ("训练计划仍在等你", "这是最后一次久未记录提醒，之后不再打扰。")
        default: return ("3 天未记录训练", "最近比较忙？有空随时回来接着练，计划还在。")
        }
    }
}

private struct MonthExport: Codable {
    var month: String
    var days: [String: DayLog]
    var aiJobs: [AILocalJob]
    var customExercises: [CustomExercise]? = nil
    var deletedCustomExerciseIDs: [String]? = nil
}
private struct MonthBackup: Decodable {
    var format: String
    var accountID: Int?
    var records: MonthExport
    var photos: [String: String]
}
private func validateBackupValue(_ value: JSONValue, key: String = "") throws {
    switch value {
    case .number(let number):
        let dates = ["created", "createdAt", "updatedAt", "start", "end", "workoutSavedAt", "workoutStartedAt", "workoutEndedAt", "savedAt", "startedAt", "endedAt", "placementConfirmedAt", "capturedAt", "recordedAt"]
        let valid = dates.contains(key) ? (-978307200.0...10000000000.0).contains(number) : (0.0...10000000.0).contains(number)
        guard number.isFinite, valid else { throw CloudSyncError.message("备份包含不支持的数值。") }
    case .string(let text):
        guard text.count <= 20000 else { throw CloudSyncError.message("备份中的文字过长。") }
    case .array(let values):
        guard values.count <= 20000 else { throw CloudSyncError.message("备份中的列表过长。") }
        for child in values { try validateBackupValue(child, key: key) }
    case .object(let fields):
        for (name, child) in fields {
            guard name.count <= 200 else { throw CloudSyncError.message("备份标识不正确。") }
            try validateBackupValue(child, key: name)
        }
    case .bool, .null: break
    }
}

/// Phase reports are computed off the main actor from a state snapshot. The
/// write must prove the same account and the same store generation still own the
/// store, otherwise a slow computation could append data to another account.
enum PhaseReportWriteGuard {
    static func allows(expectedOwner: Int?, currentOwner: Int?,
                       expectedGeneration: UUID?, currentGeneration: UUID) -> Bool {
        guard let expectedOwner, let expectedGeneration else { return false }
        return expectedOwner == currentOwner && expectedGeneration == currentGeneration
    }
}

struct TrainingDeletionUndo {
    let key: String
    let day: DayLog
    let exerciseTombstones: [String]
    let expires: Date
}

struct CloudSyncStatusView<Content: View>: View {
    @ObservedObject var monitor: CloudSyncStatusMonitor
    @ViewBuilder let content: (CloudSyncStatus) -> Content
    var body: some View { content(monitor.status) }
}

private struct WidgetSnapshotWork: @unchecked Sendable {
    let state: SavedState
    let target: NutritionTarget
    let today: Date
    let todayLedgerBudget: Double
}

@MainActor
final class AppStore: ObservableObject {
    private static let sharedEncoder = JSONEncoder()
    private static let sharedDecoder = JSONDecoder()
    @Published var trainingInterfacePresented = false {
        didSet {
            // 结束或退出训练页时，如有未上传改动，立即缩短防抖并同步到云端。
            if oldValue && !trainingInterfacePresented && dirty {
                scheduleSync(after: 1.0)
            }
        }
    }
    @Published var clubAIInterfacePresented = false
    @Published private(set) var state = SavedState() {
        // BUILD178g：每次记录有任何变化就加一，用来给「派生统计」做缓存失效（不发布、不触发界面刷新）。
        didSet {
            stateVersion &+= 1
            // BUILD196 #1：体重参照值（近期手动实测中位数）随记录刷新，用来过滤异常的健康体重。
            if oldValue.days.count != state.days.count || !BodyWeightResolver.sameBody(oldValue.days, state.days) {
                BodyWeightResolver.refreshCache(days: state.days)
            }
        }
    }
    /// 记录版本号。只在 `state` 被改写时递增；界面用它判断「缓存的统计还能不能用」。
    private(set) var stateVersion = 0
    // 单一账号、版本、当地日期和时区内共享。翻页保留少量最近的日期，避免滚动时反复扫描历史。
    private var calendarIndex217: PlanCalendarIndex?
    private var calendarVersion217 = -1
    private var calendarOwner217: Int?
    private var calendarToday217 = ""
    private var calendarInfo217: [String: PlanCalendarDay] = [:]

    func calendarDay217(_ date: Date) -> PlanCalendarDay {
        let today = ClubDates.key(Date()) + TimeZone.current.identifier
        if calendarVersion217 != stateVersion || calendarToday217 != today || calendarOwner217 != editingAccountID {
            calendarVersion217 = stateVersion
            calendarOwner217 = editingAccountID
            calendarToday217 = today
            calendarIndex217 = PlanCalendarIndex(days: state.days)
            calendarInfo217.removeAll(keepingCapacity: true)
        }
        let key = ClubDates.key(date)
        if let value = calendarInfo217[key] { return value }
        let info = PlanCalendarDay(date: date, state: state, index: calendarIndex217 ?? PlanCalendarIndex(days: state.days))
        if calendarInfo217.count >= 128 { calendarInfo217.removeAll(keepingCapacity: true) }
        calendarInfo217[key] = info
        return info
    }

    private var derivedCache: DerivedStats?

    /// BUILD178g：首页、「我的」、记录页原来在每次刷新时遍历全部历史日算这些数
    /// （每天还要复制并过滤一次训练日志），现在按记录版本缓存，记录没变就直接取。
    struct DerivedStats {
        let version: Int
        /// 至少有一场已确认且有实际完成组的日期键。
        let trainedDayKeys: Set<String>
        /// 最早有任何记录的日期键（yyyy-MM-dd）。
        let earliestDayKey: String?
        /// 所有日期键，从新到旧（给「上一次同一动作」之类的向后查找用）。
        let dayKeysDescending: [String]
        /// 体重记录的数量与最大值，用作记录页缓存指纹。
        let bodyFingerprint: String
    }
    private var cyclesCache: (version: Int, day: String, cycles: [TrainingCycle])?
    /// BUILD178g：训练周期列表（要扫全部历史并排序）。训练页一次刷新会取好几次，按记录版本 + 当天缓存。
    var trainingCycles: [TrainingCycle] {
        let day = ClubDates.key(Date())
        if let cached = cyclesCache, cached.version == stateVersion, cached.day == day { return cached.cycles }
        let value = TrainingCycle.available(days: state.days)
        cyclesCache = (stateVersion, day, value)
        return value
    }
    var derived: DerivedStats {
        if let cached = derivedCache, cached.version == stateVersion { return cached }
        var trained = Set<String>()
        var earliest: String?
        var bodyCount = 0
        var latestBody: BodyWeightEntry?
        for (key, log) in state.days {
            if earliest == nil || key < earliest! { earliest = key }
            if log.hasConfirmedTraining { trained.insert(key) }
            if let entry = log.bodyWeight {
                bodyCount += 1
                if latestBody == nil || entry.updatedAt > latestBody!.updatedAt { latestBody = entry }
            }
        }
        // 与记录页原来的指纹逐字相同：条数 | 最近一次更新时间 | 最近一次体重。
        let stamp = (latestBody?.updatedAt ?? Date.distantPast).timeIntervalSince1970
        let fingerprint = "\(bodyCount)|\(String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), stamp))|\(latestBody?.measuredKilograms ?? -1)"
        let value = DerivedStats(version: stateVersion, trainedDayKeys: trained, earliestDayKey: earliest,
                                 dayKeysDescending: state.days.keys.sorted(by: >), bodyFingerprint: fingerprint)
        derivedCache = value
        return value
    }
    @Published var message: String?
    /// BUILD219 性能优化：把 syncStatus 拆到独立轻量可观察对象，避免每次 idle↔pending↔syncing↔synced
    /// 都触发全 App 179 处 @EnvironmentObject AppStore 视图集体雪崩重绘。
    let syncStatusMonitor = CloudSyncStatusMonitor()
    private(set) var syncStatus: CloudSyncStatus {
        get { syncStatusMonitor.status }
        set {
            guard syncStatusMonitor.status != newValue else { return }
            syncStatusMonitor.status = newValue
        }
    }
    private var fileURL: URL
    private let directory: URL
    @Published private(set) var localRecovery: LocalRecoverySummary?
    /// BUILD216：设备锁屏后台唤醒时因文件保护暂不可读的静默等待标记（不弹窗报「损坏」、不刷空小组件/手表，解锁后自动自愈）。
    @Published private(set) var awaitingProtectedDataUnlock = false
    /// BUILD216：本机记录从锁屏等待/读取受限态成功自愈时递增，供顶层生命周期可靠补发手表同步与云端同步（避免通知先后竞态）。
    @Published private(set) var protectedDataRecoveryRevision = 0
    nonisolated(unsafe) private var protectedDataObserver: NSObjectProtocol?

    deinit {
        if let observer = protectedDataObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }
    @Published private(set) var photoSyncIssues: [PhotoSyncIssue] = []
    @Published private(set) var exportNotice: String?
    @Published private(set) var mediaCleanupNotice: String?
    private var recoveryCandidate: SavedState?
    private var recoverySequence = 0
    private var photoRetryDates: [String: Date] = [:]
    private var photoSilentRetries: [String: Int] = [:]
    private var mediaRetryTask: Task<Void, Never>?
    private(set) var canSave = true
    private var activeAccountID: Int?
    var editingAccountID: Int? { activeAccountID }
    /// Non-members can look around. Writes, cloud sync and habit reminders stay closed until access is granted.
    var memberWritesAllowed = true
    var memberCloudSyncAllowed = true
    func requireMemberWrite(_ feature: MemberFeature, retry: @escaping () -> Void) -> Bool {
        if memberWritesAllowed { return true }
        message = "拆开这封信之后，就可以继续。"
        EnvelopePresenter.shared.arm(feature, retry: retry)
        return false
    }
    /// Opaque generation ticket for work that reads state now and writes later.
    var stateGeneration: UUID { generation }
    var canAnalyzeRecords: Bool { canSave && localRecovery == nil }
    func takeMessage(fallback: String = "操作未完成，请重试。") -> String {
        let result = message ?? fallback
        message = nil
        return result
    }
    private weak var accountService: AccountService?
    private weak var aiService: AIService?
    private var cloudBase: CloudState?
    private var freshInstall = true
    var automationRevision: Int { cloudRevision ?? 0 }
    private var cloudRevision: Int?
    private var cloudPartitionCache = CloudPartitionCache()
    private var dirty = true
    private var journalSequence = 0
    private var snapshotWriteGeneration = UUID()
    private var acknowledgedAIChange: Int?
    private var photosNeedDownload = true
    @Published private(set) var conflictNotice: String?
    @Published private(set) var planMigrationNotice: String?
    /// Phase 1：待发送的域命令（训练开始/完成、直接记录）。断网可累积，恢复后按同一 commandId 重放。
    @Published private(set) var pendingDomainCommands: [PendingDomainCommand] = []
    private var confirmedFinishSessions: Set<String> = []
    private var planMigrationNoticeOwner: Int?
    /// 本机旧草稿文件读取失败时，禁止用一份新的空白草稿覆盖它；按账号记录。
    private var planDraftRecoveryOwners: Set<Int> = []
    private var exportedMonth: (String, URL, Data)?
    @Published private(set) var photoChangeID = UUID()
    /// 删除训练后的 5 秒撤销快照。离开页面或超时后由界面丢弃。
    @Published var trainingDeletionUndo: TrainingDeletionUndo?
    /// BUILD178g：这两个签名由根视图每次刷新时计算（用来决定要不要重排提醒）。
    /// 原来对「全部历史日」排序，并对每一天做两次日期解析（DateFormatter），记录越多越慢，
    /// 每次记录变动 / 同步都会让主线程卡几十毫秒。现在只挑出需要的日期，且全程用 yyyy-MM-dd 字符串比较
    /// （这种格式按字典序就是时间顺序），输出内容与原来逐字相同。
    private var trainingScheduleSigCache: (version: Int, day: String, accountID: Int?, value: String)?
    private var mealReminderSigCache: (version: Int, day: String, accountID: Int?, value: String)?

    var trainingScheduleSignature: String {
        let today = ClubDates.key(Date())
        if let cached = trainingScheduleSigCache,
           cached.version == stateVersion,
           cached.day == today,
           cached.accountID == activeAccountID {
            return cached.value
        }
        var rows: [(key: String, text: String)] = []
        for (key, log) in state.days where key >= today {
            rows.append((key, key + "/" + log.exercises.map { $0.id.uuidString }.joined(separator: ",") + "/" + String(describing: log.workoutSavedAt)))
        }
        rows.sort { $0.key < $1.key }
        let value = "\(activeAccountID ?? 0):" + rows.map(\.text).joined(separator: ";")
        trainingScheduleSigCache = (stateVersion, today, activeAccountID, value)
        return value
    }
    /// A5：餐次提醒重排签名——记录/删除餐食后取消或恢复对应提醒。
    var mealReminderSignature: String {
        let calendar = ClubDates.calendar
        let today = calendar.startOfDay(for: Date())
        let todayKey218 = ClubDates.key(today)
        if let cached = mealReminderSigCache,
           cached.version == stateVersion,
           cached.day == todayKey218,
           cached.accountID == activeAccountID {
            return cached.value
        }
        let startKey = ClubDates.key(calendar.date(byAdding: .day, value: -1, to: today) ?? today)
        let endKey = ClubDates.key(calendar.date(byAdding: .day, value: 7, to: today) ?? today)
        var rows: [(key: String, text: String)] = []
        for (key, log) in state.days where key >= startKey && key <= endKey {
            let diet = String(log.diet218?.total ?? 0) + (log.hasConfirmedTraining || !PlanCalendarDay.liveExercises(log).isEmpty ? "T" : "R")
            rows.append((key, key + diet + "/" + log.meals.map { $0.category }.sorted().joined(separator: ",")))
        }
        rows.sort { $0.key < $1.key }
        let latest = state.days.lazy.filter { $0.value.diet218?.plan != nil && $0.key <= todayKey218 }.max { $0.key < $1.key }
        let value = "\(activeAccountID ?? 0):" + (latest?.value.diet218?.plan?.revision.uuidString ?? "-") + rows.map(\.text).joined(separator: ";")
        mealReminderSigCache = (stateVersion, todayKey218, activeAccountID, value)
        return value
    }
    private var journalURL: URL { fileURL.appendingPathExtension("journal") }

    private var generation = UUID()
    private var localEditRevision = UUID()
    private var recordedGoalProfile: MemberProfile?
    private var recordedGoalNutrition: NutritionTarget?
    private var syncTask: Task<Void, Never>?
    private var domainRetryTask: Task<Void, Never>?
    private var mediaSyncTask: Task<Void, Never>?
    private var mediaSyncRunID: UUID?
    private var mediaSyncDeferredUntilUnlock = false
    private var mediaCleanupDeferredUntilUnlock = false
    private var widgetSnapshotTask: Task<Void, Never>?
    @Published private(set) var mediaSyncMessage: String?
    private var syncWaiters: [UUID: CheckedContinuation<Bool, Never>] = [:]
    private var syncInProgress = false
    private var needsAnotherSync = false
    /// BUILD181：连续自动重排计数。照片上传 / 网络抖动 / AI 任务变化可能让 needsAnotherSync
    /// 反复置位，导致状态在「正在同步 ↔ 等待同步」之间无限闪烁。最多自动重排若干轮，
    /// 外部事件（数据变更、手动同步、网络重新连通）触发时清零。
    private var autoResyncCount = 0
    /// BUILD181：网络恢复只在 satisfied 的上升沿触发同步，避免每次网络事件都重排。
    private var networkWasSatisfied = true
    private let networkMonitor = NWPathMonitor()
    private var mediaDirectory: URL {
        directory.appendingPathComponent("media-user-\(activeAccountID ?? 0)", isDirectory: true)
    }

    /// BUILD216：区分「设备锁屏导致的文件保护权限受限」与「真实文件损坏」。
    static func isFileProtectionLockedError(_ error: Error, protectedDataAvailable: Bool = UIApplication.shared.isProtectedDataAvailable) -> Bool {
        if !protectedDataAvailable { return true }
        var current: NSError? = error as NSError
        var hops = 0
        while let ns = current, hops < 6 {
            if ns.domain == NSCocoaErrorDomain && (ns.code == CocoaError.fileReadNoPermission.rawValue || ns.code == CocoaError.fileWriteNoPermission.rawValue) {
                return true
            }
            if ns.domain == NSPOSIXErrorDomain && (ns.code == Int(POSIXErrorCode.EPERM.rawValue) || ns.code == Int(POSIXErrorCode.EACCES.rawValue)) {
                return true
            }
            current = ns.userInfo[NSUnderlyingErrorKey] as? NSError
            hops += 1
        }
        return false
    }

    /// BUILD216：把存量 `.complete` 保护等级平滑升级为 `.completeUntilFirstUserAuthentication`，
    /// 与 Keychain 的 AfterFirstUnlock 对齐，杜绝后台唤醒（手表/推送/后台刷新）时被锁屏阻断读取。
    private func migrateCoreStorageProtectionIfNeeded() {
        let targets = [fileURL, journalURL, domainCommandFileURL]
        let fm = FileManager.default
        for url in targets where fm.fileExists(atPath: url.path) {
            if let current = (try? fm.attributesOfItem(atPath: url.path)[.protectionKey]) as? FileProtectionType,
               current == .complete {
                try? fm.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: url.path)
            }
        }
    }

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        directory = base.appendingPathComponent("BojiClub", isDirectory: true)
        fileURL = directory.appendingPathComponent("records-v1.json")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var folder = directory; var values = URLResourceValues(); values.isExcludedFromBackup = true; try folder.setResourceValues(values)
            try loadCurrentFile()
            migrateCoreStorageProtectionIfNeeded()
        } catch {
            canSave = false
            if Self.isFileProtectionLockedError(error) {
                awaitingProtectedDataUnlock = true
            } else {
                message = "本地记录读取失败，原文件已保留。\n\(AppErrorText.message(error))"
            }
        }
        protectedDataObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.protectedDataDidBecomeAvailableNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                _ = self?.retryLocalRecordsIfNeeded()
            }
        }
        networkMonitor.pathUpdateHandler = { [weak self] path in
            let satisfied = path.status == .satisfied
            Task { @MainActor [weak self] in
                guard let self else { return }
                let was = self.networkWasSatisfied
                self.networkWasSatisfied = satisfied
                // BUILD181：只在「断网 → 恢复」的上升沿触发同步；原来每次 satisfied 事件都会重排，
                // 与同步收尾的重排叠加，是「正在同步 ↔ 等待同步」来回闪烁的诱因之一。
                if satisfied && !was { self.scheduleSync(after: 0.5) }
            }
        }
        networkMonitor.start(queue: DispatchQueue(label: "com.bojiclub.sync.network"))
    }

    func activateAccount(_ id: Int, profile: MemberProfile? = nil) {
        if activeAccountID != id { WaterHealth218.shared.detach() }
        guard activeAccountID != id else { return }
        resetSync()
        activeAccountID = id
        BojiStrengthEnergy.activeOwner = id
        BodyWeightResolver.activate(accountID: id)
        BojiJournalDayLineOwner189.activeAccountID = id
        BojiPlanPackVault197.shared.activate(accountID: id)
        B180BodyInsightsStore.shared.reset()
        BojiRecordsRevealSession.shared.reset()
        fileURL = directory.appendingPathComponent("records-user-\(id)-v1.json")
        state = SavedState(); canSave = true; freshInstall = true; awaitingProtectedDataUnlock = false
        do {
            try loadCurrentFile()
            migrateCoreStorageProtectionIfNeeded()
        } catch {
            canSave = false; freshInstall = false
            if Self.isFileProtectionLockedError(error) {
                // BUILD216：设备锁屏后台唤醒时暂不可读，进入静默等待态，不误报「文件损坏」，也不向小组件/手表刷空数据。
                awaitingProtectedDataUnlock = true
                localRecovery = nil
                message = nil
                return
            }
            if localRecovery == nil { localRecovery = LocalRecoverySummary(readableEntries: 0, unreadableEntries: 1, snapshotReadable: false, detail: "本机文件暂时无法读取，可能是文件损坏或设备尚未解锁。原文件已保留，请解锁后重试或导出原文件。") }
            message = "这个账号的本地记录读取失败，原文件已保留。"
        }
        if freshInstall, let profile { state.profile = profile }
        ensureNutritionTarget()
        ensurePresetPlanPacks()
        loadDomainCommands()
        #if DEBUG
        if ProcessInfo.processInfo.environment["BOJI_UI_TEST_SEED"] == "1" { seedUITestState() }
        #endif
        do { try prepareMediaDirectory(); if canSave { cleanupUnreferencedMealPhotos() } } catch {
            if !Self.isFileProtectionLockedError(error) {
                message = "本机照片保护升级未完成，请解锁设备后重试。"
            }
        }
        if canSave { publishWidgetSnapshot() }
    }

    #if DEBUG
    /// UI 测试专用固定数据；只在 DEBUG 且显式启动参数下运行，不影响真实账号。
    private func seedUITestState() {
        let calendar = ClubDates.calendar
        let now = Date()
        let today = calendar.startOfDay(for: now)
        let weekStart = today
        var seeded = SavedState()
        seeded.profile = state.profile
        seeded.profile.gender = "男"
        seeded.profile.targetWeightKg = 65
        func key(_ offset: Int) -> String {
            ClubDates.key(calendar.date(byAdding: .day, value: offset, to: today) ?? today)
        }
        func exercise(_ name: String, _ library: String, sets: Int) -> Exercise {
            Exercise(name: name, muscle: "胸", sets: (0..<sets).map { _ in TrainingSet(weight: 20, reps: 10) }, libraryID: library)
        }
        var cycle = TrainingCycle(start: ClubDates.key(weekStart), plannedDates: [])
        cycle.endDate = cycle.end; cycle.sourceJobID = "ui-test"; cycle.explanationVersion = 1
        for dayKey in cycle.dates { seeded.days[dayKey, default: DayLog()].planCycle = cycle }
        let uiSession = UUID()
        var seededToday = DayLog()
        seededToday.exercises = [Exercise(name: "哑铃卧推", muscle: "胸",
            sets: (0..<3).map { _ in TrainingSet(weight: 20, reps: 10) },
            libraryID: "0025", workoutSessionID: uiSession)]
        seededToday.workoutSessions = [WorkoutSession(id: uiSession)]
        seededToday.activeWorkoutSessionID = uiSession
        if ProcessInfo.processInfo.environment["BOJI_PREVIEW_ACTIVE_WORKOUT"] == "1" {
            seededToday.workoutStartedAt = now.addingTimeInterval(-1200)
            seededToday.workoutSessions = [WorkoutSession(id: uiSession, startedAt: seededToday.workoutStartedAt)]
        }
        if ProcessInfo.processInfo.environment["BOJI_PREVIEW_COMPLETED_TODAY"] == "1" {
            seededToday.exercises[0].sets = seededToday.exercises[0].sets.map { set in
                var done = set
                done.completed = true
                done.actualEntered = true
                return done
            }
            seededToday.workoutStartedAt = now.addingTimeInterval(-3600)
            seededToday.workoutEndedAt = now.addingTimeInterval(-1800)
            seededToday.workoutSavedAt = now.addingTimeInterval(-1800)
            seededToday.workoutSessions = [WorkoutSession(id: uiSession, startedAt: seededToday.workoutStartedAt, endedAt: seededToday.workoutEndedAt, savedAt: seededToday.workoutSavedAt)]
        }
        seeded.days[key(0)] = seededToday
        seeded.days[key(1), default: DayLog()].exercises = [exercise("杠铃深蹲", "0043", sets: 3)]
        seeded.days[key(3), default: DayLog()].exercises = [exercise("坐姿划船", "0027", sets: 3)]
        cycle.plannedDates = [key(0), key(1), key(3)].filter { cycle.dates.contains($0) }
        for dayKey in cycle.dates { seeded.days[dayKey, default: DayLog()].planCycle = cycle }
        let session = UUID()
        var yesterday = DayLog()
        yesterday.exercises = [Exercise(name: "哑铃卧推", muscle: "胸",
            sets: [TrainingSet(weight: 20, reps: 10, completed: true), TrainingSet(weight: 20, reps: 10, completed: true)],
            libraryID: "0025", workoutSessionID: session)]
        yesterday.workoutEndedAt = now.addingTimeInterval(-86000)
        yesterday.workoutSavedAt = now.addingTimeInterval(-86000)
        yesterday.activeWorkoutSessionID = session
        yesterday.workoutSessions = [WorkoutSession(id: session, startedAt: now.addingTimeInterval(-90000),
            endedAt: now.addingTimeInterval(-86000), savedAt: now.addingTimeInterval(-86000))]
        seeded.days[key(-1)] = yesterday
        for (offset, kg) in [(-1, 70.0), (-4, 70.4), (-8, 70.8), (-12, 71.1)] {
            seeded.days[key(offset), default: DayLog()].bodyWeight = BodyWeightEntry(kilograms: kg, updatedAt: now)
        }
        if ProcessInfo.processInfo.environment["BOJI_AUDIT_SCREEN"] != nil || ProcessInfo.processInfo.environment["BOJI_UI_TEST_SEED_MEALS"] == "1" {
            seeded.days[key(-1), default: DayLog()].weeklyReview = BojiAuditFixtures.review(date: today.addingTimeInterval(-86400))
            seeded.days[key(0), default: DayLog()].meals = [
                Meal(name: "燕麦、鸡蛋与无糖酸奶", category: "早餐", calories: 420, protein: 26, carbs: 48, fat: 14),
                Meal(name: "香煎鸡胸肉配杂粮饭与当季蔬菜，少油烹饪", category: "午餐", calories: 650, protein: 45, carbs: 72, fat: 19),
                Meal(name: "清蒸鱼与时蔬", category: "晚餐", calories: 480, protein: 36, carbs: 42, fat: 18)
            ]
        }
        state = seeded
        _ = persist(changedDates: Array(seeded.days.keys))
    }
    #endif

    func deactivateAccount() {
        WaterHealth218.shared.detach()
        resetSync()
        accountService = nil; aiService = nil; activeAccountID = nil
        BojiStrengthEnergy.activeOwner = nil
        BodyWeightResolver.activate(accountID: nil)
        BojiJournalDayLineOwner189.activeAccountID = nil
        BojiPlanPackVault197.shared.activate(accountID: nil)
        B180BodyInsightsStore.shared.reset()
        BojiRecordsRevealSession.shared.reset()
        fileURL = directory.appendingPathComponent("records-v1.json")
        state = SavedState(); canSave = true
        pendingDomainCommands = []; confirmedFinishSessions = []
        // v28: Flush widget snapshot synchronously on logout so sensitive data disappears immediately.
        widgetSnapshotTask?.cancel()
        widgetSnapshotTask = nil
        photoCleanupTask?.cancel()
        photoCleanupTask = nil
        clearWidgetSnapshotImmediately()
        TrainingActivityService.shared.end()
    }

    @discardableResult
    func eraseAccountData(_ id: Int) -> Bool {
        AccountDiagnostics130.erase(owner: id)
        WaterHealth218.shared.erase(id)
        UserDefaults.standard.removeObject(forKey: "boji.sense.watch.processedEventIDs.\(id)")
        UserDefaults.standard.removeObject(forKey: "boji.health.energyWritten.\(id)")
        UserDefaults.standard.removeObject(forKey: "boji.bodyWeight.ignored.\(id)")
        guard WeeklyPlanDraftStore130.erase(owner: id) else { return false }
        MutationReceipts130.pending[id] = nil
        ClubRestStorage.erase(owner: id)
        if activeAccountID == id { resetSync() }
        let records = directory.appendingPathComponent("records-user-\(id)-v1.json")
        let media = directory.appendingPathComponent("media-user-\(id)", isDirectory: true)
        do {
            let planBackup = records.appendingPathExtension("before-text-limit")
            if FileManager.default.fileExists(atPath: planBackup.path) { try FileManager.default.removeItem(at: planBackup) }
            let conflicts = records.appendingPathExtension("conflict")
            if FileManager.default.fileExists(atPath: conflicts.path) { try FileManager.default.removeItem(at: conflicts) }
            let mealDrafts = directory.appendingPathComponent("meal-drafts-user-\(id)", isDirectory: true)
            if FileManager.default.fileExists(atPath: mealDrafts.path) { try FileManager.default.removeItem(at: mealDrafts) }
            let manualPlans = directory.appendingPathComponent("manual-plans-user-\(id)", isDirectory: true)
            if FileManager.default.fileExists(atPath: manualPlans.path) { try FileManager.default.removeItem(at: manualPlans) }
            let exports = directory.appendingPathComponent("exports-user-\(id)")
            if FileManager.default.fileExists(atPath: exports.path) { try FileManager.default.removeItem(at: exports) }
            for item in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) where item.lastPathComponent.hasPrefix("recovery-\(id)-") || item.lastPathComponent.hasPrefix(records.lastPathComponent + ".journal.interrupted-") {
                try FileManager.default.removeItem(at: item)
            }
            let marker = records.appendingPathExtension("recovery-pending")
            if FileManager.default.fileExists(atPath: marker.path) { try FileManager.default.removeItem(at: marker) }
            let journal = records.appendingPathExtension("journal")
            if FileManager.default.fileExists(atPath: journal.path) { try FileManager.default.removeItem(at: journal) }
            if FileManager.default.fileExists(atPath: records.path) { try FileManager.default.removeItem(at: records) }
            let domainCommands = directory.appendingPathComponent("domain-commands-user-\(id)-v1.json")
            if FileManager.default.fileExists(atPath: domainCommands.path) { try FileManager.default.removeItem(at: domainCommands) }
            if FileManager.default.fileExists(atPath: media.path) { try FileManager.default.removeItem(at: media) }
        } catch { return false }
        if activeAccountID == id {
            state = SavedState()
            cloudBase = nil
            freshInstall = true
        }
        return true
    }

    private func resetSync() {
        trainingInterfacePresented = false
        clubAIInterfacePresented = false
        recordedGoalProfile = nil; recordedGoalNutrition = nil
        generation = UUID(); snapshotWriteGeneration = UUID(); localEditRevision = UUID()
        syncTask?.cancel(); syncTask = nil
        domainRetryTask?.cancel(); domainRetryTask = nil
        mediaSyncTask?.cancel(); mediaSyncTask = nil; mediaSyncRunID = nil; mediaRetryTask?.cancel(); mediaRetryTask = nil; mediaSyncMessage = nil
        mediaSyncDeferredUntilUnlock = false; mediaCleanupDeferredUntilUnlock = false
        syncInProgress = false; needsAnotherSync = false
        finishSyncWaiters(completed: false)
        conflictNotice = nil; exportedMonth = nil; localRecovery = nil; awaitingProtectedDataUnlock = false; recoveryCandidate = nil; photoSyncIssues = []; photoRetryDates = [:]; photoSilentRetries = [:]; exportNotice = nil; mediaCleanupNotice = nil
        cloudBase = nil; cloudRevision = nil; cloudPartitionCache = CloudPartitionCache(); dirty = true; journalSequence = 0; acknowledgedAIChange = nil; photosNeedDownload = true; syncStatus = .idle
    }

    func seedProfile(_ profile: MemberProfile) {
        // Never overwrite unsent edits with the account endpoint's older profile.
        if freshInstall && !dirty {
            state.profile = profile
            state.nutritionTarget = NutritionTarget.estimate(profile)
            do { try persistLocalOnly() } catch { message = "资料和营养目标尚未保存在本机，请稍后重试。" }
        }
    }

    /// Project server-confirmed facts into the local compatibility profile.
    /// Missing fields stay at their legacy defaults in storage but are marked
    /// unknown, so AI/rules/nutrition never treat those defaults as facts.
    func applyV2ProfileFacts(_ facts: [String: JSONValue], meta: [String: ProfileFactMeta]) {
        var profile = state.profile
        func string(_ key: String) -> String? { facts[key]?.string }
        func number(_ key: String) -> Double? { facts[key]?.numberValue }
        func int(_ key: String) -> Int? { number(key).map { Int($0) } }
        if let value = string("nickname") { profile.nickname = value }
        profile.equipmentOther = string("equipment_other")
        if case .array(let rows)? = facts["home_training_days"] { profile.homeTrainingDays = rows.compactMap(\.intValue) } else { profile.homeTrainingDays = nil }
        if let value = string("age_group") { profile.ageGroup = value }
        if let value = facts["equipment_exclusions"],case .array(let rows)=value { profile.equipmentExclusions=rows.compactMap(\.string) }
        if let value = string("goal") { profile.goal = value }
        if let value = string("experience") { profile.experience = value }
        if let value = string("venue") { profile.venue = value }
        if let value = string("focus") { profile.focus = value }
        profile.limitations = string("limitations")
        profile.nutritionContext = string("nutritionContext") ?? string("nutrition_context")
        profile.dailyActivity = string("dailyActivity") ?? string("daily_activity")
        if let value = facts["equipment"], case .array(let rows) = value {
            profile.equipment = rows.compactMap(\.string).joined(separator: "、")
        }
        if let value = int("days_per_week") { profile.daysPerWeek = value }
        if let value = int("session_minutes") { profile.sessionMinutes = value }
        if let value = int("age_years") { profile.age = value }
        if let value = number("height_cm") { profile.height = value }
        if let value = number("profile_weight_kg") { profile.weight = value }
        profile.targetWeightKg = number("target_weight_kg")
        let sex = string("sex_for_nutrition")
        profile.gender = sex.flatMap { ["男", "女"].contains($0) ? $0 : nil }
        if let value = facts["training_days"], case .array(let rows) = value {
            profile.trainingDays = rows.compactMap { $0.numberValue.map(Int.init) }
        }
        profile.factState = meta
        if profile != state.profile {
            guard saveProfile(profile) else { return }
        } else { ensureNutritionTarget() }
        do { try persistLocalOnly() } catch { message = "资料已从服务端核对，但本机保存失败；请稍后重试。" }
        scheduleCloudSync()
    }

    private func ensureNutritionTarget() {
        if state.nutritionTarget?.isCustomOverride == true { return }
        // BUILD170：用户采纳过的 AI 热量调整不因算法版本升级被覆盖。
        if state.nutritionTarget?.strategy?.hasPrefix("AI 建议") == true { return }
        let estimate = NutritionTarget.estimate(state.profile)
        guard state.nutritionTarget == nil || state.nutritionTarget?.calculationVersion != estimate.calculationVersion
            || state.nutritionTarget?.generalGuidanceOnly != estimate.generalGuidanceOnly else { return }
        state.nutritionTarget = NutritionTarget.estimate(state.profile)
        do { try persistLocalOnly() } catch { message = "营养参考暂未保存在本机，原记录保留，请稍后重试。" }
    }

    func beginCloudSync(account: AccountService, ai: AIService) {
        guard memberCloudSyncAllowed, activeAccountID != nil else { return }
        accountService = account; aiService = ai
        if freshInstall { cloudBase = snapshot(); freshInstall = false }
        scheduleSync(after: 0)
    }

    func scheduleCloudSync() { guard memberCloudSyncAllowed else { return }; scheduleSync(after: 1.2) }

    private func finishSyncWaiters(completed: Bool) {
        let waiting = Array(syncWaiters.values)
        syncWaiters.removeAll()
        for continuation in waiting { continuation.resume(returning: completed) }
    }

    private func waitForCurrentSync(timeoutSeconds: UInt64 = 15) async -> Bool {
        guard syncInProgress else { return true }
        let id = UUID()
        let deadline = Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds: timeoutSeconds * 1_000_000_000) } catch { return }
            self?.syncWaiters.removeValue(forKey: id)?.resume(returning: false)
        }
        defer { deadline.cancel() }
        return await withTaskCancellationHandler(operation: {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled, syncInProgress else { continuation.resume(returning: !Task.isCancelled); return }
                syncWaiters[id] = continuation
            }
        }, onCancel: { [weak self] in
            Task { @MainActor in self?.syncWaiters.removeValue(forKey: id)?.resume(returning: false) }
        })
    }

    /// BUILD219：打开计划编辑页时的短等待同步。最多等 `timeoutSeconds` 秒；正常网络 0.2s 返回，4G 弱网到点立刻放行用本机数据开页，同步在后台继续完成。
    func syncBrieflyForPlanOpen(timeoutSeconds: UInt64 = 3) async {
        guard memberCloudSyncAllowed, canSave, let account = accountService,
              let userID = activeAccountID, account.user?.id == userID else { return }
        if !syncInProgress {
            Task { @MainActor [weak self] in await self?.syncNow() }
            await Task.yield()
        }
        _ = await waitForCurrentSync(timeoutSeconds: timeoutSeconds)
    }

    func syncForPlanAdoption(ownerID: Int) async -> Bool {
        guard canSave else { message = "本机记录尚不能保存，请先完成记录修复，原安排已保留。"; return false }
        guard accountService?.user?.id == ownerID else { message = "登录状态已变化，请重新登录后确认调整。"; return false }
        let ticket = generation
        for _ in 0..<2 {
            guard generation == ticket, activeAccountID == ownerID, accountService?.user?.id == ownerID, !Task.isCancelled else { return false }
            if !syncInProgress {
                Task { @MainActor [weak self] in await self?.syncNow() }
                await Task.yield()
            }
            if syncInProgress {
                guard await waitForCurrentSync(timeoutSeconds: 12) else {
                    guard generation == ticket, activeAccountID == ownerID, accountService?.user?.id == ownerID, !Task.isCancelled else { return false }
                    message = "当前网络同步超时，请检查网络后重试；原安排已保留。"; return false
                }
            }
            guard generation == ticket, activeAccountID == ownerID, accountService?.user?.id == ownerID, !Task.isCancelled else { return false }
            switch syncStatus {
            case .synced: return true
            case .pending: continue // Edits made during the upload need their own acknowledgment.
            case .failed(let reason): message = "同步未完成：\(reason)。原安排已保留。"
            case .waitingService: message = "服务暂忙，正在等待同步。请稍后确认调整，原安排已保留。"
            case .waiting: message = "同步暂时中断，请检查网络后重试，原安排已保留。"
            default: message = "记录尚未同步完成，请稍后确认调整，原安排已保留。"
            }
            return false
        }
        message = "记录仍在更新，请等同步完成后再确认调整；原安排已保留。"
        return false
    }

    private func mergeCloudSnapshot(_ remote: CloudState, base: CloudState?, ticket: UUID, userID: Int) async throws -> CloudMergeComputation {
        for _ in 0..<4 {
            let revision = localEditRevision, jobsRevision = aiService?.cloudChangeID
            let input = CloudMergeWork(local: snapshot(includeLocalPhotos: true), remote: remote, base: base)
            let result = try await CloudBackgroundWork.merge(input)
            try checkContext(ticket, userID)
            if revision == localEditRevision && jobsRevision == aiService?.cloudChangeID { return result }
        }
        throw CloudSyncError.busy("记录仍在更新，稍后继续同步。")
    }
    private func cloudMatches(_ remote: CloudState, ticket: UUID, userID: Int) async throws -> Bool {
        let revision = localEditRevision, jobsRevision = aiService?.cloudChangeID
        let same = try await CloudBackgroundWork.same(.init(left: snapshot(), right: remote))
        try checkContext(ticket, userID)
        return same && revision == localEditRevision && jobsRevision == aiService?.cloudChangeID
    }

    func syncNow() async {
        guard memberCloudSyncAllowed else { return }
        guard !syncInProgress else { needsAnotherSync = true; _ = await waitForCurrentSync(); return }
        guard canSave, let account = accountService, let userID = activeAccountID,
              account.user?.id == userID else { return }
        let ticket = generation
        syncInProgress = true; needsAnotherSync = false; syncStatus = .syncing
        var retryDelay = 2.0
        pruneResolvedPhotoIssues()
        defer {
            if generation == ticket {
                syncInProgress = false
                finishSyncWaiters(completed: true)
                // BUILD181：给自动重排设上限。原来只要 needsAnotherSync 被置位就无限重排，
                // 配合 scheduleMediaSync 的照片回路，形成每 1.2 秒一次的状态闪烁。
                // 连续多轮都还有改动时停下，等下次真实的本机改动/用户操作再触发。
                if needsAnotherSync {
                    if autoResyncCount < 3 {
                        autoResyncCount += 1
                        scheduleSync(after: retryDelay)
                    } else {
                        needsAnotherSync = false
                    }
                }
            }
        }
        do {
            guard aiService?.canSyncJobs != false else { throw CloudSyncError.message("任务文件尚未恢复，云同步已暂停，避免覆盖已保存的分析。原文件和云端报告保留。") }
            // Phase 1: 域命令先于权威读取冲刷，命令造成的 revision 变化随本次读取合并回本机。
            await flushDomainCommands(ticket: ticket, userID: userID)
            try checkContext(ticket, userID)
            let hasBlockedCommands = pendingDomainCommands.contains { $0.owner == userID && $0.blocked == true }
            // 退避中的命令不算「待处理」：它们由 domainRetryTask 到点唤醒，不该让本轮同步空转。
            let hasWaitingCommands = pendingDomainCommands.contains { $0.owner == userID && $0.blocked != true }
            let nowForCommands = Date()
            for _ in 0..<3 {
                let known = cloudBase?.recordIntegrityVersion == 1 ? cloudRevision : nil
                let response = try await CloudPartitionClient.read(account: account, userID: userID, knownRevision: known, cache: cloudPartitionCache)
                try checkContext(ticket, userID)
                if response.statusCode == 409 { continue }
                guard response.statusCode == 200 else { throw cloudError(response.http) }
                guard let envelope = response.envelope else { throw CloudSyncError.message("云端分批读取尚未确认，请重试。") }
                let remoteSnapshot = envelope.unchanged == true ? cloudBase : envelope.state
                if envelope.unchanged == true, !dirty, acknowledgedAIChange == aiService?.cloudChangeID {
                    // BUILD178：本机记录和云端一致时，排队中的单独提交命令（训练开始/结束、记组、体重、餐食）
                    // 的数据已经包含在云端记录里。原来只要还有一条在退避（最长 10 分钟），状态就一直「等待同步」。
                    if hasBlockedCommands || hasWaitingCommands { settleDomainCommands(owner: userID) }
                    needsAnotherSync = false; autoResyncCount = 0; syncStatus = .synced(Date())
                    scheduleMediaSync(account, userID: userID, ticket: ticket); return
                }
                if let remote = envelope.state {
                    photosNeedDownload = true
                    let localBeforeMerge = snapshot()
                    let computation = try await mergeCloudSnapshot(remote, base: cloudBase, ticket: ticket, userID: userID)
                    if let backup = computation.conflictBackup {
                        let conflictURL = fileURL.appendingPathExtension("conflict")
                        try await Task.detached(priority: .utility) {
                            try backup.write(to: conflictURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                        }.value
                        try checkContext(ticket, userID)
                        conflictNotice = "其他设备同时修改了 \(computation.conflicts) 处记录，合并时保留了本机修改。另一份记录已保存在本机，可在“导出与备份”中导出核对。"
                    }
                    let merged = computation.state
                    let mergeUnchanged = (try? await CloudBackgroundWork.same(.init(left: localBeforeMerge, right: merged))) ?? false
                    try checkContext(ticket, userID)
                    if !mergeUnchanged {
                        applyCloudRecordsKeepingLocalHealth(merged)
                        ensureNutritionTarget()
                        if let ai = aiService, !ai.replaceCloudJobs(merged.aiJobs ?? []) { throw CloudSyncError.message("分析记录未能在本机保存，已暂停上传；云端原报告保留。") }
                        aiService?.pruneArchivedJobs(Set(merged.deletedAIJobIDs ?? []))
                        aiService?.invalidateDomainQueries()
                    }
                    cloudBase = remote
                }
                // BUILD219：被拒的命令先交给下方分批上传兜底；只有本轮没能清掉待同步队列时才提示 conflictNotice，
                // 避免全量提交明明 200 成功、待同步队列已清空，界面却永久残留旧报错。
                // 只把「已经到点」的命令当作需要立刻再同步，退避中的交给 domainRetryTask。
                if pendingDomainCommands.contains(where: {
                    $0.owner == userID && $0.blocked != true && ($0.nextAttemptAt ?? .distantPast) <= nowForCommands
                }) {
                    cloudBase = remoteSnapshot; cloudRevision = envelope.revision
                    try await checkpoint(ticket: ticket, userID: userID)
                    needsAnotherSync = true; syncStatus = .pending; return
                }
                let sent = snapshot()
                // BUILD181：记录写入开始前的本地编辑版本。写入被云端接受后，用它判断期间是否
                // 又有新的本机改动；这比逐字节比较 snapshot() 与服务端 canonical 可靠得多，
                // 因为服务端会规范化 state（键排序 / 默认值），逐字节比较会恒不相等，
                // 使 dirty 永远为 true，进而触发无限重同步与「正在同步↔等待同步」闪烁。
                let revisionBeforeWrite = localEditRevision
                let jobsBeforeWrite = aiService?.cloudChangeID
                let unchanged: Bool
                if let remoteSnapshot {
                    unchanged = try await CloudBackgroundWork.same(.init(left: sent, right: remoteSnapshot))
                    try checkContext(ticket, userID)
                } else { unchanged = false }
                var acceptedRevision = envelope.revision
                var acceptedState = remoteSnapshot ?? sent
                if !unchanged {
                    let result = try await CloudPartitionClient.write(account: account, userID: userID, baseRevision: envelope.revision, state: sent, base: remoteSnapshot, cache: cloudPartitionCache)
                    try checkContext(ticket, userID)
                    if result.statusCode == 409 { continue }
                    guard result.statusCode == 200 else { throw cloudError(result.http) }
                    guard let acknowledgment = result.envelope else { throw CloudSyncError.message("云端保存结果尚未确认，请重试；本机原记录保留。") }
                    guard let canonical = acknowledgment.state else { throw CloudSyncError.message("云端保存状态尚未确认，请重试同步；本机记录仍保留。") }
                    guard sent.days.allSatisfy({ key, day in
                        guard let expected = day.diet218 else { return true }
                        guard let got = canonical.days[key]?.diet218 else { return false }
                        return DietDay218.merged([expected, got], key: key) == DietDay218.merged([got], key: key)
                    }) else {
                        throw CloudSyncError.message("云端尚未确认饮水或进食计划。本机已保留记录，请稍后重试。")
                    }
                    acceptedRevision = acknowledgment.revision
                    // BUILD219 增量同步根治：当写入期间无新编辑且集合数量一致时，我们不把服务端规范化对象回写覆盖 self.state，
                    // 此时 cloudBase 必须同步记住本次实际提交的 sent（而非格式有细微差异的 canonical），
                    // 否则下一轮增量比对会把全部未改动的 28 天计划日判成「有差异」从而重复上传 240KB。
                    let cleanDuringWrite = revisionBeforeWrite == localEditRevision && jobsBeforeWrite == aiService?.cloudChangeID
                    let sameCollectionCounts = canonical.days.count == sent.days.count
                        && (canonical.aiJobs?.count ?? 0) == (sent.aiJobs?.count ?? 0)
                        && (canonical.deletedMediaIDs?.count ?? 0) == (sent.deletedMediaIDs?.count ?? 0)
                    if !cleanDuringWrite || !sameCollectionCounts {
                        let updatedComputation = try await mergeCloudSnapshot(canonical, base: sent, ticket: ticket, userID: userID)
                        let updated = updatedComputation.state
                        applyCloudRecordsKeepingLocalHealth(updated)
                        ensureNutritionTarget()
                        if let ai = aiService, !ai.replaceCloudJobs(updated.aiJobs ?? []) { throw CloudSyncError.message("云端已接收记录，本机分析缓存未保存成功，将在恢复后继续同步。") }
                        aiService?.pruneArchivedJobs(Set(updated.deletedAIJobIDs ?? []))
                        acceptedState = canonical
                    } else {
                        acceptedState = sent
                    }
                }
                // Server normalization and edits made during the upload must both survive.
                cloudBase = acceptedState; cloudRevision = acceptedRevision
                // BUILD181：改为用「写入期间本地是否又有编辑」判定收敛，而不再逐字节比较
                // snapshot() 与服务端规范化后的 canonical。后者因服务端键排序/默认值规范化
                // 恒不相等，使 dirty 永远为 true、状态无限闪烁。写入已被云端 200 接受，
                // 期间本地版本没变就代表这一轮真正同步完成。
                let cleanWrite = revisionBeforeWrite == localEditRevision && jobsBeforeWrite == aiService?.cloudChangeID
                dirty = !cleanWrite
                // BUILD178：整份记录已被云端接收，排队命令的数据随之上传，不再单独重放。
                if cleanWrite {
                    settleDomainCommands(owner: userID)
                } else if pendingDomainCommands.contains(where: { $0.owner == userID && $0.blocked == true }) {
                    conflictNotice = Self.blockedCommandConflictNotice
                }
                acknowledgedAIChange = aiService?.cloudChangeID
                try await checkpoint(ticket: ticket, userID: userID)
                try checkContext(ticket, userID)
                if !cleanWrite { needsAnotherSync = true }
                cleanupDeletedPhotos()
                aiService?.invalidateDomainQueries(refresh: true)
                if cleanWrite { autoResyncCount = 0 }
                let stillPending = pendingDomainCommands.contains { $0.owner == userID && $0.blocked != true && ($0.nextAttemptAt ?? .distantPast) <= Date() }
                syncStatus = (needsAnotherSync || stillPending) ? .pending : .synced(Date())
                scheduleMediaSync(account, userID: userID, ticket: ticket)
                return
            }
            throw CloudSyncError.message("其他设备正在更新，请稍后再同步。")
        } catch CloudSyncError.busy(_) {
            if generation == ticket { syncStatus = .waitingService; retryDelay = 5; needsAnotherSync = true }
        } catch is CancellationError {
            if generation == ticket { syncStatus = .waiting }
        } catch let error as URLError {
            if generation == ticket {
                syncStatus = [.notConnectedToInternet, .networkConnectionLost, .timedOut].contains(error.code)
                    ? .waiting : .failed(AppErrorText.message(error))
            }
        } catch {
            if generation == ticket { syncStatus = .failed(AppErrorText.message(error)) }
        }
    }

    func weeklyTemplate130(planID: String) -> ManualPlanTemplate? {
        syncedPlanTemplates().first { $0.draft.operationID == planID && $0.recurrence130 != nil }
    }
    @discardableResult func setWeeklyRepeat130(templateID: UUID, enabled: Bool) -> Bool {
        guard let index = state.planTemplates?.firstIndex(where: { $0.id == templateID }), state.planTemplates?[index].recurrence130 != nil else { return false }
        let previous = state
        state.planTemplates?[index].recurrence130?.enabled = enabled
        state.planTemplates?[index].updatedAt = Date()
        guard persist(changedDates: []) else { state = previous; return false }
        if enabled { extendWeeklyPlans130() }
        return true
    }
    @discardableResult func saveWeeklyPlan130(draft: ManualPlanDraft, weekdays: [ManualPlanDay], repeats: Bool, baseline: [String: DayLog], replacing: UUID?) -> Bool {
        guard canSave, editingAccountID != nil, weekdays.count == 7, draft.validation() == nil, let start = ClubDates.date(fromKey: draft.start),
              baseline.allSatisfy({ PlanAdoptionRules.sameTraining(state.days[$0.key] ?? DayLog(), $0.value) }),
              weekdays.flatMap(\.movements).compactMap(\.customID).allSatisfy({ id in customExercises.contains { $0.id == id } }) else { message = "安排或动作已变化，请重新查看后保存。"; return false }
        let previous = state
        do {
            let result = try draft.result()
            for offset in 0..<28 {
                guard let key = draft.dateKey(offset: offset), let date = ClubDates.date(fromKey: key) else { continue }
                let old = state.days[key] ?? DayLog()
                if PlanAdoptionRules.isProtected(old) { continue }
                var day = old
                state.deletedExerciseIDs = Array(Set((state.deletedExerciseIDs ?? []) + old.exercises.map { $0.id.uuidString })).sorted()
                day.exercises = weeklyExercises130(weekdays[WeeklyPlanRules130.index(date)], date: key, planID: draft.operationID)
                day.trainingClearedAt = nil
                day.plannedMoveDestination = nil; day.movedFromDate = nil
                let weekStart = ClubDates.calendar.date(byAdding: .day, value: (offset / 7) * 7, to: start) ?? start
                let planned = (0..<7).compactMap { n -> String? in
                    guard let d = ClubDates.calendar.date(byAdding: .day, value: n, to: weekStart), !weekdays[WeeklyPlanRules130.index(d)].movements.isEmpty else { return nil }; return ClubDates.key(d)
                }
                day.planCycle = TrainingCycle(start: ClubDates.key(weekStart), plannedDates: planned, sourceJobID: draft.operationID, explanationVersion: 1)
                if day.workoutSessions?.isEmpty == false {
                    WorkoutSessions.synchronize(&day)
                }
                state.days[key] = day
            }
            if let replacing, let index = state.planTemplates?.firstIndex(where: { $0.id == replacing }) { state.planTemplates?[index].recurrence130?.enabled = false; state.planTemplates?[index].updatedAt = Date() }
            var template = ManualPlanTemplate(id: draft.id, createdAt: Date(), draft: draft)
            template.recurrence130 = WeeklyRecurrence130(enabled: repeats, start: draft.start, days: weekdays); template.updatedAt = Date()
            state.planTemplates = (state.planTemplates ?? []).filter { $0.id != template.id } + [template]
            state.appliedAIJobs = Array(Set((state.appliedAIJobs ?? []) + [draft.operationID]))
            recordPlanHistory(operationID: draft.operationID, result: result, start: start, previous: previous, scope: baseline.keys.sorted(), source: "manual")
            guard persist(changedDates: baseline.keys.sorted()) else { state = previous; return false }
            return true
        } catch { state = previous; message = AppErrorText.message(error); return false }
    }
    /// BUILD196 #6：按天排好的计划（练几休几、分化循环）。schedule[offset] = 从开始日起第 offset 天练什么（空 = 休息）。
    /// 和 saveWeeklyPlan130 同一套写法：稳定 ID、跳过已开始 / 已完成的日子、写计划历史；只是不按星期，而按天展开（最多 12 周）。
    @discardableResult func saveSchedulePlan196(title: String, start: Date, schedule: [ManualPlanDay], patternLabel: String, baseline: [String: DayLog]) -> Bool {
        let movements = schedule.flatMap(\.movements)
        guard canSave, editingAccountID != nil, !schedule.isEmpty, schedule.count <= 84,
              schedule.contains(where: { !$0.movements.isEmpty }),
              ClubDates.key(start) >= ClubDates.key(Date()),
              movements.allSatisfy(\.valid), schedule.allSatisfy({ $0.movements.count <= 30 }),
              baseline.allSatisfy({ PlanAdoptionRules.sameTraining(state.days[$0.key] ?? DayLog(), $0.value) }),
              movements.compactMap(\.customID).allSatisfy({ id in customExercises.contains { $0.id == id } }) else {
            message = "安排或动作已变化，请重新查看后保存。"; return false
        }
        var draft = ManualPlanDraft()
        draft.title = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80)).isEmpty ? "我的训练计划" : String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        draft.start = ClubDates.key(start)
        draft.duration = 28
        draft.planPatternLabel = patternLabel
        for offset in 0..<min(28, schedule.count) { draft.days[offset] = schedule[offset] }
        if !draft.activeDays.contains(where: { !$0.movements.isEmpty }) {
            // 头 4 周没有训练日（极少见）：把第一个训练日放进草稿，计划历史才有内容。
            if let first = schedule.first(where: { !$0.movements.isEmpty }) { draft.days[0] = first }
        }
        let previous = state
        do {
            let result = try draft.result()
            let cal = ClubDates.calendar
            for (offset, planDay) in schedule.enumerated() {
                guard let date = cal.date(byAdding: .day, value: offset, to: start) else { continue }
                let key = ClubDates.key(date)
                let old = state.days[key] ?? DayLog()
                if PlanAdoptionRules.isProtected(old) { continue }
                var day = old
                state.deletedExerciseIDs = Array(Set((state.deletedExerciseIDs ?? []) + old.exercises.map { $0.id.uuidString })).sorted()
                day.exercises = weeklyExercises130(planDay, date: key, planID: draft.operationID)
                day.trainingClearedAt = nil
                day.plannedMoveDestination = nil; day.movedFromDate = nil
                let weekOffset = (offset / 7) * 7
                let weekStart = cal.date(byAdding: .day, value: weekOffset, to: start) ?? start
                let planned = (0..<7).compactMap { n -> String? in
                    let o = weekOffset + n
                    guard o < schedule.count, !schedule[o].movements.isEmpty, let d = cal.date(byAdding: .day, value: o, to: start) else { return nil }
                    return ClubDates.key(d)
                }
                day.planCycle = TrainingCycle(start: ClubDates.key(weekStart), plannedDates: planned, sourceJobID: draft.operationID, explanationVersion: 1)
                if day.workoutSessions?.isEmpty == false {
                    WorkoutSessions.synchronize(&day)
                }
                state.days[key] = day
            }
            var template = ManualPlanTemplate(id: draft.id, createdAt: Date(), draft: draft)
            template.updatedAt = Date()
            state.planTemplates = (state.planTemplates ?? []).filter { $0.id != template.id } + [template]
            state.appliedAIJobs = Array(Set((state.appliedAIJobs ?? []) + [draft.operationID]))
            recordPlanHistory(operationID: draft.operationID, result: result, start: start, previous: previous, scope: baseline.keys.sorted(), source: "manual")
            guard persist(changedDates: baseline.keys.sorted()) else { state = previous; return false }
            return true
        } catch { state = previous; message = AppErrorText.message(error); return false }
    }

    private func weeklyExercises130(_ day: ManualPlanDay, date: String, planID: String) -> [Exercise] {
        day.movements.enumerated().map { index, movement in
            let key = "\(planID)/\(date)/\(index)"
            return Exercise(id: stableID(key), name: movement.name, muscle: movement.muscle, sets: movement.effectiveSets.enumerated().map { i, target in
                TrainingSet(id: stableID("\(key)/\(i)"), weight: target.weight ?? 0, reps: target.reps, durationSeconds: target.durationSeconds)
            }, libraryID: movement.libraryID, planID: planID, libraryQuery: movement.query, customExerciseID: movement.customID, customUnit: movement.customID == nil ? nil : movement.unit, restSeconds: movement.restSeconds,
            // BUILD196-fix 问题6(a)：计划展开成的动作显式标 origin=.plan，和临时/训练包动作区分开。
            origin: .plan)
        }
    }
    /// Bounded rolling materialization; stable IDs converge across devices.
    func extendWeeklyPlans130(now: Date = Date()) {
        guard canSave, editingAccountID != nil else { return }
        let previous = state; var changed: [String] = []
        let deleted = Set((state.deletedExerciseIDs ?? []).map { $0.lowercased() })
        for template in syncedPlanTemplates() {
            guard let rule = template.recurrence130, rule.enabled, rule.valid, !planIsEnded(template.draft.operationID) else { continue }
            let pid = template.draft.operationID
            for offset in 0..<28 {
                guard let date = ClubDates.calendar.date(byAdding: .day, value: offset, to: ClubDates.calendar.startOfDay(for: now)) else { continue }
                let key = ClubDates.key(date); if key < rule.start { continue }
                var day = state.days[key] ?? DayLog()
                guard day.trainingClearedAt == nil, !PlanAdoptionRules.isProtected(day), day.exercises.isEmpty, day.planCycle == nil, day.plannedMoveDestination == nil, day.movedFromDate == nil else { continue }
                let exercises = weeklyExercises130(rule.days[WeeklyPlanRules130.index(date)], date: key, planID: pid)
                if exercises.contains(where: { deleted.contains($0.id.uuidString.lowercased()) }) { continue }
                day.exercises = exercises
                let elapsed = max(0, ClubDates.calendar.dateComponents([.day], from: ClubDates.date(fromKey: rule.start) ?? date, to: date).day ?? 0)
                let cycleStart = ClubDates.calendar.date(byAdding: .day, value: -(elapsed % 7), to: date) ?? date
                let planned = (0..<7).compactMap { n -> String? in
                    guard let d = ClubDates.calendar.date(byAdding: .day, value: n, to: cycleStart), !rule.days[WeeklyPlanRules130.index(d)].movements.isEmpty else { return nil };return ClubDates.key(d)
                }
                day.planCycle = TrainingCycle(start: ClubDates.key(cycleStart), plannedDates: planned, sourceJobID: pid, explanationVersion: 1)
                if day.workoutSessions?.isEmpty == false {
                    WorkoutSessions.synchronize(&day)
                }
                state.days[key] = day; changed.append(key)
            }
        }
        if !changed.isEmpty, !persist(changedDates: changed) { state = previous }
    }

    private func applyMutationReceipts130(owner: Int) -> Bool {
        guard let receipts = MutationReceipts130.pending[owner], !receipts.isEmpty else { return true }
        let previous = state; var changed = Set<String>()
        do {
            for receipt in receipts {
                guard let diff = receipt.object?["diff"]?.object, let date = diff["date"]?.string, ClubDates.date(fromKey: date) != nil else { continue }
                var day = state.days[date] ?? DayLog()
                if let rows = diff["written_meals"]?.array {
                    for raw in rows {
                        let meal = try JSONDecoder().decode(Meal.self, from: JSONEncoder().encode(raw))
                        if !(state.deletedMealIDs ?? []).contains(where: { $0.lowercased() == meal.id.uuidString.lowercased() }) {
                            if !day.meals.contains(where: { $0.id == meal.id }) { day.meals.append(meal) }
                        }
                    }
                }
                if let raw = diff["written_body_measurements"] {
                    let rows = try JSONDecoder().decode([BodyWeightEntry].self, from: JSONEncoder().encode(raw))
                    let deleted = Set((day.deletedBodyMeasurementIDs ?? []).map { $0.lowercased() })
                    var known = day.bodyMeasurements ?? []
                    // BUILD196 #1：回执里的体重同样过一遍异常值检查；差距过大的只保留体脂 / 腰围。
                    let reference = BodyWeightResolver.reference(days: state.days, through: Date())
                    for var value in rows {
                        guard let id = value.id, !deleted.contains(id.uuidString.lowercased()) else { continue }
                        if let kg = value.kilograms, !BodyWeightResolver.plausible(kg, reference: reference) { value.kilograms = nil }
                        guard value.hasMeasurement else { continue }
                        if !known.contains(where: { $0.id == id }) { known.append(value) }
                    }
                    day.bodyMeasurements = known; day.bodyWeight = known.sorted { ($0.recordedAt ?? $0.updatedAt) < ($1.recordedAt ?? $1.updatedAt) }.last
                }
                state.days[date] = day; changed.insert(date)
            }
            if !changed.isEmpty, !persist(changedDates: Array(changed)) { state = previous; return false }
            MutationReceipts130.pending[owner] = nil
            return true
        } catch { state = previous; message = "这条已存好，正在同步。"; return false }
    }

    /// Fresh authoritative read independent of unrelated queued writes.
    @discardableResult
    func refreshAfterMutation130() async -> Bool {
        guard canSave, let account = accountService, let userID = activeAccountID, account.user?.id == userID else { return false }
        if syncInProgress { _ = await waitForCurrentSync() }
        guard !syncInProgress, activeAccountID == userID else { return false }
        guard applyMutationReceipts130(owner: userID) else { return false }
        let ticket = generation; syncInProgress = true
        defer { if generation == ticket { syncInProgress = false; finishSyncWaiters(completed: true) } }
        do {
            let response = try await CloudPartitionClient.read(account: account, userID: userID, knownRevision: nil, cache: cloudPartitionCache)
            try checkContext(ticket, userID)
            guard response.statusCode == 200, let envelope = response.envelope, let remote = envelope.state else { throw CloudSyncError.message("记录已保存，正在等待更新到手机。") }
            let computation = try await mergeCloudSnapshot(remote, base: cloudBase, ticket: ticket, userID: userID)
            try checkContext(ticket, userID)
            applyCloudRecordsKeepingLocalHealth(computation.state)
            if let ai = aiService, !ai.replaceCloudJobs(computation.state.aiJobs ?? []) { throw CloudSyncError.message("回答尚未在手机保存，任务已保留。") }
            cloudBase = remote; cloudRevision = envelope.revision
            dirty = !(try await cloudMatches(remote, ticket: ticket, userID: userID))
            try await checkpoint(ticket: ticket, userID: userID)
            aiService?.invalidateDomainQueries(refresh: true)
            syncStatus = dirty ? .pending : .synced(Date())
            return true
        } catch {
            if generation == ticket { syncStatus = .failed(AppErrorText.message(error)); AccountDiagnostics130.record("record_refresh_failed", detail: String(describing: type(of: error))) }
            return false
        }
    }

    private func loadCurrentFile() throws {
        if let id = activeAccountID { try LocalRecoveryTransaction.finishPending(accountID: id, recordURL: fileURL) }
        localRecovery = nil; recoveryCandidate = nil
        if FileManager.default.fileExists(atPath: fileURL.appendingPathExtension("conflict").path) {
            conflictNotice = "本机保留了一份其他设备同时修改的记录，可在“导出与备份”中导出核对。"
        }
        if !FileManager.default.fileExists(atPath: fileURL.path) {
            try replayJournal(after: 0); return
        }
        let data = try Data(contentsOf: fileURL)
        let envelope = try? JSONDecoder().decode(LocalSyncEnvelope.self, from: data)
        let loaded: SavedState
        if let envelope { loaded = envelope.state }
        else {
            do { loaded = try JSONDecoder().decode(SavedState.self, from: data) }
            catch {
                canSave = false; freshInstall = false
                localRecovery = LocalRecoverySummary(readableEntries: 0, unreadableEntries: 1, snapshotReadable: false,
                    detail: "本机主记录暂时无法读取，原文件和保存日志都保留了。可以先导出原文件，重新读取或从云端恢复。")
                throw error
            }
        }
        cloudBase = envelope?.base
        freshInstall = false
        guard loaded.version == 1 else {
            canSave = false; freshInstall = false
            localRecovery = LocalRecoverySummary(readableEntries: 0, unreadableEntries: 1, snapshotReadable: false, detail: "记录版本暂不兼容，原文件已保留。请先导出原文件，再使用兼容版本读取。")
            message = localRecovery?.detail; return
        }
        state = loaded
        if state.importedPlan.count > 16000 {
            try data.write(to: fileURL.appendingPathExtension("before-text-limit"), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            state.importedPlan = String(state.importedPlan.prefix(16000))
            message = "旧计划文字超过 16000 字，完整原文件已在本机备份。当前保留前 16000 字，请分段导入。"
        }
        cloudRevision = envelope?.cloudRevision
        try replayJournal(after: envelope?.journalSequence ?? 0)
    }

    func log(for date: Date) -> DayLog { state.days[ClubDates.key(date)] ?? DayLog() }

    @discardableResult
    func saveHealth(_ summary: HealthDay, on date: Date) -> Bool {
        guard summary.date == ClubDates.key(date) else { return false }
        let shared = summary.sharingSummary
        let saved = mutate(date) {
            $0.health = shared
            Self.mergeHealthMeasurements(shared, into: &$0)
            if let linked = $0.linkedDeviceWorkoutID,
               $0.workoutSessions?.contains(where: { $0.importedHealthWorkoutID == linked }) != true,
               !shared.workouts.contains(where: { $0.id == linked }) {
                $0.linkedDeviceWorkoutID = nil
            }
        }
        if saved {
            autoImportEligibleHealthWorkouts(on: date)
        }
        return saved
    }

    /// BUILD216：判断某条 Apple 健康外部运动是否已被导入到当天正式运动记录中。
    func isExternalHealthWorkoutImported(_ workoutID: String, on date: Date) -> Bool {
        let day = log(for: date)
        if day.linkedDeviceWorkoutID == workoutID { return true }
        return day.workoutSessions?.contains(where: {
            $0.cancelledAt == nil && ($0.importedHealthWorkoutID == workoutID || $0.linkedDeviceWorkoutID == workoutID)
        }) == true
    }

    /// BUILD216：将 Apple 健康中的外部运动（如手表自带体能训练记的骑行、徒步、游泳、瑜伽等）导入为当天独立已确认场次。
    /// - 不覆盖/不顶掉当天力量计划；
    /// - 绑定 importedHealthWorkoutID + linkedDeviceWorkoutID，自动去重、不二次回写 Apple 健康、不重复计算热量。
    @discardableResult
    func importExternalHealthWorkout(_ workout: DeviceWorkout, on date: Date, isAuto: Bool = false) -> Bool {
        guard !ClubDates.isFuture(date), canSave, workout.minutes >= 1 else { return false }
        if isAuto {
            guard memberWritesAllowed else { return false }
        } else {
            guard requireMemberWrite(.startWorkout, retry: { [weak self] in
                _ = self?.importExternalHealthWorkout(workout, on: date, isAuto: false)
            }) else { return false }
        }
        if isExternalHealthWorkoutImported(workout.id, on: date) { return true }

        let sessionID = BojiExternalWorkouts.importedSessionID(for: workout.id)
        let exerciseID = BojiExternalWorkouts.importedExerciseID(for: workout.id)
        let setID = BojiExternalWorkouts.importedSetID(for: workout.id)

        if isAuto {
            let deletedSessions = Set((log(for: date).deletedWorkoutSessionIDs ?? []).map { $0.lowercased() })
            if deletedSessions.contains(sessionID.uuidString.lowercased()) { return false }
            if BojiExternalWorkouts.isDismissedFromAutoImport(workout.id) { return false }
        }

        let durationSeconds = min(RecordLimits.maximumSeconds, max(60, Int((workout.minutes * 60).rounded())))
        let completedSet = TrainingSet(
            id: setID,
            weight: 0,
            reps: 0,
            completed: true,
            durationSeconds: durationSeconds,
            distanceKM: workout.distanceKM.flatMap { $0 > 0 ? $0 : nil },
            cardioCalories: workout.calories.flatMap { $0 > 0 ? $0 : nil },
            avgHeartRate: workout.averageHeartRate.flatMap { $0 > 0 ? Int($0.rounded()) : nil },
            elevationGainMeters: workout.elevationGainMeters.flatMap { $0 > 0 ? $0 : nil },
            actualEntered: true,
            completedAt: workout.end
        )
        let displayTitle = workout.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "户外运动" : workout.name
        let importedExercise = Exercise(
            id: exerciseID,
            name: displayTitle,
            muscle: "有氧",
            sets: [completedSet],
            workoutSessionID: sessionID,
            customUnit: "秒",
            kind: .cardio,
            origin: .imported
        )

        let saved = mutate(date) { day in
            if !day.exercises.isEmpty { WorkoutSessions.initialize(&day) }
            if day.workoutSessions?.isEmpty == false {
                WorkoutSessions.synchronize(&day)
            }
            let previousActive = day.activeWorkoutSessionID
            let keepPreviousActive: Bool = {
                guard let previousActive,
                      let existing = day.workoutSessions?.first(where: { $0.id == previousActive && $0.cancelledAt == nil }) else {
                    return false
                }
                let hasExercises = day.exercises.contains(where: { $0.workoutSessionID == previousActive })
                return hasExercises && existing.savedAt == nil
            }()

            if !isAuto {
                day.deletedWorkoutSessionIDs?.removeAll { $0.caseInsensitiveCompare(sessionID.uuidString) == .orderedSame }
                self.state.deletedExerciseIDs?.removeAll { $0.caseInsensitiveCompare(exerciseID.uuidString) == .orderedSame }
            }

            if day.workoutSessions == nil { day.workoutSessions = [] }
            day.workoutSessions?.removeAll { $0.id == sessionID }
            let importedSession = WorkoutSession(
                id: sessionID,
                startedAt: workout.start,
                endedAt: workout.end,
                savedAt: workout.end,
                linkedDeviceWorkoutID: workout.id,
                importedHealthWorkoutID: workout.id
            )
            day.workoutSessions?.append(importedSession)
            day.exercises.removeAll { $0.id == exerciseID }
            day.exercises.append(importedExercise)
            day.plannedMoveDestination = nil
            day.trainingClearedAt = nil
            day.missedMarkedAt = nil
            if keepPreviousActive {
                day.activeWorkoutSessionID = previousActive
                WorkoutSessions.restoreActiveFields(&day)
            } else {
                day.activeWorkoutSessionID = sessionID
                WorkoutSessions.restoreActiveFields(&day)
            }
            WorkoutSessions.synchronize(&day)
        }
        if saved && !isAuto {
            BojiExternalWorkouts.clearDismissedFromAutoImport(workout.id)
        }
        return saved
    }

    /// BUILD216：当用户开启「自动将 Apple 健康运动计入当日训练」后，自动按所选运动类型与最短时长幂等导入。
    @discardableResult
    func autoImportEligibleHealthWorkouts(on date: Date) -> Int {
        guard BojiExternalWorkouts.autoImportEnabled, memberWritesAllowed, canSave, !ClubDates.isFuture(date) else {
            return 0
        }
        let defaults = UserDefaults.standard
        let hiddenIDs = defaults.string(forKey: BojiExternalWorkouts.hiddenIDsKey) ?? ""
        let hiddenKinds = defaults.string(forKey: BojiExternalWorkouts.hiddenKindsKey) ?? ""
        let candidates = BojiExternalWorkouts.visible(in: log(for: date), hiddenIDs: hiddenIDs, hiddenKinds: hiddenKinds)
        var importedCount = 0
        for workout in candidates where BojiExternalWorkouts.shouldAutoImport(workout) {
            if importExternalHealthWorkout(workout, on: date, isAuto: true) {
                importedCount += 1
            }
        }
        return importedCount
    }

    /// 与 `saveHealth` 等价，但在健康数据没有变化时直接返回。    /// 切回首页场景会反复拉取同一天的摘要，若每次都走 mutate，
    /// 会白白触发一次全局状态变更（138 处订阅）加一次同步落盘。
    @discardableResult
    func saveHealthIfChanged(_ summary: HealthDay, on date: Date) -> Bool {
        guard summary.date == ClubDates.key(date) else { return false }
        var existing = log(for: date).health
        var shared = summary.sharingSummary
        // 比较时忽略 updatedAt 时间戳，避免每次回前台刷新都误判变更并触发 155 处视图重绘与云同步风暴。
        existing?.updatedAt = .distantPast
        shared.updatedAt = .distantPast
        if HealthShareConsent.encoded(existing) == HealthShareConsent.encoded(shared) {
            if BojiExternalWorkouts.autoImportEnabled {
                _ = autoImportEligibleHealthWorkouts(on: date)
            }
            return true
        }
        return saveHealth(summary, on: date)
    }

    @discardableResult
    func saveHealthAndLink(_ request: HealthShareReviewRequest, workoutID: String?) -> Bool {        let current = log(for:request.date)
        if let issue = HealthShareConsent.issue(request,workoutID:workoutID,current:current,ownerID:editingAccountID) { message = issue; return false }
        let shared = request.summary.sharingSummary
        let retainedLink = current.linkedDeviceWorkoutID.flatMap { id in shared.workouts.contains(where: { $0.id == id }) ? id : nil }
        let newLink = current.trainingLog.completedSets > 0 ? workoutID ?? retainedLink : nil
        if HealthShareConsent.encoded(current.health) == HealthShareConsent.encoded(shared), current.linkedDeviceWorkoutID == newLink { return true }
        return mutate(request.date) {
            $0.health = shared
            Self.mergeHealthMeasurements(shared, into: &$0)
            $0.linkedDeviceWorkoutID = newLink
        }
    }

    private static func mergeHealthMeasurements(_ shared: HealthDay, into day: inout DayLog) {
        if day.bodyMeasurements == nil { day.bodyMeasurements = [day.bodyWeight].compactMap { $0 }.map { value in var copy = value; copy.id = copy.id ?? BodyMeasurementIdentity.legacy(copy, date: shared.date); return copy } }
        let removed = Set(shared.deletedWeightSampleIDs ?? [])
        let tombstones = day.bodyMeasurements?.filter { $0.source == "healthkit" && removed.contains($0.externalSampleID ?? "") }.compactMap { $0.id?.uuidString.lowercased() } ?? []
        day.deletedBodyMeasurementIDs = Array(Set((day.deletedBodyMeasurementIDs ?? []) + tombstones))
        day.bodyMeasurements?.removeAll { $0.source == "healthkit" && removed.contains($0.externalSampleID ?? "") }
        for sample in shared.weightSamples ?? [] {
            guard let id = UUID(uuidString: sample.id), !(day.deletedBodyMeasurementIDs ?? []).contains(id.uuidString.lowercased()) else { continue }
            if let index = day.bodyMeasurements?.firstIndex(where: { $0.id == id || $0.externalSampleID == sample.externalID }) {
                day.bodyMeasurements?[index].externalSampleID = sample.externalID
            } else {
                day.bodyMeasurements?.append(BodyWeightEntry(kilograms: sample.kilograms, updatedAt: shared.updatedAt, id: id, externalSampleID: sample.externalID, sourceBundle: sample.source.id, recordedAt: sample.date, source: "healthkit"))
            }
        }
        let deleted = Set(day.deletedBodyMeasurementIDs ?? [])
        day.bodyMeasurements?.removeAll { $0.id.map { deleted.contains($0.uuidString.lowercased()) } ?? false }
        day.bodyWeight = day.bodyMeasurements?.sorted { ($0.recordedAt ?? $0.updatedAt) < ($1.recordedAt ?? $1.updatedAt) }.last
    }

    @discardableResult
    func removeHealth(on date: Date) -> Bool { mutate(date) { $0.health = nil; $0.linkedDeviceWorkoutID = nil } }

    @discardableResult
    func saveProfile(_ profile: MemberProfile, initialWeightDate: Date? = nil) -> Bool {
        let previous = state
        let today = ClubDates.key(Date())
        let oldTarget = state.nutritionTarget ?? NutritionTarget.estimate(state.profile)
        var frozen: [String] = []
        for key in state.days.keys.sorted() where key < today && state.days[key]?.nutritionTarget == nil {
            state.days[key]?.nutritionTarget = oldTarget
            frozen.append(key)
        }
        if let date = initialWeightDate {
            guard !ClubDates.isFuture(date), profile.weight.isFinite, (20...400).contains(profile.weight) else { state = previous; message = "称重日期或体重不正确。"; return false }
            let key = ClubDates.key(date)
            var day = state.days[key] ?? DayLog()
            var measurements = day.bodyMeasurements ?? []
            if measurements.isEmpty, let legacy = day.bodyWeight {
                measurements = [legacy]
            }
            let hasManualToday = measurements.contains { $0.isValid && $0.measuredKilograms != nil && $0.source != "healthkit" }
            let userEditedInitialWeight = abs(profile.weight - previous.profile.weight) >= 0.05
            // 引导阶段填写或修改身体数据时，始终落盘为当日「手动记录」权重，防止既有 Apple 健康记录反向覆盖用户输入。
            if !hasManualToday || userEditedInitialWeight {
                measurements.removeAll { $0.source != "healthkit" && $0.measuredKilograms != nil }
                let stamp = ClubDates.calendar.isDateInToday(date) ? Date() : date
                let entry = BodyWeightEntry(kilograms: profile.weight, updatedAt: Date(), id: UUID(), recordedAt: stamp, source: "manual")
                measurements.append(entry)
                day.bodyWeight = entry
                day.bodyMeasurements = measurements
                state.days[key] = day; frozen.append(key)
            }
        }
        var nextProfile = profile
        // v28: Honor explicit user edits to profile.weight instead of silently overwriting with old weigh-ins.
        let userEditedWeight = abs(profile.weight - previous.profile.weight) >= 0.05
        if !userEditedWeight, let derivedWeight = effectiveWeightKilograms(for: Date()) {
            nextProfile.weight = derivedWeight
        }
        state.profile = nextProfile
        // Compute before the inout dictionary update: reading state during that
        // update violates Swift exclusive access when today already has a log.
        // BUILD178f：按实测体重（nextProfile）估算，原来用的是资料页传进来的旧体重。
        let estimated = NutritionTarget.estimate(nextProfile)
        let goalChanged = nextProfile.normalizedGoal != previous.profile.normalizedGoal
        var currentTarget: NutritionTarget
        if !goalChanged, var existing = state.nutritionTarget, existing.isCustomOverride == true {
            existing.maintenanceMin = estimated.maintenanceMin
            existing.maintenanceMax = estimated.maintenanceMax
            existing.updatedAt = Date()
            currentTarget = existing
        } else {
            currentTarget = estimated
            currentTarget.updatedAt = Date()
        }
        state.nutritionTarget = currentTarget
        if state.days[today] != nil { state.days[today]?.nutritionTarget = currentTarget; frozen.append(today) }
        if persist(changedDates: frozen) { return true }; state = previous; return false
    }

    /// BOJI Q2.0：空白模板自由开练时，手表识别并经用户确认的组自动挂入当日活跃场次（同名动作自动合并追加新组）。
    @discardableResult
    func recordFreeformWatchSet(
        exerciseName: String,
        canonicalClass: String?,
        setID: UUID,
        weight: Double,
        reps: Int,
        date: Date,
        event: BojiWatchSetEvent
    ) -> Bool {
        guard memberWritesAllowed else { return false }
        let trimmed = exerciseName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let muscle = canonicalClass.flatMap(BojiQ2CanonicalClass.init(rawValue:))?.muscleGroup ?? "综合"
        return mutate(date) { day in
            Self.isolateFromSavedSessionIfNeeded(&day, onlyWhenCardio: false)
            WorkoutSessions.initialize(&day)
            if day.workoutStartedAt == nil {
                day.workoutStartedAt = event.workoutStartedAt ?? event.createdAt
            }
            let sid = day.activeWorkoutSessionID ?? day.workoutSessions?.first(where: { $0.cancelledAt == nil })?.id
            var newSet = TrainingSet(id: setID, weight: max(0, weight), reps: max(1, reps), completed: true)
            newSet.actualEntered = true
            newSet.completedAt = event.createdAt
            newSet.actualRestSeconds = event.restSecondsActual
            newSet.activeWorkSeconds = event.activeSeconds.map { Int($0.rounded()) }
            newSet.tempoSecondsPerRep = event.tempoSecondsPerRep
            newSet.velocityLossRatio = event.velocityLossRatio
            if let exIdx = day.exercises.firstIndex(where: {
                ($0.workoutSessionID == sid || sid == nil)
                && $0.displayName.caseInsensitiveCompare(trimmed) == .orderedSame
            }) {
                if !day.exercises[exIdx].sets.contains(where: { $0.id == setID }) {
                    day.exercises[exIdx].sets.append(newSet)
                }
            } else {
                var ex = Exercise(name: String(trimmed.prefix(100)), muscle: muscle, sets: [newSet])
                ex.workoutSessionID = sid
                day.exercises.append(ex)
            }
            WorkoutSessions.synchronize(&day)
        }
    }

    #if DEBUG
    @discardableResult
    func addExercise(_ guide: ExerciseGuide, on date: Date) -> Bool {
        guard log(for: date).exercises.count < 30 else { message = "一天最多安排 30 个动作。"; return false }
        return mutate(date) { day in
            let owner = PlanManagementRules.ownerForAddition(day)
            day.workoutSavedAt = nil
            day.exercises.append(Exercise(name: String(guide.name.prefix(100)), muscle: guide.muscle, sets: (0..<3).map { _ in ExerciseMeasurement.blankSet(name: guide.name) }, planID: owner))
        }
    }
    #endif

    /// v11 #14：防止已保存的跑步/有氧（或已确认场次）在新建力量训练时被意外带入并清除保存标记。
    /// `onlyWhenCardio == true`：仅当当前活跃场次是已保存的跑步/有氧场次时自动切出新场次；
    /// `onlyWhenCardio == false`：只要当前活跃场次已保存，即自动切出新场次，完整保留前一场。
    private static func isolateFromSavedSessionIfNeeded(_ day: inout DayLog, onlyWhenCardio: Bool) {
        let activeSession: WorkoutSession? = {
            if let sessions = day.workoutSessions, !sessions.isEmpty {
                return sessions.first(where: { $0.id == day.activeWorkoutSessionID && $0.cancelledAt == nil })
                    ?? sessions.first(where: { $0.cancelledAt == nil })
            }
            return nil
        }()
        let isSaved = (activeSession?.savedAt != nil) || (day.workoutSavedAt != nil)
        guard isSaved else { return }
        let activeExercises: [Exercise] = {
            if let sid = activeSession?.id {
                return day.exercises.filter { $0.workoutSessionID == sid }
            }
            return day.exercises
        }()
        guard !activeExercises.isEmpty else { return }
        let isCardioSession = activeSession?.sessionKind == .indoorCardio
            || activeSession?.sessionKind == .outdoorRun
            || activeExercises.allSatisfy(\.isCardioExercise)
        if onlyWhenCardio && !isCardioSession { return }
        guard (day.workoutSessions?.count ?? 1) < 8 else { return }
        WorkoutSessions.initialize(&day)
        WorkoutSessions.synchronize(&day)
        let newID = UUID()
        day.workoutSessions?.append(WorkoutSession(id: newID))
        day.activeWorkoutSessionID = newID
        day.workoutStartedAt = nil
        day.workoutEndedAt = nil
        day.workoutSavedAt = nil
        day.linkedDeviceWorkoutID = nil
        day.trainingClearedAt = nil
    }

    @discardableResult
    func addExercise(_ item: LibraryExercise, on date: Date) -> Bool {
        guard requireMemberWrite(.addToPlan, retry: { [weak self] in _ = self?.addExercise(item, on: date) }) else { return false }
        if let id = item.customID { return addCustomExercise(id, on: date, alreadyGated: true, isolateSavedSession: true) }
        guard log(for: date).exercises.count < 30 else { message = "一天最多安排 30 个动作。"; return false }
        return mutate(date) {
            // 从动作库直接加入某一天时，若当天当前场次已保存完成（无论力量还是有氧），自动新开一场未开始场次，避免污染已有完成记录。
            Self.isolateFromSavedSessionIfNeeded(&$0, onlyWhenCardio: false)
            let owner = PlanManagementRules.ownerForAddition($0)
            $0.trainingClearedAt = nil
            $0.workoutSavedAt = nil
            var added = Exercise(name: String(item.displayName.prefix(100)), muscle: item.muscleLabel, sets: ExerciseMeasurement.initialSets(name: item.displayName, query: item.name, recordingUnit: item.suggestedRecordingUnit, trainingType: item.trainingTypeZH),
                                 libraryID: item.id, equipment: item.equipmentLabel,
                                 imageURL: item.imageURL, gifURL: item.gifURL, planID: owner, libraryQuery: item.name)
            added.origin = owner == nil ? .adhoc : .plan
            BojiExerciseWeightPreferenceStore.applyDefaults(to: &added)
            $0.exercises.append(added)
        }
    }

    /// 多选添加：一次写入、一次保存，保持选择顺序；一天最多 30 个动作，超出部分不添加并提示。
    @discardableResult
    func addExercises(_ items: [LibraryExercise], on date: Date) -> Bool {
        guard requireMemberWrite(.addToPlan, retry: { [weak self] in _ = self?.addExercises(items, on: date) }) else { return false }
        let room = max(0, 30 - log(for: date).exercises.count)
        guard room > 0 else { message = "一天最多安排 30 个动作。"; return false }
        let picked = Array(items.prefix(room))
        if items.count > room { message = "一天最多安排 30 个动作，已添加前 \(room) 个。" }
        let library = picked.filter { $0.customID == nil }
        var succeeded = true
        if !library.isEmpty {
            succeeded = mutate(date) {
                Self.isolateFromSavedSessionIfNeeded(&$0, onlyWhenCardio: true)
                let owner = PlanManagementRules.ownerForAddition($0)
                $0.plannedMoveDestination = nil
                $0.trainingClearedAt = nil
                $0.workoutSavedAt = nil
                for item in library {
                    var added = Exercise(name: String(item.displayName.prefix(100)), muscle: item.muscleLabel, sets: ExerciseMeasurement.initialSets(name: item.displayName, query: item.name, recordingUnit: item.suggestedRecordingUnit, trainingType: item.trainingTypeZH),
                                         libraryID: item.id, equipment: item.equipmentLabel,
                                         imageURL: item.imageURL, gifURL: item.gifURL, planID: owner, libraryQuery: item.name)
                    added.origin = owner == nil ? .adhoc : .plan
                    BojiExerciseWeightPreferenceStore.applyDefaults(to: &added)
                    $0.exercises.append(added)
                }
            }
        }
        for item in picked {
            if let id = item.customID { succeeded = addCustomExercise(id, on: date, alreadyGated: true, isolateSavedSession: false) && succeeded }
        }
        return succeeded
    }

    @discardableResult
    func addQuickCardioExercise(name: String, minutes: Int = 20, on date: Date) -> Bool {
        guard log(for: date).exercises.count < 30 else { message = "一天最多安排 30 个动作。"; return false }
        let trimmed = String(name.prefix(100))
        let lower = trimmed.lowercased()
        let isOutdoorRun = trimmed.contains("户外跑") || trimmed == "跑步" || trimmed.contains("慢跑") || lower == "outdoor run"
        let machine = BojiCardioMachineKind.infer(from: trimmed)
        let isStair = !isOutdoorRun && machine == .stairClimber
        let libraryID: String
        let equipment: String
        let tracksDistance: Bool
        if isOutdoorRun {
            libraryID = "boji-cardio-run"
            equipment = "户外 GPS"
            tracksDistance = true
        } else {
            libraryID = machine.libraryID
            switch machine {
            case .stairClimber: equipment = "楼梯/登山机"
            case .jumpRope: equipment = "跳绳"
            case .general: equipment = trimmed.isEmpty ? machine.title : trimmed
            default: equipment = machine.title
            }
            tracksDistance = machine.tracksDistance
        }
        let targetSeconds = max(60, minutes * 60)
        let initialSet = TrainingSet(
            weight: 0,
            reps: 0,
            completed: false,
            durationSeconds: targetSeconds,
            distanceKM: (!isStair && tracksDistance) ? 0 : nil,
            floors: isStair ? 0 : nil
        )
        return mutate(date) {
            Self.isolateFromSavedSessionIfNeeded(&$0, onlyWhenCardio: true)
            let owner = PlanManagementRules.ownerForAddition($0)
            $0.plannedMoveDestination = nil
            $0.workoutSavedAt = nil
            $0.exercises.append(
                Exercise(
                    name: trimmed,
                    muscle: "有氧",
                    sets: [initialSet],
                    libraryID: libraryID,
                    equipment: equipment,
                    planID: owner,
                    // 显式打标：这条记录永远算有氧，不受以后改名或动作库调整影响。
                    kind: .cardio
                )
            )
        }
    }

    /// 保存一场独立的室内器械有氧训练（爬坡机/跑步机/楼梯机/单车/椭圆机/划船机/跳绳），与力量组数彻底解耦。
    @discardableResult
    func saveIndoorCardioSession(
        _ detail: CardioSessionDetail,
        startedAt: Date,
        endedAt: Date,
        pausedSeconds: TimeInterval = 0,
        on date: Date,
        targetExerciseID: UUID? = nil
    ) -> UUID? {
        guard !ClubDates.isFuture(date) else {
            message = "未来的日期不能记录已完成的有氧训练。"
            return nil
        }
        let newSessionID = UUID()
        let clampedPaused = min(max(0, pausedSeconds), max(0, endedAt.timeIntervalSince(startedAt) - 1))
        let pauseIntervals: [WorkoutPauseInterval]? = clampedPaused >= 1
            ? [WorkoutPauseInterval(start: startedAt, end: startedAt.addingTimeInterval(clampedPaused))]
            : nil
        let doneSet = detail.completedSet
        let ok = mutate(date) { day in
            day.plannedMoveDestination = nil
            if let targetID = targetExerciseID,
               let idx = day.exercises.firstIndex(where: { $0.id == targetID }) {
                // v28 P0-7：「再练一段」追加新一组而不是覆盖上一组；仅首次替换未完成占位组。
                if day.exercises[idx].sets.contains(where: \.validCompletion) {
                    day.exercises[idx].sets.append(doneSet)
                } else {
                    day.exercises[idx].sets = [doneSet]
                }
                if day.workoutSessions?.isEmpty != false {
                    WorkoutSessions.initialize(&day)
                }
                if day.exercises[idx].workoutSessionID == nil {
                    day.exercises[idx].workoutSessionID = day.activeWorkoutSessionID
                }
                if let sid = day.exercises[idx].workoutSessionID,
                   var sessions = day.workoutSessions,
                   let sIdx = sessions.firstIndex(where: { $0.id == sid }) {
                    sessions[sIdx].cardioDetail = detail
                    if sessions[sIdx].startedAt == nil { sessions[sIdx].startedAt = startedAt }
                    if let extra = pauseIntervals {
                        sessions[sIdx].pauseIntervals = (sessions[sIdx].pauseIntervals ?? []) + extra
                    }
                    let sessionExercises = day.exercises.filter { $0.workoutSessionID == sid }
                    if !sessionExercises.isEmpty && sessionExercises.allSatisfy(\.isCardioExercise) {
                        // v11 #11：纯有氧场次对齐顶部计时与有氧总时长，避免顶部时钟继续走表并与有氧卡脱节。
                        let totalCardioSeconds = sessionExercises
                            .flatMap(\.sets)
                            .filter(\.validCompletion)
                            .reduce(0) { $0 + ($1.durationSeconds ?? 0) }
                        let alignedStart = endedAt.addingTimeInterval(-TimeInterval(max(1, totalCardioSeconds)))
                        sessions[sIdx].sessionKind = .indoorCardio
                        sessions[sIdx].startedAt = alignedStart
                        sessions[sIdx].endedAt = endedAt
                        sessions[sIdx].savedAt = endedAt
                        sessions[sIdx].pauseIntervals = nil
                        if day.activeWorkoutSessionID == sid {
                            day.workoutStartedAt = alignedStart
                            day.workoutEndedAt = endedAt
                            day.workoutSavedAt = endedAt
                        }
                    }
                    day.workoutSessions = sessions
                }
                return
            }

            // BUILD168：先把 day 级字段回写到当前场次，再决定要不要切换「当前场次」。
            if !day.exercises.isEmpty { WorkoutSessions.initialize(&day) }
            WorkoutSessions.synchronize(&day)
            var activeInProgress = false
            if let activeID = day.activeWorkoutSessionID,
               let current = day.workoutSessions?.first(where: { $0.id == activeID && $0.cancelledAt == nil }) {
                activeInProgress = current.startedAt != nil && current.endedAt == nil
            }
            let session = WorkoutSession(
                id: newSessionID,
                startedAt: startedAt,
                endedAt: endedAt,
                savedAt: endedAt,
                pauseIntervals: pauseIntervals,
                sessionKind: .indoorCardio,
                cardioDetail: detail
            )
            if day.workoutSessions == nil {
                day.workoutSessions = []
            }
            day.workoutSessions?.append(session)
            // BUILD170：当天还有没开始的力量计划时，不把「当前场次」切到这次有氧——
            // 否则首页「开始训练」打开的是刚结束的有氧场次，力量计划反而开不了。
            if !activeInProgress && !day.bojiActiveSessionHasPendingPlan {
                day.activeWorkoutSessionID = newSessionID
                day.workoutStartedAt = startedAt
                day.workoutEndedAt = endedAt
                day.workoutSavedAt = endedAt
                day.linkedDeviceWorkoutID = nil
            }
            day.exercises.append(
                Exercise(
                    name: detail.displayTitle,
                    muscle: "有氧",
                    sets: [doneSet],
                    libraryID: detail.machine.libraryID,
                    equipment: detail.displayTitle,
                    workoutSessionID: newSessionID
                )
            )
        }
        if ok {
            return targetExerciseID == nil ? newSessionID : log(for: date).activeWorkoutSessionID
        }
        return nil
    }

    @discardableResult
    func ensureRunExerciseForCockpit(name: String, mode: BojiRunMode, on date: Date) -> UUID? {
        if let existing = log(for: date).exercises.first(where: { $0.isRunningExercise && !$0.sets.allSatisfy(\.validCompletion) }) {
            return existing.id
        }
        guard log(for: date).exercises.count < 30 else {
            message = "一天最多安排 30 个动作。"
            return nil
        }
        let cleanTitle = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayTitle = cleanTitle.isEmpty ? mode.title : String(cleanTitle.prefix(100))
        let newID = UUID()
        let ok = mutate(date) {
            let owner = PlanManagementRules.ownerForAddition($0)
            $0.plannedMoveDestination = nil
            $0.workoutSavedAt = nil
            let placeholder = TrainingSet(
                weight: 0,
                reps: 0,
                completed: false,
                durationSeconds: nil,
                distanceKM: 0,
                runMode: mode.rawValue
            )
            $0.exercises.append(
                Exercise(
                    id: newID,
                    name: displayTitle,
                    muscle: "有氧",
                    sets: [placeholder],
                    libraryID: "boji-cardio-run",
                    equipment: mode == .outdoor ? "户外 GPS" : "跑步机",
                    planID: owner
                )
            )
        }
        return ok ? newID : nil
    }

    @discardableResult
    func commitCompletedRunRecord(_ record: BojiRunRecord, on date: Date) -> Bool {
        guard !ClubDates.isFuture(date) else {
            message = "未来的日期不能记录已完成的跑步训练。"
            return false
        }
        if record.source == "watch", log(for: date).exercises.contains(where: { $0.sets.contains(where: { $0.validCompletion && $0.runTrackID == record.id }) }) {
            return true
        }
        let completedSet = TrainingSet(
            weight: 0,
            reps: 0,
            completed: true,
            durationSeconds: max(1, record.durationSeconds),
            distanceKM: max(0, record.distanceKM),
            cardioCalories: record.calories > 0 ? record.calories : nil,
            avgHeartRate: record.avgHeartRate,
            avgCadenceSPM: record.avgCadenceSPM,
            elevationGainMeters: record.elevationGainMeters > 0 ? record.elevationGainMeters : nil,
            runMode: record.mode.rawValue,
            runTrackID: record.id,
            runSplits: record.splits.isEmpty ? nil : record.splits,
            actualEntered: true
        )
        return mutate(date) { day in
            // BUILD170：跑步是独立的运动块，不再把 workoutStartedAt 写成跑步开始时间——
            // 那会让当天的力量计划被当成「进行中」，首页一直提示继续训练、重进 App 又跳回记录组数页。
            if !day.exercises.isEmpty { WorkoutSessions.initialize(&day) }
            WorkoutSessions.synchronize(&day)
            let inProgress = day.bojiActiveSessionInProgress
            if let linkedID = record.exerciseID,
               let exIndex = day.exercises.firstIndex(where: { $0.id == linkedID }) {
                defer {
                    // 计划里只有有氧/跑步、且都做完了：这一场就地视为完成，不留「未确认」的尾巴。
                    if !inProgress, let sid = day.exercises[exIndex].workoutSessionID, sid == day.activeWorkoutSessionID {
                        let siblings = day.exercises.filter { $0.workoutSessionID == sid }
                        if siblings.allSatisfy({ $0.isCardioExercise && !$0.sets.isEmpty && $0.sets.allSatisfy(\.validCompletion) }) {
                            day.workoutStartedAt = day.workoutStartedAt.map { min($0, record.startedAt) } ?? record.startedAt
                            day.workoutEndedAt = day.workoutEndedAt.map { max($0, record.endedAt) } ?? record.endedAt
                            day.workoutSavedAt = record.endedAt
                        }
                    }
                }
                day.exercises[exIndex].equipment = record.mode == .outdoor ? "户外 GPS" : "跑步机"
                if let setIndex = day.exercises[exIndex].sets.firstIndex(where: { $0.runTrackID == record.id }) {
                    var updated = completedSet
                    updated.id = day.exercises[exIndex].sets[setIndex].id
                    day.exercises[exIndex].sets[setIndex] = updated
                } else if day.exercises[exIndex].sets.count == 1, !day.exercises[exIndex].sets[0].validCompletion {
                    var updated = completedSet
                    updated.id = day.exercises[exIndex].sets[0].id
                    day.exercises[exIndex].sets[0] = updated
                } else {
                    day.exercises[exIndex].sets.append(completedSet)
                }
            } else if let exIndex = day.exercises.firstIndex(where: { $0.sets.contains(where: { $0.runTrackID == record.id }) }),
                      let setIndex = day.exercises[exIndex].sets.firstIndex(where: { $0.runTrackID == record.id }) {
                var updated = completedSet
                updated.id = day.exercises[exIndex].sets[setIndex].id
                day.exercises[exIndex].sets[setIndex] = updated
                // 若此前手表开跑时已在手机端建了进行中的实时场次，结束时同步收尾，避免残留「进行中」状态。
                if let sid = day.exercises[exIndex].workoutSessionID,
                   var sessions = day.workoutSessions,
                   let sIdx = sessions.firstIndex(where: { $0.id == sid && $0.savedAt == nil && $0.cancelledAt == nil }) {
                    let siblings = day.exercises.filter { $0.workoutSessionID == sid }
                    if siblings.allSatisfy({ $0.isCardioExercise && !$0.sets.isEmpty && $0.sets.allSatisfy(\.validCompletion) }) {
                        sessions[sIdx].startedAt = sessions[sIdx].startedAt.map { min($0, record.startedAt) } ?? record.startedAt
                        sessions[sIdx].endedAt = record.endedAt
                        sessions[sIdx].savedAt = record.endedAt
                        sessions[sIdx].watchImportID = record.id
                        day.workoutSessions = sessions
                        day.activeWorkoutSessionID = sid
                        WorkoutSessions.restoreActiveFields(&day)
                    }
                }
            } else if day.exercises.count < 30 {
                let owner = PlanManagementRules.ownerForAddition(day)
                if inProgress && record.source != "watch" {
                    // 力量训练进行中顺手跑了一段：归入当前这场。
                    day.exercises.append(
                        Exercise(
                            id: record.exerciseID ?? UUID(),
                            name: record.exerciseName,
                            muscle: "有氧",
                            sets: [completedSet],
                            libraryID: "boji-cardio-run",
                            equipment: record.mode == .outdoor ? "户外 GPS" : "跑步机",
                            planID: owner,
                            workoutSessionID: day.activeWorkoutSessionID
                        )
                    )
                    return
                }
                // 单独一次跑步：自成一场已完成的场次，不碰当天还没开始的力量计划。
                let sessionID = UUID()
                let session = WorkoutSession(
                    id: sessionID,
                    startedAt: record.startedAt,
                    endedAt: record.endedAt,
                    savedAt: record.endedAt,
                    sessionKind: .outdoorRun
                )
                let keepPlanActive = day.bojiActiveSessionHasPendingPlan || inProgress
                if day.workoutSessions == nil { day.workoutSessions = [] }
                day.workoutSessions?.append(session)
                day.exercises.append(
                    Exercise(
                        id: record.exerciseID ?? UUID(),
                        name: record.exerciseName,
                        muscle: "有氧",
                        sets: [completedSet],
                        libraryID: "boji-cardio-run",
                        equipment: record.mode == .outdoor ? "户外 GPS" : "跑步机",
                        planID: owner,
                        workoutSessionID: sessionID
                    )
                )
                if !keepPlanActive {
                    day.activeWorkoutSessionID = sessionID
                    day.workoutStartedAt = record.startedAt
                    day.workoutEndedAt = record.endedAt
                    day.workoutSavedAt = record.endedAt
                    day.linkedDeviceWorkoutID = nil
                }
            }
        }
    }

    @discardableResult
    func saveAirPodsPostureReport(_ report: AirPodsRunPostureReport, on date: Date) -> Bool {
        mutate(date) { day in
            var list = day.airpodsPostureReports ?? []
            list.append(report)
            if list.count > 12 { list.removeFirst(list.count - 12) }
            day.airpodsPostureReports = list
        }
    }

    @discardableResult
    func updateSet(_ set: TrainingSet, exerciseID: UUID, on date: Date) -> Bool {
        guard RecordLimits.valid(set) else { message = "训练数值超出记录范围，原数据已保留；计时单组最多 6 小时，请分段登记。"; return false }
        guard !set.completed || !ClubDates.isFuture(date) else { message = "未来日期只能安排训练，到了当天才能勾选完成。"; return false }
        guard log(for:date).trainingLog.exercises.contains(where: { $0.id == exerciseID && $0.sets.contains(where: { $0.id == set.id }) }) else { message = "训练组已切换或删除，请重新打开。"; return false }
        let selected = log(for:date).trainingLog
        let originalSet = selected.exercises.first { $0.id == exerciseID }?.sets.first { $0.id == set.id }
        if set.completed, originalSet?.hasActualEntry != true, set.actualEntered != true {
            message = "请先填写本组实际次数或秒数，再标记完成。"; return false
        }
        let changed = originalSet.map { $0.completed != set.completed || $0.weight != set.weight || $0.reps != set.reps || $0.durationSeconds != set.durationSeconds } ?? true
        if changed {
            guard requireMemberWrite(.startWorkout, retry: { [weak self] in _ = self?.updateSet(set, exerciseID: exerciseID, on: date) }) else { return false }
        }
        let correcting = selected.workoutSavedAt != nil
        // #14：修改已确认的训练（「修改今日训练」）时，允许补勾/取消勾选，走勘误命令（correctSet）同步。
        // 原来这里直接拒绝，导致「修改今日训练」进去后几乎所有操作都报红字，功能不可用。
        // 只保留一条底线：已确认的场次至少要留一组完成，想清空请用「删除这天训练」。
        if correcting, let originalSet, originalSet.completed, !set.completed,
           selected.completedSets <= 1 {
            message = "已确认的训练至少保留一组完成；如需清空，请在训练日历里删除这天训练。"; return false
        }
        let autoStart = set.validCompletion && Calendar.current.isDateInToday(date) && selected.workoutStartedAt == nil && selected.workoutEndedAt == nil && selected.workoutSavedAt == nil && selected.completedSets == 0
        let saved = mutate(date) { log in
            guard let exerciseIndex = log.exercises.firstIndex(where: { $0.id == exerciseID }),
                  let setIndex = log.exercises[exerciseIndex].sets.firstIndex(where: { $0.id == set.id }) else { return }
            var clean = set
            clean.weight = clean.weight.isFinite ? min(max(0, clean.weight), RecordLimits.maximumWeight) : 0
            clean.reps = min(max(0, clean.reps), RecordLimits.maximumReps)
            clean.durationSeconds = clean.durationSeconds.map { min(max(0, $0), RecordLimits.maximumSeconds) }
            if clean.durationSeconds != nil { clean.reps = 0 }
            if !(clean.durationSeconds.map { $0 > 0 } ?? (clean.reps > 0)) { clean.completed = false }
            let existing = log.exercises[exerciseIndex].sets[setIndex]
            if clean.validCompletion {
                if !existing.validCompletion {
                    clean.completedAt = clean.completedAt ?? Date()
                } else if clean.completedAt == nil {
                    clean.completedAt = existing.completedAt
                }
                if clean.actualRestSeconds == nil { clean.actualRestSeconds = existing.actualRestSeconds }
                if clean.activeWorkSeconds == nil { clean.activeWorkSeconds = existing.activeWorkSeconds }
            } else {
                clean.completedAt = nil
                clean.actualRestSeconds = nil
                clean.activeWorkSeconds = nil
            }
            if autoStart && clean.validCompletion { log.workoutStartedAt = Date(); log.workoutEndedAt = nil }
            // A late correction must not extend an already finished workout.
            if !correcting && (existing.completed != clean.completed || existing.weight != clean.weight || existing.reps != clean.reps || existing.durationSeconds != clean.durationSeconds) { log.workoutSavedAt = nil }
            log.exercises[exerciseIndex].sets[setIndex] = clean
        }
        if saved, autoStart { enqueueTrainingStartIfNeeded(for: date) }
        if saved, let originalSet { enqueueSetRecord(set, exerciseID: exerciseID, date: date, original: originalSet, correcting: correcting) }
        // BUILD178f #12：刚勾完的一组破了个人纪录 → 强震 + 撒花（手机勾选、灵动岛、手表记组都走这里）。
        if saved, !correcting, originalSet?.validCompletion != true, Calendar.current.isDateInToday(date),
           let record = BojiPersonalRecords.evaluate(state: state, date: date, exerciseID: exerciseID, setID: set.id) {
            BojiPRCenter.shared.celebrate(record)
        }
        return saved
    }

    /// v13 #6：为已完成的某一组落盘实测组间休息秒数（不改变完成状态或已确认时间戳，仅补充节奏数据）。
    func recordSetActualRest(_ seconds: Int, exerciseID: UUID, setID: UUID, on date: Date) {
        let clamped = max(5, min(1800, seconds))
        _ = mutate(date) { log in
            guard let exIdx = log.exercises.firstIndex(where: { $0.id == exerciseID }),
                  let setIdx = log.exercises[exIdx].sets.firstIndex(where: { $0.id == setID }),
                  log.exercises[exIdx].sets[setIdx].validCompletion else { return }
            log.exercises[exIdx].sets[setIdx].actualRestSeconds = clamped
        }
    }

    @discardableResult
    func setRecordingUnit(exerciseID: UUID, on date: Date, timed: Bool) -> Bool {
        guard log(for: date).trainingLog.exercises.contains(where: { $0.id == exerciseID }) else { return false }
        return mutate(date) { day in
            guard let index = day.exercises.firstIndex(where: { $0.id == exerciseID }) else { return }
            day.exercises[index].customUnit = timed ? "秒" : "次"
            for i in day.exercises[index].sets.indices where !day.exercises[index].sets[i].validCompletion {
                day.exercises[index].sets[i].durationSeconds = timed ? 30 : nil
                day.exercises[index].sets[i].reps = timed ? 0 : 10
                day.exercises[index].sets[i].weight = 0
                day.exercises[index].sets[i].actualEntered = false
            }
        }
    }

    func addSet(exerciseID: UUID, on date: Date) {
        guard log(for:date).trainingLog.exercises.contains(where: { $0.id == exerciseID }) else { message = "训练已切换，请重新打开。"; return }
        guard (log(for: date).exercises.first { $0.id == exerciseID }?.sets.count ?? 0) < 50 else { message = "每个动作最多记录 50 组。"; return }
        mutate(date) { log in
            guard let index = log.exercises.firstIndex(where: { $0.id == exerciseID }) else { return }
            log.workoutSavedAt = nil
            let ex = log.exercises[index]
            let previous = ex.sets.last
            // BUILD216 #13：实时训练中在已完成组后追加新组时，不把上一组重量/次数直接写进新组默认字段，
            // 由 WorkoutView 的「仅下一组预填」负责给紧邻的下一组预显，避免连点「添加一组」时后续多组被整列预填。
            let avoidMultiPrefill = (previous?.validCompletion == true) && !ClubDates.isFuture(date)
            var next = TrainingSet(
                weight: avoidMultiPrefill ? 0 : (previous?.weight ?? 0),
                reps: avoidMultiPrefill ? 0 : (previous?.reps ?? 10),
                durationSeconds: previous?.durationSeconds,
                actualEntered: false
            )
            if ex.effectiveUnilateral {
                next.unilateral = true
                if ex.effectiveSplitSides && next.durationSeconds == nil {
                    next.splitSides = true
                    next.leftWeight = avoidMultiPrefill ? 0 : (previous?.leftWeight ?? previous?.weight ?? 0)
                    next.leftReps = avoidMultiPrefill ? 0 : (previous?.leftReps ?? previous?.reps ?? 10)
                    next.rightWeight = avoidMultiPrefill ? 0 : (previous?.rightWeight ?? previous?.weight ?? 0)
                    next.rightReps = avoidMultiPrefill ? 0 : (previous?.rightReps ?? previous?.reps ?? 10)
                    next.leftCompleted = false
                    next.rightCompleted = false
                }
            }
            log.exercises[index].sets.append(next)
        }
    }

    /// v28：切换动作的单侧 / 单臂模式（默认同步单侧，容量自动按 ×2 计，PR 保持单侧重量）。
    func setExerciseUnilateral(exerciseID: UUID, on date: Date, enabled: Bool) {
        guard log(for: date).trainingLog.exercises.contains(where: { $0.id == exerciseID }) else { return }
        mutate(date) { log in
            guard let idx = log.exercises.firstIndex(where: { $0.id == exerciseID }) else { return }
            log.exercises[idx].isUnilateral = enabled
            log.exercises[idx].weightBasis = enabled ? .perSide : .total
            if !enabled { log.exercises[idx].splitSides = false }
            for i in log.exercises[idx].sets.indices {
                log.exercises[idx].sets[i].unilateral = enabled ? true : false
                if !enabled {
                    log.exercises[idx].sets[i].splitSides = nil
                    log.exercises[idx].sets[i].leftCompleted = nil
                    log.exercises[idx].sets[i].rightCompleted = nil
                }
            }
            BojiExerciseWeightPreferenceStore.saveBasis(enabled ? .perSide : .total, for: log.exercises[idx])
        }
    }

    /// v28：切换单侧动作的「分左右侧记录」模式（每组拆为配对左/右子行，总组数保持不变）。
    func setExerciseSplitSides(exerciseID: UUID, on date: Date, enabled: Bool) {
        guard log(for: date).trainingLog.exercises.contains(where: { $0.id == exerciseID }) else { return }
        mutate(date) { log in
            guard let idx = log.exercises.firstIndex(where: { $0.id == exerciseID }) else { return }
            if enabled {
                log.exercises[idx].isUnilateral = true
                if log.exercises[idx].loadMode == .weighted {
                    log.exercises[idx].weightBasis = .perSide
                }
            }
            log.exercises[idx].splitSides = enabled
            for i in log.exercises[idx].sets.indices {
                guard !log.exercises[idx].sets[i].isTimedOrCardio else { continue }
                if enabled {
                    let s = log.exercises[idx].sets[i]
                    log.exercises[idx].sets[i].unilateral = true
                    log.exercises[idx].sets[i].splitSides = true
                    if s.leftWeight == nil { log.exercises[idx].sets[i].leftWeight = s.weight }
                    if s.leftReps == nil { log.exercises[idx].sets[i].leftReps = s.reps }
                    if s.rightWeight == nil { log.exercises[idx].sets[i].rightWeight = s.weight }
                    if s.rightReps == nil { log.exercises[idx].sets[i].rightReps = s.reps }
                    if s.leftCompleted == nil { log.exercises[idx].sets[i].leftCompleted = s.completed }
                    if s.rightCompleted == nil { log.exercises[idx].sets[i].rightCompleted = s.completed }
                } else {
                    let s = log.exercises[idx].sets[i]
                    log.exercises[idx].sets[i].weight = s.effectiveWeight
                    log.exercises[idx].sets[i].reps = s.effectiveReps
                    log.exercises[idx].sets[i].splitSides = false
                    log.exercises[idx].sets[i].unilateral = log.exercises[idx].effectiveUnilateral ? true : nil
                }
            }
        }
    }

    /// v11 #13：切换自重动作是否记录附加负重（kg）。
    func setExerciseAddedWeight(exerciseID: UUID, on date: Date, enabled: Bool) {
        guard log(for: date).trainingLog.exercises.contains(where: { $0.id == exerciseID }) else { return }
        mutate(date) { log in
            guard let idx = log.exercises.firstIndex(where: { $0.id == exerciseID }) else { return }
            log.exercises[idx].useAddedWeight = enabled
            if !enabled {
                for i in log.exercises[idx].sets.indices where !log.exercises[idx].sets[i].validCompletion {
                    log.exercises[idx].sets[i].weight = 0
                }
            }
        }
    }

    /// v18.4：切换单动作重量单位（kg / lbs），底层数值保持 kg 无损换算，并记住该动作的常用单位。
    func setExerciseWeightUnit(exerciseID: UUID, on date: Date, unit: ExerciseWeightUnit) {
        guard log(for: date).trainingLog.exercises.contains(where: { $0.id == exerciseID }) else { return }
        mutate(date) { log in
            guard let idx = log.exercises.firstIndex(where: { $0.id == exerciseID }) else { return }
            log.exercises[idx].weightUnit = unit
            BojiExerciseWeightPreferenceStore.saveUnit(unit, for: log.exercises[idx])
        }
    }

    /// v18.4：切换单动作计重口径（单只/每边 ×2 vs 总重），并记住该动作的常用口径。
    func setExerciseWeightBasis(exerciseID: UUID, on date: Date, basis: ExerciseWeightBasis) {
        guard log(for: date).trainingLog.exercises.contains(where: { $0.id == exerciseID }) else { return }
        mutate(date) { log in
            guard let idx = log.exercises.firstIndex(where: { $0.id == exerciseID }) else { return }
            log.exercises[idx].weightBasis = basis
            if basis == .total && (log.exercises[idx].effectiveUnilateral || log.exercises[idx].effectiveSplitSides) {
                log.exercises[idx].isUnilateral = false
                log.exercises[idx].splitSides = false
                for i in log.exercises[idx].sets.indices {
                    let s = log.exercises[idx].sets[i]
                    if s.splitSides == true {
                        log.exercises[idx].sets[i].weight = s.effectiveWeight
                        log.exercises[idx].sets[i].reps = s.effectiveReps
                    }
                    log.exercises[idx].sets[i].unilateral = false
                    log.exercises[idx].sets[i].splitSides = nil
                    log.exercises[idx].sets[i].leftCompleted = nil
                    log.exercises[idx].sets[i].rightCompleted = nil
                }
            }
            BojiExerciseWeightPreferenceStore.saveBasis(basis, for: log.exercises[idx])
        }
    }

    func restoreWorkoutPause(on date: Date) {
        let day = log(for: date)
        guard let owner = editingAccountID, let id = day.activeWorkoutSessionID,
              let session = day.workoutSessions?.first(where: { $0.id == id }), let state = WorkoutPauseState.from(session) else { return }
        WorkoutPauseService.shared.adopt(state, owner: owner, date: date)
    }

    @discardableResult
    func setWorkoutPaused(_ paused: Bool, on date: Date, now: Date = Date()) -> Bool {
        let day = log(for: date)
        guard let owner = editingAccountID, let id = day.activeWorkoutSessionID,
              let session = day.workoutSessions?.first(where: { $0.id == id }),
              let start = session.startedAt, session.endedAt == nil else { return false }
        guard !paused || (session.pauseIntervals ?? []).count < 256 else { message = "本场暂停次数过多，请结束并保存当前训练。"; return false }
        guard mutate(date, edit: { log in
            guard let index = log.workoutSessions?.firstIndex(where: { $0.id == id }) else { return }
            var intervals = log.workoutSessions?[index].pauseIntervals ?? []
            if paused {
                if intervals.last?.end != nil || intervals.isEmpty { intervals.append(WorkoutPauseInterval(start: now, end: nil)) }
            } else if let last = intervals.indices.last, intervals[last].end == nil { intervals[last].end = now }
            log.workoutSessions?[index].pauseIntervals = intervals
        }) else { return false }
        if paused, let end = ClubRestStorage.deadline(owner: owner, date: date, sessionID: id, unfinished: true, now: now) {
            ClubRestStorage.savePaused(max(0, end.timeIntervalSince(now)), owner: owner, date: date, sessionID: id)
            ClubRestStorage.save(nil, owner: owner, date: date, sessionID: id)
        } else if !paused, let remaining = ClubRestStorage.pausedRemaining(owner: owner, date: date, sessionID: id, unfinished: true) {
            ClubRestStorage.savePaused(nil, owner: owner, date: date, sessionID: id)
            ClubRestStorage.save(now.addingTimeInterval(remaining), owner: owner, date: date, sessionID: id)
        }
        return WorkoutPauseService.shared.setPaused(paused, owner: owner, date: date, sessionID: id, startedAt: start, now: now)
    }

    func watchOwnsHealthWorkout(on date: Date, sessionID: UUID?) -> Bool {
        let day = log(for: date)
        guard let id = sessionID ?? day.activeWorkoutSessionID else { return false }
        return day.workoutSessions?.first(where: { $0.id == id })?.watchImportID != nil
    }

    /// v17 P2-01：手表端发起或首组回传绑定场次时，将手表真实开练时间同步到手机场次，
    /// 避免手机端在首组完成时才以当前时刻 autoStart 导致首组前时长漏计；若手机本就更早开始则保留更早时间。
    func recordWatchWorkoutStart(at startedAt: Date, sessionID: UUID?, on date: Date) {
        guard !ClubDates.isFuture(date), memberWritesAllowed else { return }
        let now = Date()
        let clampedStart = min(startedAt, now)
        var newlyStarted = false
        let saved = mutate(date) { day in
            day.plannedMoveDestination = nil
            if !day.exercises.isEmpty { WorkoutSessions.initialize(&day) }
            WorkoutSessions.synchronize(&day)
            let matchedSessionID = sessionID.flatMap { id in
                day.workoutSessions?.contains(where: { $0.id == id && $0.cancelledAt == nil }) == true ? id : nil
            }
            let targetID = matchedSessionID ?? day.activeWorkoutSessionID
            guard let targetID,
                  var sessions = day.workoutSessions,
                  let idx = sessions.firstIndex(where: { $0.id == targetID && $0.cancelledAt == nil }) else { return }
            if let existingStart = sessions[idx].startedAt {
                guard clampedStart < existingStart else { return }
                sessions[idx].startedAt = clampedStart
            } else {
                sessions[idx].startedAt = clampedStart
                sessions[idx].endedAt = nil
                newlyStarted = true
            }
            day.workoutSessions = sessions
            WorkoutSessions.restoreActiveFields(&day)
        }
        if saved, newlyStarted { enqueueTrainingStartIfNeeded(for: date) }
    }

    /// v17 P1-03：为手表端补回的已删动作/已删组生成确定性且不命中云端删除墓碑的新 UUID，
    /// 既防止 CloudMerge 再次过滤补回实绩，又保证同一场次重复回传时严格幂等。
    private static func recoveredWatchID(importID: UUID, originalID: UUID) -> UUID {
        let a = importID.uuid
        let b = originalID.uuid
        var b0 = a.0 ^ b.0 ^ 0x57
        let b1 = a.1 ^ b.1 ^ 0x41
        let b2 = a.2 ^ b.2 ^ 0x54
        let b3 = a.3 ^ b.3 ^ 0x43
        let b4 = a.4 ^ b.4 ^ 0x48
        let b5 = a.5 ^ b.5 ^ 0x52
        let b6 = ((a.6 ^ b.6) & 0x0F) | 0x40
        let b7 = a.7 ^ b.7 ^ 0x45
        let b8 = ((a.8 ^ b.8) & 0x3F) | 0x80
        let b9 = a.9 ^ b.9 ^ 0x43
        let b10 = a.10 ^ b.10 ^ 0x4F
        let b11 = a.11 ^ b.11 ^ 0x56
        let b12 = a.12 ^ b.12 ^ 0x45
        let b13 = a.13 ^ b.13 ^ 0x52
        let b14 = a.14 ^ b.14 ^ 0x59
        let b15 = a.15 ^ b.15 ^ 0x31
        let candidate = UUID(uuid: (b0, b1, b2, b3, b4, b5, b6, b7, b8, b9, b10, b11, b12, b13, b14, b15))
        if candidate == originalID {
            b0 ^= 0xFF
            return UUID(uuid: (b0, b1, b2, b3, b4, b5, b6, b7, b8, b9, b10, b11, b12, b13, b14, b15))
        }
        return candidate
    }

    /// 手表点击结束训练后，即使手机处于锁屏/后台，也立即同步结束当天对应场次，确保灵动岛和手机训练状态一致收尾。
    @discardableResult
    func finishWorkoutFromWatch(sessionID: UUID?, endedAt: Date, on date: Date) -> UUID? {
        guard !ClubDates.isFuture(date), memberWritesAllowed else { return nil }
        var finishedSessionID: UUID?
        let now = endedAt
        _ = mutate(date) { day in
            if !day.exercises.isEmpty { WorkoutSessions.initialize(&day) }
            WorkoutSessions.synchronize(&day)
            guard var sessions = day.workoutSessions else { return }
            let idx: Int? = {
                if let sessionID, let match = sessions.firstIndex(where: { $0.id == sessionID && $0.cancelledAt == nil }) {
                    return match
                }
                if let active = day.activeWorkoutSessionID,
                   let match = sessions.firstIndex(where: { $0.id == active && $0.cancelledAt == nil && $0.savedAt == nil }) {
                    return match
                }
                return sessions.lastIndex(where: { $0.cancelledAt == nil && $0.startedAt != nil && $0.savedAt == nil })
            }()
            guard let idx else { return }
            if sessions[idx].startedAt == nil { sessions[idx].startedAt = now }
            if sessions[idx].endedAt == nil { sessions[idx].endedAt = now }
            if sessions[idx].savedAt == nil { sessions[idx].savedAt = now }
            if let lastPause = sessions[idx].pauseIntervals?.indices.last,
               sessions[idx].pauseIntervals?[lastPause].end == nil {
                sessions[idx].pauseIntervals?[lastPause].end = now
            }
            day.workoutSessions = sessions
            day.activeWorkoutSessionID = sessions[idx].id
            WorkoutSessions.restoreActiveFields(&day)
            finishedSessionID = sessions[idx].id
        }
        return finishedSessionID
    }

    /// 手表端主动开始训练（今日计划 / 训练包 / 跑步有氧）后，在手机端实时建立或激活对应场次，让手机同步进入训练页。
    @discardableResult
    func startLiveWatchWorkout(_ draft: BojiWatchWorkoutResult, on date: Date) -> UUID? {
        guard !ClubDates.isFuture(date), memberWritesAllowed else { return nil }
        if let existingSessionID = draft.sessionID {
            recordWatchWorkoutStart(at: draft.startedAt, sessionID: existingSessionID, on: date)
            return existingSessionID
        }
        let targetID = draft.id
        let clampedStart = min(draft.startedAt, Date())
        var resolvedID: UUID?
        let saved = mutate(date) { day in
            day.plannedMoveDestination = nil
            if !day.exercises.isEmpty { WorkoutSessions.initialize(&day) }
            WorkoutSessions.synchronize(&day)
            if var sessions = day.workoutSessions,
               let idx = sessions.firstIndex(where: { $0.id == targetID && $0.cancelledAt == nil }) {
                if sessions[idx].startedAt == nil { sessions[idx].startedAt = clampedStart }
                day.workoutSessions = sessions
                day.activeWorkoutSessionID = targetID
                WorkoutSessions.restoreActiveFields(&day)
                resolvedID = targetID
                return
            }
            guard (day.workoutSessions?.count ?? 0) < 8 else { return }
            if let machine = draft.run?.indoorMachine {
                guard day.exercises.count < 30 else { return }
                let placeholder = TrainingSet(reps: 0, durationSeconds: 0, cardioMachine: machine.rawValue, actualEntered: false)
                day.exercises.append(Exercise(name: machine.title, muscle: "有氧", sets: [placeholder],
                                              libraryID: machine.libraryID, equipment: machine.title, workoutSessionID: targetID, origin: .imported))
            } else if let run = draft.run {
                guard day.exercises.count < 30 else { return }
                let placeholderSet = TrainingSet(
                    weight: 0,
                    reps: 0,
                    completed: false,
                    durationSeconds: 0,
                    runMode: run == .outdoor ? BojiRunMode.outdoor.rawValue : BojiRunMode.treadmill.rawValue,
                    runTrackID: draft.id,
                    actualEntered: false
                )
                let cardioEx = Exercise(
                    id: UUID(),
                    name: draft.title.isEmpty ? (run == .outdoor ? "户外跑步" : "跑步机") : draft.title,
                    muscle: "有氧",
                    sets: [placeholderSet],
                    equipment: run == .outdoor ? "户外 GPS" : "跑步机",
                    workoutSessionID: targetID
                )
                day.exercises.append(cardioEx)
            } else {
                guard !draft.exercises.isEmpty, day.exercises.count + draft.exercises.count <= 30 else { return }
                day.exercises += draft.exercises.map { exercise in
                    let sets = (exercise.setTargets ?? []).map { target in
                        TrainingSet(id: target.id, weight: target.weight, reps: target.reps,
                                    durationSeconds: target.durationSeconds, actualEntered: false,
                                    setKind: target.kind.flatMap(TrainingSetKind.init(rawValue:)),
                                    unilateral: target.isSplit ? true : nil, splitSides: target.isSplit ? true : nil,
                                    leftWeight: target.leftWeight, leftReps: target.leftReps,
                                    rightWeight: target.rightWeight, rightReps: target.rightReps)
                    }
                    var built = Exercise(id: exercise.id, name: exercise.name, muscle: exercise.muscle, sets: sets,
                                         libraryID: exercise.libraryID, planID: exercise.packID, workoutSessionID: targetID,
                                         customExerciseID: exercise.customID, restSeconds: exercise.restSeconds,
                                         origin: exercise.packID == nil ? nil : .pack, packID: exercise.packID,
                                         weightUnit: exercise.weightUnit.flatMap(ExerciseWeightUnit.init(rawValue:)),
                                         weightBasis: exercise.weightBasis.flatMap(ExerciseWeightBasis.init(rawValue:)))
                    BojiExerciseWeightPreferenceStore.applyDefaults(to: &built)
                    return built
                }
            }
            var sessions = day.workoutSessions ?? []
            var session = WorkoutSession(id: targetID)
            if draft.run?.indoorMachine != nil { session.sessionKind = .indoorCardio }
            session.startedAt = clampedStart
            sessions.append(session)
            day.workoutSessions = sessions
            day.activeWorkoutSessionID = targetID
            WorkoutSessions.restoreActiveFields(&day)
            resolvedID = targetID
        }
        if saved, resolvedID != nil {
            enqueueTrainingStartIfNeeded(for: date)
        }
        return resolvedID
    }

    func importWatchIndoorCardio(_ result: BojiWatchWorkoutResult, on date: Date) -> Bool {
        guard !ClubDates.isFuture(date), memberWritesAllowed else { return false }
        var day = log(for: date)
        if day.workoutSessions?.contains(where: { $0.watchImportID == result.id }) == true { return true }
        guard day.mergeWatchIndoorCardio(result) else { return false }
        return mutate(date) { $0 = day }
    }

    /// BUILD213 #4：手表的室内有氧结果已经先入账、手机有氧页（手表主导）后收尾时，
    /// 把手机上调的坡度 / 速度分段和算出的爬升、距离补进那一条记录。还没入账的不用管，结果到达时会自己并进去。
    @discardableResult
    func applyWatchCardioOverlay(_ overlay: BojiWatchCardioOverlay, on date: Date) -> Bool {
        guard !ClubDates.isFuture(date), memberWritesAllowed else { return false }
        var day = log(for: date)
        let ids: Set<UUID> = [overlay.sessionID, overlay.draftID]
        guard var sessions = day.workoutSessions,
              let index = sessions.firstIndex(where: { ids.contains($0.id) && $0.watchImportID != nil && $0.cancelledAt == nil }),
              let detail = sessions[index].cardioDetail else { return false }
        let merged = overlay.applied(to: detail)
        guard merged != detail else { return false }
        let sessionID = sessions[index].id
        sessions[index].cardioDetail = merged
        day.workoutSessions = sessions
        if let ex = day.exercises.firstIndex(where: { exercise in
            exercise.workoutSessionID == sessionID && exercise.sets.count == 1
                && exercise.sets[0].cardioMachine == overlay.machine.rawValue
        }) {
            let old = day.exercises[ex].sets[0]
            var set = merged.completedSet
            set.id = old.id
            set.completedAt = old.completedAt
            day.exercises[ex].sets = [set]
        }
        return mutate(date) { $0 = day }
    }

    func importWatchStrengthWorkout(_ result: BojiWatchWorkoutResult, on date: Date) -> Bool {
        guard !ClubDates.isFuture(date), let end = result.endedAt,
              end >= result.startedAt, memberWritesAllowed else { return false }
        var day = log(for: date)
        if !day.exercises.isEmpty { WorkoutSessions.initialize(&day) }
        WorkoutSessions.synchronize(&day)
        if day.workoutSessions?.contains(where: { $0.watchImportID == result.id }) == true { return true }
        // 训练包场次的 id 和结果 id 相同：手表的结束事件会先把它的 savedAt 写上，但那只说明「结束了」，
        // 不说明整场结果已经导入。结果里还有手机没有的组时必须继续往下导入——
        // 实时同步时被拒的那些组靠这一步补回来（回执里也承诺了「训练结束后会随整场结果补传」）。
        let savedByEndEvent = day.workoutSessions?.contains(where: { $0.id == result.id && $0.savedAt != nil }) == true
        if savedByEndEvent, result.completed.allSatisfy({ event in
            day.exercises.contains(where: { $0.sets.contains(where: { $0.id == event.setID && $0.validCompletion }) })
        }) {
            return true
        }
        let sessionID = result.sessionID ?? result.id
        let existing = day.workoutSessions?.first(where: { $0.id == sessionID && $0.cancelledAt == nil })
        if result.sessionID != nil && existing == nil { return false }
        if existing == nil {
            guard (day.workoutSessions?.count ?? 0) < 8,
                  day.exercises.count + result.exercises.count <= 30 else { return false }
            day.exercises += result.exercises.map { exercise in
                let sets = (exercise.setTargets ?? []).map { target in
                    TrainingSet(id: target.id, weight: target.weight, reps: target.reps,
                                durationSeconds: target.durationSeconds, actualEntered: false,
                                setKind: target.kind.flatMap(TrainingSetKind.init(rawValue:)),
                                unilateral: target.isSplit ? true : nil, splitSides: target.isSplit ? true : nil,
                                leftWeight: target.leftWeight, leftReps: target.leftReps,
                                rightWeight: target.rightWeight, rightReps: target.rightReps)
                }
                var built = Exercise(id: exercise.id, name: exercise.name, muscle: exercise.muscle, sets: sets,
                                     libraryID: exercise.libraryID, planID: exercise.packID, workoutSessionID: sessionID,
                                     customExerciseID: exercise.customID, restSeconds: exercise.restSeconds,
                                     origin: exercise.packID == nil ? nil : .pack, packID: exercise.packID,
                                     weightUnit: exercise.weightUnit.flatMap(ExerciseWeightUnit.init(rawValue:)),
                                     weightBasis: exercise.weightBasis.flatMap(ExerciseWeightBasis.init(rawValue:)))
                BojiExerciseWeightPreferenceStore.applyDefaults(to: &built)
                return built
            }
        }
        var changes: [(exerciseID: UUID, updated: TrainingSet, original: TrainingSet)] = []
        var recoveredExerciseIndices: [UUID: Int] = [:]
        var unappliedCount = 0
        for event in result.completed {
            let ex: Int
            let exerciseWasRecovered: Bool
            if let existingEx = day.exercises.firstIndex(where: { $0.id == event.exerciseID && $0.workoutSessionID == sessionID }) {
                ex = existingEx
                exerciseWasRecovered = false
            } else if let recoveredIdx = recoveredExerciseIndices[event.exerciseID] {
                ex = recoveredIdx
                exerciseWasRecovered = true
            } else if let sourceEx = result.exercises.first(where: { $0.id == event.exerciseID }),
                      day.exercises.count < 30 {
                // P1-03：手机端中途删掉动作后，从手表携带的动作定义以非墓碑新 ID 补建，确保实绩不丢失且云合并后留存。
                let recoveredExID = Self.recoveredWatchID(importID: result.id, originalID: event.exerciseID)
                var rebuilt = Exercise(
                    id: recoveredExID,
                    name: sourceEx.name,
                    muscle: sourceEx.muscle,
                    sets: [],
                    libraryID: sourceEx.libraryID,
                    planID: sourceEx.packID,
                    workoutSessionID: sessionID,
                    customExerciseID: sourceEx.customID,
                    restSeconds: sourceEx.restSeconds,
                    origin: sourceEx.packID == nil ? nil : .pack,
                    packID: sourceEx.packID,
                    weightUnit: sourceEx.weightUnit.flatMap(ExerciseWeightUnit.init(rawValue:)),
                    weightBasis: sourceEx.weightBasis.flatMap(ExerciseWeightBasis.init(rawValue:))
                )
                BojiExerciseWeightPreferenceStore.applyDefaults(to: &rebuilt)
                day.exercises.append(rebuilt)
                ex = day.exercises.count - 1
                recoveredExerciseIndices[event.exerciseID] = ex
                exerciseWasRecovered = true
            } else {
                unappliedCount += 1
                continue
            }

            let recoveredSetID = Self.recoveredWatchID(importID: result.id, originalID: event.setID)
            let setIndex: Int
            let appendedNewSet: Bool
            if let existingIndex = day.exercises[ex].sets.firstIndex(where: { $0.id == event.setID }) {
                setIndex = existingIndex
                appendedNewSet = false
            } else if let existingRecoveredIndex = day.exercises[ex].sets.firstIndex(where: { $0.id == recoveredSetID }) {
                setIndex = existingRecoveredIndex
                appendedNewSet = false
            } else {
                guard day.exercises[ex].sets.count < 50 else {
                    unappliedCount += 1
                    continue
                }
                let isTombstoned = (day.exercises[ex].deletedSetIDs ?? []).contains {
                    $0.caseInsensitiveCompare(event.setID.uuidString) == .orderedSame
                }
                // P1-03：若原 setID 已写入 deletedSetIDs 或动作本身被补建，改用非墓碑确定性新 ID，防止云端合并再次过滤。
                let targetSetID = (isTombstoned || exerciseWasRecovered) ? recoveredSetID : event.setID
                let placeholder = TrainingSet(
                    id: targetSetID,
                    weight: event.weight,
                    reps: event.durationSeconds == nil ? max(1, event.reps) : 0,
                    completed: false,
                    durationSeconds: event.durationSeconds,
                    actualEntered: false
                )
                day.exercises[ex].sets.append(placeholder)
                setIndex = day.exercises[ex].sets.count - 1
                appendedNewSet = true
            }
            let original = day.exercises[ex].sets[setIndex]
            guard original.shouldApplyWatchResult(event) else { continue }
            var set = original
            set.applyWatchResult(event)
            guard set.validCompletion, RecordLimits.valid(set) else {
                if appendedNewSet { day.exercises[ex].sets.remove(at: setIndex) }
                unappliedCount += 1
                continue
            }
            day.exercises[ex].sets[setIndex] = set
            changes.append((day.exercises[ex].id, set, original))
        }
        // P1-03：只要存在未能入账的手表实绩，不得回执整场成功以免手表删除待同步副本。
        guard unappliedCount == 0 else { return false }
        guard day.exercises.contains(where: { $0.workoutSessionID == sessionID && $0.sets.contains(where: \.validCompletion) }) else {
            // 手表上这场一组都没记：手机上不留一个结束不了、也舍弃不了的空场次。
            if result.completed.isEmpty { _ = resolveEmptyEndedSession(sessionID, on: date) }
            return result.completed.isEmpty
        }
        var session = existing ?? WorkoutSession(id: sessionID)
        // P2-01：若手机端此前因首组自动开练记录了较晚的 startedAt，则回退对齐手表更早的实际开练时刻；若手机更早开练则保留原值。
        session.startedAt = session.startedAt.map { min($0, result.startedAt) } ?? result.startedAt
        session.endedAt = session.endedAt ?? end
        session.savedAt = session.savedAt ?? end
        session.watchImportID = result.id
        if let index = session.pauseIntervals?.indices.last,
           let lastPause = session.pauseIntervals?[index], lastPause.end == nil {
            session.pauseIntervals?[index].end = max(lastPause.start, end)
        }
        if let pauses = result.pauseIntervals, !pauses.isEmpty {
            let start = session.startedAt ?? result.startedAt
            let stop = session.endedAt ?? end
            let existingPauses = (session.pauseIntervals ?? []).compactMap { pause -> BojiWatchPauseInterval? in
                guard let ended = pause.end else { return nil }
                return BojiWatchPauseInterval(start: pause.start, end: ended)
            }
            session.pauseIntervals = (existingPauses + pauses).sorted { $0.start < $1.start }.reduce(into: [WorkoutPauseInterval]()) { intervals, pause in
                let lower = max(start, pause.start)
                let upper = min(stop, pause.end)
                guard upper > lower else { return }
                if let last = intervals.indices.last, let previousEnd = intervals[last].end, lower <= previousEnd {
                    intervals[last].end = max(previousEnd, upper)
                } else {
                    intervals.append(WorkoutPauseInterval(start: lower, end: upper))
                }
            }
        }
        var sessions = day.workoutSessions ?? []
        if let index = sessions.firstIndex(where: { $0.id == sessionID }) { sessions[index] = session }
        else { sessions.append(session) }
        day.workoutSessions = sessions
        if day.activeWorkoutSessionID == nil || (!day.bojiActiveSessionInProgress && !day.bojiActiveSessionHasPendingPlan) {
            day.activeWorkoutSessionID = sessionID
        }
        WorkoutSessions.restoreActiveFields(&day)
        let snapshot = day
        guard mutate(date, edit: { $0 = snapshot }) else { return false }
        if day.activeWorkoutSessionID == sessionID {
            for change in changes {
                enqueueSetRecord(change.updated, exerciseID: change.exerciseID, date: date,
                                 original: change.original, correcting: existing?.savedAt != nil)
            }
            enqueueTrainingFinishIfNeeded(for: date, now: end)
            if let owner = editingAccountID {
                ClubRestStorage.save(nil, owner: owner, date: date, sessionID: sessionID)
                ClubRestStorage.savePaused(nil, owner: owner, date: date, sessionID: sessionID)
            }
            BojiRestAlertEngine.shared.stop()
            BojiAppModel.shared.notifications.cancelRestReminder()
        }
        return true
    }

    @discardableResult
    func saveWorkout(on date: Date, now: Date = Date(), customDurationMinutes: Int? = nil) -> Bool {
        guard !ClubDates.isFuture(date,now:now) else { message = "未来训练只能保存计划，不能确认完成。"; return false }
        guard log(for: date).trainingLog.completedSets > 0 else { message = "至少完成一组后才能确认本次训练。"; return false }
        guard mutate(date, edit: {
            $0.workoutSavedAt = now
            if let mins = customDurationMinutes, mins > 0 {
                let clamped = max(1, min(720, mins))
                let targetEnd = now
                let targetStart = targetEnd.addingTimeInterval(-TimeInterval(clamped * 60))
                $0.workoutStartedAt = targetStart
                $0.workoutEndedAt = targetEnd
                if let id = $0.activeWorkoutSessionID, let index = $0.workoutSessions?.firstIndex(where: { $0.id == id }) {
                    $0.workoutSessions?[index].startedAt = targetStart
                    $0.workoutSessions?[index].endedAt = targetEnd
                    $0.workoutSessions?[index].pauseIntervals = nil
                }
            } else {
                if let id = $0.activeWorkoutSessionID, let index = $0.workoutSessions?.firstIndex(where: { $0.id == id }),
                   let last = $0.workoutSessions?[index].pauseIntervals?.indices.last,
                   let pause = $0.workoutSessions?[index].pauseIntervals?[last], pause.end == nil {
                    let cutoff = min($0.workoutEndedAt ?? now, now)
                    if cutoff >= pause.start { $0.workoutSessions?[index].pauseIntervals?[last].end = cutoff }
                }
                if $0.workoutEndedAt == nil && WorkoutTiming.hasRecentStart($0,on:date,now:now) {
                    $0.workoutEndedAt = now
                }
            }
        }) else { return false }
        enqueueTrainingFinishIfNeeded(for: date, now: now)
        return true
    }

    /// 撤销误点的「结束训练」，恢复本场计时与记组状态（保留原 startedAt 与已完成组数）。
    @discardableResult
    func reopenWorkoutSession(sessionID: UUID, on date: Date) -> Bool {
        guard !ClubDates.isFuture(date) else { return false }
        return mutate(date) { day in
            WorkoutSessions.initialize(&day)
            if let index = day.workoutSessions?.firstIndex(where: { $0.id == sessionID }) {
                day.workoutSessions?[index].endedAt = nil
                day.workoutSessions?[index].savedAt = nil
                day.activeWorkoutSessionID = sessionID
                WorkoutSessions.restoreActiveFields(&day)
            } else {
                day.workoutEndedAt = nil
                day.workoutSavedAt = nil
            }
        }
    }

    /// 舍弃进行中的训练：清零本场计时、暂停区间与已勾选进度，关闭灵动岛；若当天有计划安排则保留原计划动作，否则清空临时会话。
    @discardableResult
    func discardActiveWorkout(on date: Date) -> Bool {
        guard !ClubDates.isFuture(date) else { return false }
        let owner = editingAccountID
        let currentDay = log(for: date)
        let activeSessionID = currentDay.activeWorkoutSessionID
        let dateKey = ClubDates.key(date)
        // v28 P1-6：只按当前场次内是否有「来自计划」的动作决定是否保留动作，避免多开的第 2 场自由训练被误当成计划删不掉！
        let hasPlan = currentDay.trainingLog.exercises.contains(where: { PlanMembership.isPlanned($0, day: currentDay, dateKey: dateKey) })
        let runTrackIDsToRemove = currentDay.trainingLog.exercises.flatMap(\.sets).compactMap(\.runTrackID)
        let saved = mutate(date) { day in
            let targetSessionID = day.activeWorkoutSessionID
            if hasPlan {
                for i in day.exercises.indices where targetSessionID == nil || day.exercises[i].workoutSessionID == targetSessionID {
                    for j in day.exercises[i].sets.indices {
                        day.exercises[i].sets[j].completed = false
                        day.exercises[i].sets[j].actualEntered = false
                    }
                }
                day.workoutStartedAt = nil
                day.workoutEndedAt = nil
                day.workoutSavedAt = nil
                day.linkedDeviceWorkoutID = nil
                if let targetSessionID, let idx = day.workoutSessions?.firstIndex(where: { $0.id == targetSessionID }) {
                    day.workoutSessions?[idx].startedAt = nil
                    day.workoutSessions?[idx].endedAt = nil
                    day.workoutSessions?[idx].savedAt = nil
                    day.workoutSessions?[idx].pauseIntervals = nil
                    day.workoutSessions?[idx].linkedDeviceWorkoutID = nil
                }
            } else {
                let removedExerciseIDs = day.exercises.filter { targetSessionID == nil || $0.workoutSessionID == targetSessionID }.map(\.id.uuidString)
                day.exercises.removeAll { targetSessionID == nil || $0.workoutSessionID == targetSessionID }
                self.state.deletedExerciseIDs = Array(Set((self.state.deletedExerciseIDs ?? []) + removedExerciseIDs)).sorted()
                if let targetSessionID {
                    day.workoutSessions?.removeAll { $0.id == targetSessionID }
                    day.deletedWorkoutSessionIDs = Array(Set((day.deletedWorkoutSessionIDs ?? []) + [targetSessionID.uuidString.lowercased()])).sorted()
                }
                if day.workoutSessions?.isEmpty != false {
                    day.workoutSessions = []
                    day.activeWorkoutSessionID = nil
                    day.workoutStartedAt = nil
                    day.workoutEndedAt = nil
                    day.workoutSavedAt = nil
                    day.linkedDeviceWorkoutID = nil
                } else {
                    day.activeWorkoutSessionID = day.workoutSessions?.last(where: { $0.cancelledAt == nil })?.id
                    WorkoutSessions.restoreActiveFields(&day)
                }
            }
        }
        guard saved else { return false }
        for tid in runTrackIDsToRemove { BojiRunTrackStore.shared.deleteRecord(id: tid) }
        if let owner {
            ClubRestStorage.save(nil, owner: owner, date: date, sessionID: activeSessionID)
            ClubRestStorage.savePaused(nil, owner: owner, date: date, sessionID: activeSessionID)
            // v28 P1-6：彻底清空暂停累计时间，避免重新开始时计时继承脏数据。
            WorkoutPauseService.shared.clear(owner: owner, date: date)
        }
        TrainingActivityService.shared.end()
        return true
    }

    /// 一场「已结束、没保存、一组都没完成」的场次：手表上开了没记就结束，或记了的组没能在手机入账，都会留下它。
    /// 留着的话训练页既不能结束（0 组时按钮禁用），也没有舍弃入口。处理方式和手动舍弃一致：
    /// 场次里有计划安排的动作就回到「未开始」，临时场次（训练包 / 跑步占位）整场删掉。
    /// 不是这种场次时什么都不做，返回 false。
    ///
    /// keepSession：之后还可能有手表的整场结果回来（按时间触发的清理）。这时一律只复位、不删除——
    /// 删掉的话，晚到的结果要么被拒（带场次 id 的），要么重建之后又被云端的删除标记删掉。
    @discardableResult
    func resolveEmptyEndedSession(_ id: UUID, on date: Date, keepSession: Bool = false) -> Bool {
        let dateKey = ClubDates.key(date)
        let currentDay = log(for: date)
        guard !ClubDates.isFuture(date),
              let session = currentDay.workoutSessions?.first(where: { $0.id == id && $0.cancelledAt == nil }),
              session.endedAt != nil, session.savedAt == nil,
              !currentDay.exercises.contains(where: {
                  $0.workoutSessionID == id && $0.sets.contains(where: \.validCompletion)
              }) else { return false }
        // 跑步占位动作（带 runTrackID 的组）没有 origin / planID，在有计划的当天会被旧数据规则误判成「计划动作」，
        // 这里排除掉：空的跑步占位场次应该整场删掉，而不是留下一条 0 秒的占位。
        let hasPlan = keepSession || currentDay.exercises.contains(where: {
            $0.workoutSessionID == id
                && !$0.sets.contains(where: { $0.runTrackID != nil })
                && PlanMembership.isPlanned($0, day: currentDay, dateKey: dateKey)
        })
        let wasActive = currentDay.activeWorkoutSessionID == id
        let saved = mutate(date) { day in
            guard let index = day.workoutSessions?.firstIndex(where: { $0.id == id }) else { return }
            if hasPlan {
                for exerciseIndex in day.exercises.indices where day.exercises[exerciseIndex].workoutSessionID == id {
                    for setIndex in day.exercises[exerciseIndex].sets.indices {
                        day.exercises[exerciseIndex].sets[setIndex].completed = false
                        day.exercises[exerciseIndex].sets[setIndex].actualEntered = false
                    }
                }
                day.workoutSessions?[index].startedAt = nil
                day.workoutSessions?[index].endedAt = nil
                day.workoutSessions?[index].savedAt = nil
                day.workoutSessions?[index].pauseIntervals = nil
                day.workoutSessions?[index].linkedDeviceWorkoutID = nil
                // WorkoutSessions.synchronize 每次保存都会把「天」级别的计时写回当前场次。
                // 这场如果是当前场次，天级别的也要一起清（和手动舍弃 discardActiveWorkout 一致），否则等于没清。
                if day.activeWorkoutSessionID == id {
                    day.workoutStartedAt = nil
                    day.workoutEndedAt = nil
                    day.workoutSavedAt = nil
                    day.linkedDeviceWorkoutID = nil
                }
            } else {
                let removedExerciseIDs = day.exercises.filter { $0.workoutSessionID == id }.map(\.id.uuidString)
                day.exercises.removeAll { $0.workoutSessionID == id }
                self.state.deletedExerciseIDs = Array(Set((self.state.deletedExerciseIDs ?? []) + removedExerciseIDs)).sorted()
                day.workoutSessions?.removeAll { $0.id == id }
                day.deletedWorkoutSessionIDs = Array(Set((day.deletedWorkoutSessionIDs ?? []) + [id.uuidString.lowercased()])).sorted()
                if day.exercises.isEmpty {
                    day.planCycle = nil
                    day.trainingClearedAt = Date()
                }
                if day.workoutSessions?.isEmpty != false {
                    day.workoutSessions = []
                    day.activeWorkoutSessionID = nil
                    day.workoutStartedAt = nil
                    day.workoutEndedAt = nil
                    day.workoutSavedAt = nil
                    day.linkedDeviceWorkoutID = nil
                } else if day.activeWorkoutSessionID == id {
                    day.activeWorkoutSessionID = day.workoutSessions?.last(where: { $0.cancelledAt == nil })?.id
                    WorkoutSessions.restoreActiveFields(&day)
                }
            }
        }
        guard saved else { return false }
        // 只动过「当前场次」时才收尾计时和灵动岛，和手动舍弃一致；删的是旁边另一场时不碰正在进行的这场。
        if wasActive {
            if let owner = editingAccountID { WorkoutPauseService.shared.clear(owner: owner, date: date) }
            TrainingActivityService.shared.end()
        }
        if let owner = editingAccountID {
            ClubRestStorage.save(nil, owner: owner, date: date, sessionID: id)
            ClubRestStorage.savePaused(nil, owner: owner, date: date, sessionID: id)
        }
        return true
    }

    @discardableResult
    func saveWorkoutPlan(on date: Date) -> Bool {
        guard ClubDates.isFuture(date), !log(for:date).exercises.isEmpty else { return false }
        return mutate(date) { day in
            for i in day.exercises.indices {
                for j in day.exercises[i].sets.indices { day.exercises[i].sets[j].completed = false; day.exercises[i].sets[j].actualEntered = false }
            }
            day.workoutSavedAt=nil;day.workoutStartedAt=nil;day.workoutEndedAt=nil;day.linkedDeviceWorkoutID=nil
        }
    }

    /// 把一天明确设为休息日：清空未开始安排并重算所属周期；已完成/已开始记录受保护。
    @discardableResult
    func setPlannedRestDay(on date: Date) -> Bool {
        guard canSave, activeAccountID != nil,
              ClubDates.key(date) >= ClubDates.key(Date()) else {
            message = "只能把今天或未来的计划日设为休息日。"; return false
        }
        let key = ClubDates.key(date)
        let day = state.days[key] ?? DayLog()
        guard !WorkoutEditing.isProtected(day), !day.hasUnconfirmedTraining else {
            message = "这一天已经开始或有未确认训练，不能改为休息日。"; return false
        }
        let previous = state
        state.deletedExerciseIDs = Array(Set((state.deletedExerciseIDs ?? []) + day.exercises.map { $0.id.uuidString })).sorted()
        var updated = day
        updated.exercises = []
        updated.workoutSavedAt = nil
        updated.plannedMoveDestination = nil
        updated.movedFromDate = nil
        WorkoutSessions.synchronize(&updated)
        state.days[key] = updated
        var changed: Set<String> = [key]
        changed.formUnion(TrainingCycle.refreshPlannedDates(covering: key, in: &state.days))
        if persist(changedDates: Array(changed)) { return true }
        state = previous; return false
    }

    func removeSet(_ setID: UUID, exerciseID: UUID, on date: Date) {
        guard log(for:date).trainingLog.exercises.contains(where: { $0.id == exerciseID && $0.sets.contains(where: { $0.id == setID }) }) else { message = "训练组已切换或删除，请重新打开。"; return }
        mutate(date) { log in
            guard let index = log.exercises.firstIndex(where: { $0.id == exerciseID }) else { return }
            log.workoutSavedAt = nil
            log.exercises[index].sets.removeAll { $0.id == setID }
            log.exercises[index].deletedSetIDs = Array(Set((log.exercises[index].deletedSetIDs ?? []) + [setID.uuidString])).sorted()
        }
    }

    @discardableResult
    func removeExercise(_ id: UUID, on date: Date) -> Bool {
        guard log(for:date).trainingLog.exercises.contains(where: { $0.id == id }) else { message = "训练已切换或删除，请重新打开。"; return false }
        let previous = state
        let key = ClubDates.key(date)
        state.days[key]?.workoutSavedAt = nil
        state.days[key]?.exercises.removeAll { $0.id == id }
        state.deletedExerciseIDs = Array(Set((state.deletedExerciseIDs ?? []) + [id.uuidString])).sorted()
        if state.days[key]?.completedSets == 0 { state.days[key]?.linkedDeviceWorkoutID = nil }
        if state.days[key]?.trainingLog.exercises.isEmpty == true {
            state.days[key]?.workoutStartedAt = nil
            state.days[key]?.workoutEndedAt = nil
            state.days[key]?.linkedDeviceWorkoutID = nil
        }
        var changed: Set<String> = [key]
        changed.formUnion(TrainingCycle.refreshPlannedDates(covering: key, in: &state.days))
        if persist(changedDates: Array(changed)) { return true }
        state = previous; return false
    }

    func hasAppliedAIJob(_ id: String) -> Bool { state.appliedAIJobs?.contains(id) == true }

    /// 在当前场次内重排动作顺序。
    /// `orderedIDs` 是「当前场次可见动作」的完整新顺序；其他场次的动作在原始数组里的位置保持不动，
    /// 因为力量页、实时活动、手表都按 `trainingLog`（即当前场次）读取，跨场次整体重排会打乱别的场次。
    /// 与 `removeExercise` 一样走显式 state 改写 + persist，失败时整体回滚。
    @discardableResult
    func reorderExercises(orderedIDs: [UUID], on date: Date) -> Bool {
        let key = ClubDates.key(date)
        let day = log(for: date)
        let active = day.activeWorkoutSessionID
        func isVisible(_ exercise: Exercise) -> Bool {
            if let active { return exercise.workoutSessionID == active }
            return exercise.workoutSessionID == nil
        }
        var byID: [UUID: Exercise] = [:]
        for exercise in day.exercises where isVisible(exercise) { byID[exercise.id] = exercise }
        // 只有顺序真的是同一批动作时才允许写入，避免页面数据过期时把动作丢掉。
        guard byID.count == orderedIDs.count, Set(byID.keys) == Set(orderedIDs) else {
            message = "动作列表已变化，请重新打开后再调整顺序。"
            return false
        }
        let reordered = orderedIDs.compactMap { byID[$0] }
        guard reordered.count == byID.count else { return false }
        let previous = state
        var cursor = 0
        var exercises = day.exercises
        for index in exercises.indices where isVisible(exercises[index]) {
            exercises[index] = reordered[cursor]
            cursor += 1
        }
        state.days[key]?.exercises = exercises
        var changed: Set<String> = [key]
        changed.formUnion(TrainingCycle.refreshPlannedDates(covering: key, in: &state.days))
        if persist(changedDates: Array(changed)) { return true }
        state = previous; return false
    }

    private func freezeHistoricalNutritionTargets(before today: String, previousTarget: NutritionTarget?) -> [String] {
        guard let previousTarget else { return [] }
        var frozen: [String] = []
        for key in state.days.keys.sorted() where key < today && state.days[key]?.nutritionTarget == nil {
            state.days[key]?.nutritionTarget = previousTarget
            frozen.append(key)
        }
        return frozen
    }

    /// Applies an AI-suggested daily nutrition target change ONLY after explicit user confirmation.
    @discardableResult
    func applyProposedNutritionTarget(_ proposal: ClubNutritionTargetProposal, jobID: String) -> Bool {
        if hasAppliedAIJob(jobID) { return true }
        let previous = state
        let today = ClubDates.key(Date())
        let oldTarget = state.nutritionTarget ?? NutritionTarget.estimate(state.profile)
        var changed = freezeHistoricalNutritionTargets(before: today, previousTarget: oldTarget)
        var updated = oldTarget
        updated.caloriesMin = proposal.caloriesMin
        updated.caloriesMax = proposal.caloriesMax
        updated.proteinMin = proposal.proteinMin
        updated.proteinMax = proposal.proteinMax
        updated.fatMin = proposal.fatMin
        updated.fatMax = proposal.fatMax
        updated.generalGuidanceOnly = false
        updated.isCustomOverride = true
        updated.customCarbsGrams = nil
        updated.strategy = "AI 建议（\(proposal.reason)）"
        updated.note = "已采纳 AI 建议（\(proposal.reason)）"
        updated.updatedAt = Date()

        state.nutritionTarget = updated
        if state.days[today] != nil {
            state.days[today]?.nutritionTarget = updated
        }
        changed.append(today)
        var applied = state.appliedAIJobs ?? []
        applied.append(jobID)
        state.appliedAIJobs = applied
        if persist(changedDates: changed) { return true }
        state = previous
        return false
    }

    /// Manually customizes the daily diet target (calories + protein/carbs/fat) and marks `isCustomOverride = true`.
    @discardableResult
    func saveCustomNutritionTarget(calories: Double, protein: Double, carbs: Double, fat: Double) -> Bool {
        guard calories.isFinite, (800...8000).contains(calories),
              protein.isFinite, (20...500).contains(protein),
              carbs.isFinite, (20...1000).contains(carbs),
              fat.isFinite, (15...350).contains(fat) else {
            message = "营养目标超出合理范围，请调整后保存。"
            return false
        }
        let previous = state
        let today = ClubDates.key(Date())
        let oldTarget = state.nutritionTarget ?? NutritionTarget.estimate(state.profile)
        var changed = freezeHistoricalNutritionTargets(before: today, previousTarget: oldTarget)
        let estimated = NutritionTarget.estimate(state.profile)
        let calBand = max(50, (calories * 0.04).rounded())
        let proBand = max(8, (protein * 0.08).rounded())
        let fatBand = max(5, (fat * 0.1).rounded())
        let updated = NutritionTarget(
            caloriesMin: max(800, calories.rounded() - calBand),
            caloriesMax: calories.rounded() + calBand,
            proteinMin: max(20, protein.rounded() - proBand),
            proteinMax: protein.rounded() + proBand,
            fatMin: max(15, fat.rounded() - fatBand),
            fatMax: fat.rounded() + fatBand,
            meals: state.nutritionTarget?.meals ?? 3,
            note: "当前使用你的自定义每日目标（仍可随时恢复公式推算）。",
            maintenanceMin: estimated.maintenanceMin,
            maintenanceMax: estimated.maintenanceMax,
            strategy: "用户自定义",
            calculationVersion: estimated.calculationVersion,
            generalGuidanceOnly: false,
            isCustomOverride: true,
            customCarbsGrams: carbs.rounded(),
            updatedAt: Date()
        )
        state.nutritionTarget = updated
        if state.days[today] != nil {
            state.days[today]?.nutritionTarget = updated
        }
        changed.append(today)
        if persist(changedDates: changed) { return true }
        state = previous
        return false
    }

    /// Reverts the daily nutrition target back to automatic formula estimation based on profile data.
    @discardableResult
    func resetNutritionTargetToAuto() -> Bool {
        let previous = state
        let today = ClubDates.key(Date())
        let oldTarget = state.nutritionTarget ?? NutritionTarget.estimate(state.profile)
        var changed = freezeHistoricalNutritionTargets(before: today, previousTarget: oldTarget)
        var auto = NutritionTarget.estimate(state.profile)
        auto.updatedAt = Date()
        state.nutritionTarget = auto
        if state.days[today] != nil {
            state.days[today]?.nutritionTarget = auto
        }
        changed.append(today)
        if persist(changedDates: changed) { return true }
        state = previous
        return false
    }

    // C2：行动状态机——阅读状态与行动状态分开；失败可重试，已完成不重复应用。
    // D3：阶段报告保存（挂结束日期；ID 不可变——重生成为新版本，多端按 ID 并集、历史都保留）。
    @discardableResult
    func savePhaseReport(_ report: PhaseReport, expectedOwner: Int?, expectedGeneration: UUID?) -> Bool {
        guard PhaseReportWriteGuard.allows(expectedOwner: expectedOwner, currentOwner: activeAccountID,
                                             expectedGeneration: expectedGeneration,
                                             currentGeneration: generation) else {
            message = "账号或记录已变化，这份阶段报告没有写入；请重新生成。"
            return false
        }
        let key = report.end
        let previous = state
        state.days[key, default: DayLog()].phaseReports = (state.days[key]?.phaseReports ?? []) + [report]
        guard persist(changedDates: [key]) else { state = previous; return false }
        return true
    }
    func phaseReports() -> [PhaseReport] {
        state.days.values.compactMap(\.phaseReports).flatMap { $0 }
            .sorted { $0.end == $1.end ? $0.generatedAt > $1.generatedAt : $0.end > $1.end }
    }

    // E5：自由计划草稿/模板跨设备同步。
    // 读写走 SavedState（随同步、按 ID 合并、删除标记并集）；本地文件继续双写，
    // 既有文件一次性迁入同步态（E8 迁移），迁移后本地副本保留不删。
    private func planSyncMigratedKey(_ owner: Int) -> String { "manual-plan-sync-migrated.v1.\(owner)" }
    /// 本机旧草稿无法读取时，界面必须先停止新建/自动保存，避免空白草稿覆盖原文件。
    func planDraftNeedsRecovery(owner: Int) -> Bool { planDraftRecoveryOwners.contains(owner) }
    /// F2：迁移失败不吞错、不误标完成——本地文件保留，下次启动重试；问题在模板库可见。
    /// 只有所有待迁移内容都成功读取并落盘后，才写入迁移完成标记。
    func migrateLocalPlanStorageIfNeeded(owner: Int) {
        let defaults = UserDefaults.standard
        // 迁移提示按账号区分：切换账号时不把上一个账号的问题显示给新账号。
        if planMigrationNoticeOwner != owner {
            planMigrationNotice = nil
            planMigrationNoticeOwner = nil
        }
        guard owner > 0, !defaults.bool(forKey: planSyncMigratedKey(owner)) else { return }
        let previous = state
        var changed = false
        var draftUnreadable = false
        var templatesUnreadable = false
        if state.planDrafts == nil { state.planDrafts = [] }
        if state.planTemplates == nil { state.planTemplates = [] }
        do {
            if let local = try ManualPlanDraftStorage.load(owner: owner),
               !(state.planDrafts ?? []).contains(where: { $0.id == local.id }) {
                var copy = local; copy.updatedAt = Date()
                state.planDrafts?.append(copy); changed = true
            }
        } catch { draftUnreadable = true; changed = false }
        do {
            let list = try ManualPlanDraftStorage.templates(owner: owner)
            for template in list.items where !(state.planTemplates ?? []).contains(where: { $0.id == template.id }) {
                var copy = template; copy.updatedAt = Date()
                state.planTemplates?.append(copy); changed = true
            }
            if list.unreadableCount > 0 { templatesUnreadable = true }
        } catch { templatesUnreadable = true }
        if changed {
            // 落盘成功才继续；失败恢复迁移前的内存状态，原文件保留。
            guard persist(changedDates: []) else {
                state = previous
                planMigrationNotice = "本机草稿/模板暂未并入云端记录，原文件已保留，稍后会自动重试。"
                planMigrationNoticeOwner = owner
                return
            }
        }
        if draftUnreadable {
            // 不写完成标记，允许安全重试；同时阻止新草稿覆盖原文件。
            planDraftRecoveryOwners.insert(owner)
            planMigrationNotice = "本机旧草稿暂时无法读取，原文件已保留；请先不要新建草稿，稍后会自动重试。"
            planMigrationNoticeOwner = owner
            return
        }
        planDraftRecoveryOwners.remove(owner)
        if templatesUnreadable {
            // 模板文件与草稿分开：不影响新建草稿，但保持未迁移以便重试。
            planMigrationNotice = "有旧计划模板暂时无法读取，原文件已保留；其余草稿已安全迁移。"
            planMigrationNoticeOwner = owner
            return
        }
        defaults.set(true, forKey: planSyncMigratedKey(owner))
        if planMigrationNoticeOwner == owner {
            planMigrationNotice = nil
            planMigrationNoticeOwner = nil
        }
    }
    func syncedPlanTemplates() -> [ManualPlanTemplate] {
        let deleted = Set(state.deletedPlanTemplateIDs ?? [])
        return (state.planTemplates ?? [])
            .filter { $0.deleted != true && !deleted.contains($0.id.uuidString.lowercased()) && !deleted.contains($0.id.uuidString) && $0.draft.structurallyValid }
            .sorted { $0.createdAt == $1.createdAt ? $0.id.uuidString > $1.id.uuidString : $0.createdAt > $1.createdAt }
    }
    /// 云端异常草稿数量：UI 可提示恢复，但绝不按下标直接读取。
    func invalidSyncedPlanDraftCount() -> Int {
        let deleted = Set(state.deletedPlanDraftIDs ?? [])
        return (state.planDrafts ?? []).filter {
            $0.deleted != true && !deleted.contains($0.id.uuidString.lowercased()) && !deleted.contains($0.id.uuidString) && !$0.structurallyValid
        }.count
    }
    @discardableResult
    func saveSyncedPlanTemplate(_ template: ManualPlanTemplate) -> Bool {
        let previous = state
        var copy = template; copy.updatedAt = Date(); copy.deleted = false
        var records = (state.planTemplates ?? []).filter { $0.id != template.id }
        records.append(copy)
        state.planTemplates = records
        state.deletedPlanTemplateIDs = (state.deletedPlanTemplateIDs ?? []).filter { $0 != template.id.uuidString.lowercased() && $0 != template.id.uuidString }
        guard persist(changedDates: []) else { state = previous; return false }
        // 双写本地文件：降级与旧读取路径不丢数据。
        try? ManualPlanDraftStorage.saveTemplate(copy.draft, owner: activeAccountID ?? 0)
        return true
    }

    /// 补齐开箱训练包。已删除的预设不会被重新写回。
    func ensurePresetPlanPacks() {
        let deleted = Set(state.deletedPlanTemplateIDs ?? [])
        var records = state.planTemplates ?? []
        var changed = false
        for preset in BojiPlanPackEngine.presets() {
            let id = preset.stableID
            let lower = id.uuidString.lowercased()
            if deleted.contains(lower) || deleted.contains(id.uuidString) { continue }
            if let index = records.firstIndex(where: { $0.id == id }) {
                // BUILD170：旧版官方训练包原地升级为新版（动作库真实动作）；用户改过的不动。
                if BojiPlanPackEngine.presetNeedsUpgrade(records[index]) {
                    var upgraded = BojiPlanPackEngine.template(from: preset, createdAt: records[index].createdAt)
                    upgraded.updatedAt = Date()
                    records[index] = upgraded
                    changed = true
                } else if BojiPlanPackEngine.legacyPresetTitles.contains(records[index].draft.title),
                          records[index].draft.title != preset.name {
                    // BUILD185 #8：官方训练包改名（不再用「推 · 胸肩三头」这种「·」拼接）。只改还是旧官方名字的，用户自己改过名的不动。
                    var renamedDraft = records[index].draft
                    renamedDraft.title = preset.name
                    records[index] = ManualPlanTemplate(
                        id: records[index].id,
                        createdAt: records[index].createdAt,
                        draft: renamedDraft,
                        recurrence130: records[index].recurrence130,
                        updatedAt: Date(),
                        deleted: records[index].deleted
                    )
                    changed = true
                }
                continue
            }
            records.append(BojiPlanPackEngine.template(from: preset, createdAt: Date(timeIntervalSince1970: 1_700_000_000)))
            changed = true
        }
        guard changed else { return }
        state.planTemplates = records
        // v13 #12：即使当前处于只读/账号未完全可写状态，也在内存中保留开箱训练包，避免训练包页面打开空白。
        if canSave {
            _ = persist(changedDates: [])
        }
    }

    /// BUILD216 #10：是否存在被用户删除的系统官方训练包（供 UI 显示「恢复默认官方训练包」）。
    var hasDeletedPresetPlanPacks: Bool {
        let deleted = Set(state.deletedPlanTemplateIDs ?? [])
        guard !deleted.isEmpty else { return false }
        return BojiPlanPackEngine.presets().contains { preset in
            let id = preset.stableID
            return deleted.contains(id.uuidString.lowercased()) || deleted.contains(id.uuidString)
        }
    }

    /// BUILD216 #10：恢复已被删除的系统官方精选训练包。
    @discardableResult
    func restoreDeletedPresetPlanPacks() -> Bool {
        let presetIDs = Set(BojiPlanPackEngine.presets().flatMap { [$0.stableID.uuidString.lowercased(), $0.stableID.uuidString] })
        let before = state.deletedPlanTemplateIDs ?? []
        let filtered = before.filter { !presetIDs.contains($0) }
        guard filtered.count != before.count else {
            ensurePresetPlanPacks()
            return true
        }
        let previous = state
        state.deletedPlanTemplateIDs = filtered.isEmpty ? nil : filtered
        if var records = state.planTemplates {
            for index in records.indices where presetIDs.contains(records[index].id.uuidString.lowercased()) {
                records[index].deleted = false
                records[index].updatedAt = Date()
            }
            state.planTemplates = records
        }
        ensurePresetPlanPacks()
        guard persist(changedDates: []) else {
            state = previous
            return false
        }
        return true
    }

    @discardableResult
    func applyPlanPack(_ template: ManualPlanTemplate, on date: Date, mode: BojiPlanPackMode) -> Bool {
        let movements = BojiPlanPackEngine.movements(from: template)
        guard !movements.isEmpty else { message = "这个训练包里还没有动作。"; return false }
        let packTag = "pack-\(template.id.uuidString.lowercased())"
        return mutate(date) { day in
            Self.isolateFromSavedSessionIfNeeded(&day, onlyWhenCardio: false)
            let session = day.workoutSessions?.isEmpty == false
                ? (day.activeWorkoutSessionID ?? day.workoutSessions?.first { $0.cancelledAt == nil }?.id)
                : nil
            // BUILD196-fix 问题6(a)：训练包临时加入不再被当成「计划」。planID 仍保留 pack- 前缀
            // （BojiPackMarket189.swift 里的完成上报还依赖这个前缀识别训练包，此文件本次未改动，保留前缀以免其失效），
            // 但显式设 origin = .pack / packID，让 PlanMembership 以 origin 为准，不再把它误认成计划。
            let incoming = BojiPlanPackEngine.exercises(from: movements, sessionID: session, planID: packTag).map { exercise -> Exercise in
                var copy = exercise
                copy.origin = .pack
                copy.packID = packTag
                return copy
            }
            guard !incoming.isEmpty else { return }
            day.plannedMoveDestination = nil
            day.movedFromDate = nil
            day.exercises = BojiPlanPackEngine.apply(existing: day.exercises, incoming: incoming, mode: mode, sessionID: session)
            if day.workoutSessions?.isEmpty == false {
                WorkoutSessions.synchronize(&day)
            }
        }
    }

    /// BUILD187 #2：训前准备里预览好的动作（可能删过 / 加过 / 换过顺序）在「开始训练」那一刻才写进当天。
    /// 和 applyPlanPack 同一套合并规则；动作 id 保持不变，调用方可以接着按预览里的顺序重排。
    @discardableResult
    /// BUILD188 #1：`assignDayOwner` = 动作库挑的动作（草稿里 planID 为空）写入时归到当天的计划，和 `addExercises` 一致。
    func applyPlanPackDraft(_ incoming: [Exercise], on date: Date, mode: BojiPlanPackMode, assignDayOwner: Bool = false) -> Bool {
        guard !incoming.isEmpty else { message = "这个训练包里还没有动作。"; return false }
        guard mode == .replace || log(for: date).exercises.count + incoming.count <= 30 else {
            message = "一天最多安排 30 个动作。"; return false
        }
        return mutate(date) { day in
            Self.isolateFromSavedSessionIfNeeded(&day, onlyWhenCardio: false)
            let session = day.workoutSessions?.isEmpty == false
                ? (day.activeWorkoutSessionID ?? day.workoutSessions?.first { $0.cancelledAt == nil }?.id)
                : nil
            var tagged = incoming
            if assignDayOwner {
                let temporary = ClubDates.calendar.isDateInToday(date) && self.calendarDay217(date).status == .restDay
                let owner = temporary ? nil : PlanManagementRules.ownerForAddition(day)
                tagged = incoming.map { exercise in
                    var copy = exercise
                    if copy.planID == nil { copy.planID = owner }
                    if copy.origin == nil { copy.origin = owner == nil ? .adhoc : .plan }
                    return copy
                }
            }
            day.plannedMoveDestination = nil
            day.movedFromDate = nil
            day.trainingClearedAt = nil
            day.workoutSavedAt = nil
            day.exercises = BojiPlanPackEngine.apply(existing: day.exercises, incoming: tagged, mode: mode, sessionID: session)
            if day.workoutSessions?.isEmpty == false {
                WorkoutSessions.synchronize(&day)
            }
        }
    }

    @discardableResult
    func saveDayAsPlanPack(name: String, muscleTag: String, on date: Date) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { message = "先给训练包起个名字。"; return false }
        let exercises = log(for: date).trainingLog.exercises
        guard !exercises.isEmpty else { message = "这一天还没有动作，没法存成训练包。"; return false }
        let blueprint = BojiPlanPackEngine.blueprint(named: trimmed, muscleTag: muscleTag, from: exercises)
        return saveSyncedPlanTemplate(BojiPlanPackEngine.template(from: blueprint))
    }

    @discardableResult
    func saveSessionAsPlanPack(sessionID: UUID, name: String, muscleTag: String, on date: Date) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { message = "先给训练包起个名字。"; return false }
        let day = log(for: date)
        let exercises = day.exercises.filter { $0.workoutSessionID == sessionID }
        let targets = exercises.isEmpty ? day.trainingLog.exercises : exercises
        guard !targets.isEmpty else { message = "这次训练还没有动作，没法存成训练包。"; return false }
        let blueprint = BojiPlanPackEngine.blueprint(named: trimmed, muscleTag: muscleTag, from: targets)
        return saveSyncedPlanTemplate(BojiPlanPackEngine.template(from: blueprint))
    }

    @discardableResult
    func deleteSyncedPlanTemplate(_ id: UUID) -> Bool {
        let previous = state
        if let index = state.planTemplates?.firstIndex(where: { $0.id == id }) {
            state.planTemplates?[index].deleted = true
            state.planTemplates?[index].updatedAt = Date()
        }
        state.deletedPlanTemplateIDs = Array(Set((state.deletedPlanTemplateIDs ?? []) + [id.uuidString.lowercased()])).sorted()
        guard persist(changedDates: []) else { state = previous; return false }
        return true
    }
    @discardableResult
    func saveSyncedPlanDraft(_ draft: ManualPlanDraft) -> Bool {
        let previous = state
        var copy = draft; copy.updatedAt = Date(); copy.deleted = false
        var records = (state.planDrafts ?? []).filter { $0.id != draft.id }
        records.append(copy)
        state.planDrafts = records
        guard persist(changedDates: []) else { state = previous; return false }
        if let owner = activeAccountID { try? ManualPlanDraftStorage.save(copy, owner: owner) }
        return true
    }
    func syncedPlanDraft() -> ManualPlanDraft? {
        let deleted = Set(state.deletedPlanDraftIDs ?? [])
        return (state.planDrafts ?? [])
            .filter { $0.deleted != true && !deleted.contains($0.id.uuidString.lowercased()) && !deleted.contains($0.id.uuidString) && $0.structurallyValid }
            .max { ($0.updatedAt ?? .distantPast) < ($1.updatedAt ?? .distantPast) }
    }
    @discardableResult
    func clearSyncedPlanDraft(id: UUID) -> Bool {
        let previous = state
        if let index = state.planDrafts?.firstIndex(where: { $0.id == id }) {
            state.planDrafts?[index].deleted = true
            state.planDrafts?[index].updatedAt = Date()
        }
        state.deletedPlanDraftIDs = Array(Set((state.deletedPlanDraftIDs ?? []) + [id.uuidString.lowercased()])).sorted()
        guard persist(changedDates: []) else { state = previous; return false }
        return true
    }

    func actionState(_ id: String) -> ClubActionRecord? {
        state.actionStates?.first { $0.id == id }
    }
    /// 记录行动状态。已完成不允许被回退成待处理/失败（防重复应用与误改）；
    /// 执行失败可再次登记（重试结果）；已过期只允许从非完成状态进入。
    @discardableResult
    func recordActionState(id: String, state newState: String, note: String? = nil) -> Bool {
        let allowed: Set<String> = [ClubActionRecord.statePending, ClubActionRecord.stateCompleted,
                                    ClubActionRecord.stateFailed, ClubActionRecord.stateExpired,
                                    ClubActionRecord.stateReference, ClubActionRecord.stateRejected]
        guard !id.isEmpty, allowed.contains(newState) else {
            message = "行动状态无法识别。"; return false
        }
        let previous = state
        var records = state.actionStates ?? []
        if let index = records.firstIndex(where: { $0.id == id }) {
            let existing = records[index]
            if existing.isCompleted && newState != ClubActionRecord.stateCompleted {
                message = "这项变更已完成，不会重复应用。"; return false
            }
            records[index] = ClubActionRecord(id: id, state: newState, updatedAt: Date(), note: note ?? existing.note)
        } else {
            records.append(ClubActionRecord(id: id, state: newState, updatedAt: Date(), note: note))
        }
        state.actionStates = records
        guard persist(changedDates: []) else { state = previous; return false }
        return true
    }

    @discardableResult
    func handleMealRecognitionIDs(_ ids: [String]) -> Bool {
        let previous = state
        state.appliedAIJobs = Array(Set((state.appliedAIJobs ?? []) + ids)).sorted()
        guard persist(changedDates: []) else { state = previous; return false }
        return true
    }

    @discardableResult
    func saveWeeklyReview(_ review: WeeklyReview) -> Bool {
        guard review.result != nil, ClubDates.date(fromKey: review.date) != nil else { return false }
        if review.recoveredWithoutContext == true {
            // Result-only recovery must never replace original survey/baseline/application state.
            return state.days[review.date]?.weeklyReview?.jobID == review.jobID
        }
        guard !(state.days[review.date]?.deletedWeeklyReviewIDs ?? []).contains(where: { $0.uppercased() == review.id.uuidString }) else {
            message = "这份周报已删除，不能恢复旧任务覆盖记录。"; return false
        }
        let previous = state
        var summary = review
        summary.photos = []; summary.compareWith = nil; summary.priorJobIDs = nil; summary.recoveredWithoutContext = nil
        var day = state.days[review.date] ?? DayLog()
        WeeklyVersions.insert(summary, into: &day)
        state.days[review.date] = day
        if persist(changedDates: [review.date]) { return true }; state = previous; return false
    }

    func removeWeeklyReview(_ review: WeeklyReview) -> Bool {
        guard ClubDates.date(fromKey: review.date) != nil else { return false }
        let previous = state
        var day = state.days[review.date] ?? DayLog()
        day.deletedWeeklyReviewIDs = Array(Set((day.deletedWeeklyReviewIDs ?? []) + [review.id.uuidString])).sorted()
        WeeklyVersions.reconcile(&day)
        state.days[review.date] = day
        if persist(changedDates: [review.date]) { return true }; state = previous; return false
    }

    func applyWeeklyPlan(_ review: WeeklyReview, sessions: [AIPlanSession], replaceWholeWeek: Bool = true) -> Bool {
        let appliedID = "weekly/" + review.id.uuidString
        if hasAppliedAIJob(appliedID) { return true }
        guard review.result?.decision == "adjust", !sessions.isEmpty, let end = ClubDates.date(fromKey: review.date) else { message = "本次没有可应用的调整。"; return false }
        if let latest = state.days[review.date]?.weeklyReview, latest.id != review.id, latest.updatedAt > review.updatedAt {
            message = "本周期已有更新的周报，请查看最新建议后再调整。"; return false
        }
        let today = ClubDates.calendar.startOfDay(for: Date())
        let selectedDates = sessions.map(\.date)
        guard Set(selectedDates).count == selectedDates.count else { message = "训练日期重复。"; return false }
        for session in sessions {
            guard let date = ClubDates.date(fromKey: session.date), date >= today,
                  let offset = ClubDates.calendar.dateComponents([.day], from: end, to: date).day, (1...7).contains(offset),
                  (review.survey.trainingDays ?? state.profile.trainingDays ?? [1,3,5]).contains((ClubDates.calendar.component(.weekday, from: date)+5)%7+1),
                  let original = review.baseline[session.date], !session.exercises.isEmpty, session.exercises.count <= 30, session.exercises.allSatisfy({ $0.sets.count <= 50 }),
                  session.exercises.allSatisfy({ !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !$0.sets.isEmpty && $0.sets.allSatisfy { ($0.durationSeconds.map { (1...RecordLimits.maximumSeconds).contains($0) } ?? (1...RecordLimits.maximumReps).contains($0.reps)) && ($0.weight ?? 0).isFinite && ($0.weight ?? 0) >= 0 && ($0.weight ?? 0) <= RecordLimits.maximumWeight } }) else {
                message = "建议日期已到期或训练数据不完整，请重新生成周报。"; return false
            }
            let current = state.days[session.date]?.exercises ?? []
            guard !WorkoutEditing.isProtected(state.days[session.date] ?? DayLog()), current.flatMap(\.sets).allSatisfy({ !$0.completed }), (try? CloudMerge.same(current, original)) == true else {
                message = "\(session.date) 的计划已更改或开始训练。为保留你的记录，请重新生成周报后再调整。"; return false
            }
        }
        let nextWeek = (1...7).compactMap { ClubDates.calendar.date(byAdding: .day, value: $0, to: end) }.map(ClubDates.key)
        let restDates = replaceWholeWeek ? nextWeek.filter { !selectedDates.contains($0) } : []
        if replaceWholeWeek {
            guard Set(selectedDates) == Set((review.result?.sessions ?? []).map(\.date)) else {
                message = "整周调整需要采用全部建议训练日；只调整部分日期请切换调整方式。"; return false
            }
            for key in restDates {
                guard key >= ClubDates.key(today), let original = review.baseline[key],
                      !WorkoutEditing.isProtected(state.days[key] ?? DayLog()),
                      (try? CloudMerge.same(state.days[key]?.exercises ?? [], original)) == true else {
                    message = "\(key) 已开始训练、已过去或安排有变化，无法整周替换。请保留记录并重新生成周报，或只调整选中日期。"; return false
                }
            }
        }
        let previous = state
        for key in restDates {
            var day = state.days[key] ?? DayLog()
            state.deletedExerciseIDs = Array(Set((state.deletedExerciseIDs ?? []) + day.exercises.map { $0.id.uuidString })).sorted()
            day.exercises = []; day.workoutSavedAt = nil; day.plannedMoveDestination = nil; day.movedFromDate = nil
            if day.workoutSessions?.isEmpty == false {
                WorkoutSessions.synchronize(&day)
            }
            state.days[key] = day
        }
        for session in sessions {
            let oldIDs = (state.days[session.date]?.exercises ?? []).map { $0.id.uuidString }
            state.deletedExerciseIDs = Array(Set((state.deletedExerciseIDs ?? []) + oldIDs)).sorted()
            var day = state.days[session.date] ?? DayLog()
            day.workoutSavedAt = nil
            day.exercises = session.exercises.enumerated().map { index, exercise in
                let key = appliedID + "/" + session.date + "/" + String(index)
                return Exercise(id: stableID(key), name: exercise.name, muscle: exercise.muscle, sets: exercise.sets.enumerated().map { j, set in TrainingSet(id: stableID(key+"/"+String(j)), weight: set.weight ?? 0, reps: set.reps, durationSeconds: set.durationSeconds) }, libraryID: exercise.library_id, planID: appliedID, libraryQuery: exercise.library_query, customExerciseID: exercise.custom_id, customUnit: exercise.custom_unit, restSeconds: exercise.rest_seconds)
            }
            if day.workoutSessions?.isEmpty == false {
                WorkoutSessions.synchronize(&day)
            }
            state.days[session.date] = day
        }
        state.appliedAIJobs = (state.appliedAIJobs ?? []) + [appliedID]
        var saved = review; saved.applied = true; saved.photos = []; saved.updatedAt = Date()
        var reviewDay = state.days[review.date] ?? DayLog()
        WeeklyVersions.insert(saved, into: &reviewDay)
        state.days[review.date] = reviewDay
        let next = ClubDates.calendar.date(byAdding: .day, value: 1, to: end)!
        let cycleDates = TrainingCycle.stamp(days: &state.days, start: next, plannedDates: sessions.map(\.date))
        recordWeeklyPlanHistory(review: review, sessions: sessions, previous: previous, start: next,
            scope: replaceWholeWeek ? nextWeek : selectedDates)
        if persist(changedDates: cycleDates + [review.date]) { return true }
        state = previous; return false
    }

    @discardableResult
    func applyAIPlan(_ result: AIResult, jobID: String, replaceUnstarted: Bool = false, cycleStart: Date? = nil, minimumCycleStart: Date? = nil, expectedDays: [String: DayLog]? = nil, explicitScope: [String]? = nil, singleDay: Bool = false) -> Bool {
        if PlanManagementRules.isCancelled(jobID, days: state.days) { message = "这份计划已结束，请创建新的安排。"; return false }
        if hasAppliedAIJob(jobID) { return true }
        guard result.kind == "plan", let sessions = result.sessions, !sessions.isEmpty,
              sessions.allSatisfy({ ClubDates.date(fromKey: $0.date) != nil }) else {
            message = "计划日期不完整，请重新生成。"
            return false
        }
        if let minimumCycleStart {
            guard let cycleStart, ClubDates.key(cycleStart) >= ClubDates.key(minimumCycleStart) else {
                message = "下一周必须从原安排结束后的日期开始，请重新选择。"
                return false
            }
        }
        var window: Set<String> = []
        if let start = cycleStart {
            guard ClubDates.key(start) >= ClubDates.key(Date()) else { message = "计划开始日期已过去，请重新预览。"; return false }
            let duration = result.plan_days ?? 7
            guard [7,14,28].contains(duration) else { message = "计划长度不正确，请重新预览。"; return false }
            window = Set((0..<duration).compactMap { ClubDates.calendar.date(byAdding: .day, value: $0, to: start) }.map(ClubDates.key))
            if let explicitScope {
                guard !explicitScope.isEmpty, Set(explicitScope).isSubset(of: window) else { message = "计划范围不正确。"; return false }; window = Set(explicitScope)
            }
            guard Set(sessions.map(\.date)).count == sessions.count,
                  sessions.allSatisfy({ window.contains($0.date) && $0.date >= ClubDates.key(Date()) && !PlanAdoptionRules.isProtected(state.days[$0.date] ?? DayLog()) }) else {
                message = "计划日期已过去、重复或已有开始的训练，请重新预览。"; return false
            }
        }
        let affectedDates = replaceUnstarted && cycleStart != nil ? window : Set(sessions.map(\.date))
        if let expectedDays {
            guard affectedDates.allSatisfy({ key in
                guard let expected = expectedDays[key] else { return false }
                return PlanAdoptionRules.sameTraining(state.days[key] ?? DayLog(), expected)
            }) else { message = "安排在预览后发生了变化，请重新核对再保存。"; return false }
        }
        guard sessions.allSatisfy({ session in
            !session.exercises.isEmpty && session.exercises.count <= 30 && session.exercises.allSatisfy { exercise in
                !exercise.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (exercise.rest_seconds.map { (0...3600).contains($0) } ?? true) && (1...50).contains(exercise.sets.count)
                    && exercise.sets.allSatisfy { set in
                        (set.weight ?? 0).isFinite && (0...RecordLimits.maximumWeight).contains(set.weight ?? 0)
                            && (set.durationSeconds.map { (1...RecordLimits.maximumSeconds).contains($0) } ?? (1...RecordLimits.maximumReps).contains(set.reps))
                    }
            }
        }) else { message = "动作或组次数据不完整，请重新核对计划。"; return false }
        let previous = state
        // Rest days belong to the replacement scope too. Leave started records intact.
        let restDates = affectedDates.subtracting(sessions.map(\.date))
        for key in restDates where !PlanAdoptionRules.isProtected(state.days[key] ?? DayLog()) {
            var day = state.days[key] ?? DayLog()
            state.deletedExerciseIDs = Array(Set((state.deletedExerciseIDs ?? []) + day.exercises.map { $0.id.uuidString })).sorted()
            day.exercises = []; day.plannedMoveDestination = nil; day.movedFromDate = nil
            day.workoutSavedAt = nil
            if day.workoutSessions?.isEmpty == false {
                WorkoutSessions.synchronize(&day)
            }
            state.days[key] = day
        }
        for session in sessions {
            var log = state.days[session.date] ?? DayLog()
            log.plannedMoveDestination = nil
            if replaceUnstarted && PlanAdoptionRules.isProtected(log) { state = previous; message = "这一天已经开始训练，请保留记录后另选日期。"; return false }
            if replaceUnstarted {
                log.movedFromDate = nil
                let removable = log.exercises.filter { !$0.sets.contains(where: { $0.completed }) }
                state.deletedExerciseIDs = Array(Set((state.deletedExerciseIDs ?? []) + removable.map { $0.id.uuidString })).sorted()
                log.exercises.removeAll { !$0.sets.contains(where: { $0.completed }) }
            }
            guard log.exercises.count + session.exercises.count <= 30 else { state = previous; message = "该日期的动作将超过 30 个，请先精简已有计划。"; return false }
            log.workoutSavedAt = nil
            log.exercises.append(contentsOf: session.exercises.enumerated().map { index, exercise in
                let key = "\(jobID)/\(session.date)/\(index)"
                return Exercise(id: stableID(key), name: exercise.name, muscle: exercise.muscle, sets: exercise.sets.enumerated().map { setIndex, set in
                    TrainingSet(id: stableID("\(key)/\(setIndex)"), weight: set.weight ?? 0, reps: set.reps, durationSeconds: set.durationSeconds)
                }, libraryID: exercise.library_id, planID: jobID, libraryQuery: exercise.library_query, customExerciseID: exercise.custom_id, customUnit: exercise.custom_unit, restSeconds: exercise.rest_seconds)
            })
            if log.workoutSessions?.isEmpty == false {
                WorkoutSessions.synchronize(&log)
            }
            state.days[session.date] = log
        }
        state.appliedAIJobs = (state.appliedAIJobs ?? []) + [jobID]
        var cycleDates: [String] = []
        if let start = cycleStart, !singleDay {
            let weeks = (result.plan_days ?? 7) / 7
            for week in 0..<weeks {
                guard let anchor = ClubDates.calendar.date(byAdding: .day, value: week * 7, to: start) else { state = previous; message = "计划日期无法读取。"; return false }
                cycleDates += TrainingCycle.stamp(days: &state.days, start: anchor, plannedDates: sessions.map(\.date) + Array(restDates.filter { !(state.days[$0]?.exercises.isEmpty ?? true) }), sourceJobID: jobID)
            }
        }
        if explicitScope != nil, !singleDay {
            for key in cycleDates where !affectedDates.contains(key) { state.days[key]?.planCycle = previous.days[key]?.planCycle }
            for cycle in TrainingCycle.ownedIntervals(days: state.days) {
                for key in cycle.dates where affectedDates.contains(key) { state.days[key]?.planCycle = cycle }
            }
        }
        if let start = cycleStart {
            recordPlanHistory(operationID: jobID, result: result, start: start, previous: previous, scope: Array(affectedDates))
        }
        if persist(changedDates: Array(affectedDates.union(cycleDates))) { return true }
        state = previous
        return false
    }

    @discardableResult
    func advancePlannedWorkout(from sourceDate: Date, to destinationDate: Date, expectedSource: DayLog, expectedDestination: DayLog, asSeparateSession: Bool) -> Bool {
        guard canSave, activeAccountID != nil, ClubDates.calendar.isDateInToday(destinationDate), ClubDates.isFuture(sourceDate) else {
            message = "只能把尚未开始的未来训练提前到今天。"; return false
        }
        let sourceKey = ClubDates.key(sourceDate), destinationKey = ClubDates.key(destinationDate)
        var source = log(for: sourceDate), destination = log(for: destinationDate)
        guard (try? CloudMerge.same(source.exercises, expectedSource.exercises)) == true,
              (try? CloudMerge.same(destination.exercises, expectedDestination.exercises)) == true,
              source.activeWorkoutSessionID == expectedSource.activeWorkoutSessionID,
              destination.activeWorkoutSessionID == expectedDestination.activeWorkoutSessionID else {
            message = "安排在预览后发生了变化，请重新核对。"; return false
        }
        let active = destination.trainingLog
        let running = active.workoutStartedAt != nil && active.workoutEndedAt == nil && active.workoutSavedAt == nil
        let sourceStarted = source.workoutSessions?.contains { $0.startedAt != nil || $0.savedAt != nil } == true
        guard AdvanceRules217.canMove(source), !sourceStarted, !running, AdvanceRules217.canReceiveToday(state) else {
            message = "原训练已开始，或今天还有未确认的训练；请先保留当前记录。"; return false
        }
        guard destination.exercises.isEmpty || asSeparateSession,
              destination.exercises.count + source.exercises.count <= 30,
              (destination.workoutSessions?.count ?? 1) < 8 else {
            message = "请作为独立训练加入，并保留已有记录；当天动作或训练次数已满时不能添加。"; return false
        }
        let previous = state
        let oldIDs = source.exercises.map { $0.id.uuidString }
        let copies = source.exercises.map { exercise -> Exercise in
            var copy = exercise; copy.id = UUID(); copy.workoutSessionID = nil; copy.deletedSetIDs = nil
            if copy.origin == nil {
                copy.origin = PlanMembership.isPlanned(exercise, day: source, dateKey: sourceKey) ? .plan :
                    (copy.planID?.hasPrefix("pack-") == true ? .pack : .adhoc)
            }
            copy.sets = exercise.sets.map { set in var value = set; value.id = UUID(); value.completed = false; value.actualEntered = false; return value }
            return copy
        }
        if destination.exercises.isEmpty && destination.workoutSessions?.isEmpty != false {
            destination.exercises = copies
            WorkoutSessions.initialize(&destination)
        } else {
            WorkoutSessions.initialize(&destination); WorkoutSessions.synchronize(&destination)
            let id = UUID(); destination.workoutSessions?.append(WorkoutSession(id: id))
            destination.activeWorkoutSessionID = id
            destination.exercises += copies.map { item in var copy = item; copy.workoutSessionID = id; return copy }
            WorkoutSessions.restoreActiveFields(&destination)
        }
        destination.movedFromDate = sourceKey
        destination.plannedMoveDestination = nil
        destination.trainingClearedAt = nil
        destination.missedMarkedAt = nil
        source.exercises = []
        // Keep even unstarted session IDs: cloud sync must not drop metadata.
        WorkoutSessions.synchronize(&source)
        source.plannedMoveDestination = destinationKey
        state.days[sourceKey] = source; state.days[destinationKey] = destination
        state.deletedExerciseIDs = Array(Set((state.deletedExerciseIDs ?? []) + oldIDs)).sorted()
        var changed = Set([sourceKey, destinationKey])
        for original in [source.planCycle, destination.planCycle].compactMap({ $0 }) {
            var cycle = original
            cycle.plannedDates = cycle.dates.filter { !(state.days[$0]?.exercises.isEmpty ?? true) }
            for key in cycle.dates {
                if let owner = state.days[key]?.planCycle, owner.start != cycle.start { continue }
                state.days[key, default: DayLog()].planCycle = cycle
                changed.insert(key)
            }
        }
        if persist(changedDates: Array(changed)) { return true }
        state = previous; return false
    }

    var archivableMonths: [String] {
        let current = String(ClubDates.key(Date()).prefix(7))
        return Set(state.days.keys.map { String($0.prefix(7)) }).filter { $0 < current }.sorted()
    }
    var exportableMonths: [String] { Set(state.days.keys.map { String($0.prefix(7)) }).sorted(by: >) }
    func exportMonth(_ month: String, includePhotos: Bool = true) async throws -> URL {
        guard let userID = activeAccountID, exportableMonths.contains(month) else { throw CloudSyncError.message("请选择有记录的月份。") }
        let ticket = generation
        let monthDays = state.days.filter { $0.key.hasPrefix(month+"-") }.mapValues { day in
            var copy = day
            copy.weeklyReview = copy.weeklyReview.map { WeeklyVersions.monthCopy($0, month: month) }
            copy.weeklyReviewHistory = copy.weeklyReviewHistory?.map { WeeklyVersions.monthCopy($0, month: month) }
            return copy
        }
        let monthJobs = (aiService?.cloudJobs() ?? []).filter { $0.request.date.hasPrefix(month+"-") && $0.status == "succeeded" }.map { job in
            var copy = job; copy.request.payload = [:]
            if var result = copy.result {
                let monthSessions = result.sessions?.filter { $0.date.hasPrefix(month+"-") }
                result.sessions = monthSessions
                copy.result = result
            }
            copy.digest = "exported-result/" + copy.id
            return copy
        }
        let referencedCustom = Set(monthDays.values.flatMap(\.exercises).compactMap(\.customExerciseID))
        let records = MonthExport(month: month, days: monthDays, aiJobs: monthJobs,
            customExercises: customExercises.filter { referencedCustom.contains($0.id) },
            deletedCustomExerciseIDs: state.deletedCustomExerciseIDs)
        let comparison = try JSONEncoder().encode(records)
        let meals = records.days.values.flatMap(\.meals)
        var photoFiles: [String: URL] = [:]
        let expectedPhotos = Set(meals.compactMap(\.photoFilename))
        if includePhotos {
            for meal in meals {
                if let file = photoFile(for: meal), let name = meal.photoFilename { photoFiles[name] = file }
            }
        }
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("boji-export-"+UUID().uuidString+".json")
        defer { try? FileManager.default.removeItem(at: temporary) }
        let writtenPhotos = try await Task.detached(priority: .utility) {
            guard FileManager.default.createFile(atPath: temporary.path, contents: nil, attributes: [.protectionKey: FileProtectionType.complete]) else { throw CloudSyncError.message("导出文件无法创建。") }
            let handle = try FileHandle(forWritingTo: temporary); defer { try? handle.close() }
            try handle.write(contentsOf: Data("{\"format\":\"BojiClubMonthExport3\",\"accountID\":\(userID),\"records\":".utf8))
            try handle.write(contentsOf: comparison)
            try handle.write(contentsOf: Data(",\"photos\":{".utf8))
            var written = 0
            for name in photoFiles.keys.sorted() {
                try Task.checkCancellation()
                guard let file = photoFiles[name],
                      let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                      size <= 4 * 1024 * 1024,
                      let photo = try? Data(contentsOf: file), photo.count <= 4 * 1024 * 1024,
                      RecordPhoto.isValidJPEG(photo) else { continue }
                let keyData = try JSONEncoder().encode(name), photoData = try JSONEncoder().encode(photo.base64EncodedString())
                if try handle.offset() + UInt64(keyData.count + photoData.count + 32) > 120 * 1024 * 1024 { continue }
                if written > 0 { try handle.write(contentsOf: Data(",".utf8)) }
                try handle.write(contentsOf: keyData); try handle.write(contentsOf: Data(":".utf8))
                try handle.write(contentsOf: photoData); written += 1
            }
            try handle.write(contentsOf: Data("},\"omittedPhotos\":\(expectedPhotos.count - written)}".utf8)); try handle.synchronize()
            return written
        }.value
        guard ticket == generation, activeAccountID == userID, !Task.isCancelled else { throw CancellationError() }
        var folder = directory.appendingPathComponent("exports-user-\(userID)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
        var values = URLResourceValues(); values.isExcludedFromBackup = true; try folder.setResourceValues(values)
        let destination = folder.appendingPathComponent("BojiClub-\(month)-\(UUID().uuidString.prefix(8)).json")
        try FileManager.default.moveItem(at: temporary, to: destination)
        let omitted = expectedPhotos.count - writtenPhotos
        exportNotice = omitted > 0 ? "文字、训练、体重和分析已导出；有 \(omitted) 张照片未包含（未选照片、缺失、无法读取或超出单文件容量）。原照片没有被删除。" : "该月记录与可用照片已导出。"
        exportedMonth = (month,destination,comparison)
        return destination
    }
    /// Restores missing dates only. Existing edits and explicit deletion markers win.
    func importMonth(_ url: URL) async throws -> String {
        guard let userID = activeAccountID, canSave else { throw CloudSyncError.message("请登录并等待本机记录恢复后再导入。") }
        let ticket = generation
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let backup = try await Task.detached(priority: .utility) {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size > 0, size <= 128 * 1024 * 1024 else { throw CloudSyncError.message("请选择不超过 128 MB 的月度备份。") }
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            guard data.count <= 128 * 1024 * 1024 else { throw CloudSyncError.message("备份过大。") }
            let value = try JSONDecoder().decode(MonthBackup.self, from: data)
            try validateBackupValue(JSONValue.encode(value.records))
            guard ["BojiClubMonthExport2", "BojiClubMonthExport3"].contains(value.format),
                  value.format != "BojiClubMonthExport3" || value.accountID == userID,
                  value.accountID == nil || value.accountID == userID,
                  ClubDates.date(fromKey: value.records.month + "-01") != nil,
                  value.records.days.count <= 31, value.photos.count <= 1550,
                  value.records.aiJobs.count <= 1000,
                   (value.records.customExercises?.count ?? 0) <= 200,
                   Set((value.records.customExercises ?? []).map(\.id)).count == (value.records.customExercises?.count ?? 0),
                   (value.records.customExercises ?? []).allSatisfy(\.valid),
                   (value.records.deletedCustomExerciseIDs ?? []).allSatisfy({ UUID(uuidString: $0) != nil }) else { throw CloudSyncError.message("备份格式不支持，或它属于其他账号。") }
            for (date, day) in value.records.days {
                guard date.hasPrefix(value.records.month + "-"), ClubDates.date(fromKey: date) != nil,
                      day.health == nil || day.health?.date == date,
                      day.weeklyReviews.allSatisfy({ $0.date == date }),
                      day.exercises.count <= 30, day.meals.count <= 50,
                      day.diet218?.valid(date) != false,
                      day.bodyWeight?.isValid != false,
                      Set(day.exercises.map(\.id)).count == day.exercises.count,
                      Set(day.meals.map(\.id)).count == day.meals.count,
                      day.exercises.allSatisfy({ !$0.name.isEmpty && $0.name.count <= 100 && $0.sets.count <= 50 && Set($0.sets.map(\.id)).count == $0.sets.count && $0.sets.allSatisfy { RecordLimits.valid($0) } }),
                      day.meals.allSatisfy({ !$0.name.isEmpty && $0.name.count <= 100 && RecordLimits.valid($0) }) else { throw CloudSyncError.message("备份中的日期或记录不完整，请使用原始导出文件。") }
            }
            try Task.checkCancellation()
            return value
        }.value
        try checkContext(ticket, userID)
        try Task.checkCancellation()
        let previous = state
        let deletedExercises = Set(state.deletedExerciseIDs ?? [])
        let deletedMeals = Set(state.deletedMealIDs ?? [])
        let deletedMedia = Set((state.deletedMediaIDs ?? []).map { $0.lowercased() })
        var added: [String] = []; var createdPhotos: [URL] = []; var missingPhotos = 0; var restoredCustom = 0
        do {
            let recovered = CustomBackupRules.recover(backup.records.customExercises ?? [],
                into: state.customExercises ?? [], deleted: (state.deletedCustomExerciseIDs ?? []) + (backup.records.deletedCustomExerciseIDs ?? []))
            restoredCustom = recovered.count - (state.customExercises?.count ?? 0)
            guard recovered.count <= 200 else { throw CloudSyncError.message("恢复后个人动作将超过 200 项，请先整理动作库。原记录已保留。") }
            if restoredCustom > 0 { state.customExercises = recovered }
            for date in backup.records.days.keys.sorted() {
                if let existing = state.days[date] {
                    if let restored = backup.records.days[date]?.diet218 {
                        var data = existing.diet218 ?? DietDay218()
                        let ids = Set(data.entries.map(\.id))
                        data.entries += restored.entries.filter { !ids.contains($0.id) }
                        if data.plan == nil { data.plan = restored.plan }
                        data.entries.sort { $0.id.uuidString < $1.id.uuidString }
                        if existing.diet218 != data {
                            state.days[date]?.diet218 = data
                            added.append(date)
                        }
                    }
                    continue
                }
                guard var day = backup.records.days[date] else { continue }
                day.exercises.removeAll { deletedExercises.contains($0.id.uuidString) }
                day.meals.removeAll { deletedMeals.contains($0.id.uuidString) }
                for index in day.meals.indices {
                    let original = day.meals[index].photoFilename
                    day.meals[index].photoFilename = nil; day.meals[index].photoRemoteID = nil
                    guard let original else { continue }
                    guard validMediaID(original), !deletedMedia.contains(original.lowercased()),
                          let encoded = backup.photos[original], encoded.utf8.count <= 6 * 1024 * 1024,
                          let data = Data(base64Encoded: encoded), data.count <= 4 * 1024 * 1024,
                          let source = CGImageSourceCreateWithData(data as CFData, nil),
                          CGImageSourceGetCount(source) > 0,
                          let sourceType = CGImageSourceGetType(source), sourceType as String == "public.jpeg",
                          let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                          let width = props[kCGImagePropertyPixelWidth] as? Int,
                          let height = props[kCGImagePropertyPixelHeight] as? Int,
                          width > 0, height > 0, width <= 8192, height <= 8192,
                          width * height <= 20_000_000 else { missingPhotos += 1; continue }
                    let name = UUID().uuidString.lowercased() + ".jpg"
                    try prepareMediaDirectory()
                    let file = mediaDirectory.appendingPathComponent(name)
                    try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                    createdPhotos.append(file); day.meals[index].photoFilename = name
                }
                WeeklyVersions.restore(&day, deletedJobIDs: Set(state.deletedAIJobIDs ?? []))
                state.days[date] = day; added.append(date)
            }
            guard state.days.count <= 3660 else { throw CloudSyncError.message("导入后将超过记录容量上限，请先联系支持。") }
            if (!added.isEmpty || restoredCustom > 0) && !persist(changedDates: added) { throw CloudSyncError.message(message ?? "记录保存失败，请重试。") }
        } catch {
            state = previous
            for file in createdPhotos { try? FileManager.default.removeItem(at: file) }
            throw error
        }
        let existingJobs = aiService?.cloudJobs() ?? []
        let existingIDs = Set(existingJobs.map(\.id)).union(state.deletedAIJobIDs ?? [])
        let recoveredJobs = backup.records.aiJobs.filter {
            UUID(uuidString: $0.id) != nil && !existingIDs.contains($0.id) && $0.status == "succeeded" && $0.result != nil &&
            $0.request.date.hasPrefix(backup.records.month + "-") && ClubDates.date(fromKey: $0.request.date) != nil
        }.map { job in
            var copy = job; copy.request.payload = [:]; copy.consumed = true
            copy.digest = "restored-result/" + copy.id
            return copy
        }
        var reportsSaved = true
        if !recoveredJobs.isEmpty {
            reportsSaved = aiService?.replaceCloudJobs(existingJobs + recoveredJobs) == true
            scheduleCloudSync()
        }
        return "已补回 \(added.count) 天记录、\(restoredCustom) 项个人动作，已有日期和手动删除的内容没有覆盖。" + (missingPhotos > 0 ? "有 \(missingPhotos) 张照片缺失，文字记录已保留。" : "") + (reportsSaved ? "" : "AI 报告暂未保存，请保留备份并再次导入。")
    }
    func archiveMonth(_ month: String, backup: URL) -> Bool {
        message = "当前版本暂不提供删除式归档。导出不会移除记录，请另存备份。"
        return false
    }
    func exportConflict() throws -> URL {
        guard let id = activeAccountID else { throw CloudSyncError.message("请先登录。") }
        let source = fileURL.appendingPathExtension("conflict")
        guard FileManager.default.fileExists(atPath: source.path) else { throw CloudSyncError.message("暂无同时修改的备份。") }
        var folder = directory.appendingPathComponent("exports-user-\(id)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
        var values = URLResourceValues(); values.isExcludedFromBackup = true; try folder.setResourceValues(values)
        let destination = folder.appendingPathComponent("BojiClub-other-device-"+UUID().uuidString+".json")
        try FileManager.default.copyItem(at: source, to: destination); return destination
    }

    func continuationSessions(starting start: Date, ending end: Date, nextStart: Date) -> [AIPlanSession] {
        let today = ClubDates.calendar.startOfDay(for: Date())
        let sourceDates = PlanContinuationRules.sourceDates(start: start, end: end)
        return sourceDates.enumerated().compactMap { offset, from in
            guard let to = ClubDates.calendar.date(byAdding: .day, value: offset, to: nextStart), to >= today else { return nil }
            let exercises = log(for: from).exercises
            guard !exercises.isEmpty else { return nil }
            return AIPlanSession(date: ClubDates.key(to), label: "延续 \(ClubDates.label(from)) 的安排", exercises: exercises.map {
                AIPlanExercise(name: $0.name, muscle: $0.muscle, sets: $0.sets.map { AIPlanSet(weight: $0.weight, reps: $0.reps, durationSeconds: $0.durationSeconds) }, library_query: $0.libraryQuery, library_id: $0.libraryID, custom_id: $0.customExerciseID, custom_unit: $0.customUnit, rest_seconds: $0.restSeconds)
            })
        }
    }

    @discardableResult
    func addMeal(_ meal: Meal, photo: Data?, on date: Date, handledAIJobIDs: [String] = []) -> Bool {
        guard !ClubDates.isFuture(date) else { message = "饮食只能记录今天或过去日期。"; return false }
        guard !log(for: date).meals.contains(where: { $0.id == meal.id }), !handledAIJobIDs.contains(where: hasAppliedAIJob) else { message = "这餐或它的识别任务已处理，请查看已有记录。"; return false }
        guard requireMemberWrite(.logMeal, retry: { [weak self] in _ = self?.addMeal(meal, photo: photo, on: date, handledAIJobIDs: handledAIJobIDs) }) else { return false }
        guard RecordLimits.valid(meal) else { message = "营养数值不正确，请检查后保存。"; return false }
        guard log(for: date).meals.count < 50, !meal.name.isEmpty, meal.name.count <= 100 else { message = "一天最多记录 50 餐，餐食名称需为 1—100 字。"; return false }
        if let id = meal.sourceAIJobID, hasAppliedAIJob(id) {
            message = "这次识别结果已保存，可在饮食记录中查看。"
            return false
        }
        let previous = state
        var meal = meal
        var newPhotoURL: URL?
        if let jobID = meal.sourceAIJobID { meal.id = stableID("meal/\(jobID)") }
        if let photo {
            let filename = UUID().uuidString.lowercased() + ".jpg"
            do {
                try prepareMediaDirectory()
                try photo.write(to: mediaDirectory.appendingPathComponent(filename), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                meal.photoFilename = filename
                newPhotoURL = mediaDirectory.appendingPathComponent(filename)
            } catch {
                message = "照片保存失败，饮食数值仍会保存。"
            }
        }
        let key = ClubDates.key(date)
        var log = state.days[key] ?? DayLog()
        log.meals.append(meal)
        state.days[key] = log
        state.appliedAIJobs = Array(Set((state.appliedAIJobs ?? []) + handledAIJobIDs + [meal.sourceAIJobID].compactMap { $0 })).sorted()
        if persist(changedDates: [key]) { enqueueMealRecordIfNeeded(meal, date: date); return true }
        state = previous
        if let newPhotoURL { try? FileManager.default.removeItem(at: newPhotoURL) }
        return false
    }

    func removeMeal(_ id: UUID, on date: Date) {
        guard requireMemberWrite(.logMeal, retry: { [weak self] in self?.removeMeal(id, on: date) }) else { return }
        let previous = state
        let key = ClubDates.key(date)
        let meal = state.days[key]?.meals.first { $0.id == id }
        let media = [meal?.photoFilename, meal?.photoRemoteID].compactMap { $0 }.filter(validMediaID)
        state.days[key]?.meals.removeAll { $0.id == id }
        state.deletedMealIDs = Array(Set((state.deletedMealIDs ?? []) + [id.uuidString])).sorted()
        let references = Set(state.days.values.flatMap(\.meals).flatMap { [$0.photoFilename, $0.photoRemoteID].compactMap { $0?.lowercased() } })
        state.deletedMediaIDs = Array(Set((state.deletedMediaIDs ?? []) + media.map { $0.lowercased() }.filter { !references.contains($0) })).sorted()
        // BUILD219：删除/撤销带饮品的餐食时，同步软删随餐联动记入的饮水记录，避免残留孤儿饮水。
        let linkedWaterID = Water218.derivedID(forMealID: id)
        var removedLinkedWater = false
        if var diet218 = state.days[key]?.diet218,
           let wIdx = diet218.entries.firstIndex(where: { $0.id == linkedWaterID && !$0.deleted }) {
            var tomb = diet218.entries[wIdx]
            tomb.deleted = true
            tomb.updated = max(Date(), tomb.updated.addingTimeInterval(0.001))
            tomb.revision = UUID()
            diet218.entries[wIdx] = tomb
            state.days[key]?.diet218 = diet218
            removedLinkedWater = true
        }
        guard persist(changedDates: [key]) else { state = previous; return }
        if removedLinkedWater { WaterHealth218.shared.refresh(self) }
        cleanupDeletedPhotos()
    }

    /// BUILD197：把刚删除的一餐原样放回去（删除后 6 秒内的「撤销」）。
    /// 和 addMeal 的区别：这餐的识别任务早已标记为「已处理」，addMeal 会因此拒绝，所以单独走一条路；
    /// 同时要把 removeMeal 写下的删除标记清掉，否则云同步合并时这一餐会被再次删掉。
    @discardableResult
    func restoreMeal197(_ meal: Meal, photo: Data?, on date: Date) -> Bool {
        guard !ClubDates.isFuture(date) else { return false }
        guard !log(for: date).meals.contains(where: { $0.id == meal.id }) else { return true }
        guard requireMemberWrite(.logMeal, retry: { [weak self] in _ = self?.restoreMeal197(meal, photo: photo, on: date) }) else { return false }
        let previous = state
        var meal = meal
        var newPhotoURL: URL?
        if let photo {
            let filename = UUID().uuidString.lowercased() + ".jpg"
            do {
                try prepareMediaDirectory()
                try photo.write(to: mediaDirectory.appendingPathComponent(filename), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                meal.photoFilename = filename
                newPhotoURL = mediaDirectory.appendingPathComponent(filename)
            } catch {
                message = "照片没能恢复，饮食数值已放回。"
            }
        }
        let key = ClubDates.key(date)
        var dayLog = state.days[key] ?? DayLog()
        dayLog.meals.append(meal)
        // BUILD219：删除后 6 秒内撤销恢复餐食时，把刚刚同步软删的那条随餐饮水一并补回（用新 UUID 避开墓碑合并冲突）。
        let linkedID = Water218.derivedID(forMealID: meal.id)
        var restoredWater = false
        if var diet218 = dayLog.diet218,
           let tomb = diet218.entries.first(where: { $0.id == linkedID && $0.deleted && abs(Date().timeIntervalSince($0.updated)) <= 60 }) {
            let fresh = Water218(
                ml: tomb.ml,
                time: tomb.time,
                zone: tomb.zone,
                sourceLabel: tomb.sourceLabel
            )
            if fresh.valid(key) {
                diet218.entries.append(fresh)
                diet218.entries.sort { $0.id.uuidString < $1.id.uuidString }
                dayLog.diet218 = diet218
                restoredWater = true
            }
        }
        state.days[key] = dayLog
        state.deletedMealIDs = (state.deletedMealIDs ?? []).filter { $0.lowercased() != meal.id.uuidString.lowercased() }
        if persist(changedDates: [key]) {
            if restoredWater { WaterHealth218.shared.refresh(self) }
            enqueueMealRecordIfNeeded(meal, date: date)
            return true
        }
        state = previous
        if let newPhotoURL { try? FileManager.default.removeItem(at: newPhotoURL) }
        return false
    }

    private var photoCleanupTask: Task<Void, Never>?

    private func cleanupUnreferencedMealPhotos() {
        guard canSave else { return }
        guard UIApplication.shared.isProtectedDataAvailable else {
            mediaCleanupDeferredUntilUnlock = true
            return
        }
        let dir = mediaDirectory
        let ticket = generation
        let editSnapshot = localEditRevision
        let initialRefs = Set(state.days.values.flatMap(\.meals).flatMap { [$0.photoFilename, $0.photoRemoteID].compactMap { $0?.lowercased() } })
        photoCleanupTask?.cancel()
        photoCleanupTask = Task { @MainActor [weak self] in
            // 第一阶段：后台枚举目录，找到候选未引用文件（主线程零磁盘扫描）。
            let scanResult: Result<[URL], Error> = await Task.detached(priority: .utility) {
                guard FileManager.default.fileExists(atPath: dir.path) else { return .success([]) }
                do {
                    let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isRegularFileKey])
                    let candidates = files.filter { file in
                        let name = file.lastPathComponent
                        guard Self.isValidMediaID(name), !initialRefs.contains(name.lowercased()) else { return false }
                        return (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
                    }
                    return .success(candidates)
                } catch {
                    return .failure(error)
                }
            }.value
            guard let self, !Task.isCancelled, self.generation == ticket, self.canSave else { return }
            switch scanResult {
            case .failure(let error):
                if Self.isFileProtectionLockedError(error) {
                    self.mediaCleanupDeferredUntilUnlock = true
                } else {
                    self.mediaCleanupNotice = "本机照片清理暂未完成，记录保留。请解锁设备后重试。"
                }
            case .success(let candidates):
                guard !candidates.isEmpty else { self.mediaCleanupNotice = nil; return }
                // 若扫描期间用户有新编辑（如刚拍新餐写盘），以最新引用表二次复核，杜绝误删新图。
                let liveRefs: Set<String> = self.localEditRevision == editSnapshot
                    ? initialRefs
                    : Set(self.state.days.values.flatMap(\.meals).flatMap { [$0.photoFilename, $0.photoRemoteID].compactMap { $0?.lowercased() } })
                let verified = candidates.filter { !liveRefs.contains($0.lastPathComponent.lowercased()) }
                guard !verified.isEmpty else { self.mediaCleanupNotice = nil; return }
                let failed = await Task.detached(priority: .utility) {
                    var count = 0
                    for file in verified {
                        do { try FileManager.default.removeItem(at: file) }
                        catch { count += 1 }
                    }
                    return count
                }.value
                guard !Task.isCancelled, self.generation == ticket else { return }
                if failed > 0 && !UIApplication.shared.isProtectedDataAvailable {
                    self.mediaCleanupDeferredUntilUnlock = true
                } else {
                    self.mediaCleanupNotice = failed > 0 ? "有 \(failed) 张已移除的附件尚未从本机清理。请解锁设备后重试。" : nil
                }
            }
        }
    }
    private func cleanupDeletedPhotos() { cleanupUnreferencedMealPhotos() }
    func retryPhotoCleanup() { cleanupUnreferencedMealPhotos() }

    func photoFile(for meal: Meal) -> URL? {
        guard let filename = meal.photoFilename, validMediaID(filename) else { return nil }
        let candidates = [mediaDirectory.appendingPathComponent(filename), directory.appendingPathComponent(filename)]
        return candidates.first { FileManager.default.fileExists(atPath: $0.path) }
    }
    func photoExists(for meal: Meal) -> Bool { photoFile(for: meal).map { RecordPhoto.isValidJPEG(at: $0) } ?? false }
    private func prepareMediaDirectory() throws {
        try FileManager.default.createDirectory(at: mediaDirectory, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: mediaDirectory.path)
        var folder = mediaDirectory; var values = URLResourceValues(); values.isExcludedFromBackup = true; try folder.setResourceValues(values)
        let marker = mediaDirectory.appendingPathComponent(".protection-v6-afua")
        guard !FileManager.default.fileExists(atPath: marker.path) else { return }
        // 必须等到设备解锁后才能把旧的 Class A（.complete）照片降级为 AfterFirstUnlock，
        // 否则在锁屏后台唤醒时提前写入 marker 会导致存量 Class A 照片永久漏迁。
        guard UIApplication.shared.isProtectedDataAvailable else { return }
        for location in [mediaDirectory, directory] {
            for file in try FileManager.default.contentsOfDirectory(at: location, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey]) where validMediaID(file.lastPathComponent) {
                let properties = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard properties.isRegularFile == true, properties.isSymbolicLink != true else { continue }
                try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: file.path)
            }
        }
        try Data("v6".utf8).write(to: marker, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func photoData(for meal: Meal) -> Data? {
        guard let filename = meal.photoFilename, validMediaID(filename) else { return nil }
        if let data = try? Data(contentsOf: mediaDirectory.appendingPathComponent(filename)) { return data }
        return try? Data(contentsOf: directory.appendingPathComponent(filename))
    }

    /// base is the meal snapshot the editor opened. Only fields the user
    /// actually changed are written, so a newer value for another field (from
    /// sync or another device) is preserved instead of replaced by a stale
    /// whole-meal snapshot. Passing nil keeps the legacy whole-record behavior.
    func updateMealNutrition(_ edited: Meal, base: Meal? = nil, on date: Date) -> Bool {
        if let time = edited.eatenAt218, base?.eatenAt218 != time, time > Date() || !ClubDates.calendar.isDate(time, inSameDayAs: date) {
            message = "请选择当天已过去的用餐时间。"
            return false
        }
        let key = ClubDates.key(date)
        guard RecordLimits.valid(edited) else { message = "营养数值不正确，请检查后保存。"; return false }
        guard !edited.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, edited.name.count <= 100 else { message = "餐食名称需为 1 至 100 字。"; return false }
        guard requireMemberWrite(.logMeal, retry: { [weak self] in _ = self?.updateMealNutrition(edited, base: base, on: date) }) else { return false }
        guard let index = state.days[key]?.meals.firstIndex(where: { $0.id == edited.id }) else {
            message = "这条饮食记录已被移除，请返回刷新。"
            return false
        }
        let previous = state
        // Preserve the latest cloud photo and AI provenance while editing nutrition.
        guard let current = state.days[key]?.meals[index] else {
            message = "这条饮食记录已被移除，请返回刷新。"
            return false
        }
        state.days[key]?.meals[index] = MealNutritionMerge.merged(edited: edited, base: base, current: current)
        if persist(changedDates: [key]) { return true }
        state = previous
        return false
    }

    @discardableResult
    func savePlanText(_ text: String) -> Bool {
        let clean = String(text.prefix(16000))
        if state.importedPlan == clean { return true }
        let previous = state
        state.importedPlan = clean
        if text.count > 16000 { message = "计划文字最多保存 16000 字，超出部分未保存。请分段导入。" }
        if persist(changedDates: []) { return true }; state = previous; return false
    }

    @discardableResult
    private func mutate(_ date: Date, edit: (inout DayLog) -> Void) -> Bool {
        let previous = state
        let key = ClubDates.key(date)
        var log = state.days[key] ?? DayLog()
        edit(&log)
        let restPreference = (UserDefaults.standard.object(forKey: "training.rest.seconds") as? Int) ?? 60
        TrainingExecutionCapture.capture(before: previous.days[key] ?? DayLog(), after: &log, on: date, restSeconds: restPreference)
        // BUILD183 #11：有动作但还没有场次（新的一天第一次加动作 / 套训练包 / 采纳计划）时当场建一个，
        // 所有写入路径一次性覆盖。initialize 在已有场次时什么也不做。
        if !log.exercises.isEmpty { WorkoutSessions.initialize(&log) }
        WorkoutSessions.synchronize(&log)
        if log.completedSets == 0 { log.linkedDeviceWorkoutID = nil }
        state.days[key] = log
        // Exercise add/remove changes the cycle's actual training days. Refresh
        // derived plannedDates in the same save transaction (meals/health edits
        // leave the derived value unchanged).
        var changed: Set<String> = [key]
        changed.formUnion(TrainingCycle.refreshPlannedDates(covering: key, in: &state.days))
        guard persist(changedDates: Array(changed)) else { state = previous; return false }
        return true
    }

    private func recordPlanHistory(operationID: String, result: AIResult, start: Date, previous: SavedState,
                                   scope: [String], source: String? = nil, requestedJobID: String? = nil) {
        let origin = source ?? ((aiService?.job(operationID)?.request.kind == "parse_plan") ? "manual" : (operationID.hasPrefix("manual-plan-") || operationID.hasPrefix("coach-plan-")) ? "manual" : aiService?.job(operationID) == nil ? "continuation" : "ai")
        ClubHistoryRules.recordPlan(days: &state.days, previous: previous.days, operationID: operationID,
            result: result, start: start, source: origin, requestedProfile: historyProfile(jobID: requestedJobID ?? operationID),
            adoptedProfile: state.profile, nutrition: state.nutritionTarget ?? NutritionTarget.estimate(state.profile), scope: scope)
    }

    private func recordWeeklyPlanHistory(review: WeeklyReview, sessions: [AIPlanSession], previous: SavedState, start: Date, scope: [String]) {
        let result = AIResult(kind: "plan", notes: [], title: "根据周报调整的训练计划", sessions: sessions, plan_days: 7)
        recordPlanHistory(operationID: "weekly/" + review.id.uuidString, result: result, start: start,
            previous: previous, scope: scope, source: "weekly_review", requestedJobID: review.jobID)
    }

    func refreshClubInsights(now: Date = Date()) {
        guard editingAccountID != nil, canSave else { return }
        let today = ClubDates.key(now)
        let expired = state.days.keys.filter { key in
            key < today && ClubInsightLedger.leaves(state.days[key]?.insightEvents ?? []).contains {
                $0.isTodayReminder && $0.state == .active
            }
        }
        let previous = state
        let changed = ClubInsightLedger.reconcile(state: &state, dates: [today] + expired, now: now)
        guard !changed.isEmpty else { return }
        if !persist(changedDates: changed) { state = previous }
    }

    @discardableResult
    func giveInsightFeedback(kind: ClubInsightKind, action: ClubInsightFeedbackAction, eventID: String? = nil,
                             expectedOwner: Int, now: Date = Date()) -> Bool {
        guard editingAccountID == expectedOwner, canSave else { message = "账号状态已变化，请重新打开跟进。"; return false }
        guard kind.supported else { message = "当前版本暂不能修改这类跟进，请更新后重试。"; return false }
        if [ClubInsightFeedbackAction.helpful, .read, .unread, .archive, .unarchive].contains(action), !ClubInsightLedger.events(in: state).contains(where: { $0.id == eventID && $0.kind == kind }) {
            message = "这条跟进已不可用，请重新打开。"; return false
        }
        let previous = state
        guard let key = ClubInsightLedger.recordFeedback(state: &state, kind: kind, action: action, eventID: eventID, now: now) else { return true }
        if persist(changedDates: [key]) { return true }
        state = previous; return false
    }

    private func historyProfile(jobID: String?) -> MemberProfile {
        guard let jobID, let value = aiService?.job(jobID)?.request.payload["profile"],
              let data = try? JSONEncoder().encode(value),
              let profile = try? JSONDecoder().decode(MemberProfile.self, from: data) else { return state.profile }
        return profile
    }

    @discardableResult
    private func persist(changedDates: [String]) -> Bool {
        guard canSave else {
            message = "这次修改还没有保存，关闭 App 后可能丢失。请先保留当前内容，再尝试保存。"
            return false
        }
        let historyNow = Date()
        let previousDays = state.days
        let goalProfile = state.profile.aiProfile
        let goalNutrition = state.nutritionTarget ?? NutritionTarget.estimate(state.profile)
        do {
            var dates = Set(changedDates)
            if recordedGoalProfile != goalProfile || recordedGoalNutrition != goalNutrition {
                if let key = ClubHistoryRules.recordGoal(days: &state.days, profile: goalProfile,
                    nutrition: goalNutrition, now: historyNow) { dates.insert(key) }
            }
            for key in dates {
                // BUILD183 #11：所有落盘的日子都保证「有动作就有场次」（直接改 state.days 的路径也覆盖到）。
                if var day = state.days[key] {
                    if !day.exercises.isEmpty { WorkoutSessions.initialize(&day) }
                    WorkoutSessions.synchronize(&day)
                    state.days[key] = day
                }
            }
            dates.formUnion(ClubInsightLedger.reconcile(state: &state, dates: Array(dates), now: historyNow))
            try appendJournal(changedDates: Array(dates).sorted())
            recordedGoalProfile = goalProfile; recordedGoalNutrition = goalNutrition
            localEditRevision = UUID()
            dirty = true; publishWidgetSnapshot()
            aiService?.invalidateDomainQueries()
            // 训练进行中连续勾组/改重量时合并为 8 秒批同步，减少高频网络唤醒与并发冲突；
            // 非训练态保持 2.5 秒及时同步，退出训练页时 didSet 立刻 1 秒冲刷。
            scheduleSync(after: trainingInterfacePresented ? 8.0 : 2.5)
            return true
        } catch {
            // Keep history transactional with the record edit; callers restore
            // their own original state when persistence fails.
            state.days = previousDays
            message = "记录未能保存。\(AppErrorText.message(error, fallback: "请重试；如仍无法保存，请检查手机存储空间。"))"
            return false
        }
    }


    private func scheduleSync(after seconds: Double) {
        guard memberCloudSyncAllowed, accountService != nil, activeAccountID != nil else { return }
        if syncInProgress { needsAnotherSync = true; return }
        // BUILD181：只在稳定态（idle/synced/waiting/failed）且确实有本机改动时才翻成 pending。
        // 原来这里无条件翻转，会把 syncNow 刚写好的 .synced 立刻覆盖成 .pending，
        // 再由 1.2 秒后的 syncNow 翻回 .syncing，形成来回闪烁。
        // 外部真实改动会带来 localEditRevision 变化，仍会在下方给出正确的待同步提示。
        if dirty, case .syncing = syncStatus {
            // 同步进行中，不覆盖状态
        } else if dirty && syncStatus != .pending {
            syncStatus = .pending
        }
        syncTask?.cancel()
        syncTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }
            catch { return }
            guard let self, !Task.isCancelled else { return }
            await self.syncNow()
        }
    }

    private func scheduleMediaSync(_ account: AccountService, userID: Int, ticket: UUID) {
        guard mediaSyncTask == nil, generation == ticket, activeAccountID == userID else { return }
        pruneResolvedPhotoIssues()
        let pendingMeals = state.days.values.flatMap(\.meals).filter { meal in
            meal.photoFilename != nil && (meal.photoRemoteID == nil || !photoExists(for: meal))
        }
        guard !pendingMeals.isEmpty else {
            photosNeedDownload = false
            mediaSyncDeferredUntilUnlock = false
            mediaSyncMessage = nil
            return
        }
        // 锁屏后台唤醒时，若旧照片仍是 Class A（.complete）权限导致暂时不可读，切勿误判为缺失去重复下载或误报故障。
        if !UIApplication.shared.isProtectedDataAvailable {
            let hasLockedLocalFile = pendingMeals.contains { photoFile(for: $0) != nil }
            let migrationPending = !FileManager.default.fileExists(atPath: mediaDirectory.appendingPathComponent(".protection-v6-afua").path)
            if hasLockedLocalFile || migrationPending {
                mediaSyncDeferredUntilUnlock = true
                return
            }
        }
        let pending = pendingMeals.count
        let runID = UUID()
        mediaSyncRunID = runID
        mediaSyncMessage = "记录与照片分开同步，还有 \(pending) 张照片待处理"
        mediaSyncTask = Task { [weak self] in
            guard let self else { return }
            var uploadedCount = 0
            defer {
                if self.generation == ticket && self.mediaSyncRunID == runID {
                    self.mediaSyncTask = nil
                    self.mediaSyncRunID = nil
                    // BUILD219 修复：仅当本轮确实新上传成功了照片（uploadedCount > 0）才排程一次同步，
                    // 把新的 photoRemoteID 写回云端餐食记录；无新上传绝不排程，避免循环闪烁。
                    if uploadedCount > 0 {
                        self.scheduleSync(after: 1.5)
                    }
                }
            }
            do {
                uploadedCount = try await self.uploadPendingPhotos(account, userID: userID, ticket: ticket)
                try self.checkContext(ticket, userID)
                try await self.downloadMissingPhotos(account, userID: userID, ticket: ticket)
                try self.checkContext(ticket, userID)
                guard self.mediaSyncRunID == runID else { return }
                self.pruneResolvedPhotoIssues()
                if !self.mediaSyncDeferredUntilUnlock {
                    self.photosNeedDownload = false
                }
                let remaining = self.state.days.values.reduce(0) { total, day in
                    total + day.meals.filter { $0.photoFilename != nil && ($0.photoRemoteID == nil || !self.photoExists(for: $0)) }.count
                }
                self.mediaSyncMessage = (remaining == 0 || self.mediaSyncDeferredUntilUnlock) ? nil : "记录已保留，\(remaining) 张照片等待联网或重试"
            } catch {
                guard self.generation == ticket, self.activeAccountID == userID, self.mediaSyncRunID == runID else { return }
                if error is CancellationError { return }
                if Self.isFileProtectionLockedError(error) {
                    self.mediaSyncDeferredUntilUnlock = true
                    self.mediaSyncMessage = nil
                } else {
                    self.mediaSyncMessage = "照片暂未同步，原照片保留在本机；联网后继续。"
                }
            }
        }
    }

    private func applyCloudRecordsKeepingLocalHealth(_ incoming: CloudState) {
        var restored = incoming.savedState()
        for (key, day) in state.days where day.diet218 != nil {
            if let diet = DietDay218.merged([day.diet218, restored.days[key]?.diet218], key: key) {
                restored.days[key, default: DayLog()].diet218 = diet
            }
        }
        for (key, local) in state.days {
            // 云端没有这一天、但本地有 Apple 健康汇总或关联运动时，保留本地健康，避免下拉同步清掉健康日数据。
            if restored.days[key] == nil {
                if local.health != nil || local.linkedDeviceWorkoutID != nil {
                    var healthOnly = DayLog()
                    healthOnly.health = local.health
                    healthOnly.linkedDeviceWorkoutID = local.linkedDeviceWorkoutID
                    restored.days[key] = healthOnly
                }
                continue
            }
            guard var day = restored.days[key] else { continue }
            day.health = local.health
            day.linkedDeviceWorkoutID = local.linkedDeviceWorkoutID
            let deletedIDs = Set(((day.deletedBodyMeasurementIDs ?? []) + (local.deletedBodyMeasurementIDs ?? [])).map { $0.lowercased() })
            if !deletedIDs.isEmpty { day.deletedBodyMeasurementIDs = Array(deletedIDs).sorted() }
            let localMeasurements = (local.bodyMeasurements ?? []).filter { entry in
                guard entry.source == "healthkit" else { return false }
                return !(entry.id.map { deletedIDs.contains($0.uuidString.lowercased()) } ?? false)
            }
            if !localMeasurements.isEmpty {
                day.bodyMeasurements = ((day.bodyMeasurements ?? []).filter { $0.source != "healthkit" }) + localMeasurements
            }
            if day.bodyWeight?.source == "healthkit" { day.bodyWeight = nil }
            if day.bodyWeight == nil, let localW = local.bodyWeight, localW.source == "healthkit",
               !(localW.id.map { deletedIDs.contains($0.uuidString.lowercased()) } ?? false) {
                day.bodyWeight = localW
            }
            if let sessions = day.workoutSessions {
                let localSessions = local.workoutSessions ?? []
                day.workoutSessions = sessions.map { session in
                    var value = session
                    value.linkedDeviceWorkoutID = localSessions.first { $0.id == session.id }?.linkedDeviceWorkoutID ?? value.importedHealthWorkoutID
                    return value
                }
            }
            restored.days[key] = day
        }
        state = restored
        ensurePresetPlanPacks()
    }

    func manualReportWeightPoints(through date: Date) -> [BodyWeightPoint] {
        BodyWeightHistory.points(days: state.days.mapValues { $0.withoutReportPrivateHealth }, through: date)
    }

    /// 云同步里带不带 Apple 健康汇总：云端 AI 已同意，并且设置里「健康与手表」没关。
    /// 服务端自动日报 / 周报只能读到云上这份，所以这里必须和客户端自己提交的日报用同一套条件。
    private var cloudHealthAllowed: Bool {
        guard aiService?.routingConsentGranted == true, let owner = activeAccountID else { return false }
        return (try? ClubAutomationSettings.load(owner: owner))?.includeHealthRecovery ?? false
    }

    private func snapshot(includeLocalPhotos: Bool = false) -> CloudState {
        var copy = state
        if !includeLocalPhotos {
            for key in copy.days.keys {
                guard var day = copy.days[key] else { continue }
                for index in day.meals.indices where day.meals[index].photoRemoteID == nil { day.meals[index].photoFilename = nil }
                copy.days[key] = day
            }
        }
        return CloudState(copy, aiJobs: (aiService?.cloudJobs() ?? []).filter { !(state.deletedAIJobIDs ?? []).contains($0.id) },
                          includeHealth: cloudHealthAllowed)
    }

    private func stableID(_ key: String) -> UUID { BojiStableID.uuid(for: key) }

    private func checkContext(_ ticket: UUID, _ userID: Int) throws {
        try Task.checkCancellation()
        guard generation == ticket, activeAccountID == userID, accountService?.user?.id == userID else {
            throw CancellationError()
        }
    }

    private struct JournalEntry: Codable { var sequence: Int; var state: SavedState }
    private func appendJournal(changedDates: [String]) throws {
        var fragment = state
        fragment.days = Dictionary(uniqueKeysWithValues: Set(changedDates).map { ($0, state.days[$0] ?? DayLog()) })
        let entry = JournalEntry(sequence: journalSequence + 1, state: fragment)
        var data = try Self.sharedEncoder.encode(entry); data.append(10)
        if !FileManager.default.fileExists(atPath: journalURL.path) {
            guard FileManager.default.createFile(atPath: journalURL.path, contents: nil, attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]) else { throw CloudSyncError.message("记录文件无法创建。") }
        }
        var journal = journalURL; var values = URLResourceValues(); values.isExcludedFromBackup = true; try journal.setResourceValues(values)
        let handle = try FileHandle(forWritingTo: journalURL); defer { try? handle.close() }
        let offset = try handle.seekToEnd()
        // 不再每次改动都强制 fsync。写入先落在内核页缓存，进程崩溃（最常见的丢失场景）
        // 依然可以读到；replayJournal 本身也按「未完成尾部」处理，不会因为半条记录损坏主档。
        // 只有整理（压缩）时强制落盘，那里对完整性要求最高。
        do { try handle.write(contentsOf: data) }
        catch { try? handle.truncate(atOffset: offset); throw error }
        journalSequence = entry.sequence
        if offset + UInt64(data.count) > 8 * 1024 * 1024 {
            do { try handle.synchronize(); try persistLocalOnly(); try handle.truncate(atOffset: 0) }
            catch { message = "修改已保存在本机，记录整理稍后重试。" }
        }
    }
    private func replayJournal(after sequence: Int) throws {
        journalSequence = sequence
        guard FileManager.default.fileExists(atPath: journalURL.path) else { return }
        let data = try Data(contentsOf: journalURL)
        let scanned = JournalScanner.scan(data, as: JournalEntry.self)
        var candidate = state, last = sequence, bad = scanned.unreadableLines.count
        for entry in scanned.entries {
            guard entry.sequence > 0, entry.state.version == 1 else { bad += 1; continue }
            guard entry.sequence > sequence else { continue }
            guard entry.sequence > last else { bad += 1; continue }
            let days = candidate.days.merging(entry.state.days) { _, new in new }
            candidate = entry.state; candidate.days = days; last = entry.sequence
        }
        if bad > 0 {
            // Do not partially replace the live checkpoint or modify the damaged file.
            recoveryCandidate = candidate; recoverySequence = last; canSave = false; freshInstall = false
            localRecovery = LocalRecoverySummary(readableEntries: scanned.entries.count, unreadableEntries: bad,
                snapshotReadable: true, detail: "保存日志有 \(bad) 条无法读取。已保留原文件，并整理了其余可读取内容；请核对后选择恢复方式。无法读取的条目可能包含尚未同步的修改。")
            message = "本机记录需要恢复，请打开“记录修复”，不要重装 App。"
            return
        }
        if scanned.hasIncompleteTail {
            let backup = journalURL.appendingPathExtension("interrupted-" + UUID().uuidString)
            try data.write(to: backup, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            let handle = try FileHandle(forWritingTo: journalURL); defer { try? handle.close() }
            try handle.truncate(atOffset: UInt64(scanned.committedBytes)); try handle.synchronize()
            message = "上次保存被打断，已保留原文件并恢复此前记录。请核对最后一次修改。"
        }
        state = candidate; journalSequence = last
        if last > sequence { freshInstall = false; dirty = true }
    }

    /// BUILD216：设备解锁或回到前台时自动静默重试，消除「锁屏后台唤醒误报损坏、手动点重新读取才好」的问题。
    @discardableResult
    func retryLocalRecordsIfNeeded() -> Bool {
        guard activeAccountID != nil else { return false }
        guard UIApplication.shared.isProtectedDataAvailable else { return false }
        if canSave {
            resumeDeferredPhotoSyncAfterUnlock()
        }
        guard awaitingProtectedDataUnlock || (!canSave && localRecovery != nil && localRecovery?.snapshotReadable == false) else {
            return false
        }
        return retryLocalRecords(silent: true)
    }

    /// 解锁态主动复核一次权限迁移与过期报错（供修复页打开时即时自愈）。
    func pruneResolvedPhotoIssuesIfUnlocked() {
        guard canSave, UIApplication.shared.isProtectedDataAvailable else { return }
        let marker = mediaDirectory.appendingPathComponent(".protection-v6-afua")
        if !FileManager.default.fileExists(atPath: marker.path) {
            try? prepareMediaDirectory()
        }
        pruneResolvedPhotoIssues()
    }

    /// 设备解锁后自动完成旧 Class A 餐食照片权限降级、清理已自愈的照片报错，并续传锁屏期间延后的照片任务。
    private func resumeDeferredPhotoSyncAfterUnlock() {
        guard canSave, UIApplication.shared.isProtectedDataAvailable else { return }
        pruneResolvedPhotoIssuesIfUnlocked()
        if mediaCleanupDeferredUntilUnlock || mediaCleanupNotice != nil {
            mediaCleanupDeferredUntilUnlock = false
            cleanupUnreferencedMealPhotos()
        }
        if mediaSyncDeferredUntilUnlock {
            mediaSyncDeferredUntilUnlock = false
            if let account = accountService, let userID = activeAccountID, account.user?.id == userID, mediaSyncTask == nil {
                scheduleMediaSync(account, userID: userID, ticket: generation)
            }
        }
    }

    func retryLocalRecords() -> Bool {
        retryLocalRecords(silent: false)
    }

    private func retryLocalRecords(silent: Bool) -> Bool {
        guard activeAccountID != nil else { return false }
        let wasBlocked = awaitingProtectedDataUnlock || !canSave
        do {
            canSave = true
            try loadCurrentFile()
            guard canSave else { return false }
            awaitingProtectedDataUnlock = false
            migrateCoreStorageProtectionIfNeeded()
            ensureNutritionTarget()
            ensurePresetPlanPacks()
            loadDomainCommands()
            do {
                try prepareMediaDirectory()
                cleanupUnreferencedMealPhotos()
            } catch {
                if !silent && !Self.isFileProtectionLockedError(error) {
                    message = "本机照片保护升级未完成，请解锁设备后重试。"
                }
            }
            message = nil
            publishWidgetSnapshot()
            scheduleCloudSync()
            if wasBlocked {
                protectedDataRecoveryRevision += 1
            }
            return true
        } catch {
            canSave = false
            if Self.isFileProtectionLockedError(error) {
                awaitingProtectedDataUnlock = true
                if !silent {
                    message = "设备暂未完成解锁，原文件已保留，请解锁后再试。"
                }
                return false
            }
            awaitingProtectedDataUnlock = false
            if localRecovery == nil {
                localRecovery = LocalRecoverySummary(
                    readableEntries: 0,
                    unreadableEntries: 1,
                    snapshotReadable: false,
                    detail: "本机文件暂时无法读取，原文件已保留。可以先导出原文件，再重新读取或使用云端副本恢复。"
                )
            }
            if !silent {
                message = "仍无法读取，原文件已保留。请先导出或选择恢复方式。"
            }
            return false
        }
    }

    func exportRecoveryFiles() throws -> URL {
        guard let id = activeAccountID else { throw CloudSyncError.message("请先登录。") }
        var files: [String: String] = [:]
        for url in [fileURL, journalURL, fileURL.appendingPathExtension("recovery-pending")] where FileManager.default.fileExists(atPath: url.path) {
            files[url.lastPathComponent] = try Data(contentsOf: url).base64EncodedString()
        }
        let folder = directory.appendingPathComponent("exports-user-\(id)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
        let destination = folder.appendingPathComponent("BojiClub-recovery-" + UUID().uuidString + ".json")
        try JSONEncoder().encode(files).write(to: destination, options: [.atomic, .completeFileProtection])
        return destination
    }

    func restoreReadableRecords() throws {
        guard let id = activeAccountID, let candidate = recoveryCandidate, localRecovery?.snapshotReadable == true else {
            throw CloudSyncError.message("没有可直接恢复的本机记录，请导出原文件或尝试云端恢复。")
        }
        let envelope = LocalSyncEnvelope(state: candidate, base: cloudBase, cloudRevision: cloudRevision, journalSequence: recoverySequence)
        try LocalRecoveryTransaction.commit(JSONEncoder().encode(envelope), accountID: id, recordURL: fileURL)
        state = candidate; journalSequence = recoverySequence; canSave = true; freshInstall = false; dirty = true
        localRecovery = nil; recoveryCandidate = nil; message = nil
        publishWidgetSnapshot(); scheduleCloudSync()
    }

    func restoreCloudRecords() async throws {
        guard let id = activeAccountID, let account = accountService, account.user?.id == id else { throw CloudSyncError.message("请先登录并连接网络。") }
        let ticket = generation
        let response = try await CloudPartitionClient.read(account: account, userID: id, knownRevision: nil, cache: cloudPartitionCache)
        try checkContext(ticket, id)
        guard response.statusCode == 200 else { throw cloudError(response.http) }
        guard let remote = response.envelope, remote.unchanged != true else {
            throw CloudSyncError.message("云端恢复记录尚未读取完整，请重试；原文件已保留。")
        }
        guard let saved = remote.state, saved.savedState().version == 1 else { throw CloudSyncError.message("云端暂无可恢复记录，原文件已保留。") }
        let envelope = LocalSyncEnvelope(state: saved.savedState(), base: saved, cloudRevision: remote.revision, journalSequence: 0)
        try LocalRecoveryTransaction.commit(JSONEncoder().encode(envelope), accountID: id, recordURL: fileURL)
        state = saved.savedState(); cloudBase = saved; cloudRevision = remote.revision; journalSequence = 0
        canSave = true; freshInstall = false; dirty = false; localRecovery = nil; recoveryCandidate = nil; message = nil
        aiService?.replaceCloudJobs(saved.aiJobs ?? []); photosNeedDownload = true
        publishWidgetSnapshot(); scheduleCloudSync()
    }

    private func checkpoint(ticket: UUID, userID: Int) async throws {
        let sequence = journalSequence
        let writeTicket = snapshotWriteGeneration
        let targetURL = fileURL
        let stagedURL = targetURL.appendingPathExtension("ckpt-" + UUID().uuidString)
        let saved = LocalSyncEnvelope(state: state, base: cloudBase, cloudRevision: cloudRevision, journalSequence: sequence)
        try await Task.detached(priority: .utility) {
            let data = try JSONEncoder().encode(saved)
            try data.write(to: stagedURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            var excluded = stagedURL
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? excluded.setResourceValues(values)
        }.value
        do {
            try checkContext(ticket, userID)
            guard writeTicket == snapshotWriteGeneration else {
                Task.detached(priority: .utility) { try? FileManager.default.removeItem(at: stagedURL) }
                needsAnotherSync = true
                return
            }
            if FileManager.default.fileExists(atPath: targetURL.path) {
                _ = try FileManager.default.replaceItemAt(targetURL, withItemAt: stagedURL)
            } else {
                try FileManager.default.moveItem(at: stagedURL, to: targetURL)
            }
        } catch {
            Task.detached(priority: .utility) { try? FileManager.default.removeItem(at: stagedURL) }
            throw error
        }
        // Edits made while encoding remain in the journal and are replayed after this checkpoint.
        if journalSequence == sequence, FileManager.default.fileExists(atPath: journalURL.path) {
            let handle = try FileHandle(forWritingTo: journalURL); defer { try? handle.close() }
            try? handle.truncate(atOffset: 0)
        }
        publishWidgetSnapshot()
    }

    private func persistLocalOnly() throws {
        guard canSave else { throw CloudSyncError.message("本地记录不可用，暂时无法同步。") }
        let envelope = LocalSyncEnvelope(state: state, base: cloudBase, cloudRevision: cloudRevision, journalSequence: journalSequence)
        try JSONEncoder().encode(envelope).write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        snapshotWriteGeneration = UUID()
        publishWidgetSnapshot()
    }

    /// 合并短时间内的多次改动，再重建小组件快照。
    /// 原来每次 mutate 都会立刻重建 8 天快照、365 天连续打卡统计并编码一次 JSON，
    /// 完成一组、切一次重量都会付这份开销，直接体现为点击不跟手。
    func publishWidgetSnapshot(now: Date = Date()) {
        widgetSnapshotTask?.cancel()
        widgetSnapshotTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(320))
            guard !Task.isCancelled, let self else { return }
            await self.writeWidgetSnapshot(now: Date())
        }
    }

    private func clearWidgetSnapshotImmediately() {
        let shared = UserDefaults(suiteName: "group.com.bojiclub.shared")
        shared?.removeObject(forKey: "training.snapshot")
        shared?.removeObject(forKey: "training.snapshots.v2")
        WidgetCenter.shared.reloadAllTimelines()
    }

    private func writeWidgetSnapshot(now: Date = Date()) async {
        guard activeAccountID != nil else {
            let worker = Task.detached(priority: .utility) {
                guard !Task.isCancelled else { return }
                let shared = UserDefaults(suiteName: "group.com.bojiclub.shared")
                shared?.removeObject(forKey: "training.snapshot")
                shared?.removeObject(forKey: "training.snapshots.v2")
                WidgetCenter.shared.reloadAllTimelines()
            }
            await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
            return
        }
        let target = reportNutritionTarget(on: now) ?? NutritionTarget.estimate(state.profile)
        let todayLedgerBudget: Double = target.generalGuidanceOnly != true
            ? BojiEnergyLedgerEngine.ledger(store: self, health: BojiAppModel.shared.health, target: target, date: now).budget
            : target.targetCaloriesMid
        let work = WidgetSnapshotWork(state: state, target: target, today: now, todayLedgerBudget: todayLedgerBudget)
        let worker = Task.detached(priority: .utility) {
            guard !Task.isCancelled else { return }
            let shared = UserDefaults(suiteName: "group.com.bojiclub.shared")
            let old = shared?.data(forKey: "training.snapshots.v2").flatMap { try? JSONDecoder().decode(TrainingWidgetCache.self, from: $0) }
            let today = work.today
            let state = work.state
            let target = work.target
            let calendar = ClubDates.calendar
            let planIndex = PlanCalendarIndex(days: state.days)

            // 计算本周周一到周日的 7 天出勤标记
            let weekday = (calendar.component(.weekday, from: today) + 5) % 7 // 0 = 周一 ... 6 = 周日
            let monday = calendar.date(byAdding: .day, value: -weekday, to: calendar.startOfDay(for: today)) ?? today
            let weeklyFlags: [Bool] = (0..<7).map { offset in
                guard let d = calendar.date(byAdding: .day, value: offset, to: monday) else { return false }
                let dayLog = state.days[ClubDates.key(d)]
                return (dayLog?.hasConfirmedTraining == true) || ((dayLog?.trainingLog.completedSets ?? 0) > 0)
            }
            let weeklyTrained = weeklyFlags.filter { $0 }.count
            // BUILD185 #11：本周每天的训练容量（已确认的按确认值，进行中的按已完成组）。
            let weeklyVolumes: [Double] = (0..<7).map { offset in
                guard let d = calendar.date(byAdding: .day, value: offset, to: monday),
                      let dayLog = state.days[ClubDates.key(d)] else { return 0 }
                let confirmed = dayLog.confirmedTraining.volume
                return confirmed > 0 ? confirmed : dayLog.volume
            }
            let weeklyGoal = max(1, state.profile.daysPerWeek)

            // 计算连续打卡天数（训练或饮食记录）
            var streak = 0
            var cursor = calendar.startOfDay(for: today)
            let todayLog = state.days[ClubDates.key(cursor)]
            let hasTodayActivity = (todayLog?.hasConfirmedTraining == true) || ((todayLog?.trainingLog.completedSets ?? 0) > 0) || !(todayLog?.meals.isEmpty ?? true)
            if !hasTodayActivity, let yesterday = calendar.date(byAdding: .day, value: -1, to: cursor) {
                cursor = yesterday
            }
            for _ in 0..<365 {
                guard let dLog = state.days[ClubDates.key(cursor)],
                      dLog.hasConfirmedTraining || dLog.trainingLog.completedSets > 0 || !dLog.meals.isEmpty else { break }
                streak += 1
                guard let prev = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
                cursor = prev
            }

            let snapshots = (0..<8).compactMap { offset -> TrainingWidgetSnapshot? in
                guard let dayDate = calendar.date(byAdding: .day, value: offset, to: today) else { return nil }
                let date = ClubDates.key(dayDate)
                let day = state.days[date] ?? DayLog()
                // v28 P0-5 + P2-3：聚合全天已确认场次与当前场次，避免新增第 2 场空白训练把第 1 场已练进度清零；<60s 有氧不再地板除归零。
                let training = day.trainingLog
                let confirmedExercises = day.confirmedTraining.exercises
                let confirmedIDs = Set(confirmedExercises.map(\.id))
                let combinedExercises = confirmedExercises + training.exercises.filter { !confirmedIDs.contains($0.id) }
                let isFutureDay = ClubDates.isFuture(dayDate, now: today)
                let exerciseNames = combinedExercises.prefix(5).map(\.displayName)
                let cardioDoneSets = combinedExercises.filter(\.isCardioExercise).flatMap(\.sets).filter(\.validCompletion)
                let cardioTotalSecs = cardioDoneSets.reduce(0) { $0 + ($1.durationSeconds ?? 0) }
                let cardioMins = cardioTotalSecs > 0 ? max(1, (cardioTotalSecs + 30) / 60) : 0
                let cardioDist = cardioDoneSets.reduce(0.0) { $0 + ($1.distanceKM ?? 0) }
                let cardioElev = Int(cardioDoneSets.reduce(0.0) { $0 + ($1.elevationGainMeters ?? 0) }.rounded())
                let strengthExercises = combinedExercises.filter { !$0.isCardioExercise }
                let strengthTotal = strengthExercises.reduce(0) { $0 + $1.sets.count }
                let strengthDone = strengthExercises.flatMap(\.sets).filter(\.validCompletion).count
                let shownExercises = Array(combinedExercises.prefix(5))
                let totalCompletedSets = combinedExercises.flatMap(\.sets).filter(\.validCompletion).count
                let totalPlannedSets = combinedExercises.reduce(0) { $0 + $1.sets.count }
                let restDay = PlanDayStatus.resolve(date: dayDate, state: state, index: planIndex) == .restDay
                let focus = B184DayFocus.title(combinedExercises.filter { !$0.sets.isEmpty })
                let ledgerBudget: Double = isFutureDay ? target.targetCaloriesMid : work.todayLedgerBudget
                var value = TrainingWidgetSnapshot(
                    date: date,
                    workoutName: combinedExercises.first?.displayName ?? (isFutureDay ? "暂无训练安排" : "今天还没有训练计划"),
                    completedSets: totalCompletedSets,
                    totalSets: totalPlannedSets,
                    calories: day.calories,
                    protein: day.protein,
                    mealCount: day.meals.count,
                    updatedAt: today,
                    knownMealCount: day.knownMeals.count,
                    carbs: day.carbs,
                    fat: day.fat,
                    calorieTarget: ledgerBudget,
                    proteinTarget: target.targetProteinGrams,
                    carbsTarget: target.targetCarbsGrams,
                    fatTarget: target.targetFatGrams,
                    weeklyTrainedDays: weeklyTrained,
                    weeklyTargetDays: weeklyGoal,
                    weeklyFlags: weeklyFlags,
                    streakDays: streak,
                    exerciseNames: exerciseNames.isEmpty ? nil : exerciseNames,
                    steps: day.health?.steps.map { Int($0.value.rounded()) },
                    sleepHours: (day.health?.nightSleep ?? day.health?.sleep)?.value,
                    cardioMinutes: cardioMins > 0 ? cardioMins : nil,
                    cardioDistanceKM: cardioDist > 0 ? (cardioDist * 100).rounded() / 100 : nil,
                    cardioElevationMeters: cardioElev > 0 ? cardioElev : nil,
                    strengthTotalSets: strengthTotal,
                    strengthCompletedSets: strengthDone
                )
                value.weeklyVolumes = weeklyVolumes
                value.exerciseDone = shownExercises.isEmpty ? nil : shownExercises.map { $0.sets.filter(\.validCompletion).count }
                value.exerciseTotal = shownExercises.isEmpty ? nil : shownExercises.map { $0.sets.count }
                value.focusTitle = focus.isEmpty ? nil : focus
                value.isRestDay = restDay
                if isFutureDay { value.exerciseDone = value.exerciseDone.map { $0.map { _ in 0 } } }
                if isFutureDay {
                    value.completedSets = 0; value.calories = 0; value.protein = 0
                    value.carbs = 0; value.fat = 0; value.mealCount = 0; value.knownMealCount = 0
                }
                if let previous = old?.snapshots.first(where: { $0.date == date }) {
                    value.updatedAt = previous.updatedAt
                    if value != previous { value.updatedAt = today }
                }
                return value
            }
            guard !Task.isCancelled else { return }
            let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
            guard let data = try? encoder.encode(TrainingWidgetCache(snapshots: snapshots)),
                  data != shared?.data(forKey: "training.snapshots.v2") else { return }
            guard !Task.isCancelled else { return }
            shared?.set(data, forKey: "training.snapshots.v2")
            if let current = snapshots.first, let legacy = try? encoder.encode(current) {
                shared?.set(legacy, forKey: "training.snapshot")
            }
            WidgetCenter.shared.reloadAllTimelines()
        }
        await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
    }

    nonisolated private static func isValidMediaID(_ value: String) -> Bool {
        value.range(of: #"^[0-9a-fA-F-]{36}\.jpg$"#, options: .regularExpression) != nil
    }
    private func validMediaID(_ value: String) -> Bool { Self.isValidMediaID(value) }

    private func notePhotoIssue(_ day: String, _ meal: Meal, _ detail: String, isDownload: Bool = false) {
        let issue = PhotoSyncIssue(dateKey: day, mealID: meal.id, mealName: meal.name, detail: detail, isDownload: isDownload)
        photoSyncIssues.removeAll { $0.id == issue.id }; photoSyncIssues.append(issue)
        photoRetryDates[issue.id] = Date().addingTimeInterval(300)
    }
    private func clearPhotoIssue(_ day: String, _ meal: Meal) {
        let key = day + "/" + meal.id.uuidString
        photoSyncIssues.removeAll { $0.id == key }; photoRetryDates.removeValue(forKey: key); photoSilentRetries.removeValue(forKey: key)
    }
    /// 自动清理已删除餐食、或已同时存在于云端与本机磁盘的过期照片报错，避免解锁/恢复后横幅永久残留。
    private func pruneResolvedPhotoIssues() {
        guard !photoSyncIssues.isEmpty else { return }
        photoSyncIssues.removeAll { issue in
            guard let meal = state.days[issue.dateKey]?.meals.first(where: { $0.id == issue.mealID }),
                  meal.photoFilename != nil else {
                photoRetryDates.removeValue(forKey: issue.id)
                photoSilentRetries.removeValue(forKey: issue.id)
                return true
            }
            if meal.photoRemoteID != nil && photoExists(for: meal) {
                photoRetryDates.removeValue(forKey: issue.id)
                photoSilentRetries.removeValue(forKey: issue.id)
                return true
            }
            return false
        }
    }
    private func isTransientPhotoError(_ error: Error) -> Bool {
        if let network = error as? URLError {
            return [.timedOut, .networkConnectionLost, .notConnectedToInternet,
                    .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed,
                    .internationalRoamingOff, .dataNotAllowed].contains(network.code)
        }
        let text = error.localizedDescription
        return text.contains("（502）") || text.contains("（503）") || text.contains("（504）") || text.contains("（429）")
    }
    private func scheduleSilentMediaRetry(_ account: AccountService, userID: Int, ticket: UUID, after delay: TimeInterval) {
        mediaRetryTask?.cancel()
        mediaRetryTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: UInt64(max(1, delay) * 1_000_000_000)) }
            catch { return }
            guard let self, !Task.isCancelled, self.generation == ticket, self.activeAccountID == userID else { return }
            self.mediaRetryTask = nil
            if self.mediaSyncTask == nil {
                self.scheduleMediaSync(account, userID: userID, ticket: ticket)
            }
        }
    }
    /// 瞬态网络/超时错误先静默退避重传 2 次（3s → 10s），不立即弹出全屏警告横幅；锁屏文件权限受限时静默延后到解锁；仅真失败或文件损坏才上报。
    private func handlePhotoTransferFailure(_ account: AccountService, userID: Int, ticket: UUID, day: String, meal: Meal, key: String, error: Error, baseDelay: TimeInterval? = nil, isDownload: Bool = false) {
        if Self.isFileProtectionLockedError(error) {
            mediaSyncDeferredUntilUnlock = true
            return
        }
        if isTransientPhotoError(error) {
            let attempts = (photoSilentRetries[key] ?? 0) + 1
            photoSilentRetries[key] = attempts
            if attempts <= 2 {
                let delay = baseDelay ?? (attempts == 1 ? 3.0 : 10.0)
                photoRetryDates[key] = Date().addingTimeInterval(delay)
                let offline = (error as? URLError)?.code == .notConnectedToInternet
                if !offline {
                    scheduleSilentMediaRetry(account, userID: userID, ticket: ticket, after: delay + 0.3)
                }
                return
            }
        }
        notePhotoIssue(day, meal, AppErrorText.message(error), isDownload: isDownload)
    }
    /// BUILD181：返回是否真的排入了重试。同步进行中时不静默丢弃，交由 needsAnotherSync
    /// 在本轮结束后执行，让调用方能给出准确反馈（原来无论是否排上都提示「已安排重试」）。
    @discardableResult
    func retryPhotos() -> Bool {
        mediaRetryTask?.cancel(); mediaRetryTask = nil
        mediaSyncTask?.cancel(); mediaSyncTask = nil; mediaSyncRunID = nil
        mediaSyncDeferredUntilUnlock = false
        pruneResolvedPhotoIssuesIfUnlocked()
        let hasPending = state.days.values.contains { day in
            day.meals.contains { meal in
                meal.photoFilename != nil && (meal.photoRemoteID == nil || !photoExists(for: meal))
            }
        }
        if photoSyncIssues.isEmpty && !hasPending {
            photosNeedDownload = false
            mediaSyncMessage = nil
            return true
        }
        photoRetryDates = [:]; photoSilentRetries = [:]; photosNeedDownload = true
        if syncInProgress {
            needsAnotherSync = true
            autoResyncCount = 0 // 用户主动重试，重置自动重排计数
            return false
        }
        autoResyncCount = 0
        scheduleSync(after: 0)
        return true
    }
    func removeBrokenPhoto(_ issue: PhotoSyncIssue) -> Bool {
        guard canSave, let index = state.days[issue.dateKey]?.meals.firstIndex(where: { $0.id == issue.mealID }) else { return false }
        let old = state
        let remote = state.days[issue.dateKey]?.meals[index].photoRemoteID
        state.days[issue.dateKey]?.meals[index].photoFilename = nil; state.days[issue.dateKey]?.meals[index].photoRemoteID = nil
        if let remote, !state.days.values.contains(where: { $0.meals.contains(where: { $0.photoRemoteID == remote }) }) {
            state.deletedMediaIDs = Array(Set((state.deletedMediaIDs ?? []) + [remote]))
        }
        guard persist(changedDates: [issue.dateKey]) else { state = old; return false }
        photoSyncIssues.removeAll { $0.id == issue.id }; photoRetryDates.removeValue(forKey: issue.id); photoSilentRetries.removeValue(forKey: issue.id)
        cleanupUnreferencedMealPhotos(); photoChangeID = UUID(); return true
    }
    func replaceBrokenPhoto(_ issue: PhotoSyncIssue, data: Data) async throws {
        guard let user = activeAccountID else { throw CloudSyncError.message("请先登录。") }
        let ticket = generation
        let compressed = await Task.detached(priority: .utility) { RecordPhoto.jpeg(data) }.value
        try checkContext(ticket, user)
        guard canSave, let jpeg = compressed, let index = state.days[issue.dateKey]?.meals.firstIndex(where: { $0.id == issue.mealID }) else { throw CloudSyncError.message("照片无法读取或记录已改变，请重新选择。") }
        try prepareMediaDirectory()
        let name = UUID().uuidString.lowercased() + ".jpg", old = state
        let file = mediaDirectory.appendingPathComponent(name)
        try jpeg.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        let remote = state.days[issue.dateKey]?.meals[index].photoRemoteID
        state.days[issue.dateKey]?.meals[index].photoFilename = name; state.days[issue.dateKey]?.meals[index].photoRemoteID = nil
        if let remote, !state.days.values.contains(where: { $0.meals.contains(where: { $0.photoRemoteID == remote }) }) { state.deletedMediaIDs = Array(Set((state.deletedMediaIDs ?? []) + [remote])) }
        guard persist(changedDates: [issue.dateKey]) else { state = old; try? FileManager.default.removeItem(at: file); throw CloudSyncError.message(takeMessage()) }
        photoSyncIssues.removeAll { $0.id == issue.id }; photoRetryDates.removeValue(forKey: issue.id); photoSilentRetries.removeValue(forKey: issue.id)
        cleanupUnreferencedMealPhotos(); photoChangeID = UUID()
    }
    private func uploadPendingPhotos(_ account: AccountService, userID: Int, ticket: UUID) async throws -> Int {
        try prepareMediaDirectory()
        var uploadedCount = 0
        let photos = state.days.flatMap { date, log in log.meals.map { (date, $0) } }
        for (day, meal) in photos {
            try checkContext(ticket, userID)
            guard meal.photoRemoteID == nil, let filename = meal.photoFilename else { continue }
            let key = day + "/" + meal.id.uuidString
            if let retry = photoRetryDates[key], retry > Date() { continue }
            do {
                guard validMediaID(filename) else { throw CloudSyncError.message("照片在本机缺失，可以重新选图或只保留文字记录。") }
                guard let photo = photoData(for: meal) else {
                    if !UIApplication.shared.isProtectedDataAvailable, photoFile(for: meal) != nil {
                        mediaSyncDeferredUntilUnlock = true
                        continue
                    }
                    throw CloudSyncError.message("照片在本机缺失，可以重新选图或只保留文字记录。")
                }
                guard photo.count <= 4 * 1024 * 1024, photo.starts(with: [0xff,0xd8,0xff]), RecordPhoto.isValidJPEG(photo) else { throw CloudSyncError.message("照片过大或损坏，请重新选图；选择后会自动压缩。") }
                let response = try await account.cloudRequest(path: "/me/media/\(filename.lowercased())", method: "PUT", body: photo, contentType: "image/jpeg", expectedUserID: userID)
                try checkContext(ticket, userID)
                if response.statusCode == 429 {
                    handlePhotoTransferFailure(account, userID: userID, ticket: ticket, day: day, meal: meal, key: key, error: CloudSyncError.message("照片上传较密集，稍后重试；文字记录会继续同步。（429）"), baseDelay: 8.0, isDownload: false)
                    return uploadedCount
                }
                guard response.statusCode == 200 else { throw cloudError(response) }
                if let index = state.days[day]?.meals.firstIndex(where: { $0.id == meal.id }), state.days[day]?.meals[index].photoFilename == filename, state.days[day]?.meals[index].photoRemoteID == nil {
                    let previous = state
                    state.days[day]?.meals[index].photoRemoteID = filename.lowercased()
                    do {
                        try appendJournal(changedDates: [day])
                        localEditRevision = UUID()
                        dirty = true
                        uploadedCount += 1
                    } catch {
                        state = previous; throw error
                    }
                    clearPhotoIssue(day, meal)
                    // BUILD219：不再伪造修改 cloudBase（cloudBase 必须反映云端真实状态），
                    // 让随后的补同步正常 diff 并把 photoRemoteID 持久化到云端餐食记录。
                    photoChangeID = UUID()
                }
            } catch is CancellationError { throw CancellationError() }
              catch {
                  try checkContext(ticket, userID)
                  handlePhotoTransferFailure(account, userID: userID, ticket: ticket, day: day, meal: meal, key: key, error: error, isDownload: false)
                  if let network = error as? URLError, [.notConnectedToInternet, .networkConnectionLost, .timedOut].contains(network.code) { return uploadedCount }
              }
        }
        return uploadedCount
    }
    private func downloadMissingPhotos(_ account: AccountService, userID: Int, ticket: UUID) async throws {
        try prepareMediaDirectory()
        let photos = state.days.flatMap { day, log in log.meals.map { (day, $0) } }
        for (day, meal) in photos {
            try checkContext(ticket, userID)
            guard let remoteID = meal.photoRemoteID, let filename = meal.photoFilename else { continue }
            if photoExists(for: meal) {
                clearPhotoIssue(day, meal)
                continue
            }
            if !UIApplication.shared.isProtectedDataAvailable, photoFile(for: meal) != nil {
                mediaSyncDeferredUntilUnlock = true
                continue
            }
            let key = day + "/" + meal.id.uuidString
            if let retry = photoRetryDates[key], retry > Date() { continue }
            do {
                guard validMediaID(remoteID), validMediaID(filename) else { throw CloudSyncError.message("图片标识无法读取，请重新选图。") }
                let response = try await account.cloudRequest(path: "/me/media/\(remoteID.lowercased())", expectedUserID: userID)
                try checkContext(ticket, userID)
                guard response.statusCode == 200 else { throw cloudError(response) }
                guard response.data.count <= 4 * 1024 * 1024, RecordPhoto.isValidJPEG(response.data) else { throw CloudSyncError.message("下载的照片无法读取，可以重试或重新选图。") }
                guard state.days[day]?.meals.contains(where: { $0.id == meal.id && $0.photoRemoteID == remoteID && $0.photoFilename == filename }) == true else { continue }
                try response.data.write(to: mediaDirectory.appendingPathComponent(filename), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                clearPhotoIssue(day, meal); photoChangeID = UUID()
            } catch is CancellationError { throw CancellationError() }
              catch {
                  try checkContext(ticket, userID)
                  handlePhotoTransferFailure(account, userID: userID, ticket: ticket, day: day, meal: meal, key: key, error: error, isDownload: true)
                  if let network = error as? URLError, [.notConnectedToInternet, .networkConnectionLost, .timedOut].contains(network.code) { return }
              }
        }
    }

    private func cloudError(_ response: AccountRawResponse) -> Error {
        let text = (try? JSONDecoder().decode(CloudErrorEnvelope.self, from: response.data))?.error
        if response.statusCode == 401 { return CloudSyncError.message("登录已过期，请重新登录后同步。本机记录已保留。") }
        // 413 = 单次上传超过服务器（nginx）允许的大小；这是同步一直失败最常见的原因之一。
        if response.statusCode == 413 { return CloudSyncError.message("单次上传的数据超过服务器上限（413），请联系管理员调大上传限制；本机记录已保留。") }
        return CloudSyncError.message(text.map { "\($0)（\(response.statusCode)）" } ?? "云端同步暂不可用（\(response.statusCode)）。")
    }

    // MARK: - Phase 1: Domain Command 队列（训练生命周期 + 直接记录）

    private struct DomainCommandStore: Codable {
        var pending: [PendingDomainCommand]
        var confirmedFinishSessions: [String]
    }

    /// 远程开关：未开放时所有写入沿用旧的全量同步路径（保守灰度）。
    var domainTrainingCommandsEnabled: Bool { accountService?.remoteConfig?.config.trainingCommands ?? false }
    var domainDirectRecordsEnabled: Bool { accountService?.remoteConfig?.config.directRecords ?? false }

    private var domainCommandFileURL: URL {
        directory.appendingPathComponent("domain-commands-user-\(activeAccountID ?? 0)-v1.json")
    }

    func loadDomainCommands() {
        pendingDomainCommands = []
        confirmedFinishSessions = []
        guard let owner = activeAccountID else { return }
        guard let data = try? Data(contentsOf: domainCommandFileURL),
              let store = try? JSONDecoder().decode(DomainCommandStore.self, from: data) else { return }
        pendingDomainCommands = store.pending.filter { $0.owner == owner }
        confirmedFinishSessions = Set(store.confirmedFinishSessions)
    }

    private func persistDomainCommands() {
        guard let owner = activeAccountID, canSave else { return }
        let store = DomainCommandStore(pending: pendingDomainCommands, confirmedFinishSessions: confirmedFinishSessions.sorted())
        guard let data = try? JSONEncoder().encode(store) else { return }
        do { try data.write(to: domainCommandFileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }
        catch { message = "有一笔操作尚未可靠入队，请保持 App 打开重试。" }
    }

    func enqueueDomainCommand(_ command: PendingDomainCommand) {
        guard canSave, activeAccountID == command.owner else {
            message = "这次修改还没有保存，关闭 App 后可能丢失。请先保留当前内容，再尝试保存。"
            return
        }
        pendingDomainCommands.removeAll { $0.commandID == command.commandID }
        pendingDomainCommands.append(command)
        persistDomainCommands()
        scheduleCloudSync()
    }

    /// 冲突重放上限。到上限才放回待同步列表，中间全程静默。
    private static let domainCommandMaxAttempts = 4
    /// 训练类命令：数据已写入当天记录，命令被拒时由分批同步兜底上传。
    static let trainingCommandTypes: Set<String> = [DomainCommandType.sessionStart, DomainCommandType.sessionFinish,
                                                     DomainCommandType.logSet, DomainCommandType.correctSet]

    /// BUILD178 一次性迁移：旧版本留下的「被拒」命令。训练类直接交给同步（数据已在本机记录里），
    /// 其余的（体重、饮食直存）清零重试一次。只在每个账号第一次启动 178 时执行。
    /// BUILD183 #11：BUILD182 及以前，往空白的一天加动作不会建场次，`trainingLog` 在这种日子是空的（训练页「还没有动作」）。
    /// 现在写入路径都会建场次；这里给已经存在的老数据补一次：有动作、没场次的日子跑一遍 initialize 并持久化。
    func migrateSessionlessDays183(owner: Int) {
        let key = "boji.sessionless-days.migrated183.\(owner)"
        guard owner > 0, activeAccountID == owner, canSave, !UserDefaults.standard.bool(forKey: key) else { return }
        // 只补「没有开始过」的日子的场次信息：initialize 只建场次、不改动作和完成状态，进行中的训练不受影响。
        let previous = state
        var changed: [String] = []
        for (dateKey, day) in state.days where !day.exercises.isEmpty && (day.workoutSessions ?? []).isEmpty {
            var updated = day
            WorkoutSessions.initialize(&updated)
            WorkoutSessions.synchronize(&updated)
            state.days[dateKey] = updated
            changed.append(dateKey)
        }
        guard !changed.isEmpty else { UserDefaults.standard.set(true, forKey: key); return }
        if persist(changedDates: changed.sorted()) {
            UserDefaults.standard.set(true, forKey: key)
        } else {
            state = previous
        }
    }

    private func migrateBlockedDomainCommands178(owner: Int) {
        let key = "boji.domain-commands.migrated178.\(owner)"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        var changed = false
        pendingDomainCommands.removeAll { command in
            guard command.owner == owner, command.blocked == true, Self.trainingCommandTypes.contains(command.type) else { return false }
            changed = true; return true
        }
        for index in pendingDomainCommands.indices where pendingDomainCommands[index].owner == owner && pendingDomainCommands[index].blocked == true {
            pendingDomainCommands[index].blocked = nil; pendingDomainCommands[index].attempts = 0
            pendingDomainCommands[index].nextAttemptAt = nil; changed = true
        }
        if changed { persistDomainCommands() }
    }

    /// 退避节奏：10 秒 → 45 秒 → 3 分钟 → 10 分钟。
    private func domainRetryDelay(attempts: Int) -> TimeInterval {
        switch attempts {
        case ..<2: return 10
        case 2: return 45
        case 3: return 180
        default: return 600
        }
    }

    /// 给「还没到点」的命令排一次唤醒。已到点的由正常同步路径当场处理，
    /// 这里不重复排期，否则会和 syncNow 的 needsAnotherSync 叠成每 1.2 秒一次的空转。
    private func armDomainRetryTimer() {
        domainRetryTask?.cancel(); domainRetryTask = nil
        guard let owner = activeAccountID else { return }
        let now = Date()
        let upcoming = pendingDomainCommands
            .filter { $0.owner == owner && $0.blocked != true }
            .compactMap(\.nextAttemptAt)
            .filter { $0 > now }
        guard let due = upcoming.min() else { return }
        let delay = max(1, due.timeIntervalSince(now))
        domainRetryTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.scheduleCloudSync()
        }
    }

    /// 同步读取前冲刷：先让服务端应用命令（revision+1），随后的权威读取把结果合并回本机。
    private func flushDomainCommands(ticket: UUID, userID: Int) async {
        migrateBlockedDomainCommands178(owner: userID)
        guard !pendingDomainCommands.isEmpty,
              let account = accountService, account.user?.id == userID, !account.isPreviewAccount else { return }
        // 退避未到点的先跳过，避免每轮同步都把同一个命令再打一次。
        defer { armDomainRetryTimer() }
        let now = Date()
        let ids = pendingDomainCommands.filter {
            $0.owner == userID && $0.blocked != true && ($0.nextAttemptAt ?? .distantPast) <= now
        }.map(\.commandID)
        commandLoop: for id in ids {
            if Task.isCancelled { return }
            guard let command = pendingDomainCommands.first(where: { $0.commandID == id && $0.owner == userID }) else { continue }
            let outcome = await DomainCommands.send(commandID: command.commandID, type: command.type, payload: command.payload, owner: userID, account: account)
            do { try checkContext(ticket, userID) } catch { return }
            guard let index = pendingDomainCommands.firstIndex(where: { $0.commandID == id }) else { continue }
            switch outcome.kind {
            case .confirmed:
                if command.type == DomainCommandType.sessionFinish, let session = command.payload["session_id"]?.string { confirmedFinishSessions.insert(session) }
                if let resume = outcome.resumeSessionID, let date = outcome.resumeDate, command.type == DomainCommandType.sessionStart {
                    // 静默恢复进行中的训练，不再弹「已同步」横幅。
                    if let resumed = UUID(uuidString: resume), let key = ClubDates.date(fromKey: date), var day = state.days[date] {
                        day.activeWorkoutSessionID = resumed
                        WorkoutSessions.restoreActiveFields(&day)
                        state.days[date] = day
                        _ = persist(changedDates: [ClubDates.key(key)])
                    }
                }
                pendingDomainCommands.remove(at: index)
            case .conflict(let reason):
                // BUILD178：训练类命令（开始/结束/记组/勘误）的数据本身已在本机当天记录里，会随分批同步上传。
                // 服务端因「已确认完成」「会话已变化」等拒绝时，不再保留这条命令卡住同步，直接交给同步路径。
                if Self.trainingCommandTypes.contains(command.type) {
                    pendingDomainCommands.remove(at: index)
                    if let date = command.payload["date"]?.string { _ = persist(changedDates: [date]) }
                    persistDomainCommands()
                    continue
                }
                pendingDomainCommands[index].lastError = reason
                let nextAttempt = pendingDomainCommands[index].attempts + 1
                if outcome.conflictRetryable, nextAttempt < Self.domainCommandMaxAttempts {
                    // 409 与「状态未确认」多半是本地版本落后于云端：立即停发本轮剩余命令，
                    // 并把同批未退避命令一并短暂顺延，让紧随其后的分批同步直接拉齐云端版本并由 settleDomainCommands 一次清空。
                    let backoffUntil = Date().addingTimeInterval(domainRetryDelay(attempts: nextAttempt))
                    pendingDomainCommands[index].attempts = nextAttempt
                    pendingDomainCommands[index].blocked = nil
                    pendingDomainCommands[index].nextAttemptAt = backoffUntil
                    for otherIndex in pendingDomainCommands.indices where pendingDomainCommands[otherIndex].owner == userID && pendingDomainCommands[otherIndex].blocked != true {
                        if (pendingDomainCommands[otherIndex].nextAttemptAt ?? .distantPast) <= now {
                            pendingDomainCommands[otherIndex].nextAttemptAt = backoffUntil
                        }
                    }
                    persistDomainCommands()
                    break commandLoop
                } else {
                    // 请求本身被拒（400/403/422/426）或重放次数用完，才交回给人处理。
                    pendingDomainCommands[index].blocked = true
                    pendingDomainCommands[index].nextAttemptAt = nil
                    message = "这笔改动没能同步，已列在待同步里。"
                }
            case .deferred:
                pendingDomainCommands[index].attempts += 1
                pendingDomainCommands[index].lastError = "网络结果未确认，重试沿用原编号。"
                if pendingDomainCommands[index].attempts >= 6 {
                    pendingDomainCommands[index].blocked = true
                    pendingDomainCommands[index].nextAttemptAt = nil
                    message = "这笔改动等不到网络确认，已列在待同步里。"
                } else {
                    pendingDomainCommands[index].nextAttemptAt = Date().addingTimeInterval(domainRetryDelay(attempts: pendingDomainCommands[index].attempts))
                }
            }
            persistDomainCommands()
        }
    }
    private static let blockedCommandConflictNotice = "有改动没能单独提交，已随记录一起同步；可在「云端照片与同步 → 待同步项目」核对。"

    /// BUILD178：云端已接收与本机一致的整份记录后调用。命令的效果都已写在当天记录里并随分批同步上传，
    /// 继续排队只会让状态一直停在「等待同步」，或在服务端已接受新记录后被判冲突。
    private func settleDomainCommands(owner: Int) {
        if conflictNotice == Self.blockedCommandConflictNotice {
            conflictNotice = nil
        }
        let before = pendingDomainCommands.count
        pendingDomainCommands.removeAll { $0.owner == owner }
        guard pendingDomainCommands.count != before else { return }
        persistDomainCommands()
        armDomainRetryTimer()
    }
    func retryDomainCommand(_ id: String) {
        guard let i = pendingDomainCommands.firstIndex(where: { $0.commandID == id && $0.owner == activeAccountID }) else { return }
        pendingDomainCommands[i].blocked = false; pendingDomainCommands[i].attempts = 0; pendingDomainCommands[i].lastError = nil
        pendingDomainCommands[i].nextAttemptAt = nil
        persistDomainCommands(); scheduleCloudSync()
    }
    func useCloudDomainDay(_ id: String) async {
        guard let command = pendingDomainCommands.first(where: { $0.commandID == id }), let date = command.payload["date"]?.string,
              let owner = activeAccountID, let account = accountService, command.owner == owner else { return }
        let ticket = generation
        let before = try? JSONEncoder().encode(state.days[date])
        do {
            let response = try await CloudPartitionClient.read(account: account, userID: owner, knownRevision: nil, cache: cloudPartitionCache)
            try checkContext(ticket, owner)
            guard response.statusCode == 200, let remote = response.envelope?.state else { throw CloudSyncError.message("尚未取得权威内容。") }
            guard before == (try? JSONEncoder().encode(state.days[date])) else { throw CloudSyncError.message("读取期间本机内容有变化，请重新核对。") }
            let backup = fileURL.appendingPathExtension("domain-conflict-" + UUID().uuidString)
            try JSONEncoder().encode(state).write(to: backup, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            let previous = state
            state.days[date] = remote.savedState().days[date]
            if let diet = DietDay218.merged([previous.days[date]?.diet218, state.days[date]?.diet218], key: date) {
                state.days[date, default: DayLog()].diet218 = diet
            }
            guard persist(changedDates: [date]) else { state = previous; return }
            pendingDomainCommands.removeAll { $0.owner == owner && $0.payload["date"]?.string == date }
            persistDomainCommands(); message = "已采用云端记录，本机冲突内容保留在恢复备份中。"; scheduleCloudSync()
        } catch { message = AppErrorText.message(error) }
    }

    /// 开始训练入队（显式开始或首个完成组自动开始均走此路径）。
    private func enqueueTrainingStartIfNeeded(for date: Date) {
        guard domainTrainingCommandsEnabled, let owner = activeAccountID,
              let account = accountService, account.user?.id == owner, !account.isPreviewAccount else { return }
        let day = log(for: date)
        guard let session = day.activeWorkoutSessionID else { return }
        let dateKey = ClubDates.key(date)
        let sessionKey = session.uuidString.lowercased()
        let intent = "training/start/\(dateKey)/\(sessionKey)"
        guard !pendingDomainCommands.contains(where: { $0.intent == intent }) else { return }
        let identity = DomainCommands.identity(owner: owner, intent: intent)
        enqueueDomainCommand(PendingDomainCommand(commandID: identity.command, type: DomainCommandType.sessionStart,
            payload: DomainCommands.startPayload(date: dateKey, sessionID: session, day: day),
            intent: intent, owner: owner, attempts: 0, createdAt: Date()))
    }

    /// 结束训练入队。已由命令确认过的会话不再重复入队（事后修正沿用旧同步路径及其保护）。
    private func enqueueTrainingFinishIfNeeded(for date: Date, now: Date) {
        guard domainTrainingCommandsEnabled, let owner = activeAccountID,
              let account = accountService, account.user?.id == owner, !account.isPreviewAccount else { return }
        let day = log(for: date)
        guard let session = day.activeWorkoutSessionID else { return }
        let sessionKey = session.uuidString.lowercased()
        guard !confirmedFinishSessions.contains(sessionKey) else { return }
        let dateKey = ClubDates.key(date)
        let intent = "training/finish/\(dateKey)/\(sessionKey)"
        guard !pendingDomainCommands.contains(where: { $0.intent == intent }) else { return }
        let identity = DomainCommands.identity(owner: owner, intent: intent)
        enqueueDomainCommand(PendingDomainCommand(commandID: identity.command, type: DomainCommandType.sessionFinish,
            payload: DomainCommands.finishPayload(date: dateKey, day: day, sessionID: session, savedAt: now),
            intent: intent, owner: owner, attempts: 0, createdAt: Date()))
    }

    private func enqueueMealRecordIfNeeded(_ meal: Meal, date: Date) {
        guard domainDirectRecordsEnabled, let owner = activeAccountID, accountService?.isPreviewAccount == false else { return }
        let intent = "meal/create/" + meal.id.uuidString.lowercased()
        let identity = DomainCommands.identity(owner: owner, intent: intent)
        var item: [String: JSONValue] = [
            "entry_id": .string(meal.id.uuidString.lowercased()),
            "name": .string(meal.name),
            "category": .string(meal.category),
            "calories": .number(meal.calories),
            "protein": .number(meal.protein),
            "carbs": .number(meal.carbs),
            "fat": .number(meal.fat),
            "estimated": .bool(meal.estimated ?? false),
            "nutritionKnown": .bool(meal.hasNutrition)
        ]
        if let source = meal.sourceAIJobID { item["sourceAIJobID"] = .string(source) }
        if let portion = meal.portion, !portion.isEmpty { item["portion"] = .string(portion) }
        if let confidence = meal.recognitionConfidence { item["confidence"] = .number(confidence) }
        if let requiresReview = meal.requiresReview { item["requiresReview"] = .bool(requiresReview) }
        if let sources = meal.nutritionSources, !sources.isEmpty { item["nutritionSources"] = .array(sources.map { .string($0) }) }
        if let notes = meal.estimateNotes, !notes.isEmpty { item["estimateNotes"] = .array(notes.map { .string($0) }) }
        if let fraction = meal.consumedFraction { item["consumedFraction"] = .number(fraction) }
        if let loggedAt = meal.loggedAt { item["loggedAt"] = .number(loggedAt.timeIntervalSinceReferenceDate) }
        if let eatenAt = meal.eatenAt218 { item["eatenAt218"] = .number(eatenAt.timeIntervalSinceReferenceDate) }
        if let eatenMin = meal.eatenMinute218 { item["eatenMinute218"] = .number(Double(eatenMin)) }
        if let photo = meal.photoFilename, !photo.isEmpty { item["photoFilename"] = .string(photo) }
        if let remote = meal.photoRemoteID, !remote.isEmpty { item["photoRemoteID"] = .string(remote) }
        if let components = meal.components, !components.isEmpty, let encoded = try? JSONValue.encode(components) {
            item["components"] = encoded
        }
        enqueueDomainCommand(PendingDomainCommand(commandID: identity.command, type: DomainCommandType.mealCreateDirect, payload: ["date": .string(ClubDates.key(date)), "meals": .array([.object(item)]), "idempotency_key": .string(identity.key)], intent: intent, owner: owner, attempts: 0, createdAt: Date()))
    }
    private func enqueueSetRecord(_ set: TrainingSet, exerciseID: UUID, date: Date, original: TrainingSet, correcting: Bool) {
        guard domainTrainingCommandsEnabled, let owner = activeAccountID, accountService?.isPreviewAccount == false, let session = log(for: date).activeWorkoutSessionID else { return }
        let intent = "training/set/" + UUID().uuidString.lowercased()
        let identity = DomainCommands.identity(owner: owner, intent: intent)
        var payload: [String: JSONValue] = ["date": .string(ClubDates.key(date)), "session_id": .string(session.uuidString.lowercased()), "exercise_id": .string(exerciseID.uuidString.lowercased()), "set_id": .string(set.id.uuidString.lowercased()), "weight": .number(set.weight), "reps": .number(Double(set.reps)), "completed": .bool(set.completed), "expected_set": (try? JSONValue.encode(original)) ?? .null]
        if let duration = set.durationSeconds { payload["duration_seconds"] = .number(Double(duration)) }
        enqueueDomainCommand(PendingDomainCommand(commandID: identity.command, type: correcting ? DomainCommandType.correctSet : DomainCommandType.logSet, payload: payload, intent: intent, owner: owner, attempts: 0, createdAt: Date()))
    }

    /// 手动体重直记录入队（低风险直执行；服务端按 idempotency_key 幂等）。
    private func enqueueBodyWeightRecordIfNeeded(for date: Date, kilograms: Double?,
                                                 bodyFatPercentage: Double?, waistCircumferenceCM: Double?, now: Date, measurementID: UUID) {
        guard domainDirectRecordsEnabled, let owner = activeAccountID, let kilograms,
              let account = accountService, account.user?.id == owner, !account.isPreviewAccount else { return }
        let dateKey = ClubDates.key(date)
        let intent = "body/weight/\(dateKey)/\(UUID().uuidString.lowercased())"
        let identity = DomainCommands.identity(owner: owner, intent: intent)
        var payload = DomainCommands.bodyWeightPayload(date: dateKey, kilograms: kilograms, bodyFatPercentage: bodyFatPercentage, waistCircumferenceCM: waistCircumferenceCM, recordedAt: now)
        payload["idempotency_key"] = .string(identity.key)
        payload["measurement_id"] = .string(measurementID.uuidString.lowercased())
        enqueueDomainCommand(PendingDomainCommand(commandID: identity.command, type: DomainCommandType.bodyWeightCreateDirect,
            payload: payload,
            intent: intent, owner: owner, attempts: 0, createdAt: Date()))
    }
}

#if canImport(ActivityKit)
import ActivityKit

@available(iOS 16.1, *)
private extension Activity where Attributes == TrainingActivityAttributes {
    func bojiUpdate(_ value: TrainingActivityAttributes.ContentState, staleDate: Date?) async {
        if #available(iOS 16.2, *) { await update(.init(state: value, staleDate: staleDate)) }
        else { await update(using: value) }
    }

    func bojiFinish() async {
        if #available(iOS 16.2, *) { await end(nil, dismissalPolicy: .immediate) }
        else { await end(using: nil, dismissalPolicy: .immediate) }
    }
}

@MainActor
final class TrainingActivityService {
    static let shared = TrainingActivityService()
    // 16.0 没有 ActivityKit，不能在常驻单例上直接存储新系统的类型。
    private var storedActivity: Any?
    @available(iOS 16.1, *)
    private var activity: Activity<TrainingActivityAttributes>? {
        get { storedActivity as? Activity<TrainingActivityAttributes> }
        set { storedActivity = newValue }
    }
    private var accountID: Int?
    /// BUILD185 #12：跑步 / 室内有氧进行中时由它们独占实时活动。
    /// 原来跑步和力量共用一个 Activity：跑步中只要训练页同步一次力量快照，锁屏就变回「x/y 组」；
    /// 力量快照为空时还会直接 end()，把跑步的实时活动关掉。室内有氧根本没有自己的显示。
    private(set) var exclusiveMode: TrainingActivityAttributes.ContentState.Mode?
    /// 休息进度环：记下这一段休息从什么时候开始（+30 秒不重置起点）。
    private var restStartedAt: Date?
    private var lastRestEnd: Date?
    static let released = Notification.Name("bojiLiveActivityReleased")

    /// BUILD199：后台被手表拉起、界面还没激活账号时，按这一场训练所属账号先接上实时活动（界面随后用同一账号激活时不会重复处理）。
    func prepareHeadless(ownerID: Int?) {
        guard accountID == nil, let ownerID else { return }
        activate(ownerID)
    }

    /// BUILD199：现在有没有一个正在显示的训练实时活动（本地开的，或服务器 push-to-start 代开的）。
    var hasLiveActivity: Bool {
        guard #available(iOS 16.1, *) else { return false }
        adoptExisting()
        return activity != nil
    }

    func activate(_ id: Int?) {
        guard accountID != id || id == nil else { return }
        accountID = id
        exclusiveMode = nil
        guard #available(iOS 16.1, *) else { return }
        let all = Activity<TrainingActivityAttributes>.activities
        activity = all.first { $0.attributes.accountID == id && id != nil && Calendar.current.isDateInToday($0.attributes.startedAt) }
        let retainedID = activity?.id
        Task { for item in all where item.id != retainedID { await item.bojiFinish() } }
    }

    @available(iOS 16.1, *)
    private func adoptExisting() {
        if activity == nil {
            activity = Activity<TrainingActivityAttributes>.activities.first { $0.attributes.accountID == accountID && Calendar.current.isDateInToday($0.attributes.startedAt) }
        }
    }

    @available(iOS 16.1, *)
    private func push(_ state: TrainingActivityAttributes.ContentState, workoutName: String, startedAt: Date, dateKey: String?) {
        adoptExisting()
        if let activity {
            // staleDate 一律为 nil：原来设成休息结束时间，系统到点把整个活动标成过期（变灰），直到下一次更新。
            Task { await activity.bojiUpdate(state, staleDate: nil) }
        } else {
            do {
                let attributes = TrainingActivityAttributes(workoutName: workoutName, startedAt: startedAt, accountID: accountID, dateKey: dateKey)
                if #available(iOS 16.2, *) {
                    activity = try Activity.request(attributes: attributes, content: .init(state: state, staleDate: nil), pushType: nil)
                } else {
                    activity = try Activity.request(attributes: attributes, contentState: state, pushType: nil)
                }
            } catch { NSLog("Training Live Activity failed: %@", AppErrorText.message(error)) }
        }
    }

    private func restStart(for end: Date?) -> Date? {
        guard let end, end > Date() else { restStartedAt = nil; lastRestEnd = nil; return nil }
        if restStartedAt == nil || lastRestEnd == nil || (lastRestEnd ?? .distantPast) <= Date() {
            restStartedAt = Date()
        }
        lastRestEnd = end
        return restStartedAt
    }

    func start(workoutName: String, totalSets: Int, completedSets: Int = 0,
               startedAt: Date = .now, dateKey: String? = nil) {
        guard #available(iOS 16.1, *) else { return }
        guard accountID != nil, exclusiveMode == nil, ActivityAuthorizationInfo().areActivitiesEnabled, totalSets > 0 else { return }
        adoptExisting()
        guard activity == nil else { return }
        var state = TrainingActivityAttributes.ContentState(workoutName: workoutName, completedSets: completedSets, totalSets: totalSets, remainingSeconds: 0, restSeconds: 0, restEndsAt: nil, elapsedSeconds: 0, updatedAt: Date())
        state.mode = TrainingActivityAttributes.ContentState.Mode.strength.rawValue
        push(state, workoutName: workoutName, startedAt: startedAt, dateKey: dateKey)
    }

    func update(workoutName: String, completedSets: Int, totalSets: Int, restEnd: Date?,
                currentExerciseName: String? = nil, currentSetNumber: Int? = nil,
                isPaused: Bool = false, elapsed: TimeInterval = 0,
                restPausedRemaining: TimeInterval? = nil, currentSetKey: String? = nil, currentTargetText: String? = nil,
                nextRestSeconds: Int? = nil) {
        guard #available(iOS 16.1, *) else { return }
        guard exclusiveMode == nil, let activity else { return }
        let liveRestEnd = restPausedRemaining == nil ? restEnd : nil
        var state = TrainingActivityAttributes.ContentState(
            workoutName: workoutName, completedSets: completedSets, totalSets: totalSets,
            remainingSeconds: max(0, Int(elapsed)), restSeconds: restPausedRemaining.map { max(0, Int($0)) } ?? max(0, Int((restEnd ?? .distantPast).timeIntervalSinceNow)),
            restEndsAt: liveRestEnd,
            currentExerciseName: currentExerciseName, currentSetNumber: currentSetNumber,
            isPaused: isPaused, pausedElapsedSeconds: isPaused ? max(0, Int(elapsed)) : nil,
            restPausedRemaining: restPausedRemaining.map { max(0, Int($0)) },
            elapsedSeconds: max(0, Int(elapsed)), updatedAt: Date(),
            currentSetKey: currentSetKey, currentTargetText: currentTargetText,
            nextRestSeconds: nextRestSeconds)
        state.mode = TrainingActivityAttributes.ContentState.Mode.strength.rawValue
        state.restStartedAt = restStart(for: liveRestEnd)
        // 休息倒计时存在时以 restEnd 作为 staleDate：App 锁屏挂起时系统到点自动翻转 context.isStale 并重绘，
        // 锁屏卡片与灵动岛立刻从「休息 0:00」切回「休息结束 + 下一组完成按钮」。
        let staleAt = liveRestEnd.flatMap { $0 > Date() ? $0 : nil }
        Task { await activity.bojiUpdate(state, staleDate: staleAt) }
    }

    /// 由持久化快照驱动；任何入口开始的训练都能同步到同一 Activity。
    func sync(snapshot: ActiveWorkoutSnapshot?, restPausedRemaining: TimeInterval? = nil, nextRestSeconds: Int? = nil) {
        // 跑步 / 有氧进行中：力量快照不覆盖、也不关闭它们的实时活动。
        guard exclusiveMode == nil else { return }
        // BUILD199：手表上发起的有氧 / 跑步这一场由手表独占实时活动（App 重启后 exclusiveMode 还没恢复时也一样）。
        if let snapshot, WatchLiveWorkoutCoordinator.shared.claimsExclusiveActivity(sessionID: snapshot.sessionID) { return }
        guard let snapshot, snapshot.totalSets > 0 else { end(); return }
        start(workoutName: snapshot.workoutName, totalSets: snapshot.totalSets,
              completedSets: snapshot.completedSets,
              startedAt: snapshot.startedAt, dateKey: snapshot.dateKey)
        update(workoutName: snapshot.workoutName, completedSets: snapshot.completedSets,
               totalSets: snapshot.totalSets, restEnd: snapshot.restEndsAt,
               currentExerciseName: snapshot.currentExerciseName,
               currentSetNumber: snapshot.currentSetNumber,
               isPaused: snapshot.isPaused, elapsed: snapshot.elapsed,
               restPausedRemaining: restPausedRemaining,
               currentSetKey: snapshot.currentSetKey, currentTargetText: snapshot.currentTargetText,
               nextRestSeconds: nextRestSeconds)
    }

    func syncRunning(workoutName: String, startedAt: Date, dateKey: String, elapsedSeconds: Int, distanceKM: Double, paceLabel: String, heartRateBPM: Int, isPaused: Bool, autoPaused: Bool) {
        guard #available(iOS 16.1, *) else { return }
        guard accountID != nil, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        exclusiveMode = .run
        var state = TrainingActivityAttributes.ContentState(
            workoutName: workoutName, completedSets: 0, totalSets: 1,
            remainingSeconds: max(0, elapsedSeconds), restSeconds: 0, restEndsAt: nil,
            currentExerciseName: workoutName, currentSetNumber: nil,
            isPaused: isPaused, pausedElapsedSeconds: isPaused ? max(0, elapsedSeconds) : nil,
            restPausedRemaining: nil, elapsedSeconds: max(0, elapsedSeconds), updatedAt: Date(),
            isRunningMode: true, runDistanceKM: distanceKM, runPaceLabel: paceLabel,
            runHeartRate: heartRateBPM > 0 ? heartRateBPM : nil, runAutoPaused: autoPaused)
        state.mode = TrainingActivityAttributes.ContentState.Mode.run.rawValue
        push(state, workoutName: workoutName, startedAt: startedAt, dateKey: dateKey)
    }

    /// BUILD185 #12：室内有氧（跑步机、椭圆机……）自己的实时活动：器械名 + 时长 + 心率 + 千卡。
    func syncCardio(machine: String, startedAt: Date, dateKey: String, elapsedSeconds: Int,
                    distanceKM: Double?, calories: Int, heartRateBPM: Int?, isPaused: Bool) {
        guard #available(iOS 16.1, *) else { return }
        guard accountID != nil, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        exclusiveMode = .cardio
        var state = TrainingActivityAttributes.ContentState(
            workoutName: machine, completedSets: 0, totalSets: 1,
            remainingSeconds: max(0, elapsedSeconds), restSeconds: 0, restEndsAt: nil,
            currentExerciseName: machine, currentSetNumber: nil,
            isPaused: isPaused, pausedElapsedSeconds: isPaused ? max(0, elapsedSeconds) : nil,
            restPausedRemaining: nil, elapsedSeconds: max(0, elapsedSeconds), updatedAt: Date())
        state.mode = TrainingActivityAttributes.ContentState.Mode.cardio.rawValue
        state.cardioMachine = machine
        state.cardioCalories = max(0, calories)
        state.cardioHeartRate = (heartRateBPM ?? 0) > 30 ? heartRateBPM : nil
        state.cardioDistanceKM = (distanceKM ?? 0) > 0.01 ? distanceKM : nil
        push(state, workoutName: machine, startedAt: startedAt, dateKey: dateKey)
    }

    // MARK: BUILD199：push-to-start 用的属性与内容（和本地开实时活动完全同一份结构）

    func cardioState(machine: String, elapsedSeconds: Int, distanceKM: Double?, calories: Int,
                     heartRateBPM: Int?, isPaused: Bool) -> TrainingActivityAttributes.ContentState {
        var state = TrainingActivityAttributes.ContentState(
            workoutName: machine, completedSets: 0, totalSets: 1,
            remainingSeconds: max(0, elapsedSeconds), restSeconds: 0, restEndsAt: nil,
            currentExerciseName: machine, currentSetNumber: nil,
            isPaused: isPaused, pausedElapsedSeconds: isPaused ? max(0, elapsedSeconds) : nil,
            restPausedRemaining: nil, elapsedSeconds: max(0, elapsedSeconds), updatedAt: Date())
        state.mode = TrainingActivityAttributes.ContentState.Mode.cardio.rawValue
        state.cardioMachine = machine
        state.cardioCalories = max(0, calories)
        state.cardioHeartRate = (heartRateBPM ?? 0) > 30 ? heartRateBPM : nil
        state.cardioDistanceKM = (distanceKM ?? 0) > 0.01 ? distanceKM : nil
        return state
    }

    func runningState(workoutName: String, elapsedSeconds: Int, distanceKM: Double, paceLabel: String,
                      heartRateBPM: Int, isPaused: Bool) -> TrainingActivityAttributes.ContentState {
        var state = TrainingActivityAttributes.ContentState(
            workoutName: workoutName, completedSets: 0, totalSets: 1,
            remainingSeconds: max(0, elapsedSeconds), restSeconds: 0, restEndsAt: nil,
            currentExerciseName: workoutName, currentSetNumber: nil,
            isPaused: isPaused, pausedElapsedSeconds: isPaused ? max(0, elapsedSeconds) : nil,
            restPausedRemaining: nil, elapsedSeconds: max(0, elapsedSeconds), updatedAt: Date(),
            isRunningMode: true, runDistanceKM: distanceKM, runPaceLabel: paceLabel,
            runHeartRate: heartRateBPM > 0 ? heartRateBPM : nil, runAutoPaused: false)
        state.mode = TrainingActivityAttributes.ContentState.Mode.run.rawValue
        return state
    }

    func strengthStartState(workoutName: String, totalSets: Int, completedSets: Int) -> TrainingActivityAttributes.ContentState {
        var state = TrainingActivityAttributes.ContentState(workoutName: workoutName, completedSets: completedSets, totalSets: totalSets, remainingSeconds: 0, restSeconds: 0, restEndsAt: nil, elapsedSeconds: 0, updatedAt: Date())
        state.mode = TrainingActivityAttributes.ContentState.Mode.strength.rawValue
        return state
    }

    /// 服务器原样放进 APNs 负载的 attributes 与 content-state（默认 JSONEncoder，与 ActivityKit 解码一致）。
    func remoteStartPayload(workoutName: String, startedAt: Date, dateKey: String?,
                            state: TrainingActivityAttributes.ContentState) -> (attributes: Data, contentState: Data)? {
        let attributes = TrainingActivityAttributes(workoutName: workoutName, startedAt: startedAt, accountID: accountID, dateKey: dateKey)
        guard let encodedAttributes = try? JSONEncoder().encode(attributes),
              let encodedState = try? JSONEncoder().encode(state) else { return nil }
        return (encodedAttributes, encodedState)
    }

    /// 跑步 / 有氧结束：交还实时活动。力量训练还在进行的话，外壳收到通知后重新同步力量快照。
    func endExclusive() {
        guard exclusiveMode != nil else { return }
        exclusiveMode = nil
        endAll()
        NotificationCenter.default.post(name: Self.released, object: nil)
    }

    /// 力量训练侧的结束。跑步 / 有氧独占期间忽略（不能把它们的实时活动关掉）。
    func end() {
        guard exclusiveMode == nil else { return }
        endAll()
    }

    private func endAll() {
        guard #available(iOS 16.1, *) else { return }
        let activities = Activity<TrainingActivityAttributes>.activities
        self.activity = nil
        restStartedAt = nil
        lastRestEnd = nil
        Task { for activity in activities { await activity.bojiFinish() } }
    }
}
#endif


extension AppStore {
    /// 计算某天当前组完成后的预计组间休息秒数（与训练记录页及 Apple Watch 同源，供锁屏/灵动岛实时活动与快捷完成使用）。
    func plannedRestSecondsForCurrentSet(on date: Date, exerciseID: UUID? = nil, liveHeartRateBPM: Int = 0) -> Int {
        let day = log(for: date).trainingLog
        let exercises = day.exercises.filter { !$0.sets.isEmpty }
        let targetExercise: Exercise? = {
            if let exerciseID, let ex = exercises.first(where: { $0.id == exerciseID }) { return ex }
            return exercises.first { $0.sets.contains { !$0.validCompletion } } ?? exercises.last
        }()
        guard let exercise = targetExercise, !exercise.isCardioExercise else { return 0 }
        let defaultRest = UserDefaults.standard.object(forKey: "training.rest.seconds") as? Int ?? 60
        let smartEnabled = UserDefaults.standard.object(forKey: "training.rest.smartEnabled") as? Bool ?? true
        let plannedRest = exercise.restSeconds ?? defaultRest
        guard plannedRest > 0 else { return 0 }
        if smartEnabled {
            let strengthList = exercises.filter { !$0.isCardioExercise }
            let nextEx: Exercise? = {
                guard let idx = strengthList.firstIndex(where: { $0.id == exercise.id }), idx + 1 < strengthList.count else { return nil }
                return strengthList[idx + 1]
            }()
            return smartRestDetail(
                for: exercise,
                plannedRest: plannedRest,
                nextExercise: nextEx,
                liveHeartRateBPM: liveHeartRateBPM,
                sessionCompletedSets: day.completedSets
            ).seconds
        }
        return plannedRest
    }

    func reportNutritionTarget(on date: Date) -> NutritionTarget? {
        let historical = log(for: date).nutritionTarget
        let current = state.nutritionTarget
        // v28: Historical day target takes precedence over current generalGuidanceOnly flag.
        if let historical {
            return historical.generalGuidanceOnly == true ? historical : applyCarbCycling(historical, on: date)
        }
        if current?.generalGuidanceOnly == true { return current }
        return current.map { applyCarbCycling($0, on: date) }
    }

    func nutritionTarget(on date: Date) -> NutritionTarget? {
        let target = log(for: date).nutritionTarget ?? state.nutritionTarget
        return target?.generalGuidanceOnly == true ? nil : target.map { applyCarbCycling($0, on: date) }
    }

    /// BUILD170：打开碳水轮换后，按这一天有没有力量训练决定 ±15% 碳水。
    private func applyCarbCycling(_ target: NutritionTarget, on date: Date) -> NutritionTarget {
        guard NutritionTarget.carbCyclingEnabled else { return target }
        let trainingDay = log(for: date).exercises.contains { !$0.isCardioExercise }
        return target.carbCycled(trainingDay: trainingDay)
    }

    @discardableResult
    func beginWorkout(on date: Date) -> Bool {
        let original = log(for: date)
        if let sessions = original.workoutSessions, !sessions.isEmpty, sessions.allSatisfy({ $0.cancelledAt != nil }) {
            guard addWorkoutSession(on: date, copyPlan: true) else { return false }
        }
        let day = log(for: date).trainingLog
        // BUILD170：计划里的有氧/跑步可以先单独做完；只要力量组还一组没做，就允许开训。
        let strengthCompleted = day.exercises.filter { !$0.isCardioExercise }.flatMap(\.sets).filter(\.validCompletion).count
        guard Calendar.current.isDateInToday(date), !day.exercises.isEmpty,
              day.workoutStartedAt == nil, strengthCompleted == 0, day.workoutSavedAt == nil else { return false }
        guard requireMemberWrite(.startWorkout, retry: { [weak self] in _ = self?.beginWorkout(on: date) }) else { return false }
        guard mutate(date, edit: { $0.workoutStartedAt = Date(); $0.workoutEndedAt = nil }) else { return false }
        enqueueTrainingStartIfNeeded(for: date)
        return true
    }

    @discardableResult
    func selectWorkoutSession(_ id: UUID, on date: Date) -> Bool {
        guard log(for: date).workoutSessions?.contains(where: { $0.id == id }) == true else { message = "这次训练已变化，请重新打开。"; return false }
        return mutate(date) { _ = WorkoutSessions.select(id, in: &$0) }
    }

    @discardableResult
    func setWorkoutTitle(_ rawTitle: String, on date: Date) -> Bool {
        let trimmed = String(rawTitle.trimmingCharacters(in: .whitespacesAndNewlines).prefix(24))
        let nextTitle: String? = trimmed.isEmpty ? nil : trimmed
        return mutate(date) { day in
            day.workoutTitle = nextTitle
            if var sessions = day.workoutSessions, !sessions.isEmpty {
                let targetID = day.activeWorkoutSessionID ?? sessions.first(where: { $0.cancelledAt == nil })?.id
                if let targetID, let idx = sessions.firstIndex(where: { $0.id == targetID }) {
                    sessions[idx].customTitle = nextTitle
                    day.workoutSessions = sessions
                }
            }
        }
    }

    @discardableResult
    func deleteWorkoutSession(_ id: UUID, on date: Date) -> Bool {
        let key = ClubDates.key(date)
        var probed = log(for: date)
        WorkoutSessions.initialize(&probed)
        guard probed.workoutSessions?.contains(where: { $0.id == id }) == true else {
            message = "这次训练已变化，请重新打开。"; return false
        }
        let snapshot = state.days[key] ?? DayLog()
        let deletedImportedHealthID = probed.workoutSessions?.first(where: { $0.id == id })?.importedHealthWorkoutID
        let exerciseIDs = probed.exercises.filter { $0.workoutSessionID == id }.map(\.id.uuidString)
        let runTrackIDs = probed.exercises.filter { $0.workoutSessionID == id }.flatMap(\.sets).compactMap(\.runTrackID)
        let removingActive = ActiveWorkoutRules.snapshot(state: state)?.sessionID == id
        let saved = mutate(date) { day in
            WorkoutSessions.initialize(&day)
            day.exercises.removeAll { $0.workoutSessionID == id }
            day.workoutSessions?.removeAll { $0.id == id }
            day.deletedWorkoutSessionIDs = Array(Set((day.deletedWorkoutSessionIDs ?? []) + [id.uuidString.lowercased()])).sorted()
            if day.exercises.isEmpty {
                day.planCycle = nil
                day.trainingClearedAt = Date()
            }
            self.state.deletedExerciseIDs = Array(Set((self.state.deletedExerciseIDs ?? []) + exerciseIDs)).sorted()
            if day.workoutSessions?.isEmpty != false {
                day.workoutSessions = []
                day.activeWorkoutSessionID = nil
                day.workoutStartedAt = nil
                day.workoutEndedAt = nil
                day.workoutSavedAt = nil
                day.linkedDeviceWorkoutID = nil
            } else if day.activeWorkoutSessionID == id {
                day.activeWorkoutSessionID = day.workoutSessions?.last(where: { $0.cancelledAt == nil })?.id ?? day.workoutSessions?.last?.id
                WorkoutSessions.restoreActiveFields(&day)
            }
        }
        guard saved else { return false }
        if let deletedImportedHealthID {
            BojiExternalWorkouts.markDismissedFromAutoImport(deletedImportedHealthID)
        }
        for tid in runTrackIDs { BojiRunTrackStore.shared.deleteRecord(id: tid) }
        if removingActive { TrainingActivityService.shared.end() }
        // BUILD188 #2：删除前已经二次确认过，不再提供撤销（原来的撤销胶囊压在卡片按钮上，容易误触）。
        trainingDeletionUndo = nil
        _ = snapshot
        return true
    }

    @discardableResult
    func deleteAllTraining(on date: Date) -> Bool {
        let key = ClubDates.key(date)
        var probed = log(for: date)
        WorkoutSessions.initialize(&probed)
        let snapshot = state.days[key] ?? DayLog()
        let deletedImportedHealthIDs = (probed.workoutSessions ?? []).compactMap(\.importedHealthWorkoutID)
        let exerciseIDs = probed.exercises.map(\.id.uuidString)
        let runTrackIDs = probed.exercises.flatMap(\.sets).compactMap(\.runTrackID)
        let sessionIDs = (probed.workoutSessions ?? []).map { $0.id.uuidString.lowercased() }
        let removingActive = ActiveWorkoutRules.snapshot(state: state)?.dateKey == key
        let saved = mutate(date) { day in
            WorkoutSessions.initialize(&day)
            let ids = day.exercises.map(\.id.uuidString)
            let sessions = (day.workoutSessions ?? []).map { $0.id.uuidString.lowercased() }
            self.state.deletedExerciseIDs = Array(Set((self.state.deletedExerciseIDs ?? []) + ids)).sorted()
            day.deletedWorkoutSessionIDs = Array(Set((day.deletedWorkoutSessionIDs ?? []) + sessions)).sorted()
            day.exercises = []
            day.workoutSessions = []
            day.activeWorkoutSessionID = nil
            day.workoutStartedAt = nil
            day.workoutEndedAt = nil
            day.workoutSavedAt = nil
            day.linkedDeviceWorkoutID = nil
            day.planCycle = nil
            day.trainingClearedAt = Date()
        }
        guard saved else { return false }
        for extID in deletedImportedHealthIDs {
            BojiExternalWorkouts.markDismissedFromAutoImport(extID)
        }
        for tid in runTrackIDs { BojiRunTrackStore.shared.deleteRecord(id: tid) }
        if removingActive { TrainingActivityService.shared.end() }
        // BUILD188 #2：删除前已经二次确认过，不再提供撤销。
        trainingDeletionUndo = nil
        _ = (snapshot, exerciseIDs, sessionIDs)
        return true
    }

    @discardableResult
    func undoLastTrainingDeletion(now: Date = Date()) -> Bool {
        guard let undo = trainingDeletionUndo, undo.expires > now else {
            trainingDeletionUndo = nil
            return false
        }
        let previous = state
        state.days[undo.key] = undo.day
        let remove = Set(undo.exerciseTombstones)
        let kept = (state.deletedExerciseIDs ?? []).filter { !remove.contains($0) }
        state.deletedExerciseIDs = kept.isEmpty ? nil : kept
        guard persist(changedDates: [undo.key]) else { state = previous; return false }
        trainingDeletionUndo = nil
        return true
    }

    func discardTrainingDeletionUndo() { trainingDeletionUndo = nil }

    @discardableResult
    func archiveAIJob(_ id: String) -> Bool {
        let previous = state
        state.deletedAIJobIDs = Array(Set((state.deletedAIJobIDs ?? []) + [id])).sorted()
        guard persist(changedDates: []) else { state = previous; return false }
        aiService?.pruneArchivedJobs(Set(state.deletedAIJobIDs ?? []))
        return true
    }

    @discardableResult
    func removeEmptyWorkoutSession(_ id: UUID, on date: Date) -> Bool {
        guard EmptyWorkoutSessionRules.canRemove(id, from: log(for: date)) else {
            message = "只有未开始、没有动作的空白场次可以删除；已有训练记录会保留。"; return false
        }
        return mutate(date) { day in
            WorkoutSessions.synchronize(&day)
            day.workoutSessions?.removeAll { $0.id == id }
            day.deletedWorkoutSessionIDs = Array(Set((day.deletedWorkoutSessionIDs ?? []) + [id.uuidString.lowercased()])).sorted()
            if day.activeWorkoutSessionID == id { day.activeWorkoutSessionID = day.workoutSessions?.last?.id }
            WorkoutSessions.restoreActiveFields(&day)
        }
    }

    @discardableResult
    func addWorkoutSession(on date: Date, copyPlan: Bool) -> Bool {
        let day = log(for: date)
        let allCancelled = day.workoutSessions?.isEmpty == false && day.workoutSessions!.allSatisfy { $0.cancelledAt != nil }
        var selected = day.trainingLog
        if allCancelled, let last = day.workoutSessions?.last { selected.exercises = day.exercises.filter { $0.workoutSessionID == last.id } }
        guard !ClubDates.isFuture(date), (day.workoutSessions?.count ?? 1) < 8 else { message = "已达到当天的新建上限，已有训练会保留；未来日期请先安排计划。"; return false }
        let isActiveInProgress = !allCancelled
            && selected.workoutStartedAt != nil
            && selected.workoutEndedAt == nil
            && selected.workoutSavedAt == nil
            && !selected.exercises.isEmpty
        guard !isActiveInProgress else { message = "当前有一场训练正在进行中，请先结束并确认，再新建下一次训练。"; return false }
        guard allCancelled || selected.completedSets == 0 || selected.workoutSavedAt != nil else { message = "请先确认当前训练记录，再新建下一次训练。"; return false }
        guard day.exercises.count + (copyPlan ? selected.exercises.count : 0) <= 30 else { message = "一天最多保留 30 个动作，请选择空白训练后按需添加。"; return false }
        guard requireMemberWrite(.addWorkout, retry: { [weak self] in _ = self?.addWorkoutSession(on: date, copyPlan: copyPlan) }) else { return false }
        return mutate(date) { day in
            WorkoutSessions.initialize(&day); WorkoutSessions.synchronize(&day)
            let id = UUID()
            day.workoutSessions?.append(WorkoutSession(id: id))
            day.activeWorkoutSessionID = id
            day.trainingClearedAt = nil
            day.workoutStartedAt = nil; day.workoutEndedAt = nil; day.workoutSavedAt = nil; day.linkedDeviceWorkoutID = nil
            if copyPlan && !selected.exercises.isEmpty {
                day.exercises += selected.exercises.map { exercise in
                    var copy = exercise; copy.id = UUID(); copy.workoutSessionID = id; copy.deletedSetIDs = nil
                    copy.sets = exercise.sets.map { set in var result = set; result.id = UUID(); result.completed = false; result.actualEntered = false; return result }
                    return copy
                }
            }
        }
    }

    @discardableResult
    func replaceExercise(_ original: Exercise, with item: LibraryExercise, on date: Date) -> Bool {
        let current = log(for: date)
        guard let existing = current.trainingLog.exercises.first(where: { $0.id == original.id }),
              (try? CloudMerge.same(existing, original)) == true else { message = WorkoutEditError.changed.localizedDescription; return false }
        guard item.customID == nil || existing.customExerciseID != item.customID else { message = "请选择另一个动作。"; return false }
        guard existing.libraryID != item.id else { message = "请选择另一个动作。"; return false }
        let replacement: Exercise
        if let id = item.customID {
            guard let definition = customExercises.first(where: { $0.id == id }) else { message = "这个个人动作已删除，请重新选择。"; return false }
            replacement = definition.exercise()
        } else {
        replacement = Exercise(name: String(item.displayName.prefix(100)), muscle: item.muscleLabel,
                                   libraryID: item.id, equipment: item.equipmentLabel, imageURL: item.imageURL,
                                   gifURL: item.gifURL, libraryQuery: item.name)
        }
        do {
            let updated = try WorkoutEditing.replacing(original, with: replacement, in: current)
            let previous = state
            if !original.sets.contains(where: \.validCompletion) {
                state.deletedExerciseIDs = Array(Set((state.deletedExerciseIDs ?? []) + [original.id.uuidString])).sorted()
            }
            state.days[ClubDates.key(date)] = updated
            if persist(changedDates: [ClubDates.key(date)]) { return true }
            state = previous; return false
        } catch { message = error.localizedDescription; return false }
    }

    @discardableResult
    func linkDeviceWorkout(_ id: String?, on date: Date) -> Bool {
        let day = log(for: date)
        if let id {
            guard day.workoutSessions?.contains(where: { $0.id != day.activeWorkoutSessionID && $0.linkedDeviceWorkoutID == id }) != true else { message = "这条设备记录已关联当天另一次训练，请先取消原关联。"; return false }
            guard day.trainingLog.completedSets > 0, day.health?.workouts.contains(where: { $0.id == id }) == true else {
                message = "请先确认分享该日健康汇总，并至少记录一组已完成训练。"; return false
            }
        }
        return mutate(date) { $0.linkedDeviceWorkoutID = id }
    }
}


extension AppStore {
    @discardableResult
    func applyProfilePlan(_ result: AIResult, jobID: String, start: Date, expectedDays: [String: DayLog]? = nil) -> Bool {
        if hasAppliedAIJob(jobID) { return true }
        let startDay = ClubDates.calendar.startOfDay(for: start)
        guard startDay > ClubDates.calendar.startOfDay(for: Date()),
              result.kind == "plan", let sessions = result.sessions, !sessions.isEmpty else {
            message = "更新计划必须从未来日期开始，请重新选择起始日。"; return false
        }
        let dates = (0..<7).compactMap { ClubDates.calendar.date(byAdding: .day, value: $0, to: startDay) }.map(ClubDates.key)
        let window = Set(dates)
        if let expectedDays {
            guard dates.allSatisfy({ key in
                guard let expected = expectedDays[key] else { return false }
                return PlanAdoptionRules.sameTraining(state.days[key] ?? DayLog(), expected)
            }) else { message = "安排在预览后发生了变化，请返回重新核对。原记录已保留。"; return false }
        }
        let expectedDates = Set(dates.filter { key in
            guard let date = ClubDates.date(fromKey: key) else { return false }
            let weekday = (ClubDates.calendar.component(.weekday, from: date) + 5) % 7 + 1
            return (state.profile.trainingDays ?? []).contains(weekday)
        })
        guard !expectedDates.isEmpty, Set(sessions.map(\.date)) == expectedDates,
              Set(sessions.map(\.date)).count == sessions.count,
              sessions.allSatisfy({ session in
                  guard let dayDate = ClubDates.date(fromKey: session.date) else { return false }
                  let weekday = (ClubDates.calendar.component(.weekday, from: dayDate) + 5) % 7 + 1
                  return window.contains(session.date) && (state.profile.trainingDays ?? []).contains(weekday) &&
                    !session.exercises.isEmpty && session.exercises.count <= 30 && session.exercises.allSatisfy { exercise in
                        !exercise.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !exercise.sets.isEmpty && exercise.sets.count <= 50 &&
                        exercise.sets.allSatisfy { set in
                            let weight = set.weight ?? 0
                            return weight.isFinite && (0...2000).contains(weight) &&
                                (set.durationSeconds.map { (1...RecordLimits.maximumSeconds).contains($0) } ?? (1...RecordLimits.maximumReps).contains(set.reps))
                        }
                    }
              }) else { message = "新方案的日期或训练组不完整，请重新生成。"; return false }
        let previous = state
        for key in dates {
            var day = state.days[key] ?? DayLog()
            guard !WorkoutEditing.isProtected(day) else { continue }
            state.deletedExerciseIDs = Array(Set((state.deletedExerciseIDs ?? []) + day.exercises.map { $0.id.uuidString })).sorted()
            day.exercises = []
            day.workoutSavedAt = nil; day.linkedDeviceWorkoutID = nil; day.workoutEndedAt = nil
            if let session = sessions.first(where: { $0.date == key }) {
                day.exercises = session.exercises.enumerated().map { i, exercise in
                    let prefix = "\(jobID)/\(key)/\(i)"
                    return Exercise(id: stableID(prefix), name: exercise.name, muscle: exercise.muscle,
                                    sets: exercise.sets.enumerated().map { j, set in
                                        TrainingSet(id: stableID("\(prefix)/\(j)"), weight: set.durationSeconds == nil ? (set.weight ?? 0) : 0,
                                                    reps: set.durationSeconds == nil ? set.reps : 0, durationSeconds: set.durationSeconds)
                                    }, libraryID: exercise.library_id, planID: jobID, libraryQuery: exercise.library_query, customExerciseID: exercise.custom_id, customUnit: exercise.custom_unit, restSeconds: exercise.rest_seconds)
                }
            }
            // Rest days still retain all meals, health observations and reviews.
            if day.workoutSessions?.isEmpty == false {
                WorkoutSessions.synchronize(&day)
            }
            state.days[key] = day
        }
        state.appliedAIJobs = (state.appliedAIJobs ?? []) + [jobID]
        let cycleDates = TrainingCycle.stamp(days: &state.days, start: startDay, plannedDates: sessions.map(\.date), sourceJobID: jobID)
        recordPlanHistory(operationID: jobID, result: result, start: startDay, previous: previous, scope: dates, source: "ai")
        if persist(changedDates: Array(Set(dates + cycleDates)).sorted()) { return true }
        state = previous; return false
    }
}

extension AppStore {
    @discardableResult
    func saveBodyWeight(_ kilograms: Double?, on date: Date, now: Date = Date()) -> Bool {
        saveBodyMeasurements(kilograms: kilograms, bodyFatPercentage: nil, waistCircumferenceCM: nil,
                             on: date, now: now)
    }
    /// F06：一次手动测量可同时记录体重、体脂率与腰围；来源固定为手动，
    /// 采样时间使用保存时间。清空全部字段时留下墓碑，不删除历史报告。
    @discardableResult
    func saveBodyMeasurements(kilograms: Double?, bodyFatPercentage: Double?, waistCircumferenceCM: Double?,
                              on date: Date, now: Date = Date(), measurementID: UUID? = nil, measuredAt: Date? = nil) -> Bool {
        guard ClubDates.calendar.startOfDay(for: date) <= ClubDates.calendar.startOfDay(for: now) else {
            message = "请选择今天或过去的日期。"; return false
        }
        // BUILD196 #1：体脂率下限从 0 收紧到 2——0% 没有生理意义。读取侧 BodyWeightEntry.fatValid
        // （DailyExperience.swift）仍保持 0...70 不变，避免把历史上已存在的 0% 记录判为无效而整条隐藏。
        guard kilograms.map({ $0.isFinite && (20...400).contains($0) }) ?? true,
              bodyFatPercentage.map({ $0.isFinite && (2...70).contains($0) }) ?? true,
              waistCircumferenceCM.map({ $0.isFinite && (30...300).contains($0) }) ?? true else {
            message = "体重范围 20–400 kg，体脂率 2–70%，腰围 30–300 cm；不确定的项目请留空。"; return false
        }
        guard requireMemberWrite(.logBody, retry: { [weak self] in
            _ = self?.saveBodyMeasurements(kilograms: kilograms, bodyFatPercentage: bodyFatPercentage, waistCircumferenceCM: waistCircumferenceCM, on: date, now: now, measurementID: measurementID, measuredAt: measuredAt)
        }) else { return false }
        let kg = kilograms.map { ($0 * 10).rounded() / 10 }
        let fat = bodyFatPercentage.map { ($0 * 10).rounded() / 10 }
        let waist = waistCircumferenceCM.map { ($0 * 10).rounded() / 10 }
        let savedMeasurementID = measurementID ?? UUID()
        var removedHadWeight = false
        let saved = mutate(date) { day in
            if day.bodyMeasurements == nil {
                day.bodyMeasurements = [day.bodyWeight].compactMap { $0 }.map { old in
                    var copy = old; copy.id = copy.id ?? BodyMeasurementIdentity.legacy(copy, date: ClubDates.key(date)); return copy
                }
            }
            if kg == nil && fat == nil && waist == nil {
                if let id = measurementID ?? day.bodyWeight?.id ?? day.bodyMeasurements?.last?.id {
                    if day.bodyMeasurements?.first(where: { $0.id == id })?.measuredKilograms != nil {
                        removedHadWeight = true
                    }
                    day.deletedBodyMeasurementIDs = Array(Set((day.deletedBodyMeasurementIDs ?? []) + [id.uuidString.lowercased()]))
                    day.bodyMeasurements?.removeAll { $0.id == id }
                }
            } else {
                let old = measurementID.flatMap { id in day.bodyMeasurements?.first { $0.id == id } }
                if old?.measuredKilograms != nil && kg == nil { removedHadWeight = true }
                let entry = BodyWeightEntry(kilograms: kg, updatedAt: now, id: savedMeasurementID, externalSampleID: old?.externalSampleID, sourceBundle: old?.sourceBundle, bodyFatPercentage: fat, waistCircumferenceCM: waist, recordedAt: measuredAt ?? old?.recordedAt ?? now, source: old?.source ?? "manual")
                if let measurementID { day.bodyMeasurements?.removeAll { $0.id == measurementID } }
                day.bodyMeasurements?.append(entry)
            }
            // v28: Never let a fat/waist-only entry clobber day.bodyWeight when a real weight entry exists on that day.
            let sorted = (day.bodyMeasurements ?? []).sorted { ($0.recordedAt ?? $0.updatedAt) < ($1.recordedAt ?? $1.updatedAt) }
            day.bodyWeight = sorted.last(where: { $0.measuredKilograms != nil }) ?? sorted.last
        }
        if saved && measurementID == nil { enqueueBodyWeightRecordIfNeeded(for: date, kilograms: kg, bodyFatPercentage: fat, waistCircumferenceCM: waist, now: measuredAt ?? now, measurementID: savedMeasurementID) }
        // BUILD196 #1 + v28：带体重或删掉体重时同步回写资料体重与营养目标，并冻结过去日期的旧目标后走标准 persist 同步云端。
        if saved, (kg != nil || removedHadWeight) {
            if let latestKg = bodyWeightPoints(through: Date(), limit: 1).last?.kilograms, latestKg > 0 {
                let todayKey = ClubDates.key(Date())
                let oldTarget = state.nutritionTarget ?? NutritionTarget.estimate(state.profile)
                var changedKeys: [String] = []
                for key in state.days.keys.sorted() where key < todayKey && state.days[key]?.nutritionTarget == nil {
                    state.days[key]?.nutritionTarget = oldTarget
                    changedKeys.append(key)
                }
                state.profile.weight = latestKg
                let estimated = NutritionTarget.estimate(state.profile)
                if state.nutritionTarget?.isCustomOverride == true {
                    state.nutritionTarget?.maintenanceMin = estimated.maintenanceMin
                    state.nutritionTarget?.maintenanceMax = estimated.maintenanceMax
                    state.nutritionTarget?.updatedAt = now
                } else {
                    var auto = estimated
                    auto.updatedAt = now
                    state.nutritionTarget = auto
                    if state.days[todayKey] != nil {
                        state.days[todayKey]?.nutritionTarget = auto
                        changedKeys.append(todayKey)
                    }
                }
                _ = persist(changedDates: changedKeys)
            }
        }
        return saved
    }

    /// 删除跑步记录时，同步清理 DayLog.exercises 中关联该 runID 的有氧组，消除跨表孤儿记录。
    @discardableResult
    func removeRunTrackReference(runID: UUID, dateKey: String) -> Bool {
        guard let date = ClubDates.date(fromKey: dateKey) else { return false }
        return mutate(date) { day in
            for exIdx in day.exercises.indices.reversed() {
                let matchingIDs = day.exercises[exIdx].sets.filter { $0.runTrackID == runID }.map(\.id)
                guard !matchingIDs.isEmpty else { continue }
                day.exercises[exIdx].sets.removeAll { $0.runTrackID == runID }
                day.exercises[exIdx].deletedSetIDs = Array(Set((day.exercises[exIdx].deletedSetIDs ?? []) + matchingIDs.map(\.uuidString))).sorted()
                if day.exercises[exIdx].sets.isEmpty {
                    let removedExID = day.exercises[exIdx].id.uuidString
                    day.exercises.remove(at: exIdx)
                    self.state.deletedExerciseIDs = Array(Set((self.state.deletedExerciseIDs ?? []) + [removedExID])).sorted()
                }
            }
        }
    }

    /// 统一体重读取：当天测量 -> 最近测量 -> 资料初始值
    func effectiveWeightKilograms(for date: Date = Date()) -> Double? {
        // BUILD196 #1：只看带 kg 的那条测量，体脂 / 腰围记录不会把体重顶掉。
        let measured = log(for: date).weighIn?.measuredKilograms
        if let measured, measured > 0 { return measured }
        if let latest = bodyWeightPoints(through: date, limit: 1).last?.kilograms, latest > 0 { return latest }
        return state.profile.weight > 0 ? state.profile.weight : nil
    }

    func bodyWeightPoints(through date: Date, limit: Int = 30) -> [BodyWeightPoint] {
        BodyWeightHistory.points(days: state.days, through: date, limit: limit)
    }

    /// E02/F03：同一动作在上一次训练中最后一个有效完成的组。只回看更早的
    /// 日期，且调用方仍须校验计量单位；不跨单位、不把资料值或计划值当作历史。
    /// v11 #16：多层级动作身份匹配（动作库 ID → 自建动作 ID → libraryQuery → 归一化显示名），
    /// 解决同一动作在 AI 计划/训练包/自由添加之间因 libraryID 缺失或肌群标签差异导致「上次」永远显示 — 的问题。
    private static func sameMovementForHistory(_ candidate: Exercise, _ exercise: Exercise) -> Bool {
        if let a = exercise.libraryID, !a.isEmpty, let b = candidate.libraryID, !b.isEmpty {
            return a == b
        }
        if let a = exercise.customExerciseID, let b = candidate.customExerciseID {
            return a == b
        }
        if let qa = exercise.libraryQuery?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !qa.isEmpty,
           let qb = candidate.libraryQuery?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !qb.isEmpty,
           qa == qb {
            return true
        }
        let na = exercise.displayName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let nb = candidate.displayName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !na.isEmpty && na == nb { return true }
        let rawA = exercise.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let rawB = candidate.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return !rawA.isEmpty && rawA == rawB
    }

    /// 逐组对照（“之前的锻炼”）：最近一次同一动作的场次，保留组序号，供按序号对齐显示。没有已完成记录时返回 nil。
    func previousSessionSets(matching exercise: Exercise, before date: Date) -> [TrainingSet]? {
        let cutoff = ClubDates.key(date)
        // v11 #16：先查同一天更早完成的独立场次（例如上午已保存一场，下午同日再练一场）。
        if let today = state.days[cutoff] {
            let currentSessionID = exercise.workoutSessionID ?? today.activeWorkoutSessionID
            let confirmedIDs = Set(today.confirmedWorkoutSessions.map(\.id))
            for candidate in today.exercises.reversed() where candidate.id != exercise.id && Self.sameMovementForHistory(candidate, exercise) {
                if let cid = candidate.workoutSessionID, let sid = currentSessionID, cid == sid { continue }
                if !confirmedIDs.isEmpty, let cid = candidate.workoutSessionID, !confirmedIDs.contains(cid) { continue }
                if candidate.sets.contains(where: \.validCompletion) { return candidate.sets }
            }
        }
        // BUILD178g：用缓存好的「日期键从新到旧」，从最近一天往回找到第一个就停；
        for key in derived.dayKeysDescending where key < cutoff {
            guard let day = state.days[key] else { continue }
            for candidate in day.confirmedTraining.exercises.reversed() where Self.sameMovementForHistory(candidate, exercise) {
                if candidate.sets.contains(where: \.validCompletion) { return candidate.sets }
            }
            for candidate in day.exercises.reversed() where Self.sameMovementForHistory(candidate, exercise) {
                if candidate.sets.contains(where: \.validCompletion) { return candidate.sets }
            }
        }
        return nil
    }

    func lastCompletedSet(matching exercise: Exercise, before date: Date) -> TrainingSet? {
        if let sets = previousSessionSets(matching: exercise, before: date) {
            return sets.last(where: { $0.validCompletion && $0.setKind != .warmup })
                ?? sets.last(where: \.validCompletion)
        }
        return nil
    }
}


extension AppStore {
    @discardableResult
    func confirmMeals(on date: Date, complete: Bool) -> Bool {
        guard !ClubDates.isFuture(date), !log(for: date).meals.isEmpty else { message = "请先记录实际吃过的餐食。"; return false }
        guard requireMemberWrite(.logMeal, retry: { [weak self] in _ = self?.confirmMeals(on: date, complete: complete) }) else { return false }
        return mutate(date) { day in day.mealCompletion = complete ? MealCompletion(signature: MealCompletion.signature(day.meals)) : nil }
    }
}


extension AppStore {
    var customExercises: [CustomExercise] {
        let deleted = Set((state.deletedCustomExerciseIDs ?? []).map { $0.uppercased() })
        return (state.customExercises ?? []).filter { !deleted.contains($0.id.uuidString.uppercased()) }.sorted { $0.updatedAt == $1.updatedAt ? $0.id.uuidString < $1.id.uuidString : $0.updatedAt > $1.updatedAt }
    }
    @discardableResult
    func saveCustomExercise(_ value: CustomExercise) -> Bool {
        guard editingAccountID != nil else { message = "请先登录，再保存个人动作。"; return false }
        var clean = value
        clean.name = clean.name.trimmingCharacters(in: .whitespacesAndNewlines)
        clean.equipment = clean.equipment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.valid else { message = "请填写 1–60 字动作名，选择次数或时长；器械说明最多 60 字。"; return false }
        guard !(state.deletedCustomExerciseIDs ?? []).contains(where: { $0.caseInsensitiveCompare(clean.id.uuidString) == .orderedSame }) else { message = "这个动作已删除，请重新创建。"; return false }
        if let latest = customExercises.first(where: { $0.id == clean.id }), latest.updatedAt != value.updatedAt { message = "这个动作已在另一处更新，请重新打开后编辑。"; return false }
        guard !customExercises.contains(where: { $0.id != clean.id && $0.normalizedName == clean.normalizedName }) else { message = "已有同名个人动作，请直接使用或编辑它。"; return false }
        guard customExercises.contains(where: { $0.id == clean.id }) || customExercises.count < 200 else { message = "最多保存 200 个个人动作，请先整理不用的动作。"; return false }
        let previous = state
        clean.updatedAt = Date()
        var items = state.customExercises ?? []
        if let index = items.firstIndex(where: { $0.id == clean.id }) { items[index] = clean } else { items.append(clean) }
        state.customExercises = items
        if persist(changedDates: []) { return true }
        state = previous; return false
    }
    @discardableResult
    func deleteCustomExercise(_ id: UUID) -> Bool {
        guard editingAccountID != nil, customExercises.contains(where: { $0.id == id }) else { message = "动作或账号已变化，请重新打开。"; return false }
        let previous = state
        state.customExercises?.removeAll { $0.id == id }
        state.deletedCustomExerciseIDs = Array(Set((state.deletedCustomExerciseIDs ?? []) + [id.uuidString.lowercased()])).sorted()
        if persist(changedDates: []) { return true }
        state = previous; return false
    }
    @discardableResult
    func addCustomExercise(_ id: UUID, on date: Date, alreadyGated: Bool = false, isolateSavedSession: Bool = true) -> Bool {
        if !alreadyGated {
            guard requireMemberWrite(.addToPlan, retry: { [weak self] in _ = self?.addCustomExercise(id, on: date, isolateSavedSession: isolateSavedSession) }) else { return false }
        }
        guard editingAccountID != nil, let definition = customExercises.first(where: { $0.id == id }) else { message = "这个个人动作已删除或账号已变化。"; return false }
        guard log(for: date).exercises.count < 30 else { message = "一天最多安排 30 个动作。"; return false }
        return mutate(date) { day in
            Self.isolateFromSavedSessionIfNeeded(&day, onlyWhenCardio: !isolateSavedSession)
            var exercise = definition.exercise()
            let owner = PlanManagementRules.ownerForAddition(day)
            exercise.planID = owner
            // BUILD196-fix 问题6(a)：只有当 ownerForAddition 返回真计划 ID（当天已有 origin==.plan 的动作或 planCycle）时才算计划，其余视为临时训练。
            exercise.origin = owner == nil ? .adhoc : .plan
            day.trainingClearedAt = nil
            day.workoutSavedAt = nil; day.exercises.append(exercise)
        }
    }
}


extension AppStore {
    var mealPlacementIssues: [MealPlacementIssue] {
        state.days.keys.sorted().flatMap { key in
            (state.days[key]?.meals ?? []).filter { !($0.placementConflictDates ?? []).isEmpty }
                .map { MealPlacementIssue(date: key, meal: $0) }
        }
    }
    @discardableResult
    func confirmMealPlacement(_ id: UUID, currentDate: String, destination: String) -> Bool {
        guard editingAccountID != nil else { message = "请先登录，再核对记录日期。"; return false }
        guard let date = ClubDates.date(fromKey: destination), !ClubDates.isFuture(date),
              let meal = state.days[currentDate]?.meals.first(where: { $0.id == id }),
              !((meal.placementConflictDates ?? []).isEmpty) else { message = "记录已变化，请重新打开日期核对。"; return false }
        guard currentDate == destination || (state.days[destination]?.meals.count ?? 0) < 50 else { message = "这一天已有 50 餐，请选择正确日期后再处理。"; return false }
        let previous = state
        var resolved = meal; resolved.placementConflictDates = nil; resolved.placementConfirmedAt = Date()
        if let minute = resolved.eatenMinute218, currentDate != destination {
            guard let time = DietClock218.time(minute, on: date), time <= Date() else {
                message = "目标日期的用餐时间尚未到达，请先修改时间。"; return false
            }
            resolved.eatenAt218 = time
        }
        state.days[currentDate]?.meals.removeAll { $0.id == id }
        var day = state.days[destination] ?? DayLog()
        day.meals.append(resolved); day.mealCompletion = nil
        state.days[destination] = day
        if currentDate != destination { state.days[currentDate]?.mealCompletion = nil }
        if persist(changedDates: [currentDate, destination]) { return true }
        state = previous; return false
    }
}

// MARK: - 计划顺延执行（与 AppStore 持久化事务同文件，才能原子回滚）
extension AppStore {
    /// 顺延执行。moves 为 (原日期, 新日期)；替换目标仅限 replaceTargets 显式列出的 key。
    /// 幂等保护：expectedFingerprint 与当前状态不符则拒绝执行。
    @discardableResult
    func shiftPlannedSchedule(moves: [(String, String)], shiftDays: Int, replaceTargets: Set<String>,
                              expectedFingerprint: String, recordID: String = UUID().uuidString.lowercased(),
                              reason: String = "user_shift", allowTodaySource: Bool = false) -> Bool {
        guard canSave, activeAccountID != nil, !moves.isEmpty, shiftDays > 0 else {
            message = "没有可顺延的安排。"; return false
        }
        // 1) 源日可移动；默认只允许未来，日历内单日调整允许今天尚未开始的安排。
        for (source, _) in moves {
            guard let date = ClubDates.date(fromKey: source),
                  (allowTodaySource ? (ClubDates.key(date) >= ClubDates.key(Date()) || (reason == "resume_missed" && source == moves.first?.0 && moves.first?.1 == ClubDates.key(Date()))) : ClubDates.isFuture(date)) else {
                message = "只能顺延尚未开始的未来安排。"; return false
            }
            let day = state.days[source] ?? DayLog()
            if reason == "resume_missed" {
                guard !PlanAdoptionRules.isProtected(day), day.movedFromDate == nil, day.plannedMoveDestination == nil,
                      day.exercises.allSatisfy({ $0.planID != nil && !$0.sets.contains(where: { $0.actualEntered == true }) }) else {
                    message = "原训练已变化，请重新查看。"; return false
                }
            }
            guard !day.exercises.isEmpty, !WorkoutEditing.isProtected(day), !day.hasUnconfirmedTraining else {
                message = "所选范围包含已开始或未确认的训练，请缩小范围后重试。"; return false
            }
        }
        // 2) 冲突检查：hard 拒绝；soft 必须在 replaceTargets 中显式选择。
        let problems = ClubShiftRules.conflicts(moves: moves, state: state)
        guard problems.hard.isEmpty else {
            message = "目标日期已有已开始或未确认的训练：" + problems.hard.joined(separator: "、") + "。请更换顺延天数。"; return false
        }
        for target in problems.soft {
            guard replaceTargets.contains(target) else {
                message = "\(target) 已有可编辑安排；请更换顺延天数，或在预览中明确选择替换。"; return false
            }
        }
        // 3) 快照校验：预览后安排变化则拒绝。
        var involved = Set<String>()
        for (source, target) in moves { involved.insert(source); involved.insert(target) }
        var current: [String: DayLog] = [:]
        for key in involved { current[key] = state.days[key] ?? DayLog() }
        guard ClubShiftRules.fingerprint(current) == expectedFingerprint else {
            message = "安排在预览后发生了变化，请重新核对。"; return false
        }
        // 防御：源/目标不能重复（重复会让记录字典崩溃或互相覆盖）。
        var seenSources = Set<String>(), seenTargets = Set<String>()
        for (source, target) in moves {
            guard seenSources.insert(source).inserted, seenTargets.insert(target).inserted else {
                message = "移动日期有重复，请重新预览。"; return false
            }
        }

        let previous = state
        var finalRecord = PlanShiftRecord(id: recordID, createdAt: Date(), shiftDays: shiftDays,
                                          moves: Dictionary(uniqueKeysWithValues: moves))
        var deletedIDs: [String] = []
        var changed = Set<String>()

        // 4) 先确定每个目标日真正归属的周期。跨周/跨月/跨计划时，目标日不能继续
        //    沿用源周期的 start/end（源周期的七天窗口并不覆盖目标日，服务端也会拒绝）。
        let cyclesBefore = TrainingCycle.available(days: state.days)
        let plannedDestinations = ClubShiftRules.destinations(moves: moves, days: state.days, cycles: cyclesBefore)
        let destinationCycles = plannedDestinations.cycles
        let sourceStarts = plannedDestinations.sourceStarts

        // 5) 两阶段执行（与先后顺序无关，向前/向后挪都不会互相覆盖）：
        //    阶段一把所有源日的安排取出并清空；阶段二统一写入目标日。
        var payloads: [(source: String, target: String, copies: [Exercise])] = []
        for (source, target) in moves {
            var sourceDay = state.days[source] ?? DayLog()
            let oldIDs = sourceDay.exercises.map { $0.id.uuidString }
            let copies = sourceDay.exercises.map { exercise -> Exercise in
                var copy = exercise; copy.id = UUID(); copy.workoutSessionID = nil; copy.deletedSetIDs = nil
                copy.sets = exercise.sets.map { set in var value = set; value.id = UUID(); value.completed = false; value.actualEntered = false; return value }
                return copy
            }
            // 源日转恢复，不残留另一份待练。周期标记保留，下一步统一重算。
            sourceDay.exercises = []
            WorkoutSessions.synchronize(&sourceDay)
            WorkoutSessions.pruneEmptyUnstarted(&sourceDay)
            sourceDay.plannedMoveDestination = target
            deletedIDs += oldIDs
            state.days[source] = sourceDay
            changed.insert(source)
            payloads.append((source: source, target: target, copies: copies))
        }
        for payload in payloads {
            var targetDay = state.days[payload.target] ?? DayLog()
            // 目标日若是要被替换的可编辑安排：完整快照留档、清空并登记删除（不静默丢内容）。
            if !targetDay.exercises.isEmpty {
                guard replaceTargets.contains(payload.target) else {
                    state = previous
                    message = "\(payload.target) 的安排发生变化，请重新预览。"; return false
                }
                finalRecord.replaced[payload.target] = ClubPlanChangeRules.snapshot(targetDay.exercises)
                deletedIDs += targetDay.exercises.map { $0.id.uuidString }
                targetDay.workoutSavedAt = nil
            }
            targetDay.exercises = payload.copies
            targetDay.movedFromDate = payload.source
            // 目标日采用真正覆盖它的周期；若没有现成周期，则使用与源周期周界对齐的新周期。
            targetDay.planCycle = destinationCycles[payload.target]
            // 目标日收到内容后不是恢复日：清掉可能残留的（链条上被腾空源日的）恢复标记。
            targetDay.plannedMoveDestination = nil
            if let oldSessions = targetDay.workoutSessions, !oldSessions.isEmpty {
                let oldIDs = oldSessions.map { $0.id.uuidString.lowercased() }
                targetDay.deletedWorkoutSessionIDs = Array(Set((targetDay.deletedWorkoutSessionIDs ?? []) + oldIDs)).sorted()
            }
            targetDay.workoutSessions = nil
            targetDay.activeWorkoutSessionID = nil
            WorkoutSessions.initialize(&targetDay)
            state.days[payload.target] = targetDay
            changed.insert(payload.target)
        }

        // 6) 版本记录写入所有涉及日（同 ID 多端合并去重）。
        finalRecord.sourceCycles = sourceStarts.isEmpty ? nil : sourceStarts
        finalRecord.effectScope = involved.sorted()
        finalRecord.reason = reason
        for key in involved {
            state.days[key, default: DayLog()].planShifts = (state.days[key]?.planShifts ?? []) + [finalRecord]
        }
        state.deletedExerciseIDs = Array(Set((state.deletedExerciseIDs ?? []) + deletedIDs)).sorted()
        // 行动状态与本次变更同一次落盘——完成才标记，回滚一并撤销。
        state.actionStates = (state.actionStates ?? []).filter { $0.id != "shift-" + recordID } + [
            ClubActionRecord(id: "shift-" + recordID, state: ClubActionRecord.stateCompleted,
                             updatedAt: Date(), note: finalRecord.note)
        ]

        // 7) 周期归属重算：只重算与本次移动相关的周期，保留其他计划的原标记。
        var affected: [String: TrainingCycle] = [:]
        for cycle in cyclesBefore where !Set(cycle.dates).isDisjoint(with: involved) {
            affected[cycle.start] = cycle
        }
        for key in involved {
            if let cycle = state.days[key]?.planCycle { affected[cycle.start] = cycle }
        }
        for cycle in destinationCycles.values { affected[cycle.start] = cycle }
        var cycleTouched = Set<String>()
        for (cycleStart, original) in affected {
            var updated = original
            updated.plannedDates = updated.dates.filter { !(state.days[$0]?.exercises.isEmpty ?? true) }
            for key in updated.dates {
                // 不覆盖其他计划已有的周期标记；本次明确指定的目标日除外。
                let explicitStart = destinationCycles[key]?.start
                if let current = state.days[key]?.planCycle, current.start != cycleStart,
                   explicitStart != cycleStart { continue }
                state.days[key, default: DayLog()].planCycle = updated
                cycleTouched.insert(key)
            }
        }
        changed.formUnion(cycleTouched)

        if persist(changedDates: Array(changed)) { return true }
        state = previous; return false
    }

}

extension AppStore {
    var managedPlans: [ManagedPlan] {
        var versions: [String: ClubPlanVersion] = [:]
        for day in state.days.values { for version in day.planVersions ?? [] { versions[version.id] = version } }
        // Legacy schedules without a version remain manageable, one owned interval at a time.
        for cycle in TrainingCycle.available(days: state.days) where !cycle.plannedDates.isEmpty {
            // BUILD196-fix 问题6(a)：原来第二支条件（未来且未被保护就算「计划」）会把任何未标记的未来动作反推成「幽灵计划」，
            // 现在只认 planCycle 或「来自计划」的动作（PlanMembership）。
            let representsPlan = cycle.plannedDates.contains { key in
                guard let day = state.days[key] else { return false }
                if day.planCycle != nil { return true }
                return !PlanMembership.plannedExercises(day, dateKey: key).isEmpty
            }
            guard representsPlan else { continue }
            let covered = versions.values.contains { !$0.scopeDates.filter { cycle.dates.contains($0) }.isEmpty }
            guard !covered else { continue }
            let id = cycle.sourceJobID ?? "legacy-plan-" + cycle.start
            if versions[id] != nil && versions[id]?.recordedAt != .distantPast { continue }
            let sessions = cycle.dates.compactMap { key -> AIPlanSession? in
                guard let day = state.days[key], !day.exercises.isEmpty else { return nil }
                return AIPlanSession(date: key, label: "训练", exercises: ClubPlanChangeRules.snapshot(day.exercises))
            }
            if let existing = versions[id], existing.recordedAt == .distantPast {
                versions[id] = ClubPlanVersion(id: id, recordedAt: .distantPast, source: existing.source, title: existing.title, start: min(existing.start, cycle.start), duration: min(28, existing.duration + 7), sessions: existing.sessions + sessions, requestedProfile: existing.requestedProfile, adoptedProfile: existing.adoptedProfile, nutrition: existing.nutrition, previousIDs: [], scopeDates: Array(Set(existing.scopeDates + cycle.dates)).sorted(), retainedDates: [])
                continue
            }
            versions[id] = ClubPlanVersion(id: id, recordedAt: .distantPast, source: "manual", title: "训练安排", start: cycle.start, duration: 7, sessions: sessions, requestedProfile: state.profile.aiProfile, adoptedProfile: state.profile.aiProfile, nutrition: state.nutritionTarget ?? NutritionTarget.estimate(state.profile), previousIDs: [], scopeDates: cycle.dates, retainedDates: [])
        }
        return versions.values
            .filter { !planIsDeleted($0.id) }
            .map { version in
                let actualDates = state.days.keys.filter { key in state.days[key]?.exercises.contains { $0.planID == version.id } == true }
                return ManagedPlan(version: version, liveDates: Array(Set(version.scopeDates + actualDates)).sorted())
            }
            .sorted { $0.version.recordedAt == $1.version.recordedAt ? $0.version.start > $1.version.start : $0.version.recordedAt > $1.version.recordedAt }
    }
    var currentPlanUsesAI: Bool {
        let today = ClubDates.key(Date())
        return managedPlans.first { !$0.dates.filter { $0 >= today }.isEmpty && !planIsEnded($0.id) }?.version.source == "ai"
    }
    func planIsEnded(_ id: String) -> Bool { PlanManagementRules.isCancelled(id, days: state.days) }
    func planIsArchived(_ id: String) -> Bool { state.days.values.contains { ($0.planActions ?? []).contains { $0.planID == id && $0.kind == "archived" } } }
    func planIsDeleted(_ id: String) -> Bool { state.days.values.contains { ($0.planActions ?? []).contains { $0.planID == id && $0.kind == "deleted" } } }
    func exercises(in day: DayLog, ownedBy plan: ManagedPlan) -> [Exercise] {
        exercises(in: day, ownedBy: plan, expected: PlanEditRules126.expectedIDs(for: plan))
    }
    /// `expected` 只跟 plan 有关，调用方要按天循环时应该自己算一次再传进来，
    /// 不要让每一天都重算整套动作 ID 的哈希。
    func exercises(in day: DayLog, ownedBy plan: ManagedPlan, expected: Set<UUID>) -> [Exercise] {
        return day.exercises.filter { exercise in
            if let id = exercise.planID { return id == plan.id }
            if expected.contains(exercise.id) { return true }
            guard plan.version.recordedAt == .distantPast else { return false }
            if day.planCycle?.sourceJobID == plan.id || (plan.id.hasPrefix("legacy-plan-") && day.planCycle?.start == plan.version.start) { return true }
            return plan.version.scopeDates.contains { key in
                state.days[key]?.exercises.contains(where: { $0.id == exercise.id }) == true
            }
        }
    }
    func cancellableDates(for plan: ManagedPlan) -> [String] {
        let today = ClubDates.key(Date())
        let expected = PlanEditRules126.expectedIDs(for: plan)
        return state.days.keys.sorted().filter { key in
            guard key >= today, let day = state.days[key], !PlanAdoptionRules.isProtected(day), !day.hasUnconfirmedTraining else { return false }
            return !exercises(in: day, ownedBy: plan, expected: expected).isEmpty
        }
    }
    @discardableResult func managePlan(_ id: String, action: String, expectedDays: [String: DayLog]? = nil) -> Bool {
        guard canSave, editingAccountID != nil, ["ended", "archived", "deleted"].contains(action), let plan = managedPlans.first(where: { $0.id == id }) else { message = "计划已变化，请重新打开。"; return false }
        if let expectedDays {
            let keys = Set(plan.dates + cancellableDates(for: plan))
            guard keys.allSatisfy({ PlanAdoptionRules.sameTraining(state.days[$0] ?? DayLog(), expectedDays[$0] ?? DayLog()) }) else { message = "计划已变化，请重新核对取消范围。"; return false }
        }
        let previous = state
        let today = ClubDates.key(Date())
        let planDateSet = Set(plan.dates)
        let planExpected = PlanEditRules126.expectedIDs(for: plan)
        let cycleDates = state.days.keys.filter { key in
            guard let cycle = state.days[key]?.planCycle else { return false }
            return cycle.sourceJobID == id || (id.hasPrefix("legacy-plan-") && cycle.start == plan.version.start)
        }
        let clearsFuture = (action == "ended" || action == "deleted")
        let dates = clearsFuture
            ? Array(Set(plan.dates + cycleDates + state.days.keys.filter { !(state.days[$0].map { exercises(in: $0, ownedBy: plan, expected: planExpected).isEmpty } ?? true) } + [plan.version.start])).sorted()
            : [plan.version.start]
        let eventID = UUID().uuidString
        var removedExerciseIDs: [String] = []
        for key in dates {
            var day = state.days[key] ?? DayLog()
            let isFutureOrToday = key >= today
            let isProtected = PlanAdoptionRules.isProtected(day) || day.hasUnconfirmedTraining
            let ownedIDs = (clearsFuture && isFutureOrToday && !isProtected)
                ? exercises(in: day, ownedBy: plan, expected: planExpected).map { $0.id.uuidString }
                : []
            let cycleOwner = day.planCycle?.sourceJobID
            let shouldClearCycle = clearsFuture && isFutureOrToday && !isProtected && (
                cycleOwner == id
                || (id.hasPrefix("legacy-plan-") && day.planCycle?.start == plan.version.start)
                || (day.planCycle != nil && cycleOwner == nil && planDateSet.contains(key))
            )
            if action == "deleted", !ownedIDs.isEmpty || shouldClearCycle {
                let endEvent = PlanLifecycleAction(
                    id: UUID().uuidString,
                    planID: id,
                    kind: "ended",
                    createdAt: Date(),
                    exerciseIDs: ownedIDs,
                    clearsCycle: shouldClearCycle
                )
                day.planActions = (day.planActions ?? []) + [endEvent]
            }
            let event = PlanLifecycleAction(
                id: eventID,
                planID: id,
                kind: action,
                createdAt: Date(),
                exerciseIDs: ownedIDs,
                clearsCycle: shouldClearCycle
            )
            day.planActions = (day.planActions ?? []) + [event]
            if clearsFuture && isFutureOrToday && !isProtected {
                PlanManagementRules.reconcile(&day)
                removedExerciseIDs.append(contentsOf: ownedIDs)
                if day.exercises.isEmpty && (!ownedIDs.isEmpty || shouldClearCycle) {
                    if shouldClearCycle { day.planCycle = nil }
                    day.plannedMoveDestination = nil
                    day.movedFromDate = nil
                    day.workoutSavedAt = nil
                    day.trainingClearedAt = Date()
                    // BUILD216 #4：彻底清理未开始的空壳场次，避免结束后空日被后续排期误判为忙碌。
                    WorkoutSessions.pruneEmptyUnstarted(&day)
                    if day.workoutSessions?.isEmpty == false {
                        WorkoutSessions.synchronize(&day)
                    }
                }
            }
            state.days[key] = day
        }
        if clearsFuture {
            if !removedExerciseIDs.isEmpty {
                state.deletedExerciseIDs = Array(Set((state.deletedExerciseIDs ?? []) + removedExerciseIDs)).sorted()
            }
            if var templates = state.planTemplates {
                for idx in templates.indices where templates[idx].draft.operationID == id {
                    templates[idx].recurrence130?.enabled = false
                    templates[idx].updatedAt = Date()
                }
                state.planTemplates = templates
            }
        }
        var changed = Set(dates)
        if clearsFuture {
            for key in dates where key >= today {
                changed.formUnion(TrainingCycle.refreshPlannedDates(covering: key, in: &state.days))
            }
        }
        if persist(changedDates: changed.sorted()) { return true }
        state = previous; return false
    }
}


extension AppStore {
    var isPreviewAccount126: Bool { editingAccountID == AccountService.previewUserID }
    var supersededPlanIDs126: Set<String> {
        Set(state.days.values.flatMap { $0.planVersions ?? [] }.flatMap(\.previousIDs))
    }
    /// One local journal transaction and one version. No row is applied early.
    func commitPlanEdit126(plan: ManagedPlan, draft: [PlanEditDay126], baseline: [String: DayLog], owner: Int) -> String? {
        guard canSave, editingAccountID == owner, let actual = managedPlans.first(where: { $0.id == plan.id }), actual.version == plan.version else {
            message = "账号或计划已变化，请重新打开。"; return nil
        }
        let previous = state
        let id = "manual-edit/" + UUID().uuidString.lowercased()
        do {
            let next = try PlanEditRules126.prepare(plan: plan, draft: draft, baseline: baseline, current: state.days, newID: id)
            state.days = next
            let keys = Set(plan.dates + draft.filter(\.editable).map(\.date))
            let first = keys.min() ?? plan.version.start
            let sessions = keys.sorted().compactMap { key -> AIPlanSession? in
                let exercises = (next[key]?.exercises ?? []).filter { $0.planID == id }
                return exercises.isEmpty ? nil : AIPlanSession(date: key, label: "训练", exercises: ClubPlanChangeRules.snapshot(exercises))
            }
            let retained = draft.filter { !$0.editable }.map(\.id)
            let planExpected = PlanEditRules126.expectedIDs(for: plan)
            let span = (ClubDates.calendar.dateComponents([.day], from: ClubDates.date(fromKey: first) ?? Date(), to: ClubDates.date(fromKey: keys.max() ?? first) ?? Date()).day ?? 0) + 1
            let version = ClubPlanVersion(id: id, recordedAt: Date(), source: "manual", title: plan.version.title,
                start: first, duration: span <= 7 ? 7 : span <= 14 ? 14 : 28, sessions: sessions,
                requestedProfile: plan.version.requestedProfile, adoptedProfile: plan.version.adoptedProfile, nutrition: plan.version.nutrition,
                previousIDs: [plan.id], scopeDates: keys.sorted(), retainedDates: retained,
                changes: keys.sorted().map { key in ClubPlanDayChange(date: key,
                    before: ClubPlanChangeRules.snapshot(PlanEditRules126.owned(previous.days[key] ?? DayLog(), plan: plan, date: key, expected: planExpected)),
                    after: retained.contains(key) ? ClubPlanChangeRules.snapshot(PlanEditRules126.owned(previous.days[key] ?? DayLog(), plan: plan, date: key, expected: planExpected)) : ClubPlanChangeRules.snapshot((next[key]?.exercises ?? []).filter { $0.planID == id }), retained: retained.contains(key)) },
                planDescription: plan.version.planDescription, planIntent: plan.version.planIntent, planPattern: plan.version.planPattern,
                notes: ["成员确认编辑；历史训练与原版本保留。"])
            var day = state.days[first] ?? DayLog(); day.planVersions = (day.planVersions ?? []) + [version]; state.days[first] = day
            let oldIDs = draft.filter(\.editable).flatMap { PlanEditRules126.owned(previous.days[$0.id] ?? DayLog(), plan: plan, date: $0.id, expected: planExpected).map { $0.id.uuidString } }
            state.deletedExerciseIDs = Array(Set((state.deletedExerciseIDs ?? []) + oldIDs)).sorted()
            var changed = keys
            for key in keys { changed.formUnion(TrainingCycle.refreshPlannedDates(covering: key, in: &state.days)) }
            if persist(changedDates: changed.sorted()) { return id }
            state = previous; return nil
        } catch { state = previous; message = error.localizedDescription; return nil }
    }
}


// MARK: - BUILD195 #3：计划广场加入的计划也是一份真正的「计划」
extension AppStore {
    /// 原来从计划广场套用只是把动作一天天写进日历，「我的计划」里会被拆成一段段叫「训练安排」的 7 天，
    /// 不能结束、看不到第几周。现在套用写完后补登记一个计划版本（source = "square"），
    /// 动作的 planID 就是这个版本的 id，所以进度、结束、修改都和 AI / 自建计划一样。
    /// （来源标签按 planPattern == "square" 显示为「计划广场」。）
    @discardableResult
    func recordSquarePlan195(versionID: String, title: String, start: Date, weeks: Int, notes: String?, schedule215: BojiPlanApplier190.Schedule215? = nil, entries215: [String:[Exercise]] = [:]) -> Bool {
        let previous = state
        var touched215 = Set<String>()
        var replacedExerciseIDs: [String] = []
        if let draft = schedule215 {
            guard canSave else { message = "当前账号暂不可写入日历，请先检查登录或会员状态。"; return false }
            guard editingAccountID != nil else { message = "账号状态尚未就绪，请稍后重试。"; return false }
            guard !entries215.isEmpty else { message = "排期预览中没有可写入的训练日。"; return false }
            touched215 = draft.remove.union(entries215.keys)
            for key in touched215 {
                var log = state.days[key] ?? DayLog()
                // BUILD216 #4：允许覆盖空壳场次，但绝不覆盖已开始/已保存/有真实训练记录的日期。
                guard !PlanAdoptionRules.isProtected(log),
                      !WorkoutSessions.hasLiveSession(log) || draft.remove.contains(key),
                      draft.remove.contains(key) || log.exercises.isEmpty else {
                    state = previous
                    message = "\(key) 的安排刚发生变化，请重新打开加入确认。"
                    return false
                }
                if !log.exercises.isEmpty {
                    // BUILD216 #4：写入删除墓碑，杜绝云同步合并时把被替换的旧计划动作复活回来。
                    replacedExerciseIDs.append(contentsOf: log.exercises.map { $0.id.uuidString })
                }
                let nextExercises = entries215[key] ?? []
                log.exercises = nextExercises
                log.planCycle = nil
                log.plannedMoveDestination = nil
                log.movedFromDate = nil
                log.workoutSavedAt = nil
                if nextExercises.isEmpty {
                    log.trainingClearedAt = Date()
                    WorkoutSessions.pruneEmptyUnstarted(&log)
                } else {
                    log.trainingClearedAt = nil
                    WorkoutSessions.pruneEmptyUnstarted(&log)
                }
                state.days[key] = log
            }
            if !replacedExerciseIDs.isEmpty {
                state.deletedExerciseIDs = Array(Set((state.deletedExerciseIDs ?? []) + replacedExerciseIDs)).sorted()
            }
        }
        let calendar = ClubDates.calendar
        let firstDate = calendar.startOfDay(for: start)
        let totalDays = schedule215?.rows.count ?? max(7, min(84, max(1, weeks) * 7))
        let allScopeDates: [String] = (0..<totalDays).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: firstDate).map(ClubDates.key)
        }
        let first = allScopeDates.first ?? ClubDates.key(firstDate)
        let sessions = allScopeDates.compactMap { key -> AIPlanSession? in
            if schedule215 != nil && entries215[key] == nil { return nil }
            let owned = (state.days[key]?.exercises ?? []).filter { $0.planID == versionID }
            return owned.isEmpty ? nil : AIPlanSession(date: key, label: "训练", exercises: ClubPlanChangeRules.snapshot(owned))
        }
        guard !sessions.isEmpty else {
            state = previous
            message = "计划里没有可写入的训练安排。"
            return false
        }
        // 同一份广场计划重新加入：拿掉旧的版本记录，只留这一次的。
        var changed = touched215
        for (key, day) in state.days where (day.planVersions ?? []).contains(where: { $0.id == versionID }) {
            var copy = day
            copy.planVersions = (copy.planVersions ?? []).filter { $0.id != versionID }
            state.days[key] = copy
            changed.insert(key)
        }
        // v28：为广场/计划包计划的每一天（含休息日）写入完整 TrainingCycle，确保日历正确显示计划休息日。
        let trainingKeySet = Set(sessions.map(\.date))
        for offset in 0..<totalDays {
            guard let date = calendar.date(byAdding: .day, value: offset, to: firstDate) else { continue }
            let key = ClubDates.key(date)
            var dayLog = state.days[key] ?? DayLog()
            if schedule215?.rows.indices.contains(offset) == true, schedule215?.rows[offset].busy == true { continue }
            if PlanAdoptionRules.isProtected(dayLog) && !trainingKeySet.contains(key) { continue }
            let weekOffset = (offset / 7) * 7
            let weekStart = calendar.date(byAdding: .day, value: weekOffset, to: firstDate) ?? firstDate
            let planned = (0..<7).compactMap { n -> String? in
                let o = weekOffset + n
                guard o < totalDays, let d = calendar.date(byAdding: .day, value: o, to: firstDate) else { return nil }
                let k = ClubDates.key(d)
                return trainingKeySet.contains(k) ? k : nil
            }
            dayLog.planCycle = TrainingCycle(start: ClubDates.key(weekStart), plannedDates: planned, sourceJobID: versionID, explanationVersion: 1)
            state.days[key] = dayLog
            changed.insert(key)
        }
        // 云端校验只认 ai / manual / continuation / weekly_review 和 7 / 14 / 28 天，
        // 所以来源写 manual、用 planPattern = "square" 标出「来自计划广场」；时长按校验上限写 28（实际范围看 scopeDates）。
        let version = ClubPlanVersion(id: versionID, recordedAt: Date(), source: "manual", title: title,
            start: first, duration: 28, sessions: sessions,
            requestedProfile: state.profile.aiProfile, adoptedProfile: state.profile.aiProfile,
            nutrition: state.nutritionTarget ?? NutritionTarget.estimate(state.profile),
            previousIDs: [], scopeDates: allScopeDates, retainedDates: [],
            planPattern: "square", notes: notes.map { [String($0.prefix(200))] })
        var day = state.days[first] ?? DayLog()
        day.planVersions = (day.planVersions ?? []) + [version]
        state.days[first] = day
        changed.insert(first)
        if persist(changedDates: changed.sorted()) { return true }
        state = previous
        if message == nil { message = "本机保存未成功，请检查可用存储空间后重试。" }
        return false
    }

    /// BUILD195 #3 + BUILD216 #4：同一时间只有一个进行中的计划。加入新计划并选择「从这天起替换」时，
    /// 把其它进行中的计划全部结束（已练过的记录完整保留，即使剩余只有休息日也会收尾，不再遗留双活跃计划）。
    func endOtherPlans195(except keepID: String) {
        let today = ClubDates.key(Date())
        for plan in managedPlans where plan.id != keepID && !planIsEnded(plan.id) && !planIsArchived(plan.id) {
            let hasFutureScope = plan.dates.contains(where: { $0 >= today }) || !cancellableDates(for: plan).isEmpty
            guard hasFutureScope else { continue }
            _ = managePlan(plan.id, action: "ended")
        }
    }
}

// MARK: - v18：可撤销的删除（历史计划）
//
// 删除计划本质是给相关日子追加「deleted / ended」生命周期事件；对已结束的历史计划，一般不会再清掉任何动作。
// 为防止撤销时整天覆盖其它记录（如手表刚回传的训练组、饮食或健康数据），撤销只精准移除本次追加的 planAction ID。
extension AppStore {
    struct PlanDeletionUndo198 {
        let planID: String
        /// 本次删除在每一天新追加的 planAction ID（撤销时只移除这些 ID，绝不整天覆盖 DayLog）。
        let addedActionIDs: [String: Set<String>]
        /// 删除后每一天的生命周期事件数，用来判断撤销前这几天有没有被再改过。
        let afterActionCounts: [String: Int]
        let beforeTemplates: [ManualPlanTemplate]?
    }

    /// 删除计划；能撤销时第二个返回值不为 nil。
    func deletePlanUndoable198(_ id: String, expectedDays: [String: DayLog]? = nil) -> (ok: Bool, undo: PlanDeletionUndo198?) {
        let beforeDays = state.days
        let beforeDeleted = Set(state.deletedExerciseIDs ?? [])
        let beforeTemplates = state.planTemplates
        guard managePlan(id, action: "deleted", expectedDays: expectedDays) else { return (false, nil) }
        guard Set(state.deletedExerciseIDs ?? []) == beforeDeleted else { return (true, nil) }
        var addedIDs: [String: Set<String>] = [:]
        var afterCounts: [String: Int] = [:]
        for (key, day) in state.days {
            let nowActions = day.planActions ?? []
            let prevIDs = Set((beforeDays[key]?.planActions ?? []).map(\.id))
            let newlyAdded = Set(nowActions.map(\.id).filter { !prevIDs.contains($0) })
            guard !newlyAdded.isEmpty else { continue }
            addedIDs[key] = newlyAdded
            afterCounts[key] = nowActions.count
        }
        guard !addedIDs.isEmpty else { return (true, nil) }
        return (true, PlanDeletionUndo198(planID: id, addedActionIDs: addedIDs, afterActionCounts: afterCounts, beforeTemplates: beforeTemplates))
    }

    /// 撤销删除；仅移除本次追加的 planAction ID，不覆盖当天训练/饮食/健康记录。
    @discardableResult func undoPlanDeletion198(_ undo: PlanDeletionUndo198) -> Bool {
        guard canSave, editingAccountID != nil else { message = "现在不能撤销。"; return false }
        for (key, count) in undo.afterActionCounts where (state.days[key]?.planActions?.count ?? 0) != count {
            message = "计划已有新的变化，无法撤销。"
            return false
        }
        let previous = state
        for (key, ids) in undo.addedActionIDs {
            guard var day = state.days[key] else { continue }
            let filtered = (day.planActions ?? []).filter { !ids.contains($0.id) }
            day.planActions = filtered.isEmpty ? nil : filtered
            state.days[key] = day
        }
        if let templates = undo.beforeTemplates, var current = state.planTemplates {
            for (index, item) in current.enumerated() where item.draft.operationID == undo.planID {
                if let old = templates.first(where: { $0.id == item.id }) { current[index] = old }
            }
            state.planTemplates = current
        }
        if persist(changedDates: undo.addedActionIDs.keys.sorted()) { return true }
        state = previous
        return false
    }
}

private extension CardioSessionDetail {
    var completedSet: TrainingSet {
        TrainingSet(
            weight: 0,
            reps: 0,
            completed: true,
            durationSeconds: max(1, self.elapsedSeconds),
            distanceKM: self.distanceKM > 0 ? (self.distanceKM * 100).rounded() / 100 : nil,
            floors: self.floors > 0 ? self.floors : nil,
            cardioCalories: self.estimatedCalories > 0 ? (self.estimatedCalories * 10).rounded() / 10 : nil,
            avgHeartRate: self.avgHeartRate,
            elevationGainMeters: self.elevationGainMeters > 0 ? (self.elevationGainMeters * 10).rounded() / 10 : nil,
            speedKMH: self.avgSpeedKMH > 0 ? (self.avgSpeedKMH * 10).rounded() / 10 : nil,
            inclinePercent: self.avgInclinePercent > 0 ? (self.avgInclinePercent * 10).rounded() / 10 : nil,
            cardioMachine: self.machine.rawValue,
            actualEntered: true
        )
    }
}

extension DayLog {
    /// 实时开练会先产生占位动作。离线完练时只收到结果，同样使用手表的场次 ID。
    @MainActor
    mutating func mergeWatchIndoorCardio(_ result: BojiWatchWorkoutResult) -> Bool {
        guard let machine = result.run?.indoorMachine, let end = result.endedAt,
              end >= result.startedAt, result.hasRecordedActivity,
              result.distanceKM.isFinite, result.energyKcal.isFinite else { return false }
        if workoutSessions?.contains(where: { $0.watchImportID == result.id }) == true { return true }
        guard deletedWorkoutSessionIDs?.contains(result.id.uuidString.lowercased()) != true else { return false }
        if !exercises.isEmpty { WorkoutSessions.initialize(&self) }
        WorkoutSessions.synchronize(&self)
        var sessions = workoutSessions ?? []
        let index = sessions.firstIndex { $0.id == result.id }
        if let index {
            guard sessions[index].cancelledAt == nil, sessions[index].sessionKind == .indoorCardio else { return false }
        } else if sessions.count >= 8 { return false }

        let seconds = max(1, result.elapsedSeconds)
        let distance = max(0, result.distanceKM)
        var detail = CardioSessionDetail(
            machine: machine, elapsedSeconds: seconds, distanceKM: distance, elevationGainMeters: 0,
            floors: 0, avgSpeedKMH: distance * 3600 / Double(seconds), avgInclinePercent: 0,
            estimatedCalories: max(0, result.energyKcal), avgHeartRate: result.averageHeartRate,
            caloriesMeasuredByWatch: result.energyKcal > 0
        )
        // BUILD213 #4：手机有氧页在「手表主导」时调过的坡度 / 速度和按它们算出的爬升、距离并进同一条记录。
        if let overlay = BojiWatchCardioOverlayStore.overlay(for: result.id) ?? BojiWatchCardioOverlayStore.overlay(for: result.sessionID) {
            detail = overlay.applied(to: detail)
        }
        let pauses = (result.pauseIntervals ?? []).compactMap { interval -> WorkoutPauseInterval? in
            let start = max(result.startedAt, interval.start)
            let stop = min(end, interval.end)
            return stop > start ? WorkoutPauseInterval(start: start, end: stop) : nil
        }
        var session = index.map { sessions[$0] } ?? WorkoutSession(id: result.id)
        session.startedAt = result.startedAt
        session.endedAt = end
        session.savedAt = end
        session.pauseIntervals = pauses.isEmpty ? nil : pauses
        session.sessionKind = .indoorCardio
        session.cardioDetail = detail
        session.watchImportID = result.id
        var set = detail.completedSet
        set.completedAt = end
        if let idx = exercises.firstIndex(where: { $0.workoutSessionID == result.id && $0.sets.contains { $0.cardioMachine == machine.rawValue } }) {
            guard exercises[idx].sets.count == 1, !exercises[idx].sets[0].validCompletion else { return false }
            set.id = exercises[idx].sets[0].id
            exercises[idx].sets = [set]
        } else {
            guard exercises.count < 30 else { return false }
            exercises.append(Exercise(name: machine.title, muscle: "有氧", sets: [set], libraryID: machine.libraryID,
                                      equipment: machine.title, workoutSessionID: result.id, origin: .imported))
        }
        if let index { sessions[index] = session } else { sessions.append(session) }
        workoutSessions = sessions
        if activeWorkoutSessionID == nil { activeWorkoutSessionID = result.id }
        WorkoutSessions.restoreActiveFields(&self)
        return true
    }
}


// MARK: - BUILD214：补记、标为没练

/// 补记页里勾选的一组（重量统一按 kg 存）。
struct BojiBackfillSetInput: Equatable {
    let exerciseID: UUID
    let setID: UUID
    var done: Bool
    var weightKG: Double
    var reps: Int
    var seconds: Int?
}

extension AppStore {
    /// 过去某天有安排但没练：标为没练 / 撤销。只改一个标记，不删安排，之后仍可补记。
    @discardableResult
    func setMissedMark(_ marked: Bool, on date: Date) -> Bool {
        guard ClubDates.key(date) < ClubDates.key(Date()) else { return false }
        return mutate(date) { $0.missedMarkedAt = marked ? Date() : nil }
    }

    /// 这一天当前这场是不是补记的。
    func isBackfilledSession(on date: Date, sessionID: UUID? = nil) -> Bool {
        let day = log(for: date)
        guard let id = sessionID ?? day.activeWorkoutSessionID else { return false }
        return day.workoutSessions?.first(where: { $0.id == id })?.backfilledAt != nil
    }

    /// BUILD217：整个草稿先在副本上校验，唯一一次落盘成功后再通知同步层。
    func saveBackfill(_ inputs: [BojiBackfillSetInput], exercises: [Exercise],
                      baseline: DayLog, owner: Int, separate: Bool,
                      on date: Date, start: Date, minutes: Int) -> Bool {
        guard editingAccountID == owner, canSave else { message = "账号已切换或暂时无法保存。"; return false }
        let original = log(for: date)
        guard BackfillTransaction.matches(baseline, original) else {
            message = "当天训练已经变化，请重新打开补记，已有记录未改动。"; return false
        }
        guard requireMemberWrite(.startWorkout, retry: {}) else { return false }
        if separate && !requireMemberWrite(.addWorkout, retry: {}) { return false }
        if exercises.contains(where: { ex in !original.exercises.contains { $0.id == ex.id } }),
           !requireMemberWrite(.addToPlan, retry: {}) { return false }
        do {
            let result = try BackfillTransaction.prepare(original: original, exercises: exercises,
                inputs: inputs, separate: separate, date: date, start: start, minutes: minutes)
            guard mutate(date, edit: { $0 = result.day }) else { return false }
            for change in result.changes {
                enqueueSetRecord(change.new, exerciseID: change.exercise, date: date,
                                 original: change.old, correcting: false)
            }
            enqueueTrainingFinishIfNeeded(for: date, now: result.end)
            return true
        } catch {
            message = error.localizedDescription
            return false
        }
    }
}

enum BackfillTransaction {
    struct Failure: LocalizedError {
        let reason: String
        var errorDescription: String? { reason }
    }
    struct Result {
        let day: DayLog
        let end: Date
        let changes: [(exercise: UUID, old: TrainingSet, new: TrainingSet)]
    }

    static func matches(_ before: DayLog, _ current: DayLog) -> Bool {
        // 饮食或体重同步不应使训练草稿失效。提交从最新的整日记录开始。
        before.activeWorkoutSessionID == current.activeWorkoutSessionID &&
        before.workoutSavedAt == current.workoutSavedAt &&
        before.workoutStartedAt == current.workoutStartedAt &&
        before.workoutEndedAt == current.workoutEndedAt &&
        before.trainingClearedAt == current.trainingClearedAt &&
        before.missedMarkedAt == current.missedMarkedAt &&
        before.plannedMoveDestination == current.plannedMoveDestination &&
        before._schedule_version == current._schedule_version &&
        (try? CloudMerge.same(before.workoutSessions, current.workoutSessions)) == true &&
        (try? CloudMerge.same(before.exercises, current.exercises)) == true
    }

    static func needsNewSession(_ day: DayLog, requested: Bool) -> Bool {
        let sessions = day.workoutSessions ?? []
        if sessions.isEmpty { return day.workoutSavedAt != nil || (requested && !day.exercises.isEmpty) }
        guard let active = sessions.first(where: { $0.id == day.activeWorkoutSessionID && $0.cancelledAt == nil })
        else { return true }
        return requested || active.savedAt != nil || day.workoutSavedAt != nil
    }

    static func prepare(original: DayLog, exercises: [Exercise], inputs: [BojiBackfillSetInput],
                        separate: Bool, date: Date, start: Date, minutes: Int, now: Date = Date()) throws -> Result {
        let calendar = ClubDates.calendar
        let floor = calendar.startOfDay(for: date)
        guard floor < calendar.startOfDay(for: now),
              let next = calendar.date(byAdding: .day, value: 1, to: floor) else {
            throw Failure(reason: "只能补记过去日期。")
        }
        let doneCount = inputs.filter(\.done).count
        guard doneCount > 0 else { throw Failure(reason: "至少勾选一组实际做过的训练。") }
        guard !original.hasUnconfirmedTraining,
              !(original.workoutStartedAt != nil && original.workoutSavedAt == nil && !original.trainingLog.exercises.isEmpty),
              !(original.workoutSessions ?? []).contains(where: { $0.cancelledAt == nil && $0.startedAt != nil && $0.savedAt == nil }) else {
            throw Failure(reason: "请先完成或确认当天的训练。")
        }
        guard separate == needsNewSession(original, requested: separate) else {
            throw Failure(reason: "已有记录需要另开一场补记。")
        }
        var day = original
        WorkoutSessions.initialize(&day)
        if separate {
            guard (day.workoutSessions?.count ?? 0) < 8 else { throw Failure(reason: "一天最多记录 8 场训练。") }
            let id = UUID()
            day.workoutSessions?.append(WorkoutSession(id: id))
            day.activeWorkoutSessionID = id
            day.linkedDeviceWorkoutID = nil
        }
        guard let session = day.activeWorkoutSessionID,
              let index = day.workoutSessions?.firstIndex(where: { $0.id == session && $0.cancelledAt == nil && $0.savedAt == nil }) else {
            throw Failure(reason: "训练场次已变化，请重新打开补记。")
        }
        let previous = separate ? [] : original.trainingLog.exercises
        let oldIDs = Set(previous.map(\.id))
        let allIDs = Set(original.exercises.map(\.id))
        let ids = Set(exercises.map(\.id))
        let setIDs = exercises.flatMap { $0.sets.map(\.id) }
        guard ids.count == exercises.count, ids.intersection(allIDs) == oldIDs,
              Set(setIDs).count == setIDs.count, setIDs.count == inputs.count,
              Set(inputs.map(\.setID)) == Set(setIDs),
              original.exercises.count - previous.count + exercises.count <= 30 else {
            throw Failure(reason: "请检查重复或缺失的动作和组，一天最多 30 个动作。")
        }
        let table = Dictionary(uniqueKeysWithValues: inputs.map { ($0.setID, $0) })
        let limit = next.addingTimeInterval(-60)
        let begin = min(max(start, floor), limit.addingTimeInterval(-60))
        let end = min(begin.addingTimeInterval(TimeInterval(max(1, min(720, minutes)) * 60)), limit)
        let step = end.timeIntervalSince(begin) / Double(doneCount + 1)
        var changes: [(exercise: UUID, old: TrainingSet, new: TrainingSet)] = []
        var order = 0
        for var exercise in exercises {
            if let old = previous.first(where: { $0.id == exercise.id }),
               !exercise.sets.map(\.id).starts(with: old.sets.map(\.id)) {
                throw Failure(reason: "原训练组已变化，请重新打开补记。")
            }
            guard exercise.sets.count <= 50 else { throw Failure(reason: "每个动作最多 50 组。") }
            exercise.workoutSessionID = session
            if !oldIDs.contains(exercise.id), exercise.origin == nil {
                exercise.origin = exercise.planID?.hasPrefix("pack-") == true ? .pack : .adhoc
            }
            for j in exercise.sets.indices {
                let old = exercise.sets[j]
                guard let input = table[old.id], input.exerciseID == exercise.id else {
                    throw Failure(reason: "动作与训练组不匹配。")
                }
                var set = old
                if input.done {
                    order += 1
                    if old.durationSeconds != nil {
                        guard let seconds = input.seconds, seconds > 0 else { throw Failure(reason: "请填写有效时长。") }
                        set.durationSeconds = seconds
                        set.reps = 0
                    } else {
                        guard input.reps > 0 else { throw Failure(reason: "请填写有效次数。") }
                        set.reps = input.reps
                        set.weight = input.weightKG
                        if set.isSplitSides {
                            set.leftWeight = input.weightKG; set.rightWeight = input.weightKG
                            set.leftReps = input.reps; set.rightReps = input.reps
                            set.leftCompleted = true; set.rightCompleted = true
                        }
                    }
                    set.completed = true
                    set.actualEntered = true
                    set.completedAt = begin.addingTimeInterval(step * Double(order))
                } else if set.completed {
                    set.completed = false
                    set.completedAt = nil
                    set.activeWorkSeconds = nil
                    set.actualRestSeconds = nil
                }
                guard RecordLimits.valid(set), set.validCompletion == input.done else {
                    throw Failure(reason: "训练数值超出记录范围，请检查重量、次数或时长。")
                }
                if set != old { changes.append((exercise.id, old, set)) }
                exercise.sets[j] = set
            }
            if let i = day.exercises.firstIndex(where: { $0.id == exercise.id }) {
                day.exercises[i] = exercise
            } else { day.exercises.append(exercise) }
        }
        day.workoutStartedAt = begin
        day.workoutEndedAt = end
        day.workoutSavedAt = end
        day.workoutSessions?[index].pauseIntervals = nil
        day.workoutSessions?[index].backfilledAt = now
        day.trainingClearedAt = nil
        day.missedMarkedAt = nil
        WorkoutSessions.synchronize(&day)
        guard day.activeWorkoutSessionID == session, day.workoutSavedAt != nil,
              day.trainingLog.completedSets == doneCount else {
            throw Failure(reason: "场次校验未通过，原记录已保留。")
        }
        return Result(day: day, end: end, changes: changes)
    }
}

extension AppStore {
    /// 先在局部副本变更，再由原有日志、备份及云同步链路一次提交。
    private func updateDiet218(_ date: Date, owner: Int, edit: (inout DietDay218) -> Bool) -> Bool {
        guard editingAccountID == owner, canSave, !ClubDates.isFuture(date) else {
            message = "账号或日期已变化，未保存。"; return false
        }
        guard requireMemberWrite(.logMeal, retry: {}) else { return false }
        let key = ClubDates.key(date)
        var data = state.days[key]?.diet218 ?? DietDay218()
        guard edit(&data), data.valid(key) else { message = "这条记录已变化或时间无效，请重新核对。"; return false }
        data.entries.sort { $0.id.uuidString < $1.id.uuidString }
        let previous = state
        state.days[key, default: DayLog()].diet218 = data
        guard persist(changedDates: [key]) else { state = previous; return false }
        WaterHealth218.shared.refresh(self)
        return true
    }
    func recordWater218(_ entry: Water218, on date: Date, owner: Int, replacing before: Water218? = nil) -> Bool {
        guard entry.deleted || (entry.time <= Date() && ClubDates.calendar.isDate(entry.time, inSameDayAs: date)) else {
            message = "请核对饮水时间，不能记录将来的时间。"; return false
        }
        return updateDiet218(date, owner: owner) { data in
            if let index = data.entries.firstIndex(where: { $0.id == entry.id }) {
                guard let before, data.entries[index] == before, !before.deleted else { return false }
                var changed = entry
                changed.updated = max(Date(), before.updated.addingTimeInterval(0.001))
                changed.revision = UUID()
                data.entries[index] = changed
            } else {
                guard before == nil, !entry.deleted else { return false }
                data.entries.append(entry)
            }
            return true
        }
    }

    /// BUILD219：安全生成落在 `date` 当天且不超当前时刻的饮水时间，兼容今日记录与历史补录。
    private func resolvedWaterTimestamp219(preferred: Date, on date: Date) -> Date? {
        let now = Date()
        guard !ClubDates.isFuture(date) else { return nil }
        if ClubDates.calendar.isDate(preferred, inSameDayAs: date), preferred <= now {
            return preferred
        }
        if ClubDates.calendar.isDateInToday(date) {
            return now
        }
        if let noon = DietClock218.time(720, on: date), noon <= now {
            return noon
        }
        let startOfDay = ClubDates.calendar.startOfDay(for: date)
        return startOfDay <= now ? startOfDay : nil
    }

    /// BUILD219：随餐联动写入一条饮水记录（按餐食 ID 派生稳定 ID，删餐或 6 秒撤销时自动一并清理）。
    @discardableResult
    func recordLinkedMealWater219(mealID: UUID, ml: Int, label: String?, time: Date, on date: Date) -> Bool {
        guard let owner = editingAccountID, (1...9999).contains(ml),
              let timestamp = resolvedWaterTimestamp219(preferred: time, on: date) else { return false }
        let key = ClubDates.key(date)
        let derived = Water218.derivedID(forMealID: mealID)
        let existing = state.days[key]?.diet218?.entries.first(where: { $0.id == derived })
        let finalID: UUID
        let before: Water218?
        if let existing {
            if existing.deleted {
                // 墓碑 ID 不可复用，改用新 UUID 写入
                finalID = UUID()
                before = nil
            } else {
                finalID = derived
                before = existing
            }
        } else {
            finalID = derived
            before = nil
        }
        let entry = Water218(
            id: finalID,
            ml: ml,
            time: timestamp,
            sourceLabel: Water218.sanitizedLabel(label)
        )
        return recordWater218(entry, on: date, owner: owner, replacing: before)
    }

    /// BUILD219：纯水（0 kcal）识别直达仅记入今日饮水（不占餐食时间轴），返回落库条目以支持 6 秒撤销。
    @discardableResult
    func recordPureWaterFromRecognition219(ml: Int, label: String?, time: Date, on date: Date) -> Water218? {
        guard let owner = editingAccountID, (1...9999).contains(ml),
              let timestamp = resolvedWaterTimestamp219(preferred: time, on: date) else { return nil }
        let entry = Water218(
            ml: ml,
            time: timestamp,
            sourceLabel: Water218.sanitizedLabel(label)
        )
        guard recordWater218(entry, on: date, owner: owner) else { return nil }
        return entry
    }
    func saveDietPlan218(_ proposed: DietPlan218, owner: Int, original: UUID?, day: String) -> Bool {
        let now = Date()
        let previous = state.days.filter { $0.key <= day && $0.value.diet218?.plan != nil }.max { $0.key < $1.key }?.value.diet218?.plan
        guard proposed.valid, day == ClubDates.key(now), previous?.revision == original else {
            message = "日期或计划已变化，或起止时间相同，请重新核对。"; return false
        }
        let saved = updateDiet218(now, owner: owner) { data in
            var plan = proposed
            plan.updated = max(now, (previous?.updated ?? .distantPast).addingTimeInterval(0.001))
            plan.revision = UUID()
            plan.zone = TimeZone.current.identifier
            data.plan = plan
            return true
        }
        return saved
    }
    /// 方案 A：在快捷饮水菜单选择新杯量时，同步记住为默认快捷杯量，保留全部其他计划与提醒设置不变。
    @discardableResult
    func updateDefaultWaterCup218(_ ml: Int, owner: Int) -> Bool {
        guard (1...9999).contains(ml) else { return false }
        let today = ClubDates.key(Date())
        let latest = state.days
            .filter { $0.key <= today && $0.value.diet218?.plan != nil }
            .max { $0.key < $1.key }?.value.diet218?.plan
        var draft = (latest?.valid == true ? latest : nil) ?? DietPlan218()
        if draft.cup == ml { return true }
        draft.cup = ml
        return saveDietPlan218(draft, owner: owner, original: latest?.revision, day: today)
    }
}

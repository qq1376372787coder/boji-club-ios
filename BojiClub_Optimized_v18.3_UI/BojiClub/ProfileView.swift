import SwiftUI
import UniformTypeIdentifiers
import PhotosUI
import UIKit

private struct CloudPhotoUsage: Decodable {
    // 服务端少给字段时不再整页解码失败，按 0 处理。
    let photo_bytes: Int64
    let photo_files: Int
    let photo_limit_bytes: Int64
    let photo_limit_files: Int
    enum CodingKeys: String, CodingKey { case photo_bytes, photo_files, photo_limit_bytes, photo_limit_files }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        photo_bytes = max(0, (try? c.decode(Int64.self, forKey: .photo_bytes)) ?? 0)
        photo_files = max(0, (try? c.decode(Int.self, forKey: .photo_files)) ?? 0)
        photo_limit_bytes = max(0, (try? c.decode(Int64.self, forKey: .photo_limit_bytes)) ?? 0)
        photo_limit_files = max(0, (try? c.decode(Int.self, forKey: .photo_limit_files)) ?? 0)
    }
}

struct CloudStorageUsageView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var account: AccountService
    @EnvironmentObject private var store: AppStore
    @State private var usage: CloudPhotoUsage?
    @State private var loading = false
    @State private var problem: String?

    var body: some View {
        ClubNavigationStack132 {
            List {
                // 1. 云端照片用量（对齐 Apple iCloud 设置原生分组样式）
                Section {
                    AppListRow(
                        symbol: "photo.on.rectangle",
                        title: "已上传照片",
                        showsChevron: false
                    ) {
                        if let usage {
                            Text("\(usage.photo_files) 张  \(Double(usage.photo_bytes) / 1048576, specifier: "%.1f") MB")
                                .font(.system(size: ListMetrics.trailingFontSize).monospacedDigit())
                                .foregroundStyle(BojiColor.textSecondary)
                        } else if loading {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Text("暂未读取")
                                .font(.system(size: ListMetrics.trailingFontSize))
                                .foregroundStyle(BojiColor.textTertiary)
                        }
                    }
                    .clubSettingsRowChrome()
                    .clubSettingsRowDivider()

                    if let usage, usage.photo_limit_bytes > 0 {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("空间额度")
                                    .font(.system(size: ListMetrics.titleFontSize))
                                    .foregroundStyle(BojiColor.textPrimary)
                                Spacer()
                                Text("\((Double(usage.photo_limit_bytes) / 1048576).formatted(.number.precision(.fractionLength(0)))) MB")
                                    .font(.system(size: ListMetrics.trailingFontSize).monospacedDigit())
                                    .foregroundStyle(BojiColor.textSecondary)
                            }
                            ProgressView(value: min(1, Double(usage.photo_bytes) / Double(usage.photo_limit_bytes)))
                                .tint(BojiColor.timerAccent)
                        }
                        .padding(.vertical, 8)
                        .clubSettingsRowChrome()
                        .clubSettingsRowDivider()
                    } else if usage != nil {
                        AppListRow(symbol: "infinity", title: "账号照片额度", showsChevron: false) {
                            Text("不设上限")
                                .font(.system(size: ListMetrics.trailingFontSize))
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                        .clubSettingsRowChrome()
                        .clubSettingsRowDivider()
                    }

                    Button {
                        BojiHaptics.tick()
                        Task { await refresh() }
                    } label: {
                        HStack(spacing: ListMetrics.iconTitleSpacing) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: ListMetrics.iconSize, weight: .medium))
                                .foregroundStyle(BojiColor.timerAccent)
                                .frame(width: ListMetrics.iconColumnWidth, height: ListMetrics.iconColumnWidth)
                            Text(loading ? "正在刷新用量…" : "刷新照片用量")
                                .font(.system(size: ListMetrics.titleFontSize, weight: .medium))
                                .foregroundStyle(loading ? BojiColor.textTertiary : BojiColor.timerAccent)
                            Spacer()
                        }
                        .frame(minHeight: ListMetrics.rowHeight)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.bojiTapRow)
                    .disabled(loading)
                    .clubSettingsRowChrome()
                    .listRowSeparator(.hidden)
                } header: {
                    Text("云端照片").textCase(nil)
                } footer: {
                    if let problem {
                        Text(problem)
                            .foregroundStyle(BojiSemantic.danger)
                    } else {
                        Text("单张云端 JPEG 附件上限 4 MB，必要时 App 会自动压缩后上传。")
                    }
                }

                // 2. 记录同步
                Section {
                    CloudSyncStatusView(monitor: store.syncStatusMonitor) { status in
                        VStack(spacing: 0) {
                            AppListRow(
                                symbol: "icloud",
                                title: "同步状态",
                                subtitle: store.mediaSyncMessage,
                                showsChevron: false
                            ) {
                                Text(status.label)
                                    .font(.system(size: ListMetrics.trailingFontSize))
                                    .foregroundStyle(BojiColor.textSecondary)
                                    .lineLimit(1)
                            }
                            .padding(.leading, ListMetrics.horizontalPadding)
                            .padding(.trailing, ListMetrics.rowTrailingInset)

                            AppListHairline()

                            Button {
                                BojiHaptics.tick()
                                Task { await store.syncNow() }
                            } label: {
                                HStack(spacing: ListMetrics.iconTitleSpacing) {
                                    Image(systemName: "icloud.and.arrow.up")
                                        .font(.system(size: ListMetrics.iconSize, weight: .medium))
                                        .foregroundStyle(status == .syncing ? BojiColor.textTertiary : BojiColor.timerAccent)
                                        .frame(width: ListMetrics.iconColumnWidth, height: ListMetrics.iconColumnWidth)
                                    Text(status == .syncing ? "正在同步…" : "立即同步")
                                        .font(.system(size: ListMetrics.titleFontSize, weight: .medium))
                                        .foregroundStyle(status == .syncing ? BojiColor.textTertiary : BojiColor.timerAccent)
                                    Spacer()
                                }
                                .frame(minHeight: ListMetrics.rowHeight)
                                .padding(.leading, ListMetrics.horizontalPadding)
                                .padding(.trailing, ListMetrics.rowTrailingInset)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.bojiTapRow)
                            .disabled(status == .syncing)
                        }
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)
                    }
                } header: {
                    Text("记录同步").textCase(nil)
                } footer: {
                    Text("训练、饮食与分析记录支持增量同步与云端备份。")
                }

                // 3. 备份与修复
                Section {
                    ClubSettingsLink(symbol: "arrow.triangle.2.circlepath", title: "待同步项目") {
                        ClubActionPreferencesView(pendingOnly132: true)
                    }
                    .clubSettingsRowDivider()

                    ClubSettingsLink(symbol: "externaldrive", title: "导出与备份") {
                        RecordArchiveView()
                    }
                    .clubSettingsRowDivider()

                    ClubSettingsLink(symbol: "square.and.arrow.down", title: "导入与修复记录") {
                        RecordRepairView()
                    }
                    .listRowSeparator(.hidden)
                } footer: {
                    Text("离线或上传失败时，原记录和照片仍留在手机。调整空间不会删掉已经上传的内容。")
                }
            }
            .clubSettingsListChrome()
            .listRowSeparator(.hidden)
            .navigationTitle("云端照片与同步")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { SheetOnlyDismissButton() } }
            .task { await refresh() }
        }
    }
    @MainActor private func refresh() async {
        guard !loading else { return }
        guard let id = account.user?.id else {
            // BUILD181：未登录时给出可见提示，不再静默返回导致「点了没反应」。
            problem = "请先登录，再刷新云端照片用量。"
            return
        }
        loading = true; problem = nil
        defer { loading = false }
        do {
            let response = try await account.cloudRequest(path: "/me/storage", expectedUserID: id)
            guard response.statusCode == 200 else {
                // 带上状态码，方便定位是服务端没有这个接口（404）、包太大（413）还是服务异常（5xx）。
                throw CloudSyncError.message("照片用量暂时无法读取（服务器返回 \(response.statusCode)），请稍后刷新。")
            }
            usage = try JSONDecoder().decode(CloudPhotoUsage.self, from: response.data)
        } catch is CancellationError {
            problem = "刷新已中断，请再试一次。"
        } catch { problem = AppErrorText.message(error) }
    }
}



struct NotificationSettingsView: View {
    @EnvironmentObject private var notifications: AppNotificationService
    @EnvironmentObject private var automation: ClubAutomationService
    @EnvironmentObject private var account: AccountService
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var showNotificationGuide = false

    var body: some View {
        ClubNavigationStack132 {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: ListMetrics.cardSpacing) {
                AppListCard {
                    ClubListActionRow(symbol: "bell", title: "通知权限",
                                      statusText: notifications.authorizationStatus == .authorized ? "已开启" : (notifications.authorizationStatus == .denied ? "已关闭" : "未设置")) {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                    AppListHairline()
                    if notifications.authorizationStatus == .denied {
                        ClubListActionRow(symbol: "gearshape", title: "前往设置，开启提醒") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                        }
                    } else {
                        ClubListActionRow(symbol: "checkmark.circle", title: "通知预览与快速设置",
                                          statusText: notifications.authorizationStatus == .authorized ? "已允许" : "去开启") {
                            showNotificationGuide = true
                        }
                    }
                }
                AppListCard {
                    ClubListToggleRow(symbol: "calendar.badge.clock", title: "训练日提醒",
                                      isOn: $notifications.trainingRemindersEnabled)
                    if notifications.trainingRemindersEnabled {
                        AppListHairline()
                        DatePicker("提醒时间", selection: trainingTime, displayedComponents: .hourAndMinute)
                            .font(.system(size: ListMetrics.titleFontSize))
                            .padding(.leading, ListMetrics.horizontalPadding)
                            .padding(.trailing, ListMetrics.horizontalPadding)
                            .frame(minHeight: ListMetrics.rowHeight)
                    }
                }
                AppListCard {
                    MealReminderSlotEditor(symbol: "sunrise", title: "早餐提醒", slot: $notifications.mealReminders.breakfast)
                    AppListHairline()
                    MealReminderSlotEditor(symbol: "sun.max", title: "午餐提醒", slot: $notifications.mealReminders.lunch)
                    AppListHairline()
                    MealReminderSlotEditor(symbol: "moon", title: "晚餐提醒", slot: $notifications.mealReminders.dinner)
                }
                Text("三餐时提醒记一下，记了就不再问")
                    .font(.caption)
                    .foregroundStyle(BojiColor.textSecondary)
                    .padding(.horizontal, ListMetrics.horizontalPadding)
                // BUILD178f #7：报告完成通知只在这里设置（原来「日报与周报」页还有一份一样的开关）。
                AppListCard {
                    ClubListToggleRow(symbol: "doc.text", title: "日报写好时通知我", isOn: $notifications.dailyReportEnabled)
                    AppListHairline()
                    ClubListToggleRow(symbol: "calendar", title: "周报写好时通知我", isOn: $notifications.weeklyReviewEnabled)
                }
                // BUILD178f #7：免打扰原来没有任何入口（默认 23:00–07:00 开着），
                // 选了 23:00 写日报的人，通知要到第二天 07:00 才收到，看起来像「设置不生效」。
                AppListCard {
                    ClubListToggleRow(symbol: "moon.zzz", title: "免打扰时段", subtitle: "这段时间写好的报告，等时段结束再通知", isOn: quietBinding(\.quietEnabled))
                    if automation.settings.quietEnabled {
                        AppListHairline()
                        quietPicker("开始", keyPath: \.quietStart, excluding: automation.settings.quietEnd)
                        AppListHairline()
                        quietPicker("结束", keyPath: \.quietEnd, excluding: automation.settings.quietStart)
                    }
                }
                if let conflict = quietConflictText {
                    Label(conflict, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.orange)
                        .padding(.horizontal, ListMetrics.horizontalPadding)
                }
                Text("这里管这台手机上的提醒，日报时间在「日报与周报」里改")
                    .font(.caption)
                    .foregroundStyle(BojiColor.textSecondary)
                    .padding(.horizontal, ListMetrics.horizontalPadding)
                }
                .padding(.vertical, ListMetrics.pageVerticalInset)
            }
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle("通知与提醒")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { SheetOnlyDismissButton() } }
            .sheet(isPresented: $showNotificationGuide) { BojiNotificationGuideSheet() }
            // 从系统设置开完通知回来，状态立刻更新（原来要重进页面）。
            .bojiOnChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await notifications.refreshAuthorizationStatus() } }
            }
        }
    }

    private func quietBinding<T>(_ keyPath: WritableKeyPath<ClubAutomationSettings, T>) -> Binding<T> {
        Binding(get: { automation.settings[keyPath: keyPath] }, set: { newValue in
            guard let owner = account.user?.id else { return }
            var next = automation.settings
            next[keyPath: keyPath] = newValue
            automation.update(next, expectedOwner: owner)
        })
    }

    private func quietPicker(_ title: String, keyPath: WritableKeyPath<ClubAutomationSettings, Int>, excluding: Int) -> some View {
        ClubListCustomRow {
            HStack {
                Text(title)
                    .font(.system(size: ListMetrics.titleFontSize))
                    .foregroundStyle(BojiColor.textPrimary)
                Spacer()
                Picker(title, selection: quietBinding(keyPath)) {
                    ForEach((0..<24).filter { $0 != excluding }, id: \.self) { Text(String(format: "%02d:00", $0)).tag($0) }
                }
                .pickerStyle(.menu)
            }
        }
    }

    /// 日报 / 周报的生成时间落在免打扰里时直接说清楚会晚到几点。
    private var quietConflictText: String? {
        let s = automation.settings
        guard s.quietEnabled else { return nil }
        func inQuiet(_ hour: Int) -> Bool {
            s.quietStart < s.quietEnd ? (s.quietStart..<s.quietEnd).contains(hour) : (hour >= s.quietStart || hour < s.quietEnd)
        }
        var parts: [String] = []
        if s.dailyEnabled, inQuiet(s.dailyHour) { parts.append("日报 \(String(format: "%02d:00", s.dailyHour))") }
        if s.weeklyEnabled, inQuiet(s.weeklyHour) { parts.append("周报 \(String(format: "%02d:00", s.weeklyHour))") }
        guard !parts.isEmpty else { return nil }
        return parts.joined(separator: "、") + " 在免打扰时段内：你设定的定时报告在 所选小时内生成仍会照常推送；训练与餐次等其他提醒仍遵守免打扰（至 \(String(format: "%02d:00", s.quietEnd))）。"
    }

    /// 训练提醒时间（时/分）与 Date 的双向转换。
    private var trainingTime: Binding<Date> {
        Binding(
            get: {
                var comps = DateComponents(); comps.hour = notifications.trainingReminderHour; comps.minute = notifications.trainingReminderMinute
                return Calendar.current.date(bySettingHour: comps.hour ?? 19, minute: comps.minute ?? 30, second: 0, of: Date()) ?? Date()
            },
            set: { date in
                let comps = Calendar.current.dateComponents([.hour, .minute], from: date)
                notifications.trainingReminderHour = comps.hour ?? 19
                notifications.trainingReminderMinute = comps.minute ?? 30
            }
        )
    }
}

/// 单个餐次提醒：开关＋时间。行高 52，开启后下方补一行时间。
private struct MealReminderSlotEditor: View {
    let symbol: String
    let title: String
    @Binding var slot: MealReminderSettings.Slot
    var body: some View {
        VStack(spacing: 0) {
            Toggle(isOn: $slot.enabled) {
                HStack(alignment: .center, spacing: ListMetrics.iconTitleSpacing) {
                    ClubAIIconTile(symbol: symbol)
                    Text(title)
                        .font(.system(size: ListMetrics.titleFontSize, weight: .regular))
                        .foregroundStyle(BojiColor.textPrimary)
                        .lineLimit(1)
                }
            }
            .tint(BojiColor.emerald)
            .frame(minHeight: ListMetrics.rowHeight)
            .padding(.leading, ListMetrics.horizontalPadding)
            .padding(.trailing, ListMetrics.horizontalPadding)
            if slot.enabled {
                DatePicker("提醒时间", selection: Binding(
                    get: {
                        Calendar.current.date(bySettingHour: slot.hour, minute: slot.minute, second: 0, of: Date()) ?? Date()
                    },
                    set: { date in
                        let comps = Calendar.current.dateComponents([.hour, .minute], from: date)
                        slot.hour = comps.hour ?? 8; slot.minute = comps.minute ?? 0
                    }), displayedComponents: .hourAndMinute)
                    .font(.system(size: ListMetrics.titleFontSize))
                    .padding(.leading, ListMetrics.horizontalPadding)
                    .padding(.trailing, ListMetrics.horizontalPadding)
                    .frame(minHeight: ListMetrics.rowHeight)
            }
        }
    }
}




struct RecordArchiveView: View {
    @State private var includePhotos = true
    @State private var showRepair = false
    var allowImport = true
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var month = ""
    @State private var file: URL?
    @State private var conflictFile: URL?
    @State private var busy = false
    @State private var error: String?
    @State private var importing = false
    @State private var importResult: String?
    var body: some View {
        ClubNavigationStack132 {
            List {
                Section {
                    DisclosureGroup("了解备份内容") {
                    Text("导出包含所选月份的训练、饮食、健康摘要、已完成 AI 结果和已下载的饮食照片。本机身体照片与健康来源缓存不包含在内。文件含个人信息，请保存在你信任的位置。")
                    Text("导出不会删除本机或云端记录。恢复只补回缺失的日期，不覆盖已有日期或手动删除的内容。旧版文件没有账号标记，请只导入你自己的备份。暂不提供删除式归档。")
                    }
                    Text("备份文件包含个人记录，请妥善保管。").font(.footnote).foregroundStyle(.secondary)
                }.font(.caption)
                Picker("月份", selection: $month) { ForEach(store.exportableMonths, id: \.self) { Text($0).tag($0) } }.disabled(busy)
                Button(busy ? "正在导出…" : "导出所选月份") {
                    busy = true; error = nil; file = nil
                    let exportingMonth = month
                    Task { defer { busy = false }; do {
                        let exported = try await store.exportMonth(exportingMonth, includePhotos: includePhotos)
                        guard month == exportingMonth else { return }; file = exported
                    } catch { self.error = AppErrorText.message(error) } }
                }.buttonStyle(PrimaryButton()).disabled(busy || month.isEmpty)
                if busy { ClubLoadingCard(title: "正在处理备份…", detail: "处理结束前请保持此页面打开。") }
                if let file {
                    ShareLink("另存／分享导出文件", item: file).buttonStyle(ClubActionButtonStyle(kind: .row))
                }
                if store.conflictNotice != nil {
                    Button("导出其他设备同时修改的备份") { do { conflictFile = try store.exportConflict() } catch { self.error = AppErrorText.message(error) } }.buttonStyle(ClubActionButtonStyle(kind: .row))
                }
                if let conflictFile { ShareLink("另存其他设备的备份", item: conflictFile).buttonStyle(ClubActionButtonStyle(kind: .row)) }
                if allowImport {
                    Button("从月度备份补回记录") { importing = true }.buttonStyle(ClubActionButtonStyle(kind: .row)).disabled(busy)
                }
                if let importResult { Text(importResult).foregroundStyle(.secondary) }
                if let error { Text(error).foregroundStyle(.red) }
                Section("备份选项") {
                    Toggle("导出时包含可用照片", isOn: $includePhotos)
                    Text("缺失或损坏的照片会被注明并跳过，文字记录仍能导出。关闭照片可以减小文件。导入支持最多 128 MB 的月度文件。").font(.caption).foregroundStyle(.secondary)
                    if let notice = store.exportNotice { Text(notice).font(.caption) }
                    Button("记录与照片修复") { showRepair = true }.buttonStyle(ClubActionButtonStyle(kind: .row))
                }
            }.clubManagementList132().clubListSurface().navigationTitle("导出与备份").navigationBarTitleDisplayMode(.inline)
            .bojiPush(isPresented: $showRepair) { RecordRepairView() }
            .onAppear { month = store.exportableMonths.first ?? "" }
            .bojiOnChange(of: month) { _, _ in file = nil }
            .toolbar { ToolbarItem(placement: .cancellationAction) { DismissButton().disabled(busy) } }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                switch result {
                case .success(let url):
                    busy = true; error = nil; importResult = nil
                    Task {
                        defer { busy = false }
                        do { importResult = try await store.importMonth(url) }
                        catch { self.error = AppErrorText.message(error) }
                    }
                case .failure(let error): self.error = AppErrorText.message(error)
                }
            }

        }
    }
}

// Membership-expired access has no editing bindings or routes to paid entry forms.






enum ClubAvatars {
    // BUILD179：默认头像换成 9 款 DiceBear「Thumbs」风格（CC0 1.0，可商用、无需署名），
    // 统一配了一套柔和品牌色，选择页正好 3×3。
    // 旧账号存的 avatar-01…06 原位换成新图；超出 9 的编号按序号取模，不会出现空头像。
    static let ids = (1...9).map { String(format: "avatar-%02d", $0) }
    static let names = ["开怀", "心动", "乐翻", "眨眼", "啵啵", "惬意", "元气", "淡定", "俏皮"]
    static func index(_ id: String?) -> Int {
        guard let raw = id, !raw.isEmpty else { return 0 }
        if let exact = ids.firstIndex(of: raw) { return exact }
        if let n = Int(raw.replacingOccurrences(of: "avatar-", with: "")), n > 0 {
            return (n - 1) % ids.count
        }
        return 0
    }
}

struct ClubAvatarView: View {
    let profile: MemberProfile
    var size: CGFloat = 60
    /// 外圈描边。默认 0.14 / 1pt（小尺寸头像要清晰圆界）；「我的」页 88pt 大头像传 0.06 / 0.5pt，靠投影立住。
    var ringOpacity: Double = 0.14
    var ringWidth: CGFloat = 1
    // BUILD178g：头像原来每次界面刷新都重新解码一次（名片、各页顶部都有），按内容缓存。
    private static let decoded: NSCache<NSData, UIImage> = {
        let c = NSCache<NSData, UIImage>()
        c.countLimit = 64
        c.totalCostLimit = 8 * 1024 * 1024
        return c
    }()
    private var customImage: UIImage? {
        guard let data = profile.avatarImage, data.count <= 32768 else { return nil }
        let key = data as NSData
        if let hit = Self.decoded.object(forKey: key) { return hit }
        guard let image = UIImage(data: data) else { return nil }
        Self.decoded.setObject(image, forKey: key)
        return image
    }
    var body: some View {
        Group {
            if let image = customImage { Image(uiImage: image).resizable().scaledToFill() }
            else { ClubAvatarArtwork(index: ClubAvatars.index(profile.avatarID)) }
        }.frame(width: size, height: size).clipShape(Circle())
            // 0.08 在浅色底上几乎看不见；提到 0.14 后 34pt 头像仍有清晰圆界。
            .overlay(Circle().strokeBorder(Color.primary.opacity(ringOpacity), lineWidth: ringWidth))
            .accessibilityLabel("\(profile.nickname)的头像")
    }
}

/// 头像配色表：深浅两套值都显式写出。原来 8 款主体是硬编码 RGB 单色，
/// 深色模式下不是糊进黑色背景就是刺眼；这里统一用 UIColor 动态解析，
/// Canvas 绘制时会按当前外观重新取值，8 款在深色下依然各自可辨。
private enum ClubAvatarPalette {
    static func of(_ variant: Int) -> (backdrop: [Color], primary: Color, secondary: Color, accent: Color) {
        switch variant {
        case 0:
            return ([tone((0.90, 0.93, 0.97), (0.20, 0.24, 0.30)),
                     tone((0.74, 0.82, 0.92), (0.10, 0.13, 0.18))],
                    tone((0.47, 0.58, 0.72), (0.42, 0.53, 0.68)),
                    tone((0.25, 0.31, 0.39), (0.13, 0.17, 0.23)),
                    tone((1, 1, 1), (0.94, 0.96, 1)))
        case 1:
            return ([tone((0.16, 0.17, 0.19), (0.22, 0.23, 0.26)),
                     tone((0.07, 0.08, 0.09), (0.10, 0.11, 0.13))],
                    tone((0.84, 0.72, 0.50), (0.93, 0.81, 0.57)),
                    tone((0.84, 0.72, 0.50), (0.93, 0.81, 0.57)),
                    tone((0.84, 0.72, 0.50), (0.93, 0.81, 0.57)))
        case 2:
            return ([tone((0.94, 0.96, 0.97), (0.10, 0.15, 0.19)),
                     tone((0.84, 0.90, 0.93), (0.05, 0.08, 0.11))],
                    tone((0.56, 0.71, 0.80), (0.40, 0.56, 0.66)),
                    tone((0.34, 0.52, 0.66), (0.30, 0.46, 0.60)),
                    tone((0.19, 0.33, 0.46), (0.62, 0.78, 0.88)))
        case 3:
            return ([tone((0.96, 0.93, 0.88), (0.18, 0.15, 0.13)),
                     tone((0.91, 0.85, 0.78), (0.11, 0.09, 0.08))],
                    tone((0.74, 0.42, 0.31), (0.80, 0.49, 0.37)),
                    tone((0.96, 0.91, 0.84), (0.50, 0.33, 0.28)),
                    tone((0.74, 0.42, 0.31), (0.80, 0.49, 0.37)))
        case 4:
            return ([tone((0.15, 0.24, 0.21), (0.13, 0.21, 0.18)),
                     tone((0.09, 0.16, 0.14), (0.06, 0.11, 0.09))],
                    tone((0.33, 0.55, 0.46), (0.45, 0.68, 0.58)),
                    tone((0.78, 0.89, 0.82), (0.88, 0.94, 0.90)),
                    tone((0.78, 0.89, 0.82), (0.88, 0.94, 0.90)))
        case 5:
            return ([tone((0.12, 0.15, 0.24), (0.10, 0.13, 0.21)),
                     tone((0.19, 0.25, 0.38), (0.16, 0.21, 0.32))],
                    tone((0.76, 0.84, 0.96), (0.88, 0.92, 0.99)),
                    tone((1, 1, 1), (1, 1, 1)),
                    tone((1, 1, 1), (1, 1, 1)))
        case 6:
            return ([tone((0.86, 0.90, 0.88), (0.14, 0.19, 0.18)),
                     tone((0.74, 0.82, 0.79), (0.09, 0.13, 0.12))],
                    tone((0.68, 0.78, 0.75), (0.26, 0.36, 0.34)),
                    tone((0.24, 0.36, 0.34), (0.79, 0.87, 0.84)),
                    tone((0.24, 0.36, 0.34), (0.79, 0.87, 0.84)))
        default:
            return ([tone((0.94, 0.94, 0.93), (0.13, 0.13, 0.14)),
                     tone((0.85, 0.85, 0.84), (0.07, 0.07, 0.08))],
                    tone((0.15, 0.16, 0.18), (0.90, 0.90, 0.92)),
                    tone((0.47, 0.58, 0.72), (0.55, 0.66, 0.80)),
                    tone((0.94, 0.94, 0.93), (0.10, 0.10, 0.11)))
        }
    }

    /// 同一组 RGB 在浅色/深色下各取一份，34pt 头像在黑色页面上才不会失去层次。
    private static func tone(_ light: (CGFloat, CGFloat, CGFloat), _ dark: (CGFloat, CGFloat, CGFloat), _ alpha: CGFloat = 1) -> Color {
        Color(uiColor: UIColor { traits in
            let picked = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: picked.0, green: picked.1, blue: picked.2, alpha: alpha)
        })
    }
}

/// 8 款独立设计的极简建筑与自然几何矢量头像（每款构图与材质意象完全不同，无 AI 点阵脸）。
/// 统一视觉语法：整圆渐变底 + 内缩到 0.86 的圆形画心 + 左上受光 + 内描边 + 外描边。
/// 之所以整体内缩：原来 04 的拱底、03 的波浪、08 的右栏都顶到 1.0h，被外层 Circle() 裁成
/// 一条直角边，看起来像没画完；内缩后任何 size 下形体都是完整的弧。
private struct ClubAvatarArtwork: View {
    let index: Int

    var body: some View {
        Image(String(format: "BojiAvatar%02d", index % ClubAvatars.ids.count + 1))
            .resizable()
            .interpolation(.high)
            .scaledToFill()
            .accessibilityHidden(true)
    }
}

struct MemberIdentityEditor: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var account: AccountService
    @Environment(\.dismiss) private var dismiss
    @State private var profile = MemberProfile()
    @State private var owner: Int?
    @State private var photoItem: PhotosPickerItem?
    @State private var crop: AvatarCropInput?
    @State private var error: String?
    @State private var saving = false
    @State private var readingPhoto = false
    @State private var loadedIdentity = false
    @State private var photoTicket = UUID()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    BojiGlassCard(padding: 20) {
                        VStack(spacing: 12) {
                            ClubAvatarView(profile: profile, size: 96)
                            TextField("输入昵称（2–20 个字符）", text: $profile.nickname)
                                .font(.headline)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .frame(maxWidth: .infinity)
                    }

                    BojiGlassCard(padding: 16) {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("选一个头像")
                                .font(.subheadline.weight(.semibold))
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 16) {
                                ForEach(Array(ClubAvatars.ids.enumerated()), id: \.element) { index, id in
                                    let isSelected = profile.avatarImage == nil && (profile.avatarID ?? "avatar-01") == id
                                    Button {
                                        BojiHaptics.tick()
                                        profile.avatarID = id
                                        profile.avatarImage = nil
                                    } label: {
                                        VStack(spacing: 6) {
                                            ClubAvatarView(profile: avatarProfile(id), size: 72)
                                                .overlay(
                                                    Circle().stroke(isSelected ? ClubBrand.accent : .clear, lineWidth: 2.5)
                                                )
                                            Text(ClubAvatars.names[index])
                                                .font(.caption2.weight(isSelected ? .semibold : .regular))
                                                .foregroundStyle(isSelected ? .primary : .secondary)
                                                .lineLimit(1)
                                        }
                                    }
                                    .buttonStyle(ClubMotionButton())
                                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                                }
                            }
                            PhotosPicker(selection: $photoItem, matching: .images) {
                                Label("从相册裁剪上传", systemImage: "photo.on.rectangle.angled")
                                    .font(.subheadline.weight(.medium))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 11)
                                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(.bojiTap)
                            .disabled(readingPhoto || saving)
                            // BUILD180：默认头像素材署名（CC0 不要求署名，我们仍注明来源）。
                            Text("默认头像：DiceBear「Thumbs」，CC0 1.0")
                                .font(.caption2)
                                .foregroundStyle(BojiColor.textTertiary)
                                .frame(maxWidth: .infinity, alignment: .center)
                                .accessibilityLabel("默认头像素材来自 DiceBear Thumbs，CC0 1.0 授权")
                        }
                    }

                    if readingPhoto { ClubLoadingCard(title: "正在读取照片…") }
                    if saving { ClubLoadingCard(title: "正在保存头像与昵称…") }
                    if let error {
                        Text(error).font(.caption).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Text("头像与昵称将用于会员档案与训练分享卡片，并随账号云端同步。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }
            .disabled(saving || readingPhoto)
            .background(Color.appBackground)
            .navigationTitle("头像与昵称")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) { Button("保存", action: save).disabled(saving || readingPhoto) }
            }
            .onAppear {
                guard !loadedIdentity else { return }
                loadedIdentity = true; owner = store.editingAccountID; profile = store.state.profile
            }
            .task(id: photoItem) {
                guard let selected = photoItem else { return }
                let ticket = UUID(); photoTicket = ticket; readingPhoto = true; error = nil
                defer { if photoTicket == ticket { readingPhoto = false } }
                do {
                    guard let data = try await selected.loadTransferable(type: Data.self), let image = await ClubImage.preview(data, pixels: 900) else { throw AccountError.message("照片未能读取，请换一张。") }
                    guard !Task.isCancelled, photoTicket == ticket, owner == store.editingAccountID else { return }
                    crop = AvatarCropInput(image: image)
                } catch { if !Task.isCancelled, photoTicket == ticket { self.error = AppErrorText.message(error) } }
            }
            .sheet(item: $crop, onDismiss: { photoItem = nil }) { input in
                AvatarCropEditor(image: input.image) { data in profile.avatarImage = data; profile.avatarID = nil }
            }
            .bojiOnChange(of: store.editingAccountID) { _, _ in dismiss() }
            .clubKeyboardDone()
        }
        .interactiveDismissDisabled(saving)
    }
    private func avatarProfile(_ id: String) -> MemberProfile {
        var value = profile; value.avatarID = id; value.avatarImage = nil; return value
    }
    private func save() {
        guard owner != nil, owner == store.editingAccountID else { return }
        profile.nickname = profile.nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (2...20).contains(profile.nickname.count) else { error = "请填写2—20个字符的昵称。"; return }
        guard (profile.avatarImage?.count ?? 0) <= 32768 else { error = "头像过大，请重新选择。"; return }
        // Merge into the latest body / training profile; identity editing must
        // not overwrite concurrent changes to goals or the user's schedule.
        var current = store.state.profile
        current.identityVersion = 1
        current.nickname = profile.nickname; current.avatarID = profile.avatarID; current.avatarImage = profile.avatarImage
        guard store.saveProfile(current) else { error = store.takeMessage(); return }
        saving = true
        Task {
            defer { saving = false }
            do {
                guard owner == store.editingAccountID, owner == account.user?.id, !Task.isCancelled else { return }
                try await account.saveOnboarding(profile: current, planMode: account.user?.planMode ?? "generate_plan")
                guard owner == store.editingAccountID else { return }; dismiss()
            } catch {
                guard owner == store.editingAccountID else { return }
                self.error = "已保存在本机，账号昵称暂未更新。联网后可再次点保存：" + AppErrorText.message(error)
            }
        }
    }
}

private struct AvatarCropInput: Identifiable { let id = UUID(); let image: UIImage }
private struct AvatarCropEditor: View {
    let image: UIImage
    let save: (Data) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var zoom = 1.0
    @State private var offset = CGSize.zero
    @GestureState private var drag = CGSize.zero
    @State private var error: String?
    private var baseScale: CGFloat { 240 / min(image.size.width, image.size.height) }
    private var drawingSize: CGSize { CGSize(width: image.size.width * baseScale * zoom, height: image.size.height * baseScale * zoom) }
    private func clamped(_ raw: CGSize) -> CGSize {
        let size = drawingSize
        return CGSize(width: min(max(raw.width, -(size.width - 240) / 2), (size.width - 240) / 2), height: min(max(raw.height, -(size.height - 240) / 2), (size.height - 240) / 2))
    }
    var body: some View {
        ClubNavigationStack132 {
            VStack(spacing: 28) {
                Text("拖动照片调整位置").bojiFont(.cardTitle).foregroundStyle(BojiColor.textPrimary)
                let position = clamped(CGSize(width: offset.width + drag.width, height: offset.height + drag.height))
                Image(uiImage: image).resizable().frame(width: drawingSize.width, height: drawingSize.height)
                    .offset(x: position.width, y: position.height).frame(width: 240, height: 240).clipShape(Circle())
                    .contentShape(Circle()).gesture(DragGesture().updating($drag) { value, state, _ in state = value.translation }.onEnded { value in offset = clamped(CGSize(width: offset.width + value.translation.width, height: offset.height + value.translation.height)) })
                Slider(value: $zoom, in: 1...3).accessibilityLabel("头像缩放").bojiOnChange(of: zoom) { _, _ in offset = clamped(offset) }
                if let error { Text(error).foregroundStyle(.red) }
                Button("使用这张头像") { render() }.buttonStyle(PrimaryButton())
                Spacer()
            }.padding(28).navigationTitle("裁剪头像").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
        }
    }
    private func render() {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        let size = drawingSize; let position = clamped(offset); let ratio = 256.0 / 240
        let cropped = UIGraphicsImageRenderer(size: CGSize(width: 256, height: 256), format: format).image { context in
            UIColor.white.setFill(); context.fill(CGRect(x: 0, y: 0, width: 256, height: 256))
            image.draw(in: CGRect(x: ((240 - size.width) / 2 + position.width) * ratio, y: ((240 - size.height) / 2 + position.height) * ratio, width: size.width * ratio, height: size.height * ratio))
        }
        for quality in [0.8, 0.65, 0.5, 0.35, 0.2] {
            if let data = cropped.jpegData(compressionQuality: quality), data.count <= 32768 { save(data); dismiss(); return }
        }
        error = "这张照片压缩后仍然过大，请选择另一张。"
    }
}

#if DEBUG
#endif


struct ClubActionPreferencesView: View {
    var pendingOnly132 = false
    @EnvironmentObject private var account: AccountService
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var health: HealthDataService
    @Environment(\.dismiss) private var dismiss
    @State private var fast = false
    @State private var unit = "kg"
    @State private var zone = TimeZone.current.identifier
    @State private var proactive = true
    @State private var loaded = false
    @State private var busy = false
    @State private var error: String?
    @State private var cloudChoice: String?
    @AppStorage(BojiStrengthEnergy.writeSettingKey) private var writeStrengthEnergy = true
    var body: some View {
        ClubNavigationStack132 {
            Form {
                if !pendingOnly132 {
                Section("主动学习") {
                    Toggle("允许从我的记录中学习偏好并生成主动建议", isOn: $proactive)
                    Text("关掉后不再记新的偏好，已有的仍会用").font(.footnote).foregroundStyle(.secondary)
                }
                Section("AI 记录授权") {
                    Toggle("明确的体重和饮食记录可快速保存", isOn: $fast)
                    Text("简单的记录直接存，改期和换计划仍要确认").font(.footnote).foregroundStyle(.secondary)
                    Picker("未说明单位时使用", selection: $unit) { Text("公斤 kg").tag("kg"); Text("磅 lb").tag("lb") }
                    Text("当前时区：" + zone).font(.footnote)
                    Button(busy ? "正在保存…" : "保存设置") { Task { await save() } }.disabled(!loaded || busy)
                }
                Section("Apple 健康") {
                    Toggle("手动记录的体重、体脂率、腰围写入 Apple 健康", isOn: Binding(get: { health.writeWeightsEnabled }, set: { value in Task { await health.setWeightWritingEnabled(value) } }))
                    // BUILD178d：没戴手表时，力量训练的估算消耗是否写入「活动能量」。
                    Toggle("没戴手表时写入力量训练估算消耗", isOn: $writeStrengthEnergy)
                    Text("没有手表记录时按时长和体重估算，写入 Apple 健康")
                        .font(.footnote).foregroundStyle(.secondary)
                    Text("此选项单独申请系统写入权限。读取到的健康样本仍需在健康确认页明确分享后才保存到云端。").font(.footnote).foregroundStyle(.secondary)
                }
                }
                if pendingOnly132 {
                Section("未上传的修改") {
                    if store.pendingDomainCommands.isEmpty { Text("没有待处理的操作") }
                    ForEach(store.pendingDomainCommands, id: \.commandID) { item in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(item.type).font(.headline)
                            if let message = item.lastError { Text(message).font(.subheadline).foregroundStyle(.secondary) }
                            Text("已尝试 \(item.attempts) 次；重试保持原操作编号。").font(.caption)
                            Button("重试这笔操作") { store.retryDomainCommand(item.commandID) }
                            if item.blocked == true { Button("改用该日云端内容…", role: .destructive) { cloudChoice = item.commandID } }
                        }
                    }
                }
                }
                if let error { Section { Text(error).foregroundStyle(.secondary) } }
            }.clubManagementList132().navigationTitle(pendingOnly132 ? "待同步项目" : "AI 记录与授权")
                .toolbar { ToolbarItem(placement: .cancellationAction) { DismissButton() } }
                .task { if !pendingOnly132 { await load() } }
                .confirmationDialog("改用该日云端记录？", isPresented: Binding(get: { cloudChoice != nil }, set: { if !$0 { cloudChoice = nil } }), titleVisibility: .visible) {
                    Button("备份手机记录并使用账号中的版本", role: .destructive) { if let id = cloudChoice { Task { await store.useCloudDomainDay(id); cloudChoice = nil } } }
                    Button("取消", role: .cancel) { cloudChoice = nil }
                } message: { Text("该日的未同步本机内容会保存为恢复备份，再读取云端内容；其他日期不变。") }
        }
    }
    private func load() async {
        guard let owner = account.user?.id, !account.isPreviewAccount else { error = "真实账号登录后可以管理行动授权。"; return }
        do {
            let response = try await account.proposalRequest(path: "/me/ai/action-preferences", method: "GET", body: nil, expectedUserID: owner)
            guard response.statusCode == 200 else { throw AIClientError.message("行动设置暂未取得。") }
            let p = try JSONDecoder().decode(ActionPreferences.self, from: response.data)
            guard account.user?.id == owner else { return }
            fast = p.fast_records; unit = p.weight_unit; zone = TimeZone.current.identifier; proactive = p.proactive_learning ?? true; loaded = true
        } catch { self.error = AppErrorText.message(error) }
    }
    private func save() async {
        guard let owner = account.user?.id else { return }; busy = true; defer { busy = false }
        do {
            let body = try JSONEncoder().encode(ActionPreferences(fast_records: fast, time_zone: zone, weight_unit: unit, proactive_learning: proactive))
            let response = try await account.proposalRequest(path: "/me/ai/action-preferences", method: "PUT", body: body, expectedUserID: owner)
            guard response.statusCode == 200 else { throw AIClientError.message("设置未保存，请重试。") }
            error = "设置已保存。"
        } catch { self.error = AppErrorText.message(error) }
    }
    private struct ActionPreferences: Codable { var fast_records: Bool; var time_zone: String; var weight_unit: String; var proactive_learning: Bool? }
}

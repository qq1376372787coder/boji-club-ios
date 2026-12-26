import SwiftUI
import PhotosUI

struct RecordRepairView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var owner: Int?
    @State private var exportURL: URL?
    @State private var feedback: String?
    @State private var busy = false
    @State private var retryingPhotos = false
    @State private var confirmLocal = false
    @State private var confirmCloud = false
    @State private var deleting: PhotoSyncIssue?
    @State private var replacing: PhotoSyncIssue?
    @State private var selection: PhotosPickerItem?
    @State private var showPhotoPicker = false
    private var ownsAccount: Bool { owner != nil && owner == store.editingAccountID }
    private var hasUploadPhotoIssues: Bool { store.photoSyncIssues.contains { !$0.isDownload } }
    private var hasDownloadPhotoIssues: Bool { store.photoSyncIssues.contains { $0.isDownload } }
    private var onlyDownloadPhotoIssues: Bool { hasDownloadPhotoIssues && !hasUploadPhotoIssues }
    private var photoRetryButtonTitle: String {
        if onlyDownloadPhotoIssues { return "立即重新下载" }
        return hasDownloadPhotoIssues ? "立即重新同步" : "立即重新上传"
    }
    private var photoRetryingLabel: String {
        if onlyDownloadPhotoIssues { return "正在重新下载…" }
        return hasDownloadPhotoIssues ? "正在重新同步…" : "正在重新上传…"
    }
    private var photoSyncSectionSubtitle: String {
        if onlyDownloadPhotoIssues {
            return "饮食文字、热量和训练记录均已安全保存；以下餐食照片已在云端，仅需重新下载到本机。"
        }
        if hasDownloadPhotoIssues {
            return "饮食文字、热量和训练记录均已安全保存在本机；以下餐食照片尚未完成上传或下载。"
        }
        return "饮食文字、热量和训练记录均已安全保存在本机；仅以下餐食图片尚未传完。"
    }
    var body: some View {
        ClubNavigationStack132 {
            List {
                if let recovery = store.localRecovery {
                    Section("本机记录恢复") {
                        Text(recovery.detail)
                        Text("可读取日志 \(recovery.readableEntries) 条  无法读取 \(recovery.unreadableEntries) 条").font(.caption)
                        Button("先导出原文件") { perform { exportURL = try store.exportRecoveryFiles(); feedback = "包含个人记录，请保存到你信任的位置。这个文件用于排查恢复，不能作为普通月度备份导入。" } }.buttonStyle(ClubActionButtonStyle(kind: .row))
                        if let exportURL { ShareLink("保存恢复文件", item: exportURL).buttonStyle(ClubActionButtonStyle(kind: .row)) }
                        Button("重新读取本机记录") {
                            if store.retryLocalRecords() {
                                BojiHaptics.success()
                                BojiToastCenter.shared.show("本机记录已恢复")
                                feedback = "本机记录已恢复。"
                                if store.photoSyncIssues.isEmpty && store.mediaCleanupNotice == nil {
                                    dismiss()
                                }
                            } else {
                                feedback = store.takeMessage()
                            }
                        }.buttonStyle(ClubActionButtonStyle(kind: .row))
                        if recovery.snapshotReadable { Button("恢复已整理的可读内容") { confirmLocal = true }.buttonStyle(ClubActionButtonStyle(kind: .row)) }
                        Button("使用云端副本恢复") { confirmCloud = true }.buttonStyle(ClubActionButtonStyle(kind: .row))
                        Text("恢复前会另存原文件副本。无法读取或尚未同步的修改可能不在恢复结果中，请先备份再选择。").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if let notice = store.mediaCleanupNotice {
                    Section("附件清理") {
                        Text(notice).font(.subheadline)
                        Button("重试本机照片清理") { store.retryPhotoCleanup() }.buttonStyle(ClubActionButtonStyle(kind: .row))
                    }
                }
                Section("照片同步") {
                    Text(photoSyncSectionSubtitle).font(.subheadline).foregroundStyle(BojiColor.textSecondary)
                    if store.photoSyncIssues.isEmpty {
                        Label("所有照片已同步完成", systemImage: "checkmark.circle.fill")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(BojiSemantic.success)
                    } else {
                        Button {
                            BojiHaptics.light()
                            retryingPhotos = true
                            let wasOnlyDownload = onlyDownloadPhotoIssues
                            let hadDownload = hasDownloadPhotoIssues
                            let queuedNow = store.retryPhotos()
                            if store.photoSyncIssues.isEmpty {
                                retryingPhotos = false
                                feedback = "所有照片均已正常，无需重新处理。"
                            } else if wasOnlyDownload {
                                feedback = queuedNow ? "已开始重新下载照片，完成后会自动消失。" : "当前正在同步，本轮结束后会自动重新下载照片。"
                            } else if hadDownload {
                                feedback = queuedNow ? "已开始重新同步照片，完成后会自动消失。" : "当前正在同步，本轮结束后会自动重新同步照片。"
                            } else {
                                feedback = queuedNow ? "已开始重新上传照片，完成后会自动消失。" : "当前正在同步，本轮结束后会自动重新上传照片。"
                            }
                        } label: {
                            let uploading = retryingPhotos || (store.mediaSyncMessage?.contains("分开同步") == true)
                            if uploading {
                                HStack(spacing: 8) {
                                    ProgressView().controlSize(.small).tint(BojiColor.invertedInk)
                                    Text(photoRetryingLabel)
                                }
                            } else {
                                Label("\(photoRetryButtonTitle)（\(store.photoSyncIssues.count) 张）", systemImage: "arrow.clockwise")
                            }
                        }
                        .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .regular, fillsWidth: true))
                        .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))

                        ForEach(store.photoSyncIssues) { issue in
                            let isNetworkGlitch = issue.detail.contains("响应较慢") || issue.detail.contains("网络") || issue.detail.contains("稍后") || issue.detail.contains("超时")
                            VStack(alignment: .leading, spacing: 8) {
                                Text("\(issue.dateKey)  \(issue.mealName)")
                                    .bojiFont(.cardTitle)
                                    .foregroundStyle(BojiColor.textPrimary)
                                Text(isNetworkGlitch ? "\(issue.detail)（点上方「\(photoRetryButtonTitle)」即可，无需删图）" : issue.detail)
                                    .font(.caption)
                                    .foregroundStyle(BojiColor.textSecondary)
                                HStack(spacing: 12) {
                                    Button("重新选图") { replacing = issue; selection = nil; showPhotoPicker = true }
                                        .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .small, fillsWidth: true))
                                    Button("仅移除照片", role: .destructive) { deleting = issue }
                                        .buttonStyle(BojiCanonicalButtonStyle(kind: .destructive, size: .small, fillsWidth: true))
                                }
                                .padding(.top, 2)
                            }.padding(.vertical, BojiSpace.tight)
                        }
                    }
                }
                if busy { Section { ClubLoadingCard(title: "正在处理，原记录已保留…") } }
                if let feedback { Section { Text(feedback).font(.subheadline).textSelection(.enabled) } }
            }.clubListSurface().disabled(busy || !ownsAccount)
                .navigationTitle("记录与照片修复").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { DismissButton().disabled(busy) } }
                .onAppear {
                    owner = store.editingAccountID
                    store.pruneResolvedPhotoIssuesIfUnlocked()
                }
                .bojiOnChange(of: store.editingAccountID) { _, id in if id != owner { dismiss() } }
                .bojiOnChange(of: store.mediaSyncMessage) { _, msg in
                    if retryingPhotos && (msg == nil || msg?.contains("分开同步") != true) {
                        retryingPhotos = false
                    }
                }
                .task(id: retryingPhotos) {
                    guard retryingPhotos else { return }
                    try? await Task.sleep(for: .seconds(5))
                    if !Task.isCancelled && store.mediaSyncMessage?.contains("分开同步") != true {
                        retryingPhotos = false
                    }
                }
                .bojiOnChange(of: store.photoSyncIssues.count) { oldCount, newCount in
                    retryingPhotos = false
                    if oldCount > 0 && newCount == 0 && store.localRecovery == nil && store.mediaCleanupNotice == nil {
                        BojiHaptics.success()
                        BojiToastCenter.shared.show("餐食照片已同步完成")
                        dismiss()
                    }
                }
                .confirmationDialog("恢复可读内容？", isPresented: $confirmLocal, titleVisibility: .visible) {
                    Button("备份原文件并恢复") { perform { try store.restoreReadableRecords(); feedback = "可读取内容已恢复，请核对最近的记录。" } }
                } message: { Text("无法读取条目中的修改可能缺失。原文件会另存为恢复副本。") }
                .confirmationDialog("使用云端副本恢复？", isPresented: $confirmCloud, titleVisibility: .visible) {
                    Button("备份原文件并恢复云端副本") {
                        guard ownsAccount, !busy else { return }; busy = true
                        Task {
                            defer { busy = false }
                            do { try await store.restoreCloudRecords(); if ownsAccount { feedback = "云端记录已恢复，照片会继续下载。请核对最近的记录。" } }
                            catch { if ownsAccount { feedback = AppErrorText.message(error) } }
                        }
                    }
                } message: { Text("尚未上传的本机修改可能不在云端副本中，恢复前会保留原文件。") }
                .confirmationDialog("移除这张照片？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
                    Button("仅移除附件", role: .destructive) {
                        if ownsAccount, let issue = deleting { feedback = store.removeBrokenPhoto(issue) ? "照片附件已移除，饮食记录保留。" : store.takeMessage() }
                        deleting = nil
                    }
                } message: { Text("食物、份量和营养数字保留；同步后其他设备的这张附件也会移除。") }
                .photosPicker(isPresented: $showPhotoPicker, selection: $selection, matching: .images)
                .task(id: selection) {
                    guard ownsAccount, let selected = selection, let issue = replacing, !busy else { return }
                    busy = true; defer { busy = false }
                    do {
                        guard let data = try await selected.loadTransferable(type: Data.self), ownsAccount else { return }
                        try await store.replaceBrokenPhoto(issue, data: data)
                        if ownsAccount { feedback = "照片已替换并压缩，联网后继续同步。" }
                    } catch { if ownsAccount { feedback = AppErrorText.message(error) } }
                }
        }
    }
    private func perform(_ action: () throws -> Void) {
        guard ownsAccount, !busy else { return }
        do { try action() } catch { feedback = AppErrorText.message(error) }
    }
}

struct TCXPreviewView: View {
    let inspection: TCXInspection
    let confirm: () throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var feedback: String?
    var body: some View {
        ClubNavigationStack132 {
            List {
                Section("导入预览") {
                    Text("可用 \(inspection.workouts.count) 条  跳过 \(inspection.skippedCount) 条").bojiFont(.cardTitle).foregroundStyle(BojiColor.textPrimary)
                    Text("确认后才会写入，重复运动不会重复保存。不读取 GPS，运动热量不叠加到全天活动能量。").font(.subheadline)
                    ForEach(inspection.skipped.keys.sorted(), id: \.self) { reason in Text("\(reason)：\(inspection.skipped[reason] ?? 0) 条").font(.caption) }
                }
                Section("有效运动") {
                    ForEach(inspection.workouts) { workout in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(workout.name).bojiFont(.cardTitle).foregroundStyle(BojiColor.textPrimary)
                            Text("\(workout.start.formatted(date: .abbreviated, time: .shortened))  \(Int(workout.minutes)) 分钟").font(.caption)
                        }
                    }
                }
                if let feedback { Section { Text(feedback).foregroundStyle(.red) } }
                Section {
                    Button("确认导入有效记录") { do { try confirm(); dismiss() } catch { feedback = AppErrorText.message(error) } }
                        .buttonStyle(PrimaryButton()).disabled(inspection.workouts.isEmpty)
                }
            }.clubListSurface().navigationTitle("核对运动文件").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
        }
    }
}

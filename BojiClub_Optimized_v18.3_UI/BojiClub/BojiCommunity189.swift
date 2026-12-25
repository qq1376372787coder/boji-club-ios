import SwiftUI
import UIKit

// MARK: - BUILD189 #4 社区：不做广场，做「一起练的人」
//
// 三样：搭子小队（2–6 人，盖章为主）、抄作业（分享 App 生成的作品，别人一键抄）、漂流手账（每周日交换一页手账）。
// 用户能写的文字、能发的图都先过服务端审核：pending（审核中，仅自己可见）/ blocked（显示原因类别）/ published。
// 刻意不做：无限下拉的公开信息流、粉丝数、点赞数、私信。
// 网络层用 BojiSocialAPI189（BojiSeason189.swift），接口没上线时页面显示「即将开放」。

// MARK: 审核

struct BojiModeration189: Decodable, Equatable {
    let status: String
    let reasonCategory: String?
    let appealStatus: String?
    enum CodingKeys: String, CodingKey { case status; case reasonCategory = "reason_category"; case appealStatus = "appeal_status" }
    var isPublished: Bool { status == "published" }
}

struct BojiReportReason189: Identifiable {
    let code: String
    let title: String
    var id: String { code }
    static let all: [BojiReportReason189] = [
        BojiReportReason189(code: "spam", title: "广告或引流"),
        BojiReportReason189(code: "abuse", title: "不友善 / 骚扰"),
        BojiReportReason189(code: "sexual", title: "低俗内容"),
        BojiReportReason189(code: "unsafe", title: "危险的训练或饮食建议"),
        BojiReportReason189(code: "privacy", title: "泄露隐私"),
        BojiReportReason189(code: "other", title: "其他")
    ]
}

struct BojiModerationTarget189: Encodable {
    let contentType: String
    let contentID: String
    let reason: String
    enum CodingKeys: String, CodingKey { case reason; case contentType = "content_type"; case contentID = "content_id" }
}

/// 别人的内容上的举报入口。
struct BojiReportButton189: View {
    let contentType: String
    let contentID: String
    @EnvironmentObject private var account: AccountService
    @State private var asking = false
    @State private var confirmingBlock = false
    @State private var result: String?

    var body: some View {
        Button {
            asking = true
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 32, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(BojiColor.textTertiary)
        .accessibilityLabel("举报")
        .confirmationDialog("举报这条内容", isPresented: $asking, titleVisibility: .visible) {
            ForEach(BojiReportReason189.all) { reason in
                Button(reason.title) { send(reason.code) }
            }
            // BUILD189：App Store 审核 1.2 要求能拉黑。拉黑后双方互相看不到对方的内容。
            Button("拉黑这个人", role: .destructive) { confirmingBlock = true }
            Button("取消", role: .cancel) {}
        }
        .alert("拉黑这个人？", isPresented: $confirmingBlock) {
            Button("拉黑", role: .destructive) { block() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("拉黑后，你们在评论、小队、抄作业和漂流手账里都看不到对方的内容。")
        }
        .alert(result ?? "", isPresented: Binding(get: { result != nil }, set: { if !$0 { result = nil } })) {
            Button("好", role: .cancel) {}
        }
    }

    private func send(_ code: String) {
        let body = BojiModerationTarget189(contentType: contentType, contentID: contentID, reason: code)
        Task {
            let outcome = await BojiSocialAPI189.send(BojiOK189.self, account: account, path: "/moderation/report", method: "POST", body: BojiSocialAPI189.encode(body))
            switch outcome {
            case .ok: result = "已收到举报，我们会在 24 小时内核查处理。"
            case .unavailable: result = "举报暂未送达，请检查网络后重试。"
            case .failed(let text): result = text.isEmpty ? nil : text
            }
        }
    }

    private func block() {
        let body = BojiBlockBody189(contentType: contentType, contentID: contentID)
        Task {
            let outcome = await BojiSocialAPI189.send(BojiOK189.self, account: account, path: "/blocks", method: "POST", body: BojiSocialAPI189.encode(body))
            switch outcome {
            case .ok:
                BojiHaptics.success()
                NotificationCenter.default.post(name: BojiBlockList189.changed, object: nil)
                result = "已拉黑。刷新后就看不到对方的内容了。"
            case .unavailable: result = "拉黑操作暂未生效，请检查网络后重试。"
            case .failed(let text): result = text.isEmpty ? nil : text
            }
        }
    }
}

private struct BojiBlockBody189: Encodable {
    let contentType: String
    let contentID: String
    enum CodingKeys: String, CodingKey { case contentType = "content_type"; case contentID = "content_id" }
}

enum BojiBlockList189 {
    static let changed = Notification.Name("boji.blocks.changed189")
}

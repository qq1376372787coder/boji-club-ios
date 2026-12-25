import SwiftUI
import AuthenticationServices
import CoreLocation
import CoreMotion
import UIKit
import WebKit

// MARK: - 登录与法律条款支持 (Migrated & Restyled)

enum OnboardingDraftStore {
    static let legacyPrefix = "onboarding.design2."
    static func defaultDirectory() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("BojiClub/onboarding-cache", isDirectory: true)
    }
    static func fileURL(owner: Int, directory: URL = defaultDirectory()) -> URL {
        directory.appendingPathComponent("user-\(owner).json")
    }
    @discardableResult
    static func save(_ data: Data, owner: Int, directory: URL = defaultDirectory(),
                     defaults: UserDefaults = .standard) -> Bool {
        guard owner > 0 else { return false }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var folder = directory
            var values = URLResourceValues(); values.isExcludedFromBackup = true
            try? folder.setResourceValues(values)
            try data.write(to: fileURL(owner: owner, directory: directory),
                           options: [.atomic, .completeFileProtection])
            defaults.removeObject(forKey: legacyPrefix + String(owner))
            return true
        } catch { return false }
    }
    static func load(owner: Int, directory: URL = defaultDirectory(),
                     defaults: UserDefaults = .standard) -> Data? {
        guard owner > 0 else { return nil }
        if let legacy = defaults.data(forKey: legacyPrefix + String(owner)) {
            if save(legacy, owner: owner, directory: directory, defaults: defaults) { return legacy }
            return legacy
        }
        return try? Data(contentsOf: fileURL(owner: owner, directory: directory))
    }
    static func clear(owner: Int, directory: URL = defaultDirectory(), defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: legacyPrefix + String(owner))
        guard owner > 0 else { return }
        try? FileManager.default.removeItem(at: fileURL(owner: owner, directory: directory))
    }
}

@MainActor
enum LegacyOnboardingDraftMigration {
    static func snapshot(owner: Int) -> (taskKind: String, fields: [String: JSONValue])? {
        guard owner > 0, let data = OnboardingDraftStore.load(owner: owner),
              let profile = try? JSONDecoder().decode(MemberProfile.self, from: data) else { return nil }
        let defaults = MemberProfile()
        var fields: [String: JSONValue] = [:]
        if profile.goal != defaults.goal { fields["goal"] = .string(profile.normalizedGoal) }
        if profile.experience != defaults.experience { fields["experience"] = .string(profile.normalizedExperience) }
        if !profile.venue.isEmpty, profile.venue != defaults.venue { fields["venue"] = .string(profile.venue) }
        if let eq = profile.equipment, !eq.isEmpty { fields["equipment"] = .array(eq.split(separator: "、").map { .string(String($0)) }) }
        if profile.height > 0, profile.height != defaults.height { fields["height_cm"] = .number(profile.height) }
        if profile.weight > 0, profile.weight != defaults.weight { fields["profile_weight_kg"] = .number(profile.weight) }
        guard !fields.isEmpty else { return nil }
        return ("plan_create", fields)
    }
}

enum LegalDocument: String, Identifiable {
    case terms, privacy, purchase, deletion, aiNotice = "ai-notice", healthDisclaimer = "health-disclaimer", about
    var id: String { rawValue }
    var title: String {
        switch self {
        case .terms: return "用户协议"
        case .privacy: return "隐私政策"
        case .purchase: return "购买与退款政策"
        case .deletion: return "注销账号与数据删除"
        case .aiNotice: return "AI 服务说明"
        case .healthDisclaimer: return "健康与运动风险提示"
        case .about: return "关于我们"
        }
    }
    var pagePath: String { "/doc/\(rawValue)" }
}

struct LegalDocumentView: View {
    @EnvironmentObject private var ai: AIService
    @EnvironmentObject private var account: AccountService
    @EnvironmentObject private var health: HealthDataService
    let document: LegalDocument
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var reloadToken = 0
    @State private var loading = true
    @State private var loadFailed = false

    private var legalURL: URL? {
        var components = URLComponents(string: "https://bojiclub.fun\(document.pagePath)")
        components?.queryItems = [
            URLQueryItem(name: "lang", value: LegalSiteLanguage.current),
            URLQueryItem(name: "theme", value: colorScheme == .dark ? "dark" : "light")
        ]
        return components?.url
    }

    var body: some View {
        ClubNavigationStack132 {
            VStack(spacing: 0) {
                if document == .privacy, account.user != nil, !account.isPreviewAccount {
                    BojiGlassCard {
                        FeatureAuthorizationSettingsRow(topic: .cloudAI)
                    }
                    .padding(.horizontal, BojiSpace.pageInset)
                    .padding(.vertical, 8)
                }
                if let legalURL {
                    ZStack {
                        LegalSiteWebView(url: legalURL, reloadToken: reloadToken, onStarted: {
                            loading = true; loadFailed = false
                        }, onFinished: {
                            loading = false; loadFailed = false
                        }, onFailed: {
                            loading = false; loadFailed = true
                        })
                        if loading {
                            ProgressView("正在载入协议")
                                .padding(16)
                                .clubGlassEffect(in: RoundedRectangle(cornerRadius: ListMetrics.cardCornerRadius, style: .continuous))
                        } else if loadFailed {
                            ScrollView {
                                VStack(alignment: .leading, spacing: 14) {
                                    HStack {
                                        Label("随 App 附带的说明", systemImage: "doc.plaintext")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(BojiColor.textSecondary)
                                        Spacer()
                                        Button("联网刷新") { reloadToken += 1 }
                                            .font(.caption.weight(.semibold))
                                    }
                                    Text(document.title)
                                        .font(.title3.weight(.bold))
                                    Text(offlineDocumentBody(for: document))
                                        .font(.subheadline)
                                        .foregroundStyle(BojiColor.textPrimary)
                                        .lineSpacing(6)
                                }
                                .padding(20)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .clubGlassEffect(in: RoundedRectangle(cornerRadius: ListMetrics.cardCornerRadius, style: .continuous))
                                .padding(16)
                            }
                        }
                    }
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            Text(document.title)
                                .font(.title3.weight(.bold))
                            Text(offlineDocumentBody(for: document))
                                .font(.subheadline)
                                .foregroundStyle(BojiColor.textPrimary)
                                .lineSpacing(6)
                        }
                        .padding(20)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .clubGlassEffect(in: RoundedRectangle(cornerRadius: ListMetrics.cardCornerRadius, style: .continuous))
                        .padding(16)
                    }
                }
            }
            .background { Color.appBackground.ignoresSafeArea() }
            .navigationTitle(document.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { DismissButton() } }
        }
    }

    private func offlineDocumentBody(for document: LegalDocument) -> String {
        switch document {
        case .terms:
            return """
生效日期：2026年12月12日

欢迎使用薄肌俱乐部。登录前请阅读隐私政策并同意用户协议。新版使用蚂蚁百灵（Ling）和阿里云百炼（Qwen、DeepSeek），具体数据范围见《AI 服务说明》。云端 AI 为独立可选项，默认关闭，登录后可随时按需开启或关闭；开启云端 AI 并授予 Apple 健康系统权限后，健康汇总将随日报和周报一并分析，并可在设置中单独关闭「健康与手表」。

本应用做什么：记录训练与每一组、浏览动作库、记下饮食和体重、在你授权后读取 Apple 健康、Apple Watch 与耳机动作感应，并在会员可用且开启云端 AI 时生成训练计划、识别餐食、生成今日总结和每周复盘。你可以先看界面。没有单独的教练聊天。开始训练、记一餐、记体重、生成总结或保存记录，需要有效会员或试用。App 备案号：豫ICP备2026056517号-1A。

账号只有「通过 Apple 登录」一种方式。本应用仅面向年满 18 周岁（或所在地区法定成年年龄，以较高者为准）的完全民事行为能力人提供，未满 18 周岁者请勿注册、登录或使用。

社区内容规范（计划广场与评论）：我们对色情低俗、违法违规、辱骂骚扰、广告引流、危险训练或饮食误导、侵犯他人隐私或版权等违规内容及滥用行为采取零容忍态度。公开内容发布前将经规则和 Qwen 辅助审核，必要时由人工复核；你可在应用内一键举报违规内容或拉黑违规用户。接到举报后，我们承诺在 24 小时内核查处理、移除违规内容，并对严重或多次违规账号采取禁言、清退或封禁措施。

会员目前只有一档年度自动续订。价格、试用天数和续订规则以 Apple 购买窗为准。新订阅者可能有一次免费试用，用过的 Apple ID 不能再领。

训练建议、营养估算和总结都不是医疗意见。受伤、孕期、慢性病或任何不适，先问医生。
"""
        case .privacy:
            return """
生效日期：2026年12月12日

训练、饮食、体重和计划先写在这台手机上，再在你登录后同步到你的账号。我们不把这些数据卖给广告商，也不用它们跟踪你。

主动开启云端 AI 后，薄肌将完成任务所需的餐食照片或描述、训练记录、目标、身体资料及已获准的 Apple 健康汇总加密传至薄肌服务器，再按任务调用蚂蚁百灵（Ling）或阿里云百炼（Qwen、DeepSeek）。手表训练组数由 Qwen 复核。排程报告可在 App 未打开时生成。可随时关闭云端 AI，关闭后自动报告暂停，停止发送并清除已同步的健康汇总，原有记录和报告仍可查看。社区发布另由 Qwen 辅助审核公开文字及图片。

相机、相册和语音只在你记饮食或自愿记录时使用；定位仅在你主动开始户外跑步时记录轨迹（轨迹保存在本机，不上传服务器）；运动与健身用于跑步步频与 AirPods 头部姿态本地识别；Apple Music 仅用于在首页唱机控制播放与可选海报歌名，不上传音乐数据。Apple 健康需经系统授权。只有你开启云端 AI 后，当天的 Apple 健康汇总才会用于日报和周报分析，不用于广告，也不出售。

本产品仅面向年满 18 周岁的成年人，不主动收集任何未满 18 周岁未成年人的个人信息；如家长或监护人发现未成年人误注册或提供了信息，请联系我们，核实后将立即停止服务并删除账号与全部数据。

注销账号后，服务器上的账号、记录、社区内容和照片会进入删除，本机副本一并清掉。删除账号不会自动取消 Apple 订阅。
"""
        case .purchase:
            return """
生效日期：2026年12月5日

薄肌俱乐部及付费会员仅面向年满 18 周岁的成年人提供，不支持未成年人订阅或消费。本应用目前只出售一档「年度会员」，自动续订。标价和币种以 Apple 购买窗为准，应用里显示的是商店返回的价格，不是写死的数字。

若你的 Apple ID 还没用过这个订阅群组的免费试用，购买窗会写明试用天数。试用结束前至少 24 小时没有关闭自动续订的，Apple 会按年度价格续费。

管理或取消：iPhone「设置 → Apple 账户 → 订阅」。退款由 Apple 处理，请用 Apple 的「报告问题」申请。我们收不到你的银行卡号。

会员状态以服务器核对到的 Apple 权益为准。注销账号不会停止续订。
"""
        case .deletion:
            return """
生效日期：2026年11月18日

登录后，在「我的 → 账号、同步与数据 → 注销账号」发起删除。

删除范围包括：账号资料、训练和饮食记录、上传的照片、云端分析和本机缓存。删除开始后不能恢复。

Apple 订阅不会因此取消。请另外到系统订阅里关闭，避免继续扣费。

若删除申请还在确认，用同一个 Apple 账号再次登录，可以继续核对，不会重复提交。
"""
        case .aiNotice:
            return """
生效日期：2026年12月12日

云端分析用于：估算一餐、起草训练计划、结合你的 Apple 健康汇总写今日总结和每周复盘，以及计划广场与评论的社区内容安全审核。没有单独的教练聊天。App 备案号：豫ICP备2026056517号-1A。

新版根据任务类型和服务可用性调用以下模型，失败时可能由另一可用模型重试。
  Ling（蚂蚁百灵）
  Qwen（阿里云百炼）
  DeepSeek（阿里云百炼）
点击结果下方的模型署名可查看说明并反馈问题。手表复核和社区审核均使用 Qwen。社区审核只处理待发布内容，不依赖个人云端 AI 开关。

个人云端分析仅在你开启云端 AI 后执行。已启用的自动报告会按排程生成。发送的是完成这项功能所需的文字、图片和汇总，包括你的 Apple 健康汇总（步数、睡眠时长、活动能量、心率、静息心率与身体指标），不用于广告，也不出售。可在设置里关闭「健康与手表」，只停止发送健康汇总。

模型会出错。营养数字、重量和恢复判断都要你自己核对，保存前可以改。不要把模型输出当成诊断或处方。

关闭云端分析后，AI 日报和周报暂停生成。手动记录、动作库和已生成的报告仍可查看。
"""
        case .healthDisclaimer:
            return """
生效日期：2026年12月5日

本应用仅面向年满 18 周岁的成年人提供，未满 18 周岁者请勿使用。力量、跑步和任何加量都有受伤可能。热身，按当天的身体来，疼了就停。

本应用、手表和耳机给出的组数、姿势提醒、心率和能量，只帮助你记这一练，不能筛查疾病，也不能代替教练或医生。

头晕、胸痛、呼吸困难、关节剧痛，立刻停止并寻求医疗帮助。65 岁以上、孕期、伤后和慢性病者，开始前请先咨询专业人士。
"""
        case .about:
            return """
薄肌俱乐部是一款把训练、饮食和一天的记录放在一起的 iOS 应用。

登录用 Apple。会员是年度订阅，价格以 App Store 为准。官方网站与最新协议文档：https://bojiclub.fun。App 备案号：豫ICP备2026056517号-1A。

联系我们：使用 App 内的「意见反馈」，或访问官方网站查看联系方式。
"""
        }
    }
}

private enum LegalSiteLanguage {
    static var current: String {
        let preferred = Locale.preferredLanguages.first?.lowercased() ?? "zh-cn"
        if preferred.contains("hant") || preferred.hasPrefix("zh-tw") || preferred.hasPrefix("zh-hk") || preferred.hasPrefix("zh-mo") { return "zh-TW" }
        if preferred.hasPrefix("zh") { return "zh-CN" }
        for lang in ["en", "ja", "ko", "th", "vi", "id", "ms"] where preferred.hasPrefix(lang) { return lang }
        return "zh-CN"
    }
}

private struct LegalSiteWebView: UIViewRepresentable {
    let url: URL
    let reloadToken: Int
    let onStarted: () -> Void
    let onFinished: () -> Void
    let onFailed: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> WKWebView {
        let view = WKWebView(frame: .zero)
        view.navigationDelegate = context.coordinator
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        view.allowsBackForwardNavigationGestures = true
        return view
    }
    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.parent = self
        guard context.coordinator.lastURL != url || context.coordinator.lastReloadToken != reloadToken else { return }
        context.coordinator.lastURL = url; context.coordinator.lastReloadToken = reloadToken
        onStarted()
        view.load(URLRequest(url: url, cachePolicy: .useProtocolCachePolicy, timeoutInterval: 20))
    }
    final class Coordinator: NSObject, WKNavigationDelegate {
        var parent: LegalSiteWebView
        var lastURL: URL?
        var lastReloadToken: Int?
        init(_ parent: LegalSiteWebView) { self.parent = parent }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { parent.onFinished() }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { parent.onFailed() }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { parent.onFailed() }
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard action.navigationType == .linkActivated, let target = action.request.url else { decisionHandler(.allow); return }
            if target.host == parent.url.host { decisionHandler(.allow) }
            else if ["https", "http", "mailto"].contains(target.scheme?.lowercased() ?? "") { UIApplication.shared.open(target); decisionHandler(.cancel) }
            else { decisionHandler(.cancel) }
        }
    }
}

// MARK: - 登录页

struct AccountEntryView: View {
    @EnvironmentObject private var account: AccountService
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var legalAccepted = false
    @State private var busy = false
    @State private var error: String?
    @State private var appleNonce = ""
    @State private var legalDocument: LegalDocument?
    @State private var showServerTestLogin = false
    /// 开场揭示：品牌块与标题依次入场，只播一次。
    @State private var introRevealed = false

    /// 登录页开场动画与 6 连击测试登录入口状态。
    @State private var logoState = BojiLogoAssemblyState()
    @State private var logoSettled = false
    /// v24：审核测试登录入口不显示按钮。审核员按审核备注 4 秒内连点 Logo 6 次打开用户名 + 密码登录；不依赖服务器开关。
    @State private var logoTapCount = 0
    @State private var logoTapFirstAt: Date?

    /// 6 秒内连点 Logo 6 次打开测试账号登录；先勾选用户协议。
    private func registerLogoTap() {
        guard !busy else { return }
        let now = Date()
        if let first = logoTapFirstAt, now.timeIntervalSince(first) <= 6 {
            logoTapCount += 1
        } else {
            logoTapFirstAt = now
            logoTapCount = 1
        }
        guard logoTapCount >= 6 else { return }
        logoTapCount = 0
        logoTapFirstAt = nil
        BojiHaptics.selection()
        guard legalAccepted else { error = "请先同意用户协议。"; return }
        error = nil
        showServerTestLogin = true
    }

    /// 品牌标志居中，协议与 Apple 登录固定在底部。
    private var loginContent: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 44)

            VStack(spacing: 18) {
                BojiLogoAssembly(state: logoState)
                    .frame(width: 86, height: 92)
                    .scaleEffect(logoSettled || reduceMotion ? 1 : 1.14)
                    .offset(y: logoSettled || reduceMotion ? 0 : 20)
                    .contentShape(Rectangle())
                    .onTapGesture { registerLogoTap() }
                    .accessibilityHidden(true)

                Text("薄肌俱乐部")
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                    .tracking(-0.5)
                    .foregroundStyle(BojiColor.textPrimary)
                    .opacity(introRevealed ? 1 : 0)
                    .offset(y: introRevealed ? 0 : 10)
            }

            Spacer(minLength: 180)

            if let error {
                Text(error)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Color.red)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
                    .padding(.bottom, 8)
            }
            if let notice = account.notice {
                Text(notice)
                    .font(.caption)
                    .foregroundStyle(BojiColor.textSecondary)
                    .padding(.horizontal, 28)
                    .padding(.bottom, 8)
            }
            if !account.pendingLocalErasureIDs.isEmpty {
                Button("重试本机清理") { account.retryLocalErasure() }
                    .buttonStyle(SecondaryButton())
                    .padding(.horizontal, 24)
                    .padding(.bottom, 8)
            }
        }
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
    }

    var body: some View {
        ZStack {
            BojiEntryAtmosphere(
                chapter: .signIn,
                intensity: busy ? 1.14 : 1,
                paused: legalDocument != nil || showServerTestLogin
            )

            // 内容放得下就不滚动；放不下（小屏 / 大字体）再退回滚动。
            ViewThatFits(in: .vertical) {
                loginContent
                ScrollView { loginContent }
                    .bojiScrollBounce()
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                bottomDock
                    .frame(maxWidth: 560)
                    .frame(maxWidth: .infinity)
            }
        }
        .task {
            if reduceMotion {
                logoState = .complete; logoSettled = true; introRevealed = true
                return
            }
            withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
                logoState.stem = 1
                logoState.bowl = 1
            }
            try? await Task.sleep(for: .milliseconds(120))
            withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) {
                logoState.ribbon = 1
                logoState.cap = 1
                logoSettled = true
            }
            try? await Task.sleep(for: .milliseconds(160))
            withAnimation(.easeOut(duration: 0.35)) {
                logoState.shine = 1
                introRevealed = true
            }
        }
        .sheet(item: $legalDocument) { document in LegalDocumentView(document: document) }
        .sheet(isPresented: $showServerTestLogin) {
            ServerTestLoginView()
        }
    }

    private var bottomDock: some View {
        VStack(spacing: 12) {
            consentLinks

            consentOption("我已年满 18 周岁，已理解并同意薄肌俱乐部的条款和隐私政策。", selected: $legalAccepted)

            ZStack {
                SignInWithAppleButton(.continue) { request in
                    appleNonce = UUID().uuidString.lowercased()
                    request.requestedScopes = [.fullName]
                    request.nonce = appleNonce
                } onCompletion: { result in
                    completeAppleSignIn(result)
                }
                .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
                .frame(height: 52)
                .clipShape(Capsule())
                .opacity((busy || account.phase == .onboarding || account.phase == .ready) ? 0 : (legalAccepted ? 1 : 0.42))
                .disabled(!legalAccepted || busy)

                if busy || account.phase == .onboarding || account.phase == .ready {
                    BojiSignInProgress196(done: account.phase == .onboarding || account.phase == .ready)
                        .transition(.opacity)
                }
            }

            #if DEBUG
            DisclosureGroup("开发者快捷通道") {
                VStack(spacing: 8) {
                    Button("体验全新 8 步一镜到底引导") {
                        error = nil
                        account.signInPreviewAsNewUser()
                    }
                    .buttonStyle(BojiAiryPrimaryButtonStyle())
                    .disabled(busy)

                    HStack(spacing: 8) {
                        Button("直接进入主页") {
                            error = nil
                            account.signInPreview()
                        }
                        .buttonStyle(SecondaryButton())
                        .disabled(busy)

                        Button("服务器测试登录") {
                            if legalAccepted { showServerTestLogin = true }
                            else { error = "请先同意用户协议。" }
                        }
                        .buttonStyle(SecondaryButton())
                        .disabled(busy)
                    }

                    NavigationLink("会员页面样式预览") {
                        MembershipView(screenshotPreview: true)
                    }
                    .font(.caption)
                    .foregroundStyle(BojiColor.textSecondary)
                }
                .padding(.top, 6)
            }
            .font(.caption.weight(.medium))
            .tint(BojiColor.textSecondary)
            #endif
        }
        .padding(.horizontal, 24)
        .padding(.top, 8)
        .padding(.bottom, 14)
    }

    private func consentOption(_ title: String, selected: Binding<Bool>) -> some View {
        Button {
            BojiHaptics.selection()
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                selected.wrappedValue.toggle()
            }
            error = nil
        } label: {
            HStack(alignment: .center, spacing: 14) {
                Text(title)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(BojiColor.textPrimary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Image(systemName: selected.wrappedValue ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22, weight: .regular))
                    .foregroundStyle(selected.wrappedValue ? BojiColor.textPrimary : BojiColor.textTertiary.opacity(0.6))
                    .contentTransition(.bojiReplace)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .bojiControlGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous), interactive: true)
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(
                        selected.wrappedValue ? BojiColor.textPrimary.opacity(0.32) : BojiColor.outline.opacity(0.45),
                        lineWidth: selected.wrappedValue ? 1.0 : 0.5
                    )
            }
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.bojiTap)
        .disabled(busy)
        .accessibilityLabel(title)
        .accessibilityValue(selected.wrappedValue ? "已勾选" : "未勾选")
    }

    private var consentLinks: some View {
        HStack(spacing: 12) {
            Button("服务条款") { legalDocument = .terms }
            Text("和")
                .foregroundStyle(BojiColor.textTertiary)
            Button("隐私政策") { legalDocument = .privacy }
            Menu("更多") {
                Button("AI 服务说明") { legalDocument = .aiNotice }
                Button("健康与运动风险") { legalDocument = .healthDisclaimer }
                Button("购买与退款") { legalDocument = .purchase }
                Button("注销说明") { legalDocument = .deletion }
            }
        }
        .font(.system(size: 12.5, weight: .semibold))
        .foregroundStyle(BojiColor.textSecondary)
        .buttonStyle(.bojiTap)
    }

    private func completeAppleSignIn(_ result: Result<ASAuthorization, Error>) {
        guard legalAccepted, !busy else { return }
        guard case let .success(authorization) = result,
              let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
              let tokenData = credential.identityToken,
              let identityToken = String(data: tokenData, encoding: .utf8),
              !appleNonce.isEmpty else {
            if case let .failure(value) = result {
                if (value as? ASAuthorizationError)?.code == .canceled { return }
                error = appleSignInFailure(value)
            } else {
                error = "Apple 这次没有返回登录凭证。请确认手机已登录 Apple ID，日期时间是自动的，然后重试。"
            }
            return
        }
        let appleName: String? = {
            guard let components = credential.fullName else { return nil }
            let formatted = PersonNameComponentsFormatter().string(from: components).trimmingCharacters(in: .whitespacesAndNewlines)
            return formatted.isEmpty ? nil : formatted
        }()
        busy = true; error = nil
        Task {
            defer { busy = false }
            do {
                try await account.signInWithApple(
                    identityToken: identityToken,
                    nonce: appleNonce,
                    authorizationCode: credential.authorizationCode.flatMap { String(data: $0, encoding: .utf8) },
                    appleUserID: credential.user,
                    appleFullName: appleName
                )
            } catch {
                let nsError = error as NSError
                if nsError.domain == NSURLErrorDomain, nsError.code == URLError.timedOut.rawValue {
                    self.error = "连接服务器超时，请稍后重试，或切换 Wi-Fi / 蜂窝网络后再试。"
                } else {
                    self.error = AppErrorText.message(error)
                }
            }
        }
    }

    private func appleSignInFailure(_ error: Error) -> String {
        guard let code = (error as? ASAuthorizationError)?.code else {
            return "Apple 登录没有完成。若系统提示无法连接，是 Apple 登录服务没有连上，不是本应用的账号密码错误。"
        }
        switch code {
        case .canceled:
            return ""
        case .failed, .unknown, .notHandled, .notInteractive:
            return "Apple 没有发回登录凭证。系统若提示无法连接或无法注册，请到「设置」确认已登录 Apple ID，日期与时间设为自动，再换一个网络试一次。"
        default:
            return "Apple 登录没有完成，请再试一次。"
        }
    }
}

/// v24：审核 / 内部测试用户名 + 密码登录。Release 也可用；仅服务端白名单测试账号允许通过。
private struct ServerTestLoginView: View {
    @EnvironmentObject private var account: AccountService
    @Environment(\.dismiss) private var dismiss
    @State private var username = ""
    @State private var password = ""
    @State private var showPassword = false
    @State private var busy = false
    @State private var error: String?
    @FocusState private var fieldFocus: Field?

    private enum Field { case username, password }

    private var canSubmit: Bool {
        !busy
            && !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !password.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func submit() {
        guard canSubmit else { return }
        fieldFocus = nil
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                try await account.signInServerTest(username: username, password: password)
                username = ""
                password = ""
                dismiss()
            } catch {
                let nsError = error as NSError
                if nsError.domain == NSURLErrorDomain, nsError.code == URLError.timedOut.rawValue {
                    self.error = "连接服务器超时，请稍后重试，或切换 Wi-Fi / 蜂窝网络后再试。"
                } else {
                    self.error = AppErrorText.message(error)
                }
            }
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("审核与测试账号") {
                    TextField("用户名", text: $username)
                        .focused($fieldFocus, equals: .username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textContentType(.username)
                        .submitLabel(.next)
                        .onSubmit { fieldFocus = .password }
                        .disabled(busy)

                    HStack(spacing: 8) {
                        Group {
                            if showPassword {
                                TextField("密码", text: $password)
                            } else {
                                SecureField("密码", text: $password)
                            }
                        }
                        .focused($fieldFocus, equals: .password)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textContentType(.password)
                        .submitLabel(.go)
                        .onSubmit { submit() }
                        .disabled(busy)

                        Button {
                            showPassword.toggle()
                        } label: {
                            Image(systemName: showPassword ? "eye.slash" : "eye")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .disabled(busy)
                        .accessibilityLabel(showPassword ? "隐藏密码" : "显示密码")
                    }

                    Text("仅用于 App 审核和内部测试账号。普通用户请使用「通过 Apple 继续」。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let error {
                    Section {
                        Text(error).foregroundStyle(.red)
                    }
                }

                Section {
                    Button(busy ? "正在登录…" : "登录") {
                        submit()
                    }
                    .buttonStyle(PrimaryButton())
                    .disabled(!canSubmit)
                }
            }
            .clubGroupedSurface()
            .navigationTitle("测试账号登录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        username = ""
                        password = ""
                        dismiss()
                    }
                    .disabled(busy)
                }
            }
            .interactiveDismissDisabled(busy)
            .clubKeyboardDone()
            .onAppear {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    fieldFocus = .username
                }
            }
        }
    }
}

// MARK: - 3 步新手引导 (目标与基础 + 身体数据 + Apple 健康与通知授权，绝不强制排课)
//
// BUILD168 视觉重做，数据字段与授权逻辑不变：
// · 三步常驻在同一个 ZStack 里，按「相对当前步的位置」驱动偏移 / 模糊 / 缩放，
//   前进、后退的方向天然正确，不会出现 if/else 转场方向错乱。
// · 每一步内部元素错峰入场（标题 → 选项 → 次要信息），每次进入这一步都会重播。
// · 背景是极淡的流动光晕，每一步一套色温，切换时交叉淡化；单色黑白灰为主体。
// · 选中态用 matchedGeometryEffect 滑动高亮；授权成功时图标形变为对勾 + 描边亮起 + 触感。
// · 最后一步主按钮有一道周期性扫光；进入时整页收起，圆环转成对勾后再进入主页。
// · 减弱动态效果开启时：背景静止、无位移与模糊，只保留淡入淡出。

struct BojiOnboardingFlow: View {
    var initialStep: Int = 0
    @EnvironmentObject private var account: AccountService
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var health: HealthDataService
    @EnvironmentObject private var notifications: AppNotificationService
    @EnvironmentObject private var watchSync: BojiWatchSyncService
    @EnvironmentObject private var ai: AIService
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var permissionScenePhase
    @StateObject private var locationRequester = OnboardingLocationRequester()
    @State private var step: Int = 0
    @State private var profile = MemberProfile()
    @State private var heightCM: Double = 174
    @State private var weightKG: Double = 66
    @State private var ageYears: Double = 25
    @State private var bodyField: BodyField = .weight
    @State private var motionStatus: CMAuthorizationStatus = CMPedometer.authorizationStatus()
    @State private var busy = false
    @State private var healthBusy = false
    @State private var motionBusy = false
    @State private var locationBusy = false
    @State private var notifBusy = false
    @State private var errorMessage: String?
    @State private var appeared = false
    @State private var finishPhase: OnboardingFinishPhase = .idle
    @State private var stepForward = true
    @State private var legal: LegalDocument?
    @State private var showAIDetails = false

    private enum BodyField: String, CaseIterable {
        case weight = "体重"
        case height = "身高"
        case age = "年龄"
    }

    /// 8 步一镜到底：方向 → 性别与经验 → 身体数据 → Apple 健康 → 运动与健身 → 定位服务 → 通知提醒 → 智能功能。
    private static let stepTotal = 8
    private var stepCount: Int { Self.stepTotal }
    private var isLastStep: Bool { step == stepCount - 1 }

    private var notificationsAuthorized: Bool {
        [.authorized, .provisional, .ephemeral].contains(notifications.authorizationStatus)
    }

    private var locationAuthorized: Bool {
        locationRequester.status == .authorizedWhenInUse || locationRequester.status == .authorizedAlways
    }

    private var locationDenied: Bool {
        locationRequester.status == .denied || locationRequester.status == .restricted
    }

    private var motionAuthorized: Bool {
        motionStatus == .authorized
    }

    private var motionDenied: Bool {
        motionStatus == .denied || motionStatus == .restricted
    }

    private var displayName: String {
        let name = profile.nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "新成员" : name
    }

    private var backdropResponse: Double {
        guard step == 0, let index = MemberProfile.standardGoals.firstIndex(of: profile.goal) else { return 0 }
        return Double(index - 2) * 0.20
    }

    private var backdropIntensity: Double {
        switch finishPhase {
        case .idle: return 1
        case .working: return 1.23
        case .done: return 0.55
        }
    }

    init(initialStep: Int = 0) {
        self.initialStep = initialStep
        _step = State(initialValue: max(0, min(Self.stepTotal - 1, initialStep)))
    }

    var body: some View {
        ZStack {
            BojiEntryAtmosphere(
                chapter: finishPhase == .idle ? .onboarding(step) : .finish,
                response: backdropResponse,
                intensity: backdropIntensity,
                paused: legal != nil
            )

            VStack(spacing: 0) {
                topBar
                    .onboardingStagger(appeared, 0)

                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 0) {
                            Color.clear.frame(height: 0).id("onboarding.top")
                            ZStack(alignment: .top) {
                                stepSlot(0) { goalStep(active: appeared && step == 0) }
                                stepSlot(1) { basicsStep(active: appeared && step == 1) }
                                stepSlot(2) { bodyStep(active: appeared && step == 2) }
                                stepSlot(3) { healthStep(active: appeared && step == 3) }
                                stepSlot(4) { motionStep(active: appeared && step == 4) }
                                stepSlot(5) { locationStep(active: appeared && step == 5) }
                                stepSlot(6) { notificationStep(active: appeared && step == 6) }
                                stepSlot(7) { intelligenceStep(active: appeared && step == 7) }
                            }
                            .padding(.horizontal, 24)
                            .padding(.top, 18)
                            .padding(.bottom, 28)
                        }
                    }
                    .bojiScrollBounce()
                    .scrollDismissesKeyboard(.interactively)
                    .bojiOnChange(of: step) { _, _ in
                        withAnimation(.smooth(duration: 0.32)) {
                            proxy.scrollTo("onboarding.top", anchor: .top)
                        }
                    }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    bottomBar
                        .opacity(appeared ? 1 : 0)
                        .offset(y: appeared || reduceMotion ? 0 : 20)
                        .animation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.55, dampingFraction: 0.86).delay(0.24), value: appeared)
                }
            }
            .opacity(finishPhase == .idle ? 1 : 0)
            .scaleEffect(finishPhase == .idle || reduceMotion ? 1 : 0.95)
            .blur(radius: finishPhase == .idle || reduceMotion ? 0 : 12)
            .allowsHitTesting(finishPhase == .idle)

            if finishPhase != .idle {
                OnboardingFinishOverlay(phase: finishPhase, name: displayName)
                    .transition(.opacity)
            }
        }
        .sheet(item: $legal) { LegalDocumentView(document: $0) }
        .bojiOnChange(of: step) { _, _ in
            guard !reduceMotion else { return }
            BojiHaptics.soft196()
        }
        .bojiOnChange(of: permissionScenePhase) { _, phase in
            guard phase == .active else { return }
            motionStatus = CMPedometer.authorizationStatus()
            locationRequester.refresh()
            Task { await notifications.refreshAuthorizationStatus() }
        }
        .onAppear {
            motionStatus = CMPedometer.authorizationStatus()
            locationRequester.refresh()
            if let existing = account.user?.profile {
                profile = existing
            }
            if !MemberProfile.standardGoals.contains(profile.goal) {
                profile.goal = MemberProfile.standardGoals.first ?? "增肌塑形"
            }
            if (profile.gender ?? "").isEmpty { profile.gender = "男" }
            if profile.height > 100 { heightCM = profile.height }
            if profile.weight > 30 { weightKG = profile.weight }
            if (18...80).contains(profile.age) { ageYears = Double(profile.age) }
            let appleNick = UserDefaults.standard.string(forKey: "boji.apple.defaultNickname") ?? ""
            if !appleNick.isEmpty && (profile.nickname.isEmpty || profile.nickname == "薄肌新成员" || profile.nickname == "薄肌成员") {
                profile.nickname = String(appleNick.prefix(24))
            }
        }
        .task {
            guard !appeared else { return }
            if !reduceMotion { try? await Task.sleep(for: .milliseconds(70)) }
            appeared = true
        }
    }

    // MARK: 步骤容器

    @ViewBuilder
    private func stepSlot<Content: View>(_ index: Int, @ViewBuilder content: () -> Content) -> some View {
        if index == step {
            content()
                .frame(maxWidth: .infinity, alignment: .top)
                .transition(reduceMotion ? .opacity : .push(from: stepForward ? .trailing : .leading))
        }
    }

    private func go(to target: Int) {
        let clamped = max(0, min(stepCount - 1, target))
        guard clamped != step, !busy else { return }
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        // 离开身体数据步进入权限阶段前，先落盘用户手动填写的资料，确保以用户填写为准。
        if step == 2 && clamped > 2 {
            profile = currentConfiguredProfile
            _ = store.saveProfile(profile, initialWeightDate: Date())
        }
        stepForward = clamped > step
        withAnimation(reduceMotion ? .easeInOut(duration: 0.25) : .spring(response: 0.48, dampingFraction: 0.88)) {
            errorMessage = nil
            step = clamped
        }
    }

    // MARK: 顶部栏（极简液态玻璃返回 + 纯黑白细进度条）

    private var topBar: some View {
        HStack(spacing: 14) {
            ZStack(alignment: .leading) {
                if step > 0 {
                    Button {
                        BojiHaptics.tick()
                        go(to: step - 1)
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                            .frame(width: 38, height: 38)
                            .bojiControlGlass(in: Circle(), interactive: true)
                    }
                    .buttonStyle(OnboardingPressStyle(scale: 0.9))
                    .disabled(busy)
                    .accessibilityLabel("上一步")
                    .transition(.scale(scale: 0.7).combined(with: .opacity))
                } else {
                    Color.clear.frame(width: 38, height: 38)
                }
            }
            .frame(width: 38, height: 38)

            GeometryReader { geo in
                let fraction = CGFloat(step + 1) / CGFloat(max(1, stepCount))
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(BojiColor.textPrimary.opacity(0.08))
                    Capsule()
                        .fill(BojiColor.textPrimary)
                        .frame(width: max(14, geo.size.width * fraction))
                }
            }
            .frame(height: 3.5)
            .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.86), value: step)

            if !isLastStep {
                Button {
                    BojiHaptics.selection()
                    Task { await enter(mode: "browse", makePlan: false) }
                } label: {
                    Text("跳过")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(BojiColor.textSecondary)
                        .frame(width: 38, height: 38)
                }
                .buttonStyle(.plain)
                .disabled(busy)
                .accessibilityIdentifier("onboarding_skip_browse")
            } else {
                Color.clear.frame(width: 38, height: 38)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 6)
    }

    // MARK: 第 1 步：训练方向（去图标纯排版，全原生液态玻璃选项胶囊）

    private func goalStep(active: Bool) -> some View {
        VStack(spacing: 30) {
            centeredHeader("你的训练方向")
                .onboardingStagger(active, 0)

            VStack(spacing: 12) {
                ForEach(Array(MemberProfile.standardGoals.enumerated()), id: \.element) { idx, goal in
                    glassOptionCapsule(title: goal, selected: profile.goal == goal, height: 56) {
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                            profile.goal = goal
                        }
                    }
                    .onboardingStagger(active, idx + 1)
                }
            }
        }
        .padding(.top, 16)
    }

    // MARK: 第 2 步：性别与训练经验（等高同材质建筑感液态玻璃网格，告别比例失衡）

    private func basicsStep(active: Bool) -> some View {
        VStack(spacing: 34) {
            centeredHeader("性别与经验")
                .onboardingStagger(active, 0)

            VStack(alignment: .leading, spacing: 12) {
                Text("性别")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(BojiColor.textSecondary)
                    .padding(.horizontal, 6)

                HStack(spacing: 12) {
                    glassOptionCapsule(title: "男", selected: (profile.gender ?? "男") == "男", height: 58) {
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                            profile.gender = "男"
                        }
                    }
                    glassOptionCapsule(title: "女", selected: (profile.gender ?? "男") == "女", height: 58) {
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                            profile.gender = "女"
                        }
                    }
                }
            }
            .onboardingStagger(active, 1)

            VStack(alignment: .leading, spacing: 12) {
                Text("训练经验")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(BojiColor.textSecondary)
                    .padding(.horizontal, 6)

                HStack(spacing: 10) {
                    ForEach(MemberProfile.standardExperiences, id: \.self) { exp in
                        glassOptionCapsule(title: exp, selected: profile.normalizedExperience == exp, height: 58) {
                            withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                                profile.experience = exp
                            }
                        }
                    }
                }
            }
            .onboardingStagger(active, 2)
        }
        .padding(.top, 16)
    }

    /// 统一纯排版原生液态玻璃胶囊（未选纯透白玻璃，选中曜石黑玻璃 + 反色字，无冗余图标与勾选圆圈）。
    private func glassOptionCapsule(title: String, selected: Bool, height: CGFloat, action: @escaping () -> Void) -> some View {
        Button {
            guard !selected else { return }
            BojiHaptics.selection()
            action()
        } label: {
            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(selected ? BojiColor.invertedInk : BojiColor.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity, minHeight: height)
                .modifier(OnboardingGlassChoiceSurface(selected: selected, shape: Capsule()))
                .scaleEffect(selected ? 1.012 : 1.0)
                .contentShape(Capsule())
        }
        .buttonStyle(OnboardingPressStyle(scale: 0.975))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: 第 3 步：身体数据（三枚液态玻璃数值卡 + 悬浮液态玻璃触感刻度尺）

    private var bodyPreview: (kcal: Int, protein: Int, bmi: Double, category: String) {
        var preview = profile
        preview.height = heightCM
        preview.weight = weightKG
        preview.age = max(18, min(100, Int(ageYears.rounded())))
        let estimate = NutritionTarget.estimate(preview)
        let bmi = heightCM > 100 ? weightKG / pow(heightCM / 100.0, 2) : 21.5
        return (Int(estimate.targetCaloriesMid.rounded()), Int(estimate.targetProteinGrams.rounded()), bmi, BodyProfileAssessment.category(preview))
    }

    private func bodyStep(active: Bool) -> some View {
        VStack(spacing: 24) {
            centeredHeader("身体数据")
                .onboardingStagger(active, 0)

            HStack(spacing: 10) {
                bodyMetricTile(.weight, value: String(format: "%.1f", weightKG), unit: "kg")
                bodyMetricTile(.height, value: "\(Int(heightCM.rounded()))", unit: "cm")
                bodyMetricTile(.age, value: "\(Int(ageYears.rounded()))", unit: "岁")
            }
            .onboardingStagger(active, 1)

            // 悬浮原生液态玻璃刻度舞台（点阵人像透过玻璃柔光显现）
            VStack(spacing: 12) {
                Group {
                    switch bodyField {
                    case .weight:
                        BojiHapticRuler(value: $weightKG, range: 38...140, step: 0.5, unit: "kg", precision: 1)
                    case .height:
                        BojiHapticRuler(value: $heightCM, range: 145...210, step: 1, unit: "cm", precision: 0)
                    case .age:
                        BojiHapticRuler(value: $ageYears, range: 18...80, step: 1, unit: "岁", precision: 0)
                    }
                }
                .id(bodyField)
                .transition(.opacity)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 22)
            .bojiControlGlass(in: RoundedRectangle(cornerRadius: 28, style: .continuous), interactive: false)
            .onboardingStagger(active, 2)
        }
        .padding(.top, 16)
    }

    private func bodyMetricTile(_ field: BodyField, value: String, unit: String) -> some View {
        let selected = bodyField == field
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        return Button {
            guard !selected else { return }
            BojiHaptics.tick()
            withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) { bodyField = field }
        } label: {
            VStack(spacing: 4) {
                Text(field.rawValue)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(selected ? BojiColor.invertedInk.opacity(0.75) : BojiColor.textSecondary)
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(value)
                        .font(.system(size: 19, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(selected ? BojiColor.invertedInk : BojiColor.textPrimary)
                        .contentTransition(.numericText())
                    Text(unit)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(selected ? BojiColor.invertedInk.opacity(0.75) : BojiColor.textTertiary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.78)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 68)
            .modifier(OnboardingGlassChoiceSurface(selected: selected, shape: shape))
            .contentShape(shape)
        }
        .buttonStyle(OnboardingPressStyle(scale: 0.96))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: 第 4 步：Apple 健康（独立整页，轻透液态玻璃胶囊）

    private func healthStep(active: Bool) -> some View {
        let items = ["活动能量", "睡眠恢复", "训练负荷", "静息心率"]
        let cols = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        return VStack(spacing: 24) {
            BojiAppleHealthAppIcon(size: 56)
                .padding(.top, 18)
                .onboardingStagger(active, 0)

            VStack(spacing: 8) {
                centeredHeader("Apple 健康")
                Text("同步活动与睡眠，保留你刚填写的资料")
                    .font(.subheadline)
                    .foregroundStyle(BojiColor.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .onboardingStagger(active, 1)

            LazyVGrid(columns: cols, spacing: 10) {
                ForEach(items, id: \.self) { label in
                    glassFeatureCapsule(label)
                }
            }
            .padding(.top, 10)
            .onboardingStagger(active, 2)

            if health.enabled {
                grantedStatusPill("已连接 Apple 健康")
            }
        }
    }

    // MARK: 第 5 步：运动与健身权限（独立整页，新增）

    private func motionStep(active: Bool) -> some View {
        VStack(spacing: 24) {
            VStack(spacing: 8) {
                centeredHeader("运动与健身")
                Text("本机识别跑步步频与手表、耳机动作")
                    .font(.subheadline)
                    .foregroundStyle(BojiColor.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.top, 36)
            .onboardingStagger(active, 0)

            VStack(spacing: 10) {
                glassFeatureCapsule("跑步步频与步幅记录")
                glassFeatureCapsule("手表与 AirPods 动作感应")
            }
            .padding(.top, 16)
            .onboardingStagger(active, 1)

            if motionAuthorized {
                grantedStatusPill("已开启运动与健身")
            }
        }
    }

    // MARK: 第 6 步：定位服务权限（独立整页，新增）

    private func locationStep(active: Bool) -> some View {
        VStack(spacing: 24) {
            VStack(spacing: 8) {
                centeredHeader("定位服务")
                Text("仅户外开跑时采集轨迹，路线仅存本机")
                    .font(.subheadline)
                    .foregroundStyle(BojiColor.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.top, 36)
            .onboardingStagger(active, 0)

            VStack(spacing: 10) {
                glassFeatureCapsule("户外跑步 GPS 轨迹")
                glassFeatureCapsule("实时距离、配速与海拔")
            }
            .padding(.top, 16)
            .onboardingStagger(active, 1)

            if locationAuthorized {
                grantedStatusPill("已开启定位服务")
            }
        }
    }

    // MARK: 第 7 步：通知提醒（独立整页，纯系统通知授权，无误导性单一时间选择）

    private func notificationStep(active: Bool) -> some View {
        VStack(spacing: 26) {
            VStack(spacing: 8) {
                centeredHeader("通知提醒")
                Text("关键节点及时提醒，可在设置中分别管理")
                    .font(.subheadline)
                    .foregroundStyle(BojiColor.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.top, 28)
            .onboardingStagger(active, 0)

            // 液态玻璃叠层通知卡片（清晰说明实际覆盖的三类提醒）
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(BojiColor.textPrimary.opacity(0.05))
                    .frame(width: 248, height: 48)
                    .offset(y: -12)

                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 10) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(BojiColor.subtleSurface)
                            BojiBrandMark(size: 19)
                        }
                        .frame(width: 34, height: 34)

                        VStack(alignment: .leading, spacing: 2) {
                            Text("薄肌俱乐部")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(BojiColor.textPrimary)
                            Text("组间休息结束，准备下一组")
                                .font(.system(size: 13))
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                        Spacer(minLength: 4)
                        Text("现在")
                            .font(.caption2)
                            .foregroundStyle(BojiColor.textTertiary)
                    }

                    Rectangle()
                        .fill(BojiColor.divider)
                        .frame(height: 0.5)

                    HStack(spacing: 8) {
                        notificationTag("训练日程")
                        notificationTag("休息响铃")
                        notificationTag("复盘送达")
                    }
                }
                .padding(16)
                .bojiControlGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: false)
            }
            .padding(.top, 16)
            .onboardingStagger(active, 1)

            if notificationsAuthorized {
                grantedStatusPill("已开启系统通知")
            }
        }
    }

    private func notificationTag(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.medium))
            .foregroundStyle(BojiColor.textSecondary)
            .frame(maxWidth: .infinity)
            .frame(height: 30)
            .background(BojiColor.textPrimary.opacity(0.05), in: Capsule())
    }

    // MARK: 第 8 步：智能功能（独立整页，克制留白 + 液态玻璃可展开合规详情）

    private func intelligenceStep(active: Bool) -> some View {
        let state = OptionalFeatureAuthorization.cloudAI.state(account: account, ai: ai, health: health)
        return VStack(spacing: 24) {
            VStack(spacing: 8) {
                centeredHeader("智能功能")
                Text("拍照识餐、AI 排课与每日复盘")
                    .font(.subheadline)
                    .foregroundStyle(BojiColor.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.top, 36)
            .onboardingStagger(active, 0)

            if state.enabled {
                grantedStatusPill("已开启智能功能")
            }

            if !account.isPreviewAccount {
                VStack(spacing: 12) {
                    Button {
                        BojiHaptics.tick()
                        withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
                            showAIDetails.toggle()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text("查看数据与服务说明")
                                .font(.footnote.weight(.semibold))
                            Image(systemName: showAIDetails ? "chevron.up" : "chevron.down")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(BojiColor.textPrimary)
                        .padding(.horizontal, 18)
                        .frame(height: 38)
                        .bojiControlGlass(in: Capsule(), interactive: true)
                    }
                    .buttonStyle(.plain)

                    if showAIDetails {
                        VStack(alignment: .leading, spacing: 12) {
                            CloudAIConsentBulletsView(onShowFullNotice: { legal = .aiNotice })
                        }
                        .padding(18)
                        .bojiControlGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: false)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                .padding(.top, 8)
                .onboardingStagger(active, 1)
            }

            if let error = state.error {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(Color.red)
                    .multilineTextAlignment(.center)
            }
        }
    }

    private func glassFeatureCapsule(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(BojiColor.textPrimary)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .bojiControlGlass(in: Capsule(), interactive: false)
    }

    private func grantedStatusPill(_ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(BojiColor.emerald)
            Text(text)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(BojiColor.textPrimary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .bojiControlGlass(in: Capsule(), interactive: false)
        .transition(.scale(scale: 0.9).combined(with: .opacity))
    }

    // MARK: 底部操作栏（统一曜石黑液态玻璃主钮 + 纯净文字次钮）

    private var bottomBar: some View {
        VStack(spacing: 10) {
            if step == 2 {
                let p = bodyPreview
                OnboardingEnergyStrip(kcal: p.kcal, protein: p.protein, bmi: p.bmi, category: p.category)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if let errorMessage {
                Text(errorMessage)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Color.red)
                    .multilineTextAlignment(.center)
                    .transition(.opacity)
            }

            primaryBottomAction
            secondaryBottomAction
        }
        .padding(.horizontal, 22)
        .padding(.top, 14)
        .padding(.bottom, 10)
        .background {
            LinearGradient(
                colors: [BojiColor.pageBackground.opacity(0), BojiColor.pageBackground.opacity(0.88), BojiColor.pageBackground],
                startPoint: .top, endPoint: .bottom
            )
            .ignoresSafeArea(edges: .bottom)
            .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private var primaryBottomAction: some View {
        switch step {
        case 3: // Apple 健康
            Button {
                BojiHaptics.selection()
                if health.enabled {
                    go(to: 4)
                } else {
                    guard !healthBusy else { return }
                    healthBusy = true
                    Task {
                        await health.connect(on: Date())
                        healthBusy = false
                        go(to: 4)
                    }
                }
            } label: {
                OnboardingPrimaryLabel(
                    title: health.enabled ? "继续" : (healthBusy ? "正在连接…" : "连接 Apple 健康"),
                    showsArrow: false,
                    prominent: true,
                    busy: healthBusy
                )
            }
            .buttonStyle(OnboardingPressStyle(scale: 0.975))
            .disabled(healthBusy)
            .accessibilityIdentifier("onboarding_health_permission_button")

        case 4: // 运动与健身
            Button {
                BojiHaptics.selection()
                if motionAuthorized || !BojiPermissionCenter.runningMotionAvailable {
                    go(to: 5)
                } else if motionDenied {
                    BojiSystemLinks.openAppSettings()
                } else {
                    guard !motionBusy else { return }
                    motionBusy = true
                    Task {
                        await BojiPermissionCenter.requestRunningMotion()
                        motionStatus = CMPedometer.authorizationStatus()
                        motionBusy = false
                        go(to: 5)
                    }
                }
            } label: {
                OnboardingPrimaryLabel(
                    title: motionAuthorized ? "继续" : (motionDenied ? "前往系统设置" : (motionBusy ? "正在请求…" : "开启运动权限")),
                    showsArrow: false,
                    prominent: true,
                    busy: motionBusy
                )
            }
            .buttonStyle(OnboardingPressStyle(scale: 0.975))
            .disabled(motionBusy)
            .accessibilityIdentifier("onboarding_motion_permission_button")

        case 5: // 定位服务
            Button {
                BojiHaptics.selection()
                if locationAuthorized {
                    go(to: 6)
                } else if locationDenied {
                    BojiSystemLinks.openAppSettings()
                } else {
                    guard !locationBusy else { return }
                    locationBusy = true
                    Task {
                        _ = await locationRequester.request()
                        locationBusy = false
                        go(to: 6)
                    }
                }
            } label: {
                OnboardingPrimaryLabel(
                    title: locationAuthorized ? "继续" : (locationDenied ? "前往系统设置" : (locationBusy ? "正在请求…" : "开启定位")),
                    showsArrow: false,
                    prominent: true,
                    busy: locationBusy
                )
            }
            .buttonStyle(OnboardingPressStyle(scale: 0.975))
            .disabled(locationBusy)
            .accessibilityIdentifier("onboarding_location_permission_button")

        case 6: // 通知提醒
            Button {
                BojiHaptics.selection()
                if notificationsAuthorized {
                    go(to: 7)
                } else if notifications.authorizationStatus == .denied {
                    BojiSystemLinks.openAppSettings()
                } else {
                    guard !notifBusy else { return }
                    notifBusy = true
                    Task {
                        await notifications.requestAuthorization()
                        notifBusy = false
                        go(to: 7)
                    }
                }
            } label: {
                OnboardingPrimaryLabel(
                    title: notificationsAuthorized ? "继续" : (notifications.authorizationStatus == .denied ? "前往系统设置" : (notifBusy ? "正在请求…" : "开启通知")),
                    showsArrow: false,
                    prominent: true,
                    busy: notifBusy
                )
            }
            .buttonStyle(OnboardingPressStyle(scale: 0.975))
            .disabled(notifBusy)
            .accessibilityIdentifier("onboarding_notif_permission_button")

        case 7: // 智能功能
            let state = OptionalFeatureAuthorization.cloudAI.state(account: account, ai: ai, health: health)
            Button {
                BojiHaptics.latch()
                if account.isPreviewAccount || state.enabled {
                    Task { await enter(mode: "browse", makePlan: false, celebrate: true) }
                } else {
                    OptionalFeatureAuthorization.cloudAI.enable(account: account, ai: ai, health: health)
                    Task { await enter(mode: "browse", makePlan: false, celebrate: true) }
                }
            } label: {
                OnboardingPrimaryLabel(
                    title: busy ? "正在进入…" : ((account.isPreviewAccount || state.enabled) ? "进入薄肌俱乐部" : "同意并开启"),
                    showsArrow: false,
                    prominent: true,
                    busy: busy
                )
            }
            .buttonStyle(OnboardingPressStyle(scale: 0.975))
            .disabled(busy)
            .accessibilityIdentifier("onboarding_ai_consent_button")

        default:
            Button {
                BojiHaptics.selection()
                errorMessage = nil
                go(to: step + 1)
            } label: {
                OnboardingPrimaryLabel(title: "继续", showsArrow: false, prominent: true, busy: busy)
            }
            .buttonStyle(OnboardingPressStyle(scale: 0.975))
            .disabled(busy)
        }
    }

    @ViewBuilder
    private var secondaryBottomAction: some View {
        switch step {
        case 3, 4, 5, 6:
            Button("稍后再说") {
                BojiHaptics.tick()
                go(to: step + 1)
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(BojiColor.textSecondary)
            .frame(height: 36)
        case 7:
            let state = OptionalFeatureAuthorization.cloudAI.state(account: account, ai: ai, health: health)
            if !account.isPreviewAccount && !state.enabled {
                Button("暂不开启，直接进入") {
                    BojiHaptics.tick()
                    Task { await enter(mode: "browse", makePlan: false, celebrate: true) }
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(BojiColor.textSecondary)
                .frame(height: 36)
                .disabled(busy)
            }
        default:
            EmptyView()
        }
    }

    private func centeredHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 30, weight: .bold))
            .tracking(-0.6)
            .multilineTextAlignment(.center)
            .foregroundStyle(BojiColor.textPrimary)
            .frame(maxWidth: .infinity)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: 提交

    private var currentConfiguredProfile: MemberProfile {
        var next = profile
        next.age = max(18, min(100, Int(ageYears.rounded())))
        next.ageGroup = "adult"
        next.height = heightCM.rounded()
        next.weight = (weightKG * 10).rounded() / 10.0
        next.sessionMinutes = next.sessionMinutes ?? 45
        if (next.gender ?? "").isEmpty { next.gender = "男" }
        return next
    }

    /// `celebrate` 只在最后一步的主按钮上开启：整页收起 → 圆环转动 → 成功后转成对勾，再进入主页。
    /// 「先去逛逛」保持直达，不打断想快速进入的人。
    private func enter(mode: String, makePlan: Bool, celebrate: Bool = false) async {
        guard !busy else { return }
        profile = currentConfiguredProfile
        _ = store.saveProfile(profile, initialWeightDate: Date())
        busy = true
        errorMessage = nil
        defer { busy = false }
        if celebrate {
            withAnimation(.smooth(duration: 0.45)) { finishPhase = .working }
        }
        do {
            try await account.saveOnboarding(profile: profile, planMode: mode)
            try await account.completeOnboarding()
        } catch {
            if !account.isPreviewAccount {
                BojiHaptics.warning()
                withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) {
                    finishPhase = .idle
                    errorMessage = AppErrorText.message(error)
                }
                return
            }
        }
        if makePlan, store.managedPlans.isEmpty {
            let starter = buildStarterWeekPlan(for: profile)
            _ = store.applyAIPlan(starter, jobID: "onboarding-week1-\(UUID().uuidString.lowercased())", replaceUnstarted: false, cycleStart: ClubDates.calendar.startOfDay(for: Date()))
        }
        if mode == "manual" {
            UserDefaults.standard.set(true, forKey: "boji.openTrainingOnce")
        }
        if celebrate {
            withAnimation(.spring(response: 0.5, dampingFraction: 0.76)) { finishPhase = .done }
            BojiHaptics.milestone()
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 300 : 950))
        } else {
            BojiHaptics.latch()
        }
        // BUILD181：进首页后先放一次「薄肌的一天」新手短片（每个账号一次）。
        if let owner = account.user?.id { BojiDayFilmStore.markPending(owner: owner) }
        account.enterClub()
    }

    private func buildStarterWeekPlan(for profile: MemberProfile) -> AIResult {
        let cal = ClubDates.calendar
        let today = cal.startOfDay(for: Date())
        let wantedWeekdays = Set(profile.effectiveTrainingDays)
        let limitationsText = profile.limitations ?? ""
        let kneeSensitive = limitationsText.contains("膝")
        let backSensitive = limitationsText.contains("腰") || limitationsText.contains("背")
        let shoulderSensitive = limitationsText.contains("肩")
        let isBeginner = profile.normalizedExperience == "新手"
        let isFemale = profile.gender == "女"
        let loadScale = (isBeginner ? 0.65 : 1.0) * (isFemale ? 0.75 : 1.0)
        func scaled(_ base: Double, step: Double = 2.5, minWeight: Double = 4) -> Double {
            guard base > 0 else { return 0 }
            let raw = max(minWeight, base * loadScale)
            return (raw / step).rounded() * step
        }

        let equip = profile.equipment ?? ""
        let hasDumbbell = equip.contains("哑铃")
        let hasKettlebell = equip.contains("壶铃")

        let homeTemplates: [(String, [AIPlanExercise])] = {
            let pushMove = hasDumbbell
                ? AIPlanExercise(name: shoulderSensitive ? "上斜俯卧撑" : "哑铃平举肩推", muscle: shoulderSensitive ? "胸" : "肩", sets: (0..<3).map { _ in AIPlanSet(weight: shoulderSensitive ? 0 : scaled(10, step: 2, minWeight: 2), reps: 10) })
                : AIPlanExercise(name: shoulderSensitive ? "墙面俯卧撑" : "跪姿/标准俯卧撑", muscle: "胸", sets: (0..<3).map { _ in AIPlanSet(weight: 0, reps: 12) })
            let pullMove = hasDumbbell
                ? AIPlanExercise(name: backSensitive ? "胸支撑哑铃划船" : "哑铃俯身划船", muscle: "背", sets: (0..<3).map { _ in AIPlanSet(weight: scaled(12, step: 2, minWeight: 4), reps: 12) })
                : AIPlanExercise(name: "俯卧超人背伸展", muscle: "背", sets: (0..<3).map { _ in AIPlanSet(weight: 0, reps: 15) })
            let legPrimary = kneeSensitive
                ? AIPlanExercise(name: "仰卧臀桥", muscle: "臀腿", sets: (0..<4).map { _ in AIPlanSet(weight: hasDumbbell ? scaled(12, step: 2, minWeight: 4) : 0, reps: 15) })
                : AIPlanExercise(name: hasDumbbell ? "高脚杯深蹲" : "徒手箱式深蹲", muscle: "腿", sets: (0..<4).map { _ in AIPlanSet(weight: hasDumbbell ? scaled(14, step: 2, minWeight: 4) : 0, reps: 12) })
            let legSecondary = kneeSensitive
                ? AIPlanExercise(name: "站姿髋外展/提踵", muscle: "臀腿", sets: (0..<3).map { _ in AIPlanSet(weight: 0, reps: 15) })
                : AIPlanExercise(name: "徒手分腿蹲", muscle: "臀腿", sets: (0..<3).map { _ in AIPlanSet(weight: hasDumbbell ? scaled(8, step: 2, minWeight: 0) : 0, reps: 10) })
            let conditioningMove = hasKettlebell && !backSensitive
                ? AIPlanExercise(name: "壶铃轻摆", muscle: "全身", sets: (0..<3).map { _ in AIPlanSet(weight: scaled(12, step: 2, minWeight: 6), reps: 15) })
                : AIPlanExercise(name: kneeSensitive ? "高抬腿原地快走" : "开合跳有氧", muscle: "有氧", sets: (0..<3).map { _ in AIPlanSet(weight: 0, reps: 1, durationSeconds: 60) })

            return [
                ("上肢推拉（居家）", [
                    AIPlanExercise(name: isBeginner ? "跪姿/标准俯卧撑" : "标准俯卧撑", muscle: "胸", sets: (0..<3).map { _ in AIPlanSet(weight: 0, reps: 12) }),
                    pullMove,
                    pushMove
                ]),
                ("下肢与核心（居家）", [
                    legPrimary,
                    legSecondary,
                    AIPlanExercise(name: "平板支撑", muscle: "核心", sets: (0..<3).map { _ in AIPlanSet(weight: 0, reps: 1, durationSeconds: isBeginner ? 35 : 45) })
                ]),
                ("全身代谢与核心（居家）", [
                    conditioningMove,
                    hasDumbbell
                        ? AIPlanExercise(name: "哑铃交替弯举", muscle: "手臂", sets: (0..<3).map { _ in AIPlanSet(weight: scaled(8, step: 2, minWeight: 2), reps: 12) })
                        : AIPlanExercise(name: "死虫式核心控制", muscle: "核心", sets: (0..<3).map { _ in AIPlanSet(weight: 0, reps: 12) }),
                    AIPlanExercise(name: "原地快走间歇", muscle: "有氧", sets: (0..<3).map { _ in AIPlanSet(weight: 0, reps: 1, durationSeconds: 90) })
                ])
            ]
        }()

        let gymTemplates: [(String, [AIPlanExercise])] = [
            ("胸肩推举日", [
                AIPlanExercise(name: "平板哑铃卧推", muscle: "胸", sets: (0..<3).map { _ in AIPlanSet(weight: scaled(16, step: 2, minWeight: 4), reps: 10) }),
                AIPlanExercise(name: "坐姿器械推胸", muscle: "胸", sets: (0..<3).map { _ in AIPlanSet(weight: scaled(30, step: 5, minWeight: 10), reps: 10) }),
                AIPlanExercise(name: shoulderSensitive ? "绳索外旋稳定" : "哑铃侧平举", muscle: "肩", sets: (0..<3).map { _ in AIPlanSet(weight: scaled(6, step: 1, minWeight: 2), reps: 15) })
            ]),
            ("背部下拉与划船日", [
                AIPlanExercise(name: "高位下拉", muscle: "背", sets: (0..<3).map { _ in AIPlanSet(weight: scaled(35, step: 5, minWeight: 15), reps: 10) }),
                AIPlanExercise(name: backSensitive ? "坐姿胸靠器械划船" : "坐姿器械划船", muscle: "背", sets: (0..<3).map { _ in AIPlanSet(weight: scaled(30, step: 5, minWeight: 15), reps: 12) }),
                AIPlanExercise(name: "面拉", muscle: "肩背", sets: (0..<3).map { _ in AIPlanSet(weight: scaled(15, step: 2.5, minWeight: 5), reps: 15) })
            ]),
            ("下肢与核心力量日", [
                kneeSensitive
                    ? AIPlanExercise(name: "器械坐姿腿弯举", muscle: "臀腿", sets: (0..<3).map { _ in AIPlanSet(weight: scaled(25, step: 5, minWeight: 10), reps: 12) })
                    : AIPlanExercise(name: isBeginner ? "高脚杯深蹲/腿举机" : "史密斯/杠铃深蹲", muscle: "腿", sets: (0..<3).map { _ in AIPlanSet(weight: isBeginner ? scaled(24, step: 2, minWeight: 8) : scaled(45, step: 5, minWeight: 20), reps: 10) }),
                backSensitive
                    ? AIPlanExercise(name: "仰卧臀桥", muscle: "臀腿", sets: (0..<3).map { _ in AIPlanSet(weight: scaled(20, step: 5, minWeight: 0), reps: 12) })
                    : AIPlanExercise(name: "哑铃罗马尼亚硬拉", muscle: "臀腿", sets: (0..<3).map { _ in AIPlanSet(weight: scaled(24, step: 2, minWeight: 6), reps: 10) }),
                AIPlanExercise(name: "平板支撑/卷腹", muscle: "核心", sets: (0..<3).map { _ in AIPlanSet(weight: 0, reps: 12) })
            ])
        ]

        let splitTemplates: [(String, [AIPlanExercise])] = {
            switch profile.venue {
            case "在家":
                return homeTemplates
            case "两者都有":
                return [gymTemplates[0], homeTemplates[1], gymTemplates[1], homeTemplates[0], gymTemplates[2], homeTemplates[2]]
            default:
                return gymTemplates
            }
        }()

        var sessions: [AIPlanSession] = []

        var splitIndex = 0
        for offset in 0..<7 {
            guard let d = cal.date(byAdding: .day, value: offset, to: today) else { continue }
            let wd = (cal.component(.weekday, from: d) + 5) % 7 + 1
            if wantedWeekdays.contains(wd) {
                let template = splitTemplates[splitIndex % splitTemplates.count]
                sessions.append(AIPlanSession(date: ClubDates.key(d), label: template.0, exercises: template.1))
                splitIndex += 1
            }
        }
        if sessions.isEmpty {
            let template = splitTemplates[0]
            sessions.append(AIPlanSession(date: ClubDates.key(today), label: template.0, exercises: template.1))
        }
        return AIResult(
            kind: "plan",
            notes: ["首周方案已按你的目标与场地排好，训练中可随时增减重量与组数。"],
            title: "\(profile.normalizedGoal) 首周起步计划",
            sessions: sessions,
            plan_days: 7
        )
    }
}

// MARK: - 共享身体评估组件 (ProfileView 复用)

struct BodyAssessmentCard: View {
    let profile: MemberProfile
    var readable = false
    var body: some View {
        BojiGlassCard {
            if let bmi = BodyProfileAssessment.bmi(profile) {
                HStack {
                    Text("BMI \(bmi.formatted(.number.precision(.fractionLength(1))))")
                        .font(.system(size: 16, weight: .bold).monospacedDigit())
                    Spacer()
                    Text(BodyProfileAssessment.category(profile))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(BojiColor.textSecondary)
                }
                Text("按当前数值估算，中国成人参考范围 18.5–23.9")
                    .font(readable ? .subheadline : .caption)
                    .foregroundStyle(BojiColor.textTertiary)
            }
            Text(BodyProfileAssessment.explanation(profile))
                .font(readable ? .body : .footnote)
                .foregroundStyle(BojiColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct ActivityProfileFields: View {
    @Binding var profile: MemberProfile
    private func activityDetail(_ value: String) -> String {
        switch value {
        case "主要久坐": return "办公、学习为主，训练之外走动较少"
        case "经常站立走动": return "平时经常走路、站立或做家务"
        default: return "工作或生活中经常搬动、劳动"
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("训练之外，平时活动多吗？").font(.subheadline.weight(.semibold))
            ForEach(BodyProfileAssessment.activityOptions, id: \.self) { value in
                ClubOptionRow(title: value, detail: activityDetail(value), selected: (profile.dailyActivity ?? "主要久坐") == value) {
                    profile.dailyActivity = value
                }
            }
            Text("帮助更准确地估算每日总消耗，之后可随时修改。").font(.footnote).foregroundStyle(.secondary)
            DisclosureGroup("饮食评估方式（选填）") {
                Picker("饮食评估方式", selection: Binding(get: { profile.nutritionContext ?? "普通成人" }, set: { profile.nutritionContext = $0 })) {
                    ForEach(BodyProfileAssessment.contextOptions, id: \.self) { Text($0).tag($0) }
                }.pickerStyle(.menu)
            }.font(.footnote)
        }
    }
}

// MARK: - 引导页动效与组件（仅本文件可见）

private enum OnboardingFinishPhase: Equatable {
    case idle, working, done
}

/// 错峰入场：每次 active 变为 true 时，按 order 依次上浮、去模糊、淡入。
private struct OnboardingStagger: ViewModifier {
    let active: Bool
    let order: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(active ? 1 : 0)
            .offset(y: active || reduceMotion ? 0 : 18)
            .blur(radius: active || reduceMotion ? 0 : 6)
            .animation(
                reduceMotion
                    ? .easeOut(duration: 0.2)
                    : .spring(response: 0.62, dampingFraction: 0.86).delay(active ? 0.08 + Double(order) * 0.055 : 0),
                value: active
            )
    }
}

private extension View {
    func onboardingStagger(_ active: Bool, _ order: Int) -> some View {
        modifier(OnboardingStagger(active: active, order: order))
    }
}

/// 按压：轻微缩放 + 降一点透明度，减弱动态效果时只降透明度。
private struct OnboardingPressStyle: ButtonStyle {
    var scale: CGFloat = 0.97
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed && enabled ? 0.86 : 1)
            .scaleEffect(configuration.isPressed && enabled && !reduceMotion ? scale : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.7), value: configuration.isPressed)
            .bojiPressHaptics(configuration.isPressed, enabled: enabled)
    }
}

/// 引导页统一原生液态玻璃选项表面（未选为纯透白液态玻璃，选中切换为曜石黑液态玻璃）。
private struct OnboardingGlassChoiceSurface<S: Shape>: ViewModifier {
    let selected: Bool
    let shape: S
    @ViewBuilder func body(content: Content) -> some View {
        if selected {
            content.bojiProminentGlass(in: shape, interactive: true)
        } else {
            content.bojiControlGlass(in: shape, interactive: true)
        }
    }
}

/// 引导页定位权限实时请求器：通过 CLLocationManagerDelegate 精准捕获系统弹窗回调，避免盲等。
@MainActor
private final class OnboardingLocationRequester: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var status: CLAuthorizationStatus
    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<CLAuthorizationStatus, Never>?

    override init() {
        self.status = manager.authorizationStatus
        super.init()
        manager.delegate = self
    }

    func refresh() {
        let current = manager.authorizationStatus
        if status != current { status = current }
        if current != .notDetermined, let cont = continuation {
            continuation = nil
            cont.resume(returning: current)
        }
    }

    func request() async -> CLAuthorizationStatus {
        let current = manager.authorizationStatus
        status = current
        guard current == .notDetermined else { return current }
        if let pending = continuation {
            continuation = nil
            pending.resume(returning: current)
        }
        return await withCheckedContinuation { cont in
            self.continuation = cont
            self.manager.requestWhenInUseAuthorization()
        }
    }

    deinit {
        continuation?.resume(returning: .notDetermined)
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let next = manager.authorizationStatus
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.status = next
            if next != .notDetermined, let cont = self.continuation {
                self.continuation = nil
                cont.resume(returning: next)
            }
        }
    }
}

/// 底部「继续」按钮上方的一行估算（原生液态玻璃）：每天约多少千卡、蛋白多少克、BMI 和分类。
struct OnboardingEnergyStrip: View {
    let kcal: Int
    let protein: Int
    let bmi: Double
    let category: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("每天约")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(BojiColor.textSecondary)
            Text(kcal.formatted(.number.grouping(.automatic)))
                .font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(BojiColor.textPrimary)
                .contentTransition(.bojiNumeric(value: Double(kcal)))
            Text("kcal  蛋白")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(BojiColor.textSecondary)
            Text("\(protein)")
                .font(.system(size: 17, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(BojiColor.textPrimary)
                .contentTransition(.bojiNumeric(value: Double(protein)))
            Text("g")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(BojiColor.textSecondary)
            Spacer(minLength: 6)
            Text(String(format: "BMI %.1f  %@", bmi, category))
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(BojiColor.textTertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .contentTransition(.bojiNumeric(value: bmi))
        }
        .lineLimit(1)
        .minimumScaleFactor(0.85)
        .padding(.horizontal, 16)
        .frame(height: 48)
        .frame(maxWidth: .infinity)
        .bojiControlGlass(in: Capsule(), interactive: false)
        .animation(.spring(response: 0.38, dampingFraction: 0.86), value: kcal)
        .animation(.spring(response: 0.38, dampingFraction: 0.86), value: bmi)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("每日建议摄入约 \(kcal) 千卡，蛋白质 \(protein) 克，BMI \(String(format: "%.1f", bmi))，\(category)")
    }
}

/// 底部操作按钮：iOS 26 原生曜石黑液态玻璃主胶囊 + 纯透明白液态玻璃次胶囊。
private struct OnboardingPrimaryLabel: View {
    let title: String
    let showsArrow: Bool
    var prominent: Bool = true
    let busy: Bool

    var body: some View {
        HStack(spacing: 8) {
            if busy {
                ProgressView()
                    .controlSize(.small)
                    .tint(prominent ? BojiColor.invertedInk : BojiColor.textPrimary)
                    .transition(.scale.combined(with: .opacity))
            }
            Text(title)
                .font(ClubActionMetrics.labelFont)
                .id(title)
                .transition(.opacity)
            if showsArrow {
                Image(systemName: "arrow.right")
                    .font(.system(size: 14, weight: .bold))
                    .transition(.opacity)
            }
        }
        .foregroundStyle(prominent ? BojiColor.invertedInk : BojiColor.textPrimary)
        .frame(maxWidth: .infinity, minHeight: ClubActionMetrics.primaryHeight)
        .modifier(OnboardingPrimarySurface(prominent: prominent))
        .animation(.easeInOut(duration: 0.22), value: prominent)
    }
}

private struct OnboardingPrimarySurface: ViewModifier {
    let prominent: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if prominent {
            content.bojiProminentGlass(in: Capsule(), interactive: true)
        } else {
            content.bojiControlGlass(in: Capsule(), interactive: true)
        }
    }
}

/// 完成页沿用引导背景，状态文字与对勾叠在上方。
/// 这里仅呈现底部状态文字，建档完成瞬间平滑收束为曜石黑液态玻璃对勾。
private struct OnboardingFinishOverlay: View {
    let phase: OnboardingFinishPhase
    let name: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pop = false
    @State private var burst = false

    private var done: Bool { phase == .done }

    var body: some View {
        VStack(spacing: 24) {
            Spacer(minLength: 28)

            ZStack {
                if done {
                    ZStack {
                        Circle()
                            .stroke(BojiColor.textPrimary.opacity(burst ? 0 : 0.22), lineWidth: burst ? 1 : 5)
                            .scaleEffect(burst ? 2.1 : 1)
                            .opacity(!reduceMotion ? 1 : 0)
                        Color.clear
                            .bojiProminentGlass(in: Circle(), interactive: false)
                        OnboardingCheckmark()
                            .trim(from: 0, to: done ? 1 : 0)
                            .stroke(BojiColor.invertedInk, style: StrokeStyle(lineWidth: 4.5, lineCap: .round, lineJoin: .round))
                            .frame(width: 34, height: 25)
                            .animation(.easeOut(duration: 0.34).delay(0.12), value: done)
                    }
                    .frame(width: 96, height: 96)
                    .scaleEffect(pop ? 1.1 : 1)
                    .transition(.scale(scale: 0.72).combined(with: .opacity))
                }
            }
            .frame(height: 360)
            .animation(.spring(response: 0.5, dampingFraction: 0.76), value: done)
            .bojiFeedback(.success, trigger: done)
            .bojiOnChange(of: done) { _, isDone in
                guard isDone, !reduceMotion else { return }
                withAnimation(.spring(response: 0.26, dampingFraction: 0.52).delay(0.1)) { pop = true }
                withAnimation(.easeOut(duration: 0.85).delay(0.1)) { burst = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    withAnimation(.spring(response: 0.42, dampingFraction: 0.72)) { pop = false }
                }
            }

            Spacer(minLength: 12)

            VStack(spacing: 8) {
                Text(done ? "准备好了" : "正在建立你的训练档案…")
                    .font(.system(size: done ? 26 : 16, weight: done ? .bold : .medium))
                    .tracking(done ? -0.5 : 0)
                    .foregroundStyle(done ? BojiColor.textPrimary : BojiColor.textSecondary)
                    .id(done)
                    .transition(.opacity.combined(with: .offset(y: 8)))
                if done {
                    Text("欢迎加入，\(name)")
                        .font(.system(size: 15))
                        .foregroundStyle(BojiColor.textSecondary)
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.3), value: done)
            .padding(.bottom, 40)
        }
        .padding(.horizontal, 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct OnboardingCheckmark: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.55))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.36, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        return path
    }
}





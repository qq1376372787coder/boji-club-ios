import ImageIO
import UIKit
import SwiftUI
import Foundation
import os

enum ClubBrand {
    static let accent = BojiColor.textPrimary
    static let onAccent = Color.white
    static let soft = Color.primary.opacity(0.06)
}

// 旧入口保留给存量调用；取值一律来自 DesignTokens.swift，禁止在此定义新参数。
enum ClubUI {
    static let page = BojiColor.pageBackground
    static let surface = BojiColor.cardSurface
    static let insetSurface = BojiColor.inputSurface
    static let border = BojiColor.outline
    static let cardRadius: CGFloat = BojiRadius.card
    static let controlRadius: CGFloat = BojiRadius.input
    static let mediaRadius: CGFloat = BojiRadius.image
    static let minimumTap: CGFloat = BojiSize.minimumTap
    static let pageInset: CGFloat = BojiSpace.pageInset
    static let cardInset: CGFloat = BojiSpace.cardInset
    static let sectionSpacing: CGFloat = BojiSpace.sectionSpacing
    static let contentWidth: CGFloat = BojiSize.contentWidth
    static let primaryHeight: CGFloat = BojiSize.primaryButtonHeight
}

enum ClubAccessibility {
    static func announce(_ message: String) {
        DispatchQueue.main.async {
            guard UIAccessibility.isVoiceOverRunning else { return }
            UIAccessibility.post(notification: .announcement, argument: message)
        }
    }
}

struct ClubBackground: View {
    var body: some View {
        ClubUI.page
            .ignoresSafeArea()
    }
}

struct ClubCard<Content: View>: View {
    private let content: Content
    private let compact: Bool
    @Environment(\.clubNativeSections132) private var nativeSections
    init(compact: Bool = false, @ViewBuilder content: () -> Content) { self.compact = compact; self.content = content() }
    var body: some View {
        if nativeSections {
            Section { content.environment(\.clubNativeSections132, false) }
        } else {
        VStack(alignment: .leading, spacing: compact ? 8 : 14) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(compact ? 12 : ClubUI.cardInset)
            .clubGlassEffect(in: RoundedRectangle(cornerRadius: ClubUI.cardRadius, style: .continuous)) // .bojiElevated(cornerRadius: ClubUI.cardRadius)
        }
    }
}

struct SectionTitle: View {
    let title: String
    let symbol: String
    var body: some View {
        Label(title, systemImage: symbol).bojiFont(.cardTitle).foregroundStyle(BojiColor.textPrimary)
    }
}

struct Metric: View {
    let title: String
    let value: String
    let unit: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).bojiFont(.label).foregroundStyle(BojiColor.textSecondary)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.system(.title3, design: .rounded, weight: .bold).monospacedDigit())
                    .foregroundStyle(BojiColor.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text(unit)
                    .bojiFont(.label)
                    .foregroundStyle(BojiColor.textTertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(BojiSpace.general)
        .background(ClubUI.insetSurface, in: RoundedRectangle(cornerRadius: ClubUI.controlRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: ClubUI.controlRadius, style: .continuous)
                .stroke(BojiColor.outline, lineWidth: 0.5)
                .allowsHitTesting(false)
        }
    }
}

struct PrimaryButton: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button(role: configuration.role, action: configuration.trigger) {
            configuration.label
        }
        .buttonStyle(ClubActionButtonStyle(kind: .primary, size: .large))
    }
}

struct EmptyNote: View {
    let title: String
    let detail: String
    var symbol: String = "sparkles.rectangle.stack"
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(BojiColor.brandAccent)
                .frame(width: 34, height: 34)
                .background(BojiColor.brandAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .bojiFont(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(BojiColor.textPrimary)
                Text(detail)
                    .bojiFont(.secondary)
                    .foregroundStyle(BojiColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(BojiSpace.workoutCardInset)
        .background(BojiColor.subtleSurface.opacity(0.75), in: RoundedRectangle(cornerRadius: BojiRadius.input, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: BojiRadius.input, style: .continuous)
                .stroke(BojiColor.outline, lineWidth: 0.5)
                .allowsHitTesting(false)
        }
    }
}

extension View {
    /// Retain native editing, navigation and swipe actions, on the same page surface.
    /// BUILD169：表单 / 列表页统一到「我的」页规格（ListMetrics）：行高 52、左右 21、卡片间距 32、页底 #F5F5F6。
    /// 原来这里是行高 44、左右 ClubUI.pageInset、默认分组间距，和「我的」页不是一套。
    func clubGroupedSurface() -> some View {
        scrollContentBackground(.hidden)
            .bojiMargins(.horizontal, ListMetrics.cardHorizontalMargin)
            .bojiSectionSpacing(ListMetrics.cardSpacing)
            .listRowBackground(BojiColor.cardSurface)
            .background(Color.appBackground)
            .tint(ClubBrand.accent)
            .environment(\.defaultMinListRowHeight, ListMetrics.rowHeight)
            .presentationDragIndicator(.visible)
    }

    func clubListSurface() -> some View {
        listStyle(.insetGrouped).clubGroupedSurface()
    }

    func clubGlassEffect<S: Shape>(in shape: S) -> some View {
        modifier(ClubGlassSurface(shape: shape))
    }

    /// 悬浮在内容上的系统玻璃。首页底部卡片用这个，普通内容卡仍用白卡片。
    func clubFloatingGlass<S: InsettableShape>(in shape: S) -> some View {
        modifier(ClubFloatingGlass(shape: shape))
    }

    @ViewBuilder
    func clubGlassGroup(spacing: CGFloat = 12) -> some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { self }
        } else { self }
    }

    /// Keep native labels readable when accessibility sizes outgrow a segmented control.
    func clubAdaptivePicker() -> some View { modifier(ClubAdaptivePickerStyle()) }

    /// Use this for stand-alone floating actions; content actions use bordered system styles.
    func clubNativeGlassButton(prominent: Bool = false) -> some View {
        modifier(ClubNativeGlassButtonModifier(prominent: prominent))
    }

    /// A single bottom accessory slot. The content owns its floating material and margins.
    func clubBottomBar<Bar: View>(@ViewBuilder content: () -> Bar) -> some View {
        modifier(ClubBottomBarModifier(bar: content()))
    }

    /// BUILD168 P0-5：键盘「完成」改由 `ClubKeyboardAccessory` 在 UIKit 层统一挂到每个输入框上
    /// （含 sheet / fullScreenCover / .searchable / decimalPad）。SwiftUI 的 `.keyboard` toolbar
    /// 只覆盖 ClubNavigationStack132 包住的页面，多层叠加时还会重复或整条消失，所以这里保留为空实现，
    /// 存量调用点不用改，也不会和全局工具条叠成两条。
    func clubKeyboardDone() -> some View { self }
}

/// 全局键盘工具条：任何 UITextField / UITextView（SwiftUI TextField、TextEditor、搜索栏都是）开始编辑时，
/// 若它还没有 inputAccessoryView，就挂一条系统风格的「完成」工具条。只需在 App 启动时 install 一次。
enum ClubKeyboardAccessory {
    private static var installed = false

    static func install() {
        guard !installed else { return }
        installed = true
        NotificationCenter.default.addObserver(forName: UITextField.textDidBeginEditingNotification, object: nil, queue: .main) { note in
            MainActor.assumeIsolated { attach(to: note.object as? UIResponder) }
        }
        NotificationCenter.default.addObserver(forName: UITextView.textDidBeginEditingNotification, object: nil, queue: .main) { note in
            MainActor.assumeIsolated { attach(to: note.object as? UIResponder) }
        }
    }

    @MainActor
    private static func attach(to responder: UIResponder?) {
        if let field = responder as? UITextField {
            guard field.inputAccessoryView == nil else { return }
            field.inputAccessoryView = makeBar()
            field.reloadInputViews()
        } else if let view = responder as? UITextView {
            guard view.isEditable, view.inputAccessoryView == nil else { return }
            view.inputAccessoryView = makeBar()
            view.reloadInputViews()
        }
    }

    @MainActor
    private static func makeBar() -> UIView {
        let bar = UIToolbar(frame: CGRect(x: 0, y: 0, width: 320, height: 44))
        bar.autoresizingMask = [.flexibleWidth]
        let done = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { _ in
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        })
        done.tintColor = UIColor(BojiColor.textPrimary)
        bar.items = [UIBarButtonItem(systemItem: .flexibleSpace), done]
        bar.sizeToFit()
        return bar
    }
}

private struct ClubAdaptivePickerStyle: ViewModifier {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ViewBuilder func body(content: Content) -> some View {
        if typeSize.isAccessibilitySize { content.pickerStyle(.menu) }
        else { content.pickerStyle(.segmented) }
    }
}

private struct ClubGlassSurface<S: Shape>: ViewModifier {
    let shape: S
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var colorScheme

    @ViewBuilder func body(content: Content) -> some View {
        if contrast == .increased {
            content.background(BojiColor.cardSurface, in: shape)
                .overlay { shape.stroke(BojiColor.outline, lineWidth: 1).allowsHitTesting(false) }
        } else {
            // BUILD196 v3：内容卡（L1）是实色、无阴影；浅色模式不再描边（靠底色差区分），深色模式 6% 白内描边。
            content.background(BojiColor.cardSurface, in: shape)
                .overlay {
                    if colorScheme == .dark {
                        shape.stroke(Color.white.opacity(0.06), lineWidth: 0.5)
                            .allowsHitTesting(false)
                    }
                }
        }
    }
}

private struct ClubFloatingGlass<S: InsettableShape>: ViewModifier {
    let shape: S
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    @ViewBuilder func body(content: Content) -> some View {
        if reduceTransparency || contrast == .increased {
            content.background(BojiColor.cardSurface, in: shape)
                .overlay { shape.stroke(BojiColor.outline, lineWidth: 1).allowsHitTesting(false) }
        } else if #available(iOS 26.0, *) {
            content.glassEffect(.regular.interactive(), in: shape)
        } else {
            content.background(.ultraThinMaterial, in: shape)
        }
    }
}

private struct ClubNativeGlassButtonModifier: ViewModifier {
    let prominent: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26.0, *), !reduceTransparency, contrast != .increased {
            if prominent { content.buttonStyle(.glassProminent) }
            else { content.buttonStyle(.glass) }
        } else if prominent {
            content.buttonStyle(.borderedProminent)
        } else {
            content.buttonStyle(.bordered)
        }
    }
}

private struct ClubBottomBarModifier<Bar: View>: ViewModifier {
    let bar: Bar
    @ViewBuilder func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) { bar }
    }
}


enum AppErrorText {
    static func message(_ error: Error, fallback: String = "暂时未能完成操作，请稍后重试。") -> String {
        let authored = (error as? AccountError)?.errorDescription
            ?? (error as? AIClientError)?.errorDescription
            ?? (error as? CloudSyncError)?.errorDescription
            ?? (error as? HealthImportError)?.errorDescription
        if let authored, !authored.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return authored
        }
        let system = error as NSError
        if system.domain == NSURLErrorDomain {
            switch system.code {
            case URLError.notConnectedToInternet.rawValue,
                 URLError.dataNotAllowed.rawValue,
                 URLError.internationalRoamingOff.rawValue:
                return "网络连接已断开，请连接网络后重试。"
            case URLError.networkConnectionLost.rawValue:
                return "网络波动导致请求中断，请重试。"
            case URLError.timedOut.rawValue:
                return "服务响应较慢，请稍候或点击立即重试。"
            case URLError.cancelled.rawValue:
                return "操作已取消。"
            default: return "暂时无法连接服务，请检查网络或点击重试。"
            }
        }
        return fallback
    }
}


enum ClubImage {
    nonisolated static func downsample(_ data: Data, pixels: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: max(1,pixels), kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }
    nonisolated static func preview(_ data: Data, pixels: Int) async -> UIImage? {
        await Task.detached(priority: .utility) { downsample(data, pixels: pixels) }.value
    }
}

struct ClubPhotoPreview: View {
    let data: Data
    var pixels: Int = 600
    @State private var image: UIImage?
    @State private var loaded = false
    var body: some View {
        Group {
            if let image { Image(uiImage:image).resizable().scaledToFit() }
            else if loaded { Image(systemName: "photo.badge.exclamationmark").accessibilityLabel("照片暂时无法读取") }
            else { ClubCompactWait(title: "正在读取照片…") }
        }.task(id: data) {
            loaded = false; image = nil
            let value = await ClubImage.preview(data, pixels: pixels)
            guard !Task.isCancelled else { return }; image = value; loaded = true
        }
    }
}


// Motion is opt-in so existing Home / R30 behavior stays unchanged.
enum ClubMotion {
    static let quick = Animation.easeOut(duration: 0.18)
    static let standard = Animation.easeInOut(duration: 0.26)
    static func transition(reduced: Bool) -> AnyTransition {
        reduced ? .opacity : .opacity.combined(with: .offset(y: 6))
    }
}

private struct ClubMotionModifier<Value: Equatable>: ViewModifier {
    let value: Value
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : ClubMotion.standard, value: value)
    }
}

private struct ClubRevealModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var revealed = false
    func body(content: Content) -> some View {
        content.opacity(revealed ? 1 : 0)
            .offset(y: revealed || reduceMotion ? 0 : 6)
            .task {
                withAnimation(reduceMotion ? nil : ClubMotion.standard) { revealed = true }
            }
    }
}

struct ClubMotionButton: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(configuration.role == .destructive ? Color.red : .primary)
            .frame(minHeight: ClubUI.minimumTap).contentShape(Rectangle())
            .opacity(configuration.isPressed && enabled ? 0.78 : 1)
            .scaleEffect(configuration.isPressed && enabled && !reduceMotion ? 0.985 : 1)
            .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: configuration.isPressed)
            .bojiPressHaptics(configuration.isPressed, enabled: enabled)
    }
}

// Time-driven motion has no repeatForever task to outlive its visible view.
// The decorative ring is indeterminate, never a fabricated completion percentage.
struct ClubActivityMark: View {
    var size: CGFloat = 28
    var tint: Color = ClubBrand.accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var visible = false
    @State private var inViewport = false
    private var moving: Bool { visible && inViewport && scenePhase == .active && !reduceMotion }
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !moving)) { context in
            let phase = moving ? context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.8) / 1.8 : 0
            ZStack {
                Circle().stroke(tint.opacity(0.12), lineWidth: 2)
                Circle().fill(tint.opacity(0.45))
                    .frame(width: size * 0.18, height: size * 0.18)
                    .scaleEffect(CGFloat(moving ? 0.9 + 0.12 * sin(phase * 2 * Double.pi) : 1))
                Circle().trim(from: 0, to: 0.26)
                    .stroke(tint.opacity(0.8), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(phase * 360 - 90))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .clubViewportVisibility($inViewport)
        .onAppear { visible = true }
        .onDisappear { visible = false }
    }
}

struct ClubLoadingCard: View {
    let title: String
    var detail: String? = nil
    var tint: Color = ClubBrand.accent
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                Image(systemName: "hourglass").font(.title3).foregroundStyle(tint)
                    .frame(width: 28).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).font(.subheadline.weight(.medium))
                    if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
            }
            ClubWaitBar(tint: tint)
        }
        .padding(.vertical, BojiSpace.general)
        .accessibilityElement(children: .combine)
        .clubReveal()
    }
}

struct ClubLoadingSkeleton: View {
    let title: String
    var rows: Int = 3
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var visible = false
    @State private var inViewport = false
    @State private var showPlaceholders = false
    private var moving: Bool { visible && inViewport && scenePhase == .active && !reduceMotion }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ClubLoadingCard(title: title)
            if showPlaceholders {
                TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !moving)) { context in
                    let pulse = moving ? 0.65 + 0.15 * sin(context.date.timeIntervalSinceReferenceDate * 3) : 0.65
                    VStack(spacing: 12) {
                        ForEach(0..<max(0, min(rows, 4)), id: \.self) { _ in
                            HStack(spacing: 14) {
                                RoundedRectangle(cornerRadius: BojiRadius.inner).fill(Color.primary.opacity(0.07)).frame(width: 54, height: 54)
                                VStack(alignment: .leading, spacing: 10) {
                                    RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.08)).frame(height: 11)
                                    RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.06)).frame(maxWidth: 140).frame(height: 9)
                                }
                                Spacer(minLength: 18)
                            }.padding(ClubUI.cardInset).background(ClubUI.surface, in: RoundedRectangle(cornerRadius: ClubUI.cardRadius, style: .continuous))
                        }
                    }.opacity(pulse)
                }
                .accessibilityHidden(true)
                .transition(.opacity)
            }
        }
        .clubViewportVisibility($inViewport)
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .task {
            // Quick responses never flash a full placeholder layout.
            do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : ClubMotion.quick) { showPlaceholders = true }
        }
    }
}

private struct ClubSuccessFeedbackModifier: ViewModifier {
    let title: String
    let trigger: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showing = false
    @State private var lastHandledTrigger = 0
    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if showing {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(ClubBrand.accent)
                    Text(title)
                }.font(.subheadline.weight(.medium))
                    .padding(.horizontal, BojiSpace.pageInset).padding(.vertical, BojiSpace.general)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.top, BojiSpace.tightRow)
                    .transition(ClubMotion.transition(reduced: reduceMotion))
                    .allowsHitTesting(false)
            }
        }
        .task(id: trigger) {
            guard trigger > lastHandledTrigger else { return }
            lastHandledTrigger = trigger
            withAnimation(reduceMotion ? nil : ClubMotion.quick) { showing = true }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : ClubMotion.quick) { showing = false }
        }
        .onDisappear { showing = false }
    }
}

extension View {
    func clubMotion<Value: Equatable>(value: Value) -> some View { modifier(ClubMotionModifier(value: value)) }
    func clubReveal() -> some View { modifier(ClubRevealModifier()) }
    func clubSuccessFeedback(_ title: String, trigger: Int) -> some View {
        modifier(ClubSuccessFeedbackModifier(title: title, trigger: trigger))
    }
}


// All AI waits use the same lightweight mark; task text comes from actual status.
struct AIProcessingMark: View {
    var size: CGFloat = 40
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var phase
    @State private var visible = false
    @State private var inViewport = false
    private var moving: Bool { visible && inViewport && !reduced && phase == .active }
    var body: some View {
        TimelineView(.animation(minimumInterval:1.0 / 15,paused:!moving)) { context in
            let angle = moving ? context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy:2.8) / 2.8 * .pi * 2 : .pi / 2
            BojiBrandMark(size:size)
                .opacity(moving ? 0.86 + 0.14 * sin(angle) : 1)
        }
        .frame(width:size,height:size).accessibilityHidden(true)
        .clubViewportVisibility($inViewport)
        .onAppear { visible = true }.onDisappear { visible = false }
    }
}

struct AILoadingCard: View {
    let title: String
    var detail: String? = nil
    var status: String? = nil
    var compact = false
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                if compact {
                    AIProcessingMark(size: 24)
                } else {
                    ZStack {
                        BojiBrandMosaicStage(mode: .ai, compact: true)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        Image(systemName: "sparkles")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                    }
                    .frame(width: 48, height: 48)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(BojiColor.outline.opacity(0.45), lineWidth: 0.6)
                    )
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).font(.body.weight(.semibold)).foregroundStyle(.primary)
                    if let detail { Text(detail).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                }
                Spacer(minLength: 0)
            }
            AIWaitProgress(status: status)
        }.padding(.vertical, BojiSpace.general).accessibilityElement(children: .combine)
    }
}

/// A moving segment communicates activity; it does not claim a measured percentage.
struct ClubWaitBar: View {
    var tint: Color = ClubBrand.accent
    var active = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var visible = false
    @State private var inViewport = false
    private var moving: Bool { active && visible && inViewport && scenePhase == .active && !reduceMotion }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24, paused: !moving)) { context in
            let phase = moving ? context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2) / 2 : 0.5
            GeometryReader { geometry in
                let width = max(0, geometry.size.width)
                ZStack(alignment: .leading) {
                    Capsule().fill(tint.opacity(0.12))
                    Capsule().fill(tint.opacity(active ? 1 : 0.45))
                        .frame(width: width * 0.34)
                        .offset(x: CGFloat(phase * 1.4 - 0.37) * width)
                }.clipShape(Capsule())
            }
        }
        .frame(height: 5)
        .accessibilityLabel("等待进度")
        .accessibilityValue(active ? "处理中，暂时没有准确百分比" : "等待继续")
        .clubViewportVisibility($inViewport)
        .onAppear { visible = true }
        .onDisappear { visible = false }
    }
}

struct AIWaitProgress: View {
    let status: String?
    private var phase: AIWaitPhase { AIWaitPhase(status: status) }
    private let titles = ["提交", "排队", "AI 处理", "完成"]
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if phase.showsStages {
                HStack(alignment: .top, spacing: 7) {
                    ForEach(titles.indices, id: \.self) { index in
                        stage(index)
                    }
                }.accessibilityHidden(true)
            } else {
                ClubWaitBar(active: phase.isActive).accessibilityHidden(true)
            }
            Text(phase.message).font(.footnote).foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            if phase.isActive {
                Text("可以先去记录，稍后回来查看结果。")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }.accessibilityElement(children: .combine)
    }
    private func stage(_ index: Int) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Group {
                if index == phase.activeStage {
                    ClubWaitBar()
                } else {
                    Capsule().fill(index < phase.completedStages ? ClubBrand.accent : Color.primary.opacity(0.08))
                        .frame(height: 5)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                if index < phase.completedStages { Image(systemName: "checkmark").font(.caption2) }
                Text(titles[index]).font(.caption)
            }.foregroundStyle(index <= (phase.activeStage ?? phase.completedStages - 1) ? ClubBrand.accent : Color.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Compact feedback for thumbnail and inline waits without changing their layout.
struct ClubCompactWait: View {
    var title: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title { Text(title).font(.caption).foregroundStyle(.secondary) }
            ClubWaitBar()
        }.frame(maxWidth: 160).padding(.horizontal, BojiSpace.tightRow)
            .accessibilityElement(children: .combine)
    }
}

/// Version comes from the installed build; this page never implies membership or AI availability.
struct BojiAboutView: View {
    private var version: String {
        let info = Bundle.main.infoDictionary ?? [:]
        return "\(info["CFBundleShortVersionString"] as? String ?? "—")（\(info["CFBundleVersion"] as? String ?? "—")）"
    }
    var body: some View { AboutSettings132() }
}

// MARK: - 训前倒计时舞台（3-2-1-GO 与手表试做共用）

/// 倒计时舞臺。圆环、脉冲、数字全部放在一个固定尺寸的 `ZStack` 里，永远同心；
/// 数字只用 `.contentTransition` 做数字滚动，不为每一秒重建视图，
/// 因此不会出现新旧数字同时占位、把整列顶开的错位。
///
/// 用法见 `PlanManagement.swift` 的训前预览页和 `BojiSenseTryOutView` 的手表试做页：
/// 两处原本各写一套，视觉与节奏并不一致，现在共用这一个。
struct BojiCountdownStage: View {
    /// 当前秒数；`isGo` 为真时忽略此值。
    var value: Int?
    /// 是否已进入 GO。
    var isGo: Bool
    /// 圆环进度 0...1。
    var ringProgress: Double
    /// 脉冲环是否处于扩散态。
    var ripple: Bool
    /// 数字下方的一句说明。
    var subtitle: String
    /// 强调色，GO 与完成态用。
    var accent: Color = BojiColor.emerald
    /// 主圆环直径，其余尺寸按比例推导。
    var diameter: CGFloat = 210
    /// 外部底色；`nil` 表示由调用方自己提供背景。
    var showsBackdrop: Bool = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var strokeWidth: CGFloat { max(3, diameter * 0.0286) }
    private var rippleDiameter: CGFloat { diameter * 1.171 }
    private var digitSize: CGFloat { diameter * 0.495 }
    private var goSize: CGFloat { diameter * 0.438 }

    var body: some View {
        VStack(spacing: diameter * 0.105) {
            Text(isGo ? "START" : "READY")
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .tracking(4.0)
                .foregroundStyle(isGo ? accent : Color.white.opacity(0.65))
                // 固定高度：从 READY 换成 START 时不会让下面的圆环跳一下。
                .frame(height: 18)

            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.12), lineWidth: strokeWidth)
                    .frame(width: diameter, height: diameter)

                Circle()
                    .trim(from: 0, to: isGo ? 1.0 : ringProgress)
                    .stroke(
                        isGo ? accent : Color.white,
                        style: StrokeStyle(lineWidth: strokeWidth, lineCap: .round)
                    )
                    .frame(width: diameter, height: diameter)
                    .rotationEffect(.degrees(-90))

                Circle()
                    .stroke(isGo ? accent.opacity(0.55) : Color.white.opacity(0.22), lineWidth: 1.5)
                    .frame(width: rippleDiameter, height: rippleDiameter)
                    .scaleEffect(ripple ? 1.2 : 0.94)
                    .opacity(ripple ? 0 : 0.9)

                if isGo {
                    Text("GO")
                        .font(.system(size: goSize, weight: .black, design: .rounded))
                        .foregroundStyle(accent)
                } else {
                    Text("\(value ?? 0)")
                        .font(.system(size: digitSize, weight: .black, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white)
                        .contentTransition(reduceMotion ? .identity : .numericText(countsDown: true))
                }
            }
            .frame(width: rippleDiameter, height: rippleDiameter)

            Text(subtitle)
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.white.opacity(0.65))
                .frame(height: 16)
        }
        .frame(maxWidth: .infinity, maxHeight: showsBackdrop ? .infinity : nil)
        .background {
            if showsBackdrop {
                Color.black.opacity(0.94).ignoresSafeArea()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isGo ? "开始" : "倒计时 \(value ?? 0)")
    }
}

// MARK: - Brand Opening · 开场到结尾的溶解

/// 开场只播一次的开关。整体关掉就把 isEnabled 置 false。
enum BojiBrandOpeningGate {
    /// 是否允许播开场。
    static var isEnabled = true
    /// 默认每个进程只播一次，热启动不重复打断。
    static var playsOncePerProcess = true

    private static var consumed = false

    static func claim() -> Bool {
        guard isEnabled else { return false }
        guard playsOncePerProcess else { return true }
        if consumed { return false }
        consumed = true
        return true
    }

    /// 调试用：让开场重新可用。
    static func reset() { consumed = false }
}

/// 开场 → 结尾溶解。
///
/// 顺序：品牌标志浮在磨砂玻璃上 → 两行字依次转进来 → 标志点亮（柔光 + 细环）
/// → 整体溶解露出 App。全程可点一下跳过；开了「减弱动态效果」就直接静止成片再淡出。
///
/// 没有引第三方包：GlassIntroKit 要求 iOS 26，而本工程最低 17.0，
/// 所以这里用系统材质复刻同一套节奏，低版本一样能跑。
struct BojiBrandOpeningCover: View {
    var onFinish: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var assembly = BojiLogoAssemblyState()
    @State private var titleShown = false
    @State private var coverOpacity: Double = 1
    @State private var exitScale: CGFloat = 1
    @State private var finished = false

    var body: some View {
        ZStack {
            Color("LaunchBackground").ignoresSafeArea()
            VStack(spacing: 22) {
                // BUILD185 #18：开屏只留 logo 动画，去掉「BOJI CLUB」英文小字和「练过的，都看得见。」。
                BojiLogoAssembly(state: assembly)
                    .frame(width: 96, height: 102)
                    .scaleEffect(exitScale)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { finishNow() }
        .opacity(coverOpacity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("薄肌俱乐部")
        .task { await play() }
    }

    // MARK: 节奏（约 1.3 秒）：竖笔长出 → 碗形描出 → 斜带滑入 → 顶盖落下 → 光扫过 → 溶解

    @MainActor
    private func play() async {
        if reduceMotion {
            var tx = Transaction(); tx.disablesAnimations = true
            withTransaction(tx) { assembly = .complete; titleShown = true }
            try? await Task.sleep(for: .milliseconds(600))
            await dissolve(duration: 0.25)
            return
        }
        withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) { assembly.stem = 1 }
        try? await Task.sleep(for: .milliseconds(140))
        withAnimation(.easeOut(duration: 0.42)) { assembly.bowl = 1 }
        try? await Task.sleep(for: .milliseconds(200))
        withAnimation(.spring(response: 0.46, dampingFraction: 0.78)) { assembly.ribbon = 1 }
        try? await Task.sleep(for: .milliseconds(170))
        withAnimation(.spring(response: 0.38, dampingFraction: 0.58)) { assembly.cap = 1 }
        try? await Task.sleep(for: .milliseconds(160))
        withAnimation(.easeOut(duration: 0.4)) { titleShown = true }
        withAnimation(.easeInOut(duration: 0.55)) { assembly.shine = 1 }
        try? await Task.sleep(for: .milliseconds(520))
        guard !Task.isCancelled else { return }
        await dissolve(duration: 0.4)
    }

    @MainActor
    private func dissolve(duration: Double) async {
        withAnimation(.easeInOut(duration: duration)) {
            coverOpacity = 0
            exitScale = 0.86
        }
        try? await Task.sleep(for: .milliseconds(Int(duration * 1000)))
        finishNow()
    }

    @MainActor
    private func finishNow() {
        guard !finished else { return }
        finished = true
        onFinish()
    }
}

// MARK: - BUILD169：Logo 组装动画（开屏、登录页共用）

/// 四块矢量各自的进度 0…1；shine 为扫光进度。
struct BojiLogoAssemblyState: Equatable {
    var stem: CGFloat = 0
    var bowl: CGFloat = 0
    var ribbon: CGFloat = 0
    var cap: CGFloat = 0
    var shine: CGFloat = 0
    static let complete = BojiLogoAssemblyState(stem: 1, bowl: 1, ribbon: 1, cap: 1, shine: 1)
}

/// 直接用 App 图标的四块矢量（BojiLogoGeometry）逐块拼出 logo。
struct BojiLogoAssembly: View {
    var state: BojiLogoAssemblyState
    @Environment(\.colorScheme) private var scheme

    private func color(_ layer: BojiLogoGeometry.Layer) -> Color {
        let dark = scheme == .dark
        switch layer {
        case .stem: return dark ? Color(red: 0.46, green: 0.50, blue: 0.57) : Color(red: 0.831, green: 0.847, blue: 0.875)
        case .bowl: return dark ? Color(red: 0.58, green: 0.70, blue: 0.86) : Color(red: 0.706, green: 0.776, blue: 0.878)
        case .ribbon: return dark ? Color(red: 0.45, green: 0.61, blue: 0.80) : Color(red: 0.475, green: 0.580, blue: 0.722)
        case .cap: return dark ? Color(red: 0.86, green: 0.89, blue: 0.94) : Color(red: 0.259, green: 0.282, blue: 0.322)
        }
    }

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            ZStack {
                // 竖笔：从底部长出来
                BojiLogoPiece(layer: .stem).fill(color(.stem))
                    .scaleEffect(x: 1, y: max(0.001, state.stem), anchor: .bottom)
                    .opacity(state.stem > 0 ? 1 : 0)
                // 碗形：先描边，再填色
                BojiLogoPiece(layer: .bowl)
                    .trim(from: 0, to: state.bowl)
                    .stroke(color(.bowl), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                BojiLogoPiece(layer: .bowl).fill(color(.bowl))
                    .opacity(Double(max(0, state.bowl - 0.55) / 0.45))
                // 斜带：从左下滑入
                BojiLogoPiece(layer: .ribbon).fill(color(.ribbon))
                    .offset(x: -h * 0.22 * (1 - state.ribbon), y: h * 0.16 * (1 - state.ribbon))
                    .opacity(Double(state.ribbon))
                // 顶盖：从上方落下
                BojiLogoPiece(layer: .cap).fill(color(.cap))
                    .offset(y: -h * 0.35 * (1 - state.cap))
                    .opacity(Double(min(1, state.cap * 1.6)))
            }
            .overlay {
                // 扫光：一道斜向高光从左扫到右，只落在 logo 形状内
                LinearGradient(colors: [.clear, Color.white.opacity(0.55), .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: geo.size.width * 0.45)
                    .rotationEffect(.degrees(18))
                    .offset(x: geo.size.width * (-0.9 + 1.8 * state.shine))
                    .opacity(state.shine > 0 && state.shine < 1 ? 1 : 0)
                    .mask {
                        ZStack { ForEach(BojiLogoGeometry.Layer.allCases, id: \.self) { BojiLogoPiece(layer: $0) } }
                    }
                    .allowsHitTesting(false)
            }
        }
        .aspectRatio(BojiLogoGeometry.canvas.width / BojiLogoGeometry.canvas.height, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// 单块 logo 矢量，按容器尺寸缩放。
struct BojiLogoPiece: Shape {
    let layer: BojiLogoGeometry.Layer
    func path(in rect: CGRect) -> Path {
        var transform = CGAffineTransform(scaleX: rect.width / BojiLogoGeometry.canvas.width, y: rect.height / BojiLogoGeometry.canvas.height)
        guard let scaled = BojiLogoGeometry.path(layer).copy(using: &transform) else { return Path() }
        return Path(scaled)
    }
}

extension Notification.Name {
    /// v13 #11：从灵动岛/深链冷启动进入训练时立即跳过开屏遮罩，避免先闪开屏/首页再跳训练页。
    static let bojiDismissBrandOpening = Notification.Name("boji.dismissBrandOpening")
}

@MainActor
enum BojiPendingDeepLink {
    private static var storedURL: URL?
    static func stash(_ url: URL) { storedURL = url }
    static func take() -> URL? {
        defer { storedURL = nil }
        return storedURL
    }
}

private struct BojiBrandOpeningModifier: ViewModifier {
    @State private var isShowing: Bool

    init() {
        _isShowing = State(initialValue: BojiBrandOpeningGate.claim())
    }

    func body(content: Content) -> some View {
        content.overlay {
            if isShowing {
                BojiBrandOpeningCover { isShowing = false }
                    .transition(.opacity)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .bojiDismissBrandOpening)) { _ in
            var plain = Transaction()
            plain.disablesAnimations = true
            withTransaction(plain) { isShowing = false }
        }
    }
}

extension View {
    /// 挂在根视图上即可：开场播完自动移除，不占用后续布局。
    func bojiBrandOpening() -> some View {
        modifier(BojiBrandOpeningModifier())
    }
}

// MARK: - 设置 / 列表式卡片：统一行与卡片

/// 卡片容器给内容留的横向内边距。
/// 分隔线的 64 / 21 是「距卡片边缘」的绝对数，容器有内边距时必须减掉，
/// 否则同一个 64 在 `BojiGlassCard`（内边距 18）里会变成 82。用环境值自动传递，
/// 页面不需要知道自己的容器垫了多少。
private struct ClubCardContentInsetKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    var clubCardContentInset: CGFloat {
        get { self[ClubCardContentInsetKey.self] }
        set { self[ClubCardContentInsetKey.self] = newValue }
    }
}

/// 页面是否已经自己给卡片留了左右外边距（`clubPageCardMargin()`）。
/// 由页面容器统一垫 21 时置 true，页面里的 `AppListCard` 就不再重复留白，
/// 否则「容器 16 + 卡片 21 = 37」这类叠加会让同一页的卡片边缘对不齐。
private struct ClubPageProvidesCardMarginKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var clubPageProvidesCardMargin: Bool {
        get { self[ClubPageProvidesCardMarginKey.self] }
        set { self[ClubPageProvidesCardMarginKey.self] = newValue }
    }
}

/// 一行设置项的数据描述，供 `AppListRows` 自动排布并插入分隔线。
struct AppListRowItem: Identifiable {
    let id: String
    var symbol: String
    var title: String
    var subtitle: String? = nil
    /// 右侧状态文字（「需处理」「未安装」这类）。
    var statusText: String? = nil
    /// 右侧状态点颜色。和 `statusText` 可同时存在。
    var statusDotColor: Color? = nil
    var showsChevron: Bool = false

    init(id: String? = nil, symbol: String, title: String, subtitle: String? = nil,
         statusText: String? = nil, statusDotColor: Color? = nil, showsChevron: Bool = false) {
        self.id = id ?? "\(symbol)|\(title)"
        self.symbol = symbol
        self.title = title
        self.subtitle = subtitle
        self.statusText = statusText
        self.statusDotColor = statusDotColor
        self.showsChevron = showsChevron
    }
}

/// 设置列表的单行。图标列定宽，标题与字号全部取自 `ListMetrics`，
/// 右侧可带状态文字 / 状态点 / chevron。
/// 自身不加左右留白：原生 List 用 `.listRowInsets` 给，自绘卡片由 `AppListCard` 给。
struct AppListRow<Trailing: View>: View {
    let symbol: String
    let title: String
    var subtitle: String? = nil
    var showsChevron: Bool = true
    var statusText: String? = nil
    var statusDotColor: Color? = nil
    /// 标题最多几行。默认 1 行；整句说明类的内容放宽，避免截断原文。
    var titleLineLimit: Int = 1
    @ViewBuilder var trailing: () -> Trailing

    init(symbol: String, title: String, subtitle: String? = nil, showsChevron: Bool = true,
         statusText: String? = nil, statusDotColor: Color? = nil, titleLineLimit: Int = 1,
         @ViewBuilder trailing: @escaping () -> Trailing) {
        self.symbol = symbol
        self.title = title
        self.subtitle = subtitle
        self.showsChevron = showsChevron
        self.statusText = statusText
        self.statusDotColor = statusDotColor
        self.titleLineLimit = titleLineLimit
        self.trailing = trailing
    }

    private var hasSubtitle: Bool { !(subtitle ?? "").isEmpty }

    var body: some View {
        HStack(alignment: .center, spacing: ListMetrics.iconTitleSpacing) {
            Image(systemName: symbol)
                .font(.system(size: ListMetrics.iconSize, weight: .medium))
                .foregroundStyle(BojiColor.textPrimary)
                .frame(width: ListMetrics.iconColumnWidth, height: ListMetrics.iconColumnWidth, alignment: .center)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: ListMetrics.titleFontSize, weight: .regular))
                    .foregroundStyle(BojiColor.textPrimary)
                    .lineLimit(titleLineLimit)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: ListMetrics.subtitleFontSize, weight: .regular))
                        .foregroundStyle(BojiColor.textSecondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if let statusDotColor {
                Circle().fill(statusDotColor).frame(width: 7, height: 7)
            }
            if let statusText {
                Text(statusText)
                    .font(.system(size: ListMetrics.trailingFontSize, weight: .regular))
                    .foregroundStyle(BojiColor.textSecondary)
                    .lineLimit(1)
            }
            trailing()
            if showsChevron {
                BojiDisclosureChevron()
            }
        }
        .frame(minHeight: hasSubtitle ? ListMetrics.rowHeightWithSubtitle : ListMetrics.rowHeight)
        .contentShape(Rectangle())
    }
}

/// 列表行右侧的 chevron：和系统 `NavigationLink` 画的那枚同一个样子（13pt semibold、tertiaryLabel）。
/// 原来自绘的是 14pt + textTertiary，比系统那枚粗、深，两种行放在同一张卡里一眼能看出来。
struct BojiDisclosureChevron: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Color(uiColor: .tertiaryLabel))
            .accessibilityHidden(true)
    }
}

extension AppListRow where Trailing == EmptyView {
    init(symbol: String, title: String, subtitle: String? = nil, showsChevron: Bool = true,
         statusText: String? = nil, statusDotColor: Color? = nil, titleLineLimit: Int = 1) {
        self.init(symbol: symbol, title: title, subtitle: subtitle, showsChevron: showsChevron,
                  statusText: statusText, statusDotColor: statusDotColor,
                  titleLineLimit: titleLineLimit) { EmptyView() }
    }
}

/// 分隔线本体：全 App 只有这一段画线代码。
/// 粗细是 `ListMetrics.hairline`（1 / UIScreen.main.scale = 0.33pt），颜色 `BojiColor.listDivider`。
/// 两个 `inset` 都是「距卡片边缘」的绝对值，因此卡片外边距怎么变，线都跟着卡片走，
/// 不会出现写死屏幕坐标后一改边距就错位的情况。
struct ClubHairlineBar: View {
    var leading: CGFloat
    var trailing: CGFloat

    var body: some View {
        Rectangle()
            .fill(BojiColor.listDivider)
            .frame(height: ListMetrics.hairline)
            .padding(.leading, max(0, leading))
            .padding(.trailing, trailing)
    }
}

/// 卡片内行与行之间的分隔线。
/// 容器内边距由环境值 `clubCardContentInset` 自动扣减（`BojiGlassCard` 垫 18，`AppListCard` 垫 0）。
struct AppListHairline: View {
    @Environment(\.clubCardContentInset) private var contentInset

    var body: some View {
        ClubHairlineBar(
            leading: ListMetrics.dividerLeadingInset - contentInset,
            trailing: max(0, ListMetrics.dividerTrailingInset - contentInset)
        )
    }
}

/// 原生 `List` 行底部的分隔线，与 `AppListHairline` 共用 `ClubHairlineBar`，粗细与颜色完全一致。
///
/// 为什么不用系统分隔线：它的粗细由 iOS 决定（3x 屏上是 3px，约 1pt），
/// 代码里没有旋钮能把它压到 `ListMetrics.hairline`。所以系统线一律关掉，改成自绘。
///
/// inset 仍是「距卡片边缘」的绝对值，只是这里要减掉行内留白：
/// 行内容已被 `listRowInsets` 左缩 22、右缩 18，所以起点补 64-22、终点外扩 1（18 → 17）。
struct ListRowHairline: View {
    var body: some View {
        ClubHairlineBar(
            leading: ListMetrics.dividerLeadingInset - ListMetrics.horizontalPadding,
            // 行内容右端离卡片 18，线要落在 17，所以外扩 1（负值即外扩）。
            trailing: ListMetrics.dividerTrailingInset - ListMetrics.rowTrailingInset
        )
    }
}

/// 一叠设置行：自动在行与行之间插分隔线，最后一行不画。
struct AppListRows: View {
    let items: [AppListRowItem]
    var onSelect: ((AppListRowItem) -> Void)? = nil

    var body: some View {
        VStack(spacing: 0) {
            ForEach(items.indices, id: \.self) { index in
                let item = items[index]
                Group {
                    if let onSelect {
                        Button {
                            BojiHaptics.tick()
                            onSelect(item)
                        } label: {
                            AppListRow(symbol: item.symbol, title: item.title, subtitle: item.subtitle,
                                       showsChevron: item.showsChevron, statusText: item.statusText,
                                       statusDotColor: item.statusDotColor)
                        }
                        .buttonStyle(.bojiTap)
                    } else {
                        AppListRow(symbol: item.symbol, title: item.title, subtitle: item.subtitle,
                                   showsChevron: item.showsChevron, statusText: item.statusText,
                                   statusDotColor: item.statusDotColor)
                    }
                }
                .padding(.horizontal, ListMetrics.horizontalPadding)
                if index < items.count - 1 { AppListHairline() }
            }
        }
    }
}

/// 白色圆角卡片，包裹若干行。左右外边距与圆角沿用列表卡片规格。
struct AppListCard<Content: View>: View {
    @Environment(\.clubPageProvidesCardMargin) private var pageProvidesMargin
    var radius: CGFloat = ListMetrics.cardCornerRadius
    var horizontalMargin: CGFloat = ListMetrics.cardHorizontalMargin
    @ViewBuilder var content: () -> Content

    init(radius: CGFloat = ListMetrics.cardCornerRadius,
         horizontalMargin: CGFloat = ListMetrics.cardHorizontalMargin,
         @ViewBuilder content: @escaping () -> Content) {
        self.radius = radius
        self.horizontalMargin = horizontalMargin
        self.content = content
    }

    var body: some View {
        VStack(spacing: 0) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            // 页面容器已经垫过 21 时这里归零，避免 16 / 21 叠加成 37。
            .padding(.horizontal, pageProvidesMargin ? 0 : horizontalMargin)
    }
}

// MARK: - 原生 List 上的设置行：一次挂上，永不再漏

extension View {
    /// 原生 `List` 里的一行设置项：去掉 List 默认内边距（行才真的是 52pt），
    /// 并把分隔线起点对齐到文字起点。
    ///
    /// 以前这两行是每个调用点各抄一遍，结果漏了十几个页面；收成 modifier 后
    /// 只要挂上就符合规格，也不再出现「有的页面对齐了、有的没有」。
    ///
    /// 分隔线起点必须减掉行内留白：系统是按「行内容左边缘」算这个 guide 的，
    /// 而行内容已经被 `listRowInsets` 推到 22，直接写 64 会落在 86。
    func clubSettingsRowChrome() -> some View {
        self
            .listRowInsets(EdgeInsets(top: 0,
                                      leading: ListMetrics.horizontalPadding,
                                      bottom: 0,
                                      trailing: ListMetrics.rowTrailingInset))
            .alignmentGuide(.listRowSeparatorLeading) { _ in
                max(0, ListMetrics.dividerLeadingInset - ListMetrics.horizontalPadding)
            }
            .listRowSeparatorTint(BojiColor.listDivider)
    }

    /// 原生 `List` 行的分隔线：关掉系统线，改用和自绘卡片同一段画线代码（`ListRowHairline`）。
    /// 系统线的粗细是 iOS 定的（3x 屏约 1pt），只有自绘才能落在 `ListMetrics.hairline`。
    func clubSettingsRowDivider() -> some View {
        self
            .listRowSeparator(.hidden)
            .overlay(alignment: .bottom) { ListRowHairline() }
    }

    /// 滚动页面的卡片外边距：整页统一 21，页内的 `AppListCard` 不再重复留白，
    /// 这样列表卡片和玻璃大卡片（今日简报、上周报告这类）左右边缘天然对齐。
    func clubPageCardMargin() -> some View {
        self
            .padding(.horizontal, ListMetrics.cardHorizontalMargin)
            .environment(\.clubPageProvidesCardMargin, true)
    }

    /// 设置页整张 `List` 的统一外观：灰底、隐藏系统背景、卡片间距、最小行高。
    /// 页面级背景只走 `Color.appBackground`。
    ///
    /// 行背景必须显式给白：`insetGrouped` 的卡片是靠 `listRowBackground` 画的，
    /// 只把背景刷成灰色而不给白，页面会变成「灰底灰行」，和自绘卡片页对不上。
    func clubSettingsListChrome() -> some View {
        self
            .listStyle(.insetGrouped)
            .bojiSectionSpacing(ListMetrics.cardSpacing)
            .bojiMargins(.horizontal, ListMetrics.cardHorizontalMargin)
            .listRowBackground(BojiColor.cardSurface)
            .environment(\.defaultMinListRowHeight, ListMetrics.rowHeight)
            .scrollContentBackground(.hidden)
            .background(Color.appBackground)
    }
}

/// 设置页的标准导航行：图标 + 标题 + 可选右侧状态 + 系统 chevron。
/// 包住 `NavigationLink`，避免每个页面重写 `AppListRow + listRowInsets + alignmentGuide` 三件套。
struct ClubSettingsLink<Trailing: View, Destination: View>: View {
    let symbol: String
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var trailing: () -> Trailing
    @ViewBuilder var destination: () -> Destination

    var body: some View {
        NavigationLink {
            destination()
                .clubPushDestination132()
                .toolbar(.hidden, for: .tabBar)
        } label: {
            AppListRow(symbol: symbol, title: title, subtitle: subtitle,
                       showsChevron: false, trailing: trailing)
        }
        .clubSettingsRowChrome()
    }
}

extension ClubSettingsLink where Trailing == EmptyView {
    init(symbol: String, title: String, subtitle: String? = nil,
         @ViewBuilder destination: @escaping () -> Destination) {
        self.init(symbol: symbol, title: title, subtitle: subtitle,
                  trailing: { EmptyView() }, destination: destination)
    }
}

/// 自绘卡片（`AppListCard` / `BojiGlassCard`）里的导航行。
///
/// `NavigationLink` 在非 `List` 容器里**不会**自动画 chevron，所以由 `AppListRow` 自己画；
/// 左留白 22、右留白收到 19（`chevronTrailingInset`），箭头才落在规格位置上。
struct ClubListNavRow<Destination: View>: View {
    let symbol: String
    let title: String
    var subtitle: String? = nil
    var statusText: String? = nil
    var statusDotColor: Color? = nil
    @ViewBuilder var destination: () -> Destination

    var body: some View {
        NavigationLink {
            destination()
                .clubPushDestination132()
                .toolbar(.hidden, for: .tabBar)
        } label: {
            AppListRow(symbol: symbol, title: title, subtitle: subtitle,
                       statusText: statusText, statusDotColor: statusDotColor)
        }
        .buttonStyle(.bojiTapRow)
        .padding(.leading, ListMetrics.horizontalPadding)
        .padding(.trailing, ListMetrics.chevronTrailingInset)
    }
}

/// 自绘卡片里的只读状态行：图标 + 标题 + 右侧状态点/状态文字，不可点、无箭头。
/// 和 `ClubListNavRow` 同一套留白，所以混排时图标列与文字起点仍然对齐。
struct ClubListInfoRow: View {
    let symbol: String
    let title: String
    var subtitle: String? = nil
    var statusText: String? = nil
    var statusDotColor: Color? = nil
    var showsChevron = false

    var body: some View {
        AppListRow(symbol: symbol, title: title, subtitle: subtitle,
                   showsChevron: showsChevron, statusText: statusText, statusDotColor: statusDotColor)
            .padding(.leading, ListMetrics.horizontalPadding)
            .padding(.trailing, showsChevron ? ListMetrics.chevronTrailingInset : ListMetrics.horizontalPadding)
    }
}

/// 自绘卡片里的动作行（不是跳转）：右侧可放状态文字 / 状态点 / 自定义视图。
struct ClubListActionRow<Trailing: View>: View {
    let symbol: String
    let title: String
    var subtitle: String? = nil
    var statusText: String? = nil
    var statusDotColor: Color? = nil
    var showsChevron = false
    let action: () -> Void
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        Button {
            BojiHaptics.tick()
            action()
        } label: {
            AppListRow(symbol: symbol, title: title, subtitle: subtitle,
                       showsChevron: showsChevron, statusText: statusText,
                       statusDotColor: statusDotColor, trailing: trailing)
        }
        .buttonStyle(.bojiTap)
        .padding(.leading, ListMetrics.horizontalPadding)
        .padding(.trailing, showsChevron ? ListMetrics.chevronTrailingInset : ListMetrics.horizontalPadding)
    }
}

extension ClubListActionRow where Trailing == EmptyView {
    init(symbol: String, title: String, subtitle: String? = nil,
         statusText: String? = nil, statusDotColor: Color? = nil,
         showsChevron: Bool = false, action: @escaping () -> Void) {
        self.init(symbol: symbol, title: title, subtitle: subtitle, statusText: statusText,
                  statusDotColor: statusDotColor, showsChevron: showsChevron,
                  action: action, trailing: { EmptyView() })
    }
}

/// 自绘卡片里的开关行：图标列宽/字号、标题字号、行高全部取自 `ListMetrics`，右侧是开关。
/// 与 `ClubAIToggleRow` 同一套视觉，区别是自带左右留白，可直接放进 `AppListCard`。
struct ClubListToggleRow: View {
    let symbol: String
    let title: String
    var subtitle: String? = nil
    @Binding var isOn: Bool

    private var hasSubtitle: Bool { !(subtitle ?? "").isEmpty }

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(alignment: .center, spacing: ListMetrics.iconTitleSpacing) {
                ClubAIIconTile(symbol: symbol)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: ListMetrics.titleFontSize, weight: .regular))
                        .foregroundStyle(BojiColor.textPrimary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: ListMetrics.subtitleFontSize, weight: .regular))
                            .foregroundStyle(BojiColor.textSecondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 10)
            }
        }
        .tint(BojiColor.emerald)
        .frame(minHeight: hasSubtitle ? ListMetrics.rowHeightWithSubtitle : ListMetrics.rowHeight)
        .padding(.leading, ListMetrics.horizontalPadding)
        .padding(.trailing, ListMetrics.horizontalPadding)
    }
}

/// 自绘卡片里的行外壳：只负责「行高 + 左右留白」，内容自己决定。
/// 给 DatePicker / Picker / 自定义 HStack 这类没法套 `AppListRow` 的行用，
/// 避免每个页面各自写 `.padding(.horizontal, 22)` 和 52，写着写着就漏。
struct ClubListCustomRow<Content: View>: View {
    var trailingPadding: CGFloat = ListMetrics.horizontalPadding
    var showsChevron = false
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .frame(minHeight: ListMetrics.rowHeight)
            .padding(.leading, ListMetrics.horizontalPadding)
            .padding(.trailing, showsChevron ? ListMetrics.chevronTrailingInset : trailingPadding)
    }
}


// MARK: - BUILD168 P1-1：全屏训练流程统一呈现

/// 跑步驾驶舱这类「全屏训练流程」统一从**当前最上层**的控制器弹出，而不是挂在 RootView 上。
///
/// 原来驾驶舱是 RootView 的 fullScreenCover，而训练页、建训 sheet、有氧选择 sheet 都在它下面的呈现链上：
/// 同一条链上已经有 modal 时，RootView 再弹就会失败（点开始跑步没反应 / 要等一会儿），
/// 只好让 ClubAIShell 在驾驶舱出现时把训练页等全部强行关掉——跑完回来，原来的训练页也没了。
/// 现在：从最上层弹出，不需要任何人让位；关闭后回到发起的那一页。
@MainActor
final class BojiFlowPresenter: ObservableObject {
    static let shared = BojiFlowPresenter()

    /// 当前正在呈现（或排队等待呈现）的流程 id。
    @Published private(set) var activeFlowID: String?
    /// 由 App 注入：给 UIKit 承载的 SwiftUI 内容补齐 environmentObject。
    var environment: ((AnyView) -> AnyView)?

    private weak var host: UIViewController?
    private var pending: (id: String, make: () -> AnyView, onDismissed: (() -> Void)?)?
    private var attempts = 0

    var isPresenting: Bool { activeFlowID != nil }

    func present<Content: View>(id: String, onDismissed: (() -> Void)? = nil, @ViewBuilder content: @escaping () -> Content) {
        guard activeFlowID == nil else { return }
        activeFlowID = id
        pending = (id, { AnyView(content()) }, onDismissed)
        attempts = 0
        attemptPresent()
    }

    func dismiss(id: String) {
        guard activeFlowID == id else { return }
        if pending != nil {
            pending = nil
            activeFlowID = nil
            return
        }
        guard let host, let presenter = host.presentingViewController else {
            activeFlowID = nil
            return
        }
        presenter.dismiss(animated: true)
    }

    /// 上一个 modal 还在转场时不硬弹：等它结束再弹（最多约 5 秒），不靠 asyncAfter 猜时长。
    private func attemptPresent() {
        guard let request = pending else { return }
        guard let top = Self.topController(),
              top.transitionCoordinator == nil,
              !top.isBeingDismissed, !top.isBeingPresented,
              !(top is UIAlertController) else {
            attempts += 1
            if attempts > 40 {
                // BUILD170：原来这里静默放弃，引擎仍以为驾驶舱在前台——人看不到跑步页，
                // 下次视图重建时又突然弹出。现在把「没弹出来」也当成关闭回调出去，由发起方决定怎么处理。
                pending = nil
                activeFlowID = nil
                request.onDismissed?()
                return
            }
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(120))
                self?.attemptPresent()
            }
            return
        }
        pending = nil
        let content = request.make()
        let controller = BojiFlowHostingController(rootView: environment?(content) ?? content)
        controller.modalPresentationStyle = .fullScreen
        controller.view.backgroundColor = UIColor(Color.appBackground)
        controller.onDismissed = { [weak self] in
            guard let self, self.activeFlowID == request.id else { return }
            self.activeFlowID = nil
            self.host = nil
            request.onDismissed?()
        }
        host = controller
        top.present(controller, animated: true)
    }

    static func rootController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = scenes.flatMap(\.windows)
        return (windows.first(where: \.isKeyWindow) ?? windows.first)?.rootViewController
    }

    static func topController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = scenes.flatMap(\.windows)
        let window = windows.first(where: \.isKeyWindow) ?? windows.first
        var top = window?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed {
            top = next
        }
        return top
    }
}

final class BojiFlowHostingController: UIHostingController<AnyView> {
    var onDismissed: (@MainActor () -> Void)?

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // 只在自己被真正关掉时回调；被别的全屏页盖住时 presentingViewController 仍在。
        guard isBeingDismissed || presentingViewController == nil else { return }
        let callback = onDismissed
        onDismissed = nil
        callback?()
    }
}

#if DEBUG
/// BUILD168 P1-1：DEBUG 呈现审计。每次 present / dismiss 打一条日志（Console 里按 category「presentation」过滤），
/// 「刚关掉一个页面 0.35 秒内又自动弹出另一个」时额外打一条 fault——这正是「关掉完成页又跳进记录组数」这类 bug 的特征。
@MainActor
enum BojiPresentationAudit {
    static let log = Logger(subsystem: "com.bojiclub.app", category: "presentation")
    static var lastDismiss: (at: Date, name: String)?
    private static var installed = false

    static func install() {
        guard !installed else { return }
        installed = true
        exchange(#selector(UIViewController.present(_:animated:completion:)), #selector(UIViewController.boji_auditPresent(_:animated:completion:)))
        exchange(#selector(UIViewController.dismiss(animated:completion:)), #selector(UIViewController.boji_auditDismiss(animated:completion:)))
    }

    private static func exchange(_ original: Selector, _ replacement: Selector) {
        guard let a = class_getInstanceMethod(UIViewController.self, original),
              let b = class_getInstanceMethod(UIViewController.self, replacement) else { return }
        method_exchangeImplementations(a, b)
    }
}

extension UIViewController {
    @objc func boji_auditPresent(_ controller: UIViewController, animated: Bool, completion: (() -> Void)?) {
        let name = String(describing: type(of: controller))
        let presenter = String(describing: type(of: self))
        if let last = BojiPresentationAudit.lastDismiss, Date().timeIntervalSince(last.at) < 0.35, !(controller is UIAlertController) {
            BojiPresentationAudit.log.fault("⚠️ 关闭 \(last.name, privacy: .public) 后 \(Int(Date().timeIntervalSince(last.at) * 1000)) ms 又弹出 \(name, privacy: .public)（presenter: \(presenter, privacy: .public)）")
        }
        if presentedViewController != nil {
            BojiPresentationAudit.log.error("⚠️ \(presenter, privacy: .public) 已在呈现 \(String(describing: type(of: self.presentedViewController!)), privacy: .public)，又要求弹出 \(name, privacy: .public)")
        }
        BojiPresentationAudit.log.debug("present \(name, privacy: .public) on \(presenter, privacy: .public)")
        boji_auditPresent(controller, animated: animated, completion: completion)
    }

    @objc func boji_auditDismiss(animated: Bool, completion: (() -> Void)?) {
        let target = presentedViewController ?? self
        let name = String(describing: type(of: target))
        BojiPresentationAudit.lastDismiss = (Date(), name)
        BojiPresentationAudit.log.debug("dismiss \(name, privacy: .public)")
        boji_auditDismiss(animated: animated, completion: completion)
    }
}
#endif

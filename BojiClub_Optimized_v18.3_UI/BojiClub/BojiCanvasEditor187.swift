import SwiftUI
import PhotosUI
import UIKit

// MARK: - BUILD187 #1：「我的画面」全屏编辑（照着 iOS 锁屏壁纸的编辑方式）
//
// 原来的问题：
// · 从「主题设置」进来时传的是写死的屏幕比例 0.46 和默认结构位置，首页实际按真机整屏和量到的位置画，两边对不上；
// · 编辑预览是可滚动页面里一张 260pt 宽的小卡，上下拖照片会被页面滚动抢走；
// · 缩放最小只能到刚好铺满、而且总以构图点为中心，跟不上双指；
// · 选完图就直接存下、替换了首页，没有「确定」这一步。
//
// 现在：
// · 全屏 1:1 就是首页本身的尺寸，构图参数用首页量到的真实值（BojiCanvasStore.layoutGuide），和首页同一套几何；
// · 单指拖动、双指以两指中间为中心缩放（1–4 倍）、双击在铺满 / 2 倍之间切换；拖过头有橡皮筋回弹，碰到边轻震一下；
// · 点一下画面隐藏 / 显示首页结构示意；
// · 所有改动都在草稿里，点「设为壁纸」才写入，「取消」什么都不改。

struct BojiCanvasFullEditor: View {
    @ObservedObject var store: BojiCanvasStore
    let palette: BojiThemePalette
    /// 从「主题设置」选好的照片直接带进来（还没写入）。nil = 编辑当前壁纸。
    var initialImage: UIImage? = nil
    /// 点了「设为壁纸」。
    var onApplied: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // 草稿
    @State private var source: UIImage?
    @State private var subject: UIImage?
    @State private var settings = BojiCanvasSettings()
    @State private var imageChanged = false
    @State private var preview: BojiCanvasProcessor.Rendered?
    @State private var processing = false
    @State private var renderTask: Task<Void, Never>?
    @State private var started = false

    // 手势
    @State private var dragStartRect: CGRect?
    @State private var bounce: CGSize = .zero
    @State private var pinchStart: PinchStart?
    @State private var pinchOvershoot: CGFloat = 1
    @State private var atEdge = false

    // 界面
    @State private var showGuide = true
    @State private var showHint = true
    @State private var showEffects = false
    @State private var photoItem: PhotosPickerItem?
    @State private var showCamera = false
    @State private var confirmRemove = false

    private struct PinchStart {
        let zoom: Double
        let rect: CGRect
        let anchor: CGPoint
    }

    private var guide: BojiCanvasLayoutGuide { store.layoutGuide }
    private var spring: Animation { .spring(response: 0.36, dampingFraction: 0.82) }

    var body: some View {
        ZStack {
            GeometryReader { geo in
                let region = geo.size
                ZStack(alignment: .topLeading) {
                    Color.black
                    if let preview {
                        canvas(preview, region: region)
                        if showGuide {
                            BojiCanvasHomeGuideOverlay(guide: guide)
                                .frame(width: region.width, height: region.height)
                                .transition(.opacity)
                        }
                    }
                    // 手势层：铺满整屏，按钮画在它上面。
                    Color.clear
                        .contentShape(Rectangle())
                        .gesture(panGesture(region: region))
                        .simultaneousGesture(pinchGesture(region: region))
                        .onTapGesture(count: 2, coordinateSpace: .local) { location in
                            doubleTapZoom(at: location, region: region)
                        }
                        .onTapGesture {
                            withAnimation(.easeOut(duration: 0.2)) { showGuide.toggle() }
                        }
                        .allowsHitTesting(preview != nil)
                }
                .frame(width: region.width, height: region.height)
            }
            .ignoresSafeArea()

            if preview == nil { emptyState }
            controls
        }
        .statusBarHidden(true)
        .onAppear(perform: start)
        .bojiOnChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                defer { photoItem = nil }
                guard let data = try? await item.loadTransferable(type: Data.self),
                      let image = await ClubImage.preview(data, pixels: 2400) else {
                    BojiToastCenter.shared.show("这张照片读不出来，换一张试试", kind: .warning)
                    return
                }
                await importDraft(image)
            }
        }
        .fullScreenCover(isPresented: $showCamera) {
            BojiShareCameraSheet(title: "我的画面", aspect: guide.aspect,
                                 liveOverlay: AnyView(BojiCanvasHomeGuideOverlay(guide: guide)), guidesWithOverlay: true) { image in
                Task { await importDraft(image) }
            }
        }
        .sheet(isPresented: $showEffects) {
            effectsSheet
                .presentationDetents([.height(store.hasImage ? 420 : 372)])
                .presentationDragIndicator(.visible)
                .bojiSheetBackground(.regularMaterial)
        }
        .confirmationDialog("移除首页画面？", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("移除", role: .destructive) {
                store.remove()
                BojiHaptics.tick()
                dismiss()
            }
            Button("取消", role: .cancel) { }
        } message: {
            Text("首页会换回其它舞台，照片会从这台手机上删掉。")
        }
    }

    // MARK: 画面

    private func rect(for image: UIImage, region: CGSize) -> CGRect {
        BojiCanvasGeometry(imageSize: image.size, region: region, settings: settings, focusAnchorY: guide.focusY).rect
    }

    @ViewBuilder
    private func canvas(_ rendered: BojiCanvasProcessor.Rendered, region: CGSize) -> some View {
        let r = rect(for: rendered.background, region: region)
        ZStack(alignment: .topLeading) {
            Image(uiImage: rendered.background)
                .resizable()
                .interpolation(.high)
                .frame(width: r.width, height: r.height)
                .offset(x: r.minX + bounce.width, y: r.minY + bounce.height)
            scrim(rendered, region: region)
            // 景深：主体只压在问候语上，过了标题渐隐（和首页同一套算法）。
            if settings.depth, let sub = rendered.subject {
                let startY = region.height * (guide.headerBottom + (guide.titleTop - guide.headerBottom) * 0.7)
                let endY = region.height * guide.titleTop + 24
                let fadeStart = min(0.98, max(0, (startY - r.minY) / max(1, r.height)))
                let fadeEnd = min(1, max(fadeStart + 0.01, (endY - r.minY) / max(1, r.height)))
                Image(uiImage: sub)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: r.width, height: r.height)
                    .mask {
                        LinearGradient(stops: [
                            .init(color: .black, location: 0),
                            .init(color: .black, location: fadeStart),
                            .init(color: .clear, location: fadeEnd)
                        ], startPoint: .top, endPoint: .bottom)
                    }
                    .offset(x: r.minX + bounce.width, y: r.minY + bounce.height)
                    .shadow(color: .black.opacity(0.18), radius: 14, y: 8)
            }
        }
        .frame(width: region.width, height: region.height, alignment: .topLeading)
        .scaleEffect(pinchOvershoot)
        .clipped()
    }

    /// 和首页 BojiCanvasBackdrop 一样的可读性渐隐（所见即所得）。
    private func scrim(_ rendered: BojiCanvasProcessor.Rendered, region: CGSize) -> some View {
        let mismatch = (scheme == .light && !rendered.topIsBright) || (scheme == .dark && rendered.topIsBright)
        let fade = rendered.topIsBright ? Color.white : Color.black
        let topStrength: Double = settings.autoContrast ? (mismatch ? 0.18 : 0.12) : 0
        let bottomMismatch = (scheme == .light && !rendered.bottomIsBright) || (scheme == .dark && rendered.bottomIsBright)
        let bottomFade = scheme == .dark ? Color.black : Color.white
        return VStack(spacing: 0) {
            LinearGradient(colors: [fade.opacity(topStrength), fade.opacity(0)], startPoint: .top, endPoint: .bottom)
                .frame(height: region.height * 0.42)
            Spacer(minLength: 0)
            LinearGradient(stops: [
                .init(color: bottomFade.opacity(0), location: 0),
                .init(color: bottomFade.opacity(bottomMismatch ? 0.55 : 0.32), location: 0.45),
                .init(color: bottomFade.opacity(bottomMismatch ? 0.72 : 0.45), location: 1)
            ], startPoint: .top, endPoint: .bottom)
                .frame(height: region.height * 0.55)
        }
        .frame(width: region.width, height: region.height)
        .allowsHitTesting(false)
    }

    // MARK: 手势

    /// 拖过头的橡皮筋阻尼。
    private func rubber(_ excess: CGFloat) -> CGFloat {
        guard excess != 0 else { return 0 }
        let limit: CGFloat = 90
        let sign: CGFloat = excess > 0 ? 1 : -1
        return sign * limit * (1 - 1 / (abs(excess) * 0.55 / limit + 1))
    }

    private func setFocus(fromOrigin origin: CGPoint, size: CGSize, region: CGSize) {
        settings.focusX = Double((region.width * 0.5 - origin.x) / max(1, size.width))
        settings.focusY = Double((region.height * guide.focusY - origin.y) / max(1, size.height))
    }

    private func panGesture(region: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                guard pinchStart == nil, let bg = preview?.background else { return }
                if dragStartRect == nil { dragStartRect = rect(for: bg, region: region); hideHint() }
                guard let start = dragStartRect else { return }
                let desired = CGPoint(x: start.minX + value.translation.width, y: start.minY + value.translation.height)
                let clamped = CGPoint(x: min(0, max(region.width - start.width, desired.x)),
                                      y: min(0, max(region.height - start.height, desired.y)))
                setFocus(fromOrigin: clamped, size: start.size, region: region)
                let excess = CGSize(width: desired.x - clamped.x, height: desired.y - clamped.y)
                bounce = CGSize(width: rubber(excess.width), height: rubber(excess.height))
                let edge = abs(excess.width) > 0.5 || abs(excess.height) > 0.5
                if edge && !atEdge { BojiHaptics.selection() }
                atEdge = edge
            }
            .onEnded { _ in
                dragStartRect = nil
                atEdge = false
                withAnimation(reduceMotion ? nil : spring) { bounce = .zero }
            }
    }

    private func pinchGesture(region: CGSize) -> some Gesture {
        bojiPinch(center: CGPoint(x: region.width / 2, y: region.height / 2))
            .onChanged { value in
                guard let bg = preview?.background else { return }
                if pinchStart == nil {
                    pinchStart = PinchStart(zoom: settings.zoom, rect: rect(for: bg, region: region), anchor: value.startLocation)
                    dragStartRect = nil
                    bounce = .zero
                    hideHint()
                }
                guard let start = pinchStart else { return }
                let raw = start.zoom * Double(value.magnification)
                let target = min(BojiCanvasGeometry.maxZoom, max(1, raw))
                zoom(to: target, from: start, region: region)
                // 缩到比铺满还小 / 超过 4 倍：画面跟着手指稍微动一点，松手弹回。
                if raw < 1 {
                    pinchOvershoot = CGFloat(1 - min(0.12, (1 - raw) * 0.35))
                } else if raw > BojiCanvasGeometry.maxZoom {
                    pinchOvershoot = CGFloat(1 + min(0.06, (raw / BojiCanvasGeometry.maxZoom - 1) * 0.2))
                } else {
                    pinchOvershoot = 1
                }
                let edge = raw < 1 || raw > BojiCanvasGeometry.maxZoom
                if edge && !atEdge { BojiHaptics.selection() }
                atEdge = edge
            }
            .onEnded { _ in
                pinchStart = nil
                atEdge = false
                withAnimation(reduceMotion ? nil : spring) { pinchOvershoot = 1 }
            }
    }

    /// 以起始双指中点为锚点缩放：锚点下的那一点照片在缩放过程中不动。
    private func zoom(to zoom: Double, from start: PinchStart, region: CGSize) {
        let ratio = CGFloat(zoom / max(0.0001, start.zoom))
        let u = CGPoint(x: (start.anchor.x - start.rect.minX) / max(1, start.rect.width),
                        y: (start.anchor.y - start.rect.minY) / max(1, start.rect.height))
        let size = CGSize(width: start.rect.width * ratio, height: start.rect.height * ratio)
        let origin = CGPoint(x: min(0, max(region.width - size.width, start.anchor.x - u.x * size.width)),
                             y: min(0, max(region.height - size.height, start.anchor.y - u.y * size.height)))
        settings.zoom = zoom
        setFocus(fromOrigin: origin, size: size, region: region)
    }

    private func doubleTapZoom(at location: CGPoint, region: CGSize) {
        guard let bg = preview?.background else { return }
        BojiHaptics.tick()
        hideHint()
        let start = PinchStart(zoom: settings.zoom, rect: rect(for: bg, region: region), anchor: location)
        withAnimation(reduceMotion ? nil : spring) {
            zoom(to: settings.zoom < 1.5 ? 2 : 1, from: start, region: region)
        }
    }

    private func hideHint() {
        guard showHint else { return }
        withAnimation(.easeOut(duration: 0.25)) { showHint = false }
    }

    // MARK: 按钮

    private var controls: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center) {
                if preview != nil, showHint {
                    Text("拖动调整位置，双指缩放")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .frame(height: 32)
                        .clubFloatingGlass(in: Capsule())
                        .transition(.opacity)
                }
                Spacer(minLength: 8)
                if processing {
                    ProgressView()
                        .tint(.white)
                        .frame(width: 40, height: 40)
                        .clubFloatingGlass(in: Circle())
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)

            Spacer(minLength: 0)

            HStack(spacing: 12) {
                Button {
                    BojiHaptics.tick()
                    dismiss()
                } label: {
                    Text("取消")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 84, height: 52)
                        .clubFloatingGlass(in: Capsule())
                }
                .buttonStyle(.bojiTap)

                Button {
                    BojiHaptics.tick()
                    showEffects = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 52, height: 52)
                        .clubFloatingGlass(in: Circle())
                }
                .buttonStyle(.bojiTap)
                .accessibilityLabel("效果和换照片")

                Button {
                    applyAndClose()
                } label: {
                    Text("设为壁纸")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.black.opacity(0.88))
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(Color.white, in: Capsule())
                }
                .buttonStyle(.bojiTap)
                .disabled(source == nil || processing)
                .opacity(source == nil || processing ? 0.5 : 1)
                .accessibilityIdentifier("canvas-editor-apply")
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 10)
        }
        .environment(\.colorScheme, .dark)
        .animation(.easeOut(duration: 0.2), value: processing)
    }

    private var emptyState: some View {
        VStack(spacing: 18) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 34, weight: .regular))
                .foregroundStyle(.white.opacity(0.7))
            Text(processing ? "正在识别主体和构图…" : "选一张照片做首页画面")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
            if !processing {
                HStack(spacing: 10) {
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Label("相册", systemImage: "photo")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 18)
                            .frame(height: 44)
                            .clubFloatingGlass(in: Capsule())
                    }
                    Button {
                        showCamera = true
                    } label: {
                        Label("拍一张", systemImage: "camera")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 18)
                            .frame(height: 44)
                            .clubFloatingGlass(in: Capsule())
                    }
                    .buttonStyle(.bojiTap)
                }
            }
        }
        .environment(\.colorScheme, .dark)
    }

    // MARK: 效果

    private var effectsSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                PhotosPicker(selection: $photoItem, matching: .images) {
                    Label("换一张", systemImage: "photo.on.rectangle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .regular, fillsWidth: true))
                Button {
                    showEffects = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { showCamera = true }
                } label: {
                    Label("拍一张", systemImage: "camera")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .regular, fillsWidth: true))
            }

            VStack(spacing: 0) {
                toggleRow("景深", detail: subject != nil ? "照片里的人或物压在问候语上面" : "这张照片没找到清晰的主体",
                          isOn: Binding(get: { settings.depth }, set: { settings.depth = $0; renderPreview() }))
                    .disabled(subject == nil)
                Divider().padding(.leading, 0)
                toggleRow("视差", detail: "跟着手机倾斜轻轻移动",
                          isOn: $settings.parallax)
                Divider()
                toggleRow("自动可读性", detail: "照片太亮或太暗时，给文字垫一层渐隐",
                          isOn: $settings.autoContrast)
            }
            .padding(.horizontal, 16)
            .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

            Picker("调色", selection: Binding(get: { settings.tone }, set: { settings.tone = $0; renderPreview() })) {
                ForEach(BojiCanvasTone.allCases) { tone in Text(tone.title).tag(tone) }
            }
            .pickerStyle(.segmented)

            if store.hasImage {
                Button(role: .destructive) {
                    showEffects = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { confirmRemove = true }
                } label: {
                    Text("移除首页画面")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Color.red.opacity(0.85))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bojiTap)
            }
            Text("照片只存在这台手机上，不会上传。")
                .font(.caption)
                .foregroundStyle(BojiColor.textTertiary)
                .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 20)
        .padding(.top, 24)
    }

    private func toggleRow(_ title: String, detail: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 16)).foregroundStyle(BojiColor.textPrimary)
                Text(detail).font(.system(size: 12)).foregroundStyle(BojiColor.textSecondary)
            }
            Spacer(minLength: 8)
            Toggle(title, isOn: isOn).labelsHidden().tint(BojiColor.emerald)
        }
        .padding(.vertical, 11)
    }

    // MARK: 草稿

    private func start() {
        guard !started else { return }
        started = true
        if let initialImage {
            Task { await importDraft(initialImage) }
        } else if let current = store.currentSource {
            source = current
            subject = store.currentSubject
            settings = store.settings
            renderPreview()
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            hideHint()
        }
    }

    private func importDraft(_ image: UIImage) async {
        processing = true
        let prepared = await Task.detached(priority: .userInitiated) { BojiCanvasProcessor.prepare(image) }.value
        guard let prepared else {
            processing = false
            BojiToastCenter.shared.show("这张照片读不出来，换一张试试", kind: .warning)
            return
        }
        source = prepared.source
        subject = prepared.subject
        var next = settings
        next.focusX = Double(prepared.focus.x)
        next.focusY = Double(prepared.focus.y)
        next.zoom = 1
        if prepared.subject == nil { next.depth = false }
        settings = next
        imageChanged = true
        if prepared.subject == nil { BojiToastCenter.shared.show("没找到清晰的主体", detail: "景深先关掉了", kind: .info) }
        renderPreview()
        showGuide = true
    }

    private func renderPreview() {
        guard let source else { processing = false; return }
        let sub = subject, tone = settings.tone, depth = settings.depth, accent = store.accentColor
        processing = true
        renderTask?.cancel()
        renderTask = Task { @MainActor in
            let rendered = await Task.detached(priority: .userInitiated) {
                BojiCanvasProcessor.render(source: source, subject: sub, tone: tone, accent: accent, depth: depth)
            }.value
            guard !Task.isCancelled else { return }
            processing = false
            if let rendered {
                withAnimation(.easeInOut(duration: preview == nil ? 0.3 : 0.2)) { preview = rendered }
            } else {
                BojiToastCenter.shared.show("这张照片读不出来，换一张试试", kind: .warning)
            }
        }
    }

    private func applyAndClose() {
        guard let source, !processing else { return }
        store.apply(source: source, subject: subject, settings: settings, imageChanged: imageChanged)
        BojiHaptics.success()
        onApplied?()
        dismiss()
    }
}

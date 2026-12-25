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
    @State private var defaultFocus = CGPoint(x: 0.5, y: 0.45)
    @State private var imageChanged = false
    @State private var draftImageID = UUID()
    @State private var resetNonce = 0
    @State private var preview: BojiCanvasProcessor.Rendered?
    @State private var processing = false
    @State private var renderTask: Task<Void, Never>?
    @State private var started = false
    @State private var liveDraft = BojiCanvasLiveDraftBox()
    @State private var displayZoom: Double = 1

    // 界面
    @State private var showGuide = true
    @State private var showHint = true
    @State private var showEffects = false
    @State private var photoItem: PhotosPickerItem?
    @State private var showCamera = false
    @State private var confirmRemove = false

    private var guide: BojiCanvasLayoutGuide { store.layoutGuide }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let preview {
                BojiCanvasNativeZoomCanvas(
                    rendered: preview,
                    imageID: draftImageID,
                    resetNonce: resetNonce,
                    guide: guide,
                    depth: settings.depth,
                    autoContrast: settings.autoContrast,
                    colorScheme: scheme,
                    reduceMotion: reduceMotion,
                    settings: $settings,
                    displayZoom: $displayZoom,
                    liveDraft: liveDraft,
                    onInteract: { hideHint() },
                    onSingleTap: {
                        withAnimation(.easeOut(duration: 0.2)) { showGuide.toggle() }
                    }
                )
                .ignoresSafeArea()

                if showGuide {
                    BojiCanvasHomeGuideOverlay(guide: guide)
                        .ignoresSafeArea()
                        .transition(.opacity)
                }
            }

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

    private func hideHint() {
        guard showHint else { return }
        withAnimation(.easeOut(duration: 0.25)) { showHint = false }
    }

    private func resetFraming() {
        guard preview != nil else { return }
        BojiHaptics.selection()
        hideHint()
        settings.focusX = Double(defaultFocus.x)
        settings.focusY = Double(defaultFocus.y)
        settings.zoom = 1
        displayZoom = 1
        liveDraft.sync(from: settings)
        resetNonce += 1
    }

    // MARK: 按钮

    private var controls: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                if preview != nil, showHint {
                    Text("单指拖动，双指缩放，双击放大")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .frame(height: 32)
                        .clubFloatingGlass(in: Capsule())
                        .transition(.opacity)
                } else if preview != nil, displayZoom > 1.03 {
                    Text(String(format: "%.1f×", displayZoom))
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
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
                } else if preview != nil {
                    Button {
                        resetFraming()
                    } label: {
                        Label("重置", systemImage: "arrow.counterclockwise")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .frame(height: 34)
                            .clubFloatingGlass(in: Capsule())
                    }
                    .buttonStyle(.bojiTap)
                    .accessibilityLabel("重置构图和缩放")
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
                        .font(.system(size: 15, weight: .semibold))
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
                        .font(.system(size: 15, weight: .semibold))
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
        .animation(.easeOut(duration: 0.2), value: displayZoom > 1.03)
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
            // 编辑已有壁纸时「重置」应恢复居中默认构图，而不是回到之前偏掉的位置。
            defaultFocus = CGPoint(x: 0.5, y: 0.45)
            displayZoom = max(1, store.settings.zoom)
            liveDraft.sync(from: store.settings)
            renderPreview(resetLayout: true)
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            hideHint()
        }
    }

    private func importDraft(_ image: UIImage) async {
        showEffects = false
        processing = true
        let prepared = await Task.detached(priority: .userInitiated) { BojiCanvasProcessor.prepare(image) }.value
        guard let prepared else {
            processing = false
            BojiToastCenter.shared.show("这张照片读不出来，换一张试试", kind: .warning)
            return
        }
        source = prepared.source
        subject = prepared.subject
        defaultFocus = prepared.focus
        var next = settings
        next.focusX = Double(prepared.focus.x)
        next.focusY = Double(prepared.focus.y)
        // 竖屏长图默认给 1.12× 构图余量，一进来就能顺滑上下微调，避免 1.0× 刚好卡死顶底拉不动。
        let imageAspect = prepared.source.size.width / max(1, prepared.source.size.height)
        next.zoom = imageAspect < guide.aspect * 1.15 ? 1.12 : 1.0
        if prepared.subject == nil { next.depth = false }
        settings = next
        displayZoom = next.zoom
        liveDraft.sync(from: next)
        imageChanged = true
        if prepared.subject == nil { BojiToastCenter.shared.show("没找到清晰的主体", detail: "景深先关掉了", kind: .info) }
        // 等新照片渲染完成写入 preview 时再更新 draftImageID，避免旧图与新 ID 错配导致拉伸。
        renderPreview(resetLayout: true)
        showGuide = true
    }

    private func renderPreview(resetLayout: Bool = false) {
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
                withAnimation(.easeInOut(duration: preview == nil ? 0.3 : 0.2)) {
                    if resetLayout { draftImageID = UUID() }
                    preview = rendered
                }
            } else {
                BojiToastCenter.shared.show("这张照片读不出来，换一张试试", kind: .warning)
            }
        }
    }

    private func applyAndClose() {
        guard let source, !processing else { return }
        var finalSettings = settings
        if liveDraft.hasValue {
            finalSettings.focusX = liveDraft.focusX
            finalSettings.focusY = liveDraft.focusY
            finalSettings.zoom = liveDraft.zoom
        }
        store.apply(source: source, subject: subject, settings: finalSettings, imageChanged: imageChanged)
        BojiHaptics.success()
        onApplied?()
        dismiss()
    }
}

// MARK: - 原生 UIScrollView 120Hz 缩放与拖动容器（与首页 BojiCanvasGeometry 1:1 对齐）

private final class BojiCanvasLiveDraftBox {
    var focusX: Double = 0.5
    var focusY: Double = 0.45
    var zoom: Double = 1
    var hasValue = false

    func sync(from settings: BojiCanvasSettings) {
        focusX = settings.focusX
        focusY = settings.focusY
        zoom = settings.zoom
        hasValue = true
    }
}

private final class BojiCanvasViewportView: UIView {
    let scrollView = UIScrollView()
    let bgImageView = UIImageView()
    let scrimContainer = UIView()
    let topScrimLayer = CAGradientLayer()
    let bottomScrimLayer = CAGradientLayer()
    let subjectClipView = UIView()
    let subjectImageView = UIImageView()
    let subjectMaskLayer = CAGradientLayer()

    var onBoundsReady: ((CGSize) -> Void)?
    private var lastBoundsSize: CGSize = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black

        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.bounces = true
        scrollView.bouncesZoom = true
        scrollView.alwaysBounceHorizontal = true
        scrollView.alwaysBounceVertical = true
        scrollView.decelerationRate = .fast
        scrollView.minimumZoomScale = 1.0
        scrollView.maximumZoomScale = CGFloat(BojiCanvasGeometry.maxZoom)
        addSubview(scrollView)

        bgImageView.contentMode = .scaleToFill
        bgImageView.isUserInteractionEnabled = false
        scrollView.addSubview(bgImageView)

        scrimContainer.isUserInteractionEnabled = false
        topScrimLayer.startPoint = CGPoint(x: 0.5, y: 0)
        topScrimLayer.endPoint = CGPoint(x: 0.5, y: 1)
        bottomScrimLayer.startPoint = CGPoint(x: 0.5, y: 0)
        bottomScrimLayer.endPoint = CGPoint(x: 0.5, y: 1)
        bottomScrimLayer.locations = [0.0, 0.45, 1.0]
        scrimContainer.layer.addSublayer(topScrimLayer)
        scrimContainer.layer.addSublayer(bottomScrimLayer)
        addSubview(scrimContainer)

        subjectClipView.isUserInteractionEnabled = false
        subjectClipView.clipsToBounds = true
        subjectImageView.contentMode = .scaleToFill
        subjectImageView.isUserInteractionEnabled = false
        subjectMaskLayer.colors = [
            UIColor.black.cgColor,
            UIColor.black.cgColor,
            UIColor.clear.cgColor
        ]
        subjectMaskLayer.startPoint = CGPoint(x: 0.5, y: 0)
        subjectMaskLayer.endPoint = CGPoint(x: 0.5, y: 1)
        subjectImageView.layer.mask = subjectMaskLayer
        subjectClipView.addSubview(subjectImageView)
        addSubview(subjectClipView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = bounds.size
        guard size.width > 0, size.height > 0 else { return }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        scrollView.frame = bounds
        scrimContainer.frame = bounds
        subjectClipView.frame = bounds
        topScrimLayer.frame = CGRect(x: 0, y: 0, width: size.width, height: size.height * 0.42)
        let bottomH = size.height * 0.55
        bottomScrimLayer.frame = CGRect(x: 0, y: size.height - bottomH, width: size.width, height: bottomH)
        CATransaction.commit()

        if abs(size.width - lastBoundsSize.width) > 0.5 || abs(size.height - lastBoundsSize.height) > 0.5 {
            lastBoundsSize = size
            onBoundsReady?(size)
        }
    }
}

private struct BojiCanvasNativeZoomCanvas: UIViewRepresentable {
    let rendered: BojiCanvasProcessor.Rendered
    let imageID: UUID
    let resetNonce: Int
    let guide: BojiCanvasLayoutGuide
    let depth: Bool
    let autoContrast: Bool
    let colorScheme: ColorScheme
    let reduceMotion: Bool
    @Binding var settings: BojiCanvasSettings
    @Binding var displayZoom: Double
    let liveDraft: BojiCanvasLiveDraftBox
    let onInteract: () -> Void
    let onSingleTap: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> BojiCanvasViewportView {
        let view = BojiCanvasViewportView()
        let coord = context.coordinator
        coord.viewport = view
        view.scrollView.delegate = coord

        let doubleTap = UITapGestureRecognizer(target: coord, action: #selector(Coordinator.handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.cancelsTouchesInView = false

        let singleTap = UITapGestureRecognizer(target: coord, action: #selector(Coordinator.handleSingleTap(_:)))
        singleTap.numberOfTapsRequired = 1
        singleTap.cancelsTouchesInView = false
        singleTap.require(toFail: doubleTap)

        view.scrollView.addGestureRecognizer(doubleTap)
        view.scrollView.addGestureRecognizer(singleTap)

        view.onBoundsReady = { [weak coord] size in
            coord?.applyLayout(region: size, animated: false)
        }
        coord.updateContent(view: view, forceLayout: true, animatedReset: false)
        return view
    }

    func updateUIView(_ uiView: BojiCanvasViewportView, context: Context) {
        let coord = context.coordinator
        let imageChanged = coord.appliedImageID != imageID
        let resetRequested = coord.appliedResetNonce != resetNonce
        coord.parent = self
        coord.appliedResetNonce = resetNonce
        coord.updateContent(view: uiView, forceLayout: imageChanged, animatedReset: resetRequested && !imageChanged)
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        var parent: BojiCanvasNativeZoomCanvas
        weak var viewport: BojiCanvasViewportView?
        var appliedImageID: UUID?
        var appliedImageSize: CGSize = .zero
        var appliedResetNonce: Int = 0

        private var baseSize: CGSize = .zero
        private var isProgrammatic = false
        private var lastReportedDisplayZoom: Double = 1

        init(parent: BojiCanvasNativeZoomCanvas) {
            self.parent = parent
            self.appliedResetNonce = parent.resetNonce
        }

        func updateContent(view: BojiCanvasViewportView, forceLayout: Bool, animatedReset: Bool) {
            let rendered = parent.rendered
            view.bgImageView.image = rendered.background

            let showSubject = parent.depth && rendered.subject != nil
            view.subjectImageView.image = showSubject ? rendered.subject : nil
            view.subjectClipView.isHidden = !showSubject

            // 更新与首页 BojiCanvasBackdrop 1:1 一致的可读性渐隐
            let isDark = parent.colorScheme == .dark
            let mismatch = (!isDark && !rendered.topIsBright) || (isDark && rendered.topIsBright)
            let fadeColor: UIColor = rendered.topIsBright ? .white : .black
            let topStrength: CGFloat = parent.autoContrast ? (mismatch ? 0.18 : 0.12) : 0
            let bottomMismatch = (!isDark && !rendered.bottomIsBright) || (isDark && rendered.bottomIsBright)
            let bottomFade: UIColor = isDark ? .black : .white

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            view.topScrimLayer.colors = [
                fadeColor.withAlphaComponent(topStrength).cgColor,
                fadeColor.withAlphaComponent(0).cgColor
            ]
            view.bottomScrimLayer.colors = [
                bottomFade.withAlphaComponent(0).cgColor,
                bottomFade.withAlphaComponent(bottomMismatch ? 0.55 : 0.32).cgColor,
                bottomFade.withAlphaComponent(bottomMismatch ? 0.72 : 0.45).cgColor
            ]
            CATransaction.commit()

            let region = view.bounds.size
            guard region.width > 0, region.height > 0 else { return }

            let sizeChanged = abs(rendered.background.size.width - appliedImageSize.width) > 0.5
                || abs(rendered.background.size.height - appliedImageSize.height) > 0.5
            if forceLayout || appliedImageID != parent.imageID || sizeChanged || baseSize == .zero {
                appliedImageID = parent.imageID
                applyLayout(region: region, animated: false)
            } else if animatedReset {
                applyOffsetAndZoom(region: region, animated: !parent.reduceMotion)
            } else {
                syncSubjectFrame()
            }
        }

        func applyLayout(region: CGSize, animated: Bool) {
            guard let view = viewport, region.width > 0, region.height > 0 else { return }
            let imgSize = parent.rendered.background.size
            guard imgSize.width > 0, imgSize.height > 0 else { return }

            let baseScale = max(region.width / imgSize.width, region.height / imgSize.height)
            baseSize = CGSize(
                width: max(region.width, imgSize.width * baseScale),
                height: max(region.height, imgSize.height * baseScale)
            )
            appliedImageID = parent.imageID
            appliedImageSize = imgSize

            isProgrammatic = true
            let sv = view.scrollView
            sv.zoomScale = 1.0
            view.bgImageView.transform = .identity
            view.bgImageView.frame = CGRect(origin: .zero, size: baseSize)
            sv.contentSize = baseSize
            sv.minimumZoomScale = 1.0
            sv.maximumZoomScale = CGFloat(BojiCanvasGeometry.maxZoom)
            isProgrammatic = false

            applyOffsetAndZoom(region: region, animated: animated)
        }

        private func applyOffsetAndZoom(region: CGSize, animated: Bool) {
            guard let view = viewport, baseSize.width > 0, baseSize.height > 0 else { return }
            let sv = view.scrollView
            let targetZoom = CGFloat(min(BojiCanvasGeometry.maxZoom, max(1.0, parent.settings.zoom)))
            let w = baseSize.width * targetZoom
            let h = baseSize.height * targetZoom
            let maxX = max(0, w - region.width)
            let maxY = max(0, h - region.height)
            let ox = min(maxX, max(0, CGFloat(parent.settings.focusX) * w - region.width * 0.5))
            let oy = min(maxY, max(0, CGFloat(parent.settings.focusY) * h - region.height * parent.guide.focusY))

            let applyBlock = { (disableLayerActions: Bool) in
                self.isProgrammatic = true
                sv.zoomScale = targetZoom
                sv.contentOffset = CGPoint(x: ox, y: oy)
                self.isProgrammatic = false
                self.syncSubjectFrame(disableActions: disableLayerActions)
            }

            if animated {
                UIView.animate(
                    withDuration: 0.34,
                    delay: 0,
                    usingSpringWithDamping: 0.86,
                    initialSpringVelocity: 0.3,
                    options: [.allowUserInteraction, .beginFromCurrentState],
                    animations: { applyBlock(false) },
                    completion: { _ in self.captureLiveDraft(commitToBinding: true) }
                )
            } else {
                applyBlock(true)
                captureLiveDraft(commitToBinding: false)
            }
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            viewport?.bgImageView
        }

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            parent.onInteract()
        }

        func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
            parent.onInteract()
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            syncSubjectFrame()
            guard !isProgrammatic else { return }
            captureLiveDraft(commitToBinding: false)
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            syncSubjectFrame()
            guard !isProgrammatic else { return }
            captureLiveDraft(commitToBinding: false)
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if !decelerate {
                captureLiveDraft(commitToBinding: true)
            }
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            captureLiveDraft(commitToBinding: true)
        }

        func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
            captureLiveDraft(commitToBinding: true)
        }

        func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
            syncSubjectFrame()
            captureLiveDraft(commitToBinding: true)
        }

        @objc func handleSingleTap(_ gesture: UITapGestureRecognizer) {
            parent.onSingleTap()
        }

        @objc func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
            guard let view = viewport, baseSize.width > 0, baseSize.height > 0 else { return }
            let sv = view.scrollView
            let region = view.bounds.size
            guard region.width > 0, region.height > 0 else { return }
            BojiHaptics.tick()
            parent.onInteract()

            let targetScale: CGFloat
            let targetOffset: CGPoint
            if sv.zoomScale > 1.35 {
                targetScale = 1.0
                let cx = (sv.contentOffset.x + region.width * 0.5) / max(1, sv.contentSize.width)
                let cy = (sv.contentOffset.y + region.height * 0.5) / max(1, sv.contentSize.height)
                let w = baseSize.width * targetScale
                let h = baseSize.height * targetScale
                targetOffset = CGPoint(
                    x: min(max(0, w - region.width), max(0, cx * w - region.width * 0.5)),
                    y: min(max(0, h - region.height), max(0, cy * h - region.height * 0.5))
                )
            } else {
                targetScale = 2.0
                let pointInBg = gesture.location(in: view.bgImageView)
                let w = baseSize.width * targetScale
                let h = baseSize.height * targetScale
                targetOffset = CGPoint(
                    x: min(max(0, w - region.width), max(0, pointInBg.x * targetScale - region.width * 0.5)),
                    y: min(max(0, h - region.height), max(0, pointInBg.y * targetScale - region.height * 0.5))
                )
            }

            let applyBlock = { (disableLayerActions: Bool) in
                self.isProgrammatic = true
                sv.zoomScale = targetScale
                sv.contentOffset = targetOffset
                self.isProgrammatic = false
                self.syncSubjectFrame(disableActions: disableLayerActions)
            }

            if !parent.reduceMotion {
                UIView.animate(
                    withDuration: 0.30,
                    delay: 0,
                    usingSpringWithDamping: 0.88,
                    initialSpringVelocity: 0.3,
                    options: [.allowUserInteraction, .beginFromCurrentState],
                    animations: { applyBlock(false) },
                    completion: { _ in self.captureLiveDraft(commitToBinding: true) }
                )
            } else {
                applyBlock(true)
                captureLiveDraft(commitToBinding: true)
            }
        }

        private func syncSubjectFrame(disableActions: Bool = true) {
            guard let view = viewport, !view.subjectClipView.isHidden else { return }
            let frameInViewport = view.bgImageView.convert(view.bgImageView.bounds, to: view)
            let regionH = view.bounds.height
            guard regionH > 0 else { return }
            let guide = parent.guide
            let startY = regionH * (guide.headerBottom + (guide.titleTop - guide.headerBottom) * 0.7)
            let endY = regionH * guide.titleTop + 24
            let h = max(1, frameInViewport.height)
            let fadeStart = min(0.98, max(0, (startY - frameInViewport.minY) / h))
            let fadeEnd = min(1.0, max(fadeStart + 0.01, (endY - frameInViewport.minY) / h))

            if disableActions {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                view.subjectImageView.frame = frameInViewport
                view.subjectMaskLayer.frame = view.subjectImageView.bounds
                view.subjectMaskLayer.locations = [
                    NSNumber(value: 0.0),
                    NSNumber(value: Double(fadeStart)),
                    NSNumber(value: Double(fadeEnd))
                ]
                CATransaction.commit()
            } else {
                view.subjectImageView.frame = frameInViewport
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                view.subjectMaskLayer.frame = view.subjectImageView.bounds
                view.subjectMaskLayer.locations = [
                    NSNumber(value: 0.0),
                    NSNumber(value: Double(fadeStart)),
                    NSNumber(value: Double(fadeEnd))
                ]
                CATransaction.commit()
            }
        }

        private func captureLiveDraft(commitToBinding: Bool) {
            guard let view = viewport else { return }
            let region = view.bounds.size
            let sv = view.scrollView
            let z = Double(min(CGFloat(BojiCanvasGeometry.maxZoom), max(1.0, sv.zoomScale)))
            let w = max(1, baseSize.width * CGFloat(z))
            let h = max(1, baseSize.height * CGFloat(z))
            guard region.width > 0, region.height > 0 else { return }

            let clampedX = min(max(0, w - region.width), max(0, sv.contentOffset.x))
            let clampedY = min(max(0, h - region.height), max(0, sv.contentOffset.y))
            let fx = Double((region.width * 0.5 + clampedX) / w)
            let fy = Double((region.height * parent.guide.focusY + clampedY) / h)

            parent.liveDraft.focusX = fx
            parent.liveDraft.focusY = fy
            parent.liveDraft.zoom = z
            parent.liveDraft.hasValue = true

            if abs(z - lastReportedDisplayZoom) >= 0.05 || (z <= 1.02 && lastReportedDisplayZoom > 1.02) {
                lastReportedDisplayZoom = z
                let displayVal = z
                DispatchQueue.main.async {
                    self.parent.displayZoom = displayVal
                }
            }

            if commitToBinding {
                DispatchQueue.main.async {
                    self.parent.settings.focusX = fx
                    self.parent.settings.focusY = fy
                    self.parent.settings.zoom = z
                    self.parent.displayZoom = z
                }
            }
        }
    }
}

import SwiftUI
import Vision
import CoreImage
import UIKit
import CryptoKit

private actor FoodCutoutCache {
    static let shared = FoodCutoutCache()
    private var images: [String: Data] = [:]
    private var order: [String] = []
    private var bytes = 0
    private var generation = UUID()
    func token() -> UUID { generation }
    func clear() { images.removeAll(); order.removeAll(); bytes = 0; generation = UUID() }
    func get(_ key: String) -> Data? { images[key] }
    func put(_ data: Data, for key: String, token: UUID) {
        guard token == generation else { return }
        guard data.count <= 8 * 1024 * 1024 else { return }
        if let old = images.removeValue(forKey: key) { bytes -= old.count }
        order.removeAll { $0 == key }; order.append(key)
        images[key] = data; bytes += data.count
        // BUILD178c #11：原来只留 8 张，记录页一天 4 餐、来回滑两天就要重新跑一次 Vision 抠图，滑动时掉帧。
        while bytes > 48 * 1024 * 1024 || order.count > 40 {
            let oldest = order.removeFirst()
            if let removed = images.removeValue(forKey: oldest) { bytes -= removed.count }
        }
    }
}

private enum FoodCutoutRenderContext {
    static let shared = CIContext()
}

enum FoodCutout {
    static func clearCache() async { await FoodCutoutCache.shared.clear(); FoodCutoutDisk.clear() }
    // All Vision work is performed away from the main actor. No photo leaves the device here.
    static func make(_ data: Data) async -> Data? {
        guard !Task.isCancelled else { return nil }
        let token = await FoodCutoutCache.shared.token()
        // BUILD169：贴纸版本号进缓存键，避免读到旧的无白边抠图。
        // sticker2：投影直接画进贴纸（运行时不再对透明图做 .shadow，滚动时省掉离屏渲染）。
        let suffix: String
        if #available(iOS 17.0, *) { suffix = ".sticker2" }
        else { suffix = ".crop16" }
        let key = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() + suffix
        if let cached = await FoodCutoutCache.shared.get(key) { return cached }
        // BUILD178c：磁盘缓存。同一张照片只抠一次，重开 App、滑回来都直接读文件。
        let file = FoodCutoutDisk.url(for: key)
        if let file, let stored = try? Data(contentsOf: file), !stored.isEmpty {
            await FoodCutoutCache.shared.put(stored, for: key, token: token)
            return stored
        }
        let result: Data?
        if #available(iOS 17.0, *) {
            let request = VNGenerateForegroundInstanceMaskRequest()
            let worker = Task.detached(priority: .utility) {
                autoreleasepool {
                    do {
                        let handler = VNImageRequestHandler(data: data, options: [:])
                        try Task.checkCancellation()
                        try handler.perform([request])
                        try Task.checkCancellation()
                        guard let observation = request.results?.first, !observation.allInstances.isEmpty else { return nil as Data? }
                        let buffer = try observation.generateMaskedImage(ofInstances: observation.allInstances, from: handler, croppedToInstancesExtent: true)
                        let ci = FoodSticker.make(from: CIImage(cvPixelBuffer: buffer))
                        guard let cg = FoodCutoutRenderContext.shared.createCGImage(ci, from: ci.extent) else { return nil as Data? }
                        return UIImage(cgImage: cg).pngData()
                    } catch { return nil as Data? }
                }
            }
            result = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: {
                worker.cancel(); request.cancel()
            })
        } else {
            // 16 没有前景实例蒙版。使用本地显著区域裁剪并加圆角，升级后重新生成抠图。
            let worker = Task.detached(priority: .utility) { () -> Data? in
                guard !Task.isCancelled,
                      let image = CIImage(data: data, options: [.applyOrientationProperty: true]) else { return nil }
                let request = VNGenerateAttentionBasedSaliencyImageRequest()
                try? VNImageRequestHandler(ciImage: image, options: [:]).perform([request])
                guard !Task.isCancelled else { return nil }
                let extent = image.extent
                let box = request.results?.first?.salientObjects?.first?.boundingBox ?? CGRect(x: 0, y: 0, width: 1, height: 1)
                let crop = CGRect(x: extent.minX + extent.width * box.minX, y: extent.minY + extent.height * box.minY,
                                  width: extent.width * box.width, height: extent.height * box.height)
                    .insetBy(dx: -extent.width * 0.06, dy: -extent.height * 0.06).intersection(extent).integral
                guard !crop.isEmpty else { return nil }
                let scale = min(1, 960 / max(crop.width, crop.height))
                let cropped = image.cropped(to: crop).transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY))
                    .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                guard let cg = FoodCutoutRenderContext.shared.createCGImage(cropped, from: cropped.extent) else { return nil }
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                let rect = CGRect(origin: .zero, size: cropped.extent.size)
                let photo = UIGraphicsImageRenderer(size: rect.size, format: format).image { _ in
                    UIBezierPath(roundedRect: rect, cornerRadius: min(rect.width, rect.height) * 0.14).addClip()
                    UIImage(cgImage: cg).draw(in: rect)
                }
                guard let rounded = photo.cgImage else { return nil }
                let sticker = FoodSticker.make(from: CIImage(cgImage: rounded))
                guard let output = FoodCutoutRenderContext.shared.createCGImage(sticker, from: sticker.extent) else { return nil }
                return UIImage(cgImage: output).pngData()
            }
            result = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
        }
        guard !Task.isCancelled else { return nil }
        if let result {
            await FoodCutoutCache.shared.put(result, for: key, token: token)
            if let file { try? result.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }
        }
        return result
    }
}

enum FoodCutoutDisk {
    static func url(for key: String) -> URL? {
        guard let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let folder = base.appendingPathComponent("food-cutouts", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent(key + ".png")
    }
    static func clear() {
        guard let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return }
        try? FileManager.default.removeItem(at: base.appendingPathComponent("food-cutouts", isDirectory: true))
    }
}

/// BUILD169：抠出的食物做成「贴纸」——沿轮廓外扩一圈白边，四周留出投影空间。
enum FoodSticker {
    static func make(from cutout: CIImage) -> CIImage {
        // 先限制尺寸：形态学膨胀的开销随像素数增长。
        var image = cutout
        let longest = max(image.extent.width, image.extent.height)
        if longest > 1200 {
            let scale = 1200 / longest
            image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        }
        let size = max(image.extent.width, image.extent.height)
        let border = max(6, size * 0.022)
        let margin = border * 2.5
        image = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX + margin, y: -image.extent.minY + margin))
        let canvas = CGRect(x: 0, y: 0, width: image.extent.width + margin * 2, height: image.extent.height + margin * 2)

        // 轮廓 → 纯白剪影 → 膨胀成白边。
        let silhouette = image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputBiasVector": CIVector(x: 1, y: 1, z: 1, w: 0)
        ])
        let outline = silhouette
            .applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: border])
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 0.8])
            .cropped(to: canvas)
        // 白边再「抬高」一点：剪影的 alpha 拉满，避免半透明发灰。
        let solidOutline = outline.applyingFilter("CIColorMatrix", parameters: [
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 2.2)
        ]).applyingFilter("CIColorClamp").cropped(to: canvas)
        // 柔和投影烘焙进贴纸：剪影压暗、下移、模糊，垫在白边下面。
        let shadow = silhouette
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.22),
                "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 0)
            ])
            .transformed(by: CGAffineTransform(translationX: 0, y: -border * 1.2))
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: border * 1.4])
            .cropped(to: canvas)
        return image.composited(over: solidOutline).composited(over: shadow).cropped(to: canvas)
    }
}

/// BUILD169：去掉原来那块灰白长方形底板。抠图成功：食物贴纸浮在原照片的柔焦背景上（取照片本身的色调），
/// 轻微倾斜，识别完成时从照片里「揭」出来；抠图失败：直接显示圆角原图。
struct FoodCutoutView: View {
    let data: Data
    /// false = 只要贴纸、不要背景（外层已经有自己的底）。
    var backdrop = true
    var height: CGFloat = 250
    @State private var cutout: Data?
    @State private var image: UIImage?
    @State private var original: UIImage?
    @State private var finished = false
    @State private var revealed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 每张照片固定一个 ±3° 的倾角，同一餐每次打开都一样。
    private var tilt: Double {
        let seed = data.prefix(64).reduce(0) { ($0 &* 31 &+ Int($1)) & 0xFFFF }
        return Double(seed % 61 - 30) / 10
    }

    var body: some View {
        ZStack {
            if backdrop {
                if let original {
                    Image(uiImage: original)
                        .resizable()
                        .scaledToFill()
                        .blur(radius: cutout == nil ? 0 : 28, opaque: true)
                        .saturation(cutout == nil ? 1 : 1.25)
                        .overlay(BojiColor.pageBackground.opacity(cutout == nil ? 0 : 0.28))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()
                } else {
                    BojiColor.subtleSurface
                }
            }
            if let image, cutout != nil {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .padding(backdrop ? 18 : 4)
                    .rotationEffect(.degrees(revealed ? tilt : 0))
                    .scaleEffect(revealed ? 1 : 0.88)
                    .offset(y: revealed ? 0 : 10)
            } else if let original, !backdrop {
                Image(uiImage: original).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: BojiRadius.inner, style: .continuous))
            }
        }
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: BojiRadius.card, style: .continuous))
        .overlay(alignment: .bottomTrailing) {
            if !finished {
                ClubCompactWait(title: "正在抠出食物…")
                    .padding(BojiSpace.general)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: BojiRadius.inner))
                    .padding(BojiSpace.general)
            }
        }
        .task(id: data) {
            cutout = nil; finished = false; revealed = false
            let preview = await ClubImage.preview(data, pixels: 900)
            guard !Task.isCancelled else { return }
            original = preview
            let result = await FoodCutout.make(data)
            guard !Task.isCancelled else { return }
            var rendered: UIImage? = nil
            if let result { rendered = await ClubImage.preview(result, pixels: 900) }
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) {
                cutout = result; image = rendered; finished = true
            }
            withAnimation(reduceMotion ? nil : .spring(response: 0.55, dampingFraction: 0.62).delay(0.08)) {
                revealed = true
            }
        }
    }
}

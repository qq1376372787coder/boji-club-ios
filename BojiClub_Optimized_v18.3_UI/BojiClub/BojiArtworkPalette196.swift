import SwiftUI
import UIKit
import MusicKit
import CoreImage
import CoreImage.CIFilterBuiltins

// MARK: - BUILD196 #10：黑胶背景的封面色
//
// 按封面地址缓存两样东西：真实主色（缩到 64px 取平均，再把饱和度 / 亮度夹到看得清的范围）、
// 预先模糊好的背景图（Core Image 一次做完，SwiftUI 只负责淡入和缓慢旋转，不每帧重算模糊）。

@MainActor
final class BojiArtworkPalette196: ObservableObject {
    static let shared = BojiArtworkPalette196()

    @Published private(set) var revision = 0
    private(set) var lastBackdrop: UIImage?
    private var tones: [String: Color] = [:]
    private var backdrops: [String: UIImage] = [:]
    private var inflight: Set<String> = []
    /// BUILD197：已经算完（不管有没有主色）的封面；算完前沿用上一首的主色，避免发光色来回跳。
    private var settled: Set<String> = []
    private(set) var lastTone: Color?
    /// 封面地址下载不下来（比如资料库里的歌，地址只有 ArtworkImage 认得）：退回 ArtworkImage 画背景。
    private var failed: Set<String> = []
    private var order: [String] = []

    static func key(for artwork: Artwork?) -> String? {
        artwork?.url(width: 64, height: 64)?.absoluteString
    }

    func tone(for artwork: Artwork) -> Color? {
        guard let key = Self.key(for: artwork) else { return nil }
        return tones[key]
    }

    func backdrop(for artwork: Artwork) -> UIImage? {
        guard let key = Self.key(for: artwork) else { return nil }
        return backdrops[key]
    }

    /// 这张封面的主色还没算完（没有上限时间的网络下载 + 取色）。
    func isPending(_ artwork: Artwork) -> Bool {
        guard let key = Self.key(for: artwork) else { return false }
        return !settled.contains(key)
    }

    func failedToLoad(_ artwork: Artwork) -> Bool {
        guard let key = Self.key(for: artwork) else { return true }
        return failed.contains(key)
    }

    func prepare(_ artwork: Artwork) {
        guard let key = Self.key(for: artwork), backdrops[key] == nil, !failed.contains(key), !inflight.contains(key),
              let small = artwork.url(width: 64, height: 64) else { return }
        let large = artwork.url(width: 300, height: 300) ?? small
        inflight.insert(key)
        Task.detached(priority: .utility) {
            let result = await Self.compute(small: small, large: large)
            await MainActor.run {
                let shared = BojiArtworkPalette196.shared
                shared.inflight.remove(key)
                shared.settled.insert(key)
                if let tone = result?.tone { shared.lastTone = tone }
                guard let result, result.backdrop != nil else {
                    shared.failed.insert(key)
                    if let tone = result?.tone { shared.tones[key] = tone }
                    shared.revision &+= 1
                    return
                }
                shared.tones[key] = result.tone
                shared.backdrops[key] = result.backdrop
                shared.lastBackdrop = result.backdrop
                shared.order.append(key)
                if shared.order.count > 12 {
                    let drop = shared.order.removeFirst()
                    shared.settled.remove(drop)
                    shared.tones[drop] = nil
                    shared.backdrops[drop] = nil
                }
                shared.revision &+= 1
            }
        }
    }

    /// 把一种颜色调到「黑胶上看得见、又不刺眼」：灰度封面返回 nil（退回主题色）。
    nonisolated static func lift(_ color: UIColor) -> Color? {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard color.getHue(&h, saturation: &s, brightness: &b, alpha: &a) else { return nil }
        guard s > 0.12 else { return nil }
        return Color(hue: Double(h), saturation: Double(min(0.75, max(0.35, s * 1.1))), brightness: Double(min(0.9, max(0.62, b))))
    }

    private struct Result: Sendable {
        let tone: Color?
        let backdrop: UIImage?
    }

    nonisolated private static func compute(small: URL, large: URL) async -> Result? {
        func load(_ url: URL) async -> CIImage? {
            if url.isFileURL { return CIImage(contentsOf: url) }
            guard let (data, _) = try? await URLSession.shared.data(from: url) else { return nil }
            return CIImage(data: data)
        }
        guard let thumb = await load(small) else { return nil }
        let context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB) as Any])
        // 平均色：去掉最外一圈（很多封面有白边 / 黑边）。
        let inset = thumb.extent.insetBy(dx: thumb.extent.width * 0.12, dy: thumb.extent.height * 0.12)
        let average = CIFilter.areaAverage()
        average.inputImage = thumb
        average.extent = inset
        var tone: Color?
        if let output = average.outputImage {
            var pixel = [UInt8](repeating: 0, count: 4)
            context.render(output, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
            tone = lift(UIColor(red: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255, blue: CGFloat(pixel[2]) / 255, alpha: 1))
        }
        // 背景：放大、重度模糊；边缘外推后再裁回原尺寸，四周不会出现变暗的晕边。
        let source = await load(large) ?? thumb
        let side = max(source.extent.width, source.extent.height)
        let scaled = source.transformed(by: CGAffineTransform(scaleX: 256 / side, y: 256 / side))
        let blur = CIFilter.gaussianBlur()
        blur.inputImage = scaled.clampedToExtent()
        blur.radius = 26
        var backdrop: UIImage?
        if let blurred = blur.outputImage?.cropped(to: scaled.extent),
           let cg = context.createCGImage(blurred, from: scaled.extent) {
            backdrop = UIImage(cgImage: cg)
        }
        return Result(tone: tone, backdrop: backdrop)
    }
}

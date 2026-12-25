import SwiftUI
import PhotosUI
import UIKit

// MARK: - BUILD179 #12：户外跑步完成页的分享海报（全部重做）
//
// 原来跑步分享走的是通用的「标题 + 一段话 + 四行数字」卡片，轨迹只是一条小缩略图。
// 跑步最有表达力的是两样东西：「跑出来的那条线」和「每公里的节奏」。四套模板都围绕它们：
//   1. 夜跑霓虹：黑底上一条发光的轨迹，城市夜景感
//   2. 号码布：把这次跑步做成一张比赛号码布，距离就是号码
//   3. 配速声谱：每公里一根柱子，像音乐均衡器，快的柱子更高更亮
//   4. 照片轨迹：自己的照片 + 白色轨迹描边，没选照片时用渐变天色
// 全部 1080×1350，和训练海报同尺寸。

struct BojiRunPosterData: Identifiable {
    let id = UUID()
    var date: Date
    var modeTitle: String
    var distanceKM: Double
    var durationSeconds: Int
    var avgPaceSeconds: Int
    var bestPaceSeconds: Int
    var calories: Double
    var avgHeartRate: Int?
    var elevationGain: Double
    var splits: [RunSplitRecord]
    /// 已归一化到 0...1 的轨迹点（x 向右，y 向下），没有 GPS 时为空。
    var route: [CGPoint]
    var nickname: String?

    var distanceText: String { distanceKM.formatted(.number.precision(.fractionLength(2))) }
    var paceText: String { BojiRunMath.paceLabel(secondsPerKM: avgPaceSeconds) }
    var bestPaceText: String { BojiRunMath.paceLabel(secondsPerKM: bestPaceSeconds) }
    var timeText: String { BojiRunMath.clockLabel(seconds: durationSeconds) }
    var dateLine: String { ClubDates.label(date, format: "yyyy.MM.dd") }
    var timeOfDay: String {
        let hour = ClubDates.calendar.component(.hour, from: date)
        switch hour {
        case 5..<9: return "晨跑"
        case 9..<12: return "上午跑"
        case 12..<17: return "午后跑"
        case 17..<20: return "傍晚跑"
        default: return "夜跑"
        }
    }

    init(record: BojiRunRecord, nickname: String?) {
        date = record.startedAt
        modeTitle = record.mode.title
        distanceKM = record.distanceKM
        durationSeconds = record.durationSeconds
        avgPaceSeconds = record.avgPaceSeconds
        bestPaceSeconds = record.bestPaceSeconds
        calories = record.calories
        avgHeartRate = record.avgHeartRate
        elevationGain = record.elevationGainMeters
        splits = record.splits
        self.nickname = nickname
        let valid = BojiRunMath.downsamplePoints(record.points.filter { abs($0.latitude) > 0.001 || abs($0.longitude) > 0.001 }, maxCount: 260)
        route = Self.normalize(valid)
    }

    private static func normalize(_ points: [RunTrackPoint]) -> [CGPoint] {
        guard points.count >= 2 else { return [] }
        let lats = points.map(\.latitude), lons = points.map(\.longitude)
        guard let minLat = lats.min(), let maxLat = lats.max(), let minLon = lons.min(), let maxLon = lons.max() else { return [] }
        // 经度按纬度余弦缩放，形状才不会被拉扁。
        let k = cos(((minLat + maxLat) / 2) * .pi / 180)
        let w = max(0.00001, (maxLon - minLon) * k), h = max(0.00001, maxLat - minLat)
        let span = max(w, h)
        return points.map { p in
            let x = ((p.longitude - minLon) * k + (span - w) / 2) / span
            let y = 1 - ((p.latitude - minLat) + (span - h) / 2) / span
            return CGPoint(x: x, y: y)
        }
    }
}

enum BojiRunPosterTemplate: String, CaseIterable, Identifiable {
    case neon = "夜跑霓虹"
    case bib = "号码布"
    case spectrum = "配速声谱"
    case photo = "照片轨迹"
    var id: String { rawValue }
}

/// 把归一化轨迹放进一个矩形里画成 Path。
private func runRoutePath(_ route: [CGPoint], in rect: CGRect) -> Path {
    var path = Path()
    guard route.count >= 2 else { return path }
    for (i, p) in route.enumerated() {
        let point = CGPoint(x: rect.minX + p.x * rect.width, y: rect.minY + p.y * rect.height)
        if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
    }
    return path
}

/// 没有 GPS（跑步机）时的替代图形：一条按配速起伏的跑道曲线。
private func runFallbackRoute(_ splits: [RunSplitRecord]) -> [CGPoint] {
    let count = max(6, splits.count * 3)
    return (0...count).map { i in
        let t = Double(i) / Double(count)
        let a = t * .pi * 2
        return CGPoint(x: 0.5 + 0.42 * cos(a), y: 0.5 + 0.30 * sin(a))
    }
}

struct BojiRunPoster: View {
    let data: BojiRunPosterData
    let template: BojiRunPosterTemplate
    var photo: UIImage? = nil

    private var route: [CGPoint] { data.route.isEmpty ? runFallbackRoute(data.splits) : data.route }

    var body: some View {
        Group {
            switch template {
            case .neon: neon
            case .bib: bib
            case .spectrum: spectrum
            case .photo: photoRoute
            }
        }
        .frame(width: 1080, height: 1350)
        .clipped()
        .environment(\.colorScheme, .light)
    }

    // MARK: 1. 夜跑霓虹
    private var neon: some View {
        let glow = Color(red: 0.25, green: 1.0, blue: 0.75)
        let hot = Color(red: 1.0, green: 0.32, blue: 0.55)
        return ZStack(alignment: .topLeading) {
            LinearGradient(colors: [Color(red: 0.02, green: 0.03, blue: 0.07), Color(red: 0.05, green: 0.04, blue: 0.12)], startPoint: .top, endPoint: .bottom)
            // 远处城市的光斑
            Canvas { ctx, size in
                var seed: UInt64 = UInt64(max(1, data.durationSeconds))
                func rnd() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 33) / Double(1 << 31) }
                for _ in 0..<70 {
                    let r = 6 + rnd() * 26
                    let rect = CGRect(x: rnd() * size.width, y: rnd() * size.height, width: r, height: r)
                    ctx.fill(Path(ellipseIn: rect), with: .color((rnd() > 0.5 ? glow : hot).opacity(0.05 + rnd() * 0.08)))
                }
            }
            .blur(radius: 6)
            // 轨迹：三层由粗到细，做出霓虹管的发光
            let area = CGRect(x: 110, y: 230, width: 860, height: 700)
            runRoutePath(route, in: area).stroke(glow.opacity(0.25), style: StrokeStyle(lineWidth: 46, lineCap: .round, lineJoin: .round)).blur(radius: 26)
            runRoutePath(route, in: area).stroke(glow.opacity(0.6), style: StrokeStyle(lineWidth: 18, lineCap: .round, lineJoin: .round)).blur(radius: 8)
            runRoutePath(route, in: area).stroke(Color.white, style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
            if let start = route.first, let end = route.last {
                Circle().fill(glow).frame(width: 30, height: 30).shadow(color: glow, radius: 14)
                    .position(x: area.minX + start.x * area.width, y: area.minY + start.y * area.height)
                Circle().fill(hot).frame(width: 34, height: 34).overlay(Circle().stroke(.white, lineWidth: 5)).shadow(color: hot, radius: 16)
                    .position(x: area.minX + end.x * area.width, y: area.minY + end.y * area.height)
            }
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(data.timeOfDay).font(.system(size: 52, weight: .heavy))
                        Text(data.dateLine).font(.system(size: 24, weight: .medium, design: .monospaced)).opacity(0.55)
                    }
                    Spacer()
                    Text("BOJI RUN").font(.system(size: 26, weight: .black)).tracking(8).opacity(0.8)
                }
                Spacer()
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text(data.distanceText).font(.system(size: 220, weight: .black).width(.compressed)).foregroundStyle(.white)
                    Text("KM").font(.system(size: 56, weight: .heavy)).foregroundStyle(glow)
                }
                .shadow(color: glow.opacity(0.35), radius: 24)
                HStack(spacing: 0) {
                    neonStat("配速", data.paceText)
                    neonStat("用时", data.timeText)
                    if let hr = data.avgHeartRate { neonStat("心率", "\(hr)") } else { neonStat("热量", "\(Int(data.calories.rounded()))") }
                }
                .padding(.top, 18)
            }
            .foregroundStyle(.white)
            .padding(76)
        }
    }

    private func neonStat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.system(size: 24, weight: .bold)).opacity(0.5)
            Text(value).font(.system(size: 64, weight: .heavy, design: .monospaced)).lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: 2. 号码布
    private var bib: some View {
        let band = Color(red: 1.0, green: 0.36, blue: 0.13)
        let ink = Color(red: 0.08, green: 0.08, blue: 0.10)
        let paper = Color(red: 0.985, green: 0.98, blue: 0.97)
        return ZStack {
            LinearGradient(colors: [Color(red: 0.16, green: 0.26, blue: 0.62), Color(red: 0.06, green: 0.11, blue: 0.30)], startPoint: .topLeading, endPoint: .bottomTrailing)
            // 号码布本体
            VStack(spacing: 0) {
                ZStack {
                    band
                    HStack {
                        Text("BOJI CLUB 城市跑").font(.system(size: 40, weight: .black)).foregroundStyle(.white)
                        Spacer()
                        Text(ClubDates.label(data.date, format: "yyyy")).font(.system(size: 40, weight: .black, design: .monospaced)).foregroundStyle(.white.opacity(0.85))
                    }
                    .padding(.horizontal, 56)
                }
                .frame(height: 130)
                VStack(spacing: 8) {
                    Text(data.distanceText)
                        .font(.system(size: 300, weight: .black).width(.compressed))
                        .foregroundStyle(ink)
                        .lineLimit(1).minimumScaleFactor(0.5)
                    Text("公里  \(data.modeTitle)").font(.system(size: 40, weight: .heavy)).foregroundStyle(ink.opacity(0.7))
                }
                .padding(.top, 30)
                // 撕线
                HStack(spacing: 10) {
                    ForEach(0..<34, id: \.self) { _ in Circle().fill(ink.opacity(0.25)).frame(width: 8, height: 8) }
                }
                .padding(.vertical, 34)
                HStack(spacing: 0) {
                    bibCell("用时", data.timeText, ink)
                    Rectangle().fill(ink.opacity(0.15)).frame(width: 2, height: 120)
                    bibCell("平均配速", data.paceText, ink)
                    Rectangle().fill(ink.opacity(0.15)).frame(width: 2, height: 120)
                    bibCell("最快", data.bestPaceText, ink)
                }
                // 小小的轨迹缩略
                HStack {
                    ZStack {
                        RoundedRectangle(cornerRadius: 16).fill(ink.opacity(0.05))
                        runRoutePath(route, in: CGRect(x: 14, y: 14, width: 152, height: 112)).stroke(band, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                    }
                    .frame(width: 180, height: 140)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(data.dateLine + "  " + data.timeOfDay).font(.system(size: 26, weight: .bold, design: .monospaced))
                        Text("完赛者  " + (data.nickname ?? "薄肌成员")).font(.system(size: 30, weight: .heavy))
                        Text("\(Int(data.calories.rounded())) kcal  爬升 \(Int(data.elevationGain.rounded())) m").font(.system(size: 24, weight: .medium)).opacity(0.6)
                    }
                    .foregroundStyle(ink)
                    Spacer()
                }
                .padding(.horizontal, 56).padding(.top, 34)
                Spacer(minLength: 0)
            }
            .frame(width: 900, height: 1120)
            .background(paper)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay {
                // 四角别针孔
                GeometryReader { geo in
                    ForEach(0..<4, id: \.self) { i in
                        Circle().fill(Color(red: 0.10, green: 0.16, blue: 0.40)).frame(width: 34, height: 34)
                            .overlay(Circle().stroke(Color.white.opacity(0.9), lineWidth: 5))
                            .position(x: i % 2 == 0 ? 52 : geo.size.width - 52, y: i < 2 ? 190 : geo.size.height - 52)
                    }
                }
            }
            .rotationEffect(.degrees(-2))
            .shadow(color: .black.opacity(0.35), radius: 40, y: 26)
        }
    }

    private func bibCell(_ label: String, _ value: String, _ ink: Color) -> some View {
        VStack(spacing: 8) {
            Text(label).font(.system(size: 24, weight: .bold)).foregroundStyle(ink.opacity(0.5))
            Text(value).font(.system(size: 54, weight: .black, design: .monospaced)).foregroundStyle(ink).lineLimit(1).minimumScaleFactor(0.5)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: 3. 配速声谱
    private var spectrum: some View {
        let ink = Color(red: 0.07, green: 0.07, blue: 0.09)
        let splits = data.splits.isEmpty
            ? [RunSplitRecord(kmIndex: 1, durationSeconds: data.durationSeconds, distanceKM: data.distanceKM, paceSecondsPerKM: max(1, data.avgPaceSeconds))]
            : data.splits
        let paces = splits.map { Double(max(1, $0.paceSecondsPerKM)) }
        let fastest = paces.min() ?? 1, slowest = paces.max() ?? 1
        let fastestIndex = paces.firstIndex(of: fastest) ?? 0
        return ZStack(alignment: .topLeading) {
            Color(red: 0.965, green: 0.96, blue: 0.95)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text("配速声谱").font(.system(size: 34, weight: .heavy)).foregroundStyle(ink)
                    Spacer()
                    Text(data.dateLine).font(.system(size: 26, weight: .semibold, design: .monospaced)).foregroundStyle(ink.opacity(0.55))
                }
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(data.distanceText).font(.system(size: 250, weight: .black).width(.condensed)).foregroundStyle(ink)
                    Text("km").font(.system(size: 64, weight: .heavy)).foregroundStyle(ink.opacity(0.5))
                }
                .padding(.top, 10)
                Spacer()
                // 每公里一根柱子：越快越高、颜色越暖
                GeometryReader { geo in
                    let n = max(1, splits.count)
                    let gap: CGFloat = n > 20 ? 6 : 14
                    let barWidth = (geo.size.width - gap * CGFloat(n - 1)) / CGFloat(n)
                    HStack(alignment: .bottom, spacing: gap) {
                        ForEach(Array(splits.enumerated()), id: \.offset) { index, split in
                            let pace = Double(max(1, split.paceSecondsPerKM))
                            let t = slowest == fastest ? 1.0 : (slowest - pace) / (slowest - fastest)
                            let height = geo.size.height * CGFloat(0.28 + 0.72 * t)
                            VStack(spacing: 10) {
                                if index == fastestIndex {
                                    Text("最快").font(.system(size: 22, weight: .heavy)).foregroundStyle(ink)
                                }
                                RoundedRectangle(cornerRadius: min(16, barWidth / 2), style: .continuous)
                                    .fill(LinearGradient(colors: [Color(hue: 0.02 + 0.55 * (1 - t), saturation: 0.85, brightness: 1.0),
                                                                  Color(hue: 0.08 + 0.55 * (1 - t), saturation: 0.75, brightness: 0.85)],
                                                         startPoint: .top, endPoint: .bottom))
                                    .frame(width: barWidth, height: height)
                            }
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .bottomLeading)
                }
                .frame(height: 420)
                HStack {
                    Text("第 1 公里").font(.system(size: 22, weight: .semibold))
                    Spacer()
                    Text("第 \(splits.count) 公里").font(.system(size: 22, weight: .semibold))
                }
                .foregroundStyle(ink.opacity(0.45))
                .padding(.top, 12)
                Rectangle().fill(ink).frame(height: 4).padding(.vertical, 30)
                HStack(spacing: 0) {
                    spectrumStat("平均配速", data.paceText, ink)
                    spectrumStat("用时", data.timeText, ink)
                    spectrumStat("最快一公里", data.bestPaceText, ink)
                }
            }
            .padding(76)
        }
    }

    private func spectrumStat(_ label: String, _ value: String, _ ink: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.system(size: 24, weight: .bold)).foregroundStyle(ink.opacity(0.5))
            Text(value).font(.system(size: 56, weight: .heavy, design: .monospaced)).foregroundStyle(ink).lineLimit(1).minimumScaleFactor(0.5)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: 4. 照片轨迹
    private var photoRoute: some View {
        ZStack(alignment: .bottomLeading) {
            if let photo {
                Image(uiImage: photo).resizable().scaledToFill().frame(width: 1080, height: 1350).clipped()
            } else {
                LinearGradient(colors: [Color(red: 0.98, green: 0.70, blue: 0.45), Color(red: 0.86, green: 0.38, blue: 0.48), Color(red: 0.27, green: 0.22, blue: 0.47)], startPoint: .top, endPoint: .bottom)
            }
            LinearGradient(colors: [.black.opacity(0.25), .clear, .black.opacity(0.65)], startPoint: .top, endPoint: .bottom)
            let area = CGRect(x: 160, y: 180, width: 760, height: 640)
            runRoutePath(route, in: area).stroke(.black.opacity(0.25), style: StrokeStyle(lineWidth: 22, lineCap: .round, lineJoin: .round)).blur(radius: 10)
            runRoutePath(route, in: area).stroke(.white, style: StrokeStyle(lineWidth: 10, lineCap: .round, lineJoin: .round))
            VStack(alignment: .leading, spacing: 12) {
                Text("今天跑出了这条线").font(.system(size: 40, weight: .heavy))
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(data.distanceText).font(.system(size: 170, weight: .black).width(.compressed))
                    Text("km").font(.system(size: 52, weight: .heavy))
                }
                HStack(spacing: 34) {
                    Text(data.paceText + " /km")
                    Text(data.timeText)
                    Text("\(Int(data.calories.rounded())) kcal")
                }
                .font(.system(size: 36, weight: .bold, design: .monospaced))
                Text("BOJI RUN  " + data.dateLine).font(.system(size: 22, weight: .bold)).tracking(5).opacity(0.8)
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.35), radius: 10, y: 3)
            .padding(76)
        }
    }
}

// MARK: - 工作台

struct BojiRunPosterStudio: View {
    let data: BojiRunPosterData
    @Environment(\.dismiss) private var dismiss
    @State private var template: BojiRunPosterTemplate = .neon
    @State private var photoItem: PhotosPickerItem?
    @State private var photo: UIImage?
    @State private var exported: BojiPosterExport?
    @State private var error: String?
    /// BUILD181 #4：放照片可以直接拍。
    @State private var showCamera = false
    @State private var showLibrary = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                GeometryReader { geo in
                    let scale = min(geo.size.width / 1080, geo.size.height / 1350)
                    BojiRunPoster(data: data, template: template, photo: photo)
                        .scaleEffect(scale)
                        .frame(width: 1080 * scale, height: 1350 * scale)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .shadow(color: .black.opacity(0.18), radius: 20, y: 10)
                        .animation(.easeInOut(duration: 0.25), value: template)
                }
                .padding(.horizontal, 20)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(BojiRunPosterTemplate.allCases) { item in
                            Button { BojiHaptics.selection(); template = item } label: {
                                VStack(spacing: 6) {
                                    BojiRunPoster(data: data, template: item, photo: photo)
                                        .scaleEffect(64.0 / 1080)
                                        .frame(width: 64, height: 80)
                                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .strokeBorder(template == item ? BojiColor.textPrimary : .clear, lineWidth: 2.5))
                                    Text(item.rawValue).font(.system(size: 11, weight: template == item ? .bold : .medium))
                                        .foregroundStyle(template == item ? BojiColor.textPrimary : BojiColor.textSecondary)
                                }
                            }
                            .buttonStyle(.bojiTap)
                        }
                    }
                    .padding(.horizontal, 20)
                }

                HStack(spacing: 12) {
                    if template == .photo {
                        // 跑完当下最想拍一张：拍照放前面。
                        BojiPhotoSourceCapsule(
                            hasPhoto: photo != nil,
                            cameraFirst: Calendar.current.isDateInToday(data.date),
                            onCamera: { showCamera = true },
                            onLibrary: { showLibrary = true }
                        )
                    }
                    Spacer()
                    Button { export() } label: { Label("分享", systemImage: "square.and.arrow.up") }
                        .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .regular))
                }
                .padding(.horizontal, 20)
                if let error { Text(error).font(.caption).foregroundStyle(.red) }
            }
            .padding(.bottom, 12)
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle("分享跑步")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
            .photosPicker(isPresented: $showLibrary, selection: $photoItem, matching: .images)
            .bojiOnChange(of: photoItem) { _, item in
                Task {
                    guard let item, let raw = try? await item.loadTransferable(type: Data.self), let image = await ClubImage.preview(raw, pixels: 2400) else { return }
                    photo = image
                    photoItem = nil
                }
            }
            .fullScreenCover(isPresented: $showCamera) {
                BojiShareCameraSheet(title: BojiRunPosterTemplate.photo.rawValue) { image in photo = image }
            }
            .sheet(item: $exported) { file in ShareSheet(items: [file.url]) }
        }
    }

    @MainActor private func export() {
        let renderer = ImageRenderer(content: BojiRunPoster(data: data, template: template, photo: photo))
        renderer.proposedSize = ProposedViewSize(width: 1080, height: 1350)
        renderer.scale = 1
        renderer.isOpaque = true
        guard let image = renderer.uiImage, let png = image.pngData() else { error = "海报生成失败，请重试。"; return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("BojiRun-\(ClubDates.label(data.date, format: "yyyyMMdd"))-\(UUID().uuidString.prefix(6)).png")
        do { try png.write(to: url, options: .atomic); error = nil; exported = BojiPosterExport(url: url); BojiHaptics.success() }
        catch { self.error = "海报保存失败，请重试。" }
    }
}

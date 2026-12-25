import SwiftUI
import UIKit
import PhotosUI
import AVFoundation

enum ShareCardStyle: String, CaseIterable {
    case editorial = "暖纸诗刊"
    case heatmapGrid = "热力方格"
    case splitPoster = "撞色大字"
    case telemetry = "心率曲线"
    case photoGlass = "实景画中画"
    case cobalt = "透明贴纸"
    // BUILD182 #18：日报专属版式（见 BojiDailyPosters182.swift）。
    case dailyFront = "头版"
    case dailyClock = "24 小时"
    case dailyGrades = "成绩单"
    case dailyNumbers = "三个大数字"

    // 兼容历史调用别名
    static let obsidian: ShareCardStyle = .telemetry
    static let dark: ShareCardStyle = .heatmapGrid
    static let light: ShareCardStyle = .editorial
    static let aurora: ShareCardStyle = .cobalt
    static let acidTech: ShareCardStyle = .splitPoster

    var isTransparentExport: Bool {
        self == .cobalt
    }
}

/// 分享模板专属字体解析器：优先使用已打包的开源商用字体（Cormorant Garamond / Caveat / LXGW WenKai），
/// 未打包时自动平滑回退到 iOS 原生艺术花体与编辑部衬线体（SnellRoundhand / Didot / 宋体 / 楷体），零版权风险。
enum BojiShareTypography {
    private static func resolve(candidates: [String], size: CGFloat, fallback: Font) -> Font {
        for name in candidates {
            if UIFont(name: name, size: size) != nil {
                return .custom(name, size: size)
            }
        }
        return fallback
    }

    static func script(size: CGFloat) -> Font {
        resolve(
            candidates: ["Caveat-SemiBold", "CormorantGaramond-Italic", "SnellRoundhand-Bold", "SnellRoundhand", "SavoyeLetPlain"],
            size: size,
            fallback: .system(size: size, weight: .light, design: .serif).italic()
        )
    }

    static func editorialTitle(size: CGFloat) -> Font {
        resolve(
            candidates: ["LXGWWenKai-Regular", "STSongti-SC-Bold", "STSongti-SC-Regular", "Songti SC", "Didot-Bold"],
            size: size,
            fallback: .system(size: size, weight: .semibold, design: .serif)
        )
    }

    static func editorialBody(size: CGFloat) -> Font {
        resolve(
            candidates: ["LXGWWenKai-Regular", "STKaitiSC-Regular", "STSongti-SC-Regular", "PingFangSC-Light"],
            size: size,
            fallback: .system(size: size, weight: .regular)
        )
    }

    static func serifDisplay(size: CGFloat) -> Font {
        resolve(
            candidates: ["CormorantGaramond-SemiBold", "Didot", "BodoniSvtyTwoITCTT-Book", "Baskerville-SemiBold"],
            size: size,
            fallback: .system(size: size, weight: .medium, design: .serif)
        )
    }

    static func filmMono(size: CGFloat) -> Font {
        .system(size: size, weight: .medium, design: .monospaced)
    }
}

// Sharing is independent of the app home so reports, training and Club exports share one renderer.
struct ShareCardView: View {
    let title: String
    let headline: String
    let stats: [String]
    let tagline: String
    var sections: [ReportShareSection] = []
    var sectionTitle = ""
    var pageNumber = 1
    var pageCount = 1
    var identity: MemberProfile? = nil
    var artwork: UIImage? = nil
    var backgroundPhoto: UIImage? = nil
    var brandSymbol = "dumbbell.fill"
    var footerLabel = "BOJI CLUB ARCHIVE"
    var trainingFeedback: TrainingFeedback? = nil
    var themeBadge: String? = nil
    var themeTint: Color = .clear
    var cardStyle: ShareCardStyle = .editorial
    /// BUILD182 #18：日报分享时带上这一天的结构化数据，日报专属版式用它排版。
    var daily: BojiDailyShareData? = nil

    /// 当前是日报专属版式（单页，不分页）。
    var usesDailyLayout: Bool { daily != nil && (cardStyle.isDailyOnly || cardStyle == .cobalt) }

    var summaryPage: ShareCardView {
        let shownStats = Array(stats.prefix(4))
        let height: CGFloat = (identity == nil ? 620 : 550)
            - (trainingFeedback == nil ? 0 : 84)
            - (artwork == nil ? 0 : 270)
            - (shownStats.isEmpty ? 0 : 120)
        let text = ReportShareContent.summary(headline) { ShareCardPagination.fits($0, width: 880, height: max(220, height)) }
        return ShareCardView(title: title, headline: text, stats: shownStats, tagline: tagline,
            sectionTitle: sectionTitle.isEmpty ? "Journal" : sectionTitle, identity: identity, artwork: artwork,
            backgroundPhoto: backgroundPhoto, brandSymbol: brandSymbol, footerLabel: "BOJI CLUB",
            trainingFeedback: trainingFeedback, themeBadge: themeBadge, themeTint: themeTint, cardStyle: cardStyle, daily: daily)
    }

    var paginated: [ShareCardView] {
        let text = headline
        let groups = sections.isEmpty ? [ReportShareSection(title: "", text: text)] : sections
        let bodyHeight: CGFloat = (identity == nil ? 640 : 570) - (artwork == nil ? 0 : 290)
        let chunks = ReportShareContent.pages(groups) { ShareCardPagination.fits($0, width: 880, height: max(240, bodyHeight)) }
        return chunks.enumerated().map { index, chunk in
            ShareCardView(
                title: title,
                headline: chunk.text,
                stats: index == 0 ? Array(stats.prefix(4)) : [],
                tagline: tagline,
                sectionTitle: chunk.title,
                pageNumber: index + 1,
                pageCount: chunks.count,
                identity: identity,
                artwork: index == 0 ? artwork : nil,
                backgroundPhoto: backgroundPhoto,
                brandSymbol: brandSymbol,
                footerLabel: footerLabel,
                trainingFeedback: index == 0 ? trainingFeedback : nil,
                themeBadge: themeBadge,
                themeTint: themeTint,
                cardStyle: cardStyle,
                daily: daily
            )
        }
    }

    private var primaryInk: Color {
        switch cardStyle {
        case .editorial: return Color(red: 0.12, green: 0.12, blue: 0.13)
        case .splitPoster: return Color(red: 0.10, green: 0.11, blue: 0.13)
        case .heatmapGrid, .telemetry: return Color(red: 0.94, green: 0.93, blue: 0.90)
        case .photoGlass, .cobalt: return Color.white
        case .dailyFront, .dailyGrades, .dailyNumbers: return Color(red: 0.11, green: 0.11, blue: 0.12)
        case .dailyClock: return Color.white
        }
    }

    private var secondaryInk: Color {
        switch cardStyle {
        case .editorial: return Color(red: 0.30, green: 0.30, blue: 0.32)
        case .splitPoster: return Color(red: 0.34, green: 0.36, blue: 0.40)
        case .heatmapGrid, .telemetry: return Color(red: 0.72, green: 0.71, blue: 0.68)
        case .photoGlass, .cobalt: return Color.white.opacity(0.88)
        case .dailyFront, .dailyGrades, .dailyNumbers: return Color(red: 0.30, green: 0.30, blue: 0.32)
        case .dailyClock: return Color.white.opacity(0.88)
        }
    }

    private var tertiaryInk: Color {
        switch cardStyle {
        case .editorial: return Color(red: 0.54, green: 0.53, blue: 0.51)
        case .splitPoster: return Color(red: 0.56, green: 0.58, blue: 0.62)
        case .heatmapGrid, .telemetry: return Color(red: 0.50, green: 0.50, blue: 0.48)
        case .photoGlass, .cobalt: return Color.white.opacity(0.70)
        case .dailyFront, .dailyGrades, .dailyNumbers: return Color(red: 0.54, green: 0.53, blue: 0.51)
        case .dailyClock: return Color.white.opacity(0.70)
        }
    }

    private var hairlineBorder: Color {
        switch cardStyle {
        case .editorial, .splitPoster, .dailyFront, .dailyGrades, .dailyNumbers: return Color.black.opacity(0.11)
        case .heatmapGrid, .telemetry, .dailyClock: return Color.white.opacity(0.16)
        case .photoGlass, .cobalt: return Color.white.opacity(0.32)
        }
    }

    var body: some View {
        Group {
            switch cardStyle {
            case .editorial:
                editorialWarmPaperLayout
            case .heatmapGrid:
                heatmapGridLayout
            case .splitPoster:
                splitColorPosterLayout
            case .telemetry:
                telemetryCurveLayout
            case .photoGlass:
                photoFloatingGlassLayout
            case .cobalt:
                if let daily {
                    BojiDailyStickerPoster(data: daily, nickname: identity?.nickname, photo: backgroundPhoto, accent: themeTint)
                } else {
                    transparentStickerLayout
                }
            case .dailyFront, .dailyClock, .dailyGrades, .dailyNumbers:
                dailyLayout
            }
        }
        .frame(width: 1080, height: 1350)
        .clipped()
    }

    /// BUILD182 #18：日报专属版式。没有日报数据时（不会出现在别的入口里）退回暖纸诗刊。
    @ViewBuilder private var dailyLayout: some View {
        if let daily {
            let accent = themeTint == .clear ? Color(red: 0.47, green: 0.58, blue: 0.72) : themeTint
            switch cardStyle {
            case .dailyFront: BojiDailyFrontPagePoster(data: daily, nickname: identity?.nickname, accent: accent)
            case .dailyClock: BojiDailyClockPoster(data: daily, nickname: identity?.nickname, accent: accent)
            case .dailyGrades: BojiDailyReportCardPoster(data: daily, nickname: identity?.nickname, accent: accent)
            default: BojiDailyNumbersPoster(data: daily, nickname: identity?.nickname, accent: accent)
            }
        } else {
            editorialWarmPaperLayout
        }
    }

    // MARK: - 1. 暖纸诗刊（Editorial Script）

    private var editorialWarmPaperLayout: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.976, green: 0.969, blue: 0.949), Color(red: 0.949, green: 0.937, blue: 0.910)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Rectangle().stroke(hairlineBorder, lineWidth: 1.2).padding(48)

            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Boji Club")
                        .font(BojiShareTypography.script(size: 56))
                        .foregroundStyle(primaryInk)
                    Spacer()
                    Text(sectionTitle.isEmpty ? "TRAINING JOURNAL" : sectionTitle.uppercased())
                        .font(BojiShareTypography.serifDisplay(size: 18))
                        .tracking(3.2)
                        .foregroundStyle(tertiaryInk)
                }
                .padding(.bottom, 22)

                Rectangle().fill(hairlineBorder).frame(height: 1)

                VStack(alignment: .leading, spacing: 26) {
                    Text(title)
                        .font(BojiShareTypography.editorialTitle(size: 62))
                        .foregroundStyle(primaryInk)
                        .lineSpacing(8)
                        .lineLimit(2)
                        .minimumScaleFactor(0.78)

                    if let trainingFeedback {
                        TrainingFeedbackBadge(feedback: trainingFeedback, large: true)
                    }

                    if let artwork {
                        Image(uiImage: artwork)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: .infinity)
                            .frame(height: 260)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }

                    Text(headline)
                        .font(BojiShareTypography.editorialBody(size: 31))
                        .foregroundStyle(secondaryInk)
                        .lineSpacing(13)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 44)

                Spacer(minLength: 30)

                if !stats.isEmpty {
                    Rectangle().fill(hairlineBorder).frame(height: 1)
                    editorialStatStrip.padding(.vertical, 26)
                    Rectangle().fill(hairlineBorder).frame(height: 1)
                }

                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        if let identity {
                            HStack(spacing: 12) {
                                ClubAvatarView(profile: identity, size: 40)
                                Text(identity.nickname)
                                    .font(BojiShareTypography.editorialBody(size: 22))
                                    .foregroundStyle(primaryInk)
                            }
                        }
                        Text(tagline)
                            .font(BojiShareTypography.editorialBody(size: 22))
                            .foregroundStyle(tertiaryInk)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 4) {
                        Text("— Boji Club")
                            .font(BojiShareTypography.script(size: 36))
                            .foregroundStyle(primaryInk.opacity(0.85))
                        Text(pageCount > 1 ? "PAGE \(pageNumber) / \(pageCount)" : footerLabel)
                            .font(BojiShareTypography.serifDisplay(size: 14))
                            .tracking(2.0)
                            .foregroundStyle(tertiaryInk)
                    }
                }
                .padding(.top, 28)
            }
            .padding(96)
        }
    }

    // MARK: - 2. 热力方格（炭黑动作热力网格卡）

    private var heatmapGridLayout: some View {
        let lines = headline.split(separator: "\n").map(String.init).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let emerald = Color(red: 0.18, green: 0.84, blue: 0.56)
        return ZStack {
            LinearGradient(
                colors: [Color(red: 0.06, green: 0.07, blue: 0.09), Color(red: 0.03, green: 0.04, blue: 0.05)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            VStack(alignment: .leading, spacing: 36) {
                HStack {
                    Text("BOJI CLUB  HEATMAP")
                        .font(BojiShareTypography.filmMono(size: 18))
                        .tracking(3.0)
                        .foregroundStyle(emerald)
                    Spacer()
                    Text(sectionTitle.isEmpty ? "SESSION LOG" : sectionTitle.uppercased())
                        .font(BojiShareTypography.filmMono(size: 16))
                        .foregroundStyle(tertiaryInk)
                }

                Text(title)
                    .font(.system(size: 62, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)

                // 热力方格矩阵（视觉化组数密度）
                VStack(alignment: .leading, spacing: 14) {
                    Text("INTENSITY MATRIX")
                        .font(BojiShareTypography.filmMono(size: 15))
                        .tracking(2.4)
                        .foregroundStyle(tertiaryInk)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 7), spacing: 14) {
                        ForEach(0..<21, id: \.self) { idx in
                            let level = ((idx * 7 + lines.count * 3 + stats.count) % 4) + 1
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(emerald.opacity(0.14 + Double(level) * 0.20))
                                .frame(height: 54)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(emerald.opacity(0.3), lineWidth: 1)
                                )
                        }
                    }
                }
                .padding(28)
                .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 27, style: .continuous))

                // 2 列动作/亮点方格卡
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 18), GridItem(.flexible(), spacing: 18)], spacing: 18) {
                    ForEach(Array(lines.prefix(4).enumerated()), id: \.offset) { idx, line in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(String(format: "BLOCK %02d", idx + 1))
                                .font(BojiShareTypography.filmMono(size: 14))
                                .foregroundStyle(emerald)
                            Text(line.replacingOccurrences(of: "• ", with: ""))
                                .font(.system(size: 24, weight: .semibold))
                                .foregroundStyle(.white)
                                .lineLimit(2)
                        }
                        .padding(24)
                        .frame(maxWidth: .infinity, minHeight: 132, alignment: .topLeading)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    }
                }

                Spacer(minLength: 16)

                if !stats.isEmpty {
                    HStack(spacing: 16) {
                        ForEach(Array(stats.prefix(3).enumerated()), id: \.offset) { _, stat in
                            Text(stat)
                                .font(.system(size: 24, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                                .padding(.horizontal, 22)
                                .padding(.vertical, 16)
                                .frame(maxWidth: .infinity)
                                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                    }
                }

                HStack {
                    if let identity {
                        HStack(spacing: 12) {
                            ClubAvatarView(profile: identity, size: 42)
                            Text(identity.nickname)
                                .font(BojiShareTypography.filmMono(size: 20))
                                .foregroundStyle(.white)
                        }
                    }
                    Spacer()
                    Text("Boji Club")
                        .font(BojiShareTypography.script(size: 44))
                        .foregroundStyle(emerald)
                }
            }
            .padding(84)
        }
    }

    // MARK: - 3. 撞色大字（Split Color Poster）

    private var splitColorPosterLayout: some View {
        let cobalt = Color(red: 0.06, green: 0.42, blue: 0.96)
        let heroStat = stats.first ?? "DONE"
        return VStack(spacing: 0) {
            // 上半高饱和撞色大字区
            ZStack(alignment: .bottomLeading) {
                LinearGradient(
                    colors: [cobalt, Color(red: 0.04, green: 0.28, blue: 0.78)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                VStack(alignment: .leading, spacing: 26) {
                    HStack {
                        Text("BOJI CLUB")
                            .font(.system(size: 22, weight: .black, design: .rounded))
                            .tracking(3.0)
                            .foregroundStyle(.white.opacity(0.9))
                        Spacer()
                        Text(sectionTitle.isEmpty ? "WORKOUT" : sectionTitle.uppercased())
                            .font(BojiShareTypography.filmMono(size: 18))
                            .foregroundStyle(.white.opacity(0.75))
                    }

                    Spacer()

                    Text(heroStat)
                        .font(.system(size: 86, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .minimumScaleFactor(0.55)

                    Text(title)
                        .font(.system(size: 36, weight: .bold))
                        .foregroundStyle(.white.opacity(0.92))
                        .lineLimit(2)
                }
                .padding(80)
            }
            .frame(height: 680)

            // 下半极简纯白数据区
            ZStack {
                Color.white
                VStack(alignment: .leading, spacing: 28) {
                    Text(headline)
                        .font(.system(size: 30, weight: .medium))
                        .foregroundStyle(Color(red: 0.16, green: 0.18, blue: 0.22))
                        .lineSpacing(12)
                        .lineLimit(6)

                    Spacer(minLength: 16)

                    if stats.count > 1 {
                        Rectangle().fill(Color.black.opacity(0.1)).frame(height: 1)
                        HStack(spacing: 24) {
                            ForEach(Array(stats.dropFirst().prefix(3).enumerated()), id: \.offset) { _, st in
                                Text(st)
                                    .font(.system(size: 26, weight: .bold, design: .rounded))
                                    .foregroundStyle(Color(red: 0.10, green: 0.11, blue: 0.13))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                            }
                        }
                    }

                    HStack(alignment: .bottom) {
                        if let identity {
                            HStack(spacing: 12) {
                                ClubAvatarView(profile: identity, size: 42)
                                Text(identity.nickname)
                                    .font(.system(size: 22, weight: .semibold))
                                    .foregroundStyle(Color(red: 0.12, green: 0.12, blue: 0.14))
                            }
                        } else {
                            Text(tagline)
                                .font(.system(size: 22))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("Boji Club")
                            .font(BojiShareTypography.script(size: 46))
                            .foregroundStyle(cobalt)
                    }
                }
                .padding(80)
            }
            .frame(maxHeight: .infinity)
        }
    }

    // MARK: - 4. 心率曲线（暗房节奏与遥测曲线卡）

    private var telemetryCurveLayout: some View {
        let gold = Color(red: 0.88, green: 0.74, blue: 0.48)
        return ZStack {
            LinearGradient(
                colors: [Color(red: 0.068, green: 0.071, blue: 0.082), Color(red: 0.032, green: 0.035, blue: 0.044)],
                startPoint: .top,
                endPoint: .bottom
            )
            Rectangle().stroke(gold.opacity(0.24), lineWidth: 1).padding(44)

            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("BOJI TELEMETRY  35MM")
                        .font(BojiShareTypography.filmMono(size: 18))
                        .tracking(3.0)
                        .foregroundStyle(gold)
                    Spacer()
                    Text(String(format: "FRAME %02d / %02d", pageNumber, max(1, pageCount)))
                        .font(BojiShareTypography.filmMono(size: 16))
                        .foregroundStyle(tertiaryInk)
                }
                .padding(.bottom, 26)

                Rectangle().fill(gold.opacity(0.22)).frame(height: 1)

                VStack(alignment: .leading, spacing: 26) {
                    Text(title)
                        .font(BojiShareTypography.editorialTitle(size: 60))
                        .foregroundStyle(primaryInk)
                        .lineLimit(2)
                        .minimumScaleFactor(0.75)

                    // 节奏 / 心率曲线视觉装饰带
                    GeometryReader { geo in
                        let w = geo.size.width
                        let h = geo.size.height
                        let samples: [CGFloat] = [0.62, 0.55, 0.42, 0.28, 0.36, 0.18, 0.24, 0.14, 0.30, 0.22, 0.38, 0.50]
                        Path { path in
                            for (i, yRatio) in samples.enumerated() {
                                let x = w * CGFloat(i) / CGFloat(samples.count - 1)
                                let y = h * yRatio
                                if i == 0 { path.move(to: CGPoint(x: x, y: y)) }
                                else { path.addLine(to: CGPoint(x: x, y: y)) }
                            }
                        }
                        .stroke(
                            LinearGradient(colors: [gold.opacity(0.4), gold, Color(red: 0.24, green: 0.85, blue: 0.58)], startPoint: .leading, endPoint: .trailing),
                            style: StrokeStyle(lineWidth: 4.5, lineCap: .round, lineJoin: .round)
                        )
                    }
                    .frame(height: 120)
                    .padding(.vertical, 10)
                    .padding(.horizontal, 18)
                    .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 22, style: .continuous))

                    Text(headline)
                        .font(BojiShareTypography.editorialBody(size: 30))
                        .foregroundStyle(secondaryInk)
                        .lineSpacing(13)
                        .lineLimit(7)
                }
                .padding(.top, 40)

                Spacer(minLength: 28)

                if !stats.isEmpty {
                    Rectangle().fill(gold.opacity(0.24)).frame(height: 1)
                    editorialStatStrip.padding(.vertical, 22)
                    Rectangle().fill(gold.opacity(0.24)).frame(height: 1)
                }

                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        if let identity {
                            HStack(spacing: 12) {
                                ClubAvatarView(profile: identity, size: 40)
                                Text(identity.nickname)
                                    .font(BojiShareTypography.filmMono(size: 20))
                                    .foregroundStyle(primaryInk)
                            }
                        }
                        Text(tagline)
                            .font(BojiShareTypography.editorialBody(size: 21))
                            .foregroundStyle(tertiaryInk)
                    }
                    Spacer()
                    Text("Boji Club")
                        .font(BojiShareTypography.script(size: 48))
                        .foregroundStyle(gold)
                }
                .padding(.top, 28)
            }
            .padding(90)
        }
    }

    // MARK: - 5. 实景画中画（全幅背景照 + 底部液态玻璃数据卡）

    private var photoFloatingGlassLayout: some View {
        ZStack {
            if let photo = backgroundPhoto ?? artwork {
                Image(uiImage: photo)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 1080, height: 1350)
                    .clipped()
                    .overlay(
                        LinearGradient(
                            colors: [Color.black.opacity(0.18), Color.black.opacity(0.10), Color.black.opacity(0.68)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            } else {
                LinearGradient(
                    colors: [Color(red: 0.14, green: 0.19, blue: 0.28), Color(red: 0.06, green: 0.08, blue: 0.13)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }

            VStack(alignment: .leading) {
                HStack {
                    Text("Boji Club")
                        .font(BojiShareTypography.script(size: 56))
                        .foregroundStyle(.white)
                    Spacer()
                    Text(sectionTitle.isEmpty ? "MOMENT" : sectionTitle.uppercased())
                        .font(BojiShareTypography.filmMono(size: 18))
                        .tracking(2.6)
                        .foregroundStyle(.white.opacity(0.86))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 8)
                        .background(Color.black.opacity(0.32), in: Capsule())
                }
                .padding(72)

                Spacer()

                // 底部悬浮玻璃数据浮窗
                VStack(alignment: .leading, spacing: 22) {
                    Text(title)
                        .font(BojiShareTypography.editorialTitle(size: 50))
                        .foregroundStyle(.white)
                        .lineLimit(2)

                    Text(headline)
                        .font(BojiShareTypography.editorialBody(size: 27))
                        .foregroundStyle(.white.opacity(0.90))
                        .lineSpacing(10)
                        .lineLimit(4)

                    if !stats.isEmpty {
                        Rectangle().fill(Color.white.opacity(0.28)).frame(height: 1)
                        editorialStatStrip
                    }

                    HStack {
                        if let identity {
                            HStack(spacing: 10) {
                                ClubAvatarView(profile: identity, size: 36)
                                Text(identity.nickname)
                                    .font(BojiShareTypography.filmMono(size: 19))
                                    .foregroundStyle(.white.opacity(0.92))
                            }
                        }
                        Spacer()
                        Text(footerLabel)
                            .font(BojiShareTypography.filmMono(size: 15))
                            .foregroundStyle(.white.opacity(0.7))
                    }
                }
                .padding(44)
                .background(Color.black.opacity(0.46), in: RoundedRectangle(cornerRadius: 36, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 36, style: .continuous)
                        .stroke(Color.white.opacity(0.32), lineWidth: 1.5)
                )
                .padding(.horizontal, 56)
                .padding(.bottom, 64)
            }
        }
    }

    // MARK: - 6. 透明打卡贴纸（支持叠在自拍/餐食照片上）

    private var transparentStickerLayout: some View {
        ZStack {
            if let photo = backgroundPhoto {
                Image(uiImage: photo)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 1080, height: 1350)
                    .clipped()
                    .overlay(Color.black.opacity(0.22))
            } else {
                Color.clear
            }

            VStack(alignment: .leading, spacing: 26) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Boji Club")
                        .font(BojiShareTypography.script(size: 62))
                        .foregroundStyle(.white)
                    Spacer()
                    Text(sectionTitle.isEmpty ? "LOGGED" : sectionTitle.uppercased())
                        .font(BojiShareTypography.filmMono(size: 18))
                        .tracking(3.0)
                        .foregroundStyle(.white.opacity(0.85))
                }

                Spacer()

                VStack(alignment: .leading, spacing: 18) {
                    Text(title)
                        .font(BojiShareTypography.editorialTitle(size: 64))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .minimumScaleFactor(0.75)

                    Text(headline)
                        .font(BojiShareTypography.editorialBody(size: 30))
                        .foregroundStyle(.white.opacity(0.92))
                        .lineSpacing(10)
                        .lineLimit(5)
                }

                if !stats.isEmpty {
                    Rectangle().fill(Color.white.opacity(0.45)).frame(height: 1.2)
                    editorialStatStrip.padding(.vertical, 10)
                    Rectangle().fill(Color.white.opacity(0.45)).frame(height: 1.2)
                }

                HStack {
                    if let identity {
                        Text(identity.nickname)
                            .font(BojiShareTypography.filmMono(size: 22))
                            .foregroundStyle(.white.opacity(0.92))
                    } else {
                        Text(tagline)
                            .font(BojiShareTypography.editorialBody(size: 22))
                            .foregroundStyle(.white.opacity(0.88))
                    }
                    Spacer()
                    Text("— Boji Club")
                        .font(BojiShareTypography.script(size: 38))
                        .foregroundStyle(.white)
                }
            }
            .padding(84)
            .shadow(color: Color.black.opacity(0.42), radius: 14, x: 0, y: 4)
        }
    }

    private var editorialStatStrip: some View {
        let items = Array(stats.prefix(4))
        return HStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { idx, stat in
                Text(stat)
                    .font(BojiShareTypography.serifDisplay(size: 27))
                    .foregroundStyle(primaryInk)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .frame(maxWidth: .infinity, alignment: idx == 0 ? .leading : .center)

                if idx < items.count - 1 {
                    Rectangle()
                        .fill(hairlineBorder)
                        .frame(width: 1, height: 30)
                        .padding(.horizontal, 12)
                }
            }
        }
    }
}

enum ShareCardPagination {
    static func split(_ text: String, width: CGFloat, height: CGFloat) -> [String] {
        ShareTextPages.split(text) { fits($0, width: width, height: height) }
    }
    static func fits(_ text: String, width: CGFloat, height: CGFloat) -> Bool {
        let style = NSMutableParagraphStyle(); style.lineSpacing = 12
        let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 32, weight: .regular), .paragraphStyle: style]
        let size = (text as NSString).boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attributes, context: nil)
        return ceil(size.height) <= height
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

@MainActor
func renderShareImage(_ content: ShareCardView) -> UIImage? {
    let renderer = ImageRenderer(content: content.environment(\.colorScheme, .light).dynamicTypeSize(.large))
    renderer.proposedSize = ProposedViewSize(width: 1080, height: 1350)
    renderer.scale = 1
    renderer.isOpaque = !(content.cardStyle.isTransparentExport && content.backgroundPhoto == nil)
    guard let image = renderer.uiImage, image.size.width > 0, image.size.height > 0 else { return nil }
    return image
}

struct ShareDraft: Identifiable {
    let id = UUID()
    let card: ShareCardView
    var ownerID: Int? = nil
}

private struct PreparedShare: Identifiable {
    let id = UUID()
    let files: [URL]
}

struct ShareCardPreview: View {
    @EnvironmentObject private var store: AppStore
    @State private var includeIdentity = true
    @State private var includeFullReport = false
    /// BUILD182 #6：透明贴纸放第一位，也是默认选中。
    @State private var cardStyle: ShareCardStyle = .cobalt
    @State private var customPhotoItem: PhotosPickerItem?
    @State private var customBackgroundPhoto: UIImage?
    @State private var showFreeformEditor = false
    /// BUILD181 #4：配图可以直接拍。
    @State private var showCustomCamera = false
    @State private var showCustomLibrary = false
    let draft: ShareDraft
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var error: String?
    @State private var preparing = false
    @State private var attempt = 0
    @State private var preparedShare: PreparedShare?
    @State private var files: [URL] = []
    @State private var selectedPage = 0
    @State private var generatedPages = 0
    @State private var exportFolder: URL?
    @State private var renderTicket = UUID()
    @State private var ownerID: Int?
    // BUILD188 #5：透明贴纸（日报版）的预览也直接是取景框，点快门就定格成配图。
    @Environment(\.scenePhase) private var shareScenePhase
    @AppStorage("poster.camera.front") private var inlinePreferFront = false
    @State private var inlineCaptureID = 0
    @State private var inlineSwitchID = 0
    @State private var inlineStatus: MealCameraStatus = .preparing
    @State private var inlineCapturing = false
    @State private var inlineCameraOptIn = AVCaptureDevice.authorizationStatus(for: .video) == .authorized

    private var showsInlineViewfinder: Bool {
        cardStyle.isTransparentExport && customBackgroundPhoto == nil
    }

    private var inlineCameraActive: Bool {
        showsInlineViewfinder && inlineCameraOptIn && shareScenePhase == .active && image != nil
            && preparedShare == nil && !showCustomCamera && !showCustomLibrary && !showFreeformEditor
    }

    /// BUILD182 #18：日报入口只给日报版式（训练那几套不出现）；其它入口是原来的六套，透明贴纸在第一位。
    private var availableStyles: [ShareCardStyle] {
        draft.card.daily != nil ? ShareCardStyle.dailyStyles : ShareCardStyle.generalStyles
    }

    private var usesDailyLayout: Bool {
        draft.card.daily != nil && (cardStyle.isDailyOnly || cardStyle == .cobalt)
    }

    @ViewBuilder private var dailyInlineViewfinder: some View {
        ZStack {
            Color(red: 0.09, green: 0.10, blue: 0.13)
            if inlineCameraOptIn {
                BojiPosterCameraPreview(
                    active: inlineCameraActive,
                    captureID: inlineCaptureID,
                    switchID: inlineSwitchID,
                    flashMode: .off,
                    initialFront: inlinePreferFront,
                    receive: { img in
                        BojiHaptics.latch()
                        customBackgroundPhoto = img
                        attempt += 1
                    },
                    status: { value in inlineStatus = value },
                    captureFinished: { message in
                        inlineCapturing = false
                        if let message { error = message }
                    },
                    deviceChanged: { isFront, _ in inlinePreferFront = isFront }
                )
                if inlineStatus == .denied {
                    Button("允许使用相机，就能直接在这里取景  去开启") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(12)
                    .background(Color.black.opacity(0.4), in: Capsule())
                }
            } else {
                Button {
                    BojiHaptics.tick()
                    inlineCameraOptIn = true
                } label: {
                    Label("开启取景", systemImage: "camera.viewfinder")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 14)
                        .frame(height: 34)
                        .background(Color.white, in: Capsule())
                }
                .buttonStyle(.bojiTap)
            }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if !draft.card.sections.isEmpty && !usesDailyLayout {
                        Picker("分享内容", selection: $includeFullReport) {
                            Text("重点摘要（单图）").tag(false)
                            Text("完整分析（长图）").tag(true)
                        }.clubAdaptivePicker().disabled(preparing)
                            .bojiOnChange(of: includeFullReport) { _, _ in attempt += 1 }
                    }

                    // 6 套风格横向胶囊切换栏
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(availableStyles, id: \.self) { style in
                                let active = cardStyle == style
                                Button {
                                    BojiHaptics.selection()
                                    cardStyle = style
                                    attempt += 1
                                } label: {
                                    Text(style.rawValue)
                                        .font(.caption.weight(active ? .bold : .medium))
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 8)
                                        .foregroundStyle(active ? BojiColor.invertedInk : BojiColor.textPrimary)
                                        .background(active ? BojiColor.inkPrimary : BojiColor.cardSurface, in: Capsule())
                                        .overlay(Capsule().stroke(BojiColor.borderHairline, lineWidth: active ? 0 : 0.7))
                                }
                                .buttonStyle(.bojiTap)
                                .disabled(preparing)
                            }
                        }
                        .padding(.horizontal, 2)
                    }

                    if showsInlineViewfinder {
                        // BUILD188 #5：取景中：快门 + 翻转 + 相册。
                        HStack(spacing: 12) {
                            Button {
                                BojiHaptics.selection()
                                inlineSwitchID += 1
                            } label: {
                                Image(systemName: "arrow.triangle.2.circlepath.camera")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(BojiColor.textPrimary)
                                    .frame(width: 40, height: 40)
                                    .b180Control(Circle())
                            }
                            .buttonStyle(.bojiTap)
                            .disabled(!inlineCameraActive || inlineStatus != .ready)
                            .accessibilityLabel("翻转镜头")
                            Button {
                                guard inlineCameraActive, inlineStatus == .ready, !inlineCapturing else { return }
                                BojiHaptics.tick()
                                inlineCapturing = true
                                inlineCaptureID += 1
                            } label: {
                                ZStack {
                                    Circle().strokeBorder(BojiColor.textPrimary, lineWidth: 3).frame(width: 52, height: 52)
                                    Circle().fill(BojiColor.textPrimary).frame(width: 40, height: 40)
                                }
                                .contentShape(Circle())
                            }
                            .buttonStyle(.bojiTap)
                            .disabled(!inlineCameraActive || inlineStatus != .ready || inlineCapturing)
                            .accessibilityLabel("拍照")
                            Button {
                                BojiHaptics.tick()
                                showCustomLibrary = true
                            } label: {
                                Label("相册", systemImage: "photo.on.rectangle")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(BojiColor.textPrimary)
                                    .padding(.horizontal, 12)
                                    .frame(height: 36)
                                    .b180Control(Capsule())
                            }
                            .buttonStyle(.bojiTap)
                            Spacer()
                        }
                        .disabled(preparing)
                    } else if cardStyle == .photoGlass || cardStyle == .cobalt {
                        HStack(spacing: 10) {
                            BojiPhotoSourceCapsule(
                                hasPhoto: customBackgroundPhoto != nil,
                                cameraFirst: true,
                                compact: true,
                                onCamera: { showCustomCamera = true },
                                onLibrary: { showCustomLibrary = true }
                            )
                            .disabled(preparing)
                            if customBackgroundPhoto != nil {
                                Button("移除配图") {
                                    customBackgroundPhoto = nil
                                    attempt += 1
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(BojiColor.textSecondary)
                            }
                            Spacer()
                        }
                    }

                    if let image {
                        ZStack {
                            if cardStyle.isTransparentExport && customBackgroundPhoto == nil {
                                LinearGradient(
                                    colors: [Color(red: 0.16, green: 0.18, blue: 0.22), Color(red: 0.09, green: 0.10, blue: 0.13)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            }
                            Image(uiImage: image).resizable().scaledToFit()
                                .allowsHitTesting(false)
                                .background {
                                    if showsInlineViewfinder { dailyInlineViewfinder }
                                }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: BojiRadius.image, style: .continuous))
                        .shadow(color: .black.opacity(0.10), radius: 12, y: 5)
                        .accessibilityLabel("即将分享的记录卡片")

                        Text(cardStyle.isTransparentExport && customBackgroundPhoto == nil
                             ? "取景框里看到的就是成片；不拍照直接分享，导出的是透明背景 PNG。"
                             : "可左右切换 \(availableStyles.count) 套风格，或进入自由海报编辑器拖拽贴纸。")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        Toggle("显示头像与昵称", isOn: $includeIdentity).disabled(preparing)
                            .bojiOnChange(of: includeIdentity) { _, _ in attempt += 1 }

                        if files.count > 1 {
                            HStack {
                                Button("上一张") { selectPage(selectedPage - 1) }.disabled(selectedPage == 0)
                                Spacer(); Text("\(selectedPage + 1) / \(files.count)").font(.caption.monospacedDigit()); Spacer()
                                Button("下一张") { selectPage(selectedPage + 1) }.disabled(selectedPage + 1 >= files.count)
                            }.buttonStyle(SecondaryButton()).tint(.primary)
                        }
                    } else if let error {
                        BojiEmptyState("分享卡片暂未生成", systemImage: "photo", description: Text(error))
                        Button("重新生成") { attempt += 1 }.buttonStyle(SecondaryButton())
                    } else {
                        ClubLoadingCard(title: "正在生成分享卡片…", detail: "生成后可先预览，再选择分享方式。")
                        if generatedPages > 0 { Text("已生成 \(generatedPages) 张").font(.caption).foregroundStyle(.secondary) }
                    }
                }.padding(20)
            }
            .background { ClubBackground() }
            .navigationTitle("分享海报").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                if image != nil && !files.isEmpty {
                    VStack(spacing: 8) {
                        Button { preparedShare = PreparedShare(files: files) } label: {
                            Label(files.count > 1 ? "分享全部 \(files.count) 张" : "分享海报", systemImage: "square.and.arrow.up")
                        }
                        .buttonStyle(PrimaryButton())

                        Button {
                            BojiHaptics.tick()
                            showFreeformEditor = true
                        } label: {
                            Label("自由海报编辑器（贴纸 / 比例 / 自拍）", systemImage: "wand.and.stars")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                        .buttonStyle(.bojiTap)
                        .padding(.vertical, 2)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 10)
                    .background(.regularMaterial)
                }
            }
            .photosPicker(isPresented: $showCustomLibrary, selection: $customPhotoItem, matching: .images)
            .fullScreenCover(isPresented: $showCustomCamera) {
                BojiShareCameraSheet(title: cardStyle.rawValue) { img in
                    customBackgroundPhoto = img
                    attempt += 1
                }
            }
            .bojiOnChange(of: customPhotoItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let img = await ClubImage.preview(data, pixels: 2400) {
                        await MainActor.run {
                            customBackgroundPhoto = img
                            customPhotoItem = nil
                            attempt += 1
                        }
                    }
                }
            }
            .task(id: attempt) {
                if ownerID == nil { ownerID = draft.ownerID ?? store.editingAccountID }
                guard let ownerID, ownerID == store.editingAccountID else { dismiss(); return }
                let ticket = UUID(); renderTicket = ticket
                preparing = true; error = nil; image = nil; files = []; generatedPages = 0; selectedPage = 0
                if let exportFolder { try? FileManager.default.removeItem(at: exportFolder) }
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent("boji-share-" + UUID().uuidString, isDirectory: true)
                exportFolder = folder
                var content = draft.card
                content.identity = includeIdentity ? store.state.profile : nil
                content.cardStyle = cardStyle
                content.backgroundPhoto = customBackgroundPhoto
                defer { if renderTicket == ticket { preparing = false } }
                await Task.yield()
                do {
                    try Task.checkCancellation()
                    guard renderTicket == ticket, ownerID == store.editingAccountID else { throw CancellationError() }
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
                    var rendered: [URL] = []
                    // BUILD182 #18：日报专属版式是单页海报，不分页。
                    let cards: [ShareCardView] = content.usesDailyLayout ? [content]
                        : (!draft.card.sections.isEmpty && !includeFullReport ? [content.summaryPage] : content.paginated)
                    let isPNG = cardStyle.isTransparentExport && customBackgroundPhoto == nil
                    for (index, card) in cards.enumerated() {
                        try Task.checkCancellation()
                        guard renderTicket == ticket, ownerID == store.editingAccountID else { throw CancellationError() }
                        let data = autoreleasepool {
                            isPNG ? renderShareImage(card)?.pngData() : renderShareImage(card)?.jpegData(compressionQuality: 0.92)
                        }
                        guard let data else { throw AccountError.message("图片生成失败，请重试。") }
                        let ext = isPNG ? "png" : "jpg"
                        let file = folder.appendingPathComponent(String(format: "BojiClub-%03d.%@", index + 1, ext))
                        try data.write(to: file, options: [.atomic, .completeFileProtection])
                        rendered.append(file); generatedPages = index + 1
                        await Task.yield()
                    }
                    try Task.checkCancellation()
                    guard renderTicket == ticket, ownerID == store.editingAccountID else { throw CancellationError() }
                    files = rendered; selectPage(0)
                } catch is CancellationError {
                    try? FileManager.default.removeItem(at: folder)
                } catch {
                    if renderTicket == ticket, ownerID == store.editingAccountID { self.error = AppErrorText.message(error) }
                    try? FileManager.default.removeItem(at: folder)
                }
            }
            .sheet(item: $preparedShare) { item in ShareSheet(items: item.files) }
            .sheet(isPresented: $showFreeformEditor) {
                BojiFreeformPosterEditorSheet(
                    title: draft.card.title,
                    stats: draft.card.stats,
                    initialPhoto: customBackgroundPhoto ?? draft.card.artwork
                )
            }
            .bojiOnChange(of: store.editingAccountID) { _, id in
                if id != ownerID { renderTicket = UUID(); preparedShare = nil; dismiss() }
            }
            .onDisappear { if preparedShare == nil, let exportFolder { try? FileManager.default.removeItem(at: exportFolder) } }
        }
    }
    private func selectPage(_ index: Int) {
        guard files.indices.contains(index) else { return }
        selectedPage = index
        image = BojiImagePipeline.shared.thumbnailSync(at: files[index], maxPixelSize: 1600) ?? UIImage(contentsOfFile: files[index].path)
        if image == nil { error = "分享图片读取失败，请重新生成。" }
    }
}

// MARK: - 自由海报编辑器（换底色/相册图 + 3 种比例 + 可拖拽/缩放/旋转/双击换样式贴纸）

private struct BojiFreeformSticker: Identifiable {
    enum Style: Int, CaseIterable { case pureWhite = 0, frostedGlass = 1, obsidian = 2 }
    let id = UUID()
    var text: String
    var isScript: Bool = false
    var offset: CGSize = .zero
    var scale: CGFloat = 1.0
    var angle: Angle = .zero
    var style: Style = .frostedGlass
}

private struct BojiFreeformPosterEditorSheet: View {
    enum CanvasRatio: String, CaseIterable, Identifiable {
        case portrait = "3:4"
        case square = "1:1"
        case story = "9:16"
        var id: String { rawValue }
        var cgSize: CGSize {
            switch self {
            case .portrait: return CGSize(width: 330, height: 440)
            case .square: return CGSize(width: 330, height: 330)
            case .story: return CGSize(width: 270, height: 480)
            }
        }
    }

    enum CanvasBackdrop: String, CaseIterable, Identifiable {
        case obsidian = "曜石黑"
        case warmPaper = "暖纸米"
        case cobalt = "深海蓝"
        case photo = "相册自拍"
        var id: String { rawValue }
    }

    private struct ExportedItem: Identifiable { let id = UUID(); let image: UIImage }

    let title: String
    let stats: [String]
    let initialPhoto: UIImage?

    @Environment(\.dismiss) private var dismiss
    @State private var ratio: CanvasRatio = .portrait
    @State private var backdrop: CanvasBackdrop = .obsidian
    @State private var photoItem: PhotosPickerItem?
    @State private var backgroundPhoto: UIImage?
    @State private var stickers: [BojiFreeformSticker] = []
    /// BUILD181 #4：「照片」底可以拍一张或从相册选。
    @State private var showCamera = false
    @State private var showLibrary = false
    @State private var showAddTextAlert = false
    @State private var newStickerText = ""
    @State private var exported: ExportedItem?

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                // 画布比例切换
                HStack(spacing: 8) {
                    ForEach(CanvasRatio.allCases) { r in
                        Button(r.rawValue) {
                            BojiHaptics.selection()
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) { ratio = r }
                        }
                        .font(.caption.weight(ratio == r ? .bold : .medium))
                        .foregroundStyle(ratio == r ? BojiColor.invertedInk : BojiColor.textSecondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(ratio == r ? BojiColor.inkPrimary : BojiColor.cardSurface, in: Capsule())
                        .buttonStyle(.bojiTap)
                    }
                    Spacer()
                    Button {
                        newStickerText = ""
                        showAddTextAlert = true
                    } label: {
                        Label("加文字", systemImage: "text.badge.plus")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(BojiColor.cardSurface, in: Capsule())
                    }
                    .buttonStyle(.bojiTap)
                }
                .padding(.horizontal, 18)

                Spacer(minLength: 4)

                posterCanvas(interactive: true)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .shadow(color: .black.opacity(0.16), radius: 16, y: 8)

                Text("拖拽贴纸移动  双指缩放/旋转  双击贴纸切换风格")
                    .font(.caption2)
                    .foregroundStyle(BojiColor.textTertiary)

                Spacer(minLength: 4)

                // 底部背景选择器
                HStack(spacing: 8) {
                    ForEach(CanvasBackdrop.allCases) { b in
                        if b == .photo {
                            Menu {
                                Button { showCamera = true } label: { Label("拍一张", systemImage: "camera") }
                                Button { showLibrary = true } label: { Label("从相册选", systemImage: "photo.on.rectangle") }
                                if backgroundPhoto != nil && backdrop != .photo {
                                    Button { backdrop = .photo } label: { Label("用刚才的照片", systemImage: "photo") }
                                }
                            } label: {
                                Label(b.rawValue, systemImage: "photo")
                                    .font(.caption.weight(backdrop == b ? .bold : .medium))
                                    .foregroundStyle(backdrop == b ? BojiColor.invertedInk : BojiColor.textPrimary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(backdrop == b ? BojiColor.inkPrimary : BojiColor.cardSurface, in: Capsule())
                            }
                            .buttonStyle(.bojiTap)
                        } else {
                            Button(b.rawValue) {
                                BojiHaptics.selection()
                                backdrop = b
                            }
                            .font(.caption.weight(backdrop == b ? .bold : .medium))
                            .foregroundStyle(backdrop == b ? BojiColor.invertedInk : BojiColor.textPrimary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(backdrop == b ? BojiColor.inkPrimary : BojiColor.cardSurface, in: Capsule())
                            .buttonStyle(.bojiTap)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
            }
            .padding(.top, 10)
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle("自由海报编辑器")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("返回") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("导出海报") { exportCanvas() }
                        .fontWeight(.bold)
                }
            }
            .onAppear {
                if stickers.isEmpty {
                    backgroundPhoto = initialPhoto
                    if initialPhoto != nil { backdrop = .photo }
                    stickers = [
                        BojiFreeformSticker(text: "Boji Club", isScript: true, offset: CGSize(width: 0, height: -120), style: .pureWhite),
                        BojiFreeformSticker(text: title, offset: CGSize(width: 0, height: 10), style: .frostedGlass),
                        BojiFreeformSticker(text: stats.prefix(2).joined(separator: "  "), offset: CGSize(width: 0, height: 110), style: .obsidian)
                    ].filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
                }
            }
            .photosPicker(isPresented: $showLibrary, selection: $photoItem, matching: .images)
            .fullScreenCover(isPresented: $showCamera) {
                BojiShareCameraSheet(title: "自由海报") { img in
                    backgroundPhoto = img
                    backdrop = .photo
                }
            }
            .bojiOnChange(of: photoItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let img = await ClubImage.preview(data, pixels: 2400) {
                        await MainActor.run {
                            backgroundPhoto = img
                            backdrop = .photo
                            photoItem = nil
                        }
                    }
                }
            }
            .alert("添加文字贴纸", isPresented: $showAddTextAlert) {
                TextField("例如：今日练背超爽", text: $newStickerText)
                Button("添加") {
                    let clean = newStickerText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !clean.isEmpty {
                        stickers.append(BojiFreeformSticker(text: clean, offset: .zero, style: .frostedGlass))
                    }
                }
                Button("取消", role: .cancel) {}
            }
            .sheet(item: $exported) { item in
                NavigationStack {
                    VStack(spacing: 16) {
                        Image(uiImage: item.image)
                            .resizable()
                            .scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                            .padding(20)
                        ShareLink(item: Image(uiImage: item.image), preview: SharePreview("BOJI 海报", image: Image(uiImage: item.image))) {
                            Label("保存或分享这张海报", systemImage: "square.and.arrow.up")
                                .font(.headline.weight(.bold))
                                .frame(maxWidth: .infinity, minHeight: 50)
                                .foregroundStyle(BojiColor.invertedInk)
                                .bojiProminentGlass(in: Capsule(), interactive: true)
                        }
                        .padding(.horizontal, 20)
                        .padding(.bottom, 16)
                    }
                    .background(Color.appBackground.ignoresSafeArea())
                    .navigationTitle("导出预览")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { exported = nil } } }
                }
            }
            .clubKeyboardDone()
        }
    }

    private func posterCanvas(interactive: Bool) -> some View {
        let size = ratio.cgSize
        return ZStack {
            switch backdrop {
            case .obsidian:
                LinearGradient(colors: [Color(red: 0.08, green: 0.09, blue: 0.11), Color(red: 0.03, green: 0.03, blue: 0.04)], startPoint: .topLeading, endPoint: .bottomTrailing)
            case .warmPaper:
                LinearGradient(colors: [Color(red: 0.976, green: 0.968, blue: 0.946), Color(red: 0.942, green: 0.930, blue: 0.902)], startPoint: .topLeading, endPoint: .bottomTrailing)
            case .cobalt:
                LinearGradient(colors: [Color(red: 0.05, green: 0.36, blue: 0.88), Color(red: 0.03, green: 0.14, blue: 0.42)], startPoint: .topLeading, endPoint: .bottomTrailing)
            case .photo:
                if let backgroundPhoto {
                    Image(uiImage: backgroundPhoto)
                        .resizable()
                        .scaledToFill()
                        .frame(width: size.width, height: size.height)
                        .clipped()
                } else {
                    Color(white: 0.12)
                }
            }

            ForEach($stickers) { $sticker in
                stickerView(sticker: $sticker, interactive: interactive)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }

    @ViewBuilder
    private func stickerView(sticker: Binding<BojiFreeformSticker>, interactive: Bool) -> some View {
        let s = sticker.wrappedValue
        let content = Text(s.text)
            .font(s.isScript ? BojiShareTypography.script(size: 32) : .system(size: 16, weight: .bold))
            .multilineTextAlignment(.center)
            .padding(.horizontal, s.isScript ? 10 : 14)
            .padding(.vertical, s.isScript ? 4 : 9)
            .foregroundStyle(s.style == .obsidian ? Color.white : (s.style == .pureWhite && backdrop == .warmPaper ? Color(white: 0.12) : Color.white))
            .background {
                if s.isScript {
                    Color.clear
                } else if s.style == .frostedGlass {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color.black.opacity(0.36))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.white.opacity(0.35), lineWidth: 0.9))
                } else if s.style == .obsidian {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color(white: 0.10).opacity(0.92))
                } else {
                    Color.clear
                }
            }
            .shadow(color: .black.opacity(s.style == .pureWhite ? 0.35 : 0.16), radius: 6, y: 3)
            .scaleEffect(s.scale)
            .rotationEffect(s.angle)
            .offset(s.offset)

        if interactive {
            content
                .gesture(
                    DragGesture()
                        .onChanged { value in
                            sticker.wrappedValue.offset = CGSize(
                                width: s.offset.width + value.translation.width * 0.35,
                                height: s.offset.height + value.translation.height * 0.35
                            )
                        }
                )
                .simultaneousGesture(
                    MagnificationGesture()
                        .onChanged { val in
                            sticker.wrappedValue.scale = max(0.5, min(2.4, val))
                        }
                )
                .simultaneousGesture(
                    RotationGesture()
                        .onChanged { ang in
                            sticker.wrappedValue.angle = ang
                        }
                )
                .onTapGesture(count: 2) {
                    BojiHaptics.tick()
                    let all = BojiFreeformSticker.Style.allCases
                    let next = (s.style.rawValue + 1) % all.count
                    sticker.wrappedValue.style = all[next]
                }
        } else {
            content
        }
    }

    @MainActor
    private func exportCanvas() {
        let renderer = ImageRenderer(content: posterCanvas(interactive: false))
        renderer.scale = 3.0
        if let uiImage = renderer.uiImage {
            BojiHaptics.success()
            exported = ExportedItem(image: uiImage)
        }
    }
}

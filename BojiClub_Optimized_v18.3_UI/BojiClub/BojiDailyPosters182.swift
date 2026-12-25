import SwiftUI
import UIKit

// MARK: - BUILD182 #18：日报专属分享海报
//
// 原来日报分享用的是训练分享那几套（热力方格是动作网格、心率曲线是训练心率），讲的是「这一场训练」，不是「这一天」。
// 日报的主角是一整天：练了什么、吃了什么、睡得怎样、AI 的一句评语和今日指数。这里是五套只给日报用的版式：
//   透明贴纸（日报版） · THE BOJI DAILY 头版 · 24 小时表盘 · 成绩单 · 三个大数字
// 全部 1080×1350；需要的数据在打开分享页时一次性算好（餐食照片预先读成小图，ImageRenderer 不等异步加载）。

struct BojiDailyShareMeal {
    let hour: Double
    let calories: Double
    let category: String
    let photo: UIImage?
}

struct BojiDailyShareData {
    var date: Date
    var score: Int?
    var headline: String
    var verdict: String
    var sets: Int
    var plannedSets: Int
    var volumeKG: Double
    var exerciseNames: [String]
    var calories: Double
    var calorieMin: Double
    var calorieMax: Double
    var calorieTarget: Double
    var protein: Double
    var proteinTarget: Double
    var sleepHours: Double?
    var sleepStartHour: Double?
    var sleepEndHour: Double?
    var workoutStartHour: Double?
    var workoutEndHour: Double?
    var restingHR: Double?
    var steps: Double?
    var meals: [BojiDailyShareMeal]

    @MainActor
    static func make(result: AIResult, log: DayLog, date: Date, store: AppStore, health: HealthDay?) -> BojiDailyShareData {
        let target = store.reportNutritionTarget(on: date) ?? NutritionTarget.estimate(store.state.profile)
        // v13 #13：日报分享卡片排除已取消场次、热身组与有氧动作，并与单侧 ×2 容量口径完全对齐。
        let cancelledIDs = Set((log.workoutSessions ?? []).filter { $0.cancelledAt != nil }.map(\.id))
        let validExercises = log.exercises.filter { ex in
            guard let sid = ex.workoutSessionID else { return true }
            return !cancelledIDs.contains(sid)
        }
        let strengthExercises = validExercises.filter { !$0.isCardioExercise }
        let workingSets = strengthExercises.reduce(0) { acc, ex in
            let working = ex.sets.filter { $0.validCompletion && $0.setKind != .warmup }.count
            let fallback = working > 0 ? working : ex.sets.filter(\.validCompletion).count
            return acc + fallback
        }
        let plannedStrengthSets = strengthExercises.reduce(0) { acc, ex in
            let planned = ex.sets.filter { $0.setKind != .warmup }.count
            return acc + (planned > 0 ? planned : ex.sets.count)
        }
        let totalVolume = validExercises.reduce(0.0) { $0 + $1.totalVolume }
        let cal = ClubDates.calendar
        func hour(_ d: Date?) -> Double? {
            guard let d else { return nil }
            let c = cal.dateComponents([.hour, .minute], from: d)
            return Double(c.hour ?? 0) + Double(c.minute ?? 0) / 60
        }
        let fallbackHour: [String: Double] = ["早餐": 8, "午餐": 12.5, "晚餐": 19, "加餐": 15.5]
        let meals = log.meals.map { meal -> BojiDailyShareMeal in
            var photo: UIImage?
            if let url = store.photoFile(for: meal) {
                photo = BojiImagePipeline.shared.thumbnailSync(at: url, maxPixelSize: 260)
            }
            return BojiDailyShareMeal(
                hour: meal.eatenMinute218.map { Double($0) / 60 } ?? hour(meal.loggedAt) ?? fallbackHour[meal.category] ?? 12,
                calories: meal.calories,
                category: meal.category,
                photo: photo
            )
        }
        let summary = (result.summary ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let firstSentence = summary.split(whereSeparator: { "。！？!?\n".contains($0) }).first.map(String.init) ?? summary
        let sleep = health?.nightSleep ?? health?.sleep
        return BojiDailyShareData(
            date: date,
            score: result.score,
            headline: (result.headline ?? result.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            verdict: String(firstSentence.prefix(46)),
            sets: workingSets,
            plannedSets: plannedStrengthSets,
            volumeKG: totalVolume,
            exerciseNames: validExercises.filter { $0.sets.contains(where: \.validCompletion) }.map(\.displayName),
            calories: log.calories,
            calorieMin: target.caloriesMin,
            calorieMax: target.caloriesMax,
            calorieTarget: target.targetCaloriesMid,
            protein: log.protein,
            proteinTarget: target.targetProteinGrams,
            sleepHours: sleep?.value,
            sleepStartHour: hour(health?.nightSleepStart),
            sleepEndHour: hour(health?.nightSleepEnd),
            workoutStartHour: hour(log.workoutStartedAt),
            workoutEndHour: hour(log.workoutEndedAt),
            restingHR: health?.restingHeartRate?.value,
            steps: health?.steps?.value,
            meals: meals
        )
    }

    // MARK: 派生

    var dateLine: String { ClubDates.label(date, format: "M月d日 EEEE") }
    var issueLine: String {
        let year = ClubDates.calendar.component(.year, from: date)
        let day = ClubDates.calendar.ordinality(of: .day, in: .year, for: date) ?? 1
        return "VOL.\(year)  NO.\(String(format: "%03d", day))"
    }
    var volumeText: String {
        if volumeKG <= 0 { return "—" }
        return volumeKG >= 1000 ? String(format: "%.1f 吨", volumeKG / 1000) : "\(Int(volumeKG.rounded())) kg"
    }
    var scoreText: String { score.map(String.init) ?? "—" }

    /// 达标率换算成等级（文案和海报共用）。
    static func grade(_ ratio: Double?) -> String {
        guard let ratio else { return "—" }
        switch ratio {
        case 0.95...: return "A"
        case 0.85..<0.95: return "A−"
        case 0.75..<0.85: return "B+"
        case 0.65..<0.75: return "B"
        case 0.5..<0.65: return "C"
        default: return "D"
        }
    }

    var trainingRatio: Double? {
        guard plannedSets > 0 else { return sets > 0 ? 1 : nil }
        return min(1, Double(sets) / Double(plannedSets))
    }
    var proteinRatio: Double? { proteinTarget > 0 && protein > 0 ? min(1, protein / proteinTarget) : nil }
    var calorieRatio: Double? {
        guard calories > 0, calorieTarget > 0 else { return nil }
        if calories >= calorieMin && calories <= calorieMax { return 1 }
        let edge = calories < calorieMin ? calorieMin : calorieMax
        return max(0, 1 - abs(calories - edge) / calorieTarget)
    }
    var sleepRatio: Double? { sleepHours.map { min(1, $0 / 7.5) } }
}

enum BojiDailySharePhotos {
    static func thumbnail(_ image: UIImage, side: CGFloat) -> UIImage {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return image }
        let scale = side / min(size.width, size.height)
        let target = CGSize(width: side, height: side)
        let drawn = CGSize(width: size.width * scale, height: size.height * scale)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(x: (side - drawn.width) / 2, y: (side - drawn.height) / 2, width: drawn.width, height: drawn.height))
        }
    }
}

extension ShareCardStyle {
    /// 日报专属的版式。
    var isDailyOnly: Bool { [.dailyFront, .dailyClock, .dailyGrades, .dailyNumbers].contains(self) }

    /// 日报入口能选的版式：透明贴纸在第一位；训练那几套（热力方格、心率曲线、撞色大字）不出现在日报里。
    static let dailyStyles: [ShareCardStyle] = [.cobalt, .dailyFront, .dailyClock, .dailyGrades, .dailyNumbers, .editorial, .photoGlass]
    /// 训练 / 其它入口：透明贴纸放第一位（BUILD182 #6）。
    static let generalStyles: [ShareCardStyle] = [.cobalt, .editorial, .heatmapGrid, .splitPoster, .telemetry, .photoGlass]
}

// MARK: - 1. 透明贴纸 · 日报版

struct BojiDailyStickerPoster: View {
    let data: BojiDailyShareData
    let nickname: String?
    let photo: UIImage?
    let accent: Color

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if let photo {
                Image(uiImage: photo).resizable().scaledToFill().frame(width: 1080, height: 1350).clipped()
                LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .center, endPoint: .bottom)
            } else {
                Color.clear
            }
            VStack(alignment: .leading, spacing: 34) {
                HStack(alignment: .center, spacing: 30) {
                    ZStack {
                        Circle().stroke(Color.white.opacity(0.28), lineWidth: 18)
                        Circle()
                            .trim(from: 0, to: Double(data.score ?? 0) / 100)
                            .stroke(Color.white, style: StrokeStyle(lineWidth: 18, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        VStack(spacing: 0) {
                            Text(data.scoreText)
                                .font(.system(size: 92, weight: .semibold, design: .serif).monospacedDigit())
                            Text("今日指数")
                                .font(.system(size: 22, weight: .semibold))
                                .opacity(0.85)
                        }
                    }
                    .frame(width: 250, height: 250)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(data.dateLine)
                            .font(.system(size: 30, weight: .semibold))
                        if !data.headline.isEmpty {
                            Text(data.headline)
                                .font(.system(size: 46, weight: .bold))
                                .lineLimit(2)
                                .minimumScaleFactor(0.7)
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 18) {
                    row("练", data.sets > 0 ? "\(data.sets) 组  \(data.volumeText)" : "今天休息")
                    row("吃", data.calories > 0 ? "\(Int(data.calories.rounded())) kcal  蛋白 \(Int(data.protein.rounded())) g" : "还没记")
                    row("睡", data.sleepHours.map { String(format: "%.1f 小时", $0) } ?? "没有记录")
                }
                HStack(spacing: 14) {
                    BojiBrandMark(size: 40, style: .onDark)
                    Text("BOJI CLUB" + (nickname.map { "  \($0)" } ?? ""))
                        .font(.system(size: 24, weight: .semibold, design: .monospaced))
                        .tracking(3)
                        .opacity(0.9)
                }
            }
            .foregroundStyle(.white)
            .padding(84)
            .shadow(color: .black.opacity(0.45), radius: 14, y: 4)
        }
        .frame(width: 1080, height: 1350)
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 22) {
            Text(label)
                .font(.system(size: 34, weight: .bold))
                .frame(width: 60, alignment: .leading)
                .opacity(0.75)
            Text(value)
                .font(.system(size: 44, weight: .semibold, design: .serif).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
    }
}

// MARK: - 2. THE BOJI DAILY 头版

struct BojiDailyFrontPagePoster: View {
    let data: BojiDailyShareData
    let nickname: String?
    let accent: Color

    private let paper = Color(red: 0.957, green: 0.945, blue: 0.918)
    private let ink = Color(red: 0.11, green: 0.11, blue: 0.12)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 报头
            VStack(spacing: 14) {
                Rectangle().fill(ink).frame(height: 4)
                Text("THE BOJI DAILY")
                    .font(.system(size: 104, weight: .black, design: .serif))
                    .tracking(2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(maxWidth: .infinity)
                HStack {
                    Text(data.issueLine)
                    Spacer()
                    Text(data.dateLine)
                    Spacer()
                    Text("今日指数 \(data.scoreText)")
                }
                .font(.system(size: 22, weight: .semibold, design: .monospaced))
                Rectangle().fill(ink).frame(height: 1.5)
                Rectangle().fill(ink).frame(height: 1.5).padding(.top, -10)
            }
            // 头条
            Text(data.headline.isEmpty ? "今天的你，上了头版" : data.headline)
                .font(.system(size: 88, weight: .black, design: .serif))
                .lineLimit(2)
                .minimumScaleFactor(0.55)
                .padding(.top, 36)
            if !data.verdict.isEmpty {
                Text(data.verdict)
                    .font(.system(size: 34, weight: .regular, design: .serif).italic())
                    .lineSpacing(6)
                    .lineLimit(3)
                    .padding(.top, 18)
            }
            Rectangle().fill(ink.opacity(0.85)).frame(height: 1).padding(.vertical, 30)
            // 三栏 + 图片新闻
            HStack(alignment: .top, spacing: 0) {
                column("体育版", value: data.sets > 0 ? "\(data.sets)" : "—", unit: "组",
                       lines: [data.volumeText == "—" ? "今日休赛" : "总容量 \(data.volumeText)", data.exerciseNames.prefix(2).joined(separator: "、")])
                divider
                column("饮食版", value: data.calories > 0 ? "\(Int(data.calories.rounded()))" : "—", unit: "kcal",
                       lines: ["蛋白 \(Int(data.protein.rounded())) g", "\(data.meals.count) 餐"])
                divider
                column("健康版", value: data.sleepHours.map { String(format: "%.1f", $0) } ?? "—", unit: "h",
                       lines: [data.restingHR.map { "静息心率 \(Int($0.rounded()))" } ?? "静息心率 —",
                               data.steps.map { "步数 \(Int($0.rounded()))" } ?? ""])
            }
            .frame(height: 300)
            Spacer(minLength: 20)
            if let photo = data.meals.first(where: { $0.photo != nil })?.photo {
                HStack(alignment: .bottom, spacing: 24) {
                    Image(uiImage: photo).resizable().scaledToFill()
                        .frame(width: 300, height: 240).clipped()
                        .grayscale(0.15)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("图片新闻")
                            .font(.system(size: 20, weight: .bold))
                        Text("本报记者在餐桌现场拍到的一餐。")
                            .font(.system(size: 24, design: .serif).italic())
                            .lineLimit(2)
                    }
                    Spacer()
                }
            }
            Rectangle().fill(ink).frame(height: 1.5).padding(.top, 24)
            HStack {
                Text("BOJI CLUB  每晚出版")
                Spacer()
                Text(nickname.map { "订阅读者：\($0)" } ?? "")
            }
            .font(.system(size: 20, weight: .medium, design: .monospaced))
            .padding(.top, 12)
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 72)
        .padding(.vertical, 64)
        .frame(width: 1080, height: 1350, alignment: .topLeading)
        .background(paper)
    }

    private var divider: some View {
        Rectangle().fill(ink.opacity(0.4)).frame(width: 1).padding(.horizontal, 24)
    }

    private func column(_ title: String, value: String, unit: String, lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 22, weight: .heavy))
                .padding(.bottom, 4)
                .overlay(alignment: .bottom) { Rectangle().fill(accent).frame(height: 3).offset(y: 4) }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value)
                    .font(.system(size: 72, weight: .bold, design: .serif).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Text(unit).font(.system(size: 22, weight: .semibold))
            }
            ForEach(Array(lines.filter { !$0.isEmpty }.enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(.system(size: 22, design: .serif))
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - 3. 24 小时表盘

struct BojiDailyClockPoster: View {
    let data: BojiDailyShareData
    let nickname: String?
    let accent: Color

    private let bg = Color(red: 0.063, green: 0.071, blue: 0.086)
    private let sleepTint = Color(red: 0.30, green: 0.36, blue: 0.86)
    private let center = CGPoint(x: 540, y: 600)
    private let radius: CGFloat = 380

    var body: some View {
        ZStack(alignment: .topLeading) {
            bg
            // 刻度
            ForEach(0..<96, id: \.self) { i in
                let major = i % 4 == 0
                Rectangle()
                    .fill(Color.white.opacity(major ? 0.5 : 0.18))
                    .frame(width: major ? 3 : 1.5, height: major ? 22 : 10)
                    .offset(y: -(radius + 60))
                    .rotationEffect(.degrees(Double(i) / 96 * 360))
                    .position(center)
            }
            ForEach([0, 6, 12, 18], id: \.self) { h in
                let p = point(hour: Double(h), r: radius + 110)
                Text(String(format: "%02d", h))
                    .font(.system(size: 26, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.6))
                    .position(p)
            }
            // 底环
            Circle().stroke(Color.white.opacity(0.08), lineWidth: 46)
                .frame(width: radius * 2, height: radius * 2)
                .position(center)
            // 睡眠弧
            if let s = data.sleepStartHour, let e = data.sleepEndHour {
                arc(from: s, to: e, color: sleepTint)
            }
            // 训练弧
            if let s = data.workoutStartHour {
                arc(from: s, to: data.workoutEndHour ?? min(24, s + 1), color: accent)
            }
            // 每一餐贴在它的时刻上
            ForEach(Array(data.meals.enumerated()), id: \.offset) { _, meal in
                let p = point(hour: meal.hour, r: radius)
                Group {
                    if let photo = meal.photo {
                        Image(uiImage: photo).resizable().scaledToFill()
                    } else {
                        Color(red: 0.95, green: 0.6, blue: 0.25)
                            .overlay(Image(systemName: "fork.knife").font(.system(size: 34, weight: .semibold)).foregroundStyle(.white))
                    }
                }
                .frame(width: 104, height: 104)
                .clipShape(Circle())
                .overlay(Circle().stroke(Color.white, lineWidth: 5))
                .shadow(color: .black.opacity(0.4), radius: 10, y: 4)
                .position(p)
            }
            // 中心：今日指数
            VStack(spacing: 4) {
                Text(data.scoreText)
                    .font(.system(size: 190, weight: .semibold, design: .serif).monospacedDigit())
                    .foregroundStyle(.white)
                Text("今日指数")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.6))
            }
            .position(center)
            // 图例 + 底部
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 30) {
                    legend(sleepTint, data.sleepHours.map { String(format: "睡 %.1f h", $0) } ?? "睡 —")
                    legend(accent, data.sets > 0 ? "练 \(data.sets) 组" : "练 —")
                    legend(Color(red: 0.95, green: 0.6, blue: 0.25), data.calories > 0 ? "吃 \(Int(data.calories.rounded())) kcal" : "吃 —")
                }
                if !data.verdict.isEmpty {
                    Text(data.verdict)
                        .font(.system(size: 32, weight: .medium, design: .serif))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                }
                HStack {
                    Text(data.dateLine)
                    Spacer()
                    Text("BOJI CLUB" + (nickname.map { "  \($0)" } ?? ""))
                }
                .font(.system(size: 22, weight: .medium, design: .monospaced))
                .foregroundStyle(Color.white.opacity(0.55))
            }
            .padding(.horizontal, 80)
            .padding(.bottom, 70)
            .frame(width: 1080, height: 1350, alignment: .bottomLeading)
        }
        .frame(width: 1080, height: 1350)
    }

    private func point(hour: Double, r: CGFloat) -> CGPoint {
        let theta = hour / 24 * 2 * .pi - .pi / 2
        return CGPoint(x: center.x + r * CGFloat(cos(theta)), y: center.y + r * CGFloat(sin(theta)))
    }

    /// 跨午夜（23:40 → 07:05）的弧拆成两段画。
    @ViewBuilder
    private func arc(from start: Double, to end: Double, color: Color) -> some View {
        let s = max(0, min(24, start)) / 24
        let e = max(0, min(24, end)) / 24
        if e >= s {
            ring(s, e, color)
        } else {
            ring(s, 1, color)
            ring(0, e, color)
        }
    }

    private func ring(_ from: Double, _ to: Double, _ color: Color) -> some View {
        Circle()
            .trim(from: from, to: max(from + 0.004, to))
            .stroke(color, style: StrokeStyle(lineWidth: 46, lineCap: .round))
            .rotationEffect(.degrees(-90))
            .frame(width: radius * 2, height: radius * 2)
            .position(center)
    }

    private func legend(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 10) {
            Capsule().fill(color).frame(width: 28, height: 12)
            Text(text)
                .font(.system(size: 26, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white)
        }
    }
}

// MARK: - 4. 成绩单

struct BojiDailyReportCardPoster: View {
    let data: BojiDailyShareData
    let nickname: String?
    let accent: Color

    private let paper = Color(red: 0.985, green: 0.985, blue: 0.975)
    private let ink = Color(red: 0.13, green: 0.15, blue: 0.20)
    private let rule = Color(red: 0.72, green: 0.80, blue: 0.90)
    private let stamp = Color(red: 0.80, green: 0.16, blue: 0.18)

    private var rows: [(String, Double?, String)] {
        [
            ("训练", data.trainingRatio, data.plannedSets > 0 ? "完成 \(data.sets) / \(data.plannedSets) 组" : (data.sets > 0 ? "\(data.sets) 组" : "今天休息")),
            ("蛋白", data.proteinRatio, data.proteinTarget > 0 ? "\(Int(data.protein.rounded())) / \(Int(data.proteinTarget.rounded())) g" : "—"),
            ("热量", data.calorieRatio, data.calories > 0 ? "\(Int(data.calories.rounded())) kcal  目标 \(Int(data.calorieMin.rounded()))–\(Int(data.calorieMax.rounded()))" : "没有记录"),
            ("睡眠", data.sleepRatio, data.sleepHours.map { String(format: "%.1f 小时", $0) } ?? "没有记录")
        ]
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            paper
            // 横格线
            VStack(spacing: 0) {
                ForEach(0..<27, id: \.self) { _ in
                    Rectangle().fill(rule.opacity(0.35)).frame(height: 1)
                    Spacer(minLength: 0)
                }
            }
            .frame(width: 1080, height: 1350)
            Rectangle().fill(stamp.opacity(0.35)).frame(width: 2, height: 1350).offset(x: 120)

            VStack(alignment: .leading, spacing: 0) {
                Text("薄肌俱乐部  每日成绩单")
                    .font(.system(size: 54, weight: .heavy, design: .serif))
                HStack(spacing: 30) {
                    Text("学员：\(nickname ?? "薄肌成员")")
                    Text(data.dateLine)
                    Spacer()
                    Text(data.issueLine)
                }
                .font(.system(size: 24, weight: .medium, design: .monospaced))
                .padding(.top, 14)
                Rectangle().fill(ink).frame(height: 2.5).padding(.top, 24)

                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(alignment: .center, spacing: 0) {
                        Text(row.0)
                            .font(.system(size: 38, weight: .bold))
                            .frame(width: 170, alignment: .leading)
                        Text(BojiDailyShareData.grade(row.1))
                            .font(.system(size: 104, weight: .bold, design: .serif))
                            .foregroundStyle(row.1 == nil ? ink.opacity(0.3) : ((row.1 ?? 0) >= 0.85 ? stamp : ink))
                            .frame(width: 210, alignment: .leading)
                        Text(row.2)
                            .font(.system(size: 28, design: .serif))
                            .foregroundStyle(ink.opacity(0.75))
                            .lineLimit(2)
                            .minimumScaleFactor(0.7)
                        Spacer(minLength: 0)
                    }
                    .frame(height: 150)
                    Rectangle().fill(ink.opacity(0.25)).frame(height: 1)
                }

                Text("班主任评语")
                    .font(.system(size: 26, weight: .bold))
                    .padding(.top, 40)
                Text(data.verdict.isEmpty ? "继续保持，明天见。" : data.verdict)
                    .font(BojiEditorialFont.journalHand(size: 44))
                    .foregroundStyle(Color(red: 0.12, green: 0.24, blue: 0.62))
                    .lineSpacing(10)
                    .lineLimit(3)
                    .padding(.top, 14)
                Spacer(minLength: 0)
            }
            .foregroundStyle(ink)
            .padding(.leading, 160)
            .padding(.trailing, 72)
            .padding(.top, 84)
            .frame(width: 1080, height: 1350, alignment: .topLeading)

            // 印章
            ZStack {
                Circle().stroke(stamp, lineWidth: 8)
                Circle().stroke(stamp, lineWidth: 2).padding(16)
                VStack(spacing: 4) {
                    Text("BOJI CLUB").font(.system(size: 30, weight: .black))
                    Text("今日指数 \(data.scoreText)").font(.system(size: 26, weight: .bold))
                    Text("认证").font(.system(size: 24, weight: .bold))
                }
                .foregroundStyle(stamp)
            }
            .frame(width: 250, height: 250)
            .rotationEffect(.degrees(-14))
            .opacity(0.88)
            .position(x: 850, y: 1170)
        }
        .frame(width: 1080, height: 1350)
    }
}

// MARK: - 5. 三个大数字

struct BojiDailyNumbersPoster: View {
    let data: BojiDailyShareData
    let nickname: String?
    let accent: Color

    private let bg = Color(red: 0.965, green: 0.965, blue: 0.957)
    private let ink = Color(red: 0.10, green: 0.11, blue: 0.13)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(data.dateLine)
                Spacer()
                Text("今日指数 \(data.scoreText)")
            }
            .font(.system(size: 26, weight: .semibold, design: .monospaced))
            .foregroundStyle(ink.opacity(0.6))
            Spacer(minLength: 20)
            number("练", value: data.sets > 0 ? "\(data.sets)" : "—", unit: "组", ratio: data.trainingRatio)
            Spacer(minLength: 20)
            number("吃", value: data.calories > 0 ? Int(data.calories.rounded()).formatted(.number.grouping(.automatic)) : "—", unit: "kcal", ratio: data.calorieRatio)
            Spacer(minLength: 20)
            number("睡", value: data.sleepHours.map { String(format: "%.1f", $0) } ?? "—", unit: "h", ratio: data.sleepRatio)
            Spacer(minLength: 30)
            if !data.verdict.isEmpty {
                Text(data.verdict)
                    .font(.system(size: 34, weight: .medium, design: .serif))
                    .foregroundStyle(ink)
                    .lineLimit(2)
            }
            HStack(spacing: 14) {
                BojiBrandMark(size: 44)
                Text("BOJI CLUB" + (nickname.map { "  \($0)" } ?? ""))
                    .font(.system(size: 22, weight: .semibold, design: .monospaced))
                    .tracking(2)
                    .foregroundStyle(ink.opacity(0.6))
            }
            .padding(.top, 26)
        }
        .padding(.horizontal, 80)
        .padding(.vertical, 76)
        .frame(width: 1080, height: 1350, alignment: .topLeading)
        .background(bg)
        .environment(\.colorScheme, .light)
    }

    private func number(_ label: String, value: String, unit: String, ratio: Double?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 18) {
                Text(label)
                    .font(.system(size: 44, weight: .bold))
                    .foregroundStyle(ink.opacity(0.45))
                Text(value)
                    .font(.system(size: 210, weight: .semibold, design: .serif).monospacedDigit())
                    .foregroundStyle(ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Text(unit)
                    .font(.system(size: 40, weight: .semibold))
                    .foregroundStyle(ink.opacity(0.5))
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(ink.opacity(0.08))
                    Capsule().fill(accent).frame(width: geo.size.width * CGFloat(ratio ?? 0))
                }
            }
            .frame(height: 6)
            Text(ratio.map { "达标 \(Int(($0 * 100).rounded()))%" } ?? "没有数据")
                .font(.system(size: 22, weight: .medium, design: .monospaced))
                .foregroundStyle(ink.opacity(0.5))
        }
    }
}

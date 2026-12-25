import SwiftUI
import Charts
import UIKit

// MARK: - Interactive Paragraph Segmentation & Line-Focus Reading

enum BojiReportTextFormatter {
    /// Splits markdown/prose into readable, selectable segments (paragraphs, bullet points, or long sentences).
    static func segments(from raw: String) -> [String] {
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return [] }

        var result: [String] = []
        let lines = normalized.components(separatedBy: .newlines)
        var buffer = ""

        func flushBuffer() {
            let trimmed = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
            buffer = ""
            guard !trimmed.isEmpty else { return }
            result.append(contentsOf: splitLongParagraph(trimmed))
        }

        for line in lines {
            let clean = cleanMarkdownLine(line)
            if clean.isEmpty {
                flushBuffer()
            } else if isListOrHeading(line) {
                flushBuffer()
                result.append(contentsOf: splitLongParagraph(clean))
            } else if buffer.isEmpty {
                buffer = clean
            } else {
                buffer += " " + clean
            }
        }
        flushBuffer()
        return result
    }

    private static func isListOrHeading(_ rawLine: String) -> Bool {
        let t = rawLine.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("- ") || t.hasPrefix("• ") || t.hasPrefix("* ") || t.hasPrefix("#") { return true }
        if let first = t.first, first.isNumber, t.dropFirst().hasPrefix(".") || t.dropFirst().hasPrefix("、") {
            return true
        }
        return false
    }

    private static func cleanMarkdownLine(_ line: String) -> String {
        var s = line.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasPrefix("#") {
            s = String(s.dropFirst()).trimmingCharacters(in: .whitespaces)
        }
        s = s.replacingOccurrences(of: "**", with: "")
        s = s.replacingOccurrences(of: "__", with: "")
        return s
    }

    /// Splits dense blocks (>56 chars) at Chinese/English sentence punctuation for effortless line-by-line focus.
    private static func splitLongParagraph(_ paragraph: String) -> [String] {
        guard paragraph.count > 56 else { return [paragraph] }
        var chunks: [String] = []
        var current = ""
        for ch in paragraph {
            current.append(ch)
            if "。；！？\n".contains(ch), current.count >= 20 {
                let piece = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !piece.isEmpty { chunks.append(piece) }
                current = ""
            }
        }
        let tail = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty {
            if let last = chunks.last, tail.count < 16 {
                chunks[chunks.count - 1] = last + tail
            } else {
                chunks.append(tail)
            }
        }
        return chunks.isEmpty ? [paragraph] : chunks
    }
}

struct BojiReportSectionTab: Identifiable, Equatable {
    let id: String
    let title: String
    let symbol: String
}

/// Sticky horizontal section selector pill bar ("选到哪一段，看哪一行").
struct BojiReportSectionNavBar: View {
    let tabs: [BojiReportSectionTab]
    @Binding var selection: String
    @Environment(\.bojiTheme) private var theme

    private var activeTint: Color {
        theme.kind == .minimalLab ? BojiColor.aiViolet : theme.accent
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(tabs) { tab in
                    let isSelected = selection == tab.id
                    Button {
                        withAnimation(.snappy(duration: 0.24)) {
                            selection = tab.id
                        }
                        BojiHaptics.selection()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: tab.symbol)
                                .font(.caption.weight(.semibold))
                            Text(tab.title)
                                .font(.subheadline.weight(isSelected ? .semibold : .medium))
                        }
                        .padding(.horizontal, 13)
                        .padding(.vertical, 8)
                        .foregroundStyle(isSelected ? theme.onAccent : BojiColor.textPrimary)
                        .background(
                            isSelected ? activeTint : BojiColor.cardSurface.opacity(0.82),
                            in: Capsule()
                        )
                        .overlay {
                            Capsule()
                                .stroke(isSelected ? activeTint.opacity(0.6) : BojiColor.outline, lineWidth: 0.8)
                        }
                    }
                    .buttonStyle(.bojiTap)
                    .accessibilityIdentifier("report.tab.\(tab.id)")
                }
            }
            .padding(.horizontal, 2)
            .padding(.vertical, 4)
        }
    }
}

/// Interactive reading section: breaks text into tappable paragraphs/lines with focus highlight, copy, and poster export.
struct BojiInteractiveReportSection: View {
    let sectionID: String
    let title: String
    let symbol: String
    var tint: Color? = nil
    let text: String
    var baseSize: CGFloat = 17
    @Binding var focusedLineID: String?
    var onShareSegment: ((String, String) -> Void)? = nil

    @Environment(\.bojiTheme) private var theme
    @State private var copiedID: String?

    private var segments: [String] { BojiReportTextFormatter.segments(from: text) }
    private var accentColor: Color { tint ?? (theme.kind == .minimalLab ? BojiColor.aiViolet : theme.accent) }

    var body: some View {
        if !segments.isEmpty {
            BojiGlassCard(radius: 22, padding: 16) {
                HStack(spacing: 8) {
                    Image(systemName: symbol)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(accentColor)
                        .frame(width: 28, height: 28)
                        .background(accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    Text(title)
                        .bojiFont(.cardTitle)
                        .foregroundStyle(BojiColor.textPrimary)
                    Spacer()
                    Text("点按段落聚焦")
                        .font(.caption2)
                        .foregroundStyle(BojiColor.textTertiary)
                }

                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                        let rowID = "\(sectionID)#\(index)"
                        let isFocused = focusedLineID == rowID
                        let hasAnyFocus = focusedLineID != nil && focusedLineID?.hasPrefix(sectionID + "#") == true

                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .top, spacing: 10) {
                                RoundedRectangle(cornerRadius: 2, style: .continuous)
                                    .fill(isFocused ? accentColor : BojiColor.outline.opacity(0.65))
                                    .frame(width: isFocused ? 4 : 2.5)
                                    .padding(.vertical, 3)

                                Text(segment)
                                    .font(.system(size: baseSize, weight: isFocused ? .medium : .regular))
                                    .lineSpacing(baseSize * 0.36)
                                    .foregroundStyle(BojiColor.textPrimary)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }

                            if isFocused {
                                HStack(spacing: 10) {
                                    Text("第 \(index + 1) / \(segments.count) 段")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(BojiColor.textTertiary)
                                    Spacer()
                                    Button {
                                        UIPasteboard.general.string = "\(title)：\(segment)"
                                        copiedID = rowID
                                        BojiHaptics.selection()
                                        Task {
                                            try? await Task.sleep(for: .seconds(1.5))
                                            if copiedID == rowID { copiedID = nil }
                                        }
                                    } label: {
                                        Label(copiedID == rowID ? "已复制" : "复制本段",
                                              systemImage: copiedID == rowID ? "checkmark" : "doc.on.doc")
                                            .font(.caption.weight(.medium))
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 5)
                                            .background(BojiColor.subtleSurface, in: Capsule())
                                            .foregroundStyle(BojiColor.textPrimary)
                                    }
                                    .buttonStyle(.bojiTap)

                                    if let onShareSegment {
                                        Button {
                                            BojiHaptics.selection()
                                            onShareSegment(title, segment)
                                        } label: {
                                            Label("海报卡片", systemImage: "square.and.arrow.up")
                                                .font(.caption.weight(.semibold))
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 5)
                                                .background(accentColor.opacity(0.16), in: Capsule())
                                                .foregroundStyle(accentColor)
                                        }
                                        .buttonStyle(.bojiTap)
                                    }
                                }
                                .transition(.opacity.combined(with: .move(edge: .top)))
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 9)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(isFocused ? accentColor.opacity(0.09) : BojiColor.subtleSurface.opacity(0.55))
                        )
                        .overlay {
                            if isFocused {
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .stroke(accentColor.opacity(0.35), lineWidth: 1)
                            }
                        }
                        .opacity(hasAnyFocus && !isFocused ? 0.56 : 1.0)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            withAnimation(.snappy(duration: 0.22)) {
                                focusedLineID = (focusedLineID == rowID) ? nil : rowID
                            }
                            BojiHaptics.selection()
                        }
                        .accessibilityIdentifier("report.line.\(sectionID).\(index)")
                    }
                }
            }
        }
    }
}

// MARK: - Hero Banner & Shared Visual Cards

struct BojiReportHeroCard: View {
    let badgeText: String
    let title: String
    let subtitle: String
    var lottieAsset: BojiLottieAsset = .aiOrbit
    var feedback: TrainingFeedback? = nil
    var metricTitle: String? = nil
    var metricValue: Double? = nil
    var metricUnit: String = ""
    var metricPrecision: Int = 0

    @Environment(\.bojiTheme) private var theme

    private var accentColor: Color {
        theme.kind == .minimalLab ? BojiColor.aiViolet : theme.accent
    }

    var body: some View {
        BojiGlassCard(radius: 26, padding: 18) {
            ZStack(alignment: .topTrailing) {
                LinearGradient(
                    colors: [theme.stageTop.opacity(0.35), Color.clear],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .padding(-18)

                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .center, spacing: 10) {
                        BojiMascotMiniView(kind: theme.kind, size: 42)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(badgeText)
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(accentColor.opacity(0.14), in: Capsule())
                                    .foregroundStyle(accentColor)
                                if let feedback {
                                    TrainingFeedbackBadge(feedback: feedback)
                                }
                            }
                            Text(title)
                                .bojiFont(.pageTitle)
                                .foregroundStyle(BojiColor.textPrimary)
                        }
                        Spacer()
                        BojiLottieBadge(asset: lottieAsset, size: 34, loop: lottieAsset == .aiOrbit)
                    }

                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(BojiColor.textSecondary)
                        .lineSpacing(3)

                    if let metricTitle, let metricValue {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(metricTitle)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(BojiColor.textTertiary)
                            Spacer()
                            RollingNumericCounter(targetValue: metricValue, unit: metricUnit, precision: metricPrecision)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(BojiColor.subtleSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                }
            }
        }
    }
}

struct BojiWatchSummaryBanner: View {
    let matched: DeviceWorkout?
    let standalone: [DeviceWorkout]

    var body: some View {
        if matched != nil || !standalone.isEmpty {
            BojiGlassCard(radius: 20, padding: 14) {
                HStack(spacing: 8) {
                    Image(systemName: "applewatch")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(DataPalette134.blue)
                    Text("手表与健康数据已纳入分析")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                    Spacer()
                }
                if let matched {
                    Text("匹配力量：\(matched.name)  \(Int(matched.minutes.rounded())) 分钟\(matched.averageHeartRate.map { "  均心率 \(Int($0)) bpm" } ?? "")\(matched.calories.map { "  \(Int($0.rounded())) kcal" } ?? "")")
                        .font(.caption)
                        .foregroundStyle(BojiColor.textSecondary)
                }
                ForEach(standalone) { w in
                    Text("独立运动：\(w.name)  \(Int(w.minutes.rounded())) 分钟\(w.calories.map { "  \(Int($0.rounded())) kcal" } ?? "")")
                        .font(.caption)
                        .foregroundStyle(BojiColor.textSecondary)
                }
            }
        }
    }
}

// MARK: - Daily Visual Dashboard (Charts + Bento KPIs + Meal Photos + Sleep Stages)

struct BojiDailyReportVisualDashboard: View {
    let date: Date
    let log: DayLog
    let effectiveHealth: HealthDay?
    let nutritionTarget: NutritionTarget
    var sectionFilter: String = "all"
    /// 日报 v3 用自己的抠图餐食画廊，这里不再重复显示原图条。
    var showsMealPhotos = true

    @EnvironmentObject private var store: AppStore
    @Environment(\.bojiTheme) private var theme
    @State private var expandedMealPhoto: MealPhotoItem?

    private struct MealPhotoItem: Identifiable {
        let id: UUID
        let title: String
        let category: String
        let calories: Int
        let data: Data
    }

    private var dateRange: BojiTimeScope.DateRange {
        BojiTimeScope.day.resolve(anchor: date, customStart: date, customEnd: date)
    }

    private var trainingSummary: BojiTrainingPeriodSummary {
        BojiTrainingPeriodSummary.compute(state: store.state, range: dateRange)
    }

    private var dietCategories: [BojiDietPeriodSummary.MealCategoryCount] {
        BojiDietPeriodSummary.mealCategoryBreakdown(state: store.state, range: dateRange)
    }

    private var mealPhotos: [MealPhotoItem] {
        log.meals.compactMap { meal in
            guard let data = store.photoData(for: meal) else { return nil }
            return MealPhotoItem(
                id: meal.id,
                title: meal.name.isEmpty ? "餐饮记录" : meal.name,
                category: meal.category.isEmpty ? "正餐" : meal.category,
                calories: Int(meal.calories.rounded()),
                data: data
            )
        }
    }

    private var accentColor: Color {
        theme.kind == .minimalLab ? DataPalette134.blue : theme.accent
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if sectionFilter == "all" || sectionFilter == "overview" {
                dailyBentoGrid
            }
            if (sectionFilter == "all" || sectionFilter == "training"), !trainingSummary.muscles.isEmpty {
                muscleDistributionCard(muscles: trainingSummary.muscles, exercises: trainingSummary.exercises)
            }
            if (sectionFilter == "all" || sectionFilter == "nutrition"), (!log.meals.isEmpty || log.calories > 0) {
                dailyNutritionVisualCard
                if showsMealPhotos, !mealPhotos.isEmpty {
                    dailyMealPhotoStrip
                }
            }
            if (sectionFilter == "all" || sectionFilter == "recovery"), hasRecoveryMetrics {
                recoveryAndSleepCard
            }
        }
        .sheet(item: $expandedMealPhoto) { item in
            NavigationStack {
                ZStack {
                    Color.black.ignoresSafeArea()
                    ClubPhotoPreview(data: item.data, pixels: 1400)
                        .padding()
                }
                .navigationTitle("\(item.category) \(item.title)")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("关闭") { expandedMealPhoto = nil } }
                }
            }
        }
    }

    private var dailyBentoGrid: some View {
        let calRatio = nutritionTarget.targetCaloriesMid > 0
            ? Int((log.calories / nutritionTarget.targetCaloriesMid * 100).rounded())
            : 0
        return LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            BojiGlassCard(radius: 18, padding: 13) {
                HStack {
                    Text("完成训练组").font(.caption).foregroundStyle(BojiColor.textSecondary)
                    Spacer()
                    Image(systemName: "checkmark.seal.fill").font(.caption).foregroundStyle(accentColor)
                }
                RollingNumericCounter(targetValue: Double(trainingSummary.completedSets), unit: "组")
                Text(trainingSummary.plannedSets > 0 ? "计划完成率 \(Int((trainingSummary.completionRate * 100).rounded()))%" : "自由登记训练")
                    .font(.caption2).foregroundStyle(BojiColor.textTertiary)
                // 组类型也进日报：选过热身 / 力竭 / 递减就在这里看得到分布。
                let specialSets = trainingSummary.warmupSets + trainingSummary.failureSets + trainingSummary.dropSets
                if specialSets > 0 {
                    HStack(spacing: 6) {
                        if trainingSummary.warmupSets > 0 {
                            Text("\(TrainingSetKind.warmup.letter) 热身 \(trainingSummary.warmupSets)")
                                .foregroundStyle(TrainingSetKind.warmup.tint)
                        }
                        if trainingSummary.failureSets > 0 {
                            Text("\(TrainingSetKind.failure.letter) 力竭 \(trainingSummary.failureSets)")
                                .foregroundStyle(TrainingSetKind.failure.tint)
                        }
                        if trainingSummary.dropSets > 0 {
                            Text("\(TrainingSetKind.dropSet.letter) 递减 \(trainingSummary.dropSets)")
                                .foregroundStyle(TrainingSetKind.dropSet.tint)
                        }
                    }
                    .font(.caption2.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                }
            }

            BojiGlassCard(radius: 18, padding: 13) {
                HStack {
                    Text(trainingSummary.totalVolumeKG > 0 ? "当日总容量" : "运动时长").font(.caption).foregroundStyle(BojiColor.textSecondary)
                    Spacer()
                    Image(systemName: "flame.fill").font(.caption).foregroundStyle(BojiColor.aiGold)
                }
                if trainingSummary.totalVolumeKG > 0 {
                    RollingNumericCounter(targetValue: trainingSummary.totalVolumeKG, unit: "kg")
                    Text("覆盖 \(trainingSummary.muscles.count) 个肌群，共 \(trainingSummary.totalDurationMinutes) 分钟")
                        .font(.caption2).foregroundStyle(BojiColor.textTertiary)
                } else {
                    RollingNumericCounter(targetValue: Double(trainingSummary.totalDurationMinutes), unit: "分钟")
                    Text("已完成运动时长统计")
                        .font(.caption2).foregroundStyle(BojiColor.textTertiary)
                }
            }

            BojiGlassCard(radius: 18, padding: 13) {
                HStack {
                    Text("饮食热量").font(.caption).foregroundStyle(BojiColor.textSecondary)
                    Spacer()
                    Image(systemName: "fork.knife").font(.caption).foregroundStyle(theme.nutrition)
                }
                RollingNumericCounter(targetValue: log.calories, unit: "kcal")
                Text(nutritionTarget.targetCaloriesMid > 0 ? "目标 \(Int(nutritionTarget.targetCaloriesMid)) kcal（\(calRatio)%）" : "已记录 \(log.meals.count) 餐")
                    .font(.caption2).foregroundStyle(BojiColor.textTertiary)
            }

            BojiGlassCard(radius: 18, padding: 13) {
                HStack {
                    Text("恢复与体重").font(.caption).foregroundStyle(BojiColor.textSecondary)
                    Spacer()
                    Image(systemName: "heart.text.square.fill").font(.caption).foregroundStyle(BojiColor.aiViolet)
                }
                if let sleep = effectiveHealth?.sleep?.value ?? effectiveHealth?.nightSleep?.value {
                    RollingNumericCounter(targetValue: sleep, unit: "小时", precision: 1)
                    Text(log.weighIn?.measuredKilograms.map { "当日体重 \($0.formatted(.number.precision(.fractionLength(1)))) kg" } ?? "Apple 健康睡眠")
                        .font(.caption2).foregroundStyle(BojiColor.textTertiary)
                } else if let kg = log.weighIn?.measuredKilograms {
                    RollingNumericCounter(targetValue: kg, unit: "kg", precision: 1)
                    Text("当日晨重/实测")
                        .font(.caption2).foregroundStyle(BojiColor.textTertiary)
                } else {
                    RollingNumericCounter(targetValue: effectiveHealth?.steps?.value ?? 0, unit: "步")
                    Text("当日步数活动")
                        .font(.caption2).foregroundStyle(BojiColor.textTertiary)
                }
            }
        }
    }

    private func muscleDistributionCard(muscles: [BojiTrainingPeriodSummary.MuscleSlice], exercises: [BojiTrainingPeriodSummary.ExercisePerformance]) -> some View {
        let topMuscles = Array(muscles.prefix(6))
        let useSets = topMuscles.allSatisfy { $0.volumeKG <= 0 }
        return BojiGlassCard(radius: 22, padding: 16) {
            HStack {
                Label("训练负荷分布", systemImage: "chart.bar.xaxis")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                Spacer()
                Text(useSets ? "按完成组数" : "按肌群容量 (kg)")
                    .font(.caption2)
                    .foregroundStyle(BojiColor.textTertiary)
            }

            Chart(topMuscles) { slice in
                let val = useSets ? Double(slice.sets) : slice.volumeKG
                BarMark(
                    x: .value("数值", val),
                    y: .value("肌群", slice.muscle)
                )
                .foregroundStyle(DataPalette134.color(slice.muscle).gradient)
                .cornerRadius(6)
                .annotation(position: .trailing, alignment: .center) {
                    Text(useSets ? "\(slice.sets) 组" : "\(Int(slice.volumeKG.rounded())) kg")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(BojiColor.textSecondary)
                }
            }
            .chartLegend(.hidden)
            .chartXAxis(.hidden)
            .frame(height: CGFloat(max(96, topMuscles.count * 36)))

            if !exercises.isEmpty {
                Divider().overlay(BojiColor.divider)
                HStack(spacing: 8) {
                    ForEach(Array(exercises.prefix(3))) { ex in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 4) {
                                Text(ex.name)
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                                if ex.isAllTimePR {
                                    Text("PR")
                                        .font(.caption2.weight(.bold))
                                        .padding(.horizontal, 4)
                                        .padding(.vertical, 1)
                                        .background(BojiColor.aiGold.opacity(0.22), in: Capsule())
                                        .foregroundStyle(BojiColor.aiGold)
                                }
                            }
                            Text("\(ex.sets) 组  \(ex.bestWeight > 0 ? "\(ex.bestWeight.formatted(.number.precision(.fractionLength(0...1)))) kg" : "\(ex.reps) 次")")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(BojiColor.textTertiary)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(BojiColor.subtleSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
            }
        }
    }

    private var dailyNutritionVisualCard: some View {
        let calRatio = nutritionTarget.targetCaloriesMid > 0 ? log.calories / nutritionTarget.targetCaloriesMid : nil
        return BojiGlassCard(radius: 22, padding: 16) {
            HStack {
                Label("三大营养素供能与餐别构成", systemImage: "chart.pie.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                Spacer()
                Text("可点按色块看占比")
                    .font(.caption2)
                    .foregroundStyle(BojiColor.textTertiary)
            }

            HStack(spacing: 16) {
                BojiMacroDonut(
                    protein: log.protein,
                    carbs: log.carbs,
                    fat: log.fat,
                    calorieProgress: calRatio,
                    centerTitle: "总摄入",
                    centerValue: "\(Int(log.calories.rounded()))",
                    size: 132
                )

                VStack(alignment: .leading, spacing: 9) {
                    macroBarRow("蛋白质", grams: log.protein, target: nutritionTarget.targetProteinGrams, tint: DataPalette134.protein)
                    macroBarRow("碳水", grams: log.carbs, target: nutritionTarget.customCarbsGrams ?? max(120, (nutritionTarget.targetCaloriesMid - nutritionTarget.targetProteinGrams * 4 - nutritionTarget.targetFatGrams * 9) / 4), tint: DataPalette134.carbs)
                    macroBarRow("脂肪", grams: log.fat, target: nutritionTarget.targetFatGrams, tint: DataPalette134.fat)
                }
                .frame(maxWidth: .infinity)
            }

            if !dietCategories.isEmpty {
                Divider().overlay(BojiColor.divider)
                Text("各餐热量分布")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(BojiColor.textSecondary)
                Chart(dietCategories) { cat in
                    BarMark(
                        x: .value("热量", cat.calories),
                        y: .value("餐别", cat.category)
                    )
                    .foregroundStyle(theme.nutrition.gradient)
                    .cornerRadius(5)
                    .annotation(position: .trailing) {
                        Text("\(Int(cat.calories.rounded())) kcal")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                }
                .chartLegend(.hidden)
                .chartXAxis(.hidden)
                .frame(height: CGFloat(max(68, dietCategories.count * 32)))
            }
        }
    }

    private func macroBarRow(_ title: String, grams: Double, target: Double, tint: Color) -> some View {
        let safeTarget = max(1, target)
        let ratio = min(1.0, max(0, grams / safeTarget))
        return VStack(alignment: .leading, spacing: 3) {
            HStack {
                Circle().fill(tint).frame(width: 7, height: 7)
                Text(title).font(.caption).foregroundStyle(BojiColor.textSecondary)
                Spacer()
                Text("\(Int(grams.rounded())) / \(Int(safeTarget.rounded()))g")
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(BojiColor.textPrimary)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(BojiColor.subtleSurface)
                    Capsule().fill(tint.gradient).frame(width: geo.size.width * ratio)
                }
            }
            .frame(height: 6)
        }
    }

    private var dailyMealPhotoStrip: some View {
        BojiGlassCard(radius: 22, padding: 16) {
            HStack {
                Label("今日饮食实拍留影", systemImage: "photo.on.rectangle.angled")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                Spacer()
                Text("\(mealPhotos.count) 张照片（轻点放大）")
                    .font(.caption2)
                    .foregroundStyle(BojiColor.textTertiary)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(mealPhotos) { item in
                        Button {
                            expandedMealPhoto = item
                        } label: {
                            ZStack(alignment: .bottomLeading) {
                                ClubPhotoPreview(data: item.data, pixels: 480)
                                    .frame(width: 138, height: 138)
                                    .clipped()
                                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                LinearGradient(
                                    colors: [.clear, .black.opacity(0.68)],
                                    startPoint: .center,
                                    endPoint: .bottom
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.category)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.white.opacity(0.85))
                                    Text("\(item.title)  \(item.calories) kcal")
                                        .font(.caption2)
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                }
                                .padding(8)
                            }
                            .frame(width: 138, height: 138)
                        }
                        .buttonStyle(.bojiTap)
                    }
                }
            }
        }
    }

    private var hasRecoveryMetrics: Bool {
        let h = effectiveHealth
        return h?.sleep != nil || h?.nightSleep != nil || h?.sleepDeepMinutes != nil ||
            h?.restingHeartRate != nil || h?.hrvSDNN != nil || h?.steps != nil ||
            log.weighIn?.measuredKilograms != nil
    }

    private var recoveryAndSleepCard: some View {
        let h = effectiveHealth
        let deep = h?.sleepDeepMinutes ?? 0
        let core = h?.sleepCoreMinutes ?? 0
        let rem = h?.sleepREMMinutes ?? 0
        let totalStages = deep + core + rem

        return BojiGlassCard(radius: 22, padding: 16) {
            HStack {
                Label("睡眠结构与恢复指标", systemImage: "bed.double.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                Spacer()
                if let total = h?.sleep?.value ?? h?.nightSleep?.value {
                    Text("共 \(total.formatted(.number.precision(.fractionLength(1)))) 小时")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(BojiColor.aiViolet)
                }
            }

            if totalStages > 1 {
                VStack(alignment: .leading, spacing: 8) {
                    GeometryReader { geo in
                        HStack(spacing: 3) {
                            if deep > 0 {
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(Color.indigo)
                                    .frame(width: max(8, geo.size.width * (deep / totalStages)))
                            }
                            if core > 0 {
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(DataPalette134.blue)
                                    .frame(width: max(8, geo.size.width * (core / totalStages)))
                            }
                            if rem > 0 {
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(BojiColor.emeraldAccent)
                                    .frame(width: max(8, geo.size.width * (rem / totalStages)))
                            }
                        }
                    }
                    .frame(height: 12)

                    HStack(spacing: 14) {
                        stagePill("深睡", minutes: deep, color: .indigo)
                        stagePill("核心", minutes: core, color: DataPalette134.blue)
                        stagePill("REM", minutes: rem, color: BojiColor.emeraldAccent)
                    }
                }
            }

            HStack(spacing: 10) {
                if let rhr = h?.restingHeartRate?.value {
                    metricChip("静息心率", value: "\(Int(rhr.rounded())) bpm", tint: .red.opacity(0.8))
                }
                if let hrv = h?.hrvSDNN?.value {
                    metricChip("HRV", value: "\(Int(hrv.rounded())) ms", tint: BojiColor.aiViolet)
                }
                if let steps = h?.steps?.value {
                    metricChip("步数", value: "\(Int(steps.rounded())) 步", tint: theme.nutrition)
                }
                if let kg = log.weighIn?.measuredKilograms {
                    metricChip("体重", value: "\(kg.formatted(.number.precision(.fractionLength(1)))) kg", tint: accentColor)
                }
            }
        }
    }

    private func stagePill(_ name: String, minutes: Double, color: Color) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text("\(name) \(Int(minutes.rounded()))分")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(BojiColor.textSecondary)
        }
    }

    private func metricChip(_ label: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption2).foregroundStyle(BojiColor.textTertiary)
            Text(value).font(.caption.monospacedDigit().weight(.semibold)).foregroundStyle(tint)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BojiColor.subtleSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

// MARK: - Weekly Visual Dashboard (7-Day Heatmap, Bars, Trend Line & Body Photo Gallery)

struct BojiWeeklyReportVisualDashboard: View {
    let review: WeeklyReview
    let previousReview: WeeklyReview?
    let healthDays: [String: HealthDay]
    var sectionFilter: String = "all"

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var weekly: WeeklyReviewService
    @Environment(\.bojiTheme) private var theme
    @State private var zoomedPhoto: ZoomPhoto?

    private struct ZoomPhoto: Identifiable {
        let id = UUID()
        let title: String
        let data: Data
    }

    private var weekRange: BojiTimeScope.DateRange {
        let endDate = ClubDates.date(fromKey: review.date) ?? Date()
        let cal = ClubDates.calendar
        let startKey = review.cycle?.start
        let startDate = startKey.flatMap(ClubDates.date(fromKey:))
            ?? cal.date(byAdding: .day, value: -6, to: endDate)
            ?? endDate
        var dates: [Date] = []
        var cur = cal.startOfDay(for: startDate)
        let end = cal.startOfDay(for: endDate)
        while cur <= end && dates.count < 14 {
            dates.append(cur)
            guard let next = cal.date(byAdding: .day, value: 1, to: cur) else { break }
            cur = next
        }
        if dates.isEmpty { dates = [end] }
        return BojiTimeScope.DateRange(
            start: dates.first ?? end,
            end: dates.last ?? end,
            keys: dates.map(ClubDates.key),
            dates: dates,
            label: review.cycle?.label ?? "截至 \(review.date) 的七天"
        )
    }

    private var trendRange30Days: BojiTimeScope.DateRange {
        let end = ClubDates.date(fromKey: review.date) ?? Date()
        let start = ClubDates.calendar.date(byAdding: .day, value: -29, to: end) ?? end
        return BojiTimeScope.custom.resolve(anchor: end, customStart: start, customEnd: end)
    }

    private var trainingSummary: BojiTrainingPeriodSummary {
        BojiTrainingPeriodSummary.compute(state: store.state, range: weekRange)
    }

    private var dietSummary: BojiDietPeriodSummary {
        BojiDietPeriodSummary.compute(state: store.state, range: weekRange)
    }

    private var body30Summary: BojiBodyPeriodSummary {
        BojiBodyPeriodSummary.compute(state: store.state, healthDays: healthDays, range: trendRange30Days)
    }

    private var accentColor: Color {
        theme.kind == .minimalLab ? DataPalette134.blue : theme.accent
    }

    private var trainingSeries: [BojiBarTrendChart.Bar] {
        let metric: BojiTrainingPeriodSummary.TrendMetric = trainingSummary.totalVolumeKG > 0 ? .volume : .sets
        let points = BojiTrainingPeriodSummary.series(state: store.state, scope: .week, range: weekRange, metric: metric)
        return points.map { BojiBarTrendChart.Bar(date: $0.date, value: $0.value > 0 ? $0.value : nil) }
    }

    private var calorieSeries: [BojiBarTrendChart.Bar] {
        let points = BojiDietPeriodSummary.metricSeries(state: store.state, scope: .week, range: weekRange, metric: .calories)
        return points.map { BojiBarTrendChart.Bar(date: $0.date, value: $0.value > 0 ? $0.value : nil) }
    }

    private var heatCells: [BojiVolumeHeatStrip.Cell] {
        zip(weekRange.dates, weekRange.keys).map { date, key in
            let dayRange = BojiTimeScope.day.resolve(anchor: date, customStart: date, customEnd: date)
            let sum = BojiTrainingPeriodSummary.compute(state: store.state, range: dayRange)
            let metric = sum.totalVolumeKG > 0 ? sum.totalVolumeKG : Double(sum.completedSets)
            let dayText = ClubDates.label(date, format: "EEE")
            return BojiVolumeHeatStrip.Cell(date: date, value: metric, label: "\(dayText) \(sum.completedSets)组")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if sectionFilter == "all" || sectionFilter == "overview" {
                weeklyBentoGrid
                weeklyHeatmapCard
            }
            if sectionFilter == "all" || sectionFilter == "training" {
                weeklyTrainingChartsCard
            }
            if (sectionFilter == "all" || sectionFilter == "nutrition"), dietSummary.recordedDays > 0 {
                weeklyNutritionCard
            }
            if sectionFilter == "all" || sectionFilter == "body" {
                weeklyBodyAndSurveyCard
                if !review.photos.isEmpty || !(previousReview?.photos.isEmpty ?? true) {
                    weeklyPhotoComparisonCard
                }
            }
            if (sectionFilter == "all" || sectionFilter == "plan"), let sessions = review.result?.sessions, !sessions.isEmpty {
                weeklyNextPlanPreview(sessions: sessions)
            }
        }
        .sheet(item: $zoomedPhoto) { item in
            NavigationStack {
                ZStack {
                    Color.black.ignoresSafeArea()
                    ClubPhotoPreview(data: item.data, pixels: 1600)
                        .padding()
                }
                .navigationTitle(item.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("关闭") { zoomedPhoto = nil } }
                }
            }
        }
    }

    private var weeklyBentoGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            BojiGlassCard(radius: 18, padding: 13) {
                HStack {
                    Text("训练打卡").font(.caption).foregroundStyle(BojiColor.textSecondary)
                    Spacer()
                    Image(systemName: "flame.fill").font(.caption).foregroundStyle(accentColor)
                }
                RollingNumericCounter(targetValue: Double(trainingSummary.trainingDays), unit: "天")
                Text("共 \(trainingSummary.completedSets) 组，完成率 \(Int((trainingSummary.completionRate * 100).rounded()))%")
                    .font(.caption2).foregroundStyle(BojiColor.textTertiary)
            }

            BojiGlassCard(radius: 18, padding: 13) {
                HStack {
                    Text("周训练容量").font(.caption).foregroundStyle(BojiColor.textSecondary)
                    Spacer()
                    Image(systemName: "scalemass.fill").font(.caption).foregroundStyle(BojiColor.aiGold)
                }
                if trainingSummary.totalVolumeKG > 0 {
                    RollingNumericCounter(targetValue: trainingSummary.totalVolumeKG, unit: "kg")
                } else {
                    RollingNumericCounter(targetValue: Double(trainingSummary.totalDurationMinutes), unit: "分钟")
                }
                Text("突破 PR \(trainingSummary.prCount) 项，连续 \(trainingSummary.streakWeeks) 周")
                    .font(.caption2).foregroundStyle(BojiColor.textTertiary)
            }

            BojiGlassCard(radius: 18, padding: 13) {
                HStack {
                    Text("日均热量").font(.caption).foregroundStyle(BojiColor.textSecondary)
                    Spacer()
                    Image(systemName: "fork.knife").font(.caption).foregroundStyle(theme.nutrition)
                }
                RollingNumericCounter(targetValue: Double(dietSummary.avgCalories), unit: "kcal")
                Text("已记 \(dietSummary.recordedDays) 天，蛋白日均 \(Int(dietSummary.avgProtein.rounded()))g")
                    .font(.caption2).foregroundStyle(BojiColor.textTertiary)
            }

            BojiGlassCard(radius: 18, padding: 13) {
                HStack {
                    Text("体重与变化").font(.caption).foregroundStyle(BojiColor.textSecondary)
                    Spacer()
                    Image(systemName: "waveform.path.ecg").font(.caption).foregroundStyle(BojiColor.aiViolet)
                }
                if let w = review.survey.weight ?? body30Summary.latestWeightKG {
                    RollingNumericCounter(targetValue: w, unit: "kg", precision: 1)
                    if let delta = body30Summary.weightDeltaKG {
                        Text("近30天 \(delta >= 0 ? "+" : "")\(delta.formatted(.number.precision(.fractionLength(1)))) kg")
                            .font(.caption2).foregroundStyle(BojiColor.textTertiary)
                    } else {
                        Text("问卷 / 测量体重").font(.caption2).foregroundStyle(BojiColor.textTertiary)
                    }
                } else {
                    RollingNumericCounter(targetValue: Double(trainingSummary.totalDurationMinutes), unit: "分")
                    Text("本周训练累计时长").font(.caption2).foregroundStyle(BojiColor.textTertiary)
                }
            }
        }
    }

    private var weeklyHeatmapCard: some View {
        BojiGlassCard(radius: 22, padding: 16) {
            HStack {
                Label("7 天训练强度热力带", systemImage: "square.grid.4x3.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                Spacer()
                Text(weekRange.label)
                    .font(.caption2)
                    .foregroundStyle(BojiColor.textTertiary)
            }
            BojiVolumeHeatStrip(cells: heatCells)
            HStack {
                ForEach(weekRange.dates, id: \.self) { d in
                    Text(ClubDates.label(d, format: "EEE"))
                        .font(.caption2)
                        .foregroundStyle(BojiColor.textTertiary)
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private var weeklyTrainingChartsCard: some View {
        let useVolume = trainingSummary.totalVolumeKG > 0
        let prList = trainingSummary.exercises.filter(\.isAllTimePR)
        let topMuscles = Array(trainingSummary.muscles.prefix(5))
        return BojiGlassCard(radius: 22, padding: 16) {
            HStack {
                Label(useVolume ? "7 天每日容量趋势" : "7 天每日完成组数", systemImage: "chart.bar.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                Spacer()
                Text("可左右点选日期")
                    .font(.caption2)
                    .foregroundStyle(BojiColor.textTertiary)
            }

            if trainingSeries.contains(where: { ($0.value ?? 0) > 0 }) {
                BojiBarTrendChart(
                    bars: trainingSeries,
                    unit: useVolume ? "kg" : "组",
                    tint: accentColor,
                    height: 152
                )
            } else {
                Text("本周暂未录入可统计的训练数值。")
                    .font(.caption).foregroundStyle(BojiColor.textSecondary)
            }

            if !topMuscles.isEmpty {
                Divider().overlay(BojiColor.divider)
                Text("肌群投入分布")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(BojiColor.textSecondary)
                Chart(topMuscles) { m in
                    BarMark(
                        x: .value("容量", useVolume ? m.volumeKG : Double(m.sets)),
                        y: .value("肌群", m.muscle)
                    )
                    .foregroundStyle(DataPalette134.color(m.muscle).gradient)
                    .cornerRadius(5)
                    .annotation(position: .trailing) {
                        Text("\(m.sets) 组" + (m.volumeKG > 0 ? "  \(Int(m.volumeKG.rounded()))kg" : ""))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                }
                .chartLegend(.hidden)
                .chartXAxis(.hidden)
                .frame(height: CGFloat(max(82, topMuscles.count * 30)))
            }

            if !prList.isEmpty {
                Divider().overlay(BojiColor.divider)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(prList.prefix(4)) { ex in
                            HStack(spacing: 5) {
                                Image(systemName: "trophy.fill").foregroundStyle(BojiColor.aiGold).font(.caption2)
                                Text("\(ex.name) \(ex.bestWeight.formatted(.number.precision(.fractionLength(0...1))))kg")
                                    .font(.caption.weight(.semibold))
                            }
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(BojiColor.aiGold.opacity(0.14), in: Capsule())
                        }
                    }
                }
            }
        }
    }

    private var weeklyNutritionCard: some View {
        let target = store.reportNutritionTarget(on: ClubDates.date(fromKey: review.date) ?? Date())
            ?? NutritionTarget.estimate(store.state.profile)
        return BojiGlassCard(radius: 22, padding: 16) {
            HStack {
                Label("本周营养执行与平均结构", systemImage: "chart.pie.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                Spacer()
                Text("达标率 \(Int((dietSummary.adherenceRate * 100).rounded()))%")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(theme.nutrition.opacity(0.14), in: Capsule())
                    .foregroundStyle(theme.nutrition)
            }

            if calorieSeries.contains(where: { ($0.value ?? 0) > 0 }) {
                BojiBarTrendChart(
                    bars: calorieSeries,
                    target: target.targetCaloriesMid > 0 ? target.targetCaloriesMid : nil,
                    unit: "kcal",
                    tint: theme.nutrition,
                    height: 140
                )
            }

            HStack(spacing: 14) {
                BojiMacroDonut(
                    protein: dietSummary.avgProtein,
                    carbs: dietSummary.avgCarbs,
                    fat: dietSummary.avgFat,
                    calorieProgress: target.targetCaloriesMid > 0 ? Double(dietSummary.avgCalories) / target.targetCaloriesMid : nil,
                    centerTitle: "日均热量",
                    centerValue: "\(dietSummary.avgCalories)",
                    size: 120
                )
                VStack(alignment: .leading, spacing: 6) {
                    Text("周平均每日宏量").font(.caption.weight(.semibold)).foregroundStyle(BojiColor.textSecondary)
                    Text("蛋白质：\(Int(dietSummary.avgProtein.rounded())) g / 天").font(.caption.monospacedDigit())
                    Text("碳水：\(Int(dietSummary.avgCarbs.rounded())) g / 天").font(.caption.monospacedDigit())
                    Text("脂肪：\(Int(dietSummary.avgFat.rounded())) g / 天").font(.caption.monospacedDigit())
                    Text("共登记 \(dietSummary.mealCount) 餐饮食记录").font(.caption2).foregroundStyle(BojiColor.textTertiary)
                }
                Spacer()
            }
        }
    }

    private var weeklyBodyAndSurveyCard: some View {
        let weightTrend = body30Summary.weightPoints.map { BojiTrendPoint(date: $0.date, value: $0.value) }
        return BojiGlassCard(radius: 22, padding: 16) {
            Label("近 30 天体重趋势与主观反馈", systemImage: "waveform.path.ecg.rectangle")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(BojiColor.textPrimary)

            if weightTrend.count >= 2 {
                BojiLineTrendChart(
                    points: weightTrend,
                    unit: "kg",
                    tint: BojiColor.aiViolet,
                    height: 144,
                    showsAxis: true
                )
            } else if let latest = review.survey.weight ?? body30Summary.latestWeightKG {
                Text("当前登记体重：\(latest.formatted(.number.precision(.fractionLength(1)))) kg（多天记录后显示走势线）")
                    .font(.caption).foregroundStyle(BojiColor.textSecondary)
            }

            if !review.survey.fatigue.isEmpty || !review.survey.difficulty.isEmpty || !review.survey.pain.isEmpty {
                Divider().overlay(BojiColor.divider)
                HStack(spacing: 8) {
                    surveyBadge("疲劳感", value: review.survey.fatigue)
                    surveyBadge("训练难度", value: review.survey.difficulty)
                    surveyBadge("关节疼痛", value: review.survey.pain)
                    if !review.survey.diet.isEmpty {
                        surveyBadge("饮食配合", value: review.survey.diet)
                    }
                }
            }
        }
    }

    private func surveyBadge(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption2).foregroundStyle(BojiColor.textTertiary)
            Text(value.isEmpty ? "—" : value)
                .font(.caption.weight(.semibold))
                .foregroundStyle(BojiColor.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 9).padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BojiColor.subtleSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var weeklyPhotoComparisonCard: some View {
        let poses = ["正面", "侧面", "背面"]
        return BojiGlassCard(radius: 22, padding: 16) {
            HStack {
                Label("体态照片对比", systemImage: "person.2.crop.square.stack")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                Spacer()
                Text("仅保存在本机（轻点放大）")
                    .font(.caption2)
                    .foregroundStyle(BojiColor.textTertiary)
            }

            ForEach(poses, id: \.self) { pose in
                let curPhoto = review.photos.first { $0.pose == pose }
                let prevPhoto = previousReview?.photos.first { $0.pose == pose }
                let curData = curPhoto.flatMap { weekly.photo($0) }
                let prevData = prevPhoto.flatMap { weekly.photo($0) }
                if curData != nil || prevData != nil {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(pose).font(.caption.weight(.semibold)).foregroundStyle(BojiColor.textSecondary)
                        HStack(spacing: 10) {
                            if let prevData, let prevDate = previousReview?.date {
                                photoTile(title: "此前 \(prevDate)", data: prevData)
                            }
                            if let curData {
                                photoTile(title: "本周 \(review.date)", data: curData)
                            }
                        }
                    }
                }
            }
        }
    }

    private func photoTile(title: String, data: Data) -> some View {
        Button {
            zoomedPhoto = ZoomPhoto(title: title, data: data)
        } label: {
            VStack(spacing: 4) {
                ClubPhotoPreview(data: data, pixels: 720)
                    .frame(height: 170)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                Text(title).font(.caption2).foregroundStyle(BojiColor.textSecondary)
            }
        }
        .buttonStyle(.bojiTap)
    }

    private func weeklyNextPlanPreview(sessions: [AIPlanSession]) -> some View {
        BojiGlassCard(radius: 22, padding: 16) {
            HStack {
                Label("下周训练安排预览", systemImage: "calendar.badge.plus")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                Spacer()
                Text("共 \(sessions.count) 次课")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(BojiColor.textTertiary)
            }
            ForEach(Array(sessions.enumerated()), id: \.offset) { _, session in
                HStack(spacing: 10) {
                    Text(session.date.suffix(5))
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .background(accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .foregroundStyle(accentColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(PlanDisplayCopy.heading(session.label))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                        Text(session.exercises.prefix(3).map(\.displayName).joined(separator: "、") + (session.exercises.count > 3 ? " 等 \(session.exercises.count) 个动作" : ""))
                            .font(.caption)
                            .foregroundStyle(BojiColor.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer()
                }
                .padding(.vertical, 4)
            }
        }
    }
}

// MARK: - Phase Report Visual Charts

struct BojiPhaseVisualDashboard: View {
    let report: PhaseReport
    let healthDays: [String: HealthDay]
    @EnvironmentObject private var store: AppStore
    @Environment(\.bojiTheme) private var theme

    private var range: BojiTimeScope.DateRange {
        let s = ClubDates.date(fromKey: report.start) ?? Date()
        let e = ClubDates.date(fromKey: report.end) ?? Date()
        return BojiTimeScope.custom.resolve(anchor: e, customStart: s, customEnd: e)
    }

    private var bodySummary: BojiBodyPeriodSummary {
        BojiBodyPeriodSummary.compute(state: store.state, healthDays: healthDays, range: range)
    }

    private var accentColor: Color {
        theme.kind == .minimalLab ? DataPalette134.blue : theme.accent
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                BojiGlassCard(radius: 18, padding: 13) {
                    Text("周期有效覆盖").font(.caption).foregroundStyle(BojiColor.textSecondary)
                    RollingNumericCounter(targetValue: Double(report.daysCovered), unit: "/ \(report.daysTotal) 天")
                    Text("占比 \(report.daysTotal > 0 ? Int((Double(report.daysCovered) / Double(report.daysTotal) * 100).rounded()) : 0)%")
                        .font(.caption2).foregroundStyle(BojiColor.textTertiary)
                }

                BojiGlassCard(radius: 18, padding: 13) {
                    Text("确认训练与组数").font(.caption).foregroundStyle(BojiColor.textSecondary)
                    RollingNumericCounter(targetValue: Double(report.confirmedSets), unit: "组")
                    Text("完成 \(report.trainingDaysCompleted)/\(max(report.trainingDaysPlanned, report.trainingDaysCompleted)) 天")
                        .font(.caption2).foregroundStyle(BojiColor.textTertiary)
                }
            }

            let weightPoints = bodySummary.weightPoints.map { BojiTrendPoint(date: $0.date, value: $0.value) }
            if weightPoints.count >= 2 {
                BojiGlassCard(radius: 22, padding: 16) {
                    Label("阶段体重变化曲线", systemImage: "chart.xyaxis.line")
                        .font(.subheadline.weight(.semibold))
                    BojiLineTrendChart(points: weightPoints, unit: "kg", tint: BojiColor.aiViolet, height: 150)
                }
            }

            ForEach(report.trends.filter { $0.points.count >= 2 }.prefix(4)) { trend in
                BojiGlassCard(radius: 22, padding: 16) {
                    HStack {
                        Text(trend.name).font(.subheadline.weight(.semibold))
                        Spacer()
                        Text(trend.verdict)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(accentColor.opacity(0.14), in: Capsule())
                            .foregroundStyle(accentColor)
                    }
                    Chart(trend.points) { pt in
                        LineMark(
                            x: .value("日期", pt.date),
                            y: .value("成绩", pt.value)
                        )
                        .foregroundStyle(accentColor)
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        PointMark(
                            x: .value("日期", pt.date),
                            y: .value("成绩", pt.value)
                        )
                        .foregroundStyle(accentColor)
                    }
                    .frame(height: 110)
                    Text(trend.detail)
                        .font(.caption)
                        .foregroundStyle(BojiColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

// MARK: - Upgraded Poster Chart Artwork Snapshots (for ShareCardView)

@MainActor
enum BojiReportArtworkRenderer {
    static func renderDailyArtwork(
        calories: Double,
        calorieTarget: Double,
        protein: Double,
        carbs: Double,
        fat: Double,
        muscles: [BojiTrainingPeriodSummary.MuscleSlice],
        accent: Color,
        nutritionTint: Color
    ) -> UIImage? {
        let content = HStack(spacing: 28) {
            VStack(alignment: .leading, spacing: 10) {
                Text("供能与宏量比")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.72))
                HStack(spacing: 16) {
                    Group {
                        if #available(iOS 17.0, *) {
                            Chart([
                                ("蛋白", max(0.1, protein * 4), DataPalette134.protein),
                                ("碳水", max(0.1, carbs * 4), DataPalette134.carbs),
                                ("脂肪", max(0.1, fat * 9), DataPalette134.fat)
                            ], id: \.0) { item in
                                SectorMark(angle: .value("kcal", item.1), innerRadius: .ratio(0.68), angularInset: 3)
                                    .foregroundStyle(item.2)
                            }
                            .chartLegend(.hidden)
                        } else {
                            BojiLegacyRing(slices: [
                                ("蛋白", max(0.1, protein * 4), DataPalette134.protein),
                                ("碳水", max(0.1, carbs * 4), DataPalette134.carbs),
                                ("脂肪", max(0.1, fat * 9), DataPalette134.fat)
                            ], ratio: 0.68)
                        }
                    }
                    .frame(width: 150, height: 150)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("\(Int(calories.rounded())) kcal")
                            .font(.system(size: 28, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                        Text("P \(Int(protein.rounded()))g  C \(Int(carbs.rounded()))g  F \(Int(fat.rounded()))g")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(.white.opacity(0.75))
                        if calorieTarget > 0 {
                            Text("达成 \(Int((calories / calorieTarget * 100).rounded()))%")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(nutritionTint)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if !muscles.isEmpty {
                let sliceList = Array(muscles.prefix(4))
                let useSets = sliceList.allSatisfy { $0.volumeKG <= 0 }
                VStack(alignment: .leading, spacing: 10) {
                    Text("训练肌群占比")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.72))
                    Chart(sliceList) { m in
                        BarMark(
                            x: .value("负荷", useSets ? Double(m.sets) : m.volumeKG),
                            y: .value("肌群", m.muscle)
                        )
                        .foregroundStyle(accent)
                        .cornerRadius(4)
                    }
                    .chartLegend(.hidden)
                    .chartXAxis(.hidden)
                    .chartYAxis {
                        AxisMarks { _ in
                            AxisValueLabel().foregroundStyle(.white.opacity(0.85)).font(.system(size: 17))
                        }
                    }
                    .frame(height: 150)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(24)
        .frame(width: 928, height: 240)
        .background(
            Color(red: 0.10, green: 0.11, blue: 0.14),
            in: RoundedRectangle(cornerRadius: 22, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(Color.white.opacity(0.10), lineWidth: 1.5)
        }

        return snapshot(content, size: CGSize(width: 928, height: 240))
    }

    static func renderWeeklyArtwork(
        bars: [(label: String, value: Double)],
        metricTitle: String,
        unit: String,
        accent: Color
    ) -> UIImage? {
        guard bars.contains(where: { $0.value > 0 }) else { return nil }
        let content = VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(metricTitle)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.78))
                Spacer()
                Text(unit)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
            }
            Chart(Array(bars.enumerated()), id: \.offset) { _, item in
                BarMark(
                    x: .value("日期", item.label),
                    y: .value("数值", item.value)
                )
                .foregroundStyle(accent.gradient)
                .cornerRadius(6)
            }
            .chartLegend(.hidden)
            .chartXAxis {
                AxisMarks { _ in
                    AxisValueLabel().foregroundStyle(.white.opacity(0.85)).font(.system(size: 17))
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { _ in
                    AxisValueLabel().foregroundStyle(.white.opacity(0.65)).font(.system(size: 17))
                }
            }
            .frame(height: 180)
        }
        .padding(24)
        .frame(width: 928, height: 250)
        .background(
            Color(red: 0.10, green: 0.11, blue: 0.14),
            in: RoundedRectangle(cornerRadius: 22, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(Color.white.opacity(0.10), lineWidth: 1.5)
        }

        return snapshot(content, size: CGSize(width: 928, height: 250))
    }

    static func weeklyStatsAndArtwork(
        review: WeeklyReview,
        state: SavedState,
        theme: BojiThemePalette,
        includeArtwork: Bool = true
    ) -> (stats: [String], artwork: UIImage?) {
        let endDate = ClubDates.date(fromKey: review.date) ?? Date()
        let cal = ClubDates.calendar
        let startKey = review.cycle?.start
        let startDate = startKey.flatMap(ClubDates.date(fromKey:))
            ?? cal.date(byAdding: .day, value: -6, to: endDate)
            ?? endDate
        var dates: [Date] = []
        var cur = cal.startOfDay(for: startDate)
        let end = cal.startOfDay(for: endDate)
        while cur <= end && dates.count < 14 {
            dates.append(cur)
            guard let next = cal.date(byAdding: .day, value: 1, to: cur) else { break }
            cur = next
        }
        if dates.isEmpty { dates = [end] }
        let range = BojiTimeScope.DateRange(
            start: dates.first ?? end,
            end: dates.last ?? end,
            keys: dates.map(ClubDates.key),
            dates: dates,
            label: review.cycle?.label ?? review.date
        )
        let training = BojiTrainingPeriodSummary.compute(state: state, range: range)
        let diet = BojiDietPeriodSummary.compute(state: state, range: range)
        var stats: [String] = []
        if training.trainingDays > 0 { stats.append("训练 \(training.trainingDays) 天  \(training.completedSets) 组") }
        if training.warmupSets + training.failureSets + training.dropSets > 0 {
            var parts: [String] = []
            if training.warmupSets > 0 { parts.append("热身 \(training.warmupSets)") }
            if training.failureSets > 0 { parts.append("力竭 \(training.failureSets)") }
            if training.dropSets > 0 { parts.append("递减 \(training.dropSets)") }
            stats.append("特殊组 " + parts.joined(separator: " / "))
        }
        if training.totalVolumeKG > 0 { stats.append("总容量 \(Int(training.totalVolumeKG.rounded())) kg") }
        if diet.avgCalories > 0 { stats.append("日均摄入 \(diet.avgCalories) kcal") }
        if let w = review.survey.weight { stats.append("体重 \(w.formatted(.number.precision(.fractionLength(1)))) kg") }

        guard includeArtwork else { return (stats, nil) }
        let useVol = training.totalVolumeKG > 0
        let series = BojiTrainingPeriodSummary.series(state: state, scope: .week, range: range, metric: useVol ? .volume : .sets)
        let bars = series.map { (ClubDates.label($0.date, format: "EEE"), $0.value) }
        let accent = theme.kind == .minimalLab ? DataPalette134.blue : theme.accent
        let artwork = renderWeeklyArtwork(
            bars: bars,
            metricTitle: useVol ? "本周每日训练容量" : "本周每日完成组数",
            unit: useVol ? "kg" : "组",
            accent: accent
        )
        return (stats, artwork)
    }

    private static func snapshot<V: View>(_ view: V, size: CGSize) -> UIImage? {
        let renderer = ImageRenderer(content: view.environment(\.colorScheme, .dark).dynamicTypeSize(.large))
        renderer.proposedSize = ProposedViewSize(width: size.width, height: size.height)
        renderer.scale = 1
        renderer.isOpaque = false
        return renderer.uiImage
    }
}

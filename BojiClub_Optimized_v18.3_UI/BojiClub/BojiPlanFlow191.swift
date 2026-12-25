import SwiftUI

// MARK: - BUILD191 #13：「我的计划」流程升级
//
// 原来：我的计划 → 点一份计划 → 一串日期行；「新建计划」打开的是「开始训练」面板（标题就是开始训练），
// 和「建一份计划」对不上；计划能分享、能发到计划广场以后，这里也没有入口。
// 现在：
// - 「新建计划」= 三种方式：AI 帮我排 / 编排计划 / 去计划广场挑一份；
// - 点计划 → 计划详情：头部（名字 + 来源 + 周期进度）→「今天」卡（主按钮「开始今天的训练」，开练只在这里）
//   → 本周 7 天 → 进度（已完成场次、完成率）→ 下面才是每天的明细；
// - 详情右上 ⋯：修改、发布到计划广场、收起、结束 / 删除。
// 训练页的「今天」卡、首页的开始训练仍然直接开练（保留快捷路径）。

enum BojiNewPlanRoute191: String, Identifiable {
    case ai, weekly, square
    var id: String { rawValue }
}

/// 「新建计划」菜单：三种建计划的方式。
struct BojiNewPlanMenu191<Label: View>: View {
    @Binding var route: BojiNewPlanRoute191?
    @ViewBuilder var label: () -> Label
    @EnvironmentObject private var membership: MembershipService

    var body: some View {
        Menu {
            Button {
                EnvelopePresenter.shared.requireAccess(.generatePlan, hasAccess: membership.hasMemberAccess) { route = .ai }
            } label: { SwiftUI.Label("AI 帮我排一份", systemImage: "sparkles") }
            Button {
                EnvelopePresenter.shared.requireAccess(.editPlan, hasAccess: membership.hasMemberAccess) { route = .weekly }
            } label: { SwiftUI.Label("编排计划", systemImage: "calendar.badge.plus") }
            if FeatureFlagService.shared.planSquareEnabled {
                Button { route = .square } label: { SwiftUI.Label("去计划广场挑一份", systemImage: "person.2") }
            }
        } label: {
            label()
        }
        .accessibilityLabel("新建计划")
    }
}

/// 三种方式各自的页面。
struct BojiNewPlanDestination191: View {
    let route: BojiNewPlanRoute191
    let date: Date
    /// 「我的计划」空状态里点了某个分化的示意封面：制作台直接选好这种分化。
    var preset: BojiPlanComposerModel196.SplitPreset? = nil
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        // BUILD196 #6 #11：三种方式都是 push 进来的全屏页（以 sheet 打开时 ClubNavigationStack132 会自己建导航栈）。
        switch route {
        case .ai:
            ClubNavigationStack132 {
                PlanView(date: date, onPlanApplied: { dismiss() })
                    .toolbar { ToolbarItem(placement: .cancellationAction) { DismissButton() } }
            }
        case .weekly:
            // BUILD197-v13：「编排我的计划」和「新建计划包」合成一个计划制作台（自己带导航栈，push / sheet 都行）。
            BojiPlanWorkbench197(startDate: date, preset: preset)
        case .square:
            ClubNavigationStack132 {
                BojiPlanSquareView190()
                    .toolbar { ToolbarItem(placement: .cancellationAction) { DismissButton() } }
            }
        }
    }
}

// MARK: 计划详情头部

/// 计划详情的上半部分：头图 + 今天 + 本周 + 进度。日期明细由 ManagedPlanDetail132 接在下面。
struct BojiPlanDetailHero191: View {
    let plan: ManagedPlan
    var onStartToday: () -> Void
    var onOpenDay: (String) -> Void
    @EnvironmentObject private var store: AppStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    private var todayKey: String { ClubDates.key(Date()) }

    private func planned(_ key: String) -> [Exercise] {
        guard let day = store.state.days[key] else { return [] }
        return store.exercises(in: day, ownedBy: plan)
    }

    private func done(_ key: String) -> Bool {
        planned(key).contains { $0.sets.contains { $0.validCompletion } }
    }

    private var trainingDates: [String] { plan.dates.filter { !planned($0).isEmpty } }
    private var doneCount: Int { trainingDates.filter(done).count }
    private var progress: Double { trainingDates.isEmpty ? 0 : Double(doneCount) / Double(trainingDates.count) }
    private var nextKey: String? { trainingDates.first { $0 >= todayKey && !done($0) } }
    private var ended: Bool { store.planIsEnded(plan.id) }

    /// 第几周 / 共几周（按计划第一天算）。
    private var weekText: String? {
        guard let first = plan.dates.first.flatMap(ClubDates.date(fromKey:)),
              let last = plan.dates.last.flatMap(ClubDates.date(fromKey:)) else { return nil }
        let cal = ClubDates.calendar
        let totalDays = (cal.dateComponents([.day], from: first, to: last).day ?? 0) + 1
        let totalWeeks = max(1, Int((Double(totalDays) / 7).rounded(.up)))
        let passed = cal.dateComponents([.day], from: first, to: Date()).day ?? -1
        guard passed >= 0 else { return "共 \(totalWeeks) 周  还没开始" }
        let week = min(totalWeeks, passed / 7 + 1)
        return "第 \(week) 周 / 共 \(totalWeeks) 周"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            todayCard
            weekStrip
            progressCard
        }
        .opacity(appeared ? 1 : 0)
        .offset(y: appeared || reduceMotion ? 0 : 12)
        .onAppear {
            guard !appeared else { return }
            withAnimation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.86)) { appeared = true }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(plan.sourceLabel)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .clubGlassEffect(in: Capsule())
                if ended {
                    Text("已结束")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BojiColor.textSecondary)
                }
                Spacer()
            }
            Text(plan.version.title)
                .font(.system(size: 28, weight: .bold, design: .rounded))
                .foregroundStyle(BojiColor.textPrimary)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
            Text([plan.range, weekText].compactMap { $0 }.joined(separator: "  "))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(BojiColor.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }

    /// 今天：今天在计划里就给「开始今天的训练」；今天休息就说下一次是哪天。开练只在这里。
    @ViewBuilder private var todayCard: some View {
        let todayMoves = planned(todayKey)
        VStack(alignment: .leading, spacing: 12) {
            Text("今天")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(BojiColor.textSecondary)
            if ended {
                Text("这份计划已经结束，练过的记录都还在。")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(BojiColor.textPrimary)
            } else if !todayMoves.isEmpty {
                Text(todayMoves.prefix(4).map(\.displayName).joined(separator: "、") + (todayMoves.count > 4 ? " 等 \(todayMoves.count) 个动作" : ""))
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .lineLimit(2)
                Button {
                    BojiHaptics.tick()
                    onStartToday()
                } label: {
                    Text(done(todayKey) ? "继续今天的训练" : "开始今天的训练")
                }
                .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .large, fillsWidth: true))
                .accessibilityIdentifier("plan-detail-start-today")
            } else {
                Text("今天是休息日")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                if let nextKey, let next = ClubDates.date(fromKey: nextKey) {
                    Button { onOpenDay(nextKey) } label: {
                        Text("下一次：\(ClubDates.label(next, format: "M月d日 EEEE"))")
                            .font(.system(size: 15, weight: .medium))
                    }
                    .buttonStyle(.bojiTap)
                    .foregroundStyle(BojiColor.emerald)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .clubGlassEffect(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    /// 本周 7 天：练过 = 实心，有安排 = 描边，休息 = 浅点；点一天看那天的安排。
    private var weekStrip: some View {
        let cal = ClubDates.calendar
        let start = cal.dateInterval(of: .weekOfYear, for: Date())?.start ?? Date()
        let days: [Date] = (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: start) }
        return VStack(alignment: .leading, spacing: 10) {
            Text("本周")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(BojiColor.textSecondary)
            HStack(spacing: 6) {
                ForEach(days, id: \.self) { day in
                    let key = ClubDates.key(day)
                    let has = !planned(key).isEmpty
                    let finished = has && done(key)
                    let isToday = key == todayKey
                    Button {
                        guard plan.dates.contains(key) else { return }
                        onOpenDay(key)
                    } label: {
                        VStack(spacing: 6) {
                            Text(ClubDates.label(day, format: "EEEEE"))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(BojiColor.textTertiary)
                            ZStack {
                                Circle()
                                    .fill(finished ? BojiColor.emerald : (has ? BojiColor.emerald.opacity(0.14) : BojiColor.inputSurface))
                                Text(ClubDates.label(day, format: "d"))
                                    .font(.system(size: 15, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(finished ? Color.white : BojiColor.textPrimary)
                            }
                            .frame(width: 36, height: 36)
                            .overlay(Circle().strokeBorder(isToday ? BojiColor.textPrimary : .clear, lineWidth: 1.5).padding(-3))
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bojiTap)
                    .accessibilityLabel(ClubDates.label(day, format: "M月d日") + (finished ? "，已练" : (has ? "，有安排" : "，休息")))
                }
            }
        }
        .padding(16)
        .clubGlassEffect(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var progressCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("进度")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(BojiColor.textSecondary)
                Spacer()
                Text("\(Int((progress * 100).rounded()))%")
                    .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(BojiColor.textPrimary)
                    .contentTransition(.numericText())
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(BojiColor.inputSurface)
                    Capsule().fill(BojiColor.emerald)
                        .frame(width: max(8, geo.size.width * (appeared ? progress : 0)))
                        .animation(reduceMotion ? nil : .spring(response: 0.8, dampingFraction: 0.85), value: appeared)
                }
            }
            .frame(height: 10)
            HStack {
                Text("已练 \(doneCount) / \(trainingDates.count) 次")
                Spacer()
                Text(nextKey.flatMap(ClubDates.date(fromKey:)).map { "下一次 " + ClubDates.label($0, format: "M月d日") }
                     ?? (trainingDates.isEmpty ? "" : "这份计划练完了"))
            }
            .font(.caption.weight(.medium).monospacedDigit())
            .foregroundStyle(BojiColor.textSecondary)
        }
        .padding(16)
        .clubGlassEffect(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

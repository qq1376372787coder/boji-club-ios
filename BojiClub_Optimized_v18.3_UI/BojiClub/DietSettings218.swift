import SwiftUI
import UserNotifications

// MARK: - 兼容入口（保持旧调用签名不破坏）

struct DietSettings218: View {
    let owner: Int
    let days: [String: DayLog]
    var initialTab: Int = 0

    var body: some View {
        if initialTab == 1 {
            WaterSettings218(owner: owner, days: days)
        } else {
            DietPlanSettings218(owner: owner, days: days)
        }
    }
}

// MARK: - 1. 专属「饮食计划」设置页（直观 24 小时表盘 + 5 项清晰方案含自定义 + 原生全宽时间行）

struct DietPlanSettings218: View {
    private enum PlanChoice: String, CaseIterable, Identifiable {
        case free
        case fast168
        case fast1410
        case regular1212
        case custom

        var id: String { rawValue }

        var title: String {
            switch self {
            case .free: return "自由饮食"
            case .fast168: return "16:8 轻断食"
            case .fast1410: return "14:10 温和轻断食"
            case .regular1212: return "12:12 规律作息"
            case .custom: return "自定义方案"
            }
        }

        var badge: String? {
            switch self {
            case .fast168: return "最常用"
            case .custom: return "自由设定"
            default: return nil
            }
        }

        var detail: String {
            switch self {
            case .free: return "不设时间窗，随时自由记录三餐"
            case .fast168: return "每天进食 8 小时，空腹 16 小时，经典减脂节奏"
            case .fast1410: return "每天进食 10 小时，空腹 14 小时，兼顾早餐好坚持"
            case .regular1212: return "每天进食 12 小时，睡前禁夜宵，温和养成规律三餐"
            case .custom: return "自由设定第一餐与最后一餐，支持工作日/训练日/按星期排期"
            }
        }

        var presetSlot: EatingSlot218? {
            switch self {
            case .free, .custom: return nil
            case .fast168: return EatingSlot218(start: 720, end: 1200)
            case .fast1410: return EatingSlot218(start: 600, end: 1200)
            case .regular1212: return EatingSlot218(start: 480, end: 1200)
            }
        }
    }

    let owner: Int
    private let initial: UUID?
    private let key: String
    @State private var plan: DietPlan218
    @State private var lockedDuration: Int?
    @State private var customSelected: Bool
    @State private var error: String?
    @State private var saving = false
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var notifications: AppNotificationService
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    init(owner: Int, days: [String: DayLog]) {
        self.owner = owner
        let today = ClubDates.key(Date())
        key = today
        let latest = days
            .filter { $0.value.diet218?.plan != nil && $0.key <= today }
            .max { $0.key < $1.key }?.value.diet218?.plan
        initial = latest?.revision
        let proposal = latest?.valid == true ? (latest ?? DietPlan218()) : DietPlan218()
        _plan = State(initialValue: proposal)
        let isStandardDaily = proposal.enabled
            && proposal.mode == .daily
            && [480, 600, 720].contains(proposal.normal.durationMinutes)
        _customSelected = State(initialValue: proposal.enabled && !isStandardDaily)
        _lockedDuration = State(initialValue: isStandardDaily ? proposal.normal.durationMinutes : nil)
    }

    private var activeChoice: PlanChoice {
        if !plan.enabled { return .free }
        if customSelected || plan.mode != .daily { return .custom }
        switch plan.normal.durationMinutes {
        case 480: return .fast168
        case 600: return .fast1410
        case 720: return .regular1212
        default: return .custom
        }
    }

    private var quickWindowTemplates: [(name: String, timeLabel: String, start: Int, end: Int)] {
        if activeChoice == .custom {
            return [
                ("18:6", "进食 6h", plan.normal.start, (plan.normal.start + 360) % 1440),
                ("20:4", "进食 4h", plan.normal.start, (plan.normal.start + 240) % 1440),
                ("15:9", "进食 9h", plan.normal.start, (plan.normal.start + 540) % 1440)
            ]
        }
        let dur = plan.normal.valid ? plan.normal.durationMinutes : 480
        switch dur {
        case 480:
            return [("早鸟", "08:00–16:00", 480, 960), ("均衡", "10:00–18:00", 600, 1080), ("午后", "12:00–20:00", 720, 1200)]
        case 600:
            return [("早起", "08:00–18:00", 480, 1080), ("经典", "10:00–20:00", 600, 1200), ("晚训", "11:00–21:00", 660, 1260)]
        case 720:
            return [("早睡", "07:00–19:00", 420, 1140), ("常规", "08:00–20:00", 480, 1200), ("晚归", "09:00–21:00", 540, 1260)]
        default:
            return [
                ("18:6", "进食 6h", plan.normal.start, (plan.normal.start + 360) % 1440),
                ("20:4", "进食 4h", plan.normal.start, (plan.normal.start + 240) % 1440),
                ("15:9", "进食 9h", plan.normal.start, (plan.normal.start + 540) % 1440)
            ]
        }
    }

    private var heroTitle: String {
        guard plan.enabled else { return "自由饮食" }
        if plan.mode != .daily { return "自定义（\(plan.mode.rawValue)）" }
        if activeChoice == .custom {
            if let ratio = plan.normal.ratioTag { return "自定义（\(ratio)）" }
            return "自定义进食窗口"
        }
        return plan.normal.planTitle
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                heroRhythmStage
                presetListCard
                if plan.enabled {
                    timeWindowCard
                    scheduleAndRemindersCard
                }
                if let error {
                    Text(error)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(BojiSemantic.danger)
                        .padding(.horizontal, 4)
                }
                Text("饮食计划仅作个人进食节奏参考，任何时间都可正常记餐，不会锁死记录。")
                    .font(.system(size: 11))
                    .foregroundStyle(BojiColor.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 6)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
        .background(BojiColor.pageBackground.ignoresSafeArea())
        .navigationTitle("饮食计划")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") { save() }
                    .fontWeight(.semibold)
                    .disabled(saving)
                    .accessibilityIdentifier("diet-save218")
            }
        }
        .interactiveDismissDisabled(saving)
        .alert("暂未保存", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("知道了") { error = nil }
        } message: {
            Text(error ?? "")
        }
    }

    // 1. 顶部 24 小时节奏预览卡（纯净原生白/深卡片，品牌 Logo 蓝统一视觉重心，零文字折叠）
    private var heroRhythmStage: some View {
        let activeTint = plan.enabled
            ? (plan.paused ? BojiSemantic.warning : BojiColor.timerAccent)
            : BojiColor.timerAccent

        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 16) {
                Boji24HourDialRing(
                    slot: plan.enabled ? plan.normal : nil,
                    paused: plan.paused,
                    now: Date(),
                    accent: activeTint,
                    lineWidth: 7,
                    centerTitle: plan.enabled ? (plan.normal.ratioTag ?? "自定义") : "自由",
                    centerSubtitle: plan.enabled ? (plan.paused ? "已暂停" : "24h 节律") : "不限时段"
                )
                .frame(width: 84, height: 84)
                .animation(.bojiFluid, value: plan.normal)
                .animation(.bojiSnappy, value: plan.enabled)
                .animation(.bojiSnappy, value: plan.paused)

                VStack(alignment: .leading, spacing: 5) {
                    Text(heroTitle)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)

                    if plan.enabled {
                        Text(plan.mode == .daily ? "进食窗口 \(plan.normal.label)" : "按「\(plan.mode.rawValue)」自动切换")
                            .font(.system(size: 15, weight: .semibold).monospacedDigit())
                            .foregroundStyle(activeTint)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(plan.paused ? "当前已暂停，不计入窗口提醒" : plan.normal.durationSummary)
                            .font(.system(size: 13))
                            .foregroundStyle(BojiColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("不限制进食时间，随时记录三餐")
                            .font(.system(size: 13))
                            .foregroundStyle(BojiColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }

            if plan.enabled && plan.mode == .daily {
                DietDayTimelinePreview218(slot: plan.normal, tint: activeTint)
                    .animation(.bojiFluid, value: plan.normal)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .bojiDS3Card()
    }

    // 2. 五项清晰单列方案列表（含「自定义方案」，全宽排版彻底杜绝文字折叠）
    private var presetListCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("选择适合你的方案")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(BojiColor.textPrimary)
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                ForEach(Array(PlanChoice.allCases.enumerated()), id: \.element.id) { index, choice in
                    let selected = activeChoice == choice
                    Button {
                        applyChoice(choice)
                    } label: {
                        HStack(alignment: .center, spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(choice.title)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(BojiColor.textPrimary)
                                    if let badge = choice.badge {
                                        Text(badge)
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundStyle(selected ? BojiColor.timerAccent : BojiColor.textSecondary)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .background(
                                                (selected ? BojiColor.timerAccentSoft.opacity(0.18) : BojiColor.subtleSurface),
                                                in: Capsule()
                                            )
                                    }
                                }
                                Text(choice.detail)
                                    .font(.system(size: 13))
                                    .foregroundStyle(BojiColor.textSecondary)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 8)
                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 22, weight: .regular))
                                .foregroundStyle(selected ? BojiColor.timerAccent : BojiColor.textTertiary.opacity(0.45))
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 13)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(choice == .fast168 ? "diet-enable218" : "diet-preset-\(choice.rawValue)")

                    if index < PlanChoice.allCases.count - 1 {
                        Rectangle()
                            .fill(BojiColor.listDivider)
                            .frame(height: ListMetrics.hairline)
                            .padding(.leading, 16)
                    }
                }
            }
            .bojiDS3Card()
        }
    }

    // 3. 进食时段设置卡（全宽单行时间选择器，零折叠，自定义模式自由解锁结束时间）
    private var timeWindowCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(plan.mode == .daily ? "每日进食时段" : "分时段进食窗口")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                Spacer(minLength: 4)
                if plan.mode == .daily {
                    Text(lockedDuration != nil ? "改第一餐自动顺延" : "起止时间完全自由")
                        .font(.system(size: 11))
                        .foregroundStyle(BojiColor.textTertiary)
                }
            }

            if plan.mode == .daily {
                // 3 颗常用作息/比例一键模板（双行清晰排版，绝不挤折）
                HStack(spacing: 8) {
                    ForEach(quickWindowTemplates, id: \.name) { tpl in
                        let on = plan.normal.start == tpl.start && plan.normal.end == tpl.end
                        Button {
                            BojiHaptics.selection()
                            withAnimation(.bojiSnappy) {
                                plan.normal.start = tpl.start
                                plan.normal.end = tpl.end
                            }
                        } label: {
                            VStack(spacing: 2) {
                                Text(tpl.name)
                                    .font(.system(size: 13, weight: .semibold))
                                Text(tpl.timeLabel)
                                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                                    .opacity(on ? 0.88 : 0.72)
                            }
                            .foregroundStyle(on ? BojiColor.timerAccent : BojiColor.textPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(
                                on ? BojiColor.timerAccentSoft.opacity(scheme == .dark ? 0.22 : 0.16) : BojiColor.inputSurface,
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(on ? BojiColor.timerAccent : Color.clear, lineWidth: 1.2)
                            )
                        }
                        .buttonStyle(.bojiTap)
                    }
                }

                // 全宽原生 DatePicker 行（上下排布，彻底避免左右挤占折叠）
                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        Image(systemName: "sunrise.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(BojiColor.macroProtein)
                            .frame(width: 22)
                        Text("第一餐开始")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(BojiColor.textPrimary)
                        Spacer()
                        DatePicker("第一餐开始", selection: firstMealBinding, displayedComponents: .hourAndMinute)
                            .labelsHidden()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)

                    Rectangle()
                        .fill(BojiColor.listDivider)
                        .frame(height: ListMetrics.hairline)
                        .padding(.leading, 46)

                    HStack(spacing: 10) {
                        Image(systemName: "moon.stars.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(BojiColor.aiViolet)
                            .frame(width: 22)
                        Text(plan.normal.end < plan.normal.start ? "最后一餐（次日）" : "最后一餐结束")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(BojiColor.textPrimary)
                        Spacer()
                        DatePicker("最后一餐结束", selection: lastMealBinding, displayedComponents: .hourAndMinute)
                            .labelsHidden()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
                .background(BojiColor.inputSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                if !plan.normal.valid {
                    Text("第一餐与最后一餐时间不能相同")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(BojiSemantic.danger)
                }
            } else {
                slotsEditor
            }
        }
        .padding(18)
        .bojiDS3Card()
    }

    // 4. 重复节奏、提醒与暂停（原生 iOS 分组风格，全部清晰可见）
    private var scheduleAndRemindersCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Text("生效节奏")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(BojiColor.textSecondary)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(DietPlan218.Mode.allCases, id: \.rawValue) { mode in
                        let on = plan.mode == mode
                        Button {
                            BojiHaptics.selection()
                            withAnimation(.bojiSnappy) {
                                plan.mode = mode
                                if mode != .daily {
                                    customSelected = true
                                    lockedDuration = nil
                                }
                            }
                        } label: {
                            HStack(spacing: 5) {
                                if on {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 11, weight: .bold))
                                }
                                Text(mode.rawValue)
                                    .font(.system(size: 13.5, weight: on ? .semibold : .medium))
                            }
                            .foregroundStyle(on ? BojiColor.timerAccent : BojiColor.textPrimary)
                            .frame(maxWidth: .infinity, minHeight: 38)
                            .background(
                                on ? BojiColor.timerAccentSoft.opacity(scheme == .dark ? 0.22 : 0.16) : BojiColor.inputSurface,
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(on ? BojiColor.timerAccent : Color.clear, lineWidth: 1.2)
                            )
                        }
                        .buttonStyle(.bojiTap)
                    }
                }
            }

            Rectangle()
                .fill(BojiColor.listDivider)
                .frame(height: ListMetrics.hairline)

            Toggle("开始进食提醒", isOn: $plan.remindStart)
                .font(.system(size: 15, weight: .medium))

            Toggle("结束进食提醒", isOn: $plan.remindEnd)
                .font(.system(size: 15, weight: .medium))

            if notifications.authorizationStatus == .denied && (plan.remindStart || plan.remindEnd) {
                Text("系统通知未开启，请在 iOS 设置中允许通知。")
                    .font(.system(size: 11))
                    .foregroundStyle(BojiSemantic.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Rectangle()
                .fill(BojiColor.listDivider)
                .frame(height: ListMetrics.hairline)

            Toggle(isOn: $plan.paused) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("临时暂停计划")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(BojiColor.textPrimary)
                    Text("聚餐或出差期间可暂时关闭提醒与计时")
                        .font(.system(size: 11))
                        .foregroundStyle(BojiColor.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(18)
        .bojiDS3Card()
    }

    @ViewBuilder
    private var slotsEditor: some View {
        VStack(spacing: 10) {
            switch plan.mode {
            case .daily:
                EatingEditor218(title: "每天", slot: $plan.normal)
            case .weekend:
                EatingEditor218(title: "工作日", slot: $plan.normal)
                EatingEditor218(title: "周末", slot: $plan.alternate)
            case .training:
                EatingEditor218(title: "训练日", slot: $plan.normal)
                EatingEditor218(title: "休息日", slot: $plan.alternate)
            case .weekly:
                ForEach(0..<7, id: \.self) { i in
                    EatingEditor218(title: ["周一", "周二", "周三", "周四", "周五", "周六", "周日"][i], slot: $plan.week[i])
                }
            }
        }
    }

    private var firstMealBinding: Binding<Date> {
        let anchor = ClubDates.date(fromKey: "2024-01-15") ?? Date()
        return Binding(
            get: { DietClock218.time(plan.normal.start, on: anchor) ?? anchor },
            set: { picked in
                let newStart = DietClock218.minute(picked)
                plan.normal.start = newStart
                if let dur = lockedDuration, (60...1380).contains(dur) {
                    plan.normal.end = (newStart + dur) % 1440
                }
            }
        )
    }

    private var lastMealBinding: Binding<Date> {
        let anchor = ClubDates.date(fromKey: "2024-01-15") ?? Date()
        return Binding(
            get: { DietClock218.time(plan.normal.end, on: anchor) ?? anchor },
            set: { picked in
                let newEnd = DietClock218.minute(picked)
                plan.normal.end = newEnd
                if customSelected || ![480, 600, 720].contains(plan.normal.durationMinutes) {
                    customSelected = true
                    lockedDuration = nil
                } else {
                    lockedDuration = plan.normal.valid ? plan.normal.durationMinutes : nil
                }
            }
        )
    }

    private func applyChoice(_ choice: PlanChoice) {
        BojiHaptics.selection()
        withAnimation(.bojiSnappy) {
            switch choice {
            case .free:
                customSelected = false
                plan.enabled = false
                plan.paused = false
                plan.remindStart = false
                plan.remindEnd = false
                lockedDuration = nil
            case .fast168, .fast1410, .regular1212:
                customSelected = false
                if let slot = choice.presetSlot {
                    plan.enabled = true
                    plan.paused = false
                    plan.showWindow = true
                    plan.mode = .daily
                    plan.normal = slot
                    lockedDuration = slot.durationMinutes
                }
            case .custom:
                customSelected = true
                plan.enabled = true
                plan.paused = false
                plan.showWindow = true
                if !plan.normal.valid {
                    plan.normal = EatingSlot218(start: 540, end: 1140)
                }
                lockedDuration = nil
            }
        }
    }

    private func save() {
        guard !saving else { return }
        var draft = plan
        if draft.enabled { draft.showWindow = true }
        if !draft.enabled || draft.mode == .weekly { if !draft.normal.valid { draft.normal = EatingSlot218() } }
        if !draft.enabled || draft.mode == .weekly || draft.mode == .daily {
            if !draft.alternate.valid { draft.alternate = EatingSlot218() }
        }
        if !draft.enabled || draft.mode != .weekly { draft.week = draft.week.map { $0.valid ? $0 : EatingSlot218() } }
        guard draft.valid else {
            error = "请为各进食窗口选择不同的开始和结束时间。"
            return
        }
        guard store.saveDietPlan218(draft, owner: owner, original: initial, day: key) else {
            error = store.message ?? "未保存，请重试。"
            return
        }
        saving = true
        BojiHaptics.success()
        notifications.syncMealReminders(days: store.state.days)
        if draft.enabled && !draft.paused && (draft.remindStart || draft.remindEnd) &&
            notifications.authorizationStatus == .notDetermined {
            let service = notifications
            Task { await service.requestAuthorization() }
        }
        dismiss()
    }
}

// MARK: - 2. 专属「饮水目标与设置」页（刻度触感滑杆 + 直观杯量 + 平铺健康同步）

struct WaterSettings218: View {
    let owner: Int
    private let initial: UUID?
    private let key: String
    @State private var plan: DietPlan218
    @State private var goalMl: Int
    @State private var cup: String
    @State private var showCustomGoalField = false
    @State private var customGoalText: String
    @State private var showCustomCupField = false
    @State private var error: String?
    @State private var saving = false
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var notifications: AppNotificationService
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    private static let standardCups = ["150", "250", "350", "500"]

    init(owner: Int, days: [String: DayLog]) {
        self.owner = owner
        let today = ClubDates.key(Date())
        key = today
        let latest = days
            .filter { $0.value.diet218?.plan != nil && $0.key <= today }
            .max { $0.key < $1.key }?.value.diet218?.plan
        initial = latest?.revision
        let proposal = latest?.valid == true ? (latest ?? DietPlan218()) : DietPlan218()
        _plan = State(initialValue: proposal)
        _goalMl = State(initialValue: proposal.goal)
        _customGoalText = State(initialValue: proposal.goal > 0 ? String(proposal.goal) : "")
        let cupText = String(proposal.cup)
        _cup = State(initialValue: cupText)
        _showCustomCupField = State(initialValue: !Self.standardCups.contains(cupText))
    }

    private var effectiveWeightKg: Double? {
        let measured = store.effectiveWeightKilograms(for: Date())
        if let measured, measured >= 30 { return measured }
        let profile = store.state.profile.weight
        return profile >= 30 ? profile : nil
    }

    private var recommendedWater: Int {
        DietPlan218.recommendedWaterGoal(weightKg: effectiveWeightKg)
    }

    private var parsedCupInt: Int {
        max(50, Int(cup.trimmingCharacters(in: .whitespaces)) ?? plan.cup)
    }

    var body: some View {
        let presetGoals: [Int] = [2000, 2500, 3000].filter { $0 != recommendedWater }

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // 1. 每日饮水目标（大数字 + 100ml 触感滑杆 + 智能体重推荐）
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        HStack(spacing: 6) {
                            Image(systemName: "drop.fill")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(BojiColor.timerAccent)
                            Text("每日饮水目标")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(BojiColor.textPrimary)
                        }
                        Spacer()
                        Button {
                            BojiHaptics.selection()
                            withAnimation(.bojiSnappy) { showCustomGoalField.toggle() }
                        } label: {
                            Text(showCustomGoalField ? "收起输入" : "手动输入")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(BojiColor.timerAccent)
                        }
                        .buttonStyle(.plain)
                    }

                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if goalMl > 0 {
                            Text("\(goalMl)")
                                .font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(BojiColor.textPrimary)
                                .contentTransition(.numericText())
                            Text("ml")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(BojiColor.textSecondary)
                            Spacer()
                            let cups = max(1, Int((Double(goalMl) / Double(parsedCupInt)).rounded()))
                            Text("约 \(cups) 杯")
                                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                                .foregroundStyle(BojiColor.timerAccent)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(BojiColor.timerAccentSoft.opacity(scheme == .dark ? 0.20 : 0.14), in: Capsule())
                        } else {
                            Text("不设目标")
                                .font(.system(size: 28, weight: .bold))
                                .foregroundStyle(BojiColor.textSecondary)
                            Spacer()
                            Text("只统计每日喝水量")
                                .font(.system(size: 13))
                                .foregroundStyle(BojiColor.textTertiary)
                        }
                    }

                    // 100ml 刻度触感滑杆（拖动平滑、每格轻震）
                    VStack(spacing: 4) {
                        Slider(
                            value: Binding(
                                get: { Double(goalMl == 0 ? recommendedWater : min(4500, max(1000, goalMl))) },
                                set: { next in
                                    let snapped = Int((next / 100.0).rounded()) * 100
                                    if snapped != goalMl {
                                        BojiHaptics.selection()
                                        goalMl = snapped
                                        customGoalText = String(snapped)
                                    }
                                }
                            ),
                            in: 1000...4500,
                            step: 100
                        )
                        .tint(BojiColor.timerAccent)
                        .opacity(goalMl == 0 ? 0.45 : 1.0)

                        HStack {
                            Text("1,000 ml")
                            Spacer()
                            Text("2,500 ml")
                            Spacer()
                            Text("4,500 ml")
                        }
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(BojiColor.textTertiary)
                    }

                    if showCustomGoalField {
                        HStack {
                            TextField("输入任意目标，留空即不设目标", text: $customGoalText)
                                .keyboardType(.numberPad)
                                .font(.system(size: 15, weight: .semibold).monospacedDigit())
                                .bojiOnChange(of: customGoalText) { _, val in
                                    let trimmed = val.trimmingCharacters(in: .whitespaces)
                                    if trimmed.isEmpty {
                                        goalMl = 0
                                    } else if let n = Int(trimmed), (0...99999).contains(n) {
                                        goalMl = n
                                    }
                                }
                            Text("ml")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(BojiColor.textTertiary)
                        }
                        .padding(.horizontal, 14)
                        .frame(height: 42)
                        .background(BojiColor.inputSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .transition(.opacity)
                    }

                    // 完整无裁切排布：上方整行体重智能推荐 + 下方均分四格常用档位
                    VStack(spacing: 8) {
                        let recOn = goalMl == recommendedWater
                        Button {
                            BojiHaptics.selection()
                            goalMl = recommendedWater
                            customGoalText = String(recommendedWater)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: recOn ? "checkmark.circle.fill" : "sparkles")
                                    .font(.system(size: 13, weight: .semibold))
                                Text(effectiveWeightKg.map { "按体重 \(Int($0.rounded())) kg 推荐 \(recommendedWater) ml" } ?? "推荐每日 \(recommendedWater) ml")
                                    .font(.system(size: 13.5, weight: .semibold).monospacedDigit())
                                Spacer(minLength: 0)
                            }
                            .foregroundStyle(BojiColor.timerAccent)
                            .padding(.horizontal, 13)
                            .frame(height: 38)
                            .background(
                                BojiColor.timerAccentSoft.opacity(recOn ? (scheme == .dark ? 0.24 : 0.18) : (scheme == .dark ? 0.12 : 0.08)),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(recOn ? BojiColor.timerAccent : Color.clear, lineWidth: 1.2)
                            )
                        }
                        .buttonStyle(.bojiTap)

                        HStack(spacing: 8) {
                            ForEach(presetGoals, id: \.self) { val in
                                let on = goalMl == val
                                Button {
                                    BojiHaptics.selection()
                                    goalMl = val
                                    customGoalText = String(val)
                                } label: {
                                    Text("\(val)")
                                        .font(.system(size: 13, weight: on ? .semibold : .medium).monospacedDigit())
                                        .foregroundStyle(on ? BojiColor.timerAccent : BojiColor.textPrimary)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                        .frame(maxWidth: .infinity, minHeight: 36)
                                        .background(
                                            on ? BojiColor.timerAccentSoft.opacity(scheme == .dark ? 0.22 : 0.16) : BojiColor.inputSurface,
                                            in: Capsule()
                                        )
                                        .overlay(
                                            Capsule()
                                                .strokeBorder(on ? BojiColor.timerAccent : Color.clear, lineWidth: 1.2)
                                        )
                                        .contentShape(Capsule())
                                }
                                .buttonStyle(.bojiTap)
                            }

                            let off = goalMl == 0
                            Button {
                                BojiHaptics.selection()
                                goalMl = 0
                                customGoalText = ""
                            } label: {
                                Text("不设目标")
                                    .font(.system(size: 12.5, weight: off ? .semibold : .medium))
                                    .foregroundStyle(off ? BojiColor.timerAccent : BojiColor.textSecondary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                                    .frame(maxWidth: .infinity, minHeight: 36)
                                    .background(
                                        off ? BojiColor.timerAccentSoft.opacity(scheme == .dark ? 0.22 : 0.16) : BojiColor.inputSurface,
                                        in: Capsule()
                                    )
                                    .overlay(
                                        Capsule()
                                            .strokeBorder(off ? BojiColor.timerAccent : Color.clear, lineWidth: 1.2)
                                    )
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.bojiTap)
                        }
                    }
                }
                .padding(18)
                .bojiDS3Card()

                // 2. 默认快捷杯量（轻量品牌雾蓝选中态，告别平涂死黑块）
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("默认快捷杯量")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                        Spacer()
                        Text("卡片与底部胶囊点一下增加")
                            .font(.system(size: 11))
                            .foregroundStyle(BojiColor.textTertiary)
                    }

                    HStack(spacing: 6) {
                        ForEach(Self.standardCups, id: \.self) { n in
                            let on = cup == n && !showCustomCupField
                            Button {
                                BojiHaptics.selection()
                                withAnimation(.bojiSnappy) {
                                    cup = n
                                    showCustomCupField = false
                                }
                            } label: {
                                Text("\(n)")
                                    .font(.system(size: 13, weight: on ? .semibold : .medium).monospacedDigit())
                                    .foregroundStyle(on ? BojiColor.timerAccent : BojiColor.textPrimary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                    .frame(maxWidth: .infinity, minHeight: 36)
                                    .background(
                                        on ? BojiColor.timerAccentSoft.opacity(scheme == .dark ? 0.22 : 0.16) : BojiColor.inputSurface,
                                        in: Capsule()
                                    )
                                    .overlay(
                                        Capsule()
                                            .strokeBorder(on ? BojiColor.timerAccent : Color.clear, lineWidth: 1.2)
                                    )
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.bojiTap)
                        }

                        let customActive = showCustomCupField || !Self.standardCups.contains(cup)
                        Button {
                            BojiHaptics.selection()
                            withAnimation(.bojiSnappy) { showCustomCupField.toggle() }
                        } label: {
                            Text("自定义")
                                .font(.system(size: 13, weight: customActive ? .semibold : .medium))
                                .foregroundStyle(customActive ? BojiColor.timerAccent : BojiColor.textSecondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .frame(maxWidth: .infinity, minHeight: 36)
                                .background(
                                    customActive ? BojiColor.timerAccentSoft.opacity(scheme == .dark ? 0.22 : 0.16) : BojiColor.inputSurface,
                                    in: Capsule()
                                )
                                .overlay(
                                    Capsule()
                                        .strokeBorder(customActive ? BojiColor.timerAccent : Color.clear, lineWidth: 1.2)
                                )
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.bojiTap)
                    }

                    if showCustomCupField {
                        HStack {
                            Text("自定义杯量")
                                .font(.system(size: 13))
                                .foregroundStyle(BojiColor.textSecondary)
                            Spacer()
                            TextField("250", text: $cup)
                                .multilineTextAlignment(.trailing)
                                .keyboardType(.numberPad)
                                .font(.system(size: 15, weight: .semibold).monospacedDigit())
                            Text("ml")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(BojiColor.textTertiary)
                        }
                        .padding(.horizontal, 14)
                        .frame(height: 42)
                        .background(BojiColor.inputSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .transition(.opacity)
                    }
                }
                .padding(18)
                .bojiDS3Card()

                // 3. 提醒、Apple 健康同步与显示（全量原生绿色 Toggle）
                VStack(alignment: .leading, spacing: 12) {
                    Toggle("每日饮水提醒", isOn: $plan.remindWater)
                        .font(.system(size: 15, weight: .medium))

                    if plan.remindWater {
                        DatePicker("提醒时间", selection: minuteBinding218($plan.reminderMinute), displayedComponents: .hourAndMinute)
                            .font(.system(size: 15))
                        if notifications.authorizationStatus == .denied {
                            Text("系统通知未开启，请在 iOS 设置中允许通知。")
                                .font(.system(size: 11))
                                .foregroundStyle(BojiSemantic.warning)
                        }
                    }

                    Rectangle()
                        .fill(BojiColor.listDivider)
                        .frame(height: ListMetrics.hairline)

                    HStack(spacing: 6) {
                        Image(systemName: "heart.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(BojiColor.heartPulse)
                        Text("Apple 健康同步")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(BojiColor.textSecondary)
                    }

                    WaterHealthSettings218(owner: owner)
                }
                .padding(18)
                .bojiDS3Card()

                if let error {
                    Text(error)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(BojiSemantic.danger)
                        .padding(.horizontal, 4)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
        .background(BojiColor.pageBackground.ignoresSafeArea())
        .navigationTitle("饮水设置")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") { save() }
                    .fontWeight(.semibold)
                    .disabled(saving)
                    .accessibilityIdentifier("water-save218")
            }
        }
        .interactiveDismissDisabled(saving)
        .alert("暂未保存", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("知道了") { error = nil }
        } message: {
            Text(error ?? "")
        }
    }

    private func save() {
        let cupText = cup.trimmingCharacters(in: .whitespaces)
        var resolvedGoal = goalMl
        if showCustomGoalField {
            let trimmedGoal = customGoalText.trimmingCharacters(in: .whitespaces)
            if trimmedGoal.isEmpty {
                resolvedGoal = 0
            } else if let parsed = Int(trimmedGoal), (0...99999).contains(parsed) {
                resolvedGoal = parsed
            } else {
                error = "每日目标请填写 0–99999 ml 的整数，或留空表示不设目标。"
                return
            }
        }
        guard !saving, let cupValue = Int(cupText), (1...9999).contains(cupValue),
              (0...99999).contains(resolvedGoal) else {
            error = "杯量请输入 1–9999 ml，目标不超过 99999 ml。"
            return
        }
        var draft = plan
        draft.cup = cupValue
        draft.goal = resolvedGoal
        draft.showWater = true
        guard draft.valid else {
            error = "参数无效，请核对后重试。"
            return
        }
        guard store.saveDietPlan218(draft, owner: owner, original: initial, day: key) else {
            error = store.message ?? "未保存，请重试。"
            return
        }
        saving = true
        BojiHaptics.success()
        notifications.syncMealReminders(days: store.state.days)
        if draft.remindWater && notifications.authorizationStatus == .notDetermined {
            let service = notifications
            Task { await service.requestAuthorization() }
        }
        dismiss()
    }
}

// MARK: - 共享辅助子组件

private func minuteBinding218(_ minutes: Binding<Int>) -> Binding<Date> {
    let anchor = ClubDates.date(fromKey: "2024-01-15") ?? Date()
    return Binding(
        get: { DietClock218.time(minutes.wrappedValue, on: anchor) ?? anchor },
        set: { minutes.wrappedValue = DietClock218.minute($0) }
    )
}

/// 24 小时可视化进食窗口时间条（带太阳 / 月亮刻度图例，支持跨夜双段渲染）。
private struct DietDayTimelinePreview218: View {
    let slot: EatingSlot218
    var tint: Color = BojiColor.timerAccent
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                let w = max(1, geo.size.width)
                let startFrac = Double(slot.start) / 1440.0
                let endFrac = Double(slot.end) / 1440.0
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(BojiColor.textPrimary.opacity(scheme == .dark ? 0.14 : 0.08))
                    if slot.valid {
                        if slot.end > slot.start {
                            Capsule()
                                .fill(LinearGradient(colors: [tint.opacity(0.72), tint], startPoint: .leading, endPoint: .trailing))
                                .frame(width: max(6, w * (endFrac - startFrac)))
                                .offset(x: w * startFrac)
                        } else {
                            Capsule()
                                .fill(tint)
                                .frame(width: max(6, w * (1.0 - startFrac)))
                                .offset(x: w * startFrac)
                            Capsule()
                                .fill(tint)
                                .frame(width: max(6, w * endFrac))
                        }
                    }
                }
            }
            .frame(height: 8)

            HStack {
                Text("00:00")
                Spacer()
                Text("06:00")
                Spacer()
                Text("12:00")
                Spacer()
                Text("18:00")
                Spacer()
                Text("24:00")
            }
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(BojiColor.textTertiary)
        }
    }
}

private struct EatingEditor218: View {
    let title: String
    @Binding var slot: EatingSlot218

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                Spacer()
                Text(slot.durationSummary)
                    .font(.system(size: 11))
                    .foregroundStyle(BojiColor.textTertiary)
            }

            VStack(spacing: 0) {
                HStack {
                    Text("第一餐开始")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(BojiColor.textSecondary)
                    Spacer()
                    DatePicker("第一餐开始", selection: minuteBinding218($slot.start), displayedComponents: .hourAndMinute)
                        .labelsHidden()
                }
                .padding(.vertical, 4)

                Rectangle()
                    .fill(BojiColor.listDivider)
                    .frame(height: ListMetrics.hairline)

                HStack {
                    Text(slot.end < slot.start ? "最后一餐（次日）" : "最后一餐结束")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(BojiColor.textSecondary)
                    Spacer()
                    DatePicker("最后一餐结束", selection: minuteBinding218($slot.end), displayedComponents: .hourAndMinute)
                        .labelsHidden()
                }
                .padding(.vertical, 4)
            }

            if !slot.valid {
                Text("开始和结束时间不能相同")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(BojiSemantic.danger)
            }
        }
        .padding(12)
        .background(BojiColor.inputSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

private struct WaterHealthSettings218: View {
    let owner: Int
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var link = WaterHealth218.shared

    private func binding(_ write: Bool) -> Binding<Bool> {
        Binding(get: { link.enabled(owner, write: write) }, set: { on in
            Task { await link.configure(store, id: owner, write: write, on: on) }
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("读取其他 App 饮水", isOn: binding(false))
                .font(.system(size: 15))

            Toggle("写入 Apple 健康", isOn: binding(true))
                .font(.system(size: 15))

            if link.enabled(owner, write: true) || link.enabled(owner, write: false) {
                Rectangle()
                    .fill(BojiColor.listDivider)
                    .frame(height: ListMetrics.hairline)

                Button {
                    BojiHaptics.tick()
                    link.refresh(store)
                } label: {
                    HStack(spacing: 8) {
                        if link.working {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 14, weight: .semibold))
                        }
                        Text(link.working ? "正在同步…" : "立即同步健康饮水")
                            .font(.system(size: 15, weight: .medium))
                        Spacer()
                    }
                    .foregroundStyle(link.working ? BojiColor.textTertiary : BojiColor.timerAccent)
                    .frame(minHeight: 34)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(link.working)
            }

            if !link.status.isEmpty {
                Text(link.status)
                    .font(.system(size: 11))
                    .foregroundStyle(BojiColor.textSecondary)
            }
        }
        .disabled(link.authorizing)
    }
}

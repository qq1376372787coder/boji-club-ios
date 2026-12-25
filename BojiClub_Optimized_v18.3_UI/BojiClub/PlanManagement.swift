import SwiftUI
import UIKit
import AudioToolbox
import AVFoundation

private enum PlanCreationDestination: Identifiable {
    case freeLibrary
    /// v13 #12：预览载荷直接随路由枚举携带，消除 @State(prepPack) 与 @State(destination) 分离赋值时的空白竞态。
    case preWorkoutPreview(pack: ManualPlanTemplate? = nil, library: [LibraryExercise]? = nil)
    case run, cardio, planPack, ai, repeated

    var id: String {
        switch self {
        case .freeLibrary: return "freeLibrary"
        case .preWorkoutPreview(let pack, let library):
            if let pack { return "preWorkoutPreview-pack-" + pack.id.uuidString }
            if let library { return "preWorkoutPreview-lib-" + library.map(\.id).joined(separator: ",") }
            return "preWorkoutPreview-day"
        case .run: return "run"
        case .cardio: return "cardio"
        case .planPack: return "planPack"
        case .ai: return "ai"
        case .repeated: return "repeated"
        }
    }
}

// BUILD182 #20：原来这里是现场合成正弦波的 BojiCountdownAudioEngine，已换成 BojiCountdown182.swift 里预先合成的马林巴音。


struct PlanCreationSheet: View {
    let date: Date
    var onOpenWorkout: (() -> Void)? = nil
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var destination: PlanCreationDestination?
    @State private var librarySelection: [LibraryExercise] = []
    /// #18：子页面（训前预览 / 训练包 / 选动作）要求「收起整个建训面板」时先记下来，
    /// 等子 sheet 真正收完（onDismiss）再收本页、再通知外层开训练页。
    /// 原来在同一帧里「子 sheet 置 nil + 本页 dismiss()」两次退场叠在一起，第二次 dismiss 常被系统丢掉：
    /// 建训面板残留在屏幕上 → 外层一直等不到「sheet 全部收完」→ 倒计时结束后进不了记录组数页，
    /// 新开的那一场也因为没有打开过训练页而像是「消失了」。
    @State private var closeAfterChild = false
    @State private var openWorkoutAfterChild = false
    /// BUILD187 #2：训练包 / 「最近练过」进训前准备时带上它：只预览，开练才写入当天。其它路径进训前准备前都清空。
    @State private var prepPack: ManualPlanTemplate?
    /// BUILD188 #1：「挑选动作开练」也先预览：选中的动作只放进训前准备的草稿，开练（倒计时 GO）或「加到某天」时才写入。
    @State private var prepLibrary: [LibraryExercise]?
    /// BUILD188 #1：从动作库进的预览，直接关掉时回到动作库（已勾选的动作还在）。
    @State private var returnToLibraryAfterPreview = false
    /// BUILD188 #6：训练包列表里选中的包。先收训练包列表，等它退场完（onDismiss）再打开训前准备，
    /// 不在同一个 sheet 里直接换内容（换内容时训前准备偶尔拿不到动作）。
    @State private var queuedPrepPack: ManualPlanTemplate?
    /// BUILD191 #1：「挑选动作开练」也走同一条路径：先收动作库，等它退场完（onDismiss）再打开训前准备。
    /// 原来在同一个 sheet 里把 .freeLibrary 直接换成 .preWorkoutPreview，草稿偶尔是空的（返回再进才有动作）。
    @State private var queuedPrepLibrary: [LibraryExercise]?
    /// BUILD195 #4：训前准备直接叠在动作库 / 训练包列表上面弹出，不再「先关一个弹窗、马上开另一个」。
    /// 原来关动作库（带放大转场）的回调比动画结束早，紧接着开训前准备时偶尔会复用上一个弹窗，拿到空的动作列表。
    /// 叠着弹出时下面那页一直在，数据通过 item 直接交给新页面；关掉预览就回到动作库，勾选还在。
    struct StackedPreview195: Identifiable {
        let id = UUID()
        var pack: ManualPlanTemplate?
        var library: [LibraryExercise]?
    }
    @State private var stackedPreview: StackedPreview195?
    private var isPast: Bool { ClubDates.key(date) < ClubDates.key(Date()) }

    // BUILD183 #4：训练包点一下直接进训前准备（不再有预览页）；长按菜单里编辑 / 复制 / 删除。
    @State private var editingPack: ManualPlanTemplate?
    @State private var creatingPack = false
    @State private var pendingDeletePack: ManualPlanTemplate?
    @State private var appeared = false
    @Namespace private var zoomNamespace
    @Environment(\.bojiTheme) private var theme

    /// 横向训练包：自建在前、官方精选在后，最多 8 个。
    private var carouselPacks: [ManualPlanTemplate] {
        let packs = store.syncedPlanTemplates().filter { BojiPlanPackEngine.isPack($0) }
        let custom = packs.filter { !BojiPlanPackEngine.isPreset($0) }
        let preset = packs.filter { BojiPlanPackEngine.isPreset($0) }
        return Array((custom + preset).prefix(8))
    }

    private var totalPackCount: Int {
        store.syncedPlanTemplates().filter { BojiPlanPackEngine.isPack($0) }.count
    }

    // BUILD183 #4：开始训练面板重做成深墨色「出发台」，和后面的训前准备、倒计时是一条连续的深色流程。
    // 不再推荐「今天练什么」，也不再经过训练包预览页：点训练包 / 最近练过 → 加到当天 → 直接打开训前准备。
    // 「今天的计划」只在你自己排了课表、当天有计划时出现（那是你的计划，不是推荐）。
    // 所有 destination、closeAfterChild / openWorkoutAfterChild 的收页时序保持不变。

    var body: some View {
        let rhythm = B180TrainingRhythm.make(store: store, date: date)
        let packs = carouselPacks
        return ClubNavigationStack132 {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 26) {
                    header(rhythm)
                        .b180StaggerIn(0, shown: appeared)
                    if isPast {
                        Text("请在今天或之后的日期安排训练。")
                            .font(.subheadline)
                            .foregroundStyle(BojiColor.textSecondary)
                    } else {
                        if let plan = todayPlan {
                            todayPlanCard(plan)
                                .b180StaggerIn(1, shown: appeared)
                        }
                        // BUILD185 #9：「AI 生成训练计划」「自建周计划」原来在页面最底下一行灰色小字，很难找到；
                        // 现在紧跟在力量 / 有氧两张卡下面，做成两张等宽卡。
                        VStack(spacing: 12) {
                            modeCards
                            planEntries
                        }
                        .b180StaggerIn(2, shown: appeared)
                        packSection(packs)
                            .b180StaggerIn(3, shown: appeared)
                        if !rhythm.recent.isEmpty {
                            recentSection(rhythm.recent)
                                .b180StaggerIn(4, shown: appeared)
                        }
                    }
                }
                .padding(BojiSpace.pageInset)
                .padding(.bottom, 20)
            }
            // BUILD185 #2：不再强制深色（原来是墨色底 + 白字），跟随系统浅色 / 深色。
            .foregroundStyle(BojiColor.textPrimary)
            .background { Color.appBackground.ignoresSafeArea() }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(BojiColor.textPrimary)
                    }
                    .accessibilityLabel("关闭")
                }
            }
            .sheet(item: $editingPack) { pack in
                BojiPlanPackEditor(template: pack)
                    .environment(\.clubEmbeddedNavigation132, false)
                    .environment(\.clubPushed132, false)
            }
            .sheet(isPresented: $creatingPack) {
                BojiPlanPackEditor(template: nil)
                    .environment(\.clubEmbeddedNavigation132, false)
                    .environment(\.clubPushed132, false)
            }
            .alert("删除这个训练包？", isPresented: Binding(get: { pendingDeletePack != nil }, set: { if !$0 { pendingDeletePack = nil } })) {
                Button("删除", role: .destructive) {
                    if let pack = pendingDeletePack { _ = store.deleteSyncedPlanTemplate(pack.id) }
                    pendingDeletePack = nil
                }
                Button("取消", role: .cancel) { pendingDeletePack = nil }
            } message: {
                Text("删除后仅从训练包列表移除，已记录的历史训练不受影响。")
            }
        }
        .bojiSheetBackground(Color.appBackground)
        .onAppear {
            store.ensurePresetPlanPacks()
            guard !appeared else { return }
            DispatchQueue.main.async { appeared = true }
        }
        .sheet(item: $destination, onDismiss: {
            // BUILD188 #6：训练包列表收完了，再打开这个包的训前准备。
            if let queued = queuedPrepPack, destination == nil {
                queuedPrepPack = nil
                prepLibrary = nil
                returnToLibraryAfterPreview = false
                prepPack = queued
                destination = .preWorkoutPreview(pack: queued, library: nil)
                return
            }
            // BUILD191 #1：动作库收完了，再打开选中动作的训前准备（不在同一个 sheet 里直接换内容）。
            if let queuedLibrary = queuedPrepLibrary, destination == nil {
                queuedPrepLibrary = nil
                prepPack = nil
                prepLibrary = queuedLibrary
                returnToLibraryAfterPreview = true
                destination = .preWorkoutPreview(pack: nil, library: queuedLibrary)
                return
            }
            // BUILD188 #1：动作库进来的预览被直接关掉：回到动作库，勾选保留。
            if returnToLibraryAfterPreview, destination == nil, !closeAfterChild {
                returnToLibraryAfterPreview = false
                prepLibrary = nil
                destination = .freeLibrary
                return
            }
            guard closeAfterChild else { return }
            closeAfterChild = false
            if openWorkoutAfterChild { openWorkoutAfterChild = false; onOpenWorkout?() }
            dismiss()
        }) { target in
            destinationContent(target)
        }
    }

    // MARK: 头部

    private func header(_ rhythm: B180TrainingRhythm) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Spacer()
                Text(B182Eyebrow.date(date, long: true))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(BojiColor.textSecondary)
            }
            Text(isPast ? "训练日期已过" : "开始训练")
                .font(.system(size: 28, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if !isPast {
                HStack(spacing: 7) {
                    ForEach(weekDots, id: \.key) { dot in
                        Circle()
                            .fill(dot.trained ? BojiColor.textPrimary : BojiColor.textPrimary.opacity(0.14))
                            .overlay(Circle().strokeBorder(BojiColor.textPrimary.opacity(dot.isToday ? 0.9 : 0), lineWidth: 1.2).padding(-3))
                            .frame(width: 8, height: 8)
                    }
                    Text(rhythm.weekCount > 0 ? "本周 \(rhythm.weekCount) 练" : "本周还没练")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(BojiColor.textSecondary)
                        .padding(.leading, 4)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(rhythm.weekCount > 0 ? "本周已练 \(rhythm.weekCount) 次" : "本周还没练")
            }
        }
    }

    /// 本周一到周日，每天一个小圆点：练过实心，今天外圈一道细环。只是陈述事实。
    private var weekDots: [(key: String, trained: Bool, isToday: Bool)] {
        let cal = ClubDates.calendar
        guard let week = cal.dateInterval(of: .weekOfYear, for: date) else { return [] }
        let trained = store.derived.trainedDayKeys
        return (0..<7).compactMap { offset in
            guard let day = cal.date(byAdding: .day, value: offset, to: week.start) else { return nil }
            let key = ClubDates.key(day)
            return (key, trained.contains(key), cal.isDate(day, inSameDayAs: date))
        }
    }

    // MARK: 今天的计划（只有自己排了课表才出现）

    private struct DayPlan {
        let focus: String
        let moves: Int
        let minutes: Int
    }

    private var todayPlan: DayPlan? {
        let day = store.log(for: date)
        let current = day.trainingLog
        let exercises = current.exercises.filter { !$0.sets.isEmpty }
        // BUILD196-fix 问题6(a)：原来只要 planID 非空（训练包的 pack-xxx 也非空）就认成「计划」，现在和计划页共用
        // PlanMembership 的判断。
        let fromPlan = day.planCycle != nil || !PlanMembership.plannedExercises(day, dateKey: ClubDates.key(date)).isEmpty
        guard fromPlan, !exercises.isEmpty, current.workoutSavedAt == nil else { return nil }
        let movements = BojiPlanPackEngine.blueprint(named: "今天的计划", muscleTag: "", from: exercises).movements
        let rest = UserDefaults.standard.object(forKey: "training.rest.seconds") as? Int ?? 60
        let label = B180TrainingRhythm.label(for: exercises)
        return DayPlan(focus: label.isEmpty ? "今天的训练" : label, moves: exercises.count,
                       minutes: WorkoutDurationEstimate.minutes(movements: movements, defaultRest: rest))
    }

    private func todayPlanCard(_ plan: DayPlan) -> some View {
        Button {
            BojiHaptics.tick()
            if Calendar.current.isDateInToday(date) {
                prepPack = nil
                prepLibrary = nil
                returnToLibraryAfterPreview = false
                destination = .preWorkoutPreview()
            } else {
                onOpenWorkout?()
                dismiss()
            }
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(Calendar.current.isDateInToday(date) ? "今天的计划" : "这天的计划")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(BojiColor.textSecondary)
                    Text(plan.focus)
                        .font(.system(size: 22, weight: .bold))
                        .lineLimit(1)
                    Text("\(plan.moves) 个动作  约 \(plan.minutes) 分钟")
                        .font(.system(size: 13))
                        .foregroundStyle(BojiColor.textSecondary)
                }
                Spacer(minLength: 8)
                HStack(spacing: 6) {
                    Text("开始")
                    Image(systemName: "play.fill").font(.system(size: 11, weight: .bold))
                }
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(BojiColor.invertedInk)
                .padding(.horizontal, 16)
                .frame(height: 40)
                .bojiProminentGlass(in: Capsule(), interactive: true)
            }
            .padding(16)
            .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(BojiColor.outline, lineWidth: 0.5))
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.bojiTap)
        .accessibilityIdentifier("create-todayPlan")
    }

    // MARK: 力量 / 有氧两张大卡

    private var modeCards: some View {
        HStack(spacing: 12) {
            B183ModeCard(title: "力量", subtitle: "自己挑动作", art: .barbell,
                         identifier: "create-freeLibrary") { destination = .freeLibrary }
                .b180ZoomSource("freeLibrary", in: zoomNamespace)
            B183ModeCard(title: "跑步 / 有氧", subtitle: "户外、跑步机", art: .route,
                         identifier: "create-cardio") { destination = .cardio }
        }
    }

    // MARK: 我的训练包

    private func packSection(_ packs: [ManualPlanTemplate]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("我的训练包")
                    .font(.system(size: 17, weight: .bold))
                Spacer()
                Button("新建") { BojiHaptics.tick(); creatingPack = true }
                Button("全部") { BojiHaptics.tick(); destination = .planPack }
                    .accessibilityIdentifier("create-planPack")
                    .padding(.leading, 14)
            }
            .font(.system(size: 13, weight: .semibold))
            .buttonStyle(.bojiTap)
            .foregroundStyle(BojiColor.textSecondary)
            if packs.isEmpty {
                Button {
                    BojiHaptics.tick()
                    creatingPack = true
                } label: {
                    Label("新建第一个训练包", systemImage: "plus")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 64)
                        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.bojiTap)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(packs) { pack in
                            BojiPackPosterCard(pack: pack, width: 132) { startPack(pack) }
                                .contextMenu { packMenu(pack) }
                        }
                    }
                    .bojiScrollTargets()
                }
                .bojiAligned()
                .bojiMargins(.horizontal, BojiSpace.pageInset)
                .padding(.horizontal, -BojiSpace.pageInset)
            }
        }
    }

    @ViewBuilder
    private func packMenu(_ pack: ManualPlanTemplate) -> some View {
        let isPreset = BojiPlanPackEngine.isPreset(pack)
        Button { startPack(pack) } label: { Label("预览并准备开练", systemImage: "play.fill") }
        Button { addPackDirectly(pack) } label: {
            Label(Calendar.current.isDateInToday(date) ? "直接加到今天" : "直接加到\(ClubDates.label(date, format: "M月d日"))", systemImage: "calendar.badge.plus")
        }
        if !isPreset {
            Button { editingPack = pack } label: { Label("编辑", systemImage: "pencil") }
        }
        Button {
            let forked = BojiPlanPackEngine.forkPreset(pack, title: pack.draft.title + " 副本")
            if store.saveSyncedPlanTemplate(forked) {
                BojiHaptics.success()
                editingPack = forked
            }
        } label: { Label(isPreset ? "复制一份来改" : "复制", systemImage: "plus.square.on.square") }
        if !isPreset {
            Button(role: .destructive) { pendingDeletePack = pack } label: { Label("删除", systemImage: "trash") }
        }
    }

    /// BUILD187 #2：点训练包 = 打开训前准备预览这个包，不写入当天（原来点一下就加进了今天）。
    private func startPack(_ pack: ManualPlanTemplate) {
        guard store.requireMemberWrite(.addToPlan, retry: {}) else { return }
        prepLibrary = nil
        returnToLibraryAfterPreview = false
        prepPack = pack
        destination = .preWorkoutPreview(pack: pack, library: nil)
    }

    /// 长按菜单里明确选「直接加到今天」：照旧写入，然后进训前准备（其它日期收页后打开训练页）。
    private func addPackDirectly(_ pack: ManualPlanTemplate) {
        guard store.requireMemberWrite(.addToPlan, retry: {}) else { return }
        let dayHasExercises = !store.log(for: date).trainingLog.exercises.isEmpty
        guard store.applyPlanPack(pack, on: date, mode: dayHasExercises ? .append : .replace) else { return }
        BojiHaptics.success()
        prepPack = nil
        prepLibrary = nil
        returnToLibraryAfterPreview = false
        if Calendar.current.isDateInToday(date) {
            destination = .preWorkoutPreview()
        } else {
            onOpenWorkout?()
            dismiss()
        }
    }

    // MARK: 最近练过

    private func recentSection(_ recent: [B180TrainingRhythm.RecentSession]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("最近练过")
                .font(.system(size: 17, weight: .bold))
            VStack(spacing: 0) {
                ForEach(Array(recent.enumerated()), id: \.element.id) { index, session in
                    Button {
                        BojiHaptics.tick()
                        repeatSession(session)
                    } label: {
                        HStack(spacing: 12) {
                            Text(ClubDates.label(session.date, format: "M月d日"))
                                .font(.system(size: 13, weight: .medium).monospacedDigit())
                                .foregroundStyle(BojiColor.textSecondary)
                                .frame(width: 62, alignment: .leading)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(session.label.isEmpty ? "力量训练" : session.label)
                                    .font(.system(size: 15, weight: .semibold))
                                    .lineLimit(1)
                                Text("\(session.exercises.count) 个动作，约 \(session.minutes) 分钟")
                                    .font(.system(size: 13))
                                    .foregroundStyle(BojiColor.textSecondary)
                            }
                            Spacer(minLength: 6)
                            HStack(spacing: 2) {
                                Text("再练一次")
                                Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold))
                            }
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(BojiColor.textSecondary)
                        }
                        .frame(minHeight: 58)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.bojiTap)
                    .accessibilityIdentifier(index == 0 ? "create-repeatLast" : "create-repeat-\(index)")
                    if index < recent.count - 1 {
                        Rectangle().fill(BojiColor.divider).frame(height: 0.5)
                    }
                }
            }
            .padding(.horizontal, 14)
            .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
    }

    /// BUILD185 #9：两张等宽卡，跟在力量 / 有氧下面。
    private var planEntries: some View {
        HStack(spacing: 12) {
            planEntry(symbol: "sparkles", title: "AI 生成训练计划", detail: "按目标自动安排",
                      identifier: "create-ai") { destination = .ai }
            planEntry(symbol: "calendar.badge.plus", title: "编排计划", detail: "按星期、练几休几或分化循环",
                      identifier: "create-repeated") { destination = .repeated }
        }
    }

    private func planEntry(symbol: String, title: String, detail: String, identifier: String, action: @escaping () -> Void) -> some View {
        Button {
            BojiHaptics.tick()
            action()
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(BojiColor.textPrimary)
                    .frame(width: 36, height: 36)
                    .background(BojiColor.subtleSurface, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Text(detail)
                        .font(.system(size: 13))
                        .foregroundStyle(BojiColor.textSecondary)
                        .lineLimit(1)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(BojiColor.outline, lineWidth: 0.5))
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.bojiTap)
        .accessibilityIdentifier(identifier)
    }



    /// 「最近练过」某一场：把那一场的力量动作（含当时的重量、次数、组间休息）按训练包的同一条路径加到当天。
    private func repeatSession(_ session: B180TrainingRhythm.RecentSession) {
        guard store.requireMemberWrite(.addToPlan, retry: {}) else { return }
        let name = session.label.isEmpty ? "再练一次" : "再练一次 " + session.label
        let blueprint = BojiPlanPackEngine.blueprint(named: name, muscleTag: session.label, from: session.exercises)
        let template = BojiPlanPackEngine.template(from: blueprint)
        // BUILD187 #2：和训练包一样，先预览，开练时才写入当天。
        prepLibrary = nil
        returnToLibraryAfterPreview = false
        prepPack = template
        destination = .preWorkoutPreview(pack: template, library: nil)
    }

    /// iOS 18 起「自由力量」的动作库从卡片放大出来；其它页面保持系统默认弹出（有氧页带中等高度，不适合放大转场）。
    @ViewBuilder private func destinationContent(_ target: PlanCreationDestination) -> some View {
        if case .freeLibrary = target {
            destinationBody(target)
                .b180ZoomTransition("freeLibrary", in: zoomNamespace)
        } else {
            destinationBody(target)
        }
    }

    /// 「挑选动作开练」提交。BUILD188 #1：原来这里直接 `store.addExercises` 写进当天，只点了「预览开练」日历里就有了。
    /// 现在和训练包一样：选中的动作交给训前准备当草稿，今天按住开始、倒计时走到 GO 才写入；
    /// 其它日期点「加到某天」才写入。直接关掉预览什么都不改，并回到动作库（勾选保留）。
    private func commitFreeLibrary() {
        let picked = librarySelection
        guard !picked.isEmpty else { destination = nil; return }
        guard store.requireMemberWrite(.addToPlan, retry: {}) else { return }
        // BUILD195 #4：训前准备叠在动作库上面弹出（动作库不关）。
        prepPack = nil
        prepLibrary = nil
        returnToLibraryAfterPreview = false
        stackedPreview = StackedPreview195(library: picked)
    }

    /// BUILD195 #4：叠在动作库 / 训练包列表上面的训前准备。
    @ViewBuilder private func stackedPreviewSheet(_ item: StackedPreview195) -> some View {
        BojiWorkoutPreviewSheet(date: date, pendingPack: item.pack, pendingLibrary: item.library,
                                customExercises: store.customExercises,
                                dayExerciseCount: store.log(for: date).trainingLog.exercises.count,
                                onAddedForAnotherDay: {
            // 其它日期点「加到某天」：预览自己会收页；收完后把下面的动作库 / 训练包列表也收掉，再收本页并打开训练页。
            librarySelection = []
            openWorkoutAfterChild = true
            closeAfterChild = true
        }) {
            librarySelection = []
            closeAfterChild = true
            stackedPreview = nil
        }
    }

    /// 叠着的训前准备收完：要收整个建训面板时，先收下面那一页（它的 onDismiss 再收本页）。
    private func stackedPreviewDismissed() {
        if closeAfterChild { destination = nil }
    }

    /// 训前准备每次都按「预览的是什么」新建视图，不复用上一次的草稿状态（BUILD188 #6）。
    private var previewIdentity: String {
        if let prepPack { return "pack-" + prepPack.id.uuidString }
        if let prepLibrary { return "library-" + prepLibrary.map(\.id).joined(separator: ",") }
        return "day-" + ClubDates.key(date)
    }

    @ViewBuilder private func destinationBody(_ target: PlanCreationDestination) -> some View {
            switch target {
            case .freeLibrary:
                NavigationStack {
                    ExerciseLibraryView(
                        date: date,
                        selectionAction: { item in
                            if let idx = librarySelection.firstIndex(where: { $0.id == item.id }) {
                                librarySelection.remove(at: idx)
                            } else {
                                librarySelection.append(item)
                            }
                            BojiHaptics.light()
                        },
                        selectedIDs: Set(librarySelection.map(\.id)),
                        // BUILD183 #16：底部托盘的「加入训练 →」和右上角按钮走同一条路径。
                        trayCommit: B183LibraryCommit(title: "预览开练") { commitFreeLibrary() },
                        added: { destination = nil }
                    )
                    .navigationTitle("挑选动作开练")
                    .navigationBarTitleDisplayMode(.inline)
                    .sheet(item: $stackedPreview, onDismiss: stackedPreviewDismissed) { item in stackedPreviewSheet(item) }
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("取消") {
                                librarySelection = []
                                destination = nil
                            }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button(librarySelection.isEmpty ? "下一步" : "预览开练 (\(librarySelection.count))") {
                                commitFreeLibrary()
                            }
                            .disabled(librarySelection.isEmpty)
                            .fontWeight(.semibold)
                        }
                    }
                }
            case .preWorkoutPreview(let routedPack, let routedLibrary):
                let activePack = routedPack ?? prepPack
                let activeLibrary = routedLibrary ?? prepLibrary
                BojiWorkoutPreviewSheet(date: date, pendingPack: activePack, pendingLibrary: activeLibrary,
                                        customExercises: store.customExercises,
                                        dayExerciseCount: store.log(for: date).trainingLog.exercises.count,
                                        onAddedForAnotherDay: {
                    // 其它日期点「加到某天」：预览自己会收页，收完后本页也收起并打开训练页。
                    returnToLibraryAfterPreview = false
                    librarySelection = []
                    openWorkoutAfterChild = true
                    closeAfterChild = true
                }) {
                    // BUILD170：训练页由 ClubAIShell 收到 .clubAIStartTraining 后、等 sheet 全部收完再打开；
                    // 这里只收页，不再调 onOpenWorkout（它会在 sheet 退场途中再抢一次呈现位）。
                    returnToLibraryAfterPreview = false
                    librarySelection = []
                    closeAfterChild = true
                    destination = nil
                }
                .id(target.id)
                .environment(\.clubEmbeddedNavigation132, false)
                .environment(\.clubPushed132, false)
            case .run:
                BojiRunLaunchSheet(targetDate: date)
            case .cardio:
                AddCardioSheet(date: date, onRunSelected: {
                    destination = .run
                }, onAdded: {
                    // BUILD168 P0-1：有氧在自己的全屏页里已经保存并展示过完成页，
                    // 这里再调 onOpenWorkout 会让外层在 onDismiss 后打开 WorkoutView，
                    // 而当天 activeWorkoutSessionID 已指向刚结束的有氧场次，
                    // 用户看到的就是「关掉完成页又进了记录组数的保存页」。只收页即可。
                    // #18：同样改为子 sheet 收完再收本页。
                    closeAfterChild = true
                    destination = nil
                })
            case .ai:
                PlanView(date: date, onPlanApplied: { dismiss() })
            case .repeated:
                BojiPlanWorkbench197(startDate: date, onSaved: { dismiss() })
            case .planPack:
                BojiPlanPackSheet(date: date, dismissesItself: false, onChoosePack: { pack in
                    // BUILD187 #2：选中训练包 → 训前准备预览（任何日期都先预览，不直接写入）。
                    // BUILD195 #4：训前准备叠在训练包列表上面弹出，不再先关列表再开。
                    stackedPreview = StackedPreview195(pack: pack)
                })
                .environment(\.clubEmbeddedNavigation132, false)
                .environment(\.clubPushed132, false)
                .sheet(item: $stackedPreview, onDismiss: stackedPreviewDismissed) { item in
                    stackedPreviewSheet(item)
                        .environment(\.clubEmbeddedNavigation132, false)
                        .environment(\.clubPushed132, false)
                }
            }
    }
}

// MARK: - 统一训前预览页（动作图 + 预估时长/消耗 + 真实可用 Watch/AirPods 开关 + 3 秒震动音效倒计时）

struct BojiWorkoutPreviewSheet: View {
    let date: Date
    /// BUILD187 #2：从训练包 / 「最近练过」进来时传入。这时页面只是预览：动作放在本页的草稿里，
    /// 按住「开始训练」（其它日期点「加到某天」）那一刻才写进当天；直接关掉什么都不改。
    let pendingPack: ManualPlanTemplate?
    /// BUILD188 #1：从「挑选动作开练」进来时传入选中的动作，和训练包一样只是预览草稿。
    let pendingLibrary: [LibraryExercise]?
    /// 预览的不是今天：点「加到某天」写入后调用（外层收页后打开训练页）。
    var onAddedForAnotherDay: (() -> Void)?
    var onStartConfirmed: () -> Void

    init(date: Date, pendingPack: ManualPlanTemplate? = nil, pendingLibrary: [LibraryExercise]? = nil,
         customExercises: [CustomExercise] = [], dayExerciseCount: Int = 0,
         onAddedForAnotherDay: (() -> Void)? = nil, onStartConfirmed: @escaping () -> Void) {
        self.date = date
        self.pendingPack = pendingPack
        self.pendingLibrary = (pendingLibrary?.isEmpty == false) ? pendingLibrary : nil
        self.onAddedForAnotherDay = onAddedForAnotherDay
        self.onStartConfirmed = onStartConfirmed
        // BUILD191 #1：动作库来的预览也在 init 里直接生成草稿，不再依赖 onAppear 补（sheet 换内容时 onAppear 不可靠）。
        let initialDraft: [Exercise]
        if let pendingPack {
            initialDraft = Self.draftExercises(from: pendingPack)
        } else if let library = self.pendingLibrary {
            let room = max(0, 30 - dayExerciseCount)
            initialDraft = Self.libraryDraft(Array(library.prefix(room)), tag: nil, customExercises: customExercises)
        } else {
            initialDraft = []
        }
        _draft = State(initialValue: initialDraft)
    }

    /// 训练包 → 预览草稿（还没有场次，写入时再挂到当天的场次上）。
    static func draftExercises(from pack: ManualPlanTemplate) -> [Exercise] {
        BojiPlanPackEngine.exercises(
            from: BojiPlanPackEngine.movements(from: pack),
            sessionID: nil,
            planID: "pack-\(pack.id.uuidString.lowercased())"
        )
    }

    @Environment(\.bojiTheme) private var theme
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var watchSync: BojiWatchSyncService
    @EnvironmentObject private var airpods: BojiAirPodsMotionService
    @Environment(\.dismiss) private var dismiss

    @State private var countdownValue: Int? = nil
    @State private var countdownGo: Bool = false
    @State private var countdownTask: Task<Void, Never>?
    /// 倒计时全屏层收完再去开训练页。顺序不能反：全屏层还在退场时收 sheet，
    /// 两个 modal 会抢同一个 presenter，表现就是「倒计时结束什么都没发生」。
    @State private var pendingStartAfterCountdown = false
    @State private var showLibrary = false
    @State private var librarySelection: [LibraryExercise] = []
    @State private var editingSourcePack: ManualPlanTemplate?
    @State private var showSaveAsPack = false
    /// BUILD191 #12：⋯ 菜单里的「删除」（训练包分享已下线）。
    @State private var deletingSourcePack: ManualPlanTemplate?
    /// BUILD191 #5：训练包查看页的入场动画、动作上次最好成绩（按动作名）。
    @State private var heroAppeared = false
    @State private var lastBest: [String: Double] = [:]
    @Environment(\.accessibilityReduceMotion) private var reduceMotionPreview
    @AppStorage("training.rest.seconds") private var restSeconds = 60
    @AppStorage("training.rest.smartEnabled") private var smartRestEnabled = true
    @State private var draft: [Exercise]
    /// 预览时调过顺序：当天已有动作 + 草稿的完整顺序（写入后按它重排）。
    @State private var pendingOrder: [UUID]?
    @State private var committed = false

    /// 还在预览、没写进当天。
    private var isPending: Bool { (pendingPack != nil || pendingLibrary != nil) && !committed }
    private var isToday: Bool { ClubDates.calendar.isDateInToday(date) }

    private var exercises: [Exercise] {
        let log = store.log(for: date).trainingLog
        // v11 #14：当前场次已保存（例如刚结束一场跑步），预览新训练包/自选动作时不带入已保存场次的旧动作。
        let day = (isPending && log.workoutSavedAt != nil) ? [] : log.exercises
        guard isPending else { return day }
        let combined = day + draft
        guard let order = pendingOrder else { return combined }
        let rank = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
        return combined.sorted { (rank[$0.id] ?? Int.max) < (rank[$1.id] ?? Int.max) }
    }

    /// 今天的动作来自哪个训练包（套用时 planID 记成 pack-<id>）。
    private var sourcePack: ManualPlanTemplate? {
        if isPending, let pendingPack {
            return store.syncedPlanTemplates().first { $0.id == pendingPack.id } ?? pendingPack
        }
        let tags = Set(exercises.compactMap(\.planID).filter { $0.hasPrefix("pack-") })
        guard tags.count == 1, let tag = tags.first else { return nil }
        return store.syncedPlanTemplates().first { "pack-\($0.id.uuidString.lowercased())" == tag }
    }

    /// BUILD191 #12：来源训练包是不是「我自己的」（已同步到我的训练包、且不是预设包）。
    private var ownSourcePack: ManualPlanTemplate? {
        guard let pack = sourcePack, !BojiPlanPackEngine.isPreset(pack),
              store.syncedPlanTemplates().contains(where: { $0.id == pack.id }) else { return nil }
        return pack
    }

    /// 当天已经有动作（不是预览草稿），可以「另存为新训练包」。
    private var canSaveDayAsPack: Bool { !isPending && !exercises.isEmpty }

    /// ⋯ 里至少有一项可用时才显示按钮。
    private var hasMoreMenu: Bool { sourcePack != nil || canSaveDayAsPack }

    /// BUILD191 #12：⋯ 菜单（训练包分享已下线）。
    /// - 自己的包：编辑（含重命名、换封面）、复制一份、删除（二次确认）；
    /// - 预设包：复制为我的训练包；
    /// - 当天已经有动作：另存为新训练包。
    @ViewBuilder private var moreMenuItems: some View {
        if let pack = ownSourcePack {
            Section(pack.draft.title) {
                Button { editingSourcePack = pack } label: { Label("编辑训练包", systemImage: "pencil") }
                Button { editingSourcePack = pack } label: { Label("重命名 / 更换封面", systemImage: "character.cursor.ibeam") }
                Button { copySourcePack(pack) } label: { Label("复制一份", systemImage: "plus.square.on.square") }
            }
            Section {
                Button(role: .destructive) { deletingSourcePack = pack } label: { Label("删除训练包", systemImage: "trash") }
            }
        } else if let pack = sourcePack {
            Section(pack.draft.title) {
                Button { copySourcePack(pack) } label: { Label("复制为我的训练包", systemImage: "plus.square.on.square") }
            }
        }
        if canSaveDayAsPack {
            Section {
                Button { showSaveAsPack = true } label: { Label("另存为新训练包", systemImage: "square.and.arrow.down") }
            }
        }
    }

    /// 复制一份到「我的训练包」并直接打开编辑（预设包 / 别人分享的包也走这里）。
    private func copySourcePack(_ pack: ManualPlanTemplate) {
        let forked = BojiPlanPackEngine.forkPreset(pack, title: pack.draft.title + " 副本")
        guard store.saveSyncedPlanTemplate(forked) else { return }
        BojiHaptics.success()
        store.message = "已复制到「我的训练包」"
        editingSourcePack = forked
    }

    /// 倒计时进行中/GO 期间为真。只由倒计时自己开合，外部不会直接改。
    private var countdownPresented: Binding<Bool> {
        Binding(
            get: { countdownValue != nil || countdownGo },
            set: { _ in }
        )
    }

    /// 让用户在开练前就知道今天大概会歇多久、凭什么。
    private var smartRestSubtitle: String {
        guard smartRestEnabled else { return "每组固定休息 \(restSeconds > 0 ? restSeconds : 60) 秒" }
        guard let first = exercises.first(where: { $0.sets.contains { !$0.validCompletion } }) ?? exercises.first else {
            return "按每组强度自动定休息时间"
        }
        let planned = first.restSeconds ?? (restSeconds > 0 ? restSeconds : 60)
        let seconds = store.smartRestSuggestion(for: first, plannedRest: planned)
        return "每组休息约 \(BojiSmartRest.timeText(seconds))"
    }

    private var totalSets: Int {
        exercises.reduce(0) { $0 + $1.sets.count }
    }

    /// #11：手表必须「已配对 + 已安装薄肌手表 App」才能开启自动记组。
    /// 说明：iPhone 读不到手表的「是否佩戴」状态（Apple 未开放），佩戴检测在手表端开练时提示。
    private var watchAvailable: Bool { watchSync.isSupported && watchSync.isPaired && watchSync.isWatchAppInstalled }
    private var watchUnavailableHint: String {
        if !watchSync.isSupported { return "这台设备不支持 Apple Watch" }
        if !watchSync.isPaired { return "还没配对 Apple Watch" }
        return "手表上还没装薄肌"
    }
    /// #11：AirPods 必须已连接（音频路由为耳机）且有运动权限才能开启。
    private var airpodsAvailable: Bool { airpods.isHeadphoneRouteActive && !airpods.authorizationDenied && airpods.linkState != .unauthorized && airpods.linkState != .unsupported }

    /// BUILD169：按动作逐个估算，而不是「总组数 × 2.1 分钟」（休息、计时动作都没算进去，30 分钟有氧只算 2 分钟）。
    /// 力量：每组 次数 × 3 秒 + 组间休息（最后一组不算）；计时 / 有氧：按设定时长；每换一个动作 +60 秒；开头热身 5 分钟。
    private var estimatedMinutes: Int {
        guard !exercises.isEmpty else { return 0 }
        let defaultRest = restSeconds > 0 ? restSeconds : 60
        var seconds = 5.0 * 60
        for (index, exercise) in exercises.enumerated() {
            let sets = exercise.sets
            let rest = Double(exercise.restSeconds ?? defaultRest)
            for (setIndex, set) in sets.enumerated() {
                if let duration = set.durationSeconds, duration > 0 {
                    seconds += Double(duration)
                } else {
                    seconds += Double(max(1, set.reps)) * 3
                }
                if setIndex < sets.count - 1 && !exercise.isCardioExercise { seconds += rest }
            }
            if index < exercises.count - 1 { seconds += 60 }
        }
        return max(10, Int((seconds / 60).rounded()))
    }

    /// 显示成区间：上限按 +15% 估（换器械、等器械的时间）。
    private var estimatedMinutesText: String {
        let low = estimatedMinutes
        let high = Int((Double(low) * 1.15).rounded())
        return high > low ? "\(low)–\(high)" : "\(low)"
    }

    private var estimatedCalories: Int {
        let weightKG = store.effectiveWeightKilograms() ?? (store.state.profile.weight > 30 ? store.state.profile.weight : 68.0)
        let met = exercises.allSatisfy(\.isCardioExercise) ? 7.2 : 5.2
        return max(40, Int((met * weightKG * (Double(estimatedMinutes) / 60.0)).rounded()))
    }

    var body: some View {
        ZStack {
            // BUILD182 #16：训前准备重做——深色「上场前」：一屏看完今天练什么（眉题 + 大标题 + 一行数据 + 动作清单），
            // 三个设备开关收成一行状态胶囊（说明放进长按），底部是「按住开始训练」。原来是一张张一样的玻璃卡 + 每个开关一大段说明。
            NavigationStack {
                List {
                    previewHeader
                        // BUILD191 #5：训练包查看页的封面全出血（左右上都贴边）；其它情况保持原来的边距。
                        .listRowInsets(sourcePack != nil
                                       ? EdgeInsets(top: 0, leading: 0, bottom: 8, trailing: 0)
                                       : EdgeInsets(top: 8, leading: 22, bottom: 18, trailing: 22))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)

                    ForEach(Array(exercises.enumerated()), id: \.element.id) { idx, ex in
                        previewExerciseRow(ex, index: idx + 1)
                            .listRowInsets(EdgeInsets(top: 0, leading: 22, bottom: 0, trailing: 22))
                            .listRowBackground(Color.clear)
                            .listRowSeparatorTint(BojiColor.divider)
                            .swipeActions(edge: .trailing, allowsFullSwipe: exercises.count > 1) {
                                if exercises.count > 1 {
                                    Button(role: .destructive) {
                                        BojiHaptics.tick()
                                        removeExercise(ex.id)
                                    } label: { Label("移除", systemImage: "trash") }
                                }
                            }
                    }
                    .onMove { source, destination in
                        var ids = exercises.map(\.id)
                        ids.move(fromOffsets: source, toOffset: destination)
                        BojiHaptics.selection()
                        if isPending {
                            pendingOrder = ids
                        } else {
                            _ = store.reorderExercises(orderedIDs: ids, on: date)
                            watchSync.syncPlan(from: store, on: date)
                        }
                    }

                    // BUILD188 #6：真的没有动作时不显示一片空白，告诉用户原因并给出去处。
                    if exercises.isEmpty {
                        emptyPreviewRow
                            .listRowInsets(EdgeInsets(top: 8, leading: 22, bottom: 8, trailing: 22))
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }

                    previewAssists
                        .listRowInsets(EdgeInsets(top: 22, leading: 22, bottom: 140, trailing: 22))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .background { previewBackdrop }
                .navigationTitle("")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(.hidden, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button {
                            dismiss()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(BojiColor.textPrimary)
                        }
                        .disabled(countdownValue != nil)
                        .accessibilityLabel("取消")
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            librarySelection = []
                            showLibrary = true
                        } label: {
                            Label("加动作", systemImage: "plus")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(BojiColor.textPrimary)
                        }
                    }
                    // BUILD183 #10：训练包没有单独的预览页了——编辑 / 另存放在这里的「⋯」里。
                    // BUILD191 #12：原来菜单里两项都带条件，从预设包进来时两项都不显示 = 空菜单，点了没反应。
                    // 现在按来源固定给出可用的操作；真的一项都没有时不显示按钮。
                    if hasMoreMenu {
                        ToolbarItem(placement: .primaryAction) {
                            Menu {
                                moreMenuItems
                            } label: {
                                Image(systemName: "ellipsis")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(BojiColor.textPrimary)
                                    .frame(width: 32, height: 32)
                                    .contentShape(Rectangle())
                            }
                            .disabled(countdownValue != nil)
                            .accessibilityLabel("更多")
                        }
                    }
                }
                // BUILD197-v13-fix：BojiWorkoutPreviewSheet 自己永远是 .sheet 弹出来的，但它没有重置这两个
                // 环境值；当它是从被 push 的页面（比如「我的计划」详情页）打开时，环境值会一路带进这里，
                // BojiPlanPackEditor 的 ClubNavigationStack132 会以为自己已经在导航栈里，
                // 不会再建导航栏——「训练包制作台」的标题、取消、保存全部消失。
                .sheet(item: $editingSourcePack, onDismiss: refreshDraftFromPack) { pack in
                    BojiPlanPackEditor(template: pack)
                        .environment(\.clubEmbeddedNavigation132, false)
                        .environment(\.clubPushed132, false)
                }
                .confirmationDialog("删除这个训练包？", isPresented: Binding(get: { deletingSourcePack != nil }, set: { if !$0 { deletingSourcePack = nil } }), titleVisibility: .visible) {
                    Button("删除", role: .destructive) {
                        if let pack = deletingSourcePack, store.deleteSyncedPlanTemplate(pack.id) {
                            BojiHaptics.success()
                            deletingSourcePack = nil
                            // 预览的就是这个包：包没了，预览也收起（什么都没写入当天）。
                            if isPending { dismiss() }
                        } else {
                            deletingSourcePack = nil
                        }
                    }
                    Button("取消", role: .cancel) { deletingSourcePack = nil }
                } message: {
                    Text("训练包删除后不能恢复，已经练过的记录不受影响。")
                }
                .sheet(isPresented: $showSaveAsPack) {
                    SavePlanPackSheet(date: date, sessionID: store.log(for: date).activeWorkoutSessionID)
                }
                .safeAreaInset(edge: .bottom) {
                    Group {
                        if isPending && !isToday {
                            // BUILD187 #2：预览的是别的日期：明确点一下才加进那一天。
                            Button {
                                guard commitPendingIfNeeded() else { return }
                                BojiHaptics.success()
                                onAddedForAnotherDay?()
                                dismiss()
                            } label: {
                                Text("加到\(ClubDates.label(date, format: "M月d日"))")
                            }
                            .buttonStyle(BojiCanonicalButtonStyle(kind: .primary, size: .large, fillsWidth: true))
                            .disabled(exercises.isEmpty)
                            .accessibilityIdentifier("pack-preview-add-to-day")
                        } else {
                            BojiHoldToStartButton(
                                title: "按住  开始训练",
                                accent: theme.accent,
                                enabled: !exercises.isEmpty && countdownValue == nil
                            ) {
                                // BUILD188 #1：按住只做会员检查；倒计时走到 GO 那一刻才把预览草稿写进今天，
                                // 倒计时中途退出当天什么都不变。
                                if isPending {
                                    guard store.requireMemberWrite(.addToPlan, retry: {}) else { return }
                                }
                                startThreeSecondCountdown()
                            }
                        }
                    }
                    .padding(.horizontal, 22)
                    .padding(.top, 14)
                    .padding(.bottom, 10)
                    .background {
                        LinearGradient(colors: [Color.appBackground.opacity(0), Color.appBackground],
                                       startPoint: .top, endPoint: .center)
                            .ignoresSafeArea()
                    }
                }
                .onAppear {
                    BojiCountdownSound.shared.prepare()
                    BojiCountdownHaptics.shared.prepare()
                    fillDraftIfNeeded()
                }
                // BUILD191 #1：再兜一次底（视图出现后下一拍再检查草稿），并提示超出 30 个动作上限。
                .task {
                    fillDraftIfNeeded()
                    // BUILD191 #5：动作行里的「上次最好」。
                    rebuildLastBest()
                    if let pendingLibrary, isPending {
                        let room = max(0, 30 - store.log(for: date).trainingLog.exercises.count)
                        if pendingLibrary.count > room {
                            store.message = room == 0 ? "一天最多安排 30 个动作。" : "一天最多安排 30 个动作，只预览前 \(room) 个。"
                        }
                    }
                }
            }
            // BUILD185 #2：训前准备跟随系统浅色 / 深色（原来整张 sheet 写死深墨色）。
            // 3-2-1 倒计时仍走下面那层全屏、保持深色（收场顺序 BUILD170/178 已验证过，不动）。
            .presentationDetents([.large])
            .bojiSheetBackground(Color.appBackground)
            .fullScreenCover(isPresented: $showLibrary) {
                NavigationStack {
                    ExerciseLibraryView(
                        date: date,
                        selectionAction: { item in
                            if let idx = librarySelection.firstIndex(where: { $0.id == item.id }) {
                                librarySelection.remove(at: idx)
                            } else {
                                librarySelection.append(item)
                            }
                            BojiHaptics.light()
                        },
                        selectedIDs: Set(librarySelection.map(\.id)),
                        trayCommit: B183LibraryCommit(title: "添加") {
                            addFromLibrary(librarySelection)
                            librarySelection = []
                            showLibrary = false
                        },
                        added: { showLibrary = false }
                    )
                    .navigationTitle("追加动作")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("取消") { showLibrary = false } }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("添加 (\(librarySelection.count))") {
                                addFromLibrary(librarySelection)
                                librarySelection = []
                                showLibrary = false
                            }
                            .disabled(librarySelection.isEmpty)
                        }
                    }
                }
            }

        }
        // 3-2-1-GO 是全屏仪式：必须离开 sheet 的圆角框，否则顶部必然留一条空白。
        // 用全屏层承载，收场统一走 onDismiss，保证「全屏退出 → sheet 退出 → 开训练页」这个顺序。
        .fullScreenCover(isPresented: countdownPresented, onDismiss: {
            guard pendingStartAfterCountdown else { return }
            pendingStartAfterCountdown = false
            // BUILD170：倒计时结束后由 ClubAIShell 统一打开记录组数页（它会等所有 sheet 收完再弹），
            // 发起方只负责把自己的 sheet 收掉。原来靠「cover 收 → sheet 收 → onDismiss 里再开训练页」三层接力，
            // 任何一层没接住，人就停在训练页。
            NotificationCenter.default.post(name: .clubAIStartTraining, object: nil, userInfo: ["date": ClubDates.key(date), "source": "countdown"])
            onStartConfirmed()
        }) {
            // BUILD182 #20：「四色带拼出 B」倒计时（BojiCountdown182.swift）。
            BojiCountdownCeremony(
                value: countdownValue,
                isGo: countdownGo,
                style: .strength,
                accent: theme.accent,
                title: "准备好了",
                subtitle: countdownGo ? "训练计时已启动" : "调整呼吸，即将开始"
            )
            .ignoresSafeArea()
        }
        .onDisappear {
            // BUILD178：全屏倒计时盖在本页上时，系统可能对下层页面发 onDisappear。
            // 原来在这里直接取消倒计时任务，倒计时会停在半路、训练页永远不出来（偶发的根因之一）。
            if countdownValue == nil && !countdownGo && !pendingStartAfterCountdown { countdownTask?.cancel() }
            // 训前预览页里临时开的姿态流必须跟着页面收掉。
            // 真要开始训练时，倒计时结束会再起一次（见 startThreeSecondCountdown）。
            airpods.stopHeadPreviewIfIdle()
        }
    }

    // MARK: BUILD182 #16：上场前

    private var previewBackdrop: some View {
        Color.appBackground.ignoresSafeArea()
    }

    /// 今天练的部位（取前两个），比如「背 + 二头」。
    private var focusTitle: String {
        var seen: [String] = []
        for ex in exercises where !ex.isCardioExercise {
            let m = ex.muscle.trimmingCharacters(in: .whitespacesAndNewlines)
            if !m.isEmpty, !seen.contains(m) { seen.append(m) }
        }
        if seen.isEmpty { return exercises.allSatisfy(\.isCardioExercise) && !exercises.isEmpty ? "有氧" : "今天的训练" }
        return seen.prefix(2).joined(separator: "、")
    }

    /// BUILD191 #5：从训练包进来时整页按「训练包查看页」排：封面当头图（全宽、约半屏）+ 包名压在封面左下 +
    /// 一行玻璃数据胶囊 + 「练到哪里」部位占比 + 来源；下面接动作清单。不是训练包时还是原来的「上场前」标题。
    @ViewBuilder private var previewHeader: some View {
        if let pack = sourcePack {
            packHero(pack)
        } else {
            plainPreviewHeader
        }
    }

    private var plainPreviewHeader: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(B182Eyebrow.date(date, long: true) + "，第 \(store.derived.trainedDayKeys.count + 1) 练")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(BojiColor.textSecondary)
            Text(focusTitle)
                .font(.system(size: 34, weight: .bold))
                .foregroundStyle(BojiColor.textPrimary)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
            HStack(spacing: 20) {
                previewNumber("\(exercises.count)", "个动作")
                previewNumber("\(totalSets)", "组")
                previewNumber(estimatedMinutesText, "分钟")
                previewNumber("\(estimatedCalories)", "千卡")
            }
            .padding(.top, 4)
            Rectangle().fill(BojiColor.divider).frame(height: 0.5).padding(.top, 8)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: BUILD191 #5：训练包查看页

    private static let heroHeight: CGFloat = 430

    private func packHero(_ pack: ManualPlanTemplate) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            heroCover(pack)
            VStack(alignment: .leading, spacing: 18) {
                heroStats
                if !muscleShare.isEmpty { muscleShareCard }
                heroSource(pack)
                HStack {
                    Text("动作清单")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(BojiColor.textPrimary)
                    Spacer()
                    Text("左滑移除  长按排序")
                        .font(.system(size: 13))
                        .foregroundStyle(BojiColor.textTertiary)
                }
                .padding(.top, 4)
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 6)
        }
        // v13 #12：训练包头图默认即完全可见，不再因 opacity(heroAppeared ? 1 : 0) 在 onAppear 异常时整块隐身成空白。
        .onAppear {
            guard !heroAppeared else { return }
            withAnimation(reduceMotionPreview ? nil : .spring(response: 0.5, dampingFraction: 0.86)) { heroAppeared = true }
        }
    }

    /// 封面全宽当头图：往上滑时轻微缩放、变暗（像折叠进导航栏），包名用封面同一套粗体压在左下。
    private func heroCover(_ pack: ManualPlanTemplate) -> some View {
        let photo = BojiPackCoverStore.shared.image(for: pack.id)
        return ZStack(alignment: .bottomLeading) {
            GeometryReader { geo in
                BojiPackPoster(template: pack, photo: photo)
                    .frame(width: geo.size.width)
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .center)
                    .clipped()
            }
            LinearGradient(stops: [
                .init(color: .black.opacity(0), location: 0.45),
                .init(color: .black.opacity(0.62), location: 1)
            ], startPoint: .top, endPoint: .bottom)
            .allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 6) {
                Text(isToday ? "今天练" : B182Eyebrow.date(date, long: true))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                Text(pack.draft.title.isEmpty ? focusTitle : pack.draft.title)
                    .font(BojiPosterFont.heavy(34))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.6)
                    .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
                Text(focusTitle)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(1)
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 20)
        }
        .frame(height: Self.heroHeight)
        .frame(maxWidth: .infinity)
        .clipped()
        .bojiHeroTransition()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("训练包 \(pack.draft.title)，\(focusTitle)")
    }

    /// 一行玻璃胶囊：动作数 · 组数 · 时长 · 千卡。
    private var heroStats: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                heroCapsule("figure.strengthtraining.traditional", "\(exercises.count) 个动作")
                heroCapsule("square.stack.3d.up", "\(totalSets) 组")
                heroCapsule("clock", "约 \(estimatedMinutesText) 分钟")
                heroCapsule("flame", "\(estimatedCalories) 千卡")
            }
        }
        .bojiUnclip()
    }

    private func heroCapsule(_ symbol: String, _ text: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.system(size: 13, weight: .semibold).monospacedDigit())
            .foregroundStyle(BojiColor.textPrimary)
            .padding(.horizontal, 12)
            .frame(height: 34)
            .clubGlassEffect(in: Capsule())
    }

    /// 各部位组数占比（取前 4 个），一眼看出偏胸还是偏背。
    private var muscleShare: [(muscle: String, sets: Int, ratio: Double)] {
        var sets: [String: Int] = [:]
        for ex in exercises where !ex.isCardioExercise {
            let m = ex.muscle.trimmingCharacters(in: .whitespacesAndNewlines)
            sets[m.isEmpty ? "其他" : m, default: 0] += max(1, ex.sets.count)
        }
        let total = max(1, sets.values.reduce(0, +))
        return sets.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(4)
            .map { ($0.key, $0.value, Double($0.value) / Double(total)) }
    }

    private var muscleShareCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("练到哪里")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(BojiColor.textPrimary)
            ForEach(Array(muscleShare.enumerated()), id: \.offset) { index, item in
                HStack(spacing: 10) {
                    Group {
                        if let glyph = BojiMuscleGlyph.of(item.muscle) {
                            BojiGlyphPrint(glyph: glyph, color: heroTint(index), rotation: .zero)
                        } else {
                            Circle().fill(heroTint(index)).padding(6)
                        }
                    }
                    .frame(width: 26, height: 26)
                    Text(item.muscle)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .frame(width: 64, alignment: .leading)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(BojiColor.inputSurface)
                            Capsule().fill(heroTint(index))
                                .frame(width: max(6, geo.size.width * (heroAppeared ? item.ratio : 0)))
                                .animation(reduceMotionPreview ? nil : .spring(response: 0.7, dampingFraction: 0.85).delay(0.08 * Double(index)), value: heroAppeared)
                        }
                    }
                    .frame(height: 8)
                    Text("\(item.sets) 组")
                        .font(.system(size: 13, weight: .medium).monospacedDigit())
                        .foregroundStyle(BojiColor.textSecondary)
                        .frame(width: 40, alignment: .trailing)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(item.muscle) \(item.sets) 组，占 \(Int((item.ratio * 100).rounded()))%")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .clubGlassEffect(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func heroTint(_ index: Int) -> Color {
        [BojiPosterInk.vermilion, BojiPosterInk.cobalt, BojiPosterInk.mustard, BojiColor.emerald][index % 4]
    }

    /// 来源：官方 / 我的 / 别人分享的。
    private func heroSource(_ pack: ManualPlanTemplate) -> some View {
        let isPreset = BojiPlanPackEngine.isPreset(pack)
        let isMine = !isPreset && store.syncedPlanTemplates().contains(where: { $0.id == pack.id })
        let (symbol, text): (String, String) = isPreset
            ? ("checkmark.seal.fill", "Boji 官方训练包")
            : (isMine ? ("person.crop.circle.fill", "我的训练包") : ("person.2.fill", "别人分享给你的训练包"))
        return HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(isPreset ? BojiColor.emerald : BojiColor.textSecondary)
            Text(text)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(BojiColor.textSecondary)
            Spacer()
        }
    }

    /// 动作上次的最好成绩（不含预览的这一天），动作行里显示「上次 20 kg」。
    private func rebuildLastBest() {
        let skip = ClubDates.key(date)
        var best: [String: (key: String, weight: Double)] = [:]
        for (key, day) in store.state.days where key != skip {
            for ex in day.exercises {
                let w = ex.sets.filter(\.validCompletion).map(\.weight).max() ?? 0
                guard w > 0 else { continue }
                if let cur = best[ex.displayName], cur.key >= key { continue }
                best[ex.displayName] = (key, w)
            }
        }
        lastBest = best.mapValues(\.weight)
    }

    private func previewNumber(_ value: String, _ unit: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(BojiColor.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(unit)
                .font(.system(size: 13))
                .foregroundStyle(BojiColor.textSecondary)
        }
    }

    private func previewExerciseRow(_ ex: Exercise, index: Int) -> some View {
        HStack(spacing: 14) {
            Text("\(index)")
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .foregroundStyle(BojiColor.textTertiary)
                .frame(width: 24, alignment: .leading)
            BojiPreviewExerciseThumb(exercise: ex, index: index)
            VStack(alignment: .leading, spacing: 3) {
                Text(ex.displayName)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .lineLimit(1)
                // BUILD191 #5：练过的动作显示上次最好成绩。
                let best = lastBest[ex.displayName] ?? 0
                if !ex.muscle.isEmpty || best > 0 {
                    Text([ex.muscle.isEmpty ? nil : ex.muscle,
                          best > 0 ? "上次最好 \(best.formatted(.number.precision(.fractionLength(0...1)))) kg" : nil]
                        .compactMap { $0 }.joined(separator: "  "))
                        .font(.system(size: 13).monospacedDigit())
                        .foregroundStyle(best > 0 ? BojiColor.emerald : BojiColor.textSecondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 6)
            Text(setSummaryText(ex))
                .font(.system(size: 13, weight: .medium).monospacedDigit())
                .foregroundStyle(BojiColor.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(minHeight: 64)
        .accessibilityElement(children: .combine)
        .accessibilityHint(exercises.count > 1 ? "左滑移除，长按拖动排序" : "长按拖动排序")
    }

    private var previewAssists: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("训练辅助")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(BojiColor.textSecondary)
            HStack(spacing: 8) {
                BojiAssistChip(
                    symbol: "applewatch",
                    title: "手表记组",
                    isOn: watchSync.autoDetectEnabled,
                    available: watchAvailable,
                    unavailableHint: watchUnavailableHint,
                    helpTitle: "Apple Watch 自动记组",
                    helpText: "戴着手表练，做完一组手表震一下，抬手确认就记下。少数动作手表能数次数，其余按计划次数；手腕几乎不动的动作（如腿举）请手动记。"
                ) {
                    watchSync.autoDetectEnabled.toggle()
                    watchSync.syncPlan(from: store, on: date)
                }
                BojiAssistChip(
                    symbol: "airpodspro",
                    title: "点头记组",
                    isOn: airpods.nodConfirmEnabled,
                    available: airpodsAvailable,
                    unavailableHint: airpods.authorizationDenied ? "需要「运动与健身」权限，请在系统设置中开启" : "未连接 AirPods，戴上并连接后才能开启",
                    helpTitle: "AirPods 点头确认",
                    helpText: "戴着 AirPods，做完一组点一下头就记下。不录音。"
                ) {
                    airpods.nodConfirmEnabled.toggle()
                    if airpods.nodConfirmEnabled {
                        airpods.startHeadPreview(allowSimulatorFallback: false)
                    } else {
                        airpods.stopHeadPreviewIfIdle()
                    }
                }
                BojiAssistChip(
                    symbol: "timer",
                    title: "智能休息",
                    isOn: smartRestEnabled,
                    available: true,
                    unavailableHint: "",
                    helpTitle: "什么是智能组间休息",
                    helpText: "按每组强度自动定休息时长。关掉就按固定秒数。"
                ) {
                    smartRestEnabled.toggle()
                    watchSync.syncPlan(from: store, on: date)
                }
            }
            Text(smartRestSubtitle)
                .font(.system(size: 13))
                .foregroundStyle(BojiColor.textSecondary)
                .lineLimit(1)
        }
    }

    private func previewMetricTile(icon: String, label: String, value: String, unit: String, tint: Color) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 34, height: 34)
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.caption2)
                    .foregroundStyle(BojiColor.textSecondary)
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(value)
                        .font(.system(size: 17, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(BojiColor.textPrimary)
                    Text(unit)
                        .font(.caption2)
                        .foregroundStyle(BojiColor.textSecondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BojiColor.subtleSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: BUILD187 #2：预览草稿

    private func removeExercise(_ id: UUID) {
        if isPending, let index = draft.firstIndex(where: { $0.id == id }) {
            draft.remove(at: index)
            pendingOrder?.removeAll { $0 == id }
        } else {
            _ = store.removeExercise(id, on: date)
            pendingOrder?.removeAll { $0 == id }
        }
    }

    /// 动作库里选的动作 → 预览草稿里的动作（还没写进当天）。`tag` 为 nil 时写入那一刻再归到当天的计划。
    /// BUILD191 #1：改成静态函数，`init` 里也能直接生成草稿（自定义动作的定义作参数传入）。
    static func libraryDraft(_ items: [LibraryExercise], tag: String?, customExercises: [CustomExercise]) -> [Exercise] {
        var added: [Exercise] = []
        for item in items {
            if let customID = item.customID {
                guard let definition = customExercises.first(where: { $0.id == customID }) else { continue }
                var exercise = definition.exercise()
                exercise.planID = tag
                added.append(exercise)
            } else {
                added.append(Exercise(name: String(item.displayName.prefix(100)), muscle: item.muscleLabel,
                                      sets: ExerciseMeasurement.initialSets(name: item.displayName, query: item.name, recordingUnit: item.suggestedRecordingUnit, trainingType: item.trainingTypeZH),
                                      libraryID: item.id, equipment: item.equipmentLabel,
                                      imageURL: item.imageURL, gifURL: item.gifURL, planID: tag, libraryQuery: item.name))
            }
        }
        return added
    }

    private var draftTag: String? { pendingPack.map { "pack-\($0.id.uuidString.lowercased())" } }

    /// BUILD188 #1 / #6：草稿为空时按预览来源补齐。`init` 里的 State 初值只在视图第一次创建时生效，
    /// 视图被复用时草稿会是空的（表现为「点训练包偶尔没有动作，返回再点就有了」），出现时再补一次。
    private func fillDraftIfNeeded() {
        guard isPending, draft.isEmpty else { return }
        if let pendingPack {
            let latest = store.syncedPlanTemplates().first { $0.id == pendingPack.id } ?? pendingPack
            draft = Self.draftExercises(from: latest)
            #if DEBUG
            if draft.isEmpty { print("[BUILD188] 训练包「\(latest.draft.title)」预览时没有可用动作 id=\(latest.id)") }
            #endif
        } else if let pendingLibrary {
            let room = max(0, 30 - store.log(for: date).trainingLog.exercises.count)
            draft = Self.libraryDraft(Array(pendingLibrary.prefix(room)), tag: nil, customExercises: store.customExercises)
            if pendingLibrary.count > room { store.message = room == 0 ? "一天最多安排 30 个动作。" : "一天最多安排 30 个动作，只预览前 \(room) 个。" }
        }
        pendingOrder = nil
    }

    /// 草稿里一个动作都没有时的提示行。
    private var emptyPreviewRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(pendingPack != nil ? "这个训练包还没有动作" : "还没有要练的动作")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(BojiColor.textPrimary)
            Text("点右上角「加动作」挑几个，或者先编辑训练包。")
                .font(.system(size: 13))
                .foregroundStyle(BojiColor.textSecondary)
            if let pack = sourcePack, !BojiPlanPackEngine.isPreset(pack),
               store.syncedPlanTemplates().contains(where: { $0.id == pack.id }) {
                Button("编辑训练包") { editingSourcePack = pack }
                    .buttonStyle(BojiCanonicalButtonStyle(kind: .secondary, size: .small))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    /// 预览中从动作库加的动作也先放进草稿，开练时一起写入。
    private func addFromLibrary(_ items: [LibraryExercise]) {
        guard !items.isEmpty else { return }
        guard isPending else { _ = store.addExercises(items, on: date); return }
        let room = max(0, 30 - exercises.count)
        guard room > 0 else { store.message = "一天最多安排 30 个动作。"; return }
        let added = Self.libraryDraft(Array(items.prefix(room)), tag: draftTag, customExercises: store.customExercises)
        if items.count > room { store.message = "一天最多安排 30 个动作，已添加前 \(room) 个。" }
        draft.append(contentsOf: added)
        if pendingOrder != nil { pendingOrder?.append(contentsOf: added.map(\.id)) }
    }

    /// 在预览里改了训练包本身：草稿换成改过的版本（顺序重新来）。
    private func refreshDraftFromPack() {
        guard isPending, let pendingPack,
              let latest = store.syncedPlanTemplates().first(where: { $0.id == pendingPack.id }) else { return }
        draft = Self.draftExercises(from: latest)
        pendingOrder = nil
    }

    /// 真正写进当天。已经写过或本来就不是预览时直接返回 true。
    @discardableResult
    private func commitPendingIfNeeded(syncWatch: Bool = true) -> Bool {
        guard isPending else { return true }
        guard store.requireMemberWrite(.addToPlan, retry: {}) else { return false }
        let finalOrder = exercises.map(\.id)
        // 草稿里的动作都被移掉了（当天原有的动作还在）：没有要写的，直接按当天开练。
        if draft.isEmpty {
            committed = true
            pendingOrder = nil
            return !store.log(for: date).trainingLog.exercises.isEmpty
        }
        let currentLog = store.log(for: date).trainingLog
        let dayHasExercises = !currentLog.exercises.isEmpty && currentLog.workoutSavedAt == nil
        // 动作库挑的动作永远追加在当天后面（和原来 addExercises 的行为一致），并在写入时归到当天的计划。
        let fromLibrary = pendingPack == nil
        let mode: BojiPlanPackMode = (fromLibrary || dayHasExercises) ? .append : .replace
        guard store.applyPlanPackDraft(draft, on: date, mode: mode, assignDayOwner: fromLibrary) else { return false }
        committed = true
        let visible = store.log(for: date).trainingLog.exercises.map(\.id)
        if pendingOrder != nil, Set(visible) == Set(finalOrder), visible != finalOrder {
            _ = store.reorderExercises(orderedIDs: finalOrder, on: date)
        }
        pendingOrder = nil
        if syncWatch {
            watchSync.syncPlan(from: store, on: date)
        }
        return true
    }

    private func setSummaryText(_ ex: Exercise) -> String {
        guard let first = ex.sets.first else { return "\(ex.sets.count) 组" }
        if let sec = first.durationSeconds { return "\(ex.sets.count) 组 × \(sec) 秒" }
        if first.weight > 0 { return "\(ex.sets.count) 组 × \(first.reps) 次  \(first.weight.formatted()) kg" }
        return "\(ex.sets.count) 组 × \(first.reps) 次"
    }

    private func startThreeSecondCountdown() {
        countdownTask?.cancel()
        BojiCountdownSound.shared.prepare()
        BojiCountdownHaptics.shared.prepare()
        // 同步 3-2-1 倒计时到 Apple Watch（手机 3 拍共约 2.7 秒）。
        watchSync.sendStartCountdown(goAt: Date().addingTimeInterval(2.7), dateKey: ClubDates.key(date))

        countdownTask = Task { @MainActor in
            countdownGo = false
            for step in [3, 2, 1] {
                withAnimation(.spring(response: 0.26, dampingFraction: 0.72)) {
                    countdownValue = step
                }
                // BUILD182 #20：预先合成好的马林巴音 + Core Haptics，和数字切换同一时刻。
                BojiCountdownSound.shared.play(step)
                BojiCountdownHaptics.shared.beat()
                try? await Task.sleep(for: .milliseconds(900))
                if Task.isCancelled { return }
            }
            // v18.13：GO 动画播放期间（0 → 560ms）严禁在主线程同步写盘、启 Live Activity、发 WCSession 或启动定位/耳机传感，
            // 让四色 B 拼合 + GO 出现 + 整体溶解到纯深色底色以满帧 120Hz 跑完，再在纯静帧深色屏上完成开训交接。
            withAnimation(.spring(response: 0.28, dampingFraction: 0.72)) {
                countdownValue = nil
                countdownGo = true
            }
            BojiCountdownSound.shared.play(0)
            BojiCountdownHaptics.shared.go()

            // 等待 GO 冲击（240ms）+ 整体溶解（280ms）完全落定到纯深色底色后再提交并切换训练页。
            try? await Task.sleep(for: .milliseconds(560))
            if Task.isCancelled { return }

            // BUILD188 #1：GO 完成后才把预览草稿写进当天；写不进去（超过 30 个动作、账号变化等）就收起倒计时，当天不变。
            guard commitPendingIfNeeded(syncWatch: false) else {
                watchSync.cancelStartCountdown()
                withAnimation(.easeOut(duration: 0.2)) {
                    countdownValue = nil
                    countdownGo = false
                }
                return
            }
            _ = store.beginWorkout(on: date)

            // BUILD196 #3：此时倒计时已是纯深色静帧，外层无动画收起并盖上同色揭幕层 + 训练页，肉眼零跳帧。
            pendingStartAfterCountdown = false
            NotificationCenter.default.post(name: .clubAIStartTraining, object: nil, userInfo: ["date": ClubDates.key(date), "source": "countdown"])

            // 定位、手表同步、AirPods 姿态监测延后到训练页淡入完成后异步执行，绝不与转场首帧抢主线程。
            let targetDate = date
            let capturedStore = store
            let capturedWatch = watchSync
            let capturedAirpods = airpods
            let sid = store.log(for: targetDate).activeWorkoutSessionID
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(450))
                if let sid {
                    BojiWorkoutLocationCapture.shared.captureIfAuthorized(for: sid)
                }
                capturedWatch.syncPlan(from: capturedStore, on: targetDate)
                if capturedAirpods.nodConfirmEnabled {
                    capturedAirpods.startHeadPreview(allowSimulatorFallback: false)
                }
            }
        }
    }
}

struct BojiPreviewExerciseThumb: View {
    let displayName: String
    let libraryID: String?
    let libraryQuery: String?
    let customExerciseID: UUID?
    let isCardio: Bool
    let index: Int
    var size: CGFloat = 52
    @State private var imageURL: String?
    @State private var loadedKey: String?

    private var thumbKey: String {
        "\(customExerciseID?.uuidString ?? "")|\(libraryID ?? "")|\(libraryQuery ?? "")|\(displayName)"
    }

    init(exercise: Exercise, index: Int, size: CGFloat = 52) {
        self.displayName = exercise.displayName
        self.libraryID = exercise.libraryID
        self.libraryQuery = exercise.libraryQuery
        self.customExerciseID = exercise.customExerciseID
        self.isCardio = exercise.isCardioExercise
        self.index = index
        self.size = size
    }

    init(name: String, libraryID: String? = nil, libraryQuery: String? = nil, customExerciseID: UUID? = nil, isCardio: Bool = false, index: Int, size: CGFloat = 52) {
        self.displayName = name
        self.libraryID = libraryID
        self.libraryQuery = libraryQuery
        self.customExerciseID = customExerciseID
        self.isCardio = isCardio
        self.index = index
        self.size = size
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Group {
                if let imageURL, !imageURL.isEmpty {
                    BojiThumbImage(urlString: imageURL, fallback: displayName)
                        .frame(width: size, height: size)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                } else {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(BojiColor.subtleSurface)
                        .frame(width: size, height: size)
                        .overlay {
                            Image(systemName: isCardio ? "figure.run" : "figure.strengthtraining.traditional")
                                .font(.system(size: size * 0.36, weight: .semibold))
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                }
            }
            if index > 0 {
                Text("\(index)")
                    .font(.system(size: 11, weight: .bold).monospacedDigit())
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(BojiColor.actionBlue, in: Capsule())
                    .offset(x: -4, y: -4)
            }
        }
        .task(id: thumbKey) {
            let targetKey = thumbKey
            guard customExerciseID == nil else {
                imageURL = nil
                loadedKey = targetKey
                return
            }
            if loadedKey == targetKey, imageURL != nil { return }
            imageURL = nil
            loadedKey = nil
            var resolved: String?
            if let libID = libraryID, !libID.isEmpty, let detail = try? await ExerciseLibraryAPI.detail(libID) {
                resolved = detail.imageURL
            } else if let found = try? await ExerciseLibraryAPI.verifiedMovement(ExerciseLibraryAPI.preferredQuery(for: libraryQuery ?? displayName)) {
                resolved = found.imageURL
            }
            guard !Task.isCancelled, thumbKey == targetKey else { return }
            imageURL = resolved
            loadedKey = targetKey
        }
    }
}

struct ManagedPlan: Identifiable {
    let version: ClubPlanVersion
    var liveDates: [String]? = nil
    var id: String { version.id }
    var dates: [String] { (liveDates ?? version.scopeDates).sorted() }
    /// BUILD169：「11月24日 – 12月21日」，不再直接显示「2026-11-24 — 2026-12-21」。
    var range: String {
        func friendly(_ key: String) -> String { ClubDates.date(fromKey: key).map { ClubDates.label($0, format: "M月d日") } ?? key }
        let first = dates.first ?? version.start, last = dates.last ?? version.start
        return first == last ? friendly(first) : friendly(first) + " – " + friendly(last)
    }
    var sourceLabel: String {
        if version.planPattern == "square" { return "计划广场" }
        switch version.source { case "manual": return "自己安排"; case "continuation": return "沿用计划"; case "weekly_review": return "周报调整"; default: return "AI 制定" }
    }
}

struct ManagedPlanDetail132: View {
    var initialPlanID132: String? = nil
    let focusDate: Date
    let initialCycleStart: String?
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var owner: Int?
    @State private var selectedID: String?
    @State private var showArchived = false
    @State private var creation = false
    @State private var pendingAction: String?
    @State private var pendingPlanID: String?
    @State private var pendingBaseline: [String: DayLog] = [:]
    @State private var editRoute: PlanEditRoute126?
    @State private var weeklyEdit130: ManualPlanTemplate?
    @State private var error: String?
    @State private var workout: ClubTrainingRoute?
    @State private var pendingWorkoutDate: Date?
    @State private var previewToday: ClubTrainingRoute?
    @State private var inspectedDayRoute: BojiPlanDayRoute196?
    @State private var publishing = false
    @State private var publishSourcePlan: BojiSharedPlan190?
    @State private var sharePlanPayload: BojiSharedPlan190?
    @State private var sharePlanTitle = ""
    @State private var sharePlanID = ""
    @State private var selectedWeekIndex = 0

    private static let weekdayHeaders = ["一", "二", "三", "四", "五", "六", "日"]
    private var hairline: Color { Color(uiColor: .separator) }
    private var hairlineH: CGFloat { 1 / UIScreen.main.scale }

    private var plans: [ManagedPlan] {
        store.managedPlans.filter { plan in
            if showArchived { return true }
            guard !store.planIsArchived(plan.id) else { return false }
            if store.supersededPlanIDs126.contains(plan.id), store.cancellableDates(for: plan).isEmpty { return false }
            if !store.planIsEnded(plan.id) { return true }
            return plan.dates.contains { key in
                guard let day = store.state.days[key] else { return false }
                return PlanAdoptionRules.isProtected(day) && !store.exercises(in: day, ownedBy: plan).isEmpty
            }
        }
    }

    private var selected: ManagedPlan? {
        plans.first { $0.id == selectedID }
            ?? plans.first { $0.dates.contains(initialCycleStart ?? ClubDates.key(focusDate)) }
            ?? plans.first
    }

    private struct CalendarWeekBucket: Identifiable {
        let index: Int
        let mondayKey: String
        /// 固定 7 格（索引 0...6 对应周一...周日），不在计划范围内的日期为 nil。
        let slots: [String?]
        var id: String { mondayKey }
        var keys: [String] { slots.compactMap { $0 } }
    }

    /// 按真实自然周（周一至周日）分桶，确保顶部矩阵的「一二三四五六日」列头 100% 精准对齐。
    private func weekBuckets(for plan: ManagedPlan) -> [CalendarWeekBucket] {
        let cal = ClubDates.calendar
        let sorted = plan.dates.sorted()
        guard !sorted.isEmpty else { return [] }
        var order: [String] = []
        var map: [String: [String?]] = [:]
        for key in sorted {
            guard let date = ClubDates.date(fromKey: key) else { continue }
            let dayStart = cal.startOfDay(for: date)
            let wd = (cal.component(.weekday, from: dayStart) + 5) % 7 // 0 = 周一 ... 6 = 周日
            let monday = cal.date(byAdding: .day, value: -wd, to: dayStart) ?? dayStart
            let mKey = ClubDates.key(monday)
            if map[mKey] == nil {
                order.append(mKey)
                map[mKey] = Array(repeating: nil, count: 7)
            }
            map[mKey]?[wd] = key
        }
        return order.enumerated().map { idx, mKey in
            CalendarWeekBucket(index: idx, mondayKey: mKey, slots: map[mKey] ?? Array(repeating: nil, count: 7))
        }
    }

    private enum DayCellState {
        case outside, rest, completed, todayPending, upcoming, missed
    }

    private func cellState(for key: String?, plan: ManagedPlan, todayKey: String) -> DayCellState {
        guard let key else { return .outside }
        let owned = PlanEditRules126.owned(store.state.days[key] ?? DayLog(), plan: plan, date: key)
        if owned.isEmpty { return .rest }
        let done = owned.contains { $0.sets.contains(where: \.validCompletion) }
        if done { return .completed }
        if key == todayKey { return .todayPending }
        if key < todayKey { return .missed }
        return .upcoming
    }

    var body: some View {
        ClubNavigationStack132 {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    if let selected {
                        let buckets = weekBuckets(for: selected)
                        let clampedIdx = buckets.isEmpty ? 0 : min(max(0, selectedWeekIndex), buckets.count - 1)

                        cycleBirdseyeCard(selected, buckets: buckets, activeWeekIndex: clampedIdx)

                        if buckets.indices.contains(clampedIdx) {
                            focusedWeekSection(selected, buckets: buckets, activeWeekIndex: clampedIdx)
                        }

                        cycleSettingsSection(selected)
                    } else {
                        EmptyNote(title: "还没有训练计划", detail: "可自建计划或从计划广场挑选。")
                    }

                    if let error { FlowError(message: error) }
                }
                .padding(.horizontal, BojiDS3.Space.page)
                .padding(.top, 10)
                .padding(.bottom, 40)
            }
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle("全周期总览")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { DismissButton() }
                if let selected {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Button {
                                BojiHaptics.tick()
                                if let shared = BojiPlanExtractHelper197.sharedPlan(from: selected, store: store) {
                                    sharePlanTitle = selected.version.title
                                    sharePlanID = selected.id
                                    sharePlanPayload = shared
                                }
                            } label: {
                                Label("分享计划", systemImage: "square.and.arrow.up")
                            }

                            if FeatureFlagService.shared.planSquareEnabled {
                                Button {
                                    BojiHaptics.tick()
                                    publishSourcePlan = BojiPlanExtractHelper197.sharedPlan(from: selected, store: store)
                                    publishing = true
                                } label: {
                                    Label("发布到计划广场", systemImage: "paperplane")
                                }
                            }

                            if !store.planIsEnded(selected.id), !store.cancellableDates(for: selected).isEmpty {
                                Divider()
                                Button(role: .destructive) { stage(selected, action: "ended") } label: {
                                    Label("结束这份计划", systemImage: "stop.circle")
                                }
                            }

                            Divider()
                            Button(role: .destructive) { stage(selected, action: "deleted") } label: {
                                Label("删除计划", systemImage: "trash")
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                    }
                }
            }
            .onAppear {
                owner = store.editingAccountID
                if selectedID == nil {
                    if initialPlanID132 != nil || initialCycleStart != nil { showArchived = true }
                    selectedID = initialPlanID132
                }
                if let selected {
                    let today = ClubDates.key(Date())
                    let buckets = weekBuckets(for: selected)
                    if let currentIdx = buckets.first(where: { $0.keys.contains(today) })?.index {
                        selectedWeekIndex = currentIdx
                    } else {
                        selectedWeekIndex = 0
                    }
                }
            }
            .bojiOnChange(of: store.editingAccountID) { _, value in if value != owner { dismiss() } }
            .sheet(isPresented: $creation, onDismiss: {
                guard let pending = pendingWorkoutDate else { return }
                pendingWorkoutDate = nil
                workout = ClubTrainingRoute(date: pending)
            }) {
                PlanCreationSheet(date: max(Date(), focusDate), onOpenWorkout: {
                    pendingWorkoutDate = max(Date(), focusDate)
                })
            }
            .sheet(isPresented: Binding(get: { sharePlanPayload != nil }, set: { if !$0 { sharePlanPayload = nil } })) {
                if let shared = sharePlanPayload {
                    BojiPlanShareSheet197(
                        title: sharePlanTitle,
                        planID: sharePlanID,
                        sharedPlan: shared,
                        authorName: store.state.profile.nickname.isEmpty ? "薄肌成员" : store.state.profile.nickname
                    )
                }
            }
            .bojiPush(item: $inspectedDayRoute) { route in
                BojiPlanDayPage196(
                    dateKey: route.key,
                    planID: selected?.id,
                    onStart: { date in
                        inspectedDayRoute = nil
                        workout = ClubTrainingRoute(date: date)
                    },
                    onEdit: { plan, key in
                        inspectedDayRoute = nil
                        editRoute = .init(plan: plan, date: key)
                    }
                )
            }
            .bojiPush(item: $workout) { route in WorkoutView(selectedDate: .constant(route.date), focused: true) }
            .sheet(item: $previewToday) { route in
                BojiWorkoutPreviewSheet(date: route.date) { previewToday = nil }
            }
            .bojiResetOnTrainingCover { previewToday = nil }
            .bojiPush(isPresented: $publishing) {
                BojiPlanComposer190(sourcePlan: publishSourcePlan)
            }
            .bojiOnChange(of: publishing) { _, showing in if !showing { publishSourcePlan = nil } }
            .bojiPush(item: $weeklyEdit130) { WeeklyPlanCreator130(initialTemplate: $0) }
            .bojiPush(item: $editRoute) { route in ManagedPlanEditor126(plan: route.plan, initialDate: route.date) { selectedID = $0 } }
            .alert(pendingActionTitle, isPresented: pendingActionPresented) {
                if let selected = store.managedPlans.first(where: { $0.id == pendingPlanID }), let kind = pendingAction {
                    Button(kind == "deleted" ? "删除计划" : "结束计划", role: .destructive) {
                        if owner != store.editingAccountID { error = "账号已变化，请重新打开。" }
                        else if !store.managePlan(selected.id, action: kind, expectedDays: pendingBaseline) { error = store.takeMessage() }
                        else if kind == "deleted" { dismiss() }
                        pendingAction = nil
                    }
                }
                Button("取消", role: .cancel) { pendingAction = nil }
            } message: {
                pendingActionMessage
            }
        }
    }

    // 下面三个从 body 里拆出来：原来标题三元式、Binding 和两个闭包都写在 .alert 里，编译器推断超时。
    private var pendingActionTitle: String { pendingAction == "deleted" ? "删除这份计划？" : "结束这份计划？" }

    private var pendingActionPresented: Binding<Bool> {
        Binding(get: { pendingAction != nil }, set: { if !$0 { pendingAction = nil } })
    }

    @ViewBuilder private var pendingActionMessage: some View {
        if let selected = store.managedPlans.first(where: { $0.id == pendingPlanID }) {
            let count = store.cancellableDates(for: selected).count
            let text: String = pendingAction == "deleted"
                ? "将从计划列表移除，已完成的训练记录仍会完整保留。"
                : "\(selected.range) 里还没练的 \(count) 天会从日历上移除；已完成记录全部保留。"
            Text(text)
        }
    }

    // MARK: ① 顶部「全局周期鸟瞰卡」（进度总览 + N 周 × 7 天可交互矩阵）

    private func cycleBirdseyeCard(_ plan: ManagedPlan, buckets: [CalendarWeekBucket], activeWeekIndex: Int) -> some View {
        let todayKey = ClubDates.key(Date())
        let training = plan.dates.filter { key in !store.exercises(in: store.state.days[key] ?? DayLog(), ownedBy: plan).isEmpty }
        let finished = training.filter { key in store.exercises(in: store.state.days[key] ?? DayLog(), ownedBy: plan).contains { $0.sets.contains(where: \.validCompletion) } }.count
        let ratio = training.isEmpty ? 0.0 : Double(finished) / Double(training.count)
        let pct = Int((ratio * 100).rounded())
        let isEnded = store.planIsEnded(plan.id)

        return BojiCard(padding: BojiDS3.Space.card) {
            VStack(alignment: .leading, spacing: 14) {
                // 计划名称 + 日期跨度 + 右侧简洁完成率
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(plan.version.title)
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(BojiColor.textPrimary)
                                .lineLimit(2)
                            if isEnded {
                                Text("已结束")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(BojiColor.textSecondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(BojiColor.brandMist, in: Capsule())
                            }
                        }
                        Text("\(plan.range)  共 \(max(1, buckets.count)) 周")
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(BojiColor.textSecondary)
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 1) {
                        HStack(alignment: .firstTextBaseline, spacing: 1) {
                            Text("\(pct)")
                                .font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(BojiColor.textPrimary)
                            Text("%")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                        Text("已练 \(finished)/\(training.count)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(BojiColor.textTertiary)
                    }
                }

                // 极细 3pt 总进度条
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(BojiColor.brandMist)
                        Capsule().fill(BojiColor.inkPrimary)
                            .frame(width: max(ratio > 0 ? 5 : 0, geo.size.width * CGFloat(min(1, ratio))))
                    }
                }
                .frame(height: 3)

                if !buckets.isEmpty {
                    Rectangle().fill(hairline).frame(height: hairlineH)

                    // N 周 × 7 天全周期矩阵：一眼看清哪周练了、哪天漏了，点击任一周切换下方课表
                    VStack(spacing: 4) {
                        HStack(spacing: 0) {
                            Text("周次")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(BojiColor.textTertiary)
                                .frame(width: 34, alignment: .leading)
                            ForEach(Self.weekdayHeaders, id: \.self) { wd in
                                Text(wd)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(BojiColor.textTertiary)
                                    .frame(maxWidth: .infinity)
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.bottom, 2)

                        ForEach(buckets) { bucket in
                            let isSelected = bucket.index == activeWeekIndex
                            let isCurrentWeek = bucket.keys.contains(todayKey)
                            Button {
                                guard !isSelected else { return }
                                BojiHaptics.selection()
                                withAnimation(BojiDS3.Motion.quick(reduceMotion)) {
                                    selectedWeekIndex = bucket.index
                                }
                            } label: {
                                HStack(spacing: 0) {
                                    Text(isCurrentWeek ? "本周" : "W\(bucket.index + 1)")
                                        .font(.system(size: 11, weight: isSelected || isCurrentWeek ? .bold : .medium, design: .rounded).monospacedDigit())
                                        .foregroundStyle(isCurrentWeek ? BojiColor.actionBlue : (isSelected ? BojiColor.textPrimary : BojiColor.textTertiary))
                                        .frame(width: 34, alignment: .leading)

                                    ForEach(0..<7, id: \.self) { col in
                                        let st = cellState(for: bucket.slots[col], plan: plan, todayKey: todayKey)
                                        matrixCell(state: st)
                                            .frame(maxWidth: .infinity)
                                            .frame(height: 24)
                                    }
                                }
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(isSelected ? BojiColor.brandMist : Color.clear)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    // 极简图例 + 操作提示
                    HStack(spacing: 12) {
                        matrixLegend(color: BojiSemantic.success, text: "已练")
                        matrixLegend(color: BojiColor.inkPrimary.opacity(0.75), text: "待练")
                        matrixLegend(color: BojiColor.textPrimary.opacity(0.14), text: "休息")
                        Spacer(minLength: 4)
                        Text("点周行切换下方课表")
                            .font(.system(size: 11))
                            .foregroundStyle(BojiColor.textTertiary)
                    }
                    .padding(.top, 2)
                }
            }
        }
    }

    @ViewBuilder
    private func matrixCell(state: DayCellState) -> some View {
        switch state {
        case .outside:
            Color.clear.frame(width: 14, height: 14)
        case .rest:
            Circle()
                .fill(BojiColor.textPrimary.opacity(0.10))
                .frame(width: 4.5, height: 4.5)
        case .completed:
            ZStack {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(BojiSemantic.success)
                    .frame(width: 15, height: 15)
                Image(systemName: "checkmark")
                    .font(.system(size: 8, weight: .heavy))
                    .foregroundStyle(.white)
            }
        case .todayPending:
            ZStack {
                Circle()
                    .strokeBorder(BojiColor.actionBlue, lineWidth: 1.8)
                    .frame(width: 15, height: 15)
                Circle()
                    .fill(BojiColor.actionBlue)
                    .frame(width: 6, height: 6)
            }
        case .upcoming:
            RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                .fill(BojiColor.inkPrimary.opacity(0.75))
                .frame(width: 12, height: 12)
        case .missed:
            RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                .strokeBorder(BojiColor.textTertiary.opacity(0.45), lineWidth: 1.2)
                .frame(width: 12, height: 12)
        }
    }

    private func matrixLegend(color: Color, text: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(BojiColor.textTertiary)
        }
    }

    // MARK: ② 中区「单周聚焦课表」（一次只看一周，告别冗长折叠手风琴）

    private func focusedWeekSection(_ plan: ManagedPlan, buckets: [CalendarWeekBucket], activeWeekIndex: Int) -> some View {
        let bucket = buckets[activeWeekIndex]
        let todayKey = ClubDates.key(Date())
        let weekKeys = bucket.keys
        let trainedDays = weekKeys.filter { key in
            PlanEditRules126.owned(store.state.days[key] ?? DayLog(), plan: plan, date: key).contains { $0.sets.contains(where: \.validCompletion) }
        }.count
        let plannedDays = weekKeys.filter { key in
            !PlanEditRules126.owned(store.state.days[key] ?? DayLog(), plan: plan, date: key).isEmpty
        }.count
        let rangeLabel: String = {
            guard let f = weekKeys.first.flatMap(ClubDates.date(fromKey:)),
                  let l = weekKeys.last.flatMap(ClubDates.date(fromKey:)) else { return "" }
            return "\(ClubDates.label(f, format: "M/d")) – \(ClubDates.label(l, format: "M/d"))"
        }()

        return VStack(alignment: .leading, spacing: 10) {
            // 横向紧凑周切换胶囊（多周时显示）
            if buckets.count > 1 {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(buckets) { item in
                                let on = item.index == activeWeekIndex
                                let isCurr = item.keys.contains(todayKey)
                                Button {
                                    guard !on else { return }
                                    BojiHaptics.selection()
                                    withAnimation(BojiDS3.Motion.quick(reduceMotion)) {
                                        selectedWeekIndex = item.index
                                    }
                                } label: {
                                    Text(isCurr ? "第 \(item.index + 1) 周  本周" : "第 \(item.index + 1) 周")
                                        .font(.footnote.weight(on ? .semibold : .medium).monospacedDigit())
                                        .foregroundStyle(on ? BojiColor.actionBlue : BojiColor.textPrimary)
                                        .padding(.horizontal, 13)
                                        .frame(height: 32)
                                        .background(on ? BojiColor.actionBlue.opacity(0.13) : BojiColor.cardSurface, in: Capsule())
                                }
                                .buttonStyle(.plain)
                                .id(item.index)
                            }
                        }
                        .padding(.vertical, 1)
                    }
                    .bojiOnChange(of: activeWeekIndex) { _, idx in
                        withAnimation(BojiDS3.Motion.quick(reduceMotion)) {
                            proxy.scrollTo(idx, anchor: .center)
                        }
                    }
                }
            }

            BojiCard(padding: 0) {
                VStack(spacing: 0) {
                    // 单周标题栏
                    HStack {
                        Text("第 \(bucket.index + 1) 周  \(rangeLabel)")
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .foregroundStyle(BojiColor.textPrimary)
                        Spacer()
                        Text(plannedDays > 0 ? "已练 \(trainedDays)/\(plannedDays) 天" : "本周无排课")
                            .font(.caption.weight(.medium).monospacedDigit())
                            .foregroundStyle(trainedDays == plannedDays && plannedDays > 0 ? BojiSemantic.success : BojiColor.textSecondary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)

                    Rectangle().fill(hairline).frame(height: hairlineH)

                    ForEach(Array(weekKeys.enumerated()), id: \.element) { idx, key in
                        focusedDayRow(key, plan: plan, todayKey: todayKey)
                        if idx < weekKeys.count - 1 {
                            Rectangle()
                                .fill(hairline)
                                .frame(height: hairlineH)
                                .padding(.leading, 62)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func focusedDayRow(_ key: String, plan: ManagedPlan, todayKey: String) -> some View {
        let day = store.state.days[key] ?? DayLog()
        let date = ClubDates.date(fromKey: key) ?? focusDate
        let owned = PlanEditRules126.owned(day, plan: plan, date: key)
        let completed = owned.contains { $0.sets.contains(where: \.validCompletion) }
        let isToday = key == todayKey
        let isPast = key < todayKey
        let isEnded = store.planIsEnded(plan.id)
        let weekdayChar = ClubDates.label(date, format: "EEE").replacingOccurrences(of: "周", with: "")

        if owned.isEmpty {
            // 休息日极轻细行，不抢视觉焦点
            HStack(spacing: 12) {
                Text(weekdayChar)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(isToday ? BojiColor.actionBlue : BojiColor.textTertiary)
                    .frame(width: 34, height: 26)
                    .background(
                        (isToday ? BojiColor.actionBlue.opacity(0.10) : BojiColor.brandMist.opacity(0.6)),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                    )

                HStack(spacing: 6) {
                    Text(ClubDates.label(date, format: "M/d"))
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(isToday ? BojiColor.actionBlue : BojiColor.textTertiary)
                    Text(isEnded ? "已取消" : "休息日")
                        .font(.footnote)
                        .foregroundStyle(BojiColor.textTertiary)
                }

                Spacer(minLength: 8)

                if !isPast && !isEnded {
                    Button {
                        BojiHaptics.tick()
                        editRoute = .init(plan: plan, date: key)
                    } label: {
                        Text("+ 加练")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(BojiColor.textSecondary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(BojiColor.brandMist, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
        } else {
            // 训练日主行：点开进清晰当日预览（可开练 / 看动作 / 点编辑）
            let focusTitle = BojiMagnetTone195.focus(owned)
            let previewNames = owned.prefix(3).map(\.displayName).joined(separator: "、") + (owned.count > 3 ? " 等 \(owned.count) 动作" : "")
            Button {
                BojiHaptics.selection()
                inspectedDayRoute = BojiPlanDayRoute196(key: key)
            } label: {
                HStack(spacing: 12) {
                    Text(weekdayChar)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(
                            completed ? BojiSemantic.success
                            : (isToday ? BojiColor.invertedInk : BojiColor.textPrimary)
                        )
                        .frame(width: 34, height: 34)
                        .background(
                            completed ? BojiSemantic.success.opacity(0.14)
                            : (isToday ? BojiColor.actionBlue : BojiColor.brandMist),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )

                    VStack(alignment: .leading, spacing: 2.5) {
                        HStack(spacing: 6) {
                            Text(focusTitle)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(BojiColor.textPrimary)
                                .lineLimit(1)
                            Text(isToday ? "今天" : ClubDates.label(date, format: "M/d"))
                                .font(.caption.weight(isToday ? .semibold : .regular).monospacedDigit())
                                .foregroundStyle(isToday ? BojiColor.actionBlue : BojiColor.textTertiary)
                        }
                        Text(previewNames)
                            .font(.caption)
                            .foregroundStyle(BojiColor.textSecondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 8)

                    if completed {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 17))
                            .foregroundStyle(BojiSemantic.success)
                    } else {
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(BojiColor.textTertiary)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: ③ 底部「周期设置」（去掉开发黑话，一目了然的白话设置）

    @ViewBuilder
    private func cycleSettingsSection(_ plan: ManagedPlan) -> some View {
        let template = store.weeklyTemplate130(planID: plan.id)
        let isEnded = store.planIsEnded(plan.id)
        let canBatchEdit = !isEnded && !store.cancellableDates(for: plan).isEmpty

        if template != nil || canBatchEdit {
            VStack(alignment: .leading, spacing: 10) {
                BojiSectionLabel(title: "周期设置")
                BojiCard(padding: 0) {
                    VStack(spacing: 0) {
                        if let template {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("到期自动续排下一周")
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(BojiColor.textPrimary)
                                    Text("开启后每周自动按当前分化延续安排")
                                        .font(.caption)
                                        .foregroundStyle(BojiColor.textSecondary)
                                }
                                Spacer(minLength: 8)
                                Toggle("", isOn: Binding(
                                    get: { !isEnded && store.weeklyTemplate130(planID: plan.id)?.recurrence130?.enabled == true },
                                    set: { _ = store.setWeeklyRepeat130(templateID: template.id, enabled: $0) }
                                ))
                                .labelsHidden()
                                .tint(BojiColor.inkPrimary)
                                .disabled(isEnded)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 13)

                            Rectangle().fill(hairline).frame(height: hairlineH).padding(.leading, 16)

                            Button {
                                BojiHaptics.tick()
                                weeklyEdit130 = template
                            } label: {
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("调整每周固定课表")
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(BojiColor.textPrimary)
                                        Text("统一修改每周一至周日的默认训练动作")
                                            .font(.caption)
                                            .foregroundStyle(BojiColor.textSecondary)
                                    }
                                    Spacer(minLength: 8)
                                    Image(systemName: "chevron.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(BojiColor.textTertiary)
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 13)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if canBatchEdit {
                                Rectangle().fill(hairline).frame(height: hairlineH).padding(.leading, 16)
                            }
                        }

                        if canBatchEdit {
                            Button {
                                BojiHaptics.selection()
                                editRoute = .init(plan: plan, date: nil)
                            } label: {
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("批量编辑多日动作")
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(BojiColor.textPrimary)
                                        Text("逐日增删动作，或同步调整后续同星期")
                                            .font(.caption)
                                            .foregroundStyle(BojiColor.textSecondary)
                                    }
                                    Spacer(minLength: 8)
                                    Image(systemName: "chevron.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(BojiColor.textTertiary)
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 13)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("edit-managed-plan")
                        }
                    }
                }
            }
        }
    }

    private func stage(_ plan: ManagedPlan, action: String) {
        pendingPlanID = plan.id; pendingBaseline = store.state.days; pendingAction = action
    }
}


struct PlanEditRoute126: Identifiable {
    let id = UUID()
    let plan: ManagedPlan
    let date: String?
}


// MARK: - BUILD169：训练时长统一估算
/// 训前准备页、训练包卡片、训练包预览共用同一套估算（原来分别是「组数 × 2.1 分钟」和「动作数 × 8 分钟」）。
enum WorkoutDurationEstimate {
    /// 力量组：次数 × 3 秒 + 组间休息（最后一组不算）；计时组按秒数；每换动作 +60 秒；开头热身 5 分钟。
    static func minutes(movements: [ManualPlanMovement], defaultRest: Int = 60) -> Int {
        guard !movements.isEmpty else { return 0 }
        var seconds = 5.0 * 60
        for (index, movement) in movements.enumerated() {
            let sets = movement.effectiveSets
            let rest = Double(movement.restSeconds ?? defaultRest)
            for (setIndex, set) in sets.enumerated() {
                if let duration = set.durationSeconds, duration > 0 { seconds += Double(duration) }
                else { seconds += Double(max(1, set.reps)) * 3 }
                if setIndex < sets.count - 1 { seconds += rest }
            }
            if index < movements.count - 1 { seconds += 60 }
        }
        return max(10, Int((seconds / 60).rounded()))
    }
}

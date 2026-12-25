import SwiftUI

// MARK: - BUILD195 #14：Apple Watch 识别实测
//
// 说实话：现在「自动计次」的那份名单是按公开研究挑的，不是我们自己测出来的；服务器上还没有一条真实确认数据。
// 这一页回答三个问题：现在到底能不能用、准不准、我能做什么。
// - 首批 5 个动作（哑铃弯举、哑铃推肩、高位下拉、坐姿划船、卧推）：本机攒了多少组确认数据、次数 ±1 以内的比例、离「达标」还差多少；
// - 达标规则：至少 30 组、10 个人、±1 次以内 ≥ 90% 才去掉「测试中」；低于 70% 降成只分组；
// - 参加实测：打开后每组做完手表都让你确认次数（本来就要确认），确认过的组上传给服务器做评测（含 6 秒手腕数据可选）。

enum BojiSenseFieldTest195 {
    struct Target: Identifiable {
        let id: String
        let name: String
        let keywords: [String]
    }

    /// BUILD196 #9：名单来自规则——内置四类自动计次动作，加上服务端规则里升级成「自动计次」的动作。
    /// 原来这里写死了「首批 5 个」（含卧推），和内置规则、sense_tiers.v1.json 三处对不上。
    @MainActor static var targets: [Target] {
        var list = BojiSenseTier.autoCountFamilies.map { Target(id: $0.id, name: $0.name, keywords: $0.keywords) }
        let known = Set(list.flatMap(\.keywords))
        for rule in BojiSenseQualityCenter.shared.remoteRules?.rules ?? [] where rule.tier == .autoCount {
            guard let keyword = rule.keyword, !keyword.isEmpty, !known.contains(keyword) else { continue }
            list.append(Target(id: "remote-" + keyword, name: keyword, keywords: [keyword]))
        }
        return list
    }

    /// 这个动作现在是不是还在「测试中」：服务端规则写了达标依据才去掉。
    @MainActor static func inTesting(_ target: Target) -> Bool {
        let rules = BojiSenseQualityCenter.shared.remoteRules?.rules ?? []
        let hit = rules.first { rule in rule.tier == .autoCount && target.keywords.contains { k in rule.keyword.map { k.contains($0) } ?? false } }
        return !(hit?.evidence?.contains("达标") ?? false)
    }

    static let minSets = 30
    static let pass = 0.9
    static let demote = 0.7

    enum Verdict { case collecting(Int), passing, failing, demote }

    static func verdict(_ stats: BojiSenseExerciseStats?) -> Verdict {
        guard let stats, stats.counted > 0 else { return .collecting(minSets) }
        if stats.counted < minSets { return .collecting(minSets - stats.counted) }
        let rate = stats.within1Rate ?? 0
        if rate >= pass { return .passing }
        if rate < demote { return .demote }
        return .failing
    }

    /// 把几个关键字命中的动作（同一个动作在不同库 id / 名字下）合并成一份统计。
    static func merged(_ all: [BojiSenseExerciseStats], target: Target) -> BojiSenseExerciseStats? {
        let hits = all.filter { s in target.keywords.contains { s.name.lowercased().contains($0) } }
        guard !hits.isEmpty else { return nil }
        var out = BojiSenseExerciseStats(key: target.id, name: target.name)
        for s in hits {
            out.detections += s.detections; out.accepted += s.accepted; out.rejected += s.rejected
            out.counted += s.counted; out.exact += s.exact; out.within1 += s.within1; out.absErrorSum += s.absErrorSum
        }
        return out
    }
}

struct BojiSenseFieldTestView195: View {
    @ObservedObject private var quality = BojiSenseQualityCenter.shared

    var body: some View {
        BojiPageScaffold195(title: "识别实测", subtitle: "手表到底准不准，用数据说话。") {
            BojiGlassCard {
                Text("现在的情况")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                Text("「自动计次」的动作（\(BojiSenseFieldTest195.targets.map(\.name).joined(separator: "、"))）是按公开研究挑的，还没达标的都标着「测试中」：手表数的次数请核对一下再确认。其它动作只判断「一组做完了」，次数按计划；手腕不动的动作不识别。每一组都要你确认才会记下。")
                    .font(.system(size: 13))
                    .foregroundStyle(BojiColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            BojiGlassCard {
                HStack {
                    Text("自动计次的动作")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                    Spacer()
                    Text("本机数据")
                        .font(.system(size: 11))
                        .foregroundStyle(BojiColor.textTertiary)
                }
                ForEach(BojiSenseFieldTest195.targets) { target in
                    row(target, stats: BojiSenseFieldTest195.merged(quality.allStats, target: target))
                    if target.id != BojiSenseFieldTest195.targets.last?.id { ClubAIRowDivider() }
                }
                Text("达标规则：至少 \(BojiSenseFieldTest195.minSets) 组、10 个人、次数 ±1 以内 ≥ 90%，才去掉「测试中」；低于 70% 降成只分组。人数要汇总所有参加实测的人，在服务器上算。")
                    .font(.system(size: 11))
                    .foregroundStyle(BojiColor.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            BojiGlassCard {
                Toggle(isOn: $quality.uploadConsent) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("参加识别实测")
                            .font(.system(size: 15, weight: .semibold))
                        Text("把你确认过的组（手表数的次数、你确认的次数、动作名）上传，用来评测和升级识别。不含照片和位置。")
                            .font(.system(size: 13))
                            .foregroundStyle(BojiColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if quality.uploadConsent {
                    Toggle(isOn: $quality.includeSamples) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("同时上传 6 秒手腕数据")
                                .font(.system(size: 15))
                            Text("每组识别那一刻的加速度和陀螺仪数据，训练计次模型要用。")
                                .font(.system(size: 13))
                                .foregroundStyle(BojiColor.textSecondary)
                        }
                    }
                }
                if let note = quality.lastUploadNote {
                    Text(note).font(.system(size: 11)).foregroundStyle(BojiColor.textTertiary)
                }
            }

            BojiGlassCard {
                Text("怎么帮忙测")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                VStack(alignment: .leading, spacing: 6) {
                    step(1, "戴好手表，训练里练上面任意一个动作。")
                    step(2, "每组做完，手表会震一下并显示次数；数一下自己做了几次，对就点确认，不对就转表冠改成真实次数再确认。")
                    step(3, "每个动作做够 3 组以上。改过的次数最有价值，别直接点确认。")
                }
            }
        }
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text("\(n)")
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .foregroundStyle(BojiColor.invertedInk)
                .frame(width: 22, height: 22)
                .background(BojiColor.textPrimary, in: Circle())
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(BojiColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func row(_ target: BojiSenseFieldTest195.Target, stats: BojiSenseExerciseStats?) -> some View {
        let verdict = BojiSenseFieldTest195.verdict(stats)
        let (label, color): (String, Color) = {
            switch verdict {
            case .collecting(let left): return ("还差 \(left) 组", BojiColor.textSecondary)
            case .passing: return ("本机达标", BojiColor.emerald)
            case .failing: return ("准确率不够", Color.orange)
            case .demote: return ("建议只分组", BojiColor.actionRed)
            }
        }()
        return HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(target.name)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(BojiColor.textPrimary)
                Text(stats.map { s in
                    "\(s.counted) 组可评测  ±1 以内 " + (s.within1Rate.map { "\(Int(($0 * 100).rounded()))%" } ?? "—") + "  误报 \(s.rejected) 次"
                } ?? "还没有数据")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(BojiColor.textTertiary)
            }
            Spacer()
            Text(label)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(color)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

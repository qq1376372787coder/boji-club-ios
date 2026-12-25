import SwiftUI
import UIKit
import AVFoundation

// MARK: - BUILD181 · 新手短片「薄肌的一天」：剧本、音效合成、音画同步引擎
//
// 片子不是一段 MP4，而是用代码实时渲染的 56 秒：画面里是你自己的昵称、目标、真实的第一练。
// 所有画面都只由「当前时间 t」决定（纯函数），所以不会因为掉帧而音画错位；
// 有背景音乐时以音乐的播放进度为准（音乐就是时钟），没有音乐时用屏幕刷新时钟。
//
// 音频资源（放进 BojiClub/Film/ 文件夹即可，工程里已经把整个文件夹作为资源引用；文案与生成方法见「新手短片_配音与音乐.md」）：
//   BojiFilm_bgm.(m4a|mp3)              背景音乐，≥56 秒，120 BPM 左右
//   BojiFilm_vo01 … vo07, vo09          女声配音（文案见 BojiFilmScript.voiceScript）
//   BojiFilm_vo08_muscle / _fatloss / _toning / _strength / _habit   按目标的结尾那句
// 文件缺哪个就跳过哪个：没有配音照样有字幕，没有背景音乐会用合成的鼓点垫底。

// MARK: 目标

enum BojiFilmGoal: String, CaseIterable {
    case muscle, fatloss, toning, strength, habit

    static func from(_ normalizedGoal: String) -> BojiFilmGoal {
        switch normalizedGoal {
        case "增肌塑形": return .muscle
        case "减脂瘦身": return .fatloss
        case "紧致线条": return .toning
        case "提升力量": return .strength
        default: return .habit
        }
    }

    /// 结尾那句（字幕 + 配音稿）。
    var endingLine: String {
        switch self {
        case .muscle: return "肌肉，一点点长出来。"
        case .fatloss: return "身体，一天比一天轻。"
        case .toning: return "线条，一点点出来。"
        case .strength: return "重量，一点点加上去。"
        case .habit: return "练着练着，就成了习惯。"
        }
    }

    /// 「改变」那一幕里先亮起来的肌群顺序。
    var emphasis: [B180HeatMuscle] {
        switch self {
        case .muscle: return [.chest, .shoulders, .arms, .back, .thighs, .glutes, .core, .calves]
        case .fatloss: return [.thighs, .glutes, .core, .back, .shoulders, .arms, .chest, .calves]
        case .toning: return [.core, .glutes, .arms, .shoulders, .thighs, .back, .chest, .calves]
        case .strength: return [.back, .thighs, .glutes, .chest, .shoulders, .arms, .core, .calves]
        case .habit: return [.thighs, .chest, .back, .core, .shoulders, .arms, .glutes, .calves]
        }
    }
}

// MARK: 片子里用到的个人数据（播放前算好，播放中不再变）

struct BojiDayFilmContent: Equatable {
    var nickname = "新成员"
    var goal: BojiFilmGoal = .habit
    var workoutTitle = "全身入门"
    var workoutDay = "今天"
    var workoutIsToday = true
    var moveCount = 5
    var setCount = 15
    var minutes = 40
    var moves: [String] = ["高脚杯深蹲", "俯卧撑", "哑铃划船"]
    var firstMove = "高脚杯深蹲"
    var firstMoveLoad = "12kg × 12"
    var proteinTarget = 110
    var watchPaired = false
    var accent = BojiFilmPalette.logoBlue

    @MainActor
    static func make(store: AppStore, watchPaired: Bool, palette: BojiThemePalette) -> BojiDayFilmContent {
        var c = BojiDayFilmContent()
        let profile = store.state.profile
        let name = profile.nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        c.nickname = (name.isEmpty || name == "薄肌新成员") ? "新成员" : name
        c.goal = BojiFilmGoal.from(profile.normalizedGoal)
        c.watchPaired = watchPaired
        c.accent = palette.kind == .minimalLab ? BojiFilmPalette.logoBlue : palette.accent
        let target = store.reportNutritionTarget(on: Date()) ?? NutritionTarget.estimate(profile)
        c.proteinTarget = max(40, Int(target.targetProteinGrams.rounded()))

        // 找最近一次安排了力量训练的日子（今天起 8 天内）：片子里放的是你真实的第一练。
        let calendar = ClubDates.calendar
        let today = calendar.startOfDay(for: Date())
        for offset in 0..<8 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { continue }
            let strength = store.log(for: day).exercises.filter { !$0.isCardioExercise }
            guard !strength.isEmpty else { continue }
            var muscles: [String] = []
            for exercise in strength {
                let m = exercise.muscle.trimmingCharacters(in: .whitespacesAndNewlines)
                if !m.isEmpty, m != "有氧", !muscles.contains(m) { muscles.append(m) }
            }
            c.workoutTitle = muscles.isEmpty ? "全身" : muscles.prefix(2).joined(separator: "、")
            c.moveCount = strength.count
            c.setCount = max(1, min(40, strength.reduce(0) { $0 + $1.sets.count }))
            c.minutes = profile.sessionMinutes ?? max(25, strength.count * 10)
            c.moves = Array(strength.prefix(3).map(\.displayName))
            if let first = strength.first {
                c.firstMove = first.displayName
                if let set = first.sets.first {
                    if let seconds = set.durationSeconds { c.firstMoveLoad = "\(seconds) 秒" }
                    else if set.weight > 0 { c.firstMoveLoad = "\(set.weight.formatted(.number.precision(.fractionLength(0...1))))kg × \(set.reps)" }
                    else { c.firstMoveLoad = "\(set.reps) 次" }
                }
            }
            c.workoutIsToday = offset == 0
            if offset == 0 { c.workoutDay = "今天" }
            else if offset == 1 { c.workoutDay = "明天" }
            else {
                let names = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
                let weekday = calendar.component(.weekday, from: day)
                c.workoutDay = names[max(0, min(6, weekday - 1))]
            }
            break
        }
        return c
    }
}

enum BojiFilmPalette {
    /// logo 里的雾蓝（极简黑白主题的强调色是黑色，压在深色画面上看不见，用它代替）。
    static let logoBlue = Color(red: 0.48, green: 0.63, blue: 0.86)
    static let night = Color(red: 0.043, green: 0.047, blue: 0.059)
    static let ink = Color(red: 0.13, green: 0.12, blue: 0.11)
}

// MARK: 剧本：时间轴、字幕、配音稿

enum BojiFilmHaptic { case tick, selection, latch, heavy, milestone }

enum BojiFilmSound: CaseIterable {
    case whoosh, dingHigh, pluck, pick, shutter, pop, ding1, ding2, ding3, autoLog, tick, chime, magnet, dingDong, flip, stage, finale, bedGym, bedRise
}

struct BojiFilmCue {
    enum Action {
        case sound(BojiFilmSound, Float)
        case voice(String)
        case haptic(BojiFilmHaptic)
    }
    let t: Double
    let action: Action
}

struct BojiFilmLine {
    let start: Double
    let end: Double
    let text: String
}

enum BojiFilmScript {
    /// 全片长度（片尾停在最后一帧，按钮可点）。
    static let duration: Double = 56
    /// 片尾卡开始的时间（「跳过」直接跳到这里）。
    static let endCard: Double = 52
    /// 片尾按钮出现的时间。
    static let actionsAt: Double = 53.3

    /// 每一幕的开始时间（下一幕盖上来淡入 0.4 秒，上一幕随后移除）。
    static let sceneStarts: [Double] = [0, 3.0, 9.0, 15.0, 29.0, 33.0, 40.0, 45.0, 52.0]

    static func voiceKeys(goal: BojiFilmGoal) -> [String] {
        ["BojiFilm_vo01", "BojiFilm_vo02", "BojiFilm_vo03", "BojiFilm_vo04", "BojiFilm_vo05",
         "BojiFilm_vo06", "BojiFilm_vo07", "BojiFilm_vo08_" + goal.rawValue, "BojiFilm_vo09"]
    }

    /// 配音稿（和「新手短片_配音与音乐.md」、scripts/make_film_voice.py 保持一致）。
    static let voiceScript: [(key: String, text: String)] = [
        ("BojiFilm_vo01", "嗨，欢迎来到薄肌。"),
        ("BojiFilm_vo02", "今天练什么，已经替你排好了。"),
        ("BojiFilm_vo03", "早餐拍一张，剩下的交给我。"),
        ("BojiFilm_vo04", "举起，放下。"),
        ("BojiFilm_vo05", "手表帮你数，耳机帮你看。"),
        ("BojiFilm_vo06", "今天的你，被认真写下来了。"),
        ("BojiFilm_vo07", "每周一，看看自己走了多远。"),
        ("BojiFilm_vo09", "从今天的第一组，开始吧。")
    ]

    static func lines(goal: BojiFilmGoal) -> [BojiFilmLine] {
        [
            BojiFilmLine(start: 0.5, end: 2.9, text: "嗨，欢迎来到薄肌。"),
            BojiFilmLine(start: 3.4, end: 7.8, text: "今天练什么，已经替你排好了。"),
            BojiFilmLine(start: 9.6, end: 13.9, text: "早餐拍一张，剩下的交给我。"),
            BojiFilmLine(start: 15.6, end: 18.9, text: "举起，放下。"),
            BojiFilmLine(start: 21.6, end: 26.0, text: "手表帮你数，耳机帮你看。"),
            BojiFilmLine(start: 34.1, end: 39.0, text: "今天的你，被认真写下来了。"),
            BojiFilmLine(start: 40.4, end: 44.6, text: "每周一，看看自己走了多远。"),
            BojiFilmLine(start: 46.4, end: 51.4, text: goal.endingLine)
            // 结尾那句「从今天的第一组，开始吧。」就是片尾卡的大标题，不再重复字幕。
        ]
    }

    static func cues(goal: BojiFilmGoal, hasMusic: Bool) -> [BojiFilmCue] {
        var c: [BojiFilmCue] = []
        func s(_ t: Double, _ sound: BojiFilmSound, _ gain: Float = 1) { c.append(BojiFilmCue(t: t, action: .sound(sound, gain))) }
        func v(_ t: Double, _ key: String) { c.append(BojiFilmCue(t: t, action: .voice(key))) }
        func h(_ t: Double, _ kind: BojiFilmHaptic) { c.append(BojiFilmCue(t: t, action: .haptic(kind))) }

        // 0 开场
        s(0.2, .whoosh, 0.5)
        v(0.5, "BojiFilm_vo01")
        s(1.85, .dingHigh); h(1.85, .tick)
        // 1 早上：计划
        s(3.0, .whoosh, 0.45)
        v(3.4, "BojiFilm_vo02")
        s(3.5, .pluck, 0.8)
        s(5.6, .whoosh, 0.35)
        s(7.4, .pick); h(7.4, .latch)
        // 2 早餐：拍一张
        s(9.0, .whoosh, 0.45)
        v(9.6, "BojiFilm_vo03")
        s(10.0, .shutter); h(10.0, .tick)
        s(10.45, .pop); h(10.45, .selection)
        s(11.3, .pop, 0.85); h(11.3, .selection)
        // 3 健身房：鼓点进来
        if !hasMusic { s(15.0, .bedGym, 0.9) }
        v(15.6, "BojiFilm_vo04")
        s(17.0, .ding1); h(17.0, .latch)
        s(18.0, .ding2); h(18.0, .latch)
        s(19.0, .ding3); h(19.0, .heavy)
        for i in 0..<4 { s(19.9 + Double(i) * 0.45, .tick, 0.6) }
        v(21.6, "BojiFilm_vo05")
        s(23.2, .autoLog); h(23.2, .latch)
        s(25.4, .whoosh, 0.4)
        s(26.8, .chime); h(26.8, .tick)
        // 4 晚饭：冰箱门
        s(29.0, .whoosh, 0.45)
        s(30.2, .magnet); h(30.2, .heavy)
        s(31.0, .pop, 0.8); h(31.0, .selection)
        // 5 夜里：日报
        s(33.0, .whoosh, 0.35)
        s(33.9, .dingDong); h(33.9, .latch)
        v(34.1, "BojiFilm_vo06")
        // 6 周一：周报
        s(40.0, .flip)
        v(40.4, "BojiFilm_vo07")
        for (i, t) in [41.0, 41.3, 41.6].enumerated() { s(t, .tick, 0.7 + Float(i) * 0.1); h(t, .selection) }
        // 7 改变
        if !hasMusic { s(45.0, .bedRise, 0.9) }
        s(45.5, .stage, 0.7); h(45.5, .selection)
        v(46.4, "BojiFilm_vo08_" + goal.rawValue)
        s(47.6, .stage, 0.85); h(47.6, .selection)
        s(49.4, .stage); h(49.4, .latch)
        s(51.6, .whoosh, 0.4)
        // 8 片尾
        s(52.0, .finale); h(52.1, .milestone)
        v(52.4, "BojiFilm_vo09")
        return c.sorted { $0.t < $1.t }
    }
}

// MARK: 合成音效（不用任何外部素材，也就没有版权问题）

enum BojiFilmSynth {
    static let rate: Double = 44100

    struct Noise {
        var state: UInt32
        mutating func next() -> Float {
            state = state &* 1664525 &+ 1013904223
            return Float(Int32(bitPattern: state)) / Float(Int32.max)
        }
    }

    static func buffer(_ seconds: Double) -> [Float] { [Float](repeating: 0, count: max(1, Int(seconds * rate))) }

    static func add(_ src: [Float], into dst: inout [Float], at seconds: Double, gain: Float = 1) {
        let start = Int(seconds * rate)
        guard start >= 0, start < dst.count else { return }
        let n = min(src.count, dst.count - start)
        for i in 0..<n { dst[start + i] += src[i] * gain }
    }

    /// 铃：基频 + 二、三泛音（高泛音衰减更快），起音 4ms。
    static func bell(_ f: Double, length: Double = 1.0, decay: Double = 0.34, amp: Double = 0.42) -> [Float] {
        var out = buffer(length)
        for i in 0..<out.count {
            let t = Double(i) / rate
            let env = min(1, t / 0.004) * exp(-t / decay)
            let s = sin(2 * .pi * f * t)
                + 0.42 * sin(2 * .pi * f * 2 * t) * exp(-t / (decay * 0.5))
                + 0.16 * sin(2 * .pi * f * 3.01 * t) * exp(-t / (decay * 0.3))
            out[i] = Float(s / 1.58 * env * amp)
        }
        return out
    }

    /// 拨弦（Karplus–Strong）。
    static func pluck(_ f: Double, length: Double = 1.1, amp: Float = 0.34, seed: UInt32 = 7) -> [Float] {
        var out = buffer(length)
        let period = max(2, Int(rate / f))
        var noise = Noise(state: seed)
        var ring = (0..<period).map { _ in noise.next() }
        var index = 0
        for i in 0..<out.count {
            let next = (index + 1) % period
            let value = ring[index]
            ring[index] = 0.5 * (value + ring[next]) * 0.996
            index = next
            let t = Double(i) / rate
            out[i] = value * amp * Float(min(1, t / 0.002))
        }
        return out
    }

    static func kick(amp: Float = 0.85) -> [Float] {
        var out = buffer(0.34)
        var phase = 0.0
        for i in 0..<out.count {
            let t = Double(i) / rate
            let f = 46 + 110 * exp(-t / 0.032)
            phase += 2 * .pi * f / rate
            let env = exp(-t / 0.12)
            let click = t < 0.004 ? (1 - t / 0.004) * 0.35 : 0
            out[i] = Float((sin(phase) * env + click)) * amp
        }
        return out
    }

    static func hat(amp: Float = 0.12, seed: UInt32) -> [Float] {
        var out = buffer(0.06)
        var noise = Noise(state: seed)
        var low: Float = 0
        for i in 0..<out.count {
            let t = Double(i) / rate
            let x = noise.next()
            low += 0.35 * (x - low)
            out[i] = (x - low) * Float(exp(-t / 0.011)) * amp
        }
        return out
    }

    /// 气流声：带通噪声，低通截止从 from 扫到 to（0…1），包络正弦。
    static func swoosh(length: Double, from: Float, to: Float, amp: Float, seed: UInt32) -> [Float] {
        var out = buffer(length)
        var noise = Noise(state: seed)
        var low: Float = 0, lower: Float = 0
        for i in 0..<out.count {
            let p = Float(i) / Float(out.count)
            let a = from + (to - from) * p
            let x = noise.next()
            low += a * (x - low)
            lower += 0.02 * (low - lower)
            let env = sin(Float.pi * p)
            out[i] = (low - lower) * env * env * amp
        }
        return out
    }

    static func shutter() -> [Float] {
        var out = buffer(0.22)
        var noise = Noise(state: 99)
        var low: Float = 0
        for (offset, gain) in [(0.0, Float(0.9)), (0.065, Float(0.6))] {
            let start = Int(offset * rate)
            for i in 0..<Int(0.05 * rate) where start + i < out.count {
                let t = Double(i) / rate
                let x = noise.next()
                low += 0.5 * (x - low)
                out[start + i] += low * Float(exp(-t / 0.006)) * gain * 0.7
            }
        }
        return out
    }

    /// 「啵」：从 720Hz 滑到 240Hz 的短音。
    static func pop(amp: Float = 0.55) -> [Float] {
        var out = buffer(0.12)
        var phase = 0.0
        for i in 0..<out.count {
            let t = Double(i) / rate
            let f = 240 + 480 * exp(-t / 0.025)
            phase += 2 * .pi * f / rate
            out[i] = Float(sin(phase) * min(1, t / 0.002) * exp(-t / 0.035)) * amp
        }
        return out
    }

    /// 磁贴吸上门：低频「咚」+ 一下硬质咔嗒。
    static func magnet() -> [Float] {
        var out = buffer(0.25)
        var phase = 0.0
        var noise = Noise(state: 5)
        for i in 0..<out.count {
            let t = Double(i) / rate
            let f = 62 + 70 * exp(-t / 0.02)
            phase += 2 * .pi * f / rate
            var v = Float(sin(phase) * exp(-t / 0.06)) * 0.8
            if t < 0.008 { v += noise.next() * Float(1 - t / 0.008) * 0.5 }
            out[i] = v
        }
        return out
    }

    static func wav(_ samples: [Float]) -> Data {
        var pcm = Data(capacity: samples.count * 2)
        for s in samples {
            var v = Int16(max(-1, min(1, s)) * Float(Int16.max)).littleEndian
            withUnsafeBytes(of: &v) { pcm.append(contentsOf: $0) }
        }
        var data = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; withUnsafeBytes(of: &x) { data.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { var x = v.littleEndian; withUnsafeBytes(of: &x) { data.append(contentsOf: $0) } }
        data.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + pcm.count))
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1); u32(44100); u32(44100 * 2); u16(2); u16(16)
        data.append(contentsOf: Array("data".utf8)); u32(UInt32(pcm.count))
        data.append(pcm)
        return data
    }

    static func render(_ sound: BojiFilmSound) -> [Float] {
        switch sound {
        case .whoosh: return swoosh(length: 0.55, from: 0.04, to: 0.4, amp: 0.55, seed: 11)
        case .dingHigh: return bell(1567.98, length: 1.3, decay: 0.45, amp: 0.36)
        case .pluck:
            var out = buffer(1.6)
            // A 小调（A C E A）：和背景音乐同调（BojiFilm_bgm 是 A 小调 / C 大调）。
            for (i, f) in [440.0, 523.25, 659.25, 880.0].enumerated() { add(pluck(f, seed: UInt32(3 + i)), into: &out, at: Double(i) * 0.085, gain: 0.8) }
            return out
        case .pick:
            var out = buffer(1.0)
            add(bell(1318.51, length: 0.9, decay: 0.28, amp: 0.34), into: &out, at: 0)
            add(bell(1975.53, length: 0.8, decay: 0.24, amp: 0.22), into: &out, at: 0.07)
            return out
        case .shutter: return shutter()
        case .pop: return pop()
        case .ding1: return bell(1046.50)
        case .ding2: return bell(1318.51)
        case .ding3:
            var out = buffer(1.4)
            add(bell(1567.98, length: 1.3, decay: 0.42), into: &out, at: 0)
            add(bell(2093.00, length: 1.2, decay: 0.36, amp: 0.22), into: &out, at: 0.04)
            return out
        case .autoLog:
            var out = buffer(1.0)
            add(bell(1760, length: 0.6, decay: 0.16, amp: 0.30), into: &out, at: 0)
            add(bell(2349.32, length: 0.8, decay: 0.22, amp: 0.30), into: &out, at: 0.1)
            return out
        case .tick:
            var out = buffer(0.05)
            add(bell(3200, length: 0.05, decay: 0.008, amp: 0.4), into: &out, at: 0)
            return out
        case .chime:
            var out = buffer(1.4)
            add(bell(1174.66, length: 1.2, decay: 0.5, amp: 0.26), into: &out, at: 0)
            add(bell(1760, length: 1.2, decay: 0.5, amp: 0.22), into: &out, at: 0.12)
            return out
        case .magnet: return magnet()
        case .dingDong:
            var out = buffer(1.8)
            add(bell(1318.51, length: 1.2, decay: 0.5, amp: 0.36), into: &out, at: 0)
            add(bell(1046.50, length: 1.5, decay: 0.65, amp: 0.36), into: &out, at: 0.24)
            return out
        case .flip:
            var out = buffer(0.5)
            add(swoosh(length: 0.32, from: 0.08, to: 0.6, amp: 0.7, seed: 23), into: &out, at: 0)
            add(hat(amp: 0.18, seed: 31), into: &out, at: 0.3)
            return out
        case .stage:
            var out = buffer(1.2)
            add(kick(amp: 0.55), into: &out, at: 0)
            add(bell(783.99, length: 1.1, decay: 0.4, amp: 0.26), into: &out, at: 0)
            return out
        case .finale:
            var out = buffer(2.6)
            add(kick(amp: 0.6), into: &out, at: 0)
            for (i, f) in [1046.50, 1318.51, 1567.98, 2093.00].enumerated() {
                add(bell(f, length: 2.4, decay: 0.9, amp: 0.20), into: &out, at: Double(i) * 0.03)
            }
            return out
        case .bedGym:
            // 14 秒，120 BPM：四拍底鼓 + 反拍镲 + 每小节最后一拍加一个碎拍。
            var out = buffer(14.2)
            for beat in 0..<28 {
                let t = Double(beat) * 0.5
                add(kick(amp: 0.62), into: &out, at: t)
                add(hat(amp: 0.16, seed: UInt32(100 + beat)), into: &out, at: t + 0.25)
                if beat % 4 == 3 { add(hat(amp: 0.1, seed: UInt32(300 + beat)), into: &out, at: t + 0.375) }
            }
            return out
        case .bedRise:
            // 7 秒：底鼓不变，镲越来越密，再垫一条上扬的气流。
            var out = buffer(7.2)
            for beat in 0..<14 {
                let t = Double(beat) * 0.5
                add(kick(amp: 0.6), into: &out, at: t)
                let gain = 0.08 + 0.008 * Float(beat)
                let subdivisions = beat < 6 ? 2 : (beat < 11 ? 4 : 8)
                if subdivisions == 2 {
                    add(hat(amp: gain, seed: UInt32(500 + beat * 8)), into: &out, at: t + 0.25)
                } else {
                    for k in 1..<subdivisions {
                        add(hat(amp: gain, seed: UInt32(500 + beat * 8 + k)), into: &out, at: t + 0.5 * Double(k) / Double(subdivisions))
                    }
                }
            }
            add(swoosh(length: 7.0, from: 0.01, to: 0.35, amp: 0.35, seed: 77), into: &out, at: 0)
            return out
        }
    }

    /// 长的垫底鼓点（14 秒 / 7 秒），只有没有背景音乐时才需要。
    static let beds: [BojiFilmSound] = [.bedGym, .bedRise]

    static func renderAll(beds includeBeds: Bool) -> [BojiFilmSound: Data] {
        var result: [BojiFilmSound: Data] = [:]
        for sound in BojiFilmSound.allCases where includeBeds || !beds.contains(sound) {
            result[sound] = wav(render(sound))
        }
        return result
    }
}

// MARK: 音频：背景音乐（时钟）+ 配音（自动压低音乐）+ 音效

@MainActor
final class BojiFilmAudio {
    private(set) var hasMusic = false
    private var music: AVAudioPlayer?
    private var sounds: [BojiFilmSound: Data] = [:]
    private var voices: [String: AVAudioPlayer] = [:]
    private var currentVoice: AVAudioPlayer?
    private var transient: [AVAudioPlayer] = []
    private var pausedPlayers: [AVAudioPlayer] = []
    private var muted = false
    private var ducked = false
    private var active = false
    private let musicLevel: Float = 0.8

    /// 资源先找 Film/ 子目录，再找包根目录；扩展名按常见格式依次试。
    static func resource(_ name: String) -> URL? {
        for ext in ["m4a", "mp3", "aac", "wav", "caf"] {
            if let url = Bundle.main.url(forResource: name, withExtension: ext, subdirectory: "Film") { return url }
            if let url = Bundle.main.url(forResource: name, withExtension: ext) { return url }
        }
        return nil
    }

    func prepare(goal: BojiFilmGoal) async {
        let session = AVAudioSession.sharedInstance()
        // ambient：跟随静音开关、和别的 App 的声音混在一起，不打断用户正在听的歌。
        try? session.setCategory(.ambient, mode: .default, options: [])
        try? session.setActive(true)
        active = true
        let otherAudioPlaying = session.secondaryAudioShouldBeSilencedHint
        // 短音效先合成（不到 0.1 秒），片子马上能开始；长鼓点开播后在后台合成（第 15 秒才用到）。
        sounds = await Task.detached(priority: .userInitiated) { BojiFilmSynth.renderAll(beds: false) }.value
        // 用户正在放自己的歌：不放背景音乐（也不垫鼓点），只保留配音和提示音。
        if !otherAudioPlaying, let url = Self.resource("BojiFilm_bgm"), let player = try? AVAudioPlayer(contentsOf: url) {
            player.prepareToPlay()
            music = player
            hasMusic = true
        } else {
            // 用户自己的歌在放：当作「有音乐」，不再垫合成鼓点（时钟仍走屏幕刷新）。
            hasMusic = otherAudioPlaying
        }
        for key in BojiFilmScript.voiceKeys(goal: goal) {
            guard let url = Self.resource(key), let player = try? AVAudioPlayer(contentsOf: url) else { continue }
            player.prepareToPlay()
            voices[key] = player
        }
        if !hasMusic {
            Task { [weak self] in
                let beds = await Task.detached(priority: .utility) {
                    var out: [BojiFilmSound: Data] = [:]
                    for sound in BojiFilmSynth.beds { out[sound] = BojiFilmSynth.wav(BojiFilmSynth.render(sound)) }
                    return out
                }.value
                guard let self else { return }
                for (sound, data) in beds { self.sounds[sound] = data }
            }
        }
    }

    var musicTime: Double? {
        guard let music, music.isPlaying else { return nil }
        return music.currentTime
    }

    func startMusic() {
        guard let music else { return }
        music.currentTime = 0
        music.volume = muted ? 0 : musicLevel
        music.play()
    }

    func setMuted(_ value: Bool) {
        muted = value
        music?.volume = value ? 0 : (ducked ? musicLevel * duckLevel : musicLevel)
        currentVoice?.volume = value ? 0 : 1
        for player in transient { player.volume = value ? 0 : 1 }
    }

    func play(_ sound: BojiFilmSound, gain: Float) {
        guard let data = sounds[sound], let player = try? AVAudioPlayer(data: data, fileTypeHint: AVFileType.wav.rawValue) else { return }
        player.volume = muted ? 0 : gain
        player.play()
        transient.removeAll { !$0.isPlaying }
        transient.append(player)
    }

    func playVoice(_ key: String) {
        currentVoice?.stop()
        guard let player = voices[key] else { currentVoice = nil; return }
        player.currentTime = 0
        player.volume = muted ? 0 : 1
        player.play()
        currentVoice = player
        updateDucking()
    }

    /// 配音说话时音乐压到多少（0.3 ≈ −10dB：健身房那段鼓点最满，压浅了配音会被盖住）。
    private let duckLevel: Float = 0.3

    /// 每帧调用：配音在说话时把音乐压低，说完再抬回来。
    func updateDucking() {
        let speaking = currentVoice?.isPlaying == true
        guard speaking != ducked, let music else { ducked = speaking; return }
        ducked = speaking
        guard !muted else { return }
        music.setVolume(speaking ? musicLevel * duckLevel : musicLevel, fadeDuration: speaking ? 0.2 : 0.45)
    }

    func pauseAll() {
        pausedPlayers = ([music, currentVoice].compactMap { $0 } + transient).filter(\.isPlaying)
        pausedPlayers.forEach { $0.pause() }
    }

    func resumeAll() {
        pausedPlayers.forEach { $0.play() }
        pausedPlayers = []
    }

    /// 跳到片尾：停掉配音和长音效，音乐淡出。
    func cutToEnd() {
        currentVoice?.stop()
        currentVoice = nil
        transient.forEach { $0.stop() }
        transient = []
        pausedPlayers = []
        music?.setVolume(0, fadeDuration: 0.5)
    }

    func fadeOutMusic(_ seconds: TimeInterval) {
        music?.setVolume(0, fadeDuration: seconds)
    }

    /// 只停播放器，不关音频会话：ambient 从不打断别的 App，没必要关；
    /// 而「开始第一练」时训练页的倒计时 / 耳机播报会马上用到会话，这时去关它反而可能把它们的声音掐掉。
    func stopAll() {
        music?.stop()
        currentVoice?.stop()
        transient.forEach { $0.stop() }
        transient = []
        pausedPlayers = []
        active = false
    }
}

// MARK: 引擎：屏幕刷新驱动时间，按时间点触发音效 / 配音 / 触感

@MainActor
final class BojiFilmEngine: ObservableObject {
    @Published private(set) var time: Double = 0
    @Published private(set) var paused = false
    @Published private(set) var started = false
    @Published var muted = false { didSet { audio.setMuted(muted) } }

    private let audio = BojiFilmAudio()
    private var cues: [BojiFilmCue] = []
    private var cueIndex = 0
    private var link: CADisplayLink?
    private var lastStamp: CFTimeInterval = 0
    private var stopped = false
    private var fadedMusic = false
    /// 正常播放时以音乐为时钟；跳过之后音乐还在原位置淡出，不能再跟它对齐。
    private var followMusic = true

    var finished: Bool { time >= BojiFilmScript.duration }

    func prepare(goal: BojiFilmGoal) async {
        await audio.prepare(goal: goal)
        cues = BojiFilmScript.cues(goal: goal, hasMusic: audio.hasMusic)
    }

    func start() {
        guard !started, !stopped else { return }
        started = true
        time = 0
        cueIndex = 0
        audio.startMusic()
        let proxy = BojiFilmLinkProxy(engine: self)
        let link = CADisplayLink(target: proxy, selector: #selector(BojiFilmLinkProxy.step(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func togglePause() { paused ? resume() : pause() }

    func pause() {
        guard started, !paused, !finished, !stopped else { return }
        paused = true
        link?.isPaused = true
        audio.pauseAll()
    }

    func resume() {
        guard started, paused, !stopped else { return }
        paused = false
        lastStamp = 0
        audio.resumeAll()
        link?.isPaused = false
    }

    /// 「跳过」：直接到片尾卡（片尾那声「叮」和最后一句照常响）。
    func skipToEnd() {
        guard started, !stopped, time < BojiFilmScript.endCard else { return }
        audio.cutToEnd()
        fadedMusic = true
        followMusic = false
        time = BojiFilmScript.endCard
        // 片尾之前的点全部跳过不响；片尾那声「叮」和最后一句（≥ 52s）下一帧照常触发。
        while cueIndex < cues.count, cues[cueIndex].t < BojiFilmScript.endCard { cueIndex += 1 }
        if paused { resume() }
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        link?.invalidate()
        link = nil
        audio.stopAll()
    }

    fileprivate func step(_ link: CADisplayLink) {
        let now = link.timestamp
        guard lastStamp > 0 else { lastStamp = now; return }
        let dt = min(0.1, max(0, now - lastStamp))
        lastStamp = now
        var next = time + dt
        // 有背景音乐时音乐就是时钟：偏差超过 50ms 就对齐到音乐。
        if followMusic, let musicTime = audio.musicTime, next < BojiFilmScript.endCard, abs(musicTime - next) > 0.05 {
            next = musicTime
        }
        next = min(BojiFilmScript.duration, next)
        while cueIndex < cues.count, cues[cueIndex].t <= next {
            fire(cues[cueIndex])
            cueIndex += 1
        }
        audio.updateDucking()
        if !fadedMusic, next >= BojiFilmScript.duration - 2.2 {
            fadedMusic = true
            audio.fadeOutMusic(2.4)
        }
        time = next
        if next >= BojiFilmScript.duration { link.isPaused = true }
    }

    private func fire(_ cue: BojiFilmCue) {
        switch cue.action {
        case .sound(let sound, let gain): audio.play(sound, gain: gain)
        case .voice(let key): audio.playVoice(key)
        case .haptic(let kind):
            switch kind {
            case .tick: BojiHaptics.tick()
            case .selection: BojiHaptics.selection()
            case .latch: BojiHaptics.latch()
            case .heavy: BojiHaptics.heavyDrop()
            case .milestone: BojiHaptics.milestone()
            }
        }
    }
}

/// CADisplayLink 会强引用 target：用一个弱引用引擎的中间对象，避免循环引用。
@MainActor
private final class BojiFilmLinkProxy: NSObject {
    weak var engine: BojiFilmEngine?
    init(engine: BojiFilmEngine) { self.engine = engine }
    @objc func step(_ link: CADisplayLink) {
        guard let engine else { link.invalidate(); return }
        engine.step(link)
    }
}

// MARK: 是否该自动播放（每个账号注册完成后一次）

enum BojiDayFilmStore {
    private static func key(_ owner: Int) -> String { "boji.dayfilm.pending.\(owner)" }
    static func markPending(owner: Int) { UserDefaults.standard.set(true, forKey: key(owner)) }
    static func isPending(owner: Int) -> Bool { UserDefaults.standard.bool(forKey: key(owner)) }
    static func clear(owner: Int) { UserDefaults.standard.removeObject(forKey: key(owner)) }
}

/// 片尾按钮要做的事（由首页外壳执行，确保在短片完全收起之后才开训练页）。
enum BojiDayFilmAction: String {
    case close, startTraining, openTraining

    static let notification = Notification.Name("bojiDayFilmAction")

    func post() {
        guard self != .close else { return }
        NotificationCenter.default.post(name: Self.notification, object: nil, userInfo: ["action": rawValue])
    }
}

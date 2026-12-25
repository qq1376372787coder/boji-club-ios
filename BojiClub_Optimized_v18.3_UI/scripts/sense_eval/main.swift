// BUILD188 #10：手表识别离线评测命令行。
//
// 用法（macOS，装了 Xcode 命令行工具即可，不需要打开工程）：
//   swiftc -O BojiSharedMotion/*.swift scripts/sense_eval/main.swift -o /tmp/sense_eval
//   /tmp/sense_eval --input sets.jsonl --report report.json --rules sense_tiers.json --version 1
//
// 输入：每行一个 BojiSenseLabeledSet（JSON），字段见 BojiSharedMotion/BojiSenseEvaluation.swift：
//   {"id":"recofit-12-3","subject":"recofit-12","exercise_name":"哑铃弯举","library_id":"0294","true_reps":10,
//    "sample_rate_hz":50,"source":"recofit","samples":[{"t":0,"ax":0.01,"ay":-0.98,"az":0.1,"gx":0,"gy":0,"gz":0}, ...]}
//   加速度单位 g（含重力），角速度 rad/s。也接受一整个 JSON 数组。
// 输出：
//   --report  每个动作的评测结果（组数、人数、±1 次准确率、分组成功率、调参结果、推荐档位）；
//   --rules   可以直接发布到服务端 /sense/tiers 的档位规则（只收录数据够的动作）。
//   同时在终端打印一张表。

import Foundation

func argument(_ name: String) -> String? {
    let args = CommandLine.arguments
    guard let index = args.firstIndex(of: name), index + 1 < args.count else { return nil }
    return args[index + 1]
}

guard let inputPath = argument("--input") else {
    FileHandle.standardError.write("用法：sense_eval --input sets.jsonl [--report report.json] [--rules rules.json] [--version 1] [--no-tune]\n".data(using: .utf8)!)
    exit(2)
}

let decoder = JSONDecoder()
var sets: [BojiSenseLabeledSet] = []
do {
    let data = try Data(contentsOf: URL(fileURLWithPath: inputPath))
    if let array = try? decoder.decode([BojiSenseLabeledSet].self, from: data) {
        sets = array
    } else {
        let text = String(decoding: data, as: UTF8.self)
        for (lineNumber, line) in text.split(separator: "\n").enumerated() where !line.trimmingCharacters(in: .whitespaces).isEmpty {
            do {
                sets.append(try decoder.decode(BojiSenseLabeledSet.self, from: Data(line.utf8)))
            } catch {
                FileHandle.standardError.write("第 \(lineNumber + 1) 行解析失败：\(error)\n".data(using: .utf8)!)
            }
        }
    }
} catch {
    FileHandle.standardError.write("读不了输入文件：\(error)\n".data(using: .utf8)!)
    exit(1)
}

print("读入 \(sets.count) 组")
let report = BojiSenseEvaluator.evaluate(sets, tune: !CommandLine.arguments.contains("--no-tune"))
let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]

if let reportPath = argument("--report") {
    try encoder.encode(report).write(to: URL(fileURLWithPath: reportPath))
    print("评测报告：\(reportPath)")
}
if let rulesPath = argument("--rules") {
    let version = Int(argument("--version") ?? "1") ?? 1
    let rules = BojiSenseEvaluator.tierRules(from: report, version: version)
    try encoder.encode(rules).write(to: URL(fileURLWithPath: rulesPath))
    print("档位规则（\(rules.rules.count) 条）：\(rulesPath)")
}

print("")
print("动作\t组数\t人数\t±1次\t调参后±1\t分组\t现在\t推荐\t说明")
for row in report.rows {
    let tuned = row.tunedWithin1.map { String(format: "%.0f%%", Double($0) / Double(max(1, row.sets)) * 100) } ?? "—"
    print([row.exerciseName, "\(row.sets)", "\(row.subjects)",
           String(format: "%.0f%%", row.within1Rate * 100), tuned,
           String(format: "%.0f%%", row.firedRate * 100),
           row.currentTier.title, row.recommendedTier.title, row.note].joined(separator: "\t"))
}

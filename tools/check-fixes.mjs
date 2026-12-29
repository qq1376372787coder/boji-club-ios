// 检查本地源码目录相对仓库 main 的差异，并核对已知的 Xcode 26 / Swift 6.2 修复点是否还在。
// 用法: node ios-ship/tools/check-fixes.mjs <本地源码根目录（含 BojiClub_Optimized_v18.3_UI/ 这一层）>
import { createHash } from 'node:crypto';
import { readFileSync, existsSync, readdirSync } from 'node:fs';
import path from 'node:path';

const src = process.argv[2];
if (!src) { console.log('用法: node tools/check-fixes.mjs <本地源码根目录>'); process.exit(1); }
const PREFIX = 'BojiClub_Optimized_v18.3_UI/';
const HDR = { authorization: 'Bearer ' + process.env.GITHUB_TOKEN, accept: 'application/vnd.github+json', 'x-github-api-version': '2022-11-28', 'user-agent': 'mcode-ios-ship' };

const res = await fetch('https://api.github.com/repos/qq1376372787coder/boji-club-ios/git/trees/main?recursive=1', { headers: HDR });
if (!res.ok) { console.error('取远端 tree 失败 ' + res.status); process.exit(1); }
const remote = new Map((await res.json()).tree.filter(e => e.type === 'blob' && e.path.startsWith(PREFIX)).map(e => [e.path, e.sha]));

function walk(dir, base = dir) {
  const out = new Map();
  if (!existsSync(dir)) return out;
  for (const e of readdirSync(dir, { withFileTypes: true })) {
    const p = path.join(dir, e.name);
    if (e.isDirectory()) { for (const [k, v] of walk(p, base)) out.set(k, v); }
    else out.set(path.relative(base, p).replace(/\\/g, '/'), p);
  }
  return out;
}
const gitSha = (b) => createHash('sha1').update('blob ' + b.length + '\0').update(b).digest('hex');
const toLF = (b) => Buffer.from(b.toString('binary').replace(/\r\n/g, '\n'), 'binary');

const local = walk(src);
const real = [], added = [], removed = [];
for (const [rel, abs] of local) {
  const rp = PREFIX + rel;
  if (!remote.has(rp)) { added.push(rel); continue; }
  const raw = readFileSync(abs);
  if (gitSha(toLF(raw)) === remote.get(rp) || gitSha(raw) === remote.get(rp)) continue;
  real.push(rel);
}
for (const p of remote.keys()) if (!local.has(p.slice(PREFIX.length))) removed.push(p.slice(PREFIX.length));

console.log('=== 差异（相对 main）===');
console.log('仓库=' + remote.size + '  本地=' + local.size + '  真实改动=' + real.length + '  新增=' + added.length + '  删除=' + removed.length);
real.forEach(x => console.log('  M ' + x));
added.forEach(x => console.log('  + ' + x));
removed.forEach(x => console.log('  - ' + x));

// 已知修复点：缺失的会被重新应用（用户本地 Xcode 没有这些问题，打包时会还原）
const CHECKS = [
  ['BojiClub/AppStore.swift', /import SwiftUI/, 'AppStore: 补 import SwiftUI'],
  ['BojiClub/BojiDayFilmScenes181.swift', /MoveChip/, 'BojiDayFilmScenes181: 抽出 MoveChip'],
  ['BojiClub/MealEditorView.swift', /let primaryWave: Double|let wave: Double/, 'MealEditorView: 拆开 y 表达式'],
  ['BojiClub/ManagedPlanEditor126.swift', /bojiRemoveElementAt/, 'ManagedPlanEditor126: 泛型 helper（Swift 6.2 remove(at:) 二义）'],
  ['BojiClub/BojiPlanPoster197.swift', /folderURL = docs\.appendingPathComponent[\s\S]{0,400}NotificationCenter\.default\.addObserver/, 'BojiPlanPoster197: 观察者注册顺序'],
  ['BojiClub/Boji180Workout.swift', /day\.workoutStartedAt/, 'Boji180Workout: ConfirmedTraining 字段引用'],
  ['BojiClub/Boji180Workout.swift', /monthItems\.reduce/, 'Boji180Workout: ViewBuilder 里的 for 循环'],
  ['BojiClub/WorkoutView.swift', /\.background \{/, 'WorkoutView: background 基础重载'],
  ['BojiSharedMotion/BojiQ2Foundation.swift', /let lrx = gx \* cSign/, 'BojiQ2Foundation: 自赋值 lrx = lrx'],
  ['BojiSharedMotion/BojiQ2Foundation.swift', /(#if os\(iOS\) \|\| os\(macOS\)[\s\S]{0,240}MLModel\.compileModel\(at: rawModelURL\))|(\#if os\(watchOS\))/, 'BojiQ2Foundation: watchOS 不可用 compileModel'],
  ['BojiSharedMotion/BojiQ2Foundation.swift', /(let gMean = gMeanRaw\.count >= 3)|(meanGravityTuple\(samples:)/, 'BojiQ2Foundation: meanGravity 返回 [Double]?'],
  ['BojiClubWatch/WatchWorkoutManager.swift', /var exercise: BojiWatchExerciseItem[\s\S]{0,600}var family: BojiMotionFamily/, 'WatchWorkoutManager: exercise/family 改为 var'],
  ['BojiClub/BojiMinimalUI220.swift', /(guard let m = dayHealth\?\.steps else)|(guard let v = dayHealth\?\.steps\?\.value)/, 'BojiMinimalUI220: 扁平可选链 ?.value.map'],
  ['BojiClub/BojiStudioV3.swift', /(todayHealth\?\.steps\.flatMap \{ m in m\.value)|(guard let v = todayHealth\?\.steps\?\.value)/, 'BojiStudioV3: 扁平可选链 ?.value.flatMap'],
  ['BojiClub/BojiMinimalUI220.swift', /enum BojiTrainingSkyKind222:[^{]*Hashable/, 'BojiMinimalUI220: 枚举补 Hashable（.id(skyKind) 要求）'],
  ['BojiClub/BojiMinimalUI220.swift', /\.bojiScrollBounce\(\)/, 'BojiMinimalUI220: scrollBounceBehavior 改用 bojiScrollBounce（部署目标 iOS 16.0）']
];
console.log('=== 修复点状态 ===');
const missing = [];
for (const [rel, re, label] of CHECKS) {
  if (!local.has(rel)) { console.log('  [跳过] 文件不在本版里，无需修复: ' + label); continue; }
  const ok = re.test(readFileSync(path.join(src, rel), 'utf8'));
  console.log('  ' + (ok ? '[在] ' : '[缺] ') + label);
  if (!ok) missing.push(label);
}
console.log('=== 需要重新应用的修复: ' + missing.length + ' ===');
missing.forEach(x => console.log('  - ' + x));

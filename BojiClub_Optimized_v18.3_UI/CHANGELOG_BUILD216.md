# BojiClub BUILD 216 全面优化升级日志

## 一、Apple Watch 与跨端联动（#1, #2, #3）
1. **手表全面支持 0 重量记录**
   - 统一手表与手机的负重录入规则：`BojiWatchExerciseItem.allowsZeroWeight` 放开所有非计时动作。
   - 未填写重量时提供橙色「无负重 (0) 完成 / 按 0 确认」一键确认；在手表端用数码表冠从 `> 0` 主动调低至 `0` 时自动确认为 0 重量，不再锁回 `—`。
2. **修复手表组间休息点击「跳过」偶发闪回休息页**
   - `WatchWorkoutManager.skipRest()` 跳过前记录 `skippedDeadline`、`localRestSkippedAt` 与 `lastAppliedRestUpdatedAt`，同时清空持久化腕端休息字段。
   - 加固 `applyPhoneRestState`（含暂停态与进行中态）及 `syncPhoneRestDeadline`，对 3.5 秒窗口内 ±5 秒的迟到旧快照进行防复活拦截。
   - 手机端 `BojiWatchSyncService` 收到 `.skippedRest` 后立即冲刷 `WCSession.applicationContext` 中的休息态与计划快照。
3. **修复手表开启有氧训练时手机进入错误界面**
   - `ClubAIShell` 拦截手表发起的室内有氧与户外跑步 `.bojiWatchWorkoutDidStart` 广播，避免抢占或冲掉 `BojiCardioCockpitRootView`；点击通知/回跳时优先恢复手表主导有氧驾驶舱。

## 二、训练计划、日历与训练包系统全面整治（#4, #9, #10, #11）
4. **计划与日历核心链路深度修复**
   - **实例标签去重**：广场/导入/计划包每次应用生成独立实例 ID（`plan190-<cardID>/<8位随机>`），彻底根治「加入 → 结束 → 再加入同一计划」时新计划被旧 `ended` 动作污染变成僵尸计划的问题；同时保持对旧版无后缀 ID 的向下兼容。
   - **空壳场次判忙修复**：新增 `WorkoutSessions.hasLiveSession(_:)` 与 `pruneEmptyUnstarted(_:)`，结束计划或覆盖日程后自动清理空壳 `WorkoutSession`，不再误判空日为忙碌并触发「未写入日历 / 可用日期不足或排期未保存」。
   - **云同步删除墓碑补全**：循环排期替换旧计划日程时同步写入 `deletedExerciseIDs`，杜绝云端合并时旧动作复活。
   - **扫描跨度与冲突替换**：循环排期扫描上限由写死 84 天扩展至 `min(126, length + 42)`；修复 `endOtherPlans195` 在旧计划仅剩休息日时跳过结束的问题；计划包应用前增加冲突替换确认弹窗；结束广场计划时同步 `DELETE /plans/{id}/follow`；工作台冲突覆盖时先规范结束旧活跃计划。
   - **真正实现双向对调**：计划调期新增 `MoveMode.swap`，支持与目标日双向互换而非只能替换或顺延。
   - **月历性能与兜底修正**：`PlanDayStatus.resolve` 优化为单遍 $O(N)$ 收集失效/已替代计划 ID，消除陈旧版本误标休息日。
5. **新建计划默认「练几休几」（#9）**
   - `BojiPlanComposerModel196` 模式顺序调整为 `[.loop, .weekdays]`，默认 `.loop` 并在初始化时同步模板；`PlanView`（AI 规划）默认排期模式亦调整为 `"cycle"`（「练几休几」）。
6. **系统自带官方精选训练包开放删除与一键恢复（#10）**
   - 列表长按菜单、预览页、详情更多菜单均开放官方精选训练包删除按钮；删除后遵守墓碑不复活，并在「官方精选」底部与空态提供一键恢复入口。
7. **计划移到下一天后当天仍可随时开始训练（#11）**
   - `PlanDayStatus.resolve` 优先判断当天真实训练记录与自由训练，再判断 `.moved`；新增自由训练/补记/手表开练时自动清除过期 `plannedMoveDestination`。
   - `PlanDaySummaryCard` 与 `BojiPlanBoardView195` 在 `.moved` 状态下展示「原计划已移至 M月d日 + 查看去向 ›」并完整保留「开始训练 / 选择训练包 / 开始自由训练」操作按钮。

## 三、补记训练、记录组数与表单交互修复（#5, #6, #7, #12, #13, #14）
8. **补记训练进入动作库无返回键（#5）**
   - `BojiBackfill214` 的动作库全屏弹层重置 `clubPushed132` 与 `clubEmbeddedNavigation132` 环境并提供显式「返回」按钮（并同步补齐 `AIViews` 历史分析抽屉的模态导航环境）。
9. **整餐营养快捷编辑弹窗视觉与保存修复（#6）**
   - 按 Boji Design System v3.1 重构 `MealMacroQuickEditSheet`：标准 `NavigationStack` + `.bojiSheetBackground(Color.appBackground)` + 系统拖条，彻底消除 iOS 26 外圈白边与假箭头；改为字符串草稿并在点击右上角「完成」时直接解析、落盘、回调并关闭抽屉。
10. **精简 AI 服务说明（#7）**
    - 移除 `BojiAIServiceInfoSheet` 中重复冗余的「这份内容使用的模型」区块。
11. **「我的」页信息架构优化（#12）**
    - 将头像下「累计训练」改为可直接轻点编辑的「身高（cm）」；因头像/昵称与身高均可直接点按编辑，移除右上角冗余铅笔编辑菜单，只保留极简圆形玻璃「设置」按钮。
12. **记录组数仅预填下一组（#13）**
    - `WorkoutView` 仅向当前动作紧邻的下一待完成组传递本场上一组重量/次数预填提示，后续未完成组不再整列预填（同时保留键盘内「同上组」快捷按钮）；实时训练中在已完成组后连点「添加一组」亦不再批量污染后续组。
13. **「添加一组」按钮可靠右对齐（#14）**
    - 修复空 `Group` 在 SwiftUI 中折叠为 0 宽导致按钮靠左的布局 Bug，无错误时用 `Spacer(minLength: 0)` 稳定右对齐。

## 四、计划详情页与封面视觉重构（#8）
14. **按 Boji Design System v3.1 全面重塑计划详情页与循环封面**
    - 收藏与分享收纳进顶部导航栏；改为紧凑横排 Hero（84×108 封面缩略图 + 22pt 标题 + 作者 + 真实本地跟练态可点击胶囊，直达「我的计划」）+ 可折叠简介。
    - 新增 4 列等宽指标 `BojiCard`（周期 / 节奏 / 每次 / 适合），时长按训练日均值统一消除前后矛盾。
    - 修复 `detectedRhythmDetail` 缺少分隔符导致的「练1休13个训练包」粘连；重写 `BojiPlanText190.short` 智能提取核心分化标签，彻底消除「推·」「胸与」「背与」「腿与」截断。
    - 轻量化 `BojiPlanWeekGrid190` 卡片格子，将节奏选择胶囊、循环网格与规格参数统一收纳进同一张 `BojiCard`。
    - 训练日卡片支持一键「展开全部 / 收起全部」，去掉重复单字前缀，展开动作采用内嵌浅底容器；评论区改为自适应高度纵向 `BojiCard`，告别大块空白横滑卡；底部接入常驻 L2 `BojiBottomBar`。
    - `BojiTypeCover` 与 `BojiPlanPoster197` 全面适配循环计划封面，按真实循环节拍渲染节奏标签与节拍条，不再硬写「每周 X 练」。

## 五、用户反馈专项升级（锁屏保护自愈 / 日历提前平移 / 健康运动导入）
15. **根治锁屏后台唤醒误报「本机记录恢复」假损坏**
    - **统一文件保护等级**：核心记录快照（`records-user-{id}-v1.json`）、日志（`.journal`）、领域命令队列（`domain-commands`）、`LocalRecoveryTransaction`、`AccountProfileCacheStore` 与媒体目录标记（`.protection-v5-afua`）全部升级为 `.completeFileProtectionUntilFirstUserAuthentication` / `.completeUntilFirstUserAuthentication`，与 Keychain 的 `AfterFirstUnlock` 对齐，并对存量 `.complete` 文件做无感平滑迁移。
    - **锁屏静默等待与自动自愈**：新增 `AppStore.isFileProtectionLockedError` 精准区分「锁屏权限受限」与「真实文件损坏」；锁屏期读取受限时进入静默 `awaitingProtectedDataUnlock` 状态（绝不弹假损坏条、绝不向小组件或手表刷空计划），在收到 `UIApplication.protectedDataDidBecomeAvailableNotification` 或回到前台时无感自动重试，并通过 `protectedDataRecoveryRevision` 可靠补发手表同步与云端同步（杜绝通知先后顺序竞态）。
    - **修复页体验优化**：若用户手动点击「重新读取本机记录」恢复成功，触发成功震动与提示并在无其他异常项时自动关闭抽屉。
16. **日历支持把后面训练提前挪到今天并顺延平移（含全链路联动）**
    - **放开「挪到今天」**：`PlanMoveRules.preview` 与 `PlanMoveSheet` 放开选择今天（未开始、非保护日），日历格子明确标示「今天」。
    - **统一规划器 `PlanMovePlanner` + 双排预览条 `PlanMoveTimelinePreviewCard`**：支持 3 种策略——「插入目标日，原安排顺延平移（推荐）」「仅对调」「替换」，并在往前提前时提供可选开关「后面日历也整体顺延 1 天」（例如 `13胸/14背/15肩/16休/17胸` 把 15 号挪到今天时，可一键变成 `13肩/14胸/15背`，并按需将 17 号及后续一并顺延 +1 天），操作前直观展示改前/改后双排日历对比。
    - **三端入口打通**：今日「调整」菜单新增「提前练后面的课」，`PlanMoveSheet`、「提前练后面的课」`AdvanceWorkoutView` 以及 `BojiPlanBoard195` 计划板拖拽调期全部接入顺延平移能力，并在移动后自动清理源日空壳场次。
17. **Apple Watch 自带「体能训练」同步导入计入当日运动**
    - **一键计入运动**：打通全 App 4 处直达入口——「我的 → 健康同步」「我的 → 穿戴设备 → Apple Watch → 导入 Apple 健康其他运动」「训练页 → 开始训练面板 → 从 Apple 健康导入其他运动」「训练日卡片 → 调整菜单 → 从 Apple 健康导入其他运动」，同时训练卡与记录页当日有外部运动时也会直接展示「计入运动」胶囊按钮；`HealthConnectionsView` 置顶「计入当日其他运动」区块并支持页内切换今天/昨天/历史日期，刷新后自动同步写入本机存储。
    - **可配置自动导入**：在「我的 → 健康同步」中新增「外部运动自动计入」开关、最短有效时长（5/10/15/20/30 分钟，默认 15 分钟）与运动类型多选清单（默认勾选骑行、徒步、跑步、游泳、瑜伽等，默认排除日常步行与力量训练防误打卡）。
    - **全链路防重与安全护栏**：
      - 多场次独立并存：若当天仍有未开始的力量训练计划，导入外部运动绝不覆盖计划，首页与计划页仍正常保留「开始训练」入口；
      - 零重复显示与零重复热量：`BojiExternalWorkouts.visible` 按 `importedHealthWorkoutID` 自动去重，`BojiStrengthEnergy` 按实测标记不二次叠加估算消耗，`ClubWorkoutSummaryView` 拦截绝不二次写回 Apple 健康；
      - 删除防复活：用户删除已导入的外部运动场次（或清空当日训练）时自动记录忽略名单，开启自动导入时不会再次反复拉回；云同步与 `saveHealthIfChanged` 全链路保持一致。

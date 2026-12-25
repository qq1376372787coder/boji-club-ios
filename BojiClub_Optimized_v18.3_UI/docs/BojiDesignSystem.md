# BOJI 设计体系 v3.1（BUILD197-v13 补充）

- **计划封面和训练包封面同一家族**：孔版纸底（`BojiPosterInk.paper`）+ `BojiPosterFont.heavy` + `BojiPaperGrainLayer`；计划封面的主图形是一周 7 天的部位色条（`BojiPlanPoster197`）。这是 v3「内容层用实色卡」之外唯一允许的「纸面」，只用在封面 / 分享海报上，页面和卡片本身仍是墨色 + 实色卡。
- **不用 `hashValue` 选颜色 / 编号 / 基数**（每次启动都不同）：用 `BojiStableHash197`。
- **饮食两张主卡**：一张卡只回答一个问题。热量卡 = 一天的余额曲线（`BojiEnergyCard197`），营养卡 = 一句话 + 三个状态胶囊（`BojiNutritionPlate197`）。数字能不出现就不出现，细节放进 ⓘ / 详情。
- **计划制作台只有一个**（`BojiPlanWorkbench197`）：所有「编排 / 新建计划」入口都进它，文案统一「编排计划」。
- 空状态用示意封面时只画形状，不写假的周数 / 人数。

# BOJI 设计体系 v3（BUILD196）

> v2 解决了「首页舞台级」和「精致原生」两种页面的分工；v3 解决「同一种页面长得不一样」：卡片 5 套、字号 70 种、写死颜色 700 多处、玻璃被当成内容卡用、浏览页全是半屏弹窗。
> 代码在 `BojiClub/BojiDesignSystem196.swift`（token + 9 个组件）、`BojiClub/BojiNavigation196.swift`（push 规则与助手）、`BojiClub/BojiIslandPrinter196.swift`（签名动效）。
> 检查脚本 `scripts/lint_design_tokens.py` 已按 v3 规则改写。

## 1. 表面三层（最重要的一条）

| 层 | 用途 | 材质 |
|---|---|---|
| L0 页面 | 页面底色 | `Color.appBackground`；舞台页可以有一层极淡的主题渐变 |
| L1 内容 | 内容卡、列表组、状态区 | `BojiCard` / `.bojiCard()`：实色 secondarySystemGrouped，圆角 27（= 系统分组列表），无阴影；浅色不描边，深色 6% 白内描边 |
| L2 控件 | 浮在内容上的：底部主按钮栏、返回 / 更多圆钮、提示条、Tab 栏 | `.bojiControlGlass(in:)`：iOS 26 系统液态玻璃；更早系统 ultraThinMaterial + 0.5pt 高光描边 |

**玻璃不进内容层。** `BojiGlassCard` 的名字保留，但它画的就是 L1 实色卡（`ClubGlassSurface` 已改）。

## 2. Token

| 类别 | 档位 |
|---|---|
| 圆角 | 10（标签、小缩略图）/ 16（行、内嵌块）/ 22（图片、封面缩略）/ 27（内容卡，= 系统分组列表）/ 30（大封面、全屏卡）；按钮、标签一律胶囊；全部 `.continuous` |
| 字号 | 11 / 13 / 15 / 17 / 22 / 28 / 34；≥36 的展示数字不限。新代码优先用 `.font(.headline)` 这类系统样式（跟随动态字体） |
| 数字 | SF Rounded + `.monospacedDigit()` + `contentTransition(.numericText())`；衬线只留给海报 |
| 颜色 | 墨色（label / secondaryLabel / tertiaryLabel）+ 一个主题强调色 + 语义色 `BojiSemantic.success / warning / danger`（只表示状态，不做装饰）。部位色只在图表里出现，不做大面积实心块 |
| 间距 | 4 的倍数：页边距 20、卡内 16、卡间 12、区块 32 |
| 分隔线 | `ListRowHairline` / `AppListHairline`（1/scale，separator 色）。自绘列表页整页关系统分隔线 |
| 动效 | `BojiDS3.Motion.spring / quick`；只用缩放、模糊、透明度、位移；「减弱动态效果」打开时 0.2 秒淡入淡出 |

## 3. 组件（只用这些）

`BojiCard`、`BojiSectionLabel`、`BojiStatusRow`（状态行：绿对勾 / 橙叹号 / 灰圈 / 文字）、`BojiStatusHero`（状态页头：图标阵列 + 居中标题 + 说明）、`BojiBigNumber`、
`BojiPrimaryButtonStyle`（墨色胶囊 54pt）、`BojiGlassButtonStyle`（玻璃胶囊）、`BojiGlassCircleButton`、`BojiBottomBar`（底部玻璃主按钮栏）、`BojiToastCenter`（全 App 唯一提示条出口）。

## 4. 版式（来自参考截图）

| 版式 | 用在 |
|---|---|
| 状态页（图 + 居中标题 + 状态行 + 胶囊按钮） | Apple Watch、空状态（我的计划、计划广场）、同步、健康权限 |
| 设置分组（灰色小节标题 + 圆角组 + 行副标题） | 所有设置类页面 |
| 全屏付费墙 | 会员页（全屏呈现） |
| 底部玻璃提示条 | 保存成功、PR、日报记录有更新 |

## 5. 呈现方式（导航）

- A 浏览 / 编辑页 → push：`.bojiPush(item:)` / `.bojiPush(isPresented:)`（自动加 `clubPushDestination132` 和隐藏 Tab 栏，退场时保留内容不闪白）。
- B 沉浸流程 → 最上层全屏：开训（训前准备 → 3-2-1 → 记录组数 → 结束确认 → 训练小票）、记一餐、会员。
- C 一个输入、马上回去 → 半屏 sheet：记体重、营养目标、日期、分享、组类型、筛选、排序、计划广场「加入」。
- `navigationDestination` 一律挂在页面根上，不放进 LazyVStack / 卡片里（会被忽略）。
- push 页面里不出现「关闭」；用 `SheetOnlyDismissButton` 的按钮只在 sheet 里出现。

## 6. 签名动效：灵动岛打印

`BojiIslandPrinter`：灵动岛横向展开成出票口，卡片分段送出，最后撕下。只用在三处：入会卡（新手引导）、训练小票（完成训练）、（可选）晨间日报封面。别的地方不要再加。

## 7. v2 → v3 基线

圆角档位从 8 / 14 / 22 / 32 改成 10 / 16 / 22 / 27 / 30，BUILD196 把非舞台页的写法统一量化了一遍（圆角 157 处、字号 455 处），
基线按 v3 规则重算（`python3 scripts/lint_design_tokens.py --rebase-v3`，只在升级规则时用一次）。之后照旧只降不升。

---

# BOJI 设计体系 v2（BUILD195）

> 目的：把「首页舞台级」的审美变成规矩，让新页面不再一个样、旧页面按批升级，最后没有「贫富差距」。
> 代码在 `BojiClub/BojiDesignSystem195.swift`（token、二级页骨架、新页面调色板）和 `BojiClub/BojiMaterial194.swift`（材质色、纹理、音效）。
> 检查脚本：`scripts/lint_design_tokens.py`（出包前跑，新增违规会报错）。

## 1. 两种页面：舞台页很少，绝大多数是「精致原生」

**舞台页**（一件可以直接玩的器物，数据就是器物的状态）只留给少数入口：
- 首页的黑胶唱机 / 恢复地图 / 冰箱门；
- 成长季（奖牌架）和俱乐部（会所的一面墙）。

**其它所有页面走「精致原生」**，不放可交互的图形、不做拟物道具：
- iOS 液态玻璃卡片（`BojiGlassCard`）做容器，背景是系统页面底色；
- 清楚的字号层级：一个 28pt 页面标题，17pt 区块标题，15pt 正文，13pt 说明；
- 大留白，一屏只有一个重点（一个大数字或一句结论）；
- 颜色克制：墨色系 + 一个主题强调色；需要区分类别时用低饱和的部位色（`BojiPalette195`）；
- 用文字和数字说话，图形只用在真的帮助理解的地方（细环、分段条、色块、热力格）；
- 动效只用在切换和反馈上（展开、换页、按下），不加装饰性的循环动画和音效。

> 11.27 修正：BUILD195 初版把「我的计划 / 计划广场 / 全部报告 / 饮食营养 / 手账卡」都做成了器物（白板、唱片店、报刊架、餐盘、手账本），属于过度解读，已全部改回精致原生。

## 2. 二级页统一骨架

`BojiPageScaffold195(title:subtitle:)`：顶部一行 28pt 大标题 + 一句说明（可选右侧器物缩略），下面只用 `BojiGlassCard`。
不再直接用系统分组列表（insetGrouped List / Form）的默认样子做内容页；纯设置类页面可以保留 List，但行统一用 `ClubAINavRow`。

## 3. Token

| 类别 | 档位 |
|---|---|
| 圆角 | 8（小块）/ 14（行、内嵌卡）/ 22（卡片）/ 32（大封面、弹出页）；≤4 的细节不限 |
| 字号 | 11 / 13 / 15 / 17 / 22 / 28 / 34；≥36 的展示数字不限 |
| 颜色 | 墨色系（`BojiColor.text*`）+ 主题强调色 + 材质色（`BojiMaterial194`）+ 新页面调色板（`BojiPalette195`）。页面文件里不写 `Color(red:)` |
| 卡片 | 只用 `BojiGlassCard`；白卡 `cardSurface` 和 `ClubCard` 逐步替换 |

部位色（低饱和，磁贴 / 封套 / 餐盘共用）：推 = 珊瑚、拉 = 雾蓝、腿 = 沙黄、核心 = 鼠尾草绿、有氧 = 雾灰蓝。

## 4. 动效 3 层

| 层 | 什么时候 | 规矩 |
|---|---|---|
| 静息 | 什么都不做 | 不动；最多跟着手机倾斜轻轻晃（≤3°） |
| 反馈 | 手指操作 | 1:1 跟手，松手用弹簧（`BojiDS.Motion.follow`） |
| 事件 | 通关、落钩、开门、翻牌 | 只播一次，配触感和声音（`BojiDS.Motion.event`、`BojiSound194`、`BojiHaptics`） |

不用循环弹跳；「减弱动态效果」打开时全部静止、状态直接切换。

## 5. 检查脚本

```
python3 scripts/lint_design_tokens.py            # 出包前必须通过（没有新增违规）
python3 scripts/lint_design_tokens.py --report   # 每个文件还剩多少违规（升级进度）
python3 scripts/lint_design_tokens.py --update-baseline   # 某个文件改好后把基线降下来（只降不升）
```

BUILD195 时的存量：写死颜色 634 处、圆角不在档位 325 处、字号不在档位 969 处（记在 `scripts/design_baseline.json`）。
BUILD195 新写的文件（`BojiPlanBoard195` / `BojiPlanSquareFeed195` / `BojiDiet195` / `BojiDesignSystem195` / `BojiSenseFieldTest195`）都是 0。

## 6. 页面等级表

A = 已按 v2 做过（舞台页或精致原生页）；B = 基本统一（玻璃卡片骨架，排版和层级还要打磨）；C = 待升级（系统列表默认样子 / 混用卡片）。
按文件自动统计（同一文件里多个页面取同一等级，升级时逐个核对）。

| 等级 | 页面数 |
|---|---|
| A | 10 |
| B | 82 |
| C | 52 |

| 等级 | 文件 | 页面标题 |
|---|---|---|
| A | BojiClubWall194.swift | 俱乐部 |
| A | BojiHomeStage182.swift | 我的画面 |
| A | BojiMedalRack194.swift | 成长季 |
| A | BojiRunViews.swift | 校准跑步机里程 |
| A | BojiRunViews.swift | 补录跑步记录 |
| A | BojiThemeEngine.swift | 主题设置 |
| A | BojiThemeEngine.swift | 组数与重量 |
| A | BojiThemeEngine.swift | 训练包预览 |
| A | BojiThemeEngine.swift | 设置 |
| A | BojiThemeEngine.swift | 选择动作 |
| B | AIViews.swift | AI 服务说明 |
| B | AIViews.swift | 日报 |
| B | BojiAuthAndOnboarding.swift | 登录码登录 |
| B | BojiCommunity189.swift | 分享作品 |
| B | BojiCommunity189.swift | 拉黑名单 |
| B | BojiCommunity189.swift | 新建小队 |
| B | BojiCommunity189.swift | 申诉 |
| B | BojiCoreSupport.swift | 为(weekdays[route.index])选训练包 |
| B | BojiCoreSupport.swift | 云端分析说明 |
| B | BojiCoreSupport.swift | 同步与诊断 |
| B | BojiCoreSupport.swift | 补充训练条件 |
| B | BojiCoreSupport.swift | 选择动作 |
| B | BojiCoreSupport.swift | 选择训练包填入 |
| B | BojiGrowthClub190.swift | 俱乐部设置 |
| B | BojiGrowthClub190.swift | 奖励盒 |
| B | BojiGrowthClub190.swift | 我的奖励 |
| B | BojiPackMarket189.swift | 作者主页 |
| B | BojiPackMarket189.swift | 写评价 |
| B | BojiPackMarket189.swift | 训练包市场 |
| B | BojiPackShare189.swift | 分享训练包 |
| B | BojiPackShare189.swift | 扫一扫 |
| B | BojiPackShare189.swift | 朋友分享的训练包 |
| B | BojiPlanSquare190.swift | 加入我的计划 |
| B | BojiPlanSquare190.swift | 发布计划 |
| B | BojiPlanSquare190.swift | 我发布的计划 |
| B | BojiRecordsDashboard.swift | 今日餐次记录 |
| B | BojiRecordsDashboard.swift | 体脂率与腰围 |
| B | BojiRecordsDashboard.swift | 动作进步 |
| B | BojiRecordsDashboard.swift | 每一组 |
| B | BojiRecordsDashboard.swift | 消耗与摄入 |
| B | BojiRecordsDashboard.swift | 热量预算明细 |
| B | BojiRecordsDashboard.swift | 突破与动作档案 |
| B | BojiRecordsDashboard.swift | 肌群分布明细 |
| B | BojiRecordsDashboard.swift | 自定义记录卡片 |
| B | BojiRecordsDashboard.swift | 营养素配比明细 |
| B | BojiRecordsDashboard.swift | 训练 |
| B | BojiRecordsDashboard.swift | 训练负荷 |
| B | BojiRecordsDashboard.swift | 训练趋势 |
| B | BojiRecordsDashboard.swift | 记录 |
| B | BojiRecordsDashboard.swift | 记录体重 |
| B | BojiRecordsDashboard.swift | 选择日期 |
| B | BojiRecordsDashboard.swift | 选择统计区间 |
| B | BojiReportExperienceViews.swift | (item.category) (item.title) |
| B | BojiSenseFlywheelDataView.swift | 动作数据 |
| B | BojiSenseHubView.swift | AirPods |
| B | BojiSenseHubView.swift | Apple Watch 教程 |
| B | BojiSenseHubView.swift | 关于自动识别 |
| B | BojiSenseHubView.swift | 穿戴设备 |
| B | BojiSenseSupportedExercisesView.swift | 支持的动作 |
| B | BojiSenseTryOutView.swift | 体验一下 |
| B | BojiSenseViews.swift | 开发者调试 |
| B | BojiStudioProfileViews.swift | 体格资料与目标 |
| B | BojiStudioProfileViews.swift | 每日饮食目标说明与修改 |
| B | ClubAdaptive.swift | 全部报告 |
| B | ExerciseLibraryView.swift | 动作筛选 |
| B | ExerciseLibraryView.swift | 我的动作 |
| B | MealEditorView.swift | 修改记录时间 |
| B | MealEditorView.swift | 继续草稿或新建 |
| B | MealEditorView.swift | 编辑食材明细 |
| B | NativeInterface132.swift | 我的计划 |
| B | NativeInterface132.swift | 账号 |
| B | NativeInterface132.swift | 隐私与关于 |
| B | NutritionView.swift | 餐食详情 |
| B | NutritionView.swift | 饮食 |
| B | NutritionView.swift | 饮食历史 |
| B | PlanView.swift | 核对计划变更 |
| B | PlanView.swift | 沿用上一周计划 |
| B | PlanView.swift | 调整动作与组数 |
| B | PlanView.swift | 调整方案 |
| B | ProfileView.swift | 云端照片与同步 |
| B | ProfileView.swift | 头像与昵称 |
| B | ProfileView.swift | 导出与备份 |
| B | ProfileView.swift | 裁剪头像 |
| B | ProfileView.swift | 通知与提醒 |
| B | RevenueCatViews.swift | 购买服务检查 |
| B | WeeklyReportPage.swift | 往期周报 |
| B | WorkoutView.swift | 动作计时 |
| B | WorkoutView.swift | 提前训练 |
| B | WorkoutView.swift | 更换动作 |
| B | WorkoutView.swift | 有氧记录 |
| B | WorkoutView.swift | 调整动作顺序 |
| B | WorkoutView.swift | 选择动作 |
| C | AICards.swift | 核对资料变更 |
| C | BodyFactsView.swift | 记录身体数字 |
| C | Boji180Settings.swift | 致谢与素材授权 |
| C | BojiComponents.swift | 存为训练包 |
| C | BojiComponents.swift | 选择有氧训练 |
| C | BojiDietJournal189.swift | 海报预览 |
| C | BojiHitchMonitor.swift | 卡顿监测 |
| C | BojiMusicPicker187.swift | 选择音乐 |
| C | BojiObservationHubView.swift | Club AI 实验室 |
| C | BojiObservationHubView.swift | 生成设置 |
| C | BojiRunPoster179.swift | 分享跑步 |
| C | BojiSenseQuality188.swift | 识别准确率 |
| C | BojiSettings178.swift | 权限管理 |
| C | BojiStudioV3.swift | 自定义首页卡片 |
| C | BojiWorkoutPoster.swift | 分享训练 |
| C | ClubPlanFollowupView.swift | 方案执行跟进 |
| C | FoodComponents.swift | 食材详情 |
| C | HealthViews.swift | 健康与穿戴同步 |
| C | ManagedPlanEditor126.swift | 核对计划更改 |
| C | ManagedPlanEditor126.swift | 编辑计划 |
| C | ManagedPlanEditor126.swift | 选择动作 |
| C | ManualPlanView.swift | 我的计划模板 |
| C | ManualPlanView.swift | 确认计划 |
| C | ManualPlanView.swift | 自由创建计划 |
| C | ManualPlanView.swift | 选择动作 |
| C | MealBatchReviewView.swift | 核对识别结果 |
| C | MemberFeedbackViews128.swift | 反馈与回复 |
| C | MemberFeedbackViews128.swift | 反馈详情 |
| C | OnboardingV2.swift | 从照片导入 |
| C | OnboardingV2.swift | 完成这次引导 |
| C | OnboardingV2.swift | 恢复未提交修改 |
| C | OnboardingV2.swift | 核对资料 |
| C | PlanHubViews.swift | 只做一部分 |
| C | PlanManagement.swift | 我的计划 |
| C | PlanManagement.swift | 挑选动作开练 |
| C | PlanManagement.swift | 追加动作 |
| C | PlanShiftViews.swift | 换一天练 |
| C | PlanShiftViews.swift | 调整日期 |
| C | ProductArchitecture.swift | 历史计划 |
| C | ProductArchitecture.swift | 当时保存的安排 |
| C | ProductArchitecture.swift | 添加到 (ClubDates.label(selectedDate)) |
| C | RecordRepairViews.swift | 核对运动文件 |
| C | RecordRepairViews.swift | 记录与照片修复 |
| C | ReportLibraryView.swift | 28 天回顾 |
| C | ReportLibraryView.swift | 跳到某一天 |
| C | ReportShareViews.swift | 分享海报 |
| C | ReportShareViews.swift | 导出预览 |
| C | ReportShareViews.swift | 自由海报编辑器 |
| C | TaskCenterView.swift | 处理进度 |
| C | TrainingRegistrationViews.swift | 第 (number) 组 |
| C | WeeklyReviewView.swift | 周报 |
| C | WorkoutExperience125.swift | 第 (number) 组类型 |

### 升级批次

| 批次 | 页面 | 状态 |
|---|---|---|
| 一 | 饮食页（营养环 + 手账卡 + 热量卡 + 底部胶囊）、我的计划（周视图）、计划广场（封面卡片流）、全部报告（热力格 + 报告卡） | BUILD195 已做（精致原生） |
| 二 | 日报阅读页、周报阅读页、训练前准备、训练完成页 | 待做 |
| 三 | 训练包详情、动作库、身体记录、跑步完成页 | 待做 |
| 四 | 设置类二级页（套 `BojiPageScaffold195` 或统一 `ClubAINavRow`） | 待做 |

每批做完：重新跑一次本表（C 的数量就是进度），并 `--update-baseline`。


---

## v18 视觉收敛（审美与原生感）

一句话：**数字是主角，文字只做辅助；一个强调色；装饰全部去掉；动画只表达数据变化。**

### 1. 字体（`BojiType`，DesignTokens.swift）
- 只用 6 档：34 页面主数据 · 22 卡片主数据 · 17 正文 / 行内数字 · 15 次要 · 13 说明 · 11 单位与标签。
- 数字一律 `BojiType.metric(size)` = SF Rounded + 等宽数字；**衬线体（New York）只留给分享海报 / 手账 / 倒计时舞台**。
- 本次已把界面里 66 处衬线数字改成圆体，241 处零散字号（10.5 / 11.5 / 12 / 12.5 / 13.5 / 14 / 15.5 / 16 / 18 / 19 / 20 / 24 / 26 / 30 / 32）收到规范档位。

### 2. 卡片
- 内容卡只有一种：实色 `cardSurface`、圆角 27、内边距 16、无阴影。
- `BojiGlassCard` 历史调用点传的 16–26 圆角、12–18 内边距统一收口为 27 / 16（≤16 的内嵌小块保留）。
- 散落圆角 58 处收到 10 / 16 / 22 / 27 / 30。

### 3. 颜色
- 营养素三色只认 `BojiColor.macroProtein / macroCarbs / macroFat`（蛋白砖红、碳水麦金、脂肪雾蓝）。
  原来 6 套互相矛盾的配色（饮食卡蛋白蓝 / 脂肪粉、NutritionView 蛋白绿、能量环蛋白 emerald、日报、Studio、详情页各一套）全部改为引用这一套。
- 系统蓝不再用于选中态；选中态 = 墨色或「浮起的白片」。

### 4. 选择控件（`BojiPlanChoiceBar`）
- 从「一排黑底胶囊」改为系统分段控件样式：浅灰轨道 + 滑动的白色选中片（深色用 systemGray4）。

### 5. 封面（`BojiTypeCover`，BojiDesignSystem196.swift）
- 计划封面、训练包封面共用一套字体封面：6 个低饱和底色 × 3 种排版（数字 / 标题 / 节奏或部位）。
- 下线拟物模板：打卡卡、黑胶套、活页本；孔版、杠铃片、票根。rawValue 不变，已存数据无需迁移。

### 6. 空状态
- 没数据不画空坐标系、空仪表、空刻度条：用淡灰占位柱 + 一句话，或直接合并成一张「练过之后解锁」卡。


### 7. 提示（v18.3）
- 全 App 只有一种临时提示：`BojiToastCenter.shared.show(title, detail:, kind:)`。页面里不要自己画白块 / 胶囊 / 横幅。
- 标题 ≤ 12 字，补充信息放 `detail`；默认顶部出现；需要撤销时用 `actionTitle`。
- 玻璃表面统一用 `bojiLiquidGlass(in:)`：iOS 26 系统玻璃，更早系统用材质 + 细描边，不加阴影。

### 8. 长文阅读（v18.3）
- 日报 / 周报评分卡以下是一篇文章：章节头 28pt → 节内小标签 13pt 强调色 → 一句结论 22pt → 正文 17pt（行距 9）。
- 列表型内容（发现 / 行动）用大号浅灰序号，不用彩色竖条、不用横滑卡。引用用上标 + 文末参考。

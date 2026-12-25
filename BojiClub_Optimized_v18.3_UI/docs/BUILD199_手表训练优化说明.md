# BUILD199 手表训练体验优化（P0–P2）

本次修改覆盖反馈的 4 个问题，改动都在原有文件里完成，**没有新增需要加入 Xcode 工程的源文件**，工程文件 `project.pbxproj` 不用改。

---

## 一、改动总览

| 优先级 | 问题 | 结果 |
|---|---|---|
| P0 | 手机上舍弃训练，手表不同步 | 手机舍弃后手表立即丢弃同一场：结束会话、不写入健康、不回传结果；手表离线时，重新连上后也会丢弃。手表上也能舍弃，并同步到手机 |
| P0 | 手表开始有氧后，手机训练页不对 | 手机自动进入训练页，有氧卡片显示手表的实时用时、心率、千卡、距离，可以暂停、继续、结束；不再显示「开始爬坡机」和补录；顶部计时跟随手表 |
| P1 | 手表界面太长，没有分页逻辑 | 训练中改成左右滑动 4 页（控制 / 主页 / 指标 / 正在播放），每页一屏放完；重量和次数用表冠调 |
| P1 | 手表开练、手机没打开时没有任何反应 | 启动阶段就装好实时状态中枢；watchOS 10+ 用 HealthKit 训练镜像在后台拉起手机；锁屏和灵动岛实时活动不依赖界面 |
| P2 | 后台开不了实时活动的兜底 | iOS 17.2+ 请服务器用 push-to-start 代开；再不行发一条本地通知，点开直接进训练页 |

---

## 二、逐项说明

### P0-1 舍弃同步（双向）

**根因**
1. 手机舍弃后只重发了一次计划，没有发「舍弃」。
2. 手表判断是不是同一场用的是 `activeLiveSessionID`，它对有氧固定返回 nil，所以永远认不出是同一场。
3. 整场结果回传时，如果手机已经删了这一场，会回「记录仍保留在手表」，手表就一直卡在「待同步」。

**改法**
- 新增协议（`BojiSenseContracts.swift`）：
  - `BojiWatchControlCommand`，类型有 discard / pause / resume / end。消息键是 `boji_watch_control`。
  - `BojiWatchPlanPayload.discardedSessions`（场次 id 加舍弃时间）。
- 手机（`BojiWatchSyncService`）：
  - 训练页舍弃时调 `notifyWatchDiscarded`。它会记入舍弃台账（保留 2 天），同时走 sendMessage 和 transferUserInfo 两路发舍弃指令；iOS 17 起还会经镜像会话再发一份。之后重新下发计划，计划里带上舍弃标记。
  - 已舍弃场次在舍弃之前产生的事件一律丢弃，包括迟到的开练消息、组事件和整场结果。整场结果会回执「已舍弃」，手表收到后删掉副本。
- 手表（`WatchWorkoutManager`）：
  - 新增 `wristPhoneSessionID`，它就是手机建场次用的那个 id，修好了有氧匹配不上的问题。
  - 新增 `discardWristWorkout`：结束 HealthKit 会话但不保存，清掉草稿、发件箱和存档，回到首页并提示。
  - 舍弃标记持久化。比较时用「舍弃时间对比开始时间」，所以同一个今日计划场次舍弃后再开不会被误杀；舍弃之前生成的旧计划也不会把训练「复活」。
  - 结束确认改成三个选项：**结束并保存 / 舍弃本次训练 / 取消**。手表舍弃会通知手机，手机把同一场也舍弃掉：有计划的复位成未开始，临时场次直接删除，训练页自动收起。

### P0-2 手机有氧训练页

- `ClubAIShell`：手表发起室内有氧后，手机进入训练页。原来这里直接 return，手机没有任何反应。
- `BojiCardioWorkoutCard`（`BojiThemeEngine.swift`）有三种显示状态：
  - **手表正在记录**：显示大号用时、心率、千卡、距离，以及「暂停/继续」「结束」两个按钮（转发给手表执行）。超过 15 秒没收到数据时显示「正在连接 Apple Watch…」，不会显示 00:00。
  - **手表刚结束**：显示「正在从手表同步结果…」，不会闪回「开始」按钮。
  - **手表在记录的是力量训练，这段有氧只是其中一个动作**：隐藏手机端的「开始」，提示在手表上开始或完成这一段。
- `TrainingElapsedLabel`：手表发起的有氧或跑步，顶部计时跟随手表用时。
- 跑步镜像页（`BojiRunViews`）也加了「暂停/继续」「结束」，都转发给手表执行。

### P1-1 手表界面重做（`WatchSessionView.swift`）

```
右滑 ← 控制页        默认 主页              左滑 → 指标页        → 正在播放
两列大胶囊按钮       一屏只放当前一件事      用时 / 千卡 / 心率     系统组件
结束 / 暂停          · 记组：重量和次数两个   组数进度
下一动作 / 全部动作    大格子，转表冠调，     动作数和总次数
防误触 / 自动识别      下面是全宽「完成本组」
开启监测             · 休息：环形倒计时，「+30 秒 / 跳过」，轻点圆环暂停
                     · 核对识别：表冠改次数，「✕ / 确认本组」
                     · 有氧：大号用时、心率、千卡、距离、配速
                     · 暂停：大号用时，「继续训练 / 结束」
```

- 休息、待确认、暂停只替换主页的内容，**左右滑动始终可用**。识别出一组或开始休息时，会自动回到主页。
- 页面指示点已打开。「全部动作」和每组容量图改成从控制页弹出。
- 不填重量就不能保存的规则保留：重量格显示「转表冠填重量」，确实没有负重时点「无负重完成」。
- 顺手修了原文件里的几个错误：健康页写了两个 `header:`（编译不过）、有氧页「已暂停」显示两遍、首页 `.disabled` 写了两遍。

### P1-2 手机没打开时手表开练（`WatchLiveWorkoutCoordinator`，写在 `BojiWatchSyncService.swift` 末尾）

- 在 `ClubPushDelegate.didFinishLaunching` 里装好，系统在后台拉起 App 时也会执行。
- watchOS 10+：手表自己发起的训练会调用 `startMirroringToCompanionDevice()`。手机在启动阶段设置了 `workoutSessionMirroringStartHandler`，系统会在后台拉起手机 App 并把这场训练交过来。
- 实时活动由中枢开启，不依赖界面：室内有氧用 `syncCardio`；跑步在跑步界面接管前用 `syncRunning`；力量优先用本机记录快照，本机记录还没就绪时先按开练消息显示「x/y 组」。
- 后台被拉起、界面还没出现时：设备已解锁就先恢复账号、读取本机记录，让暂存的开练草稿和组事件立即入账。设备锁着时，本机记录是完全保护状态读不了，要等解锁后由界面接上；但实时活动不需要本机记录，照样显示。
- `Info.plist` 的 `UIBackgroundModes` 新增了 `workout-processing`。

### P2 兜底

- iOS 17.2+：监听 `Activity<TrainingActivityAttributes>.pushToStartTokenUpdates`，拿到令牌后登记到服务器。后台开不了实时活动时，请服务器代开。接口见第四节。
- 服务器不可用、或系统低于 iOS 17.2 时，发一条本地通知「Apple Watch 正在训练」，点开进入训练页（跑步会直接回到跑步镜像页）。回到前台或训练结束时，这条通知会自动清掉。
- 前台也开不出实时活动，说明用户在设置里关掉了，这种情况不发通知打扰。

---

## 三、改动文件

| 文件 | 改动 |
|---|---|
| `BojiSharedMotion/BojiSenseContracts.swift` | 新增 `BojiWatchDiscardMark`、`BojiWatchControlCommand`；计划载荷增加 `discardedSessions` |
| `BojiClubWatch/WatchWorkoutManager.swift` | 舍弃标记、控制指令、`wristPhoneSessionID`、训练镜像、遥测增加暂停状态、回执「已舍弃」 |
| `BojiClubWatch/WatchSessionView.swift` | 重写训练界面（分页、单屏、表冠、控制网格），结束确认增加「舍弃」 |
| `BojiClub/BojiWatchSyncService.swift` | 舍弃台账、控制指令收发、迟到数据过滤；新增 `WatchLiveWorkoutCoordinator` |
| `BojiClub/AppStore.swift`（`TrainingActivityService`） | 后台接管账号、判断实时活动是否存在、push-to-start 内容构造、手表独占时力量快照不覆盖 |
| `BojiClub/BojiThemeEngine.swift` | 有氧卡片的手表镜像状态 |
| `BojiClub/TrainingRegistrationViews.swift` | 顶部计时跟随手表 |
| `BojiClub/ClubAIShell.swift` | 手表有氧进入训练页、舍弃后收起训练页、通知路由 |
| `BojiClub/WorkoutView.swift` | 舍弃时通知手表 |
| `BojiClub/BojiRunEngine.swift`、`BojiRunViews.swift` | 手表跑步：舍弃收起，暂停 / 继续 / 结束转发给手表 |
| `BojiClub/ClubRemotePush.swift` | 启动阶段装好实时状态中枢 |
| `BojiClub/BojiClubApp.swift` | 账号接上后登记令牌，并和本机记录对账 |
| `BojiClub/Info.plist` | 后台模式增加 `workout-processing` |
| `BojiClubTests/BojiSenseTests.swift` | 新增 4 条协议和舍弃台账测试 |

---

## 四、服务端接口（P2，需要后端实现）

客户端已经接好，调用走现有的 `account.cloudRequest`（带登录 token）。接口不存在或返回非 2xx 时，客户端会自动退回本地通知，**后端没上线也不影响其他功能**。

### 1. 登记 push-to-start 令牌

`PUT /account/v1/me/live-activity/push-to-start-token`

```json
{
  "device_id": "安装标识（和 /me/push-device 的 device_id 相同）",
  "token": "十六进制令牌",
  "environment": "development | production",
  "attributes_type": "TrainingActivityAttributes"
}
```
返回 `200`。按「用户 + device_id」存储，新的令牌覆盖旧的。

### 2. 代开实时活动

`POST /account/v1/me/live-activity/start`

```json
{
  "device_id": "...",
  "environment": "production",
  "attributes_type": "TrainingActivityAttributes",
  "attributes": { "workoutName": "爬坡机", "startedAt": 787000000.0, "accountID": 7, "dateKey": "2026-12-12" },
  "content_state": { "...": "客户端用默认 JSONEncoder 编码的 ContentState" },
  "alert": { "title": "训练进行中", "body": "爬坡机 已在 Apple Watch 上开始" },
  "dedupe_key": "草稿 id，10 分钟内同一个 key 只发一次"
}
```

服务器按 `device_id` 取出令牌，向 APNs 发送：

- 请求头：
  - `apns-push-type: liveactivity`
  - `apns-topic: <App Bundle ID>.push-type.liveactivity`
  - `apns-priority: 10`
- 环境：development 用 `api.sandbox.push.apple.com`，production 用 `api.push.apple.com`
- 负载：
```json
{
  "aps": {
    "timestamp": 1765530000,
    "event": "start",
    "attributes-type": "TrainingActivityAttributes",
    "attributes": { "...原样使用请求里的 attributes..." },
    "content-state": { "...原样使用请求里的 content_state..." },
    "alert": { "title": "...", "body": "..." }
  }
}
```

⚠️ `attributes` 和 `content_state` 里的日期是客户端默认 JSONEncoder 的格式（相对 2001 年的秒数）。**原样透传，不要重新编码。**

返回约定：
- `200` / `202`：已发送
- `404`：没有令牌
- 其他：失败，客户端会改发本地通知

---

## 五、Xcode 检查项

1. iOS target → Signing & Capabilities：
   - Background Modes 勾选 **Workout processing**（`Info.plist` 已经加了，这里确认能看到）。
   - 确认已开启 Push Notifications。
2. watch target 的 Background Modes 已经有 Workout processing，不用改。
3. 训练镜像需要 iOS 17 / watchOS 10，push-to-start 需要 iOS 17.2。代码都按 `#available` 判断版本，部署版本仍是 iOS 16 / watchOS 9，不用改。

---

## 六、真机验收清单

- [ ] 手机 App 被杀掉、手表开始爬坡机：锁屏和灵动岛 3 秒内出现实时活动（iOS 17+）；iOS 16 收到「Apple Watch 正在训练」通知
- [ ] 手表开始爬坡机后打开手机：直接进入训练页，有氧卡片显示手表用时和心率，没有「开始爬坡机」，顶部计时不是 00:00
- [ ] 手机上点暂停：手表 2 秒内暂停，卡片显示「手表已暂停」；点继续，手表恢复
- [ ] 手机上点结束：手表结束并保存，卡片显示「正在同步结果」，随后变成已完成
- [ ] 手机舍弃（有氧、训练包、今日计划三种都要测）：手表 2 秒内回到首页并提示，健康里没有这条记录
- [ ] 手表开飞行模式后手机舍弃，再恢复连接：手表自动舍弃，不卡在「待同步」
- [ ] 手表上选「舍弃本次训练」：手机同一场被舍弃（计划复位或临时场次删除），训练页自动收起
- [ ] 今日计划舍弃后在手表上重新开始：能正常开始、正常记组，不会被立刻丢弃
- [ ] 力量训练全程只靠左右滑动和表冠完成，不需要上下滚动；40mm 小表盘上主页内容不被截断
- [ ] 手表跑步镜像页：手机上的暂停 / 结束都能生效

## 七、自查后修正的问题（第二轮）

| # | 问题 | 后果 | 修正 |
|---|---|---|---|
| 1 | 请服务器代开实时活动的请求还没回来，再次触发时会直接补发本地通知 | 同一场收到重复提醒 | 一场只走一次兜底，由那一次请求的结果决定是否发通知 |
| 2 | 室内有氧的整场结果走「已导入过」分支时会提前返回，实时状态没有收尾 | 锁屏和灵动岛可能一直显示 | 改为收到整场结果就先收尾，每条返回路径都覆盖到 |
| 3 | 手表结束后、结果到手机前，顶部计时会回到 00:00；刚结束的力量训练也被当成有氧，独占了实时活动 | 计时跳动，力量的实时活动 60 秒内不刷新 | 结束时记下当时的用时，同步期间一直显示；独占只针对有氧和跑步 |
| 4 | 手机发起的训练，手表回传的数据可能被错认成手表自己发起的那一场 | 临时会话被串改 | 临时会话只接收手表自己发起那一场的数据 |
| 5 | 手表发来的「舍弃」晚到第二份时，如果用户已在手机上重新开始同一个今日计划，新训练会被清空；舍弃的不是手机当前这一场时，当前场次会被切走 | **会误删数据** | 只舍弃在指令发出前已经开始的那一场；舍弃完把手机原来的当前场次切回来，训练页不收起 |
| 6 | 手机发给手表的暂停 / 继续，第二份晚到时会把用户刚做的相反操作覆盖掉 | 状态来回翻转 | 早于最近一次暂停 / 继续的指令一律忽略 |
| 7 | 手表正在记录的那一场在手机计划页被删掉，删除没有记入舍弃台账 | 手表补发的组事件会一直重试 | 删除进行中的手表训练按舍弃处理 |
| 8 | 手机拒绝开练（账号不对、会员未生效、场次已满），但锁屏状态之前已经开起来了 | 锁屏和灵动岛挂着一场根本没在记录的训练 | 拒绝时一并关掉 |
| 9 | 单元测试里新建了一个同步服务实例 | 会抢走测试宿主 App 的 WatchConnectivity 代理，还会写脏 UserDefaults | 把「是否已舍弃」的规则抽成两端共用的纯函数，测试只测这个函数 |
| 10 | 手表表冠调值区域在 watchOS 10 上会出现两层选中框 | 显示难看 | watchOS 10 起关掉系统焦点框（watchOS 9 没有这个接口，保持系统样式） |

另外确认了两件事：
- `sendToRemoteWorkoutSession(data:)`、`startMirroringToCompanionDevice()` 的名称和用法与 Apple 文档一致。
- 有开发者反馈 `sendToRemoteWorkoutSession` 偶尔会卡住不返回。这里是「发完不等结果」的用法，而且同一条指令还会经 WatchConnectivity 再发一份，卡住也不影响功能。

## 八、需要真机确认的系统行为

- 镜像会话把手机 App 拉到后台时，`Activity.request` 能不能直接成功，取决于系统。代码先直接尝试，失败再走 push-to-start 或本地通知，三条路都已经实现。
- watchOS 9 没有训练镜像。手机 App 没打开时只能靠 WatchConnectivity 唤醒，之后走 push-to-start 或本地通知。
- push-to-start 令牌：有开发者反馈，App 至少在前台开过一次实时活动之后系统才会下发令牌。新装用户第一次用手表开练时可能还没有令牌，这一次会走本地通知兜底，以后就正常了。
- 代码没有在 Xcode 里编译过。新增内容都只用了工程里已有的写法和 Apple 公开接口，括号、符号引用、可用性判断都逐一检查过；编译报错请直接发我。

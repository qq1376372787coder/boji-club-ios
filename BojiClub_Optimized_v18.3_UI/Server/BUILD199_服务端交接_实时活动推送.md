# BUILD199 服务端交接：手表训练「锁屏 / 灵动岛」远程启动

> 本文档分两部分：**第一部分是可以直接复制给联网 agent 的提示词**，第二部分起是完整的技术规格、样例和需要它查清楚的问题。把整份文档一起发给它即可。

---

## 第一部分：给 agent 的提示词（整段复制）

```
你是薄肌俱乐部（BojiClub）的后端工程师，需要在生产服务器上为 iOS App 的 BUILD199 版本新增两个接口，
用于「手表开始训练时，在 iPhone 锁屏和灵动岛上远程启动实时活动（Live Activity push-to-start）」。
客户端代码已经写好且不能改，你只需要按本文档的规格实现服务端，并完成部署和自测。

服务端情况（以服务器上实际代码为准）：
- 账号服务是 PHP，目录 bojiclub-account，路由入口 public/index.php，接口前缀 /account/v1，
  对外地址 https://api.bojiclub.fun/account/v1。鉴权沿用现有的 authenticated($db)（Bearer token）。
- 已经有远程推送：客户端会调用 PUT /me/push-device 登记设备令牌，服务端返回 push_ready。
  请先找到现有的 APNs 发送代码和 APNs 密钥配置，尽量复用。

你要做的事：
1. 先阅读本文档第三到第六节，再在服务器上排查第八节「交接问题」，把答案记下来。
2. 新建数据表 live_activity_tokens（第五节），新增两个路由：
   PUT  /me/live-activity/push-to-start-token  登记令牌
   POST /me/live-activity/start                请 APNs 用 push-to-start 启动实时活动
3. APNs 发送按第四节：必须用 token 认证（.p8 JWT），HTTP/2，push-type 为 liveactivity，
   topic 为「App Bundle ID + .push-type.liveactivity」。attributes 和 content_state 必须原样透传，不能重新编码日期。
4. 部署前按以往惯例备份：建备份目录 /root/boji-backup-liveactivity-<UTC时间>/，内含 RESTORE.sh 一键回滚脚本；
   服务端 diff 保存到部署机器的 tmp/server-diffs/。
5. 按第六节完成自测（curl 验证两个接口；有真机令牌时验证 APNs 实发）。
6. 按第十节的格式回报结果。

硬性要求：
- 不改客户端，不改现有接口的行为；不要删除或改动任何现有表。
- 日志里不能出现令牌全文（最多保留前 8 位）。
- 遇到第八节里无法确认的问题（例如没有 .p8 密钥、不知道生产 Bundle ID），停下来列出问题问我，不要猜。
- 任何对生产数据库的写操作之前先备份。
```

---

## 第二部分：背景

App 新版本（BUILD199）里，用户在 Apple Watch 上开始训练时，iPhone 要在锁屏和灵动岛上显示「训练进行中」，iPhone App 没打开时也一样。客户端的顺序是：

1. 先在本机直接开启实时活动。
2. 如果系统不允许后台直接开启（iOS 的限制），iOS 17.2 及以上的设备会请服务器通过 APNs 的 **push-to-start** 远程开启。← **这次只需要服务端做这一步**
3. 服务器失败或接口不存在时，客户端发一条本地通知兜底。

所以这两个接口**没上线也不影响 App 的其他功能**，只是第 2 步会直接退到第 3 步。

---

## 第三部分：接口规格

两个接口都走现有鉴权（`Authorization: Bearer <token>`，另外带 `X-Boji-Install` 头），请求体是 JSON，用户从 token 解析。

### 3.1 登记 push-to-start 令牌

`PUT /account/v1/me/live-activity/push-to-start-token`

请求体：
```json
{
  "device_id": "3f0c9e7a-....（小写 UUID，与 /me/push-device 的 device_id 是同一个值）",
  "token": "80 到 200 位左右的十六进制字符串",
  "environment": "development",
  "attributes_type": "TrainingActivityAttributes"
}
```

处理：
- 校验字段：
  - `token` 只能是十六进制，长度 32 到 400。
  - `environment` 只能是 `development` 或 `production`，其他值返回 400。
  - `attributes_type` 必须等于 `TrainingActivityAttributes`。
- 按「user_id + device_id」upsert：令牌更新时覆盖，并刷新 `updated_at`。
- 同一个令牌如果之前登记在别的用户名下（换账号登录），把旧记录删掉，转到当前用户。
- 返回 `200 {"ok": true}`。
- **不要用会员状态拦截这个接口**：未付费用户也会登记，令牌只是存着。如果现有的 `membershipRouteRequiresAccess` 会拦截 `/me/*`，需要把这个路由排除在外。

客户端行为：只有返回 2xx，客户端才会记为「已上传」；否则下次账号激活时会重传。

### 3.2 远程启动实时活动

`POST /account/v1/me/live-activity/start`

请求体：
```json
{
  "device_id": "3f0c9e7a-....",
  "environment": "production",
  "attributes_type": "TrainingActivityAttributes",
  "attributes": { "...见第六节样例，对象..." },
  "content_state": { "...见第六节样例，对象..." },
  "alert": { "title": "训练进行中", "body": "爬坡机 已在 Apple Watch 上开始" },
  "dedupe_key": "草稿 id（小写 UUID）"
}
```

处理：
1. 按 user_id + device_id 找令牌：
   - 找不到返回 `404 {"error":"no_token"}`。
   - 令牌登记的 environment 和请求里的不一致时，**以令牌登记时的为准**。
2. 去重：同一用户、同一个 `dedupe_key`，10 分钟内只发一次。重复请求直接返回 `200 {"ok":true,"deduped":true}`。
3. 限流：同一用户每 10 分钟最多 6 次，超过返回 `429`。
4. 校验：
   - `attributes` 和 `content_state` 必须是 JSON 对象，合起来编码后不超过 3 KB（APNs 整个负载上限 4 KB）。
   - `alert.title` 和 `alert.body` 必须是字符串，各自截到 100 字以内。
5. 按第四节发 APNs。**客户端在 15 秒后放弃等待**，所以要在 10 秒内返回。
   - 同步发送：APNs 返回 200，就返回 `200 {"ok":true}`。
   - 放进队列：就返回 `202`。客户端把 202 也当作成功。
6. APNs 返回 `410`，或 `400` 且原因是 `BadDeviceToken` / `Unregistered`：删除这条令牌，返回 `410 {"error":"token_invalid"}`。
7. 其他失败返回 `502`，日志记下 APNs 返回的 `reason`。

客户端行为：只要返回 2xx 就算成功；其他任何状态码，客户端都会立刻改发本地通知。

---

## 第四部分：APNs 发送细节

| 项 | 值 |
|---|---|
| 地址 | development：`https://api.sandbox.push.apple.com/3/device/<令牌>`；production：`https://api.push.apple.com/3/device/<令牌>` |
| 协议 | HTTP/2（PHP 的 curl 要用 `CURLOPT_HTTP_VERSION => CURL_HTTP_VERSION_2_0`，确认服务器上的 libcurl 支持 HTTP/2） |
| 认证 | **只能用 token 认证**：`authorization: bearer <JWT>`，JWT 用 ES256 和 .p8 私钥签名，头部带 `kid`=Key ID，载荷带 `iss`=Team ID、`iat`=当前时间。同一个 JWT 可以复用 20 到 60 分钟。实时活动推送不支持证书认证 |
| `apns-push-type` | `liveactivity` |
| `apns-topic` | `<App Bundle ID>.push-type.liveactivity`，按当前工程是 `com.bojiclub.app.dev.push-type.liveactivity`。**生产 Bundle ID 请到服务器现有推送配置或 App Store Connect 里确认**（见交接问题 2） |
| `apns-priority` | `10` |
| `apns-expiration` | 当前 Unix 时间 + 120（过了两分钟再启动已经没意义） |
| Team ID | 工程里的 DEVELOPMENT_TEAM 是 `GYFUN6MZ9J`（以服务器现有配置为准） |

负载：
```json
{
  "aps": {
    "timestamp": 1797062835,
    "event": "start",
    "attributes-type": "TrainingActivityAttributes",
    "attributes": { "← 请求里的 attributes 原样放这里" },
    "content-state": { "← 请求里的 content_state 原样放这里" },
    "alert": { "title": "训练进行中", "body": "爬坡机 已在 Apple Watch 上开始" }
  }
}
```

⚠️ **最容易出错的两点**
1. `timestamp` 是**当前时间**的 Unix 秒（1970 年起算的整数），每次发送时重新取值。
2. `attributes` 和 `content-state` 里的日期（`startedAt`、`updatedAt` 等）是 Swift 默认 JSONEncoder 的格式，即**从 2001-01-01 起算的秒数**，不是 Unix 时间。iOS 也按同一格式解码。**原样透传，不要转换，不要重新排序或删改字段**。PHP 里用 `json_decode($body, true)` 后再 `json_encode(..., JSON_UNESCAPED_UNICODE | JSON_PRESERVE_ZERO_FRACTION)`，确保浮点数不被改写成整数或科学计数法。

---

## 第五部分：数据表（MySQL 示例，按现有库的风格调整）

```sql
CREATE TABLE IF NOT EXISTS live_activity_tokens (
  id            BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  user_id       BIGINT UNSIGNED NOT NULL,
  device_id     CHAR(36)        NOT NULL,
  token         VARCHAR(400)    NOT NULL,
  environment   ENUM('development','production') NOT NULL,
  created_at    DATETIME        NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at    DATETIME        NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  UNIQUE KEY uniq_user_device (user_id, device_id),
  UNIQUE KEY uniq_token (token),
  KEY idx_user (user_id)
);

CREATE TABLE IF NOT EXISTS live_activity_starts (
  id          BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  user_id     BIGINT UNSIGNED NOT NULL,
  dedupe_key  CHAR(36)        NOT NULL,
  status      VARCHAR(32)     NOT NULL,
  apns_reason VARCHAR(64)     NULL,
  created_at  DATETIME        NOT NULL DEFAULT CURRENT_TIMESTAMP,
  UNIQUE KEY uniq_user_dedupe (user_id, dedupe_key),
  KEY idx_user_time (user_id, created_at)
);
```

- `live_activity_starts` 用于去重、限流和排查问题，保留 7 天，可以挂在现有的定时任务里清理。
- **注销账号 / 删除数据时，两张表里这个用户的记录要一起删掉**。请接入现有的注销流程。

---

## 第六部分：样例与自测

### 6.1 样例：室内有氧（爬坡机）

`attributes`（来自客户端结构 `TrainingActivityAttributes`）：
```json
{ "workoutName": "爬坡机", "startedAt": 818755560, "accountID": 7, "dateKey": "2026-12-12" }
```

`content_state`（来自客户端结构 `TrainingActivityAttributes.ContentState`，值为空的字段客户端不发）：
```json
{
  "workoutName": "爬坡机", "completedSets": 0, "totalSets": 1,
  "remainingSeconds": 75, "restSeconds": 0, "currentExerciseName": "爬坡机",
  "isPaused": false, "elapsedSeconds": 75, "updatedAt": 818755635,
  "mode": "cardio", "cardioMachine": "爬坡机", "cardioCalories": 6, "cardioHeartRate": 102
}
```
（`818755560` 对应 2026-12-12 16:06:00 北京时间，从 2001 年起算。）

另外两种 mode 是 `run`（跑步，多了 `isRunningMode`、`runDistanceKM`、`runPaceLabel`、`runHeartRate`、`runAutoPaused`）和 `strength`（力量，只有组数字段）。服务端不需要关心具体字段，原样透传即可。

### 6.2 自测步骤

1. **接口自测**（用测试账号的登录 token）：
```bash
BASE=https://api.bojiclub.fun/account/v1
TOK=<测试账号 Bearer token>
DEV=11111111-2222-4333-8444-555555555555

# 登记（用假令牌）
curl -s -X PUT "$BASE/me/live-activity/push-to-start-token" -H "Authorization: Bearer $TOK" \
  -H 'Content-Type: application/json' \
  -d "{\"device_id\":\"$DEV\",\"token\":\"$(printf 'ab%.0s' {1..40})\",\"environment\":\"development\",\"attributes_type\":\"TrainingActivityAttributes\"}"
# 期望 200 {"ok":true}；把 environment 改成 xyz 期望 400

# 启动（假令牌：期望 APNs 返回 BadDeviceToken → 本接口 410，且令牌被删除）
curl -s -X POST "$BASE/me/live-activity/start" -H "Authorization: Bearer $TOK" \
  -H 'Content-Type: application/json' -d @start.json
# 再调一次，期望 404 no_token
# 用新的 dedupe_key 连续调 7 次，第 7 次期望 429
```
2. **真机实发**：用户把装了 BUILD199 的 iPhone 打开一次 App（iOS 17.2+），在 `live_activity_tokens` 里看到真实令牌后，再用 `start.json` 调一次。期望手机锁屏出现「爬坡机」实时活动，APNs 返回 200。development 令牌（Xcode 直装）要走 sandbox 地址，TestFlight 和 App Store 版本走 production。
3. 不带 token 或 token 无效时，两个接口都应返回 401（沿用现有鉴权）。

---

## 第七部分：部署要求（沿用以往惯例）

- 建备份目录 `/root/boji-backup-liveactivity-<UTC时间>/`：备份改动到的 PHP 文件和建表前的库结构，内含 `RESTORE.sh` 一键回滚（删掉新路由文件、恢复 index.php，新表可以保留）。
- 服务端 diff 保存到部署机器的 `tmp/server-diffs/`。
- 新增代码建议放在单独的 `public/live-activity.php` 里，由 `index.php` 用 `require_once` 引入，路由写法照搬现有的 `$method === ... && $path === ...` 风格。
- 部署后观察 PHP 错误日志 10 分钟。

---

## 第八部分：交接问题（agent 需要在服务器上查清楚并回报）

| # | 问题 | 为什么重要 |
|---|---|---|
| 1 | 现有 APNs 发送用的是 **token 认证（.p8）** 还是证书？.p8 文件、Key ID、Team ID 配置在哪？ | 实时活动推送**只支持 token 认证**。只有证书的话，需要我到 Apple 开发者后台新建一个 APNs Key（见第九节） |
| 2 | 现有推送用的 `apns-topic` 是什么？生产 App 的 Bundle ID 是不是 `com.bojiclub.app.dev`？ | topic 错了 APNs 会返回 `DeviceTokenNotForTopic` |
| 3 | `/me/push-device` 的表结构，`device_id` 是不是客户端的安装 UUID？ | 新表和它共用同一个 device_id |
| 4 | `membershipRouteRequiresAccess` 会不会拦截新路由？ | 令牌登记不能被会员拦截 |
| 5 | 服务器的 PHP curl 是否支持 HTTP/2（`curl --version` 里能看到 HTTP2），出网能否访问 `api.push.apple.com:443` | APNs 只支持 HTTP/2 |
| 6 | 现有的注销 / 数据导出流程在哪里，怎么接入新表 | 隐私合规 |
| 7 | 有没有现成的异步队列 | 决定 `/start` 是同步发送还是返回 202 |
| 8 | 现有推送是在 PHP 里发，还是交给 `bojiclub-ai`（Python）发？ | 决定 APNs 代码复用哪一边 |

**任何一项确认不了就停下来问，不要猜。**

---

## 第九部分：需要你本人处理的（agent 大概率没有权限）

1. **Apple 开发者后台**：
   - App ID 已开启 Push Notifications。
   - 如果问题 1 的答案是「只有证书」，到 Certificates, Identifiers & Profiles → Keys 新建一个启用 APNs 的 Key，下载 .p8 交给 agent，同时提供 Key ID 和 Team ID。
2. **Xcode**：iOS target 的 Signing & Capabilities 里确认有 Push Notifications，Background Modes 勾选 Workout processing。
3. **真机配合自测**：iOS 17.2+ 的 iPhone 装 BUILD199，打开 App，并在锁屏上进行过一次训练。系统一般要在 App 至少开过一次实时活动之后，才会下发 push-to-start 令牌。

---

## 第十部分：请 agent 按这个格式回报

```
1. 交接问题 1–8 的答案（逐条）
2. 改动文件清单 + diff 路径（tmp/server-diffs/...）
3. 备份目录与回滚命令
4. 建表 SQL 是否已执行
5. 自测结果：每条 curl 的实际返回；真机实发是否成功（APNs 状态码 / reason）
6. 还需要我提供或决定的事项
```

---

## 附：客户端调用位置（供 agent 对照，不要改）

- `BojiClub/BojiWatchSyncService.swift` → `WatchLiveWorkoutCoordinator.uploadPushToStartToken()`：调用 PUT 登记令牌，触发时机是账号激活、令牌变化、后台接管时。
- 同一文件 `requestRemoteStart(_:)`：调用 POST 启动，最多等待 15 秒，2xx 视为成功，否则发本地通知。
- `BojiClub/AppStore.swift` → `TrainingActivityService.remoteStartPayload(...)`：用默认 JSONEncoder 编码 attributes 和 content_state。
- `BojiClubWidget/TrainingShared.swift` → `TrainingActivityAttributes` / `ContentState`：实时活动的数据结构（字段名就是 JSON 键名）。

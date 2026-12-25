# 日报版式约束（BUILD196）

客户端从 BUILD196 起把日报排成一条竖排长文，**不再有任何「展开」**。为了让每段都能完整显示，请服务端提示词按下面的上限输出（客户端也会再守一道）：

| 字段 | 上限 | 说明 |
|---|---|---|
| `headline` | ≤ 22 字 | 一句结论，放在封面最大字号。不要用标点堆叠。 |
| `highlights` | ≤ 3 条 | 每条 `title` ≤ 14 字，`detail` ≤ 40 字；`tone` 只用 good / warn / info。 |
| `training` / `nutrition` / `recovery` | 各 ≤ 120 字 | 「细说」区三段正文。 |
| `actions` | ≤ 3 条 | `when` 必须是「HH:mm」或「早餐 / 训练前」这类时段；`title` ≤ 18 字；`detail` ≤ 30 字。用户可以点一下设提醒，`when` 是 HH:mm 时按这个时间提醒。 |
| `references` | ≤ 4 条 | `finding` ≤ 40 字。 |

超长时客户端的处理：`headline` 截到第一个句读（或前 22 字），`highlights` / `actions` 只取前 3 条，`references` 只取前 4 条。

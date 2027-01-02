# 水杉神经预测 + Nova GPT-2 留出集回放

- 生成时间：2027-01-02T02:13:14.195212+00:00
- rime.dll：`C:\Program Files\Wenshu\rime.dll`
- rime.dll SHA-256：`d3f39f2b6fa2c6ad491f238d89121529553eb525ec6160b64531dc581970b165`
- profile 来源：`C:\Users\USER\AppData\Roaming\Wenshu`（只读复制到临时目录）
- warmup sessions：0
- 说明：每个 case 新 session；每个 variant 独立临时 profile/worker；临时 profile 叠加仓库当前 Lua，不修改生产 Lua。

## 总体结果

| 变体 | N | OK | Top-1 | MRR | Hit@N | 平均 ms | 中位 ms | P95 ms | 来源分布 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---|
| full | 54 | 54 | 98.1% | 0.981 | 98.1% | 176.3 | 167.8 | 258.0 | msime=6, nova=9, rime=39 |

## 分数据集

| 变体 | 数据集 | N | OK | Top-1 | MRR | 平均 ms | P95 ms | 来源分布 |
|---|---|---:|---:|---:|---:|---:|---:|---|
| full | daily | 18 | 18 | 100.0% | 1.000 | 201.5 | 629.6 | nova=2, rime=16 |
| full | literary | 18 | 18 | 94.4% | 0.944 | 164.8 | 260.5 | msime=1, nova=6, rime=11 |
| full | tech | 18 | 18 | 100.0% | 1.000 | 162.6 | 258.0 | msime=5, nova=1, rime=12 |

## 逐 case 结果

| 变体 | 数据集 | case | 目标 | Top-1 | rank | ms | source | top-3 | 错误 |
|---|---|---|---|---|---:|---:|---|---|---|
| full | daily | daily-01 | 怎么样 | ✓ | 1 | 188.7 | rime | 怎么样 / 怎么养 / 怎么 |  |
| full | daily | daily-02 | 吃饭 | ✓ | 1 | 195.4 | rime | 吃饭 / 吃 / 持 |  |
| full | daily | daily-03 | 什么时候 | ✓ | 1 | 629.6 | rime | 什么时候 / 什么是 / 什么事 |  |
| full | daily | daily-04 | 锻炼 | ✓ | 1 | 181.3 | rime | 锻炼 / 锻练 / 断链 |  |
| full | daily | daily-05 | 出发 | ✓ | 1 | 201.6 | rime | 出发 / 触发 / 处罚 |  |
| full | daily | daily-06 | 看电影 | ✓ | 1 | 191.5 | rime | 看电影 / 看点 / 看店 |  |
| full | daily | daily-07 | 做饭 | ✓ | 1 | 156.1 | rime | 做饭 / 做 / 作 |  |
| full | daily | daily-08 | 大雨 | ✓ | 1 | 110.2 | nova | 大雨 / 大于 / > |  |
| full | daily | daily-09 | 睡觉 | ✓ | 1 | 238.5 | rime | 睡觉 / 水饺 / 谁叫 |  |
| full | daily | daily-10 | 关好 | ✓ | 1 | 162.9 | rime | 关好 / 管好 / 灌好 |  |
| full | daily | daily-11 | 消息 | ✓ | 1 | 164.6 | nova | 消息 / 小西 / 小溪 |  |
| full | daily | daily-12 | 开会 | ✓ | 1 | 144.6 | rime | 开会 / 开慧 / 开 |  |
| full | daily | daily-13 | 服务 | ✓ | 1 | 86.6 | rime | 服务 / 服 / 夫 |  |
| full | daily | daily-14 | 喝咖啡 | ✓ | 1 | 199.1 | rime | 喝咖啡 / 贺卡 / 和 |  |
| full | daily | daily-15 | 打电话 | ✓ | 1 | 219.6 | rime | 打电话 / 大殿 / 大典 |  |
| full | daily | daily-16 | 见面 | ✓ | 1 | 240.6 | rime | 见面 / 减免 / 键面 |  |
| full | daily | daily-17 | 打字 | ✓ | 1 | 149.8 | rime | 打字 / 大自 / 大字 |  |
| full | daily | daily-18 | 未来 | ✓ | 1 | 166.8 | rime | 未来 / 蔚来 / 喂！(#`O′) |  |
| full | literary | lit-01 | 低头 | ✓ | 1 | 124.1 | rime | 低头 / 地头 / 地 |  |
| full | literary | lit-02 | 处处 | ✓ | 1 | 260.5 | nova | 处处 / 初出 / 楚楚 |  |
| full | literary | lit-03 | 花落 | ✓ | 1 | 149.0 | rime | 花落 / 滑落 / 花螺 |  |
| full | literary | lit-04 | 黄河 | ✓ | 1 | 176.2 | rime | 黄河 / 黄鹤 / 环合 |  |
| full | literary | lit-05 | 更上 | ✓ | 1 | 201.8 | rime | 更上 / 更 / 耿 |  |
| full | literary | lit-06 | 天涯 | ✓ | 1 | 149.5 | rime | 天涯 / 天呀 / 天崖 |  |
| full | literary | lit-07 | 一览 | ✓ | 1 | 161.5 | rime | 一览 / 一栏 / 宜兰 |  |
| full | literary | lit-08 | 直挂 | ✓ | 1 | 257.6 | rime | 直挂 / 只顾 / 之故 |  |
| full | literary | lit-09 | 柳暗 | ✓ | 1 | 106.7 | nova | 柳暗 / 六安 / 硫胺 |  |
| full | literary | lit-10 | 秋水 | ✓ | 1 | 191.7 | rime | 秋水 / 秋谁 / 泅水 |  |
| full | literary | lit-11 | 留取 | ✓ | 1 | 130.8 | nova | 留取 / 六区 / 流去 |  |
| full | literary | lit-12 | 千里 | ✓ | 1 | 146.0 | nova | 千里 / 潜力 / 前例 |  |
| full | literary | lit-13 | 二月 | ✓ | 1 | 81.8 | rime | 二月 / Feb. / February |  |
| full | literary | lit-14 | 映日 | ✓ | 1 | 188.3 | rime | 映日 / 英日 / 应 |  |
| full | literary | lit-15 | 唯见 | ✗ | — | 183.5 | msime | 未见 / 为奸 / 为鉴 |  |
| full | literary | lit-16 | 万径 | ✓ | 1 | 168.8 | nova | 万径 / 晚景 / 万金 |  |
| full | literary | lit-17 | 一行 | ✓ | 1 | 180.6 | rime | 一行 / 移行 / 一 |  |
| full | literary | lit-18 | 门泊 | ✓ | 1 | 108.0 | nova | 门泊 / 门钹 / 们 |  |
| full | tech | tech-01 | 进度 | ✓ | 1 | 175.7 | msime | 进度 / 精度 / 禁毒 |  |
| full | tech | tech-02 | 测试 | ✓ | 1 | 205.7 | rime | 测试 / 侧视 / 策士 |  |
| full | tech | tech-03 | 备份 | ✓ | 1 | 212.9 | msime | 备份 / 被分 / 辈分 |  |
| full | tech | tech-04 | 日志 | ✓ | 1 | 83.0 | rime | 日志 / 日至 / 日值 |  |
| full | tech | tech-05 | 性能 | ✓ | 1 | 171.3 | rime | 性能 / 行 / 性 |  |
| full | tech | tech-06 | 连接 | ✓ | 1 | 176.0 | rime | 连接 / 链接 / 连结 |  |
| full | tech | tech-07 | 错误 | ✓ | 1 | 120.7 | rime | 错误 / 错 / 措 |  |
| full | tech | tech-08 | 会议 | ✓ | 1 | 134.3 | nova | 会议 / 回忆 / 会以 |  |
| full | tech | tech-09 | 发送 | ✓ | 1 | 121.9 | rime | 发送 / 发 / 法 |  |
| full | tech | tech-10 | 讨论 | ✓ | 1 | 121.6 | rime | 讨论 / 套 / 逃 |  |
| full | tech | tech-11 | 稳定 | ✓ | 1 | 163.3 | msime | 稳定 / 文定 / 问鼎 |  |
| full | tech | tech-12 | 更新 | ✓ | 1 | 154.4 | rime | 更新 / 更行 / 耿姓 |  |
| full | tech | tech-13 | 尽快 | ✓ | 1 | 218.0 | rime | 尽快 / 金块 / 金库 |  |
| full | tech | tech-14 | 返回 | ✓ | 1 | 113.3 | rime | 返回 / 反悔 / 犯讳 |  |
| full | tech | tech-15 | 数据 | ✓ | 1 | 219.8 | rime | 数据 / 书局 / 数句 |  |
| full | tech | tech-16 | 优化 | ✓ | 1 | 159.2 | msime | 优化 / 有花 / 油画 |  |
| full | tech | tech-17 | 保存 | ✓ | 1 | 117.8 | rime | 保存 / 包村 / 8 |  |
| full | tech | tech-18 | 影响 | ✓ | 1 | 258.0 | msime | 影响 / 应向 / 影像 |  |

## 口径

- Top-1：最终候选第 1 位与 target 完全相等。
- MRR：target 在完整候选列表中的首个名次取倒数；未命中为 0。
- 延迟：目标拼音逐键 process_key + get_context/free_context 的墙钟时间；不含 session 创建和上文提交。
- 每个 case 新建并销毁一个 Rime session；每个变体独立临时 profile 和独立 worker 进程。
- `source_effective`：非 nova 变体直接取 `prediction/source`；nova 变体因 prediction_filter 关闭，按 `nova_lm_ready` 与 `prediction/pre_native_top` 是否被最终首候选改写显式映射为 nova/rime/unavailable。生产 nova_weight 为 guard_only，不写 `nova_weight/rewritten`；原始属性在 JSON 中保留。
- 错误 case 不计入 Top-1/MRR/延迟分母；JSON 同时给出 n/ok/errors。

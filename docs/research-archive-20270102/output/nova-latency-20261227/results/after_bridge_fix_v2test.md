# 水杉神经预测 + Nova GPT-2 留出集回放

- 生成时间：2026-12-27T08:58:44.406884+00:00
- rime.dll：`C:\Program Files\Wenshu\rime.dll`
- rime.dll SHA-256：`3dd45ebc78ef941dd2cd408c43d6291c514d1792b1e3fbe62102b18800163185`
- profile 来源：`C:\Users\USER\AppData\Roaming\Wenshu`（只读复制到临时目录）
- warmup sessions：0
- 说明：每个 case 新 session；每个 variant 独立临时 profile/worker；临时 profile 叠加仓库当前 Lua，不修改生产 Lua。

## 总体结果

| 变体 | N | OK | Top-1 | MRR | Hit@N | 平均 ms | 中位 ms | P95 ms | 来源分布 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---|
| full | 83 | 83 | 95.2% | 0.976 | 100.0% | 186.8 | 177.5 | 326.9 | msime=12, nova=13, rime=58 |

## 分数据集

| 变体 | 数据集 | N | OK | Top-1 | MRR | 平均 ms | P95 ms | 来源分布 |
|---|---|---:|---:|---:|---:|---:|---:|---|
| full | v2_test | 83 | 83 | 95.2% | 0.976 | 186.8 | 326.9 | msime=12, nova=13, rime=58 |

## 逐 case 结果

| 变体 | 数据集 | case | 目标 | Top-1 | rank | ms | source | top-3 | 错误 |
|---|---|---|---|---|---:|---:|---|---|---|
| full | v2_test | v2-001 | 故乡 | ✓ | 1 | 177.5 | rime | 故乡 / 古巷 / 古香 |  |
| full | v2_test | v2-002 | 啼鸟 | ✓ | 1 | 156.2 | nova | 啼鸟 / 提鸟 / 替你 |  |
| full | v2_test | v2-004 | 汗青 | ✓ | 1 | 245.3 | nova | 汗青 / 寒青 / 旱情 |  |
| full | v2_test | v2-005 | 婵娟 | ✓ | 1 | 284.3 | rime | 婵娟 / 产 / 颤 |  |
| full | v2_test | v2-008 | 荷花 | ✓ | 1 | 141.6 | rime | 荷花 / 呵护 / 合乎 |  |
| full | v2_test | v2-009 | 众山 | ✓ | 1 | 486.0 | nova | 众山 / 中山 / 中 |  |
| full | v2_test | v2-011 | 人物 | ✓ | 1 | 125.1 | rime | 人物 / 人无 / 任务 |  |
| full | v2_test | v2-012 | 一人 | ✓ | 1 | 180.3 | rime | 一人 / 以人 / 一任 |  |
| full | v2_test | v2-013 | 豆浆 | ✓ | 1 | 222.2 | nova | 豆浆 / 豆酱 / 都讲 |  |
| full | v2_test | v2-015 | 雨伞 | ✓ | 1 | 182.2 | rime | 雨伞 / 与 / 于 |  |
| full | v2_test | v2-017 | 晚饭 | ✓ | 1 | 172.7 | rime | 晚饭 / 碗饭 / 完 |  |
| full | v2_test | v2-018 | 邮件 | ✗ | 2 | 242.0 | msime | 有件 / 邮件 / 右键 |  |
| full | v2_test | v2-019 | 会议 | ✓ | 1 | 128.2 | rime | 会议 / 回忆 / 会以 |  |
| full | v2_test | v2-020 | 关好 | ✓ | 1 | 185.3 | rime | 关好 / 管好 / 灌好 |  |
| full | v2_test | v2-021 | 新鲜 | ✓ | 1 | 260.4 | msime | 新鲜 / 新西安 / 新线 |  |
| full | v2_test | v2-022 | 好听 | ✓ | 1 | 172.0 | rime | 好听 / O口O! / 好 |  |
| full | v2_test | v2-023 | 休息 | ✓ | 1 | 126.5 | rime | 休息 / 修习 / 修 |  |
| full | v2_test | v2-025 | 一下 | ✓ | 1 | 178.0 | rime | 一下 / 以下 / 一吓 |  |
| full | v2_test | v2-026 | 贵 | ✓ | 1 | 55.4 | nova | 贵 / 鬼 / 规 |  |
| full | v2_test | v2-027 | 门口 | ✓ | 1 | 132.0 | rime | 门口 / 门扣 / 们 |  |
| full | v2_test | v2-028 | 药 | ✓ | 1 | 82.5 | rime | 药 / 要 / 腰 |  |
| full | v2_test | v2-030 | 快递 | ✓ | 1 | 129.2 | rime | 快递 / 酷爱 / 苦艾 |  |
| full | v2_test | v2-033 | 衣服 | ✓ | 1 | 142.9 | msime | 衣服 / 一副 / 一付 |  |
| full | v2_test | v2-034 | 降温 | ✓ | 1 | 319.5 | rime | 降温 / 姜文 / 激昂 |  |
| full | v2_test | v2-036 | 上班 | ✓ | 1 | 345.3 | msime | 上班 / 上半 / 上板 |  |
| full | v2_test | v2-037 | 花草 | ✓ | 1 | 166.5 | rime | 花草 / 滑草 / 滑槽 |  |
| full | v2_test | v2-039 | 咸 | ✓ | 1 | 98.1 | nova | 咸 / 显 / 现 |  |
| full | v2_test | v2-040 | 灯 | ✓ | 1 | 79.9 | nova | 灯 / 等 / 登 |  |
| full | v2_test | v2-042 | 完了 | ✓ | 1 | 146.3 | rime | 完了 / 晚了 / 玩了 |  |
| full | v2_test | v2-044 | 舒服 | ✓ | 1 | 291.0 | msime | 舒服 / 熟妇 / 束缚 |  |
| full | v2_test | v2-045 | 银行 | ✓ | 1 | 280.9 | msime | 银行 / 英航 / 引航 |  |
| full | v2_test | v2-046 | 见面 | ✓ | 1 | 283.1 | rime | 见面 / 减免 / 键面 |  |
| full | v2_test | v2-047 | 不错 | ✓ | 1 | 114.4 | rime | 不错 / 不粗 / 不 |  |
| full | v2_test | v2-048 | 进度 | ✓ | 1 | 190.0 | msime | 进度 / 精度 / 经度 |  |
| full | v2_test | v2-049 | 数据 | ✓ | 1 | 257.6 | rime | 数据 / 数句 / 书局 |  |
| full | v2_test | v2-050 | 结果 | ✓ | 1 | 268.3 | rime | 结果 / 接过 / 结过 |  |
| full | v2_test | v2-051 | 日志 | ✓ | 1 | 93.4 | msime | 日志 / 日至 / 日值 |  |
| full | v2_test | v2-053 | 异常 | ✓ | 1 | 291.4 | nova | 异常 / 一场 / 一长 |  |
| full | v2_test | v2-054 | 正确 | ✓ | 1 | 332.6 | rime | 正确 / 正缺 / 争取 |  |
| full | v2_test | v2-055 | 三点 | ✓ | 1 | 188.6 | rime | 三点 / 散点 / 三地 |  |
| full | v2_test | v2-056 | 发送 | ✓ | 1 | 126.9 | rime | 发送 / 发 / 法 |  |
| full | v2_test | v2-058 | 问题 | ✗ | 2 | 162.1 | rime | 文体 / 问题 / 文替 |  |
| full | v2_test | v2-059 | 版本 | ✓ | 1 | 200.3 | rime | 版本 / 半本 / 坂本 |  |
| full | v2_test | v2-060 | 回复 | ✗ | 2 | 151.2 | rime | 恢复 / 回复 / 回覆 |  |
| full | v2_test | v2-065 | 体验 | ✓ | 1 | 119.3 | rime | 体验 / 提 / 题 |  |
| full | v2_test | v2-066 | 功能 | ✓ | 1 | 162.8 | rime | 功能 / 供能 / 公 |  |
| full | v2_test | v2-069 | 服务器 | ✓ | 1 | 177.6 | rime | 服务器 / 服务期 / 副武器 |  |
| full | v2_test | v2-070 | 网盘 | ✓ | 1 | 218.5 | rime | 网盘 / 王泮 / 王 |  |
| full | v2_test | v2-071 | 结构 | ✓ | 1 | 248.6 | rime | 结构 / 解构 / 结垢 |  |
| full | v2_test | v2-072 | 风险 | ✓ | 1 | 262.1 | rime | 风险 / 缝线 / 奉献 |  |
| full | v2_test | v2-073 | 不错 | ✓ | 1 | 105.5 | rime | 不错 / 不粗 / 不 |  |
| full | v2_test | v2-074 | 道理 | ✓ | 1 | 127.6 | rime | 道理 / 倒立 / 岛里 |  |
| full | v2_test | v2-076 | 吃饭 | ✓ | 1 | 212.7 | rime | 吃饭 / 吃 / 持 |  |
| full | v2_test | v2-077 | 一遍 | ✓ | 1 | 216.1 | nova | 一遍 / 一边 / 一变 |  |
| full | v2_test | v2-078 | 简单 | ✓ | 1 | 278.4 | rime | 简单 / 煎蛋 / 减淡 |  |
| full | v2_test | v2-079 | 意思 | ✗ | 2 | 144.1 | msime | 一丝 / 意思 / 疑似 |  |
| full | v2_test | v2-080 | 想法 | ✓ | 1 | 232.3 | msime | 想法 / 相法 / 想 |  |
| full | v2_test | v2-081 | 回来 | ✓ | 1 | 158.5 | msime | 回来 / 会来 / 惠来 |  |
| full | v2_test | v2-082 | 你 | ✓ | 1 | 34.5 | rime | 你 / 尼 / 泥 |  |
| full | v2_test | v2-083 | 定了 | ✓ | 1 | 144.4 | rime | 定了 / 订了 / 顶了 |  |
| full | v2_test | v2-084 | 说 | ✓ | 1 | 146.0 | rime | 说 / 烁 / 朔 |  |
| full | v2_test | v2-088 | 办 | ✓ | 1 | 64.4 | rime | 办 / 半 / 搬 |  |
| full | v2_test | v2-091 | 热情 | ✓ | 1 | 82.5 | rime | 热情 / 热 / 惹 |  |
| full | v2_test | v2-092 | 帮助 | ✓ | 1 | 266.5 | rime | 帮助 / 帮主 / 绑住 |  |
| full | v2_test | v2-093 | 你好 | ✓ | 1 | 134.4 | rime | 你好 / 拟好 / 你 |  |
| full | v2_test | v2-094 | 谢谢 | ✓ | 1 | 222.4 | rime | 谢谢 / 写写 / 斜斜 |  |
| full | v2_test | v2-095 | 工作 | ✓ | 1 | 184.4 | rime | 工作 / 供作 / 共作 |  |
| full | v2_test | v2-098 | 朋友 | ✓ | 1 | 218.8 | rime | 朋友 / 碰 / 朋 |  |
| full | v2_test | v2-100 | 手机 | ✓ | 1 | 279.8 | rime | 手机 / 收集 / 手记 |  |
| full | v2_test | v2-101 | 城市 | ✓ | 1 | 365.6 | rime | 城市 / 诚实 / 程式 |  |
| full | v2_test | v2-102 | 世界 | ✓ | 1 | 294.1 | rime | 世界 / 时节 / 师姐 |  |
| full | v2_test | v2-103 | 天气 | ✓ | 1 | 200.6 | rime | 天气 / 天启 / 天齐 |  |
| full | v2_test | v2-104 | 时间 | ✓ | 1 | 326.4 | rime | 时间 / 事件 / 实践 |  |
| full | v2_test | v2-106 | 今天 | ✓ | 1 | 326.9 | rime | 今天 / 惊天 / 金田 |  |
| full | v2_test | v2-107 | 明天 | ✓ | 1 | 209.8 | rime | 明天 / 民田 / 命题 |  |
| full | v2_test | v2-108 | 快 | ✓ | 1 | 68.2 | msime | 快 / 会 / 㧟 |  |
| full | v2_test | v2-110 | 贵 | ✓ | 1 | 68.9 | nova | 贵 / 规 / 诡 |  |
| full | v2_test | v2-111 | 雨 | ✓ | 1 | 57.2 | nova | 雨 / 语 / 于 |  |
| full | v2_test | v2-112 | 静 | ✓ | 1 | 107.8 | nova | 静 / 警 / 惊 |  |
| full | v2_test | v2-113 | 单 | ✓ | 1 | 59.7 | rime | 单 / 但 / 淡 |  |
| full | v2_test | v2-114 | 上 | ✓ | 1 | 167.9 | rime | 上 / 伤 / 商 |  |
| full | v2_test | v2-115 | 京 | ✓ | 1 | 98.5 | rime | 京 / 经 / 竟 |  |
| full | v2_test | v2-118 | 凉 | ✓ | 1 | 112.3 | nova | 凉 / 亮 / 良 |  |

## 口径

- Top-1：最终候选第 1 位与 target 完全相等。
- MRR：target 在完整候选列表中的首个名次取倒数；未命中为 0。
- 延迟：目标拼音逐键 process_key + get_context/free_context 的墙钟时间；不含 session 创建和上文提交。
- 每个 case 新建并销毁一个 Rime session；每个变体独立临时 profile 和独立 worker 进程。
- `source_effective`：非 nova 变体直接取 `prediction/source`；nova 变体因 prediction_filter 关闭，按 `nova_lm_ready` 与 `prediction/pre_native_top` 是否被最终首候选改写显式映射为 nova/rime/unavailable。生产 nova_weight 为 guard_only，不写 `nova_weight/rewritten`；原始属性在 JSON 中保留。
- 错误 case 不计入 Top-1/MRR/延迟分母；JSON 同时给出 n/ok/errors。

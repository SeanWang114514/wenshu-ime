# 水杉神经预测 + Nova GPT-2 留出集回放

- 生成时间：2026-12-31T15:54:58.736101+00:00
- rime.dll：`C:\Program Files\Wenshu\rime.dll`
- rime.dll SHA-256：`980605d9e5676ba7e3dc199d0b50e6aabc8093e0f061026804224f0bdea9828b`
- profile 来源：`C:\Users\USER\AppData\Roaming\Wenshu`（只读复制到临时目录）
- warmup sessions：0
- 说明：每个 case 新 session；每个 variant 独立临时 profile/worker；临时 profile 叠加仓库当前 Lua，不修改生产 Lua。

## 总体结果

| 变体 | N | OK | Top-1 | MRR | Hit@N | 平均 ms | 中位 ms | P95 ms | 来源分布 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---|
| full | 127 | 127 | 96.1% | 0.980 | 100.0% | 197.4 | 158.4 | 466.5 | msime=13, nova=17, rime=97 |

## 分数据集

| 变体 | 数据集 | N | OK | Top-1 | MRR | 平均 ms | P95 ms | 来源分布 |
|---|---|---:|---:|---:|---:|---:|---:|---|
| full | v2_dev | 36 | 36 | 100.0% | 1.000 | 150.3 | 286.6 | msime=1, nova=2, rime=33 |
| full | v2_test | 83 | 83 | 95.2% | 0.976 | 167.5 | 283.5 | msime=12, nova=13, rime=58 |
| full | sentence_regression | 8 | 8 | 87.5% | 0.938 | 719.6 | 1371.1 | nova=2, rime=6 |

## 逐 case 结果

| 变体 | 数据集 | case | 目标 | Top-1 | rank | ms | source | top-3 | 错误 |
|---|---|---|---|---|---:|---:|---|---|---|
| full | v2_dev | v2-003 | 比邻 | ✓ | 1 | 152.3 | rime | 比邻 / 比零 / 贲临 |  |
| full | v2_dev | v2-006 | 归来 | ✓ | 1 | 135.3 | rime | 归来 / 鬼 / 贵 |  |
| full | v2_dev | v2-007 | 落日 | ✓ | 1 | 192.1 | rime | 落日 / 落 / 罗 |  |
| full | v2_dev | v2-010 | 一色 | ✓ | 1 | 165.6 | rime | 一色 / 异色 / 一 |  |
| full | v2_dev | v2-014 | 公园 | ✓ | 1 | 189.1 | rime | 公园 / 公元 / 贡院 |  |
| full | v2_dev | v2-016 | 跑步 | ✓ | 1 | 112.8 | rime | 跑步 / 跑不 / 跑 |  |
| full | v2_dev | v2-024 | 安全 | ✓ | 1 | 111.3 | rime | 安全 / 俺去 / 暗渠 |  |
| full | v2_dev | v2-029 | 起来 | ✓ | 1 | 132.3 | rime | 起来 / 气来 / 骑来 |  |
| full | v2_dev | v2-031 | 逛街 | ✓ | 1 | 190.4 | rime | 逛街 / 光洁 / 光解 |  |
| full | v2_dev | v2-032 | 很好 | ✓ | 1 | 123.2 | rime | 很好 / 很 / 狠 |  |
| full | v2_dev | v2-035 | 作业 | ✓ | 1 | 150.9 | rime | 作业 / 昨夜 / 坐夜 |  |
| full | v2_dev | v2-038 | 旅游 | ✓ | 1 | 146.7 | rime | 旅游 / 驴友 / 滤油 |  |
| full | v2_dev | v2-041 | 晚 | ✓ | 1 | 60.7 | nova | 晚 / 完 / 玩 |  |
| full | v2_dev | v2-043 | 起来 | ✓ | 1 | 158.4 | rime | 起来 / 齐来 / 气来 |  |
| full | v2_dev | v2-052 | 性能 | ✓ | 1 | 199.1 | rime | 性能 / 行 / 性 |  |
| full | v2_dev | v2-057 | 讨论 | ✓ | 1 | 118.7 | rime | 讨论 / 套 / 逃 |  |
| full | v2_dev | v2-061 | 信息 | ✓ | 1 | 152.4 | rime | 信息 / 心系 / 欣喜 |  |
| full | v2_dev | v2-062 | 数据 | ✓ | 1 | 220.6 | rime | 数据 / 书局 / 数句 |  |
| full | v2_dev | v2-063 | 性能 | ✓ | 1 | 224.4 | rime | 性能 / 行 / 性 |  |
| full | v2_dev | v2-064 | 保存 | ✓ | 1 | 151.3 | msime | 保存 / 包村 / 8 |  |
| full | v2_dev | v2-067 | 测试 | ✓ | 1 | 209.3 | rime | 测试 / 侧视 / 策士 |  |
| full | v2_dev | v2-068 | 请求 | ✓ | 1 | 170.0 | rime | 请求 / 清秋 / 青丘 |  |
| full | v2_dev | v2-075 | 一下 | ✓ | 1 | 170.5 | rime | 一下 / 以下 / 一吓 |  |
| full | v2_dev | v2-085 | 准备 | ✓ | 1 | 281.8 | rime | 准备 / 准 / 谆 |  |
| full | v2_dev | v2-086 | 忙 | ✓ | 1 | 76.5 | rime | 忙 / 芒 / 茫 |  |
| full | v2_dev | v2-087 | 走 | ✓ | 1 | 110.6 | rime | 走 / 奏 / 揍 |  |
| full | v2_dev | v2-089 | 去 | ✓ | 1 | 45.0 | rime | 去 / 取 / 区 |  |
| full | v2_dev | v2-090 | 难 | ✓ | 1 | 43.3 | rime | 难 / 男 / 南 |  |
| full | v2_dev | v2-096 | 学习 | ✓ | 1 | 160.6 | rime | 学习 / 学系 / 血洗 |  |
| full | v2_dev | v2-097 | 生活 | ✓ | 1 | 306.5 | rime | 生活 / 生火 / 圣火 |  |
| full | v2_dev | v2-099 | 电脑 | ✓ | 1 | 184.9 | rime | 电脑 / 点那 / 狄安娜 |  |
| full | v2_dev | v2-105 | 中国 | ✓ | 1 | 286.6 | rime | 中国 / 种过 / 中过 |  |
| full | v2_dev | v2-109 | 好 | ✓ | 1 | 57.0 | rime | 好 / 毫 / 豪 |  |
| full | v2_dev | v2-116 | 饭 | ✓ | 1 | 52.8 | rime | 饭 / 翻 / 烦 |  |
| full | v2_dev | v2-117 | 甜 | ✓ | 1 | 101.3 | nova | 甜 / 天 / 田 |  |
| full | v2_dev | v2-119 | 点 | ✓ | 1 | 65.0 | rime | 点 / · / 电 |  |
| full | v2_test | v2-001 | 故乡 | ✓ | 1 | 163.5 | rime | 故乡 / 古巷 / 古香 |  |
| full | v2_test | v2-002 | 啼鸟 | ✓ | 1 | 131.3 | nova | 啼鸟 / 提鸟 / 替你 |  |
| full | v2_test | v2-004 | 汗青 | ✓ | 1 | 212.2 | nova | 汗青 / 寒青 / 旱情 |  |
| full | v2_test | v2-005 | 婵娟 | ✓ | 1 | 269.2 | rime | 婵娟 / 产 / 颤 |  |
| full | v2_test | v2-008 | 荷花 | ✓ | 1 | 135.8 | rime | 荷花 / 呵护 / 合乎 |  |
| full | v2_test | v2-009 | 众山 | ✓ | 1 | 413.0 | nova | 众山 / 中山 / 中 |  |
| full | v2_test | v2-011 | 人物 | ✓ | 1 | 102.5 | rime | 人物 / 人无 / 任务 |  |
| full | v2_test | v2-012 | 一人 | ✓ | 1 | 157.5 | rime | 一人 / 以人 / 一任 |  |
| full | v2_test | v2-013 | 豆浆 | ✓ | 1 | 186.8 | nova | 豆浆 / 豆酱 / 都讲 |  |
| full | v2_test | v2-015 | 雨伞 | ✓ | 1 | 155.3 | rime | 雨伞 / 与 / 于 |  |
| full | v2_test | v2-017 | 晚饭 | ✓ | 1 | 151.1 | rime | 晚饭 / 碗饭 / 完 |  |
| full | v2_test | v2-018 | 邮件 | ✗ | 2 | 216.5 | msime | 有件 / 邮件 / 右键 |  |
| full | v2_test | v2-019 | 会议 | ✓ | 1 | 135.9 | rime | 会议 / 回忆 / 会以 |  |
| full | v2_test | v2-020 | 关好 | ✓ | 1 | 176.2 | rime | 关好 / 管好 / 灌好 |  |
| full | v2_test | v2-021 | 新鲜 | ✓ | 1 | 199.5 | msime | 新鲜 / 新西安 / 新线 |  |
| full | v2_test | v2-022 | 好听 | ✓ | 1 | 149.3 | rime | 好听 / O口O! / 好 |  |
| full | v2_test | v2-023 | 休息 | ✓ | 1 | 128.6 | rime | 休息 / 修习 / 修 |  |
| full | v2_test | v2-025 | 一下 | ✓ | 1 | 170.2 | rime | 一下 / 以下 / 一吓 |  |
| full | v2_test | v2-026 | 贵 | ✓ | 1 | 57.2 | nova | 贵 / 鬼 / 规 |  |
| full | v2_test | v2-027 | 门口 | ✓ | 1 | 131.1 | rime | 门口 / 门扣 / 们 |  |
| full | v2_test | v2-028 | 药 | ✓ | 1 | 75.7 | rime | 药 / 要 / 腰 |  |
| full | v2_test | v2-030 | 快递 | ✓ | 1 | 130.2 | rime | 快递 / 酷爱 / 苦艾 |  |
| full | v2_test | v2-033 | 衣服 | ✓ | 1 | 149.6 | msime | 衣服 / 一副 / 一付 |  |
| full | v2_test | v2-034 | 降温 | ✓ | 1 | 283.5 | rime | 降温 / 姜文 / 激昂 |  |
| full | v2_test | v2-036 | 上班 | ✓ | 1 | 252.1 | msime | 上班 / 上半 / 上板 |  |
| full | v2_test | v2-037 | 花草 | ✓ | 1 | 144.3 | rime | 花草 / 滑草 / 滑槽 |  |
| full | v2_test | v2-039 | 咸 | ✓ | 1 | 85.0 | nova | 咸 / 显 / 现 |  |
| full | v2_test | v2-040 | 灯 | ✓ | 1 | 73.2 | nova | 灯 / 等 / 登 |  |
| full | v2_test | v2-042 | 完了 | ✓ | 1 | 143.3 | rime | 完了 / 晚了 / 玩了 |  |
| full | v2_test | v2-044 | 舒服 | ✓ | 1 | 265.4 | msime | 舒服 / 熟妇 / 束缚 |  |
| full | v2_test | v2-045 | 银行 | ✓ | 1 | 253.0 | msime | 银行 / 英航 / 引航 |  |
| full | v2_test | v2-046 | 见面 | ✓ | 1 | 256.0 | rime | 见面 / 减免 / 键面 |  |
| full | v2_test | v2-047 | 不错 | ✓ | 1 | 119.0 | rime | 不错 / 不粗 / 不 |  |
| full | v2_test | v2-048 | 进度 | ✓ | 1 | 163.5 | msime | 进度 / 精度 / 经度 |  |
| full | v2_test | v2-049 | 数据 | ✓ | 1 | 214.4 | rime | 数据 / 数句 / 书局 |  |
| full | v2_test | v2-050 | 结果 | ✓ | 1 | 217.3 | rime | 结果 / 接过 / 结过 |  |
| full | v2_test | v2-051 | 日志 | ✓ | 1 | 86.5 | msime | 日志 / 日至 / 日值 |  |
| full | v2_test | v2-053 | 异常 | ✓ | 1 | 271.7 | nova | 异常 / 一场 / 一长 |  |
| full | v2_test | v2-054 | 正确 | ✓ | 1 | 302.2 | rime | 正确 / 正缺 / 争取 |  |
| full | v2_test | v2-055 | 三点 | ✓ | 1 | 170.4 | rime | 三点 / 散点 / 三地 |  |
| full | v2_test | v2-056 | 发送 | ✓ | 1 | 104.1 | rime | 发送 / 发 / 法 |  |
| full | v2_test | v2-058 | 问题 | ✗ | 2 | 141.2 | rime | 文体 / 问题 / 文替 |  |
| full | v2_test | v2-059 | 版本 | ✓ | 1 | 181.4 | rime | 版本 / 半本 / 坂本 |  |
| full | v2_test | v2-060 | 回复 | ✗ | 2 | 123.8 | rime | 恢复 / 回复 / 回覆 |  |
| full | v2_test | v2-065 | 体验 | ✓ | 1 | 118.2 | rime | 体验 / 提 / 题 |  |
| full | v2_test | v2-066 | 功能 | ✓ | 1 | 144.6 | rime | 功能 / 供能 / 公 |  |
| full | v2_test | v2-069 | 服务器 | ✓ | 1 | 183.6 | rime | 服务器 / 服务期 / 副武器 |  |
| full | v2_test | v2-070 | 网盘 | ✓ | 1 | 192.2 | rime | 网盘 / 王泮 / 王 |  |
| full | v2_test | v2-071 | 结构 | ✓ | 1 | 201.6 | rime | 结构 / 解构 / 结垢 |  |
| full | v2_test | v2-072 | 风险 | ✓ | 1 | 199.8 | rime | 风险 / 缝线 / 奉献 |  |
| full | v2_test | v2-073 | 不错 | ✓ | 1 | 101.8 | rime | 不错 / 不粗 / 不 |  |
| full | v2_test | v2-074 | 道理 | ✓ | 1 | 115.7 | rime | 道理 / 倒立 / 岛里 |  |
| full | v2_test | v2-076 | 吃饭 | ✓ | 1 | 201.1 | rime | 吃饭 / 吃 / 持 |  |
| full | v2_test | v2-077 | 一遍 | ✓ | 1 | 202.8 | nova | 一遍 / 一边 / 一变 |  |
| full | v2_test | v2-078 | 简单 | ✓ | 1 | 254.8 | rime | 简单 / 煎蛋 / 减淡 |  |
| full | v2_test | v2-079 | 意思 | ✗ | 2 | 155.9 | msime | 一丝 / 意思 / 疑似 |  |
| full | v2_test | v2-080 | 想法 | ✓ | 1 | 226.4 | msime | 想法 / 相法 / 想 |  |
| full | v2_test | v2-081 | 回来 | ✓ | 1 | 129.1 | msime | 回来 / 会来 / 惠来 |  |
| full | v2_test | v2-082 | 你 | ✓ | 1 | 34.8 | rime | 你 / 尼 / 泥 |  |
| full | v2_test | v2-083 | 定了 | ✓ | 1 | 126.4 | rime | 定了 / 订了 / 顶了 |  |
| full | v2_test | v2-084 | 说 | ✓ | 1 | 133.7 | rime | 说 / 烁 / 朔 |  |
| full | v2_test | v2-088 | 办 | ✓ | 1 | 56.8 | rime | 办 / 半 / 搬 |  |
| full | v2_test | v2-091 | 热情 | ✓ | 1 | 74.4 | rime | 热情 / 热 / 惹 |  |
| full | v2_test | v2-092 | 帮助 | ✓ | 1 | 248.2 | rime | 帮助 / 帮主 / 绑住 |  |
| full | v2_test | v2-093 | 你好 | ✓ | 1 | 137.8 | rime | 你好 / 拟好 / 你 |  |
| full | v2_test | v2-094 | 谢谢 | ✓ | 1 | 205.0 | rime | 谢谢 / 写写 / 斜斜 |  |
| full | v2_test | v2-095 | 工作 | ✓ | 1 | 169.2 | rime | 工作 / 供作 / 共作 |  |
| full | v2_test | v2-098 | 朋友 | ✓ | 1 | 212.0 | rime | 朋友 / 碰 / 朋 |  |
| full | v2_test | v2-100 | 手机 | ✓ | 1 | 290.1 | rime | 手机 / 收集 / 手记 |  |
| full | v2_test | v2-101 | 城市 | ✓ | 1 | 367.9 | rime | 城市 / 诚实 / 程式 |  |
| full | v2_test | v2-102 | 世界 | ✓ | 1 | 242.6 | rime | 世界 / 时节 / 师姐 |  |
| full | v2_test | v2-103 | 天气 | ✓ | 1 | 160.6 | rime | 天气 / 天启 / 天齐 |  |
| full | v2_test | v2-104 | 时间 | ✓ | 1 | 260.5 | rime | 时间 / 事件 / 实践 |  |
| full | v2_test | v2-106 | 今天 | ✓ | 1 | 222.1 | rime | 今天 / 惊天 / 金田 |  |
| full | v2_test | v2-107 | 明天 | ✓ | 1 | 177.9 | rime | 明天 / 民田 / 命题 |  |
| full | v2_test | v2-108 | 快 | ✓ | 1 | 60.6 | msime | 快 / 会 / 㧟 |  |
| full | v2_test | v2-110 | 贵 | ✓ | 1 | 66.3 | nova | 贵 / 规 / 诡 |  |
| full | v2_test | v2-111 | 雨 | ✓ | 1 | 59.2 | nova | 雨 / 语 / 于 |  |
| full | v2_test | v2-112 | 静 | ✓ | 1 | 100.9 | nova | 静 / 警 / 惊 |  |
| full | v2_test | v2-113 | 单 | ✓ | 1 | 56.2 | rime | 单 / 但 / 淡 |  |
| full | v2_test | v2-114 | 上 | ✓ | 1 | 153.2 | rime | 上 / 伤 / 商 |  |
| full | v2_test | v2-115 | 京 | ✓ | 1 | 94.1 | rime | 京 / 经 / 竟 |  |
| full | v2_test | v2-118 | 凉 | ✓ | 1 | 111.9 | nova | 凉 / 亮 / 良 |  |
| full | sentence_regression | sr-01 | 今天天气很好 | ✓ | 1 | 753.2 | rime | 今天天气很好 / 今天天气 / 今天 |  |
| full | sentence_regression | sr-02 | 我们一起去公园玩 | ✓ | 1 | 720.9 | rime | 我们一起去公园玩 / 我们一起去 / 我们一起 |  |
| full | sentence_regression | sr-03 | 明天我们一起吃饭 | ✓ | 1 | 691.3 | rime | 明天我们一起吃饭 / 明天我们 / 明天我 |  |
| full | sentence_regression | sr-04 | 这是一个很好的机会 | ✓ | 1 | 1371.1 | rime | 这是一个很好的机会 / 这是一个 / 这是 |  |
| full | sentence_regression | sr-05 | 我想去北京旅游 | ✓ | 1 | 628.0 | rime | 我想去北京旅游 / 我想去北京 / 我想去 |  |
| full | sentence_regression | sr-06 | 现在去上班 | ✓ | 1 | 724.8 | rime | 现在去上班 / 现在去 / 现在 |  |
| full | sentence_regression | sr-07 | 想个方案 | ✓ | 1 | 466.5 | nova | 想个方案 / 像个方案 / 向各方 |  |
| full | sentence_regression | sr-08 | 像个方案 | ✗ | 2 | 400.6 | nova | 想个方案 / 像个方案 / 向各方 |  |

## 口径

- Top-1：最终候选第 1 位与 target 完全相等。
- MRR：target 在完整候选列表中的首个名次取倒数；未命中为 0。
- 延迟：目标拼音逐键 process_key + get_context/free_context 的墙钟时间；不含 session 创建和上文提交。
- 每个 case 新建并销毁一个 Rime session；每个变体独立临时 profile 和独立 worker 进程。
- `source_effective`：非 nova 变体直接取 `prediction/source`；nova 变体因 prediction_filter 关闭，按 `nova_lm_ready` 与 `prediction/pre_native_top` 是否被最终首候选改写显式映射为 nova/rime/unavailable。生产 nova_weight 为 guard_only，不写 `nova_weight/rewritten`；原始属性在 JSON 中保留。
- 错误 case 不计入 Top-1/MRR/延迟分母；JSON 同时给出 n/ok/errors。

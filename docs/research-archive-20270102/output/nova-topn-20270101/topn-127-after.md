# 水杉神经预测 + Nova GPT-2 留出集回放

- 生成时间：2027-01-01T10:05:21.419558+00:00
- rime.dll：`D:\wenshu-native-topn\src\librime\dist\lib\rime.dll`
- rime.dll SHA-256：`f44126234685034ceee34cd6b4c6e13b3f3c79d5290540af5d6c6eb24694462e`
- profile 来源：`C:\Users\USER\AppData\Roaming\Wenshu`（只读复制到临时目录）
- warmup sessions：0
- 说明：每个 case 新 session；每个 variant 独立临时 profile/worker；临时 profile 叠加仓库当前 Lua，不修改生产 Lua。

## 总体结果

| 变体 | N | OK | Top-1 | MRR | Hit@N | 平均 ms | 中位 ms | P95 ms | 来源分布 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---|
| full | 127 | 126 | 98.4% | 0.992 | 100.0% | 188.9 | 152.6 | 417.9 | msime=12, nova=17, rime=97 |

## 分数据集

| 变体 | 数据集 | N | OK | Top-1 | MRR | 平均 ms | P95 ms | 来源分布 |
|---|---|---:|---:|---:|---:|---:|---:|---|
| full | v2_dev | 36 | 36 | 100.0% | 1.000 | 146.7 | 296.7 | msime=1, nova=2, rime=33 |
| full | v2_test | 83 | 82 | 97.6% | 0.988 | 159.1 | 273.1 | msime=11, nova=14, rime=57 |
| full | sentence_regression | 8 | 8 | 100.0% | 1.000 | 684.7 | 1362.4 | nova=1, rime=7 |

## 逐 case 结果

| 变体 | 数据集 | case | 目标 | Top-1 | rank | ms | source | top-3 | 错误 |
|---|---|---|---|---|---:|---:|---|---|---|
| full | v2_dev | v2-003 | 比邻 | ✓ | 1 | 137.5 | rime | 比邻 / 比临 / 比林 |  |
| full | v2_dev | v2-006 | 归来 | ✓ | 1 | 126.2 | rime | 归来 / 归徕 / 跪来 |  |
| full | v2_dev | v2-007 | 落日 | ✓ | 1 | 123.9 | rime | 落日 / 罗日 / 裸日 |  |
| full | v2_dev | v2-010 | 一色 | ✓ | 1 | 144.7 | rime | 一色 / 一瑟 / 意色 |  |
| full | v2_dev | v2-014 | 公园 | ✓ | 1 | 158.0 | rime | 公园 / 公元 / 贡院 |  |
| full | v2_dev | v2-016 | 跑步 | ✓ | 1 | 100.0 | rime | 跑步 / 跑不 / 泡不 |  |
| full | v2_dev | v2-024 | 安全 | ✓ | 1 | 119.3 | rime | 安全 / 安泉 / 按权 |  |
| full | v2_dev | v2-029 | 起来 | ✓ | 1 | 137.8 | rime | 起来 / 起赖 / 奇来 |  |
| full | v2_dev | v2-031 | 逛街 | ✓ | 1 | 205.0 | rime | 逛街 / 逛姐 / 逛杰 |  |
| full | v2_dev | v2-032 | 很好 | ✓ | 1 | 251.7 | rime | 很好 / 狠好 / 很豪 |  |
| full | v2_dev | v2-035 | 作业 | ✓ | 1 | 142.4 | rime | 作业 / 作也 / 作夜 |  |
| full | v2_dev | v2-038 | 旅游 | ✓ | 1 | 132.7 | rime | 旅游 / 驴友 / 绿油 |  |
| full | v2_dev | v2-041 | 晚 | ✓ | 1 | 48.1 | nova | 晚 / 玩 / 完 |  |
| full | v2_dev | v2-043 | 起来 | ✓ | 1 | 148.9 | rime | 起来 / 齐来 / 起赖 |  |
| full | v2_dev | v2-052 | 性能 | ✓ | 1 | 219.0 | rime | 性能 / 型能 / 行能 |  |
| full | v2_dev | v2-057 | 讨论 | ✓ | 1 | 117.8 | rime | 讨论 / 讨纶 / 韬论 |  |
| full | v2_dev | v2-061 | 信息 | ✓ | 1 | 146.3 | rime | 信息 / 新系 / 信系 |  |
| full | v2_dev | v2-062 | 数据 | ✓ | 1 | 214.9 | rime | 数据 / 书柜 / 数具 |  |
| full | v2_dev | v2-063 | 性能 | ✓ | 1 | 190.8 | rime | 性能 / 型能 / 行能 |  |
| full | v2_dev | v2-064 | 保存 | ✓ | 1 | 132.3 | msime | 保存 / 包存 / 报存 |  |
| full | v2_dev | v2-067 | 测试 | ✓ | 1 | 192.6 | rime | 测试 / 测视 / 测是 |  |
| full | v2_dev | v2-068 | 请求 | ✓ | 1 | 167.7 | rime | 请求 / 请球 / 请邱 |  |
| full | v2_dev | v2-075 | 一下 | ✓ | 1 | 166.2 | rime | 一下 / 以下 / 已下 |  |
| full | v2_dev | v2-085 | 准备 | ✓ | 1 | 299.2 | rime | 准备 / 准呗 / 屯碑 |  |
| full | v2_dev | v2-086 | 忙 | ✓ | 1 | 76.4 | rime | 忙 / 茫 / 盲 |  |
| full | v2_dev | v2-087 | 走 | ✓ | 1 | 110.0 | rime | 走 / 揍 / 奏 |  |
| full | v2_dev | v2-089 | 去 | ✓ | 1 | 44.0 | rime | 去 / 取 / 区 |  |
| full | v2_dev | v2-090 | 难 | ✓ | 1 | 46.9 | rime | 难 / 男 / 南 |  |
| full | v2_dev | v2-096 | 学习 | ✓ | 1 | 157.1 | rime | 学习 / 学西 / 薛西 |  |
| full | v2_dev | v2-097 | 生活 | ✓ | 1 | 281.6 | rime | 生活 / 生火 / 圣火 |  |
| full | v2_dev | v2-099 | 电脑 | ✓ | 1 | 179.0 | rime | 电脑 / 点脑 / 癫闹 |  |
| full | v2_dev | v2-105 | 中国 | ✓ | 1 | 296.7 | rime | 中国 / 钟国 / 重过 |  |
| full | v2_dev | v2-109 | 好 | ✓ | 1 | 53.9 | rime | 好 / 豪 / 号 |  |
| full | v2_dev | v2-116 | 饭 | ✓ | 1 | 51.0 | rime | 饭 / 番 / 反 |  |
| full | v2_dev | v2-117 | 甜 | ✓ | 1 | 87.6 | nova | 甜 / 天 / 恬 |  |
| full | v2_dev | v2-119 | 点 | ✓ | 1 | 72.5 | rime | 点 / 踮 / 颠 |  |
| full | v2_test | v2-001 | 故乡 | ✓ | 1 | 162.9 | rime | 故乡 / 古想 / 古翔 |  |
| full | v2_test | v2-002 | 啼鸟 | ✓ | 1 | 130.2 | nova | 啼鸟 / 啼脲 / 梯鸟 |  |
| full | v2_test | v2-004 | 汗青 | ✓ | 1 | 214.5 | nova | 汗青 / 汉青 / 汗清 |  |
| full | v2_test | v2-005 | 婵娟 | ✓ | 1 | 240.7 | rime | 婵娟 / 婵眷 / 婵卷 |  |
| full | v2_test | v2-008 | 荷花 | ✓ | 1 | 131.1 | rime | 荷花 / 荷华 / 河花 |  |
| full | v2_test | v2-009 | 众山 | ✓ | 1 | 377.1 | nova | 众山 / 中山 / 众善 |  |
| full | v2_test | v2-011 | 人物 | ✓ | 1 | 95.0 | rime | 人物 / 人亡 / 人无 |  |
| full | v2_test | v2-012 | 一人 | ✗ | — | — |  |  | RuntimeError: context commit failed: context text not in candidates: '遥知' (top=['要知', '要直', '要治', '要支', '要旨', '要职']) |
| full | v2_test | v2-013 | 豆浆 | ✓ | 1 | 181.8 | nova | 豆浆 / 豆酱 / 豆桨 |  |
| full | v2_test | v2-015 | 雨伞 | ✓ | 1 | 162.1 | rime | 雨伞 / 雨三 / 御三 |  |
| full | v2_test | v2-017 | 晚饭 | ✓ | 1 | 146.9 | rime | 晚饭 / 完饭 / 碗饭 |  |
| full | v2_test | v2-018 | 邮件 | ✓ | 1 | 202.2 | msime | 邮件 / 邮简 / 有件 |  |
| full | v2_test | v2-019 | 会议 | ✓ | 1 | 125.2 | rime | 会议 / 会一 / 回一 |  |
| full | v2_test | v2-020 | 关好 | ✓ | 1 | 155.5 | rime | 关好 / 管好 / 灌好 |  |
| full | v2_test | v2-021 | 新鲜 | ✓ | 1 | 202.3 | msime | 新鲜 / 新现 / 新纤 |  |
| full | v2_test | v2-022 | 好听 | ✓ | 1 | 141.1 | rime | 好听 / 好停 / 好挺 |  |
| full | v2_test | v2-023 | 休息 | ✓ | 1 | 120.0 | rime | 休息 / 修息 / 修习 |  |
| full | v2_test | v2-025 | 一下 | ✓ | 1 | 173.6 | rime | 一下 / 以下 / 已下 |  |
| full | v2_test | v2-026 | 贵 | ✓ | 1 | 59.5 | nova | 贵 / 诡 / 鬼 |  |
| full | v2_test | v2-027 | 门口 | ✓ | 1 | 109.6 | rime | 门口 / 们口 / 们扣 |  |
| full | v2_test | v2-028 | 药 | ✓ | 1 | 75.0 | rime | 药 / 要 / 腰 |  |
| full | v2_test | v2-030 | 快递 | ✓ | 1 | 112.2 | rime | 快递 / 块地 / 快滴 |  |
| full | v2_test | v2-033 | 衣服 | ✓ | 1 | 142.0 | msime | 衣服 / 衣符 / 义服 |  |
| full | v2_test | v2-034 | 降温 | ✓ | 1 | 258.9 | rime | 降温 / 降稳 / 强温 |  |
| full | v2_test | v2-036 | 上班 | ✓ | 1 | 273.1 | msime | 上班 / 上半 / 上坂 |  |
| full | v2_test | v2-037 | 花草 | ✓ | 1 | 141.1 | rime | 花草 / 花操 / 花曹 |  |
| full | v2_test | v2-039 | 咸 | ✓ | 1 | 87.9 | nova | 咸 / 鲜 / 闲 |  |
| full | v2_test | v2-040 | 灯 | ✓ | 1 | 73.9 | nova | 灯 / 等 / 登 |  |
| full | v2_test | v2-042 | 完了 | ✓ | 1 | 124.3 | rime | 完了 / 完嘞 / 完勒 |  |
| full | v2_test | v2-044 | 舒服 | ✓ | 1 | 229.5 | msime | 舒服 / 束缚 / 淑妇 |  |
| full | v2_test | v2-045 | 银行 | ✓ | 1 | 231.9 | msime | 银行 / 引航 / 印巷 |  |
| full | v2_test | v2-046 | 见面 | ✓ | 1 | 230.4 | rime | 见面 / 见免 / 见绵 |  |
| full | v2_test | v2-047 | 不错 | ✓ | 1 | 114.0 | rime | 不错 / 不搓 / 不措 |  |
| full | v2_test | v2-048 | 进度 | ✓ | 1 | 158.5 | msime | 进度 / 禁毒 / 进渡 |  |
| full | v2_test | v2-049 | 数据 | ✓ | 1 | 227.1 | rime | 数据 / 书据 / 书局 |  |
| full | v2_test | v2-050 | 结果 | ✓ | 1 | 233.2 | rime | 结果 / 解果 / 截果 |  |
| full | v2_test | v2-051 | 日志 | ✓ | 1 | 92.6 | nova | 日志 / 日知 / 日制 |  |
| full | v2_test | v2-053 | 异常 | ✓ | 1 | 268.9 | nova | 异常 / 一长 / 一场 |  |
| full | v2_test | v2-054 | 正确 | ✓ | 1 | 297.4 | rime | 正确 / 正却 / 证确 |  |
| full | v2_test | v2-055 | 三点 | ✓ | 1 | 165.3 | rime | 三点 / 三店 / 叁点 |  |
| full | v2_test | v2-056 | 发送 | ✓ | 1 | 117.0 | rime | 发送 / 发宋 / 发嵩 |  |
| full | v2_test | v2-058 | 问题 | ✗ | 2 | 160.4 | rime | 文体 / 问题 / 稳体 |  |
| full | v2_test | v2-059 | 版本 | ✓ | 1 | 179.7 | rime | 版本 / 半本 / 坂本 |  |
| full | v2_test | v2-060 | 回复 | ✗ | 2 | 136.6 | rime | 恢复 / 回复 / 回覆 |  |
| full | v2_test | v2-065 | 体验 | ✓ | 1 | 101.1 | rime | 体验 / 体眼 / 体研 |  |
| full | v2_test | v2-066 | 功能 | ✓ | 1 | 144.4 | rime | 功能 / 攻能 / 工能 |  |
| full | v2_test | v2-069 | 服务器 | ✓ | 1 | 152.0 | rime | 服务器 / 服务期 / 副武器 |  |
| full | v2_test | v2-070 | 网盘 | ✓ | 1 | 175.1 | rime | 网盘 / 王攀 / 王胖 |  |
| full | v2_test | v2-071 | 结构 | ✓ | 1 | 202.1 | rime | 结构 / 解构 / 接沟 |  |
| full | v2_test | v2-072 | 风险 | ✓ | 1 | 190.3 | rime | 风险 / 奉献 / 风限 |  |
| full | v2_test | v2-073 | 不错 | ✓ | 1 | 97.9 | rime | 不错 / 不措 / 部错 |  |
| full | v2_test | v2-074 | 道理 | ✓ | 1 | 115.7 | rime | 道理 / 道里 / 道哩 |  |
| full | v2_test | v2-076 | 吃饭 | ✓ | 1 | 187.6 | rime | 吃饭 / 吃番 / 吃翻 |  |
| full | v2_test | v2-077 | 一遍 | ✓ | 1 | 192.1 | nova | 一遍 / 一边 / 一编 |  |
| full | v2_test | v2-078 | 简单 | ✓ | 1 | 218.0 | rime | 简单 / 贱但 / 煎蛋 |  |
| full | v2_test | v2-079 | 意思 | ✓ | 1 | 142.8 | msime | 意思 / 一丝 / 疑似 |  |
| full | v2_test | v2-080 | 想法 | ✓ | 1 | 186.8 | msime | 想法 / 想发 / 向法 |  |
| full | v2_test | v2-081 | 回来 | ✓ | 1 | 119.1 | msime | 回来 / 会来 / 回赖 |  |
| full | v2_test | v2-082 | 你 | ✓ | 1 | 34.1 | rime | 你 / 尼 / 泥 |  |
| full | v2_test | v2-083 | 定了 | ✓ | 1 | 115.9 | rime | 定了 / 订了 / 定嘞 |  |
| full | v2_test | v2-084 | 说 | ✓ | 1 | 133.1 | rime | 说 / 烁 / 朔 |  |
| full | v2_test | v2-088 | 办 | ✓ | 1 | 55.2 | rime | 办 / 搬 / 扮 |  |
| full | v2_test | v2-091 | 热情 | ✓ | 1 | 70.3 | rime | 热情 / 热亲 / 热请 |  |
| full | v2_test | v2-092 | 帮助 | ✓ | 1 | 205.9 | rime | 帮助 / 帮主 / 帮住 |  |
| full | v2_test | v2-093 | 你好 | ✓ | 1 | 119.4 | rime | 你好 / 你号 / 你耗 |  |
| full | v2_test | v2-094 | 谢谢 | ✓ | 1 | 180.5 | rime | 谢谢 / 蟹蟹 / 歇歇 |  |
| full | v2_test | v2-095 | 工作 | ✓ | 1 | 153.3 | rime | 工作 / 工做 / 公左 |  |
| full | v2_test | v2-098 | 朋友 | ✓ | 1 | 170.2 | rime | 朋友 / 彭友 / 鹏友 |  |
| full | v2_test | v2-100 | 手机 | ✓ | 1 | 241.5 | rime | 手机 / 收集 / 首期 |  |
| full | v2_test | v2-101 | 城市 | ✓ | 1 | 319.7 | rime | 城市 / 盛世 / 诚实 |  |
| full | v2_test | v2-102 | 世界 | ✓ | 1 | 252.8 | rime | 世界 / 师姐 / 是姐 |  |
| full | v2_test | v2-103 | 天气 | ✓ | 1 | 169.0 | rime | 天气 / 天启 / 天齐 |  |
| full | v2_test | v2-104 | 时间 | ✓ | 1 | 281.2 | rime | 时间 / 事件 / 实践 |  |
| full | v2_test | v2-106 | 今天 | ✓ | 1 | 229.4 | rime | 今天 / 惊天 / 金田 |  |
| full | v2_test | v2-107 | 明天 | ✓ | 1 | 175.2 | rime | 明天 / 民田 / 命题 |  |
| full | v2_test | v2-108 | 快 | ✓ | 1 | 62.7 | msime | 快 / 块 / 筷 |  |
| full | v2_test | v2-110 | 贵 | ✓ | 1 | 65.8 | nova | 贵 / 诡 / 鬼 |  |
| full | v2_test | v2-111 | 雨 | ✓ | 1 | 56.2 | nova | 雨 / 玉 / 郁 |  |
| full | v2_test | v2-112 | 静 | ✓ | 1 | 85.9 | nova | 静 / 净 / 靖 |  |
| full | v2_test | v2-113 | 单 | ✓ | 1 | 56.1 | rime | 单 / 但 / 淡 |  |
| full | v2_test | v2-114 | 上 | ✓ | 1 | 143.3 | rime | 上 / 伤 / 商 |  |
| full | v2_test | v2-115 | 京 | ✓ | 1 | 82.4 | rime | 京 / 境 / 静 |  |
| full | v2_test | v2-118 | 凉 | ✓ | 1 | 100.5 | nova | 凉 / 亮 / 良 |  |
| full | sentence_regression | sr-01 | 今天天气很好 | ✓ | 1 | 698.7 | rime | 今天天气很好 / 今天天气狠好 / 今天天气很豪 |  |
| full | sentence_regression | sr-02 | 我们一起去公园玩 | ✓ | 1 | 646.3 | rime | 我们一起去公园玩 / 我们一起去公园晚 / 我们一起去公园万 |  |
| full | sentence_regression | sr-03 | 明天我们一起吃饭 | ✓ | 1 | 626.2 | rime | 明天我们一起吃饭 / 明天我们一起吃番 / 明天我们一齐吃饭 |  |
| full | sentence_regression | sr-04 | 这是一个很好的机会 | ✓ | 1 | 1362.4 | rime | 这是一个很好的机会 / 这是一个很好的集会 / 这是一个很好的积灰 |  |
| full | sentence_regression | sr-05 | 我想去北京旅游 | ✓ | 1 | 667.0 | rime | 我想去北京旅游 / 我想去北京驴友 / 我想去北境旅游 |  |
| full | sentence_regression | sr-06 | 现在去上班 | ✓ | 1 | 693.9 | rime | 现在去上班 / 现在去上半 / 现在区上班 |  |
| full | sentence_regression | sr-07 | 想个方案 | ✓ | 1 | 417.9 | nova | 想个方案 / 向各方安 / 想各方安 |  |
| full | sentence_regression | sr-08 | 像个方案 | ✓ | 1 | 365.3 | rime | 像个方案 / 想个方案 / 像个放广 |  |

## 口径

- Top-1：最终候选第 1 位与 target 完全相等。
- MRR：target 在完整候选列表中的首个名次取倒数；未命中为 0。
- 延迟：目标拼音逐键 process_key + get_context/free_context 的墙钟时间；不含 session 创建和上文提交。
- 每个 case 新建并销毁一个 Rime session；每个变体独立临时 profile 和独立 worker 进程。
- `source_effective`：非 nova 变体直接取 `prediction/source`；nova 变体因 prediction_filter 关闭，按 `nova_lm_ready` 与 `prediction/pre_native_top` 是否被最终首候选改写显式映射为 nova/rime/unavailable。生产 nova_weight 为 guard_only，不写 `nova_weight/rewritten`；原始属性在 JSON 中保留。
- 错误 case 不计入 Top-1/MRR/延迟分母；JSON 同时给出 n/ok/errors。

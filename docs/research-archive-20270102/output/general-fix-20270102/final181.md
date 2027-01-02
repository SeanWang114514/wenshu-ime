# 水杉神经预测 + Nova GPT-2 留出集回放

- 生成时间：2027-01-02T02:43:34.911237+00:00
- rime.dll：`D:\wenshu-native-topn\joint-repick-bin-20270102\rime.dll`
- rime.dll SHA-256：`66cf04ddb38dd854e13e631f1f1b19b295e7e160e43c469d251e9890f2977c21`
- profile 来源：`C:\Users\USER\AppData\Roaming\Wenshu`（只读复制到临时目录）
- warmup sessions：0
- 说明：每个 case 新 session；每个 variant 独立临时 profile/worker；临时 profile 叠加仓库当前 Lua，不修改生产 Lua。

## 总体结果

| 变体 | N | OK | Top-1 | MRR | Hit@N | 平均 ms | 中位 ms | P95 ms | 来源分布 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---|
| full | 181 | 181 | 98.3% | 0.989 | 99.4% | 180.8 | 150.5 | 368.0 | msime=19, nova=25, rime=137 |

## 分数据集

| 变体 | 数据集 | N | OK | Top-1 | MRR | 平均 ms | P95 ms | 来源分布 |
|---|---|---:|---:|---:|---:|---:|---:|---|
| full | daily | 18 | 18 | 100.0% | 1.000 | 187.0 | 578.0 | nova=2, rime=16 |
| full | literary | 18 | 18 | 94.4% | 0.944 | 152.1 | 237.3 | msime=1, nova=6, rime=11 |
| full | sentence_regression | 8 | 8 | 100.0% | 1.000 | 726.6 | 1365.8 | nova=1, rime=7 |
| full | tech | 18 | 18 | 100.0% | 1.000 | 151.6 | 261.0 | msime=5, nova=1, rime=12 |
| full | v2_dev | 36 | 36 | 100.0% | 1.000 | 133.0 | 266.7 | msime=1, nova=2, rime=33 |
| full | v2_test | 83 | 83 | 97.6% | 0.988 | 160.2 | 261.3 | msime=12, nova=13, rime=58 |

## 逐 case 结果

| 变体 | 数据集 | case | 目标 | Top-1 | rank | ms | source | top-3 | 错误 |
|---|---|---|---|---|---:|---:|---|---|---|
| full | daily | daily-01 | 怎么样 | ✓ | 1 | 183.3 | rime | 怎么样 / 怎么养 / 怎么 |  |
| full | daily | daily-02 | 吃饭 | ✓ | 1 | 185.1 | rime | 吃饭 / 吃 / 持 |  |
| full | daily | daily-03 | 什么时候 | ✓ | 1 | 578.0 | rime | 什么时候 / 什么是 / 什么事 |  |
| full | daily | daily-04 | 锻炼 | ✓ | 1 | 152.6 | rime | 锻炼 / 锻练 / 断链 |  |
| full | daily | daily-05 | 出发 | ✓ | 1 | 189.1 | rime | 出发 / 触发 / 处罚 |  |
| full | daily | daily-06 | 看电影 | ✓ | 1 | 180.1 | rime | 看电影 / 看点 / 看店 |  |
| full | daily | daily-07 | 做饭 | ✓ | 1 | 145.6 | rime | 做饭 / 做 / 作 |  |
| full | daily | daily-08 | 大雨 | ✓ | 1 | 103.3 | nova | 大雨 / 大于 / > |  |
| full | daily | daily-09 | 睡觉 | ✓ | 1 | 223.7 | rime | 睡觉 / 水饺 / 谁叫 |  |
| full | daily | daily-10 | 关好 | ✓ | 1 | 144.2 | rime | 关好 / 管好 / 灌好 |  |
| full | daily | daily-11 | 消息 | ✓ | 1 | 155.0 | nova | 消息 / 小西 / 小溪 |  |
| full | daily | daily-12 | 开会 | ✓ | 1 | 124.6 | rime | 开会 / 开慧 / 开 |  |
| full | daily | daily-13 | 服务 | ✓ | 1 | 79.7 | rime | 服务 / 服 / 夫 |  |
| full | daily | daily-14 | 喝咖啡 | ✓ | 1 | 188.9 | rime | 喝咖啡 / 贺卡 / 和 |  |
| full | daily | daily-15 | 打电话 | ✓ | 1 | 217.3 | rime | 打电话 / 大殿 / 大典 |  |
| full | daily | daily-16 | 见面 | ✓ | 1 | 230.0 | rime | 见面 / 减免 / 键面 |  |
| full | daily | daily-17 | 打字 | ✓ | 1 | 134.7 | rime | 打字 / 大自 / 大字 |  |
| full | daily | daily-18 | 未来 | ✓ | 1 | 150.5 | rime | 未来 / 蔚来 / 喂！(#`O′) |  |
| full | literary | lit-01 | 低头 | ✓ | 1 | 117.2 | rime | 低头 / 地头 / 地 |  |
| full | literary | lit-02 | 处处 | ✓ | 1 | 236.8 | nova | 处处 / 初出 / 楚楚 |  |
| full | literary | lit-03 | 花落 | ✓ | 1 | 132.5 | rime | 花落 / 滑落 / 花螺 |  |
| full | literary | lit-04 | 黄河 | ✓ | 1 | 163.3 | rime | 黄河 / 黄鹤 / 环合 |  |
| full | literary | lit-05 | 更上 | ✓ | 1 | 184.4 | rime | 更上 / 更 / 耿 |  |
| full | literary | lit-06 | 天涯 | ✓ | 1 | 136.9 | rime | 天涯 / 天呀 / 天崖 |  |
| full | literary | lit-07 | 一览 | ✓ | 1 | 149.5 | rime | 一览 / 一栏 / 宜兰 |  |
| full | literary | lit-08 | 直挂 | ✓ | 1 | 237.3 | rime | 直挂 / 只顾 / 之故 |  |
| full | literary | lit-09 | 柳暗 | ✓ | 1 | 89.7 | nova | 柳暗 / 六安 / 硫胺 |  |
| full | literary | lit-10 | 秋水 | ✓ | 1 | 184.8 | rime | 秋水 / 秋谁 / 泅水 |  |
| full | literary | lit-11 | 留取 | ✓ | 1 | 123.3 | nova | 留取 / 六区 / 流去 |  |
| full | literary | lit-12 | 千里 | ✓ | 1 | 136.2 | nova | 千里 / 潜力 / 前例 |  |
| full | literary | lit-13 | 二月 | ✓ | 1 | 77.1 | rime | 二月 / Feb. / February |  |
| full | literary | lit-14 | 映日 | ✓ | 1 | 171.8 | rime | 映日 / 英日 / 应 |  |
| full | literary | lit-15 | 唯见 | ✗ | — | 172.6 | msime | 未见 / 为奸 / 为鉴 |  |
| full | literary | lit-16 | 万径 | ✓ | 1 | 164.2 | nova | 万径 / 晚景 / 万金 |  |
| full | literary | lit-17 | 一行 | ✓ | 1 | 166.0 | rime | 一行 / 移行 / 一 |  |
| full | literary | lit-18 | 门泊 | ✓ | 1 | 94.1 | nova | 门泊 / 门钹 / 们 |  |
| full | sentence_regression | sr-01 | 今天天气很好 | ✓ | 1 | 763.3 | rime | 今天天气很好 / 今天天气 / 今天 |  |
| full | sentence_regression | sr-02 | 我们一起去公园玩 | ✓ | 1 | 688.6 | rime | 我们一起去公园玩 / 我们一起去公园王 / 我们一起去公愿望 |  |
| full | sentence_regression | sr-03 | 明天我们一起吃饭 | ✓ | 1 | 714.9 | rime | 明天我们一起吃饭 / 民田我们一起吃饭 / 明天我们 |  |
| full | sentence_regression | sr-04 | 这是一个很好的机会 | ✓ | 1 | 1365.8 | rime | 这是一个很好的机会 / 这是一个很好的集会 / 这使一个很好的机会 |  |
| full | sentence_regression | sr-05 | 我想去北京旅游 | ✓ | 1 | 722.5 | rime | 我想去北京旅游 / 我向去北京旅游 / 我像去北京旅游 |  |
| full | sentence_regression | sr-06 | 现在去上班 | ✓ | 1 | 729.3 | rime | 现在去上班 / 先在去上班 / 现在去上榜 |  |
| full | sentence_regression | sr-07 | 想个方案 | ✓ | 1 | 439.5 | nova | 想个方案 / 像个方案 / 想各方案 |  |
| full | sentence_regression | sr-08 | 像个方案 | ✓ | 1 | 388.6 | rime | 像个方案 / 想个方案 / 相各方案 |  |
| full | tech | tech-01 | 进度 | ✓ | 1 | 172.7 | msime | 进度 / 精度 / 禁毒 |  |
| full | tech | tech-02 | 测试 | ✓ | 1 | 185.7 | rime | 测试 / 侧视 / 策士 |  |
| full | tech | tech-03 | 备份 | ✓ | 1 | 176.2 | msime | 备份 / 被分 / 辈分 |  |
| full | tech | tech-04 | 日志 | ✓ | 1 | 80.9 | rime | 日志 / 日至 / 日值 |  |
| full | tech | tech-05 | 性能 | ✓ | 1 | 166.9 | rime | 性能 / 行 / 性 |  |
| full | tech | tech-06 | 连接 | ✓ | 1 | 175.7 | rime | 连接 / 链接 / 连结 |  |
| full | tech | tech-07 | 错误 | ✓ | 1 | 110.1 | rime | 错误 / 错 / 措 |  |
| full | tech | tech-08 | 会议 | ✓ | 1 | 125.0 | nova | 会议 / 回忆 / 会以 |  |
| full | tech | tech-09 | 发送 | ✓ | 1 | 100.8 | rime | 发送 / 发 / 法 |  |
| full | tech | tech-10 | 讨论 | ✓ | 1 | 111.9 | rime | 讨论 / 套 / 逃 |  |
| full | tech | tech-11 | 稳定 | ✓ | 1 | 149.9 | msime | 稳定 / 文定 / 问鼎 |  |
| full | tech | tech-12 | 更新 | ✓ | 1 | 149.2 | rime | 更新 / 更行 / 耿姓 |  |
| full | tech | tech-13 | 尽快 | ✓ | 1 | 191.7 | rime | 尽快 / 金块 / 金库 |  |
| full | tech | tech-14 | 返回 | ✓ | 1 | 102.3 | rime | 返回 / 反悔 / 犯讳 |  |
| full | tech | tech-15 | 数据 | ✓ | 1 | 206.1 | rime | 数据 / 书局 / 数句 |  |
| full | tech | tech-16 | 优化 | ✓ | 1 | 148.3 | msime | 优化 / 有花 / 油画 |  |
| full | tech | tech-17 | 保存 | ✓ | 1 | 114.8 | rime | 保存 / 包村 / 8 |  |
| full | tech | tech-18 | 影响 | ✓ | 1 | 261.0 | msime | 影响 / 应向 / 影像 |  |
| full | v2_dev | v2-003 | 比邻 | ✓ | 1 | 137.4 | rime | 比邻 / 比零 / 贲临 |  |
| full | v2_dev | v2-006 | 归来 | ✓ | 1 | 122.8 | rime | 归来 / 鬼 / 贵 |  |
| full | v2_dev | v2-007 | 落日 | ✓ | 1 | 128.5 | rime | 落日 / 落 / 罗 |  |
| full | v2_dev | v2-010 | 一色 | ✓ | 1 | 141.0 | rime | 一色 / 异色 / 一 |  |
| full | v2_dev | v2-014 | 公园 | ✓ | 1 | 159.5 | rime | 公园 / 公元 / 贡院 |  |
| full | v2_dev | v2-016 | 跑步 | ✓ | 1 | 98.8 | rime | 跑步 / 跑不 / 跑 |  |
| full | v2_dev | v2-024 | 安全 | ✓ | 1 | 112.8 | rime | 安全 / 俺去 / 暗渠 |  |
| full | v2_dev | v2-029 | 起来 | ✓ | 1 | 124.5 | rime | 起来 / 气来 / 骑来 |  |
| full | v2_dev | v2-031 | 逛街 | ✓ | 1 | 179.1 | rime | 逛街 / 光洁 / 光解 |  |
| full | v2_dev | v2-032 | 很好 | ✓ | 1 | 110.8 | rime | 很好 / 很 / 狠 |  |
| full | v2_dev | v2-035 | 作业 | ✓ | 1 | 123.2 | rime | 作业 / 昨夜 / 坐夜 |  |
| full | v2_dev | v2-038 | 旅游 | ✓ | 1 | 115.0 | rime | 旅游 / 驴友 / 滤油 |  |
| full | v2_dev | v2-041 | 晚 | ✓ | 1 | 47.0 | nova | 晚 / 完 / 玩 |  |
| full | v2_dev | v2-043 | 起来 | ✓ | 1 | 135.2 | rime | 起来 / 齐来 / 气来 |  |
| full | v2_dev | v2-052 | 性能 | ✓ | 1 | 178.5 | rime | 性能 / 行 / 性 |  |
| full | v2_dev | v2-057 | 讨论 | ✓ | 1 | 109.1 | rime | 讨论 / 套 / 逃 |  |
| full | v2_dev | v2-061 | 信息 | ✓ | 1 | 139.9 | rime | 信息 / 心系 / 欣喜 |  |
| full | v2_dev | v2-062 | 数据 | ✓ | 1 | 206.1 | rime | 数据 / 书局 / 数句 |  |
| full | v2_dev | v2-063 | 性能 | ✓ | 1 | 185.1 | rime | 性能 / 行 / 性 |  |
| full | v2_dev | v2-064 | 保存 | ✓ | 1 | 125.4 | msime | 保存 / 包村 / 8 |  |
| full | v2_dev | v2-067 | 测试 | ✓ | 1 | 178.5 | rime | 测试 / 侧视 / 策士 |  |
| full | v2_dev | v2-068 | 请求 | ✓ | 1 | 150.1 | rime | 请求 / 清秋 / 青丘 |  |
| full | v2_dev | v2-075 | 一下 | ✓ | 1 | 172.6 | rime | 一下 / 以下 / 一吓 |  |
| full | v2_dev | v2-085 | 准备 | ✓ | 1 | 270.7 | rime | 准备 / 准 / 谆 |  |
| full | v2_dev | v2-086 | 忙 | ✓ | 1 | 68.8 | rime | 忙 / 芒 / 茫 |  |
| full | v2_dev | v2-087 | 走 | ✓ | 1 | 106.7 | rime | 走 / 奏 / 揍 |  |
| full | v2_dev | v2-089 | 去 | ✓ | 1 | 43.8 | rime | 去 / 取 / 区 |  |
| full | v2_dev | v2-090 | 难 | ✓ | 1 | 39.9 | rime | 难 / 男 / 南 |  |
| full | v2_dev | v2-096 | 学习 | ✓ | 1 | 142.8 | rime | 学习 / 学系 / 血洗 |  |
| full | v2_dev | v2-097 | 生活 | ✓ | 1 | 264.2 | rime | 生活 / 生火 / 圣火 |  |
| full | v2_dev | v2-099 | 电脑 | ✓ | 1 | 167.4 | rime | 电脑 / 点那 / 狄安娜 |  |
| full | v2_dev | v2-105 | 中国 | ✓ | 1 | 266.7 | rime | 中国 / 种过 / 中过 |  |
| full | v2_dev | v2-109 | 好 | ✓ | 1 | 48.9 | rime | 好 / 毫 / 豪 |  |
| full | v2_dev | v2-116 | 饭 | ✓ | 1 | 48.5 | rime | 饭 / 翻 / 烦 |  |
| full | v2_dev | v2-117 | 甜 | ✓ | 1 | 73.1 | nova | 甜 / 天 / 田 |  |
| full | v2_dev | v2-119 | 点 | ✓ | 1 | 65.4 | rime | 点 / · / 电 |  |
| full | v2_test | v2-001 | 故乡 | ✓ | 1 | 162.8 | rime | 故乡 / 古巷 / 古香 |  |
| full | v2_test | v2-002 | 啼鸟 | ✓ | 1 | 121.3 | nova | 啼鸟 / 提鸟 / 替你 |  |
| full | v2_test | v2-004 | 汗青 | ✓ | 1 | 195.9 | nova | 汗青 / 寒青 / 旱情 |  |
| full | v2_test | v2-005 | 婵娟 | ✓ | 1 | 235.1 | rime | 婵娟 / 产 / 颤 |  |
| full | v2_test | v2-008 | 荷花 | ✓ | 1 | 122.0 | rime | 荷花 / 呵护 / 合乎 |  |
| full | v2_test | v2-009 | 众山 | ✓ | 1 | 368.0 | nova | 众山 / 中山 / 中 |  |
| full | v2_test | v2-011 | 人物 | ✓ | 1 | 93.2 | rime | 人物 / 人无 / 任务 |  |
| full | v2_test | v2-012 | 一人 | ✓ | 1 | 152.0 | rime | 一人 / 以人 / 一任 |  |
| full | v2_test | v2-013 | 豆浆 | ✓ | 1 | 176.0 | nova | 豆浆 / 豆酱 / 都讲 |  |
| full | v2_test | v2-015 | 雨伞 | ✓ | 1 | 150.3 | rime | 雨伞 / 与 / 于 |  |
| full | v2_test | v2-017 | 晚饭 | ✓ | 1 | 143.3 | rime | 晚饭 / 碗饭 / 完 |  |
| full | v2_test | v2-018 | 邮件 | ✓ | 1 | 182.8 | msime | 邮件 / 有件 / 右键 |  |
| full | v2_test | v2-019 | 会议 | ✓ | 1 | 121.6 | rime | 会议 / 回忆 / 会以 |  |
| full | v2_test | v2-020 | 关好 | ✓ | 1 | 157.9 | rime | 关好 / 管好 / 灌好 |  |
| full | v2_test | v2-021 | 新鲜 | ✓ | 1 | 196.0 | msime | 新鲜 / 新西安 / 新线 |  |
| full | v2_test | v2-022 | 好听 | ✓ | 1 | 132.8 | rime | 好听 / O口O! / 好 |  |
| full | v2_test | v2-023 | 休息 | ✓ | 1 | 118.7 | rime | 休息 / 修习 / 修 |  |
| full | v2_test | v2-025 | 一下 | ✓ | 1 | 170.6 | rime | 一下 / 以下 / 一吓 |  |
| full | v2_test | v2-026 | 贵 | ✓ | 1 | 60.0 | nova | 贵 / 鬼 / 规 |  |
| full | v2_test | v2-027 | 门口 | ✓ | 1 | 104.3 | rime | 门口 / 门扣 / 们 |  |
| full | v2_test | v2-028 | 药 | ✓ | 1 | 70.0 | rime | 药 / 要 / 腰 |  |
| full | v2_test | v2-030 | 快递 | ✓ | 1 | 108.1 | rime | 快递 / 酷爱 / 苦艾 |  |
| full | v2_test | v2-033 | 衣服 | ✓ | 1 | 139.9 | msime | 衣服 / 一副 / 一付 |  |
| full | v2_test | v2-034 | 降温 | ✓ | 1 | 255.6 | rime | 降温 / 姜文 / 激昂 |  |
| full | v2_test | v2-036 | 上班 | ✓ | 1 | 252.5 | msime | 上班 / 上半 / 上板 |  |
| full | v2_test | v2-037 | 花草 | ✓ | 1 | 128.6 | rime | 花草 / 滑草 / 滑槽 |  |
| full | v2_test | v2-039 | 咸 | ✓ | 1 | 84.8 | nova | 咸 / 显 / 现 |  |
| full | v2_test | v2-040 | 灯 | ✓ | 1 | 63.2 | nova | 灯 / 等 / 登 |  |
| full | v2_test | v2-042 | 完了 | ✓ | 1 | 117.7 | rime | 完了 / 晚了 / 玩了 |  |
| full | v2_test | v2-044 | 舒服 | ✓ | 1 | 241.0 | msime | 舒服 / 熟妇 / 束缚 |  |
| full | v2_test | v2-045 | 银行 | ✓ | 1 | 237.1 | msime | 银行 / 英航 / 引航 |  |
| full | v2_test | v2-046 | 见面 | ✓ | 1 | 224.1 | rime | 见面 / 减免 / 键面 |  |
| full | v2_test | v2-047 | 不错 | ✓ | 1 | 106.7 | rime | 不错 / 不粗 / 不 |  |
| full | v2_test | v2-048 | 进度 | ✓ | 1 | 158.0 | msime | 进度 / 精度 / 经度 |  |
| full | v2_test | v2-049 | 数据 | ✓ | 1 | 211.1 | rime | 数据 / 数句 / 书局 |  |
| full | v2_test | v2-050 | 结果 | ✓ | 1 | 204.4 | rime | 结果 / 接过 / 结过 |  |
| full | v2_test | v2-051 | 日志 | ✓ | 1 | 81.4 | msime | 日志 / 日至 / 日值 |  |
| full | v2_test | v2-053 | 异常 | ✓ | 1 | 250.9 | nova | 异常 / 一场 / 一长 |  |
| full | v2_test | v2-054 | 正确 | ✓ | 1 | 265.0 | rime | 正确 / 正缺 / 争取 |  |
| full | v2_test | v2-055 | 三点 | ✓ | 1 | 157.3 | rime | 三点 / 散点 / 三地 |  |
| full | v2_test | v2-056 | 发送 | ✓ | 1 | 104.4 | rime | 发送 / 发 / 法 |  |
| full | v2_test | v2-058 | 问题 | ✗ | 2 | 140.2 | rime | 文体 / 问题 / 文替 |  |
| full | v2_test | v2-059 | 版本 | ✓ | 1 | 166.5 | rime | 版本 / 半本 / 坂本 |  |
| full | v2_test | v2-060 | 回复 | ✗ | 2 | 126.5 | rime | 恢复 / 回复 / 回覆 |  |
| full | v2_test | v2-065 | 体验 | ✓ | 1 | 154.7 | rime | 体验 / 提 / 题 |  |
| full | v2_test | v2-066 | 功能 | ✓ | 1 | 213.5 | rime | 功能 / 供能 / 公 |  |
| full | v2_test | v2-069 | 服务器 | ✓ | 1 | 150.3 | rime | 服务器 / 服务期 / 副武器 |  |
| full | v2_test | v2-070 | 网盘 | ✓ | 1 | 165.1 | rime | 网盘 / 王泮 / 王 |  |
| full | v2_test | v2-071 | 结构 | ✓ | 1 | 199.6 | rime | 结构 / 解构 / 结垢 |  |
| full | v2_test | v2-072 | 风险 | ✓ | 1 | 199.1 | rime | 风险 / 缝线 / 奉献 |  |
| full | v2_test | v2-073 | 不错 | ✓ | 1 | 116.1 | rime | 不错 / 不粗 / 不 |  |
| full | v2_test | v2-074 | 道理 | ✓ | 1 | 128.3 | rime | 道理 / 倒立 / 岛里 |  |
| full | v2_test | v2-076 | 吃饭 | ✓ | 1 | 208.0 | rime | 吃饭 / 吃 / 持 |  |
| full | v2_test | v2-077 | 一遍 | ✓ | 1 | 215.4 | nova | 一遍 / 一边 / 一变 |  |
| full | v2_test | v2-078 | 简单 | ✓ | 1 | 224.6 | rime | 简单 / 煎蛋 / 减淡 |  |
| full | v2_test | v2-079 | 意思 | ✓ | 1 | 154.6 | msime | 意思 / 一丝 / 疑似 |  |
| full | v2_test | v2-080 | 想法 | ✓ | 1 | 190.0 | msime | 想法 / 相法 / 想 |  |
| full | v2_test | v2-081 | 回来 | ✓ | 1 | 124.0 | msime | 回来 / 会来 / 惠来 |  |
| full | v2_test | v2-082 | 你 | ✓ | 1 | 35.6 | rime | 你 / 尼 / 泥 |  |
| full | v2_test | v2-083 | 定了 | ✓ | 1 | 127.4 | rime | 定了 / 订了 / 顶了 |  |
| full | v2_test | v2-084 | 说 | ✓ | 1 | 136.6 | rime | 说 / 烁 / 朔 |  |
| full | v2_test | v2-088 | 办 | ✓ | 1 | 55.9 | rime | 办 / 半 / 搬 |  |
| full | v2_test | v2-091 | 热情 | ✓ | 1 | 76.3 | rime | 热情 / 热 / 惹 |  |
| full | v2_test | v2-092 | 帮助 | ✓ | 1 | 225.7 | rime | 帮助 / 帮主 / 绑住 |  |
| full | v2_test | v2-093 | 你好 | ✓ | 1 | 124.8 | rime | 你好 / 拟好 / 你 |  |
| full | v2_test | v2-094 | 谢谢 | ✓ | 1 | 201.1 | rime | 谢谢 / 写写 / 斜斜 |  |
| full | v2_test | v2-095 | 工作 | ✓ | 1 | 168.1 | rime | 工作 / 供作 / 共作 |  |
| full | v2_test | v2-098 | 朋友 | ✓ | 1 | 186.3 | rime | 朋友 / 碰 / 朋 |  |
| full | v2_test | v2-100 | 手机 | ✓ | 1 | 242.4 | rime | 手机 / 收集 / 手记 |  |
| full | v2_test | v2-101 | 城市 | ✓ | 1 | 314.9 | rime | 城市 / 诚实 / 程式 |  |
| full | v2_test | v2-102 | 世界 | ✓ | 1 | 255.0 | rime | 世界 / 时节 / 师姐 |  |
| full | v2_test | v2-103 | 天气 | ✓ | 1 | 179.7 | rime | 天气 / 天启 / 天齐 |  |
| full | v2_test | v2-104 | 时间 | ✓ | 1 | 308.6 | rime | 时间 / 事件 / 实践 |  |
| full | v2_test | v2-106 | 今天 | ✓ | 1 | 261.3 | rime | 今天 / 惊天 / 金田 |  |
| full | v2_test | v2-107 | 明天 | ✓ | 1 | 217.9 | rime | 明天 / 民田 / 命题 |  |
| full | v2_test | v2-108 | 快 | ✓ | 1 | 63.7 | msime | 快 / 会 / 㧟 |  |
| full | v2_test | v2-110 | 贵 | ✓ | 1 | 68.1 | nova | 贵 / 规 / 诡 |  |
| full | v2_test | v2-111 | 雨 | ✓ | 1 | 74.9 | nova | 雨 / 语 / 于 |  |
| full | v2_test | v2-112 | 静 | ✓ | 1 | 96.3 | nova | 静 / 警 / 惊 |  |
| full | v2_test | v2-113 | 单 | ✓ | 1 | 52.4 | rime | 单 / 但 / 淡 |  |
| full | v2_test | v2-114 | 上 | ✓ | 1 | 138.9 | rime | 上 / 伤 / 商 |  |
| full | v2_test | v2-115 | 京 | ✓ | 1 | 85.7 | rime | 京 / 经 / 竟 |  |
| full | v2_test | v2-118 | 凉 | ✓ | 1 | 96.1 | nova | 凉 / 亮 / 良 |  |

## 口径

- Top-1：最终候选第 1 位与 target 完全相等。
- MRR：target 在完整候选列表中的首个名次取倒数；未命中为 0。
- 延迟：目标拼音逐键 process_key + get_context/free_context 的墙钟时间；不含 session 创建和上文提交。
- 每个 case 新建并销毁一个 Rime session；每个变体独立临时 profile 和独立 worker 进程。
- `source_effective`：非 nova 变体直接取 `prediction/source`；nova 变体因 prediction_filter 关闭，按 `nova_lm_ready` 与 `prediction/pre_native_top` 是否被最终首候选改写显式映射为 nova/rime/unavailable。生产 nova_weight 为 guard_only，不写 `nova_weight/rewritten`；原始属性在 JSON 中保留。
- 错误 case 不计入 Top-1/MRR/延迟分母；JSON 同时给出 n/ok/errors。

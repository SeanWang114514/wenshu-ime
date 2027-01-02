# 水杉神经预测 + Nova GPT-2 留出集回放

- 生成时间：2027-01-01T10:12:20.505163+00:00
- rime.dll：`D:\wenshu-native-topn\src\librime\dist\lib\rime.dll`
- rime.dll SHA-256：`f44126234685034ceee34cd6b4c6e13b3f3c79d5290540af5d6c6eb24694462e`
- profile 来源：`C:\Users\USER\AppData\Roaming\Wenshu`（只读复制到临时目录）
- warmup sessions：0
- 说明：每个 case 新 session；每个 variant 独立临时 profile/worker；临时 profile 叠加仓库当前 Lua，不修改生产 Lua。

## 总体结果

| 变体 | N | OK | Top-1 | MRR | Hit@N | 平均 ms | 中位 ms | P95 ms | 来源分布 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---|
| full | 20 | 20 | 95.0% | 0.967 | 100.0% | 348.2 | 319.6 | 820.0 | msime=1, nova=4, rime=15 |

## 分数据集

| 变体 | 数据集 | N | OK | Top-1 | MRR | 平均 ms | P95 ms | 来源分布 |
|---|---|---:|---:|---:|---:|---:|---:|---|
| full | fusion_diagnostics | 12 | 12 | 91.7% | 0.944 | 334.2 | 852.8 | msime=1, nova=3, rime=8 |
| full | fusion_holdout | 8 | 8 | 100.0% | 1.000 | 369.3 | 733.7 | nova=1, rime=7 |

## 逐 case 结果

| 变体 | 数据集 | case | 目标 | Top-1 | rank | ms | source | top-3 | 错误 |
|---|---|---|---|---|---:|---:|---|---|---|
| full | fusion_diagnostics | report-whole | 终止和发送 | ✗ | 3 | 852.8 | rime | 种植和发送 / 中止合法送 / 终止和发送 |  |
| full | fusion_diagnostics | report-committed | 问题 | ✓ | 1 | 136.1 | rime | 问题 / 文体 / 文题 |  |
| full | fusion_diagnostics | report-selected | 问题 | ✓ | 1 | 141.7 | rime | 问题 / 文体 / 温体 |  |
| full | fusion_diagnostics | report-whole-context | 终止和发送 | ✓ | 1 | 820.0 | nova | 终止和发送 / 重置和发送 / 中止和发送 |  |
| full | fusion_diagnostics | wenti-bare | 问题 | ✓ | 1 | 153.3 | rime | 问题 / 文体 / 温体 |  |
| full | fusion_diagnostics | wenti-literature | 文体 | ✓ | 1 | 132.5 | rime | 文体 / 问题 / 温体 |  |
| full | fusion_diagnostics | zhongzhi-farming | 种植 | ✓ | 1 | 331.7 | nova | 种植 / 终止 / 种智 |  |
| full | fusion_diagnostics | zhongzhi-stop | 终止 | ✓ | 1 | 317.3 | nova | 终止 / 中止 / 种植 |  |
| full | fusion_diagnostics | faxian-issue | 问题 | ✓ | 1 | 144.7 | rime | 问题 / 文体 / 文题 |  |
| full | fusion_diagnostics | discuss-issue | 问题 | ✓ | 1 | 111.6 | msime | 问题 / 文体 / 文题 |  |
| full | fusion_diagnostics | whole-plain | 取消和发送 | ✓ | 1 | 440.5 | rime | 取消和发送 / 取消合法送 / 取消和发讼 |  |
| full | fusion_diagnostics | whole-alternative | 保存和发送 | ✓ | 1 | 428.3 | rime | 保存和发送 / 保存盒发送 / 保存合法送 |  |
| full | fusion_holdout | holdout-similar | 问题 | ✓ | 1 | 134.1 | rime | 问题 / 文体 / 文题 |  |
| full | fusion_holdout | holdout-solve | 问题 | ✓ | 1 | 111.8 | rime | 问题 / 文体 / 温体 |  |
| full | fusion_holdout | holdout-writing | 文体 | ✓ | 1 | 134.6 | rime | 文体 / 问题 / 文题 |  |
| full | fusion_holdout | holdout-farming | 种植 | ✓ | 1 | 321.8 | nova | 种植 / 种芝 / 种智 |  |
| full | fusion_holdout | holdout-send | 删除和发送 | ✓ | 1 | 733.7 | rime | 删除和发送 / 删除合法送 / 删除合法耸 |  |
| full | fusion_holdout | holdout-audit | 审核和提交 | ✓ | 1 | 726.1 | rime | 审核和提交 / 审核核提交 / 审核和踢脚 |  |
| full | fusion_holdout | holdout-send-context | 保存和发送 | ✓ | 1 | 379.3 | rime | 保存和发送 / 保存和发宋 / 保存合法送 |  |
| full | fusion_holdout | holdout-confirm | 确认和提交 | ✓ | 1 | 412.7 | rime | 确认和提交 / 确认和体教 / 缺任何提交 |  |

## 口径

- Top-1：最终候选第 1 位与 target 完全相等。
- MRR：target 在完整候选列表中的首个名次取倒数；未命中为 0。
- 延迟：目标拼音逐键 process_key + get_context/free_context 的墙钟时间；不含 session 创建和上文提交。
- 每个 case 新建并销毁一个 Rime session；每个变体独立临时 profile 和独立 worker 进程。
- `source_effective`：非 nova 变体直接取 `prediction/source`；nova 变体因 prediction_filter 关闭，按 `nova_lm_ready` 与 `prediction/pre_native_top` 是否被最终首候选改写显式映射为 nova/rime/unavailable。生产 nova_weight 为 guard_only，不写 `nova_weight/rewritten`；原始属性在 JSON 中保留。
- 错误 case 不计入 Top-1/MRR/延迟分母；JSON 同时给出 n/ok/errors。

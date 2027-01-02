# 水杉神经预测 + Nova GPT-2 留出集回放

- 生成时间：2026-12-31T15:39:36.202054+00:00
- rime.dll：`C:\Program Files\Wenshu\rime.dll`
- rime.dll SHA-256：`980605d9e5676ba7e3dc199d0b50e6aabc8093e0f061026804224f0bdea9828b`
- profile 来源：`C:\Users\USER\AppData\Roaming\Wenshu`（只读复制到临时目录）
- warmup sessions：0
- 说明：每个 case 新 session；每个 variant 独立临时 profile/worker；临时 profile 叠加仓库当前 Lua，不修改生产 Lua。

## 总体结果

| 变体 | N | OK | Top-1 | MRR | Hit@N | 平均 ms | 中位 ms | P95 ms | 来源分布 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---|
| baseline-off | 19 | 18 | 77.8% | 0.858 | 100.0% | 72.5 | 53.4 | 228.7 | off=18 |
| nova | 19 | 16 | 81.2% | 0.887 | 100.0% | 58.5 | 56.6 | 104.7 | nova=2, rime=14 |
| full | 19 | 18 | 83.3% | 0.903 | 100.0% | 64.3 | 62.1 | 122.1 | nova=2, rime=16 |

## 分数据集

| 变体 | 数据集 | N | OK | Top-1 | MRR | 平均 ms | P95 ms | 来源分布 |
|---|---|---:|---:|---:|---:|---:|---:|---|
| baseline-off | context_contrasts | 19 | 18 | 77.8% | 0.858 | 72.5 | 228.7 | off=18 |
| nova | context_contrasts | 19 | 16 | 81.2% | 0.887 | 58.5 | 104.7 | nova=2, rime=14 |
| full | context_contrasts | 19 | 18 | 83.3% | 0.903 | 64.3 | 122.1 | nova=2, rime=16 |

## 逐 case 结果

| 变体 | 数据集 | case | 目标 | Top-1 | rank | ms | source | top-3 | 错误 |
|---|---|---|---|---|---:|---:|---|---|---|
| baseline-off | context_contrasts | ctx-dian-01 | 点 | ✓ | 1 | 38.5 | off | 点 / · / 丶 |  |
| baseline-off | context_contrasts | ctx-dian-02 | 点 | ✓ | 1 | 29.8 | off | 点 / · / 丶 |  |
| baseline-off | context_contrasts | ctx-dian-03 | 点 | ✓ | 1 | 30.8 | off | 点 / · / 丶 |  |
| baseline-off | context_contrasts | ctx-dian-04 | 点 | ✓ | 1 | 29.4 | off | 点 / · / 丶 |  |
| baseline-off | context_contrasts | ctx-dian-05 | 电 | ✓ | 1 | 29.4 | off | 电 / 点 / · |  |
| baseline-off | context_contrasts | ctx-dian-06 | 电 | ✗ | 4 | 28.7 | off | 点 / · / 丶 |  |
| baseline-off | context_contrasts | ctx-dian-07 | 点 | ✓ | 1 | 91.7 | off | 点 / · / 丶 |  |
| baseline-off | context_contrasts | ctx-dian-08 | 店 | ✗ | 5 | 75.7 | off | 点 / · / 丶 |  |
| baseline-off | context_contrasts | ctx-de-01 | 得 | ✗ | 2 | 57.3 | off | 的 / 得 / 地 |  |
| baseline-off | context_contrasts | ctx-de-02 | 地 | ✗ | 2 | 41.5 | off | 的 / 地 / 得 |  |
| baseline-off | context_contrasts | ctx-de-03 | 的 | ✓ | 1 | 83.4 | off | 的 / 地 / 得 |  |
| baseline-off | context_contrasts | ctx-ge-01 | 个 | ✓ | 1 | 49.6 | off | 个 / 哥 / 各 |  |
| baseline-off | context_contrasts | ctx-ge-02 | 歌 | ✓ | 1 | 43.9 | off | 歌 / 个 / 哥 |  |
| baseline-off | context_contrasts | ctx-ji-01 | 机 | ✓ | 1 | 112.2 | off | 机 / 级 / 集 |  |
| baseline-off | context_contrasts | ctx-ji-02 | 级 | ✓ | 1 | 88.0 | off | 级 / 技 / 基 |  |
| baseline-off | context_contrasts | ctx-hui-01 | 会 | ✓ | 1 | 68.5 | off | 会 / 回 / 挥 |  |
| baseline-off | context_contrasts | ctx-hui-02 | 回 | ✗ | — | — |  |  | RuntimeError: context commit failed: context text not in candidates: '返' (top=['翻', '反', '饭', '烦', '凡', '犯']) |
| baseline-off | context_contrasts | ctx-shi-01 | 实 | ✓ | 1 | 178.7 | off | 实 / 史 / 是 |  |
| baseline-off | context_contrasts | ctx-shi-02 | 师 | ✓ | 1 | 228.7 | off | 师 / 式 / 是 |  |
| nova | context_contrasts | ctx-dian-01 | 点 | ✓ | 1 | 56.5 | rime | 点 / · / 丶 |  |
| nova | context_contrasts | ctx-dian-02 | 点 | ✓ | 1 | 62.0 | rime | 点 / · / 丶 |  |
| nova | context_contrasts | ctx-dian-03 | 点 | ✗ | — | — |  |  | RuntimeError: context commit failed: context text not in candidates: '差' (top=['茶', '查', '察', '茶', '插', '诧']) |
| nova | context_contrasts | ctx-dian-04 | 点 | ✓ | 1 | 58.4 | rime | 点 / · / 丶 |  |
| nova | context_contrasts | ctx-dian-05 | 电 | ✓ | 1 | 60.7 | rime | 电 / 点 / · |  |
| nova | context_contrasts | ctx-dian-06 | 电 | ✓ | 1 | 56.8 | nova | 电 / · / 丶 |  |
| nova | context_contrasts | ctx-dian-07 | 点 | ✓ | 1 | 58.5 | rime | 点 / · / 丶 |  |
| nova | context_contrasts | ctx-dian-08 | 店 | ✗ | 5 | 60.9 | nova | 电 / · / 丶 |  |
| nova | context_contrasts | ctx-de-01 | 得 | ✗ | 2 | 47.0 | rime | 的 / 得 / 地 |  |
| nova | context_contrasts | ctx-de-02 | 地 | ✗ | 2 | 37.9 | rime | 的 / 地 / 得 |  |
| nova | context_contrasts | ctx-de-03 | 的 | ✓ | 1 | 44.2 | rime | 的 / 地 / 得 |  |
| nova | context_contrasts | ctx-ge-01 | 个 | ✓ | 1 | 50.9 | rime | 个 / 哥 / 各 |  |
| nova | context_contrasts | ctx-ge-02 | 歌 | ✓ | 1 | 37.4 | rime | 歌 / 个 / 哥 |  |
| nova | context_contrasts | ctx-ji-01 | 机 | ✗ | — | — |  |  | RuntimeError: context commit failed: context text not in candidates: '飞' (top=['非', '非', '费', '菲', '废', '妃']) |
| nova | context_contrasts | ctx-ji-02 | 级 | ✓ | 1 | 49.3 | rime | 级 / 技 / 基 |  |
| nova | context_contrasts | ctx-hui-01 | 会 | ✓ | 1 | 48.7 | rime | 会 / 回 / 挥 |  |
| nova | context_contrasts | ctx-hui-02 | 回 | ✗ | — | — |  |  | RuntimeError: context commit failed: context text not in candidates: '返' (top=['反', '反', '饭', '烦', '凡', '犯']) |
| nova | context_contrasts | ctx-shi-01 | 实 | ✓ | 1 | 102.5 | rime | 实 / 史 / 是 |  |
| nova | context_contrasts | ctx-shi-02 | 师 | ✓ | 1 | 104.7 | rime | 师 / 式 / 是 |  |
| full | context_contrasts | ctx-dian-01 | 点 | ✓ | 1 | 72.9 | rime | 点 / · / 电 |  |
| full | context_contrasts | ctx-dian-02 | 点 | ✓ | 1 | 74.0 | rime | 点 / · / 电 |  |
| full | context_contrasts | ctx-dian-03 | 点 | ✓ | 1 | 66.9 | rime | 点 / · / 电 |  |
| full | context_contrasts | ctx-dian-04 | 点 | ✓ | 1 | 61.8 | rime | 点 / · / 店 |  |
| full | context_contrasts | ctx-dian-05 | 电 | ✓ | 1 | 62.5 | rime | 电 / 点 / · |  |
| full | context_contrasts | ctx-dian-06 | 电 | ✓ | 1 | 66.2 | nova | 电 / 点 / · |  |
| full | context_contrasts | ctx-dian-07 | 点 | ✓ | 1 | 66.0 | rime | 点 / · / 电 |  |
| full | context_contrasts | ctx-dian-08 | 店 | ✗ | 4 | 64.5 | nova | 电 / 点 / · |  |
| full | context_contrasts | ctx-de-01 | 得 | ✗ | 2 | 37.9 | rime | 的 / 得 / 地 |  |
| full | context_contrasts | ctx-de-02 | 地 | ✗ | 2 | 36.5 | rime | 的 / 地 / 得 |  |
| full | context_contrasts | ctx-de-03 | 的 | ✓ | 1 | 36.8 | rime | 的 / 得 / 地 |  |
| full | context_contrasts | ctx-ge-01 | 个 | ✓ | 1 | 49.6 | rime | 个 / 哥 / 格 |  |
| full | context_contrasts | ctx-ge-02 | 歌 | ✓ | 1 | 58.2 | rime | 歌 / 个 / 哥 |  |
| full | context_contrasts | ctx-ji-01 | 机 | ✓ | 1 | 58.7 | rime | 机 / 几 / 集 |  |
| full | context_contrasts | ctx-ji-02 | 级 | ✓ | 1 | 54.9 | rime | 级 / 技 / 几 |  |
| full | context_contrasts | ctx-hui-01 | 会 | ✓ | 1 | 54.9 | rime | 会 / 回 / 挥 |  |
| full | context_contrasts | ctx-hui-02 | 回 | ✗ | — | — |  |  | RuntimeError: context commit failed: context text not in candidates: '返' (top=['反', '翻', '饭', '烦', '范', '犯']) |
| full | context_contrasts | ctx-shi-01 | 实 | ✓ | 1 | 122.1 | rime | 实 / 是 / 事 |  |
| full | context_contrasts | ctx-shi-02 | 师 | ✓ | 1 | 113.7 | rime | 师 / 是 / 实 |  |

## 口径

- Top-1：最终候选第 1 位与 target 完全相等。
- MRR：target 在完整候选列表中的首个名次取倒数；未命中为 0。
- 延迟：目标拼音逐键 process_key + get_context/free_context 的墙钟时间；不含 session 创建和上文提交。
- 每个 case 新建并销毁一个 Rime session；每个变体独立临时 profile 和独立 worker 进程。
- `source_effective`：非 nova 变体直接取 `prediction/source`；nova 变体因 prediction_filter 关闭，按 `nova_lm_ready` 与 `prediction/pre_native_top` 是否被最终首候选改写显式映射为 nova/rime/unavailable。生产 nova_weight 为 guard_only，不写 `nova_weight/rewritten`；原始属性在 JSON 中保留。
- 错误 case 不计入 Top-1/MRR/延迟分母；JSON 同时给出 n/ok/errors。

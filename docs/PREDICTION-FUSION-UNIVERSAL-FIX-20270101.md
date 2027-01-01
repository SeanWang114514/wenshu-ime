# 候选融合通用修复：整句组合补全与上下文增益纠偏（2027-01-01）

状态：已在源码与隔离临时 profile 中实测通过；未部署到本机生产输入法、未改生产 Lua/方案/词库/注册表、未打安装包。本轮按用户确认完成「先通用修复、通过回归测试，再提交并推送 GitHub」。

## 结论

- 修复两个通用机制，不含任何针对「终止/发送/问题/文体」的关键词置顶或黑名单：
  1. `prediction_filter.lua` 在整句候选缺失时，从**精确同音、同起点、同音节边界的前缀候选**补出有界整句组合（最多 4 条、总模型池 12、保留半串候选与已拦截文本）。
  2. 模型融合后，若模型首选与融合赢家不同、模型分差足够大且同长度，则额外用**空上下文**重打分，只有该候选相对空上下文有正增益且比当前赢家获益更多时，才允许把模型首选移到首位。
- 诊断集（12 条，用户截图相关 + 负对照）修前 10/12、修后 11/12；唯一未居首的是 `zhongzhihefasong` **无上文**，目标「终止和发送」由修前**完全缺失**变为**第 2 位**，加上「请」上下文后第 1 位。
- 独立小留出集 8/8 不变；既有 127 例 `full` 从 122/127（96.1%）到 124/127（97.6%），无回退；分段选词 19/19 不变；`test_prediction_filter.py` 原有 32 组 + 新增 5 组全部通过。
- 本机 `%APPDATA%\Wenshu\nova_lm\gpt2.gguf` 当前**缺失**，因此本轮 GPT-2 相关回放把仓库内本地副本复制到隔离临时 profile 后执行；未下载模型。当前生产 profile 下 GPT-2 实际不可加载，部署前需恢复模型。

## 证据与数据

所有真实引擎回放均在 ASCII 临时目录、隔离 `APPDATA/LOCALAPPDATA`、关闭 `nova_lm/learn`、`nova_lm/user_freq`、`translator/enable_user_dict` 下运行；每例新建会话并核对输入、预编辑、上下文与最终默认上屏。模型副本：`dev/temp/deploy-20261220/pkg-1.1.3/user/nova_lm/gpt2.gguf`（SHA-256 `B72E0C8728E05454677373C700ABA7860C8595C589D73B39683E3DE2671708E3`）。神经重排模型为 `neural/sentence-model.safetensors`，不是 GPT-2；GPT-2 由 native `nova_lm_filter` 使用。

| 测试 | 修前 | 修后 | 结果文件 |
|---|---|---|---|
| 诊断集 12 条（deployed vs repo） | 10/12，`report-whole` 目标缺失、`discuss-issue` 首选文体 | 11/12，`report-whole` 第 2、带「请」第 1；`discuss-issue` 首选问题；`wenti-literature` 保持文体 | `tests/results/fusion-before-full-model.json`、`fusion-after-diag.json` |
| 独立小留出 8 条 | 8/8 | 8/8 | `fusion-holdout-before.json`、`fusion-after-holdout.json` |
| 既有 127 例 `full` | 122/127，Top-1 96.1%，MRR 0.9803 | 124/127，Top-1 97.6%，MRR 0.9882；新增修正 `v2-018 邮件`、`v2-079 意思`，无回退 | `holdout127-before.json/.md`、`holdout127-after.json/.md` |
| 分段选词 19 项 | 19/19 | 19/19 | `selected19-before.json`、`selected19-after.json` |
| `test_prediction_filter.py` | 32 组通过 | 37 组通过（新增整句组合边界/守卫、上下文增益正反例、探针触发条件） | 运行输出 |
| 逐键延迟对照（3 串 × 3 次） | 均值 34.94 ms，中位 32.67，P95 66.98 | 均值 34.46 ms，中位 30.59，P95 65.28 | `latency-before.json`、`latency-after.json` |

### 诊断集关键条目

- `report-whole`：`zhongzhihefasong`，无上文。修前候选池只有「种植和发送」「中止合发送」两条完整候选，目标「终止和发送」不在池内，默认上屏「种植和发送」。修后模型池为「种植和发送、中止合发送、终止和发送、中止和发送、中指和发送、中职和发送」，目标排第 2，默认上屏仍为「种植和发送」；`report-whole-context` 提交「请」后目标第 1 并上屏「终止和发送」。无上文时「终止/中止」本身存在同音歧义，未用特定词规则强行置顶。
- `report-committed`（提交「有类似」后输入 `wenti`）与 `report-selected`（组合内先选「有类似」）：修前、修后均第 1「问题」，截图二在该部署基线下**未复现为失败**。
- `discuss-issue`（提交「讨论」后 `wenti`）：修前融合把模型首选「问题」压回「文体」；修后上下文增益判据将「问题」置首。负对照 `wenti-literature`（提交「这是一种」后 `wenti`）保持「文体」首位。
- `zhongzhi-farming`（农民正在）保持「种植」；`zhongzhi-stop`（立即）保持「终止」；`whole-plain`/`whole-alternative` 保持「取消和发送」「保存和发送」。

## 代码改动

- `rime-sandbox/lua/prediction_filter.lua`
  - 新增 `all_han`、`syllables`、`expand_sentences`。仅在 `work[1]` 为完整活动区间 `sentence`、全汉字、音节数=字数≥3、preedit 拼回原输入段时生效；只使用 `type=phrase`、同起点、精确前缀读音、全汉字且字数=音节数的前缀候选；后缀汉字取自基准整句；去重、跳过 `guard_blocked_text`、最多 4 条且受 `max_candidates` 上限约束；原半串候选保留。
  - 融合排序后增加上下文增益守卫：仅当有上下文、模型首选不是融合赢家、模型归一化分差 ≥1.0 nat/汉字、两者汉字数相同，才对「模型首选 + 融合赢家」用空上下文重打分；要求首选空上下文增益 ≥0.25 nat/汉字且比赢家增益高 ≥0.05 nat/汉字。空上下文打分失败则保持原融合结果。
- `tests/test_prediction_filter.py`：mock 增加按上下文/按文本打分的探针；新增 33–37 组覆盖整句组合、模型失败/pins/拦截/非完整区间守卫、上下文增益正反例与额外打分触发条件。
- 测试工具：`tests/test_engine_candidate_fusion.py`（新增隔离真实 DLL 回放 runner，支持 `--variant baseline|nova|full`、`--lua-source`、`--gpt2`、`--trace-empty`）；`tests/bench_prediction_holdout.py`、`tests/bench_key_latency.py` 增加 `--lua-source`；`tests/bench_prediction_holdout.py` 与 `tests/test_engine_selected_context.py` 增加模型就绪等待/本地模型注入。
- 数据：`tests/data/prediction_fusion_diagnostics.json`（12 条固定诊断）、`tests/data/prediction_fusion_holdout.json`（8 条修复前固定的小留出；非通用准确率评测）。

## 复现命令

```powershell
cd D:\VibeCoding\wenshu-ime
python -X utf8 tests\test_prediction_filter.py "C:\Program Files\Wenshu\rime.dll"
python -X utf8 tests\test_engine_candidate_fusion.py --gpt2 dev\temp\deploy-20261220\pkg-1.1.3\user\nova_lm\gpt2.gguf --dataset tests\data\prediction_fusion_diagnostics.json --lua-source repo --out tests\results\fusion-after-diag.json
python -X utf8 tests\test_engine_candidate_fusion.py --gpt2 dev\temp\deploy-20261220\pkg-1.1.3\user\nova_lm\gpt2.gguf --dataset tests\data\prediction_fusion_holdout.json --lua-source repo --out tests\results\fusion-after-holdout.json
```

127 例与 19 项回归需要先把本地 `gpt2.gguf` 复制到隔离临时 profile；本轮临时 profile 为 `%TEMP%\wenshu-frozen-20270101\Wenshu`（未写入生产目录）。证据副本同时归档在调研工作区 `output\fusion-fix-20270101\`。

## 未做与待验证

- 未部署到本机生产输入法；当前 `%APPDATA%\Wenshu\nova_lm` 下没有 `gpt2.gguf`，只有 `charmap.tsv`、词表、日志和用户频次文件。运行中旧进程即使历史加载过模型，也不能代表当前重启后可加载；本轮未重启、未操作 GUI、未改注册表/方案/词库。
- 未做 Windows TSF 真实候选窗/上屏验收；以上为真实 `rime.dll` 引擎 API 级回放与 Lua mock 单测。
- 未量化通用准确率；诊断/留出集均为自建小样本，差异率不是错误率。`zhongzhihefasong` 无上下文仍非首位；这是同音歧义限制，不是已宣称解决。
- 逐键延迟对照两次系统内存占用不完全相同（约 78.7% vs 81.5%），只能说明未观察到明显退化，不能证明性能提升或解决高内存卡顿。

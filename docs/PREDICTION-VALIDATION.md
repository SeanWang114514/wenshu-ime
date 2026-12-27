# 候选预测：实现与小样本评估

## 当前逻辑

- predict_filter.lua 在组件初始化时读取用户目录下的 predict-bigram.txt 和可选 predict-phrases.txt；打字路径不读磁盘。
- 最近词块末字按递减权重融合；句号、逗号、空白等分句边界会截断旧上下文，不再跨句回退。
- 同首字的多字候选按词内字符 bigram 连贯度加分。
- predict-phrases.txt 是可编辑的窄域例外表：每行 上屏词块<TAB>目标候选<TAB>权重(0..1)。当前只内置用户明确举出的 文枢 → 输入法（0.08）；这不是从语料训练出来的泛化短语模型。用户可增删，不改变 Rime schema 或拼音候选生成。
- 过线阈值 STRONG_P 当前为 0.001（见下方“阈值选择与留出验证”）。

## 衰减参数检查（早期 next-character 指标，未显示提升）

使用 Tatoeba API 一次取 100 条随机普通话句子（sort=random:20261212，CC BY 2.0 FR；不写入磁盘）。按句子顺序分成 70 条调参集和 30 条留出集，统计连续汉字的 next-character top-1 / top-5；不做分词，也不声称该指标等价于真实输入法候选准确率。

- 数据源：[Tatoeba 普通话句子 API](https://api.tatoeba.org/unstable/sentences?lang=cmn&sort=random%3A20261212&limit=100)
- 留出观测：最新字单独上下文 top-1 16.05% / top-5 32.10%；最近 4 个上下文 RECENCY_DECAY=0.1 为 top-1 16.05% / top-5 32.10%。
- 较强的历史权重（0.5/0.7）在同一留出集分别降至 top-1 13.58% / 13.17%。因此采用保守 0.1，不宣称整体准确率得到统计显著提升。
- 该小样本支持把旧词块作为很轻的补充，而不是让陈旧上下文压过当前输入。完整 phrase case 另由 Lua 回归用例验证。

**这个 next-character 指标不是候选菜单准确率**：它把「所有同音字」当候选，无法体现自然候选顺序。下面的忠实候选重排评估才是本轮用于阈值决策的指标。

## 忠实候选重排评估（本轮主要证据）

脚本 tests/eval_candidate_rerank.py：运行时从 Tatoeba 取 120 条 cmn 随机句（sort=random:20261213，不落盘），构造「上一上屏字 → 当前同音字候选池」的判定任务：

- 候选池 = 仓库 8105.dict.yaml + base.dict.yaml 中拼音完全相同的单字，按字典权重排序，即「自然 top1」。
- 打分 = 仓库 predict-bigram.txt 中 P(该字 | 上一上屏字)；只把分数 大于等于 STRONG_P 的候选提到前面，其余保持自然顺序——与 predict_filter.lua 的真实语义一致（早期版本曾把所有正分候选都提前，结果虚高，已废弃）。
- 结果（tests/eval_candidate_rerank_result.txt，947 例，STRONG_P=0.001）：自然 top1 = 0.4836 → 过滤后 top1 = 0.7233（+24.0 个百分点，458→685）；MRR 0.6136 → 0.8104；混淆 retained=415 / demoted=43 / promoted=270 / still_off=219。
- 对照基线（tests/eval_candidate_rerank_result-0.02.txt，同一批构造语义、STRONG_P=0.02）：top1 = 0.6536（+17.0 点），demoted=7 / promoted=168。
- 典型提升：跑+步、劈+腿、希+望、做+了、什+么、我+的；典型降级：在+太、不+在、得+带。

局限：这是单字、同音池、只用「上一字 bigram」的代理指标，不是真实 Rime 候选菜单的端到端准确率；多读音字（了/都/地等）可能被归入最大候选池，带来少量噪声；语料仅 Tatoeba 一源、随机句 120 条。数字仅用于相对比较与阈值选择，不等于线上最终准确率。

## 阈值选择与留出验证

脚本 tests/eval_threshold_sweep.py、tests/eval_split_validate.py（同一 API，sort=random:20261213，180 句、1369 例，固定 seed=42 分 train 684 / holdout 685，样本运行时抓取后丢弃）。

- 全样本扫描（947 例）：STRONG_P 0.0→top1 0.7276（demote 60）；0.005→0.6876（demote 22）；0.01→0.6688（demote 14）；0.02→0.6536（demote 7）；0.05→0.5950（demote 3）。阈值越低 top1 越高、但降级越多。
- 固定 seed=42 留出集（685 例，自然 top1 = 0.4715）：0.02→0.6409（demote 5 / promote 121）；0.003→0.6832（demote 21 / promote 166）；0.0→0.6891（demote 55 / promote 204）。
- 20 个留出种子（同一批 1369 例，仅换划分种子）：0.0 平均 top1 0.7279 / 降级均值约 44；0.001 平均 top1 0.7240 / 降级约 31；0.003 平均 top1 0.7024 / 降级约 19。
- 结论：0.001 与 0.0 的 top1 仅差 0.39 点，但降级减少约三成；相对 0.003 提升约 2.2 点 top1。因此把生产阈值从 0.003 改为 0.001，兼顾准确率与自然候选被打乱的副作用。

## 测试与复现

- Lua 回归：python tests/test_predict_filter.py 加一个含 Lua C API 的 rime.dll 路径参数，21 例，使用内存 fixture，阈值调整后仍全绿。
- 忠实评估：python tests/eval_candidate_rerank.py；阈值扫描：python tests/eval_threshold_sweep.py；留出验证：python tests/eval_split_validate.py；20 种子稳定性：python tests/eval_holdout_multiseed20.py。
- 所有 Tatoeba 样本在运行时抓取、内存中计算、进程结束即丢弃；未保存语料文件，未下载大文件。

## 限制与下一步

当前大模型仍是仓库已有的字级 bigram（生成来源注释为中文维基），本轮没有训练新模型，而是在真实候选集代理任务上校准阈值并验证泛化。要给出「最高准确率」的线上结论，仍需可分发许可、版本可复现的中文分词语料，并在真实候选菜单上做 held-out 对照；小样本分数不能用于绝对准确率承诺。

## 水杉神经预测 + Nova 留出集回放（2026-12-27）

本节改用真实 `rime.dll` 的完整滤镜链回放（脚本 `tests/bench_prediction_holdout.py`），并用仓库当前 `rime-sandbox/lua/*.lua` 覆盖临时 profile，避免测到线上旧部署脚本。

- 自建数据：`tests/data/prediction_holdout_v2_dev.json`（36 例）与 `tests/data/prediction_holdout_v2_test.json`（83 例），覆盖诗词、日常、科技、口语、无上文、单字六类；模型按汉字数归一化、跳过非汉字候选、候选去重、无上下文降低模型占比、Nova 候选上下文奖励。
- `v2_dev`：`baseline-off` Top-1 33/36 = 91.7%（MRR 0.949）；`full` 36/36 = 100%（MRR 1.000）。
- `v2_test`：`baseline-off` 56/83 = 67.5%（MRR 0.790）；`hybrid` 57/83 = 68.7%（MRR 0.806）；`full` 77/83 = 92.8%（MRR 0.964，Hit@N 100%，平均 562.1 ms）。
- `full` 相对基线修回 22 例、引入 1 例回归（`v2-005 婵娟`，Nova 长句改写插入 `长句按/婵举案` 压过基线首位）；其余 5 个未中例的目标位于第 2 位。
- 回归：`tests/test_prediction_filter.py` 新增第 20-23 组（非汉字跳过、Nova 加分与去重、无上文保护、分数差距门限），PASS；`test_predict_filter.py`、`test_nova_weight.py`、`test_nova_badge_prob.py`、`bench_prediction_holdout.py --self-test` 均 PASS。
- 证据（本地未跟踪）：`tests/results/prediction_v2_test.json`、`tests/results/prediction_v2_test.md`；详细见 `docs/PREDICTION-FUSION-OPTIMIZATION-20261227.md`。
- 限制：这是 83 例自建留出集上的实测，不是“任意测试集 90%”保证，也不是 Windows TSF 端到端视觉/语音验收。

## Nova 整句上下文与部署确认（2026-12-27）

本轮修复了此前被 C++ 忽略的 Lua 上下文钩子：`nova_lm/debug: true` 时 `nova_lm_filter` 读取 `nova_lm_history`；`nova_context.lua` 输出「当前片段 + 至少上一整句」（句末标点/空白分句，逗号等句内标点不截断，预算 96 字），并同步覆盖 `nova_context/text`。真实引擎回放中，提交 `今天天气很好，我们去公园.` 后开始新句输入 `我们`、再打 `qu`，得到的 `nova_context/text` 为 `今天天气很好，我们去公园.我们`，且 `nova_lm_history` 在 `nova_lm_filter` 后为 `''`（已被消费）。

- 部署后留出集（`v2_dev` + `v2_test` 共 119 例，真实 `rime.dll`、临时 profile 副本、`full`）：Top-1 **113/119 = 95.0%**，MRR **0.9748**，Hit@N 100%；`v2_dev` 36/36，`v2_test` 77/83 = 92.8%。
- beam 40 / 20 / 12 三组在 119 例上的逐例 Top-1 与名次完全一致；回放平均耗时 200.9 / 180.5 / 167.9 ms，因此生产 `nova_lm/beam` 设为 12。
- 同机真实 DLL 按键回放（keydown+keyup）：`jintiantianqihenhao` 988.7→762.9 ms，`womenyiqiqugongyuanwanba` 1134.8→777.6 ms，最大单键 114.1→80.1 / 111.4→67.0 ms。
- 已同步 `%APPDATA%\Wenshu` 的 `lua/nova_context.lua`、`lua/prediction_filter.lua`、`rime_ice.custom.yaml`、`build/rime_ice.schema.yaml`，并以新进程重启 `WenshuServer`；未创建 `%APPDATA%\Wenshu\nova_lm\debug.on`，因此 `debug=true` 不写 `debug.log`。备份路径：`C:\Users\SeanWang\AppData\Roaming\Wenshu\backup\nova-sentence-20261227-121128`。
- 证据：`docs/NOVA-SENTENCE-CONTEXT-AND-LATENCY-20261227.md`；本地 `D:\VibeCoding\微信输入法逆向\output\nova-sentence-20261227\`（`deployed_final.json/.md`、`newctx_beam40/20/12`、`perf-summary.txt`、测试日志）。仍未做 Windows TSF 真宿主视觉验收；95.0% 仅适用于该自建 119 例。

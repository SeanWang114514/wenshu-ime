# Nova 预测候选异常普遍性根因修复（2026-12-27）

## 结论

- **已实测（部署后，引擎 API 级回放）**：`xianggefangan` 不再出现 `献歌`、`弦歌`、`献歌方案` 等错误读音派生候选；无上文最终首候选为 `像个方案`（`prediction/status=ok`、`prediction/source=rime`），提交 `我` 后输入同一串最终首候选为 `想个方案`（`prediction/status=ok`、`prediction/source=nova`）。
- **已实测（留出集）**：127 例自建留出集（`v2_dev` 36 + `v2_test` 83 + `sentence_regression` 8）全部可回放，Top-1 **122/127 = 96.1%**，MRR **0.9803**，Hit@N **100%**。其中 `v2_dev` 36/36、`v2_test` 78/83 = 94.0%（较修复前 77/83 多修回 `v2-002 提鸟 → 啼鸟`）、`sentence_regression` 8/8。
- **已实测（部署）**：四个 Lua 已同步到 `%APPDATA%\Wenshu\lua`，逐文件 SHA-256 与仓库一致；`WenshuServer.exe` 已重启为 PID 29184（2026-12-27 14:24:48），模型就绪 `nova_lm_ready=1`，`gpt2.gguf` 与 `charmap.tsv` 摘要保持基线不变，未重新下载。
- **范围声明**：96.1% 是自建 127 例、当前模型与参数下的实测结果，不是“任意测试集 90%”保证；本轮为真实 `rime.dll` 引擎 API 级回放与部署，不是 Windows TSF 真宿主视觉验收。

## 根因

1. **整句候选被跳过，且回退顺序在无候选时被破坏**：`prediction_filter.lua` 原先把 `sentence` 列入 `SKIP_TYPES`，导致 Nova 整句改写 `想个方案` 不参与神经重排；`restore_baseline()` 又在未确认存在可重排候选、未确认模型成功前直接改写入参候选列表，返回 `no_candidates` 时仍把基准 `像个方案` 挤到首位并发布 `prediction/source=rime`。实测修复前现场为 `status=no_candidates source=rime top=像个方案 nova=想个方案`。
2. **来源判定只看文本差，导致基准首候选被误标为 Nova**：`nova_badge.lua` 原先把“首候选不等于 `prediction/nova_text`”直接当作 Nova 改写并打标。当 `prediction_filter` 回退到基准并发布 `source=rime` 后，恢复出的 `像个方案` 与 `nova_text=想个方案` 不同，仍被错误加上 `nova` 标记。
3. **模糊派生词以错误读音进入 GPT-2 词树**：拼音查询 `xiang ge` 会因 speller 的 `ian/iang`、`in/ing` 等 derive 规则返回读音为 `xian ge` 的 `献歌`、`弦歌` 等词。`nova_bridge.lua` 的 `words_from()` 原先未按候选注释 `［拼音］` 核对目标音节，把这些词放进 `by_len` 与 GPT-2 词树，导致模型/候选池出现读音不匹配的不常见候选。
4. **局部候选绕过模糊音对齐且贪婪匹配会走死路**：`fuzzy_filter.lua` 原先用完整输入 `raw` 与候选拼音对齐，而不是候选自身的 `start.._end` 区间；`献歌` 这类前缀/中段候选可绕过逐对模糊开关。原对齐算法还只做单向贪婪选择，在 `xianggefangan` 这类含多处 `n/ng` 歧义的输入上可能先选错前缀后失败，未回溯到另一条合法拆分。

## 改动

- `rime-sandbox/lua/prediction_filter.lua`：从 `SKIP_TYPES` 移除 `sentence`；基准候选改为无副作用的 `baseline_candidate()`，仅在确认模型加载并进入重排后并入 `work` 副本；`no_candidates`、无模型、加载失败、分数异常均原样返回输入列表，并按实际首候选发布 `source=nova|rime|fallback`。
- `rime-sandbox/lua/nova_badge.lua`：有 `prediction/*` 时仅当 `prediction/source == "nova"`、`nova_text` 非空且最终首候选等于 `nova_text` 才加 `nova` 标记；恢复基准的 `source=rime` 不再误标；无 prediction 属性时保留旧兼容分支。
- `rime-sandbox/lua/nova_bridge.lua`：新增 `norm_syllable()`、`comment_syllables()`、`exact_reading_matches()`；解析注释 `［...］` 的真实拼音，归一化 `ü/u:/v`、`jue/jve`、`lue/lve` 等写法后与目标音节逐位比较；读音不一致的模糊派生词不进入 `by_len` 和 GPT-2 词树；无读音注释时保留兼容放行。
- `rime-sandbox/lua/fuzzy_filter.lua`：`classify()` 改用候选自身 `start.._end` 截取区间对齐；`align()` 改为带失败记忆和回溯的逐音节匹配，兼容精确/模糊两种优先顺序。
- 测试：扩展 `tests/test_prediction_filter.py`（第 24–27 组）、`tests/test_nova_badge_prob.py`（第 15–18 组）；新增 `tests/test_fuzzy_filter.py`、`tests/test_nova_bridge_words.py`、`tests/data/prediction_holdout_sentence_regression.json`。

## 验证数据

### 1. 现场样例（真实 `rime.dll`，临时 profile 副本叠加当前 Lua）

| 阶段 | 输入/上下文 | status | source | 首候选 | 异常候选 |
|---|---|---|---|---|---|
| 修复前 | `xianggefangan` / 无 | `no_candidates` | `rime` | `像个方案`（Nova 文本 `想个方案` 被回退） | 最终候选池含 `献歌`、`弦歌` |
| 修复后 | `xianggefangan` / 无 | `ok` | `rime` | `像个方案`（候选顺序 `像个方案、想个方案、向各方、像个…`） | 最终 145 条候选池无 `献歌/弦歌/献歌方案` |
| 修复后 | `xianggefangan` / 提交 `我` | `ok` | `nova` | `想个方案`（次候选 `像个方案`） | 无 |
| 修复后 | `xianggefangan` / 无 + `--no-user-freq` | `ok` | `rime` | `像个方案` | 无 |

### 2. 留出集（`tests/bench_prediction_holdout.py`）

- `v2_dev`：36/36 = 100.0%
- `v2_test`：78/83 = 94.0%，MRR 0.970；5 例未中为 `v2-005 婵娟`、`v2-018 邮件`、`v2-058 问题`、`v2-060 回复`、`v2-079 意思`
- `sentence_regression`：8/8 = 100.0%，其中 `sr-07` 上下文「我」+ `xianggefangan` 首选 `想个方案`、`source=nova`；`sr-08` 上下文「这」首选 `像个方案`、`source=rime`
- 总计：122/127 = 96.1%，MRR 0.9803，Hit@N 100%，平均 221.6 ms

### 3. 回归测试

- `test_prediction_filter.py`、`test_nova_badge_prob.py`、`test_fuzzy_filter.py`、`test_nova_bridge_words.py`、`test_nova_bridge_page.py`、`test_iang_typo.py`、`test_nova_weight.py`、`test_nova_context.py`、`test_nova_paging.py`、`test_predict_filter.py`、`test_engine_sentence_context.py`、`bench_prediction_holdout.py --self-test` 全部 PASS。
- `tests/test_neural_e2e.py "C:\Program Files\Wenshu\rime.dll" <隔离 profile>`：6 例通过，全部满足 `status=ok`、`prediction/top == candidates[0]`、`nova_lm_ready=1`。

## 部署与回滚

- 备份：`C:\Users\SeanWang\AppData\Roaming\Wenshu\backup\nova-prediction-fix-20261227-142420`（旧 `lua/` 64 个文件、旧 `build/rime_ice.schema.yaml`、旧 `rime_ice.custom.yaml`）。
- 只同步以下 4 个文件到 `%APPDATA%\Wenshu\lua`，未改动注册表、方案、用户词库或 `C:\Program Files\Wenshu` 二进制：
  - `fuzzy_filter.lua`：`790F684D08BD0786A008469DA43202973A9CE5700CF9891EBEE7E6DA7DC04C26`
  - `nova_bridge.lua`：`62F0650AFDB9752BAC549304C46079166ED04DBF38CAC034428E157B0471D06C`
  - `nova_badge.lua`：`85FFD126CEF45290B377BE4C9A51C328AC9D198FAADB47B8702F68DC498E634A`
  - `prediction_filter.lua`：`10C30214922D75B9726F3692AB64EBD8C0F1C88D1B2A67EBDC3E3BDD680D34EE`
- 滤镜顺序仍为 `fuzzy_filter → nova_bridge → nova_context → prediction_capture → nova_lm_filter → nova_weight → prediction_filter → nova_badge`，`nova_badge` 位于 `prediction_filter` 之后。
- 重启：停止旧 PID 11752，隐藏启动 `WenshuServer.exe`，新 PID 29184（2026-12-27 14:24:48）。
- 回滚：将备份目录中的旧 `lua` 文件复制回 `%APPDATA%\Wenshu\lua` 并重启 `WenshuServer.exe`。

## 证据与边界

- 原始取证与日志归档：`D:\VibeCoding\微信输入法逆向\output\nova-prediction-fix-20261227\`，含 `before/`、`after/`、`results/prediction_fix_full.json/.md`、`tests-all.log`、`neural-e2e.txt`、`deployed-hashes.txt`、`model-hashes.txt`、`final-block-inspection.txt`。
- 模型基线未变：`gpt2.gguf` SHA-256 `b72e0c8728e05454677373c700aba7860c8595c589d73b39683e3de2671708e3`；`charmap.tsv` SHA-256 `dd2acac0bbf15361653be94d6fe74736f38ed365702b1d7b799167b3366e77a6`。
- **待验证**：Windows TSF 真宿主输入框与真实人机交互视觉验收；更大规模、多领域的独立带标注准确率评测。本轮结果不外推为“任意测试集 90%”。

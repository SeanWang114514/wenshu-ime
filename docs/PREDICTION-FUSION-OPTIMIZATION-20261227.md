# 水杉神经预测 + Nova 融合优化（2026-12-27）

## 结论

- 在自建留出集 `v2_test`（83 例、6 类场景）上，生产默认全链 `full`（水杉 hybrid + Nova GPT-2）Top-1 为 **77/83 = 92.8%**，MRR 0.964，Hit@N 100%，0 例错误。
- 对照：`baseline-off`（关闭预测与 Nova）Top-1 56/83 = 67.5%，MRR 0.790；仅水杉 `hybrid` Top-1 57/83 = 68.7%，MRR 0.806。
- 相对基线，`full` 修回 22 例、仅引入 1 例回归（`v2-005 婵娟`），净提升 +25.3 个百分点。
- 同一套新逻辑在留出前用于调参的 `v2_dev`（36 例）上：`baseline-off` 33/36 = 91.7%，`full` 36/36 = 100%。`v2_dev` 与 `v2_test` 共 119 例。
- **范围声明**：以上是自建合成/人工样例 + 仓库当前模型与参数下的实测结果，不能推导为“任意测试集 90%”。泛化到真实用户、其他领域或新模型仍需独立带标注评测。

## 改动

1. `rime-sandbox/lua/prediction_filter.lua`
   - 新增 `han_count()`（L152）：只统计汉字（CJK 基本区/扩展 A/兼容/扩展 B+），神经分数按汉字数归一化，避免长英文/翻译候选按字符数占便宜。
   - `eligible()`（L253）排除不含汉字的候选（例如 `Feb.`、`February`）。
   - 候选按文本去重（L306-317），输出时跳过重复项（L391-404），避免 Nova 改写产生同名候选占多个位置。
   - 无左上文且处于 captured 流程时，模型占比改用 `prediction/no_context_strength`（默认 0.35，L363-367），避免无上下文时被模型翻乱基准首候选。
   - 有上下文且 Nova 改写候选存在、其归一化分数与模型最佳的差距不超过 `prediction/nova_max_gap`（默认 2.5）时，对 Nova 候选施加 `prediction/nova_bonus`（默认 3.0）名次奖励（L376-383）。
   - 仍然只重排原候选池，不生成新候选。
2. `rime-sandbox/rime_ice.custom.yaml`（L132-134）与 `patch-build-schema.ps1`（L270-272）：同步三个新配置默认值。
3. `tests/bench_prediction_holdout.py`（L578 `overlay_repo_lua`）：每个 variant 的临时 profile 覆盖仓库当前 `rime-sandbox/lua/*.lua`，保证实测的是仓库代码而非线上旧部署副本。
4. `tests/test_prediction_filter.py`（L504-574，第 20-23 组）：新增非汉字候选跳过、Nova 加分与去重、无上文基准保护、Nova 分数差距过大不奖励 4 组回归。
5. 新增数据：
   - `tests/data/prediction_holdout_v2_dev.json`：36 例（daily 10 / tech 8 / spoken 6 / poetry 4 / nocontext 4 / single 4）。
   - `tests/data/prediction_holdout_v2_test.json`：83 例（daily 25 / tech 17 / spoken 14 / nocontext 11 / poetry 8 / single 8）。

## 判定标准与实测

- Top-1：每个 case 用新 session 先提交 context，再输入 input，读取候选首项与最终上屏文本；与 target 完全相等记成功。
- `v2_test` 分组：
  - daily 24/25 = 96.0%
  - nocontext 11/11 = 100%
  - single 8/8 = 100%
  - spoken 13/14 = 92.9%
  - tech 15/17 = 88.2%
  - poetry 6/8 = 75.0%
- 平均耗时（仅引擎 API 回放，不是端到端延迟）：baseline-off 213.6 ms；hybrid 264.9 ms；full 562.1 ms（P95 1026.7 ms）。
- 来源分布（full）：rime 59、nova 13、msime 11。
- `full` 未命中 6 例：
  - `v2-002 啼鸟`：Nova 提升到第 2，首位仍为 `提鸟`。
  - `v2-005 婵娟`：Nova 生成 `长句按/婵举案` 非目标候选并占首位，原基线首位 `婵娟` 被压到第 2；本轮唯一回归。
  - `v2-018 邮件`：首位 `有件`，目标第 2。
  - `v2-058 问题`：首位 `文体`，目标第 2。
  - `v2-060 回复`：首位 `恢复`，目标第 2。
  - `v2-079 意思`：首位 `一丝`，目标第 2。

## 回归与证据

- `python -X utf8 tests\test_prediction_filter.py "C:\Program Files\Wenshu\rime.dll"`：PASS（第 20-23 组全过）。
- `python -X utf8 tests\test_predict_filter.py "C:\Program Files\Wenshu\rime.dll"`：PASS（21 例）。
- `python -X utf8 tests\test_nova_weight.py "C:\Program Files\Wenshu\rime.dll"`：PASS。
- `python -X utf8 tests\test_nova_badge_prob.py "C:\Program Files\Wenshu\rime.dll"`：PASS。
- `python -X utf8 tests\bench_prediction_holdout.py --self-test`：PASS。
- 正式回放：`python -X utf8 tests\bench_prediction_holdout.py --datasets v2_test --variants baseline-off,hybrid,full --out tests\results\prediction_v2_test --timeout 1800`
- 证据文件（本地未跟踪）：`tests/results/prediction_v2_test.json`、`tests/results/prediction_v2_test.md`。
- `v2_dev` 留出前对照证据（临时目录）：`C:\Users\SeanWang\AppData\Local\Temp\opencode\v2_dev_out.json`、`v2_dev_out.md`。
- 模型与权重基线：`gpt2.gguf` SHA-256 `b72e0c8728e05454677373c700aba7860c8595c589d73b39683e3de2671708e3`，`charmap.tsv` SHA-256 `dd2acac0bbf15361653be94d6fe74736f38ed365702b1d7b799167b3366e77a6`。
- 隔离边界：未修改 `%APPDATA%\Wenshu`、注册表、文枢正式安装目录、方案或用户词库；评测在临时 profile 副本中运行，不提交 `tests/results/`。

## 限制

- `v2_test` 为自建小样本（83 例），场景和词表有限；90% 结论只适用于该留出集，不是任意测试集保证。
- 回放调用真实 `rime.dll` 与仓库模型，但仍是引擎 API 级回放，不是 Windows TSF 真实输入框/语音端到端验收。
- `v2-005` 暴露 Nova 长句改写插入非目标候选的副作用；本轮未针对单例加硬编码过滤，保留作后续待验证项。
- 本轮未重新部署 `%APPDATA%\Wenshu`，也未重打 1.1.4 安装包（1.1.4 为纯安装器独立化构建，未含本轮预测改动）。

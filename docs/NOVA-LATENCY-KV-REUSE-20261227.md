# Nova GPT-2 卡顿优化：KV 前缀复用、批量词频写盘与桥接快路径（2026-12-27）

## 结论

- **已实测（根因）**：旧版每个按键/提交都会在 C++ `nova_lm.cc` 中 `truncate(0)` 后重算整段 GPT-2 上下文 KV；`learn_from_commit()` 每次上屏同步重写 `user_freq.txt`；Lua `nova_context.lua` 每键写入 96 字 `nova_lm_history` 后，C++ 旧逻辑无条件清空内部 `history_` 并重建 KV，把增量复用全部抵消，造成长上下文下首键/上屏 120–180ms 尖峰。`nova_bridge.lua` 每键完整重解码，且多切分假设按「音节分 + 词层分」跨音节数相加会让错误多切分盖过 `SYL_PEN`。
- **已实测（延迟）**：同一台机器、真实 `rime.dll`、临时 profile 副本、`threads=4`、12 轮多序列（`dazi`、`jintiantianqihenhao`、`womenyiqiqugongyuanwanba`），系统内存约 72%：
  - 旧 DLL（SHA-256 `3DD45EBC…63185`）：17 键 down 均值 39.12ms、P95 72.29ms、最大 97.58ms；上屏提交均值 **119.42ms**、P95 168.84ms、最大 **179.64ms**。
  - 新 DLL（SHA-256 `980605D9…A9828B`）：按键 down 均值 32.76ms、P95 60.63ms、最大 70.92ms；上屏提交均值 **25.69ms**、P95 90.79ms、最大 **98.2ms**。
  - 正常内存下新 DLL：按键 down 均值 32.86ms、P95 61.44ms、最大 85.19ms；上屏提交均值 24.56ms、最大 90.08ms。
- **已实测（质量未退化）**：127 例自建留出集（`v2_dev` 36 + `v2_test` 83 + `sentence_regression` 8）Top-1 **123/127 = 96.9%**，MRR **0.9843**，Hit@N **100%**，平均回放 174.7ms；来源 `msime=12, nova=17, rime=98`。与修改前旧 DLL 同 127 例逐例对比：`rank`、`prediction_source`、完整候选文本顺序差异均为 **0**。
- **已部署（2026-12-27 18:42:49）**：`C:\Program Files\Wenshu\rime.dll` 已替换为新 DLL 并校验 SHA-256；`%APPDATA%\Wenshu\lua\nova_bridge.lua` 与仓库一致（`B8C281C0…7BA2B4`）；`rime_ice.custom.yaml` 与编译 schema 均为 `nova_lm/threads: 4`；重启 `WenshuServer` PID 24988；备份旧 DLL 于 `D:\VibeCoding\wenshu-package\deploy-1.1.6\backup-rime-20261227-184249\`。
- **已实测（部署后烟雾）**：`test_engine_sentence_context.py` PASS（上一整句 + 当前片段进入 `nova_context/text`，`nova_lm_history` 被消费，目标候选可上屏）；`bench_key_latency.py --cycles 2` 显示 `nova_lm_ready=true`，按键 down 均值 31.68ms / P95 61.64ms / 最大 66.88ms，上屏均值 8.91ms；9 项 Lua/引擎单测全部 PASS。
- **范围声明**：96.9% 为自建 127 例留出集实测，不是“任意测试集 90%”保证；延迟是引擎 API 级回放 + 合成内存压力，不是 Windows TSF GUI 逐键人工体感；未修改用户词库、注册表或方案（只同步既有 `%APPDATA%\Wenshu` 的 Lua/custom/schema）。

## 根因与改动

### 1. C++ `nova_lm.cc`：KV 前缀复用与词频写盘批处理

仓库 `D:\VibeCoding\nova-rime-build`，已推送 `origin/main`，最终提交 `8507d5662f55053a7dc2a923df8c6131bac74e9c`：

- `1d5387d perf(nova-lm): reuse KV context prefix and batch user-freq saves`
  - `prepare()` 不再每次 `truncate(0)`；按 `want` 与上次 `context_` 的最长公共 token 前缀 `common` 复用已有 KV，仅 `truncate(common)` 后追加新增尾部。
  - `save_user_freq()` 改为返回 `bool`；`learn_from_commit()` 用脏标记累积，每 4 次提交或距上次写盘 5 秒才写盘，析构时 flush，避免每次上屏同步重写 `user_freq.txt`。
- `a560a70 perf(nova-lm): cap KV context slack to avoid long-context key spikes` 与最终 `8507d56 perf(nova-lm): widen KV reuse window to reduce commit recompute frequency`
  - KV 增量复用窗口为 `context_chars_ + 64`（配置 `nova_lm/context: 96` 时最多保留约 160 字），在历史尾部仍是旧 KV 前缀时只追加新增字符，减少每 16/64 字边界触发整段重算的次数。
  - 该窗口是性能权衡：Lua 仍按 96 字预算提供上下文；C++ 内部可暂存额外 64 字以复用 KV。127 例质量逐例一致，见下。
- `d3124e8 fix(nova-lm): keep incremental KV context when forced history is an unchanged suffix`
  - `Apply()` 读取 `nova_lm_history` 时先判断它是否为内部 `history_` 的同后缀（或短上下文完全相同）；相同则不 `swap`、不调用 `prepare()`，只清空属性。这是消掉提交后首键 `pull` 尖峰的关键。
  - 若强制历史确实变化（用户移动光标、外部上下文变化），仍按旧路径覆盖并重建 KV。

### 2. Lua `nova_bridge.lua`：稳定前缀快路径与切分修正

- 新增 `frozen_blocks(env, sy, raw, prev)`：当 `frozen_prefix()` 能钉住上次树中已稳定的词块时，只对尾部剩余音节 `decode()` 与 `blocks_by_word/split_blocks`，再拼回完整块序列；覆盖失败时回退完整解码。
- `build_tree()` 多切分假设先筛出「音节数最少」的候选再比较分数，避免 `chan|ju|an` 相对 `chan|juan` 多拿一份词层 decode 分（每词约 +10–15）从而压过 `segment` 的 `SYL_PEN=20` 设计意图，导致「产居安」顶掉正确整词「婵娟」。
- 修复冻结日志 `nfix` 计数。
- 整词抢首位条件增加 `first_partial` 守卫：仅当引擎首候选只覆盖部分输入（`start > 0` 或 `_end < #raw`）时才由整词候选 `promote`，避免全范围候选被误抢。

### 3. 配置

- `rime-sandbox/rime_ice.custom.yaml`：`nova_lm/threads: 2 → 4`。96 字上下文下 4 线程在 72% 内存压力测试更快（上屏均值 25.7ms vs 2 线程的更高开销）；`threads` 由 `patch-build-schema.ps1` 同步到 `%APPDATA%\Wenshu\build\rime_ice.schema.yaml`（`threads: 4` 已核验）。
- 未改 `nova_lm/context: 96`、`nova_lm/beam: 12`、`nova_lm/debug: true`；`%APPDATA%\Wenshu\nova_lm\debug.on` 仍不存在，不写诊断日志。
- 模型未重新下载：`gpt2.gguf` SHA-256 `B72E0C87…1708E3`、`charmap.tsv` SHA-256 `DD2ACAC0…6E77A6` 与基线一致。

## 验证与数据

### 延迟（真实 `rime.dll`，临时 profile 副本）

脚本：`tests/bench_key_latency.py`。每条件独立 worker，复制线上 profile 到 ASCII 临时目录并叠加仓库 Lua；每键 keydown+keyup；`--cycles 12` 同会话多序列；`--target-pct 72` 在子进程就绪后于父进程压入约 1856MB 内存再放行（`at_go=71.79%`）。

| 条件 | 按键 down 均值 / P95 / 最大 (ms) | 上屏 commit 均值 / P95 / 最大 (ms) |
|---|---|---|
| 旧 DLL，约 72% 内存，12 轮 | 39.12 / 72.29 / 97.58 | 119.42 / 168.84 / 179.64 |
| 新 DLL，正常内存，12 轮 | 32.86 / 61.44 / 85.19 | 24.56 / 76.09 / 90.08 |
| 新 DLL，约 72% 内存（at_go 71.79%），12 轮 | 32.76 / 60.63 / 70.92 | 25.69 / 90.79 / 98.2 |

证据：`D:\VibeCoding\微信输入法逆向\output\nova-latency-20261227\results\`：

- `lat_olddll_cyc12_multi.json`
- `final64_t4_cyc12.json`
- `final64_t4_72_cyc12.json`
- 中间实验：`after_bridge_fix_full.json`（旧 DLL + Lua 修复）、`after_lua_fast_full.json`（旧 DLL + Lua 快路径）、`final64_full_t4.json`（最终 DLL + threads=4）。

### 质量（127 例自建留出集）

`python tests\bench_prediction_holdout.py --datasets v2_dev,v2_test,sentence_regression --variants full --dll <ci_final64 rime.dll> --out tests\results\final64_full_t4.json`：

- 总体：N=127，OK=127，错误=0，Top-1 **96.9%**（123/127），MRR **0.984251968503937**，Hit@N 100%，平均 174.7ms / 中位 138.6ms / P95 385.8ms，来源 `msime=12, nova=17, rime=98`。
- 分数据集：`v2_dev` 36/36（100%），`v2_test` 79/83（95.2%），`sentence_regression` 8/8（100%）。
- 与 `after_bridge_fix_full.json`（旧 DLL，同 127 例）逐例对比：`rank` 差异 0、`prediction_source` 差异 0、完整候选文本顺序差异 0（见 `output\nova-latency-20261227\parity_127.json`）。

### 单测与部署后验证

- 最终 DLL 上 PASS：`test_nova_bridge_words.py`、`test_nova_bridge_page.py`、`test_iang_typo.py`、`test_nova_context.py`、`test_fuzzy_filter.py`、`test_prediction_filter.py`、`test_nova_badge_prob.py`、`test_predict_filter.py`、`test_engine_sentence_context.py`；日志 `output\nova-latency-20261227\deploy\tests_deployed.log`。
- 部署后 `test_engine_sentence_context.py` 输出上一句 + 当前片段、`nova_lm_history_after_apply=''`、目标「去」可选中；`bench_key_latency.py --label deploy_verify --cycles 2` 输出 `nova_lm_ready=true`、按键 down 均值 31.68ms / P95 61.64ms、commit 均值 8.91ms；证据 `output\nova-latency-20261227\deploy\` 与 `deploy_check_latency.json`。
- 线上核验：`C:\Program Files\Wenshu\rime.dll` SHA-256 `980605D9E5676BA7E3DC199D0B50E6AABC8093E0F061026804224F0BDEA9828B`；`%APPDATA%\Wenshu\lua\nova_bridge.lua` 与仓库均为 `B8C281C09B6C3947B507B1B7A1EE71E275EE55FBFE081C4A15555060EF7BA2B4`；`WenshuServer` PID 24988（2026-12-27 18:42:49 启动）；`debug.on` 不存在；模型摘要与基线一致。证据 `output\nova-latency-20261227\deploy\deployed_verification.txt`。

## 产物与限制

- CI 构建产物（最终 DLL）：`D:\VibeCoding\微信输入法逆向\output\nova-latency-20261227\ci_final64\src\librime\dist\lib\rime.dll`，5,388,288 B，SHA-256 `980605D9E5676BA7E3DC199D0B50E6AABC8093E0F061026804224F0BDEA9828B`；旧 DLL SHA-256 `3DD45EBC78EF941DD2CD408C43D6291C514D1792B1E3FBE62102B18800163185`。
- 限制：延迟为引擎 API 回放 + 合成内存压力结果，未做真实 TSF GUI 逐键人工体感或长时间真人输入；96.9% 为自建 127 例实测，不能外推为任意测试集 90%；`learn_from_commit` 批处理在进程异常退出时最多丢失窗口内 3 次提交的用户词频累计；KV 窗口 `context+64` 属有意的性能权衡，127 例未见候选差异。未修改用户词库、注册表、方案。

# Nova 高分候选并入文枢：隔离实现与验证（2027-01-01）

状态：隔离实现、独立编译与引擎 API 回归完成；**未部署、未重启、未提交、未推送、未操作 GUI**。生产输入法仍为旧 DLL/Lua。

## 目标与边界

- 用户截图：前文可见「部署」，预编辑 `ben ji shu ru fa`，首候选「本季输入法」，目标「本机输入法」；并要求把 Nova 前面的高分候选加入文枢，解决 Nova 时常不响应、体验与原生 Nova 有区别的问题。
- 本轮只做：复用本地 GPT-2（不下载、不训练），在独立 native 构建副本导出已有评分池 Top-N，在文枢仓库新增 Lua 合并层与测试。未改动文枢工程配置、注册表、方案或真实用户词库。
- 用户已确认实施计划；计划文件：`D:\VibeCoding\微信输入法逆向\docs\Nova高分候选并入文枢-计划-20270101.md`。

## 产物与摘要

| 产物 | 位置 | SHA-256 |
|---|---|---|
| 新 rime.dll（5,402,624 B） | `D:\wenshu-native-topn\src\librime\dist\lib\rime.dll` | `F44126234685034CEEE34CD6B4C6E13B3F3C79D5290540AF5D6C6EB24694462E` |
| 补丁后 nova_lm.cc（独立副本） | `D:\wenshu-native-topn\nova-lm\nova_lm.cc` | `dc13edeb5765c1de296ddb2351a8ca295e878f9e1b58cdd05f205e3e2c493e73` |
| native 补丁生成器 | `dev/scripts/patch-nova-topn.py` | `D8687E3E84302F29A1038C7C1960C487F96E4996BC8EBBAF2F90E65BA9FCDBFF` |
| 候选合并 Lua | `rime-sandbox/lua/nova_candidates.lua` | `3D9CBD0BCA312BE924D4754A829D09B733D0D9EB2A3B451E3BEB5D147554A885` |
| prediction_filter.lua | `rime-sandbox/lua/prediction_filter.lua` | `716EC68512EEEF5A6C1BF0BCC3AD977CE9DA4C60EA73B8CA879CA653FB5C8B9E` |
| 候选合并单测 | `tests/test_nova_candidates.py` | `1E8183BC32B81B864FDD68CE974D59BD188E7096DBB8B0E97C8F5A40C38BD971` |
| 状态/失效单测 | `tests/test_engine_nova_topn_state.py` | `63732B1981A2ACB7C598F7368DCAA663D62FA30FBFF03E78C2C7B851E190114F` |
| 真实 DLL 回放器（含 --top-n） | `tests/test_engine_candidate_fusion.py` | `F0A64B161E1340072BA1E61CB2EB454FCC43601F9A2606DFABB54117D7373FAF` |
| 固定 8 例数据 | `tests/data/prediction_nova_topn.json` | `7ADF39149714E5779F9D694F0F801C071FD03EB47A0955529316D53D31735F48` |

基线（只读，未改）：`D:\VibeCoding\nova-rime-build\nova-lm\nova_lm.cc` SHA-256 `94576B2270DB3C6BA61CE4C6BFE674431BE5DE5137401816598FC2604D672FAE`；生产 `C:\Program Files\Wenshu\rime.dll` SHA-256 `980605D9E5676BA7E3DC199D0B50E6AABC8093E0F061026804224F0BDEA9828B`；模型为本地 `dev/temp/deploy-20261220/pkg-1.1.3/user/nova_lm/gpt2.gguf`（SHA-256 `B72E0C87…1708E3`）。

## 实现

### 1. native 导出（`dev/scripts/patch-nova-topn.py` 生成）

- 只改独立副本；生成器校验基线源码 SHA-256、每个替换锚点必须恰好出现一次，拒绝原地改参考仓库。
- 新配置 `nova_lm/top_candidates`，默认 **0**（旧行为不变），范围限制 0..5。
- 每次 `Apply` 开头清空 `nova_topn`、`nova_topn_input`、`nova_topn_context`、`nova_topn_start`、`nova_topn_end`、`nova_topn_history` 与 `exported_`；状态写 `nova_topn_status`：`disabled / missing_model / missing_charmap / loading / load_failed / no_tree / rewrite_failed / ok`；同时维护 `nova_lm_ready`。
- `rewrite` 成功且 `nova_tree_input == ctx->input()`、无 typo 尾巴时，从**已有** `scored`（decoder 句子 + 完整 beam 句子）中筛有限值、长度等于音节数、符合 code/fixed 字符约束的项，按原始分数降序 + 文本 tie 排序取前 N；**不重跑模型推理**。
- 输出 TSV `score\ttext\n`，附 input、当前 `nova_context/text`、history、首候选 start/end。分数沿用 native 现有池（beam 分与 `score()` 修正并不完全等价），不当作校准概率。
- 未增加异步/取消/超时机制；`Apply` 内的同步互斥推理路径不变，因此不声称解决全部卡顿。

### 2. 文枢合并（`rime-sandbox/lua/nova_candidates.lua` + `prediction_filter.lua`）

- 仅当 `prediction` 已启用、`mode == hybrid`、`strength > 0`，且 `nova_topn_status == ok`、`nova_lm_ready == 1`、`nova_topn_input == raw`、无 `nova_pins`/`nova_sel`、非 ASCII、`nova_topn_context == nova_context/text`、start/end 等于当前活动分段范围时合并；否则原样返回。
- 仅处理首候选类型为 `sentence / phrase / nova_bridge` 且覆盖活动范围的列表；`base.preedit` 必须为小写拼音/空格/撇号，拆分音节后拼回等于活动段 raw。
- 读音校验：`ReverseLookup("rime_ice")` 逐字查询读音，要求每个字包含对应音节；按字符缓存读音集合。native 同码候选若全拼读音不符则拒绝。
- 校验分数有限且非递增；最多读 5 行、去重、跳过 `prediction/guard_blocked_text`。
- 结果：**保留当前第 1 候选不动**；按 native 原始顺序把最多 3 条不同候选插入第 2 位起；已存在同文本同范围候选复用原对象；其余基础候选保持相对顺序；新候选类型 `nova_topn`、comment `Nova`、preedit/quality 继承 base。异常由调用方 `pcall` 整体回退。
- 写 `prediction/nova_added`。`prediction_filter` 原有排序与 `prediction/source`、`prediction/top` 语义不变。

### 3. 独立构建

- 构建根目录 `D:\wenshu-native-topn`，参考仓库 `D:\VibeCoding\nova-rime-build` 全程只读。
- setup 成功：Boost 1.84（仅 Regex，静态 x64）、ggml（`ggml-base/cpu/ggml.lib`）、librime `a251145d3aafa33871824a40bbec04c966bd8b56`、librime-lua `6da5d6cedb853380ed1b5b9b6979cb1a9c028353`、thirdparty `9e5bb71db1544913f8005dadc3df8439c00d08b7`、octagram `57d18b9f58e5284bd891d559f6bdd16cf60341e9`、rime-deps 校验通过。
- 本机环境修复（只影响独立副本）：Boost 1.84 `msvc.jam` 增加 MSVC 14.4 的 vcvarsall 路径分支；librime 用 `-j 2` 避免 16GB 内存下 `-j 8` 触发 C1060 编译器堆不足。最终日志含 `rime_plugins_modules: lua;nova_lm;octagram`。

## 实测结果

### 1. 固定 8 例（修前已固定，`tests/data/prediction_nova_topn.json`）

- 修前旧部署 DLL + 部署 Lua：`tests/results/topn-before.json`，**4/8**，0 错误。其中「部署 + benjishurufa」与「组合内已选部署 + benjishurufa」首选已经是「本机输入法」；无上下文时首选「本季输入法」；`benji` 目标「本机」第 2；`benjijuqing` 目标缺失、首选「本季剧情」；`benjiquanxian` 目标缺失、首选「本季权限」。
- 新 DLL + 仓库 Lua，`--top-n 0`：`tests/results/topn-after-n0.json`，4/8；与 top-n 5 对照用于隔离新 DLL 编译与仓库未部署 Lua 的影响。
- 新 DLL + 仓库 Lua，`--top-n 5`：`tests/results/topn-after.json`，**4/8**，0 错误；8 例首选与 top-n 0 **逐例相同**，新增 Nova 候选数分别为 3/3/3/3/3/3/3/2。示例：
  - `report-committed`（部署 + benjishurufa）：`本机输入法(nova)` → `本机输入发(Nova)` → `本季输入法` → `本技术入法` → …
  - `report-bare`（无上下文）：`本季输入法` → `本期输入法(Nova)` → `本期输入发(Nova)` → `本期书入法(Nova)` → …；目标「本机输入法」在基础候选第 8 位。
  - `season-control`：目标「本季节目」保持第 1；新增 `本期节目(Nova)`、`本集节目(Nova)` 等。
  - `episode-control`：首选仍「本期剧情」，目标「本集剧情」第 2。
  - `grade-control`：首选仍「本期全线」，目标「本级权限」第 6（native 池未含该目标）。
- 结论（实测）：**截图精确错误未在有模型且上下文进入模型时复现**；top-N 接入能补齐 native 评分池中基础列表没有的高分候选（如 `本机输入发`、`本季节目`），但不会改变首选，也不能让无上下文时的「本机输入法」变成首位。

### 2. 模型状态与失效（`tests/results/topn-state/`）

- `ready.json`：`nova_topn_status=ok`，输入 `benjishurufa` 有导出，切到新输入后旧导出被清空。
- `missing.json`：无模型副本 → `missing_model`，无导出，普通候选仍可输入。
- `disabled.json`：关闭 → `disabled`，无导出。
- 三个状态全部 PASS。

### 3. 既有 127 例（`v2_dev` 36 + `v2_test` 83 + `sentence_regression` 8）

同条件：新 DLL、仓库 Lua、`full`、本地 GPT-2 绝对路径、`--top 12`、每例新 session、关闭学习/用户频次/用户词典。

- `--top-n 0`（`tests/results/topn-127-before.json`）：ok 127/127，Top-1 **125/127 = 98.4%**，MRR 0.992126，平均 182.0 ms，来源 msime 12 / nova 17 / rime 98。
- `--top-n 5`（`tests/results/topn-127-after.json`）：ok 126/127，Top-1 125/126 = 98.41%（按 127 例为 125/127），MRR 0.992063，平均 188.9 ms，来源 msime 12 / nova 17 / rime 97。
- 逐例对照：**126 个完成例的首选文本、目标名次、来源、错误均与 top-n 0 相同**；唯一差异 `v2-012`：插入的 Nova 候选把原本位于首页第 8 位的上下文词「遥知」挤到第 2 页，评测脚本的首页上下文提交因此失败（`context commit failed: '遥知' not in candidates`）。
- 127 例中 101 例在前 12 候选出现 Nova 候选：1 条 17 例、2 条 31 例、3 条 53 例、0 条 26 例；102 例有原先前 12 的基础候选被挤出前 12（多为低名次单字）。
- 该 98.4% 与历史记录的 96.1%/96.9% 运行条件不同（本轮模型绝对路径、仓库 Lua 含 `9bae27d`、未部署新 DLL），**不可直接混用或归因**。

### 4. 诊断 12 + 融合留出 8（20 例）

- `--top-n 0`（`topn-diag20-n0.json`）：ok 20/20，Top-1 19/20 = 95%，MRR 0.975。
- `--top-n 5`（`topn-diag20-n5.json`）：ok 20/20，Top-1 19/20 = 95%，MRR 0.9667。
- 唯一名次变化：`report-whole` 目标「终止和发送」由第 2 降为第 3；新增 `中止合法送(Nova)`、`中智合发送(Nova)` 分别位于第 2、4 位，首选「种植和发送」不变。

### 5. 其它回归（新 DLL + 仓库 Lua）

- `tests/test_engine_selected_context.py`：**19/19**（`tests/results/topn-selected-context.json`；未开启 top-N，仅验证分段上下文在新 DLL 上无回归）。
- `tests/test_nova_candidates.py`：PASS（真实 rime.dll 的 Lua 运行时 + mock ReverseLookup/ctx，覆盖排序/身份/去重、input/context/range、stale/loading/missing、pins/special/ASCII、分数校验、读音拒绝、blocked、已选后缀、最多 3 条）。
- `tests/test_prediction_filter.py`：PASS（原有全部用例）；`tests/test_predict_filter.py`：PASS 21 例。
- `test_nova_weight.py`、`test_nova_context.py`、`test_nova_bridge_words.py`、`test_nova_bridge_page.py`、`test_nova_paging.py`、`test_num_live_digit.py`、`test_num_live_commit.py`：全部 PASS（数字 Enter 为上一轮未提交源码，仅回归，未部署）。

### 6. 按键延迟（`bench_key_latency.py`，`full`，仓库 Lua，repeat 4，188 键）

| 轮次 | topn=0 均值/P95 | topn=5 均值/P95 | 内存占用（at_go） |
|---|---|---|---|
| 第 1 对（缓存前） | 34.00 / 63.46 ms | 35.21 / 68.62 ms | 63.03% → 62.82% |
| 第 2 对（字符读音缓存后） | 34.74 / 66.04 ms | 35.82 / 69.98 ms | 65.06% → 65.63% |

- 接入 Top-N 合并的可见开销约 **+1.1~1.2 ms 均值、P95 +4~5 ms**；环境内存占用逐轮波动，属单机短测，未做 72% 内存压力复测，不构成卡顿修复结论。

## 已知问题与边界

- **候选来源与原生的差异（源码推断）**：原生 `nova_sentences.lua`（`D:\VibeCoding\nova-macos-study\nova-schema\lua\nova_sentences.lua:1604-1617`）在首选整句后补的是词频 beam 的词典词路径（最多 `EXTRA=5` 条），不是 GPT-2 `scored` 池；本轮导出的是后者，因此会出现「跪来」「闺来」「中止合法送」「本机输入发」等不常见单字替换。这是 GPT-2 原始分数的头部，不是校准概率，也未设概率阈值。
- **首页挤出**：网格收起页 9 项；插入最多 3 条后基础候选第 7-9 位会被挤到下一页（127 例中 `v2-012` 因此使评测的首页提交失败，诊断集 1 例目标名次 2→3）。这是「把 Nova 候选插到前面」的直接代价，翻页仍可找到原候选。
- **未解决**：Nova 时常不响应、模型缺失/加载失败（本机 `%APPDATA%\Wenshu\nova_lm\gpt2.gguf` 与共享目录路径均缺文件，仅证明路径缺失，不代表运行中进程内存状态）、同步推理卡顿、TSF 真实宿主视觉验收、干净 VM。
- 生产仍为旧 DLL `980605D9…` 与旧 Lua；新 DLL 的 `nova_lm/top_candidates` 默认 0，需在方案配置显式设 5 才会导出。**本轮未部署**。

## 下一步（需用户确认）

1. 若要上线：备份后成套部署新 `rime.dll` + `nova_candidates.lua` + `prediction_filter.lua` + `nova_lm/top_candidates: 5`，并解决 `gpt2.gguf` 在用户/共享目录的缺失；随后做真实 TSF 验收。
2. 若嫌新增候选生僻：把导出改为（或补充）原生 `nova_sentences` 同源的词频 beam 整句，或导出 native softmax 份额并按阈值筛选「高概率」；本轮未擅自改判定标准。

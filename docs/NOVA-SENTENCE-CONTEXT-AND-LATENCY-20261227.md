# Nova 整句上下文 + 卡顿优化（2026-12-27）

## 结论

- **已实测（部署后）**：Nova GPT-2 的左上下文现在真正由 `nova_context.lua` 控制；输入「今天天气很好，我们去公园.」后开始新句并输入「我们」，再打 `qu`，真实 `rime.dll` 读到的 `nova_context/text` 为 `今天天气很好，我们去公园.我们`（上一整句 + 当前片段），且 `nova_lm_history` 被 C++ 钩子消费清空。旧部署 `nova_lm/debug: false` 时该钩子被忽略，Lua 写入的上下文不会进入 GPT-2。
- **已实测（留出集）**：部署后的整句上下文 + 水杉 hybrid + Nova 全链在 119 例自建留出集上 Top-1 **113/119 = 95.0%**，MRR **0.9748**，Hit@N **100%**；其中 `v2_dev` 36/36 = 100%，`v2_test` 77/83 = 92.8%。beam 40 / 20 / 12 三组在 119 例上的逐例 Top-1 与名次完全一致。
- **已实测（卡顿）**：同一台机器、真实 `rime.dll`、临时 profile 副本、每键 keydown+keyup 各一次：`jintiantianqihenhao` 总耗时 988.7 → 762.9 ms（**-22.8%**），`womenyiqiqugongyuanwanba` 1134.8 → 777.6 ms（**-31.5%**），这两串的最大单键耗时分别 114.1 → 80.1 ms、111.4 → 67.0 ms。主要收益来自 `nova_lm/beam: 40 → 12`；整句上下文本身未造成可观测回归。
- **已部署**：已同步 `%APPDATA%\Wenshu` 的 Lua、custom 与编译 schema，并重启 `WenshuServer`（PID 11752，2026-12-27 12:11:36 启动）。旧文件备份在 `<C:/Users/SeanWang/AppData/Roaming/Wenshu/backup/nova-sentence-20261227-121128>`。
- **范围声明**：95.0% 是自建 119 例、当前模型与参数下的实测结果，不是“任意测试集 90%”保证；本轮验证是引擎 API 级回放，未做真实 Windows TSF 输入框的视觉验收。

## 根因与改动

### 1. 上下文钩子此前实际未生效

- `D:\VibeCoding\nova-rime-build\nova-lm\nova_lm.cc:427` 读取 `nova_lm/debug` 到 `debug_`；`:540-550` 仅在 `debug_` 为真时读取 `nova_lm_history` 并覆盖内部 `history_`，随后 `prepare(*m)`。
- 旧 `rime_ice.custom.yaml` 把 `nova_lm/debug` 设为 `false`，因此 Lua 写入的 `nova_lm_history` 被 C++ 忽略，GPT-2 只使用内部 `history_` 的最后 `context=30` 个字符。
- 现在设为 `nova_lm/debug: true`（`rime-sandbox/rime_ice.custom.yaml:90`），让 Lua 上下文进入 GPT-2。C++ 的 debug 日志另由 `%APPDATA%\Wenshu\nova_lm\debug.on` 控制（`nova_lm.cc:283-285`），本机已核对 **不存在** `debug.on`，所以不会产生 `debug.log`。

### 2. `nova_context.lua` 改为整句上下文

- `rime-sandbox/lua/nova_context.lua:61-126` 重写分句：句末标点 `。！？!?；;…`、句末英文句点与空白才切断；逗号、顿号、冒号、引号与小数（如 `3.14`）保留在同一句。
- `:137-180` 从 `commit_history` 最新记录往前取尾部，跳过 `thru` / `raw`，按「最近两个句子片段」拼接，即 **当前未完成片段 + 上一整句**；受 `nova_lm/context` 字数预算约束，超出时只保留尾部。
- `:184-205` 同时写出 `nova_lm_history`（给 C++ GPT-2）和 `nova_context/text`（给水杉预测与 `nova_weight`）；`-` 仍表示空上下文。
- 配置：`nova_lm/context: 96`（原 30，`rime_ice.custom.yaml:98`），`nova_lm/beam: 12`（原 40，`:96`）；96 字足够容纳典型整句，若单句+当前片段超过 96 字则按预算保留尾部。

### 3. 部署脚本同步与滤镜顺序修复

- 旧 `patch-build-schema.ps1` 只同步少数硬编码标量，且不重排滤镜；实测旧部署的 `nova_badge` 排在 `prediction_filter` 之前，线上 `nova_lm/beam`、`context`、`debug` 也可能与 custom 漂移。
- `patch-build-schema.ps1:373-432` 现在解析 custom 中 `nova_lm` / `nova_context` / `prediction` / `nova_bridge` / `nova_weight` / `radical_lookup` / `melt_eng` / `phrase_first` / `menu` 的标量键并写回编译 schema；`:434-478` 以 custom 的 `engine/filters` 为唯一顺序来源重写编译列表；`:537-562` 在 `VERIFY` 中逐键校验并比对滤镜顺序。
- 部署后生效链为：`nova_bridge → nova_context → prediction_capture → nova_lm_filter → nova_weight → prediction_filter → wenshu_pin → nova_badge → nova_probe → menu_filter → grid_guard → u_fallback`（`nova_badge` 在 `prediction_filter` 之后，可读到最新的来源属性）。

### 4. 卡顿参数

- 保持 Nova 全组件启用（bridge/context/lm/weight/repick/entity/user_freq/prediction 均未关闭），只降低 `nova_lm/beam`。
- 留出集 119 例在 beam 40/20/12 下逐例 Top-1 与名次完全一致；回放平均耗时 200.9 / 180.5 / 167.9 ms，P95 356.6 / 316.8 / 304.7 ms，因此选 beam 12。

## 验证与数据

### 功能验证（已实测）

- `python -X utf8 tests\test_nova_context.py "C:\Program Files\Wenshu\rime.dll"`：PASS，覆盖空历史、无标点、逗号不截断、上句+当前、多句、空格、后置引号、连续句末标点、小数、`thru`/`raw`、字数尾部截断。
- `python -X utf8 tests\test_engine_sentence_context.py`：PASS（真实 `rime.dll` + 真实提交历史）：
  - `previous_sentence='今天天气很好，我们去公园.'`
  - `context='今天天气很好，我们去公园.我们'`
  - `candidates=['去', '区', '取', '曲', '屈', '娶']`
  - `nova_lm_history_after_apply=''`（C++ 已消费）
- `python -X utf8 tests\test_engine_context.py --prepare` 后执行引擎测试：PASS（无上文 `ge` 与上文「一」+ `ge` 均符合既有预期）。
- 回归：`test_prediction_filter.py`、`test_nova_weight.py`、`test_predict_filter.py`、`test_nova_badge_prob.py`、`bench_prediction_holdout.py --self-test` 全部 PASS；`patch-build-schema.ps1` 二次运行 `VERIFY OK`。

### 留出集质量（已实测，部署后）

脚本：`tests/bench_prediction_holdout.py --datasets v2_dev,v2_test --variants full`；最终结果文件 `<D:/VibeCoding/微信输入法逆向/output/nova-sentence-20261227/deployed_final.json>`。

| 配置 | v2_dev | v2_test | 合计 Top-1 | MRR | 回放平均 ms |
|---|---:|---:|---:|---:|---:|
| beam 40 + 整句上下文 | 36/36（100%） | 77/83（92.8%） | 113/119（95.0%） | 0.9748 | 200.9 |
| beam 20 + 整句上下文 | 36/36（100%） | 77/83（92.8%） | 113/119（95.0%） | 0.9748 | 180.5 |
| beam 12 + 整句上下文 | 36/36（100%） | 77/83（92.8%） | 113/119（95.0%） | 0.9748 | 167.9 |
| 部署后 live 副本（beam 12） | 36/36（100%） | 77/83（92.8%） | 113/119（95.0%） | 0.9748 | 172.1 |

说明：这 119 例的上下文较短且多数不含句末标点，因此整句上下文修复没有改变这些样例的名次；质量保持 95.0%（MRR/Hit@N 不变），未把上下文机制修复误报成准确率提升。

### 卡顿（已实测）

同一脚本、真实 `rime.dll` 与临时 profile 副本，每键发送 keydown+keyup，序列长度 4 / 19 / 24 键：

| 序列 | 部署前总 ms | 部署后总 ms | 变化 | 部署前最大单键 ms | 部署后最大单键 ms |
|---|---:|---:|---:|---:|---:|
| `dazi` | 178.4 | 169.0 | -5.3% | 88.4 | 83.0 |
| `jintiantianqihenhao` | 988.7 | 762.9 | -22.8% | 114.1 | 80.1 |
| `womenyiqiqugongyuanwanba` | 1134.8 | 777.6 | -31.5% | 111.4 | 67.0 |

详细原始数值见 `<D:/VibeCoding/微信输入法逆向/output/nova-sentence-20261227/perf-summary.txt>`。

## 部署与回滚

- 备份：`<C:/Users/SeanWang/AppData/Roaming/Wenshu/backup/nova-sentence-20261227-121128>`（旧 custom、旧 build schema、旧 `nova_context.lua`、旧 `prediction_filter.lua`）。
- 同步文件：
  - `%APPDATA%\Wenshu\lua\nova_context.lua` SHA-256 `5359DEB89383BA580AAEB93D20EE51CF03B92B1D182E51065E53DDE70990D9D1`
  - `%APPDATA%\Wenshu\lua\prediction_filter.lua` SHA-256 `D3090C8CFF7CD68D30B00DEBB3D65D8B6AF7039E0A5C3E36362A4198514699C4`
  - `%APPDATA%\Wenshu\rime_ice.custom.yaml` SHA-256 `75D3D823C292E12C0A35720FB90F597FC1F0477A88D47305E74BEA62E5B882EC`
  - `%APPDATA%\Wenshu\build\rime_ice.schema.yaml` 经 `patch-build-schema.ps1` 更新，`VERIFY OK`
- 重启：停止旧 `WenshuServer` 后通过 `Win32_Process.Create` 启动新进程（PID 11752，12:11:36），未改动注册表、方案、用户词库或 `Program Files` 二进制。
- 体验方式：中文模式下先上屏一句带标点的文本（如 `今天天气很好，我们去公园。`），继续输入下一句开头，再打目标词；候选预测会基于上一整句 + 当前片段工作。长串拼音的候选刷新延迟已按上表降低。
- 回滚：将备份的 4 个文件复制回 `%APPDATA%\Wenshu` 对应路径并重启 `WenshuServer`。

## 限制与待验证

- 95.0% 与 92.8% 是 119 例自建留出集的结果，不是“任意测试集 90%”保证；泛化到真实用户与更多领域仍需独立带标注评测。
- 本轮为引擎 API 级回放（真实 `rime.dll`、真实模型与临时 profile 副本），不是 Windows TSF 真宿主视觉验收；桌面真实输入体验仍需用户确认。
- 复用现有 C++ `nova_lm/debug` 钩子而未重编 `rime.dll`；C++ 该分支会忽略空格/制表/换行，因此 `nova_lm_history` 传入 GPT-2 时空白被剥离，但 `nova_context/text` 保留标点与空白供水杉预测和 `nova_weight` 使用。
- `nova_lm/context: 96` 为字符预算；若当前片段 + 上一整句合计超过 96 字，会按尾部截断。
- 未重打 1.1.4 安装包；本次是 `%APPDATA%\Wenshu` 热部署与仓库源码提交。

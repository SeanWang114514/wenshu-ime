# Nova / GPT-2 组合内选词上下文修复

日期：2027-01-01（回放始于 2026-12-31，证据目录沿用启动日期）。

## 结论与交付范围

已修复一类通用的分段/上下文协议错误，不是为「有 + dian → 点」添加特判，也没有替换、训练或重新下载模型。第一阶段仅源码与隔离回归；用户随后确认继续，四个 Lua 已于 2027-01-01 00:34 部署。**部署版隔离回放 19/19 通过，但真实 TSF 完整验收被用户按 Escape 中止；没有提交、推送或重打安装包。**

用户截图的精确候选「电、点」尚未在相同完整宿主上下文复现。同会话已经上屏「有」再输入 `dian`，旧版也能以「点」为首位。真正复现的故障发生于另一条常用路径：输入 `youdian`，光标移至 `you` 后，先选定「有」，再为剩余 `dian` 选词。旧版会把「堤岸」置首，实际引擎提交「有堤岸」。这证明链路存在问题，但不能仅凭截图断言它是当时唯一的原因。

## 已实测的故障链与对应修复

1. **上下文遗漏组合内已选前缀。** `nova_context.lua` 只扫描 `commit_history`，尚未上屏的「有」没有传入模型；实测 `nova_context/text='-'`。新增 `composition_context.lua`，从 Rime 真实分段读取活动范围，并仅提取其左侧连续、状态为 `kSelected/kConfirmed` 的候选文本。`nova_context` 将其追加在已上屏历史之后，共用原有句界与 96 字预算。未确认猜测、右侧文字不作为前文，未读取宿主窗口的私有文本。
2. **桥接缓存只认原始键串，不认活动分段。** 从整串选词切换到尾部选词时，`ctx.input` 仍是 `youdian`，旧 `same_input` 分支复用范围 `0:7` 的整串树，而当前候选范围已变为 `3:7`。修复缓存签名纳入活动范围，只对活动拼音建树，将树/分组的局部偏移转换回原始输入偏移，生成候选也保持活动范围；不会重新改写已选前缀。
3. **C++ 仍携带上一分段的同长度候选。** 仅修复上面两项时，新增反例 `dengji → 选「等」→ ji` 曾变为「等等」（原始证据保留于 `regression-after.json`，不是最终结果）。分段切换时现通过引擎既有 `nova_redecode=from:to:input` 协议使旧句子 carry 失效；最终恢复「等级」。本轮没有改动或重编 `rime.dll`。
4. **后置神经重排跳过所有尾部候选。** `prediction_filter.lua` 曾要求候选必须覆盖 `0..#raw`，选定前缀后返回 `no_candidates`。现按活动分段做等范围收集、基准恢复和评分；其它范围候选不混排，候选文本/范围不被神经层改写。最终这些场景均为 `prediction/status=ok`。

这些结论同时有源码与真实 `rime.dll` API 回放支持。并非仅根据 mock 分数推断 GPT-2 输出。

## 机制回放结果

方法：每例新建 Rime session；ASCII 临时 profile 来自本机只读副本，排除用户学习库/词频；关闭 `nova_lm/learn`、`nova_lm/user_freq`、`translator/enable_user_dict`。修复前用已部署 Lua 副本，修复后用仓库 Lua；相同 DLL、模型、方案参数、词典来源。新测试发送按下/抬起事件，核验按下被接受，记录预编辑、候选、属性与最终引擎提交。

判定标准：前文必须精确匹配「已上屏历史 + 已选前缀」，GPT-2 就绪，树必须局限于活动分段，后置重排状态为 `ok`，首候选与提交符合预先给定目标；新会话不得继承上一会话的前缀。

`tests/test_engine_selected_context.py` 的 8 组「已上屏 vs 组合内已选」对照、2 组「已上屏历史 + 组合内已选」与 1 项新会话隔离，共 **19 项检查：旧版 9/19，修复后 19/19**。这是机制检查通过数，**不是准确率从 47% 提升到 100%**。

下表为「组合内已选」的最终结果；方括号表示已选但尚未上屏，最后一列只列本次引擎提交，不包含之前已经上屏的历史。

| 输入/历史 | 模型左上下文 | 修复前前五候选 | 修复后前五候选 | 修复后引擎提交 |
|---|---|---|---|---|
| `[有] + dian` | 有 | 堤岸 / 蒂安 / 迪安 / 点 / · | 点 / 蒂安 / 堤岸 / 电 / · | 有点 |
| `[停] + dian` | 停 | 电 / 堤岸 / 蒂安 / 迪安 / 点 | 电 / 点 / 迪安 / 蒂安 / 堤岸 | 停电 |
| `[唱] + ge` | 唱 | 歌 / 个 / 哥 / 各 / 格 | 歌 / 个 / 哥 / 各 / 革 | 唱歌 |
| `[一] + ge` | 一 | 个 / 哥 / 各 / 格 / 歌 | 个 / 哥 / 格 / 各 / 歌 | 一个 |
| `[等] + ji` | 等 | 级 / 技 / 基 / 集 / 几 | 级 / 技 / 几 / 机 / 基 | 等级 |
| `[老] + shi` | 老 | 师 / 式 / 是 / 时 / 事 | 师 / 是 / 实 / 式 / 时 | 老师 |
| `[事] + shi` | 事 | 实 / 史 / 是 / 时 / 事 | 实 / 是 / 事 / 时 / 史 | 事实 |
| `[开] + hui` | 开 | 会 / 回 / 挥 / 灰 / 慧 | 会 / 回 / 挥 / 灰 / 辉 | 开会 |
| 电池 + `[还有] + dian` | 电池还有 | 堤岸 / 蒂安 / 迪安 / 点 / · | 电 / 堤岸 / 蒂安 / 点 / 迪安 | 还有电 |
| 这个菜 + `[有] + dian` | 这个菜有 | 堤岸 / 蒂安 / 迪安 / 点 / · | 点 / 蒂安 / 电 / 堤岸 / · | 有点 |

「停电」「电池还有电」是必要负对照，验证没有把 `dian` 一律改成「点」。仍可看到「蒂安/堤岸」出现在部分后续候选中，不能声称所有候选均为常用搭配。

## 既有回归与不确定性

- 既有 127 例（`v2_dev` 36、`v2_test` 83、`sentence_regression` 8），同条件前后均为 **122/127 = 96.1%**，MRR 0.980315、Hit@N 100%，0 执行错误；逐例目标名次、首选命中、来源与保存的有序前 12 候选差异均为 **0**。这只能证明这些非分段样例没有回退，不是独立泛化评测。
- 与旧报告 123/127 = 96.9% 不同：本轮关闭学习、用户频次和用户词典等运行条件；没有进一步拆分因素归因。不得混用两次数字，也不能将历史数值差异说成本次修复导致。以本轮同条件前后均 122/127 为准。
- 前后目标串 API 耗时均值 189.0 / 197.4 ms，系统负载未受控；不据此声称性能提升或卡顿已消除。本轮未重做 72% 内存压力试验。
- 9 个 Lua 单测脚本及 benchmark self-test 通过；包含新增的已选前缀、混合范围、基准补回、光标中间范围、缓存分段失效检查。真实引擎整句上下文与翻页测试也通过。
- 第一轮 `prediction_context_contrasts.json` 的 19 例诊断中有些目标上文未出现在可选页，导致各变体有效分母不同；`before.json` 只作探索，不能拿其 83.3% 做准确率比较。没有修改目标或删掉失败结果来刷通过率。
- 未验证 Windows TSF 真宿主的这次问题、粘贴/失焦/光标移至旧文等路径；本补丁不会凭空读取编辑器里已存在但不在 Rime 会话内的文字。截图原始会话缺少完整模型前文与候选快照，不能证明当时必然命中本故障链。

## 证据位置与复现

原始证据根目录：`D:\VibeCoding\微信输入法逆向\output\gpt2-context-20261231\`。

- `selection-before-v2.json` / `.log`：最终 19 项用例的旧版对照，9/19。
- `selection-final-v2.json` / `.log`：最终补丁的 19 项完整输入、上下文、候选顺序、树范围与引擎提交，19/19。
- `regression-after.json`：中间修复版本的「等等」反例，已被最终 `nova_redecode` 修正，不能当作最终验收。
- `full-regression-before.json` / `.log`、`full-regression.json` / `.md` / `.log`：同条件既有 127 例前后回放。
- `full-regression-parity.json`：127 例逐项比较，`differences=[]`。
- `unit-tests.log`：9 个 Lua 脚本与 benchmark self-test 的最终通过记录。
- `production-hashes-final.json` / `production-process-final.json`：本轮结束时生产文件摘要与服务器进程，生产 Lua 仍为旧版。
- 早期探索保留：`selected-before.json`、`selected-after.json`、`before.json` / `.md`；最终验收只以上述 `selection-*-v2` 和 `full-regression*` 为准。

```powershell
cd D:\VibeCoding\wenshu-ime
python -X utf8 tests\test_engine_selected_context.py --lua-source deployed --out tests\results\selected_before.json
python -X utf8 tests\test_engine_selected_context.py --out tests\results\selected_after.json
```

旧版 127 例对照通过临时导入 `bench_prediction_holdout` 并把父进程 `overlay_repo_lua` 设为空操作，随后以同一 `--datasets v2_dev,v2_test,sentence_regression --variants full` 和上述三个关闭项运行；没有改变 benchmark 源码或修改生产 profile。默认 benchmark 则覆盖仓库 Lua，得到修复后回放。结果 JSON 的通用模板仍写「叠加仓库 Lua」，因此旧版对照的该模板说明不适用，以本段和执行方式为准。

基线：仓库 HEAD `b85facba0150e1468d8c76ea0b3610e5b6f29dc4`，原有 UI / 1.1.7 未提交改动保留。

本轮复用的引擎与模型摘要：

| 文件 | SHA-256 |
|---|---|
| `C:\Program Files\Wenshu\rime.dll` | `980605d9e5676ba7e3dc199d0b50e6aabc8093e0f061026804224f0bdea9828b` |
| `nova_lm/gpt2.gguf` | `b72e0c8728e05454677373c700aba7860c8595c589d73b39683e3de2671708e3` |
| `nova_lm/charmap.tsv` | `dd2acac0bbf15361653be94d6fe74736f38ed365702b1d7b799167b3366e77a6` |

部署必须成套同步 `composition_context.lua`、`nova_context.lua`、`nova_bridge.lua`、`prediction_filter.lua`，不能漏掉新的公共模块；第一阶段尚未部署，后续执行记录如下。

## 后续部署记录（2027-01-01）

- 已部署：00:34 四文件摘要与 `selection-final-v2.json` 验证版本一致；原有 custom、编译 schema、GPT-2、码表、DLL 五项摘要不变；服务器旧 PID 6220 退出，新 PID 26704，路径 `C:\Program Files\Wenshu\WenshuServer.exe`，启动 00:34:11。
- 备份：`C:\Users\SeanWang\AppData\Roaming\Wenshu\backup\composition-context-20270101-003410\`。需要回滚时恢复其中三份旧 Lua，新的 `composition_context.lua` 原先不存在；备份清单记录了该事实。部署脚本位于调研目录 `dev/deploy_composition_context.ps1`。
- 部署证据目录：`D:\VibeCoding\微信输入法逆向\output\gpt2-context-deploy-20270101\`。`deployment.json` 保存部署及保护文件摘要；`deployed-engine.json/.log` 为只使用部署 Lua 副本的隔离回放，19/19 检查通过。
- 桌面观察：独立 Notepad 中 `y/o/u` 逐键能够显示中文候选，`you` 首选「有」。后续出现人工干预，工具最终明确提示用户用物理 Escape 中止 Computer Use。已停止桌面输入，未完成真实「有点/停电/等级」上屏验收；API 通过不等于这项通过。
- 未提交、未推送，未改注册表/方案或直接编辑真实用户词库，未重新下载模型。原始截图精确场景、旧文前文获取及高内存体感仍待验证。

# Nova 生僻候选：相邻换位误拼的词典纠错修复

日期：2027-01-01。状态：源码及隔离引擎验证；未部署、未重启生产输入法、未提交推送。

## 已复现的根因

截图输入为 `jianteiban`（`jian tei ban`），不是「剪贴板」的标准拼音 `jiantieban`（`jian tie ban`）。目标「剪贴板」由截图语境推定，不把本次局部修复当作所有生僻词问题已解决。

真实 DLL API 回放、固定上文「我想把手机的验证码和」得到：

| 层级 | 结果 |
|---|---|
| 不启用神经层 | 首候选「见忒半」，目标「剪贴板」缺失 |
| 启用 GPT-2，进入模型的上下文为上述前文 | 首候选「剪忒半」，目标仍缺失 |
| native 改写前树 | `jmtzbj / 见忒半` |
| native 改写后树 | `jmtzbj / 剪忒半` |
| 神经重排的候选分数（非 native 分数） | 「见忒半」-34.8271，「剪忒半」-32.6618 |
| 正确输入 `jiantieban` | 原链首选已经是「剪贴板」 |

证据：`tests/results/typo-before-baseline.json`、`typo-before-full-native.json`；后者使用独立构建 DLL，只用于分层观察。最终同条件开关对照使用现有生产 DLL，见下文。

结论：本例是**纠错候选覆盖缺失 + GPT-2 在错误音节约束下继续换字**，不是仅靠调整 GPT-2 权重可解决。即使把「剪忒半」改回「见忒半」，目标仍不在候选池。没有启用或部署上轮 raw Top-N；它不是此次截图的原因。

## 实现（不含词语特判）

- 新增 `rime-sandbox/lua/pinyin_correction.lua`，由 `prediction_filter.lua` 在原排序结束后调用。
- 只在已捕获同一输入/活动区间的 `sentence` 基准，且当前首选仍为覆盖活动区间的 `sentence`、活动段位于输入末尾、光标不在中间时尝试。无完整 `phrase/custom_phrase/user_phrase` 支持才进入查询；固定段、焦点块、ASCII、数字、功能输入等不进入。
- 仅搜索**一次相邻字母换位**；输入长度 5–18，每次至多 17 个拼写；每次词典查询只检查前 16 项。只接纳覆盖全部新拼写、2–6 汉字、非 sentence/completion 的 `phrase`。
- 要求候选预编辑音节拼接与纠正拼写完全一致，且 `ReverseLookup("rime_ice")` 逐字读音吻合。拒绝模糊音、简拼补全、部分词或临时造句。
- 只有一个拼写找到合格词时才采用；多个拼写都可解释则**不自动改写**，不按未经校准的 quality/logprob 强行猜选。词典异常时保留原候选。
- 新候选类型 `pinyin_correction`，范围为原始活动拼音范围，保留原始预编辑；注释明确为 `纠错→jiantieban` 等。最终来源 `prediction/source=dictionary`，状态 `corrected`，`prediction/correction` 记录拼写，不冒充 GPT-2 预测或原拼写精确同音候选。
- 原有候选对象和相对顺序保留，纠正词作为新增首位；不会删除「忒」等合法读法。此策略会占用一个首页槽位，后续候选可能顺延至下一页。
- 查询缓存只存文本/拼写等普通数据，不保存 Candidate；签名包含 raw、活动范围和基准文本；不额外调用 GPT-2 或神经重排模型。
- 可通过 `prediction/transpose_correction: false` 关闭（默认 true）；`prediction/enabled=false`、mode=off 或 strength=0 同样不启用。只改源码和隔离副本，未写入生产方案。

## 固定样本与最终结果

全部最终开关对照：同一个现有 DLL `C:/Program Files/Wenshu/rime.dll`，SHA-256 `980605D9E5676BA7E3DC199D0B50E6AABC8093E0F061026804224F0BDEA9828B`；同一仓库 Lua、本地 GPT-2、top_candidates=0、关闭学习/用户词频/用户词典；仅 `prediction/transpose_correction` 开关不同。临时 profile 位于 ASCII TEMP，APPDATA/LOCALAPPDATA 隔离。

### 修复前固定的 18 例

数据 `tests/data/prediction_typo_support.json`，结果 `tests/results/typo-support-final-off.json` / `typo-support-final-on.json`。

| 输入/上下文 | 开关关闭的默认结果 | 开关开启的默认上屏 |
|---|---|---|
| 无上下文 `jianteiban` | 见忒半 | 剪贴板 |
| 我想把手机的验证码和 + `jianteiban` | 剪忒半 | 剪贴板 |
| 组合内已选「复制到」+ `jianteiban` | 简忒半 | 复制到剪贴板 |
| `ruanjain` | 软件爱你 | 软件 |
| `shurfua` | 输入伏案 | 输入法 |
| `jisunaji` | 激素哪几 | 计算机 |
| `wenjain` | 文件爱你 | 文件 |

其余 11 项（正确拼音及「忒」「忒好」「楠木」「铁板」「键盘」）不变。完整默认上屏 **11/18 → 18/18**，两组均 0 回放错误；无单词白名单。

### 实现后、首次运行前固定的新增 16 例

数据 `tests/data/prediction_typo_holdout.json`，目标未随结果修改；结果 `typo-holdout-final-off.json` / `typo-holdout-final-on.json`。

- 完整默认上屏 **12/16 → 14/16**，0 回放错误；`jianpna → 键盘`、`liulnaqi → 浏览器` 从错误整句得到纠正。其余已正确例未退化，包括「张三」「饕餮」「多态性」「我想吃饭」。
- 两条未解决：`shujkuu` 当前选中「数据库」后仍剩 `u`（预编辑 `数据库u`）；`shouij` 选中「时候」后仍剩 `ij`（预编辑 `时候ij`）。当前规则保护部分词，不接管这两条。**未完整上屏，不计为通过**。
- 改进回放器：记录 `final_preedit` / `partial_selection`。选了部分候选但没有提交不再误报为引擎提交失败；即使目标文字排第 1，仍把该例 `top1` 设为 false，不能用文字命中掩盖残余拼音。

### 模型缺失、单测和活动分段

- `tests/results/typo-no-model-final.json`：关闭 GPT-2，并把神经重排模型指向不存在的临时路径，纠错仍 **18/18**。这是词典回退，不是宣称模型正常。
- `tests/test_pinyin_correction.py`：真实 DLL Lua runtime + mock 词典，验证一次换位、完整范围、读音、原候选身份、查询预算与缓存、多个拼写歧义时不处理、固定段/ASCII/完整词/用户词/特殊类型保护、组合内尾部范围，PASS。
- `tests/test_prediction_filter.py` 新增第 38 组：无模型的词典回退、关闭/零强度不启用、异常原序返回、空输入清理属性与来源不误标 Nova，全部 PASS。
- 其它 `nova_candidates / nova_bridge_words / nova_bridge_page / nova_context / nova_weight / predict_filter / num_live_digit / num_live_commit` 全部 PASS，见 `tests/results/typo-unit-tests.log`。翻页实测 PASS；`tests/results/typo-selected-final.json`：分段回归 **19/19**。

## 延迟、旧集与限制

- 同一独立 DLL（非生产 DLL）、同一 Lua、repeat=4（188 键）、无合成内存压力，仅切换纠错：关闭均值 34.28ms / P95 65.22ms；开启均值 37.50ms / P95 67.26ms；启动时物理内存占用 60.37% / 59.78%。证据 `tests/results/typo-latency-false.json` / `typo-latency-true.json`。均值增加约 **3.22ms**，不是零成本，也不是卡顿修复结论。
- 首批真实模型测试曾因系统提交余量约 0.8GB 出现 `ggml ... failed to allocate buffer ... 133087040` 并退出。未关闭用户应用、未改页面文件；后续同生产 DLL 回放成功。物理内存占用比例不能单独解释提交额度不足；本轮未修 native OOM 行为。
- 这只是相邻换位误拼的保守通用修复，不覆盖所有生僻候选、任意错拼、缺字、多字、简拼或无法完整词典匹配的输入，不承诺任意测试集准确率。
- 没有训练、下载模型或修改 native 引擎；不需要上轮实验 DLL。生产用户/共享路径缺模型问题、真实 TSF GUI 和长时间/高内存体感仍待验证。
- 旧集最终同生产 DLL 对照 `tests/results/typo-147-final.json` / `typo-147-control.json`：纠错关闭/开启均 **143/147**（147/147 完成、0 错误），MRR 均 0.982993；逐例候选顺序及注释、目标名次、Top-1、来源、错误 **0 差异**。其中旧 127 例为 125/127，诊断 12 例 11/12、融合留出 8 例 7/8。`holdout-confirm`「确认和提交」在当前生产 DLL 两组都未命中，与上一轮独立 DLL 的结果不同，不归因为本次纠错、不混用历史数字。
- 初次 147 对照运行曾在切换数据集时终止、未产出完成 JSON；随后完整重跑成功，保存成功批次 JSON 和 `.log`，不采用中途批次。初始失败未保存完整回显，不能确定是否同一个内存分配问题。

## 复现命令

```powershell
python -X utf8 tests/test_engine_candidate_fusion.py --gpt2 dev/temp/deploy-20261220/pkg-1.1.3/user/nova_lm/gpt2.gguf --dataset tests/data/prediction_typo_support.json --lua-source repo --no-correction --out tests/results/typo-support-final-off.json
python -X utf8 tests/test_engine_candidate_fusion.py --gpt2 dev/temp/deploy-20261220/pkg-1.1.3/user/nova_lm/gpt2.gguf --dataset tests/data/prediction_typo_support.json --lua-source repo --out tests/results/typo-support-final-on.json
python -X utf8 tests/test_pinyin_correction.py "C:/Program Files/Wenshu/rime.dll"
python -X utf8 tests/test_prediction_filter.py "C:/Program Files/Wenshu/rime.dll"
```

工程现有数字 Enter、图标草稿和上轮 Top-N 未提交工作均保留，未将它们发布。安装目录和生产 Lua 未变。

## 交付与部署边界

- 本次逻辑变动为新增 `pinyin_correction.lua`、接入 `prediction_filter.lua`、新增两份测试数据及单测/回放器改进。没有换 DLL；参考仓库与本地 GPT-2 只读。
- 生产 `prediction_filter.lua` 摘要仍 `2C40BBA322125C4167F40730EB29544362066E1FB6CBD071BFD35F5BA71BD1AE`，`pinyin_correction.lua` 在生产尚不存在，服务器仍为 PID 23116（启动 10:55:56）。所以**正在使用的输入法尚未得到本次修复**。
- 后续若获准部署，需按源码依赖成套备份/同步 `prediction_filter.lua`、`pinyin_correction.lua`、`nova_candidates.lua`（上轮新增依赖，但 raw Top-N 仍不启用），并确认生产模型路径问题，再做真实 TSF 验收；不能只复制单个 filter。尚未打包/提交/推送。

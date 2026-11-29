# nova_bridge —— 把 Nova 的 GPT-2 重排接到自己的 rime 方案上

## 文件
| 文件 | 作用 |
| --- | --- |
| `nova_bridge.lua` | lua_filter，排在 `nova_lm_filter` **之前**：把 ctx.input 全拼切成音节 → 按首候选字数做字符级 DP 分块 → 写 context 属性 `nova_tree`（每块一行 `flags\tfrom\tto\tcode\t词\x1f份额`） |
| `nova_bridge_table.lua` | 由 `gen_tables.py` 生成的码表：`音节 → Nova 的 2 字母码` + 音节词频。**别手改** |
| `gen_tables.py` | 从用户词库 + Nova `charmap.tsv` 反推上表，输出 `out/pinyin.tsv`、`out/report.txt` |
| `nova_tree_dump.lua` | 调试用（不在 filters 里）：把 C++ 写回的最终 `nova_tree` dump 到 `nova_lm\bridge.log`，用来看 `u`（橙色）标记 |
| `rime_ice.custom.yaml` | 已 patch 好的配置副本（filters 顺序 + `nova_bridge` / `nova_lm` 段） |

## 自检探针（本次新增）
打出 **nova** 四个键时：

```
1  NOVA   GPT-2 已启用        2  nova
```

- 第 1 位固定是 `NOVA`：说明 `nova_bridge` 这个 lua 滤镜确实在流水线里跑。
- 注释写 `GPT-2 已启用` 还是 `GPT-2 未回执`，取决于 C++ 滤镜写下的 `nova_lm_ready` 是否为 `"1"`（模型加载完成才会写）。所以看到「已启用」= 桥接 + 模型两层都活着；看到「未回执」= 只有 lua 层活着，去查 `%APPDATA%\Rime\nova_lm` 的模型与 `nova_lm` 配置段。
- 不想看到它时在 `rime_ice.custom.yaml` 加 `nova_bridge/probe: false`，重新部署即可。

## 关掉/开启
```yaml
nova_bridge/enabled: true     # false = 完全不写 nova_tree，回到纯 rime 行为
nova_bridge/debug: false      # true = 每次按键把分块写入 nova_lm\bridge.log
nova_bridge/probe: true       # false = 打 nova 不再出现 NOVA 自检候选
```

## 已知崩溃边界（重要）
`nova_lm_filter` 在**非拼音 translator** 的候选上会空指针崩掉 WeaselServer（0xc0000005）：
`u` 拆字（`uriyue` / `unvzi`）、`uuid`、`uuu` 这类编码必崩，普通拼音不受影响。
原因、偏移（`rime.dll` RVA `0x11aa74` / `0x11ab6e`）、gdb 现场、试过的补丁与规避步骤见
**[`KNOWN-ISSUE-nova-lm-crash.md`](./KNOWN-ISSUE-nova-lm-crash.md)**。

## 解码层（2026-11-29 重写，向 nova_sentences.lua 对齐）
两条路径，谁可信用谁：

1. **自己的解码器**（纯全拼、能精确切分时）——结构与 Nova 同构：
   - `segment()`：1~6 字母音节 DP，每个音节扣 `SYL_PEN=20`，等价于「音节数最少 + 词频乘积最大」；
   - `words_from()`：按段查 `script_translator@translator`，按字数分桶，每桶留 6 个，收 `log(quality)`（对应 Nova `WORDS_PER_SPAN`）；
   - `decode()`：位置 DP + 束搜索 `BEAM=8`，词罚 `nova_bridge/word_penalty`（默认 0.5）；
   - 选出的整句只写进 `nova_tree`，**不**作为候选产出 —— 面板仍用引擎自己的候选。
2. **引擎候选回退**（简拼 `nh`/`wmyqqkk`、末音节半截、近似音、解码失败时）：
   拿引擎第一条候选文本，用码表 `char → 2 字母码` 反查音节，再做块划分。
   简拼交回引擎判断比自己猜声母准得多。

**块划分统一走「候选质量 DP」**（`blocks_by_word`）：单字块固定罚分 `SINGLE_COST=-6`，
多字块得分 = 该词 `log(quality)`，所以 `我们|一起|去` 会赢过 `我们一|起`。

## 稳定段 / 年龄 / 冻结（二次对齐 nova_sentences）
三件事照 Nova 补齐，目标是「已定的字不来回跳、长串少查词」：

1. **字节偏移**：`nova_tree` 的 `from/to` 现在是 raw 里的**真实字节位置**（`sy[i].s-1` 到 `sy[i].e`），
   不再是「(音节序号-1)*2」的近似值 —— 双字母音节下两者相同，`zhong`/`chuang` 这类三~六字母音节只有真值才对；
   C++ 用 `from:to:text` 当年龄表的键，偏移错了年龄就永远从 0 开始。
2. **年龄 `a<N>`**：同一 `from:to:text` 的块只要还在，年龄 +1（只在**打完一个音节**时加，`same_input` 不加），
   和 `nova_sentences.block_ages` 一致。
3. **冻结 `s`**：上一次的树里年龄 ≥2、两字以上、不是末块、且上一键 **GPT-2 没标橙（无 `u`）** 的块，
   这次钉住不动，只重解它后面的音节（等价 `frozen_lines` + `parse_pins` 的固定段）。
   带 `u` 的块**永不钉住** —— 上一键就没把握的块一旦锁死，错字就再也改不回来。

另外补了 Nova 的 `same_input` 分支：**输入没变**（翻页、上下键换焦点、选词后刷新）时，
`nova_tree` 一个字节都不写，候选原样放过 —— 同一个输入不会因为重跑滤镜而换词。

## 关于「GPT-2 的词排第一」
由 C++ 的 `repick` 完成：它把选中词的文本直接写回 `nova_tree` 第一条，
面板第一条候选就变成 GPT-2 选的词（`debug.log` 里该块带 `^` 且 `swaps=1`）。
桥接自己**不再**额外插一条候选（`nova_bridge/promote` 默认 false），否则面板会出重复项。

## 开关（本轮新增）
```yaml
nova_bridge/fuzzy: false                 # 近似音（zh/z、ang/an…）参与切分，默认关（方案里已有 fuzzy_filter）
nova_bridge/promote: false               # 自己插一条高位候选；默认关，交给 C++ repick
nova_bridge/promote_margin: 0.0          # 解码器置信差阈值（promote 打开时才用）
nova_bridge/promote_min_syllables: 2
nova_bridge/promote_min_blocks: 2
```

## 已知边界
- 只在「纯小写输入 + 能切分/能回退 + 首候选是纯汉字」时写树；否则清空 `nova_tree`，面板退回普通候选列表。
- 16 个音节码在 Nova 的 405 个码里不存在（biang/cei/chua/den/eng/fiao/kei/rua 等），命中就静默跳过。
- 改了 `lua\*.lua` 必须重启 WeaselServer 才生效，只 `WeaselDeployer.exe /deploy` 不够。


## 把 GPT-2 的「说话权重」调高（2026-11-29）

目标：用户只按正常 Rime 方式打字，**首选直接就是 GPT-2 判定的整句**，不需要 Tab/数字选块。
做法：只动 `nova_lm_filter` 的重排参数，不新增候选（避免出现两条近似重复项）。

### 旋钮与含义（nova_lm.cc）
| 键 | 原值 | 现值 | 作用 |
|---|---|---|---|
| `nova_lm/repick_tau` | 0.2 | **0.55** | 换块闸门：块置信度 < 该值且备选质量更高就换。**这就是「GPT-2 说话权重」的主旋钮**（1296-1304） |
| `nova_lm/sentences` | 5 | **12** | 上游送给模型打分的候选句子条数，越大可换的备选越丰富 |
| `nova_lm/beam` | 20 | **24** | 打分束宽 |
| `nova_lm/reading_weight` | 0.5 | **0.15** | 模型侧拼音先验权重，调低=更纯语言模型判断 |
| `nova_lm/tau` | 0.075 | **0.05** | 「拿不准」标橙阈值，调低=更多块参与重排 |
| `nova_bridge/word_penalty` | 0.5 | 0.5（试过 0.25，回退） | 解码层词罚，越小越偏爱长词/整句；0.25 会把「他们在公园」切成「她闷在公园」这种长块乱切 |

```yaml
nova_bridge/word_penalty: 0.5
nova_lm/tau: 0.05
nova_lm/sentences: 12
nova_lm/beam: 24
nova_lm/repick_tau: 0.55
nova_lm/reading_weight: 0.15
```

同时把 `- lua_processor@*nova_bridge_keys` 从 `engine/processors` 摘掉（块级 Tab/数字选词路线作废，文件保留备查）。

### 实测（WeaselServer 活体，notepad 连打，读 debug.log）
换块率（每键触发 GPT-2 改写首候选的比例，来自 `nova_lm/debug.log` 的 `swaps=`）：

| 配置 | keys | 改写键数 | 换块率 |
|---|---|---|---|
| repick_tau 0.2（原） | ~1300 | ~380 | 中位 **29%** |
| repick_tau 0.55（现） | ~470 | ~260 | 中位 **55%** |

命中率（候选一 == 期望句，20 句对照表 `D:\VibeCoding\输入法\expected.tsv`，读日志首字段，避开上屏噪声）：
原配置 13/20，现配置在「真正打进去的 14 句」里 11 句正确（79%），且修掉了 她们在公园里散步 → **他们在公园里散步**、他们今天晚上回家 两例；新增 4 句未见过的句子 6/7 正确。

### 回退
把 repick_tau 改回 0.2、sentences 5、beam 20、reading_weight 0.5、tau 0.075，重新 deploy 即可。

# wenshu_neural.dll — 水杉 rerank-v2 原生 Lua 模块

同步、单函数接口的 Lua 5.4 C 模块：把 chinese-ime-lm `rerank-v2` 句级模型暴露给文枢的 rime Lua
运行时，用于候选重排。它**不修改候选数组、不联网、不写日志、不碰已安装输入法**；宿主拿到
`{scores}` 后自行决定怎么排序。来源与许可见 [NOTICE.md](NOTICE.md)。

## 1. 当前状态

- 已在本机（Windows，MinGW-w64 g++ 16.2.0）构建、导出审计、Lua 集成测试、AVX2/标量一致性测试。
- 已接入文枢预测链（lua/wenshu_neural.dll + neural/sentence-model[.desktop].safetensors），2026-12-25 验证轮部署到本机 %APPDATA%\Wenshu（模型与 DLL 与仓库打包资产同哈希）；未推远程。
- Lua 管线接入、部署与文档由主代理负责；本模块只提供 DLL 与 API。
- 本模块只提供 DLL 与 API；Lua 管线接入、部署与文档由主代理负责（已于 2026-12-25 完成本机接入）。
## 2. 文件

| 路径 | 说明 |
| --- | --- |
| `sentence_model.h/.cpp`, `json.h`, `int8_linear_avx2.h/.cpp` | 上游推理代码，未改动 |
| `wenshu_neural.cpp` | 新增 Lua 包装：`load/score/unload/info` |
| `luahost.cpp` | 仅测试宿主：用 `rime.dll` 导出的 Lua 5.4 解释器跑 Lua 脚本 |
| `third_party/lua-5.4.9/` | 官方 Lua 5.4.9 头文件（MIT），见 `LICENSE` |
| `tests/test_neural.lua` | 77 项功能与异常输入测试 |
| `tests/bench_neural.lua` | 冷启动 / 热推理延迟基准 |
| `tests/score_dump.lua`, `tests/parity_compare.lua` | AVX2 / 标量打分一致性验证 |
| `LICENSE`, `NOTICE.md` | 仓库 GPLv3 与第三方来源声明 |
| `dev/scripts/build-neural.ps1` | 构建 + 导出审计 + 测试脚本 |

## 3. 构建

```powershell
pwsh -NoProfile -File dev\scripts\build-neural.ps1 -Test -Parity
```

可选参数：`-OutDir`、`-RimeDll`、`-ModelSmall`、`-ModelDesktop`、`-BenchIterations`（默认 100）。
`-ScalarVariant` 单独构建无 AVX2 代码的测试版；`-Parity` 会包含这一步并自动做一致性比较。

构建脚本做四件关键事：

1. `objdump -p "C:\Program Files\Wenshu\rime.dll"` 解析导出表，确认 30 个所需 Lua 5.4 符号全在
   （实测导出 725 个符号），用 `dlltool` 生成 `obj/rime_lua.lib` import lib；**不链接 lua54.dll**。
2. 只给 `int8_linear_avx2.cpp` 加 `-mavx2 -mfma`；`sentence_model.cpp` 和包装层保持基线 x64，
   由 `__builtin_cpu_supports("avx2") && __builtin_cpu_supports("fma")` 在运行时选择内核，
   否则走标量回退。脚本用 objdump 确认 AVX2 指令只出现在 `int8_linear_avx2.o`。
3. `-static-libgcc -static-libstdc++ -Wl,-Bstatic -lwinpthread` 静态化 C++/线程运行时。
4. 审计最终 DLL 的导入表和导出表。

产物（`dev/temp/neural/`）：

| 文件 | 实测值（最后重建） |
| --- | --- |
| `wenshu_neural.dll` | 1,292,288 字节，最终验证构建 sha256 `9bd8fabe90e2f3992b2b6a82825df1ffb40e2d0370a0aa5a9a4dd1f92e480959` |
| 导入 | `KERNEL32.dll`, `msvcrt.dll`, `rime.dll`（只有 OS DLL + 已安装 rime.dll；无 lua54.dll） |
| 导出 | 仅 `luaopen_wenshu_neural` |
| `luahost.exe` | 仅测试用，输出 `luahost: Lua 504.0 from rime.dll` |
| `wenshu_neural_scalar.dll` | 仅测试用，基线 x64，无 AVX2 指令 |

> DLL 的 sha256 会因 PE 时间戳随重建改变；以构建脚本最后打印的哈希为准。

Lua 版本核对：`rime.dll` 内嵌 `Lua 5.4.9`，`lua_version()` 返回 504；头文件与官方 5.4.9
源码包逐字节一致。没有在机器上找到独立的 Lua 头文件/库，故按官方源码补齐声明。

## 4. API

```lua
local opener = assert(package.loadlib(dll_path, "luaopen_wenshu_neural"))
local m = opener()          -- 放到 package.cpath 后也可 require("wenshu_neural")

m._VERSION                  -- "wenshu_neural 2.0"
local info = m.info()       -- {backend="avx2"|"scalar", max_candidates=12, max_chars=64}

local ok, err = m.load(model_path)          -- true | nil, error
local scores, elapsed_ms, err = m.score(context, texts)  -- {numbers}, ms | nil, error
m.unload()                                  -- true（释放模型；进行中的 score 仍持有 shared_ptr）
```

- `load(path)`：UTF-8 路径，必须是存在且非空、≤256 MiB 的常规文件；解析失败返回 `nil, error`，
  **不会替换已经加载的模型**。加载是阻塞的（小模型约 8–10 ms，桌面模型约 22–42 ms，OS 文件缓存热）。
- `score(context, texts)`：`context` 为字符串或 `nil`（等价于空串）；`texts` 是字符串数组，
  1–12 项，用 `lua_rawlen` 取长度。每项按与模型解码器一致的 UTF-8 规则计数：≤64 个字符；
  字节数 >256 直接拒绝，不会复制超长字符串。返回等长数组，分数越大越好（候选字符的累计
  log 概率；小模型为自归一化 logit，桌面模型为 vocab log-softmax 的和），`elapsed_ms` 是
  `std::chrono::steady_clock` 包住 `score_sentences` 的耗时，不含 Lua 参数整理。
- 所有参数错误、坏模型、缺文件、内存不足、内部异常都以 `nil, error` 返回，不抛 Lua 异常、不崩溃；
  只有 `luaopen` 阶段极端栈/内存失败会 `luaL_error`。
- 状态是按 `luaopen` 调用独立创建的 userdata，闭包以上值持有它；`__gc` 会释放模型。
  `SentenceModel` 内部有 prefix cache mutex，同一个模型上的并发打分会被串行化。
- 无网络、无日志、无文件写入；只读取传入的模型文件。

限制与错误示例：

| 输入 | 返回 |
| --- | --- |
| 未 `load` 就 `score` | `nil, "score: model not loaded"` |
| 13 个候选 | `nil, "score: too many candidates (max 12)"` |
| 65 个字符的候选 | `nil, "score: text too long (max 64 characters)"` |
| 65 个字符的上下文 | `nil, "score: context too long (max 64 characters)"` |
| 候选含非字符串 | `nil, "score: every text must be a string"` |
| 模型文件不存在 / 是目录 / 截断 / 头损坏 | `nil, "load: ..."`，原模型仍可用 |

## 5. 实测性能

环境：Windows，13th Gen Intel Core i7-13620H（10 核 / 16 逻辑），GCC 16.2.0 `-O2`，
`rime.dll` Lua 5.4.9，编译产物为 AVX2 运行时调度版。计时单位毫秒；`p50/p95` 来自
`bench_neural.lua` 的 `module.elapsed_ms`。批次：short = 上下文“今天天气” + 6 个两字候选；
long = 上下文“今天早上” + 8 个八字句。cold-prefix 每次换上下文，不复用前缀缓存。

| 模型 | 加载（文件缓存热） | 首次 short | 首次 long | short 热 p50 / p95（固定上下文） | short 热 p50（换上下文） | long 热 p50 / p95（固定上下文） | long 热 p50（换上下文） |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `sentence-model.safetensors` (6×256) | 8–10 | 5.7 | 21.5–21.8 | 3.81–3.87 / 4.30–4.74 | 5.61–6.23 | 21.25–21.38 / 26.35–27.46 | 22.67–23.04 |
| `sentence-model-desktop.safetensors` (8×448) | 24–42 | 36.4–47.2 | 154.8–158.0 | 28.59–30.97 / 30.20–30.91 | 37.72–38.46 | 145.9–146.2 / 150.8–154.5 | 145.9–150.5 |

从进程启动到第一份结果约 16 ms（小模型）/ 71 ms（桌面模型；进程启动+加载+首次 short，
脚本启动点自身约 2–6 ms）。以上是机器空闲时的重复运行；机器上有其他 CPU 密集任务时同一二进制
的桌面模型 long 批次 p50 曾升到 570–1101 ms，说明延迟对机器负载敏感，不能当硬实时使用。
推理是上游实现的单线程内存带宽受限路径（桌面权重约 25 MB），并行化未在本任务中实施。

结论：小模型适合同步逐键重排；桌面模型 6 候选约 29–38 ms、8 个八字句约 146 ms，
是否进入交互热路径应由主代理按管线实测决定（可选方案：小模型热路径、异步/工作线程、或后续并行化）。

## 6. 验证记录

- `test_neural.lua`：AVX2 版与标量版各 **77/77 PASS**，失败 0；包含 10 个损坏模型夹具
  （空文件、随机字节、非法 JSON 头、巨大头长、只有头、截断权重、零填充等）、类型错误、
  64 字符/65 字符边界（含 emoji 和 ASCII）、12/13 候选、空数组、内嵌 NUL、非法 UTF-8、
  1.2 MB 超长输入快速拒绝、失败重载后旧模型保留、unload/GC 循环。
- `score_dump.lua` + `parity_compare.lua`：10 个用例、68 个分数，AVX2 与标量最大绝对差
  `1.33e-5`、最大相对差 `6.375e-7`（容差 `1e-4`），全部 PASS。
- 分数示例（小模型，上下文“今天天气”，候选 很好/不错/不好/真好/挺好/太差）：
  `-4.086729, -2.603989, -3.526058, -4.903165, -5.030136, -6.450989`；
  桌面模型同批次：`-3.111310, -2.155893, -3.353305, -4.167041, -4.307078, -7.573936`。
- 原始日志与基准 JSON：`dev/temp/neural/{test-output.txt,test-output-scalar.txt,bench-output.txt,
  bench-results.json,bench-desktop-fresh*.json,bench-small-fresh*.json,parity-output.txt,build-output.txt}`。

## 7. 已知限制 / 未做

- Lua 管线已接入（prediction_capture → nova_lm_filter → nova_weight(guard_only) → prediction_filter），本机已验证；未推远程。
- 上游推理单线程；桌面模型延迟偏高且随机器负载波动。
- `module.info()` 不报告模型信息；模型元数据由 `load` 内部校验。
- `luahost.exe` 和标量 DLL 是测试辅助产物，不作为交付文件。

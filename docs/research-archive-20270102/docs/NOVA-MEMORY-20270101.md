# Nova 文枢输入法内存优化与部署记录（2027-01-01）

## 22:00 最终版（下文为首版记录）
首版 3C5E 的 491.77 ms 包含新建会话，不能证明原会话唤醒。最终 `7A8F596B…6C82` 在 Apply 主动请求模型，改用模块退出可取消的线程池定时器；默认 300 秒，物理使用率 ≥85% 或提交余量 <1 GiB 时缩短至最多 60 秒，每 5 秒检查。映射失败或 repack 才回退复制，张量越界或未对齐则拒绝加载。首次唤醒加载期间允许普通候选先返回。

同目录 output/wenshu-memory-20270101：same-session.cc、source-after/tree_lm.h 为最终源码。same.json 同会话缩短阈值至 2 秒：工作集 212.9→71.4 MiB，私有提交 160.6→59.0；反复输入 nihao 检测到就绪用时 353.59 ms（含轮询），首选你好。10 组候选同旧版；same19.json 用部署 Lua 19/19。final-live.json：PID 22800，启动快照工作集 40.56 MiB，非活跃输入或默认超时证明。压力分支、长期增长及真实桌面未验证。首版部署脚本没有 DLL 回滚，勿重用。最终通过管理员原子替换并普通权限启动。

## 结论

- 已实测：把 GPT-2 权重从「读文件 → 复制到私有内存」改为只读内存映射，隔离进程私有提交内存 **289.6 → 157.4 MiB（-132.2 MiB，-45.7%）**，工作集 **235.1 → 209.7 MiB（-25.4 MiB）**；10 条固定查询候选顺序、来源、状态与旧生产 DLL 完全一致。
- 已实测：新增空闲自动卸载（默认 300 秒，`nova_lm/idle_unload_seconds`，0 关闭）。2 秒阈值探针中，空闲后工作集 **213.0 → 72.5 MiB**、私有内存 **160.9 → 59.9 MiB**；下一次按键后台重新加载 **491.77 ms**，`nova_lm_ready=1` 后候选恢复且与旧 DLL 一致。
- 已实测：新 DLL 通过既有 `test_engine_selected_context.py` **19/19**（含上下文选择、提交、历史上下文）。
- 已部署：`C:\Program Files\Wenshu\rime.dll` 已替换为 SHA-256 `3C5E8441ACF3140FD66D3A03DF28FB811E4E113F7497AB8F3FFDDC077621C29A`；旧 DLL 备份在 `output/wenshu-memory-20270101/backup-rime.dll`（`980605D9…A9828B`）。
- 已部署：本机用户目录原本缺失模型文件，已将本地同哈希 `gpt2.gguf` 恢复到 `%APPDATA%\Wenshu\nova_lm\gpt2.gguf`（SHA-256 `B72E0C87…1708E3`），确保重启后 GPT-2 可加载；未改用户词库、方案、注册表。
- 已实测（部署后快照，PID 26852）：`WenshuServer` 工作集 239.2 MiB、私有提交 199.4 MiB、Task Manager 口径私有工作集 **88.4 MiB**；部署前长运行进程私有工作集 200.2 MiB。私有工作集下降约 **55.8%**。

## 源码改动

构建树：`D:\wenshu-native-topn\src\librime\plugins\nova-lm\`（非文枢仓库生产源码；文枢仓库只新增测试/脚本与文档）。

1. `tree_lm.h`（只读映射）
   - Windows 路径用 `CreateFileMappingW(PAGE_READONLY)` + `MapViewOfFile(FILE_MAP_READ)` 映射 `gpt2.gguf`。
   - 用 `ggml_backend_cpu_buffer_from_ptr` 把映射视图作为权重缓冲，再用 `ggml_backend_tensor_alloc` 按 GGUF 偏移绑定各张量；不再逐张量 `tmp.resize` + `fread` + `ggml_backend_tensor_set`。
   - 若 GGUF 数据偏移/张量越界或未 16 字节对齐，或需要 repack 缓冲，自动回退原复制加载路径。析构调用 `UnmapViewOfFile`。
   - 保留原有 KV cache 与推理逻辑不变。
2. `nova_lm.cc`（空闲卸载）
   - 全局记录 `g_last_used_ms`，在 `ready()`（每键/提交路径）、`model()` 和异步加载完成时更新。
   - 后台看门狗每 5 秒检查；超过 `nova_lm/idle_unload_seconds`（默认 300，0 关闭）且 `g_model.use_count()==1`、无加载中时，在 `g_mutex` 下释放 `g_model` 并清空 `g_loaded_from`，下次按键由原后台加载逻辑重新加载。
   - 用 `use_count` 避免卸载正在被滤镜使用的模型；保持 `g_mutex → 用户锁/日志锁` 的既有顺序。

源码改动副本：`output/wenshu-memory-20270101/source-before/`、`source-after/`；只读映射补丁脚本：`D:\VibeCoding\wenshu-ime\dev\scripts\patch-nova-mapped.py`。

## 隔离证据

所有探针只复制 profile 到 ASCII 临时目录，隔离 APPDATA/LOCALAPPDATA，关闭学习/用户频次/用户词典，`nova_lm/top_candidates=0`；模型为本地既有文件，不下载。

### 内存与候选（同 10 条查询：nihao, zaijian, keyi, xiexie, jintiantianqihenhao, womenyiqiqugongyuanwanba, dian, ge, shi, jiantieban）

| 指标 | 旧生产 DLL | 新映射 DLL |
|---|---:|---:|
| 模型就绪后工作集 | 213.3 MiB | 191.0 MiB |
| 模型就绪后私有提交 | 272.8 MiB | 147.3 MiB |
| 查询后空闲 1s 工作集 | 235.1 MiB | 209.7 MiB |
| 查询后空闲 1s 私有提交 | 289.6 MiB | 157.4 MiB |
| 峰值工作集 | 236.4 MiB | 212.1 MiB |
| 10 条候选列表 | 基线 | 完全一致 |
| 来源/状态/就绪属性 | 基线 | 完全一致 |
| 按键均值（单轮非受控） | 35.02 ms | 31.22 ms |
| 整串均值（单轮非受控） | 289.57 ms | 264.43 ms |

文件：`output/wenshu-memory-20270101/old-prod.json`、`new-mapped.json`。

### 空闲卸载（新 DLL，阈值 2 秒）

- 空闲前：工作集 213.0 MiB / 私有 160.9 MiB。
- 卸载后：工作集 72.5 MiB / 私有 59.9 MiB。
- 重新加载：`ready_again=true`，491.77 ms；`nihao` 首选「你好」，10 条候选与旧 DLL 完全一致。
- 文件：`output/wenshu-memory-20270101/new-mapped-idle2.json`。

### 回归

- `tests/test_engine_selected_context.py --dll <新 DLL> --gpt2 <本地模型>`：**19/19 PASS**，结果 `output/wenshu-memory-20270101/selected-context-new.json`。
- `tests/probe_nova_memory.py` 为新增隔离探针；未改 Lua 单测范围。

## 部署与核验

- 安装 DLL：`C:\Program Files\Wenshu\rime.dll`，SHA-256 `3C5E8441ACF3140FD66D3A03DF28FB811E4E113F7497AB8F3FFDDC077621C29A`。
- 备份 DLL：`output/wenshu-memory-20270101/backup-rime.dll`，SHA-256 `980605D9E5676BA7E3DC199D0B50E6AABC8093E0F061026804224F0BDEA9828B`。
- 恢复模型：`%APPDATA%\Wenshu\nova_lm\gpt2.gguf`，SHA-256 `B72E0C8728E05454677373C700ABA7860C8595C589D73B39683E3DE2671708E3`。
- 服务：`WenshuServer.exe` 新 PID 26852，启动后 `/nascii` 退出码 0；部署后 21:55:37 记录见 `output/wenshu-memory-20270101/deploy-live-check.json`。
- 说明：部署需要管理员权限，由 UAC 提权脚本完成；提权脚本写结果文件前被终止，已用独立 PowerShell 重新采集同一组部署后数据并保存为 `deploy-live-check.json`。

## 边界与待验证

- 已实测为引擎 API 回放与进程内存计数；未做真实 TSF GUI 人工长时输入，未做 5 分钟空闲后真人首键体感验收。
- 默认 300 秒空闲卸载后，下一次首键在后台重新加载约 0.5 秒，加载完成前该键不参与 GPT-2 重排；如需关闭可在配置中设 `nova_lm/idle_unload_seconds: 0`（本轮未修改方案配置）。
- 只读映射使权重页可被系统回收，工作集仍会在活跃输入时包含已触达的映射页；Task Manager 私有工作集已降到 88.4 MiB。
- 未提交、未推送 GitHub；未修改文枢 Lua、方案、注册表、用户词库；未重新下载模型。

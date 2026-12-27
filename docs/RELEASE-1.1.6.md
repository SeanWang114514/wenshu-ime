# 文枢输入法 1.1.6：状态图标修复 + Nova GPT-2 卡顿优化 + 完全独立引导安装包

日期：2026-12-27

## 本版改动

- **中英/Caps Lock 状态图标修复**：中文输入显示文枢品牌图标，切换英文时显示「英」，Caps Lock 开启时显示「A」；新增 `caps.ico` 并更新 `en.ico`/`zh.ico`、托盘程序、TSF 运行时二进制与安装器图标资源。
- **Nova GPT-2 卡顿底层优化**：随包 `rime.dll` 升级为 `nova-rime-build` 提交 `8507d56` 构建产物（KV 前缀复用、`nova_lm_history` 同后缀不重建 KV、`user_freq` 批量写盘、KV 复用窗口 `context+64`）。
- **Lua 桥接快路径**：`nova_bridge.lua` 对稳定前缀只解码尾部，多切分假设先取最少音节，修复错误多切分压过 `SYL_PEN`，冻结日志 `nfix` 修正与整词 `promote` 的 `first_partial` 守卫。
- **线程配置**：`nova_lm/threads` 由 2 调整为 4（96 字上下文下延迟更低）。
- **独立引导安装器沿用 1.1.5 能力**：完整欢迎/功能/就绪/完成向导页，首屏明确运行时、TSF、词库、GPT-2 与神经模型全部随包自包含，不读取、修改或依赖外部小狼毫；包内含 SayIt 可选安装包与全部运行所需组件。
- **打包依据**：代码提交 `51c4ca5e5ab705fdcceaa966f018786d72b8093e`（含 `144286f` 的状态图标修复与本文档前的性能修复），`rime-userfreq.dll` 哈希锁更新为 CI 产物 `980605D9…A9828B`。

## 产物校验

| 文件 | 大小 | SHA-256 |
|---|---:|---|
| `WenshuIME-1.1.6.zip` | 210,971,727 B | `9746C9C36B424969F06D432E6C713BA5A1195A7DC566749F42C0B600CDE4E0B0` |
| `WenshuIME-Setup-1.1.6.exe` | 202,401,496 B | `4070C9BA205C76F5951FECC796C3BDFBA74F5844167A830E43BDC07BFCEF5919` |

## 验证记录

- **干净构建**：`packaging\build-release.ps1 -Version 1.1.6 -KeepStage` 在提交 `51c4ca5` 上完成；`build-info.json` 为 `version=1.1.6`、`gitDirtyFiles=0`、`missing=[]`、`unwiredFilters=[]`；Inno Setup 6.7.4 编译成功，Setup 版本资源 `1.1.6.0`。
- **包结构校验**：stage `Assert-WenshuPackage` PASS；`verify-install.ps1 -ProgramDir stage\WenshuIME-1.1.6 -SourceRehearsal -SkipRegistry -SkipProcess` 输出 `ACCEPT_RESULT: PASS 32/32`（exit 0）。
- **ZIP 校验**：ZIP 共 258 条目，26 项关键二进制/Lua/模型/配置/脚本/图标 SHA-256 全部与 stage 一致；ZIP 中不存在 `weaselx64.dll`、`WeaselServer.exe`、`WeaselSetup.exe`、`WeaselDeployer.exe`；stage 脚本扫描无外部小狼毫运行时/注册表回退引用。
- **关键载荷**：`bin\rime.dll` SHA-256 `980605D9E5676BA7E3DC199D0B50E6AABC8093E0F061026804224F0BDEA9828B`（5,388,288 B）；`user\lua\nova_bridge.lua` SHA-256 `B8C281C09B6C3947B507B1B7A1EE71E275EE55FBFE081C4A15555060EF7BA2B4`；`user\rime_ice.custom.yaml` 中 `nova_lm/threads: 4`。
- **模型基线**：`gpt2.gguf` 116,198,144 B，SHA-256 `B72E0C8728E05454677373C700ABA7860C8595C589D73B39683E3DE2671708E3`；`charmap.tsv` SHA-256 `DD2ACAC0BBF15361653BE94D6FE74736F38ED365702B1D7B799167B3366E77A6`，复用本机既有资产，未联网重复下载。
- **性能与质量实测**：详见 `docs/NOVA-LATENCY-KV-REUSE-20261227.md`；127 例自建留出集 Top-1 96.9%（MRR 0.9843，Hit@N 100%），与旧 DLL 逐例候选差异 0；约 72% 内存压力下上屏提交均值 119.42ms → 25.69ms、按键 P95 72.29ms → 60.63ms；部署后 9 项单测与整句上下文引擎测试 PASS。
- **证据归档**：`D:\VibeCoding\微信输入法逆向\output\nova-package-1.1.6-20261227\`（构建日志、`build-info.json`、`release-assets.lock.json`、ZIP 条目清单、ZIP 关键哈希、独立性检查、源码回放输出、产物哈希）。

## 已知限制

- 本机已把 `C:\Program Files\Wenshu\rime.dll` 更新为上述新哈希并重启 `WenshuServer`（PID 24988，2026-12-27 18:42:49），`%APPDATA%\Wenshu` 已同步 Lua/custom/schema；但未运行 `WenshuIME-Setup-1.1.6.exe` 做覆盖安装/卸载测试，未改注册表或用户词库。
- 未在真实干净 Windows VM 中完成安装、自启、TSF 候选 UI 与卸载验收；空口结论基于干净构建、包内容/哈希校验、源码布局回放与引擎 API 级回放。
- 96.9% 为自建 127 例留出集实测，不是“任意测试集 90%”保证；延迟为引擎 API 回放 + 合成内存压力结果，未做 TSF GUI 逐键人工体感或长时间真人输入。
- 首次部署仍会编译 Rime 配置并加载约 111 MB 的 GPT-2 模型，可能耗时 1-2 分钟。

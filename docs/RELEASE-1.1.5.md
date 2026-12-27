# 文枢输入法 1.1.5：完全独立的有引导安装包

日期：2026-12-27

## 本版改动

- **独立引导安装器**：`WenshuIME-Setup-1.1.5.exe` 恢复并保留完整向导页（欢迎页、功能选择页、就绪页、完成页），设置文枢品牌图标；首屏明确说明运行时、`rime.dll`、TSF、词库、GPT-2 与神经模型全部随包自包含，不读取、不修改、不依赖外部小狼毫。
- **工具脚本去除小狼毫回退**：`tools/add-word.ps1` 与 `tools/dict-manager.ps1` 改为只使用文枢自己的 `HKCU\Software\Wenshu\IME`、`%APPDATA%\Wenshu`、`WenshuServer` 与 `WenshuDeployer`，不再回退到 `HKCU\Software\Rime\Weasel`、`%APPDATA%\Rime` 或小狼毫进程。
- **随包运行时与模型**：包内包含 `WenshuServer.exe`、`WenshuDeployer.exe`、`WenshuSetup.exe`、`wenshu.dll`、`wenshux64.dll`、`rime.dll`、`tools/wenshu-tray.exe`、`tools/VMenuSettings.exe`、SayIt 安装包、GPT-2 权重与码表、水杉神经模型；模型复用本机已校验资产，未联网重复下载。
- **包含最新预测与性能修复**：包含整句上下文与 beam 降延迟（`83b2cc4`）、Nova 上下文融合（`90a9525`）、预测候选回退与来源误标修复（`549e113`）。关键 Lua 哈希与已部署热修复一致。
- **打包源码**：打包与独立化改动提交 `e59e26f232db4ecceb2fce1913c3b20493455f2d`。

## 产物校验

| 文件 | 大小 | SHA-256 |
|---|---:|---|
| `WenshuIME-1.1.5.zip` | 210,216,794 B | `234EBC6124CB3AE8E0A8516B848F8B29C2D9E5AD1260E715F2692D2A264004A2` |
| `WenshuIME-Setup-1.1.5.exe` | 202,345,144 B | `AFA1F88BD68C3C6F8B64FB95449B5045CCF6995B282707A642B53996CE3892B6` |

## 验证记录

- **干净构建**：`packaging\build-release.ps1 -Version 1.1.5 -KeepStage` 在提交 `e59e26f` 上完成；`build-info.json` 为 `version=1.1.5`、`gitDirtyFiles=0`、`missing=[]`、`unwiredFilters=[]`；Inno Setup 6 编译成功，Setup 版本资源 `1.1.5.0`。
- **包结构校验**：`Assert-WenshuPackage` 对 stage 校验 `PASS`；ZIP 共 256 条目，关键二进制、Lua、模型、安装/卸载/自检脚本共 21 项哈希逐一匹配。
- **源码回放**：`verify-install.ps1 -ProgramDir stage\WenshuIME-1.1.5 -SourceRehearsal -SkipRegistry -SkipProcess` 输出 `ACCEPT_RESULT: PASS 30/30`，exit 0。
- **独立性检查**：ZIP 中不存在 `weaselx64.dll`、`WeaselServer.exe`、`WeaselSetup.exe`、`WeaselDeployer.exe`；stage 内脚本不含上述外部小狼毫运行时/注册表回退引用。引擎内部仍使用 `weasel.yaml` / `weasel.custom.yaml` 等兼容配置文件名，这是内置 Rime 引擎读取内部配置所需。
- **模型基线**：`gpt2.gguf` 为 116,198,144 B，SHA-256 `B72E0C8728E05454677373C700ABA7860C8595C589D73B39683E3DE2671708E3`；`charmap.tsv` SHA-256 `DD2ACAC0BBF15361653BE94D6FE74736F38ED365702B1D7B799167B3366E77A6`。
- **证据归档**：`D:\VibeCoding\微信输入法逆向\output\nova-package-1.1.5-20261227\`（最终构建日志、`build-info.json`、产物哈希、包校验输出、源码回放输出、ZIP 条目清单、ZIP 关键哈希与独立性检查）。

## 已知限制

- 本轮未在本机执行 `WenshuIME-Setup-1.1.5.exe` 覆盖 `C:\Program Files\Wenshu` 或修改注册表；本机继续使用已部署的 `%APPDATA%\Wenshu` 热修复。
- 未在真实干净 Windows VM 中完成安装、重启自启、TSF 候选 UI 与卸载验收；当前结论基于干净构建、包内容/哈希校验与源码布局回放。
- 首次部署仍会编译 Rime 配置并加载约 111 MB 的 GPT-2 模型，可能耗时 1-2 分钟。

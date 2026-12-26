# 文枢输入法 1.1.4：安装器独立于小狼毫

日期：2026-12-27

## 本版改动

- **安装包运行时自包含**：`WenshuIME-Setup-1.1.4.exe` 与 `WenshuIME-1.1.4.zip` 随包提供
  `WenshuServer.exe`、`WenshuDeployer.exe`、`WenshuSetup.exe`、`wenshu.dll`、`wenshux64.dll`、
  `rime.dll`、GPT-2 / 水杉神经模型与全部配置，不需要预装小狼毫（Weasel）或其他 Rime 前端。
- **安装器界面文案**：`packaging/RimeVMenu.iss` 的功能页说明改为「内置 Rime 输入引擎与 Windows TSF 集成，
  随包自包含安装」，不再显示「Weasel 衍生框架」。
- **修复脚本隔离**：`repair-wenshu.ps1` 不再读取、重排或写入小狼毫的输入法语言配置项；只维护文枢自己的
  顺序与部署状态。
- **设置面板文案**：`WenshuSettings.ps1` 改为「内置 Rime 引擎」。
- **源码期安装脚本**：根目录 `安装-收尾.ps1` 与 `重建部署.bat` 改用文枢自己的
  `HKCU\Software\Wenshu\IME`、`%APPDATA%\Wenshu`、`WenshuServer.exe`、`WenshuDeployer.exe`；
  `patch-build-schema.ps1` 去掉小狼毫注册表/目录回退。
- **安装自检修复**：安装时把 `install.ps1` 一并复制到程序目录，使安装后运行
  `verify-install.bat` 不再缺依赖；源码回放缓存的 SayIt 安装包检查改为按布局判断。
- **文档**：`README.txt` 改为独立版说明，明确程序、用户数据、注册表与卸载边界。

## 产物校验

| 文件 | 大小 | SHA-256 |
|---|---:|---|
| `WenshuIME-1.1.4.zip` | 210,213,662 B | `F7F14FAD7782B4AD8C703B56048B744E4FB258191DC634123B63A5441110E3D2` |
| `WenshuIME-Setup-1.1.4.exe` | 202,325,613 B | `5C2A2A0A1587A84896664420FA6AA67F5D173E4395E3360FCD6E35D15EECF5BE` |

## 验证记录

- 构建：`packaging\build-release.ps1 -Version 1.1.4 -KeepStage`，Inno Setup 6 编译成功；ZIP 解包
  `Assert-WenshuPackage` PASS。
- 隔离源码回放（`verify-install.ps1 -SourceRehearsal -SkipRegistry -SkipProcess`）：
  `ACCEPT_RESULT: PASS 30/30`，exit 0。
- 隔离安装布局回放（临时 Program/User 目录，含 `install.ps1` 复制检查）：
  `ACCEPT_RESULT: PASS 30/30`，exit 0。
- 包内 `install.ps1` / `uninstall.ps1` / `verify-install.ps1` 均为 UTF-8 BOM 并通过 Windows PowerShell 5.1 Parser；
  `tools\repair-wenshu.ps1` 与 `tools\WenshuSettings.ps1` 已不再含小狼毫配置项或用户可见品牌字样。
- 未在本轮真实执行 Setup 安装/卸载，也未在干净 Windows VM 复验；本轮结论基于构建、包内容读取和隔离回放。

## 已知限制

- 引擎内部主题/日志文件名仍沿用 `weasel.yaml` / `weasel.custom.yaml` 等 Rime/Weasel 兼容文件名，这是
  内置引擎读取内部配置所需，不代表依赖外部安装的小狼毫。
- 首次部署会编译 Rime 配置并加载约 111 MB 的 GPT-2 模型，可能需要 1-2 分钟。
